# FFMD FFmpeg Build (`ffmd-ffmpeg-build`)

Repositorio: `FFMD-Soft/FFMD`.

Compilación **reproducible y verificable**, con FFmpeg en configuración **LGPL** (sin componentes GPL, version3 ni nonfree), de `ffmpeg.exe` y `ffprobe.exe`
(FFmpeg 9.1) para Windows x64, con una superficie reducida a lo que necesita una
aplicación que **lee medios locales y extrae audio WAV**:

```
ffmpeg  -y -i <archivo> -vn -ac 1 -ar 16000 -c:a pcm_s16le <salida.wav>
ffprobe -v error -show_entries format=duration -of csv=p=0 <archivo>
```

> **Estado: sin releases.** El proyecto está preparado y revisado de forma estática.
> Todavía no se ha ejecutado ninguna compilación ni ninguna prueba con binarios. Ver [Estado](#estado).

## Qué contiene un binario de FFMD

| | |
|---|---|
| Licencia | **LGPL-2.1-or-later** (`configure` sin `--enable-gpl`, `--enable-version3` ni `--enable-nonfree`) |
| Bibliotecas externas | Solo **zlib 1.4**, estática |
| Entrada | Todos los demuxers y decodificadores nativos salvo las exclusiones de seguridad; solo el protocolo `file` |
| Salida | Solo el muxer `wav` y el codificador `pcm_s16le` |
| Filtros | 14, los que exige o inserta la CLI ([G1 §3](docs/G1-SEGURIDAD.md)); sin libswscale (no hay conversión ni escalado de vídeo) |
| Excluido | Red, dispositivos, aceleración por hardware, `ffplay`, 17 demuxers que abren otros recursos, el decodificador `jpegls` y el bsf `dovi_rpu` |
| Enlazado | Estático: no requiere DLL fuera de Windows ni el runtime de Visual C++ |

Perfiles:
- [`config/production.args`](config/production.args) es el único que se publica.
- [`config/development.args`](config/development.args) añade símbolos de depuración y no se publica nunca.

## Cadena de suministro

1. **Fuentes fijadas** en [`versions.lock.json`](versions.lock.json): URL, tamaño, SHA-256 y huella PGP de FFmpeg y zlib. Las claves públicas están en [`keys/`](keys/). [`scripts/fetch-and-verify.sh`](scripts/fetch-and-verify.sh) aborta ante cualquier diferencia.
2. **Toolchain fijado:**
   - imagen `debian:trixie-slim` por digest;
   - APT congelado en un snapshot de `snapshot.debian.org`;
   - versiones exactas de cada paquete ([`docker/Dockerfile`](docker/Dockerfile)).
3. **Compilación sin red** (`docker run --network=none`). [`scripts/build.sh`](scripts/build.sh) reverifica las fuentes. [`scripts/validate-profile.sh`](scripts/validate-profile.sh) y [`scripts/license-gate.sh`](scripts/license-gate.sh) bloquean, antes y después de compilar, cualquier opción GPL, versión 3 o no libre, cualquier biblioteca externa distinta de zlib y cualquier componente fuera del perfil.
4. **Reproducibilidad:**
   - `SOURCE_DATE_EPOCH` fijo, `-ffile-prefix-map` y `--no-insert-timestamp`;
   - la release compila dos veces, en runners distintos, y exige binarios idénticos ([`scripts/verify-repro.sh`](scripts/verify-repro.sh));
   - además, reconstruye solo desde el tarball fuente publicado ([`scripts/rebuild-from-source.sh`](scripts/rebuild-from-source.sh)).
5. **Pruebas en Windows** ([`tests/`](tests/)): superficie, seguridad, diferencial frente a una referencia, robustez y cancelación.
6. **Artefactos de la release:**
   - ZIP con binarios, licencias, avisos, `BUILD-INFO.json` y `SHA256SUMS`;
   - tarball de código fuente correspondiente;
   - SBOM SPDX 2.3;
   - `SHA256SUMS` global;
   - paquetes fuente de Debian del toolchain (`ffmd-toolchain-src-*.tar`, criterio conservador);
   - atestaciones de procedencia SLSA y de SBOM (`actions/attest`, Sigstore público);
   - release creada como **borrador** tras la aprobación manual del entorno `release`; se publica a mano, nunca de forma automática.

## Workflows

En la configuración inicial **todos los workflows son solo manuales** (`workflow_dispatch`): el primer push y la reactivación de Actions no ejecutan nada. Dependabot está en plantilla (`.github/dependabot.yml.template`), inactivo. No se usan secretos.

| Workflow | Disparo | Permisos | Qué hace |
|---|---|---|---|
| `ci.yml` | **solo manual** (configuración inicial) | `contents: read` | Sintaxis, barrido de exposición genérico, compilación y suite rápida. Sin `pull_request_target` |
| `experimental.yml` | **solo manual** | `contents: read` | Cadena completa (dos compilaciones, barrera, reproducibilidad, pruebas, ZIP, fuente, SBOM, toolchain y reconstrucción) **sin atestaciones ni release**. Artefactos: 14 días |
| `release.yml` | **solo manual**, con un tag existente | `contents: read`; `attest`: `id-token`/`attestations: write`; `publish`: `contents: write` en el entorno `release` | Como `experimental.yml`, con atestaciones y una release en borrador |
| `watch.yml` | **solo manual** (la programación semanal está desactivada en la configuración inicial) | `issues: write` | Avisa con un issue de versiones o avisos nuevos |

## Verificar una release

```sh
sha256sum -c SHA256SUMS
gh attestation verify ffmpeg.exe --repo FFMD-Soft/FFMD \
   --signer-workflow FFMD-Soft/FFMD/.github/workflows/release.yml
```

Compruebe también que `BUILD-INFO.json` declara `"licencia_configure": "LGPL version 2.1 or later"` y que los SHA-256 de entrada coinciden con `versions.lock.json` en el tag.

## Reconstruir desde el código fuente

El código fuente se publica como el asset `ffmd-ffmpeg-<versión>-src.tar.xz`. Contiene los tarballs originales con sus firmas, este repositorio en el tag y `BUILD-INFO.json`. Requisitos: Linux x86_64 con Docker, `python3`, `gpg`, `curl` y unos 4 GB libres.

```sh
tar -xJf ffmd-ffmpeg-<versión>-src.tar.xz
cd ffmd-ffmpeg-<versión>-src
mkdir -p ../src && cp upstream/* ../src/
cd ffmd-ffmpeg-build
sh scripts/fetch-and-verify.sh ../../src     # verifica sin descargar
sh scripts/container-build.sh ../../src ../../out
cat ../../out/SHA256SUMS                     # debe coincidir con la release
```

O, en un solo paso, `sh scripts/rebuild-from-source.sh <tarball> <SHA256SUMS>`.

## Ejecutar las pruebas (Windows 10/11 x64)

```powershell
./tests/Run-All.ps1 -Ffmd <carpeta con ffmpeg.exe y ffprobe.exe> -Trabajo <carpeta temporal> -Suite rapida
```

La primera ejecución descarga la referencia de [`tests/reference.lock.json`](tests/reference.lock.json) y genera el corpus sintético. La suite `completa` necesita unos 3 GB libres y entre 1 y 2 horas.

## Estado

| Aspecto | Estado |
|---|---|
| Lock, perfiles, scripts, Dockerfile, workflows, pruebas y documentación | Redactados y revisados de forma estática |
| Primera compilación | **No realizada** |
| Pruebas con binarios | **No realizadas** |
| Releases | **Ninguna** |

## Licencia

Copyright (c) 2026 FFMD Soft. Los scripts, perfiles, pruebas y la documentación propios de este repositorio se distribuyen bajo la licencia **MIT** ([LICENSE](LICENSE); identificador SPDX `MIT`). Esa licencia **no** se aplica a los binarios: `ffmpeg.exe` y `ffprobe.exe` se distribuyen bajo **LGPL-2.1-or-later**, como FFmpeg. FFmpeg, zlib y la toolchain conservan sus propias licencias ([NOTICE.md](NOTICE.md) y [`licenses/`](licenses/)).

FFmpeg es una marca de Fabrice Bellard. Este proyecto no está afiliado al proyecto FFmpeg.
