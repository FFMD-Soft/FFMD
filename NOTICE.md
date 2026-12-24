# Avisos de terceros — FFMD {{RELEASE}}

Este paquete contiene `ffmpeg.exe` y `ffprobe.exe`, compilados por el proyecto
ffmd-ffmpeg-build a partir de las fuentes oficiales sin modificar. Los componentes
están enlazados estáticamente y **cada uno conserva su propia licencia** (tabla). Los
ejecutables, en conjunto, se distribuyen bajo los términos de la LGPL-2.1-or-later
de FFmpeg, junto con los avisos de zlib, libgcc y la CRT de mingw-w64.

La licencia MIT del repositorio `FFMD-Soft/FFMD` cubre **solo** sus scripts, perfiles,
pruebas, workflows y documentación propios. No se aplica a FFmpeg, zlib, la toolchain
ni a estos ejecutables.

| Componente | Versión | Licencia | Texto |
|---|---|---|---|
| FFmpeg (libavcodec, libavformat, libavutil, libavfilter, libswresample, fftools) | 9.1 | LGPL-2.1-or-later | `licenses/FFmpeg-COPYING.LGPLv2.1`, `licenses/FFmpeg-LICENSE.md` |
| zlib | 1.4 | Zlib | `licenses/zlib-LICENSE` |
| libgcc (GCC de mingw-w64) | ver `BUILD-INFO.json` | GPL-3.0-or-later con la GCC Runtime Library Exception 3.1 | `licenses/toolchain/` |
| CRT y cabeceras de mingw-w64 | ver `BUILD-INFO.json` | Permisivas por archivo (ZPL 2.1, dominio público y otras) | `licenses/toolchain/` |

## FFmpeg

FFmpeg se distribuye bajo la GNU Lesser General Public License, versión 2.1 o
posterior. Esta compilación **no** habilita componentes GPL, versión 3 ni no
libres (`--enable-gpl`, `--enable-version3` y `--enable-nonfree` ausentes; la
configuración completa está en `BUILD-INFO.json`).

**Código fuente correspondiente:** el archivo `ffmd-ffmpeg-{{RELEASE}}-src.tar.xz`, publicado
en la misma release. Contiene:
- el tarball original de FFmpeg 9.1 con su firma (LGPL-2.1-or-later);
- el de zlib 1.4 con su firma (Zlib);
- los scripts, perfiles y la definición del entorno usados para compilar (MIT).

Además se publica `ffmd-toolchain-src-{{RELEASE}}.tar`, con los paquetes fuente de Debian de la
toolchain (cada uno con su licencia). No es obligatorio; se publica por criterio conservador.

Está disponible en la misma ubicación que los binarios, durante al menos tres años desde esta publicación.

**Modificaciones:** ninguna en el código de FFmpeg ni en el de zlib. Las únicas
diferencias respecto de una compilación por defecto son las opciones de
`configure` de `BUILD-INFO.json`.

FFmpeg es una marca de Fabrice Bellard, creador del proyecto FFmpeg.
Este paquete no está afiliado al proyecto FFmpeg ni está respaldado por él.

## Uso dentro de otra aplicación

Si redistribuye estos ejecutables con su aplicación:
- invóquelos como procesos separados;
- incluya este archivo y la carpeta `licenses/`;
- indique dónde obtener el código fuente correspondiente.

Esto no es asesoramiento jurídico.
