<#
.SYNOPSIS
  Genera el corpus sintético descrito en manifest.json con el FFmpeg de referencia.
.DESCRIPTION
  No descarga medios ni usa archivos de terceros: todo sale de fuentes lavfi
  deterministas. Los derivados (dañados, Unicode, extensión cambiada, ruta larga) se
  generan con un PRNG con semilla fija. Escribe corpus.sha256 con los hashes obtenidos.
.EXAMPLE
  ./tests/corpus/generate.ps1 -Referencia ./ref/bin -Destino ./work/corpus -Suite rapida
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Referencia,
    [Parameter(Mandatory)][string]$Destino,
    [ValidateSet('rapida', 'completa')][string]$Suite = 'rapida'
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\FfmdTest.psm1') -Force

$ff = Join-Path $Referencia 'ffmpeg.exe'
if (-not (Test-Path -LiteralPath $ff)) { throw "No existe $ff" }
$man = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Destino = [System.IO.Path]::GetFullPath($Destino)
New-Item -ItemType Directory -Force -Path $Destino | Out-Null

function Resolve-Caso([string]$archivo) {
    if ($archivo -eq 'LARGA') {
        # Ruta absoluta > 260 caracteres (exige el prefijo \\?\ en API antiguas; FFmpeg usa rutas anchas).
        $seg = 'directorio-de-prueba-con-nombre-largo-0123456789'
        $p = Join-Path $Destino ('largas\' + (($seg + '\') * 6) + 'archivo-final-con-nombre-largo.flac')
        if ($p.Length -le 260) { throw 'la ruta larga no supera 260 caracteres' }
        return $p
    }
    return Join-Path $Destino ($archivo -replace '/', '\')
}

function New-Directorio([string]$ruta) {
    $d = [System.IO.Path]::GetDirectoryName($ruta)
    [void][System.IO.Directory]::CreateDirectory($d)
}

$incluir = { param($c) $Suite -eq 'completa' -or $c.suite -eq 'rapida' }
$hechos = @{}
$sums = New-Object System.Collections.Generic.List[string]

# Subtítulo SRT auxiliar (solo para el caso con pista de subtítulos).
$srt = Join-Path $Destino '_aux.srt'
[System.IO.File]::WriteAllText($srt, "1`r`n00:00:01,000 --> 00:00:03,000`r`nprueba`r`n", (New-Object System.Text.UTF8Encoding($false)))

foreach ($c in $man.casos) {
    if (-not (& $incluir $c)) { continue }
    $salida = Resolve-Caso $c.archivo
    New-Directorio $salida
    $a = @('-hide_banner', '-nostdin', '-y', '-loglevel', 'error')
    foreach ($e in $c.entradas) { $a += @($man.fuentes.$e) }
    if ($c.PSObject.Properties.Name -contains 'subtitulo' -and $c.subtitulo) { $a += @('-i', $srt) }
    $a += @($c.args)
    $a += @('-fflags', '+bitexact', '-flags:a', '+bitexact', '-map_metadata', '-1', $salida)
    $r = Invoke-Herramienta -Ruta $ff -Argumentos $a -PlazoSegundos 1800
    if ($r.ExitCode -ne 0) { throw "No se pudo generar $($c.id): $($r.Stderr)" }
    $hechos[$c.id] = $salida
    $sums.Add(('{0}  {1}' -f (Get-Sha256 $salida), $c.archivo))
    Write-Host "generado $($c.id)"
}

$rng = $null
foreach ($d in $man.derivados) {
    if (-not (& $incluir $d)) { continue }
    $salida = Resolve-Caso $d.archivo
    New-Directorio $salida
    $origen = $null
    if ($d.de) {
        if (-not $hechos.ContainsKey($d.de)) { Write-Warning "omitido $($d.id): falta $($d.de) en esta suite"; continue }
        $origen = [System.IO.File]::ReadAllBytes($hechos[$d.de])
    }
    switch ($d.operacion) {
        'copiar' { $bytes = $origen }
        'truncar' { $bytes = $origen[0..([int]($origen.Length * $d.fraccion) - 1)] }
        'truncar_bytes' { $bytes = $origen[0..([int]$d.bytes - 1)] }
        'ceros' { $bytes = $origen.Clone(); for ($i = 0; $i -lt $d.bytes; $i++) { $bytes[$d.inicio + $i] = 0 } }
        'corromper' {
            $bytes = $origen.Clone(); $rng = New-Object System.Random([int]$d.semilla)
            $n = [int]($bytes.Length * $d.proporcion)
            # Se conservan los primeros 64 bytes para que el demuxer se identifique y llegue al decodificador.
            for ($i = 0; $i -lt $n; $i++) { $bytes[$rng.Next(64, $bytes.Length)] = [byte]$rng.Next(0, 256) }
        }
        'vacio' { $bytes = [byte[]]@() }
        'aleatorio' { $bytes = New-Object byte[] ([int]$d.bytes); (New-Object System.Random([int]$d.semilla)).NextBytes($bytes) }
        default { throw "operación desconocida: $($d.operacion)" }
    }
    [System.IO.File]::WriteAllBytes($salida, [byte[]]$bytes)
    $hechos[$d.id] = $salida
    $rel = if ($d.archivo -eq 'LARGA') { 'LARGA' } else { $d.archivo }
    $sums.Add(('{0}  {1}' -f (Get-Sha256 $salida), $rel))
    Write-Host "derivado $($d.id)"
}

$mapa = @{}
foreach ($k in $hechos.Keys) { $mapa[$k] = $hechos[$k] }
[System.IO.File]::WriteAllText((Join-Path $Destino 'corpus.json'), ($mapa | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
[System.IO.File]::WriteAllLines((Join-Path $Destino 'corpus.sha256'), $sums, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "corpus: $($hechos.Count) archivos en $Destino"
