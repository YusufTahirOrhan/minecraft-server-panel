# ps-8: the host's hidden shutdown window (McSunucu.OturumSonu, real compiled type from the scratch host copy) and
# ps-7: the kill-on-close job object (McSunucu.Is). Power restore is NOT exercised here: the window is given "nothing to
# restore" (lid -1, no plan), so no power setting of this computer is read or written. Every process started here is a
# scratch child (powershell.exe) and is stopped at the end.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'oturum-is'
. (Join-Path $sahteYon 'common.ps1')
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $sahteYon 'server-host.ps1'), [ref]$t, [ref]$e)
$yt = ($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Initialize-HelperTypes' }, $false) | Select-Object -First 1).Extent.Text
. ([scriptblock]::Create($yt))
Initialize-HelperTypes
Kontrol ([bool]('MinecraftServerPanel.SessionEnd' -as [type]) -and [bool]('MinecraftServerPanel.JobObject' -as [type])) 'helper types compile under PowerShell 5.1 (C# 5)'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class TestPencere {
  [DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
}
'@
$surecler = New-Object System.Collections.Generic.List[System.Diagnostics.Process]
function Cocuk-Baslat([string]$command, [bool]$girdi) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -Command "' + $command + '"'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardInput = $girdi
  # same no-BOM guard as server-host.ps1 (a UTF-8 console would otherwise put a BOM in front of the first line)
  $suffix = [Console]::InputEncoding; [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
  try { $s = [System.Diagnostics.Process]::Start($psi) } finally { [Console]::InputEncoding = $suffix }
  $surecler.Add($s)
  return $s
}
try {
  # ---------------- ps-8 ----------------
  [MinecraftServerPanel.SessionEnd]::SavePowerState($PlanHighPerformance, $SubgroupButtons, $LidActionSetting, -1, '')
  $ok = [MinecraftServerPanel.SessionEnd]::Start('MinecraftServerPanelSessionEnd-test-' + $PID)
  Kontrol ($ok -and [MinecraftServerPanel.SessionEnd]::Window -ne [IntPtr]::Zero -and -not [MinecraftServerPanel.SessionEnd]::Ending) 'ps-8: hidden window created on its own thread'
  # stand-in for bedrock_server: exits when it reads "stop"
  $bds = Cocuk-Baslat 'while ($true) { $l = [Console]::In.ReadLine(); if ($null -eq $l) { exit 3 }; if ($l -eq ''stop'') { exit 0 } }' $true
  [MinecraftServerPanel.SessionEnd]::SetServer($bds)
  $h = [MinecraftServerPanel.SessionEnd]::Window
  $r = [TestPencere]::SendMessageW($h, 0x11, [IntPtr]::Zero, [IntPtr]::Zero)
  Kontrol ($r -eq [IntPtr]1 -and ([MinecraftServerPanel.SessionEnd]::Events -join ',') -ceq 'query' -and -not $bds.HasExited) 'ps-8: WM_QUERYENDSESSION -> allowed (1), nothing stopped yet'
  [void][TestPencere]::SendMessageW($h, 0x16, [IntPtr]::Zero, [IntPtr]::Zero)
  Kontrol (-not [MinecraftServerPanel.SessionEnd]::Ending -and ([MinecraftServerPanel.SessionEnd]::Events -join ',') -ceq 'query,cancel' -and -not $bds.HasExited) 'ps-8: WM_ENDSESSION(false) = shutdown cancelled -> nothing done'
  $sw = [Diagnostics.Stopwatch]::StartNew()
  [void][TestPencere]::SendMessageW($h, 0x16, [IntPtr]1, [IntPtr]::Zero)
  $sw.Stop()
  $olaylar = [MinecraftServerPanel.SessionEnd]::Events -join ','
  Kontrol ([MinecraftServerPanel.SessionEnd]::Ending -and $olaylar -ceq 'query,cancel,end,power-none,stop,server-stopped' -and $bds.HasExited -and $bds.ExitCode -eq 0) ('ps-8: WM_ENDSESSION(true) -> power step first, then stop sent and waited (' + $sw.ElapsedMilliseconds + ' ms): ' + $olaylar)
  Kontrol ($olaylar -notmatch 'lid|plan') 'ps-8: no power API called when there is nothing to restore'

  # ---------------- ps-7 ----------------
  $ebeveynBetik = Join-Path $calisma 'ebeveyn.ps1'
  $pidDosya = Join-Path $calisma 'pidler.txt'
  $ps = (Join-Path $PSHOME 'powershell.exe')
  $body = $yt + "`r`n" + @"
`$ErrorActionPreference = 'Stop'
Initialize-HelperTypes
`$j = [MinecraftServerPanel.JobObject]::Create()
function Baslat([bool]`$miras) {
  `$psi = New-Object System.Diagnostics.ProcessStartInfo('$ps')
  `$psi.Arguments = '-NoProfile -NonInteractive -Command Start-Sleep -Seconds 120'
  `$psi.UseShellExecute = `$false; `$psi.CreateNoWindow = `$true; `$psi.RedirectStandardInput = `$miras
  return [System.Diagnostics.Process]::Start(`$psi)
}
`$a = Baslat `$false
[MinecraftServerPanel.JobObject]::Assign(`$j, `$a.Handle)
`$b = Baslat `$true   # like bedrock_server / the Tunel child: started later with handle inheritance, not in the job
[IO.File]::WriteAllText('$pidDosya', ([string]`$a.Id + ' ' + [string]`$b.Id))
Start-Sleep -Seconds 120
"@
  [IO.File]::WriteAllText($ebeveynBetik, $body, (New-Object Text.UTF8Encoding($true)))
  $psi = New-Object System.Diagnostics.ProcessStartInfo($ps)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $ebeveynBetik + '"'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $ebeveyn = [System.Diagnostics.Process]::Start($psi)
  $surecler.Add($ebeveyn)
  $end = (Get-Date).AddSeconds(60)
  while (-not (Test-Path -LiteralPath $pidDosya) -and (Get-Date) -lt $end -and -not $ebeveyn.HasExited) { Start-Sleep -Milliseconds 200 }
  $idler = @(([IO.File]::ReadAllText($pidDosya)).Split(' ') | ForEach-Object { [int]$_ })
  $isteki = [System.Diagnostics.Process]::GetProcessById($idler[0]); $surecler.Add($isteki)
  $distaki = [System.Diagnostics.Process]::GetProcessById($idler[1]); $surecler.Add($distaki)
  Kontrol (-not $isteki.HasExited -and -not $distaki.HasExited) 'ps-7: parent started a job child (playitd stand-in) and an inheriting non-job child (BDS stand-in)'
  $ebeveyn.Kill()   # TerminateProcess: no finally block runs (Task Manager "End task")
  [void]$ebeveyn.WaitForExit(5000)
  $oldu = $isteki.WaitForExit(5000)
  Kontrol ($oldu -and -not $distaki.HasExited) 'ps-7: parent killed -> the job child is killed by Windows; the non-job child keeps running (job handle not inherited)'
} finally {
  foreach ($s in $surecler) { try { if (-not $s.HasExited) { $s.Kill(); [void]$s.WaitForExit(5000) } } catch { } }
}
Kontrol (@($surecler | Where-Object { -not $_.HasExited }).Count -eq 0) 'all test processes stopped'
# BOM guard: the host must start bedrock_server with a BOM-less console input encoding
$hostMetni = [IO.File]::ReadAllText((Join-Path $sahteYon 'server-host.ps1'))
Kontrol ($hostMetni -match '\[Console\]::InputEncoding = New-Object System\.Text\.UTF8Encoding\(\$false\)' -and $hostMetni -match 'finally \{\s*if \(\$null -ne \$oldInputEncoding\)') 'host starts BDS with BOM-less console input encoding and restores it'
Sonuc-Yaz
