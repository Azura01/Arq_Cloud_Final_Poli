# Orders API: automatización, despliegue continuo, escalabilidad y resiliencia en AWS

Proyecto integrador de Arquitectura Cloud. Es una API serverless de pedidos con:

| Capacidad | Implementación |
|---|---|
| **Pipeline-as-code** | GitHub Actions ([ci-cd.yml](.github/workflows/ci-cd.yml) + workflow reutilizable [deploy.yml](.github/workflows/deploy.yml)) |
| **Build reproducible** | [scripts/build.sh](scripts/build.sh): lockfile con hashes, `SOURCE_DATE_EPOCH`, ZIP determinista; el pipeline construye dos veces y compara el SHA-256 |
| **Validaciones automáticas** | ruff, bandit, pytest (cobertura ≥ 85 %), pip-audit, gitleaks, Trivy, `terraform fmt/validate/test`, tflint, Checkov, OPA/Conftest, IAM Access Analyzer, smoke test, k6 |
| **Estrategia de release** | **Canary** con AWS CodeDeploy: 10 % durante 5 min, hook de pre-tráfico y rollback automático por 4 alarmas |
| **Escalabilidad / HA** | Lambda (concurrencia reservada + aprovisionada autoescalada), DynamoDB on-demand Multi-AZ + Global Table multi-región + PITR, WAF y throttling |
| **Observabilidad** | SLO 99,9 %, latencia p95 < 300 ms y p99 < 800 ms, alarmas de burn rate multiventana, X-Ray extremo a extremo, logs JSON con correlation id, dashboard |
| **DevSecOps** | OIDC (sin llaves), permissions boundary, mínimo privilegio validado, KMS CMK, Secrets Manager, políticas como código |

## Arquitectura

```mermaid
flowchart LR
  U[Clientes] -->|HTTPS| WAF[AWS WAF]
  WAF --> APIGW[API Gateway REST + X-Ray]
  APIGW -->|alias live| L[Lambda orders-api]
  L --> DDB[(DynamoDB Global Table)]
  L --> SM[Secrets Manager]
  CD[CodeDeploy canary] -.-> L
  CW[CloudWatch alarmas SLO] -.rollback.-> CD
  DDB <-->|réplica| DDB2[(us-west-2)]
```

Los diagramas completos están en [docs/diagrams/](docs/diagrams/).

## Estructura

```
app/                 Código Lambda (Python 3.12) y pruebas
  src/orders/        handler.py, models.py, repository.py, pre_traffic_hook.py
  requirements.lock  Dependencias transitivas con hash SHA-256
infra/               Terraform del servicio (un estado por entorno)
  envs/              dev/prod .tfvars y backend
  tests/             terraform test (mock provider)
  bootstrap/         Estado remoto, OIDC de GitHub, roles y permissions boundary
policies/            OPA/Rego (Conftest) con pruebas unitarias
scripts/             build reproducible, despliegue canary, smoke test, validación IAM
load/                Prueba de carga k6 con umbrales de SLO
.github/workflows/   Pipeline CI/CD
```

## Ejecución local (sin cuenta AWS)

```bash
make install   # dependencias Python + checkov
make ci        # lint, SAST, tests, SCA, build reproducible, terraform fmt/validate/test, checkov, OPA
```

Requiere Python 3.12+, Terraform ≥ 1.6, conftest y zip.

## Despliegue en AWS

1. **Bootstrap** (una sola vez, con credenciales de administrador):
   ```bash
   cd infra/bootstrap && terraform init && terraform apply
   ```
2. En GitHub, en *Settings → Secrets and variables → Actions → Variables*, cree:
   `AWS_ACCOUNT_ID`, `AWS_PLAN_ROLE_ARN`, `AWS_DEPLOY_ROLE_ARN` (outputs del bootstrap) y, si quiere recibir alertas, `ALARM_EMAIL`.
3. En *Settings → Environments*, cree `dev` y `prod`. En `prod`, active **Required reviewers**.
4. Haga push a `main`. El pipeline despliega en dev (con smoke test y prueba de carga) y, tras la aprobación, en prod con canary.
5. Cargue el secreto del proveedor de pagos, que no se versiona:
   ```bash
   aws secretsmanager put-secret-value --secret-id orders-prod/payment-provider/api-key --secret-string '<valor>'
   ```

Mientras esas variables no existan, el pipeline ejecuta todas las etapas que no necesitan AWS y omite las de despliegue.

## Probar el rollback automático

Introduzca un error deliberado (por ejemplo, `raise RuntimeError` en `create_order`), haga push y genere tráfico. La alarma `lambda-error-rate` pasa a ALARM, CodeDeploy detiene el canary y devuelve el 100 % del tráfico a la versión anterior.
