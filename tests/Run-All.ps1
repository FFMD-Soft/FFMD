<#
.SYNOPSIS
  Ejecuta toda la batería de pruebas de FFMD sobre Windows.
.EXAMPLE
  ./tests/Run-All.ps1 -Ffmd ./dist/bin -Trabajo ./work -Suite rapida
.NOTES
  Requisitos: Windows 10/11 x64, PowerShell 5.1+, ~3 GB libres (suite completa),
  acceso a GitHub para descargar la referencia (solo la primera vez).
  Código de salida 0 solo si todas las pruebas bloqueantes pasan. Las filas
  'DIFERENCIA' del diferencial no son bloqueantes por sí mismas: requieren revisión
  y decisión documentada (docs/MATRIZ-DIFERENCIAL.md).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Ffmd,
    [Parameter(Mandatory)][string]$Trabajo,
    [ValidateSet('rapida', 'completa')][string]$Suite = 'rapida'
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$Trabajo = [IO.Path]::GetFullPath($Trabajo)
$ref = Join-Path $Trabajo 'referencia'
$corpus = Join-Path $Trabajo "corpus-$Suite"
$out = Join-Path $Trabajo "resultados-$Suite"
New-Item -ItemType Directory -Force -Path $out | Out-Null

& (Join-Path $PSScriptRoot 'Get-Reference.ps1') -Destino $ref
if (-not (Test-Path -LiteralPath (Join-Path $corpus 'corpus.json'))) {
    & (Join-Path $PSScriptRoot 'corpus\generate.ps1') -Referencia $ref -Destino $corpus -Suite $Suite
}

$resumen = [ordered]@{}
$pruebas = [ordered]@{
    superficie  = { & (Join-Path $PSScriptRoot 'Test-Surface.ps1') -Ffmd $Ffmd -Salida $out }
    seguridad   = { & (Join-Path $PSScriptRoot 'Test-Security.ps1') -Ffmd $Ffmd -Referencia $ref -Salida $out }
    diferencial = { & (Join-Path $PSScriptRoot 'Test-Differential.ps1') -Ffmd $Ffmd -Referencia $ref -Corpus $corpus -Salida $out }
    robustez    = { & (Join-Path $PSScriptRoot 'Test-Robustness.ps1') -Ffmd $Ffmd -Corpus $corpus -Salida $out }
}
if ($Suite -eq 'completa') {
    $pruebas['cancelacion'] = { & (Join-Path $PSScriptRoot 'Test-Cancellation.ps1') -Ffmd $Ffmd -Corpus $corpus -Salida $out }
}
foreach ($n in $pruebas.Keys) {
    $global:LASTEXITCODE = 0
    try { & $pruebas[$n]; $resumen[$n] = $(if ($LASTEXITCODE -eq 0) { 'OK' } else { 'FALLO' }) }
    catch { Write-Warning "$n : $_"; $resumen[$n] = 'ERROR' }
}
$entorno = [ordered]@{
    so          = [Environment]::OSVersion.VersionString
    powershell  = $PSVersionTable.PSVersion.ToString()
    suite       = $Suite
    ffmd_sha256 = @{ ffmpeg = (Get-FileHash -LiteralPath (Join-Path $Ffmd 'ffmpeg.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
                     ffprobe = (Get-FileHash -LiteralPath (Join-Path $Ffmd 'ffprobe.exe') -Algorithm SHA256).Hash.ToLowerInvariant() }
    resultados  = $resumen
}
$entorno | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $out 'summary.json') -Encoding UTF8
$resumen.GetEnumerator() | ForEach-Object { Write-Host ('{0,-12} {1}' -f $_.Key, $_.Value) }
if (@($resumen.Values | Where-Object { $_ -ne 'OK' }).Count) { exit 1 }
