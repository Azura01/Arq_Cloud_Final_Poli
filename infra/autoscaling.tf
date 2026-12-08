# Autoescalado de concurrencia aprovisionada sobre el alias 'live' (sólo prod):
# elimina cold starts en la línea base y escala por target tracking al 70 % de uso.
# Por encima, Lambda escala bajo demanda hasta reserved_concurrent_executions.
resource "aws_appautoscaling_target" "lambda_pc" {
  count              = var.provisioned_concurrency.max > 0 ? 1 : 0
  service_namespace  = "lambda"
  scalable_dimension = "lambda:function:ProvisionedConcurrency"
  resource_id        = "function:${aws_lambda_function.api.function_name}:${aws_lambda_alias.live.name}"
  min_capacity       = var.provisioned_concurrency.min
  max_capacity       = var.provisioned_concurrency.max
}

resource "aws_appautoscaling_policy" "lambda_pc_utilization" {
  count              = var.provisioned_concurrency.max > 0 ? 1 : 0
  name               = "${local.name}-pc-utilization"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.lambda_pc[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.lambda_pc[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.lambda_pc[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = 0.7
    scale_in_cooldown  = 300
    scale_out_cooldown = 60

    predefined_metric_specification {
      predefined_metric_type = "LambdaProvisionedConcurrencyUtilization"
    }
  }
}

# Escalado programado: precalienta antes del pico de negocio (08:00 COT).
resource "aws_appautoscaling_scheduled_action" "business_hours" {
  count              = var.provisioned_concurrency.max > 0 ? 1 : 0
  name               = "${local.name}-business-hours"
  service_namespace  = aws_appautoscaling_target.lambda_pc[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.lambda_pc[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.lambda_pc[0].resource_id
  schedule           = "cron(0 13 ? * MON-FRI *)"

  scalable_target_action {
    min_capacity = var.provisioned_concurrency.min * 2
    max_capacity = var.provisioned_concurrency.max
  }
}
