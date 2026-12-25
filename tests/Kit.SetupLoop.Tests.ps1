# setup-loop arms a scratch repository: a schema-valid cursor as the loop
# branch's only change, every main-branch manifest target on an unmerged arming
# branch, a supervisor identity in the loop worktree's own config only, and an
# idempotent re-run. Its preconditions fail closed before any branch exists.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $tracked = @(& git -C $root ls-files)
  $manifest = [System.IO.File]::ReadAllText((Join-Path $root 'kit-manifest.json')) | ConvertFrom-Json
  $cursorSchema = Join-Path $root 'protocol/loop-state.schema.json'
  $gitId = @('-c', 'user.name=Kit Test', '-c', 'user.email=kit-test@example.invalid')

  # A copy of the kit with every swap-point token resolved, as the setup skill's
  # step 2 leaves it. The per-packet tokens survive. The manifest keeps its
  # tokens, which the script maps itself.
  function New-ResolvedKit {
    $kit = Join-Path $TestDrive ('kit-' + [guid]::NewGuid().ToString('N'))
    foreach ($f in $tracked) {
      $dst = Join-Path $kit $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst)
      $text = [System.IO.File]::ReadAllText((Join-Path $root $f))
      if ($f -ne 'kit-manifest.json') {
        $text = $text.Replace('{{SP:2:GATE_CMD}}', 'pwsh -NoProfile -Command ./scripts/gate.ps1')
        $text = [regex]::Replace($text, '\{\{(?!NNN\}\}|1\}\})[A-Z_:0-9]+\}\}', 'resolved')
      }
      [System.IO.File]::WriteAllText($dst, $text)
    }
    return $kit
  }

  # A repository with one commit on main and HEAD on a side branch.
  function New-ScratchRepo {
    $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $repo
    & git -C $repo init -q -b main 2>$null
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "scratch`n")
    & git -C $repo add README.md 2>$null
    & git -C $repo @gitId commit -q -m 'initial' 2>$null
    & git -C $repo switch -q -c work 2>$null
    return $repo
  }

  # Files committed on main, with HEAD back on the side branch.
  function Add-ToMain([string] $Repo, [hashtable] $Files) {
    & git -C $Repo switch -q main 2>$null
    foreach ($f in $Files.Keys) {
      $path = Join-Path $Repo $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path)
      [System.IO.File]::WriteAllText($path, $Files[$f])
    }
    & git -C $Repo add -A 2>$null
    & git -C $Repo @gitId commit -q -m 'rules' 2>$null
    & git -C $Repo switch -q work 2>$null
  }

  function Invoke-Setup([string] $Repo, [string] $Kit) {
    Push-Location $Repo
    try {
      $out = & pwsh -NoProfile -File (Join-Path $Kit 'scripts/setup-loop.template.ps1') -ProjectName 'Demo' -KitRoot $Kit 2>&1 | Out-String
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Output = $out }
    } finally { Pop-Location }
  }

  function Get-Git([string] $Repo, [string[]] $GitArgs) {
    $out = @(& git -C $Repo @GitArgs 2>$null)
    return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $out }
  }

  function Resolve-ManifestTarget([string] $Target) {
    $o = '{' + '{'; $c = '}' + '}'
    return $Target.Replace($o + 'SP:1:LOOP_HOME' + $c, 'ops/pm').Replace($o + 'SP:3:RECEIPTS_DIR' + $c, 'docs/gate-receipts').Replace($o + 'SP:8:LEDGER_PATH' + $c, 'docs/DECISIONS.md').Replace($o + 'SP:8:DEC_QUEUE_PATH' + $c, 'ops/pm/DEC-PENDING.md')
  }
}

Describe 'setup-loop on a scratch repository' {

  BeforeAll {
    $kit = New-ResolvedKit
    $repo = New-ScratchRepo
    $mainBefore = (Get-Git $repo @('rev-parse', 'main')).Out[0]
    $nameBefore = Get-Git $repo @('config', '--get', 'user.name')
    $first = Invoke-Setup $repo $kit
    $cursorAfterFirst = (Get-Git $repo @('show', 'ops/pm-loop:ops/pm/loop-state.json')).Out -join "`n"
    $refsAfterFirst = (Get-Git $repo @('for-each-ref', '--format=%(refname) %(objectname)')).Out -join "`n"
    $commitsAfterFirst = (Get-Git $repo @('rev-list', '--all', '--count')).Out[0]
    $cursorFile = Join-Path $repo '.worktrees/pm-setup/ops/pm/loop-state.json'
    $cursorFileBytes = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($cursorFile))
    $second = Invoke-Setup $repo $kit
  }

  It 'exits 0 and ends by pointing at the scheduled-task table' {
    $first.Exit | Should -Be 0 -Because $first.Output
    $first.Output | Should -Match 'merge through your own gate'
    (($first.Output.Trim() -split "`r?`n")[-1]) | Should -Match 'step 4 of the setup skill'
  }

  It 'emits a cursor that validates against loop-state.schema.json (AC-P03-1)' {
    Test-Json -Json $cursorAfterFirst -SchemaFile $cursorSchema -ErrorAction SilentlyContinue | Should -BeTrue
    $c = $cursorAfterFirst | ConvertFrom-Json
    $c.state | Should -Be 'idle'
    @($c.queued).Count | Should -Be 0
    $c.last_tick | Should -BeNullOrEmpty
    $c.last_tick_result | Should -Be 'armed by setup-loop; no tick has run'
  }

  It 'puts only the cursor on the loop branch (AC-P03-2)' {
    (Get-Git $repo @('diff', '--name-only', 'main', 'ops/pm-loop')).Out -join ',' | Should -Be 'ops/pm/loop-state.json'
  }

  It 'puts every main-branch manifest target on the unmerged arming branch, and leaves main unchanged (AC-P03-3)' {
    (Get-Git $repo @('rev-parse', 'main')).Out[0] | Should -Be $mainBefore
    $armed = @((Get-Git $repo @('ls-tree', '-r', '--name-only', 'ops/arm-gal')).Out)
    $missing = foreach ($e in @($manifest.entries | Where-Object { $_.branch -eq 'main' -and $_.kind -notin 'plan', 'seats' })) {
      $t = Resolve-ManifestTarget $e.target
      if ($e.kind -eq 'receipts') { $t = "$($t.TrimEnd('/'))/.gitkeep" }
      if ($armed -notcontains $t) { $t }
    }
    @($missing) -join '; ' | Should -BeNullOrEmpty
    $ignore = (Get-Git $repo @('show', 'ops/arm-gal:.gitignore')).Out
    foreach ($line in @($manifest.gitignore)) { $ignore | Should -Contain $line }
    (Get-Git $repo @('show', 'ops/arm-gal:docs/DECISIONS.md')).Out | Should -Contain '## Demo decisions'
    (Get-Git $repo @('worktree', 'list', '--porcelain')).Out -join "`n" | Should -Not -Match 'arm-gal'
  }

  It 'places one rules file, and a CLAUDE.md that only imports it (SEAT-002)' {
    (Get-Git $repo @('show', 'ops/arm-gal:CLAUDE.md')).Out -join "`n" | Should -BeExactly '@AGENTS.md'
    $rules = (Get-Git $repo @('show', 'ops/arm-gal:AGENTS.md')).Out -join "`n"
    $rules | Should -Match '## Hard invariants'
    $rules | Should -Not -Match '\{\{'
  }

  It 'pins the tick prompt on the arming branch, and the armed pin verifies once a checkout holds it (GAL-D45, GAL-D54)' {
    $pinned = (Get-Git $repo @('show', 'ops/arm-gal:ops/pm/prompts/tick.prompt.md')).Out
    $pinned[-1] | Should -Match '^PROMPT PIN: [0-9a-f]{64}$'
    $armedScript = Join-Path $TestDrive 'armed-prompt-pin.ps1'
    [System.IO.File]::WriteAllText($armedScript, ((Get-Git $repo @('show', 'ops/arm-gal:scripts/prompt-pin.ps1')).Out -join "`n"))
    # The repository's own checkout lacks the armed files until the operator updates it.
    $updated = Join-Path $TestDrive 'updated-checkout'
    & git clone -q -b ops/arm-gal $repo $updated 2>$null
    $verify = @('-Verify', '-Ref', 'ops/arm-gal', '-PromptPath', 'ops/pm/prompts/tick.prompt.md', '-PinsPath', 'ops/pm/prompt-pins.json')
    Push-Location $repo
    try {
      $behind = & pwsh -NoProfile -File $armedScript @verify 2>&1 | Out-String
      $LASTEXITCODE | Should -Be 1
      $behind | Should -Match 'scripts/seats\.ps1 is on ops/arm-gal and missing from the checkout'
    } finally { Pop-Location }
    Push-Location $updated
    try {
      $out = & pwsh -NoProfile -File $armedScript @verify 2>&1 | Out-String
      $LASTEXITCODE | Should -Be 0 -Because $out
    } finally { Pop-Location }
    $out | Should -Match ('PIN tick ' + $pinned[-1].Substring(12))
  }

  It 'leaves the primary checkout identity as it was and sets the loop worktree its own (AC-P03-4)' {
    $nameAfter = Get-Git $repo @('config', '--get', 'user.name')
    $nameAfter.Exit | Should -Be $nameBefore.Exit
    ($nameAfter.Out -join '') | Should -Be ($nameBefore.Out -join '')
    (Get-Git (Join-Path $repo '.worktrees/pm-setup') @('config', '--get', 'user.name')).Out[0] | Should -Be 'Demo Automation'
    (Get-Git $repo @('log', '-1', '--format=%an', 'ops/pm-loop')).Out[0] | Should -Be 'Demo Automation'
  }

  It 'changes nothing on a second run (AC-P03-5)' {
    $second.Exit | Should -Be 0 -Because $second.Output
    (Get-Git $repo @('rev-list', '--all', '--count')).Out[0] | Should -Be $commitsAfterFirst
    ((Get-Git $repo @('for-each-ref', '--format=%(refname) %(objectname)')).Out -join "`n") | Should -Be $refsAfterFirst
    [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($cursorFile)) | Should -Be $cursorFileBytes
  }
}

Describe 'setup-loop preconditions' {

  It 'exits 1 and creates neither branch when a copied file holds an unresolved token (AC-P03-6, negative control)' {
    $kit = New-ResolvedKit
    $planted = Join-Path $kit 'protocol/pm-tick.md'
    [System.IO.File]::AppendAllText($planted, "`nplanted " + '{' + '{SP:9:REGISTRY_FILE}' + '}' + "`n")
    $repo = New-ScratchRepo
    $r = Invoke-Setup $repo $kit
    $r.Exit | Should -Be 1
    $r.Output | Should -Match 'unresolved placeholders'
    @((Get-Git $repo @('branch', '--list', 'ops/pm-loop', 'ops/arm-gal')).Out) -join '' | Should -BeNullOrEmpty
  }

  It 'exits 1 when run with main checked out (AC-P03-7, negative control)' {
    $repo = New-ScratchRepo
    & git -C $repo switch -q main 2>$null
    $r = Invoke-Setup $repo (New-ResolvedKit)
    $r.Exit | Should -Be 1
    $r.Output | Should -Match 'is checked out at'
  }

  It 'refuses a worktree path that exists but is not registered (negative control)' {
    $repo = New-ScratchRepo
    $squatter = Join-Path $repo '.worktrees/pm-setup'
    $null = New-Item -ItemType Directory -Force -Path $squatter
    [System.IO.File]::WriteAllText((Join-Path $squatter 'file.txt'), "x`n")
    $r = Invoke-Setup $repo (New-ResolvedKit)
    $r.Exit | Should -Be 1
    $r.Output | Should -Match 'not a registered worktree'
    @((Get-Git $repo @('branch', '--list', 'ops/pm-loop')).Out) -join '' | Should -BeNullOrEmpty
  }

  It 'stops and asks when the target has <Case> (SEAT-002, negative control)' -ForEach @(
    @{ Case = 'a CLAUDE.md of its own'; Files = @{ 'CLAUDE.md' = "Use tabs.`n" }; Say = 'Ask the operator' }
    @{ Case = 'an import with more rules under it'; Files = @{ 'CLAUDE.md' = "@AGENTS.md`nUse tabs.`n" }; Say = 'Ask the operator' }
    @{ Case = 'rules under .claude'; Files = @{ '.claude/CLAUDE.md' = "Use tabs.`n" }; Say = 'Ask the operator' }
    @{ Case = 'a rules file in another case'; Files = @{ 'Agents.md' = "Use tabs.`n" }; Say = 'rename it to AGENTS.md' }
    @{ Case = 'a rules file that an agent CLI would cut off'; Files = @{ 'AGENTS.md' = 'x' * 24000 }; Say = 'keep it under 24000' }
  ) {
    $repo = New-ScratchRepo
    Add-ToMain $repo $Files
    $r = Invoke-Setup $repo (New-ResolvedKit)
    $r.Exit | Should -Be 1
    ($r.Output -replace '\s+', ' ') | Should -Match $Say
    @((Get-Git $repo @('branch', '--list', 'ops/pm-loop', 'ops/arm-gal')).Out) -join '' | Should -BeNullOrEmpty
  }

  It 'refuses a seat script that carries another project''s <Name> (negative control)' -ForEach @(
    @{ Name = 'gate command'; File = 'prompts/agent-rules.md'; Old = './scripts/gate.ps1'; New = './scripts/check.ps1'; Say = 'GateCommand' }
    @{ Name = 'main branch'; File = 'scripts/seats.template.ps1'; Old = "`$MainBranch = 'main'"; New = "`$MainBranch = 'trunk'"; Say = 'MainBranch' }
    @{ Name = 'container folder'; File = 'scripts/seat-container.template.ps1'; Old = "'ops/pm/container'"; New = "'ops/gal/container'"; Say = 'ContainerDir' }
    @{ Name = 'project label'; File = 'scripts/seat-dispatch.template.ps1'; Old = "`$Project = 'gal'"; New = "`$Project = 'demo'"; Say = 'disagree on' }
  ) {
    $repo = New-ScratchRepo
    $kit = New-ResolvedKit
    $path = Join-Path $kit $File
    $text = [System.IO.File]::ReadAllText($path)
    $text.Contains($Old) | Should -BeTrue
    [System.IO.File]::WriteAllText($path, $text.Replace($Old, $New))
    $r = Invoke-Setup $repo $kit
    $r.Exit | Should -Be 1
    ($r.Output -replace '\s+', ' ') | Should -Match $Say
    @((Get-Git $repo @('branch', '--list', 'ops/pm-loop', 'ops/arm-gal')).Out) -join '' | Should -BeNullOrEmpty
  }

  It 'keeps a rules file the target already has, and an import that is already right' {
    $repo = New-ScratchRepo
    Add-ToMain $repo @{ 'AGENTS.md' = "Use tabs.`n"; 'CLAUDE.md' = "@AGENTS.md`n" }
    $r = Invoke-Setup $repo (New-ResolvedKit)
    $r.Exit | Should -Be 0 -Because $r.Output
    (Get-Git $repo @('show', 'ops/arm-gal:AGENTS.md')).Out -join "`n" | Should -BeExactly 'Use tabs.'
    (Get-Git $repo @('diff', '--name-only', 'main', 'ops/arm-gal', '--', 'AGENTS.md', 'CLAUDE.md')).Out -join ',' | Should -BeNullOrEmpty
  }

  It 'has zero PSScriptAnalyzer findings at Warning severity (AC-P03-8)' {
    $findings = @(Invoke-ScriptAnalyzer -Path (Join-Path $root 'scripts/setup-loop.template.ps1') -Severity Warning, Error)
    @($findings | ForEach-Object { "$($_.RuleName) line $($_.Line): $($_.Message)" }) -join '; ' | Should -BeNullOrEmpty
  }
}
