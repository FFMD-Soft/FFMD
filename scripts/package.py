#!/usr/bin/env python3
"""Empaquetado determinista de FFMD (solo biblioteca estándar de Python 3.9+).

Subórdenes:
  binaries <out> <release>   ZIP de binarios + BUILD-INFO.json + SHA256SUMS
  source   <out> <release>   tarball de código fuente correspondiente (LGPL-2.1 §6)
  sbom     <out> <release>   SBOM SPDX 2.3 en JSON

<out>      directorio de salida de build.sh (ffmpeg.exe, ffprobe.exe, build-meta/)
<release>  identificador de la release, p. ej. 9.1-ffmd.1 (sin la 'v' del tag)

Determinismo: entradas ordenadas, fecha fija = SOURCE_DATE_EPOCH del lock,
permisos y propietario fijos, sin campos extra dependientes del host.
Ejecutar siempre con 'python3 -I' (sin site-packages ni variables PYTHON*).
"""
import hashlib
import io
import json
import lzma
import os
import subprocess
import sys
import tarfile
import time
import zipfile

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCK = json.load(open(os.path.join(RAIZ, 'versions.lock.json'), encoding='utf-8'))
SDE = int(LOCK['reproducibilidad']['SOURCE_DATE_EPOCH'])
FF = LOCK['ffmpeg']['version']


def die(msg):
    sys.exit('ERROR: ' + msg)


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()


def leer(path, defecto=None):
    if not os.path.exists(path):
        if defecto is None:
            die('falta ' + path)
        return defecto
    return open(path, encoding='utf-8', errors='replace').read()


def nombre_base(release):
    if not release.startswith(FF + '-ffmd.'):
        die(f'la release {release!r} no corresponde a FFmpeg {FF} (formato {FF}-ffmd.N)')
    return f'ffmd-ffmpeg-{release}'


def build_info(out, release):
    meta = os.path.join(out, 'build-meta')
    salidas = {n: sha256(os.path.join(out, n)) for n in ('ffmpeg.exe', 'ffprobe.exe')}
    entradas = {}
    for line in leer(os.path.join(meta, 'inputs.sha256')).splitlines():
        h, n = line.split(None, 1)
        entradas[n.lstrip('*')] = h
    if entradas.get(os.path.basename(LOCK['ffmpeg']['tarball'])) != LOCK['ffmpeg']['sha256']:
        die('el SHA-256 de la fuente de FFmpeg compilada no es el del lock')
    if entradas.get(os.path.basename(LOCK['zlib']['tarball'])) != LOCK['zlib']['sha256']:
        die('el SHA-256 de la fuente de zlib compilada no es el del lock')
    licencia = [l for l in leer(os.path.join(meta, 'configure.out')).splitlines() if l.startswith('License: ')]
    env = os.environ
    return {
        'schema': 1,
        'proyecto': 'ffmd-ffmpeg-build',
        'release': release,
        'perfil': leer(os.path.join(meta, 'profile.txt')).strip(),
        'licencia_configure': licencia[-1][len('License: '):] if licencia else None,
        'ffmpeg': {k: LOCK['ffmpeg'][k] for k in ('version', 'tag', 'commit', 'sha256', 'pgp_huella')},
        'zlib': {k: LOCK['zlib'][k] for k in ('version', 'sha256', 'pgp_huella')},
        'configure': leer(os.path.join(meta, 'configure-args.txt')).splitlines(),
        'toolchain': {
            'imagen_base': LOCK['toolchain']['imagen_base'],
            'snapshot_debian': LOCK['toolchain']['snapshot_debian'],
            'compilador': leer(os.path.join(meta, 'compiler.txt')).strip(),
            'paquetes': leer(os.path.join(meta, 'toolchain-versions.txt')).splitlines(),
        },
        'SOURCE_DATE_EPOCH': SDE,
        'entradas_sha256': entradas,
        'salidas_sha256': salidas,
        'reproducibilidad': env.get('FFMD_REPRO', 'no comprobada en esta ejecución'),
        'ci': {
            'repositorio': env.get('GITHUB_REPOSITORY'),
            'commit': env.get('GITHUB_SHA'),
            'ref': env.get('GITHUB_REF'),
            'ejecucion': (f"{env['GITHUB_SERVER_URL']}/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}"
                          if env.get('GITHUB_RUN_ID') else None),
        },
    }


def zip_add(z, arcname, data, ejecutable=False):
    zi = zipfile.ZipInfo(arcname, date_time=time.gmtime(max(SDE, 315532800))[:6])
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.create_system = 3  # Unix: permisos fijos en external_attr
    zi.external_attr = ((0o100755 if ejecutable else 0o100644) & 0xFFFF) << 16
    z.writestr(zi, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)


def notice(release):
    return leer(os.path.join(RAIZ, 'NOTICE.md')).replace('{{RELEASE}}', release)


def cmd_binaries(out, release):
    base = nombre_base(release)
    info = build_info(out, release)
    if info['licencia_configure'] != 'LGPL version 2.1 or later':
        die('configure no declaró LGPL 2.1 o posterior: ' + str(info['licencia_configure']))
    info_json = (json.dumps(info, ensure_ascii=False, indent=2, sort_keys=True) + '\n').encode()
    meta = os.path.join(out, 'build-meta')
    ficheros = {
        'bin/ffmpeg.exe': (open(os.path.join(out, 'ffmpeg.exe'), 'rb').read(), True),
        'bin/ffprobe.exe': (open(os.path.join(out, 'ffprobe.exe'), 'rb').read(), True),
        'BUILD-INFO.json': (info_json, False),
        'NOTICE.md': (notice(release).encode(), False),
        'SOURCE.txt': ((f'Código fuente correspondiente: {base}-src.tar.xz, publicado en la misma release.\n'
                        f'FFmpeg {FF} (tag {LOCK["ffmpeg"]["tag"]}, commit {LOCK["ffmpeg"]["commit"]}).\n').encode(), False),
    }
    for n in sorted(os.listdir(os.path.join(RAIZ, 'licenses'))):
        ficheros['licenses/' + n] = (open(os.path.join(RAIZ, 'licenses', n), 'rb').read(), False)
    tc = os.path.join(meta, 'toolchain-copyright')
    if not os.path.isdir(tc) or not os.listdir(tc):
        die('faltan los avisos de la toolchain (build-meta/toolchain-copyright)')
    for n in sorted(os.listdir(tc)):
        ficheros['licenses/toolchain/' + n] = (open(os.path.join(tc, n), 'rb').read(), False)
    sums = ''.join(f'{hashlib.sha256(d).hexdigest()}  {n}\n' for n, (d, _) in sorted(ficheros.items()))
    ficheros['SHA256SUMS'] = (sums.encode(), False)

    zpath = os.path.join(out, f'{base}-win64.zip')
    with zipfile.ZipFile(zpath, 'w') as z:
        for n in sorted(ficheros):
            d, x = ficheros[n]
            zip_add(z, f'{base}-win64/{n}', d, x)
    open(os.path.join(out, 'BUILD-INFO.json'), 'wb').write(info_json)
    print(zpath)


def archivos_repo():
    """Archivos versionados del repositorio (nunca archivos sueltos del directorio)."""
    r = subprocess.run(['git', '-C', RAIZ, 'ls-files', '-z'], capture_output=True)
    if r.returncode:
        die('git ls-files falló: el tarball fuente debe generarse desde un clon del repositorio')
    return sorted(p for p in r.stdout.decode().split('\0') if p)


def tar_add(t, arcname, data, modo=0o644):
    ti = tarfile.TarInfo(arcname)
    ti.size, ti.mtime, ti.mode = len(data), SDE, modo
    ti.uid = ti.gid = 0
    ti.uname = ti.gname = ''
    t.addfile(ti, io.BytesIO(data))


def cmd_source(out, release, src='src'):
    base = nombre_base(release) + '-src'
    ent = {}
    for comp in ('ffmpeg', 'zlib'):
        n = os.path.basename(LOCK[comp]['tarball'])
        p = os.path.join(src, n)
        if sha256(p) != LOCK[comp]['sha256']:
            die(f'{n}: SHA-256 distinto del lock')
        ent['upstream/' + n] = open(p, 'rb').read()
        ent['upstream/' + n + '.asc'] = open(p + '.asc', 'rb').read()
    for p in archivos_repo():
        ent['ffmd-ffmpeg-build/' + p] = open(os.path.join(RAIZ, p), 'rb').read()
    bi = os.path.join(out, 'BUILD-INFO.json')
    if os.path.exists(bi):
        ent['BUILD-INFO.json'] = open(bi, 'rb').read()
    ent['LEEME.txt'] = (
        f'Código fuente correspondiente de {nombre_base(release)}.\n'
        'upstream/: tarballs originales de FFmpeg (LGPL-2.1-or-later) y zlib (Zlib), con sus firmas.\n'
        'ffmd-ffmpeg-build/: scripts, perfiles, Dockerfile, lock y claves usados para compilar\n'
        '  (código propio bajo MIT, ver ffmd-ffmpeg-build/LICENSE; FFmpeg y zlib conservan sus licencias).\n'
        'Reconstrucción: ffmd-ffmpeg-build/README.md, sección "Reconstruir desde el código fuente".\n').encode()
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w', format=tarfile.PAX_FORMAT) as t:
        for n in sorted(ent):
            modo = 0o755 if n.endswith('.sh') or n.endswith('.py') else 0o644
            tar_add(t, f'{base}/{n}', ent[n], modo)
    tpath = os.path.join(out, base + '.tar.xz')
    with open(tpath, 'wb') as f:
        f.write(lzma.compress(buf.getvalue(), format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC64, preset=9))
    print(tpath)


# Cada componente enlazado conserva su licencia; la expresión del ejecutable las reúne.
LIC_EXE = ('LGPL-2.1-or-later AND Zlib AND GPL-3.0-or-later WITH GCC-exception-3.1'
           ' AND LicenseRef-mingw-w64-runtime')
LIC_MINGW = {'licenseId': 'LicenseRef-mingw-w64-runtime', 'name': 'mingw-w64 runtime (permisivas por archivo)',
             'extractedText': 'Licencias permisivas por archivo (Zope Public License 2.1, dominio público y otras), '
                              'según los archivos copyright de Debian incluidos en licenses/toolchain/ del ZIP.'}


def cmd_sbom(out, release):
    base = nombre_base(release)
    ts = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(SDE))
    pk = []

    def paquete(spdxid, nombre, version, lic, sha=None, url=None, nota=None):
        p = {'SPDXID': spdxid, 'name': nombre, 'versionInfo': version, 'downloadLocation': url or 'NOASSERTION',
             'licenseConcluded': lic, 'licenseDeclared': lic, 'copyrightText': 'NOASSERTION', 'filesAnalyzed': False}
        if sha:
            p['checksums'] = [{'algorithm': 'SHA256', 'checksumValue': sha}]
        if nota:
            p['comment'] = nota
        pk.append(p)

    paquete('SPDXRef-ffmd', base, release, LIC_EXE,
            nota='Binarios ffmpeg.exe y ffprobe.exe para Windows x64, compilados estáticamente.')
    paquete('SPDXRef-ffmpeg', 'FFmpeg', FF, 'LGPL-2.1-or-later', LOCK['ffmpeg']['sha256'], LOCK['ffmpeg']['tarball'])
    paquete('SPDXRef-zlib', 'zlib', LOCK['zlib']['version'], 'Zlib', LOCK['zlib']['sha256'], LOCK['zlib']['tarball'])
    paquete('SPDXRef-libgcc', 'libgcc (gcc-mingw-w64)', LOCK['toolchain']['paquetes']['gcc-mingw-w64-x86-64-win32'],
            'GPL-3.0-or-later WITH GCC-exception-3.1', nota='Enlazada estáticamente (-static-libgcc).')
    paquete('SPDXRef-mingw-crt', 'mingw-w64 CRT', LOCK['toolchain']['paquetes']['mingw-w64-x86-64-dev'],
            'LicenseRef-mingw-w64-runtime', nota='Licencias permisivas por archivo; ver licenses/toolchain/ del ZIP.')
    for n in ('ffmpeg.exe', 'ffprobe.exe'):
        p = os.path.join(out, n)
        pk.append({'SPDXID': 'SPDXRef-' + n.replace('.', '-'), 'name': n, 'versionInfo': release,
                   'downloadLocation': 'NOASSERTION', 'licenseConcluded': LIC_EXE,
                   'licenseDeclared': LIC_EXE, 'copyrightText': 'NOASSERTION', 'filesAnalyzed': False,
                   'checksums': [{'algorithm': 'SHA256', 'checksumValue': sha256(p)}]})
    rel = [{'spdxElementId': 'SPDXRef-DOCUMENT', 'relationshipType': 'DESCRIBES', 'relatedSpdxElement': 'SPDXRef-ffmd'}]
    for b in ('SPDXRef-ffmpeg-exe', 'SPDXRef-ffprobe-exe'):
        rel.append({'spdxElementId': 'SPDXRef-ffmd', 'relationshipType': 'CONTAINS', 'relatedSpdxElement': b})
        for s in ('SPDXRef-ffmpeg', 'SPDXRef-zlib', 'SPDXRef-libgcc', 'SPDXRef-mingw-crt'):
            rel.append({'spdxElementId': b, 'relationshipType': 'STATIC_LINK', 'relatedSpdxElement': s})
    doc = {
        'spdxVersion': 'SPDX-2.3', 'dataLicense': 'CC0-1.0', 'SPDXID': 'SPDXRef-DOCUMENT',
        'name': base, 'documentNamespace': f'https://spdx.org/spdxdocs/{base}-{LOCK["ffmpeg"]["sha256"][:16]}',
        'creationInfo': {'created': ts, 'creators': ['Tool: ffmd-ffmpeg-build/scripts/package.py']},
        'packages': pk, 'relationships': rel, 'hasExtractedLicensingInfos': [LIC_MINGW],
    }
    spath = os.path.join(out, f'{base}.spdx.json')
    open(spath, 'w', encoding='utf-8', newline='\n').write(json.dumps(doc, indent=2, sort_keys=True) + '\n')
    print(spath)


def main(argv):
    if len(argv) < 3 or argv[0] not in ('binaries', 'source', 'sbom'):
        die(__doc__)
    cmd, out, release = argv[0], argv[1], argv[2]
    {'binaries': cmd_binaries, 'source': cmd_source, 'sbom': cmd_sbom}[cmd](out, release)


if __name__ == '__main__':
    main(sys.argv[1:])
