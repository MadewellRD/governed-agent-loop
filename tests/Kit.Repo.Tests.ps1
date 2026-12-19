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
