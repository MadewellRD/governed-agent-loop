# kit-check resolves every id strictly. The old escape, which admitted any
# unresolved id within 160 characters after the word "reference", is gone: an id
# another repository owns is written with the ref: prefix, and every other id in
# the GAL-D, LOOP, DEFECT, INV, GATE, RED and AUDIT families, or a bare ledger
# number, must be defined in this kit (fix plan P10, AC-P10-1 and AC-P10-2).

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $tracked = @(& git -C $root ls-files)
  # Ids are assembled at run time so this file itself never cites one.
  $bare = 'D' + '97'
  $audit = 'AUDIT' + '-9'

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

  function Add-Line([string] $Copy, [string] $Line) {
    $p = Join-Path $Copy 'README.md'
    [System.IO.File]::WriteAllText($p, [System.IO.File]::ReadAllText($p) + "`n$Line`n")
  }

  function Invoke-KitCheck([string] $Copy) {
    $out = & pwsh -NoProfile -File (Join-Path $Copy 'scripts/kit-check.ps1') 2>&1 | Out-String
    [pscustomobject]@{ Exit = $LASTEXITCODE; Output = $out }
  }
}

Describe 'Strict id resolution' {

  It 'passes on the kit as it stands, with the 160-character escape removed (AC-P10-1)' {
    $src = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/kit-check.ps1'))
    $src.Contains('160') | Should -BeFalse
    $r = Invoke-KitCheck (New-KitCopy)
    $r.Exit | Should -Be 0 -Because $r.Output
  }

  It 'fails an unprefixed reference ledger id in a temporary copy (AC-P10-2, negative control)' {
    $copy = New-KitCopy
    Add-Line $copy "The reference project ruled this as $bare."
    $r = Invoke-KitCheck $copy
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape("bare ledger id $bare"))
  }

  It 'admits the same id written with the ref: prefix' {
    $copy = New-KitCopy
    Add-Line $copy "The reference project ruled this as ref:$bare."
    (Invoke-KitCheck $copy).Exit | Should -Be 0
  }

  It 'fails an undefined AUDIT id and admits it with the ref: prefix' {
    $copy = New-KitCopy
    Add-Line $copy "See $audit."
    $r = Invoke-KitCheck $copy
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape("reference to $audit but no such entry"))
    $ok = New-KitCopy
    Add-Line $ok "See ref:$audit."
    (Invoke-KitCheck $ok).Exit | Should -Be 0
  }

  It 'resolves a defined id without a prefix' {
    $copy = New-KitCopy
    Add-Line $copy 'See GAL-D04 and LOOP-8.'
    (Invoke-KitCheck $copy).Exit | Should -Be 0
  }
}
