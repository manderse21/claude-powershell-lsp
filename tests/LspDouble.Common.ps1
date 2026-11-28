#Requires -Version 5.1

# LspDouble.Common.ps1 -- drive the REAL daemon against the scripted language-server stand-in
# (dispatch 000315, ER3, ruling ER3-R2). NOT a *.Tests.ps1 file, so Pester never collects it.
# Dot-source it AFTER scripts/lib/lsp-common.ps1 and tests/Integration.Common.ps1 (it uses
# Get-Prop, Add-ProcessArguments, Get-DaemonPipeName, Set-PslsOwnerMarker, Invoke-DaemonRequest,
# Wait-DaemonPipeReady and Remove-PslsRootWithRetry from them).
#
# THE STAND-IN STANDS IN THROUGH THE BUNDLE PATH THE DAEMON ALREADY READS. The daemon starts its
# server from <data root>/PowerShellEditorServices/PowerShellEditorServices/Start-EditorServices.ps1
# (Get-PsesStartScript), so New-LspDoubleRoot copies tests/fixtures/lsp-double/Start-EditorServices.ps1
# to exactly that path in a fresh temporary data root and writes the scenario beside it. The
# daemon is launched the ordinary way, with only parameters it already has; nothing in it knows
# a stand-in exists.
#
# THE ANALYZER SIGNAL. The daemon decides PSScriptAnalyzer is available by whether
# <data root>/modules exists (Start-PsesProcess). The root carries an empty one unless
# -WithoutAnalyzer is given, which yields the daemon's parser-only 'degraded' passes.
#
# THE ROOT IS A psls* ROOT. Its leaf starts 'psls', so the suite's own backstops see it: the
# zero-net-new-roots census and Get-IntegrationDaemonLeak, which recognises a suite daemon by a
# -DataRoot whose leaf starts 'psls'. Remove-LspDoubleRoot tears it down.
#
# ASCII-only (Windows PowerShell 5.1 reads a UTF-8-without-BOM file through Windows-1252).

function Get-LspDoubleSource {
    # The stand-in's source, in this tree.
    return (Join-Path $PSScriptRoot 'fixtures/lsp-double/Start-EditorServices.ps1')
}

function Get-LspDoubleHost {
    # The host the daemon (and so the stand-in) runs under: the host running this test. A test run
    # under Windows PowerShell 5.1 drives a 5.1 daemon; one under PowerShell 7 drives a pwsh daemon.
    if ($PSVersionTable.PSEdition -eq 'Desktop') { return 'powershell' }
    return 'pwsh'
}

function New-LspDoubleRoot {
    param(
        [Parameter(Mandatory = $true)][hashtable] $Scenario,
        [switch] $WithoutAnalyzer,
        [string] $Tag = 'er3'
    )
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-' + $Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    Set-PslsOwnerMarker -DataRoot $root -MintingFile 'tests/LspDouble.Common.ps1'
    $bundleDir = Join-Path $root 'PowerShellEditorServices/PowerShellEditorServices'
    New-Item -ItemType Directory -Force -Path $bundleDir | Out-Null
    Copy-Item -LiteralPath (Get-LspDoubleSource) -Destination (Join-Path $bundleDir 'Start-EditorServices.ps1') -Force
    $json = $Scenario | ConvertTo-Json -Depth 30
    [System.IO.File]::WriteAllText((Join-Path $bundleDir 'lsp-double-scenario.json'), $json, (New-Object System.Text.UTF8Encoding($false)))
    if (-not $WithoutAnalyzer) { New-Item -ItemType Directory -Force -Path (Join-Path $root 'modules') | Out-Null }
    $docs = Join-Path $root 'docs'
    New-Item -ItemType Directory -Force -Path $docs | Out-Null
    return [pscustomobject]@{
        Root       = $root
        BundleDir  = $bundleDir
        DocsDir    = $docs
        EventsPath = (Join-Path $bundleDir 'lsp-double-events.jsonl')
        PidPath    = (Join-Path $bundleDir 'lsp-double.pid')
        LogPath    = (Join-Path $root 'logs/pses-daemon.log')
        Session    = ''
        Pipe       = ''
        Proc       = $null
    }
}

function New-LspRealRoot {
    # A context over an ALREADY PROVISIONED data root (PSES and PSScriptAnalyzer vendored by
    # ensure-pses.ps1 / ensure-pssa.ps1), so Start-LspDoubleDaemon starts the daemon against the REAL
    # server. -DocsDir is where the test's documents live (a root of the test's own; the shared data
    # root is not written to beyond the daemon's own logs and session record).
    param([Parameter(Mandatory = $true)][string] $DataRoot, [Parameter(Mandatory = $true)][string] $DocsDir)
    New-Item -ItemType Directory -Force -Path $DocsDir | Out-Null
    return [pscustomobject]@{
        Root       = $DataRoot
        BundleDir  = (Join-Path $DataRoot 'PowerShellEditorServices/PowerShellEditorServices')
        DocsDir    = $DocsDir
        EventsPath = ''
        PidPath    = ''
        LogPath    = (Join-Path $DataRoot 'logs/pses-daemon.log')
        Session    = ''
        Pipe       = ''
        Proc       = $null
    }
}

function Start-LspDoubleDaemon {
    # Launch the REAL pses-daemon.ps1 from -PluginRoot against the double's data root. -ExtraArgs
    # are existing daemon parameters only (for instance -SettleMs / -MaxWaitMs). Returns $Ctx with
    # Session, Pipe and Proc filled in, after the pipe answers a ping.
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [Parameter(Mandatory = $true)][string] $PluginRoot,
        [string[]] $ExtraArgs = @(),
        [int] $ReadyTimeoutMs = 30000
    )
    $daemonHost = Get-LspDoubleHost
    $Ctx.Session = 'er3' + [guid]::NewGuid().ToString('N').Substring(0, 10)
    $Ctx.Pipe = Get-DaemonPipeName -SessionId $Ctx.Session
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $daemonHost
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    Add-ProcessArguments $psi (@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            (Join-Path $PluginRoot 'scripts/pses-daemon.ps1'),
            '-SessionId', $Ctx.Session, '-PsHost', $daemonHost, '-DataRoot', $Ctx.Root, '-IdleTtlMin', '5') + @($ExtraArgs))
    $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $Ctx.Root
    $Ctx.Proc = [System.Diagnostics.Process]::Start($psi)
    $null = $Ctx.Proc.StandardOutput.ReadToEndAsync()
    $null = $Ctx.Proc.StandardError.ReadToEndAsync()
    [void](Wait-DaemonPipeReady -SessionId $Ctx.Session -TimeoutMs $ReadyTimeoutMs)
    return $Ctx
}

function Get-LspDoubleSessionState {
    # The daemon's own session record state ('starting' / 'ready' / 'unavailable' / ...), or ''.
    param([Parameter(Mandatory = $true)] $Ctx)
    $sf = Join-Path $Ctx.Root ('session/' + $Ctx.Session + '.json')
    if (-not (Test-Path -LiteralPath $sf)) { return '' }
    try { return [string](Get-Prop ((Get-Content -LiteralPath $sf -Raw) | ConvertFrom-Json) 'state') } catch { return '' }
}

function Wait-LspDoubleSessionState {
    # Wait until the session record reads one of -States; returns the state seen last.
    param([Parameter(Mandatory = $true)] $Ctx, [string[]] $States, [int] $TimeoutMs = 30000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $s = ''
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        $s = Get-LspDoubleSessionState -Ctx $Ctx
        if ($States -contains $s) { return $s }
        Start-Sleep -Milliseconds 100
    }
    return $s
}

function Read-LspDoubleEvents {
    # Every event the stand-in recorded so far, parsed. Read with FileShare.ReadWrite: the stand-in
    # holds the file open for append while the test reads it.
    param([Parameter(Mandatory = $true)] $Ctx)
    if ([string]::IsNullOrWhiteSpace([string]$Ctx.EventsPath) -or -not (Test-Path -LiteralPath $Ctx.EventsPath)) { return @() }
    $text = ''
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($Ctx.EventsPath, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        $text = $sr.ReadToEnd()
    } catch { $text = '' } finally { if ($null -ne $fs) { try { $fs.Dispose() } catch { } } }
    $out = New-Object System.Collections.ArrayList
    foreach ($line in ($text -split "`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { [void]$out.Add(($line | ConvertFrom-Json)) } catch { }
    }
    return $out.ToArray()
}

function Read-LspDoubleDaemonLog {
    # The daemon's own log for this root ('' when absent), read shared: the daemon appends to it.
    param([Parameter(Mandatory = $true)] $Ctx)
    if (-not (Test-Path -LiteralPath $Ctx.LogPath)) { return '' }
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($Ctx.LogPath, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        return (New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)).ReadToEnd()
    } catch { return '' } finally { if ($null -ne $fs) { try { $fs.Dispose() } catch { } } }
}

function Wait-LspDoubleEvent {
    # Wait until the stand-in has recorded an event matching -Where; returns it, or $null.
    param([Parameter(Mandatory = $true)] $Ctx, [Parameter(Mandatory = $true)][scriptblock] $Where, [int] $TimeoutMs = 15000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        $hit = @(Read-LspDoubleEvents -Ctx $Ctx | Where-Object $Where)
        if ($hit.Count -gt 0) { return $hit[0] }
        Start-Sleep -Milliseconds 100
    }
    return $null
}

function Wait-LspDoubleDaemonLog {
    # Wait until the daemon log matches -Pattern at least -Count times; returns the count seen.
    param([Parameter(Mandatory = $true)] $Ctx, [Parameter(Mandatory = $true)][string] $Pattern, [int] $Count = 1, [int] $TimeoutMs = 15000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $n = 0
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        $n = ([regex]::Matches((Read-LspDoubleDaemonLog -Ctx $Ctx), $Pattern)).Count
        if ($n -ge $Count) { return $n }
        Start-Sleep -Milliseconds 100
    }
    return $n
}

function New-LspDoubleDocument {
    # Write a document into the root's docs/ directory (ASCII unless -Encoding says otherwise) and
    # return its full path.
    param([Parameter(Mandatory = $true)] $Ctx, [Parameter(Mandatory = $true)][string] $Name, [Parameter(Mandatory = $true)][string] $Text)
    $p = Join-Path $Ctx.DocsDir $Name
    $dir = Split-Path -Parent $p
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($p, $Text, (New-Object System.Text.UTF8Encoding($false)))
    return $p
}

function Invoke-LspDoubleDiagnostics {
    # One diagnostics round trip over the pipe; the parsed response or $null.
    param([Parameter(Mandatory = $true)] $Ctx, [Parameter(Mandatory = $true)][string] $File, [int] $ReadMs = 30000)
    return (Invoke-DaemonRequest -PipeName $Ctx.Pipe -ReadMs $ReadMs -Request @{
            action = 'diagnostics'; file = $File; cwd = $Ctx.DocsDir })
}

function Get-LspDoubleMessages {
    # The diagnostic messages of a diagnostics response, sorted, joined with ','.
    param($Response)
    $d = @(Get-Prop $Response 'diagnostics')
    return ((@($d | Where-Object { $null -ne $_ } | ForEach-Object { [string](Get-Prop $_ 'message') }) | Sort-Object) -join ',')
}

function Test-LspDoubleProcessAlive {
    param([int] $ProcessIdValue)
    if ($ProcessIdValue -le 0) { return $false }
    return ($null -ne (Get-Process -Id $ProcessIdValue -ErrorAction SilentlyContinue))
}

function Stop-LspDoubleDaemon {
    # Stop EXACTLY the processes this context started -- its daemon, and the stand-in that daemon
    # launched -- and prove both are gone. The daemon is asked to shut down over its pipe first
    # (which also sends the stand-in 'shutdown' and 'exit'); anything still alive after that is
    # stopped by pid, and only after its identity is verified: the daemon by the Process handle
    # this context holds, the stand-in by the pid it recorded in THIS root, confirmed against its
    # command line naming this root's start script. Returns @{ DaemonGone; DoubleGone }.
    param([Parameter(Mandatory = $true)] $Ctx)
    $daemonPid = 0
    if ($null -ne $Ctx.Proc) { try { $daemonPid = $Ctx.Proc.Id } catch { $daemonPid = 0 } }
    # The server's pid: the stand-in records its own; for the real server (a context over a provisioned
    # root, New-LspRealRoot) it is the psesPid the daemon writes to its session record.
    $doublePid = 0
    if (-not [string]::IsNullOrWhiteSpace([string]$Ctx.PidPath) -and (Test-Path -LiteralPath $Ctx.PidPath)) {
        try { $doublePid = [int]([System.IO.File]::ReadAllText($Ctx.PidPath).Trim()) } catch { $doublePid = 0 }
    }
    if ($doublePid -le 0 -and -not [string]::IsNullOrWhiteSpace([string]$Ctx.Session)) {
        $sf = Join-Path $Ctx.Root ('session/' + $Ctx.Session + '.json')
        if (Test-Path -LiteralPath $sf) {
            try { $doublePid = [int](Get-Prop ((Get-Content -LiteralPath $sf -Raw) | ConvertFrom-Json) 'psesPid') } catch { $doublePid = 0 }
        }
    }

    if ($null -ne $Ctx.Proc -and -not $Ctx.Proc.HasExited -and -not [string]::IsNullOrWhiteSpace($Ctx.Pipe)) {
        [void](Invoke-DaemonRequest -PipeName $Ctx.Pipe -Request @{ action = 'shutdown' } -ConnectMs 2000 -ReadMs 5000)
        [void]$Ctx.Proc.WaitForExit(10000)
    }
    if ($null -ne $Ctx.Proc -and -not $Ctx.Proc.HasExited) {
        try { $Ctx.Proc.Kill() } catch { }
        [void]$Ctx.Proc.WaitForExit(5000)
    }
    if ($doublePid -gt 0 -and (Test-LspDoubleProcessAlive -ProcessIdValue $doublePid)) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 5000 -and (Test-LspDoubleProcessAlive -ProcessIdValue $doublePid)) { Start-Sleep -Milliseconds 100 }
        if (Test-LspDoubleProcessAlive -ProcessIdValue $doublePid) {
            # Identity, strictly: the command line must name THIS root's start script -- the full root path and
            # Start-EditorServices.ps1 together (dispatch 000315, review R8). A leaf name alone could match a
            # co-tenant server under a shared root of the same name.
            $cl = ''
            try { $cl = [string](Get-ProcessCommandLine $doublePid) } catch { $cl = '' }
            if ($cl.IndexOf($Ctx.Root, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and $cl -match 'Start-EditorServices\.ps1') {
                try { Stop-Process -Id $doublePid -Force -ErrorAction Stop } catch { }
                $sw.Restart()
                while ($sw.ElapsedMilliseconds -lt 5000 -and (Test-LspDoubleProcessAlive -ProcessIdValue $doublePid)) { Start-Sleep -Milliseconds 100 }
            }
        }
    }
    return [pscustomobject]@{
        DaemonPid  = $daemonPid
        DoublePid  = $doublePid
        DaemonGone = (-not (Test-LspDoubleProcessAlive -ProcessIdValue $daemonPid))
        DoubleGone = (-not (Test-LspDoubleProcessAlive -ProcessIdValue $doublePid))
    }
}

function Stop-LspDoubleRootProcesses {
    # Safety net for a test that may have left processes behind -- a BeforeAll that threw half-way, a scan killed at
    # its cap (dispatch 000315, review R8). Stops ONLY PowerShell hosts whose command line names this context's own
    # TEMPORARY root together with pses-daemon.ps1 or Start-EditorServices.ps1: a unique psls-er3-* directory no
    # co-tenant process can carry. Never call it for a context over a shared provisioned root (New-LspRealRoot).
    # Returns the pids it stopped.
    param([Parameter(Mandatory = $true)] $Ctx)
    $stopped = New-Object System.Collections.ArrayList
    if ($null -eq $Ctx -or [string]::IsNullOrWhiteSpace([string]$Ctx.Root)) { return $stopped.ToArray() }
    # Only a root New-LspDoubleRoot minted (psls-er3-<10 hex>); a shared provisioned root is never matched.
    if ([System.IO.Path]::GetFileName(([string]$Ctx.Root).TrimEnd('\', '/')) -cnotmatch '^psls-er3-[0-9a-f]{10}$') { return $stopped.ToArray() }
    $procs = @()
    try {
        if (Test-OnWindows) {
            $procs = @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'pwsh.exe' OR Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
                    ForEach-Object { [pscustomobject]@{ Id = [int]$_.ProcessId; CommandLine = [string]$_.CommandLine } })
        } else {
            $procs = @(Get-Process -Name 'pwsh', 'powershell' -ErrorAction SilentlyContinue |
                    ForEach-Object { [pscustomobject]@{ Id = $_.Id; CommandLine = [string](Get-ProcessCommandLine $_.Id) } })
        }
    } catch { $procs = @() }
    foreach ($p in $procs) {
        if ($p.Id -eq $PID) { continue }
        $cl = [string]$p.CommandLine
        if ($cl.IndexOf([string]$Ctx.Root, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        if ($cl -notmatch 'pses-daemon\.ps1|Start-EditorServices\.ps1') { continue }
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; [void]$stopped.Add($p.Id) } catch { }
    }
    return $stopped.ToArray()
}

function Remove-LspDoubleRoot {
    # Every Describe's AfterAll ends here, so this is also the safety net: anything still running from this root (a
    # BeforeAll that threw before its own stop, a scan killed at its cap) is stopped before the root is removed.
    param($Ctx)
    if ($null -eq $Ctx -or [string]::IsNullOrWhiteSpace([string]$Ctx.Root)) { return }
    [void](Stop-LspDoubleRootProcesses -Ctx $Ctx)
    Remove-PslsRootWithRetry -Path $Ctx.Root
}
