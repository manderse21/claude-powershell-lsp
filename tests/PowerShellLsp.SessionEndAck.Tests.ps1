#Requires -Version 5.1
# An unacknowledged shutdown is not a success (dispatch 000316, leg ER4 -- enterprise-review finding
# ER-F10, owner ruling ER4-R6).
#
# WHAT IS UNDER TEST. scripts/session-end.ps1 sent the daemon {"action":"shutdown"}, waited two
# seconds for a reply, ignored whether one came, reported a graceful shutdown and removed the
# session record -- so a daemon that took the request and never acknowledged it stayed alive with
# nothing left that named it. Success is now reported only on a valid acknowledgement; without one
# the record stays for the reap at a later SessionStart and the daemon's own idle expiry, the log
# says so, nothing is killed, and the hook still exits 0 and takes no longer.
#
# HOW. The real session-end.ps1, run as a child of this host with the stdin Claude Code gives it,
# against a TEST DOUBLE that owns the session's pipe name: a few lines that accept the connection,
# record the request, and then answer as each case needs (never, with the acknowledgement, with a
# refusal, with text that is not JSON). The double is not a daemon: its command line never matches
# pses-daemon.ps1, so session-end's verified-pid fallback can never select it.
#
# RED CONTROL. This file copied into the base tree (654f824) fails the never-answers case there:
# the base logs 'graceful shutdown sent' and removes the record. Measured on both local hosts;
# recorded in the dispatch 000316 record. The acknowledged case and the unreachable-pipe case pass
# there too: they are the controls.
#
# ASCII only (Windows PowerShell 5.1 reads UTF-8 without a BOM as Windows-1252).

BeforeAll {
    $script:SeRepo = Split-Path -Parent $PSScriptRoot
    . (Join-Path $script:SeRepo 'scripts/lib/lsp-common.ps1')
    . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Set-PslsOwnerMarker, Remove-PslsRootWithRetry
    $script:SeHost = (Get-Process -Id $PID).Path
    $script:SeChildren = New-Object System.Collections.ArrayList
    $script:SeRoots = New-Object System.Collections.ArrayList

    $script:SeDoubleSrc = @(
        'param([string]$PipeName, [string]$Mode, [string]$Ready, [string]$Record)',
        '$ErrorActionPreference = ''Stop''',
        '$server = New-Object System.IO.Pipes.NamedPipeServerStream($PipeName, [System.IO.Pipes.PipeDirection]::InOut, 1, [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous)',
        'Set-Content -LiteralPath $Ready -Value ''ready'' -Encoding ascii',
        '$accept = $server.WaitForConnectionAsync()',
        'if (-not $accept.Wait(60000)) { exit 3 }',
        '$reader = New-Object System.IO.StreamReader($server, (New-Object System.Text.UTF8Encoding($false)), $false, 4096, $true)',
        '$writer = New-Object System.IO.StreamWriter($server, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)',
        '$writer.NewLine = "`n"; $writer.AutoFlush = $true',
        '$t = $reader.ReadLineAsync()',
        'if (-not $t.Wait(20000)) { exit 4 }',
        'Set-Content -LiteralPath $Record -Value ([string]$t.Result) -Encoding ascii',
        'switch ($Mode) {',
        '    ''ack'' { $writer.WriteLine(''{"ok":true,"action":"shutdown"}'') }',
        '    ''refuse'' { $writer.WriteLine(''{"ok":false,"error":"not now"}'') }',
        '    ''garbage'' { $writer.WriteLine(''this is not json'') }',
        '    default { }',
        '}',
        '# Hold the connection until the client goes away (or 30 s), answering nothing more -- and then',
        '# stay up, as a daemon that never acknowledged would. The test stops this process itself.',
        '$buf = New-Object byte[] 64',
        'try { $r = $server.ReadAsync($buf, 0, $buf.Length); [void]$r.Wait(30000) } catch { }',
        'Start-Sleep -Seconds 120',
        'exit 0')

    function script:New-SeCase {
        # A data root holding a session record for a fresh session id, plus a double on its pipe.
        param([string]$Tag, [string]$Mode = '')
        $root = Join-Path ([IO.Path]::GetTempPath()) ('psls-er4-se-' + $Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path (Join-Path $root 'session') | Out-Null
        Set-PslsOwnerMarker -DataRoot $root -MintingFile 'tests/PowerShellLsp.SessionEndAck.Tests.ps1'
        [void]$script:SeRoots.Add($root)
        $sid = 'er4se' + [guid]::NewGuid().ToString('N').Substring(0, 10)
        $pipe = Get-DaemonPipeName -SessionId $sid
        $case = [pscustomobject]@{ Root = $root; Sid = $sid; Pipe = $pipe; Double = $null; Record = ''
            Session = (Join-Path (Join-Path $root 'session') ($sid + '.json')); Received = (Join-Path $root 'received.txt') }
        $namedPid = 0
        if ($Mode -eq 'none') {
            # Nobody on the pipe. The record names a sleeper this file starts -- a PowerShell
            # process that is not a daemon -- so the fallback's verification has something real
            # to refuse.
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:SeHost
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-Command', 'Start-Sleep -Seconds 120')
            $d = [System.Diagnostics.Process]::Start($psi)
            [void]$script:SeChildren.Add($d)
            $case.Double = $d
            $namedPid = $d.Id
        } elseif ($Mode) {
            $src = Join-Path $root 'double.ps1'
            Set-Content -LiteralPath $src -Value $script:SeDoubleSrc -Encoding ascii
            $ready = Join-Path $root 'double.ready'
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:SeHost
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $src,
                '-PipeName', $pipe, '-Mode', $Mode, '-Ready', $ready, '-Record', $case.Received)
            $d = [System.Diagnostics.Process]::Start($psi)
            [void]$script:SeChildren.Add($d)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-Path -LiteralPath $ready) -and -not $d.HasExited -and $sw.ElapsedMilliseconds -lt 60000) { Start-Sleep -Milliseconds 50 }
            if (-not (Test-Path -LiteralPath $ready)) { throw 'the test double never came up' }
            $case.Double = $d
            $namedPid = $d.Id
        }
        # The record names the process on the other end of the pipe, the way the daemon's does.
        $rec = '{"sessionId":"' + $sid + '","pid":' + $namedPid + ',"pipe":"' + $pipe + '","state":"ready","heartbeat":"' +
            (Get-Date -Format 'o') + '","psesPid":null}'
        Set-Content -LiteralPath $case.Session -Value $rec -Encoding ascii
        $case.Record = $rec
        return $case
    }

    function script:Invoke-SeSessionEnd {
        # The real SessionEnd hook, as Claude Code runs it: JSON on stdin, exit code, elapsed time.
        param($Case)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:SeHost
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        # NO CreateNoWindow for a stdin-fed child: a console of its own comes up at the OEM code
        # page, and a Windows PowerShell 5.1 parent's stdin then arrives with a byte order mark the
        # hook cannot recognise -- the session id is lost. And on 5.1 the parent's input encoding is
        # made BOM-free for the launch, so no mark is written at all (restored right after).
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            (Join-Path $script:SeRepo 'scripts/session-end.ps1'))
        $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $Case.Root
        $prevInput = $null
        if ($PSVersionTable.PSEdition -ne 'Core') {
            try { $prevInput = [Console]::InputEncoding; [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { $prevInput = $null }
        }
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:SeChildren.Add($p)
            $o = $p.StandardOutput.ReadToEndAsync()
            $e = $p.StandardError.ReadToEndAsync()
            $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes('{"session_id":"' + $Case.Sid + '","hook_event_name":"SessionEnd"}')
            $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
            $p.StandardInput.BaseStream.Flush()
            $p.StandardInput.Close()
        } finally {
            if ($null -ne $prevInput) { try { [Console]::InputEncoding = $prevInput } catch { } }
        }
        $done = $p.WaitForExit(60000)
        $sw.Stop()
        if (-not $done) { try { $p.Kill() } catch { } }
        [void]$o.Wait(5000); [void]$e.Wait(5000)
        $log = ''
        $lp = Join-Path (Join-Path $Case.Root 'logs') 'session-end.log'
        if (Test-Path -LiteralPath $lp) { $log = [System.IO.File]::ReadAllText($lp) }
        $received = ''
        if (Test-Path -LiteralPath $Case.Received) { $received = ([System.IO.File]::ReadAllText($Case.Received)).Trim() }
        $code = -999
        if ($done) { $code = $p.ExitCode }
        return [pscustomobject]@{ ExitCode = $code; ElapsedMs = [long]$sw.ElapsedMilliseconds; Log = $log
            Stdout = [string]$o.Result; Received = $received; RecordKept = (Test-Path -LiteralPath $Case.Session) }
    }

    function script:Stop-SeDouble {
        # Stop exactly the double this file started, and prove it is gone.
        param($Case)
        if ($null -eq $Case.Double) { return }
        if (-not $Case.Double.HasExited) { try { $Case.Double.Kill() } catch { } }
        [void]$Case.Double.WaitForExit(15000)
        Get-Process -Id $Case.Double.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

AfterAll {
    foreach ($p in @($script:SeChildren)) { try { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(15000) } } catch { } }
    foreach ($r in @($script:SeRoots)) { if ($r) { Remove-PslsRootWithRetry -Path $r } }
}

Describe 'ER4 shutdown-ack: SessionEnd reports success only on a valid acknowledgement (dispatch 000316)' {
    It 'a daemon that takes the shutdown and never answers: not reported as success, the record stays, the log says so, exit 0, no slower' {
        $case = New-SeCase -Tag 'silent' -Mode 'silent'
        try {
            $r = Invoke-SeSessionEnd -Case $case
            $r.Received | Should -BeExactly '{"action":"shutdown"}' -Because 'the request reached the other end of the pipe'
            $r.ExitCode | Should -Be 0
            $r.Stdout | Should -BeNullOrEmpty
            $r.Log | Should -Not -Match 'graceful shutdown sent'
            $r.Log | Should -Match 'shutdown sent but not acknowledged within 2000 ms'
            $r.Log | Should -Match ('did not acknowledge the shutdown; session record left in place .*' + [regex]::Escape($case.Session))
            $r.RecordKept | Should -BeTrue -Because 'the record is what still names the daemon'
            [System.IO.File]::ReadAllText($case.Session).Trim() | Should -BeExactly $case.Record -Because 'and it is left as it was'
            # No slower than the base on this path: its connect, its same two-second wait, and
            # none of the 600 ms the success path spends; 10 s also absorbs process start-up.
            $r.ElapsedMs | Should -BeGreaterOrEqual 2000 -Because 'the two-second wait is unchanged'
            $r.ElapsedMs | Should -BeLessThan 10100
            # SessionEnd kills nothing: its only kill is the verified-pid fallback, which never ran here
            # (the double could not be killed by it anyway -- it is no daemon -- so the log is the proof).
            $r.Log | Should -Not -Match 'pipe shutdown failed' -Because 'the unreachable-pipe fallback did not run'
            $r.Log | Should -Not -Match 'fallback kill'
            $case.Double.HasExited | Should -BeFalse
        } finally { Stop-SeDouble -Case $case }
    }

    It 'an answer that is not the acknowledgement (<Label>) is not a success either' -ForEach @(
        @{ Label = 'a refusal'; Mode = 'refuse' },
        @{ Label = 'text that is not JSON'; Mode = 'garbage' }
    ) {
        $case = New-SeCase -Tag $Mode -Mode $Mode
        try {
            $r = Invoke-SeSessionEnd -Case $case
            $r.Received | Should -BeExactly '{"action":"shutdown"}'
            $r.ExitCode | Should -Be 0
            $r.Log | Should -Not -Match 'graceful shutdown sent'
            $r.Log | Should -Match 'did not acknowledge the shutdown; session record left in place'
            $r.RecordKept | Should -BeTrue
        } finally { Stop-SeDouble -Case $case }
    }

    It 'control: an acknowledged shutdown behaves as before -- reported, record removed, exit 0' {
        $case = New-SeCase -Tag 'ack' -Mode 'ack'
        try {
            $r = Invoke-SeSessionEnd -Case $case
            $r.Received | Should -BeExactly '{"action":"shutdown"}'
            $r.ExitCode | Should -Be 0
            $r.Log | Should -Match 'graceful shutdown sent'
            $r.Log | Should -Not -Match 'did not acknowledge'
            $r.RecordKept | Should -BeFalse -Because 'a daemon that acknowledged is gone, and so is its record'
        } finally { Stop-SeDouble -Case $case }
    }

    It 'control: with no one on the pipe, the existing unreachable-pipe fallback runs unchanged and kills nothing it cannot verify' {
        # The record names a PowerShell process that is not a daemon: the verified-pid fallback
        # must leave it alone, then drop the stale record -- exactly what it did before this leg.
        $case = New-SeCase -Tag 'none' -Mode 'none'
        try {
            $r = Invoke-SeSessionEnd -Case $case
            $r.ExitCode | Should -Be 0
            $r.Log | Should -Match 'pipe shutdown failed'
            $r.Log | Should -Not -Match 'did not acknowledge'
            $r.Log | Should -Not -Match 'fallback kill'
            $r.RecordKept | Should -BeFalse
            $case.Double.HasExited | Should -BeFalse -Because 'a process that is not a verified daemon is never killed'
        } finally { Stop-SeDouble -Case $case }
    }
}
