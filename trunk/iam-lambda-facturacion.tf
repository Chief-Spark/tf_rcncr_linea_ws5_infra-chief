# Rol de la Lambda de Facturacion: lee la cola SQS de facturacion y llama al API
# de facturacion electronica (otra cuenta).
data "aws_iam_policy_document" "lambda_facturacion" {
  source_policy_documents = [
    data.aws_iam_policy_document.lambda_base["facturacion"].json,
    data.aws_iam_policy_document.kms_use.json,
    data.aws_iam_policy_document.kms_metadata_control.json
  ]

  statement {
    sid       = "ConsumeQueue"
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes"]
    resources = [local.arns.sqs_facturacion]
  }

  # Consumos pendientes de cobro (sin CFT, o para reenvio).
  statement {
    sid       = "PendingBillingObjects"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${local.arns.s3_staging}/facturacion/pendientes/*"]
  }

  # Resumen del consolidado diario (evidencia de lo enviado por dia).
  statement {
    sid       = "BillingSummaryObjects"
    actions   = ["s3:PutObject"]
    resources = ["${local.arns.s3_staging}/facturacion/consolidados/*"]
  }

  statement {
    sid       = "ListPendingBilling"
    actions   = ["s3:ListBucket"]
    resources = [local.arns.s3_staging]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["facturacion/pendientes/*"]
    }
  }

  # Idempotencia por requestId: solo los items FACT#*.
  dynamic "statement" {
    for_each = local.has_control_table
    content {
      sid       = "BillingIdempotency"
      actions   = ["dynamodb:GetItem", "dynamodb:PutItem"]
      resources = [local.dynamodb_metadata_control_arn]
      condition {
        test     = "ForAllValues:StringLike"
        variable = "dynamodb:LeadingKeys"
        values   = ["FACT#*"]
      }
    }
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

  # Cola fct-queue del Golden Path Adaptador de Facturacion (misma cuenta).
  dynamic "statement" {
    for_each = var.facturacion_masivo_queue_arn != "" ? [1] : []
    content {
      sid       = "SendMasivoAdapterQueue"
      actions   = ["sqs:SendMessage", "sqs:GetQueueAttributes"]
      resources = [var.facturacion_masivo_queue_arn]
    }
  }

  dynamic "statement" {
    for_each = var.facturacion_masivo_kms_key_arn != "" ? [1] : []
    content {
      sid       = "UseMasivoAdapterQueueKey"
      actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
      resources = [var.facturacion_masivo_kms_key_arn]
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
