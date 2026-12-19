#Requires -Version 5.1
<#
    t3-quiet-rerun.ps1 -- the QUIET-HOST re-measurement of SLO T3, at release
    identity C = 6ab2d24. Dispatch 000273. ASCII only.

    WHY THIS SCRIPT EXISTS. The v1.33.0 freeze measured T3 on a saturated host
    (84-95% CPU, 619-677 processes, several co-tenant agent sessions live) and
    recorded 6 of 15 sessions returning TWO "NOT checked" edits where the target
    allows one. That reading was recorded as measured and NOT re-run until green,
    per the charter. It left T3 neither passed nor failed but PENDING a compliant
    measurement. This script is that measurement.

    WHAT IT REFUSES TO DO. It will not produce a second non-compliant reading by
    accident. A quiescence PRE-FLIGHT runs first and ABORTS if the host is not at
    least as quiet as the run that ratified the bar; load is then sampled
    CONTINUOUSLY, not just at block boundaries, so the record proves quietness
    across the whole run rather than at its edges. If the host goes loud mid-run
    the result is still written, but flagged non-compliant -- an honest reading
    that says so beats a clean-looking number.

    WHAT IT MEASURES. T3 is a per-session property, so only the two blocks that
    produce per-session "NOT checked" counts are re-run:
      m2  -- cold start, 10 sessions, small fixture
      m4b -- large-file convergence, 5 sessions, the p100 runtime file
    That is the same 15 sessions the ratified standing was judged on. m1 and m35
    are deliberately NOT re-run: neither produces a per-session unchecked count,
    so neither can move T3.

    RUN IT LIKE THIS, with every Claude Code session closed:

        pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File <this file>

    Expect roughly 20-30 minutes. Leave the machine alone while it runs.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $Worktree,
    [Parameter(Mandatory = $true)][string] $Commit,
    [Parameter(Mandatory = $true)][string] $Version,
    [Parameter(Mandatory = $true)][string] $Tree,
    [Parameter(Mandatory = $true)][string] $RunTag,
    [string] $Base     = 'C:\Users\mande\AppData\Local\Temp\psl-t3',
    [string] $LiveData = 'C:\Users\mande\.claude\plugins\data\powershell-lsp-claude-powershell-lsp',

    # The quiescence bar. NOT invented: the v1.32.0 run that RATIFIED T1-T6 measured
    # 13-32% CPU median with ~385 processes at its block boundaries. Requiring <= 35%
    # is "at least as quiet as the run the bar was ratified on".
    [int] $MaxCpuMedian = 35,
    [int] $MaxAgentProcs = 0,
    [int] $PreflightSeconds = 30,

    # Escape hatch. Use only deliberately; it is recorded in the result either way.
    [switch] $IgnoreQuiescenceGate,

    # T3B (dispatch 000334, ruling T3B-R2, for ruling R12 of 2026-09-05 (R-F)): the host configuration. -HostExe is the
    # host every hook runs under; -PreferredHost (default: -HostExe) is the ps_host SessionStart prefers for the daemon
    # and PSES. The supported configurations run the hooks under pwsh (docs/platform-support.md): ps_host = pwsh is
    # -HostExe pwsh, ps_host = powershell is -HostExe pwsh -PreferredHost powershell. The quiet-host bar is the same
    # for every configuration.
    [ValidateSet('pwsh', 'powershell')][string] $HostExe = 'pwsh',
    [ValidateSet('', 'pwsh', 'powershell')][string] $PreferredHost = '',

    # T3B: where this sample's result files and kept logs go (default: <bundle>\results, as before). A judged T3 is
    # three samples per configuration (t3-judge.ps1), and each sample needs a folder of its own: the file names are
    # fixed, so a second sample written to the same folder replaces the first.
    [string] $ResultsDir = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Harness = Split-Path -Parent $MyInvocation.MyCommand.Path
$Bundle  = Split-Path -Parent $Harness
$Results = Join-Path $Bundle 'results'
if (-not [string]::IsNullOrWhiteSpace($ResultsDir)) { $Results = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultsDir) }  # T3B
$Out     = Join-Path $Base 'out'
$SampleFile = Join-Path $Base 'load-samples.txt'
$LogFile = Join-Path $Results 't3-quiet-rerun.log'
# T3B: the configuration, and the logs every session keeps (daemon, client, stats, SessionStart and PSES's own).
$HostExe = $HostExe.ToLowerInvariant()
if ([string]::IsNullOrEmpty($PreferredHost)) { $PreferredHost = $HostExe } else { $PreferredHost = $PreferredHost.ToLowerInvariant() }
$Supported = ($HostExe -ceq 'pwsh')
$KeepLogsDir = Join-Path $Results 't3-session-logs'
$LedgerName = 't3-samples-taken.txt'  # T3B: with -ResultsDir, in the folder above this sample's
New-Item -ItemType Directory -Path $Results -Force | Out-Null  # T3B: so the run log is written from its first line

function Write-Both([string] $m) {
    Write-Host $m
    try { Add-Content -LiteralPath $LogFile -Value $m -Encoding ASCII } catch { }
}

function Get-CpuNow {
    try {
        return [double](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor `
            -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime
    } catch { return $null }
}

function Get-AgentProcs {
    # Co-tenant agent sessions are what made the freeze reading non-compliant.
    $names = @('claude', 'node')
    $n = 0
    foreach ($nm in $names) {
        $n += @(Get-Process -Name $nm -ErrorAction SilentlyContinue).Count
    }
    return $n
}

function Get-Median([double[]] $v) {
    $s = @($v | Sort-Object); $n = $s.Count
    if ($n -eq 0) { return $null }
    if ($n % 2 -eq 1) { return [double]$s[[int][math]::Floor($n / 2)] }
    return (([double]$s[$n / 2 - 1] + [double]$s[$n / 2]) / 2.0)
}

# ------------------------------------------------------------------ preconditions
New-Item -ItemType Directory -Path $Base -Force | Out-Null
New-Item -ItemType Directory -Path $Out -Force | Out-Null
if (Test-Path -LiteralPath $LogFile) { Remove-Item -LiteralPath $LogFile -Force }

Write-Both ''
Write-Both '=================================================================='
Write-Both (' T3 QUIET-HOST RE-RUN -- powershell-lsp v' + $Version + ' at C = ' + $Commit.Substring(0, 7))
Write-Both '=================================================================='
Write-Both ("started: " + (Get-Date).ToString('o'))
# T3B: the configuration this sample measures, and where its results and logs go.
$cfgLabel = 'ps_host = ' + $PreferredHost + ', hooks under ' + $HostExe
if (-not $Supported) { $cfgLabel += ' -- not a supported configuration (t3-judge.ps1 reads it NOT-JUDGED)' }
Write-Both ('configuration: ' + $cfgLabel)
Write-Both ('results      : ' + $Results)

foreach ($p in @(
    @{ path = $Worktree; what = 'the freeze worktree' },
    @{ path = (Join-Path $Harness 'stage-c.ps1'); what = 'stage-c.ps1' },
    @{ path = (Join-Path $Harness 'prove-equals-c.ps1'); what = 'prove-equals-c.ps1' },
    @{ path = (Join-Path $Harness 'measure.ps1'); what = 'measure.ps1' },
    @{ path = $LiveData; what = 'the live PSES/PSSA bundle root' }
)) {
    if (-not (Test-Path -LiteralPath $p.path)) {
        Write-Both ('ABORT: cannot find ' + $p.what + ' at ' + $p.path)
        Write-Both '       Re-create the worktree with:'
        Write-Both ('       git -C C:\Users\mande\projects\work\nortam\claude-powershell-lsp worktree add --no-track -b t3-rerun worktrees\s000273-freeze ' + $Commit)
        throw ('missing prerequisite: ' + $p.what)
    }
}

# THE WORKTREE IS NOT AT C, AND MUST NOT BE. This bundle -- including this script --
# is committed ON TOP of C, so HEAD is the evidence branch tip. Requiring HEAD == C
# would be the same over-strict identity mistake that a tip-equality assertion made
# earlier in this dispatch. What the run actually needs is:
#   (1) C RESOLVES in this repo, because staging is `git archive C`;
#   (2) C is an ANCESTOR of HEAD, so this worktree descends from the release commit;
#   (3) the working tree's .gitignore matches C's -- prove-equals-c.ps1 asserts that
#       itself and throws if not, so it is not re-checked here.
# The bytes actually measured are proven equal to C by the equality proof, which is
# where that claim belongs -- not in a guess about which commit is checked out.
$head = (& git -C $Worktree rev-parse HEAD).Trim()
$ctype = (& git -C $Worktree cat-file -t $Commit 2>$null)
if ($LASTEXITCODE -ne 0 -or ([string]$ctype).Trim() -cne 'commit') {
    Write-Both ('ABORT: C (' + $Commit + ') does not resolve to a commit in ' + $Worktree)
    Write-Both '       Fetch it first:  git -C <repo> fetch origin'
    throw 'C does not resolve'
}
# T3B (dispatch 000334): C is recorded by its full SHA however -Commit gave it -- in every result file and in the
# ledger -- because t3-judge.ps1 matches samples and ledger lines by the commit as written and refuses any other spelling.
$cOut = @(& git -C $Worktree rev-parse --verify --quiet ($Commit + '^{commit}'))
$cFull = ''
if ($LASTEXITCODE -eq 0 -and $cOut.Count -eq 1) { $cFull = ([string]$cOut[0]).Trim().ToLowerInvariant() }
if ($cFull -cnotmatch '^[0-9a-f]{40}$') {
    Write-Both ('ABORT: C (' + $Commit + ') does not resolve to a full commit SHA in ' + $Worktree)
    throw 'C does not resolve to a full SHA'
}
if ($cFull -cne $Commit) { Write-Both ('C                : given as ' + $Commit + ', recorded as ' + $cFull) }
$Commit = $cFull
& git -C $Worktree merge-base --is-ancestor $Commit $head
if ($LASTEXITCODE -ne 0) {
    Write-Both ('ABORT: C (' + $Commit + ') is not an ancestor of this worktree HEAD (' + $head + ')')
    Write-Both '       This worktree does not descend from the release commit.'
    throw 'worktree does not descend from C'
}
Write-Both ('worktree HEAD    : ' + $head + '  (the evidence branch tip -- expected)')
Write-Both ('C is an ancestor : yes  -- staging will `git archive ' + $Commit.Substring(0, 12) + '`')

foreach ($exe in @('pwsh', 'git', $HostExe, $PreferredHost)) {  # T3B: + the configuration's hosts
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { throw ('required on PATH: ' + $exe) }
}

# ------------------------------------------------------------------ quiescence pre-flight
Write-Both ''
Write-Both ('--- quiescence pre-flight (' + $PreflightSeconds + 's) ---')
Write-Both ('    bar: CPU median <= ' + $MaxCpuMedian + '%, agent/node processes <= ' + $MaxAgentProcs)
Write-Both '    basis: the v1.32.0 run that RATIFIED T1-T6 measured 13-32% CPU with ~385 processes.'
Write-Both ''

$pf = @()
$pfProcs = @()
for ($i = 0; $i -lt $PreflightSeconds; $i++) {
    $c = Get-CpuNow
    if ($null -ne $c) { $pf += $c }
    $pfProcs += (Get-AgentProcs)
    if ($i % 5 -eq 0) {
        Write-Host ("    t+" + $i + "s  cpu=" + $c + "%  agent/node procs=" + $pfProcs[-1]) -NoNewline
        Write-Host "`r" -NoNewline
    }
    Start-Sleep -Seconds 1
}
Write-Host ''

$pfCpu = Get-Median $pf
$pfAgents = ($pfProcs | Measure-Object -Maximum).Maximum
$pfTotal = @(Get-Process).Count
Write-Both ('    CPU median            : ' + $pfCpu + '%')
Write-Both ('    CPU max               : ' + ($pf | Measure-Object -Maximum).Maximum + '%')
Write-Both ('    agent/node procs (max): ' + $pfAgents)
Write-Both ('    total processes       : ' + $pfTotal)

$quietOk = ($pfCpu -le $MaxCpuMedian -and $pfAgents -le $MaxAgentProcs)
if (-not $quietOk) {
    Write-Both ''
    Write-Both '    QUIESCENCE GATE: NOT MET.'
    if ($pfAgents -gt $MaxAgentProcs) {
        Write-Both ('      -> ' + $pfAgents + ' claude/node process(es) still running. Close every Claude Code')
        Write-Both '         session (and any editor running one) and re-run this script.'
    }
    if ($pfCpu -gt $MaxCpuMedian) {
        Write-Both ('      -> CPU median ' + $pfCpu + '% exceeds ' + $MaxCpuMedian + '%. Something is busy; let it settle.')
        Write-Both '         Top CPU consumers right now:'
        Get-Process | Sort-Object CPU -Descending | Select-Object -First 6 |
            ForEach-Object { Write-Both ('           ' + ('{0,-24}' -f $_.Name) + 'pid=' + $_.Id) }
    }
    if (-not $IgnoreQuiescenceGate) {
        Write-Both ''
        Write-Both '    ABORTING rather than producing a second non-compliant reading.'
        Write-Both '    (Deliberate override: re-run with -IgnoreQuiescenceGate.)'
        throw 'quiescence gate not met'
    }
    Write-Both '    -IgnoreQuiescenceGate set: continuing, and the result will be flagged NON-COMPLIANT.'
} else {
    Write-Both '    QUIESCENCE GATE: MET.'
}

# ------------------------------------------------------------------ background load sampler
# Sampling ONLY at block boundaries is what let the freeze run look quieter than it
# was between them. This samples throughout and the aggregate goes in the record.
if (Test-Path -LiteralPath $SampleFile) { Remove-Item -LiteralPath $SampleFile -Force }
$samplerScript = @'
param([string] $OutFile)
while ($true) {
    try {
        $c = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime
        $a = @(Get-Process -Name claude -ErrorAction SilentlyContinue).Count + @(Get-Process -Name node -ErrorAction SilentlyContinue).Count
        $t = @(Get-Process).Count
        Add-Content -LiteralPath $OutFile -Value ("{0},{1},{2},{3}" -f (Get-Date).ToString('o'), $c, $a, $t) -Encoding ASCII
    } catch { }
    Start-Sleep -Seconds 5
}
'@
$samplerPath = Join-Path $Base 'sampler.ps1'
Set-Content -LiteralPath $samplerPath -Value $samplerScript -Encoding ASCII
$sampler = Start-Process -FilePath 'pwsh' `
    -ArgumentList @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $samplerPath, '-OutFile', $SampleFile) `
    -PassThru -WindowStyle Hidden
Write-Both ('load sampler started (pid ' + $sampler.Id + '), sampling every 5s for the whole run')

$blocks = @()
$equality = @()
$failure = $null

try {
    # -------------------------------------------------------------- stage C
    Write-Both ''
    Write-Both '--- staging C into an isolated scratch plugin cache ---'
    & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Harness 'stage-c.ps1') `
        -Commit $Commit -Repo $Worktree -Base $Base -LiveData $LiveData 2>&1 |
        ForEach-Object { Write-Both ('    ' + $_) }
    if ($LASTEXITCODE -ne 0) { throw ('staging failed: exit ' + $LASTEXITCODE) }

    function Invoke-Equality([string] $label, [string] $tag) {
        $json = Join-Path $Out ('equality-' + $tag + '.json')
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Harness 'prove-equals-c.ps1') `
            -Commit $Commit -Repo $Worktree -Root (Join-Path $Base 'root') -Data (Join-Path $Base 'data') `
            -Label $label -JsonOut $json 2>&1 | ForEach-Object { Write-Both ('    ' + $_) }
        if ($LASTEXITCODE -ne 0) { throw ('EQUALITY PROOF FAILED at ' + $label) }
        return (Get-Content -LiteralPath $json -Raw | ConvertFrom-Json)
    }

    Write-Both ''
    Write-Both '--- equality proof: the measured build IS C (before) ---'
    $equality += (Invoke-Equality 'before-t3' 'before-t3')

    # -------------------------------------------------------------- the two T3 blocks
    foreach ($b in @(
        @{ name = 'm2';  label = 'M2 cold start -- 10 sessions, small fixture'; minutes = '4-6' },
        @{ name = 'm4b'; label = 'M4b large-file convergence -- 5 sessions, p100 file'; minutes = '10-15' }
    )) {
        Write-Both ''
        Write-Both ('=========== BLOCK ' + $b.name + ' : ' + $b.label + ' (~' + $b.minutes + ' min) ===========')
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        # T3B: the configuration, and every session's logs kept under this sample's results.
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Harness 'measure.ps1') `
            -Block $b.name -Base $Base -Commit $Commit -Tree $Tree -RunTag $RunTag `
            -HostExe $HostExe -PreferredHost $PreferredHost -KeepLogs $KeepLogsDir 2>&1 | ForEach-Object { Write-Both ('    ' + $_) }
        $rc = $LASTEXITCODE
        $sw.Stop()
        Write-Both ('    block ' + $b.name + ' exit=' + $rc + ' elapsed=' + [math]::Round($sw.Elapsed.TotalSeconds, 1) + 's')
        if ($rc -ne 0) { throw ('block ' + $b.name + ' FAILED with exit ' + $rc) }
        $blocks += (Get-Content -LiteralPath (Join-Path $Out ($b.name + '.json')) -Raw | ConvertFrom-Json)
    }

    Write-Both ''
    Write-Both '--- equality proof: the measured build WAS STILL C (after) ---'
    $equality += (Invoke-Equality 'after-t3' 'after-t3')
}
catch {
    $failure = $_.Exception.Message
    Write-Both ''
    Write-Both ('RUN FAILED: ' + $failure)
}
finally {
    try { Stop-Process -Id $sampler.Id -Force -ErrorAction SilentlyContinue } catch { }
    # Scoped sweep: every kill is filtered on this run's private base path, a string
    # a co-tenant daemon structurally cannot carry.
    # T3B: powershell.exe too -- with ps_host = powershell the daemon and PSES run under it.
    try {
        Get-CimInstance Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction Stop | ForEach-Object {
            if ($_.CommandLine -and $_.CommandLine.Contains('psl-t3')) {
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}

# ------------------------------------------------------------------ load aggregate
$cpu = @(); $agents = @(); $procs = @(); $stamps = @()
if (Test-Path -LiteralPath $SampleFile) {
    foreach ($line in (Get-Content -LiteralPath $SampleFile)) {
        $p = $line -split ','
        if ($p.Count -ge 4) { $cpu += [double]$p[1]; $agents += [int]$p[2]; $procs += [int]$p[3]; $stamps += $p[0] }  # T3B: + the time
    }
}
# T3B: the sampler's first and last sample, as t3-render-result.ps1 records them, so t3-judge.ps1 can require that the
# record spans the sessions it is the quiet-host record of; and the largest gap between two samples, so a sampler that
# stalled shows: the record is continuous only if no gap is much longer than the 5 s it samples at.
$runWindow = $null; $maxGap = $null
if ($stamps.Count) {
    $runWindow = [ordered]@{ first_sample = $stamps[0]; last_sample = $stamps[-1]
                             span_minutes = [math]::Round(([datetime]$stamps[-1] - [datetime]$stamps[0]).TotalMinutes, 1) }
}
if ($stamps.Count -ge 2) {
    $gapMax = 0.0; $prevStamp = [datetime]$stamps[0]
    for ($gi = 1; $gi -lt $stamps.Count; $gi++) {
        $thisStamp = [datetime]$stamps[$gi]
        $gap = ($thisStamp - $prevStamp).TotalSeconds
        if ($gap -gt $gapMax) { $gapMax = $gap }
        $prevStamp = $thisStamp
    }
    $maxGap = [math]::Round($gapMax, 1)
}
$cpuMedian = Get-Median $cpu
$cpuMax = $null; $agentMax = $null; $procMax = $null; $cpuP95 = $null; $overBar = $null; $procMin = $null
if ($cpu.Count) {
    $cpuMax = ($cpu | Measure-Object -Maximum).Maximum
    # Nearest-rank, never interpolated -- the same rule the rest of the harness uses.
    $sorted = @($cpu | Sort-Object)
    $cpuP95 = [double]$sorted[[int][math]::Ceiling(0.95 * $sorted.Count) - 1]
    # Excursions are REPORTED, not hidden behind the median. A quiet host still spikes
    # while the thing being measured does its work -- the daemon and PSES ARE the load.
    $overBar = @($cpu | Where-Object { $_ -gt $MaxCpuMedian }).Count
}
if ($agents.Count) { $agentMax = ($agents | Measure-Object -Maximum).Maximum }
if ($procs.Count) { $procMax = ($procs | Measure-Object -Maximum).Maximum; $procMin = ($procs | Measure-Object -Minimum).Minimum }

# COMPLIANT means quiet at pre-flight AND quiet THROUGHOUT, not merely at the edges.
$compliant = ($quietOk -and $cpu.Count -gt 0 -and $cpuMedian -le $MaxCpuMedian -and $agentMax -le $MaxAgentProcs)

# ------------------------------------------------------------------ the T3 verdict
# THE SAME FIELD NAME MEANS TWO DIFFERENT THINGS IN THE TWO BLOCKS, and keying on the
# name alone crashed post-processing on the first compliant run (2026-08-22):
#
#   m2.json  -> sessions    = Object[]  (the per-session records)
#   m4b.json -> sessions    = Int64 5   (a COUNT), records live under per_session
#
# `foreach ($s in $b.sessions)` on m4b therefore iterated the integer 5, and `(5).i`
# throws under Set-StrictMode -Version Latest: "The property 'i' cannot be found on
# this object." Both blocks and both equality proofs had already completed, so the
# measurement was intact and only the rendering died -- but the run still had to be
# recovered by hand, which is exactly the cost this guard removes.
#
# The fix keys on SHAPE, not on name: a value is a session collection only if it
# enumerates and its items actually carry the fields being read. Anything else is
# skipped rather than trusted, and the fixture label comes from the BLOCK identity
# instead of from which property name happened to match.
function Get-SessionRecords {
    param($Block, [string] $Fixture)
    $recs = @()
    foreach ($propName in @('sessions', 'per_session')) {
        if (-not $Block.PSObject.Properties[$propName]) { continue }
        $val = $Block.$propName
        # A count, a string, or $null is not a session collection.
        if ($null -eq $val -or $val -is [string] -or $val -is [ValueType]) { continue }
        foreach ($s in @($val)) {
            if ($null -eq $s -or $s -is [ValueType] -or $s -is [string]) { continue }
            if (-not $s.PSObject.Properties['unchecked']) { continue }
            $idx = $recs.Count + 1
            if ($s.PSObject.Properties['i']) { $idx = [int]$s.i }
            $recs += [ordered]@{ fixture = $Fixture; i = $idx; unchecked = [int]$s.unchecked }
        }
    }
    return $recs
}

$sessions = @()
foreach ($b in $blocks) {
    $fixture = 'unknown'
    if ($b.PSObject.Properties['block']) {
        if ([string]$b.block -match '^M2') { $fixture = 'small' }
        elseif ([string]$b.block -match '^M4b') { $fixture = 'large' }
    }
    $sessions += (Get-SessionRecords -Block $b -Fixture $fixture)
}
# Anti-vacuity: T3's ratified standing was judged on 10 small + 5 large. A collector
# that silently harvested fewer would render a verdict from a partial sample.
if ($null -eq $failure -and $sessions.Count -ne 15) {
    Write-Both ('WARNING: expected 15 session records (10 small + 5 large), collected ' + $sessions.Count +
                ' -- the T3 verdict below is NOT judged on the ratified sample.')
}
$over = @($sessions | Where-Object { $_.unchecked -gt 1 })
$maxUnchecked = $null
if ($sessions.Count) { $maxUnchecked = ($sessions | ForEach-Object { $_.unchecked } | Measure-Object -Maximum).Maximum }

$t3Verdict = 'INCONCLUSIVE'
if ($null -eq $failure -and $sessions.Count -ge 15) {
    if ($over.Count -eq 0) { $t3Verdict = 'PASS' } else { $t3Verdict = 'FAIL' }
}

# Convergence rides along free -- same block, and T4's standing is worth re-reading.
# Read only from a block that carries per_session (m4b). m2 also has a 'converged' field but keeps its records
# under sessions, so reading per_session from it threw under Set-StrictMode after both blocks and both equality
# proofs had completed: the v1.36.0 freeze's 10:38 and 10:54 runs both crashed here (evidence/v1.36.0/README.md;
# REL8, dispatch 000332, defect 1).
$converged = $null; $convSessions = $null; $fixtureBytes = $null
foreach ($b in $blocks) {
    if ($b.PSObject.Properties['converged'] -and $b.PSObject.Properties['per_session']) {
        $converged = $b.converged
        $convSessions = @($b.per_session).Count
        $fixtureBytes = $b.fixture.bytes
    }
}

$result = [ordered]@{
    gate = 'T3 quiet-host re-run (the compliant measurement the freeze deferred)'
    commit = $Commit
    version = $Version
    measured_at = (Get-Date).ToString('o')
    hook_host = $HostExe; preferred_host = $PreferredHost; supported = $Supported  # T3B
    session_logs = 't3-session-logs'  # T3B: beside this file, one folder per session id
    load_samples = 't3-load-samples.txt'  # T3B: the sampler's raw record, beside this file
    run_window = $runWindow  # T3B: the continuous load record's first and last sample
    ledger = $(if ($ResultsDir) { '..\' + $LedgerName } else { '' })  # T3B: the ledger this sample is written in
    blocks_rerun = @('m2', 'm4b')
    blocks_not_rerun = @{
        m1 = 'warm per-edit latency -- produces no per-session unchecked count, cannot move T3'
        m35 = 'one 120-edit session -- not a per-session sample, cannot move T3'
    }
    host = [ordered]@{
        os = [string](Get-CimInstance Win32_OperatingSystem).Caption + ' ' + [string](Get-CimInstance Win32_OperatingSystem).Version
        cpu = [string](Get-CimInstance Win32_Processor).Name
        pwsh = [string]$PSVersionTable.PSVersion
    }
    quiescence = [ordered]@{
        bar_cpu_median_pct = $MaxCpuMedian
        bar_agent_procs = $MaxAgentProcs
        bar_basis = 'the v1.32.0 run that RATIFIED T1-T6 measured 13-32% CPU median with ~385 processes'
        preflight_seconds = $PreflightSeconds
        preflight_cpu_median = $pfCpu
        preflight_agent_procs_max = $pfAgents
        preflight_met = $quietOk
        during_run_samples = $cpu.Count
        max_gap_seconds = $maxGap  # T3B
        during_run_cpu_median = $cpuMedian
        during_run_cpu_p95 = $cpuP95
        during_run_cpu_max = $cpuMax
        during_run_samples_over_bar = $overBar
        during_run_agent_procs_max = $agentMax
        during_run_total_procs_min = $procMin
        during_run_total_procs_max = $procMax
        sampled_continuously = $true
        excursion_note = 'The bar is a MEDIAN bar because the v1.32.0 ratification figures are block-boundary medians; comparing a continuous max against it would be apples-to-oranges. Transient spikes are expected and are reported rather than hidden: the daemon and PSES doing the work ARE load. The evidence of a QUIET HOST is zero competing agent processes and a total process count in the ratification run''s range, not a flat CPU trace.'
        gate_overridden = [bool]$IgnoreQuiescenceGate
        COMPLIANT = $compliant
    }
    comparison = [ordered]@{
        note = 'the reading this replaces'
        freeze_run_cpu_median_by_block = '84-95%'
        freeze_run_processes = '619-677'
        freeze_run_t3 = '6 of 15 sessions returned 2 NOT-checked edits'
    }
    equality_proofs = @($equality | ForEach-Object {
        [ordered]@{ label = $_.label; equal = $_.equal; tracked = $_.tracked_observed; digest = $_.manifest_sha256 }
    })
    t3 = [ordered]@{
        target = 'at most ONE edit per session returns NOT checked, and only during cold start'
        total_sessions = $sessions.Count
        max_unchecked_per_session = $maxUnchecked
        sessions_over_one = $over.Count
        per_session = $sessions
        verdict = $t3Verdict
    }
    also_observed = [ordered]@{
        note = 'same blocks, recorded because they came free -- NOT a re-litigation of the frozen bar'
        t4_convergence = [ordered]@{ converged = $converged; sessions = $convSessions; fixture_bytes = $fixtureBytes }
    }
    run_failure = $failure
}

New-Item -ItemType Directory -Path $Results -Force | Out-Null
$resultPath = Join-Path $Results 't3-quiet-rerun.json'
($result | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $resultPath -Encoding UTF8
foreach ($b in @('m2', 'm4b')) {
    $src = Join-Path $Out ($b + '.json')
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $Results ('t3-rerun-' + $b + '.json')) -Force }
}
# T3B: the sampler's raw record goes with the sample: the next sample's run would delete it from <Base>.
if (Test-Path -LiteralPath $SampleFile) { Copy-Item -LiteralPath $SampleFile -Destination (Join-Path $Results 't3-load-samples.txt') -Force }

# LF, no BOM -- the repo is LF-tracked.
foreach ($f in @(Get-ChildItem -LiteralPath $Results -File | Where-Object { $_.Name -like 't3-*' })) {
    $t = [IO.File]::ReadAllText($f.FullName) -replace "`r`n", "`n"
    [IO.File]::WriteAllText($f.FullName, $t, (New-Object Text.UTF8Encoding($false)))
}

# T3B: with -ResultsDir, every sample is one line of the ledger in the folder above its own, written once its record is
# final, so t3-judge.ps1 can refuse a judgment that leaves out a sample that counts. Countable = compliant and complete:
# a sample that is not need not be given, as the judge would exclude it.
$ledgerPath = $null
if ($ResultsDir) {
    $ledgerPath = Join-Path (Split-Path -Parent $Results) $LedgerName
    $enc = New-Object Text.UTF8Encoding($false)
    if (-not (Test-Path -LiteralPath $ledgerPath)) {
        [IO.File]::WriteAllText($ledgerPath, ('# T3 samples taken by t3-quiet-rerun.ps1 (dispatch 000334), one per line, tab-separated: measured_at, commit, hook_host, preferred_host, run_tag, results_dir, countable (compliant and complete), sha256 of t3-quiet-rerun.json' + "`n"), $enc)
    }
    $countable = ($compliant -and $null -eq $failure -and $sessions.Count -ge 15)
    $row = @([string]$result['measured_at'], $Commit, $HostExe, $PreferredHost, $RunTag, $Results, [string]$countable,
             (Get-FileHash -LiteralPath $resultPath -Algorithm SHA256).Hash.ToLower()) -join [string][char]9
    [IO.File]::AppendAllText($ledgerPath, ($row + "`n"), $enc)
}

# The bundle carries a check asserting SHA256SUMS covers EVERY file, so adding files
# without regenerating it would leave the bundle self-inconsistent. Regenerate here.
$rows = @()
foreach ($f in (Get-ChildItem -LiteralPath $Bundle -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | Sort-Object FullName)) {
    $rel = $f.FullName.Substring($Bundle.Length + 1).Replace('\', '/')
    $rows += ((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower() + '  ' + $rel)
}
$rows = @($rows | Sort-Object { ($_ -split '  ', 2)[1] })
[IO.File]::WriteAllText((Join-Path $Bundle 'SHA256SUMS.txt'), (($rows -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))

# ------------------------------------------------------------------ report
Write-Both ''
Write-Both '=================================================================='
Write-Both ' RESULT'
Write-Both '=================================================================='
Write-Both ('  quiescence COMPLIANT : ' + $compliant + '   (pre-flight cpu median ' + $pfCpu + '%, during-run median ' + $cpuMedian + '%, max ' + $cpuMax + '%, agent procs max ' + $agentMax + ')')
Write-Both ('  equality proofs      : ' + @($equality | Where-Object { $_.equal }).Count + ' of ' + $equality.Count + ' EQUAL to C')
Write-Both ('  sessions measured    : ' + $sessions.Count + ' (10 small + 5 large)')
Write-Both ('  max unchecked/session: ' + $maxUnchecked)
Write-Both ('  sessions over one    : ' + $over.Count)
Write-Both ('  T3 VERDICT           : ' + $t3Verdict)
# T3B: one sample's reading on the 2026-08-21 basis; the verdict under ruling R12 of 2026-09-05 (R-F) is t3-judge.ps1's.
Write-Both ('  configuration        : ' + $cfgLabel)
Write-Both ('  under ruling R12 of 2026-09-05 (R-F): this is ONE sample; T3 is judged by t3-judge.ps1 over three compliant samples of this configuration at C')
Write-Both ('  session logs         : ' + $KeepLogsDir)
if ($ledgerPath) { Write-Both ('  ledger               : ' + $ledgerPath + ' (this sample recorded in it, countable ' + $countable + ')') }
if ($null -ne $converged) { Write-Both ('  (also) convergence   : ' + $converged + ' of ' + $convSessions + ' on the ' + $fixtureBytes + '-byte fixture') }
if ($failure) { Write-Both ('  RUN FAILURE          : ' + $failure) }
Write-Both ''
Write-Both ('  result JSON : ' + $resultPath)
Write-Both ('  run log     : ' + $LogFile)
Write-Both ''
Write-Both '=================================================================='
Write-Both ' WHAT TO DO WITH THIS'
Write-Both '=================================================================='

# T3B: the advice follows ruling R12 of 2026-09-05 (R-F): one sample is not the verdict, and no sample is replaced.
if ($failure -or $t3Verdict -eq 'INCONCLUSIVE') {
    Write-Both ''
    Write-Both '  The run did not complete cleanly, so this sample does not count: t3-judge.ps1'
    Write-Both '  excludes it or refuses an incomplete folder, and the ledger records it as not'
    Write-Both '  countable. Keep its files. Hand the run log above to Claude next session and say:'
    Write-Both '     "the T3 quiet re-run failed, here is the log"'
} elseif (-not $compliant) {
    Write-Both ''
    Write-Both '  The host was NOT quiet enough, so this sample is NON-COMPLIANT and does not'
    Write-Both '  count: t3-judge.ps1 excludes it and says why. Keep its files; take another'
    Write-Both '  sample on a quiet host.'
} else {
    Write-Both ''
    Write-Both ('  This is a compliant sample of ' + $cfgLabel + '.')
    Write-Both ('  Its own reading, T3 ' + $t3Verdict + ', is on the 2026-08-21 basis of one sample of 15')
    Write-Both '  sessions; it is not the T3 verdict. Under ruling R12 of 2026-09-05 (R-F), T3 for this'
    Write-Both '  configuration is judged by t3-judge.ps1 over three compliant samples of it at C'
    Write-Both '  (tools/freeze/README.md). Give the judge every sample taken, this one included:'
    Write-Both '  do not take another to replace it, and do not re-run for a better number.'
}
Write-Both ''
Write-Both ('finished: ' + (Get-Date).ToString('o'))
