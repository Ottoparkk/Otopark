#Requires -Version 5.1
<#
  Otopark kapı bilgisayarı denetimi (Windows 11'e geçişten sonra, 30.11.2026).

  Ne yapar: köprünün (OtoparkKamera.exe) ihtiyaç duyduğu her şeyi denetler ve
  30.11 sabahı (06:00-08:59) ile 11:00-11:15 kliplerini, plaka kırpıklarını ve
  günlük satırlarını kanıt olarak toplar. Sistemde HİÇBİR ŞEY değiştirmez,
  hiçbir dosya silmez. Sonuç Masaüstünde:

      otopark-denetim-<tarih>\rapor.txt   (Not Defteri'nde açılır)
      otopark-denetim-<tarih>\kanit\      (klipler, kırpıklar, günlükler)
      otopark-denetim-<tarih>\otopark-denetim-<tarih>.zip  (bunu gönderin)

  Çalıştırma (Başlat'a sağ tık → Terminal (Yönetici)):

      powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\Desktop\denetim.ps1"

  Bu dosyayı OtoparkKamera klasörüne KOYMAYIN: o klasörde yabancı bir dosya
  olursa sonraki kurulum klasör izinlerini kilitlemeyi atlar.

  Sırlar (kamera şifresi, KAMERA_SECRET, sunucu adresi) rapora ve zipe girmez:
  adı SECRET|URL|SIFRE|PASS|KEY|ANAHTAR|RTSP|TOKEN içeren ayarlar *** olur, o
  değerler ve adreslerdeki şifreler her satırda ayrıca *** ile değiştirilir.

  -ExeYok: köprü exe'sini ve canlı sistem yoklamalarını atlar (test_denetim.py).
#>
param(
  [string]$Kok = (Join-Path $env:ProgramData 'Otopark'),
  [string]$Cikis = '',
  [string]$Gun = '2026-11-30',
  [string]$Pencereler = '06:00-08:59,11:00-11:15',
  [string]$Plaka = '35CLS67',
  [switch]$ExeYok,
  [switch]$NotepadYok
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$Bom = New-Object System.Text.UTF8Encoding($true)
$Inv = [Globalization.CultureInfo]::InvariantCulture
$Simdi = Get-Date

if (-not $Cikis) {
  $Cikis = Join-Path ([Environment]::GetFolderPath('Desktop')) ('otopark-denetim-' + $Simdi.ToString('yyyyMMdd-HHmm'))
}
$Kanit = Join-Path $Cikis 'kanit'
[void](New-Item -ItemType Directory -Force -Path $Kanit)

$Sonuclar = New-Object System.Collections.Generic.List[object]
$Ayrinti = New-Object System.Collections.Generic.List[string]
$script:Sirlar = @()

# ---------------------------------------------------------------- yardımcılar
function Gizle([string]$m) {
  if ($null -eq $m) { return '' }
  # Herhangi bir adresteki kullanıcı:şifre@ → kullanıcı:***@
  $m = [regex]::Replace($m, '(?i)\b([a-z][a-z0-9+.\-]*://[^:/@\s]*):([^@\s]*)@', '$1:***@')
  foreach ($s in $script:Sirlar) { $m = $m.Replace($s, '***') }
  # Ayar dosyası yoksa da sunucu adı (proje kimliği) günlükten çıkmasın.
  $m = [regex]::Replace($m, '(?i)\b[a-z0-9-]+\.supabase\.(co|in)\b', '***')
  return $m
}

$Sira = @{ 'HATA' = 0; 'UYARI' = 1; 'TAMAM' = 2 }
function Ekle([string]$seviye, [string]$baslik, [string]$ayr) {
  $Sonuclar.Add([pscustomobject]@{ S = $seviye; N = $Sonuclar.Count; Satir =('[{0}] {1}: {2}' -f $seviye, $baslik, (Gizle $ayr)) })
}

function Bolum([string]$ad, $metin) {
  $Ayrinti.Add('')
  $Ayrinti.Add('===== ' + $ad + ' =====')
  foreach ($s in @($metin)) {
    foreach ($l in ([string]$s -split "`r?`n")) { $Ayrinti.Add((Gizle $l)) }
  }
}

function Dene([string]$baslik, [scriptblock]$b) {
  try { & $b } catch { Ekle 'UYARI' $baslik ('denetlenemedi: ' + $_.Exception.Message) }
}

# Köprü günlüğe yazarken de okunabilsin (paylaşımlı okuma).
function SatirlariOku([string]$f) {
  $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read,
    ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
  try {
    $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8, $true)
    $t = $sr.ReadToEnd()
  } finally { $fs.Dispose() }
  if ($t.EndsWith("`n")) { $t = $t.TrimEnd("`r", "`n") }
  return ,($t -split "`r?`n")
}

function YaziyaYaz([string]$yol, $satirlar) {
  [IO.File]::WriteAllLines($yol, [string[]]@($satirlar | ForEach-Object { Gizle ([string]$_) }), $Bom)
}

function KlasorOzet([string]$yol) {
  if (-not (Test-Path -LiteralPath $yol)) { return 'yok' }
  $d = @(Get-ChildItem -LiteralPath $yol -File -Recurse -ErrorAction SilentlyContinue)
  if ($d.Count -eq 0) { return 'boş' }
  $mb = [math]::Round(($d | Measure-Object Length -Sum).Sum / 1MB, 1)
  $s = $d | Sort-Object LastWriteTime
  return ('{0} dosya, {1} MB, en eski {2}, en yeni {3}' -f $d.Count, $mb,
    $s[0].LastWriteTime.ToString('dd.MM HH:mm'), $s[-1].LastWriteTime.ToString('dd.MM HH:mm'))
}

function AclDenetle([string]$baslik, [string]$yol, [string[]]$izinli) {
  $a = Get-Acl -LiteralPath $yol
  $kimler = @(foreach ($r in $a.Access) {
    try { $sid = $r.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value }
    catch { $sid = [string]$r.IdentityReference }
    [pscustomobject]@{ Sid = $sid; Ad = [string]$r.IdentityReference; Hak = [string]$r.FileSystemRights }
  })
  $fazla = @($kimler | Where-Object { $izinli -notcontains $_.Sid })
  $liste = ($kimler | ForEach-Object { $_.Ad + ' (' + $_.Hak + ')' }) -join '; '
  if ($fazla.Count -gt 0 -or -not $a.AreAccessRulesProtected) {
    Ekle 'HATA' $baslik ('izinler kurulumdakinden farklı — ' + $liste)
  } else {
    Ekle 'TAMAM' $baslik ('yalnızca ' + $liste)
  }
}

function ExeCalistir([string]$exe, [string]$arg, [int]$sn) {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $psi.Arguments = $arg
  $psi.WorkingDirectory = Split-Path -Parent $exe
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
  $p = [Diagnostics.Process]::Start($psi)
  $p.StandardInput.Close()          # "Enter'a basın" beklemesi hemen geçer
  $o = $p.StandardOutput.ReadToEndAsync()
  $e = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit($sn * 1000)) {
    try { $p.Kill() } catch { }
    return [pscustomobject]@{ Kod = $null; Metin = "$sn sn içinde bitmedi" }
  }
  $p.WaitForExit()
  return [pscustomobject]@{ Kod = $p.ExitCode; Metin = ($o.Result + $e.Result) }
}

function TcpAcik([string]$h, [int]$port) {
  $c = New-Object Net.Sockets.TcpClient
  try {
    $t = $c.ConnectAsync($h, $port)
    return ($t.Wait(3000) -and $c.Connected)
  } catch { return $false } finally { $c.Dispose() }
}

# "dd.MM HH:mm:ss" günlük satırının zamanı (yıl yazılmıyor: gelecekteyse geçen yıl).
function SatirZamani([string]$l) {
  if ($l -notmatch '^(\d\d)\.(\d\d) (\d\d):(\d\d):(\d\d)') { return $null }
  try {
    $z = New-Object DateTime($Simdi.Year, [int]$Matches[2], [int]$Matches[1], [int]$Matches[3], [int]$Matches[4], [int]$Matches[5])
    if ($z -gt $Simdi.AddDays(1)) { $z = $z.AddYears(-1) }
    return $z
  } catch { return $null }
}

# ------------------------------------------------------------------ yönetici
$Yonetici = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $ExeYok -and -not $Yonetici) {
  Ekle 'HATA' 'Yönetici' 'betik yönetici olarak çalışmadı — Defender, görev ve bazı klasörler okunamaz. Terminal (Yönetici) ile tekrar çalıştırın.'
}

# ------------------------------------------------------------------ ayarlar
$AyarYolu = Join-Path $Kok 'kopru-ortak.json'
$GizliAd = 'SECRET|URL|SIFRE|PASS|KEY|ANAHTAR|RTSP|TOKEN'
$Ayar = $null
$KameraIp = '192.168.50.20'
$Webhook = ''
if (Test-Path -LiteralPath $AyarYolu) {
  try { $Ayar = [IO.File]::ReadAllText($AyarYolu, [Text.Encoding]::UTF8) | ConvertFrom-Json }
  catch { Ekle 'HATA' 'Ayar dosyası' 'kopru-ortak.json okunamadı (JSON bozuk) — kurulumu yeniden çalıştırın' }
} else {
  Ekle 'HATA' 'Ayar dosyası' ("kopru-ortak.json yok ($AyarYolu) — Windows geçişinde silinmiş olabilir; yeni kurulum kodu gerekir")
}

if ($Ayar) {
  $sir = New-Object System.Collections.Generic.List[string]
  foreach ($p in $Ayar.PSObject.Properties) {
    if ($p.Name -notmatch $GizliAd) { continue }
    $v = [string]$p.Value
    if ($v) { $sir.Add($v) }
    $u = $null
    if ([Uri]::TryCreate($v, [UriKind]::Absolute, [ref]$u)) {
      if ($u.Host -and $u.Host -notmatch '^\d+\.\d+\.\d+\.\d+$') { $sir.Add($u.Host) }
      if ($u.UserInfo -match ':(.+)$') { $sir.Add($Matches[1]); $sir.Add([Uri]::UnescapeDataString($Matches[1])) }
    }
  }
  $script:Sirlar = @($sir | Where-Object { $_ -and $_.Length -ge 4 } | Select-Object -Unique |
      Sort-Object -Property @{ Expression = { $_.Length }; Descending = $true })

  $u = $null
  if ($Ayar.RTSP_URL -and [Uri]::TryCreate([string]$Ayar.RTSP_URL, [UriKind]::Absolute, [ref]$u)) { $KameraIp = $u.Host }
  $Webhook = [string]$Ayar.WEBHOOK_URL

  $gor = foreach ($p in $Ayar.PSObject.Properties) {
    if ($p.Name -match $GizliAd) { '{0} = ***' -f $p.Name } else { '{0} = {1}' -f $p.Name, $p.Value }
  }
  Bolum 'Ayarlar (kopru-ortak.json, gizliler ***)' $gor
  $eksik = @()
  if ([string]$Ayar.YON -ne 'ORTAK') { $eksik += "YON=$($Ayar.YON) (ORTAK bekleniyor)" }
  if ([string]$Ayar.KLIP -ne '1') { $eksik += 'KLIP kapalı (klip yazılmaz)' }
  if (-not $Ayar.KAMERA_SECRET) { $eksik += 'KAMERA_SECRET yok' }
  if (-not $Ayar.RTSP_URL) { $eksik += 'RTSP_URL yok' }
  if (-not $Webhook) { $eksik += 'WEBHOOK_URL yok' }
  if ($eksik.Count) { Ekle 'UYARI' 'Ayar dosyası' ($eksik -join '; ') }
  else { Ekle 'TAMAM' 'Ayar dosyası' ('var; YON=ORTAK, KLIP=1, kamera ' + $KameraIp) }
}
if (Test-Path -LiteralPath $AyarYolu) {
  Dene 'Ayar dosyası izinleri' { AclDenetle 'Ayar dosyası izinleri' $AyarYolu @('S-1-5-18', 'S-1-5-32-544') }
}
$Kayit = Join-Path $Kok 'kayit'
if (Test-Path -LiteralPath $Kayit) {
  Dene 'Kayıt klasörü izinleri' { AclDenetle 'Kayıt klasörü izinleri' $Kayit @('S-1-5-18', 'S-1-5-32-544') }
}
$diger = @(Get-ChildItem -LiteralPath $Kok -Filter 'kopru*.json' -File -ErrorAction SilentlyContinue | ForEach-Object Name)
Bolum 'ProgramData\Otopark' @(
  ('Ayar dosyaları: ' + ($diger -join ', ')),
  ('klipler      : ' + (KlasorOzet (Join-Path $Kok 'klipler'))),
  ('plaka-kirpik : ' + (KlasorOzet (Join-Path $Kok 'plaka-kirpik'))),
  ('ov-onbellek  : ' + (KlasorOzet (Join-Path $Kok 'ov-onbellek'))),
  ('kayit        : ' + (KlasorOzet $Kayit))
)

# Gönderim kutusu: dolu olması, sunucuya ulaşamayan olaylar demek.
$Giden = Join-Path $Kayit 'giden-ortak'
if (Test-Path -LiteralPath $Giden) {
  $g = @(Get-ChildItem -LiteralPath $Giden -File -ErrorAction SilentlyContinue)
  $bek = @($g | Where-Object { $_.Extension -eq '.json' }).Count
  $boz = @($g | Where-Object { $_.Extension -eq '.bozuk' }).Count
  $tmp = @($g | Where-Object { $_.Extension -eq '.tmp' }).Count
  $m = "$bek bekleyen, $boz bozuk, $tmp yarım"
  if ($bek -gt 5 -or $boz -gt 0) { Ekle 'UYARI' 'Gönderim kutusu' ($m + ' — olaylar sunucuya gitmemiş') }
  else { Ekle 'TAMAM' 'Gönderim kutusu' $m }
} else { Ekle 'TAMAM' 'Gönderim kutusu' 'boş (klasör yok)' }

# ------------------------------------------------------------------ Windows
$Yukseltme = $null
if (-not $ExeYok) {
  Dene 'Windows' {
    $os = Get-CimInstance Win32_OperatingSystem
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $script:Yukseltme = $os.InstallDate
    $acik = $Simdi - $os.LastBootUpTime
    $m = '{0} {1}, derleme {2}.{3}; kurulum/yükseltme {4}; açık {5} sa {6} dk' -f $os.Caption, $cv.DisplayVersion,
      $cv.CurrentBuildNumber, $cv.UBR, $os.InstallDate.ToString('dd.MM.yyyy HH:mm'), [int][math]::Floor($acik.TotalHours), $acik.Minutes
    if ([int]$cv.CurrentBuildNumber -ge 22000) { Ekle 'TAMAM' 'Windows' $m } else { Ekle 'UYARI' 'Windows' ('Windows 11 değil: ' + $m) }
  }
  Dene 'Bekleyen yeniden başlatma' {
    $bek = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
           (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    if ($bek) { Ekle 'UYARI' 'Bekleyen yeniden başlatma' 'Windows güncellemesi yeniden başlatma bekliyor — gece kendiliğinden yeniden başlayabilir' }
    else { Ekle 'TAMAM' 'Bekleyen yeniden başlatma' 'yok' }
  }
  Dene 'Hızlı başlatma' {
    $h = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled
    if ($h -eq 1) { Ekle 'UYARI' 'Hızlı başlatma' 'açık — Kapat/Aç sonrası köprünün kendiliğinden başladığı ayrıca denenmeli (açılış görevi hızlı başlatmada tetiklenmeyebilir)' }
    else { Ekle 'TAMAM' 'Hızlı başlatma' 'kapalı' }
  }
  Dene 'Uzaktan erişim' {
    $r = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'rustdesk' -or $_.DisplayName -match 'RustDesk' })
    if ($r.Count -eq 0) { Ekle 'UYARI' 'Uzaktan erişim' 'RustDesk hizmeti yok — uzaktan bağlanılamaz' }
    else {
      $m = ($r | ForEach-Object { '{0}: {1}, {2}' -f $_.DisplayName, $_.Status, $_.StartType }) -join '; '
      if (@($r | Where-Object { $_.Status -eq 'Running' }).Count) { Ekle 'TAMAM' 'Uzaktan erişim' $m } else { Ekle 'UYARI' 'Uzaktan erişim' $m }
    }
  }

  # ---------------------------------------------------------- engelleyiciler
  Dene 'Akıllı Uygulama Denetimi' {
    $sac = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState
    switch ($sac) {
      0 { Ekle 'TAMAM' 'Akıllı Uygulama Denetimi' 'kapalı' }
      1 { Ekle 'HATA' 'Akıllı Uygulama Denetimi' 'AÇIK — imzasız OtoparkKamera.exe engellenir' }
      2 { Ekle 'UYARI' 'Akıllı Uygulama Denetimi' 'değerlendirme kipinde — Windows kendiliğinden açabilir; açılırsa köprü engellenir' }
      default { Ekle 'TAMAM' 'Akıllı Uygulama Denetimi' 'bu Windows''ta yok' }
    }
  }
  Dene 'Defender' {
    $tespit = @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { (@($_.Resources) -join ' ') -match 'Otopark' })
    if ($tespit.Count) {
      Ekle 'HATA' 'Defender' ("Otopark dosyalarında $($tespit.Count) tespit — Koruma geçmişine bakın")
      Bolum 'Defender tespitleri' ($tespit | ForEach-Object { '{0}  {1}  {2}' -f $_.InitialDetectionTime, $_.ThreatID, (@($_.Resources) -join ' | ') })
    } else { Ekle 'TAMAM' 'Defender' 'Otopark dosyalarında tespit yok' }
    $pref = Get-MpPreference
    if ($pref.EnableControlledFolderAccess -eq 1) { Ekle 'UYARI' 'Denetimli klasör erişimi' 'açık — köprünün yazması engellenebilir' }
    else { Ekle 'TAMAM' 'Denetimli klasör erişimi' 'kapalı' }
  }
  Dene 'Bellek bütünlüğü' {
    $hv = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction SilentlyContinue).Enabled
    $hal = 'kapalı'; if ($hv -eq 1) { $hal = 'açık' }
    Ekle 'TAMAM' 'Bellek bütünlüğü' ($hal + ' (yalnızca bilgi; grafik sürücüsü sorununda bakılır)')
  }
}

# ------------------------------------------------------------------ görev
$Exe = $null
if (-not $ExeYok) {
  Dene 'Otomatik başlatma görevi' {
    $gorevler = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskName -like 'Otopark Kamera Koprusu*' })
    if ($gorevler.Count -eq 0) {
      Ekle 'HATA' 'Otomatik başlatma görevi' 'yok — köprü açılışta başlamaz; kurulumu yeniden çalıştırın'
      return
    }
    foreach ($g in $gorevler) {
      $x = [xml](Export-ScheduledTask -TaskName $g.TaskName -TaskPath $g.TaskPath)
      $t = $x.Task
      $s = $t.Settings
      $sorun = @()
      if ([string]$t.Principals.Principal.UserId -ne 'S-1-5-18') { $sorun += "kullanıcı $($t.Principals.Principal.UserId) (SYSTEM olmalı)" }
      if ([string]$t.Principals.Principal.RunLevel -ne 'HighestAvailable') { $sorun += 'en yüksek yetki yok' }
      $bt = $t.Triggers.BootTrigger
      if (-not $bt) { $sorun += 'açılış tetikleyicisi yok' }
      else {
        if ([string]$bt.Delay -ne 'PT30S') { $sorun += "açılış gecikmesi $($bt.Delay)" }
        if ([string]$bt.Repetition.Interval -ne 'PT1M') { $sorun += "yineleme $($bt.Repetition.Interval) (PT1M olmalı)" }
        if ([string]$bt.Enabled -eq 'false') { $sorun += 'tetikleyici kapalı' }
      }
      if ([string]$s.Enabled -eq 'false') { $sorun += 'görev KAPALI' }
      if ([string]$s.MultipleInstancesPolicy -ne 'IgnoreNew') { $sorun += "çoklu örnek $($s.MultipleInstancesPolicy)" }
      if ([string]$s.DisallowStartIfOnBatteries -ne 'false') { $sorun += 'pilde başlamaz' }
      if ([string]$s.StopIfGoingOnBatteries -ne 'false') { $sorun += 'elektrik kesilince durur' }
      if ([string]$s.ExecutionTimeLimit -ne 'PT0S') { $sorun += "süre sınırı $($s.ExecutionTimeLimit)" }
      if ([string]$s.RestartOnFailure.Interval -ne 'PT1M' -or [int]("0" + $s.RestartOnFailure.Count) -lt 100) { $sorun += 'çökünce yeniden başlatma eksik' }
      if ([string]$s.Priority -ne '5') { $sorun += "öncelik $($s.Priority) (5 olmalı)" }
      $script:Exe = [string]$t.Actions.Exec.Command
      $arg = [string]$t.Actions.Exec.Arguments
      if (-not (Test-Path -LiteralPath $script:Exe)) { $sorun += "exe yok: $($script:Exe)" }
      if ($arg -notmatch [regex]::Escape('kopru-ortak.json')) { $sorun += "argüman: $arg" }
      $bilgi = Get-ScheduledTaskInfo -TaskName $g.TaskName -TaskPath $g.TaskPath
      $kod = '0x{0:X}' -f $bilgi.LastTaskResult
      $m = '{0}: durum {1}, son çalışma {2}, sonuç {3}' -f $g.TaskName, $g.State, $bilgi.LastRunTime, $kod
      if ($sorun.Count) { Ekle 'HATA' 'Otomatik başlatma görevi' ($m + ' — ' + ($sorun -join '; ')) }
      elseif (@(0, 0x41301) -notcontains $bilgi.LastTaskResult) { Ekle 'UYARI' 'Otomatik başlatma görevi' ($m + ' (son sonuç başarısız)') }
      else { Ekle 'TAMAM' 'Otomatik başlatma görevi' $m }
      Bolum ('Görev XML: ' + $g.TaskName) $x.OuterXml.Replace('><', ">`n<")
    }
  }

  # ---------------------------------------------------------- program
  if ($Exe -and (Test-Path -LiteralPath $Exe)) {
    Dene 'Program' {
      $dir = Split-Path -Parent $Exe
      $h = (Get-FileHash -LiteralPath $Exe -Algorithm SHA256).Hash
      $f = Get-Item -LiteralPath $Exe
      $m = '{0}; {1} MB, {2}; SHA-256 {3}' -f $Exe, [math]::Round($f.Length / 1MB, 1), $f.LastWriteTime.ToString('dd.MM.yyyy HH:mm'), $h
      if ($Exe -match 'OneDrive|\\Users\\') { Ekle 'UYARI' 'Program' ('kullanıcı/OneDrive klasöründe: ' + $m) } else { Ekle 'TAMAM' 'Program' $m }
      $mod = Join-Path $dir '_internal\modeller'
      $gerek = 'yolo-v9-t-640-license-plates-end2end.onnx', 'cct_s_v2_global.onnx', 'yolox_tiny.onnx', 'yolo11s_640.onnx', 'arac_sinama.jpg'
      $yok = @($gerek | Where-Object { -not (Test-Path -LiteralPath (Join-Path $mod $_)) })
      if ($yok.Count) { Ekle 'HATA' 'Model dosyaları' ('eksik: ' + ($yok -join ', ')) } else { Ekle 'TAMAM' 'Model dosyaları' '5/5 var (özetleri köprünün kendi sınaması denetler)' }
      $zone = Get-Item -LiteralPath $Exe -Stream Zone.Identifier -ErrorAction SilentlyContinue
      if ($zone) { Ekle 'UYARI' 'İndirme işareti' 'exe "internetten indirildi" işaretli — elle açarken SmartScreen sorar (görev etkilenmez)' }
      if ((Split-Path -Leaf $dir) -eq 'OtoparkKamera') {
        AclDenetle 'Program klasörü izinleri' $dir @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545')
      }
    }
  }

  # ---------------------------------------------------------- süreç
  Dene 'Köprü süreci' {
    $p = @(Get-Process -Name 'OtoparkKamera' -ErrorAction SilentlyContinue)
    if ($p.Count -eq 0) { Ekle 'HATA' 'Köprü süreci' 'OtoparkKamera.exe çalışmıyor'; return }
    $m = ($p | ForEach-Object {
      'pid {0}, başlama {1}, bellek {2} MB, işlemci {3} sn' -f $_.Id, $_.StartTime.ToString('dd.MM HH:mm:ss'),
        [math]::Round($_.WorkingSet64 / 1MB), [math]::Round($_.TotalProcessorTime.TotalSeconds) }) -join '; '
    try {
      $gm = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory -ErrorAction Stop |
          Where-Object { $n = $_.Name; @($p | Where-Object { $n -like ('pid_' + $_.Id + '_*') }).Count })
      if ($gm.Count) {
        $m += '; GPU belleği {0} MB' -f [math]::Round((($gm | Measure-Object SharedUsage -Sum).Sum + ($gm | Measure-Object DedicatedUsage -Sum).Sum) / 1MB)
      }
    } catch { }
    if ($p.Count -gt 1) { Ekle 'UYARI' 'Köprü süreci' ("$($p.Count) örnek: " + $m) } else { Ekle 'TAMAM' 'Köprü süreci' $m }
  }

  # ---------------------------------------------------------- köprünün kendi sınamaları
  if ($Exe -and (Test-Path -LiteralPath $Exe)) {
    Dene 'Köprü durumu (--durum)' {
      $r = ExeCalistir $Exe '--durum' 90
      Bolum 'OtoparkKamera.exe --durum' $r.Metin
      if ($r.Kod -eq 0 -and $r.Metin -match 'Her şey yolunda') { Ekle 'TAMAM' 'Köprü durumu (--durum)' 'Her şey yolunda' }
      else { Ekle 'HATA' 'Köprü durumu (--durum)' ("çıkış kodu $($r.Kod) — ayrıntı aşağıda") }
    }
    Dene 'Model sınaması (--plaka-sina)' {
      $r = ExeCalistir $Exe '--plaka-sina' 240
      Bolum 'OtoparkKamera.exe --plaka-sina' $r.Metin
      if ($r.Kod -ne 0) { Ekle 'HATA' 'Model sınaması (--plaka-sina)' ("çıkış kodu $($r.Kod) — ayrıntı aşağıda") }
      elseif ($r.Metin -match 'Grafik işlemcisi hazır') { Ekle 'TAMAM' 'Model sınaması (--plaka-sina)' 'plaka okuyucu, araç bulucu ve grafik işlemcisi hazır' }
      else { Ekle 'UYARI' 'Model sınaması (--plaka-sina)' 'modeller çalışıyor ama grafik işlemcisi hazır değil — CPU''ya düşer, yavaş' }
    }
  }

  # ---------------------------------------------------------- ekran kartı
  Dene 'Ekran kartı' {
    $v = @(Get-CimInstance Win32_VideoController)
    Bolum 'Ekran kartları' ($v | ForEach-Object { '{0} | sürücü {1} | {2} | durum {3} | hata kodu {4}' -f $_.Name, $_.DriverVersion, $_.DriverDate, $_.Status, $_.ConfigManagerErrorCode })
    $i = @($v | Where-Object { $_.Name -match 'Intel' })
    if ($i.Count -eq 0) { Ekle 'HATA' 'Ekran kartı' 'Intel grafik görünmüyor — köprü CPU''ya düşer' }
    elseif ($i[0].ConfigManagerErrorCode -ne 0 -or $i[0].Status -ne 'OK') { Ekle 'HATA' 'Ekran kartı' ('{0} sorunlu (kod {1})' -f $i[0].Name, $i[0].ConfigManagerErrorCode) }
    else { Ekle 'TAMAM' 'Ekran kartı' ('{0}, sürücü {1}' -f $i[0].Name, $i[0].DriverVersion) }
  }

  # ---------------------------------------------------------- ağ
  $alt = ($KameraIp -replace '\.\d+$', '.')
  Dene 'Kamera ağı (Ethernet)' {
    $ip = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.IPAddress.StartsWith($alt) })
    if ($ip.Count -eq 0) { Ekle 'HATA' 'Kamera ağı (Ethernet)' ("bu bilgisayarda $($alt)x adresi yok — Ethernet sabit IP'si (192.168.50.10/24) kaybolmuş"); return }
    $a = $ip[0]
    $if = Get-NetIPInterface -InterfaceIndex $a.InterfaceIndex -AddressFamily IPv4
    $ad = Get-NetAdapter -InterfaceIndex $a.InterfaceIndex
    $m = '{0} {1}/{2} ({3}, DHCP {4}, {5} {6})' -f $ad.Name, $a.IPAddress, $a.PrefixLength, $a.PrefixOrigin, $if.Dhcp, $ad.Status, $ad.LinkSpeed
    if ($a.PrefixOrigin -ne 'Manual' -or $if.Dhcp -ne 'Disabled' -or $ad.Status -ne 'Up') { Ekle 'UYARI' 'Kamera ağı (Ethernet)' $m }
    else { Ekle 'TAMAM' 'Kamera ağı (Ethernet)' $m }
  }
  Dene 'Kamera erişimi' {
    $ping = Test-Connection -ComputerName $KameraIp -Count 2 -Quiet -ErrorAction SilentlyContinue
    $rtsp = TcpAcik $KameraIp 554
    $m = "$KameraIp ping " + $(if ($ping) { 'var' } else { 'yok' }) + ', RTSP 554 ' + $(if ($rtsp) { 'açık' } else { 'KAPALI' })
    if ($rtsp) { Ekle 'TAMAM' 'Kamera erişimi' $m } else { Ekle 'HATA' 'Kamera erişimi' $m }
  }
  Dene 'İnternet' {
    $pr = @(Get-NetConnectionProfile -ErrorAction Stop)
    Bolum 'Ağ profilleri' ($pr | ForEach-Object { '{0} | {1} | {2} | IPv4 {3}' -f $_.InterfaceAlias, $_.Name, $_.NetworkCategory, $_.IPv4Connectivity })
    $net = @($pr | Where-Object { [string]$_.IPv4Connectivity -eq 'Internet' })
    if ($net.Count) { Ekle 'TAMAM' 'İnternet' (($net | ForEach-Object { $_.InterfaceAlias + ' (' + $_.Name + ')' }) -join ', ') }
    else { Ekle 'HATA' 'İnternet' 'hiçbir bağlantıda internet yok' }
    $rt = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric)
    Bolum 'Varsayılan yollar' ($rt | ForEach-Object { '{0} via {1} metrik {2}' -f $_.InterfaceAlias, $_.NextHop, $_.RouteMetric })
    $kamYol = @($rt | Where-Object { $_.NextHop.StartsWith($alt) })
    if ($kamYol.Count) { Ekle 'HATA' 'Varsayılan yol' 'kamera Ethernet''inde ağ geçidi var — internet trafiği kameraya gidebilir' }
  }
  Dene 'Ağ kartı güç tasarrufu' {
    $pm = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object Status -eq 'Up' | ForEach-Object {
      $x = Get-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue
      if ($x -and [string]$x.AllowComputerToTurnOffDevice -eq 'Enabled') { $_.Name } })
    if ($pm.Count) { Ekle 'UYARI' 'Ağ kartı güç tasarrufu' ('Windows kapatabilir: ' + ($pm -join ', ') + ' — bağlantı kopabilir') }
    else { Ekle 'TAMAM' 'Ağ kartı güç tasarrufu' 'açık kartları Windows kapatmıyor' }
  }
  Dene 'Ücretli bağlantı' {
    [void][Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
    $cp = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
    if ($cp) {
      $c = $cp.GetConnectionCost()
      if ([string]$c.NetworkCostType -ne 'Unrestricted') { Ekle 'UYARI' 'Ücretli bağlantı' ("internet bağlantısı ücretli işaretli ($($c.NetworkCostType))") }
      else { Ekle 'TAMAM' 'Ücretli bağlantı' 'değil' }
    }
  }
  Bolum 'WinHTTP vekil sunucu' (netsh winhttp show proxy 2>&1 | Out-String)

  $SunucuTarih = $null
  $wu = $null
  if (-not ($Webhook -and [Uri]::TryCreate($Webhook, [UriKind]::Absolute, [ref]$wu) -and $wu.Scheme -eq 'https')) {
    Ekle 'HATA' 'Sunucu (HTTPS)' 'WEBHOOK_URL yok ya da geçersiz — sunucu denetlenemedi'
    $wu = $null
  }
  if ($wu) {
    Dene 'Sunucu adı (DNS)' {
      $d = @(Resolve-DnsName -Name $wu.Host -Type A -ErrorAction Stop | Where-Object { $_.IPAddress })
      if ($d.Count) { Ekle 'TAMAM' 'Sunucu adı (DNS)' 'çözülüyor' } else { Ekle 'HATA' 'Sunucu adı (DNS)' 'çözülemiyor' }
    }
    Dene 'Sunucu (HTTPS)' {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      $rq = [Net.HttpWebRequest]::Create($Webhook)
      $rq.Method = 'GET'; $rq.Timeout = 15000
      $yan = $null
      try { $yan = $rq.GetResponse() }
      catch {
        # 4xx/5xx de bir yanıttır: sunucuya ulaşıldı.
        $ex = $_.Exception
        while ($ex -and -not ($ex -is [Net.WebException])) { $ex = $ex.InnerException }
        if ($ex -and $ex.Response) { $yan = $ex.Response } else { throw }
      }
      $kod = [int]$yan.StatusCode
      $script:SunucuTarih = $yan.Headers['Date']
      $yan.Close()
      Ekle 'TAMAM' 'Sunucu (HTTPS)' "kamera-webhook yanıt verdi (HTTP $kod; GET, hiçbir şey göndermez)"
    }
  }

  # ---------------------------------------------------------- saat
  Dene 'Saat dilimi' {
    $tz = Get-TimeZone
    if ($tz.BaseUtcOffset -eq [TimeSpan]::FromHours(3)) { Ekle 'TAMAM' 'Saat dilimi' ($tz.Id + ', UTC+3') }
    else { Ekle 'HATA' 'Saat dilimi' ("$($tz.Id) ($($tz.BaseUtcOffset)) — günlük ve 'Bugün' sayıları kayar; Türkiye (UTC+3) olmalı") }
  }
  Dene 'Saat eşitleme' {
    $tip = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' -ErrorAction Stop).Type
    $svc = Get-Service W32Time
    Bolum 'w32tm /query /status' (w32tm /query /status 2>&1 | Out-String)
    $m = "eşitleme $tip, hizmet $($svc.Status) / $($svc.StartType)"
    if ($tip -eq 'NoSync') { Ekle 'HATA' 'Saat eşitleme' ($m + ' — saat kendiliğinden ayarlanmıyor') } else { Ekle 'TAMAM' 'Saat eşitleme' $m }
  }
  if ($SunucuTarih) {
    Dene 'Saat farkı' {
      $st = [DateTimeOffset]::ParseExact($SunucuTarih, 'r', $Inv).UtcDateTime
      $fark = [math]::Round(((Get-Date).ToUniversalTime() - $st).TotalSeconds)
      if ([math]::Abs($fark) -le 60) { Ekle 'TAMAM' 'Saat farkı' "sunucuya göre $fark sn" }
      else { Ekle 'HATA' 'Saat farkı' "sunucuya göre $fark sn — 60 sn'yi aşıyor, olaylar yanlış saatle kaydedilir" }
    }
  }

  # ---------------------------------------------------------- güç
  function GucAc([string]$alt2, [string]$ayar2) {
    $o = (powercfg /q SCHEME_CURRENT $alt2 $ayar2 2>$null) -join "`n"
    $hex = @([regex]::Matches($o, '0x[0-9a-fA-F]{8}') | ForEach-Object { $_.Value })
    if ($hex.Count -lt 2) { return $null }
    return @([Convert]::ToInt64($hex[$hex.Count - 2], 16), [Convert]::ToInt64($hex[$hex.Count - 1], 16))
  }
  Dene 'Güç ayarları (prizde)' {
    # Her biri @(priz, pil) ya da okunamadıysa $null. Kapak 0 = hiçbir şey yapma.
    $deg = [ordered]@{
      'uyku' = (GucAc 'SUB_SLEEP' 'STANDBYIDLE')
      'hazırda bekletme' = (GucAc 'SUB_SLEEP' 'HIBERNATEIDLE')
      'kapak' = (GucAc 'SUB_BUTTONS' 'LIDACTION')
    }
    $parca = foreach ($ad in $deg.Keys) {
      $v = $deg[$ad]
      if ($null -eq $v) { "$ad okunamadı" } else { '{0} prizde {1} / pilde {2}' -f $ad, $v[0], $v[1] }
    }
    $m = $parca -join ', '
    $kotu = @($deg.Keys | Where-Object { $null -ne $deg[$_] -and $deg[$_][0] -ne 0 })
    $yok = @($deg.Keys | Where-Object { $null -eq $deg[$_] })
    if ($kotu.Count) { Ekle 'HATA' 'Güç ayarları (prizde)' ($m + ' — prizdeyken uyumamalı, kapak "hiçbir şey yapma" (0) olmalı') }
    elseif ($yok.Count) { Ekle 'UYARI' 'Güç ayarları (prizde)' $m }
    else { Ekle 'TAMAM' 'Güç ayarları (prizde)' $m }
    Bolum 'powercfg /getactivescheme' (powercfg /getactivescheme 2>&1 | Out-String)
    $a = powercfg /a 2>&1 | Out-String
    Bolum 'powercfg /a' $a
  }
  Dene 'Pil ve priz' {
    $b = @(Get-CimInstance Win32_Battery)
    if ($b.Count -eq 0) { Ekle 'TAMAM' 'Pil ve priz' 'pil yok'; return }
    $m = 'pil %{0}, durum kodu {1}' -f $b[0].EstimatedChargeRemaining, $b[0].BatteryStatus
    if ($b[0].BatteryStatus -eq 1) { Ekle 'UYARI' 'Pil ve priz' ($m + ' — PİLDEN çalışıyor, prize takılı değil') } else { Ekle 'TAMAM' 'Pil ve priz' ($m + ' (prizde)') }
  }

  # ---------------------------------------------------------- disk
  Dene 'Disk' {
    $kokSurucu = (Split-Path -Qualifier $Kok)
    $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$kokSurucu'"
    $gb = [math]::Round($d.FreeSpace / 1GB, 1)
    if ($gb -lt 5) { Ekle 'HATA' 'Disk' "$kokSurucu boş $gb GB — 5 GB altında klip ve kırpık yazılmaz" } else { Ekle 'TAMAM' 'Disk' "$kokSurucu boş $gb GB" }
  }

  # ---------------------------------------------------------- olaylar
  $since = $Yukseltme
  if (-not $since) { $since = $Simdi.AddDays(-7) }
  function OlayAl([hashtable]$f) {
    try { return @(Get-WinEvent -FilterHashtable $f -MaxEvents 200 -ErrorAction Stop) } catch { return @() }
  }
  Dene 'Beklenmedik kapanma' {
    $e = OlayAl @{ LogName = 'System'; Id = 41, 6008; StartTime = $since }
    if ($e.Count) { Ekle 'UYARI' 'Beklenmedik kapanma' ("$($e.Count) kez (son: $($e[0].TimeCreated.ToString('dd.MM HH:mm'))) — elektrik/donma") }
    else { Ekle 'TAMAM' 'Beklenmedik kapanma' ('yok (' + $since.ToString('dd.MM') + ' sonrası)') }
    $y = OlayAl @{ LogName = 'System'; Id = 1074; StartTime = $since }
    Bolum 'Planlı yeniden başlatmalar (1074)' ($y | Select-Object -First 15 | ForEach-Object { $_.TimeCreated.ToString('dd.MM HH:mm') + '  ' + ($_.Message -split "`n")[0] })
  }
  Dene 'Köprü çökmeleri' {
    $e = @(OlayAl @{ LogName = 'Application'; Id = 1000, 1001; StartTime = $since } | Where-Object { $_.Message -match 'OtoparkKamera' })
    if ($e.Count) {
      Ekle 'UYARI' 'Köprü çökmeleri' ("$($e.Count) çökme kaydı (son: $($e[0].TimeCreated.ToString('dd.MM HH:mm')))")
      Bolum 'Köprü çökmeleri' ($e | Select-Object -First 5 | ForEach-Object { $_.TimeCreated.ToString('dd.MM HH:mm') + "`n" + $_.Message })
    } else { Ekle 'TAMAM' 'Köprü çökmeleri' 'yok' }
    $t = @(OlayAl @{ LogName = 'Microsoft-Windows-TaskScheduler/Operational'; Level = 2; StartTime = $since } | Where-Object { $_.Message -match 'Otopark' })
    if ($t.Count) {
      Ekle 'UYARI' 'Görev Zamanlayıcı hataları' "$($t.Count) hata"
      Bolum 'Görev Zamanlayıcı hataları' ($t | Select-Object -First 10 | ForEach-Object { $_.TimeCreated.ToString('dd.MM HH:mm') + '  ' + $_.Message })
    }
  }

  # ---------------------------------------------------------- tarayıcı
  Dene 'Varsayılan tarayıcı' {
    $pid2 = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' -ErrorAction SilentlyContinue).ProgId
    if ($pid2) { Ekle 'TAMAM' 'Varsayılan tarayıcı' ($pid2 + ' (kırpma sayfası bununla açılır)') }
    else { Ekle 'UYARI' 'Varsayılan tarayıcı' 'seçili değil — kırpma sayfası açılmayabilir' }
  }
}

# ------------------------------------------------------------------ günlük
$LogAd = 'kopru-ortak.log'
$LogYol = Join-Path $Kayit $LogAd
$Satirlar = New-Object System.Collections.Generic.List[string]
$logDosyalari = @(@("$LogAd.2", "$LogAd.1", $LogAd) | ForEach-Object { Join-Path $Kayit $_ } | Where-Object { Test-Path -LiteralPath $_ })
foreach ($f in $logDosyalari) {
  try { foreach ($l in (SatirlariOku $f)) { $Satirlar.Add($l) } }
  catch { Ekle 'UYARI' 'Günlük' ("$f okunamadı: " + $_.Exception.Message) }
}

if (-not (Test-Path -LiteralPath $LogYol)) {
  Ekle 'HATA' 'Günlük' "$LogAd yok — köprü hiç çalışmamış"
} else {
  $yas = [math]::Round(($Simdi - (Get-Item -LiteralPath $LogYol).LastWriteTime).TotalMinutes)
  if ($yas -gt 15) { Ekle 'HATA' 'Günlük' "$yas dk'dır yazılmıyor — köprü durmuş ya da takılmış" }
  else { Ekle 'TAMAM' 'Günlük' "son yazım $yas dk önce" }
}

$basla = -1
for ($i = $Satirlar.Count - 1; $i -ge 0; $i--) { if ($Satirlar[$i].Contains('köprü başladı')) { $basla = $i; break } }
if ($basla -lt 0) {
  if ($Satirlar.Count) { Ekle 'UYARI' 'Son başlangıç' 'günlükte "köprü başladı" satırı yok (eski satırlar dönmüş olabilir)' }
} else {
  $blok = $Satirlar.GetRange($basla, $Satirlar.Count - $basla)
  Ekle 'TAMAM' 'Son başlangıç' $Satirlar[$basla].Substring(0, [math]::Min(14, $Satirlar[$basla].Length))
  $mod = @($blok | Where-Object { $_.Contains('modeller çalışıyor') }) | Select-Object -First 1
  if (-not $mod) { Ekle 'UYARI' 'Grafik işlemcisi' 'başlangıçta "modeller çalışıyor" satırı yok' }
  elseif ($mod -match 'GPU') { Ekle 'TAMAM' 'Grafik işlemcisi' ($mod -replace '^.*modeller çalışıyor:\s*', 'modeller çalışıyor: ') }
  else { Ekle 'UYARI' 'Grafik işlemcisi' ('GPU kullanılmıyor — ' + ($mod -replace '^.*modeller çalışıyor:\s*', '')) }
  if (@($blok | Where-Object { $_.Contains('kamera bağlandı') }).Count) { Ekle 'TAMAM' 'Kamera bağlantısı' 'son başlangıçta "kamera bağlandı"' }
  else { Ekle 'HATA' 'Kamera bağlantısı' 'son başlangıçtan beri "kamera bağlandı" yok' }
  if (@($blok | Where-Object { $_.Contains('sunucu bağlantısı doğrulandı') }).Count) { Ekle 'TAMAM' 'Sunucu bağlantısı' 'son başlangıçta "sunucu bağlantısı doğrulandı"' }
  else { Ekle 'HATA' 'Sunucu bağlantısı' 'son başlangıçtan beri "sunucu bağlantısı doğrulandı" yok' }
  $dur = @($blok | Where-Object { $_.Contains('köprü durdu') -or $_.Contains('köprü takıldı') })
  if ($dur.Count) { Ekle 'HATA' 'Köprü durması' $dur[-1] }
}

# Uyarı işaretleri: yükseltmeden sonra (yoksa tüm günlükte) kaç kez.
$isaretler = [ordered]@{
  'köprü durdu' = 'köprü durdu'; 'köprü takıldı' = 'köprü takıldı'
  'grafik işlemcisi kullanılamıyor' = 'GPU yok'; 'grafik işlemcisi için köprü yeniden başlatılıyor' = 'grafik için yeniden başlatma'
  'bilgisayarın saati sunucudan farklı' = 'saat farkı'; 'sunucu kimliği reddetti' = 'sunucu kimliği reddetti'
  'sunucu şeridi reddetti' = 'şerit reddi'; 'sunucu kamera girişini kapalı bildirdi' = 'kamera girişi kapalı'
  'kamera şifreyi reddetti' = 'kamera şifresi'; 'kamera açılamadı' = 'kamera açılamadı'; 'kare alınamadı' = 'kare alınamadı'
  'kalp gönderilemedi' = 'kalp gönderilemedi'; 'ağ hatası' = 'ağ hatası'; 'gönderilemedi — araç elle' = 'gönderilemedi'
  'plaka okuyucu çalışmıyor' = 'plaka okuyucu çalışmıyor'; 'araç bulucu çalışmıyor' = 'araç bulucu çalışmıyor'
  'gönderim kutusu' = 'gönderim kutusu sorunu'
}
$kapsam = 'tüm günlük'
$aralik = $Satirlar
if ($Yukseltme) {
  $kapsam = $Yukseltme.ToString('dd.MM HH:mm') + ' sonrası'
  $aralik = @($Satirlar | Where-Object { $z = SatirZamani $_; $z -and $z -ge $Yukseltme })
}
foreach ($k in $isaretler.Keys) {
  $b = @($aralik | Where-Object { $_.Contains($k) })
  if ($b.Count) { Ekle 'UYARI' ('Günlük: ' + $isaretler[$k]) ("$($b.Count) kez ($kapsam); son: " + $b[-1]) }
}
$son = @(); if ($Satirlar.Count) { $son = $Satirlar.GetRange([math]::Max(0, $Satirlar.Count - 40), [math]::Min(40, $Satirlar.Count)) }
Bolum 'Günlüğün son 40 satırı' $son
$calis = @($Satirlar | Where-Object { $_.Contains('] çalışıyor —') }) | Select-Object -Last 3
Bolum 'Son "çalışıyor" satırları' $calis

# ------------------------------------------------------------------ kanıt
$GunTarih = [DateTime]::ParseExact($Gun, 'yyyy-MM-dd', $Inv)
$GunLog = $GunTarih.ToString('dd.MM', $Inv)
$Pen = @(foreach ($p in ($Pencereler -split ',')) {
  $ab = $p.Trim() -split '-'
  [pscustomobject]@{ Ad = $p.Trim(); Bas = $ab[0]; Son = $ab[1] }
})
function Pencere([string]$hhmm) {
  foreach ($w in $Pen) { if ($hhmm -ge $w.Bas -and $hhmm -le $w.Son) { return $w } }
  return $null
}

# Günlük kesiti: pencerelerdeki satırlar ve plakanın geçtiği her satır.
$kesit = New-Object System.Collections.Generic.List[string]
$kesit.Add("# $Gun pencereleri: $Pencereler; ayrıca '$Plaka' geçen her satır")
foreach ($l in $Satirlar) {
  $al = $l.Contains($Plaka)
  if (-not $al -and $l.Length -ge 14 -and $l.StartsWith($GunLog + ' ')) { $al = [bool](Pencere $l.Substring(6, 5)) }
  if ($al) { $kesit.Add($l) }
}
YaziyaYaz (Join-Path $Kanit 'gunluk-kesit.txt') $kesit
$plakaSay = @($Satirlar | Where-Object { $_.Contains($Plaka) }).Count
if ($plakaSay) { Ekle 'TAMAM' ("Günlükte $Plaka") "$plakaSay satır (kanit\gunluk-kesit.txt)" }
else { Ekle 'UYARI' ("Günlükte $Plaka") 'hiç satır yok (günlük dönmüş olabilir)' }

# Günlüklerin gizlenmiş tam kopyası (incelemek için).
$kd = Join-Path $Kanit 'kayit'
[void](New-Item -ItemType Directory -Force -Path $kd)
foreach ($f in $logDosyalari) {
  try { YaziyaYaz (Join-Path $kd (Split-Path -Leaf $f)) (SatirlariOku $f) } catch { }
}

# Klipler ve plaka kırpıkları: adı "yyyy-MM-dd_HH-mm-ss_..." (İstanbul saati).
$kopyalanan = @{}
foreach ($klasor in 'klipler', 'plaka-kirpik') {
  $kaynak = Join-Path $Kok $klasor
  $hedef = Join-Path $Kanit $klasor
  [void](New-Item -ItemType Directory -Force -Path $hedef)
  $sec = @(Get-ChildItem -LiteralPath $kaynak -File -ErrorAction SilentlyContinue | Where-Object {
    $_.Name.Length -ge 19 -and $_.Name.StartsWith($Gun + '_') -and (Pencere ($_.Name.Substring(11, 5).Replace('-', ':')))
  } | Sort-Object Name)
  foreach ($d in $sec) { Copy-Item -LiteralPath $d.FullName -Destination $hedef }
  $kopyalanan[$klasor] = $sec
}
$enEski = @(Get-ChildItem -LiteralPath (Join-Path $Kok 'klipler') -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1)
foreach ($w in $Pen) {
  # Ada göre: PowerShell her [pscustomobject]'i -eq ile eşit sayar.
  $k = @($kopyalanan['klipler'] | Where-Object { (Pencere ($_.Name.Substring(11, 5).Replace('-', ':'))).Ad -eq $w.Ad })
  $kr = @($kopyalanan['plaka-kirpik'] | Where-Object { (Pencere ($_.Name.Substring(11, 5).Replace('-', ':'))).Ad -eq $w.Ad })
  $baslik = "Kanıt $Gun $($w.Ad)"
  if ($k.Count) { Ekle 'TAMAM' $baslik ("$($k.Count) klip, $($kr.Count) plaka kırpığı kopyalandı") }
  else {
    $ek = ''; if ($enEski.Count) { $ek = '; en eski klip ' + $enEski[0].Name.Substring(0, 19) }
    Ekle 'UYARI' $baslik ("$($w.Ad) için klip yok (KLIP_GUN / KLIP_GB sınırıyla silinmiş olabilir$ek); $($kr.Count) plaka kırpığı")
  }
}
Bolum 'Kopyalanan klipler ve kırpıklar' (@($kopyalanan['klipler']) + @($kopyalanan['plaka-kirpik']) | ForEach-Object Name)

# ------------------------------------------------------------------ rapor
function RaporYaz([string[]]$ek) {
  $t = @($Sonuclar | Where-Object S -eq 'TAMAM').Count
  $u = @($Sonuclar | Where-Object S -eq 'UYARI').Count
  $h = @($Sonuclar | Where-Object S -eq 'HATA').Count
  $ust = @(
    ('Otopark kapı bilgisayarı denetimi — ' + $Simdi.ToString('dd.MM.yyyy HH:mm')),
    "$t TAMAM / $u UYARI / $h HATA",
    ''
  )
  $liste = @($Sonuclar | Sort-Object @{ Expression = { $Sira[$_.S] } }, N | ForEach-Object Satir)
  $hepsi = $ust + $liste + @($Ayrinti) + @($ek)
  YaziyaYaz (Join-Path $Cikis 'rapor.txt') $hepsi
}
RaporYaz @()

$Zip = Join-Path $Cikis ((Split-Path -Leaf $Cikis) + '.zip')
try {
  Compress-Archive -Path (Join-Path $Cikis 'rapor.txt'), $Kanit -DestinationPath $Zip -CompressionLevel Optimal -Force
  $zm = [math]::Round((Get-Item -LiteralPath $Zip).Length / 1MB, 1)
  RaporYaz @('', "Zip: $Zip ($zm MB) — bunu gönderin.")
} catch {
  RaporYaz @('', 'Zip yapılamadı: ' + $_.Exception.Message + ' — kanit klasörünü elle sıkıştırıp gönderin.')
}

Write-Host ''
Write-Host "Rapor: $(Join-Path $Cikis 'rapor.txt')"
Write-Host "Zip  : $Zip"
if (-not $NotepadYok) { Start-Process notepad.exe -ArgumentList ('"' + (Join-Path $Cikis 'rapor.txt') + '"') }
