# ===========================================================================
# env 'develop' -> cuenta 147 (647096294147). Stack en trunk/.
# ===========================================================================
environment          = "develop"
region               = "us-east-1"
account_id           = "647096294147"
app_id               = "8519" # Reconocer Linea (29197 es Procesos Especiales Batch)
cost_string          = "1850.CO.600.402014"
permissions_boundary = "BUPolicyForBoundaryDTO"
project              = "rcncr-ws5"
enable_create_role   = true

# Golden Path Adaptador de Facturacion: mismas cifras que arriba con los nombres
# que exige el formulario de DevX (ningun recurso del stack las lee).
stage        = "dev"
project_name = "rcncr-ws5"
aws_region   = "us-east-1"
tags = {
  AppID       = "8519"
  CostString  = "1850.CO.600.402014"
  Environment = "dev"
  Project     = "rcncr-ws5"
}

# --- Tablas DynamoDB (NO se crean con Terraform; solo se dan permisos) ---
# reconocer_master: en FULL la Step Function la crea con el S3 Import, una por
# corrida: <prefijo><run_id> (ej. reconocer_master_20261022T053000Z_FULL).
dynamodb_reconocer_master_prefix = "reconocer_master_"
# Metadata & Control (puntero a la tabla vigente): la crea otro proceso. No puede
# empezar por el prefijo de arriba (la Step Function borra tablas con ese prefijo).
# Creada por RITM5570564 con la nomenclatura corporativa y llave PK / SK.
dynamodb_metadata_control_table = "eec-aws-us-corp-rcncr-ws5-dev-metadata_ctl"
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

# Lambda Authorizer (codigo en A_RCNCR_LN_ATHRZR, archivo principal
# src/lambda_function.py segun el estandar DevSecOps de Lambdas).
# OKTA SIMULADO mientras llegan el iss/aud reales de Okta para Reconocer: la
# llave privada que firma los tokens de prueba NO esta en ningun repo. Al tener
# Okta real: OKTA_ISSUER, OKTA_AUDIENCE, OKTA_JWKS_URL = "<issuer>/v1/keys" y
# quitar OKTA_JWKS_JSON (la Lambda lo rechaza fuera de STAGE=dev).
lambdas = {
  authorizer = {
    handler = "lambda_function.lambda_handler"
    environment_variables = {
      STAGE          = "dev"
      OKTA_ISSUER    = "https://mock-okta.reconocer.dev/oauth2/default"
      OKTA_AUDIENCE  = "api://reconocer-linea"
      OKTA_JWKS_JSON = "{\"keys\":[{\"kty\":\"RSA\",\"alg\":\"RS256\",\"use\":\"sig\",\"kid\":\"mock-reconocer-dev-1\",\"n\":\"0-3C9U1fo0ocbmwHLSbEhL9AP6CotKK1lt-qmo_1FMWxv5v8FO9wIplPVpWx2U3bjWyseI7nCWwAdeb3MPYN-tcy7fHmPqp8n4B1yKYgoupMlbEAyPXSCKoiaVo2vJgMiMtYn7pN7joG7wF9I3ryjvgI5y9XJnRCwyoPGaHwWxRuQ64TQLeS6clLLbDd9on7245MjiVAwMLW82cgxqgt8RiovyJyG7PUK26von1jNHwRaK7xbQG__g8uFsas_aSNFWqAGsS_Oa4E_wOYLS6Nuh9Npq22a-Q5NF0JLg3L4-yzIuTcYAKsMwwOBFmzUvz_aLaM9zrGF7E80WnNC3aQ6w\",\"e\":\"AQAB\"}]}"
    }
  }
  # Codigo real en el repo A_RCNCR_LN_VLDTN (src/lambdas/validation/lambda_function.py).
  validation = {
    handler = "lambda_function.lambda_handler"
  }
  # Codigo real en A_RCNCR_LN_FCTRCN (src/lambdas/facturacion/lambda_function.py).
  facturacion = {
    handler = "lambda_function.lambda_handler"
  }
  # Validacion de identidad (pedido de Cris). Valores de PRUEBA (suscriptor
  # 000001, NIT 900123456) y solo perfil RECLINEA_ESCENCIAL.
  reclineacloud = {
    environment_variables = {
      VLDCN_ID_BASE_URL             = "https://y60hcr6u51-vpce-099b9bad5f18ee5a1.execute-api.us-east-1.amazonaws.com/dev"
      RECLINEA_PORTAL_RESOURCE_CODE = "LICO"
      # PRUEBA DE FACTURACION EN DEV: publica el consumo en la cola de facturacion
      # con el catalogo de prueba (resultados cobrables solo para probar). Sin cola
      # de CFT, la Lambda de Facturacion solo archiva en S3: no se cobra a nadie.
      # Para apagar: quitar estas dos lineas.
      RECLINEA_BILLING_MODE            = "sqs"
      RECLINEA_PROFILE_CATALOG_PATH    = "/var/task/config/profile_catalog.dev_facturacion.json"
      VLDCN_ID_EXISTENCE_POLICY_SOURCE = "{\"entitlements\":[{\"customer_nit\":\"*\",\"client_id\":\"portal:LICO\",\"profile\":\"RECLINEA_ESCENCIAL\",\"document_types\":{\"1\":{\"product\":\"HJ\",\"surname_mode\":\"optional\"},\"4\":{\"product\":\"HK\",\"surname_mode\":\"skip_match\"},\"6\":{\"product\":\"HK\",\"surname_mode\":\"skip_match\"}}}]}"
      VLDCN_ID_SLA_CLAIMS_SOURCE       = "{\"default\":{\"suscriber\":\"000001\",\"executor_id_type\":\"2\",\"executor_id_number\":\"900123456\",\"required_lastname\":false,\"validate_lastname\":false,\"cost_center\":\"000001\",\"gear_id\":\"8519\",\"gear_name\":\"RECONOCER-LINEA\"},\"overrides\":[{\"customer_nit\":\"*\",\"client_id\":\"portal:LICO\",\"profile\":\"RECLINEA_ESCENCIAL\",\"products\":[\"HK\"],\"suscriber\":\"000001\",\"executor_id_type\":\"2\",\"executor_id_number\":\"900123456\",\"required_lastname\":true,\"validate_lastname\":false,\"cost_center\":\"000001\",\"gear_id\":\"8519\",\"gear_name\":\"RECONOCER-LINEA\"}]}"
    }
  }
}

# Solo RecLineaCloud va en VPC: la API de Validacion de identidad (vldcn-id,
# Confluence CCH 599547027) es PRIVATE y resuelve a IP 10.28.243.x por el
# VPCE vpce-099b9bad5f18ee5a1. Subnets y SG = los que ya usa en esta cuenta la
# Lambda de facturacion de microservicios (tf_rcncr_cld_trrfrm/develop/locals.tf),
# que sale a la red corporativa. Si RecLineaCloud pierde DynamoDB/SQS/S3 al
# entrar a la VPC, la VPC no tiene endpoints ni NAT: comentar estas dos lineas.
# SG entregado por Infra Cloud (RITM5694461): us-reconocermasters-dev-rclinea-cloud-dev-...
# El rol de Jenkins no puede crear SG: lambda_vpc_id se deja vacio.
lambda_vpc_config = {
  security_group_ids = ["sg-0d4580d2246e92874"]
  subnet_ids         = ["subnet-0222eda02ae15541c", "subnet-044af474ff09aa931", "subnet-00bd8e6b3b0dc6fa2"]
}
lambda_vpc_lambdas = ["reclineacloud"]

# Bucket de salida de PDFs de RecLineaCloud (modo pdf_s3). Vacio = sin permiso.
reclinea_output_bucket = ""

# --- Facturacion ---
# La Lambda de Facturacion (esta cuenta) lee la cola y llama al API de
# facturacion electronica (otra cuenta). PENDIENTE: URL del API y, si usa
# autenticacion IAM, su ARN execute-api. Vacio = la Lambda se crea igual.
facturacion_api_url         = ""
facturacion_api_execute_arn = ""

# Adaptador de Facturacion de CFT (Juan Lectamo / Fherney Silva): cola SQS en su
# cuenta. PENDIENTE de CFT: URL y ARN de la cola de DEV, CMK si aplica, y que su
# politica permita SendMessage a BURoleFor-dev-647096294147-rcncr-ws5-lmbd-facturacion.
# Vacio = la Lambda arma el mensaje y no lo envia (modo seco).
facturacion_cft_queue_url   = ""
facturacion_cft_queue_arn   = ""
facturacion_cft_kms_key_arn = ""
# PRUEBA EN DEV del consolidado diario (simulado: sin cola fct-queue no envia nada).
# Valores de PRUEBA, no los de negocio: producto AQ, sucursal 000001 para el NIT de
# prueba 900123456 y cobrables = los cuatro resultados que publica RecLineaCloud.
facturacion_config = "{\"productos\":{\"RECLINEA_ESCENCIAL\":\"AQ\"},\"resultados_cobrables\":[\"contact_found\",\"official_sources_and_recognition\",\"official_sources_only\",\"no_contact\"],\"masivo\":{\"sucursales\":{\"900123456\":\"000001\"}}}"

# --- Validacion de identidad (API de otra cuenta AWS) ---
# PENDIENTE: ARN del rol cross-account que entrega el dueno de Validacion de
# identidad. Ese rol debe confiar en BURoleFor-dev-647096294147-rcncr-ws5-lmbd-reclineacloud.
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
# Reconocer (8eac1c32-7d63-4570-9906-334aa9903dc5) fuera de este repo.
# Rol del Redshift Bureau (cuenta Procesos Batch 651706752126) que hace el COPY.
# Lo crea el repo de infraestructura de la cuenta Batch CON ESTE NOMBRE y lo
# asocia al cluster Bureau. Aqui se crea redshift-copy-xacct confiando solo en
# ese rol (funciona aunque todavia no exista).
redshift_bureau_role_arn = "arn:aws:iam::651706752126:role/BURoleFor-dev-651706752126-rcncr-ws5-redshift-bureau-copy"

# --- Novedades (CTL final y reenvio a la cuenta Batch) ---
# El UNLOAD escribe <novedades_prefix><run_id>/data/<tabla>/ y al final
# <novedades_prefix><run_id>/<ctl_final_name>, que dispara los dos flujos.
novedades_prefix = "nov/"
ctl_final_name   = "7_tablas_finish000.json" # UNLOAD de un solo archivo: Redshift agrega 000
# Cuenta Batch: recibe el mismo aviso en su EventBridge. Su bus debe permitir
# events:PutEvents desde esta cuenta (resource policy en la cuenta Batch).
batch_account_id     = "651706752126"
batch_event_bus_name = "default"

# Facturacion asincrona: en false los consumos esperan en la cola (14 dias).
facturacion_consumo_habilitado = true
facturacion_alarmas_sns_arn    = ""
# PRUEBA EN DEV: un consumo invalido llega a la DLQ en ~6 min (2 intentos x 180 s)
# en vez de ~60 min. Debe seguir >= timeout de la Lambda de Facturacion (120 s).
facturacion_visibility_timeout_seconds = 180
facturacion_max_receive_count          = 2

# Consolidado diario (Masivo Transaccional de RCT 3.0). La regla se crea apagada.
# La cola fct-queue la crea el Golden Path Adaptador de Facturacion (DevX) en esta
# cuenta: al tenerla, poner su URL y ARN. Vacio = el consolidado solo simula.
# PRUEBA EN DEV: regla encendida (00:30 Colombia). Sin cola fct-queue solo simula y
# deja el resumen en facturacion/consolidados/ del bucket de staging.
facturacion_consolidado_habilitado = true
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

# DELTA en dos fases: primero valida los 7 dominios (Glue --modo validar, no
# escribe) y solo si los 7 pasan escribe (--modo escribir). El script de Glue de
# la rama 2363 ya trae --modo (commit del 24-dic, semi-paralelismo).
sfn_delta_dos_fases = true

# Reintento del DELTA por dominio (control en Metadata & Control, prefijo DELTA#).
# El reintento se lanza a mano: ejecucion nueva de la Step Function con la misma
# entrada. El FULL no cambia.
sfn_delta_reintentos = true
