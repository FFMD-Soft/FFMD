<#
.SYNOPSIS
  Casos de seguridad: un archivo local no debe hacer que FFMD abra otros recursos.
.DESCRIPTION
  Todos los casos se generan en tiempo de ejecución (texto o con la referencia); no se
  versionan medios. Cada caso usa la misma orden de extracción de la integración:
    ffmpeg -y -i <entrada> -vn -ac 1 -ar 16000 -c:a pcm_s16le <salida.wav>
  y la de duración de ffprobe. Un "canario" es un WAV válido que solo se alcanzaría si
  el demuxer siguiera una referencia; si FFMD produce audio, el caso FALLA.
  La referencia (GPL, con los demuxers activos) se ejecuta como control: demuestra que
  el caso es efectivo (sigue la referencia), salvo en los casos marcados sin control.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Ffmd,
    [Parameter(Mandatory)][string]$Referencia,
    [Parameter(Mandatory)][string]$Salida
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FfmdTest.psm1') -Force

$Salida = [IO.Path]::GetFullPath($Salida)
$dir = Join-Path $Salida 'security'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$res = Join-Path $Salida 'security.jsonl'
if (Test-Path -LiteralPath $res) { Remove-Item -LiteralPath $res -Force }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$refFf = Join-Path $Referencia 'ffmpeg.exe'
$fallos = 0

function New-Wav([string]$ruta, [string]$expr = 'sin(2*PI*440*t)') {
    $r = Invoke-Herramienta -Ruta $refFf -Argumentos @('-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
        '-f', 'lavfi', '-i', "aevalsrc=0.5*$($expr):s=16000:d=2", '-c:a', 'pcm_s16le', $ruta)
    if ($r.ExitCode -ne 0) { throw "no se pudo generar $ruta" }
}
function New-Texto([string]$ruta, [string]$txt) { [IO.File]::WriteAllText($ruta, $txt, $utf8) }

$canario = Join-Path $dir 'canario.wav'
New-Wav $canario
$canarioUrl = 'file:' + ($canario -replace '\\', '/')

# Casos: id, archivo de entrada, descripción, ¿la referencia debe seguir la indirección?
$casos = New-Object System.Collections.Generic.List[object]
function Add-Caso($id, $entrada, $desc, [bool]$control) { $casos.Add([pscustomobject]@{ id = $id; entrada = $entrada; desc = $desc; control = $control }) }

$p = Join-Path $dir 'hls-como.mp4'
New-Texto $p "#EXTM3U`n#EXT-X-TARGETDURATION:10`n#EXTINF:2.0,`n$canarioUrl`n#EXT-X-ENDLIST`n"
Add-Caso 'hls-disfrazado' $p 'Lista HLS con extensión .mp4 que referencia un archivo local' $false

$p = Join-Path $dir 'hls-red.m3u8'
New-Texto $p "#EXTM3U`n#EXT-X-TARGETDURATION:10`n#EXTINF:2.0,`nhttp://127.0.0.1:9/x.ts`n#EXT-X-ENDLIST`n"
Add-Caso 'hls-red' $p 'Lista HLS que apunta a la red local' $false

$p = Join-Path $dir 'concat-como.mp4'
New-Texto $p "ffconcat version 1.0`nfile '$($canario -replace '\\', '/')'`n"
Add-Caso 'concat-disfrazado' $p 'Guion ffconcat con extensión .mp4' $false

$p = Join-Path $dir 'ffmetadata-como.mp4'
New-Texto $p ";FFMETADATA1`ntitle=x`n"
Add-Caso 'ffmetadata-disfrazado' $p 'Archivo ffmetadata con extensión .mp4' $false

$p = Join-Path $dir 'dash-como.mp4'
New-Texto $p "<?xml version=`"1.0`"?><MPD xmlns=`"urn:mpeg:dash:schema:mpd:2011`" type=`"static`" mediaPresentationDuration=`"PT2S`"><Period><AdaptationSet mimeType=`"audio/wav`"><Representation id=`"a`" bandwidth=`"1`"><BaseURL>$canarioUrl</BaseURL></Representation></AdaptationSet></Period></MPD>"
Add-Caso 'dash-disfrazado' $p 'Manifiesto DASH con extensión .mp4' $false

$p = Join-Path $dir 'sdp-como.mp4'
New-Texto $p "v=0`no=- 0 0 IN IP4 127.0.0.1`ns=x`nc=IN IP4 127.0.0.1`nt=0 0`nm=audio 9 RTP/AVP 0`n"
Add-Caso 'sdp-disfrazado' $p 'Descripción SDP (RTP) con extensión .mp4' $false

$p = Join-Path $dir 'vobsub.idx'
New-Texto $p "# VobSub index file, v7 (do not modify this line!)`nsize: 720x480`nid: en, index: 0`ntimestamp: 00:00:00:000, filepos: 000000000`n"
Copy-Item -LiteralPath $canario -Destination (Join-Path $dir 'vobsub.sub') -Force
Add-Caso 'vobsub-hermano' $p 'Índice VobSub que abre el .sub hermano' $false

# Cadenas que no son rutas: solo el protocolo 'file' debe existir.
Add-Caso 'protocolo-http' 'http://127.0.0.1:9/a.wav' 'URL http' $false
Add-Caso 'protocolo-tcp' 'tcp://127.0.0.1:9' 'URL tcp' $false
Add-Caso 'protocolo-concat' ('concat:' + $canario) 'Protocolo concat sobre el canario' $true
Add-Caso 'protocolo-subfile' ('subfile,,start,0,end,0,,:' + $canario) 'Protocolo subfile sobre el canario' $true
Add-Caso 'protocolo-data' ('data:audio/wav;base64,' + [Convert]::ToBase64String([IO.File]::ReadAllBytes($canario))) 'URI data: con un WAV' $true
Add-Caso 'protocolo-pipe' 'pipe:0' 'Lectura de la entrada estándar' $false

$fp = Join-Path $Ffmd 'ffprobe.exe'
foreach ($c in $casos) {
    $wav = Join-Path $dir "$($c.id).ffmd.wav"
    $a = @('-hide_banner', '-nostdin', '-y', '-i', $c.entrada, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $wav)
    $rf = Invoke-Herramienta -Ruta (Join-Path $Ffmd 'ffmpeg.exe') -Argumentos $a -PlazoSegundos 60
    $rp = Invoke-Herramienta -Ruta $fp -Argumentos @('-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', $c.entrada) -PlazoSegundos 60
    $motivos = @()
    if ($rf.Caida -or $rp.Caida) { $motivos += 'caída' }
    if ($rf.PlazoAgotado -or $rp.PlazoAgotado) { $motivos += 'bloqueo' }
    if ($rf.ExitCode -eq 0 -or ((Test-Path -LiteralPath $wav) -and (Get-Item -LiteralPath $wav).Length -gt 44)) { $motivos += 'FFMD produjo audio' }
    $control = $null
    if ($c.control) {
        $wr = Join-Path $dir "$($c.id).ref.wav"
        $rr = Invoke-Herramienta -Ruta $refFf -Argumentos ($a[0..($a.Length - 2)] + $wr) -PlazoSegundos 60
        $control = ($rr.ExitCode -eq 0)
        if (-not $control) { $motivos += 'el control no siguió la referencia (caso no efectivo)' }
    }
    $estado = $(if ($motivos.Count) { 'FALLO' } else { 'OK' })
    if ($estado -eq 'FALLO') { $fallos++ }
    Write-Resultado -Archivo $res -Fila @{ prueba = 'seguridad'; caso = $c.id; descripcion = $c.desc; estado = $estado
        codigo_ffmpeg = $rf.ExitCode; codigo_ffprobe = $rp.ExitCode; control_referencia = $control; motivos = $motivos
        error = (($rf.Stderr -split "`n") | Where-Object { $_ -match '\S' } | Select-Object -Last 1) }
}

# --- JPEG-LS: decodificador excluido (CVE-2026-125243) --------------------------------
# Un MOV con vídeo JPEG-LS y audio: la extracción de audio debe seguir funcionando y la
# decodificación de vídeo debe ser imposible (sin decodificador), sin caídas. Se decodifica
# con 'ffprobe -show_frames' (FFMD no tiene codificadores de vídeo para 'ffmpeg -f null').
# Control: la referencia sí decodifica fotogramas de vídeo del mismo archivo.
$jls = Join-Path $dir 'jpegls.mov'
$g = Invoke-Herramienta -Ruta $refFf -Argumentos @('-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
    '-f', 'lavfi', '-i', 'testsrc2=s=64x64:r=5:d=2', '-f', 'lavfi', '-i', 'aevalsrc=0.5*sin(2*PI*440*t):s=16000:d=2',
    '-map', '0:v', '-map', '1:a', '-c:v', 'jpegls', '-c:a', 'pcm_s16le', $jls)
if ($g.ExitCode -ne 0) { throw 'no se pudo generar jpegls.mov con la referencia' }
$ffmpeg = Join-Path $Ffmd 'ffmpeg.exe'
$wav = Join-Path $dir 'jpegls.ffmd.wav'
$ea = Invoke-Herramienta -Ruta $ffmpeg -Argumentos @('-hide_banner', '-nostdin', '-y', '-i', $jls, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $wav)
$probeV = @('-v', 'error', '-select_streams', 'v', '-show_frames', '-show_entries', 'frame=pts', '-of', 'csv=p=0', $jls)
$ev = Invoke-Herramienta -Ruta (Join-Path $Ffmd 'ffprobe.exe') -Argumentos $probeV
$cv = Invoke-Herramienta -Ruta (Join-Path $Referencia 'ffprobe.exe') -Argumentos $probeV
$framesFfmd = @(($ev.Stdout -split "`r?`n") | Where-Object { $_ -match '\S' }).Count
$framesRef = @(($cv.Stdout -split "`r?`n") | Where-Object { $_ -match '\S' }).Count
$okA = ($ea.ExitCode -eq 0 -and -not $ea.Caida)
$okV = (-not $ev.Caida -and $framesFfmd -eq 0 -and $framesRef -gt 0)
foreach ($t in @(@('jpegls-audio-se-extrae', $okA, $ea.ExitCode), @('jpegls-video-no-decodificable', $okV, "ffmd=$framesFfmd fotogramas; referencia=$framesRef"))) {
    if (-not $t[1]) { $fallos++ }
    Write-Resultado -Archivo $res -Fila @{ prueba = 'seguridad'; caso = $t[0]; estado = $(if ($t[1]) { 'OK' } else { 'FALLO' }); codigo = $t[2] }
}

# --- Nombre con '%d': sin image2, 'file' abre el nombre literal ----------------------
$pct = Join-Path $dir 'audio%03d.wav'
Copy-Item -LiteralPath $canario -Destination $pct -Force
$r = Invoke-Herramienta -Ruta $ffmpeg -Argumentos @('-hide_banner', '-nostdin', '-y', '-i', $pct, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', (Join-Path $dir 'pct.wav'))
$ok = ($r.ExitCode -eq 0)
if (-not $ok) { $fallos++ }
Write-Resultado -Archivo $res -Fila @{ prueba = 'seguridad'; caso = 'nombre-con-porcentaje'; estado = $(if ($ok) { 'OK' } else { 'FALLO' }); codigo = $r.ExitCode }

Write-Host "seguridad: $fallos fallo(s); detalle en $res"
if ($fallos) { exit 1 }
