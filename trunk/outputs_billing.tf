# ============================================================================
# SPLatam Golden Path Billing Adapter outputs
# ============================================================================

output "billing_sqs_queue_arn" {
  description = "ARN of the billing SQS queue"
  value       = module.cft_adaptador_facturacion.sqs_queue_arn
}

output "billing_sqs_queue_url" {
  description = "URL of the billing SQS queue"
  value       = module.cft_adaptador_facturacion.sqs_queue_url
}

output "billing_sqs_queue_id" {
  description = "ID of the billing SQS queue"
  value       = module.cft_adaptador_facturacion.sqs_queue_id
}

output "billing_sqs_dlq_arn" {
  description = "ARN of the billing Dead Letter Queue"
  value       = module.cft_adaptador_facturacion.sqs_dlq_arn
}

output "billing_sqs_dlq_url" {
  description = "URL of the billing Dead Letter Queue"
  value       = module.cft_adaptador_facturacion.sqs_dlq_url
}

output "billing_sqs_dlq_id" {
  description = "ID of the billing Dead Letter Queue"
  value       = module.cft_adaptador_facturacion.sqs_dlq_id
}

output "billing_lambda_function_name" {
  description = "Name of the billing Lambda function"
  value       = module.cft_adaptador_facturacion.lambda_function_name
}

output "billing_lambda_function_arn" {
  description = "ARN of the billing Lambda function"
  value       = module.cft_adaptador_facturacion.lambda_function_arn
}

output "billing_lambda_invoke_arn" {
  description = "Invoke ARN of the billing Lambda function"
  value       = module.cft_adaptador_facturacion.lambda_invoke_arn
}

output "billing_lambda_role_arn" {
  description = "ARN of the billing Lambda IAM role"
  value       = module.cft_adaptador_facturacion.lambda_role_arn
}

output "billing_lambda_role_name" {
  description = "Name of the billing Lambda IAM role"
  value       = module.cft_adaptador_facturacion.lambda_role_name
}

output "billing_sqs_lambda_event_source_mapping_arns" {
  description = "ARNs of the SQS to Lambda event source mappings"
  value       = module.cft_adaptador_facturacion.sqs_lambda_event_source_mapping_arns
}

output "billing_sqs_lambda_event_source_mapping_ids" {
  description = "IDs of the SQS to Lambda event source mappings"
  value       = module.cft_adaptador_facturacion.sqs_lambda_event_source_mapping_ids
}
