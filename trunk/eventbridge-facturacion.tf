# Consolidado diario de facturacion (Masivo Transaccional de RCT 3.0).
# RCT 3.0 factura un total por suscriptor, producto y dia, y rechaza la fecha
# de hoy: la regla invoca la Lambda de Facturacion despues de medianoche en
# Colombia con {"consolidar": {}} y la Lambda consolida el dia anterior.
# La regla se crea siempre y nace DISABLED (var.facturacion_consolidado_habilitado).
resource "aws_cloudwatch_event_rule" "facturacion_consolidado" {
  count = var.enable_lambdas ? 1 : 0

  name                = "${local.name_prefix}-facturacion-consolidado-rule"
  description         = "Consolidado diario de facturacion: invoca la Lambda de Facturacion con el dia anterior"
  schedule_expression = var.facturacion_consolidado_cron
  state               = var.facturacion_consolidado_habilitado ? "ENABLED" : "DISABLED"

  tags = local.default_tags
}

resource "aws_cloudwatch_event_target" "facturacion_consolidado" {
  count = var.enable_lambdas ? 1 : 0

  rule      = aws_cloudwatch_event_rule.facturacion_consolidado[0].name
  target_id = "facturacion-consolidado"
  arn       = module.lambda["facturacion"].arn
  input     = jsonencode({ consolidar = {} })

  retry_policy {
    maximum_retry_attempts       = 2
    maximum_event_age_in_seconds = 3600
  }
}

resource "aws_lambda_permission" "facturacion_consolidado" {
  count = var.enable_lambdas ? 1 : 0

  statement_id  = "AllowEventBridgeConsolidado"
  action        = "lambda:InvokeFunction"
  function_name = module.lambda["facturacion"].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.facturacion_consolidado[0].arn
}
