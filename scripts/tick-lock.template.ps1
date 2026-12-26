<#
tick-lock.ps1

The supervisor mutex (pm-tick step 1 and 9b), as compare-and-swap operations on
one git ref. Every acquisition writes a fresh commit object, never a commit that
already exists, so two concurrent writers can never both succeed by writing the
same value, a steal always moves the reflog, and a crashed owner's release can
never delete a lock it no longer holds. Those three failures are real in the
bare-update-ref form this script replaces (harness case family LCK, finding F1;
adopted as GAL-D56).

Actions, exactly one per call:

  -Acquire -JobId <id>
      Take a lock that does not exist. Exit 0 and print the lock as JSON, or
      exit 11 when another holder exists (that is a quiet, successful tick).

  -Steal -JobId <id> -ObservedOld <sha>
      Take over a crashed holder's lock. Refused (exit 12) while the observed
      lock commit is younger than -StaleMinutes. Exit 13 when the compare and
      swap loses, because the ref no longer holds -ObservedOld.

  -Release -Value <sha>
      Delete the lock by compare-and-swap against the value this tick wrote at
      1a or 1b. Exit 14 when the ref does not hold that value any more; the
      lock then belongs to someone else and must be left alone.

  -Read
      Print the lock as JSON: held, value, job_id, held_since, stale. Never
      writes.

The lock value is a commit on the empty tree whose message carries the job id,
the host time and a fresh nonce. Its committer timestamp is the holder's start
time, which survives even though `update-ref -d` drops the reflog.
#>
[CmdletBinding()]
param(
    [switch] $Acquire,
    [switch] $Steal,
    [switch] $Release,
    [switch] $Read,

    # The tick id of the caller, recorded in the lock commit's message.
    [string] $JobId,

    # Steal: the lock value observed before deciding to steal.
    [string] $ObservedOld,

    # Release: the value this tick wrote.
    [string] $Value,

    [string] $LockRef = 'refs/pm/tick-lock',

    # A holder younger than this many minutes may not be stolen from.
    [ValidateRange(1, 10080)] [int] $StaleMinutes = 50
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ExitHeld = 11
$ExitFresh = 12
$ExitLost = 13
$ExitNotYours = 14

function Stop-Lock([int] $Code, [string] $Message) { [Console]::Error.WriteLine("tick-lock: $Message"); exit $Code }
function Write-Lock($Object) { [Console]::Out.WriteLine((ConvertTo-Json -InputObject $Object -Depth 4 -Compress)); exit 0 }

$chosen = @($Acquire, $Steal, $Release, $Read | Where-Object { $_ }).Count
if ($chosen -ne 1) { Stop-Lock 2 'give exactly one of -Acquire, -Steal, -Release, -Read' }

if (-not (& git rev-parse --show-toplevel 2>$null)) { Stop-Lock 2 'not inside a git repository' }

$emptyTree = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
function Get-LockValue { $v = & git rev-parse --verify --quiet "$LockRef^{commit}" 2>$null; if ($LASTEXITCODE -eq 0 -and $v) { return "$v" } return $null }

# One fresh, never-before-seen commit per acquisition. The identity is fixed so
# that uniqueness comes from the message alone, and the message carries the
# caller, the host clock and a nonce.
function New-LockCommit([string] $Job, [string] $Kind) {
    if ([string]::IsNullOrWhiteSpace($Job)) { Stop-Lock 2 "-JobId is required to $Kind" }
    $saved = @{}
    $identity = @{
        GIT_AUTHOR_NAME = 'GAL tick-lock'; GIT_AUTHOR_EMAIL = 'tick-lock@gal.invalid'
        GIT_COMMITTER_NAME = 'GAL tick-lock'; GIT_COMMITTER_EMAIL = 'tick-lock@gal.invalid'
    }
    foreach ($k in $identity.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $identity[$k]) }
    try {
        $msg = "pm-tick-lock $Kind $Job $([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')) $([guid]::NewGuid().ToString('N'))"
        $commit = (& git commit-tree $emptyTree -m $msg 2>$null)
        if ($LASTEXITCODE -ne 0 -or -not $commit) { Stop-Lock 2 'git commit-tree failed; the lock value cannot be made' }
        return "$commit".Trim()
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
}

function Read-LockCommit([string] $Sha) {
    $lines = @(& git show -s --format='%ct%n%s' $Sha 2>$null)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -lt 2) { return $null }
    $since = [DateTimeOffset]::FromUnixTimeSeconds([long]$lines[0]).UtcDateTime
    $job = $null
    $m = [regex]::Match($lines[1], '^pm-tick-lock (?:acquire|steal) (\S+) ')
    if ($m.Success) { $job = $m.Groups[1].Value }
    return [pscustomobject]@{ Since = $since; JobId = $job }
}

if ($Read) {
    $current = Get-LockValue
    if ($null -eq $current) { Write-Lock ([ordered]@{ held = $false }) }
    $meta = Read-LockCommit $current
    $out = [ordered]@{ held = $true; value = $current; job_id = $null; held_since = $null; stale = $null }
    if ($meta) {
        $out.job_id = $meta.JobId
        $out.held_since = $meta.Since.ToString('yyyy-MM-ddTHH:mm:ssZ')
        $out.stale = ([DateTime]::UtcNow - $meta.Since).TotalMinutes -gt $StaleMinutes
    }
    Write-Lock $out
}

if ($Acquire) {
    $new = New-LockCommit $JobId 'acquire'
    & git update-ref --create-reflog -m "pm tick lock acquire $JobId" $LockRef $new '' 2>$null
    if ($LASTEXITCODE -ne 0) { Stop-Lock $ExitHeld 'another tick holds the lock; exit quietly, that is a successful tick' }
    Write-Lock ([ordered]@{ action = 'acquired'; value = $new; job_id = $JobId })
}

if ($Steal) {
    if ($ObservedOld -notmatch '^[0-9a-f]{40}$') { Stop-Lock 2 '-ObservedOld must be the 40-character value observed before the steal' }
    $meta = Read-LockCommit $ObservedOld
    if ($null -eq $meta) { Stop-Lock $ExitLost 'the observed lock value is not readable here; observe it again' }
    $age = ([DateTime]::UtcNow - $meta.Since).TotalMinutes
    if ($age -le $StaleMinutes) { Stop-Lock $ExitFresh ("the holder is $([Math]::Round($age)) minute(s) old, within the $StaleMinutes-minute stale window; do not steal") }
    $new = New-LockCommit $JobId 'steal'
    & git update-ref --create-reflog -m "pm tick lock steal $JobId" $LockRef $new $ObservedOld 2>$null
    if ($LASTEXITCODE -ne 0) { Stop-Lock $ExitLost 'the lock moved since it was observed; another tick won the steal' }
    Write-Lock ([ordered]@{ action = 'stolen'; value = $new; job_id = $JobId; stolen_from = $meta.JobId })
}

if ($Release) {
    if ($Value -notmatch '^[0-9a-f]{40}$') { Stop-Lock 2 '-Value must be the 40-character value this tick wrote' }
    & git update-ref -d $LockRef $Value 2>$null
    if ($LASTEXITCODE -ne 0) { Stop-Lock $ExitNotYours 'the lock does not hold that value; it belongs to another tick now and stays' }
    Write-Lock ([ordered]@{ action = 'released'; value = $Value })
}
