FFmpeg 9.1, compilado por ffmd-ffmpeg-build ({{RELEASE}}): FFmpeg bajo LGPL-2.1-or-later, zlib (Zlib), libgcc (GPL-3.0-or-later con GCC Runtime Library Exception) y CRT de mingw-w64 (permisivas); Windows x64, estático. Detalle en NOTICE.md.

**Verificación**
- `sha256sum -c SHA256SUMS`
- `gh attestation verify ffmpeg.exe --repo {{REPO}} --signer-workflow {{REPO}}/.github/workflows/release.yml`
- `BUILD-INFO.json`: configuración, toolchain, entradas y salidas con SHA-256, y resultado de reproducibilidad.

**Código fuente correspondiente:** `ffmd-ffmpeg-{{RELEASE}}-src.tar.xz`, publicado en esta misma release.

**Seguridad:** docs/G1-SEGURIDAD.md en el tag. Incluye las exclusiones y el riesgo residual compilado.
