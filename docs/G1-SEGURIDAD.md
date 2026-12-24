# Puerta G1 — Seguridad de FFmpeg 9.1 en el perfil de producción

Revisión del 2026-12-24 sobre el tarball `ffmpeg-9.1.tar.xz` verificado:
SHA-256 `1a4d394a…2433`, firma `FCF986EA…58D8`, tag `n9.1` = commit `74e43935`.
La matriz completa está en [`cve-9.1.tsv`](cve-9.1.tsv), con 335 entradas.

## 1. Método

1. **Fuentes.** Se consultaron dos:
   - NVD, con los CVE de FFmpeg publicados o modificados de julio al 24 de diciembre de 2026 (palabra clave y CPE).
   - `ffmpeg.org/security.html`.
2. **Corrección presente.** Cuando el CVE enlaza un commit de corrección, se usa uno de dos métodos:
   - `ancestro-git` (136): el commit, o su retroporte identificado por el mensaje, es ancestro de `n9.1`.
   - `codigo-diff-reverso` (93): el diff de la corrección se aplica en inverso (`git apply --check -R`) sobre el código del tarball. Es decir, el código corregido está presente.
3. **Revisión manual (`codigo-manual`, 9).** Se aplica cuando el retroporte diverge o no hay commit. Se inspecciona la función afectada en 9.1 y se cita el archivo y la línea en la justificación.
4. **Lo no corregido** se clasifica en una de estas categorías:
   - **EXCLUIDO**: el código vulnerable no se compila con el perfil de producción. La causa es una opción de `configure` explícita, una biblioteca externa no habilitada o un componente fuera de la lista blanca. Se comprueba después de compilar con `scripts/license-gate.sh --post`, que verifica la ausencia de los objetos en `libavcodec.a` y `libavfilter.a`.
   - **COMPILADO_NO_ALCANZABLE**: el código se compila, pero solo se alcanza con opciones de línea de órdenes que las órdenes documentadas de FFMD no usan (§4). **No es una mitigación general.** Un consumidor que pase otras opciones, como un grafo de vídeo, `-bsf` o escalado, queda expuesto.
   - **COMPILADO_RESIDUAL**: el código se compila y no se puede descartar que se alcance. Se acepta por gravedad baja y se vigila.
   - **NO_ALCANZABLE**: la vía de ataque requiere un componente desactivado (p. ej. hwaccel).
5. **Sin conjeturas.** Ningún CVE se declara mitigado sin una de dos pruebas: la corrección presente en el código, o el código vulnerable ausente del binario.

## 2. Resultado

| Estado | Cantidad |
|---|---:|
| CORREGIDO en 9.1 | 238 |
| NO_CORREGIDO, EXCLUIDO del binario | 74 |
| NO_CORREGIDO, COMPILADO_NO_ALCANZABLE con las órdenes documentadas | 12 |
| NO_CORREGIDO, COMPILADO_RESIDUAL | 1 |
| NO_CORREGIDO, NO_ALCANZABLE (requiere hwaccel) | 1 |
| No es de FFmpeg (otro producto) | 8 |
| No afecta a 9.1 (solo commits previos a la publicación) | 1 |
| **Total** | **335** |

## 3. Exclusiones del perfil y su justificación

| Opción | Motivo | Comprobación |
|---|---|---|
| `--disable-demuxer=hls,dash,concat,imf,sdp,rtp,rtsp,sap,ffmetadata,image2,image2pipe,webm_dash_manifest,mpjpeg,avisynth,vapoursynth,mlv,vobsub` | Demuxers que hacen que un archivo local abra **otros** recursos: listas, manifiestos, secuencias de imágenes, archivos hermanos (mlv, vobsub) o red (sdp, rtp, rtsp, sap). También se desactivan los que no aportan lectura de audio local (mpjpeg, avisynth, vapoursynth). | `license-gate.sh`, `tests/Test-Surface.ps1` y `tests/Test-Security.ps1` |
| `--disable-decoder=jpegls` | CVE-2026-125243 (jpeglsdec) **no está corregido en 9.1**. Con el decodificador desactivado no se compilan `jpeglsdec.o` ni `jpegls.o` (`OBJS-$(CONFIG_JPEGLS_DECODER)`). Además, `mjpegdec.c` solo llama a `ff_jpegls_decode_picture` bajo `CONFIG_JPEGLS_DECODER` y responde `ENOSYS` a SOF55/LSE. | `license-gate.sh --post` (miembros de `libavcodec.a`) y caso `jpegls-*` de Test-Security |
| `--disable-bsf=dovi_rpu` | CVE-2026-125258 (dovi_rpuenc). Sin codificadores, el único consumidor de `dovi_rpuenc.o` es este bsf. Los demás bsfs se mantienen porque algunos decodificadores y demuxers los necesitan (vp9_superframe_split, av1_frame_merge…). | `license-gate.sh --post` |
| `--disable-filters` + lista blanca de 14 | Elimina el código de todos los filtros no usados (54 de los 74 CVE EXCLUIDOS). La lista es el `ffmpeg_select` de configure (sin él, configure desactiva `ffmpeg`) más `apad` y `aresample`, que instancian fftools y la negociación de formatos de audio. | `license-gate.sh` (pre y post) y Test-Surface |
| `--disable-swscale` (decisión D1, aplicada al perfil el 2026-12-24) | libswscale solo la usan filtros de vídeo (`scale`, que sale de la lista blanca) y ffplay. `ffmpeg_deps` y `ffprobe_deps` no la requieren; fftools protege su uso con `CONFIG_SWSCALE`; libavcodec y libavformat no la llaman. Consecuencia: no hay conversión ni escalado de vídeo. | `validate-profile.sh` (ningún filtro activo depende de swscale); `license-gate.sh` (`CONFIG_SWSCALE 0`, sin `vf_scale.o`, sin símbolos `sws_*`); `build.sh` (no existe `libswscale.a`) |
| `--disable-network`, `--disable-protocols --enable-protocol=file` | Sin red ni protocolos indirectos (`concat:`, `subfile:`, `data:`, `pipe:`…) | Test-Surface y Test-Security |
| `--disable-autodetect`, sin `--enable-lib*` salvo zlib | Elimina el código de bibliotecas externas (libxevd, libaribb24, lensfun, whisper.cpp…) | `license-gate.sh`: el bloque "External libraries" debe ser exactamente `zlib` |
| `--disable-hwaccels`, `--disable-avdevice` | Elimina Vulkan, CUDA, OpenCL, D3D, V4L2 y los dispositivos de captura | `license-gate.sh` |

## 4. Órdenes documentadas (base de la alcanzabilidad)

```
ffmpeg  -y -i <archivo local> -vn -ac 1 -ar 16000 -c:a pcm_s16le <salida.wav>
ffprobe -v error -show_entries format=duration -of csv=p=0 <archivo local>
```

Con estas órdenes no se crea ningún grafo de filtros de vídeo, no se usa swscale y no se aplican bsfs de usuario. Aun así, `avformat_find_stream_info` **decodifica fotogramas de vídeo**. Por eso los decodificadores de vídeo **sí** son alcanzables, aunque se pase `-vn`, y la robustez se prueba con decodificación completa (`tests/Test-Robustness.ps1`).

## 5. Riesgo residual (compilado y no corregido)

> **Exclusión prevista, pendiente de verificación.** Con `--disable-swscale`, los 10 CVE de libswscale y vf_scale de esta tabla dejarían de estar compilados. **Siguen figurando aquí, y en `cve-9.1.tsv`, como COMPILADO_NO_ALCANZABLE** hasta que la primera compilación pase `license-gate.sh --post` y Test-Surface. Solo entonces se reclasificarán como EXCLUIDO, con la referencia a la ejecución. Hasta ese momento no se declaran mitigados.

| CVE | CVSS | Componente | Por qué se compila | Alcance con las órdenes documentadas |
|---|---:|---|---|---|
| CVE-2026-151033 | 6.1 | vf_hflip | `ffmpeg_select` lo exige: sin él no hay `ffmpeg` | Solo en un grafo de vídeo (autorrotación). Con `-vn` no se instancia |
| CVE-2026-38343 | 6.5 | vf_scale | Filtro de conversión que inserta lavfi | Solo en un grafo de vídeo |
| CVE-2026-38344 a 38350 (7) | 6.5–7.5 | libswscale | Lo usan los filtros de vídeo; la desactivación es opcional (D1) | No se usa sin grafo de vídeo |
| CVE-2026-150003 | 5.5 | libswscale/cms | Ídem | Ídem |
| CVE-2026-150646 | 5.5 | libswscale | Ídem | Requiere controlar los parámetros del escalador |
| CVE-2026-155675 | 3.6 | bsf setts | Bsfs globales necesarios (§3) | Solo con `-bsf setts` |
| CVE-2026-137076 | 2.5 | avcodec_flush_buffers | Núcleo de libavcodec | Requiere flush del decodificador. Las órdenes documentadas no hacen seek, pero no se descarta de forma absoluta: **RESIDUAL** |

### Decisiones abiertas

- **D1. Excluir libswscale: aprobada y aplicada al perfil.** El análisis estático de `configure` 9.1 confirma que no desactiva `ffmpeg` ni `ffprobe`. La autorrotación (transpose, hflip, vflip y rotate) no depende de swscale, pero un grafo de vídeo que necesite convertir el formato de píxel fallará. **Alternativa mínima**, si la primera compilación muestra que `--disable-swscale` impide compilar o rompe la lectura: volver a activar libswscale y el filtro `scale`, y nada más. Los 10 CVE volverían a ser COMPILADO_NO_ALCANZABLE.
- **D2. Plan alternativo para filtros.** Si el diferencial falla por la lista blanca de filtros, se vuelve a `--enable-filters`, con todos los filtros nativos sin bibliotecas externas. Eso reabre los CVE de filtros marcados EXCLUIDO por lista blanca. Antes de publicar habría que reclasificarlos uno a uno.

## 6. Vigilancia

- Release 9.1.1, y la corrección de jpeglsdec (`60bc31fcf65` en master) si se retroporta a `release/9.1`.
- Corrección de vf_hflip y de libswscale.
- `watch.yml` abre un issue ante cambios. En la configuración inicial se lanza a mano; la ejecución semanal se activará con autorización del propietario. El procedimiento está en [MAINTENANCE.md](../MAINTENANCE.md).
