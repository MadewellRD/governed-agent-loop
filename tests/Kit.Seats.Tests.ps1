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
    @{ ProfileName = 'antigravity'; Case = 'exhausted'; Outcome = 'transient'; Status = 'ready'; Reading = 'open' }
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
param($Action, $Image, $Project, $Packet, $Seat, $SeatProfile, $Command, $TimeoutSeconds, $ContainerDir, $Branch, $RunNumber, $Memory, $Pids, $Cpus)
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
      return Invoke-Tool 'seats.ps1' $Loop (@{ Select = $true; Cursor = $Loop.Cursor; Now = $now } + $More)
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
    [System.IO.File]::WriteAllText((Join-Path $dir 'PKT-001.md'), "# PKT-001`n`n**Setting:** normal`n**Grant:** none`n")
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
    "$($job.packet) $($job.run) $($job.seat) $($job.dispatch_tip)" | Should -BeExactly "PKT-001 2 codex-a $tip"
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
    $text | Should -Match ([regex]::Escape("'bundle', 'create', '-', ""^`$DispatchTip"", ""refs/heads/`$Branch"")"))
  }
}
