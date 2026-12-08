# Plataforma de eventos financieros en GCP — Entrega final

Proyecto integrador de **Construcción de Software con Tecnología Cloud**
(Maestría en Arquitectura de Software, Politécnico Grancolombiano).

Consolida las entregas anteriores sobre el proyecto `transglobal-gcp-pr`:

| Entrega | Aporte |
|---|---|
| 1 | Arquitectura base en GCP: Load Balancer + Cloud Armor, Cloud Run de consulta, Cloud SQL, BigQuery, ambientes separados. |
| 2 | Flujo serverless orientado a eventos: API Gateway → Cloud Run → Pub/Sub → función idempotente → Firestore, con DLQ. |
| **Final** | Todo como código (Terraform), CI/CD con build reproducible, **canary 10/50/100 con rollback automático**, multirregión, SLO como código y DevSecOps. |

```
Cliente ──HTTPS──► LB global + Cloud Armor ──► API Gateway (us-central1 | us-east1)
                                                   │ OIDC
                                                   ▼
                                     Cloud Run academico-api (min 1, max 10)
                                                   │ publica
                                                   ▼
                     Pub/Sub academico-eventos-financieros ──► BigQuery (Entrega 1)
                                                   │ push OIDC, reintento 10–60 s
                                                   ▼
                    Cloud Run academico-funcion (INTERNAL_ONLY) ── tras 5 intentos ──► DLQ
                                                   │ create() por event_id + HMAC
                                                   ▼
                          Firestore academico-eventos-mr (nam5, PITR, backups)
```

![Arquitectura final](docs/diagramas/arquitectura-final.png)

## Estructura

| Ruta | Contenido |
|---|---|
| `api/`, `funcion/` | Código (Python 3.12), Dockerfile reproducible y `requirements.lock` con hashes. |
| `gateway/openapi.yaml` | Contrato del API Gateway (API key, cuota 600/min, backend OIDC). |
| `infra/` | Terraform del servicio: Cloud Run multirregión, Pub/Sub + DLQ, Firestore, IAM, LB + Cloud Armor, SLO y alertas. |
| `infra/bootstrap/` | Estado remoto (GCS) y Workload Identity Federation para GitHub Actions. |
| `infra/tests/` | `terraform test` con proveedores simulados (5 escenarios de arquitectura). |
| `policies/` | Políticas como código (OPA/Rego) y sus pruebas. |
| `scripts/` | `canary.py`, `build_reproducible.sh`, `validar_iam.py`, `prueba_e2e.sh`, `prueba_local.py`. |
| `load/k6-slo.js` | Prueba de carga con umbrales = SLO (p95 < 300 ms, p99 < 1 s). |
| `.github/workflows/` | Pipeline `ci-cd.yml` y despliegue reutilizable `deploy.yml`. |
| `docs/runbooks/` | Procedimientos operativos: rollback, failover regional, migración de Firestore. |

## Pipeline

```
calidad ─┐
         ├─► build reproducible (api, funcion) ─► IaC ─► deploy DEV ─► [aprobación] ─► deploy PROD
seguridad┘                                              (canary 100)                 (canary 10/50/100)
```

* **Calidad:** ruff, bandit, pytest (cobertura ≥ 85 %), prueba local del flujo completo.
* **Seguridad:** pip-audit, gitleaks, Trivy (dependencias, secretos, Dockerfile, Terraform).
* **Build:** dos builds desde cero con digest idéntico; la imagen publicada debe tener el mismo digest.
* **IaC:** `fmt`, `validate`, `terraform test`, tflint, Checkov, `conftest verify`; en el despliegue, Conftest sobre el plan real.
* **Despliegue:** autenticación sin llaves (WIF), `terraform apply`, canary con rollback por métricas, E2E, k6 (dev) y verificación de mínimo privilegio.

![Canary](docs/diagramas/canary.png)

## Ejecución local

```bash
python -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
python -m pytest                 # pruebas + cobertura
python scripts/prueba_local.py   # flujo completo con emuladores en memoria
terraform -chdir=infra init -backend=false && terraform -chdir=infra test
conftest verify -p policies
```

## Configuración del repositorio

1. `terraform -chdir=infra/bootstrap apply -var project_id=<proyecto>` (una vez, con credenciales de administrador).
2. Variables de GitHub: `GCP_PROJECT_ID`, `GCP_WIF_PROVIDER`, `GCP_PLAN_SA`, `GCP_DEPLOY_SA`, `GCP_TFSTATE_BUCKET`, `ALERT_EMAIL`, `BQ_DATASET_ENTREGA1`.
3. Secreto `GATEWAY_API_KEY` en los ambientes `dev` y `prod`; `prod` con revisores obligatorios.

Sin esas variables, el pipeline ejecuta todas las validaciones y omite los jobs que tocan GCP.
