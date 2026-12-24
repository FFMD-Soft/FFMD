#!/bin/sh
# Compara dos compilaciones independientes. Falla si los binarios difieren.
#
# Uso:  sh scripts/verify-repro.sh <out-a> <out-b>
# Compara ffmpeg.exe y ffprobe.exe (SHA256SUMS) y, como diagnóstico, los argumentos
# de configure y las versiones de la toolchain. Los ZIP no se comparan: su compresión
# depende del zlib de cada host, y su contenido ya queda cubierto por los binarios.
set -eu
A=${1:?directorio out-a}
B=${2:?directorio out-b}
for d in "$A" "$B"; do
  [ -s "$d/SHA256SUMS" ] || { echo "ERROR: falta $d/SHA256SUMS" >&2; exit 1; }
done
for f in configure-args.txt toolchain-versions.txt; do
  if ! cmp -s "$A/build-meta/$f" "$B/build-meta/$f"; then
    echo "AVISO: $f difiere entre las compilaciones:" >&2
    diff -u "$A/build-meta/$f" "$B/build-meta/$f" >&2 || true
  fi
done
if diff -u "$A/SHA256SUMS" "$B/SHA256SUMS"; then
  echo "REPRODUCIBLE: binarios idénticos"
  cat "$A/SHA256SUMS"
else
  echo "NO REPRODUCIBLE: revisar marcas de tiempo PE, rutas incrustadas y versiones de la toolchain" >&2
  exit 1
fi
