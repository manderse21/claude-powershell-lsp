#Requires -Version 5.1

# Integration.Common.ps1 -- shared test-support helpers for the daemon integration
# suite (PowerShellLsp.Integration.Tests.ps1). NOT a *.Tests.ps1 file, so Pester
# discovery (Run.Path = tests/, default *.Tests.ps1 glob) never collects it as a
# test. Dot-sourced from the relevant BeforeAll blocks AFTER scripts/lib/lsp-common.ps1
# (it uses Get-Prop), mirroring the corpus/Corpus.Common.ps1 and bench/Benchmark.Common.ps1
# support-file pattern.
#
# ASCII-only (PS 5.1 reads a UTF-8-without-BOM file through the Windows-1252 codepage;
# keep to bytes 0x00-0x7F -- "--" not an em-dash, straight quotes only).
#
# Author: Mike Andersen / powershell-lsp plugin.

function Wait-DaemonPipeReady {
    # Deterministic readiness wait for the pipe-first daemon (dispatch 000050).
    #
    # WHY: the daemon writes its session-file state ('starting' / 'unavailable' /
    # 'ready') BEFORE its serve loop first reaches WaitForConnectionAsync -- the
    # 'starting' write happens right after the pipe is created, ahead of the loop
    # (pses-daemon.ps1). So "the session file shows state X" does NOT prove the daemon
    # is yet ACCEPTING + ANSWERING requests over the named pipe. A test that fires its
    # first request off the session-file signal alone can race the serve-loop entry on
    # a loaded runner: the client's bounded connect/read returns $null, which sends it
    # down the 000030 auto-relaunch + retry path whose wall-time can exceed
    # Invoke-PluginHook's CapMs -- the client is then killed and the harness returns ''
    # (the intermittent empty result the 000028 sub-case A test red on). That is exactly
    # the wall-clock proxy the 000028 design said to avoid: assert over the pipe / a real
    # readiness signal, never a fixed sleep (the 000026 lesson).
    #
    # SIGNAL: a 'ping' round-trip over the pipe. The serve loop answers 'ping' the
    # instant it is running, in EVERY state (initializing, unavailable, ready), and the
    # ping handler is side-effect-free w.r.t. analysis/init state -- so a ready ping
    # proves "the daemon will answer the request the test is about to send" without
    # perturbing what that request observes. Poll with a generous bound; return $true the
    # instant the pipe answers, $false on timeout (a genuinely not-serving daemon -- a
    # real failure the caller surfaces, never a silent skip).
    #
    # Requires Get-Prop (scripts/lib/lsp-common.ps1), dot-sourced by every caller.
    param(
        [Parameter(Mandatory = $true)][string]$SessionId,
        [int]$TimeoutMs = 20000,
        [int]$ConnectMs = 1000
    )
    $pipeName = Get-DaemonPipeName -SessionId $SessionId
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        $client = $null
        try {
            $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
                [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
            $remaining = [Math]::Max(1, $TimeoutMs - [int]$sw.ElapsedMilliseconds)
            $client.Connect([Math]::Min($ConnectMs, $remaining))
            $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
            $writer.NewLine = "`n"; $writer.AutoFlush = $true
            $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 4096, $true)
            $writer.WriteLine((@{ action = 'ping' } | ConvertTo-Json -Compress)); $writer.Flush()
            $remaining = [Math]::Max(1, $TimeoutMs - [int]$sw.ElapsedMilliseconds)
            $readTask = $reader.ReadLineAsync()
            if ($readTask.Wait([Math]::Min(2000, $remaining))) {
                $line = $readTask.Result
                if (-not [string]::IsNullOrWhiteSpace($line)) {
                    $obj = $null
                    try { $obj = $line | ConvertFrom-Json } catch { $obj = $null }
                    if ($null -ne $obj -and [string](Get-Prop $obj 'action') -eq 'ping' -and [bool](Get-Prop $obj 'ok')) {
                        return $true
                    }
                }
            }
        } catch {
            # Not serving yet (no pipe instance / connect refused / busy / read timed
            # out) -- swallow and retry within the bound. A persistently-unreachable
            # daemon falls through to the $false return below.
        } finally {
            if ($null -ne $client) { try { $client.Dispose() } catch { } }
        }
        Start-Sleep -Milliseconds 150
    }
    return $false
}

function Wait-DaemonRequestReady {
    # Stronger serve-readiness wait (dispatch 000051) -- EXTENDS Wait-DaemonPipeReady, does not
    # replace it. A 'ping' proves the serve loop answers a TRIVIAL round-trip, but NOT that it will
    # service the heavier 'diagnostics' request the test's It actually fires within the client's bound.
    # Right after a ping the daemon can still be contending with its cooperative PSES init pump (and,
    # in the full suite, a concurrent warm-PSES bring-up on a loaded runner), so the FIRST real
    # diagnostics request can race serve-loop entry: the client's bounded connect/read returns $null,
    # which routes into the 000030 auto-relaunch + retry path, whose accumulated wall-time (each retry
    # gets a FRESH per-call read budget) can exceed Invoke-PluginHook's CapMs -- the client is killed
    # and the harness returns '' (empty $out). That is the residual 1-in-8 windows-pwsh flake the ping
    # gate NARROWED but did not CLOSE (dispatch 000050: 5x local + PR + one post-merge run green, then
    # red 1-in-8 on the same test). Ping is a different, lighter, earlier round-trip than the request
    # the It depends on, so a green ping does not prove the It's request will be serviced promptly.
    #
    # CURE: wait until a genuine 'diagnostics' round-trip -- the SAME action the It sends -- has
    # demonstrably COMPLETED over the pipe. In the not-ready states these siblings assert
    # (initializing -> 'incomplete', unavailable -> 'unavailable'), the daemon's serve response is
    # STABLE: once it services one real diagnostics request it services every subsequent one
    # identically fast, so by the time the It fires, the CapMs-bounded relaunch+retry path is never
    # the thing under timing pressure in the assertion. This closes the window (assert over the SAME
    # signal the It depends on) rather than widening a tolerance -- the 000026/000028 design rule.
    #
    # SIGNAL: stage 1 is the 000050 ping gate (kept load-bearing -- the serve loop is running and
    # answering); stage 2 is a real 'diagnostics' request for a UNIQUE throwaway probe file in the
    # data root. The daemon answers with a well-formed { action = 'diagnostics' } in every served
    # state. The probe uses its OWN file (never the It's fixture), so it cannot warm the content-hash
    # cache or open a doc the It observes; in the not-ready states the daemon's serve gate returns
    # before any didOpen, so the probe is side-effect-free w.r.t. analysis state, exactly like ping.
    # It talks to the pipe DIRECTLY (never via lsp-client.ps1), so it NEVER spawns a relaunch or writes
    # a cooldown stamp -- which would pollute the 030-permanent no-stamp / pid-unchanged assertions.
    # Bounded; $true on the first well-formed diagnostics response, $false on timeout (a daemon that
    # never serviced a real request is a genuine failure the caller surfaces loudly, never a silent skip).
    #
    # Requires Get-Prop (scripts/lib/lsp-common.ps1), dot-sourced by every caller.
    param(
        [Parameter(Mandatory = $true)][string]$SessionId,
        [Parameter(Mandatory = $true)][string]$DataRoot,
        [int]$TimeoutMs = 20000,
        [int]$ConnectMs = 1000
    )
    # Stage 1: keep the 000050 ping gate intact (serve loop running + answering at all).
    if (-not (Wait-DaemonPipeReady -SessionId $SessionId -TimeoutMs $TimeoutMs -ConnectMs $ConnectMs)) { return $false }

    # Stage 2: a real diagnostics round-trip. The probe file must EXIST so the request traverses the
    # same file-check -> serve-gate path the It's existing fixture does. Unique per session; cleaned up.
    $pipeName = Get-DaemonPipeName -SessionId $SessionId
    $probeFile = Join-Path $DataRoot ('reqready-' + $SessionId + '.ps1')
    try { Set-Content -LiteralPath $probeFile -Value "function Get-ReqReady { 1 }`n" -Encoding ascii -Force } catch { }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
            $client = $null
            try {
                $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
                    [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
                $remaining = [Math]::Max(1, $TimeoutMs - [int]$sw.ElapsedMilliseconds)
                $client.Connect([Math]::Min($ConnectMs, $remaining))
                $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
                $writer.NewLine = "`n"; $writer.AutoFlush = $true
                $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 4096, $true)
                $writer.WriteLine((@{ action = 'diagnostics'; file = $probeFile; cwd = $DataRoot } | ConvertTo-Json -Compress)); $writer.Flush()
                $remaining = [Math]::Max(1, $TimeoutMs - [int]$sw.ElapsedMilliseconds)
                $readTask = $reader.ReadLineAsync()
                if ($readTask.Wait([Math]::Min(5000, $remaining))) {
                    $line = $readTask.Result
                    if (-not [string]::IsNullOrWhiteSpace($line)) {
                        $obj = $null
                        try { $obj = $line | ConvertFrom-Json } catch { $obj = $null }
                        # A well-formed diagnostics response (any served state) proves the daemon
                        # serviced the heavier request the It is about to send -- the readiness signal.
                        if ($null -ne $obj -and [string](Get-Prop $obj 'action') -eq 'diagnostics') {
                            return $true
                        }
                    }
                }
            } catch {
                # Not servicing the diagnostics request yet (connect refused / busy / read timed out)
                # -- swallow and retry within the bound. A persistently-unserving daemon falls through
                # to the $false return below.
            } finally {
                if ($null -ne $client) { try { $client.Dispose() } catch { } }
            }
            Start-Sleep -Milliseconds 150
        }
        return $false
    } finally {
        try { if (Test-Path -LiteralPath $probeFile) { Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue } } catch { }
    }
}

function Wait-DaemonDiagReady {
    # PROGRESS-AWARE It-time serve-readiness gate (dispatch 000236). The ONE implementation
    # behind Wait-RulesetDiagReady, Wait-HonorDiagReady and Wait-FmtWarm, which were three
    # byte-identical copies of a FIXED 90000 ms wall-clock ceiling and drifted apart the moment
    # any one of them was repaired. It keeps the 000051/000078 rule intact -- the caller supplies
    # its OWN $GetDiag closure, so each scenario still gates on the real request its assertion
    # fires, for its own file and cwd, and no shared probe can lock the wrong settings resolution.
    # Only the BUDGET MODEL changes.
    #
    # WHY the fixed ceiling was wrong (000236 leg 1/2, re-derived from the failing CI job logs):
    # the gate polls a warm, serving daemon whose every reply is the 000022 'incomplete' banner --
    # 278 bytes of "analysis did not complete", byte-identical on every poll. The daemon is alive,
    # PSES is attached, and the settings ARE resolved ('PSSA settings: honoring ...\base.psd1'
    # appears 1.2 s after PSES init); PSES is simply CPU-starved by the other daemons the suite
    # runs concurrently, and cannot produce the first publish for many tens of seconds. Observed
    # first-request -> settled on Windows CI: 8.4 s / 77.1 s / 125.6 s / 174.9 s. The 90 s ceiling
    # sat INSIDE that spread, so equivalent content went red, green, red, green across four runs.
    #
    # WHY polling harder is not the answer: pses-daemon.ps1 CLEARS the prior publish for the uri
    # and re-sends a versioned didChange on EVERY request, so each poll discards the analysis it
    # was waiting for and re-queues the work -- the failing run's daemon emitted nine publishes in
    # a 36 ms burst, one per poll. Each poll also spawns a fresh pwsh that competes with the very
    # PSES it is waiting on (one spawn took 24.8 s under that contention). So this gate BACKS OFF
    # instead of hammering: the sleep grows 1.5x per poll to $MaxPollSleepMs.
    #
    # THE BUDGET MODEL. Three observable outcomes per poll, where the old gate saw only two:
    #   READY  -- the response matches $ReadyPattern. Return it (unchanged).
    #   LIVE   -- a NON-EMPTY response that does not match. This is the progress signal: it proves
    #             the pipe is up, PSES is attached, the settings resolved, and an analysis is
    #             queued. A dead or never-started daemon cannot produce it.
    #   DARK   -- an empty/whitespace response (client killed at its process cap, or unreachable).
    #             When -SessionId is supplied this is corroborated by a cheap DIRECT-PIPE ping
    #             (no pwsh spawn), because a client killed at its cap returns '' while the daemon
    #             is perfectly healthy -- exactly what happened on poll 7 of the red run.
    # The deadline starts at $TimeoutMs and is extended to (last LIVE observation +
    # $ProgressGraceMs) -- extended ONLY by observed liveness, never by the clock -- and is then
    # clamped to $HardCapMs, which is never exceeded for any reason. A daemon that is merely noisy
    # rather than progressing therefore still dies at $HardCapMs.
    #
    # DEAD-DAEMON PROTECTION IS STRICTLY BETTER, NOT WORSE. A larger constant would buy silence:
    # a genuinely dead daemon would take twice as long to say so. Here liveness is what buys time,
    # so a daemon that never answers trips $DarkPollsToFail consecutive dark polls and fails in
    # SECONDS instead of burning the full ceiling, and a PERMANENT PSES start failure
    # ('unavailable') short-circuits immediately instead of timing out with a misleading message.
    #
    # BOUND DERIVATION (000236 acceptance D -- derived from observation, not picked):
    #   $HardCapMs 240000       = 174.9 s worst observed settle (run 31747644193, windows-pwsh)
    #                             + 25 s for one full process-cap-killed poll (observed once)
    #                             + ~20% margin for a runner worse than any yet seen.
    #   $ProgressGraceMs 45000  = ~1.8x the worst observed gap between consecutive LIVE responses
    #                             (25 s, the killed-at-cap poll), so a live daemon is never cut off
    #                             mid-progress; kept well above $MaxPollSleepMs by construction.
    #   $TimeoutMs 90000        = the historical budget, UNCHANGED, so the fast common case
    #                             (settled in 8.4 s) behaves exactly as before.
    #
    # Returns the diagnostics text; THROWS a bounded, classified message on failure -- never a bare
    # $null/'' for an assertion to trip on (the 000078 contract).
    #
    # Requires Get-Prop (scripts/lib/lsp-common.ps1), dot-sourced by every caller.
    param(
        [Parameter(Mandatory = $true)][scriptblock]$GetDiag,
        [Parameter(Mandatory = $true)][string]$ReadyPattern,
        [string]$Scenario = 'daemon',
        [string]$Kind = 'daemon',
        [int]$TimeoutMs = 90000,
        [int]$HardCapMs = 240000,
        [int]$ProgressGraceMs = 45000,
        [int]$DarkPollsToFail = 3,
        [int]$PollSleepMs = 500,
        [int]$MaxPollSleepMs = 4000,
        [string]$SessionId = ''
    )
    # A caller-supplied budget larger than the cap would make the cap the (silent) real budget;
    # raise the cap instead so $TimeoutMs is always honored and the cap is only ever an EXTENSION
    # ceiling. Keeps the adversarial short-budget callers exact.
    if ($HardCapMs -lt $TimeoutMs) { $HardCapMs = $TimeoutMs }
    # INVARIANT: the backoff must stay well inside the grace window, or the gate could expire
    # BETWEEN two polls of a daemon that is still perfectly live -- reintroducing the very
    # false-red this dispatch removes. Self-enforcing so no caller can misconfigure it.
    if ($MaxPollSleepMs -ge $ProgressGraceMs) { $MaxPollSleepMs = [Math]::Max(50, [int]($ProgressGraceMs / 3)) }
    if ($PollSleepMs -gt $MaxPollSleepMs) { $PollSleepMs = $MaxPollSleepMs }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastLen = -1
    $polls = 0
    $liveCount = 0
    $darkCount = 0
    $consecutiveDark = 0
    $lastLiveMs = -1          # -1 = liveness NEVER observed, so no grace has been earned yet
    $sleepMs = $PollSleepMs
    $deadline = $TimeoutMs
    $reason = 'budget exhausted before the daemon returned a matching analysis'

    while ($true) {
        # Deadline recomputed each pass: the base budget, extended ONLY from an actual LIVE
        # observation, then clamped by the absolute cap. With $lastLiveMs -lt 0 (nothing ever
        # answered) the grace is never applied, so a short caller budget stays short.
        $deadline = $TimeoutMs
        if ($lastLiveMs -ge 0) { $deadline = [Math]::Max($deadline, $lastLiveMs + $ProgressGraceMs) }
        if ($deadline -gt $HardCapMs) { $deadline = $HardCapMs }
        if ([int]$sw.ElapsedMilliseconds -ge $deadline) {
            if ($deadline -ge $HardCapMs -and $liveCount -gt 0) {
                $reason = 'HARD CAP reached: the daemon stayed live but never returned a matching analysis'
            } elseif ($liveCount -gt 0) {
                $reason = 'budget exhausted: the daemon was live but progress stopped'
            }
            break
        }

        $polls++
        $out = & $GetDiag
        $text = [string]$out
        if (-not [string]::IsNullOrWhiteSpace($text) -and ($text -match $ReadyPattern)) { return $out }
        $lastLen = $text.Length

        $isLive = -not [string]::IsNullOrWhiteSpace($text)
        if (-not $isLive -and -not [string]::IsNullOrWhiteSpace($SessionId)) {
            # Corroborate darkness over the pipe DIRECTLY (no pwsh spawn, side-effect-free): an
            # empty client return is 'the CLIENT gave up', which is not the same as 'the DAEMON is
            # gone'. Only a failed ping too makes it genuinely dark.
            if (Wait-DaemonPipeReady -SessionId $SessionId -TimeoutMs 1500 -ConnectMs 500) { $isLive = $true }
        }

        if ($isLive) {
            # PERMANENT failure short-circuit: 'unavailable' means PSES could not start AT ALL and
            # will not for this session, so waiting out the budget can only produce a slower, less
            # informative failure (dispatch 000024 wording is the stable marker).
            if ($text -match 'PowerShell editor services could not start') {
                $reason = 'daemon reported PSES UNAVAILABLE (permanent start failure, not a timing condition)'
                break
            }
            $liveCount++
            $consecutiveDark = 0
            $lastLiveMs = [int]$sw.ElapsedMilliseconds
        } else {
            $darkCount++
            $consecutiveDark++
            if ($consecutiveDark -ge $DarkPollsToFail) {
                $reason = ('daemon DARK: ' + $consecutiveDark +
                    ' consecutive empty responses with no pipe ping -- failing fast rather than waiting out the budget')
                break
            }
        }

        Start-Sleep -Milliseconds $sleepMs
        # Back off: each extra poll discards a publish and steals CPU from PSES (see above).
        $sleepMs = [Math]::Min($MaxPollSleepMs, [int]($sleepMs * 1.5))
    }

    throw ($Kind + " daemon '" + $Scenario + "' did not return analysis within " + $deadline + 'ms (' + $reason +
        '); polls=' + $polls + ' live=' + $liveCount + ' dark=' + $darkCount +
        ' elapsed=' + [int]$sw.ElapsedMilliseconds + 'ms budget=' + $TimeoutMs + 'ms cap=' + $HardCapMs +
        'ms; last response length=' + $lastLen)
}

# ===========================================================================
# Process-leak reap (dispatch 000078)
# ===========================================================================
# WHY: the integration daemon fixtures that launch DETACHED via session-start.ps1
# (Start-PsesDaemonDetached -- no OS Process handle ever returned to the test) reap
# their daemon ONLY by reading the session file's recorded pid AFTER a bounded
# readiness wait, behind a `if ($null -ne $info)` guard. Under process-leak
# contention (the dispatch 000078 evidence: 7 leaked PSES/daemon processes from
# prior runs slowed a verify to ~2x and fast-failed the 000018 GREEN test), the
# daemon's warm-start exceeds that bounded wait, the wait returns $null, the guard
# SKIPS, and the daemon -- which comes up moments later -- is never reaped. Each
# leaked daemon then contends the next run, a vicious cycle. (The raw-launch
# fixtures that hold a [Diagnostics.Process] and call $p.Kill($true) on the tree are
# already leak-safe; so is the benchmark, which routes teardown through the
# production session-end.ps1 hook. Only the detached session-start fixtures leak.)
#
# CURE: reap the daemon by reading the session file FRESH at teardown (so it works
# even when the test's readiness wait timed out and never captured $info -- the leak
# vector), keyed on the suite's OWN recorded session id, and VERIFY-BEFORE-KILL.
# This mirrors the production reap discipline EXACTLY (session-start.ps1 Invoke-Reap
# / session-end.ps1 Test-IsOurDaemon + Stop-OrphanPses): never a broad pwsh match,
# never a name-only kill -- the host is multi-tenant (a co-developer's editor host,
# the operator's interactive shell, other pwsh work must all survive). The signature
# here is even TIGHTER than production's: the daemon's command line must reference
# BOTH pses-daemon.ps1 AND the suite's own -SessionId <sid> (guid-unique, suite-owned),
# which is immune to PID reuse and can never match a co-tenant process.
#
# Requires Get-ProcessCommandLine (scripts/lib/lsp-common.ps1), dot-sourced by every caller.

function Test-IsOurIntegrationDaemon {
    # Verify-before-kill predicate for a recorded daemon pid: a PowerShell host whose
    # command line references pses-daemon.ps1 AND carries this suite's own -SessionId
    # <sid>. The sid is guid-unique and suite-owned, so a match is unambiguously OUR
    # daemon -- never a co-tenant editor host / operator shell, and immune to PID reuse
    # (a reused pid would carry a different command line). Returns $false on any doubt.
    param([Parameter(Mandatory = $true)][int]$ProcessIdValue, [Parameter(Mandatory = $true)][string]$SessionId)
    try {
        $proc = Get-Process -Id $ProcessIdValue -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return $false }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return $false }
        $cl = Get-ProcessCommandLine $ProcessIdValue
        if ([string]::IsNullOrWhiteSpace($cl)) { return $false }
        return (($cl -match 'pses-daemon\.ps1') -and ($cl -match ('-SessionId\s+' + [regex]::Escape($SessionId) + '(\s|"|$)')))
    } catch { return $false }
}

function Test-IsOurIntegrationPses {
    # Verify-before-kill predicate for a recorded PSES child pid (mirrors the
    # production session-end.ps1 Stop-OrphanPses check). The pid is read from OUR
    # session file (written by OUR daemon for OUR sid), so it is our PSES; the
    # command-line check that it is a Start-EditorServices.ps1 host guards PID reuse.
    # PSES's command line does not carry the sid (it is launched by the daemon), so
    # the daemon-side sid match above is what scopes the pair to us.
    param([Parameter(Mandatory = $true)][int]$ProcessIdValue)
    try {
        $proc = Get-Process -Id $ProcessIdValue -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return $false }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return $false }
        return ((Get-ProcessCommandLine $ProcessIdValue) -match 'Start-EditorServices\.ps1')
    } catch { return $false }
}

function Stop-IntegrationDaemon {
    # Robust, info-INDEPENDENT teardown of ONE detached daemon the suite spawned,
    # keyed on the suite's OWN recorded session id. Reads <DataRoot>/session/<sid>.json
    # FRESH (the daemon writes its pid there at 'starting', before serve-loop entry, so
    # the pid is resolvable even when the test's readiness wait timed out -- the dispatch
    # 000078 leak vector that the old `if ($null -ne $info)` reap missed), resolves the
    # daemon pid + the PSES child pid, and kills ONLY processes that VERIFY as ours
    # (Test-IsOurIntegrationDaemon / Test-IsOurIntegrationPses). Never a broad/name kill.
    # Returns the array of pids actually killed (for the leak-scan assertion).
    param([Parameter(Mandatory = $true)][string]$SessionId, [Parameter(Mandatory = $true)][string]$DataRoot)
    $killed = New-Object System.Collections.ArrayList
    $sf = Join-Path $DataRoot ('session/' + $SessionId + '.json')
    $recPid = 0; $psesPid = 0
    if (Test-Path -LiteralPath $sf) {
        try {
            $obj = (Get-Content -LiteralPath $sf -Raw) | ConvertFrom-Json
            $recPid = [int](Get-Prop $obj 'pid')
            $psesPid = [int](Get-Prop $obj 'psesPid')
        } catch { }
    }
    if ($recPid -gt 0 -and (Test-IsOurIntegrationDaemon -ProcessIdValue $recPid -SessionId $SessionId)) {
        try { Stop-Process -Id $recPid -Force -ErrorAction Stop; [void]$killed.Add($recPid) } catch { }
    }
    if ($psesPid -gt 0 -and (Test-IsOurIntegrationPses -ProcessIdValue $psesPid)) {
        try { Stop-Process -Id $psesPid -Force -ErrorAction Stop; [void]$killed.Add($psesPid) } catch { }
    }
    return $killed.ToArray()
}

function Get-IntegrationDaemonLeak {
    # READ-ONLY census of LIVE suite-owned daemons: PowerShell hosts whose command line
    # references pses-daemon.ps1 AND whose OWN -DataRoot resolves under the OS temp
    # directory with a suite-minted leaf name (dispatch 000293). Recognition by DATA ROOT,
    # not by -SessionId prefix: the prior allowlist (`^(pester|honor|scope|...)-`) required
    # every fixture author to remember to register a new prefix, and dispatch 000225's
    # th225unr-* proved it silently blind to any prefix nobody added -- it survived a full
    # suite run while this backstop reported zero. Get-PluginDataRoot (scripts/lib/lsp-
    # common.ps1) is the ONLY source of a daemon's -DataRoot (Start-PsesDaemonDetached
    # always emits it as a literal, always-present argument), and every test root this
    # suite mints -- the shared psls-pester-data and every isolated psls-<nnnnnn>-<guid> /
    # pslsp-<...> Describe-scoped root alike -- lives under [IO.Path]::GetTempPath() with a
    # leaf name starting 'psls' (verified: zero exceptions across the suite). A production
    # daemon's DataRoot is CLAUDE_PLUGIN_DATA (never a temp path) or the temp fallback
    # 'powershell-lsp-data' (does not start 'psls'), so this can never match a co-tenant
    # editor host or the operator's own daemon. No prefix list to fall out of sync with a
    # new fixture ever again. Never kills -- used by the suite-start guard (report a
    # contaminated environment) and the suite-final backstop (PROVE zero suite daemons
    # survived). Returns objects with .Id, .SessionId and .DataRoot so a caller can
    # verify-before-kill a straggler if it chooses.
    #
    # ONE QUERY ON WINDOWS (dispatch 000309, B1e item T1). The census used to look up each
    # pwsh and powershell process's command line in its own Win32_Process query. On 2026-10-22
    # this host's WMI answered each in about 3.6 s, so one census took 72 to 98 s -- long enough
    # to reach dispatch 000293's fake daemon after it had exited, and that test read 0 for 1.
    # Windows now answers for every process in ONE query, so a census costs one round trip
    # however many PowerShell processes are running. Elsewhere Get-ProcessCommandLine reads
    # /proc or ps per process, which involves no WMI, and is unchanged.
    param(
        [string]$DataRootLeafPattern = '^psls'
    )
    $tempRoot = [System.IO.Path]::GetTempPath().TrimEnd('\', '/')
    $leaks = New-Object System.Collections.ArrayList
    try {
        $procs = if (Test-OnWindows) {
            @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'pwsh.exe' OR Name = 'powershell.exe'" `
                    -Property ProcessId, CommandLine -ErrorAction SilentlyContinue |
                    ForEach-Object { [pscustomobject]@{ Id = [int]$_.ProcessId; CommandLine = [string]$_.CommandLine } })
        } else {
            @(Get-Process -Name 'pwsh', 'powershell' -ErrorAction SilentlyContinue |
                    ForEach-Object { [pscustomobject]@{ Id = $_.Id; CommandLine = (Get-ProcessCommandLine $_.Id) } })
        }
        foreach ($p in $procs) {
            $cl = $p.CommandLine
            if ([string]::IsNullOrWhiteSpace($cl)) { continue }
            if ($cl -notmatch 'pses-daemon\.ps1') { continue }
            $dm = [regex]::Match($cl, '-DataRoot\s+"?([^"\s]+)"?')
            if (-not $dm.Success) { continue }
            $dataRoot = $dm.Groups[1].Value
            if (-not $dataRoot.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $leaf = ($dataRoot.Substring($tempRoot.Length).TrimStart('\', '/') -split '[\\/]')[0]
            if ($leaf -notmatch $DataRootLeafPattern) { continue }
            $sm = [regex]::Match($cl, '-SessionId\s+(\S+)')
            $sid = if ($sm.Success) { $sm.Groups[1].Value.Trim('"') } else { '' }
            [void]$leaks.Add([pscustomobject]@{ Id = $p.Id; SessionId = $sid; DataRoot = $dataRoot })
        }
    } catch { }
    return $leaks.ToArray()
}

# ===========================================================================
# Test data-root ownership, teardown, janitor (dispatch 000295, docket W1-2)
# ===========================================================================
# WHY: 000293 surfaced ~1,000 psls* temp dirs / ~11 GB on the dev machine -- isolated data
# roots the suite mints per-Describe under [IO.Path]::GetTempPath() that nothing proved was
# ever torn down. R29 (ruled 2026-09-12) leaves the EXISTING debris to a separate, Mike-run,
# list-then-confirm sweep; this pair exists so NEW debris cannot accumulate the same way
# again. Set-PslsOwnerMarker is the ONE place that writes the marker's shape (Hub Rule 18);
# Remove-StalePslsRoots is the ONE janitor that reads it. Neither is a second recognizer of
# what counts as "ours" -- both key off the SAME structural property Get-IntegrationDaemonLeak
# already uses (a leaf name starting 'psls' directly under the OS temp root), never a name
# list, so a fixture that mints a new pattern tomorrow is still covered without an edit here.

function Set-PslsOwnerMarker {
    # Writes .psls-owner.json into a just-minted psls*-leafed TRANSIENT data root, so
    # Remove-StalePslsRoots can later prove ownership before ever deleting a root nothing
    # else claims. Call this ONCE, immediately after the New-Item that creates the root.
    #
    # NEVER call this for a LONG-LIVED shared root (psls-pester-data, psls-bench-data,
    # psls-corpus-data, psls-corpus-test-data, psls-sarifscan-test-data, psls-maxwait-test-data,
    # psls-serveshim-data, psls-posix-measure, psls-profile-sweep-scratch, and siblings reused
    # by design across runs) -- those are never torn down between runs on purpose, so a marker
    # would eventually make the age/dead-pid janitor delete a live, reusable cache the moment
    # its minting process exits and 24 hours pass. Markers belong ONLY on a root meant to die
    # with the run that made it.
    #
    # ownerPid is $PID -- the current process, exactly the identity Get-IntegrationDaemonLeak's
    # sibling helpers (Test-IsOurIntegrationDaemon) already key liveness off, so a dead check
    # here means exactly what it means there. runId groups every marker one suite invocation
    # wrote (a fresh GUID per process, cached module-scope so repeated calls in the same run
    # share it) -- useful for a human reading a debris list, not read by the janitor's decision.
    # Never throws: a marker write must not be able to fail a test that does not check it.
    param(
        [Parameter(Mandatory = $true)][string]$DataRoot,
        [string]$MintingFile = ''
    )
    # Test-Path on the variable, not a bare read. Set-StrictMode -Version Latest -- which
    # tests/bench/Invoke-LatencyBench.ps1 and Invoke-ProfileSweep.ps1 both set, and which the
    # first call into this function therefore inherits -- makes reading an unset $script:
    # variable THROW. MEASURED before this guard existed: the call threw "The variable
    # '$script:PslsSuiteRunId' cannot be retrieved because it has not been set" and wrote NO
    # marker, from OUTSIDE the try below, so the "never throws" contract and the instrumentation
    # both failed silently in exactly the two scripts that leak hardest.
    if (-not (Test-Path 'Variable:PslsSuiteRunId') -or [string]::IsNullOrWhiteSpace($script:PslsSuiteRunId)) {
        $script:PslsSuiteRunId = [guid]::NewGuid().ToString()
    }
    try {
        $marker = [ordered]@{
            ownerPid  = $PID
            runId     = $script:PslsSuiteRunId
            createdAt = (Get-Date).ToUniversalTime().ToString('o')
            mintedBy  = $MintingFile
        }
        $json = $marker | ConvertTo-Json -Compress
        Set-Content -LiteralPath (Join-Path $DataRoot '.psls-owner.json') -Value $json -Encoding ascii -Force
    } catch { }
}

function Remove-StalePslsRoots {
    # The janitor. Deletes ONLY a psls*-leafed directory, directly under the OS temp root,
    # that satisfies ALL FOUR: a present AND parseable .psls-owner.json; that marker's
    # ownerPid is DEAD (Get-Process finds nothing); createdAt is older than $MinAgeHours;
    # and (redundant with the marker check, stated for clarity) the leaf matches
    # $DataRootLeafPattern. Any one condition failing means the root is left STRICTLY ALONE:
    # NEVER a bare psls* glob, NEVER a root with no marker (every pre-dispatch-000295 root,
    # and any fixture this pass did not instrument, has none -- R29's hand sweep is the only
    # thing that ever touches those), NEVER a live owner pid regardless of age.
    #
    # -DryRun (default) reports what WOULD be removed without touching disk -- the shape a
    # RED control or a report-only invocation wants. Pass -DryRun:$false to actually delete.
    # Never throws on an individual root: one unreadable/unparseable marker must not abort the
    # sweep of every other root; that root is simply left alone (same effect as no marker).
    param(
        [string]$TempRoot = ([System.IO.Path]::GetTempPath().TrimEnd('\', '/')),
        [string]$DataRootLeafPattern = '^psls',
        [double]$MinAgeHours = 24,
        [switch]$DryRun = $true
    )
    $acted = New-Object System.Collections.ArrayList
    $dirs = @(Get-ChildItem -LiteralPath $TempRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match $DataRootLeafPattern })
    foreach ($d in $dirs) {
        $markerPath = Join-Path $d.FullName '.psls-owner.json'
        if (-not (Test-Path -LiteralPath $markerPath)) { continue }
        $marker = $null
        try { $marker = (Get-Content -LiteralPath $markerPath -Raw -ErrorAction Stop) | ConvertFrom-Json }
        catch { continue }
        if ($null -eq $marker) { continue }
        $ownerPid = 0
        try { $ownerPid = [int](Get-Prop $marker 'ownerPid') } catch { continue }
        if ($ownerPid -le 0) { continue }
        if ($null -ne (Get-Process -Id $ownerPid -ErrorAction SilentlyContinue)) { continue }
        $createdAt = $null
        try { $createdAt = [datetime](Get-Prop $marker 'createdAt') } catch { continue }
        $ageHours = ((Get-Date).ToUniversalTime() - $createdAt.ToUniversalTime()).TotalHours
        if ($ageHours -lt $MinAgeHours) { continue }
        [void]$acted.Add([pscustomobject]@{ Path = $d.FullName; OwnerPid = $ownerPid; AgeHours = $ageHours })
        if (-not $DryRun) {
            try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop } catch { }
        }
    }
    return $acted.ToArray()
}

function Remove-PslsRootWithRetry {
    # A fixture's AfterAll routinely kills the daemon it launched and then removes that
    # daemon's -DataRoot in the same breath. Waiting for the killed pid to disappear from
    # Get-Process (as the dispatch-000024/000028 AfterAlls now do before calling this) closes
    # most of that race, but not all of it: MEASURED this session, one Remove-Item still lost
    # the race even after its pid-death wait succeeded (the process was gone; the OS had not
    # yet finished releasing its open handle on the directory) -- a second, narrower window
    # that pid-liveness cannot see because the process is, by that point, already gone.
    #
    # CURE: retry the removal itself, rather than assume one attempt is enough. Never throws --
    # teardown must not be able to fail a test that does not check it -- and gives up silently
    # after $MaxAttempts, exactly like the single-attempt call sites this replaces (a root that
    # survives every retry is exactly what the dispatch-000295 zero-net-new-roots census exists
    # to catch, not something this helper should paper over by trying forever).
    #
    # BOUND, MEASURED not guessed, and REVISED (dispatch 000295 fix-forward): this originally
    # shipped at 20x1.5s (30s worst case), sized off a `psls-000024-surface-*` survivor that a
    # direct manual Remove-Item, tried again roughly two minutes later, cleared instantly. That
    # was read at the time as "the lock is transient, just slower than any bound tried" -- but
    # the same fixture then leaked DETERMINISTICALLY on every CI leg, including ubuntu-pwsh and
    # macos-pwsh, where an unlink does not wait on a live process's open handles at all, which a
    # transient-lock story cannot explain. The actual cause was a SEPARATE bug in that fixture's
    # own reap step (see its `It`, tests/PowerShellLsp.Integration.Tests.ps1): the daemon was
    # never killed in the first place, so the "two minutes later" clearing was that daemon
    # finally being caught by the suite-final leak backstop, not a slow OS handle release. No
    # amount of retrying the DELETE here can wait out a process nobody asked to stop -- that is
    # now fixed at its source. What is left for this helper is the narrower, still-real case its
    # own pid-death-wait cannot fully close: a killed PSES host is a heavy .NET process tree, and
    # the OS releasing every handle across every process in it is not always instantaneous even
    # after the pid is confirmed gone. Back to 5x300ms (1.5s worst case), the window this was
    # first measured at before the 000024-surface misdiagnosis inflated it.
    #
    # 000028-A (dispatch 000295 review-II night 1) then red 1/5 CI legs (windows-pwsh) on exactly
    # this narrower window -- the mid-300s-sleep force-kill is the heaviest in the suite, and the
    # 36cc4a6 reasoning above never measured THIS site. -MeasureTag/-SinceKill are optional and
    # inert unless a caller opts in (both default unset; the other six call sites are
    # byte-for-byte unaffected): when supplied, every attempt is Write-Warning'd with its elapsed
    # time off the caller's own kill timestamp, so a CI log carries real per-attempt numbers
    # instead of another guess. See the 028 AfterAll for the one site that opts in.
    #
    # MEASURED 2026-09-13, AND THE FIRST ANSWER WAS "DO NOT WIDEN THIS." Local repro (pwsh 7 and
    # Windows PowerShell 5.1, the isolated dispatch-000028 Describe looped under concurrent load,
    # ~35 combined iterations) reproduced the exact CI signature 4 times (~20-25%, the same order
    # as CI's 1-in-5): case (A)'s retry exhausted all 5 attempts in ~1.3-1.5s -- this window's own
    # bound working exactly as sized -- while the outer iteration then blocked for the ENTIRE
    # remaining ~300s of the dummy's own `Start-Sleep -Seconds 300`. Direct process inspection
    # (Get-CimInstance Win32_Process) caught the mechanism live: the daemon host pid confirmed
    # dead, its dummy PSES-child pid confirmed STILL RUNNING, well past both the AfterAll's 5s
    # wait-until-dead loop and its WaitForExit(5000). A dead-but-orphaned child that is still ALIVE
    # and still doing real work is not a slow handle release -- no MaxAttempts/DelayMs value bounds
    # how long it keeps the directory open, so none was chosen. That was the deliberately-not-taken
    # fork the Q3 charter first asked for: measure, then STOP rather than re-guess a bigger number
    # when the evidence says the window is unbounded.
    #
    # THE REAL FIX LANDED THE SAME ROUND (same dispatch, next question asked): root cause traced
    # into pses-daemon.ps1 -- the session-file snapshot the 028 AfterAll captured at state
    # 'starting' is written BEFORE the daemon assigns its PSES-child process handle, so that
    # snapshot's `psesPid` is null by construction for case (A) every time, and the AfterAll's
    # direct `Stop-Process -Id psesPid` never had a real pid to target -- leaving `$p.Kill($true)`'s
    # Job-Object tree-walk as the sole path to the child, a path that does not always reach it.
    # CONFIRMED (not assumed) that the daemon DOES rewrite the session file with a populated
    # psesPid: its heartbeat fires on the very first serve-loop iteration (`$lastHeartbeat` starts
    # at `[DateTime]::MinValue`) and every 10s after, so by AfterAll time a FRESH read is reliably
    # current. The 028 AfterAll now routes (A) and (B) through `Stop-IntegrationDaemon` (dispatch
    # 000078's own fresh-read-then-verified-kill helper, already used by every OTHER daemon block
    # in this file) instead of trusting the stale snapshot -- a verified single-pid `Stop-Process`,
    # not a tree-walk, so it does not depend on Job-Object nesting working at all. Audited every
    # other `psesPid`-reading kill site in the suite (tests/corpus, tests/bench, every other
    # Describe here) for the same "captured before the daemon could have populated it" shape: none
    # of the others are vulnerable -- they either capture at 'ready' (many heartbeats already
    # elapsed, psesPid reliable by construction), capture 'unavailable' via a path where the
    # process is already dead anyway, or already route their kill through a fresh-read helper
    # (`Stop-IntegrationDaemon` or a local `Stop-DaemonBySession`/`Get-SessionInfo` equivalent).
    # 028 sub-case A was the one site with the exploitable combination: an early, unreliable
    # snapshot AND a workload that hangs if the kill silently fails to land. This helper's own
    # MaxAttempts/DelayMs stayed untouched throughout -- the fix was never here.
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int]$MaxAttempts = 5,
        [int]$DelayMs = 300,
        [string]$MeasureTag,
        [System.Diagnostics.Stopwatch]$SinceKill
    )
    if (-not (Test-Path -LiteralPath $Path)) { return }
    for ($i = 0; $i -lt $MaxAttempts; $i++) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            if ($MeasureTag) {
                $elapsedMs = if ($SinceKill) { $SinceKill.ElapsedMilliseconds } else { -1 }
                Write-Warning "[dispatch-000295-Q1] $MeasureTag removal succeeded on attempt $($i + 1)/$MaxAttempts, ${elapsedMs}ms since kill"
            }
            return
        } catch {
            if ($MeasureTag) {
                $elapsedMs = if ($SinceKill) { $SinceKill.ElapsedMilliseconds } else { -1 }
                Write-Warning "[dispatch-000295-Q1] $MeasureTag attempt $($i + 1)/$MaxAttempts still failing at ${elapsedMs}ms since kill: $($_.Exception.Message)"
            }
            if ($i -eq $MaxAttempts - 1) {
                if ($MeasureTag) {
                    $elapsedMs = if ($SinceKill) { $SinceKill.ElapsedMilliseconds } else { -1 }
                    Write-Warning "[dispatch-000295-Q1] $MeasureTag gave up after $MaxAttempts attempts, ${elapsedMs}ms since kill"
                }
                return
            }
            Start-Sleep -Milliseconds $DelayMs
        }
    }
}

# ===========================================================================
# Flake instrumentation (dispatch 000159 leg 1a -- steps 1 and 2 of the 000156 shape)
# ===========================================================================
# WHY: dispatch 000156 leg 4 FALSIFIED the standing explanation of the honor-block
# flake (the recorded It duration was 3.3167s against a 25000ms cap -- nothing was
# killed at a cap), and then could go no further, because the two things it needed to
# see are both unobservable today:
#
#   (1) THE LOGS. Several Describe blocks mint an ISOLATED data root under the OS temp
#       dir (psls-degraded-*, psls-000024-*, psls-000028-A/B-*, psls-000030-*,
#       psls-df-itg-*, psls-000049-*). CI uploads ONLY psls-test-data/logs/** and
#       psls-test-data/session/** -- the SHARED root pinned by PSLS_TEST_DATA_DIR -- so
#       an isolated root sits outside the uploaded tree to begin with, and several
#       AfterAll blocks then discard it. Two barriers, not one; copying into the
#       uploaded tree at teardown clears both.
#
#   (2) THE OUTCOME. Invoke-PluginHook collapses THREE distinct failures into the same
#       empty string: killed at CapMs, exited normally with empty stdout, and the
#       stdout drain not completing within its 1500ms window. An assertion that trips
#       on '' cannot say which happened -- which is exactly why three dispatches of
#       confident timing reasoning produced nothing.
#
# Both helpers are DIAGNOSABILITY ONLY: no return value, no timing, and no control-flow
# change to anything they instrument. Step 3 of the recorded fix shape (bounded retry /
# widened window) is deliberately NOT implemented -- the evidence needed to choose
# between those two does not exist yet, and producing it is the point of this leg.
# No Start-Sleep is added anywhere.

function Save-IsolatedDataRootLog {
    # Copy an ISOLATED data root's logs/ and session/ into the artifact tree CI uploads,
    # so a failure inside a block that owns its own temp root stays diagnosable after the
    # run. Call from AfterAll BEFORE the root is torn down. No-op (returns 0) when
    # PSLS_TEST_DATA_DIR is unset -- a local run still has the root on disk, so there is
    # nothing to rescue. Never throws: instrumentation must not be able to fail a teardown.
    param(
        [Parameter(Mandatory = $true)][string]$DataRoot,
        [Parameter(Mandatory = $true)][string]$Tag,
        [string]$ArtifactRoot = $env:PSLS_TEST_DATA_DIR
    )
    $copied = 0
    try {
        if ([string]::IsNullOrWhiteSpace($ArtifactRoot)) { return 0 }
        if ([string]::IsNullOrWhiteSpace($DataRoot)) { return 0 }
        if (-not (Test-Path -LiteralPath $DataRoot)) { return 0 }
        $dest = Join-Path $ArtifactRoot ('logs/isolated/' + $Tag)
        foreach ($sub in @('logs', 'session')) {
            $src = Join-Path $DataRoot $sub
            if (-not (Test-Path -LiteralPath $src)) { continue }
            $files = @(Get-ChildItem -LiteralPath $src -File -Recurse -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { continue }
            $subDest = Join-Path $dest $sub
            New-Item -ItemType Directory -Force -Path $subDest -ErrorAction SilentlyContinue | Out-Null
            foreach ($f in $files) {
                try {
                    Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $subDest $f.Name) -Force -ErrorAction Stop
                    $copied = $copied + 1
                } catch { }
            }
        }
    } catch { }
    return $copied
}

function Format-PluginHookOutcome {
    # One-line human rendering for an assertion message. Deliberately DISTINCT per
    # reason -- the RED-proof asserts the killed-at-cap and exited-empty-stdout texts
    # differ, which is the whole deliverable of step 2.
    param($Outcome)
    if ($null -eq $Outcome) { return 'hook outcome: (not recorded)' }
    $exitText = 'n/a'
    if ($null -ne $Outcome.ExitCode) { $exitText = [string]$Outcome.ExitCode }
    $detail = 'completed with output'
    switch ($Outcome.Reason) {
        'killed-at-cap' { $detail = 'KILLED at CapMs -- the process did not exit within the client hard cap' }
        'exited-empty-stdout' { $detail = 'EXITED normally but wrote NOTHING to stdout (NOT a cap overrun)' }
        'stdout-read-timeout' { $detail = 'exited, but the 1500ms stdout drain did not complete' }
    }
    return ('hook outcome: ' + $Outcome.Reason + ' -- ' + $detail +
        ' [elapsedMs=' + $Outcome.ElapsedMs + ' capMs=' + $Outcome.CapMs + ' exit=' + $exitText +
        ' script=' + (Split-Path -Leaf ([string]$Outcome.ScriptPath)) + ']')
}

function New-PluginHookOutcome {
    # Record WHY Invoke-PluginHook returned what it returned. The caller assigns the
    # result to its own $script:PslsHookOutcome; the hook's own return value is
    # untouched. The four reasons are mutually exclusive:
    #   ok                  -- exited within the cap, stdout drained, non-empty
    #   exited-empty-stdout -- exited within the cap, stdout drained, EMPTY
    #   killed-at-cap       -- WaitForExit($CapMs) expired; the process tree was killed
    #   stdout-read-timeout -- exited, but the 1500ms stdout drain did not complete
    # The middle two are the pair that rendered identically before this dispatch.
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('ok', 'exited-empty-stdout', 'killed-at-cap', 'stdout-read-timeout')]
        [string]$Reason,
        [int]$CapMs = 0,
        [int]$ElapsedMs = 0,
        $ExitCode = $null,
        [string]$ScriptPath = '',
        [string]$DataRoot = ''
    )
    $o = [pscustomobject]@{
        Reason     = $Reason
        CapMs      = $CapMs
        ElapsedMs  = $ElapsedMs
        ExitCode   = $ExitCode
        ScriptPath = $ScriptPath
        DataRoot   = $DataRoot
    }
    # Best-effort trace into the uploaded tree, so a CI failure carries the outcome even
    # when nothing in the test happens to print it. Never throws.
    try {
        if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $logDir = Join-Path $env:PSLS_TEST_DATA_DIR 'logs'
            if (-not (Test-Path -LiteralPath $logDir)) {
                New-Item -ItemType Directory -Force -Path $logDir -ErrorAction SilentlyContinue | Out-Null
            }
            $line = (Get-Date).ToString('o') + ' ' + (Format-PluginHookOutcome $o)
            Add-Content -LiteralPath (Join-Path $logDir 'plugin-hook-outcomes.log') -Value $line -Encoding ascii -ErrorAction SilentlyContinue
        }
    } catch { }
    return $o
}

# --- Stop-PslsChildTree: a spawner's stop of a child it gave up on, on either host (dispatch 000327) ---
# Four of the suite's spawners -- the four that dispatch's charter names: Invoke-PluginHook below, Invoke-HiHook
# (PowerShellLsp.HookInstrumentation.Tests.ps1), and Invoke-CaptureU and Invoke-CaptureC
# (PowerShellLsp.Integration.Tests.ps1) -- stopped a child they gave up on at their cap with
# `try { $p.Kill($true) } catch { }`; docs/DEV_NOTES.md names the others that still do. Process.Kill(bool), the tree kill, exists only on
# .NET Core 3.0 and later: on Windows PowerShell 5.1 the call throws a MethodException, the catch swallowed it,
# and the child ran on. Each run of the HookInstrumentation file left three never-exits.ps1 children behind on
# 5.1 that way (dispatch 000321), holding the run's output pipes open. This is the fallback
# tests/ScanHarness.Common.ps1's Stop-SvProcessTree carries -- Kill($true) where the runtime has it, else
# taskkill /T /F on Windows, then a single-process Kill() -- and then it waits for the child to exit, so the
# spawner can tell whether a child it started survived. Returns $true once the child has exited.
# Requires Test-OnWindows (scripts/lib/lsp-common.ps1), which every caller already has.
function Stop-PslsChildTree {
    param([Parameter(Mandatory = $true)][System.Diagnostics.Process]$Process, [int]$WaitMs = 15000)
    $treeKilled = $false
    try { $Process.Kill($true); $treeKilled = $true } catch { }
    if (-not $treeKilled -and (Test-OnWindows)) {
        # A native command's stderr becomes an error record that a Stop preference turns into a throw on
        # Windows PowerShell 5.1; the stop must not depend on the caller's preference.
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { & taskkill.exe /PID $Process.Id /T /F *> $null } catch { } finally { $ErrorActionPreference = $prev }
    }
    try { if (-not $Process.HasExited) { $Process.Kill() } } catch { }
    try { return [bool]$Process.WaitForExit($WaitMs) } catch { return $false }
}

# --- Invoke-PluginHook, the ONE definition (000289 added it; 000292 collapsed onto it) ---
# WHY THERE IS ONLY ONE. This helper used to be defined TEN more times inside
# PowerShellLsp.Integration.Tests.ps1, once per Describe's BeforeAll. MEASURED by the parser at
# the collapse (dispatch 000292), the ten were FIVE DISTINCT BODIES: six were this body once
# indentation is set aside, one had NO $ExtraEnv parameter at all, and three recorded the
# child's exit code under THREE different variable names. The same helper name therefore meant
# different signatures and different side effects in different blocks of one file -- the drift
# 000236 had already recorded when it collapsed three Wait-*DiagReady copies into this file.
#
# WHAT THIS HEADER USED TO CLAIM, AND WHY IT WAS WRONG. It said every Describe dot-sourced this
# file BEFORE defining its own copy, so a local copy always shadowed this one. Two did not: in
# the 000028 and 000030 blocks the dot-source came AFTER the local definition in the same
# BeforeAll, so THIS copy replaced theirs. Those two local copies were dead code, and this
# "unused" copy was in force for 12 of the 46 calls -- harmless only because those two bodies
# happened to match it.
#
# THE CONTRACT every caller now shares:
#   - parameters: the union of what every caller passes -- ScriptPath, StdinJson, ExtraArgs,
#     CapMs, DataRoot, ExtraEnv -- passed BY NAME (the guard asserts no call is positional or
#     splatted, which is what makes the union a proof rather than a sample);
#   - $script:PslsHookOutcome: the structured outcome (dispatch 000159 leg 1a), unchanged;
#   - $script:LastHookExit: the child's exit code, reset to $null at the start of EVERY call and
#     set only when the child exits on its own -- so a reader can never see an earlier call's
#     code, and a child killed at the cap reads $null rather than a fabricated one. This is the
#     one behaviour the variants added, now under one name instead of three.
#
# tests/PowerShellLsp.InvokePluginHook.Tests.ps1 guards all three, each with the PRIOR
# IMPLEMENTATION as its RED control. Requires Add-ProcessArguments (scripts/lib/lsp-common.ps1)
# and New-PluginHookOutcome (above), both of which every caller already has.

function Invoke-PluginHook {
    param([string]$ScriptPath, [string]$StdinJson, [string[]]$ExtraArgs, [int]$CapMs, [string]$DataRoot, [hashtable]$ExtraEnv)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    Add-ProcessArguments $psi (@(@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($ExtraArgs)) | Where-Object { $_ })
    $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
    if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
    $p = [System.Diagnostics.Process]::Start($psi)
    $stdoutTask = $p.StandardOutput.ReadToEndAsync()
    if ($StdinJson) {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($StdinJson)
        $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $p.StandardInput.BaseStream.Flush()
    }
    $p.StandardInput.Close()
    $script:LastHookExit = $null   # reset per call -- never a stale value from an earlier call
    # Diagnosability only (dispatch 000159 leg 1a): times stdin-close -> exit/kill so an
    # empty return can be told apart from a cap overrun. Return values are unchanged.
    $swHook = [System.Diagnostics.Stopwatch]::StartNew()
    if (-not $p.WaitForExit($CapMs)) {
        # The child's tree, stopped on either host -- and no child this helper started may outlive the case
        # (dispatch 000327): on Windows PowerShell 5.1 the bare Kill($true) this replaced stopped nothing. The elapsed
        # time is read first: it is the wait's, and the stop (taskkill on 5.1) can take a second or more.
        $elapsedAtCap = [int]$swHook.ElapsedMilliseconds
        $gone = Stop-PslsChildTree -Process $p
        $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $CapMs -ElapsedMs $elapsedAtCap -ScriptPath $ScriptPath -DataRoot $DataRoot
        if (-not $gone) { throw ('Invoke-PluginHook: the child it killed at its ' + $CapMs + ' ms cap (pid ' + $p.Id + ') still runs after its tree was stopped: ' + $ScriptPath) }
        return ''
    }
    $script:LastHookExit = $p.ExitCode   # only a child that exited on its own has a code; a kill leaves $null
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
        $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'stdout-read-timeout' -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ScriptPath -DataRoot $DataRoot
        return ''
    }
    $hookReason = 'ok'
    if ([string]::IsNullOrEmpty($stdoutTask.Result)) { $hookReason = 'exited-empty-stdout' }
    $script:PslsHookOutcome = New-PluginHookOutcome -Reason $hookReason -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ScriptPath -DataRoot $DataRoot
    return $stdoutTask.Result
}

function Invoke-DaemonRequest {
    # ONE pipe round-trip against a live daemon, returning the parsed response object (or $null).
    #
    # Three named-pipe traps this deliberately avoids, each of which fails in a way that blames
    # the wrong component (dispatch 000288 measured all three):
    #   * it NEVER calls Test-Path on '\\.\pipe\<name>' -- that OPENS the pipe and consumes a
    #     single-instance server, so the client that follows times out and looks like the bug;
    #   * it talks to the pipe DIRECTLY rather than through lsp-client.ps1, so it can never spawn
    #     a relaunch or write a cooldown stamp that a sibling assertion is counting;
    #   * every wait is BOUNDED and a timeout returns $null rather than hanging the suite.
    #
    # Requires Get-Prop (scripts/lib/lsp-common.ps1), dot-sourced by every caller.
    param(
        [Parameter(Mandatory = $true)][string]$PipeName,
        [Parameter(Mandatory = $true)][hashtable]$Request,
        [int]$ConnectMs = 5000,
        [int]$ReadMs = 20000
    )
    $client = $null
    try {
        $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PipeName,
            [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
        $client.Connect($ConnectMs)
        $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 8192, $true)
        $writer.NewLine = "`n"; $writer.AutoFlush = $true
        $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 8192, $true)
        $writer.WriteLine(($Request | ConvertTo-Json -Compress -Depth 6)); $writer.Flush()
        $readTask = $reader.ReadLineAsync()
        if (-not $readTask.Wait($ReadMs)) { return $null }
        $line = $readTask.Result
        if ([string]::IsNullOrWhiteSpace($line)) { return $null }
        try { return ($line | ConvertFrom-Json) } catch { return $null }
    } catch {
        return $null
    } finally {
        if ($null -ne $client) { try { $client.Dispose() } catch { } }
    }
}
