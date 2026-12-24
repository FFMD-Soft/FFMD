#!/bin/sh
# Compila zlib (estática) y FFmpeg (LGPL) para Windows x64 de forma determinista.
# Se ejecuta DENTRO del contenedor de docker/Dockerfile, sin red (--network=none).
#
# Uso:  sh /build/repo/scripts/build.sh /build/repo/config/<perfil>.args
# Montajes: /build/repo (este repositorio, solo lectura), /build/src (fuentes ya
#           verificadas por fetch-and-verify.sh, solo lectura), /build/out (salida).
# Entorno:  SOURCE_DATE_EPOCH (obligatorio; de versions.lock.json).
set -eu
RAIZ=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$RAIZ/scripts/lib.sh"

PERFIL=${1:?perfil .args requerido}
: "${SOURCE_DATE_EPOCH:?SOURCE_DATE_EPOCH requerido}"
export SOURCE_DATE_EPOCH TZ=UTC LC_ALL=C
umask 022

SRC=/build/src
WORK=/build/work
DEPS=/build/deps
OUT=/build/out
META="$OUT/build-meta"
HOST=x86_64-w64-mingw32
JOBS=$(nproc)

ffmd_require sha256sum tar xz make nasm pkg-config "$HOST-gcc" "$HOST-ar" "$HOST-nm"

# 0. Las fuentes se verifican otra vez dentro del contenedor (no se confía en el montaje).
[ -f "$SRC/SHA256SUMS" ] || ffmd_die "falta $SRC/SHA256SUMS (ejecute fetch-and-verify.sh)"
( cd "$SRC" && sha256sum -c --strict SHA256SUMS ) || ffmd_die "las fuentes montadas no coinciden con SHA256SUMS"
unico() {  # <patrón> -> exactamente una ruta existente (archivo o directorio)
  # shellcheck disable=SC2086
  set -- $1
  [ "$#" -eq 1 ] && [ -e "$1" ] || ffmd_die "se esperaba exactamente una coincidencia: $*"
  printf '%s\n' "$1"
}
FF_TAR=$(unico "$SRC/ffmpeg-*.tar.xz")
ZL_TAR=$(unico "$SRC/zlib-*.tar.xz")

rm -rf "$WORK" "$DEPS"
mkdir -p "$WORK" "$DEPS/include" "$DEPS/lib/pkgconfig" "$OUT" "$META"

# 1. zlib estática: solo libz.a ('install' de Makefile.gcc también compilaría la DLL).
tar -xJf "$ZL_TAR" -C "$WORK"
ZL_DIR=$(unico "$WORK/zlib-*")
( cd "$ZL_DIR" &&
  make -f win32/Makefile.gcc PREFIX="$HOST-" \
       CFLAGS="-O2 -Wall -ffile-prefix-map=/build=." ARFLAGS=rcsD libz.a &&
  cp -p zlib.h zconf.h "$DEPS/include/" &&
  cp -p libz.a "$DEPS/lib/" )
ZL_VER=$(sed -n 's/^#define ZLIB_VERSION "\(.*\)".*/\1/p' "$ZL_DIR/zlib.h")
cat > "$DEPS/lib/pkgconfig/zlib.pc" <<EOF
prefix=$DEPS
libdir=\${prefix}/lib
includedir=\${prefix}/include
Name: zlib
Description: zlib compression library
Version: $ZL_VER
Libs: -L\${libdir} -lz
Cflags: -I\${includedir}
EOF

# 2. FFmpeg: validación del perfil y configure.
tar -xJf "$FF_TAR" -C "$WORK"
FF_DIR=$(unico "$WORK/ffmpeg-*")
sh "$RAIZ/scripts/validate-profile.sh" "$FF_DIR" "$PERFIL"

ffmd_expand_profile "$PERFIL" > "$META/configure-args.txt"
set --
while IFS= read -r opt; do
  set -- "$@" "$opt"
done < "$META/configure-args.txt"

cd "$FF_DIR"
# PKG_CONFIG_LIBDIR aislado: solo el zlib.pc propio, nunca los .pc del sistema.
PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig" PKG_CONFIG_PATH='' \
  ./configure "$@" --pkg-config=pkg-config > "$META/configure.out" 2>&1 || {
    tail -n 60 "$META/configure.out" >&2
    tail -n 80 ffbuild/config.log >&2 || true
    ffmd_die "configure falló"
  }
cp -p config.h config_components.h ffbuild/config.mak "$META/"

# 3. Barrera de licencia y superficie antes de compilar.
sh "$RAIZ/scripts/license-gate.sh" "$META"

# 4. Compilación.
make -j"$JOBS" V=1 > "$META/make.log" 2>&1 || { tail -n 80 "$META/make.log" >&2; ffmd_die "make falló"; }

# 5. Exclusión efectiva: el código excluido no debe estar en las bibliotecas enlazadas.
"$HOST-ar" t libavcodec/libavcodec.a | sort > "$META/libavcodec.members"
"$HOST-ar" t libavfilter/libavfilter.a | sort > "$META/libavfilter.members"
"$HOST-nm" --defined-only ffmpeg_g.exe | awk '{print $NF}' | sort -u > "$META/ffmpeg.symbols"
[ -s "$META/ffmpeg.symbols" ] || ffmd_die "no se pudieron listar los símbolos de ffmpeg_g.exe"
[ ! -e libswscale/libswscale.a ] || ffmd_die "libswscale.a se compiló pese a --disable-swscale"
sh "$RAIZ/scripts/license-gate.sh" --post "$META"

# 6. Salida. Con --enable-stripping (producción) ffmpeg.exe ya sale sin símbolos;
#    con --disable-stripping (desarrollo) es una copia de ffmpeg_g.exe.
cp -p ffmpeg.exe ffprobe.exe "$OUT/"
dpkg-query -W -f='${Package}=${Version}\n' | sort > "$META/toolchain-versions.txt"
# Avisos de la toolchain enlazada estáticamente (libgcc con la GCC Runtime Library
# Exception y la CRT de mingw-w64): se copian tal cual desde los paquetes instalados.
mkdir -p "$META/toolchain-copyright"
for p in gcc-mingw-w64-base gcc-mingw-w64-x86-64-win32-runtime mingw-w64-common mingw-w64-x86-64-dev; do
  [ -f "/usr/share/doc/$p/copyright" ] || ffmd_die "falta /usr/share/doc/$p/copyright"
  cp -p "/usr/share/doc/$p/copyright" "$META/toolchain-copyright/$p.copyright"
done
"$HOST-gcc" --version | head -n 1 > "$META/compiler.txt"
printf '%s\n' "$SOURCE_DATE_EPOCH" > "$META/SOURCE_DATE_EPOCH"
basename "$PERFIL" > "$META/profile.txt"
cat "$FF_DIR/FF_VERSION" 2>/dev/null > "$META/ffmpeg-version.txt" || cat "$FF_DIR/VERSION" > "$META/ffmpeg-version.txt"
( cd "$SRC" && cat SHA256SUMS ) > "$META/inputs.sha256"
( cd "$OUT" && sha256sum ffmpeg.exe ffprobe.exe > SHA256SUMS )
ffmd_info "compilación terminada"
cat "$OUT/SHA256SUMS"
