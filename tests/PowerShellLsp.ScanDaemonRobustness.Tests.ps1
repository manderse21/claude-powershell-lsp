#Requires -Version 5.1

# Product robustness, scan and daemon (Pester 5) -- dispatch 000325, REL2, on the owner's rulings REL2-R1 to REL2-R6
# (2026-12-07 and 2026-12-08):
#
#   A  REL2-R1  a scan child never receives formatOnEdit or orgPolicy under a spelling EITHER runtime reads: the two scan
#               routines decide spellings with Test-ScanOptionSpelling, not the scan host's own comparison.
#   B  REL2-R2  a Windows PowerShell 5.1 child the plugin starts gets a module path without PowerShell 7's directories,
#               so a PowerShell 7 scan given -PsHost powershell, and a session whose ps_host is powershell, analyze.
#   C           lsp-query.ps1 uses a rooted -File as given.
#   D           a mid-session respawn whose initialize times out spends the respawn budget like any failed respawn.
#   E           measured, NOT reproduced: a cache hit already carries the status a fresh pass would (dispatch 000315
#               changed what a hit returns). Its tests are controls that hold that.
#   F  REL2-R4  a scan root whose final path leads the settings walk to a repository root or a settings file the path
#               as given does not is NOT CERTIFIED when managed (policy-scan-root-aliased); unmanaged warns.
#   G  REL2-R5  the settings file PSES and Invoke-Formatter are handed is exactly the one resolved: a copy under the
#               data root when its path holds * ? [ ]; with no copy, policy-settings-path-wildcard.
#
# THE INSTRUMENTS. Units call the functions; the stand-in language server (tests/LspDouble.Common.ps1) drives the REAL
# daemon for C, D and E; scripts/lsp-scan.ps1 and the real hooks drive the REAL daemon and PSES for B, F and G, every
# ambient plugin variable cleared, on the host running this file (-PsHost), except where a test names its hosts.
#
# RED AT THE BASE. The tests named 'REL2-A:' ... 'REL2-G:' fail with the scripts of 88eada1 (the base this leg started
# from) -- most units because the function they call is new there -- with these exceptions, measured: 'REL2-C:' fails on
# PowerShell 7 only (Windows PowerShell 5.1 threw on the joined path and fell back to it as given), and the tests named
# 'REL2 control' and 'REL2-E control' pass at the base too. Run with this tree's tests/ (the stand-in carries
# 'initializeByStart', dispatch 000325). Every process a test starts is stopped by it and proved gone. ASCII-only (PS 5.1
# em-dash trap); StrictMode-safe. -FullNameFilter '*000325*' selects this file.

$script:RbOnWindows = if (Test-Path 'Variable:\IsWindows') { [bool]$IsWindows } else { $true }
$script:RbUnsupported = -not ($script:RbOnWindows -or ((Test-Path 'Variable:\IsLinux') -and [bool]$IsLinux) -or ((Test-Path 'Variable:\IsMacOS') -and [bool]$IsMacOS))
$script:RbPs51Path = $(if ($script:RbOnWindows -and -not [string]::IsNullOrWhiteSpace($env:SystemRoot)) { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' } else { '' })
$script:RbBothHosts = $script:RbOnWindows -and ($script:RbPs51Path -ne '') -and (Test-Path -LiteralPath $script:RbPs51Path) -and ($null -ne (Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue))

BeforeAll {
    # The flags above exist only while Pester discovers the tests (they feed -Skip); the run needs its own.
    $script:RbOnWindows = if (Test-Path 'Variable:\IsWindows') { [bool]$IsWindows } else { $true }
    $script:RbPs51Path = $(if ($script:RbOnWindows -and -not [string]::IsNullOrWhiteSpace($env:SystemRoot)) { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' } else { '' })
    $script:RbPwshPath = [string](@(Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1 | ForEach-Object { $_.Source })
    $script:RbRepo = Split-Path -Parent $PSScriptRoot
    $script:RbScripts = Join-Path $script:RbRepo 'scripts'
    . (Join-Path $script:RbRepo 'scripts/lib/lsp-common.ps1')
    . (Join-Path $script:RbRepo 'scripts/lib/lsp-scan-common.ps1')
    . (Join-Path $script:RbRepo 'scripts/lib/lsp-scan-receipt.ps1')
    . (Join-Path $script:RbRepo 'scripts/lib/lsp-policy.ps1')
    $script:RbU8 = New-Object System.Text.UTF8Encoding($false)
    $script:RbHostExe = (Get-Process -Id $PID).Path

    function New-RbTree {
        # A directory under $TestDrive holding the given files (relative path -> text; a key ending in '/' is a directory).
        param([hashtable]$Files = @{})
        $root = Join-Path $TestDrive ('rb-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        foreach ($k in @($Files.Keys)) {
            $p = Join-Path $root ([string]$k)
            if (([string]$k).EndsWith('/')) { [void][System.IO.Directory]::CreateDirectory($p); continue }
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($p))
            [System.IO.File]::WriteAllText($p, [string]$Files[$k], $script:RbU8)
        }
        return [System.IO.Path]::GetFullPath($root)
    }

    function Get-RbCleanWinPsModulePath {
        # The module path a powershell.exe started by THIS test should have, computed without the tree under test: the value
        # PowerShell 7's call operator gives one (read from one), or, under Windows PowerShell 5.1, this process's own.
        if ($PSVersionTable.PSEdition -eq 'Desktop') { return [string]$env:PSModulePath }
        $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { return ((@(& $script:RbPs51Path -NoLogo -NoProfile -Command '[Environment]::GetEnvironmentVariable(''PSModulePath'')' 2>$null) -join '').Trim()) }
        finally { $ErrorActionPreference = $prev }
    }

    function Invoke-RbChild {
        # One child of $Exe with every CLAUDE_PLUGIN_OPTION_* and POWERSHELL_LSP_* variable removed, $Env added (a $null
        # value removes the variable), stdin $Stdin; @{ Exit; Out; Err; TimedOut }. Both streams are read asynchronously,
        # never merged into this runspace (5.1 would turn a child's stderr into a terminating error). No CreateNoWindow: a
        # Windows PowerShell 5.1 parent writes a byte order mark ahead of stdin, which only a child on this console strips.
        param([string]$Exe, [string[]]$ArgList, [hashtable]$Env = @{}, [string]$Stdin = '', [int]$CapMs = 600000, [string]$WorkingDirectory = '')
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $Exe; $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        if ($WorkingDirectory -ne '') { $psi.WorkingDirectory = $WorkingDirectory }
        Add-ProcessArguments $psi $ArgList
        foreach ($name in @($psi.EnvironmentVariables.Keys)) {
            $n = [string]$name
            if ($n.StartsWith('CLAUDE_PLUGIN_OPTION_', [System.StringComparison]::OrdinalIgnoreCase) -or
                $n.StartsWith('POWERSHELL_LSP_', [System.StringComparison]::OrdinalIgnoreCase)) { $psi.EnvironmentVariables.Remove($n) }
        }
        foreach ($k in @($Env.Keys)) {
            if ($null -eq $Env[$k]) { $psi.EnvironmentVariables.Remove([string]$k) } else { $psi.EnvironmentVariables[[string]$k] = [string]$Env[$k] }
        }
        $p = [System.Diagnostics.Process]::Start($psi)
        try {
            $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
            if ($Stdin -ne '') { $b = $script:RbU8.GetBytes($Stdin); $p.StandardInput.BaseStream.Write($b, 0, $b.Length); $p.StandardInput.BaseStream.Flush() }
            $p.StandardInput.Close()
            $timedOut = $false
            if (-not $p.WaitForExit($CapMs)) { $timedOut = $true; try { $p.Kill() } catch { } ; [void]$p.WaitForExit(5000) }
            [void]$so.Wait(10000); [void]$se.Wait(10000)
            $code = $(if ($p.HasExited) { $p.ExitCode } else { -999 })
            return [pscustomobject]@{ Exit = $code; Out = [string]$so.Result; Err = [string]$se.Result; TimedOut = $timedOut }
        } finally { $p.Dispose() }
    }
}

Describe 'A scan child never receives formatOnEdit or orgPolicy under a spelling either runtime reads (dispatch 000325 REL2-A, owner ruling REL2-R1)' {

    BeforeAll {
        $script:RaZw = [string][char]0x200B   # PowerShell 7 reads U+200B ZERO WIDTH SPACE as nothing; 5.1 does not
        $script:RaMc = [string][char]0xA7F2   # Windows PowerShell 5.1 reads U+A7F2 as nothing; PowerShell 7 reads it as c
        $script:RaFmt = @(('CLAUDE_PLUGIN_OPTION_format' + $script:RaZw + 'OnEdit'), ('CLAUDE_PLUGIN_OPTION_format' + $script:RaMc + 'OnEdit'))
        $script:RaPol = @(('CLAUDE_PLUGIN_OPTION_org' + $script:RaZw + 'Policy'), ('CLAUDE_PLUGIN_OPTION_org' + $script:RaMc + 'Policy'))
        $script:RaDir = New-RbTree @{ 'declared.psd1' = "@{ RequiredRules = @('PSAvoidGlobalVars') }`n"; 'exotic.psd1' = "@{ ExcludeRules = @('PSAvoidGlobalVars') }`n" }
        $script:RaDeclared = Join-Path $script:RaDir 'declared.psd1'
        $script:RaExotic = Join-Path $script:RaDir 'exotic.psd1'
        function New-RaStartInfo([string]$Exe) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $Exe; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            foreach ($n in $script:RaFmt) { $psi.EnvironmentVariables[$n] = 'apply' }
            foreach ($n in $script:RaPol) { $psi.EnvironmentVariables[$n] = $script:RaExotic }
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_FORMAT_ON_EDIT'] = 'suggest'
            return $psi
        }
        function Get-RaLeft($Psi, [string[]]$Names) {
            # Which of $Names are still in the block, compared byte for byte (an [ordered] table compares keys culture-aware
            # under 5.1, which reads U+200B as nothing -- the very comparison under test).
            $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
            foreach ($k in @($Psi.EnvironmentVariables.Keys)) { [void]$set.Add([string]$k) }
            return @($Names | Where-Object { $set.Contains($_) } | ForEach-Object { ($_.Replace($script:RaZw, '<U+200B>')).Replace($script:RaMc, '<U+A7F2>') })
        }
    }

    It 'REL2-A: Set-ScanChildFormatterOff takes out formatOnEdit spelled with U+200B and with U+A7F2 -- this host''s own comparison reads only one of them as the knob -- and leaves exactly one spelling, off' {
        $psi = New-RaStartInfo -Exe $script:RbHostExe
        Set-ScanChildFormatterOff -StartInfo $psi
        (Get-RaLeft $psi $script:RaFmt) -join ',' | Should -BeExactly '' -Because 'a child on the other runtime reads the one this host does not'
        $psi.EnvironmentVariables.ContainsKey('CLAUDE_PLUGIN_OPTION_FORMAT_ON_EDIT') | Should -BeFalse
        [string]$psi.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_formatOnEdit'] | Should -BeExactly 'off'
    }

    It 'REL2-A: Set-ScanChildPolicy with a declared -OrgPolicyPath takes out orgPolicy spelled with U+200B and with U+A7F2 and sets the declared path' {
        $psi = New-RaStartInfo -Exe $script:RbHostExe
        Set-ScanChildPolicy -StartInfo $psi -OrgPolicyPath $script:RaDeclared -PolicyMode 'closed'
        (Get-RaLeft $psi $script:RaPol) -join ',' | Should -BeExactly ''
        [string]$psi.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_orgPolicy'] | Should -BeExactly $script:RaDeclared
        [string]$psi.EnvironmentVariables['POWERSHELL_LSP_POLICY_MODE'] | Should -BeExactly 'closed'
    }

    It 'REL2 control: with no -OrgPolicyPath, Set-ScanChildPolicy leaves every orgPolicy spelling as it was -- the unmanaged default scan''s children are unchanged' {
        $psi = New-RaStartInfo -Exe $script:RbHostExe
        Set-ScanChildPolicy -StartInfo $psi -OrgPolicyPath '' -PolicyMode ''
        @(Get-RaLeft $psi $script:RaPol).Count | Should -Be 2
    }

    It 'REL2-A: a scan child on the OTHER runtime reads formatOnEdit off and orgPolicy as declared in 8 runs of 8, and no name in its block is one that runtime reads as either knob but the two the scan set (a 5.1 child read formatOnEdit=apply spelled with U+A7F2 8 of 8; a PowerShell 7 child, spelled with U+200B)' -Skip:(-not $script:RbBothHosts) {
        $other = $(if ($PSVersionTable.PSEdition -eq 'Desktop') { $script:RbPwshPath } else { $script:RbPs51Path })
        $psi = New-RaStartInfo -Exe $other
        # Exactly the scan's own sequence (Invoke-ScanChildProcess), on the block a child of the other runtime gets.
        Set-ScanChildDeclaredOptions -StartInfo $psi -HostExe $other
        Set-ScanChildFormatterOff -StartInfo $psi
        Set-ScanChildPolicy -StartInfo $psi -OrgPolicyPath $script:RaDeclared -PolicyMode 'closed'
        # A Windows PowerShell 5.1 child builds its own module path (this test's, not the tree's, doing).
        if ($other -eq $script:RbPs51Path) { $psi.EnvironmentVariables.Remove('PSModulePath') }
        $childText = @(
            'param([string]$Repo)'
            '. (Join-Path $Repo ''scripts/lib/lsp-common.ps1'')'
            '[Console]::Out.WriteLine(''formatOnEdit='' + (Get-RawPluginOption ''formatOnEdit''))'
            '[Console]::Out.WriteLine(''orgPolicy='' + (Get-RawPluginOption ''orgPolicy''))'
            'foreach ($e in [System.Environment]::GetEnvironmentVariables().GetEnumerator()) {'
            '    $n = [string]$e.Key'
            '    if (-not $n.StartsWith(''CLAUDE_PLUGIN_OPTION_'', [System.StringComparison]::OrdinalIgnoreCase)) { continue }'
            '    $k = ($n.Substring(21) -replace ''_'', '''').ToLowerInvariant()'
            '    if ($k -eq ''formatonedit'' -or $k -eq ''orgpolicy'') { [Console]::Out.WriteLine(''reader='' + ((@($n.ToCharArray() | ForEach-Object { if ([int]$_ -gt 126) { ''<U+'' + ([int]$_).ToString(''X4'') + ''>'' } else { [string]$_ } })) -join '''')) }'
            '}'
        ) -join "`n"
        $childPath = Join-Path $script:RaDir 'child-read.ps1'
        [System.IO.File]::WriteAllText($childPath, $childText + "`n", $script:RbU8)
        $fmtOff = 0; $polDeclared = 0; $readers = @{}
        for ($i = 0; $i -lt 8; $i++) {
            if ($psi.PSObject.Properties['ArgumentList'] -and $null -ne $psi.ArgumentList) { $psi.ArgumentList.Clear() }
            $psi.Arguments = ''
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $childPath, '-Repo', $script:RbRepo)
            $p = [System.Diagnostics.Process]::Start($psi)
            $so = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync(); $p.StandardInput.Close()
            [void]$p.WaitForExit(120000); [void]$so.Wait(5000); $p.Dispose()
            foreach ($l in @(([string]$so.Result) -split "`r?`n")) {
                if ($l -ceq 'formatOnEdit=off') { $fmtOff++ }
                if ($l -ceq ('orgPolicy=' + $script:RaDeclared)) { $polDeclared++ }
                if ($l.StartsWith('reader=')) { $readers[$l.Substring(7)] = $true }
            }
        }
        (@($readers.Keys) | Sort-Object) -join ',' | Should -BeExactly 'CLAUDE_PLUGIN_OPTION_formatOnEdit,CLAUDE_PLUGIN_OPTION_orgPolicy' -Because 'any other name here is one the child''s runtime reads as a knob'
        $fmtOff | Should -Be 8
        $polDeclared | Should -Be 8
    }
}

Describe 'A Windows PowerShell 5.1 child the plugin starts gets a module path without PowerShell 7''s directories (dispatch 000325 REL2-B, owner ruling REL2-R2)' {

    It 'REL2-B: Test-WindowsPowerShellHost names Windows PowerShell -- powershell, powershell.exe or a path to it, in any letter case -- and never pwsh' -Skip:(-not $script:RbOnWindows) {
        foreach ($h in @('powershell', 'POWERSHELL.EXE', 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe', '"C:\x y\PowerShell.exe"')) { Test-WindowsPowerShellHost -HostExe $h | Should -BeTrue -Because $h }
        foreach ($h in @('pwsh', 'pwsh.exe', 'C:\Program Files\PowerShell\7\pwsh.exe', '', 'powershell_ise.exe', 'mypowershell.exe')) { Test-WindowsPowerShellHost -HostExe $h | Should -BeFalse -Because $h }
    }

    It 'REL2-B: Get-WindowsPowerShellModulePath takes out PowerShell 7''s CurrentUser, AllUsers and own $PSHOME module directories and any Modules directory beside a pwsh.exe -- in any letter case, with or without a trailing separator -- and keeps every other entry, in order and as written' -Skip:(-not $script:RbOnWindows) {
        $docs = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::MyDocuments)
        $home7 = New-RbTree @{ 'ps7home/pwsh.exe' = 'not a program'; 'ps7home/Modules/' = ''; 'plain/Modules/' = '' }
        $entries = @(
            ([System.IO.Path]::Combine($docs, 'PowerShell', 'Modules')).ToUpperInvariant()
            ([System.IO.Path]::Combine($env:ProgramFiles, 'PowerShell', 'Modules') + '\')
            'C:\custom\mods'
            (Join-Path $home7 'ps7home\Modules')
            ''
            (Join-Path $home7 'plain\Modules')
            ([System.IO.Path]::Combine($docs, 'WindowsPowerShell', 'Modules'))
            'C:\Windows\system32\WindowsPowerShell\v1.0\Modules')
        if ($PSVersionTable.PSVersion.Major -ge 6) { $entries += ([System.IO.Path]::Combine($PSHOME, 'Modules')).ToLowerInvariant() }
        $expected = @('C:\custom\mods', '', (Join-Path $home7 'plain\Modules'), ([System.IO.Path]::Combine($docs, 'WindowsPowerShell', 'Modules')), 'C:\Windows\system32\WindowsPowerShell\v1.0\Modules') -join ';'
        Get-WindowsPowerShellModulePath -ModulePath ($entries -join ';') | Should -BeExactly $expected
    }

    It 'REL2-B: a value with no PowerShell 7 directory comes back exactly as it went in, and an empty one as empty' {
        $v = 'C:\custom\mods;;C:\Windows\system32\WindowsPowerShell\v1.0\Modules\'
        Get-WindowsPowerShellModulePath -ModulePath $v | Should -BeExactly $v
        Get-WindowsPowerShellModulePath -ModulePath '' | Should -BeExactly ''
    }

    It 'REL2-B: Set-WindowsPowerShellChildModulePath changes a powershell child''s block only, and only when there is a PowerShell 7 directory to take out' -Skip:(-not $script:RbOnWindows) {
        $ps7 = [System.IO.Path]::Combine($env:ProgramFiles, 'PowerShell', 'Modules')
        $withPs7 = $ps7 + ';C:\Windows\system32\WindowsPowerShell\v1.0\Modules'
        $a = New-Object System.Diagnostics.ProcessStartInfo; $a.UseShellExecute = $false; $a.EnvironmentVariables['PSModulePath'] = $withPs7
        Set-WindowsPowerShellChildModulePath -StartInfo $a -HostExe 'powershell' | Should -BeTrue
        [string]$a.EnvironmentVariables['PSModulePath'] | Should -BeExactly 'C:\Windows\system32\WindowsPowerShell\v1.0\Modules'
        $b = New-Object System.Diagnostics.ProcessStartInfo; $b.UseShellExecute = $false; $b.EnvironmentVariables['PSModulePath'] = $withPs7
        Set-WindowsPowerShellChildModulePath -StartInfo $b -HostExe 'pwsh' | Should -BeFalse
        [string]$b.EnvironmentVariables['PSModulePath'] | Should -BeExactly $withPs7
        $env:PSModulePath | Should -Not -BeNullOrEmpty -Because 'this process''s own value is never touched'
    }

    It 'REL2-B: each of the four launches the census found that can start Windows PowerShell 5.1 with a block of its own hands it the module path Get-WindowsPowerShellModulePath computes, before the start (the census in the dispatch 000325 artifacts)' {
        # The four launches the census found that can start 5.1 with a block of their own: the scan child, the detached
        # daemon (both arms share one swap), the daemon's PSES and the serve shim's PSES. session-start's ensure steps run
        # through the call operator, which PowerShell 7 repairs itself (measured). The next test fails on a launch site,
        # written in any of the forms it names, that this list and the census do not know.
        $sites = @(
            @{ File = 'scripts/lib/lsp-scan-common.ps1'; Function = 'Invoke-ScanChildProcess'; Call = 'Set-WindowsPowerShellChildModulePath'; Start = '[System.Diagnostics.Process]::Start(' }
            @{ File = 'scripts/lib/lsp-common.ps1'; Function = 'Start-PsesDaemonDetached'; Call = 'Get-WindowsPowerShellModulePath'; Start = '-ArgumentList $daemonCommandLine -WindowStyle Hidden' }
            @{ File = 'scripts/pses-daemon.ps1'; Function = 'Start-PsesProcess'; Call = 'Get-WindowsPowerShellModulePath'; Start = '[System.Diagnostics.Process]::Start(' }
            @{ File = 'scripts/pses-serve-shim.ps1'; Function = ''; Call = 'Get-WindowsPowerShellModulePath'; Start = '[System.Diagnostics.Process]::Start(' })
        foreach ($s in $sites) {
            $path = Join-Path $script:RbRepo $s.File
            $tok = $null; $err = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tok, [ref]$err)
            $text = [string]$ast.Extent.Text
            if ($s.Function -ne '') {
                $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $s.Function }, $true)
                $fn | Should -Not -BeNullOrEmpty -Because ($s.Function + ' in ' + $s.File)
                $text = [string]$fn.Extent.Text
            }
            $at = $text.IndexOf($s.Call)
            $at | Should -BeGreaterOrEqual 0 -Because ($s.File + ' ' + $s.Function + ' must call ' + $s.Call)
            $at | Should -BeLessThan ($text.IndexOf($s.Start)) -Because ($s.Call + ' comes before the start in ' + $s.File + ' ' + $s.Function)
        }
    }

    It 'REL2 control (REL2-B, a tripwire): every process start under scripts/ written as [Diagnostics.Process]::Start or ::new, any .Start() call, Start-Process (direct or looked up by name), New-Object Diagnostics.Process, Start-Job, Start-ThreadJob, or a command named powershell, pwsh or cmd (bare or by its path) is a launch the census reviewed, and each one it reviewed is still there, so a new one fails here until it is reviewed; the call operator on a variable or other expression is outside it (review findings R3, R7 and R10; the base has the same six)' {
        # File and enclosing function ('' at a script's top level) of each start the census in the dispatch 000325 artifacts
        # disposed: the four above, which can start Windows PowerShell 5.1, and two that start pwsh only -- doctor's native-serve
        # observation and the native-serve probe. The daemon launch's Start-Process off Windows shares Start-PsesDaemonDetached.
        # Outside this check, and left to the census (probes/launch-census.ps1 and census-dispositions.ps1 in those artifacts,
        # whose dispositions fail on a call-operator target they do not know): the call operator on a variable or other
        # expression -- & $hostExe, & $env:ComSpec /c ..., & (Get-Command ...). PowerShell 7 repairs a powershell.exe it
        # starts directly that way (measured: the census's callOperator mode), but not one started through an intermediate
        # cmd, which is why the census reviews every such target. Any .Start() call is matched, a Stopwatch's too: such a
        # match is reviewed and listed here, not a defect of the product.
        $reviewed = @('scripts/lib/lsp-scan-common.ps1|Invoke-ScanChildProcess', 'scripts/lib/lsp-common.ps1|Start-PsesDaemonDetached',
            'scripts/pses-daemon.ps1|Start-PsesProcess', 'scripts/pses-serve-shim.ps1|', 'scripts/doctor.ps1|Get-DoctorNativeServeObservation',
            'scripts/probe-native-serve.ps1|')
        $found = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
        $unknown = New-Object System.Collections.Generic.List[string]
        $scriptsDir = [System.IO.Path]::GetFullPath($script:RbScripts).TrimEnd('\', '/')
        foreach ($f in @(Get-ChildItem -LiteralPath $scriptsDir -Recurse -File | Where-Object { @('.ps1', '.psm1') -contains $_.Extension })) {
            $rel = 'scripts/' + $f.FullName.Substring($scriptsDir.Length + 1).Replace('\', '/')
            $tok = $null; $err = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tok, [ref]$err)
            $starts = @($ast.FindAll({ param($n)
                        ($n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and @('Start', 'new') -contains [string]$n.Member -and
                            $n.Expression -is [System.Management.Automation.Language.TypeExpressionAst] -and ([string]$n.Expression.TypeName.FullName) -match '(^|\.)Process$') -or
                        ($n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and -not $n.Static -and [string]$n.Member -eq 'Start') -or
                        ($n -is [System.Management.Automation.Language.CommandAst] -and @('Start-Process', 'start', 'saps', 'Start-Job', 'Start-ThreadJob') -contains $n.GetCommandName()) -or
                        ($n -is [System.Management.Automation.Language.CommandAst] -and @('powershell', 'pwsh', 'cmd') -contains
                            ((([string]$n.GetCommandName()) -replace '^.*[\\/]', '') -replace '\.exe$', '')) -or
                        ($n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'New-Object' -and ([string]$n.Extent.Text) -match 'Diagnostics\.Process\b') -or
                        ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and ([string]$n.Value) -match '(^|\\)Start-Process$') }, $true))
            foreach ($st in $starts) {
                $p = $st.Parent; $name = ''
                while ($null -ne $p) { if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $name = $p.Name; break }; $p = $p.Parent }
                $key = $rel + '|' + $name
                [void]$found.Add($key)
                if ($reviewed -notcontains $key) { $unknown.Add($key + ' (line ' + $st.Extent.StartLineNumber + ')') }
            }
        }
        ($unknown -join ', ') | Should -BeExactly '' -Because 'a process start the census did not review may hand Windows PowerShell 5.1 PowerShell 7''s module directories'
        (@($reviewed | Where-Object { -not $found.Contains($_) }) -join ', ') | Should -BeExactly '' -Because 'a reviewed launch that is gone means the list above is stale'
    }

    Context 'through the real daemon on Windows, both hosts installed' -Skip:(-not $script:RbBothHosts) {
        BeforeAll {
            $script:RbData = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-sarifscan-test-data' }
            New-Item -ItemType Directory -Force -Path $script:RbData | Out-Null
            $prevData = $env:CLAUDE_PLUGIN_DATA
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $env:CLAUDE_PLUGIN_DATA = $script:RbData
                & $script:RbPwshPath -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pses.ps1') 2>&1 | Out-Null
                & $script:RbPwshPath -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pssa.ps1') 2>&1 | Out-Null
            } finally { $ErrorActionPreference = $prevEap; $env:CLAUDE_PLUGIN_DATA = $prevData }
            $script:RbWinPs = Get-RbCleanWinPsModulePath
            $tree = New-RbTree @{ 'repo/.git/' = ''; 'repo/src/a.ps1' = "function Get-Items { param() Write-Host 'x' }`ngci`n`$global:RbGlobal = 1`n"; 'repo/src/b.ps1' = "function Do-Thing { param(`$x) `$y = 1 }`n" }
            $script:RbFix = Join-Path $tree 'repo'
            function Get-RbResults([string]$Sarif) {
                if (-not (Test-Path -LiteralPath $Sarif)) { return @() }
                $s = [System.IO.File]::ReadAllText($Sarif, $script:RbU8) | ConvertFrom-Json
                return @(@($s.runs[0].results) | Where-Object { $null -ne $_ } | ForEach-Object {
                        [string]$_.ruleId + '|' + [string]$_.locations[0].physicalLocation.artifactLocation.uri + '|' + [string]$_.locations[0].physicalLocation.region.startLine } | Sort-Object)
            }
            $scan = Join-Path $script:RbScripts 'lsp-scan.ps1'
            $o7 = Join-Path $TestDrive 'b-pwsh.sarif'
            $o5 = Join-Path $TestDrive 'b-ps51.sarif'
            $script:RbB7 = Invoke-RbChild -Exe $script:RbPwshPath -Env @{ CLAUDE_PLUGIN_DATA = $script:RbData } -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scan, $script:RbFix, '-Format', 'sarif', '-OutputPath', $o7, '-PsHost', 'powershell')
            $script:RbB5 = Invoke-RbChild -Exe $script:RbPs51Path -Env @{ CLAUDE_PLUGIN_DATA = $script:RbData; PSModulePath = $script:RbWinPs } -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scan, $script:RbFix, '-Format', 'sarif', '-OutputPath', $o5, '-PsHost', 'powershell')
            $script:RbB7Results = @(Get-RbResults $o7)
            $script:RbB5Results = @(Get-RbResults $o5)

            # The in-agent path: every hook runs under pwsh (as Claude Code runs them), ps_host = powershell.
            $sdata = Join-Path $TestDrive 'sdata'
            New-Item -ItemType Directory -Force -Path (Join-Path $sdata 'modules') | Out-Null
            Copy-Item -LiteralPath (Join-Path $script:RbData 'PowerShellEditorServices') -Destination (Join-Path $sdata 'PowerShellEditorServices') -Recurse
            foreach ($m in @(Get-ChildItem -LiteralPath (Join-Path $script:RbData 'modules') -Force)) { Copy-Item -LiteralPath $m.FullName -Destination (Join-Path $sdata 'modules') -Recurse }
            foreach ($m in @(Get-ChildItem -LiteralPath $script:RbData -Filter 'pses-v*.ok' -File)) { Copy-Item -LiteralPath $m.FullName -Destination $sdata }
            $sid = 'rb' + [guid]::NewGuid().ToString('N').Substring(0, 10)
            $doc = Join-Path (New-RbTree @{ 'e.ps1' = "function Get-Items { param() Write-Host 'x' }`ngci`n" }) 'e.ps1'
            $senv = @{ CLAUDE_PLUGIN_DATA = $sdata; CLAUDE_PLUGIN_OPTION_ps_host = 'powershell' }
            $script:RbSs = Invoke-RbChild -Exe $script:RbPwshPath -Env $senv -Stdin ('{"session_id":"' + $sid + '"}') -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RbScripts 'session-start.ps1'))
            $sf = Join-Path $sdata ('session/' + $sid + '.json')
            $script:RbSessState = ''; $rec = $null
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.ElapsedMilliseconds -lt 120000) {
                if (Test-Path -LiteralPath $sf) { try { $rec = (Get-Content -LiteralPath $sf -Raw) | ConvertFrom-Json; $script:RbSessState = [string]$rec.state } catch { } }
                if (@('ready', 'unavailable', 'degraded') -contains $script:RbSessState) { break }
                Start-Sleep -Milliseconds 500
            }
            $payload = (@{ session_id = $sid; tool_name = 'Write'; tool_input = @{ file_path = $doc }; cwd = (Split-Path -Parent $doc) } | ConvertTo-Json -Compress -Depth 4)
            $script:RbClient = Invoke-RbChild -Exe $script:RbPwshPath -Env ($senv + @{ CLAUDE_PLUGIN_OPTION_scopeToEdit = 'false' }) -Stdin $payload -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RbScripts 'lsp-client.ps1'))
            $daemonPid = 0; $psesPid = 0
            if ($null -ne $rec) { try { $daemonPid = [int]$rec.pid } catch { }; try { $psesPid = [int]$rec.psesPid } catch { } }
            [void](Invoke-RbChild -Exe $script:RbPwshPath -Env $senv -Stdin ('{"session_id":"' + $sid + '"}') -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RbScripts 'session-end.ps1')))
            # Stop exactly what this test started -- its daemon and its PSES, each confirmed by its command line naming this
            # test's data root -- and prove both gone.
            foreach ($pp in @($daemonPid, $psesPid)) {
                if ($pp -le 0) { continue }
                $sw.Restart()
                while ($sw.ElapsedMilliseconds -lt 5000 -and $null -ne (Get-Process -Id $pp -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 100 }
                if ($null -ne (Get-Process -Id $pp -ErrorAction SilentlyContinue)) {
                    $cl = [string](Get-ProcessCommandLine $pp)
                    if ($cl.IndexOf($sdata, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or $cl -match 'Start-EditorServices\.ps1') { Stop-Process -Id $pp -Force -ErrorAction SilentlyContinue }
                }
            }
            Start-Sleep -Milliseconds 500
            $script:RbSessGone = @(@($daemonPid, $psesPid) | Where-Object { $_ -gt 0 -and $null -ne (Get-Process -Id $_ -ErrorAction SilentlyContinue) }).Count -eq 0
            $script:RbSessPids = @($daemonPid, $psesPid)
        }

        It 'REL2 control: a Windows PowerShell 5.1 scan with -PsHost powershell analyzes the tree (exit 0, findings)' {
            $script:RbB5.Exit | Should -Be 0 -Because ('stderr: ' + $script:RbB5.Err)
            @($script:RbB5Results).Count | Should -BeGreaterThan 0
        }

        It 'REL2-B: a PowerShell 7 scan given -PsHost powershell analyzes the tree, and its findings equal the Windows PowerShell 5.1 scan''s (it exited 4: the analyzer daemon did not become ready)' {
            $script:RbB7.Exit | Should -Be 0 -Because ('stderr: ' + $script:RbB7.Err)
            ($script:RbB7Results -join "`n") | Should -BeExactly ($script:RbB5Results -join "`n")
        }

        It 'REL2-B: a session whose hooks run under pwsh with ps_host powershell comes up ready and analyzes an edit (it came up unavailable: PSES never answered initialize)' {
            $script:RbSessState | Should -BeExactly 'ready' -Because ('session-start stderr: ' + $script:RbSs.Err)
            $script:RbClient.Out | Should -Match 'PSAvoidUsingCmdletAliases' -Because ('client stdout: ' + $script:RbClient.Out)
            $script:RbClient.Out | Should -Not -Match 'unavailable'
        }

        It 'stopped the session''s daemon and PSES, and both are gone' {
            @($script:RbSessPids | Where-Object { $_ -gt 0 }).Count | Should -Be 2 -Because 'the session record must have named both'
            $script:RbSessGone | Should -BeTrue
        }
    }
}

Describe 'lsp-query.ps1 uses a rooted -File as given, and the real daemon answers for that file (dispatch 000325 REL2-C)' -Skip:$script:RbUnsupported {

    BeforeAll {
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        $script:RcCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }) }
        $script:RcCtx = Start-LspDoubleDaemon -Ctx $script:RcCtx -PluginRoot $script:RbRepo
        $script:RcState = Wait-LspDoubleSessionState -Ctx $script:RcCtx -States @('ready', 'unavailable')
        $script:RcDoc = New-LspDoubleDocument -Ctx $script:RcCtx -Name 'q.ps1' -Text ("function Get-Thing { 1 }`nGet-Thing`n")
        $elsewhere = New-RbTree @{ 'x/' = '' }
        $query = Join-Path $script:RbScripts 'lsp-query.ps1'
        function Invoke-RcQuery([string]$FileArg, [string]$Wd) {
            $before = @(Read-LspDoubleEvents -Ctx $script:RcCtx | Where-Object { [string](Get-Prop $_ 'dir') -eq 'recv' -and [string](Get-Prop $_ 'method') -eq 'textDocument/references' }).Count
            $r = Invoke-RbChild -Exe $script:RbHostExe -WorkingDirectory $Wd -Env @{ CLAUDE_PLUGIN_DATA = $script:RcCtx.Root } -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $query, 'references', $FileArg, '1', '10', '-SessionId', $script:RcCtx.Session) -CapMs 60000
            Start-Sleep -Milliseconds 300
            $recv = @(Read-LspDoubleEvents -Ctx $script:RcCtx | Where-Object { [string](Get-Prop $_ 'dir') -eq 'recv' -and [string](Get-Prop $_ 'method') -eq 'textDocument/references' })
            return [pscustomobject]@{ Exit = $r.Exit; Err = $r.Err; Reached = ($recv.Count -gt $before); Uri = $(if ($recv.Count -gt $before) { [string](Get-Prop $recv[$recv.Count - 1] 'uri') } else { '' }) }
        }
        $script:RcAbs = Invoke-RcQuery -FileArg $script:RcDoc -Wd $elsewhere
        $script:RcRel = Invoke-RcQuery -FileArg 'q.ps1' -Wd $script:RcCtx.DocsDir
        $script:RcMissing = Invoke-RcQuery -FileArg (Join-Path $script:RcCtx.DocsDir 'nope.ps1') -Wd $elsewhere
        $script:RcStop = Stop-LspDoubleDaemon -Ctx $script:RcCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:RcCtx }

    It 'REL2 control: a document named relative to the client''s working directory is answered (exit 0, the request reaches the server)' {
        $script:RcState | Should -BeExactly 'ready'
        $script:RcRel.Exit | Should -Be 0 -Because ('stderr: ' + $script:RcRel.Err)
        $script:RcRel.Reached | Should -BeTrue
    }

    It 'REL2-C: an ABSOLUTE -File from another working directory is used as given -- answered for that document (PowerShell 7 joined it to the working directory and the daemon said file not found, exit 4)' {
        $script:RcAbs.Exit | Should -Be 0 -Because ('stderr: ' + $script:RcAbs.Err)
        $script:RcAbs.Reached | Should -BeTrue
        (ConvertTo-UriKey $script:RcAbs.Uri) | Should -BeExactly (ConvertTo-UriKey (ConvertTo-FileUri $script:RcDoc))
    }

    It 'REL2 control: an absolute path that does not exist is still refused, file not found, exit 4 (the check can fail)' {
        $script:RcMissing.Exit | Should -Be 4
        $script:RcMissing.Err | Should -Match 'file not found'
        $script:RcMissing.Reached | Should -BeFalse
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:RcStop.DaemonGone | Should -BeTrue
        $script:RcStop.DoublePid | Should -BeGreaterThan 0
        $script:RcStop.DoubleGone | Should -BeTrue
    }
}

Describe 'A respawn whose initialize times out spends the respawn budget like any failed respawn (dispatch 000325 REL2-D)' -Skip:$script:RbUnsupported {

    BeforeAll {
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        function Invoke-RdRun([object[]]$Plans) {
            # The first server answers initialize; each later one follows $Plans by its start index (initializeByStart).
            # Existing daemon parameters only, so the run takes seconds: -InitTimeoutMs 3000 -RestartBackoffMs 100.
            $ctx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }); initializeByStart = $Plans }
            $ctx = Start-LspDoubleDaemon -Ctx $ctx -PluginRoot $script:RbRepo -ExtraArgs @('-InitTimeoutMs', '3000', '-RestartBackoffMs', '100')
            $out = @{ Ctx = $ctx }
            $out.First = Wait-LspDoubleSessionState -Ctx $ctx -States @('ready', 'unavailable')
            $doc = New-LspDoubleDocument -Ctx $ctx -Name 'd.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
            $out.Before = Invoke-LspDoubleDiagnostics -Ctx $ctx -File $doc
            $out.FirstServer = [int]([System.IO.File]::ReadAllText($ctx.PidPath).Trim())
            Stop-Process -Id $out.FirstServer -Force
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $state = ''
            while ($sw.ElapsedMilliseconds -lt 40000 -and -not $ctx.Proc.HasExited) {
                $log = Read-LspDoubleDaemonLog -Ctx $ctx
                if ($log -match 're-spawn budget exhausted' -or $log -match 're-spawn attempt \d+ OK') { break }
                Start-Sleep -Milliseconds 250
            }
            Start-Sleep -Milliseconds 1500
            $out.DaemonUp = -not $ctx.Proc.HasExited
            $out.State = Get-LspDoubleSessionState -Ctx $ctx
            $out.After = $(if ($out.DaemonUp) { Invoke-LspDoubleDiagnostics -Ctx $ctx -File $doc } else { $null })
            $out.Events = @(Read-LspDoubleEvents -Ctx $ctx)
            $out.LogBeforeStop = Read-LspDoubleDaemonLog -Ctx $ctx
            $out.Stop = Stop-LspDoubleDaemon -Ctx $ctx
            $out.Log = Read-LspDoubleDaemonLog -Ctx $ctx
            $out.ServerPids = @($out.Events | Where-Object { [string](Get-Prop $_ 'dir') -eq 'start' } | ForEach-Object { [int](Get-Prop $_ 'pid') })
            return $out
        }
        $script:Rd1 = Invoke-RdRun -Plans @(@{ mode = 'result' }, @{ mode = 'silent' })
        $script:Rd2 = Invoke-RdRun -Plans @(@{ mode = 'result' }, @{ mode = 'silent' }, @{ mode = 'result' })
    }
    AfterAll { foreach ($r in @($script:Rd1, $script:Rd2)) { if ($null -ne $r) { Remove-LspDoubleRoot -Ctx $r.Ctx } } }

    It 'the first server answered and analyzed, and each respawned server was silent to initialize where the scenario says (the scenario landed)' {
        foreach ($r in @($script:Rd1, $script:Rd2)) {
            $r.First | Should -BeExactly 'ready'
            (Get-LspDoubleMessages $r.Before) | Should -BeExactly 'alpha'
            @($r.Events | Where-Object { [string](Get-Prop $_ 'dir') -eq 'silent' -and [string](Get-Prop $_ 'method') -eq 'initialize' }).Count | Should -BeGreaterOrEqual 1
        }
        @($script:Rd1.Events | Where-Object { [string](Get-Prop $_ 'dir') -eq 'start' } | ForEach-Object { [int](Get-Prop $_ 'startIndex') }) -join ',' | Should -Match '^0,1'
    }

    It 'REL2-D: every respawn silent -- the daemon spends its three attempts, stays up degraded, and answers incomplete (it exited after one attempt: main loop ended)' {
        $r = $script:Rd1
        $r.DaemonUp | Should -BeTrue -Because $r.Log
        ([regex]::Matches($r.Log, 'PSES re-spawn attempt \d FAILED')).Count | Should -Be 3
        $r.Log | Should -Match 're-spawn budget exhausted \(3/3'
        $r.Log | Should -Not -Match 'first-start PSES did not initialize'
        $r.LogBeforeStop | Should -Not -Match 'main loop ended' -Because 'the daemon must not have ended on its own before this test stopped it'
        $r.State | Should -BeExactly 'degraded'
        [string](Get-Prop $r.After 'status') | Should -BeExactly 'incomplete'
        @($r.ServerPids).Count | Should -Be 4 -Because 'the first server and three respawned ones'
    }

    It 'REL2-D: the first respawn silent, the second answering -- the daemon recovers to ready and analyzes again (it exited instead)' {
        $r = $script:Rd2
        $r.DaemonUp | Should -BeTrue -Because $r.Log
        $r.Log | Should -Match 'PSES re-spawn attempt 1 FAILED'
        $r.Log | Should -Match 'PSES re-spawn attempt 2 OK'
        $r.State | Should -BeExactly 'ready'
        [bool](Get-Prop $r.After 'ok') | Should -BeTrue
        @(Get-Prop $r.After 'status') -join '' | Should -BeExactly ''
        (Get-LspDoubleMessages $r.After) | Should -BeExactly 'alpha'
    }

    It 'stopped every process it started -- the daemon and every server it launched -- and all are gone' {
        foreach ($r in @($script:Rd1, $script:Rd2)) {
            $r.Stop.DaemonGone | Should -BeTrue
            @($r.ServerPids).Count | Should -BeGreaterThan 1
            foreach ($sp in @($r.ServerPids)) { Test-LspDoubleProcessAlive -ProcessIdValue $sp | Should -BeFalse -Because ('server pid ' + $sp) }
        }
    }
}

Describe 'A cache hit carries the status a fresh pass would (dispatch 000325 REL2-E: measured at the base, not reproduced)' -Skip:$script:RbUnsupported {

    BeforeAll {
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        # E1: a parser-only daemon (no analyzer): every pass is 'degraded'.
        $script:ReCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }) } -WithoutAnalyzer
        $script:ReCtx = Start-LspDoubleDaemon -Ctx $script:ReCtx -PluginRoot $script:RbRepo
        [void](Wait-LspDoubleSessionState -Ctx $script:ReCtx -States @('ready', 'unavailable'))
        $doc = New-LspDoubleDocument -Ctx $script:ReCtx -Name 'e1.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:ReP1 = Invoke-LspDoubleDiagnostics -Ctx $script:ReCtx -File $doc
        $script:ReP2 = Invoke-LspDoubleDiagnostics -Ctx $script:ReCtx -File $doc
        $edit = New-LspDoubleDocument -Ctx $script:ReCtx -Name 'e1edit.ps1' -Text ("Write-Output 2 # DOUBLE-DIAG:beta`n")
        $payload = (@{ session_id = $script:ReCtx.Session; tool_name = 'Write'; tool_input = @{ file_path = $edit }; cwd = $script:ReCtx.DocsDir } | ConvertTo-Json -Compress -Depth 4)
        $cenv = @{ CLAUDE_PLUGIN_DATA = $script:ReCtx.Root; CLAUDE_PLUGIN_OPTION_scopeToEdit = 'false' }
        $client = Join-Path $script:RbScripts 'lsp-client.ps1'
        $script:ReC1 = Invoke-RbChild -Exe $script:RbHostExe -Env $cenv -Stdin $payload -WorkingDirectory $script:ReCtx.DocsDir -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $client) -CapMs 60000
        $script:ReC2 = Invoke-RbChild -Exe $script:RbHostExe -Env $cenv -Stdin $payload -WorkingDirectory $script:ReCtx.DocsDir -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $client) -CapMs 60000
        $script:ReLog1 = Read-LspDoubleDaemonLog -Ctx $script:ReCtx
        $script:ReStop1 = Stop-LspDoubleDaemon -Ctx $script:ReCtx
        # E2: a pass that does not settle -- no publication for the document on open; on a change one 4000 ms later, after
        # -MaxWaitMs 1500 -- then the identical request, then the same after the late publication landed.
        $script:ReCtx2 = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 4000; tag = 'late-'; uriContains = 'quiet'; on = 'change' }) }
        $script:ReCtx2 = Start-LspDoubleDaemon -Ctx $script:ReCtx2 -PluginRoot $script:RbRepo -ExtraArgs @('-MaxWaitMs', '1500')
        [void](Wait-LspDoubleSessionState -Ctx $script:ReCtx2 -States @('ready', 'unavailable'))
        $q = New-LspDoubleDocument -Ctx $script:ReCtx2 -Name 'quiet.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:ReQ = @()
        $script:ReQ += Invoke-LspDoubleDiagnostics -Ctx $script:ReCtx2 -File $q
        $script:ReQ += Invoke-LspDoubleDiagnostics -Ctx $script:ReCtx2 -File $q
        Start-Sleep -Milliseconds 4500
        $script:ReQ += Invoke-LspDoubleDiagnostics -Ctx $script:ReCtx2 -File $q
        $script:ReLog2 = Read-LspDoubleDaemonLog -Ctx $script:ReCtx2
        $script:ReEvents2 = @(Read-LspDoubleEvents -Ctx $script:ReCtx2)
        $script:ReStop2 = Stop-LspDoubleDaemon -Ctx $script:ReCtx2
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:ReCtx; Remove-LspDoubleRoot -Ctx $script:ReCtx2 }

    It 'REL2-E control: on a parser-only daemon the identical request is a cache hit, and it carries degraded as the fresh pass did' {
        [bool](Get-Prop $script:ReP1 'cached') | Should -BeFalse
        [string](Get-Prop $script:ReP1 'status') | Should -BeExactly 'degraded'
        [bool](Get-Prop $script:ReP2 'cached') | Should -BeTrue
        [string](Get-Prop $script:ReP2 'status') | Should -BeExactly 'degraded'
        (Get-LspDoubleMessages $script:ReP2) | Should -BeExactly 'alpha'
    }

    It 'REL2-E control: the edit path renders the parser-only banner on the fresh pass AND on the cache hit that follows' {
        foreach ($c in @($script:ReC1, $script:ReC2)) {
            $c.Exit | Should -Be 0 -Because ('stderr: ' + $c.Err)
            $c.Out | Should -Match 'parser-only mode -- PSScriptAnalyzer unavailable' -Because ('stdout: ' + $c.Out)
            $c.Out | Should -Match 'beta'
        }
        ([regex]::Matches($script:ReLog1, 'cache-hit .*e1edit\.ps1')).Count | Should -Be 1 -Because 'the second edit-path request must have been the hit'
    }

    It 'REL2-E control: a pass that does not settle is never served as a cache hit -- not on the identical request, nor after its late publication landed' {
        $script:ReQ.Count | Should -Be 3
        foreach ($r in $script:ReQ) {
            [bool](Get-Prop $r 'cached') | Should -BeFalse
            [string](Get-Prop $r 'status') | Should -BeExactly 'incomplete'
        }
        $script:ReLog2 | Should -Not -Match 'cache-hit'
        @($script:ReEvents2 | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'tag') -eq 'late-' }).Count | Should -BeGreaterOrEqual 1 -Because 'a late publication must have been sent, or the last request tested nothing'
    }

    It 'stopped exactly the processes it started, and all are gone' {
        foreach ($s in @($script:ReStop1, $script:ReStop2)) { $s.DaemonGone | Should -BeTrue; $s.DoublePid | Should -BeGreaterThan 0; $s.DoubleGone | Should -BeTrue }
    }
}

Describe 'An aliased scan root: the walk from its final path is compared with the walk from the path given (dispatch 000325 REL2-F, owner ruling REL2-R4)' -Skip:$script:RbUnsupported {

    BeforeAll {
        $script:RfJunctions = New-Object System.Collections.ArrayList
        $script:RfSubst = ''
        function New-RfLink([string]$Link, [string]$Target) {
            # A junction on Windows (no privilege needed), a symbolic link elsewhere.
            if ($script:RbOnWindows) { New-Item -ItemType Junction -Path $Link -Value $Target | Out-Null }
            else { New-Item -ItemType SymbolicLink -Path $Link -Value $Target | Out-Null }
            [void]$script:RfJunctions.Add($Link)
        }
        $script:RfTree = New-RbTree @{ 'repo/.git/' = ''; 'repo/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'repo/src/a.ps1' = 'gci'; 'repo/src/b.ps1' = 'gci'; 'outside/' = '' }
        $script:RfRepo = Join-Path $script:RfTree 'repo'
        $script:RfAlias = Join-Path $script:RfTree 'outside/alias'
        New-RfLink -Link $script:RfAlias -Target (Join-Path $script:RfRepo 'src')
        $script:RfInner = Join-Path $script:RfRepo 'inner-alias'
        New-RfLink -Link $script:RfInner -Target (Join-Path $script:RfRepo 'src')
        # A substituted drive onto src\ (Windows; skipped when no letter is free).
        if ($script:RbOnWindows) {
            $used = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
            foreach ($c in @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y')) { if ($used -notcontains $c) { $script:RfSubst = $c; break } }
            if ($script:RfSubst -ne '') {
                $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
                try { & cmd.exe /d /c ('subst ' + $script:RfSubst + ': "' + (Join-Path $script:RfRepo 'src') + '"') *> $null } finally { $ErrorActionPreference = $prev }
                if (-not (Test-Path -LiteralPath ($script:RfSubst + ':\a.ps1'))) { $script:RfSubst = '' }
            }
        }
    }
    AfterAll {
        if ($script:RfSubst -ne '') { $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; try { & cmd.exe /d /c ('subst ' + $script:RfSubst + ': /d') *> $null } finally { $ErrorActionPreference = $prev } }
        foreach ($j in @($script:RfJunctions)) { try { if ($script:RbOnWindows) { [System.IO.Directory]::Delete($j) } else { Remove-Item -LiteralPath $j -Force } } catch { } }
    }

    It 'REL2-F: Get-ScanFinalPath reads where a link leads -- the same place as the target itself' {
        $f = Get-ScanFinalPath -Path $script:RfAlias
        $f.Error | Should -BeExactly ''
        $t = Get-ScanFinalPath -Path (Join-Path $script:RfRepo 'src')
        $f.Path | Should -Not -BeNullOrEmpty
        $f.Path | Should -BeExactly $t.Path
        $f.Path.TrimEnd('\', '/') | Should -Not -BeExactly $script:RfAlias.TrimEnd('\', '/')
    }

    It 'REL2-F: a link from outside the repository into its src -- aliased, naming its final path, the repository root and its settings file' {
        $a = Get-ScanRootAlias -Root $script:RfAlias
        $a.Aliased | Should -BeTrue
        $a.Unreadable | Should -BeFalse
        $a.Given | Should -BeExactly ([System.IO.Path]::GetFullPath($script:RfAlias))
        $a.Found | Should -Match ('the repository root ' + [regex]::Escape(([string]$a.Final).Substring(0, ([string]$a.Final).Length - 4)))
        $a.Found | Should -Match 'PSScriptAnalyzerSettings\.psd1'
    }

    It 'REL2-F: a single file reached through such a link -- aliased the same way' {
        $a = Get-ScanRootAlias -Root $script:RfAlias -Target (Join-Path $script:RfAlias 'a.ps1')
        $a.Aliased | Should -BeTrue
        $a.Found | Should -Match 'the repository root'
    }

    It 'REL2-F: a substituted drive onto src -- aliased (Windows)' -Skip:(-not $script:RbOnWindows) {
        if ($script:RfSubst -eq '') { Set-ItResult -Skipped -Because 'no drive letter was free for subst'; return }
        $a = Get-ScanRootAlias -Root ($script:RfSubst + ':\')
        $a.Aliased | Should -BeTrue
        $a.Found | Should -Match 'the repository root'
    }

    It 'REL2-F: a plain root, and a link inside the repository onto its own src (both walks agree), are not aliased (a unit of a function new in this leg, so it fails at the base; the controls through the real daemon are below)' {
        (Get-ScanRootAlias -Root (Join-Path $script:RfRepo 'src')).Aliased | Should -BeFalse
        $i = Get-ScanRootAlias -Root $script:RfInner
        $i.Aliased | Should -BeFalse -Because ('final ' + $i.Final + ', found ' + $i.Found)
        $i.Final | Should -Not -BeNullOrEmpty
    }

    It 'REL2-F: a final path that cannot be read is aliased and unreadable, naming the path and why' {
        $missing = Join-Path $script:RfTree 'outside/no-such-dir'
        $a = Get-ScanRootAlias -Root $missing
        $a.Aliased | Should -BeTrue
        $a.Unreadable | Should -BeTrue
        $a.Detail | Should -Not -BeNullOrEmpty
        (Get-ScanRootAliasWarning -Alias $a) | Should -Match ([regex]::Escape($a.Given) + ' could not be read')
    }

    It 'REL2-F: the warning names the scan root and its final path and what only the final walk finds, in the same words managed or not' {
        $w = Get-ScanRootAliasWarning -Alias ([pscustomobject]@{ Aliased = $true; Unreadable = $false; Given = 'X:\out\alias'; Final = 'X:\repo\src'; Found = 'the repository root X:\repo'; Detail = '' })
        $w | Should -BeExactly 'lsp-scan: warning: the scan root X:\out\alias is reached through a junction, a symbolic link or a substituted or mapped drive; its final path is X:\repo\src, and the settings walk from there finds the repository root X:\repo, which the walk from the scan root as given does not, so the settings that govern the repository did not govern this scan. Scan the final path. See docs/repository-scanning.md.'
    }

    It 'REL2-F: the managed verdict refuses an aliased root with policy-scan-root-aliased, a declared certification code; an empty entry adds nothing; unmanaged refuses nothing' {
        $pol = Join-Path (New-RbTree @{ 'policy.psd1' = "@{ RequiredRules = @('PSAvoidGlobalVars') }`n" }) 'policy.psd1'
        $decl = Resolve-EffectivePolicy -Path $pol -Source 'cli'
        $c = Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -RootAliased @('X:\out\alias')
        $c.Certified | Should -BeFalse
        @($c.Reasons) | Should -Contain 'policy-scan-root-aliased'
        @((Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -RootAliased @('', $null)).Reasons) | Should -Not -Contain 'policy-scan-root-aliased'
        (Test-ScanPolicyCertification -Mode 'open' -Declared $decl -RootAliased @('X:\out\alias')).Managed | Should -BeFalse
        $table = Get-PolicyReasonTable
        $table.Contains('policy-scan-root-aliased') | Should -BeTrue
        [string]$table['policy-scan-root-aliased'].Stage | Should -BeExactly 'certification'
    }

    Context 'through the real daemon on this host' {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
            . (Join-Path $PSScriptRoot 'ScanHarness.Common.ps1')
            $script:RfData = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-sarifscan-test-data' }
            New-Item -ItemType Directory -Force -Path $script:RfData | Out-Null
            $prov = Resolve-PsHost 'pwsh'
            if ($null -eq $prov) { $prov = $script:RbHostExe }
            $prevData = $env:CLAUDE_PLUGIN_DATA; $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            try {
                $env:CLAUDE_PLUGIN_DATA = $script:RfData
                & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pses.ps1') 2>&1 | Out-Null
                & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pssa.ps1') 2>&1 | Out-Null
            } finally { $ErrorActionPreference = $prevEap; $env:CLAUDE_PLUGIN_DATA = $prevData }
            $script:RfPsHost = $(if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' })
            # The repository's rule reports 'repo-rule-ran' on every file it analyzes; the module lives outside the repository.
            $ruleDir = New-RbTree @{ 'Measure-RbRepoRule/Measure-RbRepoRule.psm1' = ((@(
                            'function Measure-RbRepoRule {'
                            '    [CmdletBinding()]'
                            '    [OutputType([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]])]'
                            '    param([Parameter(Mandatory = $true)][System.Management.Automation.Language.ScriptBlockAst]$ScriptBlockAst)'
                            '    if ($null -ne $ScriptBlockAst.Parent) { return @() }'
                            '    return @([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord]@{ Message = ''repo-rule-ran''; Extent = $ScriptBlockAst.Extent; RuleName = $PSCmdlet.MyInvocation.InvocationName; Severity = ''Warning'' })'
                            '}'
                            'Export-ModuleMember -Function Measure-RbRepoRule') -join "`n") + "`n") }
            $crp = Join-Path $ruleDir 'Measure-RbRepoRule'
            $sample = "function Get-Items { param() Write-Host 'x' }`ngci`n`$global:RbGlobal = 1`n"
            $t = New-RbTree @{ 'repo/.git/' = ''; 'repo/PSScriptAnalyzerSettings.psd1' = ("@{ CustomRulePath = @('" + $crp.Replace("'", "''") + "'); IncludeDefaultRules = `$true }`n"); 'repo/src/a.ps1' = $sample; 'repo/src/b.ps1' = $sample; 'outside/' = ''; 'pol/global.psd1' = "@{ RequiredRules = @('PSAvoidGlobalVars') }`n" }
            $script:RfDRepo = Join-Path $t 'repo'
            $script:RfDPol = Join-Path $t 'pol/global.psd1'
            $script:RfDAlias = Join-Path $t 'outside/alias'
            New-RfLink -Link $script:RfDAlias -Target (Join-Path $script:RfDRepo 'src')
            $script:RfDInner = Join-Path $script:RfDRepo 'inner'
            New-RfLink -Link $script:RfDInner -Target (Join-Path $script:RfDRepo 'src')
            function Invoke-RfScan([string]$Target, [string]$Policy = '', [string]$Mode = '') {
                $out = Join-Path $TestDrive ('f-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sarif')
                $a = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RbScripts 'lsp-scan.ps1'), $Target, '-Format', 'sarif', '-OutputPath', $out, '-PsHost', $script:RfPsHost)
                if ($Policy -ne '') { $a += @('-OrgPolicyPath', $Policy) }
                if ($Mode -ne '') { $a += @('-PolicyMode', $Mode) }
                $run = Invoke-SvChildProcess -HostExe $script:RbHostExe -CapMs 600000 -ArgumentList $a -ExtraEnv @{ CLAUDE_PLUGIN_DATA = $script:RfData } -RemoveEnvPrefix @('CLAUDE_PLUGIN_OPTION_', 'POWERSHELL_LSP_')
                $text = Read-SvTextFile -Path $out
                $pol = $null; $msgs = ''
                if (-not [string]::IsNullOrWhiteSpace($text)) {
                    $s = $text | ConvertFrom-Json
                    $msgs = (@(@($s.runs[0].results) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.message.text }) -join ' | ')
                    $inv = $s.runs[0].invocations[0]
                    if ($null -ne $inv.PSObject.Properties['properties']) { $pol = $inv.properties.policy }
                }
                return @{ Exit = [int]$run.ExitCode; Err = [string]$run.Err; Policy = $pol; Msgs = $msgs; Sarif = $text }
            }
            $script:RfM = Invoke-RfScan -Target $script:RfDAlias -Policy $script:RfDPol -Mode 'closed'
            $script:RfU = Invoke-RfScan -Target $script:RfDAlias
            $script:RfPlain = Invoke-RfScan -Target (Join-Path $script:RfDRepo 'src') -Policy $script:RfDPol -Mode 'closed'
            $script:RfAgree = Invoke-RfScan -Target $script:RfDInner -Policy $script:RfDPol -Mode 'closed'
        }

        It 'every scan ran to its report (this Context cannot pass vacuously)' {
            foreach ($r in @($script:RfM, $script:RfU, $script:RfPlain, $script:RfAgree)) { $r.Sarif | Should -Not -BeNullOrEmpty -Because ('stderr: ' + $r.Err) }
        }

        It 'REL2 control (REL2-F): a managed scan of src itself runs the repository''s rule and certifies' {
            $script:RfPlain.Exit | Should -Be 0 -Because ('stderr: ' + $script:RfPlain.Err)
            $script:RfPlain.Policy.certification | Should -BeExactly 'certified'
            $script:RfPlain.Msgs | Should -Match 'repo-rule-ran'
        }

        It 'REL2 control (REL2-F): a managed scan of a link inside the repository onto its own src -- both walks agree -- certifies with the repository''s rule, and nothing is named' {
            $script:RfAgree.Exit | Should -Be 0 -Because ('stderr: ' + $script:RfAgree.Err)
            $script:RfAgree.Policy.certification | Should -BeExactly 'certified'
            $script:RfAgree.Msgs | Should -Match 'repo-rule-ran'
            $script:RfAgree.Err | Should -Not -Match 'final path'
        }

        It 'REL2-F: a managed scan of a link from outside the repository into its src is NOT CERTIFIED with policy-scan-root-aliased, and the warning names both paths (it certified on PSES''s defaults)' {
            $script:RfM.Exit | Should -Be 4 -Because ('stderr: ' + $script:RfM.Err)
            $script:RfM.Policy.certification | Should -BeExactly 'not-certified'
            @($script:RfM.Policy.reasons) | Should -Contain 'policy-scan-root-aliased'
            $script:RfM.Err | Should -Match ([regex]::Escape('lsp-scan: warning: the scan root ' + [System.IO.Path]::GetFullPath($script:RfDAlias) + ' is reached through'))
            $script:RfM.Err | Should -Match 'its final path is '
        }

        It 'REL2-F: an unmanaged scan of it warns in the same words and proceeds as before (exit 0)' {
            $script:RfU.Exit | Should -Be 0 -Because ('stderr: ' + $script:RfU.Err)
            $script:RfU.Err | Should -Match ([regex]::Escape('lsp-scan: warning: the scan root ' + [System.IO.Path]::GetFullPath($script:RfDAlias) + ' is reached through'))
        }
    }
}

# ===========================================================================================================================
# Both directions (dispatch 000326, leg REL3, item G; owner ruling REL3-R4; REL2 review finding R1)
# ===========================================================================================================================
# REL2 (ruling REL2-R4) refused a scan root whose final walk finds a repository root or a settings file the walk from the
# path as given does not. REL2's review finding R1 measured the reverse certifying, on both hosts: a link whose walk AS
# GIVEN finds a settings file or a repository root the walk from its final path does not was scanned with that settings
# file's rules -- REL2's reverse rows rev-in-repo (a link inside a repository, next to a settings file that does not govern
# the folder it leads to) and rev-outside (a link inside a repository onto a folder outside any). Ruling REL3-R4 refuses
# any disagreement, REL2's option (a). Units first; then those two rows, their final-path controls and REL2's boundary row
# (rev-root-settings-refused, refused at the base too) through the real daemon, each managed with a required rule, as REL2's
# rows probe ran them; the decoy settings file's rule reports 'decoy-ran' on every file it analyzes.
#
# RED AT THE BASE (4ab8250): every test named 'REL3-G:' fails there -- the units because the reverse direction is not read
# (no GivenOnly, not aliased), the daemon rows because they certify with the decoy's rule. The tests named 'REL3-G control'
# pass at the base and the head. -FullNameFilter '*REL3-G*' selects them.

Describe 'An aliased scan root in either direction: the walk from the path as given finding what the final walk does not is refused too (dispatch 000326 REL3-G, owner ruling REL3-R4)' -Skip:$script:RbUnsupported {

    BeforeAll {
        $script:RgJunctions = New-Object System.Collections.ArrayList
        function New-RgLink([string]$Link, [string]$Target) {
            # A junction on Windows (no privilege needed), a symbolic link elsewhere.
            if ($script:RbOnWindows) { New-Item -ItemType Junction -Path $Link -Value $Target | Out-Null }
            else { New-Item -ItemType SymbolicLink -Path $Link -Value $Target | Out-Null }
            [void]$script:RgJunctions.Add($Link)
        }
        # rev-in-repo: repo/a holds a settings file; repo/a/lnk leads to repo/b, which no settings file governs.
        $t = New-RbTree @{ 'in/repo/.git/' = ''; 'in/repo/a/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'in/repo/b/a.ps1' = 'gci'; 'in/repo/b/b.ps1' = 'gci'
            'out/repo/.git/' = ''; 'out/repo/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'out/plain/a.ps1' = 'gci'
            'agree/repo/.git/' = ''; 'agree/repo/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'agree/repo/src/a.ps1' = 'gci' }
        $script:RgInRepo = Join-Path $t 'in/repo'
        $script:RgInLink = Join-Path $script:RgInRepo 'a/lnk'
        New-RgLink -Link $script:RgInLink -Target (Join-Path $script:RgInRepo 'b')
        # rev-outside: out/repo/lnk leads to out/plain, outside any repository.
        $script:RgOutRepo = Join-Path $t 'out/repo'
        $script:RgOutLink = Join-Path $script:RgOutRepo 'lnk'
        $script:RgOutPlain = Join-Path $t 'out/plain'
        New-RgLink -Link $script:RgOutLink -Target $script:RgOutPlain
        # both walks agree: a link inside the repository onto its own src.
        $script:RgAgreeRepo = Join-Path $t 'agree/repo'
        $script:RgAgreeLink = Join-Path $script:RgAgreeRepo 'inner'
        New-RgLink -Link $script:RgAgreeLink -Target (Join-Path $script:RgAgreeRepo 'src')
        # only a repository root differs (the leg's review, R3): rootonly/repo/lnk leads to rootonly/outside/dir, outside any
        # repository, which holds its own settings file -- both walks reach that one file, only the walk as given finds a root.
        $t2 = New-RbTree @{ 'rootonly/repo/.git/' = ''; 'rootonly/outside/dir/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'rootonly/outside/dir/a.ps1' = 'gci' }
        $script:RgRootOnlyRepo = Join-Path $t2 'rootonly/repo'
        $script:RgRootOnlyLink = Join-Path $script:RgRootOnlyRepo 'lnk'
        New-RgLink -Link $script:RgRootOnlyLink -Target (Join-Path $t2 'rootonly/outside/dir')
        # both directions, roots only (the leg's review, round 2, S4): bothroots/outer/lnk leads into another repository's
        # src, which holds the one settings file both walks reach; each walk finds a repository root the other does not.
        $t3 = New-RbTree @{ 'bothroots/outer/.git/' = ''; 'bothroots/other/repo/.git/' = ''; 'bothroots/other/repo/src/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'bothroots/other/repo/src/a.ps1' = 'gci' }
        $script:RgBothOuter = Join-Path $t3 'bothroots/outer'
        $script:RgBothOther = Join-Path $t3 'bothroots/other/repo'
        $script:RgBothLink = Join-Path $script:RgBothOuter 'lnk'
        New-RgLink -Link $script:RgBothLink -Target (Join-Path $script:RgBothOther 'src')
    }
    AfterAll {
        foreach ($j in @($script:RgJunctions)) { try { if ($script:RbOnWindows) { [System.IO.Directory]::Delete($j) } else { Remove-Item -LiteralPath $j -Force } } catch { } }
    }

    It 'REL3-G: a link inside a repository next to a settings file that does not govern where it leads (rev-in-repo) -- aliased, naming that settings file' {
        $a = Get-ScanRootAlias -Root $script:RgInLink
        $a.Aliased | Should -BeTrue -Because ('final ' + $a.Final + '; found ' + $a.Found)
        $a.Unreadable | Should -BeFalse
        [string]$a.Found | Should -BeExactly '' -Because 'the final walk finds nothing the walk as given does not'
        [string]$a.GivenOnly | Should -Match ('^the settings file .*' + [regex]::Escape([System.IO.Path]::DirectorySeparatorChar + 'a' + [System.IO.Path]::DirectorySeparatorChar + 'PSScriptAnalyzerSettings.psd1') + '$')
    }

    It 'REL3-G: a link inside a repository onto a folder outside any repository (rev-outside) -- aliased, naming the repository root and its settings file' {
        $a = Get-ScanRootAlias -Root $script:RgOutLink
        $a.Aliased | Should -BeTrue
        [string]$a.Found | Should -BeExactly ''
        [string]$a.GivenOnly | Should -Match '^the repository root .+ and the settings file .+PSScriptAnalyzerSettings\.psd1$'
    }

    It 'REL3-G: a single file reached through such a link -- aliased the same way' {
        $a = Get-ScanRootAlias -Root $script:RgInLink -Target (Join-Path $script:RgInLink 'a.ps1')
        $a.Aliased | Should -BeTrue
        [string]$a.GivenOnly | Should -Match '^the settings file '
    }

    It 'REL3-G: a link from inside a repository to a folder outside any that holds its own settings file -- only the repository root differs: aliased, naming the root alone, and the warning hedges' {
        # Both walks reach the one settings file (through the link, and where it lies), so GivenOnly names only the root and
        # Found is empty; the warning's consequence is "may not govern" (the leg's review, R3).
        $a = Get-ScanRootAlias -Root $script:RgRootOnlyLink
        $a.Aliased | Should -BeTrue -Because ('final ' + $a.Final)
        [string]$a.Found | Should -BeExactly ''
        [string]$a.GivenOnly | Should -BeExactly ('the repository root ' + [System.IO.Path]::GetFullPath($script:RgRootOnlyRepo))
        (Get-ScanRootAliasWarning -Alias $a) | Should -Match ([regex]::Escape(', and the settings walk from the scan root as given finds the repository root ' +
                [System.IO.Path]::GetFullPath($script:RgRootOnlyRepo) + ', which the walk from its final path does not, so what governed this scan may not govern these files where the file system holds them.'))
    }

    It 'REL3-G: each walk finding a repository root the other does not, and both one settings file -- aliased both ways, and the warning hedges' {
        # The leg's review, round 2, S4: the definite ending ("did not govern") is for a final walk that found a settings file
        # the other did not; here both reach the same one, so the ending is "may not govern".
        $a = Get-ScanRootAlias -Root $script:RgBothLink
        $a.Aliased | Should -BeTrue -Because ('final ' + $a.Final)
        # Found comes from the walk from the FINAL path, so it is read off $a.Final (the leg's review, round 3, T6): a TEMP
        # reached through a link, or spelled otherwise than on disk, would differ from the lexical path.
        [string]$a.Found | Should -BeExactly ('the repository root ' + (Split-Path -Parent ([string]$a.Final)))
        [bool]$a.FoundSettings | Should -BeFalse
        [string]$a.GivenOnly | Should -BeExactly ('the repository root ' + [System.IO.Path]::GetFullPath($script:RgBothOuter))
        $w = Get-ScanRootAliasWarning -Alias $a
        $w | Should -Match ([regex]::Escape(', while the settings walk from the scan root as given finds the repository root ' + [System.IO.Path]::GetFullPath($script:RgBothOuter) +
                ', which the walk from its final path does not, so what governed this scan may not govern these files where the file system holds them.'))
        $w | Should -Not -Match 'did not govern this scan'
    }

    It 'REL3-G control: the final paths themselves, and a link inside a repository onto its own src (both walks agree), are not aliased' {
        (Get-ScanRootAlias -Root (Join-Path $script:RgInRepo 'b')).Aliased | Should -BeFalse
        (Get-ScanRootAlias -Root $script:RgOutPlain).Aliased | Should -BeFalse
        $i = Get-ScanRootAlias -Root $script:RgAgreeLink
        $i.Final | Should -Not -BeNullOrEmpty
        $i.Aliased | Should -BeFalse -Because ('final ' + $i.Final)
    }

    It 'REL3-G: the warning names what the walk from the scan root as given finds and the final walk does not -- alone, and beside REL2''s direction' {
        $reverse = Get-ScanRootAliasWarning -Alias ([pscustomobject]@{ Aliased = $true; Unreadable = $false; Given = 'X:\repo\a\lnk'; Final = 'X:\repo\b'
                Found = ''; GivenOnly = 'the settings file X:\repo\a\PSScriptAnalyzerSettings.psd1'; Detail = '' })
        $reverse | Should -BeExactly ('lsp-scan: warning: the scan root X:\repo\a\lnk is reached through a junction, a symbolic link or a substituted or mapped drive;' +
            ' its final path is X:\repo\b, and the settings walk from the scan root as given finds the settings file X:\repo\a\PSScriptAnalyzerSettings.psd1,' +
            ' which the walk from its final path does not, so what governed this scan may not govern these files where the file system holds them.' +
            ' Scan the final path. See docs/repository-scanning.md.')
        $both = Get-ScanRootAliasWarning -Alias ([pscustomobject]@{ Aliased = $true; Unreadable = $false; Given = 'X:\repo\a\lnk'; Final = 'X:\repo\b'
                Found = 'the settings file X:\repo\PSScriptAnalyzerSettings.psd1'; GivenOnly = 'the settings file X:\repo\a\PSScriptAnalyzerSettings.psd1'; Detail = '' })
        $both | Should -BeExactly ('lsp-scan: warning: the scan root X:\repo\a\lnk is reached through a junction, a symbolic link or a substituted or mapped drive;' +
            ' its final path is X:\repo\b, and the settings walk from there finds the settings file X:\repo\PSScriptAnalyzerSettings.psd1, which the walk from' +
            ' the scan root as given does not, while the settings walk from the scan root as given finds the settings file X:\repo\a\PSScriptAnalyzerSettings.psd1,' +
            ' which the walk from its final path does not, so the settings that govern the repository did not govern this scan.' +
            ' Scan the final path. See docs/repository-scanning.md.')
    }

    It 'REL3-G control: with only REL2''s direction the warning''s words are REL2''s, with or without an empty GivenOnly' {
        $rel2 = 'lsp-scan: warning: the scan root X:\out\alias is reached through a junction, a symbolic link or a substituted or mapped drive; its final path is X:\repo\src, and the settings walk from there finds the repository root X:\repo, which the walk from the scan root as given does not, so the settings that govern the repository did not govern this scan. Scan the final path. See docs/repository-scanning.md.'
        (Get-ScanRootAliasWarning -Alias ([pscustomobject]@{ Aliased = $true; Unreadable = $false; Given = 'X:\out\alias'; Final = 'X:\repo\src'; Found = 'the repository root X:\repo'; Detail = '' })) | Should -BeExactly $rel2
        (Get-ScanRootAliasWarning -Alias ([pscustomobject]@{ Aliased = $true; Unreadable = $false; Given = 'X:\out\alias'; Final = 'X:\repo\src'; Found = 'the repository root X:\repo'; GivenOnly = ''; Detail = '' })) | Should -BeExactly $rel2
    }

    It 'REL3-G: policy-scan-root-aliased is still the one certification code, its description now reading either direction (no new reason code)' {
        $table = Get-PolicyReasonTable
        $table.Contains('policy-scan-root-aliased') | Should -BeTrue
        [string]$table['policy-scan-root-aliased'].Stage | Should -BeExactly 'certification'
        [string]$table['policy-scan-root-aliased'].Meaning | Should -Match 'disagree in either direction'
        @($table.Keys | Where-Object { ([string]$_) -match 'alias' }) | Should -Be @('policy-scan-root-aliased')
        # No code at all is added (the leg's review, round 6, W6): the table holds 27 codes, as at the base (4ab8250).
        @($table.Keys).Count | Should -Be 27 -Because 'ruling REL3-R4 adds no reason code'
    }

    Context 'through the real daemon on this host' {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
            . (Join-Path $PSScriptRoot 'ScanHarness.Common.ps1')
            $script:RgData = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-sarifscan-test-data' }
            New-Item -ItemType Directory -Force -Path $script:RgData | Out-Null
            $prov = Resolve-PsHost 'pwsh'
            if ($null -eq $prov) { $prov = $script:RbHostExe }
            $prevData = $env:CLAUDE_PLUGIN_DATA; $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            try {
                $env:CLAUDE_PLUGIN_DATA = $script:RgData
                & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pses.ps1') 2>&1 | Out-Null
                & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pssa.ps1') 2>&1 | Out-Null
            } finally { $ErrorActionPreference = $prevEap; $env:CLAUDE_PLUGIN_DATA = $prevData }
            $script:RgPsHost = $(if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' })
            # The decoy's rule reports 'decoy-ran' on every file it analyzes; the module lives outside every repository.
            $ruleDir = New-RbTree @{ 'Measure-RgDecoy/Measure-RgDecoy.psm1' = ((@(
                            'function Measure-RgDecoy {'
                            '    [CmdletBinding()]'
                            '    [OutputType([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]])]'
                            '    param([Parameter(Mandatory = $true)][System.Management.Automation.Language.ScriptBlockAst]$ScriptBlockAst)'
                            '    if ($null -ne $ScriptBlockAst.Parent) { return @() }'
                            '    return @([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord]@{ Message = ''decoy-ran''; Extent = $ScriptBlockAst.Extent; RuleName = $PSCmdlet.MyInvocation.InvocationName; Severity = ''Warning'' })'
                            '}'
                            'Export-ModuleMember -Function Measure-RgDecoy') -join "`n") + "`n") }
            $crp = Join-Path $ruleDir 'Measure-RgDecoy'
            $decoy = "@{ CustomRulePath = @('" + $crp.Replace("'", "''") + "'); IncludeDefaultRules = `$true }`n"
            $sample = "function Get-Items { param() Write-Host 'x' }`ngci`n`$global:RgGlobal = 1`n"
            # REL2's reverse rows, as rel2-reverse-rows.ps1 builds them (dispatch 000325's artifacts).
            $t = New-RbTree @{ 'rev-in-repo/repo/.git/' = ''; 'rev-in-repo/repo/a/PSScriptAnalyzerSettings.psd1' = $decoy
                'rev-in-repo/repo/b/a.ps1' = $sample; 'rev-in-repo/repo/b/b.ps1' = $sample
                'rev-outside/repo/.git/' = ''; 'rev-outside/repo/PSScriptAnalyzerSettings.psd1' = $decoy
                'rev-outside/plain/a.ps1' = $sample; 'rev-outside/plain/b.ps1' = $sample
                'rev-root/repo/.git/' = ''; 'rev-root/repo/PSScriptAnalyzerSettings.psd1' = '@{ }'; 'rev-root/repo/a/PSScriptAnalyzerSettings.psd1' = $decoy
                'rev-root/repo/b/a.ps1' = $sample; 'rev-root/repo/b/b.ps1' = $sample
                'pol/global.psd1' = "@{ RequiredRules = @('PSAvoidGlobalVars') }`n" }
            $script:RgPol = Join-Path $t 'pol/global.psd1'
            $script:RgDInLink = Join-Path $t 'rev-in-repo/repo/a/lnk'
            New-RgLink -Link $script:RgDInLink -Target (Join-Path $t 'rev-in-repo/repo/b')
            $script:RgDInFinal = Join-Path $t 'rev-in-repo/repo/b'
            $script:RgDOutLink = Join-Path $t 'rev-outside/repo/lnk'
            New-RgLink -Link $script:RgDOutLink -Target (Join-Path $t 'rev-outside/plain')
            $script:RgDOutFinal = Join-Path $t 'rev-outside/plain'
            $script:RgDRootLink = Join-Path $t 'rev-root/repo/a/lnk'
            New-RgLink -Link $script:RgDRootLink -Target (Join-Path $t 'rev-root/repo/b')
            $script:RgDInDecoy = Join-Path $t 'rev-in-repo/repo/a/PSScriptAnalyzerSettings.psd1'
            $script:RgDRootDecoy = Join-Path $t 'rev-root/repo/a/PSScriptAnalyzerSettings.psd1'
            function Invoke-RgScan([string]$Target, [string]$Policy = '', [string]$Mode = '') {
                $out = Join-Path $TestDrive ('g-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sarif')
                $a = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RbScripts 'lsp-scan.ps1'), $Target, '-Format', 'sarif', '-OutputPath', $out, '-PsHost', $script:RgPsHost)
                if ($Policy -ne '') { $a += @('-OrgPolicyPath', $Policy) }
                if ($Mode -ne '') { $a += @('-PolicyMode', $Mode) }
                $run = Invoke-SvChildProcess -HostExe $script:RbHostExe -CapMs 600000 -ArgumentList $a -ExtraEnv @{ CLAUDE_PLUGIN_DATA = $script:RgData } -RemoveEnvPrefix @('CLAUDE_PLUGIN_OPTION_', 'POWERSHELL_LSP_')
                $text = Read-SvTextFile -Path $out
                $pol = $null; $msgs = ''
                if (-not [string]::IsNullOrWhiteSpace($text)) {
                    $s = $text | ConvertFrom-Json
                    $msgs = (@(@($s.runs[0].results) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.message.text }) -join ' | ')
                    $inv = $s.runs[0].invocations[0]
                    if ($null -ne $inv.PSObject.Properties['properties']) { $pol = $inv.properties.policy }
                }
                return @{ Exit = [int]$run.ExitCode; Err = [string]$run.Err; Policy = $pol; Msgs = $msgs; Sarif = $text }
            }
            $script:RgInM = Invoke-RgScan -Target $script:RgDInLink -Policy $script:RgPol -Mode 'closed'
            $script:RgInFinal = Invoke-RgScan -Target $script:RgDInFinal -Policy $script:RgPol -Mode 'closed'
            $script:RgOutM = Invoke-RgScan -Target $script:RgDOutLink -Policy $script:RgPol -Mode 'closed'
            $script:RgOutFinal = Invoke-RgScan -Target $script:RgDOutFinal -Policy $script:RgPol -Mode 'closed'
            $script:RgRootM = Invoke-RgScan -Target $script:RgDRootLink -Policy $script:RgPol -Mode 'closed'
            $script:RgInU = Invoke-RgScan -Target $script:RgDInLink
            foreach ($pair in @(@('rev-in-repo', $script:RgInM), @('rev-in-repo-final-control', $script:RgInFinal), @('rev-outside', $script:RgOutM),
                    @('rev-outside-final-control', $script:RgOutFinal), @('rev-root-settings-refused', $script:RgRootM), @('rev-in-repo unmanaged', $script:RgInU))) {
                $r = $pair[1]
                $cert = if ($null -ne $r.Policy) { [string]$r.Policy.certification } else { '(none)' }
                Write-Host ('[REL3-G ' + $pair[0] + '] exit=' + $r.Exit + ' cert=' + $cert + ' decoy=' + $r.Msgs.Contains('decoy-ran'))
            }
        }

        It 'every scan ran to its report (this Context cannot pass vacuously)' {
            foreach ($r in @($script:RgInM, $script:RgInFinal, $script:RgOutM, $script:RgOutFinal, $script:RgRootM, $script:RgInU)) { $r.Sarif | Should -Not -BeNullOrEmpty -Because ('stderr: ' + $r.Err) }
        }

        It 'REL3-G: a managed scan of rev-in-repo is NOT CERTIFIED with policy-scan-root-aliased, the warning naming the settings file the walk as given finds (it certified with the decoy''s rule at the base)' {
            $script:RgInM.Exit | Should -Be 4 -Because ('stderr: ' + $script:RgInM.Err)
            $script:RgInM.Policy.certification | Should -BeExactly 'not-certified'
            @($script:RgInM.Policy.reasons) | Should -Contain 'policy-scan-root-aliased'
            $script:RgInM.Err | Should -Match ([regex]::Escape('lsp-scan: warning: the scan root ' + [System.IO.Path]::GetFullPath($script:RgDInLink) + ' is reached through'))
            $script:RgInM.Err | Should -Match ([regex]::Escape('the settings walk from the scan root as given finds the settings file ' + [System.IO.Path]::GetFullPath($script:RgDInDecoy) + ', which the walk from its final path does not'))
        }

        It 'REL3-G: a managed scan of rev-outside is NOT CERTIFIED with policy-scan-root-aliased, the warning naming the repository root the walk as given finds (it certified with the decoy''s rule at the base)' {
            $script:RgOutM.Exit | Should -Be 4 -Because ('stderr: ' + $script:RgOutM.Err)
            $script:RgOutM.Policy.certification | Should -BeExactly 'not-certified'
            @($script:RgOutM.Policy.reasons) | Should -Contain 'policy-scan-root-aliased'
            $script:RgOutM.Err | Should -Match 'the settings walk from the scan root as given finds the repository root '
        }

        It 'REL3-G: an unmanaged scan of rev-in-repo warns, naming what the walk as given finds, and proceeds as before (exit 0)' {
            $script:RgInU.Exit | Should -Be 0 -Because ('stderr: ' + $script:RgInU.Err)
            $script:RgInU.Err | Should -Match ([regex]::Escape('lsp-scan: warning: the scan root ' + [System.IO.Path]::GetFullPath($script:RgDInLink) + ' is reached through'))
            $script:RgInU.Err | Should -Match 'the settings walk from the scan root as given finds the settings file '
        }

        It 'REL3-G control: the final-path controls certify, and nothing is named (rev-in-repo-final-control, rev-outside-final-control)' {
            foreach ($r in @($script:RgInFinal, $script:RgOutFinal)) {
                $r.Exit | Should -Be 0 -Because ('stderr: ' + $r.Err)
                $r.Policy.certification | Should -BeExactly 'certified'
                $r.Err | Should -Not -Match 'final path'
                $r.Msgs | Should -Not -Match 'decoy-ran'
            }
        }

        It 'REL3-G control: with a settings file at the repository root too (rev-root-settings-refused), the final walk finds it -- refused at the base and the head' {
            $script:RgRootM.Exit | Should -Be 4 -Because ('stderr: ' + $script:RgRootM.Err)
            $script:RgRootM.Policy.certification | Should -BeExactly 'not-certified'
            @($script:RgRootM.Policy.reasons) | Should -Contain 'policy-scan-root-aliased'
            $script:RgRootM.Err | Should -Match 'the settings walk from there finds the settings file '
        }

        It 'REL3-G: there the walks disagree both ways, and the warning names both -- the settings file each finds -- with the definite ending' {
            # The leg's review, round 2, S4: the both-directions sentence on a real tree. At the base the warning names only
            # what the final walk finds.
            $script:RgRootM.Err | Should -Match ([regex]::Escape(', while the settings walk from the scan root as given finds the settings file ' +
                    [System.IO.Path]::GetFullPath($script:RgDRootDecoy) + ', which the walk from its final path does not, so the settings that govern the repository did not govern this scan.'))
        }
    }
}

Describe 'The settings file PSES and the formatter are handed is exactly the one resolved (dispatch 000325 REL2-G, owner ruling REL2-R5)' -Skip:$script:RbUnsupported {

    BeforeAll {
        function Get-RgSettingsText([string]$Rule, [int]$Indent) {
            return ("@{ IncludeRules = @('" + $Rule + "', 'PSUseConsistentIndentation'); Rules = @{ PSUseConsistentIndentation = @{ Enable = `$true; IndentationSize = " + $Indent + "; Kind = 'space' } } }`n")
        }
        $script:RgTree = New-RbTree @{ 'p[1]/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidUsingCmdletAliases' 2); 'p1/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidGlobalVars' 8); 'data/' = '' }
        $script:RgRepoSettings = Join-Path $script:RgTree 'p[1]/PSScriptAnalyzerSettings.psd1'
        $script:RgData = Join-Path $script:RgTree 'data'
    }

    It 'REL2-G: Test-PssaSettingsPathWildcard is true for a path holding * ? [ or ], and false for one holding none (a backtick alone included: read as written, measured)' {
        foreach ($p in @('C:\a\p[1]\s.psd1', 'C:\a\p]\s.psd1', '/a/p*/s.psd1', '/a/p?/s.psd1')) { Test-PssaSettingsPathWildcard -Path $p | Should -BeTrue -Because $p }
        foreach ($p in @('C:\a\plain\s.psd1', ('C:\a\q' + [string][char]96 + '1\s.psd1'), 'C:\a\(1) & x\s.psd1', '')) { Test-PssaSettingsPathWildcard -Path $p | Should -BeFalse -Because $p }
    }

    It 'REL2-G: Get-LiteralPssaSettingsPath copies a bracketed path''s file, byte for byte, to a path under the data root that holds none, and reuses the copy' {
        $r = Get-LiteralPssaSettingsPath -Path $script:RgRepoSettings -DataRoot $script:RgData
        [bool]$r.Copied | Should -BeTrue -Because ([string]$r.Detail)
        [bool]$r.Literal | Should -BeTrue
        $r.Path | Should -BeLike ((Join-Path $script:RgData 'orgpolicy-settings') + '*')
        [System.IO.Path]::GetFileName($r.Path) | Should -Match '^literal-settings-[0-9a-f]{16}\.psd1$'
        Test-PssaSettingsPathWildcard -Path $r.Path | Should -BeFalse
        (Get-Sha256HexFromBytes -Bytes ([System.IO.File]::ReadAllBytes($r.Path))) | Should -BeExactly (Get-Sha256HexFromBytes -Bytes ([System.IO.File]::ReadAllBytes($script:RgRepoSettings)))
        $again = Get-LiteralPssaSettingsPath -Path $script:RgRepoSettings -DataRoot $script:RgData
        $again.Path | Should -BeExactly $r.Path
        @(Get-ChildItem -LiteralPath (Join-Path $script:RgData 'orgpolicy-settings') -File).Count | Should -Be 1 -Because 'no temporary file is left behind'
    }

    It 'REL2-G: a path holding no wildcard character comes back as it went in, and nothing is copied (a unit of a function new in this leg, so it fails at the base)' {
        $plain = Join-Path (New-RbTree @{ 'plain/PSScriptAnalyzerSettings.psd1' = '@{ }' }) 'plain/PSScriptAnalyzerSettings.psd1'
        $d = Join-Path $TestDrive ('rg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $r = Get-LiteralPssaSettingsPath -Path $plain -DataRoot $d
        $r.Path | Should -BeExactly $plain
        [bool]$r.Copied | Should -BeFalse
        [bool]$r.Literal | Should -BeTrue
        Test-Path -LiteralPath $d | Should -BeFalse
    }

    It 'REL2-G: when the copy''s own path would hold such a character (a data root under p[2]), the path is handed as it is, Literal false, saying why' {
        $badRoot = Join-Path (New-RbTree @{ 'p[2]/' = '' }) 'p[2]'
        $r = Get-LiteralPssaSettingsPath -Path $script:RgRepoSettings -DataRoot $badRoot
        $r.Path | Should -BeExactly $script:RgRepoSettings
        [bool]$r.Copied | Should -BeFalse
        [bool]$r.Literal | Should -BeFalse
        $r.Detail | Should -Match 'data root'
    }

    It 'REL2-G: the stale sweep removes an unused literal copy past the grace window, and keeps one in use' {
        $d = Join-Path $TestDrive ('rgs-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $old = Get-LiteralPssaSettingsPath -Path $script:RgRepoSettings -DataRoot $d
        [System.IO.File]::SetLastWriteTimeUtc($old.Path, [DateTime]::UtcNow.AddMinutes(-30))
        $swept = Remove-StaleMergedPssaSettings -DataRoot $d
        @($swept) | Should -Contain $old.Path
        Test-Path -LiteralPath $old.Path | Should -BeFalse
        $kept = Get-LiteralPssaSettingsPath -Path $script:RgRepoSettings -DataRoot $d
        [System.IO.File]::SetLastWriteTimeUtc($kept.Path, [DateTime]::UtcNow.AddMinutes(-30))
        $none = Remove-StaleMergedPssaSettings -DataRoot $d -KeepPath $kept.Path
        @($none).Count | Should -Be 0
        Test-Path -LiteralPath $kept.Path | Should -BeTrue
    }

    It 'REL2-G: the managed verdict refuses a delivered settings path that still holds a wildcard character, policy-settings-path-wildcard, an application code; a copied one, or an undelivered one, adds nothing' {
        $pol = Join-Path (New-RbTree @{ 'policy.psd1' = "@{ ProhibitedSuppressions = @('PSAvoidGlobalVars') }`n" }) 'policy.psd1'
        $decl = Resolve-EffectivePolicy -Path $pol -Source 'cli'
        [bool]$decl.usable | Should -BeTrue
        $sha = [string]$decl.identity.sha256
        function New-RgFile([string]$SettingsPath, [bool]$Delivered) {
            $rec = New-PolicyApplicationEvidence -Resolution $decl -Path $pol -RequiredState 'not-required' -SettingsPath $SettingsPath -SettingsSource 'resolved' -Delivered $Delivered -SettingsValidation 'valid'
            return [pscustomobject]@{ File = 'X:\r\a.ps1'; Completeness = 'complete'; Pass = 'pssa'
                Receipt = [pscustomobject]@{ policy = [pscustomobject]@{ state = 'observed'; client = [pscustomobject]@{ resolution = [pscustomobject]@{ usable = $true; effectiveSha256 = $sha } }; daemon = $rec } } }
        }
        $bad = Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -Files @(New-RgFile -SettingsPath 'X:\r\p[1]\PSScriptAnalyzerSettings.psd1' -Delivered $true)
        @($bad.AllReasons) | Should -Contain 'policy-settings-path-wildcard'
        @((Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -Files @(New-RgFile -SettingsPath 'X:\data\orgpolicy-settings\literal-settings-0123456789abcdef.psd1' -Delivered $true)).AllReasons) | Should -Not -Contain 'policy-settings-path-wildcard'
        @((Test-ScanPolicyCertification -Mode 'closed' -Declared $decl -Files @(New-RgFile -SettingsPath 'X:\r\p[1]\PSScriptAnalyzerSettings.psd1' -Delivered $false)).AllReasons) | Should -Not -Contain 'policy-settings-path-wildcard'
        $table = Get-PolicyReasonTable
        [string]$table['policy-settings-path-wildcard'].Stage | Should -BeExactly 'application'
        $w = Get-ScanSettingsPathWildcardWarning -Files @(New-RgFile -SettingsPath 'X:\r\p[1]\PSScriptAnalyzerSettings.psd1' -Delivered $true)
        $w | Should -Match ([regex]::Escape('X:\r\p[1]\PSScriptAnalyzerSettings.psd1'))
        Get-ScanSettingsPathWildcardWarning -Files @(New-RgFile -SettingsPath 'X:\r\plain\PSScriptAnalyzerSettings.psd1' -Delivered $true) | Should -BeExactly ''
    }

    Context 'the daemon''s formatter when no copy can be made (review finding R4)' {
        BeforeAll {
            # The two format handlers, lifted from scripts/pses-daemon.ps1 by name and run here with their daemon-script
            # parameters ($DataRoot, $SettingsPath) set in the caller, as dynamic scoping hands them on. Invoke-RepoFormatter is
            # replaced by a recorder, so a test sees whether the formatter ran and with which settings path.
            $daemonAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:RbScripts 'pses-daemon.ps1'), [ref]$null, [ref]$null)
            foreach ($name in @('Get-FormatSuggestion', 'Invoke-FormatApply')) {
                $fn = $daemonAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
                if ($null -eq $fn) { throw ('pses-daemon.ps1 has no ' + $name) }
                . ([scriptblock]::Create([string]$fn.Extent.Text))
            }
            $script:RgFmtLog = New-Object System.Collections.Generic.List[string]
            $script:RgFmtCalls = New-Object System.Collections.Generic.List[string]
            function Write-DLog { param([string]$m) $script:RgFmtLog.Add($m) }
            function Initialize-FormatterModule { return $true }
            function Invoke-RepoFormatter { param([string]$Text, [string]$SettingsPath) $script:RgFmtCalls.Add($SettingsPath); return @{ ok = $true; formatted = ($Text + "# formatted`n") } }
            $script:RgFmtTree = New-RbTree @{ 'p[1]/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidUsingCmdletAliases' 2); 'p[1]/f.ps1' = "function Get-Y {`nparam()`n1`n}`n"; 'p1/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidGlobalVars' 8); 'd[2]/' = ''; 'dplain/' = ''; 'dfile/orgpolicy-settings' = "not a directory`n" }
            $script:RgFmtFile = Join-Path $script:RgFmtTree 'p[1]/f.ps1'
            $script:RgFmtBytes = [System.IO.File]::ReadAllBytes($script:RgFmtFile)
        }

        It 'REL2-G: with a data root whose own path holds [ ] (so no copy without one can be made), neither format handler runs the formatter: the answer is the fail-safe error naming the wildcard, and the file is not written' {
            # The daemon-script parameters the lifted handlers read, set in this scope for them to find.
            Set-Variable -Name 'DataRoot' -Value (Join-Path $script:RgFmtTree 'd[2]')
            Set-Variable -Name 'SettingsPath' -Value ''
            $script:RgFmtCalls.Clear(); $script:RgFmtLog.Clear()
            $s = Get-FormatSuggestion -filePath $script:RgFmtFile -cwd (Split-Path -Parent $script:RgFmtFile)
            $a = Invoke-FormatApply -filePath $script:RgFmtFile -cwd (Split-Path -Parent $script:RgFmtFile)
            foreach ($r in @($s, $a)) {
                [string]$r['formatStatus'] | Should -BeExactly 'error'
                [string]$r['error'] | Should -Match 'wildcard'
                ([regex]::Matches([string]$r['error'], 'no copy could be made')).Count | Should -Be 1 -Because ([string]$r['error'])
                [string]$r['settingsPath'] | Should -BeExactly (Join-Path (Split-Path -Parent $script:RgFmtFile) 'PSScriptAnalyzerSettings.psd1')
            }
            [bool]$a['applied'] | Should -BeFalse
            $script:RgFmtCalls.Count | Should -Be 0 -Because 'the formatter must not run when another file could govern it'
            @($script:RgFmtLog | Where-Object { $_ -match 'NOT run' }).Count | Should -Be 2
            [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:RgFmtFile)) | Should -BeExactly ([System.Convert]::ToBase64String($script:RgFmtBytes))
        }

        It 'REL2-G: when the copy cannot be written (the data root''s orgpolicy-settings is a file), the formatter is not run either, and the answer says no copy could be made once (review finding R9)' {
            Set-Variable -Name 'DataRoot' -Value (Join-Path $script:RgFmtTree 'dfile')
            Set-Variable -Name 'SettingsPath' -Value ''
            $script:RgFmtCalls.Clear(); $script:RgFmtLog.Clear()
            $s = Get-FormatSuggestion -filePath $script:RgFmtFile -cwd (Split-Path -Parent $script:RgFmtFile)
            [string]$s['formatStatus'] | Should -BeExactly 'error'
            [string]$s['error'] | Should -Match 'wildcard'
            ([regex]::Matches([string]$s['error'], 'no copy could be made')).Count | Should -Be 1 -Because ([string]$s['error'])
            $script:RgFmtCalls.Count | Should -Be 0
        }

        It 'REL2-G: with a data root that holds no such character, the formatter runs, handed the copy under that root' {
            $plainRoot = Join-Path $script:RgFmtTree 'dplain'
            Set-Variable -Name 'DataRoot' -Value $plainRoot
            Set-Variable -Name 'SettingsPath' -Value ''
            $script:RgFmtCalls.Clear(); $script:RgFmtLog.Clear()
            $s = Get-FormatSuggestion -filePath $script:RgFmtFile -cwd (Split-Path -Parent $script:RgFmtFile)
            [string]$s['formatStatus'] | Should -BeExactly 'ok'
            $script:RgFmtCalls.Count | Should -Be 1
            $script:RgFmtCalls[0] | Should -BeLike ((Join-Path $plainRoot 'orgpolicy-settings') + '*literal-settings-*.psd1')
        }

        It 'REL2 control (REL2-G): a settings file whose path holds no wildcard character reaches the formatter as it is, whatever the data root -- the lifted handlers and their stand-ins run at the base too' {
            $plain = New-RbTree @{ 'plain/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidUsingCmdletAliases' 2); 'plain/f.ps1' = "function Get-Y {`nparam()`n1`n}`n" }
            Set-Variable -Name 'DataRoot' -Value (Join-Path $script:RgFmtTree 'd[2]')
            Set-Variable -Name 'SettingsPath' -Value ''
            $script:RgFmtCalls.Clear(); $script:RgFmtLog.Clear()
            $s = Get-FormatSuggestion -filePath ([System.IO.Path]::Combine($plain, 'plain', 'f.ps1')) -cwd ([System.IO.Path]::Combine($plain, 'plain'))
            [string]$s['formatStatus'] | Should -BeExactly 'ok'
            [bool]$s['changed'] | Should -BeTrue
            $script:RgFmtCalls.Count | Should -Be 1
            $script:RgFmtCalls[0] | Should -BeExactly ([System.IO.Path]::Combine($plain, 'plain', 'PSScriptAnalyzerSettings.psd1'))
        }
    }

    Context 'through PSScriptAnalyzer and the real daemon on this host' {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
            . (Join-Path $PSScriptRoot 'ScanHarness.Common.ps1')
            . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
            $script:RgDataRoot = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-sarifscan-test-data' }
            New-Item -ItemType Directory -Force -Path $script:RgDataRoot | Out-Null
            $prov = Resolve-PsHost 'pwsh'
            if ($null -eq $prov) { $prov = $script:RbHostExe }
            $prevData = $env:CLAUDE_PLUGIN_DATA; $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            try {
                $env:CLAUDE_PLUGIN_DATA = $script:RgDataRoot
                & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pses.ps1') 2>&1 | Out-Null
                & $prov -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RbScripts 'ensure-pssa.ps1') 2>&1 | Out-Null
            } finally { $ErrorActionPreference = $prevEap; $env:CLAUDE_PLUGIN_DATA = $prevData }

            # PSScriptAnalyzer in a child of this host: the path as it is, and the path Get-LiteralPssaSettingsPath returns.
            $driver = Join-Path $TestDrive 'rg-pssa.ps1.txt'
            [System.IO.File]::WriteAllText($driver, (@(
                        'param([string]$Repo, [string]$Data, [string]$Settings)'
                        '$ErrorActionPreference = ''Stop'''
                        '$env:CLAUDE_PLUGIN_DATA = $Data'
                        '. (Join-Path $Repo ''scripts/lib/lsp-common.ps1'')'
                        'Import-Module (Find-VendoredPssaManifest) -Force'
                        '$code = "function Get-X {`nparam()`n`$global:G = 1`ngci`n}`n"'
                        'foreach ($form in @(''as-is'', ''literal'')) {'
                        '    $s = $Settings'
                        '    if ($form -eq ''literal'') { $s = [string](Get-LiteralPssaSettingsPath -Path $Settings -DataRoot (Join-Path $Data ''rg-literal'')).Path }'
                        '    $rules = (@(Invoke-ScriptAnalyzer -ScriptDefinition $code -Settings $s) | ForEach-Object { $_.RuleName } | Where-Object { $_ -ne ''PSUseConsistentIndentation'' } | Sort-Object -Unique) -join '','''
                        '    $fmt = Invoke-Formatter -ScriptDefinition "function Get-Y {`nparam()`n1`n}`n" -Settings $s'
                        '    $m = [regex]::Match($fmt, "`n( +)1")'
                        '    $form + ''|'' + $rules + ''|'' + $(if ($m.Success) { $m.Groups[1].Value.Length } else { ''?'' })'
                        '}'
                    ) -join "`n"), $script:RbU8)
            # Under Continue: Windows PowerShell 5.1 turns a native child's stderr into a terminating error under Stop, and a
            # child that writes one (a tree without Get-LiteralPssaSettingsPath, say) must fail only the test that needs it.
            $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            try { $run = & $script:RbHostExe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command ('& ([scriptblock]::Create([System.IO.File]::ReadAllText(''' + $driver.Replace("'", "''") + '''))) -Repo ''' + $script:RbRepo.Replace("'", "''") + ''' -Data ''' + $script:RgDataRoot.Replace("'", "''") + ''' -Settings ''' + $script:RgRepoSettings.Replace("'", "''") + '''') 2>&1 }
            finally { $ErrorActionPreference = $prevEap }
            $script:RgPssa = @{}
            foreach ($l in @($run | ForEach-Object { [string]$_ })) { $c = $l.Split('|'); if ($c.Count -eq 3) { $script:RgPssa[$c[0]] = $l } }
            $script:RgPssaRaw = @($run | ForEach-Object { [string]$_ }) -join ' / '

            # The real daemon: a managed scan (ProhibitedSuppressions only, so the daemon hands PSES the repository's own
            # settings path) of a repository at p[1] beside a sibling p1 holding a decoy settings file.
            $script:RgPsHost = $(if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' })
            function New-RgRule([string]$Name, [string]$Message) {
                $dir = New-RbTree @{ ($Name + '/' + $Name + '.psm1') = ((@(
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
            $repoRule = New-RgRule 'Measure-RgRepoRule' 'repo-rule-ran'
            $decoyRule = New-RgRule 'Measure-RgDecoyRule' 'decoy-ran'
            function Get-RgCrp([string]$Module) { return ("@{ CustomRulePath = @('" + $Module.Replace("'", "''") + "'); IncludeDefaultRules = `$true }`n") }
            $sample = "function Get-Items { param() Write-Host 'x' }`ngci`n"
            $t = New-RbTree @{ 'p[1]/.git/' = ''; 'p[1]/PSScriptAnalyzerSettings.psd1' = (Get-RgCrp $repoRule); 'p[1]/top.ps1' = $sample; 'p[1]/src/a.ps1' = $sample; 'p1/PSScriptAnalyzerSettings.psd1' = (Get-RgCrp $decoyRule); 'pol/sup.psd1' = "@{ ProhibitedSuppressions = @('PSAvoidGlobalVars') }`n" }
            $script:RgScanRepo = Join-Path $t 'p[1]'
            $sup = Join-Path $t 'pol/sup.psd1'
            function Invoke-RgScan([string]$Target) {
                $out = Join-Path $TestDrive ('g-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sarif')
                $a = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RbScripts 'lsp-scan.ps1'), $Target, '-Format', 'sarif', '-OutputPath', $out, '-PsHost', $script:RgPsHost, '-OrgPolicyPath', $sup, '-PolicyMode', 'closed')
                $run = Invoke-SvChildProcess -HostExe $script:RbHostExe -CapMs 600000 -ArgumentList $a -ExtraEnv @{ CLAUDE_PLUGIN_DATA = $script:RgDataRoot } -RemoveEnvPrefix @('CLAUDE_PLUGIN_OPTION_', 'POWERSHELL_LSP_')
                $text = Read-SvTextFile -Path $out
                $pol = $null; $msgs = ''
                if (-not [string]::IsNullOrWhiteSpace($text)) {
                    $s = $text | ConvertFrom-Json
                    $msgs = (@(@($s.runs[0].results) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.message.text }) -join ' | ')
                    $inv = $s.runs[0].invocations[0]
                    if ($null -ne $inv.PSObject.Properties['properties']) { $pol = $inv.properties.policy }
                }
                return @{ Exit = [int]$run.ExitCode; Err = [string]$run.Err; Policy = $pol; Msgs = $msgs; Sarif = $text }
            }
            $script:RgRoot = Invoke-RgScan -Target $script:RgScanRepo
            $script:RgSub = Invoke-RgScan -Target (Join-Path $script:RgScanRepo 'src')

            # The daemon's formatter (format-on-edit, suggest): a file under p[1], whose settings indent by 2, beside p1's 8.
            $fmtTree = New-RbTree @{ 'p[1]/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidUsingCmdletAliases' 2); 'p[1]/f.ps1' = "function Get-Y {`nparam()`n1`n}`n"; 'p1/PSScriptAnalyzerSettings.psd1' = (Get-RgSettingsText 'PSAvoidGlobalVars' 8) }
            $script:RgFmtFile = Join-Path $fmtTree 'p[1]/f.ps1'
            $script:RgCtx = New-LspRealRoot -DataRoot $script:RgDataRoot -DocsDir (Join-Path $TestDrive 'rg-docs')
            $script:RgCtx = Start-LspDoubleDaemon -Ctx $script:RgCtx -PluginRoot $script:RbRepo
            $script:RgFmt = Invoke-DaemonRequest -PipeName $script:RgCtx.Pipe -ReadMs 60000 -Request @{ action = 'format'; file = $script:RgFmtFile; cwd = (Join-Path $fmtTree 'p[1]') }
            $script:RgFmtStop = Stop-LspDoubleDaemon -Ctx $script:RgCtx
        }

        It 'every run reported (this Context cannot pass vacuously)' {
            # The 'literal' line is the REL2-G test's own: it needs the function this leg adds, so it is not asked for here.
            $script:RgPssa.ContainsKey('as-is') | Should -BeTrue -Because $script:RgPssaRaw
            foreach ($r in @($script:RgRoot, $script:RgSub)) { $r.Sarif | Should -Not -BeNullOrEmpty -Because ('stderr: ' + $r.Err) }
            $script:RgFmt | Should -Not -BeNullOrEmpty
        }

        It 'REL2 control (REL2-G, the hazard): Invoke-ScriptAnalyzer and Invoke-Formatter handed p[1]''s path as it is are governed by the sibling p1''s settings file' {
            $script:RgPssa['as-is'] | Should -BeExactly 'as-is|PSAvoidGlobalVars|8'
        }

        It 'REL2-G: handed the path Get-LiteralPssaSettingsPath returns, both are governed by p[1]''s own settings file' {
            $script:RgPssa['literal'] | Should -BeExactly 'literal|PSAvoidUsingCmdletAliases|2'
        }

        It 'REL2-G: a managed scan of a repository at p[1] beside a sibling p1 runs the repository''s rule, not p1''s, and certifies (p1''s ran, and it certified)' {
            foreach ($r in @($script:RgRoot, $script:RgSub)) {
                $r.Exit | Should -Be 0 -Because ('stderr: ' + $r.Err)
                $r.Policy.certification | Should -BeExactly 'certified'
                $r.Msgs | Should -Match 'repo-rule-ran'
                $r.Msgs | Should -Not -Match 'decoy-ran'
                $r.Err | Should -Not -Match 'wildcard'
            }
        }

        It 'REL2-G: the daemon''s format suggestion for a file under p[1] follows p[1]''s settings (2 spaces), not p1''s (8), and names the resolved file' {
            [string](Get-Prop $script:RgFmt 'formatStatus') | Should -BeExactly 'ok'
            [string](Get-Prop $script:RgFmt 'settingsPath') | Should -BeExactly (Join-Path (Split-Path -Parent $script:RgFmtFile) 'PSScriptAnalyzerSettings.psd1')
            $diff = [string](Get-Prop $script:RgFmt 'diff')
            $diff | Should -Match '(?m)^\+  param\(\)'
            $diff | Should -Not -Match '(?m)^\+        param\(\)'
        }

        It 'stopped the formatter''s daemon and its server, and both are gone' {
            $script:RgFmtStop.DaemonGone | Should -BeTrue
            $script:RgFmtStop.DoubleGone | Should -BeTrue
        }
    }
}
