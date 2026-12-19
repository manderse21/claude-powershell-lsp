#Requires -Version 5.1
<#
  Run-REL6-Freeze.ps1 -- the v1.36.0 release freeze (REL6) on a quiet, freshly rebooted host.

  Rulings it carries out (Mike Andersen):
    - "T3: measure at freeze, disclose" (2026-12-07).
    - 2026-12-16: freeze plugin main at C = 51724d7 until the tag; T3's verdict of record is the PowerShell 7
      daemon host as ratified, with Windows PowerShell 5.1 measured and disclosed beside it; the evidence is
      written into the repository afterwards by a documents-only hub dispatch (REL6E), not by this script.

  What it does, in order (it stops at the first required step that fails):
    0. preflight: a plain console; PowerShell 7 and 5.1 present; no Claude Code, node or Codex process running;
       uptime (asks before continuing on a host up more than 4 h); mains power; memory; the live PSES v4.6.0 and
       PSScriptAnalyzer 1.25.0 bundles the harness links to; plugin origin/main still equals C (one narrow fetch).
    1. makes (or re-checks) the detached worktree <plugin>\worktrees\<-Tree> at C. Additive: it changes no
       branch and no other worktree.
    2. assembles the harness in <worktree>\evidence\v<-Version>\harness from the maintained freeze harness AT C
       (tools/freeze), as committed: no literal is replaced, because every identifier of the freeze (commit,
       version, worktree, run tag) is passed to each script as a required parameter. Each file's source blob and
       SHA-256 are recorded in results\harness-provenance.json.
    3. after you type FREEZE, with a continuous load sampler running for the whole freeze:
         A. t3-quiet-rerun.ps1 -- SLO T3 of record (PowerShell 7 host), with its own quiescence gate: blocks m2 and
            m4b (10 small + 5 large sessions), equality proofs before and after.            [required]
         B. stage-c.ps1 + run-quant.ps1 -- blocks m1, m2, m35, m4b, every block bracketed by the equality proof.
                                                                                               [required]
         C. slo-report.ps1 -- the T1-T6 table from B.                                           [required]
         D. security-gate.ps1 -- T5.1 live-pipe descriptor, both hosts.                         [recorded]
         E. Windows PowerShell 5.1 disclosure arm -- C staged separately, blocks m2 and m4b run by measure.ps1
            with the hooks under pwsh and -PreferredHost powershell: ps_host = powershell, the configuration
            docs/platform-support.md supports (dispatch 000334, ruling T3B-R2; until then the arm ran every hook
            under powershell.exe with -HostExe powershell), equality proofs before and after.  [recorded]
         F. run-gates.ps1 -- repo suites, licence, offline bootstrap, clean install + doctor.  [recorded]
    4. writes results\rel6-summary.json and SHA256SUMS.txt in the bundle, copies the bundle and this run's log
       to Downloads\addtional PK\REL6-freeze-<time>\ and zips it with manifest.csv.

  It touches nothing on GitHub, commits nothing, deletes nothing: scratch folders it finds from an earlier run
  (%TEMP%\psl-273, psl-t3, psl-p5, and an earlier evidence\v<-Version> in the worktree) are RENAMED aside, never
  removed. Processes it stops are only its own (command lines under those scratch folders).

  -ResumeRenderA: for a run whose step A finished measuring but crashed while rendering (as the first run on
  2026-12-16 10:38 did, in t3-quiet-rerun.ps1's convergence read-out -- the same defect the v1.33.0 freeze hit,
  which is why t3-render-result.ps1 exists). It does NOT re-measure T3: it keeps %TEMP%\psl-t3 and the bundle,
  renders A from the retained raw outputs of the most recent run with t3-render-result.ps1, then runs B to F. A second T3 run would be a
  different sample, and swapping it in would be re-running for a different number.
  Without -ResumeRenderA, a step A that exits non-zero after completing both blocks is rendered the same way.

  Run in a plain Windows PowerShell window with every Claude Code, Codex and editor window closed, on mains
  power, lid open, after a fresh reboot:
    powershell -ExecutionPolicy Bypass -File C:\Users\mande\Downloads\Run-REL6-Freeze.ps1 -Commit <C, 40 hex> -Version <x.y.z> -Tree <worktree name> -RunTag <tag>
  -Commit, -Version, -Tree and -RunTag are required and have no default (the v1.36.0 freeze ran with 51724d7...,
  1.36.0, rel6-freeze and rel6). -Tree is also how Stop-OwnProcesses knows this freeze's processes: it stops every pwsh
  or powershell whose command line contains \<Tree>\, so give it a name no other process's command line holds, as
  rel6-freeze was (a common folder name such as work or src would stop processes that are not this freeze's).
  Expect about 1.5 to 2.5 hours (inferred from the v1.33.0 logs). Leave the PC alone while it runs.

  ASCII-only. Windows PowerShell 5.1. Author: Strategic-Claude for Mike Andersen.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $Commit,
    [Parameter(Mandatory = $true)][string] $Version,
    [Parameter(Mandatory = $true)][string] $Tree,
    [Parameter(Mandatory = $true)][string] $RunTag,
    [ValidateRange(30, 600)][int] $PreflightSeconds = 60,
    [switch] $SkipPs51Arm,
    [switch] $SkipGates,
    [switch] $ResumeRenderA
)

$ErrorActionPreference = 'Stop'

# ----------------------------------------------------------------------------------------------- constants
$C        = $Commit
$CShort   = $Commit.Substring(0, 7)
$Repo     = 'C:\Users\mande\projects\work\nortam\claude-powershell-lsp'
$Wt       = Join-Path $Repo ('worktrees\' + $Tree)
$Bundle   = Join-Path $Wt ('evidence\v' + $Version)
$Harness  = Join-Path $Bundle 'harness'
$Results  = Join-Path $Bundle 'results'
$Temp     = 'C:\Users\mande\AppData\Local\Temp'
$Base273  = Join-Path $Temp 'psl-273'
$BaseT3   = Join-Path $Temp 'psl-t3'
$BaseP5   = Join-Path $Temp 'psl-p5'
$LiveData = 'C:\Users\mande\.claude\plugins\data\powershell-lsp-claude-powershell-lsp'
$PsesPin  = 'v4.6.0'
$PssaPin  = '1.25.0'
$Stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$OutDir   = Join-Path (Join-Path $env:USERPROFILE 'Downloads\addtional PK') ('REL6-freeze-' + $Stamp)
$LogFile  = Join-Path $OutDir 'rel6-run.log'
$Utf8     = New-Object System.Text.UTF8Encoding($false)
$Steps    = New-Object System.Collections.ArrayList
$Started  = Get-Date

[void](New-Item -ItemType Directory -Force -Path $OutDir)

# ----------------------------------------------------------------------------------------------- helpers
function Log([string] $m, [string] $level = 'INFO') {
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $level, $m
    $color = 'Gray'
    if ($level -eq 'OK') { $color = 'Green' } elseif ($level -eq 'WARN') { $color = 'Yellow' } elseif ($level -eq 'STOP') { $color = 'Red' } elseif ($level -eq 'STEP') { $color = 'Cyan' }
    Write-Host $line -ForegroundColor $color
    try { [System.IO.File]::AppendAllText($LogFile, $line + "`r`n", [System.Text.Encoding]::ASCII) } catch { }
}
function Stop-Run([string] $m) {
    Log $m 'STOP'
    Log ('log: ' + $LogFile) 'STOP'
    if ($null -ne $script:Sampler) { try { Stop-Process -Id $script:Sampler.Id -Force -ErrorAction SilentlyContinue } catch { } }
    Stop-OwnProcesses
    exit 1
}
function Ask-YesNo([string] $q) {
    $a = Read-Host ($q + ' (y/N)')
    return ($a -eq 'y' -or $a -eq 'Y')
}
function Git-Out([string] $dir, [string[]] $a) {
    $ErrorActionPreference = 'Continue'
    $o = & git.exe -C $dir @a 2>&1 | ForEach-Object { [string]$_ }
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    return [pscustomobject]@{ Rc = $rc; Text = ((@($o) -join "`n").Trim()) }
}
function Invoke-Logged([string] $label, [string] $exe, [string[]] $argList) {
    Log ('--- ' + $label + ' ---') 'STEP'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $ErrorActionPreference = 'Continue'
    & $exe @argList 2>&1 | ForEach-Object {
        $l = '    ' + [string]$_
        Write-Host $l
        try { [System.IO.File]::AppendAllText($LogFile, $l + "`r`n", [System.Text.Encoding]::ASCII) } catch { }
    }
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $sw.Stop()
    $sec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    $lvl = 'OK'
    if ($rc -ne 0) { $lvl = 'WARN' }
    Log ($label + ': exit ' + $rc + ' after ' + $sec + ' s') $lvl
    [void]$script:Steps.Add([ordered]@{ step = $label; exit = $rc; seconds = $sec; at = (Get-Date).ToString('o') })
    return $rc
}
function Move-Aside([string] $p) {
    if (Test-Path -LiteralPath $p) {
        $dest = $p + '.old-' + $Stamp
        Rename-Item -LiteralPath $p -NewName (Split-Path -Leaf $dest)
        Log ('renamed aside (not deleted): ' + $p + ' -> ' + $dest) 'WARN'
    }
}
function ConvertTo-ArgumentString([string[]] $Arguments) {
    # One command line for Start-Process, quoted by the Windows rules -- the rules of scripts/lib/lsp-common.ps1's
    # ConvertTo-ProcessArgumentString: a value is quoted when it is empty or holds white space or a double quote; a
    # double quote is written \" with the backslashes before it doubled; the backslashes before the closing quote are
    # doubled. Start-Process joins an -ArgumentList ARRAY with spaces and quotes nothing, so the sampler's path under
    # Downloads\addtional PK reached pwsh split in two and the whole-freeze sampler never started (REL8, dispatch
    # 000332, defect 3).
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($item in $Arguments) {
        $value = [string]$item
        if ($value.Length -gt 0 -and $value -notmatch '[\s"]') { $parts.Add($value); continue }
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('"')
        $backslashes = 0
        foreach ($ch in $value.ToCharArray()) {
            if ($ch -eq [char]92) { $backslashes++; continue }
            if ($ch -eq [char]34) {
                [void]$sb.Append([char]92, (2 * $backslashes) + 1)
                [void]$sb.Append([char]34)
            } else {
                if ($backslashes -gt 0) { [void]$sb.Append([char]92, $backslashes) }
                [void]$sb.Append($ch)
            }
            $backslashes = 0
        }
        if ($backslashes -gt 0) { [void]$sb.Append([char]92, 2 * $backslashes) }
        [void]$sb.Append('"')
        $parts.Add($sb.ToString())
    }
    return ($parts -join ' ')
}
function Test-JqOnPath {
    # jq on PATH, found the way the release suite's Gate 4 harness finds it (tests/PowerShellLsp.Release.Tests.ps1:
    # Get-Command jq -CommandType Application). Without it those tests skip, and the repo gates read a skip as a pass:
    # 13 Release tests skipped at v1.36.0 (REL8, dispatch 000332, defect 4).
    return ($null -ne (@(Get-Command jq -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1))
}
function Stop-OwnProcesses {
    # Only processes this freeze started: pwsh/powershell whose command line names one of its scratch folders.
    try {
        $marks = @('\psl-273\', '\psl-t3\', '\psl-p5\', ('\' + $Tree + '\'))
        Get-CimInstance Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction Stop | ForEach-Object {
            $cl = [string]$_.CommandLine
            $mine = $false
            foreach ($mk in $marks) { if ($cl.IndexOf($mk, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $mine = $true } }
            if ($mine -and $_.ProcessId -ne $PID) {
                Log ('stopping a leftover process this freeze started: pid ' + $_.ProcessId + ' ' + $_.Name) 'WARN'
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}
function Get-Median([double[]] $v) {
    $s = @($v | Sort-Object); $n = $s.Count
    if ($n -eq 0) { return $null }
    if ($n % 2 -eq 1) { return [double]$s[[int][math]::Floor($n / 2)] }
    return (([double]$s[$n / 2 - 1] + [double]$s[$n / 2]) / 2.0)
}
function Read-Json([string] $p) {
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return ([System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null }
}
function Get-SessionRecords($Block, [string] $Fixture) {
    # Same shape-keyed reader t3-quiet-rerun.ps1 uses: m2 carries sessions[], m4b carries per_session[].
    $recs = @()
    if ($null -eq $Block) { return $recs }
    foreach ($propName in @('sessions', 'per_session')) {
        if (-not $Block.PSObject.Properties[$propName]) { continue }
        $val = $Block.$propName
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

Log ('REL6 freeze for powershell-lsp v' + $Version + ' at C = ' + $C) 'STEP'
Log ('log: ' + $LogFile)

# ----------------------------------------------------------------------------------------------- 0. preflight
Log '0. preflight' 'STEP'
if ([Console]::IsOutputRedirected -or [Console]::IsInputRedirected) { Stop-Run 'this window is piped or redirected; run it in a plain PowerShell window' }
foreach ($v in @('CLAUDECODE', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_SESSION_ID', 'DISPATCH_SESSION_ID')) {
    if (-not [string]::IsNullOrEmpty([System.Environment]::GetEnvironmentVariable($v))) { Stop-Run ('this window carries ' + $v + '; run it in your own plain PowerShell window') }
}
$pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
if ($null -eq $pwshCmd) { Stop-Run 'pwsh (PowerShell 7) is not on PATH; the harness runs under it' }
$Pwsh = $pwshCmd.Source
$pwshVer = (& $Pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>$null | Out-String).Trim()
if ($pwshVer -notmatch '^7\.') { Stop-Run ('pwsh reports version ' + $pwshVer + '; PowerShell 7 is required') }
$Ps51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $Ps51)) { Stop-Run ('Windows PowerShell not found at ' + $Ps51) }
$ps51Ver = $PSVersionTable.PSVersion.ToString()
if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { Stop-Run 'git is not on PATH' }
if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\tar.exe'))) { Stop-Run 'Windows tar.exe not found; stage-c.ps1 needs it' }
if (-not $SkipGates -and -not (Test-JqOnPath)) { Stop-Run 'jq is not on PATH. Step F''s repo gates run the release suite, whose Gate 4 tests pipe through jq and skip without it (13 skipped at v1.36.0). Put jq on PATH, or run with -SkipGates, and run this again; nothing has been measured.' }
Log ('PowerShell 7: ' + $pwshVer + ' (' + $Pwsh + '); Windows PowerShell: ' + $ps51Ver) 'OK'

$agents = @(Get-Process -Name claude, node, codex -ErrorAction SilentlyContinue)
if ($agents.Count -gt 0) {
    foreach ($a in $agents) { Log ('  running: ' + $a.ProcessName + ' pid ' + $a.Id) 'WARN' }
    Stop-Run ($agents.Count.ToString() + ' Claude Code / node / Codex process(es) are running. Close every Claude Code, Codex and editor window (and the Claude desktop app''s Code sessions), then run this again.')
}
Log 'no claude, node or codex process running' 'OK'

$os = Get-CimInstance Win32_OperatingSystem
$upH = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
Log ('last boot ' + $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm') + ' (' + $upH + ' h ago); ' + (Get-Process).Count + ' processes')
if ($upH -gt 4) {
    Log 'the ruling asks for a freshly rebooted host; this one has been up more than 4 hours' 'WARN'
    if (-not (Ask-YesNo 'Reboot first is recommended. Continue anyway?')) { Stop-Run 'stopped by you: reboot, close everything, and run this again' }
}
$bat = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
if ($bat.Count -gt 0 -and [int]$bat[0].BatteryStatus -ne 2) {
    Log ('on battery (BatteryStatus ' + $bat[0].BatteryStatus + ', charge ' + $bat[0].EstimatedChargeRemaining + '%)') 'WARN'
    if (-not (Ask-YesNo 'Plug into mains power first is recommended. Continue anyway?')) { Stop-Run 'stopped by you: plug in and run this again' }
} else { Log 'on mains power (or no battery)' 'OK' }
$freeGb = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
Log ('memory available: ' + $freeGb + ' GiB')
if ($freeGb -lt 8) { if (-not (Ask-YesNo 'Under 8 GiB is free. Continue anyway?')) { Stop-Run 'stopped by you on memory' } }

foreach ($p in @($LiveData, (Join-Path $LiveData 'PowerShellEditorServices'), (Join-Path $LiveData 'modules'))) {
    if (-not (Test-Path -LiteralPath $p)) { Stop-Run ('the live plugin data the harness links to is missing: ' + $p + ' (open Claude Code once with the plugin enabled so it installs PSES and PSScriptAnalyzer, close it, and run this again)') }
}
$rootMarkers = @(Get-ChildItem -LiteralPath $LiveData -Filter '*.ok' -File | ForEach-Object { $_.Name })
$pssaMarkers = @(Get-ChildItem -LiteralPath (Join-Path $LiveData 'modules') -Filter '.pssa-*.ok' -File -Force | ForEach-Object { $_.Name })
Log ('live markers: ' + ($rootMarkers -join ', ') + ' | ' + ($pssaMarkers -join ', '))
if (-not ($rootMarkers -match [regex]::Escape($PsesPin))) { Stop-Run ('no PSES ' + $PsesPin + ' marker in ' + $LiveData + '; C pins PSES ' + $PsesPin) }
if (-not ($pssaMarkers -match [regex]::Escape($PssaPin))) { Stop-Run ('no PSScriptAnalyzer ' + $PssaPin + ' marker in ' + (Join-Path $LiveData 'modules') + '; C pins ' + $PssaPin) }
Log ('live bundles match the pins at C (PSES ' + $PsesPin + ', PSScriptAnalyzer ' + $PssaPin + ')') 'OK'

$f = Git-Out $Repo @('-c', 'remote.origin.followRemoteHEAD=never', 'fetch', '--no-tags', '--no-prune', '--no-recurse-submodules', '--no-write-fetch-head', 'origin', '+refs/heads/main:refs/remotes/origin/main')
if ($f.Rc -ne 0) { Stop-Run ('git fetch of plugin main failed: ' + $f.Text) }
$om = (Git-Out $Repo @('rev-parse', 'origin/main')).Text
if ($om -cne $C) { Stop-Run ('plugin origin/main is ' + $om + ', not C = ' + $C + '. Main moved during the freeze; paste this to Strategic-Claude before measuring.') }
Log ('plugin origin/main is still C (' + $CShort + ')') 'OK'

# ----------------------------------------------------------------------------------------------- 1. worktree
Log '1. worktree at C' 'STEP'
if (-not (Test-Path -LiteralPath $Wt)) {
    $w = Git-Out $Repo @('worktree', 'add', '--detach', $Wt, $C)
    if ($w.Rc -ne 0) { Stop-Run ('git worktree add failed: ' + $w.Text) }
    Log ('created detached worktree ' + $Wt + ' at ' + $CShort) 'OK'
} else {
    $h = (Git-Out $Wt @('rev-parse', 'HEAD')).Text
    if ($h -cne $C) { Stop-Run ('worktree ' + $Wt + ' is at ' + $h + ', not C. Paste this to Strategic-Claude.') }
    $st = (Git-Out $Wt @('status', '--porcelain=v1', '--untracked-files=no')).Text
    if ($st -ne '') { Stop-Run ('worktree ' + $Wt + ' has tracked changes: ' + $st) }
    Log ('existing worktree ' + $Wt + ' is at C and tracked-clean') 'OK'
}
if ($ResumeRenderA) {
    foreach ($need in @($Bundle, (Join-Path $Results 't3-quiet-rerun.log'), (Join-Path $BaseT3 'out\m2.json'), (Join-Path $BaseT3 'out\m4b.json'),
                        (Join-Path $BaseT3 'out\equality-before-t3.json'), (Join-Path $BaseT3 'out\equality-after-t3.json'), (Join-Path $BaseT3 'load-samples.txt'))) {
        if (-not (Test-Path -LiteralPath $need)) { Stop-Run ('-ResumeRenderA needs the first run''s retained output, and this is missing: ' + $need) }
    }
    foreach ($blk in @('m2', 'm4b')) {
        $j = Read-Json (Join-Path $BaseT3 ('out\' + $blk + '.json'))
        if ($null -eq $j -or [string]$j.commit -cne $C) { Stop-Run ('retained ' + $blk + '.json is not a measurement at C') }
    }
    if (Test-Path -LiteralPath (Join-Path $Results 't3-quiet-rerun.json')) { Stop-Run 'results\t3-quiet-rerun.json already exists; step A was rendered already. Paste this to Strategic-Claude.' }
    Log 'resume: keeping the bundle and %TEMP%\psl-t3 from the first run; step A will be rendered, not re-measured' 'OK'
} else {
    Move-Aside $Bundle
    Move-Aside $BaseT3
}
foreach ($b in @($Base273, $BaseP5)) { Move-Aside $b }
foreach ($d in @($Harness, $Results, (Join-Path $Base273 'bin'), (Join-Path $Base273 'out'), (Join-Path $BaseP5 'out'))) { [void](New-Item -ItemType Directory -Force -Path $d) }

# ----------------------------------------------------------------------------------------------- 2. harness
Log '2. harness' 'STEP'
$hx = Join-Path $Temp ('psl-rel6-src-' + $Stamp)   # scratch for the extracted sources, outside the upload folder
[void](New-Item -ItemType Directory -Force -Path $hx)
$zipH = Join-Path $hx 'h.zip'
$a = Git-Out $Repo @('archive', '--format=zip', '-o', $zipH, $C, 'tools/freeze')
if ($a.Rc -ne 0) { Stop-Run ('git archive of tools/freeze at C failed: ' + $a.Text) }
Expand-Archive -LiteralPath $zipH -DestinationPath (Join-Path $hx 'x')
$srcDir = Join-Path $hx 'x\tools\freeze'

# file -> list of @(old, new, expectedCount). Empty for every file: each identifier of the freeze is passed to the
# script that needs it as a required parameter, so nothing is replaced and each file runs as committed at C.
$plan = [ordered]@{
    'stage-c.ps1'                  = @()
    'prove-equals-c.ps1'           = @()
    'run-quant.ps1'                = @()
    'run-gates.ps1'                = @()
    't3-quiet-rerun.ps1'           = @()
    't3-render-result.ps1'         = @()
    'slo-report.ps1'               = @()
    'security-gate.ps1'            = @()
    'license-gate.ps1'             = @()
    'repo-gates.ps1'               = @()
    'airgap-gate.ps1'              = @()
    'cleaninstall-doctor-gate.ps1' = @()
    'measure.ps1'                  = @()
}
$prov = New-Object System.Collections.ArrayList
foreach ($name in $plan.Keys) {
    $src = Join-Path $srcDir $name
    $origin = [ordered]@{ repository = 'claude-powershell-lsp'; ref = $C; path = ('tools/freeze/' + $name); blob = (Git-Out $Repo @('rev-parse', ($C + ':tools/freeze/' + $name))).Text }
    if (-not (Test-Path -LiteralPath $src)) { Stop-Run ('harness source missing: ' + $src) }
    $text = [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8)
    $before = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLower()
    $applied = @()
    foreach ($r in $plan[$name]) {
        $old = [string]$r[0]; $new = [string]$r[1]; $want = [int]$r[2]
        $n = ([regex]::Matches($text, [regex]::Escape($old))).Count
        if ($n -ne $want) { Stop-Run ('harness ' + $name + ': expected ' + $want + ' occurrence(s) of "' + $old + '", found ' + $n + '. Nothing was measured; paste this to Strategic-Claude.') }
        $text = $text.Replace($old, $new)
        $applied += [ordered]@{ old = $old; new = $new; count = $n }
    }
    $dst = Join-Path $Harness $name
    [System.IO.File]::WriteAllText($dst, $text, $Utf8)
    Copy-Item -LiteralPath $dst -Destination (Join-Path (Join-Path $Base273 'bin') $name) -Force
    $after = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower()
    [void]$prov.Add([ordered]@{ file = $name; source = $origin; sha256_source = $before; sha256_as_run = $after; replacements = $applied })
}
$provDoc = [ordered]@{
    note = ('The v' + $Version + ' freeze harness: tools/freeze as committed at C, run as committed. No literal was replaced: the commit, the version, the worktree and the run tag are passed to each script as required parameters.')
    resumed_render_a = [bool]$ResumeRenderA
    c = $C
    files = $prov
}
[System.IO.File]::WriteAllText((Join-Path $Results 'harness-provenance.json'), ($provDoc | ConvertTo-Json -Depth 8), $Utf8)
Log ('harness assembled: ' + $plan.Keys.Count + ' scripts, provenance in results\harness-provenance.json') 'OK'

# ----------------------------------------------------------------------------------------------- confirm
Write-Host ''
Write-Host 'Ready. The freeze runs A to F below without stopping for input (about 1.5 to 2.5 hours):' -ForegroundColor Cyan
Write-Host '  A  T3 of record, PowerShell 7 (quiescence gate first; it refuses a loud host)'
Write-Host '  B  run-quant: m1, m2, m35, m4b      C  slo-report: T1-T6'
Write-Host '  D  security gate                    E  ps_host = powershell T3 disclosure (m2, m4b; hooks under pwsh)'
Write-Host '  F  release gates (repo suites, licence, offline bootstrap, clean install + doctor)'
Write-Host 'Keep the lid open and the PC plugged in; do not open Claude Code, Codex or a browser-heavy page until it ends.' -ForegroundColor Yellow
$go = Read-Host 'Type FREEZE to start (anything else stops; nothing has been measured yet)'
if ($go -cne 'FREEZE') { Stop-Run 'not started; the worktree and harness stay ready for the next run' }

try {
    Add-Type -Namespace Rel6Freeze -Name Power -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction Stop
    [void][Rel6Freeze.Power]::SetThreadExecutionState([uint32]2147483651)
    Log 'keep-awake on for this window (system and display)' 'OK'
} catch { Log 'keep-awake could not be set; keep the PC from sleeping yourself' 'WARN' }

# continuous load sampler for the whole freeze
$sampleFile = Join-Path $Results 'load-samples-freeze.csv'
$samplerPath = Join-Path $OutDir 'sampler.ps1'
$samplerText = @'
param([string] $OutFile)
Add-Content -LiteralPath $OutFile -Value 'at,cpu_pct,agent_procs,total_procs' -Encoding ASCII
while ($true) {
    try {
        $c = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime
        $a = @(Get-Process -Name claude, node, codex -ErrorAction SilentlyContinue).Count
        $t = @(Get-Process).Count
        Add-Content -LiteralPath $OutFile -Value ("{0},{1},{2},{3}" -f (Get-Date).ToString('o'), $c, $a, $t) -Encoding ASCII
    } catch { }
    Start-Sleep -Seconds 5
}
'@
[System.IO.File]::WriteAllText($samplerPath, $samplerText, [System.Text.Encoding]::ASCII)
$script:Sampler = Start-Process -FilePath $Pwsh -ArgumentList (ConvertTo-ArgumentString @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $samplerPath, '-OutFile', $sampleFile)) -PassThru -WindowStyle Hidden
Log ('load sampler started (pid ' + $script:Sampler.Id + '), every 5 s for the whole freeze') 'OK'

$pf = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File')

# ----------------------------------------------------------------------------------------------- A. T3 of record
$rcA = 0
if (-not $ResumeRenderA) {
    $rcA = Invoke-Logged 'A. T3 of record (t3-quiet-rerun.ps1, PowerShell 7)' $Pwsh ($pf + @((Join-Path $Harness 't3-quiet-rerun.ps1'), '-PreflightSeconds', [string]$PreflightSeconds, '-Worktree', $Wt, '-Commit', $C, '-Version', $Version, '-Tree', $Tree, '-RunTag', $RunTag))
} else { Log 'A. T3: measured by the previous run of this script, whose raw outputs are kept in %TEMP%\psl-t3 (its log: results\t3-quiet-rerun.log); not re-measured' 'STEP' }
$t3 = Read-Json (Join-Path $Results 't3-quiet-rerun.json')
$rawA = @((Join-Path $BaseT3 'out\m2.json'), (Join-Path $BaseT3 'out\m4b.json'), (Join-Path $BaseT3 'out\equality-before-t3.json'), (Join-Path $BaseT3 'out\equality-after-t3.json'), (Join-Path $BaseT3 'load-samples.txt'))
if ($null -eq $t3 -and @($rawA | Where-Object { -not (Test-Path -LiteralPath $_) }).Count -eq 0) {
    [void](Invoke-Logged 'A2. render T3 from the run''s raw outputs (t3-render-result.ps1; never measures)' $Pwsh ($pf + @((Join-Path $Harness 't3-render-result.ps1'), '-Bundle', $Bundle, '-Commit', $C, '-Version', $Version)))
    $t3 = Read-Json (Join-Path $Results 't3-quiet-rerun.json')
}
foreach ($pair in @(@('out\equality-before-t3.json', 't3-equality-before.json'), @('out\equality-after-t3.json', 't3-equality-after.json'),
                    @('out\m2.json', 't3-rerun-m2.json'), @('out\m4b.json', 't3-rerun-m4b.json'), @('load-samples.txt', 't3-load-samples.txt'))) {
    $s = Join-Path $BaseT3 $pair[0]
    if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s -Destination (Join-Path $Results $pair[1]) -Force }
}
if ($null -eq $t3 -or [string]$t3.t3.verdict -notin @('PASS', 'FAIL')) {
    Stop-Run ('step A did not produce a T3 verdict (exit ' + $rcA + '). If its log says QUIESCENCE GATE: NOT MET, close what it lists and run this again; otherwise paste this window to Strategic-Claude.')
}
Log ('T3 of record (PowerShell 7): ' + $t3.t3.verdict + ', ' + $t3.t3.sessions_over_one + ' of ' + $t3.t3.total_sessions + ' sessions over one, max ' + $t3.t3.max_unchecked_per_session + '; quiescence compliant ' + $t3.quiescence.COMPLIANT) 'OK'

# ----------------------------------------------------------------------------------------------- B. run-quant
$rcB1 = Invoke-Logged 'B1. stage C (stage-c.ps1)' $Pwsh ($pf + @((Join-Path $Harness 'stage-c.ps1'), '-Commit', $C, '-Repo', $Wt))
if ($rcB1 -ne 0) { Stop-Run 'staging C for run-quant failed; paste this window to Strategic-Claude' }
$rcB2 = Invoke-Logged 'B2. quantitative suite (run-quant.ps1: m1, m2, m35, m4b)' $Pwsh ($pf + @((Join-Path $Base273 'bin\run-quant.ps1'), '-Commit', $C, '-Repo', $Wt, '-Tree', $Tree, '-RunTag', $RunTag, '-KeepLogs', (Join-Path $Results 'quant-session-logs')))  # T3B: the T3 blocks' session logs
if ($rcB2 -ne 0) { Stop-Run 'run-quant failed; paste this window to Strategic-Claude' }

# ----------------------------------------------------------------------------------------------- C. slo-report
$sloOut = Join-Path $Results 'slo-regression.log'
Log '--- C. slo-report.ps1 (T1-T6) ---' 'STEP'
$ErrorActionPreference = 'Continue'
$sloText = & $Pwsh @($pf + @((Join-Path $Harness 'slo-report.ps1'), '-Commit', $C, '-Version', $Version)) 2>&1 | ForEach-Object { [string]$_ }
$rcC = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
[System.IO.File]::WriteAllText($sloOut, ((@($sloText) -join "`n") + "`n"), $Utf8)
foreach ($l in @($sloText)) { Log ('    ' + $l) }
[void]$Steps.Add([ordered]@{ step = 'C. slo-report'; exit = $rcC; seconds = 0; at = (Get-Date).ToString('o') })
if ($rcC -ne 0) { Stop-Run 'slo-report failed; paste this window to Strategic-Claude' }

# ----------------------------------------------------------------------------------------------- D. security gate
$rcD = Invoke-Logged 'D. security gate (security-gate.ps1)' $Pwsh ($pf + @((Join-Path $Harness 'security-gate.ps1'), '-Commit', $C))

# ----------------------------------------------------------------------------------------------- E. 5.1 arm
$p5 = $null
if (-not $SkipPs51Arm) {
    $rcE1 = Invoke-Logged 'E1. stage C for the 5.1 arm' $Pwsh ($pf + @((Join-Path $Harness 'stage-c.ps1'), '-Base', $BaseP5, '-Commit', $C, '-Repo', $Wt))
    if ($rcE1 -eq 0) {
        $eqArgs = @('-Root', (Join-Path $BaseP5 'root'), '-Data', (Join-Path $BaseP5 'data'), '-Commit', $C, '-Repo', $Wt)
        [void](Invoke-Logged 'E2. equality proof before (5.1 arm)' $Pwsh ($pf + @((Join-Path $Harness 'prove-equals-c.ps1')) + $eqArgs + @('-Label', 'ps51-before', '-JsonOut', (Join-Path $Results 'ps51-equality-before.json'))))
        foreach ($blk in @('m2', 'm4b')) {
            # T3B (dispatch 000334, ruling T3B-R2): ps_host = powershell as a user runs it -- the hooks under pwsh, the daemon
            # and PSES under Windows PowerShell 5.1 -- with every session's logs kept. The arm ran every hook under
            # powershell.exe (-HostExe powershell) until then, which docs/platform-support.md does not support.
            [void](Invoke-Logged ('E3. block ' + $blk + ' with ps_host = powershell (hooks under pwsh, -PreferredHost powershell)') $Pwsh ($pf + @((Join-Path $Harness 'measure.ps1'), '-Block', $blk, '-Base', $BaseP5, '-HostExe', 'pwsh', '-PreferredHost', 'powershell', '-KeepLogs', (Join-Path $Results 'ps51-session-logs'), '-RunTag', ($RunTag + 'p5'), '-Commit', $C, '-Tree', $Tree)))
            $src = Join-Path $BaseP5 ('out\' + $blk + '.json')
            if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $Results ('ps51-' + $blk + '.json')) -Force }
        }
        [void](Invoke-Logged 'E4. equality proof after (5.1 arm)' $Pwsh ($pf + @((Join-Path $Harness 'prove-equals-c.ps1')) + $eqArgs + @('-Label', 'ps51-after', '-JsonOut', (Join-Path $Results 'ps51-equality-after.json'))))
        $s51 = @()
        $s51 += Get-SessionRecords (Read-Json (Join-Path $Results 'ps51-m2.json')) 'small'
        $s51 += Get-SessionRecords (Read-Json (Join-Path $Results 'ps51-m4b.json')) 'large'
        $over51 = @($s51 | Where-Object { $_.unchecked -gt 1 })
        $max51 = $null
        if ($s51.Count) { $max51 = ($s51 | ForEach-Object { $_.unchecked } | Measure-Object -Maximum).Maximum }
        $v51 = 'INCONCLUSIVE'
        if ($s51.Count -ge 15) { if ($over51.Count -eq 0) { $v51 = 'PASS' } else { $v51 = 'FAIL' } }
        $p5 = [ordered]@{
            role = 'DISCLOSURE ONLY: one sample of ps_host = powershell with the hooks under pwsh, with block-boundary load readings only. Under ruling R12 of 2026-09-05 (R-F) T3 for this configuration is judged by t3-judge.ps1 on three t3-quiet-rerun.ps1 -PreferredHost powershell samples (tools/freeze/README.md); t3-judge.ps1 excludes this one, which has no continuous quiet-host record'
            host = ('hooks under pwsh ' + $pwshVer + '; daemon and PSES under powershell.exe ' + $ps51Ver); total_sessions = $s51.Count; sessions_over_one = $over51.Count
            hook_host = 'pwsh'; preferred_host = 'powershell'; supported = $true; session_logs = 'ps51-session-logs'  # T3B
            max_unchecked_per_session = $max51; per_session = $s51; verdict_if_it_were_judged = $v51
        }
        [System.IO.File]::WriteAllText((Join-Path $Results 't3-ps51.json'), ($p5 | ConvertTo-Json -Depth 6), $Utf8)
        Log ('T3 with ps_host = powershell, hooks under pwsh (disclosure): ' + $over51.Count + ' of ' + $s51.Count + ' sessions over one, max ' + $max51) 'OK'
    } else { Log 'staging for the 5.1 arm failed; the arm is recorded as not run' 'WARN' }
} else { Log 'E skipped by -SkipPs51Arm' 'WARN' }

# ----------------------------------------------------------------------------------------------- F. gates
if (-not $SkipGates) {
    [void](Invoke-Logged 'F. release gates (run-gates.ps1)' $Pwsh ($pf + @((Join-Path $Base273 'bin\run-gates.ps1'), '-Commit', $C, '-Repo', $Wt)))
} else { Log 'F skipped by -SkipGates' 'WARN' }

# ----------------------------------------------------------------------------------------------- 4. collect
Log '4. collect' 'STEP'
try { Stop-Process -Id $script:Sampler.Id -Force -ErrorAction SilentlyContinue } catch { }
Stop-OwnProcesses
$cpu = @(); $ag = @(); $pr = @()
if (Test-Path -LiteralPath $sampleFile) {
    foreach ($line in (Get-Content -LiteralPath $sampleFile)) {
        $q = $line -split ','
        if ($q.Count -ge 4 -and $q[1] -match '^[0-9.]+$') { $cpu += [double]$q[1]; $ag += [int]$q[2]; $pr += [int]$q[3] }
    }
}
$cpuMed = Get-Median $cpu
$cpuP95 = $null; $agMax = $null; $prMin = $null; $prMax = $null
if ($cpu.Count) { $sorted = @($cpu | Sort-Object); $cpuP95 = [double]$sorted[[int][math]::Ceiling(0.95 * $sorted.Count) - 1] }
if ($ag.Count) { $agMax = ($ag | Measure-Object -Maximum).Maximum }
if ($pr.Count) { $prMin = ($pr | Measure-Object -Minimum).Minimum; $prMax = ($pr | Measure-Object -Maximum).Maximum }
$freezeCompliant = ($cpu.Count -gt 0 -and $cpuMed -le 35 -and $agMax -le 0)

# raw outputs of B, C, D, F (names do not collide with t3-* and ps51-*)
foreach ($fi in @(Get-ChildItem -LiteralPath (Join-Path $Base273 'out') -File -ErrorAction SilentlyContinue)) {
    if ($fi.Extension -in @('.json', '.log', '.txt', '.csv', '.ps1')) { Copy-Item -LiteralPath $fi.FullName -Destination (Join-Path $Results $fi.Name) -Force }
}
$slo = Read-Json (Join-Path $Results 'slo-regression.json')
$gates = Read-Json (Join-Path $Results 'gate-summary.json')
$sec = Read-Json (Join-Path $Results 'security-gate.json')
$sloRows = @()
if ($null -ne $slo) { foreach ($r in @($slo.slo_table)) { $sloRows += [ordered]@{ id = $r.id; verdict = $r.verdict; measured = $r.measured } } }
$t3Final = 'MISSED'
if ([string]$t3.t3.verdict -eq 'PASS') { $t3Final = 'MET' }
$summary = [ordered]@{
    release = ('powershell-lsp v' + $Version)
    c = $C
    measured_from = $Started.ToString('o')
    measured_to = (Get-Date).ToString('o')
    rulings = @('T3: measure at freeze, disclose (Mike Andersen, 2026-12-07)', 'Freeze main at C; T3 judged on the PowerShell 7 host, Windows PowerShell 5.1 disclosed; evidence written by hub dispatch REL6E (Mike Andersen, 2026-12-16)')
    host = [ordered]@{
        os = ([string]$os.Caption + ' ' + [string]$os.Version)
        cpu = [string](Get-CimInstance Win32_Processor | Select-Object -First 1).Name
        ram_gib = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        last_boot = $os.LastBootUpTime.ToString('o'); uptime_hours_at_start = $upH
        powershell_7 = $pwshVer; windows_powershell = $ps51Ver
        pses_pin = $PsesPin; pssa_pin = $PssaPin; live_markers = @($rootMarkers + $pssaMarkers)
    }
    t3_of_record = [ordered]@{
        source = 'results/t3-quiet-rerun.json (PowerShell 7 daemon host, as ratified)'
        verdict = [string]$t3.t3.verdict; standing = $t3Final
        sessions = $t3.t3.total_sessions; sessions_over_one = $t3.t3.sessions_over_one; max_unchecked = $t3.t3.max_unchecked_per_session
        quiescence_compliant = $t3.quiescence.COMPLIANT
        rendered_by = $(if ($t3.PSObject.Properties['rendered_from']) { 't3-render-result.ps1 from the run''s raw outputs (t3-quiet-rerun.ps1 ended without a verdict after measuring)' } else { 't3-quiet-rerun.ps1' })
    }
    t3_second_sample = 'run-quant m2 and m4b (results/m2.json, m4b.json) are a second 15-session PowerShell 7 sample on the same quiet host; slo-regression.json judges T3 on it. Both are disclosed; the verdict of record is t3-quiet-rerun, as at v1.33.0.'
    t3_ps51_disclosure = $p5
    slo_table = $sloRows
    security_gate_verdict = $(if ($null -ne $sec -and $sec.PSObject.Properties['verdict']) { $sec.verdict } else { $null })
    gates = $gates
    freeze_quiescence = [ordered]@{
        bar = 'CPU median <= 35%, agent (claude/node/codex) processes 0, sampled every 5 s across the whole freeze'
        samples = $cpu.Count; cpu_median = $cpuMed; cpu_p95_nearest_rank = $cpuP95
        agent_procs_max = $agMax; total_procs_min = $prMin; total_procs_max = $prMax; COMPLIANT = $freezeCompliant
    }
    steps = $Steps
    next = ('REL6E (documents-only hub dispatch): copy this bundle into evidence/v' + $Version + ' with a README, add the Standing at v' + $Version + ' block to SLO-BASELINES.md, and state T3 MET or MISSED in the ' + $Version + ' CHANGELOG summary; then verify-cprime on its merge.')
}
[System.IO.File]::WriteAllText((Join-Path $Results 'rel6-summary.json'), ($summary | ConvertTo-Json -Depth 10), $Utf8)

# this run's log, and in a resume the first run's log, go into the bundle
if ($ResumeRenderA) {
    $prev = @(Get-ChildItem -LiteralPath (Split-Path -Parent $OutDir) -Directory -Filter 'REL6-freeze-*' | Where-Object { $_.FullName -ne $OutDir -and (Test-Path -LiteralPath (Join-Path $_.FullName 'rel6-run.log')) } | Sort-Object Name -Descending | Select-Object -First 1)
    if ($prev.Count -eq 1) { Copy-Item -LiteralPath (Join-Path $prev[0].FullName 'rel6-run.log') -Destination (Join-Path $Results 'rel6-run-part1.log') -Force; Log ('first run''s log copied from ' + $prev[0].Name) }
}
Copy-Item -LiteralPath $LogFile -Destination (Join-Path $Results $(if ($ResumeRenderA) { 'rel6-run-part2.log' } else { 'rel6-run.log' })) -Force

# LF line endings for text results (the repository is LF-tracked), then SHA256SUMS over the bundle
foreach ($fi in @(Get-ChildItem -LiteralPath $Bundle -Recurse -File | Where-Object { $_.Extension -in @('.json', '.log', '.txt', '.csv', '.ps1', '.md') })) {
    $t = [System.IO.File]::ReadAllText($fi.FullName) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($fi.FullName, $t, $Utf8)
}
$rows = @()
foreach ($fi in (Get-ChildItem -LiteralPath $Bundle -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | Sort-Object FullName)) {
    $rel = $fi.FullName.Substring($Bundle.Length + 1).Replace('\', '/')
    $rows += ((Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256).Hash.ToLower() + '  ' + $rel)
}
$rows = @($rows | Sort-Object { ($_ -split '  ', 2)[1] })
[System.IO.File]::WriteAllText((Join-Path $Bundle 'SHA256SUMS.txt'), (($rows -join "`n") + "`n"), $Utf8)

# copy out, manifest, zip
$copy = Join-Path $OutDir ('evidence-v' + $Version)
Copy-Item -LiteralPath $Bundle -Destination $copy -Recurse
$man = foreach ($fi in (Get-ChildItem -LiteralPath $OutDir -Recurse -File | Sort-Object FullName)) {
    [pscustomobject]@{ File = $fi.FullName.Substring($OutDir.Length + 1); Bytes = $fi.Length; SHA256 = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256).Hash }
}
$man | Export-Csv -LiteralPath (Join-Path $OutDir 'manifest.csv') -NoTypeInformation -Encoding UTF8
$zip = $OutDir + '.zip'
Compress-Archive -LiteralPath $OutDir -DestinationPath $zip

Write-Host ''
Write-Host '======================================================================' -ForegroundColor Cyan
Write-Host (' REL6 FREEZE DONE -- powershell-lsp v' + $Version + ' at C = ' + $CShort) -ForegroundColor Cyan
Write-Host '======================================================================' -ForegroundColor Cyan
Write-Host ('  T3 of record (PowerShell 7) : ' + $t3Final + '  (' + $t3.t3.sessions_over_one + ' of ' + $t3.t3.total_sessions + ' sessions over one; quiescence compliant ' + $t3.quiescence.COMPLIANT + ')')
if ($null -ne $p5) { Write-Host ('  T3 under 5.1 (disclosed)    : ' + $p5.sessions_over_one + ' of ' + $p5.total_sessions + ' sessions over one') }
foreach ($r in $sloRows) { Write-Host ('  ' + $r.id + '  ' + $r.verdict + '  ' + $r.measured) }
Write-Host ('  whole-freeze quiescence     : compliant ' + $freezeCompliant + ' (CPU median ' + $cpuMed + '%, agent procs max ' + $agMax + ')')
foreach ($s in $Steps) { if ([int]$s.exit -ne 0) { Write-Host ('  step with non-zero exit     : ' + $s.step + ' (exit ' + $s.exit + ')') -ForegroundColor Yellow } }
Write-Host ''
Write-Host '  Step A printed one sample''s own reading and advice; the T3 verdict under ruling R12 of 2026-09-05 (R-F) is t3-judge.ps1''s (tools/freeze/README.md).' -ForegroundColor Yellow  # T3B
Write-Host '  The evidence goes in through the REL6E dispatch. Upload this zip to Strategic-Claude:'
Write-Host ('  ' + $zip)
Write-Host ('  SHA256: ' + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)
Write-Host ('  The bundle also stays in ' + $Bundle + ' (untracked, in the freeze worktree).')
exit 0
