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
# DISPATCH 000318 (leg FU5, review R1 of 000316, owner ruling FU5-R1). With the pipe unreachable,
# the verified-pid fallback removed the session record even when it stopped nothing. It now keeps
# the record and logs why; when it stops a verified process the record goes, as before. The
# unreachable-pipe control below changed for it (the record is now kept), and the second Describe
# proves both halves. Copied into the base 7549ac3, that Describe's eight kept-record cases and
# the changed control fail there; its two stop controls pass at both.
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

    It 'control: with no one on the pipe, the unreachable-pipe fallback kills nothing it cannot verify -- and, having stopped nothing, keeps the record' {
        # The record names a PowerShell process that is not a daemon: the verified-pid fallback
        # must leave it alone. Having stopped nothing, it now KEEPS the record (dispatch 000318,
        # ruling FU5-R1); before 000318 this control asserted the record was dropped, which is
        # review R1 of dispatch 000316. That one assertion changed; the rest is as ER4 left it.
        $case = New-SeCase -Tag 'none' -Mode 'none'
        try {
            $r = Invoke-SeSessionEnd -Case $case
            $r.ExitCode | Should -Be 0
            $r.Log | Should -Match 'pipe shutdown failed'
            $r.Log | Should -Not -Match 'did not acknowledge'
            $r.Log | Should -Not -Match 'fallback kill'
            $r.RecordKept | Should -BeTrue -Because 'the fallback stopped nothing, so the record stays (ruling FU5-R1)'
            $case.Double.HasExited | Should -BeFalse -Because 'a process that is not a verified daemon is never killed'
        } finally { Stop-SeDouble -Case $case }
    }
}

Describe 'FU5 shutdown-ack fallback: with the pipe unreachable, SessionEnd keeps the session record when its fallback stopped nothing (dispatch 000318)' {
    # Nobody owns the session's pipe in any case here, so SessionEnd's connect fails and the
    # verified-pid fallback runs against a record this file writes. The processes a record names
    # are ones this file starts: plain PowerShell sleepers (not a daemon), sleepers it has already
    # stopped (for a pid no process has), a process that is not PowerShell, and sleepers whose
    # command line names pses-daemon.ps1 or Start-EditorServices.ps1 -- exactly what the fallback
    # verifies before a kill. Only the two controls let SessionEnd stop one of those; each test
    # stops what it started and proves it gone.
    BeforeAll {
        function script:Start-SeSleeper {
            # A PowerShell process that only sleeps. -Name, when given, is the file name of the
            # script it runs, so its command line names that file.
            param([string]$Root, [string]$Name = '')
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:SeHost
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            if ($Name) {
                $dir = Join-Path $Root 'double'
                New-Item -ItemType Directory -Force -Path $dir | Out-Null
                $src = Join-Path $dir $Name
                Set-Content -LiteralPath $src -Value 'Start-Sleep -Seconds 120' -Encoding ascii
                Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $src)
            } else {
                Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-Command', 'Start-Sleep -Seconds 120')
            }
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:SeChildren.Add($p)
            return $p
        }

        function script:Get-SeExitedProcess {
            # A PowerShell process this file started and has already stopped, for a pid no process has.
            # This file keeps holding its handle, so on Windows the pid cannot be given to another
            # process while the test runs (Linux and macOS hand out pids in sequence).
            param([string]$Root)
            $p = Start-SeSleeper -Root $Root
            $p.Kill()
            $p.WaitForExit(15000) | Should -BeTrue
            return $p
        }

        function script:Start-SeForeignSleeper {
            # A process that is not PowerShell, which this file starts and stops: ping.exe on Windows,
            # sleep elsewhere. Its name is neither pwsh nor powershell.
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            if (Test-OnWindows) { $psi.FileName = 'ping.exe'; $psi.Arguments = '-n 121 127.0.0.1' }
            else { $psi.FileName = 'sleep'; $psi.Arguments = '120' }
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:SeChildren.Add($p)
            return $p
        }

        function script:New-SeFallbackCase {
            # A data root for a fresh session id with nobody on its pipe; the record is written by
            # Set-SeRecord, exactly as given.
            param([string]$Tag)
            $root = Join-Path ([IO.Path]::GetTempPath()) ('psls-fu5-se-' + $Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Force -Path (Join-Path $root 'session') | Out-Null
            Set-PslsOwnerMarker -DataRoot $root -MintingFile 'tests/PowerShellLsp.SessionEndAck.Tests.ps1'
            [void]$script:SeRoots.Add($root)
            $sid = 'fu5se' + [guid]::NewGuid().ToString('N').Substring(0, 10)
            return [pscustomobject]@{ Root = $root; Sid = $sid; Pipe = (Get-DaemonPipeName -SessionId $sid); Record = ''; Double = $null
                Session = (Join-Path (Join-Path $root 'session') ($sid + '.json')); Received = (Join-Path $root 'received.txt') }
        }

        function script:New-SeRecordText {
            # A record shaped like the daemon's. -DaemonPid '' leaves the pid out altogether.
            param($Case, [string]$DaemonPid, [string]$PsesPid = 'null')
            $pidPart = ''
            if ($DaemonPid) { $pidPart = '"pid":' + $DaemonPid + ',' }
            return '{"sessionId":"' + $Case.Sid + '",' + $pidPart + '"pipe":"' + $Case.Pipe + '","state":"ready","heartbeat":"' +
                (Get-Date -Format 'o') + '","psesPid":' + $PsesPid + '}'
        }

        function script:Set-SeRecord {
            param($Case, [string]$Text)
            [System.IO.File]::WriteAllText($Case.Session, $Text, (New-Object System.Text.UTF8Encoding($false)))
            $Case.Record = $Text
        }

        function script:Stop-SeProcess {
            # Stop exactly a process this file started, and prove it is gone.
            param($Process)
            if ($null -eq $Process) { return }
            if (-not $Process.HasExited) { try { $Process.Kill() } catch { } }
            [void]$Process.WaitForExit(15000)
            Get-Process -Id $Process.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        }

        function script:Assert-SeKeptWithReason {
            # The fallback ran, stopped nothing, kept the record as it was, and said why -- and what
            # becomes of the record (-After: the reap, unless the reap cannot read it either).
            param($Case, $Result, [string]$Why, [string]$After = 'left in place for the reap at a later SessionStart')
            $Result.ExitCode | Should -Be 0
            $Result.Stdout | Should -BeNullOrEmpty
            $Result.Log | Should -Match 'pipe shutdown failed' -Because 'nobody was on the pipe, so the verified-pid fallback ran'
            $Result.RecordKept | Should -BeTrue -Because 'the fallback stopped nothing, so the record stays (ruling FU5-R1)'
            [System.IO.File]::ReadAllText($Case.Session) | Should -BeExactly $Case.Record -Because 'and it is left as it was'
            $Result.Log | Should -Match ('fallback stopped nothing \(' + [regex]::Escape($Why) + '\); session record ' +
                [regex]::Escape($After) + ': ' + [regex]::Escape($Case.Session))
            $Result.Log | Should -Not -Match 'fallback kill' -Because 'there was nothing it could verify to kill'
            $Result.Log | Should -Not -Match 'killed orphaned PSES'
        }
    }

    It 'FU5-r1: a recorded pid that is a live process but not a verified daemon -- the record stays, and the log says why' {
        $case = New-SeFallbackCase -Tag 'live'
        $other = Start-SeSleeper -Root $case.Root
        try {
            Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$other.Id))
            $r = Invoke-SeSessionEnd -Case $case
            Assert-SeKeptWithReason -Case $case -Result $r -Why ('pid ' + $other.Id + ' is running but could not be verified as this plugin''s daemon')
            $other.HasExited | Should -BeFalse -Because 'a process that is not a verified daemon is never killed'
        } finally { Stop-SeProcess $other }
    }

    It 'FU5-r1: a recorded pid no process has -- the record stays for the reap, and the log says why' {
        $case = New-SeFallbackCase -Tag 'gone'
        $gone = Get-SeExitedProcess -Root $case.Root
        Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$gone.Id))
        $r = Invoke-SeSessionEnd -Case $case
        Assert-SeKeptWithReason -Case $case -Result $r -Why ('no process has the recorded daemon pid ' + $gone.Id)
    }

    # A real record carries the PSES child's pid once PSES is up, so the cases below give the fallback
    # one it must refuse at each of Stop-OrphanPses's checks (review R1 of this leg): no such process,
    # a process that is not PowerShell, and a PowerShell process that is not PSES.
    It 'FU5-r1: a dead daemon pid and a recorded PSES pid no process has -- the record stays' {
        $case = New-SeFallbackCase -Tag 'gone2'
        $gone = Get-SeExitedProcess -Root $case.Root
        $gonePses = Get-SeExitedProcess -Root $case.Root
        Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$gone.Id) -PsesPid ([string]$gonePses.Id))
        $r = Invoke-SeSessionEnd -Case $case
        Assert-SeKeptWithReason -Case $case -Result $r -Why ('no process has the recorded daemon pid ' + $gone.Id)
    }

    It 'FU5-r1: a dead daemon pid and a recorded PSES pid held by a process that is not PowerShell -- left alone, the record stays' {
        $case = New-SeFallbackCase -Tag 'foreign'
        $gone = Get-SeExitedProcess -Root $case.Root
        $foreign = Start-SeForeignSleeper
        try {
            Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$gone.Id) -PsesPid ([string]$foreign.Id))
            $r = Invoke-SeSessionEnd -Case $case
            Assert-SeKeptWithReason -Case $case -Result $r -Why ('no process has the recorded daemon pid ' + $gone.Id)
            $foreign.HasExited | Should -BeFalse -Because 'a process that is not PowerShell is never killed'
        } finally { Stop-SeProcess $foreign }
    }

    It 'FU5-r1: a dead daemon pid and a recorded PSES pid held by a PowerShell process that is not PSES -- left alone, the record stays' {
        $case = New-SeFallbackCase -Tag 'notpses'
        $gone = Get-SeExitedProcess -Root $case.Root
        $other = Start-SeSleeper -Root $case.Root
        try {
            Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$gone.Id) -PsesPid ([string]$other.Id))
            $r = Invoke-SeSessionEnd -Case $case
            Assert-SeKeptWithReason -Case $case -Result $r -Why ('no process has the recorded daemon pid ' + $gone.Id)
            $other.HasExited | Should -BeFalse -Because 'a PowerShell process that is not PSES is never killed'
        } finally { Stop-SeProcess $other }
    }

    It 'FU5-r1: a record whose PSES pid cannot be read as a process id -- the verified daemon it names is not stopped, as before; the record stays, and the log says the reap cannot read it either' {
        # Review R4 of this leg. Before, the cast threw ahead of any kill and the hook ended in its
        # fail-safe line; the daemon was never stopped, and that is unchanged -- only the log is. The
        # SessionStart reap cannot read such a record either -- it logs it and skips it (dispatch 000326, item C; it used to
        # stop there, review R6) -- so the line does not promise it.
        $case = New-SeFallbackCase -Tag 'badpid'
        $daemon = Start-SeSleeper -Root $case.Root -Name 'pses-daemon.ps1'
        try {
            Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$daemon.Id) -PsesPid '"x"')
            $r = Invoke-SeSessionEnd -Case $case
            Assert-SeKeptWithReason -Case $case -Result $r -Why 'the session record''s pid or psesPid could not be read as a process id' `
                -After 'left in place; the reap at a later SessionStart cannot read it either, so it stays until removed by hand'
            $r.Log | Should -Not -Match 'for the reap at a later SessionStart' -Because 'that reap cannot read this record'
            $r.Log | Should -Not -Match 'FATAL'
            $daemon.HasExited | Should -BeFalse -Because 'nothing in a record that cannot be read is verified, so nothing is stopped'
        } finally { Stop-SeProcess $daemon }
    }

    It 'FU5-r1: a record that cannot be read -- it stays as it was, and the log says why' {
        $case = New-SeFallbackCase -Tag 'unread'
        Set-SeRecord -Case $case -Text ('{"sessionId":"' + $case.Sid + '","pid": this is not json')
        $r = Invoke-SeSessionEnd -Case $case
        Assert-SeKeptWithReason -Case $case -Result $r -Why 'the session record could not be read'
    }

    It 'FU5-r1: a record that names no daemon pid -- it stays, and the log says why' {
        $case = New-SeFallbackCase -Tag 'nopid'
        Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid '')
        $r = Invoke-SeSessionEnd -Case $case
        Assert-SeKeptWithReason -Case $case -Result $r -Why 'the session record names no daemon pid'
    }

    It 'FU5-r1 control: a recorded daemon the fallback can verify is stopped, and its record removed, as before' {
        $case = New-SeFallbackCase -Tag 'verified'
        $daemon = Start-SeSleeper -Root $case.Root -Name 'pses-daemon.ps1'
        try {
            Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$daemon.Id))
            $r = Invoke-SeSessionEnd -Case $case
            $r.ExitCode | Should -Be 0
            $r.Stdout | Should -BeNullOrEmpty
            $r.Log | Should -Match 'pipe shutdown failed'
            $r.Log | Should -Match ('fallback kill of our daemon pid ' + $daemon.Id + '\b')
            $r.Log | Should -Not -Match 'fallback stopped nothing'
            $daemon.WaitForExit(15000) | Should -BeTrue -Because 'the fallback stopped the process it verified as the daemon'
            $r.RecordKept | Should -BeFalse -Because 'it stopped a verified process, so the record goes, as before'
        } finally { Stop-SeProcess $daemon }
    }

    It 'FU5-r1 control: a recorded PSES child the fallback can verify is stopped, and the record removed, as before -- the unverified pid is left alone' {
        $case = New-SeFallbackCase -Tag 'pses'
        $other = Start-SeSleeper -Root $case.Root
        $pses = Start-SeSleeper -Root $case.Root -Name 'Start-EditorServices.ps1'
        try {
            Set-SeRecord -Case $case -Text (New-SeRecordText -Case $case -DaemonPid ([string]$other.Id) -PsesPid ([string]$pses.Id))
            $r = Invoke-SeSessionEnd -Case $case
            $r.ExitCode | Should -Be 0
            $r.Stdout | Should -BeNullOrEmpty
            $r.Log | Should -Match 'pipe shutdown failed'
            $r.Log | Should -Match ('fallback: killed orphaned PSES child pid ' + $pses.Id + '\b')
            $r.Log | Should -Not -Match 'fallback kill of our daemon'
            $r.Log | Should -Not -Match 'fallback stopped nothing'
            $pses.WaitForExit(15000) | Should -BeTrue -Because 'the fallback stopped the process it verified as PSES'
            $other.HasExited | Should -BeFalse -Because 'a process that is not a verified daemon is never killed'
            $r.RecordKept | Should -BeFalse -Because 'it stopped a verified process, so the record goes, as before'
        } finally { Stop-SeProcess $pses; Stop-SeProcess $other }
    }
}

Describe 'REL3 shutdown-ack fallback: when stopping a verified daemon fails, SessionEnd keeps the session record even if it stopped the PSES child (dispatch 000326, REL3-D, owner ruling REL3-R1)' {
    # FU5 review R5: with the pipe unreachable, a verified daemon whose kill FAILED while its recorded PSES child was stopped
    # had its record removed -- "stopped something" counted the child -- so nothing named the daemon that was still running.
    # Ruling REL3-R1: the record stays, so the reap at a later SessionStart retries the daemon.
    #
    # THE SEAM, and it changes no behaviour: the real session-end.ps1 kills the daemon with an unqualified Stop-Process, and
    # PowerShell resolves a FUNCTION before a cmdlet of the same name. So each case runs the unchanged hook through a small
    # wrapper that defines a global function Stop-Process -- which fails for the one pid it is given and passes every other
    # call to Microsoft.PowerShell.Management\Stop-Process unchanged -- and then invokes the hook with & and exits with its
    # exit code. Nothing in scripts/ knows the wrapper exists, and with no pid given the wrapper changes nothing (the control
    # below). Stdin is the wrapper's, which the hook reads as it reads Claude Code's.
    #
    # RED AT BASE (4ab8250): the record is removed. CONTROLS (pass at base and head): the same wrapper with no failing pid
    # stops the daemon and the child and removes the record, as before; a failed daemon kill with no PSES child to stop
    # keeps the record with 'fallback stopped nothing', as before. -FullNameFilter '*REL3-D*' selects these tests.
    BeforeAll {
        $script:R3dWrapper = @(
            '# The REL3-D seam (dispatch 000326): Stop-Process fails for -FailPid only; the hook itself is unchanged.'
            'param([string]$Hook, [int]$FailPid = 0)'
            'function global:Stop-Process {'
            '    [CmdletBinding()]'
            '    param([Parameter(Position = 0)][int[]]$Id, [switch]$Force)'
            '    if ($FailPid -gt 0 -and @($Id) -contains $FailPid) { throw (''simulated by the REL3-D seam: cannot stop pid '' + $FailPid + '': access is denied'') }'
            '    Microsoft.PowerShell.Management\Stop-Process @PSBoundParameters'
            '}'
            '& $Hook'
            'exit $LASTEXITCODE')

        function script:Start-R3dSleeper {
            # A PowerShell process that only sleeps; -Name, when given, is the file name of the script it runs, so its
            # command line names that file (pses-daemon.ps1 / Start-EditorServices.ps1 -- what the fallback verifies).
            param([string]$Root, [string]$Name)
            $dir = Join-Path $Root ('double-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $src = Join-Path $dir $Name
            Set-Content -LiteralPath $src -Value 'Start-Sleep -Seconds 120' -Encoding ascii
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:SeHost
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $src)
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:SeChildren.Add($p)
            return $p
        }

        function script:New-R3dCase {
            # A data root for a fresh session id with nobody on its pipe, and the wrapper beside it.
            param([string]$Tag)
            $root = Join-Path ([IO.Path]::GetTempPath()) ('psls-rel3d-se-' + $Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Force -Path (Join-Path $root 'session') | Out-Null
            Set-PslsOwnerMarker -DataRoot $root -MintingFile 'tests/PowerShellLsp.SessionEndAck.Tests.ps1'
            [void]$script:SeRoots.Add($root)
            $wrapper = Join-Path $root 'rel3d-wrapper.ps1'
            Set-Content -LiteralPath $wrapper -Value $script:R3dWrapper -Encoding ascii
            $sid = 'rel3dse' + [guid]::NewGuid().ToString('N').Substring(0, 10)
            return [pscustomobject]@{ Root = $root; Sid = $sid; Pipe = (Get-DaemonPipeName -SessionId $sid); Wrapper = $wrapper; Record = ''
                Session = (Join-Path (Join-Path $root 'session') ($sid + '.json')) }
        }

        function script:Set-R3dRecord {
            # A record shaped like the daemon's, naming the two processes.
            param($Case, [int]$DaemonPid, [string]$PsesPid = 'null')
            $Case.Record = '{"sessionId":"' + $Case.Sid + '","pid":' + $DaemonPid + ',"pipe":"' + $Case.Pipe + '","state":"ready","heartbeat":"' +
                (Get-Date -Format 'o') + '","psesPid":' + $PsesPid + '}'
            [System.IO.File]::WriteAllText($Case.Session, $Case.Record, (New-Object System.Text.UTF8Encoding($false)))
        }

        function script:Invoke-R3dSessionEnd {
            # The real SessionEnd hook through the wrapper: JSON on stdin, as Claude Code gives it. -FailPid 0 arms nothing.
            param($Case, [int]$FailPid)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:SeHost
            $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            # No CreateNoWindow for a stdin-fed child, and a BOM-free input encoding on a 5.1 parent: see Invoke-SeSessionEnd.
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Case.Wrapper,
                '-Hook', (Join-Path $script:SeRepo 'scripts/session-end.ps1'), '-FailPid', [string]$FailPid)
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $Case.Root
            $prevInput = $null
            if ($PSVersionTable.PSEdition -ne 'Core') {
                try { $prevInput = [Console]::InputEncoding; [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { $prevInput = $null }
            }
            try {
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
            if (-not $done) { try { $p.Kill() } catch { } }
            [void]$o.Wait(5000); [void]$e.Wait(5000)
            $log = ''
            $lp = Join-Path (Join-Path $Case.Root 'logs') 'session-end.log'
            if (Test-Path -LiteralPath $lp) { $log = [System.IO.File]::ReadAllText($lp) }
            $code = -999
            if ($done) { $code = $p.ExitCode }
            return [pscustomobject]@{ ExitCode = $code; Log = $log; Stdout = [string]$o.Result; Stderr = [string]$e.Result; RecordKept = (Test-Path -LiteralPath $Case.Session) }
        }

        function script:Stop-R3dProcess {
            # Stop exactly a process this file started, and prove it is gone.
            param($Process)
            if ($null -eq $Process) { return }
            if (-not $Process.HasExited) { try { $Process.Kill() } catch { } }
            [void]$Process.WaitForExit(15000)
            Get-Process -Id $Process.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        }
    }

    It 'REL3-D: the daemon''s kill fails and its PSES child is stopped -- the record stays, and the log says the daemon was not stopped' {
        $case = New-R3dCase -Tag 'kept'
        $daemon = Start-R3dSleeper -Root $case.Root -Name 'pses-daemon.ps1'
        $pses = Start-R3dSleeper -Root $case.Root -Name 'Start-EditorServices.ps1'
        try {
            Set-R3dRecord -Case $case -DaemonPid $daemon.Id -PsesPid ([string]$pses.Id)
            $r = Invoke-R3dSessionEnd -Case $case -FailPid $daemon.Id
            $r.ExitCode | Should -Be 0 -Because ('stderr: ' + $r.Stderr)
            $r.Stdout | Should -BeNullOrEmpty
            $r.Log | Should -Match 'pipe shutdown failed' -Because 'nobody was on the pipe, so the verified-pid fallback ran'
            $r.Log | Should -Match ('fallback kill of our daemon pid ' + $daemon.Id + '\b')
            $r.Log | Should -Match 'fallback kill failed: simulated by the REL3-D seam' -Because 'the branch under test was reached (the seam fired)'
            $r.Log | Should -Match ('fallback: killed orphaned PSES child pid ' + $pses.Id + '\b')
            $pses.WaitForExit(15000) | Should -BeTrue -Because 'the fallback stopped the PSES child it verified'
            $daemon.HasExited | Should -BeFalse -Because 'the daemon''s kill failed, so it is still running'
            $r.RecordKept | Should -BeTrue -Because 'the record is what still names the running daemon (ruling REL3-R1)'
            [System.IO.File]::ReadAllText($case.Session) | Should -BeExactly $case.Record -Because 'and it is left as it was'
            $r.Log | Should -Match ('fallback stopped the recorded PSES child but not the daemon \(the kill of daemon pid ' + $daemon.Id +
                ' failed\); session record left in place for the reap at a later SessionStart: ' + [regex]::Escape($case.Session))
        } finally { Stop-R3dProcess $daemon; Stop-R3dProcess $pses }
    }

    It 'REL3-D control: the same wrapper armed with no pid changes nothing -- the daemon and its PSES child are stopped and the record removed, as before' {
        $case = New-R3dCase -Tag 'inert'
        $daemon = Start-R3dSleeper -Root $case.Root -Name 'pses-daemon.ps1'
        $pses = Start-R3dSleeper -Root $case.Root -Name 'Start-EditorServices.ps1'
        try {
            Set-R3dRecord -Case $case -DaemonPid $daemon.Id -PsesPid ([string]$pses.Id)
            $r = Invoke-R3dSessionEnd -Case $case -FailPid 0
            $r.ExitCode | Should -Be 0 -Because ('stderr: ' + $r.Stderr)
            $r.Log | Should -Match ('fallback kill of our daemon pid ' + $daemon.Id + '\b')
            $r.Log | Should -Not -Match 'fallback kill failed'
            $daemon.WaitForExit(15000) | Should -BeTrue
            $pses.WaitForExit(15000) | Should -BeTrue
            $r.RecordKept | Should -BeFalse -Because 'it stopped the verified daemon, so the record goes, as before'
        } finally { Stop-R3dProcess $daemon; Stop-R3dProcess $pses }
    }

    It 'REL3-D control: the daemon''s kill fails with no PSES child recorded -- the record stays with ''fallback stopped nothing'', as before' {
        $case = New-R3dCase -Tag 'nothing'
        $daemon = Start-R3dSleeper -Root $case.Root -Name 'pses-daemon.ps1'
        try {
            Set-R3dRecord -Case $case -DaemonPid $daemon.Id
            $r = Invoke-R3dSessionEnd -Case $case -FailPid $daemon.Id
            $r.ExitCode | Should -Be 0 -Because ('stderr: ' + $r.Stderr)
            $r.Log | Should -Match 'fallback kill failed: simulated by the REL3-D seam'
            $daemon.HasExited | Should -BeFalse
            $r.RecordKept | Should -BeTrue
            $r.Log | Should -Match ('fallback stopped nothing \(the kill of daemon pid ' + $daemon.Id + ' failed\); session record left in place for the reap at a later SessionStart: ' +
                [regex]::Escape($case.Session))
        } finally { Stop-R3dProcess $daemon }
    }
}
