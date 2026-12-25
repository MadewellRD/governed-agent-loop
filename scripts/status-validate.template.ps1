<#
.SYNOPSIS
  Validate a status snapshot before it is published. Exit 0 only when the snapshot
  parses, matches {{SP:1:LOOP_HOME}}/schema/status-snapshot.schema.json, and passes the semantic
  checks below. The status task refuses to publish on any non-zero exit.

.DESCRIPTION
  GAL-D30: the page shows no figure the snapshot did not compute for this run. The
  schema closes the snapshot's top level, so no field reaches the page without a
  computing source, and a value that cannot be recomputed is labelled with the date it
  was asserted: every invariant must carry a parseable `asserted` date or the run fails.
  GAL-D44: a unit reported done carries the receipt that closed it, unless the plan
  itself was seeded with it done, and a cut unit is never reported as anything else.
  GAL-D55: the scoreboard is computed again, by the snapshot script beside this one, and
  any difference fails. Run it inside the repository, right after the snapshot: a branch
  that moved in between fails too, and the next run publishes.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Snapshot,
    [string] $Schema = (Join-Path (Split-Path $PSScriptRoot -Parent) '{{SP:1:LOOP_HOME}}/schema/status-snapshot.schema.json'),
    [int] $MaxAgeMinutes = 30,
    # Pass it only when the snapshot was made with a value other than the default.
    [ValidateRange(1, 100000)] [int] $ScoreboardMinPackets
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
function Say([string] $Line) { [Console]::Out.WriteLine($Line) }
function ParseZ([string]$s) {
    if (-not $s) { return $null }
    $d = [DateTime]::MinValue
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    if ([DateTime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$d)) { return $d }
    return $null
}
$fail = @()
if (-not (Test-Path -LiteralPath $Snapshot)) { Say "VALIDATE FAIL  snapshot missing: $Snapshot"; exit 1 }
if (-not (Test-Path -LiteralPath $Schema))   { Say "VALIDATE FAIL  schema missing: $Schema"; exit 1 }
$raw = Get-Content -LiteralPath $Snapshot -Raw
try { $s = $raw | ConvertFrom-Json } catch { Say "VALIDATE FAIL  not JSON: $($_.Exception.Message)"; exit 1 }

# structural
$schemaOk = $false
try { $schemaOk = Test-Json -Json $raw -SchemaFile $Schema -ErrorAction Stop } catch { $fail += "schema: $($_.Exception.Message)" }
if (-not $schemaOk -and -not $fail) { $fail += 'schema: Test-Json returned false' }

# semantic
$gen = ParseZ $s.generated_at
$age = 0
if (-not $gen) { $fail += 'generated_at does not parse' }
else {
    $age = ([DateTime]::UtcNow - $gen).TotalMinutes
    if ($age -gt $MaxAgeMinutes) { $fail += "stale: generated $([Math]::Round($age)) minutes ago (limit $MaxAgeMinutes)" }
    if ($age -lt -5) { $fail += "generated_at is in the future by $([Math]::Round(-$age)) minutes; host clock skew" }
}
if ($s.provenance.main -notmatch '^[0-9a-f]{40}$') { $fail += 'provenance.main is not a full sha' }
if ($s.projection.remaining_units -lt 0 -or $s.projection.done_units -lt 0) { $fail += 'projection counts negative' }
if ($s.projection.scope_units -ne ($s.projection.done_units + $s.projection.remaining_units)) { $fail += 'projection: scope != done + remaining' }
if ($s.throughput.per_day -gt 0 -and -not $s.projection.projected_date) { $fail += 'projection: throughput positive but no projected date' }
if ($s.projection.projected_date -and $gen) {
    $pd = ParseZ $s.projection.projected_date
    if (-not $pd -or $pd -lt $gen) { $fail += 'projection: projected date unparseable or before generation time' }
}
foreach ($group in @(@{ kind = 'phase'; items = $s.phases }, @{ kind = 'lane'; items = $s.lanes })) {
    foreach ($p in @($group.items)) {
        if ($null -eq $p) { continue }
        $sum = $p.done + $p.in_flight + $p.planned + $p.blocked + $p.parked + $p.cut
        if ($p.total -ne $sum) { $fail += "$($group.kind) $($p.name): counts do not sum to total ($sum of $($p.total))" }
        # GAL-D44: progress is derived from receipts, so a done unit shows the receipt that closed it.
        foreach ($u in @($p.units)) {
            if ($null -eq $u) { continue }
            if ($u.status -eq 'done' -and $u.plan_status -ne 'done' -and -not ($u.evidence -and $u.evidence.closed -eq $true)) { $fail += "unit $($u.id): done with no closing receipt and no seeded done status (GAL-D44)" }
            if ($u.plan_status -eq 'cut' -and $u.status -ne 'cut') { $fail += "unit $($u.id): cut in the plan but reported $($u.status)" }
        }
    }
}
foreach ($m in @($s.merges)) {
    if ($null -eq $m) { continue }
    if ($m.merged_sha -notmatch '^[0-9a-f]{40}$') { $fail += "merges: $($m.packet) merged_sha is not a full sha" }
}
# GAL-D30: an invariant is asserted by hand, so it carries the date it was asserted.
foreach ($i in @($s.invariants)) {
    if ($null -eq $i) { continue }
    if (-not (ParseZ ([string]$i.asserted))) { $fail += "invariant $($i.id): no parseable asserted date (GAL-D30)" }
}
# GAL-D55: no scoreboard figure is taken on trust.
if (-not $fail.Count) {
    $computeScript = Join-Path $PSScriptRoot ($MyInvocation.MyCommand.Name -replace 'status-validate', 'status-snapshot')
    $again = [IO.Path]::GetFullPath($Snapshot, $PWD.ProviderPath) + '.scoreboard'
    if (-not (Test-Path -LiteralPath $computeScript)) { $fail += "scoreboard: $computeScript is missing, so it cannot be computed again" }
    else {
        $from = @{ Out = $again; MainRef = $s.provenance.main; CursorRef = $s.provenance.cursor_branch_tip; ScoreboardOnly = $true }
        if ($PSBoundParameters.ContainsKey('ScoreboardMinPackets')) { $from.ScoreboardMinPackets = $ScoreboardMinPackets }
        Push-Location
        try {
            & $computeScript @from
            if ($LASTEXITCODE -ne 0) { $fail += 'scoreboard: it could not be computed again; run this inside the repository' }
            else {
                $told = $s.scoreboard | ConvertTo-Json -Depth 10 -Compress
                $found = [IO.File]::ReadAllText($again) | ConvertFrom-Json | ConvertTo-Json -Depth 10 -Compress
                if ($told -cne $found) { $fail += 'scoreboard: it differs from what the receipts and reviews give now, so a figure was changed or a branch moved (GAL-D55)' }
            }
        } finally {
            Pop-Location
            if (Test-Path -LiteralPath $again) { Remove-Item -LiteralPath $again }
        }
    }
}
if ($s.narrative -and ($s.narrative -match '(?i)\b(must|shall|should|next tick|dispatch|merge now|re-enable)\b')) { $fail += 'narrative reads as an instruction; it may only describe' }

if ($fail.Count) { Say 'VALIDATE FAIL'; $fail | ForEach-Object { Say "  - $_" }; exit 1 }
Say ("VALIDATE ok  generated={0} age={1}m merges={2} per_day={3} projected={4}" -f $s.generated_at, [Math]::Round($age), @($s.merges).Count, $s.throughput.per_day, $s.projection.projected_date)
exit 0
