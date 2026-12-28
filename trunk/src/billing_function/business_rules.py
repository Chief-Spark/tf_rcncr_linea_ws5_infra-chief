# No implementar este archivo.
#
# Este stub existe en el repo Terraform únicamente para que el pipeline de Jenkins
# pueda empaquetar la Lambda (archive_file requiere el archivo).
#
# La implementación de las business rules se hace en el repositorio de lógica
# (src/billing_function/ con arquitectura hexagonal), donde debe existir la clase
# ProductBusinessRules registrada en Terraform como:
#   BUSINESS_RULES_CLASS = "business_rules.ProductBusinessRules"
#
# TODO Implementar las business rules en el repositorio de lógica
# Para esto, sigue esta documentación: https://experian.atlassian.net/wiki/spaces/ESCCFT/pages/563161310/Golden+Path+-+Adaptador+de+Facturacion+como+integrarse+por+DevX#4.-Tus-reglas-de-negocio-(Secci%C3%B3n-2-del-Golden-Path)

# Tras implementar en el repo de lógica, despliega ese repo a mano para que la
# clase quede dentro del ZIP de la Lambda.
