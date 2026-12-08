# Tabla de pedidos: on-demand (escala automáticamente por partición), Multi-AZ
# nativo (3 AZ por región), PITR (RPO de segundos) y réplica multi-región
# activa-activa opcional (Global Table v2019.11.21, replicación asíncrona < 1 s).
resource "aws_dynamodb_table" "orders" {
  name                        = "${local.name}-orders"
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "pk"
  deletion_protection_enabled = var.environment == "prod"
  stream_enabled              = var.enable_dr_replica # requerido por Global Tables
  stream_view_type            = var.enable_dr_replica ? "NEW_AND_OLD_IMAGES" : null

  attribute {
    name = "pk"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.main.arn
  }

  dynamic "replica" {
    for_each = var.enable_dr_replica ? [var.dr_region] : []
    content {
      region_name            = replica.value
      kms_key_arn            = aws_kms_key.dr[0].arn
      point_in_time_recovery = true
      propagate_tags         = true
    }
  }
}
