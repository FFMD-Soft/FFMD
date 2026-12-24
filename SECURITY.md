# Política de seguridad

## Versiones con soporte

Solo recibe correcciones la **última release** publicada. Cada release declara su
versión de FFmpeg en `BUILD-INFO.json`.

## Notificar una vulnerabilidad

- **De este proyecto** (scripts, perfiles, workflows, verificación de la cadena de
  suministro o empaquetado): use *Security → Report a vulnerability* (aviso privado de
  GitHub) en este repositorio. No abra un issue público.
- **De FFmpeg o de zlib**: notifíquela a sus proyectos (consulte
  `https://ffmpeg.org/security.html` y `https://zlib.net/`). Si afecta a una release
  de FFMD, avísenos también por la vía privada anterior.

Respuesta orientativa: acuse en 7 días. Las vulnerabilidades de FFmpeg que afecten al
perfil de producción se valoran con el método de [docs/G1-SEGURIDAD.md](docs/G1-SEGURIDAD.md).

## Qué se considera mitigado

Un CVE solo se declara mitigado si se cumple una de estas condiciones:
- la corrección está presente en el código compilado;
- el código vulnerable no forma parte del binario, comprobado tras compilar.

La alcanzabilidad depende de las opciones que pase el consumidor. Por eso las
entradas `COMPILADO_NO_ALCANZABLE` **no** son mitigaciones generales.

## Verificación de las fuentes y sus límites

| Fuente | Control vinculante | Firma PGP | Limitación |
|---|---|---|---|
| FFmpeg 9.1 | SHA-256 y tamaño fijados en `versions.lock.json` | RSA 2048 (clave de 2011, sin caducidad), huella `FCF986EA15E6E293A5644F10B4322F04D67658D8`; `VALIDSIG` exigido con la huella exacta | RSA 2048 está por debajo de las recomendaciones actuales para claves nuevas; se acepta porque es la clave oficial y el SHA-256 está fijado de forma independiente |
| zlib 1.4 | SHA-256 y tamaño fijados en `versions.lock.json` | **DSA 1024 con firma SHA-1** (clave de 2001), huella `5ED46A6721D365587791E2AA783FCD8E58BCAFBA`, confirmada por tres canales | DSA 1024 y SHA-1 son **débiles**: la firma por sí sola no protege frente a un atacante con recursos. Por eso **la verificación vinculante es el SHA-256**, que se fijó contrastándolo con el publicado en zlib.net y en la release de GitHub. La firma se conserva como comprobación complementaria |

`fetch-and-verify.sh` comprueba primero el tamaño y el SHA-256, y solo después la firma. Exige `VALIDSIG` con la huella primaria fijada; un llavero con otras claves no sirve. Cualquier fallo aborta.

Si una versión futura de GnuPG dejara de aceptar firmas SHA-1, la verificación de zlib fallaría. En ese caso no se debe desactivar la comprobación: hay que documentarlo y depender solo del SHA-256 fijado, con una PR revisada.
