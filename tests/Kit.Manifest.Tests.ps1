# The kit manifest is the one path table. Every tracked file is classified by it
# exactly once, its targets stay inside the swap-point token grammar, the setup
# skill's copy table restates every target exactly, and kit-check fails when a
# tracked file is unclassified.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $schemaPath = Join-Path $root 'protocol/kit-manifest.schema.json'
  $manifestText = [System.IO.File]::ReadAllText((Join-Path $root 'kit-manifest.json'))
  $manifest = $manifestText | ConvertFrom-Json
  $tracked = @(& git -C $root ls-files)

  # Rows of the skill's step 2 table: the first backticked text in each cell.
  function Get-SkillCopyTable([string] $SkillText) {
    $rows = [System.Collections.Generic.List[object]]::new()
    $inTable = $false
    foreach ($line in ($SkillText -split "`r?`n")) {
      if ($line -eq '| Kit | Target |') { $inTable = $true; continue }
      if (-not $inTable) { continue }
      if (-not $line.StartsWith('|')) { break }
      if ($line.StartsWith('|---')) { continue }
      $cells = $line.Trim().Trim('|').Split('|')
      $kitCell = $cells[0].Trim()
      $targetCell = $cells[1].Trim()
      $kit = if ($kitCell -match '^`([^`]+)`') { $Matches[1] } else { $kitCell }
      $target = if ($targetCell -match '^`([^`]+)`') { $Matches[1] } else { $null }
      $rows.Add([pscustomobject]@{ Kit = $kit; Target = $target })
    }
    return ,$rows.ToArray()
  }

  function New-ManifestJson([string] $Target) {
    $entry = [ordered]@{ kit = 'protocol/pm-tick.md'; target = $Target; branch = 'main'; kind = 'instruction' }
    return ([ordered]@{ schema = 'gal-kit-manifest-v1'; entries = @($entry); gitignore = @('.worktrees/') } | ConvertTo-Json -Depth 5)
  }
}

Describe 'Kit manifest' {

  It 'validates against its schema' {
    Test-Json -Json $manifestText -SchemaFile $schemaPath -ErrorAction SilentlyContinue | Should -BeTrue
  }

  It 'classifies every tracked file exactly once' {
    $tracked.Count | Should -BeGreaterThan 0
    $patterns = @($manifest.entries | Where-Object { $null -ne $_.kit } | ForEach-Object { $_.kit })
    $bad = foreach ($f in $tracked) {
      $n = @($patterns | Where-Object { $f -like $_ }).Count
      if ($n -ne 1) { "$f matched $n entries" }
    }
    @($bad) -join '; ' | Should -BeNullOrEmpty
  }

  It 'has no kit entry that matches no tracked file' {
    $stale = foreach ($e in @($manifest.entries | Where-Object { $null -ne $_.kit })) {
      if (-not @($tracked | Where-Object { $_ -like $e.kit }).Count) { $e.kit }
    }
    @($stale) -join '; ' | Should -BeNullOrEmpty
  }

  It 'declares each target path once' {
    $targets = @($manifest.entries | Where-Object { $null -ne $_.target } | ForEach-Object { $_.target })
    $targets.Count | Should -BeGreaterThan 0
    @($targets | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }) -join '; ' | Should -BeNullOrEmpty
  }

  It 'has every declared target exactly as written in the setup skill copy table' {
    $rows = Get-SkillCopyTable ([System.IO.File]::ReadAllText((Join-Path $root 'skill/governed-agent-loop-setup/SKILL.md')))
    $rows.Count | Should -BeGreaterThan 0
    $missing = foreach ($e in @($manifest.entries | Where-Object { $null -ne $_.target })) {
      $kit = if ($null -eq $e.kit) { '(generated)' } else { $e.kit }
      if (-not @($rows | Where-Object { $_.Kit -eq $kit -and $_.Target -eq $e.target }).Count) { "$kit to $($e.target)" }
    }
    @($missing) -join '; ' | Should -BeNullOrEmpty
  }

  It 'declares the target .gitignore lines' {
    @($manifest.gitignore) -join ' ' | Should -Be '.pm-status/ .worktrees/'
  }

  It 'accepts a target inside the token grammar (control for the rejections below)' {
    Test-Json -Json (New-ManifestJson '{{SP:1:LOOP_HOME}}/pm-tick.md') -SchemaFile $schemaPath -ErrorAction SilentlyContinue | Should -BeTrue
  }

  # The unnumbered token is assembled at run time so this tracked file holds no
  # literal placeholder the setup skill would have to collect.
  It 'rejects a target outside the token grammar: <Label> (negative control)' -ForEach @(
    @{ Label = 'prose placeholder'; Target = '<loop home>/pm-tick.md' }
    @{ Label = 'token without a swap-point number'; Target = ('{' + '{LOOP_HOME}' + '}/pm-tick.md') }
    @{ Label = 'absolute Windows path'; Target = 'D:\dev\project\pm-tick.md' }
    @{ Label = 'absolute POSIX path'; Target = '/srv/project/pm-tick.md' }
    @{ Label = 'parent traversal'; Target = '../pm-tick.md/..' }
  ) {
    Test-Json -Json (New-ManifestJson $Target) -SchemaFile $schemaPath -ErrorAction SilentlyContinue | Should -BeFalse
  }
}

Describe 'kit-check manifest rule' {

  BeforeAll {
    $copy = Join-Path $TestDrive 'repo'
    foreach ($f in $tracked) {
      $dst = Join-Path $copy $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst)
      Copy-Item -LiteralPath (Join-Path $root $f) -Destination $dst
    }
    & git -C $copy init -q 2>$null
    & git -C $copy -c core.autocrlf=true add -A 2>$null

    function Invoke-KitCheck {
      $out = & pwsh -NoProfile -File (Join-Path $copy 'scripts/kit-check.ps1') 2>&1 | Out-String
      [pscustomobject]@{ Exit = $LASTEXITCODE; Output = $out }
    }
  }

  It 'passes the manifest rule on an exact copy of the kit' {
    $r = Invoke-KitCheck
    $r.Output | Should -Match 'kit manifest classifies all [0-9]+ tracked files exactly once'
    $r.Output | Should -Not -Match 'does not classify'
  }

  It 'fails when a tracked file is absent from the manifest (negative control)' {
    $extra = Join-Path $copy 'extra/unclassified.txt'
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $extra)
    [System.IO.File]::WriteAllText($extra, "planted`n")
    & git -C $copy -c core.autocrlf=true add -- 'extra/unclassified.txt' 2>$null
    $r = Invoke-KitCheck
    $r.Exit | Should -BeGreaterThan 0
    $r.Output | Should -Match ([regex]::Escape('extra/unclassified.txt is tracked but kit-manifest.json does not classify it'))
  }
}
