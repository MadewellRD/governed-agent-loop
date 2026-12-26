# The seat container's contract, as far as it holds without a Docker engine
# (SEAT-090 to SEAT-097): the arguments every container starts with, and the
# import of a returned bundle into a scratch repository. The live half is
# scripts/seat-live-check.ps1.

BeforeDiscovery {
  # Each case takes one setting away from good agent arguments, or adds one that
  # must never be there. Every one must be refused.
  $removals = @(
    @{ Label = '--rm'; Name = '--rm'; Flag = $true }
    @{ Label = '--init'; Name = '--init'; Flag = $true }
    @{ Label = '--read-only'; Name = '--read-only'; Flag = $true }
    @{ Label = '--pull never'; Name = '--pull'; Flag = $false }
    @{ Label = '--cap-drop ALL'; Name = '--cap-drop'; Flag = $false }
    @{ Label = 'no-new-privileges'; Name = '--security-opt'; Flag = $false }
    @{ Label = '--user'; Name = '--user'; Flag = $false }
    @{ Label = '--memory'; Name = '--memory'; Flag = $false }
    @{ Label = '--memory-swap'; Name = '--memory-swap'; Flag = $false }
    @{ Label = '--pids-limit'; Name = '--pids-limit'; Flag = $false }
    @{ Label = '--cpus'; Name = '--cpus'; Flag = $false }
    @{ Label = '--tmpfs'; Name = '--tmpfs'; Flag = $false }
    @{ Label = '--network'; Name = '--network'; Flag = $false }
  )
  $additions = @(
    @{ Label = 'the Docker socket'; Extra = @('--mount', 'type=bind,src=/var/run/docker.sock,dst=/var/run/docker.sock') }
    @{ Label = 'the Docker socket through -v'; Extra = @('-v', '/var/run/docker.sock:/var/run/docker.sock') }
    @{ Label = 'another seat''s home'; Extra = @('--mount', 'type=volume,src=gal-seat-codex-b,dst=/other') }
    @{ Label = 'a Windows folder'; Extra = @('--mount', 'type=bind,src=D:\dev\project,dst=/host') }
    @{ Label = 'the source repository'; Extra = @('--mount', 'type=bind,src=D:/dev/project/.git,dst=/src,readonly') }
    @{ Label = '--privileged'; Extra = @('--privileged') }
    @{ Label = 'a capability'; Extra = @('--cap-add', 'NET_ADMIN') }
    @{ Label = 'a second network'; Extra = @('--network', 'bridge') }
    @{ Label = 'root'; Extra = @('--user', '0:0') }
    @{ Label = 'an unconfined seccomp profile'; Extra = @('--security-opt', 'seccomp=unconfined') }
    @{ Label = 'the host process table'; Extra = @('--pid=host') }
    @{ Label = '--detach'; Extra = @('--detach') }
  )
}

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $driver = Join-Path $root 'scripts/seat-container.template.ps1'
  $containerDir = Join-Path $root 'container'
  $digest = 'gal-seat@sha256:' + ('0123456789abcdef' * 4)

  # Runs the driver in its own process, because it ends with exit. Parameters
  # travel as JSON so no quoting rule stands between the test and the script.
  function Invoke-Driver([hashtable] $Params, [string] $In = $root) {
    $env:GAL_TEST_PARAMS = ConvertTo-Json -InputObject (@{ ContainerDir = $containerDir; Project = 'demo' } + $Params) -Compress -Depth 4
    $env:GAL_TEST_DRIVER = $driver
    Push-Location -LiteralPath $In
    try {
      $out = & pwsh -NoProfile -Command '$p = $env:GAL_TEST_PARAMS | ConvertFrom-Json -AsHashtable; & $env:GAL_TEST_DRIVER @p; exit $LASTEXITCODE' 2>&1 | ForEach-Object { "$_" }
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = (@($out) -join "`n") }
    } finally {
      Pop-Location
      Remove-Item Env:GAL_TEST_PARAMS, Env:GAL_TEST_DRIVER
    }
  }

  function Get-DriverArg([string] $Kind, [string] $SeatProfile = 'codex') {
    $r = Invoke-Driver @{ Action = 'Args'; Kind = $Kind; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; SeatProfile = $SeatProfile; Command = @('tool', 'an argument') }
    if ($r.Exit -ne 0) { throw $r.Out }
    return , [string[]]@($r.Out | ConvertFrom-Json)
  }

  function Test-DriverArg([string] $Kind, [string[]] $Argv) {
    $path = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).json"
    [System.IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $Argv))
    return Invoke-Driver @{ Action = 'Check'; Kind = $Kind; Seat = 'codex-a'; ArgsPath = $path }
  }
}

Describe 'Seat container arguments (GAL-D53)' {

  BeforeAll { $agent = Get-DriverArg 'agent' }

  It 'gives the agent exactly the settings of the dispatch fixture (SEAT-091, SEAT-092)' {
    $i = [Array]::IndexOf($agent, $digest)
    $i | Should -BeGreaterThan 0
    $head = ($agent[0..($i - 1)] -join ' ') -replace 'gal-seat-codex-a-lock', 'NAME' -replace 'gal-demo-codex-[0-9a-f]{8}-net', 'NET'
    $head | Should -BeExactly ('run --rm --init --read-only --name NAME --label gal.project=demo --label gal.kind=agent --label gal.packet=PKT-001 ' +
      '--pull never --cap-drop ALL --security-opt no-new-privileges --user 1000:1000 --memory 4g --memory-swap 4g --pids-limit 512 --cpus 4 ' +
      '--tmpfs /tmp:rw,nosuid,nodev,size=4g --network NET --mount type=volume,src=gal-demo-work-PKT-001,dst=/work --mount type=volume,src=gal-seat-codex-a,dst=/seat ' +
      '--workdir /work --env HOME=/seat --env CODEX_HOME=/seat --env GIT_AUTHOR_NAME=GAL agent (codex-a) --env GIT_COMMITTER_NAME=GAL agent (codex-a) ' +
      '--env GIT_AUTHOR_EMAIL=agent@gal.invalid --env GIT_COMMITTER_EMAIL=agent@gal.invalid ' +
      '--env HTTPS_PROXY=http://galproxy:3128 --env https_proxy=http://galproxy:3128 --env HTTP_PROXY=http://galproxy:3128 --env http_proxy=http://galproxy:3128 ' +
      '--env NO_PROXY=127.0.0.1,localhost --env no_proxy=127.0.0.1,localhost --env GAL_ROLE=agent --env GAL_PACKET=PKT-001')
    $agent[($i + 1)..($agent.Count - 1)] -join '|' | Should -BeExactly 'timeout|--kill-after=30|14400|tool|an argument'
  }

  It 'tells the gate an agent runs its plan unit, and never this host''s own role (GAL-D44)' {
    $ask = @{ Action = 'Args'; Kind = 'agent'; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; Command = @('tool'); Unit = 'PILOT-2'; UnitCloses = 'true' }
    $env:GAL_ROLE = 'supervisor'; $env:GAL_AGENT_RUNS = '[]'; $env:GAL_UNIT = 'OTHER-1'
    try {
      $with = Invoke-Driver $ask
      $probe = [string[]](Get-DriverArg 'probe')
    } finally { Remove-Item Env:GAL_ROLE, Env:GAL_AGENT_RUNS, Env:GAL_UNIT }
    $with.Exit | Should -Be 0 -Because $with.Out
    @($with.Out | ConvertFrom-Json | Where-Object { $_ -clike 'GAL_*' }) -join ' ' | Should -BeExactly 'GAL_ROLE=agent GAL_PACKET=PKT-001 GAL_UNIT=PILOT-2 GAL_UNIT_CLOSES=true'
    @($probe | Where-Object { $_ -clike 'GAL_*' }).Count | Should -Be 0 -Because 'a probe runs no gate'
  }

  It 'refuses the plan unit <Unit> with closes <Closes> (GAL-D44, negative control)' -ForEach @(
    @{ Unit = 'PILOT-2'; Closes = '' }
    @{ Unit = ''; Closes = 'true' }
    @{ Unit = 'A=B'; Closes = 'true' }
    @{ Unit = 'PILOT-2'; Closes = 'yes' }
  ) {
    $r = Invoke-Driver @{ Action = 'Args'; Kind = 'agent'; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; Command = @('tool'); Unit = $Unit; UnitCloses = $Closes }
    $r.Exit | Should -Be 90 -Because $r.Out
    $r.Out | Should -Match 'GAL-D44'
  }

  It 'names every container on a seat home after the seat, so one runs at a time (SEAT-013)' {
    $probe = Get-DriverArg 'probe'
    foreach ($argv in $agent, $probe) {
      $argv[[Array]::IndexOf($argv, '--name') + 1] | Should -BeExactly 'gal-seat-codex-a-lock'
    }
    foreach ($k in 'agent', 'probe') {
      $argv = [string[]]$(if ($k -ceq 'agent') { $agent } else { $probe })
      $argv = [string[]]$argv.Clone()
      $argv[[Array]::IndexOf($argv, '--name') + 1] = 'gal-seat-codex-a-other'
      $r = Test-DriverArg $k $argv
      $r.Exit | Should -Be 90
      $r.Out | Should -Match 'SEAT-013'
    }
  }

  It 'gives a probe the seat home and no work volume' {
    $probe = Get-DriverArg 'probe'
    @($probe | Where-Object { $_ -clike 'type=*' }) -join '|' | Should -BeExactly 'type=volume,src=gal-seat-codex-a,dst=/seat'
    (Test-DriverArg 'probe' $probe).Exit | Should -Be 0
    $more = [string[]]@(@('run', '--mount', 'type=volume,src=gal-demo-work-PKT-001,dst=/work') + $probe[1..($probe.Count - 1)])
    (Test-DriverArg 'probe' $more).Exit | Should -Be 90
  }

  It 'passes its own check (control for the refusals below)' {
    $r = Test-DriverArg 'agent' $agent
    $r.Exit | Should -Be 0 -Because $r.Out
  }

  It 'refuses the agent when <Label> is taken away (negative control)' -ForEach $removals {
    $i = [Array]::IndexOf($agent, $Name)
    $i | Should -BeGreaterThan 0
    $skip = if ($Flag) { 1 } else { 2 }
    $cut = [string[]]@($agent[0..($i - 1)] + $agent[($i + $skip)..($agent.Count - 1)])
    $r = Test-DriverArg 'agent' $cut
    $r.Exit | Should -Be 90
    $r.Out | Should -Match ([regex]::Escape($Name))
  }

  It 'refuses the agent when given <Label> (negative control)' -ForEach $additions {
    $more = [string[]]@(@('run') + $Extra + $agent[1..($agent.Count - 1)])
    (Test-DriverArg 'agent' $more).Exit | Should -Be 90
  }

  It 'gives the gate and the git container no network and no seat home (SEAT-094, SEAT-096)' {
    foreach ($kind in 'gate', 'git') {
      $a = Get-DriverArg $kind
      $a[[Array]::IndexOf($a, '--network') + 1] | Should -BeExactly 'none'
      $a -join ' ' | Should -Not -Match 'gal-seat-'
      (Test-DriverArg $kind $a).Exit | Should -Be 0
      $withHome = [string[]]@(@('run', '--mount', 'type=volume,src=gal-seat-codex-a,dst=/seat') + $a[1..($a.Count - 1)])
      (Test-DriverArg $kind $withHome).Exit | Should -Be 90
    }
  }

  It 'hands the review records to the gate, and to nothing else (GAL-D51)' {
    $one = Join-Path $TestDrive 'one.review.json'; $two = Join-Path $TestDrive 'two.review.json'
    [System.IO.File]::WriteAllText($one, "{`n  `"tip`": `"abc`",`n  `"reviewed_at`": `"2026-12-24T05:00:00Z`",`n  `"reason`": `"caf$([char]0x00E9)`"`n}`n")
    [System.IO.File]::WriteAllText($two, '{"tip":"def"}')
    $ask = @{ Action = 'Args'; Kind = 'gate'; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; Command = @('tool'); Review = @($one, $two) }
    $r = Invoke-Driver $ask
    $r.Exit | Should -Be 0 -Because $r.Out
    $given = @(@($r.Out | ConvertFrom-Json) | Where-Object { $_ -clike 'GAL_REVIEWS=*' })
    $given.Count | Should -Be 1
    $given[0] | Should -BeExactly 'GAL_REVIEWS=[{"tip":"abc","reviewed_at":"2026-12-24T05:00:00Z","reason":"caf\u00E9"},{"tip":"def"}]'
    $ask.Kind = 'agent'; $ask.SeatProfile = 'codex'
    $r = Invoke-Driver $ask
    $r.Exit | Should -Be 0 -Because $r.Out
    $r.Out | Should -Not -Match 'GAL_REVIEWS'
  }

  It 'refuses a review that is <Label> (negative control)' -ForEach @(
    @{ Label = 'missing'; Text = $null; Why = 'names no file' }
    @{ Label = 'not JSON'; Text = '{'; Why = 'is not JSON' }
    @{ Label = 'a list'; Text = '[]'; Why = 'is not a JSON object' }
    @{ Label = 'too long for a command line'; Text = "{`"reason`":`"$('x' * 16000)`"}"; Why = 'the limit is 16000' }
  ) {
    $file = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).review.json"
    if ($null -ne $Text) { [System.IO.File]::WriteAllText($file, $Text) }
    $r = Invoke-Driver @{ Action = 'Args'; Kind = 'gate'; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; Command = @('tool'); Review = @($file) }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match $Why
  }

  It 'mounts the repository read-only, and only for git (SEAT-093)' {
    $git = Get-DriverArg 'git'
    @($git | Where-Object { $_ -cmatch '^type=bind,.+\.git,dst=/src,readonly$' }).Count | Should -Be 1
    @($git | Where-Object { $_ -cmatch '^type=bind' }).Count | Should -Be 1
    foreach ($kind in 'agent', 'gate', 'proxy') { @((Get-DriverArg $kind) | Where-Object { $_ -cmatch '^type=bind' }).Count | Should -Be 0 }
    $writable = [string[]]@($git | ForEach-Object { $_ -creplace ',readonly$', '' })
    (Test-DriverArg 'git' $writable).Exit | Should -Be 90
  }

  It 'starts the proxy with exactly the hosts egress.json names for <_> (SEAT-092)' -ForEach @('codex', 'antigravity') {
    $egress = [System.IO.File]::ReadAllText((Join-Path $containerDir 'egress.json')) | ConvertFrom-Json
    $want = @($egress.profiles.$_)
    $want.Count | Should -BeGreaterThan 0
    $want -join ' ' | Should -Not -Match 'github'
    $a = Get-DriverArg 'proxy' $_
    $i = [Array]::IndexOf($a, '/opt/gal/proxy.js')
    $a[($i + 1)..($a.Count - 1)] -join ' ' | Should -BeExactly ($want -join ' ')
    (Test-DriverArg 'proxy' $a).Exit | Should -Be 0
  }

  It 'refuses an image that is not pinned: <_> (SEAT-090, negative control)' -ForEach @('gal-seat:latest', 'gal-seat', 'gal-seat@sha256:abc') {
    $r = Invoke-Driver @{ Action = 'Args'; Kind = 'agent'; Image = $_; Packet = 'PKT-001'; Seat = 'codex-a'; Command = @('tool') }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'SEAT-090'
  }

  It 'refuses a seat or packet name that could reach outside its place (negative control)' {
    foreach ($bad in 'codex-a,dst=/x', '../a', 'a b', '') {
      (Invoke-Driver @{ Action = 'Args'; Kind = 'agent'; Image = $digest; Packet = 'PKT-001'; Seat = $bad; Command = @('tool') }).Exit | Should -Be 90
      (Invoke-Driver @{ Action = 'Args'; Kind = 'agent'; Image = $digest; Packet = $bad; Seat = 'codex-a'; Command = @('tool') }).Exit | Should -Be 90
    }
  }
}

Describe 'Seat image pins (SEAT-090)' {

  BeforeAll { $dockerfile = [System.IO.File]::ReadAllText((Join-Path $containerDir 'Dockerfile')) }

  It 'pins the base image by digest and both CLIs by version' {
    @([regex]::Matches($dockerfile, '(?m)^FROM ')).Count | Should -Be 1
    $dockerfile | Should -Match '(?m)^FROM \S+@sha256:[0-9a-f]{64}\r?$'
    $dockerfile | Should -Match '(?m)^ARG CODEX_VERSION=[0-9]+\.[0-9]+\.[0-9]+\r?$'
    $dockerfile | Should -Match '(?m)^ARG AGY_VERSION=[0-9]+\.[0-9]+\.[0-9]+\r?$'
    $dockerfile | Should -Match '(?m)^ARG AGY_SHA512=[0-9a-f]{128}\r?$'
  }

  It 'holds no Claude Code, and turns self-update off for both CLIs' {
    $dockerfile | Should -Not -Match 'claude'
    $dockerfile | Should -Match 'AGY_CLI_DISABLE_AUTO_UPDATE=true'
    $dockerfile | Should -Match 'check_for_update_on_startup = false'
  }
}

Describe 'Import of a returned bundle (SEAT-094)' {

  BeforeAll {
    $env:GIT_AUTHOR_NAME = $env:GIT_COMMITTER_NAME = 'Kit Test'
    $env:GIT_AUTHOR_EMAIL = $env:GIT_COMMITTER_EMAIL = 'kit-test@example.invalid'

    # A host repository on main with a packet branch, and the agent's clone.
    function New-Pair {
      $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
      $repo = Join-Path $TestDrive "host-$id"
      $work = Join-Path $TestDrive "work-$id"
      & git init -q -b main $repo 2>$null
      [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "one`n")
      & git -C $repo add -A 2>$null
      & git -C $repo commit -q -m initial 2>$null
      & git -C $repo branch agent/PKT-001 2>$null
      & git clone -q --single-branch -b agent/PKT-001 $repo $work 2>$null
      return [pscustomobject]@{ Repo = $repo; Work = $work; Base = (& git -C $repo rev-parse main); Bundle = (Join-Path $TestDrive "$id.bundle") }
    }
    function Add-Work($Pair, [string] $Text) {
      [System.IO.File]::WriteAllText((Join-Path $Pair.Work 'b.txt'), $Text)
      & git -C $Pair.Work add -A 2>$null
      & git -C $Pair.Work commit -q -m "agent: $Text" 2>$null
    }
    function Save-Bundle($Pair) {
      & git -C $Pair.Work bundle create -q $Pair.Bundle "^$($Pair.Base)" refs/heads/agent/PKT-001 2>$null
    }
    function Import-Pair($Pair) {
      return Invoke-Driver @{ Action = 'Import'; Packet = 'PKT-001'; Branch = 'agent/PKT-001'; DispatchTip = $Pair.Base; BundlePath = $Pair.Bundle } $Pair.Repo
    }
    function Get-Tip($Pair) { return (& git -C $Pair.Repo rev-parse agent/PKT-001) }
  }

  AfterAll {
    # Removed, not set to nothing: an empty name makes every later commit fail.
    Remove-Item Env:GIT_AUTHOR_NAME, Env:GIT_COMMITTER_NAME, Env:GIT_AUTHOR_EMAIL, Env:GIT_COMMITTER_EMAIL
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
  }

  It 'moves the branch to the returned tip, and touches nothing else' {
    $p = New-Pair
    Add-Work $p 'two'; Add-Work $p 'three'; Save-Bundle $p
    $r = Import-Pair $p
    $r.Exit | Should -Be 0 -Because $r.Out
    $r.Out | Should -Match 'returned 2 commit'
    Get-Tip $p | Should -BeExactly (& git -C $p.Work rev-parse HEAD)
    & git -C $p.Repo rev-parse main | Should -BeExactly $p.Base
    & git -C $p.Repo status --porcelain | Should -BeNullOrEmpty
  }

  It 'refuses a corrupt bundle and leaves the branch (negative control)' {
    $p = New-Pair
    Add-Work $p 'two'; Save-Bundle $p
    $bytes = [System.IO.File]::ReadAllBytes($p.Bundle)
    $at = $bytes.Length - 40
    $bytes[$at] = $bytes[$at] -bxor 0xFF
    [System.IO.File]::WriteAllBytes($p.Bundle, $bytes)
    (Import-Pair $p).Exit | Should -Be 90
    Get-Tip $p | Should -BeExactly $p.Base
  }

  It 'refuses a file that is not a bundle and leaves the branch (negative control)' {
    $p = New-Pair
    [System.IO.File]::WriteAllText($p.Bundle, 'not a bundle')
    (Import-Pair $p).Exit | Should -Be 90
    Get-Tip $p | Should -BeExactly $p.Base
  }

  It 'refuses a rewritten history and leaves the branch (negative control)' {
    $p = New-Pair
    & git -C $p.Work commit -q --amend -m 'rewritten root' 2>$null
    Add-Work $p 'two'; Save-Bundle $p
    $r = Import-Pair $p
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'does not descend'
    Get-Tip $p | Should -BeExactly $p.Base
  }

  It 'refuses a bundle that carries another ref (negative control)' {
    $p = New-Pair
    Add-Work $p 'two'
    & git -C $p.Work branch main 2>$null
    & git -C $p.Work bundle create -q $p.Bundle "^$($p.Base)" refs/heads/agent/PKT-001 refs/heads/main 2>$null
    (Import-Pair $p).Exit | Should -Be 90
    Get-Tip $p | Should -BeExactly $p.Base
    & git -C $p.Repo rev-parse main | Should -BeExactly $p.Base
  }

  It 'refuses when the branch moved after dispatch, or is checked out here (negative control)' {
    $p = New-Pair
    Add-Work $p 'two'; Save-Bundle $p
    $tree = Join-Path $TestDrive "tree-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    & git -C $p.Repo worktree add -q $tree agent/PKT-001 2>$null
    (Import-Pair $p).Out | Should -Match 'checked out in a worktree'
    & git -C $tree commit -q --allow-empty -m 'supervisor' 2>$null
    $moved = Get-Tip $p
    $r = Import-Pair $p
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'not at -DispatchTip'
    Get-Tip $p | Should -BeExactly $moved
  }
}

Describe 'The receipt of a gate leaves its volume (SEAT-096)' {

  BeforeAll {
    # The real functions, in a script of their own: the action itself needs docker.
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($driver, [ref]$null, [ref]$null)
    $take = 'Write-Line', 'Stop-Seat', 'Invoke-Tool', 'Invoke-HostGit', 'Copy-GateReceipt'
    $found = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -cin $take }, $true))
    $found.Count | Should -Be $take.Count
    $script:copier = Join-Path $TestDrive 'copy-receipt.ps1'
    [System.IO.File]::WriteAllText($copier, (@(
          'param([string] $DispatchTip, [string] $From, [string] $OutDir)'
          '$ErrorActionPreference = "Stop"; Set-StrictMode -Version Latest'
          '$ExitRefused = 90; $ExitEngine = 91; $MainBranch = "main"; $ReceiptsDir = "docs/gate-receipts"'
          @($found | ForEach-Object { $_.Extent.Text })
          '$read = { param($n) ([System.IO.File]::ReadAllText((Join-Path $From $n)) -split "`n") -join "`n" }'
          '$n = Copy-GateReceipt @(Get-ChildItem -LiteralPath $From -File | ForEach-Object Name | Sort-Object) $read $OutDir'
          '"copied=$n"; exit 0'
        ) -join "`n"))

    # main holds one receipt. The packet branch adds the agent's receipt and record.
    function New-Gated {
      $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
      $repo = Join-Path $TestDrive "gated-$id"
      $dir = Join-Path $repo 'docs/gate-receipts'
      $vol = Join-Path $TestDrive "vol-$id"
      & git init -q -b main $repo 2>$null
      $null = New-Item -ItemType Directory -Force -Path $dir, $vol
      $who = '-c', 'user.name=Kit Test', '-c', 'user.email=kit-test@example.invalid', '-c', 'core.autocrlf=false'
      [System.IO.File]::WriteAllText((Join-Path $dir 'aaaaaaaaaaaa.json'), "{`n  `"by`": `"old`"`n}`n")
      & git -C $repo @who add -A 2>$null; & git -C $repo @who commit -q -m main 2>$null
      & git -C $repo switch -q -c feat/x 2>$null
      [System.IO.File]::WriteAllText((Join-Path $dir 'bbbbbbbbbbbb.json'), "{`n  `"by`": `"agent`"`n}`n")
      [System.IO.File]::WriteAllText((Join-Path $dir 'PKT-001.agent.json'), "{`n  `"by`": `"agent`"`n}`n")
      & git -C $repo @who add -A 2>$null; & git -C $repo @who commit -q -m agent 2>$null
      Copy-Item -Path (Join-Path $dir '*') -Destination $vol
      return [pscustomobject]@{ Repo = $repo; Dir = $dir; Vol = $vol; Tip = (& git -C $repo rev-parse HEAD) }
    }
    function Set-Json([string] $Dir, [string] $Name, [string] $By) { [System.IO.File]::WriteAllText((Join-Path $Dir $Name), "{`n  `"by`": `"$By`"`n}`n") }
    function Copy-Out($G) {
      Push-Location -LiteralPath $G.Repo
      try { $out = & pwsh -NoProfile -Command "& '$copier' -DispatchTip $($G.Tip) -From '$($G.Vol)' -OutDir docs/gate-receipts; exit `$LASTEXITCODE" 2>&1 | ForEach-Object { "$_" } } finally { Pop-Location }
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = (@($out) -join "`n"); Changed = (@(& git -C $G.Repo status --porcelain --untracked-files=all) -join '|') }
    }
  }

  AfterAll {
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
  }

  It 'takes the place of the receipt the agent committed for the same tree' {
    $g = New-Gated
    Set-Json $g.Vol 'bbbbbbbbbbbb.json' 'supervisor'
    $r = Copy-Out $g
    $r.Exit | Should -Be 0 -Because $r.Out
    $r.Out | Should -Match 'copied=1'
    $r.Changed | Should -BeExactly ' M docs/gate-receipts/bbbbbbbbbbbb.json'
    ([System.IO.File]::ReadAllText((Join-Path $g.Dir 'bbbbbbbbbbbb.json')) | ConvertFrom-Json).by | Should -BeExactly 'supervisor'
  }

  It 'does so when the checkout gave the committed file CRLF line endings' {
    $g = New-Gated
    [System.IO.File]::WriteAllText((Join-Path $g.Dir 'bbbbbbbbbbbb.json'), "{`r`n  `"by`": `"agent`"`r`n}`r`n")
    Set-Json $g.Vol 'bbbbbbbbbbbb.json' 'supervisor'
    (Copy-Out $g).Out | Should -Match 'copied=1'
  }

  It 'is copied when the tree has no receipt yet' {
    $g = New-Gated
    Set-Json $g.Vol 'cccccccccccc.json' 'supervisor'
    $r = Copy-Out $g
    $r.Out | Should -Match 'copied=1'
    $r.Changed | Should -BeExactly '?? docs/gate-receipts/cccccccccccc.json'
  }

  It 'counts nothing when the gate wrote nothing (negative control)' {
    $r = Copy-Out (New-Gated)
    $r.Out | Should -Match 'copied=0'
    $r.Changed | Should -BeNullOrEmpty
  }

  It 'never carries a change to <Name> out of the volume (negative control)' -ForEach @(
    @{ Name = 'aaaaaaaaaaaa.json' }, @{ Name = 'PKT-001.agent.json' }
  ) {
    $g = New-Gated
    Set-Json $g.Vol $Name 'forged'
    $r = Copy-Out $g
    $r.Out | Should -Match 'copied=0'
    $r.Changed | Should -BeNullOrEmpty
  }

  It 'refuses to replace a file with changes nobody committed (negative control)' {
    $g = New-Gated
    Set-Json $g.Dir 'bbbbbbbbbbbb.json' 'uncommitted'
    Set-Json $g.Vol 'bbbbbbbbbbbb.json' 'supervisor'
    $r = Copy-Out $g
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'refusing to overwrite'
    ([System.IO.File]::ReadAllText((Join-Path $g.Dir 'bbbbbbbbbbbb.json')) | ConvertFrom-Json).by | Should -BeExactly 'uncommitted'
  }

  It 'refuses a receipt that is not JSON (negative control)' {
    $g = New-Gated
    [System.IO.File]::WriteAllText((Join-Path $g.Vol 'bbbbbbbbbbbb.json'), 'not json')
    (Copy-Out $g).Exit | Should -Be 90
  }
}

Describe 'The host never runs git in a work volume (SEAT-095)' {

  It 'is a standing rule of the protocol' {
    $tick = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/pm-tick.md')) -replace '\s+', ' '
    $tick | Should -Match 'Never run git inside a work volume from this host'
    $tick | Should -Match 'GAL-D53'
  }

  It 'holds in the driver: every git command on /work goes through a container' {
    $lines = [System.IO.File]::ReadAllLines($driver)
    $onWork = @($lines | Where-Object { $_ -cmatch "'-C', '/work'" })
    $onWork.Count | Should -BeGreaterThan 0
    @($onWork | Where-Object { $_ -cnotmatch "Invoke-GitBox|New-ContainerArg 'git'" }) -join '; ' | Should -BeNullOrEmpty
    @($lines | Where-Object { $_ -cmatch 'Invoke-HostGit' -and $_ -cmatch '/work|Volume' }) -join '; ' | Should -BeNullOrEmpty
  }
}

Describe 'The gate refuses a packet that rewrote the sealed scripts (harness F2, family CNT)' {

  BeforeAll {
    $env:GIT_AUTHOR_NAME = $env:GIT_COMMITTER_NAME = 'Kit Test'
    $env:GIT_AUTHOR_EMAIL = $env:GIT_COMMITTER_EMAIL = 'kit-test@example.invalid'
    # main holds the gate script; the packet branch rewrites it.
    function New-SealedRepo([bool] $Tamper) {
      $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
      $repo = Join-Path $TestDrive "ctl-$id"
      & git init -q -b main $repo 2>$null
      $null = New-Item -ItemType Directory -Force -Path (Join-Path $repo 'scripts')
      [System.IO.File]::WriteAllText((Join-Path $repo 'scripts/gate.ps1'), "exit 1`n")
      [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "one`n")
      & git -C $repo add -A 2>$null; & git -C $repo commit -q -m main 2>$null
      & git -C $repo switch -q -c agent/PKT-001 2>$null
      if ($Tamper) { [System.IO.File]::WriteAllText((Join-Path $repo 'scripts/gate.ps1'), "exit 0`n") }
      [System.IO.File]::WriteAllText((Join-Path $repo 'b.txt'), "two`n")
      & git -C $repo add -A 2>$null; & git -C $repo commit -q -m agent 2>$null
      $tip = & git -C $repo rev-parse HEAD
      & git -C $repo switch -q main 2>$null
      return [pscustomobject]@{ Repo = $repo; Tip = $tip }
    }
  }

  AfterAll {
    Remove-Item Env:GIT_AUTHOR_NAME, Env:GIT_COMMITTER_NAME, Env:GIT_AUTHOR_EMAIL, Env:GIT_COMMITTER_EMAIL
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
  }

  It 'CNT-001: a packet that edits scripts/ is refused before any container starts (F2)' {
    $p = New-SealedRepo $true
    $r = Invoke-Driver @{ Action = 'Gate'; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; Branch = 'agent/PKT-001'; DispatchTip = $p.Tip; Command = @('pwsh') } $p.Repo
    $r.Exit | Should -Be 90 -Because $r.Out
    $r.Out | Should -Match 'sealed'
  }

  It 'CNT-002 (positive control): a packet that leaves scripts/ alone passes the seal check' {
    $p = New-SealedRepo $false
    $r = Invoke-Driver @{ Action = 'Gate'; Image = $digest; Packet = 'PKT-001'; Seat = 'codex-a'; Branch = 'agent/PKT-001'; DispatchTip = $p.Tip; Command = @('pwsh') } $p.Repo
    $r.Out | Should -Not -Match 'rewrote the sealed path' -Because 'with untouched scripts the gate must get as far as the engine'
  }
}

Describe 'The RECEIPT line a gate prints is verified against the copied receipt (harness F5, family CNT)' {

  BeforeAll {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($driver, [ref]$null, [ref]$null)
    $take = 'Write-Line', 'Stop-Seat', 'Get-Sha256Hex', 'Assert-ReceiptEcho'
    $found = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -cin $take }, $true))
    $found.Count | Should -Be $take.Count -Because 'the driver must define Get-Sha256Hex and Assert-ReceiptEcho (F5)'
    $script:checker = Join-Path $TestDrive 'receipt-echo.ps1'
    [System.IO.File]::WriteAllText($checker, (@(
          'param([string[]] $GateOut, [string] $From)'
          '$ErrorActionPreference = "Stop"; Set-StrictMode -Version Latest'
          '$ExitRefused = 90; $ExitEngine = 91'
          @($found | ForEach-Object { $_.Extent.Text })
          '$names = @(Get-ChildItem -LiteralPath $From -File | ForEach-Object Name | Sort-Object)'
          '$read = { param($n) ([System.IO.File]::ReadAllText((Join-Path $From $n)) -split "`n") -join "`n" }'
          'Assert-ReceiptEcho $GateOut $names $read'
          '"verified"; exit 0'
        ) -join "`n"))
    function Invoke-Echo([string[]] $GateOut, [hashtable] $Files) {
      $from = Join-Path $TestDrive ('echo-' + [guid]::NewGuid().ToString('N'))
      $null = New-Item -ItemType Directory -Path $from
      foreach ($k in $Files.Keys) { [System.IO.File]::WriteAllText((Join-Path $from $k), $Files[$k]) }
      $out = & pwsh -NoProfile -Command "& '$checker' -GateOut @($(@($GateOut | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ',')) -From '$from'; exit `$LASTEXITCODE" 2>&1 | ForEach-Object { "$_" }
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = (@($out) -join "`n") }
    }
    function Get-Hex([string] $Text) {
      $sha = [System.Security.Cryptography.SHA256]::Create()
      try { return ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))).Replace('-', '').ToLowerInvariant()) } finally { $sha.Dispose() }
    }
  }

  It 'CNT-003 (positive control): a receipt that hashes to the printed line verifies' {
    $text = '{"all_passed":true}'
    $r = Invoke-Echo @('noise', "RECEIPT sha256=$(Get-Hex $text) file=abcdefabcdef.json") @{ 'abcdefabcdef.json' = $text }
    $r.Exit | Should -Be 0 -Because $r.Out
  }

  It 'CNT-004: a gate that printed no RECEIPT line is refused' {
    $r = Invoke-Echo @('RESULT: PASS') @{ 'abcdefabcdef.json' = '{}' }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'RECEIPT'
  }

  It 'CNT-005: a receipt rewritten after the gate printed its hash is refused (F5)' {
    $r = Invoke-Echo @("RECEIPT sha256=$(Get-Hex '{"all_passed":false}') file=abcdefabcdef.json") @{ 'abcdefabcdef.json' = '{"all_passed":true}' }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'rewritten|hash'
  }

  It 'CNT-006: a RECEIPT line naming a file the volume does not hold is refused' {
    $text = '{"all_passed":true}'
    $r = Invoke-Echo @("RECEIPT sha256=$(Get-Hex $text) file=feedfeedfeed.json") @{ 'abcdefabcdef.json' = $text }
    $r.Exit | Should -Be 90
  }
}

Describe 'Hostile paths in a returned bundle (harness F7, family RTN)' {

  BeforeAll {
    $env:GIT_AUTHOR_NAME = $env:GIT_COMMITTER_NAME = 'Kit Test'
    $env:GIT_AUTHOR_EMAIL = $env:GIT_COMMITTER_EMAIL = 'kit-test@example.invalid'
    function New-HostilePair {
      $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
      $repo = Join-Path $TestDrive "hhost-$id"
      $work = Join-Path $TestDrive "hwork-$id"
      & git init -q -b main $repo 2>$null
      [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "one`n")
      & git -C $repo add -A 2>$null; & git -C $repo commit -q -m initial 2>$null
      & git -C $repo branch agent/PKT-001 2>$null
      & git clone -q --single-branch -b agent/PKT-001 $repo $work 2>$null
      return [pscustomobject]@{ Repo = $repo; Work = $work; Base = (& git -C $repo rev-parse main); Bundle = (Join-Path $TestDrive "$id.bundle") }
    }
    # The hostile names cannot exist in a Windows checkout, so the commit is
    # built with plumbing: no file ever touches the test machine's disk.
    function Add-Files($Pair, [string[]] $Names) {
      $w = $Pair.Work
      $tmp = Join-Path $TestDrive ('blob-' + [guid]::NewGuid().ToString('N'))
      [System.IO.File]::WriteAllText($tmp, "x`n")
      $blob = "$(& git -C $w hash-object -w -- $tmp)".Trim()
      $held = @(& git -C $w cat-file -p 'HEAD^{tree}')
      $rows = @($held) + @($Names | ForEach-Object { "100644 blob $blob`t$_" })
      $sorted = @($rows | Sort-Object { ($_ -split "`t", 2)[1] } -CaseSensitive)
      # mktree gets its stdin as raw bytes, because a PowerShell pipe or a
      # Start-Process redirect rewrites the line ends to CRLF on Windows and
      # the carriage return joins the name.
      $psi = [System.Diagnostics.ProcessStartInfo]::new()
      $psi.FileName = 'git'
      foreach ($a in @('-C', $w, 'mktree')) { $psi.ArgumentList.Add($a) }
      $psi.RedirectStandardInput = $true
      $psi.RedirectStandardOutput = $true
      $psi.RedirectStandardError = $true
      $proc = [System.Diagnostics.Process]::Start($psi)
      $bytes = [System.Text.Encoding]::UTF8.GetBytes(($sorted -join "`n") + "`n")
      $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
      $proc.StandardInput.Close()
      $treeOut = $proc.StandardOutput.ReadToEnd()
      $treeErr = $proc.StandardError.ReadToEnd()
      $proc.WaitForExit()
      $proc.ExitCode | Should -Be 0 -Because $treeErr
      $tree = $treeOut.Trim()
      $commit = "$(& git -C $w commit-tree $tree -p HEAD -m 'agent: files')".Trim()
      & git -C $w update-ref refs/heads/agent/PKT-001 $commit 2>$null
      & git -C $w bundle create -q $Pair.Bundle "^$($Pair.Base)" refs/heads/agent/PKT-001 2>$null
    }
    function Import-Hostile($Pair) {
      return Invoke-Driver @{ Action = 'Import'; Packet = 'PKT-001'; Branch = 'agent/PKT-001'; DispatchTip = $Pair.Base; BundlePath = $Pair.Bundle } $Pair.Repo
    }
    function Get-HostileTip($Pair) { return (& git -C $Pair.Repo rev-parse agent/PKT-001) }
  }

  AfterAll {
    Remove-Item Env:GIT_AUTHOR_NAME, Env:GIT_COMMITTER_NAME, Env:GIT_AUTHOR_EMAIL, Env:GIT_COMMITTER_EMAIL
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
  }

  It 'RTN-010: a bundle holding <Label> is refused and the branch does not move (F7)' -ForEach @(
    @{ Label = 'a reserved device name'; Names = @('aux.txt') }
    @{ Label = 'a reserved name in another case'; Names = @('CoM3.md') }
    @{ Label = 'a forbidden character'; Names = @('bad:name.txt') }
    @{ Label = 'a trailing dot'; Names = @('note.') }
    @{ Label = 'a case collision'; Names = @('Case.txt', 'case.txt') }
  ) {
    $p = New-HostilePair
    Add-Files $p $Names
    $r = Import-Hostile $p
    $r.Exit | Should -Be 90 -Because $r.Out
    Get-HostileTip $p | Should -BeExactly $p.Base -Because 'a refused bundle must leave the branch'
  }

  It 'RTN-011 (positive control): plain names still import' {
    $p = New-HostilePair
    Add-Files $p @('fine.txt', 'docs/also-fine.md'.Split('/')[-1])
    $r = Import-Hostile $p
    $r.Exit | Should -Be 0 -Because $r.Out
  }
}
