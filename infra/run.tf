# ===========================================================================
# Cómputo: Cloud Run (multizona por diseño) en una o dos regiones.
# Terraform gestiona la CONFIGURACIÓN; el pipeline publica las revisiones y
# mueve el tráfico (canary), por eso se ignoran imagen, revisión y tráfico.
# ===========================================================================
resource "google_cloud_run_v2_service" "api" {
  for_each            = toset(local.regiones)
  name                = local.nombres.api
  location            = each.value
  ingress             = "INGRESS_TRAFFIC_ALL" # protegido por IAM: solo el gateway invoca
  deletion_protection = var.environment == "prod"

  template {
    service_account                  = google_service_account.sa["api"].email
    max_instance_request_concurrency = var.api_scaling.concurrency
    timeout                          = "30s"

    scaling {
      min_instance_count = var.api_scaling.min
      max_instance_count = var.api_scaling.max
    }

    containers {
      image = var.api_image
      resources {
        limits            = { cpu = "1", memory = "512Mi" }
        cpu_idle          = true
        startup_cpu_boost = true # reduce el cold start medido en la Entrega 2 (2,3 s)
      }
      env {
        name  = "TOPIC_ID"
        value = google_pubsub_topic.eventos.name
      }
      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }
      startup_probe {
        http_get {
          path = "/health"
        }
        period_seconds    = 2
        failure_threshold = 15
      }
      liveness_probe {
        http_get {
          path = "/health"
        }
        period_seconds = 30
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      template[0].revision,
      traffic,
      client,
      client_version,
    ]
  }
}

resource "google_cloud_run_v2_service" "funcion" {
  for_each            = toset(local.regiones)
  name                = local.nombres.funcion
  location            = each.value
  ingress             = "INGRESS_TRAFFIC_INTERNAL_ONLY" # solo Pub/Sub (fuente interna) la invoca
  deletion_protection = var.environment == "prod"

  template {
    service_account                  = google_service_account.sa["funcion"].email
    max_instance_request_concurrency = var.funcion_scaling.concurrency
    timeout                          = "60s" # = ack deadline de la suscripción

    scaling {
      min_instance_count = var.funcion_scaling.min
      max_instance_count = var.funcion_scaling.max
    }

    containers {
      image = var.funcion_image
      resources {
        limits            = { cpu = "1", memory = "512Mi" }
        cpu_idle          = true
        startup_cpu_boost = true
      }
      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }
      env {
        name  = "FIRESTORE_DATABASE"
        value = google_firestore_database.eventos.name
      }
      env {
        name = "CLAVE_INTEGRIDAD"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.integridad.secret_id
            version = "latest"
          }
        }
      }
      startup_probe {
        http_get {
          path = "/health"
        }
        period_seconds    = 2
        failure_threshold = 15
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      template[0].revision,
      traffic,
      client,
      client_version,
    ]
  }

  depends_on = [google_secret_manager_secret_iam_member.funcion_secreto]
}
