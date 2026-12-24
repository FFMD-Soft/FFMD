# Mantenimiento y actualización

Toda actualización es una PR revisada por el propietario que cambia
`versions.lock.json`. Ningún paso descarga o compila nada fuera de los scripts y
workflows del repositorio.

## 1. Nueva versión de FFmpeg (o de zlib)

1. **Detectar.** Lo avisa `watch.yml` mediante un issue, o se ve en `https://ffmpeg.org/download.html`.
2. **Verificar la fuente** en una máquina limpia:
   - Descargar el tarball y su `.asc` de `https://ffmpeg.org/releases/`.
   - `gpg --verify` con [`keys/ffmpeg-release.asc`](keys/ffmpeg-release.asc). La huella debe ser `FCF986EA15E6E293A5644F10B4322F04D67658D8`.
   - Si la clave cambia, obtener la nueva huella por **dos canales independientes**, documentarlos en el lock y sustituir el archivo de `keys/`.
   - Anotar el SHA-256 y el tamaño.
   - Con la API de GitHub o `git ls-remote`, resolver el tag `nX.Y` a su commit y anotar el objeto del tag.
3. **Actualizar el lock:**
   - Campos `version`, `tag`, `tag_objeto`, `commit`, `commit_fecha`, `tarball`, `firma`, `sha256`, `bytes` y `pgp_firma_creada`, y `verificado`.
   - `SOURCE_DATE_EPOCH` = fecha del commit del tag, en segundos UNIX.
4. **Validar el perfil con la nueva fuente**, de forma estática, sin compilar:
   - `sh scripts/validate-profile.sh <fuente> config/production.args`.
   - Componentes renombrados o eliminados: revisar el `Changelog`.
   - `ffmpeg_select`: el script compara la lista blanca de filtros con la de `configure`.
5. **Seguridad (G1).** Rehacer la matriz de [docs/G1-SEGURIDAD.md](docs/G1-SEGURIDAD.md) con los CVE publicados desde la revisión anterior:
   - Corrección presente: por ascendencia git o por diff inverso.
   - Para cada exclusión del perfil, comprobar si el CVE que la motivó ya está corregido. Si lo está, se puede retirar la exclusión **solo** tras repetir el diferencial.
6. **Licencias.** Comparar `COPYING.LGPLv2.1` y `LICENSE.md` de la nueva fuente con [`licenses/`](licenses/), y actualizarlos si cambian.
7. **PR.** El CI (`ci.yml`, lanzado a mano en la configuración inicial) compila y ejecuta la suite rápida. Revisar `license-gate`, las filas `DIFERENCIA` y la tabla de [docs/MATRIZ-DIFERENCIAL.md](docs/MATRIZ-DIFERENCIAL.md).
8. **Release.** Crear el tag `v<versión>-ffmd.1` (`.N` para recompilaciones de la misma versión) y lanzar `release.yml` a mano con ese tag. Hace lo siguiente:
   - compila dos veces y compara;
   - ejecuta la suite completa;
   - empaqueta, atesta y espera la aprobación del entorno `release`;
   - crea la release como **borrador**. Se revisan los artefactos y `SHA256SUMS` y se publica a mano.

   Las pruebas de compilación se hacen con `experimental.yml` (manual, sin atestaciones ni release), nunca con tags.

## 2. Toolchain y acciones

- **Dependabot** está inactivo (`.github/dependabot.yml.template`) hasta que el propietario lo autorice. Mientras tanto, la revisión de digests y SHA es manual.
- **Imagen base y snapshot de Debian.** Cuando haya un digest nuevo (Dependabot o revisión manual):
  - actualizar `toolchain.imagen_base`, `toolchain.snapshot_debian` y `toolchain.paquetes` en el lock y el `Dockerfile`, con las versiones exactas del snapshot nuevo;
  - cambiar el toolchain cambia los binarios, así que exige una release `.N+1`.
- **Acciones de GitHub.** Dependabot propone el SHA nuevo. Actualizar `acciones` en el lock y los cuatro workflows en la misma PR. Revisar las notas de la versión antes de aceptar.

## 3. Referencia de pruebas

La referencia (`tests/reference.lock.json`) solo se cambia de forma deliberada:
- La nueva versión se verifica por SHA-256, tanto el ZIP como cada ejecutable.
- Se documenta en la PR qué cambia en el diferencial.
- La referencia **nunca** se adjunta a releases.

## 4. Revocación de una release

Si una release resulta defectuosa o vulnerable:
1. Publicar un aviso de seguridad.
2. Marcar la release como no recomendada en sus notas. Una release inmutable no se puede modificar, pero sí se puede publicar otra que la sustituya.
3. Publicar `.N+1` con la corrección o con la exclusión.

## 5. Antes de cualquier publicación del repositorio

```sh
FFMD_SCAN_PRIVATE_FILE=/ruta/fuera/del/repo/patrones.txt sh scripts/exposure-scan.sh
```

El barrido debe terminar con **0 coincidencias**. Los patrones privados se mantienen fuera del repositorio. En el CI se toman del secreto `FFMD_SCAN_PATTERNS`.
