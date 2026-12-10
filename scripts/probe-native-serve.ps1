#Requires -Version 5.1

# probe-native-serve.ps1 -- the native-serve REMOVABILITY probe driver (dispatch 000104,
# the 000103 OQ4 next_suggested). REPORT-ONLY: it observes and reports; it installs, repairs,
# downloads, and mutates NOTHING (it writes only its own result JSON to -ResultPath and PSES's
# own scratch logs under the data root).
#
# WHAT IT ANSWERS: can the nativeServe shim be removed yet? The shim exists ONLY to route around
# the upstream #1359-class client init-handshake bug (Claude Code's native LSP client not
# answering the server->client requests PSES sends at init). This driver launches PSES via the
# DIRECT launcher (scripts/pses-stdio.ps1, shim BYPASSED -- the removal lever), sends a
# CC-shaped `initialize` (rich caps, dynamicRegistration=true, like Claude Code's native client),
# reads the initialize RESULT, and reports which side of the #1359 gate the current PSES + client
# pair lands on:
#   (a) GATED (today): the init result does NOT advertise the nav providers statically -- PSES
#       defers them to a client/registerCapability handshake, exactly the request Claude Code's
#       client mishandles (#1359). The shim is still needed.
#   (b) SERVED: the init result advertises hover/definition/references STATICALLY, so native serve
#       completes without the broken handshake -- the shim can be removed.
# The discriminator is the RESULT CONTENT (are the nav providers advertised statically?), NOT a
# race against the ~30 s gated stall, so it resolves as soon as the init result arrives -- bounded
# and deterministic on every leg.
#
# AN ERROR IS NOT A RESULT (dispatch 000317, ER3 review R5, ruling FU2-R1). JSON-RPC answers a
# request it could not serve with an `error` member and no `result`. Taking any id=1 response as
# the init result read a refused initialize as RECEIVED with no static nav -- and the doctor then
# reported "still gated" for a server that never initialized. So the id=1 response is a RESULT
# (InitReceived, then the static-nav discriminator), an ERROR (InitError, with the server's code
# and message as text in InitErrorCode / InitErrorMessage) or -- since dispatch 000326, below --
# neither, recorded in Error; never both. It is an error when its
# `error` member is present and not null, whatever that member holds; when a result and an error
# object are both present the error wins, as it does in the daemon's response reducer. Only the
# id=1 response decides: an error with a null id (JSON-RPC's answer to any message the server
# could not read) is not taken as the answer to initialize, because the driver also sends frames
# of its own while it waits -- its answers to the server's requests -- so such an error cannot be
# tied to initialize, and a later id=1 result must still decide (the review's R8).
#
# A RESULT IS AN OBJECT CARRYING CAPABILITIES (dispatch 000326, item A; FU2 review R2's remainder).
# An id=1 response that is not an error is a received initialize only when its `result` is a JSON
# object holding a `capabilities` object -- what an LSP initialize result is. One with neither a
# result nor an error, a null result, a result that is not an object, or a result without a
# capabilities object answered initialize without an initialize result: it is NOT received (and no
# error either), its Error names what came, and the doctor's existing UNKNOWN row reads it ("did not
# return an initialize result"), never PASS "still gated".
#
# SCOPE / limitation (honest): this reproduces the CC-shaped initialize with a SCRIPTED client, so
# it detects the STATIC-serving removability path (PSES advertising nav statically under rich caps
# -- the shim's own dynamicRegistration=false mechanism becoming native). A purely CLIENT-side
# #1359 fix (Claude Code completing the dynamic-registration handshake so nav registers
# DYNAMICALLY) would serve WITHOUT changing the static init result, and is NOT caught here -- that
# case still needs the manual real `claude -p` re-probe
# (docs/upstream/claude-code-lsp-registration.md). The probe never yields a false "removable"; it
# errs conservatively toward keeping the shim.
#
# WHY A PWSH SUBPROCESS: a Windows PowerShell 5.1 host's interactive writes to a child's stdin do
# NOT deliver on the headless windows-powershell CI runner (they arrive only on close; dispatch
# 000103's load-bearing CI lesson). So the doctor spawns THIS driver as a pwsh subprocess and
# reads its result FILE -- the client<->PSES stdio is pwsh<->pwsh on every leg, while the doctor's
# own host may be 5.1.
#
# Reuses the shipped framing lib (Write-LspFrame / Read-LspFrame, scripts/lib/lsp-common.ps1) and
# the shim's server->client answer table (New-ServeInterceptResponseJson,
# scripts/lib/serve-shim-common.ps1) -- no re-derivation.
#
# ASCII-only (PS 5.1 em-dash trap). Author: Mike Andersen / powershell-lsp plugin.

param(
    [Parameter(Mandatory = $true)][string]$DataRoot,
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [int]$InitTimeoutMs = 20000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptsDir = $PSScriptRoot
. (Join-Path $scriptsDir 'lib/lsp-common.ps1')
. (Join-Path $scriptsDir 'lib/serve-shim-common.ps1')

$env:CLAUDE_PLUGIN_DATA = $DataRoot

function New-NativeServeProbeCapabilities {
    # A rich, Claude-Code-shaped client capabilities object: dynamicRegistration=true across the
    # nav sections (this is what ELICITS the client/registerCapability the #1359 gate breaks) AND
    # a declared textDocument.rename (the PSES v4.6.0 PrepareRenameHandler NRE dodge -- the direct
    # launcher has no shim to add it). The params-level workspaceFolders is DELIBERATELY OMITTED
    # (the PSES v4.6.0 #2300 Linux OnInitialize NRE), so the probe isolates the #1359 handshake
    # gate from the two unrelated NREs. Mirrors the test harness New-ServeShimRichCapabilities
    # (off-mode branch, rename declared / no workspaceFolders) -- kept here so the SHIPPED driver
    # never depends on a test-only support file.
    return @{
        workspace    = @{ configuration = $true; workspaceFolders = $true; didChangeConfiguration = @{ dynamicRegistration = $true } }
        window       = @{ workDoneProgress = $true }
        textDocument = @{
            synchronization = @{ dynamicRegistration = $true; didSave = $true }
            hover           = @{ dynamicRegistration = $true; contentFormat = @('markdown', 'plaintext') }
            definition      = @{ dynamicRegistration = $true; linkSupport = $true }
            references      = @{ dynamicRegistration = $true }
            documentSymbol  = @{ dynamicRegistration = $true }
            completion      = @{ dynamicRegistration = $true }
            rename          = @{ dynamicRegistration = $true; prepareSupport = $true }
        }
    }
}

function Read-ResponseError {
    # A response's error (dispatch 000317): @{ Present; Code; Message }. Present when the response
    # carries an `error` member whose value is not null, whatever its JSON type -- read off the
    # property itself, because Get-Prop's return unrolls an empty array to nothing. Code and message
    # are the error object's own, as text ('' when absent, or when the error is not an object).
    param($Response)
    $out = @{ Present = $false; Code = ''; Message = '' }
    if ($null -eq $Response) { return $out }
    $member = $Response.PSObject.Properties['error']
    if ($null -eq $member -or $null -eq $member.Value) { return $out }
    $out.Present = $true
    $code = Get-Prop $member.Value 'code'
    if ($null -ne $code) { $out.Code = [string]$code }
    $message = Get-Prop $member.Value 'message'
    if ($null -ne $message) { $out.Message = [string]$message }
    return $out
}

function Read-InitializeResult {
    # An initialize result (dispatch 000326, item A): @{ Received; Capabilities; Problem }. Received when the response's
    # `result` member is a JSON object holding a `capabilities` member that is itself a JSON object; Capabilities is that
    # object. Otherwise Problem says what came instead. Read off the properties themselves (Get-Prop's return unrolls an
    # array), and a JSON object is what ConvertFrom-Json makes of one on either host: a PSCustomObject.
    param($Response)
    $out = @{ Received = $false; Capabilities = $null; Problem = '' }
    $member = $null
    if ($null -ne $Response) { $member = $Response.PSObject.Properties['result'] }
    if ($null -eq $member) { $out.Problem = 'the response to initialize carried neither a result nor an error'; return $out }
    $result = $member.Value
    if ($null -eq $result) { $out.Problem = 'the response to initialize carried a null result'; return $out }
    if (-not ($result -is [System.Management.Automation.PSCustomObject])) {
        $out.Problem = 'the response to initialize carried a result that is not an object'
        return $out
    }
    $caps = $result.PSObject.Properties['capabilities']
    if ($null -eq $caps -or $null -eq $caps.Value -or -not ($caps.Value -is [System.Management.Automation.PSCustomObject])) {
        $out.Problem = 'the response to initialize carried a result without a capabilities object'
        return $out
    }
    $out.Received = $true
    $out.Capabilities = $caps.Value
    return $out
}

$flat = @{
    Launched         = $false
    InitReceived     = $false
    InitHasStaticNav = $false
    InitError        = $false
    InitErrorCode    = ''
    InitErrorMessage = ''
    InitElapsedMs    = 0
    InterceptsSeen   = @()
    Exited           = $false
    Error            = ''
}

$proc = $null
try {
    $psesLauncher = Join-Path $scriptsDir 'pses-stdio.ps1'
    if (-not (Test-Path -LiteralPath $psesLauncher)) { throw ('direct launcher not found: ' + $psesLauncher) }

    # Launch the DIRECT launcher under pwsh (matching the shipped lspServers command host and
    # keeping client<->PSES stdio pwsh<->pwsh). pses-stdio.ps1 becomes PSES in-process, so the
    # child process handle IS PSES -- Kill($true) reaps it (no orphan).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'pwsh'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $psesLauncher)
    $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
    $proc = [System.Diagnostics.Process]::Start($psi)
    $flat.Launched = $true
    $null = $proc.StandardError.ReadToEndAsync()

    $to = $proc.StandardInput.BaseStream
    $from = $proc.StandardOutput.BaseStream
    $buf = New-Object System.Collections.Generic.List[byte]
    $chunk = New-Object byte[] 65536
    $pending = $null
    $seen = New-Object System.Collections.Generic.List[string]

    $initParams = @{
        processId    = $PID
        clientInfo   = @{ name = 'native-serve-probe'; version = '1' }
        rootUri      = (ConvertTo-FileUri $DataRoot)
        capabilities = (New-NativeServeProbeCapabilities)
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Write-LspFrame -Stream $to -Json (@{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = $initParams } | ConvertTo-Json -Depth 30 -Compress)

    # Pump PSES stdout until the id=1 initialize RESPONSE arrives or the bound elapses. A
    # server->client REQUEST (has id AND method) is answered locally with the shim's own answer
    # table so PSES is never blocked returning the init result, and its method is recorded;
    # notifications (method, no id) are ignored. Single outstanding async read (StrictMode-safe).
    # The response may be a result or an error; which one is decided after the pump.
    $initResponse = $null
    $deadline = (Get-Date).AddMilliseconds($InitTimeoutMs)
    while ($true) {
        $frame = Read-LspFrame -Buffer $buf
        while ($null -ne $frame) {
            $msg = $null; try { $msg = $frame | ConvertFrom-Json } catch { $msg = $null }
            if ($null -ne $msg) {
                $hasId = Test-Prop $msg 'id'; $hasMethod = Test-Prop $msg 'method'
                if ($hasId -and $hasMethod) {
                    $sm = [string](Get-Prop $msg 'method')
                    [void]$seen.Add($sm)
                    $ans = New-ServeInterceptResponseJson -Id (Get-Prop $msg 'id') -Method $sm -Params (Get-Prop $msg 'params')
                    try { Write-LspFrame -Stream $to -Json $ans } catch { }
                } elseif ($hasId -and -not $hasMethod) {
                    if (([string](Get-Prop $msg 'id')) -eq '1') { $initResponse = $msg; break }
                }
            }
            $frame = Read-LspFrame -Buffer $buf
        }
        if ($null -ne $initResponse) { break }
        if ((Get-Date) -ge $deadline) { break }
        if ($null -eq $pending) { $pending = $from.ReadAsync($chunk, 0, $chunk.Length) }
        if ($pending.Wait(200)) {
            $c = -1; try { $c = $pending.Result } catch { $c = -1 }
            $pending = $null
            if ($c -le 0) { break }   # EOF: PSES exited / closed stdout
            $sub = New-Object byte[] $c; [System.Array]::Copy($chunk, 0, $sub, 0, $c); $buf.AddRange($sub)
        }
    }
    $sw.Stop()

    if ($null -ne $initResponse) {
        $flat.InitElapsedMs = [int]$sw.ElapsedMilliseconds
        $initError = Read-ResponseError $initResponse
        if ($initError.Present) {
            # A refused initialize (dispatch 000317, ruling FU2-R1): recorded as an ERROR with the
            # server's own code and message, and NOT as a received init -- so it can never read as
            # "still gated" or "removable". Read defensively: a malformed error still records that
            # initialize failed, with whichever of code and message it carried ('' when absent).
            $flat.InitError = $true
            $flat.InitErrorCode = $initError.Code
            $flat.InitErrorMessage = $initError.Message
        } else {
            $initResult = Read-InitializeResult $initResponse
            if ($initResult.Received) {
                $flat.InitReceived = $true
                # Static-serving discriminator: does the init RESULT advertise the nav providers itself?
                # (definitionProvider + hoverProvider + referencesProvider in result.capabilities). Under a
                # CC-shaped rich-caps client PSES v4.6.0 defers these to client/registerCapability, so today
                # this is FALSE (gated); it flips TRUE only when native serve completes statically.
                # The capability names are read off the property list itself (dispatch 000326, item A): under
                # StrictMode, `.Name` over an EMPTY property list throws, so an empty capabilities object made the
                # driver record an exception as its Error and skip its graceful teardown.
                $capNames = @($initResult.Capabilities.PSObject.Properties | ForEach-Object { [string]$_.Name })
                $flat.InitHasStaticNav = ($capNames -contains 'definitionProvider') -and `
                    ($capNames -contains 'hoverProvider') -and `
                    ($capNames -contains 'referencesProvider')
            } else {
                # No initialize result (dispatch 000326, item A): not received, not an error -- the doctor's
                # existing UNKNOWN row applies, and this names what came in place of a result.
                $flat.Error = ('probe: ' + $initResult.Problem)
            }
        }
    }
    $flat.InterceptsSeen = @($seen | Select-Object -Unique)

    # Best-effort clean shutdown, then tree-kill to reap PSES (report-only: leave no orphan).
    try { Write-LspFrame -Stream $to -Json (@{ jsonrpc = '2.0'; id = 99; method = 'shutdown' } | ConvertTo-Json -Compress) } catch { }
    try { Write-LspFrame -Stream $to -Json (@{ jsonrpc = '2.0'; method = 'exit'; params = @{} } | ConvertTo-Json -Compress) } catch { }
    try { $to.Close() } catch { }
    if (-not $proc.WaitForExit(4000)) { try { $proc.Kill($true) } catch { try { $proc.Kill() } catch { } } }
    $flat.Exited = $proc.HasExited
} catch {
    $flat.Error = ('probe: ' + [string]$_.Exception.Message)
} finally {
    if ($null -ne $proc) {
        try { if (-not $proc.HasExited) { $proc.Kill($true) } } catch { }
    }
}

[System.IO.File]::WriteAllText($ResultPath, ($flat | ConvertTo-Json -Depth 5 -Compress), (New-Object System.Text.UTF8Encoding($false)))
