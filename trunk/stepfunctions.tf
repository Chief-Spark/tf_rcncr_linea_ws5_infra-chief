# Step Function "Update RecMaster" (recurso nativo: no hay libreria confirmada).
#
# La dispara el CTL final (<novedades_prefix><run_id>/<ctl_final_name>):
#   1. Lee el CTL final (run_id, tipo_carga, dominios = las 7 tablas).
#   2. Segun tipo_carga:
#      FULL  -> S3 Import de <novedades_prefix><run_id>/data/ a una tabla NUEVA
#               <prefijo><run_id> (pk/sk texto) -> espera a que termine ->
#               etiqueta la tabla -> Validation (cambia el puntero en Metadata &
#               Control y devuelve la tabla anterior) -> espera -> borra la
#               tabla anterior.
#      DELTA -> lee una vez el puntero de Metadata & Control (sin tabla
#               vigente no lanza ningun Glue) -> ordena los dominios por
#               registros_esperados, de mayor a menor, y les pone la capacidad
#               de var.sfn_dominios -> Distributed Map, sfn_max_concurrency a la
#               vez: Glue (upsert en la tabla vigente) -> Validation. Con
#               sfn_delta_dos_fases = true, antes valida los 7 sin escribir.
#               Cada rama atrapa su error: un dominio que falla no corta a los
#               demas, y al final se revisan todos.
#      Nada de lo DELTA toca los estados FULL.
# Contrato con Validation en FULL: responde {"estado": "OK"|"ERROR",
# "tabla_anterior": "<nombre>"|null}. Solo se borra una tabla con el prefijo
# de reconocer_master y distinta de la nueva.
locals {
  # Nombre de la tabla FULL: reconocer_master_<lote>_<tipo_carga> (lote del .val,
  # que el exportador pone en el CTL). Sin lote (CTL viejo o corrida manual sin
  # lote) cae al run_id. OJO: relanzar el MISMO lote choca con la tabla que ya
  # existe (el import falla con ResourceInUse): cada FULL usa un lote nuevo.
  sfn_tabla_lote  = "States.Format('${var.dynamodb_reconocer_master_prefix}{}_{}', $.lectura.manifiesto.lote, $.lectura.manifiesto.tipo_carga)"
  sfn_tabla_nueva = "States.Format('${var.dynamodb_reconocer_master_prefix}{}', $.lectura.manifiesto.run_id)"

  # Tags de la tabla que crea el S3 Import (el Import no acepta tags al crear).
  sfn_tabla_tags = [for k, v in local.default_tags : { Key = k, Value = v }]

  sfn_lambda_retry = [{
    ErrorEquals     = ["Lambda.ServiceException", "Lambda.AWSLambdaException", "Lambda.SdkClientException", "Lambda.TooManyRequestsException"],
    IntervalSeconds = 2,
    MaxAttempts     = 3,
    BackoffRate     = 2
  }]

  sfn_import_table_params = merge(
    {
      "TableName.$" = "$.tabla_nueva.nombre",
      AttributeDefinitions = [
        { AttributeName = "pk", AttributeType = "S" },
        { AttributeName = "sk", AttributeType = "S" }
      ],
      KeySchema = [
        { AttributeName = "pk", KeyType = "HASH" },
        { AttributeName = "sk", KeyType = "RANGE" }
      ],
      BillingMode = "PAY_PER_REQUEST"
    },
    local.kms_enabled ? {
      # En la integracion aws-sdk de Step Functions los acronimos van como palabra:
      # SseSpecification / SseType / KmsMasterKeyId (build 75086).
      SseSpecification = { Enabled = true, SseType = "KMS", KmsMasterKeyId = local.kms_key_arn }
    } : {}
  )

  # ---- Solo DELTA (los locals de arriba son del FULL y no cambian) ----
  sfn_dominios_cfg = jsonencode(var.sfn_dominios)
  # Un dominio que no este en var.sfn_dominios usa la capacidad de var.glue_job
  # y orden 99 (en un empate va de ultimo).
  sfn_dominio_defecto = jsonencode({
    orden             = 99
    worker_type       = var.glue_job.worker_type
    number_of_workers = var.glue_job.number_of_workers
  })
  # JSONata: a cada dominio del manifiesto le agrega su capacidad y los ordena
  # por registros_esperados de mayor a menor (el que mas escribe arranca primero).
  # Si dos empatan, va primero el de menor `orden` de var.sfn_dominios.
  # El comparador de $sort devuelve true cuando $l debe ir DESPUES de $r.
  sfn_preparar_dominios = "{% ( $cfg := ${local.sfn_dominios_cfg}; $def := ${local.sfn_dominio_defecto}; $ds := $append([], $map($states.input.lectura.manifiesto.dominios, function($d) { $merge([$d, $exists($lookup($cfg, $d.nombre)) ? $lookup($cfg, $d.nombre) : $def, {'peso': $number($string($d.registros_esperados))}]) })); $merge([$states.input, {'dominios_preparados': $append([], $sort($ds, function($l, $r) { $l.peso < $r.peso or ($l.peso = $r.peso and $l.orden > $r.orden) }))}]) ) %}"

  # Con tabla de control, la tabla vigente se lee UNA vez (LeerTablaVigente) y
  # viaja a los 7 Glue en --tabla_vigente: todos escriben en la misma tabla
  # aunque el puntero cambie a mitad de la corrida. Sin tabla de control, el
  # argumento no va y el Glue lee el puntero por su cuenta.
  # (jsondecode/jsonencode: un condicional entre objetos de forma distinta no tipa en Terraform)
  sfn_con_vigente = var.dynamodb_metadata_control_table != ""
  sfn_item_dominio = merge({
    "run_id.$"     = "$.lectura.manifiesto.run_id",
    "tipo_carga.$" = "$.lectura.manifiesto.tipo_carga",
    "dominio.$"    = "$$.Map.Item.Value"
  }, jsondecode(local.sfn_con_vigente ? jsonencode({ "tabla_vigente.$" = "$.vigente.tabla_activa" }) : "{}"))

  sfn_glue_args = merge({
    "--run_id.$"              = "$.run_id",
    "--tipo_carga.$"          = "$.tipo_carga",
    "--dominio.$"             = "$.dominio.nombre",
    "--s3_path.$"             = "$.dominio.s3_path",
    "--registros_esperados.$" = "States.Format('{}', $.dominio.registros_esperados)"
  }, jsondecode(local.sfn_con_vigente ? jsonencode({ "--tabla_vigente.$" = "$.tabla_vigente" }) : "{}"))
  # (jsondecode/jsonencode: un condicional entre objetos de forma distinta no tipa en Terraform)
  sfn_glue_args_escribir = merge(local.sfn_glue_args, jsondecode(var.sfn_delta_dos_fases ? jsonencode({
    "--modo"                  = "escribir",
    "--wcu_objetivo"          = tostring(var.glue_wcu_objetivo),
    "--particiones_escritura" = tostring(var.glue_particiones_escritura)
  }) : "{}"))

  sfn_glue_retry = [{
    ErrorEquals     = ["Glue.ConcurrentRunsExceededException", "Glue.ThrottlingException"],
    IntervalSeconds = 60,
    MaxAttempts     = 3,
    BackoffRate     = 2
  }]
  sfn_catch_dominio = [{
    ErrorEquals = ["States.ALL"],
    ResultPath  = "$.fallo",
    Next        = "DominioConError"
  }]
  # Step Functions exige nombres de estado UNICOS en toda la maquina, tambien
  # dentro de los Map: la fase de validacion usa su propio estado de error.
  sfn_catch_validacion = [{
    ErrorEquals = ["States.ALL"],
    ResultPath  = "$.fallo",
    Next        = "ValidacionConError"
  }]
  sfn_dominio_con_error = {
    Type = "Pass",
    Parameters = {
      "dominio.$" = "$.dominio.nombre",
      estado      = "ERROR",
      "error.$"   = "$.fallo.Error",
      "causa.$"   = "$.fallo.Cause"
    },
    End = true
  }
  sfn_glue_task = {
    Type     = "Task",
    Resource = "arn:aws:states:::glue:startJobRun.sync",
    Parameters = {
      JobName             = local.names.glue_transform,
      "WorkerType.$"      = "$.dominio.worker_type",
      "NumberOfWorkers.$" = "$.dominio.number_of_workers"
    },
    ResultPath = null,
    Retry      = local.sfn_glue_retry,
    Catch      = local.sfn_catch_dominio
  }
  sfn_map_comun = {
    Type           = "Map",
    ItemsPath      = "$.dominios_preparados",
    MaxConcurrency = var.sfn_max_concurrency,
    ItemSelector   = local.sfn_item_dominio
  }
  sfn_map_procesador = { Mode = "DISTRIBUTED", ExecutionType = "STANDARD" }

  # Estados DELTA. El primero depende de si hay tabla de control declarada.
  sfn_delta_inicio        = var.dynamodb_metadata_control_table != "" ? "LeerTablaVigente" : "PrepararDominios"
  sfn_delta_tras_preparar = var.sfn_delta_dos_fases ? "ValidarDominios" : "EscribirDominios"

  sfn_estados_puntero = jsondecode(var.dynamodb_metadata_control_table == "" ? "{}" : jsonencode({
    LeerTablaVigente = {
      Type     = "Task",
      Resource = "arn:aws:states:::dynamodb:getItem",
      Parameters = {
        TableName = var.dynamodb_metadata_control_table,
        Key = {
          (var.dynamodb_metadata_control_keys.pk) = { S = "VERSION#GLOBAL" },
          (var.dynamodb_metadata_control_keys.sk) = { S = "ACTIVA" }
        },
        ConsistentRead = true
      },
      ResultSelector = { "tabla_activa.$" = "$.Item.tabla_activa.S" },
      ResultPath     = "$.vigente",
      Retry = [{
        ErrorEquals     = ["States.TaskFailed"],
        IntervalSeconds = 2,
        MaxAttempts     = 3,
        BackoffRate     = 2
      }],
      Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.fallo_puntero", Next = "SinTablaVigente" }],
      Next  = "HayTablaVigente"
    },
    HayTablaVigente = {
      Type = "Choice",
      Choices = [{
        Variable      = "$.vigente.tabla_activa",
        StringMatches = "${var.dynamodb_reconocer_master_prefix}*",
        Next          = "PrepararDominios"
      }],
      Default = "SinTablaVigente"
    },
    SinTablaVigente = {
      Type  = "Fail",
      Error = "SinTablaVigente",
      Cause = "Metadata & Control no tiene puntero VERSION#GLOBAL / ACTIVA hacia una tabla reconocer_master_*: falta una carga FULL. No se lanzo ningun Glue."
    }
  }))

  sfn_estados_validar = jsondecode(!var.sfn_delta_dos_fases ? "{}" : jsonencode({
    ValidarDominios = merge(local.sfn_map_comun, {
      ItemProcessor = {
        ProcessorConfig = local.sfn_map_procesador,
        StartAt         = "ValidarDominio",
        States = {
          ValidarDominio = merge(local.sfn_glue_task, {
            Parameters = merge(local.sfn_glue_task.Parameters, { Arguments = merge(local.sfn_glue_args, { "--modo" = "validar" }) }),
            Catch      = local.sfn_catch_validacion,
            Next       = "DominioValidado"
          }),
          DominioValidado = {
            Type       = "Pass",
            Parameters = { "dominio.$" = "$.dominio.nombre", estado = "OK" },
            End        = true
          },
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
        Condition = "{% $count($states.input.validaciones) = $count($states.input.dominios_preparados) and $count($states.input.validaciones[estado != 'OK']) = 0 %}",
        Next      = "EscribirDominios"
      }],
      Default = "ValidacionDominios"
    },
    ValidacionDominios = {
      Type  = "Fail",
      Error = "ValidacionDominios",
      Cause = "Uno o mas dominios no pasaron la validacion: no se escribio nada en DynamoDB."
    }
  }))

  sfn_estados_delta = merge(local.sfn_estados_puntero, local.sfn_estados_validar, {
    PrepararDominios = {
      Type          = "Pass",
      QueryLanguage = "JSONata",
      Output        = local.sfn_preparar_dominios,
      Next          = local.sfn_delta_tras_preparar
    },
    EscribirDominios = merge(local.sfn_map_comun, {
      ItemProcessor = {
        ProcessorConfig = local.sfn_map_procesador,
        StartAt         = "EscribirDominio",
        States = {
          EscribirDominio = merge(local.sfn_glue_task, {
            Parameters = merge(local.sfn_glue_task.Parameters, { Arguments = local.sfn_glue_args_escribir }),
            Next       = "Validation"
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
            Catch          = local.sfn_catch_dominio,
            Next           = "DominioEscrito"
          },
          DominioEscrito = {
            Type = "Pass",
            Parameters = {
              "dominio.$"    = "$.dominio.nombre",
              estado         = "OK",
              "validacion.$" = "$.validacion.resultado"
            },
            End = true
          },
          DominioConError = local.sfn_dominio_con_error
        }
      },
      ResultPath = "$.escrituras",
      Next       = "RevisarEscrituras"
    }),
    RevisarEscrituras = {
      Type          = "Choice",
      QueryLanguage = "JSONata",
      Choices = [{
        Condition = "{% $count($states.input.escrituras) = $count($states.input.dominios_preparados) and $count($states.input.escrituras[estado != 'OK' or ($exists(validacion.estado) and validacion.estado != 'OK')]) = 0 %}",
        Next      = "FinDelta"
      }],
      Default = "EscrituraDominios"
    },
    EscrituraDominios = {
      Type  = "Fail",
      Error = "EscrituraDominios",
      Cause = "Uno o mas dominios fallaron al escribir o en Validation. Los demas pudieron escribir: relanzar el run es seguro (cada escritura reemplaza el mismo pk + sk)."
    },
    FinDelta = { Type = "Succeed" }
  })
}

resource "aws_cloudwatch_log_group" "sfn_updrecmaster" {
  name              = "/aws/vendedlogs/states/${local.names.sfn_updrecmaster}"
  retention_in_days = 90
  kms_key_id        = local.kms_key_arn
}

resource "aws_sfn_state_machine" "updrecmaster" {
  name     = local.names.sfn_updrecmaster
  role_arn = module.sfn_updrecmaster_role.role_arn

  definition = jsonencode({
    Comment = "Actualiza reconocer_master a partir del CTL final publicado en Triggers_reconocer (FULL: S3 Import, DELTA: Glue)",
    StartAt = "LeerCtlFinal",
    # Estados FULL (sin cambios) + estados DELTA (local.sfn_estados_delta, o con
    # reintento por dominio si var.sfn_delta_reintentos: stepfunctions-delta-reintentos.tf).
    States = merge({
      LeerCtlFinal = {
        Type     = "Task",
        Resource = "arn:aws:states:::aws-sdk:s3:getObject",
        Parameters = {
          "Bucket.$" = "$.detail.bucket.name",
          "Key.$"    = "$.detail.object.key"
        },
        ResultSelector = {
          "manifiesto.$" = "States.StringToJson($.Body)"
        },
        ResultPath = "$.lectura",
        Next       = "TipoDeCarga"
      },
      TipoDeCarga = {
        Type = "Choice",
        Choices = [{
          Variable     = "$.lectura.manifiesto.tipo_carga",
          StringEquals = "FULL",
          Next         = "NombreTablaNueva"
        }],
        Default = local.sfn_delta_inicio
      },

      # ---------------- FULL ----------------
      NombreTablaNueva = {
        Type = "Choice",
        Choices = [{
          And = [
            { Variable = "$.lectura.manifiesto.lote", IsPresent = true },
            { Variable = "$.lectura.manifiesto.lote", IsString = true },
            { Not = { Variable = "$.lectura.manifiesto.lote", StringEquals = "" } }
          ],
          Next = "NombreTablaPorLote"
        }],
        Default = "NombreTablaPorRunId"
      },
      NombreTablaPorLote = {
        Type       = "Pass",
        Parameters = { "nombre.$" = local.sfn_tabla_lote },
        ResultPath = "$.tabla_nueva",
        Next       = "ImportarTabla"
      },
      NombreTablaPorRunId = {
        Type       = "Pass",
        Parameters = { "nombre.$" = local.sfn_tabla_nueva },
        ResultPath = "$.tabla_nueva",
        Next       = "ImportarTabla"
      },
      ImportarTabla = {
        Type     = "Task",
        Resource = "arn:aws:states:::aws-sdk:dynamodb:importTable",
        Parameters = {
          "ClientToken.$" = "$.lectura.manifiesto.run_id",
          S3BucketSource = {
            "S3Bucket.$"    = "$.detail.bucket.name",
            "S3KeyPrefix.$" = "States.Format('${var.novedades_prefix}{}/data/', $.lectura.manifiesto.run_id)"
          },
          InputFormat             = "CSV",
          InputCompressionType    = "GZIP",
          TableCreationParameters = local.sfn_import_table_params
        },
        ResultSelector = {
          "import_arn.$" = "$.ImportTableDescription.ImportArn",
          "table_arn.$"  = "$.ImportTableDescription.TableArn"
        },
        ResultPath = "$.importacion",
        Next       = "EsperarImport"
      },
      EsperarImport = {
        Type    = "Wait",
        Seconds = var.sfn_import_poll_seconds,
        Next    = "RevisarImport"
      },
      RevisarImport = {
        Type     = "Task",
        Resource = "arn:aws:states:::aws-sdk:dynamodb:describeImport",
        Parameters = {
          "ImportArn.$" = "$.importacion.import_arn"
        },
        ResultSelector = {
          "descripcion.$" = "$.ImportTableDescription"
        },
        ResultPath = "$.importacion.estado",
        Next       = "ImportTermino"
      },
      ImportTermino = {
        Type = "Choice",
        Choices = [
          {
            Variable     = "$.importacion.estado.descripcion.ImportStatus",
            StringEquals = "COMPLETED",
            Next         = "EtiquetarTabla"
          },
          {
            Variable     = "$.importacion.estado.descripcion.ImportStatus",
            StringEquals = "IN_PROGRESS",
            Next         = "EsperarImport"
          }
        ],
        Default = "ImportFallido"
      },
      ImportFallido = {
        Type  = "Fail",
        Error = "ImportFallido",
        Cause = "El S3 Import no termino en COMPLETED (CANCELLED o FAILED). Revisar el log del Import en CloudWatch."
      },
      EtiquetarTabla = {
        Type     = "Task",
        Resource = "arn:aws:states:::aws-sdk:dynamodb:tagResource",
        Parameters = {
          "ResourceArn.$" = "$.importacion.table_arn",
          Tags            = local.sfn_tabla_tags
        },
        ResultPath = null,
        Next       = "ValidarFull"
      },
      ValidarFull = {
        Type     = "Task",
        Resource = "arn:aws:states:::lambda:invoke",
        Parameters = {
          FunctionName = local.arns.lambda_validation,
          Payload = {
            "run_id.$"      = "$.lectura.manifiesto.run_id",
            "tipo_carga.$"  = "$.lectura.manifiesto.tipo_carga",
            "dominios.$"    = "$.lectura.manifiesto.dominios",
            "tabla_nueva.$" = "$.tabla_nueva.nombre",
            "importacion.$" = "$.importacion.estado.descripcion"
          }
        },
        ResultSelector = {
          "resultado.$" = "$.Payload"
        },
        ResultPath = "$.validacion",
        Retry      = local.sfn_lambda_retry,
        Next       = "ValidacionFullOk"
      },
      ValidacionFullOk = {
        Type = "Choice",
        Choices = [{
          Variable     = "$.validacion.resultado.estado",
          StringEquals = "OK",
          Next         = "HayTablaAnterior"
        }],
        Default = "ValidacionFallida"
      },
      ValidacionFallida = {
        Type  = "Fail",
        Error = "ValidacionFallida",
        Cause = "La Validation no aprobo la carga FULL: el puntero no se cambio y la tabla nueva queda para revision."
      },
      HayTablaAnterior = {
        Type = "Choice",
        Choices = [{
          And = [
            { Variable = "$.validacion.resultado.tabla_anterior", IsPresent = true },
            { Variable = "$.validacion.resultado.tabla_anterior", IsString = true },
            { Variable = "$.validacion.resultado.tabla_anterior", StringMatches = "${var.dynamodb_reconocer_master_prefix}*" },
            { Not = { Variable = "$.validacion.resultado.tabla_anterior", StringEqualsPath = "$.tabla_nueva.nombre" } }
          ],
          Next = "EsperarAntesDeBorrar"
        }],
        Default = "Fin"
      },
      EsperarAntesDeBorrar = {
        Type    = "Wait",
        Seconds = var.sfn_delete_wait_seconds,
        Next    = "BorrarTablaAnterior"
      },
      BorrarTablaAnterior = {
        Type     = "Task",
        Resource = "arn:aws:states:::aws-sdk:dynamodb:deleteTable",
        Parameters = {
          "TableName.$" = "$.validacion.resultado.tabla_anterior"
        },
        ResultPath = null,
        Retry = [{
          ErrorEquals     = ["DynamoDb.ResourceInUseException", "DynamoDb.LimitExceededException"],
          IntervalSeconds = 30,
          MaxAttempts     = 5,
          BackoffRate     = 2
        }],
        Catch = [{
          ErrorEquals = ["DynamoDb.ResourceNotFoundException"],
          ResultPath  = null,
          Next        = "Fin"
        }],
        Next = "Fin"
      },
      Fin = {
        Type = "Succeed"
      }
    }, local.sfn_estados_delta_final)
  })

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.sfn_updrecmaster.arn}:*"
    include_execution_data = false
    level                  = "ERROR"
  }

  tracing_configuration {
    enabled = true
  }
}
