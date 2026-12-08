# Runbook: falla de una región

**Arquitectura:** API y función desplegadas en `us-central1` y `us-east1`; el LB global
envía cada solicitud al backend sano más cercano (NEG serverless por región).
Firestore en `nam5` replica sincrónicamente entre regiones; Pub/Sub es global.
La suscripción push entrega a la función de la región activa (`active_region`); la
función de la otra región queda desplegada y caliente para el failover del procesamiento.

| Escenario | Respuesta automática | RTO | RPO |
|---|---|---|---|
| Caída de una zona | Cloud Run es regional y redistribuye entre zonas | ≈ 0 | 0 |
| Caída de `us-central1`: recepción (Gateway / API) | El LB deja de enviar tráfico a la NEG con errores; `us-east1` escala (max 10) | < 1 min | 0 |
| Caída de `us-central1`: procesamiento (función) | Los mensajes esperan en Pub/Sub (retención 24 h). Manual: `active_region = "us-east1"` en `envs/prod.tfvars` y pipeline | < 15 min | 0 |
| Caída de Firestore regional | No aplica: nam5 es multirregión (SLA 99,999 %) | 0 | 0 |
| Corrupción lógica de datos | Manual: PITR (7 días) o backup diario/semanal | < 1 h | ≤ 1 min (PITR) |

**Verificación manual:**

1. Uptime checks por región en Cloud Monitoring; alerta `Uptime` debe identificar la región.
2. `gcloud run services describe academico-api --region us-east1` → revisiones listas e instancias en aumento.
3. `oldest_unacked_message_age` del push < 60 s (los mensajes no se pierden: Pub/Sub reintenta y, tras 5 intentos, envía a la DLQ).

**Recuperación:** cuando la región vuelve, el LB la reincorpora; reprocesar la DLQ con
`gcloud pubsub subscriptions pull academico-eventos-dlq-sub --auto-ack` y republicar (idempotente por `event_id`).

**Simulacro (game day):** en dev, `terraform apply -var enable_secondary_region=true` y luego
`gcloud run services update academico-api --region us-central1 --max-instances 0` simula la caída; medir errores y tiempo de recuperación.
