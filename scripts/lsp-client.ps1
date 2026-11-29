#Requires -Version 5.1

# lsp-client.ps1 -- PostToolUse hook client. Reads the Claude Code PostToolUse
# JSON from stdin, and for PowerShell files only, asks the warm per-session
# daemon (over the named pipe powershell-lsp-<sessionid>) for diagnostics on the
# edited file, then returns them to Claude as NON-BLOCKING feedback via
# hookSpecificOutput.additionalContext.
#
# Output contract (D3): empirically, this Claude Code build reads
# hookSpecificOutput.additionalContext on exit 0 (observed live 2026-06-05). That
# is what we emit. Recorded in the outbox.
#
# Fail-safe: on ANY error (bad stdin, non-PS file, daemon unreachable, timeout)
# print nothing and exit 0. Never block or slow the editing flow beyond the cap.
#
# Author: Mike Andersen / powershell-lsp plugin.

param(
    # Total hard cap before the client gives up and degrades to log-only
    # (userConfig timeoutMs). Connect timeout is derived from it.
    [int] $TimeoutMs = 5000,
    [int] $ConnectTimeoutMs = 2000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')

# v1.1.1: the PostToolUse hook no longer passes -TimeoutMs (the ${user_config.*}
# substitution broke first-run on CC v2.1.167). Self-source it from the exported
# env var, falling back to the param default.
$TimeoutMs = Get-PluginOptionInt 'timeoutMs' $TimeoutMs
$HardCapMs = $TimeoutMs
if ($ConnectTimeoutMs -gt $HardCapMs) { $ConnectTimeoutMs = $HardCapMs }

# Track A: telemetry is OFF unless plugin option enableStats is truthy. Read ONCE.
# The stats write is best-effort and FAIL-SAFE -- it never alters the emit below
# nor the exit code, so the feedback is byte-identical with stats on or off.
$StatsOn = Get-PluginOptionBool 'enableStats' $false
$script:StatConnectMs = $null   # client->daemon connect ms; set on a successful connect

# Edit-range scoping (000019): scopeToEdit defaults ON -- filter the surfaced
# diagnostics to the lines the edit touched. editContextLines defaults 0 (the
# structuredPatch hunks already include a few diff context lines; do not stack).
# Read ONCE; the per-edit touched range is derived from tool_response below.
$ScopeToEdit = Get-PluginOptionBool 'scopeToEdit' $true
$EditContextLines = Get-PluginOptionInt 'editContextLines' 0

# Format-on-edit (000059, PL-8): OFF by default. When 'suggest', AFTER the diagnostics pass the
# client asks the warm daemon to format the edited file (Invoke-Formatter honoring the repo
# settings) and surfaces the result as a SUGGESTION -- never rewriting the file. Read ONCE.
# 'off' (the default, and any unrecognized value) skips the format path entirely below, so the
# diagnostics surface is byte-for-byte unchanged. 'apply' (000099) asks the daemon for a GUARDED
# write-back; a scan child is always forced to 'off' (dispatch 000304, below).
$FormatMode = ConvertTo-FormatOnEditMode (Get-PluginOption 'formatOnEdit' 'off')

# Scan completion receipt (dispatch 000304, A2). scripts/lsp-scan.ps1 runs this client once per file
# with a powershell_lsp_scan field in the hook payload naming a request id and a receipt path.
# Claude Code never sends that field, so on every interactive edit $script:ScanCtx stays $null, the
# receipt library is not even loaded, and nothing below that reads these variables runs: the
# interactive surface, its exit code and its timing are unchanged. In scan mode the client records
# what it actually did in $script:ScanOutcome as it goes, and the main block's finally writes ONE
# receipt from it on every exit path -- the fail-safe exits included, since those are exactly the
# ones a scan must never mistake for a clean pass.
$script:ScanCtx = $null
$script:ScanOutcome = $null

function Add-ScanOutcomeReason([string]$Reason, [string]$Detail = '') {
    # Record why this scan-mode request cannot be certified (a code from Get-ScanReceiptReasonTable).
    # A no-op on an interactive edit.
    if ($null -eq $script:ScanOutcome) { return }
    [void]$script:ScanOutcome.Reasons.Add($Reason)
    if (-not [string]::IsNullOrWhiteSpace($Detail) -and [string]::IsNullOrWhiteSpace([string]$script:ScanOutcome.Detail)) {
        $script:ScanOutcome.Detail = $Detail
    }
}

# Auto-relaunch cooldown (dispatch 000030): the BOUND. After this client fires a relaunch of an
# idle-stopped daemon, suppress any further relaunch for this long. A pipe-first daemon that launched
# STAYS UP once it owns the pipe, so a fresh unreachable inside the window means the prior launch is
# still coming up (reconnect to it) or genuinely cannot stay alive (do NOT relaunch again -- the
# honest banner is the fallback; never a loop). ~InitTimeoutMs (the daemon's own time to come up or
# park as unavailable), so it is one relaunch per init window.
$script:RelaunchCooldownMs = 30000

$logDir = Get-LogDir
try { New-ContainedDirectory -Path $logDir } catch { }
$clientLog = Join-Path $logDir 'lsp-client.log'
function Write-CLog([string]$m) {
    try { ('[' + (Get-Date -Format 'o') + '] ' + $m) | Out-File -FilePath $clientLog -Append -Encoding ascii } catch { }
}

# Org policy (E2.2, dispatch 000142): the OUTERMOST, centrally-managed settings layer, above
# the repo-local settings file. OFF by default (empty path) -- and when off $OrgExcludes is
# @(), Select-OrgPolicyFiltered is the identity function, and every surface below is
# byte-for-byte what it was before this layer existed. Resolved ONCE here (the policy file is
# read once per hook process, never once per finding), and deliberately AFTER Write-CLog so a
# degrade can be logged the moment it is detected. A degrade -- relative path, missing file,
# unparseable data -- yields @() plus exactly ONE logged warning: the org's exclusions stop
# applying (fail open, the edit is never blocked) but the reason is never silent.
#
# POLICY v2 (dispatch 000289, ruling R9) adds the INCLUDE-SIDE half: SeverityOverrides, read
# from the SAME file in the SAME single read behind the SAME integrity gate (Hub Rule 18), and
# applied at the same final position. A v1 policy carries no SeverityOverrides key, so
# $OrgSeverity stays empty, Set-OrgPolicySeverity is the identity function, and a v1 site's
# surface is byte-for-byte what it was before v2 existed -- the same guarantee the knob-off path
# has always carried, extended to the file schema.
$OrgPolicyKnob = [string](Get-PluginOption 'orgPolicy' '')
$OrgPolicyWarning = ''
# The fixed reason code beside the warning (dispatch 000305): read only by a scan-mode receipt's policy
# evidence, so a managed scan can name the cause without parsing the prose.
$OrgPolicyReason = ''
$OrgPolicy = Import-OrgPolicy -Path $OrgPolicyKnob -WarningOut ([ref]$OrgPolicyWarning) -ReasonOut ([ref]$OrgPolicyReason)
$OrgExcludes = @($OrgPolicy.ExcludeRules)
$OrgSeverity = $OrgPolicy.SeverityOverrides
# P1-5 remainder (R23=D member B, dispatch 000294): ProhibitedSuppressions drives
# Find-ProhibitedSuppression below (the edit-path half of R23's hybrid). RequiredRules is read
# here only for the one client-side log line -- its actual enforcement happens daemon-side
# (Initialize-PssaSettings, pses-daemon.ps1), which re-reads the SAME policy file itself since
# the client and the daemon are separate processes.
$OrgRequired = @($OrgPolicy.RequiredRules)
$OrgProhibited = @($OrgPolicy.ProhibitedSuppressions)
if ($OrgPolicyWarning -ne '') {
    Write-CLog $OrgPolicyWarning
} else {
    if ($OrgExcludes.Count -gt 0) {
        Write-CLog ('org policy: enforcing ' + $OrgExcludes.Count + ' excluded rule(s)')
    }
    if ($OrgSeverity.Count -gt 0) {
        Write-CLog ('org policy: enforcing ' + $OrgSeverity.Count + ' severity override(s)')
    }
    if ($OrgRequired.Count -gt 0) {
        Write-CLog ('org policy: requiring ' + $OrgRequired.Count + ' rule(s) (enforced daemon-side)')
    }
    if ($OrgProhibited.Count -gt 0) {
        Write-CLog ('org policy: prohibiting ' + $OrgProhibited.Count + ' suppression(s)')
    }
}

# Managed mode: fail-closed on policy (dispatch 000299, W3-3). $PolicyMode is resolved ONCE
# here, same as every other knob/env-var this file reads once per hook invocation. `open` (the
# default -- an installed host that sets nothing) makes Test-PolicyEnforcementFailClosed a
# constant $false, so the block below is a no-op and this edit is byte-identical to before
# W3-3 existed. See Test-PolicyEnforcementFailClosed (lib/lsp-common.ps1) for the full decision
# -- in particular why an UNSET orgPolicy knob is deliberately never a trigger even in `closed`.
$PolicyMode = (Get-PolicyModeInfo).resolved
$PolicyFailClosed = Test-PolicyEnforcementFailClosed -Mode $PolicyMode `
    -KnobSet (-not [string]::IsNullOrWhiteSpace($OrgPolicyKnob)) -Warning $OrgPolicyWarning
if ($PolicyFailClosed) {
    Write-CLog ('policy_mode=closed: org policy failed to validate, resolving this edit to unavailable -- ' + $OrgPolicyWarning)
}

function Write-HookContext([string]$Context) {
    # PostToolUse output contract (D3): non-blocking feedback via
    # hookSpecificOutput.additionalContext on exit 0. Used by both the parser
    # pre-pass (Track B) and the daemon path so the emit shape stays identical.
    $out = @{ hookSpecificOutput = @{ hookEventName = 'PostToolUse'; additionalContext = $Context } }
    $out | ConvertTo-Json -Depth 6 -Compress
}

function Get-Diagnostics([string]$pipeName, [string]$filePath, [int]$connectMs, [int]$hardCapMs, [string]$cwd = '', $touchedRanges = $null, [string]$requestId = '') {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $client = $null
    try {
        # THE REQUEST LINE IS BUILT BEFORE CONNECTING (dispatch 000316, review finding R10). The daemon's
        # 5,000 ms request bound starts when it accepts this connection, so nothing that grows with the
        # edit -- the touched ranges and their serialization -- may sit between the connect and the
        # write. Building still counts against the hard cap ($sw); the connect timing below excludes it.
        $reqObj = [ordered]@{ action = 'diagnostics'; file = $filePath; cwd = $cwd }
        # Protocol handshake (dispatch 000282, P1-4). Additive: a daemon that predates it
        # ignores both keys, and a daemon that has it treats an absent version as 1.
        $reqObj['protocolVersion'] = Get-LspProtocolVersion
        $reqObj['capabilities'] = Get-LspClientCapabilities
        # Edit-range scoping (000019): send the touched ranges only when present.
        # Omitting them is the whole-file path (scoping off or an indeterminate range).
        if ($null -ne $touchedRanges -and @($touchedRanges).Count -gt 0) { $reqObj['touchedRanges'] = @($touchedRanges) }
        # Scan completion receipt (dispatch 000304): a scan-mode request asks the daemon to echo this id
        # and bind what it analyzed. Never sent on an interactive edit, so that request is unchanged.
        if (-not [string]::IsNullOrWhiteSpace($requestId)) { $reqObj['requestId'] = $requestId }
        # Within the daemon's request cap (dispatch 000316): an edit with so many touched ranges that the
        # line would outgrow it goes whole-file instead -- the scoping fail-open -- rather than refused.
        $reqLine = ConvertTo-DaemonRequestLine -Request $reqObj
        if ($reqLine.Dropped) {
            Write-CLog ('touched ranges dropped: the request would exceed the daemon''s ' + (Get-DaemonRequestMaxBytes) +
                '-byte cap; whole-file (scoping fail-open)')
        }
        $buildMs = [int]$sw.ElapsedMilliseconds

        $attempts = 0
        $connected = $false
        while ($attempts -lt 2 -and -not $connected) {
            $attempts++
            $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
                [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
            try {
                $remaining = [Math]::Max(1, $hardCapMs - [int]$sw.ElapsedMilliseconds)
                $client.Connect([Math]::Min($connectMs, $remaining))
                $connected = $true
                # Track A: connect ms = the pipe connect alone, retries included (the request was
                # built before it, and that time is subtracted).
                $script:StatConnectMs = [int]$sw.ElapsedMilliseconds - $buildMs
            } catch {
                Write-CLog ('connect attempt ' + $attempts + ' failed: ' + $_.Exception.Message)
                try { $client.Dispose() } catch { }
                $client = $null
                if ($sw.ElapsedMilliseconds -ge $hardCapMs) { break }
            }
        }
        if (-not $connected) { Write-CLog 'daemon unreachable (degrading to log-only)'; return $null }

        $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
        $writer.NewLine = "`n"; $writer.AutoFlush = $true
        $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 4096, $true)
        $writer.WriteLine($reqLine.Line)
        $writer.Flush()

        $remaining = [Math]::Max(1, $hardCapMs - [int]$sw.ElapsedMilliseconds)
        $readTask = $reader.ReadLineAsync()
        if (-not $readTask.Wait($remaining)) { Write-CLog 'response timed out (hard cap)'; return $null }
        $line = $readTask.Result
        if ([string]::IsNullOrWhiteSpace($line)) { Write-CLog 'empty response'; return $null }
        return ($line | ConvertFrom-Json)
    } catch {
        Write-CLog ('client error: ' + $_.Exception.Message)
        return $null
    } finally {
        try { if ($null -ne $client) { $client.Dispose() } } catch { }
    }
}

function Get-FormatResponse([string]$pipeName, [string]$filePath, [int]$connectMs, [int]$hardCapMs, [string]$cwd = '', [bool]$Apply = $false) {
    # Format-on-edit (000059 suggest; 000099 apply): ask the warm daemon to format the edited file (a
    # SEPARATE 'format' action from diagnostics). Returns the parsed response object, or $null on any
    # connect/read/timeout failure -- the caller then surfaces nothing (degrade honestly). Deliberately
    # separate from Get-Diagnostics so the diagnostics path is untouched; one bounded connect + read
    # within the remaining hard cap. The CLIENT never writes the file: with -Apply the daemon performs
    # the GUARDED write and this returns its result (formatStatus 'applied' / 'apply-aborted'); without
    # it the daemon returns a suggestion only. -Apply defaults $false, so the suggest request is
    # byte-identical to before (no 'apply' field is sent).
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $client = $null
    try {
        $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
            [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
        $remaining = [Math]::Max(1, $hardCapMs - [int]$sw.ElapsedMilliseconds)
        $client.Connect([Math]::Min($connectMs, $remaining))
        $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
        $writer.NewLine = "`n"; $writer.AutoFlush = $true
        $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 4096, $true)
        $reqObj = [ordered]@{ action = 'format'; file = $filePath; cwd = $cwd }
        # Protocol handshake (dispatch 000282, P1-4). Additive: a daemon that predates it
        # ignores both keys, and a daemon that has it treats an absent version as 1.
        $reqObj['protocolVersion'] = Get-LspProtocolVersion
        $reqObj['capabilities'] = Get-LspClientCapabilities
        if ($Apply) { $reqObj['apply'] = $true }   # 000099: request the daemon's guarded write-back
        $writer.WriteLine(($reqObj | ConvertTo-Json -Compress)); $writer.Flush()
        $remaining = [Math]::Max(1, $hardCapMs - [int]$sw.ElapsedMilliseconds)
        $readTask = $reader.ReadLineAsync()
        if (-not $readTask.Wait($remaining)) { Write-CLog 'format response timed out (hard cap)'; return $null }
        $line = $readTask.Result
        if ([string]::IsNullOrWhiteSpace($line)) { Write-CLog 'empty format response'; return $null }
        return ($line | ConvertFrom-Json)
    } catch {
        Write-CLog ('format request error: ' + $_.Exception.Message)
        return $null
    } finally {
        try { if ($null -ne $client) { $client.Dispose() } } catch { }
    }
}

function Start-DaemonRelaunchIfRecoverable {
    # Auto-relaunch the per-session daemon when an edit finds it UNREACHABLE (dispatch 000030).
    # Reaching here means no daemon process at all (a clean idle-TTL self-terminate, a crashed
    # daemon, or the ~150ms pre-pipe launch sliver) -- the RECOVERABLE no-daemon condition.
    # A PERMANENT init failure never reaches here: the pipe-first daemon stays UP serving
    # 'unavailable' (a reachable status, not $null).
    #
    # CORRECTED PREMISE (dispatch 000225). This header used to read "$null = no daemon process at
    # all", and the caller relied on it. That was FALSE: $null is also returned when a LIVE daemon
    # is busy (connect timed out against its single pipe instance) or still analyzing (connected,
    # but no response within the hard cap). $null alone therefore never established absence, and
    # treating it as absence is exactly the relaunch thrash 000225 repaired. What makes this
    # function's precondition true is now the CALLER's pipe-presence gate (Test-DaemonPipePresent),
    # not the $null itself -- do not re-derive absence from $null here.
    #
    # BOUND (never a loop): at most one relaunch per cooldown window, tracked by a per-session stamp.
    # Returns @{ Attempted; LaunchOk }. Attempted=$false = suppressed (cooldown) or no host found;
    # LaunchOk=$false = the spawn itself threw. The caller renders the honest banner in EVERY
    # not-recovered case -- a suppressed/failed relaunch ALWAYS yields a banner, never silence, so the
    # bound can only ever cost a banner, never a miss.
    param([string]$SessionId)
    $result = @{ Attempted = $false; LaunchOk = $false }
    $sessionDir = Get-SessionDir
    $stamp = Join-Path $sessionDir ($SessionId + '.relaunch')
    try {
        if (Test-Path -LiteralPath $stamp) {
            $age = ((Get-Date) - (Get-Item -LiteralPath $stamp).LastWriteTime).TotalMilliseconds
            if ($age -lt $script:RelaunchCooldownMs) {
                Write-CLog ('auto-relaunch suppressed (cooldown: ' + [int]$age + 'ms < ' + $script:RelaunchCooldownMs + 'ms)')
                return $result
            }
        }
    } catch { }
    $hostExe = Resolve-PsHost (Get-PluginOption 'ps_host' 'pwsh')
    if ($null -eq $hostExe) { Write-CLog 'auto-relaunch: no PowerShell host (pwsh/powershell) found'; return $result }
    # Stamp BEFORE the launch so a concurrent edit racing this one is suppressed -- one launch wins,
    # the other backstops honestly (the daemon's NamedPipeServerStream max=1 also makes a racing
    # second daemon throw and die, so at most one ever serves). The stamp only costs a banner.
    try {
        New-ContainedDirectory -Path $sessionDir
        Set-Content -LiteralPath $stamp -Value ([string]$PID) -Encoding ascii -Force
    } catch { }
    $result.Attempted = $true
    # Reuse the EXACT pipe-first launch session-start uses (Start-PsesDaemonDetached, lib). Resolve
    # the daemon knobs from the same CLAUDE_PLUGIN_OPTION_* env session-start reads, so the relaunched
    # daemon comes up identically. NOT ensure-pses/ensure-pssa (bootstrap; re-running risks the network
    # and is the permanent case we do not spin on) and NOT the reap (next SessionStart handles a
    # crash-orphaned PSES).
    $result.LaunchOk = [bool](Start-PsesDaemonDetached -SessionId $SessionId -HostExe $hostExe `
        -SeverityThreshold (Get-PluginOption 'severityThreshold' 'Hint') `
        -RuleInclude (Get-PluginOption 'ruleInclude' '') `
        -RuleExclude (Get-PluginOption 'ruleExclude' '') `
        -DebounceMs (Get-PluginOptionInt 'debounceMs' 150) `
        -IdleTtlMin (Get-PluginOptionInt 'idleTtlMin' 30) `
        -PerFileCap (Get-PluginOptionInt 'perFileCap' 20) `
        -SettingsPath (Get-PluginOption 'settingsPath' '') `
        -Ruleset (Get-PluginOption 'ruleset' 'pses-default') `
        -ModuleAwareness (ConvertTo-ModuleAwarenessMode (Get-PluginOption 'moduleAwareness' 'off')) `
        -ReferenceSurfacing (ConvertTo-ReferenceSurfacingMode (Get-PluginOption 'referenceSurfacing' 'off')) `
        -OrgPolicyPath (Get-PluginOption 'orgPolicy' ''))
    Write-CLog ('auto-relaunch: daemon launch ' + $(if ($result.LaunchOk) { 'fired' } else { 'FAILED (spawn threw)' }))
    return $result
}

try {
    $swTotal = [System.Diagnostics.Stopwatch]::StartNew()   # Track A: end-to-end ms
    $raw = Get-StdinText
    if ([string]::IsNullOrWhiteSpace($raw)) { Write-CLog 'empty stdin'; exit 0 }
    $payload = $raw | ConvertFrom-Json

    # Scan mode (dispatch 000304): only a payload carrying powershell_lsp_scan loads the receipt
    # library, so an interactive edit pays nothing for it. A malformed scan field yields no context and
    # therefore no receipt -- which the scanner reads as receipt-missing, never as a clean file.
    if ($null -ne (Get-Prop $payload 'powershell_lsp_scan')) {
        . (Join-Path $PSScriptRoot 'lib/lsp-scan-receipt.ps1')
        # The effective-policy resolver (dispatch 000305, B1): scan mode records the identity of the
        # policy this client applied and what it did with it. Loaded only here, like the receipt.
        . (Join-Path $PSScriptRoot 'lib/lsp-policy.ps1')
        $script:ScanCtx = Get-ScanRequestContext -Payload $payload
        if ($null -ne $script:ScanCtx) {
            # Formatter-off containment, client half: a scan child never formats, whatever reached its
            # environment. The scanner already strips every spelling of formatOnEdit before spawning
            # this process; forcing the mode here too means no receipt can ever vouch for findings
            # taken before a formatter rewrote the file.
            $FormatMode = 'off'
            $script:ScanOutcome = @{
                File = ''; Pass = 'none'; Status = 'incomplete'; Binding = $null; Omitted = 0; ScopeApplied = $false
                AnalysisMs = 0; ClientSource = $null; Records = @(); Detail = ''
                Reasons = (New-Object System.Collections.Generic.List[string])
                # What the org policy did to THIS file's findings (dispatch 000305): the receipt's policy
                # evidence counts them, so "applied" is an observation, not an assumption.
                PolicyDropped = 0; PolicyRestamped = 0; PolicyProhibited = 0
            }
            Write-CLog ('scan mode: request ' + $script:ScanCtx.RequestId)
        } else {
            Write-CLog 'scan field present but malformed; no receipt will be written'
        }
    }

    $sessionId = [string](Get-Prop $payload 'session_id')
    if ([string]::IsNullOrWhiteSpace($sessionId)) { Write-CLog 'no session_id'; Add-ScanOutcomeReason 'request-invalid' 'no session_id'; exit 0 }

    $toolInput = Get-Prop $payload 'tool_input'
    $path = [string](Get-Prop $toolInput 'file_path')
    if ([string]::IsNullOrWhiteSpace($path)) { Write-CLog 'no tool_input.file_path'; Add-ScanOutcomeReason 'request-invalid' 'no tool_input.file_path'; exit 0 }

    # cwd = the Claude Code session working dir (project root). Captured here for both
    # relative-path resolution AND forwarding to the daemon, which bounds the
    # PSScriptAnalyzerSettings.psd1 walk-up at it (000018).
    $cwd = [string](Get-Prop $payload 'cwd')
    if (-not [System.IO.Path]::IsPathRooted($path)) {
        if (-not [string]::IsNullOrWhiteSpace($cwd)) { $path = Join-Path $cwd $path }
    }
    $path = [System.IO.Path]::GetFullPath($path)
    if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.File = $path }

    $ext = [System.IO.Path]::GetExtension($path).ToLowerInvariant()
    if (@('.ps1', '.psm1', '.psd1') -notcontains $ext) { Write-CLog ('skip non-PS file: ' + $path); Add-ScanOutcomeReason 'not-powershell'; exit 0 }
    if (-not (Test-Path -LiteralPath $path)) { Write-CLog ('file gone: ' + $path); Add-ScanOutcomeReason 'source-vanished' ('file gone: ' + $path); exit 0 }

    # Managed mode: fail-closed on policy (dispatch 000299, W3-3). Resolved once, above, as
    # $PolicyFailClosed -- a constant $false under the default `open` mode. This is the earliest
    # point $path is known, and everything past it (Track C, Track B, the daemon round-trip) is
    # "checking the file", which 'unavailable' means did NOT happen for this edit -- so this
    # supersedes all of it rather than racing the parser pre-pass or the daemon for the last word.
    if ($PolicyFailClosed) {
        Write-Output (Write-HookContext (Get-DiagnosticsStatusBanner 'unavailable' $path `
                    -Reason 'the organization policy that governs this host''s diagnostics could not be validated.'))
        if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.Status = 'unavailable' }
        Add-ScanOutcomeReason 'policy-fail-closed' $OrgPolicyWarning
        exit 0
    }

    # Track C -- pre-PSSA byte pass (dispatch 000060): scan for non-ASCII
    # smart-punctuation characters (em/en dash, smart quotes, arrow glyphs) that
    # would mojibake under PS 5.1 reading UTF-8 without BOM as Windows-1252.
    # Runs BEFORE the parser pre-pass so it catches the mojibake case even when
    # the file no longer parses. Wrapped so any failure degrades gracefully and
    # never blocks the edit.
    $prePssaFindings = $null
    try {
        $prePssaFindings = @(Find-NonAsciiSmuggling -Path $path)
        if ($null -ne $prePssaFindings -and $prePssaFindings.Count -gt 0) {
            Write-CLog ('pre-PSSA (non-ASCII) found ' + $prePssaFindings.Count + ' finding(s)')
        }
    } catch {
        Write-CLog ('pre-PSSA scan threw (degrading gracefully): ' + $_.Exception.Message)
        $prePssaFindings = $null
    }

    # Track B -- in-process parser pre-pass. A syntax error means PSScriptAnalyzer
    # cannot run anyway (the file does not parse), so PSES would only return parser
    # errors too: emit them straight from the in-process parser and SKIP the warm
    # pipe round-trip. The saving is the ~2s warm-daemon latency -- NOT ~6s, which
    # was the old cold loose hook. A clean parse falls through to the daemon as
    # before (lint-always). Wrapped so any failure degrades to the pipe path and
    # never blocks the edit.
    $parseErrors = $null
    $parsedAst = $null
    try {
        $ptoks = $null; $perrs = $null
        $parsedAst = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$ptoks, [ref]$perrs)
        $parseErrors = @($perrs)
    } catch {
        Write-CLog ('parser pre-pass threw (falling through to daemon): ' + $_.Exception.Message)
        $parseErrors = $null
        $parsedAst = $null
    }
    # Track B2 -- pre-PSSA TOKEN pass (dispatch 000139): flag an unfilled angle-bracket
    # placeholder '<Name>' left on a command line, over the SAME tokens the parser pre-pass
    # just produced ($ptoks). A placeholder is the reserved '<' input-redirection operator (a
    # parse error) abutting a bareword ending in '>', so it ALWAYS co-occurs with a parse error
    # and rides the pre-PSSA early-exit alongside it -- like the non-ASCII pass, and unlike the
    # compat/bash-ism passes (which parse cleanly and ride the daemon merge). Appended to
    # $prePssaFindings so it is surfaced AND dogfood-captured on the early-exit path below,
    # giving an actionable message where the raw parser error is only "'<' is reserved".
    # Wrapped so any failure degrades gracefully and never blocks the edit.
    try {
        $placeholderFindings = @(Find-CommandLinePlaceholder -Tokens $ptoks)
        if ($placeholderFindings.Count -gt 0) {
            Write-CLog ('pre-PSSA (placeholder) found ' + $placeholderFindings.Count + ' finding(s)')
            if ($null -eq $prePssaFindings) { $prePssaFindings = @() }
            $prePssaFindings = @($prePssaFindings + $placeholderFindings)
        }
    } catch {
        Write-CLog ('pre-PSSA placeholder scan threw (degrading gracefully): ' + $_.Exception.Message)
    }
    # Track C -- pre-PSSA AST compat pass (dispatch 000096): flag PowerShell-7-only SYNTAX
    # (&& / ||, ternary, ?? / ??= / ?. / ?[]) over the SAME AST the parser pre-pass just
    # produced, suppressed when the file declares #Requires -Version 7+. Wrapped so any
    # failure degrades gracefully. Unlike the non-ASCII pass, compat findings do NOT gate
    # the parse-error/pre-PSSA early-exit below: a file using 7-only syntax parses cleanly
    # under the pwsh-7 daemon and must still get full PSScriptAnalyzer analysis, so these
    # ride the daemon merge path (below), surfaced + dogfood-captured alongside the daemon
    # diagnostics -- never skipping the daemon on their own.
    $compatFindings = $null
    try {
        if ($null -ne $parsedAst) {
            $compatFindings = @(Find-Ps7OnlySyntax -Ast $parsedAst)
            if ($null -ne $compatFindings -and $compatFindings.Count -gt 0) {
                Write-CLog ('pre-PSSA (PS7-only syntax) found ' + $compatFindings.Count + ' finding(s)')
            }
        }
    } catch {
        Write-CLog ('pre-PSSA compat scan threw (degrading gracefully): ' + $_.Exception.Message)
        $compatFindings = $null
    }
    # Track C -- pre-PSSA AST bash-ism pass (dispatch 000097): flag Unix/bash command names
    # (grep, sed, awk, export, which, touch, chmod, chown, ln) used as commands over the SAME
    # AST the parser pre-pass produced, suppressed for an explicit '& name' call or a same-file
    # definition of the name. Wrapped so any failure degrades gracefully. Like the 000096 compat
    # pass, bash-ism findings do NOT gate the parse-error/pre-PSSA early-exit: a file using a
    # bash-ism parses cleanly under the daemon and must still get full PSScriptAnalyzer analysis,
    # so these ride the daemon merge path (below), never skipping the daemon on their own.
    $bashismFindings = $null
    try {
        if ($null -ne $parsedAst) {
            $bashismFindings = @(Find-BashIsm -Ast $parsedAst)
            if ($null -ne $bashismFindings -and $bashismFindings.Count -gt 0) {
                Write-CLog ('pre-PSSA (bash-ism) found ' + $bashismFindings.Count + ' finding(s)')
            }
        }
    } catch {
        Write-CLog ('pre-PSSA bash-ism scan threw (degrading gracefully): ' + $_.Exception.Message)
        $bashismFindings = $null
    }
    # Org policy prohibited-suppression pass (P1-5 remainder, R23=D member B, dispatch 000294):
    # flag a SuppressMessageAttribute naming an org-prohibited rule, over the SAME AST the parser
    # pre-pass produced. $OrgProhibited empty (the knob-off default) short-circuits inside
    # Find-ProhibitedSuppression itself, so this costs nothing when org policy is unset. Like the
    # compat/bash-ism passes, a prohibited suppression does NOT gate the parse-error/pre-PSSA
    # early-exit: the file still parses cleanly and must still get full PSScriptAnalyzer
    # analysis, so this rides the daemon merge path (below) alongside bashismFindings.
    $prohibitedSuppressionFindings = $null
    try {
        if ($null -ne $parsedAst -and $OrgProhibited.Count -gt 0) {
            $prohibitedSuppressionFindings = @(Find-ProhibitedSuppression -Ast $parsedAst -ProhibitedRules $OrgProhibited)
            if ($null -ne $prohibitedSuppressionFindings -and $prohibitedSuppressionFindings.Count -gt 0) {
                Write-CLog ('pre-PSSA (prohibited suppression) found ' + $prohibitedSuppressionFindings.Count + ' finding(s)')
                if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.PolicyProhibited = $prohibitedSuppressionFindings.Count }
            }
        }
    } catch {
        Write-CLog ('pre-PSSA prohibited-suppression scan threw (degrading gracefully): ' + $_.Exception.Message)
        $prohibitedSuppressionFindings = $null
    }
    # Org policy drop, surface 1 of 2 (E2.2, dispatch 000142): apply the org ExcludeRules to the
    # pre-PSSA findings BEFORE $hasPrePssa is computed. Doing it here rather than inside the
    # early-exit block below is what makes the layer coherent on this path: an org policy that
    # excludes every pre-PSSA finding on a cleanly-parsing file must not leave the early exit
    # firing on an empty set -- the file should fall through to the daemon and get full analysis,
    # exactly as if those findings had never been raised. It also means $prePssaFindings is
    # already filtered where it is merged into $diags on the daemon path below, so the pre-PSSA
    # shapes are covered on BOTH surfaces by this one statement. Parse errors are untouched: an
    # org rule list names PSScriptAnalyzer rules, and a syntax error is not a rule.
    if ($OrgExcludes.Count -gt 0 -and $null -ne $prePssaFindings -and $prePssaFindings.Count -gt 0) {
        $beforeOrg = $prePssaFindings.Count
        $prePssaFindings = @(Select-OrgPolicyFiltered -Records $prePssaFindings -OrgExclude $OrgExcludes)
        if ($prePssaFindings.Count -ne $beforeOrg) {
            Write-CLog ('org policy dropped ' + ($beforeOrg - $prePssaFindings.Count) + ' pre-PSSA finding(s)')
        }
        if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.PolicyDropped += ($beforeOrg - $prePssaFindings.Count) }
    }
    # Org severity imposition, surface 1 of 2 (Policy v2, dispatch 000289). AFTER the drop, so a
    # rule the org both excludes and overrides is dropped rather than re-stamped -- exclusion is
    # the stronger verb and stays final. $OrgSeverity empty short-circuits.
    if ($OrgSeverity.Count -gt 0 -and $null -ne $prePssaFindings -and $prePssaFindings.Count -gt 0) {
        if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.PolicyRestamped += (Measure-PolicyOverrideHits -Records $prePssaFindings -OrgSeverity $OrgSeverity) }
        $prePssaFindings = @(Set-OrgPolicySeverity -Records $prePssaFindings -OrgSeverity $OrgSeverity)
    }
    $hasParseErrors = ($null -ne $parseErrors -and $parseErrors.Count -gt 0)
    $hasPrePssa = ($null -ne $prePssaFindings -and $prePssaFindings.Count -gt 0)
    if ($hasParseErrors -or $hasPrePssa) {
        $cap = Get-PluginOptionInt 'perFileCap' 20
        # Collect all items: pre-PSSA findings first, then parse errors.
        $allItems = New-Object System.Collections.ArrayList
        if ($hasPrePssa) { foreach ($f in $prePssaFindings) { [void]$allItems.Add($f) } }
        if ($hasParseErrors) { foreach ($pe in $parseErrors) { [void]$allItems.Add($pe) } }
        $total = $allItems.Count
        $shown = if ($cap -gt 0 -and $total -gt $cap) { @($allItems[0..($cap - 1)]) } else { @($allItems.ToArray()) }
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine('PowerShell diagnostics (' + @($shown).Count + ') for ' + $path + ':')
        foreach ($item in $shown) {
            $src = [string](Get-Prop $item 'source')
            $cd = [string](Get-Prop $item 'code')
            if ($src -eq 'powershell-lsp') {
                $ln = [string](Get-Prop $item 'line'); $cl = [string](Get-Prop $item 'col')
                $m = ((Get-Prop $item 'message') -replace "[`r`n`t]", ' ').Trim()
                $lbl = if ($cd) { $src + '/' + $cd } else { $src }
                [void]$sb.AppendLine('  [Warning] line ' + $ln + ', col ' + $cl + ' -- ' + $m + ' (' + $lbl + ')')
            } else {
                $ln = [string]$item.Extent.StartLineNumber
                $cl = [string]$item.Extent.StartColumnNumber
                $m = ($item.Message -replace "[`r`n`t]", ' ').Trim()
                [void]$sb.AppendLine('  [Error] line ' + $ln + ', col ' + $cl + ' -- ' + $m + ' (parser)')
            }
        }
        if ($cap -gt 0 -and $total -gt $cap) { [void]$sb.AppendLine('  ... and ' + ($total - $cap) + ' more (per-file cap)') }
        Write-HookContext ($sb.ToString().TrimEnd())
        Write-CLog ('pre-PSSA/parse errors -> emitted ' + @($shown).Count + ' diagnostic(s); skipped daemon round-trip')
        # Dogfood capture (000039): tee the surfaced diagnostics into the local
        # append-only log. Pre-PSSA findings are captured as daemon-like records
        # (using New-CaptureRecordFromDiag with source='powershell-lsp') so the
        # corpus derivation sees them. Parse errors use the existing ParseError
        # path. Both capture blocks are wrapped and fail-safe.
        if ($hasPrePssa) {
            try {
                $capRecords = @($prePssaFindings | ForEach-Object { New-CaptureRecordFromDiag $_ })
                Add-DiagnosticCaptureEntries -File $path -Records $capRecords | Out-Null
            } catch { Write-CLog ('dogfood capture (pre-PSSA path) failed -- swallowed: ' + $_.Exception.Message) }
        }
        if ($hasParseErrors) {
            try {
                $capRecords = @($parseErrors | ForEach-Object { New-CaptureRecordFromParseError $_ })
                Add-DiagnosticCaptureEntries -File $path -Records $capRecords | Out-Null
            } catch { Write-CLog ('dogfood capture (parser path) failed -- swallowed: ' + $_.Exception.Message) }
        }
        # Track A: telemetry. Strictly after the emit; file-only; never throws.
        if ($StatsOn) {
            Write-StatsLine @{ ts = (Get-Date -Format 'o'); path = $path; ext = $ext; taken = 'pre-pssa-or-parse'
                connectMs = $null; analysisMs = $null; codeActionMs = $null; totalMs = [int]$swTotal.ElapsedMilliseconds
                records = $total; corrections = 0; cached = $false
                scopeApplied = $false; scopeTotal = $total; scopeSurfaced = @($shown).Count }
        }
        # Scan receipt (dispatch 000304): the short-circuit's findings are real, but PSScriptAnalyzer
        # never ran on this file, so the receipt it gets is PARTIAL by construction (parse-errors /
        # pre-pssa-short-circuit), never complete. The records are rebuilt with the same normalizers
        # from the same inputs the capture blocks above used, so the receipt's digest binds exactly
        # what was captured; the identity is of the bytes on disk as this client read them.
        if ($null -ne $script:ScanOutcome) {
            $script:ScanOutcome.Pass = $(if ($hasParseErrors) { 'parser' } else { 'pre-pssa' })
            $script:ScanOutcome.Status = 'ok'
            if ($hasPrePssa) { Add-ScanOutcomeReason 'pre-pssa-short-circuit' }
            $script:ScanOutcome.ClientSource = Read-ScanSourceSnapshot -Path $path -NoText
            try {
                $scanRecords = @()
                if ($hasPrePssa) { $scanRecords += @($prePssaFindings | ForEach-Object { New-CaptureRecordFromDiag $_ }) }
                if ($hasParseErrors) { $scanRecords += @($parseErrors | ForEach-Object { New-CaptureRecordFromParseError $_ }) }
                $script:ScanOutcome.Records = @($scanRecords)
            } catch { Add-ScanOutcomeReason 'client-fatal' ('short-circuit records: ' + $_.Exception.Message) }
        }
        exit 0
    }

    $pipeName = Get-DaemonPipeName -SessionId $sessionId
    Write-CLog ('requesting diagnostics for ' + $path + ' via ' + $pipeName)

    # Edit-range scoping (000019): derive the touched line range from the PostToolUse
    # tool_response (structuredPatch). Only the client sees the payload, so the range
    # is derived here and forwarded to the daemon, which filters before its cap. Any
    # failure or indeterminate patch -> $null -> the daemon scopes nothing -> whole-file
    # (fail open). scopeToEdit off -> also $null. The parser pre-pass above stays
    # UNSCOPED on purpose: a syntax error is critical and may surface off the edit.
    $touchedRanges = $null
    if ($ScopeToEdit) {
        try {
            $toolResponse = Get-Prop $payload 'tool_response'
            $touchedRanges = ConvertTo-TouchedRanges -ToolResponse $toolResponse -ContextLines $EditContextLines
        } catch {
            Write-CLog ('touched-range derivation failed (fail open to whole-file): ' + $_.Exception.Message)
            $touchedRanges = $null
        }
    }
    if ($null -ne $touchedRanges) { Write-CLog ('scoping to ' + @($touchedRanges).Count + ' touched range(s)') }
    else { Write-CLog 'whole-file (scoping off or indeterminate range)' }

    # A scan-mode request carries its request id to the daemon (dispatch 000304); '' on every edit.
    $scanRequestId = if ($null -ne $script:ScanCtx) { [string]$script:ScanCtx.RequestId } else { '' }
    $resp = Get-Diagnostics $pipeName $path $ConnectTimeoutMs $HardCapMs $cwd $touchedRanges $scanRequestId
    # $resp also carries optional telemetry fields the emit ignores (daemon-side
    # path/analysisMs/codeActionMs/recordCount/correctionCount). A null/!ok response
    # means the edit was never analyzed (unreachable/timeout) -> no stats line.
    if ($null -eq $resp) {
        # BUSY-vs-UNREACHABLE GATE (dispatch 000225). $null means "this edit got no answer"; it does
        # NOT mean "there is no daemon". There are THREE ways to reach it and only one is a missing
        # daemon:
        #   1. the connect timed out because the daemon's single pipe instance was BUSY serving
        #      another edit -- its serve loop is SERIAL, so it is not accepting while it analyzes;
        #   2. the connect SUCCEEDED and the response did not arrive within the hard cap -- the
        #      daemon is alive and still analyzing (the large-file case: its 5000 ms settle cap and
        #      this client's 5000 ms hard cap are the same number, so the client can lose the race);
        #   3. there is genuinely NO pipe -- a clean idle-TTL self-terminate, a crashed daemon, or
        #      the ~150ms pre-pipe launch sliver. THIS is the RECOVERABLE no-daemon condition.
        # Before 000225 all three relaunched. Cases 1 and 2 are live daemons, so that spawned a
        # replacement which cannot even take the pipe while the incumbent holds it (max 1 instance):
        # it died before serving, the incumbent's in-flight analysis was abandoned, and the user was
        # told the analyzer "had stopped" -- of a daemon that was working. The pipe's presence in the
        # OS namespace is what separates 1 and 2 from 3, so it is asked FIRST.
        #
        # A PERMANENT init failure still never reaches here at all: it stays UP serving 'unavailable'
        # (reachable, never $null). And a HEALTHY pass is never $null, so the warm path is untouched
        # -- neither the probe nor the relaunch runs on a clean result.
        if (Test-DaemonPipePresent -PipeName $pipeName) {
            # Cases 1 and 2: the daemon is demonstrably ALIVE. Relaunching it is never correct here
            # (a replacement cannot own the pipe while this one does), so nothing is spawned and no
            # cooldown stamp is burned -- leaving the one-relaunch-per-window budget intact for a
            # real outage. The edit still resolves honestly through the EXISTING transient
            # 'incomplete' token: "analysis did not complete -- this edit was NOT checked" is
            # precisely what happened, and it carries the right expectation (the next edit should be
            # checked), where the unreachable banners would have told the user to restart a session
            # whose analyzer is fine. No new token; never silence.
            Write-HookContext (Get-DiagnosticsStatusBanner 'incomplete' $path)
            Write-CLog 'daemon LIVE but did not answer within the cap (pipe present) -> no relaunch; emitted honest incomplete banner'
            Add-ScanOutcomeReason 'daemon-no-answer'
            exit 0
        }
        # Case 3 ONLY from here down -- the pre-000225 recoverable path, unchanged. FIRST attempt a
        # bounded silent relaunch (the same pipe-first launch session-start uses), then retry-connect
        # within the remaining hard cap. The relaunched daemon comes up pipe-first, so this edit
        # honestly gets the transient 'incomplete' if it lands during init -- ONE edit, then real
        # analysis. Recovery is SILENT only when it works; otherwise the honest banner below fires.
        $relaunch = Start-DaemonRelaunchIfRecoverable -SessionId $sessionId
        if ($relaunch.LaunchOk) {
            while ($null -eq $resp -and $swTotal.ElapsedMilliseconds -lt $HardCapMs) {
                Start-Sleep -Milliseconds 250
                $resp = Get-Diagnostics $pipeName $path $ConnectTimeoutMs $HardCapMs $cwd $touchedRanges $scanRequestId
            }
        }
        if ($null -eq $resp) {
            # Still unreachable -> the honest never-silent backstop (028, wording refined for 030).
            # NEVER silence. Two deliberately distinct cases:
            #  - relaunch fired and the daemon is still coming up (pipe not ready within the cap):
            #    do NOT say "start a new session" -- it IS being restarted; the next edit gets it.
            #  - relaunch suppressed (cooldown) / no host / spawn threw: a GENUINE could-not-restart
            #    -- "could not be restarted automatically", with a manual restart as the fallback.
            if ($relaunch.Attempted -and $relaunch.LaunchOk) {
                Write-HookContext ('PowerShell diagnostics unavailable for ' + $path + ': the analyzer had stopped (e.g. after idle) and is being restarted -- this edit was NOT checked; your next edit should be.')
                Write-CLog 'daemon unreachable -> relaunched, re-warming; emitted honest is-being-restarted banner'
            } else {
                Write-HookContext ('PowerShell diagnostics unavailable for ' + $path + ': the analyzer was not reachable and could not be restarted automatically -- this edit was NOT checked. Start a new session to restart it.')
                Write-CLog ('daemon unreachable -> not recovered (attempted=' + $relaunch.Attempted + ' launchOk=' + $relaunch.LaunchOk + '); emitted honest could-not-restart banner')
            }
            Add-ScanOutcomeReason 'daemon-unreachable'
            exit 0
        }
        Write-CLog ('auto-relaunch recovered a reachable daemon (status=' + [string](Get-Prop $resp 'status') + ')')
        # fall through: $resp now carries the relaunched daemon's status (transient 'incomplete'
        # during its init window, or a settled pass) -- rendered by the existing status path below.
    }
    if (-not (Get-Prop $resp 'ok')) {
        Write-CLog ('daemon error: ' + [string](Get-Prop $resp 'error'))
        Add-ScanOutcomeReason 'daemon-refused' ([string](Get-Prop $resp 'error'))
        exit 0
    }

    $diags = @(Get-Prop $resp 'diagnostics')
    $omitted = [int](Get-Prop $resp 'omitted')
    # Merge pre-PSSA (non-ASCII smuggling) findings into the diagnostics stream
    # (dispatch 000060). These are client-side byte-level findings, independent of
    # the daemon. They appear alongside daemon diagnostics; the existing rendering
    # loop handles their source/code/severity fields correctly.
    if ($null -ne $prePssaFindings -and $prePssaFindings.Count -gt 0) {
        $diags = @($prePssaFindings) + @($diags)
    }
    # Merge pre-PSSA compat (PS7-only syntax) findings into the diagnostics stream (dispatch
    # 000096). These are client-side AST findings, independent of the daemon; they ride here
    # (not the early-exit) so a 7-only-syntax file still gets full daemon analysis. They
    # appear alongside daemon diagnostics; the existing render + dogfood-capture loop below
    # handles their source/code/severity fields, exactly like the non-ASCII findings.
    if ($null -ne $compatFindings -and $compatFindings.Count -gt 0) {
        $diags = @($compatFindings) + @($diags)
    }
    # Merge pre-PSSA bash-ism findings into the diagnostics stream (dispatch 000097). Same as
    # the 000096 compat findings: client-side AST findings, independent of the daemon, riding
    # the merge path (not the early-exit) so a bash-ism file still gets full daemon analysis.
    # They appear alongside daemon diagnostics; the existing render + dogfood-capture loop below
    # handles their source/code/severity fields, exactly like the non-ASCII and compat findings.
    if ($null -ne $bashismFindings -and $bashismFindings.Count -gt 0) {
        $diags = @($bashismFindings) + @($diags)
    }
    if ($null -ne $prohibitedSuppressionFindings -and $prohibitedSuppressionFindings.Count -gt 0) {
        $diags = @($prohibitedSuppressionFindings) + @($diags)
    }
    # Project findings (PL-6, dispatch 000062): merge manifest-consistency findings from
    # the daemon's module surface cache into the diagnostics stream. Uses the same
    # `powershell-lsp` source label. Non-determinate findings (wildcard/dynamic/dot-source)
    # carry an _indeterminate flag and are rendered as prose notes instead of diagnostics.
    # $indeterminateMsg MUST be initialized unconditionally here: it is read below at the
    # status/banner stage (the 'Project intelligence:' note), which runs on EVERY file. Under
    # Set-StrictMode -Version Latest + $ErrorActionPreference='Stop' (top of this script),
    # reading it unset is a TERMINATING error that aborts the emit before any diagnostic is
    # surfaced -- which silently wiped the whole diagnostics path for every file without
    # indeterminate project findings (i.e. every non-module file). Same init-then-guard idiom
    # as $prePssaFindings above. $null = no indeterminate shape (the guard short-circuits).
    $indeterminateMsg = $null
    # Filter nulls: @(Get-Prop ...) on an ABSENT property yields @($null) -- a one-element
    # array holding a single $null -- because the daemon omits projectFindings entirely for
    # every non-module file (no manifest in scope). Left unfiltered that lone $null has
    # Count 1, so the block below runs; Get-Prop on $null returns $null so it reads as
    # "determinate" and gets prepended to $diags as a phantom all-empty diagnostic, surfaced
    # and dogfood-captured on EVERY edit. Filtering makes an absent property an empty set.
    $projectFinds = @(@(Get-Prop $resp 'projectFindings') | Where-Object { $null -ne $_ })
    if ($projectFinds.Count -gt 0) {
        $determinate = @($projectFinds | Where-Object { -not [bool](Get-Prop $_ '_indeterminate') })
        $indeterminate = @($projectFinds | Where-Object { [bool](Get-Prop $_ '_indeterminate') })
        if ($determinate.Count -gt 0) { $diags = @($determinate) + @($diags) }
        if ($indeterminate.Count -gt 0) {
            $indeterminateMsg = @($indeterminate | ForEach-Object { [string](Get-Prop $_ 'message') })
        }
    }
    # Org policy drop, surface 2 of 2 (E2.2, dispatch 000142): THE FINAL SUBTRACTIVE PASS over
    # the settled diagnostics stream. Deliberately placed after EVERY merge above (daemon
    # diagnostics, pre-PSSA, compat, bash-ism, project findings) and before the render loop,
    # Write-HookContext, and Add-DiagnosticCaptureEntries below -- so one statement covers the
    # live surface, the dogfood capture, and the SARIF scan (which runs this client per file),
    # and no path can re-add a dropped record. This is where "org wins for excludes" is actually
    # enforced: the daemon has already applied the repo-local settings and the ruleInclude knob,
    # so anything a local include put on the surface is still subject to the org's drop.
    # $OrgExcludes empty (the default) short-circuits, leaving $diags untouched.
    if ($OrgExcludes.Count -gt 0 -and $diags.Count -gt 0) {
        $beforeOrg = $diags.Count
        $diags = @(Select-OrgPolicyFiltered -Records $diags -OrgExclude $OrgExcludes)
        if ($diags.Count -ne $beforeOrg) {
            Write-CLog ('org policy dropped ' + ($beforeOrg - $diags.Count) + ' diagnostic(s)')
        }
        if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.PolicyDropped += ($beforeOrg - $diags.Count) }
    }
    # Org severity imposition, surface 2 of 2 (Policy v2, dispatch 000289). Same final position
    # as the drop above and immediately after it, so this one statement covers the live surface,
    # the dogfood capture and the SARIF scan exactly as the drop does -- and so no local include
    # path can put the severity back. $OrgSeverity empty short-circuits, leaving $diags untouched.
    if ($OrgSeverity.Count -gt 0 -and $diags.Count -gt 0) {
        if ($null -ne $script:ScanOutcome) { $script:ScanOutcome.PolicyRestamped += (Measure-PolicyOverrideHits -Records $diags -OrgSeverity $OrgSeverity) }
        $diags = @(Set-OrgPolicySeverity -Records $diags -OrgSeverity $OrgSeverity)
    }
    # Closed-loop agentic correction (dispatch 000061): the daemon's additive cleared[]/
    # stillPresent[] lifecycle fields. Init-then-guard + null-filter, exactly like $projectFinds
    # above -- @(Get-Prop ...) on an ABSENT property is @($null) (Count 1, a lone $null), which
    # left unfiltered would make the render loop dereference $null and (under StrictMode +
    # ErrorActionPreference=Stop) abort the whole emit on every edit with no lifecycle event
    # (the 000062 read-before-assign / @($null) phantom class). Filtering makes absent == empty.
    $clearedItems = @(@(Get-Prop $resp 'cleared') | Where-Object { $null -ne $_ })
    $stillPresentItems = @(@(Get-Prop $resp 'stillPresent') | Where-Object { $null -ne $_ })
    # Reference surfacing (dispatch 000128): the daemon's additive referenceFindings -- bare per-function
    # facts (referenced-by-N / exported / defined-in) computed from the session workspace index. Init-then-
    # guard + null-filter, exactly like $projectFinds above: @(Get-Prop ...) on an ABSENT property is
    # @($null) (Count 1, a lone $null), which left unfiltered would dereference $null in the render loop and
    # (under StrictMode + ErrorActionPreference=Stop) abort the whole emit on every edit with the knob off.
    # Filtering makes an absent property an empty set -> the surface is byte-identical when off / not ready.
    $refFinds = @(@(Get-Prop $resp 'referenceFindings') | Where-Object { $null -ne $_ })
    # Analysis status (dispatch 000022/000024): '' / 'ok' = a clean, settled pass (behave
    # exactly as before); 'incomplete' = the pass did NOT settle (this edit was not checked);
    # 'degraded' = a settled but parser-only pass (PSScriptAnalyzer unavailable); 'unavailable'
    # = the PSES bundle never bootstrapped at first start (install incomplete -- 000024). The
    # non-clean banners ride the SAME additionalContext channel as the diagnostics, so the user
    # sees them inline -- "could not analyze", "fewer rules", and "not installed" never look
    # like "analyzed, found nothing." A clean pass adds NOTHING, so the warm output is unchanged.
    $status = [string](Get-Prop $resp 'status')
    # Scan receipt (dispatch 000304): the daemon answered, so this request ran the PSScriptAnalyzer
    # pass. Whether the receipt can be COMPLETE is not decided here -- New-ScanReceipt derives it from
    # the daemon's binding (request id echo, analyzed path, consumed-bytes SHA-256, settle, analyzer
    # availability) and from the per-file cap and scope this answer reports.
    if ($null -ne $script:ScanOutcome) {
        $script:ScanOutcome.Pass = 'pssa'
        $script:ScanOutcome.Status = $(if ([string]::IsNullOrWhiteSpace($status)) { 'ok' } else { $status })
        $script:ScanOutcome.Binding = Get-Prop $resp 'analysis'
        $script:ScanOutcome.Omitted = $omitted
        $script:ScanOutcome.ScopeApplied = [bool](Get-Prop $resp 'scopeApplied')
        $script:ScanOutcome.AnalysisMs = [int](Get-Prop $resp 'analysisMs')
    }

    # Format-on-edit APPLY suppression flag (000099): set true only when a real apply WROTE the file
    # this turn. Initialized here (StrictMode-safe) and read below to suppress the now-stale pre-apply
    # diagnostics from both the surface and the dogfood capture. Stays false for off/suggest.
    $applyModified = $false

    # Build the feedback block. The diagnostics rendering is byte-identical to before;
    # 'degraded' leads with its banner then still lists any parser-only findings, and
    # 'incomplete' (no trustworthy findings) renders the banner alone. A clean 0-diagnostic
    # edit produces an empty block and emits nothing -- exactly as before -- but it IS still
    # an analyzed edit, so it gets a stats line below.
    $sb = New-Object System.Text.StringBuilder
    if ($status -eq 'degraded') { [void]$sb.AppendLine((Get-DiagnosticsStatusBanner 'degraded' $path)) }
    # Project intelligence note (PL-6, dispatch 000062): indeterminate shape message
    # rendered as a separate note before any diagnostic findings.
    if ($null -ne $indeterminateMsg -and $indeterminateMsg.Count -gt 0) {
        [void]$sb.AppendLine('Project intelligence: ' + ($indeterminateMsg -join '; '))
    }
    if ($diags.Count -gt 0) {
        # Rule rationales (dispatch 000121): a static "why this rule matters" line, ADDITIVE prose
        # on this same channel. Loaded ONLY when there is at least one finding, so a clean file
        # never even reads the table and its emit stays byte-identical. An absent or unparseable
        # table yields an empty lookup -- findings then render exactly as before (graceful degrade).
        # $renderedRules carries the per-rule dedup state for THIS file: a rule's rationale is
        # rendered once, at its first finding, however many times it fires.
        $rationales = Import-RuleRationales
        $renderedRules = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::Ordinal)
        [void]$sb.AppendLine('PowerShell diagnostics (' + $diags.Count + ') for ' + $path + ':')
        foreach ($d in $diags) {
            $sev = [string](Get-Prop $d 'severity')
            $line = [string](Get-Prop $d 'line')
            $col = [string](Get-Prop $d 'col')
            $src = [string](Get-Prop $d 'source')
            $code = [string](Get-Prop $d 'code')
            $msg = [string](Get-Prop $d 'message')
            $hasCode = $code -and ($code -ne '0')
            $label = if ($hasCode -and $src) { $src + '/' + $code } elseif ($src) { $src } else { 'parser' }
            [void]$sb.AppendLine('  [' + $sev + '] line ' + $line + ', col ' + $col + ' -- ' + $msg + ' (' + $label + ')')
            # The rationale is about the RULE, so it precedes the per-finding fix and renders only
            # on this rule's FIRST finding. A code with no table entry adds nothing.
            $why = Get-RationaleForCode -Code $code -Table $rationales -Rendered $renderedRules
            if (-not [string]::IsNullOrWhiteSpace($why)) { [void]$sb.AppendLine('      why: ' + $why) }
            # Track C: surface the PSSA suggested fix (replacement text) when present.
            # Surface-only -- the model applies it; the hook never writes files. Q3:
            # primary correction plus a count of any further alternatives.
            $corr = [string](Get-Prop $d 'correction')
            if (-not [string]::IsNullOrWhiteSpace($corr)) {
                $corrCount = [int](Get-Prop $d 'correctionCount')
                $corrLine = ($corr -replace "[`r`n`t]", ' ').Trim()
                $more = if ($corrCount -gt 1) { ' (and ' + ($corrCount - 1) + ' more)' } else { '' }
                [void]$sb.AppendLine('      fix: ' + $corrLine + $more)
            }
        }
        if ($omitted -gt 0) { [void]$sb.AppendLine('  ... and ' + $omitted + ' more (per-file cap)') }
    } elseif ($status -eq 'incomplete' -or $status -eq 'unavailable') {
        # 000022 'incomplete' (transient non-settle) and 000024 'unavailable' (install
        # incomplete) both render their banner ALONE when there are no trustworthy findings.
        # The primitive owns the wording; pass $status so each renders its distinct message --
        # a broken install ('unavailable') never reads as a retryable miss ('incomplete').
        [void]$sb.AppendLine((Get-DiagnosticsStatusBanner $status $path))
    }
    # Closed-loop agentic correction note (dispatch 000061): the cleared / still-present lifecycle
    # signal in its OWN labelled section, kept VISIBLY DISTINCT from the diagnostics block so the
    # agent never confuses a lifecycle signal with a correctness finding. CLEARED is a positive
    # confirmation and may fire on a now-clean file (no diagnostics block at all); STILL-PRESENT
    # escalates a finding the edit did not clear, bounded at K=2 attempts then ONE neutral downgrade
    # then silence. The daemon only emits these on a fresh, settled, ok pass, so they never co-occur
    # with an incomplete/unavailable banner. Absent (the common case) -> nothing added -> byte-identical.
    if ($clearedItems.Count -gt 0 -or $stillPresentItems.Count -gt 0) {
        [void]$sb.AppendLine('Correction check (since your last edit):')
        foreach ($c in $clearedItems) {
            $cr = [string](Get-Prop $c 'ruleId')
            $cm = ((Get-Prop $c 'message') -replace "[`r`n`t]", ' ').Trim()
            $crLbl = if ($cr) { $cr } else { 'finding' }
            [void]$sb.AppendLine('  resolved: ' + $crLbl + ' cleared after your last edit -- ' + $cm)
        }
        foreach ($s in $stillPresentItems) {
            $sr = [string](Get-Prop $s 'ruleId')
            $sl = [string](Get-Prop $s 'line')
            $sm = ((Get-Prop $s 'message') -replace "[`r`n`t]", ' ').Trim()
            $sa = [int](Get-Prop $s 'attempts')
            $sd = [bool](Get-Prop $s 'downgraded')
            $srLbl = if ($sr) { $sr } else { 'finding' }
            if ($sd) {
                [void]$sb.AppendLine('  still present: ' + $srLbl + ' at line ' + $sl + ' unchanged after ' + $sa + ' edits -- ' + $sm)
            } else {
                [void]$sb.AppendLine('  still present: ' + $srLbl + ' at line ' + $sl + ' not resolved by your edit (attempt ' + $sa + ' of 2) -- ' + $sm)
            }
        }
    }
    # Reference surfacing note (PL-6, dispatch 000128): bare per-function facts in their OWN labelled
    # 'References:' section, kept visibly distinct from diagnostics -- these are FACTS, not defects (no
    # "fix" attaches). The daemon pre-renders each fact's message (deduped per function, ordered by name);
    # the client only prints them. Absent (knob off, index not ready, or nothing provable) -> nothing added
    # -> byte-identical. Placed after diagnostics + the correction check so facts never sit above findings.
    if ($refFinds.Count -gt 0) {
        [void]$sb.AppendLine('References:')
        foreach ($rf in $refFinds) {
            $rm = ((Get-Prop $rf 'message') -replace "[`r`n`t]", ' ').Trim()
            if (-not [string]::IsNullOrWhiteSpace($rm)) { [void]$sb.AppendLine('  ' + $rm) }
        }
    }
    # Format-on-edit SUGGESTION (000059, PL-8): a SEPARATE warm round-trip, gated on the knob and
    # appended AFTER the diagnostics block. When the knob is off (the default) this block does not
    # run, so the emitted context is byte-for-byte identical to the pre-000059 behavior -- the
    # diagnostics surface is unchanged. Fully wrapped and fail-safe: any failure logs and surfaces
    # nothing (the hook still exits 0; the file is NEVER modified). Reaching here means the daemon
    # answered diagnostics (reachable); the parser-pre-pass early-exit path above never runs format
    # (a syntax error takes precedence and an unparseable file is not formatted).
    if ($FormatMode -eq 'suggest') {
        try {
            $fmtResp = Get-FormatResponse $pipeName $path $ConnectTimeoutMs $HardCapMs $cwd
            if ($null -ne $fmtResp -and [bool](Get-Prop $fmtResp 'ok') -and
                [string](Get-Prop $fmtResp 'formatStatus') -eq 'ok' -and [bool](Get-Prop $fmtResp 'changed')) {
                $fmtBlock = Format-FormattingSuggestionBlock `
                    -Path $path -Diff ([string](Get-Prop $fmtResp 'diff')) `
                    -Removed ([int](Get-Prop $fmtResp 'removed')) -Added ([int](Get-Prop $fmtResp 'added')) `
                    -Truncated ([bool](Get-Prop $fmtResp 'truncated')) -SettingsPath ([string](Get-Prop $fmtResp 'settingsPath'))
                if (-not [string]::IsNullOrEmpty($fmtBlock)) {
                    if ($sb.Length -gt 0) { [void]$sb.AppendLine() }   # blank line separating from diagnostics
                    [void]$sb.AppendLine($fmtBlock)
                    Write-CLog 'format-on-edit: surfaced a formatting suggestion'
                }
            } elseif ($null -ne $fmtResp) {
                Write-CLog ('format-on-edit: no suggestion (formatStatus=' + [string](Get-Prop $fmtResp 'formatStatus') +
                    ' changed=' + [string](Get-Prop $fmtResp 'changed') + ')')
            }
        } catch {
            Write-CLog ('format-on-edit suggestion failed (degrading, no surface): ' + $_.Exception.Message)
        }
    }
    elseif ($FormatMode -eq 'apply') {
        # Format-on-edit APPLY (000099): request the daemon's GUARDED write-back. Fully wrapped and
        # fail-safe -- any failure logs and surfaces nothing beyond what already rendered; the hook
        # still exits 0; the CLIENT never writes the file (the daemon does, guarded). Three outcomes:
        #   applied       -> the file WAS written. The diagnostics rendered above are PRE-apply (their
        #                    line numbers may have shifted, OQ2), so SUPPRESS them: rebuild the surface
        #                    as [any analysis-health banner] + the visibly-distinct WAS-MODIFIED block
        #                    (which tells the agent to re-read). No re-derive round-trip -- the agent's
        #                    next edit re-checks the file, and the 000061 lifecycle is not double-diffed.
        #   apply-aborted -> the file was NOT touched (a stale-write guard trip, mixed EOL, a UTF-16
        #                    file, or a write error). The rendered diagnostics stand; append the
        #                    suggest-shaped fallback with the honest reason (only when there is a diff).
        #   ok / other    -> no change (no write) or a degrade: surface nothing extra (like suggest).
        try {
            $fmtResp = Get-FormatResponse $pipeName $path $ConnectTimeoutMs $HardCapMs $cwd $true
            if ($null -ne $fmtResp -and [bool](Get-Prop $fmtResp 'ok')) {
                $fst = [string](Get-Prop $fmtResp 'formatStatus')
                if ($fst -eq 'applied') {
                    $applyModified = $true
                    $applyBlock = Format-FormattingAppliedBlock `
                        -Path $path -Diff ([string](Get-Prop $fmtResp 'diff')) `
                        -Removed ([int](Get-Prop $fmtResp 'removed')) -Added ([int](Get-Prop $fmtResp 'added')) `
                        -Truncated ([bool](Get-Prop $fmtResp 'truncated')) -SettingsPath ([string](Get-Prop $fmtResp 'settingsPath'))
                    # Suppress the stale pre-apply diagnostics: rebuild from scratch, preserving only
                    # the analysis-health banner (which carries no line numbers) so a 'PSES did not
                    # start' signal is not lost on the apply turn.
                    $sb = New-Object System.Text.StringBuilder
                    if ($status -and $status -ne 'ok') {
                        $applyBanner = Get-DiagnosticsStatusBanner $status $path
                        if (-not [string]::IsNullOrEmpty($applyBanner)) { [void]$sb.AppendLine($applyBanner) }
                    }
                    if (-not [string]::IsNullOrEmpty($applyBlock)) {
                        if ($sb.Length -gt 0) { [void]$sb.AppendLine() }
                        [void]$sb.AppendLine($applyBlock)
                    }
                    Write-CLog 'format-on-edit: APPLIED formatting (file modified on disk; suppressed stale pre-apply diagnostics)'
                } elseif ($fst -eq 'apply-aborted') {
                    if ([bool](Get-Prop $fmtResp 'changed')) {
                        $fbBlock = Format-FormattingApplyAbortedBlock `
                            -Path $path -Diff ([string](Get-Prop $fmtResp 'diff')) `
                            -Removed ([int](Get-Prop $fmtResp 'removed')) -Added ([int](Get-Prop $fmtResp 'added')) `
                            -Truncated ([bool](Get-Prop $fmtResp 'truncated')) -SettingsPath ([string](Get-Prop $fmtResp 'settingsPath')) `
                            -Reason ([string](Get-Prop $fmtResp 'error'))
                        if (-not [string]::IsNullOrEmpty($fbBlock)) {
                            if ($sb.Length -gt 0) { [void]$sb.AppendLine() }
                            [void]$sb.AppendLine($fbBlock)
                            Write-CLog ('format-on-edit: apply aborted (' + [string](Get-Prop $fmtResp 'error') + '); surfaced suggest fallback')
                        }
                    } else {
                        Write-CLog ('format-on-edit: apply aborted, no change to suggest (' + [string](Get-Prop $fmtResp 'error') + ')')
                    }
                } else {
                    Write-CLog ('format-on-edit apply: no action (formatStatus=' + $fst +
                        ' changed=' + [string](Get-Prop $fmtResp 'changed') + ')')
                }
            } elseif ($null -ne $fmtResp) {
                Write-CLog 'format-on-edit apply: response not ok'
            }
        } catch {
            Write-CLog ('format-on-edit apply failed (degrading, no surface): ' + $_.Exception.Message)
        }
    }
    $context = $sb.ToString().TrimEnd()

    if (-not [string]::IsNullOrEmpty($context)) {
        Write-HookContext $context
        Write-CLog ('emitted ' + $diags.Count + ' diagnostic(s)' + $(if ($status -and $status -ne 'ok') { ' [status=' + $status + ']' } else { '' }))
    } else {
        Write-CLog 'no diagnostics'
    }

    # Dogfood capture (000039): tee the surfaced daemon diagnostics into the local
    # append-only log. STRICTLY after the emit, fully wrapped, and piped to Out-Null -- it
    # can never alter, reorder, delay, or gate the surface above or the exit 0 below (the
    # invisible-side-channel fence). $diags is the exact (already scoped + capped) set
    # surfaced to Claude; every occurrence is logged (no capture-time dedup). Only diagnostic
    # OCCURRENCES are captured -- a status-only banner (incomplete/unavailable) is not one. On a real
    # apply (000099) the pre-apply diagnostics were SUPPRESSED (stale line numbers), so they are not
    # captured either -- the dogfood log records only what was actually surfaced to Claude.
    if ($diags.Count -gt 0 -and -not $applyModified) {
        try {
            $capRecords = @($diags | ForEach-Object { New-CaptureRecordFromDiag $_ })
            Add-DiagnosticCaptureEntries -File $path -Records $capRecords | Out-Null
        } catch { Write-CLog ('dogfood capture (daemon path) failed -- swallowed: ' + $_.Exception.Message) }
    }
    # Scan receipt (dispatch 000304): the receipt vouches for exactly the records captured above --
    # the same normalizer over the same surfaced set -- so a capture write that silently failed shows
    # up at the scanner as diagnostics-mismatch instead of as zero findings. An apply turn captured
    # nothing and never certifies (formatter-active); scan mode forces the mode off, so it cannot occur.
    if ($null -ne $script:ScanOutcome) {
        if ($applyModified) { Add-ScanOutcomeReason 'formatter-active' }
        elseif ($diags.Count -gt 0) {
            try { $script:ScanOutcome.Records = @($diags | ForEach-Object { New-CaptureRecordFromDiag $_ }) }
            catch { Add-ScanOutcomeReason 'client-fatal' ('receipt records: ' + $_.Exception.Message) }
        }
    }

    # Track A: one best-effort JSONL line for this analyzed edit (cache-hit or
    # daemon-analyze). File-only, wrapped, emits nothing to stdout -> the feedback
    # above is byte-identical whether stats are on or off. records/corrections are
    # the daemon's analyzer-output counts (pre client-side filter/cap).
    if ($StatsOn) {
        Write-StatsLine @{ ts = (Get-Date -Format 'o'); path = $path; ext = $ext
            taken = [string](Get-Prop $resp 'path'); connectMs = $script:StatConnectMs
            analysisMs = [int](Get-Prop $resp 'analysisMs'); codeActionMs = [int](Get-Prop $resp 'codeActionMs')
            totalMs = [int]$swTotal.ElapsedMilliseconds
            records = [int](Get-Prop $resp 'recordCount'); corrections = [int](Get-Prop $resp 'correctionCount')
            cached = [bool](Get-Prop $resp 'cached')
            scopeApplied = [bool](Get-Prop $resp 'scopeApplied'); scopeTotal = [int](Get-Prop $resp 'scopeTotal'); scopeSurfaced = [int](Get-Prop $resp 'scopeSurfaced') }
    }
    exit 0
}
catch {
    Write-CLog ('FATAL (fail-safe, exit 0): ' + $_.Exception.Message)
    Add-ScanOutcomeReason 'client-fatal' $_.Exception.Message
    exit 0
}
finally {
    # Scan receipt (dispatch 000304): written HERE, so every exit above -- the clean pass, each
    # fail-safe exit, the FATAL catch -- leaves exactly one receipt saying what actually happened. A
    # finally runs on `exit` in both hosts. Nothing here touches stdout or the exit code: the receipt
    # is a file, and a failure to produce or write it is logged and leaves NO receipt, which the
    # scanner reads as receipt-missing -- never as a clean file. Interactive edits skip this entirely.
    if ($null -ne $script:ScanCtx -and $null -ne $script:ScanOutcome) {
        try {
            $o = $script:ScanOutcome
            $scanElapsedMs = 0
            $swVar = Get-Variable -Name 'swTotal' -Scope Script -ErrorAction SilentlyContinue
            if ($null -ne $swVar -and $null -ne $swVar.Value) { $scanElapsedMs = [int]$swVar.Value.ElapsedMilliseconds }
            # The client's policy adjudication record (dispatch 000305, B1): the identity of the policy
            # object this process applied -- computed from that object, not from a second read -- the
            # mode it ran under, and what the policy did to this file's findings. A failure to build it
            # leaves the receipt's policy 'unbound', which a managed scan refuses to certify.
            $policyEvidence = $null
            try {
                $clientResolution = New-PolicyResolution -Policy $OrgPolicy -Path $OrgPolicyKnob -Source 'knob' `
                    -Warning $OrgPolicyWarning -Reason $OrgPolicyReason
                $policyEvidence = New-PolicyAdjudicationEvidence -Resolution $clientResolution -Path $OrgPolicyKnob `
                    -Mode ([string]$PolicyMode) -FailClosed ([bool]$PolicyFailClosed) -Dropped ([int]$o.PolicyDropped) `
                    -Restamped ([int]$o.PolicyRestamped) -ProhibitedFlagged ([int]$o.PolicyProhibited)
            } catch {
                Write-CLog ('scan policy evidence could not be built (the receipt carries none): ' + $_.Exception.Message)
                $policyEvidence = $null
            }
            $scanReceipt = New-ScanReceipt -RequestId ([string]$script:ScanCtx.RequestId) -File ([string]$o.File) `
                -Pass ([string]$o.Pass) -Status ([string]$o.Status) -Binding $o.Binding -Omitted ([int]$o.Omitted) `
                -ScopeApplied ([bool]$o.ScopeApplied) -AnalysisMs ([int]$o.AnalysisMs) -ClientSource $o.ClientSource `
                -Records @($o.Records) -FormatMode ([string]$FormatMode) -ElapsedMs $scanElapsedMs `
                -Reasons @($o.Reasons.ToArray()) -Detail ([string]$o.Detail) -PolicyEvidence $policyEvidence
            if (Write-ScanReceipt -Path ([string]$script:ScanCtx.ReceiptPath) -Receipt $scanReceipt) {
                Write-CLog ('scan receipt written: ' + [string]$scanReceipt['completeness'] + ' (' + (@($scanReceipt['reasons']) -join ',') + ')')
            } else {
                Write-CLog 'scan receipt NOT written (the scan will read this file as not analyzed)'
            }
        } catch {
            Write-CLog ('scan receipt could not be produced (the scan will read this file as not analyzed): ' + $_.Exception.Message)
        }
    }
}
