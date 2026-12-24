#!/bin/sh
# Reconstruye los binarios EXCLUSIVAMENTE a partir del tarball de código fuente
# correspondiente y compara sus hashes con los publicados. Demuestra que el paquete
# fuente basta para reproducir la release (LGPL-2.1 §6).
#
# Uso:  sh scripts/rebuild-from-source.sh <ffmd-...-src.tar.xz> <SHA256SUMS de referencia>
# Requiere Docker en el host. Compila con --network=none.
set -eu
TARBALL=$(CDPATH= cd -- "$(dirname -- "${1:?tarball fuente}")" && pwd)/$(basename -- "$1")
REF=$(CDPATH= cd -- "$(dirname -- "${2:?SHA256SUMS}")" && pwd)/$(basename -- "$2")
command -v docker >/dev/null 2>&1 || { echo "ERROR: falta docker" >&2; exit 1; }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT INT TERM
tar -xJf "$TARBALL" -C "$W"
set -- "$W"/ffmd-ffmpeg-*-src
[ "$#" -eq 1 ] && [ -d "$1" ] || { echo "ERROR: estructura inesperada del tarball" >&2; exit 1; }
S=$1
R="$S/ffmd-ffmpeg-build"
mkdir -p "$W/src" "$W/out"
cp -p "$S"/upstream/* "$W/src/"

# Verificación de las fuentes incluidas, con el lock y las claves del propio paquete.
( cd "$R" && sh scripts/fetch-and-verify.sh "$W/src" ) >/dev/null

SDE=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["reproducibilidad"]["SOURCE_DATE_EPOCH"])' "$R/versions.lock.json")
PERFIL=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["perfiles"]["produccion"])' "$R/versions.lock.json")
docker build --pull=false -t ffmd-build-rebuild -f "$R/docker/Dockerfile" "$R/docker" >/dev/null
docker run --rm --network=none --user "$(id -u):$(id -g)" -e SOURCE_DATE_EPOCH="$SDE" \
  -v "$R:/build/repo:ro" -v "$W/src:/build/src:ro" -v "$W/out:/build/out" \
  ffmd-build-rebuild sh /build/repo/scripts/build.sh "/build/repo/$PERFIL"

grep -E ' (ffmpeg|ffprobe)\.exe$' "$REF" | sort -k2 > "$W/ref.sums"
sort -k2 "$W/out/SHA256SUMS" > "$W/new.sums"
if diff -u "$W/ref.sums" "$W/new.sums"; then
  echo "RECONSTRUCCIÓN DESDE LA FUENTE: binarios idénticos a los publicados"
else
  echo "ERROR: la reconstrucción desde el tarball fuente no coincide" >&2
  exit 1
fi
