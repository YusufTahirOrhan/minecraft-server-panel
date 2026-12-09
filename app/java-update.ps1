# Installs or updates the Java Edition server (Paper) and its Java runtime (Eclipse Temurin JRE) in <install folder>\java.
# Started hidden by the panel (Java card); it can also be run by hand:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<install folder>\app\java-update.ps1" [-FirstInstall | -Upgrade]
#  (none)         newest STABLE Paper build of the installed Minecraft version (+ a newer runtime of the same Java version)
#  -Upgrade       newest SUPPORTED Minecraft version that has a STABLE build (a world opened with it cannot go back)
#  -FirstInstall  like -Upgrade into an empty java\ folder; needs the EULA accepted in the panel (java\eula.txt eula=true);
#                 writes the default server.properties and creates java\worlds and java\backups
#  -Check         only asks PaperMC what is available and writes app\versions-java.json (no download, no change)
#  -Geyser        Bedrock players on the Java server: installs (or updates to the newest build) Geyser-Spigot and Floodgate-Spigot
#                 from GeyserMC's download API into java\plugins (SHA-256 from the API), turns back on the copies in
#                 java\plugins-disabled when they are still the newest (or GeyserMC cannot be reached), writes Geyser's config.yml
#                 only if it is missing (Bedrock port 19132, Floodgate authentication) and sets JavaGeyserEnabled on success
#  -Auto          started by auto-update.ps1 before a start: never with -FirstInstall or -Upgrade (a Minecraft version change is
#                 always the user's choice). With -Geyser: only while Geyser is on and both plugins are active, and nothing is
#                 turned on or off (no plugins-disabled moves); GeyserMC not answering is an error, not "use the old copies"
# -Check also writes GeyserUpdate (true when GeyserMC has a newer Geyser or Floodgate than the active jars; only while Geyser is on).
# Downloads: Paper from fill-data.papermc.io (SHA-256 from the PaperMC API), the runtime from Adoptium's GitHub releases
# (SHA-256 from the Adoptium API; the hash is the trust anchor). The old paper.jar, paper.json and runtime are moved to
# java\update\old-<version>-<build>\ (only the newest old-* is kept). A smoke test (java -Dpaperclip.patchonly=true -jar
# paper.jar; needs internet once) must pass, otherwise every move is undone. Progress: app\update.json (same as update.ps1),
# log: app\logs\update_*.log. Shares the update lock with update.ps1. Never touches bedrock\.
param(
  [switch]$Panel,         # started from the panel (no window)
  [switch]$FirstInstall,
  [switch]$Upgrade,
  [switch]$Check,
  [switch]$Geyser,
  [switch]$Auto
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'java.ps1')
Use-Edition 'java'

$FillApi           = 'https://fill.papermc.io/v3/projects/paper'
$AdoptiumApi       = 'https://api.adoptium.net/v3'
$PaperDownloadPattern   = '^https://fill-data\.papermc\.io/'          # where paper.jar may come from
$RuntimeDownloadPattern = '^https://github\.com/adoptium/'            # where the runtime ZIP may come from (redirects are followed)
$GeyserApi         = 'https://download.geysermc.org/v2/projects'
$GeyserDownloadPattern  = '^https://download\.geysermc\.org/'       # where Geyser/Floodgate may come from (redirects are followed)
$JavaUserAgent     = 'MinecraftServerPanel/' + $(if (Get-AppVersion) { Get-AppVersion } else { '0' }) + ' (+https://github.com/YusufTahirOrhan/minecraft-server-panel)'
$SmokeTimeoutMinutes = 10
$UpdateFile  = Join-Path $AppDir 'update.json'
$VersionsJavaFile = Join-Path $AppDir 'versions-java.json'
$JavaWorkDir = Join-Path $JavaDir 'update'
$utf8        = New-Object Text.UTF8Encoding($false)

$info = [ordered]@{
  Status  = 'running'   # running | done | upToDate | error
  Pid     = $PID
  Edition = 'java'
  Stage   = (Get-LocalizedText 'Hazırlanıyor' 'Preparing')
  Percent = 0
  Message = $null
  Old     = $null
  New     = $null
  Start   = (Get-Date).ToString('s')
  End     = $null
}
if ($Geyser) { $info.Kind = 'geyser' }   # the panel shows the progress in the Geyser card
if ($Auto) {
  if ($FirstInstall -or $Upgrade) { if (-not $Panel) { Write-Host '-Auto cannot be used with -FirstInstall or -Upgrade.' }; exit 1 }
  $info.Auto = $true   # the panel says "automatic update"
}
$script:lastWrite = [datetime]::MinValue
$script:record = $null

function Write-Log([string]$m) {
  $line = '[Java ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
  if ($script:record) { try { $script:record.WriteLine($line) } catch { } }
  if (-not $Panel) { Write-Host $line }
}

function Write-UpdateProgress([switch]$Force) {
  if ($Check) { return }
  if (-not $Force -and ((Get-Date) - $script:lastWrite).TotalMilliseconds -lt 400) { return }
  $script:lastWrite = Get-Date
  $temp = $UpdateFile + '.tmp'
  try {
    [IO.File]::WriteAllText($temp, ($info | ConvertTo-Json), $utf8)
    for ($i = 0; $i -lt 10; $i++) {
      try { Move-Item -LiteralPath $temp -Destination $UpdateFile -Force -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 50 }
    }
  } catch { }
}

function Set-UpdateStage([string]$name, [double]$percent) {
  $info.Stage = $name
  $info.Percent = $percent
  Write-UpdateProgress -Force
  Write-Log $name
}

# GET a JSON document (PaperMC requires a User-Agent that names the software and a contact address).
function Get-JsonDocument([string]$url) {
  $r = [Net.HttpWebRequest]::Create($url)
  $r.UserAgent = $JavaUserAgent
  $r.Accept = 'application/json'
  $r.Timeout = 30000
  $r.ReadWriteTimeout = 60000
  $resp = $r.GetResponse()
  try {
    $sr = New-Object IO.StreamReader($resp.GetResponseStream(), $utf8)
    try { $text = $sr.ReadToEnd() } finally { $sr.Dispose() }
  } finally { $resp.Dispose() }
  return (ConvertFrom-Json -InputObject $text)
}

# Downloads to $target while computing SHA-256; throws if the size (when known) or the hash differs. $percentFrom..$percentTo: progress range.
function Invoke-VerifiedDownload([string]$url, [string]$target, [string]$sha256, [long]$size, [double]$percentFrom, [double]$percentTo, [string]$what) {
  $r = [Net.HttpWebRequest]::Create($url)
  $r.UserAgent = $JavaUserAgent
  $r.Timeout = 30000
  $r.ReadWriteTimeout = 60000
  $resp = $r.GetResponse()
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $total = $resp.ContentLength
    if ($total -le 0) { $total = $size }
    $in = $resp.GetResponseStream()
    $out = New-Object IO.FileStream($target, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $buffer = New-Object byte[] 262144
      $received = 0L
      while (($n = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
        $out.Write($buffer, 0, $n)
        [void]$sha.TransformBlock($buffer, 0, $n, $null, 0)
        $received += $n
        if ($total -gt 0) {
          $info.Percent = [math]::Round($percentFrom + ($percentTo - $percentFrom) * [math]::Min(1, $received / $total), 1)
          $info.Stage = (Get-LocalizedText '{0} indiriliyor ({1:N0} / {2:N0} MB)' 'Downloading {0} ({1:N0} / {2:N0} MB)') -f $what, ($received / 1MB), ($total / 1MB)
        }
        Write-UpdateProgress
      }
    } finally { $out.Dispose(); $in.Dispose() }
    [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
    $hash = (-join ($sha.Hash | ForEach-Object { $_.ToString('x2') }))
  } finally { $sha.Dispose(); $resp.Dispose() }
  if ($size -gt 0 -and $received -ne $size) { throw ((Get-LocalizedText '{0}: indirilen boyut beklenenden farklı ({1:N0} / {2:N0} bayt).' '{0}: the downloaded size differs from the expected one ({1:N0} / {2:N0} bytes).') -f $what, $received, $size) }
  if ($hash -cne ([string]$sha256).ToLowerInvariant()) { throw ((Get-LocalizedText '{0}: SHA-256 doğrulanamadı; dosya kullanılmadı.' '{0}: the SHA-256 check failed; the file was not used.') -f $what) }
  Write-Log ((Get-LocalizedText '{0} indirildi ve doğrulandı ({1:N1} MB, SHA-256 {2}).' '{0} downloaded and verified ({1:N1} MB, SHA-256 {2}).') -f $what, ($received / 1MB), $hash)
}

# Is this computer x64? (The native architecture from the registry: an x64 PowerShell on ARM64 Windows still reports AMD64 itself.)
function Test-X64Machine {
  try {
    $a = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name 'PROCESSOR_ARCHITECTURE').PROCESSOR_ARCHITECTURE
    return ([string]$a -ceq 'AMD64')
  } catch { return [Environment]::Is64BitOperatingSystem -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64' }
}

# Minecraft versions of the Paper project, newest first; pre-releases (26.4-rc-2, -pre-, snapshots) are left out.
function Get-PaperReleaseVersions($project) {
  $all = New-Object System.Collections.Generic.List[string]
  $v = $project.versions
  if ($v -is [Management.Automation.PSCustomObject]) { foreach ($p in $v.PSObject.Properties) { foreach ($x in @($p.Value)) { $all.Add([string]$x) } } }
  else { foreach ($x in @($v)) { $all.Add([string]$x) } }
  $ok = @($all | Where-Object { $_ -cmatch '^[0-9]{1,4}(\.[0-9]{1,4}){1,3}$' } | Sort-Object -Unique)
  return @($ok | Sort-Object -Descending -Property { $p = @($_.Split('.') | ForEach-Object { [int]$_ }); while ($p.Count -lt 4) { $p += 0 }; '{0:D5}{1:D5}{2:D5}{3:D5}' -f $p[0], $p[1], $p[2], $p[3] })
}

# Newest STABLE build of a version: @{ Id; Name; Url; Size; Sha256 } or $null.
function Get-NewestStableBuild([string]$version) {
  $builds = Get-JsonDocument ($FillApi + '/versions/' + [Uri]::EscapeDataString($version) + '/builds')
  $best = $null
  foreach ($b in @($builds)) {
    if ([string]$b.channel -cne 'STABLE') { continue }
    $id = 0
    if (-not [int]::TryParse([string]$b.id, [ref]$id)) { continue }
    $d = $b.downloads.'server:default'
    if (-not $d -or -not $d.url -or [string]$d.checksums.sha256 -cnotmatch '^[0-9a-fA-F]{64}$') { continue }
    if ($null -eq $best -or $id -gt $best.Id) { $best = @{ Id = $id; Name = [string]$d.name; Url = [string]$d.url; Size = [long]$d.size; Sha256 = [string]$d.checksums.sha256 } }
  }
  return $best
}

# Details of a version: @{ Version; Supported; JavaMinimum; Flags }.
function Get-PaperVersionDetails([string]$version) {
  $d = Get-JsonDocument ($FillApi + '/versions/' + [Uri]::EscapeDataString($version))
  $v = $d.version
  $min = 0
  [void][int]::TryParse([string]$v.java.version.minimum, [ref]$min)
  return @{ Version = $version; Supported = ([string]$v.support.status -ceq 'SUPPORTED'); JavaMinimum = $min; Flags = @($v.java.flags.recommended | ForEach-Object { [string]$_ }) }
}

# Newest SUPPORTED release version that has a STABLE build: @{ Details; Build } or $null (at most 6 versions are asked).
function Find-NewestPaper($project) {
  $n = 0
  foreach ($v in (Get-PaperReleaseVersions $project)) {
    if (++$n -gt 6) { break }
    $det = Get-PaperVersionDetails $v
    if (-not $det.Supported -or $det.JavaMinimum -le 0) { continue }
    $b = Get-NewestStableBuild $v
    if ($b) { return @{ Details = $det; Build = $b } }
  }
  return $null
}

# Installed runtime's Java major version from java\runtime\release (JAVA_VERSION="25.0.1"); 0 if none.
function Get-InstalledJavaMajor {
  try {
    $f = Join-Path $JavaRuntimeDir 'release'
    if (-not [IO.File]::Exists($f) -or -not [IO.File]::Exists($JavaExe)) { return 0 }
    foreach ($s in [IO.File]::ReadAllLines($f)) { if ($s -cmatch '^JAVA_VERSION="([0-9]+)') { return [int]$Matches[1] } }
  } catch { }
  return 0
}

# Moves the moved items back in reverse order (like update.ps1 Undo-ServerUpdate). Returns $true if all were undone.
function Undo-JavaUpdate($moved) {
  $done = $true
  for ($i = $moved.Count - 1; $i -ge 0; $i--) {
    $t = $moved[$i]
    try {
      if ($t.New -and (Test-Path -LiteralPath $t.Target)) { Move-Item -LiteralPath $t.Target -Destination $t.New }
      if ($t.Old) { Move-Item -LiteralPath $t.Old -Destination $t.Target }
    } catch {
      $done = $false
      Write-Log ((Get-LocalizedText 'ERROR: geri alınamadı: ' 'ERROR: could not undo: ') + $t.Target + ' (' + $_.Exception.Message + ')')
    }
  }
  return $done
}

# Smoke test: java -Dpaperclip.patchonly=true -jar paper.jar in java\ must exit with 0 within the time limit.
function Invoke-SmokeTest {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($JavaExe)
  $psi.Arguments = '-Dpaperclip.patchonly=true -jar paper.jar'
  $psi.WorkingDirectory = $JavaDir
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  try {
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($SmokeTimeoutMinutes * 60000)) {
      try { $p.Kill() } catch { }
      throw ((Get-LocalizedText 'Deneme çalıştırması {0} dakikada bitmedi.' 'The test run did not finish within {0} minutes.') -f $SmokeTimeoutMinutes)
    }
    $p.WaitForExit()
    $tail = (([string]$out.Result + [string]$err.Result).Trim() -split "`r?`n" | Select-Object -Last 5) -join ' / '
    if ($p.ExitCode -ne 0) { throw ((Get-LocalizedText 'Deneme çalıştırması başarısız (çıkış kodu {0}; ilk çalıştırma için internet gerekir): {1}' 'The test run failed (exit code {0}; the first run needs internet): {1}') -f $p.ExitCode, $tail) }
    Write-Log (Get-LocalizedText 'Deneme çalıştırması başarılı (Paper dosyaları hazırlandı).' 'Test run passed (Paper files prepared).')
  } finally { $p.Dispose() }
}

# ---- Geyser + Floodgate (-Geyser) ----

# Newest build of a GeyserMC project: @{ Version; Build; Sha256; Url } (the Spigot download).
function Get-GeyserLatest([string]$project) {
  $d = Get-JsonDocument ($GeyserApi + '/' + $project + '/versions/latest/builds/latest')
  $version = [string]$d.version
  $build = 0
  if ($version -cnotmatch '^[0-9A-Za-z.+-]{1,32}$' -or -not [int]::TryParse([string]$d.build, [ref]$build) -or $build -le 0) { throw ((Get-LocalizedText 'GeyserMC beklenmeyen bir yanıt verdi ({0}).' 'GeyserMC gave an unexpected answer ({0}).') -f $project) }
  $sha = [string]$d.downloads.spigot.sha256
  if ($sha -cnotmatch '^[0-9a-fA-F]{64}$') { throw ((Get-LocalizedText 'GeyserMC {0} için Spigot dosyası ya da SHA-256 bildirmedi.' 'GeyserMC gave no Spigot file or SHA-256 for {0}.') -f $project) }
  return @{ Version = $version; Build = $build; Sha256 = $sha.ToLowerInvariant(); Url = ($GeyserApi + '/' + $project + '/versions/' + [Uri]::EscapeDataString($version) + '/builds/' + $build + '/downloads/spigot') }
}

function Get-FileSha256([string]$path) {
  $sha = [Security.Cryptography.SHA256]::Create()
  $fs = [IO.File]::OpenRead($path)
  try { return (-join ($sha.ComputeHash($fs) | ForEach-Object { $_.ToString('x2') })) } finally { $fs.Dispose(); $sha.Dispose() }
}

# Installs or updates Geyser and Floodgate (java\plugins). Every move is recorded and undone in reverse order on failure.
function Install-Geyser {
  $plugins = Join-Path $JavaDir 'plugins'
  $disabled = Join-Path $JavaDir 'plugins-disabled'
  $oldDir = Join-Path $JavaWorkDir 'old-geyser'
  $infoFile = Join-Path $JavaDir 'geyser.json'
  $record = Read-GeyserInfo $infoFile
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
  Set-UpdateStage (Get-LocalizedText 'GeyserMC''ye en son yapılar soruluyor' 'Asking GeyserMC for the newest builds') 3
  $latest = @{}
  $offline = $null
  if ($Auto) {
    # An automatic update only refreshes what is already on: it never turns Geyser on or moves copies out of plugins-disabled.
    if (-not (Get-ManagementSettings).JavaGeyserEnabled -or -not (Test-GeyserInstalled $JavaDir)) { throw (Get-LocalizedText 'Geyser açık değil; otomatik güncelleme yapılmadı.' 'Geyser is not on; no automatic update was done.') }
  }
  try { foreach ($g in $GeyserPlugins) { $latest[$g.Project] = Get-GeyserLatest $g.Project } }
  catch {
    $offline = $_.Exception.Message
    if ($Auto) { throw ((Get-LocalizedText 'GeyserMC''ye ulaşılamadı: ' 'GeyserMC could not be reached: ') + $offline) }
    Write-Log ((Get-LocalizedText 'GeyserMC''ye ulaşılamadı: ' 'GeyserMC could not be reached: ') + $offline)
  }
  $plan = @()
  foreach ($g in $GeyserPlugins) {
    $active = Join-Path $plugins $g.File
    $inactive = Join-Path $disabled $g.File
    $current = $null
    if ([IO.File]::Exists($active)) { $current = $active } elseif ([IO.File]::Exists($inactive)) { $current = $inactive }
    $currentSha = $null
    if ($current) { $currentSha = Get-FileSha256 $current }
    $l = $latest[$g.Project]
    if ($offline) {
      if (-not $current) { throw ((Get-LocalizedText 'GeyserMC''ye ulaşılamadı ve önceden indirilmiş bir {0} yok: {1}' 'GeyserMC could not be reached and there is no earlier copy of {0}: {1}') -f $g.Name, $offline) }
      $plan += @{ G = $g; Active = $active; Current = $current; Download = $null; Text = $g.Name }
    } elseif ($current -and $currentSha -ceq $l.Sha256) {
      $plan += @{ G = $g; Active = $active; Current = $current; Download = $null; Text = ($g.Name + ' ' + $l.Version + ' #' + $l.Build); Latest = $l }
    } else {
      if ($l.Url -notmatch $GeyserDownloadPattern) { throw ((Get-LocalizedText 'Beklenmeyen indirme adresi: ' 'Unexpected download address: ') + $l.Url) }
      $plan += @{ G = $g; Active = $active; Current = $current; Download = $l; Text = ($g.Name + ' ' + $l.Version + ' #' + $l.Build); Latest = $l }
    }
  }
  $i = 0
  foreach ($x in $plan) {
    if (-not $x.Download) { continue }
    $part = Join-Path $JavaWorkDir ($x.G.File + '.part')
    $temps.Add($part)
    $from = 10 + 40 * $i; $i++
    Invoke-VerifiedDownload $x.Download.Url $part $x.Download.Sha256 0 $from ($from + 38) $x.G.Name
    $x.Part = $part
  }
  if ((Test-HostRunning) -or (Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Sunucu bu sırada başlatılmış; değişiklik yapılmadı.' 'The server was started in the meantime; nothing was changed.') }
  Set-UpdateStage (Get-LocalizedText 'Eklentiler yerleştiriliyor' 'Placing the plugins') 92
  $moves = New-Object System.Collections.Generic.List[object]
  try {
    [void][IO.Directory]::CreateDirectory($plugins)
    foreach ($x in $plan) {
      if ($x.Download) {
        if ($x.Current) {
          [void][IO.Directory]::CreateDirectory($oldDir)
          $old = Join-Path $oldDir $x.G.File
          if ([IO.File]::Exists($old)) { [IO.File]::Delete($old) }   # only the newest old copy of each plugin is kept
          Move-Item -LiteralPath $x.Current -Destination $old
          $moves.Add(@{ From = $x.Current; To = $old })
        }
        Move-Item -LiteralPath $x.Part -Destination $x.Active
        $moves.Add(@{ From = $x.Part; To = $x.Active })
        Write-Log ((Get-LocalizedText '{0} kuruldu.' '{0} installed.') -f $x.Text)
      } elseif ($x.Current -ne $x.Active) {
        Move-Item -LiteralPath $x.Current -Destination $x.Active
        $moves.Add(@{ From = $x.Current; To = $x.Active })
        Write-Log ((Get-LocalizedText '{0}: kapalı kopya yeniden açıldı (java\plugins-disabled).' '{0}: the turned-off copy was turned back on (java\plugins-disabled).') -f $x.Text)
      } else { Write-Log ((Get-LocalizedText '{0} zaten kurulu ve güncel.' '{0} is already installed and up to date.') -f $x.Text) }
    }
    if (Write-GeyserConfig $JavaDir) { Write-Log (Get-LocalizedText 'Geyser ayarları yazıldı (Bedrock bağlantı noktası 19132, Floodgate ile giriş).' 'Geyser settings written (Bedrock port 19132, sign-in through Floodgate).') }
    $newRecord = [ordered]@{ Installed = (Get-Date).ToString('s') }
    foreach ($x in $plan) {
      if ($x.Latest) { $newRecord[$x.G.Name] = [ordered]@{ Version = $x.Latest.Version; Build = $x.Latest.Build; Sha256 = $x.Latest.Sha256 } }
      elseif ($record -and $record.($x.G.Name)) { $newRecord[$x.G.Name] = $record.($x.G.Name) }
    }
    Write-FileDurable ($infoFile + '.tmp') (ConvertTo-Json -InputObject $newRecord -Depth 4)
    Move-FileReplace ($infoFile + '.tmp') $infoFile
    [void](Write-ManagementSetting @{ JavaGeyserEnabled = $true })
  } catch {
    $reason = $_.Exception.Message
    Write-Log ((Get-LocalizedText 'ERROR: {0} Değişiklikler geri alınıyor.' 'ERROR: {0} Undoing the changes.') -f $reason)
    for ($k = $moves.Count - 1; $k -ge 0; $k--) {
      try { Move-Item -LiteralPath $moves[$k].To -Destination $moves[$k].From }
      catch { Write-Log ((Get-LocalizedText 'ERROR: geri alınamadı: ' 'ERROR: could not undo: ') + $moves[$k].To + ' (' + $_.Exception.Message + ')') }
    }
    throw ((Get-LocalizedText 'Geyser kurulamadı ({0}). Eklenti klasörü eski haline getirildi.' 'Geyser could not be installed ({0}). The plugins folder was put back as it was.') -f $reason)
  }
  $info.New = ($plan | ForEach-Object { $_.Text }) -join ', '
  $info.Status = 'done'
  $info.Stage = Get-LocalizedText 'Tamamlandı' 'Done'
  $info.Percent = 100
  $info.Message = (Get-LocalizedText 'Bedrock oyuncuları açık: {0}. Sunucu bir sonraki açılışında Bedrock oyuncularını (telefon, tablet, konsol) bu bilgisayarın adresinden, bağlantı noktası 19132 ile kabul eder.' 'Bedrock players are on: {0}. From its next start the server accepts Bedrock players (phones, tablets, consoles) at this computer''s address, port 19132.') -f $info.New
  if ($offline) { $info.Message += ' ' + (Get-LocalizedText 'GeyserMC''ye ulaşılamadığı için önceki kopyalar kullanıldı; daha yeni bir yapı olup olmadığı denetlenemedi.' 'GeyserMC could not be reached, so the earlier copies are used; whether a newer build exists could not be checked.') }
  if ($Auto) { $info.Message = (Get-LocalizedText 'Geyser ve Floodgate otomatik güncellendi: {0}.' 'Geyser and Floodgate were updated automatically: {0}.') -f $info.New }
  Write-Log $info.Message
}

# -Check: what is available (no lock needed; nothing in java\ changes).
if ($Check) {
  $result = [ordered]@{ Time = (Get-Date).ToString('s'); Installed = $null; InstalledBuild = $null; LatestBuild = $null; LatestMinecraft = $null; LatestMinecraftBuild = $null; Error = $null }
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
    $installedInfo = Read-PaperInfo
    if ($installedInfo) {
      $result.Installed = [string]$installedInfo.MinecraftVersion
      $result.InstalledBuild = [int]$installedInfo.Build
      $b = Get-NewestStableBuild ([string]$installedInfo.MinecraftVersion)
      if ($b) { $result.LatestBuild = $b.Id }
    }
    $newest = Find-NewestPaper (Get-JsonDocument $FillApi)
    if ($newest) { $result.LatestMinecraft = $newest.Details.Version; $result.LatestMinecraftBuild = $newest.Build.Id }
  } catch { $result.Error = $_.Exception.Message }
  # Geyser and Floodgate: compared with the active jars by SHA-256; a GeyserMC error does not fail the Paper check.
  $result.GeyserUpdate = $null
  if ((Get-ManagementSettings).JavaGeyserEnabled -and (Test-GeyserInstalled $JavaDir)) {
    try {
      $newer = $false
      foreach ($g in $GeyserPlugins) {
        $l = Get-GeyserLatest $g.Project
        if ((Get-FileSha256 ([IO.Path]::Combine($JavaDir, 'plugins', $g.File))) -cne [string]$l.Sha256) { $newer = $true }
      }
      $result.GeyserUpdate = $newer
    } catch { $result.GeyserError = $_.Exception.Message }
  }
  try { Write-FileDurable ($VersionsJavaFile + '.tmp') ($result | ConvertTo-Json); Move-FileReplace ($VersionsJavaFile + '.tmp') $VersionsJavaFile } catch { }
  if ($result.Error) { exit 1 }
  exit 0
}

$created = $false
$mutex = New-Object System.Threading.Mutex($true, $UpdateMutexName, [ref]$created)
if (-not $created) {
  $mutex.Dispose()
  if (-not $Panel) { Write-Host (Get-LocalizedText 'Güncelleme zaten sürüyor.' 'An update is already running.') }
  exit 1
}

$exitCode = 0
$temps = New-Object System.Collections.Generic.List[string]
try {
  foreach ($k in $CommandsDir, $LogsDir) { if (-not (Test-Path -LiteralPath $k)) { New-Item -ItemType Directory -Path $k -Force | Out-Null } }
  $logPath = Join-Path $LogsDir ('update_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log')
  $script:record = New-Object IO.StreamWriter($logPath, $true, $utf8)
  $script:record.AutoFlush = $true
  Write-UpdateProgress -Force

  if (-not (Test-X64Machine)) { throw (Get-LocalizedText 'Java sunucusu yalnızca x64 (64 bit Intel/AMD) Windows''ta kurulabilir.' 'The Java server can only be installed on x64 (64-bit Intel/AMD) Windows.') }
  if (Test-MaintenanceRunning) { throw (Get-LocalizedText 'Yedekten geri yükleme sürüyor. Geri yükleme bitince yeniden deneyin.' 'A backup is being restored. Try again when the restore finishes.') }
  if (Test-AppUpdateRunning) { throw (Get-LocalizedText 'Sunucu Paneli güncelleniyor. Bitince yeniden deneyin.' 'The Server Panel is being updated. Try again when it finishes.') }
  if ((Test-HostRunning) -or (Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Sunucu çalışıyor. Önce sunucuyu kapatın.' 'The server is running. Stop the server first.') }
  $installedInfo = Read-PaperInfo
  if ($FirstInstall) {
    if ((Test-Path -LiteralPath $PaperJar) -and $installedInfo) { throw (Get-LocalizedText 'Java sunucusu zaten kurulu. Güncellemek için Sürüm kartını kullanın.' 'The Java server is already installed. Use the Version card to update it.') }
    if (-not (Test-JavaEula (Join-Path $JavaDir 'eula.txt'))) { throw (Get-LocalizedText 'Minecraft EULA kabul edilmemiş; kurulum yapılmadı. Panelde EULA kutusunu işaretleyin.' 'The Minecraft EULA has not been accepted; nothing was installed. Tick the EULA box in the panel.') }
    Write-Log ((Get-LocalizedText 'Java sunucusu şu klasöre kurulacak: ' 'The Java server will be installed in: ') + $JavaDir)
  } else {
    if (-not (Test-Path -LiteralPath $PaperJar) -or -not $installedInfo) { throw (Get-LocalizedText 'Java sunucusu kurulu değil; önce panelden kurun.' 'The Java server is not installed; install it in the panel first.') }
    $info.Old = Get-PaperVersionText $installedInfo
  }
  [void][IO.Directory]::CreateDirectory($JavaWorkDir)
  if ($Geyser) { Install-Geyser; return }

  Set-UpdateStage (Get-LocalizedText 'PaperMC''ye sürümler soruluyor' 'Asking PaperMC for the versions') 2
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
  if ($FirstInstall -or $Upgrade) {
    $found = Find-NewestPaper (Get-JsonDocument $FillApi)
    if (-not $found) { throw (Get-LocalizedText 'Desteklenen ve kararlı bir Paper sürümü bulunamadı.' 'No supported, stable Paper version was found.') }
    $details = $found.Details; $build = $found.Build
  } else {
    $details = Get-PaperVersionDetails ([string]$installedInfo.MinecraftVersion)
    $build = Get-NewestStableBuild ([string]$installedInfo.MinecraftVersion)
    if (-not $build) { throw ((Get-LocalizedText '{0} için kararlı Paper yapısı bulunamadı.' 'No stable Paper build was found for {0}.') -f [string]$installedInfo.MinecraftVersion) }
    if ($details.JavaMinimum -le 0) { $details.JavaMinimum = [int]$installedInfo.JavaMajor; $details.Flags = @($installedInfo.Flags) }
  }
  $targetText = 'Paper ' + $details.Version + ' #' + $build.Id
  $info.New = $targetText
  if ($Upgrade -and $installedInfo -and [string]$installedInfo.MinecraftVersion -cne $details.Version) {
    Write-Log ((Get-LocalizedText 'UYARI: Minecraft {0} sürümüne geçiliyor; bu sürümle açılan dünya eski sürüme geri dönemez (önce yedek alınır).' 'WARNING: moving to Minecraft {0}; a world opened with it cannot go back to the old version (a backup is made first).') -f $details.Version)
  }
  if ($build.Url -notmatch $PaperDownloadPattern) { throw ((Get-LocalizedText 'Beklenmeyen indirme adresi: ' 'Unexpected download address: ') + $build.Url) }

  Set-UpdateStage (Get-LocalizedText 'Java çalışma ortamı denetleniyor' 'Checking the Java runtime') 4
  $releases = Get-JsonDocument ($AdoptiumApi + '/info/available_releases')
  $major = Get-RequiredJavaMajor $details.JavaMinimum @($releases.available_lts_releases)
  if (-not $major) { throw ((Get-LocalizedText 'Paper {0} için uygun bir Java LTS sürümü bulunamadı (en az Java {1}).' 'No suitable Java LTS version was found for Paper {0} (Java {1} or newer).') -f $details.Version, $details.JavaMinimum) }
  $assets = Get-JsonDocument ($AdoptiumApi + '/assets/latest/' + $major + '/hotspot?architecture=x64&image_type=jre&os=windows&vendor=eclipse')
  $asset = @($assets)[0]
  if (-not $asset -or -not $asset.binary.package.link -or [string]$asset.binary.package.checksum -cnotmatch '^[0-9a-fA-F]{64}$') { throw ((Get-LocalizedText 'Java {0} çalışma ortamı bulunamadı.' 'The Java {0} runtime was not found.') -f $major) }
  $runtimeName = [string]$asset.release_name
  $installedMajor = Get-InstalledJavaMajor
  $needRuntime = $installedMajor -lt $major -or -not $installedInfo -or [string]$installedInfo.Runtime -cne $runtimeName
  if (-not $FirstInstall -and -not $needRuntime -and $installedInfo -and [string]$installedInfo.MinecraftVersion -ceq $details.Version -and [int]$installedInfo.Build -eq $build.Id) {
    $info.Status = 'upToDate'
    $info.Stage = Get-LocalizedText 'Güncel' 'Up to date'
    $info.Percent = 100
    $info.Message = (Get-LocalizedText 'Java sunucusu zaten en son yapıda ({0}, {1}).' 'The Java server is already on the latest build ({0}, {1}).') -f $targetText, $runtimeName
    Write-Log $info.Message
    return
  }

  $runtimeNew = $null
  if ($needRuntime) {
    $link = [string]$asset.binary.package.link
    if ($link -notmatch $RuntimeDownloadPattern) { throw ((Get-LocalizedText 'Beklenmeyen indirme adresi: ' 'Unexpected download address: ') + $link) }
    $zip = Join-Path $JavaWorkDir 'runtime.zip.part'
    $temps.Add($zip)
    Write-Log ((Get-LocalizedText 'Java çalışma ortamı indirilecek: {0} ({1})' 'The Java runtime will be downloaded: {0} ({1})') -f $runtimeName, $link)
    Invoke-VerifiedDownload $link $zip ([string]$asset.binary.package.checksum) ([long]$asset.binary.package.size) 5 45 ('Java ' + $major)
    Set-UpdateStage (Get-LocalizedText 'Java çalışma ortamı açılıyor' 'Extracting the Java runtime') 46
    $extract = Join-Path $JavaWorkDir 'runtime-new'
    $temps.Add($extract)
    if (Test-Path -LiteralPath $extract) { Remove-Item -LiteralPath $extract -Recurse -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $extract)
    Remove-Item -LiteralPath $zip -Force
    $tops = @(Get-ChildItem -LiteralPath $extract -Force)
    if ($tops.Count -ne 1 -or -not $tops[0].PSIsContainer -or -not (Test-Path -LiteralPath ([IO.Path]::Combine($tops[0].FullName, 'bin', 'java.exe')))) { throw (Get-LocalizedText 'İndirilen Java paketinin içeriği beklenen gibi değil (tek klasör ve bin\java.exe).' 'The downloaded Java package does not look as expected (one folder with bin\java.exe).') }
    $runtimeNew = $tops[0].FullName
  }

  $jarNew = Join-Path $JavaWorkDir 'paper-new.jar'
  $temps.Add($jarNew)
  Invoke-VerifiedDownload $build.Url $jarNew $build.Sha256 $build.Size 50 80 'Paper'

  if ((Test-HostRunning) -or (Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Sunucu bu sırada başlatılmış; değişiklik yapılmadı.' 'The server was started in the meantime; nothing was changed.') }
  if (-not $FirstInstall -and (Test-Path -LiteralPath $WorldsDir) -and @(Get-ChildItem -LiteralPath $WorldsDir -Force).Count -gt 0) {
    Set-UpdateStage (Get-LocalizedText 'Yedek alınıyor' 'Making a backup') 82
    $y = New-Backup
    Write-Log ((Get-LocalizedText 'Yedek alındı: {0} ({1} MB).' 'Backup saved: {0} ({1} MB).') -f $y.Path, $y.MB)
  }

  Set-UpdateStage (Get-LocalizedText 'Dosyalar yerleştiriliyor' 'Placing the files') 86
  $oldFolder = $null
  if ($installedInfo) { $oldFolder = Join-Path $JavaWorkDir ('old-' + [string]$installedInfo.MinecraftVersion + '-' + [string]$installedInfo.Build) }
  else { $oldFolder = Join-Path $JavaWorkDir ('old-pre-install_' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
  if (Test-Path -LiteralPath $oldFolder) { $oldFolder += '_' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
  $moved = New-Object System.Collections.Generic.List[object]
  $infoNew = Join-Path $JavaWorkDir 'paper-new.json'
  $temps.Add($infoNew)
  $runtimeText = $runtimeName
  if (-not $needRuntime -and $installedInfo) { $runtimeText = [string]$installedInfo.Runtime }
  $paperRecord = [ordered]@{ MinecraftVersion = $details.Version; Build = $build.Id; Sha256 = $build.Sha256.ToLowerInvariant(); JavaMajor = $major; Flags = @($details.Flags | Where-Object { Test-JvmFlag $_ }); Runtime = $runtimeText; Installed = (Get-Date).ToString('s') }
  if (-not $needRuntime -and $installedInfo) { $paperRecord.JavaMajor = $installedMajor }
  [IO.File]::WriteAllText($infoNew, (ConvertTo-Json -InputObject $paperRecord -Depth 4), $utf8)
  try {
    $items = @(@{ Target = $PaperJar; New = $jarNew }, @{ Target = $PaperInfoFile; New = $infoNew })
    if ($runtimeNew) { $items += @{ Target = $JavaRuntimeDir; New = $runtimeNew } }
    foreach ($it in $items) {
      $old = $null
      if (Test-Path -LiteralPath $it.Target) {
        if (-not (Test-Path -LiteralPath $oldFolder)) { New-Item -ItemType Directory -Path $oldFolder | Out-Null }
        $old = Join-Path $oldFolder ([IO.Path]::GetFileName($it.Target))
        Move-Item -LiteralPath $it.Target -Destination $old
      }
      $moved.Add([pscustomobject]@{ Target = $it.Target; Old = $old; New = $it.New })
      Move-Item -LiteralPath $it.New -Destination $it.Target
    }
    Set-UpdateStage (Get-LocalizedText 'Deneme çalıştırması (Paper hazırlanıyor)' 'Test run (preparing Paper)') 90
    Invoke-SmokeTest
  } catch {
    $reason = $_.Exception.Message
    Write-Log ((Get-LocalizedText 'ERROR: {0} Değişiklikler geri alınıyor.' 'ERROR: {0} Undoing the changes.') -f $reason)
    if (Undo-JavaUpdate $moved) {
      if ((Test-Path -LiteralPath $oldFolder) -and @(Get-ChildItem -LiteralPath $oldFolder -Force).Count -eq 0) { Remove-Item -LiteralPath $oldFolder -Force }
      if ($FirstInstall) { throw ((Get-LocalizedText 'Java sunucusu kurulamadı ({0}). Hiçbir şey kurulmadı.' 'The Java server could not be installed ({0}). Nothing was installed.') -f $reason) }
      throw ((Get-LocalizedText 'Güncelleme yapılamadı ({0}). Eski sürüm yerinde bırakıldı; sunucu eskisi gibi çalışır.' 'The update could not be done ({0}). The old version was left in place; the server works as before.') -f $reason)
    }
    throw ((Get-LocalizedText 'Güncelleme yapılamadı ({0}) ve geri alma tamamlanamadı. Eski dosyalar şurada: {1}' 'The update could not be done ({0}), and undoing could not be completed. The old files are here: {1}') -f $reason, $oldFolder)
  }
  if ($FirstInstall) {
    foreach ($k in $JavaWorldsDir, $JavaBackupsDir) { [void][IO.Directory]::CreateDirectory($k) }
    if (Write-JavaDefaultProperties $PropertiesFile) { Write-Log (Get-LocalizedText 'Varsayılan server.properties yazıldı (izin listesi açık, bağlantı noktası 25565).' 'Default server.properties written (allow-list on, port 25565).') }
    if (Write-BStatsDisabled $JavaDir) { Write-Log (Get-LocalizedText 'Kullanım istatistikleri (bStats) kapatıldı.' 'Usage statistics (bStats) turned off.') }
  }
  # Only the newest old-* folder is kept.
  foreach ($d in @(Get-ChildItem -LiteralPath $JavaWorkDir -Directory | Where-Object { $_.Name -like 'old-*' -and $_.FullName -ne $oldFolder })) {
    if (-not (Test-Path -LiteralPath $oldFolder)) { break }
    Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log ((Get-LocalizedText 'Daha eski sürümün dosyaları silindi: ' 'Deleted the files of an older version: ') + $d.Name)
  }
  if (Test-Path -LiteralPath $oldFolder) { Write-Log ((Get-LocalizedText 'Eski sürümün dosyaları saklandı: ' 'The old version''s files were kept in: ') + $oldFolder) }

  $info.Status = 'done'
  $info.Stage = Get-LocalizedText 'Tamamlandı' 'Done'
  $info.Percent = 100
  if ($FirstInstall) { $info.Message = (Get-LocalizedText 'Java sunucusu kuruldu: {0} ({1}).' 'The Java server was installed: {0} ({1}).') -f $targetText, $runtimeText }
  else { $info.Message = (Get-LocalizedText 'Java sunucusu güncellendi: {0} -> {1} ({2}).' 'The Java server was updated: {0} -> {1} ({2}).') -f $info.Old, $targetText, $runtimeText }
  Write-Log $info.Message
} catch {
  $exitCode = 1
  $info.Status = 'error'
  $info.Message = $_.Exception.Message
  Write-Log ('ERROR: ' + $_.Exception.Message)
} finally {
  foreach ($t in $temps) {
    try {
      if ([IO.File]::Exists($t)) { [IO.File]::Delete($t) }
      elseif ([IO.Directory]::Exists($t)) { [IO.Directory]::Delete($t, $true) }
    } catch { }
  }
  if ($info.Status -eq 'running') { $info.Status = 'error'; $info.Message = Get-LocalizedText 'Java kurulumu/güncellemesi beklenmedik şekilde durdu.' 'The Java installation/update stopped unexpectedly.' }
  $info.End = (Get-Date).ToString('s')
  Write-UpdateProgress -Force
  if ($script:record) { try { $script:record.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $exitCode
