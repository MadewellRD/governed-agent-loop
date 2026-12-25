<#
.SYNOPSIS
  Pin the supervisor's stored prompt, or verify its pin (GAL-D45).

.DESCRIPTION
  The pin is the SHA-256, hex lowercase, of the UTF-8 bytes of a prompt body:
  the text the scheduled task stores, with line endings normalized to LF, a
  final PROMPT PIN line removed, and leading and trailing whitespace removed.

  -Pin reads a resolved kit prompt file (-Source), takes its body (everything
  after its first line that is exactly ---), and writes under -Root the body
  followed by one line 'PROMPT PIN: <hex>' at -PromptPath, and the hex under
  -Name in -PinsPath. It commits nothing; the two files reach main only under
  the gate. A body that still holds a swap-point placeholder is refused.

  -Verify reads both files from -Ref with git show, never from a checkout. It
  passes only when the recorded prompt's PROMPT PIN line, the hash of its body
  and the pins file agree. With -File it also checks a copy of the prompt as the
  scheduler stores it, read back after install: the same PROMPT PIN line and the
  same body hash. On a pass it prints 'PIN <name> <hex>', which the tick
  compares with the PROMPT PIN line of its own prompt before taking the mutex.

  -Verify also compares the files a tick runs or opens from the checkout, not by
  ref, with -Ref (GAL-D54): the protocol, the seat scripts, this script and the
  seat container's files. A file that is missing or differs is a mismatch, and
  the operator brings the checkout up to -Ref. Line endings do not count.

  Exit 0 on a pass, 1 on a mismatch, 2 when a precondition fails (a file or ref
  unreadable, no body, an unresolved placeholder, a pins file without the name).

  Run from any path inside the repository:
      pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Verify"
      pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Verify -File <read-back copy>"
      pwsh -NoProfile -Command "& ./scripts/prompt-pin.ps1 -Pin -Source <resolved kit>/prompts/tick.prompt.md -Root <branch worktree>"
#>
[CmdletBinding(DefaultParameterSetName = 'Verify')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Pin')] [switch] $Pin,
    [Parameter(Mandatory, ParameterSetName = 'Pin')] [string] $Source,
    [Parameter(ParameterSetName = 'Pin')] [string] $Root = '.',

    [Parameter(ParameterSetName = 'Verify')] [switch] $Verify,
    [Parameter(ParameterSetName = 'Verify')] [string] $File,
    [Parameter(ParameterSetName = 'Verify')] [string] $Ref = '{{SP:1:MAIN}}',

    [ValidatePattern('^[a-z][a-z0-9-]*$')] [string] $Name = 'tick',
    [string] $PromptPath = '{{SP:1:LOOP_HOME}}/prompts/tick.prompt.md',
    [string] $PinsPath = '{{SP:1:LOOP_HOME}}/prompt-pins.json'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$PinLine = '^PROMPT PIN: ([0-9a-f]{64})$'

function Write-Line([string] $Message) { [Console]::Out.WriteLine($Message) }
function Stop-Pin([int] $Code, [string] $Message) { [Console]::Error.WriteLine("prompt-pin: $Message"); exit $Code }

# The body and the pin line it carries, if any.
function Split-Prompt([string] $Text) {
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in ($Text.Replace("`r`n", "`n").TrimEnd() -split "`n")) { $lines.Add($l) }
    $pinned = $null
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -cmatch $PinLine) {
        $pinned = $Matches[1]
        $lines.RemoveAt($lines.Count - 1)
    }
    return [pscustomobject]@{ Body = (($lines -join "`n").Trim()); Pin = $pinned }
}

function Get-BodyHash([string] $Body) {
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes($Body)
    $hash = [Security.Cryptography.SHA256]::HashData($bytes)
    return ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
}

function Read-AtRef([string] $Path) {
    $out = & git show "${Ref}:$Path" 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    return (@($out) -join "`n")
}

if ($PSCmdlet.ParameterSetName -eq 'Pin') {
    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { Stop-Pin 2 "source '$Source' does not exist" }
    $text = [System.IO.File]::ReadAllText($Source).Replace("`r`n", "`n")
    $rule = [regex]::Match($text, '(?m)^---$')
    if (-not $rule.Success) { Stop-Pin 2 "source '$Source' has no '---' rule; the body begins after it" }
    $split = Split-Prompt $text.Substring($rule.Index + $rule.Length)
    if (-not $split.Body) { Stop-Pin 2 "source '$Source' has an empty body" }
    $left = @([regex]::Matches($split.Body, '\{\{[A-Z_:0-9]+\}\}') | ForEach-Object { $_.Value } | Sort-Object -Unique)
    if ($left.Count) { Stop-Pin 2 "the body still holds placeholders; resolve them first: $($left -join ' ')" }

    $hex = Get-BodyHash $split.Body
    $utf8 = [Text.UTF8Encoding]::new($false)
    $promptAbs = Join-Path -Path $Root -ChildPath $PromptPath
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $promptAbs)
    [System.IO.File]::WriteAllText($promptAbs, "$($split.Body)`n`nPROMPT PIN: $hex`n", $utf8)

    $pinsAbs = Join-Path -Path $Root -ChildPath $PinsPath
    $pins = [ordered]@{ schema = 'gal-prompt-pins-v1'; pins = [ordered]@{} }
    if (Test-Path -LiteralPath $pinsAbs -PathType Leaf) {
        try { $old = [System.IO.File]::ReadAllText($pinsAbs) | ConvertFrom-Json -AsHashtable } catch { Stop-Pin 2 "pins file '$PinsPath' does not parse" }
        if ($old['schema'] -ne 'gal-prompt-pins-v1') { Stop-Pin 2 "pins file '$PinsPath' is not gal-prompt-pins-v1" }
        foreach ($k in @($old['pins'].Keys | Sort-Object)) { $pins.pins[$k] = $old['pins'][$k] }
    }
    $pins.pins[$Name] = [ordered]@{ sha256 = $hex; prompt = $PromptPath; pinned_at = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $pinsAbs)
    [System.IO.File]::WriteAllText($pinsAbs, (($pins | ConvertTo-Json -Depth 5) + "`n"), $utf8)
    Write-Line "PINNED $Name $hex"
    exit 0
}

# Verify.
$pinsText = Read-AtRef $PinsPath
if ($null -eq $pinsText) { Stop-Pin 2 "${Ref}:$PinsPath is unreadable; the prompt was never pinned on $Ref" }
try { $pinsDoc = $pinsText | ConvertFrom-Json -AsHashtable } catch { Stop-Pin 2 "${Ref}:$PinsPath does not parse" }
if ($pinsDoc['schema'] -ne 'gal-prompt-pins-v1' -or -not $pinsDoc['pins'] -or -not $pinsDoc['pins'].ContainsKey($Name)) { Stop-Pin 2 "${Ref}:$PinsPath holds no pin named '$Name'" }
$want = [string]$pinsDoc['pins'][$Name]['sha256']
if ($want -cnotmatch '^[0-9a-f]{64}$') { Stop-Pin 2 "${Ref}:$PinsPath pin '$Name' is not a SHA-256 hex digest" }

$recordedText = Read-AtRef $PromptPath
if ($null -eq $recordedText) { Stop-Pin 2 "${Ref}:$PromptPath is unreadable" }
$recorded = Split-Prompt $recordedText
$fail = [System.Collections.Generic.List[string]]::new()
if ($recorded.Pin -cne $want) { $fail.Add("${Ref}:$PromptPath carries PROMPT PIN '$($recorded.Pin)', the pins file says '$want'") }
$recordedHash = Get-BodyHash $recorded.Body
if ($recordedHash -cne $want) { $fail.Add("${Ref}:$PromptPath body hashes to $recordedHash, the pins file says $want") }

if ($File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { Stop-Pin 2 "read-back copy '$File' does not exist" }
    $stored = Split-Prompt ([System.IO.File]::ReadAllText($File))
    if ($stored.Pin -cne $want) { $fail.Add("the stored prompt carries PROMPT PIN '$($stored.Pin)', the pins file says '$want'") }
    $storedHash = Get-BodyHash $stored.Body
    if ($storedHash -cne $want) { $fail.Add("the stored prompt body hashes to $storedHash, the pins file says $want") }
}

# What a tick takes from disk must be what -Ref holds (GAL-D54).
$top = "$(& git rev-parse --show-toplevel 2>$null)"
if ($LASTEXITCODE -ne 0 -or -not $top) { Stop-Pin 2 'not inside a checkout, so the files a tick runs cannot be compared' }
$loopHome = (Split-Path -Parent $PinsPath).Replace('\', '/')
$onDisk = @('prompt-pin', 'seat-container', 'seat-dispatch', 'seats' | ForEach-Object { "scripts/$_.ps1" }) + @("$loopHome/pm-tick.md", "$loopHome/container")
$held = @(& git -c core.quotePath=false ls-tree -r --full-tree $Ref -- @onDisk)
if ($LASTEXITCODE -ne 0) { Stop-Pin 2 "the files at $Ref cannot be listed" }
foreach ($line in $held) {
    $entry, $path = $line -split "`t", 2
    $abs = Join-Path -Path $top -ChildPath $path
    if (-not (Test-Path -LiteralPath $abs -PathType Leaf)) { $fail.Add("$path is on $Ref and missing from the checkout $top"); continue }
    $blob = & git -C $top hash-object "--path=$path" -- $abs
    if ($LASTEXITCODE -ne 0 -or $blob -cne ($entry -split ' ')[2]) { $fail.Add("$path in the checkout $top differs from $Ref") }
}

if ($fail.Count) {
    foreach ($f in $fail) { Write-Line "PIN MISMATCH  $f" }
    exit 1
}
Write-Line "PIN $Name $want"
exit 0
