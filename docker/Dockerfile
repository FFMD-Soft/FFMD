# Imagen de compilación cruzada de FFMD (solo toolchain; los scripts y las fuentes se
# montan al ejecutar, así la imagen no cambia cuando cambian los scripts).
#
# Reproducibilidad:
#   - imagen base fijada por digest (versions.lock.json: toolchain.imagen_base);
#   - APT congelado en una marca de tiempo de snapshot.debian.org;
#   - cada paquete instalado con versión exacta; el volcado de dpkg-query va a BUILD-INFO.
# La integridad de APT la dan las firmas del archivo de Debian (keyring de la imagen),
# por eso basta HTTP; check-valid-until=no solo por la antigüedad de la marca temporal.
#
# Construcción:  docker build -t ffmd-build -f docker/Dockerfile docker
# Ejecución:     ver README.md (siempre con --network=none).

FROM docker.io/library/debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

ARG SNAPSHOT=20261219T223927Z
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC LC_ALL=C

RUN set -eu; \
    rm -f /etc/apt/sources.list /etc/apt/sources.list.d/*; \
    printf 'Types: deb\nURIs: http://snapshot.debian.org/archive/debian/%s/\nSuites: trixie trixie-updates\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\nCheck-Valid-Until: no\n\nTypes: deb\nURIs: http://snapshot.debian.org/archive/debian-security/%s/\nSuites: trixie-security\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\nCheck-Valid-Until: no\n' \
        "$SNAPSHOT" "$SNAPSHOT" > /etc/apt/sources.list.d/snapshot.sources; \
    apt-get -o Acquire::Retries=5 update; \
    apt-get install -y --no-install-recommends \
        gcc-mingw-w64-x86-64-win32=14.2.0-19+27+b1 \
        gcc-mingw-w64-x86-64-win32-runtime=14.2.0-19+27+b1 \
        gcc-mingw-w64-base=14.2.0-19+27+b1 \
        binutils-mingw-w64-x86-64=2.44-3+12+b1 \
        mingw-w64-x86-64-dev=12.0.0-5 \
        mingw-w64-common=12.0.0-5 \
        nasm=2.16.03-1 \
        make=4.4.1-2 \
        pkgconf=1.8.1-4 \
        xz-utils=5.8.1-1+deb13u2; \
    dpkg-query -W -f='${Package}=${Version}\n' | sort > /toolchain-versions.txt; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/*

# Usuario sin privilegios para compilar.
RUN useradd --create-home --uid 1000 ffmd && mkdir -p /build && chmod 1777 /build
USER ffmd
WORKDIR /build
