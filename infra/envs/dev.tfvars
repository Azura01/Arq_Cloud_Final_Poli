environment            = "dev"
enable_dr_replica      = false
reserved_concurrency   = 20
deployment_config_name = "CodeDeployDefault.LambdaAllAtOnce"
api_throttle           = { rate_limit = 50, burst_limit = 100 }
log_retention_days     = 14
