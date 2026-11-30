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
# PSES_BUNDLE_PATH; this process's own environment is not changed.
#
# RED AT BASE: the error case fails at the base of dispatch 000317 (f5fd400), where the driver records
# InitReceived and the doctor row reads PASS "still GATED". CONTROLS (pass at base and head): a result
# without static nav is PASS "still gated", a result with it is PASS "removable", and no answer is
# UNKNOWN "did not return an initialize result" -- each exactly as before.
#
# Every stand-in these runs start records its pid in its root; each is proven gone after its run. One
# still alive is stopped by that pid only when its command line names this tree's pses-stdio.ps1.
#
# Run via tests/run-tests.ps1 (auto-discovered); -FullNameFilter '*FU2?r5-*' selects these tests.

Describe 'Native-serve probe against the scripted stand-in -- an initialize answered with an error (dispatch 000317, FU2, ER3 review R5)' -Skip:$script:SkipProbe {
    BeforeAll {
        $script:FuRepo = Split-Path -Parent $PSScriptRoot
        $script:FuScripts = Join-Path $script:FuRepo 'scripts'
        . (Join-Path $script:FuScripts 'lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        $script:FuLauncher = Join-Path $script:FuScripts 'pses-stdio.ps1'
        $script:FuCtxs = New-Object System.Collections.ArrayList
        $script:FuErrorMessage = 'FU2 stand-in refuses initialize'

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
                '-File', (Join-Path $script:FuScripts 'probe-native-serve.ps1'), '-DataRoot', $ctx.Root, '-ResultPath', $resultPath,
                '-InitTimeoutMs', [string]$DriverInitTimeoutMs)
            $raw = $null
            if (Test-Path -LiteralPath $resultPath) { $raw = [System.IO.File]::ReadAllText($resultPath) | ConvertFrom-Json }
            $driverGone = Confirm-Fu2StandInGone -Ctx $ctx
            $driverSends = Get-Fu2InitSends -Ctx $ctx
            $doc = Invoke-Fu2Child -FileName (Get-LspDoubleHost) -Root $ctx.Root -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', (Join-Path $script:FuScripts 'doctor.ps1'), '-ProbeNativeServe', '-Json')
            $row = $null
            try {
                $row = @((($doc.Out) | ConvertFrom-Json).checks | Where-Object { [string]$_.component -eq 'Native-serve removability (opt-in probe)' }) |
                    Select-Object -First 1
            } catch { $row = $null }
            $doctorGone = Confirm-Fu2StandInGone -Ctx $ctx
            $doctorSends = Get-Fu2InitSends -Ctx $ctx
            return [pscustomobject]@{
                Raw = $raw; DriverExit = $drv.Exit; DriverErr = $drv.Err; DriverGone = $driverGone; DriverSends = $driverSends
                Row = $row; DoctorExit = $doc.Exit; DoctorErr = $doc.Err; DoctorGone = $doctorGone; DoctorSends = $doctorSends
            }
        }

        $script:FuError = Invoke-Fu2Case -Initialize @{ mode = 'error'; code = -32002; message = $script:FuErrorMessage }
        $script:FuGated = Invoke-Fu2Case -Initialize @{ mode = 'result'; result = @{ capabilities = @{ textDocumentSync = 1; documentSymbolProvider = $true }; serverInfo = @{ name = 'lsp-double'; version = '0' } } }
        $script:FuRemovable = Invoke-Fu2Case -Initialize @{ mode = 'result' }   # the stand-in's default result advertises hover/definition/references
        $script:FuSilent = Invoke-Fu2Case -Initialize @{ mode = 'silent' } -DriverInitTimeoutMs 3000
        foreach ($c in @(@('error', $script:FuError), @('gated', $script:FuGated), @('removable', $script:FuRemovable), @('silent', $script:FuSilent))) {
            $o = $c[1]
            $st = if ($null -ne $o.Row) { [string]$o.Row.status } else { '(none)' }
            Write-Host ('[FU2 r5 ' + $c[0] + '] driver exit=' + $o.DriverExit + ' sends=' + ($o.DriverSends -join ',') + ' | doctor exit=' + $o.DoctorExit +
                ' sends=' + ($o.DoctorSends -join ',') + ' check7=' + $st)
        }
    }

    AfterAll {
        foreach ($ctx in @($script:FuCtxs)) {
            if ($null -eq $ctx) { continue }
            [void](Confirm-Fu2StandInGone -Ctx $ctx)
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
    It 'FU2 r5-e2e: every stand-in these runs started is gone after its run' {
        foreach ($o in @($script:FuError, $script:FuGated, $script:FuRemovable, $script:FuSilent)) {
            foreach ($g in @($o.DriverGone, $o.DoctorGone)) {
                $g.Pid | Should -BeGreaterThan 0 -Because 'each run starts exactly one stand-in, which records its pid'
                $g.Gone | Should -BeTrue -Because ('stand-in pid ' + $g.Pid + ' outlived its run')
            }
        }
    }
}
