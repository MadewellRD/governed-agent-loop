<#
.SYNOPSIS
  Runs coding seats, and the gate over their work, in locked-down containers
  (GAL-D49, GAL-D53, SEAT-040 to SEAT-042, SEAT-047 and SEAT-090 to SEAT-097).

.DESCRIPTION
  An agent works on a Docker volume that holds one packet's clone. It never
  writes to this repository. Its commits come back as a git bundle, which is
  checked here before the packet branch moves. This script never runs git
  inside a work volume from this host: an agent can plant hooks and settings
  there, so git runs on the volume only inside a container with no network.

  Actions:

    Build      Builds the seat image from -ContainerDir and prints the digest
               reference that every other action needs.
    Provision  Clones -Branch at -DispatchTip into the packet's work volume,
               from a read-only mount of this repository's git directory. A
               volume that already holds the packet is kept as it is, so the
               next seat finds unfinished files in place. With -Restore, a
               volume that is gone is made again from the branch and that run's
               checkpoint. An index.lock left by an ended job is removed, and
               the output says so. Refused while a container uses the volume.
    Run        Runs -Command in the seat's container, on the work volume, with
               the seat's own home and a network whose only way out is the
               profile's allowlist proxy. The gate the agent runs there knows its
               role, packet and plan unit: GAL_ROLE is agent, GAL_PACKET is -Packet,
               and -Unit and -UnitCloses become GAL_UNIT and GAL_UNIT_CLOSES.
               Exits with the command's exit code.
    Probe      Runs -Command with the seat's home and network but no work volume,
               to read the seat's login and limits (SEAT-013).
    Checkpoint Saves the unfinished files in the work volume as a commit at
               refs/gal/checkpoint/<packet>/<run>, in a container with no network.
               The branch, the index and the files stay as they were (SEAT-040).
               A bundle of it is kept in this repository's git directory, at
               gal/checkpoints/<packet>/<run>.bundle, in case the volume is lost.
               It is a file and never a ref here, so no push can carry it.
    Return     Bundles the commits after -DispatchTip in a container with no
               network, then imports the bundle.
    Import     Verifies -BundlePath, fetches it to refs/gal/incoming/<packet>,
               checks that it descends from -DispatchTip, then moves -Branch.
               Any failure leaves the branch where it was.
    Gate       Clones -Branch at -DispatchTip, and -MainBranch beside it, into a
               fresh volume and runs -Command there with no network and no seat home.
               The files named in -Review reach it as GAL_REVIEWS (GAL-D51). New
               receipts are copied to -ReceiptOut, and so is one that takes the
               place of the packet's own receipt for the same tree, which has the
               same name. Exits with the command's exit code.
    Args       Prints the docker arguments of one -Kind as JSON. Runs nothing.
    Check      Validates a JSON argument list (-ArgsPath) for one -Kind.

  Every container's arguments pass the same check that Check runs, immediately
  before docker starts. The check is an allowlist: an option it does not know is
  refused, and so is a missing limit.

  The script creates volumes and never deletes one. Work and gate volumes carry
  the labels gal.project and gal.packet, so the operator can find them. A seat's
  home volume is named gal-seat-<seat> and holds its login; never remove it.

  A seat home serves one container at a time. Every container that mounts it is
  named gal-seat-<seat>-lock, and Docker gives a name to one container only, so
  the lock ends with the container and cannot go stale (SEAT-013).

  Exit 90: refused before anything ran, or a returned bundle was refused.
  Exit 91: docker or git failed. Other codes from Run and Gate belong to the
  command; 124 means it reached -TimeoutSeconds.

  Run from any path inside the repository:
      pwsh -NoProfile -Command "& ./scripts/seat-container.ps1 -Action Provision -Project demo -Packet PKT-001 -Branch agent/PKT-001 -DispatchTip <sha> -Image <digest ref>"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Build', 'Provision', 'Run', 'Probe', 'Checkpoint', 'Return', 'Import', 'Gate', 'Args', 'Check')]
    [string] $Action,

    # The seat image, by digest: name@sha256:<64 hex>, or a bare sha256:<64 hex>.
    [string] $Image,

    # Names. The project keeps two loops on one Docker engine apart.
    [string] $Project = 'gal',
    [string] $Packet,
    [string] $Seat,
    [ValidateSet('codex', 'antigravity')] [string] $SeatProfile = 'codex',

    # The packet branch, and the commit it was at when the work was dispatched.
    [string] $Branch,
    [string] $DispatchTip,

    # Checkpoint only: the run's number in the cursor.
    [ValidateRange(1, 9999)] [int] $RunNumber = 1,
    # Provision only: the run whose checkpoint a lost volume is made again from.
    [ValidateRange(0, 9999)] [int] $Restore = 0,
    # SWAP 1: the integration branch, which a gate compares the packet with.
    [string] $MainBranch = 'main',

    # The program and its arguments, for Run, Probe and Gate.
    [string[]] $Command,
    [ValidateRange(1, 86400)] [int] $TimeoutSeconds = 14400,

    # Limits. The engine may be shared with other work.
    [ValidatePattern('^[1-9][0-9]*[mg]$')] [string] $Memory = '4g',
    [ValidateRange(16, 4096)] [int] $Pids = 512,
    [ValidateRange(1, 64)] [int] $Cpus = 4,

    # SWAP 1: where the kit's container files live in this repository.
    [string] $ContainerDir = 'ops/pm/container',
    # Build only: the name given to the image.
    [ValidatePattern('^[a-z0-9][a-z0-9._/-]*(:[A-Za-z0-9._-]+)?$')] [string] $ImageName = 'gal-seat:latest',

    # SWAP 3: receipts directory, repo-relative.
    [string] $ReceiptsDir = 'docs/gate-receipts',
    [string] $ReceiptOut,
    # Gate only: paths the packet may not rewrite, because the gate and the loop
    # run them from the repository (harness F2, N2).
    [string[]] $GateSealedPaths = @('scripts/'),
    # Gate only: the review records of the packet, one JSON file per reviewer.
    [string[]] $Review,
    # Run only: the plan unit the packet serves, and whether it completes it.
    [string] $Unit,
    [string] $UnitCloses,

    [string] $BundlePath,
    [ValidateRange(1, 4096)] [int] $MaxBundleMB = 512,

    [ValidateSet('agent', 'probe', 'git', 'gate', 'proxy')] [string] $Kind = 'agent',
    [string] $ArgsPath
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$ExitRefused = 90
$ExitEngine = 91
$GitTimeoutSeconds = 1800

function Write-Line([string] $Message) { [Console]::Out.WriteLine("seat-container: $Message") }
function Stop-Seat([int] $Code, [string] $Message) { [Console]::Error.WriteLine("seat-container: $Message"); exit $Code }

$ImagePattern = '^([a-z0-9][a-z0-9._/:-]*@)?sha256:[0-9a-f]{64}$'
$LabelPattern = '^[A-Za-z0-9][A-Za-z0-9-]{0,40}$'

# ---------------------------------------------------------------------------
# The argument check (SEAT-091). Returns one line per finding, none on a pass.
# ---------------------------------------------------------------------------
$FixedValue = [ordered]@{
    '--pull'         = 'never'
    '--cap-drop'     = 'ALL'
    '--security-opt' = 'no-new-privileges'
    '--user'         = '1000:1000'
}
$FixedFlag = @('--rm', '--init', '--read-only')
$BoundedValue = [ordered]@{
    '--memory'      = '^[1-9][0-9]*[mg]$'
    '--memory-swap' = '^[1-9][0-9]*[mg]$'
    '--pids-limit'  = '^[1-9][0-9]*$'
    '--cpus'        = '^[1-9][0-9]*$'
    '--tmpfs'       = '^/tmp:rw,nosuid,nodev,size=[1-9][0-9]*[mg]$'
}
$OtherValue = @('--name', '--label', '--network', '--mount', '--env', '--workdir')

function Get-ArgFinding([string] $ForKind, [string[]] $Argv, [string] $ForSeat) {
    $findings = [System.Collections.Generic.List[string]]::new()
    if ($Argv.Count -eq 0 -or $Argv[0] -cne 'run') { return , @('the arguments do not start with run') }
    $values = [System.Collections.Generic.List[object]]::new()
    $flags = [System.Collections.Generic.List[string]]::new()
    $i = 1
    while ($i -lt $Argv.Count -and $Argv[$i].StartsWith('-')) {
        $name = $Argv[$i]
        if ($FixedFlag -ccontains $name -or $name -ceq '--detach') { $flags.Add($name); $i++; continue }
        if (-not ($FixedValue.Contains($name) -or $BoundedValue.Contains($name) -or $OtherValue -ccontains $name)) {
            $findings.Add("option $name is not on the allowlist"); $i++; continue
        }
        if ($i + 1 -ge $Argv.Count) { $findings.Add("option $name has no value"); $i++; continue }
        $values.Add([pscustomobject]@{ Name = $name; Value = $Argv[$i + 1] })
        $i += 2
    }
    if ($i -ge $Argv.Count) { $findings.Add('no image is named') }
    elseif ($Argv[$i] -cnotmatch $ImagePattern) { $findings.Add("image '$($Argv[$i])' is not pinned by digest (SEAT-090)") }

    foreach ($f in $FixedFlag) { if ($flags -cnotcontains $f) { $findings.Add("$f is missing") } }
    foreach ($k in $FixedValue.Keys) {
        $got = @($values | Where-Object { $_.Name -ceq $k } | ForEach-Object { $_.Value })
        if ($got.Count -ne 1 -or $got[0] -cne $FixedValue[$k]) { $findings.Add("$k must be given once, as $($FixedValue[$k])") }
    }
    foreach ($k in $BoundedValue.Keys) {
        $got = @($values | Where-Object { $_.Name -ceq $k } | ForEach-Object { $_.Value })
        if ($got.Count -ne 1 -or $got[0] -cnotmatch $BoundedValue[$k]) { $findings.Add("$k must be given once, within its form") }
    }
    $mem = @($values | Where-Object { $_.Name -ceq '--memory' } | ForEach-Object { $_.Value })
    $swap = @($values | Where-Object { $_.Name -ceq '--memory-swap' } | ForEach-Object { $_.Value })
    if (($mem -join ',') -cne ($swap -join ',')) { $findings.Add('--memory-swap must equal --memory, so swap adds nothing') }

    if (($ForKind -ceq 'proxy') -ne ($flags -ccontains '--detach')) { $findings.Add('--detach belongs to the proxy and to nothing else') }

    # The network each kind may join.
    $nets = @($values | Where-Object { $_.Name -ceq '--network' } | ForEach-Object { $_.Value })
    $wantNet = switch -CaseSensitive ($ForKind) { { $_ -cin 'agent', 'probe' } { '^gal-[A-Za-z0-9-]+-net$' } 'proxy' { '^bridge$' } default { '^none$' } }
    if ($nets.Count -ne 1 -or $nets[0] -cnotmatch $wantNet) { $findings.Add("--network must be given once and match $wantNet for kind $ForKind (SEAT-092)") }

    # Mounts are exact per kind, so the Docker socket, a Windows folder and
    # another seat's home have no way in.
    $mounts = @($values | Where-Object { $_.Name -ceq '--mount' } | ForEach-Object { $_.Value })
    $work = '^type=volume,src=gal-[A-Za-z0-9-]+-(work|gate)-[A-Za-z0-9-]+,dst=/work$'
    $source = '^type=bind,src=[^,]+[\\/][^,\\/]*\.git,dst=/src,readonly$'
    $seatHome = '^type=volume,src=gal-seat-' + [regex]::Escape($ForSeat) + ',dst=/seat$'
    $permitted = switch -CaseSensitive ($ForKind) {
        'agent' { , @($work, $seatHome) }
        'probe' { , @($seatHome) }
        'git' { , @($work, $source) }
        'gate' { , @($work) }
        'proxy' { , @() }
    }
    foreach ($m in $mounts) {
        if (@($permitted | Where-Object { $m -cmatch $_ }).Count -eq 0) { $findings.Add("mount '$m' is not permitted for kind $ForKind (SEAT-091)") }
    }
    if ($ForKind -cnotin 'proxy', 'probe' -and @($mounts | Where-Object { $_ -cmatch $work }).Count -ne 1) { $findings.Add('the work volume must be mounted once at /work') }
    if ($ForKind -cin 'agent', 'probe') {
        if (-not $ForSeat -or @($mounts | Where-Object { $_ -cmatch $seatHome }).Count -ne 1) { $findings.Add("the seat's own home must be mounted once at /seat (SEAT-091)") }
        $names = @($values | Where-Object { $_.Name -ceq '--name' } | ForEach-Object { $_.Value })
        if ($names.Count -ne 1 -or $names[0] -cne "gal-seat-$ForSeat-lock") { $findings.Add("--name must be given once, as gal-seat-$ForSeat-lock, which is the seat's lock (SEAT-013)") }
    }
    return , $findings.ToArray()
}

# ---------------------------------------------------------------------------
# Argument construction.
# ---------------------------------------------------------------------------
function Get-ProxyHost {
    $path = Join-Path -Path $ContainerDir -ChildPath 'egress.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-Seat $ExitRefused "$path does not exist; pass -ContainerDir" }
    $egress = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $path).ProviderPath) | ConvertFrom-Json
    $hosts = @($egress.profiles.$SeatProfile)
    foreach ($h in $hosts) { if ($h -cnotmatch '^[a-z0-9-]+(\.[a-z0-9-]+)+$') { Stop-Seat $ExitRefused "egress host '$h' is not a plain lowercase host name" } }
    if ($hosts.Count -eq 0) { Stop-Seat $ExitRefused "egress.json allows no host for profile $SeatProfile" }
    return , $hosts
}

# A changed image or host list gives a new name, so a running proxy can never
# serve an older list.
function Get-ProxyBase {
    $text = "$Image $((Get-ProxyHost) -join ' ')"
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text))).ToLowerInvariant()
    return "gal-$Project-$SeatProfile-$($hash.Substring(0, 8))"
}

function New-ContainerArg([string] $ForKind, [string] $Volume, [string] $GitDir, [string[]] $Inner) {
    $stamp = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $name = switch -CaseSensitive ($ForKind) {
        'proxy' { "$(Get-ProxyBase)-proxy" }
        { $_ -cin 'agent', 'probe' } { "gal-seat-$Seat-lock" }
        default { "gal-$Project-$ForKind-$Packet-$stamp" }
    }
    $argv = [System.Collections.Generic.List[string]]::new()
    $add = { foreach ($a in $args) { $argv.Add([string]$a) } }
    & $add 'run' '--rm' '--init' '--read-only'
    & $add '--name' $name '--label' "gal.project=$Project" '--label' "gal.kind=$ForKind"
    if ($ForKind -cne 'proxy') { & $add '--label' "gal.packet=$Packet" }
    & $add '--pull' 'never' '--cap-drop' 'ALL' '--security-opt' 'no-new-privileges' '--user' '1000:1000'
    $limit = if ($ForKind -ceq 'proxy') { @('256m', 64, 1) } else { @($Memory, $Pids, $Cpus) }
    & $add '--memory' $limit[0] '--memory-swap' $limit[0] '--pids-limit' $limit[1] '--cpus' $limit[2]
    & $add '--tmpfs' "/tmp:rw,nosuid,nodev,size=$($limit[0])"
    switch -CaseSensitive ($ForKind) {
        'proxy' { & $add '--detach' '--network' 'bridge' }
        'agent' { & $add '--network' "$(Get-ProxyBase)-net" '--mount' "type=volume,src=$Volume,dst=/work" '--mount' "type=volume,src=gal-seat-$Seat,dst=/seat" }
        'probe' { & $add '--network' "$(Get-ProxyBase)-net" '--mount' "type=volume,src=gal-seat-$Seat,dst=/seat" }
        default { & $add '--network' 'none' '--mount' "type=volume,src=$Volume,dst=/work" }
    }
    if ($ForKind -ceq 'git' -and $GitDir) { & $add '--mount' "type=bind,src=$GitDir,dst=/src,readonly" }
    if ($ForKind -cne 'proxy') { & $add '--workdir' $(if ($ForKind -ceq 'probe') { '/tmp' } else { '/work' }) }
    if ($ForKind -cin 'agent', 'probe') {
        & $add '--env' 'HOME=/seat' '--env' 'CODEX_HOME=/seat'
        & $add '--env' "GIT_AUTHOR_NAME=GAL agent ($Seat)" '--env' "GIT_COMMITTER_NAME=GAL agent ($Seat)"
        & $add '--env' 'GIT_AUTHOR_EMAIL=agent@gal.invalid' '--env' 'GIT_COMMITTER_EMAIL=agent@gal.invalid'
        foreach ($v in 'HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy') { & $add '--env' "$v=http://galproxy:3128" }
        foreach ($v in 'NO_PROXY', 'no_proxy') { & $add '--env' "$v=127.0.0.1,localhost" }
        if ($ForKind -ceq 'agent') {
            # The plain gate command is all an agent is granted, so what the gate
            # must be told is set here and never taken from this host's variables.
            & $add '--env' 'GAL_ROLE=agent' '--env' "GAL_PACKET=$Packet"
            if ($Unit) { & $add '--env' "GAL_UNIT=$Unit" '--env' "GAL_UNIT_CLOSES=$UnitCloses" }
        }
    } elseif ($ForKind -ceq 'gate') {
        # The gate is not an agent, so it gets the real git ahead of the guard.
        & $add '--env' 'HOME=/tmp' '--env' 'PATH=/usr/bin:/usr/local/bin:/usr/sbin:/usr/local/sbin:/bin:/sbin'
        foreach ($v in 'GAL_ROLE', 'GAL_PACKET', 'GAL_UNIT', 'GAL_UNIT_CLOSES', 'GAL_AGENT_RUNS', 'GAL_REVIEWS', 'GAL_IDENTITY', 'GAL_JOB_ID') {
            $value = [Environment]::GetEnvironmentVariable($v)
            if ($value) { & $add '--env' "$v=$value" }
        }
    } elseif ($ForKind -ceq 'git') { & $add '--env' 'HOME=/tmp' }
    $argv.Add($Image)
    # Every container ends by itself, because killing this script does not stop
    # what docker already started. The proxy outlives its agent by two minutes.
    $seconds = switch -CaseSensitive ($ForKind) { 'proxy' { $TimeoutSeconds + 120 } 'git' { $GitTimeoutSeconds } default { $TimeoutSeconds } }
    & $add 'timeout' '--kill-after=30' $seconds
    if ($ForKind -ceq 'proxy') { & $add 'node' '/opt/gal/proxy.js'; foreach ($h in (Get-ProxyHost)) { $argv.Add($h) } }
    else { foreach ($a in $Inner) { $argv.Add($a) } }
    return , $argv.ToArray()
}

function Assert-ContainerArg([string] $ForKind, [string[]] $Argv) {
    $findings = Get-ArgFinding $ForKind $Argv $Seat
    if ($findings.Count -gt 0) { Stop-Seat $ExitRefused "refused: $($findings -join '; ')" }
}

# ---------------------------------------------------------------------------
# Running docker and git.
# ---------------------------------------------------------------------------
function Invoke-Tool([string] $Tool, [string[]] $ToolArgs, [switch] $AllowFailure) {
    $ErrorActionPreference = 'Continue'
    $all = @(& $Tool @ToolArgs 2>&1)
    $code = $LASTEXITCODE
    $out = @($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
    $said = (@($all | ForEach-Object { "$_" }) | Select-Object -Last 5) -join ' '
    if ($code -ne 0 -and -not $AllowFailure) { Stop-Seat $ExitEngine "$Tool $($ToolArgs[0]) exited $code`: $said" }
    return [pscustomobject]@{ Code = $code; Out = $out; Said = $said }
}

# git on this host's own repository. Never pointed at a work volume (SEAT-095).
function Invoke-HostGit([string[]] $GitArgs, [switch] $AllowFailure) {
    return Invoke-Tool 'git' $GitArgs -AllowFailure:$AllowFailure
}

# A container with no network, for git on a work volume.
function Invoke-GitBox([string] $Volume, [string] $GitDir, [string[]] $Inner, [switch] $AllowFailure) {
    $argv = New-ContainerArg 'git' $Volume $GitDir $Inner
    Assert-ContainerArg 'git' $argv
    return Invoke-Tool 'docker' $argv -AllowFailure:$AllowFailure
}

function Assert-Name([string] $Label, [string] $Value) {
    if ($Value -cnotmatch $LabelPattern) { Stop-Seat $ExitRefused "-$Label must be letters, digits and hyphens, at most 41 characters; got '$Value'" }
}
function Assert-Image {
    if ($Image -cnotmatch $ImagePattern) { Stop-Seat $ExitRefused "-Image must be pinned by digest, as name@sha256:<64 hex>; got '$Image' (SEAT-090)" }
}
function Assert-Commit {
    if ($DispatchTip -cnotmatch '^[0-9a-f]{40}$') { Stop-Seat $ExitRefused '-DispatchTip must be a full 40-character commit id' }
}
function Assert-Branch {
    if (-not $Branch -or $Branch.StartsWith('-') -or (Invoke-HostGit @('check-ref-format', "refs/heads/$Branch") -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "-Branch '$Branch' is not a branch name" }
}
function Get-BranchTip {
    $r = Invoke-HostGit @('rev-parse', '--verify', '--quiet', "refs/heads/$Branch^{commit}") -AllowFailure
    if ($r.Code -ne 0) { Stop-Seat $ExitRefused "branch '$Branch' does not exist here" }
    return $r.Out[0]
}
function Get-HostGitDir {
    $dir = (Invoke-HostGit @('rev-parse', '--path-format=absolute', '--git-common-dir')).Out[0]
    if ($dir.Contains(',')) { Stop-Seat $ExitRefused "the repository path '$dir' contains a comma, which a mount cannot carry" }
    return $dir
}

# Clones the packet branch into a volume, or takes up the volume an earlier run
# left. $5 is the integration branch, which a gate needs to tell the packet's
# commits from the rest. $6 and $7 name a checkpoint and its bundle: when the
# volume does not hold that checkpoint, the volume of the run that made it is
# gone, so its files are laid out again over the clone (SEAT-041). The checkpoint
# ref is written last, so an interrupted restore is done again. Prints unlocked
# when it removed a stale index.lock (SEAT-047), and last: cloned, existing or
# restored.
$CloneScript = @'
set -eu
[ ! -x /usr/bin/git ] || PATH="/usr/bin:$PATH"
src=$1 work=$2 branch=$3 tip=$4 main=$5 ref=$6 bundle=$7
g() { git -C "$work" -c core.hooksPath=/dev/null -c core.fsmonitor=false -c gc.auto=0 "$@"; }
said=existing
if [ -e "$work/.git" ]; then
  g merge-base --is-ancestor "$tip" "refs/heads/$branch" || { echo mismatch; exit 3; }
  if [ -e "$work/.git/index.lock" ]; then rm -f "$work/.git/index.lock"; echo unlocked; fi
else
  [ -z "$(ls -A "$work")" ] || { echo mismatch; exit 3; }
  git clone -q --no-tags --single-branch -b "$branch" "$src" "$work"
  g remote remove origin
  [ "$(g rev-parse HEAD)" = "$tip" ] || { echo mismatch; exit 3; }
  [ -z "$main" ] || [ "$main" = "$branch" ] || g fetch -q --no-tags "$src" "+refs/heads/$main:refs/heads/$main"
  said=cloned
fi
if [ -n "$ref" ] && ! g rev-parse --verify --quiet "$ref^{commit}" >&2; then
  [ -f "$bundle" ] || { echo nobundle; exit 4; }
  [ "$(g rev-parse "refs/heads/$branch")" = "$tip" ] || { echo mismatch; exit 3; }
  g fetch -q --no-tags "$bundle" "+$ref:refs/gal/restoring"
  [ "$(g rev-parse refs/gal/restoring^)" = "$tip" ] || { echo mismatch; exit 3; }
  g read-tree --reset -u refs/gal/restoring
  g read-tree "$tip"
  g update-ref "$ref" refs/gal/restoring
  g update-ref -d refs/gal/restoring
  said=restored
fi
echo "$said"
'@.Replace("`r`n", "`n")

# Saves every unfinished file as one commit on top of the branch tip. It works in
# an index of its own, so git status is the same before and after. A second call
# for the same run keeps the first commit. Prints the commit, or clean.
$CheckpointScript = @'
set -eu
g() { git -C "$repo" -c core.hooksPath=/dev/null -c core.fsmonitor=false -c gc.auto=0 "$@"; }
[ ! -x /usr/bin/git ] || PATH="/usr/bin:$PATH"
repo=$1 ref=$3
if g rev-parse --verify --quiet "$ref^{commit}"; then exit 0; fi
tip=$(g rev-parse --verify "refs/heads/$2^{commit}")
box=$(mktemp -d)
export GIT_INDEX_FILE="$box/index"
g read-tree "$tip"
g add --all >&2
tree=$(g write-tree)
[ "$tree" != "$(g rev-parse "$tip^{tree}")" ] || { echo clean; exit 0; }
export GIT_AUTHOR_NAME='GAL checkpoint' GIT_AUTHOR_EMAIL=checkpoint@gal.invalid
export GIT_COMMITTER_NAME='GAL checkpoint' GIT_COMMITTER_EMAIL=checkpoint@gal.invalid
commit=$(g commit-tree "$tree" -p "$tip" -m "Unfinished work, saved as $ref")
g update-ref "$ref" "$commit" 0000000000000000000000000000000000000000
echo "$commit"
'@.Replace("`r`n", "`n")

# Only a job that has ended leaves its volume to anyone else.
function Assert-Free([string] $Volume) {
    $busy = @((Invoke-Tool 'docker' @('ps', '--quiet', '--filter', "volume=$Volume")).Out | Where-Object { $_ })
    if ($busy.Count -gt 0) { Stop-Seat $ExitRefused "a container still works on $Volume; nothing was changed" }
}

function Get-CheckpointPath([int] $Run) { return Join-Path -Path (Get-HostGitDir) -ChildPath "gal/checkpoints/$Packet/$Run.bundle" }

# Writes the receipts of a gate to $OutDir and returns how many. $Names are the
# JSON files in the volume's receipts directory; $Read gives the text of one. A
# receipt is named after the tree it binds, so the supervisor's gate on a tip whose
# agent committed a receipt writes a file of the same name, and the later one wins
# (gate-receipt.schema.json). Only a receipt this packet added may be replaced that
# way: the gate runs agent-written code, so a change it makes to a review, or to a
# receipt that is on the integration branch, never leaves the volume.
function Get-Sha256Hex([string] $Text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))).Replace('-', '').ToLowerInvariant()) } finally { $sha.Dispose() }
}

# A gate that passed printed 'RECEIPT sha256=<hex> file=<name>' for the receipt
# it wrote. The receipt in the volume must still hash to that line, so a step
# that rewrites the receipt after the gate's verdict is caught (harness F5).
function Assert-ReceiptEcho([string[]] $GateOut, [string[]] $Names, [scriptblock] $Read) {
    $echo = @($GateOut | Where-Object { $_ -cmatch '^RECEIPT sha256=[0-9a-f]{64} file=.+$' }) | Select-Object -Last 1
    if (-not $echo) { Stop-Seat $ExitRefused 'the gate passed but printed no RECEIPT line, so its receipt cannot be verified' }
    $null = $echo -cmatch '^RECEIPT sha256=([0-9a-f]{64}) file=(.+)$'
    $hash = $Matches[1]; $file = $Matches[2]
    if ($Names -cnotcontains $file) { Stop-Seat $ExitRefused "the gate printed a RECEIPT line for $file, which the volume does not hold" }
    if ((Get-Sha256Hex (& $Read $file)) -cne $hash) { Stop-Seat $ExitRefused "receipt $file does not hash to the RECEIPT line the gate printed; it was rewritten after the verdict" }
}

function Copy-GateReceipt([string[]] $Names, [scriptblock] $Read, [string] $OutDir) {
    $dir = $ReceiptsDir.TrimEnd('/')
    $atTip = @((Invoke-HostGit @('ls-tree', '--name-only', $DispatchTip, "$dir/")).Out | ForEach-Object { ($_ -split '/')[-1] })
    $merged = @((Invoke-HostGit @('ls-tree', '--name-only', "refs/heads/$MainBranch", "$dir/")).Out | ForEach-Object { ($_ -split '/')[-1] })
    $count = 0
    foreach ($n in $Names) {
        $held = $atTip -ccontains $n
        if ($held -and ($n -cnotmatch '^[0-9a-f]{12}\.json$' -or $merged -ccontains $n)) { continue }
        $text = & $Read $n
        $old = $null
        if ($held) {
            $old = ((Invoke-HostGit @('show', "${DispatchTip}:$dir/$n")).Out -join "`n").TrimEnd()
            if ($text.TrimEnd() -ceq $old) { continue }
        }
        try { $null = $text | ConvertFrom-Json } catch { Stop-Seat $ExitRefused "receipt $n is not JSON" }
        $null = New-Item -ItemType Directory -Force -Path $OutDir
        $dst = Join-Path -Path (Resolve-Path -LiteralPath $OutDir).ProviderPath -ChildPath $n
        # A file already there may go only when it is the committed one, unchanged.
        if ((Test-Path -LiteralPath $dst) -and ($null -eq $old -or [System.IO.File]::ReadAllText($dst).Replace("`r`n", "`n").TrimEnd() -cne $old)) {
            Stop-Seat $ExitRefused "$dst exists; refusing to overwrite it"
        }
        [System.IO.File]::WriteAllText($dst, "$text`n", [System.Text.UTF8Encoding]::new($false))
        Write-Line "receipt $dst"
        $count++
    }
    return $count
}

function New-Clone([string] $Volume, [string] $VolumeKind) {
    if ((Get-BranchTip) -cne $DispatchTip) { Stop-Seat $ExitRefused "branch '$Branch' is not at -DispatchTip $DispatchTip" }
    $main = if ($VolumeKind -ceq 'gate') { $MainBranch } else { '' }
    $ref = ''
    $bundle = ''
    if ($VolumeKind -ceq 'work') {
        Assert-Free $Volume
        if ($Restore -gt 0) { $ref = "refs/gal/checkpoint/$Packet/$Restore"; $bundle = "/src/gal/checkpoints/$Packet/$Restore.bundle" }
    }
    $null = Invoke-Tool 'docker' @('volume', 'create', '--label', "gal.project=$Project", '--label', "gal.packet=$Packet", '--label', "gal.kind=$VolumeKind", $Volume)
    $r = Invoke-GitBox $Volume (Get-HostGitDir) @('sh', '-c', $CloneScript, 'clone', '/src', '/work', $Branch, $DispatchTip, $main, $ref, $bundle) -AllowFailure
    if ($r.Code -eq 3) { Stop-Seat $ExitRefused "volume $Volume holds something other than '$Branch' from $DispatchTip" }
    if ($r.Code -eq 4) { Stop-Seat $ExitRefused "neither $Volume nor $(Get-CheckpointPath $Restore) holds the checkpoint of run $Restore, so its unfinished work is lost (SEAT-041)" }
    if ($r.Code -ne 0) { Stop-Seat $ExitEngine "clone into $Volume exited $($r.Code): $($r.Said)" }
    if ($r.Out -ccontains 'unlocked') { Write-Line "removed a stale index.lock from $Volume (SEAT-047)" }
    return $r.Out[-1]
}

# The seat network has no route out. Isolated gateway mode also removes the
# engine host's own address from it, which --internal alone leaves reachable.
function Start-Proxy {
    $base = Get-ProxyBase
    $net = "$base-net"
    $proxy = "$base-proxy"
    if ((Invoke-Tool 'docker' @('network', 'inspect', $net) -AllowFailure).Code -ne 0) {
        $null = Invoke-Tool 'docker' @('network', 'create', '--internal', '--opt', 'com.docker.network.bridge.gateway_mode_ipv4=isolated', '--label', "gal.project=$Project", $net)
    }
    $shape = Invoke-Tool 'docker' @('network', 'inspect', '--format', '{{.Internal}} {{index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}', $net)
    if ($shape.Out[0] -cne 'true isolated') { Stop-Seat $ExitRefused "network $net is not internal and isolated (SEAT-092)" }
    if ((Invoke-Tool 'docker' @('container', 'inspect', $proxy) -AllowFailure).Code -eq 0) { Stop-Seat $ExitRefused "proxy $proxy is already running; another run holds this profile" }
    $argv = New-ContainerArg 'proxy' '' '' @()
    Assert-ContainerArg 'proxy' $argv
    $null = Invoke-Tool 'docker' $argv
    $null = Invoke-Tool 'docker' @('network', 'connect', '--alias', 'galproxy', $net, $proxy)
    foreach ($n in 1..50) {
        if (@((Invoke-Tool 'docker' @('logs', $proxy) -AllowFailure).Out) -ccontains 'READY') { return $proxy }
        Start-Sleep -Milliseconds 200
    }
    $null = Invoke-Tool 'docker' @('stop', '--time', '2', $proxy) -AllowFailure
    Stop-Seat $ExitEngine "proxy $proxy did not become ready"
}

# Copies a container's stdout to a file as bytes, up to a limit.
function Export-Bundle([string] $Volume, [string] $OutPath, [string[]] $What) {
    $argv = New-ContainerArg 'git' $Volume '' (@('/usr/bin/git', '-C', '/work', 'bundle', 'create', '-') + $What)
    Assert-ContainerArg 'git' $argv
    $psi = [System.Diagnostics.ProcessStartInfo]::new('docker')
    foreach ($a in $argv) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi)
    $errText = $p.StandardError.ReadToEndAsync()
    $limit = [long]$MaxBundleMB * 1MB
    $total = [long]0
    $buffer = [byte[]]::new(1MB)
    $file = [System.IO.File]::Create($OutPath)
    try {
        while (($n = $p.StandardOutput.BaseStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $total += $n
            if ($total -gt $limit) { $p.Kill($true); Stop-Seat $ExitRefused "the returned bundle is larger than $MaxBundleMB MB; nothing was taken from it" }
            $file.Write($buffer, 0, $n)
        }
    } finally { $file.Dispose() }
    $p.WaitForExit()
    if ($p.ExitCode -ne 0) { Stop-Seat $ExitEngine "git bundle exited $($p.ExitCode): $($errText.Result.Trim())" }
    return $total
}

# The bundle is untrusted input. Nothing moves until every check has passed.
function Import-Bundle([string] $Path) {
    $kept = "branch '$Branch' did not move"
    if ((Get-BranchTip) -cne $DispatchTip) { Stop-Seat $ExitRefused "branch '$Branch' is not at -DispatchTip $DispatchTip; nothing imported" }
    $held = @((Invoke-HostGit @('worktree', 'list', '--porcelain')).Out | Where-Object { $_ -ceq "branch refs/heads/$Branch" })
    if ($held.Count -gt 0) { Stop-Seat $ExitRefused "'$Branch' is checked out in a worktree here, which a branch move would leave stale; $kept" }
    if ((Invoke-HostGit @('bundle', 'verify', '--quiet', $Path) -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "the bundle does not verify; $kept" }
    $heads = Invoke-HostGit @('bundle', 'list-heads', $Path) -AllowFailure
    if ($heads.Code -ne 0 -or $heads.Out.Count -ne 1 -or $heads.Out[0] -cnotmatch "^([0-9a-f]{40}) $([regex]::Escape("refs/heads/$Branch"))$") { Stop-Seat $ExitRefused "the bundle does not hold exactly '$Branch'; $kept" }
    $tip = $Matches[1]
    $incoming = "refs/gal/incoming/$Packet"
    $fetch = Invoke-HostGit @('-c', 'fetch.fsckObjects=true', '-c', 'gc.auto=0', 'fetch', '--quiet', '--no-tags', '--no-write-fetch-head', '--no-recurse-submodules', $Path, "+refs/heads/${Branch}:$incoming") -AllowFailure
    if ($fetch.Code -ne 0) { Stop-Seat $ExitRefused "the bundle did not fetch: $($fetch.Said); $kept" }
    if ((Invoke-HostGit @('rev-parse', '--verify', $incoming)).Out[0] -cne $tip) { Stop-Seat $ExitRefused "$incoming is not the bundle's tip; $kept" }
    if ((Invoke-HostGit @('merge-base', '--is-ancestor', $DispatchTip, $incoming) -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "the returned history does not descend from $DispatchTip; $kept, and the refused tip stays at $incoming" }
    # A path no Windows checkout can hold would wedge every later worktree add on
    # the host, so it is refused before the branch moves (harness F7).
    $bad = @()
    $seen = @{}
    foreach ($f in @((Invoke-HostGit @('ls-tree', '-r', '--name-only', $incoming)).Out | Where-Object { $_ })) {
        foreach ($seg in ($f -split '/')) {
            if ($seg -cmatch '[<>:"|?*\x00-\x1f]' -or $seg -cmatch '[. ]$' -or $seg -match '^(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') { $bad += $f; break }
        }
        $k = $f.ToLowerInvariant()
        if ($seen.ContainsKey($k) -and $seen[$k] -cne $f) { $bad += $f } else { $seen[$k] = $f }
    }
    if ($bad.Count -gt 0) { Stop-Seat $ExitRefused "the bundle holds paths no Windows checkout can hold: $(@($bad | Select-Object -First 3) -join ', '); $kept" }
    # Compare and swap: refused if the branch moved since the check above.
    if ((Invoke-HostGit @('update-ref', '-m', "seat-container: $Packet", "refs/heads/$Branch", $tip, $DispatchTip) -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "'$Branch' moved during the import; $kept" }
    $count = (Invoke-HostGit @('rev-list', '--count', "$DispatchTip..$tip")).Out[0]
    Write-Line "returned $count commit(s); '$Branch' is at $tip"
}

# The gate reads the reviews from its environment, because they are not committed
# until it has passed (GAL-D39). A Windows command line holds 32,767 characters,
# and the runs of the packet need room beside them.
function Read-ReviewFile([string[]] $Path) {
    $records = foreach ($p in $Path) {
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Stop-Seat $ExitRefused "-Review names no file: $p" }
        try { $node = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $p).ProviderPath)) } catch { Stop-Seat $ExitRefused "review $p is not JSON" }
        if ($node -isnot [System.Text.Json.Nodes.JsonObject]) { Stop-Seat $ExitRefused "review $p is not a JSON object" }
        # One line, with everything outside ASCII escaped.
        $node.ToJsonString()
    }
    $text = "[$(@($records) -join ',')]"
    if ($text.Length -gt 16000) { Stop-Seat $ExitRefused "the reviews hold $($text.Length) characters and the limit is 16000; keep the long prose in the .md review" }
    return $text
}

# ---------------------------------------------------------------------------
# Actions.
# ---------------------------------------------------------------------------
if ($Action -ceq 'Check') {
    if (-not $ArgsPath -or -not (Test-Path -LiteralPath $ArgsPath -PathType Leaf)) { Stop-Seat $ExitRefused '-ArgsPath must name a JSON file' }
    $argv = [string[]]@([System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $ArgsPath).ProviderPath) | ConvertFrom-Json)
    Assert-ContainerArg $Kind $argv
    Write-Line "ok: $Kind arguments hold every required setting"
    exit 0
}

if ($Action -ceq 'Build') {
    if (-not (Test-Path -LiteralPath (Join-Path -Path $ContainerDir -ChildPath 'Dockerfile') -PathType Leaf)) { Stop-Seat $ExitRefused "$ContainerDir holds no Dockerfile; pass -ContainerDir" }
    & docker build --tag $ImageName $ContainerDir
    if ($LASTEXITCODE -ne 0) { Stop-Seat $ExitEngine "docker build exited $LASTEXITCODE" }
    $id = (Invoke-Tool 'docker' @('image', 'inspect', '--format', '{{.Id}}', $ImageName)).Out[0]
    Write-Line "image $id"
    exit 0
}

Assert-Name 'Project' $Project
Assert-Name 'Packet' $Packet
if ($Action -cne 'Import') { Assert-Image }
$needsSeat = $Action -cin 'Run', 'Probe' -or ($Action -ceq 'Args' -and $Kind -cin 'agent', 'probe')
if ($needsSeat) { Assert-Name 'Seat' $Seat }
if ($Action -cin 'Run', 'Probe', 'Gate' -and @($Command).Where({ $_ }).Count -eq 0) { Stop-Seat $ExitRefused "-Command is required for $Action" }
$workVolume = "gal-$Project-work-$Packet"

if ($Review) { $env:GAL_REVIEWS = Read-ReviewFile $Review }
if ($Unit -or $UnitCloses) {
    if ($Unit -cnotmatch '^[A-Z][A-Za-z0-9-]*$' -or $UnitCloses -cnotin 'true', 'false') { Stop-Seat $ExitRefused "-Unit must be a plan unit id with -UnitCloses true or false; got '$Unit' and '$UnitCloses' (GAL-D44)" }
}
if ($Action -ceq 'Args') {
    $gitDir = if ($Kind -ceq 'git') { Get-HostGitDir } else { '' }
    $argv = New-ContainerArg $Kind $workVolume $gitDir @($Command)
    Assert-ContainerArg $Kind $argv
    [Console]::Out.WriteLine((ConvertTo-Json -InputObject $argv -Compress))
    exit 0
}

if ($Action -cin 'Run', 'Probe') {
    $boxKind = if ($Action -ceq 'Run') { 'agent' } else { 'probe' }
    if ($Action -ceq 'Run' -and (Invoke-Tool 'docker' @('volume', 'inspect', $workVolume) -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "work volume $workVolume does not exist; run Provision first" }
    if ((Invoke-Tool 'docker' @('volume', 'inspect', "gal-seat-$Seat") -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "seat home gal-seat-$Seat does not exist; the operator logs the seat in first" }
    $lock = "gal-seat-$Seat-lock"
    if ((Invoke-Tool 'docker' @('container', 'inspect', $lock) -AllowFailure).Code -eq 0) { Stop-Seat $ExitRefused "seat $Seat is in use by container $lock (SEAT-013)" }
    $argv = New-ContainerArg $boxKind $workVolume '' $Command
    Assert-ContainerArg $boxKind $argv
    $proxy = Start-Proxy
    $code = $ExitEngine
    try {
        & docker @argv
        $code = $LASTEXITCODE
    } finally {
        $log = @((Invoke-Tool 'docker' @('logs', $proxy) -AllowFailure).Out | Where-Object { $_ -cmatch '^(ALLOW|DENY) ' } | Group-Object | ForEach-Object { "$($_.Name) x$($_.Count)" })
        $null = Invoke-Tool 'docker' @('stop', '--time', '2', $proxy) -AllowFailure
        Write-Line "egress: $(if ($log.Count -gt 0) { $log -join ', ' } else { 'none' })"
    }
    if ($code -eq 125) { Stop-Seat $ExitEngine "docker could not start the container; another one may have taken $lock first" }
    Write-Line "run ended with exit code $code"
    exit $code
}

# What is left acts on this repository.
if ((Invoke-HostGit @('rev-parse', '--git-dir') -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused 'not inside a git repository' }
Assert-Branch
if ($Action -ceq 'Checkpoint') {
    if ((Invoke-Tool 'docker' @('volume', 'inspect', $workVolume) -AllowFailure).Code -ne 0) { Stop-Seat $ExitRefused "work volume $workVolume does not exist; there is nothing to save" }
    Assert-Free $workVolume
    $ref = "refs/gal/checkpoint/$Packet/$RunNumber"
    $kept = Get-CheckpointPath $RunNumber
    $r = Invoke-GitBox $workVolume '' @('sh', '-c', $CheckpointScript, 'checkpoint', '/work', $Branch, $ref) -AllowFailure
    if ($r.Code -ne 0) { Stop-Seat $ExitEngine "the checkpoint exited $($r.Code): $($r.Said)" }
    if ($r.Out[-1] -ceq 'clean') { Write-Line "nothing unfinished in $workVolume"; exit 0 }
    if ($r.Out[-1] -cnotmatch '^[0-9a-f]{40}$') { Stop-Seat $ExitEngine "the checkpoint did not name its commit: $($r.Said)" }
    if (-not (Test-Path -LiteralPath $kept -PathType Leaf)) {
        $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $kept)
        $null = Export-Bundle $workVolume "$kept.part" @("^$($r.Out[-1])^", $ref)
        Move-Item -LiteralPath "$kept.part" -Destination $kept
    }
    Write-Line "checkpoint $ref is $($r.Out[-1])"
    exit 0
}
Assert-Commit

switch -CaseSensitive ($Action) {
    'Provision' {
        $state = New-Clone $workVolume 'work'
        Write-Line "$state $workVolume at $DispatchTip"
        exit 0
    }
    'Import' {
        if (-not $BundlePath -or -not (Test-Path -LiteralPath $BundlePath -PathType Leaf)) { Stop-Seat $ExitRefused '-BundlePath must name a file' }
        Import-Bundle (Resolve-Path -LiteralPath $BundlePath).ProviderPath
        exit 0
    }
    'Return' {
        $tip = (Invoke-GitBox $workVolume '' @('/usr/bin/git', '-C', '/work', 'rev-parse', '--verify', "refs/heads/$Branch^{commit}") -AllowFailure)
        if ($tip.Code -ne 0) { Stop-Seat $ExitRefused "the work volume has no branch '$Branch'; nothing imported" }
        if ($tip.Out[-1] -ceq $DispatchTip) { Write-Line "returned 0 commits; '$Branch' is at $DispatchTip"; exit 0 }
        $path = if ($BundlePath) { $BundlePath } else { Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "gal-$Project-$Packet-$([guid]::NewGuid().ToString('N')).bundle" }
        $path = [System.IO.Path]::GetFullPath($path, (Get-Location).ProviderPath)
        if (Test-Path -LiteralPath $path) { Stop-Seat $ExitRefused "$path exists; refusing to overwrite it" }
        $size = Export-Bundle $workVolume $path @("^$DispatchTip", "refs/heads/$Branch")
        Write-Line "bundle $path ($size bytes)"
        Import-Bundle $path
        exit 0
    }
    'Gate' {
        # The gate must judge the packet with main's own scripts. A packet that
        # rewrote a sealed path would be judged by code it wrote itself, so it
        # is refused before any container starts (harness F2).
        foreach ($sealed in @($GateSealedPaths | Where-Object { $_ })) {
            $d = Invoke-HostGit @('diff', '--quiet', "refs/heads/$MainBranch", $DispatchTip, '--', $sealed) -AllowFailure
            if ($d.Code -ne 0) { Stop-Seat $ExitRefused "the packet rewrote the sealed path '$sealed', which the gate and the loop run; refuse the packet instead of judging it with its own code" }
        }
        $volume = "gal-$Project-gate-$Packet-$($DispatchTip.Substring(0, 8))-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        $null = New-Clone $volume 'gate'
        $argv = New-ContainerArg 'gate' $volume '' $Command
        Assert-ContainerArg 'gate' $argv
        $gateOut = @(& docker @argv 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $gateOut | ForEach-Object { [Console]::Out.WriteLine($_) }
        if ($code -eq 125) { Stop-Seat $ExitEngine 'docker could not start the container' }
        if ($ReceiptOut) {
            $dir = $ReceiptsDir.TrimEnd('/')
            $names = @((Invoke-GitBox $volume '' @('ls', '-1', "/work/$dir") -AllowFailure).Out | Where-Object { $_ -cmatch '^[A-Za-z0-9][A-Za-z0-9._-]*\.json$' })
            $read = { param($n) (Invoke-GitBox $volume '' @('head', '-c', '1000000', "/work/$dir/$n")).Out -join "`n" }
            if ((Copy-GateReceipt $names $read $ReceiptOut) -eq 0) { Stop-Seat $ExitRefused "the gate exited $code and wrote no receipt" }
            if ($code -eq 0) { Assert-ReceiptEcho $gateOut $names $read }
        }
        Write-Line "gate ended with exit code $code"
        exit $code
    }
}
