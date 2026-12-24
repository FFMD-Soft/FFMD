# Toolchain enlazado estáticamente

`build.sh` copia en `licenses/toolchain/` del ZIP los archivos `copyright` de los
paquetes Debian instalados en la imagen de compilación:

- gcc-mingw-w64-base
- gcc-mingw-w64-x86-64-win32-runtime
- mingw-w64-common
- mingw-w64-x86-64-dev

Las versiones exactas figuran en `versions.lock.json` y en `BUILD-INFO.json`.

- **libgcc** (`-static-libgcc`): GPL-3.0-or-later con la *GCC Runtime Library
  Exception 3.1*. La excepción permite distribuir el programa resultante bajo los
  términos que se elijan, siempre que la compilación sea un "Eligible Compilation
  Process". No impone obligación de fuente sobre libgcc.
- **CRT de mingw-w64**: licencias permisivas por archivo (Zope Public License 2.1,
  dominio público y otras), según el `copyright` del paquete.

Recomendación conservadora, pendiente de decisión: publicar además, en cada release,
los paquetes fuente de Debian `gcc-mingw-w64` y `mingw-w64` del snapshot fijado.
