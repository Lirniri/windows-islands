# Island for Windows: game mode stats bridge.
# Every second prints one JSON line: {"gpu":<0..100 | -1>,"fps":<n | -1 no RTSS | -2 RTSS without this game>,"ping":<ms | -1>}
# Ping: to the game's own server when it answers ICMP (taken from the game's TCP connections), otherwise to 1.1.1.1.
# GPU load: Windows "GPU Engine" performance counters (3D engine).
# FPS: RivaTuner Statistics Server shared memory (RTSSSharedMemoryV2), if RTSS is running.
param([int]$ParentPid = 0)
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class IslGameWin {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
}
"@
Add-Type -AssemblyName System.Core

function Get-FgPid {
  $p = [uint32]0
  [void][IslGameWin]::GetWindowThreadProcessId([IslGameWin]::GetForegroundWindow(), [ref]$p)
  return [int]$p
}

$script:gpuCounters = @()
$script:gpuRefresh = [DateTime]::MinValue
$script:gpuLast = -1
function Get-Gpu {
  if (([DateTime]::Now - $script:gpuRefresh).TotalSeconds -gt 15) {
    $script:gpuRefresh = [DateTime]::Now
    foreach ($c in $script:gpuCounters) { try { $c.Dispose() } catch {} }
    $script:gpuCounters = @()
    try {
      $cat = New-Object System.Diagnostics.PerformanceCounterCategory('GPU Engine')
      foreach ($n in $cat.GetInstanceNames()) {
        if ($n -like '*engtype_3D*') {
          $c = New-Object System.Diagnostics.PerformanceCounter('GPU Engine', 'Utilization Percentage', $n, $true)
          [void]$c.NextValue()
          $script:gpuCounters += $c
        }
      }
    } catch {}
    return $script:gpuLast
  }
  if ($script:gpuCounters.Count -eq 0) { return -1 }
  $sum = 0.0
  foreach ($c in $script:gpuCounters) { try { $sum += $c.NextValue() } catch {} }
  if ($sum -gt 100) { $sum = 100 }
  $script:gpuLast = [int][Math]::Round($sum)
  return $script:gpuLast
}

function Get-Fps([int]$fgPid) {
  $mmf = $null
  try {
    $mmf = [System.IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting('RTSSSharedMemoryV2', [System.IO.MemoryMappedFiles.MemoryMappedFileRights]::Read)
  } catch { return -1 }
  if ($null -eq $mmf) { return -1 }
  try {
    $va = $mmf.CreateViewAccessor(0, 0, [System.IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read)
    try {
      if ($va.ReadUInt32(0) -ne 0x52545353) { return -1 }
      $entSize = [long]$va.ReadUInt32(8)
      $arrOff = [long]$va.ReadUInt32(12)
      $arrSize = [long]$va.ReadUInt32(16)
      # Сначала ищем игру, окно которой сейчас активно. Если не нашли (у некоторых игр окно и рендер в разных
      # процессах, или активен лаунчер/оверлей) — берём игру, которую RivaTuner обновлял последние 2 секунды.
      $now = [double]([Environment]::TickCount -band 0xFFFFFFFFL)
      $best = -2
      for ($i = 0; $i -lt $arrSize; $i++) {
        $o = $arrOff + $i * $entSize
        $epid = [int]$va.ReadUInt32($o)
        if ($epid -eq 0) { continue }
        $t0 = [double]$va.ReadUInt32($o + 268)
        $t1 = [double]$va.ReadUInt32($o + 272)
        $fr = [double]$va.ReadUInt32($o + 276)
        $f = 0
        if ($t1 -gt $t0) { $f = [int][Math]::Round(1000.0 * $fr / ($t1 - $t0)) }
        if ($epid -eq $fgPid) { return $f }
        $age = $now - $t1
        if ($age -lt 0) { $age += 4294967296.0 }
        if ($f -gt 0 -and $age -lt 2000 -and $f -gt $best) { $best = $f }
      }
      return $best
    } finally { $va.Dispose() }
  } catch { return -1 } finally { $mmf.Dispose() }
}

Add-Type -Namespace IslandMem -Name Ws -MemberDefinition '[DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h);' -ErrorAction SilentlyContinue
# ---- пинг: асинхронно, чтобы не тормозить цикл ----
$script:pinger = New-Object System.Net.NetworkInformation.Ping
$script:pingTask = $null; $script:pingMs = -1; $script:pingHost = '1.1.1.1'; $script:pingFails = 0; $script:pingGameIp = ''
function Is-PublicIp([string]$ip) {
  if ($ip -notmatch '^\d+\.\d+\.\d+\.\d+$') { return $false }
  return -not ($ip -match '^(10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)')
}
function Pick-PingHost([int]$fgPid) {
  try {
    # сервер, который не отвечает на пинг ($pingGameIp), больше не пробуем — меряем до 1.1.1.1
    $c = Get-NetTCPConnection -OwningProcess $fgPid -State Established -ErrorAction SilentlyContinue |
      Where-Object { (Is-PublicIp $_.RemoteAddress) -and $_.RemoteAddress -ne $script:pingGameIp } | Select-Object -First 1
    if ($c) { return [string]$c.RemoteAddress }
  } catch { }
  return '1.1.1.1'
}
function Tick-Ping([int]$n, [int]$fgPid) {
  if ($script:pingTask -and $script:pingTask.IsCompleted) {
    try {
      $r = $script:pingTask.Result
      if ($r.Status -eq 'Success') { $script:pingMs = [int]$r.RoundtripTime; $script:pingFails = 0 }
      else { $script:pingFails++; if ($script:pingFails -ge 3 -and $script:pingHost -ne '1.1.1.1') { $script:pingGameIp = $script:pingHost; $script:pingHost = '1.1.1.1'; $script:pingFails = 0 } elseif ($script:pingFails -ge 3) { $script:pingMs = -1 } }
    } catch { $script:pingFails++ }
    $script:pingTask = $null
  }
  if (($n % 20) -eq 1) {
    $script:pingHost = Pick-PingHost $fgPid
  }
  if (($n % 2) -eq 0 -and $null -eq $script:pingTask) {
    try { $script:pingTask = $script:pinger.SendPingAsync($script:pingHost, 900) } catch { $script:pingTask = $null }
  }
}

$n = 0
while ($true) {
  if ($ParentPid -gt 0 -and ($n % 5) -eq 0) {
    if (-not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }
  }
  $n++
  $g = Get-Gpu
  $fp = Get-FgPid
  $f = Get-Fps $fp
  Tick-Ping $n $fp
  [Console]::Out.WriteLine('{"gpu":' + $g + ',"fps":' + $f + ',"ping":' + $script:pingMs + '}')
  [Console]::Out.Flush()
  if (($n % 60) -eq 0) { [GC]::Collect(); try { [void][IslandMem.Ws]::EmptyWorkingSet((Get-Process -Id $PID).Handle) } catch { } }
  Start-Sleep -Milliseconds 1000
}
