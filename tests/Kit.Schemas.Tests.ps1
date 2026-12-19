# Every protocol schema parses, and every example a schema carries validates
# against that schema. Examples are read as raw JSON text with System.Text.Json
# so nothing (dates in particular) is reinterpreted on the way to Test-Json.

BeforeDiscovery {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
  $schemaCases = @(Get-ChildItem -Path (Join-Path $root 'protocol') -Filter '*.schema.json' |
    Sort-Object Name |
    ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
  $exampleCases = @(foreach ($s in $schemaCases) {
    $doc = [System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($s.Path))
    $examples = [System.Text.Json.JsonElement]::new()
    if ($doc.RootElement.TryGetProperty('examples', [ref]$examples)) {
      $i = 0
      foreach ($e in $examples.EnumerateArray()) {
        @{ Name = $s.Name; Path = $s.Path; Index = $i; Json = $e.GetRawText() }
        $i++
      }
    }
  })
}

BeforeAll {
  $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
}

Describe 'Protocol schemas' {

  It '<Name> parses as strict JSON' -ForEach $schemaCases {
    { [System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($Path)) } | Should -Not -Throw
  }

  It '<Name> is usable as a schema by Test-Json' -ForEach $schemaCases {
    { Test-Json -Json '{}' -SchemaFile $Path -ErrorAction SilentlyContinue } | Should -Not -Throw
  }

  It '<Name> example <Index> validates against its own schema' -ForEach $exampleCases {
    Test-Json -Json $Json -SchemaFile $Path -ErrorAction SilentlyContinue | Should -BeTrue
  }

  It 'at least one example exists, so the example check is not vacuous' {
    $count = 0
    foreach ($f in Get-ChildItem -Path (Join-Path $root 'protocol') -Filter '*.schema.json') {
      $doc = [System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($f.FullName))
      $examples = [System.Text.Json.JsonElement]::new()
      if ($doc.RootElement.TryGetProperty('examples', [ref]$examples)) { $count += $examples.GetArrayLength() }
    }
    $count | Should -BeGreaterThan 0
  }

  It 'rejects a cursor example with its required state removed (negative control)' {
    $path = Join-Path $root 'protocol/loop-state.schema.json'
    $schema = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText($path))
    $example = [System.Text.Json.Nodes.JsonNode]::Parse($schema['examples'][0].ToJsonString())
    [void]$example.AsObject().Remove('state')
    $broken = Join-Path $TestDrive 'cursor-without-state.json'
    [System.IO.File]::WriteAllText($broken, $example.ToJsonString())
    Test-Json -Json ([System.IO.File]::ReadAllText($broken)) -SchemaFile $path -ErrorAction SilentlyContinue | Should -BeFalse
  }
}
