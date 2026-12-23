# Rol de la Lambda de Facturacion: lee la cola SQS de facturacion y llama al API
# de facturacion electronica (otra cuenta).
data "aws_iam_policy_document" "lambda_facturacion" {
  source_policy_documents = [
    data.aws_iam_policy_document.lambda_base["facturacion"].json,
    data.aws_iam_policy_document.kms_use.json
  ]

  statement {
    sid       = "ConsumeQueue"
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes"]
    resources = [local.arns.sqs_facturacion]
  }

  # Cola del Adaptador de Facturacion de CFT (otra cuenta). Su politica de cola
  # debe permitir SendMessage a este rol.
  dynamic "statement" {
    for_each = var.facturacion_cft_queue_arn != "" ? [1] : []
    content {
      sid       = "SendCftAdapterQueue"
      actions   = ["sqs:SendMessage", "sqs:GetQueueAttributes"]
      resources = [var.facturacion_cft_queue_arn]
    }
  }

  # CMK de la cola de CFT, si la cifra con llave propia (su politica de llave
  # tambien debe permitir a este rol).
  dynamic "statement" {
    for_each = var.facturacion_cft_kms_key_arn != "" ? [1] : []
    content {
      sid       = "UseCftAdapterQueueKey"
      actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
      resources = [var.facturacion_cft_kms_key_arn]
    }
  }

  # Solo si el API de facturacion electronica usa autenticacion IAM.
  dynamic "statement" {
    for_each = var.facturacion_api_execute_arn != "" ? [1] : []
    content {
      sid       = "InvokeFacturacionApi"
      actions   = ["execute-api:Invoke"]
      resources = [var.facturacion_api_execute_arn]
    }
  }
}

module "lambda_facturacion_role" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-iam.git?ref=1.9.7"

  create_role          = var.enable_create_role
  role_name            = "-${local.name_prefix}-lmbd-facturacion" # BURoleFor-dev-647096294147-rcncr-ws5-lmbd-facturacion
  role_description     = "Role for the Facturacion Lambda"
  permissions_boundary = local.permissions_boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume_role.json

  policy_name        = "-${local.name_prefix}-lmbd-facturacion" # BUPolicyFor-dev-647096294147-rcncr-ws5-lmbd-facturacion
  policy_description = "SQS facturacion consume for the Facturacion Lambda"
  policy_documents   = [data.aws_iam_policy_document.lambda_facturacion.json]

  tags = local.default_tags
}
