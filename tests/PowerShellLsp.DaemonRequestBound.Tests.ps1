#Requires -Version 5.1
# A stalled client cannot hold the daemon (dispatch 000316, leg ER4 -- enterprise-review finding
# ER-F10, owner ruling ER4-R5).
#
# WHAT IS UNDER TEST. scripts/pses-daemon.ps1 serves one client at a time from one loop that also
# writes the heartbeat, checks the idle expiry and honours shutdown. It read each request with an
# unbounded synchronous ReadLine, so a client that connected and sent nothing held that loop -- and,
# the pipe having a single instance, kept every other client from even connecting. The request line
# must now arrive within 5,000 ms and under 1 MiB; a client outside either is disconnected and
# logged, and the daemon keeps serving.
#
# HOW. The REAL daemon, started by this file under this host (Windows PowerShell 5.1 or
# PowerShell 7) against a data root with no PowerShell Editor Services installed: it comes up
# serving 'unavailable' and answers 'ping', which is all these cases need. The misbehaving clients
# are a few lines each, here; nothing ships.
#
# RED CONTROL. This file copied into the base tree (654f824) fails the silent-client, partial-line,
# heartbeat and size-cap cases there (the second client is never answered; the heartbeat stops;
# an oversized line is read whole). Measured on both local hosts; recorded in the dispatch 000316
# record. The ordinary request, the at-the-cap request and the connect-and-close client pass there
# too: they are the controls.
#
# ASCII only (Windows PowerShell 5.1 reads UTF-8 without a BOM as Windows-1252).

BeforeAll {
    $script:BrRepo = Split-Path -Parent $PSScriptRoot
    . (Join-Path $script:BrRepo 'scripts/lib/lsp-common.ps1')
    . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Set-PslsOwnerMarker, Remove-PslsRootWithRetry

    $script:BrHost = (Get-Process -Id $PID).Path
    $script:BrPsHost = 'powershell'
    if ($PSVersionTable.PSVersion.Major -ge 6) { $script:BrPsHost = 'pwsh' }
    $script:BrRoot = Join-Path ([IO.Path]::GetTempPath()) ('psls-er4-bound-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $script:BrRoot | Out-Null
    Set-PslsOwnerMarker -DataRoot $script:BrRoot -MintingFile 'tests/PowerShellLsp.DaemonRequestBound.Tests.ps1'
    $script:BrSid = 'er4br' + [guid]::NewGuid().ToString('N').Substring(0, 10)
    $script:BrPipe = Get-DaemonPipeName -SessionId $script:BrSid
    $script:BrLog = Join-Path (Join-Path $script:BrRoot 'logs') 'pses-daemon.log'
    $script:BrSession = Join-Path (Join-Path $script:BrRoot 'session') ($script:BrSid + '.json')
    $script:BrClients = New-Object System.Collections.ArrayList

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:BrHost
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
        (Join-Path $script:BrRepo 'scripts/pses-daemon.ps1'), '-SessionId', $script:BrSid, '-PsHost', $script:BrPsHost,
        '-DataRoot', $script:BrRoot, '-IdleTtlMin', '10')
    $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $script:BrRoot
    $script:BrProc = [System.Diagnostics.Process]::Start($psi)
    $null = $script:BrProc.StandardOutput.ReadToEndAsync()
    $null = $script:BrProc.StandardError.ReadToEndAsync()

    function script:Connect-BrClient {
        param([int]$TimeoutMs = 10000)
        $c = New-Object System.IO.Pipes.NamedPipeClientStream('.', $script:BrPipe,
            [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
        [void]$script:BrClients.Add($c)
        $c.Connect($TimeoutMs)
        return $c
    }

    function script:Invoke-BrRequest {
        # One request the way a shipped client sends it: connect, one line, read one line.
        # Returns the response line, or $null when none arrived in time.
        param([string]$Json, [int]$ConnectMs = 10000, [int]$ReadMs = 10000)
        $c = $null
        try {
            $c = Connect-BrClient -TimeoutMs $ConnectMs
            $w = New-Object System.IO.StreamWriter($c, (New-Object Text.UTF8Encoding($false)), 4096, $true)
            $w.NewLine = "`n"; $w.AutoFlush = $true
            $w.WriteLine($Json)
            $r = New-Object System.IO.StreamReader($c, [Text.Encoding]::UTF8, $false, 4096, $true)
            $t = $r.ReadLineAsync()
            if (-not $t.Wait($ReadMs)) { return $null }
            return $t.Result
        } catch {
            return $null
        } finally { if ($null -ne $c) { try { $c.Dispose() } catch { } } }
    }

    function script:Get-BrLogText {
        if (-not (Test-Path -LiteralPath $script:BrLog)) { return '' }
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($script:BrLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        try { return (New-Object System.IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
    }

    function script:Get-BrCount {
        param([string]$Pattern)
        return @([regex]::Matches((Get-BrLogText), $Pattern)).Count
    }

    function script:Wait-BrDisconnected {
        # $true once the daemon has ended this client's connection (a read returns end-of-stream
        # or fails), within $TimeoutMs.
        param($Client, [int]$TimeoutMs = 15000)
        $buf = New-Object byte[] 16
        try {
            $t = $Client.ReadAsync($buf, 0, $buf.Length)
            if (-not $t.Wait($TimeoutMs)) { return $false }
            return ($t.Result -eq 0)
        } catch { return $true }
    }

    function script:Get-BrHeartbeat {
        if (-not (Test-Path -LiteralPath $script:BrSession)) { return '' }
        $m = [regex]::Match([System.IO.File]::ReadAllText($script:BrSession), '"heartbeat"\s*:\s*"([^"]+)"')
        if ($m.Success) { return $m.Groups[1].Value }
        return ''
    }

    # Wait for the pipe rather than for a wall-clock guess.
    $script:BrReady = $false
    for ($i = 0; $i -lt 150; $i++) {
        $pong = Invoke-BrRequest -Json '{"action":"ping"}' -ConnectMs 500 -ReadMs 3000
        if ($pong -and $pong -match '"action"\s*:\s*"ping"') { $script:BrReady = $true; break }
        if ($script:BrProc.HasExited) { break }
        Start-Sleep -Milliseconds 200
    }
}

AfterAll {
    foreach ($c in @($script:BrClients)) { try { $c.Dispose() } catch { } }
    # The daemon honours shutdown -- the last thing a stalled client used to block. Then make
    # sure: stop exactly this process if it is still there, and prove it is gone.
    if ($null -ne $script:BrProc) {
        if (-not $script:BrProc.HasExited) {
            [void](Invoke-BrRequest -Json '{"action":"shutdown"}' -ConnectMs 3000 -ReadMs 5000)
            [void]$script:BrProc.WaitForExit(15000)
        }
        if (-not $script:BrProc.HasExited) { try { $script:BrProc.Kill() } catch { }; [void]$script:BrProc.WaitForExit(15000) }
    }
    Remove-PslsRootWithRetry -Path $script:BrRoot
}

Describe 'ER4 bound-request: the daemon bounds a request line in time and size (dispatch 000316)' {
    It 'the daemon came up and answered a ping (nothing below can pass vacuously)' {
        $script:BrReady | Should -BeTrue
    }

    It 'control: an ordinary request is answered at once, as before' {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $resp = Invoke-BrRequest -Json '{"action":"ping"}'
        $sw.Stop()
        $resp | Should -Match '"ok"\s*:\s*true'
        $resp | Should -Match '"action"\s*:\s*"ping"'
        $sw.ElapsedMilliseconds | Should -BeLessThan 3000
    }

    It 'a client that connects and sends nothing is disconnected at the 5 s bound and logged, and the next client is answered' {
        $before = Get-BrCount -Pattern 'request refused: no complete request line within 5000 ms \(0 bytes received\)'
        $silent = Connect-BrClient
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            # The pipe has ONE instance, so this client cannot even connect while the silent one
            # holds it: before the bound it waited for as long as the silent client stayed.
            $resp = Invoke-BrRequest -Json '{"action":"ping"}' -ConnectMs 20000 -ReadMs 10000
            $sw.Stop()
            $resp | Should -Match '"action"\s*:\s*"ping"' -Because 'the second client must be answered'
            $sw.ElapsedMilliseconds | Should -BeGreaterOrEqual 4000 -Because 'it was answered only after the silent client was cut off'
            $sw.ElapsedMilliseconds | Should -BeLessThan 15000 -Because 'and that happened at the bound, not later'
            Wait-BrDisconnected -Client $silent | Should -BeTrue -Because 'the daemon ended the silent connection'
            (Get-BrCount -Pattern 'request refused: no complete request line within 5000 ms \(0 bytes received\)') |
                Should -Be ($before + 1)
            $script:BrProc.HasExited | Should -BeFalse -Because 'it keeps serving'
        } finally {
            # Release the daemon whatever happened -- in the base tree this is what unblocks it,
            # so the cases after this one are measured on their own.
            try { $silent.Dispose() } catch { }
        }
    }

    It 'a client that sends part of a line and stalls is refused the same way' {
        $before = Get-BrCount -Pattern 'request refused: no complete request line within 5000 ms \(13 bytes received\)'
        $half = Connect-BrClient
        try {
            $bytes = [Text.Encoding]::UTF8.GetBytes('{"action":"pi')
            $half.Write($bytes, 0, $bytes.Length)
            $half.Flush()
            $resp = Invoke-BrRequest -Json '{"action":"ping"}' -ConnectMs 20000 -ReadMs 10000
            $resp | Should -Match '"action"\s*:\s*"ping"'
            Wait-BrDisconnected -Client $half | Should -BeTrue
            (Get-BrCount -Pattern 'request refused: no complete request line within 5000 ms \(13 bytes received\)') |
                Should -Be ($before + 1)
        } finally { try { $half.Dispose() } catch { } }
    }

    It 'the heartbeat keeps beating while a silent client is connected' {
        # The heartbeat is written every 10 s from the same loop the read used to hold.
        $silent = Connect-BrClient
        try {
            Start-Sleep -Milliseconds 300
            $first = Get-BrHeartbeat
            $first | Should -Not -BeNullOrEmpty
            Start-Sleep -Seconds 13
            Get-BrHeartbeat | Should -Not -Be $first -Because 'the loop must not be held by a client that sends nothing'
        } finally { try { $silent.Dispose() } catch { } }
    }

    It 'a request line over the 1 MiB cap is refused and logged, and the next client is answered at once' {
        # The cap as a literal here, so this case measures the daemon itself -- also in the base
        # tree, where the constant's function does not exist; the constant is checked last.
        $max = 1048576
        $before = Get-BrCount -Pattern 'request refused: request line longer than 1048576 bytes'
        $big = Connect-BrClient
        try {
            $payload = New-Object byte[] ($max + 1)
            for ($i = 0; $i -lt $payload.Length; $i++) { $payload[$i] = 0x78 }
            # Written asynchronously: the daemon stops reading at the cap and drops the connection,
            # so the rest of this write is expected to fail.
            $wt = $big.WriteAsync($payload, 0, $payload.Length)
            Wait-BrDisconnected -Client $big | Should -BeTrue
            try { [void]$wt.Wait(5000) } catch { }
        } finally { try { $big.Dispose() } catch { } }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $resp = Invoke-BrRequest -Json '{"action":"ping"}' -ConnectMs 10000 -ReadMs 10000
        $resp | Should -Match '"action"\s*:\s*"ping"'
        $sw.ElapsedMilliseconds | Should -BeLessThan 4000 -Because 'an oversized line is refused when it outgrows the cap, not at the time bound'
        (Get-BrCount -Pattern 'request refused: request line longer than 1048576 bytes') | Should -Be ($before + 1)
        Get-DaemonRequestMaxBytes | Should -Be $max
        Get-DaemonRequestTimeoutMs | Should -Be 5000
    }

    It 'control: a request of exactly 1 MiB is still answered' {
        $max = 1048576
        $head = '{"action":"ping"'
        $line = $head + (' ' * ($max - $head.Length - 1)) + '}'
        [Text.Encoding]::UTF8.GetByteCount($line) | Should -Be $max
        $resp = Invoke-BrRequest -Json $line -ConnectMs 10000 -ReadMs 20000
        $resp | Should -Match '"action"\s*:\s*"ping"'
    }

    It 'control: a client that connects and closes without sending (the POSIX presence probe) is an empty request, not a refusal' {
        $refusedBefore = Get-BrCount -Pattern 'request refused'
        $emptyBefore = Get-BrCount -Pattern 'empty request'
        $c = Connect-BrClient
        $c.Dispose()
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ((Get-BrCount -Pattern 'empty request') -eq $emptyBefore -and $sw.ElapsedMilliseconds -lt 10000) { Start-Sleep -Milliseconds 100 }
        (Get-BrCount -Pattern 'empty request') | Should -Be ($emptyBefore + 1)
        (Get-BrCount -Pattern 'request refused') | Should -Be $refusedBefore
        Invoke-BrRequest -Json '{"action":"ping"}' | Should -Match '"action"\s*:\s*"ping"'
    }
}

Describe 'ER4 bound-reader: Read-BoundedRequestLine reads a line as the ReadLine it replaces did (dispatch 000316)' {
    BeforeAll {
        function script:Read-BrBytes {
            param([byte[]]$Bytes, [int]$TimeoutMs = 2000, [int]$MaxBytes = 1048576)
            $ms = New-Object System.IO.MemoryStream(, $Bytes)
            try { return (Read-BoundedRequestLine -Stream $ms -TimeoutMs $TimeoutMs -MaxBytes $MaxBytes) } finally { $ms.Dispose() }
        }
    }
    It 'reads a line ended by <Label> exactly as StreamReader.ReadLine does' -ForEach @(
        @{ Label = 'LF'; Text = "{`"action`":`"ping`"}`nrest" },
        @{ Label = 'CR LF'; Text = "{`"action`":`"ping`"}`r`nrest" },
        @{ Label = 'CR'; Text = "{`"action`":`"ping`"}`rrest" },
        @{ Label = 'end of stream'; Text = '{"action":"pi' },
        @{ Label = 'an empty line'; Text = "`nrest" }
    ) {
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($Text)
        $want = (New-Object System.IO.StreamReader((New-Object System.IO.MemoryStream(, $bytes)), [Text.Encoding]::UTF8, $false)).ReadLine()
        $got = Read-BrBytes -Bytes $bytes
        $got.Refused | Should -BeFalse
        $got.Line | Should -BeExactly $want
    }
    It 'returns $null, as ReadLine did, when the client closed having sent nothing' {
        $got = Read-BrBytes -Bytes ([byte[]]@())
        $got.Refused | Should -BeFalse
        $got.Line | Should -BeNullOrEmpty
        $null -eq $got.Line | Should -BeTrue
    }
    It 'drops a UTF-8 byte order mark and keeps non-ASCII text intact' {
        $text = '{"action":"ping","file":"C:/a' + [char]0x00E9 + [char]0x4E2D + '.ps1"}'
        $bytes = [byte[]](@(0xEF, 0xBB, 0xBF) + @((New-Object Text.UTF8Encoding($false)).GetBytes($text + "`n")))
        (Read-BrBytes -Bytes $bytes).Line | Should -BeExactly $text
    }
    It 'refuses a line one byte over its cap, and accepts one exactly at it' {
        (Read-BrBytes -Bytes ([Text.Encoding]::ASCII.GetBytes(('a' * 11) + "`n")) -MaxBytes 10).Refused | Should -BeTrue
        $ok = Read-BrBytes -Bytes ([Text.Encoding]::ASCII.GetBytes(('a' * 10) + "`n")) -MaxBytes 10
        $ok.Refused | Should -BeFalse
        $ok.Line | Should -BeExactly ('a' * 10)
    }
}

Describe 'ER4 bound-client: a shipped client never sends a request over the cap (dispatch 000316)' {
    # Review finding R3: an edit's touched ranges, one per hunk of its patch, are the one part of a
    # shipped request that grows without bound. The client drops them -- the existing scoping
    # fail-open, whole-file -- rather than send a line the daemon would refuse.
    BeforeAll {
        function script:New-BrEditRequest {
            # A diagnostics request shaped as scripts/lsp-client.ps1 builds one, with $Ranges ranges.
            param([int]$Ranges)
            $list = New-Object System.Collections.Generic.List[object]
            for ($i = 0; $i -lt $Ranges; $i++) { $list.Add([pscustomobject]@{ start = 100000 + 8 * $i; end = 100000 + 8 * $i }) }
            $req = [ordered]@{ action = 'diagnostics'; file = 'C:\work\edited.ps1'; cwd = 'C:\work' }
            $req['protocolVersion'] = Get-LspProtocolVersion
            $req['capabilities'] = Get-LspClientCapabilities
            if ($Ranges -gt 0) { $req['touchedRanges'] = @($list.ToArray()) }
            return $req
        }
    }
    It 'an edit whose touched ranges would outgrow 1 MiB goes whole-file instead of over the cap' {
        $req = New-BrEditRequest -Ranges 45000
        ([Text.Encoding]::UTF8.GetByteCount(($req | ConvertTo-Json -Compress))) | Should -BeGreaterThan 1048576 -Because 'the case must really be over the cap'
        $r = ConvertTo-DaemonRequestLine -Request $req
        $r.Dropped | Should -BeTrue
        [Text.Encoding]::UTF8.GetByteCount($r.Line) | Should -BeLessOrEqual 1048576
        # The ranges ARRAY is gone (the capabilities object's own touchedRanges flag stays).
        $r.Line | Should -Not -Match '"touchedRanges":\['
        $o = $r.Line | ConvertFrom-Json
        @($o.PSObject.Properties.Name) | Should -Not -Contain 'touchedRanges'
        $o.action | Should -Be 'diagnostics'
        $o.file | Should -Be 'C:\work\edited.ps1'
    }
    It 'control: an ordinary edit''s request is byte-identical to the line the client wrote before' {
        $req = New-BrEditRequest -Ranges 28
        $before = ($req | ConvertTo-Json -Compress)
        $r = ConvertTo-DaemonRequestLine -Request $req
        $r.Dropped | Should -BeFalse
        $r.Line | Should -BeExactly $before
        $r.Line | Should -Match '"touchedRanges":\[\{'
    }
    It 'the client''s diagnostics request is the line ConvertTo-DaemonRequestLine returns' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:BrRepo 'scripts/lsp-client.ps1'), [ref]$null, [ref]$null)
        $fn = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-Diagnostics' }, $true))
        $fn.Count | Should -Be 1
        $body = $fn[0].Extent.Text
        $body | Should -Match ([regex]::Escape('$reqLine = ConvertTo-DaemonRequestLine -Request $reqObj'))
        $body | Should -Match ([regex]::Escape('$writer.WriteLine($reqLine.Line)'))
        $body | Should -Not -Match ([regex]::Escape('$writer.WriteLine(($reqObj | ConvertTo-Json -Compress))'))
        # Review finding R10: the line is built BEFORE the connect, so its cost never eats into the
        # daemon's 5,000 ms window, which starts when the daemon accepts.
        $build = $body.IndexOf('$reqLine = ConvertTo-DaemonRequestLine -Request $reqObj')
        $connect = $body.IndexOf('$client.Connect(')
        $build | Should -BeGreaterThan 0
        $connect | Should -BeGreaterThan $build -Because 'the request must be built before connecting'
    }
}
