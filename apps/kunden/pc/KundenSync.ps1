# KundenSync – gleicht die Kunden-App automatisch mit dem OneDrive-Ordner "Kunden-k2l" ab.
# Läuft unsichtbar im Hintergrund, startet mit Windows und prüft jede Minute:
#  - neue Handy-Sicherungen in Kunden-k2l\_Abgleich übernehmen
#  - Fotos in <Kunde>\KundenApp\Fotos ablegen
#  - Dokumentation.txt und kunde.json je Kunde aktualisieren
#  - Gesamtstand _Abgleich\kunden-aktuell.json fürs Handy schreiben
# Installieren:  KundenSync.ps1 -Install      Einmal abgleichen:  KundenSync.ps1 -Once
# Entfernen:     KundenSync.ps1 -Uninstall
param([switch]$Install, [switch]$Once, [switch]$Uninstall)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions
Add-Type -AssemblyName System.Windows.Forms
$ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$ser.MaxJsonLength = [int]::MaxValue
$ser.RecursionLimit = 256
$utf8 = New-Object System.Text.UTF8Encoding $false

$AppDir = Join-Path $env:LOCALAPPDATA 'KundenSync'
$CfgFile = Join-Path $AppDir 'config.json'
$LogFile = Join-Path $AppDir 'sync.log'
$Startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'KundenSync.lnk'
New-Item -ItemType Directory -Force -Path $AppDir | Out-Null

function Log([string]$t) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $t
  try {
    if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 1MB) { Move-Item $LogFile ($LogFile + '.alt') -Force }
    [IO.File]::AppendAllText($LogFile, $line + "`r`n", $utf8)
  } catch {}
}
function Has($d, [string]$k) { if ($null -eq $d) { return $false } if ($d -is [System.Collections.Specialized.IOrderedDictionary]) { return $d.Contains($k) } return $d.ContainsKey($k) }
function G($d, [string]$k) { if (Has $d $k) { return $d[$k] } return $null }
function Arr($x) { $l = New-Object System.Collections.ArrayList; if ($null -ne $x) { foreach ($i in @($x)) { if ($null -ne $i) { [void]$l.Add($i) } } }; return ,$l }
function NowMs { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
function Num($x) { if ($null -eq $x) { return [double]0 } try { return [double]$x } catch { return [double]0 } }
function ReadText([string]$p) { [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
function WriteIfChanged([string]$p, [string]$t) {
  if ((Test-Path -LiteralPath $p) -and ((ReadText $p) -ceq $t)) { return $false }
  [IO.File]::WriteAllText($p, $t, $utf8); return $true
}

# ---------- OneDrive-Ordner Kunden-k2l finden ----------
function Get-Root {
  if (Test-Path $CfgFile) {
    try { $c = $ser.DeserializeObject((ReadText $CfgFile)); $r = G $c 'root'; if ($r -and (Test-Path -LiteralPath $r)) { return $r } } catch {}
  }
  foreach ($c in @((Join-Path $env:USERPROFILE 'OneDrive - K2L Nürnberg GmbH\Dokumente\K2L-JM\Kunden-k2l'), $(if ($env:OneDriveCommercial) { Join-Path $env:OneDriveCommercial 'Dokumente\K2L-JM\Kunden-k2l' }))) {
    if ($c -and (Test-Path -LiteralPath $c)) { Save-Root $c; return $c }
  }
  $bases = @($env:OneDriveCommercial, $env:OneDrive) + @(Get-ChildItem $env:USERPROFILE -Directory -Filter 'OneDrive*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  foreach ($b in ($bases | Where-Object { $_ } | Select-Object -Unique)) {
    $hit = Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(kunden[-_ ]?k2l|k2l[-_ ]?kunden)$' } | Select-Object -First 1
    if (-not $hit) { $hit = Get-ChildItem -LiteralPath $b -Directory -Depth 2 -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(kunden[-_ ]?k2l|k2l[-_ ]?kunden)$' } | Select-Object -First 1 }
    if ($hit) { Save-Root $hit.FullName; return $hit.FullName }
  }
  if ($Install -or $Once) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Bitte den OneDrive-Ordner "Kunden-k2l" wählen'
    if ($dlg.ShowDialog() -eq 'OK') { Save-Root $dlg.SelectedPath; return $dlg.SelectedPath }
  }
  return $null
}
function Save-Root([string]$r) { [IO.File]::WriteAllText($CfgFile, $ser.Serialize(@{ root = $r }), $utf8) }

# ---------- gleiche Logik wie in der Kunden-App ----------
function NormN([string]$n) {
  $s = ([string]$n).ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD)
  $s = -join ($s.ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })
  $s = [regex]::Replace($s, '\b(kanzlei|rechtsanwalte?|rechtsanwaltin(nen)?|anwaltskanzlei|ra|und|partner|kollegen|gbr|mbb|partg|gmbh|dr|prof)\b', '')
  return [regex]::Replace($s, '[^a-z0-9]', '')
}
function Merge($a, $b) {
  $del = @{}
  foreach ($src in @((G $a 'deleted'), (G $b 'deleted'))) { if ($src) { foreach ($k in @($src.Keys)) { $v = Num $src[$k]; if (-not $del.ContainsKey($k) -or $v -gt $del[$k]) { $del[$k] = $v } } } }
  $m = [ordered]@{}
  foreach ($x in (@(Arr (G $a 'kunden')) + @(Arr (G $b 'kunden')))) {
    $id = [string](G $x 'id'); if (-not $id) { continue }
    if (-not $m.Contains($id) -or (Num (G $x 'u')) -gt (Num (G $m[$id] 'u'))) { $m[$id] = $x }
  }
  $out = New-Object System.Collections.ArrayList
  foreach ($x in $m.Values) { $id = [string](G $x 'id'); if (-not ($del.ContainsKey($id) -and $del[$id] -ge (Num (G $x 'u')))) { [void]$out.Add($x) } }
  $ds = [ordered]@{}; foreach ($k in ($del.Keys | Sort-Object)) { $ds[$k] = $del[$k] }
  return [ordered]@{ v = 1; kunden = $out; deleted = $ds }
}
$TYP = @{ pc = 'PC'; notebook = 'Notebook'; server = 'Server'; nas = 'NAS'; firewall = 'Firewall'; switch = 'Switch'; drucker = 'Drucker'; telefon = 'Telefonanlage'; sonst = 'Sonstiges' }
function De($d) { if (-not $d) { return '' } $p = ([string]$d).Substring(0, [Math]::Min(10, ([string]$d).Length)).Split('-'); [array]::Reverse($p); return ($p -join '.') }
function J { param([object[]]$p) (($p | Where-Object { $_ }) -join ' ') }
function Doku($k) {
  $L = New-Object System.Collections.Generic.List[string]
  $L.Add('IT-DOKUMENTATION – ' + (G $k 'name')); $L.Add('Stand: ' + (Get-Date -Format 'dd.MM.yyyy')); $L.Add('')
  $L.Add('Adresse: ' + ((@((G $k 'strasse'), (G $k 'ort')) | Where-Object { $_ }) -join ', '))
  $tel = G $k 'tel'; $mail = G $k 'mail'; if (-not $tel) { $tel = '–' }; if (-not $mail) { $mail = '–' }
  $L.Add("Telefon: $tel · E-Mail: $mail"); $L.Add(''); $L.Add('ANSPRECHPARTNER')
  foreach ($c in (Arr (G $k 'kontakte'))) { $r = G $c 'rolle'; $L.Add(('- ' + (G $c 'name') + $(if ($r) { " ($r)" } else { '' }) + ' ' + (G $c 'tel') + ' ' + (G $c 'mail')).Trim()) }
  $L.Add(''); $L.Add('SOFTWARE & DIENSTE')
  $sw = G $k 'sw'
  foreach ($e in @(@('RA-MICRO', 'ramicro'), @('Office/M365', 'office'), @('Datensicherung', 'backup'), @('Fernwartung', 'fernwartung'), @('Telefonie', 'telefonie'), @('Firewall', 'firewall'), @('Virenschutz', 'av'))) {
    $v = G $sw $e[1]; if (-not $v) { $v = '–' }; $L.Add('- ' + $e[0] + ': ' + $v)
  }
  $NETZ = @(@('subnetz','Subnetz'), @('gateway','Gateway'), @('internet','Internet / Provider'), @('m365','Microsoft 365 (Tenant)'), @('ramicroPfad','RA-MICRO-Pfad'), @('starface','STARFACE'), @('sicherungZiel','Sicherungsziel'), @('vorort','Zugang vor Ort'))
  $AUSST = @('Server','NAS','Firewall','USV','WLAN','Switch','Drucker/Scanner','STARFACE','RA-MICRO','Microsoft 365','Externe Datensicherung','Virenschutz','Riverbird-Fernwartung','Passwörter in KeePassXC','Netzwerkplan')
  $nz = G $k 'netz'; $L.Add(''); $L.Add('NETZWERK & INFOS')
  foreach ($e in $NETZ) { $v = G $nz $e[0]; if ($v) { $L.Add('- ' + $e[1] + ': ' + $v) } }
  $bl = G (G $k 'backup') 'letzte'; $L.Add('- Letzte Datensicherung: ' + $(if ($bl) { De $bl } else { '–' }))
  $au = G $k 'ausst'; $n = @($AUSST | Where-Object { G $au $_ }).Count
  $L.Add(''); $L.Add('AUSSTATTUNG (' + [Math]::Round($n * 100 / $AUSST.Count) + ' %)')
  foreach ($x in $AUSST) { $L.Add('- [' + $(if (G $au $x) { 'x' } else { ' ' }) + '] ' + $x) }
  $L.Add(''); $L.Add('GERÄTE')
  foreach ($d in (Arr (G $k 'geraete'))) {
    $t = $TYP[[string](G $d 'typ')]; if (-not $t) { $t = 'Sonstiges' }
    $parts = @((G $d 'name'), (J @((G $d 'hersteller'), (G $d 'modell'))), $(if (G $d 'ip') { '[' + (G $d 'ip') + ']' }), (G $d 'os'),
      $(if (G $d 'ver') { 'Version ' + (G $d 'ver') }), $(if (G $d 'mac') { 'MAC ' + (G $d 'mac') }), $(if (G $d 'sn') { 'S/N ' + (G $d 'sn') }),
      $(if (G $d 'user') { 'Benutzer ' + (G $d 'user') }), (G $d 'standort'), $(if (G $d 'geaendert') { '(geändert ' + (De (G $d 'geaendert')) + ')' }))
    $L.Add(('- ' + $t + ': ' + (J $parts)) -replace '\s+', ' ')
  }
  $done = @(Arr (G $k 'tickets') | ForEach-Object { G $_ 'done' } | Where-Object { $_ } | Sort-Object)
  $L.Add(''); $L.Add('Letzte Wartung: ' + $(if ($done.Count) { De $done[-1] } else { '–' }))
  $no = G $k 'notiz'; if ($no) { $L.Add(''); $L.Add('NOTIZEN'); $L.Add([string]$no) }
  $nts = Arr (G $k 'notizen')
  if ($nts.Count) { $L.Add(''); $L.Add('EINSÄTZE')
    foreach ($n in ($nts | Select-Object -First 30)) {
      $m = [int](Num (G $n 'min')); $dur = $(if ($m) { ' (' + [Math]::Floor($m / 60) + ':' + ($m % 60).ToString('00') + ' h)' } else { '' })
      $al = @(Arr (G $n 'ausl') | ForEach-Object { ('{0:0.00} € {1}' -f (Num (G $_ 'b')), (G $_ 't')) }) -join ', '
      $L.Add((('- ' + (De (G $n 'datum')) + ' ' + (G $n 'von') + '–' + (G $n 'bis') + $dur + ' ' + (G $n 'wer') + ': ' + (G $n 'text') + $(if ($al) { ' | Auslagen: ' + $al } else { '' })) -replace '\s+', ' '))
    } }
  $log = Arr (G $k 'log')
  if ($log.Count) { $L.Add(''); $L.Add('ÄNDERUNGEN'); foreach ($l in ($log | Select-Object -First 30)) { $L.Add('- ' + (De (G $l 'd')) + ': ' + (G $l 't')) } }
  return (($L -join "`r`n") -replace "`r?`n", "`r`n")
}
function SafeName([string]$n) { $s = [regex]::Replace([string]$n, '[\\/:*?"<>|]', '_').Trim().TrimEnd('.'); if (-not $s) { $s = 'Kunde' }; return $s }

# ---------- ein Abgleich ----------
function Sync-Once([string]$root) {
  $ab = Join-Path $root '_Abgleich'; New-Item -ItemType Directory -Force -Path $ab | Out-Null
  $done = Join-Path $ab 'verarbeitet'
  $aktuell = Join-Path $ab 'kunden-aktuell.json'
  $D = [ordered]@{ v = 1; kunden = (New-Object System.Collections.ArrayList); deleted = [ordered]@{} }
  $prev = ''
  if (Test-Path -LiteralPath $aktuell) {
    try { $j = $ser.DeserializeObject((ReadText $aktuell)); if ((G $j 'daten')) { $D = Merge $D (G $j 'daten'); $prev = $ser.Serialize($D) } } catch { Log ('kunden-aktuell.json nicht lesbar: ' + $_.Exception.Message) }
  }
  $fotosNeu = @{}; $imp = 0
  # 1) Handy-Sicherungen übernehmen (nur fertig hochgeladene Dateien)
  foreach ($f in @(Get-ChildItem -LiteralPath $ab -File -Filter 'kunden*.json' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'kunden-aktuell.json' -and $_.LastWriteTime -lt (Get-Date).AddSeconds(-15) })) {
    try {
      $j = $ser.DeserializeObject((ReadText $f.FullName))
      if ((G $j 'app') -ne 'Kunden' -or -not (G $j 'daten')) { continue }
      $D = Merge $D (G $j 'daten')
      $fo = G $j 'fotos'; if ($fo) { foreach ($id in @($fo.Keys)) { $fotosNeu[$id] = $fo[$id] } }
      New-Item -ItemType Directory -Force -Path $done | Out-Null
      Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force
      $imp++; Log ('Handy-Sicherung übernommen: ' + $f.Name)
    } catch { Log ('Überspringe ' + $f.Name + ' (noch nicht fertig?): ' + $_.Exception.Message) }
  }
  # 2) Kundenordner zuordnen (wie in der App)
  $kunden = $D['kunden']
  foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^[_.~]' })) {
    $n = $dir.Name
    $k = $kunden | Where-Object { (G $_ 'ordner') -eq $n } | Select-Object -First 1
    if (-not $k) { $nn = NormN $n; if ($nn) { $k = $kunden | Where-Object { -not (G $_ 'ordner') -and (NormN (G $_ 'name')) -eq $nn } | Select-Object -First 1 } }
    $kf = Join-Path $dir.FullName 'KundenApp\kunde.json'
    if (Test-Path -LiteralPath $kf) {
      try {
        $fk = $ser.DeserializeObject((ReadText $kf)); $fid = [string](G $fk 'id')
        if ($fid -and -not ((Has $D['deleted'] $fid) -and (Num $D['deleted'][$fid]) -ge (Num (G $fk 'u')))) {
          $ex = $kunden | Where-Object { (G $_ 'id') -eq $fid } | Select-Object -First 1
          if (-not $ex) { [void]$kunden.Add($fk); $k = $fk } elseif ((Num (G $fk 'u')) -gt (Num (G $ex 'u'))) { [void]$kunden.Remove($ex); [void]$kunden.Add($fk); $k = $fk }
        }
      } catch {}
    }
    if (-not $k) {
      $k = [ordered]@{ id = ('pc' + [guid]::NewGuid().ToString('N').Substring(0, 10)); name = $n; ordner = $n; kontakte = @(); geraete = @(); tickets = @(); fotos = @(); sw = [ordered]@{}; intervall = 1; u = (NowMs) }
      [void]$kunden.Add($k); Log ('Neuer Kunde aus Ordner: ' + $n)
    }
    if (-not (G $k 'ordner')) { $k['ordner'] = $n; $k['u'] = (NowMs) }
  }
  # 3) je Kunde Doku, Daten und Fotos schreiben
  $imPC = New-Object System.Collections.ArrayList; $neuF = 0; $docs = 0
  foreach ($k in @($kunden)) {
    $on = G $k 'ordner'; if (-not $on) { $on = SafeName (G $k 'name'); $k['ordner'] = $on }
    $app = Join-Path (Join-Path $root $on) 'KundenApp'; New-Item -ItemType Directory -Force -Path $app | Out-Null
    $fotos = Arr (G $k 'fotos')
    if ($fotos.Count) {
      $fd = Join-Path $app 'Fotos'; New-Item -ItemType Directory -Force -Path $fd | Out-Null
      foreach ($fo in $fotos) {
        $id = [string](G $fo 'id'); if (-not $id) { continue }
        $p = Join-Path $fd ($id + '.jpg')
        if (-not (Test-Path -LiteralPath $p) -and $fotosNeu.ContainsKey($id)) {
          try { $b64 = ([string]$fotosNeu[$id]).Split(',')[1]; [IO.File]::WriteAllBytes($p, [Convert]::FromBase64String($b64)); $neuF++ } catch { Log ('Foto ' + $id + ' fehlerhaft') }
        }
        if ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 0) { [void]$imPC.Add($id) }
      }
    }
    $dats = Arr (G $k 'dateien')
    if ($dats.Count) {
      $dd = Join-Path $app 'Dokumente'; New-Item -ItemType Directory -Force -Path $dd | Out-Null
      foreach ($fo in $dats) {
        $id = [string](G $fo 'id'); if (-not $id) { continue }
        $p = Join-Path $dd ((SafeName ([string](G $fo 'datum') + '_' + [string](G $fo 'name'))))
        if (-not (Test-Path -LiteralPath $p) -and $fotosNeu.ContainsKey($id)) {
          try { $b64 = ([string]$fotosNeu[$id]).Split(',')[1]; [IO.File]::WriteAllBytes($p, [Convert]::FromBase64String($b64)); $neuF++ } catch { Log ('Dokument ' + $id + ' fehlerhaft') }
        }
        if ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 0) { [void]$imPC.Add($id) }
      }
    }
    if (WriteIfChanged (Join-Path $app 'Dokumentation.txt') (Doku $k)) { $docs++ }
    [void](WriteIfChanged (Join-Path $app 'kunde.json') ($ser.Serialize($k)))
  }
  # 4) Gesamtstand fürs Handy (ohne Fotos – die liegen jetzt in OneDrive)
  $daten = [ordered]@{ v = 1; kunden = $kunden; deleted = $D['deleted'] }
  $dj = $ser.Serialize($daten)
  $oldPc = ''; if (Test-Path -LiteralPath $aktuell) { try { $oldPc = $ser.Serialize((G ($ser.DeserializeObject((ReadText $aktuell))) 'imPC')) } catch {} }
  if ($dj -cne $prev -or $ser.Serialize($imPC) -cne $oldPc) {
    $out = '{"app":"Kunden","v":1,"exportiert":' + $ser.Serialize((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')) + ',"daten":' + $dj + ',"fotos":{},"imPC":' + $ser.Serialize($imPC) + '}'
    [IO.File]::WriteAllText($aktuell, $out, $utf8)
    Log ("Abgleich: $imp Handy-Sicherung(en), $neuF neue Fotos, $docs Doku(s) aktualisiert, $($kunden.Count) Kunden")
  }
}

# ---------- Installieren / Entfernen ----------
if ($Uninstall) {
  Remove-Item $Startup -Force -ErrorAction SilentlyContinue
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*KundenSync.ps1*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
  [System.Windows.Forms.MessageBox]::Show('KundenSync wurde entfernt. Deine Daten in OneDrive bleiben erhalten.', 'KundenSync') | Out-Null
  exit
}
if ($Install) {
  $root = Get-Root
  if (-not $root) { [System.Windows.Forms.MessageBox]::Show('Ordner "Kunden-k2l" nicht gefunden. Abbruch.', 'KundenSync') | Out-Null; exit 1 }
  $target = Join-Path $AppDir 'KundenSync.ps1'
  if ($PSCommandPath -ne $target) { Copy-Item -LiteralPath $PSCommandPath -Destination $target -Force }
  Unblock-File -LiteralPath $target -ErrorAction SilentlyContinue
  $ws = New-Object -ComObject WScript.Shell; $lnk = $ws.CreateShortcut($Startup)
  $lnk.TargetPath = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $lnk.Arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $target + '"'
  $lnk.WindowStyle = 7; $lnk.Description = 'Kunden-App mit OneDrive abgleichen'; $lnk.Save()
  try { Sync-Once $root } catch { Log ('Erster Abgleich fehlgeschlagen: ' + $_.Exception.Message) }
  Start-Process -FilePath $lnk.TargetPath -ArgumentList $lnk.Arguments -WindowStyle Hidden
  [System.Windows.Forms.MessageBox]::Show("KundenSync ist installiert ✓`n`nOrdner: $root`n`nEs startet ab jetzt automatisch mit Windows und gleicht jede Minute ab.`nProtokoll: $LogFile", 'KundenSync') | Out-Null
  exit
}

# ---------- Hintergrund-Betrieb ----------
$mutex = New-Object System.Threading.Mutex($false, 'Local\KundenSync')
if (-not $mutex.WaitOne(0)) { exit }   # läuft schon
$root = Get-Root
if (-not $root) { Log 'Ordner Kunden-k2l nicht gefunden – bitte KundenSync neu installieren.'; exit 1 }
Log ('Gestartet, Ordner: ' + $root)
do {
  try { Sync-Once $root } catch { Log ('Fehler: ' + $_.Exception.Message) }
  if ($Once) { break }
  Start-Sleep -Seconds 60
} while ($true)
