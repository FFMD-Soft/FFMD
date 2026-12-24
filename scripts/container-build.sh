#!/bin/sh
# Construye la imagen de docker/Dockerfile y ejecuta build.sh dentro, SIN red.
# Uso (host con Docker, también en CI):
#   sh scripts/container-build.sh <src verificadas> <out> [perfil]   (por defecto: el de producción)
set -eu
RAIZ=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$RAIZ/scripts/lib.sh"
ffmd_require docker python3

SRC=$(CDPATH= cd -- "${1:?directorio de fuentes verificadas}" && pwd)
mkdir -p "${2:?directorio de salida}"
OUT=$(CDPATH= cd -- "$2" && pwd)
LOCK="$RAIZ/versions.lock.json"
PERFIL=${3:-$(ffmd_lock "$LOCK" perfiles.produccion)}
SDE=$(ffmd_lock "$LOCK" reproducibilidad.SOURCE_DATE_EPOCH)
SNAP=$(ffmd_lock "$LOCK" toolchain.snapshot_debian)
IMG=ffmd-build:$(ffmd_lock "$LOCK" ffmpeg.version)

[ -z "$(ls -A "$OUT")" ] || ffmd_die "el directorio de salida no está vacío: $OUT"
docker build --build-arg SNAPSHOT="$SNAP" -t "$IMG" -f "$RAIZ/docker/Dockerfile" "$RAIZ/docker"
docker run --rm --network=none --user "$(id -u):$(id -g)" \
  --security-opt no-new-privileges --cap-drop ALL \
  -e SOURCE_DATE_EPOCH="$SDE" \
  -v "$RAIZ:/build/repo:ro" -v "$SRC:/build/src:ro" -v "$OUT:/build/out" \
  "$IMG" sh /build/repo/scripts/build.sh "/build/repo/$PERFIL"
