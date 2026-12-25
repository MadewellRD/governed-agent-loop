# The seat pool in the cursor (GAL-D47): cursors written before it still validate,
# each seat status carries exactly the fields it needs, every status change in the
# spec's table is a valid cursor before and after, runs are complete or open but
# never half written, and a three-run cursor survives the tick's round trip.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $schemaPath = Join-Path $root 'protocol/loop-state.schema.json'
  $fixture = Join-Path $root 'tests/cursor-three-runs.fixture.json'
  $text = [System.IO.File]::ReadAllText($fixture).Replace("`r`n", "`n")

  function ConvertTo-Cursor($Object) { (ConvertTo-Json -InputObject $Object -Depth 10).Replace("`r`n", "`n") + "`n" }
  function Test-Cursor([string] $Json) { Test-Json -Json $Json -SchemaFile $schemaPath -ErrorAction SilentlyContinue }
  function Get-Cursor { $text | ConvertFrom-Json -AsHashtable }
  function New-Status([string] $Status) {
    switch ($Status) {
      'ready' { [ordered]@{ status = 'ready'; cooldown_until = $null; cooldown_source = $null; reason = $null; usage = $null } }
      'cooling' { [ordered]@{ status = 'cooling'; cooldown_until = '2026-12-28T09:00:00Z'; cooldown_source = 'vendor'; reason = 'quota: weekly window full'; usage = $null } }
      'disabled' { [ordered]@{ status = 'disabled'; cooldown_until = $null; cooldown_source = $null; reason = 'auth: the login was refused'; usage = $null } }
    }
  }
}

Describe 'Seat pool in the cursor (SEAT-020, SEAT-021)' {

  It 'accepts a cursor from before the seat pool, and one with it' {
    $old = Get-Cursor
    foreach ($k in 'seats', 'current_seat', 'runs', 'wake_at') { $old.Remove($k) }
    Test-Cursor (ConvertTo-Cursor $old) | Should -BeTrue
    Test-Cursor $text | Should -BeTrue
  }

  It 'accepts the change from <From> to <To>' -ForEach @(
    @{ From = 'ready'; To = 'cooling' }
    @{ From = 'ready'; To = 'disabled' }
    @{ From = 'cooling'; To = 'ready' }
    @{ From = 'disabled'; To = 'ready' }
  ) {
    $c = Get-Cursor
    $c.seats['codex-b'] = New-Status $From
    Test-Cursor (ConvertTo-Cursor $c) | Should -BeTrue
    $c.seats['codex-b'].status = $To
    Test-Cursor (ConvertTo-Cursor $c) | Should -BeFalse -Because 'changing the word alone leaves the old state''s fields behind'
    $c.seats['codex-b'] = New-Status $To
    Test-Cursor (ConvertTo-Cursor $c) | Should -BeTrue
  }

  It 'refuses <Case> (negative control)' -ForEach @(
    @{ Case = 'a cooling seat with no time'; Edit = { param($c) $c.seats['codex-a'].cooldown_until = $null } }
    @{ Case = 'a cooling seat that does not say where its time came from'; Edit = { param($c) $c.seats['codex-a'].cooldown_source = $null } }
    @{ Case = 'an unknown status'; Edit = { param($c) $c.seats['codex-a'].status = 'resting' } }
    @{ Case = 'a login in the cursor'; Edit = { param($c) $c.seats['codex-a']['credential'] = 'volume:gal-seat-codex-a' } }
    @{ Case = 'a seat id that is an address'; Edit = { param($c) $c.seats['someone@example.invalid'] = $c.seats['codex-a'] } }
    @{ Case = 'usage with no read time'; Edit = { param($c) $c.seats['codex-a'].usage.Remove('read_at') } }
    @{ Case = 'a current seat that is not a seat id'; Edit = { param($c) $c.current_seat = 'Codex A' } }
  ) {
    $c = Get-Cursor
    & $Edit $c
    Test-Cursor (ConvertTo-Cursor $c) | Should -BeFalse
  }
}

Describe 'Runs in the cursor (SEAT-022, SEAT-114)' {

  It 'round-trips a three-run cursor byte for byte, as the tick writes it (GAL-D19)' {
    $object = $text | ConvertFrom-Json
    @($object.runs).Count | Should -Be 3
    ConvertTo-Cursor $object | Should -BeExactly $text
  }

  It 'loses the runs when the depth is too small, so the byte comparison is what protects them (negative control)' {
    $object = $text | ConvertFrom-Json
    ((ConvertTo-Json -InputObject $object -Depth 2 -WarningAction SilentlyContinue).Replace("`r`n", "`n") + "`n") | Should -Not -BeExactly $text
  }

  It 'refuses <Case> (negative control)' -ForEach @(
    @{ Case = 'a run with no effort'; Edit = { param($c) $c.runs[0].Remove('effort') } }
    @{ Case = 'a run with no model'; Edit = { param($c) $c.runs[0].Remove('model') } }
    @{ Case = 'a short tip'; Edit = { param($c) $c.runs[0].tip_before = 'd6fad25' } }
    @{ Case = 'an outcome on a run that has not ended'; Edit = { param($c) $c.runs[2].outcome = 'ended' } }
    @{ Case = 'an ended run with no outcome'; Edit = { param($c) $c.runs[0].outcome = $null } }
    @{ Case = 'an outcome nobody defined'; Edit = { param($c) $c.runs[0].outcome = 'tired' } }
    @{ Case = 'a checkpoint outside refs/gal'; Edit = { param($c) $c.runs[0].checkpoint_ref = 'refs/heads/main' } }
  ) {
    $c = Get-Cursor
    & $Edit $c
    Test-Cursor (ConvertTo-Cursor $c) | Should -BeFalse
  }
}
