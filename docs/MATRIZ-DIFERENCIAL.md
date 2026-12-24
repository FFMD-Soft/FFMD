# Matriz diferencial: FFMD 9.1 (LGPL) frente a la referencia 8.1.2 (GPL)

La referencia es gyan.dev 8.1.2 essentials, verificada por SHA-256 en
[`tests/reference.lock.json`](../tests/reference.lock.json). Se usa solo como comparador
y para generar el corpus; **nunca se redistribuye**.

## 1. Diferencias de superficie esperadas (inventario estático de configure)

Con los demuxers y decodificadores del perfil de producción, FFMD estima 356 demuxers y 521 decodificadores. La referencia tiene 374 y 545.

| Ausente en FFMD | Motivo | Equivalente en FFMD |
|---|---|---|
| Decodificadores `libopus`, `libvorbis`, `libspeex`, `libgsm`, `libgsm_ms`, `libopencore_amrnb`, `libopencore_amrwb` | Bibliotecas externas (sin `--enable-lib*`) | Nativos `opus`, `vorbis`, `speex`, `gsm`, `gsm_ms`, `amrnb`, `amrwb` |
| Decodificador `sonic` | Eliminado de FFmpeg en 9.0 | — (formato experimental) |
| Decodificadores `v308`, `v408`, `v410` | Eliminados en 9.x | — (vídeo sin audio) |
| Decodificador `jpegls` | Exclusión de seguridad (G1 §3) | — (vídeo; el audio del mismo archivo se extrae) |
| libswscale y filtro `scale` | Exclusión de seguridad (D1, G1 §3) | — (sin conversión ni escalado de vídeo; no afecta a la extracción de audio ni a ffprobe) |
| Decodificadores hardware (cuvid, qsv, d3d…) | `--disable-hwaccels` | Decodificadores de software |
| Demuxer `asf_o` | Eliminado en 9.1 | `asf` |
| Demuxers de endurecimiento (17) | G1 §3 | — |
| Demuxers `libgme`, `libopenmpt` | Bibliotecas externas | — (música de módulos y consolas) |
| Dispositivos (`dshow`, `gdigrab`, `lavfi`, `openal`, `vfwcap`) | `--disable-avdevice` | — |

Componentes nuevos, presentes solo en FFMD:
- Decodificadores `adpcm_ima_citrix`, `adpcm_rhetorex`, `imm6`, `pcm_dvda`, `rw2` y `webp_anim`.
- Demuxers `astc`, `jpeg_mpf`, `ktx`, `mvr`, `rw2_pipe` y `webp_anim`.

## 2. Pruebas y criterios

| Prueba | Script | Criterio |
|---|---|---|
| Superficie | `Test-Surface.ps1` | Licencia LGPL; sin `gpl`, `version3`, `nonfree`, `lib*` ni `network`. Encoders, muxers, protocolos y filtros exactamente los del perfil. Exclusiones ausentes. Importa solo DLL del sistema. |
| Diferencial | `Test-Differential.ps1` | WAV PCM s16 a 16 kHz mono. Sin pérdida: PCM idéntico o SNR ≥ 90 dB. Con pérdida: SNR ≥ 60 dB o ≤ 2 LSB. Muestras dentro de la tolerancia del caso. Duración de ffprobe con ±50 ms o ±0,5 %. Mismos tipos de flujo. |
| Seguridad | `Test-Security.ps1` | HLS, DASH, concat, ffmetadata y SDP disfrazados de `.mp4`, y VobSub con su `.sub` hermano: FFMD no produce audio. Los protocolos `http`, `tcp`, `concat`, `subfile`, `data` y `pipe` son rechazados (con la referencia como control). En un MOV con vídeo JPEG-LS, el audio se extrae y el vídeo no se decodifica. Un nombre con `%03d` se abre literalmente. |
| Robustez | `Test-Robustness.ps1` | Decodificación completa de todos los flujos con `ffprobe -show_frames`, `ffprobe -show_packets` y la extracción real, sobre todo el corpus, incluidos los dañados: nunca 0xC0000005, 0xC0000409, 0xC00000FD… ni bloqueo. (`ffmpeg -f null -` no sirve: FFMD no tiene codificadores de vídeo.) |
| Cancelación | `Test-Cancellation.ps1` | Terminar el árbol: salida en ≤ 5 s, sin descendientes vivos, salida no bloqueada y reintento correcto. La salida ordenada con `q` deja un WAV válido. |
| Rendimiento | `largo-60min-aac` | Informativo hasta 1,2 ×; bloqueante si supera 2 × la referencia. |

## 3. Corpus (`tests/corpus/manifest.json`)

El corpus es sintético, sin medios versionados. Hay dos suites: **rápida** (CI) y **completa** (release).

| Grupo | Casos |
|---|---|
| Contenedores comunes | MP4, M4A, M4V, MOV, MKV, WebM, AVI, WMV/ASF, FLV, TS, M2TS, MPG/VOB, MXF |
| Audio suelto | WAV (s16, s24 a 96 kHz, s32, f32 5.1, u8, A-law, µ-law), W64, MP3 (VBR con Xing y CBR sin Xing), AAC ADTS, FLAC, Ogg Vorbis, Opus, OGA, WMA |
| Formatos raros | TTA, WavPack, MP2, AC-3, E-AC-3, DTS, TrueHD, AMR-NB, 3GP, AU, AIFF, CAF, MKA, Speex, Nellymoser, ADPCM (MS, SWF, ADX), NUT, VOC, SBC, DFPWM, G.722, GSM-MS, RealAudio 14.4 |
| Multicanal | 5.1 en FLAC, AC-3, E-AC-3, DTS, TrueHD y WAV f32; la mezcla a mono la hace libswresample |
| Varias pistas | MP4 con 2 pistas de audio (idiomas); MKV con 2 pistas de audio y subtítulos |
| Sin audio | MP4 H.264 y MKV MJPEG solo con vídeo (la extracción debe fallar en ambos) |
| Rutas | Unicode (latín, griego, árabe, devanagari, CJK y emoji fuera del BMP), espacios, apóstrofos, paréntesis, ruta de más de 260 caracteres, extensión que no corresponde |
| Duración | 0,5 s; 60 min (rendimiento); 3 h (cancelación) |
| Dañados | Truncados (50 % y 1 KiB), con bytes alterados por un PRNG con semilla, cabecera a ceros, archivo vacío y basura aleatoria |

## 4. Resolución de diferencias

Una fila `DIFERENCIA` no bloquea automáticamente, pero exige una entrada en la tabla siguiente antes de declarar apta la release:

| Caso | Diferencia | Causa | Decisión |
|---|---|---|---|
| — | (sin ejecuciones todavía) | | |

La ejecución está **pendiente de la primera compilación autorizada**.
