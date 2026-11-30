#Requires -Version 5.1

# Native-serve REMOVABILITY probe -- e2e (dispatch 000104, the 000103 OQ4 next_suggested). Drives
# the DIRECT launcher (scripts/pses-stdio.ps1, shim BYPASSED) through the SHIPPED runtime path --
# the doctor's Get-DoctorNativeServeObservation, which spawns scripts/probe-native-serve.ps1 as a
# pwsh subprocess -- and asserts the removability signal. Today's truthful answer is STILL GATED:
# under a Claude-Code-shaped rich-caps client (dynamicRegistration=true) PSES v4.6.0 defers the nav
# providers to a client/registerCapability handshake (the #1359 gate), so the initialize RESULT
# carries no static nav.
#
# ONE PSES at a time, in this Describe's own BeforeAll, torn down before anything else -- the 000101
# serialization lesson (never N daemons concurrently; the constrained Windows PowerShell 5.1 CI leg
# flakes on the startup spike). The interactive client<->PSES stdio is driven INSIDE the pwsh
# subprocess (the driver), so the leg's Pester -- pwsh or 5.1 -- only spawns it and reads a result
# file (the 000103 5.1-stdin lesson: a 5.1 host's interactive writes to a child's stdin do not
# deliver on the headless windows-powershell runner). The pure decision (Test-DoctorNativeServe) is
# separately unit-tested under 5.1 in PowerShellLsp.Unit.Tests.ps1.
#
# ASCII-only (PS 5.1 em-dash trap). Author: Mike Andersen / powershell-lsp plugin.

$script:OnWindows = if (Test-Path 'Variable:\IsWindows') { [bool]$IsWindows } else { $true }
$script:OnLinux = (Test-Path 'Variable:\IsLinux') -and [bool]$IsLinux
$script:OnMacOS = (Test-Path 'Variable:\IsMacOS') -and [bool]$IsMacOS
$script:SkipProbe = -not ($script:OnWindows -or $script:OnLinux -or $script:OnMacOS)

Describe 'Native-serve removability probe e2e: the direct launcher is still #1359-gated today' -Skip:$script:SkipProbe {
    BeforeAll {
        $repoRoot = Split-Path -Parent $PSScriptRoot
        . (Join-Path $repoRoot 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'ServeShim.Common.ps1')   # Initialize-ServeShimEnv: idempotent PSES/PSSA bootstrap + scratch data root
        . (Join-Path $repoRoot 'scripts/doctor.ps1')          # the SHIPPED probe path (dot-source safe: loads funcs, runs no checks)
        # Bootstrap PSES/PSSA into a scratch data root for its SIDE EFFECT: it sets
        # $env:CLAUDE_PLUGIN_DATA, which Get-DoctorNativeServeObservation reads via Get-PluginDataRoot.
        Initialize-ServeShimEnv -TestsDir $PSScriptRoot | Out-Null

        # Report-only proof: the probe must mutate NOTHING in the repo tree. Snapshot the git
        # porcelain before and after; equal == the probe wrote nothing tracked (it writes only to the
        # scratch data root + a temp result file, both OUTSIDE the repo). Robust to a dirty dev tree
        # (assert before == after, not clean); on a clean CI checkout both are empty.
        #
        # GIT MAY NOT BE PRESENT. The container CI leg (dispatch 000286) runs this suite inside
        # mcr.microsoft.com/powershell, which ships no git at all, and an unguarded `& git` there
        # throws CommandNotFoundException out of this BeforeAll and fails the WHOLE Describe --
        # which is exactly what it did on the first container run. Guarded here, and the assertion
        # that consumes these snapshots SKIPS rather than comparing empty to empty: two absent
        # porcelains are equal to each other, so an unskipped comparison would pass vacuously and
        # report a mutation check that never actually happened.
        $script:GitAvailable = [bool](Get-Command git -ErrorAction SilentlyContinue)
        $script:PorcelainBefore = if ($script:GitAvailable) { @(& git -C $repoRoot status --porcelain 2>$null) } else { @() }
        $script:NSObs = Get-DoctorNativeServeObservation -ScriptsDir (Join-Path $repoRoot 'scripts') -InitTimeoutMs 20000
        $script:PorcelainAfter = if ($script:GitAvailable) { @(& git -C $repoRoot status --porcelain 2>$null) } else { @() }
        $script:NSResult = Test-DoctorNativeServe -Determinable $script:NSObs.Determinable -Reason $script:NSObs.Reason `
            -InitReceived $script:NSObs.InitReceived -HasStaticNav $script:NSObs.HasStaticNav -ProbeError $script:NSObs.Error `
            -ElapsedMs $script:NSObs.ElapsedMs -TimeoutMs 20000
        Write-Host ('[native-serve probe] determinable=' + $script:NSObs.Determinable + ' initReceived=' + $script:NSObs.InitReceived +
            ' staticNav=' + $script:NSObs.HasStaticNav + ' initMs=' + $script:NSObs.ElapsedMs + " error='" + $script:NSObs.Error + "'")
    }

    It 'the probe could run (data root + bootstrapped PSES + pwsh all present)' {
        $script:NSObs.Determinable | Should -BeTrue -Because ('the e2e bootstraps PSES into a scratch data root; error: ' + $script:NSObs.Error)
    }
    It 'the DIRECT launcher (pses-stdio.ps1) returned an initialize result -- PSES starts and inits under a CC-shaped client' {
        $script:NSObs.InitReceived | Should -BeTrue -Because ('the direct launcher must reach an init result within the bound; error: ' + $script:NSObs.Error)
        $script:NSObs.Error | Should -BeExactly ''
    }
    It 'the init result carries NO static nav -- native serve is STILL GATED on the #1359 handshake (today)' {
        # The load-bearing today assertion: under rich dynamicRegistration=true caps PSES v4.6.0
        # defers the nav providers to client/registerCapability, so the static init result has no
        # hover/definition/references. This is the same signal the ServeShim off-mode e2e asserts,
        # here proven against the DIRECT launcher. Adversarial: were this true, the shim would be
        # removable -- that flip is the whole point of the probe and must not read true on today's
        # pinned PSES + client pair.
        $script:NSObs.HasStaticNav | Should -BeFalse -Because 'pinned PSES v4.6.0 defers nav to the registerCapability handshake the upstream #1359 client bug breaks'
    }
    It 'the doctor decision maps that to PASS "still gated" -- report-only, never a fail' {
        $script:NSResult.Status | Should -Be 'pass'
        $script:NSResult.Status | Should -Not -Be 'fail'
        $script:NSResult.Detail | Should -Match 'still GATED'
    }
    It 'the probe mutated NOTHING in the repo tree (report-only contract)' {
        if (-not $script:GitAvailable) {
            # NOT a silent pass. Without git both snapshots are empty, so the comparison below
            # would compare '' to '' and report a mutation check it never performed. Every host
            # that HAS git still runs it, which is all four original CI legs and every dev clone.
            Set-ItResult -Skipped -Because 'git is not on PATH here (the official PowerShell container ships none), so the porcelain could not be snapshotted; comparing two absent snapshots would pass vacuously'
            return
        }
        ($script:PorcelainAfter -join "`n") | Should -BeExactly ($script:PorcelainBefore -join "`n") -Because 'the probe writes only to the scratch data root + a temp result file, both outside the repo'
    }
}

# ===========================================================================
# An initialize answered with an error is not a received initialize (dispatch 000317, FU2, ER3 review R5)
# ===========================================================================
# ER3's review R5: the driver took ANY id=1 response as the init result, so a server that REFUSED
# initialize read as "received, no static nav", and check 7 reported PASS "still gated" about a
# server that never initialized. Ruling FU2-R1: the driver records the error with the server's code
# and message, and check 7 reports UNKNOWN naming it -- never PASS, never FAIL.
#
# THE INSTRUMENT. Real PSES cannot be made to refuse initialize, so this Describe stages ER3's
# scripted stand-in (tests/fixtures/lsp-double/Start-EditorServices.ps1, via New-LspDoubleRoot) as
# the PSES bundle of a fresh temporary data root -- exactly the path scripts/pses-stdio.ps1 starts
# from -- and runs, per case, the SHIPPED driver (scripts/probe-native-serve.ps1, under pwsh, as the
# doctor runs it) and the SHIPPED doctor entry point (doctor.ps1 -ProbeNativeServe -Json, under the
# host running this file), reading the driver's result file and the doctor's check-7 row. Nothing in
# scripts/ knows the stand-in exists. The children get CLAUDE_PLUGIN_DATA naming the root and no
# PSES_BUNDLE_PATH; this process's environment is changed only around the one in-process observation
# below, and restored.
#
# THE ERROR SHAPES (the independent review, R2, R5 and R8). Beside a well-formed error, the stand-in's
# 'raw' mode sends what a misbehaving server might: a result AND an error (with static nav in the
# result, so a wrong precedence would read "removable"), an error that is a bare string, an error that
# is an empty array -- and, as a control, an error whose id is null followed by an id-1 result: a
# null-id error answers any message the server could not read, so it must not decide.
# And a message that is not ASCII is observed IN-PROCESS through the doctor's own
# Get-DoctorNativeServeObservation, under the host running this file (review R1: Windows PowerShell 5.1
# read the driver's UTF-8 result file as ANSI) -- in-process, because a child's stdout would put its
# console code page between the doctor and the assertion.
#
# RED AT BASE: the error case fails at the base of dispatch 000317 (f5fd400), where the driver records
# InitReceived and the doctor row reads PASS "still GATED". CONTROLS (pass at base and head): a result
# without static nav is PASS "still gated", a result with it is PASS "removable", and no answer is
# UNKNOWN "did not return an initialize result" -- each exactly as before.
#
# Every stand-in these runs start records its pid in its root; each is proven gone after its run. One
# still alive is stopped by that pid only when its command line names this tree's pses-stdio.ps1. The
# driver the doctor starts for itself is proven gone too, by its command line naming the case's own
# root and probe-native-serve.ps1 (review R6).
#
# Run via tests/run-tests.ps1 (auto-discovered); -FullNameFilter '*FU2?r5-*' selects these tests.

Describe 'Native-serve probe against the scripted stand-in -- an initialize answered with an error (dispatch 000317, FU2, ER3 review R5)' -Skip:$script:SkipProbe {
    BeforeAll {
        $script:FuRepo = Split-Path -Parent $PSScriptRoot
        $script:FuScripts = Join-Path $script:FuRepo 'scripts'
        . (Join-Path $script:FuScripts 'lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        . (Join-Path $script:FuScripts 'doctor.ps1')   # dot-source safe: defines the functions, runs no check
        $script:FuLauncher = Join-Path $script:FuScripts 'pses-stdio.ps1'
        $script:FuDriver = Join-Path $script:FuScripts 'probe-native-serve.ps1'
        $script:FuCtxs = New-Object System.Collections.ArrayList
        $script:FuErrorMessage = 'FU2 stand-in refuses initialize'
        # Not ASCII, built from code points so this file stays ASCII: u-umlaut, e-acute, the euro sign.
        $script:FuWideMessage = 'FU2 ung' + [char]0x00FC + 'ltig, Jos' + [char]0x00E9 + ', 5 ' + [char]0x20AC

        function Confirm-Fu2DriverGone {
            # Any probe driver still running for this case's root -- one the doctor started for itself is named by its
            # command line, '-File <scripts>/probe-native-serve.ps1 -DataRoot <root>' -- is reported, stopped (it is
            # ours: the root is this case's own) and proven gone. Returns the count found running.
            param($Ctx)
            $found = @()
            try {
                if (Test-OnWindows) {
                    $found = @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'pwsh.exe' OR Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
                            ForEach-Object { [pscustomobject]@{ Id = [int]$_.ProcessId; CommandLine = [string]$_.CommandLine } })
                } else {
                    $found = @(Get-Process -Name 'pwsh' -ErrorAction SilentlyContinue |
                            ForEach-Object { [pscustomobject]@{ Id = $_.Id; CommandLine = [string](Get-ProcessCommandLine $_.Id) } })
                }
            } catch { $found = @() }
            $mine = @($found | Where-Object {
                    $_.Id -ne $PID -and $_.CommandLine.IndexOf([string]$Ctx.Root, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and
                    $_.CommandLine.IndexOf('probe-native-serve.ps1', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 })
            foreach ($m in $mine) {
                try { Stop-Process -Id $m.Id -Force -ErrorAction Stop } catch { }
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                while ($sw.ElapsedMilliseconds -lt 5000 -and (Test-LspDoubleProcessAlive -ProcessIdValue $m.Id)) { Start-Sleep -Milliseconds 100 }
            }
            return $mine.Count
        }

        function Invoke-Fu2Child {
            # One child process with CLAUDE_PLUGIN_DATA naming -Root and no PSES_BUNDLE_PATH: @{ Exit; Out; Err }.
            # Streams are read asynchronously, never merged into this runspace (Windows PowerShell 5.1 would
            # turn a child's stderr into a terminating error). A child past -CapMs is stopped -- it is ours.
            param([string] $FileName, [string] $Root, [string[]] $ArgList, [int] $CapMs = 120000)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $FileName
            $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi $ArgList
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $Root
            if ($psi.EnvironmentVariables.ContainsKey('PSES_BUNDLE_PATH')) { $psi.EnvironmentVariables.Remove('PSES_BUNDLE_PATH') }
            $p = [System.Diagnostics.Process]::Start($psi)
            $p.StandardInput.Close()
            $so = $p.StandardOutput.ReadToEndAsync()
            $se = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit($CapMs)) {
                try { $p.Kill() } catch { }
                [void]$p.WaitForExit(5000)
                return @{ Exit = -1; Out = ''; Err = ($FileName + ' did not exit within ' + $CapMs + ' ms') }
            }
            [void]$so.Wait(5000)
            [void]$se.Wait(5000)
            return @{ Exit = $p.ExitCode; Out = [string]$so.Result; Err = [string]$se.Result }
        }

        function Confirm-Fu2StandInGone {
            # The stand-in pid recorded in this root by the last run: @{ Pid; Gone }. Waits up to 5 s for it to
            # exit; one still alive is stopped only when its command line names this tree's pses-stdio.ps1.
            param($Ctx)
            $standInPid = 0
            if (Test-Path -LiteralPath $Ctx.PidPath) {
                try { $standInPid = [int]([System.IO.File]::ReadAllText($Ctx.PidPath).Trim()) } catch { $standInPid = 0 }
            }
            if ($standInPid -le 0) { return @{ Pid = 0; Gone = $true } }
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.ElapsedMilliseconds -lt 5000 -and (Test-LspDoubleProcessAlive -ProcessIdValue $standInPid)) { Start-Sleep -Milliseconds 100 }
            if (Test-LspDoubleProcessAlive -ProcessIdValue $standInPid) {
                $cl = ''
                try { $cl = [string](Get-ProcessCommandLine $standInPid) } catch { $cl = '' }
                if ($cl.IndexOf($script:FuLauncher, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    try { Stop-Process -Id $standInPid -Force -ErrorAction Stop } catch { }
                    $sw.Restart()
                    while ($sw.ElapsedMilliseconds -lt 5000 -and (Test-LspDoubleProcessAlive -ProcessIdValue $standInPid)) { Start-Sleep -Milliseconds 100 }
                }
                return @{ Pid = $standInPid; Gone = $false }   # it outlived its run: a failure even when stopped here
            }
            return @{ Pid = $standInPid; Gone = $true }
        }

        function Get-Fu2InitSends {
            # The modes of every answer the stand-in SENT to initialize (its own event log), then a fresh log.
            param($Ctx)
            $modes = @(Read-LspDoubleEvents -Ctx $Ctx | Where-Object {
                    [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'method') -eq 'initialize' } |
                    ForEach-Object { [string](Get-Prop $_ 'mode') })
            Remove-Item -LiteralPath $Ctx.EventsPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $Ctx.PidPath -Force -ErrorAction SilentlyContinue
            return $modes
        }

        function Invoke-Fu2Case {
            # One scenario through both shipped paths: the driver (its raw result) and the doctor (its check-7 row).
            param([hashtable] $Initialize, [int] $DriverInitTimeoutMs = 20000)
            $ctx = New-LspDoubleRoot -Scenario @{ initialize = $Initialize; lifetimeSec = 180 }
            [void]$script:FuCtxs.Add($ctx)
            $resultPath = Join-Path $ctx.Root 'probe-result.json'
            $drv = Invoke-Fu2Child -FileName 'pwsh' -Root $ctx.Root -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', $script:FuDriver, '-DataRoot', $ctx.Root, '-ResultPath', $resultPath, '-InitTimeoutMs', [string]$DriverInitTimeoutMs)
            $raw = $null
            if (Test-Path -LiteralPath $resultPath) { $raw = [System.IO.File]::ReadAllText($resultPath) | ConvertFrom-Json }
            $driverGone = Confirm-Fu2StandInGone -Ctx $ctx
            $driverLeft = Confirm-Fu2DriverGone -Ctx $ctx
            $driverSends = Get-Fu2InitSends -Ctx $ctx
            $doc = Invoke-Fu2Child -FileName (Get-LspDoubleHost) -Root $ctx.Root -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', (Join-Path $script:FuScripts 'doctor.ps1'), '-ProbeNativeServe', '-Json')
            $row = $null
            try {
                $row = @((($doc.Out) | ConvertFrom-Json).checks | Where-Object { [string]$_.component -eq 'Native-serve removability (opt-in probe)' }) |
                    Select-Object -First 1
            } catch { $row = $null }
            $doctorGone = Confirm-Fu2StandInGone -Ctx $ctx
            $doctorDriverLeft = Confirm-Fu2DriverGone -Ctx $ctx
            $doctorSends = Get-Fu2InitSends -Ctx $ctx
            return [pscustomobject]@{
                Raw = $raw; DriverExit = $drv.Exit; DriverErr = $drv.Err; DriverGone = $driverGone; DriverSends = $driverSends
                Row = $row; DoctorExit = $doc.Exit; DoctorErr = $doc.Err; DoctorGone = $doctorGone; DoctorSends = $doctorSends
                DriverLeft = $driverLeft; DoctorDriverLeft = $doctorDriverLeft
            }
        }

        function ConvertTo-Fu2Escaped {
            # Every character outside printable ASCII written as a backslash-u escape, so a failure message stays ASCII.
            param([string] $Text)
            return ((@($Text.ToCharArray()) | ForEach-Object { if ([int]$_ -lt 32 -or [int]$_ -gt 126) { '\u{0:X4}' -f [int]$_ } else { [string]$_ } }) -join '')
        }

        $script:FuError = Invoke-Fu2Case -Initialize @{ mode = 'error'; code = -32002; message = $script:FuErrorMessage }
        $script:FuGated = Invoke-Fu2Case -Initialize @{ mode = 'result'; result = @{ capabilities = @{ textDocumentSync = 1; documentSymbolProvider = $true }; serverInfo = @{ name = 'lsp-double'; version = '0' } } }
        $script:FuRemovable = Invoke-Fu2Case -Initialize @{ mode = 'result' }   # the stand-in's default result advertises hover/definition/references
        $script:FuSilent = Invoke-Fu2Case -Initialize @{ mode = 'silent' } -DriverInitTimeoutMs 3000
        # The error shapes a misbehaving server might send (review R4, R5), through the stand-in's 'raw' mode. The
        # both-members result advertises static nav, so a result that won would read "removable".
        $script:FuBoth = Invoke-Fu2Case -Initialize @{ mode = 'raw'; raw = ('{"jsonrpc":"2.0","id":@@ID@@,"result":{"capabilities":{"textDocumentSync":1,' +
                '"hoverProvider":true,"definitionProvider":true,"referencesProvider":true}},"error":{"code":-32001,"message":"FU2 both members"}}') }
        $script:FuBare = Invoke-Fu2Case -Initialize @{ mode = 'raw'; raw = '{"jsonrpc":"2.0","id":@@ID@@,"error":"FU2 bare string"}' }
        $script:FuEmpty = Invoke-Fu2Case -Initialize @{ mode = 'raw'; raw = '{"jsonrpc":"2.0","id":@@ID@@,"error":[]}' }
        # Review R8: an error with a null id answers ANY message the server could not read, so it does not decide; the
        # id-1 result that follows it does. Two frames, in order: the null-id error, then a result without static nav.
        $script:FuNullIdThenResult = Invoke-Fu2Case -Initialize @{ mode = 'raw'; raw = @(
                '{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"FU2 parse error"}}',
                '{"jsonrpc":"2.0","id":@@ID@@,"result":{"capabilities":{"textDocumentSync":1}}}') }
        foreach ($c in @(@('error', $script:FuError), @('gated', $script:FuGated), @('removable', $script:FuRemovable), @('silent', $script:FuSilent),
                @('both', $script:FuBoth), @('bare', $script:FuBare), @('empty', $script:FuEmpty), @('nullid-then-result', $script:FuNullIdThenResult))) {
            $o = $c[1]
            $st = if ($null -ne $o.Row) { [string]$o.Row.status } else { '(none)' }
            Write-Host ('[FU2 r5 ' + $c[0] + '] driver exit=' + $o.DriverExit + ' sends=' + ($o.DriverSends -join ',') + ' | doctor exit=' + $o.DoctorExit +
                ' sends=' + ($o.DoctorSends -join ',') + ' check7=' + $st)
        }

        # A message that is not ASCII, observed IN-PROCESS by the doctor's own observation under this file's host (review
        # R1). CLAUDE_PLUGIN_DATA names the case's root and PSES_BUNDLE_PATH is absent only for that call; both restored.
        $wide = New-LspDoubleRoot -Scenario @{ initialize = @{ mode = 'error'; code = -32603; message = $script:FuWideMessage }; lifetimeSec = 180 }
        [void]$script:FuCtxs.Add($wide)
        $savedData = $env:CLAUDE_PLUGIN_DATA
        $savedBundle = $env:PSES_BUNDLE_PATH
        try {
            $env:CLAUDE_PLUGIN_DATA = $wide.Root
            if ($null -ne $savedBundle) { Remove-Item -LiteralPath 'Env:PSES_BUNDLE_PATH' }
            $script:FuWideObs = Get-DoctorNativeServeObservation -ScriptsDir $script:FuScripts -InitTimeoutMs 20000
        } finally {
            if ($null -eq $savedData) { Remove-Item -LiteralPath 'Env:CLAUDE_PLUGIN_DATA' -ErrorAction SilentlyContinue } else { $env:CLAUDE_PLUGIN_DATA = $savedData }
            if ($null -ne $savedBundle) { $env:PSES_BUNDLE_PATH = $savedBundle }
        }
        $script:FuWideRow = Test-DoctorNativeServe -Determinable $script:FuWideObs.Determinable -Reason $script:FuWideObs.Reason `
            -InitReceived $script:FuWideObs.InitReceived -HasStaticNav $script:FuWideObs.HasStaticNav -ProbeError $script:FuWideObs.Error `
            -ElapsedMs $script:FuWideObs.ElapsedMs -TimeoutMs 20000 -InitError $script:FuWideObs.InitError `
            -InitErrorCode $script:FuWideObs.InitErrorCode -InitErrorMessage $script:FuWideObs.InitErrorMessage
        $script:FuWideGone = Confirm-Fu2StandInGone -Ctx $wide
        $script:FuWideDriverLeft = Confirm-Fu2DriverGone -Ctx $wide
        $script:FuWideSends = Get-Fu2InitSends -Ctx $wide
        Write-Host ('[FU2 r5 wide] in-process observation on ' + $PSVersionTable.PSEdition + ': message=' + (ConvertTo-Fu2Escaped ([string]$script:FuWideObs.InitErrorMessage)) +
            ' check7=' + [string]$script:FuWideRow.Status)
    }

    AfterAll {
        foreach ($ctx in @($script:FuCtxs)) {
            if ($null -eq $ctx) { continue }
            [void](Confirm-Fu2StandInGone -Ctx $ctx)
            [void](Confirm-Fu2DriverGone -Ctx $ctx)
            Remove-LspDoubleRoot -Ctx $ctx
        }
    }

    It 'FU2 r5-e2e: the stand-in answered initialize with an error on both runs (the case was exercised, not assumed)' {
        ($script:FuError.DriverSends -join ',') | Should -BeExactly 'error'
        ($script:FuError.DoctorSends -join ',') | Should -BeExactly 'error'
    }
    It 'FU2 r5-e2e: the driver records the error with the server''s code and message, and NOT a received initialize' {
        $raw = $script:FuError.Raw
        $raw | Should -Not -BeNullOrEmpty -Because ('the driver must write its result file; stderr: ' + $script:FuError.DriverErr)
        $script:FuError.DriverExit | Should -Be 0
        [bool]$raw.InitReceived | Should -BeFalse -Because 'an error is not an initialize result'
        [bool]$raw.InitHasStaticNav | Should -BeFalse
        [bool]$raw.InitError | Should -BeTrue
        [string]$raw.InitErrorCode | Should -BeExactly '-32002'
        [string]$raw.InitErrorMessage | Should -BeExactly $script:FuErrorMessage
        [string]$raw.Error | Should -BeExactly ''
    }
    It 'FU2 r5-e2e: the real doctor reports check 7 UNKNOWN naming the server error -- never PASS, never FAIL' {
        $row = $script:FuError.Row
        $row | Should -Not -BeNullOrEmpty -Because ('doctor -ProbeNativeServe -Json must carry the check-7 row; stderr: ' + $script:FuError.DoctorErr)
        [string]$row.status | Should -BeExactly 'unknown'
        [string]$row.detail | Should -Match 'answered initialize with an error'
        ([string]$row.detail).Contains('server error -32002: ' + $script:FuErrorMessage) | Should -BeTrue -Because ([string]$row.detail)
        [string]$row.detail | Should -Not -Match 'still GATED'
        [string]$row.detail | Should -Not -Match 'can be REMOVED'
    }
    It 'FU2 r5-e2e control: a result without static nav is still received and still PASS "still gated"' {
        ($script:FuGated.DriverSends -join ',') | Should -BeExactly 'result'
        [bool]$script:FuGated.Raw.InitReceived | Should -BeTrue
        [bool]$script:FuGated.Raw.InitHasStaticNav | Should -BeFalse
        [string]$script:FuGated.Row.status | Should -BeExactly 'pass'
        [string]$script:FuGated.Row.detail | Should -Match 'still GATED'
    }
    It 'FU2 r5-e2e control: a result advertising static nav is still received and still PASS "removable"' {
        ($script:FuRemovable.DriverSends -join ',') | Should -BeExactly 'result'
        [bool]$script:FuRemovable.Raw.InitReceived | Should -BeTrue
        [bool]$script:FuRemovable.Raw.InitHasStaticNav | Should -BeTrue
        [string]$script:FuRemovable.Row.status | Should -BeExactly 'pass'
        [string]$script:FuRemovable.Row.detail | Should -Match 'can be REMOVED'
    }
    It 'FU2 r5-e2e control: no answer to initialize still yields UNKNOWN "did not return an initialize result"' {
        ($script:FuSilent.DriverSends -join ',') | Should -BeExactly ''
        [bool]$script:FuSilent.Raw.InitReceived | Should -BeFalse
        [string]$script:FuSilent.Row.status | Should -BeExactly 'unknown'
        [string]$script:FuSilent.Row.detail | Should -Match 'did not return an initialize result within 20 s'
    }
    It 'FU2 r5-e2e: a response with a result AND an error is an error -- it wins even over a result advertising static nav' {
        ($script:FuBoth.DriverSends -join ',') | Should -BeExactly 'raw'
        [bool]$script:FuBoth.Raw.InitError | Should -BeTrue
        [bool]$script:FuBoth.Raw.InitReceived | Should -BeFalse
        [bool]$script:FuBoth.Raw.InitHasStaticNav | Should -BeFalse
        [string]$script:FuBoth.Raw.InitErrorCode | Should -BeExactly '-32001'
        [string]$script:FuBoth.Raw.InitErrorMessage | Should -BeExactly 'FU2 both members'
        [string]$script:FuBoth.Row.status | Should -BeExactly 'unknown'
        ([string]$script:FuBoth.Row.detail).Contains('server error -32001: FU2 both members') | Should -BeTrue -Because ([string]$script:FuBoth.Row.detail)
        [string]$script:FuBoth.Row.detail | Should -Not -Match 'can be REMOVED'
    }
    It 'FU2 r5-e2e: an error that is not an object -- a bare string, an empty array -- is still an error, named with placeholders' {
        foreach ($o in @($script:FuBare, $script:FuEmpty)) {
            ($o.DriverSends -join ',') | Should -BeExactly 'raw'
            [bool]$o.Raw.InitError | Should -BeTrue
            [bool]$o.Raw.InitReceived | Should -BeFalse
            [string]$o.Raw.InitErrorCode | Should -BeExactly ''
            [string]$o.Raw.InitErrorMessage | Should -BeExactly ''
            [string]$o.Row.status | Should -BeExactly 'unknown'
            ([string]$o.Row.detail).Contains('server error (no code): (no message)') | Should -BeTrue -Because ([string]$o.Row.detail)
        }
    }
    It 'FU2 r5-e2e control: an error with a null id does not decide -- the id-1 result after it is still received and still PASS "still gated"' {
        ($script:FuNullIdThenResult.DriverSends -join ',') | Should -BeExactly 'raw,raw' -Because 'the stand-in sent both frames'
        [bool]$script:FuNullIdThenResult.Raw.InitError | Should -BeFalse -Because 'a null-id error answers any unreadable message, not initialize'
        [bool]$script:FuNullIdThenResult.Raw.InitReceived | Should -BeTrue
        [bool]$script:FuNullIdThenResult.Raw.InitHasStaticNav | Should -BeFalse
        [string]$script:FuNullIdThenResult.Row.status | Should -BeExactly 'pass'
        [string]$script:FuNullIdThenResult.Row.detail | Should -Match 'still GATED'
    }
    It 'FU2 r5-e2e: a message that is not ASCII reaches the doctor as the server sent it, on the host running this file' {
        ($script:FuWideSends -join ',') | Should -BeExactly 'error'
        $seen = [string]$script:FuWideObs.InitErrorMessage
        [string]::Equals($seen, $script:FuWideMessage, [System.StringComparison]::Ordinal) | Should -BeTrue -Because ('observed: ' + (ConvertTo-Fu2Escaped $seen))
        [string]$script:FuWideRow.Status | Should -BeExactly 'unknown'
        ([string]$script:FuWideRow.Detail).IndexOf(('server error -32603: ' + $script:FuWideMessage), [System.StringComparison]::Ordinal) |
            Should -BeGreaterOrEqual 0 -Because (ConvertTo-Fu2Escaped ([string]$script:FuWideRow.Detail))
    }
    It 'FU2 r5-e2e: every stand-in and every probe driver these runs started is gone after its run' {
        foreach ($o in @($script:FuError, $script:FuGated, $script:FuRemovable, $script:FuSilent, $script:FuBoth, $script:FuBare, $script:FuEmpty, $script:FuNullIdThenResult)) {
            foreach ($g in @($o.DriverGone, $o.DoctorGone)) {
                $g.Pid | Should -BeGreaterThan 0 -Because 'each run starts exactly one stand-in, which records its pid'
                $g.Gone | Should -BeTrue -Because ('stand-in pid ' + $g.Pid + ' outlived its run')
            }
            $o.DriverLeft | Should -Be 0 -Because 'the driver run directly has exited'
            $o.DoctorDriverLeft | Should -Be 0 -Because 'the driver the doctor started for itself has exited'
        }
        $script:FuWideGone.Pid | Should -BeGreaterThan 0
        $script:FuWideGone.Gone | Should -BeTrue -Because ('stand-in pid ' + $script:FuWideGone.Pid + ' outlived its run')
        $script:FuWideDriverLeft | Should -Be 0 -Because 'the driver the in-process observation started has exited'
    }
}
