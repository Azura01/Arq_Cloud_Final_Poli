# Runbook: migración de Firestore regional (Entrega 2) a nam5

La base `academico-eventos` de la Entrega 2 era regional (`us-central1`). La ubicación de
una base Firestore no se puede cambiar, por lo que se crea `academico-eventos-mr` en `nam5`
(Terraform) y se migran los datos.

1. `terraform apply` crea la base nueva con PITR, protección de borrado y backups.
2. Exportar la base anterior:
   `gcloud firestore export gs://<proyecto>-migracion/eventos --database=academico-eventos`
3. Importar en la nueva:
   `gcloud firestore import gs://<proyecto>-migracion/eventos --database=academico-eventos-mr`
4. Desplegar la función con `FIRESTORE_DATABASE=academico-eventos-mr` (canary).
5. Ventana de doble escritura no requerida: la idempotencia por `event_id` hace seguro
   reprocesar los mensajes retenidos en Pub/Sub (retención 24 h) con `seek`:
   `gcloud pubsub subscriptions seek academico-funcion-push --time=<inicio-migración>`
6. Validar conteos (`CREATED` vs documentos) y retirar la base anterior tras 14 días.
