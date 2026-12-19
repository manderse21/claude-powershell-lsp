#Requires -Version 5.1
<#
    measure-stub-proof.ps1 -- proves measure.ps1's dispatch 000334 changes (ruling T3B-R2) WITHOUT starting a daemon or
    PSES. ASCII only. A maintainer tool, like everything under tools/freeze: the plugin never runs it.

    It builds a scratch plugin tree whose scripts\session-start.ps1, lsp-client.ps1 and session-end.ps1 are STUBS. A
    stub starts no process: it writes its own host, its arguments and every CLAUDE_PLUGIN_OPTION_ps_host spelling it
    received to a record file, writes placeholders under the session's data root with the log names the plugin writes
    (pses-daemon.log, session-start.log, pses-server-<stamp>.json, pses-stderr-<stamp>.log, and pses-server-<stamp>.log
    as a folder holding StartEditorServices-<pid>.log, as PSES v4.6.0 writes it, for the m2 session, and as a plain
    file for the m4b one; the client stub lsp-client.log and stats.jsonl), and the client stub answers an edit NOT
    checked on the edits stub-config.json names for that session and checked on the others. With no daemon there is no
    pipe, so each session first waits out measure.ps1's 60 s ping wait (Start-Session); a run takes a few minutes.

    Then it runs the measure.ps1 beside this folder against that tree, four times, and asserts:
      r1  m2 -HostExe pwsh -PreferredHost powershell, NOT checked on edits 1 and 4: SessionStart ran under pwsh and was
          given -PreferredHost powershell; every hook received exactly one ps_host, powershell; the session ran edits 1
          and 2 to its first checked edit and then 3 more, recording each; edit 4 is late and counted; the result records
          hook_host pwsh, preferred_host powershell, supported true; -KeepLogs kept every log kind.
      r2  m4b, the same configuration, NOT checked on edit 1: the large-file block still runs its 15 edits; logs kept.
      r3  m2 -HostExe pwsh with no -PreferredHost: SessionStart is given -PreferredHost pwsh and every hook ps_host pwsh,
          as an existing call gave it -PreferredHost pwsh before.
      r4  m2 -HostExe powershell -EditsAfterFirstChecked 0: the hooks ran under Windows PowerShell, supported is false,
          and with 0 the block ends at the first checked edit, as before dispatch 000334.
    It exits 0 only when every assertion passes and at least the expected number ran; 1 otherwise.

    RUN IT LIKE THIS (PowerShell 7 is the harness host the freeze uses):
        pwsh -NoLogo -NoProfile -File tools\freeze\selftest\measure-stub-proof.ps1 -Work <an empty scratch folder>
#>

[CmdletBinding()]
param(
    [string] $Measure = '',
    [Parameter(Mandatory = $true)][string] $Work
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Measure)) { $Measure = Join-Path (Split-Path -Parent $PSScriptRoot) 'measure.ps1' }
$Measure = (Resolve-Path -LiteralPath $Measure).ProviderPath
$Work = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Work)
if ((Test-Path -LiteralPath $Work) -and @(Get-ChildItem -LiteralPath $Work -Force).Count -gt 0) { throw ('-Work must be empty or absent: ' + $Work) }
New-Item -ItemType Directory -Path $Work -Force | Out-Null

$Harness = (Get-Process -Id $PID).Path
$Base = Join-Path $Work 'base'
$Root = Join-Path $Base 'root'
$Scripts = Join-Path $Root 'scripts'
$Records = Join-Path $Root 'stub-records'
$Kept = Join-Path $Work 'kept'
$Saved = Join-Path $Work 'results'
$Commit = '0000000000000000000000000000000000000000'
foreach ($d in @($Scripts, (Join-Path $Scripts 'lib'), $Records, (Join-Path $Base 'data\PowerShellEditorServices'), (Join-Path $Base 'data\modules'), $Kept, $Saved)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
}
$Ascii = [System.Text.Encoding]::ASCII

# ------------------------------------------------------------------ the stubs (no stub starts a process)
$common = @'
function Get-StubRecordBase([string] $Hook) {
    $psHost = @()
    foreach ($e in @([System.Environment]::GetEnvironmentVariables().GetEnumerator())) {
        $n = [string]$e.Key
        if ($n.StartsWith('CLAUDE_PLUGIN_OPTION_', [System.StringComparison]::OrdinalIgnoreCase) -and
            (($n.Substring(21) -replace '_', '').ToLowerInvariant() -eq 'pshost')) { $psHost += ($n + '=' + [string]$e.Value) }
    }
    return [ordered]@{
        hook = $Hook
        edition = [string]$PSVersionTable.PSEdition
        process = [System.IO.Path]::GetFileName((Get-Process -Id $PID).Path)
        ps_host_env = @($psHost)
        data_root = [string]$env:CLAUDE_PLUGIN_DATA
    }
}
function Add-StubRecord([string] $Name, $Record) {
    $root = Split-Path -Parent $PSScriptRoot
    [System.IO.File]::AppendAllText((Join-Path (Join-Path $root 'stub-records') $Name), (($Record | ConvertTo-Json -Compress -Depth 5) + "`n"))
}
'@

$sessionStart = @'
param([string] $PreferredHost = '(not given)')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'stub-common.ps1')
$raw = [Console]::In.ReadToEnd()
$sid = ''
try { $sid = [string](($raw | ConvertFrom-Json).session_id) } catch { $sid = '' }
$rec = Get-StubRecordBase 'session-start'
$rec['session_id'] = $sid
$rec['preferred_host_arg'] = $PreferredHost
Add-StubRecord 'session-start.jsonl' $rec
$logs = Join-Path $env:CLAUDE_PLUGIN_DATA 'logs'
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$stamp = (Get-Date).ToString('yyyyMMdd-HHmmss-fff')
foreach ($n in @('pses-daemon.log', 'session-start.log', ('pses-server-' + $stamp + '.json'), ('pses-stderr-' + $stamp + '.log'))) {
    [System.IO.File]::WriteAllText((Join-Path $logs $n), ('placeholder written by the stub SessionStart for ' + $sid + "`n"))
}
# PSES v4.6.0 takes -LogPath as a folder and writes StartEditorServices-<pid>.log inside it; the m2 stub session writes
# that shape, the m4b one a plain file of the same name, so both are shown kept.
$pses = Join-Path $logs ('pses-server-' + $stamp + '.log')
if ($sid -like 'm2-*') {
    New-Item -ItemType Directory -Path $pses -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $pses 'StartEditorServices-0.log'), ('placeholder written by the stub SessionStart for ' + $sid + "`n"))
} else {
    [System.IO.File]::WriteAllText($pses, ('placeholder written by the stub SessionStart for ' + $sid + "`n"))
}
exit 0
'@

$client = @'
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'stub-common.ps1')
$o = [Console]::In.ReadToEnd() | ConvertFrom-Json
$sid = [string]$o.session_id
$data = [string]$env:CLAUDE_PLUGIN_DATA
$counter = Join-Path $data 'stub-edit-count.txt'
$k = 1
if (Test-Path -LiteralPath $counter) { $k = [int]([System.IO.File]::ReadAllText($counter).Trim()) + 1 }
[System.IO.File]::WriteAllText($counter, [string]$k)
$cfg = [System.IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'stub-config.json')) | ConvertFrom-Json
$listed = @()
$p = $cfg.notChecked.PSObject.Properties[$sid]
if ($null -ne $p) { $listed = @($p.Value | ForEach-Object { [int]$_ }) }
$notChecked = ($listed -contains $k)
$rec = Get-StubRecordBase 'lsp-client'
$rec['session_id'] = $sid
$rec['edit'] = $k
$rec['answered_not_checked'] = $notChecked
Add-StubRecord 'lsp-client.jsonl' $rec
$logs = Join-Path $data 'logs'
New-Item -ItemType Directory -Path $logs -Force | Out-Null
[System.IO.File]::AppendAllText((Join-Path $logs 'lsp-client.log'), ('stub edit ' + $k + ' of ' + $sid + "`n"))
if ($notChecked) {
    Write-Output ('powershell-lsp stub: this edit was NOT checked (edit ' + $k + ')')
} else {
    $stat = [ordered]@{ totalMs = 100; analysisMs = 50; connectMs = 1; codeActionMs = 0; taken = 'stub' }
    [System.IO.File]::AppendAllText((Join-Path $logs 'stats.jsonl'), (($stat | ConvertTo-Json -Compress) + "`n"))
}
exit 0
'@

$sessionEnd = @'
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'stub-common.ps1')
$raw = [Console]::In.ReadToEnd()
$rec = Get-StubRecordBase 'session-end'
$rec['stdin'] = $raw
Add-StubRecord 'session-end.jsonl' $rec
exit 0
'@

[System.IO.File]::WriteAllText((Join-Path $Scripts 'stub-common.ps1'), $common, $Ascii)
[System.IO.File]::WriteAllText((Join-Path $Scripts 'session-start.ps1'), $sessionStart, $Ascii)
[System.IO.File]::WriteAllText((Join-Path $Scripts 'lsp-client.ps1'), $client, $Ascii)
[System.IO.File]::WriteAllText((Join-Path $Scripts 'session-end.ps1'), $sessionEnd, $Ascii)
# measure.ps1 hashes the daemon file into its head stamp and copies lib\lsp-common.ps1 as the large fixture.
[System.IO.File]::WriteAllText((Join-Path $Scripts 'pses-daemon.ps1'), "# stub: no daemon is started by this proof`n", $Ascii)
[System.IO.File]::WriteAllText((Join-Path $Scripts 'lib\lsp-common.ps1'), ("# stub large-file fixture`n" + ('$x = 1' + "`n") * 200), $Ascii)
$config = [ordered]@{ notChecked = [ordered]@{ 'm2-r1-1' = @(1, 4); 'm4b-r2-1' = @(1); 'm2-r3-1' = @(1); 'm2-r4-1' = @(1) } }
[System.IO.File]::WriteAllText((Join-Path $Root 'stub-config.json'), ($config | ConvertTo-Json -Depth 5), $Ascii)

# ------------------------------------------------------------------ the runs
function Invoke-MeasureRun([string] $Tag, [string] $Block, [string[]] $Extra) {
    $logFile = Join-Path $Saved ($Tag + '-measure-output.txt')
    $argv = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Measure, '-Block', $Block, '-Base', $Base, '-N', '1',
              '-Commit', $Commit, '-Tree', 't3b-stub', '-RunTag', $Tag) + $Extra
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $ErrorActionPreference = 'Continue'
    $outText = & $Harness @argv 2>&1 | ForEach-Object { [string]$_ }
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $sw.Stop()
    [System.IO.File]::WriteAllText($logFile, ((@($outText) -join "`n") + "`n"), $Ascii)
    $src = Join-Path (Join-Path $Base 'out') ($Block + '.json')
    $dst = Join-Path $Saved ($Tag + '-' + $Block + '.json')
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $dst -Force; Remove-Item -LiteralPath $src -Force }
    Write-Host ('run ' + $Tag + ' (' + $Block + ' ' + ($Extra -join ' ') + '): exit ' + $rc + ' in ' + [math]::Round($sw.Elapsed.TotalSeconds, 1) + ' s')
    return $rc
}

$rcs = [ordered]@{}
$rcs['r1'] = Invoke-MeasureRun 'r1' 'm2' @('-HostExe', 'pwsh', '-PreferredHost', 'powershell', '-KeepLogs', (Join-Path $Kept 'r1'))
$rcs['r2'] = Invoke-MeasureRun 'r2' 'm4b' @('-HostExe', 'pwsh', '-PreferredHost', 'powershell', '-KeepLogs', (Join-Path $Kept 'r2'))
$rcs['r3'] = Invoke-MeasureRun 'r3' 'm2' @('-HostExe', 'pwsh')
$rcs['r4'] = Invoke-MeasureRun 'r4' 'm2' @('-HostExe', 'powershell', '-EditsAfterFirstChecked', '0')

# ------------------------------------------------------------------ assertions
$script:Pass = 0; $script:Fail = 0
function Assert-That([string] $What, [bool] $Ok, [string] $Seen) {
    if ($Ok) { $script:Pass++; Write-Host ('PASS ' + $What + ' -- ' + $Seen) }
    else { $script:Fail++; Write-Host ('FAIL ' + $What + ' -- ' + $Seen) }
}
function Read-Records([string] $Name) {
    $p = Join-Path $Records $Name
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    $out = @()
    foreach ($l in @([System.IO.File]::ReadAllLines($p))) { if ($l.Trim() -ne '') { $out += ($l | ConvertFrom-Json) } }
    return $out
}
function Read-Result([string] $Tag, [string] $Block) {
    $p = Join-Path $Saved ($Tag + '-' + $Block + '.json')
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    return ([System.IO.File]::ReadAllText($p) | ConvertFrom-Json)
}
function Get-Checks($Session) { return @(@($Session.editDetail) | ForEach-Object { [bool]$_.checked }) }

foreach ($t in $rcs.Keys) { Assert-That ('measure.ps1 run ' + $t + ' exits 0') ($rcs[$t] -eq 0) ('exit ' + $rcs[$t]) }

$ss = @(Read-Records 'session-start.jsonl')
$cl = @(Read-Records 'lsp-client.jsonl')
$se = @(Read-Records 'session-end.jsonl')
Assert-That 'one SessionStart record per run' ($ss.Count -eq 4) ('' + $ss.Count + ' records')
Assert-That 'one SessionEnd record per run' ($se.Count -eq 4) ('' + $se.Count + ' records')

foreach ($t in @('r1', 'r2')) {
    $blk = 'm2'; if ($t -eq 'r2') { $blk = 'm4b' }
    $sid = $blk + '-' + $t + '-1'
    $r = @($ss | Where-Object { $_.session_id -eq $sid })
    Assert-That ($t + ': the stub SessionStart ran under pwsh') ($r.Count -eq 1 -and $r[0].edition -eq 'Core' -and $r[0].process -ieq 'pwsh.exe') ($(if ($r.Count) { $r[0].edition + ' ' + $r[0].process } else { 'no record' }))
    Assert-That ($t + ': SessionStart was given -PreferredHost powershell') ($r.Count -eq 1 -and $r[0].preferred_host_arg -ceq 'powershell') ($(if ($r.Count) { $r[0].preferred_host_arg } else { 'no record' }))
    $hooks = @($ss | Where-Object { $_.session_id -eq $sid }) + @($cl | Where-Object { $_.session_id -eq $sid })
    $env1 = @($hooks | Where-Object { @($_.ps_host_env).Count -eq 1 -and @($_.ps_host_env)[0] -match '=powershell$' })
    Assert-That ($t + ': every hook received exactly one ps_host, powershell') ($hooks.Count -gt 1 -and $env1.Count -eq $hooks.Count) ('' + $env1.Count + ' of ' + $hooks.Count + ' hooks')
    $c = @($cl | Where-Object { $_.session_id -eq $sid })
    $core = @($c | Where-Object { $_.edition -eq 'Core' -and $_.process -ieq 'pwsh.exe' })
    Assert-That ($t + ': every edit hook ran under pwsh') ($c.Count -gt 0 -and $core.Count -eq $c.Count) ('' + $core.Count + ' of ' + $c.Count)
    $dir = Join-Path (Join-Path $Kept $t) $sid
    $names = @()
    if (Test-Path -LiteralPath $dir) { $names = @(Get-ChildItem -LiteralPath $dir | ForEach-Object { $_.Name }) }
    foreach ($kind in @('pses-daemon.log', 'lsp-client.log', 'stats.jsonl', 'session-start.log', 'pses-server-*.log', 'pses-server-*.json', 'pses-stderr-*.log')) {
        $hit = @($names | Where-Object { $_ -like $kind })
        Assert-That ($t + ': -KeepLogs kept ' + $kind) ($hit.Count -eq 1) ($(if ($hit.Count) { $hit -join ', ' } else { 'none in ' + $dir }))
    }
    # PSES's log: a folder with its file inside for the m2 stub (PSES v4.6.0's shape), a plain file for the m4b stub.
    $pl = @()
    if (Test-Path -LiteralPath $dir) { $pl = @(Get-ChildItem -LiteralPath $dir | Where-Object { $_.Name -like 'pses-server-*.log' }) }
    if ($blk -eq 'm2') {
        $inner = @()
        if ($pl.Count -eq 1 -and $pl[0].PSIsContainer) { $inner = @(Get-ChildItem -LiteralPath $pl[0].FullName -File | ForEach-Object { $_.Name }) }
        Assert-That ($t + ': PSES''s log folder is kept whole') ($pl.Count -eq 1 -and $pl[0].PSIsContainer -and ($inner -join ',') -ceq 'StartEditorServices-0.log') ($inner -join ',')
    } else {
        Assert-That ($t + ': PSES''s log kept as a file when it is one') ($pl.Count -eq 1 -and -not $pl[0].PSIsContainer) ('' + $pl.Count + ' item(s)')
    }
}

$r1 = Read-Result 'r1' 'm2'
if ($null -ne $r1) {
    Assert-That 'r1: the m2 result records hook_host pwsh, preferred_host powershell, supported true' ($r1.hook_host -ceq 'pwsh' -and $r1.preferred_host -ceq 'powershell' -and $r1.supported -eq $true) ('' + $r1.hook_host + ', ' + $r1.preferred_host + ', ' + $r1.supported)
    Assert-That 'r1: the m2 result records edits_after_first_checked 3' ($r1.edits_after_first_checked -eq 3) ('' + $r1.edits_after_first_checked)
    $s1 = @($r1.sessions)[0]
    $checks = @(Get-Checks $s1)
    Assert-That 'r1: the session ran 2 edits to its first checked edit and 3 after it, each recorded' ($checks.Count -eq 5 -and $s1.edits -eq 2 -and $s1.editsAfterFirstChecked -eq 3) ('editDetail ' + $checks.Count + ', edits ' + $s1.edits + ', after ' + $s1.editsAfterFirstChecked)
    Assert-That 'r1: per edit NOT checked, checked, checked, NOT checked, checked' (($checks -join ',') -ceq 'False,True,True,False,True') ($checks -join ',')
    Assert-That 'r1: the NOT-checked edit after readiness is late, and counted in unchecked' ($s1.late -eq 1 -and $s1.unchecked -eq 2) ('late ' + $s1.late + ', unchecked ' + $s1.unchecked)
    $clientEdits = @($cl | Where-Object { $_.session_id -eq 'm2-r1-1' })
    Assert-That 'r1: the client stub answered 5 edits, edits 1 and 4 NOT checked' ($clientEdits.Count -eq 5 -and (@($clientEdits | Where-Object { $_.answered_not_checked } | ForEach-Object { $_.edit }) -join ',') -eq '1,4') ('' + $clientEdits.Count + ' edits')
} else { Assert-That 'r1: an m2 result was written' $false 'none' }

$r2 = Read-Result 'r2' 'm4b'
if ($null -ne $r2) {
    $p2 = @($r2.per_session)[0]
    Assert-That 'r2: the m4b result records hook_host pwsh, preferred_host powershell, supported true' ($r2.hook_host -ceq 'pwsh' -and $r2.preferred_host -ceq 'powershell' -and $r2.supported -eq $true) ('' + $r2.hook_host + ', ' + $r2.preferred_host + ', ' + $r2.supported)
    Assert-That 'r2: the large-file block still runs its 15 edits' (@($p2.editDetail).Count -eq 15 -and $p2.attempts -eq 15 -and $p2.unchecked -eq 1) ('editDetail ' + @($p2.editDetail).Count + ', attempts ' + $p2.attempts + ', unchecked ' + $p2.unchecked)
} else { Assert-That 'r2: an m4b result was written' $false 'none' }

$r3 = Read-Result 'r3' 'm2'
$s3 = @($ss | Where-Object { $_.session_id -eq 'm2-r3-1' })
Assert-That 'r3: with no -PreferredHost, SessionStart is given -PreferredHost pwsh (the hooks'' host, as before)' ($s3.Count -eq 1 -and $s3[0].preferred_host_arg -ceq 'pwsh') ($(if ($s3.Count) { $s3[0].preferred_host_arg } else { 'no record' }))
$h3 = @($ss | Where-Object { $_.session_id -eq 'm2-r3-1' }) + @($cl | Where-Object { $_.session_id -eq 'm2-r3-1' })
Assert-That 'r3: every hook received exactly one ps_host, pwsh' ($h3.Count -gt 1 -and @($h3 | Where-Object { @($_.ps_host_env).Count -eq 1 -and @($_.ps_host_env)[0] -match '=pwsh$' }).Count -eq $h3.Count) ('' + $h3.Count + ' hooks')
if ($null -ne $r3) {
    Assert-That 'r3: the result records preferred_host pwsh and supported true' ($r3.preferred_host -ceq 'pwsh' -and $r3.supported -eq $true) ('' + $r3.preferred_host + ', ' + $r3.supported)
    $c3 = @(Get-Checks (@($r3.sessions)[0]))
    Assert-That 'r3: the default continues 3 edits past the first checked edit' ($c3.Count -eq 5) ('editDetail ' + $c3.Count)
} else { Assert-That 'r3: an m2 result was written' $false 'none' }

$r4 = Read-Result 'r4' 'm2'
$s4 = @($ss | Where-Object { $_.session_id -eq 'm2-r4-1' })
Assert-That 'r4: -HostExe powershell runs the hooks under Windows PowerShell' ($s4.Count -eq 1 -and $s4[0].edition -eq 'Desktop' -and $s4[0].process -ieq 'powershell.exe') ($(if ($s4.Count) { $s4[0].edition + ' ' + $s4[0].process } else { 'no record' }))
if ($null -ne $r4) {
    Assert-That 'r4: the result records hook_host powershell, preferred_host powershell, supported false' ($r4.hook_host -ceq 'powershell' -and $r4.preferred_host -ceq 'powershell' -and $r4.supported -eq $false) ('' + $r4.hook_host + ', ' + $r4.preferred_host + ', ' + $r4.supported)
    $c4 = @(Get-Checks (@($r4.sessions)[0]))
    Assert-That 'r4: -EditsAfterFirstChecked 0 ends the session at its first checked edit' (($c4 -join ',') -ceq 'False,True' -and @($r4.sessions)[0].late -eq 0) ($c4 -join ',')
} else { Assert-That 'r4: an m2 result was written' $false 'none' }

# No process is left whose command line names the scratch tree (the stubs start none; measure.ps1 sweeps its own).
$left = 0
try {
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction Stop)) {
        if ($p.ProcessId -ne $PID -and $p.CommandLine -and $p.CommandLine.IndexOf($Base, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $left++ }
    }
} catch { $left = -1 }
Assert-That 'no process is left under the scratch tree' ($left -eq 0) ('' + $left)

$expected = 46
Write-Host ('stub proof: ' + $script:Pass + ' passed, ' + $script:Fail + ' failed (at least ' + $expected + ' expected)')
if ($script:Fail -eq 0 -and $script:Pass -ge $expected) { exit 0 }
exit 1
