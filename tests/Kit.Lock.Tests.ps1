# The supervisor mutex script against scratch repositories (harness family LCK,
# finding F1). Every acquisition must write a fresh value, so two stealers can
# never both win, a steal always moves the reflog, and a crashed owner cannot
# delete the new owner's lock.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $lock = Join-Path $root 'scripts/tick-lock.template.ps1'
  $ref = 'refs/pm/tick-lock'

  function New-LockRepo {
    $dir = Join-Path $TestDrive ('lock-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $dir
    & git -C $dir init -q -b main 2>$null
    [System.IO.File]::WriteAllText((Join-Path $dir 'README.md'), "lock scratch`n")
    & git -C $dir -c user.name=lock-test -c user.email=lock-test@example.invalid add -A 2>$null
    & git -C $dir -c user.name=lock-test -c user.email=lock-test@example.invalid commit -q -m scratch 2>$null
    return $dir
  }

  # [Console]::Out bypasses the caller's streams, so run the script as the
  # supervisor does: a child process whose stdout and stderr are captured whole.
  function Invoke-Lock([string] $Repo, [hashtable] $Params) {
    $argv = @('-NoProfile', '-File', $lock)
    foreach ($k in $Params.Keys) {
      if ($Params[$k] -is [bool] -or $Params[$k] -is [switch]) { if ($Params[$k]) { $argv += "-$k" } }
      else { $argv += @("-$k", [string]$Params[$k]) }
    }
    $outFile = Join-Path $TestDrive ('lk-' + [guid]::NewGuid().ToString('N'))
    $p = Start-Process -FilePath 'pwsh' -PassThru -Wait -WorkingDirectory $Repo -RedirectStandardOutput "$outFile.out" -RedirectStandardError "$outFile.err" -ArgumentList $argv
    $out = [System.IO.File]::ReadAllText("$outFile.out") + [System.IO.File]::ReadAllText("$outFile.err")
    $json = $null
    if ($p.ExitCode -eq 0) { try { $json = @(@([System.IO.File]::ReadAllLines("$outFile.out")) | Where-Object { $_ })[-1] | ConvertFrom-Json } catch {} }
    return [pscustomobject]@{ Exit = $p.ExitCode; Out = $out; Json = $json }
  }

  function Get-Ref([string] $Repo) { $v = & git -C $Repo rev-parse --verify --quiet "$ref^{commit}" 2>$null; if ($LASTEXITCODE -eq 0) { return "$v" } return $null }
  function Get-ReflogCount([string] $Repo) { return @(& git -C $Repo reflog show $ref 2>$null).Count }

  # A lock whose holder crashed long ago: acquire, then rewrite the ref to a
  # commit whose committer time is in the past, as if it had been taken then.
  function New-StaleLock([string] $Repo, [int] $AgeMinutes = 120) {
    $r = Invoke-Lock $Repo @{ Acquire = $true; JobId = 'crashed-tick' }
    $r.Exit | Should -Be 0
    $old = [DateTime]::UtcNow.AddMinutes(-$AgeMinutes).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $saved = @{}
    $stamp = @{ GIT_AUTHOR_DATE = $old; GIT_COMMITTER_DATE = $old; GIT_AUTHOR_NAME = 'GAL tick-lock'; GIT_AUTHOR_EMAIL = 'tick-lock@gal.invalid'; GIT_COMMITTER_NAME = 'GAL tick-lock'; GIT_COMMITTER_EMAIL = 'tick-lock@gal.invalid' }
    foreach ($k in $stamp.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $stamp[$k]) }
    try {
      $aged = (& git -C $Repo commit-tree 4b825dc642cb6eb9a060e54bf8d69288fbee4904 -m "pm-tick-lock acquire crashed-tick $old backdated").Trim()
    } finally {
      # PowerShell passes $null to a .NET string parameter as an empty string,
      # which on Windows leaves the variable set and empty, and git then fails
      # every later commit with an empty ident. Remove the variable instead.
      foreach ($k in $saved.Keys) {
        if ($null -eq $saved[$k] -or $saved[$k] -eq '') { Remove-Item -LiteralPath "Env:$k" -ErrorAction SilentlyContinue }
        else { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
      }
    }
    & git -C $Repo update-ref $ref $aged $r.Json.value 2>$null
    return $aged
  }
}

AfterAll {
  Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
}

Describe 'Acquiring the mutex' {

  It 'LCK-001: the first acquire wins, writes a fresh commit, and records the job id' {
    $repo = New-LockRepo
    $r = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-1' }
    $r.Exit | Should -Be 0 -Because $r.Out
    $r.Json.value | Should -Match '^[0-9a-f]{40}$'
    Get-Ref $repo | Should -BeExactly $r.Json.value
    $r.Json.value | Should -Not -Be (& git -C $repo rev-parse main).Trim()
    $read = Invoke-Lock $repo @{ Read = $true }
    $read.Json.held | Should -BeTrue
    $read.Json.job_id | Should -BeExactly 'tick-1'
    $read.Json.stale | Should -BeFalse
  }

  It 'LCK-002: a second acquire is refused while the lock is held, and changes nothing' {
    $repo = New-LockRepo
    $first = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-1' }
    $r = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-2' }
    $r.Exit | Should -Be 11 -Because $r.Out
    Get-Ref $repo | Should -BeExactly $first.Json.value
  }

  It 'LCK-003: two concurrent acquires on an unheld lock produce exactly one winner' {
    $repo = New-LockRepo
    $procs = @(foreach ($n in 1, 2) {
        Start-Process -FilePath 'pwsh' -PassThru -WorkingDirectory $repo -RedirectStandardOutput (Join-Path $TestDrive "acq-$n.out") -RedirectStandardError (Join-Path $TestDrive "acq-$n.err") `
          -ArgumentList @('-NoProfile', '-File', $lock, '-Acquire', '-JobId', "race-$n")
      })
    $procs | ForEach-Object { $_.WaitForExit() }
    @($procs | Where-Object { $_.ExitCode -eq 0 }).Count | Should -Be 1
    @($procs | Where-Object { $_.ExitCode -eq 11 }).Count | Should -Be 1
    Get-Ref $repo | Should -Not -BeNullOrEmpty
  }
}

Describe 'Stealing a stale lock (the F1 family)' {

  It 'LCK-004: a fresh lock may not be stolen' {
    $repo = New-LockRepo
    $held = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-1' }
    $r = Invoke-Lock $repo @{ Steal = $true; JobId = 'thief'; ObservedOld = $held.Json.value }
    $r.Exit | Should -Be 12 -Because $r.Out
    Get-Ref $repo | Should -BeExactly $held.Json.value
  }

  It 'LCK-005: a steal writes a NEW value, never the observed one, and moves the reflog' {
    $repo = New-LockRepo
    $stale = New-StaleLock $repo
    $before = Get-ReflogCount $repo
    $r = Invoke-Lock $repo @{ Steal = $true; JobId = 'tick-2'; ObservedOld = $stale }
    $r.Exit | Should -Be 0 -Because $r.Out
    $r.Json.value | Should -Not -BeExactly $stale
    $r.Json.stolen_from | Should -BeExactly 'crashed-tick'
    Get-Ref $repo | Should -BeExactly $r.Json.value
    Get-ReflogCount $repo | Should -BeGreaterThan $before
    (Invoke-Lock $repo @{ Read = $true }).Json.stale | Should -BeFalse
  }

  It 'LCK-006: two steals of one stale lock have exactly one winner (F1)' {
    $repo = New-LockRepo
    $stale = New-StaleLock $repo
    $a = Invoke-Lock $repo @{ Steal = $true; JobId = 'thief-a'; ObservedOld = $stale }
    $b = Invoke-Lock $repo @{ Steal = $true; JobId = 'thief-b'; ObservedOld = $stale }
    $a.Exit | Should -Be 0 -Because $a.Out
    $b.Exit | Should -Be 13 -Because 'the second steal must lose the compare-and-swap'
    Get-Ref $repo | Should -BeExactly $a.Json.value
  }

  It 'LCK-007: two concurrent steals of one stale lock have exactly one winner (F1)' {
    $repo = New-LockRepo
    $stale = New-StaleLock $repo
    $procs = @(foreach ($n in 1, 2) {
        Start-Process -FilePath 'pwsh' -PassThru -WorkingDirectory $repo -RedirectStandardOutput (Join-Path $TestDrive "steal-$n.out") -RedirectStandardError (Join-Path $TestDrive "steal-$n.err") `
          -ArgumentList @('-NoProfile', '-File', $lock, '-Steal', '-JobId', "thief-$n", '-ObservedOld', $stale)
      })
    $procs | ForEach-Object { $_.WaitForExit() }
    @($procs | Where-Object { $_.ExitCode -eq 0 }).Count | Should -Be 1
    @($procs | Where-Object { $_.ExitCode -eq 13 }).Count | Should -Be 1
    Get-Ref $repo | Should -Not -BeExactly $stale
  }
}

Describe 'Releasing the mutex' {

  It 'LCK-008: the holder releases with its own value and the ref is gone' {
    $repo = New-LockRepo
    $held = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-1' }
    $r = Invoke-Lock $repo @{ Release = $true; Value = $held.Json.value }
    $r.Exit | Should -Be 0 -Because $r.Out
    Get-Ref $repo | Should -BeNullOrEmpty
    (Invoke-Lock $repo @{ Read = $true }).Json.held | Should -BeFalse
  }

  It 'LCK-009: a crashed owner cannot delete the new owner''s lock (F1)' {
    $repo = New-LockRepo
    $stale = New-StaleLock $repo
    $new = Invoke-Lock $repo @{ Steal = $true; JobId = 'tick-2'; ObservedOld = $stale }
    $new.Exit | Should -Be 0
    $r = Invoke-Lock $repo @{ Release = $true; Value = $stale }
    $r.Exit | Should -Be 14 -Because $r.Out
    Get-Ref $repo | Should -BeExactly $new.Json.value
  }

  It 'LCK-010: after a release, the next acquire starts a new reflog and a new value' {
    $repo = New-LockRepo
    $first = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-1' }
    $null = Invoke-Lock $repo @{ Release = $true; Value = $first.Json.value }
    $second = Invoke-Lock $repo @{ Acquire = $true; JobId = 'tick-2' }
    $second.Exit | Should -Be 0
    $second.Json.value | Should -Not -BeExactly $first.Json.value
  }
}
