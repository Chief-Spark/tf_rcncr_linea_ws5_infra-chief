# Piezas IAM compartidas por los roles de este stack.
#
# NOMENCLATURA: el modulo eits-tf-aws-iam antepone "BURoleFor" / "BUPolicyFor"
# sin guion. Las librerias (lambda, glue, eventbridge) pueden crear su propio rol,
# pero no con esta nomenclatura; por eso los roles se crean aqui y se les pasan. Por eso role_name / policy_name se pasan con guion inicial:
#   "-${local.name_prefix}-<sufijo>" => BURoleFor-dev-647096294147-rcncr-ws5-<sufijo>

data "aws_iam_policy_document" "lambda_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

# Permisos base de cada Lambda: logs de su propio log group, X-Ray y, si van en
# VPC, gestion de ENIs.
data "aws_iam_policy_document" "lambda_base" {
  for_each = local.lambda_names

  statement {
    sid     = "Logs"
    actions = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [
      "arn:aws:logs:${var.region}:${var.account_id}:log-group:/aws/lambda/${each.value}",
      "arn:aws:logs:${var.region}:${var.account_id}:log-group:/aws/lambda/${each.value}:*"
    ]
  }

  statement {
    sid       = "XRay"
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"]
  }

  dynamic "statement" {
    for_each = var.lambda_vpc_config != null ? [1] : []
    content {
      sid = "VpcEni"
      actions = [
        "ec2:CreateNetworkInterface",
        "ec2:DescribeNetworkInterfaces",
        "ec2:DescribeSubnets",
        "ec2:DeleteNetworkInterface",
        "ec2:AssignPrivateIpAddresses",
        "ec2:UnassignPrivateIpAddresses"
      ]
      resources = ["*"]
    }
  }
}

# Uso de la CMK (S3, SQS, variables de entorno). Vacio si no hay CMK.
data "aws_iam_policy_document" "kms_use" {
  dynamic "statement" {
    for_each = local.kms_enabled ? [1] : []
    content {
      sid       = "KmsUse"
      actions   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
      resources = [local.kms_key_arn]
    }
  }

  # Tablas DynamoDB con la CMK (S3 Import): DynamoDB usa grants sobre la llave.
  dynamic "statement" {
    for_each = local.kms_enabled ? [1] : []
    content {
      sid       = "KmsGrantsForAwsResources"
      actions   = ["kms:CreateGrant"]
      resources = [local.kms_key_arn]
      condition {
        test     = "Bool"
        variable = "kms:GrantIsForAWSResource"
        values   = ["true"]
      }
    }
  }
}

# CMK de la tabla Metadata & Control. La tabla la crea un RITM (no Terraform) y
# viene cifrada con una llave administrada fuera de este repo; en DEV es
# a95211a4, distinta de la CMK del stack. La politica de la LLAVE tambien debe
# permitir a cada rol (RITM): este documento solo cubre el lado IAM. Vacio si la
# variable no se define.
data "aws_iam_policy_document" "kms_metadata_control" {
  dynamic "statement" {
    for_each = var.dynamodb_metadata_control_kms_key_arn != "" ? [1] : []
    content {
      sid       = "KmsMetadataControlViaDynamoDB"
      actions   = ["kms:Decrypt", "kms:Encrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey", "kms:CreateGrant"]
      resources = [var.dynamodb_metadata_control_kms_key_arn]
      condition {
        test     = "StringEquals"
        variable = "kms:ViaService"
        values   = ["dynamodb.${var.region}.amazonaws.com"]
      }
    }
  }
}
