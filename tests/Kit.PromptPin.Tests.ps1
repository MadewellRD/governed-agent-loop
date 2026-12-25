# The tick prompt pin (GAL-D45) on scratch repositories: -Pin writes the pinned
# prompt and its pins entry with an independently computed SHA-256, -Verify
# reads both from main by ref and checks a read-back copy, every mismatch fails
# closed, and the tick prompt and protocol both carry the refusal before the
# mutex. Placeholder tokens are assembled at run time so this tracked file holds
# no literal one.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $gitId = @('-c', 'user.name=Kit Test', '-c', 'user.email=kit-test@example.invalid')
  $o = '{' + '{'; $c = '}' + '}'

  # The pin script with its swap-point tokens resolved, as setup leaves it.
  $pinScript = Join-Path $TestDrive 'prompt-pin.ps1'
  $text = [System.IO.File]::ReadAllText((Join-Path $root 'scripts/prompt-pin.template.ps1'))
  $text = $text.Replace($o + 'SP:1:LOOP_HOME' + $c, 'ops/pm').Replace($o + 'SP:1:MAIN' + $c, 'main')
  [System.IO.File]::WriteAllText($pinScript, $text)

  # The kit's tick prompt with every token resolved.
  $tickSource = Join-Path $TestDrive 'tick.prompt.md'
  $tick = [regex]::Replace([System.IO.File]::ReadAllText((Join-Path $root 'prompts/tick.prompt.md')), '\{\{[A-Z_:0-9]+\}\}', 'resolved')
  [System.IO.File]::WriteAllText($tickSource, $tick)

  function Invoke-Pin([string] $Repo, [string[]] $PinArgs) {
    Push-Location $Repo
    try {
      $err = Join-Path $TestDrive ('err-' + [guid]::NewGuid().ToString('N'))
      $out = & pwsh -NoProfile -File $pinScript @PinArgs 2> $err | Out-String
      return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $out; Err = [System.IO.File]::ReadAllText($err) }
    } finally { Pop-Location }
  }

  # A repository whose main holds the pinned tick prompt and its pins file.
  function New-PinnedRepo {
    $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $repo
    & git -C $repo init -q -b main 2>$null
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "scratch`n")
    & git -C $repo add -A 2>$null
    & git -C $repo @gitId commit -q -m 'initial' 2>$null
    & git -C $repo switch -q -c work 2>$null
    $pin = Invoke-Pin $repo @('-Pin', '-Source', $tickSource, '-Root', '.')
    & git -C $repo add -A 2>$null
    & git -C $repo @gitId commit -q -m 'pin the tick prompt' 2>$null
    & git -C $repo update-ref refs/heads/main HEAD 2>$null
    return [pscustomobject]@{ Repo = $repo; Pin = $pin }
  }

  function Save-OnMain([string] $Repo, [string] $Rel, [string] $Text) {
    [System.IO.File]::WriteAllText((Join-Path $Repo $Rel), $Text)
    & git -C $Repo add -A 2>$null
    & git -C $Repo @gitId commit -q -m "change $Rel" 2>$null
    & git -C $Repo update-ref refs/heads/main HEAD 2>$null
  }

  # Independent of the script: its own body split, its own hash call.
  function Get-IndependentPin {
    $t = [System.IO.File]::ReadAllText($tickSource).Replace("`r`n", "`n")
    $i = $t.IndexOf("`n---`n")
    $body = $t.Substring($i + 5).Trim()
    $tmp = Join-Path $TestDrive ('body-' + [guid]::NewGuid().ToString('N'))
    [System.IO.File]::WriteAllBytes($tmp, [System.Text.UTF8Encoding]::new($false).GetBytes($body))
    return (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
  }

  $fx = New-PinnedRepo
  $want = Get-IndependentPin
  $pinnedPath = Join-Path $fx.Repo 'ops/pm/prompts/tick.prompt.md'
}

# Git writes its objects read-only, and the file-level TestDrive teardown does
# not clear that on Windows, so clear it here.
AfterAll {
  Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | ForEach-Object { $_.Attributes = 'Normal' }
}

Describe 'prompt-pin -Pin' {

  It 'writes the pinned prompt ending in its pin line, and the pins entry, with an independently computed SHA-256' {
    $fx.Pin.Exit | Should -Be 0 -Because $fx.Pin.Err
    $fx.Pin.Out | Should -Match "PINNED tick $want"
    $lines = @([System.IO.File]::ReadAllText($pinnedPath).TrimEnd() -split "`n")
    $lines[-1] | Should -BeExactly "PROMPT PIN: $want"
    $pins = [System.IO.File]::ReadAllText((Join-Path $fx.Repo 'ops/pm/prompt-pins.json')) | ConvertFrom-Json
    $pins.schema | Should -Be 'gal-prompt-pins-v1'
    $pins.pins.tick.sha256 | Should -BeExactly $want
  }

  It 'keeps other entries of the pins file when it re-pins' {
    $repo = (New-PinnedRepo).Repo
    $p = Join-Path $repo 'ops/pm/prompt-pins.json'
    $j = [System.IO.File]::ReadAllText($p) | ConvertFrom-Json
    $j.pins | Add-Member -NotePropertyName 'digest' -NotePropertyValue ([pscustomobject]@{ sha256 = ('d' * 64) })
    [System.IO.File]::WriteAllText($p, ($j | ConvertTo-Json -Depth 5))
    (Invoke-Pin $repo @('-Pin', '-Source', $tickSource, '-Root', '.')).Exit | Should -Be 0
    $after = [System.IO.File]::ReadAllText($p) | ConvertFrom-Json
    $after.pins.digest.sha256 | Should -Be ('d' * 64)
    $after.pins.tick.sha256 | Should -BeExactly $want
  }

  It 'refuses a body that still holds a placeholder and writes nothing (negative control)' {
    $repo = Join-Path $TestDrive ('raw-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $repo
    $raw = Join-Path $TestDrive 'raw-tick.prompt.md'
    [System.IO.File]::WriteAllText($raw, "# Stored prompt`n`n---`n`nYou are the supervisor for $($o)PROJECT_NAME$($c).`n")
    $r = Invoke-Pin $repo @('-Pin', '-Source', $raw, '-Root', '.')
    $r.Exit | Should -Be 2
    $r.Err | Should -Match 'placeholders'
    Test-Path -LiteralPath (Join-Path $repo 'ops/pm/prompt-pins.json') | Should -BeFalse
  }
}

Describe 'prompt-pin -Verify' {

  It 'passes on main and prints the pin the tick compares' {
    $r = Invoke-Pin $fx.Repo @('-Verify')
    $r.Exit | Should -Be 0 -Because $r.Err
    $r.Out.Trim() | Should -BeExactly "PIN tick $want"
  }

  It 'passes a read-back copy with CRLF line endings and extra trailing newlines' {
    $copy = Join-Path $TestDrive 'readback-crlf.md'
    [System.IO.File]::WriteAllText($copy, ([System.IO.File]::ReadAllText($pinnedPath).Replace("`n", "`r`n") + "`r`n`r`n"))
    (Invoke-Pin $fx.Repo @('-Verify', '-File', $copy)).Exit | Should -Be 0
  }

  It 'fails a read-back copy whose body changed while its pin line stayed (negative control)' {
    $copy = Join-Path $TestDrive 'readback-edited.md'
    [System.IO.File]::WriteAllText($copy, [System.IO.File]::ReadAllText($pinnedPath).Replace('governing supervisor', 'governing  supervisor'))
    $r = Invoke-Pin $fx.Repo @('-Verify', '-File', $copy)
    $r.Exit | Should -Be 1
    $r.Out | Should -Match 'stored prompt body hashes to'
  }

  It 'fails a read-back copy with no pin line (negative control)' {
    $copy = Join-Path $TestDrive 'readback-nopin.md'
    $lines = @([System.IO.File]::ReadAllText($pinnedPath).TrimEnd() -split "`n")
    [System.IO.File]::WriteAllText($copy, (($lines[0..($lines.Count - 2)]) -join "`n"))
    $r = Invoke-Pin $fx.Repo @('-Verify', '-File', $copy)
    $r.Exit | Should -Be 1
    $r.Out | Should -Match 'stored prompt carries PROMPT PIN'
  }

  It 'fails when the pinned prompt on main was edited without a re-pin (negative control)' {
    $repo = (New-PinnedRepo).Repo
    $p = Join-Path $repo 'ops/pm/prompts/tick.prompt.md'
    Save-OnMain $repo 'ops/pm/prompts/tick.prompt.md' ([System.IO.File]::ReadAllText($p).Replace('ONE PACKET IN FLIGHT', 'TWO PACKETS IN FLIGHT'))
    $r = Invoke-Pin $repo @('-Verify')
    $r.Exit | Should -Be 1
    $r.Out | Should -Match 'body hashes to'
  }

  It 'fails when the pins file disagrees with the pinned prompt (negative control)' {
    $repo = (New-PinnedRepo).Repo
    $p = Join-Path $repo 'ops/pm/prompt-pins.json'
    Save-OnMain $repo 'ops/pm/prompt-pins.json' ([System.IO.File]::ReadAllText($p).Replace($want, ('e' * 64)))
    $r = Invoke-Pin $repo @('-Verify')
    $r.Exit | Should -Be 1
    $r.Out | Should -Match 'the pins file says'
  }

  It 'exits 2 when main holds no pins file (negative control)' {
    $repo = Join-Path $TestDrive ('bare-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $repo
    & git -C $repo init -q -b main 2>$null
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "scratch`n")
    & git -C $repo add -A 2>$null
    & git -C $repo @gitId commit -q -m 'initial' 2>$null
    $r = Invoke-Pin $repo @('-Verify')
    $r.Exit | Should -Be 2
    $r.Err | Should -Match 'never pinned'
  }
}

Describe 'prompt-pin -Verify compares what a tick takes from disk with main (GAL-D54)' {

  BeforeEach {
    $repo = (New-PinnedRepo).Repo
    foreach ($d in 'scripts', 'ops/pm/container') { $null = New-Item -ItemType Directory -Force -Path (Join-Path $repo $d) }
    foreach ($s in 'seats', 'seat-dispatch', 'seat-container', 'prompt-pin') { [System.IO.File]::WriteAllText((Join-Path $repo "scripts/$s.ps1"), "# $s`nexit 0`n") }
    [System.IO.File]::WriteAllText((Join-Path $repo 'ops/pm/container/egress.json'), "{}`n")
    Save-OnMain $repo 'ops/pm/pm-tick.md' "# protocol`n"
  }

  It 'passes when the checkout holds main, from a subfolder and with CRLF line endings too' {
    & git -C $repo config core.autocrlf true
    [System.IO.File]::WriteAllText((Join-Path $repo 'scripts/seats.ps1'), "# seats`r`nexit 0`r`n")
    $r = Invoke-Pin $repo @('-Verify')
    $r.Exit | Should -Be 0 -Because "$($r.Out) $($r.Err)"
    (Invoke-Pin (Join-Path $repo 'scripts') @('-Verify')).Exit | Should -Be 0
  }

  It 'refuses when <rel> on disk differs from main (negative control)' -ForEach @(
    @{ rel = 'scripts/seats.ps1' }, @{ rel = 'scripts/seat-dispatch.ps1' }, @{ rel = 'scripts/seat-container.ps1' }
    @{ rel = 'scripts/prompt-pin.ps1' }, @{ rel = 'ops/pm/pm-tick.md' }, @{ rel = 'ops/pm/container/egress.json' }
  ) {
    [System.IO.File]::AppendAllText((Join-Path $repo $rel), "changed`n")
    $r = Invoke-Pin $repo @('-Verify')
    $r.Exit | Should -Be 1
    $r.Out | Should -Match "$([regex]::Escape($rel)) in the checkout .* differs from main"
    $r.Out | Should -Not -Match "PIN tick"
  }

  It 'refuses in a checkout that never received the files, as after an arming merge (negative control)' {
    & git -C $repo switch -q -c behind 'HEAD~1' 2>$null
    $r = Invoke-Pin $repo @('-Verify')
    $r.Exit | Should -Be 1
    $r.Out | Should -Match 'scripts/seats\.ps1 is on main and missing from the checkout'
    & git -C $repo merge -q --ff-only main 2>$null
    (Invoke-Pin $repo @('-Verify')).Exit | Should -Be 0
  }

  It 'ignores a file the tick does not run' {
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "edited`n")
    (Invoke-Pin $repo @('-Verify')).Exit | Should -Be 0
  }
}

Describe 'the refusal is written where the tick reads it' {

  It 'the tick prompt checks its pin before the mutex and names the refusal line' {
    $t = [System.IO.File]::ReadAllText((Join-Path $root 'prompts/tick.prompt.md'))
    $t | Should -Match 'PROMPT PIN, BEFORE THE MUTEX \(GAL-D45\)'
    $t.IndexOf('PROMPT PIN, BEFORE THE MUTEX') | Should -BeLessThan $t.IndexOf('CONCURRENCY, FIRST AND NON-NEGOTIABLE')
    $t | Should -Match 'PROMPT PIN MISMATCH'
  }

  It 'the protocol runs the pin check as step 0, ahead of step 1' {
    $p = [System.IO.File]::ReadAllText((Join-Path $root 'protocol/pm-tick.md'))
    $p.IndexOf('## Step 0: Prompt pin (GAL-D45)') | Should -BeGreaterThan 0
    $p.IndexOf('## Step 0: Prompt pin') | Should -BeLessThan $p.IndexOf('## Step 1: Mutex')
    $p | Should -Match 'prompt-pin\.ps1 -Verify'
    $p | Should -Match 'PROMPT PIN MISMATCH'
  }
}
