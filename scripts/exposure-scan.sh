#!/bin/sh
# Barrido de exposición previo a cualquier publicación. Solo lectura.
#
# Uso:  FFMD_SCAN_PRIVATE_FILE=/ruta/fuera/del/repo/patrones.txt sh scripts/exposure-scan.sh [dir]
#
# Busca rutas locales de Windows o de usuario, direcciones de correo que no sean
# noreply, credenciales y binarios versionados. Los nombres privados (productos,
# clientes, usuario, correo personal...) NO se escriben en este script: se leen, una
# expresión regular extendida por línea, de FFMD_SCAN_PRIVATE_FILE, que debe estar
# FUERA del repositorio. Sin ese archivo, el barrido se declara incompleto y falla.
# Debe terminar con 0 coincidencias.
set -eu
export LC_ALL=C
DIR=${1:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
DIR=$(CDPATH= cd -- "$DIR" && pwd)
PRIV=${FFMD_SCAN_PRIVATE_FILE:-}

if [ -z "$PRIV" ] || [ ! -s "$PRIV" ]; then
  echo "ERROR: defina FFMD_SCAN_PRIVATE_FILE con los patrones privados (fuera del repositorio)" >&2
  exit 2
fi
case $(CDPATH= cd -- "$(dirname -- "$PRIV")" && pwd)/ in
  "$DIR"/*) echo "ERROR: el archivo de patrones privados no puede estar dentro del repositorio" >&2; exit 2 ;;
esac
PRIVADOS=$(sed -e 's/\r$//' -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$PRIV" | paste -sd '|' -)
[ -n "$PRIVADOS" ] || { echo "ERROR: el archivo de patrones privados no tiene patrones" >&2; exit 2; }

RUTAS='[A-Za-z]:\\|[A-Za-z]:/(Users|Documents|Desktop)|/home/[A-Za-z]|/Users/[A-Za-z]|AppData'
SECRETOS='(api|secret|access|private)[_-]?(key|token)|passw(or)?d[[:space:]]*[:=]|BEGIN (RSA |EC |OPENSSH |PGP PRIVATE |)PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}'

cd "$DIR"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git ls-files > "${TMPDIR:-/tmp}/ffmd-scan-list.$$"
else
  find . -type f ! -path './.git/*' | sed 's#^\./##' | sort > "${TMPDIR:-/tmp}/ffmd-scan-list.$$"
fi
LISTA="${TMPDIR:-/tmp}/ffmd-scan-list.$$"
INF="${TMPDIR:-/tmp}/ffmd-scan-out.$$"
trap 'rm -f "$LISTA" "$INF"' EXIT INT TERM
: > "$INF"

while IFS= read -r f; do
  [ -f "$f" ] || continue
  case $f in
    *.exe | *.dll | *.zip | *.7z | *.rar | *.tar | *.tar.* | *.bin | *.mp4 | *.mkv | *.wav | *.mp3 | *.m4a | *.mov | *.avi | *.webm)
      echo "EXPOSICIÓN [binario] $f" >> "$INF"; continue ;;
  esac
  grep -Iq . "$f" 2>/dev/null || { echo "EXPOSICIÓN [binario] $f" >> "$INF"; continue; }
  grep -InEi -- "$PRIVADOS" "$f" | sed "s#^#EXPOSICIÓN [privado] $f:#" >> "$INF" || true
  case $f in scripts/exposure-scan.sh) ;; *)
    grep -InE -- "$RUTAS" "$f" | sed "s#^#EXPOSICIÓN [ruta] $f:#" >> "$INF" || true
    grep -InEi -- "$SECRETOS" "$f" | sed "s#^#EXPOSICIÓN [secreto] $f:#" >> "$INF" || true ;;
  esac
  # Las licencias y claves de terceros contienen direcciones públicas de sus autores.
  case $f in licenses/* | keys/*) ;; *)
    grep -InoE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$f" |
      grep -vE '@users\.noreply\.github\.com|@example\.(com|org|net)' |
      sed "s#^#EXPOSICIÓN [correo] $f:#" >> "$INF" || true ;;
  esac
done < "$LISTA"

n=$(grep -c '^EXPOSICIÓN' "$INF" || true)
total=$(grep -c . "$LISTA" || true)
if [ "$n" -ne 0 ]; then
  cat "$INF" >&2
  echo "BARRIDO DE EXPOSICIÓN: $n coincidencia(s) en $total archivos. No publicar." >&2
  exit 1
fi
echo "barrido de exposición: 0 coincidencias en $total archivos"
