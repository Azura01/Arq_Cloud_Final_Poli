# Runbook: rollback de una versión

**Disparadores automáticos** (en `scripts/canary.py`, durante cada paso 10 % / 50 %):

| Criterio | Umbral | Fuente |
|---|---|---|
| Tasa de 5xx de la revisión nueva | > 1 % | `run.googleapis.com/request_count` |
| Latencia p95 | > 300 ms | `run.googleapis.com/request_latencies` |
| Latencia p99 | > 1000 ms | `run.googleapis.com/request_latencies` |
| `/health` previo al tráfico | ≠ 200 o versión distinta | URL etiquetada `canary` |

El script devuelve el 100 % del tráfico a la revisión estable y deja el pipeline en rojo.

**Rollback manual** (alerta de *burn rate* después de terminado el canary):

```bash
python scripts/canary.py --service academico-api --region us-central1 --rollback
python scripts/canary.py --service academico-api --region us-east1 --rollback
```

Equivalente con gcloud: `gcloud run services update-traffic academico-api --region <r> --to-revisions <revision-anterior>=100`.
El cambio de tráfico tarda segundos y no requiere reconstruir imágenes (la revisión anterior sigue desplegada).

**Después:** revertir el commit en `main` (el pipeline vuelve a pasar por dev y canary), registrar el incidente y el presupuesto de error consumido.
