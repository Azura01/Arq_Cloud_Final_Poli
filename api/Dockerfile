# Imagen reproducible: base fijada por digest, dependencias con hash,
# sin bytecode ni caché. El pipeline construye dos veces y compara el digest.
FROM python:3.13-slim@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app
COPY requirements.lock .
RUN pip install --no-compile --require-hashes --only-binary=:all: -r requirements.lock

COPY main.py .

# Usuario sin privilegios (no root). UID numérico sin useradd: useradd escribe
# la fecha del día en /etc/shadow y rompería la reproducibilidad entre días.
USER 10001

# Misma configuración que el Procfile de la Entrega 2: 1 worker, 20 hilos
# (= concurrencia 20 de Cloud Run).
CMD ["sh", "-c", "exec gunicorn --bind :${PORT:-8080} --workers 1 --threads 20 --timeout 0 main:app"]
