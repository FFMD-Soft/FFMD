<#
.SYNOPSIS
  Descarga y verifica el FFmpeg de referencia de reference.lock.json.
.DESCRIPTION
  Solo para pruebas. Comprueba tamaño y SHA-256 del ZIP y de cada ejecutable antes
  de dejarlos en el destino. Si los ejecutables ya están y coinciden, no descarga.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Destino)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'FfmdTest.psm1') -Force

$lock = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'reference.lock.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Destino = [System.IO.Path]::GetFullPath($Destino)
New-Item -ItemType Directory -Force -Path $Destino | Out-Null

function Test-Ejecutables {
    foreach ($p in $lock.ejecutables.PSObject.Properties) {
        $f = Join-Path $Destino $p.Name
        if (-not (Test-Path -LiteralPath $f)) { return $false }
        if ((Get-Sha256 $f) -ne $p.Value.sha256) { return $false }
    }
    return $true
}

if (Test-Ejecutables) { Write-Host "referencia ya verificada en $Destino"; return }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$zip = Join-Path $Destino 'referencia.zip.part'
Invoke-WebRequest -Uri $lock.url -OutFile $zip -UseBasicParsing
$tam = (Get-Item -LiteralPath $zip).Length
if ($tam -ne $lock.bytes) { Remove-Item -LiteralPath $zip -Force; throw "tamaño inesperado: $tam" }
$h = Get-Sha256 $zip
if ($h -ne $lock.sha256) { Remove-Item -LiteralPath $zip -Force; throw "SHA-256 inesperado del ZIP: $h" }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead($zip)
try {
    foreach ($p in $lock.ejecutables.PSObject.Properties) {
        $entrada = $z.GetEntry(($lock.carpeta + '/' + $p.Name))
        if ($null -eq $entrada) { throw "falta $($p.Name) en el ZIP" }
        $tmp = Join-Path $Destino ($p.Name + '.part')
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entrada, $tmp, $true)
        if ((Get-Sha256 $tmp) -ne $p.Value.sha256) { Remove-Item -LiteralPath $tmp -Force; throw "SHA-256 inesperado de $($p.Name)" }
        Move-Item -LiteralPath $tmp -Destination (Join-Path $Destino $p.Name) -Force
    }
} finally { $z.Dispose() }
Remove-Item -LiteralPath $zip -Force
Write-Host "referencia verificada en $Destino"
