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

# ===========================================================================
# An answer to initialize without an initialize result is not a received initialize (dispatch 000326, REL3-A; FU2 review R2)
# ===========================================================================
# FU2's review R2, its remainder: an id-1 response with neither a result nor an error, a null result, or a result without
# capabilities still read as RECEIVED, and check 7 said PASS "still gated" about a server that sent no initialize result.
# The driver now counts a response as received only when its result is a JSON object carrying a capabilities object (FU2
# review R2's suggested fix). The rest are neither received nor errors: the driver's Error names what came, and the
# doctor's existing UNKNOWN row reads them -- "did not return an initialize result".
#
# THE INSTRUMENT is FU2's (the Describe above): the scripted stand-in staged as the PSES bundle of a fresh data root,
# answering initialize in its 'raw' mode with each shape below; per case the SHIPPED driver (scripts/probe-native-serve.ps1,
# under pwsh, as the doctor runs it) and the SHIPPED doctor (doctor.ps1 -ProbeNativeServe -Json, under the host running
# this file). The children get CLAUDE_PLUGIN_DATA naming the case's root and no PSES_BUNDLE_PATH.
#
# RED AT BASE: every no-result case fails at the base of dispatch 000326 (4ab8250), where the driver records InitReceived
# and the doctor's row reads PASS "still GATED". CONTROL (passes at base and head): a result whose capabilities object
# holds no nav provider (textDocumentSync alone) is still received and still PASS "still gated"; FU2's controls above are
# unchanged. The boundary -- a result whose capabilities object is EMPTY -- is received too; it is RED at the base, where
# the driver threw reading the empty property list under StrictMode and skipped its teardown.
#
# Every stand-in and every driver these runs start is proven gone after its run. Run via tests/run-tests.ps1;
# -FullNameFilter '*REL3-A*' selects these tests.

Describe 'Native-serve probe against the scripted stand-in -- an answer to initialize without an initialize result (dispatch 000326, REL3-A, FU2 review R2)' -Skip:$script:SkipProbe {
    BeforeAll {
        $script:R3aRepo = Split-Path -Parent $PSScriptRoot
        $script:R3aScripts = Join-Path $script:R3aRepo 'scripts'
        . (Join-Path $script:R3aScripts 'lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        $script:R3aLauncher = Join-Path $script:R3aScripts 'pses-stdio.ps1'
        $script:R3aDriver = Join-Path $script:R3aScripts 'probe-native-serve.ps1'
        $script:R3aCtxs = New-Object System.Collections.ArrayList

        function Invoke-R3aChild {
            # One child with CLAUDE_PLUGIN_DATA naming -Root and no PSES_BUNDLE_PATH: @{ Exit; Out; Err }. Streams read
            # asynchronously; a child past -CapMs is stopped (it is ours).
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

        function Confirm-R3aStandInGone {
            # The stand-in pid recorded in this root by the last run: @{ Pid; Gone }. One still alive after 5 s is stopped
            # only when its command line names this tree's pses-stdio.ps1, and reads as not gone.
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
                if ($cl.IndexOf($script:R3aLauncher, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    try { Stop-Process -Id $standInPid -Force -ErrorAction Stop } catch { }
                }
                return @{ Pid = $standInPid; Gone = $false }
            }
            return @{ Pid = $standInPid; Gone = $true }
        }

        function Confirm-R3aDriverGone {
            # Any probe driver still running for this case's root (its command line names the root and
            # probe-native-serve.ps1) is stopped -- it is ours -- and counted.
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

        function Get-R3aInitSends {
            # The modes of every answer the stand-in SENT to initialize (its own event log), then a fresh log.
            param($Ctx)
            $modes = @(Read-LspDoubleEvents -Ctx $Ctx | Where-Object {
                    [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'method') -eq 'initialize' } |
                    ForEach-Object { [string](Get-Prop $_ 'mode') })
            Remove-Item -LiteralPath $Ctx.EventsPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $Ctx.PidPath -Force -ErrorAction SilentlyContinue
            return $modes
        }

        function Invoke-R3aCase {
            # One answer to initialize through both shipped paths: the driver (its raw result) and the doctor (its check-7 row).
            # -Answer is the JSON the stand-in sends. (Not named Raw: PowerShell variable names ignore case, and a [string]
            # parameter $Raw would turn the parsed result below into text.)
            param([string] $Answer)
            $ctx = New-LspDoubleRoot -Scenario @{ initialize = @{ mode = 'raw'; raw = $Answer }; lifetimeSec = 180 } -Tag 'rel3a'
            [void]$script:R3aCtxs.Add($ctx)
            $resultPath = Join-Path $ctx.Root 'probe-result.json'
            $drv = Invoke-R3aChild -FileName 'pwsh' -Root $ctx.Root -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', $script:R3aDriver, '-DataRoot', $ctx.Root, '-ResultPath', $resultPath, '-InitTimeoutMs', '20000')
            $raw = $null
            if (Test-Path -LiteralPath $resultPath) { $raw = [System.IO.File]::ReadAllText($resultPath) | ConvertFrom-Json }
            if ($null -ne $raw -and $raw -is [string]) { throw 'the driver result was read as text, not parsed' }
            $driverGone = Confirm-R3aStandInGone -Ctx $ctx
            $driverLeft = Confirm-R3aDriverGone -Ctx $ctx
            $driverSends = Get-R3aInitSends -Ctx $ctx
            $doc = Invoke-R3aChild -FileName (Get-LspDoubleHost) -Root $ctx.Root -ArgList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', (Join-Path $script:R3aScripts 'doctor.ps1'), '-ProbeNativeServe', '-Json')
            $row = $null
            try {
                $row = @((($doc.Out) | ConvertFrom-Json).checks | Where-Object { [string]$_.component -eq 'Native-serve removability (opt-in probe)' }) |
                    Select-Object -First 1
            } catch { $row = $null }
            $doctorGone = Confirm-R3aStandInGone -Ctx $ctx
            $doctorDriverLeft = Confirm-R3aDriverGone -Ctx $ctx
            $doctorSends = Get-R3aInitSends -Ctx $ctx
            return [pscustomobject]@{
                Raw = $raw; DriverExit = $drv.Exit; DriverErr = $drv.Err; DriverGone = $driverGone; DriverSends = $driverSends; DriverLeft = $driverLeft
                Row = $row; DoctorExit = $doc.Exit; DoctorErr = $doc.Err; DoctorGone = $doctorGone; DoctorSends = $doctorSends; DoctorDriverLeft = $doctorDriverLeft
            }
        }

        # Each shape, and what the driver must say came in place of an initialize result. The shapes with nav providers
        # put them where a reader that took any id-1 answer would look for none, so a wrong reading is "still gated".
        $script:R3aShapes = [ordered]@{
            'no-result'          = @{ Raw = '{"jsonrpc":"2.0","id":@@ID@@}'; Problem = 'the response to initialize carried neither a result nor an error' }
            'null-result'        = @{ Raw = '{"jsonrpc":"2.0","id":@@ID@@,"result":null}'; Problem = 'the response to initialize carried a null result' }
            'no-capabilities'    = @{ Raw = ('{"jsonrpc":"2.0","id":@@ID@@,"result":{"serverInfo":{"name":"lsp-double","version":"0"},' +
                    '"hoverProvider":true,"definitionProvider":true,"referencesProvider":true}}'); Problem = 'the response to initialize carried a result without a capabilities object' }
            'null-capabilities'  = @{ Raw = '{"jsonrpc":"2.0","id":@@ID@@,"result":{"capabilities":null}}'; Problem = 'the response to initialize carried a result without a capabilities object' }
            'array-capabilities' = @{ Raw = '{"jsonrpc":"2.0","id":@@ID@@,"result":{"capabilities":[]}}'; Problem = 'the response to initialize carried a result without a capabilities object' }
            'string-result'      = @{ Raw = '{"jsonrpc":"2.0","id":@@ID@@,"result":"initialized"}'; Problem = 'the response to initialize carried a result that is not an object' }
        }
        $script:R3aRuns = @{}
        foreach ($name in @($script:R3aShapes.Keys)) {
            $script:R3aRuns[$name] = Invoke-R3aCase -Answer $script:R3aShapes[$name].Raw
        }
        # The control: a result whose capabilities object holds no nav provider -- received, PASS "still gated", at the
        # base and the head. And the boundary: a result whose capabilities object is EMPTY is received too (RED at the base,
        # where the driver threw reading it).
        $script:R3aGatedCaps = Invoke-R3aCase -Answer '{"jsonrpc":"2.0","id":@@ID@@,"result":{"capabilities":{"textDocumentSync":1}}}'
        $script:R3aEmptyCaps = Invoke-R3aCase -Answer '{"jsonrpc":"2.0","id":@@ID@@,"result":{"capabilities":{}}}'
        foreach ($name in @(@($script:R3aShapes.Keys) + @('gated-capabilities', 'empty-capabilities'))) {
            $o = $(if ($name -eq 'empty-capabilities') { $script:R3aEmptyCaps } elseif ($name -eq 'gated-capabilities') { $script:R3aGatedCaps } else { $script:R3aRuns[$name] })
            $st = if ($null -ne $o.Row) { [string]$o.Row.status } else { '(none)' }
            $rcv = if ($null -ne $o.Raw) { [string]$o.Raw.InitReceived } else { '(no result file)' }
            Write-Host ('[REL3-A ' + $name + '] driver exit=' + $o.DriverExit + ' received=' + $rcv + ' sends=' + ($o.DriverSends -join ',') +
                ' | doctor exit=' + $o.DoctorExit + ' sends=' + ($o.DoctorSends -join ',') + ' check7=' + $st)
        }
    }

    AfterAll {
        foreach ($ctx in @($script:R3aCtxs)) {
            if ($null -eq $ctx) { continue }
            [void](Confirm-R3aStandInGone -Ctx $ctx)
            [void](Confirm-R3aDriverGone -Ctx $ctx)
            Remove-LspDoubleRoot -Ctx $ctx
        }
    }

    It 'REL3-A: the stand-in sent each shape to both the driver and the doctor (the cases were exercised, not assumed)' {
        foreach ($name in @($script:R3aShapes.Keys)) {
            ($script:R3aRuns[$name].DriverSends -join ',') | Should -BeExactly 'raw' -Because ($name + ': the driver run')
            ($script:R3aRuns[$name].DoctorSends -join ',') | Should -BeExactly 'raw' -Because ($name + ': the doctor run')
        }
        foreach ($o in @($script:R3aGatedCaps, $script:R3aEmptyCaps)) {
            ($o.DriverSends -join ',') | Should -BeExactly 'raw'
            ($o.DoctorSends -join ',') | Should -BeExactly 'raw'
        }
    }

    It 'REL3-A: the driver records an answer without an initialize result as NOT received and not an error, naming what came (<Name>)' -ForEach @(
        @{ Name = 'no-result' }, @{ Name = 'null-result' }, @{ Name = 'no-capabilities' },
        @{ Name = 'null-capabilities' }, @{ Name = 'array-capabilities' }, @{ Name = 'string-result' }
    ) {
        $o = $script:R3aRuns[$Name]
        $o.Raw | Should -Not -BeNullOrEmpty -Because ('the driver must write its result file; stderr: ' + $o.DriverErr)
        $o.DriverExit | Should -Be 0
        [bool]$o.Raw.InitReceived | Should -BeFalse -Because 'an answer without a result object carrying capabilities is not an initialize result'
        [bool]$o.Raw.InitHasStaticNav | Should -BeFalse
        [bool]$o.Raw.InitError | Should -BeFalse -Because 'it is not an error response either'
        [string]$o.Raw.Error | Should -BeExactly ('probe: ' + $script:R3aShapes[$Name].Problem)
    }

    It 'REL3-A: the real doctor reads it with check 7''s existing UNKNOWN row, naming what came -- never PASS (<Name>)' -ForEach @(
        @{ Name = 'no-result' }, @{ Name = 'null-result' }, @{ Name = 'no-capabilities' },
        @{ Name = 'null-capabilities' }, @{ Name = 'array-capabilities' }, @{ Name = 'string-result' }
    ) {
        $o = $script:R3aRuns[$Name]
        $o.Row | Should -Not -BeNullOrEmpty -Because ('doctor -ProbeNativeServe -Json must carry the check-7 row; stderr: ' + $o.DoctorErr)
        [string]$o.Row.status | Should -BeExactly 'unknown'
        [string]$o.Row.detail | Should -Match 'did not return an initialize result within 20 s'
        ([string]$o.Row.detail).Contains('(probe: ' + $script:R3aShapes[$Name].Problem + ')') | Should -BeTrue -Because ([string]$o.Row.detail)
        [string]$o.Row.detail | Should -Not -Match 'still GATED'
        [string]$o.Row.detail | Should -Not -Match 'can be REMOVED'
        [string]$o.Row.detail | Should -Not -Match 'answered initialize with an error'
    }

    It 'REL3-A control: a result whose capabilities object holds no nav provider is still received and still PASS "still gated", as before' {
        $o = $script:R3aGatedCaps
        $o.Raw | Should -Not -BeNullOrEmpty -Because ('stderr: ' + $o.DriverErr)
        [bool]$o.Raw.InitReceived | Should -BeTrue
        [bool]$o.Raw.InitHasStaticNav | Should -BeFalse
        [bool]$o.Raw.InitError | Should -BeFalse
        [string]$o.Raw.Error | Should -BeExactly ''
        [bool]$o.Raw.Exited | Should -BeTrue -Because 'the driver reached its graceful teardown'
        [string]$o.Row.status | Should -BeExactly 'pass'
        [string]$o.Row.detail | Should -Match 'still GATED'
    }

    It 'REL3-A: a result whose capabilities object is EMPTY is received -- the boundary of the rule -- and the driver records no exception for it (at the base it threw reading the empty property list, and skipped its teardown)' {
        $o = $script:R3aEmptyCaps
        $o.Raw | Should -Not -BeNullOrEmpty -Because ('stderr: ' + $o.DriverErr)
        [bool]$o.Raw.InitReceived | Should -BeTrue
        [bool]$o.Raw.InitHasStaticNav | Should -BeFalse
        [bool]$o.Raw.InitError | Should -BeFalse
        [string]$o.Raw.Error | Should -BeExactly '' -Because 'an empty capabilities object is a valid one'
        [bool]$o.Raw.Exited | Should -BeTrue -Because 'the driver reached its graceful teardown'
        [string]$o.Row.status | Should -BeExactly 'pass'
        [string]$o.Row.detail | Should -Match 'still GATED'
    }

    It 'REL3-A: every stand-in and every probe driver these runs started is gone after its run' {
        foreach ($o in @(@($script:R3aShapes.Keys | ForEach-Object { $script:R3aRuns[$_] }) + @($script:R3aGatedCaps, $script:R3aEmptyCaps))) {
            foreach ($g in @($o.DriverGone, $o.DoctorGone)) {
                $g.Pid | Should -BeGreaterThan 0 -Because 'each run starts exactly one stand-in, which records its pid'
                $g.Gone | Should -BeTrue -Because ('stand-in pid ' + $g.Pid + ' outlived its run')
            }
            $o.DriverLeft | Should -Be 0 -Because 'the driver run directly has exited'
            $o.DoctorDriverLeft | Should -Be 0 -Because 'the driver the doctor started for itself has exited'
        }
    }
}

# ===========================================================================
# The doctor stops a probe driver it gave up on, and what that driver started, on both hosts (dispatch 000326, REL3-B)
# ===========================================================================
# Get-DoctorNativeServeObservation waits InitTimeoutMs + 30 s for its driver and then stopped it with $p.Kill($true) in a
# bare catch. Process.Kill(bool) does not exist on .NET Framework, so under Windows PowerShell 5.1 the call threw, the catch
# swallowed it, and the driver -- with whatever it had started -- outlived the doctor (A2's census at scripts/doctor.ps1;
# FU2 review R6). Stop-DoctorProcessTree now stops the tree with the fallback tests/ScanHarness.Common.ps1's
# Stop-SvProcessTree carries -- Kill($true) where the runtime has it, else taskkill /T /F, then Kill() -- and judges the
# stop by what still runs: on Windows it lists the tree first (within 30 s) and names each process of it still running
# 2 s after the stop (with the stop's own error), or says the tree could not be listed again -- or at all, keeping a
# taskkill error (the leg's review, Z1); a taskkill error for a process of a listed tree that ended by itself is no
# failure. The caller names a failed stop in the probe's error, and an unconfirmed one as unconfirmed.
#
# THE INSTRUMENT. The observation starts its driver from -ScriptsDir, so each case hands it a directory of its own whose
# probe-native-serve.ps1 is a STAND-IN DRIVER: it records its pid, starts one child of its own (a PowerShell sleeper whose
# command line names that directory) and records that pid, then sleeps -- a driver that never finishes. The data root is a
# fresh lsp-double root (the PSES bundle check needs a start script there); CLAUDE_PLUGIN_DATA names it, and
# PSES_BUNDLE_PATH is absent, only around the one in-process call, both restored. -InitTimeoutMs -10000 shortens the
# doctor's wait (InitTimeoutMs + 30000 ms) to 20 s -- room for a slow runner to start the stand-in and its child; the
# stand-in ignores its arguments.
#
# RED AT BASE on Windows PowerShell 5.1 (4ab8250): the driver and its child are both alive after the observation returns;
# with taskkill.exe mocked to stop nothing, taskkill is never called and the error is exactly 'the probe subprocess timed
# out' -- the failure was swallowed. On PowerShell 7 Kill($true) exists, so the first test passes at the base there too:
# that run is the control. Every other test is a unit of Stop-DoctorProcessTree or of its caller, both new in this leg (so
# each fails at the base on every host it runs on): the caller's two wordings, with the function mocked; an exited process,
# which reports nothing; and on Windows the judgment -- a process of the listed tree still running is named (on 5.1 a real
# one, taskkill.exe mocked to stop only the root; on both hosts through a listing that still shows it), the judgment waits
# for the 2 s mark -- a process still going when the stop returns and gone by then is no failure -- a tree that cannot be
# listed again at the 2 s mark is unconfirmed, naming the pids still in use, a taskkill error for a tree that did stop is
# no failure (5.1), and with no listing 5.1
# falls back to judging taskkill by the root, while on both Windows hosts the stop of a tree that could not be listed at
# all is not confirmed, taskkill's error kept (the leg's review, Z1; RED over c0d55a4's scripts, where it read as a clean
# stop). Whatever a case leaves running is stopped by this file, by pid, only when its command line names the case's own
# directory. -FullNameFilter '*REL3-B*'.

Describe 'The doctor stops a probe driver it gave up on, with what it started (dispatch 000326, REL3-B; A2 census, FU2 review R6)' -Skip:$script:SkipProbe {
    BeforeAll {
        $script:R3bRepo = Split-Path -Parent $PSScriptRoot
        $script:R3bScripts = Join-Path $script:R3bRepo 'scripts'
        . (Join-Path $script:R3bScripts 'lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')
        . (Join-Path $script:R3bScripts 'doctor.ps1')   # dot-source safe: defines the functions, runs no check
        $script:R3bCtxs = New-Object System.Collections.ArrayList

        function New-R3bCase {
            # A data root with a PSES start script, and a scripts directory whose probe-native-serve.ps1 never finishes.
            $ctx = New-LspDoubleRoot -Scenario @{ initialize = @{ mode = 'silent' }; lifetimeSec = 60 } -Tag 'rel3b'
            [void]$script:R3bCtxs.Add($ctx)
            $dir = Join-Path $ctx.Root 'fake-scripts'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $sleeper = Join-Path $dir 'child-sleeper.ps1'
            [System.IO.File]::WriteAllText($sleeper, "Start-Sleep -Seconds 300`n", (New-Object System.Text.UTF8Encoding($false)))
            $driverText = @(
                '# A stand-in probe driver (dispatch 000326, REL3-B): it records its pid, starts one child, records that pid, and sleeps.'
                '$dir = $PSScriptRoot'
                '[System.IO.File]::WriteAllText((Join-Path $dir ''driver.pid''), [string]$PID)'
                '$psi = New-Object System.Diagnostics.ProcessStartInfo'
                '$psi.FileName = (Get-Process -Id $PID).Path'
                '$psi.Arguments = ''-NoLogo -NoProfile -ExecutionPolicy Bypass -File "'' + (Join-Path $dir ''child-sleeper.ps1'') + ''"'''
                '$psi.UseShellExecute = $false'
                '$psi.CreateNoWindow = $true'
                '$c = [System.Diagnostics.Process]::Start($psi)'
                '[System.IO.File]::WriteAllText((Join-Path $dir ''child.pid''), [string]$c.Id)'
                'Start-Sleep -Seconds 300') -join "`n"
            [System.IO.File]::WriteAllText((Join-Path $dir 'probe-native-serve.ps1'), ($driverText + "`n"), (New-Object System.Text.UTF8Encoding($false)))
            return [pscustomobject]@{ Ctx = $ctx; Dir = $dir; DriverPidPath = (Join-Path $dir 'driver.pid'); ChildPidPath = (Join-Path $dir 'child.pid') }
        }

        function Read-R3bPid([string]$Path) {
            if (-not (Test-Path -LiteralPath $Path)) { return 0 }
            try { return [int]([System.IO.File]::ReadAllText($Path).Trim()) } catch { return 0 }
        }

        function Wait-R3bGone([int]$ProcessIdValue, [int]$TimeoutMs = 10000) {
            # $true when no process has the pid within the wait.
            if ($ProcessIdValue -le 0) { return $true }
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.ElapsedMilliseconds -lt $TimeoutMs -and (Test-LspDoubleProcessAlive -ProcessIdValue $ProcessIdValue)) { Start-Sleep -Milliseconds 100 }
            return (-not (Test-LspDoubleProcessAlive -ProcessIdValue $ProcessIdValue))
        }

        function Stop-R3bLeftovers {
            # Stop what a case left running -- by pid, only when the command line names the case's own directory -- and say
            # whether all of it is gone. Through the .NET Process object, so no mocked command stands in for the stop.
            param($Case)
            $allGone = $true
            foreach ($pidPath in @($Case.ChildPidPath, $Case.DriverPidPath)) {
                $p = Read-R3bPid $pidPath
                if ($p -le 0 -or -not (Test-LspDoubleProcessAlive -ProcessIdValue $p)) { continue }
                $cl = ''
                try { $cl = [string](Get-ProcessCommandLine $p) } catch { $cl = '' }
                if ($cl.IndexOf([string]$Case.Dir, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    try { ([System.Diagnostics.Process]::GetProcessById($p)).Kill() } catch { }
                }
                if (-not (Wait-R3bGone -ProcessIdValue $p -TimeoutMs 10000)) { $allGone = $false }
            }
            return $allGone
        }

        function Start-R3bDriverDirectly {
            # The case's stand-in driver, started by this test (not by the doctor), with its child; returns the Process once
            # the child's pid is recorded.
            param($Case)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = (Get-Process -Id $PID).Path
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Case.Dir 'probe-native-serve.ps1'))
            $root = [System.Diagnostics.Process]::Start($psi)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ((Read-R3bPid $Case.ChildPidPath) -le 0 -and $sw.ElapsedMilliseconds -lt 30000) { Start-Sleep -Milliseconds 100 }
            return $root
        }

        function Start-R3bSleeper {
            # A plain process of this test's own: the host running this file, sleeping.
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = (Get-Process -Id $PID).Path
            $psi.Arguments = '-NoLogo -NoProfile -Command Start-Sleep -Seconds 120'
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            return [System.Diagnostics.Process]::Start($psi)
        }

        function Invoke-R3bObservation {
            # The doctor's own observation, in this process, against the case's root and stand-in driver.
            param($Case)
            $savedData = $env:CLAUDE_PLUGIN_DATA
            $savedBundle = $env:PSES_BUNDLE_PATH
            try {
                $env:CLAUDE_PLUGIN_DATA = $Case.Ctx.Root
                if ($null -ne $savedBundle) { Remove-Item -LiteralPath 'Env:PSES_BUNDLE_PATH' }
                return (Get-DoctorNativeServeObservation -ScriptsDir $Case.Dir -InitTimeoutMs -10000)
            } finally {
                if ($null -eq $savedData) { Remove-Item -LiteralPath 'Env:CLAUDE_PLUGIN_DATA' -ErrorAction SilentlyContinue } else { $env:CLAUDE_PLUGIN_DATA = $savedData }
                if ($null -ne $savedBundle) { $env:PSES_BUNDLE_PATH = $savedBundle }
            }
        }

        function Get-R3bRow {
            # Check 7's row for an observation, through the pure decision.
            param($Obs)
            return (Test-DoctorNativeServe -Determinable $Obs.Determinable -Reason $Obs.Reason -InitReceived $Obs.InitReceived -HasStaticNav $Obs.HasStaticNav `
                    -ProbeError $Obs.Error -ElapsedMs $Obs.ElapsedMs -TimeoutMs 20000 -InitError $Obs.InitError -InitErrorCode $Obs.InitErrorCode -InitErrorMessage $Obs.InitErrorMessage)
        }
    }

    AfterAll {
        foreach ($ctx in @($script:R3bCtxs)) { if ($null -ne $ctx) { Remove-LspDoubleRoot -Ctx $ctx } }
    }

    It 'REL3-B: a driver past the doctor''s wait is stopped with the child it started, on this host -- both are gone' {
        # The stop is judged first, by what still runs; the error after it: a stop that worked adds nothing to the timeout.
        # One outcome is not this test's subject (the leg's review, AA2): when the doctor's own listing of the tree fails,
        # or takes over its 30 s bound, the doctor says, rightly, that the stop of the rest of the tree was not confirmed.
        # The driver and its child gone, the test then ends inconclusive with that error, never passed or failed on it.
        $case = New-R3bCase
        try {
            $obs = Invoke-R3bObservation -Case $case
            $driverPid = Read-R3bPid $case.DriverPidPath
            $childPid = Read-R3bPid $case.ChildPidPath
            Write-Host ('[REL3-B ' + $PSVersionTable.PSEdition + '] driver=' + $driverPid + ' child=' + $childPid + " error='" + [string]$obs.Error + "'")
            $driverPid | Should -BeGreaterThan 0 -Because 'the stand-in driver ran and recorded its pid (the case was exercised)'
            $childPid | Should -BeGreaterThan 0 -Because 'the stand-in driver started its child before the doctor gave up on it'
            [bool]$obs.Determinable | Should -BeTrue
            (Wait-R3bGone -ProcessIdValue $driverPid) | Should -BeTrue -Because ('the driver pid ' + $driverPid + ' must be stopped by the doctor on ' + $PSVersionTable.PSEdition)
            (Wait-R3bGone -ProcessIdValue $childPid) | Should -BeTrue -Because ('the child pid ' + $childPid + ' must go with its driver''s tree on ' + $PSVersionTable.PSEdition)
            $err = [string]$obs.Error
            $unlisted = 'the process tree of pid ' + $driverPid + ' could not be listed, so the stop of the processes it started was not confirmed'
            if ($err.StartsWith('the probe subprocess timed out, and its stop was not confirmed: ', [System.StringComparison]::Ordinal) -and $err.EndsWith($unlisted, [System.StringComparison]::Ordinal)) {
                Set-ItResult -Inconclusive -Because ('the doctor could not list the process tree on this host, so it reported its stop as not confirmed; the driver and its child are gone')
            }
            [string]$obs.Error | Should -BeExactly 'the probe subprocess timed out' -Because 'the stop worked, so nothing is added to the timeout'
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'whatever this case started is gone after it'
        }
    }

    It 'REL3-B: the observation names a failed stop in its error and check 7''s row, on either host (a unit of the caller, Stop-DoctorProcessTree mocked; the command is new in this leg, so it fails at the base)' {
        # The caller's half of "a stop that fails is named", on every host: the 5.1 tests below make a real failing stop
        # through a mocked taskkill.exe; Kill($true) on PowerShell 7 cannot be made to fail, so the function is mocked here.
        $case = New-R3bCase
        try {
            Mock Stop-DoctorProcessTree { return [pscustomobject]@{ Stopped = $false; Failed = $true; Detail = 'Kill($true): simulated; pid 1 was still running after it' } }
            $obs = Invoke-R3bObservation -Case $case
            Should -Invoke Stop-DoctorProcessTree -Times 1 -Exactly
            [string]$obs.Error | Should -BeExactly 'the probe subprocess timed out, and stopping it failed: Kill($true): simulated; pid 1 was still running after it'
            $row = Get-R3bRow -Obs $obs
            [string]$row.Status | Should -BeExactly 'unknown'
            ([string]$row.Detail).Contains('stopping it failed: Kill($true): simulated') | Should -BeTrue -Because ([string]$row.Detail)
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'the mock stopped nothing, so this file stops what the case started'
        }
    }

    It 'REL3-B: the observation calls a stop it could not confirm unconfirmed, not failed (a unit of the caller, Stop-DoctorProcessTree mocked; the leg''s review, U4)' {
        $case = New-R3bCase
        try {
            Mock Stop-DoctorProcessTree { return [pscustomobject]@{ Stopped = $true; Failed = $false; Detail = 'the process tree of pid 1 could not be listed again to confirm it stopped' } }
            $obs = Invoke-R3bObservation -Case $case
            Should -Invoke Stop-DoctorProcessTree -Times 1 -Exactly
            [string]$obs.Error | Should -BeExactly 'the probe subprocess timed out, and its stop was not confirmed: the process tree of pid 1 could not be listed again to confirm it stopped'
            [string]$obs.Error | Should -Not -Match 'failed' -Because 'nothing is known to have failed'
            [string](Get-R3bRow -Obs $obs).Status | Should -BeExactly 'unknown'
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'the mock stopped nothing, so this file stops what the case started'
        }
    }

    It 'REL3-B: Stop-DoctorProcessTree on a process that has already exited reports it stopped, with nothing to report, and does not throw (a unit of a function new in this leg, so it fails at the base)' {
        # The leg's review, R1: on Windows PowerShell 5.1 the first version of the function took taskkill's "not found" for an
        # exited process as a failed stop, and its Detail -- the field the caller reads -- named it. Measured at 45c4f49 on
        # 5.1: Detail 'Kill($true): ...; taskkill /T /F exited 128: ERROR: The process "<pid>" not found.'; '' on PowerShell 7.
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = (Get-Process -Id $PID).Path
        $psi.Arguments = '-NoLogo -NoProfile -Command exit'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.WaitForExit(60000) | Should -BeTrue
        $script:R3bStopOfExited = $null
        { $script:R3bStopOfExited = Stop-DoctorProcessTree -Process $p } | Should -Not -Throw
        $script:R3bStopOfExited.Stopped | Should -BeTrue
        $script:R3bStopOfExited.Failed | Should -BeFalse
        [string]$script:R3bStopOfExited.Detail | Should -BeExactly '' -Because 'a process that had already exited was not a failed stop, on either host'
    }

    It 'REL3-B: on Windows the doctor''s process listing is bounded at 30 s -- Get-CimInstance gets an operation timeout of 30 s, and a listing that times out reads as no listing (a unit of a function new in this leg; Get-CimInstance mocked; the leg''s review, Y1, Z1 and Z2)' -Skip:(-not $script:OnWindows) {
        # The leg's review, round 8, Y1: the listing before the stop took about 5 s on the leg's host and had no bound, so a
        # wedged WMI service would have held the doctor before anything was stopped. Round 9, Z1 and Z2: the first bound,
        # 10 s, was too near a listing of 5 to 9 s on that host, so the bound is 30 s.
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_Process' } { throw 'simulated by the REL3-B test: the WMI operation timed out' }
        $r = Get-DoctorProcessKeys
        ($null -eq $r) | Should -BeTrue -Because 'a listing that fails or times out is no listing'
        Should -Invoke Get-CimInstance -Times 1 -Exactly -ParameterFilter { $ClassName -eq 'Win32_Process' -and $OperationTimeoutSec -eq 30 }
    }

    It 'REL3-B: on Windows PowerShell 5.1 a process of the listed tree that taskkill left running -- a child, its root stopped -- is named (a unit of a function new in this leg; taskkill.exe mocked to stop only the root)' -Skip:($PSVersionTable.PSEdition -ne 'Desktop') {
        # The leg's review, round 2, S1: deciding by the root alone hid a child the stop left running -- measured at 6f67762
        # with this mock: Detail '' with the child alive (evidence/review/red-head2-B-powershell.txt). The mock stops only the
        # root -- a stand-in driver this test starts, which has started a child of its own -- prints taskkill's line for a
        # child it could not end, and exits 1. (On PowerShell 7 the tree kill is used: skipped there.)
        $case = New-R3bCase
        try {
            $root = Start-R3bDriverDirectly -Case $case
            $script:R3bRootPid = $root.Id
            $script:R3bChildPid = Read-R3bPid $case.ChildPidPath
            $script:R3bChildPid | Should -BeGreaterThan 0 -Because 'the stand-in started its child (the case was exercised)'
            Mock taskkill.exe {
                Microsoft.PowerShell.Management\Stop-Process -Id $script:R3bRootPid -Force
                $global:LASTEXITCODE = 1
                ('ERROR: The process with PID ' + $script:R3bChildPid + ' (child process of PID ' + $script:R3bRootPid + ') could not be terminated.')
            }
            $r = Stop-DoctorProcessTree -Process $root
            Should -Invoke taskkill.exe -Times 1 -Exactly
            $r.Stopped | Should -BeTrue -Because 'the root was stopped'
            $r.Failed | Should -BeTrue
            [string]$r.Detail | Should -Match ('^taskkill /T /F exited 1: ERROR: The process with PID ' + $script:R3bChildPid + ' ')
            ([string]$r.Detail).Contains('pid ' + $script:R3bChildPid + ', in the tree of pid ' + $script:R3bRootPid + ', was still running after it') |
                Should -BeTrue -Because ([string]$r.Detail)
            (Test-LspDoubleProcessAlive -ProcessIdValue $script:R3bChildPid) | Should -BeTrue -Because 'the detail is true: the child still runs'
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'this file stops the child the mocked taskkill left running'
        }
    }

    It 'REL3-B: on Windows a process of the listed tree still in use at the 2 s mark and still listed then is named, on this host (a unit of a function new in this leg; the pid check and the listing after the stop mocked)' -Skip:(-not $script:OnWindows) {
        # The judgment on either Windows host -- PowerShell 7 included, whose tree kill cannot be made to leave a process: the
        # stop runs for real (Kill($true), or taskkill on 5.1) on a stand-in driver this test starts, with its child; the
        # first listing is a real one; the runtime's pid list is made to show the child's pid still in use, so the tree is
        # listed again at the 2 s mark, and that listing still shows the child, as it would a survivor.
        $case = New-R3bCase
        try {
            $root = Start-R3bDriverDirectly -Case $case
            $script:R3bRootPid = $root.Id
            $script:R3bChildPid = Read-R3bPid $case.ChildPidPath
            $script:R3bChildPid | Should -BeGreaterThan 0 -Because 'the stand-in started its child (the case was exercised)'
            $script:R3bSnapshot = @(Get-DoctorProcessKeys)
            $script:R3bChildRow = @($script:R3bSnapshot | Where-Object { $_.Id -eq $script:R3bChildPid }) | Select-Object -First 1
            $script:R3bChildRow | Should -Not -BeNullOrEmpty -Because 'the real listing shows the child'
            $script:R3bListCalls = 0
            Mock Get-DoctorProcessKeys { $script:R3bListCalls++; if ($script:R3bListCalls -eq 1) { return $script:R3bSnapshot }; return @($script:R3bChildRow) }
            Mock Get-DoctorLivePids { return @($script:R3bChildPid) }
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $r = Stop-DoctorProcessTree -Process $root
            $script:R3bListCalls | Should -Be 2 -Because 'the tree was listed before the stop and once again, at the 2 s mark'
            $sw.ElapsedMilliseconds | Should -BeGreaterOrEqual 2000 -Because 'the judgment waits for the 2 s mark'
            $r.Stopped | Should -BeTrue
            $r.Failed | Should -BeTrue
            ([string]$r.Detail).Contains('pid ' + $script:R3bChildPid + ', in the tree of pid ' + $script:R3bRootPid + ', was still running after it') |
                Should -BeTrue -Because ([string]$r.Detail)
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'whatever this case started is gone after it'
        }
    }

    It 'REL3-B: on Windows a process of the tree still going when the stop returns is judged at the 2 s mark, not on a listing taken at once -- gone by then, it is no failed stop (a unit of a function new in this leg; the pid check and the listings mocked; the leg''s review, X1)' -Skip:(-not $script:OnWindows) {
        # The leg's review, round 7, X1: one Win32_Process listing takes seconds on a busy host, and the stop used to be judged
        # on the first listing after it, which can still show a process of the tree that is ending. Here the first listing is
        # real; the runtime's pid list shows the child of a stand-in driver this test starts for 600 ms after the stop and then
        # no more; any listing after the stop would still show it. The child is gone by the 2 s mark, so the tree is not
        # listed again and nothing is reported.
        $case = New-R3bCase
        try {
            $root = Start-R3bDriverDirectly -Case $case
            $script:R3bRootPid = $root.Id
            $script:R3bChildPid = Read-R3bPid $case.ChildPidPath
            $script:R3bChildPid | Should -BeGreaterThan 0 -Because 'the stand-in started its child (the case was exercised)'
            $script:R3bSnapshot = @(Get-DoctorProcessKeys)
            $script:R3bChildRow = @($script:R3bSnapshot | Where-Object { $_.Id -eq $script:R3bChildPid }) | Select-Object -First 1
            $script:R3bChildRow | Should -Not -BeNullOrEmpty -Because 'the real listing shows the child'
            $script:R3bListCalls = 0
            Mock Get-DoctorProcessKeys { $script:R3bListCalls++; if ($script:R3bListCalls -eq 1) { return $script:R3bSnapshot }; return @($script:R3bChildRow) }
            $script:R3bClock = $null
            Mock Get-DoctorLivePids {
                if ($null -eq $script:R3bClock) { $script:R3bClock = [System.Diagnostics.Stopwatch]::StartNew() }
                if ($script:R3bClock.ElapsedMilliseconds -lt 600) { return @($script:R3bChildPid) }
                return @(0)
            }
            $r = Stop-DoctorProcessTree -Process $root
            $script:R3bListCalls | Should -Be 1 -Because 'every listed pid was gone before the 2 s mark, so the tree was not listed again'
            $r.Stopped | Should -BeTrue
            $r.Failed | Should -BeFalse
            [string]$r.Detail | Should -BeExactly '' -Because 'the process that was still going when the stop returned was gone 2 s after it'
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'whatever this case started is gone after it'
        }
    }

    It 'REL3-B: on Windows a stop whose tree cannot be listed again at the 2 s mark is reported as not confirmed, never as a clean stop or a failed one (a unit of a function new in this leg; the pid check and the second listing mocked)' -Skip:(-not $script:OnWindows) {
        # The leg's review, round 3, T2: a listing that failed after the stop read as "nothing survived". The first listing is
        # a real one taken here; the runtime's pid list is made to show the stopped process's pid still in use, so the tree
        # is listed again at the 2 s mark, and that listing fails. The stop's own error, if it reported one, comes first.
        $p = Start-R3bSleeper
        try {
            $script:R3bSleeperPid = $p.Id
            $script:R3bSnapshot = Get-DoctorProcessKeys
            $script:R3bSnapshot | Should -Not -BeNullOrEmpty -Because 'the real listing works on this host'
            $script:R3bListCalls = 0
            Mock Get-DoctorProcessKeys { $script:R3bListCalls++; if ($script:R3bListCalls -eq 1) { return $script:R3bSnapshot }; return $null }
            Mock Get-DoctorLivePids { return @($script:R3bSleeperPid) }
            $r = Stop-DoctorProcessTree -Process $p
            $script:R3bListCalls | Should -Be 2 -Because 'the tree was listed before the stop and again at the 2 s mark'
            $r.Stopped | Should -BeTrue
            $r.Failed | Should -BeFalse -Because 'nothing is known to have outlived the stop'
            [string]$r.Detail | Should -Match ('(^|; )pid ' + $p.Id + ' may still be running 2 s after it; the process tree of pid ' + $p.Id + ' could not be listed again to confirm it stopped$')
            [string]$r.Detail | Should -Not -Match 'was still running'
        } finally {
            if (-not $p.HasExited) { try { $p.Kill() } catch { } }
            [void]$p.WaitForExit(15000)
        }
    }

    It 'REL3-B: on Windows, a pid of the tree still in use at the 2 s mark when the listing then fails leaves the stop not confirmed, naming that pid, never a failed stop (a unit of a function new in this leg; the pid check and the listing mocked; the leg''s review, V1)' -Skip:(-not $script:OnWindows) {
        # The leg's review, round 5, V1: what was still seen after the stop -- a process of the tree that may yet be ending --
        # was reported as a failure when the next listing failed. Here the first listing is a real one, the runtime's pid
        # list shows the child of a stand-in driver this test starts still in use, and the listing at the 2 s mark fails.
        $case = New-R3bCase
        try {
            $root = Start-R3bDriverDirectly -Case $case
            $script:R3bRootPid = $root.Id
            $script:R3bChildPid = Read-R3bPid $case.ChildPidPath
            $script:R3bChildPid | Should -BeGreaterThan 0 -Because 'the stand-in started its child (the case was exercised)'
            $script:R3bSnapshot = @(Get-DoctorProcessKeys)
            ($script:R3bSnapshot | Where-Object { $_.Id -eq $script:R3bChildPid }) | Should -Not -BeNullOrEmpty -Because 'the real listing shows the child'
            $script:R3bListCalls = 0
            Mock Get-DoctorProcessKeys { $script:R3bListCalls++; if ($script:R3bListCalls -eq 1) { return $script:R3bSnapshot }; return $null }
            Mock Get-DoctorLivePids { return @($script:R3bChildPid) }
            $r = Stop-DoctorProcessTree -Process $root
            $script:R3bListCalls | Should -Be 2 -Because 'the tree was listed before the stop and again at the 2 s mark, failing'
            $r.Stopped | Should -BeTrue
            $r.Failed | Should -BeFalse -Because 'nothing is known to have outlived the stop'
            [string]$r.Detail | Should -Match ('pid ' + $script:R3bChildPid + ', in the tree of pid ' + $script:R3bRootPid + ', may still be running 2 s after it; the process tree of pid ' + $script:R3bRootPid + ' could not be listed again to confirm it stopped$')
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'whatever this case started is gone after it'
        }
    }

    It 'REL3-B: on Windows PowerShell 5.1 a taskkill error for a tree that did stop -- a process of it ending by itself -- is no failed stop (a unit of a function new in this leg; taskkill.exe mocked; the leg''s review, R1 and U1)' -Skip:($PSVersionTable.PSEdition -ne 'Desktop') {
        # A process of the tree may end by itself while the tree goes (a conhost when its console's last process ends), and
        # taskkill then says it found no running instance and exits non-zero. Here the mock stops the root and its child --
        # a stand-in driver this test starts -- and then reports that error; nothing of the listed tree runs afterwards.
        $case = New-R3bCase
        try {
            $root = Start-R3bDriverDirectly -Case $case
            $script:R3bRootPid = $root.Id
            $script:R3bChildPid = Read-R3bPid $case.ChildPidPath
            $script:R3bChildPid | Should -BeGreaterThan 0 -Because 'the stand-in started its child (the case was exercised)'
            Mock taskkill.exe {
                Microsoft.PowerShell.Management\Stop-Process -Id $script:R3bRootPid -Force
                Microsoft.PowerShell.Management\Stop-Process -Id $script:R3bChildPid -Force
                $global:LASTEXITCODE = 128
                'ERROR: The process "0" not found.'
            }
            $r = Stop-DoctorProcessTree -Process $root
            Should -Invoke taskkill.exe -Times 1 -Exactly
            $r.Stopped | Should -BeTrue
            $r.Failed | Should -BeFalse
            [string]$r.Detail | Should -BeExactly '' -Because 'the whole tree stopped, whatever taskkill said'
            (Wait-R3bGone -ProcessIdValue $script:R3bChildPid) | Should -BeTrue
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'whatever this case started is gone after it'
        }
    }

    It 'REL3-B: where the tree cannot be listed, Windows PowerShell 5.1 judges taskkill /T /F by the root: a taskkill that stops nothing is named with the root it left running, which Kill() then stops (a unit of a function new in this leg; the listing and taskkill.exe mocked)' -Skip:($PSVersionTable.PSEdition -ne 'Desktop') {
        # Get-DoctorProcessKeys is mocked to fail, so nothing is listed; this host -- with no tree kill -- runs taskkill /T /F,
        # here a mock that stops nothing and exits 1. (On PowerShell 7 the runtime's tree kill is used: skipped there.) The
        # tree was never listed, so the detail also says the stop of what the root started was not confirmed (the leg's
        # review, Z1).
        Mock Get-DoctorProcessKeys { return $null }
        Mock taskkill.exe { $global:LASTEXITCODE = 1; 'ERROR: simulated by the REL3-B test' }
        $p = Start-R3bSleeper
        try {
            $r = Stop-DoctorProcessTree -Process $p
            Should -Invoke taskkill.exe -Times 1 -Exactly
            $r.Stopped | Should -BeTrue -Because 'the Kill() fallback stops the process itself'
            $r.Failed | Should -BeTrue
            [string]$r.Detail | Should -BeExactly ('taskkill /T /F exited 1: ERROR: simulated by the REL3-B test; pid ' + $p.Id + ' was still running after it; the process tree of pid ' + $p.Id + ' could not be listed, so the stop of the processes it started was not confirmed')
            $p.HasExited | Should -BeTrue
        } finally {
            if (-not $p.HasExited) { try { $p.Kill() } catch { } }
            [void]$p.WaitForExit(15000)
        }
    }

    It 'REL3-B: on Windows a stop whose tree could not be listed at all is reported as not confirmed, never as a clean stop -- on Windows PowerShell 5.1 with the taskkill error that names the child it left running (a unit of a function new in this leg; the listing mocked to fail, and on 5.1 taskkill.exe mocked to stop only the root; the leg''s review, Z1)' -Skip:(-not $script:OnWindows) {
        # The leg's review, round 9, Z1: when the first listing failed, the stop was judged by the root alone, and on 5.1 a
        # taskkill error was dropped once the root had stopped -- the reviewer's case, a stand-in driver this test starts with
        # its child: at c0d55a4 it read Stopped, not Failed, Detail '' while the child still ran. Get-DoctorProcessKeys is
        # mocked to fail, so nothing is listed. On 5.1 the mocked taskkill stops only the root, prints taskkill's line for a
        # child it could not end, and exits 1; on PowerShell 7 the runtime's tree kill stops both for real, and the stop is
        # still not confirmed: the tree was never listed.
        $case = New-R3bCase
        try {
            $root = Start-R3bDriverDirectly -Case $case
            $script:R3bRootPid = $root.Id
            $script:R3bChildPid = Read-R3bPid $case.ChildPidPath
            $script:R3bChildPid | Should -BeGreaterThan 0 -Because 'the stand-in started its child (the case was exercised)'
            Mock Get-DoctorProcessKeys { return $null }
            Mock taskkill.exe {
                Microsoft.PowerShell.Management\Stop-Process -Id $script:R3bRootPid -Force
                $global:LASTEXITCODE = 1
                ('ERROR: The process with PID ' + $script:R3bChildPid + ' (child process of PID ' + $script:R3bRootPid + ') could not be terminated.')
            }
            $r = Stop-DoctorProcessTree -Process $root
            $unlisted = 'the process tree of pid ' + $script:R3bRootPid + ' could not be listed, so the stop of the processes it started was not confirmed'
            Should -Invoke Get-DoctorProcessKeys -Times 1 -Exactly -Because 'the tree was listed once, before the stop, and that listing failed'
            $r.Stopped | Should -BeTrue -Because 'the root was stopped'
            $r.Failed | Should -BeFalse -Because 'nothing is known to have outlived the stop'
            if ($PSVersionTable.PSEdition -eq 'Desktop') {
                Should -Invoke taskkill.exe -Times 1 -Exactly
                [string]$r.Detail | Should -BeExactly ('taskkill /T /F exited 1: ERROR: The process with PID ' + $script:R3bChildPid + ' (child process of PID ' + $script:R3bRootPid + ') could not be terminated.; ' + $unlisted)
                (Test-LspDoubleProcessAlive -ProcessIdValue $script:R3bChildPid) | Should -BeTrue -Because 'the detail is warranted: the child still runs'
            } else {
                Should -Invoke taskkill.exe -Times 0 -Exactly -Because 'the runtime has the tree kill'
                [string]$r.Detail | Should -BeExactly $unlisted
                (Wait-R3bGone -ProcessIdValue $script:R3bChildPid) | Should -BeTrue -Because 'the tree kill stopped the child'
            }
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'this file stops the child the mocked taskkill left running'
        }
    }

    It 'REL3-B: on Windows PowerShell 5.1 a driver past the doctor''s wait whose stop fails is named in the probe''s error and check 7''s row, not swallowed (taskkill.exe mocked to stop nothing)' -Skip:($PSVersionTable.PSEdition -ne 'Desktop') {
        # The leg's review, round 2, S6: the failure the scope names, through the doctor's own observation. At the base the
        # error is exactly 'the probe subprocess timed out' -- Kill($true) threw, the catch swallowed it, and taskkill was
        # never run -- with the driver and its child left running.
        $case = New-R3bCase
        try {
            Mock taskkill.exe { $global:LASTEXITCODE = 1; 'ERROR: simulated by the REL3-B test' }
            $obs = Invoke-R3bObservation -Case $case
            $driverPid = Read-R3bPid $case.DriverPidPath
            $childPid = Read-R3bPid $case.ChildPidPath
            $childPid | Should -BeGreaterThan 0 -Because 'the stand-in driver started its child before the doctor gave up on it'
            Should -Invoke taskkill.exe -Times 1 -Exactly
            [string]$obs.Error | Should -Match ('^the probe subprocess timed out, and stopping it failed: taskkill /T /F exited 1: ERROR: simulated by the REL3-B test; ')
            ([string]$obs.Error).Contains('pid ' + $childPid + ', in the tree of pid ' + $driverPid + ', was still running after it') | Should -BeTrue -Because ([string]$obs.Error)
            $row = Get-R3bRow -Obs $obs
            [string]$row.Status | Should -BeExactly 'unknown'
            ([string]$row.Detail).Contains('stopping it failed: taskkill /T /F exited 1') | Should -BeTrue -Because ([string]$row.Detail)
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue -Because 'the mocked taskkill stopped nothing, so this file stops what the case started'
        }
    }

    It 'REL3-B control: a driver that finishes inside the doctor''s wait is read, not stopped -- as before' {
        # Passes at the base and at the head on both hosts: the stop is reached only past the wait. Where the stop function
        # exists (from this leg on) it is also mocked, and must not be called (the leg's review, U6); at the base the old stop
        # was inline in the timeout branch, which an Error of '' rules out.
        $case = New-R3bCase
        $finishing = @(
            'param([string]$DataRoot, [string]$ResultPath, [string]$InitTimeoutMs)'
            '[System.IO.File]::WriteAllText((Join-Path $PSScriptRoot ''driver.pid''), [string]$PID)'
            '$r = ''{"Launched":true,"InitReceived":true,"InitHasStaticNav":false,"InitError":false,"InitErrorCode":"","InitErrorMessage":"","InitElapsedMs":7,"InterceptsSeen":[],"Exited":true,"Error":""}'''
            '[System.IO.File]::WriteAllText($ResultPath, $r, (New-Object System.Text.UTF8Encoding($false)))') -join "`n"
        [System.IO.File]::WriteAllText((Join-Path $case.Dir 'probe-native-serve.ps1'), ($finishing + "`n"), (New-Object System.Text.UTF8Encoding($false)))
        try {
            $hasStop = $null -ne (Get-Command -Name 'Stop-DoctorProcessTree' -CommandType Function -ErrorAction SilentlyContinue)
            if ($hasStop) { Mock Stop-DoctorProcessTree { return [pscustomobject]@{ Stopped = $true; Failed = $false; Detail = '' } } }
            $savedData = $env:CLAUDE_PLUGIN_DATA
            $savedBundle = $env:PSES_BUNDLE_PATH
            try {
                $env:CLAUDE_PLUGIN_DATA = $case.Ctx.Root
                if ($null -ne $savedBundle) { Remove-Item -LiteralPath 'Env:PSES_BUNDLE_PATH' }
                $obs = Get-DoctorNativeServeObservation -ScriptsDir $case.Dir -InitTimeoutMs 20000
            } finally {
                if ($null -eq $savedData) { Remove-Item -LiteralPath 'Env:CLAUDE_PLUGIN_DATA' -ErrorAction SilentlyContinue } else { $env:CLAUDE_PLUGIN_DATA = $savedData }
                if ($null -ne $savedBundle) { $env:PSES_BUNDLE_PATH = $savedBundle }
            }
            (Read-R3bPid $case.DriverPidPath) | Should -BeGreaterThan 0 -Because 'the finishing driver ran'
            [bool]$obs.Determinable | Should -BeTrue
            [bool]$obs.InitReceived | Should -BeTrue -Because 'the result file it wrote was read'
            [int]$obs.ElapsedMs | Should -Be 7
            [string]$obs.Error | Should -BeExactly '' -Because 'the timeout branch -- the only one that stops the driver -- was not taken'
            if ($hasStop) { Should -Invoke Stop-DoctorProcessTree -Times 0 -Exactly }
        } finally {
            (Stop-R3bLeftovers -Case $case) | Should -BeTrue
        }
    }
}
