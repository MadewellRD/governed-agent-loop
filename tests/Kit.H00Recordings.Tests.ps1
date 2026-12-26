# H00/DRL-1 recordings must validate against the gal-seat-jobs-v1 fixture shape
# and hold nothing sensitive (GALHARN rev 3, item H00; INV-H10). The recordings
# were taken from the live gal-pilot codex-b drill of 2026-12-26.

BeforeAll {
    $path = Join-Path $PSScriptRoot 'h00-recordings.json'
    $script:raw = [System.IO.File]::ReadAllText($path)
    $script:rec = $raw | ConvertFrom-Json -AsHashtable
}

Describe 'H00 recordings: document shape' {
    It 'declares the fixture schema gal-seat-jobs-v1' {
        $rec['schema'] | Should -BeExactly 'gal-seat-jobs-v1'
    }
    It 'pins the codex CLI version the drill ran on' {
        $rec['versions']['codex'] | Should -BeExactly '0.180.0'
    }
    It 'was recorded before the Dec 31 codex-b window change (HG0-D1 deadline)' {
        [datetime]$rec['recorded_at'] | Should -BeLessThan ([datetime]'2026-12-31')
    }
    It 'holds one case per drill run, uniquely named' {
        $rec['cases'].Count | Should -Be 11
        ($rec['cases'] | ForEach-Object { $_['case'] } | Select-Object -Unique).Count | Should -Be 11
    }
}

Describe 'H00 recordings: every case fits the fixture case shape' {
    It 'case <_> is well formed' -ForEach @(0..10) {
        $c = $rec['cases'][$_]
        $c['case']      | Should -Match '^h00[a-z]?-[a-z-]+$'
        $c['profile']   | Should -BeExactly 'codex'
        @(0, 1) | Should -Contain $c['exit_code']
        ,$c['stdout']   | Should -BeOfType [object[]]
        ,$c['stderr']   | Should -BeOfType [object[]]
        $c['note']      | Should -Not -BeNullOrEmpty
    }
    It 'only the invocation-error case has no reading (no job record exists for it)' {
        foreach ($c in $rec['cases']) {
            if ($c['case'] -eq 'h00g-invocation-error') {
                $c['reading'] | Should -BeNullOrEmpty
                $c['exit_code'] | Should -Be 1
                $c['stdout'].Count | Should -Be 0
            }
            else {
                $c['reading'] | Should -Not -BeNullOrEmpty
            }
        }
    }
    It 'each reading carries session, version and at least one quota window' {
        foreach ($c in $rec['cases']) {
            if ($null -eq $c['reading']) { continue }
            $r = $c['reading']
            [datetime]$r['at'] | Should -BeOfType [datetime]
            $r['session'] | Should -BeTrue
            $r['version'] | Should -BeExactly '0.180.0'
            $r['windows'].Count | Should -BeGreaterThan 0
            foreach ($w in $r['windows']) {
                $w['name'] | Should -BeIn @('5h', 'weekly')
                $w['used_percent'] | Should -BeGreaterOrEqual 0
                $w['used_percent'] | Should -BeLessOrEqual 100
                [datetime]$w['resets_at'] | Should -BeOfType [datetime]
            }
        }
    }
    It 'no ended run carries an error: the drill never reached exhaustion (named gap)' {
        foreach ($c in $rec['cases']) {
            if ($null -eq $c['reading']) { continue }
            $c['reading']['error'] | Should -BeNullOrEmpty
        }
    }
}

Describe 'H00 recordings: quota timeline' {
    It 'is in strictly ascending time order' {
        $ts = $rec['quota_timeline'] | ForEach-Object { [datetime]$_['at'] }
        for ($i = 1; $i -lt $ts.Count; $i++) { $ts[$i] | Should -BeGreaterThan $ts[$i - 1] }
    }
    It 'records the 61 percent ceiling and the hard reset that followed it' {
        $peak = ($rec['quota_timeline'] | ForEach-Object { $_['window_5h'] } | Measure-Object -Maximum).Maximum
        $peak | Should -Be 61.0
        $last = $rec['quota_timeline'][-1]
        $last['window_5h'] | Should -BeLessThan 61.0
        $last['note'] | Should -Match 'fresh window'
    }
    It 'never reaches 100 percent: sequential saturation cannot exhaust the rolling window' {
        foreach ($p in $rec['quota_timeline']) {
            $p['window_5h'] | Should -BeLessThan 100.0
        }
    }
}

Describe 'H00 recordings: nothing sensitive (INV-H10)' {
    It 'holds no email address beyond the scrub placeholder' {
        $hits = [regex]::Matches($raw, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}') |
            ForEach-Object { $_.Value } | Where-Object { $_ -ne 'scrubbed@example.invalid' }
        $hits | Should -BeNullOrEmpty
    }
    It 'holds no unscrubbed account identifier fields' {
        foreach ($f in @('accountId', 'account_id', 'chatgpt_account_id')) {
            $hits = [regex]::Matches($raw, ('"{0}"\s*:\s*"([^"]*)"' -f $f)) |
                ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne 'scrubbed' }
            $hits | Should -BeNullOrEmpty
        }
    }
    It 'holds no credential-shaped strings' {
        $raw | Should -Not -Match 'ghp_[A-Za-z0-9]{20,}'
        $raw | Should -Not -Match 'sk-[A-Za-z0-9]{20,}'
        $raw | Should -Not -Match 'nmcp://secret/'
    }
}
