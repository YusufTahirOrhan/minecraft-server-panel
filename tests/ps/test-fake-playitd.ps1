# Integration test with a FAKE playitd.exe (own C# test double compiled into the scratch install; not playit software):
# real process start/stop code of the host, Playit-Ipc over a real pipe from this and a child process, leftover
# cleanup (host, internet.ps1 -Islem Sifirla, stop.ps1). Every process is a scratch-path fake; all are killed at the end.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'fake-playitd'
. (Join-Path $fakeApp 'internet.ps1')
if ($InternetDataDir -ne $dataPath -or $PlayitPipeName -ne $testPipe) { throw 'scratch paths not in use' }

$sourceText = @'
using System;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Threading;
public static class SahtePlayitd {
  static string Arg(string[] a, string ad) { for (int i = 0; i < a.Length - 1; i++) if (a[i] == ad) return a[i + 1]; return null; }
  public static int Main(string[] args) {
    string kayit = Environment.GetEnvironmentVariable("FAKE_PLAYITD_LOG");
    string mod = Environment.GetEnvironmentVariable("FAKE_PLAYITD_MODE") ?? "normal";
    string stdin = "?";
    try { stdin = Console.In.Read() == -1 ? "eof" : "veri"; } catch (Exception e) { stdin = "hata:" + e.GetType().Name; }
    if (!string.IsNullOrEmpty(kayit)) File.WriteAllText(kayit, "ARGS=" + Environment.CommandLine + "\nCWD=" + Environment.CurrentDirectory + "\nAPI_BASE=" + Environment.GetEnvironmentVariable("API_BASE") + "\nSTDIN=" + stdin + "\n", new UTF8Encoding(false));
    var hata = new StreamWriter(Console.OpenStandardError(), new UTF8Encoding(false)); hata.AutoFlush = true;
    hata.WriteLine("sahte playitd basladi");
    hata.WriteLine("ikinci satir \u011f\u00fc\u015f");
    if (mod == "cik") return 7;
    string soket = Arg(args, "--socket-path");
    if (mod == "sagir" || soket == null) { Thread.Sleep(Timeout.Infinite); return 0; }
    string ad = soket.StartsWith(@"\\.\pipe\") ? soket.Substring(9) : soket;
    var utf8 = new UTF8Encoding(false);
    while (true) {
      using (var srv = new NamedPipeServerStream(ad, PipeDirection.InOut, 4, PipeTransmissionMode.Byte, PipeOptions.None)) {
        srv.WaitForConnection();
        var w = new StreamWriter(srv, utf8); w.NewLine = "\n"; w.AutoFlush = true;
        var r = new StreamReader(srv, utf8);
        try {
          w.WriteLine("{\"message_kind\":\"hello\",\"data\":{\"protocol\":{\"ipc_version\":3,\"min_supported_ipc_version\":3}}}");
          string istek = r.ReadLine();
          if (istek == null) continue;
          if (istek.Contains("\"type\":\"stop\"")) {
            w.WriteLine("{\"message_kind\":\"response\",\"data\":{\"ipc_version\":3,\"request_id\":1,\"response\":{\"type\":\"stop\",\"data\":{\"accepted\":true,\"message\":\"shutdown requested\"}}}}");
            Thread.Sleep(200);
            hata.WriteLine("durduruluyor");
            return 0;
          }
          w.WriteLine("{\"message_kind\":\"response\",\"data\":{\"ipc_version\":3,\"request_id\":1,\"response\":{\"type\":\"state\",\"data\":{\"state\":\"running\",\"data\":{\"version\":\"2.1.0\",\"tunnels\":[{\"id\":\"t-1\",\"display_address\":\"sahte.gl.joinmc.link:19132\",\"destination\":\"127.0.0.1:19132\",\"is_disabled\":false,\"disabled_reason\":null}],\"pending_tunnels\":[],\"notices\":[],\"agent_id\":\"0a1b2c3d-1111-2222-3333-444455556666\"}}}}}");
          srv.WaitForPipeDrain();
          Thread.Sleep(50);
        } catch (IOException) { }
      }
    }
  }
}
'@
New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null
Add-Type -TypeDefinition $sourceText -OutputAssembly $PlayitExe -OutputType ConsoleApplication -ReferencedAssemblies System.Core
Check (Test-Path -LiteralPath $PlayitExe) ('fake playitd compiled into the scratch install: ' + $PlayitExe)
$recordFile = Join-Path $work 'sahte-kayit.txt'
$env:FAKE_PLAYITD_LOG = $recordFile
$env:FAKE_PLAYITD_MODE = 'normal'
$secretValue = -join (1..32 | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
Write-SecretKey $secretValue
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`nallow-list=true`r`n", (New-Object Text.UTF8Encoding($false)))
# the panel's settings file (the host re-reads it when playitd exits)
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
# a copy of the fake at another path = a playitd "from another install folder" (same per-user pipe name)
$otherFolder = Join-Path $work 'baska kurulum [2]'
New-Item -ItemType Directory -Path $otherFolder -Force | Out-Null
$otherExe = Join-Path $otherFolder 'playitd.exe'
Copy-Item -LiteralPath $PlayitExe -Destination $otherExe

function Start-FakePlayitd([string]$GameMode, [string]$exe = $PlayitExe) {
  $env:FAKE_PLAYITD_MODE = $GameMode
  $psi = New-Object System.Diagnostics.ProcessStartInfo($exe)
  $psi.Arguments = '--secret-path "' + $PlayitToml + '" --socket-path \\.\pipe\' + $PlayitPipeName
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $true; $psi.RedirectStandardError = $true
  $s = [System.Diagnostics.Process]::Start($psi)
  $s.StandardInput.Close()
  Start-Sleep -Milliseconds 300
  return $s
}
function Stop-AllFakePlayitd { foreach ($s in @(Get-Process -Name 'playitd' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $PlayitExe -or $_.Path -ieq $otherExe })) { try { $s.Kill(); [void]$s.WaitForExit(3000) } catch { } } }

try {
  # ---- host functions with the real process/IPC code; only durum.json / BDS stdin are stubbed ----
  $e = $null; $t = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$t, [ref]$e)
  foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
  foreach ($s in $ast.EndBlock.Statements) {
    if ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left.Extent.Text -notin '$created', '$mutex', '$ErrorActionPreference') { . ([scriptblock]::Create($s.Extent.Text)) }
  }
  $script:internetLoaded = $true
  $script:writer = New-Object System.IO.StringWriter
  $script:rawItems = New-Object System.Collections.Generic.List[string]
  function Send-ServerInputRaw([string]$command) { $script:rawItems.Add($command) }
  function Write-Status($d) { }
  function Get-LocalIPs { '192.168.1.10' }
  function Get-Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
  $script:p = [pscustomobject]@{ HasExited = $false }
  $script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $true; WelcomeText = $DefaultWelcome; InternetEnabled = $true; PhoneAccess = $false }
  $script:status = [ordered]@{ Status = 'starting'; Ready = $null; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 60; IdleSince = $null; Internet = (New-InternetStatus) }
  $script:shutdown = $null

  # ---- start on "Server started." (tunnel id known: created/verified by an earlier Tunel child) ----
  $inner0 = New-InternetState; $inner0.TunnelId = 't-1'; Write-InternetState $inner0
  Receive-ServerLine '[2026-12-06 10:00:00:000 INFO] Server started.'
  $proc = $script:playit
  $tracker = [System.Diagnostics.Process]::GetProcessById($proc.Id)   # own handle: Internet-Durdur disposes the host's object
  [void]$tracker.Handle
  Check ($proc -is [System.Diagnostics.Process] -and -not $proc.HasExited -and $status.Internet.Status -ceq 'connecting') 'Server started -> real playitd process (fake) started'
  Check (@(Get-PlayitProcesses).Count -eq 1 -and @(Get-PlayitProcesses)[0].Id -eq $proc.Id) 'Playit-Surecleri finds it by full path'
  Check ($null -ne $script:jobObject -and $script:jobObject -ne [IntPtr]::Zero -and @(Get-Messages | Where-Object { $_ -like 'WARNING: playit aracı yönetim sürecine bağlanamadı*' }).Count -eq 0) 'ps-7: playitd assigned to the host''s kill-on-close job object'
  $end = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $end -and $status.Internet.Status -cne 'on') { Invoke-InternetPoll $true; if ($status.Internet.Status -cne 'on') { Start-Sleep -Milliseconds 300 } }
  Check ($status.Internet.Status -ceq 'on' -and $status.Internet.Address -ceq 'sahte.gl.joinmc.link' -and $status.Internet.Port -eq 19132) ('IPC over the real pipe -> acik ' + $status.Internet.Address)
  $record = [IO.File]::ReadAllText($recordFile)
  Write-Host ('      record: ' + ($record -replace "`n", ' | '))
  $expectedValue = '--secret-path "' + $PlayitToml + '" --socket-path \\.\pipe\' + $testPipe + ' --log-path "' + $PlayitLogFile + '"'
  Check ($record.Contains($expectedValue) -and -not $record.Contains($secretValue)) 'playitd command line as specified; secret not on it'
  Check ($record -match ('(?m)^CWD=' + [regex]::Escape($InternetDataDir) + '$') -and $record -match '(?m)^API_BASE=https://api\.playit\.gg$' -and $record -match '(?m)^STDIN=(eof|veri)$') 'working dir = data folder, API_BASE pinned, stdin closed at once (fake did not block on stdin)'
  Invoke-InternetPoll $true
  $m = Get-Messages
  Check ($m -ccontains '[playit] sahte playitd basladi' -and $m -ccontains ('[playit] ikinci satir ' + [char]0x011F + [char]0x00FC + [char]0x015F)) 'playitd stderr copied to the host log with [playit] prefix (UTF-8)'
  Check ((Read-InternetState).LastAddress -ceq 'sahte.gl.joinmc.link' -and (Read-InternetState).TunnelId -ceq 't-1') 'internet.json SonAdres + TunelId'

  # ---- internet.ps1 -Islem Tunel child talks to the same playitd over IPC (agent id), API on a closed port ----
  $tc = Start-TunnelProcess
  [void]$tc.WaitForExit(60000)
  $inner = Read-InternetState
  Check ($tc.ExitCode -eq 1 -and $inner.AgentId -ceq '0a1b2c3d-1111-2222-3333-444455556666' -and $inner.RejectionMessage -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin." -and $inner.LastAddress -ceq 'sahte.gl.joinmc.link') ('Tunel child: agent id via IPC from another process, network error -> exit ' + $tc.ExitCode)
  $tc.Dispose()

  # ---- stop (IPC stop) ----
  $sw = [Diagnostics.Stopwatch]::StartNew()
  Stop-Internet
  $sw.Stop()
  $m = Get-Messages
  Check ($tracker.HasExited -and $tracker.ExitCode -eq 0 -and $null -eq $script:playit -and $status.Internet.Status -ceq 'off' -and @(Get-PlayitProcesses).Count -eq 0) ('Internet-Durdur -> IPC stop accepted, exit 0 in ' + $sw.ElapsedMilliseconds + ' ms, kapali')
  Check ($m -ccontains 'playit aracı kapatıldı.' -and $m -ccontains '[playit] durduruluyor') 'stop logged, last stderr line drained'

  # ---- playitd exits on its own ----
  $env:FAKE_PLAYITD_MODE = 'cik'
  $script:playitAgainCount = 0
  Start-Internet
  Start-Sleep -Milliseconds 1500
  Invoke-InternetPoll $true
  Check ($status.Internet.Status -ceq 'error' -and $status.Internet.Message -ceq 'playit aracı beklenmedik şekilde kapandı (çıkış kodu 7).' -and $null -ne $script:playitAgainTime) 'playitd exit code 7 -> hata, restart scheduled'
  $script:playitAgainTime = $null

  # ---- playitd that never answers IPC ----
  $env:FAKE_PLAYITD_MODE = 'sagir'
  Stop-Internet
  Start-Internet
  $deafProc = [System.Diagnostics.Process]::GetProcessById($script:playit.Id)
  [void]$deafProc.Handle
  Invoke-InternetPoll $true
  Check ($status.Internet.Status -ceq 'connecting') 'no IPC yet -> baslatiliyor'
  $script:playitStart = (Get-Date).AddSeconds(-61)
  $sw = [Diagnostics.Stopwatch]::StartNew(); Invoke-InternetPoll $true; $sw.Stop()
  Check ($status.Internet.Message -ceq 'playit aracına bağlanılamadı.' -and $sw.ElapsedMilliseconds -lt 2500) ('IPC unreachable for 60 s -> hata; poll blocked ' + $sw.ElapsedMilliseconds + ' ms')
  $sw = [Diagnostics.Stopwatch]::StartNew(); Stop-Internet; $sw.Stop()
  Check ($deafProc.HasExited -and $status.Internet.Status -ceq 'off' -and @(Get-PlayitProcesses).Count -eq 0) ('deaf playitd -> killed after the 10 s wait (' + $sw.ElapsedMilliseconds + ' ms)')

  # ---- leftovers from a crashed session ----
  $leftover = Start-FakePlayitd 'normal'
  $script:writer = New-Object System.IO.StringWriter
  Clear-PlayitLeftovers
  Check ($leftover.HasExited -and (Get-Messages) -ccontains 'Önceden kalan playit aracı kapatıldı (1 süreç).') 'host: leftover playitd stopped via IPC and logged'
  # ps-19: a playitd from another folder holds the per-user pipe (not found by path)
  $sw = [Diagnostics.Stopwatch]::StartNew(); $missingCount = Test-PlayitPipe; $sw.Stop()
  Check (-not $missingCount -and $sw.ElapsedMilliseconds -lt 1500) ('ps-19: no pipe -> Playit-Boru-Var false (' + $sw.ElapsedMilliseconds + ' ms)')
  $otherOne = Start-FakePlayitd 'normal' $otherExe
  Check ((Test-PlayitPipe) -and @(Get-PlayitProcesses).Count -eq 0) 'ps-19: foreign playitd -> pipe seen, not matched by path'
  $sw = [Diagnostics.Stopwatch]::StartNew(); $n = Stop-PlayitLeftovers 5000; $sw.Stop()
  Check ($n -eq 1 -and $otherOne.HasExited -and -not (Test-PlayitPipe)) ('ps-19: Playit-Artiklari-Durdur stops it via IPC and waits for the pipe to close (' + $sw.ElapsedMilliseconds + ' ms)')
  $otherOne = Start-FakePlayitd 'normal' $otherExe
  $script:writer = New-Object System.IO.StringWriter
  $status.Internet = New-InternetStatus
  Start-Internet
  $newOne = $script:playit
  Check ($otherOne.HasExited -and $null -ne $newOne -and (Get-Messages) -ccontains 'Önceden kalan playit aracı kapatıldı (1 süreç).' -and $status.Internet.Status -ceq 'connecting') 'ps-19: host start stops the foreign playitd first, then starts its own'
  Stop-Internet
  $leftover = Start-FakePlayitd 'sagir'
  $sw = [Diagnostics.Stopwatch]::StartNew(); $n = Stop-PlayitLeftovers 2000; $sw.Stop()
  Check ($n -eq 1 -and $leftover.HasExited -and $sw.ElapsedMilliseconds -lt 6000) ('deaf leftover -> killed after the wait (' + $sw.ElapsedMilliseconds + ' ms)')

  # ---- stop.ps1 Playit-Kalanlari-Kapat (extracted from the scratch copy) ----
  $ka = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'stop.ps1'), [ref]$t, [ref]$e)
  Check (@($e).Count -eq 0) 'stop.ps1 copy parses'
  foreach ($f in $ka.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Stop-RemainingPlayit' }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
  $n0 = Stop-RemainingPlayit
  $leftover = Start-FakePlayitd 'normal'
  $outputText = Stop-RemainingPlayit 6>&1
  $n1 = @($outputText | Where-Object { $_ -is [int] })
  $printed = @($outputText | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
  Check ($n0 -eq 0 -and $n1.Count -eq 1 -and $n1[0] -eq 1 -and $leftover.HasExited -and ($printed -join '|') -ceq 'Arka planda kalan playit aracı (internetten katılım) kapatıldı.') ('stop.ps1: none -> 0; one leftover -> stopped, returns 1, message: ' + ($printed -join '|'))
  $otherOne = Start-FakePlayitd 'normal' $otherExe
  $outputText = Stop-RemainingPlayit 6>&1
  $n2 = @($outputText | Where-Object { $_ -is [int] })
  Check ($n2.Count -eq 1 -and $n2[0] -eq 1 -and $otherOne.HasExited) 'ps-19: stop.ps1 also stops a playitd from another folder (pipe)'

  # ---- Islem-Sifirla / Islem-Indir with a running playitd of this install ----
  $runningOne = Start-FakePlayitd 'normal'
  $k = Invoke-DownloadOperation
  Check ($k -eq 1 -and ([IO.File]::ReadAllText($SetupFile) | ConvertFrom-Json).Message -ceq 'İnternetten katılım açıkken araç değiştirilemez.' -and -not $runningOne.HasExited) 'Indir refused while this install''s playitd runs (path match)'
  $k = Invoke-ResetOperation
  Check ($k -eq 0 -and $runningOne.HasExited -and -not (Test-Path -LiteralPath $PlayitToml) -and (Test-Path -LiteralPath $PlayitExe)) 'Sifirla stops the running playitd, deletes the key, keeps playitd.exe'
} finally {
  Stop-AllFakePlayitd
  Remove-Item Env:\FAKE_PLAYITD_LOG, Env:\FAKE_PLAYITD_MODE -ErrorAction SilentlyContinue
}
Check (@(Get-Process -Name 'playitd' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $PlayitExe }).Count -eq 0) 'no fake playitd left running'
Write-Outcome
