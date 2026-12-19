#Requires -Version 5.1
<#
    t3-judge-selftest.ps1 -- the self-test of t3-judge.ps1 (dispatch 000334, ruling T3B-R2). ASCII only. It never
    measures and starts no daemon or PSES: it runs the judge over synthetic T3 results and asserts each verdict.

    THE FIXTURES are t3-judge-fixtures\<sample>\, one folder per synthetic sample, in the shapes the harness writes:
    m2.json and m4b.json as measure.ps1 writes blocks m2 and m4b, and t3-quiet-rerun.json as t3-quiet-rerun.ps1 writes
    it, or t3-render.json as t3-render-result.ps1 writes it. They carry only what the judge reads. This script defines
    them (New-SampleSpec, below) and generates them: -Regenerate rewrites the folder, and every run first generates them
    again in a scratch folder and requires the committed files to be byte-identical, so a fixture cannot drift from its
    definition here. The samples the later cases need -- variants of the committed ones, and the ledger cases' folders
    -- it generates into the scratch folder at every run, from the same definitions or by editing generated text.

    A synthetic sample, unless its definition says otherwise: commit 1111...; the hooks under pwsh and ps_host = pwsh;
    10 small-file sessions, each NOT checked on edit 1, checked on edit 2 and on the 3 edits after it; 5 large-file
    sessions, each NOT checked on edit 1 and checked on edits 2 to 15; a continuous quiet record that met the bar (a
    60 s pre-flight, 100 load samples no more than 6 s apart, CPU median 17% against 35%, no agent process) and whose
    sampling window spans every session. Its definition can make one small-file session over one (NOT checked on edits
    1 and 2) or late (NOT checked on edits 1 and 4), fail the bar (CPU median 41%), relax the record's own bar, widen
    the gap between load samples, drop the quiet record (block-boundary load readings only), move the record's window
    away from the sessions or drop it, change the commit, the configuration or the number of sessions, give the record a
    per-session count the block does not have, name a ledger, or write the blocks as before dispatch 000334 (no
    configuration fields, and small-file sessions that end at their first checked edit).

    THE CASES -- the inbox's (dispatch 000334) first, then the judge's other rules and refusals:
      01 0 of 45 over one MET          02 1 of 45 MET                      03 2 of 45 MISSED
      04 1 of 45 with one late NOT-checked edit MISSED                    05 44 compliant, 0 over one INSUFFICIENT
      06 30 compliant with 2 over one MISSED                              07 one sample non-compliant and excluded,
                                                                             leaving 30, INSUFFICIENT
      08 mixed commits REFUSED         09 hook_host powershell NOT-JUDGED  10 mixed configurations REFUSED
      11 ps_host = powershell with the hooks under pwsh, 0 of 45, MET     12 the same folder twice REFUSED
      13 a copy of a sample in another folder REFUSED                     14 no continuous record, excluded
      15 small-file sessions that end at the first checked edit cannot show the cold-start clause: 45 judged,
         35 count, INSUFFICIENT
      16 a quiet record whose per-session count disagrees with its block REFUSED
      17 2 over one among 75 MISSED (more sessions do not rescue a miss)
      18 a quiet record whose window does not cover its sessions, excluded    19 a quiet record with no window, excluded
      20 a record whose own bar is relaxed (90% CPU against its bar of 95%), excluded; 21 the same in a render record
      22 a quiet record copied beside another run's blocks, given with its own sample, REFUSED
      23 the same copy given without its own sample: its window does not cover the borrowed sessions, excluded
      24 three samples of 43, 2 and 2 sessions: 47 compliant sessions but no full sample of 15, INSUFFICIENT
      25 a CPU median that is not a number, excluded                       26 COMPLIANT and preflight_met not booleans
      27 a field of the quiet record given twice, excluded                 28 a quiet record that is not JSON, REFUSED
      29 a block file wrapped in a JSON array, REFUSED on both hosts      30 a 45 s gap between load samples, excluded
      31 the samples of a ledger, every one given, MET                    32 a ledgered sample left out, REFUSED
      33 a ledger that is missing, REFUSED                                34 a given sample the ledger lacks, REFUSED
      35 a sample whose commit is abbreviated, REFUSED
      36 a ledger line whose commit is abbreviated, its sample left out, REFUSED (without the full-SHA rule it read MET)
    Each case asserts the judge's exit code and verdict and the counts or reasons that decide it; four also assert the
    information-only Clopper-Pearson bound against the figures of docs/roadmap-ii/T3-COLD-START-FINDINGS.md section 5.4.

    -MutationControl also proves the fixtures discriminate. In the scratch folder it makes three mutants of the judge
    from a copy, each one line changed and never committed: the over-one threshold raised from 1 to 2, which must make
    case 03 (2 of 45) read MET; the late clause dropped, which must make case 04 (1 of 45 with a late edit) read MET;
    and the full-SHA rule dropped, which must make case 36 (a ledger line whose commit is abbreviated) read MET.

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
        name = $Name; index = 0; commit = $C1; hook = 'pwsh'; pref = 'pwsh'; legacy = $false; record = 'quiet-rerun'
        compliant = $true; small = 10; large = 5; over = 0; late = 0; mismatch = 0; window = 'cover'
        cpu = 17; agents = 0; barCpu = 35; barAgents = 0; gap = 6; ledger = $false
    }
    foreach ($k in $With.Keys) { $s[$k] = $With[$k] }
    return $s
}

# The committed fixtures: index fixes each sample's hour, so every session has a time of its own.
$Specs = @(
    (New-SampleSpec 'clean-1' @{ index = 1 }),
    (New-SampleSpec 'clean-2' @{ index = 2 }),
    (New-SampleSpec 'clean-3' @{ index = 3; record = 'render' }),
    (New-SampleSpec 'over-1' @{ index = 4; over = 5 }),
    (New-SampleSpec 'over-2' @{ index = 5; over = 2 }),
    (New-SampleSpec 'late-1' @{ index = 6; late = 7 }),
    (New-SampleSpec 'short-1' @{ index = 7; small = 9 }),
    (New-SampleSpec 'quiet-fail-1' @{ index = 8; compliant = $false; cpu = 41 }),
    (New-SampleSpec 'no-record-1' @{ index = 9; record = 'none' }),
    (New-SampleSpec 'commit2-1' @{ index = 10; commit = $C2 }),
    (New-SampleSpec 'pref-ps-1' @{ index = 11; pref = 'powershell' }),
    (New-SampleSpec 'pref-ps-2' @{ index = 12; pref = 'powershell' }),
    (New-SampleSpec 'pref-ps-3' @{ index = 13; pref = 'powershell'; record = 'render' }),
    (New-SampleSpec 'hooks-ps-1' @{ index = 14; hook = 'powershell'; pref = 'powershell' }),
    (New-SampleSpec 'hooks-ps-2' @{ index = 15; hook = 'powershell'; pref = 'powershell' }),
    (New-SampleSpec 'hooks-ps-3' @{ index = 16; hook = 'powershell'; pref = 'powershell' }),
    (New-SampleSpec 'legacy-1' @{ index = 17; legacy = $true; record = 'render' }),
    (New-SampleSpec 'mismatch-1' @{ index = 18; mismatch = 3 }),
    (New-SampleSpec 'window-1' @{ index = 19; window = 'elsewhere' }),
    (New-SampleSpec 'no-window-1' @{ index = 20; window = 'none' })
)

# The samples generated into the scratch folder at every run.
$ExtraSpecs = @(
    (New-SampleSpec 'relaxed-1' @{ index = 31; cpu = 90; barCpu = 95; agents = 7; barAgents = 9 }),
    (New-SampleSpec 'relaxed-2' @{ index = 32; cpu = 90; barCpu = 95; agents = 7; barAgents = 9; record = 'render' }),
    (New-SampleSpec 'part-1' @{ index = 33; small = 40; large = 3 }),
    (New-SampleSpec 'part-2' @{ index = 34; small = 1; large = 1 }),
    (New-SampleSpec 'part-3' @{ index = 35; small = 1; large = 1 }),
    (New-SampleSpec 'gap-1' @{ index = 36; gap = 45 }),
    (New-SampleSpec 'text-1' @{ index = 37 }),
    (New-SampleSpec 'ledger-1' @{ index = 41; ledger = $true }),
    (New-SampleSpec 'ledger-2' @{ index = 42; ledger = $true }),
    (New-SampleSpec 'ledger-3' @{ index = 43; ledger = $true }),
    (New-SampleSpec 'ledger-over-1' @{ index = 44; ledger = $true; over = 4 })
)

function Get-Stamp([int] $SampleIndex, [int] $Minute, [int] $Second = 0) {
    # A distinct time for every synthetic session: each sample gets its own two hours from 08:00 on 2026-12-20, UTC-5.
    $t = (New-Object System.DateTime(2026, 12, 20, 8, 0, 0)).AddHours(2 * $SampleIndex).AddMinutes($Minute).AddSeconds($Second)
    return ($t.ToString('yyyy-MM-ddTHH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) + '.0000000-05:00')
}

function Get-RunWindow($Spec) {
    # The quiet record's sampling window: around every session (cover), an hour after them (elsewhere), or none.
    if ($Spec.window -eq 'none') { return $null }
    if ($Spec.window -eq 'elsewhere') { return [ordered]@{ first_sample = (Get-Stamp $Spec.index 70 30); last_sample = (Get-Stamp $Spec.index 110 0); span_minutes = 39.5 } }
    return [ordered]@{ first_sample = (Get-Stamp $Spec.index 0 30); last_sample = (Get-Stamp $Spec.index 60 0); span_minutes = 59.5 }
}

function Get-Pattern($Spec, [string] $Fixture, [int] $I) {
    # $true = checked, per edit in order.
    if ($Fixture -eq 'large') { return @(@($false) + @(1..14 | ForEach-Object { $true })) }
    if ($Spec.legacy) { return @($false, $true) }
    if ($Spec.over -eq $I) { return @($false, $false, $true, $true, $true, $true) }
    if ($Spec.late -eq $I) { return @($false, $true, $true, $false, $true) }
    return @($false, $true, $true, $true, $true)
}

function New-SessionRecord($Spec, [string] $Fixture, [int] $I) {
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
        $r = [ordered]@{ i = $I; edits = $first; unchecked = $nc; sid = ('m2-st' + $Spec.index + '-' + $I)
                         startedAt = (Get-Stamp $Spec.index $I); endedAt = (Get-Stamp $Spec.index $I 30) }
        $r['editDetail'] = $detail
        if (-not $Spec.legacy) { $r['editsAfterFirstChecked'] = $after; $r['late'] = $late }
        return $r
    }
    $r = [ordered]@{ i = $I; converged = $true; convergeAtEdit = $first; attempts = $pattern.Count; unchecked = $nc
                     sid = ('m4b-st' + $Spec.index + '-' + $I); startedAt = (Get-Stamp $Spec.index (50 + $I)) }
    $r['editDetail'] = $detail
    $r['endedAt'] = (Get-Stamp $Spec.index (50 + $I) 50)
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

function New-SampleFileSet($Spec) {
    # Returns an ordered map of file name -> object.
    $small = @(); $large = @()
    for ($i = 1; $i -le $Spec.small; $i++) { $small += (New-SessionRecord $Spec 'small' $i) }
    for ($i = 1; $i -le $Spec.large; $i++) { $large += (New-SessionRecord $Spec 'large' $i) }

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
    $window = Get-RunWindow $Spec
    if ($Spec.record -eq 'render') {
        $rec = [ordered]@{
            gate = 'T3 quiet-host re-run -- the compliant measurement the freeze deferred'; commit = $Spec.commit; version = '0.0.0'
            rendered_at = (Get-Stamp $Spec.index 119); rendered_from = 'the completed run raw outputs, not measured again (self-test fixture)'
        }
        if ($null -ne $window) { $rec['run_window'] = $window }
        $rec['quiescence'] = [ordered]@{ bar_cpu_median_pct = $Spec.barCpu; bar_agent_procs = $Spec.barAgents; samples = 100; sampled_continuously_every_5s = $true
                                         cpu_median = $Spec.cpu; agent_procs_max = $Spec.agents; COMPLIANT = $Spec.compliant }
        $rec['t3'] = $t3
        $files['t3-render.json'] = $rec
        return $files
    }
    $rec = [ordered]@{ gate = 'T3 quiet-host re-run (the compliant measurement the freeze deferred)'; commit = $Spec.commit; version = '0.0.0'
                       measured_at = (Get-Stamp $Spec.index 119) }
    Add-Configuration $rec $Spec
    if (-not $Spec.legacy) { $rec['session_logs'] = 't3-session-logs' }
    if ($null -ne $window) { $rec['run_window'] = $window }
    if ($Spec.ledger) { $rec['ledger'] = '..\t3-samples-taken.txt' }
    $rec['quiescence'] = [ordered]@{ bar_cpu_median_pct = $Spec.barCpu; bar_agent_procs = $Spec.barAgents; preflight_seconds = 60; preflight_met = $true
                                      during_run_samples = 100; during_run_cpu_median = $Spec.cpu; during_run_agent_procs_max = $Spec.agents
                                      max_gap_seconds = $Spec.gap; sampled_continuously = $true; gate_overridden = $false; COMPLIANT = $Spec.compliant }
    $rec['t3'] = $t3
    $rec['run_failure'] = $null
    $files['t3-quiet-rerun.json'] = $rec
    return $files
}

function Write-SampleSet([string] $Dest, $SpecList) {
    if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Recurse -Force }
    foreach ($spec in $SpecList) {
        $dir = Join-Path $Dest $spec.name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $files = New-SampleFileSet $spec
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
    Write-SampleSet $Fixtures $Specs
    Write-Host ('regenerated ' + @($Specs).Count + ' samples in ' + $Fixtures)
    exit 0
}

# The committed fixtures are exactly what the definitions above generate.
$fresh = Join-Path $Work 'fixtures-generated'
Write-SampleSet $fresh $Specs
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

# ------------------------------------------------------------------ the scratch samples
$Extra = Join-Path $Work 'extra'
Write-SampleSet $Extra $ExtraSpecs
function Edit-SampleText([string] $From, [string] $To, [string] $File, [string] $Old, [string] $New) {
    # A copy of a generated sample with one exact replacement in one file; the replacement must apply once.
    if (Test-Path -LiteralPath $To) { Remove-Item -LiteralPath $To -Recurse -Force }
    Copy-Item -LiteralPath $From -Destination $To -Recurse
    $p = Join-Path $To $File
    $t = [System.IO.File]::ReadAllText($p)
    $n = ([regex]::Matches($t, [regex]::Escape($Old))).Count
    if ($n -ne 1) { throw ('variant ' + (Split-Path -Leaf $To) + ': expected one "' + $Old + '" in ' + $File + ', found ' + $n) }
    [System.IO.File]::WriteAllText($p, $t.Replace($Old, $New), $Utf8)
    return $To
}
$text1 = Join-Path $Extra 'text-1'
$vNan = Edit-SampleText $text1 (Join-Path $Extra 'v-nan') 't3-quiet-rerun.json' '"during_run_cpu_median":17' '"during_run_cpu_median":"NaN"'
$vBool = Edit-SampleText $text1 (Join-Path $Extra 'v-bool') 't3-quiet-rerun.json' '"COMPLIANT":true' '"COMPLIANT":"true"'
$vBool = Edit-SampleText $vBool (Join-Path $Extra 'v-bool2') 't3-quiet-rerun.json' '"preflight_met":true' '"preflight_met":1'
$vDup = Edit-SampleText $text1 (Join-Path $Extra 'v-dup') 't3-quiet-rerun.json' '"COMPLIANT":true' '"COMPLIANT":false,"COMPLIANT":true'
$vBad = Edit-SampleText $text1 (Join-Path $Extra 'v-badjson') 't3-quiet-rerun.json' '"run_failure":null}' '"run_failure":null'
$vArray = Join-Path $Extra 'v-array'
Copy-Item -LiteralPath $text1 -Destination $vArray -Recurse
[System.IO.File]::WriteAllText((Join-Path $vArray 'm2.json'), ('[' + [System.IO.File]::ReadAllText((Join-Path $vArray 'm2.json')).TrimEnd() + "]`n"), $Utf8)
# A quiet record copied beside another run's blocks: quiet-fail-1's blocks with clean-1's record.
$vReused = Join-Path $Extra 'v-reused'
New-Item -ItemType Directory -Path $vReused -Force | Out-Null
foreach ($f in @('m2.json', 'm4b.json')) { Copy-Item -LiteralPath (Join-Path (Join-Path $Fixtures 'quiet-fail-1') $f) -Destination (Join-Path $vReused $f) }
Copy-Item -LiteralPath (Join-Path (Join-Path $Fixtures 'clean-1') 't3-quiet-rerun.json') -Destination (Join-Path $vReused 't3-quiet-rerun.json')
# A sample whose commit is abbreviated to 13 hex digits in its blocks and its record, as an abbreviated -Commit once
# recorded it.
$Abbrev = $C1.Substring(0, 13)
$vAbbrev = Edit-SampleText $text1 (Join-Path $Extra 'v-abbrev') 'm2.json' ('"commit":"' + $C1 + '"') ('"commit":"' + $Abbrev + '"')
$vAbbrev = Edit-SampleText $vAbbrev (Join-Path $Extra 'v-abbrev2') 'm4b.json' ('"commit":"' + $C1 + '"') ('"commit":"' + $Abbrev + '"')
$vAbbrev = Edit-SampleText $vAbbrev (Join-Path $Extra 'v-abbrev3') 't3-quiet-rerun.json' ('"commit":"' + $C1 + '"') ('"commit":"' + $Abbrev + '"')

# The ledger cases: each in a folder of its own, its samples beside its ledger, as t3-quiet-rerun.ps1 -ResultsDir
# writes them.
function New-LedgerCase([string] $Name, [string[]] $SampleNames, [string[]] $LedgerNames, [string[]] $AbbreviatedNames = @()) {
    $root = Join-Path $Work $Name
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    foreach ($n in $SampleNames) { Copy-Item -LiteralPath (Join-Path $Extra $n) -Destination (Join-Path $root $n) -Recurse }
    if ($null -ne $LedgerNames) {
        $lines = @('# T3 samples taken by t3-quiet-rerun.ps1 (self-test), one per line, tab-separated: measured_at, commit, hook_host, preferred_host, run_tag, results_dir, countable (compliant and complete), sha256 of t3-quiet-rerun.json')
        # A line of another configuration, and a sample of this one that is not countable, both of which the judge must
        # leave aside although neither is given.
        $lines += (@('2026-12-21T07:00:00.0000000-05:00', $C1, 'pwsh', 'powershell', 'other', 'elsewhere', 'True', ('0' * 64)) -join [string][char]9)
        $lines += (@('2026-12-21T07:30:00.0000000-05:00', $C1, 'pwsh', 'pwsh', 'loud', 'elsewhere', 'False', ('1' * 64)) -join [string][char]9)
        foreach ($n in $LedgerNames) {
            $rp = Join-Path (Join-Path $Extra $n) 't3-quiet-rerun.json'
            $sha = (Get-FileHash -LiteralPath $rp -Algorithm SHA256).Hash.ToLowerInvariant()
            $rowCommit = $C1
            if ($AbbreviatedNames -contains $n) { $rowCommit = $Abbrev }
            $lines += (@('2026-12-21T08:00:00.0000000-05:00', $rowCommit, 'pwsh', 'pwsh', $n, (Join-Path $root $n), 'True', $sha) -join [string][char]9)
        }
        [System.IO.File]::WriteAllText((Join-Path $root 't3-samples-taken.txt'), (($lines -join "`n") + "`n"), $Utf8)
    }
    return $root
}
$lA = New-LedgerCase 'ledger-a' @('ledger-1', 'ledger-2', 'ledger-3') @('ledger-1', 'ledger-2', 'ledger-3')
$lB = New-LedgerCase 'ledger-b' @('ledger-1', 'ledger-2', 'ledger-3', 'ledger-over-1') @('ledger-1', 'ledger-2', 'ledger-3', 'ledger-over-1')
$lC = New-LedgerCase 'ledger-c' @('ledger-1', 'ledger-2', 'ledger-3') $null
$lD = New-LedgerCase 'ledger-d' @('ledger-1', 'ledger-2', 'ledger-3') @('ledger-1', 'ledger-2')
$lE = New-LedgerCase 'ledger-e' @('ledger-1', 'ledger-2', 'ledger-3', 'ledger-over-1') @('ledger-1', 'ledger-2', 'ledger-3', 'ledger-over-1') @('ledger-over-1')

$copyOfClean1 = Join-Path $Work 'copy-of-clean-1'
if (Test-Path -LiteralPath $copyOfClean1) { Remove-Item -LiteralPath $copyOfClean1 -Recurse -Force }
Copy-Item -LiteralPath (Join-Path $Fixtures 'clean-1') -Destination $copyOfClean1 -Recurse

function Get-Under([string] $Root, [string[]] $Names) { return @($Names | ForEach-Object { Join-Path $Root $_ }) }

# ------------------------------------------------------------------ the cases
$Cases = @(
    [ordered]@{ id = '01'; title = '0 of 45 over one'; samples = @('clean-1', 'clean-2', 'clean-3'); verdict = 'MET'; exit = 0
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 0; 'totals.sessions_late' = 0; 'totals.samples_compliant_full' = 3 }; cp = 0.0787 },
    [ordered]@{ id = '02'; title = '1 of 45 over one'; samples = @('over-1', 'clean-2', 'clean-3'); verdict = 'MET'; exit = 0
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 1 }; cp = 0.1177 },
    [ordered]@{ id = '03'; title = '2 of 45 over one'; samples = @('over-1', 'over-2', 'clean-3'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 2; 'totals.sessions_late' = 0 }; cp = 0.1515 },
    [ordered]@{ id = '04'; title = '1 of 45 over one, with one late NOT-checked edit'; samples = @('late-1', 'clean-2', 'clean-3'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_over_one' = 1; 'totals.sessions_late' = 1 } },
    [ordered]@{ id = '05'; title = '44 compliant sessions, 0 over one'; samples = @('clean-1', 'clean-2', 'short-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.sessions_judged' = 44; 'totals.sessions_over_one' = 0; 'missing_sessions' = 1; 'missing_samples' = 1 } },
    [ordered]@{ id = '06'; title = '30 compliant sessions, 2 over one'; samples = @('over-1', 'over-2'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 30; 'totals.sessions_over_one' = 2 }; cp = 0.2207 },
    [ordered]@{ id = '07'; title = 'one sample non-compliant and excluded, leaving 30'; samples = @('clean-1', 'clean-2', 'quiet-fail-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2; 'totals.sessions_judged' = 30; 'missing_sessions' = 15; 'missing_samples' = 1 }
                excluded = 'quiet-fail-1'; excluded_match = 'during_run_cpu_median 41' },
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
                reason_match = 'the same result file' },
    [ordered]@{ id = '14'; title = 'a sample with no continuous quiet record'; samples = @('clean-1', 'clean-2', 'no-record-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2; 'missing_sessions' = 15 }; excluded = 'no-record-1'; excluded_match = 'block-boundary load readings only' },
    [ordered]@{ id = '15'; title = 'small-file sessions that end at their first checked edit'; samples = @('clean-1', 'clean-2', 'legacy-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.sessions_judged' = 45; 'totals.sessions_showing_cold_start_clause' = 35; 'missing_sessions' = 10; 'missing_samples' = 0 } },
    [ordered]@{ id = '16'; title = 'a quiet record that disagrees with its block'; samples = @('mismatch-1', 'clean-2', 'clean-3'); verdict = 'REFUSED'; exit = 2
                reason_match = 'NOT-checked edits, the block' },
    [ordered]@{ id = '17'; title = '2 over one among 75 sessions'; samples = @('over-1', 'over-2', 'clean-1', 'clean-2', 'clean-3'); verdict = 'MISSED'; exit = 1
                facts = [ordered]@{ 'totals.sessions_judged' = 75; 'totals.sessions_over_one' = 2 }; cp = 0.0930 },
    [ordered]@{ id = '18'; title = 'a quiet record whose window does not cover its sessions'; samples = @('clean-1', 'clean-2', 'window-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2; 'missing_sessions' = 15 }; excluded = 'window-1'; excluded_match = 'does not cover these sessions' },
    [ordered]@{ id = '19'; title = 'a quiet record with no sampling window'; samples = @('clean-1', 'clean-2', 'no-window-1'); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2; 'missing_sessions' = 15 }; excluded = 'no-window-1'; excluded_match = 'no sampling window' },
    [ordered]@{ id = '20'; title = 'a quiet record whose own bar is relaxed (CPU 90% against 95%)'; samples = @('clean-1', 'clean-2', (Join-Path $Extra 'relaxed-1')); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2 }; excluded = 'relaxed-1'; excluded_match = 'is looser than the quiet-host bar' },
    [ordered]@{ id = '21'; title = 'a render record whose own bar is relaxed'; samples = @('clean-1', 'clean-2', (Join-Path $Extra 'relaxed-2')); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2 }; excluded = 'relaxed-2'; excluded_match = 'cpu_median 90, not a number at or under the quiet-host bar of 35%' },
    [ordered]@{ id = '22'; title = 'a quiet record copied beside another run''s blocks, with its own sample'; samples = @('clean-1', 'clean-2', $vReused); verdict = 'REFUSED'; exit = 2
                reason_match = 'the same result file (quiet-rerun)' },
    [ordered]@{ id = '23'; title = 'the copied quiet record without its own sample'; samples = @('clean-2', 'clean-3', $vReused); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.samples_compliant' = 2 }; excluded = 'v-reused'; excluded_match = 'does not cover these sessions' },
    [ordered]@{ id = '24'; title = 'three samples of 43, 2 and 2 sessions'; samples = (Get-Under $Extra @('part-1', 'part-2', 'part-3')); verdict = 'INSUFFICIENT'; exit = 3
                facts = [ordered]@{ 'totals.sessions_judged' = 47; 'totals.samples_compliant' = 3; 'totals.samples_compliant_full' = 0; 'missing_samples' = 3 } },
    [ordered]@{ id = '25'; title = 'a CPU median that is not a number'; samples = @('clean-1', 'clean-2', $vNan); verdict = 'INSUFFICIENT'; exit = 3
                excluded = 'v-nan'; excluded_match = 'during_run_cpu_median NaN, not a number' },
    [ordered]@{ id = '26'; title = 'COMPLIANT and preflight_met that are not booleans'; samples = @('clean-1', 'clean-2', $vBool); verdict = 'INSUFFICIENT'; exit = 3
                excluded = 'v-bool2'; excluded_match = 'COMPLIANT is not JSON true; preflight_met is not JSON true' },
    [ordered]@{ id = '27'; title = 'a field of the quiet record given twice'; samples = @('clean-1', 'clean-2', $vDup); verdict = 'INSUFFICIENT'; exit = 3
                excluded = 'v-dup'; excluded_match = 'the field COMPLIANT is given 2 times' },
    [ordered]@{ id = '28'; title = 'a quiet record that is not valid JSON'; samples = @('clean-1', 'clean-2', $vBad); verdict = 'REFUSED'; exit = 2
                reason_match = 'cannot read t3-quiet-rerun.json as JSON' },
    [ordered]@{ id = '29'; title = 'a block file wrapped in a JSON array'; samples = @('clean-1', 'clean-2', $vArray); verdict = 'REFUSED'; exit = 2
                reason_match = 'found 0 and 1' },
    [ordered]@{ id = '30'; title = 'a 45 s gap between load samples'; samples = @('clean-1', 'clean-2', (Join-Path $Extra 'gap-1')); verdict = 'INSUFFICIENT'; exit = 3
                excluded = 'gap-1'; excluded_match = 'max_gap_seconds 45' },
    [ordered]@{ id = '31'; title = 'the samples of a ledger, every one given'; samples = (Get-Under $lA @('ledger-1', 'ledger-2', 'ledger-3')); verdict = 'MET'; exit = 0
                facts = [ordered]@{ 'ledger.rows_this_configuration_and_commit' = 4; 'ledger.countable_rows' = 3; 'ledger.every_countable_one_given' = $true } },
    [ordered]@{ id = '32'; title = 'a ledgered sample left out'; samples = (Get-Under $lB @('ledger-1', 'ledger-2', 'ledger-3')); verdict = 'REFUSED'; exit = 2
                reason_match = 'that was not given' },
    [ordered]@{ id = '33'; title = 'a ledger that is missing'; samples = (Get-Under $lC @('ledger-1', 'ledger-2', 'ledger-3')); verdict = 'REFUSED'; exit = 2
                reason_match = 'which is missing' },
    [ordered]@{ id = '34'; title = 'a given sample the ledger lacks'; samples = (Get-Under $lD @('ledger-1', 'ledger-2', 'ledger-3')); verdict = 'REFUSED'; exit = 2
                reason_match = 'but is not recorded in it' },
    [ordered]@{ id = '35'; title = 'a sample whose commit is abbreviated'; samples = @('clean-1', 'clean-2', $vAbbrev); verdict = 'REFUSED'; exit = 2
                reason_match = 'm2.json records the commit "1111111111111", not a full 40-character lower-case SHA' },
    [ordered]@{ id = '36'; title = 'a ledger line whose commit is abbreviated, its sample left out'; samples = (Get-Under $lE @('ledger-1', 'ledger-2', 'ledger-3')); verdict = 'REFUSED'; exit = 2
                reason_match = 'line 7 records the commit "1111111111111", not a full 40-character lower-case SHA' }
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
$expected = 116
if ($MutationControl) {
    $expected += 6
    $src = [System.IO.File]::ReadAllText($Judge)
    $mutants = @(
        [ordered]@{ name = 'threshold-2'; old = '$MaxSessionsOverOne = 1'; new = '$MaxSessionsOverOne = 2'; case = '03'; was = 'MISSED' },
        [ordered]@{ name = 'no-late-clause'; old = '$missedByLate = ($lateSessions -ge 1)'; new = '$missedByLate = $false'; case = '04'; was = 'MISSED' },
        [ordered]@{ name = 'any-commit-spelling'; old = 'if ($Commit -cnotmatch ''^[0-9a-f]{40}$'') {'; new = 'if ($false) {'; case = '36'; was = 'REFUSED' }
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
        Assert-That ('mutant ' + $m.name + ': case ' + $m.case + ' reads MET (the unmutated judge reads ' + $m.was + ')') ($v -ceq 'MET' -and $run.Exit -eq 0) ('verdict ' + $v + ', exit ' + $run.Exit)
    }
}

Write-Host ('t3-judge self-test on PowerShell ' + $PSVersionTable.PSVersion + ': ' + $script:Pass + ' passed, ' + $script:Fail + ' failed (at least ' + $expected + ' expected)')
if ($script:Fail -eq 0 -and $script:Pass -ge $expected) { exit 0 }
exit 1
