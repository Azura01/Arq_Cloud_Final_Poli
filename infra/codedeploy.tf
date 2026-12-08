# Estrategia de release: CANARY con CodeDeploy sobre el alias 'live'.
#  1. BeforeAllowTraffic: hook invoca la nueva versión (health profundo).
#  2. 10 % del tráfico a la versión nueva durante 5 min (prod).
#  3. Si cualquier alarma entra en ALARM -> rollback automático al 100 % anterior.
#  4. Si no, 100 % del tráfico a la versión nueva.
resource "aws_codedeploy_app" "api" {
  name             = "${local.name}-api"
  compute_platform = "Lambda"
}

resource "aws_codedeploy_deployment_group" "api" {
  app_name               = aws_codedeploy_app.api.name
  deployment_group_name  = "${local.name}-api"
  service_role_arn       = aws_iam_role.codedeploy.arn
  deployment_config_name = var.deployment_config_name

  deployment_style {
    deployment_type   = "BLUE_GREEN"
    deployment_option = "WITH_TRAFFIC_CONTROL"
  }

  auto_rollback_configuration {
    enabled = true
    events  = ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"]
  }

  alarm_configuration {
    enabled = true
    alarms = [
      aws_cloudwatch_metric_alarm.lambda_error_rate.alarm_name,
      aws_cloudwatch_metric_alarm.lambda_p99_duration.alarm_name,
      aws_cloudwatch_metric_alarm.lambda_throttles.alarm_name,
      aws_cloudwatch_metric_alarm.api_5xx_rate.alarm_name,
    ]
  }
}
