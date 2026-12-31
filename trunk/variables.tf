variable "region" {
  description = "AWS region"
  type        = string
}

variable "environment" {
  description = "Environment name (develop, qa, demo, production)"
  type        = string
}

variable "account_id" {
  description = "AWS Account ID where the stack is deployed (147)"
  type        = string
}

variable "app_id" {
  description = "Application ID for tagging"
  type        = string
}

variable "cost_string" {
  description = "Cost string for billing"
  type        = string
  default     = ""
}

variable "permissions_boundary" {
  description = "IAM permissions boundary policy name"
  type        = string
}

variable "project" {
  description = "Project identifier"
  type        = string
}

# --- Variables que exige el Golden Path Adaptador de Facturacion (DevX) ---
# El archivo que genera el formulario en modo "Basica, proyecto existente"
# (guia ESCCFT 513976999) usa stage, project_name, aws_region y tags, y
# variables.tf solo se genera en proyecto nuevo. Ningun recurso de este stack
# las lee: los nombres y tags propios salen de environment, project, region,
# app_id y cost_string (locals.tf). Sus valores en cada tfvars repiten esos.
variable "stage" {
  description = "Stage de la cuenta (dev, qa, stg, pro). Igual a local.env_short."
  type        = string
}

variable "project_name" {
  description = "Nombre del proyecto para el Golden Path. Igual a var.project."
  type        = string
}

variable "aws_region" {
  description = "Region para el Golden Path. Igual a var.region."
  type        = string
}

variable "tags" {
  description = "Tags para el Golden Path. Iguales a local.default_tags en AppID, CostString, Environment y Project."
  type        = map(string)
}

variable "enable_create_role" {
  description = "Toggle role creation in the eits-tf-aws-iam module."
  type        = bool
  default     = true
}

# --- Provider assume role (injected by Jenkins as TF_VAR_*) ---
variable "assume_role_arn" {
  description = "IAM role ARN the AWS provider assumes (Jenkins TF_VAR_assume_role_arn)"
  type        = string
  default     = ""
}

variable "assume_role_external_id" {
  description = "External ID for the provider assume role (Jenkins TF_VAR_assume_role_external_id)"
  type        = string
  default     = ""
}

# --- Recursos existentes (NO se despliegan en este repo) ---
variable "dynamodb_reconocer_master_prefix" {
  description = "Prefijo de las tablas reconocer_master. En FULL la Step Function las crea con el S3 Import como <prefijo><run_id>. Vacio = roles sin acceso a estas tablas."
  type        = string
  default     = "reconocer_master_"
}

variable "dynamodb_metadata_control_table" {
  description = "Nombre de la tabla DynamoDB Metadata & Control (puntero a la tabla reconocer_master vigente). Se crea por otro proceso; vacio = roles sin acceso a esta tabla."
  type        = string
  default     = ""

  validation {
    condition     = var.dynamodb_metadata_control_table == "" || var.dynamodb_reconocer_master_prefix == "" || !startswith(var.dynamodb_metadata_control_table, var.dynamodb_reconocer_master_prefix)
    error_message = "La tabla de control no puede empezar por el prefijo de reconocer_master: la Step Function puede borrar tablas con ese prefijo."
  }
}

variable "dynamodb_metadata_control_keys" {
  description = "Nombres de la llave de la tabla Metadata & Control tal como la creo el proceso de aprovisionamiento (DynamoDB distingue mayusculas). DEV: PK / SK."
  type = object({
    pk = string
    sk = string
  })
  default = {
    pk = "pk"
    sk = "sk"
  }

  validation {
    condition     = var.dynamodb_metadata_control_keys.pk != "" && var.dynamodb_metadata_control_keys.sk != "" && var.dynamodb_metadata_control_keys.pk != var.dynamodb_metadata_control_keys.sk
    error_message = "dynamodb_metadata_control_keys: pk y sk son obligatorias y distintas."
  }
}

variable "recmicroservicios_function_name" {
  description = "Nombre de la Lambda RecMicroservicios EXISTENTE (no se despliega aqui). Se usa para la ruta del API Ext y para que su rol pueda publicar en la cola de facturacion."
  type        = string
  default     = ""
}

# --- Transversales ---
variable "create_kms_key" {
  description = "Crea la CMK del stack (kms.tf) y cifra con ella S3, SQS, logs, Lambdas y las tablas del S3 Import."
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "ARN de una CMK existente. Solo si create_kms_key = false. Vacio y sin create_kms_key = cifrado administrado por AWS (SSE-S3 / SSE-SQS)."
  type        = string
  default     = ""

  validation {
    condition     = !(var.create_kms_key && var.kms_key_arn != "")
    error_message = "Use create_kms_key o kms_key_arn, no ambos."
  }
}

variable "s3_disable_source_ip_check" {
  description = <<EOF
  La bucket policy por defecto de eits-tf-aws-s3 niega el acceso fuera de IPs de Experian / VPC endpoints. Glue, la
  Step Function, la Lambda Validation y Redshift llaman a S3 desde la red de AWS, asi que se desactiva esa regla en los
  buckets de este stack (la libreria lo deja registrado con el tag eitsce:sourceipcheck=disabled). Se mantienen la
  exigencia de HTTPS/TLS 1.2 y el control de acceso por IAM.
  EOF
  type        = bool
  default     = true
}

variable "s3_source_ip_exception" {
  description = "Tag eec:SourceIPException en los roles. NO usar en la 147: una SCP niega iam:TagRole con ese tag (build 74279)."
  type        = bool
  default     = false
}

# --- Lambdas (el codigo vive en otros repos; aqui solo se apunta al paquete en S3) ---
variable "enable_lambdas" {
  description = "Crea las Lambdas y el API Gateway. Interruptor para desactivarlos si hiciera falta."
  type        = bool
  default     = true
}

variable "lambdas" {
  description = <<EOF
  Ajustes por Lambda (claves: authorizer, reclineacloud, validation, facturacion, parseo, consolidar). Todo es opcional: lo omitido toma el
  default de lambda.tf. runtime y handler deben coincidir con el codigo real que publica el repo de codigo:
  update-function-code solo cambia el codigo, la configuracion la mantiene este repo.
  EOF
  type = map(object({
    runtime                        = optional(string)
    handler                        = optional(string)
    memory_size                    = optional(number)
    timeout                        = optional(number)
    reserved_concurrent_executions = optional(number)
    environment_variables          = optional(map(string), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.lambdas) : contains(["authorizer", "reclineacloud", "validation", "facturacion", "parseo", "consolidar"], k)])
    error_message = "Las claves de var.lambdas deben ser authorizer, reclineacloud, validation, facturacion, parseo o consolidar."
  }
}

variable "lambda_vpc_config" {
  description = "Subnets y security groups si las Lambdas van en VPC. null = fuera de VPC."
  type = object({
    security_group_ids = list(string)
    subnet_ids         = list(string)
  })
  default = null
}

variable "lambda_vpc_lambdas" {
  description = "Lambdas que van en VPC cuando lambda_vpc_config no es null. null = todas."
  type        = list(string)
  default     = null
}

variable "lambda_vpc_id" {
  description = "VPC de lambda_vpc_config. Si no es vacio se crea un SG propio con salida HTTPS (DynamoDB, SQS, S3, Validacion de identidad)."
  type        = string
  default     = ""
}

variable "lambda_log_retention_days" {
  description = "Retencion de los log groups de las Lambdas."
  type        = number
  default     = 90
}

variable "reclinea_output_bucket" {
  description = "Bucket donde RecLineaCloud escribe los PDF (modo pdf_s3). Vacio = sin permiso."
  type        = string
  default     = ""
}

# --- API Gateway ---
variable "apigw_vpc_endpoint_ids" {
  description = "VPC endpoints (execute-api) por los que se expone el API privado. Default: e-Connect v3 interno de us-east-1 (el mismo que usa eits-tf-aws-api-gateway)."
  type        = list(string)
  default     = ["vpce-099b9bad5f18ee5a1"]
}

# --- Facturacion (Lambda de esta cuenta -> API de facturacion electronica) ---
variable "facturacion_api_url" {
  description = "URL del API Gateway de facturacion electronica (otra cuenta). Llega a la Lambda como FACTURACION_API_URL. Vacio = sin variable."
  type        = string
  default     = ""
}

variable "facturacion_api_execute_arn" {
  description = "ARN execute-api del API de facturacion electronica, solo si ese API usa autenticacion IAM. Vacio = sin permiso execute-api:Invoke."
  type        = string
  default     = ""

  validation {
    condition     = var.facturacion_api_execute_arn == "" || can(regex("^arn:aws:execute-api:[a-z0-9-]+:[0-9]{12}:.+$", var.facturacion_api_execute_arn))
    error_message = "facturacion_api_execute_arn debe ser un ARN execute-api (arn:aws:execute-api:<region>:<cuenta>:<api-id>/...)."
  }
}

variable "facturacion_cft_queue_url" {
  description = "URL de la cola SQS del Adaptador de Facturacion de CFT (otra cuenta). Llega a la Lambda como FACTURACION_CFT_QUEUE_URL. Vacio = la Lambda trabaja en modo seco."
  type        = string
  default     = ""
}

variable "facturacion_cft_queue_arn" {
  description = "ARN de esa misma cola, para el permiso sqs:SendMessage del rol de la Lambda de Facturacion. Vacio = sin permiso."
  type        = string
  default     = ""

  validation {
    condition     = var.facturacion_cft_queue_arn == "" || can(regex("^arn:aws:sqs:[a-z0-9-]+:[0-9]{12}:.+$", var.facturacion_cft_queue_arn))
    error_message = "facturacion_cft_queue_arn debe ser un ARN de SQS (arn:aws:sqs:<region>:<cuenta>:<cola>)."
  }
}

variable "facturacion_cft_kms_key_arn" {
  description = "ARN de la CMK que cifra la cola de CFT, si usa llave propia. Vacio = sin permiso KMS adicional."
  type        = string
  default     = ""
}

variable "facturacion_config" {
  description = "JSON de configuracion de la Lambda de Facturacion (app_id, codigos de producto por perfil, sucursal, ciudad, oficina, tipo de transaccion). Llega como FACTURACION_CONFIG. Vacio = sin variable."
  type        = string
  default     = ""
}

variable "facturacion_visibility_timeout_seconds" {
  description = "Visibility timeout de la cola de facturacion (AWS recomienda >= 6 x timeout de la Lambda de Facturacion, hoy 120 s)."
  type        = number
  default     = 720
}

variable "facturacion_max_receive_count" {
  description = "Intentos antes de mover el mensaje a la DLQ."
  type        = number
  default     = 5
}

# --- Validacion de identidad (API de otra cuenta AWS) ---
variable "validacion_identidad_role_arn" {
  description = "ARN del rol cross-account que RecLineaCloud asume para llamar a Validacion de identidad. Vacio = sin permiso."
  type        = string
  default     = ""

  validation {
    condition     = var.validacion_identidad_role_arn == "" || can(regex("^arn:aws:iam::[0-9]{12}:role/.+$", var.validacion_identidad_role_arn))
    error_message = "validacion_identidad_role_arn debe ser el ARN de un rol IAM (arn:aws:iam::<cuenta>:role/<nombre>)."
  }
}

# --- Lotes (Cargue de archivos) ---
variable "enable_microservicios" {
  description = "Crea la Lambda RecMicroservicios (<prefix>-microservicios-lambda, codigo en A_RCNCR_LN_MCRSRVCS) con su rol de lectura de Reconocer Master y Metadata & Control. Requiere dynamodb_metadata_control_table."
  type        = bool
  default     = false
}

variable "enable_normalizador" {
  description = "Crea la Lambda normalizadora de direcciones (<prefix>-normalizador-lambda, Java 21, ZIP) con el JAR address-standardization de Batch, y da a RecMicroservicios permiso para invocarla. Apagada por defecto."
  type        = bool
  default     = false
}

variable "enable_lotes" {
  description = "Crea el flujo de Lotes: bucket RecMasterLotes, EventBridge, Step Function Lotes y Lambdas Parseo y Consolidar. Requiere dynamodb_metadata_control_table."
  type        = bool
  default     = false
}

variable "lotes_retention_days" {
  description = "Dias que se guardan los archivos de input/, output_raw/ y output_zip/ (plantillas/ no se borra)."
  type        = number
  default     = 30
}

variable "lotes_max_concurrency" {
  description = "Registros que RecLineaCloud resuelve a la vez por lote (rate limit de Validacion de identidad)."
  type        = number
  default     = 5
}

variable "lotes_tolerated_failure_percentage" {
  description = "Porcentaje de registros fallidos que se tolera antes de marcar el lote FALLIDO."
  type        = number
  default     = 10

  validation {
    condition     = var.lotes_tolerated_failure_percentage >= 0 && var.lotes_tolerated_failure_percentage <= 100
    error_message = "lotes_tolerated_failure_percentage debe estar entre 0 y 100."
  }
}

variable "lotes_portal_principal_arns" {
  description = "ARNs de la identidad del Portal (on-premise, la entrega Operacion) que asume el rol portal-lotes. Vacio = no se crea el rol."
  type        = list(string)
  default     = []
}

# --- Triggers_reconocer ---
variable "redshift_bureau_role_arn" {
  description = "ARN del rol IAM asociado al Redshift Bureau (cuenta Procesos Batch) que hace el COPY. Vacio = no se crea el rol redshift-copy-xacct."
  type        = string
  default     = ""

  validation {
    condition     = var.redshift_bureau_role_arn == "" || can(regex("^arn:aws:iam::[0-9]{12}:role/.+$", var.redshift_bureau_role_arn))
    error_message = "redshift_bureau_role_arn debe ser el ARN de un rol IAM (arn:aws:iam::<cuenta>:role/<nombre>)."
  }
}

variable "novedades_prefix" {
  description = "Carpeta de Triggers_reconocer donde el UNLOAD escribe cada corrida: <prefijo><run_id>/data/<tabla>/."
  type        = string
  default     = "nov/"
}

variable "ctl_final_name" {
  description = "Archivo de control que se escribe al terminar las 7 tablas (<prefijo><run_id>/<nombre>). Es el unico que dispara los flujos."
  type        = string
  default     = "7_tablas_finish000.json"
}

# --- Cuenta Procesos Batch (novedades hacia Redshift Bureau) ---
variable "batch_account_id" {
  description = "Cuenta Procesos Batch que recibe el aviso del CTL final en su EventBridge. Vacio = no se crea la regla de reenvio."
  type        = string
  default     = ""
}

variable "batch_event_bus_name" {
  description = "Event bus de la cuenta Batch que recibe el aviso."
  type        = string
  default     = "default"
}

# --- Glue ---
variable "glue_script_location" {
  description = "URI S3 del script del job. null = s3://<upload-staging>/glue-scripts/recmas_transform_and_upload.py"
  type        = string
  default     = null
}

variable "glue_job" {
  description = "Capacidad del Glue Job RecMas_Transform_and_Upload."
  type = object({
    glue_version      = optional(string, "5.0")
    worker_type       = optional(string, "G.1X")
    number_of_workers = optional(number, 10)
    timeout           = optional(number, 480)
    max_retries       = optional(number, 0)
  })
  default = {}
}

# --- Step Functions ---
variable "sfn_max_concurrency" {
  description = "Solo DELTA: dominios que corren a la vez en el Distributed Map. Tambien fija max_concurrent_runs del Glue Job, que solo usa el DELTA. Los 7 escriben en la misma tabla: mas ramas no terminan antes si la tabla ya esta al limite. El FULL (S3 Import) no lo usa."
  type        = number
  default     = 3

  validation {
    condition     = var.sfn_max_concurrency >= 1 && var.sfn_max_concurrency <= 7 && floor(var.sfn_max_concurrency) == var.sfn_max_concurrency
    error_message = "sfn_max_concurrency debe ser un entero entre 1 y 7."
  }
}

variable "sfn_dominios" {
  description = "Solo DELTA: capacidad del Glue Job por dominio (worker_type y number_of_workers en cada startJobRun) y orden de desempate. La Step Function ordena por registros_esperados del manifiesto, de mayor a menor; `orden` (1 = primero) solo decide cuando dos dominios traen los mismos registros. Un dominio que no este aqui usa la capacidad de var.glue_job y orden 99."
  type = map(object({
    orden             = number
    worker_type       = string
    number_of_workers = number
  }))
  default = {
    mat_info_movilidad           = { orden = 1, worker_type = "G.2X", number_of_workers = 3 }
    mat_info_ubicacion           = { orden = 2, worker_type = "G.2X", number_of_workers = 3 }
    mat_ubicacion_agregada       = { orden = 3, worker_type = "G.2X", number_of_workers = 3 }
    mat_info_contactabilidad     = { orden = 4, worker_type = "G.1X", number_of_workers = 3 }
    mat_info_actividad_economica = { orden = 5, worker_type = "G.1X", number_of_workers = 2 }
    mat_info_punto_interes       = { orden = 6, worker_type = "G.1X", number_of_workers = 2 }
    mat_info_basica              = { orden = 7, worker_type = "G.1X", number_of_workers = 2 }
  }

  validation {
    condition = alltrue([for d in values(var.sfn_dominios) :
      contains(["G.1X", "G.2X", "G.4X", "G.8X"], d.worker_type) && d.number_of_workers >= 2 && d.orden >= 1
    ])
    error_message = "En sfn_dominios: worker_type debe ser G.1X, G.2X, G.4X o G.8X; number_of_workers >= 2 (uno es el driver); orden >= 1."
  }
}

variable "sfn_delta_dos_fases" {
  description = "Solo DELTA: true = primero valida los 7 dominios (Glue --modo validar, no escribe) y solo si todos pasan escribe (--modo escribir). Requiere el script de Glue con --modo (rama 2363 desde el 24-dic). false = una sola fase: el Glue valida y escribe (--modo completo, su defecto)."
  type        = bool
  default     = false
}

variable "sfn_delta_reintentos" {
  description = "Solo DELTA: true = registra cada intento en Metadata & Control (DELTA#<run_id> / INTENTO#nnn, una columna por dominio) y un reintento (ejecucion nueva a mano con la misma entrada) solo corre los dominios que no terminaron. Aborta si la tabla vigente cambio entre intentos, reinicia todo si cambio el contenido del CTL, no carga un run_id anterior al ultimo aplicado e impide dos ejecuciones del mismo run_id. Requiere tabla de control y sfn_delta_dos_fases = true; si falta alguna, no tiene efecto. El FULL no cambia."
  type        = bool
  default     = false
}

variable "glue_wcu_objetivo" {
  description = "Solo DELTA, escritura: escrituras por segundo que puede usar CADA job. 0 = sin limite (tabla on-demand). Solo se envia con sfn_delta_dos_fases = true."
  type        = number
  default     = 0

  validation {
    condition     = var.glue_wcu_objetivo >= 0 && floor(var.glue_wcu_objetivo) == var.glue_wcu_objetivo
    error_message = "glue_wcu_objetivo debe ser un entero >= 0."
  }
}

variable "glue_particiones_escritura" {
  description = "Solo DELTA, escritura: tareas de Spark que escriben en DynamoDB. 0 = automatico. Solo se envia con sfn_delta_dos_fases = true."
  type        = number
  default     = 0

  validation {
    condition     = var.glue_particiones_escritura >= 0 && floor(var.glue_particiones_escritura) == var.glue_particiones_escritura
    error_message = "glue_particiones_escritura debe ser un entero >= 0."
  }
}

variable "sfn_import_poll_seconds" {
  description = "FULL: segundos entre cada revision del estado del S3 Import."
  type        = number
  default     = 60
}

variable "sfn_delete_wait_seconds" {
  description = "FULL: segundos de espera entre el cambio de puntero y el borrado de la tabla anterior."
  type        = number
  default     = 300
}

variable "facturacion_consumo_habilitado" {
  description = "Habilita el disparo de la Lambda Facturacion desde la cola. En false los consumos esperan en la cola (retencion 14 dias)."
  type        = bool
  default     = true
}

variable "facturacion_alarmas_sns_arn" {
  description = "Topic SNS que recibe las alarmas de facturacion (DLQ con mensajes, cola atrasada). Vacio = alarma sin notificacion."
  type        = string
  default     = ""
}

variable "facturacion_edad_maxima_segundos" {
  description = "Edad del mensaje mas viejo de la cola de facturacion a partir de la cual se alarma."
  type        = number
  default     = 3600
}

# --- Facturacion: consolidado diario (Masivo Transaccional de RCT 3.0) ---
variable "facturacion_consolidado_habilitado" {
  description = "Activa la regla diaria que invoca la Lambda de Facturacion con {\"consolidar\": {}}. La regla se crea siempre; en false queda DISABLED."
  type        = bool
  default     = false
}

variable "facturacion_consolidado_cron" {
  description = "Expresion de la regla diaria, en UTC. Defecto 05:30 UTC = 00:30 en Colombia (consolida el dia anterior)."
  type        = string
  default     = "cron(30 5 * * ? *)"
}

variable "facturacion_masivo_queue_url" {
  description = "URL de la cola {stage}-{cuenta}-{proyecto}-fct-queue del Golden Path Adaptador de Facturacion. Llega como FACTURACION_MASIVO_QUEUE_URL. Vacio = el consolidado solo simula."
  type        = string
  default     = ""
}

variable "facturacion_masivo_queue_arn" {
  description = "ARN de esa misma cola, para el permiso sqs:SendMessage del rol de la Lambda de Facturacion. Vacio = sin permiso."
  type        = string
  default     = ""

  validation {
    condition     = var.facturacion_masivo_queue_arn == "" || can(regex("^arn:aws:sqs:[a-z0-9-]+:[0-9]{12}:.+$", var.facturacion_masivo_queue_arn))
    error_message = "facturacion_masivo_queue_arn debe ser un ARN de SQS (arn:aws:sqs:<region>:<cuenta>:<cola>)."
  }
}

variable "facturacion_masivo_kms_key_arn" {
  description = "ARN de la CMK que cifra la cola fct-queue, si usa llave propia. Vacio = sin permiso KMS adicional."
  type        = string
  default     = ""
}
