#!/bin/sh
# Descarga los paquetes FUENTE de Debian del toolchain enlazado estáticamente, desde el
# mismo snapshot fijado, y los empaqueta como 'ffmd-toolchain-src-<release>.tar'.
#
# Obligación legal: libgcc está bajo la GCC Runtime Library Exception y la CRT de
# mingw-w64 tiene licencias permisivas, así que no se exige publicar su fuente. Se
# publica igualmente por criterio conservador (MAINTENANCE.md §1, NOTICE.md).
#
# Uso (host con Docker; necesita red, NO es la compilación):
#   sh scripts/fetch-toolchain-src.sh <out> <release>
# apt verifica cada archivo con los hashes del índice Sources, que está firmado por las
# claves del archivo de Debian incluidas en la imagen.
set -eu
RAIZ=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$RAIZ/scripts/lib.sh"
ffmd_require docker python3 sha256sum tar
mkdir -p "${1:?directorio de salida}"
OUT=$(CDPATH= cd -- "$1" && pwd)
REL=${2:?release, p. ej. 9.1-ffmd.1}
LOCK="$RAIZ/versions.lock.json"
IMG=ffmd-build:$(ffmd_lock "$LOCK" ffmpeg.version)
W="$OUT/toolchain-src"
mkdir -p "$W"
docker image inspect "$IMG" >/dev/null 2>&1 ||
  docker build --build-arg SNAPSHOT="$(ffmd_lock "$LOCK" toolchain.snapshot_debian)" -t "$IMG" -f "$RAIZ/docker/Dockerfile" "$RAIZ/docker"

# Paquetes fuente: los de los binarios instalados más los que aportan el código de GCC
# y binutils (gcc-mingw-w64 y binutils-mingw-w64 se construyen desde gcc-14-source y
# binutils-source, cuyo código está en los paquetes fuente gcc-14 y binutils).
docker run --rm --user 0 -v "$W:/out" "$IMG" sh -euc '
  sed -i "s/^Types: deb$/Types: deb deb-src/" /etc/apt/sources.list.d/snapshot.sources
  apt-get -o Acquire::Retries=5 update >/dev/null
  cd /out
  apt-get source --download-only gcc-mingw-w64 mingw-w64 binutils-mingw-w64 gcc-14 binutils
  for f in *.dsc; do sed -n "s/^Source: //p;s/^Version: //p" "$f" | paste -sd= -; done | sort > versiones.txt
  chown -R '"$(id -u):$(id -g)"' /out
'
( cd "$W" && find . -type f ! -name SHA256SUMS | sed 's#^\./##' | LC_ALL=C sort | xargs sha256sum > SHA256SUMS )
SDE=$(ffmd_lock "$LOCK" reproducibilidad.SOURCE_DATE_EPOCH)
tar --sort=name --mtime="@$SDE" --owner=0 --group=0 --numeric-owner -C "$OUT" -cf "$OUT/ffmd-toolchain-src-$REL.tar" toolchain-src
ffmd_info "paquetes fuente del toolchain:"
cat "$W/versiones.txt"
