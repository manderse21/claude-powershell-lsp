#Requires -Version 5.1
<#
    t3-judge.ps1 -- the verdict on SLO T3 for ONE host configuration at ONE commit, by ruling R12 of 2026-09-05 (R-F),
    which Mike Andersen decided on 2026-12-18. The ruling is quoted verbatim in docs/roadmap-ii/SLO-BASELINES.md, block
    "Ruling R12 decided -- recorded 2026-12-18". Dispatch 000334, ruling T3B-R2. ASCII only.

    IT NEVER MEASURES. It reads the result files of T3 samples the harness already wrote and derives the verdict from
    them, so the same files always give the same verdict. A single sample is still rendered by t3-render-result.ps1.

    INPUT. -Sample takes one folder per sample. The judge tells a sample's files apart by their shape, never by their
    names, and reads the .json files directly in the folder that hold a JSON object:
      m2 block      what measure.ps1 writes for block m2 (m2.json; the freeze keeps copies as t3-rerun-m2.json and
                    ps51-m2.json): the small-file cold-start sessions, each with its per-edit record (editDetail)
      m4b block     what measure.ps1 writes for block m4b (m4b.json, t3-rerun-m4b.json, ps51-m4b.json): the large-file
                    sessions, each with its per-edit record
      quiet record  the result t3-quiet-rerun.ps1 writes (t3-quiet-rerun.json), or the one t3-render-result.ps1 writes
                    from a run's raw outputs (results\t3-quiet-rerun.json, or t3-render.json where a freeze kept one):
                    the sample's continuous load record and its per-session counts
    A folder must hold exactly one m2 block and one m4b block, and at most one quiet record. Every other .json file in
    it is listed as not read; a .json file that is not valid JSON is refused.

    THE LEDGER. t3-quiet-rerun.ps1 given -ResultsDir writes every sample it takes as one line of t3-samples-taken.txt in
    the folder above the sample's, marked countable when it is compliant and complete, and names that ledger in the
    sample's record (ledger). When a sample names one, the judge reads it and refuses a judgment that leaves out a
    countable sample the ledger records for the same configuration at the same commit: a compliant sample that went
    over one cannot be left out by mistake. A sample that is not countable need not be given; the judge would exclude
    it.

    COMMITS. Samples and ledger lines are matched by the commit as written, so every commit -- in a result file and in
    a ledger line -- must be a full 40-character lower-case SHA, the way t3-quiet-rerun.ps1 records C however -Commit
    gave it. Any other spelling is refused rather than guessed at: a sample whose commit was abbreviated could otherwise
    be left out of a judgment that its ledger line should have stopped.

    IT REFUSES (verdict REFUSED, exit 2, nothing judged):
      - samples at different commits, or of different host configurations (the hooks' host and the preferred host)
      - a commit, in a result file or a ledger line, that is not a full 40-character lower-case SHA
      - a sample whose own files disagree: their commits, their configuration, or the quiet record's per-session counts
        against the blocks'
      - a session whose NOT-checked count disagrees with its own per-edit record
      - the same sample twice: a folder given twice, a block file or quiet record given twice, or a session (its id and
        start time) appearing twice
      - a ledger that is missing, that is not the same file for every sample naming one, that records a countable
        sample of this configuration at this commit that was not given, or that does not record a given sample naming
        it
      - a folder that is missing, that holds a .json file that is not valid JSON, that does not hold exactly one m2 block
        and one m4b block, or that holds two quiet records; a result whose configuration cannot be read

    WHAT IT COUNTS, per session and from its per-edit record: its NOT-checked edits (an edit the harness did not classify
    as checked: measure.ps1, Invoke-Edit), whether it has more than one (over one), and its NOT-checked edits after its
    first checked edit (late).

    COMPLIANT. Only sessions of compliant samples are judged. A sample is compliant when its quiet record is a
    continuous load record of these sessions that met THE quiet-host bar -- a CPU median of at most 35% and no agent
    process (tools/freeze/README.md, "The quiet-host bar"), whatever bar the record itself was given:
      both shapes    COMPLIANT true; sampled continuously; at least 20 load samples (the sampler floor
                     t3-render-result.ps1 applies); a CPU median of at most 35% and an agent-process maximum of 0, each a
                     finite number; its own bar no looser than that; a sampling window (run_window) whose first and
                     last sample bracket every session's start and end within 15 s; no field the judge reads given twice
      t3-quiet-rerun.ps1's record, also
                     a pre-flight of at least 30 s that met the bar; the gate not overridden; no gap of more than 30 s
                     between load samples (max_gap_seconds); no run failure
    Booleans must be JSON true or false and counts JSON numbers. A record t3-render-result.ps1 wrote has no pre-flight
    or gap field (the v1.36.0 samples of record are of this kind; the ruling found they satisfy its precondition), so
    for it those two are not asked. A sample with no quiet record -- block-boundary load readings only, as the v1.36.0
    run-quant sample and 5.1 arm have -- is excluded, and so is one that fails any of these, or has a session without
    an id, a start or end time, or a per-edit record. Every exclusion is reported with its reason.

    SHOWING THE COLD-START CLAUSE. A session counts toward the 45 only when its record could show a NOT-checked edit
    after its first checked edit: it recorded at least one edit after it, or it never had a checked edit. A small-file
    session that ended at its first checked edit -- the block before dispatch 000334, or -EditsAfterFirstChecked 0 --
    cannot show one; REL9 found the clause held there by construction (docs/roadmap-ii/T3-COLD-START-FINDINGS.md,
    section 2.5). Such a session is still judged for a miss; it is not counted toward MET.

    THE VERDICT for the configuration:
      NOT-JUDGED    the hooks did not run under pwsh (supported false): docs/platform-support.md supports Windows
                    PowerShell 5.1 as the host of the daemon and PSES (ps_host = powershell), not as the hooks' host.
                    A result with no hook_host field takes it from its host field.
      MISSED        among compliant sessions, more than 1 session over one, or any late session. More sessions cannot
                    rescue a miss.
      MET           otherwise, when at least 45 compliant sessions that show the cold-start clause are judged and at
                    least 3 compliant samples are full samples of 15 (at least 10 small-file and 5 large-file sessions).
      INSUFFICIENT  otherwise; it says how many sessions and full samples are missing.
    For information only, it prints the upper end of the exact two-sided 95% Clopper-Pearson interval for the
    per-session rate of going over one, from the compliant sessions. It decides nothing.

    EXIT CODES: 0 MET, 1 MISSED, 2 REFUSED, 3 INSUFFICIENT, 4 NOT-JUDGED, 9 an error in the judge itself.

    RUN IT once per configuration, on that configuration's sample folders, from a PowerShell prompt (an array does not
    pass through -File):
        & <tools\freeze>\t3-judge.ps1 -Sample '<folder 1>', '<folder 2>', '<folder 3>' -JsonOut '<file>'
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string[]] $Sample,
    [string] $JsonOut = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------ the rule
# Ruling R12 of 2026-09-05 (R-F): 45 cold-start sessions at one commit, three samples of 15, each meeting the
# quiet-host bar; MET when at most 1 session has more than one NOT-checked edit and no session has a NOT-checked edit
# after its first checked edit.
$MinSessions = 45
$MinSamples = 3
$MaxSessionsOverOne = 1
$FullSmall = 10
$FullLarge = 5
# The quiet-host bar (tools/freeze/README.md): its basis is the v1.32.0 run that ratified T1-T6, 13-32% CPU median.
$BarCpuMedianPct = 35
$BarAgentProcs = 0
$SamplerFloor = 20
$MinPreflightSeconds = 30
$MaxSampleGapSeconds = 30
$WindowSlackSeconds = 15
$Ruling = 'ruling R12 of 2026-09-05 (R-F), decided by Mike Andersen 2026-12-18'

# ------------------------------------------------------------------ helpers
function Get-Prop($o, [string] $n) {
    if ($null -eq $o) { return $null }
    if ($o -is [System.Collections.IDictionary]) { if ($o.Contains($n)) { return $o[$n] } return $null }
    $p = $o.PSObject.Properties[$n]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Test-HasProp($o, [string] $n) {
    if ($null -eq $o -or $o -is [string] -or $o -is [ValueType]) { return $false }
    return ($null -ne $o.PSObject.Properties[$n])
}

function Stop-Refused([string] $Why) {
    # A refusal is not an error in the judge: it ends the run with verdict REFUSED and exit 2.
    throw ('REFUSED: ' + $Why)
}

function Get-FiniteNumber($v) {
    # A JSON number as a double; $null for anything else (a string, a boolean, NaN, an infinity).
    if ($null -eq $v -or $v -is [bool] -or $v -is [string]) { return $null }
    if (-not ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal] -or $v -is [single])) { return $null }
    $d = [double]$v
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
    return $d
}

function Assert-FullSha([string] $Commit, [string] $Where) {
    # Samples and ledger lines are matched by the commit as written, so a commit is accepted in one spelling only.
    if ($Commit -cnotmatch '^[0-9a-f]{40}$') {
        Stop-Refused ($Where + ' records the commit "' + $Commit + '", not a full 40-character lower-case SHA; samples and ledger lines are matched by the commit as written')
    }
}

function Test-IsTrue($v) { return ($v -is [bool] -and [bool]$v) }

function Test-IsFalse($v) { return ($v -is [bool] -and -not [bool]$v) }

function Get-KeyCount([string] $Raw, [string] $Key) {
    # How many times a field name appears in a result's text: a JSON reader keeps one of two equal keys silently.
    return ([regex]::Matches($Raw, ('"' + [regex]::Escape($Key) + '"\s*:'))).Count
}

function Test-IsRecordList($v) {
    # A list of session records: enumerable, not a scalar, every item an object carrying 'unchecked'.
    if ($null -eq $v -or $v -is [string] -or $v -is [ValueType]) { return $false }
    $items = @($v)
    if ($items.Count -eq 0) { return $false }
    foreach ($s in $items) {
        if ($null -eq $s -or $s -is [string] -or $s -is [ValueType]) { return $false }
        if (-not (Test-HasProp $s 'unchecked')) { return $false }
    }
    return $true
}

function Get-ResultShape($j) {
    # Shape, never name: m2.sessions is the record list while m4b.sessions is a COUNT (the same field name meaning two
    # things is what crashed the v1.33.0 and v1.36.0 renderings; t3-quiet-rerun.ps1, Get-SessionRecords).
    if ($null -eq $j -or $j -is [string] -or $j -is [ValueType] -or $j -is [array]) { return 'other' }
    $block = [string](Get-Prop $j 'block')
    if ($block -match '^M2 ' -and (Test-IsRecordList (Get-Prop $j 'sessions'))) { return 'm2' }
    if ($block -match '^M4b ' -and (Test-IsRecordList (Get-Prop $j 'per_session'))) { return 'm4b' }
    if ((Test-HasProp $j 'quiescence') -and (Test-HasProp $j 't3') -and (Test-HasProp $j 'commit')) {
        if (Test-HasProp $j 'rendered_from') { return 'render' }
        if (Test-HasProp $j 'measured_at') { return 'quiet-rerun' }
    }
    return 'other'
}

function ConvertTo-HostName([string] $Value, [string] $Where) {
    # 'pwsh', 'powershell', a path to either, or a host field such as 'pwsh 7.6.11' or 'powershell.exe 5.1.26100'.
    $v = ([string]$Value).Trim()
    if ($v -eq '') { Stop-Refused ($Where + ': no host is named') }
    $first = ($v -split '\s+')[0]
    $leaf = $first
    try { $leaf = [System.IO.Path]::GetFileNameWithoutExtension($first) } catch { $leaf = $first }
    $leaf = ([string]$leaf).ToLowerInvariant()
    if ($leaf -cne 'pwsh' -and $leaf -cne 'powershell') { Stop-Refused ($Where + ': host "' + $v + '" is neither pwsh nor powershell') }
    return $leaf
}

function Get-ResultConfiguration($j, [string] $Where) {
    # hook_host, preferred_host and supported, as measure.ps1 records them from dispatch 000334. A result with no
    # hook_host field takes the hooks' host from its host field; such a harness passed the hooks' own host to
    # SessionStart as the preferred host (measure.ps1 at v1.36.0, Start-Session), so that is its preferred host too.
    if (Test-HasProp $j 'hook_host') {
        $hook = ConvertTo-HostName ([string](Get-Prop $j 'hook_host')) ($Where + ' hook_host')
        if (-not (Test-HasProp $j 'preferred_host')) { Stop-Refused ($Where + ': hook_host without preferred_host') }
        $pref = ConvertTo-HostName ([string](Get-Prop $j 'preferred_host')) ($Where + ' preferred_host')
        $source = 'hook_host and preferred_host fields'
    } elseif (Test-HasProp $j 'host') {
        $hook = ConvertTo-HostName ([string](Get-Prop $j 'host')) ($Where + ' host')
        $pref = $hook
        $source = 'host field (no hook_host field: the hooks ran under that host, and it was the preferred host)'
    } else {
        Stop-Refused ($Where + ': neither hook_host nor host is recorded, so its configuration is unknown')
    }
    $supported = ($hook -ceq 'pwsh')
    if (Test-HasProp $j 'supported') {
        $declared = Get-Prop $j 'supported'
        if (-not ($declared -is [bool]) -or [bool]$declared -ne $supported) {
            Stop-Refused ($Where + ': supported is "' + [string]$declared + '" but the hooks ran under ' + $hook)
        }
    }
    return [pscustomobject]@{ HookHost = $hook; PreferredHost = $pref; Supported = $supported; Source = $source }
}

function ConvertTo-Instant($Value) {
    # A recorded time as an instant. PowerShell 7's ConvertFrom-Json turns an ISO 8601 string into a DateTime while
    # Windows PowerShell 5.1 leaves it a string; both come out as the same instant here. $null when it is not a time.
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.DateTimeOffset]) { return $Value }
    if ($Value -is [datetime]) { return [System.DateTimeOffset]$Value }
    $s = [string]$Value
    if ($s.Trim() -eq '') { return $null }
    $v = [System.DateTimeOffset]::MinValue
    if ([System.DateTimeOffset]::TryParse($s, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$v)) { return $v }
    return $null
}

function Format-Instant($t) {
    # One spelling on both hosts: UTC, to the second.
    if ($null -eq $t) { return '(none)' }
    return $t.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-ConfigurationLabel($c) {
    $label = 'ps_host = ' + $c.PreferredHost + ', hooks under ' + $c.HookHost
    if (-not $c.Supported) { $label += ' -- not a supported configuration' }
    return $label
}

function ConvertTo-SessionRecord([string] $Fixture, $Raw, [string] $Where) {
    # One session, counted from its per-edit record and checked against its own counts.
    $i = Get-Prop $Raw 'i'
    $name = $Where + ' ' + $Fixture + ' session ' + [string]$i
    $detail = Get-Prop $Raw 'editDetail'
    $checks = New-Object System.Collections.Generic.List[bool]
    if ($null -ne $detail -and -not ($detail -is [string]) -and -not ($detail -is [ValueType])) {
        foreach ($e in @($detail)) {
            if ($null -eq $e) { continue }
            $c = Get-Prop $e 'checked'
            if (-not ($c -is [bool])) { Stop-Refused ($name + ': an edit whose checked field is not true or false') }
            $nc = Get-Prop $e 'notChecked'
            if ($nc -is [bool] -and [bool]$nc -and [bool]$c) { Stop-Refused ($name + ': an edit recorded both checked and NOT checked') }
            $checks.Add([bool]$c)
        }
    }
    $hasDetail = ($checks.Count -gt 0)
    $notChecked = 0; $firstChecked = 0; $after = 0; $late = 0
    for ($k = 0; $k -lt $checks.Count; $k++) {
        if (-not $checks[$k]) { $notChecked++ }
        if ($firstChecked -eq 0) {
            if ($checks[$k]) { $firstChecked = $k + 1 }
        } else {
            $after++
            if (-not $checks[$k]) { $late++ }
        }
    }
    $uField = Get-Prop $Raw 'unchecked'
    if ($null -eq (Get-FiniteNumber $uField)) { Stop-Refused ($name + ': no numeric unchecked count') }
    if ($hasDetail -and [int]$uField -ne $notChecked) {
        Stop-Refused ($name + ': unchecked is ' + [string]$uField + ' but its per-edit record has ' + $notChecked + ' NOT-checked edits')
    }
    if ($hasDetail -and (Test-HasProp $Raw 'edits')) {
        $toFirst = $checks.Count
        if ($firstChecked -gt 0) { $toFirst = $firstChecked }
        if ([int](Get-Prop $Raw 'edits') -ne $toFirst) {
            Stop-Refused ($name + ': edits is ' + [string](Get-Prop $Raw 'edits') + ' but its per-edit record reaches its first checked edit at ' + $toFirst)
        }
    }
    if ($hasDetail -and (Test-HasProp $Raw 'late') -and [int](Get-Prop $Raw 'late') -ne $late) {
        Stop-Refused ($name + ': late is ' + [string](Get-Prop $Raw 'late') + ' but its per-edit record has ' + $late)
    }
    if ($hasDetail -and (Test-HasProp $Raw 'editsAfterFirstChecked') -and [int](Get-Prop $Raw 'editsAfterFirstChecked') -ne $after) {
        Stop-Refused ($name + ': editsAfterFirstChecked is ' + [string](Get-Prop $Raw 'editsAfterFirstChecked') + ' but its per-edit record has ' + $after)
    }
    $unchecked = [int]$uField
    return [pscustomobject]@{
        Fixture = $Fixture; I = $i
        Sid = [string](Get-Prop $Raw 'sid')
        StartedAt = (ConvertTo-Instant (Get-Prop $Raw 'startedAt')); EndedAt = (ConvertTo-Instant (Get-Prop $Raw 'endedAt'))
        HasDetail = $hasDetail; Edits = $checks.Count
        NotChecked = $unchecked; OverOne = ($unchecked -gt 1)
        FirstChecked = $firstChecked; AfterFirstChecked = $after; Late = $late
        ShowsClause = ($hasDetail -and ($firstChecked -eq 0 -or $after -ge 1))
    }
}

# ------------------------------------------------------------------ one reader per shape
function Read-M2Json([string] $Path, $j) {
    # measure.ps1 block m2 (m2.json; t3-rerun-m2.json and ps51-m2.json are the freeze's copies). Its sessions[] carry
    # i, edits (up to and including the first checked edit), unchecked (every NOT-checked edit of the session), sid,
    # startedAt, endedAt and editDetail[]; from dispatch 000334 also editsAfterFirstChecked and late.
    $where = [System.IO.Path]::GetFileName($Path)
    $recs = @()
    foreach ($s in @(Get-Prop $j 'sessions')) { $recs += (ConvertTo-SessionRecord 'small' $s $where) }
    return $recs
}

function Read-M4bJson([string] $Path, $j) {
    # measure.ps1 block m4b (m4b.json; t3-rerun-m4b.json and ps51-m4b.json are the freeze's copies). Its sessions field
    # is a COUNT; the records are per_session[], each with i, unchecked (over every edit of the fixed attempt cap), sid,
    # startedAt, endedAt and editDetail[].
    $where = [System.IO.Path]::GetFileName($Path)
    $recs = @()
    foreach ($s in @(Get-Prop $j 'per_session')) { $recs += (ConvertTo-SessionRecord 'large' $s $where) }
    return $recs
}

function Add-BarReasons($Why, $q, [string] $SamplesKey, [string] $CpuKey, [string] $AgentKey) {
    # The bar every compliant sample meets, whatever bar its record was given: returns the reasons it does not.
    $out = @($Why)
    $n = Get-FiniteNumber (Get-Prop $q $SamplesKey)
    if ($null -eq $n -or $n -lt $SamplerFloor) { $out += ($SamplesKey + ' ' + [string](Get-Prop $q $SamplesKey) + ', not a number of at least ' + $SamplerFloor) }
    $cpu = Get-FiniteNumber (Get-Prop $q $CpuKey)
    if ($null -eq $cpu -or $cpu -gt $BarCpuMedianPct) { $out += ($CpuKey + ' ' + [string](Get-Prop $q $CpuKey) + ', not a number at or under the quiet-host bar of ' + $BarCpuMedianPct + '%') }
    $ag = Get-FiniteNumber (Get-Prop $q $AgentKey)
    if ($null -eq $ag -or $ag -gt $BarAgentProcs) { $out += ($AgentKey + ' ' + [string](Get-Prop $q $AgentKey) + ', not a number at or under the quiet-host bar of ' + $BarAgentProcs) }
    $ownCpu = Get-FiniteNumber (Get-Prop $q 'bar_cpu_median_pct')
    $ownAg = Get-FiniteNumber (Get-Prop $q 'bar_agent_procs')
    if ($null -eq $ownCpu -or $ownCpu -gt $BarCpuMedianPct -or $null -eq $ownAg -or $ownAg -gt $BarAgentProcs) {
        $out += ('its own bar (' + [string](Get-Prop $q 'bar_cpu_median_pct') + '% CPU median, ' + [string](Get-Prop $q 'bar_agent_procs') +
                 ' agent processes) is looser than the quiet-host bar (' + $BarCpuMedianPct + '%, ' + $BarAgentProcs + ')')
    }
    return $out
}

function Add-DuplicateKeyReasons($Why, [string] $Raw, [string[]] $Keys) {
    $out = @($Why)
    foreach ($k in $Keys) {
        $n = Get-KeyCount $Raw $k
        if ($n -gt 1) { $out += ('the field ' + $k + ' is given ' + $n + ' times') }
    }
    return $out
}

function Read-T3QuietRerunJson([string] $Path, $j, [string] $Raw) {
    # The result t3-quiet-rerun.ps1 writes (t3-quiet-rerun.json; measured_at, no rendered_from). Its quiescence carries
    # bar_cpu_median_pct, bar_agent_procs, preflight_seconds, preflight_met, during_run_samples, during_run_cpu_median,
    # during_run_agent_procs_max, sampled_continuously, gate_overridden, COMPLIANT and, from dispatch 000334,
    # max_gap_seconds; run_window holds its first and last load sample, run_failure whether the run ended cleanly,
    # ledger the ledger it was written in, and t3.per_session fixture, i and unchecked.
    $q = Get-Prop $j 'quiescence'
    $why = @()
    if (-not (Test-IsTrue (Get-Prop $q 'COMPLIANT'))) { $why += 'COMPLIANT is not JSON true' }
    if (-not (Test-IsTrue (Get-Prop $q 'preflight_met'))) { $why += 'preflight_met is not JSON true' }
    if (-not (Test-IsTrue (Get-Prop $q 'sampled_continuously'))) { $why += 'sampled_continuously is not JSON true' }
    if (-not (Test-IsFalse (Get-Prop $q 'gate_overridden'))) { $why += 'gate_overridden is not JSON false: the quiescence gate was overridden, or the field is missing' }
    $pf = Get-FiniteNumber (Get-Prop $q 'preflight_seconds')
    if ($null -eq $pf -or $pf -lt $MinPreflightSeconds) { $why += ('preflight_seconds ' + [string](Get-Prop $q 'preflight_seconds') + ', not a number of at least ' + $MinPreflightSeconds) }
    $gap = Get-FiniteNumber (Get-Prop $q 'max_gap_seconds')
    if ($null -eq $gap -or $gap -gt $MaxSampleGapSeconds) { $why += ('max_gap_seconds ' + [string](Get-Prop $q 'max_gap_seconds') + ', not a number of at most ' + $MaxSampleGapSeconds + ': the load record is not shown continuous') }
    $why = @(Add-BarReasons $why $q 'during_run_samples' 'during_run_cpu_median' 'during_run_agent_procs_max')
    $fail = Get-Prop $j 'run_failure'
    if ($null -ne $fail -and ([string]$fail).Trim() -ne '') { $why += ('the run failed: ' + [string]$fail) }
    $why = @(Add-DuplicateKeyReasons $why $Raw @('COMPLIANT', 'preflight_met', 'sampled_continuously', 'gate_overridden', 'preflight_seconds',
        'max_gap_seconds', 'during_run_samples', 'during_run_cpu_median', 'during_run_agent_procs_max', 'bar_cpu_median_pct', 'bar_agent_procs',
        'run_failure', 'run_window', 'first_sample', 'last_sample', 'hook_host', 'preferred_host', 'supported', 'ledger', 'per_session'))
    return [pscustomobject]@{
        Shape = 'quiet-rerun'; Commit = [string](Get-Prop $j 'commit'); Why = $why
        Summary = ('continuous record: ' + [string](Get-Prop $q 'during_run_samples') + ' samples, CPU median ' + [string](Get-Prop $q 'during_run_cpu_median') +
                   '%, agent processes max ' + [string](Get-Prop $q 'during_run_agent_procs_max') + ', largest gap ' + [string](Get-Prop $q 'max_gap_seconds') + ' s')
        PerSession = @(Get-Prop (Get-Prop $j 't3') 'per_session')
        Window = (Get-Prop $j 'run_window')
        Ledger = [string](Get-Prop $j 'ledger')
        Configured = (Test-HasProp $j 'hook_host'); Raw = $j
    }
}

function Read-T3RenderJson([string] $Path, $j, [string] $Raw) {
    # The result t3-render-result.ps1 writes from a run's raw outputs (rendered_from; at v1.36.0 results\t3-quiet-rerun.json
    # and results\t3-sample1-1038\t3-render.json). Its quiescence carries bar_cpu_median_pct, bar_agent_procs, samples,
    # sampled_continuously_every_5s, cpu_median, agent_procs_max and COMPLIANT; run_window its first and last load
    # sample; t3.per_session fixture, i and unchecked. It records no pre-flight and no gap.
    $q = Get-Prop $j 'quiescence'
    $why = @()
    if (-not (Test-IsTrue (Get-Prop $q 'COMPLIANT'))) { $why += 'COMPLIANT is not JSON true' }
    if (-not (Test-IsTrue (Get-Prop $q 'sampled_continuously_every_5s'))) { $why += 'sampled_continuously_every_5s is not JSON true' }
    $why = @(Add-BarReasons $why $q 'samples' 'cpu_median' 'agent_procs_max')
    $why = @(Add-DuplicateKeyReasons $why $Raw @('COMPLIANT', 'sampled_continuously_every_5s', 'samples', 'cpu_median', 'agent_procs_max',
        'bar_cpu_median_pct', 'bar_agent_procs', 'run_window', 'first_sample', 'last_sample', 'per_session'))
    return [pscustomobject]@{
        Shape = 'render'; Commit = [string](Get-Prop $j 'commit'); Why = $why
        Summary = ('continuous record: ' + [string](Get-Prop $q 'samples') + ' samples, CPU median ' + [string](Get-Prop $q 'cpu_median') +
                   '%, agent processes max ' + [string](Get-Prop $q 'agent_procs_max'))
        PerSession = @(Get-Prop (Get-Prop $j 't3') 'per_session')
        Window = (Get-Prop $j 'run_window')
        Ledger = ''
        Configured = (Test-HasProp $j 'hook_host'); Raw = $j
    }
}

# ------------------------------------------------------------------ Clopper-Pearson, for information only
function Get-BinomialCdf([int] $x, [int] $n, [double] $p) {
    # P(X <= x) for X ~ Binomial(n, p), each term built in log space.
    if ($p -le 0.0) { return 1.0 }
    if ($p -ge 1.0) { if ($x -ge $n) { return 1.0 } else { return 0.0 } }
    $lp = [math]::Log($p); $lq = [math]::Log(1.0 - $p)
    $sum = 0.0; $logC = 0.0
    for ($k = 0; $k -le $x; $k++) {
        if ($k -gt 0) { $logC += [math]::Log(([double]($n - $k + 1)) / [double]$k) }
        $sum += [math]::Exp($logC + $k * $lp + ($n - $k) * $lq)
    }
    return $sum
}

function Get-ClopperPearsonUpper([int] $x, [int] $n) {
    # The upper end of the exact two-sided 95% interval: the rate p at which P(X <= x) = 0.025 (the convention of
    # docs/roadmap-ii/T3-COLD-START-FINDINGS.md section 5.4). Bisection; the CDF falls as p rises.
    if ($n -le 0) { return $null }
    if ($x -ge $n) { return 1.0 }
    $lo = 0.0; $hi = 1.0
    for ($it = 0; $it -lt 200; $it++) {
        $mid = ($lo + $hi) / 2.0
        if ((Get-BinomialCdf $x $n $mid) -gt 0.025) { $lo = $mid } else { $hi = $mid }
    }
    return (($lo + $hi) / 2.0)
}

# ------------------------------------------------------------------ one sample
function Read-T3Sample([string] $Folder) {
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { Stop-Refused ('not a folder: ' + $Folder) }
    $full = (Resolve-Path -LiteralPath $Folder).ProviderPath
    $label = Split-Path -Leaf $full
    $files = @()
    $m2 = @(); $m4b = @(); $quiet = @(); $other = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $full -File | Where-Object { $_.Extension -ieq '.json' } | Sort-Object Name)) {
        $sha = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $raw = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        $j = $null
        $shape = 'other'
        # Only a JSON object is a result: PowerShell 7 unwraps a one-element array that Windows PowerShell 5.1 does not.
        if ($raw.TrimStart([char]0xFEFF, [char]32, [char]9, [char]13, [char]10).StartsWith('{')) {
            try { $j = $raw | ConvertFrom-Json } catch { Stop-Refused ($label + ': cannot read ' + $f.Name + ' as JSON') }
            $shape = Get-ResultShape $j
        }
        $entry = [pscustomobject]@{ Name = $f.Name; Path = $f.FullName; Shape = $shape; Sha256 = $sha; Json = $j; Text = $raw }
        $files += $entry
        switch ($shape) {
            'm2' { $m2 += $entry }
            'm4b' { $m4b += $entry }
            'render' { $quiet += $entry }
            'quiet-rerun' { $quiet += $entry }
            default { $other += $entry }
        }
    }
    if ($m2.Count -ne 1 -or $m4b.Count -ne 1) {
        Stop-Refused ($label + ': a sample folder holds exactly one m2 block and one m4b block; found ' + $m2.Count + ' and ' + $m4b.Count)
    }
    if ($quiet.Count -gt 1) {
        Stop-Refused ($label + ': two quiet records (' + (($quiet | ForEach-Object { $_.Name }) -join ', ') + '); a sample has at most one')
    }

    $commits = @()
    foreach ($e in @($m2[0], $m4b[0])) {
        $c = ([string](Get-Prop $e.Json 'commit')).Trim()
        if ($c -eq '') { Stop-Refused ($label + ': ' + $e.Name + ' records no commit') }
        Assert-FullSha $c ($label + ': ' + $e.Name)
        $commits += $c
    }
    $cfgM2 = Get-ResultConfiguration $m2[0].Json ($label + ' ' + $m2[0].Name)
    $cfgM4b = Get-ResultConfiguration $m4b[0].Json ($label + ' ' + $m4b[0].Name)
    if ($cfgM2.HookHost -cne $cfgM4b.HookHost -or $cfgM2.PreferredHost -cne $cfgM4b.PreferredHost) {
        Stop-Refused ($label + ': its blocks ran different configurations (' + (Get-ConfigurationLabel $cfgM2) + '; ' + (Get-ConfigurationLabel $cfgM4b) + ')')
    }
    $sessions = @()
    $sessions += @(Read-M2Json $m2[0].Path $m2[0].Json)
    $sessions += @(Read-M4bJson $m4b[0].Path $m4b[0].Json)

    $record = $null
    if ($quiet.Count -eq 1) {
        $q = $quiet[0]
        if ($q.Shape -eq 'render') { $record = Read-T3RenderJson $q.Path $q.Json $q.Text } else { $record = Read-T3QuietRerunJson $q.Path $q.Json $q.Text }
        $rc = $record.Commit.Trim()
        if ($rc -eq '') { Stop-Refused ($label + ': ' + $q.Name + ' records no commit') }
        Assert-FullSha $rc ($label + ': ' + $q.Name)
        $commits += $rc
        if ($record.Configured) {
            $cfgQ = Get-ResultConfiguration $q.Json ($label + ' ' + $q.Name)
            if ($cfgQ.HookHost -cne $cfgM2.HookHost -or $cfgQ.PreferredHost -cne $cfgM2.PreferredHost) {
                Stop-Refused ($label + ': ' + $q.Name + ' records ' + (Get-ConfigurationLabel $cfgQ) + ' but its blocks ran ' + (Get-ConfigurationLabel $cfgM2))
            }
        }
        # The quiet record must describe these sessions: the same sessions, with the same NOT-checked counts.
        $listed = @{}
        foreach ($p in @($record.PerSession)) {
            if ($null -eq $p) { continue }
            $key = [string](Get-Prop $p 'fixture') + '#' + [string](Get-Prop $p 'i')
            if ($listed.ContainsKey($key)) { Stop-Refused ($label + ': ' + $q.Name + ' lists session ' + $key + ' twice') }
            $listed[$key] = [int](Get-Prop $p 'unchecked')
        }
        if ($listed.Count -ne $sessions.Count) {
            Stop-Refused ($label + ': ' + $q.Name + ' lists ' + $listed.Count + ' sessions but the blocks hold ' + $sessions.Count)
        }
        foreach ($s in $sessions) {
            $key = $s.Fixture + '#' + [string]$s.I
            if (-not $listed.ContainsKey($key)) { Stop-Refused ($label + ': ' + $q.Name + ' does not list ' + $key) }
            if ($listed[$key] -ne $s.NotChecked) {
                Stop-Refused ($label + ': ' + $q.Name + ' gives ' + $key + ' ' + $listed[$key] + ' NOT-checked edits, the block ' + $s.NotChecked)
            }
        }
    }
    $distinct = @($commits | Sort-Object -Unique)
    if ($distinct.Count -ne 1) { Stop-Refused ($label + ': its files are at different commits (' + ($distinct -join ', ') + ')') }

    # Compliance: a continuous record of these sessions that met the bar, and a full record of every session.
    $why = @()
    $noId = @($sessions | Where-Object { [string]::IsNullOrWhiteSpace($_.Sid) })
    $untimed = @($sessions | Where-Object { $null -eq $_.StartedAt -or $null -eq $_.EndedAt })
    $noDetail = @($sessions | Where-Object { -not $_.HasDetail })
    if ($noId.Count -gt 0) { $why += ('' + $noId.Count + ' session(s) without an id (sid)') }
    if ($untimed.Count -gt 0) { $why += ('' + $untimed.Count + ' session(s) without a start or end time') }
    if ($noDetail.Count -gt 0) { $why += ('' + $noDetail.Count + ' session(s) without a per-edit record (editDetail)') }
    if ($null -eq $record) {
        $boundary = ((Test-HasProp $m2[0].Json 'load_before') -or (Test-HasProp $m4b[0].Json 'load_before'))
        if ($boundary) { $why += 'no continuous quiet-host record: block-boundary load readings only (load_before and load_after)' }
        else { $why += 'no quiet-host record' }
    } else {
        $why += @($record.Why)
        # The record must be the continuous record of THESE sessions: its first and last load sample bracket every
        # session's start and end, within 15 s (about three sampling intervals) at either end.
        $first = ConvertTo-Instant (Get-Prop $record.Window 'first_sample'); $last = ConvertTo-Instant (Get-Prop $record.Window 'last_sample')
        if ($null -eq $first -or $null -eq $last) {
            $why += 'its quiet record has no sampling window (run_window), so it cannot show that it covered these sessions'
        } elseif ($untimed.Count -eq 0) {
            $minStart = @($sessions | ForEach-Object { $_.StartedAt } | Sort-Object)[0]
            $maxEnd = @($sessions | ForEach-Object { $_.EndedAt } | Sort-Object)[-1]
            if ($minStart -lt $first.AddSeconds(-$WindowSlackSeconds) -or $maxEnd -gt $last.AddSeconds($WindowSlackSeconds)) {
                $why += ('its quiet record (' + (Format-Instant $first) + ' to ' + (Format-Instant $last) + ') does not cover these sessions (' +
                         (Format-Instant $minStart) + ' to ' + (Format-Instant $maxEnd) + ')')
            }
        }
    }

    $small = @($sessions | Where-Object { $_.Fixture -eq 'small' }).Count
    $large = @($sessions | Where-Object { $_.Fixture -eq 'large' }).Count
    return [pscustomobject]@{
        Label = $label; Folder = $full; Commit = $distinct[0]
        Configuration = $cfgM2
        Files = $files; Other = $other
        QuietRecord = $(if ($null -eq $record) { $null } else { [pscustomobject]@{ File = $quiet[0].Name; Shape = $record.Shape; Summary = $record.Summary } })
        RecordSha256 = $(if ($null -eq $record) { '' } else { $quiet[0].Sha256 })
        LedgerRef = $(if ($null -eq $record) { '' } else { $record.Ledger })
        Sessions = $sessions; Small = $small; Large = $large
        Full = ($small -ge $FullSmall -and $large -ge $FullLarge)
        Compliant = ($why.Count -eq 0); Why = $why
        OverOne = @($sessions | Where-Object { $_.OverOne }).Count
        LateSessions = @($sessions | Where-Object { $_.Late -gt 0 }).Count
        CannotShow = @($sessions | Where-Object { -not $_.ShowsClause }).Count
    }
}

function Read-T3Ledger([string] $Path) {
    # t3-samples-taken.txt: '#' comment lines, then one tab-separated line per sample t3-quiet-rerun.ps1 wrote --
    # measured_at, commit, hook_host, preferred_host, run_tag, results_dir, countable (True when compliant and
    # complete), the SHA-256 of t3-quiet-rerun.json.
    $rows = @()
    $n = 0
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        $n++
        if ($line.Trim() -eq '' -or $line.StartsWith('#')) { continue }
        $f = $line.Split([char]9)
        if ($f.Count -ne 8 -or $f[7] -cnotmatch '^[0-9a-f]{64}$' -or ($f[6] -cne 'True' -and $f[6] -cne 'False')) { Stop-Refused ('the ledger ' + $Path + ' line ' + $n + ' is not a ledger line') }
        # A line whose commit is spelled otherwise cannot be told to be of this commit or not: refused, not passed over.
        Assert-FullSha $f[1] ('the ledger ' + $Path + ' line ' + $n)
        $rows += [pscustomobject]@{ MeasuredAt = $f[0]; Commit = $f[1]; HookHost = $f[2].ToLowerInvariant(); PreferredHost = $f[3].ToLowerInvariant()
                                    RunTag = $f[4]; ResultsDir = $f[5]; Countable = ($f[6] -ceq 'True'); Sha256 = $f[7] }
    }
    return $rows
}

# ------------------------------------------------------------------ the run
$result = [ordered]@{
    judge = [ordered]@{ path = $PSCommandPath; sha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant() }
    ruling = $Ruling
    rule = [ordered]@{
        min_sessions = $MinSessions; min_full_samples = $MinSamples; full_sample = ('' + $FullSmall + ' small-file and ' + $FullLarge + ' large-file sessions')
        max_sessions_over_one = $MaxSessionsOverOne; late_sessions_allowed = 0
        quiet_host_bar = [ordered]@{ cpu_median_pct = $BarCpuMedianPct; agent_procs = $BarAgentProcs; sampler_floor = $SamplerFloor
                                     min_preflight_seconds = $MinPreflightSeconds; max_sample_gap_seconds = $MaxSampleGapSeconds; window_slack_seconds = $WindowSlackSeconds }
    }
    judged_at = (Get-Date).ToString('o')
    verdict = $null; reason = $null; exit_code = $null
}
$exitCode = 9
try {
    $seen = @{}
    $samples = @()
    foreach ($folder in @($Sample)) {
        if ([string]::IsNullOrWhiteSpace($folder)) { Stop-Refused 'an empty sample folder name' }
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) { Stop-Refused ('not a folder: ' + $folder) }
        $key = (Resolve-Path -LiteralPath $folder).ProviderPath.TrimEnd('\', '/').ToLowerInvariant()
        if ($seen.ContainsKey($key)) { Stop-Refused ('the same folder is given twice: ' + $folder) }
        $seen[$key] = $true
        $samples += (Read-T3Sample $folder)
    }
    if ($samples.Count -eq 0) { Stop-Refused 'no sample' }

    # The same sample twice: a block file or quiet record, or a session, that two samples share.
    $fileSeen = @{}; $sessionSeen = @{}
    foreach ($s in $samples) {
        foreach ($f in @($s.Files | Where-Object { $_.Shape -ne 'other' })) {
            if ($fileSeen.ContainsKey($f.Sha256)) { Stop-Refused ('the same result file (' + $f.Shape + ') is in ' + $fileSeen[$f.Sha256] + ' and ' + $s.Label) }
            $fileSeen[$f.Sha256] = $s.Label
        }
        foreach ($x in $s.Sessions) {
            if ($x.Sid -eq '' -or $null -eq $x.StartedAt) { continue }
            $k = $x.Sid + '|' + $x.StartedAt.UtcTicks
            if ($sessionSeen.ContainsKey($k)) { Stop-Refused ('session ' + $x.Sid + ' started ' + (Format-Instant $x.StartedAt) + ' is in ' + $sessionSeen[$k] + ' and ' + $s.Label) }
            $sessionSeen[$k] = $s.Label
        }
    }

    # One commit and one configuration.
    $commitSet = @($samples | ForEach-Object { $_.Commit } | Sort-Object -Unique)
    if ($commitSet.Count -ne 1) {
        Stop-Refused ('samples from different commits: ' + (($samples | ForEach-Object { $_.Label + ' at ' + $_.Commit }) -join '; '))
    }
    $cfgSet = @($samples | ForEach-Object { Get-ConfigurationLabel $_.Configuration } | Sort-Object -Unique)
    if ($cfgSet.Count -ne 1) {
        Stop-Refused ('samples of different configurations: ' + (($samples | ForEach-Object { $_.Label + ': ' + (Get-ConfigurationLabel $_.Configuration) }) -join '; '))
    }
    $cfg = $samples[0].Configuration

    # The ledger: every sample it records for this configuration at this commit must be given.
    $ledgerInfo = $null
    $naming = @($samples | Where-Object { -not [string]::IsNullOrWhiteSpace($_.LedgerRef) })
    if ($naming.Count -gt 0) {
        $paths = @()
        foreach ($s in $naming) {
            $lp = Join-Path $s.Folder $s.LedgerRef
            if (-not (Test-Path -LiteralPath $lp -PathType Leaf)) { Stop-Refused ($s.Label + ' was recorded in the ledger ' + $lp + ', which is missing') }
            $paths += (Resolve-Path -LiteralPath $lp).ProviderPath.ToLowerInvariant()
        }
        $ledgerPaths = @($paths | Sort-Object -Unique)
        if ($ledgerPaths.Count -ne 1) { Stop-Refused ('the samples were recorded in different ledgers: ' + ($ledgerPaths -join '; ')) }
        # Compared lower-cased; shown as the file system spells it.
        $ledgerShown = (Resolve-Path -LiteralPath (Join-Path $naming[0].Folder $naming[0].LedgerRef)).ProviderPath
        $rows = @(Read-T3Ledger $ledgerShown)
        $mine = @($rows | Where-Object { $_.Commit -ceq $commitSet[0] -and $_.HookHost -ceq $cfg.HookHost -and $_.PreferredHost -ceq $cfg.PreferredHost })
        $given = @{}
        foreach ($s in $samples) { if ($s.RecordSha256 -ne '') { $given[$s.RecordSha256] = $s.Label } }
        $mustGive = @($mine | Where-Object { $_.Countable })
        foreach ($r in $mustGive) {
            if (-not $given.ContainsKey($r.Sha256)) {
                Stop-Refused ('the ledger ' + $ledgerShown + ' records a countable sample of this configuration at this commit that was not given (measured ' +
                              $r.MeasuredAt + ', run tag ' + $r.RunTag + ', results ' + $r.ResultsDir + '); give every sample taken')
            }
        }
        $mineShas = @{}
        foreach ($r in $mine) { $mineShas[$r.Sha256] = $true }
        foreach ($s in $naming) {
            if (-not $mineShas.ContainsKey($s.RecordSha256)) { Stop-Refused ($s.Label + ' names the ledger ' + $ledgerShown + ' but is not recorded in it for this configuration at this commit') }
        }
        $ledgerInfo = [ordered]@{ path = $ledgerShown; rows = $rows.Count; rows_this_configuration_and_commit = $mine.Count
                                  countable_rows = $mustGive.Count; every_countable_one_given = $true }
    }

    # The judged sessions: every session of every compliant sample.
    $compliant = @($samples | Where-Object { $_.Compliant })
    $fullCompliant = @($compliant | Where-Object { $_.Full }).Count
    $judged = @()
    foreach ($s in $compliant) { $judged += @($s.Sessions) }
    $overOne = @($judged | Where-Object { $_.OverOne }).Count
    $lateSessions = @($judged | Where-Object { $_.Late -gt 0 }).Count
    $eligible = @($judged | Where-Object { $_.ShowsClause }).Count
    $cpUpper = $null
    if ($judged.Count -gt 0) { $cpUpper = Get-ClopperPearsonUpper $overOne $judged.Count }

    $missedByCount = ($overOne -gt $MaxSessionsOverOne)
    $missedByLate = ($lateSessions -ge 1)
    if (-not $cfg.Supported) {
        $verdict = 'NOT-JUDGED'
        $reason = ('the hooks ran under ' + $cfg.HookHost + ', which docs/platform-support.md does not support (the hooks require pwsh); the counts are disclosure only')
        $exitCode = 4
    } elseif ($missedByCount -or $missedByLate) {
        $verdict = 'MISSED'
        $parts = @()
        if ($missedByCount) { $parts += ('' + $overOne + ' compliant sessions over one, more than ' + $MaxSessionsOverOne) }
        if ($missedByLate) { $parts += ('' + $lateSessions + ' compliant session(s) with a NOT-checked edit after the first checked edit') }
        $reason = ($parts -join '; ') + ' -- a miss is not rescued by more sessions'
        $exitCode = 1
    } elseif ($eligible -ge $MinSessions -and $fullCompliant -ge $MinSamples) {
        $verdict = 'MET'
        $reason = ('' + $eligible + ' compliant sessions from ' + $compliant.Count + ' compliant samples (' + $fullCompliant + ' full): ' + $overOne + ' over one (at most ' + $MaxSessionsOverOne + '), none late')
        $exitCode = 0
    } else {
        $verdict = 'INSUFFICIENT'
        $missingSessions = [math]::Max(0, $MinSessions - $eligible)
        $missingSamples = [math]::Max(0, $MinSamples - $fullCompliant)
        $parts = @()
        if ($missingSessions -gt 0) { $parts += ('' + $missingSessions + ' compliant session(s) missing (' + $eligible + ' of ' + $MinSessions + ' that show the cold-start clause)') }
        if ($missingSamples -gt 0) { $parts += ('' + $missingSamples + ' compliant full sample(s) of 15 missing (' + $fullCompliant + ' of ' + $MinSamples + ')') }
        $reason = ($parts -join '; ')
        $result['missing_sessions'] = $missingSessions
        $result['missing_samples'] = $missingSamples
        $exitCode = 3
    }

    $result['commit'] = $commitSet[0]
    $result['configuration'] = [ordered]@{
        hook_host = $cfg.HookHost; preferred_host = $cfg.PreferredHost; supported = $cfg.Supported
        label = (Get-ConfigurationLabel $cfg); source = $cfg.Source
    }
    $result['ledger'] = $ledgerInfo
    $result['samples'] = @($samples | ForEach-Object {
        $s = $_
        [ordered]@{
            label = $s.Label; folder = $s.Folder; commit = $s.Commit
            sessions = $s.Sessions.Count; small = $s.Small; large = $s.Large; full = $s.Full
            over_one = $s.OverOne; late_sessions = $s.LateSessions; cannot_show_cold_start_clause = $s.CannotShow
            quiet_record = $s.QuietRecord
            compliant = $s.Compliant; excluded_because = @($s.Why)
            files = @($s.Files | ForEach-Object { [ordered]@{ name = $_.Name; shape = $_.Shape; sha256 = $_.Sha256 } })
            per_session = @($s.Sessions | ForEach-Object {
                [ordered]@{ fixture = $_.Fixture; i = $_.I; not_checked = $_.NotChecked; first_checked_edit = $_.FirstChecked
                            edits_after_first_checked = $_.AfterFirstChecked; late = $_.Late; shows_cold_start_clause = $_.ShowsClause }
            })
        }
    })
    $result['totals'] = [ordered]@{
        samples_given = $samples.Count; samples_compliant = $compliant.Count; samples_compliant_full = $fullCompliant
        sessions_judged = $judged.Count
        sessions_judged_small = @($judged | Where-Object { $_.Fixture -eq 'small' }).Count
        sessions_judged_large = @($judged | Where-Object { $_.Fixture -eq 'large' }).Count
        sessions_over_one = $overOne; sessions_late = $lateSessions
        sessions_showing_cold_start_clause = $eligible
        over_one_rate_cp95_upper = $(if ($null -eq $cpUpper) { $null } else { [math]::Round($cpUpper, 4) })
        over_one_rate_cp95_note = 'upper end of the exact two-sided 95% Clopper-Pearson interval, over the judged sessions; information only, it decides nothing'
    }
    $result['verdict'] = $verdict
    $result['reason'] = $reason

    Write-Host ('T3 JUDGE -- ' + $Ruling)
    Write-Host ('  commit        : ' + $commitSet[0])
    Write-Host ('  configuration : ' + (Get-ConfigurationLabel $cfg) + '  [from the ' + $cfg.Source + ']')
    Write-Host ('  samples       : ' + $samples.Count + ' given, ' + $compliant.Count + ' compliant (' + $fullCompliant + ' full samples of 15)')
    if ($null -ne $ledgerInfo) { Write-Host ('  ledger        : ' + $ledgerInfo.path + ' -- ' + $ledgerInfo.rows_this_configuration_and_commit + ' sample(s) of this configuration at this commit, ' + $ledgerInfo.countable_rows + ' countable, every countable one given') }
    else { Write-Host '  ledger        : none named by these samples, so a sample left out cannot be seen' }
    foreach ($s in $samples) {
        $state = 'compliant'
        if (-not $s.Compliant) { $state = 'EXCLUDED' }
        Write-Host ('    ' + $s.Label + ': ' + $s.Sessions.Count + ' sessions (' + $s.Small + ' small + ' + $s.Large + ' large), over one ' + $s.OverOne +
            ', late ' + $s.LateSessions + ', cannot show the cold-start clause ' + $s.CannotShow + ' -- ' + $state)
        if ($null -ne $s.QuietRecord) { Write-Host ('      quiet record ' + $s.QuietRecord.File + ' (' + $s.QuietRecord.Shape + '): ' + $s.QuietRecord.Summary) }
        foreach ($w in @($s.Why)) { Write-Host ('      excluded because: ' + $w) }
        foreach ($o in @($s.Other)) { Write-Host ('      not read: ' + $o.Name + ' (not a T3 result shape)') }
    }
    Write-Host ('  judged        : ' + $judged.Count + ' sessions of compliant samples; over one ' + $overOne + ' (at most ' + $MaxSessionsOverOne +
        '); late ' + $lateSessions + ' (none allowed); showing the cold-start clause ' + $eligible + ' (at least ' + $MinSessions + ', and ' + $MinSamples + ' full samples, for MET)')
    if ($null -ne $cpUpper) {
        Write-Host ('  information   : over-one rate ' + $overOne + ' of ' + $judged.Count + ', upper end of the two-sided 95% Clopper-Pearson interval ' +
            [math]::Round(100.0 * $cpUpper, 1) + '% (decides nothing)')
    }
    Write-Host ('  T3 VERDICT    : ' + $verdict + ' -- ' + $reason)
}
catch {
    $msg = $_.Exception.Message
    if ($msg.StartsWith('REFUSED: ')) {
        $result['verdict'] = 'REFUSED'
        $result['reason'] = $msg.Substring(9)
        $exitCode = 2
        Write-Host ('T3 JUDGE -- ' + $Ruling)
        Write-Host ('  T3 VERDICT    : REFUSED -- ' + $msg.Substring(9))
    } else {
        $result['verdict'] = 'ERROR'
        $result['reason'] = $msg
        $exitCode = 9
        Write-Host ('T3 JUDGE ERROR: ' + $msg)
    }
}
$result['exit_code'] = $exitCode
if (-not [string]::IsNullOrWhiteSpace($JsonOut)) {
    # Resolved against this session's location: a .NET call resolves a relative path against the process directory.
    $JsonOut = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($JsonOut)
    $dir = Split-Path -Parent $JsonOut
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = ($result | ConvertTo-Json -Depth 10) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($JsonOut, $text + "`n", (New-Object System.Text.UTF8Encoding($false)))
}
exit $exitCode
