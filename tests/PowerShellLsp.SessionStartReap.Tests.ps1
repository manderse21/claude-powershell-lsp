#Requires -Version 5.1
# The SessionStart reap survives a session record it cannot read (dispatch 000326, leg REL3, item C; FU5 review R6).
#
# WHAT IS UNDER TEST. scripts/session-start.ps1's Invoke-Reap stops this plugin's stale daemons from the session records
# under <data root>/session. One try held its whole loop, so the first record whose pid could not be cast as a process id
# ended the reap there: that record and every record after it went unreaped -- other sessions' stale daemons included
# (FU5 review R6). Each record now has its own try: a record whose pid or psesPid cannot be read is logged and skipped,
# left in place, and every later record is still reaped.
#
# HOW. The REAL session-start.ps1 runs as a child of this host, as Claude Code runs it, from a copy of the plugin's scripts
# -- session-start.ps1, lib/lsp-common.ps1 and lib/security-classifier.ps1, each checked byte-identical to this tree's --
# in which ensure-pses.ps1 and ensure-pssa.ps1 are stubs that exit 0, so no network is touched and nothing is installed.
# With no session_id on stdin the hook reaps and then launches nothing. The records name processes this file starts:
# PowerShell sleepers whose command lines name pses-daemon.ps1 or Start-EditorServices.ps1 -- what the reap verifies before
# a kill -- and sleepers this file has already stopped, for a pid no process has.
#
# RED AT BASE (4ab8250): the records' file names sort the unreadable ones first (Get-ChildItem lists NTFS names in order),
# so at the base the reap ends at the first and the stale daemon and the dead-pid record after it are untouched -- measured
# on both Windows hosts. CONTROL (passes at the base and the head): with every record readable, the same reap stops a stale
# daemon of another session with its PSES child, cleans a dead-pid record, and leaves a fresh daemon and an unverifiable
# process alone, as it always did. Every process a test starts is stopped by it and proven gone.
#
# ASCII only (Windows PowerShell 5.1 reads UTF-8 without a BOM as Windows-1252). Run via tests/run-tests.ps1;
# -FullNameFilter '*REL3-C*' selects these tests.

BeforeAll {
    $script:RcRepo = Split-Path -Parent $PSScriptRoot
    . (Join-Path $script:RcRepo 'scripts/lib/lsp-common.ps1')
    . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Set-PslsOwnerMarker, Remove-PslsRootWithRetry
    $script:RcHost = (Get-Process -Id $PID).Path
    $script:RcChildren = New-Object System.Collections.ArrayList
    $script:RcRoots = New-Object System.Collections.ArrayList
    $script:RcUtf8 = New-Object System.Text.UTF8Encoding($false)

    function script:Get-RcSha256([string]$Path) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { return ([System.BitConverter]::ToString($sha.ComputeHash([System.IO.File]::ReadAllBytes($Path))) -replace '-', '') } finally { $sha.Dispose() }
    }

    function script:New-RcCase {
        # A fresh psls* root holding a data root (with its session directory) and a copy of the plugin's scripts whose
        # installers are stubs. The three shipped files are copied and checked byte-identical.
        param([string]$Tag)
        $root = Join-Path ([IO.Path]::GetTempPath()) ('psls-rel3c-' + $Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        Set-PslsOwnerMarker -DataRoot $root -MintingFile 'tests/PowerShellLsp.SessionStartReap.Tests.ps1'
        [void]$script:RcRoots.Add($root)
        $data = Join-Path $root 'data'
        $session = Join-Path $data 'session'
        New-Item -ItemType Directory -Force -Path $session | Out-Null
        $scripts = Join-Path $root 'plugin/scripts'
        New-Item -ItemType Directory -Force -Path (Join-Path $scripts 'lib') | Out-Null
        foreach ($rel in @('session-start.ps1', 'lib/lsp-common.ps1', 'lib/security-classifier.ps1')) {
            $src = Join-Path (Join-Path $script:RcRepo 'scripts') $rel
            $dst = Join-Path $scripts $rel
            Copy-Item -LiteralPath $src -Destination $dst -Force
            (Get-RcSha256 $dst) | Should -BeExactly (Get-RcSha256 $src) -Because ('the copy of scripts/' + $rel + ' must be the shipped file')
        }
        foreach ($stub in @('ensure-pses.ps1', 'ensure-pssa.ps1')) {
            [System.IO.File]::WriteAllText((Join-Path $scripts $stub), "# stub (dispatch 000326, REL3-C): installs nothing`nexit 0`n", $script:RcUtf8)
        }
        $dbl = Join-Path $root 'double'
        New-Item -ItemType Directory -Force -Path $dbl | Out-Null
        return [pscustomobject]@{ Root = $root; Data = $data; Session = $session; Scripts = $scripts; Double = $dbl
            Log = (Join-Path (Join-Path $data 'logs') 'session-start.log') }
    }

    function script:Start-RcSleeper {
        # A PowerShell process that only sleeps. -Name, when given, is the file name of the script it runs, so its command
        # line names that file (pses-daemon.ps1 / Start-EditorServices.ps1 -- what the reap verifies).
        param($Case, [string]$Name = '')
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:RcHost
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        if ($Name) {
            $dir = Join-Path $Case.Double ([guid]::NewGuid().ToString('N').Substring(0, 6))
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $src = Join-Path $dir $Name
            [System.IO.File]::WriteAllText($src, "Start-Sleep -Seconds 180`n", $script:RcUtf8)
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $src)
        } else {
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-Command', 'Start-Sleep -Seconds 180')
        }
        $p = [System.Diagnostics.Process]::Start($psi)
        [void]$script:RcChildren.Add($p)
        return $p
    }

    function script:Get-RcExitedProcess {
        # A PowerShell process this file started and has already stopped, for a pid no process has (this file keeps its
        # handle, so on Windows the pid is not given to another process while the test runs).
        param($Case)
        $p = Start-RcSleeper -Case $Case
        $p.Kill()
        $p.WaitForExit(15000) | Should -BeTrue
        return $p
    }

    function script:Set-RcRecord {
        # A session record shaped like the daemon's, written as given. -Pid and -PsesPid are JSON text.
        param($Case, [string]$File, [string]$Sid, [string]$DaemonPid, [string]$PsesPid = 'null', [int]$HeartbeatAgeSec = 3600)
        $hb = (Get-Date).AddSeconds(-$HeartbeatAgeSec).ToString('o')
        $text = '{"sessionId":"' + $Sid + '","pid":' + $DaemonPid + ',"pipe":"psls-rel3c-' + $Sid + '","state":"ready","heartbeat":"' + $hb + '","psesPid":' + $PsesPid + '}'
        $path = Join-Path $Case.Session $File
        [System.IO.File]::WriteAllText($path, $text, $script:RcUtf8)
        return [pscustomobject]@{ Path = $path; Text = $text }
    }

    function script:Invoke-RcSessionStart {
        # The real SessionStart hook from the case's copy, as Claude Code runs it, with nothing on stdin (no session id,
        # so it reaps and launches nothing): @{ ExitCode; Log; Stdout }.
        param($Case)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:RcHost
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Case.Scripts 'session-start.ps1'))
        foreach ($name in @($psi.EnvironmentVariables.Keys)) {
            $n = [string]$name
            if ($n.StartsWith('CLAUDE_PLUGIN_OPTION_', [System.StringComparison]::OrdinalIgnoreCase) -or
                $n.StartsWith('POWERSHELL_LSP_', [System.StringComparison]::OrdinalIgnoreCase)) { $psi.EnvironmentVariables.Remove($n) }
        }
        $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $Case.Data
        $p = [System.Diagnostics.Process]::Start($psi)
        [void]$script:RcChildren.Add($p)
        $o = $p.StandardOutput.ReadToEndAsync()
        $e = $p.StandardError.ReadToEndAsync()
        $p.StandardInput.Close()
        $done = $p.WaitForExit(120000)
        if (-not $done) { try { $p.Kill() } catch { } }
        [void]$o.Wait(5000); [void]$e.Wait(5000)
        $log = ''
        if (Test-Path -LiteralPath $Case.Log) { $log = [System.IO.File]::ReadAllText($Case.Log) }
        $code = -999
        if ($done) { $code = $p.ExitCode }
        return [pscustomobject]@{ ExitCode = $code; Log = $log; Stdout = [string]$o.Result; Stderr = [string]$e.Result }
    }

    function script:Wait-RcGone {
        # $true when the process has exited within 15 s.
        param($Process)
        return $Process.WaitForExit(15000)
    }

    function script:Stop-RcProcess {
        # Stop exactly a process this file started, and prove it is gone.
        param($Process)
        if ($null -eq $Process) { return }
        if (-not $Process.HasExited) { try { $Process.Kill() } catch { } }
        [void]$Process.WaitForExit(15000)
        Get-Process -Id $Process.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

AfterAll {
    foreach ($p in @($script:RcChildren)) { try { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(15000) } } catch { } }
    foreach ($r in @($script:RcRoots)) { if ($r) { Remove-PslsRootWithRetry -Path $r } }
}

Describe 'The SessionStart reap handles each session record on its own (dispatch 000326, REL3-C; FU5 review R6)' {

    It 'REL3-C: a record whose pid -- or psesPid -- cannot be read is logged and skipped, and every later record is still reaped' {
        $case = New-RcCase -Tag 'skip'
        $daemon = Start-RcSleeper -Case $case -Name 'pses-daemon.ps1'
        $pses = Start-RcSleeper -Case $case -Name 'Start-EditorServices.ps1'
        $gone = Get-RcExitedProcess -Case $case
        try {
            # Named so the unreadable records come first: the base's reap ended at the first of them.
            $badPid = Set-RcRecord -Case $case -File 'a-unreadable-pid.json' -Sid 'rel3c-a' -DaemonPid '"not a pid"'
            $badPses = Set-RcRecord -Case $case -File 'b-unreadable-psespid.json' -Sid 'rel3c-b' -DaemonPid ([string]$daemon.Id) -PsesPid '{"x":1}'
            $stale = Set-RcRecord -Case $case -File 'c-stale-daemon.json' -Sid 'rel3c-c' -DaemonPid ([string]$daemon.Id) -PsesPid ([string]$pses.Id)
            $dead = Set-RcRecord -Case $case -File 'd-dead-pid.json' -Sid 'rel3c-d' -DaemonPid ([string]$gone.Id)
            $r = Invoke-RcSessionStart -Case $case
            $r.ExitCode | Should -Be 0 -Because ('stderr: ' + $r.Stderr)
            $r.Log | Should -Match 'no session_id on stdin' -Because 'the hook ran to its end'
            # The two unreadable records: logged, skipped, left as they were.
            $r.Log | Should -Match ('reap: skipped session record a-unreadable-pid\.json: its pid or psesPid could not be read as a process id \(.+\); left in place')
            $r.Log | Should -Match ('reap: skipped session record b-unreadable-psespid\.json: its pid or psesPid could not be read as a process id \(.+\); left in place')
            [System.IO.File]::ReadAllText($badPid.Path) | Should -BeExactly $badPid.Text
            [System.IO.File]::ReadAllText($badPses.Path) | Should -BeExactly $badPses.Text
            $r.Log | Should -Not -Match 'reap error' -Because 'no record ended the reap'
            # Every later record is still reaped: the stale daemon and its PSES child are stopped and their record removed;
            # the dead-pid record is cleaned.
            $r.Log | Should -Match ('reap: killing our daemon pid ' + $daemon.Id + ' \(stale heartbeat')
            (Wait-RcGone $daemon) | Should -BeTrue -Because 'the stale daemon after the unreadable records is stopped'
            (Wait-RcGone $pses) | Should -BeTrue -Because 'and so is its PSES child'
            (Test-Path -LiteralPath $stale.Path) | Should -BeFalse
            $r.Log | Should -Match ('reap: dead daemon pid ' + $gone.Id + ' \(session rel3c-d\)')
            (Test-Path -LiteralPath $dead.Path) | Should -BeFalse
        } finally { Stop-RcProcess $daemon; Stop-RcProcess $pses }
    }

    It 'REL3-C control: with every record readable, the reap stops a stale daemon with its PSES child, cleans a dead-pid record, and leaves a fresh daemon and an unverifiable process alone -- as before' {
        $case = New-RcCase -Tag 'ctl'
        $daemon = Start-RcSleeper -Case $case -Name 'pses-daemon.ps1'
        $pses = Start-RcSleeper -Case $case -Name 'Start-EditorServices.ps1'
        $fresh = Start-RcSleeper -Case $case -Name 'pses-daemon.ps1'
        $other = Start-RcSleeper -Case $case
        $gone = Get-RcExitedProcess -Case $case
        try {
            $stale = Set-RcRecord -Case $case -File 'c-stale-daemon.json' -Sid 'rel3c-c' -DaemonPid ([string]$daemon.Id) -PsesPid ([string]$pses.Id)
            $dead = Set-RcRecord -Case $case -File 'd-dead-pid.json' -Sid 'rel3c-d' -DaemonPid ([string]$gone.Id)
            $live = Set-RcRecord -Case $case -File 'e-fresh-daemon.json' -Sid 'rel3c-e' -DaemonPid ([string]$fresh.Id) -HeartbeatAgeSec 5
            $foreign = Set-RcRecord -Case $case -File 'f-not-ours.json' -Sid 'rel3c-f' -DaemonPid ([string]$other.Id)
            $r = Invoke-RcSessionStart -Case $case
            $r.ExitCode | Should -Be 0 -Because ('stderr: ' + $r.Stderr)
            $r.Log | Should -Not -Match 'reap error'
            $r.Log | Should -Not -Match 'skipped session record'
            (Wait-RcGone $daemon) | Should -BeTrue
            (Wait-RcGone $pses) | Should -BeTrue
            (Test-Path -LiteralPath $stale.Path) | Should -BeFalse
            (Test-Path -LiteralPath $dead.Path) | Should -BeFalse
            $fresh.HasExited | Should -BeFalse -Because 'a daemon with a fresh heartbeat is not stale'
            [System.IO.File]::ReadAllText($live.Path) | Should -BeExactly $live.Text
            $r.Log | Should -Match ('reap: pid ' + $other.Id + ' not verifiably ours; leaving it, removing only the stale file')
            $other.HasExited | Should -BeFalse -Because 'a process that is not a verified daemon is never killed'
            (Test-Path -LiteralPath $foreign.Path) | Should -BeFalse
        } finally { Stop-RcProcess $daemon; Stop-RcProcess $pses; Stop-RcProcess $fresh; Stop-RcProcess $other }
    }
}
