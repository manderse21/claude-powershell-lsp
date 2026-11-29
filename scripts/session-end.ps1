#Requires -Version 5.1

# session-end.ps1 -- SessionEnd hook. Graceful teardown of this session's warm
# daemon: send {shutdown} over the pipe so the daemon issues LSP shutdown/exit to
# its PSES child and exits, removing its own session file. If the pipe is
# unreachable, fall back to a verified-pid kill (recorded pid only). Silent on
# stdout; logs to CLAUDE_PLUGIN_DATA/logs.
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
    #   'failed'          no connection, or the request could not be written -- the existing
    #                     unreachable-pipe path, unchanged.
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
    if (-not $psesPid) { return }
    try {
        $proc = Get-Process -Id $psesPid -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return }
        if (@('pwsh', 'powershell') -notcontains $proc.ProcessName.ToLowerInvariant()) { return }
        if ((Get-ProcessCommandLine $psesPid) -match 'Start-EditorServices\.ps1') {
            Stop-Process -Id $psesPid -Force -ErrorAction SilentlyContinue
            Write-ELog ('fallback: killed orphaned PSES child pid ' + $psesPid)
        }
    } catch { }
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

    # Fallback: verified-pid kill from the recorded session file.
    if (Test-Path -LiteralPath $sessionFile) {
        $obj = $null
        try { $obj = (Get-Content -LiteralPath $sessionFile -Raw) | ConvertFrom-Json } catch { }
        if ($null -ne $obj) {
            $recPid = [int](Get-Prop $obj 'pid')
            $psesPid = [int](Get-Prop $obj 'psesPid')
            if (Test-IsOurDaemon $recPid) {
                Write-ELog ('fallback kill of our daemon pid ' + $recPid)
                try { Stop-Process -Id $recPid -Force -ErrorAction Stop } catch { Write-ELog ('fallback kill failed: ' + $_.Exception.Message) }
            }
            Stop-OrphanPses $psesPid
        }
        try { Remove-Item -LiteralPath $sessionFile -Force } catch { }
    }
    exit 0
}
catch {
    Write-ELog ('FATAL (fail-safe, exit 0): ' + $_.Exception.Message)
    exit 0
}
