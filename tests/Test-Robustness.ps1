<#
.SYNOPSIS
  Robustez: decodificación COMPLETA (audio y vídeo) de todo el corpus con FFMD.
.DESCRIPTION
  avformat_find_stream_info decodifica vídeo incluso con -vn, así que los
  decodificadores de vídeo forman parte de la superficie alcanzable. FFMD no tiene
  codificadores salvo pcm_s16le (ni wrapped_avframe), así que 'ffmpeg -f null -' no
  decodificaría vídeo: la decodificación completa de TODOS los flujos se hace con
  'ffprobe -show_frames'. Además se ejecutan -show_packets y la extracción real. Se exige:
  sin códigos de excepción de Windows y sin superar el plazo. El código de salida no
  se evalúa (los archivos dañados pueden fallar legítimamente).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Ffmd,
    [Parameter(Mandatory)][string]$Corpus,
    [Parameter(Mandatory)][string]$Salida,
    [int]$PlazoSegundos = 300
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FfmdTest.psm1') -Force
New-Item -ItemType Directory -Force -Path $Salida | Out-Null
$res = Join-Path $Salida 'robustness.jsonl'
if (Test-Path -LiteralPath $res) { Remove-Item -LiteralPath $res -Force }
$mapa = Get-Content -LiteralPath (Join-Path $Corpus 'corpus.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$ff = Join-Path $Ffmd 'ffmpeg.exe'; $fp = Join-Path $Ffmd 'ffprobe.exe'
$fallos = 0
foreach ($p in $mapa.PSObject.Properties) {
    $ordenes = @(
        @($fp, @('-v', 'error', '-show_frames', '-show_entries', 'frame=media_type,pts', '-of', 'csv', $p.Value)),
        @($fp, @('-v', 'error', '-show_format', '-show_streams', '-show_packets', '-of', 'json', $p.Value)),
        @($ff, @('-hide_banner', '-nostdin', '-y', '-i', $p.Value, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', (Join-Path $Salida 'robustez.wav')))
    )
    foreach ($o in $ordenes) {
        $r = Invoke-Herramienta -Ruta $o[0] -Argumentos $o[1] -PlazoSegundos $PlazoSegundos
        $ok = -not $r.Caida -and -not $r.PlazoAgotado
        if (-not $ok) { $fallos++ }
        Write-Resultado -Archivo $res -Fila @{ prueba = 'robustez'; caso = $p.Name; orden = ([IO.Path]::GetFileName($o[0]) + ' ' + ((@($o[1]) | Where-Object { $_ -like '-*' }) -join ' '))
            estado = $(if ($ok) { 'OK' } else { 'FALLO' }); codigo = $r.ExitCode; caida = $r.Caida; plazo = $r.PlazoAgotado; ms = $r.TiempoMs }
    }
}
Write-Host "robustez: $fallos fallo(s); detalle en $res"
if ($fallos) { exit 1 }
