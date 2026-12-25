# The status plane on a scratch repository: merges come from supervisor gate
# receipts on main and never from commit subjects, the quiet streak comes from
# the GAL-D41 cursor grammar, parked and cut units roll up and validate, a bad
# window start fails before anything is written, plan unit status is derived
# from receipts and the cursor without writing the plan (GAL-D44), each coding
# seat shows its status, reset time and dated usage (SEAT-063), and the page
# carries no reference project's text.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $manifest = [System.IO.File]::ReadAllText((Join-Path $root 'kit-manifest.json')) | ConvertFrom-Json
  $gitId = @('-c', 'user.name=Kit Test', '-c', 'user.email=kit-test@example.invalid')
  $now = [DateTimeOffset]::UtcNow
  $base = $now.AddDays(-2)
  $windowStart = $now.AddDays(-10).ToString('yyyy-MM-dd')

  function Tok([string] $Name) { return ('{' + '{') + $Name + ('}' + '}') }
  # ConvertFrom-Json turns ISO strings into dates; compare in the snapshot's own form.
  function AsZ($v) { if ($v -is [DateTime]) { return $v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } return [string]$v }

  # The status files with every swap-point token resolved, as the setup skill's
  # step 2 leaves them. An unknown token fails the copy.
  function New-ResolvedStatusKit([string] $Window = $windowStart) {
    $map = @{
      'PROJECT_NAME' = 'Demo'; 'SP:1:LOOP_HOME' = 'ops/pm'; 'SP:1:CURSOR_BRANCH' = 'ops/pm-loop'
      'SP:3:RECEIPTS_DIR' = 'docs/gate-receipts'; 'SP:8:LEDGER_PATH' = 'docs/DECISIONS.md'
      'SP:8:DEC_QUEUE_PATH' = 'ops/pm/DEC-PENDING.md'; 'THROUGHPUT_WINDOW_START' = $Window; 'LAST_DEPLOY_COMMIT' = 'none'
    }
    $kit = Join-Path $TestDrive ('kit-' + [guid]::NewGuid().ToString('N'))
    foreach ($f in @('scripts/status-snapshot.template.ps1', 'scripts/status-validate.template.ps1', 'protocol/status-snapshot.schema.json', 'status/build-status.template.html')) {
      $dst = Join-Path $kit $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst)
      $text = [System.IO.File]::ReadAllText((Join-Path $root $f))
      $text = [regex]::Replace($text, '\{\{([A-Z_:0-9]+)\}\}', {
          param($m)
          $k = $m.Groups[1].Value
          if (-not $map.ContainsKey($k)) { throw "unmapped token $k in $f" }
          $map[$k]
        })
      [System.IO.File]::WriteAllText($dst, $text)
    }
    return $kit
  }

  function Write-Json([string] $Repo, [string] $Rel, $Object) {
    $p = Join-Path $Repo $Rel
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p)
    [System.IO.File]::WriteAllText($p, ($Object | ConvertTo-Json -Depth 8))
  }
  function Write-Text([string] $Repo, [string] $Rel, [string] $Text) {
    $p = Join-Path $Repo $Rel
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p)
    [System.IO.File]::WriteAllText($p, $Text)
  }
  # Commit everything at a fixed time; returns the full sha.
  function Save-Commit([string] $Repo, [string] $Subject, [DateTimeOffset] $At) {
    $stamp = '@' + $At.ToUnixTimeSeconds() + ' +0000'
    $env:GIT_AUTHOR_DATE = $stamp; $env:GIT_COMMITTER_DATE = $stamp
    try {
      & git -C $Repo add -A 2>$null
      & git -C $Repo @gitId commit -q --allow-empty -m $Subject 2>$null
    } finally { Remove-Item Env:GIT_AUTHOR_DATE, Env:GIT_COMMITTER_DATE -ErrorAction SilentlyContinue }
    return (& git -C $Repo rev-parse HEAD)
  }
  function New-GateReceipt([string] $Id, $Packet, [string] $Role, [bool] $Passed, [DateTimeOffset] $At, $Unit = $null, $Closes = $null) {
    return [ordered]@{
      schema = 'gal-gate-receipt-v2'; receipt_id = $Id; packet = $Packet; unit = $Unit; closes_unit = $Closes
      timestamp_utc = $At.ToString('yyyy-MM-ddTHH:mm:ssZ')
      head_commit_at_gen = ('a' * 40); bound_tree_hash = ($Id + ('0' * 52)); binds_commit = $null; working_tree_dirty = $false
      steps = @([ordered]@{ name = 'test'; blocking = $true; passed = $Passed })
      gating_steps_failed = $(if ($Passed) { 0 } else { 1 }); all_passed = $Passed
      generated_by = [ordered]@{ role = $Role; identity = 'kit-test' }
    }
  }

  # A repository with two packets merged under supervisor receipts, one halted
  # packet whose only passing receipt is the agent's own, one failed supervisor
  # gate, one carriage, and a cursor branch under the GAL-D41 grammar. With
  # -Subject, every commit on main carries that one subject.
  function New-StatusRepo([string] $Subject) {
    $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $repo
    & git -C $repo init -q -b main 2>$null
    $s = { param($d) if ($Subject) { $Subject } else { $d } }
    $plan = [ordered]@{
      schema = 'gal-plan-v1'; generated_at = $base.ToString('yyyy-MM-ddTHH:mm:ssZ'); generated_from = [ordered]@{ main = ('b' * 40) }
      plan_of_record = [ordered]@{ name = 'Demo plan'; started = '2026-01-01'; original_end = $now.AddDays(30).ToString('yyyy-MM-dd'); rule = 'r'; rebaseline = $null; phases = @('P1') }
      assumptions = [ordered]@{ packets_per_unit_default = 2; packets_per_unit_band = @(1, 3) }
      lanes = @([ordered]@{ id = 'L1'; name = 'Lane one' })
      units = @(
        [ordered]@{ id = 'U1'; title = 'done unit'; lane = 'L1'; phase = 'P1'; status = 'done'; source = 's' }
        [ordered]@{ id = 'U2'; title = 'planned unit'; lane = 'L1'; phase = 'P1'; status = 'planned'; source = 's' }
        [ordered]@{ id = 'U3'; title = 'parked unit'; lane = 'L1'; phase = 'P1'; status = 'parked'; source = 's' }
        [ordered]@{ id = 'U4'; title = 'cut unit'; lane = 'L1'; phase = 'P1'; status = 'cut'; source = 's' }
      )
      invariants = @([ordered]@{ id = 'I1'; name = 'one in flight'; status = 'enforced'; evidence = 'gate'; asserted = '2026-12-01' })
    }
    Write-Json $repo 'ops/pm/plan.json' $plan
    Write-Text $repo 'docs/DECISIONS.md' "# Ledger`n`n### GAL-D01: kit entry`n`n### DEMO-1: answers DEC-2`n"
    Write-Text $repo 'ops/pm/DEC-PENDING.md' "# Queue`n`n## DEC-1: open question, found 2026-12-01`n`n## DEC-2: answered in the ledger`n`n## DEC-3: CLOSED in the title but not in the ledger`n"
    $null = Save-Commit $repo (& $s 'plan and ledger') $base

    $out = [ordered]@{}
    $t = $base.AddHours(1)
    foreach ($n in @('001', '002')) {
      $pkt = "PKT-$n"
      Write-Text $repo "src/$n.txt" $n
      $null = Save-Commit $repo (& $s "$pkt code") $t
      Write-Json $repo "docs/gate-receipts/$pkt.agent.json" ([ordered]@{ status = 'complete'; branch = "pkt/$n"; gate_receipt = "agent$n"; summary = "did $n" })
      $agentAt = $t.AddMinutes(10)
      $null = Save-Commit $repo (& $s "$pkt agent receipt") $agentAt
      $mergeAt = $t.AddMinutes(70)
      Write-Json $repo "docs/gate-receipts/c0ffee000$n.json" (New-GateReceipt "c0ffee000$n" $pkt 'supervisor' $true $mergeAt)
      $sha = Save-Commit $repo (& $s "$pkt supervisor receipt") $mergeAt
      $out[$pkt] = [pscustomobject]@{ Sha = $sha; At = $mergeAt.ToString('yyyy-MM-ddTHH:mm:ssZ'); Turnaround = 60 }
      $t = $t.AddHours(5)
    }
    Write-Json $repo 'docs/gate-receipts/PKT-003.agent.json' ([ordered]@{ status = 'halted'; branch = 'pkt/003'; gate_receipt = 'agent003' })
    Write-Json $repo 'docs/gate-receipts/a9e000000003.json' (New-GateReceipt 'a9e000000003' 'PKT-003' 'agent' $true $t)
    Write-Json $repo 'docs/gate-receipts/fa1100000003.json' (New-GateReceipt 'fa1100000003' 'PKT-003' 'supervisor' $false $t)
    $null = Save-Commit $repo (& $s 'PKT-003 MERGED independent PM gate receipt') $t
    Write-Json $repo 'docs/gate-receipts/ca7700000001.json' (New-GateReceipt 'ca7700000001' $null 'supervisor' $true $t.AddMinutes(5))
    $null = Save-Commit $repo (& $s 'carriage') $t.AddMinutes(5)

    & git -C $repo switch -q -c ops/pm-loop 2>$null
    $cursor = [ordered]@{ schema = 'gal-cursor-v1'; state = 'idle'; merge_hold = $false; lock = $null; queued = @(); parked = @(); dec_pending_inbox = @(); last_tick = $now.AddMinutes(-10).ToString('yyyy-MM-ddTHH:mm:ssZ'); current_packet = $null; job_id = $null; branch = $null; lock_history = @() }
    Write-Json $repo 'ops/pm/loop-state.json' $cursor
    $ct = $t.AddHours(1)
    foreach ($subj in @('cursor: armed by setup-loop', 'cursor: tick t1 acquired', 'cursor: tick t1 merged', 'cursor: tick t2 acquired', 'cursor: tick t2 quiet', 'cursor: tick t3 acquired', 'cursor: tick t3 quiet')) {
      $null = Save-Commit $repo $subj $ct
      $ct = $ct.AddMinutes(30)
    }
    & git -C $repo switch -q main 2>$null
    return [pscustomobject]@{ Repo = $repo; Merges = $out }
  }

  # A repository whose plan units move only by evidence: closing and non-closing
  # supervisor merges, a failed supervisor gate and an agent-role pass that name a
  # unit and must not count, a cut unit with a closing merge, a seeded done unit,
  # a merge naming a unit the plan lacks, and a cursor with a unit in flight.
  function New-UnitRepo {
    $repo = Join-Path $TestDrive ('units-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $repo
    & git -C $repo init -q -b main 2>$null
    $plan = [ordered]@{
      schema = 'gal-plan-v1'; generated_at = $base.ToString('yyyy-MM-ddTHH:mm:ssZ'); generated_from = [ordered]@{ main = ('b' * 40) }
      plan_of_record = [ordered]@{ name = 'Unit plan'; started = '2026-01-01'; original_end = $now.AddDays(30).ToString('yyyy-MM-dd'); rule = 'r'; rebaseline = $null; phases = @('P1') }
      assumptions = [ordered]@{ packets_per_unit_default = 2; packets_per_unit_band = @(1, 3) }
      lanes = @([ordered]@{ id = 'L1'; name = 'Lane one' })
      units = @(
        [ordered]@{ id = 'A1'; title = 'closed by a merge'; lane = 'L1'; phase = 'P1'; status = 'planned'; source = 's' }
        [ordered]@{ id = 'A2'; title = 'merged, not closed'; lane = 'L1'; phase = 'P1'; status = 'queued'; source = 's' }
        [ordered]@{ id = 'A3'; title = 'in flight on the cursor'; lane = 'L1'; phase = 'P1'; status = 'planned'; source = 's' }
        [ordered]@{ id = 'A4'; title = 'cut, then merged'; lane = 'L1'; phase = 'P1'; status = 'cut'; source = 's' }
        [ordered]@{ id = 'A5'; title = 'only failed or agent gates'; lane = 'L1'; phase = 'P1'; status = 'planned'; source = 's' }
        [ordered]@{ id = 'A6'; title = 'seeded done'; lane = 'L1'; phase = 'P1'; status = 'done'; source = 's' }
      )
      invariants = @([ordered]@{ id = 'I1'; name = 'one in flight'; status = 'enforced'; evidence = 'gate'; asserted = '2026-12-01' })
    }
    Write-Json $repo 'ops/pm/plan.json' $plan
    Write-Text $repo 'docs/DECISIONS.md' "# Ledger`n"
    Write-Text $repo 'ops/pm/DEC-PENDING.md' "# Queue`n"
    $null = Save-Commit $repo 'plan' $base
    $t = $base.AddHours(1)
    $rows = @(
      ,@('c0ffee000011', 'PKT-011', 'supervisor', $true, 'A1', $true)
      ,@('c0ffee000012', 'PKT-012', 'supervisor', $true, 'A2', $false)
      ,@('c0ffee000014', 'PKT-014', 'supervisor', $true, 'A4', $true)
      ,@('fa1100000015', 'PKT-015', 'supervisor', $false, 'A5', $true)
      ,@('a9e000000016', 'PKT-016', 'agent', $true, 'A5', $true)
      ,@('c0ffee000017', 'PKT-017', 'supervisor', $true, 'ZZ9', $true)
    )
    foreach ($row in $rows) {
      Write-Json $repo "docs/gate-receipts/$($row[0]).json" (New-GateReceipt $row[0] $row[1] $row[2] $row[3] $t $row[4] $row[5])
      $null = Save-Commit $repo "$($row[1]) receipt" $t
      $t = $t.AddHours(1)
    }
    & git -C $repo switch -q -c ops/pm-loop 2>$null
    $cursor = [ordered]@{ schema = 'gal-cursor-v1'; state = 'dispatched'; merge_hold = $false; lock = $null; queued = @(); parked = @(); dec_pending_inbox = @(); last_tick = $now.AddMinutes(-10).ToString('yyyy-MM-ddTHH:mm:ssZ'); current_packet = 'PKT-018'; current_unit = 'A3'; job_id = 'job-18'; branch = 'pkt/018'; dispatched_at = $now.AddMinutes(-20).ToString('yyyy-MM-ddTHH:mm:ssZ'); lock_history = @() }
    Write-Json $repo 'ops/pm/loop-state.json' $cursor
    $null = Save-Commit $repo 'cursor: tick t1 dispatched' $t
    & git -C $repo switch -q main 2>$null
    return $repo
  }

  function Invoke-Snapshot([string] $Repo, [string] $Kit, [string[]] $Extra = @()) {
    $outFile = Join-Path $TestDrive ('snap-' + [guid]::NewGuid().ToString('N') + '.json')
    Push-Location $Repo
    try {
      $err = Join-Path $TestDrive ('err-' + [guid]::NewGuid().ToString('N'))
      $stdout = & pwsh -NoProfile -File (Join-Path $Kit 'scripts/status-snapshot.template.ps1') -Out $outFile @Extra 2> $err | Out-String
      $code = $LASTEXITCODE
      return [pscustomobject]@{ Exit = $code; Out = $stdout; Err = ([System.IO.File]::ReadAllText($err)); File = $outFile }
    } finally { Pop-Location }
  }
  function Invoke-Validate([string] $Kit, [string] $File) {
    $o = & pwsh -NoProfile -File (Join-Path $Kit 'scripts/status-validate.template.ps1') -Snapshot $File -Schema (Join-Path $Kit 'protocol/status-snapshot.schema.json') 2>&1 | Out-String
    return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $o }
  }
  function Set-SnapshotField([string] $File, [scriptblock] $Change) {
    $j = [System.IO.File]::ReadAllText($File) | ConvertFrom-Json
    & $Change $j
    $copy = Join-Path $TestDrive ('tamper-' + [guid]::NewGuid().ToString('N') + '.json')
    [System.IO.File]::WriteAllText($copy, ($j | ConvertTo-Json -Depth 12))
    return $copy
  }
}

Describe 'status snapshot on a scratch repository' {

  BeforeAll {
    $kit = New-ResolvedStatusKit
    $fx = New-StatusRepo
    $run = Invoke-Snapshot $fx.Repo $kit
    $snap = [System.IO.File]::ReadAllText($run.File) | ConvertFrom-Json
    $val = Invoke-Validate $kit $run.File
  }

  It 'AC-P08-1: reports the two supervisor-gated merges with the adding commits'' shas and times, and validates' {
    $run.Exit | Should -Be 0 -Because $run.Err
    @($snap.merges).Count | Should -Be 2
    foreach ($pkt in @('PKT-001', 'PKT-002')) {
      $m = @($snap.merges | Where-Object { $_.packet -eq $pkt })
      $m.Count | Should -Be 1
      $m[0].merged_sha | Should -Be $fx.Merges[$pkt].Sha
      AsZ $m[0].merged_at | Should -Be $fx.Merges[$pkt].At
      $m[0].turnaround_minutes | Should -Be $fx.Merges[$pkt].Turnaround
    }
    $val.Exit | Should -Be 0 -Because $val.Out
  }

  It 'counts neither an agent-role pass nor a failed supervisor gate as a merge, and lists the packet as halted' {
    @($snap.merges.packet) | Should -Not -Contain 'PKT-003'
    @($snap.halted.packet) | Should -Be @('PKT-003')
    @($snap.carriages).Count | Should -Be 1
    $snap.repo.gate.receipts | Should -Be 5
    $snap.repo.gate.passed | Should -Be 4
  }

  It 'counts the quiet streak from cursor subjects under the GAL-D41 grammar' {
    $snap.loop.empty_tick_streak | Should -Be 2
  }

  It 'opens every queue heading the ledger does not contain, with no title keyword list' {
    @($snap.decisions.open.id) | Should -Be @('DEC-1', 'DEC-3')
    @($snap.decisions.recent_rulings.id) | Should -Be @('GAL-D01', 'DEMO-1')
  }

  It 'is deterministic given the clock and carries the stale threshold for the page' {
    $snap.generator.deterministic_given_clock | Should -BeTrue
    $snap.loop.stale_minutes | Should -Be 180
  }

  It 'AC-P08-2 (negative control): rewording every subject on main leaves the merges unchanged' {
    $reworded = New-StatusRepo -Subject 'PKT-999 independent MERGED PM gate receipt'
    $r = Invoke-Snapshot $reworded.Repo $kit
    $r.Exit | Should -Be 0 -Because $r.Err
    $j = [System.IO.File]::ReadAllText($r.File) | ConvertFrom-Json
    @($j.merges).Count | Should -Be 2
    @($j.merges.packet) | Should -Be @('PKT-001', 'PKT-002')
    @($j.merges.merged_sha) | Should -Be @($reworded.Merges['PKT-001'].Sha, $reworded.Merges['PKT-002'].Sha)
  }

  It 'AC-P08-3: a plan with one parked and one cut unit rolls up, validates and publishes' {
    $p = @($snap.phases)[0]
    $p.total | Should -Be 4
    $p.done | Should -Be 1
    $p.planned | Should -Be 1
    $p.parked | Should -Be 1
    $p.cut | Should -Be 1
    @($snap.lanes)[0].parked | Should -Be 1
    $snap.projection.scope_units | Should -Be 3
    $snap.projection.remaining_units | Should -Be 2
    $val.Exit | Should -Be 0 -Because $val.Out
  }

  It 'the validator refuses a rollup whose counts do not sum to its total' {
    $bad = Set-SnapshotField $run.File { param($j) $j.phases[0].parked = 0 }
    $v = Invoke-Validate $kit $bad
    $v.Exit | Should -Be 1
    $v.Out | Should -Match 'phase P1: counts do not sum'
  }

  It 'the validator refuses an invariant with no asserted date (GAL-D30)' {
    $bad = Set-SnapshotField $run.File { param($j) $j.invariants[0].PSObject.Properties.Remove('asserted') }
    (Invoke-Validate $kit $bad).Exit | Should -Be 1
  }

  It 'the validator refuses a field the snapshot did not compute (GAL-D30)' {
    $bad = Set-SnapshotField $run.File { param($j) $j | Add-Member -NotePropertyName 'maintained_block' -NotePropertyValue 'typed by hand' }
    (Invoke-Validate $kit $bad).Exit | Should -Be 1
  }

  It 'AC-P08-4 (negative control): an unparseable window start exits 2 with a named message and writes no file' {
    foreach ($w in @('not-a-date', (Tok 'THROUGHPUT_WINDOW_START'))) {
      $r = Invoke-Snapshot $fx.Repo $kit @('-ThroughputWindowStart', $w)
      $r.Exit | Should -Be 2
      $r.Err | Should -Match 'ThroughputWindowStart'
      Test-Path -LiteralPath $r.File | Should -BeFalse
    }
  }
}

Describe 'plan unit status derived from receipts (GAL-D44)' {

  BeforeAll {
    $kit = New-ResolvedStatusKit
    $repo = New-UnitRepo
    $planBlobBefore = & git -C $repo rev-parse 'main:ops/pm/plan.json'
    $run = Invoke-Snapshot $repo $kit
    $snap = [System.IO.File]::ReadAllText($run.File) | ConvertFrom-Json
    $units = @{}
    foreach ($u in @(@($snap.phases)[0].units)) { $units[$u.id] = $u }
    $val = Invoke-Validate $kit $run.File
  }

  It 'marks a unit done from a closing supervisor merge, with the receipt as evidence' {
    $run.Exit | Should -Be 0 -Because $run.Err
    $units['A1'].status | Should -Be 'done'
    $units['A1'].plan_status | Should -Be 'planned'
    @($units['A1'].evidence.receipts) | Should -Be @('c0ffee000011')
    @($units['A1'].evidence.packets) | Should -Be @('PKT-011')
    $units['A1'].evidence.merged_sha | Should -Match '^[0-9a-f]{40}$'
    $val.Exit | Should -Be 0 -Because $val.Out
  }

  It 'marks a unit in flight from a non-closing merge and from the cursor''s current unit' {
    $units['A2'].status | Should -Be 'in_flight'
    $units['A2'].evidence.closed | Should -BeFalse
    $units['A3'].status | Should -Be 'in_flight'
    $units['A3'].evidence | Should -BeNullOrEmpty
  }

  It 'keeps a cut unit cut, a seeded done unit done, and counts neither a failed supervisor gate nor an agent pass (negative control)' {
    $units['A4'].status | Should -Be 'cut'
    $units['A6'].status | Should -Be 'done'
    $units['A5'].status | Should -Be 'planned'
    $units['A5'].evidence | Should -BeNullOrEmpty
    $p = @($snap.phases)[0]
    $p.done | Should -Be 2
    $p.in_flight | Should -Be 2
    $p.planned | Should -Be 1
    $p.cut | Should -Be 1
    $snap.projection.remaining_units | Should -Be 3
  }

  It 'raises a risk for a merge naming a unit the plan lacks' {
    $r = @($snap.risks | Where-Object { $_.id -eq 'unit-unknown' })
    $r.Count | Should -Be 1
    $r[0].text | Should -Match 'ZZ9'
  }

  It 'writes nothing to the repository: the plan blob and the working tree are unchanged' {
    & git -C $repo rev-parse 'main:ops/pm/plan.json' | Should -Be $planBlobBefore
    (& git -C $repo status --porcelain) | Should -BeNullOrEmpty
  }

  It 'the validator refuses a done unit with no closing receipt, and a cut unit reported otherwise (negative control)' {
    $bad = Set-SnapshotField $run.File { param($j) ($j.phases[0].units | Where-Object { $_.id -eq 'A5' }).status = 'done' }
    $v = Invoke-Validate $kit $bad
    $v.Exit | Should -Be 1
    $v.Out | Should -Match 'unit A5: done with no closing receipt'
    $bad2 = Set-SnapshotField $run.File { param($j) ($j.phases[0].units | Where-Object { $_.id -eq 'A4' }).status = 'done' }
    $v2 = Invoke-Validate $kit $bad2
    $v2.Exit | Should -Be 1
    $v2.Out | Should -Match 'unit A4: cut in the plan'
  }
}

Describe 'coding seats on the status plane (SEAT-063)' {

  BeforeAll {
    $kit = New-ResolvedStatusKit
    function UtcText([DateTimeOffset] $At) { return $At.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    # Puts a pool on main and live seat fields on the cursor branch.
    function New-SeatRepo($Pool, $Cursor) {
      $repo = (New-StatusRepo).Repo
      if ($Pool) {
        Write-Text $repo 'ops/pm/seats.json' $Pool
        $null = Save-Commit $repo 'seat pool' $now
      }
      & git -C $repo switch -q ops/pm-loop 2>$null
      $file = Join-Path $repo 'ops/pm/loop-state.json'
      $state = [System.IO.File]::ReadAllText($file) | ConvertFrom-Json -AsHashtable
      foreach ($k in $Cursor.Keys) { $state[$k] = $Cursor[$k] }
      Write-Json $repo 'ops/pm/loop-state.json' $state
      $null = Save-Commit $repo 'cursor: tick t4 waiting' $now
      & git -C $repo switch -q main 2>$null
      return $repo
    }
    $poolText = ([System.IO.File]::ReadAllText((Join-Path $root 'protocol/seats.schema.json')) | ConvertFrom-Json).examples[0] | ConvertTo-Json -Depth 8
    $readAt = UtcText $now.AddMinutes(-25)
    $reset = UtcText $now.AddHours(3)
    $week = UtcText $now.AddDays(4)
    $cooling = [ordered]@{ status = 'cooling'; cooldown_until = $reset; cooldown_source = 'vendor'; reason = 'usage limit reached'; usage = [ordered]@{ read_at = $readAt; windows = @([ordered]@{ name = 'weekly'; used_percent = 100; resets_at = $week }) } }
    $disabled = [ordered]@{ status = 'disabled'; cooldown_until = $null; cooldown_source = $null; reason = 'login refused'; usage = $null }
    $gone = [ordered]@{ status = 'ready'; cooldown_until = $null; cooldown_source = $null; reason = $null; usage = $null }

    $repo = New-SeatRepo $poolText @{ state = 'seat-wait'; wake_at = $reset; current_seat = $null; seats = [ordered]@{ 'codex-z' = $gone; 'codex-b' = $disabled; 'codex-a' = $cooling } }
    $run = Invoke-Snapshot $repo $kit
    $snap = [System.IO.File]::ReadAllText($run.File) | ConvertFrom-Json
    $val = Invoke-Validate $kit $run.File
  }

  It 'lists the pool in rotation order, then a seat only the cursor names' {
    $run.Exit | Should -Be 0 -Because $run.Err
    @($snap.loop.seats.id) | Should -Be @('codex-a', 'codex-b', 'gemini-a', 'codex-z')
    @($snap.loop.seats.in_pool) | Should -Be @($true, $true, $true, $false)
    $val.Exit | Should -Be 0 -Because $val.Out
  }

  It 'gives a used-up seat its reset time and its usage with the time it was read' {
    $s = @($snap.loop.seats)[0]
    $s.status | Should -Be 'cooling'
    AsZ $s.cooldown_until | Should -Be $reset
    $s.cooldown_source | Should -Be 'vendor'
    AsZ $s.usage.read_at | Should -Be $readAt
    @($s.usage.windows).Count | Should -Be 1
    $s.usage.windows[0].name | Should -Be 'weekly'
    $s.usage.windows[0].used_percent | Should -Be 100
    AsZ $s.usage.windows[0].resets_at | Should -Be $week
    AsZ $snap.loop.wake_at | Should -Be $reset
  }

  It 'reports a seat the cursor does not name as ready with no usage read' {
    $s = @($snap.loop.seats)[2]
    $s.status | Should -Be 'ready'
    $s.usage | Should -BeNullOrEmpty
  }

  It 'raises a risk for a seat that waits for the operator, and a high one when all do' {
    $r = @($snap.risks | Where-Object { $_.id -eq 'seat-disabled' })
    $r.Count | Should -Be 1
    $r[0].level | Should -Be 'medium'
    $r[0].text | Should -Match 'codex-b'
    $all = Invoke-Snapshot (New-SeatRepo $poolText @{ seats = [ordered]@{ 'codex-a' = $disabled; 'codex-b' = $disabled; 'gemini-a' = $disabled } }) $kit
    $j = [System.IO.File]::ReadAllText($all.File) | ConvertFrom-Json
    @($j.risks | Where-Object { $_.id -eq 'seat-disabled' })[0].level | Should -Be 'high'
  }

  It 'an empty list stands for a target with no pool' {
    $r = Invoke-Snapshot (New-StatusRepo).Repo $kit
    $r.Exit | Should -Be 0 -Because $r.Err
    $j = [System.IO.File]::ReadAllText($r.File) | ConvertFrom-Json
    @($j.loop.seats).Count | Should -Be 0
    (Invoke-Validate $kit $r.File).Exit | Should -Be 0
  }

  It 'an unreadable pool exits 2 and writes no file (negative control)' {
    $r = Invoke-Snapshot (New-SeatRepo '{ not json' @{}) $kit
    $r.Exit | Should -Be 2
    $r.Err | Should -Match 'seats\.json'
    Test-Path -LiteralPath $r.File | Should -BeFalse
  }

  It 'the validator refuses <Case> (negative control)' -ForEach @(
    @{ Case = 'a used-up seat with no reset time'; Change = { param($j) $j.loop.seats[0].cooldown_until = $null } }
    @{ Case = 'usage with no time it was read'; Change = { param($j) $j.loop.seats[0].usage.read_at = $null } }
    @{ Case = 'a status it does not know'; Change = { param($j) $j.loop.seats[1].status = 'resting' } }
    @{ Case = 'a snapshot with no seat list'; Change = { param($j) $j.loop.PSObject.Properties.Remove('seats') } }
    @{ Case = 'a field that could carry an account'; Change = { param($j) $j.loop.seats[0] | Add-Member -NotePropertyName 'account' -NotePropertyValue 'someone' } }
  ) {
    (Invoke-Validate $kit (Set-SnapshotField $run.File $Change)).Exit | Should -Be 1
  }

  It 'the page draws every seat field the snapshot carries, and escapes free text' {
    $html = [System.IO.File]::ReadAllText((Join-Path $root 'status/build-status.template.html'))
    foreach ($s in @('id="seats"', 'L.seats', 'L.wake_at', 's.status', 'fmtDT(s.cooldown_until)', 's.cooldown_source', 'esc(s.reason)', 'esc(s.id)', 'esc(s.model)', 'esc(w.name)', 'w.used_percent', 'fmtDT(w.resets_at)', 'fmtDT(u.read_at)')) {
      $html.Contains($s) | Should -BeTrue -Because "the page must use $s"
    }
  }
}

Describe 'status plane text and paths' {

  It 'AC-P08-5: the page carries none of the reference project''s text' {
    $html = [System.IO.File]::ReadAllText((Join-Path $root 'status/build-status.template.html'))
    foreach ($s in @('20-day', 'LOOP-8', 'tracker.json', 'STATUS.md', 'one-in-flight', 'gating')) {
      $html.Contains($s) | Should -BeFalse -Because "the page must not say '$s'"
    }
    $html | Should -Match 'L\.stale_minutes'
    $html | Should -Match 'S\.project\.plan\.name'
  }

  It 'the snapshot script carries no reference wording and no subject parsing for merges' {
    $text = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/status-snapshot.template.ps1'))
    foreach ($s in @('LOOP-8', 'tracker.json', 'STATUS.md', 'one-in-flight', 'overdue deploy', 'independent', 'MERGED', 'QUIET TICK', 'no dispatch, no harvest', 'pre-D32')) {
      $text.Contains($s) | Should -BeFalse -Because "the script must not contain '$s'"
    }
  }

  It 'reads every file from its kit manifest target path' {
    $text = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/status-snapshot.template.ps1'))
    foreach ($kind in @('plan', 'cursor', 'queue', 'ledger', 'receipts', 'seats')) {
      $target = @($manifest.entries | Where-Object { $_.kind -eq $kind })[0].target
      $text.Contains("'$target") | Should -BeTrue -Because "the $kind target $target must be read as declared"
    }
  }
}
