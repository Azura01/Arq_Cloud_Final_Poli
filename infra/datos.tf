# ===========================================================================
# Datos: Firestore multirregional (nam5), PITR, respaldos y secreto.
# Entrega 2 usaba la base regional academico-eventos (us-central1); como la
# ubicación de una base es inmutable, se crea academico-eventos-mr en nam5 y
# los datos se migran con export/import (docs/runbook-migracion-firestore.md).
# ===========================================================================
resource "google_firestore_database" "eventos" {
  name                              = local.nombres.firestore
  location_id                       = var.firestore_location
  type                              = "FIRESTORE_NATIVE"
  concurrency_mode                  = "OPTIMISTIC"
  point_in_time_recovery_enablement = "POINT_IN_TIME_RECOVERY_ENABLED" # 7 días, granularidad de 1 min
  delete_protection_state           = var.environment == "prod" ? "DELETE_PROTECTION_ENABLED" : "DELETE_PROTECTION_DISABLED"
  deletion_policy                   = var.environment == "prod" ? "ABANDON" : "DELETE"
}

# Respaldos programados: diarios (7 días) y semanales (14 semanas).
resource "google_firestore_backup_schedule" "diario" {
  database  = google_firestore_database.eventos.name
  retention = "604800s"
  daily_recurrence {}
}

resource "google_firestore_backup_schedule" "semanal" {
  count     = var.environment == "prod" ? 1 : 0
  database  = google_firestore_database.eventos.name
  retention = "8467200s"
  weekly_recurrence {
    day = "SUNDAY"
  }
}

# Clave HMAC para el hash de integridad de cada evento. Terraform crea el
# contenedor; el valor se carga fuera de banda y nunca vive en el repositorio.
resource "google_secret_manager_secret" "integridad" {
  secret_id = "academico-clave-integridad${local.sufijo}"
  replication {
    auto {}
  }
}

# Registro de imágenes con etiquetas inmutables y limpieza automática.
resource "google_artifact_registry_repository" "imagenes" {
  location      = var.region
  repository_id = "academico${local.sufijo}"
  format        = "DOCKER"
  description   = "Imágenes de academico-api y academico-funcion"
  docker_config {
    immutable_tags = true
  }
  cleanup_policies {
    id     = "conservar-20-recientes"
    action = "KEEP"
    most_recent_versions {
      keep_count = 20
    }
  }
}
