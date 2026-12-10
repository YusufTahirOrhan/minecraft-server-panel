# Java Edition (Paper) - pure helper functions: log line parsers, command builders, JVM arguments, offline player UUIDs,
# default server.properties, eula.txt. Loaded (dot-source) by server-host.ps1 and java-update.ps1 after common.ps1; loading
# does no file, process or network work.
# Player names are always checked against $JavaNamePattern before they are put into a command; they are never quoted.

if (-not (Get-Command -Name 'Get-ManagementSettings' -CommandType Function -ErrorAction SilentlyContinue)) {
  . (Join-Path $PSScriptRoot 'common.ps1')
}

$JavaNamePattern = '^[A-Za-z0-9_]{1,16}$'     # Java Edition player names
$JavaServerPort = 25565
$JavaEulaUrl = 'https://aka.ms/MinecraftEULA'
$JvmFlagPattern = '^-XX:[+-]?[A-Za-z0-9]+(=[A-Za-z0-9.:]+)?$'   # recommended flags kept from paper.json; any other token is dropped
$JavaDimensions = @{ 'minecraft:overworld' = 0; 'minecraft:the_nether' = 1; 'minecraft:the_end' = 2 }   # mapped like Bedrock's dimension ids

# Geyser (optional, JavaGeyserEnabled): Bedrock players join the Java server through the Geyser-Spigot and Floodgate-Spigot
# plugins (java\plugins). Floodgate gives them Java names with a prefix ("." by default: ".Steve"). Such names are accepted
# only while $script:JavaBedrockPrefix is set (Set-JavaBedrockPrefix; the host does it when Geyser is on).
$GeyserPort = 19132
$FloodgateDefaultPrefix = '.'
$FloodgatePrefixPattern = '^[!#$%&*+.=?^~-]{1,4}$'   # prefixes the panel understands (no letters, digits, _, spaces or quotes)
$GeyserPlugins = @(
  @{ Project = 'geyser'; File = 'Geyser-Spigot.jar'; Name = 'Geyser' },
  @{ Project = 'floodgate'; File = 'floodgate-spigot.jar'; Name = 'Floodgate' }
)
$script:JavaBedrockPrefix = $null

# Backups while the server runs (server-host.ps1): 'save-off', then 'save-all flush', the copy, then 'save-on'. The answers are
# kept here, in one place (vanilla / Paper texts; Paper 26.x puts "System chat: " in front of command answers).
$LiveBackupJava = @{
  Off      = 'save-off'
  Flush    = 'save-all flush'
  On       = 'save-on'
  OffAck   = @('Automatic saving is now disabled', 'Saving is already turned off')   # answer to 'save-off'
  Saving   = @('Saving the game (this may take a moment!)')                           # first answer to 'save-all flush'
  FlushAck = @('Saved the game')                                                      # 'save-all flush' finished
  OnAck    = @('Automatic saving is now enabled', 'Saving is already turned on')     # answer to 'save-on'
  Failed   = @('Unable to save the game (is there enough disk space?)')              # 'save-all' failed
}

# Floodgate's username prefix from java\plugins\floodgate\config.yml ("username-prefix"): '.' if the file or the line is
# missing (Floodgate's default); $null if it is set to something the panel does not accept (then no Bedrock names are accepted).
function Get-FloodgatePrefix([string]$javaDir) {
  $f = [IO.Path]::Combine($javaDir, 'plugins', 'floodgate', 'config.yml')
  try {
    if (-not [IO.File]::Exists($f)) { return $FloodgateDefaultPrefix }
    foreach ($s in [IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8)) {
      if ($s -cmatch '^username-prefix:\s*(.*?)\s*$') {
        $v = $Matches[1]
        if ($v -cmatch '^"(.*)"$' -or $v -cmatch "^'(.*)'$") { $v = $Matches[1] }
        if ($v -cmatch $FloodgatePrefixPattern) { return $v }
        return $null
      }
    }
    return $FloodgateDefaultPrefix
  } catch { return $FloodgateDefaultPrefix }
}

function Set-JavaBedrockPrefix([string]$prefix) {
  if ($prefix -and $prefix -cmatch $FloodgatePrefixPattern) { $script:JavaBedrockPrefix = $prefix } else { $script:JavaBedrockPrefix = $null }
}

# Regex (no anchors) for a player name in a server line: a Java name, or while Geyser is on also a Floodgate name (prefix +
# letters, digits or _; at most 16 characters in all, as Floodgate cuts longer names).
function Get-JavaNameRegex {
  $p = $script:JavaBedrockPrefix
  if (-not $p) { return '[A-Za-z0-9_]{1,16}' }
  return ('(?:[A-Za-z0-9_]{1,16}|' + [regex]::Escape($p) + '[A-Za-z0-9_]{1,' + (16 - $p.Length) + '})')
}

# Is the name a Bedrock player's name given by Floodgate (only while Geyser is on)?
function Test-BedrockPlayerName([string]$name) {
  $p = $script:JavaBedrockPrefix
  if (-not $p) { return $false }
  return ([string]$name -cmatch ('^' + [regex]::Escape($p) + '[A-Za-z0-9_]{1,' + (16 - $p.Length) + '}$'))
}

function Test-JavaPlayerName([string]$name) { return ([string]$name -cmatch $JavaNamePattern -or (Test-BedrockPlayerName $name)) }

# Geyser's config.yml (java\plugins\Geyser-Spigot\config.yml), written only if it does not exist: Bedrock port 19132 and
# Floodgate authentication. Geyser completes the file with its other settings on its first start. Returns $true if written.
function Write-GeyserConfig([string]$javaDir) {
  $folder = [IO.Path]::Combine($javaDir, 'plugins', 'Geyser-Spigot')
  $file = Join-Path $folder 'config.yml'
  if ([IO.File]::Exists($file)) { return $false }
  [void][IO.Directory]::CreateDirectory($folder)
  $text = "# Written by Minecraft Server Panel because the file was missing; Geyser adds its other settings on its first start.`r`n" +
          "# Bedrock players (phones, tablets) connect to this computer's address, port $GeyserPort.`r`n" +
          "bedrock:`r`n  port: $GeyserPort`r`njava:`r`n  auth-type: floodgate`r`n"
  $temp = $file + '.tmp'
  [IO.File]::WriteAllText($temp, $text, (New-Object Text.UTF8Encoding($false)))
  [IO.File]::Move($temp, $file)
  return $true
}

# java\geyser.json (written by java-update.ps1 -Geyser): Geyser and Floodgate { Version, Build, Sha256 }; $null if missing or invalid.
function Read-GeyserInfo([string]$path = (Join-Path $JavaDir 'geyser.json')) {
  try {
    if (-not [IO.File]::Exists($path)) { return $null }
    $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
    if ($j -isnot [Management.Automation.PSCustomObject]) { return $null }
    return $j
  } catch { return $null }
}

# Are both plugin files in java\plugins (Geyser is active at the next start)?
function Test-GeyserInstalled([string]$javaDir) {
  foreach ($g in $GeyserPlugins) { if (-not [IO.File]::Exists([IO.Path]::Combine($javaDir, 'plugins', $g.File))) { return $false } }
  return $true
}

# Removes ANSI colour sequences (ESC [ ... letter) and a trailing CR from a server output line.
function Remove-AnsiCodes([string]$s) {
  if ($null -eq $s) { return $null }
  return ([regex]::Replace($s, '\x1B\[[0-9;?]*[A-Za-z]', '')).TrimEnd([char]13)
}

# Message part of a Paper/vanilla INFO log line: "[12:00:00 INFO]: msg" (Paper) or "[12:00:00] [Server thread/INFO]: msg"
# (vanilla); $null for any other line (other levels, continuation lines, plugin prefixes stay in the message).
function Get-JavaLogMessage([string]$line) {
  $s = Remove-AnsiCodes $line
  if ($null -eq $s) { return $null }
  if ($s -cmatch '^\[[0-9]{2}:[0-9]{2}:[0-9]{2} INFO\]: (.*)$') { return $Matches[1] }
  if ($s -cmatch '^\[[0-9]{2}:[0-9]{2}:[0-9]{2}\] \[[^\]]+/INFO\]: (.*)$') { return $Matches[1] }
  return $null
}

# What a server output line means for the host: @{ Kind = 'ready'|'join'|'leave'|'uuid'|'list'; Name; Uuid; Count; Max } or $null.
# The patterns are anchored to the start of the message: chat lines start with "<name>" or "[Not Secure]", so what a player
# types can never look like a join, leave or ready line. Paper 26.x prefixes command answers with "System chat: ".
function Get-JavaLogEvent([string]$line) {
  $m = Get-JavaLogMessage $line
  if ($null -eq $m) { return $null }
  $n = Get-JavaNameRegex   # while Geyser is on also Floodgate names (".Steve")
  if ($m -cmatch '^Done \([0-9.,]+s\)! For help, type "help"') { return @{ Kind = 'ready' } }
  # Paper 26.3 (build 273 on) logs "System chat: Steve joined the game", and an op's /tellraw writes the same; so the join and the
  # leave also come from the server's own connection lines ("Steve[/1.2.3.4:5] logged in with entity id 7 at (...)",
  # "Steve lost connection: Disconnected"), which nothing a player or an op types can produce. Repeats are ignored by the host.
  if ($m -cmatch ('^(' + $n + ') joined the game$')) { return @{ Kind = 'join'; Name = $Matches[1] } }
  if ($m -cmatch ('^(' + $n + ')\[/[^\]\s]+\] logged in with entity id [0-9]+ at \(')) { return @{ Kind = 'join'; Name = $Matches[1] } }
  if ($m -cmatch ('^(' + $n + ') left the game$')) { return @{ Kind = 'leave'; Name = $Matches[1] } }
  if ($m -cmatch ('^(' + $n + ') lost connection: ')) { return @{ Kind = 'leave'; Name = $Matches[1] } }
  # Floodgate (Bedrock players through Geyser): no "UUID of player" line; the plugin logs the UUID just before the join.
  if ($m -cmatch ('^\[floodgate\] Floodgate player logged in as (' + $n + ') joined \(UUID: ([0-9a-fA-F-]{32,36})\)$')) {
    $u = ConvertTo-JavaUuid $Matches[2]
    if ($u) { return @{ Kind = 'uuid'; Name = $Matches[1]; Uuid = $u } }
    return $null
  }
  if ($m -cmatch ('^UUID of player (' + $n + ') is ([0-9a-fA-F-]{32,36})$')) {
    $u = ConvertTo-JavaUuid $Matches[2]
    if ($u) { return @{ Kind = 'uuid'; Name = $Matches[1]; Uuid = $u } }
    return $null
  }
  if ($m -cmatch '^(?:System chat: )?There are (\d+) of a max of (\d+) players online') { return @{ Kind = 'list'; Count = [int]$Matches[1]; Max = [int]$Matches[2] } }
  return $null
}

# A UUID in the dashed lower-case form (with or without dashes on input); $null if it is not one.
function ConvertTo-JavaUuid([string]$s) {
  $h = ([string]$s).Replace('-', '').ToLowerInvariant()
  if ($h -cnotmatch '^[0-9a-f]{32}$') { return $null }
  return ($h.Substring(0, 8) + '-' + $h.Substring(8, 4) + '-' + $h.Substring(12, 4) + '-' + $h.Substring(16, 4) + '-' + $h.Substring(20, 12))
}

# UUID of a player on an offline-mode server: MD5 over "OfflinePlayer:<name>" (UTF-8) as a version 3 UUID (Java's
# UUID.nameUUIDFromBytes). $null for an invalid name.
function Get-OfflinePlayerUuid([string]$name) {
  if (-not (Test-JavaPlayerName $name)) { return $null }
  $md5 = [Security.Cryptography.MD5]::Create()
  try { $b = $md5.ComputeHash((New-Object Text.UTF8Encoding($false)).GetBytes('OfflinePlayer:' + $name)) } finally { $md5.Dispose() }
  $b[6] = ($b[6] -band 0x0f) -bor 0x30
  $b[8] = ($b[8] -band 0x3f) -bor 0x80
  return (ConvertTo-JavaUuid (-join ($b | ForEach-Object { $_.ToString('x2') })))
}

# Answer to "data get entity <name> Pos|Rotation|Dimension|XpLevel": @{ Name; Numbers = [double[]] } for a list ("[1.5d, 64.0d,
# -3.2d]", "[90.0f, 0.0f]") or a single number ("30", "1.5f": one entry), or @{ Name; Text } for a string ("minecraft:overworld");
# $null for any other line. The answer texts are kept here, in one place.
function Get-JavaEntityData([string]$line) {
  $m = Get-JavaLogMessage $line
  if ($null -eq $m) { return $null }
  $n = Get-JavaNameRegex
  if ($m -cmatch ('^(?:System chat: )?(' + $n + ') has the following entity data: \[([^\]]*)\]$')) {
    $name = $Matches[1]
    $values = New-Object 'System.Collections.Generic.List[double]'
    foreach ($part in $Matches[2].Split(',')) {
      $t = $part.Trim()
      if ($t -cnotmatch '^(-?[0-9]+(\.[0-9]+)?([eE]-?[0-9]+)?)[dfDF]?$') { return $null }
      $values.Add([double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture))
    }
    return @{ Name = $name; Numbers = $values.ToArray() }
  }
  if ($m -cmatch ('^(?:System chat: )?(' + $n + ') has the following entity data: "([a-z0-9_.:/-]{1,64})"$')) { return @{ Name = $Matches[1]; Text = $Matches[2] } }
  if ($m -cmatch ('^(?:System chat: )?(' + $n + ') has the following entity data: (-?[0-9]{1,10}(\.[0-9]+)?)[bsldfBSLDF]?$')) {
    return @{ Name = $Matches[1]; Numbers = [double[]]@([double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture)) }
  }
  return $null
}

# Region folder of a dimension (0 overworld, 1 Nether, 2 End) of a Java world folder (r.<x>.<z>.mca files), the first that exists
# of: <world>\dimensions\minecraft\<overworld | the_nether | the_end>\region (26.x), the classic <world>\region, <world>\DIM-1\region,
# <world>\DIM1\region, and Bukkit's <world>_nether\DIM-1\region, <world>_the_end\DIM1\region; $null if none exists yet (the same
# rule as JavaMap.cs JavaWorld.RegionDir).
function Get-JavaRegionDir([string]$worldDir, [int]$dimension = 0) {
  $modern = @('overworld', 'the_nether', 'the_end')
  $classic = @($null, 'DIM-1', 'DIM1')
  $bukkit = @($null, '_nether', '_the_end')
  if ($dimension -lt 0 -or $dimension -gt 2) { return $null }
  $candidates = @([IO.Path]::Combine($worldDir, 'dimensions', 'minecraft', $modern[$dimension], 'region'))
  if ($dimension -eq 0) { $candidates += (Join-Path $worldDir 'region') }
  else {
    $candidates += [IO.Path]::Combine($worldDir, $classic[$dimension], 'region')
    $trimmed = $worldDir.TrimEnd('\')
    $parent = [IO.Path]::GetDirectoryName($trimmed)
    if ($parent) { $candidates += [IO.Path]::Combine($parent, ([IO.Path]::GetFileName($trimmed) + $bukkit[$dimension]), $classic[$dimension], 'region') }
  }
  foreach ($d in $candidates) {
    if ([IO.Directory]::Exists($d)) { return $d }
  }
  return $null
}

# Folders of the map snapshot for the Nether and the End (the overworld's files are the snapshot's own; JavaMap.cs JavaSnapshot).
# Their files are listed for the worker as '<folder>/r.<x>.<z>.mca'.
$JavaMapDimensionFolders = @($null, 'DIM-1', 'DIM1')

# Region file names the map copies (JavaMap.cs JavaWorld: r.<x>.<z>.mca).
$JavaRegionFilePattern = '^r\.-?[0-9]{1,7}\.-?[0-9]{1,7}\.mca$'

# Same length and the same first 8 KiB (the region header: chunk locations and save times change with every chunk written)?
# $false if either file is missing or cannot be read.
function Test-SameRegionFile([string]$a, [string]$b) {
  try {
    $fa = New-Object IO.FileInfo $a
    $fb = New-Object IO.FileInfo $b
    if (-not $fa.Exists -or -not $fb.Exists -or $fa.Length -ne $fb.Length) { return $false }
    $n = [int][math]::Min(8192, $fa.Length)
    $ba = New-Object byte[] $n
    $bb = New-Object byte[] $n
    foreach ($pair in @(@($a, $ba), @($b, $bb))) {
      $s = New-Object IO.FileStream($pair[0], [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete), 8192)
      try {
        $got = 0
        while ($got -lt $n) { $k = $s.Read($pair[1], $got, $n - $got); if ($k -le 0) { return $false }; $got += $k }
      } finally { $s.Dispose() }
    }
    for ($i = 0; $i -lt $n; $i++) { if ($ba[$i] -ne $bb[$i]) { return $false } }
    return $true
  } catch { return $false }
}

# Which answer of the save commands a server output line is: 'OffAck', 'Saving', 'FlushAck', 'OnAck', 'Failed' (keys of $LiveBackupJava),
# or $null. The whole message must be the text (optionally after "System chat: "), so a chat line can never look like one.
function Get-JavaSaveAnswer([string]$line) {
  $m = Get-JavaLogMessage $line
  if ($null -eq $m) { return $null }
  if ($m.StartsWith('System chat: ', [StringComparison]::Ordinal)) { $m = $m.Substring(13) }
  $m = $m.TrimEnd()
  foreach ($k in 'OffAck', 'Saving', 'FlushAck', 'OnAck', 'Failed') {
    foreach ($t in $LiveBackupJava[$k]) { if ($m -ceq $t) { return $k } }
  }
  return $null
}

# Is the line the answer for a player who is not there ("No entity was found")?
function Test-JavaNoEntity([string]$line) {
  $m = Get-JavaLogMessage $line
  return ($null -ne $m -and $m -cmatch '^(?:System chat: )?No entity was found')
}

# Commands that read a player's position and XP level (the answers are caught by the host, not logged), in the order of
# $JavaPositionFields; $null for an invalid name.
$JavaPositionFields = @('Pos', 'Dim', 'Rot', 'Xp')
function Get-JavaPositionCommands([string]$name) {
  if (-not (Test-JavaPlayerName $name)) { return $null }
  return @(('data get entity ' + $name + ' Pos'), ('data get entity ' + $name + ' Dimension'), ('data get entity ' + $name + ' Rotation'), ('data get entity ' + $name + ' XpLevel'))
}

# Position record like Bedrock's (positions.json): Dimension 0 overworld, 1 nether, 2 end; Yaw from the rotation; XpLevel (Java
# only; $null if not answered).
function New-JavaPositionRecord([string]$name, $pos, [string]$dimension, $rotation, $xp = $null) {
  if ($null -eq $pos -or @($pos).Count -lt 3) { return $null }
  $d = 0
  if ($dimension -and $JavaDimensions.ContainsKey($dimension)) { $d = $JavaDimensions[$dimension] }
  $yaw = 0
  if ($null -ne $rotation -and @($rotation).Count -ge 1) { $yaw = [math]::Round([double]$rotation[0]) }
  $level = $null
  if ($null -ne $xp -and @($xp).Count -ge 1 -and [double]@($xp)[0] -ge 0) { $level = [int][math]::Floor([double]@($xp)[0]) }
  return [ordered]@{ Name = $name; Dimension = $d; X = [math]::Round([double]$pos[0], 1); Y = [math]::Round([double]$pos[1], 1); Z = [math]::Round([double]$pos[2], 1); Yaw = $yaw; XpLevel = $level }
}

# Removes legacy colour codes ("§e") from a text; Java colours are set with the JSON "color" field instead.
function Remove-ColorCodes([string]$s) { return [regex]::Replace([string]$s, '§.', '') }

# tellraw command for everyone ('@a') or one player; the text is JSON-escaped (non-ASCII as \uXXXX); $null for an invalid
# target or an empty text. $color: a Minecraft colour name ('yellow', 'red', ...) or '' for none.
function Get-JavaTellrawCommand([string]$target, [string]$text, [string]$color = '') {
  if ($target -cne '@a' -and -not (Test-JavaPlayerName $target)) { return $null }
  $t = Remove-ColorCodes $text
  if ([string]::IsNullOrWhiteSpace($t)) { return $null }
  $c = ''
  if ($color -cmatch '^[a-z_]{1,20}$') { $c = ',"color":"' + $color + '"' }
  return ('tellraw ' + $target + ' {"text":"' + (ConvertTo-JsonEscaped $t) + '"' + $c + '}')
}

# Welcome command for a Java player (the same settings and placeholders as Bedrock); $null if off or the name is invalid.
function Get-JavaWelcomeCommand([string]$name, [int]$count, $settings) {
  if (-not $settings -or -not $settings.WelcomeEnabled) { return $null }
  if (-not (Test-JavaPlayerName $name)) { return $null }
  $template = [string]$settings.WelcomeText
  if (-not $template -or $template -ceq $DefaultWelcome -or $template -ceq $DefaultWelcomeEn) { $template = Get-DefaultWelcome }
  return (Get-JavaTellrawCommand $name ($template.Replace('{ad}', $name).Replace('{sayi}', [string]$count)) 'yellow')
}

# Is the token a JVM flag that may be passed on (Paper's recommended -XX flags only)?
function Test-JvmFlag([string]$s) { return ([string]$s -cmatch $JvmFlagPattern) }

# Arguments for java.exe (working directory: <root>\java). Memory: -Xms = -Xmx = $memoryMB. Flags not matching
# $JvmFlagPattern are dropped. The worlds live in java\worlds\<level-name> (26.x keeps the nether and the end inside it,
# under dimensions\; older versions use <level-name>_nether and _the_end next to it).
function Get-JavaArguments([int]$memoryMB, $flags) {
  $a = New-Object 'System.Collections.Generic.List[string]'
  $a.Add('-Xms' + $memoryMB + 'M'); $a.Add('-Xmx' + $memoryMB + 'M')
  foreach ($f in @($flags)) { if ($null -ne $f -and (Test-JvmFlag ([string]$f))) { $a.Add([string]$f) } }
  foreach ($x in '-Dfile.encoding=UTF-8', '-Dstdout.encoding=UTF-8', '-Dstderr.encoding=UTF-8', '-Dnet.kyori.ansi.colorLevel=none', '-jar', 'paper.jar', '--nogui', '--world-container', 'worlds') { $a.Add($x) }
  return , $a.ToArray()
}

# Command line from arguments (none of ours contain spaces or quotes; any that do is quoted).
function Join-ProcessArguments([string[]]$arguments) {
  (@($arguments) | ForEach-Object { if ($_ -match '[\s"]') { '"' + $_.Replace('"', '\"') + '"' } else { $_ } }) -join ' '
}

# Smallest LTS Java major version >= the minimum Paper needs; $null if none of the LTS versions is new enough.
function Get-RequiredJavaMajor([int]$minimum, $ltsVersions) {
  $best = $null
  foreach ($v in @($ltsVersions)) {
    $n = 0
    if (-not [int]::TryParse([string]$v, [ref]$n)) { continue }
    if ($n -ge $minimum -and ($null -eq $best -or $n -lt $best)) { $best = $n }
  }
  return $best
}

# Default server.properties for a new Java server (Java players only, allow-list on, no remote console or query port).
function Get-JavaDefaultProperties {
  [ordered]@{
    'server-port' = '25565'; 'motd' = ''; 'max-players' = '10'; 'white-list' = 'true'; 'enforce-whitelist' = 'true'
    'online-mode' = 'true'; 'view-distance' = '10'; 'simulation-distance' = '8'; 'spawn-protection' = '0'; 'level-name' = 'world'
    'enable-rcon' = 'false'; 'enable-query' = 'false'
  }
}

# Value escaped for a Java .properties file: non-ASCII as \uXXXX, backslash doubled, line breaks as \n.
function ConvertTo-PropertiesValue([string]$s) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in ([string]$s).ToCharArray()) {
    $c = [int]$ch
    if ($c -eq 92) { [void]$sb.Append('\\') }
    elseif ($c -eq 10) { [void]$sb.Append('\n') }
    elseif ($c -eq 13) { [void]$sb.Append('\r') }
    elseif ($c -lt 32 -or $c -gt 126) { [void]$sb.Append('\u' + $c.ToString('x4')) }
    else { [void]$sb.Append($ch) }
  }
  return $sb.ToString()
}

# Writes the default server.properties if the file does not exist yet (an existing file is never changed). Returns $true if written.
function Write-JavaDefaultProperties([string]$path, $values = $null) {
  if ([IO.File]::Exists($path)) { return $false }
  $d = Get-JavaDefaultProperties
  if ($values) { foreach ($k in $values.Keys) { $d[[string]$k] = [string]$values[$k] } }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("# Server settings (written by Minecraft Server Panel)`r`n")
  foreach ($k in $d.Keys) { [void]$sb.Append($k + '=' + (ConvertTo-PropertiesValue $d[$k]) + "`r`n") }
  $temp = $path + '.tmp'
  [IO.File]::WriteAllText($temp, $sb.ToString(), (New-Object Text.UTF8Encoding($false)))
  [IO.File]::Move($temp, $path)
  return $true
}

# eula.txt with eula=true: written only after the user ticked the EULA box in the panel (never silently).
function Write-JavaEula([string]$path) {
  $text = '# Minecraft EULA (' + $JavaEulaUrl + ') accepted by the user in Minecraft Server Panel on ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + "`r`neula=true`r`n"
  [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))
}

# Does eula.txt say eula=true?
function Test-JavaEula([string]$path) {
  try {
    if (-not [IO.File]::Exists($path)) { return $false }
    foreach ($s in [IO.File]::ReadAllLines($path)) { if ($s.Trim() -ceq 'eula=true') { return $true } }
  } catch { }
  return $false
}

# plugins\bStats\config.yml with "enabled: false" (privacy default: no usage statistics are sent). An existing file is kept.
function Write-BStatsDisabled([string]$javaDir) {
  $folder = [IO.Path]::Combine($javaDir, 'plugins', 'bStats')
  $file = Join-Path $folder 'config.yml'
  if ([IO.File]::Exists($file)) { return $false }
  [void][IO.Directory]::CreateDirectory($folder)
  [IO.File]::WriteAllText($file, "# Usage statistics turned off by Minecraft Server Panel.`r`nenabled: false`r`n", (New-Object Text.UTF8Encoding($false)))
  return $true
}

# paper.json (written by java-update.ps1): MinecraftVersion, Build, Sha256, JavaMajor, Flags, Runtime; $null if missing or invalid.
function Read-PaperInfo([string]$path = $PaperInfoFile) {
  try {
    if (-not [IO.File]::Exists($path)) { return $null }
    $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
    if ($j -isnot [Management.Automation.PSCustomObject] -or [string]$j.MinecraftVersion -cnotmatch '^[0-9A-Za-z.+-]{1,32}$') { return $null }
    return $j
  } catch { return $null }
}

# "Paper 26.3 #273" from paper.json; 'Paper' if unknown.
function Get-PaperVersionText($info) {
  if (-not $info) { return 'Paper' }
  $s = 'Paper ' + [string]$info.MinecraftVersion
  $b = 0
  if ([int]::TryParse([string]$info.Build, [ref]$b) -and $b -gt 0) { $s += ' #' + $b }
  return $s
}

# Where the server keeps usercache.json: Paper 26.x writes it into the world container (java\worlds\), older versions into java\.
function Get-JavaUserCachePath([string]$javaDir) {
  $p = Join-Path (Join-Path $javaDir 'worlds') 'usercache.json'
  if ([IO.File]::Exists($p)) { return $p }
  return (Join-Path $javaDir 'usercache.json')
}

# usercache.json (name -> uuid, written by the server): a case-insensitive name -> uuid table; empty if missing or invalid.
function Read-JavaUserCache([string]$path) {
  $h = @{}
  try {
    if (-not [IO.File]::Exists($path)) { return $h }
    $data = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
    foreach ($o in $data) {
      if ($o -and (Test-JavaPlayerName ([string]$o.name))) {
        $u = ConvertTo-JavaUuid ([string]$o.uuid)
        if ($u) { $h[[string]$o.name] = $u }
      }
    }
  } catch { }
  return $h
}
