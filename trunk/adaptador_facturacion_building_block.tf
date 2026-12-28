// README: https://code.experian.local/projects/CFTD/repos/splatam_tf_adptdr_fctrcn/
//
// Artefactos CFT (Jenkins artifactoryDwnld → raíz del repo TF):
//   handler.py → ../handler.py desde el folder del ambiente
//   layer ZIP  → var.billing_layer_zip (default ../)
//
// BUSINESS_RULES_CLASS apunta a business_rules.ProductBusinessRules.
// Esa clase la implementa el equipo en el repositorio de lógica
// (src/billing_function/) y debe quedar dentro del ZIP de la Lambda al
// desplegar la lógica a mano. El stub en trunk/src solo sirve para empaquetar.

module "cft_adaptador_facturacion" {
  source = "git::ssh://git@code.experian.local/CFTD/splatam_tf_adptdr_fctrcn.git?ref=1.2.5"

  project_name                    = var.project_name
  stage                           = var.stage
  tags                            = var.tags
  lambda_filename                 = data.archive_file.lambda_billing.output_path
  lambda_handler                  = "handler.lambda_handler"
  lambda_permissions_boundary_arn = coalesce(var.billing_lambda_permissions_boundary_arn, "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/BUPolicyForBoundaryDTO")
  lambda_layer_arns               = concat([aws_lambda_layer_version.billing_layer.arn], var.billing_lambda_layer_arns)
  vpc_config                      = var.billing_vpc_config

  lambda_environment_variables = merge(
    var.billing_lambda_environment_variables,
    {
      BUSINESS_RULES_CLASS = "business_rules.ProductBusinessRules"
      LOG_LEVEL            = var.billing_log_level
      VERIFY_TLS           = "false"  # Dejar deshabilitado
    }
  )
}
