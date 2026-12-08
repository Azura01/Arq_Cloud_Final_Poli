terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  # Configuración parcial: bucket/key/región se inyectan con -backend-config
  # (ver envs/<env>.backend.hcl). Estado cifrado y con bloqueo en DynamoDB.
  backend "s3" {}
}
