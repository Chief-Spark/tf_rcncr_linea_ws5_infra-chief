# ===========================================================================
# env 'qa' -> cuenta Reconocer 667397050561 (prefijo qa-667397050561-rcncr-ws5).
# Cuenta Batch del ambiente: 124355679563. Stack en trunk/.
# ===========================================================================
environment          = "qa"
region               = "us-east-1"
account_id           = "667397050561"
app_id               = "8519" # Reconocer Linea (29197 es Procesos Especiales Batch)
cost_string          = "1850.CO.600.402014"
permissions_boundary = "BUPolicyForBoundaryDTO"
project              = "rcncr-ws5"
enable_create_role   = true

# Golden Path Adaptador de Facturacion: mismas cifras que arriba con los nombres
# que exige el formulario de DevX (ningun recurso del stack las lee).
stage        = "qa"
project_name = "rcncr-ws5"
aws_region   = "us-east-1"
tags = {
  AppID       = "8519"
  CostString  = "1850.CO.600.402014"
  Environment = "tst"
  Project     = "rcncr-ws5"
}

# --- Tablas DynamoDB (NO se crean con Terraform; solo se dan permisos) ---
# reconocer_master: en FULL la Step Function la crea con el S3 Import, una por
# corrida: <prefijo><run_id> (ej. reconocer_master_20261022T053000Z_FULL).
dynamodb_reconocer_master_prefix = "reconocer_master_"
# Metadata & Control (puntero a la tabla vigente): la crea otro proceso. No puede
# empezar por el prefijo de arriba (la Step Function borra tablas con ese prefijo).
# PENDIENTE (RITM a DynamoDB, como RITM5570564 en DEV): crear la tabla en QA.
# Nombre por la nomenclatura corporativa; confirmar nombre y llaves al crearla.
dynamodb_metadata_control_table = "eec-aws-us-corp-rcncr-ws5-qa-metadata_ctl"
dynamodb_metadata_control_keys  = { pk = "PK", sk = "SK" }

# Lambda RecMicroservicios existente: conecta la ruta del API Ext y permite que
# su rol publique en la cola de facturacion. Vacio = sin ruta Ext ni permiso.
recmicroservicios_function_name = ""

# --- Transversales ---
# CMK del stack (trunk/kms.tf): cifra S3, SQS, logs, Lambdas y las tablas del
# S3 Import. kms_key_arn solo si se usa una CMK existente (no ambos).
create_kms_key = true
kms_key_arn    = ""

# Glue, Step Function, Validation y Redshift llaman a S3 desde la red de AWS: se
# desactiva la regla de IPs de origen de eits-tf-aws-s3 en nuestros buckets.
# (El tag eec:SourceIPException en los roles lo niega una SCP: build 74279.)
s3_disable_source_ip_check = true
s3_source_ip_exception     = false

# --- Lambdas ---
# Se crean con un paquete placeholder; el codigo real lo publica el pipeline de
# cada repo de codigo (update-function-code). Defaults en trunk/lambda.tf:
#   authorizer    python3.13  handler.lambda_handler
#   reclineacloud python3.13  handler.lambda_handler
#   validation    python3.13  handler.lambda_handler
# runtime y handler deben coincidir con el codigo real. Solo definir lo que cambie:
# lambdas = {
#   reclineacloud = { handler = "<modulo>.<funcion>" }
# }
enable_lambdas = true

# Handlers del estandar DevSecOps multiLambda (src/lambdas/<x>/lambda_function.py).
# RecLineaCloud sigue con handler.lambda_handler, como en DEV.
# PENDIENTE (Arquitectura/Okta): issuer, audience y JWKS de Okta para QA. Con
# valores vacios el Authorizer rechaza todo (fail closed); se llenan luego sin
# recrear la Lambda.
lambdas = {
  authorizer = {
    handler = "lambda_function.lambda_handler"
    environment_variables = {
      STAGE          = "qa"
      OKTA_ISSUER    = ""
      OKTA_AUDIENCE  = ""
      OKTA_JWKS_JSON = ""
    }
  }
  validation  = { handler = "lambda_function.lambda_handler" }
  facturacion = { handler = "lambda_function.lambda_handler" }
}

# PENDIENTE (Infra Cloud, como RITM5694461 y RITM5695409 en DEV): SG propio de
# RecLineaCloud en la VPC de QA, subnets y endpoints de DynamoDB/SQS/S3. Mientras
# tanto RecLineaCloud queda fuera de VPC: alcanza DynamoDB pero no la API privada
# de Validacion de identidad. Meterla luego en la VPC es un cambio, no una creacion.
# null = fuera de VPC.
# lambda_vpc_config = { security_group_ids = ["sg-..."], subnet_ids = ["subnet-...", "subnet-..."] }

# Bucket de salida de PDFs de RecLineaCloud (modo pdf_s3). Vacio = sin permiso.
reclinea_output_bucket = ""

# --- Facturacion ---
# La Lambda de Facturacion (esta cuenta) lee la cola y llama al API de
# facturacion electronica (otra cuenta). PENDIENTE: URL del API y, si usa
# autenticacion IAM, su ARN execute-api. Vacio = la Lambda se crea igual.
facturacion_api_url         = ""
facturacion_api_execute_arn = ""
# PENDIENTE (CFT, Juan Lectamo): cola del Adaptador de Facturacion en QA.
facturacion_cft_queue_url   = ""
facturacion_cft_queue_arn   = ""
facturacion_cft_kms_key_arn = ""
facturacion_config          = ""

# --- Validacion de identidad (API de otra cuenta AWS) ---
# PENDIENTE: ARN del rol cross-account que entrega el dueno de Validacion de
# identidad. Ese rol debe confiar en BURoleFor-qa-667397050561-rcncr-ws5-lmbd-reclineacloud.
validacion_identidad_role_arn = ""

# --- Lotes (Cargue de archivos) ---
# Bucket RecMasterLotes, EventBridge, Step Function Lotes, Lambdas Parseo y
# Consolidar. Archivos de input/ y output_*/ se borran a los 30 dias; RecLineaCloud
# resuelve 5 registros a la vez; el lote falla con mas de 10 % de registros fallidos.
enable_lotes          = true
enable_microservicios = true
# Normalizador de direcciones (JAR de Batch, Java 21, ZIP). Apagado hasta que
# Cris confirme que RecMicroservicios lo usa; encenderlo antes del 31-dic si se
# va a necesitar (crear la Lambda despues cae en TERRAFORM:112).
enable_normalizador                = false
lotes_retention_days               = 30
lotes_max_concurrency              = 5
lotes_tolerated_failure_percentage = 10
# PENDIENTE (Operacion): identidad AWS del Portal on-premise. Vacio = no se crea
# el rol portal-lotes.
lotes_portal_principal_arns = []

# --- Triggers_reconocer ---
# El rol redshift-unload se crea siempre; asociarlo al namespace del Redshift
# Reconocer (eec-aws-us-eits-reconocerbatch-qa-redshift) fuera de este repo.
# Rol del Redshift Bureau (cuenta Procesos Batch 124355679563) que hace el COPY.
# Lo crea el repo de infraestructura de la cuenta Batch CON ESTE NOMBRE y lo
# asocia al cluster Bureau. Aqui se crea redshift-copy-xacct confiando solo en
# ese rol (funciona aunque todavia no exista).
redshift_bureau_role_arn = "arn:aws:iam::124355679563:role/BURoleFor-qa-124355679563-rcncr-ws5-redshift-bureau-copy"

# --- Novedades (CTL final y reenvio a la cuenta Batch) ---
# El UNLOAD escribe <novedades_prefix><run_id>/data/<tabla>/ y al final
# <novedades_prefix><run_id>/<ctl_final_name>, que dispara los dos flujos.
novedades_prefix = "nov/"
ctl_final_name   = "7_tablas_finish000.json" # UNLOAD de un solo archivo: Redshift agrega 000
# Cuenta Batch: recibe el mismo aviso en su EventBridge. Su bus debe permitir
# events:PutEvents desde esta cuenta (resource policy en la cuenta Batch).
batch_account_id     = "124355679563"
batch_event_bus_name = "default"

# Facturacion asincrona: en false los consumos esperan en la cola (14 dias).
facturacion_consumo_habilitado = true
facturacion_alarmas_sns_arn    = ""

# Consolidado diario (Masivo Transaccional de RCT 3.0). La regla se crea apagada.
# La cola fct-queue la crea el Golden Path Adaptador de Facturacion (DevX) en esta
# cuenta: al tenerla, poner su URL y ARN. Vacio = el consolidado solo simula.
facturacion_consolidado_habilitado = false
facturacion_masivo_queue_url       = ""
facturacion_masivo_queue_arn       = ""
facturacion_masivo_kms_key_arn     = ""

# SPLatam Golden Path Billing Adapter
billing_lambda_permissions_boundary_arn = null
billing_lambda_layer_arns               = []
billing_log_level                       = "DEBUG"
billing_vpc_config                      = {
  security_group_ids = ["sg-0d4580d2246e92874"]
  subnet_ids         = ["subnet-0222eda02ae15541c", "subnet-044af474ff09aa931", "subnet-00bd8e6b3b0dc6fa2"]
}
billing_lambda_environment_variables    = {
  "MASIVE_TIMEOUT" = "25"
  "RCT_TIMEOUT" = "10"
  "VERIFY_TLS" = "false"
  "CIDR_VPC" = "10.4.181.192/26"
}
billing_layer_zip                       = "../splatam-ap-adptdr-fctrcn_1.2.0.zip"
billing_layer_version                   = "1.2.0"
