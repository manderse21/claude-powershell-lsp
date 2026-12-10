#Requires -Version 5.1

# session-end.ps1 -- SessionEnd hook. Graceful teardown of this session's warm
# daemon: send {shutdown} over the pipe so the daemon issues LSP shutdown/exit to
# its PSES child and exits, removing its own session file. If the pipe is
# unreachable, fall back to a verified-pid kill (recorded pid only), and remove the
# session file only when that stopped a verified process (dispatch 000318, ruling
# FU5-R1) -- and never when the kill of a verified daemon failed (dispatch 000326,
# ruling REL3-R1). Silent on stdout; logs to CLAUDE_PLUGIN_DATA/logs.
#
# Author: Mike Andersen / powershell-lsp plugin.

param(
    [int] $ConnectTimeoutMs = 1500
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')

$logDir = Get-LogDir
$sessionDir = Get-SessionDir
try { New-ContainedDirectory -Path $logDir } catch { }
$endLog = Join-Path $logDir 'session-end.log'
function Write-ELog([string]$m) {
    try { ('[' + (Get-Date -Format 'o') + '] ' + $m) | Out-File -FilePath $endLog -Append -Encoding ascii } catch { }
}

function Test-ShutdownAcknowledged([string]$line) {
    # A VALID acknowledgement is the daemon's own shutdown answer: one JSON line whose `ok` is
    # true and whose `action` is 'shutdown'. Anything else -- no line, an empty line, text that
    # is not JSON, a refusal -- is not one.
    if ([string]::IsNullOrWhiteSpace($line)) { return $false }
    try { $resp = $line | ConvertFrom-Json } catch { return $false }
    $ok = Get-Prop $resp 'ok'
    return (($ok -is [bool]) -and $ok -and ([string](Get-Prop $resp 'action') -ceq 'shutdown'))
}

function Send-Shutdown([string]$pipeName, [int]$timeoutMs) {
    # THREE outcomes, not two (dispatch 000316, owner ruling ER4-R6). This used to wait two
    # seconds for a reply, ignore whether one came, and return success, after which the caller
    # removed the session record -- so a daemon that never acknowledged stayed alive with nothing
    # left that named it.
    #   'acknowledged'    the daemon answered the shutdown (a valid acknowledgement).
    #   'unacknowledged'  the request was delivered, but no valid acknowledgement arrived within
    #                     the same two-second wait (none, an unreadable one, or the connection
    #                     failed after the request went out).
    #   'failed'          no connection, or the request could not be written -- the
    #                     unreachable-pipe path: the verified-pid fallback below.
    $client = $null
    $sent = $false
    try {
        $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
            [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
        $client.Connect($timeoutMs)
        $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
        $writer.NewLine = "`n"; $writer.AutoFlush = $true
        $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 4096, $true)
        $writer.WriteLine('{"action":"shutdown"}')
        $writer.Flush()
        $sent = $true
        $readTask = $reader.ReadLineAsync()
        if ($readTask.Wait(2000) -and (Test-ShutdownAcknowledged $readTask.Result)) { return 'acknowledged' }
        Write-ELog 'shutdown sent but not acknowledged within 2000 ms'
        return 'unacknowledged'
    } catch {
        if ($sent) {
            Write-ELog ('shutdown sent but not acknowledged: ' + $_.Exception.Message)
            return 'unacknowledged'
        }
        Write-ELog ('pipe shutdown failed: ' + $_.Exception.Message)
        return 'failed'
    } finally {
        try { if ($null -ne $client) { $client.Dispose() } } catch { }
    }
}

function Test-IsOurDaemon([int]$daemonPid) {
    try {
        $proc = Get-Process -Id $daemonPid -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return $false }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return $false }
        return ((Get-ProcessCommandLine $daemonPid) -match 'pses-daemon\.ps1')
    } catch { return $false }
}

function Stop-OrphanPses([int]$psesPid) {
    # $true only when it STOPPED the recorded PSES child, a process it verified by its command
    # line; $false for anything else -- no pid recorded, no such process, not PSES, or a kill
    # that failed (dispatch 000318: the caller removes the session record only when the
    # fallback stopped a verified process). Which process it kills, and when, is unchanged.
    if (-not $psesPid) { return $false }
    try {
        $proc = Get-Process -Id $psesPid -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return $false }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return $false }
        if ((Get-ProcessCommandLine $psesPid) -match 'Start-EditorServices\.ps1') {
            try { Stop-Process -Id $psesPid -Force -ErrorAction Stop } catch {
                Write-ELog ('fallback: kill of orphaned PSES child pid ' + $psesPid + ' failed: ' + $_.Exception.Message)
                return $false
            }
            Write-ELog ('fallback: killed orphaned PSES child pid ' + $psesPid)
            return $true
        }
    } catch { }
    return $false
}

try {
    $sessionId = $null
    try {
        $raw = Get-StdinText
        if (-not [string]::IsNullOrWhiteSpace($raw)) { $sessionId = [string](Get-Prop ($raw | ConvertFrom-Json) 'session_id') }
    } catch { }
    Write-ELog ('--- SessionEnd (session=' + $sessionId + ') ---')
    if ([string]::IsNullOrWhiteSpace($sessionId)) { Write-ELog 'no session_id; nothing to tear down'; exit 0 }

    $pipeName = Get-DaemonPipeName -SessionId $sessionId
    $sessionFile = Join-Path $sessionDir ($sessionId + '.json')

    $outcome = Send-Shutdown $pipeName $ConnectTimeoutMs
    if ($outcome -eq 'acknowledged') {
        Write-ELog 'graceful shutdown sent'
        # give the daemon a moment to remove its own file; clean up if it lingers
        Start-Sleep -Milliseconds 600
        if (Test-Path -LiteralPath $sessionFile) { try { Remove-Item -LiteralPath $sessionFile -Force } catch { } }
        exit 0
    }
    if ($outcome -eq 'unacknowledged') {
        # NOT a success (ruling ER4-R6). The record stays, so the daemon is still named: the reap
        # at a later SessionStart ends it once it stops heartbeating, and its own idle expiry
        # ends it otherwise. SessionEnd kills nothing here, and still exits 0.
        Write-ELog ('daemon did not acknowledge the shutdown; session record left in place for the reap at a later SessionStart and the daemon''s own idle expiry: ' + $sessionFile)
        exit 0
    }

    # Fallback: verified-pid kill from the recorded session file. The record is removed only
    # when the fallback STOPPED a verified process -- the daemon, or its orphaned PSES child.
    # When it stopped nothing (no process it could verify, a kill that failed, a record it could
    # not read), the record stays and the log says why (dispatch 000318, owner ruling FU5-R1,
    # consistent with ER4-R6, which keeps it when no acknowledgement arrives): it may be all that
    # still names a live daemon -- one whose single pipe instance stayed busy past the connect
    # timeout, say, and whose command line could not be read. And when stopping a verified daemon
    # FAILS, the record stays even if the recorded PSES child was stopped (dispatch 000326, owner
    # ruling REL3-R1): the daemon is still running, and the record is what names it, so the reap at
    # a later SessionStart retries it. The reap removes a record once its pid is gone or its
    # heartbeat is stale (all but a record whose pid it cannot read, which that reap logs and skips
    # -- see below). What is killed is unchanged.
    if (Test-Path -LiteralPath $sessionFile) {
        $stopped = $false
        $daemonKillFailed = $false
        $why = 'the session record could not be read'
        $obj = $null
        try { $obj = (Get-Content -LiteralPath $sessionFile -Raw) | ConvertFrom-Json } catch { }
        $recPid = 0
        $psesPid = 0
        $after = 'left in place for the reap at a later SessionStart'
        if ($null -ne $obj) {
            # A pid that cannot be read as a process id leaves nothing in the record to verify, so
            # nothing is stopped -- as before, when this cast threw ahead of any kill and the hook
            # ended in its fail-safe line (review R4 of 000318). The reap at SessionStart cannot read
            # such a record either -- it logs it and skips it (dispatch 000326, item C) -- so this line
            # does not promise it.
            try { $recPid = [int](Get-Prop $obj 'pid'); $psesPid = [int](Get-Prop $obj 'psesPid') } catch {
                $obj = $null
                $why = 'the session record''s pid or psesPid could not be read as a process id'
                $after = 'left in place; the reap at a later SessionStart cannot read it either, so it stays until removed by hand'
            }
        }
        if ($null -ne $obj) {
            if (Test-IsOurDaemon $recPid) {
                Write-ELog ('fallback kill of our daemon pid ' + $recPid)
                try { Stop-Process -Id $recPid -Force -ErrorAction Stop; $stopped = $true } catch {
                    Write-ELog ('fallback kill failed: ' + $_.Exception.Message)
                    $why = 'the kill of daemon pid ' + $recPid + ' failed'
                    $daemonKillFailed = $true
                }
            } elseif ($recPid -le 0) {
                $why = 'the session record names no daemon pid'
            } elseif ($null -eq (Get-Process -Id $recPid -ErrorAction SilentlyContinue)) {
                $why = 'no process has the recorded daemon pid ' + $recPid
            } else {
                $why = 'pid ' + $recPid + ' is running but could not be verified as this plugin''s daemon'
            }
            if (Stop-OrphanPses $psesPid) { $stopped = $true }
        }
        if ($stopped -and -not $daemonKillFailed) {
            try { Remove-Item -LiteralPath $sessionFile -Force } catch { }
        } elseif ($stopped) {
            # The PSES child was stopped, the verified daemon was not (ruling REL3-R1): the record stays.
            Write-ELog ('fallback stopped the recorded PSES child but not the daemon (' + $why + '); session record ' + $after + ': ' + $sessionFile)
        } else {
            Write-ELog ('fallback stopped nothing (' + $why + '); session record ' + $after + ': ' + $sessionFile)
        }
    }
    exit 0
}
catch {
    Write-ELog ('FATAL (fail-safe, exit 0): ' + $_.Exception.Message)
    exit 0
}
