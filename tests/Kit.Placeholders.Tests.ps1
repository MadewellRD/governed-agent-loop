# Every double-brace UPPER_TOKEN placeholder used anywhere in the tracked kit,
# not only in prompts/ and protocol/, is one the setup skill collects. kit-check
# covers prompts/ and protocol/; this covers scripts/, status/, SWAP-POINTS.md
# and everything else, this file included. The negative control assembles its
# planted token at run time so this tracked file never contains a literal one.

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $skillPath = Join-Path $root 'skill/governed-agent-loop-setup/SKILL.md'

  function Get-UncollectedPlaceholders([string] $Root, [string[]] $Files, [string] $SkillText) {
    $tokens = foreach ($f in $Files) {
      $text = [System.IO.File]::ReadAllText((Join-Path $Root $f))
      foreach ($m in [regex]::Matches($text, '\{\{[A-Z_:0-9]+\}\}')) { $m.Value }
    }
    return ,@($tokens | Sort-Object -Unique | Where-Object { $SkillText.IndexOf($_, [System.StringComparison]::Ordinal) -lt 0 })
  }
}

Describe 'Placeholders' {

  It 'every placeholder in every tracked file is collected by the setup skill' {
    $files = @(& git -C $root ls-files)
    $files.Count | Should -BeGreaterThan 0
    $skill = [System.IO.File]::ReadAllText($skillPath)
    (Get-UncollectedPlaceholders $root $files $skill) -join ' ' | Should -BeNullOrEmpty
  }

  It 'reports a placeholder the skill does not collect (negative control)' {
    $planted = '{' + '{' + 'NOT_A_REAL_TOKEN_9' + '}' + '}'
    [System.IO.File]::WriteAllText((Join-Path $TestDrive 'planted.md'), "value: $planted")
    $skill = [System.IO.File]::ReadAllText($skillPath)
    $missing = Get-UncollectedPlaceholders $TestDrive @('planted.md') $skill
    $missing | Should -Contain $planted
  }
}
