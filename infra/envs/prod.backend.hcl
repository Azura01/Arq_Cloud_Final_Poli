# Reemplazar <ACCOUNT_ID> por el ID de la cuenta (lo crea infra/bootstrap).
bucket         = "orders-tfstate-<ACCOUNT_ID>"
key            = "orders/prod/terraform.tfstate"
region         = "us-east-1"
dynamodb_table = "orders-tfstate-lock"
encrypt        = true
