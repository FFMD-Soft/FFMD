# shellcheck shell=sh
# Funciones comunes de FFMD. Se cargan con: . "$(dirname "$0")/lib.sh"
# POSIX sh; sin dependencias fuera de coreutils, sed y grep.

# Orden y comparaciones de texto independientes de la configuración regional.
export LC_ALL=C

ffmd_die() {
  echo "ERROR: $*" >&2
  exit 1
}

ffmd_info() {
  echo "ffmd: $*" >&2
}

# ffmd_expand_profile <perfil.args> [profundidad]
# Escribe una opción por línea: quita comentarios, líneas vacías y espacios en los
# extremos, y expande las líneas '@otro.args' (relativas al directorio del perfil).
# El cuerpo va entre paréntesis (subshell) para que la recursión no comparta variables.
ffmd_expand_profile() (
  f=$1
  depth=${2:-0}
  [ "$depth" -lt 4 ] || ffmd_die "inclusión de perfiles demasiado profunda: $f"
  [ -f "$f" ] || ffmd_die "perfil no encontrado: $f"
  dir=$(dirname "$f")
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | sed -e 's/\r$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    case $line in
      '' | '#'*) continue ;;
      '@'*) ffmd_expand_profile "$dir/${line#@}" $((depth + 1)) ;;
      *) printf '%s\n' "$line" ;;
    esac
  done < "$f"
)

# ffmd_lock <ruta.json> <clave.con.puntos>
# Lee un valor escalar de versions.lock.json. Requiere python3 (solo en el host/runner;
# el contenedor de compilación recibe los valores por variables de entorno).
ffmd_lock() {
  python3 -I -c '
import json, sys
v = json.load(open(sys.argv[1], encoding="utf-8"))
for k in sys.argv[2].split("."):
    v = v[k]
if isinstance(v, (dict, list)):
    sys.exit("la clave no es escalar: " + sys.argv[2])
print(v)
' "$1" "$2" || ffmd_die "no se pudo leer $2 de $1"
}

# ffmd_require <orden>...: aborta si falta alguna herramienta.
ffmd_require() {
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || ffmd_die "falta la herramienta: $c"
  done
}
