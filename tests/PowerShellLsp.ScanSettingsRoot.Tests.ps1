#Requires -Version 5.1

# Which settings file governs a scan rooted below the repository's, and a file whose name holds characters a path or
# a URI reads specially (Pester 5) -- dispatch 000324, B1i: the two certification routes dispatch 000312 (B1h) found,
# on the owner's rulings REL1-R1 to REL1-R3 (2026-12-07).
#
#   REL1-R1  the settings lookup for a scanned file walks up past the scan root to the repository root (the nearest
#            directory at or above the scan root that holds a .git entry), so a scan of src\ is governed by the
#            repository's root settings file; a settings file nearer the analyzed file still wins.
#   REL1-R2  with no repository root, a settings file above the scan root that a scanned file has no nearer settings
#            file than makes a managed scan NOT CERTIFIED (policy-settings-above-root) and every scan warn, naming it.
#   REL1-R3  a file whose name holds wildcard characters is analyzed, re-surfaced and reported like any other: the
#            ProhibitedSuppressions pass hands Invoke-ScriptAnalyzer an escaped path (it has no -LiteralPath), and the
#            daemon spells each document's URI as PowerShell Editor Services publishes it.
#
# THREE LAYERS. (1) Pure units: the repository root, the settings file above a root, the warning, the managed verdict,
# and the URI spelling. (2) The suppression pass, run in a child of this host with the vendored PSScriptAnalyzer.
# (3) The real daemon through scripts/lsp-scan.ps1, every ambient plugin variable cleared, the scan, its daemon and
# PSES all on the host running the test (-PsHost), so the Windows PowerShell 5.1 leg measures 5.1 and every
# PowerShell 7 leg measures 7. Fixtures live under $TestDrive; the REL1-R2 tests first check that no .git lies above
# it, and are skipped, saying so, where one does.
#
# The tests named 'B1i-R1:', 'B1i-R2:', 'B1i-R3:' and 'B1i-URI:' fail with abc5789's scripts (the base this leg
# started from) -- most of the units because the functions they call are new there; the tests named 'B1i control:'
# pass there too. ASCII-only (PS 5.1 em-dash trap); StrictMode-safe.

$script:SrOnWindows = if (Test-Path 'Variable:\IsWindows') { [bool]$IsWindows } else { $true }
$script:SrOnLinux = (Test-Path 'Variable:\IsLinux') -and [bool]$IsLinux
$script:SrOnMacOS = (Test-Path 'Variable:\IsMacOS') -and [bool]$IsMacOS
$script:SrUnsupported = -not ($script:SrOnWindows -or $script:SrOnLinux -or $script:SrOnMacOS)

BeforeAll {
    # The flags above exist only while Pester discovers the tests (they feed -Skip); the run needs its own.
    $script:SrOnWindows = if (Test-Path 'Variable:\IsWindows') { [bool]$IsWindows } else { $true }
    $script:SrRepo = Split-Path -Parent $PSScriptRoot
    $script:SrScripts = Join-Path $script:SrRepo 'scripts'
    . (Join-Path $script:SrRepo 'scripts/lib/lsp-common.ps1')
    . (Join-Path $script:SrRepo 'scripts/lib/lsp-scan-common.ps1')
    . (Join-Path $script:SrRepo 'scripts/lib/lsp-scan-receipt.ps1')
    . (Join-Path $script:SrRepo 'scripts/lib/lsp-policy.ps1')
    $script:SrU8 = New-Object System.Text.UTF8Encoding($false)

    function New-SrTree {
        # A directory under $TestDrive holding the given files (relative path -> text; a key ending in '/' is a
        # directory), returned as its full path.
        param([hashtable]$Files = @{})
        $root = Join-Path $TestDrive ('sr-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        foreach ($k in @($Files.Keys)) {
            $p = Join-Path $root ([string]$k)
            if (([string]$k).EndsWith('/')) { [void][System.IO.Directory]::CreateDirectory($p); continue }
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($p))
            [System.IO.File]::WriteAllText($p, [string]$Files[$k], $script:SrU8)
        }
        return [System.IO.Path]::GetFullPath($root)
    }
    function Test-SrGitAbove {
        # Whether any directory at or above $Path holds a .git entry -- written out here, not Get-ScanRepositoryRoot, so
        # the precondition reads the same against any tree's scripts.
        param([string]$Path)
        $d = [System.IO.Path]::GetFullPath($Path)
        while (-not [string]::IsNullOrWhiteSpace($d)) {
            if (Test-Path -LiteralPath (Join-Path $d '.git')) { return $true }
            $p = [System.IO.Path]::GetDirectoryName($d)
            if ([string]::IsNullOrWhiteSpace($p) -or $p -eq $d) { break }
            $d = $p
        }
        return $false
    }
    $script:SrGitAboveTestDrive = Test-SrGitAbove -Path $TestDrive
}

Describe 'The repository root and a settings file above a scan root (dispatch 000324 B1i, owner rulings REL1-R1 and REL1-R2)' {

    It 'B1i-R1: Get-ScanRepositoryRoot is the nearest directory at or above the scan root that holds .git -- a directory, or a file' {
        $t = New-SrTree @{ 'repo/.git/' = ''; 'repo/src/deep/a.ps1' = 'gci'; 'wt/.git' = "gitdir: ../x/.git/worktrees/wt`n"; 'wt/src/b.ps1' = 'gci'; 'outer/.git/' = ''; 'outer/inner/.git/' = ''; 'outer/inner/src/c.ps1' = 'gci' }
        Get-ScanRepositoryRoot -Root (Join-Path $t 'repo/src/deep') | Should -BeExactly (Join-Path $t 'repo')
        Get-ScanRepositoryRoot -Root (Join-Path $t 'repo') | Should -BeExactly (Join-Path $t 'repo') -Because 'the scan root itself counts'
        Get-ScanRepositoryRoot -Root (Join-Path $t 'wt/src') | Should -BeExactly (Join-Path $t 'wt') -Because 'a .git FILE (a worktree or a submodule) marks a repository root too'
        Get-ScanRepositoryRoot -Root (Join-Path $t 'outer/inner/src') | Should -BeExactly (Join-Path $t 'outer/inner') -Because 'the NEAREST one wins'
    }

    It 'B1i-R1: a repository directory whose name holds wildcard characters is probed literally' {
        $t = New-SrTree @{ 'p[1]/.git/' = ''; 'p[1]/src/a.ps1' = 'gci'; 'p1/src/a.ps1' = 'gci' }
        Get-ScanRepositoryRoot -Root (Join-Path $t 'p[1]/src') | Should -BeExactly (Join-Path $t 'p[1]')
    }

    It 'B1i-R1: with no .git at or above the scan root, the repository root is empty' {
        if ($script:SrGitAboveTestDrive) { Set-ItResult -Skipped -Because ('a .git lies at or above ' + $TestDrive + ', so a tree with no repository root cannot be built here'); return }
        $t = New-SrTree @{ 'repo/src/a.ps1' = 'gci' }
        Get-ScanRepositoryRoot -Root (Join-Path $t 'repo/src') | Should -BeExactly ''
        Get-ScanRepositoryRoot -Root '' | Should -BeExactly ''
    }

    It 'B1i-R2: Get-ScanSettingsAboveRoot names the NEAREST settings file above the scan root when a scanned file has none nearer' {
        $t = New-SrTree @{ 'PSScriptAnalyzerSettings.psd1' = '@{ }'; 'a/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'a/b/root/x.ps1' = 'gci'; 'a/b/root/sub/y.ps1' = 'gci' }
        $root = Join-Path $t 'a/b/root'
        $files = @((Join-Path $root 'x.ps1'), (Join-Path $root 'sub/y.ps1'))
        Get-ScanSettingsAboveRoot -Files $files -Root $root | Should -BeExactly (Join-Path $t 'a/PSScriptAnalyzerSettings.psd1')
    }

    It 'B1i-R2: ONE scanned file with no nearer settings file is enough, though another has its own' {
        $t = New-SrTree @{ 'PSScriptAnalyzerSettings.psd1' = '@{ }'; 'root/x.ps1' = 'gci'; 'root/sub/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'root/sub/y.ps1' = 'gci' }
        $root = Join-Path $t 'root'
        Get-ScanSettingsAboveRoot -Files @((Join-Path $root 'sub/y.ps1'), (Join-Path $root 'x.ps1')) -Root $root | Should -BeExactly (Join-Path $t 'PSScriptAnalyzerSettings.psd1')
    }

    It 'B1i-R2: a settings file nearer every scanned file wins -- the one above the scan root could govern none of them, and nothing is named' {
        $t = New-SrTree @{ 'PSScriptAnalyzerSettings.psd1' = '@{ }'; 'root/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'root/x.ps1' = 'gci'; 'two/sub/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'two/sub/y.ps1' = 'gci' }
        @(Get-ScanSettingsAboveRoot -Files @((Join-Path $t 'root/x.ps1')) -Root (Join-Path $t 'root')) -join '|' | Should -BeExactly '' -Because 'the scan root holds its own settings file'
        @(Get-ScanSettingsAboveRoot -Files @((Join-Path $t 'two/sub/y.ps1')) -Root (Join-Path $t 'two')) -join '|' | Should -BeExactly '' -Because 'the file''s own directory holds one (the nested refusal is a separate code)'
    }

    It 'B1i-R2: nothing above, no file, or no root -- nothing is named; a name that holds wildcard characters is probed literally' {
        $t = New-SrTree @{ 'root/x.ps1' = 'gci'; 'w[1]/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'w[1]/root/x.ps1' = 'gci'; 'w1/PSScriptAnalyzerSettings.psd1' = '@{ }' }
        Get-ScanSettingsAboveRoot -Files @() -Root (Join-Path $t 'w[1]/root') | Should -BeExactly ''
        Get-ScanSettingsAboveRoot -Files @((Join-Path $t 'root/x.ps1')) -Root '' | Should -BeExactly ''
        Get-ScanSettingsAboveRoot -Files @((Join-Path $t 'w[1]/root/x.ps1')) -Root (Join-Path $t 'w[1]/root') | Should -BeExactly (Join-Path $t 'w[1]/PSScriptAnalyzerSettings.psd1')
        if (-not (Test-SrGitAbove -Path $t)) {
            $none = Get-ScanSettingsAboveRoot -Files @((Join-Path $t 'root/x.ps1')) -Root (Join-Path $t 'root')
            if ($none -ne '') { $none | Should -Not -BeLike ($t + '*') -Because 'no settings file was written above root/ inside the fixture' }
        }
    }

    It 'B1i-R2: the warning names the settings file and the scan root, in the same words managed or not' {
        $w = Get-ScanSettingsAboveRootWarning -SettingsPath 'X:\repo\PSScriptAnalyzerSettings.psd1' -Root 'X:\repo\src'
        $w | Should -BeExactly ('lsp-scan: warning: X:\repo\PSScriptAnalyzerSettings.psd1 is a settings file in a directory above the scan root (X:\repo\src), and no repository root (a directory holding .git) lies above the scan root, so this scan does not consult it and the settings it declares did not govern the files scanned. Scan from the repository root, or from the directory that holds the settings file. See docs/repository-scanning.md.')
    }

    It 'B1i-R2: a managed verdict over a settings file above the root is NOT CERTIFIED with policy-settings-above-root, a declared certification code; none passed, none added; unmanaged refuses nothing' {
        $pol = Join-Path (New-SrTree @{ 'policy.psd1' = "@{ RequiredRules = @('PSAvoidGlobalVars') }`n" }) 'policy.psd1'
        $decl = Resolve-EffectivePolicy -Path $pol -Source 'cli'
        [bool]$decl.usable | Should -BeTrue
        $c = Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -SettingsAboveRoot @('X:\repo\PSScriptAnalyzerSettings.psd1')
        $c.Certified | Should -BeFalse
        @($c.Reasons) | Should -Contain 'policy-settings-above-root'
        @((Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -SettingsAboveRoot @('', $null)).Reasons) | Should -Not -Contain 'policy-settings-above-root'
        @((Test-ScanPolicyCertification -Mode 'closed' -Declared $decl).Reasons) | Should -Not -Contain 'policy-settings-above-root'
        (Test-ScanPolicyCertification -Mode 'open' -Declared $decl -SettingsAboveRoot @('X:\s.psd1')).Managed | Should -BeFalse
        $table = Get-PolicyReasonTable
        $table.Contains('policy-settings-above-root') | Should -BeTrue
        [string]$table['policy-settings-above-root'].Stage | Should -BeExactly 'certification'
    }
}

Describe 'The URI the daemon spells for a file is the one PowerShell Editor Services publishes (dispatch 000324 B1i, owner ruling REL1-R3)' {

    It 'B1i-R3: ConvertTo-ScanLiteralPathPattern puts a backtick before each backtick, [, ], * and ? -- the backtick too, which Windows PowerShell 5.1''s [WildcardPattern]::Escape leaves' {
        $bt = [string][char]96
        ConvertTo-ScanLiteralPathPattern -Path ('C:\x\p' + $bt + '[1]*?.ps1') | Should -BeExactly ('C:\x\p' + $bt + $bt + $bt + '[1' + $bt + ']' + $bt + '*' + $bt + '?.ps1')
        ConvertTo-ScanLiteralPathPattern -Path 'C:\x\plain (1).ps1' | Should -BeExactly 'C:\x\plain (1).ps1'
        ConvertTo-ScanLiteralPathPattern -Path '' | Should -BeExactly ''
    }

    It 'B1i-URI: ConvertTo-UriPathSegment keeps the RFC 3986 unreserved characters and percent-encodes every other UTF-8 byte' {
        ConvertTo-UriPathSegment -Segment 'AZaz09-._~' | Should -BeExactly 'AZaz09-._~'
        ConvertTo-UriPathSegment -Segment " !#`$%&'()+,;=@[]^``{}" | Should -BeExactly '%20%21%23%24%25%26%27%28%29%2B%2C%3B%3D%40%5B%5D%5E%60%7B%7D'
        ConvertTo-UriPathSegment -Segment ('caf' + [string][char]0x00E9) | Should -BeExactly 'caf%C3%A9'
        ConvertTo-UriPathSegment -Segment '' | Should -BeExactly ''
    }

    It 'B1i-URI: on Windows the key of the URI the daemon sends equals the key of the one PSES 4.6.0 published, for every character a file name may hold (measured; it differed for ! $ & '' ( ) + , ; = @, and [ ] on PowerShell 7)' -Skip:(-not $script:SrOnWindows) {
        # name -> the segment PSES 4.6.0 published for it (its publishDiagnostics URI, measured on both hosts at the base).
        $published = [ordered]@{
            'plain.ps1' = 'plain.ps1'; 'c x.ps1' = 'c%20x.ps1'; 'c!x.ps1' = 'c%21x.ps1'; 'c#x.ps1' = 'c%23x.ps1'; 'c$x.ps1' = 'c%24x.ps1'
            'c%x.ps1' = 'c%25x.ps1'; 'c&x.ps1' = 'c%26x.ps1'; "c'x.ps1" = 'c%27x.ps1'; 'c(x.ps1' = 'c%28x.ps1'; 'c)x.ps1' = 'c%29x.ps1'
            'c+x.ps1' = 'c%2Bx.ps1'; 'c,x.ps1' = 'c%2Cx.ps1'; 'c;x.ps1' = 'c%3Bx.ps1'; 'c=x.ps1' = 'c%3Dx.ps1'; 'c@x.ps1' = 'c%40x.ps1'
            'c[x.ps1' = 'c%5Bx.ps1'; 'c]x.ps1' = 'c%5Dx.ps1'; 'c^x.ps1' = 'c%5Ex.ps1'; 'c`x.ps1' = 'c%60x.ps1'; 'c{x.ps1' = 'c%7Bx.ps1'
            'c}x.ps1' = 'c%7Dx.ps1'; 'c~x.ps1' = 'c~x.ps1'; 'br[1].ps1' = 'br%5B1%5D.ps1'
        }
        $published[('accent' + [string][char]0x00E9 + '.ps1')] = 'accent%C3%A9.ps1'
        foreach ($name in @($published.Keys)) {
            $path = 'C:\Work Dir\b(1)\' + $name
            $ours = ConvertTo-FileUri $path
            $theirs = 'file:///c:/Work%20Dir/b%281%29/' + $published[$name]
            (ConvertTo-UriKey $ours) | Should -BeExactly (ConvertTo-UriKey $theirs) -Because ('the daemon must find PSES''s publication for ' + $name + ' (ours: ' + $ours + ')')
            $ours | Should -Match '^file:///C:/' -Because 'the drive letter stays upper-case (landmine 1)'
            (ConvertFrom-FileUri $ours) | Should -BeExactly $path -Because 'the URI still names the same file'
        }
    }
}

Describe 'The ProhibitedSuppressions pass names exactly the file it was handed (dispatch 000324 B1i, owner ruling REL1-R3)' -Skip:$script:SrUnsupported {

    BeforeAll {
        $script:SpData = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-sarifscan-test-data' }
        New-Item -ItemType Directory -Force -Path $script:SpData | Out-Null
        $prov = Resolve-PsHost 'pwsh'
        if ($null -eq $prov) { $prov = (Get-Process -Id $PID).Path }
        $prevData = $env:CLAUDE_PLUGIN_DATA
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $env:CLAUDE_PLUGIN_DATA = $script:SpData
            & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:SrScripts 'ensure-pssa.ps1') 2>&1 | Out-Null
        } finally { $ErrorActionPreference = $prevEap; $env:CLAUDE_PLUGIN_DATA = $prevData }

        $sup = "function Get-Thing {`n    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '')]`n    param()`n    `$global:SpGlobal = 1`n}`n"
        $plain = "function Get-Other {`n    param()`n`n`n    `$global:SpPlain = 1`n}`n"
        $script:SpBt = 'p' + [string][char]96 + '[1].ps1'
        $files = @{ 'thing.ps1' = $sup; 'thing[1].ps1' = $sup; 'thing1.ps1' = $plain; 'thing[2].ps1' = $plain; 'thing2.ps1' = $sup; $script:SpBt = $sup; ('p' + [string][char]96 + '1.ps1') = $plain }
        if (-not $script:SrOnWindows) { $files['star*1.ps1'] = $sup; $files['star21.ps1'] = $plain }
        $script:SpTree = New-SrTree $files
        # Run the pass in a child of this host, as lsp-scan.ps1 runs it: one line per finding, '<leaf>|<rule>|<line>|<suppressed>'.
        $driver = Join-Path $script:SpTree 'drive-pass.ps1.txt'
        [System.IO.File]::WriteAllText($driver, (@(
                    'param([string]$Repo, [string]$Data, [string]$File)'
                    '$ErrorActionPreference = ''Stop'''
                    '$env:CLAUDE_PLUGIN_DATA = $Data'
                    '. (Join-Path $Repo ''scripts/lib/lsp-common.ps1'')'
                    '. (Join-Path $Repo ''scripts/lib/lsp-scan-common.ps1'')'
                    '$w = '''''
                    '$f = @(Invoke-ProhibitedSuppressionScan -Files @($File) -ProhibitedRules @(''PSAvoidGlobalVars'') -WarningOut ([ref]$w))'
                    'if ($w -ne '''') { ''warning|'' + $w }'
                    'foreach ($x in $f) { [System.IO.Path]::GetFileName([string]$x.file) + ''|'' + [string]$x.ruleId + ''|'' + [int]$x.line + ''|'' + ([string]$x.message).Contains(''SUPPRESSED in source'') }'
                    '''done'''
                ) -join "`n"), $script:SrU8)
        $exe = (Get-Process -Id $PID).Path
        $script:Sp = @{}
        $names = @('thing.ps1', 'thing[1].ps1', 'thing[2].ps1', $script:SpBt)
        if (-not $script:SrOnWindows) { $names += 'star*1.ps1' }
        foreach ($n in $names) {
            $run = & $exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command ('& ([scriptblock]::Create([System.IO.File]::ReadAllText(''' + $driver.Replace("'", "''") + '''))) -Repo ''' + $script:SrRepo.Replace("'", "''") + ''' -Data ''' + $script:SpData.Replace("'", "''") + ''' -File ''' + (Join-Path $script:SpTree $n).Replace("'", "''") + '''') 2>&1
            $script:Sp[$n] = @($run | ForEach-Object { [string]$_ })
        }
    }

    It 'every pass ran to its end and the vendored analyzer was found (this Describe cannot pass vacuously)' {
        foreach ($k in @($script:Sp.Keys)) {
            @($script:Sp[$k]) | Should -Contain 'done' -Because ($k + ': ' + (@($script:Sp[$k]) -join ' / '))
            @($script:Sp[$k] | Where-Object { $_ -like 'warning|*' }).Count | Should -Be 0 -Because ($k + ': ' + (@($script:Sp[$k]) -join ' / '))
        }
    }

    It 'B1i control: a plain name -- its suppressed finding is re-surfaced under its own rule id, on its own line' {
        @($script:Sp['thing.ps1'] | Where-Object { $_ -ne 'done' }) -join ';' | Should -BeExactly 'thing.ps1|PSAvoidGlobalVars|4|True'
    }

    It 'B1i-R3: thing[1].ps1 -- ITS suppression is re-surfaced (the pass analyzed thing1.ps1, which suppresses nothing, and re-surfaced nothing)' {
        @($script:Sp['thing[1].ps1'] | Where-Object { $_ -ne 'done' }) -join ';' | Should -BeExactly 'thing[1].ps1|PSAvoidGlobalVars|4|True'
    }

    It 'B1i-R3: a name holding a backtick beside [ and ] -- its suppression is re-surfaced, once (Windows PowerShell 5.1''s [WildcardPattern]::Escape left the backtick: review finding R1)' {
        @($script:Sp[$script:SpBt] | Where-Object { $_ -ne 'done' }) -join ';' | Should -BeExactly ($script:SpBt + '|PSAvoidGlobalVars|4|True')
    }

    It 'B1i-R3: thing[2].ps1, which suppresses nothing -- nothing is re-surfaced (the pass analyzed thing2.ps1 and charged its suppression to thing[2].ps1)' {
        @($script:Sp['thing[2].ps1'] | Where-Object { $_ -ne 'done' }) -join ';' | Should -BeExactly ''
    }

    It 'B1i-R3: on Linux and macOS, star*1.ps1 -- its own suppression, once (a name holding * names only itself)' -Skip:$script:SrOnWindows {
        @($script:Sp['star*1.ps1'] | Where-Object { $_ -ne 'done' }) -join ';' | Should -BeExactly 'star*1.ps1|PSAvoidGlobalVars|4|True'
    }
}

Describe 'The two routes through the real daemon on this host, every ambient plugin variable cleared (dispatch 000324 B1i)' -Skip:$script:SrUnsupported {

    BeforeAll {
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'ScanHarness.Common.ps1')
        $script:RtScan = Join-Path $script:SrScripts 'lsp-scan.ps1'
        $script:RtExe = (Get-Process -Id $PID).Path
        $script:RtPsHost = $(if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' })
        $script:RtData = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-sarifscan-test-data' }
        New-Item -ItemType Directory -Force -Path $script:RtData | Out-Null
        $prov = Resolve-PsHost 'pwsh'
        if ($null -eq $prov) { $prov = $script:RtExe }
        $prevData = $env:CLAUDE_PLUGIN_DATA
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $env:CLAUDE_PLUGIN_DATA = $script:RtData
            & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:SrScripts 'ensure-pses.ps1') 2>&1 | Out-Null
            & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:SrScripts 'ensure-pssa.ps1') 2>&1 | Out-Null
        } finally { $ErrorActionPreference = $prevEap; $env:CLAUDE_PLUGIN_DATA = $prevData }

        # The repository's own rule reports 'repo-rule-ran' on every file it analyzes; a nearer settings file's rule
        # 'nested-rule-ran'; a decoy's 'decoy-ran'. Every module lives outside the scanned trees.
        function New-RtRule([string]$Name, [string]$Message) {
            $dir = New-SrTree @{ ($Name + '/' + $Name + '.psm1') = ((@(
                            ('function ' + $Name + ' {')
                            '    [CmdletBinding()]'
                            '    [OutputType([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]])]'
                            '    param([Parameter(Mandatory = $true)][System.Management.Automation.Language.ScriptBlockAst]$ScriptBlockAst)'
                            '    if ($null -ne $ScriptBlockAst.Parent) { return @() }'
                            ('    return @([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord]@{ Message = ''' + $Message + '''; Extent = $ScriptBlockAst.Extent; RuleName = $PSCmdlet.MyInvocation.InvocationName; Severity = ''Warning'' })')
                            '}'
                            ('Export-ModuleMember -Function ' + $Name)) -join "`n") + "`n") }
            return (Join-Path $dir $Name)
        }
        $repoRule = New-RtRule 'Measure-B1iRepoRule' 'repo-rule-ran'
        $nestedRule = New-RtRule 'Measure-B1iNestedRule' 'nested-rule-ran'
        $decoyRule = New-RtRule 'Measure-B1iDecoyRule' 'decoy-ran'
        function Get-RtCrp([string]$Module) { return ("@{ CustomRulePath = @('" + $Module.Replace("'", "''") + "'); IncludeDefaultRules = `$true }`n") }
        $sample = "function Get-Items { param() Write-Host 'x' }`ngci`n`$global:B1iGlobal = 1`n"
        $sup = "function Get-Thing {`n    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '')]`n    param()`n    `$global:SupGlobal = 1`n}`n"
        $policies = New-SrTree @{ 'global.psd1' = "@{ RequiredRules = @('PSAvoidGlobalVars') }`n"; 'sup.psd1' = "@{ ProhibitedSuppressions = @('PSAvoidGlobalVars') }`n" }
        $script:RtGlobal = Join-Path $policies 'global.psd1'
        $script:RtSup = Join-Path $policies 'sup.psd1'

        # REL1-R1 trees: a .git directory at the repository root.
        $script:RtGitRepo = Join-Path (New-SrTree @{ 'repo/.git/' = ''; 'repo/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $repoRule); 'repo/top.ps1' = $sample; 'repo/src/a.ps1' = $sample; 'repo/src/b.ps1' = $sample }) 'repo'
        $script:RtMid = Join-Path (New-SrTree @{ 'repo/.git/' = ''; 'repo/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $repoRule); 'repo/src/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $nestedRule); 'repo/src/sub/a.ps1' = $sample }) 'repo/src/sub'
        $script:RtNearer = Join-Path (New-SrTree @{ 'repo/.git/' = ''; 'repo/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $repoRule); 'repo/src/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $nestedRule); 'repo/src/a.ps1' = $sample }) 'repo/src'
        $script:RtNested = Join-Path (New-SrTree @{ 'repo/.git/' = ''; 'repo/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $repoRule); 'repo/src/a.ps1' = $sample; 'repo/src/lib/b.ps1' = $sample; 'repo/src/lib/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $decoyRule) }) 'repo/src'
        # REL1-R2 trees: no .git anywhere above.
        $script:RtNoGit = Join-Path (New-SrTree @{ 'repo/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $repoRule); 'repo/top.ps1' = $sample; 'repo/src/a.ps1' = $sample; 'repo/src/b.ps1' = $sample }) 'repo'
        $script:RtNoGitNearer = Join-Path (New-SrTree @{ 'repo/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $repoRule); 'repo/src/PSScriptAnalyzerSettings.psd1' = (Get-RtCrp $nestedRule); 'repo/src/a.ps1' = $sample }) 'repo/src/a.ps1'
        # REL1-R3: a ProhibitedSuppressions finding in a bracketed name beside a plain one; and the characters the URI
        # spelling dropped, each in one file name (on Linux and macOS * and ? too, which Windows does not allow).
        $script:RtBt = 'p' + [string][char]96 + '[1].ps1'
        $script:RtSupTree = Join-Path (New-SrTree @{ 'repo/thing.ps1' = $sup; 'repo/thing[1].ps1' = $sup; ('repo/' + $script:RtBt) = $sup }) 'repo'
        $uriFiles = @{}
        foreach ($c in @('!', '$', '&', "'", '(', ')', '+', ',', ';', '=', '@', '[', ']')) { $uriFiles[('names/c' + $c + 'x.ps1')] = "gci`n" }
        if (-not $script:SrOnWindows) { $uriFiles['names/c*x.ps1'] = "gci`n"; $uriFiles['names/c?x.ps1'] = "gci`n" }
        $script:RtUriTree = Join-Path (New-SrTree $uriFiles) 'names'
        $script:RtUriNames = @($uriFiles.Keys | ForEach-Object { ([string]$_).Substring(6) } | Sort-Object)

        function Invoke-RtScan {
            param([string]$Target, [string]$Policy = '', [string]$Mode = '')
            $out = Join-Path $TestDrive ('out-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sarif')
            $a = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:RtScan, $Target, '-Format', 'sarif', '-OutputPath', $out, '-PsHost', $script:RtPsHost)
            if ($Policy -ne '') { $a += @('-OrgPolicyPath', $Policy) }
            if ($Mode -ne '') { $a += @('-PolicyMode', $Mode) }
            $run = Invoke-SvChildProcess -HostExe $script:RtExe -CapMs 600000 -ArgumentList $a -ExtraEnv @{ CLAUDE_PLUGIN_DATA = $script:RtData } `
                -RemoveEnvPrefix @('CLAUDE_PLUGIN_OPTION_', 'POWERSHELL_LSP_')
            $text = Read-SvTextFile -Path $out
            $sarif = $null; $msgs = ''; $fileResults = @(); $pol = $null; $notAnalyzed = @()
            if (-not [string]::IsNullOrWhiteSpace($text)) {
                $sarif = $text | ConvertFrom-Json
                $res = @(@($sarif.runs[0].results) | Where-Object { $null -ne $_ })
                $msgs = (@($res | ForEach-Object { [string]$_.message.text }) -join ' | ')
                # '<uri>|<rule id>', a re-surfaced suppression '<uri>|s:<rule id>', a custom marker rule '<uri>|m:<its message>'
                # (a custom rule's id is Module\Function; its message is what names it here).
                $fileResults = @($res | ForEach-Object {
                        $m = [string]$_.message.text
                        $uri = [string]$_.locations[0].physicalLocation.artifactLocation.uri
                        if ($m -match '^(repo-rule-ran|nested-rule-ran|decoy-ran)$') { $uri + '|m:' + $Matches[1] }
                        elseif ($m.Contains('SUPPRESSED in source')) { $uri + '|s:' + [string]$_.ruleId }
                        else { $uri + '|' + [string]$_.ruleId } } | Sort-Object -Unique)
                $inv = $sarif.runs[0].invocations[0]
                if ($null -ne $inv.PSObject.Properties['properties']) { $pol = $inv.properties.policy }
                if ($null -ne $inv.PSObject.Properties['toolExecutionNotifications']) {
                    $notAnalyzed = @(@($inv.toolExecutionNotifications) | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['locations'] } | ForEach-Object { [string]$_.locations[0].physicalLocation.artifactLocation.uri })
                }
            }
            return @{ Exit = [int]$run.ExitCode; Err = [string]$run.Err; Sarif = $sarif; Msgs = $msgs; FileResults = $fileResults; Policy = $pol; NotAnalyzed = $notAnalyzed; TimedOut = [bool]$run.TimedOut }
        }

        $script:Rt = @{}
        $script:Rt.Root = Invoke-RtScan -Target $script:RtGitRepo -Policy $script:RtGlobal -Mode 'closed'
        $script:Rt.Subdir = Invoke-RtScan -Target (Join-Path $script:RtGitRepo 'src') -Policy $script:RtGlobal -Mode 'closed'
        $script:Rt.File = Invoke-RtScan -Target (Join-Path $script:RtGitRepo 'src/a.ps1') -Policy $script:RtGlobal -Mode 'closed'
        $script:Rt.Mid = Invoke-RtScan -Target $script:RtMid -Policy $script:RtGlobal -Mode 'closed'
        $script:Rt.Nearer = Invoke-RtScan -Target $script:RtNearer -Policy $script:RtGlobal -Mode 'closed'
        $script:Rt.Nested = Invoke-RtScan -Target $script:RtNested -Policy $script:RtGlobal -Mode 'closed'
        if (-not $script:SrGitAboveTestDrive) {
            $script:Rt.AboveManaged = Invoke-RtScan -Target (Join-Path $script:RtNoGit 'src') -Policy $script:RtGlobal -Mode 'closed'
            $script:Rt.AboveOpen = Invoke-RtScan -Target (Join-Path $script:RtNoGit 'src')
            $script:Rt.AboveNearer = Invoke-RtScan -Target $script:RtNoGitNearer -Policy $script:RtGlobal -Mode 'closed'
        }
        $script:Rt.Sup = Invoke-RtScan -Target $script:RtSupTree -Policy $script:RtSup -Mode 'closed'
        $script:Rt.Uri = Invoke-RtScan -Target $script:RtUriTree
    }

    It 'every scan ran to its report (this Describe cannot pass vacuously)' {
        $script:Rt.Count | Should -BeGreaterOrEqual 8
        foreach ($k in @($script:Rt.Keys)) {
            $script:Rt[$k].TimedOut | Should -BeFalse -Because ($k + ' must finish')
            $script:Rt[$k].Sarif | Should -Not -BeNullOrEmpty -Because ($k + ' must write its SARIF; stderr: ' + $script:Rt[$k].Err)
        }
    }

    It 'B1i control: a managed scan of the repository root runs the repository''s rule and the required one, and certifies -- unchanged' {
        $m = $script:Rt.Root
        $m.Exit | Should -Be 0 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'certified'
        $m.Msgs | Should -Match 'repo-rule-ran'
        @($m.FileResults) | Should -Contain 'src/a.ps1|PSAvoidGlobalVars'
    }

    It 'B1i-R1: a managed scan of src\ below the repository''s settings file runs the repository''s rule on every file and certifies (it certified without it)' {
        $m = $script:Rt.Subdir
        $m.Exit | Should -Be 0 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'certified'
        @($m.FileResults) | Should -Contain 'a.ps1|m:repo-rule-ran'
        @($m.FileResults) | Should -Contain 'b.ps1|m:repo-rule-ran'
        @($m.FileResults) | Should -Contain 'a.ps1|PSAvoidGlobalVars'
    }

    It 'B1i-R1: a managed scan of the one file src\a.ps1 runs the repository''s rule and certifies (it certified without it)' {
        $m = $script:Rt.File
        $m.Exit | Should -Be 0 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'certified'
        @($m.FileResults) | Should -Contain 'a.ps1|m:repo-rule-ran'
    }

    It 'B1i-R1: a settings file between the scan root and the repository root governs -- the nearest one wins (it governed nothing)' {
        $m = $script:Rt.Mid
        $m.Exit | Should -Be 0 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'certified'
        @($m.FileResults) | Should -Contain 'a.ps1|m:nested-rule-ran'
        $m.Msgs | Should -Not -Match 'repo-rule-ran'
    }

    It 'B1i control: a settings file in the scan root itself still wins over the repository root''s' {
        $m = $script:Rt.Nearer
        $m.Policy.certification | Should -BeExactly 'certified' -Because ('stderr: ' + $m.Err)
        @($m.FileResults) | Should -Contain 'a.ps1|m:nested-rule-ran'
        $m.Msgs | Should -Not -Match 'repo-rule-ran'
    }

    It 'B1i control: a settings file nested below the scan root is still refused (policy-settings-nested), unchanged' {
        $m = $script:Rt.Nested
        $m.Exit | Should -Be 4 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'not-certified'
        @($m.Policy.reasons) | Should -Contain 'policy-settings-nested'
        @($m.Policy.reasons) | Should -Not -Contain 'policy-settings-above-root'
    }

    It 'B1i-R2: no repository root -- a managed scan of src\ is NOT CERTIFIED with policy-settings-above-root, and its warning names the file (it certified)' {
        if ($script:SrGitAboveTestDrive) { Set-ItResult -Skipped -Because ('a .git lies at or above ' + $TestDrive); return }
        $m = $script:Rt.AboveManaged
        $m.Exit | Should -Be 4 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'not-certified'
        @($m.Policy.reasons) | Should -Contain 'policy-settings-above-root'
        $m.Err | Should -Match ([regex]::Escape('lsp-scan: warning: ' + (Join-Path $script:RtNoGit 'PSScriptAnalyzerSettings.psd1') + ' is a settings file in a directory above the scan root'))
        $m.Err | Should -Match 'policy-settings-above-root'
    }

    It 'B1i-R2: no repository root -- an unmanaged scan warns in the same words and proceeds as before (exit 0, the same findings)' {
        if ($script:SrGitAboveTestDrive) { Set-ItResult -Skipped -Because ('a .git lies at or above ' + $TestDrive); return }
        $m = $script:Rt.AboveOpen
        $m.Exit | Should -Be 0 -Because ('stderr: ' + $m.Err)
        $m.Err | Should -Match ([regex]::Escape('lsp-scan: warning: ' + (Join-Path $script:RtNoGit 'PSScriptAnalyzerSettings.psd1') + ' is a settings file in a directory above the scan root'))
        @($m.FileResults) | Should -Contain 'a.ps1|PSAvoidUsingCmdletAliases'
        $m.Msgs | Should -Not -Match 'repo-rule-ran' -Because 'with no repository root the lookup still stops at the scan root'
    }

    It 'B1i control: no repository root, a settings file in the scanned file''s own directory -- it governs and the scan certifies; nothing above is named' {
        if ($script:SrGitAboveTestDrive) { Set-ItResult -Skipped -Because ('a .git lies at or above ' + $TestDrive); return }
        $m = $script:Rt.AboveNearer
        $m.Exit | Should -Be 0 -Because ('stderr: ' + $m.Err)
        $m.Policy.certification | Should -BeExactly 'certified'
        @($m.FileResults) | Should -Contain 'a.ps1|m:nested-rule-ran'
        $m.Err | Should -Not -Match 'above the scan root'
    }

    It 'B1i control: a plain name -- its prohibited suppression is re-surfaced' {
        @($script:Rt.Sup.FileResults) | Should -Contain 'thing.ps1|s:PSAvoidGlobalVars' -Because ('stderr: ' + $script:Rt.Sup.Err)
    }

    It 'B1i-R3: thing[1].ps1, and a name holding a backtick beside [ and ], are analyzed and their prohibited suppressions re-surfaced, and the managed scan certifies (5.1 re-surfaced nothing and certified; PowerShell 7 never analyzed them)' {
        $m = $script:Rt.Sup
        @($m.NotAnalyzed) | Should -Not -Contain 'thing[1].ps1' -Because ('stderr: ' + $m.Err)
        @($m.FileResults) | Should -Contain 'thing[1].ps1|s:PSAvoidGlobalVars'
        @($m.NotAnalyzed) | Should -Not -Contain $script:RtBt
        @($m.FileResults) | Should -Contain ($script:RtBt + '|s:PSAvoidGlobalVars')
        $m.Policy.certification | Should -BeExactly 'certified'
        $m.Exit | Should -Be 0
    }

    It 'B1i-URI: a file whose name holds any of ! $ & '' ( ) + , ; = @ [ ] (and * ? off Windows) is analyzed and reported like any other (it was never analyzed)' {
        $m = $script:Rt.Uri
        @($m.NotAnalyzed).Count | Should -Be 0 -Because ('not analyzed: ' + (@($m.NotAnalyzed) -join ', ') + '; stderr: ' + $m.Err)
        $m.Exit | Should -Be 0
        foreach ($n in $script:RtUriNames) { @($m.FileResults) | Should -Contain ($n + '|PSAvoidUsingCmdletAliases') }
    }
}
