# The gate template against scratch repositories in TestDrive. The template runs
# in-process from its kit path, outside the scratch tree, with a steps file that
# substitutes the reference's cargo suite for commands with known outcomes.
# Every receipt produced here is validated against gate-receipt.schema.json.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $gate = Join-Path $root 'scripts/gate.template.ps1'
  $schemaPath = Join-Path $root 'protocol/gate-receipt.schema.json'
  $receiptsPrefix = 'docs/gate-receipts/'

  function Invoke-Git([string] $Repo) {
    & git -C $Repo -c core.autocrlf=false -c user.name=gate-test -c user.email=gate-test@example.invalid @args 2>$null
  }

  # A committed tree with a path holding a space and a non-ASCII path.
  function New-ScratchRepo([string] $Name) {
    $dir = Join-Path $TestDrive $Name
    $null = New-Item -ItemType Directory -Path $dir
    Invoke-Git $dir init -q
    $files = [ordered]@{
      'README.md'                    = "scratch`n"
      'dir with space/file one.txt'  = "one`n"
      "na$([char]0x00EF)ve/caf$([char]0x00E9).txt" = "two`n"
      'docs/gate-receipts/.gitkeep'  = ''
    }
    foreach ($k in $files.Keys) {
      $p = Join-Path $dir $k
      $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p)
      [System.IO.File]::WriteAllText($p, $files[$k])
    }
    Invoke-Git $dir add -A
    Invoke-Git $dir commit -q -m 'scratch'
    return $dir
  }

  # A steps file: each step is @{ name; blocking; run; kind (optional) }.
  function New-StepsFile([string] $Name, [hashtable[]] $Steps) {
    $path = Join-Path $TestDrive "$Name.psd1"
    $items = foreach ($s in $Steps) {
      $kind = if ($s.ContainsKey('kind')) { "; kind = '$($s.kind)'" } else { '' }
      "    @{ name = '$($s.name)'; blocking = `$$($s.blocking.ToString().ToLowerInvariant())$kind; run = '$($s.run.Replace("'", "''"))' }"
    }
    [System.IO.File]::WriteAllText($path, "@{`n  Steps = @(`n$($items -join "`n")`n  )`n}`n")
    return $path
  }

  function Invoke-Gate {
    param([string] $Repo, [hashtable] $Params = @{}, [hashtable] $Environment = @{})
    $vars = @{ GAL_ROLE = 'supervisor'; GAL_IDENTITY = 'gate-test'; GAL_JOB_ID = $null; GAL_PACKET = $null; GAL_UNIT = $null; GAL_UNIT_CLOSES = $null; TEST_DATABASE_URL = 'postgres://gate-test.invalid/db' }
    foreach ($k in $Environment.Keys) { $vars[$k] = $Environment[$k] }
    $p = @{ ToolchainName = '' }
    foreach ($k in $Params.Keys) { $p[$k] = $Params[$k] }
    $saved = @{}
    foreach ($k in $vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $vars[$k]) }
    Push-Location -LiteralPath $Repo
    try {
      $out = & $gate @p *>&1 | Out-String
      $code = $LASTEXITCODE
    } finally {
      Pop-Location
      foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    if ($out -notmatch 'receipt=([0-9a-f]{12})') { throw "gate wrote no receipt line: $out" }
    $id = $Matches[1]
    $text = [System.IO.File]::ReadAllText((Join-Path $Repo "$receiptsPrefix$id.json"))
    [pscustomobject]@{ Exit = $code; Output = $out; Id = $id; Text = $text; Receipt = ($text | ConvertFrom-Json) }
  }

  # Independent of the template: its own filter, sort and hash calls.
  function Get-IndependentHash([string] $Repo) {
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in @(Invoke-Git $Repo ls-files -s)) {
      $path = $l.Split("`t", 2)[1]
      if (-not $path.StartsWith($receiptsPrefix, [StringComparison]::Ordinal)) { $lines.Add($l) }
    }
    $lines.Sort([StringComparer]::Ordinal)
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes([string]::Join("`n", $lines))
    return [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
  }

  function Test-Receipt([string] $Text) {
    Test-Json -Json $Text -SchemaFile $schemaPath -ErrorAction SilentlyContinue
  }

  $passSteps = New-StepsFile 'pass' @(@{ name = 'git-version'; blocking = $true; run = '& git --version' })
}

Describe 'Gate binding' {

  It 'binds the staged manifest exactly as an independent implementation does (AC-P07-1)' {
    $repo = New-ScratchRepo 'bind'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 0
    $r.Receipt.all_passed | Should -BeTrue
    $r.Receipt.binds_commit | Should -BeTrue
    $r.Receipt.bound_tree_hash | Should -Be (Get-IndependentHash $repo)
    $r.Receipt.receipt_id | Should -Be $r.Receipt.bound_tree_hash.Substring(0, 12)
    @(Invoke-Git $repo ls-files) -join "`n" | Should -Match 'dir with space/file one.txt'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'keeps the binding when a receipt is committed into the receipts directory (AC-P07-2)' {
    $repo = New-ScratchRepo 'commit-receipt'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    Invoke-Git $repo add -- "$receiptsPrefix$($r.Id).json"
    Invoke-Git $repo commit -q -m 'gate receipt'
    Get-IndependentHash $repo | Should -Be $r.Receipt.bound_tree_hash
  }

  It 'emits binds_commit null, never false, when the staged tree is not HEAD (AC-P07-4, negative control)' {
    $repo = New-ScratchRepo 'staged'
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "changed`n")
    Invoke-Git $repo add README.md
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Exit | Should -Be 1
    $r.Text | Should -Match '"binds_commit":\s*null'
    $r.Receipt.preconditions.staged_matches_head | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate quoted receipts paths (fix plan A2)' {

  BeforeAll {
    # Force git's default quoting whatever the host config says, and keep the
    # safe.directory entry the test host may rely on.
    $quoting = @{ GIT_CONFIG_COUNT = '2'; GIT_CONFIG_KEY_0 = 'safe.directory'; GIT_CONFIG_VALUE_0 = '*'; GIT_CONFIG_KEY_1 = 'core.quotePath'; GIT_CONFIG_VALUE_1 = 'true' }
  }

  It 'passes a quoted path outside the receipts directory' {
    $repo = New-ScratchRepo 'quoted-outside'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } $quoting
    $r.Exit | Should -Be 0
    $r.Receipt.preconditions.receipts_paths_unquoted | Should -BeTrue
  }

  It 'fails closed on a quoted path inside the receipts directory (negative control)' {
    $repo = New-ScratchRepo 'quoted-inside'
    $p = Join-Path $repo "docs/gate-receipts/caf$([char]0x00E9).json"
    [System.IO.File]::WriteAllText($p, "{}`n")
    Invoke-Git $repo add -A
    Invoke-Git $repo commit -q -m 'quoted receipt'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } $quoting
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.receipts_paths_unquoted | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate steps' {

  It 'fails a cmdlet-only step listed as native, even after a native step exited 0 (AC-P07-3, negative control)' {
    $repo = New-ScratchRepo 'cmdlet-native'
    $steps = New-StepsFile 'cmdlet-native' @(
      @{ name = 'git-version'; blocking = $true; run = '& git --version' }
      @{ name = 'cmdlet-only'; blocking = $true; run = 'Get-Date | Out-Null' }
    )
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1
    $step = $r.Receipt.steps | Where-Object { $_.name -eq 'cmdlet-only' }
    $step.passed | Should -BeFalse
    $step.exit_code | Should -BeNullOrEmpty
    $step.note | Should -Be 'no native command ran'
    $r.Receipt.gating_steps_failed | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'passes the same step when it declares kind cmdlet (control)' {
    $repo = New-ScratchRepo 'cmdlet-declared'
    $steps = New-StepsFile 'cmdlet-declared' @(@{ name = 'cmdlet-only'; blocking = $true; kind = 'cmdlet'; run = 'Get-Date | Out-Null' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 0
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails a native step that exits non-zero, and records its code' {
    $repo = New-ScratchRepo 'native-fail'
    $steps = New-StepsFile 'native-fail' @(@{ name = 'bad-ref'; blocking = $true; run = '& git rev-parse --verify --quiet refs/heads/no-such-branch' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1
    ($r.Receipt.steps | Where-Object { $_.name -eq 'bad-ref' }).exit_code | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails the run when a step leaves the working tree dirty (stable_during_run)' {
    $repo = New-ScratchRepo 'dirty-end'
    $steps = New-StepsFile 'dirty-end' @(@{ name = 'leaks-a-file'; blocking = $true; run = 'Set-Content -LiteralPath leak.txt -Value x; & git --version' })
    $r = Invoke-Gate $repo @{ StepsFile = $steps }
    $r.Exit | Should -Be 1
    $r.Receipt.stable_during_run | Should -BeFalse
    $r.Receipt.all_passed | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate preconditions and fields' {

  It 'fails closed when GAL_ROLE is unset, and omits the role (AC-P07-6, negative control)' {
    $repo = New-ScratchRepo 'no-role'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_ROLE = $null }
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.role_declared | Should -BeFalse
    $r.Receipt.generated_by.PSObject.Properties.Name | Should -Not -Contain 'role'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'records a declared role and the packet' {
    $repo = New-ScratchRepo 'role-packet'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_ROLE = 'operator'; GAL_PACKET = 'PKT-042'; GAL_JOB_ID = 'job-7' }
    $r.Receipt.generated_by.role | Should -Be 'operator'
    $r.Receipt.generated_by.job_id | Should -Be 'job-7'
    $r.Receipt.packet | Should -Be 'PKT-042'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'records the plan unit and whether the packet closes it (GAL-D44)' {
    $repo = New-ScratchRepo 'unit-closes'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_PACKET = 'PKT-043'; GAL_UNIT = 'U-7'; GAL_UNIT_CLOSES = 'true' }
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Receipt.unit | Should -Be 'U-7'
    $r.Receipt.closes_unit | Should -BeTrue
    $r.Receipt.preconditions.unit_declared_well | Should -BeTrue
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'writes null unit fields when no unit is declared (GAL-D44)' {
    $repo = New-ScratchRepo 'unit-none'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps } @{ GAL_PACKET = 'PKT-044' }
    $r.Exit | Should -Be 0 -Because $r.Output
    $r.Receipt.PSObject.Properties.Name | Should -Contain 'unit'
    $r.Receipt.unit | Should -BeNullOrEmpty
    $r.Receipt.closes_unit | Should -BeNullOrEmpty
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails closed on a unit with no closes value, a closes value with no unit, or a malformed unit id (GAL-D44, negative control)' {
    $cases = @(
      @{ GAL_UNIT = 'U-7'; GAL_UNIT_CLOSES = $null }
      @{ GAL_UNIT = $null; GAL_UNIT_CLOSES = 'true' }
      @{ GAL_UNIT = 'u-7'; GAL_UNIT_CLOSES = 'false' }
      @{ GAL_UNIT = 'U-7'; GAL_UNIT_CLOSES = 'yes' }
    )
    $n = 0
    foreach ($c in $cases) {
      $n++
      $repo = New-ScratchRepo "unit-bad-$n"
      $r = Invoke-Gate $repo @{ StepsFile = $passSteps } $c
      $r.Exit | Should -Be 1 -Because "case $n must fail closed"
      $r.Receipt.preconditions.unit_declared_well | Should -BeFalse
      $r.Receipt.unit | Should -BeNullOrEmpty
      Test-Receipt $r.Text | Should -BeTrue
    }
  }

  It 'records a channel pin as matching, with pin_kind channel (AC-P07-7)' {
    $repo = New-ScratchRepo 'channel'
    [System.IO.File]::WriteAllText((Join-Path $repo 'rust-toolchain.toml'), "[toolchain]`nchannel = `"stable`"`n")
    Invoke-Git $repo add rust-toolchain.toml
    Invoke-Git $repo commit -q -m 'pin'
    $fake = Join-Path $TestDrive 'fakec.ps1'
    [System.IO.File]::WriteAllText($fake, "'fakec 1.95.0'`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; ToolchainName = $fake; ToolchainPinFile = 'rust-toolchain.toml' }
    $r.Exit | Should -Be 0
    $r.Receipt.toolchain.matches_pin | Should -BeTrue
    $r.Receipt.toolchain.pin_kind | Should -Be 'channel'
    $r.Receipt.toolchain.version | Should -Be '1.95.0'
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails a version pin the toolchain does not match (control for the channel case)' {
    $repo = New-ScratchRepo 'version-pin'
    [System.IO.File]::WriteAllText((Join-Path $repo 'rust-toolchain.toml'), "[toolchain]`nchannel = `"1.94.0`"`n")
    Invoke-Git $repo add rust-toolchain.toml
    Invoke-Git $repo commit -q -m 'pin'
    $fake = Join-Path $TestDrive 'fakec-version.ps1'
    [System.IO.File]::WriteAllText($fake, "'fakec 1.95.0'`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; ToolchainName = $fake; ToolchainPinFile = 'rust-toolchain.toml' }
    $r.Exit | Should -Be 1
    $r.Receipt.toolchain.pin_kind | Should -Be 'version'
    $r.Receipt.toolchain.matches_pin | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'records the database count when a probe is given (LOOP-16)' {
    $repo = New-ScratchRepo 'db-count'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; RecordDatabaseCount = { 7 } }
    $r.Exit | Should -Be 0
    $r.Receipt.database_count | Should -Be 7
    $r.Receipt.preconditions.database_count_recorded | Should -BeTrue
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'fails closed when the database count probe throws (negative control)' {
    $repo = New-ScratchRepo 'db-count-fail'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps; RecordDatabaseCount = { throw 'server unreachable' } }
    $r.Exit | Should -Be 1
    $r.Receipt.preconditions.database_count_recorded | Should -BeFalse
    Test-Receipt $r.Text | Should -BeTrue
  }
}

Describe 'Gate working-tree parse' {

  It 'counts a staged rename of paths with spaces as dirty' {
    $repo = New-ScratchRepo 'rename'
    Invoke-Git $repo mv -- 'dir with space/file one.txt' 'dir with space/file two.txt'
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Receipt.working_tree_dirty | Should -BeTrue
    $r.Exit | Should -Be 1
    Test-Receipt $r.Text | Should -BeTrue
  }

  It 'ignores an untracked file inside the receipts directory' {
    $repo = New-ScratchRepo 'receipts-untracked'
    [System.IO.File]::WriteAllText((Join-Path $repo "${receiptsPrefix}old-review.md"), "review`n")
    $r = Invoke-Gate $repo @{ StepsFile = $passSteps }
    $r.Receipt.working_tree_dirty | Should -BeFalse
    $r.Exit | Should -Be 0
    Test-Receipt $r.Text | Should -BeTrue
  }
}
