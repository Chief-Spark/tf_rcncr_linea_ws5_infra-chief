# ZIP de la Lambda del Golden Path de Facturación (bootstrap TF).
# - handler.py: lo baja Jenkins (artifactoryDwnld) a la raíz del workspace.
# - business_rules.py: stub en trunk/src/billing_function/ (empaquetado).
#   La implementación real + handler.py viven en el repo de lógica
#   (src/lambdas/billing_function/); el deploy lambda-zip debe incluir ambos.
# Tras before_deploy (cp trunk/* → develop|qa|...), path.module es el folder del ambiente.
data "archive_file" "lambda_billing" {
  type        = "zip"
  output_path = "${path.module}/src/lambda_billing.zip"

  source {
    content  = file("${path.module}/../handler.py")
    filename = "handler.py"
  }

  source {
    content  = file("${path.module}/src/billing_function/business_rules.py")
    filename = "business_rules.py"
  }
}
