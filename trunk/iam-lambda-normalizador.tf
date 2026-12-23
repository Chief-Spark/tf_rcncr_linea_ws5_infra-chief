# Rol del normalizador de direcciones: solo logs (y KMS para descifrar sus
# variables de entorno). No lee tablas ni buckets: el JAR trae sus catalogos.
data "aws_iam_policy_document" "lambda_normalizador" {
  count = var.enable_normalizador ? 1 : 0

  source_policy_documents = [
    data.aws_iam_policy_document.lambda_base["normalizador"].json,
    data.aws_iam_policy_document.kms_use.json
  ]
}

module "lambda_normalizador_role" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-iam.git?ref=1.9.7"
  count  = var.enable_normalizador ? 1 : 0

  create_role          = var.enable_create_role
  role_name            = "-${local.name_prefix}-lmbd-normalizador" # BURoleFor-dev-647096294147-rcncr-ws5-lmbd-normalizador
  role_description     = "Role for the address normalizer Lambda"
  permissions_boundary = local.permissions_boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume_role.json

  policy_name        = "-${local.name_prefix}-lmbd-normalizador" # BUPolicyFor-dev-647096294147-rcncr-ws5-lmbd-normalizador
  policy_description = "Logs only for the address normalizer Lambda"
  policy_documents   = [data.aws_iam_policy_document.lambda_normalizador[0].json]

  tags = merge(local.default_tags, local.s3_exception_tags)
}
