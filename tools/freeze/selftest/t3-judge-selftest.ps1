#Requires -Version 5.1
<#
    t3-judge-selftest.ps1 -- the self-test of t3-judge.ps1 (dispatch 000334, ruling T3B-R2). ASCII only. It never
    measures and starts no daemon or PSES: it runs the judge over synthetic T3 results and asserts each verdict.

    THE FIXTURES are t3-judge-fixtures\<sample>\, one folder per synthetic sample, in the shapes the harness writes:
    m2.json and m4b.json as measure.ps1 writes blocks m2 and m4b, and t3-quiet-rerun.json as t3-quiet-rerun.ps1 writes
    it, or t3-render.json as t3-render-result.ps1 writes it. They carry only what the judge reads. This script defines
    them (New-SampleSpec, below) and generates them: -Regenerate rewrites the folder, and every run first generates them
    again in a scratch folder and requires the committed files to be byte-identical, so a fixture cannot drift from its
    definition here.

    A synthetic sample, unless its definition says otherwise: commit 1111...; the hooks under pwsh and ps_host = pwsh;
    10 small-file sessions, each NOT checked on edit 1, checked on edit 2 and on the 3 edits after it; 5 large-file
    sessions, each NOT checked on edit 1 and checked on edits 2 to 15; a continuous quiet record that met the bar
    (100 samples, CPU median 17% against 35%, no agent process). Its definition can make one small-file session over
    one (NOT checked on edits 1 and 2) or late (NOT checked on edits 1 and 4), fail the bar (CPU median 41%), drop the
    quiet record (block-boundary load readings only), change the commit or the configuration, give the record a
    per-session count the block does not have, or write the blocks as before dispatch 000334 (no configuration fields,
    and small-file sessions that end at their first checked edit).

    THE CASES are the inbox's (dispatch 000334) and the judge's other refusals and rules:
      01 0 of 45 over one MET          02 1 of 45 MET                      03 2 of 45 MISSED
      04 1 of 45 with one late NOT-checked edit MISSED                    05 44 compliant, 0 over one INSUFFICIENT
      06 30 compliant with 2 over one MISSED                              07 one sample non-compliant and excluded,
                                                                             leaving 30, INSUFFICIENT
      08 mixed commits REFUSED         09 hook_host powershell NOT-JUDGED  10 mixed configurations REFUSED
      11 ps_host = powershell with the hooks under pwsh, 0 of 45, MET     12 the same folder twice REFUSED
      13 a copy of a sample in another folder REFUSED                     14 no continuous record, excluded,
                                                                             INSUFFICIENT
      15 small-file sessions that end at the first checked edit cannot show the cold-start clause: 45 judged,
         35 count, INSUFFICIENT
      16 a quiet record whose per-session count disagrees with its block REFUSED
      17 2 over one among 75 MISSED (more sessions do not rescue a miss)
    Each case asserts the judge's exit code and verdict and the counts that decide it; three also assert the
    information-only Clopper-Pearson bound against the figures of docs/roadmap-ii/T3-COLD-START-FINDINGS.md section 5.4.

    -MutationControl also proves the fixtures discriminate. In the scratch folder it makes two mutants of the judge from
    a copy, each one line changed and never committed: the over-one threshold raised from 1 to 2, which must make case
    03 (2 of 45) read MET, and the late clause dropped, which must make case 04 (1 of 45 with a late edit) read MET.

    It exits 0 only when every assertion passes and at least the expected number ran; 1 otherwise.

    RUN IT LIKE THIS, on PowerShell 7 and on Windows PowerShell 5.1:
        pwsh -NoLogo -NoProfile -File tools\freeze\selftest\t3-judge-selftest.ps1 -Work <scratch folder> -MutationControl
        powershell -NoLogo -NoProfile -File tools\freeze\selftest\t3-judge-selftest.ps1 -Work <scratch folder> -MutationControl
#>

[CmdletBinding()]
param(
    [string] $Judge = '',
    [Parameter(Mandatory = $true)][string] $Work,
    [switch] $Regenerate,
    [switch] $MutationControl
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Judge)) { $Judge = Join-Path (Split-Path -Parent $PSScriptRoot) 't3-judge.ps1' }
$Judge = (Resolve-Path -LiteralPath $Judge).ProviderPath
$Work = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Work)
New-Item -ItemType Directory -Path $Work -Force | Out-Null
$Fixtures = Join-Path $PSScriptRoot 't3-judge-fixtures'
$Utf8 = New-Object System.Text.UTF8Encoding($false)

# ------------------------------------------------------------------ the synthetic samples
$C1 = '1111111111111111111111111111111111111111'
$C2 = '2222222222222222222222222222222222222222'

function New-SampleSpec([string] $Name, [hashtable] $With) {
    $s = [ordered]@{
        name = $Name; commit = $C1; hook = 'pwsh'; pref = 'pwsh'; legacy = $false; record = 'quiet-rerun'
        compliant = $true; small = 10; large = 5; over = 0; late = 0; mismatch = 0
    }
    foreach ($k in $With.Keys) { $s[$k] = $With[$k] }
    return $s
}

$Specs = @(
    (New-SampleSpec 'clean-1' @{}),
    (New-SampleSpec 'clean-2' @{}),
    (New-SampleSpec 'clean-3' @{ record = 'render' }),
    (New-SampleSpec 'over-1' @{ over = 5 }),
    (New-SampleSpec 'over-2' @{ over = 2 }),
    (New-SampleSpec 'late-1' @{ late = 7 }),
    (New-SampleSpec 'short-1' @{ small = 9 }),
    (New-SampleSpec 'quiet-fail-1' @{ compliant = $false }),
    (New-SampleSpec 'no-record-1' @{ record = 'none' }),
    (New-SampleSpec 'commit2-1' @{ commit = $C2 }),
    (New-SampleSpec 'pref-ps-1' @{ pref = 'powershell' }),
    (New-SampleSpec 'pref-ps-2' @{ pref = 'powershell' }),
    (New-SampleSpec 'pref-ps-3' @{ pref = 'powershell'; record = 'render' }),
    (New-SampleSpec 'hooks-ps-1' @{ hook = 'powershell'; pref = 'powershell' }),
    (New-SampleSpec 'hooks-ps-2' @{ hook = 'powershell'; pref = 'powershell' }),
    (New-SampleSpec 'hooks-ps-3' @{ hook = 'powershell'; pref = 'powershell' }),
    (New-SampleSpec 'legacy-1' @{ legacy = $true; record = 'render' }),
    (New-SampleSpec 'mismatch-1' @{ mismatch = 3 })
)

function Get-Stamp([int] $SampleIndex, [int] $Minute) {
    # A distinct start time for every synthetic session: each sample gets its own hour.
    $h = 8 + $SampleIndex
    return ('2026-12-20T' + $h.ToString('00') + ':' + $Minute.ToString('00') + ':00.0000000-05:00')
}

function Get-Pattern($Spec, [string] $Fixture, [int] $I) {
    # $true = checked, per edit in order.
    if ($Fixture -eq 'large') { return @(@($false) + @(1..14 | ForEach-Object { $true })) }
    if ($Spec.legacy) { return @($false, $true) }
    if ($Spec.over -eq $I) { return @($false, $false, $true, $true, $true, $true) }
    if ($Spec.late -eq $I) { return @($false, $true, $true, $false, $true) }
    return @($false, $true, $true, $true, $true)
}

function New-SessionRecord($Spec, [int] $SampleIndex, [string] $Fixture, [int] $I) {
    $pattern = @(Get-Pattern $Spec $Fixture $I)
    $detail = @(); $n = 0; $first = 0; $after = 0; $late = 0; $nc = 0
    foreach ($c in $pattern) {
        $n++
        if ($Fixture -eq 'small') { $detail += [ordered]@{ n = $n; checked = $c; notChecked = (-not $c) } }
        else { $detail += [ordered]@{ checked = $c; notChecked = (-not $c) } }
        if (-not $c) { $nc++ }
        if ($first -eq 0) { if ($c) { $first = $n } } else { $after++; if (-not $c) { $late++ } }
    }
    if ($Fixture -eq 'small') {
        $r = [ordered]@{ i = $I; edits = $first; unchecked = $nc; sid = ('m2-st' + $SampleIndex + '-' + $I); startedAt = (Get-Stamp $SampleIndex $I) }
        $r['editDetail'] = $detail
        if (-not $Spec.legacy) { $r['editsAfterFirstChecked'] = $after; $r['late'] = $late }
        return $r
    }
    $r = [ordered]@{ i = $I; converged = $true; convergeAtEdit = $first; attempts = $pattern.Count; unchecked = $nc
                     sid = ('m4b-st' + $SampleIndex + '-' + $I); startedAt = (Get-Stamp $SampleIndex (20 + $I)) }
    $r['editDetail'] = $detail
    return $r
}

function Add-Configuration($Target, $Spec) {
    if ($Spec.legacy) { return }
    $Target['hook_host'] = $Spec.hook; $Target['preferred_host'] = $Spec.pref; $Target['supported'] = ($Spec.hook -eq 'pwsh')
}

function Get-HostField($Spec) {
    if ($Spec.hook -eq 'pwsh') { return 'pwsh 7.6.11' }
    return 'powershell 5.1.26100.10248'
}

function New-SampleFiles($Spec, [int] $SampleIndex) {
    # Returns an ordered map of file name -> object.
    $small = @(); $large = @()
    for ($i = 1; $i -le $Spec.small; $i++) { $small += (New-SessionRecord $Spec $SampleIndex 'small' $i) }
    for ($i = 1; $i -le $Spec.large; $i++) { $large += (New-SessionRecord $Spec $SampleIndex 'large' $i) }

    $m2 = [ordered]@{ block = 'M2 cold start to first-analysis-ready'; commit = $Spec.commit; tree = 'selftest'; host = (Get-HostField $Spec) }
    Add-Configuration $m2 $Spec
    if (-not $Spec.legacy) { $m2['edits_after_first_checked'] = 3 }
    $m2['attempted'] = $small.Count; $m2['converged'] = $small.Count; $m2['sessions'] = $small
    $m2['load_before'] = [ordered]@{ cpu_median = 3 }; $m2['load_after'] = [ordered]@{ cpu_median = 4 }

    $m4b = [ordered]@{ block = 'M4b large-file convergence (primary figure) + M4 large-file settle latency'; commit = $Spec.commit; tree = 'selftest'; host = (Get-HostField $Spec) }
    Add-Configuration $m4b $Spec
    $m4b['sessions'] = $large.Count; $m4b['converged'] = $large.Count; $m4b['attempt_cap_each'] = 15; $m4b['per_session'] = $large
    $m4b['load_before'] = [ordered]@{ cpu_median = 2 }; $m4b['load_after'] = [ordered]@{ cpu_median = 5 }

    $files = [ordered]@{ 'm2.json' = $m2; 'm4b.json' = $m4b }
    if ($Spec.record -eq 'none') { return $files }

    $per = @()
    foreach ($s in $small) {
        $u = [int]$s['unchecked']
        if ($Spec.mismatch -eq [int]$s['i']) { $u++ }
        $per += [ordered]@{ fixture = 'small'; i = $s['i']; unchecked = $u }
    }
    foreach ($s in $large) { $per += [ordered]@{ fixture = 'large'; i = $s['i']; unchecked = [int]$s['unchecked'] } }
    $over = @($per | Where-Object { $_['unchecked'] -gt 1 }).Count
    $t3 = [ordered]@{ total_sessions = $per.Count; sessions_over_one = $over; per_session = $per }
    if ($over -eq 0) { $t3['verdict'] = 'PASS' } else { $t3['verdict'] = 'FAIL' }
    $cpu = 17
    if (-not $Spec.compliant) { $cpu = 41 }
    if ($Spec.record -eq 'render') {
        $rec = [ordered]@{
            gate = 'T3 quiet-host re-run -- the compliant measurement the freeze deferred'; commit = $Spec.commit; version = '0.0.0'
            rendered_at = (Get-Stamp $SampleIndex 59); rendered_from = 'the completed run raw outputs, not measured again (self-test fixture)'
            quiescence = [ordered]@{ bar_cpu_median_pct = 35; bar_agent_procs = 0; samples = 100; sampled_continuously_every_5s = $true
                                     cpu_median = $cpu; agent_procs_max = 0; COMPLIANT = $Spec.compliant }
            t3 = $t3
        }
        $files['t3-render.json'] = $rec
        return $files
    }
    $rec = [ordered]@{ gate = 'T3 quiet-host re-run (the compliant measurement the freeze deferred)'; commit = $Spec.commit; version = '0.0.0'
                       measured_at = (Get-Stamp $SampleIndex 59) }
    Add-Configuration $rec $Spec
    if (-not $Spec.legacy) { $rec['session_logs'] = 't3-session-logs' }
    $rec['quiescence'] = [ordered]@{ bar_cpu_median_pct = 35; bar_agent_procs = 0; preflight_met = $true; during_run_samples = 100
                                      during_run_cpu_median = $cpu; during_run_agent_procs_max = 0; sampled_continuously = $true
                                      gate_overridden = $false; COMPLIANT = $Spec.compliant }
    $rec['t3'] = $t3
    $rec['run_failure'] = $null
    $files['t3-quiet-rerun.json'] = $rec
    return $files
}

function Write-Fixtures([string] $Dest) {
    if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Recurse -Force }
    $idx = 0
    foreach ($spec in $Specs) {
        $idx++
        $dir = Join-Path $Dest $spec.name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $files = New-SampleFiles $spec $idx
        foreach ($name in $files.Keys) {
            $text = ConvertTo-Json -InputObject $files[$name] -Depth 10 -Compress
            [System.IO.File]::WriteAllText((Join-Path $dir $name), ($text + "`n"), $Utf8)
        }
    }
}

# ------------------------------------------------------------------ assertions
$script:Pass = 0; $script:Fail = 0
function Assert-That([string] $What, [bool] $Ok, [string] $Seen) {
    if ($Ok) { $script:Pass++; Write-Host ('PASS ' + $What + ' -- ' + $Seen) }
    else { $script:Fail++; Write-Host ('FAIL ' + $What + ' -- ' + $Seen) }
}

function Get-JsonPath($o, [string] $Path) {
    $cur = $o
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $cur) { return $null }
        $p = $cur.PSObject.Properties[$part]
        if ($null -eq $p) { return $null }
        $cur = $p.Value
    }
    return $cur
}

if ($Regenerate) {
    Write-Fixtures $Fixtures
    Write-Host ('regenerated ' + @($Specs).Count + ' samples in ' + $Fixtures)
    exit 0
}

# The committed fixtures are exactly what the definitions above generate.
$fresh = Join-Path $Work 'fixtures-generated'
Write-Fixtures $fresh
$a = @(Get-ChildItem -LiteralPath $Fixtures -Recurse -File | ForEach-Object { $_.FullName.Substring($Fixtures.Length + 1) } | Sort-Object)
$b = @(Get-ChildItem -LiteralPath $fresh -Recurse -File | ForEach-Object { $_.FullName.Substring($fresh.Length + 1) } | Sort-Object)
$same = (($a -join '|') -ceq ($b -join '|'))
$diffs = @()
if ($same) {
    foreach ($rel in $a) {
        $x = (Get-FileHash -LiteralPath (Join-Path $Fixtures $rel) -Algorithm SHA256).Hash
        $y = (Get-FileHash -LiteralPath (Join-Path $fresh $rel) -Algorithm SHA256).Hash
        if ($x -ne $y) { $diffs += $rel }
    }
}
Assert-That 'the committed fixtures are the generated ones, byte for byte' ($same -and $diffs.Count -eq 0 -and $a.Count -ge 50) ('' + $a.Count + ' committed, ' + $b.Count + ' generated, differing: ' + ($diffs -join ', '))

# ------------------------------------------------------------------ the cases
$copyOfClean1 = Join-Path $Work 'copy-of-clean-1'
if (Test-Path -LiteralPath $copyOfClean1) { Remove-Item -LiteralPath $copyOfClean1 -Recurse -Force }
Copy-Item -LiteralPath (Join-Path $Fixtures 'clean-1') -Destination $copyOfClean1 -Recurse

$Cases = @(
    [ordered]@{ id = '01'; title = '0 of 45 over one'; samples = @('clean-1', 'clean-2', 'clean-3'); verdict = 'MET'; exit = 0
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 0; 'totals.sessions_late' = 0; 'totals.samples_compliant' = 3 }; cp = 0.0787 },
    [ordered]@{ id = '02'; title = '1 of 45 over one'; samples = @('over-1', 'clean-2', 'clean-3'); verdict = 'MET'; exit = 0
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 1 } },
    [ordered]@{ id = '03'; title = '2 of 45 over one'; samples = @('over-1', 'over-2', 'clean-3'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 2; 'totals.sessions_late' = 0 }; cp = 0.1515 },
    [ordered]@{ id = '04'; title = '1 of 45 over one, with one late NOT-checked edit'; samples = @('late-1', 'clean-2', 'clean-3'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 1; 'totals.sessions_late' = 1 } },
    [ordered]@{ id = '05'; title = '44 compliant sessions, 0 over one'; samples = @('clean-1', 'clean-2', 'short-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.sessions_judged' = 44; 'totals.sessions_over_one' = 0; 'missing_sessions' = 1; 'missing_samples' = 0 } },
    [ordered]@{ id = '06'; title = '30 compliant sessions, 2 over one'; samples = @('over-1', 'over-2'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 30; 'totals.sessions_over_one' = 2 }; cp = 0.2207 },
    [ordered]@{ id = '07'; title = 'one sample non-compliant and excluded, leaving 30'; samples = @('clean-1', 'clean-2', 'quiet-fail-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2; 'totals.sessions_judged' = 30; 'missing_sessions' = 15; 'missing_samples' = 1 }
                excluded = 'quiet-fail-1'; excluded_match = 'CPU median 41' },
    [ordered]@{ id = '08'; title = 'samples from different commits'; samples = @('clean-1', 'clean-2', 'commit2-1'); verdict = 'REFUSED'; exit = 2
                reason_match = 'different commits' },
    [ordered]@{ id = '09'; title = 'hooks under powershell (hook_host powershell)'; samples = @('hooks-ps-1', 'hooks-ps-2', 'hooks-ps-3'); verdict = 'NOT-JUDGED'; exit = 4
                facts = [ordered]@{ 'configuration.hook_host' = 'powershell'; 'configuration.supported' = $false } },
    [ordered]@{ id = '10'; title = 'samples of different configurations'; samples = @('clean-1', 'clean-2', 'pref-ps-1'); verdict = 'REFUSED'; exit = 2
                reason_match = 'different configurations' },
    [ordered]@{ id = '11'; title = 'ps_host = powershell with the hooks under pwsh, 0 of 45'; samples = @('pref-ps-1', 'pref-ps-2', 'pref-ps-3'); verdict = 'MET'; exit = 0
                facts = [ordered]@{ 'configuration.hook_host' = 'pwsh'; 'configuration.preferred_host' = 'powershell'; 'configuration.supported' = $true; 'totals.sessions_judged' = 45 } },
    [ordered]@{ id = '12'; title = 'the same folder given twice'; samples = @('clean-1', 'clean-1', 'clean-2'); verdict = 'REFUSED'; exit = 2
                reason_match = 'given twice' },
    [ordered]@{ id = '13'; title = 'a copy of a sample under another folder'; samples = @('clean-1', $copyOfClean1, 'clean-2'); verdict = 'REFUSED'; exit = 2
                reason_match = 'same block file' },
    [ordered]@{ id = '14'; title = 'a sample with no continuous quiet record'; samples = @('clean-1', 'clean-2', 'no-record-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2; 'missing_sessions' = 15 }; excluded = 'no-record-1'; excluded_match = 'block-boundary load readings only' },
    [ordered]@{ id = '15'; title = 'small-file sessions that end at their first checked edit'; samples = @('clean-1', 'clean-2', 'legacy-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_showing_cold_start_clause' = 35; 'missing_sessions' = 10; 'missing_samples' = 0 } },
    [ordered]@{ id = '16'; title = 'a quiet record that disagrees with its block'; samples = @('mismatch-1', 'clean-2', 'clean-3'); verdict = 'REFUSED'; exit = 2
                reason_match = 'NOT-checked edits, the block' },
    [ordered]@{ id = '17'; title = '2 over one among 75 sessions'; samples = @('over-1', 'over-2', 'clean-1', 'clean-2', 'clean-3'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 75; 'totals.sessions_over_one' = 2 }; cp = 0.0930 }
)

function Invoke-Judge([string] $JudgePath, $Case, [string] $Tag) {
    $folders = @()
    foreach ($s in $Case.samples) {
        if ([System.IO.Path]::IsPathRooted($s)) { $folders += $s } else { $folders += (Join-Path $Fixtures $s) }
    }
    $jsonOut = Join-Path $Work ('case-' + $Case.id + $Tag + '.json')
    $textOut = Join-Path $Work ('case-' + $Case.id + $Tag + '.txt')
    $lines = & $JudgePath -Sample $folders -JsonOut $jsonOut 6>&1 | ForEach-Object { [string]$_ }
    $rc = $LASTEXITCODE
    [System.IO.File]::WriteAllText($textOut, ((@($lines) -join "`n") + "`n"), $Utf8)
    $r = $null
    if (Test-Path -LiteralPath $jsonOut) { $r = [System.IO.File]::ReadAllText($jsonOut) | ConvertFrom-Json }
    return [pscustomobject]@{ Exit = $rc; Result = $r }
}

foreach ($case in $Cases) {
    $label = 'case ' + $case.id + ' (' + $case.title + ')'
    $run = Invoke-Judge $Judge $case ''
    $v = $null
    if ($null -ne $run.Result) { $v = [string]$run.Result.verdict }
    Assert-That ($label + ': verdict ' + $case.verdict + ', exit ' + $case.exit) ($v -ceq $case.verdict -and $run.Exit -eq $case.exit) ('verdict ' + $v + ', exit ' + $run.Exit)
    if ($case.Contains('facts')) {
        foreach ($k in $case.facts.Keys) {
            $got = Get-JsonPath $run.Result $k
            $want = $case.facts[$k]
            $ok = ($null -ne $got -and ([string]$got) -ceq ([string]$want))
            Assert-That ($label + ': ' + $k + ' = ' + [string]$want) $ok ([string]$got)
        }
    }
    if ($case.Contains('cp')) {
        $got = Get-JsonPath $run.Result 'totals.over_one_rate_cp95_upper'
        $ok = ($null -ne $got -and [math]::Abs([double]$got - [double]$case.cp) -lt 0.0001)
        Assert-That ($label + ': Clopper-Pearson upper bound ' + $case.cp + ' (T3-COLD-START-FINDINGS.md 5.4)') $ok ([string]$got)
    }
    if ($case.Contains('reason_match')) {
        $reason = [string](Get-JsonPath $run.Result 'reason')
        Assert-That ($label + ': the refusal names "' + $case.reason_match + '"') ($reason.Contains($case.reason_match)) $reason
    }
    if ($case.Contains('excluded')) {
        $smp = @(@(Get-JsonPath $run.Result 'samples') | Where-Object { $_.label -eq $case.excluded })
        $why = ''
        if ($smp.Count -eq 1) { $why = (@($smp[0].excluded_because) -join '; ') }
        Assert-That ($label + ': ' + $case.excluded + ' is excluded because "' + $case.excluded_match + '"') ($smp.Count -eq 1 -and $smp[0].compliant -eq $false -and $why.Contains($case.excluded_match)) $why
    }
}

# ------------------------------------------------------------------ the mutation control
$expected = 65
if ($MutationControl) {
    $expected += 4
    $src = [System.IO.File]::ReadAllText($Judge)
    $mutants = @(
        [ordered]@{ name = 'threshold-2'; old = '$MaxSessionsOverOne = 1'; new = '$MaxSessionsOverOne = 2'; case = '03' },
        [ordered]@{ name = 'no-late-clause'; old = '$missedByLate = ($lateSessions -ge 1)'; new = '$missedByLate = $false'; case = '04' }
    )
    foreach ($m in $mutants) {
        $count = ([regex]::Matches($src, [regex]::Escape($m.old))).Count
        $mutPath = Join-Path $Work ('t3-judge-mutant-' + $m.name + '.ps1')
        $text = $src.Replace($m.old, $m.new)
        [System.IO.File]::WriteAllText($mutPath, $text, $Utf8)
        $origLines = $src -split "`n"; $mutLines = $text -split "`n"
        $changed = 0
        if ($origLines.Count -eq $mutLines.Count) { for ($i = 0; $i -lt $origLines.Count; $i++) { if ($origLines[$i] -cne $mutLines[$i]) { $changed++ } } } else { $changed = -1 }
        Assert-That ('mutant ' + $m.name + ': made from a copy, exactly one line changed') ($count -eq 1 -and $changed -eq 1) ('anchor found ' + $count + ' time(s), ' + $changed + ' line(s) changed')
        $case = @($Cases | Where-Object { $_.id -eq $m.case })[0]
        $run = Invoke-Judge $mutPath $case ('-mutant-' + $m.name)
        $v = $null
        if ($null -ne $run.Result) { $v = [string]$run.Result.verdict }
        Assert-That ('mutant ' + $m.name + ': case ' + $m.case + ' reads MET (the unmutated judge reads MISSED)') ($v -ceq 'MET' -and $run.Exit -eq 0) ('verdict ' + $v + ', exit ' + $run.Exit)
    }
}

Write-Host ('t3-judge self-test on PowerShell ' + $PSVersionTable.PSVersion + ': ' + $script:Pass + ' passed, ' + $script:Fail + ' failed (at least ' + $expected + ' expected)')
if ($script:Fail -eq 0 -and $script:Pass -ge $expected) { exit 0 }
exit 1
