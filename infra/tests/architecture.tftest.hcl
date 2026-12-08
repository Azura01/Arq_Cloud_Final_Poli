# Pruebas de arquitectura (terraform test) con proveedor simulado: verifican
# las garantías de resiliencia, release y observabilidad SIN credenciales AWS.
# Ejecutar: terraform test   (desde infra/)

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

mock_provider "aws" {
  alias = "dr"
}

variables {
  lambda_package_path = "../dist/orders-api.zip"
}

run "prod_resiliencia_y_release" {
  command = plan
  variables {
    environment             = "prod"
    enable_dr_replica       = true
    reserved_concurrency    = 200
    provisioned_concurrency = { min = 2, max = 20 }
    deployment_config_name  = "CodeDeployDefault.LambdaCanary10Percent5Minutes"
  }

  # --- Datos: multi-región, PITR, cifrado, protección ---
  assert {
    condition     = length(aws_dynamodb_table.orders.replica) == 1
    error_message = "Prod debe replicar la tabla en la región DR"
  }
  assert {
    condition     = aws_dynamodb_table.orders.point_in_time_recovery[0].enabled
    error_message = "PITR obligatorio"
  }
  assert {
    condition     = aws_dynamodb_table.orders.deletion_protection_enabled
    error_message = "Deletion protection obligatoria en prod"
  }
  assert {
    condition     = aws_dynamodb_table.orders.billing_mode == "PAY_PER_REQUEST"
    error_message = "La tabla debe autoescalar (on-demand)"
  }

  # --- Release canary con rollback automático por alarmas ---
  assert {
    condition     = aws_codedeploy_deployment_group.api.deployment_config_name == "CodeDeployDefault.LambdaCanary10Percent5Minutes"
    error_message = "Prod debe usar canary 10 % / 5 min"
  }
  assert {
    condition     = aws_codedeploy_deployment_group.api.auto_rollback_configuration[0].enabled
    error_message = "Rollback automático obligatorio"
  }
  assert {
    condition     = length(aws_codedeploy_deployment_group.api.alarm_configuration[0].alarms) == 4
    error_message = "El canary debe vigilar 4 alarmas"
  }

  # --- Escalabilidad ---
  assert {
    condition     = aws_appautoscaling_target.lambda_pc[0].min_capacity == 2 && aws_appautoscaling_target.lambda_pc[0].max_capacity == 20
    error_message = "Autoescalado de concurrencia aprovisionada 2..20"
  }
  assert {
    condition     = aws_lambda_function.api.reserved_concurrent_executions == 200
    error_message = "Concurrencia reservada de prod = 200"
  }

  # --- Observabilidad ---
  assert {
    condition     = aws_lambda_function.api.tracing_config[0].mode == "Active" && aws_api_gateway_stage.v1.xray_tracing_enabled
    error_message = "Trazas X-Ray extremo a extremo"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.api_latency["p99"].extended_statistic == "p99" && aws_cloudwatch_metric_alarm.api_latency["p99"].threshold == 800
    error_message = "Alarma de SLO p99 = 800 ms"
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.burn_rate) == 4
    error_message = "Burn-rate multiventana: 4 ventanas"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.burn_rate["fast_long"].threshold == 14.4
    error_message = "Fast burn = 14.4x"
  }
}

run "dev_economico" {
  command = plan
  variables {
    environment            = "dev"
    deployment_config_name = "CodeDeployDefault.LambdaAllAtOnce"
  }

  assert {
    condition     = length(aws_dynamodb_table.orders.replica) == 0
    error_message = "Dev no replica (costo)"
  }
  assert {
    condition     = length(aws_appautoscaling_target.lambda_pc) == 0
    error_message = "Dev sin concurrencia aprovisionada"
  }
  assert {
    condition     = !aws_dynamodb_table.orders.deletion_protection_enabled
    error_message = "Dev permite destruir la tabla"
  }
}

run "entorno_invalido_rechazado" {
  command = plan
  variables {
    environment = "qa"
  }
  expect_failures = [var.environment]
}
