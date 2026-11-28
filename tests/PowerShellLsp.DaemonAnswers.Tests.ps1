#Requires -Version 5.1

# The daemon's answers mean what they say (dispatch 000315, ER3; enterprise review 2026-11-26,
# findings ER-F04, ER-F03 and ER-F09).
#
# WHAT IS UNDER TEST. Places where pses-daemon.ps1 reported more than it knew: a server error read
# as an empty answer (ER-F04), a cache hit that returned another analysis's records or forgot that
# its pass was degraded (ER-F03), a pass called settled that had no quiet window (ER-F03), and two
# files that differ only in case treated as one (ER-F09).
#
# THE INSTRUMENT. Every behavioural test here drives the REAL daemon -- the shipped
# scripts/pses-daemon.ps1, launched as its own process under the host running this file -- against
# a SCRIPTED language server: tests/fixtures/lsp-double/Start-EditorServices.ps1, staged as the
# bundle's start script in a temporary data root (tests/LspDouble.Common.ps1). The daemon starts it
# exactly as it starts PowerShell Editor Services; nothing in the daemon knows it is there. That is
# what lets a test choose what the server answers -- an error to initialize, an error to one request,
# a second publication after the analysis completed -- which the real server cannot be made to do.
#
# RED AT BASE. Each case named RED below fails against the daemon at the base commit of dispatch
# 000315 (79f1622) and passes at its head; each CONTROL passes at both. The measurements are in the
# dispatch's artifacts.
#
# Every test stops exactly the processes it started -- the daemon it launched and the stand-in that
# daemon launched -- and proves both are gone.
#
# Run via tests/run-tests.ps1 (auto-discovered); -FullNameFilter '*000315,*' selects this file.
#
# ASCII-only (Windows PowerShell 5.1 reads a UTF-8-without-BOM file through Windows-1252).

BeforeAll {
    $script:PluginRoot = Split-Path -Parent $PSScriptRoot
    $script:ScriptsDir = Join-Path $script:PluginRoot 'scripts'
    $script:QueryPath = Join-Path $script:ScriptsDir 'lsp-query.ps1'
    . (Join-Path $script:ScriptsDir 'lib/lsp-common.ps1')
    . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
    . (Join-Path $PSScriptRoot 'LspDouble.Common.ps1')

    function Invoke-Er3QueryClient {
        # One run of the REAL scripts/lsp-query.ps1 under this host: @{ Exit; Out; Err }. Streams go
        # to the process's own pipes and are read asynchronously -- never merged into this runspace,
        # where Windows PowerShell 5.1 would turn the client's stderr into a terminating error.
        param([string[]] $ClientArgs, [int] $CapMs = 30000)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Get-LspDoubleHost
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi (@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:QueryPath) + @($ClientArgs))
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Close()
        $so = $p.StandardOutput.ReadToEndAsync()
        $se = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($CapMs)) {
            try { $p.Kill() } catch { }
            return @{ Exit = -1; Out = ''; Err = 'lsp-query.ps1 did not exit within ' + $CapMs + 'ms' }
        }
        [void]$so.Wait(5000)
        [void]$se.Wait(5000)
        return @{ Exit = $p.ExitCode; Out = [string]$so.Result; Err = [string]$se.Result }
    }

    function Get-Er3SentCount {
        # How many messages the stand-in SENT for -Method (optionally of one -Mode).
        param([object[]] $Events, [string] $Method, [string] $Mode = '')
        return @($Events | Where-Object {
                [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'method') -eq $Method -and
                ([string]::IsNullOrEmpty($Mode) -or [string](Get-Prop $_ 'mode') -eq $Mode) }).Count
    }
}

Describe 'ER3 double -- the scripted language server, driven by a real daemon (dispatch 000315, ER3 double)' {
    # The CONTROL every other case rests on: an ordinary scripted session -- initialize answered,
    # one publication, then quiet -- reads exactly as a real one does, at base and at head.
    BeforeAll {
        $script:DblCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }) }
        $script:DblCtx = Start-LspDoubleDaemon -Ctx $script:DblCtx -PluginRoot $script:PluginRoot
        $script:DblState = Wait-LspDoubleSessionState -Ctx $script:DblCtx -States @('ready', 'unavailable')
        $script:DblDoc = New-LspDoubleDocument -Ctx $script:DblCtx -Name 'ordinary.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`nWrite-Output 2`n")
        $script:DblFirst = Invoke-LspDoubleDiagnostics -Ctx $script:DblCtx -File $script:DblDoc
        $script:DblSecond = Invoke-LspDoubleDiagnostics -Ctx $script:DblCtx -File $script:DblDoc
        $script:DblEvents = @(Read-LspDoubleEvents -Ctx $script:DblCtx)
        $script:DblStop = Stop-LspDoubleDaemon -Ctx $script:DblCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:DblCtx }

    It 'the daemon started the stand-in from the bundle path, with -Stdio, under this host, and completed the handshake' {
        $start = @($script:DblEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'start' })
        $start.Count | Should -Be 1
        [bool](Get-Prop $start[0] 'stdio') | Should -BeTrue
        [string](Get-Prop $start[0] 'host') | Should -BeExactly ([string]$PSVersionTable.PSEdition)
        (Get-Er3SentCount -Events $script:DblEvents -Method 'initialize' -Mode 'result') | Should -Be 1
        $script:DblState | Should -BeExactly 'ready'
    }

    It 'CONTROL: an ordinary session (initialize, one publication, quiet) reads settled and ok' {
        $script:DblFirst | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $script:DblFirst 'ok') | Should -BeTrue
        @($script:DblFirst.PSObject.Properties.Name) | Should -Not -Contain 'status'
        [string](Get-Prop $script:DblFirst 'path') | Should -BeExactly 'daemon-analyze'
        [bool](Get-Prop $script:DblFirst 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:DblFirst) | Should -BeExactly 'alpha'
    }

    It 'CONTROL: the identical request that follows is a cache hit with the same records and no status' {
        [bool](Get-Prop $script:DblSecond 'cached') | Should -BeTrue
        @($script:DblSecond.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:DblSecond) | Should -BeExactly 'alpha'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:DblStop.DaemonPid | Should -BeGreaterThan 0
        $script:DblStop.DoublePid | Should -BeGreaterThan 0
        $script:DblStop.DaemonGone | Should -BeTrue
        $script:DblStop.DoubleGone | Should -BeTrue
    }

    It 'no file under scripts/ names the stand-in -- it is test-only' {
        $hits = @(Get-ChildItem -LiteralPath $script:ScriptsDir -Recurse -File | Where-Object {
                $t = [System.IO.File]::ReadAllText($_.FullName)
                $t.Contains('lsp-double') -or $t.Contains('LspDouble') -or $t.Contains('DOUBLE-DIAG') })
        @($hits | ForEach-Object { $_.FullName }) -join ',' | Should -BeExactly ''
        @(Get-ChildItem -LiteralPath $script:ScriptsDir -Recurse -File).Count | Should -BeGreaterThan 10 -Because 'the search must have had files to search'
    }
}
