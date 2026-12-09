# Backups while the server runs, the worker (app\live-backup.ps1, scratch copy), run for real as a child process on test worlds
# built here (no Mojang data): the listed files cut to their listed length, unlisted db files skipped, other world files copied,
# Java's session.lock skipped, the 'running' zip with backup-info.json, the newest-3 rule inside the cap of 10, the errors (file
# shorter than listed, sharing violation -> Locked, not enough free space, invalid paths, a manifest outside the staging folder)
# and the staging copy removed every time. Also: New-Backup without -Kind is unchanged.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'live-backup-worker'
. (Join-Path $fakeApp 'common.ps1')
if (-not $BackupStagingDir.StartsWith($fakeRoot)) { throw 'scratch install not in use' }
$utf8 = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"en"}', $utf8)
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$PsExe = Join-Path $PSHOME 'powershell.exe'

function New-Bytes([int]$n, [int]$seed) { $b = New-Object byte[] $n; for ($i = 0; $i -lt $n; $i++) { $b[$i] = [byte](($i * 7 + $seed) % 251) }; return , $b }
function Invoke-Worker($manifest, [string]$id, [scriptblock]$during) {
  $dir = Join-Path $BackupStagingDir $id
  [void][IO.Directory]::CreateDirectory($dir)
  $path = Join-Path $dir 'manifest.json'
  if ($manifest -is [string]) { $path = $manifest } else { [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $manifest -Depth 4), $utf8) }
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PsExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $fakeApp 'live-backup.ps1') + '" -ManifestPath "' + $path + '"'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $w = [System.Diagnostics.Process]::Start($psi)
  if (-not $w.WaitForExit(120000)) { $w.Kill(); throw 'worker did not end' }
  $read = { param($n) $f = Join-Path $dir $n; if ([IO.File]::Exists($f)) { [IO.File]::ReadAllText($f, $utf8) | ConvertFrom-Json } else { $null } }
  return [pscustomobject]@{ Code = $w.ExitCode; Copied = (& $read 'copied.json'); Result = (& $read 'result.json'); Dir = $dir; WorldsLeft = [IO.Directory]::Exists((Join-Path $dir 'worlds')) }
}
function Get-ZipNames([string]$zip) { $z = [IO.Compression.ZipFile]::OpenRead($zip); try { return @($z.Entries | ForEach-Object { $_.FullName }) } finally { $z.Dispose() } }
function Get-ZipEntryBytes([string]$zip, [string]$name) {
  $z = [IO.Compression.ZipFile]::OpenRead($zip)
  try { $e = $z.GetEntry($name); $m = New-Object IO.MemoryStream; $s = $e.Open(); try { $s.CopyTo($m) } finally { $s.Dispose() }; return , $m.ToArray() } finally { $z.Dispose() }
}
function Get-Backups { @(Get-ChildItem -LiteralPath $BackupsDir -File -Filter 'backup_*.zip' | Sort-Object Name) }
# A fake older backup: a stop backup (no backup-info.json) or a running/crash one.
function New-OldBackup([string]$stamp, [string]$kind) {
  $p = Join-Path $BackupsDir ('backup_' + $stamp + '.zip')
  $z = [IO.Compression.ZipFile]::Open($p, [IO.Compression.ZipArchiveMode]::Create)
  try {
    $w = New-Object IO.StreamWriter(($z.CreateEntry('worlds/Old/level.dat')).Open()); try { $w.Write('x') } finally { $w.Dispose() }
    if ($kind -cne 'stop') { $w = New-Object IO.StreamWriter(($z.CreateEntry('backup-info.json')).Open()); try { $w.Write('{"Kind":"' + $kind + '"}') } finally { $w.Dispose() } }
  } finally { $z.Dispose() }
}

# ---- test Bedrock world (made up here) ----
$world = 'Dünya [1] test'
$wdir = Join-Path $WorldsDir $world
$db = Join-Path $wdir 'db'
[void][IO.Directory]::CreateDirectory($db)
[void][IO.Directory]::CreateDirectory((Join-Path $wdir 'behavior_packs\pack1'))
$logBytes = New-Bytes 200 2
[IO.File]::WriteAllBytes((Join-Path $db '000007.log'), $logBytes)
[IO.File]::WriteAllBytes((Join-Path $db '000005.ldb'), (New-Bytes 64 3))
[IO.File]::WriteAllBytes((Join-Path $db '000003.ldb'), (New-Bytes 40 4))    # not listed (already compacted away): skipped
[IO.File]::WriteAllText((Join-Path $db 'CURRENT'), "MANIFEST-000004`n", $utf8)
[IO.File]::WriteAllBytes((Join-Path $db 'MANIFEST-000004'), (New-Bytes 80 5))
[IO.File]::WriteAllBytes((Join-Path $db 'LOCK'), (New-Object byte[] 0))
[IO.File]::WriteAllText((Join-Path $wdir 'level.dat'), 'level-data', $utf8)
[IO.File]::WriteAllText((Join-Path $wdir 'levelname.txt'), $world, $utf8)
[IO.File]::WriteAllText((Join-Path $wdir 'world_behavior_packs.json'), '[]', $utf8)
[IO.File]::WriteAllText((Join-Path $wdir 'behavior_packs\pack1\manifest.json'), '{}', $utf8)
[void][IO.Directory]::CreateDirectory((Join-Path $WorldsDir 'Other'))
[IO.File]::WriteAllText((Join-Path $WorldsDir 'Other\level.dat'), 'other', $utf8)
$files = @(
  [ordered]@{ Name = 'db/000005.ldb'; Length = 64 }, [ordered]@{ Name = 'db/000007.log'; Length = 150 }, [ordered]@{ Name = 'db/CURRENT'; Length = 16 },
  [ordered]@{ Name = 'db/MANIFEST-000004'; Length = 80 }, [ordered]@{ Name = 'level.dat'; Length = 10 }, [ordered]@{ Name = 'levelname.txt'; Length = 15 })
function New-Manifest([object[]]$list, [long]$spare = 512MB) { [ordered]@{ Id = 'x'; Edition = 'bedrock'; Mode = 'bedrock'; World = $world; SpareBytes = $spare; Files = $list } }

# ================= Bedrock: a good run, retention =================
[void][IO.Directory]::CreateDirectory($BackupsDir)
foreach ($i in 1..8) { New-OldBackup ('2026-01-0' + $i + '_00-00-00') 'stop' }
New-OldBackup '2026-02-01_00-00-00' 'running'
New-OldBackup '2026-02-02_00-00-00' 'crash'
New-OldBackup '2026-02-03_00-00-00' 'running'
$r = Invoke-Worker (New-Manifest $files) 'ok1'
Check ($r.Code -eq 0 -and $r.Copied.Ok -eq $true -and $r.Result.Ok -eq $true -and $r.Result.Path -like ($BackupsDir + '\backup_*.zip')) ('worker ok: exit 0, copied.json and result.json Ok: ' + ($r.Result | ConvertTo-Json -Compress))
Check (-not $r.WorldsLeft -and [IO.File]::Exists((Join-Path $r.Dir 'result.json'))) 'the staging copy is removed (the result files stay for the host)'
$zip = [string]$r.Result.Path
$names = Get-ZipNames $zip
$p = 'worlds/' + $world + '/'
Check ($names -ccontains ($p + 'db/000005.ldb') -and $names -ccontains ($p + 'db/CURRENT') -and $names -ccontains ($p + 'db/MANIFEST-000004') -and $names -ccontains ($p + 'level.dat') -and $names -ccontains ($p + 'levelname.txt')) ('listed files in the zip: ' + ($names -join ', '))
$log = Get-ZipEntryBytes $zip ($p + 'db/000007.log')
Check ($log.Length -eq 150 -and [BitConverter]::ToString($log) -ceq [BitConverter]::ToString($logBytes, 0, 150)) 'the log file cut to its listed length (150 of 200 bytes)'
Check (-not ($names -ccontains ($p + 'db/000003.ldb')) -and -not ($names -ccontains ($p + 'db/LOCK'))) 'unlisted db files skipped'
Check ($names -ccontains ($p + 'world_behavior_packs.json') -and $names -ccontains ($p + 'behavior_packs/pack1/manifest.json') -and -not (@($names | Where-Object { $_ -like 'worlds/Other/*' }).Count)) 'other files of this world copied as they are; other worlds not in the zip'
Check ($names -ccontains 'server.properties' -and $names -ccontains 'backup-info.json' -and (Get-BackupKind $zip) -ceq 'running') 'settings files and backup-info.json (Kind running)'
$info = [Text.Encoding]::UTF8.GetString((Get-ZipEntryBytes $zip 'backup-info.json')) | ConvertFrom-Json
Check ($info.Kind -ceq 'running' -and $info.Edition -ceq 'bedrock' -and $info.Time) ('backup-info.json: ' + ($info | ConvertTo-Json -Compress))
$all = Get-Backups
$kinds = @($all | ForEach-Object { Get-BackupKind $_.FullName })
Check ($all.Count -eq 10 -and @($kinds | Where-Object { $_ -cne 'stop' }).Count -eq 3 -and @($kinds | Where-Object { $_ -ceq 'stop' }).Count -eq 7) ('retention: newest 3 running/crash, 10 in all: ' + (($all | ForEach-Object { $_.Name }) -join ', '))
Check (-not [IO.File]::Exists((Join-Path $BackupsDir 'backup_2026-02-01_00-00-00.zip')) -and [IO.File]::Exists((Join-Path $BackupsDir 'backup_2026-02-02_00-00-00.zip')) -and -not [IO.File]::Exists((Join-Path $BackupsDir 'backup_2026-01-01_00-00-00.zip')) -and [IO.File]::Exists((Join-Path $BackupsDir 'backup_2026-01-02_00-00-00.zip'))) 'the oldest running backup and then the oldest stop backup were deleted'
Check (@($r.Result.Deleted) -contains 'backup_2026-02-01_00-00-00.zip' -and @($r.Result.Deleted) -contains 'backup_2026-01-01_00-00-00.zip' -and $null -ne $r.Result.CopyMs) 'result.json lists the deleted backups'

# ================= errors =================
$before = (Get-Backups).Count
$short = @([ordered]@{ Name = 'db/000007.log'; Length = 999 }, [ordered]@{ Name = 'db/CURRENT'; Length = 16 })
$r = Invoke-Worker (New-Manifest $short) 'short1'
Check ($r.Code -eq 1 -and $r.Copied.Ok -eq $false -and $r.Copied.Locked -eq $false -and $r.Copied.Message -like '*000007.log is shorter than listed*' -and $r.Result.Ok -eq $false -and -not $r.WorldsLeft -and (Get-Backups).Count -eq $before) ('file shorter than listed: exit 1, error, no zip, copy removed: ' + $r.Copied.Message)
$held = New-Object IO.FileStream((Join-Path $db '000005.ldb'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try { $r = Invoke-Worker (New-Manifest $files) 'lock1' } finally { $held.Dispose() }
Check ($r.Code -eq 2 -and $r.Copied.Ok -eq $false -and $r.Copied.Locked -eq $true -and $r.Result.Locked -eq $true -and -not $r.WorldsLeft -and (Get-Backups).Count -eq $before) ('file held open without sharing (3 retries): exit 2, Locked: ' + $r.Copied.Message)
$r = Invoke-Worker (New-Manifest $files ([long]::MaxValue / 4)) 'space1'
Check ($r.Code -eq 1 -and $r.Copied.Ok -eq $false -and $r.Copied.Message -like '*Not enough free disk space*' -and -not $r.WorldsLeft -and (Get-Backups).Count -eq $before) ('not enough free space: refused before copying: ' + $r.Copied.Message)
foreach ($bad in '../x.ldb', 'db/../../x', 'C:/x', '/abs', 'db\CURRENT', 'db//CURRENT') {
  $r = Invoke-Worker (New-Manifest @([ordered]@{ Name = $bad; Length = 1 })) 'bad1'
  Check ($r.Code -eq 1 -and $r.Copied.Ok -eq $false -and $r.Copied.Message -like '*invalid file path*' -and -not [IO.File]::Exists((Join-Path $r.Dir 'worlds\x.ldb'))) ('invalid listed path refused: ' + $bad)
}
$m = New-Manifest $files; $m.World = '..'
$r = Invoke-Worker $m 'bad2'
Check ($r.Code -eq 1 -and $r.Copied.Message -like '*Invalid world name*') 'invalid world name refused'
$r = Invoke-Worker (New-Manifest @()) 'empty1'
Check ($r.Code -eq 1 -and $r.Copied.Ok -eq $false) 'empty list refused'
$outside = Join-Path $work 'outside'
[void][IO.Directory]::CreateDirectory($outside)
[IO.File]::WriteAllText((Join-Path $outside 'manifest.json'), (ConvertTo-Json -InputObject (New-Manifest $files) -Depth 4), $utf8)
$r = Invoke-Worker (Join-Path $outside 'manifest.json') 'unused'
Check ($r.Code -eq 1 -and @(Get-ChildItem -LiteralPath $outside).Count -eq 1 -and (Get-Backups).Count -eq $before) 'a manifest outside app\backup-staging: nothing written or deleted there'

# ================= Java: the whole worlds folder except session.lock =================
Use-Edition 'java'
[void][IO.Directory]::CreateDirectory((Join-Path $JavaWorldsDir 'world\region'))
[void][IO.Directory]::CreateDirectory((Join-Path $JavaWorldsDir 'world_nether\DIM-1'))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\level.dat'), [byte[]](0x1F, 0x8B, 1, 2))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\region\r.0.0.mca'), (New-Bytes 300 7))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\session.lock'), [byte[]](0xE2, 0x98, 0x83))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world_nether\DIM-1\r.0.0.mca'), (New-Bytes 20 8))
[IO.File]::WriteAllText((Join-Path $JavaWorldsDir 'usercache.json'), '[]', $utf8)
[void][IO.Directory]::CreateDirectory($JavaDir)
[IO.File]::WriteAllText((Join-Path $JavaDir 'server.properties'), 'level-name=world', $utf8)
$lock = New-Object IO.FileStream((Join-Path $JavaWorldsDir 'world\session.lock'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)   # Paper keeps it locked
try { $r = Invoke-Worker ([ordered]@{ Id = 'j'; Edition = 'java'; Mode = 'java'; World = 'world'; SpareBytes = 512MB; Files = @() }) 'java1' } finally { $lock.Dispose() }
Check ($r.Code -eq 0 -and $r.Result.Ok -eq $true -and $r.Result.Path -like ($JavaBackupsDir + '\backup_*.zip') -and -not $r.WorldsLeft) ('Java: exit 0, backup in the Java backups folder: ' + $r.Result.Path)
$names = Get-ZipNames ([string]$r.Result.Path)
Check ($names -ccontains 'worlds/world/level.dat' -and $names -ccontains 'worlds/world/region/r.0.0.mca' -and $names -ccontains 'worlds/world_nether/DIM-1/r.0.0.mca' -and $names -ccontains 'worlds/usercache.json' -and $names -ccontains 'server.properties' -and -not ($names -ccontains 'worlds/world/session.lock')) ('Java zip: all world folders, no session.lock: ' + ($names -join ', '))
Check ((Get-BackupKind ([string]$r.Result.Path)) -ceq 'running' -and (Get-ZipEntryBytes ([string]$r.Result.Path) 'worlds/world/region/r.0.0.mca').Length -eq 300) 'Java: Kind running, region file complete'
Use-Edition 'bedrock'

# ================= New-Backup without -Kind is unchanged =================
$y = New-Backup
$names = Get-ZipNames $y.Path
Check ($y.Kind -ceq 'stop' -and -not ($names -ccontains 'backup-info.json') -and (Get-BackupKind $y.Path) -ceq 'stop' -and $names -ccontains ('worlds/' + $world + '/db/000003.ldb') -and $names -ccontains ('worlds/' + $world + '/db/LOCK')) 'New-Backup (stop): no backup-info.json, the whole worlds folder as before'
$threw = $false
try { [void](New-Backup -Kind 'other') } catch { $threw = $true }
Check $threw 'New-Backup: unknown kind refused'
Remove-Item -LiteralPath $BackupStagingDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Outcome
