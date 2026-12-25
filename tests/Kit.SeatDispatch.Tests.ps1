# The dispatch contract (GAL-D46): one packet and one seat give exactly the
# committed command and rules files, and every unsafe setting is refused. No
# engine and no login is needed; scripts/seat-live-check.ps1 proves the same
# commands against the real CLIs.

BeforeDiscovery {
  $seatCases = @(
    @{ Seat = 'codex-a'; ProfileName = 'codex' }
    @{ Seat = 'gemini-a'; ProfileName = 'antigravity' }
  )
  # SEAT-111. Continues is the setting of the run a failover continues.
  $settingCases = @(
    @{ Label = 'a normal packet'; Marked = 'normal'; Previous = 'none'; Continues = ''; Want = 'normal' }
    @{ Label = 'a packet marked hard'; Marked = 'hard'; Previous = 'none'; Continues = ''; Want = 'hard' }
    @{ Label = 'a normal packet that was rejected'; Marked = 'normal'; Previous = 'rejected'; Continues = ''; Want = 'hard' }
    @{ Label = 'a normal packet after a failover'; Marked = 'normal'; Previous = 'none'; Continues = 'normal'; Want = 'normal' }
    @{ Label = 'a rejected packet after a failover'; Marked = 'normal'; Previous = 'rejected'; Continues = 'hard'; Want = 'hard' }
  )
  # Each case changes one thing in a good pool. All must be refused.
  $poolCases = @(
    @{ Label = 'Codex ultra (SEAT-112)'; Id = 'codex-a'; Change = { param($s) $s.model.hard.effort = 'ultra' }; Says = 'SEAT-112' }
    @{ Label = 'Codex persistent (SEAT-112)'; Id = 'codex-a'; Change = { param($s) $s.model.normal.effort = 'persistent' }; Says = 'SEAT-112' }
    @{ Label = 'the Fast tier as a model (SEAT-112)'; Id = 'codex-a'; Change = { param($s) $s.model.normal.name = 'gpt-6.3-astra-fast' }; Says = 'SEAT-112' }
    @{ Label = 'the Fast tier as a setting (SEAT-112)'; Id = 'codex-a'; Change = { param($s) $s.model.normal | Add-Member service_tier fast }; Says = 'schema' }
    @{ Label = 'the Orchestrator (SEAT-112)'; Id = 'gemini-a'; Change = { param($s) $s.model.hard.name = 'gemini-pro-orchestrator-neon' }; Says = 'SEAT-112' }
    @{ Label = 'a Claude model on the Gemini seat (SEAT-101, SEAT-112)'; Id = 'gemini-a'; Change = { param($s) $s.model.normal.name = 'claude-opus-5-6-high' }; Says = 'SEAT-112' }
    @{ Label = 'a GPT model on the Gemini seat (SEAT-112)'; Id = 'gemini-a'; Change = { param($s) $s.model.normal.name = 'gpt-oss-120b-high' }; Says = 'SEAT-112' }
    @{ Label = 'a Gemini effort that its model does not carry (SEAT-110)'; Id = 'gemini-a'; Change = { param($s) $s.model.normal.effort = 'low' }; Says = 'SEAT-110' }
    @{ Label = 'a seat with no model name (SEAT-110)'; Id = 'codex-a'; Change = { param($s) $s.model.normal.PSObject.Properties.Remove('name') }; Says = 'schema' }
    @{ Label = 'a seat with no effort (SEAT-110)'; Id = 'codex-a'; Change = { param($s) $s.model.hard.PSObject.Properties.Remove('effort') }; Says = 'schema' }
    @{ Label = 'a seat with no hard setting (SEAT-110)'; Id = 'codex-a'; Change = { param($s) $s.model.PSObject.Properties.Remove('hard') }; Says = 'schema' }
    @{ Label = 'another seat''s home'; Id = 'codex-b'; Change = { param($s) $s.home = 'gal-seat-codex-a' }; Says = 'own home' }
    @{ Label = 'an order used twice'; Id = 'codex-b'; Change = { param($s) $s.order = 1 }; Says = 'order' }
    @{ Label = 'a second seat of one vendor with no ledger entry'; Id = 'codex-b'; Change = { param($s) $s.terms_decision = $null }; Says = 'SEAT-015' }
    @{ Label = 'an email as a seat id (SEAT-014)'; Id = 'codex-a'; Change = { param($s) $s.id = 'someone@example.invalid' }; Says = 'schema' }
    @{ Label = 'a name as a seat id (SEAT-014)'; Id = 'codex-a'; Change = { param($s) $s.id = 'codex-morgan' }; Says = 'schema' }
    @{ Label = 'an account id as a seat id (SEAT-014)'; Id = 'codex-a'; Change = { param($s) $s.id = '0f8fad5b-d9cb-469f-a165-70867728950e' }; Says = 'schema' }
  )
  $grantCases = @(
    @{ Label = 'git as a whole'; Line = '`git`'; Says = 'SEAT-004' }
    @{ Label = 'git with a global option'; Line = '`git -C x`'; Says = 'SEAT-004' }
    @{ Label = 'git by its path'; Line = '`/usr/bin/git`'; Says = 'SEAT-004' }
    @{ Label = 'a denied verb'; Line = '`cargo`, `git stash list`'; Says = 'GAL-D12' }
    @{ Label = 'a wildcard'; Line = '`*`'; Says = 'cannot carry' }
    @{ Label = 'a shell operator'; Line = '`cargo;ls`'; Says = 'cannot carry' }
    @{ Label = 'an empty line'; Line = ''; Says = 'Grant' }
    @{ Label = 'words without backticks'; Line = 'cargo'; Says = 'backticks' }
  )
  # Settings that must not drop out of the Codex command unnoticed (SEAT-005,
  # SEAT-113). Each case removes one from the profile.
  $codexSettings = @(
    @{ Label = 'approval never'; Tokens = @('-c', 'approval_policy="never"') }
    @{ Label = 'web search off'; Tokens = @('--web-search', 'disabled') }
    @{ Label = 'subagents off'; Tokens = @('--no-subagents') }
    @{ Label = 'strict config'; Tokens = @('--strict-config') }
    @{ Label = 'no user config'; Tokens = @('--ignore-user-config') }
    @{ Label = 'the effort'; Tokens = @('--effort', '{effort}') }
    @{ Label = 'the model'; Tokens = @('-m', '{model}') }
  )
}

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $script = Join-Path $root 'scripts/seat-dispatch.template.ps1'
  $profilesText = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/agent-profiles.json'))
  $profilesSchema = Join-Path $root 'protocol/agent-profiles.schema.json'
  $seatsSchema = Join-Path $root 'protocol/seats.schema.json'
  $goodPool = ([System.IO.File]::ReadAllText($seatsSchema) | ConvertFrom-Json).examples[0] | ConvertTo-Json -Depth 8

  # A target repository with the loop files on main and one packet branch.
  function New-Target([string] $Pool = $goodPool, [string] $Setting = 'normal', [string] $Grant = '`cargo`, `gitleaks`', [string] $Profiles = $profilesText, [string] $Unit = 'none', [string] $Closes = 'none') {
    $repo = Join-Path $TestDrive ('t-' + [guid]::NewGuid().ToString('N'))
    $dispatch = [System.IO.File]::ReadAllText((Join-Path $root 'prompts/agent-dispatch.md'))
    $o = '{' + '{'; $c = '}' + '}'
    foreach ($pair in @(@('PROJECT_NAME', 'Demo'), @('SP:1:LOOP_HOME', 'ops/pm'), @('AGENT_RULES_FILE', 'AGENTS.md'), @('SP:3:RECEIPTS_DIR', 'docs/gate-receipts'))) { $dispatch = $dispatch.Replace($o + $pair[0] + $c, $pair[1]) }
    $files = @{
      'ops/pm/seats.json'                          = $Pool
      'ops/pm/agent-profiles.json'                 = $Profiles
      'ops/pm/agent-dispatch.md'                   = $dispatch
      'ops/pm/schema/seats.schema.json'            = [System.IO.File]::ReadAllText($seatsSchema)
      'ops/pm/schema/agent-profiles.schema.json'   = [System.IO.File]::ReadAllText($profilesSchema)
      'ops/pm/packets/PKT-001.md'                  = "# PKT-001: demo`n`n**Plan unit:** $Unit`n**Closes unit:** $Closes`n**Setting:** $Setting`n**Grant:** $Grant`n"
    }
    foreach ($f in $files.Keys) {
      $path = Join-Path $repo $f
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path)
      [System.IO.File]::WriteAllText($path, $files[$f])
    }
    & git -C $repo init -q -b main 2>$null
    & git -C $repo add -A 2>$null
    & git -C $repo -c user.name=Kit -c user.email=kit-test@example.invalid commit -q -m init 2>$null
    return [pscustomobject]@{ Path = $repo; Tip = (& git -C $repo rev-parse HEAD) }
  }

  # The record dispatch keeps of one run.
  function Add-Job($Target, [int] $Run, [string] $Setting) {
    $dir = Join-Path $Target.Path ".git/gal/jobs/PKT-001/$Run"
    $null = New-Item -ItemType Directory -Force -Path $dir
    [System.IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json @{ packet = 'PKT-001'; run = $Run; setting = $Setting }))
  }

  function Invoke-Dispatch($Target, [hashtable] $Params = @{}) {
    $env:GAL_TEST_PARAMS = ConvertTo-Json -Compress -InputObject (@{ Action = 'Plan'; Packet = 'PKT-001'; DispatchTip = $Target.Tip } + $Params)
    $env:GAL_TEST_DRIVER = $script
    Push-Location -LiteralPath $Target.Path
    try {
      $out = & pwsh -NoProfile -Command '$p = $env:GAL_TEST_PARAMS | ConvertFrom-Json -AsHashtable; & $env:GAL_TEST_DRIVER @p; exit $LASTEXITCODE' 2>&1 | ForEach-Object { "$_" }
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = (@($out) -join "`n") }
    } finally {
      Pop-Location
      Remove-Item Env:GAL_TEST_PARAMS, Env:GAL_TEST_DRIVER
    }
  }

  # The parts of a plan the committed fixture holds: all but the prompt and
  # the in-container script, which have tests of their own.
  function Get-PlanText([string] $Json) {
    $p = $Json | ConvertFrom-Json
    $agent = @($p.agent)
    $agent[$agent.Count - 1] = '<prompt>'
    return (ConvertTo-Json -Depth 6 -InputObject ([ordered]@{
          profile = $p.profile; model_vendor = $p.model_vendor; setting = $p.setting; credits = $p.credits
          timeout_seconds = $p.timeout_seconds; agent = $agent; grant = @($p.grant); files = $p.files
        })).Replace("`r`n", "`n") + "`n"
  }
  function Get-Fixture([string] $ProfileName) { return [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "dispatch-$ProfileName.fixture.json")).Replace("`r`n", "`n") }

  $target = New-Target
}

AfterAll {
  Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
}

Describe 'Agent profiles (SEAT-001, SEAT-100)' {

  It 'match their schema, which gives every profile the same fields' {
    Test-Json -Json $profilesText -SchemaFile $profilesSchema -ErrorAction SilentlyContinue | Should -BeTrue
    $p = ($profilesText | ConvertFrom-Json).profiles
    $names = @($p.PSObject.Properties.Name)
    $names -join ' ' | Should -BeExactly 'codex antigravity'
    $fields = @($names | ForEach-Object { @($p.$_.PSObject.Properties.Name) -join ' ' } | Select-Object -Unique)
    $fields.Count | Should -Be 1
    $fields[0] | Should -BeExactly 'binary version arguments rules_file grant_mapping deny_mapping credential_kind exhaustion_evidence reset_source'
  }

  It 'are refused when one profile loses <_> (negative control)' -ForEach @('binary', 'version', 'arguments', 'rules_file', 'grant_mapping', 'deny_mapping', 'credential_kind', 'exhaustion_evidence', 'reset_source') {
    $p = $profilesText | ConvertFrom-Json
    $p.profiles.antigravity.PSObject.Properties.Remove($_)
    Test-Json -Json ($p | ConvertTo-Json -Depth 8) -SchemaFile $profilesSchema -ErrorAction SilentlyContinue | Should -BeFalse
  }

  It 'pin the versions the seat image is built with' {
    $docker = [System.IO.File]::ReadAllText((Join-Path $root 'container/Dockerfile'))
    $p = ($profilesText | ConvertFrom-Json).profiles
    $docker | Should -Match "(?m)^ARG CODEX_VERSION=$([regex]::Escape($p.codex.version))\s*$"
    $docker | Should -Match "(?m)^ARG AGY_VERSION=$([regex]::Escape($p.antigravity.version))\s*$"
  }

  It 'have an egress list each, under the same names' {
    $egress = [System.IO.File]::ReadAllText((Join-Path $root 'container/egress.json')) | ConvertFrom-Json
    @($egress.profiles.PSObject.Properties.Name) -join ' ' | Should -BeExactly 'codex antigravity'
  }

  It 'leave no vendor name in a protocol step' {
    $vendor = '(?i)\b(claude|codex|gemini|antigravity|agy|openai|anthropic|google)\b'
    $lines = [System.IO.File]::ReadAllLines((Join-Path $root 'protocol/pm-tick.md'))
    @($lines | Where-Object { $_ -notmatch '^\|' -and $_ -match $vendor }) -join "`n" | Should -BeNullOrEmpty
    'the codex seat' | Should -Match $vendor -Because 'the search must be able to find one (negative control)'
  }
}

Describe 'The dispatch plan' {

  It 'is exactly the committed fixture for <ProfileName> (SEAT-003, SEAT-005, SEAT-104, SEAT-110, SEAT-113)' -ForEach $seatCases {
    $r = Invoke-Dispatch $target @{ Seat = $Seat }
    $r.Exit | Should -Be 0 -Because $r.Out
    Get-PlanText $r.Out | Should -BeExactly (Get-Fixture $ProfileName)
  }

  It 'no longer matches the fixture when the Codex profile loses <Label> (negative control)' -ForEach $codexSettings {
    $p = $profilesText | ConvertFrom-Json
    $list = [System.Collections.Generic.List[string]]::new([string[]]$p.profiles.codex.arguments.template)
    $at = $list.IndexOf($Tokens[-1]) - $Tokens.Count + 1
    $at | Should -BeGreaterOrEqual 0
    $list.RemoveRange($at, $Tokens.Count)
    $p.profiles.codex.arguments.template = $list.ToArray()
    $r = Invoke-Dispatch (New-Target -Profiles ($p | ConvertTo-Json -Depth 8)) @{ Seat = 'codex-a' }
    $r.Exit | Should -Be 0 -Because $r.Out
    Get-PlanText $r.Out | Should -Not -BeExactly (Get-Fixture 'codex')
  }

  It 'denies all six verbs and grants no whole git, for <ProfileName> (SEAT-004)' -ForEach $seatCases {
    $files = ((Invoke-Dispatch $target @{ Seat = $Seat }).Out | ConvertFrom-Json).files
    $rules = @($files.PSObject.Properties)[0].Value
    foreach ($verb in 'checkout', 'restore', 'reset', 'clean', 'stash', 'push') {
      $want = if ($ProfileName -eq 'codex') { 'prefix_rule(pattern=["git","' + $verb + '"], decision="forbidden"' } else { '"command(git ' + $verb + ')"' }
      $rules.Contains($want) | Should -BeTrue -Because $want
    }
    $rules | Should -Not -Match 'command\(git\)|command\(\*\)|pattern=\["git"\]'
    @($rules -split "`n" | Where-Object { $_ -match 'pwsh' }).Count | Should -Be 1 -Because 'only the exact gate command is granted'
  }

  It 'carries the prompt of agent-dispatch.md with the packet id filled in' {
    $prompt = @(((Invoke-Dispatch $target @{ Seat = 'codex-a' }).Out | ConvertFrom-Json).agent)[-1]
    $prompt | Should -Match '^You are a coding agent for Demo\.'
    $prompt | Should -Match 'ops/pm/packets/PKT-001\.md'
    $prompt | Should -Match 'the receipt id\.$'
    $prompt.Contains('{' + '{') | Should -BeFalse
  }

  It 'uses the <Want> setting for <Label> (SEAT-111)' -ForEach $settingCases {
    $t = New-Target -Setting $Marked
    $more = @{ Seat = 'codex-a'; PreviousAttempt = $Previous }
    if ($Continues) { Add-Job $t 1 $Continues; $more.ContinuesRun = 1; $more.RunNumber = 2 }
    $r = Invoke-Dispatch $t $more
    $r.Exit | Should -Be 0 -Because $r.Out
    $p = $r.Out | ConvertFrom-Json
    $p.setting | Should -BeExactly $Want
    $p.effort | Should -BeExactly $(if ($Want -eq 'hard') { 'high' } else { 'medium' })
    @($p.agent) -join ' ' | Should -Match "-m gpt-6\.3-astra --effort $($p.effort) "
  }

  It 'tells <ProfileName> how to carry on, in the words of the committed fixture (SEAT-043)' -ForEach $seatCases {
    $t = New-Target
    Add-Job $t 1 'normal'
    $first = @(((Invoke-Dispatch $t @{ Seat = $Seat }).Out | ConvertFrom-Json).agent)
    $next = @(((Invoke-Dispatch $t @{ Seat = $Seat; RunNumber = 2; ContinuesRun = 1 }).Out | ConvertFrom-Json).agent)
    $want = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'continuation-prompt.fixture.txt')).Replace("`r`n", "`n").TrimEnd("`n")
    $at = [array]::IndexOf($first, ($first | Where-Object { $_ -match '^You are a coding agent' }))
    $next[$at] | Should -BeExactly "$($first[$at])`n`n$want"
    # Nothing else differs, and no vendor's own resume is used (SEAT-044).
    $next[$at] = $first[$at]
    $next -join "`n" | Should -BeExactly ($first -join "`n")
  }

  It 'refuses to continue a run it has no record of, or whose record names no setting (negative control)' {
    $t = New-Target
    (Invoke-Dispatch $t @{ Seat = 'codex-a'; RunNumber = 2; ContinuesRun = 1 }).Exit | Should -Be 90
    Add-Job $t 1 'fast'
    $r = Invoke-Dispatch $t @{ Seat = 'codex-a'; RunNumber = 2; ContinuesRun = 1 }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'does not say which setting'
  }

  It 'takes run 6 of a packet and refuses run 7 (SEAT-045)' {
    (Invoke-Dispatch $target @{ Seat = 'codex-a'; RunNumber = 6 }).Exit | Should -Be 0
    $r = Invoke-Dispatch $target @{ Seat = 'codex-a'; RunNumber = 7 }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'SEAT-045'
  }

  It 'turns paid credits on only for a seat that says so (SEAT-104)' {
    $pool = $goodPool | ConvertFrom-Json
    @($pool.seats | Where-Object { $_.id -eq 'gemini-a' })[0].credits = $true
    $r = Invoke-Dispatch (New-Target -Pool ($pool | ConvertTo-Json -Depth 8)) @{ Seat = 'gemini-a' }
    $settings = @(($r.Out | ConvertFrom-Json).files.PSObject.Properties)[0].Value | ConvertFrom-Json
    $settings.useG1Credits | Should -BeTrue
  }

  It 'reads its inputs from git, not from the working copy' {
    $t = New-Target
    [System.IO.File]::WriteAllText((Join-Path $t.Path 'ops/pm/seats.json'), '{}')
    (Invoke-Dispatch $t @{ Seat = 'codex-a' }).Exit | Should -Be 0
  }

  It 'refuses a seat pool with <Label> (negative control)' -ForEach $poolCases {
    $pool = $goodPool | ConvertFrom-Json
    & $Change (@($pool.seats | Where-Object { $_.id -eq $Id })[0])
    $r = Invoke-Dispatch (New-Target -Pool ($pool | ConvertTo-Json -Depth 8)) @{ Seat = 'codex-a' }
    $r.Exit | Should -Be 90 -Because $r.Out
    $r.Out | Should -Match ([regex]::Escape($Says))
  }

  It 'refuses a packet that grants <Label> (negative control)' -ForEach $grantCases {
    $r = Invoke-Dispatch (New-Target -Grant $Line) @{ Seat = 'codex-a' }
    $r.Exit | Should -Be 90 -Because $r.Out
    $r.Out | Should -Match ([regex]::Escape($Says))
  }

  It 'reads the plan unit <Unit> that <Closes> closes, for the gate the agent runs (GAL-D44)' -ForEach @(
    @{ Unit = 'none'; Closes = 'none'; Id = ''; Flag = '' }
    @{ Unit = 'PILOT-2'; Closes = 'yes'; Id = 'PILOT-2'; Flag = 'true' }
    @{ Unit = 'PILOT-2'; Closes = 'no'; Id = 'PILOT-2'; Flag = 'false' }
  ) {
    $r = Invoke-Dispatch (New-Target -Unit $Unit -Closes $Closes) @{ Seat = 'codex-a' }
    $r.Exit | Should -Be 0 -Because $r.Out
    $p = $r.Out | ConvertFrom-Json
    $p.unit | Should -BeExactly $Id
    $p.unit_closes | Should -BeExactly $Flag
  }

  It 'refuses a packet whose plan unit is <Unit> and closes unit is <Closes> (GAL-D44, negative control)' -ForEach @(
    @{ Unit = 'PILOT-2'; Closes = 'none' }
    @{ Unit = 'none'; Closes = 'yes' }
    @{ Unit = 'pilot-2'; Closes = 'yes' }
    @{ Unit = 'PILOT 2'; Closes = 'yes' }
    @{ Unit = 'PILOT-2'; Closes = 'maybe' }
  ) {
    $r = Invoke-Dispatch (New-Target -Unit $Unit -Closes $Closes) @{ Seat = 'codex-a' }
    $r.Exit | Should -Be 90 -Because $r.Out
    $r.Out | Should -Match 'GAL-D44'
  }

  It 'hands the plan unit to the container it starts' {
    [System.IO.File]::ReadAllText($script) | Should -Match '& \$runner -Action Run [^\r\n]* -Unit \$plan\.unit -UnitCloses \$plan\.unit_closes '
  }

  It 'refuses a packet with no valid setting' {
    $r = Invoke-Dispatch (New-Target -Setting 'ultra') @{ Seat = 'codex-a' }
    $r.Exit | Should -Be 90
    $r.Out | Should -Match 'normal or hard'
  }

  It 'accepts a packet that needs nothing extra, and one that widens pwsh' {
    (Invoke-Dispatch (New-Target -Grant 'none') @{ Seat = 'codex-a' }).Exit | Should -Be 0
    (Invoke-Dispatch (New-Target -Grant '`pwsh`') @{ Seat = 'gemini-a' }).Out | Should -Match 'command\(pwsh\)'
  }

  It 'refuses an unknown seat' {
    (Invoke-Dispatch $target @{ Seat = 'codex-z' }).Exit | Should -Be 90
  }
}

Describe 'The command that runs in the container (SEAT-003)' {

  BeforeAll {
    $plan = (Invoke-Dispatch $target @{ Seat = 'codex-a' }).Out | ConvertFrom-Json
    $command = @($plan.command)
  }

  It 'puts the check first and the agent last' {
    $command[0..1] -join ' ' | Should -BeExactly 'sh -c'
    $command[3..6] -join ' ' | Should -BeExactly 'gal-seat-job codex 0.180.0 1'
    $command[7] | Should -BeExactly '/seat/rules/default.rules'
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($command[8])) | Should -BeExactly $plan.files.'/seat/rules/default.rules'
    ($command[9..($command.Count - 1)] -join '|') | Should -BeExactly (@($plan.agent) -join '|')
  }

  It 'refuses to start the agent outside the seat container (negative control)' {
    $sh = @('sh', 'C:\Program Files\Git\bin\sh.exe', 'C:\Program Files\Git\usr\bin\sh.exe') | Where-Object { Get-Command -Name $_ -CommandType Application -ErrorAction SilentlyContinue } | Select-Object -First 1
    $sh | Should -Not -BeNullOrEmpty -Because 'git ships a shell'
    $marker = (Join-Path $TestDrive 'started.txt').Replace('\', '/')
    $path = Join-Path $TestDrive 'job.sh'
    [System.IO.File]::WriteAllText($path, $command[2])
    $out = & $sh $path 'codex' '0.180.0' '0' 'touch' $marker 2>&1 | ForEach-Object { "$_" }
    $LASTEXITCODE | Should -Be 93
    @($out) -join ' ' | Should -Match 'not the seat container'
    Test-Path -LiteralPath $marker | Should -BeFalse
  }

  It 'is started with standard input closed (SEAT-006)' {
    $text = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/seat-container.template.ps1'))
    $text | Should -Not -Match "'(--interactive|-i|--tty|-t|-it)'"
  }
}
