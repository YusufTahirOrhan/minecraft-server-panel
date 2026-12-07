# Shared settings of the test suites (dot-source this file). Defines:
#   $RepoRoot      the repository (the parent of this tests folder); the code under test is always taken from here
#   $TestsDir      this tests folder
#   $TestWorkRoot  scratch folder OUTSIDE the repository for everything the tests write:
#                  $env:MSP_TEST_WORK if set, else $env:RUNNER_TEMP\msp-tests (GitHub Actions), else %TEMP%\msp-tests
#   $IsCI          running on a CI server ($env:CI or $env:GITHUB_ACTIONS set)
#   Get-TestWorkDir <name>             a folder below $TestWorkRoot (not created)
#   Get-HistoryTree <commit>           the tree of an old version, extracted once from git history (git archive) below
#                                      $TestWorkRoot\history; needs the full history (actions/checkout fetch-depth: 0)
# Nothing here writes outside $TestWorkRoot.
$TestsDir = $PSScriptRoot
$RepoRoot = [IO.Path]::GetFullPath((Split-Path -Parent $TestsDir))
$IsCI = [bool]($env:CI -or $env:GITHUB_ACTIONS)
if ($env:MSP_TEST_WORK) { $TestWorkRoot = $env:MSP_TEST_WORK }
elseif ($env:RUNNER_TEMP) { $TestWorkRoot = Join-Path $env:RUNNER_TEMP 'msp-tests' }
else { $TestWorkRoot = Join-Path ([IO.Path]::GetTempPath()) 'msp-tests' }
$TestWorkRoot = [IO.Path]::GetFullPath($TestWorkRoot).TrimEnd('\')
if ($TestWorkRoot.Length -lt 8 -or $TestWorkRoot -like '*mcserver*' -or
    ($TestWorkRoot + '\').StartsWith($RepoRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -or
    ($RepoRoot.TrimEnd('\') + '\').StartsWith($TestWorkRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
  throw ('SAFETY: unsuitable test work folder: ' + $TestWorkRoot)
}
[void][IO.Directory]::CreateDirectory($TestWorkRoot)
# The C# probes only run against a panel copy below a folder that has this marker.
$TestWorkMarker = Join-Path $TestWorkRoot '.msp-test-work'
if (-not [IO.File]::Exists($TestWorkMarker)) { [IO.File]::WriteAllText($TestWorkMarker, 'Scratch folder of the Minecraft Server Panel tests; safe to delete.') }

# Old versions used as test inputs (from this repository's history).
$HistoryV20Review = '5a36da8df8648c9b8b9f515898dc55e961a463c8'   # 2.0 + review fixes: kurulum.ps1 (setup test section Q0)
$HistoryV21       = '32200e795e6cbb95c29d50878e9bd16b46af4e3e'   # 2.1: installer, _yonetim app (setup section Q, migration tests)

function Get-TestWorkDir([string]$name) { Join-Path $TestWorkRoot $name }

# Extracts the whole tree of <commit> (byte for byte as git checks them out, BOM and CRLF included) once into
# $TestWorkRoot\history\<commit>; returns that folder.
function Get-HistoryTree([string]$commit) {
  $dest = Join-Path $TestWorkRoot ('history\' + $commit)
  $done = Join-Path $dest '.complete'
  if ([IO.File]::Exists($done)) { return $dest }
  if ([IO.Directory]::Exists($dest)) { [IO.Directory]::Delete($dest, $true) }
  [void][IO.Directory]::CreateDirectory($dest)
  $zip = $dest + '.zip'
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { $out = & git -C $RepoRoot archive --format=zip ('--output=' + $zip) $commit 2>&1 | ForEach-Object { [string]$_ } }
  finally { $ErrorActionPreference = $old }
  if ($LASTEXITCODE -ne 0) { throw ('git archive ' + $commit + ' failed (the tests need the full git history, e.g. actions/checkout with fetch-depth: 0): ' + ($out -join ' ')) }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
  [IO.File]::Delete($zip)
  [IO.File]::WriteAllText($done, $commit)
  return $dest
}
