param([int]$ParentPid = 0, [string]$CmdFile = '')
# Живые события для острова (одна строка JSON на событие):
#   {"kind":"vol","v":65,"mute":false}          — громкость изменилась
#   {"kind":"bri","v":70}                        — яркость экрана изменилась (ноутбуки)
#   {"kind":"audio","name":"AirPods Pro"}        — сменилось устройство вывода звука (подключили наушники/колонку)
#   {"kind":"drive","add":true,"d":"E:","label":"KINGSTON","gb":32} — подключили/вытащили флешку
#   {"kind":"net","rx":123456,"tx":2345}         — скорость сети, байт/с (раз в секунду)
#   {"kind":"mic","mute":true,"init":false}      — микрофон выключили/включили (первое состояние — с init:true)
#   {"kind":"priv","mic":["Discord"],"cam":[]}   — какие программы сейчас слушают микрофон / держат камеру
#   {"kind":"steam","items":[{"n":"Game","p":45,"t":123}]} / {"kind":"steamDone","n":"Game"} — загрузки Steam (p: проценты, -1 — неизвестно)
# Загрузки браузера остров отслеживает сам (main.js), здесь — только Steam.
# Команды из файла $CmdFile: mic-toggle — выключить/включить микрофон; copysel — Ctrl+C в активном окне (для перевода).
# Первое состояние после запуска запоминается молча — остров показывает только изменения.
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'SilentlyContinue'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWAudioEndpointVolume {
  int f(); int g(); int h(); int i();
  int SetMasterVolumeLevelScalar(float fLevel, Guid pguidEventContext);
  int j();
  int GetMasterVolumeLevelScalar(out float pfLevel);
  int k(); int l(); int m(); int n();
  int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, [MarshalAs(UnmanagedType.LPStruct)] Guid pguidEventContext);
  int GetMute(out bool pbMute);
}
[Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWPropertyStore {
  int GetCount(out int c);
  int GetAt(int i, out PROPERTYKEY k);
  int GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
}
[StructLayout(LayoutKind.Sequential)] public struct PROPERTYKEY { public Guid fmtid; public int pid; }
[StructLayout(LayoutKind.Explicit)] public struct PROPVARIANT { [FieldOffset(0)] public short vt; [FieldOffset(8)] public IntPtr p; [FieldOffset(16)] public IntPtr p2; }
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWMMDevice {
  int Activate(ref Guid id, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object o);
  int OpenPropertyStore(int access, out IWPropertyStore ps);
  int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
}
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWMMDeviceEnumerator { int EnumAudioEndpoints(int dataFlow, int stateMask, out IWMMDeviceCollection devices); int GetDefaultAudioEndpoint(int dataFlow, int role, out IWMMDevice endpoint); }
[Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWMMDeviceCollection { int GetCount(out int n); int Item(int i, out IWMMDevice d); }
[Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWAudioSessionManager2 { int a(); int b(); int GetSessionEnumerator(out IWAudioSessionEnumerator e); }
[Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWAudioSessionEnumerator { int GetCount(out int n); int GetSession(int i, out IWAudioSessionControl2 s); }
[Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWAudioSessionControl2 {
  int GetState(out int state); int c1(); int c2(); int c3(); int c4(); int c5(); int c6(); int c7(); int c8();
  int d1(); int d2(); int GetProcessId(out uint pid);
}
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class WMMDeviceEnumerator { }
public static class IslWatch {
  [DllImport("ole32.dll")] static extern int PropVariantClear(ref PROPVARIANT pv);
  static IWMMDeviceEnumerator en;
  static IWMMDevice Dev() {
    if (en == null) en = (IWMMDeviceEnumerator)(new WMMDeviceEnumerator());
    IWMMDevice d; en.GetDefaultAudioEndpoint(0, 1, out d); return d;
  }
  static IWMMDevice Cap(int role) {
    if (en == null) en = (IWMMDeviceEnumerator)(new WMMDeviceEnumerator());
    IWMMDevice d; en.GetDefaultAudioEndpoint(1, role, out d); return d;
  }
  static IWAudioEndpointVolume CapVol(int role, out IWMMDevice dev, out object o) {
    dev = Cap(role); Guid iid = typeof(IWAudioEndpointVolume).GUID;
    dev.Activate(ref iid, 23, IntPtr.Zero, out o); return (IWAudioEndpointVolume)o;
  }
  // микрофон по умолчанию: 1 — выключен, 0 — включён, -1 — микрофона нет
  public static int MicMute() {
    try {
      IWMMDevice d; object o; var v = CapVol(0, out d, out o); bool m; v.GetMute(out m);
      Marshal.ReleaseComObject(o); Marshal.ReleaseComObject(d); return m ? 1 : 0;
    } catch { return -1; }
  }
  // выключаем/включаем и «микрофон по умолчанию», и «для связи» (Discord/Zoom часто берут второй)
  public static void SetMic(bool mute) {
    for (int role = 0; role <= 2; role += 2) {
      try { IWMMDevice d; object o; var v = CapVol(role, out d, out o); v.SetMute(mute, Guid.Empty); Marshal.ReleaseComObject(o); Marshal.ReleaseComObject(d); } catch { }
    }
  }
  // Кто сейчас записывает с микрофона: активные сессии записи на всех включённых микрофонах (так же видит это и Windows).
  // Возвращает id процессов через запятую.
  public static string CapturePids() {
    var res = new System.Text.StringBuilder();
    try {
      if (en == null) en = (IWMMDeviceEnumerator)(new WMMDeviceEnumerator());
      IWMMDeviceCollection col; en.EnumAudioEndpoints(1, 1, out col);
      int n; col.GetCount(out n);
      for (int i = 0; i < n; i++) {
        IWMMDevice d = null; object o = null; IWAudioSessionEnumerator se = null;
        try {
          col.Item(i, out d);
          Guid iid = typeof(IWAudioSessionManager2).GUID;
          d.Activate(ref iid, 23, IntPtr.Zero, out o);
          ((IWAudioSessionManager2)o).GetSessionEnumerator(out se);
          int m; se.GetCount(out m);
          for (int j = 0; j < m; j++) {
            IWAudioSessionControl2 sc = null;
            try {
              se.GetSession(j, out sc);
              int st; sc.GetState(out st);
              uint pid; sc.GetProcessId(out pid);
              if (st == 1 && pid != 0) { if (res.Length > 0) res.Append(','); res.Append(pid); }
            } catch { }
            finally { if (sc != null) Marshal.ReleaseComObject(sc); }
          }
        } catch { }
        finally { if (se != null) Marshal.ReleaseComObject(se); if (o != null) Marshal.ReleaseComObject(o); if (d != null) Marshal.ReleaseComObject(d); }
      }
      Marshal.ReleaseComObject(col);
    } catch (Exception e) { return "ERR " + e.Message; }
    return res.ToString();
  }
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
  // Ctrl+C в активном окне: ждём, пока отпустят Ctrl/Alt/Shift/Win от горячей клавиши, иначе выйдет Ctrl+Alt+C
  public static void CopySel() {
    int[] mods = { 0x10, 0x11, 0x12, 0x5B, 0x5C };
    for (int i = 0; i < 60; i++) {
      bool held = false; foreach (int k in mods) if ((GetAsyncKeyState(k) & 0x8000) != 0) held = true;
      if (!held) break; System.Threading.Thread.Sleep(15);
    }
    foreach (int k in new int[] { 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0x5B, 0x5C }) if ((GetAsyncKeyState(k) & 0x8000) != 0) keybd_event((byte)k, 0, 2, UIntPtr.Zero);
    keybd_event(0x11, 0, 0, UIntPtr.Zero); keybd_event(0x43, 0, 0, UIntPtr.Zero);
    keybd_event(0x43, 0, 2, UIntPtr.Zero); keybd_event(0x11, 0, 2, UIntPtr.Zero);
  }
  // громкость 0..100, -1 если не получилось; mute — отдельно
  public static int Vol(out bool mute) {
    mute = false;
    try {
      var d = Dev(); Guid iid = typeof(IWAudioEndpointVolume).GUID; object o;
      d.Activate(ref iid, 23, IntPtr.Zero, out o);
      var v = (IWAudioEndpointVolume)o; float f; v.GetMasterVolumeLevelScalar(out f); v.GetMute(out mute);
      Marshal.ReleaseComObject(o); Marshal.ReleaseComObject(d);
      return (int)Math.Round(f * 100);
    } catch { return -1; }
  }
  // имя устройства вывода звука по умолчанию (как в трее: «Наушники (AirPods Pro)»)
  public static string OutName() {
    try {
      var d = Dev(); string id; d.GetId(out id);
      IWPropertyStore ps; d.OpenPropertyStore(0, out ps);
      var k = new PROPERTYKEY(); k.fmtid = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"); k.pid = 14; PROPVARIANT pv;
      ps.GetValue(ref k, out pv);
      string name = pv.vt == 31 ? Marshal.PtrToStringUni(pv.p) : "";
      try { PropVariantClear(ref pv); } catch { }
      Marshal.ReleaseComObject(ps); Marshal.ReleaseComObject(d);
      return id + "\t" + name;
    } catch { return ""; }
  }
}
'@

function Esc([string]$s) { return ($s -replace '\\', '\\' -replace '"', '\"' -replace '[\x00-\x1f]', ' ') }
function Say([string]$s) { [Console]::WriteLine($s) }

$lastVol = $null; $lastMute = $null
$lastOut = $null
$lastBri = $null; $briOk = $true
$lastDrives = $null
$netPrev = $null; $netAt = [DateTime]::UtcNow
$lastMic = $null
$lastPriv = $null
$steamLibs = $null; $steamSeen = @{}; $steamAt = [DateTime]::MinValue

function Mic-Say([bool]$init) {
  $mm = [IslWatch]::MicMute()
  if ($mm -lt 0) { return }
  if ($init -or $mm -ne $script:lastMic) {
    Say ('{"kind":"mic","mute":' + $(if ($mm -eq 1) { 'true' } else { 'false' }) + ',"init":' + $(if ($init) { 'true' } else { 'false' }) + '}')
  }
  $script:lastMic = $mm
}

# Кто сейчас держит микрофон/камеру — Windows записывает это в реестр (то же, что значок микрофона в трее).
# У идущего использования LastUsedTimeStop = 0.
function Priv-Apps([string]$cap) {
  $res = New-Object System.Collections.Generic.List[string]
  $base = 'Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\' + $cap
  foreach ($hive in @([Microsoft.Win32.Registry]::CurrentUser, [Microsoft.Win32.Registry]::LocalMachine)) {
  $root = $hive.OpenSubKey($base)
  if ($null -eq $root) { continue }
  try {
    $keys = @()
    foreach ($n in $root.GetSubKeyNames()) {
      if ($n -eq 'NonPackaged') {
        $np = $root.OpenSubKey('NonPackaged')
        if ($np) { foreach ($m in $np.GetSubKeyNames()) { $keys += ,@($np, $m, $true) } }
      } else { $keys += ,@($root, $n, $false) }
    }
    foreach ($k in $keys) {
      $sk = $k[0].OpenSubKey($k[1]); if ($null -eq $sk) { continue }
      $st = $sk.GetValue('LastUsedTimeStop'); $sa = $sk.GetValue('LastUsedTimeStart'); $sk.Close()
      if ($null -ne $sa -and [long]$sa -gt 0 -and $null -ne $st -and [long]$st -eq 0) {
        if ($k[2]) { $nm = ($k[1] -split '#')[-1] -replace '\.exe$', '' }
        else { $nm = ($k[1] -split '_')[0]; $nm = ($nm -split '\.')[-1] }
        if ($nm -and -not $res.Contains($nm)) { $res.Add($nm) }
      }
    }
  } catch { }
  try { $root.Close() } catch { }
  }
  return $res
}
# Микрофон: кроме реестра, спрашиваем сам звук Windows — какие программы сейчас пишут с микрофона
$script:privDbg = 0
function Mic-Apps {
  $res = New-Object System.Collections.Generic.List[string]
  foreach ($x in (Priv-Apps 'microphone')) { if ($x -and -not $res.Contains($x)) { $res.Add($x) } }
  $pids = [IslWatch]::CapturePids()
  if ($script:privDbg -lt 3) { $script:privDbg++; Say ('{"kind":"privdbg","reg":"' + (Esc (($res) -join ',')) + '","pids":"' + (Esc $pids) + '"}') }
  if ($pids -and -not $pids.StartsWith('ERR')) {
    foreach ($id in ($pids -split ',')) {
      try { $pn = (Get-Process -Id ([int]$id) -ErrorAction Stop).ProcessName } catch { continue }
      if ($pn -eq 'audiodg' -or $pn -eq 'svchost') { continue }
      if ($pn -and -not ($res | Where-Object { $_ -ieq $pn })) { $res.Add($pn) }
    }
  }
  return $res
}

function Steam-Libs {
  $libs = New-Object System.Collections.Generic.List[string]
  try {
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Valve\Steam')
    if ($null -eq $k) { return $libs }
    $sp = [string]$k.GetValue('SteamPath'); $k.Close()
    if (-not $sp) { return $libs }
    $sp = $sp -replace '/', '\'
    $libs.Add($sp)
    $vdf = Join-Path $sp 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
      foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
        $p = $m.Groups[1].Value -replace '\\\\', '\'
        if (-not ($libs | Where-Object { $_ -ieq $p })) { $libs.Add($p) }
      }
    }
  } catch { }
  return $libs
}
function Acf-Val([string]$txt, [string]$key) {
  $m = [regex]::Match($txt, '"' + $key + '"\s+"([^"]*)"')
  if ($m.Success) { return $m.Groups[1].Value } else { return '' }
}

$tick = 0
Mic-Say $true
while ($true) {
  $tick++
  # --- команды от острова ---
  if ($CmdFile -and (Test-Path -LiteralPath $CmdFile)) {
    try {
      $cmd = ([IO.File]::ReadAllText($CmdFile)).Trim(); Remove-Item -LiteralPath $CmdFile -Force -ErrorAction SilentlyContinue
      if ($cmd -eq 'mic-toggle') { $mm = [IslWatch]::MicMute(); if ($mm -ge 0) { [IslWatch]::SetMic($mm -eq 0); Start-Sleep -Milliseconds 60; Mic-Say $false } }
      elseif ($cmd -eq 'copysel') { [IslWatch]::CopySel(); Say '{"kind":"copied"}' }
    } catch { }
  }
  # --- громкость: ~4 раза в секунду ---
  try {
    $m = $false; $v = [IslWatch]::Vol([ref]$m)
    if ($v -ge 0) {
      if ($null -ne $lastVol -and ($v -ne $lastVol -or $m -ne $lastMute)) { Say ('{"kind":"vol","v":' + $v + ',"mute":' + $(if ($m) { 'true' } else { 'false' }) + '}') }
      $lastVol = $v; $lastMute = $m
    }
  } catch { }

  if ($tick % 4 -eq 0) {
    # --- микрофон выключили/включили (кнопкой на гарнитуре, в Windows и т.п.) ---
    try { Mic-Say $false } catch { }
    # --- кто слушает микрофон / держит камеру ---
    try {
      $pm = Mic-Apps; $pc = Priv-Apps 'webcam'
      $key = ($pm -join '|') + '/' + ($pc -join '|')
      if ($key -ne $lastPriv) {
        $lastPriv = $key
        $jm = ($pm | ForEach-Object { '"' + (Esc $_) + '"' }) -join ','
        $jc = ($pc | ForEach-Object { '"' + (Esc $_) + '"' }) -join ','
        Say ('{"kind":"priv","mic":[' + $jm + '],"cam":[' + $jc + ']}')
      }
    } catch { }
    # --- устройство вывода звука: подключили наушники/колонку — Windows переключает звук на них ---
    try {
      $o = [IslWatch]::OutName()
      if ($o) {
        $oid = ($o -split "`t")[0]; $on = ($o -split "`t")[1]
        if ($null -ne $lastOut -and $oid -ne $lastOut) { Say ('{"kind":"audio","name":"' + (Esc $on) + '"}') }
        $lastOut = $oid
      }
    } catch { }
    # --- флешки и внешние диски ---
    try {
      $cur = @{}
      foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -eq 'Removable' -and $d.IsReady) { $cur[$d.Name.TrimEnd('\')] = @($d.VolumeLabel, [math]::Round($d.TotalSize / 1GB)) }
      }
      if ($null -ne $lastDrives) {
        foreach ($k in $cur.Keys) { if (-not $lastDrives.ContainsKey($k)) { Say ('{"kind":"drive","add":true,"d":"' + $k + '","label":"' + (Esc ([string]$cur[$k][0])) + '","gb":' + [int]$cur[$k][1] + '}') } }
        foreach ($k in $lastDrives.Keys) { if (-not $cur.ContainsKey($k)) { Say ('{"kind":"drive","add":false,"d":"' + $k + '","label":"' + (Esc ([string]$lastDrives[$k][0])) + '","gb":0}') } }
      }
      $lastDrives = $cur
    } catch { }
    # --- скорость сети (все включённые адаптеры, кроме петли) ---
    try {
      $rx = [long]0; $tx = [long]0
      foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($ni.OperationalStatus -ne 'Up' -or $ni.NetworkInterfaceType -eq 'Loopback' -or $ni.NetworkInterfaceType -eq 'Tunnel') { continue }
        $st = $ni.GetIPStatistics(); $rx += $st.BytesReceived; $tx += $st.BytesSent
      }
      $now = [DateTime]::UtcNow
      if ($null -ne $netPrev) {
        $dt = ($now - $netAt).TotalSeconds
        if ($dt -gt 0.3) {
          $r = [long](($rx - $netPrev[0]) / $dt); if ($r -lt 0) { $r = [long]0 }
          $t = [long](($tx - $netPrev[1]) / $dt); if ($t -lt 0) { $t = [long]0 }
          Say ('{"kind":"net","rx":' + $r + ',"tx":' + $t + '}')
        }
      }
      $netPrev = @($rx, $tx); $netAt = $now
    } catch { }
  }

  # --- загрузки Steam ---
  # Пока Steam качает/обновляет игру, у неё есть папка steamapps\downloading\<appid>: туда распаковываются файлы.
  # Прогресс: размер этой папки / BytesToStage из appmanifest (или BytesDownloaded / BytesToDownload, если Steam его обновил).
  # Папка не растёт больше 90 с — загрузка на паузе, не показываем. Папка исчезла после активной загрузки — «Готово».
  if ($tick % 8 -eq 0) {
    try {
      if ($null -eq $steamLibs -or $tick % 480 -eq 0) { $steamLibs = Steam-Libs }
      $now = [DateTime]::UtcNow; $sItems = @(); $present = @{}
      foreach ($lib in $steamLibs) {
        $sa = Join-Path $lib 'steamapps'; $dd = Join-Path $sa 'downloading'
        if (-not (Test-Path -LiteralPath $dd)) { continue }
        foreach ($dir in (New-Object IO.DirectoryInfo $dd).EnumerateDirectories()) {
          if ($dir.Name -notmatch '^\d+$') { continue }
          $key = $dir.FullName; $present[$key] = $true
          $st = $steamSeen[$key]
          if ($null -eq $st) {
            $st = @{ name = ''; size = [long]-1; sizeAt = [DateTime]::MinValue; changed = $now; got = [long]-1; act = $false }
            $acf = Join-Path $sa ('appmanifest_' + $dir.Name + '.acf')
            if (Test-Path -LiteralPath $acf) { $st.name = Acf-Val ([IO.File]::ReadAllText($acf)) 'name' }
            if (-not $st.name) { $st.name = 'AppID ' + $dir.Name }
            $steamSeen[$key] = $st
          }
          # размер папки — раз в ~4 с (у больших игр там тысячи файлов)
          if (($now - $st.sizeAt).TotalSeconds -ge 3.5) {
            $sz = [long]0
            try { foreach ($f in $dir.EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $sz += $f.Length } } catch { }
            if ($sz -ne $st.size) { $st.changed = $now }
            $st.size = $sz; $st.sizeAt = $now
          }
          $tot = [long]0; $got = [long]0; $tst = [long]0
          $acf = Join-Path $sa ('appmanifest_' + $dir.Name + '.acf')
          if (Test-Path -LiteralPath $acf) {
            $txt = [IO.File]::ReadAllText($acf)
            [long]::TryParse((Acf-Val $txt 'BytesToDownload'), [ref]$tot) | Out-Null
            [long]::TryParse((Acf-Val $txt 'BytesDownloaded'), [ref]$got) | Out-Null
            [long]::TryParse((Acf-Val $txt 'BytesToStage'), [ref]$tst) | Out-Null
          }
          if ($got -ne $st.got) { if ($st.got -ge 0) { $st.changed = $now }; $st.got = $got }
          $pct = -1.0
          if ($tst -gt 0 -and $st.size -ge 0) { $pct = [double]$st.size / $tst }
          if ($tot -gt 0 -and $got -gt 0) { $p2 = [double]$got / $tot; if ($p2 -gt $pct) { $pct = $p2 } }
          if ($pct -gt 0.99) { $pct = 0.99 }
          $idle = ($now - $st.changed).TotalSeconds
          if ($idle -lt 90) {
            $st.act = $true
            $pp = $(if ($pct -lt 0) { -1 } else { [int][Math]::Floor($pct * 100) })
            $sItems += ('{"n":"' + (Esc $st.name) + '","p":' + $pp + ',"t":' + $tot + '}')
          } else { $st.act = $false }
        }
      }
      foreach ($k in @($steamSeen.Keys)) {
        if (-not $present.ContainsKey($k)) {
          $st = $steamSeen[$k]
          if ($st.act) { Say ('{"kind":"steamDone","n":"' + (Esc ([string]$st.name)) + '"}') }
          $steamSeen.Remove($k)
        }
      }
      if ($sItems.Count -gt 0) { Say ('{"kind":"steam","items":[' + ($sItems -join ',') + ']}'); $steamAt = $now }
      elseif ($steamAt -ne [DateTime]::MinValue) { Say '{"kind":"steam","items":[]}'; $steamAt = [DateTime]::MinValue }
    } catch { }
  }

  # --- яркость (только там, где Windows её отдаёт — ноутбуки) ---
  if ($briOk -and $tick % 6 -eq 0) {
    try {
      $b = Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction Stop | Select-Object -First 1
      if ($null -eq $b) { $briOk = $false }
      else {
        $bv = [int]$b.CurrentBrightness
        if ($null -ne $lastBri -and $bv -ne $lastBri) { Say ('{"kind":"bri","v":' + $bv + '}') }
        $lastBri = $bv
      }
    } catch { $briOk = $false }
  }

  if ($tick % 40 -eq 0) {
    if ($ParentPid -gt 0 -and -not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { exit }
    [System.GC]::Collect()
  }
  Start-Sleep -Milliseconds 250
}
