resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.name}-api"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_lambda_function" "api" {
  function_name = "${local.name}-api"
  description   = "Orders API (${var.environment})"
  role          = aws_iam_role.lambda.arn
  runtime       = "python3.12"
  architectures = ["x86_64"]
  handler       = "orders.handler.lambda_handler"
  memory_size   = var.lambda_memory_mb
  timeout       = 10

  filename         = var.lambda_package_path
  source_code_hash = filebase64sha256(var.lambda_package_path)

  # Cada cambio de código publica una versión inmutable; CodeDeploy mueve el
  # alias 'live' hacia ella de forma gradual (canary).
  publish = true

  reserved_concurrent_executions = var.reserved_concurrency
  kms_key_arn                    = aws_kms_key.main.arn

  tracing_config {
    mode = "Active"
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.lambda.name
  }

  environment {
    variables = {
      TABLE_NAME                   = aws_dynamodb_table.orders.name
      PAYMENT_SECRET_ARN           = aws_secretsmanager_secret.payment_api_key.arn
      APP_VERSION                  = var.app_version
      POWERTOOLS_SERVICE_NAME      = "orders-api"
      POWERTOOLS_METRICS_NAMESPACE = "OrdersPlatform"
      POWERTOOLS_LOG_LEVEL         = var.environment == "prod" ? "INFO" : "DEBUG"
    }
  }

  depends_on = [aws_iam_role_policy.lambda]
}

# Alias estable al que apunta API Gateway. Terraform sólo fija la versión en la
# creación; después la gestiona CodeDeploy (ignore_changes evita que un apply
# "deshaga" un despliegue canary en curso).
resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.api.function_name
  function_version = aws_lambda_function.api.version

  lifecycle {
    ignore_changes = [function_version, routing_config]
  }
}

# --- Hook de validación previa al tráfico (CodeDeploy BeforeAllowTraffic) ---
resource "aws_cloudwatch_log_group" "hook" {
  name              = "/aws/lambda/CodeDeployHook_${local.name}-pretraffic"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_lambda_function" "pre_traffic_hook" {
  function_name                  = "CodeDeployHook_${local.name}-pretraffic"
  role                           = aws_iam_role.hook.arn
  runtime                        = "python3.12"
  handler                        = "orders.pre_traffic_hook.handler"
  timeout                        = 60
  filename                       = var.lambda_package_path
  source_code_hash               = filebase64sha256(var.lambda_package_path)
  reserved_concurrent_executions = 2
  kms_key_arn                    = aws_kms_key.main.arn

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = { POWERTOOLS_SERVICE_NAME = "pre-traffic-hook" }
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.hook.name
  }

  depends_on = [aws_iam_role_policy.hook]
}
