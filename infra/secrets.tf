# Secreto del proveedor de pagos. Terraform crea el contenedor cifrado; el valor
# se carga fuera de banda (consola/CLI) y NUNCA vive en el repositorio ni en el estado.
resource "aws_secretsmanager_secret" "payment_api_key" {
  name                    = "${local.name}/payment-provider/api-key"
  description             = "API key del proveedor de pagos"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = var.environment == "prod" ? 30 : 0
}
