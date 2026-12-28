# Alarmas de facturacion. Un consumo en la DLQ es un cobro que no llego a CFT
# ni quedo archivado: hay que revisarlo y redirigirlo (redrive) a mano.
# La edad del mensaje mas viejo detecta la cola atascada (Lambda apagada o
# fallando) antes de que venza la retencion de 14 dias.
resource "aws_cloudwatch_metric_alarm" "facturacion_dlq" {
  alarm_name          = "${local.name_prefix}-facturacion-dlq-alarm"
  alarm_description   = "Hay consumos de facturacion en la DLQ: revisar y hacer redrive."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.facturacion_dlq.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.facturacion_alarmas_sns_arn != "" ? [var.facturacion_alarmas_sns_arn] : []
  ok_actions          = var.facturacion_alarmas_sns_arn != "" ? [var.facturacion_alarmas_sns_arn] : []

  tags = local.default_tags
}

resource "aws_cloudwatch_metric_alarm" "facturacion_atraso" {
  alarm_name          = "${local.name_prefix}-facturacion-atraso-alarm"
  alarm_description   = "La cola de facturacion no se esta consumiendo."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateAgeOfOldestMessage"
  dimensions          = { QueueName = aws_sqs_queue.facturacion.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 3
  threshold           = var.facturacion_edad_maxima_segundos
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.facturacion_alarmas_sns_arn != "" ? [var.facturacion_alarmas_sns_arn] : []
  ok_actions          = var.facturacion_alarmas_sns_arn != "" ? [var.facturacion_alarmas_sns_arn] : []

  tags = local.default_tags
}

# El consolidado diario falla la invocacion si algun grupo no se pudo publicar
# (queda FALLIDO y el siguiente reproceso lo reintenta).
resource "aws_cloudwatch_metric_alarm" "facturacion_errores" {
  count = var.enable_lambdas ? 1 : 0

  alarm_name          = "${local.name_prefix}-facturacion-errores-alarm"
  alarm_description   = "La Lambda de Facturacion fallo (consumo o consolidado diario): revisar el log y el resumen en facturacion/consolidados/."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = module.lambda["facturacion"].function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.facturacion_alarmas_sns_arn != "" ? [var.facturacion_alarmas_sns_arn] : []
  ok_actions          = var.facturacion_alarmas_sns_arn != "" ? [var.facturacion_alarmas_sns_arn] : []

  tags = local.default_tags
}
