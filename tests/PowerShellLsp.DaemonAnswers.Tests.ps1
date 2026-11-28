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
        # The document is named RELATIVE to -WorkingDirectory, the way a caller types it: the client
        # resolves its -File argument against its own working directory.
        param([string[]] $ClientArgs, [string] $WorkingDirectory, [int] $CapMs = 30000)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Get-LspDoubleHost
        $psi.WorkingDirectory = $WorkingDirectory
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

Describe 'ER3 errors -- an initialize answered with an error is a permanent start failure (dispatch 000315, ER3 errors-init)' {
    # RED at base: the response branch kept only `result`, so an error read as a null result and the
    # handshake completed -- the daemon reported ready and analyzed. CONTROL: a successful initialize
    # is the [double] block above, which must still read ready.
    BeforeAll {
        $script:EiCtx = New-LspDoubleRoot -Scenario @{ initialize = @{ mode = 'error'; code = -32002; message = 'double cannot start' } }
        $script:EiCtx = Start-LspDoubleDaemon -Ctx $script:EiCtx -PluginRoot $script:PluginRoot
        $script:EiState = Wait-LspDoubleSessionState -Ctx $script:EiCtx -States @('ready', 'unavailable')
        $script:EiDoc = New-LspDoubleDocument -Ctx $script:EiCtx -Name 'never.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:EiDiag = Invoke-LspDoubleDiagnostics -Ctx $script:EiCtx -File $script:EiDoc
        # A heartbeat later (the daemon rewrites its session record every 10 s) it must still not read ready.
        Start-Sleep -Milliseconds 11000
        $script:EiStateLater = Get-LspDoubleSessionState -Ctx $script:EiCtx
        $script:EiEvents = @(Read-LspDoubleEvents -Ctx $script:EiCtx)
        $script:EiStop = Stop-LspDoubleDaemon -Ctx $script:EiCtx
        $script:EiLog = Read-LspDoubleDaemonLog -Ctx $script:EiCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:EiCtx }

    It 'the stand-in did answer initialize, and with an error (the scenario landed)' {
        (Get-Er3SentCount -Events $script:EiEvents -Method 'initialize' -Mode 'error') | Should -Be 1
        (Get-Er3SentCount -Events $script:EiEvents -Method 'initialize' -Mode 'result') | Should -Be 0
    }

    It 'RED: the daemon serves unavailable and never reports ready' {
        $script:EiState | Should -BeExactly 'unavailable'
        $script:EiStateLater | Should -BeExactly 'unavailable'
        $script:EiLog | Should -Not -Match 'PSES initialized'
        $script:EiLog | Should -Match ([regex]::Escape('PSES answered initialize with an error, server error -32002: double cannot start'))
        [string](Get-Prop $script:EiDiag 'status') | Should -BeExactly 'unavailable'
        @($script:EiEvents | Where-Object { [string](Get-Prop $_ 'method') -eq 'textDocument/didOpen' }).Count | Should -Be 0 -Because 'nothing is analyzed by a server that did not start'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:EiStop.DaemonGone | Should -BeTrue
        $script:EiStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 errors -- a semantic query answered with an error is refused (dispatch 000315, ER3 errors-query)' {
    # RED at base: the error read as a null result, so the query returned ok with zero results and
    # scripts/lsp-query.ps1 exited 0 -- "nothing here" for a question the server failed to answer.
    BeforeAll {
        $script:EqCtx = New-LspDoubleRoot -Scenario @{
            requests = @{
                'textDocument/references' = @{ mode = 'error'; code = -32603; message = 'double says no' }
                'textDocument/definition' = @{ mode = 'null' }
                'textDocument/codeAction' = @{ mode = 'error'; code = -32601; message = 'double has no code actions' }
            }
        }
        $script:EqCtx = Start-LspDoubleDaemon -Ctx $script:EqCtx -PluginRoot $script:PluginRoot
        $script:EqState = Wait-LspDoubleSessionState -Ctx $script:EqCtx -States @('ready', 'unavailable')
        $script:EqDoc = New-LspDoubleDocument -Ctx $script:EqCtx -Name 'query.ps1' -Text ("function Get-Thing { 1 } # DOUBLE-DIAG:alpha`nGet-Thing`n")
        $script:EqRefs = Invoke-DaemonRequest -PipeName $script:EqCtx.Pipe -Request @{
            action = 'query'; op = 'references'; file = $script:EqDoc; line = 2; col = 1 }
        $script:EqDef = Invoke-DaemonRequest -PipeName $script:EqCtx.Pipe -Request @{
            action = 'query'; op = 'definition'; file = $script:EqDoc; line = 2; col = 1 }
        $script:EqRefsClient = Invoke-Er3QueryClient -WorkingDirectory $script:EqCtx.DocsDir -ClientArgs @('references', 'query.ps1', '2', '1', '-SessionId', $script:EqCtx.Session)
        $script:EqDefClient = Invoke-Er3QueryClient -WorkingDirectory $script:EqCtx.DocsDir -ClientArgs @('definition', 'query.ps1', '2', '1', '-SessionId', $script:EqCtx.Session)
        # A diagnostics pass with a finding sends the code-action request the stand-in refuses.
        [System.IO.File]::AppendAllText($script:EqDoc, "# a change, so this pass is analyzed rather than served from the cache`n")
        $script:EqDiag = Invoke-LspDoubleDiagnostics -Ctx $script:EqCtx -File $script:EqDoc
        $script:EqEvents = @(Read-LspDoubleEvents -Ctx $script:EqCtx)
        $script:EqStop = Stop-LspDoubleDaemon -Ctx $script:EqCtx
        $script:EqLog = Read-LspDoubleDaemonLog -Ctx $script:EqCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:EqCtx }

    It 'the daemon was ready and the stand-in answered references with an error (the scenario landed)' {
        $script:EqState | Should -BeExactly 'ready'
        (Get-Er3SentCount -Events $script:EqEvents -Method 'textDocument/references' -Mode 'error') | Should -BeGreaterThan 0
    }

    It 'RED: the query is refused -- ok is false and the error carries the server code and message' {
        $script:EqRefs | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $script:EqRefs 'ok') | Should -BeFalse
        $e = [string](Get-Prop $script:EqRefs 'error')
        $e | Should -Match ([regex]::Escape('server error -32603: double says no'))
        $e | Should -Match ([regex]::Escape('textDocument/references'))
    }

    It 'RED: scripts/lsp-query.ps1 relays the refusal -- exit 4, the server code and message on stderr' {
        $script:EqRefsClient.Exit | Should -Be 4 -Because ('client stdout: ' + $script:EqRefsClient.Out)
        $script:EqRefsClient.Err | Should -Match ([regex]::Escape('server error -32603: double says no'))
    }

    It 'CONTROL: a null result is still an empty answer -- ok, zero results, and the client exits 0' {
        [bool](Get-Prop $script:EqDef 'ok') | Should -BeTrue
        [int](Get-Prop $script:EqDef 'count') | Should -Be 0
        $script:EqDefClient.Exit | Should -Be 0 -Because ('client stderr: ' + $script:EqDefClient.Err)
    }

    It 'an error to codeAction costs that pass its suggested corrections and nothing else, and is logged' {
        (Get-Er3SentCount -Events $script:EqEvents -Method 'textDocument/codeAction' -Mode 'error') | Should -BeGreaterThan 0
        [bool](Get-Prop $script:EqDiag 'ok') | Should -BeTrue
        @($script:EqDiag.PSObject.Properties.Name) | Should -Not -Contain 'status'
        [bool](Get-Prop $script:EqDiag 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:EqDiag) | Should -BeExactly 'alpha'
        $d = @(Get-Prop $script:EqDiag 'diagnostics')[0]
        [string](Get-Prop $d 'correction') | Should -BeExactly ''
        [int](Get-Prop $d 'correctionCount') | Should -Be 0
        $script:EqLog | Should -Match ([regex]::Escape('codeAction: server error -32601: double has no code actions'))
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:EqStop.DaemonGone | Should -BeTrue
        $script:EqStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 cache -- a hit carries the status of the analysis it returns (dispatch 000315, ER3 cache-status)' {
    # RED at base: the hit path returned no status, so a degraded (parser-only) pass came back as a
    # clean one on the next identical request.
    BeforeAll {
        $script:CsCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }) } -WithoutAnalyzer
        $script:CsCtx = Start-LspDoubleDaemon -Ctx $script:CsCtx -PluginRoot $script:PluginRoot
        $script:CsState = Wait-LspDoubleSessionState -Ctx $script:CsCtx -States @('ready', 'unavailable')
        $script:CsDoc = New-LspDoubleDocument -Ctx $script:CsCtx -Name 'degraded.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:CsFirst = Invoke-LspDoubleDiagnostics -Ctx $script:CsCtx -File $script:CsDoc
        $script:CsSecond = Invoke-LspDoubleDiagnostics -Ctx $script:CsCtx -File $script:CsDoc
        $script:CsStop = Stop-LspDoubleDaemon -Ctx $script:CsCtx
        $script:CsLog = Read-LspDoubleDaemonLog -Ctx $script:CsCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:CsCtx }

    It 'with the analyzer module unavailable, the settled pass is degraded' {
        $script:CsState | Should -BeExactly 'ready'
        $script:CsLog | Should -Match 'vendored PSSA dir absent'
        [string](Get-Prop $script:CsFirst 'status') | Should -BeExactly 'degraded'
        [bool](Get-Prop $script:CsFirst 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:CsFirst) | Should -BeExactly 'alpha'
    }

    It 'RED: the identical request that follows is a cache hit that says degraded' {
        [bool](Get-Prop $script:CsSecond 'cached') | Should -BeTrue
        [string](Get-Prop $script:CsSecond 'path') | Should -BeExactly 'cache-hit'
        [string](Get-Prop $script:CsSecond 'status') | Should -BeExactly 'degraded'
        (Get-LspDoubleMessages $script:CsSecond) | Should -BeExactly 'alpha'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:CsStop.DaemonGone | Should -BeTrue
        $script:CsStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 cache -- a hit returns the completed analysis, not a later publication (dispatch 000315, ER3 cache-identity)' {
    # RED at base: the hit returned the live publication slot, so a publication that arrived after
    # the analysis completed -- unsolicited, or provoked by a semantic query re-sending the document --
    # was served as the cached analysis of content it never analyzed.
    BeforeAll {
        $script:CiCtx = New-LspDoubleRoot -Scenario @{
            versionTag = $true
            publish    = @(
                @{ delayMs = 50; tag = '' },
                @{ delayMs = 2500; tag = 'late-'; on = 'open'; uriContains = 'late.ps1' }
            )
        }
        $script:CiCtx = Start-LspDoubleDaemon -Ctx $script:CiCtx -PluginRoot $script:PluginRoot
        $script:CiState = Wait-LspDoubleSessionState -Ctx $script:CiCtx -States @('ready', 'unavailable')

        # (a) An unsolicited second publication, 2.5 s after the open the first pass completed on.
        $script:CiLate = New-LspDoubleDocument -Ctx $script:CiCtx -Name 'late.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:CiLateFirst = Invoke-LspDoubleDiagnostics -Ctx $script:CiCtx -File $script:CiLate
        $lateUri = [regex]::Escape('publishDiagnostics ' + (ConvertTo-FileUri $script:CiLate) + ' ')
        $script:CiLatePublishes = Wait-LspDoubleDaemonLog -Ctx $script:CiCtx -Pattern $lateUri -Count 2 -TimeoutMs 20000
        $script:CiLateSecond = Invoke-LspDoubleDiagnostics -Ctx $script:CiCtx -File $script:CiLate

        # (b) A semantic query re-sends the document (didChange, version 1); the stand-in publishes for it.
        $script:CiQuery = New-LspDoubleDocument -Ctx $script:CiCtx -Name 'requery.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:beta`n")
        $script:CiQueryFirst = Invoke-LspDoubleDiagnostics -Ctx $script:CiCtx -File $script:CiQuery
        $script:CiQueryAnswer = Invoke-DaemonRequest -PipeName $script:CiCtx.Pipe -Request @{
            action = 'query'; op = 'documentSymbol'; file = $script:CiQuery }
        $queryUri = [regex]::Escape('publishDiagnostics ' + (ConvertTo-FileUri $script:CiQuery) + ' ')
        $script:CiQueryPublishes = Wait-LspDoubleDaemonLog -Ctx $script:CiCtx -Pattern $queryUri -Count 2 -TimeoutMs 20000
        $script:CiQuerySecond = Invoke-LspDoubleDiagnostics -Ctx $script:CiCtx -File $script:CiQuery

        $script:CiStop = Stop-LspDoubleDaemon -Ctx $script:CiCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:CiCtx }

    It 'the first pass on each document completed on the first publication' {
        $script:CiState | Should -BeExactly 'ready'
        [bool](Get-Prop $script:CiLateFirst 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:CiLateFirst) | Should -BeExactly 'alpha@v0'
        [bool](Get-Prop $script:CiQueryFirst 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:CiQueryFirst) | Should -BeExactly 'beta@v0'
    }

    It 'the daemon took in the second publication for each document before the identical request (the scenario landed)' {
        $script:CiLatePublishes | Should -BeGreaterOrEqual 2
        $script:CiQueryPublishes | Should -BeGreaterOrEqual 2
        [bool](Get-Prop $script:CiQueryAnswer 'ok') | Should -BeTrue
    }

    It 'RED: after an unsolicited later publication, the identical request returns the completed analysis records' {
        [bool](Get-Prop $script:CiLateSecond 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:CiLateSecond) | Should -BeExactly 'alpha@v0'
    }

    It 'RED: after a semantic query re-sent the document, the identical request returns the completed analysis records' {
        [bool](Get-Prop $script:CiQuerySecond 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:CiQuerySecond) | Should -BeExactly 'beta@v0'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:CiStop.DaemonGone | Should -BeTrue
        $script:CiStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 settle -- settled means the quiet window was seen before the cap (dispatch 000315, ER3 settle)' {
    # RED at base: Get-Diagnostics discarded Invoke-LspPump's verdict and called a pass settled when
    # any publication existed, so a publication that arrived with less than the quiet window left
    # before the cap was served as a settled, ok answer -- and cached.
    # The shipped timing constants (SettleMs 600, MaxWaitMs 5000). The stand-in publishes 4700 ms
    # after the open: inside the cap, with only 300 ms of the 600 ms quiet window left. A publication
    # that slipped past the cap would still be 'incomplete', so the head case cannot pass for the
    # wrong reason; the log line naming the cause proves the publication was held when the cap came.
    BeforeAll {
        $script:StCtx = New-LspDoubleRoot -Scenario @{ publish = @(
                @{ delayMs = 4700; tag = ''; uriContains = 'late-publish.ps1' },
                @{ delayMs = 50; tag = ''; uriContains = 'quiet.ps1' },
                @{ delayMs = 50; tag = ''; uriContains = '__warmup__' }) }
        $script:StCtx = Start-LspDoubleDaemon -Ctx $script:StCtx -PluginRoot $script:PluginRoot
        $script:StState = Wait-LspDoubleSessionState -Ctx $script:StCtx -States @('ready', 'unavailable')
        $script:StLate = New-LspDoubleDocument -Ctx $script:StCtx -Name 'late-publish.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:StQuiet = New-LspDoubleDocument -Ctx $script:StCtx -Name 'quiet.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:beta`n")
        $script:StLateFirst = Invoke-LspDoubleDiagnostics -Ctx $script:StCtx -File $script:StLate
        $script:StLateSecond = Invoke-LspDoubleDiagnostics -Ctx $script:StCtx -File $script:StLate
        $script:StQuietFirst = Invoke-LspDoubleDiagnostics -Ctx $script:StCtx -File $script:StQuiet
        $script:StQuietSecond = Invoke-LspDoubleDiagnostics -Ctx $script:StCtx -File $script:StQuiet
        $script:StStop = Stop-LspDoubleDaemon -Ctx $script:StCtx
        $script:StLog = Read-LspDoubleDaemonLog -Ctx $script:StCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:StCtx }

    It 'RED: a publication with no quiet window before the cap is incomplete, by the existing token' {
        $script:StState | Should -BeExactly 'ready'
        [bool](Get-Prop $script:StLateFirst 'ok') | Should -BeTrue
        [string](Get-Prop $script:StLateFirst 'status') | Should -BeExactly 'incomplete'
        @(Get-Prop $script:StLateFirst 'diagnostics' | Where-Object { $null -ne $_ }).Count | Should -Be 0
        $script:StLog | Should -Match ('analysis did not settle \(cause=no-quiet-window\) -> incomplete: \S*' + [regex]::Escape('late-publish.ps1'))
    }

    It 'RED: nothing is cached -- the identical request is analyzed again rather than served from the cache' {
        [bool](Get-Prop $script:StLateSecond 'cached') | Should -BeFalse
        [string](Get-Prop $script:StLateSecond 'path') | Should -BeExactly 'daemon-analyze'
        [string](Get-Prop $script:StLateSecond 'status') | Should -BeExactly 'incomplete'
    }

    It 'CONTROL: a publication followed by the quiet window is settled, and its identical request is a hit' {
        [bool](Get-Prop $script:StQuietFirst 'ok') | Should -BeTrue
        @($script:StQuietFirst.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:StQuietFirst) | Should -BeExactly 'beta'
        [bool](Get-Prop $script:StQuietSecond 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:StQuietSecond) | Should -BeExactly 'beta'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:StStop.DaemonGone | Should -BeTrue
        $script:StStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 settle -- a scan reports such a file not analyzed, with the existing reason (dispatch 000315, ER3 settle-scan)' {
    # The REAL scripts/lsp-scan.ps1, run as a child of this test under this host, with its data root
    # pointed at the stand-in's. The scan's own daemon settle cap is 15000 ms (Start-ScanDaemon), so
    # the stand-in publishes at 14700 ms -- inside the cap, 300 ms short of the quiet window.
    # SessionStart runs ensure-pses.ps1 and ensure-pssa.ps1 in that root first; both are given their
    # no-op fast path there so neither touches the stand-in or the network: the PSES pin marker beside
    # the stand-in's start script, and a copy of the PSScriptAnalyzer the integration suite's
    # provisioned root holds (provisioned here exactly as the semantic-query block does).
    BeforeAll {
        $shared = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data' }
        New-Item -ItemType Directory -Force -Path $shared | Out-Null
        $prevData = $env:CLAUDE_PLUGIN_DATA
        $env:CLAUDE_PLUGIN_DATA = $shared
        try {
            & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null
        } finally { $env:CLAUDE_PLUGIN_DATA = $prevData }

        $script:SsCtx = New-LspDoubleRoot -Scenario @{ publish = @(
                @{ delayMs = 14700; tag = ''; uriContains = 'scanned.ps1' },
                @{ delayMs = 50; tag = ''; uriContains = '__warmup__' }) }
        $tagMatch = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $script:ScriptsDir 'ensure-pses.ps1')), '(?m)^\$PsesTag\s*=\s*''([^'']+)''')
        $script:SsTag = $tagMatch.Groups[1].Value
        [System.IO.File]::WriteAllText((Join-Path $script:SsCtx.Root ('pses-' + $script:SsTag + '.ok')), 'lsp-double')
        Remove-Item -LiteralPath (Join-Path $script:SsCtx.Root 'modules') -Recurse -Force
        Copy-Item -LiteralPath (Join-Path $shared 'modules') -Destination (Join-Path $script:SsCtx.Root 'modules') -Recurse -Force
        $script:SsDoc = New-LspDoubleDocument -Ctx $script:SsCtx -Name 'scanned.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:SsSarif = Join-Path $script:SsCtx.Root 'scan.sarif'

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Get-LspDoubleHost
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:ScriptsDir 'lsp-scan.ps1'),
            $script:SsCtx.DocsDir, '-Format', 'sarif', '-OutputPath', $script:SsSarif, '-PsHost', (Get-LspDoubleHost))
        $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $script:SsCtx.Root
        foreach ($k in @($psi.EnvironmentVariables.Keys)) {
            if ([string]$k -like 'CLAUDE_PLUGIN_OPTION_*') { $psi.EnvironmentVariables.Remove([string]$k) }
        }
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Close()
        $so = $p.StandardOutput.ReadToEndAsync()
        $se = $p.StandardError.ReadToEndAsync()
        $script:SsExited = $p.WaitForExit(180000)
        if (-not $script:SsExited) { try { $p.Kill() } catch { } }
        [void]$so.Wait(5000); [void]$se.Wait(5000)
        $script:SsExit = if ($script:SsExited) { $p.ExitCode } else { -1 }
        $script:SsErr = [string]$se.Result
        $script:SsDoc2 = $null
        if (Test-Path -LiteralPath $script:SsSarif) { $script:SsDoc2 = [System.IO.File]::ReadAllText($script:SsSarif) | ConvertFrom-Json }
        $script:SsEvents = @(Read-LspDoubleEvents -Ctx $script:SsCtx)
        # The scan stops the daemon it started; the stand-in exits with it. Proven, not assumed.
        $script:SsDoublePid = 0
        if (Test-Path -LiteralPath $script:SsCtx.PidPath) { $script:SsDoublePid = [int]([System.IO.File]::ReadAllText($script:SsCtx.PidPath).Trim()) }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 15000 -and (Test-LspDoubleProcessAlive -ProcessIdValue $script:SsDoublePid)) { Start-Sleep -Milliseconds 200 }
        $script:SsDoubleGone = -not (Test-LspDoubleProcessAlive -ProcessIdValue $script:SsDoublePid)
        $script:SsDaemonsLeft = @(Get-IntegrationDaemonLeak | Where-Object { [string]$_.DataRoot -eq [string]$script:SsCtx.Root }).Count
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:SsCtx }

    It 'the scan ran against the stand-in, which published once for the file' {
        $script:SsExited | Should -BeTrue
        $script:SsDoc2 | Should -Not -BeNullOrEmpty -Because ('lsp-scan stderr: ' + $script:SsErr)
        @($script:SsEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'method') -eq 'textDocument/publishDiagnostics' -and
                [string](Get-Prop $_ 'uri') -match 'scanned\.ps1$' }).Count | Should -BeGreaterThan 0
    }

    It 'RED: the scan reports the file NOT analyzed, with the existing reason analysis-not-settled' {
        $inv = @($script:SsDoc2.runs[0].invocations)[0]
        [bool](Get-Prop $inv 'executionSuccessful') | Should -BeFalse
        $notes = @(@(Get-Prop $inv 'toolExecutionNotifications') | Where-Object { [string](Get-Prop (Get-Prop $_ 'message') 'text') -match 'scanned\.ps1' })
        $notes.Count | Should -Be 1
        @(Get-Prop (Get-Prop $notes[0] 'properties') 'reasons') | Should -Contain 'analysis-not-settled'
        $script:SsErr | Should -Match 'could NOT be analyzed'
    }

    It 'the scan left no daemon and no server running from this root' {
        $script:SsDoublePid | Should -BeGreaterThan 0
        $script:SsDoubleGone | Should -BeTrue
        $script:SsDaemonsLeft | Should -Be 0
    }
}
