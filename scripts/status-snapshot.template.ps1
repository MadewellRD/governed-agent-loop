<#
.SYNOPSIS
  Read-only status snapshot of the {{PROJECT_NAME}} loop and plan, deterministic given the clock.

.DESCRIPTION
  Reads main BY REF (never the operator checkout), the loop cursor on the cursor
  branch, the receipts directory, the git log and {{SP:1:LOOP_HOME}}/plan.json, and emits one
  JSON document that the status page renders. No LLM, no network, no writes to the
  repository. Every number carries the sha it was computed from (GAL-D17), and the
  page shows no figure this run did not compute (GAL-D30).

  Where it reads, all from the kit manifest's target paths:
    {{SP:1:LOOP_HOME}}/plan.json            plan of record, on main
    {{SP:1:LOOP_HOME}}/loop-state.json      cursor, on the cursor branch only
    {{SP:1:LOOP_HOME}}/seats.json           seat pool, on main; absent when no pool is configured
    {{SP:3:RECEIPTS_DIR}}         gate receipts and agent receipts, on main
    {{SP:8:LEDGER_PATH}} and {{SP:8:DEC_QUEUE_PATH}}, on main

  Merges come from supervisor gate receipts on main, never from commit subjects.
  A plan unit's status is derived, never read as progress from plan.json alone
  (GAL-D44): done once a merge's receipt names the unit with closes_unit true,
  in_flight once a merge names it without closing it or the cursor's
  current_unit names it while a packet is out. A cut unit stays cut.
  Each seat of the pool is listed with the live status the cursor holds for it;
  a seat the cursor does not name is ready (GAL-D47). Usage is what the loop last
  read, with the time it was read: this script asks no vendor.
  The empty-tick streak comes from cursor-branch subjects under the GAL-D41
  grammar, and from nothing else in that log.

  Run from any path inside the repository:
      pwsh -NoProfile -Command ./scripts/status-snapshot.ps1 -Out <file>

  Exit 0 on success, 2 if a precondition fails (not a repo, main or the cursor
  unreadable, plan missing, a parameter that does not parse). A failed run
  writes nothing.
#>
[CmdletBinding()]
param(
    [string] $Out = 'status-snapshot.json',
    [string] $MainRef = 'main',
    [string] $CursorRef = '{{SP:1:CURSOR_BRANCH}}',
    # The date the capacity model last changed; throughput is measured from here.
    [string] $ThroughputWindowStart = '{{THROUGHPUT_WINDOW_START}}',
    # The last recorded deploy on main; update at each deploy.
    [string] $LastDeployCommit = '{{LAST_DEPLOY_COMMIT}}',
    # Minutes since the last tick after which the loop counts as stale. The page reads it from the snapshot.
    [ValidateRange(1, 100000)] [int] $StaleMinutes = 180,
    # Days added to the projection for a deploy still to come. Zero adds nothing.
    [ValidateRange(0, 365)] [double] $DeployLagDays = 0,
    # Consecutive quiet ticks at which the snapshot raises the starved risk.
    [ValidateRange(1, 1000)] [int] $StarvedStreak = 4
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$GeneratorVersion = '2.1.0'

function Stop-Snapshot([string] $Message) { [Console]::Error.WriteLine("status-snapshot: $Message"); exit 2 }
function G { param([string[]]$a) & git @a 2>$null }
function Show($ref, $path) { (G @('show', "${ref}:${path}")) -join "`n" }
function Z([DateTime]$d) { $d.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
function ParseZ([string]$s) {
    if (-not $s) { return $null }
    $d = [DateTime]::MinValue
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    if ([DateTime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return $d }
    return $null
}
function FromUnix([string]$s) { [DateTimeOffset]::FromUnixTimeSeconds([long]$s).UtcDateTime }

# ---------------- preconditions: all before anything is written ----------------
$winStart = ParseZ $ThroughputWindowStart
if ($null -eq $winStart) { Stop-Snapshot "ThroughputWindowStart '$ThroughputWindowStart' does not parse as a date" }

$repoRoot = (G @('rev-parse', '--show-toplevel'))
if (-not $repoRoot) { Stop-Snapshot 'not inside a git repository' }
$outFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)   # against the caller's directory, before moving
Set-Location $repoRoot   # everything below reads by ref, so the checkout never matters

$mainSha = G @('rev-parse', '--verify', '--quiet', "$MainRef^{commit}")
if (-not $mainSha) { Stop-Snapshot "ref $MainRef unreadable" }
$cursorSha = G @('rev-parse', '--verify', '--quiet', "$CursorRef^{commit}")
if (-not $cursorSha) { Stop-Snapshot "cursor ref $CursorRef unreadable" }
$originSha = G @('rev-parse', '--verify', '--quiet', "origin/$MainRef^{commit}")
$behind = 0; $ahead = 0
if ($originSha) {
    $gap = @(((G @('rev-list', '--left-right', '--count', "origin/${MainRef}...${MainRef}")) -join ' ').Trim() -split '\s+')
    $behind = [int]$gap[0]; $ahead = [int]$gap[1]
}

$planPath = '{{SP:1:LOOP_HOME}}/plan.json'
$planText = Show $MainRef $planPath
if ($planText) { $planSource = "${MainRef}:$planPath"; $planBlob = G @('rev-parse', "${MainRef}:$planPath") }
elseif (Test-Path -LiteralPath $planPath) { $planText = Get-Content -LiteralPath $planPath -Raw; $planSource = 'working tree (not yet on main)'; $planBlob = $null }
else { Stop-Snapshot "$planPath missing on $MainRef and in the working tree" }
try { $plan = $planText | ConvertFrom-Json } catch { Stop-Snapshot "$planPath is not JSON" }

$cursorText = Show $CursorRef '{{SP:1:LOOP_HOME}}/loop-state.json'
if (-not $cursorText) { Stop-Snapshot "{{SP:1:LOOP_HOME}}/loop-state.json missing on $CursorRef" }
try { $cursor = $cursorText | ConvertFrom-Json } catch { Stop-Snapshot 'cursor is not JSON' }

$now = [DateTime]::UtcNow

# ---------------- cursor ----------------
$lastTick = ParseZ $cursor.last_tick
$lockRef = G @('rev-parse', '--verify', '--quiet', 'refs/pm/tick-lock')
$lockHolder = $null
if ($lockRef) {
    $open = @($cursor.lock_history | Where-Object { $_ -and -not $_.released_at })
    $lockHolder = $(if ($open.Count) { $open[-1].job_id } else { 'held (owner not recorded in the cursor)' })
}
$dispatchedAt = ParseZ $cursor.dispatched_at

# ---------------- seats ----------------
# The pool is static and on main, the status is live and on the cursor (GAL-D47).
# A seat that left the pool keeps its row while the cursor still names it.
$pool = @()
$poolText = Show $MainRef '{{SP:1:LOOP_HOME}}/seats.json'
if ($poolText) {
    try { $pool = @(($poolText | ConvertFrom-Json).seats | Sort-Object { [int]$_.order }) } catch { Stop-Snapshot '{{SP:1:LOOP_HOME}}/seats.json is not a seat pool' }
}
$live = @{}
if ($cursor.seats) { foreach ($p in $cursor.seats.PSObject.Properties) { $live[$p.Name] = $p.Value } }
$seats = @(foreach ($id in @($pool.id) + @($live.Keys | Where-Object { $_ -cnotin @($pool.id) } | Sort-Object)) {
    if (-not $id) { continue }
    $config = $pool | Where-Object { $_.id -ceq $id } | Select-Object -First 1
    $entry = $live[$id]
    $until = $(if ($entry) { ParseZ $entry.cooldown_until } else { $null })
    $usage = $null
    if ($entry -and $entry.usage) {
        $readAt = ParseZ $entry.usage.read_at
        $usage = [ordered]@{
            read_at = $(if ($readAt) { Z $readAt } else { $null })
            windows = @(foreach ($w in @($entry.usage.windows)) {
                if ($null -eq $w) { continue }
                $resets = ParseZ $w.resets_at
                [ordered]@{ name = $w.name; used_percent = $w.used_percent; resets_at = $(if ($resets) { Z $resets } else { $null }) }
            })
        }
    }
    [ordered]@{
        id = $id; in_pool = [bool]$config
        order = $(if ($config) { [int]$config.order } else { $null })
        model = $(if ($config) { "$($config.model.normal.name) $($config.model.normal.effort)" } else { $null })
        status = $(if ($entry) { $entry.status } else { 'ready' })
        cooldown_until = $(if ($until) { Z $until } else { $null })
        cooldown_source = $(if ($entry) { $entry.cooldown_source } else { $null })
        reason = $(if ($entry) { $entry.reason } else { $null })
        usage = $usage
    }
})
$wakeAt = ParseZ $cursor.wake_at

# Empty-tick streak (GAL-D41): from the tip, skip each `acquired` lock commit and
# count `quiet` ticks; the first other class, or any subject outside the grammar, ends it.
$streak = 0
foreach ($subject in @(G @('log', $CursorRef, '--format=%s', '-400'))) {
    $m = [regex]::Match($subject, '^cursor: tick (\S+) ([a-z-]+)$')
    if (-not $m.Success) { break }
    $class = $m.Groups[2].Value
    if ($class -eq 'acquired') { continue }
    if ($class -eq 'quiet') { $streak++; continue }
    break
}

# ---------------- receipts on main ----------------
$receiptsDir = '{{SP:3:RECEIPTS_DIR}}'.TrimEnd('/') + '/'
$gateReceipts = @()
$agentReceipts = @{}
foreach ($path in @(G @('ls-tree', '--name-only', $MainRef, $receiptsDir))) {
    if ($path -notmatch '\.json$') { continue }
    try { $r = (Show $MainRef $path) | ConvertFrom-Json } catch { continue }
    if ($null -eq $r) { continue }
    $added = @(G @('log', $MainRef, '--diff-filter=A', '--format=%H|%ct', '--', $path)) | Select-Object -Last 1
    if (-not $added) { continue }
    $ap = $added -split '\|'
    $entry = [pscustomobject]@{ path = $path; r = $r; sha = $ap[0]; at = (FromUnix $ap[1]) }
    if ($path -match '/(PKT-[\w-]+)\.agent\.json$') { $agentReceipts[$Matches[1]] = $entry }
    elseif ($r.schema -eq 'gal-gate-receipt-v2') { $gateReceipts += $entry }
}

# A merge is a supervisor gate receipt on main that passed and names a packet.
# Its time and sha are those of the commit that added it. Reruns for one packet
# keep the latest receipt.
$supervisorPassed = @($gateReceipts | Where-Object { $_.r.generated_by.role -eq 'supervisor' -and $_.r.all_passed -eq $true })
$byPacket = [ordered]@{}
foreach ($e in @($supervisorPassed | Where-Object { $_.r.packet } | Sort-Object at)) { $byPacket[[string]$e.r.packet] = $e }
$merges = @()
foreach ($pkt in @($byPacket.Keys)) {
    $e = $byPacket[$pkt]
    $a = $agentReceipts[$pkt]
    $summary = $(if ($a -and $a.r.summary) { [string]$a.r.summary } else { $null })
    $merges += [ordered]@{
        packet = $pkt
        merged_at = (Z $e.at); merged_sha = $e.sha
        pm_receipt = $e.r.receipt_id
        agent_status = $(if ($a) { $a.r.status } else { $null })
        agent_receipt = $(if ($a) { $a.r.gate_receipt } else { $null })
        completed_at = $(if ($a) { Z $a.at } else { $null })
        turnaround_minutes = $(if ($a) { [Math]::Round(($e.at - $a.at).TotalMinutes) } else { $null })
        summary = $(if ($summary) { $summary.Substring(0, [Math]::Min(220, $summary.Length)) } else { $null })
    }
}
$merges = @($merges | Sort-Object { $_.merged_at })
$halted = @()
foreach ($pkt in @($agentReceipts.Keys | Sort-Object)) {
    if ($byPacket.Contains($pkt)) { continue }
    $a = $agentReceipts[$pkt]
    $halted += [ordered]@{ packet = $pkt; status = $a.r.status; branch = $a.r.branch; completed_at = (Z $a.at); completed_sha = $a.sha }
}
# A carriage is a passing supervisor gate run outside any packet.
$carriages = @($supervisorPassed | Where-Object { -not $_.r.packet } | Sort-Object at | ForEach-Object {
    [ordered]@{ merged_at = (Z $_.at); merged_sha = $_.sha; pm_receipt = $_.r.receipt_id }
})
# ---------------- unit status, derived (GAL-D44) ----------------
# No tick writes plan.json. The plan's stored status is the attended one; the
# receipts that merged a unit's packets and the packet in flight overlay it.
$unitEvidence = @{}
foreach ($pkt in @($byPacket.Keys)) {
    $e = $byPacket[$pkt]
    $uid = [string]$e.r.unit
    if (-not $uid) { continue }
    if (-not $unitEvidence.ContainsKey($uid)) {
        $unitEvidence[$uid] = [pscustomobject]@{ packets = @(); receipts = @(); merged_sha = $null; at = [DateTime]::MinValue; closed = $false }
    }
    $ev = $unitEvidence[$uid]
    $ev.packets += $pkt
    $ev.receipts += [string]$e.r.receipt_id
    if ($e.at -ge $ev.at) { $ev.at = $e.at; $ev.merged_sha = $e.sha }
    if ($e.r.closes_unit -eq $true) { $ev.closed = $true }
}
$liveUnit = $null
if ($cursor.state -in @('dispatched', 'indeterminate', 'hold-pending', 'seat-wait') -and $cursor.current_unit) { $liveUnit = [string]$cursor.current_unit }
$planUnitIds = @{}
foreach ($u in @($plan.units)) {
    if ($null -eq $u) { continue }
    $id = [string]$u.id
    $planUnitIds[$id] = $true
    $stored = [string]$u.status
    $ev = $unitEvidence[$id]
    $derived = $stored
    if ($stored -ne 'cut') {
        if ($ev -and $ev.closed) { $derived = 'done' }
        elseif ($stored -ne 'done' -and ($ev -or $liveUnit -eq $id)) { $derived = 'in_flight' }
    }
    $evidence = $null
    if ($ev) { $evidence = [ordered]@{ packets = @($ev.packets); receipts = @($ev.receipts); merged_sha = $ev.merged_sha; closed = $ev.closed } }
    $u | Add-Member -NotePropertyName plan_status -NotePropertyValue $stored -Force
    $u | Add-Member -NotePropertyName derived_evidence -NotePropertyValue $evidence -Force
    $u.status = $derived
}
$unknownUnits = @(@($unitEvidence.Keys) + @($(if ($liveUnit) { $liveUnit })) | Where-Object { $_ -and -not $planUnitIds.ContainsKey($_) } | Sort-Object -Unique)

$turnarounds = @($merges | Where-Object { $null -ne $_.turnaround_minutes } | ForEach-Object { $_.turnaround_minutes })
$meanTurnaround = $(if ($turnarounds.Count) { [Math]::Round(($turnarounds | Measure-Object -Average).Average) } else { $null })

# ---------------- throughput and projection ----------------
$inWindow = @($merges | Where-Object { (ParseZ $_.merged_at) -ge $winStart })
$days = [Math]::Max(0.25, ($now - $winStart).TotalDays)
$perDay = [Math]::Round($inWindow.Count / $days, 2)
$series = @()
$d = $winStart.Date
while ($d -le $now.Date) {
    $n = @($inWindow | Where-Object { (ParseZ $_.merged_at).Date -eq $d }).Count
    $series += [ordered]@{ date = $d.ToString('yyyy-MM-dd'); packets = $n }
    $d = $d.AddDays(1)
}
$cum = 0; $cumSeries = @()
foreach ($s in $series) { $cum += $s.packets; $cumSeries += [ordered]@{ date = $s.date; cumulative = $cum } }

# Scope is every phased unit that was not cut; a parked unit is still owed.
$scopeUnits = @($plan.units | Where-Object { $_.phase -and $_.status -ne 'cut' })
$remaining  = @($scopeUnits | Where-Object { $_.status -ne 'done' })
$factor = [double]$plan.assumptions.packets_per_unit_default
$band = @($plan.assumptions.packets_per_unit_band | ForEach-Object { [double]$_ })
$originalEnd = $plan.plan_of_record.original_end
if ($originalEnd -is [DateTime]) { $originalEnd = $originalEnd.ToString('yyyy-MM-dd') }   # ConvertFrom-Json reads ISO dates as dates
function ProjDate([double]$f) {
    if ($perDay -le 0) { return $null }
    return (Z $now.AddDays(($remaining.Count * $f) / $perDay + $DeployLagDays))
}
$basis = "merged packets per day since $(Z $winStart), times remaining plan units at the declared packets-per-unit factor"
if ($DeployLagDays -gt 0) { $basis += ", plus $DeployLagDays days for the next deploy" }
$projection = [ordered]@{
    basis = $basis
    scope_units = $scopeUnits.Count; done_units = ($scopeUnits.Count - $remaining.Count); remaining_units = $remaining.Count
    packets_per_unit = $factor; packets_per_unit_band = $band
    packets_per_day = $perDay
    packets_needed = [Math]::Round($remaining.Count * $factor, 1)
    projected_date = (ProjDate $factor)
    projected_date_band = @((ProjDate $band[0]), (ProjDate $band[1]))
    original_end = $originalEnd
    rebaseline_status = $plan.plan_of_record.rebaseline
    factor_is_assumption = $true
}

# ---------------- phases and lanes ----------------
function Measure-Status([object[]] $Units, [string[]] $States) { @($Units | Where-Object { $_.status -in $States }).Count }
function Roll([string] $Key) {
    $out = @()
    foreach ($g in ($plan.units | Where-Object { $_.$Key } | Group-Object $Key | Sort-Object Name)) {
        $u = @($g.Group)
        $out += [ordered]@{
            name = $g.Name; total = $u.Count
            done = (Measure-Status $u @('done'))
            in_flight = (Measure-Status $u @('in_flight', 'queued'))
            planned = (Measure-Status $u @('planned'))
            blocked = (Measure-Status $u @('blocked'))
            parked = (Measure-Status $u @('parked'))
            cut = (Measure-Status $u @('cut'))
            pct_done = [Math]::Round(100.0 * (Measure-Status $u @('done')) / $u.Count)
            units = @($u | ForEach-Object { [ordered]@{ id = $_.id; title = $_.title; status = $_.status; plan_status = $_.plan_status; evidence = $_.derived_evidence; conflict = $_.conflict } })
        }
    }
    return ,$out
}
$phases = Roll 'phase'
$lanes  = Roll 'lane'

# ---------------- decisions ----------------
# Open: every queue heading whose id the ledger does not contain (GAL-D15). No title keywords.
$decPending = Show $MainRef '{{SP:8:DEC_QUEUE_PATH}}'
$ledger     = Show $MainRef '{{SP:8:LEDGER_PATH}}'
$openDecisions = @()
$seen = @{}
foreach ($m in [regex]::Matches($decPending, '(?m)^## ([A-Z][A-Za-z0-9]*-[A-Za-z0-9-]*[0-9][A-Za-z0-9-]*)[: ]([^\r\n]*)')) {
    $id = $m.Groups[1].Value; $title = $m.Groups[2].Value
    if ($seen.ContainsKey($id)) { continue }
    $seen[$id] = $true
    if ($ledger -match ('(?<![A-Za-z0-9-])' + [regex]::Escape($id) + '(?![A-Za-z0-9])')) { continue }
    $found = [regex]::Match($decPending.Substring($m.Index, [Math]::Min(1200, $decPending.Length - $m.Index)), '(?i)found[: ]+(\d{4}-\d{2}-\d{2}(?:T[\d:]+Z)?)')
    $foundAt = $(if ($found.Success) { ParseZ $found.Groups[1].Value } else { $null })
    if (-not $foundAt) { $h = [regex]::Match($title, '(\d{4}-\d{2}-\d{2})'); if ($h.Success) { $foundAt = ParseZ $h.Groups[1].Value } }
    $openDecisions += [ordered]@{ id = $id; title = $title.Trim(); found = $(if ($foundAt) { Z $foundAt } else { $null }); age_days = $(if ($foundAt) { [Math]::Round(($now - $foundAt).TotalDays, 1) } else { $null }) }
}
$recentRulings = @()
foreach ($m in [regex]::Matches($ledger, '(?m)^### ([A-Z][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*): ([^\r\n]*)')) {
    $recentRulings += [ordered]@{ id = $m.Groups[1].Value; title = $m.Groups[2].Value.Trim() }
}
$recentRulings = @($recentRulings | Select-Object -Last 8)

# ---------------- repo health ----------------
$deploySha = G @('rev-parse', '--verify', '--quiet', '--short=12', "$LastDeployCommit^{commit}")
$deployDate = $(if ($deploySha) { Z (FromUnix (G @('log', '-1', '--format=%ct', $deploySha))) } else { $null })
$sinceDeploy = $(if ($deploySha) { [int](G @('rev-list', '--count', "${deploySha}..${MainRef}")) } else { $null })
$mergesSinceDeploy = @($merges | Where-Object { $deployDate -and (ParseZ $_.merged_at) -gt (ParseZ $deployDate) }).Count

$latestReceipt = $null
$best = @($gateReceipts | Where-Object { ParseZ $_.r.timestamp_utc } | Sort-Object { ParseZ $_.r.timestamp_utc }) | Select-Object -Last 1
if ($best) {
    $audit = @($best.r.steps | Where-Object { $_.name -eq 'audit' }) | Select-Object -First 1
    $latestReceipt = [ordered]@{
        file = $best.path; generated_at = (Z (ParseZ $best.r.timestamp_utc)); all_passed = [bool]$best.r.all_passed
        blocking_failed = $best.r.gating_steps_failed
        audit_advisory_passed = $(if ($audit) { [bool]$audit.passed } else { $null })
        head_commit_at_gen = $best.r.head_commit_at_gen
    }
}
$receiptsTotal = $gateReceipts.Count
$receiptsPassed = @($gateReceipts | Where-Object { $_.r.all_passed -eq $true }).Count

# ---------------- risks (computed, not written) ----------------
$risks = @()
if (-not $originSha) { $risks += [ordered]@{ id = 'no-origin'; level = 'info'; text = "no origin/$MainRef ref; publication state unknown" } }
if ($ahead -gt 0) { $risks += [ordered]@{ id = 'unpushed'; level = 'high'; text = "$ahead commits on $MainRef exist only on this machine" } }
if ($mergesSinceDeploy -gt 0) { $risks += [ordered]@{ id = 'undeployed'; level = 'medium'; text = "$mergesSinceDeploy packets merged since the last recorded deploy ($deploySha, $deployDate)" } }
if ($lastTick -and ($now - $lastTick).TotalMinutes -gt $StaleMinutes) { $risks += [ordered]@{ id = 'loop-stale'; level = 'high'; text = "last tick $([Math]::Round(($now - $lastTick).TotalMinutes)) minutes ago, past the $StaleMinutes-minute threshold" } }
if ($lockRef) { $risks += [ordered]@{ id = 'lock-held'; level = 'info'; text = "tick lock held by $lockHolder" } }
if ($streak -ge $StarvedStreak) { $risks += [ordered]@{ id = 'starved'; level = 'medium'; text = "$streak consecutive quiet ticks" } }
if ($openDecisions.Count) {
    $oldest = @($openDecisions | Where-Object { $null -ne $_.age_days } | Sort-Object { $_.age_days } -Descending) | Select-Object -First 1
    $risks += [ordered]@{ id = 'decisions'; level = 'medium'; text = "$($openDecisions.Count) open operator decisions" + $(if ($oldest) { ", oldest $($oldest.age_days) days" } else { '' }) }
}
if ($latestReceipt -and $latestReceipt.audit_advisory_passed -eq $false) { $risks += [ordered]@{ id = 'advisory'; level = 'low'; text = 'latest gate receipt reports an advisory audit failure' } }
if ($unknownUnits.Count) { $risks += [ordered]@{ id = 'unit-unknown'; level = 'medium'; text = "receipts or the cursor name plan units the plan does not hold ($($unknownUnits -join ', ')); their progress is not counted" } }
$disabledSeats = @($seats | Where-Object { $_.in_pool -and $_.status -eq 'disabled' })
if ($disabledSeats.Count) {
    $allDown = $disabledSeats.Count -eq $pool.Count
    $risks += [ordered]@{ id = 'seat-disabled'; level = $(if ($allDown) { 'high' } else { 'medium' }); text = $(if ($allDown) { 'every coding seat waits for the operator' } else { "coding seats that wait for the operator: $(($disabledSeats | ForEach-Object { $_.id }) -join ', ')" }) }
}
$conflicts = @($plan.units | Where-Object { $_.conflict })
if ($conflicts.Count) { $risks += [ordered]@{ id = 'plan-conflict'; level = 'low'; text = "$($conflicts.Count) plan units whose sources disagree ($(($conflicts | ForEach-Object { $_.id }) -join ', '))" } }

# ---------------- assemble ----------------
$snapshot = [ordered]@{
    schema = 'gal-status-snapshot-v1'
    generated_at = (Z $now)
    generator = [ordered]@{ script = 'scripts/status-snapshot.ps1'; version = $GeneratorVersion; deterministic_given_clock = $true }
    provenance = [ordered]@{
        main = $mainSha; origin_main = $originSha; cursor_branch_tip = $cursorSha
        plan = $planSource; plan_blob = $planBlob
        plan_generated_from = $plan.generated_from
        receipts_on_main = $receiptsTotal
    }
    project = [ordered]@{ name = '{{PROJECT_NAME}}'; plan = $plan.plan_of_record }
    repo = [ordered]@{
        main_short = $mainSha.Substring(0, 12); origin_behind = $behind; origin_ahead = $ahead
        pushed = [bool]($originSha -and $ahead -eq 0)
        last_deploy = [ordered]@{ sha = $deploySha; date = $deployDate; commits_since = $sinceDeploy; packets_since = $mergesSinceDeploy }
        latest_receipt = $latestReceipt
        gate = [ordered]@{ receipts = $receiptsTotal; passed = $receiptsPassed; pass_rate_pct = $(if ($receiptsTotal) { [Math]::Round(100.0 * $receiptsPassed / $receiptsTotal) } else { $null }); mean_turnaround_minutes = $meanTurnaround }
    }
    loop = [ordered]@{
        state = $cursor.state; packet = $cursor.current_packet; job_id = $cursor.job_id; branch = $cursor.branch
        dispatched_at = $(if ($dispatchedAt) { Z $dispatchedAt } else { $null })
        elapsed_minutes = $(if ($dispatchedAt -and $cursor.state -eq 'dispatched') { [Math]::Round(($now - $dispatchedAt).TotalMinutes) } else { $null })
        last_tick = $(if ($lastTick) { Z $lastTick } else { $null })
        tick_age_minutes = $(if ($lastTick) { [Math]::Round(($now - $lastTick).TotalMinutes) } else { $null })
        stale_minutes = $StaleMinutes
        lock_held = [bool]$lockRef; lock_holder = $lockHolder
        empty_tick_streak = $streak
        current_seat = $cursor.current_seat
        wake_at = $(if ($wakeAt) { Z $wakeAt } else { $null })
        seats = $seats
        inbox = @($cursor.dec_pending_inbox | ForEach-Object { $_.id })
        queued = @($cursor.queued)
        scheduler = $null   # filled by the status task from the scheduler; the script cannot reach it
    }
    merges = $merges
    halted = $halted
    carriages = $carriages
    throughput = [ordered]@{ window_start = (Z $winStart); days = [Math]::Round($days, 2); packets = $inWindow.Count; per_day = $perDay; daily = $series; cumulative = $cumSeries }
    projection = $projection
    phases = $phases
    lanes = $lanes
    decisions = [ordered]@{ open = $openDecisions; recent_rulings = $recentRulings }
    risks = $risks
    invariants = @($plan.invariants)
    narrative = $null   # written by the status task, labeled on the page as prose
}
[IO.File]::WriteAllText($outFull, ($snapshot | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
[Console]::Out.WriteLine(("SNAPSHOT ok  main={0} merges={1} per_day={2} remaining={3} projected={4} open_decisions={5} risks={6}" -f $mainSha.Substring(0, 12), $merges.Count, $perDay, $remaining.Count, $projection.projected_date, $openDecisions.Count, $risks.Count))
exit 0
