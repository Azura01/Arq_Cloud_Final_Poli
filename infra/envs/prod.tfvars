environment             = "prod"
enable_secondary_region = true
enable_global_lb        = true
active_region           = "us-central1"
# min 1: elimina el cold start de 2,3 s medido en la Entrega 2 (≈ USD 7/mes por región).
api_scaling        = { min = 1, max = 10, concurrency = 20 }
funcion_scaling    = { min = 0, max = 10, concurrency = 10 }
monthly_budget_usd = 150
