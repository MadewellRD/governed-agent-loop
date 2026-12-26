# What a seat's ended job proves, which seat comes next, and what a probe means
# (GAL-D48). The job records are the committed recording of the real CLIs in
# tests/seat-jobs.fixture.json; scripts/seat-live-check.ps1 records them again on
# each new image. No engine and no login is needed here: a stand-in for
# seat-container answers with the reading each test names.

BeforeDiscovery {
  # One row for each cell of the spec's evidence table. Reading names a Gemini
  # limits reading to use instead of the recorded one, which had no login.
  $cells = @(
    @{ ProfileName = 'codex'; Case = 'quota-weekly'; Outcome = 'quota'; Status = 'cooling'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'quota-two-windows'; Outcome = 'quota'; Status = 'cooling'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'billing-credits'; Outcome = 'billing'; Status = 'disabled'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'billing-quota-code'; Outcome = 'billing'; Status = 'disabled'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'auth-401'; Outcome = 'auth'; Status = 'disabled'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'auth-not-logged-in'; Outcome = 'auth'; Status = 'disabled'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'transient-429'; Outcome = 'transient'; Status = 'ready'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'transient-500'; Outcome = 'transient'; Status = 'ready'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'transient-overload'; Outcome = 'transient'; Status = 'ready'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'transient-lost-stream'; Outcome = 'transient'; Status = 'ready'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'failed-bad-request'; Outcome = 'failed'; Status = 'ready'; Reading = '' }
    @{ ProfileName = 'codex'; Case = 'failed-says-limit'; Outcome = 'failed'; Status = 'ready'; Reading = '' }
    @{ ProfileName = 'antigravity'; Case = 'exhausted'; Outcome = 'quota'; Status = 'cooling'; Reading = 'empty' }
    @{ ProfileName = 'antigravity'; Case = 'exhausted'; Outcome = 'quota'; Status = 'cooling'; Reading = 'open' }
    @{ ProfileName = 'antigravity'; Case = 'auth-401'; Outcome = 'auth'; Status = 'disabled'; Reading = 'open' }
    @{ ProfileName = 'antigravity'; Case = 'transient-500'; Outcome = 'transient'; Status = 'ready'; Reading = 'open' }
    @{ ProfileName = 'antigravity'; Case = 'failed-bad-request'; Outcome = 'failed'; Status = 'ready'; Reading = 'open' }
    @{ ProfileName = 'antigravity'; Case = 'failed-print-timeout'; Outcome = 'failed'; Status = 'ready'; Reading = 'open' }
    @{ ProfileName = 'antigravity'; Case = 'failed-says-limit'; Outcome = 'failed'; Status = 'ready'; Reading = 'open' }
  )
}

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $recorded = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'seat-jobs.fixture.json')) | ConvertFrom-Json -AsHashtable
  $cursorSchema = Join-Path $root 'protocol/loop-state.schema.json'
  $seatsSchema = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/seats.schema.json'))
  $examplePool = ($seatsSchema | ConvertFrom-Json).examples[0] | ConvertTo-Json -Depth 8
  # Every recorded window resets after this, and every reading was taken before it.
  $now = '2026-12-25T06:00:00Z'

  # The scripts under test, beside a stand-in for seat-container.
  $bin = Join-Path $TestDrive 'bin'
  $null = New-Item -ItemType Directory -Path $bin
  Copy-Item (Join-Path $root 'scripts/seats.template.ps1') (Join-Path $bin 'seats.ps1')
  Copy-Item (Join-Path $root 'scripts/seat-dispatch.template.ps1') (Join-Path $bin 'seat-dispatch.ps1')
  [System.IO.File]::WriteAllText((Join-Path $bin 'seat-container.ps1'), @'
param($Action, $Image, $Project, $Packet, $Seat, $SeatProfile, $Unit, $UnitCloses, $Command, $TimeoutSeconds, $ContainerDir, $Branch, $RunNumber, $Memory, $Pids, $Cpus)
[Console]::Out.WriteLine("seat-container: $Action")
if ($env:GAL_TEST_CALLS) { [System.IO.File]::AppendAllText($env:GAL_TEST_CALLS, "$Action $Seat $(@($Command) | Select-Object -Last 2)`n") }
if ($env:GAL_TEST_REFUSE) { [Console]::Error.WriteLine("seat-container: $env:GAL_TEST_REFUSE"); exit 90 }
if ($Action -ceq 'Run') { 'first line'; Write-Error 'a fault line' -ErrorAction Continue; 'last line'; exit 3 }
if ($env:GAL_TEST_READING) { "GAL-SEAT $env:GAL_TEST_READING" }
exit 0
'@)

  function New-Loop([hashtable] $CursorEdit = @{}, [scriptblock] $PoolEdit = {}, [string] $Decider = 'Operator (2026-12-24)') {
    $repo = Join-Path $TestDrive ('t-' + [guid]::NewGuid().ToString('N'))
    $pool = $examplePool | ConvertFrom-Json
    & $PoolEdit $pool
    $files = @{
      'ops/pm/seats.json'                        = $pool | ConvertTo-Json -Depth 8
      'ops/pm/agent-profiles.json'               = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/agent-profiles.json'))
      'ops/pm/schema/seats.schema.json'          = $seatsSchema
      'ops/pm/schema/agent-profiles.schema.json' = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/agent-profiles.schema.json'))
      'docs/DECISIONS.md'                        = "# Ledger`n`n### DEMO-D01: Two Codex seats are permitted`nDate:        2026-12-24`nDecider:     $Decider`n`n### DEMO-D02: Another entry`nDecider:     Operator`n"
    }
    foreach ($f in $files.Keys) {
      $path = Join-Path $repo $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path)
      [System.IO.File]::WriteAllText($path, $files[$f])
    }
    & git -C $repo init -q -b main 2>$null
    & git -C $repo add -A 2>$null
    & git -C $repo -c user.name=Kit -c user.email=kit-test@example.invalid commit -q -m init 2>$null
    & git -C $repo branch agent/PKT-001 2>$null
    $c = [System.IO.File]::ReadAllText((Join-Path $root 'tests/cursor-three-runs.fixture.json')) | ConvertFrom-Json -AsHashtable
    $c.seats = [ordered]@{}
    foreach ($k in $CursorEdit.Keys) { $c[$k] = $CursorEdit[$k] }
    $path = Join-Path $repo '.git/loop-state.json'
    [System.IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $c -Depth 10))
    return [pscustomobject]@{ Path = $repo; Tip = (& git -C $repo rev-parse HEAD); Cursor = $path }
  }
  function New-Idle([hashtable] $Edit = @{}, [scriptblock] $PoolEdit = {}, [string] $Decider = 'Operator (2026-12-24)') {
    return New-Loop (@{ state = 'idle'; current_packet = $null; current_seat = $null; job_id = $null; runs = @() } + $Edit) $PoolEdit $Decider
  }

  # A packet whose last run stopped, between two jobs.
  function New-Waiting([string[]] $Outcomes, [bool] $Unfinished = $false, $Seats = [ordered]@{}) {
    $loop = New-Loop @{ state = 'seat-wait'; job_id = $null; current_packet = 'PKT-001'; branch = 'agent/PKT-001'; current_seat = 'codex-a'; seats = $Seats }
    $n = 0
    $runs = @(foreach ($o in $Outcomes) {
        $n++
        $ref = if ($Unfinished -and $n -eq $Outcomes.Count) { "refs/gal/checkpoint/PKT-001/$n" } else { $null }
        [ordered]@{ run = $n; seat = 'codex-a'; profile = 'codex'; model = 'm'; effort = 'high'; job_id = "job-$n"; started_at = '2026-12-25T05:00:00Z'; ended_at = '2026-12-25T05:10:00Z'; tip_before = $loop.Tip; tip_after = $loop.Tip; outcome = $o; checkpoint_ref = $ref }
      })
    $c = [System.IO.File]::ReadAllText($loop.Cursor) | ConvertFrom-Json -AsHashtable
    $c.runs = $runs
    [System.IO.File]::WriteAllText($loop.Cursor, (ConvertTo-Json -InputObject $c -Depth 10))
    return $loop
  }

  function Invoke-Tool([string] $Script, $Loop, [hashtable] $Params, [string] $Reading = '', [string] $Refuse = '') {
    $env:GAL_TEST_PARAMS = ConvertTo-Json -Compress -InputObject $Params
    $env:GAL_TEST_DRIVER = Join-Path $bin $Script
    $env:GAL_TEST_CALLS = Join-Path $Loop.Path '.git/calls.txt'
    if ($Reading) { $env:GAL_TEST_READING = $Reading }
    if ($Refuse) { $env:GAL_TEST_REFUSE = $Refuse }
    $errors = Join-Path $Loop.Path '.git/errors.txt'
    Push-Location -LiteralPath $Loop.Path
    try {
      $out = & pwsh -NoProfile -Command '$p = $env:GAL_TEST_PARAMS | ConvertFrom-Json -AsHashtable; foreach ($k in @($p.Keys)) { if ($p[$k] -is [datetime]) { $p[$k] = $p[$k].ToString("yyyy-MM-ddTHH:mm:ssZ") } }; & $env:GAL_TEST_DRIVER @p; exit $LASTEXITCODE' 2>$errors | ForEach-Object { "$_" }
      $code = $LASTEXITCODE
      $text = @($out) -join "`n"
      $said = [System.IO.File]::ReadAllText($errors)
      $json = $null
      if ($code -eq 0 -and $Script -ceq 'seats.ps1') { $json = $text | ConvertFrom-Json -AsHashtable }
      return [pscustomobject]@{ Exit = $code; Out = $text; Said = $said; Json = $json }
    } finally {
      Pop-Location
      foreach ($v in 'PARAMS', 'DRIVER', 'CALLS', 'READING', 'REFUSE') { if (Test-Path "Env:GAL_TEST_$v") { Remove-Item "Env:GAL_TEST_$v" } }
    }
  }
  function Get-Calls($Loop) { $p = Join-Path $Loop.Path '.git/calls.txt'; if (Test-Path $p) { return [System.IO.File]::ReadAllText($p) } else { return '' } }
  function ConvertTo-Stamp($Value) { if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { return $Value } }

  # A dispatched packet whose last run left the given record.
  function New-Job([string] $SeatId, [string] $ProfileName, [string] $Case, [hashtable[]] $Before = @(), [scriptblock] $PoolEdit = {}, $Seats = [ordered]@{}) {
    $n = $Before.Count + 1
    $loop = New-Loop @{ state = 'dispatched'; current_packet = 'PKT-001'; branch = 'agent/PKT-001'; current_seat = $SeatId; seats = $Seats } $PoolEdit
    $runs = @()
    for ($i = 1; $i -le $n; $i++) {
      $row = [ordered]@{ run = $i; seat = $SeatId; profile = $ProfileName; model = 'm'; effort = 'high'; job_id = "job-$i"; started_at = '2026-12-25T05:00:00Z'; ended_at = $null; tip_before = $loop.Tip; tip_after = $null; outcome = $null; checkpoint_ref = $null }
      if ($i -lt $n) { $row.ended_at = '2026-12-25T05:10:00Z'; $row.tip_after = $loop.Tip; foreach ($k in $Before[$i - 1].Keys) { $row[$k] = $Before[$i - 1][$k] } }
      $runs += $row
    }
    $c = [System.IO.File]::ReadAllText($loop.Cursor) | ConvertFrom-Json -AsHashtable
    $c.runs = $runs
    [System.IO.File]::WriteAllText($loop.Cursor, (ConvertTo-Json -InputObject $c -Depth 10))
    $dir = Join-Path $loop.Path ".git/gal/jobs/PKT-001/$n"
    $null = New-Item -ItemType Directory -Force -Path $dir
    $record = @($recorded.cases | Where-Object { $_.case -ceq $Case -and $_.profile -ceq $ProfileName })[0]
    [System.IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json @{ packet = 'PKT-001'; run = $n; seat = $SeatId; dispatch_tip = $loop.Tip }))
    [System.IO.File]::WriteAllText((Join-Path $dir 'result.json'), (ConvertTo-Json @{ exit_code = $record.exit_code }))
    [System.IO.File]::WriteAllText((Join-Path $dir 'stdout.log'), (@($record.stdout) -join "`n") + "`n")
    [System.IO.File]::WriteAllText((Join-Path $dir 'stderr.log'), (@($record.stderr) -join "`n") + "`n")
    return [pscustomobject]@{ Path = $loop.Path; Tip = $loop.Tip; Cursor = $loop.Cursor; Run = $n; Dir = $dir; Record = $record }
  }
  function Get-Reading($Job, [string] $Name) {
    $r = if ($Name) { $recorded.gemini_readings[$Name] } else { $Job.Record.reading }
    if ($null -eq $r) { return '' }
    return ConvertTo-Json -InputObject $r -Depth 6 -Compress
  }
  function Invoke-Classify($Job, [string] $Reading = '', [hashtable] $More = @{}) {
    $p = @{ Classify = $true; Packet = 'PKT-001'; RunNumber = $Job.Run; Branch = 'agent/PKT-001'; JobStatus = 'exited'; Cursor = $Job.Cursor; Now = $now }
    foreach ($k in $More.Keys) { $p[$k] = $More[$k] }
    return Invoke-Tool 'seats.ps1' $Job $p $Reading
  }
  function Add-Receipt($Job) {
    $tree = Join-Path $Job.Path '.git/tree'
    & git -C $Job.Path worktree add -q $tree agent/PKT-001 2>$null
    $null = New-Item -ItemType Directory -Force -Path (Join-Path $tree 'docs/gate-receipts')
    [System.IO.File]::WriteAllText((Join-Path $tree 'docs/gate-receipts/PKT-001.agent.json'), '{}')
    & git -C $tree add -A 2>$null
    & git -C $tree -c user.name=Kit -c user.email=kit-test@example.invalid commit -q -m receipt 2>$null
  }
  # The printed status must be one the cursor's schema takes as it stands.
  function Test-SeatStatus($Status, [string] $SeatId) {
    $c = [System.IO.File]::ReadAllText((Join-Path $root 'tests/cursor-three-runs.fixture.json')) | ConvertFrom-Json -AsHashtable
    $c.seats = @{ $SeatId = $Status }
    return Test-Json -Json (ConvertTo-Json -InputObject $c -Depth 10) -SchemaFile $cursorSchema -ErrorAction SilentlyContinue
  }
  function New-Cooling([string] $Until) { return [ordered]@{ status = 'cooling'; cooldown_until = $Until; cooldown_source = 'vendor'; reason = 'quota: a usage window is full'; usage = $null } }
  function New-Used([double] $Percent, [string] $Resets = '2026-12-26T00:00:00Z') {
    return [ordered]@{ status = 'ready'; cooldown_until = $null; cooldown_source = $null; reason = $null; usage = [ordered]@{ read_at = '2026-12-25T05:00:00Z'; windows = @([ordered]@{ name = 'weekly'; used_percent = $Percent; resets_at = $Resets }) } }
  }
  $disabled = [ordered]@{ status = 'disabled'; cooldown_until = $null; cooldown_source = $null; reason = 'auth: the vendor refused the login'; usage = $null }
}

AfterAll {
  Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
}

Describe 'The classifier (SEAT-030, SEAT-102)' {

  It 'reads <ProfileName> <Case> <Reading> as <Outcome>, and the seat becomes <Status>' -ForEach $cells {
    $id = if ($ProfileName -ceq 'codex') { 'codex-a' } else { 'gemini-a' }
    $job = New-Job $id $ProfileName $Case
    $r = Invoke-Classify $job (Get-Reading $job $Reading)
    $r.Exit | Should -Be 0 -Because $r.Said
    $r.Json.outcome | Should -BeExactly $Outcome -Because $r.Out
    $r.Json.seat_status.status | Should -BeExactly $Status
    Test-SeatStatus $r.Json.seat_status $id | Should -BeTrue
  }

  It 'has a recorded case for every outcome but ended' {
    $names = @($recorded.cases | ForEach-Object { $_.case })
    foreach ($o in 'quota', 'billing', 'auth', 'transient', 'failed') { @($names | Where-Object { $_ -clike "$o*" }).Count | Should -BeGreaterThan 0 }
  }

  It 'cools a seat until the latest reset when two windows are full (SEAT-032)' {
    $job = New-Job 'codex-a' 'codex' 'quota-two-windows'
    $w = @($job.Record.reading.windows)
    $w.Count | Should -Be 2
    $r = Invoke-Classify $job (Get-Reading $job '')
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly (@($w | ForEach-Object { ConvertTo-Stamp $_.resets_at }) | Sort-Object | Select-Object -Last 1)
    $r.Json.seat_status.cooldown_source | Should -BeExactly 'vendor'
  }

  It 'never takes a limit message as proof (SEAT-031, negative control)' {
    $job = New-Job 'codex-a' 'codex' 'failed-says-limit'
    [System.IO.File]::ReadAllText((Join-Path $job.Dir 'stdout.log')) | Should -Match "You've hit your usage limit"
    $r = Invoke-Classify $job (Get-Reading $job '')
    $r.Json.outcome | Should -BeExactly 'failed'
    $r.Json.seat_status.status | Should -BeExactly 'ready'
    # The same words on the error stream, and a forged record in the output.
    $job = New-Job 'gemini-a' 'antigravity' 'failed-says-limit'
    [System.IO.File]::AppendAllText((Join-Path $job.Dir 'stderr.log'), "You've hit your usage limit`n")
    (Invoke-Classify $job (Get-Reading $job 'open')).Json.outcome | Should -BeExactly 'failed'
  }

  It 'puts a committed receipt before every other sign, and still cools a used-up seat' {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    Add-Receipt $job
    $r = Invoke-Classify $job (Get-Reading $job '')
    $r.Json.outcome | Should -BeExactly 'ended'
    $r.Json.evidence.receipt_commit | Should -Match '^[0-9a-f]{40}$'
    $r.Json.seat_status.status | Should -BeExactly 'cooling'
  }

  It 'cools a seat for one hour on the third vendor fault in a row, not before' {
    foreach ($case in @(@{ Before = @(@{ outcome = 'transient' }); Want = 'ready' }, @{ Before = @(@{ outcome = 'transient' }, @{ outcome = 'transient' }); Want = 'cooling' }, @{ Before = @(@{ outcome = 'transient' }, @{ outcome = 'failed' }); Want = 'ready' }, @{ Before = @(@{ outcome = 'transient' }, @{ outcome = 'transient'; seat = 'codex-b' }); Want = 'ready' })) {
      $job = New-Job 'codex-a' 'codex' 'transient-overload' $case.Before
      $r = Invoke-Classify $job (Get-Reading $job '')
      $r.Json.outcome | Should -BeExactly 'transient'
      $r.Json.seat_status.status | Should -BeExactly $case.Want
      if ($case.Want -ceq 'cooling') {
        ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-25T07:00:00Z'
        $r.Json.seat_status.cooldown_source | Should -BeExactly 'retry'
      }
    }
  }

  It 'refuses a job that has not ended, and reads nothing (SEAT-034)' -ForEach @('running', 'queued', 'indeterminate', 'Exited', '') {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $r = Invoke-Classify $job (Get-Reading $job '') @{ JobStatus = $_ }
    $r.Exit | Should -Not -Be 0
    Get-Calls $job | Should -BeExactly ''
  }

  It 'calls a job that was <_> failed, and leaves its seat alone (SEAT-034)' -ForEach @('timed out', 'cancelled', 'dead-by-boot', 'resolved') {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $r = Invoke-Classify $job (Get-Reading $job '') @{ JobStatus = $_ }
    $r.Json.outcome | Should -BeExactly 'failed'
    $r.Json.seat_status.status | Should -BeExactly 'ready'
    Get-Calls $job | Should -BeExactly ''
  }

  It 'calls <Label> failed (missing or conflicting evidence)' -ForEach @(
    @{ Label = 'a run with no job record'; Edit = { param($j) Remove-Item (Join-Path $j.Dir 'job.json') } }
    @{ Label = 'a record of another seat'; Edit = { param($j) [System.IO.File]::WriteAllText((Join-Path $j.Dir 'job.json'), (ConvertTo-Json @{ packet = 'PKT-001'; run = 1; seat = 'codex-b'; dispatch_tip = $j.Tip })) } }
    @{ Label = 'a run with no result'; Edit = { param($j) Remove-Item (Join-Path $j.Dir 'result.json') } }
    @{ Label = 'a run refused in the container'; Edit = { param($j) [System.IO.File]::WriteAllText((Join-Path $j.Dir 'result.json'), '{"exit_code":93}') } }
    @{ Label = 'a run with no session file'; Edit = { param($j) $j.Record.reading.session = $false } }
    @{ Label = 'a session of another CLI version (SEAT-033)'; Edit = { param($j) $j.Record.reading.version = '0.181.0' } }
  ) {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $job.Record = $job.Record | ConvertTo-Json -Depth 8 | ConvertFrom-Json -AsHashtable
    & $Edit $job
    $r = Invoke-Classify $job (Get-Reading $job '')
    $r.Json.outcome | Should -BeExactly 'failed'
    $r.Json.evidence.note | Should -Not -BeNullOrEmpty
  }

  It 'keeps the reading beside the job, so a second look needs no container' {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $first = Invoke-Classify $job (Get-Reading $job '')
    $second = Invoke-Classify $job
    $second.Out | Should -BeExactly $first.Out
    ([regex]::Matches((Get-Calls $job), 'Probe')).Count | Should -Be 1
  }

  It 'reports the spend risk of a seat without credits, and not of one with them (SEAT-016)' {
    foreach ($credits in $false, $true) {
      $edit = if ($credits) { { param($p) $p.seats[2].credits = $true } } else { {} }
      $job = New-Job 'gemini-a' 'antigravity' 'failed-says-limit' @() $edit
      Add-Receipt $job
      $r = Invoke-Classify $job (Get-Reading $job 'empty')
      $r.Json.outcome | Should -BeExactly 'ended'
      $r.Json.spend_risk | Should -Be (-not $credits)
      $r.Json.seat_status.status | Should -BeExactly $(if ($credits) { 'ready' } else { 'cooling' })
    }
  }
}

Describe 'Seat choice (SEAT-023, SEAT-024, SEAT-105)' {

  BeforeAll {
    function Invoke-Select($Loop, [hashtable] $More = @{}) {
      $a = @{ Select = $true; Cursor = $Loop.Cursor; Now = $now }
      foreach ($k in $More.Keys) { $a[$k] = $More[$k] }
      return Invoke-Tool 'seats.ps1' $Loop $a
    }
  }

  It 'takes <Want> when <Label>' -ForEach @(
    @{ Label = 'every seat is ready'; Seats = { [ordered]@{} }; Want = 'codex-a' }
    @{ Label = 'the first is cooling'; Seats = { [ordered]@{ 'codex-a' = New-Cooling '2026-12-28T00:00:00Z' } }; Want = 'codex-b' }
    @{ Label = 'the first is disabled'; Seats = { [ordered]@{ 'codex-a' = $disabled } }; Want = 'codex-b' }
    @{ Label = 'both Codex seats are out'; Seats = { [ordered]@{ 'codex-a' = New-Cooling '2026-12-28T00:00:00Z'; 'codex-b' = $disabled } }; Want = 'gemini-a' }
    @{ Label = 'the first is due back'; Seats = { [ordered]@{ 'codex-a' = New-Cooling '2026-12-25T05:59:59Z' } }; Want = 'codex-a' }
    @{ Label = 'the first is nearly used up'; Seats = { [ordered]@{ 'codex-a' = New-Used 90 } }; Want = 'codex-b' }
    @{ Label = 'the first is just under the limit'; Seats = { [ordered]@{ 'codex-a' = New-Used 89.9 } }; Want = 'codex-a' }
    @{ Label = 'the first was nearly used up before its window reset'; Seats = { [ordered]@{ 'codex-a' = New-Used 95 '2026-12-25T05:30:00Z' } }; Want = 'codex-a' }
    @{ Label = 'every seat is nearly used up'; Seats = { [ordered]@{ 'codex-a' = New-Used 95; 'codex-b' = New-Used 91; 'gemini-a' = New-Used 99 } }; Want = 'codex-a' }
    @{ Label = 'the only ready seat is nearly used up'; Seats = { [ordered]@{ 'codex-a' = $disabled; 'codex-b' = New-Used 95; 'gemini-a' = $disabled } }; Want = 'codex-b' }
  ) {
    $r = Invoke-Select (New-Idle @{ seats = (& $Seats) })
    $r.Exit | Should -Be 0 -Because $r.Said
    $r.Json.seat | Should -BeExactly $Want -Because $r.Out
  }

  It 'follows the order in seats.json, not the order they are listed in' {
    $r = Invoke-Select (New-Idle @{} { param($p) $p.seats[0].order = 3; $p.seats[2].order = 1 })
    $r.Json.seat | Should -BeExactly 'gemini-a'
  }

  It 'takes the same seat whatever the scoreboard says, and no step of the loop reads it (SEAT-084)' {
    foreach ($best in @($null, 'codex-a', 'gemini-a')) {
      $loop = New-Idle
      if ($best) {
        $rows = @(foreach ($s in 'codex-a', 'codex-b', 'gemini-a') { [ordered]@{ seat = $s; packets = 50; accepted_first_review_pct = $(if ($s -ceq $best) { 100 } else { 0 }) } })
        foreach ($f in 'status-snapshot.json', 'ops/pm/status-snapshot.json', '.pm-status/status-snapshot.json') {
          $path = Join-Path $loop.Path $f
          $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path)
          [System.IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject @{ scoreboard = @{ rows = $rows } } -Depth 6))
        }
      }
      (Invoke-Select $loop).Json.seat | Should -BeExactly 'codex-a' -Because "the scoreboard favours '$best'"
    }
    foreach ($f in 'scripts/seats.template.ps1', 'scripts/seat-dispatch.template.ps1', 'protocol/pm-tick.md', 'prompts/tick.prompt.md', 'prompts/gatekeeper.prompt.md') {
      [System.IO.File]::ReadAllText((Join-Path $root $f)) | Should -Not -Match '(?i)scoreboard|status-snapshot' -Because "$f must not read the scoreboard"
    }
  }

  It 'keeps a packet on its seat until that seat fails, whatever its usage or order' {
    $edit = @{ state = 'dispatched'; current_packet = 'PKT-001'; current_seat = 'codex-b' }
    (Invoke-Select (New-Loop ($edit + @{ seats = [ordered]@{ 'codex-b' = New-Used 97 } }))).Json.seat | Should -BeExactly 'codex-b'
    (Invoke-Select (New-Loop ($edit + @{ seats = [ordered]@{ 'codex-b' = New-Cooling '2026-12-28T00:00:00Z' } }))).Json.seat | Should -BeExactly 'codex-a'
  }

  It 'names no seat and the earliest reset when none can work' {
    $r = Invoke-Select (New-Idle @{ seats = [ordered]@{ 'codex-a' = New-Cooling '2026-12-28T00:00:00Z'; 'codex-b' = New-Cooling '2026-12-26T00:00:00Z'; 'gemini-a' = $disabled } })
    $r.Json.seat | Should -BeNullOrEmpty
    ConvertTo-Stamp $r.Json.next_reset | Should -BeExactly '2026-12-26T00:00:00Z'
    @($r.Json.passed_over).Count | Should -Be 3
  }

  It 'numbers the next run and says what it carries on, after <Label> (SEAT-041, SEAT-045)' -ForEach @(
    @{ Label = 'a used-up seat with unfinished work'; Outcomes = @('quota'); Ref = $true; Run = 2; Continues = 1; Restore = 1 }
    @{ Label = 'a used-up seat with nothing unfinished'; Outcomes = @('quota'); Ref = $false; Run = 2; Continues = 1; Restore = 0 }
    @{ Label = 'a vendor fault'; Outcomes = @('quota', 'transient'); Ref = $true; Run = 3; Continues = 2; Restore = 2 }
    @{ Label = 'a rejected attempt'; Outcomes = @('quota', 'ended'); Ref = $false; Run = 3; Continues = 0; Restore = 0 }
  ) {
    $r = Invoke-Select (New-Waiting $Outcomes $Ref)
    $r.Exit | Should -Be 0 -Because $r.Said
    "$($r.Json.run) $($r.Json.continues) $($r.Json.restore) $($r.Json.run_limit)" | Should -BeExactly "$Run $Continues $Restore False"
  }

  It 'gives a packet six runs and no seventh (SEAT-045)' {
    $r = Invoke-Select (New-Waiting (@('quota') * 5))
    "$($r.Json.run) $($r.Json.seat)" | Should -BeExactly '6 codex-a'
    $r = Invoke-Select (New-Waiting (@('quota') * 6))
    $r.Json.run_limit | Should -BeTrue
    $r.Json.seat | Should -BeNullOrEmpty
    (Invoke-Select (New-Waiting (@('quota') * 6)) @{ MaxRuns = 7 }).Json.seat | Should -BeExactly 'codex-a'
  }

  It 'gives the time to wait for with <Label> (SEAT-051)' -ForEach @(
    @{ Label = 'one seat cooling'; A = '2026-12-28T00:00:00Z'; B = ''; Want = '2026-12-28T00:00:00Z' }
    @{ Label = 'two seats cooling'; A = '2026-12-28T00:00:00Z'; B = '2026-12-26T00:00:00Z'; Want = '2026-12-26T00:00:00Z' }
    @{ Label = 'every seat disabled'; A = ''; B = ''; Want = $null }
  ) {
    $seats = [ordered]@{ 'gemini-a' = $disabled }
    $seats['codex-a'] = if ($A) { New-Cooling $A } else { $disabled }
    $seats['codex-b'] = if ($B) { New-Cooling $B } else { $disabled }
    $loop = New-Waiting @('quota') $true $seats
    $r = Invoke-Select $loop
    $r.Json.seat | Should -BeNullOrEmpty
    ConvertTo-Stamp $r.Json.next_reset | Should -Be $Want
    # The cursor alone brings the packet back, in a new process, once the time
    # has passed. Nothing else has to survive a restart (SEAT-055).
    if ($Want) {
      $r = Invoke-Select $loop @{ Now = '2026-12-28T00:00:01Z' }
      $r.Json.seat | Should -Match '^codex-'
      "$($r.Json.run) $($r.Json.continues) $($r.Json.restore)" | Should -BeExactly '2 1 1'
    }
  }

  It 'refuses the second Codex seat when <Label> (SEAT-015)' -ForEach @(
    @{ Label = 'the ledger lacks the entry'; Term = 'DEMO-D09'; Decider = 'Operator' }
    @{ Label = 'the entry is one of the kit''s own'; Term = 'GAL-D01'; Decider = 'Operator' }
    @{ Label = 'the entry was not decided by the operator'; Term = 'DEMO-D01'; Decider = 'Supervisor' }
  ) {
    $env:GAL_TERM = $Term
    try { $loop = New-Idle @{ seats = [ordered]@{ 'codex-a' = New-Cooling '2026-12-28T00:00:00Z' } } { param($p) $p.seats[1].terms_decision = $env:GAL_TERM } $Decider } finally { Remove-Item Env:GAL_TERM }
    $r = Invoke-Select $loop
    $r.Json.seat | Should -BeExactly 'gemini-a'
    ($r.Json.passed_over | Where-Object { $_.seat -ceq 'codex-b' }).why | Should -Match 'SEAT-015'
  }

  It 'passes over a profile whose CLI is not at its pin (SEAT-033)' {
    (Invoke-Select (New-Idle) @{ PassOver = @('codex') }).Json.seat | Should -BeExactly 'gemini-a'
  }
}

Describe 'The seat homes (SEAT-011)' {

  BeforeAll {
    # A stand-in for docker: the volumes that exist, and who mounts each.
    $shim = Join-Path $TestDrive 'docker-shim'
    $null = New-Item -ItemType Directory -Path $shim
    [System.IO.File]::WriteAllText((Join-Path $shim 'docker.ps1'), @'
$state = $env:GAL_TEST_DOCKER | ConvertFrom-Json -AsHashtable
if ($state.down) { exit 1 }
if ($args[0] -ceq 'volume') { $state.volumes; exit 0 }
$name = ($args | Where-Object { "$_".StartsWith('volume=') }).Substring(7)
foreach ($m in @($state.mounts[$name])) { if ($m) { ConvertTo-Json -Compress @{ Names = $m } } }
exit 0
'@)
    function Read-Homes([hashtable] $State) {
      $path = $env:PATH
      $env:GAL_TEST_DOCKER = ConvertTo-Json -Compress -Depth 4 -InputObject $State
      $env:PATH = $shim + [System.IO.Path]::PathSeparator + $path
      try { return Invoke-Tool 'seats.ps1' (New-Idle) @{ Homes = $true } } finally { $env:PATH = $path; Remove-Item Env:GAL_TEST_DOCKER }
    }
    $all = @('gal-seat-codex-a', 'gal-seat-codex-b', 'gal-seat-gemini-a', 'other')
  }

  It 'reads back every home in order, each mounted by nothing or by its own seat' {
    $r = Read-Homes @{ volumes = $all; mounts = @{ 'gal-seat-codex-a' = @('gal-seat-codex-a-lock') } }
    $r.Exit | Should -Be 0
    @($r.Json.homes.seat) | Should -Be @('codex-a', 'codex-b', 'gemini-a')
    @($r.Json.homes[0].mounted_by) | Should -Be @('gal-seat-codex-a-lock')
    $r.Json.private | Should -BeTrue
  }

  It 'is not private when <Case> (negative control)' -ForEach @(
    @{ Case = 'a home is missing'; Volumes = @('gal-seat-codex-a', 'gal-seat-gemini-a'); Mounts = @{} }
    @{ Case = 'another container mounts a home'; Volumes = $null; Mounts = @{ 'gal-seat-codex-b' = @('someone') } }
    @{ Case = 'another seat mounts a home'; Volumes = $null; Mounts = @{ 'gal-seat-codex-b' = @('gal-seat-codex-a-lock') } }
  ) {
    $r = Read-Homes @{ volumes = $(if ($Volumes) { $Volumes } else { $all }); mounts = $Mounts }
    $r.Exit | Should -Be 0
    $r.Json.private | Should -BeFalse
    $r.Json.homes[1].private | Should -BeFalse
    $r.Json.homes[0].private | Should -BeTrue
  }

  It 'fails when the engine does not answer (negative control)' {
    (Read-Homes @{ down = $true }).Exit | Should -Be 91
  }
}

Describe 'The wake-up time (SEAT-053, SEAT-055)' {

  It 'says <Want> for <Label>' -ForEach @(
    @{ Label = 'a time that has passed'; At = '2026-12-25T05:59:59Z'; Want = 'due' }
    @{ Label = 'this very second'; At = '2026-12-25T06:00:00Z'; Want = 'due' }
    @{ Label = 'a time still to come'; At = '2026-12-25T06:00:01Z'; Want = 'later' }
    @{ Label = 'no time'; At = $null; Want = 'none' }
    @{ Label = 'words'; At = 'soon'; Want = 'unreadable' }
    @{ Label = 'an impossible date'; At = '2026-13-45T06:00:00Z'; Want = 'unreadable' }
    @{ Label = 'a number'; At = 1798178400; Want = 'unreadable' }
    @{ Label = 'an empty text'; At = ''; Want = 'unreadable' }
  ) {
    $loop = New-Loop @{ wake_at = $At }
    $r = Invoke-Tool 'seats.ps1' $loop @{ Wake = $true; Cursor = $loop.Cursor; Now = $now }
    $r.Exit | Should -Be 0 -Because $r.Said
    $r.Json.wake | Should -BeExactly $Want
    Get-Calls $loop | Should -BeNullOrEmpty -Because 'the check starts no container'
  }

  It 'says none for a cursor from before the field, and fails for one it cannot read' {
    $loop = New-Loop
    $c = [System.IO.File]::ReadAllText($loop.Cursor) | ConvertFrom-Json -AsHashtable
    $c.Remove('wake_at')
    [System.IO.File]::WriteAllText($loop.Cursor, (ConvertTo-Json -InputObject $c -Depth 10))
    (Invoke-Tool 'seats.ps1' $loop @{ Wake = $true; Cursor = $loop.Cursor; Now = $now }).Json.wake | Should -BeExactly 'none'
    [System.IO.File]::WriteAllText($loop.Cursor, '{ "wake_at": ')
    (Invoke-Tool 'seats.ps1' $loop @{ Wake = $true; Cursor = $loop.Cursor; Now = $now }).Exit | Should -Be 90
  }

  It 'is read by the gatekeeper after job_id and before the queue may skip' {
    $g = [System.IO.File]::ReadAllText((Join-Path $root 'prompts/gatekeeper.prompt.md'))
    $job = $g.IndexOf('`job_id` is not null  ->  FIRE')
    $wake = $g.IndexOf('wake_at has passed or cannot be read')
    $queue = $g.IndexOf('NOTHING IS DISPATCHABLE  ->  DO NOT FIRE')
    $job | Should -BeGreaterThan 0
    $wake | Should -BeGreaterThan $job
    $queue | Should -BeGreaterThan $wake
  }
}

Describe 'Failover in the protocol (SEAT-046, SEAT-050)' {

  BeforeAll {
    $tick = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/pm-tick.md')).Replace("`r`n", "`n")
    $step = [regex]::Match($tick, '(?ms)^3h\. .*?(?=^---$)').Value
  }

  It 'saves the work, then writes the cursor, then asks about a hold, then takes the next seat' {
    $at = 0
    foreach ($w in '-Checkpoint', 'state: seat-wait', '`merge_hold` is active', '`transient`', 'go to 8a, in this same tick') {
      $next = $step.IndexOf($w, $at)
      $next | Should -BeGreaterThan $at -Because $w
      $at = $next
    }
    $step | Should -Match '`attempt` does\s+not change'
  }

  It 'delays the hand-over under a hold, at 8a and again at the last re-read' {
    [regex]::Match($tick, '(?ms)^8a\. .*?(?=^8a'')').Value | Should -Match 'While\s+`merge_hold` is active, go to step 9'
    [regex]::Match($tick, '(?ms)^8e\. .*?(?=^8f)').Value | Should -Match 'aborts also when\s+`merge_hold` is active'
  }

  It 'accepts a waiting cursor with its packet, and one without' {
    foreach ($edit in @{}, @{ current_packet = $null; current_seat = $null; runs = @(); wake_at = $null }) {
      $loop = New-Waiting @('quota') $true
      $c = [System.IO.File]::ReadAllText($loop.Cursor) | ConvertFrom-Json -AsHashtable
      foreach ($k in $edit.Keys) { $c[$k] = $edit[$k] }
      Test-Json -Json (ConvertTo-Json -InputObject $c -Depth 10) -SchemaFile $cursorSchema | Should -BeTrue
      $c.state = 'seat-waiting'
      Test-Json -Json (ConvertTo-Json -InputObject $c -Depth 10) -SchemaFile $cursorSchema -ErrorAction SilentlyContinue | Should -BeFalse
    }
  }
}

Describe 'The probe (SEAT-052, SEAT-103)' {

  BeforeAll {
    function Invoke-Probe([string] $SeatId, [string] $Reading, $Status = $null, [string] $Refuse = '') {
      $seats = [ordered]@{}
      if ($Status) { $seats[$SeatId] = $Status }
      $loop = New-Idle @{ seats = $seats }
      return Invoke-Tool 'seats.ps1' $loop @{ Probe = $true; Seat = $SeatId; Cursor = $loop.Cursor; Now = $now } $Reading $Refuse
    }
    function New-Reading([hashtable] $Edit = @{}, [string] $Version = '0.180.0') {
      $r = @{ at = '2026-12-25T05:59:58Z'; version = $Version; login = 'ok'; answered = $true; allowed = $true; windows = @(@{ name = 'weekly'; used_percent = 12; resets_at = '2026-12-31T00:00:00Z' }) }
      foreach ($k in $Edit.Keys) { $r[$k] = $Edit[$k] }
      return ConvertTo-Json -InputObject $r -Depth 6 -Compress
    }
  }

  It '<Label>: <Want>, dispatch <Dispatch>' -ForEach @(
    @{ Label = 'a cooling Codex seat that is allowed again'; Id = 'codex-a'; Was = 'cooling'; Edit = @{}; Want = 'ready'; Dispatch = $true; Until = $null }
    @{ Label = 'a cooling Codex seat that is refused'; Id = 'codex-a'; Was = 'cooling'; Edit = @{ allowed = $false }; Want = 'cooling'; Dispatch = $false; Until = '2026-12-25T07:00:00Z' }
    @{ Label = 'a cooling Codex seat with no clear answer'; Id = 'codex-a'; Was = 'cooling'; Edit = @{ allowed = $null }; Want = 'cooling'; Dispatch = $false; Until = '2026-12-25T07:00:00Z' }
    @{ Label = 'a cooling Codex seat that cannot be asked'; Id = 'codex-a'; Was = 'cooling'; Edit = @{ answered = $false; allowed = $null; windows = @(); login = 'unknown' }; Want = 'cooling'; Dispatch = $false; Until = '2026-12-25T07:00:00Z' }
    @{ Label = 'a ready Codex seat that cannot be asked'; Id = 'codex-a'; Was = ''; Edit = @{ answered = $false; allowed = $null; windows = @(); login = 'unknown' }; Want = 'ready'; Dispatch = $true; Until = $null }
    @{ Label = 'a logged-out Codex seat'; Id = 'codex-a'; Was = ''; Edit = @{ login = 'refused'; answered = $false }; Want = 'disabled'; Dispatch = $false; Until = $null }
    @{ Label = 'a logged-out Gemini seat (SEAT-103)'; Id = 'gemini-a'; Was = ''; Edit = @{ login = 'refused'; answered = $false }; Want = 'disabled'; Dispatch = $false; Until = $null }
    @{ Label = 'a Gemini seat whose login cannot be checked'; Id = 'gemini-a'; Was = ''; Edit = @{ login = 'unknown'; answered = $false }; Want = 'cooling'; Dispatch = $false; Until = '2026-12-25T07:00:00Z' }
    @{ Label = 'a Gemini seat with an empty bucket'; Id = 'gemini-a'; Was = ''; Edit = @{ windows = @(@{ name = '5h'; used_percent = 100; resets_at = '2026-12-25T09:00:00Z' }) }; Want = 'cooling'; Dispatch = $false; Until = '2026-12-25T09:00:00Z' }
    @{ Label = 'a cooling Gemini seat with room again'; Id = 'gemini-a'; Was = 'cooling'; Edit = @{}; Want = 'ready'; Dispatch = $true; Until = $null }
  ) {
    $version = if ($Id -ceq 'gemini-a') { '1.6.4' } else { '0.180.0' }
    $status = if ($Was) { New-Cooling '2026-12-25T05:00:00Z' } else { $null }
    $r = Invoke-Probe $Id (New-Reading $Edit $version) $status
    $r.Exit | Should -Be 0 -Because $r.Said
    $r.Json.seat_status.status | Should -BeExactly $Want
    $r.Json.dispatch | Should -Be $Dispatch
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -Be $Until
    Test-SeatStatus $r.Json.seat_status $Id | Should -BeTrue
  }

  It 'asked before the reset, <Label>: <Want> until <Until> (SEAT-054)' -ForEach @(
    @{ Label = 'a seat that is allowed again'; Id = 'codex-a'; Edit = @{}; Want = 'ready'; Until = $null }
    @{ Label = 'a seat that is still refused'; Id = 'codex-a'; Edit = @{ allowed = $false }; Want = 'cooling'; Until = '2026-12-28T00:00:00Z' }
    @{ Label = 'a seat that gives no answer'; Id = 'codex-a'; Edit = @{ answered = $false; allowed = $null; windows = @(); login = 'unknown' }; Want = 'cooling'; Until = '2026-12-28T00:00:00Z' }
    @{ Label = 'a seat that would now spend credits (SEAT-016)'; Id = 'codex-a'; Edit = @{ windows = @(@{ name = 'weekly'; used_percent = 100; resets_at = '2026-12-29T00:00:00Z' }) }; Want = 'cooling'; Until = '2026-12-29T00:00:00Z' }
    @{ Label = 'a Gemini seat whose reset moved closer'; Id = 'gemini-a'; Edit = @{ windows = @(@{ name = '5h'; used_percent = 100; resets_at = '2026-12-25T09:00:00Z' }) }; Want = 'cooling'; Until = '2026-12-25T09:00:00Z' }
  ) {
    $version = if ($Id -ceq 'gemini-a') { '1.6.4' } else { '0.180.0' }
    $r = Invoke-Probe $Id (New-Reading $Edit $version) (New-Cooling '2026-12-28T00:00:00Z')
    $r.Exit | Should -Be 0 -Because $r.Said
    $r.Json.seat_status.status | Should -BeExactly $Want
    $r.Json.dispatch | Should -Be ($Want -ceq 'ready')
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -Be $Until
    Test-SeatStatus $r.Json.seat_status $Id | Should -BeTrue
  }

  It 'leaves a seat alone for the whole of its one-hour wait' {
    $wait = New-Cooling '2026-12-25T06:30:00Z'
    $wait.cooldown_source = 'retry'
    $r = Invoke-Probe 'codex-a' (New-Reading) $wait
    "$($r.Json.result) $($r.Json.dispatch) $($r.Json.seat_status.status)" | Should -BeExactly 'waiting False cooling'
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-25T06:30:00Z'
  }

  It 'does not dispatch a CLI that is not at its pin, and does not blame the seat (SEAT-033)' {
    $r = Invoke-Probe 'codex-a' (New-Reading @{} '0.181.0')
    $r.Json.result | Should -BeExactly 'version'
    $r.Json.dispatch | Should -BeFalse
    $r.Json.seat_status.status | Should -BeExactly 'ready'
  }

  It 'refuses while the seat lock is held (SEAT-013)' {
    $r = Invoke-Probe 'codex-a' (New-Reading) $null 'seat codex-a is in use by container gal-seat-codex-a-lock (SEAT-013)'
    $r.Exit | Should -Be 90
    $r.Said | Should -Match 'SEAT-013'
  }

  It 'never brings back a disabled seat, which the operator clears' {
    (Invoke-Probe 'codex-a' (New-Reading) $disabled).Exit | Should -Be 90
  }
}

Describe 'The job record (SEAT-030)' {

  It 'keeps both streams and the exit code, and never starts one run twice' {
    $loop = New-Idle
    $dir = Join-Path $loop.Path 'ops/pm/packets'
    $null = New-Item -ItemType Directory -Force -Path $dir
    [System.IO.File]::WriteAllText((Join-Path $dir 'PKT-001.md'), "# PKT-001`n`n**Plan unit:** none`n**Closes unit:** none`n**Setting:** normal`n**Grant:** none`n")
    [System.IO.File]::WriteAllText((Join-Path $loop.Path 'ops/pm/agent-dispatch.md'), "## The prompt`n`n> Do it.`n")
    & git -C $loop.Path add -A 2>$null
    & git -C $loop.Path -c user.name=Kit -c user.email=kit-test@example.invalid commit -q -m packet 2>$null
    $tip = & git -C $loop.Path rev-parse HEAD
    $p = @{ Action = 'Run'; Packet = 'PKT-001'; Seat = 'codex-a'; DispatchTip = $tip; RunNumber = 2 }
    $r = Invoke-Tool 'seat-dispatch.ps1' $loop $p
    $r.Exit | Should -Be 3 -Because "$($r.Out) $($r.Said)"
    $r.Out | Should -Match 'first line'
    $jobs = Join-Path $loop.Path '.git/gal/jobs/PKT-001/2'
    [System.IO.File]::ReadAllText((Join-Path $jobs 'stdout.log')) | Should -BeExactly "first line`nlast line`n"
    [System.IO.File]::ReadAllText((Join-Path $jobs 'stderr.log')) | Should -Match 'a fault line'
    $job = [System.IO.File]::ReadAllText((Join-Path $jobs 'job.json')) | ConvertFrom-Json
    "$($job.packet) $($job.run) $($job.seat) $($job.setting) $($job.dispatch_tip)" | Should -BeExactly "PKT-001 2 codex-a normal $tip"
    ([System.IO.File]::ReadAllText((Join-Path $jobs 'result.json')) | ConvertFrom-Json).exit_code | Should -Be 3
    $again = Invoke-Tool 'seat-dispatch.ps1' $loop $p
    $again.Exit | Should -Be 90
    $again.Said | Should -Match 'not started twice'
    ([regex]::Matches((Get-Calls $loop), '(?m)^Run ')).Count | Should -Be 1
  }
}

Describe 'Checkpoints (SEAT-040, SEAT-042)' {

  BeforeAll {
    $text = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/seat-container.template.ps1')).Replace("`r`n", "`n")
    $body = [regex]::Match($text, "(?s)\`$CheckpointScript = @'\n(.*?)\n'@").Groups[1].Value
    $body | Should -Not -BeNullOrEmpty
    $file = Join-Path $TestDrive 'checkpoint.sh'
    [System.IO.File]::WriteAllText($file, $body + "`n")
    $shell = $file.Replace('\', '/')
    # git runs an alias in its own shell, which every platform's git brings.
    function Save-Work([string] $Repo, [string] $Ref) {
      $out = @(& git -C $Repo -c "alias.save=!sh '$shell'" save $Repo.Replace('\', '/') main $Ref 2>$null)
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $out }
    }
    function New-Work {
      $repo = Join-Path $TestDrive ('w-' + [guid]::NewGuid().ToString('N'))
      $null = New-Item -ItemType Directory -Path $repo
      & git -C $repo init -q -b main 2>$null
      & git -C $repo config core.autocrlf false
      foreach ($f in 'modified', 'deleted', 'staged', 'same') { [System.IO.File]::WriteAllText((Join-Path $repo $f), "old $f`n") }
      & git -C $repo add -A 2>$null
      & git -C $repo -c user.name=Kit -c user.email=kit-test@example.invalid commit -q -m init 2>$null
      return $repo
    }
  }

  It 'hold modified, staged, untracked and deleted files, and change nothing else' {
    $repo = New-Work
    [System.IO.File]::WriteAllText((Join-Path $repo 'modified'), "new modified`n")
    [System.IO.File]::WriteAllText((Join-Path $repo 'staged'), "new staged`n")
    & git -C $repo add staged
    [System.IO.File]::WriteAllText((Join-Path $repo 'untracked file'), "new untracked`n")
    Remove-Item (Join-Path $repo 'deleted')
    $before = @(& git -C $repo status --porcelain=v2 --branch) -join "`n"
    $index = (Get-FileHash (Join-Path $repo '.git/index')).Hash
    $ref = 'refs/gal/checkpoint/PKT-001/1'
    $r = Save-Work $repo $ref
    $r.Exit | Should -Be 0
    $r.Out[-1] | Should -Match '^[0-9a-f]{40}$'
    & git -C $repo rev-parse $ref | Should -BeExactly $r.Out[-1]
    & git -C $repo rev-parse "$ref^" | Should -BeExactly (& git -C $repo rev-parse main)
    @(& git -C $repo ls-tree -r --name-only $ref) -join '|' | Should -BeExactly 'modified|same|staged|untracked file'
    foreach ($f in 'modified', 'staged', 'untracked') { & git -C $repo show "${ref}:$(if ($f -ceq 'untracked') { 'untracked file' } else { $f })" | Should -BeExactly "new $f" }
    (Get-FileHash (Join-Path $repo '.git/index')).Hash | Should -BeExactly $index
    @(& git -C $repo status --porcelain=v2 --branch) -join "`n" | Should -BeExactly $before
    # The first save of a run stands.
    [System.IO.File]::WriteAllText((Join-Path $repo 'modified'), "later`n")
    (Save-Work $repo $ref).Out[-1] | Should -BeExactly $r.Out[-1]
  }

  It 'save nothing when nothing is unfinished' {
    $repo = New-Work
    (Save-Work $repo 'refs/gal/checkpoint/PKT-001/1').Out[-1] | Should -BeExactly 'clean'
    @(& git -C $repo for-each-ref refs/gal).Count | Should -Be 0
  }

  It 'never reach the remote with a publish, nor this repository with a returned bundle (SEAT-042)' {
    $repo = New-Work
    [System.IO.File]::WriteAllText((Join-Path $repo 'modified'), "half`n")
    $ref = 'refs/gal/checkpoint/PKT-001/1'
    (Save-Work $repo $ref).Exit | Should -Be 0
    $remote = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N'))
    & git init -q --bare $remote 2>$null
    & git -C $repo push -q $remote refs/heads/main:refs/heads/main 2>$null
    @(& git ls-remote $remote | ForEach-Object { ($_ -split "`t")[1] } | Where-Object { $_ -cne 'HEAD' }) -join '|' | Should -BeExactly 'refs/heads/main'
    # Return bundles the packet branch by name and nothing else.
    $text | Should -Match ([regex]::Escape("Export-Bundle `$workVolume `$path @(""^`$DispatchTip"", ""refs/heads/`$Branch"")"))
  }
}

Describe 'Taking up a packet again (SEAT-041, SEAT-047)' {

  BeforeAll {
    $text = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/seat-container.template.ps1')).Replace("`r`n", "`n")
    $sh = @{}
    foreach ($n in 'Clone', 'Checkpoint') {
      $body = [regex]::Match($text, "(?s)\`$${n}Script = @'\n(.*?)\n'@").Groups[1].Value
      $body | Should -Not -BeNullOrEmpty
      [System.IO.File]::WriteAllText((Join-Path $TestDrive "again-$n.sh"), $body + "`n")
      $sh[$n] = (Join-Path $TestDrive "again-$n.sh").Replace('\', '/')
    }
    $ref = 'refs/gal/checkpoint/PKT-001/1'
    function Invoke-Sh([string] $Name, [string] $At, [string[]] $Rest) {
      $out = @(& git -C $At -c core.autocrlf=false -c "alias.job=!sh '$($sh[$Name])'" job @Rest 2>$null)
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $out }
    }
    function Get-Files([string] $Repo) {
      return @(Get-ChildItem -LiteralPath $Repo -Recurse -File | Sort-Object -Property FullName | ForEach-Object { "$([System.IO.Path]::GetRelativePath($Repo, $_.FullName).Replace('\', '/')) $((Get-FileHash $_.FullName).Hash)" }) -join "`n"
    }
    # A source repository, a first volume with unfinished work, and its bundle.
    function New-Packet {
      $base = Join-Path $TestDrive ('p-' + [guid]::NewGuid().ToString('N'))
      $src = Join-Path $base 'src'
      $null = New-Item -ItemType Directory -Path $src, (Join-Path $base 'one'), (Join-Path $base 'two')
      & git -C $src init -q -b main 2>$null
      & git -C $src config core.autocrlf false
      foreach ($f in 'modified', 'deleted', 'same') { [System.IO.File]::WriteAllText((Join-Path $src $f), "old $f`n") }
      & git -C $src add -A 2>$null
      & git -C $src -c user.name=Kit -c user.email=kit-test@example.invalid commit -q -m init 2>$null
      & git -C $src branch agent/PKT-001
      $p = [pscustomobject]@{ Src = $src.Replace('\', '/'); One = (Join-Path $base 'one').Replace('\', '/'); Two = (Join-Path $base 'two').Replace('\', '/'); Bundle = (Join-Path $base 'one.bundle').Replace('\', '/'); Tip = (& git -C $src rev-parse main) }
      (Invoke-Sh 'Clone' $src @($p.Src, $p.One, 'agent/PKT-001', $p.Tip, '', '', '')).Out[-1] | Should -BeExactly 'cloned'
      [System.IO.File]::WriteAllText((Join-Path $p.One 'modified'), "new modified`n")
      $null = New-Item -ItemType Directory -Path (Join-Path $p.One 'sub')
      [System.IO.File]::WriteAllText((Join-Path $p.One 'sub/untracked file'), "new`n")
      Remove-Item -LiteralPath (Join-Path $p.One 'deleted')
      return $p
    }
  }

  It 'finds the unfinished files in place while the volume is there' {
    $p = New-Packet
    $files = Get-Files $p.One
    (Invoke-Sh 'Checkpoint' $p.One @($p.One, 'agent/PKT-001', $ref)).Exit | Should -Be 0
    $r = Invoke-Sh 'Clone' $p.Src @($p.Src, $p.One, 'agent/PKT-001', $p.Tip, '', $ref, 'no-such-bundle')
    "$($r.Exit) $($r.Out -join ' ')" | Should -BeExactly '0 existing'
    Get-Files $p.One | Should -BeExactly $files
  }

  It 'lays the same files out again from the branch and the checkpoint when the volume is gone' {
    $p = New-Packet
    (Invoke-Sh 'Checkpoint' $p.One @($p.One, 'agent/PKT-001', $ref)).Exit | Should -Be 0
    & git -C $p.One bundle create -q $p.Bundle "^$ref^" $ref 2>$null
    $r = Invoke-Sh 'Clone' $p.Src @($p.Src, $p.Two, 'agent/PKT-001', $p.Tip, '', $ref, $p.Bundle)
    "$($r.Exit) $($r.Out[-1])" | Should -BeExactly '0 restored'
    Get-Files $p.Two | Should -BeExactly (Get-Files $p.One)
    # Unfinished again, and not committed: the branch is where it was.
    & git -C $p.Two rev-parse HEAD | Should -BeExactly $p.Tip
    @(& git -C $p.Two status --porcelain) -join '|' | Should -BeExactly ' D deleted| M modified|?? sub/'
    @(& git -C $p.Two for-each-ref --format='%(refname)' refs/gal) -join '|' | Should -BeExactly $ref
    (Invoke-Sh 'Clone' $p.Src @($p.Src, $p.Two, 'agent/PKT-001', $p.Tip, '', $ref, $p.Bundle)).Out[-1] | Should -BeExactly 'existing'
  }

  It 'finishes a restore that was interrupted' {
    $p = New-Packet
    (Invoke-Sh 'Checkpoint' $p.One @($p.One, 'agent/PKT-001', $ref)).Exit | Should -Be 0
    & git -C $p.One bundle create -q $p.Bundle "^$ref^" $ref 2>$null
    (Invoke-Sh 'Clone' $p.Src @($p.Src, $p.Two, 'agent/PKT-001', $p.Tip, '', '', '')).Out[-1] | Should -BeExactly 'cloned'
    [System.IO.File]::WriteAllText((Join-Path $p.Two 'modified'), "torn`n")
    (Invoke-Sh 'Clone' $p.Src @($p.Src, $p.Two, 'agent/PKT-001', $p.Tip, '', $ref, $p.Bundle)).Out[-1] | Should -BeExactly 'restored'
    Get-Files $p.Two | Should -BeExactly (Get-Files $p.One)
  }

  It 'says so when both the volume and the bundle are gone (negative control)' {
    $p = New-Packet
    (Invoke-Sh 'Clone' $p.Src @($p.Src, $p.Two, 'agent/PKT-001', $p.Tip, '', $ref, 'no-such-bundle')).Exit | Should -Be 4
  }

  It 'removes a stale index.lock, that one file, and reports it (SEAT-047)' {
    $p = New-Packet
    foreach ($f in 'index.lock', 'other.lock') { [System.IO.File]::WriteAllText((Join-Path $p.One ".git/$f"), '') }
    $r = Invoke-Sh 'Clone' $p.Src @($p.Src, $p.One, 'agent/PKT-001', $p.Tip, '', '', '')
    $r.Out -join ' ' | Should -BeExactly 'unlocked existing'
    Test-Path -LiteralPath (Join-Path $p.One '.git/index.lock') | Should -BeFalse
    Test-Path -LiteralPath (Join-Path $p.One '.git/other.lock') | Should -BeTrue
    # Never while a job may still hold it.
    $text | Should -Match "(?s)if \(\`$VolumeKind -ceq 'work'\) \{\s+Assert-Free \`$Volume.*?'volume', 'create'"
  }

  It 'gives a gate the integration branch beside the packet branch (SEAT-096)' {
    $p = New-Packet
    (Invoke-Sh 'Clone' $p.Src @($p.Src, $p.Two, 'agent/PKT-001', $p.Tip, 'main', '', '')).Out[-1] | Should -BeExactly 'cloned'
    @(& git -C $p.Two for-each-ref --format='%(refname)' refs/heads) -join '|' | Should -BeExactly 'refs/heads/agent/PKT-001|refs/heads/main'
    $text | Should -Match "if \(\`$VolumeKind -ceq 'gate'\) \{ \`$MainBranch \}"
  }
}

Describe 'The classifier on misread quota shapes (harness F4, family CLS)' {

  BeforeAll {
    # The recorded quota reading with its windows rewritten, so every quota
    # shape the vendor can hand back is tried against the same recorded job.
    function Edit-Reading($Job, [scriptblock] $Change) {
      $r = Get-Reading $Job '' | ConvertFrom-Json -AsHashtable
      & $Change $r
      return (ConvertTo-Json -InputObject $r -Depth 6 -Compress)
    }
  }

  It 'CLS-010: a window at 99.6 percent is quota, not billing, and cools to its reset' {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $r = Invoke-Classify $job (Edit-Reading $job { param($x) $x.windows[0].used_percent = 99.6 })
    $r.Exit | Should -Be 0 -Because $r.Said
    $r.Json.outcome | Should -BeExactly 'quota' -Because 'a vendor refusal at 99.6 percent is a quota, not a payment problem'
    $r.Json.seat_status.status | Should -BeExactly 'cooling'
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-29T20:52:22Z'
  }

  It 'CLS-011: a full window with no reset time is quota, cooling for the fallback window' {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $r = Invoke-Classify $job (Edit-Reading $job { param($x) $x.windows[0].resets_at = $null })
    $r.Json.outcome | Should -BeExactly 'quota' -Because $r.Out
    $r.Json.seat_status.status | Should -BeExactly 'cooling'
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-25T11:00:00Z'
  }

  It 'CLS-012: a full window whose reset already passed is quota, cooling for the fallback window' {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $r = Invoke-Classify $job (Edit-Reading $job { param($x) $x.windows[0].resets_at = '2026-12-25T05:00:00Z' })
    $r.Json.outcome | Should -BeExactly 'quota' -Because $r.Out
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-25T11:00:00Z'
  }

  It 'CLS-013: a reset far in the future cools only to the ceiling, never for years' {
    $job = New-Job 'codex-a' 'codex' 'quota-weekly'
    $r = Invoke-Classify $job (Edit-Reading $job { param($x) $x.windows[0].resets_at = '2099-01-01T00:00:00Z' })
    $r.Json.outcome | Should -BeExactly 'quota' -Because $r.Out
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2027-01-02T06:00:00Z'
  }

  It 'CLS-014: an empty reading falls back to the stored usage before calling anything billing' {
    $seats = [ordered]@{ 'codex-a' = (New-Used 99.8 '2026-12-26T00:00:00Z') }
    $job = New-Job 'codex-a' 'codex' 'billing-quota-code' @() {} $seats
    $r = Invoke-Classify $job (Get-Reading $job '')
    $r.Json.outcome | Should -BeExactly 'quota' -Because 'the stored usage shows a near-full window, so the refusal is quota'
    $r.Json.seat_status.status | Should -BeExactly 'cooling'
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-26T00:00:00Z'
  }

  It 'CLS-015 (negative control): no window evidence anywhere still reads as billing and disables' {
    $job = New-Job 'codex-a' 'codex' 'billing-credits'
    $r = Invoke-Classify $job (Get-Reading $job '')
    $r.Json.outcome | Should -BeExactly 'billing'
    $r.Json.seat_status.status | Should -BeExactly 'disabled'
  }

  It 'CLS-016: a Gemini RESOURCE_EXHAUSTED with open windows cools for the fallback window instead of retrying (F4)' {
    $job = New-Job 'gemini-a' 'antigravity' 'exhausted'
    $r = Invoke-Classify $job (Get-Reading $job 'open')
    $r.Json.outcome | Should -BeExactly 'quota' -Because 'RESOURCE_EXHAUSTED is the vendor saying quota, not a blip to retry'
    $r.Json.seat_status.status | Should -BeExactly 'cooling'
    ConvertTo-Stamp $r.Json.seat_status.cooldown_until | Should -BeExactly '2026-12-25T11:00:00Z'
    Test-SeatStatus $r.Json.seat_status 'gemini-a' | Should -BeTrue
  }
}
