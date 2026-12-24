<#
.SYNOPSIS
  Cancelación: terminar ffmpeg/ffprobe a mitad de trabajo como lo hace una aplicación
  que integra FFMD (terminación del árbol de procesos por PID).
.DESCRIPTION
  Para ffmpeg (extracción de un archivo largo) y ffprobe (-show_packets del mismo):
    - el proceso termina en <= 5 s tras la orden de terminación;
    - no queda ningún proceso descendiente vivo;
    - el WAV parcial no queda bloqueado (se puede borrar y reescribir de inmediato);
    - una nueva extracción sobre la misma salida termina con éxito.
  Además se cancela con 'q' por la entrada estándar (salida ordenada de ffmpeg) y se
  comprueba que el WAV resultante es válido.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Ffmd,
    [Parameter(Mandatory)][string]$Corpus,
    [Parameter(Mandatory)][string]$Salida,
    [int]$Repeticiones = 5
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FfmdTest.psm1') -Force
New-Item -ItemType Directory -Force -Path $Salida | Out-Null
$res = Join-Path $Salida 'cancellation.jsonl'
if (Test-Path -LiteralPath $res) { Remove-Item -LiteralPath $res -Force }
$mapa = Get-Content -LiteralPath (Join-Path $Corpus 'corpus.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$largo = $mapa.'largo-3h-opus'
if (-not $largo) { $largo = $mapa.'largo-60min-aac' }
if (-not $largo) { throw 'el corpus no tiene archivos largos: generarlo con -Suite completa' }
$ff = Join-Path $Ffmd 'ffmpeg.exe'; $fp = Join-Path $Ffmd 'ffprobe.exe'
$wav = Join-Path $Salida 'cancelado.wav'
$fallos = 0

function Start-Herramienta([string]$exe, [string[]]$a) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = ($a | ForEach-Object { ConvertTo-ArgumentoWindows $_ }) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    [void]$p.StandardOutput.ReadToEndAsync(); [void]$p.StandardError.ReadToEndAsync()
    return $p
}
function Add-Fila([string]$caso, [bool]$ok, [hashtable]$extra) {
    if (-not $ok) { $script:fallos++ }
    $f = @{ prueba = 'cancelacion'; caso = $caso; estado = $(if ($ok) { 'OK' } else { 'FALLO' }) }
    foreach ($k in $extra.Keys) { $f[$k] = $extra[$k] }
    Write-Resultado -Archivo $res -Fila $f
}

for ($i = 1; $i -le $Repeticiones; $i++) {
    foreach ($t in @(
            @('ffmpeg', $ff, @('-hide_banner', '-y', '-i', $largo, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $wav)),
            @('ffprobe', $fp, @('-v', 'error', '-show_packets', '-of', 'json', $largo)))) {
        $p = Start-Herramienta $t[1] $t[2]
        Start-Sleep -Milliseconds (500 + 400 * $i)
        $vivoAntes = -not $p.HasExited
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Stop-ArbolProcesos -Id $p.Id
        $termino = $p.WaitForExit(5000); $sw.Stop()
        $hijos = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" -ErrorAction SilentlyContinue)
        $borrable = $true
        if ($t[0] -eq 'ffmpeg' -and (Test-Path -LiteralPath $wav)) {
            try { Remove-Item -LiteralPath $wav -Force } catch { $borrable = $false }
        }
        Add-Fila "$($t[0])-terminar-arbol-$i" ($vivoAntes -and $termino -and $hijos.Count -eq 0 -and $borrable) @{
            vivo_antes = $vivoAntes; ms_hasta_salida = $sw.ElapsedMilliseconds; descendientes = $hijos.Count; salida_borrable = $borrable }
    }
}

# Reanudar tras la cancelación sobre la misma ruta de salida.
$corto = $mapa.'wav-s16-16k-mono'
$r = Invoke-Herramienta -Ruta $ff -Argumentos @('-hide_banner', '-nostdin', '-y', '-i', $corto, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $wav)
$wi = Get-WavInfo $wav
Add-Fila 'reintento-tras-cancelar' ($r.ExitCode -eq 0 -and -not $wi.Error -and $wi.Muestras -gt 0) @{ codigo = $r.ExitCode }

# Salida ordenada con 'q': el WAV parcial debe tener una cabecera válida.
$p = Start-Herramienta $ff @('-hide_banner', '-y', '-i', $largo, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $wav)
Start-Sleep -Seconds 2
$p.StandardInput.Write('q'); $p.StandardInput.Flush(); $p.StandardInput.Close()
$fin = $p.WaitForExit(10000)
if (-not $fin) { Stop-ArbolProcesos -Id $p.Id }
$wi = Get-WavInfo $wav
Add-Fila 'salida-ordenada-q' ($fin -and -not $wi.Error -and $wi.Frecuencia -eq 16000 -and $wi.Canales -eq 1) @{ muestras = $wi.Muestras; error_wav = $wi.Error }

Write-Host "cancelación: $fallos fallo(s); detalle en $res"
if ($fallos) { exit 1 }
