#Requires -Version 5.1
# Plugin-written UTF-8 logs read as UTF-8 on both hosts (dispatch 000326, leg REL3, item E; A2's census, 000304).
#
# WHAT IS UNDER TEST. The plugin writes its JSONL logs as BOM-less UTF-8 -- the capture log (Add-DiagnosticCaptureEntries),
# its annotations (Add-DogfoodAnnotation), stats.jsonl (Write-StatsLine) and the lifecycle log (Add-LifecycleLedgerEntries)
# -- and under PowerShell 7 a non-ASCII message, snippet or path is written as itself. Six readers read those files with a
# bare Get-Content, which on Windows PowerShell 5.1 decodes a BOM-less file with the ANSI code page: scripts/lib/
# dogfood-reader.psm1 (Read-DogfoodLog, Read-DogfoodAnnotations, Test-DogfoodLogNonEmpty), scripts/export-otel.ps1 and
# scripts/show-stats.ps1 (each its own Read-StatsLines) and scripts/lib/lifecycle-provenance.ps1 (Read-LifecycleLog). Each
# now reads with -Encoding UTF8. The census of every other read under scripts/ is committed with the dispatch's artifacts.
#
# HOW. Each test writes the file the way the plugin's writer leaves it under PowerShell 7 -- BOM-less UTF-8, the non-ASCII
# text as itself -- and checks first that the bytes really are non-ASCII and BOM-less (so a test cannot pass on a file
# that never held what it claims). The readers are called in this process: the module's functions through the module,
# lifecycle-provenance.ps1 dot-sourced (a library), and the two entry scripts' Read-StatsLines lifted by AST under a new
# name (show-stats.ps1 and export-otel.ps1 run their report when dot-sourced). Strings are compared ordinally.
#
# RED AT BASE on Windows PowerShell 5.1 (4ab8250): every non-ASCII test fails -- 'ue' with an umlaut reads as two
# characters, and a line of ideographic spaces reads as text. On PowerShell 7 Get-Content already reads UTF-8, so the base
# passes there: that run is the control. CONTROL on both hosts and trees: a UTF-8 file WITH a byte order mark reads
# correctly at the base (5.1 honours a BOM) and at the head (the explicit UTF-8 read still strips it).
#
# ASCII only: every non-ASCII character here is built from its code point. -FullNameFilter '*REL3-E*'.

BeforeAll {
    $script:ReRepo = Split-Path -Parent $PSScriptRoot
    $script:ReScripts = Join-Path $script:ReRepo 'scripts'
    . (Join-Path $script:ReScripts 'lib/lsp-common.ps1')
    . (Join-Path $script:ReScripts 'lib/lifecycle-provenance.ps1')
    # Not -Force: another file's InModuleScope may hold the module this run already loaded from this tree.
    if ($null -eq (Get-Module 'dogfood-reader')) { Import-Module (Join-Path $script:ReScripts 'lib/dogfood-reader.psd1') -DisableNameChecking }
    $script:ReModule = Get-Module 'dogfood-reader'
    $script:ReModule | Should -Not -BeNullOrEmpty
    ([string]$script:ReModule.ModuleBase).StartsWith((Join-Path $script:ReScripts 'lib'), [System.StringComparison]::OrdinalIgnoreCase) |
        Should -BeTrue -Because ('the module under test must be this tree''s, not ' + [string]$script:ReModule.ModuleBase)

    # The non-ASCII text, built from code points: u-umlaut, sharp s, o-umlaut, curly quotes, e-acute, the euro sign, and
    # two CJK ideographs (three UTF-8 bytes each).
    $u = [string][char]0x00FC; $ss = [string][char]0x00DF; $o = [string][char]0x00F6; $e = [string][char]0x00E9
    $script:ReMessage = 'Ung' + $u + 'ltiger Name ' + [char]0x2018 + 'Gr' + $o + $ss + 'e' + [char]0x2019 + ' -- Jos' + $e
    $script:ReSnippet = '$Gr' + $o + $ss + 'e = ' + [char]0x20AC + ' 5'
    $script:RePath = 'C:\Users\Jos' + $e + '\proj\' + [char]0x65E5 + [char]0x672C + '.ps1'
    $script:ReRuleId = 'MyRules\Measure-Gr' + $o + $ss + 'e'
    $script:ReRationale = 'false positive: the Gr' + $o + $ss + 'e rule fires on a ' + [char]0x20AC + ' sign'
    $script:ReUtf8 = New-Object System.Text.UTF8Encoding($false)

    function script:ConvertTo-ReJsonString([string]$Text) {
        # A JSON string literal, the non-ASCII characters left as themselves (as PowerShell 7's ConvertTo-Json leaves them).
        return ('"' + $Text.Replace('\', '\\').Replace('"', '\"') + '"')
    }

    function script:Write-ReUtf8File {
        # The lines as one BOM-less UTF-8 file (or with a BOM, -Bom), LF line ends; returns the path after checking the
        # bytes hold what the test needs: non-ASCII content, and a BOM exactly when one was asked for.
        param([string]$Name, [string[]]$Lines, [switch]$Bom)
        $path = Join-Path $TestDrive $Name
        $enc = $(if ($Bom) { New-Object System.Text.UTF8Encoding($true) } else { $script:ReUtf8 })
        [System.IO.File]::WriteAllText($path, (($Lines -join "`n") + "`n"), $enc)
        $bytes = [System.IO.File]::ReadAllBytes($path)
        @($bytes | Where-Object { $_ -ge 0x80 }).Count | Should -BeGreaterThan 0 -Because 'the file must hold non-ASCII bytes, or the test measures nothing'
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        $hasBom | Should -Be ([bool]$Bom)
        return $path
    }

    function script:Get-ReLiftedReader {
        # The text of a script's Read-StatsLines, renamed, so it can be defined here without running the script.
        param([string]$ScriptPath, [string]$NewName)
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$errors)
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Read-StatsLines' }, $true)
        if ($null -eq $fn) { throw ('no Read-StatsLines in ' + $ScriptPath) }
        $text = [string]$fn.Extent.Text
        $head = 'function Read-StatsLines'
        if (-not $text.StartsWith($head, [System.StringComparison]::Ordinal)) { throw ('unexpected definition in ' + $ScriptPath) }
        return ('function ' + $NewName + $text.Substring($head.Length))
    }
    . ([scriptblock]::Create((Get-ReLiftedReader -ScriptPath (Join-Path $script:ReScripts 'show-stats.ps1') -NewName 'Read-ReShowStatsLines')))
    . ([scriptblock]::Create((Get-ReLiftedReader -ScriptPath (Join-Path $script:ReScripts 'export-otel.ps1') -NewName 'Read-ReOtelStatsLines')))

    function script:Get-ReCaptureLine {
        return ('{"ts":"2026-12-10T00:00:00.0000000Z","file":' + (ConvertTo-ReJsonString $script:RePath) + ',"line":3,"col":1,' +
            '"ruleId":"PSAvoidUsingCmdletAliases","source":"PSScriptAnalyzer","severity":"Warning","message":' +
            (ConvertTo-ReJsonString $script:ReMessage) + ',"snippet":' + (ConvertTo-ReJsonString $script:ReSnippet) + ',"hash":"rel3e0001"}')
    }

    function script:Get-ReStatsLine {
        return ('{"ts":"2026-12-10T00:00:00.0000000Z","path":' + (ConvertTo-ReJsonString $script:RePath) +
            ',"ext":".ps1","taken":"daemon","connect":3,"analysis":40,"codeAction":2,"total":45}')
    }

    function script:Test-ReSame([string]$Actual, [string]$Expected) {
        return [string]::Equals($Actual, $Expected, [System.StringComparison]::Ordinal)
    }

    function script:ConvertTo-ReEscaped([string]$Text) {
        # Every character outside printable ASCII as a backslash-u escape, so a failure message stays ASCII.
        return ((@($Text.ToCharArray()) | ForEach-Object { if ([int]$_ -lt 32 -or [int]$_ -gt 126) { '\u{0:X4}' -f [int]$_ } else { [string]$_ } }) -join '')
    }
}

Describe 'Plugin-written UTF-8 logs read as UTF-8 on both hosts (dispatch 000326, REL3-E; A2 census)' {

    It 'REL3-E: Read-DogfoodLog (dogfood-reader.psm1) returns a capture record''s non-ASCII message, snippet and file path as written' {
        $log = Write-ReUtf8File -Name 'diagnostics.jsonl' -Lines @((Get-ReCaptureLine))
        $recs = @(Read-DogfoodLog -LogPath $log)
        $recs.Count | Should -Be 1
        (Test-ReSame ([string]$recs[0].message) $script:ReMessage) | Should -BeTrue -Because ('message read as ' + (ConvertTo-ReEscaped ([string]$recs[0].message)))
        (Test-ReSame ([string]$recs[0].snippet) $script:ReSnippet) | Should -BeTrue -Because ('snippet read as ' + (ConvertTo-ReEscaped ([string]$recs[0].snippet)))
        (Test-ReSame ([string]$recs[0].file) $script:RePath) | Should -BeTrue -Because ('file read as ' + (ConvertTo-ReEscaped ([string]$recs[0].file)))
    }

    It 'REL3-E: Read-DogfoodAnnotations (dogfood-reader.psm1) returns an annotation''s non-ASCII rationale as written' {
        $line = '{"hash":"rel3e0001","ruleId":"PSAvoidUsingCmdletAliases","verdict":"false-positive","rationale":' +
            (ConvertTo-ReJsonString $script:ReRationale) + ',"ts":"2026-12-10T00:00:00.0000000Z"}'
        $ann = Write-ReUtf8File -Name 'annotations.jsonl' -Lines @($line)
        $map = Read-DogfoodAnnotations -AnnotationsPath $ann
        $map.ContainsKey('rel3e0001') | Should -BeTrue
        $seen = [string]$map['rel3e0001'].rationale
        (Test-ReSame $seen $script:ReRationale) | Should -BeTrue -Because ('rationale read as ' + (ConvertTo-ReEscaped $seen))
    }

    It 'REL3-E: Test-DogfoodLogNonEmpty (dogfood-reader.psm1) reads a line of ideographic spaces as blank, as Read-DogfoodLog reads it' {
        # The one decoding difference its yes/no answer can show: U+3000 is white space, while its three UTF-8 bytes read
        # through the ANSI code page are text. (The plugin writes no such line; the reader's contract is "a non-blank line".)
        $blank = Write-ReUtf8File -Name 'blank.jsonl' -Lines @(([string][char]0x3000) + ([string][char]0x3000))
        $answer = & $script:ReModule { param($p) Test-DogfoodLogNonEmpty -LogPath $p } $blank
        $answer | Should -BeFalse -Because 'the only line holds nothing but white space'
        @(Read-DogfoodLog -LogPath $blank).Count | Should -Be 0
        $real = Write-ReUtf8File -Name 'real.jsonl' -Lines @((Get-ReCaptureLine))
        (& $script:ReModule { param($p) Test-DogfoodLogNonEmpty -LogPath $p } $real) | Should -BeTrue
    }

    It 'REL3-E: Read-LifecycleLog (lifecycle-provenance.ps1) tallies a non-ASCII rule name under that name' {
        $line = '{"ts":"2026-12-10T00:00:00.0000000Z","ruleId":' + (ConvertTo-ReJsonString $script:ReRuleId) +
            ',"cleared":2,"stillPresent":1,"attemptsMax":1,"downgraded":false,"pluginVersion":"1.35.0"}'
        $lp = Write-ReUtf8File -Name 'lifecycle.jsonl' -Lines @($line)
        $r = Read-LifecycleLog -LogPaths @($lp)
        $r.Records | Should -Be 1
        $keys = @($r.ByRule.Keys | ForEach-Object { [string]$_ })
        $keys.Count | Should -Be 1
        (Test-ReSame $keys[0] $script:ReRuleId) | Should -BeTrue -Because ('rule read as ' + (ConvertTo-ReEscaped $keys[0]))
        [int]$r.ByRule[$keys[0]].cleared | Should -Be 2
    }

    It 'REL3-E: show-stats.ps1''s Read-StatsLines returns a stats row''s non-ASCII path as written' {
        $stats = Write-ReUtf8File -Name 'stats-show.jsonl' -Lines @((Get-ReStatsLine))
        $rows = @(Read-ReShowStatsLines $stats)
        $rows.Count | Should -Be 1
        (Test-ReSame ([string]$rows[0].path) $script:RePath) | Should -BeTrue -Because ('path read as ' + (ConvertTo-ReEscaped ([string]$rows[0].path)))
    }

    It 'REL3-E: export-otel.ps1''s Read-StatsLines returns a stats row''s non-ASCII path, and a capture record''s message, as written' {
        $stats = Write-ReUtf8File -Name 'stats-otel.jsonl' -Lines @((Get-ReStatsLine))
        $rows = @(Read-ReOtelStatsLines -File $stats)
        $rows.Count | Should -Be 1
        (Test-ReSame ([string]$rows[0].path) $script:RePath) | Should -BeTrue -Because ('path read as ' + (ConvertTo-ReEscaped ([string]$rows[0].path)))
        $cap = Write-ReUtf8File -Name 'capture-otel.jsonl' -Lines @((Get-ReCaptureLine))
        $caps = @(Read-ReOtelStatsLines -File $cap)
        (Test-ReSame ([string]$caps[0].message) $script:ReMessage) | Should -BeTrue -Because ('message read as ' + (ConvertTo-ReEscaped ([string]$caps[0].message)))
    }

    It 'REL3-E control: a UTF-8 file WITH a byte order mark reads as written through every reader, at the base and the head' {
        # Windows PowerShell 5.1's Get-Content honours a BOM, so this passes at the base on both hosts; at the head it
        # shows the explicit UTF-8 read still strips the mark (a kept U+FEFF would break the first line's JSON).
        $log = Write-ReUtf8File -Name 'bom-diagnostics.jsonl' -Lines @((Get-ReCaptureLine)) -Bom
        $recs = @(Read-DogfoodLog -LogPath $log)
        $recs.Count | Should -Be 1
        (Test-ReSame ([string]$recs[0].message) $script:ReMessage) | Should -BeTrue
        $stats = Write-ReUtf8File -Name 'bom-stats.jsonl' -Lines @((Get-ReStatsLine)) -Bom
        (Test-ReSame ([string]@(Read-ReShowStatsLines $stats)[0].path) $script:RePath) | Should -BeTrue
        (Test-ReSame ([string]@(Read-ReOtelStatsLines -File $stats)[0].path) $script:RePath) | Should -BeTrue
        $line = '{"ruleId":' + (ConvertTo-ReJsonString $script:ReRuleId) + ',"cleared":1,"stillPresent":0,"pluginVersion":"1.35.0"}'
        $lp = Write-ReUtf8File -Name 'bom-lifecycle.jsonl' -Lines @($line) -Bom
        (Test-ReSame ([string]@((Read-LifecycleLog -LogPaths @($lp)).ByRule.Keys)[0]) $script:ReRuleId) | Should -BeTrue
        # The other two readers too (the leg's review, round 6, W6): every one of the six reads the BOM file as written.
        $annLine = '{"hash":"rel3e0002","ruleId":"PSAvoidUsingCmdletAliases","verdict":"false-positive","rationale":' +
            (ConvertTo-ReJsonString $script:ReRationale) + ',"ts":"2026-12-10T00:00:00.0000000Z"}'
        $ann = Write-ReUtf8File -Name 'bom-annotations.jsonl' -Lines @($annLine) -Bom
        $map = Read-DogfoodAnnotations -AnnotationsPath $ann
        $map.ContainsKey('rel3e0002') | Should -BeTrue
        (Test-ReSame ([string]$map['rel3e0002'].rationale) $script:ReRationale) | Should -BeTrue
        $blank = Write-ReUtf8File -Name 'bom-blank.jsonl' -Lines @(([string][char]0x3000) + ([string][char]0x3000)) -Bom
        (& $script:ReModule { param($p) Test-DogfoodLogNonEmpty -LogPath $p } $blank) | Should -BeFalse -Because 'its only line is white space'
        (& $script:ReModule { param($p) Test-DogfoodLogNonEmpty -LogPath $p } $log) | Should -BeTrue -Because 'the capture line is text'
    }
}
