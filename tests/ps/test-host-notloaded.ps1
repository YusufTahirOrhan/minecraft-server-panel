# Host functions when internet.ps1 could not be loaded (only common.ps1 is loaded): the server must run normally.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'host-notloaded'
. (Join-Path $fakeApp 'common.ps1')
Check (-not (Get-Command -Name 'Get-InternetText' -ErrorAction SilentlyContinue) -and -not (Get-Command -Name 'Invoke-PlayitIpc' -ErrorAction SilentlyContinue)) 'internet.ps1 functions are not defined'
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$t, [ref]$e)
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left.Extent.Text -notin '$created', '$mutex', '$ErrorActionPreference') { . ([scriptblock]::Create($s.Extent.Text)) }
}
$script:internetLoaded = $false
$script:writer = New-Object System.IO.StringWriter
$script:rawItems = New-Object System.Collections.Generic.List[string]
function Send-ServerInputRaw([string]$command) { $script:rawItems.Add($command) }
function Write-Status($d) { $script:statusWriting++ }
function Get-LocalIPs { '192.168.1.10' }
function Get-Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
$script:p = [pscustomobject]@{ HasExited = $false }
$script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $true; WelcomeText = $DefaultWelcome; InternetEnabled = $true; PhoneAccess = $false }
$script:status = [ordered]@{ Status = 'starting'; Ready = $null; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 60; IdleSince = $null; Internet = (New-InternetStatus) }
$script:shutdown = $null
$text = 'İnternetten katılım bileşeni (internet.ps1) yüklenemedi; uygulamayı yeniden kurun.'

$wasThrown = $null
try {
  Receive-ServerLine '[2026-12-06 10:00:00:000 INFO] Server started.'
  Check ($status.Status -ceq 'running' -and $status.Internet.Status -ceq 'error' -and $status.Internet.Message -ceq $text) 'Server started -> server runs, Internet hata with the component text'
  Invoke-InternetPoll $true; Invoke-InternetPoll $true
  Reset-InternetRetry
  Check ($status.Internet.Message -ceq $text -and @(Get-Messages | Where-Object { $_ -ceq ('İnternetten katılım başlatılamadı: ' + $text) }).Count -eq 1) 'polls and retry keep the same state, logged once'
  $script:settings.InternetEnabled = $false
  Sync-InternetSetting
  Check ($status.Internet.Status -ceq 'off' -and (Get-Messages) -ccontains 'İnternetten katılım kapatıldı.') 'turning it off -> kapali'
  $script:settings.InternetEnabled = $true
  $k = Start-ServerShutdown $false
  $script:listResult = 0
  Step-ServerShutdown $k; Step-ServerShutdown $k; Step-ServerShutdown $k   # liste -> stop -> playit stopped -> stop sent (ps-14)
  Check ($k.Stage -ceq 'wait' -and $script:rawItems -contains 'stop') 'shutdown still sends stop'
} catch { $wasThrown = $_ }
Check ($null -eq $wasThrown) ('no exception escaped: ' + $wasThrown)
$m = Get-Messages
Check (@($m | Where-Object { $_ -match 'ERROR|WARNING|HATA|UYARI|not recognized|tanınmıyor' }).Count -eq 0) ('no errors logged: ' + (($m | Where-Object { $_ -match 'ERROR|WARNING|HATA|UYARI' }) -join ' / '))
Write-Outcome
