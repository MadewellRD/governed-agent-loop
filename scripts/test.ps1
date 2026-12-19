# test.ps1
#
# The kit's contract tests. Runs the Pester suite under tests/ and exits with
# the number of failed tests, blocks and containers. A skipped test counts as
# a failure: the kit never gets green by skipping (GALFIX section 4, rule 1).
#
# The module versions below are pinned, and .github/workflows/kit-check.yml
# installs exactly these. Change both together or not at all.
#
# Invoke from the repository root:  pwsh -NoProfile -Command ./scripts/test.ps1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$MinimumPowerShell = [version]'7.4'
$PesterVersion     = [version]'5.9.2'
$AnalyzerVersion   = [version]'1.25.0'

if ($PSVersionTable.PSVersion -lt $MinimumPowerShell) {
  Write-Host "test: PowerShell $MinimumPowerShell or later is required; found $($PSVersionTable.PSVersion)"
  exit 1
}

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

foreach ($m in @(
    @{ Name = 'Pester';           Version = $PesterVersion },
    @{ Name = 'PSScriptAnalyzer'; Version = $AnalyzerVersion })) {
  $installed = @(Get-Module -ListAvailable -Name $m.Name | Where-Object { $_.Version -eq $m.Version })
  if ($installed.Count -eq 0) {
    Write-Host "test: $($m.Name) $($m.Version) is not installed."
    Write-Host "      Install-Module $($m.Name) -RequiredVersion $($m.Version) -Scope CurrentUser"
    exit 1
  }
  Remove-Module -Name $m.Name -ErrorAction SilentlyContinue
  Import-Module -Name $m.Name -RequiredVersion $m.Version -Force
}

$config = New-PesterConfiguration
$config.Run.Path = Join-Path $root 'tests'
$config.Run.PassThru = $true
$config.Run.Exit = $false
$config.Output.Verbosity = 'Detailed'

$result = Invoke-Pester -Configuration $config

$failed = $result.FailedCount + $result.FailedBlocksCount + $result.FailedContainersCount
if ($result.SkippedCount -gt 0) {
  Write-Host "test: $($result.SkippedCount) skipped test(s); a skipped test is a failure here"
  $failed += $result.SkippedCount
}
if ($result.TotalCount -eq 0) {
  Write-Host 'test: no tests ran; an empty suite is a failure'
  $failed += 1
}

Write-Host ''
if ($failed -eq 0) { Write-Host "test: PASS ($($result.PassedCount) passed)"; exit 0 }
Write-Host "test: $failed failure(s)"
exit $failed
