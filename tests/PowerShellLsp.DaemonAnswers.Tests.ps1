#Requires -Version 5.1

# The daemon's answers mean what they say (dispatch 000315, ER3; enterprise review 2026-11-26,
# findings ER-F04, ER-F03 and ER-F09).
#
# WHAT IS UNDER TEST. Places where pses-daemon.ps1 reported more than it knew: a server error read
# as an empty answer (ER-F04), a cache hit that returned another analysis's records or forgot that
# its pass was degraded (ER-F03), and two files that differ only in case treated as one (ER-F09).
# The leg's [settle] track (a pass called settled that had no quiet window, ER-F03) is NOT landed:
# ruling ER3-R4 lets it land only on a zero count, and the successor run's count at the base was
# not zero on Windows PowerShell 5.1, so the settle decision is the base's and its tests are not here.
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
# Dispatch 000319 (leg FU1, review R9 of 000315) adds two Describes beside the [cache] ones: a settings push is an
# event for every open document, and a CONTROL that with PSES's own timing the push leaves caching as it was. The
# RED cases fail against the daemon at that dispatch's base (19d4320) and pass at its head; -FullNameFilter
# '*000319,*' selects the two. ER3's Describes are unchanged, and the filter '*000315,*' above now selects them only.
# Dispatch 000327 adds session C to that CONTROL (review F10 of 000319): with no settings file nothing is counted. It
# passes over the daemon of 000327's base (d63d7b9) and head -- the daemon was right there -- and fails on the review's
# mutant G, a guard that counts the push whenever one is due; '*000327*' selects it.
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
        # How many messages the stand-in recorded sending for -Method (optionally of one -Mode). It records each just
        # before it writes it, so this counts what it sent, not what arrived: the daemon's log and answers say that.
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
        # A semantic query too (review R2): the query path must honour 'unavailable' as the diagnostics path does.
        $script:EiQuery = Invoke-DaemonRequest -PipeName $script:EiCtx.Pipe -Request @{
            action = 'query'; op = 'references'; file = $script:EiDoc; line = 1; col = 1 }
        $script:EiQueryClient = Invoke-Er3QueryClient -WorkingDirectory $script:EiCtx.DocsDir -ClientArgs @('references', 'never.ps1', '1', '1', '-SessionId', $script:EiCtx.Session)
        # A heartbeat later (the daemon rewrites its session record every 10 s) it must still not read ready -- and the
        # server that refused to start must be gone while the daemon is still up (review R4: on Windows PowerShell 5.1
        # Kill($true) does not exist, and the failed server used to live as long as the daemon).
        Start-Sleep -Milliseconds 11000
        $script:EiStateLater = Get-LspDoubleSessionState -Ctx $script:EiCtx
        $script:EiServerPid = $(if (Test-Path -LiteralPath $script:EiCtx.PidPath) { [int]([System.IO.File]::ReadAllText($script:EiCtx.PidPath).Trim()) } else { 0 })
        $script:EiServerAliveWhileDaemonUp = Test-LspDoubleProcessAlive -ProcessIdValue $script:EiServerPid
        $script:EiDaemonUp = -not $script:EiCtx.Proc.HasExited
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

    It 'a semantic query is refused too -- ok=false naming unavailable, and the query client exits 4 (review R2)' {
        [bool](Get-Prop $script:EiQuery 'ok') | Should -BeFalse
        [string](Get-Prop $script:EiQuery 'error') | Should -Match 'unavailable'
        $script:EiQueryClient.Exit | Should -Be 4 -Because ('client stdout: ' + $script:EiQueryClient.Out)
        $script:EiQueryClient.Err | Should -Match 'unavailable'
        @($script:EiEvents | Where-Object { [string](Get-Prop $_ 'method') -eq 'textDocument/references' }).Count | Should -Be 0 -Because 'no request reaches a server that did not start'
    }

    It 'the server that refused to start is stopped while the daemon stays up (review R4)' {
        $script:EiServerPid | Should -BeGreaterThan 0
        $script:EiDaemonUp | Should -BeTrue
        $script:EiServerAliveWhileDaemonUp | Should -BeFalse
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:EiStop.DaemonGone | Should -BeTrue
        $script:EiStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:EiStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 errors -- an initialize answered with an error on a RESPAWN is permanent too (dispatch 000315, ER3 errors-respawn)' {
    # Review finding R3. A server that dies mid-session is re-spawned under the supervised budget; when the new one
    # answers initialize with an error, starting it again changes nothing. RED at 06208ab: the respawn failed and the
    # NEXT loop declared it a "first-start" failure; on Windows PowerShell 5.1 the respawned server outlived it (R4).
    # The daemon stops that server the moment it has read the refusal. The first It reads the server's own record of sending
    # it, the second the daemon's record of receiving it. The server's record used to follow the write, so a stop between the
    # two lost it, now and then, in the container-pwsh CI job (dispatch 000321). The refusing server therefore stands still for
    # 5 s after its answer: the stop lands there every time, on every host, and the first It holds only because the stand-in
    # records a message before it writes it.
    BeforeAll {
        $script:ErCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }) }
        $script:ErCtx = Start-LspDoubleDaemon -Ctx $script:ErCtx -PluginRoot $script:PluginRoot
        $script:ErState = Wait-LspDoubleSessionState -Ctx $script:ErCtx -States @('ready', 'unavailable')
        $script:ErDoc = New-LspDoubleDocument -Ctx $script:ErCtx -Name 'respawn.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:ErFirst = Invoke-LspDoubleDiagnostics -Ctx $script:ErCtx -File $script:ErDoc
        # The next server this root starts refuses initialize; then the running one dies (it is this test's own:
        # started by the daemon this test started, identified by the pid it recorded in this root).
        [System.IO.File]::WriteAllText((Join-Path $script:ErCtx.BundleDir 'lsp-double-scenario.json'),
            (@{ initialize = @{ mode = 'error'; code = -32002; message = 'double cannot start again' }; pauseAfterSendMs = 5000 } | ConvertTo-Json -Depth 6),
            (New-Object System.Text.UTF8Encoding($false)))
        $script:ErFirstServer = [int]([System.IO.File]::ReadAllText($script:ErCtx.PidPath).Trim())
        Stop-Process -Id $script:ErFirstServer -Force
        $script:ErLater = Wait-LspDoubleSessionState -Ctx $script:ErCtx -States @('unavailable') -TimeoutMs 30000
        # A few idle-loop iterations more, so a second attempt would show if the budget were still being spent.
        Start-Sleep -Milliseconds 3000
        $script:ErSecondServer = [int]([System.IO.File]::ReadAllText($script:ErCtx.PidPath).Trim())
        $script:ErSecondAlive = Test-LspDoubleProcessAlive -ProcessIdValue $script:ErSecondServer
        $script:ErDiag = Invoke-LspDoubleDiagnostics -Ctx $script:ErCtx -File $script:ErDoc
        $script:ErEvents = @(Read-LspDoubleEvents -Ctx $script:ErCtx)
        $script:ErStop = Stop-LspDoubleDaemon -Ctx $script:ErCtx
        $script:ErLog = Read-LspDoubleDaemonLog -Ctx $script:ErCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:ErCtx }

    It 'the first server came up and answered; the respawned one answered initialize with an error (the scenario landed)' {
        $script:ErState | Should -BeExactly 'ready'
        (Get-LspDoubleMessages $script:ErFirst) | Should -BeExactly 'alpha'
        $script:ErSecondServer | Should -Not -Be $script:ErFirstServer
        (Get-Er3SentCount -Events $script:ErEvents -Method 'initialize' -Mode 'error') | Should -Be 1
        $starts = @($script:ErEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'start' })
        $starts.Count | Should -Be 2 -Because 'one server before the kill and one respawned after it'
        [int](Get-Prop $starts[1] 'pauseAfterSendMs') | Should -Be 5000 -Because 'the refusing server must stand still after its answer, or the stop need not land there'
    }

    It 'the respawn is a permanent failure: unavailable, said as a respawn, after one attempt' {
        $script:ErLater | Should -BeExactly 'unavailable'
        [string](Get-Prop $script:ErDiag 'status') | Should -BeExactly 'unavailable'
        $script:ErLog | Should -Match ([regex]::Escape('respawned PSES answered initialize with an error (server error -32002: double cannot start again); serving unavailable (permanent this session)'))
        $script:ErLog | Should -Not -Match 'first-start PSES did not initialize'
        ([regex]::Matches($script:ErLog, 're-spawn attempt \d+/')).Count | Should -Be 1
    }

    It 'the respawned server that refused to start is stopped while the daemon stays up (review R4)' {
        $script:ErSecondAlive | Should -BeFalse
    }

    It 'stopped exactly the processes it started, and all are gone' {
        $script:ErStop.DaemonGone | Should -BeTrue
        $script:ErStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:ErStop.DoubleGone | Should -BeTrue
        Test-LspDoubleProcessAlive -ProcessIdValue $script:ErFirstServer | Should -BeFalse
    }
}

Describe 'ER3 errors -- a semantic query answered with an error is refused (dispatch 000315, ER3 errors-query)' {
    # RED at base: the error read as a null result, so the query returned ok with zero results and
    # scripts/lsp-query.ps1 exited 0 -- "nothing here" for a question the server failed to answer.
    BeforeAll {
        # The code-action request is refused the FIRST time and answered with an edit at the finding the second time
        # (review R7): so the absent correction on the first pass is the error's doing, and the second pass shows the
        # error cost that pass alone.
        $eqText = "function Get-Thing { 1 } # DOUBLE-DIAG:alpha`nGet-Thing`n"
        $col0 = $eqText.IndexOf('DOUBLE-DIAG')
        $fix = @{ title = 'fix'; kind = 'quickfix'; edit = @{ changes = @{ 'file:///any' = @(
                        @{ range = @{ start = @{ line = 0; character = $col0 }; end = @{ line = 0; character = ($col0 + 17) } }; newText = 'FIXED' }) } } }
        $script:EqCtx = New-LspDoubleRoot -Scenario @{
            requests = @{
                'textDocument/references' = @{ mode = 'error'; code = -32603; message = 'double says no' }
                'textDocument/definition' = @{ mode = 'null' }
                'textDocument/codeAction' = @{ sequence = @(
                        @{ mode = 'error'; code = -32601; message = 'double has no code actions' },
                        @{ mode = 'result'; result = @($fix) }) }
            }
        }
        $script:EqCtx = Start-LspDoubleDaemon -Ctx $script:EqCtx -PluginRoot $script:PluginRoot
        $script:EqState = Wait-LspDoubleSessionState -Ctx $script:EqCtx -States @('ready', 'unavailable')
        $script:EqDoc = New-LspDoubleDocument -Ctx $script:EqCtx -Name 'query.ps1' -Text $eqText
        $script:EqRefs = Invoke-DaemonRequest -PipeName $script:EqCtx.Pipe -Request @{
            action = 'query'; op = 'references'; file = $script:EqDoc; line = 2; col = 1 }
        $script:EqDef = Invoke-DaemonRequest -PipeName $script:EqCtx.Pipe -Request @{
            action = 'query'; op = 'definition'; file = $script:EqDoc; line = 2; col = 1 }
        $script:EqRefsClient = Invoke-Er3QueryClient -WorkingDirectory $script:EqCtx.DocsDir -ClientArgs @('references', 'query.ps1', '2', '1', '-SessionId', $script:EqCtx.Session)
        $script:EqDefClient = Invoke-Er3QueryClient -WorkingDirectory $script:EqCtx.DocsDir -ClientArgs @('definition', 'query.ps1', '2', '1', '-SessionId', $script:EqCtx.Session)
        # A diagnostics pass with a finding sends the code-action request the stand-in refuses.
        [System.IO.File]::AppendAllText($script:EqDoc, "# a change, so this pass is analyzed rather than served from the cache`n")
        $script:EqDiag = Invoke-LspDoubleDiagnostics -Ctx $script:EqCtx -File $script:EqDoc
        # The next pass, on changed content: its code-action request is answered.
        [System.IO.File]::AppendAllText($script:EqDoc, "# a second change`n")
        $script:EqDiag2 = Invoke-LspDoubleDiagnostics -Ctx $script:EqCtx -File $script:EqDoc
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

    It 'CONTROL: the next pass, whose code-action request is answered, carries its correction -- the error cost that pass alone' {
        (Get-Er3SentCount -Events $script:EqEvents -Method 'textDocument/codeAction' -Mode 'result') | Should -BeGreaterThan 0
        [bool](Get-Prop $script:EqDiag2 'ok') | Should -BeTrue
        @($script:EqDiag2.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:EqDiag2) | Should -BeExactly 'alpha'
        $d2 = @(Get-Prop $script:EqDiag2 'diagnostics')[0]
        [string](Get-Prop $d2 'correction') | Should -BeExactly 'FIXED'
        [int](Get-Prop $d2 'correctionCount') | Should -Be 1
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:EqStop.DaemonGone | Should -BeTrue
        $script:EqStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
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
        $script:CsStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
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
        $script:CiStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:CiStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 cache -- after a pass that did not settle, content analyzed before returns its own analysis (dispatch 000315, ER3 cache-revert)' {
    # RED at base: a pass that did not settle refilled the publication slot EMPTY while the hash of the
    # earlier settled pass stayed recorded, so going back to that earlier content was a cache hit on the
    # empty slot -- zero records and no status, a clean answer for content that has a finding.
    BeforeAll {
        # The stand-in publishes for an OPEN and never for a change, so the change below cannot settle.
        $script:CrCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = ''; on = 'open' }) }
        $script:CrCtx = Start-LspDoubleDaemon -Ctx $script:CrCtx -PluginRoot $script:PluginRoot
        $script:CrState = Wait-LspDoubleSessionState -Ctx $script:CrCtx -States @('ready', 'unavailable')
        $script:CrFirstText = "Write-Output 1 # DOUBLE-DIAG:alpha`n"
        $script:CrDoc = New-LspDoubleDocument -Ctx $script:CrCtx -Name 'revert.ps1' -Text $script:CrFirstText
        $script:CrFirst = Invoke-LspDoubleDiagnostics -Ctx $script:CrCtx -File $script:CrDoc
        [System.IO.File]::WriteAllText($script:CrDoc, "Write-Output 2 # DOUBLE-DIAG:beta`n", (New-Object System.Text.UTF8Encoding($false)))
        $script:CrChanged = Invoke-LspDoubleDiagnostics -Ctx $script:CrCtx -File $script:CrDoc
        [System.IO.File]::WriteAllText($script:CrDoc, $script:CrFirstText, (New-Object System.Text.UTF8Encoding($false)))
        $script:CrBack = Invoke-LspDoubleDiagnostics -Ctx $script:CrCtx -File $script:CrDoc
        $script:CrStop = Stop-LspDoubleDaemon -Ctx $script:CrCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:CrCtx }

    It 'the first content settled, and the change to other content did not (the scenario landed)' {
        $script:CrState | Should -BeExactly 'ready'
        @($script:CrFirst.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:CrFirst) | Should -BeExactly 'alpha'
        [string](Get-Prop $script:CrChanged 'status') | Should -BeExactly 'incomplete'
    }

    It 'RED: back on the first content, the hit returns that analysis records -- not an empty, clean set' {
        [bool](Get-Prop $script:CrBack 'cached') | Should -BeTrue
        @($script:CrBack.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:CrBack) | Should -BeExactly 'alpha'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:CrStop.DaemonGone | Should -BeTrue
        $script:CrStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:CrStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 cache -- a pass that began with an earlier event unanswered is never stored (dispatch 000315, ER3 cache-stale)' {
    # Review finding R1. PSES publishes without a document version, so the late answer to EARLIER text can land in a
    # later pass's window and be taken for its answer -- pre-existing, and the served answer is unchanged here. What
    # must not happen is that the cache keeps it: at 06208ab that pass was stored under the NEW text's hash, and every
    # identical request was served the earlier text's records (RED, measured there). Now a pass that begins while an
    # earlier event for the document is unanswered is not stored, and caching resumes once the document is quiet.
    # WHICH PASS AN ANSWER LANDS IN IS DECIDED BY THE MESSAGES (dispatch 000321): the stand-in holds its answer to the open,
    # and its answer to the first change, until the document's next change arrives. So the first pass runs out its 5000 ms cap
    # with the open unanswered, the second takes the open's answer, and the third begins with the first change unanswered --
    # however long the requests take to follow one another. The answers used to come on a schedule, 7000 ms after the open and
    # 3000 ms after each change. That left the third request 0.1 to 0.5 s to spare on an unloaded host (measured on both); one
    # that came later began with nothing unanswered, so its pass was stored, and the fourth request, expected to analyze, was
    # a hit.
    BeforeAll {
        $script:SxCtx = New-LspDoubleRoot -Scenario @{
            versionTag = $true
            publish    = @(
                @{ delayMs = 50; tag = ''; on = 'open'; holdUntilChange = $true; uriContains = 'stale.ps1' },
                @{ delayMs = 50; tag = ''; on = 'change'; versions = @(1); holdUntilChange = $true; uriContains = 'stale.ps1' },
                @{ delayMs = 1500; tag = ''; on = 'change'; versions = @(2, 3); uriContains = 'stale.ps1' },
                @{ delayMs = 50; tag = ''; uriContains = '__warmup__' })
        }
        $script:SxCtx = Start-LspDoubleDaemon -Ctx $script:SxCtx -PluginRoot $script:PluginRoot
        $script:SxState = Wait-LspDoubleSessionState -Ctx $script:SxCtx -States @('ready', 'unavailable')
        $script:SxDoc = New-LspDoubleDocument -Ctx $script:SxCtx -Name 'stale.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:Sx1 = Invoke-LspDoubleDiagnostics -Ctx $script:SxCtx -File $script:SxDoc
        [System.IO.File]::WriteAllText($script:SxDoc, "Write-Output 2 # DOUBLE-DIAG:beta`n", (New-Object System.Text.UTF8Encoding($false)))
        $script:Sx2 = Invoke-LspDoubleDiagnostics -Ctx $script:SxCtx -File $script:SxDoc
        $script:Sx3 = Invoke-LspDoubleDiagnostics -Ctx $script:SxCtx -File $script:SxDoc
        # Let every outstanding answer arrive; the document is then quiet, and the next settled pass is stored. The daemon's
        # own log says when: it has taken in an answer to the open and to each of the two changes, three in all.
        $script:SxAnswers = Wait-LspDoubleDaemonLog -Ctx $script:SxCtx -Count 3 -TimeoutMs 20000 `
            -Pattern ([regex]::Escape('publishDiagnostics ' + (ConvertTo-FileUri $script:SxDoc) + ' '))
        $script:Sx4 = Invoke-LspDoubleDiagnostics -Ctx $script:SxCtx -File $script:SxDoc
        $script:Sx5 = Invoke-LspDoubleDiagnostics -Ctx $script:SxCtx -File $script:SxDoc
        $script:SxStop = Stop-LspDoubleDaemon -Ctx $script:SxCtx
        $script:SxLog = Read-LspDoubleDaemonLog -Ctx $script:SxCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:SxCtx }

    It 'the race formed: the open went unanswered within the cap, and the next pass took its late answer (pre-existing, served as before)' {
        $script:SxState | Should -BeExactly 'ready'
        [string](Get-Prop $script:Sx1 'status') | Should -BeExactly 'incomplete'
        (Get-LspDoubleMessages $script:Sx2) | Should -BeExactly 'alpha@v0'
    }

    It 'RED at 06208ab: that pass is not stored, and the identical request is not served the earlier text answer' {
        $script:SxLog | Should -Match ([regex]::Escape('not cached: 1 earlier event(s) for this document were unanswered when the pass began'))
        [bool](Get-Prop $script:Sx3 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Sx3) | Should -Match '^beta@v'
    }

    It 'once the document is quiet, a settled pass is stored again and its identical request is a hit' {
        $script:SxAnswers | Should -Be 3 -Because 'the document is quiet once the open and both changes are answered, and no request came in between'
        [bool](Get-Prop $script:Sx4 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Sx4) | Should -Match '^beta@v'
        [bool](Get-Prop $script:Sx5 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:Sx5) | Should -BeExactly (Get-LspDoubleMessages $script:Sx4)
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:SxStop.DaemonGone | Should -BeTrue
        $script:SxStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:SxStop.DoubleGone | Should -BeTrue
    }
}

Describe 'FU1 cache -- a settings push is an event for every open document (dispatch 000319, FU1 settings-push)' {
    # Dispatch 000319 (leg FU1): review finding R9 of dispatch 000315, its path through a settings push; owner ruling
    # FU1-R1, option (b). (R9 has a second PSES path, with no push -- a pushed settings file deleted mid-session --
    # which this leg's review measured and which is left to leg B2.) PSES v4.6.0 answers a configuration change with
    # an EMPTY publication for every document it has open, and a publication carries no document version. The push
    # that carries the settings file goes out on the daemon's first diagnostics request when one resolves
    # (Initialize-PssaSettings; the handshake's push before it finds nothing open), so a document a semantic query
    # opened before that push gets the empty list, and it can land inside the document's next pass, after its change:
    # the pass settles on it and serves zero records (review R1's residual, served as before and not changed here).
    # RED at the base 19d4320: that pass was also STORED, so every identical request was served zero records from the
    # cache -- a false clean. Now the push counts as one unanswered event for every document open at that moment, a
    # pass that begins with it unanswered is not stored, and caching resumes once the document's next publication has
    # answered it. CONTROL: a document opened after the push is stored as before.
    # The stand-in answers each open 50 ms after it and each change 3000 ms after it, and sends the push's empty list to
    # pushed.ps1 1200 ms after the push (inside that request's own pass) and to other.ps1 3200 ms after it (inside the
    # next request's pass, which is for other.ps1: the push counts for every open document, not only the requested one).
    BeforeAll {
        $script:SpCtx = New-LspDoubleRoot -Scenario @{
            publish             = @(
                @{ delayMs = 50; tag = ''; on = 'open' },
                @{ delayMs = 3000; tag = ''; on = 'change' })
            configurationChange = @(
                @{ delayMs = 1200; uriContains = 'pushed.ps1' },
                @{ delayMs = 3200; uriContains = 'other.ps1' })
        }
        $script:SpCtx = Start-LspDoubleDaemon -Ctx $script:SpCtx -PluginRoot $script:PluginRoot
        $script:SpState = Wait-LspDoubleSessionState -Ctx $script:SpCtx -States @('ready', 'unavailable')
        # A repository settings file, so the first diagnostics request sends the settings push.
        $script:SpSettings = New-LspDoubleDocument -Ctx $script:SpCtx -Name 'PSScriptAnalyzerSettings.psd1' -Text ("@{ ExcludeRules = @('PSAvoidUsingWriteHost') }`n")
        $script:SpPushed = New-LspDoubleDocument -Ctx $script:SpCtx -Name 'pushed.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:alpha`n")
        $script:SpOther = New-LspDoubleDocument -Ctx $script:SpCtx -Name 'other.ps1' -Text ("Write-Output 2 # DOUBLE-DIAG:delta`n")
        $script:SpLater = New-LspDoubleDocument -Ctx $script:SpCtx -Name 'later.ps1' -Text ("Write-Output 3 # DOUBLE-DIAG:gamma`n")
        $script:SpPushedUri = ConvertTo-FileUri $script:SpPushed
        $script:SpOtherUri = ConvertTo-FileUri $script:SpOther
        $script:SpLaterUri = ConvertTo-FileUri $script:SpLater
        # Semantic queries open pushed.ps1 and other.ps1 BEFORE any settings push; then wait until each open is answered.
        $script:SpQ1 = Invoke-DaemonRequest -PipeName $script:SpCtx.Pipe -Request @{ action = 'query'; op = 'documentSymbol'; file = $script:SpPushed }
        $script:SpQ2 = Invoke-DaemonRequest -PipeName $script:SpCtx.Pipe -Request @{ action = 'query'; op = 'documentSymbol'; file = $script:SpOther }
        $script:SpOpenAnswers = @(
            (Wait-LspDoubleDaemonLog -Ctx $script:SpCtx -Pattern ([regex]::Escape('publishDiagnostics ' + $script:SpPushedUri + ' count=1'))),
            (Wait-LspDoubleDaemonLog -Ctx $script:SpCtx -Pattern ([regex]::Escape('publishDiagnostics ' + $script:SpOtherUri + ' count=1'))))
        # The first diagnostics request sends the push. Its own pass takes pushed.ps1's empty list, the next one other.ps1's.
        $script:Sp1 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpPushed
        $script:Sp2 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpOther
        # The identical requests, nothing changed on disk.
        $script:Sp3 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpPushed
        $script:Sp4 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpOther
        # CONTROL: a document opened after the push, and its identical request.
        $script:Sp5 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpLater
        $script:Sp6 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpLater
        # Caching resumes. pushed.ps1 is quiet by now (every answer it was owed has arrived), so a settled pass of it has
        # been stored: Sp3's, which began after the push was answered -- or Sp7's, if load delayed Sp1's answer past
        # Sp3's start (the margin is under a second) -- and Sp8 is a hit either way. other.ps1's change answer arrived
        # during Sp3, seconds before Sp4 began, so Sp4 was stored and its identical request Sp9 is a hit.
        $script:Sp7 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpPushed
        $script:Sp8 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpPushed
        $script:Sp9 = Invoke-LspDoubleDiagnostics -Ctx $script:SpCtx -File $script:SpOther
        $script:SpEvents = @(Read-LspDoubleEvents -Ctx $script:SpCtx)
        $script:SpStop = Stop-LspDoubleDaemon -Ctx $script:SpCtx
        $script:SpLog = Read-LspDoubleDaemonLog -Ctx $script:SpCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:SpCtx }

    It 'the scenario landed: both documents were opened and answered before the push, which carried the settings file, and the stand-in sent its empty list to exactly those two' {
        $script:SpState | Should -BeExactly 'ready'
        [bool](Get-Prop $script:SpQ1 'ok') | Should -BeTrue
        [bool](Get-Prop $script:SpQ2 'ok') | Should -BeTrue
        $script:SpOpenAnswers[0] | Should -BeGreaterOrEqual 1
        $script:SpOpenAnswers[1] | Should -BeGreaterOrEqual 1
        # The handshake's push finds nothing open; the settings push finds the two documents the queries opened.
        $cfg = @($script:SpEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'configuration' })
        $cfg.Count | Should -Be 2
        [int](Get-Prop $cfg[0] 'open') | Should -Be 0
        [string](Get-Prop $cfg[0] 'settingsPath') | Should -BeExactly ''
        [int](Get-Prop $cfg[1] 'open') | Should -Be 2
        [System.IO.Path]::GetFileName([string](Get-Prop $cfg[1] 'settingsPath')) | Should -BeExactly 'PSScriptAnalyzerSettings.psd1'
        $empty = @($script:SpEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'cause') -eq 'configuration' })
        (@($empty | ForEach-Object { [string](Get-Prop $_ 'uri') } | Sort-Object) -join ',') | Should -BeExactly (@($script:SpOtherUri, $script:SpPushedUri | Sort-Object) -join ',')
        @($empty | Where-Object { [int](Get-Prop $_ 'count') -ne 0 }).Count | Should -Be 0
    }

    It 'the empty list landed inside each document''s next pass, which settled on it and served zero records (review R1''s residual, served as before)' {
        foreach ($r in @($script:Sp1, $script:Sp2)) {
            [bool](Get-Prop $r 'ok') | Should -BeTrue
            [bool](Get-Prop $r 'cached') | Should -BeFalse
            @($r.PSObject.Properties.Name) | Should -Not -Contain 'status'
            (Get-LspDoubleMessages $r) | Should -BeExactly ''
        }
    }

    It 'RED: neither pass is stored -- each identical request is analyzed again and gets the document''s records, not zero records from the cache' {
        [bool](Get-Prop $script:Sp3 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Sp3) | Should -BeExactly 'alpha'
        [bool](Get-Prop $script:Sp4 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Sp4) | Should -BeExactly 'delta'
        $script:SpLog | Should -Match ([regex]::Escape('not cached: 1 earlier event(s) for this document were unanswered when the pass began: ' + $script:SpPushedUri))
        $script:SpLog | Should -Match ([regex]::Escape('not cached: 1 earlier event(s) for this document were unanswered when the pass began: ' + $script:SpOtherUri))
    }

    It 'RED: once the push is answered, caching resumes -- a settled pass is stored and its identical request is a hit with the document''s records' {
        [bool](Get-Prop $script:Sp9 'cached') | Should -BeTrue -Because 'Sp4 began after every answer other.ps1 was owed had arrived'
        @($script:Sp9.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:Sp9) | Should -BeExactly 'delta'
        (Get-LspDoubleMessages $script:Sp7) | Should -BeExactly 'alpha'
        [bool](Get-Prop $script:Sp8 'cached') | Should -BeTrue
        @($script:Sp8.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:Sp8) | Should -BeExactly 'alpha'
    }

    It 'CONTROL: a document opened after the push is stored as before -- its identical request is a hit with its records' {
        [bool](Get-Prop $script:Sp5 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Sp5) | Should -BeExactly 'gamma'
        [bool](Get-Prop $script:Sp6 'cached') | Should -BeTrue
        @($script:Sp6.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:Sp6) | Should -BeExactly 'gamma'
        $script:SpLog | Should -Not -Match ([regex]::Escape('were unanswered when the pass began: ' + $script:SpLaterUri))
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:SpStop.DaemonGone | Should -BeTrue
        $script:SpStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:SpStop.DoubleGone | Should -BeTrue
    }
}

Describe 'FU1 cache -- CONTROL: with PSES''s own timing a settings push leaves caching as it was (dispatch 000319, FU1 settings-push-timing)' {
    # Dispatch 000319, review finding F2 of that leg. Measured with the real PSES v4.6.0 through the daemon, the push's
    # empty list reached it 65 to 173 ms after the push in the leg's eight runs (four at the base, four with the head's
    # daemon) and 59 to 112 ms in its review's -- while the request that sent the push was still in its debounce, before
    # its pass reads the document's count and sends its change. Counted by the push and answered by that empty list,
    # the event is gone by then, so the pass is stored exactly as before: these cases pass at base and at head.
    # They pin the order the change relies on -- the count is read after the debounce, which takes the empty list in --
    # and that the push counts only documents open when it is sent. Two sessions, A and B, each with a repository
    # settings file (session C, below, has none), so its first diagnostics request sends the push: in A a semantic query
    # opened that request's document first, and the stand-in sends the empty list at once; in B the document was not
    # open at the push, so nothing is sent. The stand-in answers each open 50 ms after it and each change 300 ms after it.
    # Session C (dispatch 000327; review F10 of dispatch 000319) is the guard's other arm: NO settings file, so the first
    # diagnostics request sends no push, and nothing may be counted for a document a query opened before it. A guard
    # that counted the push whenever one was due, sent or not, would leave that document uncached until a respawn, and
    # until C no test failed on it (the review's mutant G).
    BeforeAll {
        $timing = @{
            publish             = @(
                @{ delayMs = 50; tag = ''; on = 'open' },
                @{ delayMs = 300; tag = ''; on = 'change' })
            configurationChange = @(@{ delayMs = 0 })
        }
        # Session A: the push-triggering document was opened by a query, and its open answered, before the push.
        $script:TaCtx = New-LspDoubleRoot -Scenario $timing
        $script:TaCtx = Start-LspDoubleDaemon -Ctx $script:TaCtx -PluginRoot $script:PluginRoot
        $script:TaState = Wait-LspDoubleSessionState -Ctx $script:TaCtx -States @('ready', 'unavailable')
        $null = New-LspDoubleDocument -Ctx $script:TaCtx -Name 'PSScriptAnalyzerSettings.psd1' -Text ("@{ ExcludeRules = @('PSAvoidUsingWriteHost') }`n")
        $script:TaDoc = New-LspDoubleDocument -Ctx $script:TaCtx -Name 'quick.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:kappa`n")
        $script:TaUri = ConvertTo-FileUri $script:TaDoc
        $script:TaQ = Invoke-DaemonRequest -PipeName $script:TaCtx.Pipe -Request @{ action = 'query'; op = 'documentSymbol'; file = $script:TaDoc }
        $script:TaOpenAnswer = Wait-LspDoubleDaemonLog -Ctx $script:TaCtx -Pattern ([regex]::Escape('publishDiagnostics ' + $script:TaUri + ' count=1'))
        $script:Ta1 = Invoke-LspDoubleDiagnostics -Ctx $script:TaCtx -File $script:TaDoc
        $script:Ta2 = Invoke-LspDoubleDiagnostics -Ctx $script:TaCtx -File $script:TaDoc
        $script:TaEvents = @(Read-LspDoubleEvents -Ctx $script:TaCtx)
        $script:TaStop = Stop-LspDoubleDaemon -Ctx $script:TaCtx
        $script:TaLog = Read-LspDoubleDaemonLog -Ctx $script:TaCtx
        # Session B: the push-triggering document was not open at the push (the common case: no query came first).
        $script:TbCtx = New-LspDoubleRoot -Scenario $timing
        $script:TbCtx = Start-LspDoubleDaemon -Ctx $script:TbCtx -PluginRoot $script:PluginRoot
        $script:TbState = Wait-LspDoubleSessionState -Ctx $script:TbCtx -States @('ready', 'unavailable')
        $null = New-LspDoubleDocument -Ctx $script:TbCtx -Name 'PSScriptAnalyzerSettings.psd1' -Text ("@{ ExcludeRules = @('PSAvoidUsingWriteHost') }`n")
        $script:TbDoc = New-LspDoubleDocument -Ctx $script:TbCtx -Name 'fresh.ps1' -Text ("Write-Output 2 # DOUBLE-DIAG:lambda`n")
        $script:Tb1 = Invoke-LspDoubleDiagnostics -Ctx $script:TbCtx -File $script:TbDoc
        $script:Tb2 = Invoke-LspDoubleDiagnostics -Ctx $script:TbCtx -File $script:TbDoc
        $script:TbEvents = @(Read-LspDoubleEvents -Ctx $script:TbCtx)
        $script:TbStop = Stop-LspDoubleDaemon -Ctx $script:TbCtx
        $script:TbLog = Read-LspDoubleDaemonLog -Ctx $script:TbCtx
        # Session C: no settings file. A query opens q.ps1, and its open is answered, before the session's first
        # diagnostics request, which is for another document; then q.ps1 is analyzed and asked for again, unchanged.
        $script:TcCtx = New-LspDoubleRoot -Scenario $timing
        $script:TcCtx = Start-LspDoubleDaemon -Ctx $script:TcCtx -PluginRoot $script:PluginRoot
        $script:TcState = Wait-LspDoubleSessionState -Ctx $script:TcCtx -States @('ready', 'unavailable')
        $script:TcDoc = New-LspDoubleDocument -Ctx $script:TcCtx -Name 'q.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:omega`n")
        $script:TcFirst = New-LspDoubleDocument -Ctx $script:TcCtx -Name 'first.ps1' -Text ("Write-Output 2 # DOUBLE-DIAG:sigma`n")
        $script:TcUri = ConvertTo-FileUri $script:TcDoc
        $script:TcQ = Invoke-DaemonRequest -PipeName $script:TcCtx.Pipe -Request @{ action = 'query'; op = 'documentSymbol'; file = $script:TcDoc }
        $script:TcOpenAnswer = Wait-LspDoubleDaemonLog -Ctx $script:TcCtx -Pattern ([regex]::Escape('publishDiagnostics ' + $script:TcUri + ' count=1'))
        $script:Tc1 = Invoke-LspDoubleDiagnostics -Ctx $script:TcCtx -File $script:TcFirst
        $script:Tc2 = Invoke-LspDoubleDiagnostics -Ctx $script:TcCtx -File $script:TcDoc
        $script:Tc3 = Invoke-LspDoubleDiagnostics -Ctx $script:TcCtx -File $script:TcDoc
        $script:TcEvents = @(Read-LspDoubleEvents -Ctx $script:TcCtx)
        $script:TcStop = Stop-LspDoubleDaemon -Ctx $script:TcCtx
        $script:TcLog = Read-LspDoubleDaemonLog -Ctx $script:TcCtx
    }
    AfterAll {
        Remove-LspDoubleRoot -Ctx $script:TaCtx
        Remove-LspDoubleRoot -Ctx $script:TbCtx
        Remove-LspDoubleRoot -Ctx $script:TcCtx
    }

    It 'A, the scenario landed: the push carried the settings file and found the queried document open, and the stand-in sent its empty list before it received that document''s change' {
        $script:TaState | Should -BeExactly 'ready'
        [bool](Get-Prop $script:TaQ 'ok') | Should -BeTrue
        $script:TaOpenAnswer | Should -BeGreaterOrEqual 1
        $cfg = @($script:TaEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'configuration' })
        $cfg.Count | Should -Be 2
        [int](Get-Prop $cfg[1] 'open') | Should -Be 1
        [System.IO.Path]::GetFileName([string](Get-Prop $cfg[1] 'settingsPath')) | Should -BeExactly 'PSScriptAnalyzerSettings.psd1'
        $empty = @($script:TaEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'cause') -eq 'configuration' })
        $empty.Count | Should -Be 1
        [string](Get-Prop $empty[0] 'uri') | Should -BeExactly $script:TaUri
        $change = @($script:TaEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'recv' -and [string](Get-Prop $_ 'method') -eq 'textDocument/didChange' -and [string](Get-Prop $_ 'uri') -eq $script:TaUri })
        $change.Count | Should -BeGreaterOrEqual 1
        [int](Get-Prop $empty[0] 'ms') | Should -BeLessThan ([int](Get-Prop $change[0] 'ms')) -Because 'a scenario guard on the stand-in''s clock: it sends the list at once, as the real PSES does; the next It shows the daemon took it in before reading the count'
    }

    It 'A: the pass that sent the push is stored -- its identical request is a hit with its records' {
        [bool](Get-Prop $script:Ta1 'cached') | Should -BeFalse
        @($script:Ta1.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:Ta1) | Should -BeExactly 'kappa'
        [bool](Get-Prop $script:Ta2 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:Ta2) | Should -BeExactly 'kappa'
        $script:TaLog | Should -Not -Match ([regex]::Escape('were unanswered when the pass began: ' + $script:TaUri))
    }

    It 'B: with no document open at the push nothing is counted -- the pass that sent it is stored and its identical request is a hit' {
        $script:TbState | Should -BeExactly 'ready'
        $cfg = @($script:TbEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'configuration' })
        $cfg.Count | Should -Be 2
        [int](Get-Prop $cfg[1] 'open') | Should -Be 0
        [System.IO.Path]::GetFileName([string](Get-Prop $cfg[1] 'settingsPath')) | Should -BeExactly 'PSScriptAnalyzerSettings.psd1'
        @($script:TbEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'cause') -eq 'configuration' }).Count | Should -Be 0
        [bool](Get-Prop $script:Tb1 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Tb1) | Should -BeExactly 'lambda'
        [bool](Get-Prop $script:Tb2 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:Tb2) | Should -BeExactly 'lambda'
        $script:TbLog | Should -Not -Match 'were unanswered when the pass began'
    }

    It 'stopped exactly the processes it started, in both sessions, and all are gone' {
        foreach ($s in @($script:TaStop, $script:TbStop)) {
            $s.DaemonGone | Should -BeTrue
            $s.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
            $s.DoubleGone | Should -BeTrue
        }
    }

    It 'C, no settings file: the first diagnostics request sends no push and counts nothing -- a document a query opened before it is stored, and its identical request is a hit (dispatch 000327; review F10 of dispatch 000319)' {
        # The scenario landed: the query opened q.ps1 and its open was answered; the stand-in saw only the handshake's
        # configuration change, which found nothing open and carried no settings file, and sent no empty list.
        $script:TcState | Should -BeExactly 'ready'
        [bool](Get-Prop $script:TcQ 'ok') | Should -BeTrue
        $script:TcOpenAnswer | Should -BeGreaterOrEqual 1
        $cfg = @($script:TcEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'configuration' })
        $cfg.Count | Should -Be 1 -Because 'with no settings file there is no settings push, only the handshake''s'
        [int](Get-Prop $cfg[0] 'open') | Should -Be 0
        [string](Get-Prop $cfg[0] 'settingsPath') | Should -BeExactly ''
        @($script:TcEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'cause') -eq 'configuration' }).Count | Should -Be 0
        [bool](Get-Prop $script:Tc1 'ok') | Should -BeTrue
        (Get-LspDoubleMessages $script:Tc1) | Should -BeExactly 'sigma'
        # q.ps1's pass is stored: nothing was counted for it, so nothing it was owed was unanswered when the pass began.
        [bool](Get-Prop $script:Tc2 'cached') | Should -BeFalse
        (Get-LspDoubleMessages $script:Tc2) | Should -BeExactly 'omega'
        [bool](Get-Prop $script:Tc3 'cached') | Should -BeTrue -Because 'the pass before it began with nothing unanswered, so it was stored'
        @($script:Tc3.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:Tc3) | Should -BeExactly 'omega'
        $script:TcLog | Should -Not -Match ([regex]::Escape('were unanswered when the pass began: ' + $script:TcUri))
        # Stopped exactly the two processes this session started, and both are gone.
        $script:TcStop.DaemonGone | Should -BeTrue
        $script:TcStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:TcStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 identity -- one document, one key; two documents, two keys (dispatch 000315, ER3 identity-key)' {
    # PURE: ConvertTo-UriKey and New-UriKeyMap with the fold INJECTED (-FoldCase), so both arms run on
    # every host. Ruling ER3-R6 with the charter's [identity] fork (the independent review's N1): where
    # PSES's own document key folds case -- every platform but Linux -- the daemon's key folds too, as it
    # always did; on Linux it is the URI as spelled, compared ordinally, except that a percent-escape's
    # hex digits compare without regard to case and a Windows drive letter in either case gives one key.
    It 'the fold decision is the server''s: the key folds on every platform but Linux, as PSES keys a document (review N1)' {
        (Test-UriKeyFoldsCase -OnLinux $true) | Should -BeFalse
        (Test-UriKeyFoldsCase -OnLinux $false) | Should -BeTrue
        (Test-UriKeyFoldsCase) | Should -Be (-not (Test-OnLinux))
        if (Test-OnWindows) { (Test-UriKeyFoldsCase) | Should -BeTrue -Because 'on Windows the key folds exactly as before' }
    }

    It 'folded (Windows and macOS), two URIs that differ only in case give ONE key' {
        (ConvertTo-UriKey 'file:///C:/work/Foo.ps1' -FoldCase $true) |
            Should -BeExactly (ConvertTo-UriKey 'file:///C:/work/foo.ps1' -FoldCase $true)
    }

    It 'on Linux, two URIs that differ only in case give TWO keys' {
        $a = ConvertTo-UriKey 'file:///home/u/Foo.ps1' -FoldCase $false
        $b = ConvertTo-UriKey 'file:///home/u/foo.ps1' -FoldCase $false
        $a | Should -Not -BeExactly $b
        $a | Should -BeExactly 'file:///home/u/Foo.ps1'
        $b | Should -BeExactly 'file:///home/u/foo.ps1'
    }

    It 'a Windows drive letter in either case gives one key, on both platforms' {
        foreach ($w in @($true, $false)) {
            (ConvertTo-UriKey 'file:///C:/work/a.ps1' -FoldCase $w) |
                Should -BeExactly (ConvertTo-UriKey 'file:///c:/work/a.ps1' -FoldCase $w) -Because ('FoldCase=' + $w)
        }
    }

    It 'elsewhere, the hex digits of a percent-escape compare without regard to case -- and nothing else does' {
        $a = ConvertTo-UriKey 'file:///home/u/a%20b/caf%C3%A9.ps1' -FoldCase $false
        $b = ConvertTo-UriKey 'file:///home/u/a%20b/caf%c3%a9.ps1' -FoldCase $false
        $a | Should -BeExactly $b
        $a | Should -BeExactly 'file:///home/u/a%20b/caf%C3%A9.ps1'
        # The letters around an escape keep their case.
        (ConvertTo-UriKey 'file:///home/u/CAF%c3%a9.ps1' -FoldCase $false) | Should -BeExactly 'file:///home/u/CAF%C3%A9.ps1'
        (ConvertTo-UriKey 'file:///home/u/CAF%c3%a9.ps1' -FoldCase $false) |
            Should -Not -BeExactly (ConvertTo-UriKey 'file:///home/u/caf%c3%a9.ps1' -FoldCase $false)
    }

    It 'folded, the key is the whole URI lower-cased, exactly as before' {
        (ConvertTo-UriKey 'file:///C:/Work/Caf%C3%A9 X.ps1' -FoldCase $true) | Should -BeExactly 'file:///c:/work/caf%c3%a9 x.ps1'
    }

    It 'with no -FoldCase, the key folds unless this host is Linux' {
        foreach ($u in @('file:///C:/Work/Foo.ps1', 'file:///home/u/Foo%c3%a9.ps1')) {
            (ConvertTo-UriKey $u) | Should -BeExactly (ConvertTo-UriKey $u -FoldCase (-not (Test-OnLinux)))
        }
    }

    It 'the maps: folded, keys that differ only in case meet; on Linux they stay two entries' {
        $w = New-UriKeyMap -FoldCase $true
        $w['file:///x/Foo.ps1'] = 1
        $w.ContainsKey('file:///x/foo.ps1') | Should -BeTrue
        $p = New-UriKeyMap -FoldCase $false
        $p['file:///x/Foo.ps1'] = 1
        $p['file:///x/foo.ps1'] = 2
        $p.Count | Should -Be 2
        $p.ContainsKey('file:///x/FOO.ps1') | Should -BeFalse
        $p['file:///x/Foo.ps1'] | Should -Be 1
    }

    It 'RED CONTROL: the rule the daemon used everywhere before -- the folded arm -- gives the two files one entry' {
        # On Linux the base daemon keyed through ToLowerInvariant into a PowerShell @{}: exactly the
        # folded arm. Applied to two Linux files that differ only in case, it yields one entry.
        $m = New-UriKeyMap -FoldCase $true
        $m[(ConvertTo-UriKey 'file:///home/u/Foo.ps1' -FoldCase $true)] = 'Foo'
        $m[(ConvertTo-UriKey 'file:///home/u/foo.ps1' -FoldCase $true)] = 'foo'
        $m.Count | Should -Be 1
    }
}

Describe 'ER3 identity -- every map the daemon keys by document is built for its platform (dispatch 000315, ER3 identity-maps)' {
    # A census over the daemon's AST, not a list: the variables that hold a document key are found
    # (assigned from ConvertTo-UriKey), then every $script: map indexed by one of them, then every
    # place that map is (re)built. Each must be built by New-UriKeyMap -- one @{} left anywhere is a
    # map that folds case on Linux. RED CONTROL: the same census over the daemon with one of those
    # builds put back to @{} reports it.
    BeforeAll {
        function Get-Er3UriMapCensus {
            param([string] $Text)
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$null)
            $assigns = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))
            $keyVars = @{}
            foreach ($a in $assigns) {
                if ($a.Left -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
                $cmd = $a.Right.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and
                        $n.GetCommandName() -eq 'ConvertTo-UriKey' }, $true)
                if ($null -ne $cmd) { $keyVars[$a.Left.VariablePath.UserPath] = $true }
            }
            $maps = @{}
            # A document key is a variable assigned from ConvertTo-UriKey, or the call itself inline (review R6). A key
            # handed in through a parameter, or a map local to a function, is beyond this census -- see docs/DEV_NOTES.md.
            $isKey = { param($e)
                if ($null -eq $e) { return $false }
                if (($e -is [System.Management.Automation.Language.VariableExpressionAst]) -and $keyVars.ContainsKey($e.VariablePath.UserPath)) { return $true }
                return ($null -ne $e.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'ConvertTo-UriKey' }, $true))
            }
            foreach ($ix in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IndexExpressionAst] }, $true))) {
                if ($ix.Target -is [System.Management.Automation.Language.VariableExpressionAst] -and $ix.Target.VariablePath.IsScript -and (& $isKey $ix.Index)) {
                    $maps[(([string]$ix.Target.VariablePath.UserPath) -replace '^script:', '')] = $true
                }
            }
            foreach ($im in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true))) {
                # A call with no arguments has Arguments = $null, and @($null).Count is 1 -- test for $null.
                if ($im.Expression -is [System.Management.Automation.Language.VariableExpressionAst] -and $im.Expression.VariablePath.IsScript -and
                    $null -ne $im.Arguments -and $im.Arguments.Count -ge 1 -and (& $isKey $im.Arguments[0])) {
                    $maps[(([string]$im.Expression.VariablePath.UserPath) -replace '^script:', '')] = $true
                }
            }
            $builds = @()
            foreach ($a in $assigns) {
                if ($a.Left -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
                if (-not $a.Left.VariablePath.IsScript) { continue }
                $name = ([string]$a.Left.VariablePath.UserPath) -replace '^script:', ''
                if (-not $maps.ContainsKey($name)) { continue }
                $builds += [pscustomobject]@{ Map = $name; Rhs = $a.Right.Extent.Text.Trim(); Line = $a.Extent.StartLineNumber }
            }
            return [pscustomobject]@{
                KeyVars    = @($keyVars.Keys | Sort-Object)
                Maps       = @($maps.Keys | Sort-Object)
                Builds     = $builds
                Violations = @($builds | Where-Object { $_.Rhs -ne 'New-UriKeyMap' })
            }
        }
        $script:ImText = [System.IO.File]::ReadAllText((Join-Path $script:ScriptsDir 'pses-daemon.ps1'))
        $script:ImCensus = Get-Er3UriMapCensus -Text $script:ImText
    }

    It 'the census found the document keys and the maps they index (it cannot pass vacuously)' {
        @($script:ImCensus.KeyVars) | Should -Contain 'key'
        foreach ($m in @('diag', 'openDocs', 'analysisCache', 'unanswered', 'lastSurfaced')) { @($script:ImCensus.Maps) | Should -Contain $m }
        @($script:ImCensus.Builds).Count | Should -BeGreaterOrEqual 9 -Because 'five maps at load, four rebuilt on a PSES respawn (review N4)'
    }

    It 'every build of every such map is New-UriKeyMap' {
        @($script:ImCensus.Violations | ForEach-Object { $_.Map + '@' + $_.Line + '=' + $_.Rhs }) -join '; ' | Should -BeExactly ''
    }

    It 'RED CONTROL: one build put back to @{} is reported' {
        $anchor = '$script:openDocs  = New-UriKeyMap'
        ([regex]::Matches($script:ImText, [regex]::Escape($anchor))).Count | Should -Be 1
        $mutant = Get-Er3UriMapCensus -Text ($script:ImText.Replace($anchor, '$script:openDocs  = @{}'))
        @($mutant.Violations).Count | Should -Be 1
        $mutant.Violations[0].Map | Should -BeExactly 'openDocs'
    }

    It 'RED CONTROL: a new map built from @{} and indexed by an inline ConvertTo-UriKey call is reported too (review R6)' {
        $extra = "`n`$script:er3InlineProbe = @{}`nfunction Set-Er3InlineProbe([string]`$uri) { `$script:er3InlineProbe[(ConvertTo-UriKey `$uri)] = 1 }`n"
        $mutant = Get-Er3UriMapCensus -Text ($script:ImText + $extra)
        @($mutant.Violations | ForEach-Object { $_.Map }) | Should -Contain 'er3InlineProbe'
    }
}

Describe 'ER3 identity -- Foo.ps1 and foo.ps1 are two documents where the filesystem tells them apart (dispatch 000315, ER3 identity-case)' {
    # Through the REAL daemon. Runs where the daemon keys documents as spelled (Linux) and the filesystem
    # under the OS temp directory is case-sensitive (the Linux CI legs); skips, saying why, elsewhere --
    # where the key folds by design (every platform but Linux, as PSES's own key does: review N1) or the
    # filesystem folds case, Foo.ps1 and foo.ps1 are one document and the question does not arise.
    # At base (finding ER-F09, as charted -- NOT measured by this leg: no case-sensitive filesystem was at hand,
    # and CI runs the head only) the folded key sends foo.ps1 a didChange for Foo.ps1's open
    # document and shares one cache entry between them.
    BeforeAll {
        $probe = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-er3case-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $probe | Out-Null
        try {
            [System.IO.File]::WriteAllText((Join-Path $probe 'CaseProbe.tmp'), 'x')
            $script:IcFolds = Test-Path -LiteralPath (Join-Path $probe 'caseprobe.tmp')
        } finally { Remove-Item -LiteralPath $probe -Recurse -Force -ErrorAction SilentlyContinue }
        $script:IcReason = 'the filesystem under the OS temp directory folds case here, so Foo.ps1 and foo.ps1 are one file'
        if (Test-UriKeyFoldsCase) {
            $script:IcFolds = $true
            $script:IcReason = 'the daemon keys documents case-folded here, as PSES does on every platform but Linux (review N1)'
        }
        $script:IcCtx = $null
        if (-not $script:IcFolds) {
            $script:IcCtx = New-LspDoubleRoot -Scenario @{ publish = @(@{ delayMs = 50; tag = '' }) }
            $script:IcCtx = Start-LspDoubleDaemon -Ctx $script:IcCtx -PluginRoot $script:PluginRoot
            $script:IcState = Wait-LspDoubleSessionState -Ctx $script:IcCtx -States @('ready', 'unavailable')
            $script:IcUpper = New-LspDoubleDocument -Ctx $script:IcCtx -Name 'Foo.ps1' -Text ("Write-Output 1 # DOUBLE-DIAG:upper`n")
            $script:IcLower = New-LspDoubleDocument -Ctx $script:IcCtx -Name 'foo.ps1' -Text ("Write-Output 2 # DOUBLE-DIAG:lower`n")
            $script:IcU1 = Invoke-LspDoubleDiagnostics -Ctx $script:IcCtx -File $script:IcUpper
            $script:IcL1 = Invoke-LspDoubleDiagnostics -Ctx $script:IcCtx -File $script:IcLower
            $script:IcU2 = Invoke-LspDoubleDiagnostics -Ctx $script:IcCtx -File $script:IcUpper
            $script:IcL2 = Invoke-LspDoubleDiagnostics -Ctx $script:IcCtx -File $script:IcLower
            $script:IcEvents = @(Read-LspDoubleEvents -Ctx $script:IcCtx)
            $script:IcStop = Stop-LspDoubleDaemon -Ctx $script:IcCtx
        }
    }
    AfterAll { if ($null -ne $script:IcCtx) { Remove-LspDoubleRoot -Ctx $script:IcCtx } }

    It 'Foo.ps1 and foo.ps1 each get an open of their own, and neither is sent as a change to the other' {
        if ($script:IcFolds) { Set-ItResult -Skipped -Because $script:IcReason; return }
        $script:IcState | Should -BeExactly 'ready'
        $docEvents = @($script:IcEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'recv' -and
                [string](Get-Prop $_ 'uri') -match '/(Foo|foo)\.ps1$' })
        @($docEvents | Where-Object { [string](Get-Prop $_ 'method') -eq 'textDocument/didOpen' -and [string](Get-Prop $_ 'uri') -cmatch '/Foo\.ps1$' }).Count | Should -Be 1
        @($docEvents | Where-Object { [string](Get-Prop $_ 'method') -eq 'textDocument/didOpen' -and [string](Get-Prop $_ 'uri') -cmatch '/foo\.ps1$' }).Count | Should -Be 1
        @($docEvents | Where-Object { [string](Get-Prop $_ 'method') -eq 'textDocument/didChange' }).Count | Should -Be 0
    }

    It 'each gets its own diagnostics' {
        if ($script:IcFolds) { Set-ItResult -Skipped -Because $script:IcReason; return }
        (Get-LspDoubleMessages $script:IcU1) | Should -BeExactly 'upper'
        (Get-LspDoubleMessages $script:IcL1) | Should -BeExactly 'lower'
    }

    It 'each gets its own cache entry -- the identical requests are both hits, with their own records' {
        if ($script:IcFolds) { Set-ItResult -Skipped -Because $script:IcReason; return }
        [bool](Get-Prop $script:IcU2 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:IcU2) | Should -BeExactly 'upper'
        [bool](Get-Prop $script:IcL2 'cached') | Should -BeTrue
        (Get-LspDoubleMessages $script:IcL2) | Should -BeExactly 'lower'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        if ($script:IcFolds) { Set-ItResult -Skipped -Because $script:IcReason; return }
        $script:IcStop.DaemonGone | Should -BeTrue
        $script:IcStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:IcStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 identity -- CONTROL: a path with a space and a non-ASCII character still gets its diagnostics (dispatch 000315, ER3 identity-path)' {
    # On every host. Two servers: the stand-in echoing every percent-escape with its hex digits in the
    # OTHER case (a server is free to), and the real PowerShell Editor Services from the provisioned
    # data root the integration suite uses. The second is the one that matters off Windows: it is
    # what the real server echoes that the key must still meet.
    BeforeAll {
        $nonAscii = [string][char]0x00E9
        $script:IpName = 'caf' + $nonAscii + ' x.ps1'

        # (a) The stand-in, echoing hex in the other case.
        $script:IpCtx = New-LspDoubleRoot -Scenario @{ echoUri = 'flip-hex'; publish = @(@{ delayMs = 50; tag = '' }) }
        $script:IpCtx = Start-LspDoubleDaemon -Ctx $script:IpCtx -PluginRoot $script:PluginRoot
        $script:IpState = Wait-LspDoubleSessionState -Ctx $script:IpCtx -States @('ready', 'unavailable')
        $script:IpDoc = New-LspDoubleDocument -Ctx $script:IpCtx -Name ('a b/' + $script:IpName) -Text ("Write-Output 1 # DOUBLE-DIAG:spaced`n")
        $script:IpResp = Invoke-LspDoubleDiagnostics -Ctx $script:IpCtx -File $script:IpDoc
        $script:IpEvents = @(Read-LspDoubleEvents -Ctx $script:IpCtx)
        $script:IpStop = Stop-LspDoubleDaemon -Ctx $script:IpCtx
    }
    AfterAll { Remove-LspDoubleRoot -Ctx $script:IpCtx }

    It 'the stand-in echoed the URI with its escapes in the other case (the scenario landed)' {
        $script:IpState | Should -BeExactly 'ready'
        $sent = @($script:IpEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'recv' -and [string](Get-Prop $_ 'method') -eq 'textDocument/didOpen' -and [string](Get-Prop $_ 'uri') -match 'caf' })
        $pub = @($script:IpEvents | Where-Object { [string](Get-Prop $_ 'dir') -eq 'send' -and [string](Get-Prop $_ 'method') -eq 'textDocument/publishDiagnostics' -and [string](Get-Prop $_ 'uri') -match 'caf' })
        $sent.Count | Should -Be 1
        $pub.Count | Should -BeGreaterThan 0
        [string](Get-Prop $sent[0] 'uri') | Should -Match '%20'
        [string](Get-Prop $pub[0] 'uri') | Should -Not -BeExactly ([string](Get-Prop $sent[0] 'uri'))
        [string](Get-Prop $pub[0] 'uri') | Should -Be ([string](Get-Prop $sent[0] 'uri')) -Because 'only the case of the hex digits differs'
    }

    It 'CONTROL: the document still receives its diagnostics' {
        [bool](Get-Prop $script:IpResp 'ok') | Should -BeTrue
        @($script:IpResp.PSObject.Properties.Name) | Should -Not -Contain 'status'
        (Get-LspDoubleMessages $script:IpResp) | Should -BeExactly 'spaced'
    }

    It 'stopped exactly the two processes it started, and both are gone' {
        $script:IpStop.DaemonGone | Should -BeTrue
        $script:IpStop.DoublePid | Should -BeGreaterThan 0 -Because 'a stand-in pid of 0 would read gone (review N2)'
        $script:IpStop.DoubleGone | Should -BeTrue
    }
}

Describe 'ER3 identity -- CONTROL: the real server still answers a path with a space and a non-ASCII character (dispatch 000315, ER3 identity-real)' {
    # The real PowerShell Editor Services, from the provisioned data root the integration suite uses
    # (PSLS_TEST_DATA_DIR, else psls-pester-data -- provisioned here exactly as the semantic-query
    # integration block provisions it). Off Windows this is the case the key change could break: the
    # key must meet whatever URI the real server echoes for a document it was opened under.
    BeforeAll {
        $script:IrShared = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data' }
        New-Item -ItemType Directory -Force -Path $script:IrShared | Out-Null
        $prevData = $env:CLAUDE_PLUGIN_DATA
        $env:CLAUDE_PLUGIN_DATA = $script:IrShared
        try {
            & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
            & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null
        } finally { $env:CLAUDE_PLUGIN_DATA = $prevData }
        $script:IrDocsRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-er3-real-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        New-Item -ItemType Directory -Force -Path $script:IrDocsRoot | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:IrDocsRoot -MintingFile 'tests/PowerShellLsp.DaemonAnswers.Tests.ps1'
        $script:IrCtx = New-LspRealRoot -DataRoot $script:IrShared -DocsDir (Join-Path $script:IrDocsRoot 'a b')
        $script:IrCtx = Start-LspDoubleDaemon -Ctx $script:IrCtx -PluginRoot $script:PluginRoot -ReadyTimeoutMs 60000
        $script:IrState = Wait-LspDoubleSessionState -Ctx $script:IrCtx -States @('ready', 'unavailable') -TimeoutMs 90000
        $script:IrDoc = New-LspDoubleDocument -Ctx $script:IrCtx -Name ('caf' + [string][char]0x00E9 + '.ps1') `
            -Text ("function Frobnicate-Er3Target {`n    param([string]`$Name)`n    Get-Process -Name `$Name`n}`n")
        $script:IrText = ''
        $script:IrError = ''
        try {
            $script:IrText = Wait-DaemonDiagReady -GetDiag { (Invoke-LspDoubleDiagnostics -Ctx $script:IrCtx -File $script:IrDoc) | ConvertTo-Json -Compress -Depth 8 } `
                -ReadyPattern 'PSUseApprovedVerbs' -Scenario 'er3-identity-real' -SessionId $script:IrCtx.Session -TimeoutMs 60000 -HardCapMs 120000
        } catch { $script:IrError = $_.Exception.Message }
        $script:IrStop = Stop-LspDoubleDaemon -Ctx $script:IrCtx
    }
    AfterAll {
        # Safety net (review R8): if BeforeAll threw before its own stop, stop this daemon and its server now -- by the
        # Process handle and the session record's pid, never by the shared root's name.
        if ($null -ne $script:IrCtx -and $null -ne $script:IrCtx.Proc) { [void](Stop-LspDoubleDaemon -Ctx $script:IrCtx) }
        Remove-PslsRootWithRetry -Path $script:IrDocsRoot
    }

    It 'the real server came up for this daemon' {
        $script:IrState | Should -BeExactly 'ready'
    }

    It 'CONTROL: the real server diagnostics for a document under a b/caf(e-acute).ps1 reach it' {
        $script:IrError | Should -BeExactly ''
        $resp = $script:IrText | ConvertFrom-Json
        [bool](Get-Prop $resp 'ok') | Should -BeTrue
        @(@(Get-Prop $resp 'diagnostics') | ForEach-Object { [string](Get-Prop $_ 'code') }) | Should -Contain 'PSUseApprovedVerbs'
    }

    It 'stopped exactly the daemon it started and the server that daemon started, and both are gone' {
        $script:IrStop.DoublePid | Should -BeGreaterThan 0 -Because 'the server pid comes from the daemon session record'
        $script:IrStop.DaemonGone | Should -BeTrue
        $script:IrStop.DoubleGone | Should -BeTrue
    }
}
