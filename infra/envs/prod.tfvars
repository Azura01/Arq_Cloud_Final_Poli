environment             = "prod"
enable_dr_replica       = true
reserved_concurrency    = 200
provisioned_concurrency = { min = 2, max = 20 }
deployment_config_name  = "CodeDeployDefault.LambdaCanary10Percent5Minutes"
api_throttle            = { rate_limit = 500, burst_limit = 1000 }
log_retention_days      = 90
