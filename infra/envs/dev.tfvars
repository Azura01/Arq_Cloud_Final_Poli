environment             = "dev"
enable_secondary_region = false
enable_global_lb        = false
api_scaling             = { min = 0, max = 2, concurrency = 20 }
funcion_scaling         = { min = 0, max = 3, concurrency = 10 }
