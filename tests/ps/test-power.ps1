# Power settings at host start / shutdown (ps-1, ps-8 inputs), Restore-PowerSettings with LidPlan, Get-ManagementSettings -Strict
# (ps-12), Write-Status gap-free replace (ps-13) and New-Backup -Keep (ps-10).
# MinecraftServerPanel.PowerApi and MinecraftServerPanel.SessionEnd are FAKE types compiled into this test process before
# common.ps1 is loaded, so Initialize-PowerApi / Initialize-HelperTypes keep them: the real power settings of this computer
# are never read or written.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'power'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
namespace MinecraftServerPanel {
  public static class PowerApi {
    public static Guid Active = new Guid("381b4222-f694-41f0-9685-ff5bb260df2e");
    public static bool ActiveFails = false;
    public static HashSet<Guid> Missing = new HashSet<Guid>();
    public static Dictionary<Guid, uint> Lid = new Dictionary<Guid, uint>();
    public static List<string> Log = new List<string>();
    public static Guid ActivePlan() { if (ActiveFails) throw new Win32Exception(5); return Active; }
    public static void SetActivePlan(Guid p) { if (Missing.Contains(p)) throw new Win32Exception(2); Active = p; Log.Add("sec " + p); }
    public static uint ReadAcValue(Guid p, Guid a, Guid s) { if (Missing.Contains(p)) throw new Win32Exception(2); uint v; return Lid.TryGetValue(p, out v) ? v : 1u; }
    public static void WriteAcValue(Guid p, Guid a, Guid s, uint d) { if (Missing.Contains(p)) throw new Win32Exception(2); Lid[p] = d; Log.Add("yaz " + p + " " + d); }
    public static bool PreventSleep() { Log.Add("uyku"); return true; }
    public static void AllowSleep() { Log.Add("serbest"); }
  }
  public static class SessionEnd {
    public static List<string> Log = new List<string>();
    public static bool Ending { get { return false; } }
    public static string[] Events { get { return new string[0]; } }
    public static void SavePowerState(Guid plan, Guid alt, Guid setting, long lid, string previous) { Log.Add("guc " + plan + " " + lid + " " + previous); }
    public static bool Start(string className) { Log.Add("baslat"); return true; }
    public static void SetServer(Process p) { Log.Add("sunucu"); }
  }
}
'@
. (Join-Path $fakeApp 'internet.ps1')
$HP = $PlanHighPerformance
$Balanced = [Guid]'381b4222-f694-41f0-9685-ff5bb260df2e'

# The host's power block (from "$oldOne = Durum-Oku" up to the bedrock_server start), taken from the scratch copy.
$hostSourceText = [IO.File]::ReadAllText((Join-Path $fakeApp 'server-host.ps1'), [Text.Encoding]::UTF8)
$headBytes = $hostSourceText.IndexOf('  $old = Read-Status')
$last = $hostSourceText.IndexOf('  $psi = New-Object System.Diagnostics.ProcessStartInfo($ServerExe)')
Check ($headBytes -gt 0 -and $last -gt $headBytes) 'host power block found in the scratch copy'
$powerBlock = [scriptblock]::Create($hostSourceText.Substring($headBytes, $last - $headBytes))
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$t, [ref]$e)
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Initialize-HelperTypes', 'Test-SessionEnding', 'Get-AutoShutdownDescription', 'New-InternetStatus' }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
$script:logBook = New-Object System.Collections.Generic.List[string]
function Write-Log([string]$m) { $script:logBook.Add($m) }
[IO.File]::WriteAllBytes($ServerExe, [byte[]](1, 2, 3))
$script:settings = Get-ManagementSettings
Check (-not $script:settings.ChangePowerPlan) 'GucPlaniDegistir: no settings file -> off'
# Cases A-E below are the earlier behaviour: the power-plan switch (GucPlaniDegistir) is ON.
$script:settings.ChangePowerPlan = $true

function Reset-PowerMock {
  [MinecraftServerPanel.PowerApi]::Active = $Balanced; [MinecraftServerPanel.PowerApi]::ActiveFails = $false; [MinecraftServerPanel.PowerApi]::Missing.Clear(); [MinecraftServerPanel.PowerApi]::Lid.Clear(); [MinecraftServerPanel.PowerApi]::Log.Clear()
  [MinecraftServerPanel.SessionEnd]::Log.Clear(); $script:logBook.Clear()
  Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
}
# run in script scope (the block assigns $durum like the host does)
$StartBlock = { $script:status = $null; $script:errorRecord = $null; try { . $powerBlock } catch { $script:errorRecord = $_ } }

# A) High Performance present (this laptop): lid 0 on HP, HP selected; original values recorded
Reset-PowerMock
[MinecraftServerPanel.PowerApi]::Lid[$HP] = 1
. $StartBlock; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Log -join '|')
Check ($null -eq $h -and $status.PreviousPlan -ceq $Balanced.ToString() -and $status.PreviousLidAc -eq 1 -and $null -eq $status.LidPlan) 'A: OncekiPlan / OncekiKapakAC recorded, no KapakPlani'
Check ($record -ceq ('yaz ' + $HP + ' 0|sec ' + $HP + '|uyku')) ('A: lid 0 on HP, HP selected, sleep blocked: ' + $record)
Check ($script:logBook -ccontains 'Güç planı: Yüksek performans (önceki: Dengeli). Prizdeyken kapak kapatılınca uyumayacak.') 'A: logged'
Check ((Read-Status).PreviousPlan -ceq $Balanced.ToString()) 'A: durum.json written before the change'
Check (([MinecraftServerPanel.SessionEnd]::Log -join '|') -ceq ('guc ' + $HP + ' 1 ' + $Balanced + '|baslat')) ('ps-8: shutdown watcher gets the same values: ' + ([MinecraftServerPanel.SessionEnd]::Log -join '|'))
[MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $HP + ' 1|sec ' + $Balanced) -and ($g -join '|') -ceq 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).|Güç planı eski haline döndü: Dengeli.') 'A: restore -> HP lid back, Dengeli selected'

# B) ps-1: High Performance missing -> the server still starts; lid changed on the active plan, plan unchanged
Reset-PowerMock
[void][MinecraftServerPanel.PowerApi]::Missing.Add($HP)
[MinecraftServerPanel.PowerApi]::Lid[$Balanced] = 2
. $StartBlock; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Log -join '|')
Check ($null -eq $h) ('ps-1 B: no exception (the host goes on to start bedrock_server): ' + $h)
Check ($status.PreviousPlan -ceq $Balanced.ToString() -and $status.PreviousLidAc -eq 2 -and $status.LidPlan -ceq $Balanced.ToString() -and (Read-Status).LidPlan -ceq $Balanced.ToString()) 'ps-1 B: lid value of the active plan recorded, KapakPlani saved in durum.json'
Check ($record -ceq ('yaz ' + $Balanced + ' 0|sec ' + $Balanced + '|uyku')) ('ps-1 B: lid 0 on the active plan, re-selected to apply, sleep blocked: ' + $record)
Check (@($script:logBook | Where-Object { $_ -like 'WARNING: Yüksek performans güç planı bu bilgisayarda kullanılamıyor;*' }).Count -eq 1 -and $script:logBook -ccontains 'Güç planı değiştirilmedi (Dengeli). Prizdeyken kapak kapatılınca uyumayacak.') 'ps-1 B: Turkish warning + what was done'
Check (([MinecraftServerPanel.SessionEnd]::Log -join '|') -ceq ('guc ' + $Balanced + ' 2 ' + $Balanced + '|baslat')) 'ps-1 B: shutdown watcher restores the active plan''s lid'
[MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $Balanced + ' 2|sec ' + $Balanced) -and ($g -join '|') -ceq 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).') ('ps-1 B: restore -> own plan''s lid back and applied; no misleading plan message: ' + ($g -join '|'))
# the panel's automatic cleanup clears OncekiPlan when the active plan is not HP; the lid is still restored and applied
[MinecraftServerPanel.PowerApi]::Log.Clear()
$d2 = [pscustomobject]@{ PreviousPlan = $null; PreviousLidAc = 2; LidPlan = $Balanced.ToString() }
$g = Restore-PowerSettings $d2
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $Balanced + ' 2|sec ' + $Balanced) -and $g.Count -eq 1) 'ps-1 B: panel cleanup (OncekiPlan cleared) -> lid restored and applied'
# user switched to another plan meanwhile: lid written to KapakPlani, the active plan is not touched
[MinecraftServerPanel.PowerApi]::Log.Clear(); [MinecraftServerPanel.PowerApi]::Active = [Guid]'a1841308-3541-4fab-bc81-f71556f20b4a'
$g = Restore-PowerSettings $d2
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $Balanced + ' 2')) 'ps-1 B: another plan active -> only the stored plan''s lid is written'

# C) power settings unreadable -> nothing changed, server still starts
Reset-PowerMock
[MinecraftServerPanel.PowerApi]::ActiveFails = $true
. $StartBlock; $h = $script:errorRecord
Check ($null -eq $h -and $null -eq $status.PreviousPlan -and $null -eq $status.PreviousLidAc -and ([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq 'uyku' -and @($script:logBook | Where-Object { $_ -like 'WARNING: güç ayarları okunamadı;*' }).Count -eq 1) 'ps-1 C: nothing readable -> nothing written, sleep still blocked, warning'
[MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check ([MinecraftServerPanel.PowerApi]::Log.Count -eq 0 -and $g.Count -eq 0) 'ps-1 C: nothing to restore'
# both HP and the active plan refuse (error 50 style) -> nothing changed
Reset-PowerMock
[void][MinecraftServerPanel.PowerApi]::Missing.Add($HP); [void][MinecraftServerPanel.PowerApi]::Missing.Add($Balanced)
. $StartBlock; $h = $script:errorRecord
Check ($null -eq $h -and $null -eq $status.PreviousLidAc -and ([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq 'uyku') 'ps-1 C2: no readable lid setting -> no change'

# D) unclean previous session: the first original values (incl. KapakPlani) are kept
Reset-PowerMock
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Balanced + '","PreviousLidAc":3,"LidPlan":"' + $Balanced + '"}'))
[void][MinecraftServerPanel.PowerApi]::Missing.Add($HP)
[MinecraftServerPanel.PowerApi]::Lid[$Balanced] = 0
. $StartBlock; $h = $script:errorRecord
Check ($null -eq $h -and $status.PreviousLidAc -eq 3 -and $status.LidPlan -ceq $Balanced.ToString() -and $script:logBook -ccontains 'Önceki oturum düzgün kapanmamış; ilk güç ayarları korunuyor.') 'D: unclean session -> original lid value 3 and KapakPlani kept'
# E) durum.json from an older version (no KapakPlani) -> HP is used
Check ((Get-LidPlan ([pscustomobject]@{ PreviousPlan = 'x' })) -eq $HP -and (Get-LidPlan ([pscustomobject]@{ LidPlan = 'bozuk' })) -eq $HP -and (Get-LidPlan $null) -eq $HP) 'E: Kapak-Plani falls back to High Performance'
[MinecraftServerPanel.PowerApi]::Log.Clear(); [MinecraftServerPanel.PowerApi]::Missing.Clear()
$g = Restore-PowerSettings ([pscustomobject]@{ PreviousPlan = $Balanced.ToString(); PreviousLidAc = 1 })
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $HP + ' 1|sec ' + $Balanced)) 'E: old durum.json restores as before'

# ---- GucPlaniDegistir (power-plan switch) OFF / missing / from the settings file ----
function Set-SettingsJson([string]$json) { [IO.File]::WriteAllText($ManagementSettingsFile, $json, (New-Object Text.UTF8Encoding($false))); $script:LanguageCache = $null }
# F) switch off, clean start: the plan and lid setting are never read or written; sleep is still blocked
Reset-PowerMock
$script:settings.ChangePowerPlan = $false
[MinecraftServerPanel.PowerApi]::ActiveFails = $true; [void][MinecraftServerPanel.PowerApi]::Missing.Add($HP); [void][MinecraftServerPanel.PowerApi]::Missing.Add($Balanced)   # any read would throw and log a warning
. $StartBlock; $h = $script:errorRecord
Check ($null -eq $h -and $null -eq $status.PreviousPlan -and $null -eq $status.PreviousLidAc -and $null -eq $status.LidPlan -and $null -eq (Read-Status).PreviousPlan) 'F off: nothing recorded in durum / durum.json'
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq 'uyku') ('F off: no power API call, sleep still blocked: ' + ([MinecraftServerPanel.PowerApi]::Log -join '|'))
Check ($script:logBook -ccontains 'Güç planı ve kapak ayarı değiştirilmiyor (yönetim ayarlarında kapalı).' -and @($script:logBook | Where-Object { $_ -match '^(WARNING|UYARI)' }).Count -eq 0 -and $script:logBook -ccontains 'Sunucu açık kaldıkça bilgisayarın uykuya geçmesi engellendi.') ('F off: logged, no warning: ' + ($script:logBook -join ' / '))
Check (([MinecraftServerPanel.SessionEnd]::Log -join '|') -ceq ('guc ' + $HP + ' -1 |baslat')) ('F off: shutdown watcher has nothing to restore: ' + ([MinecraftServerPanel.SessionEnd]::Log -join '|'))
[MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check ([MinecraftServerPanel.PowerApi]::Log.Count -eq 0 -and $g.Count -eq 0) 'F off: shutdown restore does nothing'

# G) switch off, but the previous session crashed after changing the plan: restored right away at start
Reset-PowerMock
$script:settings.ChangePowerPlan = $false
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Balanced + '","PreviousLidAc":1}'))
[MinecraftServerPanel.PowerApi]::Active = $HP; [MinecraftServerPanel.PowerApi]::Lid[$HP] = 0
. $StartBlock; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Log -join '|')
Check ($null -eq $h -and $record -ceq ('yaz ' + $HP + ' 1|sec ' + $Balanced + '|uyku')) ('G off+crash: HP lid back to 1, Dengeli selected, nothing re-applied, sleep blocked: ' + $record)
Check ($null -eq $status.PreviousPlan -and $null -eq $status.PreviousLidAc -and $null -eq $status.LidPlan -and $null -eq (Read-Status).PreviousPlan) 'G off+crash: record cleared after a full restore (durum.json too)'
Check ($script:logBook -ccontains 'Önceki oturum düzgün kapanmamış; o oturumun değiştirdiği güç ayarları geri yükleniyor.' -and $script:logBook -ccontains 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).' -and $script:logBook -ccontains 'Güç planı eski haline döndü: Dengeli.') ('G off+crash: logged: ' + ($script:logBook -join ' / '))
Check (([MinecraftServerPanel.SessionEnd]::Log -join '|') -ceq ('guc ' + $HP + ' -1 |baslat')) 'G off+crash: nothing left for the shutdown watcher'
[MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check ([MinecraftServerPanel.PowerApi]::Log.Count -eq 0 -and $g.Count -eq 0) 'G off+crash: nothing restored twice at shutdown'
# G2) same, but the old plan cannot be selected right now: the record stays for the shutdown (and the watcher)
Reset-PowerMock
$script:settings.ChangePowerPlan = $false
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Balanced + '","PreviousLidAc":1}'))
[MinecraftServerPanel.PowerApi]::Active = $HP; [MinecraftServerPanel.PowerApi]::Lid[$HP] = 0; [void][MinecraftServerPanel.PowerApi]::Missing.Add($Balanced)
. $StartBlock; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Log -join '|')
Check ($null -eq $h -and $record -ceq ('yaz ' + $HP + ' 1|uyku')) ('G2 off+crash, plan restore fails: lid restored, nothing re-applied: ' + $record)
Check ($status.PreviousPlan -ceq $Balanced.ToString() -and $status.PreviousLidAc -eq 1 -and (Read-Status).PreviousPlan -ceq $Balanced.ToString()) 'G2: record kept in durum.json for a later restore'
Check (@($script:logBook | Where-Object { $_ -like 'WARNING: güç planı geri alınamadı: *' }).Count -eq 1) 'G2: warning logged'
Check (([MinecraftServerPanel.SessionEnd]::Log -join '|') -ceq ('guc ' + $HP + ' 1 ' + $Balanced + '|baslat')) 'G2: shutdown watcher will restore it too'
[MinecraftServerPanel.PowerApi]::Missing.Clear(); [MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check (([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $HP + ' 1|sec ' + $Balanced) -and ($g -join '|') -ceq 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).|Güç planı eski haline döndü: Dengeli.') 'G2: shutdown restore finishes the job'
$counter = @{ ErrorCount = 9 }
[void][MinecraftServerPanel.PowerApi]::Missing.Add($HP); [void][MinecraftServerPanel.PowerApi]::Missing.Add($Balanced)
$g = Restore-PowerSettings ([pscustomobject]@{ PreviousPlan = $Balanced.ToString(); PreviousLidAc = 1 }) $counter
Check ($counter.ErrorCount -eq 2 -and $g.Count -eq 2) 'Guc-GeriYukle counts failed restores (both)'
$counter = @{ ErrorCount = 9 }; [MinecraftServerPanel.PowerApi]::Missing.Clear()
$g = Restore-PowerSettings ([pscustomobject]@{ PreviousPlan = $Balanced.ToString(); PreviousLidAc = 1 }) $counter
Check ($counter.ErrorCount -eq 0) 'Guc-GeriYukle counts 0 on success'

# H) the switch read from yonetim-ayarlari.json: missing -> off, true -> on, anything but a JSON bool -> off
Set-SettingsJson '{}'
Check ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: key missing -> off'
Set-SettingsJson '{"ChangePowerPlan":true,"AutoShutdownMinutes":30}'
$a = Get-ManagementSettings
Check ($a.ChangePowerPlan -eq $true -and $a.AutoShutdownMinutes -eq 30) 'H: true -> on'
Set-SettingsJson '{"ChangePowerPlan":false}'
Check ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: false -> off'
Set-SettingsJson '{"ChangePowerPlan":"true"}'
Check ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: string "true" -> off (not a bool)'
Set-SettingsJson '{"ChangePowerPlan":1}'
Check ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: 1 -> off'
# I) on from the file, end to end through the host block (same as A)
Reset-PowerMock
Set-SettingsJson '{"ChangePowerPlan":true}'
$script:settings = Get-ManagementSettings
[MinecraftServerPanel.PowerApi]::Lid[$HP] = 1
. $StartBlock
Check ($null -eq $script:errorRecord -and ([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $HP + ' 0|sec ' + $HP + '|uyku') -and $status.PreviousPlan -ceq $Balanced.ToString()) 'I: switch on in the file -> HP + lid as before'
# I2) missing key in the file -> off end to end
Reset-PowerMock
Set-SettingsJson '{"AutoShutdownMinutes":30}'
$script:settings = Get-ManagementSettings
. $StartBlock
Check ($null -eq $script:errorRecord -and ([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq 'uyku' -and $null -eq $status.PreviousPlan) 'I2: key missing in the file -> no power change'

# J) English (Dil = en): same behaviour, English log lines and restore messages
Reset-PowerMock
Set-SettingsJson '{"Language":"en","ChangePowerPlan":true}'
$script:settings = Get-ManagementSettings
[MinecraftServerPanel.PowerApi]::Lid[$HP] = 1
. $StartBlock
Check ($null -eq $script:errorRecord -and ([MinecraftServerPanel.PowerApi]::Log -join '|') -ceq ('yaz ' + $HP + ' 0|sec ' + $HP + '|uyku')) 'J en: same power behaviour'
Check ($script:logBook -ccontains 'Power plan: High performance (previous: Balanced). Closing the lid while plugged in will not put the computer to sleep.' -and $script:logBook -ccontains 'The computer will not go to sleep while the server is running.') ('J en: English log: ' + ($script:logBook -join ' / '))
[MinecraftServerPanel.PowerApi]::Log.Clear()
$g = Restore-PowerSettings $status
Check (($g -join '|') -ceq 'Lid setting restored (closing the lid while plugged in will put the computer to sleep again).|Power plan restored: Balanced.') ('J en: restore messages: ' + ($g -join '|'))
Reset-PowerMock
$script:settings.ChangePowerPlan = $false
. $StartBlock
Check ($script:logBook -ccontains 'The power plan and lid setting are left unchanged (turned off in the management settings).') 'J en: switch-off line'
Reset-PowerMock
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Balanced + '","PreviousLidAc":1}'))
[MinecraftServerPanel.PowerApi]::Active = $HP
. $StartBlock
Check ($script:logBook -ccontains 'The previous session did not shut down properly; restoring the power settings it changed.' -and $script:logBook -ccontains 'Power plan restored: Balanced.') 'J en: crash restore lines'
Reset-PowerMock
[void][MinecraftServerPanel.PowerApi]::Missing.Add($HP)
$script:settings.ChangePowerPlan = $true
. $StartBlock
Check (@($script:logBook | Where-Object { $_ -like 'WARNING: the High performance power plan is not available on this computer;*' }).Count -eq 1 -and $script:logBook -ccontains 'Power plan not changed (Balanced). Closing the lid while plugged in will not put the computer to sleep.') 'J en: HP missing warning'
Remove-Item -LiteralPath $ManagementSettingsFile -Force
$script:LanguageCache = $null
$script:settings = Get-ManagementSettings
Reset-PowerMock

# ---- ps-12: Yonetim-Ayarlari -Kesin ----
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true,"AutoShutdownMinutes":90}')
$lockObj = New-Object IO.FileStream($ManagementSettingsFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
$Strict = Get-ManagementSettings -Strict
$normal = Get-ManagementSettings
$lockObj.Dispose()
Check ($null -eq $Strict -and $normal.AutoShutdownMinutes -eq 60 -and -not $normal.InternetEnabled) 'ps-12: unreadable file -> -Kesin returns $null (caller keeps its settings); without it defaults as before'
$a = Get-ManagementSettings -Strict
Check ($a.InternetEnabled -and $a.AutoShutdownMinutes -eq 90) 'ps-12: readable -> values'
Remove-Item -LiteralPath $ManagementSettingsFile -Force
$a = Get-ManagementSettings -Strict
Check ($null -ne $a -and $a.AutoShutdownMinutes -eq 60) 'ps-12: really missing -> defaults (not $null)'
$readyEvent = New-Object Threading.ManualResetEvent($false)
$is = [PowerShell]::Create()
[void]$is.AddScript({ param($y, $evt) [void]$evt.Set(); Start-Sleep -Milliseconds 60; [IO.File]::WriteAllText($y, '{"InternetEnabled":true}') }).AddArgument($ManagementSettingsFile).AddArgument($readyEvent)
$outcomeY = $is.BeginInvoke()
[void]$readyEvent.WaitOne(10000)
$a = Get-ManagementSettings -Strict
[void]$is.EndInvoke($outcomeY); $is.Dispose()
Check ($a.InternetEnabled) 'ps-12: file missing for a moment (replace) -> waited and read'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ---- ps-13: durum.json is never missing for a reader while it is replaced ----
$d = [ordered]@{ Status = 'running'; Counter = 0 }
Write-Status $d
$reader = [PowerShell]::Create()
[void]$reader.AddScript({
  param($path)
  $missingCount = 0; $readCount = 0; $end = (Get-Date).AddSeconds(3)
  while ((Get-Date) -lt $end) {
    try { [void][IO.File]::ReadAllText($path); $readCount++ }
    catch { $x = $_.Exception; if ($x.InnerException) { $x = $x.InnerException }; if ($x -is [System.IO.FileNotFoundException]) { $missingCount++ } }
  }
  @{ Missing = $missingCount; ReadCount = $readCount }
}).AddArgument($StatusFile)
$reading = $reader.BeginInvoke()
$sw = [Diagnostics.Stopwatch]::StartNew()
$wasThrown = $false
for ($i = 1; $i -le 300 -and $sw.ElapsedMilliseconds -lt 2500; $i++) { $d.Counter = $i; try { Write-Status $d } catch { $wasThrown = $true } }
$r = $reader.EndInvoke($reading)[0]; $reader.Dispose()
$last = Read-Status
Check (-not $wasThrown -and $r.Missing -eq 0 -and $r.ReadCount -gt 100 -and $last.Status -ceq 'running') ('ps-13: ' + $i + ' writes while reading ' + $r.ReadCount + ' times -> never missing (' + $r.Missing + '), never threw')
$k = New-Object IO.FileStream($StatusFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
$wasThrown = $false; try { $d.Counter = -1; Write-Status $d } catch { $wasThrown = $true }
$k.Dispose()
Check (-not $wasThrown -and (Read-Status).Counter -ne -1) 'ps-13: target held open for the whole retry time -> this write is skipped, no exception (main loop keeps running)'
Write-Status $d
Check ((Read-Status).Counter -eq -1 -and -not (Test-Path -LiteralPath ($StatusFile + '.tmp'))) 'ps-13: next write goes through, no temp file left'

# ---- ps-10: Yedek-Al -Koru keeps the zip being restored ----
$World = Join-Path $fakeRoot 'bedrock\worlds\Test'
New-Item -ItemType Directory -Path $World -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $World 'level.dat'), 'x')
New-Item -ItemType Directory -Path $BackupsDir -Force | Out-Null
$nameList = 1..10 | ForEach-Object { 'backup_2020-01-' + $_.ToString('00') + '_10-00-00.zip' }
function Write-OldBackups { foreach ($a in $nameList) { [IO.File]::WriteAllText((Join-Path $BackupsDir $a), 'z') } }
Write-OldBackups
$y = New-Backup -Keep 'backup_2020-01-01_10-00-00.zip'
Check ((Test-Path -LiteralPath (Join-Path $BackupsDir 'backup_2020-01-01_10-00-00.zip')) -and $y.Kept -ceq 'backup_2020-01-01_10-00-00.zip' -and @($y.Deleted).Count -eq 0 -and $y.Total -eq 11) ('ps-10: protected zip kept (Toplam ' + $y.Total + ')')
Start-Sleep -Milliseconds 1100
$y = New-Backup
Check (-not (Test-Path -LiteralPath (Join-Path $BackupsDir 'backup_2020-01-01_10-00-00.zip')) -and @($y.Deleted).Count -eq 2 -and $y.Total -eq 10 -and $null -eq $y.Kept) 'ps-10: next normal backup trims back to 10'
# Two backups within the same second: the second one waits for the next second instead of failing (names have one-second resolution).
$wasThrown = $null
try { $ya = New-Backup; $yb = New-Backup } catch { $wasThrown = $_.Exception.Message }
Check ($null -eq $wasThrown -and $ya.Path -ne $yb.Path -and (Test-Path -LiteralPath $ya.Path) -and (Test-Path -LiteralPath $yb.Path) -and [IO.Path]::GetFileName($yb.Path) -match $BackupFilePattern) ('back-to-back backups get different names: ' + $wasThrown)
Remove-Item -LiteralPath $ServerExe -Force
Write-Outcome
