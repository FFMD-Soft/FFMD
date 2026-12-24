#!/bin/sh
# Valida un perfil ANTES de configurar. No compila nada.
#
# Uso:  sh scripts/validate-profile.sh <dir_fuente_ffmpeg> <perfil.args>
#
# Motivo: configure aborta ante una opción desconocida, pero ante una lista de
# componentes solo avisa "did not match anything" cuando NINGÚN nombre coincide;
# un nombre mal escrito dentro de una lista mixta pasaría sin aviso. Aquí cada nombre
# se contrasta con 'configure --list-<tipo>s', que termina antes de detectar la toolchain.
set -eu
RAIZ=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$RAIZ/scripts/lib.sh"

SRC=${1:?directorio de la fuente de FFmpeg}
PERFIL=${2:?perfil .args}
[ -x "$SRC/configure" ] || [ -f "$SRC/configure" ] || ffmd_die "no hay configure en $SRC"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

ffmd_expand_profile "$PERFIL" > "$TMP/opts"
[ -s "$TMP/opts" ] || ffmd_die "el perfil está vacío"

errores=0
fallo() { echo "PERFIL: $*" >&2; errores=$((errores + 1)); }

# 1. Opciones prohibidas (licencia y superficie).
while IFS= read -r o; do
  case $o in
    --enable-gpl* | --enable-version3* | --enable-nonfree*) fallo "prohibida: $o" ;;
    --enable-lib*) fallo "biblioteca externa prohibida: $o" ;;
    --enable-network | --enable-avdevice | --enable-indevs | --enable-outdevs | --enable-hwaccels | --enable-autodetect)
      fallo "superficie prohibida: $o" ;;
    --enable-cuda* | --enable-cuvid | --enable-nvdec | --enable-nvenc | --enable-ffnvcodec | --enable-amf | \
    --enable-d3d11va | --enable-d3d12va | --enable-dxva2 | --enable-opencl | --enable-vulkan* | --enable-vaapi | \
    --enable-vdpau | --enable-mediafoundation | --enable-schannel | --enable-gnutls | --enable-openssl | \
    --enable-sdl* | --enable-avisynth | --enable-vapoursynth | --enable-ffplay)
      fallo "dependencia externa o de hardware prohibida: $o" ;;
  esac
done < "$TMP/opts"

# 2. Opciones obligatorias del perfil de producción y desarrollo.
for req in --disable-autodetect --disable-network --disable-hwaccels --disable-encoders --disable-muxers \
           --disable-protocols --enable-encoder=pcm_s16le --enable-muxer=wav --enable-protocol=file \
           --disable-decoder=jpegls --disable-bsf=dovi_rpu --disable-swscale --enable-zlib; do
  grep -qxF -- "$req" "$TMP/opts" || fallo "falta la opción obligatoria: $req"
done

# 3. Cada nombre de componente debe existir en esta versión de FFmpeg.
listar() {  # <tipo>  -> $TMP/list.<tipo>
  [ -f "$TMP/list.$1" ] && return 0
  ( cd "$SRC" && sh ./configure "--list-$1s" ) 2>/dev/null | tr -s ' \t' '\n' | sed '/^$/d' | sort -u > "$TMP/list.$1"
  [ -s "$TMP/list.$1" ] || ffmd_die "configure --list-$1s no devolvió nada"
}
grep -E '^--(enable|disable)-(decoder|encoder|demuxer|muxer|parser|bsf|protocol|filter|indev|outdev|hwaccel)=' "$TMP/opts" \
  > "$TMP/comp" || true
while IFS= read -r o; do
  tipo=$(printf '%s' "$o" | sed -E 's/^--(enable|disable)-([a-z]+)=.*/\2/')
  lista=${o#*=}
  listar "$tipo"
  for n in $(printf '%s' "$lista" | tr ',' ' '); do
    grep -qxF -- "$n" "$TMP/list.$tipo" || fallo "$tipo inexistente en esta fuente: $n (en $o)"
  done
done < "$TMP/comp"

# 4. Filtros que configure exige para compilar ffmpeg (ffmpeg_select): si el perfil
#    desactiva los filtros, todos deben volver a activarse o ffmpeg no se compila.
if grep -qxF -- --disable-filters "$TMP/opts"; then
  sel=$(sed -n '/^ffmpeg_select="/,/"/p' "$SRC/configure" | tr -d '"\\' | sed 's/^ffmpeg_select=//' |
        tr -s ' \t' '\n' | sed -n 's/_filter$//p')
  [ -n "$sel" ] || ffmd_die "no se pudo leer ffmpeg_select de configure"
  activos=$(grep -E '^--enable-filter=' "$TMP/opts" | sed 's/^--enable-filter=//' | tr ',' '\n')
  for f in $sel; do
    printf '%s\n' "$activos" | grep -qxF -- "$f" || fallo "ffmpeg_select exige el filtro '$f' y el perfil no lo activa"
  done
fi

# 5. Sin libswscale, ningún filtro activado puede depender de ella (configure lo
#    desactivaría con un aviso y la barrera de licencia fallaría después de configurar).
if grep -qxF -- --disable-swscale "$TMP/opts"; then
  for f in $(grep -E '^--enable-filter=' "$TMP/opts" | sed 's/^--enable-filter=//' | tr ',' ' '); do
    if grep -E "^${f}_filter_(deps|select)=\"[^\"]*\bswscale\b" "$SRC/configure" >/dev/null; then
      fallo "el filtro '$f' depende de libswscale, desactivada por el perfil"
    fi
  done
fi

[ "$errores" -eq 0 ] || ffmd_die "perfil inválido: $errores error(es)"
ffmd_info "perfil válido: $(basename "$PERFIL") ($(wc -l < "$TMP/opts") opciones)"
