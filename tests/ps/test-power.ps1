# Power settings at host start / shutdown (ps-1, ps-8 inputs), Guc-GeriYukle with KapakPlani, Yonetim-Ayarlari -Kesin
# (ps-12), Durum-Yaz gap-free replace (ps-13) and Yedek-Al -Koru (ps-10).
# McSunucu.Guc and McSunucu.OturumSonu are FAKE types compiled into this test process before common.ps1 is loaded, so
# Guc-Hazirla / Yardimci-Turler keep them: the real power settings of this computer are never read or written.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'guc'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
namespace MinecraftServerPanel {
  public static class PowerApi {
    public static Guid Aktif = new Guid("381b4222-f694-41f0-9685-ff5bb260df2e");
    public static bool AktifHata = false;
    public static HashSet<Guid> Yok = new HashSet<Guid>();
    public static Dictionary<Guid, uint> Kapak = new Dictionary<Guid, uint>();
    public static List<string> Kayit = new List<string>();
    public static Guid ActivePlan() { if (AktifHata) throw new Win32Exception(5); return Aktif; }
    public static void SetActivePlan(Guid p) { if (Yok.Contains(p)) throw new Win32Exception(2); Aktif = p; Kayit.Add("sec " + p); }
    public static uint ReadAcValue(Guid p, Guid a, Guid s) { if (Yok.Contains(p)) throw new Win32Exception(2); uint v; return Kapak.TryGetValue(p, out v) ? v : 1u; }
    public static void WriteAcValue(Guid p, Guid a, Guid s, uint d) { if (Yok.Contains(p)) throw new Win32Exception(2); Kapak[p] = d; Kayit.Add("yaz " + p + " " + d); }
    public static bool PreventSleep() { Kayit.Add("uyku"); return true; }
    public static void AllowSleep() { Kayit.Add("serbest"); }
  }
  public static class SessionEnd {
    public static List<string> Kayit = new List<string>();
    public static bool Ending { get { return false; } }
    public static string[] Events { get { return new string[0]; } }
    public static void SavePowerState(Guid plan, Guid alt, Guid ayar, long kapak, string onceki) { Kayit.Add("guc " + plan + " " + kapak + " " + onceki); }
    public static bool Start(string sinif) { Kayit.Add("baslat"); return true; }
    public static void SetServer(Process p) { Kayit.Add("sunucu"); }
  }
}
'@
. (Join-Path $sahteYon 'internet.ps1')
$HP = $PlanHighPerformance
$Dengeli = [Guid]'381b4222-f694-41f0-9685-ff5bb260df2e'

# The host's power block (from "$eski = Durum-Oku" up to the bedrock_server start), taken from the scratch copy.
$hostMetni = [IO.File]::ReadAllText((Join-Path $sahteYon 'server-host.ps1'), [Text.Encoding]::UTF8)
$bas = $hostMetni.IndexOf('  $old = Read-Status')
$last = $hostMetni.IndexOf('  $psi = New-Object System.Diagnostics.ProcessStartInfo($ServerExe)')
Kontrol ($bas -gt 0 -and $last -gt $bas) 'host power block found in the scratch copy'
$gucBlogu = [scriptblock]::Create($hostMetni.Substring($bas, $last - $bas))
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $sahteYon 'server-host.ps1'), [ref]$t, [ref]$e)
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Initialize-HelperTypes', 'Test-SessionEnding', 'Get-AutoShutdownDescription', 'New-InternetStatus' }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
$script:gunluk = New-Object System.Collections.Generic.List[string]
function Write-Log([string]$m) { $script:gunluk.Add($m) }
[IO.File]::WriteAllBytes($ServerExe, [byte[]](1, 2, 3))
$script:settings = Get-ManagementSettings
Kontrol (-not $script:settings.ChangePowerPlan) 'GucPlaniDegistir: no settings file -> off'
# Cases A-E below are the earlier behaviour: the power-plan switch (GucPlaniDegistir) is ON.
$script:settings.ChangePowerPlan = $true

function Guc-Sifirla {
  [MinecraftServerPanel.PowerApi]::Aktif = $Dengeli; [MinecraftServerPanel.PowerApi]::AktifHata = $false; [MinecraftServerPanel.PowerApi]::Yok.Clear(); [MinecraftServerPanel.PowerApi]::Kapak.Clear(); [MinecraftServerPanel.PowerApi]::Kayit.Clear()
  [MinecraftServerPanel.SessionEnd]::Kayit.Clear(); $script:gunluk.Clear()
  Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
}
# run in script scope (the block assigns $durum like the host does)
$Baslangic = { $script:status = $null; $script:errorRecord = $null; try { . $gucBlogu } catch { $script:errorRecord = $_ } }

# A) High Performance present (this laptop): lid 0 on HP, HP selected; original values recorded
Guc-Sifirla
[MinecraftServerPanel.PowerApi]::Kapak[$HP] = 1
. $Baslangic; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Kayit -join '|')
Kontrol ($null -eq $h -and $status.PreviousPlan -ceq $Dengeli.ToString() -and $status.PreviousLidAc -eq 1 -and $null -eq $status.LidPlan) 'A: OncekiPlan / OncekiKapakAC recorded, no KapakPlani'
Kontrol ($record -ceq ('yaz ' + $HP + ' 0|sec ' + $HP + '|uyku')) ('A: lid 0 on HP, HP selected, sleep blocked: ' + $record)
Kontrol ($script:gunluk -ccontains 'Güç planı: Yüksek performans (önceki: Dengeli). Prizdeyken kapak kapatılınca uyumayacak.') 'A: logged'
Kontrol ((Read-Status).PreviousPlan -ceq $Dengeli.ToString()) 'A: durum.json written before the change'
Kontrol (([MinecraftServerPanel.SessionEnd]::Kayit -join '|') -ceq ('guc ' + $HP + ' 1 ' + $Dengeli + '|baslat')) ('ps-8: shutdown watcher gets the same values: ' + ([MinecraftServerPanel.SessionEnd]::Kayit -join '|'))
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $HP + ' 1|sec ' + $Dengeli) -and ($g -join '|') -ceq 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).|Güç planı eski haline döndü: Dengeli.') 'A: restore -> HP lid back, Dengeli selected'

# B) ps-1: High Performance missing -> the server still starts; lid changed on the active plan, plan unchanged
Guc-Sifirla
[void][MinecraftServerPanel.PowerApi]::Yok.Add($HP)
[MinecraftServerPanel.PowerApi]::Kapak[$Dengeli] = 2
. $Baslangic; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Kayit -join '|')
Kontrol ($null -eq $h) ('ps-1 B: no exception (the host goes on to start bedrock_server): ' + $h)
Kontrol ($status.PreviousPlan -ceq $Dengeli.ToString() -and $status.PreviousLidAc -eq 2 -and $status.LidPlan -ceq $Dengeli.ToString() -and (Read-Status).LidPlan -ceq $Dengeli.ToString()) 'ps-1 B: lid value of the active plan recorded, KapakPlani saved in durum.json'
Kontrol ($record -ceq ('yaz ' + $Dengeli + ' 0|sec ' + $Dengeli + '|uyku')) ('ps-1 B: lid 0 on the active plan, re-selected to apply, sleep blocked: ' + $record)
Kontrol (@($script:gunluk | Where-Object { $_ -like 'WARNING: Yüksek performans güç planı bu bilgisayarda kullanılamıyor;*' }).Count -eq 1 -and $script:gunluk -ccontains 'Güç planı değiştirilmedi (Dengeli). Prizdeyken kapak kapatılınca uyumayacak.') 'ps-1 B: Turkish warning + what was done'
Kontrol (([MinecraftServerPanel.SessionEnd]::Kayit -join '|') -ceq ('guc ' + $Dengeli + ' 2 ' + $Dengeli + '|baslat')) 'ps-1 B: shutdown watcher restores the active plan''s lid'
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $Dengeli + ' 2|sec ' + $Dengeli) -and ($g -join '|') -ceq 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).') ('ps-1 B: restore -> own plan''s lid back and applied; no misleading plan message: ' + ($g -join '|'))
# the panel's automatic cleanup clears OncekiPlan when the active plan is not HP; the lid is still restored and applied
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$d2 = [pscustomobject]@{ PreviousPlan = $null; PreviousLidAc = 2; LidPlan = $Dengeli.ToString() }
$g = Restore-PowerSettings $d2
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $Dengeli + ' 2|sec ' + $Dengeli) -and $g.Count -eq 1) 'ps-1 B: panel cleanup (OncekiPlan cleared) -> lid restored and applied'
# user switched to another plan meanwhile: lid written to KapakPlani, the active plan is not touched
[MinecraftServerPanel.PowerApi]::Kayit.Clear(); [MinecraftServerPanel.PowerApi]::Aktif = [Guid]'a1841308-3541-4fab-bc81-f71556f20b4a'
$g = Restore-PowerSettings $d2
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $Dengeli + ' 2')) 'ps-1 B: another plan active -> only the stored plan''s lid is written'

# C) power settings unreadable -> nothing changed, server still starts
Guc-Sifirla
[MinecraftServerPanel.PowerApi]::AktifHata = $true
. $Baslangic; $h = $script:errorRecord
Kontrol ($null -eq $h -and $null -eq $status.PreviousPlan -and $null -eq $status.PreviousLidAc -and ([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq 'uyku' -and @($script:gunluk | Where-Object { $_ -like 'WARNING: güç ayarları okunamadı;*' }).Count -eq 1) 'ps-1 C: nothing readable -> nothing written, sleep still blocked, warning'
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol ([MinecraftServerPanel.PowerApi]::Kayit.Count -eq 0 -and $g.Count -eq 0) 'ps-1 C: nothing to restore'
# both HP and the active plan refuse (error 50 style) -> nothing changed
Guc-Sifirla
[void][MinecraftServerPanel.PowerApi]::Yok.Add($HP); [void][MinecraftServerPanel.PowerApi]::Yok.Add($Dengeli)
. $Baslangic; $h = $script:errorRecord
Kontrol ($null -eq $h -and $null -eq $status.PreviousLidAc -and ([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq 'uyku') 'ps-1 C2: no readable lid setting -> no change'

# D) unclean previous session: the first original values (incl. KapakPlani) are kept
Guc-Sifirla
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Dengeli + '","PreviousLidAc":3,"LidPlan":"' + $Dengeli + '"}'))
[void][MinecraftServerPanel.PowerApi]::Yok.Add($HP)
[MinecraftServerPanel.PowerApi]::Kapak[$Dengeli] = 0
. $Baslangic; $h = $script:errorRecord
Kontrol ($null -eq $h -and $status.PreviousLidAc -eq 3 -and $status.LidPlan -ceq $Dengeli.ToString() -and $script:gunluk -ccontains 'Önceki oturum düzgün kapanmamış; ilk güç ayarları korunuyor.') 'D: unclean session -> original lid value 3 and KapakPlani kept'
# E) durum.json from an older version (no KapakPlani) -> HP is used
Kontrol ((Get-LidPlan ([pscustomobject]@{ PreviousPlan = 'x' })) -eq $HP -and (Get-LidPlan ([pscustomobject]@{ LidPlan = 'bozuk' })) -eq $HP -and (Get-LidPlan $null) -eq $HP) 'E: Kapak-Plani falls back to High Performance'
[MinecraftServerPanel.PowerApi]::Kayit.Clear(); [MinecraftServerPanel.PowerApi]::Yok.Clear()
$g = Restore-PowerSettings ([pscustomobject]@{ PreviousPlan = $Dengeli.ToString(); PreviousLidAc = 1 })
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $HP + ' 1|sec ' + $Dengeli)) 'E: old durum.json restores as before'

# ---- GucPlaniDegistir (power-plan switch) OFF / missing / from the settings file ----
function Ayar-Dosyasi([string]$json) { [IO.File]::WriteAllText($ManagementSettingsFile, $json, (New-Object Text.UTF8Encoding($false))); $script:LanguageCache = $null }
# F) switch off, clean start: the plan and lid setting are never read or written; sleep is still blocked
Guc-Sifirla
$script:settings.ChangePowerPlan = $false
[MinecraftServerPanel.PowerApi]::AktifHata = $true; [void][MinecraftServerPanel.PowerApi]::Yok.Add($HP); [void][MinecraftServerPanel.PowerApi]::Yok.Add($Dengeli)   # any read would throw and log a warning
. $Baslangic; $h = $script:errorRecord
Kontrol ($null -eq $h -and $null -eq $status.PreviousPlan -and $null -eq $status.PreviousLidAc -and $null -eq $status.LidPlan -and $null -eq (Read-Status).PreviousPlan) 'F off: nothing recorded in durum / durum.json'
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq 'uyku') ('F off: no power API call, sleep still blocked: ' + ([MinecraftServerPanel.PowerApi]::Kayit -join '|'))
Kontrol ($script:gunluk -ccontains 'Güç planı ve kapak ayarı değiştirilmiyor (yönetim ayarlarında kapalı).' -and @($script:gunluk | Where-Object { $_ -match '^(WARNING|UYARI)' }).Count -eq 0 -and $script:gunluk -ccontains 'Sunucu açık kaldıkça bilgisayarın uykuya geçmesi engellendi.') ('F off: logged, no warning: ' + ($script:gunluk -join ' / '))
Kontrol (([MinecraftServerPanel.SessionEnd]::Kayit -join '|') -ceq ('guc ' + $HP + ' -1 |baslat')) ('F off: shutdown watcher has nothing to restore: ' + ([MinecraftServerPanel.SessionEnd]::Kayit -join '|'))
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol ([MinecraftServerPanel.PowerApi]::Kayit.Count -eq 0 -and $g.Count -eq 0) 'F off: shutdown restore does nothing'

# G) switch off, but the previous session crashed after changing the plan: restored right away at start
Guc-Sifirla
$script:settings.ChangePowerPlan = $false
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Dengeli + '","PreviousLidAc":1}'))
[MinecraftServerPanel.PowerApi]::Aktif = $HP; [MinecraftServerPanel.PowerApi]::Kapak[$HP] = 0
. $Baslangic; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Kayit -join '|')
Kontrol ($null -eq $h -and $record -ceq ('yaz ' + $HP + ' 1|sec ' + $Dengeli + '|uyku')) ('G off+crash: HP lid back to 1, Dengeli selected, nothing re-applied, sleep blocked: ' + $record)
Kontrol ($null -eq $status.PreviousPlan -and $null -eq $status.PreviousLidAc -and $null -eq $status.LidPlan -and $null -eq (Read-Status).PreviousPlan) 'G off+crash: record cleared after a full restore (durum.json too)'
Kontrol ($script:gunluk -ccontains 'Önceki oturum düzgün kapanmamış; o oturumun değiştirdiği güç ayarları geri yükleniyor.' -and $script:gunluk -ccontains 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).' -and $script:gunluk -ccontains 'Güç planı eski haline döndü: Dengeli.') ('G off+crash: logged: ' + ($script:gunluk -join ' / '))
Kontrol (([MinecraftServerPanel.SessionEnd]::Kayit -join '|') -ceq ('guc ' + $HP + ' -1 |baslat')) 'G off+crash: nothing left for the shutdown watcher'
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol ([MinecraftServerPanel.PowerApi]::Kayit.Count -eq 0 -and $g.Count -eq 0) 'G off+crash: nothing restored twice at shutdown'
# G2) same, but the old plan cannot be selected right now: the record stays for the shutdown (and the watcher)
Guc-Sifirla
$script:settings.ChangePowerPlan = $false
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Dengeli + '","PreviousLidAc":1}'))
[MinecraftServerPanel.PowerApi]::Aktif = $HP; [MinecraftServerPanel.PowerApi]::Kapak[$HP] = 0; [void][MinecraftServerPanel.PowerApi]::Yok.Add($Dengeli)
. $Baslangic; $h = $script:errorRecord
$record = ([MinecraftServerPanel.PowerApi]::Kayit -join '|')
Kontrol ($null -eq $h -and $record -ceq ('yaz ' + $HP + ' 1|uyku')) ('G2 off+crash, plan restore fails: lid restored, nothing re-applied: ' + $record)
Kontrol ($status.PreviousPlan -ceq $Dengeli.ToString() -and $status.PreviousLidAc -eq 1 -and (Read-Status).PreviousPlan -ceq $Dengeli.ToString()) 'G2: record kept in durum.json for a later restore'
Kontrol (@($script:gunluk | Where-Object { $_ -like 'WARNING: güç planı geri alınamadı: *' }).Count -eq 1) 'G2: warning logged'
Kontrol (([MinecraftServerPanel.SessionEnd]::Kayit -join '|') -ceq ('guc ' + $HP + ' 1 ' + $Dengeli + '|baslat')) 'G2: shutdown watcher will restore it too'
[MinecraftServerPanel.PowerApi]::Yok.Clear(); [MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol (([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $HP + ' 1|sec ' + $Dengeli) -and ($g -join '|') -ceq 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).|Güç planı eski haline döndü: Dengeli.') 'G2: shutdown restore finishes the job'
$counter = @{ ErrorCount = 9 }
[void][MinecraftServerPanel.PowerApi]::Yok.Add($HP); [void][MinecraftServerPanel.PowerApi]::Yok.Add($Dengeli)
$g = Restore-PowerSettings ([pscustomobject]@{ PreviousPlan = $Dengeli.ToString(); PreviousLidAc = 1 }) $counter
Kontrol ($counter.ErrorCount -eq 2 -and $g.Count -eq 2) 'Guc-GeriYukle counts failed restores (both)'
$counter = @{ ErrorCount = 9 }; [MinecraftServerPanel.PowerApi]::Yok.Clear()
$g = Restore-PowerSettings ([pscustomobject]@{ PreviousPlan = $Dengeli.ToString(); PreviousLidAc = 1 }) $counter
Kontrol ($counter.ErrorCount -eq 0) 'Guc-GeriYukle counts 0 on success'

# H) the switch read from yonetim-ayarlari.json: missing -> off, true -> on, anything but a JSON bool -> off
Ayar-Dosyasi '{}'
Kontrol ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: key missing -> off'
Ayar-Dosyasi '{"ChangePowerPlan":true,"AutoShutdownMinutes":30}'
$a = Get-ManagementSettings
Kontrol ($a.ChangePowerPlan -eq $true -and $a.AutoShutdownMinutes -eq 30) 'H: true -> on'
Ayar-Dosyasi '{"ChangePowerPlan":false}'
Kontrol ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: false -> off'
Ayar-Dosyasi '{"ChangePowerPlan":"true"}'
Kontrol ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: string "true" -> off (not a bool)'
Ayar-Dosyasi '{"ChangePowerPlan":1}'
Kontrol ((Get-ManagementSettings).ChangePowerPlan -eq $false) 'H: 1 -> off'
# I) on from the file, end to end through the host block (same as A)
Guc-Sifirla
Ayar-Dosyasi '{"ChangePowerPlan":true}'
$script:settings = Get-ManagementSettings
[MinecraftServerPanel.PowerApi]::Kapak[$HP] = 1
. $Baslangic
Kontrol ($null -eq $script:errorRecord -and ([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $HP + ' 0|sec ' + $HP + '|uyku') -and $status.PreviousPlan -ceq $Dengeli.ToString()) 'I: switch on in the file -> HP + lid as before'
# I2) missing key in the file -> off end to end
Guc-Sifirla
Ayar-Dosyasi '{"AutoShutdownMinutes":30}'
$script:settings = Get-ManagementSettings
. $Baslangic
Kontrol ($null -eq $script:errorRecord -and ([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq 'uyku' -and $null -eq $status.PreviousPlan) 'I2: key missing in the file -> no power change'

# J) English (Dil = en): same behaviour, English log lines and restore messages
Guc-Sifirla
Ayar-Dosyasi '{"Language":"en","ChangePowerPlan":true}'
$script:settings = Get-ManagementSettings
[MinecraftServerPanel.PowerApi]::Kapak[$HP] = 1
. $Baslangic
Kontrol ($null -eq $script:errorRecord -and ([MinecraftServerPanel.PowerApi]::Kayit -join '|') -ceq ('yaz ' + $HP + ' 0|sec ' + $HP + '|uyku')) 'J en: same power behaviour'
Kontrol ($script:gunluk -ccontains 'Power plan: High performance (previous: Balanced). Closing the lid while plugged in will not put the computer to sleep.' -and $script:gunluk -ccontains 'The computer will not go to sleep while the server is running.') ('J en: English log: ' + ($script:gunluk -join ' / '))
[MinecraftServerPanel.PowerApi]::Kayit.Clear()
$g = Restore-PowerSettings $status
Kontrol (($g -join '|') -ceq 'Lid setting restored (closing the lid while plugged in will put the computer to sleep again).|Power plan restored: Balanced.') ('J en: restore messages: ' + ($g -join '|'))
Guc-Sifirla
$script:settings.ChangePowerPlan = $false
. $Baslangic
Kontrol ($script:gunluk -ccontains 'The power plan and lid setting are left unchanged (turned off in the management settings).') 'J en: switch-off line'
Guc-Sifirla
[IO.File]::WriteAllText($StatusFile, ('{"PreviousPlan":"' + $Dengeli + '","PreviousLidAc":1}'))
[MinecraftServerPanel.PowerApi]::Aktif = $HP
. $Baslangic
Kontrol ($script:gunluk -ccontains 'The previous session did not shut down properly; restoring the power settings it changed.' -and $script:gunluk -ccontains 'Power plan restored: Balanced.') 'J en: crash restore lines'
Guc-Sifirla
[void][MinecraftServerPanel.PowerApi]::Yok.Add($HP)
$script:settings.ChangePowerPlan = $true
. $Baslangic
Kontrol (@($script:gunluk | Where-Object { $_ -like 'WARNING: the High performance power plan is not available on this computer;*' }).Count -eq 1 -and $script:gunluk -ccontains 'Power plan not changed (Balanced). Closing the lid while plugged in will not put the computer to sleep.') 'J en: HP missing warning'
Remove-Item -LiteralPath $ManagementSettingsFile -Force
$script:LanguageCache = $null
$script:settings = Get-ManagementSettings
Guc-Sifirla

# ---- ps-12: Yonetim-Ayarlari -Kesin ----
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true,"AutoShutdownMinutes":90}')
$kilit = New-Object IO.FileStream($ManagementSettingsFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
$Strict = Get-ManagementSettings -Strict
$normal = Get-ManagementSettings
$kilit.Dispose()
Kontrol ($null -eq $Strict -and $normal.AutoShutdownMinutes -eq 60 -and -not $normal.InternetEnabled) 'ps-12: unreadable file -> -Kesin returns $null (caller keeps its settings); without it defaults as before'
$a = Get-ManagementSettings -Strict
Kontrol ($a.InternetEnabled -and $a.AutoShutdownMinutes -eq 90) 'ps-12: readable -> values'
Remove-Item -LiteralPath $ManagementSettingsFile -Force
$a = Get-ManagementSettings -Strict
Kontrol ($null -ne $a -and $a.AutoShutdownMinutes -eq 60) 'ps-12: really missing -> defaults (not $null)'
$hazirOlay = New-Object Threading.ManualResetEvent($false)
$is = [PowerShell]::Create()
[void]$is.AddScript({ param($y, $olay) [void]$olay.Set(); Start-Sleep -Milliseconds 60; [IO.File]::WriteAllText($y, '{"InternetEnabled":true}') }).AddArgument($ManagementSettingsFile).AddArgument($hazirOlay)
$sonucY = $is.BeginInvoke()
[void]$hazirOlay.WaitOne(10000)
$a = Get-ManagementSettings -Strict
[void]$is.EndInvoke($sonucY); $is.Dispose()
Kontrol ($a.InternetEnabled) 'ps-12: file missing for a moment (replace) -> waited and read'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ---- ps-13: durum.json is never missing for a reader while it is replaced ----
$d = [ordered]@{ Status = 'running'; Sayac = 0 }
Write-Status $d
$reader = [PowerShell]::Create()
[void]$reader.AddScript({
  param($path)
  $yok = 0; $okunan = 0; $end = (Get-Date).AddSeconds(3)
  while ((Get-Date) -lt $end) {
    try { [void][IO.File]::ReadAllText($path); $okunan++ }
    catch { $x = $_.Exception; if ($x.InnerException) { $x = $x.InnerException }; if ($x -is [System.IO.FileNotFoundException]) { $yok++ } }
  }
  @{ Yok = $yok; Okunan = $okunan }
}).AddArgument($StatusFile)
$okuma = $reader.BeginInvoke()
$sw = [Diagnostics.Stopwatch]::StartNew()
$atti = $false
for ($i = 1; $i -le 300 -and $sw.ElapsedMilliseconds -lt 2500; $i++) { $d.Sayac = $i; try { Write-Status $d } catch { $atti = $true } }
$r = $reader.EndInvoke($okuma)[0]; $reader.Dispose()
$last = Read-Status
Kontrol (-not $atti -and $r.Yok -eq 0 -and $r.Okunan -gt 100 -and $last.Status -ceq 'running') ('ps-13: ' + $i + ' writes while reading ' + $r.Okunan + ' times -> never missing (' + $r.Yok + '), never threw')
$k = New-Object IO.FileStream($StatusFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
$atti = $false; try { $d.Sayac = -1; Write-Status $d } catch { $atti = $true }
$k.Dispose()
Kontrol (-not $atti -and (Read-Status).Sayac -ne -1) 'ps-13: target held open for the whole retry time -> this write is skipped, no exception (main loop keeps running)'
Write-Status $d
Kontrol ((Read-Status).Sayac -eq -1 -and -not (Test-Path -LiteralPath ($StatusFile + '.tmp'))) 'ps-13: next write goes through, no temp file left'

# ---- ps-10: Yedek-Al -Koru keeps the zip being restored ----
$World = Join-Path $sahteKok 'bedrock\worlds\Test'
New-Item -ItemType Directory -Path $World -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $World 'level.dat'), 'x')
New-Item -ItemType Directory -Path $BackupsDir -Force | Out-Null
$adlar = 1..10 | ForEach-Object { 'backup_2020-01-' + $_.ToString('00') + '_10-00-00.zip' }
function Eski-Yedekler { foreach ($a in $adlar) { [IO.File]::WriteAllText((Join-Path $BackupsDir $a), 'z') } }
Eski-Yedekler
$y = New-Backup -Keep 'backup_2020-01-01_10-00-00.zip'
Kontrol ((Test-Path -LiteralPath (Join-Path $BackupsDir 'backup_2020-01-01_10-00-00.zip')) -and $y.Kept -ceq 'backup_2020-01-01_10-00-00.zip' -and @($y.Deleted).Count -eq 0 -and $y.Total -eq 11) ('ps-10: protected zip kept (Toplam ' + $y.Total + ')')
Start-Sleep -Milliseconds 1100
$y = New-Backup
Kontrol (-not (Test-Path -LiteralPath (Join-Path $BackupsDir 'backup_2020-01-01_10-00-00.zip')) -and @($y.Deleted).Count -eq 2 -and $y.Total -eq 10 -and $null -eq $y.Kept) 'ps-10: next normal backup trims back to 10'
Remove-Item -LiteralPath $ServerExe -Force
Sonuc-Yaz
