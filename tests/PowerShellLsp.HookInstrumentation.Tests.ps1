#Requires -Version 5.1

# Flake instrumentation harness proofs (dispatch 000159, leg 1a -- steps 1 and 2 of the
# fix shape dispatch 000156 leg 4 recorded).
#
# WHAT 000156 LEG 4 ESTABLISHED, AND WHY IT COULD GO NO FURTHER. It retrieved the failing
# run's artifacts intact and FALSIFIED the standing explanation of the honor-block flake:
# the code comments blamed the 000030 relaunch+retry path accumulating past CapMs, but the
# recorded It duration was 3.3167s against a 25000ms cap. Nothing was killed at a cap.
# It then stopped, because the two things needed to go further are both unobservable:
#
#   (1) the failing sub-cases run against ISOLATED data roots under the OS temp dir, while
#       CI uploads only psls-test-data/** -- so their logs never reach the artifact, and
#       several AfterAll blocks discard the root on top of that; and
#   (2) Invoke-PluginHook collapses THREE distinct failures into one empty string, so the
#       assertion that trips cannot say which one happened.
#
# This file proves the two instruments that close those gaps. It does NOT implement step 3
# (bounded retry / widened window): the evidence needed to choose between those does not
# exist yet, and producing it is the entire point of shipping the instruments first.
#
# NO Start-Sleep APPEARS ANYWHERE IN THIS FILE, including in the fixtures it generates.
# The killed-at-cap path is forced with a child that blocks on a ManualResetEventSlim that
# is never set -- it does not merely take a long time, it NEVER exits, so WaitForExit()
# times out deterministically rather than probabilistically. A sleep would have introduced
# exactly the kind of timing window this dispatch exists to stop reasoning about.
#
# ASCII-only (PS 5.1 reads a UTF-8-without-BOM file through the Windows-1252 codepage).
#
# Author: Mike Andersen / powershell-lsp plugin.

BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
    . (Join-Path $PSScriptRoot 'Integration.Common.ps1')

    $script:HiRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-hookinstr-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $script:HiRoot | Out-Null
    Set-PslsOwnerMarker -DataRoot $script:HiRoot -MintingFile 'tests/PowerShellLsp.HookInstrumentation.Tests.ps1'

    # A child that NEVER exits -- blocks on an event nobody sets. No sleep, no timing window.
    $script:HiNeverExits = Join-Path $script:HiRoot 'never-exits.ps1'
    Set-Content -LiteralPath $script:HiNeverExits -Encoding ascii -Value @(
        '$ev = New-Object System.Threading.ManualResetEventSlim($false)'
        '[void]$ev.Wait()'
    )

    # A child that exits cleanly having written NOTHING to stdout.
    $script:HiEmptyStdout = Join-Path $script:HiRoot 'empty-stdout.ps1'
    Set-Content -LiteralPath $script:HiEmptyStdout -Encoding ascii -Value @('exit 0')

    # A child that exits cleanly WITH stdout, so the 'ok' rung is not vacuous.
    $script:HiWithStdout = Join-Path $script:HiRoot 'with-stdout.ps1'
    Set-Content -LiteralPath $script:HiWithStdout -Encoding ascii -Value @("Write-Output 'HELLO-FROM-CHILD'")

    # A copy of the instrumented tail the suite's own hook functions carry. The behavioural proof
    # runs against this; the structural proof below then establishes that every shipped copy
    # carries the same three recorder calls, so the recorders' behaviour generalises. Its
    # killed-at-cap path -- the elapsed time read before the stop, then Stop-PslsChildTree and a
    # throw if the child survives (dispatch 000327) -- matches only Invoke-PluginHook's; the other
    # hook functions still give up as docs/DEV_NOTES.md lists.
    #
    # -AfterExit (dispatch 000321) is the mirror of the child that never exits: the child has ALREADY
    # exited, and its stdout has ended, when the tail starts, so WaitForExit($CapMs) returns true
    # deterministically rather than probabilistically. Without it a short cap also has to cover a cold
    # pwsh start, which takes as long as the host's load makes it. The tail itself is the same either
    # way. $hangMs only bounds a child that hangs, and reaching it throws.
    #
    # EVERY CHILD IT STARTS IS RECORDED (dispatch 000327) in $script:HiStarted, and the Describe that calls it asserts
    # after each case that none of them survives (its AfterEach). The killed-at-cap path stops the child's tree with
    # Stop-PslsChildTree (tests/Integration.Common.ps1): the bare `try { $p.Kill($true) } catch { }` it replaced
    # stopped nothing on Windows PowerShell 5.1, which has no Process.Kill(bool), so each run of this file left the
    # three never-exits.ps1 children of its killed-at-cap cases running there.
    $script:HiStarted = New-Object System.Collections.ArrayList
    function Invoke-HiHook {
        param([string]$ScriptPath, [int]$CapMs, [switch]$AfterExit)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath)
        $p = [System.Diagnostics.Process]::Start($psi)
        [void]$script:HiStarted.Add($p)
        $stdoutTask = $p.StandardOutput.ReadToEndAsync()
        $p.StandardInput.Close()
        $hangMs = 60000
        if ($AfterExit -and -not ($p.WaitForExit($hangMs) -and $stdoutTask.Wait($hangMs))) {
            try { $p.Kill() } catch { }
            $gone = $p.WaitForExit(5000)
            throw ('the child did not exit by itself, so the capped wait could not start after its exit (stopped, gone=' + $gone + '): ' + $ScriptPath)
        }
        $swHook = [System.Diagnostics.Stopwatch]::StartNew()
        if (-not $p.WaitForExit($CapMs)) {
            # The elapsed time is the wait's, read before the stop: on 5.1 the stop runs taskkill, which can take a
            # second or more, and the band below judges the wait (dispatch 000327).
            $elapsedAtCap = [int]$swHook.ElapsedMilliseconds
            $gone = Stop-PslsChildTree -Process $p
            $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $CapMs -ElapsedMs $elapsedAtCap -ScriptPath $ScriptPath
            if (-not $gone) { throw ('Invoke-HiHook: the child it killed at its ' + $CapMs + ' ms cap (pid ' + $p.Id + ') still runs after its tree was stopped: ' + $ScriptPath) }
            return ''
        }
        # THE CHILD HAS ALREADY EXITED -- this is a DRAIN of bytes already in the pipe, not a
        # wait on work, so bounding it by a constant unrelated to the caller's cap is what
        # loses them. 1500ms was that constant. On a loaded runner the drain of an exited
        # process can miss it, `stdout-read-timeout` fires, and Invoke-PluginHook returns ''
        # for output the plugin DID produce -- indistinguishable at the assertion from the
        # silent connect-fail these tests exist to catch. MEASURED, dispatch 000283: CI run
        # 34076840651 windows-pwsh, `stdout-read-timeout ... [elapsedMs=2628 capMs=25000
        # exit=0 script=lsp-client.ps1]`, with that session's own client log recording
        # `emitted 0 diagnostic(s) [status=incomplete]` 1.6s BEFORE the harness gave up.
        # Bounded by the caller's cap instead, floored at the old constant so no call site
        # gets a shorter drain than it had. It cannot hang: the process has exited, so the
        # redirected stream reaches EOF once its buffer is drained.
        [void]$stdoutTask.Wait([Math]::Max(1500, $CapMs))
        if (-not $stdoutTask.IsCompleted) {
            $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'stdout-read-timeout' -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ScriptPath
            return ''
        }
        $hookReason = 'ok'
        if ([string]::IsNullOrEmpty($stdoutTask.Result)) { $hookReason = 'exited-empty-stdout' }
        $script:PslsHookOutcome = New-PluginHookOutcome -Reason $hookReason -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ScriptPath
        return $stdoutTask.Result
    }

    # --- the killed-at-cap OBSERVATION BAND (dispatch 000173, legs 1 + 3) ----------------------
    #
    # THE DEFECT THIS REPLACES: the assertion here used to be `ElapsedMs >= CapMs`. Invoke-HiHook
    # above measures ElapsedMs with a QPC Stopwatch ($swHook) while the wait it brackets is
    # governed by the OS timer inside $p.WaitForExit($CapMs). WaitForExit promises to
    # wait AT MOST the interval, never at least it, so the QPC reading can legitimately land below
    # the cap. Reproduced on this host: the shipped assertion failed 7 of 25 runs (28%) under
    # Windows PowerShell 5.1, at elapsed values 1493-1499 ms against a 1500 ms cap.
    #
    # WHY A BAND AND NOT A BIGGER FLOOR. A cross-clock comparison is not cured by width alone --
    # it is cured by putting the bound where clock disagreement cannot reach it. Measured skew
    # (QPC elapsed minus nominal cap), n=460 across both hosts with no plugin code in the path:
    # worst NEGATIVE excursion -5.678 ms this train, -9.1 ms in dispatch 000172; worst POSITIVE
    # +26.53 ms. The edges below are therefore set two orders of magnitude outside that:
    #
    #   floor   = cap / 2  =  750 ms   ->   82x the worst observed negative skew (9.1 ms)
    #   ceiling = cap * 4  = 6000 ms   ->  170x the worst observed positive skew (26.53 ms)
    #
    # At that distance the band cannot be crossed by skew; it can only be crossed by the wait not
    # happening at all, or by it overrunning wildly. That is what makes it an observation check
    # rather than a clock comparison. The band is TWO-SIDED deliberately: the floor catches a wait
    # that was skipped, the ceiling catches one that ran far too long, and the ceiling costs
    # nothing to carry. The VERDICT itself never depends on either edge -- see the helper below.
    $script:HiKilledCapMs = 1500
    $script:HiWaitFloorMs = 750
    $script:HiWaitCeilingMs = 6000

    function script:Get-HiKilledAtCapViolations {
        # ONE definition of what a killed-at-cap record must satisfy, so the assertion and its
        # adversarial controls cannot drift apart -- a control comparing against its own copy of
        # the rules would keep passing after the rule was weakened.
        #
        # Returns a list of violation strings; EMPTY means the record is well formed.
        #
        # THE VERDICT comes from Reason. That is authoritative because Invoke-HiHook assigns
        # 'killed-at-cap' in exactly one place -- the `if (-not $p.WaitForExit($CapMs))` branch --
        # so the field IS the record of "the wait returned and the child had not exited". The
        # record's own documentation agrees: tests/Integration.Common.ps1 defines killed-at-cap as
        # "WaitForExit($CapMs) expired; the process tree was killed", saying nothing about elapsed.
        # ELAPSED is an observation from a clock the wait never consulted, and is bounded, not
        # trusted.
        param($Outcome, [int]$ExpectedCapMs, [int]$FloorMs, [int]$CeilingMs)
        if ($null -eq $Outcome) { return @('no outcome was recorded at all') }
        $v = @()
        if ([string]$Outcome.Reason -ne 'killed-at-cap') {
            $v += ('VERDICT: reason is "' + [string]$Outcome.Reason + '", not killed-at-cap')
        }
        if ([int]$Outcome.CapMs -ne $ExpectedCapMs) {
            $v += ('CAP: record names capMs=' + [int]$Outcome.CapMs + ', expected ' + $ExpectedCapMs)
        }
        if ($null -ne $Outcome.ExitCode) {
            $v += ('EXIT: a killed record carries exit code ' + [string]$Outcome.ExitCode + '; it never exited on its own')
        }
        if ([int]$Outcome.ElapsedMs -lt $FloorMs) {
            $v += ('OBSERVATION: elapsed ' + [int]$Outcome.ElapsedMs + 'ms is below the ' + $FloorMs +
                'ms floor -- the wait did not happen at all')
        }
        if ([int]$Outcome.ElapsedMs -gt $CeilingMs) {
            $v += ('OBSERVATION: elapsed ' + [int]$Outcome.ElapsedMs + 'ms is above the ' + $CeilingMs +
                'ms ceiling -- the wait overran its cap by orders of magnitude')
        }
        return $v
    }
}

AfterAll {
    if ($script:HiRoot -and (Test-Path -LiteralPath $script:HiRoot)) {
        Remove-Item -LiteralPath $script:HiRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Flake instrumentation: killed-at-cap and exited-empty-stdout are DISTINCT (000159 leg 1a step 2)' {

    AfterEach {
        # No child Invoke-HiHook started in the case may outlive it (dispatch 000327). One that still runs is named,
        # then stopped and waited for, so a failing run leaves nothing behind either. RED on Windows PowerShell 5.1
        # with the bare Kill($true) put back: the never-exits.ps1 child of each killed-at-cap case is named here.
        $alive = @($script:HiStarted | Where-Object { -not $_.HasExited })
        foreach ($c in $alive) { [void](Stop-PslsChildTree -Process $c) }
        $script:HiStarted.Clear()
        (@($alive | ForEach-Object { 'pid ' + $_.Id }) -join ', ') | Should -BeExactly '' -Because 'no child the spawner started may outlive its case'
    }

    It 'RED-PROOF: both paths still return the SAME empty string -- the ambiguity being fixed is real' {
        # This is the defect, reproduced rather than asserted about. Before this dispatch the
        # empty string was the ONLY signal either path produced, so an assertion tripping on
        # it could not distinguish a cap overrun from a silent clean exit. That is still true
        # of the RETURN VALUE (deliberately -- changing it would be a behaviour change), which
        # is exactly why the diagnosis had to move to a side channel.
        $killed = Invoke-HiHook -ScriptPath $script:HiNeverExits -CapMs 1500
        $killedOutcome = $script:PslsHookOutcome
        $empty = Invoke-HiHook -ScriptPath $script:HiEmptyStdout -CapMs 20000
        $emptyOutcome = $script:PslsHookOutcome

        $killed | Should -BeExactly ''
        $empty | Should -BeExactly ''
        $killed | Should -BeExactly $empty       # <- the ambiguity, still present in the return value

        # GREEN: the side channel separates them.
        $killedOutcome.Reason | Should -BeExactly 'killed-at-cap'
        $emptyOutcome.Reason | Should -BeExactly 'exited-empty-stdout'
        $killedOutcome.Reason | Should -Not -Be $emptyOutcome.Reason
    }

    It 'the rendered assertion messages are DISTINCT and each names its own cause' {
        [void](Invoke-HiHook -ScriptPath $script:HiNeverExits -CapMs 1500)
        $killedText = Format-PluginHookOutcome $script:PslsHookOutcome
        [void](Invoke-HiHook -ScriptPath $script:HiEmptyStdout -CapMs 20000)
        $emptyText = Format-PluginHookOutcome $script:PslsHookOutcome

        $killedText | Should -Not -Be $emptyText
        $killedText | Should -Match 'KILLED at CapMs'
        $emptyText | Should -Match 'wrote NOTHING to stdout'
        $emptyText | Should -Not -Match 'KILLED at CapMs'      # the two must not blur into each other
        $killedText | Should -Not -Match 'wrote NOTHING to stdout'
    }

    It 'the killed-at-cap record names the cap it blew -- the VERDICT is the wait, not a clock reading' {
        # RENAMED (dispatch 000173 leg 3). The old name -- "and an elapsed at least that long" --
        # asserted the unsound claim in prose, so it would have re-taught the wrong thing to the
        # next reader even after the assertion was fixed. What is actually guaranteed is that the
        # WAIT expired and the record names the cap; elapsed is an observation, bounded below.
        [void](Invoke-HiHook -ScriptPath $script:HiNeverExits -CapMs $script:HiKilledCapMs)
        $o = $script:PslsHookOutcome
        (Get-HiKilledAtCapViolations -Outcome $o -ExpectedCapMs $script:HiKilledCapMs `
                -FloorMs $script:HiWaitFloorMs -CeilingMs $script:HiWaitCeilingMs) -join '; ' |
            Should -BeExactly ''
        # The AfterEach's floor (dispatch 000327): the spawner recorded the one child it started, so the check that none
        # survives the case judges that child, not an empty list.
        @($script:HiStarted).Count | Should -Be 1 -Because 'Invoke-HiHook must record the child it started, or the AfterEach judges nothing'
    }

    # --- the three injections that prove the repaired check still guards (000173 leg 4) --------
    # Each drives the SAME Get-HiKilledAtCapViolations the assertion above drives, so a weakening
    # of the rule shows up here rather than passing silently.

    It 'INJECTION 1: a hook that returned IMMEDIATELY without waiting is REJECTED' {
        # The regression the elapsed floor exists for. A forged record carrying the right reason
        # and the right cap but no elapsed means the wait was skipped -- dropping the elapsed
        # bound entirely (a fork this train considered) would let exactly this through.
        $forged = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $script:HiKilledCapMs -ElapsedMs 0 -ScriptPath 'forged'
        $v = @(Get-HiKilledAtCapViolations -Outcome $forged -ExpectedCapMs $script:HiKilledCapMs `
                -FloorMs $script:HiWaitFloorMs -CeilingMs $script:HiWaitCeilingMs)
        $v.Count | Should -BeGreaterThan 0 -Because 'a skipped wait must not read as a killed-at-cap record'
        ($v -join '; ') | Should -Match 'the wait did not happen at all'
    }

    It 'INJECTION 2: a child that EXITS CLEANLY before the cap is NOT classified killed-at-cap' {
        # The classification boundary. A clean early exit must land on a different rung entirely,
        # and it must fail the killed-at-cap rule on the VERDICT field rather than on elapsed.
        # "Before the cap" is arranged, not hoped for (-AfterExit): the same 1500 ms cap used to start
        # with the child, so a cold pwsh start slower than that was killed at the cap and read as one.
        [void](Invoke-HiHook -ScriptPath $script:HiEmptyStdout -CapMs $script:HiKilledCapMs -AfterExit)
        $o = $script:PslsHookOutcome
        $o.Reason | Should -Not -BeExactly 'killed-at-cap'
        $o.Reason | Should -BeExactly 'exited-empty-stdout'
        $v = @(Get-HiKilledAtCapViolations -Outcome $o -ExpectedCapMs $script:HiKilledCapMs `
                -FloorMs $script:HiWaitFloorMs -CeilingMs $script:HiWaitCeilingMs)
        ($v -join '; ') | Should -Match 'VERDICT: reason is'
    }

    It 'INJECTION 3: a record whose wait OVERRAN the cap by orders of magnitude is REJECTED' {
        # The upper edge, which a one-sided floor would not carry. It costs nothing and catches a
        # wait that ran far too long -- a hang the cap was supposed to bound.
        $overrun = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $script:HiKilledCapMs `
            -ElapsedMs ($script:HiWaitCeilingMs + 1) -ScriptPath 'forged'
        $v = @(Get-HiKilledAtCapViolations -Outcome $overrun -ExpectedCapMs $script:HiKilledCapMs `
                -FloorMs $script:HiWaitFloorMs -CeilingMs $script:HiWaitCeilingMs)
        ($v -join '; ') | Should -Match 'overran its cap'
    }

    It 'INJECTION 4: a wait that was a BRIEF SLEEP rather than the cap is REJECTED' {
        # The mirror of injection 1. Injection 1 forges elapsed = 0, which any floor above zero
        # catches -- including a floor so low it asserts nothing. This one forges a SMALL BUT
        # NON-ZERO elapsed, the shape a skipped wait actually takes if someone replaces the wait
        # with a brief sleep. A floor at cap/100 would let this through while still passing
        # injection 1, so the two injections together are what pin the floor from both directions.
        $brief = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $script:HiKilledCapMs `
            -ElapsedMs ([int]($script:HiKilledCapMs / 100)) -ScriptPath 'forged'
        $v = @(Get-HiKilledAtCapViolations -Outcome $brief -ExpectedCapMs $script:HiKilledCapMs `
                -FloorMs $script:HiWaitFloorMs -CeilingMs $script:HiWaitCeilingMs)
        ($v -join '; ') | Should -Match 'the wait did not happen at all' -Because (
            'a wait of one hundredth the cap is not a wait; a floor that accepted it would be ' +
            'asserting nothing about whether the wait happened')
    }

    It 'the band is pinned from BOTH directions -- neither edge may drift' {
        # The soundness argument, committed rather than left in a comment. It bounds the floor
        # TWICE, because the floor has two opposite failure modes and guarding only one leaves the
        # other open:
        #
        #   floor too HIGH (drifting toward the cap) -> clock skew crosses it -> the ORIGINAL
        #       defect returns. Measured skew is single-digit ms over n=460, so the floor must sit
        #       at least ~50x that below the cap.
        #   floor too LOW (drifting toward zero)     -> a brief sleep clears it -> the band stops
        #       asserting that the wait happened at all, which is the whole point of keeping it.
        #       So the floor must also remain a SUBSTANTIAL FRACTION of the cap.
        #
        # A control that only pinned the first would accept a floor at cap/100 and quietly turn
        # injections 1 and 4 into no-ops.
        $worstNegativeSkewMs = 9.1     # dispatch 000172, the largest observed sub-cap excursion
        $worstPositiveSkewMs = 26.53   # dispatch 000173 leg 1, pwsh design A max

        # 1. far enough BELOW the cap that skew cannot reach it
        (($script:HiKilledCapMs - $script:HiWaitFloorMs) / $worstNegativeSkewMs) |
            Should -BeGreaterThan 50 -Because 'the floor must be far below any skew the clocks can produce'
        # 2. and still a real fraction OF the cap, so it remains a did-it-wait check
        ($script:HiWaitFloorMs / [double]$script:HiKilledCapMs) |
            Should -BeGreaterThan 0.25 -Because (
                'a floor that drifted toward zero would pass a brief-sleep injection and assert ' +
                'nothing about whether the wait happened')
        # 3. and the ceiling far enough ABOVE the cap that skew cannot reach it either
        (($script:HiWaitCeilingMs - $script:HiKilledCapMs) / $worstPositiveSkewMs) |
            Should -BeGreaterThan 50 -Because 'the ceiling must be far above any skew the clocks can produce'
        # 4. and the band must not be inverted or degenerate
        $script:HiWaitFloorMs | Should -BeLessThan $script:HiWaitCeilingMs
    }

    It 'a normal run records ok with its real exit code -- the happy rung is not vacuous' {
        $out = Invoke-HiHook -ScriptPath $script:HiWithStdout -CapMs 20000
        $out | Should -Match 'HELLO-FROM-CHILD'
        $script:PslsHookOutcome.Reason | Should -BeExactly 'ok'
        $script:PslsHookOutcome.ExitCode | Should -Be 0
        (Format-PluginHookOutcome $script:PslsHookOutcome) | Should -Match 'completed with output'
    }

    It 'exited-empty-stdout records exit 0 -- proving it is a CLEAN exit, not a kill' {
        [void](Invoke-HiHook -ScriptPath $script:HiEmptyStdout -CapMs 20000)
        $script:PslsHookOutcome.Reason | Should -BeExactly 'exited-empty-stdout'
        $script:PslsHookOutcome.ExitCode | Should -Be 0
        $script:PslsHookOutcome.ElapsedMs | Should -BeLessThan 20000
    }
}

Describe 'Flake instrumentation: EVERY process-spawning hook in the suite records its outcome (000159 leg 1a)' {

    BeforeAll {
        # Derive the covered set from the AST, not from a hand-list. The 000156 leg 3 lesson is
        # that a guard over a DERIVED set needs a vacuity assertion over the set itself -- a
        # derivation bug empties the set and every assertion then passes over nothing.
        #
        # THE CLASS IS NOT "spawns a process with a cap", IT IS "collapses distinct failures into
        # one indistinguishable return". Those are not the same set, and the difference was found
        # by measurement, not assumed: the first cut of this scan flagged Invoke-CaptureU, which
        # spawns with a cap but returns a HASHTABLE carrying ExitCode = -999 and Err = 'timeout'
        # on the cap path. It already discriminates, so instrumenting it would add nothing. The
        # defect class is the functions that answer `return ''` to more than one distinct cause.
        $script:HiTargetFile = Join-Path $PSScriptRoot 'PowerShellLsp.Integration.Tests.ps1'
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:HiTargetFile, [ref]$tokens, [ref]$errors)
        $script:HiParseErrors = @($errors)
        $funcs = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
        $script:HiSpawners = @($funcs | Where-Object { $_.Extent.Text -match '\$p\.WaitForExit\(' })
        $script:HiCollapsers = @($script:HiSpawners | Where-Object { $_.Extent.Text -match "return\s*''" })
        $script:HiExcluded = @($script:HiSpawners | Where-Object { $_.Extent.Text -notmatch "return\s*''" })

        # THE SHARED SUPPORT FILE IS IN SCOPE TOO (dispatch 000292). Invoke-PluginHook used to be
        # defined ten times in the integration file -- the only file this scan read -- and the
        # collapse moved its ONE definition into Integration.Common.ps1. Without this block the
        # guard would have silently stopped covering the most-called hook helper in the suite, and
        # it had in fact NEVER covered the shared copy, although that copy was in force for 12 of
        # the 46 calls before the collapse. Describe ownership still comes from the integration
        # file alone: a support-file function belongs to no Describe.
        $script:HiSupportFile = Join-Path $PSScriptRoot 'Integration.Common.ps1'
        $tokens = $null; $errors = $null
        $sast = [System.Management.Automation.Language.Parser]::ParseFile($script:HiSupportFile, [ref]$tokens, [ref]$errors)
        $script:HiParseErrors = @($script:HiParseErrors) + @($errors)
        $sfuncs = @($sast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
        $script:HiSupportSpawners = @($sfuncs | Where-Object { $_.Extent.Text -match '\$p\.WaitForExit\(' })
        $script:HiSupportCollapsers = @($script:HiSupportSpawners | Where-Object { $_.Extent.Text -match "return\s*''" })
        $script:HiAllCollapsers = @($script:HiCollapsers) + @($script:HiSupportCollapsers)
        $script:HiExcluded = @($script:HiExcluded) + @($script:HiSupportSpawners | Where-Object { $_.Extent.Text -notmatch "return\s*''" })

        # THE SCAN HARNESS IS IN SCOPE TOO (dispatch 000302). tests/ScanHarness.Common.ps1 holds the
        # spawner the scan-verdict and scan read-only suites run their own children through. A helper
        # does not get out from under this guard by living in a file the guard did not used to read:
        # the file is named here, its spawners join the same collapse / exclusion accounting as the
        # two files above, and the concurrent-drain It below holds them to the stricter shape their
        # header promises. No Describe ownership applies: a support-file function belongs to none.
        $script:HiScanHarnessFile = Join-Path $PSScriptRoot 'ScanHarness.Common.ps1'
        $tokens = $null; $errors = $null
        $hast = [System.Management.Automation.Language.Parser]::ParseFile($script:HiScanHarnessFile, [ref]$tokens, [ref]$errors)
        $script:HiParseErrors = @($script:HiParseErrors) + @($errors)
        $hfuncs = @($hast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
        $script:HiHarnessSpawners = @($hfuncs | Where-Object { $_.Extent.Text -match '\$p\.WaitForExit\(' })
        $script:HiAllCollapsers = @($script:HiAllCollapsers) + @($script:HiHarnessSpawners | Where-Object { $_.Extent.Text -match "return\s*''" })
        $script:HiExcluded = @($script:HiExcluded) + @($script:HiHarnessSpawners | Where-Object { $_.Extent.Text -notmatch "return\s*''" })

        function script:Get-HiConcurrentDrainViolations {
            # ONE definition of the concurrent-drain rule, so the assertion and its injection cannot
            # drift apart. Returns violation strings; EMPTY means the spawner body is well formed.
            param([string]$Name, [string]$Body)
            $v = @()
            $wait = $Body.IndexOf('$p.WaitForExit(')
            $out = $Body.IndexOf('$p.StandardOutput.ReadToEndAsync()')
            $err = $Body.IndexOf('$p.StandardError.ReadToEndAsync()')
            if ($wait -lt 0) { $v += ($Name + ' has no WaitForExit -- not a spawner this rule can judge') }
            if ($out -lt 0) { $v += ($Name + ' must drain stdout') }
            if ($err -lt 0) { $v += ($Name + ' must drain stderr') }
            if ($out -ge 0 -and $wait -ge 0 -and $out -gt $wait) { $v += ($Name + ' must start the stdout drain before it waits') }
            if ($err -ge 0 -and $wait -ge 0 -and $err -gt $wait) { $v += ($Name + ' must start the stderr drain before it waits') }
            return $v
        }
    }

    It 'the integration suite parses clean (the scan is over real code, not a broken parse)' {
        $script:HiParseErrors.Count | Should -Be 0
    }

    It 'the covered set is NON-EMPTY -- the scan actually reaches the hook functions' {
        $script:HiSpawners.Count | Should -BeGreaterThan 0
        $script:HiCollapsers.Count | Should -BeGreaterThan 0
        # Sanity floor, RE-DERIVED by dispatch 000292 rather than lowered to fit. It was 12 -- ten
        # Invoke-PluginHook copies plus Invoke-HookEnvU and Invoke-DfHook -- and the ten copies were
        # collapsed onto ONE definition in Integration.Common.ps1. What remains is that one, plus
        # Invoke-HookEnvU, Invoke-DfHook and Invoke-ThEdit in the integration file. The shared
        # definition is required BY NAME, so the floor cannot be met by the three integration-file
        # hooks while the most-called one drops out of scope unnoticed -- which is exactly what
        # happened, and what the old floor of 12 caught.
        @($script:HiSupportCollapsers | Where-Object { $_.Name -eq 'Invoke-PluginHook' }).Count | Should -Be 1
        $script:HiAllCollapsers.Count | Should -BeGreaterOrEqual 4
    }

    It 'every collapsing hook records ALL THREE outcomes -- the class is closed, not one instance' {
        $missing = New-Object System.Collections.ArrayList
        foreach ($f in $script:HiAllCollapsers) {
            $body = $f.Extent.Text
            foreach ($reason in @('killed-at-cap', 'stdout-read-timeout', 'exited-empty-stdout')) {
                if ($body -notmatch [regex]::Escape($reason)) {
                    [void]$missing.Add($f.Name + ' @line ' + $f.Extent.StartLineNumber + ' missing ' + $reason)
                }
            }
        }
        $missing.ToArray() -join '; ' | Should -BeExactly ''
    }

    It 'the EXCLUSIONS are narrow and earned: every uninstrumented spawner already discriminates' {
        # Excluding by fiat would let a genuine instance hide behind the exclusion. So name the
        # excluded set exactly and prove each member carries its own distinct cap-path signal.
        # The first two are the capture helpers, which return a hashtable rather than a bare string
        # and therefore never had the collapse: ExitCode = -999 with Err = 'timeout' on the cap path
        # is already distinguishable from a clean exit carrying a real code and empty output. The
        # third is the scan harness spawner (dispatch 000302), built to the same record shape.
        $names = @($script:HiExcluded | ForEach-Object { $_.Name } | Sort-Object -Unique)
        ($names -join ',') | Should -BeExactly 'Invoke-CaptureC,Invoke-CaptureU,Invoke-SvChildProcess'
        foreach ($f in $script:HiExcluded) {
            $f.Extent.Text | Should -Match '-999'        # distinct exit code on the cap path
            $f.Extent.Text | Should -Match "'timeout'"   # and a distinct Err string
            $f.Extent.Text | Should -Match 'return @\{'  # returns a record, never a bare string
        }
    }

    It 'the scan harness spawners drain stdout AND stderr concurrently, both reads started before the wait (dispatch 000302)' {
        # The production Invoke-ScanHook redirects stderr and never reads it; the S3b census case
        # (PowerShellLsp.ScanVerdict.Tests.ps1) measures the hold that causes. The harness that
        # measures it must not share the defect, so each of its spawners must START both reads
        # before its first WaitForExit -- a drain begun after the wait is the deadlock, not the cure.
        @($script:HiHarnessSpawners).Count | Should -BeGreaterThan 0 -Because 'the census must reach the harness spawner'
        $v = @()
        foreach ($f in $script:HiHarnessSpawners) { $v += @(Get-HiConcurrentDrainViolations -Name $f.Name -Body $f.Extent.Text) }
        ($v -join '; ') | Should -BeExactly ''
    }

    It 'the PRODUCTION scan spawner drains stdout AND stderr concurrently, both reads started before the wait (dispatch 000304)' {
        # The defect S3b measured lived in the production Invoke-ScanHook, not only in harnesses: it
        # redirected stderr and never read it. Dispatch 000304 moved every scan child onto
        # Invoke-ScanChildProcess (scripts/lib/lsp-scan-common.ps1); the same rule the harness spawners
        # meet is applied to it here, by name, so the production cure cannot quietly regress.
        $prodFile = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-scan-common.ps1'
        $tokens = $null; $errors = $null
        $past = [System.Management.Automation.Language.Parser]::ParseFile($prodFile, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        $prodSpawners = @($past.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
                Where-Object { $_.Extent.Text -match '\$p\.WaitForExit\(' })
        (@($prodSpawners | ForEach-Object { $_.Name }) -join ',') | Should -BeExactly 'Invoke-ScanChildProcess' -Because 'every scan child is spawned through the one typed spawner'
        $v = @()
        foreach ($f in $prodSpawners) { $v += @(Get-HiConcurrentDrainViolations -Name $f.Name -Body $f.Extent.Text) }
        ($v -join '; ') | Should -BeExactly ''
    }

    It 'INJECTION: a spawner that starts its stderr drain only AFTER the wait is REJECTED' {
        # The same rule the assertion above applies, fed the deadlock shape: both reads exist, so a
        # presence-only check would pass it; only the ordering catches it.
        $late = @(
            '$p = [System.Diagnostics.Process]::Start($psi)'
            '$stdoutTask = $p.StandardOutput.ReadToEndAsync()'
            'if (-not $p.WaitForExit($CapMs)) { return @{ ExitCode = -999 } }'
            '$stderrTask = $p.StandardError.ReadToEndAsync()'
        ) -join "`n"
        $v = @(Get-HiConcurrentDrainViolations -Name 'Forged-LateDrain' -Body $late)
        ($v -join '; ') | Should -Match 'must start the stderr drain before it waits'
        @(Get-HiConcurrentDrainViolations -Name 'Forged-NoStderr' -Body ($late -replace '\$stderrTask = .*', '')) -join '; ' |
            Should -Match 'must drain stderr'
    }

    It 'every Describe carrying an instrumented hook DOT-SOURCES the helper it now calls' {
        # This guard exists because its absence bit immediately. The recorder lives in
        # Integration.Common.ps1, but two Describes (000024's Invoke-HookEnvU and 000039's
        # Invoke-DfHook) never dot-sourced that file -- they only needed lsp-common.ps1 before.
        # Instrumenting them made the call a hard dependency, and those two blocks failed with
        # "New-PluginHookOutcome is not recognized" the first time they ran. A parse check cannot
        # see this: the call is only resolved at run time, in a block many suites skip locally.
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:HiTargetFile, [ref]$tokens, [ref]$errors)
        $describes = @($ast.FindAll({
                    param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Describe'
                }, $true))
        $offenders = New-Object System.Collections.ArrayList
        foreach ($f in $script:HiCollapsers) {
            $owner = $null
            foreach ($d in $describes) {
                if ($d.Extent.StartOffset -le $f.Extent.StartOffset -and $d.Extent.EndOffset -ge $f.Extent.EndOffset) {
                    if ($null -eq $owner -or $d.Extent.StartOffset -gt $owner.Extent.StartOffset) { $owner = $d }
                }
            }
            if ($null -eq $owner) { [void]$offenders.Add($f.Name + ' @line ' + $f.Extent.StartLineNumber + ' has no enclosing Describe'); continue }
            if ($owner.Extent.Text -notmatch 'Integration\.Common\.ps1') {
                [void]$offenders.Add($f.Name + ' @line ' + $f.Extent.StartLineNumber + ' in a Describe that never dot-sources Integration.Common.ps1')
            }
        }
        $offenders.ToArray() -join '; ' | Should -BeExactly ''
    }

    It 'NO hook still collapses the two paths into a bare shared return' {
        # The exact pre-fix tail. Its survival anywhere means an instance was missed.
        $src = (Get-Content -LiteralPath $script:HiTargetFile -Raw) + (Get-Content -LiteralPath $script:HiSupportFile -Raw)
        $collapsed = [regex]::Matches($src, [regex]::Escape('if ($stdoutTask.IsCompleted) { return $stdoutTask.Result } else { return '''' }'))
        $collapsed.Count | Should -Be 0
    }
}

Describe 'Flake instrumentation: isolated data-root logs reach the uploaded artifact (000159 leg 1a step 1)' {

    It 'copies logs/ and session/ out of an isolated root into the artifact tree' {
        $src = Join-Path $script:HiRoot ('src-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $dst = Join-Path $script:HiRoot ('art-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        New-Item -ItemType Directory -Force -Path (Join-Path $src 'logs') | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $src 'session') | Out-Null
        Set-Content -LiteralPath (Join-Path $src 'logs/pses-daemon.log') -Value 'daemon line' -Encoding ascii
        Set-Content -LiteralPath (Join-Path $src 'session/abc.json') -Value '{}' -Encoding ascii

        $copied = Save-IsolatedDataRootLog -DataRoot $src -Tag 'unit-tag' -ArtifactRoot $dst
        $copied | Should -Be 2
        (Test-Path -LiteralPath (Join-Path $dst 'logs/isolated/unit-tag/logs/pses-daemon.log')) | Should -BeTrue
        (Test-Path -LiteralPath (Join-Path $dst 'logs/isolated/unit-tag/session/abc.json')) | Should -BeTrue
        # and the content survives the copy (not just the path)
        (Get-Content -LiteralPath (Join-Path $dst 'logs/isolated/unit-tag/logs/pses-daemon.log') -Raw).Trim() | Should -BeExactly 'daemon line'
    }

    It 'lands INSIDE the path CI uploads (psls-test-data/logs/**), not merely somewhere' {
        # The artifact glob is psls-test-data/logs/** ; the destination must sit under logs/.
        $src = Join-Path $script:HiRoot ('src2-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $dst = Join-Path $script:HiRoot ('art2-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        New-Item -ItemType Directory -Force -Path (Join-Path $src 'logs') | Out-Null
        Set-Content -LiteralPath (Join-Path $src 'logs/x.log') -Value 'x' -Encoding ascii
        [void](Save-IsolatedDataRootLog -DataRoot $src -Tag 'globcheck' -ArtifactRoot $dst)
        $landed = @(Get-ChildItem -LiteralPath $dst -File -Recurse)
        $landed.Count | Should -Be 1
        # relative path under the artifact root must begin with 'logs' + separator
        $rel = $landed[0].FullName.Substring($dst.Length).TrimStart('\', '/')
        $rel | Should -Match '^logs[\\/]'
    }

    It 'is a no-op when no artifact root is configured (a local run needs no rescue)' {
        $src = Join-Path $script:HiRoot ('src3-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        New-Item -ItemType Directory -Force -Path (Join-Path $src 'logs') | Out-Null
        Set-Content -LiteralPath (Join-Path $src 'logs/y.log') -Value 'y' -Encoding ascii
        (Save-IsolatedDataRootLog -DataRoot $src -Tag 'noop' -ArtifactRoot '') | Should -Be 0
    }

    It 'never throws on a missing root -- instrumentation must not be able to fail a teardown' {
        $missing = Join-Path $script:HiRoot ('gone-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $dst = Join-Path $script:HiRoot ('art3-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        { Save-IsolatedDataRootLog -DataRoot $missing -Tag 'gone' -ArtifactRoot $dst } | Should -Not -Throw
        (Save-IsolatedDataRootLog -DataRoot $missing -Tag 'gone' -ArtifactRoot $dst) | Should -Be 0
    }

    It 'every isolated root the suite mints is rescued under its own tag' {
        # Derived from the suite, not hand-listed: every isolated root is minted as a temp-dir
        # path with a guid suffix. Each such root must have a rescue call.
        $src = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'PowerShellLsp.Integration.Tests.ps1') -Raw
        # Literal tags, one per root.
        foreach ($tag in @('000022-degraded', '000028-A', '000028-B', '000030-nobundle',
                '000030-dummy', '000039-dogfood')) {
            $src | Should -Match ([regex]::Escape("-Tag '" + $tag + "'"))
        }
        # The 000024 block mints four sibling roots, so its tag is COMPOSED in a loop rather than
        # written out four times. Assert the composition and each of the four names it feeds.
        # NOTE the single quotes: in a double-quoted PowerShell string $pair would EXPAND
        # (to empty), and the probe would then assert against text that never existed.
        $src | Should -Match ([regex]::Escape('-Tag (''000024-'' + $pair[1])'))
        foreach ($name in @('marquee', 'loud', 'nondestr', 'surface')) {
            $src | Should -Match ([regex]::Escape('@($script:U_Root'))
            $src | Should -Match ([regex]::Escape("'" + $name + "'"))
        }
        # Vacuity floor: the rescue is wired at least once per daemon-bearing isolated root.
        ([regex]::Matches($src, 'Save-IsolatedDataRootLog')).Count | Should -BeGreaterOrEqual 7
    }

    It 'in every AfterAll that rescues, the rescue comes BEFORE anything that discards state' {
        # Block-scoped and structural: inside each AfterAll block that carries a rescue, the FIRST
        # Save-IsolatedDataRootLog must precede the FIRST Remove-Item in that same block. Scoping
        # to the block is what makes this honest -- a file-wide line comparison would pass on
        # accidental ordering between unrelated blocks. Note the rescue must also beat the
        # session-file cleanup, not just the root teardown: several blocks discard
        # session/<sid>.json from the isolated root, and that file is half the diagnostic value.
        $tokens = $null; $errors = $null
        $target = Join-Path $PSScriptRoot 'PowerShellLsp.Integration.Tests.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($target, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        $blocks = @($ast.FindAll({
                    param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -eq 'AfterAll'
                }, $true))
        $rescuing = @($blocks | Where-Object { $_.Extent.Text -match 'Save-IsolatedDataRootLog' })
        $rescuing.Count | Should -BeGreaterOrEqual 5     # vacuity floor: the scan found real blocks

        foreach ($b in $rescuing) {
            $text = $b.Extent.Text
            $saveAt = $text.IndexOf('Save-IsolatedDataRootLog')
            $killAt = $text.IndexOf('Remove-Item')
            $saveAt | Should -BeGreaterThan -1
            if ($killAt -ge 0) {
                $saveAt | Should -BeLessThan $killAt
            }
        }
    }
}

Describe 'The harness stdout drain is bounded by the CALLER''S cap, not a constant (dispatch 000283)' {
    # Invoke-PluginHook drains the child's stdout AFTER WaitForExit has already returned, so the
    # bytes are in the pipe and the wait is a scheduling question, not a work question. It used to
    # be bounded by a hardcoded 1500ms at every definition, regardless of the CapMs the caller
    # passed -- so on a loaded runner the drain of an ALREADY-EXITED process could miss it, the
    # harness returned '', and the assertion downstream read that as the silent connect-fail it
    # exists to catch. That is a test failing for a reason that is not a defect, and it cost this
    # dispatch two red CI legs before the harness's own outcome log named it.
    #
    # This guard is a SOURCE census, and it is here rather than in the integration suite on
    # purpose: the defect is that a constant was copied to thirteen places, so the guard has to
    # see all thirteen at once. Both directions are asserted -- the constant is gone AND the
    # cap-derived form is present in the expected number -- because "no matches" alone would pass
    # just as happily if someone deleted the drain entirely.
    BeforeAll {
        $script:HdRoot = $PSScriptRoot
        # THIS FILE IS EXCLUDED FROM ITS OWN CENSUS. It has to SPELL the needles it looks
        # for, so scanning itself counts the guard as a fourteenth drain site and as a
        # would-be offender. A census that matches its own text measures the wrong thing,
        # and the miscount is silent because both needles look exactly like real ones.
        $script:HdSelf = [System.IO.Path]::GetFileName($PSCommandPath)
        # Every top-level tests/*.ps1, not only *.Tests.ps1 (dispatch 000292): the ONE
        # Invoke-PluginHook drain now lives in the support file Integration.Common.ps1, which a
        # *.Tests.ps1 filter never read -- so the census would have silently stopped seeing the
        # most-called drain in the suite the day the ten copies were collapsed onto it.
        $script:HdFiles = @(Get-ChildItem -LiteralPath $script:HdRoot -Filter '*.ps1' -File |
            Where-Object { $_.Name -ne $script:HdSelf })
    }

    It 'no test file bounds the drain by a bare constant any more' {
        @($script:HdFiles).Count | Should -BeGreaterThan 20 -Because 'the census must actually have files to read'
        $script:HdFiles.Name | Should -Not -Contain $script:HdSelf -Because 'the census must not read itself'
        $offenders = @()
        foreach ($f in $script:HdFiles) {
            $src = [System.IO.File]::ReadAllText($f.FullName)
            if ($src -match '\$stdoutTask\.Wait\(\s*\d+\s*\)') { $offenders += $f.Name }
        }
        $offenders.Count | Should -Be 0 -Because ("these still bound the drain by a constant: " + ($offenders -join ', '))
    }

    It 'EVERY drain site is cap-bounded -- the bounded count equals the total count' {
        # Compared against the TOTAL number of drains, not against a literal and not against
        # a count of helper definitions. Two of the thirteen drains sit in helpers that are
        # not named Invoke-PluginHook, so keying the expectation to that name reported a
        # shortfall that was really a naming assumption -- the check would have been claiming
        # a defect that did not exist. The property that actually matters is simply that no
        # drain is left unbounded, and this states exactly that, with a floor on both sides so
        # it cannot be satisfied by a census that found nothing.
        $bounded = 0
        $total = 0
        foreach ($f in $script:HdFiles) {
            $src = [System.IO.File]::ReadAllText($f.FullName)
            $bounded += @([regex]::Matches($src, [regex]::Escape('$stdoutTask.Wait([Math]::Max(1500, $CapMs))'))).Count
            $total += @([regex]::Matches($src, [regex]::Escape('$stdoutTask.Wait('))).Count
        }
        # The floor was 10, pinned to thirteen drains, ten of them the Invoke-PluginHook copies that
        # dispatch 000292 collapsed. It is RE-DERIVED, not merely lowered: three drains remain -- the
        # shared Invoke-PluginHook, Invoke-HookEnvU and Invoke-DfHook -- and the census now reads the
        # support file that holds the first of them, which it had never read before.
        $total | Should -BeGreaterOrEqual 3 -Because 'a floor, so this cannot pass by finding nothing'
        $bounded | Should -BeGreaterOrEqual 3 -Because 'the same floor on the other side of the comparison'
        $bounded | Should -Be $total -Because 'a drain that is not cap-bounded is the defect this guards'
    }
}

Describe 'Flake instrumentation: four of the suite''s spawners stop a child they gave up on, its own child included, on every host (dispatch 000327)' {
    # Item D of dispatch 000327, for the four spawners its charter names -- docs/DEV_NOTES.md names the others that still
    # give up with the bare tree kill. Invoke-HiHook (this file), Invoke-PluginHook (Integration.Common.ps1), Invoke-CaptureU
    # and Invoke-CaptureC (PowerShellLsp.Integration.Tests.ps1) stopped a child they gave up on at their cap with
    # `try { $p.Kill($true) } catch { }`, which stops nothing on Windows PowerShell 5.1: .NET Framework has no
    # Process.Kill(bool), and the catch hid the MethodException. Each now stops it with Stop-PslsChildTree
    # (Integration.Common.ps1) -- the fallback of ScanHarness.Common.ps1's Stop-SvProcessTree, then a wait -- and refuses
    # to go on with the child still running. Here: the helper stops a child AND that child's own child on this host, and
    # the four call it and keep no bare tree kill. Where they run, the cases themselves are held to account: the
    # AfterEach above (Invoke-HiHook) and PowerShellLsp.InvokePluginHook.Tests.ps1 (Invoke-PluginHook). Invoke-CaptureU
    # and Invoke-CaptureC give up only after 60 s, which no case pays for; the census holds them to the same call.
    BeforeAll {
        # A child that starts its own child and never exits; the grandchild records its pid, written whole, and never
        # exits either.
        $script:HtLeaf = Join-Path $script:HiRoot 'tree-leaf.ps1'
        Set-Content -LiteralPath $script:HtLeaf -Encoding ascii -Value @(
            'param([string]$PidFile)'
            '[System.IO.File]::WriteAllText($PidFile + ''.part'', [string]$PID)'
            'Move-Item -LiteralPath ($PidFile + ''.part'') -Destination $PidFile -Force'
            '$ev = New-Object System.Threading.ManualResetEventSlim($false)'
            '[void]$ev.Wait()'
        )
        $script:HtParent = Join-Path $script:HiRoot 'tree-parent.ps1'
        Set-Content -LiteralPath $script:HtParent -Encoding ascii -Value @(
            'param([string]$Leaf, [string]$PidFile)'
            '$psi = New-Object System.Diagnostics.ProcessStartInfo'
            '$psi.FileName = (Get-Process -Id $PID).Path'
            '$psi.UseShellExecute = $false'
            '$psi.CreateNoWindow = $true'
            '$psi.Arguments = ''-NoLogo -NoProfile -ExecutionPolicy Bypass -File "'' + $Leaf + ''" -PidFile "'' + $PidFile + ''"'''
            '[void][System.Diagnostics.Process]::Start($psi)'
            '$ev = New-Object System.Threading.ManualResetEventSlim($false)'
            '[void]$ev.Wait()'
        )

        # The four spawners, each parsed from the file that defines it.
        $script:HtSpawnerFiles = [ordered]@{
            'Invoke-HiHook'     = (Join-Path $PSScriptRoot 'PowerShellLsp.HookInstrumentation.Tests.ps1')
            'Invoke-PluginHook' = (Join-Path $PSScriptRoot 'Integration.Common.ps1')
            'Invoke-CaptureU'   = (Join-Path $PSScriptRoot 'PowerShellLsp.Integration.Tests.ps1')
            'Invoke-CaptureC'   = (Join-Path $PSScriptRoot 'PowerShellLsp.Integration.Tests.ps1')
        }
        function script:Get-HtFunctionAst {
            # Every definition of $Name in $Path (or in -Text), by the parser.
            param([string]$Name, [string]$Path, [string]$Text)
            $tokens = $null; $errors = $null
            if ($Text) { $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors) }
            else { $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors) }
            return @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true))
        }
        function script:Get-HtStopViolations {
            # ONE definition of the rule, so the census and its injection cannot drift apart. EMPTY means the spawner stops
            # a child it gives up on with Stop-PslsChildTree and keeps no bare Kill($true). Read from the AST, so a
            # comment that names the old call is not counted.
            param([string]$Name, $FunctionAst)
            $v = @()
            $bare = @($FunctionAst.FindAll({
                        param($n)
                        $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and [string]$n.Member -eq 'Kill' -and
                        $null -ne $n.Arguments -and $n.Arguments.Count -eq 1 -and $n.Arguments[0].Extent.Text -eq '$true'
                    }, $true))
            if ($bare.Count -gt 0) { $v += ($Name + ' still stops a child with a bare Kill($true) (' + $bare.Count + ' call(s))') }
            $calls = @($FunctionAst.FindAll({
                        param($n)
                        $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Stop-PslsChildTree'
                    }, $true))
            if ($calls.Count -eq 0) { $v += ($Name + ' never calls Stop-PslsChildTree') }
            return $v
        }
    }

    It 'Stop-PslsChildTree stops a child that never exits AND the child''s own child, and says the child is gone' {
        $pidFile = Join-Path $script:HiRoot ('tree-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.pid')
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:HtParent, '-Leaf', $script:HtLeaf, '-PidFile', $pidFile)
        $p = [System.Diagnostics.Process]::Start($psi)
        $leaf = $null
        try {
            # Held on the fact, not on time: the grandchild runs and has recorded its pid.
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-Path -LiteralPath $pidFile) -and -not $p.HasExited -and $sw.ElapsedMilliseconds -lt 60000) { [void]$p.WaitForExit(20) }
            Test-Path -LiteralPath $pidFile | Should -BeTrue -Because 'the grandchild must run before the stop, or the stop shows nothing'
            $leaf = Get-Process -Id ([int]([System.IO.File]::ReadAllText($pidFile).Trim()))
            $null = $leaf.Handle   # held from here on, so a reused pid cannot stand in for it
            $p.HasExited | Should -BeFalse -Because 'the child must still run when it is stopped'
            (Stop-PslsChildTree -Process $p) | Should -BeTrue -Because 'the helper must report the child gone'
            $p.HasExited | Should -BeTrue
            $leaf.WaitForExit(15000) | Should -BeTrue -Because ('the child''s own child (pid ' + $leaf.Id + ') must be stopped with it')
        } finally {
            foreach ($x in @($leaf, $p)) { if ($null -ne $x) { try { if (-not $x.HasExited) { $x.Kill() } } catch { } } }
        }
    }

    It 'Invoke-HiHook, Invoke-PluginHook, Invoke-CaptureU and Invoke-CaptureC each stop a child they give up on with Stop-PslsChildTree, and none keeps the bare Kill($true)' {
        $v = @()
        foreach ($name in @($script:HtSpawnerFiles.Keys)) {
            $defs = @(Get-HtFunctionAst -Name $name -Path $script:HtSpawnerFiles[$name])
            $defs.Count | Should -Be 1 -Because ($name + ' must be found exactly once where it lives, or this census judges nothing')
            $v += @(Get-HtStopViolations -Name $name -FunctionAst $defs[0])
        }
        ($v -join '; ') | Should -BeExactly ''
    }

    It 'INJECTION: a spawner that stops its child with the bare Kill($true) is reported, and one that calls the helper is not' {
        $bare = 'function Forged-Bare { $p = $null; if (-not $p.WaitForExit(1)) { try { $p.Kill($true) } catch { }; return '''' } }'
        $good = 'function Forged-Good { $p = $null; if (-not $p.WaitForExit(1)) { $gone = Stop-PslsChildTree -Process $p; return '''' } }'
        $vb = @(Get-HtStopViolations -Name 'Forged-Bare' -FunctionAst @(Get-HtFunctionAst -Name 'Forged-Bare' -Text $bare)[0])
        ($vb -join '; ') | Should -Match 'bare Kill\(\$true\)'
        ($vb -join '; ') | Should -Match 'never calls Stop-PslsChildTree'
        @(Get-HtStopViolations -Name 'Forged-Good' -FunctionAst @(Get-HtFunctionAst -Name 'Forged-Good' -Text $good)[0]).Count | Should -Be 0
    }
}
