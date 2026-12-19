# Repository hygiene the kit relies on.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
}

Describe 'Repository hygiene' {

  It 'ignores .worktrees/, where every supervisor and item worktree lives' {
    & git -C $root check-ignore -q '.worktrees/any-item/file.txt'
    $LASTEXITCODE | Should -Be 0
  }

  It 'does not ignore a tracked kit path (negative control for the ignore check)' {
    & git -C $root check-ignore -q 'protocol/pm-tick.md'
    $LASTEXITCODE | Should -Be 1
  }
}

# The agent's receipt lives in the receipts directory (GAL-D39), the supervisor
# publishes (GAL-D18), and no Markdown line opens a glued blockquote. Search
# strings are assembled at run time so this file does not match itself. The
# ledger is append-only, so its history (GAL-D18's rejected option) is exempt
# from the push check.
Describe 'Instruction surface agrees with the receipts and publish rulings' {

  BeforeAll {
    $tracked = @(& git -C $root ls-files)
    function Find-Tracked([string[]] $Paths, [string] $Pattern) {
      foreach ($f in $Paths) {
        $n = 0
        foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $root $f))) {
          $n++
          if ($line -match $Pattern) { "$f`:$n" }
        }
      }
    }
  }

  It 'names no receipt path under the loop home (AC-P06-1)' {
    $needle = [regex]::Escape('LOOP_HOME' + '}}/receipts')
    @(Find-Tracked $tracked $needle) -join '; ' | Should -BeNullOrEmpty
  }

  It 'gives publishing to the supervisor everywhere outside the ledger (AC-P06-2)' {
    $needle = 'operator' + ' pushes'
    @(Find-Tracked @($tracked | Where-Object { $_ -ne 'docs/DECISIONS.md' }) $needle) -join '; ' | Should -BeNullOrEmpty
  }

  It 'has no Markdown line that starts with a glued blockquote (AC-P06-3)' {
    @(Find-Tracked @($tracked | Where-Object { $_ -like '*.md' }) ('^' + '>>')) -join '; ' | Should -BeNullOrEmpty
  }

  It 'finds a glued blockquote when one is planted (negative control for AC-P06-3)' {
    $planted = Join-Path $TestDrive 'planted.md'
    [System.IO.File]::WriteAllText($planted, "> one`n" + '>' + "> two`n")
    $hits = foreach ($line in [System.IO.File]::ReadAllLines($planted)) { if ($line -match ('^' + '>>')) { $line } }
    @($hits).Count | Should -Be 1
  }
}
