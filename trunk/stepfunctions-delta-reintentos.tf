# ---------------------------------------------------------------------------
# Solo DELTA: control de intentos y reintento por dominio (var.sfn_delta_reintentos).
#
# El FULL no cambia: sus estados viven en stepfunctions.tf y aqui no se tocan.
# Con la variable en false (o sin tabla de control, o sin dos fases) la maquina
# queda EXACTAMENTE como sin este archivo (local.sfn_estados_delta).
#
# Control en Metadata & Control (mismas columnas de llave que el puntero):
#   DELTA#<run_id> / INTENTO#nnn  un item por intento: estado_general, ctl_hash,
#                                 tabla_destino, execution_arn, inicio, fin y una
#                                 columna por dominio (+ <dominio>_error).
#   DELTA#<run_id> / CANDADO      impide dos ejecuciones simultaneas del run_id.
#   DELTA#APLICADO / ULTIMO       ultimo run_id DELTA aplicado completo.
#
# Estados por dominio y que hace el siguiente intento con cada uno:
#   PENDIENTE, FALLO_VALIDAR -> valida y escribe
#   VALIDADO, FALLO_ESCRIBIR -> solo escribe (lee el Parquet validado del run_id)
#   ESCRITO                  -> solo la Lambda Validation (si Validation fallo por error;
#                               si respondio rechazando el dominio queda FALLO_ESCRIBIR)
#   EXITO                    -> se omite
#
# Reglas:
#   - El reintento se lanza A MANO: ejecucion nueva de esta Step Function con la
#     misma entrada (el evento del CTL). Volver a subir el CTL tambien relanzaria
#     el COPY de Batch (regla evb_fwd_batch).
#   - Si la tabla vigente cambio entre intentos (entro un FULL), se ABORTA.
#   - Si el CONTENIDO del CTL cambio (hash SHA-256 del manifiesto, no el ETag, que
#     con SSE-KMS cambia en cada subida), todos los dominios vuelven a PENDIENTE.
#   - Un run_id anterior al ultimo DELTA aplicado no se carga (revertiria datos).
#   - Compuerta de siempre: no se escribe nada hasta que valide todo lo pendiente.
# ---------------------------------------------------------------------------
locals {
  sfn_reintentos = var.sfn_delta_reintentos && var.dynamodb_metadata_control_table != "" && var.sfn_delta_dos_fases

  sfn_ctl_tabla = var.dynamodb_metadata_control_table
  sfn_ctl_pk    = var.dynamodb_metadata_control_keys.pk
  sfn_ctl_sk    = var.dynamodb_metadata_control_keys.sk

  sfn_ddb_retry = [{
    ErrorEquals     = ["DynamoDB.ProvisionedThroughputExceededException", "DynamoDB.ThrottlingException", "DynamoDB.InternalServerErrorException", "DynamoDB.RequestLimitExceeded"],
    IntervalSeconds = 2,
    MaxAttempts     = 4,
    BackoffRate     = 2
  }]

  # Llaves de los items de control (JSONPath).
  sfn_llave_candado = {
    (local.sfn_ctl_pk) = { "S.$" = "States.Format('DELTA#{}', $.lectura.manifiesto.run_id)" },
    (local.sfn_ctl_sk) = { S = "CANDADO" }
  }
  sfn_llave_intento = {
    (local.sfn_ctl_pk) = { "S.$" = "States.Format('DELTA#{}', $.lectura.manifiesto.run_id)" },
    (local.sfn_ctl_sk) = { "S.$" = "$.plan.intento_sk" }
  }
  # Dentro del Map (cada rama recibe run_id e intento_sk en su item).
  sfn_llave_intento_rama = {
    (local.sfn_ctl_pk) = { "S.$" = "States.Format('DELTA#{}', $.run_id)" },
    (local.sfn_ctl_sk) = { "S.$" = "$.intento_sk" }
  }

  # JSONata: ordena los dominios igual que PrepararDominios y decide la accion de
  # cada uno a partir del ultimo intento del mismo run_id.
  sfn_planear_intento     = trimspace(replace(local.sfn_planear_intento_txt, "\n", " "))
  sfn_planear_intento_txt = <<-EOT
    {% (
      $in := $states.input;
      $m := $in.lectura.manifiesto;
      $cfg := ${local.sfn_dominios_cfg};
      $def := ${local.sfn_dominio_defecto};
      $hashCtl := $hash($string($m), 'SHA-256');
      $prev := $in.previo.items[0];
      $hay := $exists($prev);
      $tabla := $in.vigente.tabla_activa;
      $reinicia := $not($hay) or $not($prev.ctl_hash.S = $hashCtl);
      $accion := function($nombre) { $reinicia ? 'VALIDAR_Y_ESCRIBIR' : (
        $e := $lookup($prev, $nombre).S;
        $e = 'EXITO' ? 'OMITIR' :
        $e = 'ESCRITO' ? 'SOLO_VALIDATION' :
        ($e = 'VALIDADO' or $e = 'FALLO_ESCRIBIR') ? 'ESCRIBIR' : 'VALIDAR_Y_ESCRIBIR'
      ) };
      $inicial := {'OMITIR': 'EXITO', 'SOLO_VALIDATION': 'ESCRITO', 'ESCRIBIR': 'VALIDADO', 'VALIDAR_Y_ESCRIBIR': 'PENDIENTE'};
      $ds := $append([], $map($m.dominios, function($d) { $merge([$d, $exists($lookup($cfg, $d.nombre)) ? $lookup($cfg, $d.nombre) : $def, {'peso': $number($string($d.registros_esperados)), 'accion': $accion($d.nombre)}]) }));
      $ord := $append([], $sort($ds, function($l, $r) { $l.peso < $r.peso or ($l.peso = $r.peso and $l.orden > $r.orden) }));
      $n := $hay ? $number($prev.intento.N) + 1 : 1;
      $merge([$in, {
        'dominios_preparados': $ord,
        'plan': {
          'intento': $n,
          'intento_sk': 'INTENTO#' & $formatNumber($n, '000'),
          'ctl_hash': $hashCtl,
          'reinicia': $reinicia,
          'abortar': ($hay and $not($prev.tabla_destino.S = $tabla)) ? 'TablaVigenteCambio' : '',
          'tabla_previa': $hay ? $prev.tabla_destino.S : '',
          'a_validar': $append([], $ord[accion = 'VALIDAR_Y_ESCRIBIR']),
          'a_escribir': $append([], $ord[accion != 'OMITIR']),
          'estados_iniciales': $merge($append([{}], $map($ord, function($d) { {$d.nombre: $lookup($inicial, $d.accion)} })))
        }
      }])
    ) %}
  EOT

  # JSONata: item del intento con una columna por dominio en su estado inicial.
  sfn_item_intento     = trimspace(replace(local.sfn_item_intento_txt, "\n", " "))
  sfn_item_intento_txt = <<-EOT
    {% (
      $in := $states.input;
      $m := $in.lectura.manifiesto;
      $p := $in.plan;
      $merge([
        {
          '${local.sfn_ctl_pk}': {'S': 'DELTA#' & $m.run_id},
          '${local.sfn_ctl_sk}': {'S': $p.intento_sk},
          'run_id': {'S': $m.run_id},
          'lote': {'S': $exists($m.lote) ? $string($m.lote) : ''},
          'intento': {'N': $string($p.intento)},
          'estado_general': {'S': 'EN_CURSO'},
          'tabla_destino': {'S': $in.vigente.tabla_activa},
          'ctl_hash': {'S': $p.ctl_hash},
          'reinicia': {'BOOL': $p.reinicia},
          'execution_arn': {'S': $states.context.Execution.Id},
          'inicio': {'S': $states.context.State.EnteredTime}
        },
        $merge($append([{}], $map($keys($p.estados_iniciales), function($k) { {$k: {'S': $lookup($p.estados_iniciales, $k)}} })))
      ])
    ) %}
  EOT

  # Marca el estado de un dominio en el item del intento (desde la rama del Map).
  sfn_marcar_dominio = { for est in ["VALIDADO", "ESCRITO", "EXITO"] : est => {
    Type     = "Task",
    Resource = "arn:aws:states:::dynamodb:updateItem",
    Parameters = {
      TableName                 = local.sfn_ctl_tabla,
      Key                       = local.sfn_llave_intento_rama,
      UpdateExpression          = "SET #d = :e",
      ExpressionAttributeNames  = { "#d.$" = "$.dominio.nombre" },
      ExpressionAttributeValues = { ":e" = { S = est } }
    },
    ResultPath = null,
    Retry      = local.sfn_ddb_retry
  } }
  # Marca un fallo con su error. Si la marca misma falla, la rama igual termina en ERROR.
  sfn_marcar_fallo = { for est in ["FALLO_VALIDAR", "FALLO_ESCRIBIR", "ESCRITO"] : est => {
    Type     = "Task",
    Resource = "arn:aws:states:::dynamodb:updateItem",
    Parameters = {
      TableName                = local.sfn_ctl_tabla,
      Key                      = local.sfn_llave_intento_rama,
      UpdateExpression         = "SET #d = :e, #de = :m",
      ExpressionAttributeNames = { "#d.$" = "$.dominio.nombre", "#de.$" = "States.Format('{}_error', $.dominio.nombre)" },
      ExpressionAttributeValues = {
        ":e" = { S = est },
        ":m" = { "S.$" = "States.Format('{}: {}', $.fallo.Error, $.fallo.Cause)" }
      }
    },
    ResultPath = null,
    Retry      = local.sfn_ddb_retry
  } }

  sfn_item_dominio_r = merge(local.sfn_item_dominio, { "intento_sk.$" = "$.plan.intento_sk" })
  sfn_catch_a = { for nombre in ["ValidacionConError", "DominioConError", "LambdaValidationConError"] : nombre => [{
    ErrorEquals = ["States.ALL"],
    ResultPath  = "$.fallo",
    Next        = "Marcar${nombre}"
  }] }
  sfn_cierre = { for k, v in {
    FalloValidacion = ["ValidacionDominios", "Uno o mas dominios no pasaron la validacion: no se escribio nada en DynamoDB en este intento. Reintento: ejecucion nueva con la misma entrada; solo corre lo que no termino."],
    FalloEscritura  = ["EscrituraDominios", "Uno o mas dominios fallaron al escribir o en Validation. Reintento: ejecucion nueva con la misma entrada; solo corren los dominios que no terminaron."],
    FalloRegistro   = ["RegistroIntento", "No se pudo registrar el intento en Metadata & Control."]
  } : k => { Type = "Pass", Result = { error = v[0], causa = v[1] }, ResultPath = "$.cierre", Next = "CerrarIntentoFallido" } }

  sfn_estados_delta_reintentos = {
    # LeerTablaVigente y SinTablaVigente son los de siempre; HayTablaVigente sigue a la orden.
    # (try: sin tabla de control estos locals no existen y este mapa no se usa)
    LeerTablaVigente = try(local.sfn_estados_puntero["LeerTablaVigente"], {}),
    SinTablaVigente  = try(local.sfn_estados_puntero["SinTablaVigente"], {}),
    HayTablaVigente = merge(try(local.sfn_estados_puntero["HayTablaVigente"], {}), {
      Choices = [merge(try(local.sfn_estados_puntero["HayTablaVigente"].Choices[0], {}), { Next = "LeerUltimoAplicado" })]
    }),

    LeerUltimoAplicado = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:getItem",
      Parameters = {
        TableName      = local.sfn_ctl_tabla,
        Key            = { (local.sfn_ctl_pk) = { S = "DELTA#APLICADO" }, (local.sfn_ctl_sk) = { S = "ULTIMO" } },
        ConsistentRead = true
      },
      ResultPath = "$.aplicado",
      Retry      = local.sfn_ddb_retry,
      Next       = "RevisarOrden"
    },
    RevisarOrden = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices = [{
        Condition = "{% $exists($states.input.aplicado.Item.run_id.S) and $states.input.lectura.manifiesto.run_id < $states.input.aplicado.Item.run_id.S %}",
        Next      = "DeltaAnteriorAlAplicado"
      }],
      Default = "TomarCandado"
    },
    DeltaAnteriorAlAplicado = {
      Type  = "Fail",
      Error = "DeltaAnteriorAlAplicado",
      Cause = "El run_id es anterior al ultimo DELTA aplicado (DELTA#APLICADO / ULTIMO): cargarlo revertiria datos. No se lanzo ningun Glue."
    },

    TomarCandado = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:putItem",
      Parameters = {
        TableName = local.sfn_ctl_tabla,
        Item = merge(local.sfn_llave_candado, {
          execution_arn = { "S.$" = "$$.Execution.Id" },
          inicio        = { "S.$" = "$$.State.EnteredTime" }
        }),
        ConditionExpression      = "attribute_not_exists(#pk)",
        ExpressionAttributeNames = { "#pk" = local.sfn_ctl_pk }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["DynamoDB.ConditionalCheckFailedException"], ResultPath = null, Next = "LeerCandado" }],
      Next       = "LeerUltimoIntento"
    },
    LeerCandado = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:getItem",
      Parameters = {
        TableName      = local.sfn_ctl_tabla,
        Key            = local.sfn_llave_candado,
        ConsistentRead = true
      },
      ResultPath = "$.candado",
      Retry      = local.sfn_ddb_retry,
      Next       = "HayCandadoPrevio"
    },
    HayCandadoPrevio = {
      Type    = "Choice",
      Choices = [{ Variable = "$.candado.Item.execution_arn.S", IsPresent = true, Next = "DescribirEjecucionPrevia" }],
      Default = "TomarCandado"
    },
    # Si la ejecucion que tiene el candado ya no corre (fallo, abortada), se toma.
    DescribirEjecucionPrevia = {
      Type           = "Task",
      Resource       = "arn:aws:states:::aws-sdk:sfn:describeExecution",
      Parameters     = { "ExecutionArn.$" = "$.candado.Item.execution_arn.S" },
      ResultSelector = { "status.$" = "$.Status" },
      ResultPath     = "$.previa",
      Catch          = [{ ErrorEquals = ["Sfn.ExecutionDoesNotExistException"], ResultPath = "$.previa", Next = "ForzarCandado" }],
      Next           = "EjecucionPreviaCorriendo"
    },
    EjecucionPreviaCorriendo = {
      Type    = "Choice",
      Choices = [{ Variable = "$.previa.status", StringEquals = "RUNNING", Next = "DeltaEnCurso" }],
      Default = "ForzarCandado"
    },
    ForzarCandado = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:putItem",
      Parameters = {
        TableName = local.sfn_ctl_tabla,
        Item = merge(local.sfn_llave_candado, {
          execution_arn = { "S.$" = "$$.Execution.Id" },
          inicio        = { "S.$" = "$$.State.EnteredTime" }
        }),
        ConditionExpression       = "execution_arn = :previa",
        ExpressionAttributeValues = { ":previa" = { "S.$" = "$.candado.Item.execution_arn.S" } }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["DynamoDB.ConditionalCheckFailedException"], ResultPath = null, Next = "DeltaEnCurso" }],
      Next       = "LeerUltimoIntento"
    },
    DeltaEnCurso = {
      Type  = "Fail",
      Error = "DeltaEnCurso",
      Cause = "Otra ejecucion de este mismo run_id esta corriendo (DELTA#<run_id> / CANDADO). Esta no toco nada."
    },

    LeerUltimoIntento = {
      Type     = "Task",
      Resource = "arn:aws:states:::aws-sdk:dynamodb:query",
      Parameters = {
        TableName                = local.sfn_ctl_tabla,
        KeyConditionExpression   = "#pk = :pk AND begins_with(#sk, :pre)",
        ExpressionAttributeNames = { "#pk" = local.sfn_ctl_pk, "#sk" = local.sfn_ctl_sk },
        ExpressionAttributeValues = {
          ":pk"  = { "S.$" = "States.Format('DELTA#{}', $.lectura.manifiesto.run_id)" },
          ":pre" = { S = "INTENTO#" }
        },
        ScanIndexForward = false,
        Limit            = 1,
        ConsistentRead   = true
      },
      ResultSelector = { "items.$" = "$.Items" },
      ResultPath     = "$.previo",
      Retry = [{
        ErrorEquals     = ["DynamoDb.ProvisionedThroughputExceededException", "DynamoDb.ThrottlingException", "DynamoDb.InternalServerErrorException", "DynamoDb.RequestLimitExceededException"],
        IntervalSeconds = 2,
        MaxAttempts     = 4,
        BackoffRate     = 2
      }],
      Next = "PlanearIntento"
    },
    PlanearIntento = {
      Type          = "Pass",
      QueryLanguage = "JSONata",
      Output        = local.sfn_planear_intento,
      Next          = "PlanValido"
    },
    PlanValido = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices       = [{ Condition = "{% $states.input.plan.abortar = 'TablaVigenteCambio' %}", Next = "LiberarCandadoAbortar" }],
      Default       = "RegistrarIntento"
    },
    LiberarCandadoAbortar = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:deleteItem",
      Parameters = {
        TableName                 = local.sfn_ctl_tabla,
        Key                       = local.sfn_llave_candado,
        ConditionExpression       = "execution_arn = :yo",
        ExpressionAttributeValues = { ":yo" = { "S.$" = "$$.Execution.Id" } }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "TablaVigenteCambio" }],
      Next       = "TablaVigenteCambio"
    },
    TablaVigenteCambio = {
      Type  = "Fail",
      Error = "TablaVigenteCambio",
      Cause = "Entre el intento anterior y este cambio la tabla vigente (entro un FULL). Lo ya escrito quedo en la tabla anterior: este DELTA no se reintenta. No se lanzo ningun Glue."
    },
    RegistrarIntento = {
      Type          = "Task",
      QueryLanguage = "JSONata",
      Resource      = "arn:aws:states:::dynamodb:putItem",
      Arguments = {
        TableName                = local.sfn_ctl_tabla,
        Item                     = local.sfn_item_intento,
        ConditionExpression      = "attribute_not_exists(#sk)",
        ExpressionAttributeNames = { "#sk" = local.sfn_ctl_sk }
      },
      Output = "{% $states.input %}",
      Retry  = local.sfn_ddb_retry,
      Catch  = [{ ErrorEquals = ["States.ALL"], Output = "{% $states.input %}", Next = "FalloRegistro" }],
      Next   = "HayQueValidar"
    },
    HayQueValidar = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices       = [{ Condition = "{% $count($states.input.plan.a_validar) > 0 %}", Next = "ValidarDominios" }],
      Default       = "HayQueEscribir"
    },

    # Fase 1: solo los dominios que no validaron en un intento anterior.
    ValidarDominios = merge(local.sfn_map_comun, {
      ItemsPath    = "$.plan.a_validar",
      ItemSelector = local.sfn_item_dominio_r,
      ItemProcessor = {
        ProcessorConfig = local.sfn_map_procesador,
        StartAt         = "ValidarDominio",
        States = {
          ValidarDominio = merge(local.sfn_glue_task, {
            Parameters = merge(local.sfn_glue_task.Parameters, { Arguments = merge(local.sfn_glue_args, { "--modo" = "validar" }) }),
            Catch      = local.sfn_catch_a["ValidacionConError"],
            Next       = "MarcarValidado"
          }),
          MarcarValidado = merge(local.sfn_marcar_dominio["VALIDADO"], {
            Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.fallo", Next = "ValidacionConError" }],
            Next  = "DominioValidado"
          }),
          DominioValidado = {
            Type       = "Pass",
            Parameters = { "dominio.$" = "$.dominio.nombre", estado = "OK" },
            End        = true
          },
          MarcarValidacionConError = merge(local.sfn_marcar_fallo["FALLO_VALIDAR"], {
            Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "ValidacionConError" }],
            Next  = "ValidacionConError"
          }),
          ValidacionConError = local.sfn_dominio_con_error
        }
      },
      ResultPath = "$.validaciones",
      Next       = "RevisarValidaciones"
    }),
    RevisarValidaciones = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices = [{
        Condition = "{% $count($states.input.validaciones) = $count($states.input.plan.a_validar) and $count($states.input.validaciones[estado != 'OK']) = 0 %}",
        Next      = "HayQueEscribir"
      }],
      Default = "FalloValidacion"
    },
    HayQueEscribir = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices       = [{ Condition = "{% $count($states.input.plan.a_escribir) > 0 %}", Next = "EscribirDominios" }],
      Default       = "CerrarIntentoOk"
    },

    # Fase 2: escribe lo validado (de este intento o de uno anterior) y, si la
    # escritura ya habia terminado, solo repite la Lambda Validation.
    EscribirDominios = merge(local.sfn_map_comun, {
      ItemsPath    = "$.plan.a_escribir",
      ItemSelector = local.sfn_item_dominio_r,
      ItemProcessor = {
        ProcessorConfig = local.sfn_map_procesador,
        StartAt         = "SoloValidation",
        States = {
          SoloValidation = {
            Type    = "Choice",
            Choices = [{ Variable = "$.dominio.accion", StringEquals = "SOLO_VALIDATION", Next = "Validation" }],
            Default = "EscribirDominio"
          },
          EscribirDominio = merge(local.sfn_glue_task, {
            Parameters = merge(local.sfn_glue_task.Parameters, { Arguments = local.sfn_glue_args_escribir }),
            Catch      = local.sfn_catch_a["DominioConError"],
            Next       = "MarcarEscrito"
          }),
          MarcarEscrito = merge(local.sfn_marcar_dominio["ESCRITO"], {
            Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.fallo", Next = "DominioConError" }],
            Next  = "Validation"
          }),
          # Mismo payload de siempre para la Lambda Validation.
          Validation = {
            Type     = "Task",
            Resource = "arn:aws:states:::lambda:invoke",
            Parameters = {
              FunctionName = local.arns.lambda_validation,
              Payload = {
                "run_id.$"     = "$.run_id",
                "tipo_carga.$" = "$.tipo_carga",
                dominio = {
                  "nombre.$"              = "$.dominio.nombre",
                  "s3_path.$"             = "$.dominio.s3_path",
                  "registros_esperados.$" = "$.dominio.registros_esperados"
                }
              }
            },
            ResultSelector = { "resultado.$" = "$.Payload" },
            ResultPath     = "$.validacion",
            Retry          = local.sfn_lambda_retry,
            Catch          = local.sfn_catch_a["LambdaValidationConError"],
            Next           = "ValidationAprobada"
          },
          # Validation respondio pero rechazo el dominio (conteos): el siguiente
          # intento lo vuelve a escribir. RevisarEscrituras lo cuenta como fallo.
          ValidationAprobada = {
            Type = "Choice",
            Choices = [{
              And  = [{ Variable = "$.validacion.resultado.estado", IsPresent = true }, { Not = { Variable = "$.validacion.resultado.estado", StringEquals = "OK" } }],
              Next = "MarcarValidationRechazada"
            }],
            Default = "MarcarExito"
          },
          MarcarValidationRechazada = {
            Type     = "Task",
            Resource = "arn:aws:states:::dynamodb:updateItem",
            Parameters = {
              TableName                = local.sfn_ctl_tabla,
              Key                      = local.sfn_llave_intento_rama,
              UpdateExpression         = "SET #d = :e, #de = :m",
              ExpressionAttributeNames = { "#d.$" = "$.dominio.nombre", "#de.$" = "States.Format('{}_error', $.dominio.nombre)" },
              ExpressionAttributeValues = {
                ":e" = { S = "FALLO_ESCRIBIR" },
                ":m" = { "S.$" = "States.Format('Validation rechazo el dominio: {}', States.JsonToString($.validacion.resultado))" }
              }
            },
            ResultPath = null,
            Retry      = local.sfn_ddb_retry,
            Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "DominioEscrito" }],
            Next       = "DominioEscrito"
          },
          MarcarExito = merge(local.sfn_marcar_dominio["EXITO"], {
            Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.fallo", Next = "LambdaValidationConError" }],
            Next  = "DominioEscrito"
          }),
          DominioEscrito = {
            Type = "Pass",
            Parameters = {
              "dominio.$"    = "$.dominio.nombre",
              estado         = "OK",
              "validacion.$" = "$.validacion.resultado"
            },
            End = true
          },
          MarcarDominioConError = merge(local.sfn_marcar_fallo["FALLO_ESCRIBIR"], {
            Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "DominioConError" }],
            Next  = "DominioConError"
          }),
          DominioConError = local.sfn_dominio_con_error,
          # La escritura termino: el dominio queda ESCRITO y el siguiente intento solo repite Validation.
          MarcarLambdaValidationConError = merge(local.sfn_marcar_fallo["ESCRITO"], {
            Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "LambdaValidationConError" }],
            Next  = "LambdaValidationConError"
          }),
          LambdaValidationConError = local.sfn_dominio_con_error
        }
      },
      ResultPath = "$.escrituras",
      Next       = "RevisarEscrituras"
    }),
    RevisarEscrituras = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices = [{
        Condition = "{% $count($states.input.escrituras) = $count($states.input.plan.a_escribir) and $count($states.input.escrituras[estado != 'OK' or ($exists(validacion.estado) and validacion.estado != 'OK')]) = 0 %}",
        Next      = "CerrarIntentoOk"
      }],
      Default = "FalloEscritura"
    },

    # ---- Cierre OK ----
    CerrarIntentoOk = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:updateItem",
      Parameters = {
        TableName                 = local.sfn_ctl_tabla,
        Key                       = local.sfn_llave_intento,
        UpdateExpression          = "SET estado_general = :e, fin = :f",
        ExpressionAttributeValues = { ":e" = { S = "EXITO" }, ":f" = { "S.$" = "$$.State.EnteredTime" } }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Next       = "MarcarAplicado"
    },
    # Nunca hacia atras: si ya hay uno posterior aplicado, se deja.
    MarcarAplicado = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:putItem",
      Parameters = {
        TableName = local.sfn_ctl_tabla,
        Item = {
          (local.sfn_ctl_pk) = { S = "DELTA#APLICADO" },
          (local.sfn_ctl_sk) = { S = "ULTIMO" },
          run_id             = { "S.$" = "$.lectura.manifiesto.run_id" },
          intento_sk         = { "S.$" = "$.plan.intento_sk" },
          execution_arn      = { "S.$" = "$$.Execution.Id" },
          fin                = { "S.$" = "$$.State.EnteredTime" }
        },
        ConditionExpression       = "attribute_not_exists(run_id) OR run_id <= :r",
        ExpressionAttributeValues = { ":r" = { "S.$" = "$.lectura.manifiesto.run_id" } }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["DynamoDB.ConditionalCheckFailedException"], ResultPath = null, Next = "LiberarCandado" }],
      Next       = "LiberarCandado"
    },
    LiberarCandado = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:deleteItem",
      Parameters = {
        TableName                 = local.sfn_ctl_tabla,
        Key                       = local.sfn_llave_candado,
        ConditionExpression       = "execution_arn = :yo",
        ExpressionAttributeValues = { ":yo" = { "S.$" = "$$.Execution.Id" } }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "FinDelta" }],
      Next       = "FinDelta"
    },
    FinDelta = { Type = "Succeed" },

    # ---- Cierre con fallo: el intento queda en FALLO y se suelta el candado ----
    FalloValidacion = local.sfn_cierre["FalloValidacion"],
    FalloEscritura  = local.sfn_cierre["FalloEscritura"],
    FalloRegistro   = local.sfn_cierre["FalloRegistro"],
    CerrarIntentoFallido = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:updateItem",
      Parameters = {
        TableName        = local.sfn_ctl_tabla,
        Key              = local.sfn_llave_intento,
        UpdateExpression = "SET estado_general = :e, fin = :f, error_general = :m",
        ExpressionAttributeValues = {
          ":e" = { S = "FALLO" },
          ":f" = { "S.$" = "$$.State.EnteredTime" },
          ":m" = { "S.$" = "$.cierre.error" }
        }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "LiberarCandadoFallo" }],
      Next       = "LiberarCandadoFallo"
    },
    LiberarCandadoFallo = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:deleteItem",
      Parameters = {
        TableName                 = local.sfn_ctl_tabla,
        Key                       = local.sfn_llave_candado,
        ConditionExpression       = "execution_arn = :yo",
        ExpressionAttributeValues = { ":yo" = { "S.$" = "$$.Execution.Id" } }
      },
      ResultPath = null,
      Retry      = local.sfn_ddb_retry,
      Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = "DeltaFallido" }],
      Next       = "DeltaFallido"
    },
    DeltaFallido = {
      Type      = "Fail",
      ErrorPath = "$.cierre.error",
      CausePath = "$.cierre.causa"
    }
  }

  # (jsondecode/jsonencode: un condicional entre objetos de forma distinta no tipa en Terraform)
  sfn_estados_delta_final = jsondecode(local.sfn_reintentos ? jsonencode(local.sfn_estados_delta_reintentos) : jsonencode(local.sfn_estados_delta))
}
