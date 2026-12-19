#Requires -Version 5.1
<#
    t3-judge.ps1 -- the verdict on SLO T3 for ONE host configuration at ONE commit, by ruling R12 of 2026-09-05 (R-F),
    which Mike Andersen decided on 2026-12-18. The ruling is quoted verbatim in docs/roadmap-ii/SLO-BASELINES.md, block
    "Ruling R12 decided -- recorded 2026-12-18". Dispatch 000334, ruling T3B-R2. ASCII only.

    IT NEVER MEASURES. It reads the result files of T3 samples the harness already wrote and derives the verdict from
    them, so the same files always give the same verdict. A single sample is still rendered by t3-render-result.ps1.

    INPUT. -Sample takes one folder per sample. The judge tells a sample's files apart by their shape, never by their
    names, and reads only the .json files directly in the folder:
      m2 block      what measure.ps1 writes for block m2 (m2.json; the freeze keeps copies as t3-rerun-m2.json and
                    ps51-m2.json): the small-file cold-start sessions, each with its per-edit record (editDetail)
      m4b block     what measure.ps1 writes for block m4b (m4b.json, t3-rerun-m4b.json, ps51-m4b.json): the large-file
                    sessions, each with its per-edit record
      quiet record  the result t3-quiet-rerun.ps1 writes (results\t3-quiet-rerun.json), or the one t3-render-result.ps1
                    writes from a run's raw outputs (also results\t3-quiet-rerun.json, or t3-render.json where a freeze
                    kept one): the sample's continuous load record and its per-session counts
    A folder must hold exactly one m2 block and one m4b block, and at most one quiet record. Every other .json file in it
    is listed as not read.

    IT REFUSES (verdict REFUSED, exit 2, nothing judged):
      - samples at different commits, or of different host configurations (the hooks' host and the preferred host)
      - a sample whose own files disagree: their commits, their configuration, or the quiet record's per-session counts
        against the blocks'
      - a session whose NOT-checked count disagrees with its own per-edit record
      - the same sample twice: a folder given twice, a block file given twice, or a session (its id and start time)
        appearing twice
      - a folder that is missing, that does not hold exactly one m2 block and one m4b block, or that holds two quiet
        records; a result whose configuration cannot be read

    WHAT IT COUNTS, per session and from its per-edit record: its NOT-checked edits (an edit the harness did not classify
    as checked: measure.ps1, Invoke-Edit), whether it has more than one (over one), and its NOT-checked edits after its
    first checked edit (late).

    COMPLIANT. Only sessions of compliant samples are judged. A sample is compliant when its quiet record shows a
    continuous load record that met the quiet-host bar: COMPLIANT true, sampled continuously, at least 20 samples (the
    sampler floor t3-render-result.ps1 applies), a CPU median at or under its bar and an agent-process maximum at or
    under its bar, and, in t3-quiet-rerun.ps1's record, a pre-flight that met the bar and no run failure. A sample with
    no quiet record -- block-boundary load readings only, as the v1.36.0 run-quant sample and 5.1 arm have -- is
    excluded, and so is one that fails any of these or has a session without a per-edit record. Every exclusion is
    reported with its reason.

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
      MET           otherwise, when at least 45 compliant sessions that show the cold-start clause, from at least 3
                    compliant samples, are judged.
      INSUFFICIENT  otherwise; it says how many sessions and samples are missing.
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
$SamplerFloor = 20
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
    if ($null -eq $uField) { Stop-Refused ($name + ': no unchecked count') }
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
        Sid = [string](Get-Prop $Raw 'sid'); StartedAt = [string](Get-Prop $Raw 'startedAt')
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
    # startedAt and editDetail[]; from dispatch 000334 also editsAfterFirstChecked and late.
    $where = [System.IO.Path]::GetFileName($Path)
    $recs = @()
    foreach ($s in @(Get-Prop $j 'sessions')) { $recs += (ConvertTo-SessionRecord 'small' $s $where) }
    return $recs
}

function Read-M4bJson([string] $Path, $j) {
    # measure.ps1 block m4b (m4b.json; t3-rerun-m4b.json and ps51-m4b.json are the freeze's copies). Its sessions field
    # is a COUNT; the records are per_session[], each with i, unchecked (over every edit of the fixed attempt cap), sid,
    # startedAt and editDetail[].
    $where = [System.IO.Path]::GetFileName($Path)
    $recs = @()
    foreach ($s in @(Get-Prop $j 'per_session')) { $recs += (ConvertTo-SessionRecord 'large' $s $where) }
    return $recs
}

function Read-T3QuietRerunJson([string] $Path, $j) {
    # The result t3-quiet-rerun.ps1 writes (results\t3-quiet-rerun.json; measured_at, no rendered_from). Its quiescence
    # carries preflight_met, during_run_samples, during_run_cpu_median, during_run_agent_procs_max, sampled_continuously
    # and COMPLIANT; run_failure says whether the run ended cleanly; t3.per_session lists fixture, i and unchecked.
    $q = Get-Prop $j 'quiescence'
    $why = @()
    if ((Get-Prop $q 'COMPLIANT') -ne $true) { $why += 'COMPLIANT is not true' }
    if ((Get-Prop $q 'preflight_met') -ne $true) { $why += 'the pre-flight did not meet the bar' }
    if ((Get-Prop $q 'sampled_continuously') -ne $true) { $why += 'not sampled continuously' }
    $n = Get-Prop $q 'during_run_samples'
    if ($null -eq $n -or [int]$n -lt $SamplerFloor) { $why += ('' + [string]$n + ' load samples, under the floor of ' + $SamplerFloor) }
    $cpu = Get-Prop $q 'during_run_cpu_median'; $cpuBar = Get-Prop $q 'bar_cpu_median_pct'
    if ($null -eq $cpu -or $null -eq $cpuBar -or [double]$cpu -gt [double]$cpuBar) { $why += ('CPU median ' + [string]$cpu + '% against a bar of ' + [string]$cpuBar + '%') }
    $ag = Get-Prop $q 'during_run_agent_procs_max'; $agBar = Get-Prop $q 'bar_agent_procs'
    if ($null -eq $ag -or $null -eq $agBar -or [double]$ag -gt [double]$agBar) { $why += ('agent processes ' + [string]$ag + ' against a bar of ' + [string]$agBar) }
    if ((Get-Prop $q 'gate_overridden') -eq $true) { $why += 'the quiescence gate was overridden' }
    $fail = Get-Prop $j 'run_failure'
    if ($null -ne $fail -and ([string]$fail).Trim() -ne '') { $why += ('the run failed: ' + [string]$fail) }
    return [pscustomobject]@{
        Shape = 'quiet-rerun'; Commit = [string](Get-Prop $j 'commit'); Why = $why
        Summary = ('continuous record: ' + [string]$n + ' samples, CPU median ' + [string]$cpu + '% (bar ' + [string]$cpuBar + '%), agent processes max ' + [string]$ag)
        PerSession = @(Get-Prop (Get-Prop $j 't3') 'per_session')
        Configured = (Test-HasProp $j 'hook_host'); Raw = $j
    }
}

function Read-T3RenderJson([string] $Path, $j) {
    # The result t3-render-result.ps1 writes from a run's raw outputs (rendered_from; at v1.36.0 results\t3-quiet-rerun.json
    # and results\t3-sample1-1038\t3-render.json). Its quiescence carries samples, sampled_continuously_every_5s,
    # cpu_median, agent_procs_max and COMPLIANT; t3.per_session lists fixture, i and unchecked.
    $q = Get-Prop $j 'quiescence'
    $why = @()
    if ((Get-Prop $q 'COMPLIANT') -ne $true) { $why += 'COMPLIANT is not true' }
    if ((Get-Prop $q 'sampled_continuously_every_5s') -ne $true) { $why += 'not sampled continuously' }
    $n = Get-Prop $q 'samples'
    if ($null -eq $n -or [int]$n -lt $SamplerFloor) { $why += ('' + [string]$n + ' load samples, under the floor of ' + $SamplerFloor) }
    $cpu = Get-Prop $q 'cpu_median'; $cpuBar = Get-Prop $q 'bar_cpu_median_pct'
    if ($null -eq $cpu -or $null -eq $cpuBar -or [double]$cpu -gt [double]$cpuBar) { $why += ('CPU median ' + [string]$cpu + '% against a bar of ' + [string]$cpuBar + '%') }
    $ag = Get-Prop $q 'agent_procs_max'; $agBar = Get-Prop $q 'bar_agent_procs'
    if ($null -eq $ag -or $null -eq $agBar -or [double]$ag -gt [double]$agBar) { $why += ('agent processes ' + [string]$ag + ' against a bar of ' + [string]$agBar) }
    return [pscustomobject]@{
        Shape = 'render'; Commit = [string](Get-Prop $j 'commit'); Why = $why
        Summary = ('continuous record: ' + [string]$n + ' samples, CPU median ' + [string]$cpu + '% (bar ' + [string]$cpuBar + '%), agent processes max ' + [string]$ag)
        PerSession = @(Get-Prop (Get-Prop $j 't3') 'per_session')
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
        $j = $null
        try { $j = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $j = $null }
        $shape = 'other'
        if ($null -ne $j) { $shape = Get-ResultShape $j }
        $entry = [pscustomobject]@{ Name = $f.Name; Path = $f.FullName; Shape = $shape; Sha256 = $sha; Json = $j }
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
        if ($q.Shape -eq 'render') { $record = Read-T3RenderJson $q.Path $q.Json } else { $record = Read-T3QuietRerunJson $q.Path $q.Json }
        $rc = $record.Commit.Trim()
        if ($rc -eq '') { Stop-Refused ($label + ': ' + $q.Name + ' records no commit') }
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

    # Compliance: a continuous record that met the bar, and a per-edit record for every session.
    $why = @()
    if ($null -eq $record) {
        $boundary = ((Test-HasProp $m2[0].Json 'load_before') -or (Test-HasProp $m4b[0].Json 'load_before'))
        if ($boundary) { $why += 'no continuous quiet-host record: block-boundary load readings only (load_before and load_after)' }
        else { $why += 'no quiet-host record' }
    } else {
        $why += @($record.Why)
    }
    $noDetail = @($sessions | Where-Object { -not $_.HasDetail })
    if ($noDetail.Count -gt 0) { $why += ('' + $noDetail.Count + ' session(s) without a per-edit record (editDetail)') }

    $small = @($sessions | Where-Object { $_.Fixture -eq 'small' }).Count
    $large = @($sessions | Where-Object { $_.Fixture -eq 'large' }).Count
    return [pscustomobject]@{
        Label = $label; Folder = $full; Commit = $distinct[0]
        Configuration = $cfgM2
        Files = $files; Other = $other
        QuietRecord = $(if ($null -eq $record) { $null } else { [pscustomobject]@{ File = $quiet[0].Name; Shape = $record.Shape; Summary = $record.Summary } })
        Sessions = $sessions; Small = $small; Large = $large
        Compliant = ($why.Count -eq 0); Why = $why
        OverOne = @($sessions | Where-Object { $_.OverOne }).Count
        LateSessions = @($sessions | Where-Object { $_.Late -gt 0 }).Count
        CannotShow = @($sessions | Where-Object { -not $_.ShowsClause }).Count
    }
}

# ------------------------------------------------------------------ the run
$result = [ordered]@{
    judge = [ordered]@{ path = $PSCommandPath; sha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant() }
    ruling = $Ruling
    rule = [ordered]@{
        min_sessions = $MinSessions; min_samples = $MinSamples; max_sessions_over_one = $MaxSessionsOverOne
        late_sessions_allowed = 0; sampler_floor = $SamplerFloor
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

    # The same sample twice: a block file, or a session, that two samples share.
    $blockSeen = @{}; $sessionSeen = @{}
    foreach ($s in $samples) {
        foreach ($f in @($s.Files | Where-Object { $_.Shape -eq 'm2' -or $_.Shape -eq 'm4b' })) {
            if ($blockSeen.ContainsKey($f.Sha256)) { Stop-Refused ('the same block file is in ' + $blockSeen[$f.Sha256] + ' and ' + $s.Label) }
            $blockSeen[$f.Sha256] = $s.Label
        }
        foreach ($x in $s.Sessions) {
            if ($x.Sid -eq '' -or $x.StartedAt -eq '') { continue }
            $k = $x.Sid + '|' + $x.StartedAt
            if ($sessionSeen.ContainsKey($k)) { Stop-Refused ('session ' + $x.Sid + ' started ' + $x.StartedAt + ' is in ' + $sessionSeen[$k] + ' and ' + $s.Label) }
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

    # The judged sessions: every session of every compliant sample.
    $compliant = @($samples | Where-Object { $_.Compliant })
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
    } elseif ($eligible -ge $MinSessions -and $compliant.Count -ge $MinSamples) {
        $verdict = 'MET'
        $reason = ('' + $eligible + ' compliant sessions from ' + $compliant.Count + ' compliant samples: ' + $overOne + ' over one (at most ' + $MaxSessionsOverOne + '), none late')
        $exitCode = 0
    } else {
        $verdict = 'INSUFFICIENT'
        $missingSessions = [math]::Max(0, $MinSessions - $eligible)
        $missingSamples = [math]::Max(0, $MinSamples - $compliant.Count)
        $parts = @()
        if ($missingSessions -gt 0) { $parts += ('' + $missingSessions + ' compliant session(s) missing (' + $eligible + ' of ' + $MinSessions + ' that show the cold-start clause)') }
        if ($missingSamples -gt 0) { $parts += ('' + $missingSamples + ' compliant sample(s) missing (' + $compliant.Count + ' of ' + $MinSamples + ')') }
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
    $result['samples'] = @($samples | ForEach-Object {
        $s = $_
        [ordered]@{
            label = $s.Label; folder = $s.Folder; commit = $s.Commit
            sessions = $s.Sessions.Count; small = $s.Small; large = $s.Large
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
        samples_given = $samples.Count; samples_compliant = $compliant.Count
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
    Write-Host ('  samples       : ' + $samples.Count + ' given, ' + $compliant.Count + ' compliant')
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
        '); late ' + $lateSessions + ' (none allowed); showing the cold-start clause ' + $eligible + ' (at least ' + $MinSessions + ' from ' + $MinSamples + ' samples for MET)')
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
