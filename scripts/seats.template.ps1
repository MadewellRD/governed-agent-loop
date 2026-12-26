<#
.SYNOPSIS
  Says what a coding seat's ended job proves, whether a seat can work now, which
  seat comes next, and saves unfinished work (GAL-D48 to GAL-D50, SEAT-013,
  SEAT-011, SEAT-015, SEAT-016, SEAT-023, SEAT-024, SEAT-030 to SEAT-034, SEAT-040,
  SEAT-042, SEAT-045, SEAT-051 to SEAT-055, SEAT-102, SEAT-103 and SEAT-105).

.DESCRIPTION
  Prints one JSON object. It never writes the cursor: the supervisor copies the
  printed seat_status into the cursor's seats itself.

    -Classify    Reads the job record that seat-dispatch kept for one run, and
                 what the agent CLI recorded in the seat's own home. Returns one
                 outcome, checked in this order: ended, quota, billing, auth,
                 transient, failed. Anything not proven is failed, and a failed
                 job never cools a seat.
    -Probe       Asks one seat's CLI for its version, its login and its limits,
                 in the seat's container, without a model turn. dispatch is true
                 only when the seat can take a job now.
    -Select      Names the seat for the next job, from seats.json, the ledger and
                 the cursor, and for a packet in flight the number of its next
                 run, the run it continues and the run whose checkpoint it needs.
                 Runs nothing in a container.
    -Checkpoint  Saves a run's unfinished files as a commit at
                 refs/gal/checkpoint/<packet>/<run> in the packet's work volume.
    -Wake        Says what the cursor's wake_at means now: due, later, none or
                 unreadable (SEAT-053). Reads nothing but the cursor.
    -Homes       Reads back, for every seat, whether its home volume exists and
                 which containers mount it. private is true only when every home
                 exists and nothing but the seat's own container mounts it
                 (SEAT-011). Reads no file in a home.

  Text that an agent or a model wrote is never evidence. The outcomes rest on the
  error code and the limit windows in the Codex session file of this job's own
  thread, or on the Antigravity CLI's AGY_ERROR line together with
  agy usage --json. Those files sit where the agent could have written them, so a
  dishonest agent could still cool its own seat. It could not gain a run by it.

  Exit 90: refused. Exit 91: docker or git failed. Exit 0 otherwise, whatever the
  outcome is.

  Run from any path inside the repository:
      pwsh -NoProfile -Command "& ./scripts/seats.ps1 -Select"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, ParameterSetName = 'Classify')] [switch] $Classify,
    [Parameter(Mandatory, ParameterSetName = 'Probe')] [switch] $Probe,
    [Parameter(Mandatory, ParameterSetName = 'Select')] [switch] $Select,
    [Parameter(Mandatory, ParameterSetName = 'Checkpoint')] [switch] $Checkpoint,
    [Parameter(Mandatory, ParameterSetName = 'Wake')] [switch] $Wake,
    [Parameter(Mandatory, ParameterSetName = 'Homes')] [switch] $Homes,

    [Parameter(Mandatory, ParameterSetName = 'Classify')]
    [Parameter(Mandatory, ParameterSetName = 'Checkpoint')]
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9-]{0,40}$')] [string] $Packet,
    [Parameter(Mandatory, ParameterSetName = 'Classify')]
    [Parameter(Mandatory, ParameterSetName = 'Checkpoint')]
    [ValidateRange(1, 9999)] [int] $RunNumber,
    [Parameter(Mandatory, ParameterSetName = 'Classify')]
    [Parameter(Mandatory, ParameterSetName = 'Checkpoint')]
    [string] $Branch,

    # The job record's own status word, or why the job counts as ended without
    # one. Any other word is refused, because a job that has not ended proves
    # nothing (SEAT-034).
    [Parameter(Mandatory, ParameterSetName = 'Classify')] [AllowEmptyString()] [string] $JobStatus,

    [Parameter(Mandatory, ParameterSetName = 'Probe')]
    [ValidatePattern('^(codex|gemini)-[a-z]$')] [string] $Seat,

    # Profiles that must not be dispatched, after -Probe reported their version.
    [Parameter(ParameterSetName = 'Select')] [string[]] $PassOver = @(),
    # SEAT_HEADROOM_PERCENT: at or above this, a new packet goes to another seat
    # when one is ready.
    [Parameter(ParameterSetName = 'Select')] [ValidateRange(1, 100)] [int] $HeadroomPercent = 90,
    # MAX_RUNS_PER_PACKET: a packet that has used this many runs is parked.
    [Parameter(ParameterSetName = 'Select')] [ValidateRange(1, 100)] [int] $MaxRuns = 6,

    # SWAP 1: the integration branch, the loop home and the cursor.
    [string] $MainBranch = 'main',
    [string] $LoopHome = 'ops/pm',
    [string] $Cursor = '.worktrees/pm-setup/ops/pm/loop-state.json',
    # SWAP 3 and SWAP 8: the receipts directory and the ledger, repo-relative.
    [string] $ReceiptsDir = 'docs/gate-receipts',
    [string] $LedgerPath = 'docs/DECISIONS.md',

    # Passed to seat-container unchanged.
    [string] $Project = 'gal',
    [string] $ContainerDir,

    # The time to decide by. Only tests and replays set it.
    [string] $Now
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$ExitRefused = 90
$ExitEngine = 91
$RetrySeconds = 3600
$LoopHome = $LoopHome.TrimEnd('/')
$ReceiptsDir = $ReceiptsDir.TrimEnd('/')
if (-not $ContainerDir) { $ContainerDir = "$LoopHome/container" }

function Stop-Seats([int] $Code, [string] $Message) { [Console]::Error.WriteLine("seats: $Message"); exit $Code }
function Write-Result($Object) { [Console]::Out.WriteLine((ConvertTo-Json -InputObject $Object -Depth 10)); exit 0 }

# ---------------------------------------------------------------------------
# Times. ConvertFrom-Json turns some ISO strings into dates, so both are read.
# ---------------------------------------------------------------------------
function Get-Utc($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    return [datetime]::Parse("$Value", [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal')
}
function Format-Utc($Value) {
    if ($null -eq $Value) { return $null }
    return (Get-Utc $Value).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [cultureinfo]::InvariantCulture)
}
$clock = if ($Now) { Get-Utc $Now } else { [datetime]::UtcNow }

# ---------------------------------------------------------------------------
# Reading git, the configuration and the cursor.
# ---------------------------------------------------------------------------
function Invoke-Git([string[]] $GitArgs) {
    $ErrorActionPreference = 'Continue'
    $out = @(& git @GitArgs 2>$null | ForEach-Object { "$_" })
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
}
function Get-Committed([string] $Path) {
    $r = Invoke-Git @('show', "${MainBranch}:$Path")
    if ($r.Code -ne 0) { Stop-Seats $ExitRefused "$Path does not exist at $MainBranch" }
    return ($r.Out -join "`n") + "`n"
}
function Read-Config([string] $Name) {
    $text = Get-Committed "$LoopHome/$Name.json"
    $ok = $false
    try { $ok = Test-Json -Json $text -Schema (Get-Committed "$LoopHome/schema/$Name.schema.json") -ErrorAction SilentlyContinue } catch { $ok = $false }
    if (-not $ok) { Stop-Seats $ExitRefused "$Name.json does not match its schema; run seat-dispatch.ps1 -Action Check" }
    return $text | ConvertFrom-Json
}
function Get-Field($Object, [string] $Name) {
    if ($null -eq $Object -or $null -eq $Object.PSObject.Properties[$Name]) { return $null }
    return $Object.$Name
}
function Read-Json([string] $Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try { return [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $Path).ProviderPath) | ConvertFrom-Json } catch { return $null }
}
function Read-Cursor {
    $top = (Invoke-Git @('rev-parse', '--path-format=absolute', '--git-common-dir')).Out
    if ($top.Count -ne 1) { Stop-Seats $ExitRefused 'not inside a git repository' }
    $path = [System.IO.Path]::GetFullPath($Cursor, (Split-Path -Parent $top[0]))
    $c = Read-Json $path
    if ($null -eq $c) { Stop-Seats $ExitRefused "the cursor $path cannot be read; pass -Cursor" }
    return $c
}

# A seat with no entry in the cursor is ready (GAL-D47).
function New-Status([string] $Status, $Until, $Source, $Reason, $Usage) {
    return [ordered]@{ status = $Status; cooldown_until = (Format-Utc $Until); cooldown_source = $Source; reason = $Reason; usage = $Usage }
}
function Get-Status($CursorObject, [string] $Id) {
    $s = Get-Field (Get-Field $CursorObject 'seats') $Id
    if ($null -eq $s) { return New-Status 'ready' $null $null $null $null }
    $usage = $null
    if ($null -ne $s.usage) { $usage = New-Usage $s.usage.read_at @($s.usage.windows) }
    return New-Status $s.status $s.cooldown_until $s.cooldown_source $s.reason $usage
}
function New-Usage($ReadAt, $Windows) {
    $rows = @($Windows | ForEach-Object { [ordered]@{ name = $_.name; used_percent = [math]::Clamp([double]$_.used_percent, 0, 100); resets_at = (Format-Utc $_.resets_at) } })
    return [ordered]@{ read_at = (Format-Utc $ReadAt); windows = $rows }
}
# The windows a reading holds, or the last known usage when it holds none.
function Get-NewUsage($Reading, $Old) {
    $w = @(Get-Field $Reading 'windows' | Where-Object { $_ })
    if ($w.Count -eq 0) { return $Old }
    return New-Usage $Reading.at $w
}
# The latest reset of the windows that were full at the given time (SEAT-032).
function Get-FullReset($Reading, $At) {
    $full = @(Get-Field $Reading 'windows' | Where-Object { $_ -and $_.used_percent -ge 100 -and $_.resets_at -and (Get-Utc $_.resets_at) -gt $At } | ForEach-Object { Get-Utc $_.resets_at })
    if ($full.Count -eq 0) { return $null }
    return ($full | Sort-Object | Select-Object -Last 1)
}

# Quota evidence for a vendor refusal (harness F4). A window near full in the
# reading, or in the stored usage when the reading carries no windows at all,
# says the refusal is a quota and names its reset when a sane one exists. A
# vendor can hand back 99.6 percent, a missing or past reset, or no windows,
# at the very moment a seat is truly used up; none of those shapes may turn a
# cooling seat into a disabled one.
$QuotaNearPercent = 95
function Get-QuotaEvidence($Reading, $OldUsage, $At) {
    $rows = @(Get-Field $Reading 'windows' | Where-Object { $_ })
    if ($rows.Count -eq 0 -and $null -ne $OldUsage) { $rows = @($OldUsage['windows'] | Where-Object { $_ }) }
    $near = @($rows | Where-Object { [double]$_.used_percent -ge $QuotaNearPercent })
    $resets = @($near | Where-Object { $_.resets_at -and (Get-Utc $_.resets_at) -gt $At } | ForEach-Object { Get-Utc $_.resets_at })
    return [pscustomobject]@{
        Near  = ($near.Count -gt 0)
        Reset = $(if ($resets.Count -gt 0) { ($resets | Sort-Object | Select-Object -Last 1) } else { $null })
    }
}
# When a quota cools a seat: the evidenced reset, else a fallback of five hours
# (the smallest real window), and never past the ceiling of eight days, so a
# reset the vendor misprints as years away cannot park a seat for years.
$QuotaFallbackMinutes = 300
$QuotaCeilingMinutes = 11520
function Get-QuotaCool($Evidence, $Clock) {
    $until = if ($null -ne $Evidence.Reset) { $Evidence.Reset } else { $Clock.AddMinutes($QuotaFallbackMinutes) }
    $cap = $Clock.AddMinutes($QuotaCeilingMinutes)
    if ($until -gt $cap) { return $cap }
    return $until
}

# ---------------------------------------------------------------------------
# Reading a seat's home. This runs inside the seat's container, prints one line
# and copies out only the fields below: no login, account, id or message text.
# ---------------------------------------------------------------------------
$ReadScript = @'
import datetime, glob, json, os, re, subprocess, sys, threading

def iso(epoch):
    return datetime.datetime.fromtimestamp(int(epoch), datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def name(minutes):
    return {300: "5h", 10080: "weekly"}.get(minutes, f"{minutes}m")

def call(*argv):
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        return p.returncode, p.stdout, p.stderr
    except (OSError, subprocess.TimeoutExpired):
        return None, "", ""

def windows(limits, used, minutes, resets):
    rows = [limits.get(k) for k in ("primary", "secondary")]
    return [{"name": name(w.get(minutes)), "used_percent": w[used], "resets_at": iso(w[resets]) if w.get(resets) else None} for w in rows if w and w.get(used) is not None]

def codex_job(thread):
    """What the CLI recorded about this job's own thread."""
    out = {"session": False, "version": None, "error": None, "windows": [], "at": None}
    if not re.fullmatch(r"[0-9a-f-]{36}", thread):
        return out
    root = os.environ.get("CODEX_HOME", "/seat")
    for path in glob.glob(f"{root}/sessions/**/*-{thread}.jsonl", recursive=True)[:1]:
        for line in open(path, encoding="utf-8", errors="replace"):
            try:
                row = json.loads(line)
                body = row.get("payload") or {}
                kind = body.get("type")
            except (ValueError, AttributeError):
                continue
            if row.get("type") == "session_meta" and body.get("id") == thread:
                out["session"], out["version"] = True, body.get("cli_version")
            if row.get("type") != "event_msg":
                continue
            if kind == "token_count" and body.get("rate_limits"):
                out["windows"] = windows(body["rate_limits"], "used_percent", "window_minutes", "resets_at")
                out["at"] = row["timestamp"][:19] + "Z"
            if kind == "task_complete":
                error = body.get("error")
                out["at"] = row["timestamp"][:19] + "Z"
                out["error"] = None
                if error:
                    info = error.get("codex_error_info")
                    code, detail = (next(iter(info.items())) if isinstance(info, dict) and info else (info, None))
                    out["error"] = {
                        "code": str(code),
                        "http_status": detail.get("http_status_code") if isinstance(detail, dict) else None,
                        # The CLI files a cut stream under "other", so its own fixed wording is the only mark.
                        "lost_stream": code == "other" and str(error.get("message")).startswith("stream disconnected before completion"),
                    }
    return out

def codex_limits():
    """Asks the app-server. An expired token is renewed once before it counts as refused."""
    out = {"answered": False, "allowed": None, "windows": [], "login": "unknown"}
    try:
        q = subprocess.Popen(["codex", "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    except OSError:
        return out
    timer = threading.Timer(60, q.kill)
    timer.start()
    def send(message):
        q.stdin.write(json.dumps(message) + "\n")
        q.stdin.flush()
    def refused(m):
        return bool(re.search(r"\b401\b|token_expired|refresh_token", json.dumps(m.get("error") or {})))
    try:
        send({"id": 0, "method": "initialize", "params": {"clientInfo": {"name": "gal-seats", "title": "GAL", "version": "1"}}})
        for line in q.stdout:
            m = json.loads(line)
            if m.get("id") == 0:
                send({"method": "initialized"})
                send({"id": 1, "method": "account/rateLimits/read"})
            elif m.get("id") == 1 and refused(m):
                send({"id": 2, "method": "account/read", "params": {"refreshToken": True}})
            elif m.get("id") == 2:
                send({"id": 3, "method": "account/rateLimits/read"})
            elif m.get("id") in (1, 3):
                if "result" in m:
                    r = m["result"]
                    limits = r.get("rateLimits") or {}
                    allowed = r.get("ordinaryUsageAllowed", limits.get("ordinaryUsageAllowed"))
                    out.update(answered=True, login="ok", allowed=allowed if isinstance(allowed, bool) else None,
                               windows=windows(limits, "usedPercent", "windowDurationMins", "resetsAt"))
                elif refused(m):
                    out["login"] = "refused"
                break
    except (OSError, ValueError):
        pass
    timer.cancel()
    q.kill()
    return out

def agy_limits():
    out = {"answered": False, "windows": [], "credits_on": None}
    try:
        out["credits_on"] = json.load(open(os.path.expanduser("~/.gemini/antigravity-cli/settings.json"))).get("useG1Credits")
    except (OSError, ValueError, AttributeError):
        pass
    code, text, _ = call("agy", "usage", "--json")
    try:
        groups = json.loads(text)["command"]["data"]["groups"] if code == 0 else []
        for b in (b for g in groups for b in g.get("buckets", []) if str(b.get("id", "")).startswith("gemini-")):
            reset = b.get("reset_time")
            # The CLI leaves a zero out of its JSON. A bucket with no reset either says nothing.
            if "remaining_fraction" in b or reset:
                out["windows"].append({"name": b["id"][7:], "used_percent": round(100 * (1 - b.get("remaining_fraction", 0)), 2), "resets_at": reset[:19] + "Z" if reset else None})
        out["answered"] = bool(out["windows"])
    except (ValueError, KeyError, TypeError):
        out["windows"] = []
    return out

def agy_login():
    code = call("agy", "login", "--status")[0]
    return "ok" if code == 0 else "refused" if code == 1 else "unknown"

def read(mode, profile, thread=""):
    out = {"at": iso(datetime.datetime.now().timestamp())}
    if mode == "job":
        got = codex_job(thread) if profile == "codex" else agy_limits()
        out.update({k: v for k, v in got.items() if k != "at" or v})
        return out
    binary = "codex" if profile == "codex" else "agy"
    found = re.search(r"\d+\.\d+\.\d+\S*", call(binary, "--version")[1])
    out["version"] = found.group(0) if found else None
    if profile == "codex":
        code, _, err = call("codex", "login", "status")
        if code == 1 and "Not logged in" in err:
            out.update(answered=False, allowed=None, windows=[], login="refused")
        else:
            out.update(codex_limits())
    else:
        out["login"] = agy_login()
        out.update(agy_limits() if out["login"] == "ok" else {"answered": False, "windows": []})
    return out

if __name__ == "__main__":
    print("GAL-SEAT " + json.dumps(read(*sys.argv[1:])))
'@.Replace("`r`n", "`n")

$runner = @('seat-container.ps1', 'seat-container.template.ps1') | ForEach-Object { Join-Path -Path $PSScriptRoot -ChildPath $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1

# Runs seat-container and keeps what it says off this script's own output.
function Invoke-Box([hashtable] $Params) {
    if (-not $runner) { Stop-Seats $ExitRefused 'seat-container.ps1 is not beside this script' }
    $ErrorActionPreference = 'Continue'
    $oldOut = [Console]::Out
    $oldError = [Console]::Error
    $said = [System.IO.StringWriter]::new()
    [Console]::SetOut($said)
    [Console]::SetError($said)
    try {
        $lines = @(& $runner @Params -Project $Project -ContainerDir $ContainerDir 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        [Console]::SetOut($oldOut)
        [Console]::SetError($oldError)
    }
    return [pscustomobject]@{ Code = $code; Out = $lines; Said = $said.ToString().Trim() }
}

function Read-Seat([string] $Image, $Config, [string[]] $What) {
    $r = Invoke-Box @{ Action = 'Probe'; Image = $Image; Packet = 'seats'; Seat = $Config.id; SeatProfile = $Config.profile; TimeoutSeconds = 200; Command = @('python3', '-I', '-c', $ReadScript) + $What }
    if ($r.Code -in $ExitRefused, $ExitEngine) { Stop-Seats $r.Code $r.Said }
    $line = @($r.Out | Where-Object { $_.StartsWith('GAL-SEAT ', [StringComparison]::Ordinal) })
    if ($line.Count -ne 1) { return $null }
    try { return $line[0].Substring(9) | ConvertFrom-Json } catch { return $null }
}

function Get-SeatConfig($Pool, [string] $Id) {
    $found = @($Pool.seats | Where-Object { $_.id -ceq $Id })
    if ($found.Count -ne 1) { Stop-Seats $ExitRefused "seat '$Id' is not in seats.json" }
    return $found[0]
}

# ---------------------------------------------------------------------------
# -Checkpoint
# ---------------------------------------------------------------------------
if ($Checkpoint) {
    $pool = Read-Config 'seats'
    $r = Invoke-Box @{ Action = 'Checkpoint'; Image = $pool.image; Packet = $Packet; Branch = $Branch; RunNumber = $RunNumber }
    if ($r.Code -ne 0) { Stop-Seats $r.Code $r.Said }
    $m = [regex]::Match($r.Said, '(?m)^seat-container: checkpoint (refs/gal/checkpoint/\S+) is ([0-9a-f]{40})\r?$')
    if ($m.Success) { Write-Result ([ordered]@{ checkpoint_ref = $m.Groups[1].Value; commit = $m.Groups[2].Value }) }
    if ($r.Said -cnotmatch 'nothing unfinished') { Stop-Seats $ExitEngine "seat-container did not say what it saved: $($r.Said)" }
    Write-Result ([ordered]@{ checkpoint_ref = $null; commit = $null })
}

# ---------------------------------------------------------------------------
# -Homes
# ---------------------------------------------------------------------------
function Invoke-Docker([string[]] $DockerArgs) {
    $ErrorActionPreference = 'Continue'
    $out = @(& docker @DockerArgs 2>$null | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { Stop-Seats $ExitEngine "docker $($DockerArgs[0]) exited $LASTEXITCODE" }
    return , $out
}
if ($Homes) {
    $volumes = Invoke-Docker @('volume', 'ls', '--quiet')
    $rows = @(foreach ($s in (Read-Config 'seats').seats | Sort-Object -Property order) {
            $by = @((Invoke-Docker @('ps', '--all', '--filter', "volume=$($s.home)", '--format', 'json')) | Where-Object { $_ } | ForEach-Object { ($_ | ConvertFrom-Json).Names })
            $exists = $volumes -ccontains $s.home
            [ordered]@{ seat = $s.id; home = $s.home; exists = $exists; mounted_by = $by; private = $exists -and @($by | Where-Object { $_ -cne "gal-seat-$($s.id)-lock" }).Count -eq 0 }
        })
    Write-Result ([ordered]@{ private = @($rows | Where-Object { -not $_.private }).Count -eq 0; homes = $rows })
}

$cursorObject = Read-Cursor

# ---------------------------------------------------------------------------
# -Wake. The timer is this one field, so it survives a restart (SEAT-055).
# ---------------------------------------------------------------------------
if ($Wake) {
    $at = Get-Field $cursorObject 'wake_at'
    $said = 'none'
    if ($null -ne $at) {
        $said = 'unreadable'
        if ($at -is [datetime] -or "$at" -cmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$') {
            try { $said = if ((Get-Utc $at) -le $clock) { 'due' } else { 'later' } } catch { $said = 'unreadable' }
        }
    }
    Write-Result ([ordered]@{ wake = $said; wake_at = if ($said -cin 'due', 'later') { Format-Utc $at } else { $null } })
}

$pool = Read-Config 'seats'

# ---------------------------------------------------------------------------
# -Select
# ---------------------------------------------------------------------------
# A further seat of one vendor needs the operator's own decision in the target's
# ledger. The kit's entries are not that decision.
function Test-Terms([string] $Id, [string] $Ledger) {
    if (-not $Id -or $Id.StartsWith('GAL-', [StringComparison]::Ordinal)) { return $false }
    $entry = [regex]::Match($Ledger, "(?ms)^#{2,4} $([regex]::Escape($Id))\b(.*?)(?=^#{1,4} |\z)")
    return $entry.Success -and $entry.Value -cmatch '(?m)^Decider:[ \t]*Operator\b'
}

if ($Select) {
    $ordered = @($pool.seats | Sort-Object -Property order)
    $ledger = ''
    $seen = @{}
    $passed = [System.Collections.Generic.List[object]]::new()
    $able = [System.Collections.Generic.List[object]]::new()
    $times = [System.Collections.Generic.List[datetime]]::new()
    foreach ($s in $ordered) {
        $first = -not $seen.ContainsKey($s.profile)
        $seen[$s.profile] = $true
        $status = Get-Status $cursorObject $s.id
        $why = $null
        if (-not $first) {
            if (-not $ledger) { $ledger = Get-Committed $LedgerPath }
            if (-not (Test-Terms $s.terms_decision $ledger)) { $why = "terms: $LedgerPath holds no operator decision '$($s.terms_decision)' that permits a further $($s.profile) seat (SEAT-015)" }
        }
        if (-not $why -and $PassOver -ccontains $s.profile) { $why = "version: profile $($s.profile) is passed over (SEAT-033)" }
        if (-not $why -and $status.status -ceq 'disabled') { $why = "disabled: $($status.reason)" }
        if (-not $why -and $status.status -ceq 'cooling' -and (Get-Utc $status.cooldown_until) -gt $clock) {
            $times.Add((Get-Utc $status.cooldown_until))
            $why = "cooling until $($status.cooldown_until): $($status.reason)"
        }
        if ($why) { $passed.Add([ordered]@{ seat = $s.id; why = $why }); continue }
        # A window whose reset has passed says nothing about now.
        $used = [double]0
        if ($null -ne $status.usage) { foreach ($w in $status.usage.windows) { if (-not $w.resets_at -or (Get-Utc $w.resets_at) -gt $clock) { $used = [math]::Max($used, $w.used_percent) } } }
        $able.Add([pscustomobject]@{ Seat = $s; Used = $used })
    }
    $pick = $null
    $reason = 'no seat can take work'
    $current = Get-Field $cursorObject 'current_seat'
    $number = 1
    $continues = 0
    $restore = 0
    $limit = $false
    if (Get-Field $cursorObject 'current_packet') {
        $done = @(Get-Field $cursorObject 'runs' | Where-Object { $_ } | Sort-Object -Property run)
        if ($done.Count -gt 0) {
            $last = $done[-1]
            $number = $last.run + 1
            # A run that its seat or vendor stopped is carried on, not started over.
            if ($last.outcome -cin 'quota', 'billing', 'auth', 'transient') {
                $continues = $last.run
                if ($last.checkpoint_ref) { $restore = $last.run }
            }
        }
        $limit = $number -gt $MaxRuns
        # The packet in flight keeps its seat until that seat fails (SEAT-023).
        $pick = $able | Where-Object { $_.Seat.id -ceq $current } | Select-Object -First 1
        $reason = 'the packet stays on its seat'
        if (-not $pick) { $pick = $able | Select-Object -First 1; $reason = 'first seat in order for a packet whose seat cannot go on' }
    } else {
        $pick = $able | Where-Object { $_.Used -lt $HeadroomPercent } | Select-Object -First 1
        $reason = 'first seat in order'
        if ($pick) {
            foreach ($a in $able) {
                if ($a -eq $pick) { break }
                $passed.Add([ordered]@{ seat = $a.Seat.id; why = "headroom: last known usage is $($a.Used) percent (SEAT-024)" })
            }
        } else { $pick = $able | Select-Object -First 1; $reason = "first seat in order; every seat is at or above $HeadroomPercent percent" }
    }
    if (-not $pick) { $reason = 'no seat can take work' }
    if ($limit) { $pick = $null; $reason = "the packet has used its $MaxRuns runs (SEAT-045)" }
    $next = $times | Sort-Object | Select-Object -First 1
    Write-Result ([ordered]@{
            seat        = if ($pick) { $pick.Seat.id } else { $null }
            profile     = if ($pick) { $pick.Seat.profile } else { $null }
            reason      = $reason
            run         = $number
            continues   = $continues
            restore     = $restore
            run_limit   = $limit
            passed_over = $passed.ToArray()
            next_reset  = Format-Utc $next
        })
}

$profiles = Read-Config 'agent-profiles'

# ---------------------------------------------------------------------------
# -Probe
# ---------------------------------------------------------------------------
if ($Probe) {
    $config = Get-SeatConfig $pool $Seat
    $old = Get-Status $cursorObject $Seat
    if ($old.status -ceq 'disabled') { Stop-Seats $ExitRefused "seat $Seat is disabled ($($old.reason)); the operator clears it in an attended session" }
    $pin = $profiles.profiles.($config.profile).version
    # A seat may be asked before its reset, because a vendor can reset early or
    # the operator can buy more (SEAT-054). The kit's own one-hour waits are kept.
    $early = $old.status -ceq 'cooling' -and (Get-Utc $old.cooldown_until) -gt $clock
    if ($early -and $old.cooldown_source -ceq 'retry') { Write-Result ([ordered]@{ seat = $Seat; profile = $config.profile; dispatch = $false; result = 'waiting'; version = $null; pinned_version = $pin; seat_status = $old }) }
    $reading = Read-Seat $pool.image $config @('probe', $config.profile)
    $usage = Get-NewUsage $reading $old.usage
    $retry = $clock.AddSeconds($RetrySeconds)
    $dispatch = $false
    $login = Get-Field $reading 'login'
    $answered = [bool](Get-Field $reading 'answered')
    if ($null -eq $reading) {
        $result = 'no-reading'
        $new = if ($old.status -ceq 'cooling') { New-Status 'cooling' $retry 'retry' 'probe: the seat gave no reading' $usage } else { $old }
    } elseif ($reading.version -cne $pin) {
        # The fixtures behind -Classify were recorded at the pin, so another
        # version cannot be read safely. The seat itself is not at fault.
        $result = 'version'
        $new = $old
    } elseif ($login -ceq 'refused') {
        $result = 'auth'
        $new = New-Status 'disabled' $null $null 'auth: the seat is not logged in' $usage
    } elseif ($config.profile -ceq 'antigravity' -and $login -cne 'ok') {
        $result = 'no-login-answer'
        $new = New-Status 'cooling' $retry 'retry' 'probe: the login could not be checked' $usage
    } elseif ($answered) {
        $reset = Get-FullReset $reading $clock
        if ($config.profile -ceq 'codex' -and $reading.allowed -ne $true) {
            $result = 'not-allowed'
            $new = New-Status 'cooling' $retry 'retry' 'probe: the vendor does not allow ordinary use now' $usage
        } elseif ($null -ne $reset -and ($config.profile -ceq 'antigravity' -or -not $config.credits)) {
            # Allowed with a full window would mean paid credits (SEAT-016).
            $result = 'full'
            $new = New-Status 'cooling' $reset 'vendor' 'quota: a usage window is full' $usage
        } else {
            $result = 'ready'
            $dispatch = $true
            $new = New-Status 'ready' $null $null $null $usage
        }
    } elseif ($old.status -ceq 'cooling') {
        $result = 'no-limits'
        $new = New-Status 'cooling' $retry 'retry' 'probe: the limits could not be read' $usage
    } else {
        # A ready seat whose limits cannot be read is tested by its next job.
        $result = 'no-limits'
        $dispatch = $true
        $new = $old
    }
    # Asking early never moves a reset time the vendor gave, unless it gives another.
    if ($early -and $new.status -ceq 'cooling' -and $new.cooldown_source -ceq 'retry') { $new = New-Status 'cooling' $old.cooldown_until $old.cooldown_source $old.reason $usage }
    Write-Result ([ordered]@{ seat = $Seat; profile = $config.profile; dispatch = $dispatch; result = $result; version = (Get-Field $reading 'version'); pinned_version = $pin; seat_status = $new })
}

# ---------------------------------------------------------------------------
# -Classify
# ---------------------------------------------------------------------------
$ended = @('exited', 'failed', 'cancelled', 'timed out', 'dead-by-boot', 'resolved')
if ($ended -cnotcontains $JobStatus) { Stop-Seats $ExitRefused "job status '$JobStatus' is not terminal; one of $($ended -join ', ') is (SEAT-034)" }
$runs = @(Get-Field $cursorObject 'runs' | Where-Object { $_ })
$run = @($runs | Where-Object { $_.run -eq $RunNumber })
if ((Get-Field $cursorObject 'current_packet') -cne $Packet -or $run.Count -ne 1) { Stop-Seats $ExitRefused "the cursor holds no run $RunNumber of $Packet" }
$run = $run[0]
$config = Get-SeatConfig $pool $run.seat
$old = Get-Status $cursorObject $run.seat
$pin = $profiles.profiles.($config.profile).version

$common = (Invoke-Git @('rev-parse', '--path-format=absolute', '--git-common-dir')).Out[0]
$jobDir = Join-Path -Path $common -ChildPath "gal/jobs/$Packet/$RunNumber"
$job = Read-Json (Join-Path $jobDir 'job.json')
$end = Read-Json (Join-Path $jobDir 'result.json')
$matched = $null -ne $job -and $job.packet -ceq $Packet -and $job.run -eq $RunNumber -and $job.seat -ceq $run.seat -and $job.dispatch_tip -ceq $run.tip_before
$exit = Get-Field $end 'exit_code'
$evidence = [ordered]@{ job_status = $JobStatus; exit_code = $exit; receipt_commit = $null; code = $null; http_status = $null; full_until = $null; reading_at = $null; note = $null }

# Only a job that ran and ended by itself says anything about its seat.
$ran = $matched -and $null -ne $end -and $JobStatus -cin 'exited', 'failed' -and $exit -notin 90, 91, 93, 124
$thread = ''
$agyError = $null
if ($ran) {
    if ($config.profile -ceq 'codex') {
        # The CLI prints its thread before any turn, so the first line is its own.
        $first = Get-Content -LiteralPath (Join-Path $jobDir 'stdout.log') -TotalCount 1
        try { $e = "$first" | ConvertFrom-Json; if ((Get-Field $e 'type') -ceq 'thread.started') { $thread = "$($e.thread_id)" } } catch { $thread = '' }
    } else {
        $last = @(Get-Content -LiteralPath (Join-Path $jobDir 'stderr.log') | Where-Object { $_.StartsWith('AGY_ERROR: ', [StringComparison]::Ordinal) }) | Select-Object -Last 1
        if ($last -and $exit -eq 3) { try { $agyError = $last.Substring(11) | ConvertFrom-Json } catch { $agyError = $null } }
    }
}

# The reading is kept beside the job, so a second look sees the same evidence.
$reading = $null
if ($ran) {
    $kept = Join-Path $jobDir 'seat.json'
    $reading = Read-Json $kept
    if ($null -eq $reading -and ($config.profile -cne 'codex' -or $thread)) {
        $reading = Read-Seat $pool.image $config @('job', $config.profile, $thread)
        if ($null -ne $reading) {
            if ($null -ne (Get-Field $reading 'at')) { $reading.at = Format-Utc $reading.at }
            [System.IO.File]::WriteAllText($kept, (ConvertTo-Json -InputObject $reading -Depth 6).Replace("`r`n", "`n") + "`n")
        }
    }
}
$at = if ($null -ne (Get-Field $reading 'at')) { Get-Utc $reading.at } else { $clock }
$fullReset = Get-FullReset $reading $at
$quotaEvidence = Get-QuotaEvidence $reading $old['usage'] $at
$evidence.full_until = Format-Utc $fullReset
if ($null -ne $reading) { $evidence.reading_at = Format-Utc $at }

function Get-Fault {
    if (-not $matched) { $evidence.note = 'no job record matches this run'; return 'failed' }
    if ($exit -in 90, 91, 93) { $evidence.note = 'the agent never started'; return 'failed' }
    if (-not $ran) { $evidence.note = 'the job did not end by itself'; return 'failed' }
    if ($config.profile -ceq 'codex') {
        if (-not $thread) {
            $errors = @(Get-Content -LiteralPath (Join-Path $jobDir 'stderr.log'))
            if ($exit -eq 1 -and @($errors | Where-Object { $_.StartsWith('Error: Not logged in', [StringComparison]::Ordinal) }).Count -gt 0) { $evidence.code = 'not_logged_in'; return 'auth' }
            $evidence.note = 'no thread started'
            return 'failed'
        }
        if ($null -eq $reading -or -not $reading.session) { $evidence.note = 'no session file for this thread'; return 'failed' }
        if ($reading.version -cne $pin) { $evidence.note = "the session was written by version $($reading.version), not the pinned $pin"; return 'failed' }
        $fault = $reading.error
        if ($null -eq $fault) { return 'failed' }
        $evidence.code = $fault.code
        $evidence.http_status = $fault.http_status
        if ($fault.code -ceq 'usage_limit_exceeded') { if ($quotaEvidence.Near) { return 'quota' } else { return 'billing' } }
        if ($fault.http_status -eq 401 -or $fault.code -ceq 'unauthorized') { return 'auth' }
        if ($fault.http_status -eq 429 -or $fault.http_status -ge 500) { return 'transient' }
        if ($fault.code -cin 'server_overloaded', 'internal_server_error') { return 'transient' }
        if ($fault.lost_stream) { return 'transient' }
        # These name a broken connection, unless a status says the server answered.
        if ($null -eq $fault.http_status -and $fault.code -cin 'http_connection_failed', 'response_stream_connection_failed', 'response_stream_disconnected', 'response_too_many_failed_attempts') { return 'transient' }
        return 'failed'
    }
    if ($null -eq $agyError) { return 'failed' }
    $evidence.code = Get-Field $agyError 'status'
    $evidence.http_status = Get-Field $agyError 'error_code'
    if ($evidence.code -ceq 'RESOURCE_EXHAUSTED') { return 'quota' }
    if ($evidence.code -ceq 'UNAUTHENTICATED' -or $evidence.http_status -eq 401) { return 'auth' }
    if ($evidence.http_status -eq 429 -or $evidence.http_status -ge 500 -or $evidence.code -cin 'UNAVAILABLE', 'INTERNAL') { return 'transient' }
    return 'failed'
}

# The receipt decides first, whatever the exit code or the output says.
$receipt = "$ReceiptsDir/$Packet.agent.json"
$log = Invoke-Git @('log', '-1', '--format=%H', "$($run.tip_before)..refs/heads/$Branch", '--', $receipt)
if ($log.Code -ne 0) { Stop-Seats $ExitRefused "cannot read '$Branch' after $($run.tip_before)" }
$present = (Invoke-Git @('cat-file', '-e', "refs/heads/${Branch}:$receipt")).Code -eq 0
if ($log.Out.Count -eq 1 -and $present) { $evidence.receipt_commit = $log.Out[0] }
$fault = Get-Fault
$outcome = if ($evidence.receipt_commit) { 'ended' } else { $fault }

# What the outcome means for the seat.
$usage = Get-NewUsage $reading $old.usage
$new = New-Status 'ready' $null $null $null $usage
$spend = $false
# A run that never started, or was stopped, leaves the seat as it was.
if (-not $ran) { $new = $old }
# A proven fault counts for the seat even when the packet itself was finished.
if ($fault -ceq 'quota') {
    $why = if ($quotaEvidence.Near) { 'quota: a usage window is full' } else { 'quota: the vendor said the quota is exhausted' }
    $new = New-Status 'cooling' (Get-QuotaCool $quotaEvidence $clock) 'vendor' $why $usage
}
elseif ($fault -ceq 'billing') { $new = New-Status 'disabled' $null $null 'billing: the vendor refused use and no usage window is full' $usage }
elseif ($fault -ceq 'auth') { $new = New-Status 'disabled' $null $null 'auth: the vendor refused the login' $usage }
elseif ($outcome -ceq 'transient') {
    $row = 1
    foreach ($r in @($runs | Where-Object { $_.run -lt $RunNumber } | Sort-Object -Property run -Descending)) { if ($r.seat -ceq $run.seat -and $r.outcome -ceq 'transient') { $row++ } else { break } }
    if ($row -ge 3) { $new = New-Status 'cooling' $clock.AddSeconds($RetrySeconds) 'retry' "transient: $row vendor faults in a row" $usage }
}
if ($ran -and $new.status -ceq 'ready' -and -not $config.credits) {
    # SEAT-016: a full window, or credits switched on, means this seat may now be
    # spending money that seats.json does not allow.
    $on = (Get-Field $reading 'credits_on') -eq $true
    if ($null -ne $fullReset) {
        $spend = $true
        $new = New-Status 'cooling' (Get-QuotaCool ([pscustomobject]@{ Near = $true; Reset = $fullReset }) $clock) 'vendor' 'credits: a usage window is full and this seat may not use paid credits' $usage
    } elseif ($on) {
        $spend = $true
        $new = New-Status 'cooling' $clock.AddSeconds($RetrySeconds) 'retry' 'credits: paid credits were switched on for a seat that may not use them' $usage
    }
}
Write-Result ([ordered]@{ packet = $Packet; run = $RunNumber; seat = $run.seat; outcome = $outcome; evidence = $evidence; spend_risk = $spend; seat_status = $new })
