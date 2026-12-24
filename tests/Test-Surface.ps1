<#
.SYNOPSIS
  Comprueba la superficie real de los binarios de FFMD frente al perfil de producción.
.DESCRIPTION
  Sin medios: consulta -buildconf, -protocols, -encoders, -muxers, -filters,
  -demuxers, -decoders y -bsfs y la tabla de importaciones PE. El perfil
  (config/production.args) es la única fuente de los valores esperados.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Ffmd, [Parameter(Mandatory)][string]$Salida)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FfmdTest.psm1') -Force

$raiz = Split-Path -Parent $PSScriptRoot
$perfil = @(Get-PerfilArgs (Join-Path $raiz 'config\production.args'))
function Get-Lista([string]$prefijo) {
    @($perfil | Where-Object { $_.StartsWith($prefijo) } | ForEach-Object { $_.Substring($prefijo.Length) -split ',' } | Sort-Object -Unique)
}
$esperado = @{
    encoders  = Get-Lista '--enable-encoder='
    muxers    = Get-Lista '--enable-muxer='
    protocols = Get-Lista '--enable-protocol='
    filters   = @((Get-Lista '--enable-filter=') + @('abuffer', 'abuffersink', 'buffer', 'buffersink') | Sort-Object -Unique)
}
$sinDemuxers = Get-Lista '--disable-demuxer='
$sinDecoders = Get-Lista '--disable-decoder='
$sinBsfs = Get-Lista '--disable-bsf='

New-Item -ItemType Directory -Force -Path $Salida | Out-Null
$res = Join-Path $Salida 'surface.jsonl'
if (Test-Path -LiteralPath $res) { Remove-Item -LiteralPath $res -Force }
$ff = Join-Path $Ffmd 'ffmpeg.exe'; $fp = Join-Path $Ffmd 'ffprobe.exe'
$fallos = 0
function Add-Fila([string]$caso, [bool]$ok, [string]$detalle) {
    $script:fallos += [int](-not $ok)
    Write-Resultado -Archivo $res -Fila @{ prueba = 'superficie'; caso = $caso; estado = $(if ($ok) { 'OK' } else { 'FALLO' }); detalle = $detalle }
}

function Get-Nombres([string]$opcion) {
    # Formato: líneas de cabecera, ' ------', y luego ' FLAGS nombre descripción'.
    $o = (Invoke-Herramienta -Ruta $ff -Argumentos @('-hide_banner', $opcion)).Stdout -split "`r?`n"
    $tras = $false; $n = @()
    foreach ($l in $o) {
        if ($l -match '^\s*-{2,}\s*$') { $tras = $true; continue }
        if ($opcion -eq '-protocols') {
            if ($l -match '^\s*(Input|Output):\s*$') { $tras = $true; continue }
            if ($tras -and $l -match '^\s+(\w+)\s*$') { $n += $Matches[1] }
            continue
        }
        if ($opcion -eq '-bsfs') { if ($l -match '^(\w+)\s*$') { $n += $Matches[1] }; continue }
        if ($tras -and $l -match '^\s*\S+\s+([\w,]+)\s') { $n += ($Matches[1] -split ',') }
    }
    @($n | Sort-Object -Unique)
}

foreach ($b in $ff, $fp) {
    $v = Invoke-Herramienta -Ruta $b -Argumentos @('-hide_banner', '-buildconf')
    Add-Fila "$([IO.Path]::GetFileName($b)) arranca" ($v.ExitCode -eq 0 -and -not $v.Caida) "código $($v.ExitCode)"
    $l = Invoke-Herramienta -Ruta $b -Argumentos @('-hide_banner', '-L')
    Add-Fila "$([IO.Path]::GetFileName($b)) licencia LGPL" ($l.Stdout -match 'GNU Lesser General Public' -and $l.Stdout -notmatch 'GNU General Public License as published') ''
    foreach ($prohibida in '--enable-gpl\b', '--enable-version3\b', '--enable-nonfree\b', '--enable-lib[a-z0-9_]+', '--enable-network\b') {
        Add-Fila "$([IO.Path]::GetFileName($b)) buildconf sin $prohibida" ($v.Stdout -notmatch $prohibida) ''
    }
    $imp = Get-ImportacionesPe $b
    $permitidas = '^(kernel32|user32|advapi32|bcrypt|msvcrt|ucrtbase|api-ms-win-crt-[a-z0-9-]+|shell32|ole32|shlwapi|psapi|ntdll)\.dll$'
    $ajenas = @($imp | Where-Object { $_ -notmatch $permitidas })
    Add-Fila "$([IO.Path]::GetFileName($b)) solo importa DLL del sistema" ($ajenas.Count -eq 0) ("importa: " + ($imp -join ' '))
}

foreach ($tipo in 'encoders', 'muxers', 'protocols', 'filters') {
    $real = Get-Nombres "-$tipo"
    $ok = ((Compare-Object $real $esperado[$tipo]) -eq $null)
    Add-Fila "$tipo exactos" $ok ("real: " + ($real -join ',') + ' | esperado: ' + ($esperado[$tipo] -join ','))
}
$ver = (Invoke-Herramienta -Ruta $ff -Argumentos @('-hide_banner', '-version')).Stdout
Add-Fila 'sin libswscale (D1)' ($ver -notmatch 'libswscale') ''
Add-Fila 'sin libavdevice' ($ver -notmatch 'libavdevice') ''
$dem = Get-Nombres '-demuxers'; $dec = Get-Nombres '-decoders'; $bsf = Get-Nombres '-bsfs'
foreach ($d in $sinDemuxers) { Add-Fila "demuxer $d ausente" ($dem -notcontains $d) '' }
foreach ($d in $sinDecoders) { Add-Fila "decoder $d ausente" ($dec -notcontains $d) '' }
foreach ($d in $sinBsfs) { Add-Fila "bsf $d ausente" ($bsf -notcontains $d) '' }
Add-Fila 'cantidad de demuxers razonable' ($dem.Count -ge 300) "$($dem.Count)"
Add-Fila 'cantidad de decoders razonable' ($dec.Count -ge 450) "$($dec.Count)"
foreach ($imprescindible in 'mov', 'matroska', 'avi', 'asf', 'wav', 'mp3', 'aac', 'flac', 'ogg', 'mpegts', 'mpegps') {
    Add-Fila "demuxer $imprescindible presente" ($dem -contains $imprescindible) ''
}
foreach ($imprescindible in 'aac', 'mp3float', 'opus', 'vorbis', 'flac', 'ac3', 'eac3', 'dca', 'truehd', 'alac', 'wmav2', 'amrnb', 'pcm_s16le', 'h264', 'hevc', 'mjpeg') {
    Add-Fila "decoder $imprescindible presente" ($dec -contains $imprescindible) ''
}
Write-Host "superficie: $fallos fallo(s); detalle en $res"
if ($fallos) { exit 1 }
