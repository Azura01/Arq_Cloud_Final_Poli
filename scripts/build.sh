#!/usr/bin/env bash
# Build reproducible del paquete Lambda.
# Mismo commit + mismo lockfile => mismo ZIP byte a byte (mismo SHA-256):
#  * dependencias con versión exacta, sólo wheels binarios para la plataforma de Lambda;
#  * marcas de tiempo fijadas a SOURCE_DATE_EPOCH (fecha del último commit);
#  * permisos normalizados, orden de archivos determinista, sin __pycache__.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(realpath -m "${1:-$ROOT/dist/orders-api.zip}")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || echo 315532800)}"
export PYTHONHASHSEED=0 PIP_DISABLE_PIP_VERSION_CHECK=1

python3 -m pip install --quiet --no-compile --no-deps --only-binary=:all: \
  --platform manylinux2014_x86_64 --implementation cp --python-version 3.12 \
  --require-hashes --target "$WORK/pkg" -r "$ROOT/app/requirements.lock"

cp -r "$ROOT/app/src/orders" "$WORK/pkg/"

# Normalización para determinismo
find "$WORK/pkg" -name "__pycache__" -type d -prune -exec rm -rf {} +
find "$WORK/pkg" -name "*.pyc" -delete
find "$WORK/pkg" -type d -exec chmod 755 {} +
find "$WORK/pkg" -type f -exec chmod 644 {} +
find "$WORK/pkg" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
(cd "$WORK/pkg" && find . -type f | LC_ALL=C sort | TZ=UTC zip -q -X -D "$OUT" -@)

SHA="$(sha256sum "$OUT" | cut -d' ' -f1)"
echo "$SHA  $(basename "$OUT")" > "$OUT.sha256"
echo "Paquete: $OUT"
echo "SHA-256: $SHA"
echo "SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH"
