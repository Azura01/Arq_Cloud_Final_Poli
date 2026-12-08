output "api_urls" {
  description = "URL de Cloud Run de la API por región (sin acceso público)."
  value       = { for r, s in google_cloud_run_v2_service.api : r => s.uri }
}

output "funcion_urls" {
  value = { for r, s in google_cloud_run_v2_service.funcion : r => s.uri }
}

output "gateway_hosts" {
  description = "Host público de cada gateway regional."
  value       = { for r, g in google_api_gateway_gateway.gw : r => "https://${g.default_hostname}" }
}

output "lb_ip" {
  value = var.enable_global_lb ? google_compute_global_address.lb[0].address : null
}

output "artifact_registry" {
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.imagenes.repository_id}"
}

output "servicios" {
  value = { api = local.nombres.api, funcion = local.nombres.funcion, regiones = local.regiones }
}

output "slo_ids" {
  value = merge({ disponibilidad = google_monitoring_slo.disponibilidad.id }, { for k, s in google_monitoring_slo.latencia : k => s.id })
}
