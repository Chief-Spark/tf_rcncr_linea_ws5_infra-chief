# Billing Layer del Golden Path de Facturación.
# El ZIP lo descarga Jenkins desde Artifactory (artifactoryDwnld) y queda
# en la raíz del workspace (p. ej. splatam-ap-adptdr-fctrcn_1.2.0.zip).
resource "aws_lambda_layer_version" "billing_layer" {
  layer_name          = "${var.stage}-${data.aws_caller_identity.current.account_id}-${var.project_name}-billing-layer"
  compatible_runtimes = ["python3.13"]
  description         = "CFT Golden Path de Facturación — splatam_ap_adptdr_fctrcn ${var.billing_layer_version}"
  filename            = var.billing_layer_zip
  source_code_hash    = base64sha256(var.billing_layer_version)
}
