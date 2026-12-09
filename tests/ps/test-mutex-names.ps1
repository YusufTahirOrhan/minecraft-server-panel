# Test isolation of the mutex names (MSP_TEST_MUTEX_SUFFIX): without the variable every name is the real one; a valid value
# (1-16 characters [A-Za-z0-9-]) is appended as '.<value>' to every name; any other value is ignored. Checked for the PowerShell
# definitions (app\common.ps1, setup.ps1, app\migrate.ps1: only their mutex lines are evaluated, nothing else of the scripts runs)
# and for the C# helper (app\src\MutexNames.cs, compiled with Add-Type), which must agree. Also checks that every mutex name
# literal in app\ and setup.ps1 goes through the suffix. No mutex is created here.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'mutex-names'

$variable = 'MSP_TEST_MUTEX_SUFFIX'
$outerValue = [Environment]::GetEnvironmentVariable($variable)
if ($outerValue) { Check ($outerValue -cmatch '^[A-Za-z0-9-]{1,16}\z') ('the test run sets a valid suffix: ' + $outerValue) }
else { Write-Host 'NOTE  MSP_TEST_MUTEX_SUFFIX is not set (run through tests\run-tests.ps1 to have it)' }

# The mutex lines of a script: its suffix function and the top-level assignments of variables named *Mutex*.
function Get-MutexCode([string]$path) {
  $tokens = $null; $errors = $null
  $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
  if (@($errors).Count) { throw ('parse errors in ' + $path) }
  $parts = foreach ($s in $ast.EndBlock.Statements) {
    if ($s -is [Management.Automation.Language.FunctionDefinitionAst] -and @('Get-MutexNameSuffix', 'Get-MigrationMutexSuffix') -ccontains $s.Name) { $s.Extent.Text }
    elseif ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left -is [Management.Automation.Language.VariableExpressionAst] -and $s.Left.VariablePath.UserPath -like '*Mutex*') { $s.Extent.Text }
  }
  $parts -join "`r`n"
}
$codes = [ordered]@{
  common  = Get-MutexCode (Join-Path $Live 'common.ps1')
  setup   = Get-MutexCode (Join-Path $RepoRoot 'setup.ps1')
  migrate = Get-MutexCode (Join-Path $Live 'migrate.ps1')
}
# Names of each script for one value of the variable ($null: not set).
function Get-MutexNames([string]$which, $value) {
  $old = [Environment]::GetEnvironmentVariable($variable)
  [Environment]::SetEnvironmentVariable($variable, $value)
  try {
    $code = [scriptblock]::Create($codes[$which])
    switch ($which) {
      'common'  { & { . $code; @($HostMutexName, $UpdateMutexName, $MaintenanceMutexName, $PanelMutexName, $InternetMutexName, $AutoUpdateMutexName, $AppUpdateMutexName) } }
      'setup'   { & { . $code; @($HostMutexName, $UpdateMutexName, $MaintenanceMutexName, $AutoUpdateMutexName, $AppUpdateMutexName) + @($LegacyMutexNames) } }
      'migrate' { & { . $code; @($MigrationLegacyMutexes.Values) } }
    }
  } finally { [Environment]::SetEnvironmentVariable($variable, $old) }
}
$real = [ordered]@{
  common  = @('Local\MinecraftServerPanel.Host', 'Local\MinecraftServerPanel.Update', 'Local\MinecraftServerPanel.Restore', 'Local\MinecraftServerPanel.Panel', 'Local\MinecraftServerPanel.Internet', 'Local\MinecraftServerPanel.AutoUpdate', 'Local\MinecraftServerPanel.AppUpdate')
  setup   = @('Local\MinecraftServerPanel.Host', 'Local\MinecraftServerPanel.Update', 'Local\MinecraftServerPanel.Restore', 'Local\MinecraftServerPanel.AutoUpdate', 'Local\MinecraftServerPanel.AppUpdate', 'Local\MCBedrockSunucuHost', 'Local\MCBedrockSunucuGuncelleme', 'Local\MCBedrockSunucuBakim')
  migrate = @('Local\MCBedrockSunucuHost', 'Local\MCBedrockSunucuGuncelleme', 'Local\MCBedrockSunucuBakim', 'Local\MCBedrockSunucuInternet', 'Local\MCBedrockSunucuPaneli')
}
$valid = @('abc-1', 'test-4711', 'A1b2C3d4E5f6G7h8', 'x', '-')
$invalid = @('', ' ', 'a b', 'a.b', 'a_b', ('x' * 17), ("abc" + "`n"), 'ab\c', ('a' + [char]0x00C7), '../x', 'Local\X', ([string][char]0x0130))
foreach ($which in $codes.Keys) {
  $names = @(Get-MutexNames $which $null)
  Check (($names -join '|') -ceq ($real[$which] -join '|')) ($which + ': without the variable the names are the real ones (' + ($names -join ', ') + ')')
  foreach ($v in $valid) {
    $names = @(Get-MutexNames $which $v)
    Check (($names -join '|') -ceq (@($real[$which] | ForEach-Object { $_ + '.' + $v }) -join '|')) ($which + ': valid value "' + $v + '" is appended to every name')
  }
  $bad = @($invalid | Where-Object { (@(Get-MutexNames $which $_) -join '|') -cne ($real[$which] -join '|') })
  Check ($bad.Count -eq 0) ($which + ': invalid values are ignored (' + $invalid.Count + ' values)')
}

# C#: the same rule (SuffixOf), and the suffix a process reads from its environment at start (child processes).
$cs = Join-Path $Live 'src\MutexNames.cs'
Add-Type -Path $cs
. ([scriptblock]::Create($codes.common))   # Get-MutexNameSuffix of common.ps1
$disagree = @(@($valid) + @($invalid) + @($null) | Where-Object { [MinecraftServerPanel.MutexNames]::SuffixOf($_) -cne (Get-MutexNameSuffix $_) })
Check ($disagree.Count -eq 0) ('C# MutexNames.SuffixOf and PowerShell Get-MutexNameSuffix agree on ' + ($valid.Count + $invalid.Count + 1) + ' values')
Check ([MinecraftServerPanel.MutexNames]::SuffixVariable -ceq $variable -and [MinecraftServerPanel.MutexNames]::MaxSuffixLength -eq 16) 'C# uses the same variable name and length limit'
$childCode = "Add-Type -Path '" + $cs.Replace("'", "''") + "'; [MinecraftServerPanel.MutexNames]::Of('Local\MinecraftServerPanel.Host') + '|' + [MinecraftServerPanel.MutexNames]::Suffix"
foreach ($case in @(@($null, 'Local\MinecraftServerPanel.Host|'), @('zz-9', 'Local\MinecraftServerPanel.Host.zz-9|.zz-9'), @('bad value', 'Local\MinecraftServerPanel.Host|'))) {
  $old = [Environment]::GetEnvironmentVariable($variable)
  [Environment]::SetEnvironmentVariable($variable, $case[0])
  try { $out = [string](& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -Command $childCode) }
  finally { [Environment]::SetEnvironmentVariable($variable, $old) }
  Check ($out.Trim() -ceq $case[1]) ('C# process with the variable ' + $(if ($null -eq $case[0]) { 'not set' } else { '"' + $case[0] + '"' }) + ': ' + $out.Trim())
}

# Every mutex name literal goes through the suffix. PowerShell: each string token with Local\ (comments are not tokens of that
# kind) is on a line that appends $MutexNameSuffix / $MigrationMutexSuffix. C#: each @"Local\ literal is inside MutexNames.Of(.
$psMissing = New-Object System.Collections.Generic.List[string]
$psFiles = @(Get-ChildItem -LiteralPath $Live -File -Filter '*.ps1' | ForEach-Object { $_.FullName }) + (Join-Path $RepoRoot 'setup.ps1')
$psCount = 0
foreach ($f in $psFiles) {
  $tokens = $null; $errors = $null
  [void][Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors)
  $lines = [IO.File]::ReadAllLines($f)
  foreach ($t in $tokens) {
    if ($t -is [Management.Automation.Language.StringToken] -and $t.Value -like 'Local\*') {
      $psCount++
      $line = $lines[$t.Extent.StartLineNumber - 1]
      if ($line -notmatch '\$(MutexNameSuffix|MigrationMutexSuffix)\b') { $psMissing.Add((Split-Path -Leaf $f) + ':' + $t.Extent.StartLineNumber) }
    }
  }
}
Check ($psCount -ge 16 -and $psMissing.Count -eq 0) ('PowerShell: all ' + $psCount + ' mutex name literals get the suffix' + $(if ($psMissing.Count) { '; missing: ' + ($psMissing -join ', ') }))
$csMissing = New-Object System.Collections.Generic.List[string]
$csCount = 0
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $Live 'src') -File -Filter '*.cs')) {
  $n = 0
  foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
    $n++
    $code = [regex]::Replace($line, '^\s*//.*$', '')
    foreach ($m in [regex]::Matches($code, '@"Local\\')) {
      $csCount++
      if ($code.Substring(0, $m.Index) -notmatch 'MutexNames\.Of\($') { $csMissing.Add($f.Name + ':' + $n) }
    }
  }
}
Check ($csCount -ge 14 -and $csMissing.Count -eq 0) ('C#: all ' + $csCount + ' mutex name literals go through MutexNames.Of' + $(if ($csMissing.Count) { '; missing: ' + ($csMissing -join ', ') }))
# The C# panel guards with the same names as the scripts (an update started automatically blocks the same operations).
$panelCs = [IO.File]::ReadAllText((Join-Path $Live 'src\ServerPanel.cs'))
$csNames = @([regex]::Matches($panelCs, '@"(Local\\MinecraftServerPanel\.[A-Za-z]+)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$shared = @($real.setup | Where-Object { $_ -like 'Local\MinecraftServerPanel.*' })
Check (@($shared | Where-Object { $csNames -cnotcontains $_ }).Count -eq 0) ('ServerPanel.cs uses the Host, Update, Restore, AutoUpdate and AppUpdate names of the scripts (' + ($csNames -join ', ') + ')')
Check ([IO.File]::ReadAllText((Join-Path $TestsDir 'run-tests.ps1')) -match "\`$env:MSP_TEST_MUTEX_SUFFIX = ") 'tests\run-tests.ps1 sets MSP_TEST_MUTEX_SUFFIX for the suites'
Write-Outcome
