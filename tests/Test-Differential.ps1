<#
.SYNOPSIS
  Prueba diferencial FFMD frente a la referencia sobre el corpus sintético.
.DESCRIPTION
  Para cada archivo del corpus ejecuta, con ambos binarios:
    1. extracción  ffmpeg -y -i <in> -vn -ac 1 -ar 16000 -c:a pcm_s16le <out.wav>
    2. duración    ffprobe -v error -show_entries format=duration -of csv=p=0 <in>
    3. flujos      ffprobe -v error -show_entries stream=index,codec_type,codec_name,channels,sample_rate -of json <in>
  y compara según la clase del caso (manifest.json):
    sin_perdida  PCM idéntico o SNR >= 90 dB
    con_perdida  SNR >= 60 dB o diferencia máxima <= 2 LSB tras alinear
    sin_audio    ambos fallan la extracción (código distinto de 0)
    robustez     sin caída ni bloqueo en ningún binario; cualquier código de salida vale,
                 pero una diferencia de éxito/fallo se informa como DIFERENCIA
  Resultado: JSON Lines en <Salida>/differential.jsonl y código de salida 1 si hay FALLO.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Ffmd,
    [Parameter(Mandatory)][string]$Referencia,
    [Parameter(Mandatory)][string]$Corpus,
    [Parameter(Mandatory)][string]$Salida,
    [int]$PlazoSegundos = 600
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FfmdTest.psm1') -Force

$man = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'corpus\manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$mapa = Get-Content -LiteralPath (Join-Path $Corpus 'corpus.json') -Raw -Encoding UTF8 | ConvertFrom-Json
New-Item -ItemType Directory -Force -Path $Salida | Out-Null
$res = Join-Path $Salida 'differential.jsonl'
if (Test-Path -LiteralPath $res) { Remove-Item -LiteralPath $res -Force }
$wavs = Join-Path $Salida 'wav'
New-Item -ItemType Directory -Force -Path $wavs | Out-Null

$casos = @{}
foreach ($c in @($man.casos) + @($man.derivados)) { $casos[$c.id] = $c }
$bins = @{ ffmd = $Ffmd; ref = $Referencia }
$fallos = 0

foreach ($p in $mapa.PSObject.Properties) {
    $id = $p.Name; $entrada = $p.Value; $c = $casos[$id]
    $r = @{}
    foreach ($k in $bins.Keys) {
        $wav = Join-Path $wavs "$id.$k.wav"
        $ext = Invoke-Herramienta -Ruta (Join-Path $bins[$k] 'ffmpeg.exe') -PlazoSegundos $PlazoSegundos `
            -Argumentos @('-hide_banner', '-nostdin', '-y', '-i', $entrada, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le', $wav)
        $dur = Invoke-Herramienta -Ruta (Join-Path $bins[$k] 'ffprobe.exe') -PlazoSegundos 120 `
            -Argumentos @('-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', $entrada)
        $flu = Invoke-Herramienta -Ruta (Join-Path $bins[$k] 'ffprobe.exe') -PlazoSegundos 120 `
            -Argumentos @('-v', 'error', '-show_entries', 'stream=index,codec_type,channels,sample_rate', '-of', 'json', $entrada)
        $r[$k] = @{ ext = $ext; dur = $dur; flu = $flu; wav = $wav }
    }
    $fila = @{ prueba = 'diferencial'; caso = $id; clase = $c.clase
               codigo_ffmd = $r.ffmd.ext.ExitCode; codigo_ref = $r.ref.ext.ExitCode
               ms_ffmd = $r.ffmd.ext.TiempoMs; ms_ref = $r.ref.ext.TiempoMs }
    $motivos = New-Object System.Collections.Generic.List[string]

    foreach ($k in 'ffmd', 'ref') {
        foreach ($t in 'ext', 'dur', 'flu') {
            if ($r[$k][$t].Caida) { $motivos.Add("$k/$t cayó: $($r[$k][$t].Caida)") }
            if ($r[$k][$t].PlazoAgotado) { $motivos.Add("$k/$t superó el plazo") }
        }
    }
    $estado = 'OK'
    if ($motivos.Count) {
        $estado = 'FALLO'
    } elseif ($c.clase -eq 'robustez') {
        if (($r.ffmd.ext.ExitCode -eq 0) -ne ($r.ref.ext.ExitCode -eq 0)) {
            $estado = 'DIFERENCIA'; $motivos.Add('éxito/fallo distinto en datos dañados')
        }
    } elseif ($c.clase -eq 'sin_audio') {
        if ($r.ffmd.ext.ExitCode -eq 0 -or $r.ref.ext.ExitCode -eq 0) { $estado = 'FALLO'; $motivos.Add('se esperaba fallo de extracción sin audio') }
    } else {
        if ($r.ffmd.ext.ExitCode -ne 0) { $estado = 'FALLO'; $motivos.Add('FFMD no extrajo: ' + ((($r.ffmd.ext.Stderr -split "`n") | Select-Object -Last 3) -join ' ')) }
        elseif ($r.ref.ext.ExitCode -ne 0) { $estado = 'FALLO'; $motivos.Add('la referencia no extrajo (caso inválido)') }
        else {
            $wi = Get-WavInfo $r.ffmd.wav
            if ($wi.Error -or $wi.Formato -ne 1 -or $wi.Canales -ne 1 -or $wi.Frecuencia -ne 16000 -or $wi.Bits -ne 16) {
                $estado = 'FALLO'; $motivos.Add("WAV de FFMD no es PCM s16 16 kHz mono ($($wi.Error))")
            } else {
                $cmp = Compare-Pcm -Referencia $r.ref.wav -Prueba $r.ffmd.wav
                $wr = Get-WavInfo $r.ref.wav
                $fila.snr_db = $(if ([double]::IsInfinity($cmp.SnrDb)) { 'inf' } else { [Math]::Round($cmp.SnrDb, 2) })
                $fila.max_lsb = $cmp.MaxDifLsb; $fila.desfase = $cmp.Desfase; $fila.identicos = $cmp.Identicos
                $fila.muestras_ffmd = $wi.Muestras; $fila.muestras_ref = $wr.Muestras
                $tol = [int]$c.tolerancia_muestras
                if ([Math]::Abs($wi.Muestras - $wr.Muestras) -gt [Math]::Max($tol, 0)) { $motivos.Add("muestras $($wi.Muestras) frente a $($wr.Muestras)") }
                $okSenal = $cmp.Identicos -or ($c.clase -eq 'sin_perdida' -and $cmp.SnrDb -ge 90) -or
                           ($c.clase -eq 'con_perdida' -and ($cmp.SnrDb -ge 60 -or $cmp.MaxDifLsb -le 2))
                if (-not $okSenal) { $motivos.Add("señal: SNR $($fila.snr_db) dB, máx $($cmp.MaxDifLsb) LSB") }
                if ($motivos.Count) { $estado = 'DIFERENCIA' }
            }
        }
        # ffprobe: duración con tolerancia de 50 ms o 0,5 %; mismos tipos y número de flujos.
        $df = 0.0; $dr = 0.0
        $okDur = [double]::TryParse($r.ffmd.dur.Stdout.Trim(), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$df) -and
                 [double]::TryParse($r.ref.dur.Stdout.Trim(), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$dr)
        if (-not $okDur) { $motivos.Add('ffprobe no dio duración'); if ($estado -eq 'OK') { $estado = 'DIFERENCIA' } }
        elseif ([Math]::Abs($df - $dr) -gt [Math]::Max(0.05, 0.005 * $dr)) { $motivos.Add("duración $df frente a $dr"); if ($estado -eq 'OK') { $estado = 'DIFERENCIA' } }
        $fila.duracion_ffmd = $df; $fila.duracion_ref = $dr
        try {
            $sf = @(($r.ffmd.flu.Stdout | ConvertFrom-Json).streams | ForEach-Object { "$($_.codec_type)" }) -join ','
            $sr = @(($r.ref.flu.Stdout | ConvertFrom-Json).streams | ForEach-Object { "$($_.codec_type)" }) -join ','
            $fila.flujos_ffmd = $sf; $fila.flujos_ref = $sr
            if ($sf -ne $sr) { $motivos.Add("flujos '$sf' frente a '$sr'"); if ($estado -eq 'OK') { $estado = 'DIFERENCIA' } }
        } catch { $motivos.Add('JSON de ffprobe ilegible'); $estado = 'FALLO' }
    }
    if ($c.PSObject.Properties.Name -contains 'rendimiento' -and $c.rendimiento -and $r.ref.ext.TiempoMs -gt 0) {
        $ratio = [Math]::Round($r.ffmd.ext.TiempoMs / $r.ref.ext.TiempoMs, 2); $fila.ratio_tiempo = $ratio
        if ($ratio -gt 2) { $estado = 'FALLO'; $motivos.Add("rendimiento $ratio x referencia") }
    }
    $fila.estado = $estado; $fila.motivos = @($motivos)
    if ($estado -eq 'FALLO') { $fallos++ }
    Write-Resultado -Archivo $res -Fila $fila
    foreach ($k in 'ffmd', 'ref') { if (Test-Path -LiteralPath $r[$k].wav) { Remove-Item -LiteralPath $r[$k].wav -Force } }
}
Write-Host "diferencial: $fallos fallo(s); detalle en $res"
if ($fallos) { exit 1 }
