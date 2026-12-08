# ===========================================================================
# Entrada global (mejora identificada en la Entrega 2): balanceador HTTPS
# externo con Cloud Armor delante de los gateways regionales. Une los dos
# puntos de entrada, aplica WAF al flujo de eventos y conmuta entre regiones
# automáticamente (los NEG serverless de una región caída dejan de recibir).
# ===========================================================================
resource "google_compute_security_policy" "armor" {
  count       = var.enable_global_lb ? 1 : 0
  name        = "academico-armor${local.sufijo}"
  description = "WAF OWASP + límite de tasa por IP para el flujo de eventos"

  rule {
    action      = "deny(403)"
    priority    = 1000
    description = "OWASP: inyección SQL"
    match {
      expr {
        expression = "evaluatePreconfiguredWaf('sqli-v33-stable', {'sensitivity': 1})"
      }
    }
  }

  rule {
    action      = "deny(403)"
    priority    = 1001
    description = "OWASP: XSS"
    match {
      expr {
        expression = "evaluatePreconfiguredWaf('xss-v33-stable', {'sensitivity': 1})"
      }
    }
  }

  rule {
    action      = "rate_based_ban"
    priority    = 2000
    description = "Más de 1200 solicitudes/min por IP -> bloqueo 5 min"
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
    rate_limit_options {
      conform_action   = "allow"
      exceed_action    = "deny(429)"
      enforce_on_key   = "IP"
      ban_duration_sec = 300
      rate_limit_threshold {
        count        = 1200
        interval_sec = 60
      }
    }
  }

  rule {
    action      = "allow"
    priority    = 2147483647
    description = "Regla por defecto"
    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }

  adaptive_protection_config {
    layer_7_ddos_defense_config {
      enable = true
    }
  }
}

resource "google_compute_region_network_endpoint_group" "gw" {
  provider              = google-beta
  for_each              = var.enable_global_lb ? google_api_gateway_gateway.gw : {}
  name                  = "academico-neg-${each.key}${local.sufijo}"
  region                = each.key
  network_endpoint_type = "SERVERLESS"
  serverless_deployment {
    platform = "apigateway.googleapis.com"
    resource = each.value.gateway_id
  }
}

resource "google_compute_backend_service" "gw" {
  provider              = google-beta
  count                 = var.enable_global_lb ? 1 : 0
  name                  = "academico-backend${local.sufijo}"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  protocol              = "HTTPS"
  security_policy       = google_compute_security_policy.armor[0].id

  dynamic "backend" {
    for_each = google_compute_region_network_endpoint_group.gw
    content {
      group = backend.value.id
    }
  }

  log_config {
    enable      = true
    sample_rate = 1.0
  }
}

resource "google_compute_url_map" "lb" {
  count           = var.enable_global_lb ? 1 : 0
  name            = "academico-lb${local.sufijo}"
  default_service = google_compute_backend_service.gw[0].id
}

resource "google_compute_managed_ssl_certificate" "lb" {
  count = var.enable_global_lb ? 1 : 0
  name  = "academico-cert${local.sufijo}"
  managed {
    domains = [var.api_domain]
  }
}

resource "google_compute_ssl_policy" "tls12" {
  count           = var.enable_global_lb ? 1 : 0
  name            = "academico-tls12${local.sufijo}"
  profile         = "MODERN"
  min_tls_version = "TLS_1_2"
}

resource "google_compute_target_https_proxy" "lb" {
  count            = var.enable_global_lb ? 1 : 0
  name             = "academico-https${local.sufijo}"
  url_map          = google_compute_url_map.lb[0].id
  ssl_certificates = [google_compute_managed_ssl_certificate.lb[0].id]
  ssl_policy       = google_compute_ssl_policy.tls12[0].id
}

resource "google_compute_global_address" "lb" {
  count = var.enable_global_lb ? 1 : 0
  name  = "academico-ip${local.sufijo}"
}

resource "google_compute_global_forwarding_rule" "lb" {
  count                 = var.enable_global_lb ? 1 : 0
  name                  = "academico-fr${local.sufijo}"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  ip_address            = google_compute_global_address.lb[0].id
  port_range            = "443"
  target                = google_compute_target_https_proxy.lb[0].id
}
