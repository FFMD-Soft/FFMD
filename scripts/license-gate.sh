#!/bin/sh
# Barrera de licencia y superficie. Falla ante cualquier desviación.
#
# Uso:  sh scripts/license-gate.sh <dir_meta>          (tras configure, antes de make)
#       sh scripts/license-gate.sh --post <dir_meta>   (tras make: código excluido ausente)
#
# <dir_meta> contiene configure.out, config.h y config_components.h (y, con --post,
# libavcodec.members y libavfilter.members), tal como los deja build.sh. También se
# ejecuta en CI sobre el artefacto descargado, de forma independiente del contenedor.
#
# Las listas esperadas están fijadas AQUÍ a propósito (defensa en profundidad): un
# cambio del perfil que amplíe la superficie debe venir acompañado de un cambio de
# esta barrera, revisable por separado.
set -eu
export LC_ALL=C
POST=0
if [ "${1:-}" = "--post" ]; then POST=1; shift; fi
META=${1:?directorio de metadatos}

err=0
mal() { echo "BARRERA: $*" >&2; err=$((err + 1)); }
cfg() {  # <archivo> <MACRO> -> valor
  sed -n "s/^#define $2 \([0-9]*\)$/\1/p" "$META/$1"
}
exige() {  # <archivo> <MACRO> <valor>
  v=$(cfg "$1" "$2")
  [ "$v" = "$3" ] || mal "$2 = '${v:-ausente}' (se exige $3)"
}
habilitados() {  # <SUFIJO> -> nombres en minúsculas con CONFIG_<X>_<SUFIJO> 1
  sed -n "s/^#define CONFIG_\([A-Z0-9_]*\)_$1 1$/\1/p" "$META/config_components.h" | tr 'A-Z' 'a-z' | sort
}
igual() {  # <descripción> <esperado (uno por línea)> <real>
  if [ "$2" != "$3" ]; then
    mal "$1: esperado [$(printf '%s' "$2" | tr '\n' ' ')] real [$(printf '%s' "$3" | tr '\n' ' ')]"
  fi
}
bloque() {  # <título exacto de configure.out> -> nombres del bloque hasta la línea vacía
  awk -v t="$1" '$0 == t { on = 1; next } on && /^$/ { exit } on { for (i = 1; i <= NF; i++) print $i }' \
    "$META/configure.out" | sort
}

FILTROS='aformat
alphamerge
anull
apad
aresample
atrim
crop
format
hflip
null
rotate
transpose
trim
vflip'
OBJ_FILTROS='af_aformat
af_anull
af_apad
af_aresample
vf_alphamerge
vf_crop
vf_format
vf_hflip
vf_null
vf_rotate
vf_transpose
vf_vflip'

if [ "$POST" -eq 0 ]; then
  for f in configure.out config.h config_components.h; do
    [ -s "$META/$f" ] || { echo "BARRERA: falta $META/$f" >&2; exit 1; }
  done

  # Licencia declarada por configure y avisos que indican un perfil incoherente.
  grep -qxF 'License: LGPL version 2.1 or later' "$META/configure.out" || mal "configure no declara LGPL 2.1 o posterior"
  grep -q 'did not match anything' "$META/configure.out" && mal "un nombre de componente no coincidió (did not match anything)"
  grep -q '^WARNING: Disabled ' "$META/configure.out" && mal "configure desactivó un componente pedido: $(grep '^WARNING: Disabled ' "$META/configure.out" | head -n 3 | tr '\n' ' ')"
  grep -qi 'unknown option' "$META/configure.out" && mal "opción desconocida"

  exige config.h CONFIG_GPL 0
  exige config.h CONFIG_VERSION3 0
  exige config.h CONFIG_NONFREE 0
  exige config.h CONFIG_NETWORK 0
  exige config.h CONFIG_AVDEVICE 0
  exige config.h CONFIG_FFPLAY 0
  exige config.h CONFIG_FFMPEG 1
  exige config.h CONFIG_FFPROBE 1
  exige config.h CONFIG_ZLIB 1
  exige config.h CONFIG_STATIC 1
  exige config.h CONFIG_SHARED 0
  exige config.h CONFIG_SWSCALE 0

  igual "bibliotecas externas" 'zlib' "$(bloque 'External libraries:')"
  igual "bibliotecas externas de hardware" '' "$(bloque 'External libraries providing hardware acceleration:')"

  igual "codificadores" 'pcm_s16le' "$(habilitados ENCODER)"
  igual "muxers" 'wav' "$(habilitados MUXER)"
  igual "protocolos" 'file' "$(habilitados PROTOCOL)"
  igual "filtros" "$FILTROS" "$(habilitados FILTER)"
  igual "hwaccels" '' "$(habilitados HWACCEL)"
  igual "dispositivos de entrada" '' "$(habilitados INDEV)"
  igual "dispositivos de salida" '' "$(habilitados OUTDEV)"

  exige config_components.h CONFIG_JPEGLS_DECODER 0
  exige config_components.h CONFIG_DOVI_RPU_BSF 0
  for d in HLS DASH CONCAT IMF SDP RTP RTSP SAP FFMETADATA IMAGE2 IMAGE2PIPE WEBM_DASH_MANIFEST MPJPEG \
           AVISYNTH VAPOURSYNTH MLV VOBSUB; do
    exige config_components.h "CONFIG_${d}_DEMUXER" 0
  done
  # Debe quedar capacidad de lectura amplia (paridad): umbrales mínimos conservadores.
  nd=$(habilitados DECODER | wc -l); nx=$(habilitados DEMUXER | wc -l)
  [ "$nd" -ge 450 ] || mal "solo $nd decodificadores (¿perfil recortado por error?)"
  [ "$nx" -ge 300 ] || mal "solo $nx demuxers (¿perfil recortado por error?)"
else
  for f in libavcodec.members libavfilter.members ffmpeg.symbols; do
    [ -s "$META/$f" ] || { echo "BARRERA: falta $META/$f" >&2; exit 1; }
  done
  for o in jpeglsdec.o jpegls.o dovi_rpuenc.o; do
    grep -qxF "$o" "$META/libavcodec.members" && mal "código excluido presente en libavcodec: $o"
  done
  # libswscale no debe estar enlazada (símbolos públicos de su API).
  grep -qE '^sws_(scale|init_context|alloc_context|getContext|scale_frame)$' "$META/ffmpeg.symbols" &&
    mal "libswscale enlazada en ffmpeg (símbolos sws_*)"
  ajenos=$(grep -E '^(vf|af|vsrc|asrc|avf|f|src|vsink|asink)_[a-z0-9_]+\.o$' "$META/libavfilter.members" |
           sed -e 's/_init\.o$//' -e 's/\.o$//' | sort -u | while IFS= read -r b; do
             printf '%s\n' "$OBJ_FILTROS" | grep -qxF "$b" || printf '%s\n' "$b"
           done)
  [ -z "$ajenos" ] || mal "objetos de filtros fuera de la lista: $(printf '%s' "$ajenos" | tr '\n' ' ')"
fi

[ "$err" -eq 0 ] || { echo "BARRERA: $err fallo(s)" >&2; exit 1; }
echo "barrera de licencia y superficie: correcta$( [ "$POST" -eq 1 ] && echo ' (post-compilación)')" >&2
