#Requires -Version 5.1
# Exported counters carry an honest start (dispatch 000316, leg ER4 -- enterprise-review finding
# ER-F12, owner rulings ER4-R7 and ER4-R8).
#
# WHAT IS UNDER TEST. scripts/export-otel.ps1 renders the stats log (and the capture log) as OTLP
# sums that are cumulative and monotonic, recomputed on every run from the current log and its one
# rolled sibling. Each sum was stamped with a start time of the export itself, so every export
# claimed to begin a new series. Each sum now carries the timestamp of the oldest record in the
# window it summed: successive exports of one log form one series, and a rotation -- the rolled
# sibling replaced -- moves the start forward, which is the reset it is. Nothing else in the
# payload moves, and no host identifier is added: -Show and the docs say a fleet adds the writer
# identity at its collector.
#
# RED CONTROL. This file copied into the base tree (654f824) fails the same-start, oldest-record,
# capture-start, no-timestamp, -Show and docs cases there (every export stamps its own time; -Show
# has no such lines). Measured on both local hosts; recorded in the dispatch 000316 record.
#
# EVERY fixture lives under $TestDrive; the real logs are never read or written. ASCII only.

BeforeAll {
    $script:OsRepo = Split-Path -Parent $PSScriptRoot
    . (Join-Path $script:OsRepo 'scripts/lib/lsp-common.ps1')    # Add-ProcessArguments
    . (Join-Path $script:OsRepo 'scripts/lib/otel-common.ps1')
    $script:OsHost = (Get-Process -Id $PID).Path
    $script:OsExporter = Join-Path $script:OsRepo 'scripts/export-otel.ps1'
    $script:PinNow = [datetime]::SpecifyKind([datetime]'2026-09-09T20:00:00', [System.DateTimeKind]::Utc)

    function script:New-OsRow {
        # One stats row shaped as scripts/lsp-client.ps1 writes one; $Ts $null leaves `ts` out.
        param([AllowNull()][string]$Ts, [string]$Taken = 'daemon-analyze', [int]$Records = 2)
        $h = [ordered]@{}
        if ($null -ne $Ts) { $h['ts'] = $Ts }
        $h['path'] = 'C:/work/never-exported/a.ps1'; $h['ext'] = '.ps1'; $h['taken'] = $Taken; $h['cached'] = $false
        $h['connectMs'] = 3; $h['analysisMs'] = 120; $h['codeActionMs'] = 10; $h['totalMs'] = 140
        $h['records'] = $Records; $h['corrections'] = 1; $h['scopeApplied'] = $false; $h['scopeTotal'] = 2; $h['scopeSurfaced'] = 2
        return ($h | ConvertTo-Json -Compress)
    }

    function script:New-OsCaptureRow {
        param([string]$Ts, [string]$Hash)
        return ([ordered]@{ ts = $Ts; ruleId = 'PSAvoidUsingCmdletAliases'; severity = 'Warning'; source = 'PSScriptAnalyzer'
                hash = $Hash; file = 'a.ps1'; line = 3; col = 1; snippet = 'gci' } | ConvertTo-Json -Compress)
    }

    function script:Set-OsLog {
        param([string]$Path, [string[]]$Lines)
        [System.IO.File]::WriteAllText($Path, (($Lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    }

    function script:Invoke-OsExport {
        # The real exporter in a child process of this host. -OutFile, or -Show; never -Send.
        param([string]$Log, [string]$Capture, [string]$OutFile = '', [switch]$Show)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:OsHost
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $a = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:OsExporter, '-Path', $Log, '-CapturePath', $Capture)
        if ($Show) { $a += '-Show' } else { $a += @('-OutFile', $OutFile) }
        Add-ProcessArguments $psi $a
        if ($psi.EnvironmentVariables.ContainsKey('POWERSHELL_LSP_OTEL_ENDPOINT')) { $psi.EnvironmentVariables.Remove('POWERSHELL_LSP_OTEL_ENDPOINT') }
        $p = [System.Diagnostics.Process]::Start($psi)
        $o = $p.StandardOutput.ReadToEndAsync()
        $e = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { }; throw 'the exporter did not finish' }
        [void]$o.Wait(5000); [void]$e.Wait(5000)
        return [pscustomobject]@{ ExitCode = $p.ExitCode; Stdout = [string]$o.Result; Stderr = [string]$e.Result }
    }

    function script:Get-OsStarts {
        # Every startTimeUnixNano on every SUM point of a payload file, in order.
        param([string]$PayloadFile)
        $json = [System.IO.File]::ReadAllText($PayloadFile)
        return @([regex]::Matches($json, '"startTimeUnixNano":"(\d+)"') | ForEach-Object { $_.Groups[1].Value })
    }

    function script:Get-OsTimes {
        param([string]$PayloadFile)
        $json = [System.IO.File]::ReadAllText($PayloadFile)
        return @([regex]::Matches($json, '"timeUnixNano":"(\d+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    }

    function script:Get-OsNs {
        # The OTLP nanosecond string for an ISO 8601 instant, computed independently of the renderer.
        param([string]$Iso)
        $utc = [System.DateTimeOffset]::Parse($Iso, [System.Globalization.CultureInfo]::InvariantCulture).UtcDateTime
        $ms = [long][Math]::Floor(($utc - [datetime]::SpecifyKind([datetime]'1970-01-01', 'Utc')).TotalMilliseconds)
        return ([string]($ms * 1000000L))
    }
    $script:NoCapture = Join-Path $TestDrive 'no-capture.jsonl'
}

Describe 'ER4 otel-start: each cumulative sum starts at the oldest record it summed (dispatch 000316)' {
    It 'two exports of one unchanged log, taken apart in time, carry the same start -- the oldest summed record''s timestamp' {
        $log = Join-Path $TestDrive 'same.jsonl'
        Set-OsLog -Path $log -Lines @(
            (New-OsRow -Ts '2026-09-09T11:30:00.0000000-04:00'),
            (New-OsRow -Ts '2026-09-09T10:00:00.0000000-04:00' -Taken 'cache-hit'),
            (New-OsRow -Ts '2026-09-09T12:15:00.5000000-04:00'))
        $a = Join-Path $TestDrive 'same-a.json'
        $b = Join-Path $TestDrive 'same-b.json'
        (Invoke-OsExport -Log $log -Capture $script:NoCapture -OutFile $a).ExitCode | Should -Be 0
        Start-Sleep -Milliseconds 1200
        (Invoke-OsExport -Log $log -Capture $script:NoCapture -OutFile $b).ExitCode | Should -Be 0
        $sa = Get-OsStarts -PayloadFile $a
        $sb = Get-OsStarts -PayloadFile $b
        $sa.Count | Should -Be 5 -Because 'two edits buckets, then records, corrections and scope_trimmed'
        @($sa | Select-Object -Unique) | Should -Be @(Get-OsNs -Iso '2026-09-09T10:00:00.0000000-04:00')
        ($sb -join ',') | Should -BeExactly ($sa -join ',') -Because 'one unchanged log is one series'
        (Get-OsTimes -PayloadFile $a) | Should -Not -Be (Get-OsTimes -PayloadFile $b) -Because 'the two exports really were taken apart in time'
    }

    It 'after the rolled sibling is replaced, the start moves forward to the new oldest record' {
        $log = Join-Path $TestDrive 'rot.jsonl'
        Set-OsLog -Path ($log + '.1') -Lines @((New-OsRow -Ts '2026-09-08T08:00:00.0000000-04:00'))
        Set-OsLog -Path $log -Lines @((New-OsRow -Ts '2026-09-09T12:00:00.0000000-04:00'), (New-OsRow -Ts '2026-09-09T13:00:00.0000000-04:00'))
        $before = Join-Path $TestDrive 'rot-before.json'
        (Invoke-OsExport -Log $log -Capture $script:NoCapture -OutFile $before).ExitCode | Should -Be 0
        @(Get-OsStarts -PayloadFile $before | Select-Object -Unique) | Should -Be @(Get-OsNs -Iso '2026-09-08T08:00:00.0000000-04:00') -Because 'the rolled sibling holds the oldest record'
        # Rotation as the writer does it: the current log becomes the sibling, a new one starts.
        Copy-Item -LiteralPath $log -Destination ($log + '.1') -Force
        Set-OsLog -Path $log -Lines @((New-OsRow -Ts '2026-09-09T15:00:00.0000000-04:00'))
        $after = Join-Path $TestDrive 'rot-after.json'
        (Invoke-OsExport -Log $log -Capture $script:NoCapture -OutFile $after).ExitCode | Should -Be 0
        $newStart = @(Get-OsStarts -PayloadFile $after | Select-Object -Unique)
        $newStart | Should -Be @(Get-OsNs -Iso '2026-09-09T12:00:00.0000000-04:00')
        [decimal]$newStart[0] | Should -BeGreaterThan ([decimal](Get-OsNs -Iso '2026-09-08T08:00:00.0000000-04:00')) -Because 'a rotation shows as a reset'
    }

    It 'the shape sum starts at the oldest CAPTURE record and the stats sums at the oldest STATS record' {
        $log = Join-Path $TestDrive 'two.jsonl'
        $cap = Join-Path $TestDrive 'two-capture.jsonl'
        Set-OsLog -Path $log -Lines @((New-OsRow -Ts '2026-09-09T10:00:00.0000000-04:00'))
        Set-OsLog -Path $cap -Lines @((New-OsCaptureRow -Ts '2026-09-09T09:00:00.0000000-04:00' -Hash 'h1'),
            (New-OsCaptureRow -Ts '2026-09-07T09:30:00.0000000-04:00' -Hash 'h2'))
        $out = Join-Path $TestDrive 'two.json'
        (Invoke-OsExport -Log $log -Capture $cap -OutFile $out).ExitCode | Should -Be 0
        $payload = [System.IO.File]::ReadAllText($out) | ConvertFrom-Json
        $metrics = @($payload.resourceMetrics[0].scopeMetrics[0].metrics)
        foreach ($m in $metrics) {
            if ($null -eq $m.PSObject.Properties['sum']) { continue }
            $want = Get-OsNs -Iso '2026-09-09T10:00:00.0000000-04:00'
            if ($m.name -eq 'powershell_lsp.diagnostics.shapes') { $want = Get-OsNs -Iso '2026-09-07T09:30:00.0000000-04:00' }
            foreach ($pt in @($m.sum.dataPoints)) { [string]$pt.startTimeUnixNano | Should -BeExactly $want -Because $m.name }
        }
        @($metrics | Where-Object { $_.name -eq 'powershell_lsp.diagnostics.shapes' }).Count | Should -Be 1
    }

    It 'records with no usable timestamp are skipped when choosing the start, and counted' {
        $rows = @(
            ((New-OsRow -Ts $null) | ConvertFrom-Json),
            ((New-OsRow -Ts 'not a date') | ConvertFrom-Json),
            ((New-OsRow -Ts '2026-09-09T10:00:00.0000000-04:00') | ConvertFrom-Json),
            $null)
        $w = Get-OtelWindowStart -Records $rows
        $w.Usable | Should -Be 1
        $w.Unusable | Should -Be 2
        (Get-OtelUnixNano -When $w.Start) | Should -BeExactly (Get-OsNs -Iso '2026-09-09T10:00:00.0000000-04:00')
    }

    It 'with no usable timestamp at all, the export keeps the export time as its start -- and -Show says so' {
        $log = Join-Path $TestDrive 'nots.jsonl'
        Set-OsLog -Path $log -Lines @((New-OsRow -Ts $null), (New-OsRow -Ts 'yesterday-ish'))
        $out = Join-Path $TestDrive 'nots.json'
        (Invoke-OsExport -Log $log -Capture $script:NoCapture -OutFile $out).ExitCode | Should -Be 0
        $start = [decimal](@(Get-OsStarts -PayloadFile $out | Select-Object -Unique)[0])
        $time = [decimal](@(Get-OsTimes -PayloadFile $out)[0])
        [Math]::Abs($time - $start) | Should -BeLessThan 5000000000 -Because 'the fallback start is the moment of the export'
        $show = Invoke-OsExport -Log $log -Capture $script:NoCapture -Show
        $show.Stdout | Should -Match 'sums start at: the time of each export -- none of the 2 records carries a usable timestamp'
    }

    It 'PowerShell 7''s [datetime] and Windows PowerShell 5.1''s string read as one instant' {
        $iso = '2026-09-09T10:00:00.1234567-04:00'
        $asString = Get-OtelRecordInstant -Record ([pscustomobject]@{ ts = $iso })
        $asLocal = Get-OtelRecordInstant -Record ([pscustomobject]@{ ts = [System.DateTimeOffset]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime })
        $asOffset = Get-OtelRecordInstant -Record ([pscustomobject]@{ ts = [System.DateTimeOffset]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture) })
        $asString.Kind | Should -Be 'Utc'
        $asString.Ticks | Should -Be $asLocal.Ticks
        $asString.Ticks | Should -Be $asOffset.Ticks
        (Get-OtelUnixNano -When $asString) | Should -BeExactly (Get-OsNs -Iso $iso)
    }
}

Describe 'ER4 otel-invariant: only the start moves, and no writer identity is added (dispatch 000316)' {
    It 'apart from start times, a rendering is byte-identical to one with the start pinned the old way' {
        $rows = @(
            ((New-OsRow -Ts '2026-09-09T10:00:00.0000000-04:00') | ConvertFrom-Json),
            ((New-OsRow -Ts '2026-09-09T11:00:00.0000000-04:00' -Taken 'cache-hit' -Records 5) | ConvertFrom-Json))
        $cap = @(((New-OsCaptureRow -Ts '2026-09-09T09:00:00.0000000-04:00' -Hash 'h1') | ConvertFrom-Json))
        $fromData = (ConvertTo-OtelResourceMetrics -Records $rows -ServiceVersion '9.9.9-test' -Now $script:PinNow -CaptureRecords $cap) |
            ConvertTo-Json -Depth 12 -Compress
        $pinned = (ConvertTo-OtelResourceMetrics -Records $rows -ServiceVersion '9.9.9-test' -Now $script:PinNow -Start $script:PinNow -CaptureRecords $cap) |
            ConvertTo-Json -Depth 12 -Compress
        $fromData | Should -Not -BeExactly $pinned -Because 'the starts themselves did move'
        $norm = '"startTimeUnixNano":"S"'
        ($fromData -replace '"startTimeUnixNano":"\d+"', $norm) | Should -BeExactly ($pinned -replace '"startTimeUnixNano":"\d+"', $norm)
        @([regex]::Matches($fromData, '"startTimeUnixNano"')).Count | Should -Be 6
    }

    It 'the resource attributes are still exactly service.name and service.version' {
        $rows = @(((New-OsRow -Ts '2026-09-09T10:00:00.0000000-04:00') | ConvertFrom-Json))
        $p = ConvertTo-OtelResourceMetrics -Records $rows -ServiceVersion '9.9.9-test' -Now $script:PinNow
        @($p.resourceMetrics[0].resource.attributes | ForEach-Object { $_.key }) | Should -Be @('service.name', 'service.version')
    }

    It '-Show prints when the sums start and the writer-identity line' {
        $log = Join-Path $TestDrive 'show.jsonl'
        Set-OsLog -Path $log -Lines @((New-OsRow -Ts '2026-09-09T10:00:00.0000000-04:00'))
        $r = Invoke-OsExport -Log $log -Capture $script:NoCapture -Show
        $r.ExitCode | Should -Be 0
        $r.Stdout | Should -Match ([regex]::Escape('sums start at: 2026-09-09T14:00:00.0000000Z'))
        $r.Stdout | Should -Match 'writer identity: none in the payload'
        $r.Stdout | Should -Match 'a fleet must add the writer identity, which host or instance sent it, at its collector'
    }

    It 'the docs say it too: configuration.md and fleet-deployment.md' -ForEach @(
        @{ Doc = 'docs/configuration.md' },
        @{ Doc = 'docs/fleet-deployment.md' }
    ) {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:OsRepo $Doc))
        $text | Should -Match 'writer identity'
        $text | Should -Match 'oldest record'
    }
}
