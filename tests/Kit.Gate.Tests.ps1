# The gate template against scratch repositories in TestDrive. The template runs
# in-process from its kit path, outside the scratch tree, with a steps file that
# substitutes the reference's cargo suite for commands with known outcomes.
# Every receipt produced here is validated against gate-receipt.schema.json.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $gate = Join-Path $root 'scripts/gate.template.ps1'
  $schemaPath = Join-Path $root 'protocol/gate-receipt.schema.json'
  $receiptsPrefix = 'docs/gate-receipts/'

  function Invoke-Git([string] $Repo) {
    & git -C $Repo -c core.autocrlf=false -c user.name=gate-test -c user.email=gate-test@example.invalid @args 2>$null
  }

  # A committed tree with a path holding a space and a non-ASCII path.
  function New-ScratchRepo([string] $Name) {
    $dir = Join-Path $TestDrive $Name
    $null = New-Item -ItemType Directory -Path $dir
    Invoke-Git $dir init -q
    $files = [ordered]@{
      'README.md'                    = "scratch`n"
      'dir with space/file one.txt'  = "one`n"
      "na$([char]0x00EF)ve/caf$([char]0x00E9).txt" = "two`n"
      'docs/gate-receipts/.gitkeep'  = ''
    }
    foreach ($k in $files.Keys) {
      $p = Join-Path $dir $k
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p)
      [System.IO.File]::WriteAllText($p, $files[$k])
    }
    Invoke-Git $dir add -A
    Invoke-Git $dir commit -q -m 'scratch'
    return $dir
  }

  # A steps file: each step is @{ name; blocking; run; kind (optional) }.
  function New-StepsFile([string] $Name, [hashtable[]] $Steps) {
    $path = Join-Path $TestDrive "$Name.psd1"
    $items = foreach ($s in $Steps) {
      $kind = if ($s.ContainsKey('kind')) { "; kind = '$($s.kind)'" } else { '' }
      "    @{ name = '$($s.name)'; blocking = `$$($s.blocking.ToString().ToLowerInvariant())$kind; run = '$($s.run.Replace("'", "''"))' }"
    }
    [System.IO.File]::WriteAllText($path, "@{`n  Steps = @(`n$($items -join "`n")`n  )`n}`n")
    return $path
  }

  function Invoke-Gate {
    param([string] $Repo, [hashtable] $Params = @{}, [hashtable] $Environment = @{})
    $vars = @{ GAL_ROLE = 'supervisor'; GAL_IDENTITY = 'gate-test'; GAL_JOB_ID = $null; GAL_PACKET = $null; GAL_UNIT = $null; GAL_UNIT_CLOSES = $null; GAL_AGENT_RUNS = $null; GAL_REVIEWS = $null; TEST_DATABASE_URL = 'postgres://gate-test.invalid/db' }
    foreach ($k in $Environment.Keys) { $vars[$k] = $Environment[$k] }
    $p = @{ ToolchainName = ''; MainBranch = 'main'; SupervisorIdentity = 'gate-test <gate-test@example.invalid>'; SupervisorPaths = @('ops/pm/', 'bookkeeping.md') }
    foreach ($k in $Params.Keys) { $p[$k] = $Params[$k] }
    $saved = @{}
    foreach ($k in $vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $vars[$k]) }
    Push-Location -LiteralPath $Repo
    try {
      $out = & $gate @p *>&1 | Out-String
      $code = $LASTEXITCODE
    } finally {
      Pop-Location
      foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    if ($out -notmatch 'receipt=([0-9a-f]{12})') { throw "gate wrote no receipt line: $out" }
    $id = $Matches[1]
    $text = [System.IO.File]::ReadAllText((Join-Path $Repo "$receiptsPrefix$id.json"))
    [pscustomobject]@{ Exit = $code; Output = $out; Id = $id; Text = $text; Receipt = ($text | ConvertFrom-Json) }
  }

  # Independent of the template: its own filter, sort and hash calls.
  function Get-IndependentHash([string] $Repo) {
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in @(Invoke-Git $Repo ls-files -s)) {
      $path = $l.Split("`t", 2)[1]
      if (-not $path.StartsWith($receiptsPrefix, [StringComparison]::Ordinal)) { $lines.Add($l) }
    }
    $lines.Sort([StringComparer]::Ordinal)
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes([string]::Join("`n", $lines))
    return [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
  }

  function Test-Receipt([string] $Text) {
    Test-Json -Json $Text -SchemaFile $schemaPath -ErrorAction SilentlyContinue
  }

  $passSteps = New-StepsFile 'pass' @(@{ name = 'git-version'; blocking = $true; run = '& git --version' })

  # main, then a packet branch: one supervisor bookkeeping commit, two commits
  # by codex-a, one by gemini-a. HEAD is the delivered tip.
  function Add-Commit([string] $Repo, [string] $File, [string] $Author) {
    [System.IO.File]::WriteAllText((Join-Path $Repo $File), "$File`n")
    Invoke-Git $Repo add -- $File
    if ($Author) { Invoke-Git $Repo commit -q -m "add $File" "--author=$Author" } else { Invoke-Git $Repo commit -q -m "add $File" }
    return (Invoke-Git $Repo rev-parse HEAD)
  }
  function New-Run([int] $Number, [string] $Seat, [string] $Before, [string] $After, [string] $Outcome) {
    $codex = $Seat -like 'codex-*'
    [ordered]@{
      run = $Number; seat = $Seat; profile = $(if ($codex) { 'codex' } else { 'antigravity' })
      model = $(if ($codex) { 'gpt-6.3-astra' } else { 'gemini-4-neon-high' }); effort = $(if ($codex) { 'medium' } else { 'high' })
      job_id = "job-$Number"; started_at = "2026-12-24T0${Number}:00:00Z"; ended_at = "2026-12-24T0${Number}:30:00Z"
      tip_before = $Before; tip_after = $After; outcome = $Outcome; checkpoint_ref = $null
    }
  }
  # A review as step 4 writes it. $Edit changes it before it is written.
  function New-Review([string] $Tip, [object[]] $Findings = @(), [scriptblock] $Edit = {}) {
    $review = [ordered]@{
      schema = 'gal-review-v1'; packet = 'PKT-050'
      reviewer = [ordered]@{ vendor = 'anthropic'; seat = 'pm'; model = 'claude-opus-5-6' }
      tip = $Tip; reviewed_at = '2026-12-24T05:00:00Z'; findings = @($Findings)
    }
    $null = & $Edit $review
    return $review
  }
  function New-Finding([string] $Severity, [string] $Disposition, [bool] $Invariant = $false, [string] $Why = 'Because.') {
    $f = [ordered]@{ severity = $Severity; location = 'a1.txt:1'; reason = 'It is wrong.'; invariant = $Invariant; disposition = $Disposition }
    if ($Why) { $f.disposition_reason = $Why }
    return $f
  }
  function New-PacketRepo([string] $Name) {
    $repo = New-ScratchRepo $Name
    Invoke-Git $repo branch -M main
    Invoke-Git $repo switch -q -c agent/packet
    $cut = Add-Commit $repo 'bookkeeping.md' ''
    $a1 = Add-Commit $repo 'a1.txt' 'GAL agent (codex-a) <agent@gal.invalid>'
    $a2 = Add-Commit $repo 'a2.txt' 'GAL agent (codex-a) <agent@gal.invalid>'
    $b1 = Add-Commit $repo 'b1.txt' 'GAL agent (gemini-a) <agent@gal.invalid>'
    [pscustomobject]@{ Repo = $repo; Cut = $cut; A1 = $a1; A2 = $a2; B1 = $b1; Runs = @((New-Run 1 'codex-a' $cut $a2 'quota'), (New-Run 2 'gemini-a' $a2 $b1 'ended')) }
  }
  function Invoke-PacketGate($Packet, $Runs, [hashtable] $More = @{}) {
    $text = if ($null -eq $Runs) { $null } elseif ($Runs -is [string]) { $Runs } else { ConvertTo-Json -InputObject @($Runs) -Depth 5 -Compress }
    $tip = Invoke-Git $Packet.Repo rev-parse HEAD
    $vars = @{ GAL_PACKET = 'PKT-050'; GAL_AGENT_RUNS = $text; GAL_REVIEWS = (ConvertTo-Json -InputObject @(New-Review $tip) -Depth 6 -Compress) }
    foreach ($k in $More.Keys) { $vars[$k] = $More[$k] }
    Invoke-Gate $Packet.Repo @{ StepsFile = $passSteps } $vars
  }
  function Assert-Refused($Result, [string] $Pattern) {
    $Result.Exit | Should -Be 1
    $Result.Receipt.preconditions.agent_runs_cover_packet | Should -BeFalse
    $Result.Receipt.all_passed | Should -BeFalse
    $Result.Receipt.agent_runs | Should -BeNullOrEmpty
    $Result.Receipt.agent_runs_problem | Should -Match $Pattern
    Test-Receipt $Result.Text | Should -BeTrue
  }
}

Describe 'Gate binding' {

  It 'binds the staged manifest exactly as an independent implementation does (AC-P07-1)' {
    $repo = New-ScratchRepo 'bind'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 0
    $r.Receipt.all_passed | Should -BeTrue
    $r.Receipt.binds_commit | Should -BeTrue
    $r.Receipt.bound_tree_hash | Should -Be (Get-IndependentHash $repo)
    $r.Receipt.receipt_id | Should -Be $r.Receipt.bound_tree_hash.Substring(0, 12)
    @(Invoke-Git $repo ls-files) -join "`n" | Should -Match 'dir with space/file one.txt'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'keeps the binding when a receipt is committed into the receipts directory (AC-P07-2)' {
    $repo = New-ScratchRepo 'commit-receipt'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    Invoke-Git $repo add -- "$receiptsPrefix$($r.Id).json"
    Invoke-Git $repo commit -q -m 'gate receipt'
    Get-IndependentHash $repo | Should -Be $r.Receipt.bound_tree_hash
  }

  It 'emits binds_commit null, never false, when the staged tree is not HEAD (AC-P07-4, negative control)' {
    $repo = New-ScratchRepo 'staged'
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "changed`n")
    Invoke-Git $repo add README.md
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 1
    $r.Text | Should -Match '"binds_commit":\s*null'
    $r.Receipt.preconditions.staged_matches_head | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate quoted receipts paths (fix plan A2)' {

  BeforeAll {
    # Force git's default quoting whatever the host config says, and keep the
    # safe.directory entry the test host may rely on.
    $quoting = @{ GIT_CONFIG_COUNT = '2'; GIT_CONFIG_KEY_0 = 'safe.directory'; GIT_CONFIG_VALUE_0 = '*'; GIT_CONFIG_KEY_1 = 'core.quotePath'; GIT_CONFIG_VALUE_1 = 'true' }
  }

  It 'passes a quoted path outside the receipts directory' {
    $repo = New-ScratchRepo 'quoted-outside'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } $quoting
    $r.Exit | Should -Be 0
    $r.Receipt.preconditions.receipts_paths_unquoted | Should -BeTrue
  }

  It 'fails closed on a quoted path inside the receipts directory (negative control)' {
    $repo = New-ScratchRepo 'quoted-inside'
    $p = Join-Path $repo "docs/gate-receipts/caf$([char]0x00E9).json"
    [System.IO.File]::WriteAllText($p, "{}`n")
    Invoke-Git $repo add -A
    Invoke-Git $repo commit -q -m 'quoted receipt'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } $quoting
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.receipts_paths_unquoted | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate steps' {

  It 'fails a cmdlet-only step listed as native, even after a native step exited 0 (AC-P07-3, negative control)' {
    $repo = New-ScratchRepo 'cmdlet-native'
    $steps = New-StepsFile 'cmdlet-native' @(
      @{ name = 'git-version'; blocking = $true; run = '& git --version' }
      @{ name = 'cmdlet-only'; blocking = $true; run = 'Get-Date | Out-Null' }
    )
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1
    $step = $r.Receipt.steps | Where-Object { $_.name -eq 'cmdlet-only' }
    $step.passed | Should -BeFalse
    $step.exit_code | Should -BeNullOrEmpty
    $step.note | Should -Be 'no native command ran'
    $r.Receipt.gating_steps_failed | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'passes the same step when it declares kind cmdlet (control)' {
    $repo = New-ScratchRepo 'cmdlet-declared'
    $steps = New-StepsFile 'cmdlet-declared' @(@{ name = 'cmdlet-only'; blocking = $true; kind = 'cmdlet'; run = 'Get-Date | Out-Null' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 0
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails a native step that exits non-zero, and records its code' {
    $repo = New-ScratchRepo 'native-fail'
    $steps = New-StepsFile 'native-fail' @(@{ name = 'bad-ref'; blocking = $true; run = '& git rev-parse --verify --quiet refs/heads/no-such-branch' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1
    ($r.Receipt.steps | Where-Object { $_.name -eq 'bad-ref' }).exit_code | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails the run when a step leaves the working tree dirty (stable_during_run)' {
    $repo = New-ScratchRepo 'dirty-end'
    $steps = New-StepsFile 'dirty-end' @(@{ name = 'leaks-a-file'; blocking = $true; run = 'Set-Content -LiteralPath leak.txt -Value x; & git --version' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1
    $r.Receipt.stable_during_run | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate preconditions and fields' {

  It 'fails closed when GAL_ROLE is unset, and omits the role (AC-P07-6, negative control)' {
    $repo = New-ScratchRepo 'no-role'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_ROLE = $null }
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.role_declared | Should -BeFalse
    $r.Receipt.generated_by.PSObject.Properties.Name | Should -Not -Contain 'role'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'records a declared role and the packet' {
    $repo = New-ScratchRepo 'role-packet'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_ROLE = 'operator'; GAL_PACKET = 'PKT-042'; GAL_JOB_ID = 'job-7' }
    $r.Receipt.generated_by.role | Should -Be 'operator'
    $r.Receipt.generated_by.job_id | Should -Be 'job-7'
    $r.Receipt.packet | Should -Be 'PKT-042'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'records the plan unit and whether the packet closes it (GAL-D44)' {
    $repo = New-ScratchRepo 'unit-closes'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_ROLE = 'operator'; GAL_PACKET = 'PKT-043'; GAL_UNIT = 'U-7'; GAL_UNIT_CLOSES = 'true' }
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Receipt.unit | Should -Be 'U-7'
    $r.Receipt.closes_unit | Should -BeTrue
    $r.Receipt.preconditions.unit_declared_well | Should -BeTrue
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'writes null unit fields when no unit is declared (GAL-D44)' {
    $repo = New-ScratchRepo 'unit-none'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_ROLE = 'operator'; GAL_PACKET = 'PKT-044' }
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Receipt.PSObject.Properties.Name | Should -Contain 'unit'
    $r.Receipt.unit | Should -BeNullOrEmpty
    $r.Receipt.closes_unit | Should -BeNullOrEmpty
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails closed on a unit with no closes value, a closes value with no unit, or a malformed unit id (GAL-D44, negative control)' {
    $cases = @(
      @{ GAL_UNIT = 'U-7'; GAL_UNIT_CLOSES = $null }
      @{ GAL_UNIT = $null; GAL_UNIT_CLOSES = 'true' }
      @{ GAL_UNIT = 'u-7'; GAL_UNIT_CLOSES = 'false' }
      @{ GAL_UNIT = 'U-7'; GAL_UNIT_CLOSES = 'yes' }
    )
    $n = 0
    foreach ($c in $cases) {
      $n++
      $repo = New-ScratchRepo "unit-bad-$n"
      $r = Invoke-Gate $repo @{ StepsFile = $passSteps } $c
      $r.Exit | Should -Be 1 -Because "case $n must fail closed"
      $r.Receipt.preconditions.unit_declared_well | Should -BeFalse
      $r.Receipt.unit | Should -BeNullOrEmpty
      Test-Receipt $r.Text | Should -BeTrue
    }
  }

  It 'records a channel pin as matching, with pin_kind channel (AC-P07-7)' {
    $repo = New-ScratchRepo 'channel'
    [System.IO.File]::WriteAllText((Join-Path $repo 'rust-toolchain.toml'), "[toolchain]`nchannel = `"stable`"`n")
    Invoke-Git $repo add rust-toolchain.toml
    Invoke-Git $repo commit -q -m 'pin'
    $fake = Join-Path $TestDrive 'fakec.ps1'
    [System.IO.File]::WriteAllText($fake, "'fakec 1.95.0'`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; ToolchainName = $fake; ToolchainPinFile = 'rust-toolchain.toml' }
    $r.Exit | Should -Be 0
    $r.Receipt.toolchain.matches_pin | Should -BeTrue
    $r.Receipt.toolchain.pin_kind | Should -Be 'channel'
    $r.Receipt.toolchain.version | Should -Be '1.95.0'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails a version pin the toolchain does not match (control for the channel case)' {
    $repo = New-ScratchRepo 'version-pin'
    [System.IO.File]::WriteAllText((Join-Path $repo 'rust-toolchain.toml'), "[toolchain]`nchannel = `"1.94.0`"`n")
    Invoke-Git $repo add rust-toolchain.toml
    Invoke-Git $repo commit -q -m 'pin'
    $fake = Join-Path $TestDrive 'fakec-version.ps1'
    [System.IO.File]::WriteAllText($fake, "'fakec 1.95.0'`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; ToolchainName = $fake; ToolchainPinFile = 'rust-toolchain.toml' }
    $r.Exit | Should -Be 1
    $r.Receipt.toolchain.pin_kind | Should -Be 'version'
    $r.Receipt.toolchain.matches_pin | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'records the database count when a probe is given (LOOP-16)' {
    $repo = New-ScratchRepo 'db-count'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; RecordDatabaseCount = { 7 } }
    $r.Exit | Should -Be 0
    $r.Receipt.database_count | Should -Be 7
    $r.Receipt.preconditions.database_count_recorded | Should -BeTrue
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails closed when the database count probe throws (negative control)' {
    $repo = New-ScratchRepo 'db-count-fail'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; RecordDatabaseCount = { throw 'server unreachable' } }
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.database_count_recorded | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate agent runs (GAL-D47)' {

  It 'names both seats and the commits each produced (SEAT-060, SEAT-061)' {
    $p = New-PacketRepo 'runs-two'
    $r = Invoke-PacketGate $p $p.Runs
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Receipt.preconditions.agent_runs_cover_packet | Should -BeTrue
    @($r.Receipt.agent_runs).Count | Should -Be 2
    $r.Receipt.agent_runs[0].seat | Should -Be 'codex-a'
    @($r.Receipt.agent_runs[0].commits) -join ' ' | Should -Be "$($p.A1) $($p.A2)"
    $r.Receipt.agent_runs[0].outcome | Should -Be 'quota'
    $r.Receipt.agent_runs[1].seat | Should -Be 'gemini-a'
    $r.Receipt.agent_runs[1].model | Should -Be 'gemini-4-neon-high'
    @($r.Receipt.agent_runs[1].commits) -join ' ' | Should -Be $p.B1
    $r.Text | Should -Match '"started_at":\s*"2026-12-24T01:00:00Z"'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'keeps one run, and a run that committed nothing, as arrays' {
    $p = New-PacketRepo 'runs-empty'
    $r = Invoke-PacketGate $p @((New-Run 1 'codex-a' $p.Cut $p.Cut 'transient'), (New-Run 2 'codex-a' $p.Cut $p.A2 'ended'), (New-Run 3 'gemini-a' $p.A2 $p.B1 'ended'))
    $r.Exit | Should -Be 0 -Because $r.Output
    @($r.Receipt.agent_runs[0].commits).Count | Should -Be 0
    Invoke-Git $p.Repo reset -q --hard $p.A2
    $one = Invoke-PacketGate $p @(New-Run 1 'codex-a' $p.Cut $p.A2 'ended')
    $one.Exit | Should -Be 0 -Because $one.Output
    Test-Receipt $one.Text | Should -BeTrue
  }

  It 'fails when the runs are missing, empty or unreadable (SEAT-062, negative control)' {
    $p = New-PacketRepo 'runs-missing'
    Assert-Refused (Invoke-PacketGate $p $null) 'is not set'
    Assert-Refused (Invoke-PacketGate $p '[]') 'holds no run'
    Assert-Refused (Invoke-PacketGate $p '{ "run": 1 }') 'not a JSON array'
    Assert-Refused (Invoke-PacketGate $p 'codex-a did it') 'not JSON'
  }

  It 'fails when a commit belongs to no run (SEAT-062, negative control)' {
    $p = New-PacketRepo 'runs-short'
    Assert-Refused (Invoke-PacketGate $p @($p.Runs[0])) "commit $($p.B1) belongs to no run"
  }

  It 'fails when a commit does not carry its run''s seat (SEAT-061, negative control)' {
    $p = New-PacketRepo 'runs-wrong-seat'
    Assert-Refused (Invoke-PacketGate $p @((New-Run 1 'codex-b' $p.Cut $p.A2 'quota'), $p.Runs[1])) 'does not carry the name of seat codex-b'
    $fake = Add-Commit $p.Repo 'fake.txt' ''
    Assert-Refused (Invoke-PacketGate $p @($p.Runs[0], (New-Run 2 'gemini-a' $p.A2 $fake 'ended'))) 'does not carry the name of seat gemini-a'
  }

  It 'fails on a run that overlaps another, is unfinished, is misnumbered or names unknown tips (negative control)' {
    $p = New-PacketRepo 'runs-bad'
    Assert-Refused (Invoke-PacketGate $p @((New-Run 1 'codex-a' $p.Cut $p.A2 'quota'), (New-Run 2 'codex-a' $p.A1 $p.A2 'ended'))) 'belongs to runs 1 and 2'
    $open = New-Run 2 'gemini-a' $p.A2 $p.B1 'ended'
    $open.outcome = $null
    Assert-Refused (Invoke-PacketGate $p @($p.Runs[0], $open)) 'run 2 has no valid outcome'
    Assert-Refused (Invoke-PacketGate $p @($p.Runs[1], $p.Runs[0])) 'run 1 is not numbered 1'
    Assert-Refused (Invoke-PacketGate $p @((New-Run 1 'codex-a' $p.Cut ('0' * 40) 'ended'))) 'does not descend'
  }

  It 'accepts a packet re-cut onto a moved main with cherry-pick -x, and refuses one without the source line' {
    $p = New-PacketRepo 'runs-recut'
    Invoke-Git $p.Repo switch -q main
    $null = Add-Commit $p.Repo 'moved.txt' ''
    Invoke-Git $p.Repo switch -q -c agent/recut
    Invoke-Git $p.Repo cherry-pick -x "main..agent/packet"
    $r = Invoke-PacketGate $p $p.Runs
    $r.Exit | Should -Be 0 -Because $r.Output
    @($r.Receipt.agent_runs[1].commits) -join ' ' | Should -Be $p.B1
    Invoke-Git $p.Repo switch -q -c agent/recut-silent main
    Invoke-Git $p.Repo cherry-pick "main..agent/packet"
    Assert-Refused (Invoke-PacketGate $p $p.Runs) 'belongs to no run'
  }

  It 'fails closed when the integration branch is not in the repository (negative control)' {
    $p = New-PacketRepo 'runs-no-main'
    Invoke-Git $p.Repo branch -m main trunk
    Assert-Refused (Invoke-PacketGate $p $p.Runs) 'integration branch main'
  }

  It 'asks for no runs from an agent, an operator or a supervisor run outside a packet' {
    $p = New-PacketRepo 'runs-exempt'
    foreach ($vars in @(@{ GAL_ROLE = 'agent' }, @{ GAL_ROLE = 'operator' }, @{ GAL_PACKET = $null })) {
      $r = Invoke-PacketGate $p $p.Runs $vars
      $r.Exit | Should -Be 0 -Because $r.Output
      $r.Receipt.agent_runs | Should -BeNullOrEmpty
      $r.Receipt.preconditions.PSObject.Properties.Name | Should -Not -Contain 'agent_runs_cover_packet'
      Test-Receipt $r.Text | Should -BeTrue
    }
  }
}

Describe 'Gate cross-vendor review (GAL-D51)' {

  BeforeAll {
    $reviewSchema = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/review.schema.json'))
    $packet = New-PacketRepo 'review'
    function Invoke-ReviewGate($Reviews, [hashtable] $More = @{}, $Of = $packet) {
      $text = if ($null -eq $Reviews) { $null } elseif ($Reviews -is [string]) { $Reviews } else { ConvertTo-Json -InputObject @($Reviews) -Depth 6 -Compress }
      $vars = @{ GAL_REVIEWS = $text }
      foreach ($k in $More.Keys) { $vars[$k] = $More[$k] }
      $r = Invoke-PacketGate $Of $Of.Runs $vars
      Test-Receipt $r.Text | Should -BeTrue
      $step = @($r.Receipt.steps | Where-Object name -CEQ 'cross-vendor-review')
      $step.Count | Should -Be 1
      $step[0].blocking | Should -BeTrue
      return [pscustomobject]@{ Exit = $r.Exit; Output = $r.Output; Receipt = $r.Receipt; Step = $step[0] }
    }
    function Assert-Blocked($Result, [string] $Pattern) {
      $Result.Exit | Should -Be 1
      $Result.Step.passed | Should -BeFalse
      $Result.Step.note | Should -Match $Pattern
      $Result.Receipt.gating_steps_failed | Should -Be 1
      $Result.Receipt.all_passed | Should -BeFalse
    }
  }

  It 'passes work by two vendors that a third reviewed at this tip (SEAT-070)' {
    $r = Invoke-ReviewGate @(New-Review $packet.B1 @((New-Finding 'blocking' 'fixed' $true), (New-Finding 'advisory' 'parked')))
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Step.passed | Should -BeTrue
    $r.Receipt.written_by -join ' ' | Should -BeExactly 'google openai'
    @($r.Receipt.reviews).Count | Should -Be 1
    "$($r.Receipt.reviews[0].vendor) $($r.Receipt.reviews[0].seat) $($r.Receipt.reviews[0].findings) $($r.Receipt.reviews[0].blocking)" | Should -BeExactly 'anthropic pm 2 1'
    $r.Receipt.reviews[0].tip | Should -BeExactly $packet.B1
  }

  It 'fails when the review is missing or empty (SEAT-072, negative control)' {
    foreach ($none in $null, '[]') { Assert-Blocked (Invoke-ReviewGate $none) 'no review was given' }
  }

  It 'fails when the review names another tip (SEAT-072, negative control)' {
    Assert-Blocked (Invoke-ReviewGate @(New-Review $packet.A2)) "is of tip $($packet.A2)"
  }

  It 'fails when a review comes from the author''s vendor, and passes with a second one (SEAT-070, SEAT-072)' {
    $codex = New-Review $packet.B1 @() { param($r) $r.reviewer.vendor = 'openai'; $r.reviewer.seat = 'codex-b'; $r.reviewer.model = 'gpt-6.3-astra' }
    $gemini = New-Review $packet.B1 @() { param($r) $r.reviewer.vendor = 'google'; $r.reviewer.seat = 'gemini-a'; $r.reviewer.model = 'gemini-4-neon-high' }
    Assert-Blocked (Invoke-ReviewGate @($codex)) 'work by openai was reviewed only by openai'
    # A mixed packet needs both reviews, each covering the other's work.
    $r = Invoke-ReviewGate @($codex, $gemini)
    $r.Exit | Should -Be 0 -Because $r.Output
    @($r.Receipt.reviews).Count | Should -Be 2
  }

  It 'lets a <Severity> finding that is <Disposition> pass: <Pass> (SEAT-072, SEAT-073)' -ForEach @(
    @{ Severity = 'blocking'; Disposition = 'fixed'; Invariant = $true; Pass = $true }
    @{ Severity = 'blocking'; Disposition = 'rejected'; Invariant = $false; Pass = $true }
    @{ Severity = 'advisory'; Disposition = 'rejected'; Invariant = $true; Pass = $true }
    @{ Severity = 'advisory'; Disposition = 'parked'; Invariant = $false; Pass = $true }
    @{ Severity = 'blocking'; Disposition = 'open'; Invariant = $false; Pass = $false; Why = 'has no disposition' }
    @{ Severity = 'advisory'; Disposition = 'open'; Invariant = $false; Pass = $false; Why = 'has no disposition' }
    @{ Severity = 'blocking'; Disposition = 'parked'; Invariant = $true; Pass = $false; Why = 'waits for the operator' }
    @{ Severity = 'blocking'; Disposition = 'rejected'; Invariant = $true; Pass = $false; Why = 'only the operator may reject it' }
  ) {
    $r = Invoke-ReviewGate @(New-Review $packet.B1 @(New-Finding $Severity $Disposition $Invariant))
    if ($Pass) { $r.Exit | Should -Be 0 -Because $r.Output } else { Assert-Blocked $r $Why }
  }

  It 'fails on a record it cannot trust: <Label> (negative control)' -ForEach @(
    @{ Label = 'not JSON'; Edit = $null; Why = 'not JSON' }
    @{ Label = 'another packet'; Edit = { param($r) $r.packet = 'PKT-049' }; Why = 'of packet PKT-049' }
    @{ Label = 'a seat of another vendor'; Edit = { param($r) $r.reviewer.vendor = 'google' }; Why = 'do not match' }
    @{ Label = 'no model'; Edit = { param($r) $r.reviewer.Remove('model') }; Why = 'no valid model' }
    @{ Label = 'no findings list'; Edit = { param($r) $r.Remove('findings') }; Why = 'no list of findings' }
    @{ Label = 'a finding with no location'; Edit = { param($r) $r.findings = @(New-Finding 'advisory' 'fixed'); $r.findings[0].location = '' }; Why = 'no valid location' }
    @{ Label = 'a rejection with no reason'; Edit = { param($r) $r.findings = @(New-Finding 'advisory' 'rejected' $false '') }; Why = 'no valid disposition_reason' }
    @{ Label = 'a finding that hides whether it is about an invariant'; Edit = { param($r) $r.findings = @(New-Finding 'blocking' 'rejected'); $r.findings[0].Remove('invariant') }; Why = 'about an invariant' }
  ) {
    $given = if ($Edit) { @(New-Review $packet.B1 @() $Edit) } else { '{{' }
    Assert-Blocked (Invoke-ReviewGate $given) $Why
  }

  It 'counts packet work by the supervisor as written by its vendor, which its own review cannot cover' {
    $p = New-PacketRepo 'review-own-work'
    $null = New-Item -ItemType Directory -Path (Join-Path $p.Repo 'src')
    $tip = Add-Commit $p.Repo 'src/fix.txt' ''
    $r = Invoke-ReviewGate @(New-Review $tip) @{} $p
    Assert-Blocked $r 'work by anthropic was reviewed only by anthropic'
    $r.Receipt.written_by -join ' ' | Should -BeExactly 'anthropic google openai'
    $codex = New-Review $tip @() { param($x) $x.reviewer.vendor = 'openai'; $x.reviewer.seat = 'codex-b'; $x.reviewer.model = 'gpt-6.3-astra' }
    (Invoke-ReviewGate @((New-Review $tip), $codex) @{} $p).Exit | Should -Be 0
  }

  It 'does not apply to <Label>, and the receipt names the condition and the decision (SEAT-075, GAL-D20)' -ForEach @(
    @{ Label = 'an agent''s own gate run'; Vars = @{ GAL_ROLE = 'agent' }; Why = "role 'agent'" }
    @{ Label = 'an operator''s gate run'; Vars = @{ GAL_ROLE = 'operator' }; Why = "role 'operator'" }
    @{ Label = 'a gate outside a packet'; Vars = @{ GAL_PACKET = $null; GAL_AGENT_RUNS = $null }; Why = 'outside a packet' }
  ) {
    $r = Invoke-ReviewGate $null $Vars
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Step.note | Should -Match '^not applicable \(GAL-D51\)'
    $r.Step.note | Should -Match $Why
    $r.Receipt.reviews | Should -BeNullOrEmpty
  }

  It 'has a schema that takes the same records and refuses the same rejections (SEAT-071)' {
    $tip = $packet.B1
    $takes = { param($Review) Test-Json -Json (ConvertTo-Json $Review -Depth 6) -Schema $reviewSchema -ErrorAction SilentlyContinue }
    & $takes (New-Review $tip) | Should -BeTrue
    & $takes (New-Review $tip @((New-Finding 'blocking' 'fixed' $true), (New-Finding 'blocking' 'rejected'), (New-Finding 'advisory' 'open' $false ''))) | Should -BeTrue
    & $takes (New-Review $tip @(New-Finding 'blocking' 'rejected' $true)) | Should -BeFalse
    & $takes (New-Review $tip @(New-Finding 'advisory' 'rejected' $false '')) | Should -BeFalse
    foreach ($field in 'severity', 'location', 'reason', 'disposition') {
      $f = New-Finding 'advisory' 'fixed'; $f.Remove($field)
      & $takes (New-Review $tip @($f)) | Should -BeFalse -Because $field
    }
    foreach ($field in 'vendor', 'seat', 'model') {
      & $takes (New-Review $tip @() { param($r) $r.reviewer.Remove($field) }) | Should -BeFalse -Because $field
    }
  }

  It 'is asked for by the protocol, which commits the record with the receipt and waives it nowhere (SEAT-074)' {
    $tick = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/pm-tick.md'))
    $step4 = [regex]::Match($tick, '(?s)\n## Step 4: .*?\n## Step 5: ').Value
    $step5 = [regex]::Match($tick, '(?s)\n## Step 5: .*?\n## Step 6: ').Value
    $step6 = [regex]::Match($tick, '(?s)\n## Step 6: .*?\n## Step 7: ').Value
    $step4 | Should -Match ([regex]::Escape('<packet>.review.json'))
    $step5 | Should -Match ([regex]::Escape('-Review {{SP:3:RECEIPTS_DIR}}/<packet>.review.json'))
    $step5 | Should -Match 'Without a review there is no merge'
    $step6 | Should -Match ([regex]::Escape('<packet>.review.json'))
  }
}

Describe 'Gate working-tree parse' {

  It 'counts a staged rename of paths with spaces as dirty' {
    $repo = New-ScratchRepo 'rename'
    Invoke-Git $repo mv -- 'dir with space/file one.txt' 'dir with space/file two.txt'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Receipt.working_tree_dirty | Should -BeTrue
    $r.Exit | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'ignores an untracked file inside the receipts directory' {
    $repo = New-ScratchRepo 'receipts-untracked'
    [System.IO.File]::WriteAllText((Join-Path $repo "${receiptsPrefix}old-review.md"), "review`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Receipt.working_tree_dirty | Should -BeFalse
    $r.Exit | Should -Be 0
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate hardening: steps that lie (F6)' {

  It 'GTE-010: a failing command followed by a passing one fails the step' {
    $repo = New-ScratchRepo 'f6-semicolon'
    $steps = New-StepsFile 'f6-semicolon' @(@{ name = 'two'; blocking = $true; run = '& git nonsense-subcommand-xyz; & git --version' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1 -Because $r.Output
    ($r.Receipt.steps | Where-Object { $_.name -eq 'two' }).passed | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'GTE-011: a failing command piped into a passing one fails the step' {
    $repo = New-ScratchRepo 'f6-pipe'
    $steps = New-StepsFile 'f6-pipe' @(@{ name = 'piped'; blocking = $true; run = '& git nonsense-subcommand-xyz | & git --version' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1 -Because $r.Output
    ($r.Receipt.steps | Where-Object { $_.name -eq 'piped' }).passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'GTE-012: a step holding exit 0 cannot end the gate; the later steps run and the receipt is written' {
    $repo = New-ScratchRepo 'f6-exit'
    $steps = New-StepsFile 'f6-exit' @(
      @{ name = 'escapes'; blocking = $true; run = 'exit 0' },
      @{ name = 'after'; blocking = $true; run = '& git nonsense-subcommand-xyz' }
    )
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1 -Because 'the failing step after the exit must still run and fail the gate'
    @($r.Receipt.steps | Where-Object { $_.name -eq 'after' }).Count | Should -Be 1
    ($r.Receipt.steps | Where-Object { $_.name -eq 'after' }).passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate hardening: the receipt is bound to the run (F5)' {

  It 'GTE-013: the gate prints the sha256 of the exact receipt bytes it wrote' {
    $repo = New-ScratchRepo 'f5-hash'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 0
    $r.Output | Should -Match "RECEIPT sha256=([0-9a-f]{64}) file=$($r.Id)\.json"
    $null = $r.Output -match "RECEIPT sha256=([0-9a-f]{64}) file=$($r.Id)\.json"
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $repo "$receiptsPrefix$($r.Id).json"))
    $disk = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $Matches[1] | Should -BeExactly $disk -Because 'a receipt rewritten after the gate exits must no longer match the printed hash'
  }
}

Describe 'Gate hardening: lookalike receipt folders (F10)' {

  It 'GTE-014: an untracked file under a receipts-dir lookalike with an invisible character counts as dirty' {
    $repo = New-ScratchRepo 'f10-dirty'
    $fake = Join-Path $repo "docs/gate-receipts$([char]0x200B)"
    $null = New-Item -ItemType Directory -Force -Path $fake
    [System.IO.File]::WriteAllText((Join-Path $fake 'smuggled.txt'), "x`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 1 -Because 'the prefix test must compare ordinally, not by culture'
    $r.Receipt.preconditions.working_tree_clean | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate hardening: reviews with duplicate keys (F11)' {

  It 'GTE-015: a review whose findings key appears twice is refused, so a blocking finding cannot vanish' {
    $p = New-PacketRepo 'f11-dup'
    $tip = Invoke-Git $p.Repo rev-parse HEAD
    $blocking = (ConvertTo-Json -InputObject @(New-Finding 'blocking' 'open' $true '') -Depth 5 -Compress)
    $clean = ConvertTo-Json -InputObject (New-Review $tip) -Depth 6 -Compress
    # The same object with findings stated twice: blocking first, empty last.
    $dup = $clean -replace '"findings":\[\]', ("`"findings`":$blocking,`"findings`":[]")
    $dup | Should -Match '"findings".*"findings"'
    $r = Invoke-PacketGate $p $p.Runs @{ GAL_REVIEWS = "[$dup]" }
    $review = $r.Receipt.steps | Where-Object { $_.name -eq 'cross-vendor-review' }
    $review.passed | Should -BeFalse -Because 'ConvertFrom-Json keeps the last duplicate key, hiding the blocking finding'
    $review.note | Should -Match 'twice'
    $r.Exit | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate hardening: re-cut commits must carry the same change (F8)' {

  It 'GTE-016: a cherry-pick trailer naming an owned sha passes only when the patch is identical' {
    $p = New-PacketRepo 'f8-recut'
    # A commit with DIFFERENT content, a forged trailer naming run 1's commit,
    # and the seat's author name.
    [System.IO.File]::WriteAllText((Join-Path $p.Repo 'evil.txt'), "different content`n")
    Invoke-Git $p.Repo add -- evil.txt
    Invoke-Git $p.Repo commit -q -m "add evil`n`n(cherry picked from commit $($p.A1))" '--author=GAL agent (codex-a) <agent@gal.invalid>'
    $forged = Invoke-Git $p.Repo rev-parse HEAD
    $runs = @($p.Runs[0], (New-Run 2 'gemini-a' $p.A2 $p.B1 'ended'))
    $r = Invoke-PacketGate $p $runs
    Assert-Refused $r "belongs to no run"
  }

  It 'GTE-016b (positive control): a true re-cut of an owned commit still passes' {
    $p = New-PacketRepo 'f8-true'
    # A branch re-cut from the same base: cherry-pick -x copies run 1's first
    # commit with the identical patch, the trailer and the seat's author.
    Invoke-Git $p.Repo switch -q -c agent/recut $p.Cut
    $null = Invoke-Git $p.Repo cherry-pick -x $p.A1
    $tip = Invoke-Git $p.Repo rev-parse HEAD
    $runs = @(New-Run 1 'codex-a' $p.Cut $p.A1 'quota')
    $vars = @{ GAL_PACKET = 'PKT-050'; GAL_AGENT_RUNS = (ConvertTo-Json -InputObject @($runs) -Depth 5 -Compress); GAL_REVIEWS = (ConvertTo-Json -InputObject @(New-Review $tip) -Depth 6 -Compress) }
    $r = Invoke-Gate $p.Repo @{ StepsFile = $passSteps } $vars
    $r.Receipt.preconditions.agent_runs_cover_packet | Should -BeTrue -Because $r.Receipt.agent_runs_problem
  }
}

Describe 'Gate hardening: what an agent may write (F3, N1, N2)' {

  It 'GTE-017: an agent commit that adds a stray file under the receipts directory is refused (N1)' {
    $p = New-PacketRepo 'n1-stray'
    [System.IO.File]::WriteAllText((Join-Path $p.Repo 'docs/gate-receipts/evil.bin'), "payload`n")
    Invoke-Git $p.Repo add -- docs/gate-receipts/evil.bin
    Invoke-Git $p.Repo commit -q -m 'stray' '--author=GAL agent (gemini-a) <agent@gal.invalid>'
    $tip = Invoke-Git $p.Repo rev-parse HEAD
    $runs = @($p.Runs[0], (New-Run 2 'gemini-a' $p.A2 $tip 'ended'))
    $r = Invoke-PacketGate $p $runs
    Assert-Refused $r 'receipts directory'
  }

  It 'GTE-018: an agent commit that touches the ledger is refused (N2)' {
    $p = New-PacketRepo 'n2-ledger'
    [System.IO.File]::WriteAllText((Join-Path $p.Repo 'docs/DECISIONS.md'), "### FORGED-ENTRY: forged`nDecider: Operator`n")
    Invoke-Git $p.Repo add -- docs/DECISIONS.md
    Invoke-Git $p.Repo commit -q -m 'ledger' '--author=GAL agent (gemini-a) <agent@gal.invalid>'
    $tip = Invoke-Git $p.Repo rev-parse HEAD
    $runs = @($p.Runs[0], (New-Run 2 'gemini-a' $p.A2 $tip 'ended'))
    $vars = @{ GAL_PACKET = 'PKT-050'; GAL_AGENT_RUNS = (ConvertTo-Json -InputObject @($runs) -Depth 5 -Compress); GAL_REVIEWS = (ConvertTo-Json -InputObject @(New-Review $tip) -Depth 6 -Compress) }
    $r = Invoke-Gate $p.Repo @{ StepsFile = $passSteps; AgentSealedPaths = @('docs/DECISIONS.md', 'scripts/') } $vars
    Assert-Refused $r 'sealed'
  }

  It 'GTE-019: an agent commit that adds a supervisor-shaped receipt is refused (F3)' {
    $p = New-PacketRepo 'f3-forged'
    [System.IO.File]::WriteAllText((Join-Path $p.Repo 'docs/gate-receipts/deadbeef0000.json'), '{"schema":"gal-gate-receipt-v2","generated_by":{"role":"supervisor"},"all_passed":true,"packet":"PKT-999"}')
    Invoke-Git $p.Repo add -- docs/gate-receipts/deadbeef0000.json
    Invoke-Git $p.Repo commit -q -m 'forged receipt' '--author=GAL agent (gemini-a) <agent@gal.invalid>'
    $tip = Invoke-Git $p.Repo rev-parse HEAD
    $runs = @($p.Runs[0], (New-Run 2 'gemini-a' $p.A2 $tip 'ended'))
    $r = Invoke-PacketGate $p $runs
    Assert-Refused $r 'receipts directory'
  }

  It 'GTE-019b (positive control): an agent commit that adds its own agent receipt still passes' {
    $p = New-PacketRepo 'n1-own'
    [System.IO.File]::WriteAllText((Join-Path $p.Repo 'docs/gate-receipts/PKT-050.agent.json'), '{"status":"complete"}')
    Invoke-Git $p.Repo add -- docs/gate-receipts/PKT-050.agent.json
    Invoke-Git $p.Repo commit -q -m 'agent receipt' '--author=GAL agent (gemini-a) <agent@gal.invalid>'
    $tip = Invoke-Git $p.Repo rev-parse HEAD
    $runs = @($p.Runs[0], (New-Run 2 'gemini-a' $p.A2 $tip 'ended'))
    $r = Invoke-PacketGate $p $runs
    $r.Receipt.preconditions.agent_runs_cover_packet | Should -BeTrue -Because $r.Receipt.agent_runs_problem
  }

  It 'GTE-020: a tree whose receipts directory holds an unlawful name fails the gate, whoever committed it (N1)' {
    $repo = New-ScratchRepo 'n1-tree'
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/gate-receipts/not-a-receipt.txt'), "x`n")
    Invoke-Git $repo add -A
    Invoke-Git $repo commit -q -m 'stray in receipts dir'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.receipts_dir_contents_lawful | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}
