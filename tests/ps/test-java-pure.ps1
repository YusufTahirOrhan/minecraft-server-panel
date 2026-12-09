# Java Edition (Paper) helpers of app\java.ps1 (scratch copy): log parsers (with chat spoof attempts), command builders,
# JVM arguments, offline player UUIDs, default server.properties, eula.txt, bStats. No processes, no network.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'java-pure'
. (Join-Path $fakeApp 'java.ps1')
$utf8n = New-Object Text.UTF8Encoding($false)

Check ($RootDir -eq $fakeRoot) 'java.ps1 loaded the scratch common.ps1'
Check (-not (Test-Path -LiteralPath $JavaDir) -and -not (Test-Path -LiteralPath $JavaStateDir)) 'loading java.ps1 created no folder'

# ---- log lines (Paper "[HH:mm:ss LEVEL]: msg"; vanilla "[HH:mm:ss] [thread/LEVEL]: msg"; ANSI colours) ----
$e = Get-JavaLogEvent '[12:00:01 INFO]: Done (12.345s)! For help, type "help"'
Check ($e.Kind -ceq 'ready') 'ready line (Paper format)'
Check ((Get-JavaLogEvent '[12:00:01] [Server thread/INFO]: Done (3,5s)! For help, type "help"').Kind -ceq 'ready') 'ready line (vanilla format, comma decimal)'
Check ((Get-JavaLogEvent ([char]27 + '[0m[12:00:01 INFO]: Done (1.0s)! For help, type "help"' + [char]27 + '[m')).Kind -ceq 'ready') 'ready line with ANSI codes'
$e = Get-JavaLogEvent '[12:01:00 INFO]: Steve_01 joined the game'
Check ($e.Kind -ceq 'join' -and $e.Name -ceq 'Steve_01') 'join line'
$e = Get-JavaLogEvent ('[12:01:00 INFO]: Alex left the game' + "`r")
Check ($e.Kind -ceq 'leave' -and $e.Name -ceq 'Alex') 'leave line (trailing CR)'
$e = Get-JavaLogEvent '[12:00:59 INFO]: UUID of player Alex is 0F1E2D3C-4B5A-6978-8796-a5b4c3d2e1f0'
Check ($e.Kind -ceq 'uuid' -and $e.Name -ceq 'Alex' -and $e.Uuid -ceq '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0') 'UUID line (normalized to lower case)'
$e = Get-JavaLogEvent '[12:00:59 INFO]: UUID of player Alex is 0f1e2d3c4b5a69788796a5b4c3d2e1f0'
Check ($e.Uuid -ceq '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0') 'UUID line without dashes'
$e = Get-JavaLogEvent '[12:02:00 INFO]: There are 2 of a max of 10 players online: Alex, Steve'
Check ($e.Kind -ceq 'list' -and $e.Count -eq 2 -and $e.Max -eq 10) 'list answer'
# Paper 26.x prefixes command answers with "System chat: " (seen on a real Paper 26.3 server)
$e = Get-JavaLogEvent '[13:43:06 INFO]: System chat: There are 0 of a max of 10 players online: '
Check ($e.Kind -ceq 'list' -and $e.Count -eq 0 -and $e.Max -eq 10) 'list answer (26.x System chat prefix)'
# Paper 26.3 #273 (lines from a real server): the join/leave messages only come as "System chat: ..." (which an op's /tellraw can
# also write), so the server's own connection lines count; the Floodgate line gives a Bedrock player's UUID.
$e = Get-JavaLogEvent '[21:20:39 INFO]: .Bluesuf9213[/192.168.1.64:0] logged in with entity id 102 at ([minecraft:overworld]-69.06557, 77.0, -46.77652)'
Check ($null -eq $e) 'Floodgate name without Geyser on: not a player name'
$e = Get-JavaLogEvent '[21:20:39 INFO]: Steve_01[/192.168.1.64:51234] logged in with entity id 102 at ([minecraft:overworld]-69.06557, 77.0, -46.77652)'
Check ($e.Kind -ceq 'join' -and $e.Name -ceq 'Steve_01') 'join from the "logged in with entity id" line (26.3)'
$e = Get-JavaLogEvent '[21:21:52 INFO]: Steve_01 lost connection: Disconnected'
Check ($e.Kind -ceq 'leave' -and $e.Name -ceq 'Steve_01') 'leave from the "lost connection" line (26.3)'
$e = Get-JavaLogEvent '[21:20:39 INFO]: [floodgate] Floodgate player logged in as Steve_01 joined (UUID: 00000000-0000-0000-0009-01FF74903CA1)'
Check ($e.Kind -ceq 'uuid' -and $e.Name -ceq 'Steve_01' -and $e.Uuid -ceq '00000000-0000-0000-0009-01ff74903ca1') 'UUID from the Floodgate line'
Check ($null -eq (Get-JavaLogEvent '[21:21:52 INFO]: [floodgate] Floodgate player logged in as Steve_01 disconnected')) 'Floodgate disconnect line: nothing'
# chat and other spoof attempts: never a join/leave/ready/list
$spoofs = @(
  '[12:03:00 INFO]: <Alex> Steve joined the game',
  '[12:03:00 INFO]: [Not Secure] <Alex> Steve left the game',
  '[12:03:00 INFO]: <Alex> Done (1.0s)! For help, type "help"',
  '[12:03:00 INFO]: * Alex joined the game',
  '[12:03:00 INFO]: [Alex] Steve joined the game',
  '[12:03:00 INFO]: Steve joined the game extra',
  '[12:03:00 INFO]: Steve joined the gamex',
  '[12:03:00 INFO]: ThisNameIsWayTooLong joined the game',
  '[12:03:00 INFO]: Ste ve joined the game',
  '[12:03:00 WARN]: Steve joined the game',
  '[12:03:00 INFO]:Steve joined the game',
  'Steve joined the game',
  '[12:03:00 INFO]: <Alex> There are 5 of a max of 10 players online',
  '[12:03:00 INFO]: <Alex> System chat: There are 5 of a max of 10 players online',
  '[12:03:00 INFO]: System chat: Steve joined the game',
  '[12:03:00 INFO]: System chat: Steve left the game',
  '[12:03:00 INFO]: <Alex> Steve[/1.2.3.4:5] logged in with entity id 1 at (x)',
  '[12:03:00 INFO]: System chat: Steve[/1.2.3.4:5] logged in with entity id 1 at (x)',
  '[12:03:00 INFO]: <Alex> Steve lost connection: x',
  '[12:03:00 INFO]: System chat: Steve lost connection: x',
  '[12:03:00 INFO]: Steve[1.2.3.4:5] logged in with entity id 1 at (x)',
  '[12:03:00 INFO]: <Alex> [floodgate] Floodgate player logged in as Steve joined (UUID: 00000000-0000-0000-0009-01ff74903ca1)',
  '[12:03:00 INFO]: System chat: [floodgate] Floodgate player logged in as Steve joined (UUID: 00000000-0000-0000-0009-01ff74903ca1)',
  '[12:03:00 INFO]: <Alex> UUID of player Steve is 0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0',
  '[12:03:00 INFO]: UUID of player Steve is not-a-uuid',
  '',
  $null
)
foreach ($s in $spoofs) { Check ($null -eq (Get-JavaLogEvent $s)) ('no event: ' + [string]$s) }

# ---- position answers ----
$d = Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: [12.5d, 64.0d, -301.25d]'
Check ($d.Name -ceq 'Alex' -and $d.Numbers.Count -eq 3 -and $d.Numbers[0] -eq 12.5 -and $d.Numbers[1] -eq 64 -and $d.Numbers[2] -eq -301.25) 'Pos answer'
$d = Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: [-90.5f, 12.0f]'
Check ($d.Numbers.Count -eq 2 -and $d.Numbers[0] -eq -90.5) 'Rotation answer'
$d = Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: "minecraft:the_nether"'
Check ($d.Name -ceq 'Alex' -and $d.Text -ceq 'minecraft:the_nether') 'Dimension answer'
$d = Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: [1.0E-4d, 2d, 3.0d]'
Check ($d.Numbers[0] -eq 0.0001 -and $d.Numbers[1] -eq 2) 'Pos answer with exponent and integer'
Check ($null -eq (Get-JavaEntityData '[12:04:00 INFO]: <Bob> Alex has the following entity data: [1d, 2d, 3d]')) 'chat cannot fake a position answer'
Check ($null -eq (Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: [a, b]')) 'non-number list refused'
$d = Get-JavaEntityData '[12:04:00 INFO]: System chat: Alex has the following entity data: 37'
Check ($d.Name -ceq 'Alex' -and $d.Numbers.Count -eq 1 -and $d.Numbers[0] -eq 37 -and $null -eq $d.Text) 'XpLevel answer (a single number)'
$d = Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: 2.5f'
Check ($d.Numbers.Count -eq 1 -and $d.Numbers[0] -eq 2.5) 'single number with a type suffix'
Check ($null -eq (Get-JavaEntityData '[12:04:00 INFO]: <Bob> Alex has the following entity data: 99')) 'chat cannot fake a level answer'
Check ($null -eq (Get-JavaEntityData '[12:04:00 INFO]: Alex has the following entity data: 12345678901234')) 'overlong number refused'
Check (Test-JavaNoEntity '[12:04:00 INFO]: No entity was found') 'no entity line'
Check (-not (Test-JavaNoEntity '[12:04:00 INFO]: <Alex> No entity was found')) 'no entity line: chat refused'
$d = Get-JavaEntityData '[12:04:00 INFO]: System chat: Alex has the following entity data: [12.5d, 64.0d, -301.25d]'
Check ($d.Name -ceq 'Alex' -and $d.Numbers.Count -eq 3) 'Pos answer (26.x System chat prefix)'
$d = Get-JavaEntityData '[12:04:00 INFO]: System chat: Alex has the following entity data: "minecraft:overworld"'
Check ($d.Text -ceq 'minecraft:overworld') 'Dimension answer (26.x System chat prefix)'
Check (Test-JavaNoEntity '[13:41:59 INFO]: System chat: No entity was found') 'no entity line (26.x System chat prefix)'
Check ($null -eq (Get-JavaEntityData '[12:04:00 INFO]: <Bob> System chat: Alex has the following entity data: [1d, 2d, 3d]')) 'chat cannot fake a 26.x position answer'
$r = New-JavaPositionRecord 'Alex' @(12.54, 64, -3.21) 'minecraft:the_end' @(-90.6, 0)
Check ($r.Name -ceq 'Alex' -and $r.Dimension -eq 2 -and $r.X -eq 12.5 -and $r.Y -eq 64 -and $r.Z -eq -3.2 -and $r.Yaw -eq -91) 'position record (end = 2, rounded)'
$r = New-JavaPositionRecord 'Alex' @(1, 2, 3) 'minecraft:overworld' @(0, 0) @(30)
Check ($r.XpLevel -eq 30 -and $null -eq (New-JavaPositionRecord 'Alex' @(1, 2, 3) 'minecraft:overworld' @(0, 0)).XpLevel -and $null -eq (New-JavaPositionRecord 'Alex' @(1, 2, 3) 'minecraft:overworld' $null @(-1)).XpLevel) 'position record: XpLevel (none or negative -> null)'
Check ((New-JavaPositionRecord 'Alex' @(1, 2, 3) 'mod:other' $null).Dimension -eq 0 -and $null -eq (New-JavaPositionRecord 'Alex' @(1, 2) $null $null)) 'position record: unknown dimension -> 0, short Pos -> none'
$c = Get-JavaPositionCommands 'Alex'
Check (($c -join '|') -ceq 'data get entity Alex Pos|data get entity Alex Dimension|data get entity Alex Rotation|data get entity Alex XpLevel') 'position commands'
Check ($null -eq (Get-JavaPositionCommands 'Al ex') -and $null -eq (Get-JavaPositionCommands '@a') -and $null -eq (Get-JavaPositionCommands 'a"b')) 'position commands: invalid names refused'

# ---- command builders ----
Check ((Get-JavaTellrawCommand '@a' 'Hello "you" \ there') -ceq 'tellraw @a {"text":"Hello \"you\" \\ there"}') 'tellraw @a escaped'
Check ((Get-JavaTellrawCommand '@a' ('§e[Server]§f Bye ' + [char]0x015F) 'red') -ceq 'tellraw @a {"text":"[Server] Bye \u015f","color":"red"}') 'tellraw: § codes removed, non-ASCII as \u, colour'
Check ((Get-JavaTellrawCommand 'Alex' 'hi') -ceq 'tellraw Alex {"text":"hi"}') 'tellraw to one player (name not quoted)'
Check ($null -eq (Get-JavaTellrawCommand '@e' 'x') -and $null -eq (Get-JavaTellrawCommand 'a b' 'x') -and $null -eq (Get-JavaTellrawCommand 'Alex' '§e')) 'tellraw: bad target / empty text refused'
Check ((Get-JavaTellrawCommand 'Alex' 'x' 'Red"') -ceq 'tellraw Alex {"text":"x"}') 'tellraw: invalid colour dropped'
$st = @{ WelcomeEnabled = $true; WelcomeText = 'Hi {ad}, {sayi} online' }
Check ((Get-JavaWelcomeCommand 'Alex' 3 $st) -ceq 'tellraw Alex {"text":"Hi Alex, 3 online","color":"yellow"}') 'welcome command'
Check ($null -eq (Get-JavaWelcomeCommand 'Alex' 3 @{ WelcomeEnabled = $false; WelcomeText = 'x' }) -and $null -eq (Get-JavaWelcomeCommand 'Al"ex' 3 $st)) 'welcome: off / invalid name -> none'

# ---- JVM arguments ----
$flags = @('-XX:+UseG1GC', '-XX:G1HeapRegionSize=8M', '-XX:MaxGCPauseMillis=200', '-XX:+ParallelRefProcEnabled', '-Dfoo=bar', '-XX:+Evil;calc', '-XX:Flag=a b', '--nogui', '-XX:OnOutOfMemoryError=cmd', '-jar', 'other.jar', $null, '')
$a = Get-JavaArguments 4096 $flags
$want = '-Xms4096M|-Xmx4096M|-XX:+UseG1GC|-XX:G1HeapRegionSize=8M|-XX:MaxGCPauseMillis=200|-XX:+ParallelRefProcEnabled|-XX:OnOutOfMemoryError=cmd|-Dfile.encoding=UTF-8|-Dstdout.encoding=UTF-8|-Dstderr.encoding=UTF-8|-Dnet.kyori.ansi.colorLevel=none|-jar|paper.jar|--nogui|--world-container|worlds'
Check (($a -join '|') -ceq $want) ('JVM arguments: memory, only -XX flags matching the pattern, encodings, jar, world container: ' + ($a -join '|'))
Check (-not (Test-JvmFlag '-XX:OnOutOfMemoryError=cmd /c calc') -and -not (Test-JvmFlag '-XX:+A&B') -and (Test-JvmFlag '-XX:-UseBiasedLocking') -and -not (Test-JvmFlag '-Xmx99G')) 'JVM flag pattern'
Check ((Join-ProcessArguments @('-a', 'b c', 'd"e')) -ceq '-a "b c" "d\"e"') 'command line joining'
Check ((Get-JavaArguments 2048 $null).Count -eq 11) 'JVM arguments without flags'

# ---- offline UUIDs (Java UUID.nameUUIDFromBytes("OfflinePlayer:" + name)) ----
Check ((Get-OfflinePlayerUuid 'Notch') -ceq 'b50ad385-829d-3141-a216-7e7d7539ba7f') 'offline UUID: Notch (known vector)'
$u = Get-OfflinePlayerUuid 'Steve'
$md5 = [Security.Cryptography.MD5]::Create(); $h = $md5.ComputeHash($utf8n.GetBytes('OfflinePlayer:Steve')); $md5.Dispose()
$h[6] = ($h[6] -band 0x0f) -bor 0x30; $h[8] = ($h[8] -band 0x3f) -bor 0x80
$hex = -join ($h | ForEach-Object { $_.ToString('x2') })
Check ($u -ceq ($hex.Substring(0, 8) + '-' + $hex.Substring(8, 4) + '-' + $hex.Substring(12, 4) + '-' + $hex.Substring(16, 4) + '-' + $hex.Substring(20))) 'offline UUID: Steve = MD5 v3'
Check ($u.Substring(14, 1) -ceq '3' -and '89ab'.Contains($u.Substring(19, 1))) 'offline UUID: version 3, IETF variant'
Check ((Get-OfflinePlayerUuid 'steve') -cne $u) 'offline UUID: case-sensitive'
Check ($null -eq (Get-OfflinePlayerUuid 'a b') -and $null -eq (Get-OfflinePlayerUuid '') -and $null -eq (Get-OfflinePlayerUuid ('x' * 17))) 'offline UUID: invalid names'
Check ((ConvertTo-JavaUuid 'ABCDEF0123456789ABCDEF0123456789') -ceq 'abcdef01-2345-6789-abcd-ef0123456789' -and $null -eq (ConvertTo-JavaUuid 'xyz')) 'UUID normalization'

# ---- names ----
foreach ($n in 'A', 'Steve', 'a_b_9', ('x' * 16)) { Check (Test-JavaPlayerName $n) ('valid name ' + $n) }
foreach ($n in '', ' ', 'a b', ('x' * 17), 'a"b', 'a\b', '@a', [string][char]0x15F, 'a;b', "a`nb") { Check (-not (Test-JavaPlayerName $n)) ('invalid name [' + $n.Replace("`n", '<LF>') + ']') }

# ---- required Java version ----
Check ((Get-RequiredJavaMajor 21 @(8, 11, 17, 21, 25)) -eq 21 -and (Get-RequiredJavaMajor 22 @(8, 11, 17, 21, 25)) -eq 25 -and (Get-RequiredJavaMajor 25 @(25, 21)) -eq 25 -and $null -eq (Get-RequiredJavaMajor 26 @(8, 25)) -and (Get-RequiredJavaMajor 17 @('x', 17)) -eq 17) 'smallest LTS >= minimum'

# ---- server.properties / eula / bStats ----
$jd = Join-Path $work 'javadir'
[void][IO.Directory]::CreateDirectory($jd)
$pf = Join-Path $jd 'server.properties'
Check (Write-JavaDefaultProperties $pf @{ motd = ('Sunucu ' + [char]0x015E + '\x') }) 'default properties written'
$text = [IO.File]::ReadAllText($pf)
foreach ($kv in @('server-port=25565', 'max-players=10', 'white-list=true', 'enforce-whitelist=true', 'online-mode=true', 'view-distance=10', 'simulation-distance=8', 'spawn-protection=0', 'level-name=world', 'enable-rcon=false', 'enable-query=false', 'motd=Sunucu \u015e\\x')) {
  Check ($text.Contains("`r`n" + $kv + "`r`n")) ('default property ' + $kv)
}
Check (@([IO.File]::ReadAllBytes($pf) | Where-Object { $_ -gt 126 }).Count -eq 0) 'properties file is pure ASCII (non-ASCII as \uXXXX)'
[IO.File]::WriteAllText($pf, "level-name=Mine`r`n", $utf8n)
Check (-not (Write-JavaDefaultProperties $pf) -and [IO.File]::ReadAllText($pf) -ceq "level-name=Mine`r`n") 'existing server.properties never overwritten'
$ef = Join-Path $jd 'eula.txt'
Check (-not (Test-JavaEula $ef)) 'no eula.txt -> not accepted'
[IO.File]::WriteAllText($ef, "eula=false`r`n", $utf8n)
Check (-not (Test-JavaEula $ef)) 'eula=false -> not accepted'
Write-JavaEula $ef
Check ((Test-JavaEula $ef) -and ([IO.File]::ReadAllText($ef)).Contains('https://aka.ms/MinecraftEULA')) 'eula written: eula=true with the EULA link'
Check (Write-BStatsDisabled $jd) 'bStats config written'
Check (([IO.File]::ReadAllText([IO.Path]::Combine($jd, 'plugins', 'bStats', 'config.yml'))).Contains("`r`nenabled: false`r`n")) 'bStats: enabled: false'
Check (-not (Write-BStatsDisabled $jd)) 'bStats: existing config kept'
$uc = Join-Path $jd 'usercache.json'
[IO.File]::WriteAllText($uc, '[{"name":"Alex","uuid":"0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0","expiresOn":"x"},{"name":"bad name","uuid":"0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0"},{"name":"Bob","uuid":"nope"}]', $utf8n)
$c = Read-JavaUserCache $uc
Check ($c.Count -eq 1 -and $c['alex'] -ceq '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0') 'usercache: valid entries only, case-insensitive names'
[IO.File]::WriteAllText($uc, '{broken', $utf8n)
Check ((Read-JavaUserCache $uc).Count -eq 0 -and (Read-JavaUserCache (Join-Path $jd 'none.json')).Count -eq 0) 'usercache: broken / missing -> empty'
Check ((Get-JavaUserCachePath $jd) -ceq $uc) 'usercache path: java\usercache.json when worlds\ has none (older versions)'
[void][IO.Directory]::CreateDirectory((Join-Path $jd 'worlds'))
[IO.File]::WriteAllText((Join-Path $jd 'worlds\usercache.json'), '[]', $utf8n)
Check ((Get-JavaUserCachePath $jd) -ceq (Join-Path $jd 'worlds\usercache.json')) 'usercache path: java\worlds\usercache.json first (Paper 26.x)'

# ---- Geyser + Floodgate: Bedrock players' names (".Steve") only while Geyser is on ----
Set-JavaBedrockPrefix $null
Check ($null -eq (Get-JavaLogEvent '[12:01:00 INFO]: .Steve joined the game') -and -not (Test-JavaPlayerName '.Steve') -and -not (Test-BedrockPlayerName '.Steve')) 'Geyser off: a Floodgate name is not a player name (no join, not accepted)'
Set-JavaBedrockPrefix '.'
$e = Get-JavaLogEvent '[12:01:00 INFO]: .Steve_Phone joined the game'
Check ($e.Kind -ceq 'join' -and $e.Name -ceq '.Steve_Phone') 'Geyser on: Floodgate join line'
$e = Get-JavaLogEvent '[12:01:00 INFO]: UUID of player .Steve is 00000000-0000-0000-0009-01f64f65c7c3'
Check ($e.Kind -ceq 'uuid' -and $e.Name -ceq '.Steve' -and $e.Uuid -ceq '00000000-0000-0000-0009-01f64f65c7c3') 'Geyser on: Floodgate UUID line (0...0 + XUID)'
Check ((Get-JavaLogEvent '[12:09:00 INFO]: .Steve left the game').Kind -ceq 'leave') 'Geyser on: Floodgate leave line'
Check ((Get-JavaLogEvent '[12:01:00 INFO]: Alex joined the game').Name -ceq 'Alex') 'Geyser on: Java names still work'
foreach ($line in '[12:03:00 INFO]: <.Steve> .Bob joined the game', '[12:03:00 INFO]: [Not Secure] <Alex> .Bob joined the game', '[12:03:00 INFO]: ..Bob joined the game',
                  '[12:03:00 INFO]: .ThisNameIsTooLong joined the game', '[12:03:00 INFO]: !Bob joined the game', '[12:03:00 INFO]: . joined the game', '[12:03:00 INFO]: .Bo b joined the game') {
  Check ($null -eq (Get-JavaLogEvent $line)) ('Geyser on, not a join: ' + $line)
}
Check ((Test-JavaPlayerName '.Steve') -and (Test-BedrockPlayerName '.Abcdefghijklmno') -and -not (Test-BedrockPlayerName '.Abcdefghijklmnop') -and -not (Test-BedrockPlayerName 'Steve') -and -not (Test-JavaPlayerName '.Ste ve') -and -not (Test-JavaPlayerName '.Steve"x')) 'Floodgate names: prefix + 1-15 letters, digits or _ (16 in all)'
$d = Get-JavaEntityData '[12:00:00 INFO]: System chat: .Steve has the following entity data: [1.5d, 64.0d, -3.25d]'
Check ($d.Name -ceq '.Steve' -and $d.Numbers.Count -eq 3) 'position answer for a Floodgate name'
Check ((Get-JavaTellrawCommand '.Steve' 'Hi') -ceq 'tellraw .Steve {"text":"Hi"}' -and (Get-JavaPositionCommands '.Steve')[0] -ceq 'data get entity .Steve Pos') 'commands for a Floodgate name (no quotes)'
Set-JavaBedrockPrefix '*'
Check ((Get-JavaLogEvent '[12:01:00 INFO]: *Kim joined the game').Name -ceq '*Kim' -and $null -eq (Get-JavaLogEvent '[12:01:00 INFO]: .Kim joined the game')) 'another valid prefix (*) is used exactly'
foreach ($bad in 'ab', '_', ' ', '"', '.....', '') { Set-JavaBedrockPrefix $bad; Check ($null -eq $script:JavaBedrockPrefix) ('prefix "' + $bad + '" not accepted') }
$gd = Join-Path $work 'geyser-java'
[void][IO.Directory]::CreateDirectory($gd)
Check ((Get-FloodgatePrefix $gd) -ceq '.') 'Floodgate prefix: "." when config.yml is missing (Floodgate default)'
[void][IO.Directory]::CreateDirectory((Join-Path $gd 'plugins\floodgate'))
$fc = Join-Path $gd 'plugins\floodgate\config.yml'
foreach ($c in @(@('username-prefix: "."', '.'), @("username-prefix: '*'", '*'), @('username-prefix: ~', '~'), @('username-prefix: "bedrock_"', $null), @('username-prefix: ""', $null), @('key-file-name: key.pem', '.'))) {
  [IO.File]::WriteAllText($fc, "# test`r`n" + $c[0] + "`r`nreplace-spaces: true`r`n", $utf8n)
  $got = Get-FloodgatePrefix $gd
  Check ($got -ceq $c[1]) ('Floodgate prefix from "' + $c[0] + '" -> ' + $(if ($null -eq $c[1]) { 'not usable' } else { $c[1] }))
}
Check (-not (Test-GeyserInstalled $gd)) 'Test-GeyserInstalled: false without the jars'
[IO.File]::WriteAllBytes((Join-Path $gd 'plugins\Geyser-Spigot.jar'), [byte[]](1))
Check (-not (Test-GeyserInstalled $gd)) 'Test-GeyserInstalled: false with only Geyser'
[IO.File]::WriteAllBytes((Join-Path $gd 'plugins\floodgate-spigot.jar'), [byte[]](1))
Check ((Test-GeyserInstalled $gd)) 'Test-GeyserInstalled: true with both jars'
Check ((Write-GeyserConfig $gd) -and [IO.File]::ReadAllText((Join-Path $gd 'plugins\Geyser-Spigot\config.yml')).Contains('auth-type: floodgate') -and -not (Write-GeyserConfig $gd)) 'Geyser config.yml written once, never overwritten'
Set-JavaBedrockPrefix $null
# the setting
[IO.File]::WriteAllText($ManagementSettingsFile, '{"JavaGeyserEnabled":true}', $utf8n)
Check ((Get-ManagementSettings).JavaGeyserEnabled -eq $true) 'JavaGeyserEnabled true read from the file'
foreach ($v in '"true"', '1', 'null') { [IO.File]::WriteAllText($ManagementSettingsFile, '{"JavaGeyserEnabled":' + $v + '}', $utf8n); Check ((Get-ManagementSettings).JavaGeyserEnabled -eq $false) ('JavaGeyserEnabled ' + $v + ' -> off') }
[IO.File]::Delete($ManagementSettingsFile)
Check ((Get-ManagementSettings).JavaGeyserEnabled -eq $false) 'JavaGeyserEnabled off when missing'

Write-Outcome
