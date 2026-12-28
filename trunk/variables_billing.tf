variable "billing_log_level" {
  description = "Nivel de log inyectado como `LOG_LEVEL`. Valores: `DEBUG`, `INFO`"
  type        = string
  default     = "INFO"

  validation {
    condition     = contains(["DEBUG", "INFO"], var.billing_log_level)
    error_message = "billing_log_level must be one of: DEBUG, INFO."
  }
}

variable "billing_lambda_permissions_boundary_arn" {
  description = "ARN del permissions boundary del rol. Null usa `BUPolicyForBoundaryDTO` de la cuenta"
  type        = string
  default     = null
}

variable "billing_lambda_layer_arns" {
  description = "Capas adicionales además de la capa CFT de facturación (máx. 4 extras; AWS permite 5 en total)"
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.billing_lambda_layer_arns) <= 4
    error_message = "billing_lambda_layer_arns accepts at most 4 additional layer ARNs (1 slot reserved for the CFT billing layer)."
  }
}

variable "billing_lambda_environment_variables" {
  description = "Variables fusionadas con claves fijas del BB y golden path (`BUSINESS_RULES_CLASS`, `LOG_LEVEL`, etc.). No redefinir claves reservadas"
  type        = map(string)
  default     = {}
}

variable "billing_vpc_config" {
  description = "VPC de la Lambda: `security_group_ids` y `subnet_ids`. Null = sin VPC"
  type = object({
    security_group_ids = list(string)
    subnet_ids         = list(string)
  })
  default = null
}

variable "billing_layer_zip" {
  description = "Ruta al ZIP de la capa CFT descargado por Jenkins/Artifactory"
  type        = string
  default     = "../splatam-ap-adptdr-fctrcn_1.2.0.zip"
}

variable "billing_layer_version" {
  description = "Versión de la capa para trazabilidad y `source_code_hash`"
  type        = string
  default     = "1.2.0"
}
