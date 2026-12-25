<#
.SYNOPSIS
  Arms a Governed Agent Loop in an existing repository. Idempotent.

.DESCRIPTION
  Reads the resolved kit at -KitRoot and its kit-manifest.json, the kit's one
  path table (GAL-D38), and then does two things.

  1. Creates the loop branch from main, checks it out at -WorktreePath, sets the
     supervisor commit identity in that worktree's own config, and commits the
     initial cursor as the branch's only commit. Only the cursor lives on the
     loop branch (GAL-D05).

  2. Creates the arming branch from main in a temporary worktree, writes every
     file the manifest places on main (the kit files, the ledger with a heading
     for the project's own entries, the empty decision queue, the receipts
     directory, the pinned tick prompt and its pins file (GAL-D45), the rules
     file AGENTS.md with a CLAUDE.md that only imports it, and the .gitignore
     lines), commits them as the supervisor
     identity, and removes the temporary worktree. The arming branch is not
     merged: the operator merges it through the project's own gate.

  It never checks out main, never writes user.* to the shared git config, and
  creates no scheduled task. The setup skill's step 4 table is the source for
  those.

  Run from the target repository, on a branch other than main, under the
  account the supervisor will run as:

      pwsh -NoProfile -Command "& '<resolved kit>/scripts/setup-loop.template.ps1' -ProjectName '<name>' -KitRoot '<resolved kit>'"

  A re-run with both branches present changes nothing and exits 0. Every
  precondition fails closed with exit 1 before any branch is created.
#>

[CmdletBinding()]
param(
    # The project's name, used in the ledger heading, the queue header and the
    # default supervisor identity.
    [Parameter(Mandatory)] [string] $ProjectName,

    # The kit, copied and with every swap-point token resolved by the setup
    # skill's step 2. It must contain kit-manifest.json.
    [Parameter(Mandatory)] [string] $KitRoot,

    # SP:1 the integration branch. Never checked out by this script.
    [string] $MainBranch = 'main',

    # SP:1 the cursor's own branch, and the worktree that holds it.
    [string] $LoopBranch = 'ops/pm-loop',
    [string] $WorktreePath = '.worktrees/pm-setup',

    # SP:1 the loop files directory, repo-relative.
    [string] $LoopHome = 'ops/pm',

    # SP:3 the receipts directory, repo-relative.
    [string] $ReceiptsDir = 'docs/gate-receipts',

    # SP:8 the decision ledger and the pending-decisions queue, repo-relative.
    [string] $LedgerPath = 'docs/DECISIONS.md',
    [string] $DecQueuePath = 'ops/pm/DEC-PENDING.md',

    # The branch that carries everything the loop needs on main, for the
    # operator to merge through the project's gate.
    [string] $ArmBranch = 'ops/arm-gal',

    # Supervisor commit identity. A distinct identity is a traceability
    # requirement: it is how a reader tells a supervisor commit from an
    # operator commit. Set in the loop worktree's own config only.
    [string] $PmGitName = "$ProjectName Automation",
    [string] $PmGitEmail = "automation@$($ProjectName.ToLowerInvariant() -replace '[^a-z0-9]', '-').invalid"
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Write-Line([string] $Message) { [Console]::Out.WriteLine($Message) }

function Exit-Setup([string] $Message) {
    [Console]::Error.WriteLine("setup: FAIL $Message")
    exit 1
}

function Invoke-Git {
    param(
        [Parameter(Mandatory)] [string[]] $GitArgs,
        [switch] $AllowFailure
    )
    $ErrorActionPreference = 'Continue'
    $out = @(& git @GitArgs 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    if ($code -ne 0 -and -not $AllowFailure) {
        Exit-Setup "git $($GitArgs -join ' ') exited $code`: $($out -join ' ')"
    }
    return [pscustomobject]@{ Code = $code; Out = $out }
}

function Get-WorktreeEntry {
    $entries = [System.Collections.Generic.List[object]]::new()
    $current = $null
    foreach ($line in (Invoke-Git -GitArgs @('worktree', 'list', '--porcelain')).Out) {
        if ($line.StartsWith('worktree ')) {
            $current = [pscustomobject]@{ Path = [System.IO.Path]::GetFullPath($line.Substring(9)).TrimEnd('\', '/'); Branch = $null }
            $entries.Add($current)
        } elseif ($line.StartsWith('branch ') -and $null -ne $current) {
            $current.Branch = $line.Substring(7)
        }
    }
    return , $entries.ToArray()
}

function Test-OnMain([string] $RepoPath) {
    return (Invoke-Git -GitArgs @('cat-file', '-e', "refs/heads/${MainBranch}:$RepoPath") -AllowFailure).Code -eq 0
}

# Swap-point tokens are assembled here so this file, which is itself copied,
# carries no literal token for the placeholder check below to find.
$open = '{' + '{'
$close = '}' + '}'
$tokenMap = [ordered]@{
    ($open + 'SP:1:LOOP_HOME' + $close)      = $LoopHome.TrimEnd('/')
    ($open + 'SP:3:RECEIPTS_DIR' + $close)   = $ReceiptsDir.TrimEnd('/')
    ($open + 'SP:8:LEDGER_PATH' + $close)    = $LedgerPath
    ($open + 'SP:8:DEC_QUEUE_PATH' + $close) = $DecQueuePath
}
function Resolve-Target([string] $Target) {
    $resolved = $Target
    foreach ($k in $tokenMap.Keys) { $resolved = $resolved.Replace($k, $tokenMap[$k]) }
    if ($resolved.Contains($open)) { Exit-Setup "kit-manifest.json target '$Target' uses a token this script does not map" }
    return $resolved.TrimEnd('/')
}

# ---------------------------------------------------------------------------
# 0. Preconditions. Each fails closed, and all of them run before any branch,
#    worktree or config value is created.
# ---------------------------------------------------------------------------
Write-Line '== preconditions'
if ($PSVersionTable.PSVersion -lt [version]'7.4') { Exit-Setup "PowerShell 7.4 or later is required; found $($PSVersionTable.PSVersion)" }

$top = Invoke-Git -GitArgs @('rev-parse', '--show-toplevel') -AllowFailure
if ($top.Code -ne 0 -or $top.Out.Count -eq 0) { Exit-Setup 'not inside a git repository' }
$repoRoot = [System.IO.Path]::GetFullPath($top.Out[0]).TrimEnd('\', '/')
Set-Location -LiteralPath $repoRoot

if ((Invoke-Git -GitArgs @('rev-parse', '--verify', '--quiet', "refs/heads/$MainBranch") -AllowFailure).Code -ne 0) {
    Exit-Setup "branch '$MainBranch' does not exist; the loop needs an integration branch to serve"
}

# The protocol fast-forwards main with `git fetch . <branch>:main`, which git
# refuses while main is checked out in any worktree. Setup refuses that state.
$worktrees = Get-WorktreeEntry
$mainHolders = @($worktrees | Where-Object { $_.Branch -eq "refs/heads/$MainBranch" })
if ($mainHolders.Count -gt 0) {
    Exit-Setup "'$MainBranch' is checked out at $($mainHolders[0].Path). Run setup with HEAD on another branch, and keep main checked out nowhere."
}
Write-Line "   ok   repo $repoRoot; '$MainBranch' exists and is checked out nowhere"

$kit = Resolve-Path -LiteralPath $KitRoot -ErrorAction SilentlyContinue
if ($null -eq $kit) { Exit-Setup "kit root '$KitRoot' does not exist" }
$kitPath = $kit.ProviderPath
$manifestPath = Join-Path -Path $kitPath -ChildPath 'kit-manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath)) { Exit-Setup "kit root '$kitPath' has no kit-manifest.json" }
try { $manifest = [System.IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json }
catch { Exit-Setup "kit-manifest.json does not parse: $($_.Exception.Message)" }
if ($manifest.schema -ne 'gal-kit-manifest-v1') { Exit-Setup "kit-manifest.json schema is '$($manifest.schema)'; expected gal-kit-manifest-v1" }
Write-Line "   ok   kit $kitPath"

# Classify every manifest entry this script acts on.
$copies = [System.Collections.Generic.List[object]]::new()
$queueTarget = $null
$receiptsTarget = $null
$cursorTarget = $null
$pinnedTarget = $null
$pinsTarget = $null
$rules = $null
$importTarget = $null
foreach ($entry in @($manifest.entries)) {
    if ($entry.branch -eq 'cursor') {
        if ($entry.kind -ne 'cursor') { Exit-Setup "kit-manifest.json places a '$($entry.kind)' entry on the cursor branch; only the cursor lives there" }
        $cursorTarget = Resolve-Target $entry.target
        continue
    }
    if ($entry.branch -ne 'main') { continue }
    $target = Resolve-Target $entry.target
    if ($null -ne $entry.kit) {
        if ($entry.kit.Contains('*')) { Exit-Setup "kit-manifest.json entry '$($entry.kit)' is a pattern; an entry copied to main names one file" }
        $source = Join-Path -Path $kitPath -ChildPath $entry.kit
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { Exit-Setup "kit file '$($entry.kit)' is missing from $kitPath" }
        $copies.Add([pscustomobject]@{ Kit = $entry.kit; Source = $source; Target = $target; Kind = $entry.kind })
        if ($entry.kind -eq 'rules') { $rules = $copies[$copies.Count - 1] }
    } elseif ($entry.kind -eq 'queue') {
        $queueTarget = $target
    } elseif ($entry.kind -eq 'receipts') {
        $receiptsTarget = $target
    } elseif ($entry.kind -eq 'pinned-prompt') {
        $pinnedTarget = $target
    } elseif ($entry.kind -eq 'prompt-pins') {
        $pinsTarget = $target
    } elseif ($entry.kind -eq 'rules-import') {
        $importTarget = $target
    } elseif ($entry.kind -eq 'plan') {
        Write-Line "   note $target is seeded by the setup skill from the project's registry; this script does not write it"
    } elseif ($entry.kind -eq 'seats') {
        Write-Line "   note $target is written by the setup skill from swap point 5; this script does not write it"
    } else {
        Exit-Setup "kit-manifest.json entry of kind '$($entry.kind)' has no kit file and is not one this script generates"
    }
}
if ($null -eq $cursorTarget) { Exit-Setup 'kit-manifest.json declares no cursor entry' }
if ($null -eq $queueTarget) { Exit-Setup 'kit-manifest.json declares no decision queue entry' }
if ($null -eq $receiptsTarget) { Exit-Setup 'kit-manifest.json declares no receipts entry' }
if ($null -eq $pinnedTarget -or $null -eq $pinsTarget) { Exit-Setup 'kit-manifest.json must declare both the pinned tick prompt and the prompt pins file (GAL-D45)' }
if ($null -eq $rules -or $null -eq $importTarget) { Exit-Setup 'kit-manifest.json must declare both the rules file and the file that imports it' }
$pinScript = Join-Path -Path $kitPath -ChildPath 'scripts/prompt-pin.template.ps1'
$tickSource = Join-Path -Path $kitPath -ChildPath 'prompts/tick.prompt.md'
foreach ($f in @($pinScript, $tickSource)) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Exit-Setup "kit file '$f' is missing; the tick prompt cannot be pinned (GAL-D45)" }
}

# No swap-point token survives in anything this script copies. The per-packet
# tokens the setup skill names are the only permitted survivors, and only in
# the two files that carry them.
$packetFiles = @('protocol/packet-TEMPLATE.md', 'prompts/agent-dispatch.md')
$packetTokens = @(($open + 'NNN' + $close), ($open + '1' + $close))
$unresolved = [System.Collections.Generic.List[string]]::new()
foreach ($c in $copies) {
    $body = [System.IO.File]::ReadAllText($c.Source)
    foreach ($m in [regex]::Matches($body, '\{\{[A-Z_:0-9]+\}\}')) {
        if ($packetFiles -contains $c.Kit -and $packetTokens -contains $m.Value) { continue }
        $unresolved.Add("$($c.Kit): $($m.Value)")
    }
}
foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($tickSource), '\{\{[A-Z_:0-9]+\}\}')) {
    $unresolved.Add("prompts/tick.prompt.md: $($m.Value)")
}
if ($unresolved.Count -gt 0) {
    Exit-Setup "unresolved placeholders in the kit; resolve them (setup skill step 2) and re-run: $(@($unresolved | Sort-Object -Unique) -join '; ')"
}
Write-Line "   ok   $($copies.Count) kit files to place on main, no unresolved placeholders"

# The seat scripts carry the target's own values as parameter defaults, because
# the tick calls them without repeating those values. A default left at the
# kit's value would run against the wrong branch, or refuse a coding agent the
# gate its own rules tell it to run.
$gateLine = [regex]::Match([System.IO.File]::ReadAllText($rules.Source), 'The gate is `([^`]+)`')
if (-not $gateLine.Success) { Exit-Setup "$($rules.Kit) does not name the gate command in the kit's own words: The gate is, then the command in backticks" }
$loopDir = $LoopHome.TrimEnd('/')
$expected = @{
    MainBranch   = $MainBranch
    LoopHome     = $loopDir
    ContainerDir = "$loopDir/container"
    Cursor       = "$($WorktreePath.TrimEnd('/'))/$cursorTarget"
    ReceiptsDir  = $ReceiptsDir.TrimEnd('/')
    LedgerPath   = $LedgerPath
    GateCommand  = $gateLine.Groups[1].Value
}
$stale = [System.Collections.Generic.List[string]]::new()
$labels = [System.Collections.Generic.List[string]]::new()
foreach ($c in @($copies | Where-Object { $_.Kit -clike 'scripts/seat*' })) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($c.Source, [ref] $null, [ref] $null)
    if ($null -eq $ast.ParamBlock) { Exit-Setup "$($c.Kit) has no parameters; it is not the kit's script" }
    foreach ($p in $ast.ParamBlock.Parameters) {
        if ($p.DefaultValue -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { continue }
        $name = $p.Name.VariablePath.UserPath
        $value = $p.DefaultValue.Value.TrimEnd('/')
        if ($name -ceq 'Project') { $labels.Add($value) }
        if ($expected.ContainsKey($name) -and $value -cne $expected[$name]) { $stale.Add("$($c.Kit) has `$$name = '$value', and this project needs '$($expected[$name])'") }
    }
}
if (@($labels | Sort-Object -Unique -CaseSensitive).Count -gt 1) { $stale.Add("the seat scripts disagree on `$Project: $($labels -join ', ')") }
if ($stale.Count -gt 0) { Exit-Setup "a seat script still has another project's default; set it in the resolved copy (setup skill step 2) and re-run: $($stale -join '; ')" }
Write-Line "   ok   the seat scripts carry this project's values"

# One rules file (SEATROT SEAT-002). A second one would tell the supervisor and
# the coding agents different things, so an existing CLAUDE.md is the operator's
# to settle, and names that differ only in case would be one file on Windows.
$import = "@$($rules.Target)"
$rulesLimit = 24000
foreach ($name in (Invoke-Git -GitArgs @('ls-tree', '--name-only', "refs/heads/$MainBranch")).Out) {
    foreach ($want in @($rules.Target, $importTarget)) {
        if ($name -ieq $want -and $name -cne $want) { Exit-Setup "'$MainBranch' has $name; rename it to $want before setup" }
    }
}
foreach ($own in @($importTarget, ".claude/$importTarget")) {
    if (-not (Test-OnMain $own)) { continue }
    $text = ((Invoke-Git -GitArgs @('show', "refs/heads/${MainBranch}:$own")).Out -join "`n").Trim()
    if ($own -cne $importTarget -or $text -cne $import) {
        Exit-Setup "'$MainBranch' already has $own with rules of its own. Ask the operator: move its text to $($rules.Target), delete $own, merge that, then run setup again. Setup writes $importTarget itself, holding only $import"
    }
}
$rulesBytes = if (Test-OnMain $rules.Target) { [long](Invoke-Git -GitArgs @('cat-file', '-s', "refs/heads/${MainBranch}:$($rules.Target)")).Out[0] } else { (Get-Item -LiteralPath $rules.Source).Length }
if ($rulesBytes -ge $rulesLimit) { Exit-Setup "$($rules.Target) would hold $rulesBytes bytes; keep it under $rulesLimit, because an agent CLI cuts it off there" }
Write-Line "   ok   one rules file, $($rules.Target), $rulesBytes bytes"

# Worktree paths: a path that exists but is not a registered worktree is a
# refusal, never an overwrite.
$loopAbs = [System.IO.Path]::GetFullPath((Join-Path -Path $repoRoot -ChildPath $WorktreePath)).TrimEnd('\', '/')
$loopRegistered = @($worktrees | Where-Object { $_.Path -eq $loopAbs })
if ($loopRegistered.Count -gt 0) {
    if ($loopRegistered[0].Branch -ne "refs/heads/$LoopBranch") { Exit-Setup "$WorktreePath is a worktree on '$($loopRegistered[0].Branch)', not '$LoopBranch'" }
} elseif (Test-Path -LiteralPath $loopAbs) {
    Exit-Setup "$WorktreePath exists but is not a registered worktree; refusing to overwrite it"
}
$loopBranchExists = (Invoke-Git -GitArgs @('rev-parse', '--verify', '--quiet', "refs/heads/$LoopBranch") -AllowFailure).Code -eq 0
$armBranchExists = (Invoke-Git -GitArgs @('rev-parse', '--verify', '--quiet', "refs/heads/$ArmBranch") -AllowFailure).Code -eq 0
$armAbs = [System.IO.Path]::GetFullPath((Join-Path -Path $repoRoot -ChildPath '.worktrees/arm-gal')).TrimEnd('\', '/')
if (-not $armBranchExists -and (Test-Path -LiteralPath $armAbs)) {
    Exit-Setup ".worktrees/arm-gal exists; it is the arming branch's temporary worktree and must be absent before arming"
}

# ---------------------------------------------------------------------------
# 1. Loop branch, its worktree, the supervisor identity, and the cursor.
# ---------------------------------------------------------------------------
Write-Line "== loop branch $LoopBranch at $WorktreePath"
if ($loopRegistered.Count -gt 0) {
    Write-Line "   skip worktree already registered on $LoopBranch"
} elseif ($loopBranchExists) {
    $null = Invoke-Git -GitArgs @('worktree', 'add', $loopAbs, $LoopBranch)
    Write-Line "   ok   worktree added on the existing $LoopBranch"
} else {
    $null = Invoke-Git -GitArgs @('worktree', 'add', '-b', $LoopBranch, $loopAbs, $MainBranch)
    Write-Line "   ok   $LoopBranch created from $MainBranch"
}

# Per-worktree identity. Without extensions.worktreeConfig, a user.* write in a
# linked worktree lands in the shared config and changes the operator's own
# commits.
if (@((Invoke-Git -GitArgs @('config', '--get', 'extensions.worktreeConfig') -AllowFailure).Out) -notcontains 'true') {
    $null = Invoke-Git -GitArgs @('config', 'extensions.worktreeConfig', 'true')
    Write-Line '   ok   extensions.worktreeConfig enabled'
}
foreach ($pair in @(@('user.name', $PmGitName), @('user.email', $PmGitEmail))) {
    $have = Invoke-Git -GitArgs @('-C', $loopAbs, 'config', '--worktree', '--get', $pair[0]) -AllowFailure
    if ($have.Code -eq 0 -and $have.Out.Count -gt 0 -and $have.Out[0] -ceq $pair[1]) { continue }
    $null = Invoke-Git -GitArgs @('-C', $loopAbs, 'config', '--worktree', $pair[0], $pair[1])
    Write-Line "   ok   $($pair[0]) set in the loop worktree's own config"
}

$cursorAbs = Join-Path -Path $loopAbs -ChildPath $cursorTarget
if ((Invoke-Git -GitArgs @('cat-file', '-e', "refs/heads/${LoopBranch}:$cursorTarget") -AllowFailure).Code -eq 0) {
    Write-Line "   skip cursor $cursorTarget already committed on $LoopBranch; left as it is"
} elseif (Test-Path -LiteralPath $cursorAbs) {
    Exit-Setup "$cursorTarget exists in $WorktreePath but is not committed on $LoopBranch; refusing to overwrite it"
} else {
    $cursor = [ordered]@{
        schema              = 'gal-cursor-v1'
        state               = 'idle'
        current_packet      = $null
        job_id              = $null
        last_job_id         = $null
        branch              = $null
        worktree            = $null
        attempt             = 1
        seats               = [ordered]@{}
        current_seat        = $null
        runs                = @()
        wake_at             = $null
        merge_hold          = [ordered]@{ active = $false }
        lock                = $null
        lock_history        = @()
        queued              = @()
        parked              = @()
        closed_this_tick    = @()
        dec_pending_inbox   = @()
        pending_bookkeeping = @()
        carriage            = $null
        last_tick           = $null
        last_tick_result    = 'armed by setup-loop; no tick has run'
        notes               = ''
    }
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cursorAbs)
    [System.IO.File]::WriteAllText($cursorAbs, (($cursor | ConvertTo-Json -Depth 5) + "`n"), [System.Text.UTF8Encoding]::new($false))
    $null = Invoke-Git -GitArgs @('-C', $loopAbs, 'add', '--', $cursorTarget)
    $null = Invoke-Git -GitArgs @('-C', $loopAbs, 'commit', '-q', '-m', 'cursor: armed by setup-loop')
    Write-Line "   ok   cursor committed on $LoopBranch; an empty queue makes the gatekeeper fire, the intended fail-open start"
}

# ---------------------------------------------------------------------------
# 2. Arming branch: everything the manifest places on main, never merged here.
# ---------------------------------------------------------------------------
Write-Line "== arming branch $ArmBranch"
if ($armBranchExists) {
    Write-Line "   skip $ArmBranch already exists; left as it is"
} else {
    $null = Invoke-Git -GitArgs @('worktree', 'add', '-b', $ArmBranch, $armAbs, $MainBranch)
    try {
        foreach ($c in $copies) {
            if ($c.Kind -eq 'rules' -and (Test-OnMain $c.Target)) { Write-Line "   note $($c.Target) is already on $MainBranch; left as it is. Compare it with $($c.Source) and add what it lacks"; continue }
            if (Test-OnMain $c.Target) { Write-Line "   skip $($c.Target) is already on $MainBranch; left as it is"; continue }
            $dst = Join-Path -Path $armAbs -ChildPath $c.Target
            $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst)
            if ($c.Kind -eq 'ledger') {
                $ledger = [System.IO.File]::ReadAllText($c.Source).TrimEnd() + "`n`n---`n`n## $ProjectName decisions`n`nThe project's own entries are numbered from one below, as D followed by two digits, in the format above. Cite a GAL entry by id where a project decision applies one.`n"
                [System.IO.File]::WriteAllText($dst, $ledger, [System.Text.UTF8Encoding]::new($false))
            } else {
                Copy-Item -LiteralPath $c.Source -Destination $dst
            }
            Write-Line "   ok   $($c.Kit) to $($c.Target)"
        }

        if (Test-OnMain $importTarget) {
            Write-Line "   skip $importTarget already imports $($rules.Target)"
        } else {
            [System.IO.File]::WriteAllText((Join-Path -Path $armAbs -ChildPath $importTarget), "$import`n", [System.Text.UTF8Encoding]::new($false))
            Write-Line "   ok   $importTarget, holding only $import"
        }

        if (Test-OnMain $queueTarget) {
            Write-Line "   skip $queueTarget is already on $MainBranch; left as it is"
        } else {
            $queueAbs = Join-Path -Path $armAbs -ChildPath $queueTarget
            $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $queueAbs)
            $queue = "# ${ProjectName}: pending operator decisions`n`nAppend-only intake (GAL-D15). The supervisor parks a question here with its`ncontext, options and a recommendation. An item is closed by the entry in`n``$LedgerPath`` that answers it, never by editing this file. A correction is`nappended beside the entry it corrects.`n`n<!-- entries below; newest last -->`n"
            [System.IO.File]::WriteAllText($queueAbs, $queue, [System.Text.UTF8Encoding]::new($false))
            Write-Line "   ok   empty decision queue at $queueTarget"
        }

        if ((Invoke-Git -GitArgs @('ls-tree', '--name-only', $MainBranch, "$receiptsTarget/")).Out.Count -gt 0) {
            Write-Line "   skip $receiptsTarget already holds files on $MainBranch"
        } else {
            $keep = Join-Path -Path (Join-Path -Path $armAbs -ChildPath $receiptsTarget) -ChildPath '.gitkeep'
            $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $keep)
            [System.IO.File]::WriteAllText($keep, '')
            Write-Line "   ok   receipts directory $receiptsTarget"
        }

        if ((Test-OnMain $pinnedTarget) -or (Test-OnMain $pinsTarget)) {
            Write-Line "   skip the tick prompt is already pinned on $MainBranch; re-pin it as the setup skill's re-signing section says"
        } else {
            & $pinScript -Pin -Source $tickSource -Root $armAbs -Name 'tick' -PromptPath $pinnedTarget -PinsPath $pinsTarget
            if ($LASTEXITCODE -ne 0) { Exit-Setup "prompt-pin refused the tick prompt (exit $LASTEXITCODE)" }
            Write-Line "   ok   tick prompt pinned at $pinnedTarget, its pin in $pinsTarget"
        }

        $ignorePath = Join-Path -Path $armAbs -ChildPath '.gitignore'
        $ignoreText = if (Test-Path -LiteralPath $ignorePath) { [System.IO.File]::ReadAllText($ignorePath) } else { '' }
        $present = @($ignoreText -split "`r?`n" | ForEach-Object { $_.Trim() })
        $missing = @(@($manifest.gitignore) | Where-Object { $present -notcontains $_ })
        if ($missing.Count -gt 0) {
            if ($ignoreText.Length -gt 0 -and -not $ignoreText.EndsWith("`n")) { $ignoreText += "`n" }
            [System.IO.File]::WriteAllText($ignorePath, $ignoreText + (($missing -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
            Write-Line "   ok   .gitignore gains $($missing -join ' ')"
        }

        $null = Invoke-Git -GitArgs @('-C', $armAbs, 'add', '-A')
        if ((Invoke-Git -GitArgs @('-C', $armAbs, 'diff', '--cached', '--quiet') -AllowFailure).Code -eq 0) {
            Write-Line "   note nothing to add; $ArmBranch equals $MainBranch"
        } else {
            $null = Invoke-Git -GitArgs @('-C', $armAbs, '-c', "user.name=$PmGitName", '-c', "user.email=$PmGitEmail", 'commit', '-q', '-m', "ops: arm the governed agent loop for $ProjectName")
            Write-Line "   ok   committed on $ArmBranch as $PmGitName"
        }
    } finally {
        $null = Invoke-Git -GitArgs @('worktree', 'remove', '--force', $armAbs) -AllowFailure
    }
}

Write-Line ''
Write-Line "Arming branch $ArmBranch is not merged. Review it and merge through your own gate before the first tick."
Write-Line 'Next: create the scheduled tasks from the table in step 4 of the setup skill.'
exit 0
