#!/bin/sh
# Descarga las fuentes fijadas en versions.lock.json y las verifica.
# Aborta ante cualquier diferencia de tamaño, SHA-256 o firma PGP.
#
# Uso:  sh scripts/fetch-and-verify.sh [directorio_destino]   (por defecto: src)
# Host: Linux o el runner de CI. Requiere curl, sha256sum, gpg, gpgv y python3.
set -eu
RAIZ=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$RAIZ/scripts/lib.sh"
ffmd_require curl sha256sum gpg gpgv python3 stat

LOCK="$RAIZ/versions.lock.json"
DEST=${1:-src}
mkdir -p "$DEST"
DEST=$(CDPATH= cd -- "$DEST" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

descargar() {  # <url> <destino>
  curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
       --retry 3 --retry-delay 5 --max-time 600 -o "$2" "$1"
}

# verificar <componente>: tarball + .asc del lock, en $DEST.
verificar() {
  comp=$1
  url=$(ffmd_lock "$LOCK" "$comp.tarball")
  sig=$(ffmd_lock "$LOCK" "$comp.firma")
  sha=$(ffmd_lock "$LOCK" "$comp.sha256")
  bytes=$(ffmd_lock "$LOCK" "$comp.bytes")
  fpr=$(ffmd_lock "$LOCK" "$comp.pgp_huella")
  clave="$RAIZ/$(ffmd_lock "$LOCK" "$comp.pgp_clave")"
  nombre=$(basename "$url")

  # Si ya están presentes (p. ej. dentro del tarball fuente) no se descargan: la
  # verificación siguiente no depende de su procedencia, sino del lock y de la clave fijada.
  if [ ! -f "$DEST/$nombre" ]; then
    ffmd_info "descargando $url"
    descargar "$url" "$DEST/$nombre.part"
    mv "$DEST/$nombre.part" "$DEST/$nombre"
  fi
  if [ ! -f "$DEST/$nombre.asc" ]; then
    descargar "$sig" "$DEST/$nombre.asc.part"
    mv "$DEST/$nombre.asc.part" "$DEST/$nombre.asc"
  fi

  real=$(stat -c %s "$DEST/$nombre")
  [ "$real" = "$bytes" ] || ffmd_die "$nombre: $real bytes, se esperaban $bytes"
  printf '%s  %s\n' "$sha" "$nombre" > "$TMP/sum"
  ( cd "$DEST" && sha256sum -c --strict "$TMP/sum" ) >/dev/null \
    || ffmd_die "$nombre: SHA-256 distinto del fijado"

  # Keyring con UNA sola clave, la del componente: gpgv no consulta el keyring del usuario.
  gpg --batch --quiet --dearmor < "$clave" > "$TMP/$comp.gpg"
  gpgv --status-fd 1 --keyring "$TMP/$comp.gpg" "$DEST/$nombre.asc" "$DEST/$nombre" \
    > "$TMP/$comp.status" 2>"$TMP/$comp.err" || {
      cat "$TMP/$comp.err" >&2
      ffmd_die "$nombre: firma PGP no válida"
    }
  # VALIDSIG <huella_firmante> ... <huella_primaria>: se exige la huella primaria fijada.
  awk -v f="$fpr" '$1 == "[GNUPG:]" && $2 == "VALIDSIG" && $NF == f { ok = 1 } END { exit !ok }' \
    "$TMP/$comp.status" || ffmd_die "$nombre: firmado por una clave distinta de $fpr"
  printf '%s  %s\n' "$sha" "$nombre" >> "$TMP/SHA256SUMS"
  ffmd_info "$nombre: tamaño, SHA-256 y firma ($fpr) correctos"
}

verificar ffmpeg
verificar zlib
sort -k2 "$TMP/SHA256SUMS" > "$DEST/SHA256SUMS"
ffmd_info "fuentes verificadas en $DEST"
cat "$DEST/SHA256SUMS"
