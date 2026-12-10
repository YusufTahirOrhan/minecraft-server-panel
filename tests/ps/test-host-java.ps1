# server-host.ps1 in Java mode, run for real in a scratch install with a FAKE java.exe (tests\ps\fake-java.cs, compiled to
# <root>\java\runtime\bin\java.exe): JVM arguments, log parsing (join/leave/UUID, chat spoof), welcome, positions, playit off,
# the map snapshot (save-off / save-all flush / save-on), graceful stop, Java backup, last-shutdown.json, refusals. The mutex names of the scratch common.ps1 copy are unique
# test names; the Bedrock folder must stay untouched. No network, no real Java.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'host-java'
$commonText = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$tag = [Guid]::NewGuid().ToString('N').Substring(0, 10)
$commonText = [regex]::Replace($commonText, "'Local\\MinecraftServerPanel\.(Host|Update|Restore|Panel)'", { param($m) "'Local\MSP-Test-" + $tag + '.' + $m.Groups[1].Value + "'" })
[IO.File]::WriteAllText($commonPath, $commonText, (New-Object Text.UTF8Encoding($true)))
. (Join-Path $fakeApp 'java.ps1')
Check ($HostMutexName -ceq ('Local\MSP-Test-' + $tag + '.Host' + $MutexNameSuffix) -and $UpdateMutexName -like 'Local\MSP-Test-*' -and $MaintenanceMutexName -like 'Local\MSP-Test-*' -and $PanelMutexName -like 'Local\MSP-Test-*') 'scratch common.ps1 uses unique test mutex names'
Use-Edition 'java'
$utf8n = New-Object Text.UTF8Encoding($false)
$PsExe = Join-Path $PSHOME 'powershell.exe'

# ---- scratch Java install ----
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $JavaExe))
$src = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fake-java.cs'))
Add-Type -TypeDefinition $src -OutputAssembly $JavaExe -OutputType ConsoleApplication -ReferencedAssemblies System.Core
Check (Test-Path -LiteralPath $JavaExe) ('fake java.exe compiled into the scratch install: ' + $JavaExe)
[IO.File]::WriteAllBytes($PaperJar, [byte[]](0x50, 0x4B, 3, 4))
[IO.File]::WriteAllText($PaperInfoFile, '{"MinecraftVersion":"26.3","Build":273,"Sha256":"00","JavaMajor":25,"Flags":["-XX:+UseG1GC","-XX:MaxGCPauseMillis=200","-XX:Bad flag","-Dx=y","-XX:+A&calc"],"Runtime":"jdk-25.0.1+8"}', $utf8n)
Write-JavaEula (Join-Path $JavaDir 'eula.txt')
[void](Write-JavaDefaultProperties $PropertiesFile)
[void][IO.Directory]::CreateDirectory((Join-Path $JavaWorldsDir 'world'))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\level.dat'), [byte[]](1, 2, 3, 4))
[void][IO.Directory]::CreateDirectory((Join-Path $JavaWorldsDir 'world_nether\DIM-1'))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world_nether\DIM-1\r.0.0.mca'), [byte[]](5, 6))
[IO.File]::WriteAllText((Join-Path $JavaDir 'whitelist.json'), '[]', $utf8n)
[IO.File]::WriteAllText((Join-Path $JavaDir 'eula-not-in-backup.txt'), 'x', $utf8n)
[void][IO.Directory]::CreateDirectory((Join-Path $JavaDir 'config'))
[IO.File]::WriteAllText((Join-Path $JavaDir 'config\paper-global.yml'), 'x: 1', $utf8n)
[IO.File]::WriteAllText((Join-Path $JavaDir 'usercache.json'), '[{"name":"Bob","uuid":"11111111-2222-3333-4444-555555555555","expiresOn":"x"}]', $utf8n)
# Bedrock files that must not change
[IO.File]::WriteAllBytes((Join-Path $BedrockDir 'bedrock_server.exe'), [byte[]](1))
[void][IO.Directory]::CreateDirectory((Join-Path $BedrockDir 'worlds\Test'))
# Names of all entries, and for files size + last write time + SHA-256 read from the file itself. Directory timestamps and the
# size/time copies in the parent directory entry (what Get-ChildItem returns) are left out: NTFS may update those copies
# later (seen once on a busy run), while any added, removed or changed entry still shows up here.
function Get-Listing([string]$d) { (@(Get-ChildItem -LiteralPath $d -Recurse -Force | Sort-Object FullName | ForEach-Object { if ($_.PSIsContainer) { $_.FullName + '|dir' } else { $fi = New-Object IO.FileInfo($_.FullName); $_.FullName + '|' + $fi.Length + '|' + [IO.File]::GetLastWriteTimeUtc($_.FullName).Ticks + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } }) -join "`n") }
$bedrockBefore = Get-Listing $BedrockDir
$settingsJson = '{"ServerEdition":"java","JavaMemoryMB":2048,"InternetEnabled":true,"MinimapEnabled":true,"AutoShutdownMinutes":0,"WelcomeEnabled":true,"Language":"en"}'
[IO.File]::WriteAllText($ManagementSettingsFile, $settingsJson, $utf8n)
$record = Join-Path $work 'fake-java-record.txt'
$env:FAKE_JAVA_LOG = $record
$env:FAKE_JAVA_MODE = 'normal'

function Start-TestHost {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PsExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $fakeApp 'server-host.ps1') + '"'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $fakeApp
  return [System.Diagnostics.Process]::Start($psi)
}
function Read-StatusNow { try { return ([IO.File]::ReadAllText($StatusFile, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null } }
function Wait-Until([scriptblock]$cond, [int]$seconds = 30) {
  $end = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $end) { if (& $cond) { return $true }; Start-Sleep -Milliseconds 200 }
  return $false
}
function Read-RecordShared { $fs = New-Object IO.FileStream($record, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete'); try { return (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() } }
# The fake server appends to the record while the test reads it: share the file and retry while it is busy.
function Get-RecordText { for ($i = 0; $i -lt 50; $i++) { if (-not [IO.File]::Exists($record)) { return '' }; try { return (Read-RecordShared) } catch { Start-Sleep -Milliseconds 20 } }; if ([IO.File]::Exists($record)) { return (Read-RecordShared) } else { return '' } }
function Get-HostLog { $l = Get-ChildItem -LiteralPath $LogsDir -Filter 'server_*.log' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1; if (-not $l) { return '' }; $fs = New-Object IO.FileStream($l.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete'); try { return (New-Object IO.StreamReader($fs, $utf8n)).ReadToEnd() } finally { $fs.Dispose() } }
function Stop-FakeJava { Get-Process -Name 'java' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $JavaExe } | Stop-Process -Force -ErrorAction SilentlyContinue }

# ================= normal session =================
$h = Start-TestHost
try {
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) 'host (Java mode) reaches running with the fake server'
  $s = Read-StatusNow
  Check ($s.Edition -ceq 'java' -and $s.Version -ceq 'Paper 26.3 #273' -and $s.World -ceq 'world' -and $s.ServerPid -gt 0) ('status.json: Edition java, Version, World: ' + ($s | ConvertTo-Json -Compress -Depth 3))
  Check ($s.Internet.Status -ceq 'off') 'online play stays off in Java mode (InternetEnabled true in the settings)'
  $r = Get-RecordText
  Check ($r.Contains('ARGS=-Xms2048M -Xmx2048M -XX:+UseG1GC -XX:MaxGCPauseMillis=200 -Dfile.encoding=UTF-8 -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8 -Dnet.kyori.ansi.colorLevel=none -jar paper.jar --nogui --world-container worlds')) ('JVM arguments: memory from the setting, only valid -XX flags: ' + $r.Split([char]10)[0])
  Check ($r.Contains('CWD=' + $JavaDir)) 'working directory: java\'
  Write-CommandFile 'test-join Alex'
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players) -contains 'Alex' }) 'join line -> player in status.json'
  Check (Wait-Until { (Get-RecordText).Contains('IN=tellraw Alex {"text":"Welcome, Alex! Players online: 1.","color":"yellow"}') }) 'welcome message sent with tellraw to that player'
  Check ((Get-RecordText).Contains('FIRSTBYTE=74')) 'first byte on the server input is "t" (no UTF-8 BOM)'
  $s = Read-StatusNow
  $alex = @($s.PlayerDetails | Where-Object { $_.Name -ceq 'Alex' })[0]
  Check ($alex.Uuid -match '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-a[0-9a-f]{3}-[0-9a-f]{12}$' -and $null -eq $alex.PSObject.Properties['Xuid']) ('player record keyed by UUID (from the UUID line): ' + ($alex | ConvertTo-Json -Compress))
  Write-CommandFile 'test-join-nouuid Bob'
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players) -contains 'Bob' }) 'second player'
  $bob = @((Read-StatusNow).PlayerDetails | Where-Object { $_.Name -ceq 'Bob' })[0]
  Check ($bob.Uuid -ceq '11111111-2222-3333-4444-555555555555') 'UUID from usercache.json when the server printed none'
  Write-CommandFile 'test-chat Alex Carl joined the game'
  Write-CommandFile '__POSITION__'
  Check (Wait-Until { $p = $null; try { $p = [IO.File]::ReadAllText($PositionsFile) | ConvertFrom-Json } catch { }; $p -and @($p.Players).Count -eq 2 }) 'positions.json (app\java) written for both players'
  $p = [IO.File]::ReadAllText($PositionsFile) | ConvertFrom-Json
  $pa = @($p.Players | Where-Object { $_.Name -ceq 'Alex' })[0]
  Check ($pa.Dimension -eq 1 -and $pa.X -eq 1.5 -and $pa.Y -eq 70 -and $pa.Z -le -2.2 -and $pa.Z -ge -2.3 -and $pa.Yaw -eq 45 -and $pa.XpLevel -eq 7) ('position record (with XpLevel): ' + ($pa | ConvertTo-Json -Compress))
  Check (@((Read-StatusNow).Players).Count -eq 2 -and -not (@((Read-StatusNow).Players) -contains 'Carl')) 'chat "Carl joined the game" did not add a player'
  $log = Get-HostLog
  Check (-not $log.Contains('has the following entity data') -and $log.Contains('<Alex> Carl joined the game')) 'position answers kept out of the log; chat logged'
  Check ($log.Contains('Server ready. Java players: Multiplayer > Add Server > address: ') -and $log.Contains('Starting the Java server (Paper 26.3 #273).') -and -not $log.Contains('Starting online play')) 'log: Java start/ready lines, no online play'
  Check ([IO.File]::Exists((Join-Path $JavaStateDir 'players.json')) -and -not [IO.File]::Exists((Join-Path $fakeApp 'players.json'))) 'player history in app\java\players.json (not the Bedrock one)'
  $hist = [IO.File]::ReadAllText((Join-Path $JavaStateDir 'players.json')) | ConvertFrom-Json
  Check (@($hist | Where-Object { $_.Name -ceq 'Alex' -and $_.Uuid -and $_.SessionCount -eq 1 }).Count -eq 1) 'history record with Uuid and session count'
  Write-CommandFile "test-leave Alex`ntest-leave Bob"
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players).Count -eq 0 }) 'leave lines -> nobody online'
  $pf = Join-Path $JavaStateDir ('stats\progress-' + (Get-MinimapWorldKey 'world') + '.json')
  Check (Wait-Until { [IO.File]::Exists($pf) }) 'how-far-they-got progress written to app\java\stats when the players left'
  $pr = $null; try { $pr = [IO.File]::ReadAllText($pf) | ConvertFrom-Json } catch { }
  $pp = $null; if ($pr) { $pp = @($pr.Players.PSObject.Properties | ForEach-Object { $_.Value } | Where-Object { $_.N -ceq 'Alex' })[0] }
  Check ($pp -and $pp.Xp -eq 7 -and $pp.Dim.'1'.MaxY -eq 70 -and $null -ne $pp.Heat.'1'.'0,-1') ('progress record: level 7, Nether, heat cell 0,-1: ' + ($pp | ConvertTo-Json -Compress -Depth 5))
  # Map snapshot: save-off -> save-all flush -> the overworld's region files copied -> save-on; the answer lists every file.
  $regionDir = [IO.Path]::Combine($JavaWorldsDir, 'world', 'dimensions', 'minecraft', 'overworld', 'region')
  [void][IO.Directory]::CreateDirectory($regionDir)
  $regionBytes = New-Object byte[] 12288
  for ($i = 0; $i -lt $regionBytes.Length; $i++) { $regionBytes[$i] = [byte]($i % 251) }
  [IO.File]::WriteAllBytes((Join-Path $regionDir 'r.0.0.mca'), $regionBytes)
  [IO.File]::WriteAllBytes((Join-Path $regionDir 'r.-1.0.mca'), [byte[]](1, 2, 3))
  [IO.File]::WriteAllBytes((Join-Path $regionDir 'notes.txt'), [byte[]](1))
  $snapDir = Join-Path (Join-Path $MinimapDir (Get-MinimapDirKey 'world' $true)) 'snapshot'
  Check ($snapDir -ne (Join-Path (Join-Path $MinimapDir (Get-MinimapWorldKey 'world')) 'snapshot')) 'Java map folder: its own key ("java:" + world)'
  $mark = (Get-RecordText).Length
  Write-CommandFile '__MINIMAP_SNAPSHOT__:abc123'
  $ready = Join-Path $snapDir 'ready-abc123.json'
  Check (Wait-Until { [IO.File]::Exists($ready) }) 'map snapshot answered (ready-abc123.json)'
  $a = $null; try { $a = [IO.File]::ReadAllText($ready) | ConvertFrom-Json } catch { }
  Check ($a -and $a.Ok -eq $true -and $a.Mode -ceq 'hold' -and $a.World -ceq 'world' -and @($a.Files).Count -eq 2 -and @($a.Files | Where-Object { $_.Name -ceq 'r.0.0.mca' -and $_.Length -eq 12288 }).Count -eq 1) ('map snapshot result: ' + ($a | ConvertTo-Json -Compress -Depth 3))
  Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $snapDir 'r.0.0.mca'))) -ceq [Convert]::ToBase64String($regionBytes) -and -not [IO.File]::Exists((Join-Path $snapDir 'notes.txt'))) 'region files copied whole; other files not'
  Check (Wait-Until { (Get-RecordText).Substring($mark).Contains("IN=save-on`n") }) 'saving resumed (save-on)'
  $snapRecord = (Get-RecordText).Substring($mark)
  $iOff = $snapRecord.IndexOf("IN=save-off`n"); $iFlush = $snapRecord.IndexOf("IN=save-all flush`n"); $iOn = $snapRecord.IndexOf("IN=save-on`n")
  Check ($iOff -ge 0 -and $iFlush -gt $iOff -and $iOn -gt $iFlush -and -not $snapRecord.Contains('save hold')) ('map snapshot commands in order: save-off, save-all flush, save-on: ' + $snapRecord.Replace("`n", ' | '))
  Start-Sleep -Milliseconds 500
  $log = Get-HostLog
  Check (-not $log.Contains('Automatic saving is now') -and -not $log.Contains('Saved the game') -and -not $log.Contains('map snapshot failed')) 'map snapshot answers kept out of the log, no warning'
  # A save command typed on the console while saving is off is tracked; a snapshot is then refused ("user save hold").
  Write-CommandFile 'save-off'
  Start-Sleep -Milliseconds 700
  Write-CommandFile '__MINIMAP_SNAPSHOT__:def456'
  $ready2 = Join-Path $snapDir 'ready-def456.json'
  Check (Wait-Until { [IO.File]::Exists($ready2) }) 'second map snapshot answered'
  $a2 = $null; try { $a2 = [IO.File]::ReadAllText($ready2) | ConvertFrom-Json } catch { }
  Check ($a2 -and $a2.Ok -eq $false -and $a2.Mode -ceq 'refused' -and $a2.Reason -ceq 'user save hold') ('refused while the user holds saving: ' + ($a2 | ConvertTo-Json -Compress -Depth 3))
  Write-CommandFile 'save-on'
  Write-CommandFile '__STOP__'
  Check ($h.WaitForExit(60000)) 'host exits after __STOP__'
} finally {
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
}
$r = Get-RecordText
Check ($r.Contains("IN=list`n") -and $r.Contains("IN=stop`n") -and -not $r.Contains('save hold') -and -not $r.Contains('IN=__')) 'graceful stop: list, stop; no Bedrock save commands, no internal commands forwarded'
Check (-not [IO.File]::Exists($StatusFile)) 'status.json removed after the stop'
$ls = [IO.File]::ReadAllText($LastShutdownFile) | ConvertFrom-Json
Check ($ls.Edition -ceq 'java' -and $ls.ExitCode -eq 0 -and -not $ls.Forced -and $ls.Backup -like ($JavaBackupsDir + '\backup_*.zip') -and @($ls.Errors).Count -eq 0) ('last-shutdown.json: ' + ($ls | ConvertTo-Json -Compress))
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::OpenRead($ls.Backup)
try { $names = @($z.Entries | ForEach-Object { $_.FullName }) } finally { $z.Dispose() }
Check ($names -ccontains 'worlds/world/level.dat' -and $names -ccontains 'worlds/world_nether/DIM-1/r.0.0.mca' -and $names -ccontains 'server.properties' -and $names -ccontains 'whitelist.json' -and $names -ccontains 'config/paper-global.yml' -and -not ($names -ccontains 'eula.txt') -and -not ($names -ccontains 'paper.jar') -and -not ($names -ccontains 'eula-not-in-backup.txt')) ('Java backup contents: ' + ($names -join ', '))
Check ((Get-Listing $BedrockDir) -ceq $bedrockBefore -and -not [IO.Directory]::Exists((Join-Path $BedrockDir 'backups'))) 'Bedrock folder untouched (no backup there)'
Check (@(Get-Process -Name 'java' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $JavaExe }).Count -eq 0) 'no fake java process left'

# ================= backup while running: the panel's "Back up now" (__BACKUP_NOW__), the real worker =================
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\session.lock'), [byte[]](0xE2, 0x98, 0x83))
[IO.File]::WriteAllText($record, '', $utf8n)
$backupsBefore = @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip').Count
$h = Start-TestHost
try {
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) 'backup now: host reaches running'
  $s = Read-StatusNow
  Check ($null -ne $s.LiveBackup -and $null -eq $s.LiveBackup.State -and $s.LiveBackup.Locked -eq $false) ('status.json LiveBackup record: ' + ($s.LiveBackup | ConvertTo-Json -Compress))
  $lock = New-Object IO.FileStream((Join-Path $JavaWorldsDir 'world\session.lock'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)   # as Paper keeps it
  try {
    Write-CommandFile '__BACKUP_NOW__'
    Check (Wait-Until { $s = Read-StatusNow; $s -and $s.LiveBackup.LastOk -eq $true } 90) ('backup now: done while the server runs: ' + ((Read-StatusNow).LiveBackup | ConvertTo-Json -Compress))
  } finally { $lock.Dispose() }
  $r = Get-RecordText
  $i1 = $r.IndexOf('IN=save-off'); $i2 = $r.IndexOf('IN=save-all flush'); $i3 = $r.IndexOf('IN=save-on')
  Check ($i1 -ge 0 -and $i2 -gt $i1 -and $i3 -gt $i2 -and ([regex]::Matches($r, 'IN=save-on')).Count -eq 1 -and -not $r.Contains('IN=__BACKUP_NOW__')) 'backup now: save-off, save-all flush, save-on once; the command itself not forwarded'
  $log = Get-HostLog
  Check ($log.Contains('Starting a backup while the server runs.') -and $log -match 'Backup made while running: .*backup_[0-9_-]+\.zip \([0-9.]+ MB\); saving was paused for [0-9.]+ s\.') 'backup now: log lines'
  Check (-not $log.Contains('Automatic saving is now disabled') -and -not $log.Contains('Saved the game') -and -not $log.Contains('Automatic saving is now enabled')) 'backup now: the save answers kept out of the log'
  Check (@(Get-ChildItem -LiteralPath $BackupStagingDir -Force -ErrorAction SilentlyContinue).Count -eq 0) 'backup now: staging folder empty'
  $all = @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip' | Sort-Object Name)
  $zip = $all[$all.Count - 1].FullName
  $z = [IO.Compression.ZipFile]::OpenRead($zip)
  try { $names = @($z.Entries | ForEach-Object { $_.FullName }) } finally { $z.Dispose() }
  Check ($all.Count -eq $backupsBefore + 1 -and (Get-BackupKind $zip) -ceq 'running' -and $names -ccontains 'worlds/world/level.dat' -and $names -ccontains 'worlds/world_nether/DIM-1/r.0.0.mca' -and -not ($names -ccontains 'worlds/world/session.lock')) ('backup now: a running backup without session.lock: ' + ($names -join ', '))
  Write-CommandFile '__STOP__'
  Check ($h.WaitForExit(60000)) 'host exits'
} finally {
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
}
Check (@(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip').Count -eq $backupsBefore + 2) 'backup now: the stop still makes its own backup'
# save-all fails: saving is resumed, no backup
$env:FAKE_JAVA_SAVE = 'fail'
[IO.File]::WriteAllText($record, '', $utf8n)
$backupsBefore = @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip').Count
$h = Start-TestHost
try {
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) 'save-all fails: host reaches running'
  Write-CommandFile '__BACKUP_NOW__'
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.LiveBackup.LastOk -eq $false } 60) 'save-all fails: the backup fails'
  Check (Wait-Until { (Get-RecordText).Contains('IN=save-on') } 10) 'save-all fails: save-on sent'
  Check ((Get-HostLog).Contains('WARNING: the backup while running failed (saving was resumed): the server could not save the world') -and @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip').Count -eq $backupsBefore) 'save-all fails: warning logged, no backup made'
  Write-CommandFile '__STOP__'
  Check ($h.WaitForExit(60000)) 'host exits'
} finally {
  Remove-Item Env:\FAKE_JAVA_SAVE -ErrorAction SilentlyContinue
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
}
Remove-Item -LiteralPath (Join-Path $JavaWorldsDir 'world\session.lock') -Force

# ================= Bedrock players through Geyser + Floodgate (JavaGeyserEnabled, both plugin jars present) =================
[void][IO.Directory]::CreateDirectory((Join-Path $JavaDir 'plugins'))
[IO.File]::WriteAllBytes((Join-Path $JavaDir 'plugins\Geyser-Spigot.jar'), [byte[]](0x50, 0x4B))
[IO.File]::WriteAllBytes((Join-Path $JavaDir 'plugins\floodgate-spigot.jar'), [byte[]](0x50, 0x4B))
[IO.File]::WriteAllText($ManagementSettingsFile, $settingsJson.Replace('"Language":"en"', '"Language":"en","JavaGeyserEnabled":true'), $utf8n)
[IO.File]::WriteAllText($record, '', $utf8n)
$h = Start-TestHost
try {
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) 'Geyser on: host reaches running'
  Write-CommandFile 'test-join-floodgate .Steve_Phone'
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players) -contains '.Steve_Phone' }) 'Floodgate join line (".Steve_Phone") -> Bedrock player in status.json'
  $st = @((Read-StatusNow).PlayerDetails | Where-Object { $_.Name -ceq '.Steve_Phone' })[0]
  Check ($st.Uuid -ceq '00000000-0000-0000-0009-01f64f65c7c3') ('Bedrock player keyed by the Floodgate UUID: ' + ($st | ConvertTo-Json -Compress))
  Check (Wait-Until { (Get-RecordText).Contains('IN=tellraw .Steve_Phone {"text":"Welcome, .Steve_Phone! Players online: 1.","color":"yellow"}') }) 'welcome sent to the Bedrock player (name not quoted)'
Check (([regex]::Matches((Get-RecordText), [regex]::Escape('IN=tellraw .Steve_Phone {"text":"Welcome'))).Count -eq 1) 'the two join lines of Paper 26.3 (logged in + System chat joined) give one join: one welcome'
  Write-CommandFile 'test-chat .Steve_Phone .Mallory joined the game'
  Write-CommandFile '__POSITION__'
  Check (Wait-Until { $p = $null; try { $p = [IO.File]::ReadAllText($PositionsFile) | ConvertFrom-Json } catch { }; $p -and @($p.Players | Where-Object { $_.Name -ceq '.Steve_Phone' }).Count -eq 1 }) 'position of the Bedrock player read'
  Check (-not (@((Read-StatusNow).Players) -contains '.Mallory')) 'chat ".Mallory joined the game" did not add a player'
  $log = Get-HostLog
  Check ($log.Contains('Bedrock players (phones, tablets): Play > Servers > Add Server > address: ') -and $log.Contains(', port 19132')) 'ready log line tells Bedrock players the address and port 19132'
  Write-CommandFile 'test-leave .Steve_Phone'
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players).Count -eq 0 }) 'Floodgate leave line -> nobody online'
  Write-CommandFile '__STOP__'
  Check ($h.WaitForExit(60000)) 'host exits'
} finally {
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
}
$hist = [IO.File]::ReadAllText((Join-Path $JavaStateDir 'players.json')) | ConvertFrom-Json
Check (@($hist | Where-Object { $_.Name -ceq '.Steve_Phone' -and $_.Uuid -ceq '00000000-0000-0000-0009-01f64f65c7c3' }).Count -eq 1) 'Bedrock player in the Java player history'
# Geyser off: the same line is not a player (the prefix is accepted only while it is on)
[IO.File]::WriteAllText($ManagementSettingsFile, $settingsJson, $utf8n)
$h = Start-TestHost
try {
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) 'Geyser off: host reaches running'
  Write-CommandFile "test-join-floodgate .Eve`ntest-join Zed"
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players) -contains 'Zed' }) 'Geyser off: Java player joins'
  Check (-not (@((Read-StatusNow).Players) -contains '.Eve') -and -not (Get-HostLog).Contains('Bedrock players (phones')) 'Geyser off: a Floodgate name is not taken as a player; no Bedrock address line'
  Write-CommandFile '__STOP__'
  Check ($h.WaitForExit(60000)) 'host exits'
} finally {
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
}
# Geyser on but the jars are missing: warned in the log, the server still starts
Remove-Item -LiteralPath (Join-Path $JavaDir 'plugins\floodgate-spigot.jar') -Force
[IO.File]::WriteAllText($ManagementSettingsFile, $settingsJson.Replace('"Language":"en"', '"Language":"en","JavaGeyserEnabled":true'), $utf8n)
$h = Start-TestHost
try {
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) 'Geyser on without the jars: host still reaches running'
  Check ((Get-HostLog).Contains('WARNING: Bedrock players are on, but the Geyser/Floodgate plugins are not in java\plugins')) 'warning about the missing plugins in the log'
  Write-CommandFile '__STOP__'
  Check ($h.WaitForExit(60000)) 'host exits'
} finally {
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
}
[IO.File]::WriteAllText($ManagementSettingsFile, $settingsJson, $utf8n)

# ================= refusals =================
function Invoke-RefusedHost([string]$label) {
  [IO.File]::WriteAllText($record, '', $utf8n)
  $hp = Start-TestHost
  $ok = $hp.WaitForExit(60000)
  if (-not $ok) { try { $hp.Kill() } catch { } }
  Stop-FakeJava
  $ls = [IO.File]::ReadAllText($LastShutdownFile) | ConvertFrom-Json
  return [pscustomobject]@{ Exited = $ok; Started = (Get-RecordText).Contains('ARGS='); Errors = (@($ls.Errors) -join ' '); Backup = $ls.Backup; Log = (Get-HostLog) }
}
Remove-Item -LiteralPath (Join-Path $JavaDir 'eula.txt') -Force
$o = Invoke-RefusedHost 'eula'
Check ($o.Exited -and -not $o.Started -and $o.Errors.Contains('EULA') -and $null -eq $o.Backup) ('no eula.txt -> refused before java.exe starts: ' + $o.Errors)
Write-JavaEula (Join-Path $JavaDir 'eula.txt')
Move-Item -LiteralPath $PaperJar -Destination ($PaperJar + '.away')
$o = Invoke-RefusedHost 'jar'
Check ($o.Exited -and -not $o.Started -and $o.Errors.Contains('not installed')) ('no paper.jar -> not installed: ' + $o.Errors)
Move-Item -LiteralPath ($PaperJar + '.away') -Destination $PaperJar
$env:FAKE_JAVA_MODE = 'crash'
$backupsBefore = @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip').Count
$o = Invoke-RefusedHost 'crash'
Check ($o.Exited -and $o.Started -and $null -eq $o.Backup -and @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip').Count -eq $backupsBefore -and $o.Errors.Contains('before it was ready')) ('server exits before "Done" -> no backup: ' + $o.Errors)
$env:FAKE_JAVA_MODE = 'normal'
Check ((Get-Listing $BedrockDir) -ceq $bedrockBefore) 'Bedrock folder still untouched'
# The other edition's server (here bedrock_server.exe of this install) running without a host: the Java host refuses to start,
# as both can use port 19132 and only one may run.
$bedrockExe = Join-Path $BedrockDir 'bedrock_server.exe'
$bedrockSaved = [IO.File]::ReadAllBytes($bedrockExe)
$bedrockTime = [IO.File]::GetLastWriteTimeUtc($bedrockExe)
Copy-Item -LiteralPath $JavaExe -Destination $bedrockExe -Force
$psiB = New-Object System.Diagnostics.ProcessStartInfo($bedrockExe)
$psiB.UseShellExecute = $false; $psiB.CreateNoWindow = $true; $psiB.RedirectStandardInput = $true; $psiB.RedirectStandardOutput = $true
$env:FAKE_JAVA_LOG = $null
$bp = [System.Diagnostics.Process]::Start($psiB)
try {
  $env:FAKE_JAVA_LOG = $record
  $o = Invoke-RefusedHost 'other'
  Check ($o.Exited -and -not $o.Started -and $o.Errors.Contains('other edition')) ('Bedrock server running without a host -> the Java host refuses: ' + $o.Errors)
} finally {
  try { $bp.Kill() } catch { }
  $bp.WaitForExit(10000) | Out-Null
  $bp.Dispose()
  for ($i = 0; $i -lt 50; $i++) { try { [IO.File]::WriteAllBytes($bedrockExe, $bedrockSaved); [IO.File]::SetLastWriteTimeUtc($bedrockExe, $bedrockTime); break } catch { Start-Sleep -Milliseconds 100 } }
}
Check ((Get-Listing $BedrockDir) -ceq $bedrockBefore) 'Bedrock folder restored as before'

Remove-Item Env:\FAKE_JAVA_LOG, Env:\FAKE_JAVA_MODE -ErrorAction SilentlyContinue

# The console windows of the Start/Stop shortcuts name the edition in their title (the shortcut names are the same for both).
$titlePrefix = 'try { $Host.UI.RawUI.WindowTitle = '
foreach ($f in @('start.ps1', 'stop.ps1')) {
  $line = @([IO.File]::ReadAllLines((Join-Path $fakeApp $f), [Text.Encoding]::UTF8) | Where-Object { $_.StartsWith($titlePrefix) })
  $expr = $(if ($line.Count -eq 1) { $line[0].Substring($titlePrefix.Length, $line[0].LastIndexOf(' } catch { }') - $titlePrefix.Length) } else { "'?'" })
  $Edition = 'java'; $titleJava = [string](Invoke-Expression $expr)
  $Edition = 'bedrock'; $titleBedrock = [string](Invoke-Expression $expr)
  Check ($line.Count -eq 1 -and $titleJava -like 'Minecraft Se* (Java)*' -and $titleBedrock -like 'Minecraft Se*' -and $titleBedrock -notlike '*Java*') ($f + ': console title names the Java server, unchanged for Bedrock (' + $titleJava + ' / ' + $titleBedrock + ')')
}
Use-Edition 'java'
Write-Outcome
