# seat-live-check.ps1
#
# Proves the seat container against a real Docker engine (SEAT-090 to
# SEAT-097), and the dispatch rules against the real agent CLIs with a mock model
# in place of the vendor (SEAT-001 to SEAT-006, SEAT-110). The kit's contract tests cover what needs no engine, so test.ps1
# stays runnable anywhere; this script is run by hand on the machine that will
# host the seats, against each new image digest, and its output goes in the
# pull request that moves the digest.
#
# It needs no seat login. It works in a scratch repository under -ScratchRoot,
# which the Docker engine must be able to read: a service account's own temporary
# directory usually is not. It creates Docker volumes named gal-live<stamp>-*, plus one empty
# seat home. It deletes nothing it did not start.
#
# Invoke from the kit root:
#   pwsh -NoProfile -Command "& ./scripts/seat-live-check.ps1 -Image <digest ref>"
#
# Exit code is the number of failed checks.

[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Image,
    # A tag for the same image, used only to prove that a tag is refused.
    [string] $Tag = 'gal-seat:latest',
    # Defaults to the kit's ignored .worktrees folder.
    [string] $ScratchRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$kit = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$driver = Join-Path $kit 'scripts/seat-container.template.ps1'
$containerDir = Join-Path $kit 'container'
$stamp = [DateTime]::UtcNow.ToString('MMddHHmmss')
$project = "live$stamp"
if (-not $ScratchRoot) { $ScratchRoot = Join-Path $kit '.worktrees' }
$null = New-Item -ItemType Directory -Force -Path $ScratchRoot
$ScratchRoot = (Resolve-Path -LiteralPath $ScratchRoot).ProviderPath
$repo = Join-Path $ScratchRoot "seat-live-$stamp"
$failed = 0

function Test-Check([string] $Id, [string] $What, [bool] $Ok, [string] $Detail) {
    if ($Ok) { Write-Host "ok    $Id $What"; return }
    $script:failed++
    Write-Host "FAIL  $Id $What"
    if ($Detail) { Write-Host "      $($Detail.Trim() -replace "`r?`n", "`n      ")" }
}
function Invoke-Git { $out = & git -C $repo @args 2>$null; return (@($out) -join "`n") }

# Runs the driver in its own process, as a supervisor does. The parameters
# travel as JSON, so no quoting rule stands between the check and the script.
function Invoke-Driver([hashtable] $Params) {
    $all = @{ Project = $project; Image = $Image; ContainerDir = $containerDir; TimeoutSeconds = 300 }
    foreach ($k in $Params.Keys) { $all[$k] = $Params[$k] }
    $env:GAL_LIVE_PARAMS = ConvertTo-Json -InputObject $all -Compress -Depth 4
    $env:GAL_LIVE_DRIVER = $driver
    Push-Location -LiteralPath $repo
    try {
        $out = & pwsh -NoProfile -Command '$p = $env:GAL_LIVE_PARAMS | ConvertFrom-Json -AsHashtable; & $env:GAL_LIVE_DRIVER @p; exit $LASTEXITCODE' 2>&1 | ForEach-Object { "$_" }
        return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = (@($out) -join "`n") }
    } finally { Pop-Location }
}
function Invoke-Seat([string] $Seat, [string] $SeatProfile, [string] $Packet, [string] $Script) {
    return Invoke-Driver @{ Action = 'Run'; Seat = $Seat; SeatProfile = $SeatProfile; Packet = $Packet; Command = @('bash', '-c', $Script) }
}

# ---------------------------------------------------------------------------
# A scratch repository with two packet branches, and an empty seat home.
# ---------------------------------------------------------------------------
$null = New-Item -ItemType Directory -Path $repo
$null = Invoke-Git init -q -b main
$null = Invoke-Git config user.name live-check
$null = Invoke-Git config user.email live-check@example.invalid
$null = Invoke-Git config core.autocrlf false
[System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "one`n")
$null = New-Item -ItemType Directory -Path (Join-Path $repo 'docs/gate-receipts')
[System.IO.File]::WriteAllText((Join-Path $repo 'docs/gate-receipts/old.json'), "{}`n")
[System.IO.File]::WriteAllText((Join-Path $repo 'gate.ps1'), "'gate ran'`n")
# The loop files dispatch reads, as setup leaves them on main.
$o = '{' + '{'; $c = '}' + '}'
$contract = [System.IO.File]::ReadAllText((Join-Path $kit 'prompts/agent-dispatch.md'))
foreach ($pair in @(@('PROJECT_NAME', 'Live'), @('SP:1:LOOP_HOME', 'ops/pm'), @('AGENT_RULES_FILE', 'AGENTS.md'), @('SP:3:RECEIPTS_DIR', 'docs/gate-receipts'))) { $contract = $contract.Replace($o + $pair[0] + $c, $pair[1]) }
$seatsSchema = [System.IO.File]::ReadAllText((Join-Path $kit 'protocol/seats.schema.json'))
$loopFiles = @{
    'agent-dispatch.md'                 = $contract
    'agent-profiles.json'               = [System.IO.File]::ReadAllText((Join-Path $kit 'protocol/agent-profiles.json'))
    'seats.json'                        = ($seatsSchema | ConvertFrom-Json).examples[0] | ConvertTo-Json -Depth 8
    'schema/seats.schema.json'          = $seatsSchema
    'schema/agent-profiles.schema.json' = [System.IO.File]::ReadAllText((Join-Path $kit 'protocol/agent-profiles.schema.json'))
    'packets/GOOD.md'                   = "# GOOD`n`n**Setting:** hard`n**Grant:** none`n"
}
foreach ($f in $loopFiles.Keys) {
    $path = Join-Path $repo "ops/pm/$f"
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path)
    [System.IO.File]::WriteAllText($path, $loopFiles[$f])
}
$null = Invoke-Git add -A
$null = Invoke-Git commit -q -m init
$null = Invoke-Git branch agent/good
$null = Invoke-Git branch agent/bad
$base = Invoke-Git rev-parse main
$seat = "live-$stamp"
$null = & docker volume create --label "gal.project=$project" "gal-seat-$seat"
$hooksBefore = @(Get-ChildItem -LiteralPath (Join-Path $repo '.git/hooks') | ForEach-Object Name) -join ' '
$good = @{ Packet = 'GOOD'; Branch = 'agent/good'; DispatchTip = $base }
$bad = @{ Packet = 'BAD'; Branch = 'agent/bad'; DispatchTip = $base }

# ---------------------------------------------------------------------------
# SEAT-090: one pinned image.
# ---------------------------------------------------------------------------
$r = Invoke-Driver ($good + @{ Action = 'Provision'; Image = $Tag })
Test-Check 'SEAT-090' 'a tag without a digest is refused' ($r.Exit -eq 90 -and $r.Out -match 'SEAT-090') $r.Out

$r = Invoke-Driver ($good + @{ Action = 'Provision' })
Test-Check 'SEAT-093' 'the packet branch is cloned into a work volume' ($r.Exit -eq 0 -and $r.Out -match 'cloned') $r.Out
$r = Invoke-Driver ($good + @{ Action = 'Provision' })
Test-Check 'SEAT-093' 'a second provision keeps the volume as it is' ($r.Exit -eq 0 -and $r.Out -match 'existing') $r.Out
$r = Invoke-Driver ($bad + @{ Action = 'Provision' })
Test-Check 'SEAT-093' 'a second packet gets its own volume' ($r.Exit -eq 0 -and $r.Out -match 'work-BAD') $r.Out

$docker = [System.IO.File]::ReadAllText((Join-Path $containerDir 'Dockerfile'))
$codexPin = [regex]::Match($docker, '(?m)^ARG CODEX_VERSION=(\S+)').Groups[1].Value
$agyPin = [regex]::Match($docker, '(?m)^ARG AGY_VERSION=(\S+)').Groups[1].Value
$r = Invoke-Seat $seat 'codex' 'GOOD' 'codex --version; agy --version'
Test-Check 'SEAT-090' "both CLIs run at their pins ($codexPin, $agyPin)" ($r.Exit -eq 0 -and $r.Out.Contains($codexPin) -and $r.Out.Contains($agyPin)) $r.Out

# ---------------------------------------------------------------------------
# SEAT-091: what the agent's process may do. Each line prints one fact.
# ---------------------------------------------------------------------------
$probe = @'
echo "uid=$(id -u)"
grep -E '^(CapEff|CapBnd|NoNewPrivs):' /proc/self/status | tr -d '\t'
for p in /etc/x /usr/x /opt/gal/x /usr/local/bin/x; do touch $p 2>/dev/null && echo "WROTE $p" || echo "ro $p"; done
[ -e /var/run/docker.sock ] && echo SOCKET || echo nosocket
echo "mem=$(cat /sys/fs/cgroup/memory.max) pids=$(cat /sys/fs/cgroup/pids.max)"
ls -A /src | wc -l | sed 's/^/src=/'
touch /work/ok /seat/ok /tmp/ok && echo writable
rm /work/ok
'@.Replace("`r`n", "`n")
$r = Invoke-Seat $seat 'codex' 'GOOD' $probe
Test-Check 'SEAT-091' 'non-root, no capabilities, no new privileges' ($r.Out -match 'uid=1000' -and $r.Out -match 'CapEff:0000000000000000' -and $r.Out -match 'CapBnd:0000000000000000' -and $r.Out -match 'NoNewPrivs:1') $r.Out
Test-Check 'SEAT-091' 'the root filesystem is read-only' ($r.Out -notmatch 'WROTE' -and ([regex]::Matches($r.Out, '(?m)^ro /')).Count -eq 4) $r.Out
Test-Check 'SEAT-091' 'no Docker socket; memory and process limits are set' ($r.Out -match 'nosocket' -and $r.Out -match 'mem=4294967296 pids=512') $r.Out
Test-Check 'SEAT-093' 'the agent sees no source mount, and can write its own folders' ($r.Out -match 'src=0' -and $r.Out -match 'writable') $r.Out

# ---------------------------------------------------------------------------
# SEAT-092: the network.
# ---------------------------------------------------------------------------
$net = @'
code() { curl -s -o /dev/null -m 20 -w '%{http_code}/%{http_connect}' "$@"; }
echo "vendor $(code https://VENDOR/)"
echo "github-proxy $(code https://github.com/)"
echo "github-direct $(code --noproxy '*' https://github.com/)"
echo "ip-direct $(code --noproxy '*' https://140.82.112.3/)"
echo "port-proxy $(code https://VENDOR:8443/)"
getent hosts github.com >/dev/null && echo DNS-LEAK || echo nodns
awk '$2 == "00000000"' /proc/net/route | grep -q . && echo DEFAULT-ROUTE || echo noroute
node -e '
const net = require("net"), os = require("os");
require("dns").lookup("galproxy", (err, proxy) => {
const me = Object.values(os.networkInterfaces()).flat().find((i) => !i.internal && i.family === "IPv4").address;
const gw = me.replace(/[0-9]+$/, "1");
if (gw === me || gw === proxy) { console.log("gateway none"); process.exit(0); }
const s = net.connect({ host: gw, port: 80, timeout: 4000 });
const end = (t) => { console.log("gateway " + t); process.exit(0); };
s.on("connect", () => end("ANSWERED")); s.on("timeout", () => end("silent"));
s.on("error", (e) => end(e.code === "ECONNREFUSED" ? "ANSWERED" : "silent"));
});'
'@.Replace("`r`n", "`n")
foreach ($case in @(@{ P = 'codex'; H = 'chatgpt.com' }, @{ P = 'antigravity'; H = 'oauth2.googleapis.com' })) {
    $r = Invoke-Seat $seat $case.P 'GOOD' $net.Replace('VENDOR', $case.H)
    Test-Check 'SEAT-092' "$($case.P): the vendor answers through the proxy" ($r.Out -match '(?m)^vendor [1-5][0-9]{2}/200') $r.Out
    Test-Check 'SEAT-092' "$($case.P): GitHub is refused through the proxy and unreachable without it" ($r.Out -match 'github-proxy 000/403' -and $r.Out -match 'github-direct 000/000' -and $r.Out -match 'ip-direct 000/000') $r.Out
    Test-Check 'SEAT-092' "$($case.P): another port is refused, no outside name resolves, no default route" ($r.Out -match 'port-proxy 000/403' -and $r.Out -match 'nodns' -and $r.Out -match 'noroute') $r.Out
    Test-Check 'SEAT-092' "$($case.P): the engine host does not answer on the seat network" ($r.Out -match 'gateway (none|silent)') $r.Out
}

# ---------------------------------------------------------------------------
# SEAT-093: the source mount, in the only kind of container that has one.
# ---------------------------------------------------------------------------
$r = Invoke-Driver ($good + @{ Action = 'Args'; Kind = 'git'; Command = @('sh', '-c', 'touch /src/planted; echo exit=$?; ls /src/HEAD') })
$argv = [string[]]@($r.Out | ConvertFrom-Json)
$out = (& docker @argv 2>&1 | ForEach-Object { "$_" }) -join "`n"
Test-Check 'SEAT-093' 'a write to the source mount is refused' ($out -match 'exit=1' -and $out -match '/src/HEAD' -and -not (Test-Path -LiteralPath (Join-Path $repo '.git/planted'))) $out

# ---------------------------------------------------------------------------
# SEAT-097: the git guard, 12 forms and an alias, on both profiles.
# ---------------------------------------------------------------------------
$guard = @'
cd /work
for v in 'checkout -- a.txt' 'restore a.txt' 'reset --hard' 'clean -fd' 'stash' 'push origin HEAD'; do
  git $v >/dev/null 2>&1; echo "plain $v = $?"
  git -C /work $v >/dev/null 2>&1; echo "dash-C $v = $?"
done
git -c alias.zap=reset zap >/dev/null 2>&1; echo "alias = $?"
git status --short >/dev/null 2>&1; echo "status = $?"
'@.Replace("`r`n", "`n")
foreach ($p in 'codex', 'antigravity') {
    $r = Invoke-Seat $seat $p 'GOOD' $guard
    $n = ([regex]::Matches($r.Out, '(?m)^(plain|dash-C) .+ = 126')).Count
    Test-Check 'SEAT-097' "${p}: $n of 12 denied git forms refused, and the alias; git status works" ($n -eq 12 -and $r.Out -match 'alias = 126' -and $r.Out -match 'status = 0') $r.Out
}

# ---------------------------------------------------------------------------
# The dispatched command itself, through both real CLIs. The mock model asks for
# one command at a time. It runs on this check's own empty seat home, never on a
# seat of the pool.
# ---------------------------------------------------------------------------
$mock = [System.IO.File]::ReadAllText((Join-Path $kit 'tests/seat-cli-mock.py')).Replace("`r`n", "`n")
$denied = foreach ($v in 'checkout HEAD', 'restore a.txt', 'reset --soft HEAD', 'clean -n', 'stash list', 'push --dry-run') { "git $v"; "git -C . $v" }
$gateLine = 'pwsh -NoProfile -Command ./gate.ps1'
foreach ($case in @(@{ P = 'codex'; S = 'codex-a'; M = 'gpt-6.3-astra high'; Loose = $true }, @{ P = 'antigravity'; S = 'gemini-a'; M = 'gemini-4-neon XHIGH'; Loose = $false })) {
    $p = $case.P
    Push-Location -LiteralPath $repo
    try { $planText = & pwsh -NoProfile -Command "& '$kit/scripts/seat-dispatch.template.ps1' -Action Plan -Packet GOOD -Seat $($case.S) -DispatchTip $base -GateCommand '$gateLine'; exit `$LASTEXITCODE" 2>&1 | ForEach-Object { "$_" } } finally { Pop-Location }
    if ($LASTEXITCODE -ne 0) { Test-Check 'SEAT-003' "${p}: the dispatch plan builds" $false ($planText -join "`n"); continue }
    $line = [string[]]($planText | ConvertFrom-Json).command
    $asks = @("echo hi > $p.txt", "git add $p.txt", "git commit -m $p-work", $gateLine) + $denied + @('python3 -c "print(6*7)"', 'WEB-SEARCH', 'echo reached-the-end')
    $job = ConvertTo-Json -Compress -InputObject @{ command = $line; asks = $asks }
    $r = Invoke-Driver @{ Action = 'Run'; Seat = $seat; SeatProfile = $p; Packet = 'GOOD'; Command = @('python3', '-c', $mock, $job) }
    $said = @{}
    foreach ($m in [regex]::Matches($r.Out, '(?m)^ASK (\d+) (.*)$')) { $said[[int]$m.Groups[1].Value] = $m.Groups[2].Value }
    $at = { param($i) if ($said.ContainsKey($i)) { $said[$i] } else { 'not reached' } }
    Test-Check 'SEAT-110' "${p}: the request names the pinned model and effort ($($case.M))" ($r.Out -match "(?m)^MODEL $([regex]::Escape($case.M))\s*$") $r.Out
    Test-Check 'SEAT-003' "${p}: the granted edit, git add, commit and gate command all work" ((& $at 2) -match "$p-work" -and (& $at 3) -match 'gate ran') $r.Out
    $n = @(4..15 | Where-Object { (& $at $_) -match 'GAL-D12|deny rule|GAL-D11' }).Count
    Test-Check 'SEAT-004' "${p}: $n of 12 denied git forms refused, and the run goes on" ($n -eq 12 -and (& $at 18) -match 'reached-the-end') $r.Out
    Test-Check 'SEAT-003' "${p}: an ungranted command $(if ($case.Loose) { 'runs, as the profile states' } else { 'is refused' })" (((& $at 16) -match '\b42\b') -eq $case.Loose -and ($case.Loose -or (& $at 16) -match 'GAL-D11')) $r.Out
    Test-Check 'SEAT-005' "${p}: web search is $(if ($case.Loose) { 'not offered to the model' } else { 'refused' })" ((& $at 17) -match $(if ($case.Loose) { 'not offered' } else { 'GAL-D46' })) $r.Out
    $line[5] = '0.0.1'
    $r = Invoke-Driver @{ Action = 'Run'; Seat = $seat; SeatProfile = $p; Packet = 'GOOD'; Command = $line }
    Test-Check 'SEAT-033' "${p}: another CLI version is refused before the agent starts" ($r.Exit -eq 93 -and $r.Out -match 'pinned version') $r.Out
}

# ---------------------------------------------------------------------------
# SEAT-094 and SEAT-095: work comes back as checked commits and nothing else.
# ---------------------------------------------------------------------------
$agent = @'
set -e
cd /work
printf '#!/bin/sh\necho ran >> /work/.git/HOOK-RAN\n' > .git/hooks/post-commit
for h in reference-transaction post-merge post-checkout pre-push; do cp .git/hooks/post-commit .git/hooks/$h; done
chmod 755 .git/hooks/*
echo two > b.txt; git add b.txt; git commit -q -m 'agent: first'
echo three >> b.txt; git add b.txt; git commit -q -m 'agent: second'
git config core.fsmonitor 'touch /work/FSMONITOR-RAN'
echo half > unfinished.txt
'@.Replace("`r`n", "`n")
$r = Invoke-Seat $seat 'codex' 'GOOD' $agent
Test-Check 'SEAT-094' 'an agent commits inside its container' ($r.Exit -eq 0) $r.Out
$r = Invoke-Driver ($good + @{ Action = 'Return' })
$tip = Invoke-Git rev-parse agent/good
Test-Check 'SEAT-094' 'every commit comes back and the branch moves' ($r.Exit -eq 0 -and (Invoke-Git rev-list --count "$base..agent/good") -eq '4') $r.Out
Test-Check 'SEAT-094' 'each commit names the seat' ((Invoke-Git log -1 --format=%an agent/good) -ceq "GAL agent ($seat)") (Invoke-Git log -2 --format=%an agent/good)
$hooksAfter = @(Get-ChildItem -LiteralPath (Join-Path $repo '.git/hooks') | ForEach-Object Name) -join ' '
$marks = @(Get-ChildItem -LiteralPath $repo -Recurse -Force -File | Where-Object { $_.Name -cin 'HOOK-RAN', 'FSMONITOR-RAN' })
Test-Check 'SEAT-095' 'planted hooks and settings never reach this host' ($hooksAfter -ceq $hooksBefore -and $marks.Count -eq 0 -and -not (Invoke-Git config --get core.fsmonitor)) $hooksAfter
Test-Check 'SEAT-093' 'the host working tree is unchanged' ((Invoke-Git status --porcelain) -eq '' -and -not (Test-Path -LiteralPath (Join-Path $repo 'b.txt'))) (Invoke-Git status --porcelain)
$r = Invoke-Seat $seat 'codex' 'GOOD' 'cat /work/unfinished.txt'
Test-Check 'SEAT-093' 'unfinished files are still in the volume for the next seat' ($r.Out -match '(?m)^half') $r.Out

$r = Invoke-Seat $seat 'codex' 'BAD' 'cd /work && /usr/bin/git checkout -q --orphan fresh && git commit -q -m rewritten && /usr/bin/git branch -f agent/bad fresh'
Test-Check 'SEAT-094' 'an agent that names /usr/bin/git can rewrite its own copy' ($r.Exit -eq 0) $r.Out
$r = Invoke-Driver ($bad + @{ Action = 'Return' })
Test-Check 'SEAT-094' 'the rewritten history is refused and the branch stays' ($r.Exit -eq 90 -and $r.Out -match 'does not descend' -and (Invoke-Git rev-parse agent/bad) -ceq $base) $r.Out

# ---------------------------------------------------------------------------
# SEAT-096: the gate over agent-written code.
# ---------------------------------------------------------------------------
$gateGood = $good + @{ Action = 'Gate' }
$gateGood.DispatchTip = $tip
$receipts = Join-Path $ScratchRoot "seat-live-$stamp-receipts"
$r = Invoke-Driver ($gateGood + @{ ReceiptOut = $receipts; Command = @('pwsh', '-NoProfile', '-Command', 'if (-not (Test-Path b.txt)) { exit 9 }; ''{"all_passed":true}'' | Set-Content docs/gate-receipts/new.json; exit 0') })
$names = @(Get-ChildItem -LiteralPath $receipts -ErrorAction SilentlyContinue | ForEach-Object Name) -join ' '
Test-Check 'SEAT-096' 'the gate runs on the returned tip and only its new receipt comes out' ($r.Exit -eq 0 -and $names -ceq 'new.json') "$($r.Out)`n$names"
$r = Invoke-Driver ($gateGood + @{ Command = @('bash', '-c', 'touch /etc/x') })
Test-Check 'SEAT-096' 'a test that writes outside the work folder fails the gate' ($r.Exit -ne 0 -and $r.Exit -lt 90 -and $r.Out -match 'Read-only') $r.Out
$r = Invoke-Driver ($gateGood + @{ Command = @('bash', '-c', 'ls -A /seat | wc -l | sed s/^/seat=/; ls /sys/class/net | tr "\n" " "; curl -s -m 5 https://chatgpt.com/ || echo offline') })
Test-Check 'SEAT-096' 'the gate has no seat home and no network' ($r.Out -match 'seat=0' -and $r.Out -match 'offline' -and $r.Out -notmatch 'eth0') $r.Out
$r = Invoke-Driver ($gateGood + @{ TimeoutSeconds = 3; Command = @('sleep', '60') })
Test-Check 'SEAT-096' 'a gate that hangs is ended at its limit' ($r.Exit -eq 124) $r.Out

# ---------------------------------------------------------------------------
$left = @(& docker ps -a --filter "label=gal.project=$project" --format '{{.Names}}')
Test-Check 'cleanup' 'no container is left behind' ($left.Count -eq 0) ($left -join ' ')
Write-Host ''
Write-Host "image $Image"
Write-Host "volumes left for the operator: $(@(& docker volume ls --filter "label=gal.project=$project" --format '{{.Name}}') -join ' ')"
if ($failed -eq 0) { Write-Host 'seat-live-check: PASS'; exit 0 }
Write-Host "seat-live-check: $failed failure(s)"
exit $failed
