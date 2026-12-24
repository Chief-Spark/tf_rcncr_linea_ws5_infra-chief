# Lambdas (libreria eits-tf-aws-lambda). Nombre final: <prefix>-<scope>-lambda.
#
# Codigo: se crean con un paquete PLACEHOLDER (placeholder/lambda-placeholder.zip,
# enviado directo en CreateFunction; no se sube nada a S3). El pipeline de cada
# repo de codigo publica la version real con `aws lambda update-function-code`.
# Terraform no revierte ese codigo en los siguientes builds porque no se fija
# source_code_hash. La CONFIGURACION (runtime, handler, memoria, env vars) si es
# de este repo: si el pipeline del codigo la cambia, el siguiente build la pisa.
locals {
  lambda_role_arns = merge(
    {
      authorizer    = module.lambda_authorizer_role.role_arn
      reclineacloud = module.lambda_reclineacloud_role.role_arn
      validation    = module.lambda_validation_role.role_arn
      facturacion   = module.lambda_facturacion_role.role_arn
    },
    var.enable_lotes ? {
      parseo     = module.lambda_parseo_role[0].role_arn
      consolidar = module.lambda_consolidar_role[0].role_arn
    } : {},
    var.enable_microservicios ? { microservicios = module.lambda_microservicios_role[0].role_arn } : {},
    var.enable_normalizador ? { normalizador = module.lambda_normalizador_role[0].role_arn } : {}
  )

  lambda_descriptions = {
    authorizer     = "Lambda Authorizer (Okta JWT) del API Reconocer Linea"
    reclineacloud  = "RecLineaCloud: consumo en linea de Reconocer Master"
    validation     = "Validacion de integridad de la carga de Base_Online"
    facturacion    = "Facturacion: lee la cola SQS y envia al API de facturacion electronica"
    parseo         = "Lotes: lee y valida el archivo de entrada y devuelve sus registros"
    consolidar     = "Lotes: empaqueta los PDF del lote en un ZIP"
    microservicios = "RecMicroservicios: consumo del API Ext (DX/CK) sobre Reconocer Master"
    normalizador   = "Normalizador de direcciones (JAR address-standardization de Batch, misma version)"
  }

  # Defaults por Lambda (sobreescribibles en var.lambdas). Todas en Python, como
  # las Lambdas de las guias del equipo (handler.py -> handler.lambda_handler).
  # RecLineaCloud pasa de Java a Python (decision del equipo, 2026-10-28).
  lambda_defaults = {
    authorizer = {
      runtime                        = "python3.13"
      handler                        = "handler.lambda_handler"
      memory_size                    = 256
      timeout                        = 10
      reserved_concurrent_executions = 10
    }
    reclineacloud = {
      runtime                        = "python3.13"
      handler                        = "handler.lambda_handler"
      memory_size                    = 2048
      timeout                        = 29
      reserved_concurrent_executions = 50
    }
    validation = {
      runtime                        = "python3.13"
      handler                        = "handler.lambda_handler"
      memory_size                    = 1024
      timeout                        = 300
      reserved_concurrent_executions = 7
    }
    # Un mensaje por invocacion (batch 1). El modo consolidado diario lee los
    # consumos del dia en S3 y necesita mas tiempo: 120 s. timeout x 6 <= visibility
    # timeout de la cola (720 s), como recomienda AWS para Lambdas que leen SQS.
    facturacion = {
      runtime                        = "python3.13"
      handler                        = "handler.lambda_handler"
      memory_size                    = 512
      timeout                        = 120
      reserved_concurrent_executions = 5
    }
    # Lotes: archivo de hasta 99 registros (a mediano plazo ~1.000). Repos
    # A_RCNCR_LN_PRS y A_RCNCR_LN_CNSLDR, estandar DevSecOps:
    # src/lambdas/<x>/lambda_function.py -> lambda_function.lambda_handler.
    parseo = {
      runtime                        = "python3.13"
      handler                        = "lambda_function.lambda_handler"
      memory_size                    = 512
      timeout                        = 60
      reserved_concurrent_executions = 5
    }
    consolidar = {
      runtime                        = "python3.13"
      handler                        = "lambda_function.lambda_handler"
      memory_size                    = 1024
      timeout                        = 300
      reserved_concurrent_executions = 5
    }
    # Repo A_RCNCR_LN_MCRSRVCS, estandar DevSecOps multiLambda.
    microservicios = {
      runtime                        = "python3.13"
      handler                        = "lambda_function.lambda_handler"
      memory_size                    = 1024
      timeout                        = 29
      reserved_concurrent_executions = 20
    }
    # Normalizador de direcciones: el MISMO JAR que usa Batch (repo stndrztn,
    # SimpleAddressProcessor, Java puro, DIVIPOLA/DANE embebidos) para que la
    # direccion normalizada en linea sea la misma que en Batch. ZIP y no imagen:
    # el JAR pesa ~6 MB y no usa el modelo de datos de libpostal. El handler es
    # PROVISIONAL hasta que exista el codigo (lo sobreescribe var.lambdas).
    normalizador = {
      runtime                        = "java21"
      handler                        = "com.experian.reconocer.normalizador.Handler::handleRequest"
      memory_size                    = 1024
      timeout                        = 10
      reserved_concurrent_executions = 20
    }
  }

  lambda_config = {
    for k, d in local.lambda_defaults : k => {
      for attr, value in d : attr => coalesce(try(var.lambdas[k][attr], null), value)
    }
  }

  lambda_placeholder_zip = "${path.module}/placeholder/lambda-placeholder.zip"

  # Variables de entorno de infraestructura; var.lambdas[*].environment_variables
  # agrega o sobreescribe las de negocio.
  lambda_infra_env = {
    authorizer = {}
    reclineacloud = merge(
      local.dynamodb_env,
      { SQS_FACTURACION_URL = aws_sqs_queue.facturacion.url },
      # Si la cola no acepta el consumo, RecLineaCloud lo deja aqui y entrega el reporte.
      { FACTURACION_PENDIENTES_BUCKET = module.s3_staging.s3_bucket_id },
      var.reclinea_output_bucket != "" ? { OUTPUT_BUCKET = var.reclinea_output_bucket } : {},
      var.enable_lotes ? { BUCKET_LOTES = local.names.s3_lotes } : {},
      var.validacion_identidad_role_arn != "" ? { VALIDACION_IDENTIDAD_ROLE_ARN = var.validacion_identidad_role_arn } : {}
    )
    validation = merge(local.dynamodb_env, {
      BUCKET_STAGING  = module.s3_staging.s3_bucket_id
      BUCKET_TRIGGERS = module.s3_triggers.s3_bucket_id
    })
    facturacion = merge(
      # Sin CFT habilitado, el consumo se archiva (no se borra) para reenviarlo.
      { FACTURACION_PENDIENTES_BUCKET = module.s3_staging.s3_bucket_id },
      # Idempotencia por requestId en Metadata & Control (item FACT#<requestId>).
      var.dynamodb_metadata_control_table != "" ? {
        FACTURACION_IDEMPOTENCIA_TABLE = var.dynamodb_metadata_control_table
        FACTURACION_IDEMPOTENCIA_PK    = var.dynamodb_metadata_control_keys.pk
        FACTURACION_IDEMPOTENCIA_SK    = var.dynamodb_metadata_control_keys.sk
      } : {},
      var.facturacion_api_url != "" ? { FACTURACION_API_URL = var.facturacion_api_url } : {},
      var.facturacion_cft_queue_url != "" ? { FACTURACION_CFT_QUEUE_URL = var.facturacion_cft_queue_url } : {},
      # Cola fct-queue del Golden Path Adaptador de Facturacion (Masivo Transaccional).
      var.facturacion_masivo_queue_url != "" ? { FACTURACION_MASIVO_QUEUE_URL = var.facturacion_masivo_queue_url } : {},
      var.facturacion_config != "" ? { FACTURACION_CONFIG = var.facturacion_config } : {}
    )
    parseo     = { BUCKET_LOTES = local.names.s3_lotes }
    consolidar = { BUCKET_LOTES = local.names.s3_lotes }
    # TABLE_CONTROL, TABLE_CONTROL_PK/SK y TABLE_MASTER_PREFIX, por ambiente desde los tfvars.
    microservicios = merge(
      local.dynamodb_env,
      { SQS_FACTURACION_URL = aws_sqs_queue.facturacion.url },
      var.enable_normalizador ? { NORMALIZADOR_FUNCTION_NAME = local.names.lambda_normalizador } : {}
    )
    # Arranque en frio mas corto para una funcion pequena (sin SnapStart aun).
    normalizador = { JAVA_TOOL_OPTIONS = "-XX:+TieredCompilation -XX:TieredStopAtLevel=1" }
  }
}

module "lambda" {
  source   = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-lambda.git?ref=1.11.2"
  for_each = var.enable_lambdas ? local.lambda_role_arns : {}

  prefix         = local.name_prefix
  function_scope = each.key # => dev-647096294147-rcncr-ws5-<scope>-lambda
  description    = local.lambda_descriptions[each.key]

  # Rol creado con eits-tf-aws-iam (nomenclatura BURoleFor-...), no el del modulo.
  role = each.value

  filename                       = local.lambda_placeholder_zip
  runtime                        = local.lambda_config[each.key].runtime
  handler                        = local.lambda_config[each.key].handler
  memory_size                    = local.lambda_config[each.key].memory_size
  timeout                        = local.lambda_config[each.key].timeout
  reserved_concurrent_executions = local.lambda_config[each.key].reserved_concurrent_executions
  environment_variables          = merge(local.lambda_infra_env[each.key], try(var.lambdas[each.key].environment_variables, {}))
  kms_key_arn                    = local.kms_key_arn

  tracing_config_mode               = "Active"
  vpc_config                        = var.lambda_vpc_config != null && try(contains(var.lambda_vpc_lambdas, each.key), true) ? local.lambda_vpc_config_efectiva : null
  cloudwatch_logs_retention_in_days = var.lambda_log_retention_days
  cloudwatch_logs_kms_key_arn       = local.kms_key_arn

  tags = local.default_tags
}

# La cola de facturacion dispara la Lambda de Facturacion, un mensaje a la vez.
# Si falla maxReceiveCount veces, el mensaje pasa a la DLQ.
resource "aws_lambda_event_source_mapping" "facturacion" {
  count = var.enable_lambdas ? 1 : 0

  event_source_arn = aws_sqs_queue.facturacion.arn
  function_name    = module.lambda["facturacion"].arn
  batch_size       = 1
  # Apagar deja los consumos esperando en la cola (14 dias) sin perder ninguno.
  enabled = var.facturacion_consumo_habilitado
}

# SG propio de las Lambdas en VPC. El SG compartido de la cuenta
# (onpremise-conection-sg) solo deja salir TCP 444 hacia 10.54.0.0/16 (RCT
# on-prem): sin este SG la Lambda no alcanza DynamoDB, SQS, S3 ni la API
# privada de Validacion de identidad (443).
resource "aws_security_group" "lambda_vpc" {
  count = var.lambda_vpc_id != "" ? 1 : 0

  name        = "${local.name_prefix}-lambda-vpc-sg"
  description = "Salida HTTPS de las Lambdas de Reconocer Linea"
  vpc_id      = var.lambda_vpc_id

  egress {
    description = "HTTPS a servicios AWS y APIs privadas"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = local.default_tags
}

locals {
  lambda_vpc_config_efectiva = var.lambda_vpc_config == null ? null : {
    subnet_ids         = var.lambda_vpc_config.subnet_ids
    security_group_ids = concat(var.lambda_vpc_config.security_group_ids, aws_security_group.lambda_vpc[*].id)
  }
}
