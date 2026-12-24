# Módulo común de las pruebas de FFMD. Compatible con Windows PowerShell 5.1 y PowerShell 7.
# Sin dependencias externas: solo .NET y Add-Type (compilación C# en memoria).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# Códigos de excepción de Windows que nunca deben aparecer (fallo no controlado).
$script:CodigosCaida = @{
    -1073741819 = 'STATUS_ACCESS_VIOLATION (0xC0000005)'
    -1073740791 = 'STATUS_STACK_BUFFER_OVERRUN (0xC0000409)'
    -1073741571 = 'STATUS_STACK_OVERFLOW (0xC00000FD)'
    -1073741676 = 'STATUS_INTEGER_DIVIDE_BY_ZERO (0xC0000094)'
    -1073741795 = 'STATUS_ILLEGAL_INSTRUCTION (0xC000001D)'
    -1073740940 = 'STATUS_HEAP_CORRUPTION (0xC0000374)'
    -1073741515 = 'STATUS_DLL_NOT_FOUND (0xC0000135)'
}

function ConvertTo-ArgumentoWindows {
    <# Cita un argumento según las reglas de CommandLineToArgvW (las que usa FFmpeg). #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Valor)
    if ($Valor.Length -gt 0 -and $Valor -notmatch '[\s"]') { return $Valor }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $barras = 0
    foreach ($c in $Valor.ToCharArray()) {
        if ($c -eq [char]92) { $barras++; continue }
        if ($c -eq [char]34) { [void]$sb.Append([char]92, 2 * $barras + 1); $barras = 0; [void]$sb.Append([char]34); continue }
        if ($barras -gt 0) { [void]$sb.Append([char]92, $barras); $barras = 0 }
        [void]$sb.Append($c)
    }
    if ($barras -gt 0) { [void]$sb.Append([char]92, 2 * $barras) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Invoke-Herramienta {
    <#
    Ejecuta un binario con argumentos exactos, sin shell, con plazo máximo.
    Devuelve: ExitCode, Stdout, Stderr, TiempoMs, PlazoAgotado, Caida (texto o $null).
    #>
    param(
        [Parameter(Mandatory)][string]$Ruta,
        [Parameter(Mandatory)][string[]]$Argumentos,
        [int]$PlazoSegundos = 300,
        [string]$Directorio = (Get-Location).Path
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Ruta
    $psi.Arguments = ($Argumentos | ForEach-Object { ConvertTo-ArgumentoWindows $_ }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $Directorio
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    [void]$p.Start()
    $p.StandardInput.Close()
    $tOut = $p.StandardOutput.ReadToEndAsync()
    $tErr = $p.StandardError.ReadToEndAsync()
    $agotado = -not $p.WaitForExit($PlazoSegundos * 1000)
    if ($agotado) { Stop-ArbolProcesos -Id $p.Id; [void]$p.WaitForExit(10000) }
    $p.WaitForExit()
    $sw.Stop()
    $code = $p.ExitCode
    [pscustomobject]@{
        ExitCode     = $code
        Stdout       = $tOut.Result
        Stderr       = $tErr.Result
        TiempoMs     = $sw.ElapsedMilliseconds
        PlazoAgotado = $agotado
        Caida        = $(if ($script:CodigosCaida.ContainsKey($code)) { $script:CodigosCaida[$code] } else { $null })
    }
}

function Stop-ArbolProcesos {
    <# Termina un proceso y sus descendientes (equivalente a taskkill /T /F). #>
    param([Parameter(Mandatory)][int]$Id)
    $hijos = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$Id" -ErrorAction SilentlyContinue)
    foreach ($h in $hijos) { Stop-ArbolProcesos -Id ([int]$h.ProcessId) }
    try { Stop-Process -Id $Id -Force -ErrorAction Stop } catch { }
}

function Get-Sha256 {
    param([Parameter(Mandatory)][string]$Ruta)
    (Get-FileHash -LiteralPath $Ruta -Algorithm SHA256).Hash.ToLowerInvariant()
}

if (-not ('Ffmd.Pcm' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.IO;
namespace Ffmd {
  public sealed class WavInfo {
    public int Formato, Canales, Frecuencia, Bits; public long Muestras; public long OffsetDatos;
    public string Error;
  }
  public static class Pcm {
    // Lee la cabecera RIFF/WAVE y localiza el bloque 'data'. Tolera bloques LIST.
    public static WavInfo Leer(string ruta) {
      var w = new WavInfo();
      try {
        using (var f = File.OpenRead(ruta)) using (var r = new BinaryReader(f)) {
          if (f.Length < 44) { w.Error = "archivo demasiado corto"; return w; }
          if (new string(r.ReadChars(4)) != "RIFF") { w.Error = "sin RIFF"; return w; }
          r.ReadUInt32();
          if (new string(r.ReadChars(4)) != "WAVE") { w.Error = "sin WAVE"; return w; }
          bool fmt = false;
          while (f.Position + 8 <= f.Length) {
            string id = new string(r.ReadChars(4)); long tam = r.ReadUInt32(); long ini = f.Position;
            if (id == "fmt ") {
              w.Formato = r.ReadUInt16(); w.Canales = r.ReadUInt16(); w.Frecuencia = (int)r.ReadUInt32();
              r.ReadUInt32(); r.ReadUInt16(); w.Bits = r.ReadUInt16(); fmt = true;
            } else if (id == "data") {
              if (!fmt) { w.Error = "data antes de fmt"; return w; }
              long disp = Math.Min(tam, f.Length - ini);
              w.OffsetDatos = ini;
              w.Muestras = w.Canales > 0 && w.Bits > 0 ? disp / (w.Canales * (w.Bits / 8)) : 0;
              return w;
            }
            f.Position = ini + tam + (tam & 1);
          }
          w.Error = "sin bloque data";
        }
      } catch (Exception e) { w.Error = e.Message; }
      return w;
    }
    public static short[] Muestras16(string ruta, WavInfo w) {
      using (var f = File.OpenRead(ruta)) {
        f.Position = w.OffsetDatos;
        var n = (int)Math.Min(w.Muestras * w.Canales, int.MaxValue / 2);
        var b = new byte[n * 2]; int leidos = 0, k;
        while (leidos < b.Length && (k = f.Read(b, leidos, b.Length - leidos)) > 0) leidos += k;
        var s = new short[leidos / 2];
        Buffer.BlockCopy(b, 0, s, 0, s.Length * 2);
        return s;
      }
    }
    // Desfase (en muestras) que maximiza la correlación de la referencia y la prueba en
    // una ventana del inicio; búsqueda en [-max, +max].
    public static int Alinear(short[] a, short[] b, int max, int ventana) {
      int mejor = 0; double mejorC = double.NegativeInfinity;
      for (int d = -max; d <= max; d++) {
        double c = 0;
        for (int i = 0; i < ventana; i++) {
          int j = i + d; if (i >= a.Length || j < 0 || j >= b.Length) continue;
          c += (double)a[i] * b[j];
        }
        if (c > mejorC) { mejorC = c; mejor = d; }
      }
      return mejor;
    }
    // Nombres de las DLL importadas por un PE de 64 bits (tabla de importación normal y diferida).
    public static string[] Importaciones(string ruta) {
      var r = new System.Collections.Generic.List<string>();
      byte[] f = File.ReadAllBytes(ruta);
      int pe = BitConverter.ToInt32(f, 0x3C);
      if (BitConverter.ToUInt32(f, pe) != 0x4550) throw new Exception("no es PE");
      int nsec = BitConverter.ToUInt16(f, pe + 6), opt = pe + 24, optSize = BitConverter.ToUInt16(f, pe + 20);
      if (BitConverter.ToUInt16(f, opt) != 0x20B) throw new Exception("no es PE32+");
      int secs = opt + optSize;
      Func<long, long> off = rva => {
        for (int i = 0; i < nsec; i++) {
          int s = secs + i * 40; long va = BitConverter.ToUInt32(f, s + 12), vs = BitConverter.ToUInt32(f, s + 8), raw = BitConverter.ToUInt32(f, s + 20);
          if (rva >= va && rva < va + Math.Max(vs, BitConverter.ToUInt32(f, s + 16))) return rva - va + raw;
        }
        return -1;
      };
      Func<long, string> cad = o => { int e = (int)o; while (f[e] != 0) e++; return System.Text.Encoding.ASCII.GetString(f, (int)o, e - (int)o); };
      foreach (int dir in new[] { 1, 13 }) {
        long rva = BitConverter.ToUInt32(f, opt + 112 + dir * 8); if (rva == 0) continue;
        long o = off(rva); int paso = dir == 1 ? 20 : 32, campo = dir == 1 ? 12 : 4;
        for (; o >= 0; o += paso) {
          long nombre = BitConverter.ToUInt32(f, (int)o + campo); if (nombre == 0) break;
          r.Add(cad(off(nombre)));
        }
      }
      return r.ToArray();
    }
    // SNR (dB) de b respecto de a tras desplazar b en 'desfase' muestras; también la
    // diferencia absoluta máxima en LSB. Devuelve +inf si son idénticas.
    public static double[] Snr(short[] a, short[] b, int desfase) {
      double s = 0, e = 0; int maxd = 0; long n = 0;
      for (int i = 0; i < a.Length; i++) {
        int j = i + desfase; if (j < 0 || j >= b.Length) continue;
        double d = (double)a[i] - b[j]; s += (double)a[i] * a[i]; e += d * d; n++;
        int ad = Math.Abs(a[i] - b[j]); if (ad > maxd) maxd = ad;
      }
      double snr = e == 0 ? double.PositiveInfinity : (s == 0 ? double.NegativeInfinity : 10 * Math.Log10(s / e));
      return new double[] { snr, maxd, n };
    }
  }
}
'@
}

function Get-WavInfo {
    param([Parameter(Mandatory)][string]$Ruta)
    [Ffmd.Pcm]::Leer($Ruta)
}

function Compare-Pcm {
    <# Compara dos WAV s16. Devuelve desfase, SNR (dB), diferencia máxima y muestras comparadas. #>
    param([Parameter(Mandatory)][string]$Referencia, [Parameter(Mandatory)][string]$Prueba, [int]$MaxDesfase = 2048)
    $wa = Get-WavInfo $Referencia; $wb = Get-WavInfo $Prueba
    if ($wa.Error -or $wb.Error) { throw "WAV ilegible: ref='$($wa.Error)' prueba='$($wb.Error)'" }
    $a = [Ffmd.Pcm]::Muestras16($Referencia, $wa); $b = [Ffmd.Pcm]::Muestras16($Prueba, $wb)
    $ventana = [Math]::Min(16000, [Math]::Min($a.Length, $b.Length))
    $d = [Ffmd.Pcm]::Alinear($a, $b, $MaxDesfase, $ventana)
    $r = [Ffmd.Pcm]::Snr($a, $b, $d)
    [pscustomobject]@{ Desfase = $d; SnrDb = $r[0]; MaxDifLsb = [int]$r[1]; Comparadas = [long]$r[2]
                       Identicos = ((Get-Sha256 $Referencia) -eq (Get-Sha256 $Prueba)) }
}

function Write-Resultado {
    <# Añade una fila de resultado (JSON Lines) y la muestra. #>
    param([Parameter(Mandatory)][string]$Archivo, [Parameter(Mandatory)][hashtable]$Fila)
    $Fila['fecha'] = (Get-Date).ToUniversalTime().ToString('o')
    $linea = ($Fila | ConvertTo-Json -Compress -Depth 6)
    [System.IO.File]::AppendAllText($Archivo, $linea + "`n", (New-Object System.Text.UTF8Encoding($false)))
    $estado = $Fila['estado']
    $color = 'Gray'
    if ($estado -eq 'OK') { $color = 'Green' } elseif ($estado -eq 'FALLO') { $color = 'Red' } elseif ($estado -eq 'DIFERENCIA') { $color = 'Yellow' }
    Write-Host ("[{0}] {1} {2}" -f $estado, $Fila['prueba'], $Fila['caso']) -ForegroundColor $color
}

function Get-ImportacionesPe {
    param([Parameter(Mandatory)][string]$Ruta)
    @([Ffmd.Pcm]::Importaciones($Ruta) | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
}

function Get-PerfilArgs {
    <# Expande un perfil de configure (comentarios, @inclusiones) como scripts/lib.sh. #>
    param([Parameter(Mandatory)][string]$Ruta, [int]$Profundidad = 0)
    if ($Profundidad -gt 4) { throw 'inclusiones demasiado profundas' }
    $base = Split-Path -Parent $Ruta
    foreach ($l in [System.IO.File]::ReadAllLines($Ruta)) {
        $l = ($l -replace '#.*$', '').Trim()
        if (-not $l) { continue }
        if ($l.StartsWith('@')) { Get-PerfilArgs -Ruta (Join-Path $base $l.Substring(1)) -Profundidad ($Profundidad + 1) }
        else { $l }
    }
}

Export-ModuleMember -Function ConvertTo-ArgumentoWindows, Invoke-Herramienta, Stop-ArbolProcesos, Get-Sha256,
    Get-WavInfo, Compare-Pcm, Write-Resultado, Get-ImportacionesPe, Get-PerfilArgs
