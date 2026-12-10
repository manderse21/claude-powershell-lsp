#Requires -Version 5.1

# session-start.ps1 -- SessionStart hook. Orchestrates the warm-path bring-up:
#   1. ensure-pses   (idempotent PSES bootstrap, pinned tag)
#   2. ensure-pssa   (idempotent PSScriptAnalyzer vendor, pinned version)
#   3. log sweep     (keep-last-N per rolling log family)
#   4. reap          (kill OUR stale daemons; recorded pids only, verified)
#   5. launch        (exactly one daemon for this session id)
#
# stdout is silent (the hook contract does not want chatter at SessionStart); all
# output goes to CLAUDE_PLUGIN_DATA/logs. Fail-safe: never throw to stdout.
#
# Author: Mike Andersen / powershell-lsp plugin.

param(
    [string] $PreferredHost = 'pwsh',
    [int] $KeepLastN = 10,
    # Forwarded to the daemon (Stage 4 userConfig knobs).
    [string] $SeverityThreshold = 'Hint',
    [string] $RuleInclude = '',
    [string] $RuleExclude = '',
    [int] $DebounceMs = 150,
    [int] $IdleTtlMin = 30,
    [int] $PerFileCap = 20,
    [string] $SettingsPath = '',
    [string] $Ruleset = 'pses-default',
    [string] $ModuleAwareness = 'off',
    [string] $ReferenceSurfacing = 'off',
    # requiredRules (P1-5 remainder, dispatch 000294): the SAME 'orgPolicy' knob lsp-client.ps1
    # already reads client-side, now ALSO forwarded to the daemon at launch. Empty default keeps
    # the launch byte-identical to pre-000294.
    [string] $OrgPolicyPath = '',
    # Daemon settle cap (ms) -- forwarded to the daemon's MaxWaitMs (dispatch 000133). INTERNAL, NOT a
    # userConfig knob: it is NOT self-sourced from CLAUDE_PLUGIN_OPTION_* below, so it adds no CONTRACT
    # surface. 0 (the default) forwards nothing, so the daemon keeps its own 5000 default and the real
    # SessionStart hook launch is byte-identical to pre-000133. Only the scan's Start-ScanDaemon passes a
    # raised value (as an explicit arg, the -PreferredHost precedent), giving the SCAN daemon more room to
    # settle its largest files without touching in-agent edit latency (option B).
    [int] $MaxWaitMs = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')
# 000038 (000032 L3): the security-block classifier that turns a generic bootstrap
# 'unavailable' into a NAMED, actionable banner. Wrapped so a missing/partial install
# degrades to the generic banner (the call site below also falls back) rather than
# breaking SessionStart bring-up -- the 000026 fail-safe spine stays intact.
try { . (Join-Path $PSScriptRoot 'lib/security-classifier.ps1') } catch { }

# v1.1.1: the SessionStart hook no longer passes userConfig as -Args -- the
# ${user_config.*} substitution refused to launch the hook on CC v2.1.167 when any
# option was unset. Self-source each knob from the exported CLAUDE_PLUGIN_OPTION_*
# env var, falling back to the param default above. An explicit arg (e.g. the test
# harness's -PreferredHost) still wins, since it sets the value we fall back to.
$PreferredHost     = Get-PluginOption    'ps_host'           $PreferredHost
$SeverityThreshold = Get-PluginOption    'severityThreshold' $SeverityThreshold
$RuleInclude       = Get-PluginOption    'ruleInclude'       $RuleInclude
$RuleExclude       = Get-PluginOption    'ruleExclude'       $RuleExclude
$KeepLastN         = Get-PluginOptionInt 'keepLastN'         $KeepLastN
$DebounceMs        = Get-PluginOptionInt 'debounceMs'        $DebounceMs
$IdleTtlMin        = Get-PluginOptionInt 'idleTtlMin'        $IdleTtlMin
$PerFileCap        = Get-PluginOptionInt 'perFileCap'        $PerFileCap
$SettingsPath      = Get-PluginOption    'settingsPath'       $SettingsPath
$Ruleset           = Get-PluginOption    'ruleset'            $Ruleset
$OrgPolicyPath     = Get-PluginOption    'orgPolicy'          $OrgPolicyPath
# Canonicalize the moduleAwareness knob here (off|suggest); the daemon receives the canonical value
# and Start-PsesDaemonDetached passes it ONLY when 'suggest' (byte-identical default launch otherwise).
$ModuleAwareness   = ConvertTo-ModuleAwarenessMode (Get-PluginOption 'moduleAwareness' $ModuleAwareness)
# Canonicalize the referenceSurfacing knob here (off|counts); passed ONLY when 'counts' (dispatch 000128).
$ReferenceSurfacing = ConvertTo-ReferenceSurfacingMode (Get-PluginOption 'referenceSurfacing' $ReferenceSurfacing)

$logDir = Get-LogDir
$sessionDir = Get-SessionDir
try {
    New-ContainedDirectory -Path $logDir
    New-ContainedDirectory -Path $sessionDir
} catch { }
$startLog = Join-Path $logDir 'session-start.log'
function Write-SLog([string]$m) {
    try { ('[' + (Get-Date -Format 'o') + '] ' + $m) | Out-File -FilePath $startLog -Append -Encoding ascii } catch { }
}

function Write-SessionStartContext([string]$Context) {
    # 000024 (closes audit #1 surface-half): surface a bootstrap failure to the user at
    # SessionStart via the SAME hookSpecificOutput.additionalContext channel the PostToolUse
    # diagnostics ride. Emitted to stdout ONLY on a bootstrap failure -- the healthy path
    # writes nothing here, so its output stays byte-identical to before. The daemon ALSO comes
    # up serving 'unavailable' so the first edit re-surfaces the banner; this is the earlier,
    # at-startup half of the same never-silent guarantee.
    $out = @{ hookSpecificOutput = @{ hookEventName = 'SessionStart'; additionalContext = $Context } }
    ($out | ConvertTo-Json -Depth 6 -Compress)
}

function Get-SessionIdFromStdin {
    try {
        $raw = Get-StdinText
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        $obj = $raw | ConvertFrom-Json
        return [string](Get-Prop $obj 'session_id')
    } catch { return $null }
}

function Invoke-LogSweep([int]$keep, [string]$dir = '') {
    # Rolling families carry a -yyyyMMdd-HHmmss-fff stamp; group by the stem and
    # keep the newest N of each. Single append logs (one file) are untouched.
    #
    # T6.4: the directory is now a PARAMETER (defaulting to $logDir, so the existing call site
    # is behaviour-identical) so the same sweep also bounds the capture log's rotated family
    # under Get-DogfoodDir. One retention policy, two directories -- not a second policy.
    try {
        $sweepDir = $dir
        if ([string]::IsNullOrWhiteSpace($sweepDir)) { $sweepDir = $logDir }
        if ([string]::IsNullOrWhiteSpace($sweepDir) -or -not (Test-Path -LiteralPath $sweepDir)) { return }
        $items = Get-ChildItem -LiteralPath $sweepDir -Force -ErrorAction SilentlyContinue
        $groups = @{}
        foreach ($it in $items) {
            $stem = [System.Text.RegularExpressions.Regex]::Replace($it.Name, '-\d{8}-\d{6}-\d{3}', '-STAMP')
            if ($stem -eq $it.Name) { continue }  # not a stamped family member
            if (-not $groups.ContainsKey($stem)) { $groups[$stem] = @() }
            $groups[$stem] += $it
        }
        foreach ($stem in $groups.Keys) {
            $sorted = @($groups[$stem] | Sort-Object LastWriteTime -Descending)
            if ($sorted.Count -le $keep) { continue }
            foreach ($old in $sorted[$keep..($sorted.Count - 1)]) {
                try { Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue } catch { }
            }
            Write-SLog ('swept family ' + $stem + ': removed ' + ($sorted.Count - $keep))
        }
    } catch { Write-SLog ('log sweep error: ' + $_.Exception.Message) }
}

function Test-IsOurDaemon([int]$daemonPid) {
    # Verify a recorded pid is genuinely one of OUR pses-daemon processes before
    # any kill (R5). Match host process name AND command line referencing the
    # daemon script. Never kill anything that fails both checks.
    try {
        $proc = Get-Process -Id $daemonPid -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return $false }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return $false }
        return ((Get-ProcessCommandLine $daemonPid) -match 'pses-daemon\.ps1')
    } catch { return $false }
}

function Stop-OrphanPses([int]$psesPid) {
    # Kill an orphaned PSES child by recorded pid -- only if it is verifiably a
    # PowerShell host running Start-EditorServices (R5: never kill foreign procs).
    # PSES does not reliably self-exit when its daemon dies, so a crashed daemon
    # leaves PSES running until this reap catches it.
    if (-not $psesPid) { return }
    try {
        $proc = Get-Process -Id $psesPid -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return }
        if ((Get-ProcessCommandLine $psesPid) -match 'Start-EditorServices\.ps1') {
            Stop-Process -Id $psesPid -Force -ErrorAction SilentlyContinue
            Write-SLog ('reap: killed orphaned PSES child pid ' + $psesPid)
        }
    } catch { }
}

function Invoke-Reap([string]$currentSessionId) {
    # Kill OUR stale daemons. Stale = recorded pid no longer alive (just clean the
    # file), or alive-and-verified-ours with a heartbeat older than the threshold.
    #
    # EACH SESSION RECORD IN ITS OWN TRY (dispatch 000326, item C; FU5 review R6). One try used to
    # hold the whole loop, so the first record whose pid could not be cast ended the reap: that
    # record and every record after it -- other sessions' stale daemons included -- went unreaped. A
    # record whose pid or psesPid cannot be read as a process id is now logged and skipped (left in
    # place: nothing in it can be verified, so nothing is stopped), anything else one record throws
    # is logged against that record, and the reap goes on to the next record either way. What is
    # killed, and when, is unchanged.
    $staleSec = 90
    $files = @()
    try { $files = @(Get-ChildItem -LiteralPath $sessionDir -Filter '*.json' -File -ErrorAction SilentlyContinue) } catch {
        Write-SLog ('reap error: ' + $_.Exception.Message)
        return
    }
    foreach ($f in $files) {
        try {
            $obj = $null
            try { $obj = (Get-Content -LiteralPath $f.FullName -Raw) | ConvertFrom-Json } catch { }
            if ($null -eq $obj) { try { Remove-Item -LiteralPath $f.FullName -Force } catch { }; continue }
            $recPid = 0
            $psesPid = 0
            try { $recPid = [int](Get-Prop $obj 'pid'); $psesPid = [int](Get-Prop $obj 'psesPid') } catch {
                Write-SLog ('reap: skipped session record ' + $f.Name + ': its pid or psesPid could not be read as a process id (' +
                    $_.Exception.Message + '); left in place')
                continue
            }
            $sid = [string](Get-Prop $obj 'sessionId')
            $hb = Get-Prop $obj 'heartbeat'
            $hbAge = 99999
            try { if ($null -ne $hb) { $hbAge = ((Get-Date) - [DateTime]$hb).TotalSeconds } } catch { }

            $alive = $null -ne (Get-Process -Id $recPid -ErrorAction SilentlyContinue)
            if (-not $alive) {
                Write-SLog ('reap: dead daemon pid ' + $recPid + ' (session ' + $sid + '); cleaning orphaned PSES + file')
                Stop-OrphanPses $psesPid
                try { Remove-Item -LiteralPath $f.FullName -Force } catch { }
                continue
            }
            $isCurrent = ($sid -eq $currentSessionId)
            if (($hbAge -ge $staleSec) -or $isCurrent) {
                if (Test-IsOurDaemon $recPid) {
                    $why = if ($isCurrent) { 'stale-or-superseded current session' } else { 'stale heartbeat ' + [int]$hbAge + 's' }
                    Write-SLog ('reap: killing our daemon pid ' + $recPid + ' (' + $why + ')')
                    try { Stop-Process -Id $recPid -Force -ErrorAction Stop } catch { Write-SLog ('reap kill failed: ' + $_.Exception.Message) }
                    Stop-OrphanPses $psesPid
                    try { Remove-Item -LiteralPath $f.FullName -Force } catch { }
                } else {
                    Write-SLog ('reap: pid ' + $recPid + ' not verifiably ours; leaving it, removing only the stale file')
                    if ($hbAge -ge $staleSec) { try { Remove-Item -LiteralPath $f.FullName -Force } catch { } }
                }
            }
        } catch { Write-SLog ('reap error at session record ' + $f.Name + ': ' + $_.Exception.Message) }
    }
}

# ===========================================================================
try {
    $sessionId = Get-SessionIdFromStdin
    Write-SLog ('--- SessionStart (session=' + $sessionId + ') ---')

    $scriptDir = $PSScriptRoot
    $hostExe = Resolve-PsHost $PreferredHost
    if ($null -eq $hostExe) { Write-SLog 'no PowerShell host (pwsh/powershell) found; aborting bring-up'; exit 0 }

    # 1) ensure PSES (existing bootstrap) and 2) ensure PSSA -- both idempotent. CHECK each
    # step's exit code instead of swallowing it (000024, closes audit #1 surface-half): the old
    # `2>&1 | Out-Null` discarded BOTH stderr and $LASTEXITCODE, so even ensure-pses's new loud
    # exit 1 would have vanished here. Capture the combined output to the log and remember a
    # non-zero exit so the bootstrap failure can be SURFACED to the user below.
    $bootstrapFailed = $false
    foreach ($step in @('ensure-pses.ps1', 'ensure-pssa.ps1')) {
        try {
            $stepOut = & $hostExe -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir $step) 2>&1
            $stepExit = $LASTEXITCODE
            foreach ($ln in @($stepOut)) { if (-not [string]::IsNullOrWhiteSpace([string]$ln)) { Write-SLog ($step + ': ' + ([string]$ln)) } }
            Write-SLog ('ran ' + $step + ' (exit ' + $stepExit + ')')
            if ($stepExit -ne 0) { $bootstrapFailed = $true; Write-SLog ($step + ' FAILED (exit ' + $stepExit + ')') }
        } catch { $bootstrapFailed = $true; Write-SLog ($step + ' error: ' + $_.Exception.Message) }
    }
    # Surface a bootstrap failure NOW, at SessionStart (000024). The healthy path leaves
    # $bootstrapFailed $false and emits nothing -- byte-identical to before. On failure, one
    # actionable additionalContext line tells the user their edits will not be checked until
    # the install completes; the detached daemon launched below independently comes up serving
    # 'unavailable' so the first edit re-surfaces it on the PostToolUse channel.
    if ($bootstrapFailed) {
        # 000038 (000032 L3): enrich the banner with the security-control attribution when a
        # control positively blocked a component -- ExecutionPolicy (GPO) / Constrained Language
        # Mode via cheap direct probes, App Control/WDAC / Defender ASR via a matching
        # CodeIntegrity/Defender block event, Smart App Control scoped -- else the honest
        # diagnostic pointer (no fabricated control). This ENRICHES the existing never-silent
        # surface (000024); the status stays 'unavailable', the message gets specific.
        # Get-BootstrapSecurityBanner is fail-safe (returns '' on any error); on '' (or if the
        # classifier is absent) fall back to the prior generic message so the never-silent
        # guarantee and the 000026 exit-0 spine are never weakened by this enrichment.
        $logRef = Join-Path $logDir 'ensure-pses.log'
        $bootstrapMsg = ''
        try { $bootstrapMsg = Get-BootstrapSecurityBanner -LogPath $logRef } catch { $bootstrapMsg = '' }
        if ([string]::IsNullOrWhiteSpace($bootstrapMsg)) {
            $bootstrapMsg = 'PowerShell diagnostics unavailable: the PowerShell editor services bootstrap did not complete (network/proxy?). Edits will NOT be linted until the install completes. See ' + $logRef + '.'
        }
        Write-SLog 'bootstrap failure detected; surfacing via SessionStart additionalContext'
        Write-SessionStartContext $bootstrapMsg
    }

    # 3) log sweep
    Invoke-LogSweep $KeepLastN
    # 3b) bound the capture log (T6.4). Rotate it past its cap into the stamped-family shape,
    # then sweep that family with the SAME keepLastN the log sweep above uses, so the capture
    # log's ceiling is (keepLastN + 1) * rotate-bytes and no new retention policy exists.
    # Fail-safe throughout: Invoke-CaptureLogRotation swallows its own errors and returns ''.
    try {
        $rotated = Invoke-CaptureLogRotation
        if (-not [string]::IsNullOrWhiteSpace($rotated)) {
            Write-SLog ('capture log rotated to ' + (Split-Path -Leaf $rotated))
        }
        Invoke-LogSweep $KeepLastN (Get-DogfoodDir)
    } catch { Write-SLog ('capture log bound error: ' + $_.Exception.Message) }

    # 4) reap stale daemons (and supersede any prior daemon for this session)
    Invoke-Reap $sessionId

    # 5) launch exactly one daemon for this session
    if ([string]::IsNullOrWhiteSpace($sessionId)) {
        Write-SLog 'no session_id on stdin; cannot key the pipe to match the client; skipping daemon launch'
        exit 0
    }
    # Launch the daemon DETACHED via the shared Start-PsesDaemonDetached (dispatch 000030 extracted
    # this from the inline block here into lib/lsp-common.ps1 so the PostToolUse client can reuse the
    # EXACT pipe-first launch to auto-relaunch a cleanly idle-stopped daemon). Behavior is unchanged:
    # same arg shape, same 000026 cross-platform detachment (Windows ShellExecute / non-Windows
    # three-stream redirect) so the daemon never inherits this hook's std handles and stalls the
    # session (claude-code #43123).
    $launched = Start-PsesDaemonDetached -SessionId $sessionId -HostExe $hostExe `
        -SeverityThreshold $SeverityThreshold -RuleInclude $RuleInclude -RuleExclude $RuleExclude `
        -DebounceMs $DebounceMs -IdleTtlMin $IdleTtlMin -PerFileCap $PerFileCap -SettingsPath $SettingsPath `
        -Ruleset $Ruleset -ModuleAwareness $ModuleAwareness -ReferenceSurfacing $ReferenceSurfacing `
        -MaxWaitMs $MaxWaitMs -OrgPolicyPath $OrgPolicyPath
    Write-SLog ('launched daemon (detached) for session ' + $sessionId + ' via ' + $hostExe + ' (ok=' + $launched + ')')
    exit 0
}
catch {
    Write-SLog ('FATAL (fail-safe, exit 0): ' + $_.Exception.Message)
    exit 0
}
