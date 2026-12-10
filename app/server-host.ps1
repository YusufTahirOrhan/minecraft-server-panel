# Management process that runs the Minecraft server in the background (without a window): the Bedrock Dedicated Server, or the
# Java Edition server (Paper) when the ServerEdition setting is 'java' (read once at start; see java.ps1 for the Java specifics).
# Started by the "Start Server" shortcut; you do not need to run it by hand.
#  - Keeps the computer from going to sleep while the server is running (always).
#  - If ChangePowerPlan is on in the management settings, switches the power plan to High performance and keeps the
#    computer awake when the lid is closed while plugged in; if it is off (default) the power plan and lid setting are not touched. A half-
#    finished change from an earlier session (status.json PreviousPlan / PreviousLidAc) is undone even if the setting is off.
#  - Texts shown to the user / written to the log follow the language in the management settings (Language: tr / en).
#  - Writes the server output to the logs\ folder; forwards commands dropped in the commands\ folder to the server.
#  - Following the management settings (management-settings.json): stops the server itself when nobody has been online for the
#    set time, and sends a welcome message to players who join.
#  - If the scheduled nightly stop is on (ScheduledStopEnabled / ScheduledStopTime), stops a running server at that time with
#    the same graceful shutdown (countdown for players online, world saved, backup, power settings restored). It never
#    starts anything; a server started after the time is only stopped at the next day's time.
#  - If online play is on (InternetEnabled), starts and watches the playit agent (playitd) when the server is ready;
#    stops it before the server stops.
#  - If the world map is on (MinimapEnabled), copies the world database (Java: the overworld's region files) for the panel's map
#    worker when it asks (__MINIMAP_SNAPSHOT__: save hold / save query / save resume; Java: save-off / save-all flush / save-on;
#    see "Map snapshot" below).
#  - On shutdown, backs up the world (last 10 backups) and restores the power (if changed) and sleep settings.
#  - When Windows shuts down or the user signs out (notified through a hidden window), restores the changed power settings at once and
#    sends 'stop' to the server (the world is saved).
#  - If the idle restart to update is on (AutoUpdateEnabled + AutoUpdateRestartEnabled), checks for a newer stable version now and
#    then (auto-update.ps1 -CheckOnly); when there is one and nobody has been online for AutoUpdateRestartMinutes, stops the server
#    (cancelled if someone joins), and after the backup hands over to auto-update.ps1, which updates and starts it again.
param(
  [string]$IdleFrom = ''   # set by auto-update.ps1 after an idle restart: nobody has been online since then (automatic shutdown keeps its time)
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# The edition (ServerEdition setting: Bedrock or Java/Paper) is read once at start; every server path points at its files.
Use-Edition (Get-ServerEdition)

$created = $false
$mutex = New-Object System.Threading.Mutex($true, $HostMutexName, [ref]$created)
if (-not $created) { $mutex.Dispose(); exit 3 }

# Online play (playit) helpers. If they cannot be loaded the server still runs; only online play does not work.
$script:internetLoaded = $false
$script:internetLoadError = $null
try { . (Join-Path $PSScriptRoot 'internet.ps1'); $script:internetLoaded = $true } catch { $script:internetLoadError = $_.Exception.Message }
# Java Edition helpers (log parsers, command builders, JVM arguments). In Java mode online play (playit) and the world map are off.
$script:javaMode = $false
$script:javaLoadError = $null
$script:playerIdKey = 'Xuid'           # key of a player record: Bedrock xuid, Java UUID ('Uuid')
$script:javaUuids = @{}                # Java: name -> UUID from the server's "UUID of player" line, until the player joins
$script:javaPositionData = @{}         # Java: name -> @{ Pos; Dim; Rot } while a position request is answered
$script:paperInfo = $null              # Java: paper.json (installed Paper version, recommended flags)
$script:serverVersion = $null          # version shown in status.json
if ($Edition -ceq 'java') {
  $script:javaMode = $true
  $script:playerIdKey = 'Uuid'
  try { . (Join-Path $PSScriptRoot 'java.ps1') } catch { $script:javaLoadError = $_.Exception.Message }
}

$script:writer = $null
function Write-Log([string]$m) {
  # Prefix: "[Manager <time>]" (the panel and Write-ColoredLine also recognize the old Turkish "[Yönetim <time>]").
  if ($script:writer) { try { $script:writer.WriteLine('[Manager ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m) } catch { } }
}

$p = $null
$status = $null
$shutdown = $null
$serverStarted = $false
$errors = New-Object System.Collections.Generic.List[string]
$playerDetails = [ordered]@{}          # connected players: name -> { Name, Xuid, Joined }
$script:history = [ordered]@{}         # players who connected before: xuid -> record (players.json)
$script:listResult = $null
$script:positionQueue = New-Object 'System.Collections.Generic.Queue[object]'
$script:positionResults = New-Object 'System.Collections.Generic.List[object]'
$script:positionBuffer = $null
$script:positionDepth = 0
$script:settings = Get-ManagementSettings     # management settings; re-read at most every 5 seconds in the loop
$script:settingTime = Get-Date
$script:idleSince = $null           # since nobody has been online (for automatic shutdown); $null while someone is connected
$script:scheduledStopAt = $null     # next scheduled nightly stop (local time); $null while that setting is off
$ScheduledStopGraceMinutes = 15     # a scheduled stop missed by more than this (e.g. the computer was asleep) waits for the next day
# Idle restart to update (see auto-update.ps1)
$UpdateCheckFirstMinutes = 10        # first check this long after the server is ready
$UpdateCheckEveryMinutes = 120       # then every 2 hours (30 minutes after a failed check)
$UpdateCheckRetryMinutes = 30
$UpdateCheckMaxAgeHours = 6          # an older check result is not acted on
$UpdateRestartGapHours = 6           # at most one idle restart in 6 hours
$UpdateRestartQuietMinutes = 30      # no idle restart when a scheduled or automatic stop comes within this time anyway
$script:updateCheckAt = $null        # time of the next check ($null until the server is ready)
$script:updateCheckProcess = $null   # the running auto-update.ps1 -CheckOnly
$script:updateCheckStart = $null
$script:updateCheck = $null          # auto-update-check.json of the last finished check
$script:updateRestartTime = [datetime]::MinValue   # last evaluation (at most every 5 seconds)
$script:carryIdleSince = $null       # -IdleFrom, used once when the server is ready
if ($IdleFrom) {
  $t = [datetime]::MinValue
  if ([datetime]::TryParse($IdleFrom, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$t) -and $t -le (Get-Date) -and $t -gt (Get-Date).AddDays(-1)) { $script:carryIdleSince = $t }
}
$script:matched = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$utf8 = New-Object System.Text.UTF8Encoding($false)
# Online play (playit) state
$script:playit = $null                  # playitd process (only while the server is ready and InternetEnabled is on)
$script:playitStderr = $null            # playitd's error output (StreamReader)
$script:playitError = $null              # pending line-read task on the error output
$script:playitStart = $null
$script:playitLastIpc = $null            # time of the last successful IPC response
$script:playitAgainCount = 0         # restarts after an unexpected exit in this session (at most 3)
$script:playitAgainTime = $null     # 30 s after an unexpected exit
$script:internetLastPoll = [datetime]::MinValue
$script:internetAgentId = $null         # from get_state
$script:lastAddress = $null                # last address written to the log (each address is logged once)
$script:tunnelProcess = $null              # internet.ps1 -Operation Tunnel subprocess (at most one at a time)
$script:tunnelStart = $null
$script:tunnelLastAttempt = $null          # at most one attempt per minute
$script:tunnelForce = $false             # __INTERNET_RETRY__: the 30-minute rejection wait is skipped once
$script:toVerifyTunnel = $null       # id of a tunnel found only by its target, whose type is verified by the tunnel subprocess
$script:rejectedTunnels = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)   # ones that could not be verified
$script:jobObject = $null               # Job Object playitd is tied to (Windows stops playitd when this process dies)
$script:sessionEnd = $false             # is the Windows shutdown notification (MinecraftServerPanel.SessionEnd) set up

function Send-ServerInputRaw([string]$command) {
  $b = $utf8.GetBytes($command + "`n")
  $p.StandardInput.BaseStream.Write($b, 0, $b.Length)
  $p.StandardInput.BaseStream.Flush()
}

function Send-ServerInput([string]$command) {
  Send-ServerInputRaw $command
  Write-Log ('> ' + $command)
}

# Writes to a temp file (flushed to disk) and puts it in place of the target; the target is never missing (common.ps1).
function Write-FileAtomic([string]$path, [string]$text) {
  $temp = $path + '.tmp'
  Write-FileDurable $temp $text
  try { Move-FileReplace $temp $path } catch { }
}

# --- Player history (players.json) ---
function Read-PlayerHistory {
  if (-not (Test-Path -LiteralPath $PlayersFile)) { return }
  try {
    $data = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($PlayersFile, [Text.Encoding]::UTF8))
    foreach ($o in $data) {
      $id = $null
      if ($o) { $id = [string]$o.($script:playerIdKey) }
      if ($id) {
        $k = [ordered]@{ Name = [string]$o.Name }
        $k[$script:playerIdKey] = $id
        $k.FirstJoin = $o.FirstJoin; $k.LastJoin = $o.LastJoin
        $k.LastLeave = $o.LastLeave; $k.TotalMinutes = [double]$o.TotalMinutes; $k.SessionCount = [int]$o.SessionCount
        $script:history[$id] = $k
      }
    }
  } catch { Write-Log ((Get-LocalizedText 'WARNING: oyuncu geçmişi okunamadı: ' 'WARNING: could not read the player history: ') + $_.Exception.Message) }
}

# Note: in PowerShell 5.1, ConvertTo-Json can fail with "Argument types do not match" on lists wrapped
# in @(...); so lists are turned into arrays with List[object].ToArray().
function ConvertTo-ObjectList($items) {
  $l = New-Object 'System.Collections.Generic.List[object]'
  foreach ($o in $items) { $l.Add($o) }
  , $l
}

function Write-PlayerHistory {
  try { Write-FileAtomic $PlayersFile (ConvertTo-Json -InputObject (ConvertTo-ObjectList $script:history.Values).ToArray() -Depth 3) } catch { }
}

# --- Player statistics ($StatsDir: sessions.jsonl, open-sessions.json; the panel's statistics card reads them) ---
# Each finished session is one line of sessions.jsonl (UTF-8, append only, kept forever):
#   {"W":"<world>","Id":"<xuid|uuid|''>","N":"<name>","S":"<start>","E":"<end>","How":"leave|stop|recovered"}
# Sessions in progress are in open-sessions.json, whose LastSeen is refreshed every minute: after a power cut or a crash the
# next start closes them at LastSeen ('recovered'). Statistics never affect the server: a failed write is only logged, once.
$script:statsOpen = [ordered]@{}             # player name -> @{ W; Id; N; S; LastSeen }
$script:statsHeartbeat = [datetime]::MinValue
$script:statsWarned = $false

function Write-StatsWarning([string]$message) {
  if ($script:statsWarned) { return }
  $script:statsWarned = $true
  Write-Log ((Get-LocalizedText 'WARNING: oyuncu istatistikleri yazılamadı: ' 'WARNING: could not write the player statistics: ') + $message)
}

function ConvertTo-StatsLine([string]$world, [string]$id, [string]$name, [string]$start, [string]$end, [string]$how) {
  ConvertTo-Json -Compress -InputObject ([ordered]@{ W = $world; Id = $id; N = $name; S = $start; E = $end; How = $how })
}

function Add-StatsSessionLine([string]$line) {
  if (-not (Test-Path -LiteralPath $StatsDir)) { [void](New-Item -ItemType Directory -Path $StatsDir -Force) }
  [IO.File]::AppendAllText((Join-Path $StatsDir 'sessions.jsonl'), $line + "`n", (New-Object Text.UTF8Encoding($false)))
}

function Write-OpenStatsSessions {
  $path = Join-Path $StatsDir 'open-sessions.json'
  if ($script:statsOpen.Count -eq 0) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue; return }
  if (-not (Test-Path -LiteralPath $StatsDir)) { [void](New-Item -ItemType Directory -Path $StatsDir -Force) }
  Write-FileAtomic $path (ConvertTo-Json -InputObject (ConvertTo-ObjectList $script:statsOpen.Values).ToArray() -Depth 3)
}

# Parses a time written by this script ('s' format, local time); $null if it is not one.
function ConvertFrom-StatsTime($text) {
  $t = [datetime]::MinValue
  if ($text -and [datetime]::TryParseExact([string]$text, 's', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$t)) { return $t }
  return $null
}

function Open-StatsSession([string]$name, [string]$id, [datetime]$now) {
  if (-not $script:settings.PlayerStatsEnabled -or $script:statsOpen.Contains($name)) { return }
  try {
    $t = $now.ToString('s')
    $script:statsOpen[$name] = [ordered]@{ W = [string]$status.World; Id = $id; N = $name; S = $t; LastSeen = $t }
    Write-OpenStatsSessions
  } catch { Write-StatsWarning $_.Exception.Message }
}

function Close-StatsSession([string]$name, [string]$how, [datetime]$now) {
  if (-not $script:statsOpen.Contains($name)) { return }
  $o = $script:statsOpen[$name]
  $script:statsOpen.Remove($name)
  $script:statsSampleAt.Remove($name)
  Save-StatsProgress $now $true   # what was sampled of this session
  try {
    $start = ConvertFrom-StatsTime $o.S
    $end = $now
    if ($start -and $end -lt $start) { $end = $start }   # the clock moved backwards
    Add-StatsSessionLine (ConvertTo-StatsLine $o.W $o.Id $o.N $o.S $end.ToString('s') $how)
    Write-OpenStatsSessions
  } catch { Write-StatsWarning $_.Exception.Message }
}

# Called from the main loop: while someone is online, LastSeen of the open sessions is written once a minute.
function Update-StatsHeartbeat([datetime]$now) {
  if ($script:statsOpen.Count -eq 0 -or [math]::Abs(($now - $script:statsHeartbeat).TotalSeconds) -lt 60) { return }
  $script:statsHeartbeat = $now
  $t = $now.ToString('s')
  foreach ($o in $script:statsOpen.Values) { $o.LastSeen = $t }
  try { Write-OpenStatsSessions } catch { Write-StatsWarning $_.Exception.Message }
  Save-StatsProgress $now
}

# At start (after Read-PlayerHistory): sessions left open by a host that did not finish are closed at their LastSeen, and
# their minutes are added to players.json too (Set-PlayerLeft could not do that then).
function Restore-OpenStatsSessions([datetime]$now) {
  $path = Join-Path $StatsDir 'open-sessions.json'
  if (-not (Test-Path -LiteralPath $path)) { return }
  try {
    $data = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
    $changed = $false
    foreach ($o in @($data)) {
      if (-not $o -or -not $o.N) { continue }
      $start = ConvertFrom-StatsTime $o.S
      if (-not $start -or $start -gt $now) { continue }
      $end = ConvertFrom-StatsTime $o.LastSeen
      if (-not $end -or $end -lt $start) { $end = $start }
      if ($end -gt $now) { $end = $now }
      Add-StatsSessionLine (ConvertTo-StatsLine ([string]$o.W) ([string]$o.Id) ([string]$o.N) $start.ToString('s') $end.ToString('s') 'recovered')
      $id = [string]$o.Id
      if ($id -and $script:history[$id]) {
        $k = $script:history[$id]
        $k.TotalMinutes = [math]::Round([double]$k.TotalMinutes + ($end - $start).TotalMinutes, 1)
        $last = ConvertFrom-StatsTime $k.LastLeave
        if (-not $last -or $last -lt $end) { $k.LastLeave = $end.ToString('s') }
        $changed = $true
      }
    }
    if ($changed) { Write-PlayerHistory }
    Remove-Item -LiteralPath $path -Force -ErrorAction Stop
  } catch { Write-StatsWarning $_.Exception.Message }
}

# --- How far they got (stats\progress-<world key>.json; read by the panel's Stats.cs) ---
# While players are online and the statistics are on, their positions are sampled every PositionSampleMs (see "Position
# sampling" below). Each sample only updates aggregates per world and player: per dimension the first visit, the farthest
# horizontal distance from 0,0, the lowest and highest Y and the sampled seconds; the Java XP level; and the seconds per
# 16 x 16 block cell (the heatmap). No position trail is kept. Written at most once a minute, and when a player leaves.
#   { "W": "<world>", "Players": { "<xuid|uuid|name:Name>": { "N"; "At"; "Xp"; "XpAt"; "Dim": { "0": { "First"; "Far"; "MinY";
#     "MaxY"; "Sec" } }; "Heat": { "0": { "<cx>,<cz>": seconds } } } } }
$StatsHeatCell = 16                       # blocks per heatmap cell side (the same as Stats.cs HeatCell)
$StatsProgressSaveSeconds = 60
$script:statsProgress = @{}               # world -> @{ Root = Dictionary (the file); Path; Dirty; Written }
$script:statsProgressSaved = [datetime]::MinValue
$script:statsSampleAt = @{}               # player name -> time of the player's previous sample (the weight of the next one)
$script:statsJson = $null

function Get-StatsJson {
  if (-not $script:statsJson) {
    Add-Type -AssemblyName System.Web.Extensions
    $script:statsJson = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $script:statsJson.MaxJsonLength = [int]::MaxValue
  }
  return $script:statsJson
}

# ::new(), not New-Object: a map from New-Object is wrapped in a PSObject, which the serializer cannot write once stored in a map.
function New-StatsMap { return [System.Collections.Generic.Dictionary[string,object]]::new() }

# The map stored under $key in $map (created if missing or not a map).
function Get-StatsChild($map, [string]$key) {
  $v = $null
  if ($map.TryGetValue($key, [ref]$v) -and $v -is [System.Collections.Generic.Dictionary[string,object]]) { return $v }
  $v = New-StatsMap
  $map[$key] = $v
  return $v
}

$StatsMapType = [System.Collections.Generic.Dictionary[string,object]]

# The progress of a world, read from its file the first time (a corrupt file starts over).
function Get-StatsProgress([string]$world) {
  $e = $script:statsProgress[$world]
  if ($e) { return $e }
  $path = Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey $world) + '.json')
  $root = $null
  $written = $false
  if (Test-Path -LiteralPath $path) {
    $written = $true
    try { $root = (Get-StatsJson).DeserializeObject([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)) } catch { $root = $null }
  }
  if ($root -isnot [System.Collections.Generic.Dictionary[string,object]]) { $root = New-StatsMap }
  $root['W'] = $world
  [void](Get-StatsChild $root 'Players')
  $e = @{ Root = $root; Path = $path; Dirty = $false; Written = $written }
  $script:statsProgress[$world] = $e
  return $e
}

# One sample of the players online: $records like positions.json (Name, Dimension, X, Y, Z; XpLevel on Java). Only players
# with an open statistics session count; the sample's weight is the time since that player's previous sample (at most two
# intervals, so a stalled answer does not count as time spent there).
function Update-StatsProgress($records, [datetime]$now) {
  if (-not $script:settings.PlayerStatsEnabled -or $script:statsOpen.Count -eq 0) { return }
  # Written out without helper calls: this runs for every sample (up to ten a second), and calls cost the most here.
  try {
    $interval = (Get-PositionSampleMs) / 1000.0
    $t = $now.ToString('s')
    $v = $null
    foreach ($r in $records) {   # not @($records): @() of a List of [ordered] maps fails in PowerShell 5.1
      if (-not $r) { continue }
      $name = [string]$r.Name
      $o = $script:statsOpen[$name]
      if (-not $o) { continue }
      $e = $script:statsProgress[[string]$o.W]
      if (-not $e) { $e = Get-StatsProgress ([string]$o.W) }
      $key = $(if ($o.Id) { [string]$o.Id } else { 'name:' + $name })
      $players = $e.Root['Players']
      if (-not ($players.TryGetValue($key, [ref]$v) -and $v -is $StatsMapType)) { $v = $StatsMapType::new(); $players[$key] = $v }
      $rec = $v
      $rec['N'] = $name
      $rec['At'] = $t
      $weight = $interval
      $previous = $script:statsSampleAt[$name]
      if ($previous) { $weight = [math]::Min([math]::Max(0.0, ($now - $previous).TotalSeconds), 2 * $interval) }
      $script:statsSampleAt[$name] = $now
      $dim = [int]$r.Dimension
      if ($dim -lt 0 -or $dim -gt 2) { $dim = 0 }
      $ds = [string]$dim
      $x = [double]$r.X; $y = [double]$r.Y; $z = [double]$r.Z
      if (-not ($rec.TryGetValue('Dim', [ref]$v) -and $v -is $StatsMapType)) { $v = $StatsMapType::new(); $rec['Dim'] = $v }
      $m = $v
      if (-not ($m.TryGetValue($ds, [ref]$v) -and $v -is $StatsMapType)) { $v = $StatsMapType::new(); $m[$ds] = $v }
      $d = $v
      if (-not $d.ContainsKey('First')) { $d['First'] = $t }
      $far = [math]::Round([math]::Sqrt($x * $x + $z * $z), 1)
      if (-not ($d.TryGetValue('Far', [ref]$v) -and ($v -is [ValueType] -and $v -isnot [bool]) -and [double]$v -ge $far)) { $d['Far'] = $far }
      if (-not ($d.TryGetValue('MinY', [ref]$v) -and ($v -is [ValueType] -and $v -isnot [bool]) -and [double]$v -le $y)) { $d['MinY'] = $y }
      if (-not ($d.TryGetValue('MaxY', [ref]$v) -and ($v -is [ValueType] -and $v -isnot [bool]) -and [double]$v -ge $y)) { $d['MaxY'] = $y }
      $sum = 0.0
      if ($d.TryGetValue('Sec', [ref]$v) -and ($v -is [ValueType] -and $v -isnot [bool])) { $sum = [double]$v }
      $d['Sec'] = [math]::Round($sum + $weight, 1)
      if ($weight -gt 0) {
        if (-not ($rec.TryGetValue('Heat', [ref]$v) -and $v -is $StatsMapType)) { $v = $StatsMapType::new(); $rec['Heat'] = $v }
        $m = $v
        if (-not ($m.TryGetValue($ds, [ref]$v) -and $v -is $StatsMapType)) { $v = $StatsMapType::new(); $m[$ds] = $v }
        $cells = $v
        $cell = [string][math]::Floor($x / $StatsHeatCell) + ',' + [string][math]::Floor($z / $StatsHeatCell)
        $sum = 0.0
        if ($cells.TryGetValue($cell, [ref]$v) -and ($v -is [ValueType] -and $v -isnot [bool])) { $sum = [double]$v }
        $cells[$cell] = [math]::Round($sum + $weight, 1)
      }
      if ($null -ne $r.XpLevel) { $rec['Xp'] = [int]$r.XpLevel; $rec['XpAt'] = $t }
      $e.Dirty = $true
    }
  } catch { Write-StatsWarning $_.Exception.Message }
}

# Writes the changed progress files (at most once a minute unless $force). A file deleted meanwhile (the panel's "Reset
# statistics") is not written back: what was gathered before the reset is dropped.
function Save-StatsProgress([datetime]$now, [bool]$force = $false) {
  if (-not $force -and [math]::Abs(($now - $script:statsProgressSaved).TotalSeconds) -lt $StatsProgressSaveSeconds) { return }
  $script:statsProgressSaved = $now
  foreach ($world in @($script:statsProgress.Keys)) {
    $e = $script:statsProgress[$world]
    if (-not $e.Dirty) { continue }
    try {
      if ($e.Written -and -not (Test-Path -LiteralPath $e.Path)) { $script:statsProgress.Remove($world); continue }
      if (-not (Test-Path -LiteralPath $StatsDir)) { [void](New-Item -ItemType Directory -Path $StatsDir -Force) }
      Write-FileAtomic $e.Path ((Get-StatsJson).Serialize($e.Root))
      $e.Dirty = $false
      $e.Written = $true
    } catch { Write-StatsWarning $_.Exception.Message }
  }
}

# --- Automatic shutdown when nobody is online ---
function Get-AutoShutdownDescription([int]$minutes) {
  if ($minutes -le 0) { return (Get-LocalizedText 'Kimse yokken otomatik kapanma kapalı.' 'Automatic shutdown when nobody is online is off.') }
  return ((Get-LocalizedText 'Kimse bağlı değilken {0} dakika sonra sunucu otomatik kapanır.' 'The server shuts down automatically after {0} minutes with nobody online.') -f $minutes)
}

# Is it time for the automatic shutdown? (no side effects)
function Test-AutoShutdownDue([int]$minutes, $idleSince, [int]$playerCount, [string]$statusName, [datetime]$now) {
  if ($minutes -le 0 -or $null -eq $idleSince -or $playerCount -gt 0 -or $statusName -ne 'running') { return $false }
  return (($now - [datetime]$idleSince).TotalMinutes -ge $minutes)
}

# --- Scheduled nightly stop ---
# Next occurrence of the time 'HH:mm' strictly after $after (local time); $null if the time is invalid.
function Get-NextScheduledStop([string]$time, [datetime]$after) {
  if (-not (Test-ScheduledStopTime $time)) { return $null }
  $at = $after.Date.AddHours([int]$time.Substring(0, 2)).AddMinutes([int]$time.Substring(3, 2))
  if ($at -le $after) { $at = $at.AddDays(1) }
  return $at
}

function Get-ScheduledStopDescription($settings) {
  if (-not $settings.ScheduledStopEnabled) { return (Get-LocalizedText 'Planlı gece kapanışı kapalı.' 'Scheduled nightly stop is off.') }
  return ((Get-LocalizedText 'Planlı gece kapanışı açık: sunucu açıksa her gün saat {0} olunca kapatılır.' 'Scheduled nightly stop is on: if the server is running it is stopped every day at {0}.') -f [string]$settings.ScheduledStopTime)
}

# Recomputes the next scheduled stop from the settings: the first time after $now (a server started after today's time is
# stopped only tomorrow).
function Update-ScheduledStop([datetime]$now) {
  $script:scheduledStopAt = $null
  if ($script:settings.ScheduledStopEnabled) { $script:scheduledStopAt = Get-NextScheduledStop ([string]$script:settings.ScheduledStopTime) $now }
}

# Is the scheduled stop due? 'stop' (the server is running and the time passed less than the grace time ago), 'skip' (the
# time passed but the server is not running yet or the time was missed, e.g. while the computer slept), $null (not yet / off).
function Test-ScheduledStopDue($at, [string]$statusName, [datetime]$now) {
  if ($null -eq $at -or $now -lt [datetime]$at) { return $null }
  if ($statusName -eq 'running' -and ($now - [datetime]$at).TotalMinutes -lt $ScheduledStopGraceMinutes) { return 'stop' }
  return 'skip'
}

# Called from the main loop while no shutdown is in progress. Returns a shutdown record (Start-ServerShutdown) when the
# scheduled time has come, otherwise $null. Either way the next stop moves to the following day once the time has passed.
function Invoke-ScheduledStopCheck([datetime]$now) {
  $due = Test-ScheduledStopDue $script:scheduledStopAt ([string]$status.Status) $now
  if (-not $due) { return $null }
  $at = [datetime]$script:scheduledStopAt
  $script:scheduledStopAt = Get-NextScheduledStop ([string]$script:settings.ScheduledStopTime) $now
  if ($due -eq 'skip') {
    Write-Log ((Get-LocalizedText 'Planlı kapanış saati ({0}) geçti ama sunucu o sırada hazır değildi ya da saat kaçırıldı; sonraki planlı kapanış: {1}.' 'The scheduled stop time ({0}) passed but the server was not ready then or the time was missed; next scheduled stop: {1}.') -f $at.ToString('HH:mm'), $(if ($script:scheduledStopAt) { $script:scheduledStopAt.ToString('yyyy-MM-dd HH:mm') } else { '-' }))
    if (Update-AutoShutdownFields) { try { Write-Status $status } catch { } }
    return $null
  }
  Write-Log ((Get-LocalizedText 'Planlı kapanış saati ({0}); sunucu kapatılıyor.' 'Scheduled stop time ({0}); shutting the server down.') -f $at.ToString('HH:mm'))
  [void](Update-AutoShutdownFields)
  return (Start-ServerShutdown $false $false $true)
}

# Updates the AutoShutdownMinutes / IdleSince / ScheduledStop fields in status.json; returns $true if a value changed (does not write the file).
function Update-AutoShutdownFields {
  $autoMinutes = [int]$script:settings.AutoShutdownMinutes
  $idleText = $null
  if ($null -ne $script:idleSince) { $idleText = $script:idleSince.ToString('s') }
  $scheduledText = $null
  if ($null -ne $script:scheduledStopAt) { $scheduledText = ([datetime]$script:scheduledStopAt).ToString('s') }
  if ($status.AutoShutdownMinutes -eq $autoMinutes -and [string]$status.IdleSince -eq [string]$idleText -and [string]$status.ScheduledStop -eq [string]$scheduledText) { return $false }
  $status.AutoShutdownMinutes = $autoMinutes
  $status.IdleSince = $idleText
  $status.ScheduledStop = $scheduledText
  return $true
}

# --- Idle restart to update (no side effects in Get-UpdateRestartState / Test-UpdateRestartLaunch) ---
# Should the running server be restarted to install a newer version? $null: no (setting off, no fresh check with a newer version, an
# idle restart in the last 6 hours, not running, or a scheduled / automatic stop comes within 30 minutes of the restart anyway: the
# next start updates then). Otherwise @{ Due; At; Target }: Due once nobody has been online for AutoUpdateRestartMinutes; At is that
# time ($null while someone is online).
function Get-UpdateRestartState($settings, $check, [string]$edition, $idleSince, [int]$playerCount, [string]$statusName, $scheduledStopAt, [datetime]$now) {
  if (-not $settings.AutoUpdateEnabled -or -not $settings.AutoUpdateRestartEnabled -or $null -eq $check -or $check.Available -ne $true) { return $null }
  if ([string]$check.Edition -cne $edition -or $statusName -ne 'running') { return $null }
  $culture = [Globalization.CultureInfo]::InvariantCulture
  $time = [datetime]::MinValue
  if (-not [datetime]::TryParse([string]$check.Time, $culture, [Globalization.DateTimeStyles]::None, [ref]$time)) { return $null }
  if ($time -lt $now.AddHours(-$UpdateCheckMaxAgeHours) -or $time -gt $now.AddMinutes(5)) { return $null }
  $lastIdle = [datetime]::MinValue
  if ($check.LastIdle -and [datetime]::TryParse([string]$check.LastIdle, $culture, [Globalization.DateTimeStyles]::None, [ref]$lastIdle) -and $lastIdle -gt $now.AddHours(-$UpdateRestartGapHours)) { return $null }
  $minutes = [int]$settings.AutoUpdateRestartMinutes
  $at = $null
  if ($null -ne $idleSince -and $playerCount -eq 0) { $at = ([datetime]$idleSince).AddMinutes($minutes) }
  $when = $now
  if ($null -ne $at -and $at -gt $now) { $when = $at }
  if ($null -ne $scheduledStopAt -and ([datetime]$scheduledStopAt - $when).TotalMinutes -lt $UpdateRestartQuietMinutes) { return $null }
  $auto = [int]$settings.AutoShutdownMinutes
  if ($auto -gt 0 -and $null -ne $idleSince -and $playerCount -eq 0 -and (([datetime]$idleSince).AddMinutes($auto) - $when).TotalMinutes -lt $UpdateRestartQuietMinutes) { return $null }
  return @{ Due = ($null -ne $at -and $now -ge $at); At = $at; Target = [string]$check.Target }
}

# After the server stopped: hand over to auto-update.ps1 for the update and the new start? Only for an idle restart that nobody
# overrode with a stop (also one that came in while backing up), not while Windows shuts down, and only if the server had been ready.
function Test-UpdateRestartLaunch($k, [bool]$windowsStopping, [bool]$readyBecame, [bool]$stopPending) {
  return [bool]($k -and $k.UpdateRestart -and -not $k.ManualRequest -and -not $windowsStopping -and $readyBecame -and -not $stopPending)
}

# Starts auto-update.ps1 -Start -Reason idle hidden; it waits until this process has released the Host lock. $true if it started.
function Start-UpdateRestart($idleSince) {
  $script = Join-Path $AppDir 'auto-update.ps1'
  if (-not (Test-Path -LiteralPath $script)) { return $false }
  $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $script + '" -Start -Reason idle -WaitHostPid ' + $PID
  if ($null -ne $idleSince) { $arguments += ' -IdleFrom ' + ([datetime]$idleSince).ToString('s') }
  $psi = New-Object System.Diagnostics.ProcessStartInfo("$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe", $arguments)
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  $p = [System.Diagnostics.Process]::Start($psi)
  $p.Dispose()
  return $true
}

# Starts auto-update.ps1 -CheckOnly hidden (not waited for); the main loop reads auto-update-check.json when it has finished.
function Start-UpdateCheck {
  $script = Join-Path $AppDir 'auto-update.ps1'
  if (-not (Test-Path -LiteralPath $script)) { return $null }
  $psi = New-Object System.Diagnostics.ProcessStartInfo("$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe", ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $script + '" -CheckOnly'))
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  return [System.Diagnostics.Process]::Start($psi)
}

# Main loop, while no shutdown is in progress (at most every 5 seconds): runs the checks, keeps status.json's UpdatePending /
# UpdateRestartAt current, and returns a shutdown record (UpdateRestart) when the idle restart is due; otherwise $null.
function Invoke-UpdateRestartCheck([datetime]$now) {
  if (($now - $script:updateRestartTime).TotalSeconds -lt 5) { return $null }
  $script:updateRestartTime = $now
  $on = $script:settings.AutoUpdateEnabled -and $script:settings.AutoUpdateRestartEnabled
  if ($script:updateCheckProcess -and $script:updateCheckProcess.HasExited) {
    $c = $null
    try { $c = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($AutoUpdateCheckFile, [Text.Encoding]::UTF8)) } catch { }
    $t = [datetime]::MinValue
    if ($c -and [datetime]::TryParse([string]$c.Time, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$t) -and $t -ge $script:updateCheckStart.AddSeconds(-2)) {
      $script:updateCheck = $c
      if ($c.Error) { $script:updateCheckAt = $now.AddMinutes($UpdateCheckRetryMinutes) }
      elseif ($c.Available -eq $true) { Write-Log ((Get-LocalizedText 'Yeni sürüm var: {0}. Kimse bağlı olmadığında {1} dakika sonra sunucu güncellenip yeniden başlatılacak.' 'A new version is available: {0}. Once nobody has been online for {1} minutes, the server is updated and restarted.') -f [string]$c.Target, [int]$script:settings.AutoUpdateRestartMinutes) }
    } else { $script:updateCheckAt = $now.AddMinutes($UpdateCheckRetryMinutes) }
    try { $script:updateCheckProcess.Dispose() } catch { }
    $script:updateCheckProcess = $null
  }
  if ($on -and -not $script:updateCheckProcess -and $null -ne $script:updateCheckAt -and $now -ge $script:updateCheckAt) {
    $script:updateCheckAt = $now.AddMinutes($UpdateCheckEveryMinutes)
    $script:updateCheckStart = $now
    try { $script:updateCheckProcess = Start-UpdateCheck } catch { Write-Log ((Get-LocalizedText 'WARNING: güncelleme denetimi başlatılamadı: ' 'WARNING: could not start the update check: ') + $_.Exception.Message) }
  }
  $state = Get-UpdateRestartState $script:settings $script:updateCheck $Edition $script:idleSince $playerDetails.Count ([string]$status.Status) $script:scheduledStopAt $now
  $pending = $null; $atText = $null
  if ($state) { $pending = $state.Target; if ($null -ne $state.At) { $atText = ([datetime]$state.At).ToString('s') } }
  if ([string]$status.UpdatePending -cne [string]$pending -or [string]$status.UpdateRestartAt -cne [string]$atText) {
    $status.UpdatePending = $pending
    $status.UpdateRestartAt = $atText
    try { Write-Status $status } catch { }
  }
  if (-not $state -or -not $state.Due) { return $null }
  Write-Log ((Get-LocalizedText 'Yeni sürüm {0} var ve {1} dakikadır kimse bağlı değil; güncellemek için sunucu yeniden başlatılıyor.' 'Version {0} is available and nobody has been online for {1} minutes; restarting the server to update it.') -f $state.Target, [int]$script:settings.AutoUpdateRestartMinutes)
  $idle = $script:idleSince
  $k = Start-ServerShutdown $false $true
  $k.UpdateRestart = $true
  $k.IdleSince = $idle
  return $k
}

function Update-ManagementSettings {
  $script:settingTime = Get-Date
  $new = Get-ManagementSettings -Strict
  if ($null -eq $new) { return }   # the file could not be read right now (the panel is writing it): keep the old settings, retry in 5 s
  if ($script:javaMode) { $new.InternetEnabled = $false }   # Bedrock-only feature
  if ($new.AutoShutdownMinutes -ne $script:settings.AutoShutdownMinutes) { Write-Log ((Get-LocalizedText 'Otomatik kapanma ayarı değişti. ' 'Automatic shutdown setting changed. ') + (Get-AutoShutdownDescription $new.AutoShutdownMinutes)) }
  if ($new.WelcomeEnabled -ne $script:settings.WelcomeEnabled) {
    if ($new.WelcomeEnabled) { Write-Log (Get-LocalizedText 'Hoş geldin mesajı açıldı.' 'Welcome message turned on.') } else { Write-Log (Get-LocalizedText 'Hoş geldin mesajı kapatıldı.' 'Welcome message turned off.') }
  }
  # The power plan setting is applied at startup; if it changes during the session it takes effect at the next start (any
  # change made is still undone at shutdown).
  if ([bool]$new.ChangePowerPlan -ne [bool]$script:settings.ChangePowerPlan) {
    Write-Log (Get-LocalizedText 'Güç planı ayarı değişti; sunucu bir sonraki açılışında geçerli olacak.' 'Power plan setting changed; it takes effect the next time the server starts.')
  }
  if ([int]$new.RunningBackupHours -ne [int]$script:settings.RunningBackupHours) {
    if ([int]$new.RunningBackupHours -gt 0) { Write-Log ((Get-LocalizedText 'Çalışırken yedek ayarı değişti: {0} saatte bir (yalnızca biri oynadıysa).' 'Backups while running changed: every {0} hour(s) (only if someone played).') -f [int]$new.RunningBackupHours) }
    else { Write-Log (Get-LocalizedText 'Çalışırken yedek kapatıldı.' 'Backups while running turned off.') }
  }
  $scheduledChanged = ([bool]$new.ScheduledStopEnabled -ne [bool]$script:settings.ScheduledStopEnabled) -or ([bool]$new.ScheduledStopEnabled -and [string]$new.ScheduledStopTime -cne [string]$script:settings.ScheduledStopTime)
  $oldInternet = [bool]$script:settings.InternetEnabled
  $script:settings = $new
  if ($scheduledChanged) {
    Update-ScheduledStop (Get-Date)
    Write-Log ((Get-LocalizedText 'Planlı kapanış ayarı değişti. ' 'Scheduled stop setting changed. ') + (Get-ScheduledStopDescription $new))
  }
  # The periodic refresh cannot stop the server: if status.json cannot be written, only a warning (it is written again on the next change).
  if ($status -and (Update-AutoShutdownFields)) { try { Write-Status $status } catch { Write-Log ((Get-LocalizedText 'WARNING: status.json yazılamadı: ' 'WARNING: could not write status.json: ') + $_.Exception.Message) } }
  if ([bool]$new.InternetEnabled -ne $oldInternet) { Sync-InternetSetting }
}

function Write-StatusPlayers {
  $status.Players = (ConvertTo-ObjectList $playerDetails.Keys).ToArray()
  $status.PlayerDetails = (ConvertTo-ObjectList $playerDetails.Values).ToArray()
  [void](Update-AutoShutdownFields)
  Write-Status $status
}

function Set-PlayerJoined([string]$name, [string]$xuid) {
  $now = (Get-Date).ToString('s')
  $script:idleSince = $null
  $script:playedSinceBackup = $true   # a backup while running is made only if someone played since the last one
  $d = [ordered]@{ Name = $name }
  $d[$script:playerIdKey] = $xuid   # Bedrock: Xuid; Java: Uuid
  $d.Joined = $now
  $playerDetails[$name] = $d
  if ($xuid) {
    $k = $script:history[$xuid]
    if (-not $k) {
      $k = [ordered]@{ Name = $name }
      $k[$script:playerIdKey] = $xuid
      $k.FirstJoin = $now; $k.LastJoin = $now; $k.LastLeave = $null; $k.TotalMinutes = 0.0; $k.SessionCount = 0
      $script:history[$xuid] = $k
    }
    $k.Name = $name; $k.LastJoin = $now; $k.SessionCount = [int]$k.SessionCount + 1
    Write-PlayerHistory
  }
  Open-StatsSession $name $xuid ([datetime]$now)   # players without an id (an empty xuid) are logged by name
  Write-StatusPlayers
}

# $how: 'leave', or 'stop' for the players still online when the server stops (the statistics log records it).
function Set-PlayerLeft([string]$name, [string]$how = 'leave') {
  Close-StatsSession $name $how (Get-Date)
  $d = $playerDetails[$name]
  $id = $null
  if ($d) { $id = [string]$d[$script:playerIdKey] }
  if ($id -and $script:history[$id]) {
    $k = $script:history[$id]
    $now = Get-Date
    $k.TotalMinutes = [math]::Round([double]$k.TotalMinutes + ($now - [datetime]$d.Joined).TotalMinutes, 1)
    $k.LastLeave = $now.ToString('s')
    Write-PlayerHistory
  }
  $existed = $playerDetails.Contains($name)
  $playerDetails.Remove($name)
  [void]$script:matched.Remove($name)
  # The number of connected players dropped to 0: the automatic shutdown time counts from here.
  if ($playerDetails.Count -eq 0 -and ($existed -or $null -eq $script:idleSince)) { $script:idleSince = Get-Date }
  Write-StatusPlayers
}

# --- Player positions (positions.json) ---
# A "querytarget" is sent quietly for each connected player; the answers are caught without being logged.
# Position sampling: while players are online, the host samples every PositionSampleMs (0.1 s - 1 min) on its own while the
# player statistics are on, or for $PositionWatchSeconds after a panel asked ("__POSITION__": a panel tab shows the players)
# while they are off. Each finished sample is written to positions.json (the live dots on the map) and, with the statistics on,
# added to the progress aggregates (Update-StatsProgress). The main loop sleeps less while a short interval is in use.
$PositionWatchSeconds = 15
$script:positionNextAt = [datetime]::MinValue
$script:positionWatchUntil = [datetime]::MinValue
$script:positionBlankUntil = [datetime]::MinValue

function Get-PositionSampleMs {
  $ms = 0
  if ($script:settings) { $ms = [int]$script:settings.PositionSampleMs }
  if ($PositionSampleOptions -notcontains $ms) { $ms = 1000 }
  return $ms
}

function Test-PositionSamplingActive([datetime]$now) {
  return ($playerDetails.Count -gt 0 -and $status -and [string]$status.Status -eq 'running' -and ([bool]$script:settings.PlayerStatsEnabled -or $now -lt $script:positionWatchUntil))
}

# Called from the main loop (not during a shutdown): starts a sample when one is due. A clock moved backwards does not stop it.
# While the answers of the previous sample are still coming (for up to 5 s), the next one waits for them and starts right after.
function Invoke-PositionSampling([datetime]$now) {
  if (-not (Test-PositionSamplingActive $now)) { return }
  if ($script:positionQueue.Count -gt 0 -and [math]::Abs(($now - $script:positionQueue.Peek().Time).TotalSeconds) -le 5) { return }
  $ms = Get-PositionSampleMs
  if ($now -lt $script:positionNextAt -and ($script:positionNextAt - $now).TotalMilliseconds -le $ms) { return }
  $script:positionNextAt = $now.AddMilliseconds($ms)
  Request-Positions
}

# Main loop pause when there is nothing to read: at most 200 ms, less until the next sample while samples under a second are
# due. The pause ends at once when the server writes a line (Wait-ServerOutput), so answers are read without polling.
function Get-LoopSleepMs([datetime]$now) {
  if (-not (Test-PositionSamplingActive $now)) { return 200 }
  $ms = Get-PositionSampleMs
  if ($ms -ge 1000) { return 200 }
  if ($script:positionQueue.Count -gt 0) { return 200 }   # answers awaited: the next output line ends the pause
  return [int][math]::Max(10, [math]::Min(200, ($script:positionNextAt - $now).TotalMilliseconds))
}

# Waits up to $ms for the next server output line ($task: the pending ReadLineAsync; without one, a plain pause).
function Wait-ServerOutput($task, [int]$ms) {
  if ($task -and -not $task.IsCompleted) {
    try { [void]$task.Wait($ms); return } catch { }
  }
  if (-not $task) { Start-Sleep -Milliseconds $ms }
}

# positions.json is short-lived (deleted at stop, ignored by the panel after 30 s): written in place, without a temporary file,
# a rename or a flush to disk, which would cost the most at short intervals. The panel reads it again if it catches a
# half-written file; if the panel is reading it just now, this sample is not written.
function Write-Positions($list) {
  $fs = $null
  try {
    $b = $utf8.GetBytes((Get-StatsJson).Serialize([ordered]@{ Time = (Get-Date).ToString('s'); Players = (ConvertTo-ObjectList $list).ToArray() }))
    $fs = New-Object IO.FileStream($PositionsFile, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
    $fs.SetLength(0)
    $fs.Write($b, 0, $b.Length)
  } catch { } finally { if ($fs) { $fs.Dispose() } }
}

# A sample is complete (every expected answer arrived): positions.json and the statistics.
function Complete-PositionSample {
  Write-Positions $script:positionResults
  Update-StatsProgress $script:positionResults (Get-Date)
}

function Request-Positions {
  if ($script:javaMode) { Request-JavaPositions; return }
  $now = Get-Date
  if ($script:positionQueue.Count -gt 0 -and ($now - $script:positionQueue.Peek().Time).TotalSeconds -gt 5) {
    $script:positionQueue.Clear(); $script:positionBuffer = $null
  }
  if ($script:positionQueue.Count -gt 0) { return }
  if ($playerDetails.Count -eq 0) { Write-Positions @(); return }
  $script:positionResults.Clear()
  foreach ($name in @($playerDetails.Keys)) {
    $script:positionQueue.Enqueue(@{ Name = $name; Time = $now })
    Send-ServerInputRaw ('querytarget @a[name="' + $name + '"]')
  }
  $script:positionBlankUntil = $now.AddSeconds(5)
}

function Get-BracketBalance([string]$s) { ($s.Split('[').Count - 1) - ($s.Split(']').Count - 1) }

function Complete-Positions {
  $text = $script:positionBuffer.ToString()
  $script:positionBuffer = $null
  $request = $null
  if ($script:positionQueue.Count -gt 0) { $request = $script:positionQueue.Dequeue() }
  try {
    # JavaScriptSerializer: many times faster than ConvertFrom-Json, which matters at short sampling intervals
    $data = (Get-StatsJson).DeserializeObject($text)
    foreach ($v in @($data)) {
      $pos = $null
      if ($v -is [System.Collections.Generic.Dictionary[string,object]] -and $v.TryGetValue('position', [ref]$pos) -and $request -and $pos -is [System.Collections.Generic.Dictionary[string,object]]) {
        $script:positionResults.Add([ordered]@{
          Name = $request.Name; Dimension = [int]$v['dimension']
          X = [math]::Round([double]$pos['x'], 1); Y = [math]::Round([double]$pos['y'], 1); Z = [math]::Round([double]$pos['z'], 1)
          Yaw = [math]::Round([double]$v['yRot'])
        })
      }
      break
    }
  } catch { }
  if ($script:positionQueue.Count -eq 0) { Complete-PositionSample }
}

# If a server output line is a position answer, catches it and returns $true (these lines are not logged).
function Receive-PositionLine([string]$s) {
  if ($script:javaMode) { return (Receive-JavaPositionLine $s) }
  if ($null -ne $script:positionBuffer) {
    [void]$script:positionBuffer.AppendLine($s)
    $script:positionDepth += Get-BracketBalance $s
    if ($script:positionDepth -le 0) { Complete-Positions }
    return $true
  }
  if ($script:positionQueue.Count -eq 0) {
    # BDS follows a querytarget answer with an empty line: kept out of the log too
    return ($s.Trim().Length -eq 0 -and (Get-Date) -lt $script:positionBlankUntil)
  }
  if ($s.Trim().Length -eq 0) { return $true }
  $i = $s.IndexOf('Target data:')
  if ($i -ge 0) {
    $body = $s.Substring($i + 12)
    $script:positionBuffer = New-Object System.Text.StringBuilder
    [void]$script:positionBuffer.AppendLine($body)
    $script:positionDepth = Get-BracketBalance $body
    if ($script:positionDepth -le 0) { Complete-Positions }
    return $true
  }
  if ($s -match 'No targets matched selector') {
    [void]$script:positionQueue.Dequeue()
    if ($script:positionQueue.Count -eq 0) { Complete-PositionSample }
    return $true
  }
  return $false
}

# Java: four "data get entity <name> Pos|Dimension|Rotation|XpLevel" commands per player; each answer (or "No entity was found")
# takes the next expected answer from the queue, in order. The answers are caught without being logged.
function Request-JavaPositions {
  $now = Get-Date
  if ($script:positionQueue.Count -gt 0 -and ($now - $script:positionQueue.Peek().Time).TotalSeconds -gt 5) { $script:positionQueue.Clear() }
  if ($script:positionQueue.Count -gt 0) { return }
  $script:positionResults.Clear()
  $script:javaPositionData = @{}
  foreach ($name in @($playerDetails.Keys)) {
    $commands = Get-JavaPositionCommands $name
    if (-not $commands) { continue }
    $script:javaPositionData[$name] = @{ Pos = $null; Dim = $null; Rot = $null; Xp = $null }
    foreach ($f in $JavaPositionFields) { $script:positionQueue.Enqueue(@{ Name = $name; Field = $f; Time = $now }) }
    foreach ($c in $commands) { Send-ServerInputRaw $c }
  }
  if ($script:positionQueue.Count -eq 0) { Write-Positions @() }
}

function Receive-JavaPositionLine([string]$s) {
  if ($script:positionQueue.Count -eq 0) { return $false }
  $d = Get-JavaEntityData $s
  if (-not $d -and -not (Test-JavaNoEntity $s)) { return $false }
  $r = $script:positionQueue.Dequeue()
  $k = $script:javaPositionData[$r.Name]
  if ($d -and $k -and $d.Name -ceq $r.Name) {
    if ($r.Field -eq 'Dim') { $k.Dim = $d.Text } else { $k[$r.Field] = $d.Numbers }
  }
  if ($script:positionQueue.Count -eq 0) {
    foreach ($name in @($script:javaPositionData.Keys | Sort-Object)) {
      $k = $script:javaPositionData[$name]
      $p = New-JavaPositionRecord $name $k.Pos ([string]$k.Dim) $k.Rot $k.Xp
      if ($p) { $script:positionResults.Add($p) }
    }
    Complete-PositionSample
  }
  return $true
}

# --- Map snapshot (the panel's map worker asks with "__MINIMAP_SNAPSHOT__:<id>") ---
# A consistent copy of the world database while the server runs: 'save hold' -> 'save query' until BDS lists the files ->
# CURRENT, MANIFEST-*, *.log (and tables the worker has not copied yet) are copied to app\minimap\<world key>\snapshot, each
# cut to the length BDS listed -> 'save resume'. Once 'save hold' was sent, 'save resume' is ALWAYS sent: right after the copy
# (finally), after $MinimapHoldCapSeconds at the latest, before a shutdown goes on (Start-ServerShutdown) and in the outer catch.
# Java: 'save-off' -> 'save-all flush' (until "Saved the game") -> the region files that differ from the snapshot's copy (length or
# 8 KiB header) are copied whole (the overworld's into snapshot\, the Nether's into snapshot\DIM-1, the End's into snapshot\DIM1)
# -> 'save-on', with the same "always resume" rule; Files then lists every region file ('DIM-1/r.0.0.mca' for the Nether's).
# The answer for the worker is snapshot\ready-<id>.json (Ok, Mode: hold | locked | refused | error, Reason, Files). The BDS lines
# of this exchange are not written to the log. No snapshot while the user holds saving from the console ('save hold' typed),
# during a shutdown, before the server is ready, with the map turned off, or within $MinimapHoldGapSeconds of the last hold.
# The BDS texts are kept here, in one place (from the BDS documentation; to be confirmed against the real server).
$MinimapBds = @{
  Hold     = 'save hold'
  Query    = 'save query'
  Resume   = 'save resume'
  HoldAck  = @('Saving...')                                       # answer to 'save hold'
  Already  = @('The command is already running')                  # 'save hold' while a hold is in place
  NotReady = @('A previous save has not been completed')          # 'save query' while BDS is still saving
  Ready    = @('Data saved. Files are now ready to be copied')    # 'save query' when the files can be copied; the file list follows
  Resumed  = @('Changes to the level are resumed', 'Changes to the world are resumed')   # answer to 'save resume' (BDS 1.26.66 says "world")
}
$MinimapQueryFirstMs = 250         # first 'save query' this long after 'save hold', then every $MinimapQueryEveryMs
$MinimapQueryEveryMs = 1000
$MinimapHoldCapSeconds = 30        # 'save resume' at the latest this long after 'save hold'
$MinimapHoldGapSeconds = 60        # at most one hold per this many seconds
$MinimapSwallowSeconds = 5         # late answers (resume, an extra query answer) are still kept out of the log this long
$script:minimap = $null                            # the snapshot in progress (one at a time)
$script:minimapLastHold = [datetime]::MinValue
$script:minimapSwallowUntil = [datetime]::MinValue
$script:userSaveHold = $false                      # the user typed 'save hold' on the console (until 'save resume')

function Test-BdsText([string]$s, $texts) {
  foreach ($t in @($texts)) { if ($s.IndexOf([string]$t, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }
  return $false
}

# File list of a 'save query' answer: "<world>/db/000215.ldb:2114785, <world>/db/CURRENT:16, ..., <world>/level.dat:3045"
# (paths relative to the worlds folder; an optional "[time INFO]" prefix and an optional "worlds/" in front are accepted).
# Returns $null if the line is not such a list, else @{ Files = list of @{ Name; Length } (only <world>/db/ files with a
# database file name); Rejected = number of entries refused (backslash, "..", rooted path) }.
# -AllFiles (backups while the server runs): every <world>/... file, Name = its path inside the world folder ('db/CURRENT',
# 'level.dat'), with the same safety rules (an empty or '.' part is refused too).
function ConvertFrom-SaveQueryList([string]$line, [string]$world, [switch]$AllFiles) {
  $text = ($line -replace '^\s*\[[^\]]*\]\s*', '').Trim()
  if (-not $text) { return $null }
  $found = [regex]::Matches($text, '(?<p>[^,]+?):(?<n>[0-9]{1,15})(?:\s*,\s*|\s*$)')
  $covered = 0
  foreach ($m in $found) { $covered += $m.Length }
  if ($found.Count -eq 0 -or $covered -ne $text.Length) { return $null }
  $files = New-Object 'System.Collections.Generic.List[object]'
  $rejected = 0
  foreach ($m in $found) {
    $path = $m.Groups['p'].Value.Trim()
    if ($path.Contains('\') -or $path.Contains('..') -or $path.StartsWith('/') -or $path -match '^[A-Za-z]:') { $rejected++; continue }
    $parts = @($path.Split('/'))
    if ($AllFiles) {
      if ($parts.Count -ge 3 -and $parts[0] -ceq 'worlds' -and $parts[1] -eq $world -and $parts[0] -ne $world) { $parts = @($parts[1..($parts.Count - 1)]) }
      if ($parts.Count -lt 2 -or $parts[0] -ne $world) { continue }
      $inner = @($parts[1..($parts.Count - 1)])
      if (@($inner | Where-Object { $_ -eq '' -or $_ -eq '.' }).Count -gt 0) { $rejected++; continue }
      $files.Add(@{ Name = ($inner -join '/'); Length = [long]$m.Groups['n'].Value })
      continue
    }
    if ($parts.Count -eq 4 -and $parts[0] -ceq 'worlds') { $parts = @($parts[1], $parts[2], $parts[3]) }
    if ($parts.Count -ne 3 -or $parts[0] -ne $world -or $parts[1] -cne 'db') { continue }
    if ($parts[2] -cnotmatch '^(CURRENT|MANIFEST-[0-9]{1,20}|[0-9]{1,20}\.(log|ldb|sst))$') { continue }
    $files.Add(@{ Name = $parts[2]; Length = [long]$m.Groups['n'].Value })
  }
  return @{ Files = $files; Rejected = $rejected }
}

function Get-MinimapSnapshotDir([string]$world) { Join-Path (Join-Path $MinimapDir (Get-MinimapDirKey $world ([bool]$script:javaMode))) 'snapshot' }

# Copies exactly $length bytes of a world database file (opened so that BDS can keep writing, renaming and deleting it) to
# <target>.tmp, then puts it in place. A file shorter than listed is an error.
function Copy-SnapshotFile([string]$source, [string]$target, [long]$length) {
  $temp = $target + '.tmp'
  $in = New-Object IO.FileStream($source, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete), 65536)
  try {
    if ($in.Length -lt $length) { throw ((Get-LocalizedText '{0} listelenenden kısa ({1} < {2} bayt).' '{0} is shorter than listed ({1} < {2} bytes).') -f [IO.Path]::GetFileName($source), $in.Length, $length) }
    $out = New-Object IO.FileStream($temp, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $buffer = New-Object byte[] 1048576
      $left = $length
      while ($left -gt 0) {
        $n = $in.Read($buffer, 0, [int][math]::Min([long]$buffer.Length, $left))
        if ($n -le 0) { throw ((Get-LocalizedText '{0} okunurken dosya sonu.' 'Unexpected end of {0}.') -f [IO.Path]::GetFileName($source)) }
        $out.Write($buffer, 0, $n)
        $left -= $n
      }
    } finally { $out.Dispose() }
  } finally { $in.Dispose() }
  Move-FileReplace $temp $target
}

# Is the error a sharing/lock violation (the file is held open by BDS without sharing)?
function Test-SharingViolation($exception) {
  for ($e = $exception; $e; $e = $e.InnerException) {
    $code = $e.HResult -band 0xFFFF
    if ($e -is [IO.IOException] -and ($code -eq 32 -or $code -eq 33)) { return $true }
  }
  return $false
}

# snapshot\ready-<id>.json for the worker (written by hand: plain ASCII, no PowerShell JSON quirks).
function Write-MinimapResult($m) {
  if (-not $m.Dir) { return }
  $items = @()
  foreach ($f in $m.Listed) { $items += ('{"Name":"' + (ConvertTo-JsonEscaped $f.Name) + '","Length":' + $f.Length + '}') }
  $reason = 'null'
  if ($m.Reason) { $reason = '"' + (ConvertTo-JsonEscaped ([string]$m.Reason)) + '"' }
  $holdMs = 0
  if ($m.HoldSent -and $m.ResumeTime) { $holdMs = [long](($m.ResumeTime - $m.HoldSent).TotalMilliseconds) }
  $ok = 'false'
  if ($m.Ok) { $ok = 'true' }
  $text = '{"Id":"' + (ConvertTo-JsonEscaped $m.Id) + '","World":"' + (ConvertTo-JsonEscaped $m.World) + '","Ok":' + $ok + ',"Mode":"' + $m.Mode + '","Reason":' + $reason +
    ',"HoldMs":' + $holdMs + ',"Queries":' + $m.Queries + ',"Files":[' + ($items -join ',') + ']}'
  try {
    if (-not (Test-Path -LiteralPath $m.Dir)) { [void][IO.Directory]::CreateDirectory($m.Dir) }
    Write-FileAtomic (Join-Path $m.Dir ('ready-' + $m.Id + '.json')) $text
  } catch { Write-Log ((Get-LocalizedText 'WARNING: harita sonucu yazılamadı: ' 'WARNING: could not write the map result: ') + $_.Exception.Message) }
}

# Why a snapshot cannot start now ($null: it can).
function Get-MinimapRefusal([datetime]$now) {
  if (-not $script:settings.MinimapEnabled) { return 'disabled' }
  if ($shutdown) { return 'stopping' }
  if ([string]$status.Status -ne 'running') { return 'not running' }
  if (-not $status.World) { return 'no world' }
  if ($script:userSaveHold) { return 'user save hold' }
  if ($script:minimap -or $script:liveBackup) { return 'busy' }   # one save pause at a time: a backup while running excludes the map
  if (($now - $script:minimapLastHold).TotalSeconds -lt $MinimapHoldGapSeconds) { return 'too soon' }
  return $null
}

function Start-MinimapSnapshot([string]$id, [datetime]$now) {
  if ($id -cnotmatch '^[0-9A-Za-z]{1,40}$') { return }
  $world = [string]$status.World
  $m = @{ Id = $id; World = $world; Dir = $null; HoldSent = $null; ResumeTime = $null; NextQuery = $null; Ready = $false; List = $null
          Listed = @(); Queries = 0; Ok = $false; Mode = 'refused'; Reason = $null; Java = [bool]$script:javaMode; Stage = 'hold'; OffAck = $false
          Flushed = $false; FlushFailed = $false }
  if ($world) { $m.Dir = Get-MinimapSnapshotDir $world }
  $m.Reason = Get-MinimapRefusal $now
  if ($m.Reason) { Write-MinimapResult $m; return }
  try {
    if (-not (Test-Path -LiteralPath $m.Dir)) { [void][IO.Directory]::CreateDirectory($m.Dir) }
    foreach ($f in @(Get-ChildItem -LiteralPath $m.Dir -File -Filter 'ready-*.json' -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
  } catch { $m.Mode = 'error'; $m.Reason = $_.Exception.Message; Write-MinimapResult $m; return }
  $script:minimap = $m
  $script:minimapLastHold = $now
  $m.HoldSent = $now
  $m.NextQuery = $now.AddMilliseconds($MinimapQueryFirstMs)
  $m.Mode = 'error'
  if ($m.Java) {
    $m.Stage = 'off'
    try { Send-ServerInputRaw $LiveBackupJava.Off }
    catch { Stop-MinimapSnapshot ((Get-LocalizedText 'save-off gönderilemedi: ' 'could not send save-off: ') + $_.Exception.Message) $now }
    return
  }
  try { Send-ServerInputRaw $MinimapBds.Hold }
  catch { Stop-MinimapSnapshot ((Get-LocalizedText 'save hold gönderilemedi: ' 'could not send save hold: ') + $_.Exception.Message) $now }
}

# Ends the snapshot in progress: 'save resume' (always, once 'save hold' was sent; Java: 'save-on' once 'save-off' was sent), then
# the result for the worker.
# $reason: $null on success, else why it ended early (also logged as a warning).
function Stop-MinimapSnapshot([string]$reason, [datetime]$now) {
  $m = $script:minimap
  if (-not $m) { return }
  try {
    if ($m.HoldSent -and -not $m.ResumeTime) {
      $m.ResumeTime = $now
      $script:minimapSwallowUntil = $now.AddSeconds($MinimapSwallowSeconds)
      $command = $MinimapBds.Resume
      if ($m.Java) { $command = $LiveBackupJava.On }
      try { Send-ServerInputRaw $command }
      catch { Write-Log (((Get-LocalizedText 'WARNING: harita için kayıt sürdürülemedi ({0}): ' 'WARNING: could not resume saving for the map ({0}): ') -f $command) + $_.Exception.Message) }
    }
  } finally {
    $script:minimap = $null
    if ($reason) {
      $m.Ok = $false
      if ($m.Mode -ne 'locked') { $m.Mode = 'error' }
      $m.Reason = $reason
      Write-Log ((Get-LocalizedText 'WARNING: harita anlık görüntüsü alınamadı (kayıt sürdürüldü): ' 'WARNING: the map snapshot failed (saving was resumed): ') + $reason)
    }
    Write-MinimapResult $m
  }
}

# Called on every loop round while a snapshot is in progress: 30-second cap, 'save query' every second, the copy once BDS
# listed the files. The copy is made while the hold is in place; 'save resume' follows in finally whatever happens.
function Step-MinimapSnapshot([datetime]$now) {
  $m = $script:minimap
  if (-not $m) { return }
  if (($now - $m.HoldSent).TotalSeconds -ge $MinimapHoldCapSeconds) {
    if ($m.Java) { Stop-MinimapSnapshot ((Get-LocalizedText 'sunucu dünyayı {0} saniyede kaydetmedi' 'the server did not save the world within {0} seconds') -f $MinimapHoldCapSeconds) $now }
    else { Stop-MinimapSnapshot ((Get-LocalizedText 'BDS {0} saniyede dosya listesini vermedi' 'BDS did not list the files within {0} seconds') -f $MinimapHoldCapSeconds) $now }
    return
  }
  if ($m.Java) { Step-JavaMinimapSnapshot $m $now; return }
  if ($null -ne $m.List) {
    $reason = $null
    $copyTime = [Diagnostics.Stopwatch]::StartNew()
    try {
      if ($m.List.Files.Count -eq 0) { throw (Get-LocalizedText 'listede veritabanı dosyası yok' 'the list has no database files') }
      $db = Join-Path (Join-Path $WorldsDir $m.World) 'db'
      foreach ($f in $m.List.Files) {
        $target = Join-Path $m.Dir $f.Name
        # Tables never change once written: one the worker already copied (same length) is not copied again.
        if ($f.Name -like '*.ldb' -or $f.Name -like '*.sst') {
          $have = New-Object IO.FileInfo $target
          if ($have.Exists -and $have.Length -eq $f.Length) { continue }
        }
        Copy-SnapshotFile (Join-Path $db $f.Name) $target $f.Length
      }
      $m.Listed = $m.List.Files.ToArray()
      $m.Ok = $true
      $m.Mode = 'hold'
    } catch {
      if (Test-SharingViolation $_.Exception) {
        $m.Mode = 'locked'
        $reason = (Get-LocalizedText 'sunucu dünya dosyalarını kilitli tutuyor; harita yalnızca sunucu kapalıyken yenilenir: ' 'the server keeps the world files locked; the map only refreshes while the server is stopped: ') + $_.Exception.GetBaseException().Message
      } else { $reason = (Get-LocalizedText 'dosyalar kopyalanamadı: ' 'could not copy the files: ') + $_.Exception.GetBaseException().Message }
    } finally { Stop-MinimapSnapshot $reason ($now + $copyTime.Elapsed) }
    return
  }
  if ($now -ge $m.NextQuery) {
    $m.NextQuery = $now.AddMilliseconds($MinimapQueryEveryMs)
    $m.Queries++
    try { Send-ServerInputRaw $MinimapBds.Query }
    catch { Stop-MinimapSnapshot ((Get-LocalizedText 'save query gönderilemedi: ' 'could not send save query: ') + $_.Exception.Message) $now }
  }
}

# Java: after "Saved the game" the region files are copied (saving is off), then 'save-on' (Stop-MinimapSnapshot).
function Step-JavaMinimapSnapshot($m, [datetime]$now) {
  if ($m.Stage -eq 'off') {
    if ($m.OffAck) {
      try { $m.Stage = 'flush'; Send-ServerInputRaw $LiveBackupJava.Flush }
      catch { Stop-MinimapSnapshot ((Get-LocalizedText 'save-all gönderilemedi: ' 'could not send save-all: ') + $_.Exception.Message) $now }
    }
    return
  }
  if ($m.FlushFailed) { Stop-MinimapSnapshot (Get-LocalizedText 'sunucu dünyayı kaydedemedi' 'the server could not save the world') $now; return }
  if (-not $m.Flushed) { return }
  $reason = $null
  $copyTime = [Diagnostics.Stopwatch]::StartNew()
  try {
    $dir = Get-JavaRegionDir (Join-Path $WorldsDir $m.World)
    if (-not $dir) { throw (Get-LocalizedText 'dünyada bölge dosyası yok' 'the world has no region files') }
    $listed = New-Object 'System.Collections.Generic.List[object]'
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -Filter 'r.*.mca' | Where-Object { $_.Name -match $JavaRegionFilePattern })) {
      $target = Join-Path $m.Dir $f.Name
      if (-not (Test-SameRegionFile $f.FullName $target)) { Copy-SnapshotFile $f.FullName $target $f.Length }
      $listed.Add(@{ Name = $f.Name; Length = [long]$f.Length })
    }
    if ($listed.Count -eq 0) { throw (Get-LocalizedText 'dünyada bölge dosyası yok' 'the world has no region files') }
    # The Nether and the End (if the world has them yet).
    foreach ($d in 1, 2) {
      $dimDir = Get-JavaRegionDir (Join-Path $WorldsDir $m.World) $d
      if (-not $dimDir) { continue }
      $folder = $JavaMapDimensionFolders[$d]
      $targetDir = Join-Path $m.Dir $folder
      foreach ($f in @(Get-ChildItem -LiteralPath $dimDir -File -Filter 'r.*.mca' | Where-Object { $_.Name -match $JavaRegionFilePattern })) {
        if (-not [IO.Directory]::Exists($targetDir)) { [void][IO.Directory]::CreateDirectory($targetDir) }
        $target = Join-Path $targetDir $f.Name
        if (-not (Test-SameRegionFile $f.FullName $target)) { Copy-SnapshotFile $f.FullName $target $f.Length }
        $listed.Add(@{ Name = ($folder + '/' + $f.Name); Length = [long]$f.Length })
      }
    }
    $m.Listed = $listed.ToArray()
    $m.Ok = $true
    $m.Mode = 'hold'
  } catch {
    if (Test-SharingViolation $_.Exception) {
      $m.Mode = 'locked'
      $reason = (Get-LocalizedText 'sunucu dünya dosyalarını kilitli tutuyor; harita yalnızca sunucu kapalıyken yenilenir: ' 'the server keeps the world files locked; the map only refreshes while the server is stopped: ') + $_.Exception.GetBaseException().Message
    } else { $reason = (Get-LocalizedText 'dosyalar kopyalanamadı: ' 'could not copy the files: ') + $_.Exception.GetBaseException().Message }
  } finally { Stop-MinimapSnapshot $reason ($now + $copyTime.Elapsed) }
}

# If a server output line belongs to the snapshot exchange, takes it and returns $true (such lines are not logged).
function Receive-MinimapLine([string]$s) {
  $m = $script:minimap
  if ($script:javaMode) {
    if (-not $m -and (Get-Date) -gt $script:minimapSwallowUntil) { return $false }
    $k = Get-JavaSaveAnswer $s
    if (-not $k) { return $false }
    if (-not $m) { return $true }   # 'save-on' answered shortly after the resume
    if ($k -ceq 'OffAck' -and $m.Stage -eq 'off') { $m.OffAck = $true }
    elseif ($k -ceq 'FlushAck' -and $m.Stage -eq 'flush') { $m.Flushed = $true }
    elseif ($k -ceq 'Failed' -and $m.Stage -eq 'flush') { $m.FlushFailed = $true }
    return $true
  }
  if (-not $m) {
    if ((Get-Date) -gt $script:minimapSwallowUntil) { return $false }
    # Shortly after the resume: its answer and a late answer to an earlier query.
    if ((Test-BdsText $s $MinimapBds.Resumed) -or (Test-BdsText $s $MinimapBds.NotReady) -or (Test-BdsText $s $MinimapBds.Ready)) { return $true }
    if ($s.Contains('/db/') -and $null -ne (ConvertFrom-SaveQueryList $s '')) { return $true }
    return $false
  }
  if ((Test-BdsText $s $MinimapBds.HoldAck) -or (Test-BdsText $s $MinimapBds.Already) -or (Test-BdsText $s $MinimapBds.NotReady) -or (Test-BdsText $s $MinimapBds.Resumed)) { return $true }
  foreach ($t in @($MinimapBds.Ready)) {
    $i = $s.IndexOf([string]$t, [StringComparison]::OrdinalIgnoreCase)
    if ($i -ge 0) {
      $m.Ready = $true
      # The list may follow on the same line.
      $rest = $s.Substring($i + ([string]$t).Length).TrimStart('.', ' ', ':')
      if ($rest -and $null -eq $m.List) { $m.List = ConvertFrom-SaveQueryList $rest $m.World }
      return $true
    }
  }
  if (($m.Ready -or $s.Contains('/db/')) -and $null -eq $m.List) {
    $list = ConvertFrom-SaveQueryList $s $m.World
    if ($null -ne $list) { $m.List = $list; return $true }
  }
  return $false
}

# A console command typed by the user (from the panel): 'save hold' / 'save resume' (Java: 'save-off' / 'save-on') are tracked (no map
# snapshot or backup while running while the user holds saving); any save command (Bedrock 'save ...', Java 'save-on|off|all') first
# ends a snapshot or a backup while running in progress (with its resume), then goes to the server.
function Register-ConsoleCommand([string]$line, [datetime]$now) {
  $typed = Get-LocalizedText 'konsoldan save komutu geldi' 'a save command was typed on the console'
  if ($script:javaMode) {
    if ($line -notmatch '^\s*/?save-(on|off|all)\b') { return }
    if ($script:liveBackup) { Stop-LiveBackup $typed $now }
    if ($script:minimap) { Stop-MinimapSnapshot $typed $now }
    if ($line -match '^\s*/?save-off\b') { $script:userSaveHold = $true }
    elseif ($line -match '^\s*/?save-on\b') { $script:userSaveHold = $false }
    return
  }
  if ($line -notmatch '^\s*/?save(\s|$)') { return }
  if ($script:liveBackup) { Stop-LiveBackup $typed $now }
  if ($script:minimap) { Stop-MinimapSnapshot $typed $now }
  if ($line -match '^\s*/?save\s+hold\b') { $script:userSaveHold = $true }
  elseif ($line -match '^\s*/?save\s+resume\b') { $script:userSaveHold = $false }
}

# --- Backups while the server runs (RunningBackupHours; the panel's "Back up now" sends __BACKUP_NOW__) ---
# Every RunningBackupHours hours (counted from the moment the server became ready, then from the last backup) and only if someone
# played since the last one, the world is backed up without stopping the server. The host pauses the world saves and never blocks
# its loop: Bedrock 'save hold' -> 'save query' every second until BDS lists the files; Java 'save-off' -> 'save-all flush'. Then
# app\live-backup.ps1 (hidden, below-normal priority) copies the files to app\backup-staging\<id> and writes copied.json; saving is
# resumed right then ('save resume' / 'save-on'), and the worker zips the copy as a 'running' backup (the newest 3 of those are kept,
# inside the cap of 10). Once the pause was sent, the resume is ALWAYS sent exactly once (Stop-LiveBackup): after the copy, after
# $LiveBackupHoldCapSeconds at the latest, when the worker ends without copied.json, when a command cannot be sent, before a
# shutdown goes on, when a save command is typed on the console, in the outer catch and finally, and after a crash. One save pause
# at a time: the map snapshot and this backup exclude each other (a scheduled backup waits for the map). Not made during a
# shutdown, while the user holds saving, within $LiveBackupQuietMinutes of the scheduled stop (its backup comes anyway), or without
# twice the world's size plus 512 MB free on the drive. The worker's exchange lines are kept out of the log. Running backups stay
# on this computer (no backup folder copies, no cloud upload); the shutdown backup still goes everywhere.
$LiveBackupHoldCapSeconds = 300     # saving is resumed at the latest this long after the pause (file list or copy too slow)
$LiveBackupZipCapMinutes = 60       # a worker still zipping after this long is stopped
$LiveBackupQuietMinutes = 15        # no scheduled backup this close to the scheduled stop
$LiveBackupLockedRetryHours = 24    # Bedrock kept its files locked: scheduled backups are tried again after this long
$LiveBackupLockFile = Join-Path $AppDir 'live-backup-locked.txt'   # time of the last "files locked" result (Bedrock)
$script:liveBackup = $null                     # the backup in progress (one at a time)
$script:liveBackupLast = $null                 # the last backup (or attempt); starts when the server becomes ready
$script:liveBackupRequested = $false           # __BACKUP_NOW__ waiting for its turn (e.g. while a map snapshot runs)
$script:liveBackupSwallowUntil = [datetime]::MinValue
$script:liveBackupLockedAt = $null
$script:playedSinceBackup = $false             # someone joined since the last backup (set in Set-PlayerJoined)
$script:crashBackup = $null                    # the backup made after a crash in this session (New-Backup result)

# Is a scheduled backup due? No side effects. $busy: another save pause (map, user hold) or Windows shutting down.
function Test-LiveBackupDue([int]$hours, $last, [bool]$played, [string]$statusName, [bool]$shutdown, [bool]$busy, $scheduledAt, [datetime]$now) {
  if ($hours -le 0 -or $statusName -ne 'running' -or $shutdown -or $busy -or -not $played -or $null -eq $last) { return $false }
  $age = ($now - [datetime]$last).TotalHours
  if ($age -ge 0 -and $age -lt $hours) { return $false }   # a clock that moved backwards makes it due
  if ($null -ne $scheduledAt) {
    $left = ([datetime]$scheduledAt - $now).TotalMinutes
    if ($left -ge 0 -and $left -lt $LiveBackupQuietMinutes) { return $false }
  }
  return $true
}

function New-LiveBackupStatus { [ordered]@{ State = $null; Next = $null; Last = $null; LastOk = $null; LastMessage = $null; Locked = $false } }

# status.json LiveBackup: State $null | 'holding' (saving paused, files being copied) | 'zipping'; written only on a change.
function Set-LiveBackupState($state) {
  if (-not $status) { return }
  if ($null -eq $status.LiveBackup) { $status.LiveBackup = New-LiveBackupStatus }
  if ([string]$status.LiveBackup.State -ceq [string]$state) { return }
  $status.LiveBackup.State = $state
  try { Write-Status $status } catch { }
}

function Set-LiveBackupResult([bool]$ok, $message) {
  if (-not $status) { return }
  if ($null -eq $status.LiveBackup) { $status.LiveBackup = New-LiveBackupStatus }
  $l = $status.LiveBackup
  $l.State = $null; $l.Last = (Get-Date).ToString('s'); $l.LastOk = $ok; $l.LastMessage = $message
  $l.Locked = $null -ne $script:liveBackupLockedAt
  try { Write-Status $status } catch { }
}

# Next scheduled backup for the panel ($null: off, not running, or due as soon as someone plays).
function Update-LiveBackupNext([datetime]$now) {
  if (-not $status -or $null -eq $status.LiveBackup) { return }
  $next = $null
  $hours = [int]$script:settings.RunningBackupHours
  if ($hours -gt 0 -and $null -ne $script:liveBackupLast -and [string]$status.Status -eq 'running' -and $null -eq $script:liveBackupLockedAt) {
    $at = ([datetime]$script:liveBackupLast).AddHours($hours)
    if ($at -gt $now -or $script:playedSinceBackup) { $next = $at.ToString('s') }
  }
  if ([string]$status.LiveBackup.Next -cne [string]$next) { $status.LiveBackup.Next = $next; try { Write-Status $status } catch { } }
}

function Get-LiveBackupLockedText { Get-LocalizedText 'Bu sunucu sürümü dosyaları kilitli tutuyor; çalışırken yedek alınamıyor, yedek kapanışta alınır.' 'This server version keeps the world files locked; backups while running are not possible, the backup is made at shutdown.' }

# A Bedrock "files locked" result within the last 24 hours (also from an earlier session) stops the scheduled attempts.
function Read-LiveBackupLock([datetime]$now) {
  $script:liveBackupLockedAt = $null
  try {
    if (-not [IO.File]::Exists($LiveBackupLockFile)) { return }
    $t = ConvertFrom-StatsTime ([IO.File]::ReadAllText($LiveBackupLockFile).Trim())
    if ($t -and $t -le $now -and ($now - $t).TotalHours -lt $LiveBackupLockedRetryHours) { $script:liveBackupLockedAt = $t }
  } catch { }
}

# Starts the worker (hidden, below-normal priority); returns the process. Tests replace it.
function Start-LiveBackupProcess([string]$manifest) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $LiveBackupScript + '" -ManifestPath "' + $manifest + '"'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  $w = [System.Diagnostics.Process]::Start($psi)
  try { $w.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
  return $w
}

function Read-LiveBackupJson([string]$path) {
  try { if ([IO.File]::Exists($path)) { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))) } } catch { }
  return $null
}

# The panel's "Back up now" (__BACKUP_NOW__): refused while stopping, before the server is ready, while one runs or while the user
# holds saving; otherwise it starts as soon as no map snapshot runs (no interval, no "someone played" rule).
function Request-LiveBackup([datetime]$now) {
  $why = $null
  if ($shutdown) { $why = Get-LocalizedText 'sunucu kapanıyor' 'the server is shutting down' }
  elseif ([string]$status.Status -ne 'running') { $why = Get-LocalizedText 'sunucu henüz hazır değil' 'the server is not ready yet' }
  elseif ($script:liveBackup -or $script:liveBackupRequested) { $why = Get-LocalizedText 'bir yedek zaten alınıyor' 'a backup is already being made' }
  elseif ($script:userSaveHold) { $why = Get-LocalizedText 'kayıt konsoldan durdurulmuş (save hold / save-off)' 'saving was paused on the console (save hold / save-off)' }
  if ($why) { Write-Log ((Get-LocalizedText 'Şimdi yedek alınamadı: ' 'Could not back up now: ') + $why); return }
  $script:liveBackupRequested = $true
}

# Starts a backup while running: the free space check, the staging folder, then the save pause.
function Start-LiveBackup([bool]$manual, [datetime]$now) {
  $script:liveBackupRequested = $false
  $script:liveBackupLast = $now
  $world = [string]$status.World
  $mode = 'bedrock'
  $bytes = [long]0
  if ($script:javaMode) { $mode = 'java'; $bytes = Get-FolderBytes $WorldsDir }
  elseif ($world) { $bytes = Get-FolderBytes (Join-Path $WorldsDir $world) }
  $reason = $null
  if (-not $script:javaMode -and -not $world) { $reason = Get-LocalizedText 'dünya adı bilinmiyor' 'the world name is not known' }
  if (-not $reason) { $reason = Get-LiveBackupSpaceProblem $bytes $BackupStagingDir }
  $id = $now.ToString('yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6)
  $dir = Join-Path $BackupStagingDir $id
  if (-not $reason) { try { [void][IO.Directory]::CreateDirectory($dir) } catch { $reason = $_.Exception.Message } }
  if ($reason) {
    Write-Log ((Get-LocalizedText 'WARNING: çalışırken yedek alınamadı (kayıt sürdürüldü): {0}' 'WARNING: the backup while running failed (saving was resumed): {0}') -f $reason)
    Set-LiveBackupResult $false $reason
    return
  }
  $b = @{ Id = $id; Mode = $mode; World = $world; Dir = $dir; Manual = $manual; Start = $now; HoldSent = $null; ResumeSent = $null; Stage = 'hold'
          NextQuery = $now.AddMilliseconds($MinimapQueryFirstMs); Queries = 0; Ready = $false; List = $null; OffAck = $false; Flushed = $false
          FlushFailed = $false; Worker = $null; ZipStart = $null }
  $script:liveBackup = $b
  Write-Log (Get-LocalizedText 'Çalışırken yedek başlıyor.' 'Starting a backup while the server runs.')
  Set-LiveBackupState 'holding'
  try {
    if ($script:javaMode) { $b.Stage = 'off'; Send-ServerInputRaw $LiveBackupJava.Off }
    else { Send-ServerInputRaw $MinimapBds.Hold }
    $b.HoldSent = $now
  } catch { Stop-LiveBackup ((Get-LocalizedText 'kayıt duraklatılamadı: ' 'could not pause saving: ') + $_.Exception.Message) $now }
}

# Resumes saving once ('save resume' / 'save-on'); nothing if the pause was never sent or the server program has ended.
function Resume-LiveBackupSaving($b, [datetime]$now) {
  if (-not $b.HoldSent -or $b.ResumeSent) { return }
  $b.ResumeSent = $now
  $script:liveBackupSwallowUntil = $now.AddSeconds($MinimapSwallowSeconds)
  if ($p -and $p.HasExited) { return }
  $command = $MinimapBds.Resume
  if ($b.Mode -ceq 'java') { $command = $LiveBackupJava.On }
  try { Send-ServerInputRaw $command }
  catch { Write-Log ((Get-LocalizedText 'WARNING: çalışırken yedek için kayıt sürdürülemedi: ' 'WARNING: could not resume saving after the backup while running: ') + $_.Exception.Message) }
}

# Ends the backup in progress early: resume (once), then a worker still copying or zipping is stopped (the shutdown or crash backup
# replaces it) and the staging folder removed. $reason is logged as a warning.
function Stop-LiveBackup([string]$reason, [datetime]$now = (Get-Date)) {
  $b = $script:liveBackup
  if (-not $b) { return }
  $script:liveBackup = $null
  try { Resume-LiveBackupSaving $b $now }
  finally {
    if ($b.Worker) {
      try { if (-not $b.Worker.HasExited) { $b.Worker.Kill(); [void]$b.Worker.WaitForExit(5000) } } catch { }
      try { $b.Worker.Dispose() } catch { }
    }
    Remove-Item -LiteralPath $b.Dir -Recurse -Force -ErrorAction SilentlyContinue
    if (-not $reason) { $reason = Get-LocalizedText 'durduruldu' 'stopped' }
    Write-Log ((Get-LocalizedText 'WARNING: çalışırken yedek alınamadı (kayıt sürdürüldü): {0}' 'WARNING: the backup while running failed (saving was resumed): {0}') -f $reason)
    Set-LiveBackupResult $false $reason
  }
}

# The files can be copied: manifest.json for the worker, then the worker.
function Start-LiveBackupCopy($b, [datetime]$now) {
  try {
    $files = New-Object 'System.Collections.Generic.List[object]'
    if ($b.Mode -ceq 'bedrock') { foreach ($f in $b.List.Files) { $files.Add([ordered]@{ Name = [string]$f.Name; Length = [long]$f.Length }) } }
    $manifest = [ordered]@{ Id = $b.Id; Edition = $Edition; Mode = $b.Mode; World = $b.World; SpareBytes = [long]$LiveBackupSpareBytes }
    $manifest['Files'] = [object[]]$files.ToArray()
    $path = Join-Path $b.Dir 'manifest.json'
    Write-FileAtomic $path (ConvertTo-Json -InputObject $manifest -Depth 4)
    $b.Worker = Start-LiveBackupProcess $path
    $b.Stage = 'copying'
  } catch { Stop-LiveBackup ((Get-LocalizedText 'kopyalama başlatılamadı: ' 'could not start the copy: ') + $_.Exception.Message) $now }
}

# The worker has finished zipping: result.json, the log lines, the staging folder removed.
function Complete-LiveBackup($b, [datetime]$now) {
  $script:liveBackup = $null
  $code = $null
  try { $code = $b.Worker.ExitCode } catch { }
  try { $b.Worker.Dispose() } catch { }
  $r = Read-LiveBackupJson (Join-Path $b.Dir 'result.json')
  Remove-Item -LiteralPath $b.Dir -Recurse -Force -ErrorAction SilentlyContinue
  if ($r -and $r.Ok -eq $true -and $code -eq 0) {
    $seconds = 0
    if ($b.HoldSent -and $b.ResumeSent) { $seconds = [math]::Round(($b.ResumeSent - $b.HoldSent).TotalSeconds, 1) }
    Write-Log ((Get-LocalizedText 'Çalışırken yedek alındı: {0} ({1} MB); kayıt {2} sn bekletildi.' 'Backup made while running: {0} ({1} MB); saving was paused for {2} s.') -f [string]$r.Path, $r.MB, $seconds)
    foreach ($s in @($r.Deleted)) { if ($s) { Write-Log ((Get-LocalizedText 'Eski yedek silindi: ' 'Old backup deleted: ') + $s) } }
    $script:playedSinceBackup = $playerDetails.Count -gt 0
    if ($b.Mode -ceq 'bedrock' -and $null -ne $script:liveBackupLockedAt) { $script:liveBackupLockedAt = $null; Remove-Item -LiteralPath $LiveBackupLockFile -Force -ErrorAction SilentlyContinue }
    Set-LiveBackupResult $true $null
    return
  }
  $message = $null
  if ($r -and $r.Message) { $message = [string]$r.Message } else { $message = (Get-LocalizedText 'yedekleme işlemi bitmedi (çıkış kodu {0})' 'the backup process did not finish (exit code {0})') -f $code }
  Write-Log ((Get-LocalizedText 'WARNING: çalışırken yedek alınamadı (kayıt sürdürüldü): {0}' 'WARNING: the backup while running failed (saving was resumed): {0}') -f $message)
  Set-LiveBackupResult $false $message
}

# Called on every loop round while a backup is in progress.
function Step-LiveBackup([datetime]$now) {
  $b = $script:liveBackup
  if (-not $b) { return }
  if ($b.Stage -ne 'zipping' -and ($now - $b.Start).TotalSeconds -ge $LiveBackupHoldCapSeconds) {
    Stop-LiveBackup ((Get-LocalizedText 'dosyalar {0} saniyede kopyalanamadı' 'the files could not be copied within {0} seconds') -f $LiveBackupHoldCapSeconds) $now
    return
  }
  switch ($b.Stage) {
    'hold' {
      if ($null -ne $b.List) {
        if ($b.List.Files.Count -eq 0) { Stop-LiveBackup (Get-LocalizedText 'listede dosya yok' 'the list has no files') $now }
        else { Start-LiveBackupCopy $b $now }
        return
      }
      if ($now -ge $b.NextQuery) {
        $b.NextQuery = $now.AddMilliseconds($MinimapQueryEveryMs)
        $b.Queries++
        try { Send-ServerInputRaw $MinimapBds.Query }
        catch { Stop-LiveBackup ((Get-LocalizedText 'save query gönderilemedi: ' 'could not send save query: ') + $_.Exception.Message) $now }
      }
    }
    'off' {
      if ($b.OffAck) {
        try { $b.Stage = 'flush'; Send-ServerInputRaw $LiveBackupJava.Flush }
        catch { Stop-LiveBackup ((Get-LocalizedText 'save-all gönderilemedi: ' 'could not send save-all: ') + $_.Exception.Message) $now }
      }
    }
    'flush' {
      if ($b.FlushFailed) { Stop-LiveBackup (Get-LocalizedText 'sunucu dünyayı kaydedemedi' 'the server could not save the world') $now }
      elseif ($b.Flushed) { Start-LiveBackupCopy $b $now }
    }
    'copying' {
      $exited = $b.Worker.HasExited
      $c = Read-LiveBackupJson (Join-Path $b.Dir 'copied.json')
      if ($c) {
        Resume-LiveBackupSaving $b $now
        if ($c.Ok -eq $true) { $b.Stage = 'zipping'; $b.ZipStart = $now; Set-LiveBackupState 'zipping'; return }
        $reason = [string]$c.Message
        if ($c.Locked -eq $true -and $b.Mode -ceq 'bedrock') {
          $script:liveBackupLockedAt = $now
          try { [IO.File]::WriteAllText($LiveBackupLockFile, $now.ToString('s')) } catch { }
          $reason = Get-LiveBackupLockedText
        }
        if (-not $reason) { $reason = Get-LocalizedText 'dosyalar kopyalanamadı' 'could not copy the files' }
        Stop-LiveBackup $reason $now
      } elseif ($exited) {
        $code = $null
        try { $code = $b.Worker.ExitCode } catch { }
        Stop-LiveBackup ((Get-LocalizedText 'kopyalama işlemi bitti ama dosyaları kopyalamadı (çıkış kodu {0})' 'the copy process ended without copying the files (exit code {0})') -f $code) $now
      }
    }
    'zipping' {
      if ($b.Worker.HasExited) { Complete-LiveBackup $b $now }
      elseif (($now - $b.ZipStart).TotalMinutes -ge $LiveBackupZipCapMinutes) { Stop-LiveBackup ((Get-LocalizedText 'yedek {0} dakikada sıkıştırılamadı' 'the backup could not be zipped within {0} minutes') -f $LiveBackupZipCapMinutes) $now }
    }
  }
}

# If a server output line belongs to the backup's save exchange, takes it and returns $true (such lines are not logged).
function Receive-LiveBackupLine([string]$s) {
  $b = $script:liveBackup
  if (-not $b -and $script:minimap) { return $false }   # a map snapshot started right after a backup: its answers are its own
  if ($script:javaMode) {
    if (-not $b -and (Get-Date) -gt $script:liveBackupSwallowUntil) { return $false }
    $k = Get-JavaSaveAnswer $s
    if (-not $k) { return $false }
    if (-not $b) { return $true }   # 'save-on' answered shortly after the resume
    if ($k -ceq 'OffAck' -and $b.Stage -eq 'off') { $b.OffAck = $true }
    elseif ($k -ceq 'FlushAck' -and $b.Stage -eq 'flush') { $b.Flushed = $true }
    elseif ($k -ceq 'Failed' -and $b.Stage -eq 'flush') { $b.FlushFailed = $true }
    return $true
  }
  if (-not $b) {
    if ((Get-Date) -gt $script:liveBackupSwallowUntil) { return $false }
    if ((Test-BdsText $s $MinimapBds.Resumed) -or (Test-BdsText $s $MinimapBds.NotReady) -or (Test-BdsText $s $MinimapBds.Ready)) { return $true }
    if ($s.Contains('/db/') -and $null -ne (ConvertFrom-SaveQueryList $s '' -AllFiles)) { return $true }
    return $false
  }
  if ((Test-BdsText $s $MinimapBds.HoldAck) -or (Test-BdsText $s $MinimapBds.Already) -or (Test-BdsText $s $MinimapBds.NotReady) -or (Test-BdsText $s $MinimapBds.Resumed)) { return $true }
  foreach ($t in @($MinimapBds.Ready)) {
    $i = $s.IndexOf([string]$t, [StringComparison]::OrdinalIgnoreCase)
    if ($i -ge 0) {
      $b.Ready = $true
      $rest = $s.Substring($i + ([string]$t).Length).TrimStart('.', ' ', ':')
      if ($rest -and $null -eq $b.List) { $b.List = ConvertFrom-SaveQueryList $rest $b.World -AllFiles }
      return $true
    }
  }
  if ($b.Ready -or $s.Contains('/db/')) {
    $list = ConvertFrom-SaveQueryList $s $b.World -AllFiles
    if ($null -ne $list) {
      if ($null -eq $b.List) { $b.List = $list }   # a later answer (a query that crossed the list) is only swallowed
      return $true
    }
  }
  return $false
}

# Main loop, while the server program runs: drives the backup in progress, or starts one that is due or was asked for.
function Invoke-LiveBackupCheck([datetime]$now) {
  if ($script:liveBackup) { Step-LiveBackup $now; return }
  Update-LiveBackupNext $now
  $busy = [bool]($script:minimap -or $script:userSaveHold -or (Test-SessionEnding))
  if ($script:liveBackupRequested) {
    if ($shutdown -or [string]$status.Status -ne 'running') { $script:liveBackupRequested = $false }
    elseif (-not $busy) { Start-LiveBackup $true $now }
    return
  }
  if ($null -ne $script:liveBackupLockedAt -and -not $script:javaMode) {
    if (($now - $script:liveBackupLockedAt).TotalHours -lt $LiveBackupLockedRetryHours -and $now -ge $script:liveBackupLockedAt) { return }
    $script:liveBackupLockedAt = $null
  }
  if (Test-LiveBackupDue ([int]$script:settings.RunningBackupHours) $script:liveBackupLast $script:playedSinceBackup ([string]$status.Status) ([bool]$shutdown) $busy $script:scheduledStopAt $now) {
    Start-LiveBackup $false $now
  }
}

# After a crash (the server program is gone, nothing reads its output now): the world of an instance that had been ready is backed
# up on the host thread. It counts toward the newest 3 running/crash backups, so good stop backups are not pushed out.
function Invoke-CrashBackup {
  try {
    $made = New-Backup -Kind crash
    $script:crashBackup = $made
    $script:playedSinceBackup = $false
    Write-Log ((Get-LocalizedText 'Çökme sonrası yedek alındı: {0} ({1} MB).' 'Backup made after the crash: {0} ({1} MB).') -f $made.Path, $made.MB)
    foreach ($s in $made.Deleted) { Write-Log ((Get-LocalizedText 'Eski yedek silindi: ' 'Old backup deleted: ') + $s) }
  } catch { Write-Log ((Get-LocalizedText 'WARNING: çökme sonrası yedek alınamadı: ' 'WARNING: could not make the backup after the crash: ') + $_.Exception.Message) }
}

# Texts sent to the game are inside JSON: ConvertTo-JsonEscaped (common.ps1) escapes non-ASCII characters as \uXXXX.
function Send-Announcement([string]$text) {
  if ($script:javaMode) {
    # Java: colour from the leading legacy code (red for the last seconds, otherwise yellow); the codes themselves are removed.
    $color = 'yellow'
    if ($text.StartsWith([string][char]0xA7 + 'c')) { $color = 'red' }
    $c = Get-JavaTellrawCommand '@a' $text $color
    if ($c) { Send-ServerInput $c }
    return
  }
  Send-ServerInput ('tellraw @a {"rawtext":[{"text":"' + (ConvertTo-JsonEscaped $text) + '"}]}')
}

# --- Welcome message ---
# Gets the player name from a "Player Spawned: <name> xuid: ..." line (the name can contain spaces); $null if not such a line.
function Get-SpawnedPlayer([string]$s) {
  if ($s -match 'Player Spawned:\s*(.+?),?\s+xuid:') { return $Matches[1].Trim() }
  return $null
}

# tellraw command for that player only; $null if the message is off or the name cannot be used in the command.
function Get-WelcomeCommand([string]$name, [int]$count, $settings) {
  if (-not $settings -or -not $settings.WelcomeEnabled) { return $null }
  if ([string]::IsNullOrWhiteSpace($name) -or $name.IndexOfAny([char[]]@([char]34, [char]92, [char]13, [char]10)) -ge 0) { return $null }
  $template = [string]$settings.WelcomeText
  # The default text (either language) is sent in the current language; the user's own text as is.
  if (-not $template -or $template -ceq $DefaultWelcome -or $template -ceq $DefaultWelcomeEn) { $template = Get-DefaultWelcome }
  $text = $template.Replace('{ad}', $name).Replace('{sayi}', [string]$count)
  return ('tellraw "' + $name + '" {"rawtext":[{"text":"' + (ConvertTo-JsonEscaped ('§e' + $text)) + '"}]}')
}

function Send-Welcome([string]$name) {
  if (-not $name -or $script:matched.Contains($name)) { return }   # once per session
  $count = $playerDetails.Count
  if (-not $playerDetails.Contains($name)) { $count++ }
  if ($script:javaMode) { $command = Get-JavaWelcomeCommand $name $count $script:settings }
  else { $command = Get-WelcomeCommand $name $count $script:settings }
  if (-not $command) { return }
  try {
    Send-ServerInputRaw $command   # the JSON is not logged
    [void]$script:matched.Add($name)
    Write-Log ((Get-LocalizedText 'Hoş geldin mesajı gönderildi: ' 'Welcome message sent: ') + $name)
  } catch { Write-Log ((Get-LocalizedText 'WARNING: hoş geldin mesajı gönderilemedi: ' 'WARNING: could not send the welcome message: ') + $_.Exception.Message) }
}

# --- Phone access ---
# While on, the panel must keep running (phones connect to it). If the panel is not running (e.g. closed by hand) it is started in the background.
function Start-Panel {
  try {
    if (Test-PanelRunning) { return }
    if (-not (Test-Path -LiteralPath $PanelExe)) { Write-Log (Get-LocalizedText 'WARNING: telefondan erişim açık ama panel programı bulunamadı.' 'WARNING: phone access is on but the panel program was not found.'); return }
    # Start-Process -WorkingDirectory treats the path as a wildcard (fails if the folder name has [ ]); ProcessStartInfo takes
    # the path as is. UseShellExecute: starts separately like Start-Process and inherits none of this process's handles.
    $psi = New-Object System.Diagnostics.ProcessStartInfo($PanelExe)
    $psi.Arguments = '--no-browser'
    $psi.WorkingDirectory = $AppDir
    $psi.UseShellExecute = $true
    $panel = [System.Diagnostics.Process]::Start($psi)
    if ($panel) { $panel.Dispose() }
    Write-Log (Get-LocalizedText 'Telefondan erişim açık: panel arka planda başlatıldı.' 'Phone access is on: the panel was started in the background.')
  } catch { Write-Log ((Get-LocalizedText 'WARNING: panel başlatılamadı: ' 'WARNING: could not start the panel: ') + $_.Exception.Message) }
}

# --- Online play (playit.gg) ---
# playitd runs only while the server is ready ("Server started.") and InternetEnabled is on; it is stopped before 'stop'
# is sent to the server. Everything here is error-isolated: a problem on the internet side becomes Internet.Status 'error' and a log
# line; it never affects the server, the shutdown, the backup or the restoring of the power settings.
# The server never reads the secret key: playitd only gets the path of the file. HTTPS work is done only in the
# internet.ps1 -Operation Tunnel subprocess; the main loop only does time-limited IPC (at most ~4 s).

function New-InternetStatus { [ordered]@{ Status = 'off'; Address = $null; Port = $InternetPort; Message = $null; WebsiteLink = $null } }

# Updates the Internet record in status.json; writes the file only if a value changed.
function Set-InternetStatus([string]$statusName, $address = $null, $message = $null, $website = $null) {
  try {
    if (-not $status) { return }
    $i = $status.Internet
    if ($null -eq $i) { $i = New-InternetStatus; $status.Internet = $i }
    if ([string]$i.Status -ceq $statusName -and [string]$i.Address -ceq [string]$address -and [string]$i.Message -ceq [string]$message -and [string]$i.WebsiteLink -ceq [string]$website) { return }
    $i.Status = $statusName
    $i.Address = $address
    $i.Message = $message
    $i.WebsiteLink = $website
    Write-Status $status
  } catch { Write-Log ((Get-LocalizedText 'WARNING: status.json yazılamadı: ' 'WARNING: could not write status.json: ') + $_.Exception.Message) }
}

# Can playitd be started? $null if so, otherwise the reason to show the user.
function Get-InternetBlocker {
  if (-not $script:internetLoaded) { return (Get-LocalizedText 'İnternetten katılım bileşeni (internet.ps1) yüklenemedi; uygulamayı yeniden kurun.' 'The online play component (internet.ps1) could not be loaded; reinstall the app.') }
  if (-not (Test-Path -LiteralPath $PlayitExe) -or -not (Test-Path -LiteralPath $PlayitToml)) { return (Get-InternetText 'setup') }
  # The panel checks too; server.properties is checked again here (in case it changed since): the server is not opened to
  # the internet while the allowlist is off.
  if ((Read-ServerProperty 'allow-list') -cne 'true') { return (Get-LocalizedText "İnternetten katılım için önce 'İzinli oyuncular' listesini açın ve en az bir oyuncu ekleyin." "To use online play, first turn on the allowlist and add at least one player.") }
  return (Test-Transport)
}

# Windows helpers needed only in this process (C# 5, compiled once):
#  - MinecraftServerPanel.JobObject: Job Object that ties playitd to this process's lifetime (JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE).
#  - MinecraftServerPanel.SessionEnd: hidden window that is notified when Windows shuts down / the user signs out (on its own thread).
#    A process with a hidden console and user32 loaded does not get shutdown events through SetConsoleCtrlHandler; it gets the window
#    messages (WM_QUERYENDSESSION / WM_ENDSESSION). Then the power settings are restored first (milliseconds), and 'stop' is
#    sent to the server and it is given at most 8 s to stop. Does not touch PowerShell code (runs on another thread).
function Initialize-HelperTypes {
  if ('MinecraftServerPanel.SessionEnd' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
namespace MinecraftServerPanel {
  public static class JobObject {
    [StructLayout(LayoutKind.Sequential)]
    struct BasicLimits {
      public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags;
      public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit;
      public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct IoCounters { public ulong A, B, C, D, E, F; }
    [StructLayout(LayoutKind.Sequential)]
    struct ExtendedLimits {
      public BasicLimits Basic; public IoCounters Io; public UIntPtr ProcessMemoryLimit; public UIntPtr JobMemoryLimit;
      public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed;
    }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr j, int infoClass, ref ExtendedLimits info, uint size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr j, IntPtr process);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    // Attributes NULL: the handle is not inheritable; the server and tunnel subprocesses cannot inherit it and keep the job open. The handle
    // is deliberately never closed: when this process ends, Windows closes it and ends the processes in the job.
    public static IntPtr Create() {
      IntPtr j = CreateJobObject(IntPtr.Zero, null);
      if (j == IntPtr.Zero) throw new Win32Exception();
      ExtendedLimits g = new ExtendedLimits();
      g.Basic.LimitFlags = 0x2000;   // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
      if (!SetInformationJobObject(j, 9, ref g, (uint)Marshal.SizeOf(typeof(ExtendedLimits)))) {
        int e = Marshal.GetLastWin32Error();
        CloseHandle(j);
        throw new Win32Exception(e);
      }
      return j;
    }
    public static void Assign(IntPtr j, IntPtr process) {
      if (!AssignProcessToJobObject(j, process)) throw new Win32Exception();
    }
  }

  public static class SessionEnd {
    delegate IntPtr WindowProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASS {
      public uint style; public WindowProc lpfnWndProc; public int cbClsExtra; public int cbWndExtra;
      public IntPtr hInstance; public IntPtr hIcon; public IntPtr hCursor; public IntPtr hbrBackground;
      public string lpszMenuName; public string lpszClassName;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassW(ref WNDCLASS wc);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(uint exStyle, string className, string name, uint style, int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
    [DllImport("user32.dll")] static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern int GetMessageW(out MSG m, IntPtr h, uint first, uint last);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool ShutdownBlockReasonCreate(IntPtr h, string reason);
    [DllImport("user32.dll")] static extern bool ShutdownBlockReasonDestroy(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandleW(IntPtr name);
    [DllImport("kernel32.dll")] static extern bool SetProcessShutdownParameters(uint level, uint flags);
    [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid plan);
    [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid plan, ref Guid subgroup, ref Guid setting, uint value);

    static WindowProc wndProc;   // called from native code: the delegate must not be collected
    static readonly object sync = new object();
    static readonly List<string> events = new List<string>();
    static bool hasLid, hasPlan;
    static Guid lidPlan, lidSubgroup, lidSetting, previousPlan;
    static uint previousLidAc;
    static Process server;
    static Stream serverInput;
    static volatile bool ending;
    public static IntPtr Window;
    public static int WaitMs = 8000;
    public static string Reason = "Minecraft sunucusu kapatılıyor; dünya kaydediliyor.";

    public static bool Ending { get { return ending; } }
    public static string[] Events { get { lock (sync) { return events.ToArray(); } } }
    static void Event(string s) { lock (sync) { events.Add(s); } }

    // Creates the window on its own thread and handles its messages. At shutdown this process is notified before the
    // processes at the default level (the server included).
    public static bool Start(string className) {
      if (Window != IntPtr.Zero) return true;
      try { SetProcessShutdownParameters(0x3FF, 0); } catch { }
      ManualResetEvent ready = new ManualResetEvent(false);
      Thread t = new Thread(delegate() {
        try {
          wndProc = new WindowProc(HandleMessage);
          WNDCLASS wc = new WNDCLASS();
          wc.lpfnWndProc = wndProc;
          wc.hInstance = GetModuleHandleW(IntPtr.Zero);
          wc.lpszClassName = className;
          RegisterClassW(ref wc);
          Window = CreateWindowExW(0, className, "Minecraft Server Panel", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, wc.hInstance, IntPtr.Zero);
        } catch { Window = IntPtr.Zero; }
        ready.Set();
        if (Window == IntPtr.Zero) return;
        MSG m;
        while (GetMessageW(out m, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref m); DispatchMessageW(ref m); }
      });
      t.IsBackground = true;
      t.SetApartmentState(ApartmentState.STA);
      t.Start();
      ready.WaitOne(5000);
      return Window != IntPtr.Zero;
    }

    // Power settings to restore at shutdown: the lid action (none if lidAc < 0) and the previous plan (none if empty).
    public static void SavePowerState(Guid plan, Guid subgroup, Guid setting, long lidAc, string previous) {
      lock (sync) {
        lidPlan = plan; lidSubgroup = subgroup; lidSetting = setting;
        hasLid = lidAc >= 0 && lidAc <= uint.MaxValue;
        previousLidAc = hasLid ? (uint)lidAc : 0;
        Guid g;
        hasPlan = Guid.TryParse(previous, out g);
        previousPlan = g;
      }
    }

    public static void SetServer(Process p) {
      lock (sync) { server = p; serverInput = p.StandardInput.BaseStream; }
    }

    static IntPtr HandleMessage(IntPtr h, uint m, IntPtr w, IntPtr l) {
      try {
        if (m == 0x0011) {   // WM_QUERYENDSESSION: shutdown is not blocked; if it takes long, the reason is shown
          Event("query");
          try { ShutdownBlockReasonCreate(h, Reason); } catch { }
          return new IntPtr(1);
        }
        if (m == 0x0016) {   // WM_ENDSESSION
          if (w != IntPtr.Zero) StopServer(); else Event("cancel");
          try { ShutdownBlockReasonDestroy(h); } catch { }
          return IntPtr.Zero;
        }
      } catch { }
      return DefWindowProcW(h, m, w, l);
    }

    static void StopServer() {
      ending = true;
      Event("end");
      bool useLid, usePlan; Guid p, a, s, o; uint k; Process serverProcess; Stream g;
      lock (sync) { useLid = hasLid; usePlan = hasPlan; p = lidPlan; a = lidSubgroup; s = lidSetting; o = previousPlan; k = previousLidAc; serverProcess = server; g = serverInput; }
      if (useLid) { try { uint r = PowerWriteACValueIndex(IntPtr.Zero, ref p, ref a, ref s, k); Event(r == 0 ? "lid" : "lid-error " + r); } catch (Exception e) { Event("lid-error " + e.Message); } }
      if (usePlan) { try { uint r = PowerSetActiveScheme(IntPtr.Zero, ref o); Event(r == 0 ? "plan" : "plan-error " + r); } catch (Exception e) { Event("plan-error " + e.Message); } }
      if (!useLid && !usePlan) Event("power-none");
      if (serverProcess == null || g == null) { Event("server-none"); return; }
      try {
        if (serverProcess.HasExited) { Event("server-off"); return; }
        byte[] b = Encoding.UTF8.GetBytes("stop\n");
        g.Write(b, 0, b.Length);
        g.Flush();
        Event("stop");
        Event(serverProcess.WaitForExit(WaitMs) ? "server-stopped" : "server-not-stopped");
      } catch (Exception e) { Event("server-error " + e.Message); }
    }
  }
}
'@
}

# Starts the server program (bedrock_server.exe, or java.exe with Paper) with redirected input and output; returns the process.
# The crash restart (CrashRestartEnabled) calls it again for the same host session.
function Start-ServerProcess {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($ServerExe)
  $psi.WorkingDirectory = $ServerDir   # the server reads server.properties and worlds from its working directory
  # Java: memory from the JavaMemoryMB setting, Paper's recommended -XX flags from paper.json (others dropped), worlds in java\worlds.
  if ($script:javaMode) { $psi.Arguments = Join-ProcessArguments (Get-JavaArguments ([int]$script:settings.JavaMemoryMB) $script:paperInfo.Flags) }
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = $utf8
  $psi.StandardErrorEncoding = $utf8
  # .NET Framework opens the input stream with the console's input encoding and flushes it at once. If the console code page is 65001
  # (Windows' "Beta: UTF-8" setting or chcp 65001) this writes a UTF-8 BOM to the server's input and the first command
  # (e.g. "stop") is not recognized. UTF-8 without BOM is used during the start, then the old encoding is put back.
  $oldInputEncoding = $null
  try { $oldInputEncoding = [Console]::InputEncoding; [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { $oldInputEncoding = $null }
  try {
    return [System.Diagnostics.Process]::Start($psi)
  } finally {
    if ($null -ne $oldInputEncoding) { try { [Console]::InputEncoding = $oldInputEncoding } catch { } }
  }
}

# ---- Crash auto-restart (CrashRestartEnabled; off if missing) ----
# The server program stopped on its own (no stop request, Windows is not shutting down, the server did not print its own stop
# lines): the same host session starts it again after $CrashRestartDelaySeconds, at most $CrashRestartLimit times in
# $CrashRestartWindowMinutes minutes. A server that stops before its first start was ever ready is never restarted (a settings or
# world problem); a Task Manager kill counts as a crash (the Stop button is the way to stop it).
$script:serverSaidStop = $false        # the server printed its own stop lines (an op's /stop in the game, or the console 'stop')
$script:crashes = New-Object 'System.Collections.Generic.List[object]'   # { Time; ExitCode } of each crash in this session
$script:restartGaveUp = $false         # the limit was reached: not restarted again
$script:crashRestartGo = $false        # result of Invoke-CrashRestart: start the server again
$script:restartCancelledReady = $false # a stop request during the wait: the crashed instance had been ready (a backup is made)

# 'restart', 'limit', 'off', 'expected' or 'notready'. $crashTimes: the earlier crashes of this session (the current one not included).
function Get-CrashRestartVerdict([bool]$enabled, [bool]$stopRequested, [bool]$sessionEnding, [bool]$serverSaidStop, [bool]$wasReady, [bool]$isRestart, [object[]]$crashTimes, [datetime]$now) {
  if ($stopRequested -or $sessionEnding -or $serverSaidStop) { return 'expected' }
  if (-not $enabled) { return 'off' }
  if (-not $wasReady -and -not $isRestart) { return 'notready' }
  $recent = @(@($crashTimes) | Where-Object { $null -ne $_ -and ($now - [datetime]$_).TotalMinutes -lt $CrashRestartWindowMinutes -and [datetime]$_ -le $now }).Count
  if ($recent -ge $CrashRestartLimit) { return 'limit' }
  return 'restart'
}

# Does an output line say the server is stopping by itself? Bedrock: "Stopping server..." / "Quit correctly" (after the log prefix);
# Paper: "Stopping the server" / "Stopping server" right after "]: " (a chat line has "<name> " there, so chat cannot fake it).
function Test-ServerStopLine([string]$s) {
  if ($script:javaMode) { return [bool]($s -match '\]: Stopping (the )?server\s*$') }
  return [bool]($s -match '(^|\] )(Stopping server\.\.\.|Quit correctly)\s*$')
}

# After the server program ended: decides, and if it is a crash with the setting on, closes this run (map snapshot, online play,
# player sessions, per-process state), waits the delay (a stop request cancels) and sets $script:crashRestartGo.
function Invoke-CrashRestart {
  $script:crashRestartGo = $false
  $now = Get-Date
  $code = $null
  try { $code = $p.ExitCode } catch { }
  $wasReady = [bool]$status.Ready
  $times = @($script:crashes | ForEach-Object { ConvertFrom-StatsTime ([string]$_.Time) })
  $verdict = Get-CrashRestartVerdict ([bool]$script:settings.CrashRestartEnabled) ([bool]$shutdown) (Test-SessionEnding) $script:serverSaidStop $wasReady ($script:crashes.Count -gt 0) $times $now
  if ($verdict -ne 'restart' -and $verdict -ne 'limit') { return }
  $script:crashes.Add([pscustomobject]@{ Time = $now.ToString('s'); ExitCode = $code })
  if ($verdict -eq 'limit') {
    $script:restartGaveUp = $true
    $m = (Get-LocalizedText 'Sunucu {0} dakikada {1} kez yeniden başlatıldı ve yine kapandı; bir daha başlatılmadı.' 'The server was restarted {1} times in {0} minutes and stopped again; it was not restarted again.') -f $CrashRestartWindowMinutes, $CrashRestartLimit
    [void]$errors.Add($m)
    Write-Log ('WARNING: ' + $m)
    return
  }
  $n = @($times | Where-Object { $null -ne $_ -and ($now - $_).TotalMinutes -lt $CrashRestartWindowMinutes }).Count + 1
  Write-Log ('WARNING: ' + ((Get-LocalizedText 'Sunucu beklenmedik şekilde kapandı (çıkış kodu {0}); {1} saniye sonra yeniden başlatılıyor ({2}/{3}).' 'The server stopped unexpectedly (exit code {0}); restarting in {1} seconds ({2}/{3}).') -f $code, $CrashRestartDelaySeconds, $n, $CrashRestartLimit))
  # Close this run: the map snapshot ('save resume' is not needed, the server is gone), online play (the tunnel points at a dead
  # port; it starts again when the server is ready), connected players (their sessions end now) and the positions. A backup while
  # running in progress ends first (its worker is stopped; the crash backup below replaces it).
  if ($script:liveBackup) { try { Stop-LiveBackup (Get-LocalizedText 'sunucu kapandı' 'the server stopped') $now } catch { } }
  $script:liveBackupRequested = $false
  if ($script:minimap) { try { Stop-MinimapSnapshot (Get-LocalizedText 'sunucu kapandı' 'the server stopped') $now } catch { } }
  try { Stop-Internet } catch { }
  foreach ($name in @($playerDetails.Keys)) { try { Set-PlayerLeft $name 'crash' } catch { } }
  Remove-Item -LiteralPath $PositionsFile -Force -ErrorAction SilentlyContinue
  $script:listResult = $null
  $script:positionQueue.Clear()
  $script:positionResults.Clear()
  $script:positionBuffer = $null
  $script:positionDepth = 0
  $script:positionNextAt = [datetime]::MinValue
  $script:positionBlankUntil = [datetime]::MinValue
  $script:javaUuids = @{}
  $script:javaPositionData = @{}
  $script:userSaveHold = $false
  $script:serverSaidStop = $false
  $status.Status = 'restarting'
  $status.Ready = $null
  $status.ServerPid = $null
  $status.Restarts = $script:crashes.Count
  $status.LastCrash = [ordered]@{ Time = $now.ToString('s'); ExitCode = $code }
  try { Write-Status $status } catch { }
  # The world of an instance that had been ready is backed up before the wait (a stop request during the wait then makes no second backup).
  if ($wasReady) { Invoke-CrashBackup }
  # The wait: a stop request (the panel, the shortcut, Windows shutting down) cancels the restart; other commands are not sent.
  $until = $now.AddSeconds($CrashRestartDelaySeconds)
  while ((Get-Date) -lt $until) {
    if (Test-SessionEnding) { $script:restartCancelledReady = $wasReady; Write-Log (Get-LocalizedText 'Windows kapanıyor; sunucu yeniden başlatılmadı.' 'Windows is shutting down; the server was not restarted.'); return }
    foreach ($f in @(Get-ChildItem -LiteralPath $CommandsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.cmd.txt' } | Sort-Object Name)) {
      $content = $null
      try { $content = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) } catch { continue }
      Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
      foreach ($line in ($content -split "`r?`n")) {
        $line = $line.Trim()
        if (-not $line -or $line -eq '__POSITION__' -or $line -eq '__INTERNET_RETRY__' -or $line -eq '__BACKUP_NOW__') { continue }
        if ($line -like '__MINIMAP_SNAPSHOT__:*') { Start-MinimapSnapshot $line.Substring(21) (Get-Date); continue }   # refused: not running
        if ($line -like '__STOP__*' -or $line -match '^/?(stop|restart)\s*$') {
          $script:restartCancelledReady = $wasReady
          Write-Log (Get-LocalizedText 'Kapatma istendi; sunucu yeniden başlatılmadı.' 'A stop was requested; the server was not restarted.')
          return
        }
        Write-Log ((Get-LocalizedText 'Sunucu yeniden başlatılmayı bekliyor; komut gönderilmedi: ' 'The server is waiting to restart; command not sent: ') + $line)
      }
    }
    Start-Sleep -Milliseconds 200
  }
  $status.Status = 'starting'
  $script:crashRestartGo = $true
}

# Is Windows shutting down / the user signing out (did the hidden window get WM_ENDSESSION)?
function Test-SessionEnding {
  if (-not $script:sessionEnd) { return $false }
  try { return [bool][MinecraftServerPanel.SessionEnd]::Ending } catch { return $false }
}

function Get-PlayitStartInfo {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PlayitExe)
  # The secret key is in the file, not on the command line. The paths are file paths (they do not end with a backslash).
  $psi.Arguments = '--secret-path "' + $PlayitToml + '" --socket-path \\.\pipe\' + $PlayitPipeName + ' --log-path "' + $PlayitLogFile + '"'
  $psi.WorkingDirectory = $InternetDataDir
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardErrorEncoding = $utf8
  $psi.EnvironmentVariables['API_BASE'] = 'https://api.playit.gg'   # so that a .env in the working folder cannot change the address
  return $psi
}

function Start-PlayitProcess {
  $s = [System.Diagnostics.Process]::Start((Get-PlayitStartInfo))
  try { $s.StandardInput.Close() } catch { }
  # Tied to this process: if the management process ends unexpectedly (Task Manager, crash), Windows also stops playitd,
  # so the tunnel is not left open without an owner. Best effort: if it fails, playitd still runs (the next start cleans up the leftover).
  try {
    Initialize-HelperTypes
    if ($null -eq $script:jobObject) { $script:jobObject = [MinecraftServerPanel.JobObject]::Create() }
    [MinecraftServerPanel.JobObject]::Assign($script:jobObject, $s.Handle)
  } catch { Write-Log ((Get-LocalizedText 'WARNING: playit aracı yönetim sürecine bağlanamadı: ' 'WARNING: could not tie the playit agent to the management process: ') + $_.Exception.Message) }
  return $s
}

function Start-TunnelProcess {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $InternetScript + '" -Operation Tunnel'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  return [System.Diagnostics.Process]::Start($psi)
}

# Writes the lines of playitd's error output to the server log with the "[playit] " prefix (without waiting; waits briefly if asked).
function Read-PlayitStderr([int]$waitMs = 0) {
  try {
    $end = (Get-Date).AddMilliseconds($waitMs)
    while ($script:playitError) {
      $g = $script:playitError
      if (-not $g.IsCompleted) {
        $remaining = [int]($end - (Get-Date)).TotalMilliseconds
        if ($remaining -le 0 -or -not $g.Wait($remaining)) { return }
      }
      $s = $g.Result
      if ($null -eq $s) { $script:playitError = $null; return }
      if ($script:writer) { $script:writer.WriteLine('[playit] ' + $s) }
      $script:playitError = $script:playitStderr.ReadLineAsync()
    }
  } catch { $script:playitError = $null }
}

function Test-TunnelProcessRunning { return [bool]($script:tunnelProcess -and -not $script:tunnelProcess.HasExited) }

function Stop-TunnelProcess {
  $t = $script:tunnelProcess
  $script:tunnelProcess = $null
  $script:toVerifyTunnel = $null
  if (-not $t) { return }
  try { if (-not $t.HasExited) { $t.Kill(); [void]$t.WaitForExit(3000) } } catch { }
  try { $t.Dispose() } catch { }
}

# Stops playitd processes left over from this installation (e.g. from a crashed session); found by path.
function Clear-PlayitLeftovers {
  try {
    $n = 0
    if ($script:internetLoaded) { $n = Stop-PlayitLeftovers 5000 }
    else {
      $list = @(Get-PlayitProcesses)
      foreach ($s in $list) { try { $s.Kill(); [void]$s.WaitForExit(3000) } catch { } }
      $n = $list.Count
    }
    if ($n -gt 0) { Write-Log ((Get-LocalizedText 'Önceden kalan playit aracı kapatıldı ({0} süreç).' 'Closed a leftover playit agent ({0} process(es)).') -f $n) }
  } catch { Write-Log ((Get-LocalizedText 'WARNING: kalan playit aracı kapatılamadı: ' 'WARNING: could not close the leftover playit agent: ') + $_.Exception.Message) }
}

function ConvertTo-IsoTime($s) {
  if ([string]::IsNullOrEmpty([string]$s)) { return $null }
  $z = [datetime]::MinValue
  if ([datetime]::TryParseExact([string]$s, 's', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$z)) { return $z }
  return $null
}

function Get-TunnelSiteLink($inner, [bool]$always = $false) {
  if (-not $inner.WebsiteRequired -and -not $always) { return $null }
  $id = [string]$script:internetAgentId
  if (-not $id) { $id = [string]$inner.AgentId }
  $address = 'https://playit.gg/account/setup/new-tunnel'
  if ($id -match '^[0-9A-Fa-f-]{1,64}$') { $address += '?agent_id=' + $id }
  return $address
}

function Start-Internet {
  try {
    if ($script:playit) { return }
    $block = Get-InternetBlocker
    if ($block) {
      if ($status -and $status.Internet -and [string]$status.Internet.Message -cne $block) { Write-Log ((Get-LocalizedText 'İnternetten katılım başlatılamadı: ' 'Could not start online play: ') + $block) }
      Set-InternetStatus 'error' $null $block
      return
    }
    Clear-PlayitLeftovers
    if (Test-PlayitPipe) {
      # The pipe (per-user name) is still held by another playitd: a new one would exit with "Another instance is already running".
      $block = Get-LocalizedText "Başka bir kurulumdan kalan playit aracı çalışıyor; bilgisayarı yeniden başlatın ya da Görev Yöneticisi'nden playitd'yi kapatın." 'A playit agent left over from another installation is running; restart the computer or end playitd in Task Manager.'
      if ($status -and $status.Internet -and [string]$status.Internet.Message -cne $block) { Write-Log ((Get-LocalizedText 'İnternetten katılım başlatılamadı: ' 'Could not start online play: ') + $block) }
      Set-InternetStatus 'error' $null $block
      return
    }
    if (-not (Test-Path -LiteralPath $InternetLogsDir)) { New-Item -ItemType Directory -Path $InternetLogsDir -Force | Out-Null }
    Write-Log (Get-LocalizedText 'İnternetten katılım başlatılıyor (playit).' 'Starting online play (playit).')
    $s = Start-PlayitProcess
    $script:playit = $s
    $script:playitStart = Get-Date
    $script:playitLastIpc = $null
    $script:playitAgainTime = $null
    $script:internetLastPoll = Get-Date
    $script:playitStderr = $null
    $script:playitError = $null
    try { $script:playitStderr = $s.StandardError; $script:playitError = $script:playitStderr.ReadLineAsync() } catch { $script:playitStderr = $null; $script:playitError = $null }
    Set-InternetStatus 'connecting' $null (Get-LocalizedText "playit.gg'ye bağlanılıyor…" 'Connecting to playit.gg…')
  } catch {
    Write-Log ((Get-LocalizedText 'ERROR: internetten katılım başlatılamadı: ' 'ERROR: could not start online play: ') + $_.Exception.Message)
    Set-InternetStatus 'error' $null (Get-LocalizedText 'İnternetten katılım başlatılamadı. Ayrıntı sunucu logunda.' 'Could not start online play. See the server log for details.')
  }
}

# Stops playitd (IPC 'stop', wait at most 10 s, then kill) and stops the tunnel subprocess.
# Can be called more than once; never throws; at the end Internet.Status is 'off'.
function Stop-Internet {
  try { Stop-TunnelProcess } catch { }
  $s = $script:playit
  $script:playit = $null
  $script:playitAgainTime = $null
  if ($s) {
    try {
      if (-not $s.HasExited) {
        if ($script:internetLoaded) { [void](Invoke-PlayitIpc 'stop') }
        if (-not $s.WaitForExit(10000)) { try { $s.Kill() } catch { }; [void]$s.WaitForExit(5000) }
        Write-Log (Get-LocalizedText 'playit aracı kapatıldı.' 'playit agent stopped.')
      }
      Read-PlayitStderr 500
    } catch { Write-Log ((Get-LocalizedText 'WARNING: playit aracı kapatılırken sorun: ' 'WARNING: problem while stopping the playit agent: ') + $_.Exception.Message) }
    finally {
      $script:playitError = $null
      $script:playitStderr = $null
      try { $s.Dispose() } catch { }
    }
  }
  Clear-PlayitLeftovers   # a playitd that did not stop or was left over is found by path and stopped
  $script:lastAddress = $null
  Set-InternetStatus 'off'
}

# InternetEnabled changed (5-second settings refresh): start if turned on and the server is ready, stop if turned off.
function Sync-InternetSetting {
  try {
    if ($script:settings.InternetEnabled) {
      Write-Log (Get-LocalizedText 'İnternetten katılım açıldı.' 'Online play turned on.')
      $script:playitAgainCount = 0
      if ($status -and $status.Status -eq 'running' -and -not $shutdown) { Start-Internet }
    } else {
      Stop-Internet
      Write-Log (Get-LocalizedText 'İnternetten katılım kapatıldı.' 'Online play turned off.')
    }
  } catch { Write-Log ((Get-LocalizedText 'ERROR (internetten katılım): ' 'ERROR (online play): ') + $_.Exception.Message) }
}

# Handles a finished or too-long-running tunnel subprocess.
function Update-TunnelProcess([datetime]$now) {
  $t = $script:tunnelProcess
  if (-not $t) { return }
  if (-not $t.HasExited) {
    if ($script:tunnelStart -and ($now - $script:tunnelStart).TotalMinutes -ge 5) {
      Write-Log (Get-LocalizedText 'WARNING: tünel denetimi 5 dakikada bitmedi; durduruldu.' 'WARNING: the tunnel check did not finish within 5 minutes; it was stopped.')
      Stop-TunnelProcess
      Set-InternetStatus 'error' $null (Get-InternetText 'network')
    }
    return
  }
  $code = $null
  try { $code = $t.ExitCode } catch { }
  $script:tunnelProcess = $null
  try { $t.Dispose() } catch { }
  # If a tunnel found only by its target was checked: if the subprocess (which looks for a nethernet tunnel) did not save the same
  # id, that tunnel is not ours (e.g. created on the website with another type); it is not used again.
  $checked = $script:toVerifyTunnel
  $script:toVerifyTunnel = $null
  if ($checked) {
    $verified = $false
    if ($code -eq 0) { try { $verified = [string](Read-InternetState).TunnelId -ieq $checked } catch { } }
    if ($verified) { Write-Log (Get-LocalizedText 'Tünel doğrulandı.' 'Tunnel verified.') }
    else { [void]$script:rejectedTunnels.Add($checked); Write-Log (Get-LocalizedText 'WARNING: playit.gg hesabındaki tünel bu sunucuya uygun değil ya da doğrulanamadı; kullanılmayacak.' 'WARNING: the tunnel in the playit.gg account does not fit this server or could not be verified; it will not be used.') }
  }
  if ($code -eq 0) { Write-Log (Get-LocalizedText 'Tünel hazır; adres bekleniyor.' 'Tunnel ready; waiting for the address.'); return }
  # The subprocess writes its result to internet.json; an old record does not count as the result of this attempt.
  $inner = Read-InternetState
  $lastAttempt = ConvertTo-IsoTime $inner.LastAttempt
  $message = Get-LocalizedText 'Tünel hazırlanamadı; biraz sonra yeniden denenecek.' 'Could not set up the tunnel; will try again shortly.'
  if ($inner.RejectionMessage -and $lastAttempt -and $script:tunnelStart -and $lastAttempt -ge $script:tunnelStart.AddSeconds(-2)) { $message = [string]$inner.RejectionMessage }
  if ($code -eq 2) {
    Write-Log ((Get-LocalizedText 'Tünel oluşturulamadı: ' 'Could not create the tunnel: ') + $message)
    Set-InternetStatus 'error' $null $message (Get-TunnelSiteLink $inner)
  } else {
    Write-Log (((Get-LocalizedText 'WARNING: tünel hazırlanamadı (çıkış kodu {0}): ' 'WARNING: could not set up the tunnel (exit code {0}): ') -f $code) + $message)
    Set-InternetStatus 'error' $null $message
  }
}

# No tunnel: it is found or created by the internet.ps1 -Operation Tunnel subprocess (one at a time; at most once a
# minute; if playit.gg rejected, not retried for 30 minutes unless "Try again" is pressed).
function Test-TunnelNeeded($inner, [datetime]$now) {
  if (Test-TunnelProcessRunning) { Set-InternetStatus 'connecting' $null (Get-LocalizedText 'Tünel oluşturuluyor…' 'Creating the tunnel…'); return }
  $rejectedAt = ConvertTo-IsoTime $inner.Rejected
  if (-not $script:tunnelForce -and $rejectedAt -and $rejectedAt -le $now -and ($now - $rejectedAt).TotalMinutes -lt 30) {
    $message = Get-LocalizedText 'Tünel hazırlanamadı; biraz sonra yeniden denenecek.' 'Could not set up the tunnel; will try again shortly.'
    if ($inner.RejectionMessage) { $message = [string]$inner.RejectionMessage }
    Set-InternetStatus 'error' $null $message (Get-TunnelSiteLink $inner)
    return
  }
  if ($script:tunnelLastAttempt -and ($now - $script:tunnelLastAttempt).TotalSeconds -lt 60) {
    if ([string]$status.Internet.Status -ne 'error') { Set-InternetStatus 'connecting' $null (Get-LocalizedText 'Tünel hazırlanıyor…' 'Preparing the tunnel…') }
    return
  }
  $script:tunnelLastAttempt = $now
  $script:tunnelForce = $false
  $script:tunnelStart = $now
  $script:tunnelProcess = Start-TunnelProcess
  Write-Log (Get-LocalizedText 'Tünel denetleniyor (playit.gg).' 'Checking the tunnel (playit.gg).')
  Set-InternetStatus 'connecting' $null (Get-LocalizedText 'Tünel oluşturuluyor…' 'Creating the tunnel…')
}

# While playitd is 'running', reflects the tunnel state into status.json.
function Update-TunnelStatus($playitState, [datetime]$now) {
  # Safety: if any tunnel in the account points to the management panel, the panel would be open to the internet; playit is stopped.
  foreach ($x in @($playitState.Tunnels | Where-Object { $_ -and $_ -isnot [string] })) {
    if ([string]$x.destination -match ('(^|[^0-9])' + $PanelPort + '([^0-9]|$)')) {
      Write-Log (Get-LocalizedText 'WARNING: playit.gg hesabındaki bir tünel yönetim paneline yönlendiriyor; playit aracı durduruldu.' 'WARNING: a tunnel in the playit.gg account points to the management panel; the playit agent was stopped.')
      Stop-Internet
      Set-InternetStatus 'error' $null ((Get-LocalizedText "playit.gg hesabınızdaki bir tünel bu bilgisayarın yönetim paneline (bağlantı noktası {0}) yönlendiriyor; bu, paneli internete açar. Güvenlik için internetten katılım durduruldu. O tüneli playit.gg/account/tunnels sayfasından silin ya da düzeltin, sonra 'Yeniden dene'ye basın." "A tunnel in your playit.gg account points to this computer's management panel (port {0}), which would expose the panel to the internet. Online play was stopped for safety. Delete or fix that tunnel at playit.gg/account/tunnels, then press 'Try again'.") -f $PanelPort)
      return
    }
  }
  $port = Get-ServerPort
  $inner = Read-InternetState
  $t = Select-Tunnel $playitState.Tunnels $inner.TunnelId $port
  if ($t -and (-not $inner.TunnelId -or [string]$t.id -ine [string]$inner.TunnelId)) {
    # Found only by its target: its type (Bedrock Dedicated Server) is not verified yet; the tunnel subprocess checks it.
    $identity = [string]$t.id
    $b = Select-PendingTunnel $playitState.Pending $inner.TunnelId
    if ($b) { Set-InternetStatus 'connecting' $null ((Get-LocalizedText 'Tünel hazırlanıyor: ' 'Preparing the tunnel: ') + [string]$b.status_msg); return }
    if (-not $identity -or $script:rejectedTunnels.Contains($identity)) {
      Set-InternetStatus 'error' $null ((Get-LocalizedText "playit.gg'deki tünel bu sunucuya uygun değil ya da doğrulanamadı. " 'The tunnel on playit.gg does not fit this server or could not be verified. ') + (Get-InternetText 'site')) (Get-TunnelSiteLink $inner $true)
      return
    }
    if (-not (Test-TunnelProcessRunning) -and -not ($script:tunnelLastAttempt -and ($now - $script:tunnelLastAttempt).TotalSeconds -lt 60)) {
      # The 30-minute rejection wait does not apply here: a tunnel created correctly on the website should show up within seconds.
      $script:tunnelLastAttempt = $now
      $script:tunnelForce = $false
      $script:tunnelStart = $now
      $script:tunnelProcess = Start-TunnelProcess
      $script:toVerifyTunnel = $identity
      Write-Log (Get-LocalizedText 'Tünel türü denetleniyor (playit.gg).' 'Checking the tunnel type (playit.gg).')
    }
    Set-InternetStatus 'connecting' $null (Get-LocalizedText 'Tünel denetleniyor…' 'Checking the tunnel…')
    return
  }
  if ($t) {
    if ($t.is_disabled -eq $true) {
      $reason = [string]$t.disabled_reason
      if (-not $reason) { $reason = Get-LocalizedText 'neden bildirilmedi' 'no reason given' }
      Set-InternetStatus 'error' $null ((Get-LocalizedText 'playit.gg tüneli devre dışı: ' 'The playit.gg tunnel is disabled: ') + $reason)
      return
    }
    $address = Get-PlayerAddress $t.display_address
    if (-not $address) { Set-InternetStatus 'connecting' $null (Get-LocalizedText 'Tünel hazırlanıyor…' 'Preparing the tunnel…'); return }
    $script:tunnelForce = $false
    $message = Select-PlayitNotice $playitState.Warnings
    $target = [string]$t.destination
    if ($target -match ':(\d+)$' -and [int]$Matches[1] -ne $port) {
      $message = (Get-LocalizedText 'Tünelin yerel bağlantı noktası ({0}) sunucununkiyle ({1}) aynı değil; playit.gg''de tüneli düzenleyin.' 'The tunnel''s local port ({0}) does not match the server''s ({1}); edit the tunnel on playit.gg.') -f $Matches[1], $port
    }
    Set-InternetStatus 'on' $address $message
    if ($script:lastAddress -cne $address) {
      $script:lastAddress = $address
      Write-Log ((Get-LocalizedText 'İnternetten katılım açık: {0} (bağlantı noktası {1}).' 'Online play is on: {0} (port {1}).') -f $address, $InternetPort)
    }
    # Last address (the panel shows it while the server is off); not written while the tunnel subprocess writes internet.json.
    if ([string]$inner.LastAddress -cne $address -and -not (Test-TunnelProcessRunning)) {
      $inner.LastAddress = $address
      $inner.LastAddressTime = $now.ToString('s')
      try { Write-InternetState $inner } catch { Write-Log ((Get-LocalizedText 'WARNING: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
    }
    return
  }
  $b = Select-PendingTunnel $playitState.Pending $inner.TunnelId
  if ($b) { Set-InternetStatus 'connecting' $null ((Get-LocalizedText 'Tünel hazırlanıyor: ' 'Preparing the tunnel: ') + [string]$b.status_msg); return }
  Test-TunnelNeeded $inner $now
}

# Called from the main loop on every pass; does the real work at most every 5 seconds.
function Invoke-InternetPoll([bool]$force = $false) {
  try {
    Read-PlayitStderr
    $now = Get-Date
    if (-not $force -and ($now - $script:internetLastPoll).TotalSeconds -lt 5) { return }
    $script:internetLastPoll = $now
    if (-not $script:settings.InternetEnabled -or -not $status -or $status.Status -ne 'running' -or $shutdown) { return }
    if (-not $script:playit) {
      if ($script:playitAgainTime) {
        if ($now -ge $script:playitAgainTime) {
          $script:playitAgainTime = $null
          $script:playitAgainCount++
          Write-Log ((Get-LocalizedText 'playit aracı yeniden başlatılıyor ({0}/3).' 'Restarting the playit agent ({0}/3).') -f $script:playitAgainCount)
          Start-Internet
        }
      } elseif ([string]$status.Internet.Status -eq 'off') {
        Start-Internet
      }
      return
    }
    $s = $script:playit
    if ($s.HasExited) {
      # 'Unlink' first turns InternetEnabled off, then stops playitd: then this is an expected exit.
      Update-ManagementSettings
      if (-not $script:settings.InternetEnabled -or -not $script:playit) { return }
      Read-PlayitStderr 500
      $code = $null
      try { $code = $s.ExitCode } catch { }
      $script:playit = $null
      $script:playitError = $null
      $script:playitStderr = $null
      try { $s.Dispose() } catch { }
      Stop-TunnelProcess
      $message = (Get-LocalizedText 'playit aracı beklenmedik şekilde kapandı (çıkış kodu {0}).' 'The playit agent stopped unexpectedly (exit code {0}).') -f $code
      Write-Log ('WARNING: ' + $message)
      if ($script:playitAgainCount -lt 3) {
        $script:playitAgainTime = $now.AddSeconds(30)
        Write-Log (Get-LocalizedText 'playit aracı 30 saniye sonra yeniden başlatılacak.' 'The playit agent will be restarted in 30 seconds.')
      }
      $script:lastAddress = $null
      Set-InternetStatus 'error' $null $message
      return
    }
    Update-TunnelProcess $now
    $playitState = Get-PlayitState
    if ($null -eq $playitState) {
      $ref = $script:playitLastIpc
      if (-not $ref) { $ref = $script:playitStart }
      if ($ref -and ($now - $ref).TotalSeconds -ge 60) { Set-InternetStatus 'error' $null (Get-LocalizedText 'playit aracına bağlanılamadı.' 'Could not connect to the playit agent.') }
      return
    }
    $script:playitLastIpc = $now
    if ($playitState.AgentId) { $script:internetAgentId = [string]$playitState.AgentId }
    switch ([string]$playitState.Status) {
      'running' { Update-TunnelStatus $playitState $now }
      'disabled_over_limit' { Set-InternetStatus 'error' $null (Get-InternetText 'limit') }
      'error' { Set-InternetStatus 'error' $null (Get-LocalizedText "playit.gg'ye bağlanılamadı; playit aracı kendiliğinden yeniden deniyor. İnternet bağlantısını denetleyin." 'Could not connect to playit.gg; the playit agent keeps retrying on its own. Check your internet connection.') }
      'ipc_error' { Set-InternetStatus 'error' $null (Get-LocalizedText 'playit aracı beklenmedik bir yanıt verdi.' 'The playit agent gave an unexpected response.') }
      { $_ -eq 'has_invalid_secret' -or $_ -eq 'waiting_for_secret' } {
        # The key file exists but a key is awaited: the key was rejected or the agent was removed from the playit.gg account.
        $m = Get-InternetText 'invalid'
        Write-Log ('WARNING: ' + $m)
        Stop-Internet
        Set-InternetStatus 'error' $null $m
      }
      default { Set-InternetStatus 'connecting' $null (Get-LocalizedText "playit.gg'ye bağlanılıyor…" 'Connecting to playit.gg…') }
    }
  } catch {
    Write-Log ((Get-LocalizedText 'ERROR (internetten katılım): ' 'ERROR (online play): ') + $_.Exception.Message)
    Set-InternetStatus 'error' $null (Get-LocalizedText 'İnternetten katılımda beklenmedik bir sorun oluştu. Ayrıntı sunucu logunda.' 'Something unexpected went wrong with online play. See the server log for details.')
  }
}

# The panel's "Try again" request (__INTERNET_RETRY__): clears the waits and re-evaluates at once.
function Reset-InternetRetry {
  try {
    if (-not $script:settings.InternetEnabled -or -not $status -or $status.Status -ne 'running' -or $shutdown) { return }
    Write-Log (Get-LocalizedText 'İnternetten katılım yeniden deneniyor.' 'Retrying online play.')
    $script:tunnelForce = $true
    $script:tunnelLastAttempt = $null
    $script:rejectedTunnels.Clear()
    # The 30-minute rejection wait is cleared (so a temporary error does not start it again); not touched while the subprocess writes.
    if ($script:internetLoaded -and -not (Test-TunnelProcessRunning)) {
      $inner = Read-InternetState
      if ($inner.Rejected) {
        $inner.Rejected = $null
        try { Write-InternetState $inner } catch { Write-Log ((Get-LocalizedText 'WARNING: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
      }
    }
    if (-not $script:playit) {
      $script:playitAgainCount = 0
      $script:playitAgainTime = $null
      Start-Internet
      return
    }
    Invoke-InternetPoll $true
  } catch { Write-Log ((Get-LocalizedText 'ERROR (internetten katılım): ' 'ERROR (online play): ') + $_.Exception.Message) }
}

function Receive-ServerLine([string]$s) {
  if (Test-ServerStopLine $s) { $script:serverSaidStop = $true }   # not a crash when the program then ends (crash auto-restart)
  if ($script:javaMode) { Receive-JavaServerLine $s; return }
  if ($s -match 'Server started\.') {
    # If a shutdown was requested while loading: the status stays 'stopping', online play is not started.
    if ($shutdown) { Write-Log (Get-LocalizedText 'Sunucu hazır oldu ama kapanış sürüyor; internetten katılım başlatılmadı.' 'The server became ready, but it is shutting down; online play was not started.'); return }
    Set-ServerReady
    $ip = (Get-LocalIPs) -join ', '
    Write-Log ((Get-LocalizedText 'Sunucu hazır. Telefonlardan: Oyna > Arkadaşlar > LAN Oyunları; ya da Sunucular > Sunucu Ekle: ' 'Server ready. On phones: Play > Friends > LAN Games; or Servers > Add Server: ') + $ip + (Get-LocalizedText ', bağlantı noktası 19132.' ', port 19132.'))
    if ($script:settings.InternetEnabled) { Start-Internet }
  } elseif ($s -match 'Player connected:\s*(.+?),\s*xuid:\s*(\d*)') {
    Set-PlayerJoined $Matches[1] $Matches[2]
  } elseif ($s -match 'Player disconnected:\s*(.+?),\s*xuid') {
    Set-PlayerLeft $Matches[1]
  } elseif ($s -match 'Player Spawned:') {
    Send-Welcome (Get-SpawnedPlayer $s)
  } elseif ($s -match 'There are (\d+)/(\d+) players online') {
    $script:listResult = [int]$Matches[1]
  }
}

# The server is ready: status 'running', the idle time counts from now.
function Set-ServerReady {
  $status.Status = 'running'
  $status.Ready = (Get-Date).ToString('s')
  $script:idleSince = Get-Date
  # After an idle restart to update, nobody has been online since before it: the automatic shutdown keeps that time.
  if ($null -ne $script:carryIdleSince) {
    $script:idleSince = $script:carryIdleSince
    $script:carryIdleSince = $null
    Write-Log ((Get-LocalizedText 'Güncelleme için yeniden başlatıldı; boşta kalma süresi {0} saatinden sayılıyor.' 'Restarted for an update; idle time counts from {0}.') -f $script:idleSince.ToString('HH:mm'))
  }
  $script:updateCheckAt = (Get-Date).AddMinutes($UpdateCheckFirstMinutes)
  $script:liveBackupLast = Get-Date   # backups while running count their interval from here
  [void](Update-AutoShutdownFields)
  Write-Status $status
}

# Java (Paper) output line: ready, UUID, join, leave and list answers (java.ps1 Get-JavaLogEvent; chat cannot fake them).
function Receive-JavaServerLine([string]$s) {
  $e = Get-JavaLogEvent $s
  if (-not $e) { return }
  switch ($e.Kind) {
    'ready' {
      if ($shutdown) { Write-Log (Get-LocalizedText 'Sunucu hazır oldu ama kapanış sürüyor.' 'The server became ready, but it is shutting down.'); return }
      Set-ServerReady
      $port = Read-ServerProperty 'server-port'
      if (-not $port) { $port = [string]$JavaServerPort }
      $addresses = @(Get-LocalIPs | ForEach-Object { $_ + ':' + $port })
      Write-Log ((Get-LocalizedText 'Sunucu hazır. Java oyuncuları: Çok Oyunculu > Sunucu Ekle > adres: ' 'Server ready. Java players: Multiplayer > Add Server > address: ') + ($addresses -join ', '))
      if ($script:settings.JavaGeyserEnabled -and (Test-GeyserInstalled $JavaDir)) {
        Write-Log ((Get-LocalizedText 'Bedrock oyuncuları (telefon, tablet): Oyna > Sunucular > Sunucu Ekle > adres: {0}, bağlantı noktası {1}' 'Bedrock players (phones, tablets): Play > Servers > Add Server > address: {0}, port {1}') -f ((@(Get-LocalIPs) -join ', ')), $GeyserPort)
      }
    }
    'uuid' { $script:javaUuids[$e.Name] = $e.Uuid }
    'join' {
      if ($playerDetails.Contains($e.Name)) { return }   # the second line of the same join (Get-JavaLogEvent)
      $u = [string]$script:javaUuids[$e.Name]
      if (-not $u) { $u = [string](Read-JavaUserCache (Get-JavaUserCachePath $ServerDir))[$e.Name] }
      $script:javaUuids.Remove($e.Name)
      Set-PlayerJoined $e.Name $u
      Send-Welcome $e.Name
    }
    'leave' { if ($playerDetails.Contains($e.Name)) { Set-PlayerLeft $e.Name } }
    'list' { $script:listResult = [int]$e.Count }
  }
}

# Automatic = started because nobody was online for the set time. An automatic shutdown is cancelled if someone joins at the last moment;
# if a manual shutdown is requested meanwhile (ManualRequest), it is no longer cancelled.
# Scheduled = the scheduled nightly stop: not cancelled when someone joins (players online get the countdown).
function Start-ServerShutdown([bool]$forceCountdown, [bool]$automatic = $false, [bool]$scheduled = $false) {
  # A map snapshot or a backup while running in progress ends first: the resume goes out before the shutdown goes on (the
  # shutdown backup replaces a backup that was still being zipped).
  $script:liveBackupRequested = $false
  if ($script:liveBackup) { Stop-LiveBackup (Get-LocalizedText 'sunucu kapatılıyor' 'the server is shutting down') (Get-Date) }
  if ($script:minimap) { Stop-MinimapSnapshot (Get-LocalizedText 'sunucu kapatılıyor' 'the server is shutting down') (Get-Date) }
  $status.Status = 'stopping'
  Write-Status $status
  if (-not $automatic -and -not $scheduled) { Write-Log (Get-LocalizedText 'Kapatma isteği alındı.' 'Shutdown requested.') }
  $script:listResult = $null
  Send-ServerInput 'list'
  @{ Stage = 'list'; Time = Get-Date; ForceCountdown = $forceCountdown; Automatic = $automatic; Scheduled = $scheduled; ManualRequest = $false; Announced = New-Object 'System.Collections.Generic.HashSet[int]'; Forced = $false; End = $null; StopTime = $null; InternetStopped = $false }
}

function Stop-AutoShutdownCountdown($k) {
  Write-Log (Get-LocalizedText 'Otomatik kapanış iptal edildi: oyuncu bağlandı.' 'Automatic shutdown cancelled: a player joined.')
  $k.Stage = 'cancel'   # the main loop drops the shutdown
  $status.Status = 'running'
  $script:idleSince = $null
  [void](Update-AutoShutdownFields)
  Write-Status $status
}

function Step-ServerShutdown($k) {
  $now = Get-Date
  $cancellable = $k.Automatic -and -not $k.ManualRequest
  switch ($k.Stage) {
    'list' {
      if ($null -ne $script:listResult -or ($now - $k.Time).TotalSeconds -ge 5) {
        $n = $playerDetails.Count
        if ($null -ne $script:listResult) { $n = $script:listResult }
        Write-Log ((Get-LocalizedText 'Çevrimiçi oyuncu: ' 'Players online: ') + $n)
        if ($cancellable -and ($n -gt 0 -or $playerDetails.Count -gt 0)) {
          Stop-AutoShutdownCountdown $k
        } elseif ($n -gt 0 -or $k.ForceCountdown) {
          $k.Stage = 'countdown'
          $k.End = $now.AddSeconds(30)
          Write-Log (Get-LocalizedText '30 saniyelik geri sayım başladı; oyuncular uyarılıyor.' '30-second countdown started; warning the players.')
        } else { $k.Stage = 'stop' }
      }
    }
    'countdown' {
      $remaining = [int][math]::Ceiling(($k.End - $now).TotalSeconds)
      $new = @(30, 20, 10, 5, 4, 3, 2, 1 | Where-Object { $remaining -le $_ -and -not $k.Announced.Contains($_) })
      if ($new.Count -gt 0) {
        foreach ($t in $new) { [void]$k.Announced.Add($t) }
        $t = ($new | Measure-Object -Minimum).Minimum
        if ($t -ge 10) { Send-Announcement ((Get-LocalizedText '§e[Sunucu]§f {0} saniye sonra kapanacak. Dünya kaydedilecek.' '§e[Server]§f Shutting down in {0} seconds. The world will be saved.') -f $t) }
        else { Send-Announcement ((Get-LocalizedText '§c[Sunucu]§f ' '§c[Server]§f ') + $t + '...') }
      }
      if ($remaining -le 0) {
        Send-Announcement (Get-LocalizedText '§c[Sunucu]§f Kapanıyor, dünya kaydediliyor. Görüşmek üzere!' '§c[Server]§f Shutting down and saving the world. See you soon!')
        $k.Stage = 'stop'
      }
    }
    'stop' {
      if ($cancellable -and $playerDetails.Count -gt 0) {
        Stop-AutoShutdownCountdown $k   # someone joined after the 'list' answer (on cancel, Invoke-InternetPoll restarts playit)
      } elseif (-not $k.InternetStopped) {
        # playit stops before 'stop' is sent to the server (can take a few seconds); the server output is read one more
        # time and a player who joins meanwhile is checked again above.
        try { Stop-Internet } catch { }
        $k.InternetStopped = $true
      } else {
        Send-ServerInput 'stop'
        Write-Log (Get-LocalizedText "'stop' gönderildi; dünya kaydediliyor." "'stop' sent; saving the world.")
        $k.Stage = 'wait'
        $k.StopTime = Get-Date   # the time playit takes to stop is not taken from the 120-second save time
      }
    }
    'wait' {
      if (-not $p.HasExited -and ($now - $k.StopTime).TotalSeconds -ge 120) {
        Write-Log (Get-LocalizedText 'WARNING: Sunucu 120 saniyede kapanmadı; zorla sonlandırılıyor.' 'WARNING: the server did not stop within 120 seconds; forcing it to close.')
        try { $p.Kill() } catch { }
        $k.Forced = $true
        $k.Stage = 'forced'
      }
    }
  }
}

try {
  Initialize-Folders
  Remove-Item -LiteralPath $HostErrorFile -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $BackupStagingDir -Recurse -Force -ErrorAction SilentlyContinue   # copies left by a backup while running that did not finish
  Read-LiveBackupLock (Get-Date)
  Get-ChildItem -LiteralPath $CommandsDir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

  $logPath = Join-Path $LogsDir ('server_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log')
  $fs = New-Object System.IO.FileStream($logPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]'ReadWrite, Delete')
  $script:writer = New-Object System.IO.StreamWriter($fs, $utf8)
  $script:writer.AutoFlush = $true
  if ($script:javaMode) {
    if ($script:javaLoadError) { throw ((Get-LocalizedText 'java.ps1 yüklenemedi: ' 'Could not load java.ps1: ') + $script:javaLoadError) }
    if (-not (Test-Path -LiteralPath $ServerExe) -or -not (Test-Path -LiteralPath $PaperJar)) { throw (Get-LocalizedText 'Java sunucusu kurulu değil (java\paper.jar ya da java\runtime eksik). Panelde Java sunucusunu kurun.' 'The Java server is not installed (java\paper.jar or java\runtime is missing). Install the Java server in the panel.') }
    if (-not (Test-JavaEula (Join-Path $ServerDir 'eula.txt'))) { throw (Get-LocalizedText 'Minecraft EULA kabul edilmemiş (java\eula.txt). Panelde Java sunucusu kurulurken EULA''yı kabul edin.' 'The Minecraft EULA has not been accepted (java\eula.txt). Accept the EULA in the panel when installing the Java server.') }
    # A Bedrock-only feature stays off for the Java server: online play (playit).
    $script:settings.InternetEnabled = $false
    [void][IO.Directory]::CreateDirectory($JavaStateDir)   # app\java: player history and positions of the Java server
    $script:paperInfo = Read-PaperInfo
    $script:serverVersion = Get-PaperVersionText $script:paperInfo
    Write-Log ((Get-LocalizedText 'Java sunucusu başlatılıyor ({0}).' 'Starting the Java server ({0}).') -f $script:serverVersion)
    if ((Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Yönetim süreci olmadan çalışan bir Java sunucusu (java.exe) var. Önce "Sunucuyu Kapat"ı çalıştırın.' 'A Java server (java.exe) is running without the server manager. Run "Stop Server" first.') }
    # Bedrock players through Geyser + Floodgate: their names carry Floodgate's prefix (".Steve") and are accepted only while it is on.
    if ($script:settings.JavaGeyserEnabled) {
      if (Test-GeyserInstalled $JavaDir) {
        Set-JavaBedrockPrefix (Get-FloodgatePrefix $JavaDir)
        if (-not $script:JavaBedrockPrefix) { Write-Log (Get-LocalizedText 'UYARI: Floodgate ad öneki (username-prefix) panelin tanıdığı bir değer değil; Bedrock oyuncuları oyuncu listesinde görünmez.' 'WARNING: Floodgate''s username prefix is not a value the panel understands; Bedrock players will not show in the player list.') }
      } else { Write-Log (Get-LocalizedText 'UYARI: Bedrock oyuncuları açık ama Geyser/Floodgate eklentileri java\plugins klasöründe yok; paneldeki Bedrock oyuncuları anahtarını kapatıp yeniden açın.' 'WARNING: Bedrock players are on, but the Geyser/Floodgate plugins are not in java\plugins; turn the Bedrock players switch in the panel off and on again.') }
    }
  } else {
  if (-not (Test-Path -LiteralPath $ServerExe)) { throw ((Get-LocalizedText 'Sunucu programı bulunamadı: {0}. Sunucu kurulu değil; Setup.cmd ile kurun.' 'Server program not found: {0}. The server is not installed; install it with Setup.cmd.') -f $ServerExe) }
  $script:serverVersion = (Get-Item -LiteralPath $ServerExe).VersionInfo.FileVersion
  Write-Log ((Get-LocalizedText 'Sunucu başlatılıyor (bedrock_server {0}).' 'Starting the server (bedrock_server {0}).') -f $script:serverVersion)

  if ((Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Yönetim süreci olmadan çalışan bir bedrock_server.exe var. Önce "Sunucuyu Kapat"ı çalıştırın.' 'A bedrock_server.exe is running without the server manager. Run "Stop Server" first.') }
  }
  # The other edition's server must not run either: both can use port 19132 (the Java server with Geyser), and only one runs at a time.
  if ((Get-OtherEditionProcesses).Count -gt 0) { throw (Get-LocalizedText 'Diğer sürüm türünün sunucusu yönetim süreci olmadan çalışıyor (bedrock_server.exe ya da java.exe). Önce "Sunucuyu Kapat"ı çalıştırın.' 'The other edition''s server is running without the server manager (bedrock_server.exe or java.exe). Run "Stop Server" first.') }
  if (Test-UpdateRunning) { throw (Get-LocalizedText 'Sunucu şu anda güncelleniyor. Güncelleme bitince yeniden başlatın.' 'The server is being updated right now. Start it again when the update finishes.') }
  if (Test-AppUpdateRunning) { throw (Get-LocalizedText 'Sunucu Paneli şu anda güncelleniyor. Birkaç dakika sonra yeniden başlatın.' 'The Server Panel is being updated right now. Start the server again in a few minutes.') }
  if (Test-MaintenanceRunning) { throw (Get-LocalizedText 'Yedekten geri yükleme sürüyor; sunucu başlatılmadı. Geri yükleme bitince yeniden başlatın.' 'A backup is being restored; the server was not started. Start it again when the restore finishes.') }
  # An unfinished restore may have left the selected world in app\restore\previous-<name>-<time>:
  # the server must not create a new, empty world with that name.
  $selectedWorld = Read-ServerProperty 'level-name'
  $worldNone = $false
  if ($selectedWorld) { try { $worldNone = -not (Test-Path -LiteralPath (Join-Path $WorldsDir $selectedWorld)) } catch { } }
  if ($worldNone) {
    $pattern = '^previous-' + [regex]::Escape($selectedWorld) + '-\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d$'
    $remaining = @(Get-ChildItem -LiteralPath (Join-Path $AppDir 'restore') -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $pattern } | Sort-Object Name -Descending)
    if ($remaining.Count -gt 0) {
      throw ((Get-LocalizedText "Seçili dünya ('{0}') worlds klasöründe yok; yarım kalan bir geri yüklemeden kalan eski hali şurada: {1}. Yeni boş bir dünya oluşmasın diye sunucu başlatılmadı. Klasörü worlds\{0} olarak geri taşıyın ya da Yedekler kartından güvenlik yedeğini geri yükleyin." "The selected world ('{0}') is not in the worlds folder; its previous copy, left by an unfinished restore, is here: {1}. The server was not started so that it does not create a new, empty world. Move the folder back to worlds\{0} or restore the safety backup from the Backups card.") -f $selectedWorld, $remaining[0].FullName)
    }
  }
  if (-not $script:internetLoaded) { Write-Log ((Get-LocalizedText 'WARNING: internet.ps1 yüklenemedi; internetten katılım kullanılamaz: ' 'WARNING: internet.ps1 could not be loaded; online play is unavailable: ') + $script:internetLoadError) }
  Clear-PlayitLeftovers   # playit agent left over from a crashed session

  Initialize-PowerApi
  Read-PlayerHistory
  Restore-OpenStatsSessions (Get-Date)
  Remove-Item -LiteralPath $PositionsFile -Force -ErrorAction SilentlyContinue
  $old = Read-Status
  $status = [ordered]@{
    HostPid          = $PID
    Edition          = $Edition   # 'bedrock' or 'java' (the panel shows this edition while the host runs)
    ServerPid        = $null
    Status            = 'starting'
    Log              = $logPath
    Start        = (Get-Date).ToString('s')
    Ready            = $null
    Version            = $script:serverVersion   # bedrock_server's file version, or 'Paper <version> #<build>'
    World            = (Read-ServerProperty 'level-name')
    Players        = @()
    PlayerDetails      = @()
    AutoShutdownMinutes = [int]$script:settings.AutoShutdownMinutes
    IdleSince     = $null
    ScheduledStop = $null   # next scheduled nightly stop (local time, 's' format) while that setting is on
    UpdatePending   = $null   # idle restart to update: the newer version waiting for it ($null: none, or the restart would not be done)
    UpdateRestartAt = $null   # when that restart happens if nobody joins ($null while someone is online)
    Internet         = (New-InternetStatus)
    PreviousPlan       = $null
    PreviousLidAc    = $null
    LidPlan       = $null   # id of the plan if the lid setting was changed on a plan other than High performance
    Restarts      = 0       # crash auto-restarts in this session
    LastCrash     = $null   # { Time; ExitCode } of the last crash
    LiveBackup    = (New-LiveBackupStatus)   # backups while running: State, Next, Last, LastOk, LastMessage, Locked
  }
  Write-Log (Get-AutoShutdownDescription $script:settings.AutoShutdownMinutes)
  $status.LiveBackup.Locked = $null -ne $script:liveBackupLockedAt -and -not $script:javaMode
  # ChangePowerPlan (management setting; off if missing) is read once at startup: while off, the power plan and lid setting are
  # never read or changed. Blocking sleep does not depend on this setting (always).
  $changePower = [bool]$script:settings.ChangePowerPlan
  if ($old -and $old.PreviousPlan) {
    # The previous session did not shut down properly (e.g. the computer was turned off): the original settings are in that record.
    $status.PreviousPlan = [string]$old.PreviousPlan
    $status.PreviousLidAc = $old.PreviousLidAc
    if ($old.LidPlan) { $status.LidPlan = [string]$old.LidPlan }
    if ($changePower) {
      Write-Log (Get-LocalizedText 'Önceki oturum düzgün kapanmamış; ilk güç ayarları korunuyor.' 'The previous session did not shut down properly; keeping the original power settings.')
    } else {
      # The setting is off now: the previous session's change is undone right away. If some of it cannot be undone, the record
      # stays in status.json; it is retried at shutdown (and when Windows shuts down).
      Write-Log (Get-LocalizedText 'Önceki oturum düzgün kapanmamış; o oturumun değiştirdiği güç ayarları geri yükleniyor.' 'The previous session did not shut down properly; restoring the power settings it changed.')
      $counter = @{ ErrorCount = 0 }
      try { foreach ($m in (Restore-PowerSettings $status $counter)) { Write-Log $m } }
      catch { $counter.ErrorCount = 1; Write-Log ((Get-LocalizedText 'WARNING: güç ayarları geri yüklenemedi: ' 'WARNING: could not restore the power settings: ') + $_.Exception.Message) }
      if ($counter.ErrorCount -eq 0) { $status.PreviousPlan = $null; $status.PreviousLidAc = $null; $status.LidPlan = $null }
    }
  } elseif ($changePower) {
    # Best effort: if the power settings cannot be read the server still starts (only the plan/lid are not changed).
    try {
      $status.PreviousPlan = [MinecraftServerPanel.PowerApi]::ActivePlan().ToString()
      try { $status.PreviousLidAc = [MinecraftServerPanel.PowerApi]::ReadAcValue($PlanHighPerformance, $SubgroupButtons, $LidActionSetting) }
      catch {
        # The High performance plan does not exist on this computer or is not supported: the lid setting is changed on the active plan.
        Write-Log ((Get-LocalizedText 'WARNING: Yüksek performans güç planı bu bilgisayarda kullanılamıyor; güç planı değiştirilmeyecek (uyku yine de engelleniyor). Ayrıntı: ' 'WARNING: the High performance power plan is not available on this computer; the power plan will not be changed (sleep is still blocked). Details: ') + $_.Exception.GetBaseException().Message)
        $status.PreviousLidAc = [MinecraftServerPanel.PowerApi]::ReadAcValue([Guid]$status.PreviousPlan, $SubgroupButtons, $LidActionSetting)
        $status.LidPlan = $status.PreviousPlan
      }
    } catch {
      Write-Log ((Get-LocalizedText 'WARNING: güç ayarları okunamadı; güç planı ve kapak ayarı değiştirilmeyecek (uyku yine de engelleniyor). Ayrıntı: ' 'WARNING: could not read the power settings; the power plan and lid setting will not be changed (sleep is still blocked). Details: ') + $_.Exception.GetBaseException().Message)
      $status.PreviousPlan = $null
      $status.PreviousLidAc = $null
      $status.LidPlan = $null
    }
  } else {
    Write-Log (Get-LocalizedText 'Güç planı ve kapak ayarı değiştirilmiyor (yönetim ayarlarında kapalı).' 'The power plan and lid setting are left unchanged (turned off in the management settings).')
  }
  Write-Status $status   # saved before the settings are changed

  # If the old value could not be read nothing is changed (it could not be restored at shutdown). Never changed while the setting is off.
  if ($changePower -and $status.PreviousPlan -and $null -ne $status.PreviousLidAc) {
    $lidPlan = Get-LidPlan $status
    try {
      [MinecraftServerPanel.PowerApi]::WriteAcValue($lidPlan, $SubgroupButtons, $LidActionSetting, 0)
      [MinecraftServerPanel.PowerApi]::SetActivePlan($lidPlan)   # a value written to the active plan only takes effect when the plan is selected again
      if ($lidPlan -eq $PlanHighPerformance) { Write-Log ((Get-LocalizedText 'Güç planı: Yüksek performans (önceki: {0}). Prizdeyken kapak kapatılınca uyumayacak.' 'Power plan: High performance (previous: {0}). Closing the lid while plugged in will not put the computer to sleep.') -f (Get-PowerPlanName $status.PreviousPlan)) }
      else { Write-Log ((Get-LocalizedText 'Güç planı değiştirilmedi ({0}). Prizdeyken kapak kapatılınca uyumayacak.' 'Power plan not changed ({0}). Closing the lid while plugged in will not put the computer to sleep.') -f (Get-PowerPlanName ([string]$lidPlan))) }
    } catch { Write-Log ((Get-LocalizedText 'WARNING: güç ayarı değiştirilemedi: ' 'WARNING: could not change the power settings: ') + $_.Exception.Message) }
  }
  if ([MinecraftServerPanel.PowerApi]::PreventSleep()) { Write-Log (Get-LocalizedText 'Sunucu açık kaldıkça bilgisayarın uykuya geçmesi engellendi.' 'The computer will not go to sleep while the server is running.') }
  else { Write-Log (Get-LocalizedText 'WARNING: uyku engellenemedi.' 'WARNING: could not block sleep.') }
  # Get notified when Windows shuts down / the user signs out: power settings are restored at once, 'stop' is sent to the server.
  $script:sessionEnd = $false
  try {
    Initialize-HelperTypes
    $lid = -1
    if ($null -ne $status.PreviousLidAc) { $lid = [long]$status.PreviousLidAc }
    [MinecraftServerPanel.SessionEnd]::SavePowerState((Get-LidPlan $status), $SubgroupButtons, $LidActionSetting, $lid, [string]$status.PreviousPlan)
    # Reason shown while Windows shuts down (by language).
    try { [MinecraftServerPanel.SessionEnd]::Reason = Get-LocalizedText 'Minecraft sunucusu kapatılıyor; dünya kaydediliyor.' 'Stopping the Minecraft server; saving the world.' } catch { }
    $script:sessionEnd = [MinecraftServerPanel.SessionEnd]::Start('MinecraftServerPanelSessionEnd-' + $PID)
    if (-not $script:sessionEnd) { Write-Log (Get-LocalizedText 'WARNING: Windows kapanış bildirimi kurulamadı; bilgisayar kapatılmadan önce sunucuyu kapatın.' 'WARNING: could not set up the Windows shutdown notification; stop the server before shutting down the computer.') }
  } catch { Write-Log ((Get-LocalizedText 'WARNING: Windows kapanış bildirimi kurulamadı: ' 'WARNING: could not set up the Windows shutdown notification: ') + $_.Exception.Message) }

  $p = Start-ServerProcess
  $serverStarted = $true
  if ($script:sessionEnd) { try { [MinecraftServerPanel.SessionEnd]::SetServer($p) } catch { } }
  $status.ServerPid = $p.Id
  # The first scheduled stop is the next occurrence of the time after this start.
  Update-ScheduledStop (Get-Date)
  [void](Update-AutoShutdownFields)
  if ($script:settings.ScheduledStopEnabled) { Write-Log ((Get-ScheduledStopDescription $script:settings) + (Get-LocalizedText ' Sonraki: ' ' Next: ') + $(if ($script:scheduledStopAt) { $script:scheduledStopAt.ToString('yyyy-MM-dd HH:mm') } else { '-' })) }
  Write-Status $status
  if ($script:javaMode) { Write-Log ((Get-LocalizedText 'Java sunucusu başlatıldı (java.exe, PID {0}, bellek {1} MB).' 'Java server started (java.exe, PID {0}, memory {1} MB).') -f $p.Id, [int]$script:settings.JavaMemoryMB) }
  else { Write-Log ((Get-LocalizedText 'bedrock_server.exe başlatıldı (PID {0}).' 'bedrock_server.exe started (PID {0}).') -f $p.Id) }
  if ($script:settings.PhoneAccess) { Start-Panel }

  $outputTask = $p.StandardOutput.ReadLineAsync()
  $errorTask = $p.StandardError.ReadLineAsync()
  $exitTime = $null

  while ($true) {
    $jobExists = $false
    while ($outputTask -and $outputTask.IsCompleted) {
      $s = $outputTask.Result
      if ($null -eq $s) { $outputTask = $null; break }
      $jobExists = $true
      if (-not (Receive-LiveBackupLine $s) -and -not (Receive-MinimapLine $s) -and -not (Receive-PositionLine $s)) {
        $script:writer.WriteLine($s)
        Receive-ServerLine $s
      }
      $outputTask = $p.StandardOutput.ReadLineAsync()
    }
    while ($errorTask -and $errorTask.IsCompleted) {
      $s = $errorTask.Result
      if ($null -eq $s) { $errorTask = $null; break }
      $script:writer.WriteLine($s)
      $jobExists = $true
      $errorTask = $p.StandardError.ReadLineAsync()
    }

    if (-not $p.HasExited) {
      if (((Get-Date) - $script:settingTime).TotalSeconds -ge 5) { Update-ManagementSettings }
      foreach ($f in @(Get-ChildItem -LiteralPath $CommandsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.cmd.txt' } | Sort-Object Name)) {
        $content = $null
        try { $content = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) } catch { continue }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        $jobExists = $true
        foreach ($line in ($content -split "`r?`n")) {
          $line = $line.Trim()
          if (-not $line) { continue }
          # A typed 'stop' / 'restart' (Paper's restart only stops on Windows) is a stop request like the Stop button: the
          # shutdown steps run (backup, power settings) and the crash auto-restart does not start the server again.
          if ($line -like '__STOP__*' -or $line -match '^/?(stop|restart)\s*$') {
            if (-not $shutdown) { $shutdown = Start-ServerShutdown ($line -eq '__STOP__:countdown') }
            elseif ($shutdown.Automatic -and -not $shutdown.ManualRequest) {
              # A manual shutdown was requested while an automatic one is running: it is no longer cancelled even if a player joins.
              $shutdown.ManualRequest = $true
              if ($line -eq '__STOP__:countdown') { $shutdown.ForceCountdown = $true }
              Write-Log (Get-LocalizedText 'Kapatma isteği alındı (otomatik kapanış zaten sürüyordu).' 'Shutdown requested (an automatic shutdown was already in progress).')
            }
          } elseif ($line -eq '__POSITION__') {
            # a panel shows the players: sampling goes on for a while even with the statistics off
            if (-not $shutdown -and $status.Status -eq 'running') { $script:positionWatchUntil = (Get-Date).AddSeconds($PositionWatchSeconds); Invoke-PositionSampling (Get-Date) }
          } elseif ($line -eq '__INTERNET_RETRY__') {
            Reset-InternetRetry   # not forwarded to the server
          } elseif ($line -like '__MINIMAP_SNAPSHOT__:*') {
            Start-MinimapSnapshot $line.Substring(21) (Get-Date)   # refused (with a result for the worker) during a shutdown
          } elseif ($line -eq '__BACKUP_NOW__') {
            Request-LiveBackup (Get-Date)   # the panel's "Back up now"; not forwarded to the server
          } elseif ($shutdown) {
            Write-Log ((Get-LocalizedText 'Kapanış sürüyor; komut gönderilmedi: ' 'Shutting down; command not sent: ') + $line)
          } else {
            Register-ConsoleCommand $line (Get-Date)
            Send-ServerInput $line
          }
        }
      }
      if (-not $shutdown -and (Test-AutoShutdownDue ([int]$script:settings.AutoShutdownMinutes) $script:idleSince $playerDetails.Count ([string]$status.Status) (Get-Date))) {
        Write-Log ((Get-LocalizedText '{0} dakikadır kimse bağlı değil; sunucu otomatik kapatılıyor.' 'Nobody has been online for {0} minutes; shutting the server down automatically.') -f [int]$script:settings.AutoShutdownMinutes)
        $shutdown = Start-ServerShutdown $false $true
      }
      if (-not $shutdown) { $shutdown = Invoke-UpdateRestartCheck (Get-Date) }   # after the automatic shutdown: that one wins
      if ($script:minimap) { Step-MinimapSnapshot (Get-Date) }
      Invoke-LiveBackupCheck (Get-Date)
      Update-StatsHeartbeat (Get-Date)
      if (-not $shutdown) { Invoke-PositionSampling (Get-Date) }
      if (-not $shutdown) { $shutdown = Invoke-ScheduledStopCheck (Get-Date) }
      if ($shutdown) {
        Step-ServerShutdown $shutdown
        if ($shutdown.Stage -eq 'cancel') { $shutdown = $null }
      }
      if (-not $shutdown -and -not (Test-SessionEnding)) { Invoke-InternetPoll }
    } else {
      if (-not $exitTime) { $exitTime = Get-Date }
      if ((-not $outputTask -and -not $errorTask) -or ((Get-Date) - $exitTime).TotalSeconds -ge 10) {
        # Crash auto-restart (CrashRestartEnabled): the same session starts the server again after the wait.
        Invoke-CrashRestart | Out-Null
        if (-not $script:crashRestartGo) { break }
        $p = Start-ServerProcess
        if ($script:sessionEnd) { try { [MinecraftServerPanel.SessionEnd]::SetServer($p) } catch { } }
        $status.ServerPid = $p.Id
        Write-Status $status
        Write-Log ((Get-LocalizedText 'Sunucu yeniden başlatıldı (PID {0}).' 'The server was started again (PID {0}).') -f $p.Id)
        $outputTask = $p.StandardOutput.ReadLineAsync()
        $errorTask = $p.StandardError.ReadLineAsync()
        $exitTime = $null
        continue
      }
    }
    if (-not $jobExists) { Wait-ServerOutput $outputTask (Get-LoopSleepMs (Get-Date)) }
  }
  if (Test-SessionEnding) { Write-Log (Get-LocalizedText 'Windows kapandığı için sunucu kapatıldı.' 'The server was stopped because Windows is shutting down.') }
  elseif (-not $shutdown -and $script:serverSaidStop) { Write-Log (Get-LocalizedText 'Sunucu kendi kapatma komutuyla kapandı (oyun içinden ya da konsoldan /stop).' 'The server stopped by its own stop command (/stop in the game or on the console).') }
  elseif (-not $shutdown) { Write-Log (Get-LocalizedText 'WARNING: Sunucu kapatma isteği olmadan kapandı.' 'WARNING: the server stopped without a shutdown request.') }
} catch {
  $errors.Add($_.Exception.Message)
  if ($script:writer) { Write-Log ('ERROR: ' + $_.Exception.Message) }
  else { try { [IO.File]::WriteAllText($HostErrorFile, ($_ | Out-String), $utf8) } catch { } }
  try { Stop-LiveBackup $_.Exception.Message (Get-Date) } catch { }       # the resume before anything else
  try { Stop-MinimapSnapshot $_.Exception.Message (Get-Date) } catch { }   # 'save resume' before anything else
  if ($p -and -not $p.HasExited) {
    try { Stop-Internet } catch { }   # playit stops first
    try { Send-ServerInput 'stop'; [void]$p.WaitForExit(60000) } catch { }
    if (-not $p.HasExited) { try { $p.Kill() } catch { } }
  }
} finally {
  if ($script:liveBackup) { try { Stop-LiveBackup (Get-LocalizedText 'sunucu kapandı' 'the server stopped') (Get-Date) } catch { } }
  if ($script:minimap) { try { Stop-MinimapSnapshot (Get-LocalizedText 'sunucu kapandı' 'the server stopped') (Get-Date) } catch { } }
  $windowsStopping = Test-SessionEnding
  $summary = [ordered]@{
    Time           = (Get-Date).ToString('s')
    Edition        = $Edition
    ExitCode       = $null
    Forced           = $false
    Automatic        = $false   # stopped automatically because nobody was online
    Scheduled        = $false   # stopped by the scheduled nightly stop
    Backup           = $null
    BackupMB         = $null
    BackupCount     = $null
    DeletedBackups = @()
    SecondBackup     = $null   # copies to the backup folders, the worst result: 'ok', 'unavailable', 'error' ($null: no folder or no backup)
    SecondBackupMessage = $null
    Folders          = @()     # one entry per backup folder: { Folder, Status, Message }
    Cloud            = $null   # 'started': the cloud upload worker was started in the background after the backup
    UpdateRestart    = $false  # stopped to install a newer version; auto-update.ps1 updates and starts the server again
    Crashes          = @()     # crash auto-restart: { Time; ExitCode } of each unexpected stop in this session
    RestartGaveUp    = $false  # it crashed too often and was not restarted again
    Power             = @()
    Errors         = @()
  }
  # Power settings are restored first: the backup can take long; if the computer shuts down meanwhile the settings must not stay changed.
  if ($status) {
    try {
      $g = Restore-PowerSettings $status
      $summary.Power = @($g)
      foreach ($m in $g) { Write-Log $m }
    } catch { Write-Log ((Get-LocalizedText 'WARNING: güç ayarları geri yüklenemedi: ' 'WARNING: could not restore the power settings: ') + $_.Exception.Message) }
  }
  if ($script:sessionEnd) { try { $o = @([MinecraftServerPanel.SessionEnd]::Events); if ($o.Count -gt 0) { Write-Log ((Get-LocalizedText 'Windows kapanış bildirimi: ' 'Windows shutdown notification: ') + ($o -join ', ') + '.') } } catch { } }
  # If playit is still running it is stopped (can be called more than once; the backup continues even on a problem).
  if ($serverStarted) { try { Stop-Internet } catch { } }
  if ($p) {
    try { [void]$p.WaitForExit(5000); $summary.ExitCode = $p.ExitCode } catch { }
    if ($shutdown) { $summary.Forced = [bool]$shutdown.Forced; $summary.Automatic = [bool]$shutdown.Automatic -and -not $shutdown.UpdateRestart; $summary.Scheduled = [bool]$shutdown.Scheduled }
    Write-Log ((Get-LocalizedText 'Sunucu kapandı (çıkış kodu {0}).' 'Server stopped (exit code {0}).') -f $summary.ExitCode)
  }
  if ($status) {
    # Sessions of players still shown as connected at shutdown are written to the history.
    foreach ($name in @($playerDetails.Keys)) { try { Set-PlayerLeft $name 'stop' } catch { } }
  }
  Remove-Item -LiteralPath $PositionsFile -Force -ErrorAction SilentlyContinue
  # A stop request while a crashed server waited to restart: the crashed instance had been ready, so the world is backed up.
  $readyBecame = [bool]($status -and $status.Ready) -or $script:restartCancelledReady
  $summary['Crashes'] = [object[]]$script:crashes.ToArray()
  $summary.RestartGaveUp = $script:restartGaveUp
  if ($serverStarted -and $windowsStopping) {
    # No time for a backup while Windows shuts down (the process can be ended at any moment); the world was saved with 'stop'.
    Write-Log (Get-LocalizedText 'Windows kapanıyor; yedek alınmadı.' 'Windows is shutting down; no backup was made.')
  } elseif ($serverStarted -and $script:crashBackup -and -not ($status -and $status.Ready)) {
    # The server crashed, its world was backed up then, and it did not become ready again (a stop request during the wait, or the
    # restart limit): that backup is this stop's backup; no second one.
    $c = $script:crashBackup
    $summary.Backup = $c.Path; $summary.BackupMB = $c.MB; $summary.BackupCount = $c.Total; $summary.DeletedBackups = @($c.Deleted)
    Write-Log (Get-LocalizedText 'Çökme sonrası alınan yedek bu kapanışın yedeği; ikinci yedek alınmadı.' 'The backup made after the crash is the backup of this stop; no second backup was made.')
  } elseif ($serverStarted -and -not $readyBecame -and -not $shutdown) {
    # The world never opened: an empty/broken backup must not cause one of the good backups to be deleted.
    $errors.Add(((Get-LocalizedText 'Sunucu hazır olmadan kapandı (çıkış kodu {0}); dünya açılmadığı için yedek alınmadı, eski yedekler korundu. Ayrıntılar sunucu logunda.' 'The server stopped before it was ready (exit code {0}); no backup was made because the world never opened, and the existing backups were kept. See the server log for details.') -f $summary.ExitCode))
    Write-Log (Get-LocalizedText 'Sunucu hazır olmadan kapandı; eski yedekler silinmesin diye yedek alınmadı.' 'The server stopped before it was ready; no backup was made so that the existing backups are not deleted.')
  } elseif ($serverStarted) {
    if ($status) { $status.Status = 'backingUp'; try { Write-Status $status } catch { } }
    try {
      $y = New-Backup
      $summary.Backup = $y.Path; $summary.BackupMB = $y.MB; $summary.BackupCount = $y.Total; $summary.DeletedBackups = @($y.Deleted)
      Write-Log ((Get-LocalizedText 'Yedek alındı: {0} ({1} MB, {2} dosya). Klasörde {3} yedek var (en fazla {4}).' 'Backup saved: {0} ({1} MB, {2} files). The folder holds {3} backups (at most {4}).') -f $y.Path, $y.MB, $y.File, $y.Total, $BackupCount)
      foreach ($s in $y.Deleted) { Write-Log ((Get-LocalizedText 'Eski yedek silindi: ' 'Old backup deleted: ') + $s) }
      # Copies to the backup folders (USB drive, OneDrive / Google Drive / Dropbox / iCloud folder): each folder on its own; never fails
      # the stop; a missing drive is only logged and shown in the panel.
      $copies = @(Copy-BackupToFolders $y.Path)
      foreach ($k in $copies) {
        $summary.Folders += [pscustomobject]@{ Folder = $k.Folder; Status = $k.Status; Message = $k.Message }
        if ($k.Status -eq 'ok') {
          Write-Log ((Get-LocalizedText 'Yedek klasöre de kopyalandı: {0}' 'Backup also copied to the folder: {0}') -f $k.File)
          foreach ($s in $k.Deleted) { Write-Log ((Get-LocalizedText 'Yedek klasöründen eski yedek silindi: ' 'Old backup deleted from the backup folder: ') + $s) }
        } else { Write-Log ('WARNING: ' + $k.Message) }
      }
      if ($copies.Count -gt 0) {
        # The worst result (the first one that is not ok, otherwise the last one) for the panel's last-shutdown line.
        $c = @($copies | Where-Object { $_.Status -ne 'ok' })[0]
        if (-not $c) { $c = $copies[-1] }
        $summary.SecondBackup = $c.Status; $summary.SecondBackupMessage = $c.Message
      }
      # Cloud accounts (Google Drive, OneDrive): a separate background process uploads the newest backup; never waited for here.
      $cloud = Get-ManagementSettings
      if ($cloud.CloudGoogleEnabled -or $cloud.CloudOneDriveEnabled) {
        try {
          if (Start-CloudWorker) { $summary.Cloud = 'started'; Write-Log (Get-LocalizedText 'Bulut yüklemesi arka planda başladı.' 'Cloud upload started in the background.') }
        } catch { Write-Log ((Get-LocalizedText 'WARNING: bulut yüklemesi başlatılamadı: ' 'WARNING: could not start the cloud upload: ') + $_.Exception.Message) }
      }
    } catch { $errors.Add((Get-LocalizedText 'Yedek alınamadı: ' 'Could not make a backup: ') + $_.Exception.Message); Write-Log ((Get-LocalizedText 'ERROR: yedek alınamadı: ' 'ERROR: could not make a backup: ') + $_.Exception.Message) }
  }
  # Idle restart to update: auto-update.ps1 takes over (it keeps the computer awake and waits for this process to finish).
  if ($shutdown -and $shutdown.UpdateRestart) {
    if (Test-UpdateRestartLaunch $shutdown $windowsStopping $readyBecame (Test-StopCommandPending)) {
      try {
        if (Start-UpdateRestart $shutdown.IdleSince) { $summary.UpdateRestart = $true; Write-Log (Get-LocalizedText 'Sunucu güncelleniyor; bitince kendiliğinden yeniden açılacak.' 'Updating the server; it starts again by itself when that is done.') }
      } catch { Write-Log ((Get-LocalizedText 'WARNING: güncelleme başlatılamadı: ' 'WARNING: could not start the update: ') + $_.Exception.Message) }
    } else { Write-Log (Get-LocalizedText 'Kapatma istendi (ya da Windows kapanıyor); sunucu güncellenip yeniden başlatılmadı. Güncelleme bir sonraki açılışta yapılır.' 'A stop was requested (or Windows is shutting down), so the server was not updated and restarted; the update is done at the next start.') }
  }
  try { [MinecraftServerPanel.PowerApi]::AllowSleep(); Write-Log (Get-LocalizedText 'Uyku engeli kaldırıldı.' 'Sleep is allowed again.') } catch { }
  try { Remove-OldLogs } catch { }
  $summary.Errors = @($errors)
  # Written to a temp file and put in place: if the write stops half-way, the previous summary is not corrupted.
  try { Write-FileAtomic $LastShutdownFile ($summary | ConvertTo-Json -Depth 4) } catch { }
  if ($status) { Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue }
  Write-Log (Get-LocalizedText 'Bitti.' 'Done.')
  if ($script:writer) { try { $script:writer.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
