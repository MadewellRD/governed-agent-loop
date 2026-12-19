# Every tracked PowerShell file parses cleanly and carries no Error-severity
# PSScriptAnalyzer finding.

BeforeDiscovery {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $scriptCases = @(& git -C $root ls-files -- '*.ps1' |
    ForEach-Object { @{ Name = $_; Path = (Join-Path $root $_) } })
}

BeforeAll {
  function Get-ParseErrors([string] $Path) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    return ,@($errors)
  }
}

Describe 'PowerShell sources' {

  It 'the tracked script list is not empty' -ForEach @(@{ Count = $scriptCases.Count }) {
    $Count | Should -BeGreaterThan 0
  }

  It '<Name> parses with no errors' -ForEach $scriptCases {
    $errors = Get-ParseErrors $Path
    ($errors | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join "`n" | Should -BeNullOrEmpty
  }

  It '<Name> has no Error-severity analyzer findings' -ForEach $scriptCases {
    $findings = @(Invoke-ScriptAnalyzer -Path $Path -Severity Error)
    ($findings | ForEach-Object { "$($_.RuleName) line $($_.Line): $($_.Message)" }) -join "`n" | Should -BeNullOrEmpty
  }

  It 'reports a parse error in a broken script (negative control)' {
    $broken = Join-Path $TestDrive 'broken.ps1'
    [System.IO.File]::WriteAllText($broken, "function Get-Broken {`n  if (`$true) {`n")
    (Get-ParseErrors $broken).Count | Should -BeGreaterThan 0
  }
}
