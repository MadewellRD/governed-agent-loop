# kit-check.ps1
#
# The kit's own gate. Runs on every pull request and must pass before main
# moves. It checks structure, not facts: a reviewer reading the diff against
# the reference implementation's record is the other half (README, "How this
# kit gates itself"). Exit code is the number of findings.
#
# Invoke from the repository root:  pwsh -NoProfile -Command ./scripts/kit-check.ps1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$findings = New-Object System.Collections.Generic.List[string]
function Fail([string]$msg) { $findings.Add($msg); Write-Host "FAIL  $msg" }
function Pass([string]$msg) { Write-Host "ok    $msg" }

$files = & git -C $root ls-files
$text = @{}
foreach ($f in $files) { $text[$f] = [System.IO.File]::ReadAllText((Join-Path $root $f)) }
$md = $files | Where-Object { $_ -like '*.md' }

# 1. No em or en dashes anywhere.
$hit = $false
foreach ($f in $files) {
  foreach ($ch in @([char]0x2014, [char]0x2013)) {
    $i = $text[$f].IndexOf($ch)
    if ($i -ge 0) { $hit = $true; Fail "$f contains U+$([int]$ch | ForEach-Object { $_.ToString('X4') }) at offset $i" }
  }
}
if (-not $hit) { Pass 'no em or en dashes' }

# 2. No setext accident: a non-blank line directly followed by --- renders as a heading.
$hit = $false
foreach ($f in $md) {
  $l = $text[$f] -split "`n"
  $frontmatterClose = -1
  if ($l.Count -gt 0 -and $l[0] -eq '---') { for ($i = 1; $i -lt $l.Count; $i++) { if ($l[$i] -eq '---') { $frontmatterClose = $i; break } } }
  for ($i = 1; $i -lt $l.Count; $i++) {
    if ($l[$i] -eq '---' -and $i -ne $frontmatterClose -and $l[$i-1].Trim() -ne '') { $hit = $true; Fail "$f`:$($i+1) '---' directly under text (setext heading)" }
  }
}
if (-not $hit) { Pass 'no setext accidents' }

# 3. Every ledger entry carries the seven fields, in order, and headings are unique.
$ledger = $text['docs/DECISIONS.md'] -split "`n"
$fields = @('Date','Decider','Origin','Question','Options','Disposition','Reasoning')
$cur = $null; $seen = @(); $ids = @(); $hit = $false
function Check-Entry {
  if (-not $script:cur) { return }
  $missing = $script:fields | Where-Object { $script:seen -notcontains $_ }
  if ($missing) { $script:hit = $true; Fail "ledger $script:cur missing field(s): $($missing -join ', ')" }
  $expected = $script:fields | Where-Object { $script:seen -contains $_ }
  if (($script:seen -join ',') -ne ($expected -join ',')) { $script:hit = $true; Fail "ledger $script:cur fields out of order: $($script:seen -join ', ')" }
}
foreach ($line in $ledger) {
  if ($line -match '^### (GAL-D[0-9]+(-C[0-9]+)?):') {
    Check-Entry
    $cur = $Matches[1]; $seen = @()
    if ($ids -contains $cur) { $hit = $true; Fail "ledger heading $cur appears twice" }
    $ids += $cur
  } elseif ($cur -and $line -match '^(Date|Decider|Origin|Question|Options|Disposition|Reasoning):') { $seen += $Matches[1] }
}
Check-Entry
if (-not $hit) { Pass "ledger: $($ids.Count) entries, all seven fields in order" }

# 4. Failure-log numbering is contiguous and headings are unique.
$log = $text['docs/FAILURE-LOG.md'] -split "`n"
$hit = $false
foreach ($kind in @('LOOP','DEFECT')) {
  $nums = @()
  foreach ($line in $log) { if ($line -match "^##+ $kind-([0-9]+)\.") { $n = [int]$Matches[1]; if ($nums -contains $n) { $hit = $true; Fail "failure log $kind-$n appears twice" }; $nums += $n } }
  if ($nums.Count -gt 0) {
    $max = ($nums | Measure-Object -Maximum).Maximum
    $min = ($nums | Measure-Object -Minimum).Minimum
    for ($n = $min; $n -le $max; $n++) { if ($nums -notcontains $n) { $hit = $true; Fail "failure log $kind-$n is missing between $kind-$min and $kind-$max" } }
  }
}
if (-not $hit) { Pass 'failure log numbering contiguous' }

# 5. Every id the kit cites exists.
$all = ($files | ForEach-Object { $text[$_] }) -join "`n"
$defined = @{}
foreach ($id in $ids) { $defined[$id] = $true }
foreach ($line in $log) { if ($line -match '^(##+ |- \*\*)((LOOP|DEFECT|INV|GATE|RED|AUDIT)-[0-9]+)') { $defined[$Matches[2]] = $true } }
$hit = $false
# An id another repository owns (the reference implementation's ledger numbers and
# its own series) is written with the ref: prefix and is exempt. Every other id in
# these families, including a bare ledger number, must be defined in this kit.
$idPattern = '(?<![A-Za-z0-9_./-])(ref:)?(GAL-D[0-9]+(?:-C[0-9]+)?|(?:LOOP|DEFECT|INV|GATE|RED|AUDIT)-[0-9]+|D[0-9]+)\b'
foreach ($f in $files) {
  foreach ($m in [regex]::Matches($text[$f], $idPattern)) {
    if ($m.Groups[1].Success) { continue }
    $id = $m.Groups[2].Value
    if ($defined.ContainsKey($id)) { continue }
    $hit = $true
    $line = ([regex]::Matches($text[$f].Substring(0, $m.Index), "`n")).Count + 1
    if ($id -match '^D[0-9]+$') { Fail "$f`:$line`: bare ledger id $id; write ref:$id for another repository's id, or cite the GAL-D entry" }
    else { Fail "$f`:$line`: reference to $id but no such entry (GAL-D in DECISIONS.md; the other families in FAILURE-LOG.md; ref: for another repository's ids)" }
  }
}
if (-not $hit) { Pass 'every GAL-D, LOOP, DEFECT, INV, GATE, RED and AUDIT id resolves; ref: ids are exempt' }

# 6. METHOD section references resolve, and the README rule count matches its headline.
$methodMax = 0
foreach ($line in ($text['docs/METHOD.md'] -split "`n")) { if ($line -match '^## ([0-9]+)\.') { $n = [int]$Matches[1]; if ($n -gt $methodMax) { $methodMax = $n } } }
$hit = $false
foreach ($m in [regex]::Matches($all, 'METHOD section ([0-9]+)')) { if ([int]$m.Groups[1].Value -gt $methodMax) { $hit = $true; Fail "reference to METHOD section $($m.Groups[1].Value); METHOD has $methodMax" } }
$ruleCount = ([regex]::Matches($text['README.md'], '(?m)^\*\*[0-9]+\. ')).Count
if ($ruleCount -ne 11) { $hit = $true; Fail "README lists $ruleCount numbered rules; the kit says eleven everywhere" }
if (-not $hit) { Pass "METHOD has $methodMax sections; README lists 11 rules" }

# 7. SWAP-POINTS: the values table and the numbered sections agree.
$sp = $text['SWAP-POINTS.md']
$rows = ([regex]::Matches($sp, '(?m)^\| [0-9]+ \| ')).Count
$secs = ([regex]::Matches($sp, '(?m)^## [0-9]+\. ')).Count
if ($rows -ne $secs) { Fail "SWAP-POINTS table has $rows value rows but $secs numbered sections" } else { Pass "SWAP-POINTS: $rows values, $secs sections" }
if ($sp -match '## The (\w+) values') {
  $words = @{ 'eight' = 8; 'nine' = 9; 'ten' = 10; 'eleven' = 11; 'twelve' = 12 }
  $w = $Matches[1].ToLower()
  if ($words.ContainsKey($w) -and $words[$w] -ne $rows) { Fail "SWAP-POINTS heading says '$w values' over $rows rows" }
}

# 8. Every placeholder a prompt or protocol file uses is one the setup skill resolves.
$skill = $text['skill/governed-agent-loop-setup/SKILL.md']
$src = ($files | Where-Object { $_ -like 'prompts/*' -or $_ -like 'protocol/*' } | ForEach-Object { $text[$_] }) -join "`n"
$hit = $false
foreach ($t in ([regex]::Matches($src, '\{\{[A-Z_:0-9]+\}\}') | ForEach-Object { $_.Value } | Sort-Object -Unique)) {
  if ($skill.IndexOf($t) -lt 0) { $hit = $true; Fail "placeholder $t is used but the setup skill never collects it" }
}
if (-not $hit) { Pass 'every placeholder is collected by the setup skill' }

# 9. Every JSON file parses.
$hit = $false
foreach ($f in ($files | Where-Object { $_ -like '*.json' })) {
  try { $null = $text[$f] | ConvertFrom-Json } catch { $hit = $true; Fail "$f does not parse: $($_.Exception.Message)" }
}
if (-not $hit) { Pass 'all JSON parses' }

# 10. Tracked text is LF in the index, and nothing that looks like a credential value is tracked.
$eol = & git -C $root ls-files --eol
$crlf = $eol | Where-Object { $_ -match '^i/crlf|^i/mixed' }
if ($crlf) { foreach ($e in $crlf) { Fail "index EOL: $e" } } else { Pass 'index EOL is LF' }
$hit = $false
foreach ($m in [regex]::Matches($all, '\b(ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})\b')) { $hit = $true; Fail "credential-shaped string tracked: $($m.Value.Substring(0,8))..." }
if (-not $hit) { Pass 'no credential-shaped strings' }

# 11. kit-manifest.json is the one path table (GAL-D38): every tracked file is
#     classified by exactly one entry, and no entry matches nothing.
$hit = $false
if (-not $text.ContainsKey('kit-manifest.json')) {
  $hit = $true; Fail 'kit-manifest.json is not tracked'
} else {
  $patterns = @()
  try {
    $manifest = $text['kit-manifest.json'] | ConvertFrom-Json
    $patterns = @($manifest.entries | Where-Object { $null -ne $_.kit } | ForEach-Object { $_.kit })
  } catch { $hit = $true; Fail "kit-manifest.json cannot be read: $($_.Exception.Message)" }
  if (-not $hit) {
    foreach ($f in $files) {
      $n = @($patterns | Where-Object { $f -like $_ }).Count
      if ($n -eq 0) { $hit = $true; Fail "$f is tracked but kit-manifest.json does not classify it" }
      elseif ($n -gt 1) { $hit = $true; Fail "$f is classified by $n kit-manifest.json entries" }
    }
    foreach ($p in $patterns) {
      if (-not @($files | Where-Object { $_ -like $p }).Count) { $hit = $true; Fail "kit-manifest.json entry '$p' matches no tracked file" }
    }
  }
}
if (-not $hit) { Pass "kit manifest classifies all $(@($files).Count) tracked files exactly once" }

# 12. Every ruling maps to an operative artifact or is marked advisory (GAL-D42).
#     TRACEABILITY.md holds exactly one row per ledger heading. An operative row
#     names a tracked artifact that cites the id and holds the anchor text,
#     whitespace aside. An advisory row gives a reason. A superseded row names a
#     ledger id.
$hit = $false
if (-not $text.ContainsKey('TRACEABILITY.md')) {
  $hit = $true; Fail 'TRACEABILITY.md is not tracked'
} else {
  $squash = { param([string] $s) ($s -replace '\s+', ' ').Trim() }
  $rowsById = @{}
  foreach ($line in ($text['TRACEABILITY.md'] -split "`n")) {
    if ($line -notmatch '^\| *(GAL-D[0-9]+(-C[0-9]+)?) *\|') { continue }
    $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
    $id = $cells[0]
    if ($cells.Count -ne 5) { $hit = $true; Fail "TRACEABILITY.md row $id has $($cells.Count) cells; expected 5"; continue }
    if ($rowsById.ContainsKey($id)) { $hit = $true; Fail "TRACEABILITY.md has two rows for $id"; continue }
    $rowsById[$id] = $cells
  }
  foreach ($id in $ids) { if (-not $rowsById.ContainsKey($id)) { $hit = $true; Fail "ledger $id has no row in TRACEABILITY.md" } }
  foreach ($id in ($rowsById.Keys | Sort-Object)) {
    $c = $rowsById[$id]
    if ($ids -cnotcontains $id) { $hit = $true; Fail "TRACEABILITY.md row $id names no ledger entry"; continue }
    $artifact = $c[1].Trim('`'); $anchor = $c[2]; $status = $c[3]; $reason = $c[4]
    if ($status -ceq 'operative') {
      if (-not $text.ContainsKey($artifact)) { $hit = $true; Fail "TRACEABILITY.md row $id names $artifact, which is not tracked"; continue }
      $body = $text[$artifact]
      if ($body -cnotmatch ([regex]::Escape($id) + '(?![0-9]|-C[0-9])')) { $hit = $true; Fail "TRACEABILITY.md row $id`: $artifact does not cite $id" }
      if (-not $anchor -or (& $squash $body).IndexOf((& $squash $anchor), [System.StringComparison]::Ordinal) -lt 0) { $hit = $true; Fail "TRACEABILITY.md row $id`: anchor '$anchor' is not in $artifact" }
    } elseif ($status -ceq 'advisory') {
      if (-not $reason) { $hit = $true; Fail "TRACEABILITY.md row $id is advisory with no reason" }
    } elseif ($status -cmatch '^superseded-by:(GAL-D[0-9]+(-C[0-9]+)?)$') {
      if ($ids -cnotcontains $Matches[1]) { $hit = $true; Fail "TRACEABILITY.md row $id is superseded by $($Matches[1]), which the ledger lacks" }
    } else { $hit = $true; Fail "TRACEABILITY.md row $id has status '$status'; expected operative, advisory or superseded-by:<id>" }
  }
}
if (-not $hit) { Pass "traceability: all $($ids.Count) ledger ids mapped" }

# 13. Harness case wiring (HARN-002): every case the catalog marks tested is
# cited by id in a file under tests/, and every harness case id a test cites
# names a catalog row, so a case cannot silently lose its test.
$hit = $false
$catalogPath = 'docs/specs/HARNESS-CASES.md'
$casePattern = '\b(?:LCK|GTE|CLS|DSP|RTN|CKP|CUR|MRG|GKP|WDG|STA|PIN|NMC|SCH|CNT)-[0-9]{3}\b'
if (-not $text.ContainsKey($catalogPath)) { $hit = $true; Fail "$catalogPath is not tracked" }
else {
  $cases = @{}
  foreach ($line in ($text[$catalogPath] -split "`n")) {
    if ($line -notmatch '^\| *((?:LCK|GTE|CLS|DSP|RTN|CKP|CUR|MRG|GKP|WDG|STA|PIN|NMC|SCH|CNT)-[0-9]{3}) *\| *L[0-9] *\| *(tested|planned) *\|') { continue }
    if ($cases.ContainsKey($Matches[1])) { $hit = $true; Fail "$catalogPath lists $($Matches[1]) twice"; continue }
    $cases[$Matches[1]] = $Matches[2]
  }
  if ($cases.Count -ne 314) { $hit = $true; Fail "$catalogPath holds $($cases.Count) case rows; the frozen GALHARN spec says 314" }
  $cited = @{}
  foreach ($f in ($files | Where-Object { $_ -like 'tests/*' })) {
    foreach ($mt in [regex]::Matches($text[$f], $casePattern)) { $cited[$mt.Value] = $f }
  }
  foreach ($id in ($cases.Keys | Sort-Object)) {
    if ($cases[$id] -ceq 'tested' -and -not $cited.ContainsKey($id)) { $hit = $true; Fail "$catalogPath marks $id tested, but no file under tests/ cites it" }
  }
  foreach ($id in ($cited.Keys | Sort-Object)) {
    if (-not $cases.ContainsKey($id)) { $hit = $true; Fail "$($cited[$id]) cites $id, which $catalogPath does not list" }
  }
}
if (-not $hit) { Pass 'harness cases: tested ids carried by tests/, cited ids in the catalog' }

Write-Host ''
if ($findings.Count -eq 0) { Write-Host 'kit-check: PASS'; exit 0 }
Write-Host "kit-check: $($findings.Count) finding(s)"
exit $findings.Count
