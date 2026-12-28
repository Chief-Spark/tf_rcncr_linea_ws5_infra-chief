# Rol de RecMicroservicios: lee el puntero de version en Metadata & Control y
# consulta la tabla reconocer_master vigente. Mismas lecturas que RecLineaCloud.
data "aws_iam_policy_document" "lambda_microservicios" {
  count = var.enable_microservicios ? 1 : 0

  source_policy_documents = [
    data.aws_iam_policy_document.lambda_base["microservicios"].json,
    data.aws_iam_policy_document.kms_use.json,
    data.aws_iam_policy_document.kms_metadata_control.json
  ]

  dynamic "statement" {
    for_each = local.has_master_table
    content {
      sid       = "ReadBaseOnline"
      actions   = ["dynamodb:GetItem", "dynamodb:BatchGetItem", "dynamodb:Query", "dynamodb:DescribeTable"]
      resources = [local.dynamodb_master_tables_arn, "${local.dynamodb_master_tables_arn}/index/*"]
    }
  }

  dynamic "statement" {
    for_each = local.has_control_table
    content {
      sid       = "ReadControl"
      actions   = ["dynamodb:GetItem", "dynamodb:Query"]
      resources = [local.dynamodb_metadata_control_arn]
    }
  }

  # Publica el consumo facturable en la cola FIFO de facturacion.
  statement {
    sid       = "PublishBilling"
    actions   = ["sqs:SendMessage", "sqs:GetQueueAttributes"]
    resources = [local.arns.sqs_facturacion]
  }

  # Invoca el normalizador de direcciones (solo si existe).
  dynamic "statement" {
    for_each = var.enable_normalizador ? [1] : []
    content {
      sid       = "InvokeNormalizador"
      actions   = ["lambda:InvokeFunction"]
      resources = ["arn:aws:lambda:${var.region}:${var.account_id}:function:${local.names.lambda_normalizador}"]
    }
  }
}

module "lambda_microservicios_role" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-iam.git?ref=1.9.7"
  count  = var.enable_microservicios ? 1 : 0

  create_role          = var.enable_create_role
  role_name            = "-${local.name_prefix}-lmbd-microservicios" # BURoleFor-dev-647096294147-rcncr-ws5-lmbd-microservicios
  role_description     = "Role for the RecMicroservicios Lambda"
  permissions_boundary = local.permissions_boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume_role.json

  policy_name        = "-${local.name_prefix}-lmbd-microservicios" # BUPolicyFor-dev-647096294147-rcncr-ws5-lmbd-microservicios
  policy_description = "Reconocer Master and Metadata & Control read for the RecMicroservicios Lambda"
  policy_documents   = [data.aws_iam_policy_document.lambda_microservicios[0].json]

  tags = merge(local.default_tags, local.s3_exception_tags)
}
