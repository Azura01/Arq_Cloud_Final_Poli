variable "project_id" {
  description = "Proyecto GCP de la plataforma (Entregas 1 y 2)."
  type        = string
  default     = "transglobal-gcp-pr"
}

variable "environment" {
  description = "Entorno: dev | prod."
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment debe ser dev o prod."
  }
}

variable "region" {
  description = "Región primaria (la de las Entregas 1 y 2)."
  type        = string
  default     = "us-central1"
}

variable "secondary_region" {
  description = "Región secundaria para alta disponibilidad multirregión."
  type        = string
  default     = "us-east1"
}

variable "enable_secondary_region" {
  description = "Despliega API, función y gateway también en la región secundaria."
  type        = bool
  default     = false
}

variable "active_region" {
  description = "Región que recibe los mensajes push de Pub/Sub (cambia en un failover)."
  type        = string
  default     = "us-central1"
}

variable "firestore_location" {
  description = "Ubicación de Firestore. nam5 = multirregión (us-central1 + us-east1, réplica síncrona)."
  type        = string
  default     = "nam5"
}

variable "api_image" {
  description = "Imagen de la API por digest (la fija el pipeline). Solo se usa al crear el servicio."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "funcion_image" {
  description = "Imagen de la función por digest (la fija el pipeline). Solo se usa al crear el servicio."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "api_scaling" {
  description = "Autoescalado de la API (Entrega 2: min 0, max 2, concurrencia 20)."
  type = object({
    min         = number
    max         = number
    concurrency = number
  })
  default = { min = 0, max = 4, concurrency = 20 }
}

variable "funcion_scaling" {
  description = "Autoescalado de la función (Entrega 2: max 3, concurrencia 1)."
  type = object({
    min         = number
    max         = number
    concurrency = number
  })
  default = { min = 0, max = 5, concurrency = 10 }
}

variable "enable_global_lb" {
  description = "Balanceador HTTPS global con Cloud Armor delante de los gateways regionales."
  type        = bool
  default     = false
}

variable "api_domain" {
  description = "Dominio público del balanceador (certificado administrado)."
  type        = string
  default     = "api.transglobal.example.com"
}

variable "bq_dataset" {
  description = "Dataset de BigQuery de la Entrega 1 (vacío = sin suscripción analítica)."
  type        = string
  default     = ""
}

variable "alert_email" {
  description = "Correo para las alertas (vacío = sin canal)."
  type        = string
  default     = ""
}

variable "billing_account" {
  description = "Cuenta de facturación para la alerta de presupuesto (vacío = sin presupuesto)."
  type        = string
  default     = ""
}

variable "monthly_budget_usd" {
  type    = number
  default = 50
}

variable "slo" {
  description = "Objetivos de nivel de servicio (refinan los SLI iniciales de la Entrega 2)."
  type = object({
    availability   = number # proporción de solicitudes no 5xx
    latency_p95_ms = number
    latency_p99_ms = number
    freshness_s    = number # antigüedad máxima del mensaje más viejo sin procesar
  })
  default = {
    availability   = 0.999
    latency_p95_ms = 300
    latency_p99_ms = 1000
    freshness_s    = 60
  }
}
