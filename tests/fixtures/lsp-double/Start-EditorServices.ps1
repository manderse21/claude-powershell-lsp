#Requires -Version 5.1

# Start-EditorServices.ps1 -- a SCRIPTED language-server stand-in for the daemon's tests
# (dispatch 000315, ER3, ruling ER3-R2). This is NOT PowerShell Editor Services.
#
# HOW IT STANDS IN. pses-daemon.ps1 starts its language server from the bundle under the data
# root -- <data root>/PowerShellEditorServices/PowerShellEditorServices/Start-EditorServices.ps1,
# launched with -Stdio (Get-PsesStartScript in scripts/lib/lsp-common.ps1) -- and speaks LSP to
# it over stdin and stdout. A test stages THIS file at that path in a temporary data root, with a
# scenario file beside it, and the real daemon starts it exactly as it starts the real server.
# The daemon gains nothing for it: no parameter, no environment variable, no branch. Test-only:
# it lives under tests/ and nothing under scripts/ names it.
#
# WHAT IT SPEAKS -- just enough LSP to be scripted by lsp-double-scenario.json beside this file:
#   initialize            -> a result, an error (code and message), or silence; with 'initializeByStart' (dispatch
#                            000325), the plan for the Nth server this data root starts (the first is 0, counted from
#                            the 'start' events already in the events file), the last repeating -- so one scenario can
#                            make the first respawn silent and the next answer, without a test racing the daemon
#   any other request     -> a result, a null result, an error, or silence, chosen by method (optionally a
#                            'sequence': the Nth request of a method gets the Nth answer, the last repeating)
#   any request, 'raw'    -> the plan's 'raw' text sent verbatim as the response, every @@ID@@ in it replaced by the
#                            request's id (dispatch 000317): what the other modes cannot send -- a result AND an
#                            error, an error that is not an object, an error whose id is null. A list of texts is
#                            sent as that many frames, in order.
#   didOpen / didChange   -> publishDiagnostics at chosen delays, once or several times (so a
#                            later, different publication for the same document is scriptable). A step may be
#                            limited to given document versions ('versions': the open is 0, the first change 1),
#                            and with 'holdUntilChange' its publication waits for the document's NEXT change and is
#                            due 'delayMs' after that (dispatch 000321) -- so which of the daemon's passes an answer
#                            lands in is decided by the messages, not by a schedule the host's load can shift.
#   didChangeConfiguration -> when the scenario's 'configurationChange' asks for it (dispatch 000319), an EMPTY
#                            publishDiagnostics for every document open at that moment, at a chosen delay --
#                            what PSES v4.6.0 does on a configuration change (AnalysisService.ClearOpenFileMarkers).
#                            didOpen and didClose keep the set of open documents.
#   shutdown / exit       -> the usual
# Diagnostics are DERIVED FROM THE DOCUMENT TEXT, so two documents with different content get
# different answers: every line holding 'DOUBLE-DIAG:<word>' yields one Warning on that line
# whose message is <word>, prefixed with the publication step's tag and, when the scenario asks
# for it, suffixed with '@v<version>' (the document version the publication answers).
#
# WHAT IT RECORDS. Every message it receives and every message it sends is appended to
# lsp-double-events.jsonl beside this file, and its pid is written to lsp-double.pid, so a test
# can assert what the daemon sent (one open per document, for instance) and prove afterwards
# that this process is gone. A message it sends is recorded BEFORE it is written (dispatch 000321):
# whoever reads the message may stop this process at once, so nothing may depend on what would run
# after the write. A 'send' event therefore says what was about to be written; that it ARRIVED is for
# the receiver to say (the daemon's log, its answers). The scenario's 'pauseAfterSendMs' holds this
# process still after every message it writes, which gives such a stop as long as a test wants to land
# in; the 'start' event carries it, so a test can tell that it was in force.
#
# It exits when its stdin closes, on 'exit', or after the scenario's lifetimeSec, so a test that
# goes wrong cannot leave it running. Nothing but LSP frames is ever written to stdout.
#
# ASCII-only (Windows PowerShell 5.1 reads a UTF-8-without-BOM file through Windows-1252).

param(
    # The daemon's launch arguments (Start-PsesProcess). Accepted so the launch binds exactly as
    # the real server's does, and otherwise unused.
    [string] $HostName = '',
    [string] $HostProfileId = '',
    [string] $HostVersion = '',
    [string] $BundledModulesPath = '',
    [string] $LogPath = '',
    [string] $LogLevel = '',
    [string] $SessionDetailsPath = '',
    [switch] $Stdio,
    [Parameter(ValueFromRemainingArguments = $true)] $Rest
)

$ErrorActionPreference = 'Stop'

$script:Here = $PSScriptRoot
$script:EventsPath = Join-Path $script:Here 'lsp-double-events.jsonl'
$script:ScenarioPath = Join-Path $script:Here 'lsp-double-scenario.json'
$script:Started = [System.Diagnostics.Stopwatch]::StartNew()

# Which server this data root is starting: the number of 'start' events already recorded (dispatch 000325), read before
# this one records its own. Each server of a root starts only after the one before it was stopped, so the count is exact.
$script:StartIndex = 0
try {
    if (Test-Path -LiteralPath $script:EventsPath) {
        $fs0 = New-Object System.IO.FileStream($script:EventsPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try { $text0 = (New-Object System.IO.StreamReader($fs0, [System.Text.Encoding]::UTF8)).ReadToEnd() } finally { $fs0.Dispose() }
        $script:StartIndex = ([regex]::Matches($text0, '"dir":\s*"start"')).Count
    }
} catch { $script:StartIndex = 0 }

# One append handle, shared for read by the test that tails it.
$script:EventsStream = New-Object System.IO.FileStream($script:EventsPath,
    [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)

function Write-DoubleEvent {
    param([hashtable] $Fields)
    try {
        $Fields['t'] = (Get-Date).ToString('o')
        $Fields['ms'] = [int]$script:Started.ElapsedMilliseconds
        $line = ($Fields | ConvertTo-Json -Compress -Depth 4) + "`n"
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($line)
        $script:EventsStream.Write($bytes, 0, $bytes.Length)
        $script:EventsStream.Flush()
    } catch { }
}

function Get-DoubleProp {
    param($Object, [string] $Name)
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

[System.IO.File]::WriteAllText((Join-Path $script:Here 'lsp-double.pid'), [string]$PID)

$script:Scenario = $null
try { $script:Scenario = ([System.IO.File]::ReadAllText($script:ScenarioPath)) | ConvertFrom-Json } catch { $script:Scenario = $null }
if ($null -eq $script:Scenario) { $script:Scenario = New-Object psobject }
$lifetimeSec = 600
$lt = Get-DoubleProp $script:Scenario 'lifetimeSec'
if ($null -ne $lt) { $lifetimeSec = [int]$lt }
# How long to stand still after each message written (Send-DoubleFrame); 0, the default, is not at all.
$script:PauseAfterSendMs = 0
$ps = Get-DoubleProp $script:Scenario 'pauseAfterSendMs'
if ($null -ne $ps) { $script:PauseAfterSendMs = [int]$ps }

Write-DoubleEvent @{ dir = 'start'; pid = $PID; host = $PSVersionTable.PSEdition; stdio = [bool]$Stdio; pauseAfterSendMs = $script:PauseAfterSendMs; startIndex = $script:StartIndex }

$script:In = [Console]::OpenStandardInput()
$script:Out = [Console]::OpenStandardOutput()
$script:Buf = New-Object System.Collections.Generic.List[byte]
$script:Chunk = New-Object byte[] 16384
$script:Pending = $null
# Scheduled outgoing frames: each @{ due = [DateTime]; json = [string]; note = [hashtable] }.
$script:Queue = New-Object System.Collections.ArrayList
# Publications waiting for their document's next change ('holdUntilChange', Add-DoublePublications): each @{ uri; delayMs;
# json; note }, queued by that change.
$script:Held = New-Object System.Collections.ArrayList
# How many requests of each method have been answered from a 'sequence' (Get-DoubleRequestPlan).
$script:CallCounts = @{}
# The documents the daemon has open, each URI as the daemon sent it, in the order opened (didOpen adds, didClose
# removes) -- what a configuration change publishes for (Add-DoubleConfigurationPublications, dispatch 000319).
$script:OpenUris = New-Object System.Collections.ArrayList

function Send-DoubleFrame {
    # RECORD, THEN WRITE (dispatch 000321). The event used to follow the write, and the daemon stops a server that answered
    # initialize with an error as soon as it has read the answer. A stop between the two left an answer the daemon had received
    # with no 'send' event -- the failure dispatch 000315's respawn test showed now and then in the container-pwsh CI job
    # ("Expected 1, but got 0."). Recorded first, the event is on disk before anyone can react to the message. It says no more
    # than that the message was about to be written: a stop can land before the write, and a write nobody reads any longer
    # raises nothing here (measured on both Windows hosts), so whether a message arrived is read from the daemon.
    # The pause is the scenario's 'pauseAfterSendMs': it stands where that gap was, so a test can hold it open.
    param([string] $Json, [hashtable] $Note)
    $body = [System.Text.Encoding]::UTF8.GetBytes($Json)
    $header = [System.Text.Encoding]::ASCII.GetBytes('Content-Length: ' + $body.Length + "`r`n`r`n")
    $Note['dir'] = 'send'
    Write-DoubleEvent $Note
    $script:Out.Write($header, 0, $header.Length)
    $script:Out.Write($body, 0, $body.Length)
    $script:Out.Flush()
    if ($script:PauseAfterSendMs -gt 0) { [System.Threading.Thread]::Sleep($script:PauseAfterSendMs) }
}

function Read-DoubleFrame {
    # One complete frame body out of the buffer, or $null when the buffer holds no whole frame.
    $n = $script:Buf.Count
    if ($n -lt 4) { return $null }
    $sep = -1
    for ($i = 0; $i -le $n - 4; $i++) {
        if ($script:Buf[$i] -eq 13 -and $script:Buf[$i + 1] -eq 10 -and $script:Buf[$i + 2] -eq 13 -and $script:Buf[$i + 3] -eq 10) { $sep = $i; break }
    }
    if ($sep -lt 0) { return $null }
    $header = [System.Text.Encoding]::ASCII.GetString($script:Buf.GetRange(0, $sep).ToArray())
    $len = -1
    foreach ($h in ($header -split "`r`n")) { if ($h -match '(?i)^\s*Content-Length:\s*(\d+)\s*$') { $len = [int]$Matches[1] } }
    if ($len -lt 0) { $script:Buf.RemoveRange(0, $sep + 4); return $null }
    if ($script:Buf.Count -lt $sep + 4 + $len) { return $null }
    $body = [System.Text.Encoding]::UTF8.GetString($script:Buf.GetRange($sep + 4, $len).ToArray())
    $script:Buf.RemoveRange(0, $sep + 4 + $len)
    return $body
}

function ConvertTo-DoubleIdJson {
    param($Id)
    if ($Id -is [string]) { return (ConvertTo-Json $Id -Compress) }
    return [string]$Id
}

function Get-DoubleRequestPlan {
    # How to answer a request: the scenario's entry for the method, else the default -- a result
    # for initialize, [] for codeAction, null for everything else.
    param([string] $Method)
    $entry = $null
    if ($Method -eq 'initialize') {
        $entry = Get-DoubleProp $script:Scenario 'initialize'
        # 'initializeByStart' (dispatch 000325): the plan for THIS server by its start index, the last repeating.
        $byStart = @(Get-DoubleProp $script:Scenario 'initializeByStart' | Where-Object { $null -ne $_ })
        if ($byStart.Count -gt 0) { $entry = $byStart[[Math]::Min($script:StartIndex, $byStart.Count - 1)] }
    }
    else {
        $reqs = Get-DoubleProp $script:Scenario 'requests'
        if ($null -ne $reqs) { $entry = Get-DoubleProp $reqs $Method }
    }
    # A 'sequence' answers the method's Nth request with its Nth plan (the last one repeats), so one scenario can
    # refuse a request once and answer it the next time.
    $seq = Get-DoubleProp $entry 'sequence'
    if ($null -ne $seq) {
        $n = 0
        if ($script:CallCounts.ContainsKey($Method)) { $n = [int]$script:CallCounts[$Method] }
        $script:CallCounts[$Method] = $n + 1
        $plans = @($seq)
        $entry = $plans[[Math]::Min($n, $plans.Count - 1)]
    }
    $mode = [string](Get-DoubleProp $entry 'mode')
    if ([string]::IsNullOrWhiteSpace($mode)) {
        if ($Method -eq 'initialize') { $mode = 'result' }
        elseif ($Method -eq 'textDocument/codeAction') { $mode = 'result' }
        else { $mode = 'null' }
    }
    $resultJson = 'null'
    $hasResult = ($null -ne $entry) -and ($null -ne $entry.PSObject.Properties['result'])
    if ($mode -eq 'result') {
        if ($hasResult) { $resultJson = ConvertTo-Json -InputObject $entry.result -Compress -Depth 30 }
        elseif ($Method -eq 'initialize') {
            $resultJson = '{"capabilities":{"textDocumentSync":1,"definitionProvider":true,"referencesProvider":true,' +
                '"hoverProvider":true,"documentSymbolProvider":true,"workspaceSymbolProvider":true,"codeActionProvider":true},' +
                '"serverInfo":{"name":"lsp-double","version":"0"}}'
        }
        elseif ($Method -eq 'textDocument/codeAction') { $resultJson = '[]' }
    }
    $code = Get-DoubleProp $entry 'code'
    if ($null -eq $code) { $code = -32603 }
    $message = [string](Get-DoubleProp $entry 'message')
    if ([string]::IsNullOrWhiteSpace($message)) { $message = 'lsp-double scripted error for ' + $Method }
    $delayMs = Get-DoubleProp $entry 'delayMs'
    if ($null -eq $delayMs) { $delayMs = 0 }
    $raw = @(Get-DoubleProp $entry 'raw' | ForEach-Object { [string]$_ })
    return @{ mode = $mode; resultJson = $resultJson; code = [int]$code; message = $message; delayMs = [int]$delayMs; raw = $raw }
}

function ConvertTo-DoubleEchoUri {
    # The URI the double publishes for a document, from the URI the daemon sent. 'verbatim' (the
    # default) echoes it exactly; 'flip-hex' swaps the case of every percent-escape's hex digits
    # (a server echoing them in the other case); 'lower-drive' lower-cases a Windows drive letter
    # (what PSES does on Windows, and the reason the daemon folds case there).
    param([string] $Uri)
    $mode = [string](Get-DoubleProp $script:Scenario 'echoUri')
    switch ($mode) {
        'flip-hex' {
            return [regex]::Replace($Uri, '%[0-9A-Fa-f]{2}', {
                    param($m)
                    $s = $m.Value
                    $out = '%'
                    foreach ($c in $s.Substring(1).ToCharArray()) {
                        if ([char]::IsUpper($c)) { $out += [string][char]::ToLowerInvariant($c) }
                        elseif ([char]::IsLower($c)) { $out += [string][char]::ToUpperInvariant($c) }
                        else { $out += [string]$c }
                    }
                    return $out
                })
        }
        'lower-drive' {
            if ($Uri -match '^file:///[A-Za-z]:') { return $Uri.Substring(0, 8) + $Uri.Substring(8, 1).ToLowerInvariant() + $Uri.Substring(9) }
            return $Uri
        }
        default { return $Uri }
    }
}

function Get-DoubleDiagnostics {
    # One Warning per line holding 'DOUBLE-DIAG:<word>'.
    param([string] $Text, [string] $Tag, [int] $Version)
    $out = New-Object System.Collections.ArrayList
    $versionTag = [bool](Get-DoubleProp $script:Scenario 'versionTag')
    $lines = $Text -split "`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], 'DOUBLE-DIAG:([A-Za-z0-9_\-]+)')
        if (-not $m.Success) { continue }
        $msg = $Tag + $m.Groups[1].Value
        if ($versionTag) { $msg = $msg + '@v' + $Version }
        [void]$out.Add([ordered]@{
                range    = [ordered]@{ start = [ordered]@{ line = $i; character = $m.Index }; end = [ordered]@{ line = $i; character = ($m.Index + $m.Length) } }
                severity = 2
                code     = 'DoubleRule'
                source   = 'lsp-double'
                message  = $msg
            })
    }
    # Leading comma: hand the caller the list itself, so an empty or one-element list stays a list.
    return , $out
}

function Add-DoublePublications {
    # Schedule the scenario's publication steps for one document event.
    param([string] $Uri, [string] $Text, [int] $Version, [string] $EventKind)
    $steps = @(Get-DoubleProp $script:Scenario 'publish')
    if ($steps.Count -eq 0 -or ($steps.Count -eq 1 -and $null -eq $steps[0])) { $steps = @([pscustomobject]@{ delayMs = 50; tag = '' }) }
    # A change lets go what an earlier event of the same document is holding for it ('holdUntilChange', below).
    if ($EventKind -eq 'change') {
        foreach ($h in @($script:Held | Where-Object { $_.uri -ceq $Uri })) {
            [void]$script:Held.Remove($h)
            [void]$script:Queue.Add(@{ due = (Get-Date).AddMilliseconds($h.delayMs); json = $h.json; note = $h.note })
        }
    }
    $echo = ConvertTo-DoubleEchoUri -Uri $Uri
    $stepIndex = 0
    foreach ($s in $steps) {
        $stepIndex++
        # A step may be limited to opens or changes ('on') and to documents whose URI contains a
        # given string ('uriContains'), so one daemon can carry several scenarios without crossing.
        $on = [string](Get-DoubleProp $s 'on')
        if (-not [string]::IsNullOrWhiteSpace($on) -and $on -ne $EventKind) { continue }
        $only = [string](Get-DoubleProp $s 'uriContains')
        if (-not [string]::IsNullOrWhiteSpace($only) -and -not $Uri.Contains($only)) { continue }
        $versions = @(Get-DoubleProp $s 'versions' | Where-Object { $null -ne $_ })
        if ($versions.Count -gt 0 -and $versions -notcontains $Version) { continue }
        $delay = Get-DoubleProp $s 'delayMs'
        if ($null -eq $delay) { $delay = 50 }
        $tag = [string](Get-DoubleProp $s 'tag')
        $diags = Get-DoubleDiagnostics -Text $Text -Tag $tag -Version $Version
        $json = ([ordered]@{ jsonrpc = '2.0'; method = 'textDocument/publishDiagnostics'
                params = [ordered]@{ uri = $echo; version = $Version; diagnostics = @($diags) } } | ConvertTo-Json -Compress -Depth 12)
        $note = @{ method = 'textDocument/publishDiagnostics'; uri = $echo; version = $Version; count = @($diags).Count; step = $stepIndex; tag = $tag }
        # 'holdUntilChange': the answer to THIS text, not due until the document's next change arrives (above).
        if ([bool](Get-DoubleProp $s 'holdUntilChange')) { [void]$script:Held.Add(@{ uri = $Uri; delayMs = [int]$delay; json = $json; note = $note }) }
        else { [void]$script:Queue.Add(@{ due = (Get-Date).AddMilliseconds([int]$delay); json = $json; note = $note }) }
    }
}

function Add-DoubleConfigurationPublications {
    # Schedule what the scenario's 'configurationChange' steps say for one configuration change (dispatch 000319): an
    # EMPTY publishDiagnostics for every document open at this moment, as PSES v4.6.0 publishes on a configuration
    # change -- with no document version, as PSES publishes. Each step says its delay ('delayMs') and may be limited to
    # documents whose URI contains a given string ('uriContains'), so the empty list can reach each document at its own
    # time. Without the key, a configuration change publishes nothing, as before. The change itself is recorded
    # ('configuration': how many documents were open, and the settings path it carried, if any).
    param([object] $Params)
    $sa = Get-DoubleProp (Get-DoubleProp (Get-DoubleProp $Params 'settings') 'powershell') 'scriptAnalysis'
    Write-DoubleEvent @{ dir = 'configuration'; open = $script:OpenUris.Count; settingsPath = [string](Get-DoubleProp $sa 'settingsPath') }
    $steps = @(Get-DoubleProp $script:Scenario 'configurationChange' | Where-Object { $null -ne $_ })
    foreach ($s in $steps) {
        $only = [string](Get-DoubleProp $s 'uriContains')
        $delay = Get-DoubleProp $s 'delayMs'
        if ($null -eq $delay) { $delay = 50 }
        foreach ($u in @($script:OpenUris)) {
            if (-not [string]::IsNullOrWhiteSpace($only) -and -not ([string]$u).Contains($only)) { continue }
            $echo = ConvertTo-DoubleEchoUri -Uri ([string]$u)
            $json = ([ordered]@{ jsonrpc = '2.0'; method = 'textDocument/publishDiagnostics'
                    params = [ordered]@{ uri = $echo; diagnostics = @() } } | ConvertTo-Json -Compress -Depth 12)
            [void]$script:Queue.Add(@{ due = (Get-Date).AddMilliseconds([int]$delay); json = $json
                    note = @{ method = 'textDocument/publishDiagnostics'; uri = $echo; count = 0; cause = 'configuration' } })
        }
    }
}

function Invoke-DoubleMessage {
    param([string] $Body)
    $msg = $null
    try { $msg = $Body | ConvertFrom-Json } catch { Write-DoubleEvent @{ dir = 'recv'; error = 'bad json' }; return }
    $method = [string](Get-DoubleProp $msg 'method')
    $hasId = ($null -ne $msg.PSObject.Properties['id'])
    $id = Get-DoubleProp $msg 'id'
    $params = Get-DoubleProp $msg 'params'
    $doc = Get-DoubleProp $params 'textDocument'
    $uri = [string](Get-DoubleProp $doc 'uri')
    $version = Get-DoubleProp $doc 'version'
    Write-DoubleEvent @{ dir = 'recv'; method = $method; id = $id; uri = $uri; version = $version }

    if ([string]::IsNullOrWhiteSpace($method)) { return }   # a response to something we never ask

    if ($hasId) {
        $plan = Get-DoubleRequestPlan -Method $method
        if ($method -eq 'shutdown') { $plan = @{ mode = 'null'; resultJson = 'null'; code = 0; message = ''; delayMs = 0 } }
        if ($plan.mode -eq 'silent') { Write-DoubleEvent @{ dir = 'silent'; method = $method; id = $id }; return }
        $idJson = ConvertTo-DoubleIdJson $id
        if ($plan.mode -eq 'raw') {
            # One frame per text, in order: each is due a millisecond after the one before it.
            $at = Get-Date
            $n = 0
            foreach ($text in @($plan.raw)) {
                [void]$script:Queue.Add(@{ due = $at.AddMilliseconds($plan.delayMs + $n); json = $text.Replace('@@ID@@', $idJson)
                        note = @{ method = $method; id = $id; mode = 'raw' } })
                $n++
            }
            return
        }
        if ($plan.mode -eq 'error') {
            $errJson = ([ordered]@{ code = $plan.code; message = $plan.message } | ConvertTo-Json -Compress)
            $json = '{"jsonrpc":"2.0","id":' + $idJson + ',"error":' + $errJson + '}'
        } elseif ($plan.mode -eq 'result') {
            $json = '{"jsonrpc":"2.0","id":' + $idJson + ',"result":' + $plan.resultJson + '}'
        } else {
            $json = '{"jsonrpc":"2.0","id":' + $idJson + ',"result":null}'
        }
        [void]$script:Queue.Add(@{ due = (Get-Date).AddMilliseconds($plan.delayMs); json = $json
                note = @{ method = $method; id = $id; mode = $plan.mode } })
        return
    }

    switch ($method) {
        'exit' { Write-DoubleEvent @{ dir = 'exit'; reason = 'exit notification' }; exit 0 }
        'textDocument/didOpen' {
            if (-not $script:OpenUris.Contains($uri)) { [void]$script:OpenUris.Add($uri) }
            Add-DoublePublications -Uri $uri -Text ([string](Get-DoubleProp $doc 'text')) -Version ([int]$version) -EventKind 'open'
        }
        'textDocument/didChange' {
            $changes = @(Get-DoubleProp $params 'contentChanges')
            $text = ''
            if ($changes.Count -gt 0) { $text = [string](Get-DoubleProp $changes[$changes.Count - 1] 'text') }
            Add-DoublePublications -Uri $uri -Text $text -Version ([int]$version) -EventKind 'change'
        }
        'textDocument/didClose' { [void]$script:OpenUris.Remove($uri) }
        'workspace/didChangeConfiguration' { Add-DoubleConfigurationPublications -Params $params }
        default { }
    }
}

try {
    while ($true) {
        if ($script:Started.Elapsed.TotalSeconds -ge $lifetimeSec) { Write-DoubleEvent @{ dir = 'exit'; reason = 'lifetime' }; break }

        # Send whatever is due, oldest first.
        $now = Get-Date
        $due = @($script:Queue | Where-Object { $_.due -le $now } | Sort-Object { $_.due })
        foreach ($d in $due) {
            [void]$script:Queue.Remove($d)
            Send-DoubleFrame -Json $d.json -Note $d.note
        }

        # Handle every whole frame already buffered.
        $f = Read-DoubleFrame
        while ($null -ne $f) { Invoke-DoubleMessage $f; $f = Read-DoubleFrame }

        # Wait for more input, but never past the next scheduled send.
        $waitMs = 50
        if ($script:Queue.Count -gt 0) {
            $next = @($script:Queue | Sort-Object { $_.due })[0].due
            $untilNext = [int][Math]::Max(0, ($next - (Get-Date)).TotalMilliseconds)
            $waitMs = [Math]::Min($waitMs, $untilNext)
        }
        if ($null -eq $script:Pending) { $script:Pending = $script:In.ReadAsync($script:Chunk, 0, $script:Chunk.Length) }
        if ($script:Pending.Wait([Math]::Max(1, $waitMs))) {
            $count = $script:Pending.Result
            $script:Pending = $null
            if ($count -le 0) { Write-DoubleEvent @{ dir = 'exit'; reason = 'stdin closed' }; break }
            $sub = New-Object byte[] $count
            [Array]::Copy($script:Chunk, 0, $sub, 0, $count)
            $script:Buf.AddRange($sub)
        }
    }
} catch {
    Write-DoubleEvent @{ dir = 'error'; message = $_.Exception.Message }
} finally {
    try { $script:EventsStream.Dispose() } catch { }
}
exit 0
