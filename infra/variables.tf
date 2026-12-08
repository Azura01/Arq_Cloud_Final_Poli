variable "project" {
  description = "Nombre corto del proyecto (prefijo de recursos)."
  type        = string
  default     = "orders"
}

variable "environment" {
  description = "Entorno: dev | prod."
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment debe ser dev o prod."
  }
}

variable "repository" {
  description = "Repositorio fuente (trazabilidad en tags)."
  type        = string
  default     = "Azura01/Arq_Cloud_Final_Poli"
}

variable "region" {
  description = "Región primaria."
  type        = string
  default     = "us-east-1"
}

variable "dr_region" {
  description = "Región secundaria para recuperación ante desastres."
  type        = string
  default     = "us-west-2"
}

variable "enable_dr_replica" {
  description = "Crea réplica de DynamoDB Global Table en la región DR."
  type        = bool
  default     = false
}

variable "lambda_package_path" {
  description = "Ruta al ZIP reproducible generado por scripts/build.sh."
  type        = string
  default     = "../dist/orders-api.zip"
}

variable "app_version" {
  description = "Versión de la aplicación (git SHA) expuesta en el header X-App-Version."
  type        = string
  default     = "local"
}

variable "lambda_memory_mb" {
  type    = number
  default = 512
}

variable "reserved_concurrency" {
  description = "Concurrencia reservada: tope de escalado que protege DynamoDB y la cuenta."
  type        = number
  default     = 100
}

variable "provisioned_concurrency" {
  description = "Mín/máx de concurrencia aprovisionada autoescalada (0 = desactivado)."
  type = object({
    min = number
    max = number
  })
  default = { min = 0, max = 0 }
}

variable "deployment_config_name" {
  description = "Estrategia de CodeDeploy (Canary/Linear/AllAtOnce)."
  type        = string
  default     = "CodeDeployDefault.LambdaCanary10Percent5Minutes"
}

variable "api_throttle" {
  description = "Límite de tasa y ráfaga del stage de API Gateway."
  type = object({
    rate_limit  = number
    burst_limit = number
  })
  default = { rate_limit = 200, burst_limit = 400 }
}

variable "log_retention_days" {
  type    = number
  default = 30
}

variable "alarm_email" {
  description = "Correo suscrito al tópico de alertas (vacío = sin suscripción)."
  type        = string
  default     = ""
}

variable "slo" {
  description = "Objetivos de nivel de servicio."
  type = object({
    availability_target = number # p. ej. 0.999
    latency_p95_ms      = number
    latency_p99_ms      = number
  })
  default = {
    availability_target = 0.999
    latency_p95_ms      = 300
    latency_p99_ms      = 800
  }
}
