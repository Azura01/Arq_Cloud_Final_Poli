#!/usr/bin/env bash
# Build reproducible de una imagen: construye DOS veces desde cero y compara
# el digest. Mismo commit => misma imagen byte a byte (mismo sha256).
#  * base fijada por digest y dependencias con --require-hashes (Dockerfile);
#  * SOURCE_DATE_EPOCH = fecha del commit y rewrite-timestamp=true (BuildKit);
#  * sin atestaciones de procedencia/SBOM embebidas (contienen fechas).
# Uso: scripts/build_reproducible.sh <api|funcion> [imagen-destino-para-push]
set -euo pipefail
COMP="$1"; DESTINO="${2:-}"
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$RAIZ" log -1 --format=%ct)}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

build() { # salida, metadata
  docker buildx build "$RAIZ/$COMP" --no-cache --provenance=false --sbom=false \
    --platform linux/amd64 --build-arg SOURCE_DATE_EPOCH \
    --output "$1,rewrite-timestamp=true" --metadata-file "$2" --progress=plain >&2
  python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['containerimage.digest'])" "$2"
}

D1=$(build "type=oci,dest=$TMP/1.tar" "$TMP/m1.json")
D2=$(build "type=oci,dest=$TMP/2.tar" "$TMP/m2.json")
echo "build 1: $D1"; echo "build 2: $D2"
[[ "$D1" == "$D2" ]] || { echo "::error::Imagen $COMP NO reproducible"; exit 1; }
echo "Imagen $COMP reproducible: $D1"
echo "digest_$COMP=$D1" >> "${GITHUB_OUTPUT:-/dev/null}"
cp "$TMP/1.tar" "$RAIZ/$COMP.oci.tar"   # para el escaneo de Trivy

if [[ -n "$DESTINO" ]]; then
  D3=$(build "type=image,name=$DESTINO,push=true" "$TMP/m3.json")
  [[ "$D3" == "$D1" ]] || { echo "::error::El digest publicado ($D3) difiere del verificado ($D1)"; exit 1; }
  echo "Publicado $DESTINO@$D3"
fi
