<#
.SYNOPSIS
  Governed Agent Loop gate template. Runs the validation steps, computes the
  binding, writes a v2 self-attesting receipt, and exits non-zero on any
  blocking failure.

.DESCRIPTION
  The binding computation and the receipt shape are the load-bearing parts and
  are NOT swap points. The step registry and the preconditions are. Edit only
  the blocks marked SWAP.

  Invoke from the repository root, under the same account the supervisor runs
  as, in a clean detached worktree at the exact tip to be gated:

      pwsh -NoProfile -Command ./scripts/gate.ps1

  Some execution substrates refuse the -File launch flag because it bypasses
  command inspection; -Command is the portable form.

  The caller declares who is gating in GAL_ROLE (agent, supervisor or
  operator). There is no default: an unset or unknown role fails the gate
  closed, because a supervisor receipt labelled agent is a false record.
  GAL_PACKET names the packet being gated and is written to the receipt.
  GAL_UNIT names the plan unit that packet serves and GAL_UNIT_CLOSES says,
  as true or false, whether merging it completes the unit (GAL-D44). Both or
  neither: a unit without a closes value, a closes value without a unit, or a
  unit id the plan schema would refuse fails the gate closed.
  GAL_AGENT_RUNS is the cursor's runs, as a JSON array (GAL-D47). The
  supervisor's gate on a packet requires it and fails closed unless every commit
  the packet adds to the integration branch belongs to one run, under that run's
  seat name, or is the supervisor's own.
  GAL_REVIEWS is the packet's reviews, as a JSON array of review.schema.json
  records (GAL-D51). The supervisor's gate on a packet requires it: the blocking
  step cross-vendor-review fails unless every vendor that wrote part of the
  packet was reviewed at this tip by a different vendor, and no blocking finding
  is still open. In every other gate the step does not apply, and says so.
  GAL_IDENTITY and GAL_JOB_ID are recorded when set.

  Binding rule (normative, see protocol/gate-receipt.schema.json $comment):
  SHA-256 over the UTF-8 bytes of the lines of `git ls-files -s`, with every
  line whose path begins with the receipts directory removed, sorted ordinally,
  joined with a single LF and no trailing LF. The receipts directory is the ONLY
  exclusion.

.NOTES
  Exit 0 iff all blocking steps passed, every precondition held, and HEAD, the
  staged manifest and the working tree were stable through the run.
  Exit 1 otherwise. The receipt is written in both cases.
  Exit 2 if the gate could not even start (not a repo, HEAD unreadable, an
  unreadable steps file).
#>

[CmdletBinding()]
param(
    # SWAP 3: receipts directory, repo-relative, trailing slash.
    [string] $ReceiptsDir = 'docs/gate-receipts/',

    # SWAP 1: the integration branch, which tells the packet's commits from the
    # commits it was cut from.
    [string] $MainBranch = '{{SP:1:MAIN}}',

    # The supervisor's commit identity, "Name <email>". Commits under it are
    # bookkeeping and need no agent run.
    [string] $SupervisorIdentity = '{{PM_IDENTITY}}',

    # Where the supervisor may commit on a packet branch, besides the receipts
    # directory: exact paths, or folders ending in a slash. A supervisor commit
    # outside them is packet work, so its vendor needs a review too (GAL-D51).
    [string[]] $SupervisorPaths = @('{{SP:1:LOOP_HOME}}/', '{{AGENT_RULES_FILE}}', '{{PROJECT_STATE_FILE}}', '{{SP:8:LEDGER_PATH}}'),

    # The vendor of the model that acts as supervisor.
    [string] $SupervisorVendor = 'anthropic',

    # Paths no agent commit may touch, exact file or trailing-slash prefix.
    # The ledger, because a forged entry can authorize a seat (harness N2), and
    # the scripts, because an edited gate must never reach the merge (F2).
    [string[]] $AgentSealedPaths = @('{{SP:8:LEDGER_PATH}}', 'scripts/'),

    # Report a dirty working tree as a precondition failure (fail closed) or
    # merely record it. The reference fails closed.
    [bool]   $DirtyTreeIsFailure = $true,

    # Toolchain pin check. SWAP 2: adapt to your toolchain or set to ''.
    [string] $ToolchainName    = 'rustc',
    [string] $ToolchainPinFile = 'rust-toolchain.toml',

    # Optional step registry: a .psd1 whose Steps array replaces the in-script
    # registry in section 4. Each entry has name, blocking, run (the command
    # line, as a string) and optionally kind: 'native' (the default) or
    # 'cmdlet'.
    [string] $StepsFile,

    # Optional probe returning the exclusive database server's database count.
    # It is recorded in every receipt so growth is visible each run (LOOP-16).
    # A probe that throws or returns anything but one integer fails the gate.
    [scriptblock] $RecordDatabaseCount
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# ---------------------------------------------------------------------------
# 0. Sanity: inside a git repo, HEAD readable.
# ---------------------------------------------------------------------------
$repoRoot = (& git rev-parse --show-toplevel 2>$null)
if (-not $repoRoot) { Write-Error 'gate: not inside a git repository'; exit 2 }
Set-Location $repoRoot

$headAtStart = (& git rev-parse HEAD 2>$null)
if (-not $headAtStart -or $headAtStart.Length -ne 40) {
    Write-Error 'gate: HEAD unreadable; a receipt cannot name a commit it cannot read (GAL-D04)'
    exit 2
}

$startedUtc = [DateTime]::UtcNow
function NowZ { [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') }

$receiptsDirNorm = $ReceiptsDir.TrimEnd('/','\').Replace('\','/') + '/'

# ---------------------------------------------------------------------------
# 1. Working tree state. Untracked, non-ignored files outside the receipts
#    directory count as dirty. Modified tracked files count as dirty. Parsed
#    from NUL-separated porcelain v1, so paths arrive unquoted and a rename or
#    copy contributes both its new and its original path.
# ---------------------------------------------------------------------------
function Get-DirtyPaths {
    $raw = @(& git status --porcelain=v1 -z --untracked-files=all 2>$null) -join "`n"
    $records = $raw.Split([char]0)
    $paths = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $records.Count; $i++) {
        $r = $records[$i]
        if ($r.Length -lt 4) { continue }
        $paths.Add($r.Substring(3).Replace('\','/'))
        if ($r.Substring(0, 2) -match '[RC]') {
            $i++
            if ($i -lt $records.Count -and $records[$i]) { $paths.Add($records[$i].Replace('\','/')) }
        }
    }
    return ,@($paths | Where-Object { -not $_.StartsWith($receiptsDirNorm, [System.StringComparison]::Ordinal) })
}
$dirtyPaths = Get-DirtyPaths
$workingTreeDirty = $dirtyPaths.Count -gt 0

# ---------------------------------------------------------------------------
# 2. The binding. DO NOT EDIT THIS BLOCK.
# ---------------------------------------------------------------------------
function Get-ManifestLines {
    param([string[]] $RawLines, [string] $Exclude)
    # Each line: "<mode> <object> <stage>\t<path>". Exclude by path prefix.
    $kept = foreach ($l in $RawLines) {
        if (-not $l) { continue }
        $tab = $l.IndexOf("`t")
        if ($tab -lt 0) { continue }
        $path = $l.Substring($tab + 1).Replace('\','/')
        if ($path.StartsWith($Exclude, [System.StringComparison]::Ordinal)) { continue }
        $l
    }
    $arr = @($kept)
    [Array]::Sort($arr, [System.StringComparer]::Ordinal)
    return ,$arr
}

function Get-Sha256Hex {
    param([string] $Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)   # no BOM
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '' }
    finally { $sha.Dispose() }
}

# Staged manifest, exactly as the rule states.
$stagedRaw   = @(& git ls-files -s)
$stagedLines = Get-ManifestLines -RawLines $stagedRaw -Exclude $receiptsDirNorm
$boundTreeHash = Get-Sha256Hex -Text ($stagedLines -join "`n")
$receiptId = $boundTreeHash.Substring(0, 12)

# HEAD's tree rendered to the same line shape, for self-attestation.
# ls-tree gives "<mode> <type> <object>\t<path>"; ls-files -s gives
# "<mode> <object> <stage>\t<path>". Rewrite to the latter with stage 0.
$headRaw = @(& git ls-tree -r --full-tree $headAtStart) | ForEach-Object {
    $tab  = $_.IndexOf("`t")
    $meta = $_.Substring(0, $tab).Split(' ')
    "$($meta[0]) $($meta[2]) 0`t$($_.Substring($tab + 1))"
}
$headLines = Get-ManifestLines -RawLines $headRaw -Exclude $receiptsDirNorm
$headTreeHash = Get-Sha256Hex -Text ($headLines -join "`n")

# binds_commit: true when staged == HEAD manifest. Null is reserved for the
# stage->gate->commit workflow where the commit does not yet exist; in THIS
# script HEAD always exists, so a mismatch is a precondition failure, never
# false (schema: "Never FALSE").
$bindsCommit = ($boundTreeHash -eq $headTreeHash)

# The receipt field. Never false: a mismatch is emitted as null, and the
# staged_matches_head precondition below fails the gate.
$bindsCommitField = if ($bindsCommit) { $true } else { $null }

# ---------------------------------------------------------------------------
# 3. Preconditions. Fail closed: a missing precondition is a failed gate,
#    never a skipped step. SWAP 7: add every exclusive resource the steps need.
# ---------------------------------------------------------------------------
$preconditions = [ordered]@{}

$preconditions['head_readable']        = $true
$preconditions['staged_matches_head']  = $bindsCommit
$preconditions['working_tree_clean']   = (-not $workingTreeDirty) -or (-not $DirtyTreeIsFailure)

# git C-quotes a path with any byte outside ASCII (core.quotePath), so its
# ls-files line starts with a double quote and the binding's prefix exclusion
# cannot see that it lies in the receipts directory. The binding rule is
# immutable, so such a path fails the gate closed instead (FAILURE-LOG
# DEFECT-8, fix plan amendment A2).
function ConvertFrom-GitQuotedPath {
    param([string] $Quoted)
    $inner = $Quoted.Substring(1, $Quoted.Length - 2)
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $escapes = @{ 'a' = 7; 'b' = 8; 't' = 9; 'n' = 10; 'v' = 11; 'f' = 12; 'r' = 13; '"' = 34; '\' = 92 }
    $i = 0
    while ($i -lt $inner.Length) {
        $ch = $inner[$i]
        if ($ch -eq '\' -and $i + 1 -lt $inner.Length) {
            $next = [string]$inner[$i + 1]
            if ($next -match '^[0-7]$' -and $i + 3 -lt $inner.Length) {
                $bytes.Add([Convert]::ToByte($inner.Substring($i + 1, 3), 8)); $i += 4; continue
            }
            if ($escapes.ContainsKey($next)) { $bytes.Add([byte]$escapes[$next]); $i += 2; continue }
        }
        foreach ($b in [System.Text.Encoding]::UTF8.GetBytes([string]$ch)) { $bytes.Add($b) }
        $i++
    }
    return [System.Text.Encoding]::UTF8.GetString($bytes.ToArray())
}
$quotedReceiptPaths = @(foreach ($l in (@($stagedRaw) + @($headRaw))) {
    if (-not $l) { continue }
    $tab = $l.IndexOf("`t")
    if ($tab -lt 0) { continue }
    $p = $l.Substring($tab + 1)
    if ($p.Length -lt 2 -or -not ($p.StartsWith('"') -and $p.EndsWith('"'))) { continue }
    if ((ConvertFrom-GitQuotedPath $p).Replace('\','/').StartsWith($receiptsDirNorm, [System.StringComparison]::Ordinal)) { $p }
})
$preconditions['receipts_paths_unquoted'] = $quotedReceiptPaths.Count -eq 0

# The binding excludes everything under the receipts directory, so a file there
# is bound by nothing. Only the shapes the protocol itself writes may exist
# (harness N1): gate receipts, agent receipts, reviews, and the directory's own
# README and keep-file. Anything else fails the gate, whoever committed it.
$lawfulReceiptNames = @(
    '^[0-9a-f]{12}\.json$'
    '^[A-Za-z0-9][\w.-]*\.agent\.json$'
    '^[A-Za-z0-9][\w.-]*\.review\.(md|json)$'
    '^README\.md$'
    '^\.gitkeep$'
)
$unlawfulReceiptPaths = @(foreach ($l in (@($stagedRaw) + @($headRaw))) {
    if (-not $l) { continue }
    $tab = $l.IndexOf("`t")
    if ($tab -lt 0) { continue }
    $path = $l.Substring($tab + 1).Replace('\', '/')
    if (-not $path.StartsWith($receiptsDirNorm, [System.StringComparison]::Ordinal)) { continue }
    $name = $path.Substring($receiptsDirNorm.Length)
    if ($name.Contains('/')) { $path; continue }
    if (@($lawfulReceiptNames | Where-Object { $name -cmatch $_ }).Count -eq 0) { $path }
})
$preconditions['receipts_dir_contents_lawful'] = @($unlawfulReceiptPaths | Sort-Object -Unique).Count -eq 0

# Who is gating. Case-sensitive, because the receipt schema's enum is.
$galRole = $env:GAL_ROLE
$preconditions['role_declared'] = @('agent', 'supervisor', 'operator') -ccontains $galRole

# The plan unit the packet serves (GAL-D44). The status snapshot derives a unit's
# status from these two fields, so a malformed declaration is refused here rather
# than miscounted there.
$galUnit = $env:GAL_UNIT
$galUnitCloses = $env:GAL_UNIT_CLOSES
$unitField = $null
$closesUnitField = $null
if ([string]::IsNullOrEmpty($galUnit)) {
    $preconditions['unit_declared_well'] = [string]::IsNullOrEmpty($galUnitCloses)
} else {
    $unitIdOk = $galUnit -cmatch '^[A-Z][A-Za-z0-9-]*$'
    $closesOk = @('true', 'false') -ccontains $galUnitCloses
    $preconditions['unit_declared_well'] = $unitIdOk -and $closesOk
    if ($unitIdOk -and $closesOk) {
        $unitField = $galUnit
        $closesUnitField = ($galUnitCloses -ceq 'true')
    }
}

# Who wrote the packet (GAL-D47). The runs come from the cursor; the commits come
# from git. A run's commits are the ones between its two tips, and each must carry
# that run's seat as its author. Any other commit on the branch must be the
# supervisor's, or a copy of a run's commit made by cherry-pick -x when the branch
# was re-cut.
# A JSON text with one key stated twice silently keeps only the last value in
# ConvertFrom-Json, so a blocking finding written first can vanish (harness
# F11). Refuse the text instead; the writer is the supervisor, so this is a
# mistake to surface, not an attack to absorb.
function Assert-UniqueJsonKeys {
    param([string] $Text, [string] $What)
    # Unreadable text is not this check's finding: the JSON parse below it
    # answers 'not JSON' in the caller's own words.
    try { $doc = [System.Text.Json.JsonDocument]::Parse($Text) } catch { return }
    try {
        $stack = [System.Collections.Generic.Stack[System.Text.Json.JsonElement]]::new()
        $stack.Push($doc.RootElement)
        while ($stack.Count -gt 0) {
            $el = $stack.Pop()
            if ($el.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
                foreach ($prop in $el.EnumerateObject()) {
                    if (-not $names.Add($prop.Name)) { throw "$What holds the key '$($prop.Name)' twice" }
                    $stack.Push($prop.Value)
                }
            } elseif ($el.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
                foreach ($item in $el.EnumerateArray()) { $stack.Push($item) }
            }
        }
    } finally { $doc.Dispose() }
}

function Read-AgentRun {
    param([string] $Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { throw 'GAL_AGENT_RUNS is not set' }
    try { Assert-UniqueJsonKeys $Text 'GAL_AGENT_RUNS' } catch { throw $_.Exception.Message }
    try { $parsed = ConvertFrom-Json -InputObject $Text -NoEnumerate } catch { throw 'GAL_AGENT_RUNS is not JSON' }
    if ($parsed -isnot [array]) { throw 'GAL_AGENT_RUNS is not a JSON array' }
    if ($parsed.Count -eq 0) { throw 'GAL_AGENT_RUNS holds no run' }
    $patterns = [ordered]@{
        seat       = '^(codex|gemini)-[a-z]$'
        profile    = '^(codex|antigravity)$'
        model      = '^[a-z0-9][a-z0-9.-]*$'
        effort     = '^[a-z]+$'
        started_at = '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$'
        ended_at   = '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$'
        tip_before = '^[0-9a-f]{40}$'
        tip_after  = '^[0-9a-f]{40}$'
        outcome    = '^(ended|quota|billing|auth|transient|failed)$'
    }
    $number = 0
    foreach ($entry in $parsed) {
        $number++
        if ($entry -isnot [pscustomobject]) { throw "run $number is not an object" }
        $names = @($entry.PSObject.Properties.Name)
        if ($names -cnotcontains 'run' -or $entry.run -isnot [long] -or $entry.run -ne $number) { throw "run $number is not numbered $number" }
        $run = [ordered]@{ run = $number }
        foreach ($field in $patterns.Keys) {
            $value = if ($names -ccontains $field) { $entry.$field } else { $null }
            if ($value -is [datetime]) { $value = $value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture) }
            if ($value -isnot [string] -or $value -cnotmatch $patterns[$field]) { throw "run $number has no valid $field" }
            $run[$field] = $value
        }
        $run
    }
}

function Read-CommitRange {
    param([string] $From, [string] $To)
    # Fields are separated by the ASCII unit separator, which cannot be typed
    # into a name by accident; the sha comes first, so a name cannot forge it.
    $lines = @(& git log --reverse --topo-order '--format=%H%x1f%an%x1f%ae' "$From..$To" -- 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "git cannot read the commits from $From to $To" }
    foreach ($line in $lines) {
        $part = $line.Split([char]0x1f)
        [pscustomobject]@{ Sha = $part[0]; Name = $part[1]; Identity = "$($part[1]) <$($part[2])>" }
    }
}

# Which vendor's models a profile runs.
$vendorOf = @{ codex = 'openai'; antigravity = 'google' }

# Returns the vendors that wrote part of the packet, sorted.
# What one commit touched, from its first parent.
function Get-TouchedPaths {
    param([string] $Sha)
    $touched = (@(& git show -m --no-renames --format= --name-only -z $Sha) -join "`n").Split([char]0) | Where-Object { $_ }
    if ($LASTEXITCODE -ne 0) { throw "git cannot read commit $Sha" }
    return ,@($touched | ForEach-Object { $_.Replace('\', '/') })
}

# An agent may write anywhere except: under the receipts directory, where only
# its own agent receipt may go (harness F3, N1); and the sealed paths (N2, F2).
function Assert-AgentPaths {
    param([string] $Sha)
    $ownReceipt = if ($env:GAL_PACKET) { "$receiptsDirNorm$($env:GAL_PACKET).agent.json" } else { $null }
    foreach ($path in (Get-TouchedPaths $Sha)) {
        if ($path.StartsWith($receiptsDirNorm, [System.StringComparison]::Ordinal)) {
            if ($path -cne $ownReceipt) { throw "commit $Sha writes $path under the receipts directory, which is not its own agent receipt" }
            continue
        }
        foreach ($sealed in $AgentSealedPaths) {
            if (-not $sealed) { continue }
            $hit = if ($sealed.EndsWith('/')) { $path.StartsWith($sealed, [System.StringComparison]::Ordinal) } else { $path -ceq $sealed }
            if ($hit) { throw "commit $Sha touches sealed path ${path}; no agent commit may" }
        }
    }
}

# The patch a commit carries, for content comparison (harness F8). Null when
# the commit changes nothing.
function Get-PatchId {
    param([string] $Sha)
    $line = @(& git diff-tree --patch --no-renames $Sha | & git patch-id --stable) | Select-Object -First 1
    if ($LASTEXITCODE -ne 0 -or -not $line) { return $null }
    return ([string]$line).Split(' ')[0]
}

function Assert-AgentRunCover {
    param([object[]] $Runs, [string] $Main, [string] $Supervisor, [string] $Head)
    $owner = @{}
    $writers = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($run in $Runs) {
        & git merge-base --is-ancestor $run.tip_before $run.tip_after 2>$null
        if ($LASTEXITCODE -ne 0) { throw "run $($run.run): tip_after does not descend from tip_before in this repository" }
        $commits = @(Read-CommitRange $run.tip_before $run.tip_after)
        foreach ($c in $commits) {
            if ($owner.ContainsKey($c.Sha)) { throw "commit $($c.Sha) belongs to runs $($owner[$c.Sha].run) and $($run.run)" }
            if ($c.Name -cne "GAL agent ($($run.seat))") { throw "commit $($c.Sha) is in run $($run.run) but does not carry the name of seat $($run.seat)" }
            Assert-AgentPaths $c.Sha
            $owner[$c.Sha] = $run
        }
        $run['commits'] = [string[]]@($commits | ForEach-Object { $_.Sha })
        if ($commits.Count -gt 0) { $null = $writers.Add($vendorOf[$run.profile]) }
    }
    $base = & git rev-parse --verify --quiet "refs/heads/$Main^{commit}" 2>$null
    if ($LASTEXITCODE -ne 0) { throw "the integration branch $Main is not in this repository" }
    foreach ($c in @(Read-CommitRange $base $Head)) {
        if ($owner.ContainsKey($c.Sha)) { continue }
        if ($c.Identity -ceq $Supervisor) {
            $touched = (@(& git show -m --no-renames --format= --name-only -z $c.Sha) -join "`n").Split([char]0) | Where-Object { $_ }
            if ($LASTEXITCODE -ne 0) { throw "git cannot read commit $($c.Sha)" }
            foreach ($path in $touched) {
                if (-not (Test-SupervisorPath $path)) { $null = $writers.Add($SupervisorVendor); break }
            }
            continue
        }
        $sources = @(foreach ($line in @(& git show -s '--format=%B' $c.Sha)) { if ($line -cmatch '^\(cherry picked from commit ([0-9a-f]{40})\)$') { $Matches[1] } })
        # A copy is trusted only when it carries the owned commit's exact patch
        # (harness F8), under the seat's name, and writes only what an agent may.
        $copyOf = @($sources | Where-Object {
            $owner.ContainsKey($_) -and $c.Name -ceq "GAL agent ($($owner[$_].seat))" -and
            ($null -ne (Get-PatchId $_)) -and ((Get-PatchId $c.Sha) -ceq (Get-PatchId $_))
        })
        if ($copyOf.Count -gt 0) { Assert-AgentPaths $c.Sha; continue }
        throw "commit $($c.Sha) belongs to no run and is not the supervisor's"
    }
    return [string[]]@($writers)
}

function Test-SupervisorPath {
    param([string] $Path)
    foreach ($allowed in @($receiptsDirNorm) + $SupervisorPaths) {
        if ($Path -ceq $allowed) { return $true }
        if ($allowed.EndsWith('/') -and $Path.StartsWith($allowed, [System.StringComparison]::Ordinal)) { return $true }
    }
    return $false
}

# The reviews of the packet (GAL-D51), as protocol/review.schema.json describes.
# Every field is checked here, because the schema file need not be in the tree.
function Read-Review {
    param([string] $Text, [string] $Packet)
    if ([string]::IsNullOrWhiteSpace($Text)) { throw 'no review was given in GAL_REVIEWS' }
    try { Assert-UniqueJsonKeys $Text 'GAL_REVIEWS' } catch { throw $_.Exception.Message }
    try { $parsed = ConvertFrom-Json -InputObject $Text -NoEnumerate } catch { throw 'GAL_REVIEWS is not JSON' }
    if ($parsed -isnot [array]) { throw 'GAL_REVIEWS is not a JSON array' }
    if ($parsed.Count -eq 0) { throw 'no review was given in GAL_REVIEWS' }
    $read = {
        param($From, [string] $Field, [string] $Pattern, [string] $What)
        $value = if ($From -is [pscustomobject] -and @($From.PSObject.Properties.Name) -ccontains $Field) { $From.$Field } else { $null }
        if ($value -isnot [string] -or $value -cnotmatch $Pattern) { throw "$What has no valid $Field" }
        $value
    }
    $number = 0
    foreach ($entry in $parsed) {
        $number++
        $what = "review $number"
        $null = & $read $entry 'schema' '^gal-review-v1$' $what
        $named = & $read $entry 'packet' '\S' $what
        if ($named -cne $Packet) { throw "$what is of packet $named" }
        $reviewer = if (@($entry.PSObject.Properties.Name) -ccontains 'reviewer') { $entry.reviewer } else { $null }
        $review = [ordered]@{
            vendor = & $read $reviewer 'vendor' '^(anthropic|openai|google)$' "$what reviewer"
            seat   = & $read $reviewer 'seat' '^(pm|(codex|gemini)-[a-z])$' "$what reviewer"
            model  = & $read $reviewer 'model' '^[a-z0-9][a-z0-9.-]*$' "$what reviewer"
            tip    = & $read $entry 'tip' '^[0-9a-f]{40}$' $what
        }
        $seatVendor = switch -Regex -CaseSensitive ($review.seat) { '^codex-' { 'openai' } '^gemini-' { 'google' } default { $SupervisorVendor } }
        if ($review.vendor -cne $seatVendor) { throw "$what names seat $($review.seat) and vendor $($review.vendor), which do not match" }
        if (@($entry.PSObject.Properties.Name) -cnotcontains 'findings' -or $entry.findings -isnot [array]) { throw "$what has no list of findings" }
        $review['findings'] = @($entry.findings).Count
        $review['blocking'] = 0
        $review['open'] = [System.Collections.Generic.List[string]]::new()
        $n = 0
        foreach ($f in $entry.findings) {
            $n++
            $which = "$what finding $n"
            $severity = & $read $f 'severity' '^(blocking|advisory)$' $which
            $null = & $read $f 'location' '\S' $which
            $null = & $read $f 'reason' '\S' $which
            $disposition = & $read $f 'disposition' '^(open|fixed|rejected|parked)$' $which
            $fields = @($f.PSObject.Properties.Name)
            if ($fields -cnotcontains 'invariant' -or $f.invariant -isnot [bool]) { throw "$which does not say whether it is about an invariant" }
            if ($disposition -ceq 'rejected') { $null = & $read $f 'disposition_reason' '\S' "$which is rejected and" }
            if ($severity -ceq 'blocking') { $review['blocking']++ }
            if ($disposition -ceq 'open') { $review['open'].Add("$which has no disposition") }
            elseif ($severity -ceq 'blocking' -and $disposition -ceq 'parked') { $review['open'].Add("$which is blocking and waits for the operator") }
            elseif ($severity -ceq 'blocking' -and $disposition -ceq 'rejected' -and $f.invariant) { $review['open'].Add("$which is blocking and about an invariant, so only the operator may reject it") }
        }
        $review
    }
}

function Assert-ReviewCover {
    param([object[]] $Reviews, [string[]] $Writers, [string] $Head)
    $number = 0
    foreach ($r in $Reviews) {
        $number++
        if ($r.tip -cne $Head) { throw "review $number is of tip $($r.tip), not $Head" }
        if ($r.open.Count -gt 0) { throw $r.open[0] }
    }
    foreach ($w in $Writers) {
        if (@($Reviews | Where-Object { $_.vendor -cne $w }).Count -eq 0) { throw "work by $w was reviewed only by $w itself" }
    }
}

$agentRuns = $null
$writtenBy = $null
$agentRunsProblem = $null
if ($galRole -ceq 'supervisor' -and $env:GAL_PACKET) {
    try {
        $declaredRuns = @(Read-AgentRun $env:GAL_AGENT_RUNS)
        $writtenBy = [string[]]@(Assert-AgentRunCover -Runs $declaredRuns -Main $MainBranch -Supervisor $SupervisorIdentity -Head $headAtStart)
        $agentRuns = $declaredRuns
    } catch {
        $agentRunsProblem = $_.Exception.Message
    }
    $preconditions['agent_runs_cover_packet'] = $null -eq $agentRunsProblem
}

# SWAP 7 begin ------------------------------------------------------------
# Example: an integration test database.
$preconditions['test_database_url_set'] = -not [string]::IsNullOrWhiteSpace($env:TEST_DATABASE_URL)
# Example: a container daemon, only if a step needs it.
# $preconditions['docker_daemon_reachable'] = (& docker info 2>$null; $LASTEXITCODE -eq 0)
# SWAP 7 end --------------------------------------------------------------

$databaseCount = $null
if ($RecordDatabaseCount) {
    $recorded = $false
    try {
        $probe = @(& $RecordDatabaseCount)
        if ($probe.Count -eq 1 -and ($probe[0] -is [int] -or $probe[0] -is [long])) {
            $databaseCount = [long]$probe[0]
            $recorded = $true
        }
    } catch {
        $recorded = $false
    }
    $preconditions['database_count_recorded'] = $recorded
}

$toolchain = $null
if ($ToolchainName) {
    # SWAP 2: adapt the version probe and the pin read to your toolchain.
    $ver = $null
    try { $ver = ((& $ToolchainName --version 2>$null) -split ' ')[1] } catch {}
    $pin = $null
    if ($ToolchainPinFile -and (Test-Path $ToolchainPinFile)) {
        $m = Select-String -Path $ToolchainPinFile -Pattern 'channel\s*=\s*"([^"]+)"' | Select-Object -First 1
        if ($m) { $pin = $m.Matches[0].Groups[1].Value }
    }
    # A pin that is a version must equal the probed version. A pin that names a
    # channel (stable, beta, nightly, nightly-<date>) cannot be compared with a
    # version number, so it is recorded as a channel and matches. Either way the
    # toolchain must actually answer the probe.
    $pinKind = $null
    if ($null -ne $pin) { $pinKind = if ($pin -match '^[0-9]+(\.[0-9]+)*$') { 'version' } else { 'channel' } }
    $toolchain = [ordered]@{ name = $ToolchainName }
    if ($null -ne $ver) { $toolchain['version'] = $ver }
    $toolchain['pin']         = $pin
    $toolchain['pin_kind']    = $pinKind
    $toolchain['matches_pin'] = ($null -ne $ver) -and (($null -eq $pin) -or ($pinKind -eq 'channel') -or ($ver -eq $pin))
    $preconditions['toolchain_matches_pin'] = [bool]$toolchain.matches_pin
}

$allPreconditionsHeld = -not ($preconditions.Values -contains $false)

# ---------------------------------------------------------------------------
# 4. Step registry. SWAP 2: this is your validation suite. Keep blocking and
#    advisory explicit. An advisory step that fails on every receipt has become
#    noise; fix it or formally accept it with a dated entry.
#    kind 'native' (the default): the step must run a native command, and its
#    exit code decides. kind 'cmdlet': no native command; the step passes when
#    it raises no terminating error.
# ---------------------------------------------------------------------------
$steps = @(
    # SWAP 2 begin --------------------------------------------------------
    @{ name='fmt';            blocking=$true;  cmd={ & cargo fmt --all -- --check } },
    @{ name='check';          blocking=$true;  cmd={ & cargo check --workspace } },
    @{ name='clippy';         blocking=$true;  cmd={ & cargo clippy --workspace --all-targets --all-features -- -D warnings } },
    @{ name='test-workspace'; blocking=$true;  cmd={ & cargo test --workspace --all-features --no-fail-fast } },
    @{ name='doc';            blocking=$true;  cmd={ $env:RUSTDOCFLAGS='-D warnings'; & cargo doc --workspace --all-features --no-deps } },
    @{ name='gitleaks';       blocking=$true;  cmd={ & gitleaks detect --no-banner --redact --source . } },
    @{ name='audit';          blocking=$false; cmd={ & cargo audit } }
    # SWAP 2 end ----------------------------------------------------------
)

if ($StepsFile) {
    try {
        $registry = Import-PowerShellDataFile -LiteralPath $StepsFile
        $steps = @(foreach ($e in $registry.Steps) {
            $k = if ($e.ContainsKey('kind')) { [string]$e.kind } else { 'native' }
            if ($k -cnotin @('native', 'cmdlet')) { throw "step '$($e.name)' has kind '$k'; expected native or cmdlet" }
            @{ name = [string]$e.name; blocking = [bool]$e.blocking; kind = $k; cmd = [scriptblock]::Create([string]$e.run); src = [string]$e.run }
        })
        if ($steps.Count -eq 0) { throw 'the steps file declares no steps' }
    } catch {
        $host.UI.WriteErrorLine("gate: cannot read steps file ${StepsFile}: $($_.Exception.Message)")
        exit 2
    }
}

$stepResults = @()
if ($allPreconditionsHeld) {
    foreach ($s in $steps) {
        $kind = if ($s.ContainsKey('kind') -and $s.kind) { $s.kind } else { 'native' }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $exit = $null
        $passed = $false
        $note = $null
        # Each step runs in a child process (harness F6): an `exit` inside a
        # step then ends the step, never this gate, and with the native error
        # preference a failing command fails the step even when a later command
        # in the same step exits 0. 96 carries a terminating error out, 97 says
        # no native command ran; both are this wrapper's own, not the step's.
        $src = if ($s.ContainsKey('src') -and $s.src) { [string]$s.src } else { [string]$s.cmd }
        $pref = if ($kind -eq 'cmdlet') { '$false' } else { '$true' }
        $tail = if ($kind -eq 'cmdlet') { 'exit 0' } else { 'if ($null -eq $global:LASTEXITCODE) { exit 97 }; exit $global:LASTEXITCODE' }
        $wrapper = @(
            "`$ErrorActionPreference = 'Stop'; `$PSNativeCommandUseErrorActionPreference = $pref; `$global:LASTEXITCODE = `$null"
            "try { & { $src } *>&1 | Out-Null } catch { [Console]::Error.WriteLine('GATE-STEP-TERMINATING: ' + `$_.Exception.Message); if (`$null -ne `$global:LASTEXITCODE -and `$global:LASTEXITCODE -ne 0) { exit `$global:LASTEXITCODE }; exit 96 }"
            $tail
        ) -join '; '
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($wrapper))
        $said = @(& pwsh -NoProfile -NonInteractive -EncodedCommand $encoded 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        if ($code -eq 96) {
            $m = @($said | Where-Object { "$_".StartsWith('GATE-STEP-TERMINATING: ', [System.StringComparison]::Ordinal) }) | Select-Object -First 1
            $note = 'terminating error: ' + $(if ($m) { ([string]$m).Substring(23) } else { 'the step ended it' })
        } elseif ($code -eq 97) {
            if ($kind -ne 'cmdlet') { $note = 'no native command ran' } else { $passed = $true }
        } else {
            $exit = $code
            $passed = ($code -eq 0)
        }
        $sw.Stop()
        $result = [ordered]@{
            name        = $s.name
            blocking    = [bool]$s.blocking
            passed      = $passed
            exit_code   = $exit
            duration_ms = [int]$sw.ElapsedMilliseconds
        }
        if ($null -ne $note) { $result['note'] = $note }
        $stepResults += $result
    }
} else {
    # Preconditions failed: record every step as not run, blocking ones as
    # failed, so the receipt is honest about what did not happen.
    foreach ($s in $steps) {
        $stepResults += [ordered]@{
            name        = $s.name
            blocking    = [bool]$s.blocking
            passed      = $false
            exit_code   = $null
            duration_ms = $null
            note        = 'not run: precondition failed'
        }
    }
}

# Cross-vendor review (GAL-D51). Built in and last, so that no step registry can
# leave it out. A review is the supervisor's evidence, so the step applies only to
# the supervisor's gate on a packet. Elsewhere the receipt names the condition and
# the skip, as GAL-D20 asks.
$reviews = $null
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$note = $null
$passed = $false
if ($galRole -cne 'supervisor' -or -not $env:GAL_PACKET) {
    $passed = $true
    $note = "not applicable (GAL-D51): only the supervisor's gate on a packet needs a review; this is $(if (-not $env:GAL_PACKET) { 'a gate outside a packet' } else { "the gate of role '$galRole'" })"
} elseif (-not $allPreconditionsHeld) {
    $note = 'not run: precondition failed'
} else {
    try {
        $given = @(Read-Review $env:GAL_REVIEWS $env:GAL_PACKET)
        $reviews = @($given | ForEach-Object { [ordered]@{ vendor = $_.vendor; seat = $_.seat; model = $_.model; tip = $_.tip; findings = $_.findings; blocking = $_.blocking } })
        Assert-ReviewCover -Reviews $given -Writers $writtenBy -Head $headAtStart
        $passed = $true
    } catch {
        $note = $_.Exception.Message
    }
}
$result = [ordered]@{ name = 'cross-vendor-review'; blocking = $true; passed = $passed; exit_code = $null; duration_ms = [int]$sw.ElapsedMilliseconds }
if ($note) { $result['note'] = $note }
$stepResults += $result

# ---------------------------------------------------------------------------
# 5. Stability: HEAD must not have moved, the staged manifest must not have
#    changed, and the working tree must still be clean at the end, or the
#    receipt binds nothing.
# ---------------------------------------------------------------------------
$headAtEnd = (& git rev-parse HEAD)
$stagedRawEnd = @(& git ls-files -s)
$stagedEndHash = Get-Sha256Hex -Text ((Get-ManifestLines -RawLines $stagedRawEnd -Exclude $receiptsDirNorm) -join "`n")
$dirtyAtEnd = (Get-DirtyPaths).Count -gt 0
$stableDuringRun = ($headAtEnd -eq $headAtStart) -and ($stagedEndHash -eq $boundTreeHash) -and (-not $dirtyAtEnd)

# ---------------------------------------------------------------------------
# 6. Verdict and receipt.
# ---------------------------------------------------------------------------
$gatingFailed = @($stepResults | Where-Object { $_.blocking -and -not $_.passed }).Count
$allPassed = ($gatingFailed -eq 0) -and $allPreconditionsHeld -and $stableDuringRun

$generatedBy = [ordered]@{}
if ($preconditions['role_declared']) { $generatedBy['role'] = $galRole }
$generatedBy['identity'] = if ($env:GAL_IDENTITY) { $env:GAL_IDENTITY } else { [Environment]::UserName }
if ($env:GAL_JOB_ID) { $generatedBy['job_id'] = $env:GAL_JOB_ID }

$receipt = [ordered]@{
    schema               = 'gal-gate-receipt-v2'
    receipt_id           = $receiptId
    packet               = $(if ($env:GAL_PACKET) { $env:GAL_PACKET } else { $null })
    unit                 = $unitField
    closes_unit          = $closesUnitField
    agent_runs           = $agentRuns
    agent_runs_problem   = $agentRunsProblem
    written_by           = $writtenBy
    reviews              = $reviews
    timestamp_utc        = (NowZ)
    head_commit_at_gen   = $headAtStart
    git_head_at_start    = $headAtStart
    git_head_at_end      = $headAtEnd
    stable_during_run    = $stableDuringRun
    bound_tree_hash      = $boundTreeHash
    binds_commit         = $bindsCommitField
    binding_rule_version = 1
    working_tree_dirty   = $workingTreeDirty
    preconditions        = $preconditions
    database_count       = $databaseCount
    steps                = $stepResults
    gating_steps_failed  = $gatingFailed
    all_passed           = $allPassed
    generated_by         = $generatedBy
    container_build_proof = $null
}
if ($null -ne $toolchain) { $receipt['toolchain'] = $toolchain }

New-Item -ItemType Directory -Force -Path $receiptsDirNorm | Out-Null
$receiptPath = Join-Path $receiptsDirNorm "$receiptId.json"
$receiptText = ($receipt | ConvertTo-Json -Depth 8)
$receiptText | Set-Content -Path $receiptPath -Encoding utf8 -NoNewline
# The hash of the exact bytes written, printed so the caller can refuse a
# receipt rewritten after this gate exits (harness F5). The exit code is
# primary: a receipt that disagrees with it is a failed gate.
$receiptSha = Get-Sha256Hex -Text $receiptText

# ---------------------------------------------------------------------------
# 7. Report. One line a supervisor can grep.
# ---------------------------------------------------------------------------
$verdict = if ($allPassed) { 'PASS' } else { 'FAIL' }
Write-Host ("RESULT {0}  receipt={1}  head={2}  binds_commit={3}  blocking_failed={4}  stable={5}  preconditions_ok={6}" -f `
    $verdict, $receiptId, $headAtStart.Substring(0,12), $(if ($bindsCommit) { 'true' } else { 'null' }), $gatingFailed, $stableDuringRun, $allPreconditionsHeld)
Write-Host ("RECEIPT sha256={0} file={1}.json" -f $receiptSha, $receiptId)
if ($agentRunsProblem) { Write-Host "  agent runs refused: $agentRunsProblem" }
foreach ($r in $stepResults) {
    $tag = if ($r.blocking) { 'BLOCK' } else { 'ADVIS' }
    Write-Host ("  [{0}] {1,-16} {2}" -f $tag, $r.name, $(if ($r.passed) { 'ok' } elseif ($r.Contains('note')) { "FAIL ($($r.note))" } else { "FAIL (exit $($r.exit_code))" }))
}

exit $(if ($allPassed) { 0 } else { 1 })
