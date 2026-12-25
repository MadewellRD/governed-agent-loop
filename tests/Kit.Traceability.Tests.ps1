# Every ledger id has exactly one row in TRACEABILITY.md, and kit-check rule 12
# is load-bearing: deleting a row, pointing an anchor at text its artifact lacks,
# naming an artifact that does not cite the id, or dropping an advisory reason
# each fails it (GAL-D42). The protocol's state table also covers every state
# the loop-state schema allows (GAL-D40).

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $tracked = @(& git -C $root ls-files)
  $ledgerText = [System.IO.File]::ReadAllText((Join-Path $root 'docs/DECISIONS.md'))
  $ledgerIds = @([regex]::Matches($ledgerText, '(?m)^### (GAL-D[0-9]+(?:-C[0-9]+)?):') | ForEach-Object { $_.Groups[1].Value })
  $traceText = [System.IO.File]::ReadAllText((Join-Path $root 'TRACEABILITY.md'))
  $rowIds = @([regex]::Matches($traceText, '(?m)^\| (GAL-D[0-9]+(?:-C[0-9]+)?) \|') | ForEach-Object { $_.Groups[1].Value })

  # A fresh git repository holding a copy of every tracked file, so each
  # negative control mutates its own tree.
  function New-KitCopy {
    $copy = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    foreach ($f in $tracked) {
      $dst = Join-Path $copy $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst)
      Copy-Item -LiteralPath (Join-Path $root $f) -Destination $dst
    }
    & git -C $copy init -q 2>$null
    & git -C $copy -c core.autocrlf=true add -A 2>$null
    return $copy
  }

  function Invoke-KitCheck([string] $Copy) {
    $out = & pwsh -NoProfile -File (Join-Path $Copy 'scripts/kit-check.ps1') 2>&1 | Out-String
    [pscustomobject]@{ Exit = $LASTEXITCODE; Output = $out }
  }

  # Replaces the whole TRACEABILITY.md row for one id in a copy.
  function Edit-TraceRow([string] $Copy, [string] $Id, [string] $Row) {
    $path = Join-Path $Copy 'TRACEABILITY.md'
    $t = [System.IO.File]::ReadAllText($path)
    $pattern = '(?m)^\| ' + [regex]::Escape($Id) + ' \|[^\r\n]*\r?\n'
    [regex]::Matches($t, $pattern).Count | Should -Be 1
    $replacement = if ($Row) { $Row + "`n" } else { '' }
    [System.IO.File]::WriteAllText($path, [regex]::Replace($t, $pattern, { param($m) $replacement }))
  }
}

Describe 'Traceability table' {

  It 'has a ledger of at least 44 entries' {
    $ledgerIds.Count | Should -BeGreaterOrEqual 44
  }

  It 'has exactly one row per ledger heading' {
    @($rowIds | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }) -join ', ' | Should -BeNullOrEmpty
    (@($rowIds | Sort-Object) -join ',') | Should -Be (@($ledgerIds | Sort-Object) -join ',')
  }

  It 'covers every loop-state enum value in the protocol state table (AC-P04-1)' {
    $schema = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/loop-state.schema.json')) | ConvertFrom-Json
    $states = @($schema.properties.state.enum)
    $states.Count | Should -Be 7
    $pmTick = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/pm-tick.md'))
    $missing = foreach ($s in $states) {
      if ($pmTick -notmatch ('(?m)^\| `' + [regex]::Escape($s) + '` \|')) { $s }
    }
    @($missing) -join ', ' | Should -BeNullOrEmpty
  }
}

Describe 'kit-check traceability rule' {

  It 'passes on an exact copy of the kit' {
    $r = Invoke-KitCheck (New-KitCopy)
    $r.Output | Should -Match 'traceability: all [0-9]+ ledger ids mapped'
    $r.Output | Should -Not -Match 'FAIL  (ledger GAL-D[0-9-C]+ has no row|TRACEABILITY)'
  }

  It 'fails when a ledger id has no row (negative control)' {
    $copy = New-KitCopy
    Edit-TraceRow $copy 'GAL-D19' ''
    $r = Invoke-KitCheck $copy
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape('ledger GAL-D19 has no row in TRACEABILITY.md'))
  }

  It 'fails when an operative anchor is not in its artifact (negative control)' {
    $copy = New-KitCopy
    Edit-TraceRow $copy 'GAL-D40' '| GAL-D40 | `protocol/pm-tick.md` | No such sentence is in the protocol | operative |  |'
    $r = Invoke-KitCheck $copy
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape("TRACEABILITY.md row GAL-D40: anchor 'No such sentence is in the protocol' is not in protocol/pm-tick.md"))
  }

  It 'fails when an operative artifact does not cite the id (negative control)' {
    $copy = New-KitCopy
    Edit-TraceRow $copy 'GAL-D19' '| GAL-D19 | `LICENSE` | Permission | operative |  |'
    $r = Invoke-KitCheck $copy
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape('TRACEABILITY.md row GAL-D19: LICENSE does not cite GAL-D19'))
  }

  It 'fails when an advisory row gives no reason (negative control)' {
    $copy = New-KitCopy
    Edit-TraceRow $copy 'GAL-D30' '| GAL-D30 | none | none | advisory |  |'
    $r = Invoke-KitCheck $copy
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape('TRACEABILITY.md row GAL-D30 is advisory with no reason'))
  }
}
