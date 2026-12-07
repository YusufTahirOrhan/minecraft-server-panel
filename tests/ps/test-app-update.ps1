# Panel update notice (PowerShell side): app\VERSION (the single version source) and common.ps1 Get-AppVersion, the
# UpdateCheckEnabled setting rule in Get-ManagementSettings (the same rule as ServerPanel.cs), build.ps1 and setup.ps1 wiring
# (text checks). The request itself is made only by the panel (see the C# probe); nothing here touches the network.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'app-update'
. $ortakYol
$utf8 = New-Object System.Text.UTF8Encoding($false)
$repo = Split-Path -Parent $Canli

# ================= app\VERSION =================
$vf = Join-Path $Canli 'VERSION'
$vb = [IO.File]::ReadAllBytes($vf)
$vt = [Text.Encoding]::ASCII.GetString($vb)
Kontrol ($vt.Trim() -cmatch '^[0-9]+\.[0-9]+\.[0-9]+$' -and -not ($vb.Length -ge 3 -and $vb[0] -eq 0xEF)) ('repo app\VERSION is X.Y.Z without BOM: ' + $vt.Trim())
Kontrol ($AppVersionFile -ceq (Join-Path $sahteYon 'VERSION')) 'common.ps1: $AppVersionFile = app\VERSION'
Kontrol ($null -eq (Get-AppVersion)) 'Get-AppVersion: missing file -> $null'
foreach ($c in @(@("3.0.0`r`n", '3.0.0'), @('10.20.30', '10.20.30'), @("  3.1.2  ", '3.1.2'))) {
  [IO.File]::WriteAllText($AppVersionFile, $c[0], $utf8)
  Kontrol ((Get-AppVersion) -ceq $c[1]) ('Get-AppVersion: "' + $c[0].Trim() + '" -> ' + $c[1])
}
foreach ($c in @('', '3.0', 'v3.0.0', '3.0.0.0', '3.0.0-beta', 'abc', '123456.0.0')) {
  [IO.File]::WriteAllText($AppVersionFile, $c, $utf8)
  Kontrol ($null -eq (Get-AppVersion)) ('Get-AppVersion: invalid "' + $c + '" -> $null')
}
[IO.File]::Copy($vf, $AppVersionFile, $true)
Kontrol ((Get-AppVersion) -ceq $vt.Trim()) 'Get-AppVersion reads the repo version'

# ================= UpdateCheckEnabled =================
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
Kontrol ((Get-ManagementSettings).UpdateCheckEnabled -eq $true) 'settings: on when the file is missing'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"en"}', $utf8)
Kontrol ((Get-ManagementSettings).UpdateCheckEnabled -eq $true) 'settings: on when the key is missing'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"UpdateCheckEnabled":false}', $utf8)
Kontrol ((Get-ManagementSettings).UpdateCheckEnabled -eq $false) 'settings: false read'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"UpdateCheckEnabled":true}', $utf8)
Kontrol ((Get-ManagementSettings).UpdateCheckEnabled -eq $true) 'settings: true read'
foreach ($v in @('"false"', '0', 'null', '""', '[]', '{}')) {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"UpdateCheckEnabled":' + $v + '}', $utf8)
  Kontrol ((Get-ManagementSettings).UpdateCheckEnabled -eq $true) ('settings: invalid ' + $v + ' -> on (default)')
}
[IO.File]::WriteAllText($ManagementSettingsFile, '{"UpdateCheckEnabled":false,"SecondBackupFolder":5}', $utf8)
$a = Get-ManagementSettings
Kontrol ($a.UpdateCheckEnabled -eq $false -and $a.SecondBackupFolder -ceq '' -and $a.Keys.Count -eq 11) 'settings: one invalid key does not affect UpdateCheckEnabled; 11 keys'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= wiring (text checks) =================
$build = [IO.File]::ReadAllText((Join-Path $Canli 'src\build.ps1'), [Text.Encoding]::UTF8)
Kontrol ($build.Contains("Join-Path `$management 'VERSION'") -and $build.Contains('AssemblyInformationalVersion') -and $build.Contains('Remove-Item -LiteralPath $versionSource')) 'build.ps1: reads app\VERSION, compiles it into the version attributes, deletes the temporary source'
$setup = [IO.File]::ReadAllText((Join-Path $repo 'setup.ps1'), [Text.Encoding]::UTF8)
Kontrol ($setup.Contains("'src\ServerPanel.cs', 'src\build.ps1', 'VERSION')") -and $setup.Contains("`$list.Add('VERSION')")) 'setup.ps1: VERSION is a required file and is copied'
$cs = [IO.File]::ReadAllText((Join-Path $Canli 'src\ServerPanel.cs'), [Text.Encoding]::UTF8)
Kontrol ($cs.Contains('"https://api.github.com/repos/YusufTahirOrhan/minecraft-server-panel/releases/latest"') -and $cs.Contains('request.UserAgent = "MinecraftServerPanel/" + PanelVersion;') -and $cs -notmatch 'const string PanelVersion = "') 'ServerPanel.cs: fixed API URL, generic User-Agent, no hard-coded version'
Kontrol (-not [regex]::IsMatch($cs, '(?i)(Download|Install)\w*\(\s*AppUpdate|DownloadFile\(')) 'ServerPanel.cs: nothing is downloaded or installed for the update notice'
Sonuc-Yaz
