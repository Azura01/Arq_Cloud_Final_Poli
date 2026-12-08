# ===========================================================================
# Observabilidad como código.
# Entrega 2: SLI iniciales (99,5 %, latencia < 2 s) y 3 alertas en JSON.
# Entrega 3: SLO formales en Cloud Monitoring, latencia p95/p99, frescura,
# alertas por burn rate multiventana, uptime multirregión y presupuesto.
# ===========================================================================
locals {
  run_api     = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.nombres.api}\""
  run_funcion = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.nombres.funcion}\""
  canales     = [for c in google_monitoring_notification_channel.email : c.id]

  # Ventanas de burn rate (The Site Reliability Workbook, cap. 5).
  burn = {
    rapido = { largo = "3600s", corto = "300s", factor = 14.4, gravedad = "CRITICAL" } # 2 % del presupuesto en 1 h
    lento  = { largo = "21600s", corto = "1800s", factor = 6, gravedad = "WARNING" }   # 5 % del presupuesto en 6 h
  }
}

resource "google_monitoring_notification_channel" "email" {
  count        = var.alert_email == "" ? 0 : 1
  display_name = "Equipo plataforma APIs (${var.environment})"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

# ---------------- Métricas basadas en logs (Entrega 2) ----------------------
resource "google_logging_metric" "estado" {
  for_each    = toset(["CREATED", "DUPLICATE", "INVALID"])
  name        = "eventos_${lower(each.key)}${replace(local.sufijo, "-", "_")}"
  description = "Eventos con estado ${each.key} en academico-funcion"
  filter      = "${local.run_funcion} AND jsonPayload.status=\"${each.key}\""
  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
  }
}

# ---------------- Servicio y SLO -----------------------------------------
resource "google_monitoring_custom_service" "api" {
  service_id   = "${local.nombres.api}-svc"
  display_name = "API de registro de eventos financieros (${var.environment})"
}

resource "google_monitoring_slo" "disponibilidad" {
  service             = google_monitoring_custom_service.api.service_id
  slo_id              = "disponibilidad"
  display_name        = "Disponibilidad ${var.slo.availability * 100} % (30 días)"
  goal                = var.slo.availability
  rolling_period_days = 30
  request_based_sli {
    good_total_ratio {
      good_service_filter  = "${local.run_api} AND metric.type=\"run.googleapis.com/request_count\" AND metric.labels.response_code_class!=\"5xx\""
      total_service_filter = "${local.run_api} AND metric.type=\"run.googleapis.com/request_count\""
    }
  }
}

resource "google_monitoring_slo" "latencia" {
  for_each = {
    p95 = { goal = 0.95, max = var.slo.latency_p95_ms }
    p99 = { goal = 0.99, max = var.slo.latency_p99_ms }
  }
  service             = google_monitoring_custom_service.api.service_id
  slo_id              = "latencia-${each.key}"
  display_name        = "Latencia ${each.key}: ${each.value.goal * 100} % < ${each.value.max} ms"
  goal                = each.value.goal
  rolling_period_days = 30
  request_based_sli {
    distribution_cut {
      distribution_filter = "${local.run_api} AND metric.type=\"run.googleapis.com/request_latencies\""
      range {
        max = each.value.max
      }
    }
  }
}

# ---------------- Alertas por burn rate (multiventana) ----------------------
resource "google_monitoring_alert_policy" "burn_rate" {
  for_each     = local.burn
  display_name = "SLO disponibilidad: burn rate ${each.key} (> ${each.value.factor}x)"
  combiner     = "AND" # ventana larga Y corta: precisión + reinicio rápido
  severity     = each.value.gravedad

  dynamic "conditions" {
    for_each = [each.value.largo, each.value.corto]
    content {
      display_name = "burn rate > ${each.value.factor} en ${conditions.value}"
      condition_threshold {
        filter          = "select_slo_burn_rate(\"${google_monitoring_slo.disponibilidad.id}\", \"${conditions.value}\")"
        comparison      = "COMPARISON_GT"
        threshold_value = each.value.factor
        duration        = "0s"
      }
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "Se está consumiendo el presupuesto de error a ${each.value.factor}x. 1) Revisar despliegues recientes (¿canary en curso?). 2) Logs de academico-api con severity>=ERROR filtrando por version. 3) Si coincide con un release, ejecutar rollback (docs/runbooks/rollback.md)."
  }
  notification_channels = local.canales
}

# ---------------- Alertas de síntomas (refinan las 3 de la Entrega 2) ------
resource "google_monitoring_alert_policy" "latencia" {
  for_each = {
    p95 = { aligner = "ALIGN_PERCENTILE_95", max = var.slo.latency_p95_ms }
    p99 = { aligner = "ALIGN_PERCENTILE_99", max = var.slo.latency_p99_ms }
  }
  display_name = "API: latencia ${each.key} > ${each.value.max} ms"
  combiner     = "OR"
  severity     = "WARNING"
  conditions {
    display_name = "${each.key} > ${each.value.max} ms durante 10 min"
    condition_threshold {
      filter          = "${local.run_api} AND metric.type=\"run.googleapis.com/request_latencies\""
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.max
      duration        = "600s"
      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = each.value.aligner
        cross_series_reducer = "REDUCE_MAX"
        group_by_fields      = ["resource.labels.location"]
      }
    }
  }
  documentation {
    mime_type = "text/markdown"
    content   = "Latencia ${each.key} sobre el SLO. Revisar instancias activas (¿tope de max_instance_count?), cold starts y latencia de Pub/Sub publish en Cloud Trace."
  }
  notification_channels = local.canales
}

resource "google_monitoring_alert_policy" "dlq" {
  display_name = "DLQ: hay eventos que fallaron 5 veces"
  combiner     = "OR"
  severity     = "ERROR"
  conditions {
    display_name = "mensajes en ${google_pubsub_subscription.dlq.name} > 0"
    condition_threshold {
      filter          = "resource.type=\"pubsub_subscription\" AND resource.labels.subscription_id=\"${google_pubsub_subscription.dlq.name}\" AND metric.type=\"pubsub.googleapis.com/subscription/num_undelivered_messages\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "60s"
      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }
    }
  }
  documentation {
    mime_type = "text/markdown"
    content   = "Eventos en la DLQ. Revisar el log INVALID/ERROR por event_id; corregir la causa y reprocesar con: gcloud pubsub subscriptions pull ${google_pubsub_subscription.dlq.name}."
  }
  notification_channels = local.canales
}

resource "google_monitoring_alert_policy" "frescura" {
  display_name = "Frescura: evento sin procesar > ${var.slo.freshness_s} s"
  combiner     = "OR"
  severity     = "ERROR"
  conditions {
    display_name = "oldest_unacked_message_age > ${var.slo.freshness_s} s durante 5 min"
    condition_threshold {
      filter          = "resource.type=\"pubsub_subscription\" AND resource.labels.subscription_id=\"${google_pubsub_subscription.funcion_push.name}\" AND metric.type=\"pubsub.googleapis.com/subscription/oldest_unacked_message_age\""
      comparison      = "COMPARISON_GT"
      threshold_value = var.slo.freshness_s
      duration        = "300s"
      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }
    }
  }
  documentation {
    mime_type = "text/markdown"
    content   = "La cola se está acumulando. Verificar errores de la función, max_instance_count y disponibilidad de Firestore."
  }
  notification_channels = local.canales
}

# ---------------- Uptime multirregión ---------------------------------------
resource "google_monitoring_uptime_check_config" "gateway" {
  for_each     = google_api_gateway_gateway.gw
  display_name = "Uptime ${each.value.gateway_id}"
  timeout      = "10s"
  period       = "60s"
  http_check {
    path         = "/health"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }
  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = each.value.default_hostname
    }
  }
  selected_regions = ["USA_IOWA", "USA_VIRGINIA", "SOUTH_AMERICA"]
}

# Alerta de uptime: falla vista desde fuera en al menos 2 de las 3 ubicaciones
# de sondeo (evita falsos positivos por un problema de red de una sola ubicación).
resource "google_monitoring_alert_policy" "uptime" {
  for_each     = google_monitoring_uptime_check_config.gateway
  display_name = "Uptime: ${each.key} no responde"
  combiner     = "OR"
  severity     = "CRITICAL"
  conditions {
    display_name = "check_passed falso en >= 2 ubicaciones"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND metric.labels.check_id=\"${each.value.uptime_check_id}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1
      duration        = "60s"
      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["resource.label.*"]
      }
      trigger {
        count = 1
      }
    }
  }
  documentation {
    mime_type = "text/markdown"
    content   = "El gateway de ${each.key} no responde desde fuera. El LB global deja de enviarle tráfico; seguir docs/runbooks/failover-regional.md."
  }
  notification_channels = local.canales
}

# ---------------- Presupuesto (recomendación de la Entrega 2) ---------------
resource "google_billing_budget" "mensual" {
  count           = var.billing_account == "" ? 0 : 1
  billing_account = var.billing_account
  display_name    = "academico-${var.environment}-presupuesto"
  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
    labels   = { entorno = var.environment }
  }
  amount {
    specified_amount {
      currency_code = "USD"
      units         = tostring(var.monthly_budget_usd)
    }
  }
  dynamic "threshold_rules" {
    for_each = [0.5, 0.9, 1.0]
    content {
      threshold_percent = threshold_rules.value
    }
  }
}

# ---------------- Dashboard ------------------------------------------------
resource "google_monitoring_dashboard" "slo" {
  dashboard_json = jsonencode({
    displayName = "academico ${var.environment}: SLO y flujo de eventos"
    mosaicLayout = {
      columns = 12
      tiles = [
        {
          width = 6, height = 4, xPos = 0, yPos = 0
          widget = {
            title = "Solicitudes por clase de respuesta (API)"
            xyChart = { dataSets = [{
              timeSeriesQuery = { timeSeriesFilter = {
                filter      = "${local.run_api} AND metric.type=\"run.googleapis.com/request_count\""
                aggregation = { alignmentPeriod = "60s", perSeriesAligner = "ALIGN_RATE", crossSeriesReducer = "REDUCE_SUM", groupByFields = ["metric.labels.response_code_class"] }
              } }
              plotType = "STACKED_AREA"
            }] }
          }
        },
        {
          width = 6, height = 4, xPos = 6, yPos = 0
          widget = {
            title = "Latencia API p50 / p95 / p99 (ms)"
            xyChart = {
              dataSets = [for a in ["ALIGN_PERCENTILE_50", "ALIGN_PERCENTILE_95", "ALIGN_PERCENTILE_99"] : {
                timeSeriesQuery = { timeSeriesFilter = {
                  filter      = "${local.run_api} AND metric.type=\"run.googleapis.com/request_latencies\""
                  aggregation = { alignmentPeriod = "60s", perSeriesAligner = a, crossSeriesReducer = "REDUCE_MAX" }
                } }
                plotType = "LINE"
              }]
              thresholds = [{ value = var.slo.latency_p95_ms, label = "SLO p95" }, { value = var.slo.latency_p99_ms, label = "SLO p99" }]
            }
          }
        },
        {
          width = 4, height = 4, xPos = 0, yPos = 4
          widget = {
            title = "Mensajes pendientes y antigüedad (frescura)"
            xyChart = { dataSets = [{
              timeSeriesQuery = { timeSeriesFilter = {
                filter      = "resource.type=\"pubsub_subscription\" AND resource.labels.subscription_id=\"${google_pubsub_subscription.funcion_push.name}\" AND metric.type=\"pubsub.googleapis.com/subscription/oldest_unacked_message_age\""
                aggregation = { alignmentPeriod = "60s", perSeriesAligner = "ALIGN_MAX" }
              } }
              plotType = "LINE"
            }] }
          }
        },
        {
          width = 4, height = 4, xPos = 4, yPos = 4
          widget = {
            title = "Instancias activas por servicio y región"
            xyChart = { dataSets = [{
              timeSeriesQuery = { timeSeriesFilter = {
                filter      = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/container/instance_count\""
                aggregation = { alignmentPeriod = "60s", perSeriesAligner = "ALIGN_MAX", crossSeriesReducer = "REDUCE_SUM", groupByFields = ["resource.labels.service_name", "resource.labels.location"] }
              } }
              plotType = "LINE"
            }] }
          }
        },
        {
          width = 4, height = 4, xPos = 8, yPos = 4
          widget = {
            title = "Eventos CREATED / DUPLICATE / INVALID"
            xyChart = { dataSets = [for k, m in google_logging_metric.estado : {
              timeSeriesQuery = { timeSeriesFilter = {
                filter      = "metric.type=\"logging.googleapis.com/user/${m.name}\""
                aggregation = { alignmentPeriod = "300s", perSeriesAligner = "ALIGN_SUM", crossSeriesReducer = "REDUCE_SUM" }
              } }
              plotType = "STACKED_BAR"
            }] }
          }
        },
      ]
    }
  })
}
