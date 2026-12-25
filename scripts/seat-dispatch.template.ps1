<#
.SYNOPSIS
  Turns one packet and one seat into the exact agent command, and runs it in
  the seat's container (GAL-D46, GAL-D49, SEAT-001 to SEAT-006,
  SEAT-043 to SEAT-045, SEAT-101, SEAT-104 and SEAT-110 to SEAT-113).

.DESCRIPTION
  The packet states what the agent may run in vendor-neutral terms. The seat's
  profile translates that into its CLI's own arguments and rules. Nothing about
  a launch is typed by hand, so nothing about it depends on who dispatches.

  Actions:

    Check   Validates agent-profiles.json and seats.json. With -Seat it also
            confirms that the image and that seat's home exist on this machine.
    Plan    Prints the full plan for one dispatch as JSON. Runs nothing.
    Run     Builds the same plan and runs it through seat-container, on the
            packet's work volume. Exits with the agent's exit code. Keeps the
            job's output and exit code in this repository's git directory, at
            gal/jobs/<packet>/<run>, where seats.ps1 -Classify reads them.

  Every input is read from git, never from a working copy: the two
  configuration files, their schemas and the prompt from -MainBranch, and the
  packet from -DispatchTip.

  The command is wrapped in a short script that runs first inside the container.
  It refuses to go on unless it is in the seat container and the CLI is at its
  pinned version. Then it writes the rules files into the seat's home and reads
  them back, so nothing an earlier run left in those files counts. That is why
  the Codex setting that turns off its own sandbox is safe to pass: the command
  that carries it cannot start anywhere else.

  Rules prevent mistakes. The container is the boundary (GAL-D53).

  Exit 90: refused before anything ran. Exit 93: refused inside the container,
  before the agent started. Other codes from Run come from seat-container or
  from the agent.

  Run from any path inside the repository:
      pwsh -NoProfile -Command "& ./scripts/seat-dispatch.ps1 -Action Plan -Packet PKT-001 -Seat codex-a -DispatchTip <sha>"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Check', 'Plan', 'Run')]
    [string] $Action,

    [string] $Packet,
    [string] $Seat,
    # The packet branch's tip when the work is dispatched. It holds the packet.
    [string] $DispatchTip,
    # Run only: this run's number in the cursor's runs. A number is used once.
    [ValidateRange(1, 9999)] [int] $RunNumber = 1,

    # Whether the packet's last reviewed attempt was rejected (SEAT-111).
    [ValidateSet('none', 'rejected')] [string] $PreviousAttempt = 'none',
    # The run this one continues, after that run's seat or vendor stopped it. The
    # setting is read from that run's own record and wins over everything else,
    # so a failover never changes it. The prompt then says how to carry on.
    [ValidateRange(0, 9999)] [int] $ContinuesRun = 0,
    # MAX_RUNS_PER_PACKET (SEAT-045).
    [ValidateRange(1, 100)] [int] $MaxRuns = 6,

    # The substrate's own limit for the job. The container stops five minutes
    # earlier, so a job that ends by timeout has no container left behind.
    [ValidateRange(600000, 86400000)] [long] $JobTimeoutMs = 14400000,

    # SWAP 1: the integration branch and the loop home.
    [string] $MainBranch = 'main',
    [string] $LoopHome = 'ops/pm',
    # SWAP 2: the gate command an agent may run on its own work.
    [string] $GateCommand = 'pwsh -NoProfile -Command ./scripts/gate.ps1',

    # Passed to seat-container unchanged.
    [string] $Project = 'gal',
    [string] $ContainerDir,
    [ValidatePattern('^[1-9][0-9]*[mg]$')] [string] $Memory = '4g',
    [ValidateRange(16, 4096)] [int] $Pids = 512,
    [ValidateRange(1, 64)] [int] $Cpus = 4
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$ExitRefused = 90
$LoopHome = $LoopHome.TrimEnd('/')
if (-not $ContainerDir) { $ContainerDir = "$LoopHome/container" }

function Stop-Dispatch([string] $Message) { [Console]::Error.WriteLine("seat-dispatch: $Message"); exit $ExitRefused }

function Get-Committed([string] $Ref, [string] $Path) {
    $ErrorActionPreference = 'Continue'
    $out = @(& git show "${Ref}:$Path" 2>$null)
    if ($LASTEXITCODE -ne 0) { Stop-Dispatch "$Path does not exist at $Ref" }
    return ($out -join "`n") + "`n"
}

function Read-Config([string] $Name) {
    $text = Get-Committed $MainBranch "$LoopHome/$Name.json"
    $schema = Get-Committed $MainBranch "$LoopHome/schema/$Name.schema.json"
    $problems = $null
    $ok = $false
    try { $ok = Test-Json -Json $text -Schema $schema -ErrorAction SilentlyContinue -ErrorVariable problems } catch { $problems = @($_) }
    if (-not $ok) { Stop-Dispatch "$Name.json does not match its schema: $((@($problems) | ForEach-Object { "$_" } | Select-Object -First 3) -join '; ')" }
    return $text | ConvertFrom-Json
}

# ---------------------------------------------------------------------------
# The seat pool. A pool with one bad seat is refused whole, because a rotation
# would otherwise find the fault only when it reached that seat.
# ---------------------------------------------------------------------------
function Assert-Setting([string] $SeatId, [string] $Which, $Setting, [string] $ProfileName, $Arguments) {
    $what = "seat $SeatId, $Which setting"
    if ($Setting.name -cnotmatch $Arguments.model_pattern) { Stop-Dispatch "$what`: model '$($Setting.name)' is not one profile $ProfileName may run (SEAT-112)" }
    if (@($Arguments.efforts) -cnotcontains $Setting.effort) { Stop-Dispatch "$what`: effort '$($Setting.effort)' is not one of $(@($Arguments.efforts) -join ', ') (SEAT-112)" }
    if ($Arguments.effort_in_model -and -not $Setting.name.EndsWith("-$($Setting.effort)", [StringComparison]::Ordinal)) { Stop-Dispatch "$what`: model '$($Setting.name)' does not carry effort '$($Setting.effort)' (SEAT-110)" }
}

function Get-Pool {
    $profiles = Read-Config 'agent-profiles'
    $pool = Read-Config 'seats'
    $all = @($pool.seats | Sort-Object -Property order)
    foreach ($field in 'id', 'order') {
        $twice = @($all | Group-Object -Property $field | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
        if ($twice.Count -gt 0) { Stop-Dispatch "seats.json uses $field '$($twice[0])' twice" }
    }
    $seen = @{}
    foreach ($s in $all) {
        if ($s.home -cne "gal-seat-$($s.id)" -or $s.credential -cne "volume:$($s.home)") { Stop-Dispatch "seat $($s.id) must use its own home, gal-seat-$($s.id), as home and credential" }
        if ($null -eq $profiles.profiles.PSObject.Properties[$s.profile]) { Stop-Dispatch "seat $($s.id) names profile $($s.profile), which agent-profiles.json does not define" }
        if ($seen.ContainsKey($s.profile) -and -not $s.terms_decision) { Stop-Dispatch "seat $($s.id) is a further $($s.profile) seat, so terms_decision must name the ledger entry that permits it (SEAT-015)" }
        $seen[$s.profile] = $true
        $arguments = $profiles.profiles.($s.profile).arguments
        foreach ($which in 'normal', 'hard') { Assert-Setting $s.id $which $s.model.$which $s.profile $arguments }
    }
    return [pscustomobject]@{ Profiles = $profiles; Image = $pool.image; Seats = $all }
}

# ---------------------------------------------------------------------------
# The packet: its setting, and what it may run.
# ---------------------------------------------------------------------------
function Get-PacketLine([string] $Text, [string] $Label) {
    $found = [regex]::Matches($Text, "(?m)^\*\*$Label`:\*\*[ \t]*(.*?)[ \t]*$")
    if ($found.Count -ne 1) { Stop-Dispatch "packet $Packet must hold exactly one $Label line; it holds $($found.Count)" }
    return $found[0].Groups[1].Value
}

function Get-JobDir([int] $Run) {
    $common = @(& git rev-parse --path-format=absolute --git-common-dir)[0]
    return Join-Path -Path $common -ChildPath "gal/jobs/$Packet/$Run"
}

function Get-ContinuedSetting {
    if ($Action -ceq 'Run' -and $ContinuesRun -ne $RunNumber - 1) { Stop-Dispatch "run $RunNumber can only continue run $($RunNumber - 1), not run $ContinuesRun" }
    $path = Join-Path -Path (Get-JobDir $ContinuesRun) -ChildPath 'job.json'
    $setting = ''
    try { $job = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json; if ($job.packet -ceq $Packet -and $job.run -eq $ContinuesRun) { $setting = $job.setting } } catch { $setting = '' }
    if ($setting -cnotin 'normal', 'hard') { Stop-Dispatch "$path does not say which setting run $ContinuesRun used" }
    return $setting
}

function Get-Setting([string] $Text) {
    $marked = Get-PacketLine $Text 'Setting'
    if ($marked -cnotin 'normal', 'hard') { Stop-Dispatch "packet $Packet has Setting '$marked'; it must be normal or hard" }
    if ($ContinuesRun -gt 0) { return Get-ContinuedSetting }
    if ($PreviousAttempt -ceq 'rejected') { return 'hard' }
    return $marked
}

# The plan unit the packet serves, for the gate the agent runs (GAL-D44).
function Get-Unit([string] $Text) {
    $unit = Get-PacketLine $Text 'Plan unit'
    $closes = Get-PacketLine $Text 'Closes unit'
    if ($unit -ceq 'none' -and $closes -ceq 'none') { return [pscustomobject]@{ Id = ''; Closes = '' } }
    if ($unit -cnotmatch '^[A-Z][A-Za-z0-9-]*$' -or $closes -cnotin 'yes', 'no') { Stop-Dispatch "packet $Packet has Plan unit '$unit' and Closes unit '$closes'; they must be a unit id with yes or no, or none and none (GAL-D44)" }
    return [pscustomobject]@{ Id = $unit; Closes = $(if ($closes -ceq 'yes') { 'true' } else { 'false' }) }
}

$WordsPattern = '^[A-Za-z0-9._/:=@+-]+( [A-Za-z0-9._/:=@+-]+)*$'
function Get-Grant([string] $Text, $Profiles) {
    $line = Get-PacketLine $Text 'Grant'
    $extra = @()
    if ($line -cne 'none') {
        if ($line -cnotmatch '^`[^`]+`(, `[^`]+`)*$') { Stop-Dispatch "packet $Packet has Grant '$line'; it must be none, or commands in backticks separated by a comma and a space" }
        $extra = @([regex]::Matches($line, '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value })
    }
    foreach ($g in $extra + $GateCommand) {
        if ($g -cnotmatch $WordsPattern) { Stop-Dispatch "grant '$g' holds a character a command prefix cannot carry" }
        if ($g -cmatch '^(\S*/)?git( -|$)') { Stop-Dispatch "grant '$g' covers git as a whole; git is granted by verb (SEAT-004)" }
        foreach ($d in $Profiles.deny) { if ("$g " -clike "$d *") { Stop-Dispatch "grant '$g' is a denied verb (GAL-D12)" } }
    }
    return , [string[]]@(@($Profiles.base_grant) + $extra + $GateCommand | Select-Object -Unique)
}

# ---------------------------------------------------------------------------
# Translation into each CLI's own files.
# ---------------------------------------------------------------------------
function Get-RuleLine($Mapping, [string] $Format, [string] $Words) {
    $value = if ($Format -ceq 'codex-rules') { ConvertTo-Json -InputObject @($Words -split ' ') -Compress } else { $Words }
    return $Mapping.rule.Replace('{words}', $value)
}

function Get-SeatFile($Definition, [string[]] $Grant, [string[]] $Deny, [bool] $Credits) {
    $format = $Definition.rules_file.format
    $allowed = @($Grant | ForEach-Object { Get-RuleLine $Definition.grant_mapping $format $_ })
    $denied = @($Deny | ForEach-Object { Get-RuleLine $Definition.deny_mapping $format $_ })
    $files = [ordered]@{}
    if ($format -ceq 'codex-rules') {
        $files[$Definition.rules_file.path] = (($allowed + $denied) -join "`n") + "`n"
    } else {
        $settings = [ordered]@{
            enableTerminalSandbox = $false
            useG1Credits          = $Credits
            showFeedbackSurvey    = $false
            trustedWorkspaces     = @('/work')
            permissions           = [ordered]@{ allow = @($allowed) + @('read_file(*)', 'write_file(*)'); deny = $denied }
        }
        $files[$Definition.rules_file.path] = (ConvertTo-Json -InputObject $settings -Depth 5).Replace("`r`n", "`n") + "`n"
    }
    if ($Definition.deny_mapping.tools_file) {
        # Without the first hook, one ungranted command ends the whole run.
        $say = { param($decision, $reason) "printf '%s' '{`"decision`":`"$decision`",`"reason`":`"$reason`"}'" }
        $hook = { param($matcher, $command) [ordered]@{ matcher = $matcher; hooks = @([ordered]@{ type = 'command'; command = $command; timeout = 10 }) } }
        $hooks = [ordered]@{ gal = [ordered]@{ PreToolUse = @(
                    (& $hook '^run_command$' (& $say 'deny_unless_prior_grant' 'GAL-D11: outside the packet grant. Run one granted command at a time, from /work.')),
                    (& $hook "^($(@($Definition.deny_mapping.tools) -join '|'))$" (& $say 'deny' 'GAL-D46: subagents and web search are off for coding seats.'))
                ) } }
        $files[$Definition.deny_mapping.tools_file] = (ConvertTo-Json -InputObject $hooks -Depth 8).Replace("`r`n", "`n") + "`n"
    }
    return $files
}

# The prompt is the quoted text of agent-dispatch.md, so it has one source.
function Get-Quoted([string] $Text, [string] $Heading) {
    $part = [regex]::Match($Text, "(?ms)^## $Heading\s*`$(.*?)(?=^## |\z)").Groups[1].Value
    $lines = @($part -split "`n" | Where-Object { $_ -cmatch '^>' } | ForEach-Object { $_ -creplace '^> ?', '' })
    if ($lines.Count -eq 0) { Stop-Dispatch "agent-dispatch.md holds no quoted text under '$Heading'" }
    return $lines
}
function Get-Prompt {
    $text = Get-Committed $MainBranch "$LoopHome/agent-dispatch.md"
    $lines = @(Get-Quoted $text 'The prompt')
    if ($ContinuesRun -gt 0) { $lines += @('') + @(Get-Quoted $text 'The continuation') }
    $token = '{' + '{NNN}' + '}'
    $prompt = ($lines -join "`n").Trim().Replace("PKT-$token", $Packet)
    if ($prompt.Contains('{' + '{')) { Stop-Dispatch 'the prompt in agent-dispatch.md holds an unresolved placeholder' }
    return $prompt
}

# Runs first in the container. Arguments: the binary, its pinned version, the
# number of files, a path and base64 text for each, then the agent's command.
$JobScript = @'
set -eu
no() { echo "seat-dispatch: refused in the container: $1" >&2; exit 93; }
[ -f /.dockerenv ] && [ -x /opt/gal/git-guard.sh ] && [ "$(id -u)" = 1000 ] || no "this is not the seat container (GAL-D53)"
grep -Eq '^[^ ]+ / [^ ]+ ro(,| )' /proc/mounts || no "the root filesystem is writable (SEAT-091)"
"$1" --version 2>/dev/null | grep -qwF -- "$2" || no "$1 is not at its pinned version $2 (SEAT-033)"
n=$3; shift 3
while [ "$n" -gt 0 ]; do
  mkdir -p "$(dirname "$1")" && printf %s "$2" | base64 -d > "$1" || no "cannot write $1"
  [ "$(base64 -w0 < "$1")" = "$2" ] || no "$1 does not read back as written"
  shift 2; n=$((n - 1))
done
exec "$@"
'@.Replace("`r`n", "`n")

function New-Plan {
    if ($Packet -cnotmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,40}$') { Stop-Dispatch "-Packet must be letters, digits and hyphens; got '$Packet'" }
    if ($DispatchTip -cnotmatch '^[0-9a-f]{40}$') { Stop-Dispatch '-DispatchTip must be a full 40-character commit id' }
    $pool = Get-Pool
    $config = @($pool.Seats | Where-Object { $_.id -ceq $Seat })
    if ($config.Count -ne 1) { Stop-Dispatch "seat '$Seat' is not in seats.json" }
    if ($RunNumber -gt $MaxRuns) { Stop-Dispatch "run $RunNumber of $Packet is past the limit of $MaxRuns runs for one packet (SEAT-045)" }
    $config = $config[0]
    $definition = $pool.Profiles.profiles.($config.profile)
    $text = Get-Committed $DispatchTip "$LoopHome/packets/$Packet.md"
    $setting = Get-Setting $text
    $unit = Get-Unit $text
    $model = $config.model.$setting
    $grant = Get-Grant $text $pool.Profiles
    $files = Get-SeatFile $definition $grant @($pool.Profiles.deny) $config.credits
    $seconds = [int][math]::Floor($JobTimeoutMs / 1000) - 300
    $prompt = Get-Prompt
    # The CLI's own limit comes one minute before the container's, so it can
    # still write its result.
    $agent = @($definition.binary) + @($definition.arguments.template | ForEach-Object {
            if ($_ -ceq '{prompt}') { $prompt } else { $_.Replace('{model}', $model.name).Replace('{effort}', $model.effort).Replace('{seconds}', "$($seconds - 60)") } })
    $command = @('sh', '-c', $JobScript, 'gal-seat-job', $definition.binary, $definition.version, "$($files.Count)")
    foreach ($path in $files.Keys) { $command += $path; $command += [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($files[$path])) }
    return [ordered]@{
        schema          = 'gal-dispatch-plan-v1'
        packet          = $Packet
        unit            = $unit.Id
        unit_closes     = $unit.Closes
        seat            = $config.id
        profile         = $config.profile
        image           = $pool.Image
        setting         = $setting
        model           = $model.name
        effort          = $model.effort
        model_vendor    = $definition.arguments.model_vendor
        credits         = $config.credits
        grant           = $grant
        files           = $files
        agent           = [string[]]$agent
        timeout_seconds = $seconds
        command         = [string[]]($command + $agent)
    }
}

function Test-Docker([string[]] $DockerArgs) {
    $ErrorActionPreference = 'Continue'
    $null = & docker @DockerArgs 2>&1
    return $LASTEXITCODE -eq 0
}

if ($Action -ceq 'Check') {
    $pool = Get-Pool
    if ($Seat) {
        $config = @($pool.Seats | Where-Object { $_.id -ceq $Seat })
        if ($config.Count -ne 1) { Stop-Dispatch "seat '$Seat' is not in seats.json" }
        if ($null -eq (Get-Command -Name docker -CommandType Application -ErrorAction SilentlyContinue)) { Stop-Dispatch 'docker is not on the path' }
        if (-not (Test-Docker @('image', 'inspect', $pool.Image))) { Stop-Dispatch "the seat image $($pool.Image) is not on this machine, or docker is not running" }
        if (-not (Test-Docker @('volume', 'inspect', $config[0].home))) { Stop-Dispatch "seat home $($config[0].home) does not exist; the operator logs the seat in first" }
    }
    [Console]::Out.WriteLine("seat-dispatch: ok, seats in order: $(@($pool.Seats | ForEach-Object { $_.id }) -join ', ')")
    exit 0
}

$plan = New-Plan
if ($Action -ceq 'Plan') { [Console]::Out.WriteLine((ConvertTo-Json -InputObject $plan -Depth 6)); exit 0 }

$runner = @('seat-container.ps1', 'seat-container.template.ps1') | ForEach-Object { Join-Path -Path $PSScriptRoot -ChildPath $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $runner) { Stop-Dispatch 'seat-container.ps1 is not beside this script' }
$jobDir = Get-JobDir $RunNumber
if (Test-Path -LiteralPath $jobDir) { Stop-Dispatch "$jobDir exists, so run $RunNumber of $Packet was already dispatched; it is not started twice" }
$null = New-Item -ItemType Directory -Path $jobDir
function Write-Record([string] $Name, $Object) { [System.IO.File]::WriteAllText((Join-Path $jobDir $Name), (ConvertTo-Json -InputObject $Object).Replace("`r`n", "`n") + "`n") }
function Get-Clock { return [datetime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [cultureinfo]::InvariantCulture) }
Write-Record 'job.json' ([ordered]@{ schema = 'gal-seat-job-v1'; packet = $Packet; run = $RunNumber; seat = $plan.seat; profile = $plan.profile; setting = $plan.setting; continues_run = $ContinuesRun; dispatch_tip = $DispatchTip; started_at = Get-Clock })
[Console]::Out.WriteLine("seat-dispatch: $Packet on $($plan.seat), $($plan.setting) setting, $($plan.model) at $($plan.effort)")
$ErrorActionPreference = 'Continue'
$streams = @{}
foreach ($name in 'stdout', 'stderr') { $streams[$name] = [System.IO.StreamWriter]::new((Join-Path $jobDir "$name.log"), $false, [Text.UTF8Encoding]::new($false)); $streams[$name].AutoFlush = $true; $streams[$name].NewLine = "`n" }
# Each line is kept as it comes, so a job that is killed still leaves its trail.
& $runner -Action Run -Image $plan.image -Project $Project -Packet $Packet -Seat $plan.seat -SeatProfile $plan.profile -Unit $plan.unit -UnitCloses $plan.unit_closes -Command $plan.command `
    -TimeoutSeconds $plan.timeout_seconds -Memory $Memory -Pids $Pids -Cpus $Cpus -ContainerDir $ContainerDir 2>&1 | ForEach-Object {
    if ($_ -is [System.Management.Automation.ErrorRecord]) { $streams.stderr.WriteLine("$_"); [Console]::Error.WriteLine("$_") }
    else { $streams.stdout.WriteLine("$_"); [Console]::Out.WriteLine("$_") }
}
$code = $LASTEXITCODE
foreach ($s in $streams.Values) { $s.Dispose() }
Write-Record 'result.json' ([ordered]@{ exit_code = $code; ended_at = Get-Clock })
exit $code
