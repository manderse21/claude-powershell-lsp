#Requires -Version 5.1

# Integration regression tests (Pester 5): drive the REAL daemon end to end.
# Needs PSES + PSScriptAnalyzer bootstrapped (the BeforeAll does it idempotently)
# and named pipes. Runs on Windows, Linux, and macOS (named pipes map to Unix domain
# sockets on .NET); only genuinely unsupported platforms are skipped -- see the
# discovery-time gate below.

# Discovery-time platform gate for -Skip (StrictMode-safe; PS 5.1 has no $IsWindows/$IsLinux).
# Integration runs on Windows, Linux, and macOS; other platforms stay skipped.
$script:OnWindows = if (Test-Path 'Variable:\IsWindows') { [bool]$IsWindows } else { $true }
$script:OnLinux = (Test-Path 'Variable:\IsLinux') -and [bool]$IsLinux
$script:OnMacOS = (Test-Path 'Variable:\IsMacOS') -and [bool]$IsMacOS
$script:SkipIntegration = -not ($script:OnWindows -or $script:OnLinux -or $script:OnMacOS)

Describe 'Integration: suite-start daemon census (dispatch 000078)' -Skip:$script:SkipIntegration {
    # WARN-not-FAIL guard (dispatch 000078 OQ3 recommendation). A read-only census of any
    # pre-existing suite-owned daemon at suite-start. On a multi-tenant host a strict FAIL is
    # too disruptive (a co-developer's interrupted run would block the whole suite), and the
    # real cure is the per-block + suite-final reap, not a gate -- so this only REPORTS. It
    # never kills here (no per-run record yet to scope a kill precisely; the suite-final
    # backstop does the verified sweep). Flip the It to a failing assertion if Mike prefers strict.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        $script:Pre000078 = @(Get-IntegrationDaemonLeak)
        # DIRECTORY census, the baseline half of the zero-net-new-roots backstop (dispatch
        # 000295). Names only, taken BEFORE anything in this run mints a root, so the
        # suite-final assertion can compute a SET DIFFERENCE. Whatever already sat here
        # pre-dates this run and belongs to R29's separate hand sweep, never to this suite.
        $script:PreRootCensus295 = @(Get-ChildItem -Path ([IO.Path]::GetTempPath()) -Directory -Filter 'psls*' -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty Name)
        foreach ($d in $script:Pre000078) {
            Write-Warning ('dispatch 000078: pre-existing suite-owned daemon at suite-start (pid=' + $d.Id +
                ' session=' + $d.SessionId + '); a prior run leaked it -- the suite-final backstop will sweep it.')
        }
    }
    It 'the read-only daemon census runs without error (informational; pre-existing leaks are WARNed, never failed)' {
        { Get-IntegrationDaemonLeak } | Should -Not -Throw
    }
}

Describe 'Integration: warm-start daemon (Windows + Linux + macOS)' -Skip:$script:SkipIntegration {

    BeforeAll {
        # Shared helpers (Add-ProcessArguments is cross-version: ArgumentList on
        # pwsh, quoted .Arguments on Windows PowerShell 5.1).
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Stop-IntegrationDaemon (info-independent reap, dispatch 000078)

        # Invoke-PluginHook comes from Integration.Common.ps1, dot-sourced above -- the ONE
        # definition every Describe now shares (dispatch 000292 collapsed ten copies onto it).
        $script:ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        # DataDir is a throwaway scratch root. Default: a temp subdir (local runs
        # unchanged). CI sets PSLS_TEST_DATA_DIR to a workspace path so the warm
        # daemon's logs land somewhere the workflow can upload as a diagnostic
        # artifact (essential for debugging the cross-platform bring-up).
        $script:DataDir = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        $script:Sid = 'pester-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:DataDir | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:DataDir

        # Idempotent bootstrap of PSES + pinned PSSA (no-op if already present).
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # Launch the daemon for this session via the real SessionStart hook.
        Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:DataDir | Out-Null

        $sf = Join-Path $script:DataDir ('session/' + $script:Sid + '.json')
        $script:DaemonInfo = $null
        for ($i = 0; $i -lt 40; $i++) {
            if (Test-Path $sf) { $o = Get-Content $sf -Raw | ConvertFrom-Json; if ($o.state -eq 'ready') { $script:DaemonInfo = $o; break } }
            Start-Sleep -Milliseconds 500
        }
    }

    AfterAll {
        # Reap by recorded session id, reading the session file FRESH so a daemon that
        # reached 'ready' after the bounded BeforeAll wait timed out is still reaped --
        # the dispatch 000078 leak vector the old `if ($null -ne $info)` guard missed.
        [void](Stop-IntegrationDaemon -SessionId $script:Sid -DataRoot $script:DataDir)
    }

    It 'brings up exactly one ready daemon' {
        $script:DaemonInfo | Should -Not -BeNullOrEmpty
        (Get-Process -Id $script:DaemonInfo.pid -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
    }

    It 'returns the PSScriptAnalyzer diagnostic, not the early parser publish (settled publish)' {
        # Fixture trips PSUseApprovedVerbs -- a PSSA rule PSES does NOT emit from
        # the parser pass. Getting it back proves the daemon waited for the
        # settled analyzer publish.
        $fix = Join-Path $script:DataDir 'pester-pssa-fixture.ps1'
        "function Frobnicate-Pester {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $out | Should -Match 'PSUseApprovedVerbs'
    }

    It 'surfaces the PSSA suggested fix text for a fixable finding (Track C)' {
        # An alias use trips PSAvoidUsingCmdletAliases, which carries a
        # SuggestedCorrection. The daemon's codeAction pass should thread the fix
        # ('Get-ChildItem') into the feedback block as a 'fix:' line.
        $fix = Join-Path $script:DataDir 'pester-alias-fixture.ps1'
        'gci' | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Match 'fix: Get-ChildItem'
    }

    # --- rule rationales (dispatch 000121, I0.1 slice-1) --------------------------------------
    # The four acceptance proofs: a PSSA finding carries its derived rationale; a rule that fires
    # many times renders its rationale ONCE; an owned finder carries its hand-authored rationale;
    # and a clean file's surface is byte-identical to pre-change (it emits nothing at all).

    It 'a PSSA finding carries its rationale line on additionalContext (000121; override 000142)' {
        # PSUseApprovedVerbs -> a 'why:' line on the live default surface. Adversarial control:
        # delete the 'why:' append in lsp-client.ps1 and this goes RED.
        #
        # Slice 2 (000142) replaced this rule's DERIVED text ('Cmdlet Verbs -- Checks that all
        # defined cmdlets use approved verbs') with a hand-authored override, so the assertion pins
        # the OVERRIDE and explicitly proves the derived text is GONE -- the same framing the
        # slice-1 Write-Host override test uses. This is the live-daemon proof that the override
        # layer actually reaches the default surface, not merely the table on disk.
        $fix = Join-Path $script:DataDir 'pester-rationale-pssa.ps1'
        "function Frobnicate-Rationale {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $ctx | Should -Match 'PSUseApprovedVerbs'
        $ctx | Should -Match 'why: An unapproved verb makes the command undiscoverable'
        $ctx | Should -Not -Match 'why: Cmdlet Verbs'
    }

    It 'a repeated rule renders its rationale exactly ONCE per file (per-rule dedup, 000121)' {
        # Three unapproved-verb functions -> three PSUseApprovedVerbs findings, ONE 'why:' line.
        # This is the length-budget property: the rationale is per RULE, not per finding.
        # Adversarial control: drop the $renderedRules dedup and the count becomes 3.
        $fix = Join-Path $script:DataDir 'pester-rationale-dedup.ps1'
        @(
            'function Frobnicate-One { Get-Process }'
            'function Frobnicate-Two { Get-Process }'
            'function Frobnicate-Three { Get-Process }'
        ) -join "`n" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        # The rule fired at least 3 times (non-vacuous: if it fired once the dedup claim is empty)...
        ([regex]::Matches($ctx, 'PSUseApprovedVerbs')).Count | Should -BeGreaterOrEqual 3
        # ...and its rationale rendered exactly once (the 000142 override text, per slice 2).
        ([regex]::Matches($ctx, 'why: An unapproved verb makes the command undiscoverable')).Count | Should -Be 1
    }

    It 'an OWNED finder carries its hand-authored rationale (BashIsm; 000121)' {
        # PSScriptAnalyzer has no metadata for the plugin's own finders, so this rationale comes
        # from the hand-authored half of the table -- keyed by the EMITTED ruleId ('BashIsm').
        $fix = Join-Path $script:DataDir 'pester-rationale-owned.ps1'
        "grep 'pattern'" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $ctx | Should -Match 'BashIsm'
        $ctx | Should -Match 'why: Unix/bash command, not recognized as a PowerShell command here'
    }

    It 'a CLEAN file still emits NOTHING -- byte-identical to pre-change (frozen clean property; 000121)' {
        # The load-bearing invariant. Rationales ride ONLY existing findings, and the table is not
        # even loaded when there are none, so a clean, settled pass adds nothing to the surface.
        # Uses the corpus's known-good clean sample (the 000091 FP oracle), not an ad-hoc fixture.
        $src = Join-Path (Split-Path -Parent $script:ScriptsDir) 'tests/corpus/samples/clean/clean-advanced-function.ps1'
        Test-Path -LiteralPath $src -PathType Leaf | Should -BeTrue
        $fix = Join-Path $script:DataDir 'pester-rationale-clean.ps1'
        Copy-Item -LiteralPath $src -Destination $fix -Force
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        # A clean settled pass writes NOTHING to stdout at all (Write-HookContext is never called).
        ([string]$out).Trim() | Should -BeExactly ''
    }

    It 'the OWNED ManifestConsistency finding carries its hand-authored rationale (000124)' {
        # Closes the 000121 residual end-to-end: the plugin's fifth owned code used to ride the
        # graceful-degrade path with no entry; it now resolves to its hand-authored rationale.
        # An orphan-export shape (a manifest naming a function the module never defines) is the
        # DETERMINATE half of the finder's predicate, so it emits a real diagnostic.
        $dir = Join-Path $script:DataDir 'rat-mc-orphan'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        @(
            '@{'
            "    RootModule = 'OrphanRat.psm1'"
            "    ModuleVersion = '1.0.0'"
            "    FunctionsToExport = @('Get-RatFoo', 'Get-RatMissing')"
            '}'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $dir 'OrphanRat.psd1') -Encoding ascii
        @(
            'function Get-RatFoo {'
            '    param()'
            "    'foo'"
            '}'
            'Export-ModuleMember -Function Get-RatFoo'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $dir 'OrphanRat.psm1') -Encoding ascii
        $fix = Join-Path $dir 'OrphanRat.psd1'
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $dir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        # Non-vacuity: the finding itself must be present, else the 'why:' claim is empty.
        $ctx | Should -Match 'powershell-lsp/ManifestConsistency'
        $ctx | Should -Match 'why: Manifest FunctionsToExport disagrees with the module'
    }

    It 'an INDETERMINATE manifest gets its prose note and NO fabricated rationale (000124)' {
        # The factual-consistency guard on the new entry. A wildcard export is INDETERMINATE: the
        # daemon emits a 'cannot be determined' item flagged _indeterminate, which lsp-client.ps1
        # routes to the prose note channel, NOT into $diags -- so it never reaches the rationale
        # lookup. Were that split ever removed, the entry's text ('the lists disagree') would be
        # rendered on a finding that says the opposite, and this test goes RED.
        $dir = Join-Path $script:DataDir 'rat-mc-wild'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        @(
            '@{'
            "    RootModule = 'WildRat.psm1'"
            "    ModuleVersion = '1.0.0'"
            "    FunctionsToExport = @('*')"
            '}'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $dir 'WildRat.psd1') -Encoding ascii
        # An unapproved verb gives PSES a real finding, so $diags is non-empty and the rationale
        # render loop DOES run -- without this the 'no why: line' assertion would be vacuous.
        @(
            'function Frobnicate-RatWild {'
            '    param()'
            "    'wild'"
            '}'
        ) -join "`n" | Set-Content -LiteralPath (Join-Path $dir 'WildRat.psm1') -Encoding ascii
        $fix = Join-Path $dir 'WildRat.psm1'
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $dir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        # Non-vacuity: the rationale loop ran (a PSSA rule rendered its own 'why:' line -- the
        # 000142 override text for PSUseApprovedVerbs, per slice 2)...
        $ctx | Should -Match 'why: An unapproved verb makes the command undiscoverable'
        # ...and the indeterminate shape was surfaced as prose...
        $ctx | Should -Match 'cannot be determined'
        # ...but the ManifestConsistency rationale was NOT fabricated onto it.
        $ctx | Should -Not -Match 'why: Manifest FunctionsToExport'
    }

    It 'the PSShouldProcess OVERRIDE renders on the DEFAULT surface (dispatch 000125)' {
        # Constraint-7 integration proof, default half. PSShouldProcess is inside the PSES-15
        # no-settings allow-list (s_defaultRules), so it fires on the surface every user gets with
        # no ruleset knob -- the reason it is the override layer's anchor. The rule is bidirectional;
        # the form PSSA 1.25.0 reliably flags is the REVERSE case -- calling $PSCmdlet.ShouldProcess()
        # WITHOUT declaring SupportsShouldProcess (verified empirically at the pin) -- which the
        # override text names ("... or the reverse ..."). The rendered why: line must be the
        # hand-authored OVERRIDE, NOT the derived "Should Process -- Checks that ..." text.
        $fix = Join-Path $script:DataDir 'pester-shouldprocess-override.ps1'
        @(
            'function Set-RatThing {'
            '    [CmdletBinding()]'
            '    param([string] $Path)'
            '    if ($PSCmdlet.ShouldProcess($Path)) { Remove-Item -LiteralPath $Path }'
            '}'
        ) -join "`n" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        # Non-vacuity: the finding itself must be present, else the 'why:' claim is empty.
        $ctx | Should -Match 'PSShouldProcess'
        # The OVERRIDE text renders...
        $ctx | Should -Match 'why: SupportsShouldProcess is declared without a ShouldProcess call'
        # ...and the weak DERIVED text does NOT (the layer actually replaced it).
        $ctx | Should -Not -Match 'why: Should Process -- Checks that'
    }

    It 'surfaces a syntax error via the in-process parser with zero pipe call (Track B)' {
        # Broken file written to scratch (NOT the repo tree -- the repo ASCII/parse
        # unit test would fail on a deliberately broken .ps1). Use a session id with
        # NO daemon: if a result still appears it came from the in-process parser
        # pre-pass, proving the daemon round-trip was skipped (no daemon could have
        # answered).
        $broken = Join-Path $script:DataDir 'pester-broken-fixture.ps1'
        "function Test-Broken {`n    Get-Process" | Set-Content -LiteralPath $broken -Encoding ascii   # unclosed brace
        $noDaemonSid = 'no-daemon-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $noDaemonSid; tool_input = @{ file_path = $broken }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
        $out | Should -Match 'PowerShell diagnostics'
        $out | Should -Match '\(parser\)'
    }

    It 'telemetry is additive: PostToolUse feedback is byte-identical with stats ON vs OFF (Track A)' {
        # The load-bearing invariant: turning stats on must not change a single byte
        # of the FEEDBACK delivered to Claude (hookSpecificOutput.additionalContext).
        # Prime the daemon cache for one fixed file, then run the client twice over
        # identical content (both cache-hits) -- once with enableStats off, once on --
        # and compare the additionalContext EXACTLY. (The raw JSON wrapper's key order
        # is a pre-existing, per-process ConvertTo-Json artifact independent of
        # telemetry -- it differs run to run regardless -- so the assertion is on the
        # feedback payload, not the wrapper bytes.) To keep it honest, also assert the
        # ON run actually WROTE a stats line (else "identical" would be vacuous) and the
        # OFF run wrote nothing.
        $fix = Join-Path $script:DataDir 'pester-additive-fixture.ps1'
        'gci' | Set-Content -LiteralPath $fix -Encoding ascii   # PSAvoidUsingCmdletAliases (+ a fix)
        $stdin = (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress)
        $statsFile = Join-Path $script:DataDir 'logs/stats.jsonl'
        $clientPath = Join-Path $script:ScriptsDir 'lsp-client.ps1'
        $countLines = { param($f) if (Test-Path -LiteralPath $f) { @(Get-Content -LiteralPath $f).Count } else { 0 } }

        try {
            # Prime (populate the daemon cache for this content); stats off.
            $env:CLAUDE_PLUGIN_OPTION_enableStats = 'false'
            Invoke-PluginHook -ScriptPath $clientPath -StdinJson $stdin -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir | Out-Null

            # OFF run.
            $beforeOff = & $countLines $statsFile
            $offOut = Invoke-PluginHook -ScriptPath $clientPath -StdinJson $stdin -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
            $afterOff = & $countLines $statsFile

            # ON run (identical content -> still a cache-hit -> identical emit).
            $env:CLAUDE_PLUGIN_OPTION_enableStats = 'true'
            $beforeOn = & $countLines $statsFile
            $onOut = Invoke-PluginHook -ScriptPath $clientPath -StdinJson $stdin -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
            $afterOn = & $countLines $statsFile
        } finally {
            Remove-Item -LiteralPath 'Env:CLAUDE_PLUGIN_OPTION_enableStats' -ErrorAction SilentlyContinue
        }

        $offCtx = ($offOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $onCtx = ($onOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $offCtx | Should -Match 'PSAvoidUsingCmdletAliases'   # the run actually produced the emit
        $onCtx | Should -BeExactly $offCtx                    # feedback byte-identical (telemetry is additive)
        $afterOff | Should -Be $beforeOff                     # OFF wrote no stats line
        $afterOn | Should -Be ($beforeOn + 1)                 # ON wrote exactly one
    }

    It 'telemetry is fail-safe: a forced stats-write failure still emits the diagnostic and exits 0 (Track A)' {
        # Force the stats write to fail by squatting a DIRECTORY on the stats.jsonl
        # path, then run the client with stats ON. The diagnostic must still emit and
        # the hook must still exit 0 -- telemetry is best-effort, off the hot path.
        $logDir = Join-Path $script:DataDir 'logs'
        New-Item -ItemType Directory -Force -Path $logDir | Out-Null
        $statsPath = Join-Path $logDir 'stats.jsonl'
        if (Test-Path -LiteralPath $statsPath) { Remove-Item -LiteralPath $statsPath -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $statsPath | Out-Null   # squat the path -> every write fails

        $fix = Join-Path $script:DataDir 'pester-failsafe-fixture.ps1'
        "function Frobnicate-Failsafe {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii   # PSUseApprovedVerbs
        try {
            $env:CLAUDE_PLUGIN_OPTION_enableStats = 'true'
            $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
                -StdinJson (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress) `
                -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
            $exit = $script:LastHookExit
        } finally {
            Remove-Item -LiteralPath 'Env:CLAUDE_PLUGIN_OPTION_enableStats' -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $statsPath -Recurse -Force -ErrorAction SilentlyContinue   # unsquat for later tests
        }

        $out | Should -Match 'PSUseApprovedVerbs'   # diagnostic still emitted despite the write failure
        $exit | Should -Be 0                         # and the hook still exited 0
    }

    It 'dogfood capture (000039): tees the surfaced PSSA diagnostic to the log with an empty verdict, surface + exit unchanged' {
        # Tap 2 (the warm-daemon path) end to end: a PSUseApprovedVerbs finding is appended to
        # the dogfood log with the PSScriptAnalyzer ruleId/source and an EMPTY verdict, WITHOUT
        # changing the surfaced diagnostics block or the exit 0. The log is redirected to a
        # throwaway temp file via POWERSHELL_LSP_DOGFOOD_LOG (the real dogfood/ tree is untouched).
        $fix = Join-Path $script:DataDir 'pester-dogfood-fixture.ps1'
        "function Frobnicate-Dogfood {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii   # PSUseApprovedVerbs
        $log = Join-Path $script:DataDir ('dogfood-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.jsonl')
        $stdin = (@{ session_id = $script:Sid; tool_input = @{ file_path = $fix }; cwd = $script:DataDir } | ConvertTo-Json -Compress)
        try {
            $env:POWERSHELL_LSP_DOGFOOD_LOG = $log
            # CAPTURE_MODE=full is REQUIRED, not a preference (R25, dispatch 000301): this test
            # reads .snippet back below, and `metadata` -- the shipped default since R25 -- does
            # not write it. A test oracle opting in, same as tests/corpus/Corpus.Common.ps1.
            $env:POWERSHELL_LSP_CAPTURE_MODE = 'full'
            $out = Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'lsp-client.ps1') `
                -StdinJson $stdin -ExtraArgs @() -CapMs 9000 -DataRoot $script:DataDir
            $exit = $script:LastHookExit
        } finally {
            Remove-Item -LiteralPath 'Env:POWERSHELL_LSP_DOGFOOD_LOG' -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath 'Env:POWERSHELL_LSP_CAPTURE_MODE' -ErrorAction SilentlyContinue
        }
        $out | Should -Match 'PSUseApprovedVerbs'    # surface unchanged: the diagnostic still emits
        $exit | Should -Be 0                          # and the hook still exits 0
        (Test-Path -LiteralPath $log) | Should -BeTrue
        $entries = @(Get-Content -LiteralPath $log | ForEach-Object { $_ | ConvertFrom-Json })
        $hit = $entries | Where-Object { $_.ruleId -eq 'PSUseApprovedVerbs' } | Select-Object -First 1
        $hit | Should -Not -BeNullOrEmpty
        $hit.source | Should -BeExactly 'PSScriptAnalyzer'
        $hit.verdict | Should -BeExactly ''           # present and EMPTY, reserved for later annotation
        $hit.snippet | Should -Match 'Frobnicate-Dogfood'
    }

    It 'shuts down cleanly on SessionEnd with no orphaned daemon or PSES' {
        $daemonPid = $script:DaemonInfo.pid
        $psesPid = $script:DaemonInfo.psesPid
        Invoke-PluginHook -ScriptPath (Join-Path $script:ScriptsDir 'session-end.ps1') `
            -StdinJson (@{ session_id = $script:Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 8000 -DataRoot $script:DataDir | Out-Null
        # Wait for graceful teardown rather than assuming a fixed 3s is always enough: poll
        # until both processes are gone AND the session file is removed, up to a generous
        # bounded cap. A fixed sleep that is occasionally too short on a slow runner is the
        # same assert-on-timed-state coin-flip this dispatch hardens; the bounded wait keeps
        # the teeth (it still fails if teardown genuinely never completes) without the flake.
        $sf = Join-Path $script:DataDir ('session/' + $script:Sid + '.json')
        for ($i = 0; $i -lt 40; $i++) {
            $dAlive = [bool](Get-Process -Id $daemonPid -ErrorAction SilentlyContinue)
            $pAlive = [bool](Get-Process -Id $psesPid -ErrorAction SilentlyContinue)
            if ((-not $dAlive) -and (-not $pAlive) -and (-not (Test-Path -LiteralPath $sf))) { break }
            Start-Sleep -Milliseconds 250
        }
        (Get-Process -Id $daemonPid -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
        (Get-Process -Id $psesPid -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
        (Test-Path -LiteralPath $sf) | Should -BeFalse
        $script:DaemonInfo = $null   # mark handled so AfterAll does not double-reap
    }
}

Describe 'Integration: honor PSScriptAnalyzerSettings.psd1 (dispatch 000018)' -Skip:$script:SkipIntegration {
    # The load-bearing adversarial pair (mirrors 000014's RED/GREEN control): a file
    # violating ONLY a rule the repo settings exclude must produce NO diagnostic for
    # that rule (GREEN) -- and the SAME file with NO settings honored must show it
    # (RED). Plus: a non-excluded rule still fires (we did not silence everything), an
    # explicit ABSOLUTE settingsPath override is applied, and the no-settings case is
    # unchanged from default. Each scenario gets its OWN warm daemon: settings resolve
    # lazily-from-first-file and lock per session (Track 1: PSES applies them
    # per-session, one analysis engine), so honoring cannot be toggled within one daemon.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Stop-IntegrationDaemon (info-independent reap, dispatch 000078)

        $script:H_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        # Share the warm-start block's data root so PSES/PSSA bootstrap is a no-op here
        # (no second download per CI leg). Fixtures live in a dedicated subtree and
        # session ids are unique, so daemons never collide; we never delete this root.
        $script:H_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:H_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:H_Data
        $script:H_Fixtures = Join-Path $script:H_Data 'honor-000018'
        if (Test-Path -LiteralPath $script:H_Fixtures) { Remove-Item -LiteralPath $script:H_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:H_Fixtures | Out-Null

        # Idempotent bootstrap of PSES + pinned PSSA (no-op if the other block did it).
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:H_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:H_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # Shared fixture content (identical bytes for GREEN and RED -- the ONLY
        # difference is whether settings are honored): gci -> PSAvoidUsingCmdletAliases
        # (the EXCLUDED rule -- it reliably fires in the PSES default ruleset, unlike
        # PSAvoidUsingWriteHost which PSES's own default already drops); Frobnicate- ->
        # PSUseApprovedVerbs (the non-excluded sentinel that proves analysis ran).
        $script:DualContent = "function Frobnicate-Thing {`n    gci`n}"
        $excludeAliases = "@{ ExcludeRules = @('PSAvoidUsingCmdletAliases') }"

        # GREEN project: a settings file that excludes PSAvoidUsingCmdletAliases.
        $script:GreenDir = Join-Path $script:H_Fixtures 'proj-green'
        New-Item -ItemType Directory -Force -Path $script:GreenDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:GreenDir 'PSScriptAnalyzerSettings.psd1') -Value $excludeAliases -Encoding ascii
        $script:GreenFile = Join-Path $script:GreenDir 'green.ps1'
        Set-Content -LiteralPath $script:GreenFile -Value $script:DualContent -Encoding ascii

        # RED / no-config project: NO settings file anywhere in the walk-up.
        $script:RedDir = Join-Path $script:H_Fixtures 'proj-red'
        New-Item -ItemType Directory -Force -Path $script:RedDir | Out-Null
        $script:RedFile = Join-Path $script:RedDir 'red.ps1'
        Set-Content -LiteralPath $script:RedFile -Value $script:DualContent -Encoding ascii

        # OVERRIDE: a settings file OUTSIDE the fixture's walk path, pointed at by the
        # settingsPath option. Fixture trips an alias rule (kept) + Write-Host (excluded).
        $script:OvrCfg = Join-Path (Join-Path $script:H_Fixtures 'cfg-elsewhere') 'PSScriptAnalyzerSettings.psd1'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $script:OvrCfg) | Out-Null
        Set-Content -LiteralPath $script:OvrCfg -Value $excludeAliases -Encoding ascii
        $script:OvrDir = Join-Path $script:H_Fixtures 'proj-override'
        New-Item -ItemType Directory -Force -Path $script:OvrDir | Out-Null
        $script:OvrFile = Join-Path $script:OvrDir 'ovr.ps1'
        Set-Content -LiteralPath $script:OvrFile -Value "function Frobnicate-Ovr {`n    gci`n}" -Encoding ascii

        function Start-HonorDaemon {
            param([string]$Sid, [hashtable]$ExtraEnv)
            Invoke-PluginHook -ScriptPath (Join-Path $script:H_ScriptsDir 'session-start.ps1') `
                -StdinJson (@{ session_id = $Sid } | ConvertTo-Json -Compress) `
                -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:H_Data -ExtraEnv $ExtraEnv | Out-Null
        }
        # Raise the CLIENT hard cap for these calls: the FIRST analyzed file pushes the
        # settings and PSES rebuilds its analysis engine, which can exceed the 5s default.
        function Get-HonorDiag {
            param([string]$Sid, [string]$File, [string]$Cwd)
            Invoke-PluginHook -ScriptPath (Join-Path $script:H_ScriptsDir 'lsp-client.ps1') `
                -StdinJson (@{ session_id = $Sid; tool_input = @{ file_path = $File }; cwd = $Cwd } | ConvertTo-Json -Compress) `
                -ExtraArgs @() -CapMs 25000 -DataRoot $script:H_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        }
        function Wait-HonorDiagReady {
            # Deterministic It-time serve-readiness gate for the honor daemons (dispatch 000078).
            # Replaces the old Wait-HonorDaemon, which polled the session-file 'ready' marker -- a
            # lifecycle signal written BEFORE serve-loop entry, and (when it timed out under the
            # process-leak contention this dispatch fixes) the source of the $null $script:GreenInfo
            # the GREEN It fast-failed on with "Expected a value, but got $null or empty".
            #
            # Gate on the REAL request the assertion fires -- a diagnostics round-trip for the
            # scenario's OWN file + cwd -- polled until the daemon returns a SETTLED analysis (the
            # response carries a real PSSA rule id; an empty '' is the overrun/not-ready symptom).
            # PSUseApprovedVerbs is emitted only by the settled PSSA publish, never the parser pass,
            # and the honor daemon LOCKS its settings on that first analyzed file, so a response
            # carrying a rule id proves the daemon is fully warm AND has applied the scenario's
            # settings -- exactly what the assertion depends on. This is why the generic
            # Wait-DaemonRequestReady is NOT reused here: its probe analyzes a throwaway file under
            # the DATA ROOT (no settings in its walk-up), which would lock the WRONG resolution and
            # corrupt the GREEN/OVERRIDE assertions. Returns the diagnostics text; THROWS a clear,
            # bounded message on timeout -- never a bare $null/'' for an assertion to trip on.
            #
            # BUDGET MODEL (dispatch 000236): shared with the ruleset and format gates via
            # Wait-DaemonDiagReady (Integration.Common.ps1) -- progress-aware, extended only by
            # observed daemon liveness, under a finite 240000 ms hard cap. Repaired ALONGSIDE
            # Wait-RulesetDiagReady on purpose: the two were byte-identical fixed-ceiling copies,
            # so repairing one alone would have left the identical defect live here and forked two
            # gates that were deliberately built alike. Sharing the budget model does NOT
            # reintroduce the shared-probe problem this comment warns about above: the $GetDiag
            # closure still belongs to THIS scenario, so the file and cwd (and therefore the
            # settings resolution) are unchanged.
            param(
                [Parameter(Mandatory = $true)][scriptblock]$GetDiag,
                [string]$Scenario = 'honor',
                [string]$ReadyPattern = 'PSUseApprovedVerbs|PSAvoidUsingCmdletAliases',
                [int]$TimeoutMs = 90000,
                [string]$SessionId = ''
            )
            Wait-DaemonDiagReady -GetDiag $GetDiag -ReadyPattern $ReadyPattern -Scenario $Scenario `
                -Kind 'honor' -TimeoutMs $TimeoutMs -SessionId $SessionId
        }

        $script:GreenSid = 'honor-green-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:RedSid = 'honor-red-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:OvrSid = 'honor-ovr-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))

        # Launch all three detached -- the PSES warm-starts overlap in the background. GREEN
        # and RED carry an EMPTY settingsPath option (no override); OVERRIDE carries the
        # absolute path. Distinct session ids => distinct daemons (no cross-reap). NO BeforeAll
        # readiness wait: the session-file 'ready' marker precedes serve-loop entry and, when it
        # timed out under process-leak contention, produced the $null the It fast-failed on
        # (dispatch 000078). Each It instead gates on a real serviced diagnostics round-trip at
        # the point of use via Wait-HonorDiagReady (the dispatch 000051 It-time-real-request rule).
        Start-HonorDaemon -Sid $script:GreenSid -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_settingsPath = '' }
        Start-HonorDaemon -Sid $script:RedSid -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_settingsPath = '' }
        Start-HonorDaemon -Sid $script:OvrSid -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_settingsPath = $script:OvrCfg }
    }

    AfterAll {
        # Reap the suite's OWN daemons by recorded session id, reading each session file
        # FRESH (info-independent) so a daemon that warmed up AFTER any wait is still reaped --
        # the dispatch 000078 leak vector the old `if ($null -ne $info)` guard missed when the
        # readiness wait timed out under contention. Verify-before-kill (Stop-IntegrationDaemon).
        foreach ($sid in @($script:GreenSid, $script:RedSid, $script:OvrSid)) {
            [void](Stop-IntegrationDaemon -SessionId $sid -DataRoot $script:H_Data)
        }
        # Clean only OUR fixtures + session files -- never the shared data root (it
        # holds the bootstrapped PSES/PSSA bundle reused across runs).
        foreach ($sid in @($script:GreenSid, $script:RedSid, $script:OvrSid)) {
            $sf = Join-Path $script:H_Data ('session/' + $sid + '.json')
            if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        }
        if (Test-Path -LiteralPath $script:H_Fixtures) { Remove-Item -LiteralPath $script:H_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'GREEN: a rule excluded by PSScriptAnalyzerSettings.psd1 is suppressed, and a non-excluded rule still fires' {
        # Deterministic readiness: wait for a SETTLED analysis of the GREEN file (carries the
        # non-excluded verb rule) -- never assert on a bare $null from a not-yet-warm daemon (000078).
        $out = Wait-HonorDiagReady -Scenario 'GREEN' -ReadyPattern 'PSUseApprovedVerbs' `
            -SessionId $script:GreenSid `
            -GetDiag { Get-HonorDiag -Sid $script:GreenSid -File $script:GreenFile -Cwd $script:GreenDir }
        $out | Should -Match 'PSUseApprovedVerbs'              # NOT excluded -> still fires (we did not silence everything)
        $out | Should -Not -Match 'PSAvoidUsingCmdletAliases'  # excluded by the repo settings -> suppressed
    }

    It 'RED control: the SAME file with NO settings honored shows the excluded rule (honoring is load-bearing)' {
        $out = Wait-HonorDiagReady -Scenario 'RED' -ReadyPattern 'PSAvoidUsingCmdletAliases' `
            -SessionId $script:RedSid `
            -GetDiag { Get-HonorDiag -Sid $script:RedSid -File $script:RedFile -Cwd $script:RedDir }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'    # reappears without honoring -> RED to GREEN's absence
    }

    It 'explicit absolute settingsPath override is applied (points PSES at a settings file elsewhere)' {
        $out = Wait-HonorDiagReady -Scenario 'OVERRIDE' -ReadyPattern 'PSUseApprovedVerbs' `
            -SessionId $script:OvrSid `
            -GetDiag { Get-HonorDiag -Sid $script:OvrSid -File $script:OvrFile -Cwd $script:OvrDir }
        $out | Should -Match 'PSUseApprovedVerbs'              # analysis ran (verb rule not excluded)
        $out | Should -Not -Match 'PSAvoidUsingCmdletAliases'  # excluded via the override settings file
    }

    It 'no-config non-regression: with no settings and no override, default diagnostics are unchanged' {
        # The RED daemon honors nothing; the default rules must fire -- nothing is
        # silently suppressed, so behavior matches the pre-honoring default.
        $out = Wait-HonorDiagReady -Scenario 'no-config' -ReadyPattern 'PSAvoidUsingCmdletAliases' `
            -SessionId $script:RedSid `
            -GetDiag { Get-HonorDiag -Sid $script:RedSid -File $script:RedFile -Cwd $script:RedDir }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Match 'PSUseApprovedVerbs'
    }

    It 'adversarial: the readiness gate FAILS LOUD with a clear bounded message, never a silent $null (dispatch 000078)' {
        # RED control for the gate itself (mirrors the 000014/000018 RED/GREEN discipline):
        # when the underlying request never yields a serviced analysis -- here a stub standing
        # in for a daemon that returns '' under contention -- Wait-HonorDiagReady must THROW a
        # clear, bounded message, NOT return $null/'' for an assertion to trip on with the
        # opaque "Expected a value, but got $null or empty" the original 000018 flake produced.
        { Wait-HonorDiagReady -Scenario 'never-ready' -TimeoutMs 1500 -GetDiag { '' } } |
            Should -Throw -ExpectedMessage '*did not return analysis within 1500ms*'
    }
}

Describe 'Integration: opt-in ruleset=base broadens the live surface (dispatch 000087)' -Skip:$script:SkipIntegration {
    # The end-to-end proof of the opt-in broaden, over the REAL warm daemon (the CI arbiter),
    # mirroring the 000018 honor RED/GREEN discipline. SAME security fixture, two daemons:
    #   BASE  (ruleset=base)         -> the 3 Error-severity security rules AND a Write-Host-class
    #                                   rule surface (they are outside PSES's 15-rule no-settings set).
    #   DEFAULT (ruleset=pses-default) -> the SAME file surfaces the alias rule (proving analysis ran)
    #                                   but NONE of those broadened rules -- the 15-rule ceiling holds.
    # No repo-local settings and no settingsPath in either walk-up, so the ONLY difference is the knob.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Stop-IntegrationDaemon (info-independent reap, dispatch 000078)

        $script:B87ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:B87Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:B87Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:B87Data
        $script:B87Fixtures = Join-Path $script:B87Data 'ruleset-000087'
        if (Test-Path -LiteralPath $script:B87Fixtures) { Remove-Item -LiteralPath $script:B87Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:B87Fixtures | Out-Null

        # Idempotent bootstrap of PSES + pinned PSSA (no-op if the honor block did it).
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:B87ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:B87ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # ONE security fixture, identical bytes for both daemons: gci -> PSAvoidUsingCmdletAliases
        # (fires in BOTH rule sets -- the warmth signal for the DEFAULT control); the hardcoded
        # ComputerName / plaintext SecureString / username+password params -> the three Error-severity
        # security rules; Write-Host -> the Write-Host-class rule. All four are OUTSIDE the PSES
        # 15-rule no-settings set, so only the base daemon surfaces them.
        $script:B87Content = @(
            'function Connect-Box {',
            '    param([string] $Username, [string] $Password)',
            '    gci',
            '    Get-WmiObject -Class Win32_BIOS -ComputerName "PRODSQL01"',
            '    $sec = ConvertTo-SecureString -String "hunter2" -AsPlainText -Force',
            '    Write-Host "done"',
            '}'
        ) -join "`n"

        $script:B87BaseDir = Join-Path $script:B87Fixtures 'proj-base'
        New-Item -ItemType Directory -Force -Path $script:B87BaseDir | Out-Null
        $script:B87BaseFile = Join-Path $script:B87BaseDir 'box.ps1'
        Set-Content -LiteralPath $script:B87BaseFile -Value $script:B87Content -Encoding ascii

        $script:B87DefDir = Join-Path $script:B87Fixtures 'proj-default'
        New-Item -ItemType Directory -Force -Path $script:B87DefDir | Out-Null
        $script:B87DefFile = Join-Path $script:B87DefDir 'box.ps1'
        Set-Content -LiteralPath $script:B87DefFile -Value $script:B87Content -Encoding ascii

        function Start-RulesetDaemon {
            param([string]$Sid, [string]$RulesetValue)
            Invoke-PluginHook -ScriptPath (Join-Path $script:B87ScriptsDir 'session-start.ps1') `
                -StdinJson (@{ session_id = $Sid } | ConvertTo-Json -Compress) `
                -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:B87Data `
                -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_ruleset = $RulesetValue; CLAUDE_PLUGIN_OPTION_settingsPath = '' } | Out-Null
        }
        function Get-RulesetDiag {
            param([string]$Sid, [string]$File, [string]$Cwd)
            Invoke-PluginHook -ScriptPath (Join-Path $script:B87ScriptsDir 'lsp-client.ps1') `
                -StdinJson (@{ session_id = $Sid; tool_input = @{ file_path = $File }; cwd = $Cwd } | ConvertTo-Json -Compress) `
                -ExtraArgs @() -CapMs 25000 -DataRoot $script:B87Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        }
        function Wait-RulesetDiagReady {
            # It-time serve-readiness gate (dispatch 000051/000078 discipline): poll the REAL
            # diagnostics round-trip the assertion fires until it returns a SETTLED analysis
            # carrying $ReadyPattern; THROW a bounded message on timeout -- never a bare '' for
            # the assertion to trip on. For the BASE daemon $ReadyPattern is a broadened-only
            # rule (proving base settings are applied); for DEFAULT it is the alias rule that
            # fires under the 15-rule set (proving the daemon is warm and analyzing).
            #
            # The BUDGET MODEL now lives in Wait-DaemonDiagReady (Integration.Common.ps1,
            # dispatch 000236): progress-aware, extended only by observed daemon liveness, under
            # a finite 240000 ms hard cap, with a dark daemon failing FASTER than the old fixed
            # 90000 ms ceiling. This gate keeps its own $GetDiag closure, so the 000078 reason for
            # gating on the scenario's own file and cwd is untouched.
            param(
                [Parameter(Mandatory = $true)][scriptblock]$GetDiag,
                [string]$Scenario = 'ruleset',
                [Parameter(Mandatory = $true)][string]$ReadyPattern,
                [int]$TimeoutMs = 90000,
                [string]$SessionId = ''
            )
            Wait-DaemonDiagReady -GetDiag $GetDiag -ReadyPattern $ReadyPattern -Scenario $Scenario `
                -Kind 'ruleset' -TimeoutMs $TimeoutMs -SessionId $SessionId
        }

        $script:B87BaseSid = 'ruleset-base-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:B87DefSid = 'ruleset-def-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Start-RulesetDaemon -Sid $script:B87BaseSid -RulesetValue 'base'
        Start-RulesetDaemon -Sid $script:B87DefSid -RulesetValue 'pses-default'
    }

    AfterAll {
        foreach ($sid in @($script:B87BaseSid, $script:B87DefSid)) {
            [void](Stop-IntegrationDaemon -SessionId $sid -DataRoot $script:B87Data)
            $sf = Join-Path $script:B87Data ('session/' + $sid + '.json')
            if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        }
        if (Test-Path -LiteralPath $script:B87Fixtures) { Remove-Item -LiteralPath $script:B87Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'BASE: the three security Error rules AND a Write-Host-class rule surface on real source' {
        # Gate on ANY broadened-only rule (proves the base settings are applied), then assert ALL
        # four broadened rules are present. If base were not applied the gate would time out loud.
        $out = Wait-RulesetDiagReady -Scenario 'BASE' -SessionId $script:B87BaseSid `
            -ReadyPattern 'PSAvoidUsingComputerNameHardcoded|PSAvoidUsingConvertToSecureStringWithPlainText|PSAvoidUsingUsernameAndPasswordParams|PSAvoidUsingWriteHost' `
            -GetDiag { Get-RulesetDiag -Sid $script:B87BaseSid -File $script:B87BaseFile -Cwd $script:B87BaseDir }
        $out | Should -Match 'PSAvoidUsingComputerNameHardcoded'
        $out | Should -Match 'PSAvoidUsingConvertToSecureStringWithPlainText'
        $out | Should -Match 'PSAvoidUsingUsernameAndPasswordParams'
        $out | Should -Match 'PSAvoidUsingWriteHost'
    }

    It 'DEFAULT control: pses-default surfaces the alias rule but NONE of the broadened rules (the 15-rule ceiling holds)' {
        # RED-to-BASE: the SAME file under the default knob. The alias rule fires (analysis ran),
        # but the broadened rules stay absent -- proving the broaden is the knob, not the fixture.
        $out = Wait-RulesetDiagReady -Scenario 'DEFAULT' -ReadyPattern 'PSAvoidUsingCmdletAliases' `
            -SessionId $script:B87DefSid `
            -GetDiag { Get-RulesetDiag -Sid $script:B87DefSid -File $script:B87DefFile -Cwd $script:B87DefDir }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Not -Match 'PSAvoidUsingComputerNameHardcoded'
        $out | Should -Not -Match 'PSAvoidUsingConvertToSecureStringWithPlainText'
        $out | Should -Not -Match 'PSAvoidUsingUsernameAndPasswordParams'
        $out | Should -Not -Match 'PSAvoidUsingWriteHost'
    }

    It 'BASE: the Write-Host finding carries the OVERRIDE rationale, not the derived text (dispatch 000125)' {
        # Constraint-7 integration proof, base half. PSAvoidUsingWriteHost is base-only (outside
        # PSES-15), so it surfaces ONLY under ruleset=base -- the warm BASE daemon above. Its
        # rendered why: line must be the hand-authored OVERRIDE. The load-bearing content constraint
        # (000124): the fix must lead with Write-Information, NOT Write-Output (which writes to the
        # success pipeline and would change a function's return value). The derived text's menu led
        # with Write-Output ('Instead, use Write-Output, ...'); asserting that phrasing is ABSENT
        # proves the override actually displaced it.
        $out = Wait-RulesetDiagReady -Scenario 'BASE-override' -ReadyPattern 'PSAvoidUsingWriteHost' `
            -SessionId $script:B87BaseSid `
            -GetDiag { Get-RulesetDiag -Sid $script:B87BaseSid -File $script:B87BaseFile -Cwd $script:B87BaseDir }
        # Non-vacuity: the finding is present (guaranteed by the ready gate, re-asserted here).
        $out | Should -Match 'PSAvoidUsingWriteHost'
        # The OVERRIDE renders as the why: line, leading its fix with Write-Information...
        $out | Should -Match 'why: Write-Host writes to the host, not the pipeline'
        $out | Should -Match 'why: Write-Host writes to the host, not the pipeline, so its text is not part of the output\. Use Write-Information or Write-Verbose'
        # ...and the weak DERIVED rationale ('why: Avoid Using Write-Host -- ... Instead, use
        # Write-Output ...') does NOT render (the layer displaced it). Scoped to the why: prefix so
        # PSSA's own rule MESSAGE -- which legitimately contains 'Instead, use Write-Output' -- is
        # not mistaken for the rationale line.
        $out | Should -Not -Match 'why: Avoid Using Write-Host'
    }
}

Describe 'Integration: orgPolicy RequiredRules forces a rule PSES would not otherwise run (P1-5 remainder, dispatch 000294)' -Skip:$script:SkipIntegration {
    # The end-to-end proof of the requiredRules mechanism over the REAL warm daemon, mirroring the
    # 000087 ruleset-broaden discipline (the closest existing analog -- BOTH are "make PSES run a
    # rule outside its 15-rule no-settings default", 000087 via a knob, this via org policy).
    # PSAvoidGlobalVars is OUTSIDE PSES's pinned default set (verified against AnalysisService.cs
    # s_defaultRules at v4.6.0 -- see Get-PssaDefaultRuleNames), so it firing proves the merge
    # actually reached PSES, not merely that Merge-RequiredRulesSettings computed a hashtable.
    #
    # RED CONTROL: this is a BRAND-NEW mechanism (000135's "daemon untouched" decision held until
    # this dispatch), so there is no prior implementation to UNDO. The control arm is the REAL,
    # currently-shipped behavior with no orgPolicy set -- not a weaker substitute but the exact
    # pre-000294 code path, proven live on the SAME fixture bytes in the SAME test run.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')

        $script:RR294ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:RR294Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:RR294Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:RR294Data
        $script:RR294Fixtures = Join-Path $script:RR294Data 'requiredrules-000294'
        if (Test-Path -LiteralPath $script:RR294Fixtures) { Remove-Item -LiteralPath $script:RR294Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:RR294Fixtures | Out-Null

        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RR294ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RR294ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # ONE fixture, identical bytes for every daemon: gci -> PSAvoidUsingCmdletAliases (fires
        # under PSES's OWN default in every scenario -- the warmth/sentinel signal); a global
        # variable assignment -> PSAvoidGlobalVars (outside the default set -- fires ONLY when
        # required).
        $script:RR294Content = @(
            'function Set-GlobalThing {',
            '    gci',
            '    $global:RR294Thing = 1',
            '}'
        ) -join "`n"

        function New-Rr294Project([string]$Name) {
            $dir = Join-Path $script:RR294Fixtures $Name
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $file = Join-Path $dir 'thing.ps1'
            Set-Content -LiteralPath $file -Value $script:RR294Content -Encoding ascii
            return @{ Dir = $dir; File = $file }
        }
        $script:RR294Control = New-Rr294Project 'proj-control'
        $script:RR294Required = New-Rr294Project 'proj-required'
        $script:RR294ExcludeWins = New-Rr294Project 'proj-exclude-wins'

        # Required-only policy.
        $script:RR294ReqPolicy = Join-Path $script:RR294Fixtures 'required-policy.psd1'
        Set-Content -LiteralPath $script:RR294ReqPolicy -Value "@{ RequiredRules = @('PSAvoidGlobalVars') }" -Encoding ascii
        # Self-contradictory policy: required AND excluded -- exclusion must win (the SAME
        # ordering SeverityOverrides already uses against ExcludeRules).
        $script:RR294ConflictPolicy = Join-Path $script:RR294Fixtures 'conflict-policy.psd1'
        Set-Content -LiteralPath $script:RR294ConflictPolicy -Value "@{ RequiredRules = @('PSAvoidGlobalVars'); ExcludeRules = @('PSAvoidGlobalVars') }" -Encoding ascii

        function Start-Rr294Daemon {
            param([string]$Sid, [string]$OrgPolicyPath)
            $extraEnv = @{}
            if (-not [string]::IsNullOrWhiteSpace($OrgPolicyPath)) { $extraEnv['CLAUDE_PLUGIN_OPTION_orgPolicy'] = $OrgPolicyPath }
            Invoke-PluginHook -ScriptPath (Join-Path $script:RR294ScriptsDir 'session-start.ps1') `
                -StdinJson (@{ session_id = $Sid } | ConvertTo-Json -Compress) `
                -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:RR294Data -ExtraEnv $extraEnv | Out-Null
        }
        function Get-Rr294Diag {
            param([string]$Sid, [string]$File, [string]$Cwd)
            Invoke-PluginHook -ScriptPath (Join-Path $script:RR294ScriptsDir 'lsp-client.ps1') `
                -StdinJson (@{ session_id = $Sid; tool_input = @{ file_path = $File }; cwd = $Cwd } | ConvertTo-Json -Compress) `
                -ExtraArgs @() -CapMs 25000 -DataRoot $script:RR294Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        }
        function Wait-Rr294DiagReady {
            param(
                [Parameter(Mandatory = $true)][scriptblock]$GetDiag,
                [string]$Scenario = 'requiredrules',
                [Parameter(Mandatory = $true)][string]$ReadyPattern,
                [int]$TimeoutMs = 90000,
                [string]$SessionId = ''
            )
            Wait-DaemonDiagReady -GetDiag $GetDiag -ReadyPattern $ReadyPattern -Scenario $Scenario `
                -Kind 'requiredrules' -TimeoutMs $TimeoutMs -SessionId $SessionId
        }

        $script:RR294ControlSid = 'rr294-ctl-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:RR294RequiredSid = 'rr294-req-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:RR294ConflictSid = 'rr294-cfl-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Start-Rr294Daemon -Sid $script:RR294ControlSid -OrgPolicyPath ''
        Start-Rr294Daemon -Sid $script:RR294RequiredSid -OrgPolicyPath $script:RR294ReqPolicy
        Start-Rr294Daemon -Sid $script:RR294ConflictSid -OrgPolicyPath $script:RR294ConflictPolicy
    }

    AfterAll {
        foreach ($sid in @($script:RR294ControlSid, $script:RR294RequiredSid, $script:RR294ConflictSid)) {
            [void](Stop-IntegrationDaemon -SessionId $sid -DataRoot $script:RR294Data)
            $sf = Join-Path $script:RR294Data ('session/' + $sid + '.json')
            if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        }
        if (Test-Path -LiteralPath $script:RR294Fixtures) { Remove-Item -LiteralPath $script:RR294Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'CONTROL (RED): no orgPolicy set -- PSAvoidGlobalVars stays OUT, the real pre-000294 path' {
        $out = Wait-Rr294DiagReady -Scenario 'control' -ReadyPattern 'PSAvoidUsingCmdletAliases' `
            -SessionId $script:RR294ControlSid `
            -GetDiag { Get-Rr294Diag -Sid $script:RR294ControlSid -File $script:RR294Control.File -Cwd $script:RR294Control.Dir }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Not -Match 'PSAvoidGlobalVars'
    }

    It 'REQUIRED: RequiredRules forces PSAvoidGlobalVars onto the live PSES surface' {
        $out = Wait-Rr294DiagReady -Scenario 'required' -ReadyPattern 'PSAvoidGlobalVars' `
            -SessionId $script:RR294RequiredSid `
            -GetDiag { Get-Rr294Diag -Sid $script:RR294RequiredSid -File $script:RR294Required.File -Cwd $script:RR294Required.Dir }
        $out | Should -Match 'PSAvoidGlobalVars'
        # The pinned default-15 coverage is not lost by the merge (warmth + non-regression).
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
    }

    It 'CONFLICT: a rule named in BOTH RequiredRules and ExcludeRules stays OUT -- exclusion wins' {
        $out = Wait-Rr294DiagReady -Scenario 'conflict' -ReadyPattern 'PSAvoidUsingCmdletAliases' `
            -SessionId $script:RR294ConflictSid `
            -GetDiag { Get-Rr294Diag -Sid $script:RR294ConflictSid -File $script:RR294ExcludeWins.File -Cwd $script:RR294ExcludeWins.Dir }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Not -Match 'PSAvoidGlobalVars'
    }
}

Describe 'Readiness gate budget model is progress-aware and finitely bounded (dispatch 000236)' {
    # DELIBERATELY NOT platform-skipped: these are PURE-LOGIC proofs of the budget model in
    # Wait-DaemonDiagReady (Integration.Common.ps1), driven by stub $GetDiag closures instead of a
    # real daemon, so they are deterministic, take ~20s, and run on every CI leg.
    #
    # THE CONTROLLED SLOW-BUT-VALID CONDITION (000236 leg 3) reproduces the CI failure mechanism
    # exactly, at a scale a test can run. The stub daemon is ALIVE and ANSWERING throughout --
    # returning the real 'incomplete' banner byte-for-byte, the same payload both failing CI jobs
    # measured as "last response length=278" -- and it DOES become ready, only later than the
    # gate's base budget. That last part is what makes the old model's failure a FALSE red rather
    # than a true one, and it is why waiting for another slow GitHub runner was never needed.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')

        # The EXACT payload the failing runs measured: the 000022 'incomplete' banner wrapped in
        # the PostToolUse envelope, plus the trailing CRLF the harness captures. 278 characters.
        $script:G236Banner = '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"PowerShell diagnostics unavailable for D:\\a\\claude-powershell-lsp\\claude-powershell-lsp\\psls-test-data\\ruleset-000087\\proj-base\\box.ps1: analysis did not complete -- this edit was NOT checked."}}' + "`r`n"
        $script:G236Ready = 'PSAvoidUsingWriteHost  Write-Host writes to the host, not the pipeline'
        $script:G236Unavailable = 'PowerShell diagnostics unavailable for box.ps1: PowerShell editor services could not start -- not installed (the bootstrap did not complete).'

        # The pre-000236 gate, preserved VERBATIM as the RED control. Deleting the old model
        # without keeping a runnable copy would leave the GREEN half unfalsifiable -- a green with
        # no red control proves nothing (anti-vacuity discipline).
        function Wait-OldFixedCeilingGate {
            param([scriptblock]$GetDiag, [string]$ReadyPattern, [string]$Scenario = 'ctl', [int]$TimeoutMs = 90000)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $lastLen = -1
            while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
                $out = & $GetDiag
                if (-not [string]::IsNullOrWhiteSpace($out) -and ($out -match $ReadyPattern)) { return $out }
                $lastLen = ([string]$out).Length
                Start-Sleep -Milliseconds 500
            }
            throw ("ruleset daemon '" + $Scenario + "' did not return analysis within " + $TimeoutMs +
                "ms (daemon not ready / broaden not applied); last response length=" + $lastLen)
        }

        # Arms the slow-but-valid daemon: live (banner) until ReadyAfterMs, ready thereafter.
        function Reset-SlowButValidDiag {
            param([int]$ReadyAfterMs)
            $script:G236ReadyAfterMs = $ReadyAfterMs
            $script:G236Sw = [System.Diagnostics.Stopwatch]::StartNew()
        }
        $script:G236SlowDiag = {
            if ($script:G236Sw.ElapsedMilliseconds -lt $script:G236ReadyAfterMs) { return $script:G236Banner }
            return $script:G236Ready
        }
    }

    It 'the controlled fixture IS the payload the two failing CI jobs measured (length 278)' {
        # Ties the injection to the evidence: if this drifts, the RED/GREEN pair below stops
        # standing in for the observed failure and silently becomes a different experiment.
        $script:G236Banner.Length | Should -Be 278
        $script:G236Banner | Should -Match 'analysis did not complete'
        # ...and it must NOT satisfy the readiness pattern, or the whole condition is vacuous.
        $script:G236Banner | Should -Not -Match 'PSAvoidUsingWriteHost'
    }

    It 'RED-BEFORE: the OLD fixed-ceiling model FAILS a daemon that is live throughout and does become ready' {
        Reset-SlowButValidDiag -ReadyAfterMs 6000
        { Wait-OldFixedCeilingGate -Scenario 'BASE' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 2000 -GetDiag $script:G236SlowDiag } |
            Should -Throw -ExpectedMessage '*did not return analysis within 2000ms*'
        # THE FALSE-RED HALF: the very same daemon becomes ready moments later, so the failure
        # above was the gate giving up on healthy work -- not a real defect in the daemon.
        Start-Sleep -Milliseconds 4500
        (& $script:G236SlowDiag) | Should -Match 'PSAvoidUsingWriteHost'
    }

    It 'GREEN-AFTER: the repaired progress-aware model PASSES the SAME controlled condition' {
        Reset-SlowButValidDiag -ReadyAfterMs 6000
        $out = Wait-DaemonDiagReady -Scenario 'BASE' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
            -TimeoutMs 2000 -GetDiag $script:G236SlowDiag
        $out | Should -Match 'PSAvoidUsingWriteHost'
    }

    It 'MUTATION CONTROL: neutralising the progress grace turns GREEN-AFTER back to RED' {
        # The sharpest anti-vacuity check available: the SAME gate, the SAME injection, with the
        # ONE mechanism under repair switched off in-band (grace 0 => the deadline can no longer be
        # extended by observed liveness, which is exactly the old fixed-ceiling behaviour). If this
        # still passed, the progress extension would not be what makes GREEN-AFTER green.
        Reset-SlowButValidDiag -ReadyAfterMs 6000
        { Wait-DaemonDiagReady -Scenario 'BASE' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 2000 -ProgressGraceMs 0 -GetDiag $script:G236SlowDiag } |
            Should -Throw -ExpectedMessage '*did not return analysis within 2000ms*'
    }

    It 'ANTI-VACUITY: the repaired gate STILL FAILS a daemon that stays live but never becomes ready' {
        # The GREEN case above rides on liveness extending the deadline. If that had merely made
        # the gate unfailable, this would pass and GREEN would prove nothing. It must still throw,
        # and it must throw because the HARD CAP stopped an otherwise-endless extension.
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        { Wait-DaemonDiagReady -Scenario 'never-ready-live' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 500 -HardCapMs 3000 -ProgressGraceMs 2000 -PollSleepMs 300 -MaxPollSleepMs 300 `
                -GetDiag { $script:G236Banner } } |
            Should -Throw -ExpectedMessage '*HARD CAP reached*'
        $sw.Stop()
        # Finite: a permanently-live-but-never-ready daemon cannot drive the extension forever.
        $sw.ElapsedMilliseconds | Should -BeLessThan 9000
    }

    It 'HARD CAP clamps the progress grace: a 60000ms grace cannot outlive a 4000ms cap' {
        # Without the clamp this would run for a full minute. The elapsed bound IS the assertion:
        # it proves the cap, not the grace, is the ceiling that actually binds.
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        { Wait-DaemonDiagReady -Scenario 'grace-vs-cap' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 1000 -HardCapMs 4000 -ProgressGraceMs 60000 -PollSleepMs 200 -MaxPollSleepMs 200 `
                -GetDiag { $script:G236Banner } } |
            Should -Throw -ExpectedMessage '*HARD CAP reached*'
        $sw.Stop()
        $sw.ElapsedMilliseconds | Should -BeLessThan 12000
    }

    It 'DEAD DAEMON: a daemon that never answers fails FAST, far inside its budget, and says why' {
        # The old model burned its ENTIRE ceiling before admitting a dead daemon -- which is the
        # standing objection to simply raising the constant. Here darkness is not liveness, so no
        # extension is earned and the dark run trips its own short fuse.
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        { Wait-DaemonDiagReady -Scenario 'dead' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 60000 -GetDiag { '' } } |
            Should -Throw -ExpectedMessage '*daemon DARK*'
        $sw.Stop()
        $sw.ElapsedMilliseconds | Should -BeLessThan 10000
    }

    It 'PERMANENT FAILURE: an unavailable (PSES could not start) reply fails at once, not at the ceiling' {
        # 'unavailable' is permanent for the session, so waiting out any budget can only produce a
        # slower and less informative failure.
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        { Wait-DaemonDiagReady -Scenario 'unavail' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 30000 -GetDiag { $script:G236Unavailable } } |
            Should -Throw -ExpectedMessage '*PSES UNAVAILABLE*'
        $sw.Stop()
        $sw.ElapsedMilliseconds | Should -BeLessThan 8000
    }

    It 'the failure message carries the classification and the counters, never a bare $null' {
        # 000078 contract: the gate THROWS a bounded, diagnosable message. The old message could
        # not tell a warming daemon from a dead one; this one names which it was.
        $threw = $null
        try {
            Wait-DaemonDiagReady -Scenario 'diag' -Kind 'ruleset' -ReadyPattern 'PSAvoidUsingWriteHost' `
                -TimeoutMs 700 -HardCapMs 700 -PollSleepMs 200 -MaxPollSleepMs 200 `
                -GetDiag { $script:G236Banner } | Out-Null
        } catch { $threw = $_.Exception.Message }
        $threw | Should -Not -BeNullOrEmpty
        $threw | Should -Match 'polls='
        $threw | Should -Match 'live='
        $threw | Should -Match 'dark='
        $threw | Should -Match 'cap=700ms'
        $threw | Should -Match 'last response length=278'
    }
}

Describe 'Integration: edit-range diagnostic scoping (dispatch 000019)' -Skip:$script:SkipIntegration {
    # End-to-end over the REAL daemon with a REAL PostToolUse payload carrying
    # tool_response.structuredPatch. The adversarial control mirrors 000018: a file with
    # one diagnostic INSIDE the edited range (gci on the last line -> PSAvoidUsingCmdletAliases)
    # and one OUTSIDE it (an unapproved-verb function at the top -> PSUseApprovedVerbs). With
    # scoping on and the patch on the gci line, only the in-range rule surfaces; turning
    # scoping off makes the out-of-range rule reappear (RED-on-revert). Plus: fail open on a
    # string/empty tool_response, and the surfaced-vs-total telemetry.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Stop-IntegrationDaemon (info-independent reap, dispatch 000078)

        $script:S_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:S_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:S_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:S_Data
        $script:S_Fixtures = Join-Path $script:S_Data 'scope-000019'
        if (Test-Path -LiteralPath $script:S_Fixtures) { Remove-Item -LiteralPath $script:S_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:S_Fixtures | Out-Null

        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:S_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:S_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # Fixture: unapproved-verb function (line 1 -> PSUseApprovedVerbs, OUT of range)
        # and an alias on the LAST line (line 11 -> PSAvoidUsingCmdletAliases, IN range).
        # Comment padding between keeps the two findings far apart with nothing else firing.
        $script:S_File = Join-Path $script:S_Fixtures 'scope.ps1'
        $lines = @(
            'function Frobnicate-Thing {',
            '    Get-Process',
            '}',
            '# padding', '# padding', '# padding', '# padding', '# padding', '# padding', '# padding',
            'gci')
        Set-Content -LiteralPath $script:S_File -Value ($lines -join "`n") -Encoding ascii
        $script:S_GciLine = 11

        # structuredPatch as the PostToolUse tool_response would carry it: the edit
        # touched only the gci line (newStart = 11, newLines = 1).
        $script:S_Patch = @(@{ oldStart = 11; oldLines = 1; newStart = $script:S_GciLine; newLines = 1; lines = @('-gci', '+gci') })

        function New-ScopeStdin {
            # Build a PostToolUse payload. $Patch present -> tool_response with that patch;
            # $ErrString set -> a STRING tool_response (a failed edit); neither -> an EMPTY
            # patch (a Write that created a new file). Depth 8: structuredPatch nests deep.
            param($Patch, [string]$ErrString)
            $tr = if (-not [string]::IsNullOrEmpty($ErrString)) { $ErrString }
                  elseif ($null -ne $Patch) { @{ filePath = $script:S_File; structuredPatch = $Patch } }
                  else { @{ type = 'create'; filePath = $script:S_File; structuredPatch = @() } }
            return (@{ session_id = $script:S_Sid; tool_input = @{ file_path = $script:S_File }; cwd = $script:S_Fixtures; tool_response = $tr } | ConvertTo-Json -Depth 8 -Compress)
        }
        function Get-ScopeDiag {
            param($Patch, [string]$ErrString, [hashtable]$ExtraEnv = @{ })
            Invoke-PluginHook -ScriptPath (Join-Path $script:S_ScriptsDir 'lsp-client.ps1') `
                -StdinJson (New-ScopeStdin -Patch $Patch -ErrString $ErrString) `
                -ExtraArgs @() -CapMs 25000 -DataRoot $script:S_Data `
                -ExtraEnv (@{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' } + $ExtraEnv)
        }

        $script:S_Sid = 'scope-000019-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-PluginHook -ScriptPath (Join-Path $script:S_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:S_Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:S_Data -ExtraEnv @{ } | Out-Null
        $sf = Join-Path $script:S_Data ('session/' + $script:S_Sid + '.json')
        $script:S_Info = $null
        for ($i = 0; $i -lt 60; $i++) {
            if (Test-Path $sf) { $o = Get-Content $sf -Raw | ConvertFrom-Json; if ($o.state -eq 'ready') { $script:S_Info = $o; break } }
            Start-Sleep -Milliseconds 500
        }
    }

    AfterAll {
        # Info-independent reap by recorded session id (dispatch 000078): reads the session
        # file fresh, so a daemon that warmed up after the bounded wait timed out is reaped.
        [void](Stop-IntegrationDaemon -SessionId $script:S_Sid -DataRoot $script:S_Data)
        $sf = Join-Path $script:S_Data ('session/' + $script:S_Sid + '.json')
        if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $script:S_Fixtures) { Remove-Item -LiteralPath $script:S_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'brings up the daemon for the scoping session' {
        $script:S_Info | Should -Not -BeNullOrEmpty
    }

    It 'GREEN: scoping on + a patch on the gci line surfaces only the in-range rule' {
        # scopeToEdit defaults ON. The edit touched line 11 (gci) -> only
        # PSAvoidUsingCmdletAliases (line 11) surfaces; PSUseApprovedVerbs (line 1) is
        # filtered as out-of-range.
        $out = Get-ScopeDiag -Patch $script:S_Patch -ExtraEnv @{ }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Not -Match 'PSUseApprovedVerbs'
    }

    It 'RED on revert: scopeToEdit=off surfaces the whole file again (the out-of-range rule reappears)' {
        # Same payload, scoping OFF -> both rules surface (byte-for-byte the pre-000019
        # whole-file behavior). This is the adversarial control: the GREEN above is only
        # meaningful because this RED proves the out-of-range rule was really there.
        $out = Get-ScopeDiag -Patch $script:S_Patch -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_scopeToEdit = 'false' }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Match 'PSUseApprovedVerbs'
    }

    It 'FAIL OPEN: a string tool_response (a failed edit) surfaces the whole file' {
        # Scoping on, but the tool_response is a string error -> indeterminate range ->
        # everything surfaces. A scoping failure must never hide a diagnostic.
        $out = Get-ScopeDiag -ErrString 'Error: String to replace not found in file.' -ExtraEnv @{ }
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Match 'PSUseApprovedVerbs'
    }

    It 'FAIL OPEN: an empty structuredPatch (a Write that created the file) surfaces the whole file' {
        # Scoping on, empty patch (a create IS the whole file) -> whole-file, never
        # scoped to nothing.
        $out = Get-ScopeDiag -ExtraEnv @{ }   # no patch, no err -> empty structuredPatch
        $out | Should -Match 'PSAvoidUsingCmdletAliases'
        $out | Should -Match 'PSUseApprovedVerbs'
    }

    It 'telemetry records surfaced-vs-total so the noise reduction is measurable' {
        # With stats on and scoping applied, the stats line records scopeApplied=true and
        # scopeSurfaced < scopeTotal (1 surfaced of 2 whole-file candidates).
        $statsFile = Join-Path $script:S_Data 'logs/stats.jsonl'
        $before = if (Test-Path -LiteralPath $statsFile) { @(Get-Content -LiteralPath $statsFile).Count } else { 0 }
        Get-ScopeDiag -Patch $script:S_Patch -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_enableStats = 'true' } | Out-Null
        @(Get-Content -LiteralPath $statsFile).Count | Should -BeGreaterThan $before
        $last = (@(Get-Content -LiteralPath $statsFile))[-1] | ConvertFrom-Json
        $last.scopeApplied | Should -BeTrue
        [int]$last.scopeSurfaced | Should -Be 1            # only gci is on the edited line
        [int]$last.scopeTotal | Should -BeGreaterThan 1    # >= the verb + alias whole-file candidates
        [int]$last.scopeSurfaced | Should -BeLessThan ([int]$last.scopeTotal)
    }
}

Describe 'Integration: supervised restart + incomplete/degraded status (dispatch 000022)' -Skip:$script:SkipIntegration {
    # Proves the three live behaviors the audit graded untested:
    #   (a) a mid-session PSES child exit is RECOVERED by a bounded daemon-side re-spawn,
    #       and a subsequent request returns a real diagnostic (R1 + R2-fatal);
    #   (b) a non-settling pass returns a VISIBLE 'incomplete' status end-to-end through the
    #       client -- never empty/clean (the Spine-1 false-clean);
    #   (d) a PSSA-absent daemon comes up without crashing and surfaces a VISIBLE parser-only
    #       'degraded' status (R6-surfaced).
    # (b) and (d) launch the daemon DIRECTLY so the test can force a daemon param the
    # shipping userConfig surface does not expose (-MaxWaitMs 1) and a data root with no
    # vendored PSSA -- without touching any user-facing default.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Stop-IntegrationDaemon (info-independent reap, dispatch 000078)

        # Launch pses-daemon.ps1 DIRECTLY (long-lived) with arbitrary args + env. Returns
        # the daemon Process. The daemon writes nothing to stdout/stderr (it logs to files);
        # we drain both streams asynchronously so their buffers never fill.
        function Start-RawDaemon {
            param([string]$Sid, [string]$DataRoot, [string[]]$ExtraArgs, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            $daemon = Join-Path $script:R_ScriptsDir 'pses-daemon.ps1'
            $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $daemon,
                '-SessionId', $Sid, '-PsHost', 'pwsh', '-DataRoot', $DataRoot) + @($ExtraArgs)
            Add-ProcessArguments $psi ($argList | Where-Object { $_ })
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardOutput.ReadToEndAsync()
            $null = $p.StandardError.ReadToEndAsync()
            return $p
        }

        function Wait-DaemonReady {
            param([string]$DataRoot, [string]$Sid, [int]$Tries = 80)
            $sf = Join-Path $DataRoot ('session/' + $Sid + '.json')
            for ($i = 0; $i -lt $Tries; $i++) {
                if (Test-Path $sf) {
                    $o = Get-Content $sf -Raw | ConvertFrom-Json
                    if ($o.state -eq 'ready') { return $o }
                }
                Start-Sleep -Milliseconds 500
            }
            return $null
        }

        $script:R_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        # Share the warm-start block's data root so the PSES/PSSA bootstrap is a no-op.
        $script:R_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:R_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:R_Data

        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:R_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:R_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # (a) RESTART daemon -- launched via the real SessionStart hook (default params,
        # so MaxPsesRestarts = 3). We kill its PSES child mid-It and assert recovery.
        $script:R_SidA = 'restart-000022-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-PluginHook -ScriptPath (Join-Path $script:R_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:R_SidA } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:R_Data -ExtraEnv @{ } | Out-Null
        $script:R_InfoA = Wait-DaemonReady -DataRoot $script:R_Data -Sid $script:R_SidA

        # (b) INCOMPLETE daemon -- launched directly with -MaxWaitMs 1 so every pass returns
        # before any publish can settle (a deterministic non-settling pass).
        $script:R_SidB = 'incomplete-000022-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:R_ProcB = Start-RawDaemon -Sid $script:R_SidB -DataRoot $script:R_Data -ExtraArgs @('-MaxWaitMs', '1') -ExtraEnv @{ }
        $script:R_InfoB = Wait-DaemonReady -DataRoot $script:R_Data -Sid $script:R_SidB

        # (d) DEGRADED daemon -- launched directly against a FRESH data root that has NO
        # vendored PSSA (no modules/ dir), with PSES_BUNDLE_PATH pointed at the SHARED
        # bundle so PSES still launches. pssaAvailable resolves $false -> parser-only.
        $script:R_DataD = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-degraded-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:R_DataD | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:R_DataD -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:R_BundleShared = Join-Path $script:R_Data 'PowerShellEditorServices'
        $script:R_SidD = 'degraded-000022-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:R_ProcD = Start-RawDaemon -Sid $script:R_SidD -DataRoot $script:R_DataD -ExtraArgs @() -ExtraEnv @{ PSES_BUNDLE_PATH = $script:R_BundleShared }
        $script:R_InfoD = Wait-DaemonReady -DataRoot $script:R_DataD -Sid $script:R_SidD

        # (e) EXHAUSTION daemon -- launched directly with -MaxPsesRestarts 0 so the FIRST
        # mid-session PSES exit spends the budget immediately. Proves the "never dies"
        # guarantee: on exhaustion the daemon does NOT exit -- it flips the session file to
        # 'degraded' and keeps serving 'incomplete'.
        $script:R_SidE = 'exhaust-000022-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:R_ProcE = Start-RawDaemon -Sid $script:R_SidE -DataRoot $script:R_Data -ExtraArgs @('-MaxPsesRestarts', '0') -ExtraEnv @{ }
        $script:R_InfoE = Wait-DaemonReady -DataRoot $script:R_Data -Sid $script:R_SidE
    }

    AfterAll {
        # Rescue this block's ISOLATED root into the uploaded artifact tree FIRST (dispatch 000159
        # leg 1a). It goes first, ahead of the reap and ahead of the session-file cleanup below,
        # because that cleanup discards session/<sid>.json from THIS root too -- and the session
        # file (recorded pid + state) is half the diagnostic value. The root lives under the OS
        # temp dir, outside psls-test-data/**, so CI would never see it in any case.
        [void](Save-IsolatedDataRootLog -DataRoot $script:R_DataD -Tag '000022-degraded')
        # Reap every daemon + its PSES child. Daemon (a) is launched DETACHED via session-start
        # (no Process handle), so reap it info-independently by recorded session id, reading the
        # session file fresh -- the dispatch 000078 leak vector the null-gated $infos loop missed
        # when Wait-DaemonReady timed out under contention. Daemons (b)/(d)/(e) are raw launches
        # whose Process handles Kill($true) the tree below.
        [void](Stop-IntegrationDaemon -SessionId $script:R_SidA -DataRoot $script:R_Data)
        $infos = @($script:R_InfoA, $script:R_InfoB, $script:R_InfoD, $script:R_InfoE)
        foreach ($info in $infos) {
            if ($null -ne $info) {
                foreach ($pidVal in @($info.pid, $info.psesPid)) {
                    if ($pidVal) { Stop-Process -Id ([int]$pidVal) -Force -ErrorAction SilentlyContinue }
                }
            }
        }
        foreach ($p in @($script:R_ProcB, $script:R_ProcD, $script:R_ProcE)) {
            try { if ($null -ne $p -and -not $p.HasExited) { $p.Kill($true) } } catch { }
        }
        foreach ($pair in @(@($script:R_Data, $script:R_SidA), @($script:R_Data, $script:R_SidB), @($script:R_DataD, $script:R_SidD), @($script:R_Data, $script:R_SidE))) {
            $sf = Join-Path $pair[0] ('session/' + $pair[1] + '.json')
            if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        }
        # RETRY, not one-shot (dispatch 000295 fix-forward): this root's daemon (d) is a raw
        # launch whose Process handle Kill($true) reaches above, same as (b)/(e) -- but unlike
        # those two (which route their -DataRoot removal through Remove-PslsRootWithRetry a few
        # lines below in their own sibling blocks), this one still called a single-shot
        # Remove-Item straight after the kill. MEASURED on this branch: windows-pwsh and
        # windows-powershell both left a `psls-degraded-*` survivor while every POSIX leg (whose
        # unlink does not wait on a live process's open handles at all) stayed clean -- the exact
        # signature of the kill/remove race Remove-PslsRootWithRetry exists to absorb, per its own
        # header. Route through it instead of a bare Remove-Item.
        Remove-PslsRootWithRetry -Path $script:R_DataD
    }

    It '(a) recovers from a mid-session PSES exit: a subsequent request returns a real diagnostic (R1 + R2-fatal)' {
        $script:R_InfoA | Should -Not -BeNullOrEmpty
        $origPsesPid = [int]$script:R_InfoA.psesPid
        $origPsesPid | Should -BeGreaterThan 0
        (Get-Process -Id $origPsesPid -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty   # PSES alive pre-kill

        # Kill the PSES child mid-session. The daemon's idle loop must detect the exit and
        # re-spawn a fresh PSES (bounded), updating the session file's psesPid.
        Stop-Process -Id $origPsesPid -Force -ErrorAction SilentlyContinue

        $sf = Join-Path $script:R_Data ('session/' + $script:R_SidA + '.json')
        $newPsesPid = 0
        for ($i = 0; $i -lt 80; $i++) {
            Start-Sleep -Milliseconds 500
            if (Test-Path $sf) {
                $o = Get-Content $sf -Raw | ConvertFrom-Json
                $pp = [int](Get-Prop $o 'psesPid')
                if ($pp -gt 0 -and $pp -ne $origPsesPid) { $newPsesPid = $pp; break }
            }
        }
        $newPsesPid | Should -BeGreaterThan 0           # a NEW PSES was re-spawned (the daemon did not die)
        $newPsesPid | Should -Not -Be $origPsesPid
        $script:R_InfoA = Get-Content $sf -Raw | ConvertFrom-Json   # refresh recorded pids for AfterAll

        # The recovered daemon serves a REAL result again -- not a dead pipe or silence.
        $fix = Join-Path $script:R_Data 'pester-restart-fixture.ps1'
        "function Frobnicate-Restart {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii   # PSUseApprovedVerbs
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:R_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:R_SidA; tool_input = @{ file_path = $fix }; cwd = $script:R_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:R_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        $out | Should -Match 'PSUseApprovedVerbs'
    }

    It '(b) a non-settling pass surfaces a VISIBLE incomplete status, never empty/clean (Spine-1 false-clean)' {
        $script:R_InfoB | Should -Not -BeNullOrEmpty   # the -MaxWaitMs 1 daemon came up ready
        $fix = Join-Path $script:R_Data 'pester-incomplete-fixture.ps1'
        # Clean-parsing (so it passes the client's in-process parser pre-pass and reaches the
        # daemon) and would trip PSUseApprovedVerbs on a settled pass -- but the pass cannot
        # settle (MaxWaitMs=1), so the client must render 'incomplete', not silence.
        "function Frobnicate-Incomplete {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:R_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:R_SidB; tool_input = @{ file_path = $fix }; cwd = $script:R_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:R_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        $out | Should -Match 'analysis did not complete'      # the visible incomplete banner
        $out | Should -Match 'unavailable'
        $out | Should -Not -Match 'PSUseApprovedVerbs'        # NOT a settled finding list
    }

    It '(d) PSSA-absent surfaces a VISIBLE parser-only degraded status and does not crash (R6-surfaced)' {
        $script:R_InfoD | Should -Not -BeNullOrEmpty   # daemon came up ready despite no vendored PSSA (no crash)
        $fix = Join-Path $script:R_DataD 'pester-degraded-fixture.ps1'
        "function Frobnicate-Degraded {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        # It-time serve-readiness gate (dispatch 000236, closing dispatch 000159's deferred step 3).
        # This It used to fire ONE un-gated request and assert on whatever came back, so a daemon
        # still warming returned the transient 'incomplete' banner and the assertion tripped on a
        # state that was never the state under test. Observed on PR #164 windows-pwsh: the isolated
        # daemon's pre-warm took 5022 ms under contention, the single request hit the daemon's own
        # 5000 ms MaxWaitMs, and 'analysis did not settle (cause=settle-timeout) -> incomplete' was
        # asserted against 'parser-only'. The 000159 instrumentation supplied the deciding evidence:
        # the hook was NEITHER killed-at-cap NOR empty-stdout ('ok -- completed with output
        # [elapsedMs=6032 capMs=25000 exit=0]'), so a WIDENED WINDOW was never the answer -- it
        # finished in 6 s against a 25 s cap. Bounded progress-aware retry is. On a healthy runner
        # the same daemon settles in ~1.7 s, so the gate is a no-op there.
        # Budget scaled to THIS scenario, not inherited: the healthy path settles in ~1.7 s and the
        # worst observed pre-warm was 5.0 s, so 60000 ms base / 120000 ms cap is ample headroom
        # while still failing a genuine PSSA-absent regression in half the default cap's time.
        $out = Wait-DaemonDiagReady -Scenario 'degraded' -Kind 'supervised-restart' `
            -ReadyPattern 'parser-only' -SessionId $script:R_SidD -TimeoutMs 60000 -HardCapMs 120000 `
            -GetDiag {
                Invoke-PluginHook -ScriptPath (Join-Path $script:R_ScriptsDir 'lsp-client.ps1') `
                    -StdinJson (@{ session_id = $script:R_SidD; tool_input = @{ file_path = $fix }; cwd = $script:R_DataD } | ConvertTo-Json -Compress) `
                    -ExtraArgs @() -CapMs 25000 -DataRoot $script:R_DataD -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
            }
        # Non-vacuity: the gate guarantees 'parser-only' (re-asserted here, the 000087 house
        # pattern), but 'PSScriptAnalyzer unavailable' is NOT part of the ready pattern -- it is
        # independent content the gate cannot manufacture, so this It still discriminates.
        $out | Should -Match 'parser-only'
        $out | Should -Match 'PSScriptAnalyzer unavailable'
    }

    It '(e) on an exhausted re-spawn budget the daemon STAYS UP and serves incomplete -- it never silently dies (000022 Q(a)/Q(d))' {
        $script:R_InfoE | Should -Not -BeNullOrEmpty
        $daemonPid = [int]$script:R_InfoE.pid
        $origPsesPid = [int]$script:R_InfoE.psesPid

        # Kill PSES. With MaxPsesRestarts=0 the first detection spends the budget at once:
        # the daemon must flip the session file to 'degraded' WITHOUT exiting.
        Stop-Process -Id $origPsesPid -Force -ErrorAction SilentlyContinue
        $sf = Join-Path $script:R_Data ('session/' + $script:R_SidE + '.json')
        $state = ''
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Milliseconds 500
            if (Test-Path $sf) { $state = [string](Get-Prop (Get-Content $sf -Raw | ConvertFrom-Json) 'state') }
            if ($state -eq 'degraded') { break }
        }
        $state | Should -Be 'degraded'                                                          # exhaustion is observable
        (Get-Process -Id $daemonPid -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty # the daemon did NOT exit

        # And every request now returns the VISIBLE incomplete status -- never empty/clean.
        $fix = Join-Path $script:R_Data 'pester-exhaust-fixture.ps1'
        "function Frobnicate-Exhaust {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:R_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:R_SidE; tool_input = @{ file_path = $fix }; cwd = $script:R_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:R_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        $out | Should -Match 'analysis did not complete'
        $out | Should -Match 'unavailable'
    }
}

# ===========================================================================
# First-start install-incomplete is VISIBLE, never silence (dispatch 000024)
# ===========================================================================
Describe 'Integration: first-start install-incomplete is VISIBLE (dispatch 000024)' -Skip:$script:SkipIntegration {
    # Extends the 000022 false-clean guarantee from MID-SESSION to INSTALL-TIME. The 000023
    # audit (dead-proxy probe) proved a clean-box bootstrap failure is silent end to end:
    # ensure-pses fails log-only, session-start swallows it, and the daemon exits BEFORE the
    # pipe -- so the client connect-fails and the first edit shows NOTHING (identical to
    # "analyzed, clean"). These tests drive that exact clean-box scenario and assert it is now
    # VISIBLE: a missing-bundle first start serves 'unavailable', ensure-pses fails loud and
    # non-destructively, and session-start surfaces the failure instead of swallowing it.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # New-PluginHookOutcome + Save-IsolatedDataRootLog (000159 leg 1a)

        # Run a plugin script under pwsh with an explicit data root + extra env; capture stdout,
        # stderr, and the exit code SEPARATELY (the fail-loud test asserts on all three).
        function Invoke-CaptureU {
            param([string]$ScriptPath, [string]$DataRoot, [string[]]$ExtraArgs, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi ((@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($ExtraArgs)) | Where-Object { $_ })
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $outT = $p.StandardOutput.ReadToEndAsync()
            $errT = $p.StandardError.ReadToEndAsync()
            # At the cap the child's tree is stopped on either host, and none may outlive the case (dispatch 000327;
            # Stop-PslsChildTree, Integration.Common.ps1): Windows PowerShell 5.1 has no Process.Kill(bool).
            if (-not $p.WaitForExit(60000)) {
                if (-not (Stop-PslsChildTree -Process $p)) { throw ('Invoke-CaptureU: the child it stopped at its 60 s cap (pid ' + $p.Id + ') still runs: ' + $ScriptPath) }
                return @{ ExitCode = -999; Out = ''; Err = 'timeout' }
            }
            [void]$outT.Wait(2000); [void]$errT.Wait(2000)
            return @{ ExitCode = $p.ExitCode; Out = $outT.Result; Err = $errT.Result }
        }

        # Run a hook (session-start / lsp-client) with stdin JSON + extra env; return stdout.
        function Invoke-HookEnvU {
            param([string]$ScriptPath, [string]$StdinJson, [string[]]$ExtraArgs, [int]$CapMs, [string]$DataRoot, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            Add-ProcessArguments $psi ((@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($ExtraArgs)) | Where-Object { $_ })
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $stdoutTask = $p.StandardOutput.ReadToEndAsync()
            if ($StdinJson) {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($StdinJson)
                $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $p.StandardInput.BaseStream.Flush()
            }
            $p.StandardInput.Close()
            # Diagnosability only (dispatch 000159 leg 1a): times stdin-close -> exit/kill so an
            # empty return can be told apart from a cap overrun. Return values are unchanged.
            $swHook = [System.Diagnostics.Stopwatch]::StartNew()
            if (-not $p.WaitForExit($CapMs)) {
                try { $p.Kill($true) } catch { }
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ScriptPath $ScriptPath -DataRoot $DataRoot
                return ''
            }
            # THE CHILD HAS ALREADY EXITED -- this is a DRAIN of bytes already in the pipe, not a
            # wait on work, so bounding it by a constant unrelated to the caller's cap is what
            # loses them. 1500ms was that constant. On a loaded runner the drain of an exited
            # process can miss it, `stdout-read-timeout` fires, and Invoke-PluginHook returns ''
            # for output the plugin DID produce -- indistinguishable at the assertion from the
            # silent connect-fail these tests exist to catch. MEASURED, dispatch 000283: CI run
            # 34076840651 windows-pwsh, `stdout-read-timeout ... [elapsedMs=2628 capMs=25000
            # exit=0 script=lsp-client.ps1]`, with that session's own client log recording
            # `emitted 0 diagnostic(s) [status=incomplete]` 1.6s BEFORE the harness gave up.
            # Bounded by the caller's cap instead, floored at the old constant so no call site
            # gets a shorter drain than it had. It cannot hang: the process has exited, so the
            # redirected stream reaches EOF once its buffer is drained.
            [void]$stdoutTask.Wait([Math]::Max(1500, $CapMs))
            if (-not $stdoutTask.IsCompleted) {
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'stdout-read-timeout' -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ScriptPath -DataRoot $DataRoot
                return ''
            }
            $hookReason = 'ok'
            if ([string]::IsNullOrEmpty($stdoutTask.Result)) { $hookReason = 'exited-empty-stdout' }
            $script:PslsHookOutcome = New-PluginHookOutcome -Reason $hookReason -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ScriptPath -DataRoot $DataRoot
            return $stdoutTask.Result
        }

        # Launch pses-daemon.ps1 DIRECTLY with arbitrary args + env; return the Process. The
        # daemon logs to files; drain stdout/stderr so their buffers never fill.
        function Start-RawDaemonU {
            param([string]$Sid, [string]$DataRoot, [string[]]$ExtraArgs, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            $daemon = Join-Path $script:U_ScriptsDir 'pses-daemon.ps1'
            $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $daemon,
                '-SessionId', $Sid, '-PsHost', 'pwsh', '-DataRoot', $DataRoot) + @($ExtraArgs)
            Add-ProcessArguments $psi ($argList | Where-Object { $_ })
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardOutput.ReadToEndAsync()
            $null = $p.StandardError.ReadToEndAsync()
            return $p
        }

        # Wait for the daemon's session file to reach a SPECIFIC state (e.g. 'unavailable').
        function Wait-DaemonStateU {
            param([string]$DataRoot, [string]$Sid, [string]$State, [int]$Tries = 80)
            $sf = Join-Path $DataRoot ('session/' + $Sid + '.json')
            for ($i = 0; $i -lt $Tries; $i++) {
                if (Test-Path $sf) {
                    $o = Get-Content $sf -Raw | ConvertFrom-Json
                    if ([string](Get-Prop $o 'state') -eq $State) { return $o }
                }
                Start-Sleep -Milliseconds 300
            }
            return $null
        }

        $script:U_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        # A dead proxy forces every outbound download to a refused address -- the audit's own
        # method, deterministic on pwsh (.NET Core honors HTTP(S)_PROXY env). No real network.
        $script:U_DeadProxy = @{ HTTPS_PROXY = 'http://127.0.0.1:1'; HTTP_PROXY = 'http://127.0.0.1:1'; ALL_PROXY = 'http://127.0.0.1:1' }

        $mk = {
            param($tag)
            $d = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000024-' + $tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Force -Path $d | Out-Null
            # Inside the closure, so EVERY root it mints is marked, not just the first
            # (dispatch 000295).
            Set-PslsOwnerMarker -DataRoot $d -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
            return $d
        }
        $script:U_RootMarquee = & $mk 'marquee'
        $script:U_RootLoud = & $mk 'loud'
        $script:U_RootNonDestr = & $mk 'nondestr'
        $script:U_RootSurface = & $mk 'surface'

        # Seed a prior "working" bundle (sentinel start script) for the non-destructive test,
        # but write NO marker -- so ensure-pses skips its fast-path no-op and takes the
        # re-bootstrap path, where the OLD code wiped the bundle BEFORE the single download.
        $script:U_Seed = Join-Path $script:U_RootNonDestr 'PowerShellEditorServices/PowerShellEditorServices/Start-EditorServices.ps1'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $script:U_Seed) | Out-Null
        'SENTINEL-PRIOR-BUNDLE-000024' | Set-Content -LiteralPath $script:U_Seed -Encoding ascii

        # (marquee) launch the daemon against a guaranteed-MISSING bundle. It must come up
        # SERVING 'unavailable' (create the pipe + write the session file) -- not exit 1 before
        # the pipe (the old first-start blind spot). PSES_BUNDLE_PATH pins the missing path so
        # the test is hermetic regardless of any ambient bundle under CLAUDE_PLUGIN_DATA.
        $script:U_Missing = Join-Path $script:U_RootMarquee 'no-such-bundle'
        $script:U_Sid = 'unavail-000024-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:U_Proc = Start-RawDaemonU -Sid $script:U_Sid -DataRoot $script:U_RootMarquee -ExtraArgs @() -ExtraEnv @{ PSES_BUNDLE_PATH = $script:U_Missing }
        $script:U_Info = Wait-DaemonStateU -DataRoot $script:U_RootMarquee -Sid $script:U_Sid -State 'unavailable'
    }

    AfterAll {
        # Rescue this block's ISOLATED roots into the uploaded artifact tree FIRST (dispatch 000159
        # leg 1a) -- they are under the OS temp dir, not psls-test-data/**, so CI never sees them.
        foreach ($pair in @(@($script:U_RootMarquee, 'marquee'), @($script:U_RootLoud, 'loud'),
                @($script:U_RootNonDestr, 'nondestr'), @($script:U_RootSurface, 'surface'))) {
            [void](Save-IsolatedDataRootLog -DataRoot $pair[0] -Tag ('000024-' + $pair[1]))
        }
        if ($null -ne $script:U_Info) {
            foreach ($pidVal in @($script:U_Info.pid, $script:U_Info.psesPid)) {
                if ($pidVal) { Stop-Process -Id ([int]$pidVal) -Force -ErrorAction SilentlyContinue }
            }
        }
        try { if ($null -ne $script:U_Proc -and -not $script:U_Proc.HasExited) { $script:U_Proc.Kill($true) } } catch { }
        # RETRY, not one-shot (dispatch 000295): a killed daemon's file handles on its own
        # -DataRoot are not always released the instant Get-Process stops seeing the pid --
        # MEASURED this session, one Remove-Item here still lost that narrower race even after
        # an upstream pid-death wait succeeded. Remove-PslsRootWithRetry is the shared retry
        # (Integration.Common.ps1); never throws, so a root that survives every retry is left
        # for the dispatch-000295 zero-net-new-roots census to catch, exactly as intended.
        foreach ($d in @($script:U_RootMarquee, $script:U_RootLoud, $script:U_RootNonDestr, $script:U_RootSurface)) {
            if ($d) { Remove-PslsRootWithRetry -Path $d }
        }
    }

    It '(marquee) a clean-box first edit on a missing bundle shows a VISIBLE unavailable banner, never silence' {
        # The daemon came up serving 'unavailable' instead of dying before the pipe (000024).
        $script:U_Info | Should -Not -BeNullOrEmpty
        [string](Get-Prop $script:U_Info 'state') | Should -Be 'unavailable'
        (Get-Process -Id ([int]$script:U_Info.pid) -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty

        # Drive a FIRST edit on a clean-PARSING file (so it passes the client's in-process
        # parser pre-pass and actually reaches the daemon). Before 000024 this showed nothing.
        $fix = Join-Path $script:U_RootMarquee 'pester-unavailable-fixture.ps1'
        "function Frobnicate-Unavailable {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-HookEnvU -ScriptPath (Join-Path $script:U_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:U_Sid; tool_input = @{ file_path = $fix }; cwd = $script:U_RootMarquee } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:U_RootMarquee -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }

        $out | Should -Not -BeNullOrEmpty                       # NOT silence -- the whole point
        $out | Should -Match 'unavailable'                      # the visible banner
        $out | Should -Match 'not installed'                    # install-specific (distinct wording)
        $out | Should -Match 'bootstrap'
        $out | Should -Not -Match 'analysis did not complete'   # NOT the transient 'incomplete' banner
        $out | Should -Not -Match 'PSUseApprovedVerbs'          # NOT a settled finding list
    }

    It 'ensure-pses fails LOUD on an unreachable download: non-zero exit + a clear stderr message' {
        $r = Invoke-CaptureU -ScriptPath (Join-Path $script:U_ScriptsDir 'ensure-pses.ps1') -DataRoot $script:U_RootLoud -ExtraArgs @() -ExtraEnv $script:U_DeadProxy
        $r.ExitCode | Should -Not -Be 0
        $r.Err | Should -Match 'ensure-pses'
        $r.Err | Should -Match 'bootstrap failed'
    }

    It 'ensure-pses is NON-DESTRUCTIVE on a failed re-run: the pre-existing bundle survives' {
        # ensure-pses targets CLAUDE_PLUGIN_DATA/PowerShellEditorServices (NOT PSES_BUNDLE_PATH),
        # so the seeded sentinel lives inside the very bundle the OLD code wiped before download.
        $r = Invoke-CaptureU -ScriptPath (Join-Path $script:U_ScriptsDir 'ensure-pses.ps1') -DataRoot $script:U_RootNonDestr -ExtraArgs @() -ExtraEnv $script:U_DeadProxy
        $r.ExitCode | Should -Not -Be 0                                    # the re-bootstrap failed (loud)
        (Test-Path -LiteralPath $script:U_Seed) | Should -BeTrue           # prior bundle SURVIVED
        (Get-Content -LiteralPath $script:U_Seed -Raw) | Should -Match 'SENTINEL-PRIOR-BUNDLE-000024'
    }

    It 'session-start SURFACES a bootstrap failure via additionalContext (no longer swallowed)' {
        $sid = 'ss-surface-000024-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $out = Invoke-HookEnvU -ScriptPath (Join-Path $script:U_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:U_RootSurface -ExtraEnv $script:U_DeadProxy

        $out | Should -Match 'hookSpecificOutput'      # emitted on the SessionStart channel
        $out | Should -Match 'SessionStart'
        $out | Should -Match 'bootstrap'               # the actionable failure message
        $out | Should -Match 'unavailable'

        # Reap the detached daemon session-start launched (it comes up serving 'unavailable').
        # THE REAL dispatch-000295 defect (fix-forward, not a Windows handle-drain race -- that
        # explanation is falsified by this same fixture leaking deterministically on ubuntu-pwsh
        # and macos-pwsh too, where an unlink does not wait on a live process's open handles):
        # session-start.ps1 fires Start-PsesDaemonDetached and exits immediately WITHOUT waiting
        # for the daemon to do anything (000030's fire-and-forget launch, by design), so by the
        # time Invoke-HookEnvU returns, the daemon's session/<sid>.json may not exist yet. Every
        # OTHER daemon in this file is launched via the test's own Start-RawDaemonU/Start-
        # RawDaemon and explicitly waited to a determinate state (Wait-DaemonStateU /
        # Wait-DaemonAnyState) before the test ever proceeds -- this was the one case that
        # skipped that wait and read the session file exactly once. A one-shot Test-Path here
        # loses that startup race often enough to be the deterministic `psls-000024-surface-*`
        # survivor the census caught on every CI leg: the reap below was skipped ENTIRELY, the
        # daemon (designed to NEVER exit while 'unavailable') was never asked to die, and no
        # amount of retrying the DIRECTORY REMOVAL in AfterAll can wait out a process that was
        # never told to stop. WAIT for the file first, same bound as BeforeAll's own
        # Wait-DaemonStateU for the marquee sub-case, THEN kill by pid.
        $sf = Join-Path $script:U_RootSurface ('session/' + $sid + '.json')
        for ($w = 0; $w -lt 80 -and -not (Test-Path $sf); $w++) { Start-Sleep -Milliseconds 300 }
        if (Test-Path $sf) {
            $o = Get-Content $sf -Raw | ConvertFrom-Json
            foreach ($pidVal in @((Get-Prop $o 'pid'), (Get-Prop $o 'psesPid'))) {
                if (-not $pidVal) { continue }
                try { Stop-Process -Id ([int]$pidVal) -Force -ErrorAction SilentlyContinue } catch { }
                for ($i = 0; $i -lt 100 -and $null -ne (Get-Process -Id ([int]$pidVal) -ErrorAction SilentlyContinue); $i++) {
                    Start-Sleep -Milliseconds 50
                }
            }
        }
    }
}

Describe 'Integration: pses-stdio.ps1 emits no pre-handshake stdout (dispatch 000025 stdout-silence)' -Skip:$script:SkipIntegration {
    # pses-stdio.ps1 now dot-sources lsp-common.ps1 for the single-source Get-PluginVersion
    # HostVersion stamp. Its stdout IS the LSP byte stream once -Stdio starts, so a single
    # stray byte from the new import would corrupt the protocol. This drives the launcher on
    # the reachable bundle-MISSING path -- which exercises the import, then exits 1 with the
    # error on STDERR -- and asserts stdout is byte-empty. Spawns the CURRENT host, so it is a
    # real invocation under pwsh in CI and under Windows PowerShell 5.1 locally. Adversarial
    # control: add a bare emitting line to lsp-common.ps1 (or pses-stdio.ps1) ahead of the
    # handshake and the 'stdout is empty' assertion goes RED.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        $script:S_Stdio = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pses-stdio.ps1'
        $script:S_Host = (Get-Process -Id $PID).Path
    }
    It 'writes ZERO bytes to stdout when the bundle is missing (error -> stderr, exit 1)' {
        $missing = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000025-absent-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:S_Host; $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:S_Stdio)
        $psi.EnvironmentVariables['PSES_BUNDLE_PATH'] = $missing
        $p = [System.Diagnostics.Process]::Start($psi)
        $outT = $p.StandardOutput.ReadToEndAsync()
        $errT = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(30000)) { try { $p.Kill($true) } catch { }; throw 'pses-stdio did not exit' }
        [void]$outT.Wait(2000); [void]$errT.Wait(2000)
        $p.ExitCode | Should -Be 1
        $outT.Result | Should -BeExactly ''       # the single byte that would corrupt the LSP stream
        $errT.Result | Should -Match 'PSES not found'
    }
}

Describe 'Integration: pipe-first honest startup (dispatch 000028)' -Skip:$script:SkipIntegration {
    # Pipe-first closes the no-pipe SILENT MISS: the daemon creates the named pipe BEFORE bringing
    # PSES up, then finishes init cooperatively, so a first edit that races startup gets an HONEST
    # banner over the pipe -- never the old silent connect-fail (client return $null -> exit 0).
    # Two sub-cases, each driven DETERMINISTICALLY via a dummy bundle (no wall-clock race):
    #   (A) PSES present but still INITIALIZING (dummy sleeps; never answers initialize) + a high
    #       -InitTimeoutMs so it stays initializing -> a request gets the TRANSIENT 'incomplete'.
    #   (B) PSES present but init FAILS (dummy exits at once) -> the daemon STAYS UP serving the
    #       PERMANENT 'unavailable', never exit 1 (the bundle-present fail-fast 000024 left silent).
    # Plus warm-start rides FREE: a real bundle reaches 'ready' with the analyzer pre-warmed (the
    # daemon log records it for that PID), and the first real edit is served the clean warm
    # diagnostic with no banner. The dummy-bundle seam mirrors the 000022/000024 daemon-direct
    # pattern (force the CONDITION, assert the served STATUS over the pipe -- not a flaky proxy).
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')

        function Start-RawDaemon {
            param([string]$Sid, [string]$DataRoot, [string[]]$ExtraArgs, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            $daemon = Join-Path $script:P_ScriptsDir 'pses-daemon.ps1'
            $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $daemon,
                '-SessionId', $Sid, '-PsHost', 'pwsh', '-DataRoot', $DataRoot) + @($ExtraArgs)
            Add-ProcessArguments $psi ($argList | Where-Object { $_ })
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync()
            return $p
        }

        function Wait-DaemonAnyState {
            param([string]$DataRoot, [string]$Sid, [string[]]$States, [int]$Tries = 80)
            $sf = Join-Path $DataRoot ('session/' + $Sid + '.json')
            for ($i = 0; $i -lt $Tries; $i++) {
                if (Test-Path $sf) {
                    $o = Get-Content $sf -Raw | ConvertFrom-Json
                    if ($States -contains [string](Get-Prop $o 'state')) { return $o }
                }
                Start-Sleep -Milliseconds 400
            }
            return $null
        }

        function New-DummyBundle {
            param([string]$Root, [string]$Body)
            $s = Join-Path $Root 'PowerShellEditorServices/Start-EditorServices.ps1'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $s) | Out-Null
            Set-Content -LiteralPath $s -Value $Body -Encoding ascii
            return $Root
        }

        $script:P_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        # Deterministic serve-readiness primitives: Wait-DaemonPipeReady (ping, 000050) and the
        # stronger Wait-DaemonRequestReady (a real diagnostics round-trip, 000051).
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        # Shared data root (real PSES + PSSA bootstrapped) for the warm-start happy path.
        $script:P_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data' }
        New-Item -ItemType Directory -Force -Path $script:P_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:P_Data
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:P_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:P_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # (A) dummy that SLEEPS (present, never answers initialize) + high init timeout -> stays initializing.
        $script:P_DataA = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000028-A-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:P_DataA | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:P_DataA -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:P_BundleA = New-DummyBundle -Root (Join-Path $script:P_DataA 'dummy') -Body "Start-Sleep -Seconds 300`n"
        $script:P_SidA = 'pf-init-000028-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:P_ProcA = Start-RawDaemon -Sid $script:P_SidA -DataRoot $script:P_DataA -ExtraArgs @('-InitTimeoutMs', '120000') -ExtraEnv @{ PSES_BUNDLE_PATH = $script:P_BundleA }
        $script:P_InfoA = Wait-DaemonAnyState -DataRoot $script:P_DataA -Sid $script:P_SidA -States @('starting') -Tries 30
        # NOTE: 'starting' (this session-file state) is written before the serve loop first accepts a
        # connection (pses-daemon.ps1), so it is NOT a serve-readiness signal. Serve-readiness is gated
        # INSIDE It (A), immediately before the request whose output is asserted (dispatch 000051) -- see
        # the rationale there. Here we only bring the daemon up; the readiness wait moved to the assertion.

        # (B) dummy that EXITS at once (present, init fails) -> daemon stays up serving unavailable.
        $script:P_DataB = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000028-B-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:P_DataB | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:P_DataB -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:P_BundleB = New-DummyBundle -Root (Join-Path $script:P_DataB 'dummy') -Body "exit 0`n"
        $script:P_SidB = 'pf-fail-000028-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:P_ProcB = Start-RawDaemon -Sid $script:P_SidB -DataRoot $script:P_DataB -ExtraArgs @('-InitTimeoutMs', '8000') -ExtraEnv @{ PSES_BUNDLE_PATH = $script:P_BundleB }
        $script:P_InfoB = Wait-DaemonAnyState -DataRoot $script:P_DataB -Sid $script:P_SidB -States @('unavailable') -Tries 60
        # NOTE: 'unavailable' (this state) is set one loop step before WaitForConnectionAsync, so like
        # 'starting' it is not a serve-readiness signal. Serve-readiness is gated INSIDE It (B),
        # immediately before its request (dispatch 000051).

        # (warm) real bundle on the shared root -> reaches ready, analyzer pre-warmed.
        $script:P_SidW = 'pf-warm-000028-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:P_ProcW = Start-RawDaemon -Sid $script:P_SidW -DataRoot $script:P_Data -ExtraArgs @() -ExtraEnv @{ }
        $script:P_InfoW = Wait-DaemonAnyState -DataRoot $script:P_Data -Sid $script:P_SidW -States @('ready') -Tries 80
    }

    AfterAll {
        # Rescue the ISOLATED roots into the uploaded artifact tree FIRST (dispatch 000159 leg 1a):
        # sub-cases A and B are exactly the shape whose failure 000156 leg 4 could not diagnose.
        [void](Save-IsolatedDataRootLog -DataRoot $script:P_DataA -Tag '000028-A')
        [void](Save-IsolatedDataRootLog -DataRoot $script:P_DataB -Tag '000028-B')
        # dispatch 000295 Q1: reference point for "elapsed since the kill" (started here, before
        # either kill loop below fires) -- passed into Remove-PslsRootWithRetry at teardown so its
        # per-attempt Write-Warning reports real elapsed time, not a re-guess. A/B are killed back
        # to back, sub-millisecond apart, so one shared stopwatch for both is not a measurement gap.
        $script:P_KillSw = [System.Diagnostics.Stopwatch]::StartNew()
        foreach ($info in @($script:P_InfoA, $script:P_InfoB, $script:P_InfoW)) {
            if ($null -ne $info) { foreach ($pidVal in @($info.pid, $info.psesPid)) { if ($pidVal) { Stop-Process -Id ([int]$pidVal) -Force -ErrorAction SilentlyContinue } } }
        }
        foreach ($p in @($script:P_ProcA, $script:P_ProcB, $script:P_ProcW)) { try { if ($null -ne $p -and -not $p.HasExited) { $p.Kill($true) } } catch { } }
        # FIX (dispatch 000295 Q1/Q2/Q3, review-II night 1, 2026-09-13): the two loops above are a
        # fast head-start (harmless no-ops where they cannot reach a pid) but NOT sufficient for (A)
        # on their own. MEASURED: $script:P_InfoA.psesPid is NULL by construction, every time --
        # pses-daemon.ps1 writes the session file's first 'starting' record (Write-SessionFile,
        # scripts/pses-daemon.ps1:1696) BEFORE Start-PsesProcess (line 1699) assigns $script:proc,
        # and Wait-DaemonAnyState (BeforeAll) returns on that FIRST match -- so the snapshot this
        # AfterAll captured was taken before the dummy child process even existed. The direct
        # `Stop-Process -Id $info.psesPid` two loops up is therefore a silent no-op for (A): it
        # never had a real pid to target, leaving $p.Kill($true) (Job-Object tree-kill on the daemon
        # host) as the only mechanism reaching the dummy child -- and direct process inspection
        # (Get-CimInstance Win32_Process, ~35 combined local iterations under pwsh 7 and Windows
        # PowerShell 5.1, ~20-25% reproduction under concurrent load, the same order as CI's 1-in-5)
        # caught it failing to do so: parent daemon pid confirmed GONE, dummy child pid confirmed
        # STILL RUNNING its `Start-Sleep -Seconds 300`, undisturbed, for the remainder of that sleep.
        #
        # CONFIRMED the daemon DOES rewrite the session file with a populated psesPid (traced, not
        # assumed): its heartbeat (`$lastHeartbeat = [DateTime]::MinValue`, scripts/pses-daemon.ps1
        # ~1713) fires on the very first serve-loop iteration -- essentially immediately after
        # Start-PsesProcess returns -- and every 10s after, rewriting psesPid every time regardless
        # of state. By this AfterAll's time (seconds to tens of seconds after BeforeAll started the
        # daemon), a fresh read is for all practical purposes guaranteed current. Stop-IntegrationDaemon
        # already implements exactly this fresh-read-then-verified-kill idiom (dispatch 000078; used
        # by every OTHER daemon block in this file) -- this block is the one that did not call it.
        # Route (A) and (B) through it now: it re-reads the session file AT THIS MOMENT (not the
        # BeforeAll-time snapshot), verifies each pid is genuinely ours (Test-IsOurIntegrationDaemon /
        # Test-IsOurIntegrationPses), and Stop-Process's it directly -- a single verified-pid signal,
        # not a Job-Object tree-walk, so it does not depend on tree-walk nesting working at all.
        $script:P_KilledA = @(Stop-IntegrationDaemon -SessionId $script:P_SidA -DataRoot $script:P_DataA)
        $script:P_KilledB = @(Stop-IntegrationDaemon -SessionId $script:P_SidB -DataRoot $script:P_DataB)
        # WAIT-UNTIL-DEAD before removing the roots (dispatch 000295): Stop-Process -Force and
        # Process.Kill() both return once termination is REQUESTED, not once Windows has released
        # the process's open handles on its own -DataRoot. Waits on the UNION of the stale BeforeAll
        # snapshot's pids (harmless when null/already-dead) and the freshly-verified pids
        # Stop-IntegrationDaemon actually signaled above -- covering (A)'s dummy child, which the
        # stale snapshot alone could never name. Bounded at 5s per pid; a pid still alive after that
        # falls through to the unchanged best-effort Remove-Item below.
        $waitPids = @($script:P_InfoA.pid, $script:P_InfoA.psesPid, $script:P_InfoB.pid, $script:P_InfoB.psesPid) + $script:P_KilledA + $script:P_KilledB
        foreach ($pidVal in ($waitPids | Select-Object -Unique)) {
            if (-not $pidVal) { continue }
            for ($i = 0; $i -lt 100 -and $null -ne (Get-Process -Id ([int]$pidVal) -ErrorAction SilentlyContinue); $i++) {
                Start-Sleep -Milliseconds 50
            }
        }
        foreach ($p in @($script:P_ProcA, $script:P_ProcB)) {
            if ($null -ne $p) { try { [void]$p.WaitForExit(5000) } catch { } }
        }
        # dispatch 000295 Q1 -- kept permanently as a correctness proof, not just for this session's
        # investigation: names WHICH pid, if any, is still alive right after the wait-until-dead loop
        # above gives up on it. Before the fix above this fired for (A) every time it lost the race;
        # after it, this should be silent -- a future recurrence (a NEW gap, not the one fixed here)
        # self-explains in the CI log instead of needing this investigation repeated from scratch.
        foreach ($tag in 'A', 'B') {
            $info = if ($tag -eq 'A') { $script:P_InfoA } else { $script:P_InfoB }
            if ($null -eq $info) { continue }
            foreach ($which in 'pid', 'psesPid') {
                $pidVal = $info.$which
                if (-not $pidVal) { continue }
                $stillAlive = $null -ne (Get-Process -Id ([int]$pidVal) -ErrorAction SilentlyContinue)
                if ($stillAlive) {
                    Write-Warning "[dispatch-000295-Q1-probe] psls-000028-$tag $which=$pidVal STILL ALIVE after wait-until-dead + WaitForExit, $($script:P_KillSw.ElapsedMilliseconds)ms since kill"
                }
            }
        }
        # the warm session file lives in the SHARED root; clean only OUR session file there.
        $sfW = Join-Path $script:P_Data ('session/' + $script:P_SidW + '.json')
        if (Test-Path -LiteralPath $sfW) { Remove-Item -LiteralPath $sfW -Force -ErrorAction SilentlyContinue }
        # RETRY, not one-shot (dispatch 000295) -- see Remove-PslsRootWithRetry's own header for why.
        # -MeasureTag/-SinceKill (dispatch 000295 Q1): (A) is the heaviest kill in the suite (force-killed
        # mid-300s-sleep) and the one CI caught surviving; (B) rides the same instrumentation for free
        # since it is killed and reaped through the identical path, just a lighter process. STILL AT THE
        # DEFAULT 5x300ms, deliberately -- the fix above (Stop-IntegrationDaemon, fresh-read) now reaches
        # (A)'s dummy child reliably, so this window is back to guarding only the narrower, genuine
        # handle-release race it was originally sized for, not standing in for a kill that never landed.
        # Widening it further was never the right tool (see Remove-PslsRootWithRetry's own header) and
        # still is not, now that the actual defect is fixed rather than compensated for.
        if ($script:P_DataA) { Remove-PslsRootWithRetry -Path $script:P_DataA -MeasureTag 'psls-000028-A' -SinceKill $script:P_KillSw }
        if ($script:P_DataB) { Remove-PslsRootWithRetry -Path $script:P_DataB -MeasureTag 'psls-000028-B' -SinceKill $script:P_KillSw }
    }

    It '(A) a request while PSES is still INITIALIZING surfaces the TRANSIENT incomplete, never silence' {
        $script:P_InfoA | Should -Not -BeNullOrEmpty          # came up 'starting' (pipe open before PSES ready)
        [string](Get-Prop $script:P_InfoA 'state') | Should -Be 'starting'
        $fix = Join-Path $script:P_DataA 'init-fixture.ps1'
        "function Get-Init { 1 }" | Set-Content -LiteralPath $fix -Encoding ascii   # clean parse -> reaches the daemon
        # Serve-readiness gate (dispatch 000051), placed HERE -- immediately before the request whose
        # output is asserted, NOT in BeforeAll. 000050 waited on a 'ping' in BeforeAll; that narrowed but
        # did not close the windows-pwsh flake (red 1-in-8 post-merge): a ping is a lighter, earlier proxy,
        # AND a BeforeAll-time proof goes stale once the warm daemon is brought up and the It later runs
        # under that load. Wait until a REAL 'diagnostics' round-trip (the SAME action this It fires) has
        # COMPLETED right now, so the daemon is demonstrably servicing diagnostics at the instant the It
        # requests -- the client's first request then never $null's into the 000030 relaunch+retry path,
        # whose accumulated wall-time can overrun Invoke-PluginHook's CapMs and return '' (the residual
        # flake). A timeout here = a daemon that never serviced a real request = a real failure, surfaced
        # loudly (never a silent skip).
        if (-not (Wait-DaemonRequestReady -SessionId $script:P_SidA -DataRoot $script:P_DataA)) { throw 'dispatch 000028 sub-case A: daemon never serviced a real diagnostics round-trip within the readiness bound' }
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:P_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:P_SidA; tool_input = @{ file_path = $fix }; cwd = $script:P_DataA } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:P_DataA -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        $out | Should -Not -BeNullOrEmpty                     # NOT the old silent connect-fail
        $out | Should -Match 'analysis did not complete'      # the TRANSIENT incomplete banner
        $out | Should -Not -Match 'whole session'             # NOT the permanent unavailable (sub-case A != B)
    }

    It '(B) a bundle-present init FAILURE stays up serving PERMANENT unavailable -- never exit 1, never silence' {
        $script:P_InfoB | Should -Not -BeNullOrEmpty
        [string](Get-Prop $script:P_InfoB 'state') | Should -Be 'unavailable'
        (Get-Process -Id ([int]$script:P_InfoB.pid) -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty   # daemon did NOT exit 1
        $fix = Join-Path $script:P_DataB 'fail-fixture.ps1'
        "function Get-Fail { 1 }" | Set-Content -LiteralPath $fix -Encoding ascii
        # Serve-readiness gate (dispatch 000051), at It-time -- same rationale as sub-case A. The parked
        # 'unavailable' daemon answers a real 'diagnostics' round-trip (action='diagnostics', status
        # 'unavailable') from its state-agnostic serve gate, which returns before any didOpen, so the
        # probe is side-effect-free; once it answers one, the It's request is serviced identically (never
        # $null -> never the relaunch+retry overrun).
        if (-not (Wait-DaemonRequestReady -SessionId $script:P_SidB -DataRoot $script:P_DataB)) { throw 'dispatch 000028 sub-case B: daemon never serviced a real diagnostics round-trip within the readiness bound' }
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:P_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:P_SidB; tool_input = @{ file_path = $fix }; cwd = $script:P_DataB } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:P_DataB -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        $out | Should -Not -BeNullOrEmpty                      # NOT silence (the sub-case B silent miss, closed)
        $out | Should -Match 'could not start'                 # generalized unavailable wording
        $out | Should -Match 'whole session'                   # lands PERMANENCE (distinct from transient incomplete)
        $out | Should -Not -Match 'analysis did not complete'  # NOT routed through the transient incomplete
    }

    It 'warm-start rides FREE: the daemon reaches ready pre-warmed and the first real edit is served clean+warm' {
        $script:P_InfoW | Should -Not -BeNullOrEmpty
        [string](Get-Prop $script:P_InfoW 'state') | Should -Be 'ready'
        # Proof the analyzer was pre-warmed for THIS daemon (its PID). BOUNDED POLL for a DEFINITE
        # event, not an instant assert: 'ready' is written to the session file BEFORE Invoke-WarmStart
        # logs its line (the warm pass runs just after ready, up to ~MaxWaitMs for its analyzer pump),
        # so a plain scrape races a slow runner (the 000026 flaky-proxy lesson -- macOS caught exactly
        # this). Wait for the line; do not assume it is already there. A genuine warm-start failure
        # would still fail here (the line never appears -> the poll times out).
        $dlog = Join-Path $script:P_Data 'logs/pses-daemon.log'
        $warmPat = '\[' + [int]$script:P_InfoW.pid + '\].*warm-start: analyzer pre-warmed'
        $warmCount = 0
        for ($i = 0; $i -lt 60; $i++) {
            $warmCount = @(Select-String -Path $dlog -Pattern $warmPat -ErrorAction SilentlyContinue).Count
            if ($warmCount -gt 0) { break }
            Start-Sleep -Milliseconds 500
        }
        $warmCount | Should -BeGreaterThan 0
        # Behavioral complement: the first real edit is served the clean WARM diagnostic, no banner.
        $fix = Join-Path $script:P_Data 'warm-fixture.ps1'
        "function Frobnicate-Warm {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii   # PSUseApprovedVerbs
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:P_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $script:P_SidW; tool_input = @{ file_path = $fix }; cwd = $script:P_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:P_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' }
        $out | Should -Match 'PSUseApprovedVerbs'             # real settled analyzer result
        $out | Should -Not -Match 'did not complete'          # not cold/incomplete -- served warm
        $out | Should -Not -Match 'whole session'             # not unavailable
        $out | Should -Not -Match 'was not reachable'         # the never-silent backstop does NOT fire on a healthy pass (clean-pass boundary)
    }

    It 'never-silent backstop: an unreachable daemon that cannot be auto-recovered surfaces an honest banner, not silence (000028 backstop, 000030 fallback)' {
        # The fullest expression of the never-silent thesis: even when there is NO pipe at all -- the
        # brief daemon-launch sliver, or a session whose daemon idle-TTL'd / died -- a clean edit must
        # not read as "analyzed, clean." Since 000030 an unreachable daemon is first AUTO-RELAUNCHED;
        # the backstop banner is the FALLBACK for when recovery cannot help. Force that fallback
        # deterministically by pre-writing a FRESH relaunch cooldown stamp (a relaunch already fired
        # within the window), so the client SUPPRESSES the relaunch and falls straight to its honest
        # banner -- no real launch, no timing race. Gated on $null, which a healthy pass never is (the
        # warm-start It above proves the backstop stays silent on a real result).
        $noDaemonSid = 'pf-nodaemon-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $sessDir = Join-Path $script:P_Data 'session'
        New-Item -ItemType Directory -Force -Path $sessDir | Out-Null
        Set-Content -LiteralPath (Join-Path $sessDir ($noDaemonSid + '.relaunch')) -Value 'pre-existing' -Encoding ascii -Force
        $fix = Join-Path $script:P_Data 'nodaemon-fixture.ps1'
        "function Get-NoDaemon { 1 }" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath (Join-Path $script:P_ScriptsDir 'lsp-client.ps1') `
            -StdinJson (@{ session_id = $noDaemonSid; tool_input = @{ file_path = $fix }; cwd = $script:P_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:P_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '6000' }
        $out | Should -Not -BeNullOrEmpty                  # NOT silence -- the backstop fired
        $out | Should -Match 'was not reachable'           # the client-side unreachable banner (030 wording keeps this)
        $out | Should -Match 'this edit was NOT checked'
    }
}

Describe 'Integration: auto-relaunch the idle-stopped daemon (dispatch 000030)' -Skip:$script:SkipIntegration {
    # 000030 turns the RECOVERABLE subset of the 000028 no-daemon state into SILENT RECOVERY: an edit
    # that finds the daemon unreachable ($null = no pipe = a clean idle-stop / crash / pre-pipe sliver)
    # silently relaunches it via the SAME pipe-first launch session-start uses, then reconnects. The
    # gate is the $null-vs-status='unavailable' split, already structural at the pipe: a PERMANENT init
    # failure stays UP serving 'unavailable' (reachable, never $null), so it is never relaunched. All
    # cases are forced DETERMINISTICALLY (kill+remove for a clean stop; a pre-written stamp for the
    # cooldown; a bundle-less root for a relaunch that cannot initialize; a dummy-exit bundle for the
    # permanent reachable case) -- NO wall-clock gate (the 000026 flaky-proxy lesson).
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')

        function Start-RawDaemon {
            param([string]$Sid, [string]$DataRoot, [string[]]$ExtraArgs, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            $daemon = Join-Path $script:RL_ScriptsDir 'pses-daemon.ps1'
            $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $daemon,
                '-SessionId', $Sid, '-PsHost', 'pwsh', '-DataRoot', $DataRoot) + @($ExtraArgs)
            Add-ProcessArguments $psi ($argList | Where-Object { $_ })
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync()
            return $p
        }

        function Wait-DaemonAnyState {
            param([string]$DataRoot, [string]$Sid, [string[]]$States, [int]$Tries = 80)
            $sf = Join-Path $DataRoot ('session/' + $Sid + '.json')
            for ($i = 0; $i -lt $Tries; $i++) {
                if (Test-Path $sf) {
                    $o = Get-Content $sf -Raw | ConvertFrom-Json
                    if ($States -contains [string](Get-Prop $o 'state')) { return $o }
                }
                Start-Sleep -Milliseconds 400
            }
            return $null
        }

        function Get-SessionInfo {
            param([string]$DataRoot, [string]$Sid)
            $sf = Join-Path $DataRoot ('session/' + $Sid + '.json')
            if (Test-Path $sf) { try { return (Get-Content $sf -Raw | ConvertFrom-Json) } catch { return $null } }
            return $null
        }

        function Stop-DaemonBySession {
            param([string]$DataRoot, [string]$Sid)
            $o = Get-SessionInfo -DataRoot $DataRoot -Sid $Sid
            if ($null -ne $o) {
                foreach ($pidVal in @((Get-Prop $o 'pid'), (Get-Prop $o 'psesPid'))) {
                    if ($pidVal) { Stop-Process -Id ([int]$pidVal) -Force -ErrorAction SilentlyContinue }
                }
            }
        }

        function New-DummyBundle {
            param([string]$Root, [string]$Body)
            $s = Join-Path $Root 'PowerShellEditorServices/Start-EditorServices.ps1'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $s) | Out-Null
            Set-Content -LiteralPath $s -Value $Body -Encoding ascii
            return $Root
        }

        $script:RL_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:RL_Client = Join-Path $script:RL_ScriptsDir 'lsp-client.ps1'
        # Deterministic serve-readiness primitives: Wait-DaemonPipeReady (ping, 000050) and the
        # stronger Wait-DaemonRequestReady (a real diagnostics round-trip, 000051).
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        $script:RL_Sids = @{}                                          # sid -> dataRoot (reaped in AfterAll)
        $script:RL_Procs = New-Object System.Collections.Generic.List[object]

        # Real bundle on the shared root (idempotent bootstrap) for the recovery + cooldown tests.
        $script:RL_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data' }
        New-Item -ItemType Directory -Force -Path $script:RL_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:RL_Data
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RL_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RL_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null
        $script:RL_RealBundle = Join-Path $script:RL_Data 'PowerShellEditorServices'

        # Bundle-less root for the "relaunch cannot initialize" test (no PowerShellEditorServices).
        $script:RL_NoBundle = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000030-nobundle-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:RL_NoBundle | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:RL_NoBundle -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:RL_MissingBundle = Join-Path $script:RL_NoBundle 'no-such-bundle'

        # Dummy-exit bundle for the permanent sub-case B test (present, init fails -> unavailable).
        $script:RL_DummyRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000030-dummy-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:RL_DummyRoot | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:RL_DummyRoot -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:RL_DummyBundle = New-DummyBundle -Root (Join-Path $script:RL_DummyRoot 'dummy') -Body "exit 0`n"
    }

    AfterAll {
        # Rescue the ISOLATED roots into the uploaded artifact tree FIRST (dispatch 000159 leg 1a).
        # It goes ahead of the session-file cleanup below, which discards session/<sid>.json from
        # these roots. The relaunch path these cover is the one the FALSIFIED standing explanation
        # of the flake blamed, so their logs are of direct diagnostic interest.
        [void](Save-IsolatedDataRootLog -DataRoot $script:RL_NoBundle -Tag '000030-nobundle')
        [void](Save-IsolatedDataRootLog -DataRoot $script:RL_DummyRoot -Tag '000030-dummy')
        foreach ($entry in $script:RL_Sids.GetEnumerator()) {
            Stop-DaemonBySession -DataRoot $entry.Value -Sid $entry.Key
            foreach ($suffix in @('.json', '.relaunch')) {
                $f = Join-Path $entry.Value ('session/' + $entry.Key + $suffix)
                if (Test-Path $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
            }
        }
        foreach ($p in $script:RL_Procs) { try { if ($null -ne $p -and -not $p.HasExited) { $p.Kill($true) } } catch { } }
        # RETRY, not one-shot (dispatch 000295) -- see Remove-PslsRootWithRetry's own header for why.
        foreach ($d in @($script:RL_NoBundle, $script:RL_DummyRoot)) { if ($d) { Remove-PslsRootWithRetry -Path $d } }
    }

    It '(recovery) a cleanly idle-stopped daemon is SILENTLY relaunched and recovers; a subsequent edit gets real analysis (the headline)' {
        $sid = 'rl-recover-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:RL_Sids[$sid] = $script:RL_Data
        # Bring up a real daemon to ready, then simulate a CLEAN idle-stop. The idle path's finally
        # disposes the pipe + removes the session file, so the observable trace is exactly "no pipe,
        # no session file." Reproduce that end state deterministically (kill the daemon + its PSES,
        # remove the session file + any stamp); the client cannot tell HOW the daemon went away, only
        # that it is gone -- faithful to a real clean idle-stop, without a timing race.
        $bundleEnv = @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000'; PSES_BUNDLE_PATH = $script:RL_RealBundle }
        $script:RL_Procs.Add((Start-RawDaemon -Sid $sid -DataRoot $script:RL_Data -ExtraArgs @() -ExtraEnv @{ PSES_BUNDLE_PATH = $script:RL_RealBundle }))
        $info = Wait-DaemonAnyState -DataRoot $script:RL_Data -Sid $sid -States @('ready') -Tries 80
        $info | Should -Not -BeNullOrEmpty
        $oldPid = [int]$info.pid
        Stop-DaemonBySession -DataRoot $script:RL_Data -Sid $sid
        for ($i = 0; $i -lt 50 -and (Get-Process -Id $oldPid -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 100 }
        foreach ($suffix in @('.json', '.relaunch')) {
            $f = Join-Path $script:RL_Data ('session/' + $sid + $suffix)
            if (Test-Path $f) { Remove-Item -LiteralPath $f -Force }
        }

        # Drive an edit on a file with a KNOWN finding (unapproved verb). A recovered+ready daemon
        # returns the finding; a still-initializing relaunched daemon returns the transient 'incomplete'
        # or the "is being restarted" backstop. Either way NON-EMPTY and NOT a permanent-failure banner.
        $fix = Join-Path $script:RL_Data 'rl-recover-fixture.ps1'
        "function Frobnicate-Recover {`n    Get-Process`n}" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath $script:RL_Client `
            -StdinJson (@{ session_id = $sid; tool_input = @{ file_path = $fix }; cwd = $script:RL_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:RL_Data -ExtraEnv $bundleEnv

        $out | Should -Not -BeNullOrEmpty                                  # NOT silence
        $out | Should -Not -Match 'could not be restarted automatically'   # it WAS restarted
        $out | Should -Not -Match 'whole session'                         # not the permanent unavailable
        # The relaunch happened: a NEW daemon (different pid) is up, and the cooldown stamp was written.
        $stamp = Join-Path $script:RL_Data ('session/' + $sid + '.relaunch')
        $newInfo = Wait-DaemonAnyState -DataRoot $script:RL_Data -Sid $sid -States @('starting', 'ready') -Tries 80
        $newInfo | Should -Not -BeNullOrEmpty
        ([int]$newInfo.pid) | Should -Not -Be $oldPid
        (Test-Path $stamp) | Should -BeTrue

        # The acceptance headline: a SUBSEQUENT edit, once the relaunched daemon is ready, gets REAL
        # analysis (the daemon fully returned) -- not a banner.
        $ready = Wait-DaemonAnyState -DataRoot $script:RL_Data -Sid $sid -States @('ready') -Tries 80
        $ready | Should -Not -BeNullOrEmpty
        $out2 = Invoke-PluginHook -ScriptPath $script:RL_Client `
            -StdinJson (@{ session_id = $sid; tool_input = @{ file_path = $fix }; cwd = $script:RL_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:RL_Data -ExtraEnv $bundleEnv
        $out2 | Should -Match 'PSUseApprovedVerbs'                         # real settled analysis after recovery
        $out2 | Should -Not -Match 'was not reachable'
        $out2 | Should -Not -Match 'is being restarted'
    }

    It '(bound) a relaunch that CANNOT initialize surfaces the honest banner, writes the stamp, and launches at most once (no spin)' {
        $sid = 'rl-bound-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:RL_Sids[$sid] = $script:RL_NoBundle
        $stamp = Join-Path $script:RL_NoBundle ('session/' + $sid + '.relaunch')
        # No daemon, no stamp, a BUNDLE-LESS data root + a missing PSES_BUNDLE_PATH -> the relaunched
        # daemon cannot bring PSES up. Pipe-first, it does NOT exit: it PARKS alive serving the
        # permanent 'unavailable', so the client reconnects and renders the honest unavailable banner.
        $fix = Join-Path $script:RL_NoBundle 'rl-bound-fixture.ps1'
        "function Get-Bound { 1 }" | Set-Content -LiteralPath $fix -Encoding ascii
        $env1 = @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000'; PSES_BUNDLE_PATH = $script:RL_MissingBundle }
        $out1 = Invoke-PluginHook -ScriptPath $script:RL_Client `
            -StdinJson (@{ session_id = $sid; tool_input = @{ file_path = $fix }; cwd = $script:RL_NoBundle } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:RL_NoBundle -ExtraEnv $env1

        $out1 | Should -Not -BeNullOrEmpty                 # NEVER silence
        $out1 | Should -Match 'could not start'            # the honest unavailable banner (relaunched daemon parked)
        $out1 | Should -Match 'whole session'              # permanence
        (Test-Path $stamp) | Should -BeTrue                # the cooldown stamp was written -- the bound is armed
        $info1 = Wait-DaemonAnyState -DataRoot $script:RL_NoBundle -Sid $sid -States @('unavailable') -Tries 60
        $info1 | Should -Not -BeNullOrEmpty                # exactly one daemon came up (parked unavailable)
        $firstPid = [int]$info1.pid

        # A SECOND edit must NOT spin: the parked daemon is reachable (serves 'unavailable', not $null),
        # so the client connects to it -- no new launch. Same pid => at most one launch, did not loop.
        $out2 = Invoke-PluginHook -ScriptPath $script:RL_Client `
            -StdinJson (@{ session_id = $sid; tool_input = @{ file_path = $fix }; cwd = $script:RL_NoBundle } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:RL_NoBundle -ExtraEnv $env1
        $out2 | Should -Match 'could not start'            # still honest, still not silence
        $info2 = Get-SessionInfo -DataRoot $script:RL_NoBundle -Sid $sid
        $info2 | Should -Not -BeNullOrEmpty
        ([int]$info2.pid) | Should -Be $firstPid           # the SAME daemon -- no re-launch, no spin
    }

    It '(bound) a fresh cooldown stamp SUPPRESSES a second relaunch -> honest could-not-restart banner, launches nothing' {
        $sid = 'rl-cooldown-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:RL_Sids[$sid] = $script:RL_Data
        # No daemon for this sid (guaranteed $null) on a REAL-bundle root (so a relaunch WOULD succeed if
        # attempted). Pre-write a FRESH stamp = "a relaunch already fired within the cooldown." The client
        # must SUPPRESS the relaunch and emit its own honest backstop banner -- and launch nothing.
        $sessDir = Join-Path $script:RL_Data 'session'
        New-Item -ItemType Directory -Force -Path $sessDir | Out-Null
        $stamp = Join-Path $sessDir ($sid + '.relaunch')
        Set-Content -LiteralPath $stamp -Value 'pre-existing' -Encoding ascii -Force
        $sf = Join-Path $sessDir ($sid + '.json')
        if (Test-Path $sf) { Remove-Item -LiteralPath $sf -Force }

        $fix = Join-Path $script:RL_Data 'rl-cooldown-fixture.ps1'
        "function Get-Cooldown { 1 }" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath $script:RL_Client `
            -StdinJson (@{ session_id = $sid; tool_input = @{ file_path = $fix }; cwd = $script:RL_Data } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:RL_Data -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '6000' }

        $out | Should -Not -BeNullOrEmpty                          # NEVER silence
        $out | Should -Match 'could not be restarted automatically' # the client's honest suppressed-relaunch banner
        # No daemon was launched: the session file must NOT appear within a bounded poll.
        (Wait-DaemonAnyState -DataRoot $script:RL_Data -Sid $sid -States @('starting', 'ready', 'unavailable') -Tries 12) | Should -BeNullOrEmpty
    }

    It '(permanent) a reachable daemon serving unavailable (sub-case B) is NEVER relaunched (pid unchanged, no stamp)' {
        $sid = 'rl-perm-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:RL_Sids[$sid] = $script:RL_DummyRoot
        # A bundle-present-but-init-fails daemon (000028 sub-case B) parks alive serving 'unavailable'.
        # It is REACHABLE (status='unavailable', not $null), so the client connects -- the relaunch
        # logic is never entered. Prove relaunch did NOT fire: pid unchanged AND no stamp written.
        $script:RL_Procs.Add((Start-RawDaemon -Sid $sid -DataRoot $script:RL_DummyRoot -ExtraArgs @('-InitTimeoutMs', '8000') -ExtraEnv @{ PSES_BUNDLE_PATH = $script:RL_DummyBundle }))
        $info = Wait-DaemonAnyState -DataRoot $script:RL_DummyRoot -Sid $sid -States @('unavailable') -Tries 60
        $info | Should -Not -BeNullOrEmpty
        $permPid = [int]$info.pid
        # Same serve-readiness gate as 000028 sub-case B (dispatch 000051): prove the parked daemon
        # SERVICES a real diagnostics round-trip before the edit. This sibling is the most exposed to
        # the residual window -- a first request that raced serve-loop entry could $null -> trip the
        # client's relaunch (writing a stamp / spawning a daemon), which would FALSELY fail the
        # "no stamp / pid unchanged" assertions below. The readiness probe talks to the pipe directly
        # (never via lsp-client.ps1), so it never writes a stamp or spawns a daemon of its own.
        if (-not (Wait-DaemonRequestReady -SessionId $sid -DataRoot $script:RL_DummyRoot)) { throw 'dispatch 000030 permanent: dummy-exit daemon never serviced a real diagnostics round-trip within the readiness bound' }
        $stamp = Join-Path $script:RL_DummyRoot ('session/' + $sid + '.relaunch')
        if (Test-Path $stamp) { Remove-Item -LiteralPath $stamp -Force }   # clean slate

        $fix = Join-Path $script:RL_DummyRoot 'rl-perm-fixture.ps1'
        "function Get-Perm { 1 }" | Set-Content -LiteralPath $fix -Encoding ascii
        $out = Invoke-PluginHook -ScriptPath $script:RL_Client `
            -StdinJson (@{ session_id = $sid; tool_input = @{ file_path = $fix }; cwd = $script:RL_DummyRoot } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 25000 -DataRoot $script:RL_DummyRoot -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000'; PSES_BUNDLE_PATH = $script:RL_DummyBundle }

        $out | Should -Match 'could not start'                            # the daemon's own 'unavailable' banner
        $out | Should -Not -Match 'could not be restarted automatically'  # the client relaunch path was NOT taken
        $after = Get-SessionInfo -DataRoot $script:RL_DummyRoot -Sid $sid
        ([int]$after.pid) | Should -Be $permPid                           # SAME daemon -- relaunch did NOT fire
        (Test-Path $stamp) | Should -BeFalse                             # no relaunch attempted -> no stamp
    }
}

Describe 'Third-party MIT notices are preserved in the installed bundle (dispatch 000029)' -Skip:$script:SkipIntegration {
    # License-correctness: the plugin DOWNLOADS PSES + PSScriptAnalyzer (MIT, Microsoft) at install. MIT
    # requires the notice 'in all copies', so the installed bundle must retain each dep's LICENSE /
    # notice. The 000029 ensure-pses fix preserves the PSES release-root LICENSE + NOTICE.txt (the
    # module-only move had dropped them -- a real pre-existing MIT violation the extraction check
    # surfaced); ensure-pssa already preserves the PSSA module LICENSE + ThirdPartyNotices. This
    # asserts BOTH survive extraction into the bundle (not merely attributed by-reference).
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        $script:N_Scripts = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:N_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data' }
        New-Item -ItemType Directory -Force -Path $script:N_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:N_Data
        # Self-heal: if a PRE-FIX PSES bundle (no LICENSE) is present, force a fresh bootstrap so this
        # test exercises the CURRENT ensure-pses, not a stale bundle. A fresh CI runner has no bundle,
        # so this is a no-op there (ensure-pses bootstraps fresh, with the fix).
        $script:N_PsesBundle = Join-Path $script:N_Data 'PowerShellEditorServices'
        if ((Test-Path $script:N_PsesBundle) -and -not (Test-Path (Join-Path $script:N_PsesBundle 'LICENSE'))) {
            Remove-Item $script:N_PsesBundle -Recurse -Force -ErrorAction SilentlyContinue
            Get-ChildItem -Path $script:N_Data -Filter 'pses-*.ok' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        }
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:N_Scripts 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:N_Scripts 'ensure-pssa.ps1') 2>&1 | Out-Null
        # Resolve the vendored PSScriptAnalyzer module dir DETERMINISTICALLY. The prior
        # one-shot 'Get-ChildItem -Recurse -Filter ... -ErrorAction SilentlyContinue |
        # Select -First 1' could return empty on a transient enumeration miss even when the
        # module WAS present and importable (SilentlyContinue swallowed the error), turning
        # a vendored run into a cryptic null -- the v1.11.0 ubuntu-pwsh coin-flip, where
        # every other PSSA-dependent test in the SAME run passed. Resolve with a bounded
        # retry to absorb that transient, and capture the 'vendoring succeeded' signal:
        # ensure-pssa drops a '.pssa-<version>.ok' marker in modules/ ONLY after a
        # verified-importable install, so the It can tell a legitimately-unvendored
        # environment (honest skip) from a vendored-but-unresolvable one (fail loud) --
        # never a silent null.
        $script:N_Modules = Join-Path $script:N_Data 'modules'
        $script:N_PssaVendored = [bool](Get-ChildItem -LiteralPath $script:N_Modules -Filter '.pssa-*.ok' -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
        $script:N_PssaDir = $null
        for ($nTry = 0; ($nTry -lt 10) -and ($null -eq $script:N_PssaDir); $nTry++) {
            if (Test-Path -LiteralPath $script:N_Modules) {
                $psd = Get-ChildItem -LiteralPath $script:N_Modules -Recurse -Filter 'PSScriptAnalyzer.psd1' -File -ErrorAction SilentlyContinue |
                    Sort-Object { $_.FullName.Length } | Select-Object -First 1
                if ($psd) { $script:N_PssaDir = $psd.Directory.FullName }
            }
            if ($null -eq $script:N_PssaDir) { Start-Sleep -Milliseconds 200 }
        }
    }
    It 'PSES bundle retains its MIT LICENSE + NOTICE (the 000029 ensure-pses preservation fix)' {
        $licPath = Join-Path $script:N_PsesBundle 'LICENSE'
        (Test-Path $licPath) | Should -BeTrue
        (Test-Path (Join-Path $script:N_PsesBundle 'NOTICE.txt')) | Should -BeTrue
        (Get-Content -LiteralPath $licPath -Raw) | Should -Match 'Permission is hereby granted'   # MIT permission grant
        (Get-Content -LiteralPath $licPath -Raw) | Should -Match 'Microsoft'
        # the module still resolves alongside the notices -- zero runtime change
        (Test-Path (Join-Path $script:N_PsesBundle 'PowerShellEditorServices/Start-EditorServices.ps1')) | Should -BeTrue
    }
    It 'PSScriptAnalyzer module retains its MIT LICENSE + ThirdPartyNotices' {
        if ($null -eq $script:N_PssaDir) {
            # The module dir did not resolve. Tell apart the two honest meanings -- never a
            # silent/cryptic null:
            #   marker ABSENT  => PSScriptAnalyzer is genuinely not vendored in this
            #     environment (e.g. no network to PSGallery); there is no installed bundle
            #     to check notices on, so SKIP with a clear reason. This hides nothing -- a
            #     real vendoring failure is surfaced loudly by the other PSSA-dependent
            #     integration tests above and the doctor's vendored+importable check.
            #   marker PRESENT => ensure-pssa reported a verified-importable install but the
            #     manifest is unresolvable: a real vendoring/layout regression. FAIL LOUD.
            if (-not $script:N_PssaVendored) {
                Set-ItResult -Skipped -Because "PSScriptAnalyzer is not vendored under $script:N_Modules (no .pssa-*.ok marker); no installed bundle to check MIT notices on."
                return
            }
            throw "PSScriptAnalyzer reports vendored (a .pssa-*.ok marker exists under $script:N_Modules) but PSScriptAnalyzer.psd1 is unresolvable -- a vendoring/layout regression, not a transient enumeration miss."
        }
        (Test-Path (Join-Path $script:N_PssaDir 'LICENSE')) | Should -BeTrue
        (Test-Path (Join-Path $script:N_PssaDir 'ThirdPartyNotices.txt')) | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $script:N_PssaDir 'LICENSE') -Raw) | Should -Match 'Permission is hereby granted'
    }
}

Describe 'Integration: dogfood diagnostic capture (dispatch 000039)' -Skip:$script:SkipIntegration {
    # The invisible-side-channel + never-silent guarantees, end to end through the REAL hook
    # entry (scripts/lsp-client.ps1). Uses the PARSER pre-pass path -- a deliberately broken
    # .ps1 plus a NO-DAEMON session id -- so it needs NO PSES/PSScriptAnalyzer bootstrap and NO
    # warm daemon: it exercises the capture tap and the surface byte-for-byte regardless of
    # network. The dogfood log is redirected to a throwaway temp file via the
    # POWERSHELL_LSP_DOGFOOD_LOG override so the real (gitignored) dogfood/ tree is never touched.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # New-PluginHookOutcome + Save-IsolatedDataRootLog (000159 leg 1a)
        $script:DfScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:DfData = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-df-itg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:DfData | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:DfData -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'

        function Invoke-DfHook {
            param([string]$StdinJson, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:DfScriptsDir 'lsp-client.ps1'))
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $script:DfData
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $stdoutTask = $p.StandardOutput.ReadToEndAsync()
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($StdinJson)   # no BOM
            $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $p.StandardInput.BaseStream.Flush()
            $p.StandardInput.Close()
            $script:DfHookExit = $null
            # Diagnosability only (dispatch 000159 leg 1a): times stdin-close -> exit/kill so an
            # empty return can be told apart from a cap overrun. Return values are unchanged.
            # This block's cap is a literal 9000 rather than a $CapMs parameter, so it is passed
            # through explicitly -- the collapse is the same class as Invoke-PluginHook's.
            $swHook = [System.Diagnostics.Stopwatch]::StartNew()
            if (-not $p.WaitForExit(9000)) {
                try { $p.Kill($true) } catch { }
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs 9000 -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ScriptPath 'lsp-client.ps1' -DataRoot $script:DfData
                return ''
            }
            $script:DfHookExit = $p.ExitCode
            # THE CHILD HAS ALREADY EXITED -- this is a DRAIN of bytes already in the pipe, not a
            # wait on work, so bounding it by a constant unrelated to the caller's cap is what
            # loses them. 1500ms was that constant. On a loaded runner the drain of an exited
            # process can miss it, `stdout-read-timeout` fires, and Invoke-PluginHook returns ''
            # for output the plugin DID produce -- indistinguishable at the assertion from the
            # silent connect-fail these tests exist to catch. MEASURED, dispatch 000283: CI run
            # 34076840651 windows-pwsh, `stdout-read-timeout ... [elapsedMs=2628 capMs=25000
            # exit=0 script=lsp-client.ps1]`, with that session's own client log recording
            # `emitted 0 diagnostic(s) [status=incomplete]` 1.6s BEFORE the harness gave up.
            # Bounded by the caller's cap instead, floored at the old constant so no call site
            # gets a shorter drain than it had. It cannot hang: the process has exited, so the
            # redirected stream reaches EOF once its buffer is drained.
            [void]$stdoutTask.Wait([Math]::Max(1500, $CapMs))
            if (-not $stdoutTask.IsCompleted) {
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'stdout-read-timeout' -CapMs 9000 -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath 'lsp-client.ps1' -DataRoot $script:DfData
                return ''
            }
            $hookReason = 'ok'
            if ([string]::IsNullOrEmpty($stdoutTask.Result)) { $hookReason = 'exited-empty-stdout' }
            $script:PslsHookOutcome = New-PluginHookOutcome -Reason $hookReason -CapMs 9000 -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath 'lsp-client.ps1' -DataRoot $script:DfData
            return $stdoutTask.Result
        }

        # A deliberately broken .ps1 (unclosed brace) under the scratch root (NOT the repo tree --
        # the ASCII/parse unit guard would trip on a broken .ps1). A NO-DAEMON session id means a
        # result can ONLY have come from the in-process parser pre-pass (no daemon could answer).
        $script:DfBroken = Join-Path $script:DfData 'broken-fixture.ps1'
        "function Test-DfBroken {`n    Get-Process" | Set-Content -LiteralPath $script:DfBroken -Encoding ascii
        $script:DfStdin = (@{ session_id = ('no-daemon-' + [guid]::NewGuid().ToString('N').Substring(0, 8)); tool_input = @{ file_path = $script:DfBroken }; cwd = $script:DfData } | ConvertTo-Json -Compress)
    }

    AfterAll {
        # Rescue this block's ISOLATED root logs into the uploaded artifact tree before the root
        # goes away (dispatch 000159 leg 1a) -- it is under the OS temp dir, not psls-test-data/**.
        [void](Save-IsolatedDataRootLog -DataRoot $script:DfData -Tag '000039-dogfood')
        Remove-Item -LiteralPath $script:DfData -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'captures the surfaced parser diagnostic to the log with an EMPTY verdict (end to end)' {
        $log = Join-Path $script:DfData 'capture-ok.jsonl'
        # CAPTURE_MODE=full is REQUIRED (R25, dispatch 000301): this test reads .snippet back
        # below, and `metadata` -- the shipped default since R25 -- does not write it. A test
        # oracle opting in, same as tests/corpus/Corpus.Common.ps1; scoped to THIS hook call only.
        $out = Invoke-DfHook -StdinJson $script:DfStdin -ExtraEnv @{ POWERSHELL_LSP_DOGFOOD_LOG = $log; POWERSHELL_LSP_CAPTURE_MODE = 'full' }
        # (a) the surface emitted the parser diagnostics block, and the hook exited 0
        $out | Should -Match 'PowerShell diagnostics'
        $out | Should -Match '\(parser\)'
        $script:DfHookExit | Should -Be 0
        # (b) the matching JSONL line(s) were appended, each with source=parser and an EMPTY verdict
        (Test-Path -LiteralPath $log) | Should -BeTrue
        $entries = @(Get-Content -LiteralPath $log | ForEach-Object { $_ | ConvertFrom-Json })
        $entries.Count | Should -BeGreaterThan 0
        $entries[0].source | Should -BeExactly 'parser'
        $entries[0].verdict | Should -BeExactly ''
        $entries[0].snippet | Should -Not -BeNullOrEmpty
        $entries[0].hash | Should -Match '^[0-9a-f]{64}$'
    }

    It 'LOAD-BEARING: the surfaced diagnostics block is byte-for-byte identical whether the capture write SUCCEEDS or FAILS, and the hook exits 0 either way' {
        # capture-SUCCESS run (writable log).
        $okLog = Join-Path $script:DfData 'lb-ok.jsonl'
        $okOut = Invoke-DfHook -StdinJson $script:DfStdin -ExtraEnv @{ POWERSHELL_LSP_DOGFOOD_LOG = $okLog }
        $okExit = $script:DfHookExit
        # capture-FAILURE run: point the log at an unwritable path whose PARENT is a FILE, so the
        # directory-create + append throw inside the capture and are swallowed.
        $blocker = Join-Path $script:DfData 'blocker.txt'
        'x' | Set-Content -LiteralPath $blocker -Encoding ascii
        $failLog = Join-Path $blocker 'nested/diagnostics.jsonl'
        $failOut = Invoke-DfHook -StdinJson $script:DfStdin -ExtraEnv @{ POWERSHELL_LSP_DOGFOOD_LOG = $failLog }
        $failExit = $script:DfHookExit

        # Assert on the FEEDBACK payload (additionalContext), not the raw JSON wrapper: the
        # wrapper's key order is a pre-existing per-process ConvertTo-Json artifact that differs
        # run to run regardless (same caveat the Track A additive test documents).
        $okCtx = ($okOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $failCtx = ($failOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $okCtx | Should -Match 'PowerShell diagnostics'   # the run actually produced the surface (not vacuous)
        $failCtx | Should -BeExactly $okCtx               # byte-for-byte identical: capture is invisible
        $okExit | Should -Be 0
        $failExit | Should -Be 0                          # a capture failure never changes the exit code
        # the SUCCESS run wrote the log (so "identical" is not vacuous); the FAILURE run wrote nothing.
        (Test-Path -LiteralPath $okLog) | Should -BeTrue
        @(Get-Content -LiteralPath $okLog).Count | Should -BeGreaterThan 0
        (Test-Path -LiteralPath $failLog) | Should -BeFalse
    }
}

# ===========================================================================
# Poisoned PSSA .nupkg cache FAILS CLOSED on restore (dispatch 000049)
# ===========================================================================
Describe 'Integration: poisoned PSSA .nupkg cache FAILS CLOSED on restore (dispatch 000049)' -Skip:$script:SkipIntegration {
    # The structural cure (000049) restores the pinned PSScriptAnalyzer .nupkg from a cross-run cache
    # so the Gallery is contacted ONLY on a miss -- but a cache is a classic place to smuggle in a
    # verification bypass. This proves the load-bearing invariant: a POISONED cache entry (the RIGHT
    # key/filename -- version + SHA-256 -- but WRONG bytes) is REFUSED on restore by the SAME
    # Test-PinnedFileHash pin gate a fresh download passes through. A genuine tamper via the cache is,
    # to the verifier, indistinguishable from a tampered download: FAIL CLOSED -- non-zero exit, NO
    # unverified install, no vendored module, no .ok marker. "It came from our cache" is NOT a trust
    # signal; the pin is. Network-free and deterministic: the cache HIT path never reaches the Gallery
    # (and the hash-mismatch stderr -- distinct from a download failure -- proves it was the PIN, not
    # a blocked network, that refused it). Adversarial control: drop the verify on the cache path
    # (install the cached bytes unconditionally) and this goes RED.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Set-PslsOwnerMarker (dispatch 000295)
        $script:C_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        # Every root $mk mints, recorded for the AfterAll below. A list, not two named
        # variables: the teardown then covers whatever the closure actually made this run.
        $script:C_MintedRoots = New-Object System.Collections.ArrayList

        # Run a script under pwsh with an explicit data root + extra env; capture exit code, stdout,
        # and stderr separately (mirrors the 000024 Invoke-CaptureU pattern; pwsh is on PATH on every
        # CI leg -- the other BeforeAll blocks already vendor via & pwsh).
        function Invoke-CaptureC {
            param([string]$ScriptPath, [string]$DataRoot, [hashtable]$ExtraEnv)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath)
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $outT = $p.StandardOutput.ReadToEndAsync()
            $errT = $p.StandardError.ReadToEndAsync()
            # At the cap the child's tree is stopped on either host, and none may outlive the case (dispatch 000327;
            # Stop-PslsChildTree, Integration.Common.ps1): Windows PowerShell 5.1 has no Process.Kill(bool).
            if (-not $p.WaitForExit(60000)) {
                if (-not (Stop-PslsChildTree -Process $p)) { throw ('Invoke-CaptureC: the child it stopped at its 60 s cap (pid ' + $p.Id + ') still runs: ' + $ScriptPath) }
                return @{ ExitCode = -999; Out = ''; Err = 'timeout' }
            }
            [void]$outT.Wait(2000); [void]$errT.Wait(2000)
            return @{ ExitCode = $p.ExitCode; Out = $outT.Result; Err = $errT.Result }
        }

        # Read the LIVE pin (single source) so the poisoned file lands at the EXACT cache filename
        # ensure-pssa.ps1 looks up -- version + SHA-256 -- proving the verify (not a name miss) refuses it.
        $ensureSrc = Get-Content -LiteralPath (Join-Path $script:C_ScriptsDir 'ensure-pssa.ps1') -Raw
        $script:C_Version = ([regex]'\$PssaVersion\s*=\s*''([^'']+)''').Match($ensureSrc).Groups[1].Value
        $script:C_Sha = ([regex]'\$PssaSha256\s*=\s*''([0-9A-Fa-f]{64})''').Match($ensureSrc).Groups[1].Value

        $mk = {
            param($tag)
            $d = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000049-' + $tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Force -Path $d | Out-Null
            Set-PslsOwnerMarker -DataRoot $d -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
            [void]$script:C_MintedRoots.Add($d)
            return $d
        }
        # Fresh data root (no .ok marker -> the fast-path no-op is skipped and Method 1 runs).
        $script:C_DataRoot = & $mk 'data'
        # A cache dir holding a POISONED .nupkg at the RIGHT version+sha filename but WRONG bytes.
        $script:C_CacheDir = & $mk 'cache'
        $script:C_PoisonName = 'PSScriptAnalyzer-' + $script:C_Version + '-' + $script:C_Sha + '.nupkg'
        $script:C_PoisonPath = Join-Path $script:C_CacheDir $script:C_PoisonName
        [System.IO.File]::WriteAllText($script:C_PoisonPath, 'POISONED-not-the-pinned-nupkg-bytes-000049', (New-Object System.Text.ASCIIEncoding))

        $script:C_Result = Invoke-CaptureC -ScriptPath (Join-Path $script:C_ScriptsDir 'ensure-pssa.ps1') `
            -DataRoot $script:C_DataRoot -ExtraEnv @{ POWERSHELL_LSP_PSSA_CACHE = $script:C_CacheDir }
        $script:C_Modules = Join-Path $script:C_DataRoot 'modules'
    }

    AfterAll {
        # THIS BLOCK HAD NO TEARDOWN AT ALL before dispatch 000295: both roots $mk minted
        # (psls-000049-data-* and psls-000049-cache-*) survived every run, which is part of
        # what 000293 found accumulated under the temp root. Driven off the closure's own
        # record, so a third root added to $mk tomorrow is swept without an edit here.
        foreach ($r in @($script:C_MintedRoots)) {
            if ($r) { Remove-Item -LiteralPath $r -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'refuses the poisoned cache: non-zero exit + a hash-mismatch integrity message on stderr' {
        $script:C_Result.ExitCode | Should -Not -Be 0
        # 000244 widened this message to NAME the source layer that produced the bad bytes
        # ("...for the cache source..."), because "refresh your mirror" and "your bundle is
        # corrupt" are different admin actions. Both load-bearing halves are still asserted
        # separately, so the guard did not weaken when the wording grew.
        $script:C_Result.Err | Should -Match 'integrity check failed \(hash mismatch\)'
        $script:C_Result.Err | Should -Match 'refusing unverified package'
        # ...and the layer it names for a poisoned CACHE must be the cache, not a guess.
        $script:C_Result.Err | Should -Match 'for the cache source'
    }
    It 'does NOT install the unverified bytes: no vendored PSScriptAnalyzer manifest, no .ok marker' {
        $manifest = Get-ChildItem -LiteralPath $script:C_Modules -Recurse -Filter 'PSScriptAnalyzer.psd1' -File -ErrorAction SilentlyContinue
        @($manifest).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath $script:C_Modules -Filter '.pssa-*.ok' -Force -ErrorAction SilentlyContinue).Count | Should -Be 0
    }
    It 'it was the PIN that refused it: the poison sat at the exact version+sha cache key (a HIT, not a name miss)' {
        (Test-Path -LiteralPath $script:C_PoisonPath) | Should -BeTrue
        $script:C_PoisonName | Should -Match ([regex]::Escape($script:C_Version))
        $script:C_PoisonName | Should -Match ([regex]::Escape($script:C_Sha))
    }
}

Describe 'Integration: closed-loop agentic correction (dispatch 000061)' -Skip:$script:SkipIntegration {
    # End to end over the REAL warm daemon with REAL PostToolUse payloads carrying a
    # structuredPatch: drive turn N (a finding), then turn N+1 (the fix / a failed fix / a
    # line shift), and assert the additive cleared / still-present lifecycle signal in the
    # client's additionalContext. Each scenario uses its OWN fixture file so the per-URI daemon
    # memory ($script:lastSurfaced) never crosses tests. DETERMINISTIC readiness only: a real
    # diagnostics round-trip gates the first request (Wait-DaemonRequestReady, the 000050/000051
    # lesson), never a wall-clock sleep. Content differs every turn so no turn is a cache-hit.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Wait-DaemonRequestReady (deterministic gate)

        # Talk to the daemon pipe DIRECTLY (never via lsp-client) for the wire-level no-token
        # assertion -- returns the parsed response object, or $null on timeout.
        function Send-DaemonReq {
            param([string]$Sid, [hashtable]$Req, [int]$TimeoutMs = 20000)
            $pipeName = Get-DaemonPipeName -SessionId $Sid
            $client = $null
            try {
                $client = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
                    [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
                $client.Connect(3000)
                $writer = New-Object System.IO.StreamWriter($client, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
                $writer.NewLine = "`n"; $writer.AutoFlush = $true
                $reader = New-Object System.IO.StreamReader($client, [System.Text.Encoding]::UTF8, $false, 4096, $true)
                $writer.WriteLine(($Req | ConvertTo-Json -Depth 8 -Compress)); $writer.Flush()
                $readTask = $reader.ReadLineAsync()
                if (-not $readTask.Wait($TimeoutMs)) { return $null }
                $line = $readTask.Result
                if ([string]::IsNullOrWhiteSpace($line)) { return $null }
                return ($line | ConvertFrom-Json)
            } catch { return $null } finally {
                if ($null -ne $client) { try { $client.Dispose() } catch { } }
            }
        }

        $script:L_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:L_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:L_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:L_Data
        $script:L_Fixtures = Join-Path $script:L_Data 'loop-000061'
        if (Test-Path -LiteralPath $script:L_Fixtures) { Remove-Item -LiteralPath $script:L_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:L_Fixtures | Out-Null

        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:L_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:L_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # A single hunk covering [Start, Start+Lines-1] -- the structuredPatch a PostToolUse
        # tool_response carries. ConvertTo-TouchedRanges reads only newStart/newLines.
        function New-Hunk { param([int]$Start, [int]$Lines)
            @(@{ oldStart = $Start; oldLines = $Lines; newStart = $Start; newLines = $Lines; lines = @() }) }

        # One edit turn: write the new content, then fire the PostToolUse client with the patch.
        function Invoke-LoopTurn {
            param([string]$File, [string[]]$Lines, $Patch)
            Set-Content -LiteralPath $File -Value ($Lines -join "`n") -Encoding ascii
            $tr = @{ filePath = $File; structuredPatch = $Patch }
            $stdin = (@{ session_id = $script:L_Sid; tool_input = @{ file_path = $File }; cwd = $script:L_Fixtures; tool_response = $tr } | ConvertTo-Json -Depth 8 -Compress)
            return (Invoke-PluginHook -ScriptPath (Join-Path $script:L_ScriptsDir 'lsp-client.ps1') `
                -StdinJson $stdin -ExtraArgs @() -CapMs 25000 -DataRoot $script:L_Data `
                -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000' })
        }

        $script:L_Sid = 'loop-000061-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-PluginHook -ScriptPath (Join-Path $script:L_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:L_Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:L_Data -ExtraEnv @{ } | Out-Null
        $sf = Join-Path $script:L_Data ('session/' + $script:L_Sid + '.json')
        $script:L_Info = $null
        for ($i = 0; $i -lt 60; $i++) {
            if (Test-Path $sf) { $o = Get-Content $sf -Raw | ConvertFrom-Json; if ($o.state -eq 'ready') { $script:L_Info = $o; break } }
            Start-Sleep -Milliseconds 500
        }
        # DETERMINISTIC request-readiness: a real diagnostics round-trip has completed over the pipe
        # (not just a session-file 'ready' marker, which precedes serve-loop entry) -- the 000051 gate.
        $script:L_Ready = Wait-DaemonRequestReady -SessionId $script:L_Sid -DataRoot $script:L_Data
    }

    AfterAll {
        # Info-independent reap by recorded session id (dispatch 000078): reads the session
        # file fresh, so the daemon is reaped even if the BeforeAll 'ready' wait timed out.
        [void](Stop-IntegrationDaemon -SessionId $script:L_Sid -DataRoot $script:L_Data)
        $sf = Join-Path $script:L_Data ('session/' + $script:L_Sid + '.json')
        if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $script:L_Fixtures) { Remove-Item -LiteralPath $script:L_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'brings up the daemon and is request-ready for the loop session' {
        $script:L_Info | Should -Not -BeNullOrEmpty
        $script:L_Ready | Should -BeTrue
    }

    It 'CLEARED: a fix on the touched range confirms the prior finding resolved next turn' {
        $f = Join-Path $script:L_Fixtures 'cleared.ps1'
        # turn N: an alias on line 2 -> PSAvoidUsingCmdletAliases, surfaced (edit touched line 2).
        $out1 = Invoke-LoopTurn -File $f -Lines @('# cleared turn 1', 'gci') -Patch (New-Hunk 2 1)
        $out1 | Should -Match 'PSAvoidUsingCmdletAliases'
        $out1 | Should -Not -Match 'resolved:'                 # nothing to clear on the first turn
        # turn N+1: the alias is fixed; the edit touches line 2 again -> CLEARED confirmation.
        $out2 = Invoke-LoopTurn -File $f -Lines @('# cleared turn 2', 'Get-ChildItem') -Patch (New-Hunk 2 1)
        $out2 | Should -Match 'resolved: PSAvoidUsingCmdletAliases'
        $out2 | Should -Match 'cleared after your last edit'
        $script:LastHookExit | Should -Be 0                    # fail-safe spine: the hook still exits 0
    }

    It 'STILL-PRESENT: a touching edit that does NOT clear the finding escalates once (attempt 1 of 2)' {
        $f = Join-Path $script:L_Fixtures 'still.ps1'
        # gci on line 1 (the offending line, unchanged across turns); line 2 changes so the content
        # differs (no cache-hit). The hunk covers lines 1-2, so the line-1 finding overlaps R.
        $out1 = Invoke-LoopTurn -File $f -Lines @('gci', '# still turn 1') -Patch (New-Hunk 1 2)
        $out1 | Should -Match 'PSAvoidUsingCmdletAliases'
        $out2 = Invoke-LoopTurn -File $f -Lines @('gci', '# still turn 2') -Patch (New-Hunk 1 2)
        $out2 | Should -Match 'still present: PSAvoidUsingCmdletAliases'
        $out2 | Should -Match 'attempt 1 of 2'
    }

    It 'MOVED folds into still-present: a line-shifting edit is NOT a false cleared (shape-hash survives the shift)' {
        $f = Join-Path $script:L_Fixtures 'moved.ps1'
        $out1 = Invoke-LoopTurn -File $f -Lines @('gci', '# moved pad') -Patch (New-Hunk 1 2)
        $out1 | Should -Match 'PSAvoidUsingCmdletAliases'
        # Insert a line ABOVE -> gci shifts to line 2; the edit's hunk covers lines 1-2 (the moved gci).
        $out2 = Invoke-LoopTurn -File $f -Lines @('# inserted above', 'gci', '# moved pad') -Patch (New-Hunk 1 2)
        $out2 | Should -Not -Match 'resolved:'                          # NOT a false cleared
        $out2 | Should -Match 'still present: PSAvoidUsingCmdletAliases' # tracked as still-present
        $out2 | Should -Match 'at line 2'                               # at the new (moved) line
    }

    It 'NEW rides the normal surface: a finding unseen last turn is a diagnostic, never labelled still-present' {
        $f = Join-Path $script:L_Fixtures 'newf.ps1'
        # turn N: only the alias finding.
        Invoke-LoopTurn -File $f -Lines @('gci') -Patch (New-Hunk 1 1) | Out-Null
        # turn N+1: the alias is still there (still-present) AND a NEW unapproved-verb function appears.
        $lines = @('gci', 'function Frobnicate-New {', '    Get-Process', '}')
        $out2 = Invoke-LoopTurn -File $f -Lines $lines -Patch (New-Hunk 1 4)
        $out2 | Should -Match 'PSUseApprovedVerbs'                       # the NEW finding is a normal diagnostic
        $out2 | Should -Match 'still present: PSAvoidUsingCmdletAliases' # the prior alias is escalated
        $out2 | Should -Not -Match 'still present: PSUseApprovedVerbs'   # but the NEW finding is NOT labelled still-present
    }

    It 'BOUNDED escalation (K=2): escalate twice, downgrade once, then go silent -- no indefinite nag' {
        $f = Join-Path $script:L_Fixtures 'kbound.ps1'
        Invoke-LoopTurn -File $f -Lines @('gci', '# k 1') -Patch (New-Hunk 1 2) | Out-Null   # establish memory
        $a1 = Invoke-LoopTurn -File $f -Lines @('gci', '# k 2') -Patch (New-Hunk 1 2)
        $a2 = Invoke-LoopTurn -File $f -Lines @('gci', '# k 3') -Patch (New-Hunk 1 2)
        $a3 = Invoke-LoopTurn -File $f -Lines @('gci', '# k 4') -Patch (New-Hunk 1 2)
        $a4 = Invoke-LoopTurn -File $f -Lines @('gci', '# k 5') -Patch (New-Hunk 1 2)
        $a1 | Should -Match 'attempt 1 of 2'                   # first failed fix
        $a2 | Should -Match 'attempt 2 of 2'                   # second failed fix (the K=2 ceiling)
        $a3 | Should -Match 'unchanged after 3 edits'          # ONE neutral downgrade past the ceiling
        $a3 | Should -Not -Match 'attempt 3 of 2'              # never an over-the-ceiling escalation
        $a4 | Should -Not -Match 'still present'               # then SILENCE -- stops re-reporting (no nag)
        $a4 | Should -Match 'PSAvoidUsingCmdletAliases'        # but it reverts to an ORDINARY finding, still surfaced
    }

    It 'rides the existing surface with an ADDITIVE field -- the daemon response carries cleared[] and NO status token' {
        # Wire-level proof of the contract crux: lifecycle is a different axis from analyzer-health,
        # so it ships as an additive output field, never a new status token (drift-guard stays green).
        $f = Join-Path $script:L_Fixtures 'notoken.ps1'
        Set-Content -LiteralPath $f -Value 'gci' -Encoding ascii
        $r1 = Send-DaemonReq -Sid $script:L_Sid -Req @{ action = 'diagnostics'; file = $f; cwd = $script:L_Fixtures; touchedRanges = @(@{ start = 1; end = 1 }) }
        $r1 | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $r1 'ok') | Should -BeTrue
        Set-Content -LiteralPath $f -Value 'Get-ChildItem' -Encoding ascii   # fixed -> cleared next pass
        $r2 = Send-DaemonReq -Sid $script:L_Sid -Req @{ action = 'diagnostics'; file = $f; cwd = $script:L_Fixtures; touchedRanges = @(@{ start = 1; end = 1 }) }
        $r2 | Should -Not -BeNullOrEmpty
        (Test-Prop $r2 'cleared') | Should -BeTrue             # the additive lifecycle field is present
        @(Get-Prop $r2 'cleared').Count | Should -BeGreaterThan 0
        (Test-Prop $r2 'status') | Should -BeFalse             # and NO status token rode along (a clean ok pass)
    }
}

Describe 'Integration: format-on-edit suggestion (dispatch 000059)' -Skip:$script:SkipIntegration {
    # The end-to-end proof for the off-by-default formatOnEdit knob (PL-8). With the knob ON
    # ('suggest'): a mis-formatted edit gets a unified-diff SUGGESTION via additionalContext, the
    # repo's PSScriptAnalyzerSettings.psd1 formatter rules are honored, and -- the load-bearing
    # safety property -- the hook NEVER rewrites the file. With the knob OFF (the default): NO
    # suggestion is surfaced and the diagnostics surface is byte-for-byte unchanged (the ON output
    # with the format block stripped equals the OFF output exactly). A formatting failure (a
    # malformed settings file) degrades honestly: no suggestion, the hook still exits 0, the file
    # untouched. ONE warm daemon serves all cases: format resolves its settings PER REQUEST
    # (independent of the per-session diagnostics settings lock), so a single daemon suffices.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Stop-IntegrationDaemon (info-independent reap, dispatch 000078)

        $script:F_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:F_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:F_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:F_Data
        $script:F_Fixtures = Join-Path $script:F_Data 'fmt-000059'
        if (Test-Path -LiteralPath $script:F_Fixtures) { Remove-Item -LiteralPath $script:F_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:F_Fixtures | Out-Null

        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:F_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:F_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        # PLAIN: no settings in the walk-up (default style) + an unapproved verb so the file ALSO
        # trips a real diagnostic (PSUseApprovedVerbs) -- the byte-for-byte knob-off proof needs a
        # diagnostics surface to compare. Mis-indented body -> a real format change.
        $script:F_PlainDir = Join-Path $script:F_Fixtures 'plain'
        New-Item -ItemType Directory -Force -Path $script:F_PlainDir | Out-Null
        $script:F_PlainFile = Join-Path $script:F_PlainDir 'plain.ps1'
        Set-Content -LiteralPath $script:F_PlainFile -Value "function Frobnicate-Plain {`nGet-Process`n}`n" -Encoding ascii

        # TWO-SPACE: a PSScriptAnalyzerSettings.psd1 that sets 2-space indentation, so the surfaced
        # diff diverges from the 4-space PSSA default -- the proof the REPO settings are honored.
        $script:F_TwoDir = Join-Path $script:F_Fixtures 'twospace'
        New-Item -ItemType Directory -Force -Path $script:F_TwoDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:F_TwoDir 'PSScriptAnalyzerSettings.psd1') `
            -Value "@{ Rules = @{ PSUseConsistentIndentation = @{ Enable = `$true; IndentationSize = 2; Kind = 'space' } } }" -Encoding ascii
        $script:F_TwoFile = Join-Path $script:F_TwoDir 'two.ps1'
        Set-Content -LiteralPath $script:F_TwoFile -Value "function Test-Two {`nGet-Process`n}`n" -Encoding ascii

        # BAD-CFG: a MALFORMED PSScriptAnalyzerSettings.psd1 -> Invoke-Formatter raises -> the
        # format path degrades honestly (no suggestion, hook still exits 0, file untouched).
        $script:F_BadDir = Join-Path $script:F_Fixtures 'badcfg'
        New-Item -ItemType Directory -Force -Path $script:F_BadDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:F_BadDir 'PSScriptAnalyzerSettings.psd1') `
            -Value "@{ Rules = @{ PSUseConsistentIndentation = @{ Enable = `$true; IndentationSize" -Encoding ascii
        $script:F_BadFile = Join-Path $script:F_BadDir 'bad.ps1'
        Set-Content -LiteralPath $script:F_BadFile -Value "function Test-Bad {`nGet-Process`n}`n" -Encoding ascii

        function Get-FmtHook {
            # Run the PostToolUse client for a file + cwd, with the formatOnEdit knob set. Raised
            # client cap: the first analyzed file rebuilds the PSES engine and the format adds a
            # second warm round-trip.
            param([string]$File, [string]$Cwd, [string]$Mode)
            Invoke-PluginHook -ScriptPath (Join-Path $script:F_ScriptsDir 'lsp-client.ps1') `
                -StdinJson (@{ session_id = $script:F_Sid; tool_input = @{ file_path = $File }; cwd = $Cwd } | ConvertTo-Json -Compress) `
                -ExtraArgs @() -CapMs 30000 -DataRoot $script:F_Data `
                -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000'; CLAUDE_PLUGIN_OPTION_formatOnEdit = $Mode }
        }
        function Get-AddlContext {
            param([string]$Out)
            if ([string]::IsNullOrWhiteSpace($Out)) { return '' }
            try { return [string]((($Out | ConvertFrom-Json).hookSpecificOutput).additionalContext) } catch { return '' }
        }
        function Wait-FmtWarm {
            # It-time serve-readiness gate on a REAL diagnostics round-trip for the PLAIN file
            # (dispatch 000051/000078 rule: gate on the same kind of request the It depends on,
            # never the session-file marker). Polling the PLAIN file FIRST also locks the session's
            # diagnostics settings to "no settings" before any settings-bearing fixture is touched,
            # so a later malformed-settings fixture cannot poison the diagnostics engine. Returns the
            # diagnostics text; THROWS a clear bounded message on timeout (never a silent skip).
            #
            # THIRD instance of the 000236 fixed-ceiling defect (the sibling sweep found it; the
            # charter named only the ruleset and honor gates). Same shape, same 90000 ms constant,
            # same spawn-per-poll round-trip, so it takes the SAME shared progress-aware budget
            # model rather than being left as the one gate still on a fixed ceiling.
            param([int]$TimeoutMs = 90000)
            Wait-DaemonDiagReady -Scenario 'plain-warm' -Kind 'format-on-edit' -TimeoutMs $TimeoutMs `
                -ReadyPattern 'PSUseApprovedVerbs' -SessionId $script:F_Sid `
                -GetDiag { Get-FmtHook -File $script:F_PlainFile -Cwd $script:F_PlainDir -Mode 'off' }
        }

        $script:F_Sid = 'fmt-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-PluginHook -ScriptPath (Join-Path $script:F_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:F_Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:F_Data | Out-Null

        # Warm + lock the diagnostics settings on the PLAIN (no-settings) file before any It runs.
        $script:F_WarmOut = Wait-FmtWarm
    }

    AfterAll {
        [void](Stop-IntegrationDaemon -SessionId $script:F_Sid -DataRoot $script:F_Data)
        $sf = Join-Path $script:F_Data ('session/' + $script:F_Sid + '.json')
        if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $script:F_Fixtures) { Remove-Item -LiteralPath $script:F_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'knob ON surfaces a unified-diff suggestion and NEVER rewrites the file (suggest-not-apply)' {
        $before = [System.IO.File]::ReadAllBytes($script:F_PlainFile)
        $out = Get-FmtHook -File $script:F_PlainFile -Cwd $script:F_PlainDir -Mode 'suggest'
        $script:LastHookExit | Should -Be 0                                  # the hook always exits 0
        $ctx = Get-AddlContext $out
        $ctx | Should -Match 'PowerShell formatting suggestion'            # a suggestion is surfaced
        $ctx | Should -Match 'NOT modified'                                # and it says so, plainly
        $ctx | Should -Match '(?m)^\+    Get-Process$'                     # the unified-diff body (4-space default)
        # THE load-bearing property: the file on disk is byte-for-byte untouched.
        [System.IO.File]::ReadAllBytes($script:F_PlainFile) | Should -Be $before
    }

    It 'knob OFF surfaces NO suggestion and the diagnostics surface is byte-for-byte unchanged' {
        $on = Get-AddlContext (Get-FmtHook -File $script:F_PlainFile -Cwd $script:F_PlainDir -Mode 'suggest')
        $off = Get-AddlContext (Get-FmtHook -File $script:F_PlainFile -Cwd $script:F_PlainDir -Mode 'off')
        $off | Should -Not -Match 'formatting suggestion'                  # knob off: no format content at all
        $off | Should -Match 'PSUseApprovedVerbs'                          # ...but the diagnostics ARE present
        $on | Should -Match 'PowerShell formatting suggestion'             # knob on: the suggestion is appended
        # PROOF: the ON context with the appended format block stripped equals the OFF context
        # EXACTLY -- the knob adds the suggestion and changes nothing else about the surface.
        $idx = $on.IndexOf('PowerShell formatting suggestion')
        $idx | Should -BeGreaterThan 0
        ($on.Substring(0, $idx)).TrimEnd() | Should -BeExactly $off
    }

    It 'honors the repo PSScriptAnalyzerSettings.psd1 (2-space indent diverges from the 4-space default)' {
        $ctx = Get-AddlContext (Get-FmtHook -File $script:F_TwoFile -Cwd $script:F_TwoDir -Mode 'suggest')
        $ctx | Should -Match 'PowerShell formatting suggestion'
        $ctx | Should -Match 'repo style \(PSScriptAnalyzerSettings\.psd1\)'   # the repo settings were honored, and named
        $ctx | Should -Match '(?m)^\+  Get-Process$'                          # 2-space indent (from the repo settings)
        $ctx | Should -Not -Match '(?m)^\+    Get-Process$'                   # NOT the 4-space default
    }

    It 'a malformed settings file degrades honestly: no suggestion, hook exits 0, file untouched' {
        $before = [System.IO.File]::ReadAllBytes($script:F_BadFile)
        $out = Get-FmtHook -File $script:F_BadFile -Cwd $script:F_BadDir -Mode 'suggest'
        $script:LastHookExit | Should -Be 0                                  # editing is never broken
        (Get-AddlContext $out) | Should -Not -Match 'formatting suggestion'  # the failure surfaces NO suggestion
        [System.IO.File]::ReadAllBytes($script:F_BadFile) | Should -Be $before   # and never rewrites the file
    }
}

Describe 'Integration: format-on-edit APPLY -- the guarded write-back (dispatch 000099)' -Skip:$script:SkipIntegration {
    # The end-to-end proof for formatOnEdit=apply (PL-8 slice 2). With the knob 'apply' and a real
    # formatter change: the warm daemon WRITES the formatted result back GUARDED, the surface flips to a
    # visibly-distinct WAS-MODIFIED block, and byte fidelity holds (BOM + dominant EOL preserved, the only
    # delta the formatting). An already-formatted file is never touched (no-change = no write). A
    # mixed-EOL file ABORTS to a suggestion (conservative, OQ4). A formatter failure degrades honestly
    # (no write, hook exits 0, file untouched). A SEPARATE session/daemon from the 000059 suggest suite,
    # so that regression floor stays pristine. The adversarial stale-write compare-and-swap itself is
    # proven at the function level (Write-FormatResultAtomic unit tests) -- a concurrent modification
    # cannot be injected mid-request into the daemon's synchronous read->format->write, so the CAS is
    # exercised directly where a mutation CAN be interleaved between the input capture and the write.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')

        function Get-AddlContext { param([string]$Out) if ([string]::IsNullOrWhiteSpace($Out)) { return '' } try { return [string]((($Out | ConvertFrom-Json).hookSpecificOutput).additionalContext) } catch { return '' } }
        function Set-RawFile { param([string]$Path, [byte[]]$Bytes) [System.IO.File]::WriteAllBytes($Path, $Bytes) }
        function Get-U8 { param([string]$S) [System.Text.Encoding]::UTF8.GetBytes($S) }

        $script:AP_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:AP_Data = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) { $env:PSLS_TEST_DATA_DIR } else { Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data' }
        New-Item -ItemType Directory -Force -Path $script:AP_Data | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:AP_Data
        $script:AP_Fixtures = Join-Path $script:AP_Data 'fmt-000099'
        if (Test-Path -LiteralPath $script:AP_Fixtures) { Remove-Item -LiteralPath $script:AP_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $script:AP_Fixtures | Out-Null

        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:AP_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:AP_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null

        $script:AP_Bom = [byte[]](0xEF, 0xBB, 0xBF)

        # PLAIN mis-indented (LF, no BOM): the warm gate + the happy-apply fixture. The unapproved verb
        # 'Frobnicate' also trips a real PSUseApprovedVerbs diagnostic, so the warm gate can settle the
        # DIAGNOSTICS engine on it (mirroring the 000059 Wait-FmtWarm) -- not just the formatter.
        $script:AP_PlainDir = Join-Path $script:AP_Fixtures 'plain'; New-Item -ItemType Directory -Force -Path $script:AP_PlainDir | Out-Null
        $script:AP_PlainFile = Join-Path $script:AP_PlainDir 'plain.ps1'
        Set-RawFile $script:AP_PlainFile (Get-U8 "function Frobnicate-Apply {`nGet-Process`n}`n")

        # CRLF + BOM mis-indented: byte fidelity (BOM stays, CRLF stays).
        $script:AP_CrlfDir = Join-Path $script:AP_Fixtures 'crlfbom'; New-Item -ItemType Directory -Force -Path $script:AP_CrlfDir | Out-Null
        $script:AP_CrlfFile = Join-Path $script:AP_CrlfDir 'crlf.ps1'
        Set-RawFile $script:AP_CrlfFile ($script:AP_Bom + (Get-U8 "function Test-Crlf {`r`nGet-Process`r`n}`r`n"))

        # LF + no BOM mis-indented: byte fidelity (no BOM stays, LF stays).
        $script:AP_LfDir = Join-Path $script:AP_Fixtures 'lfnobom'; New-Item -ItemType Directory -Force -Path $script:AP_LfDir | Out-Null
        $script:AP_LfFile = Join-Path $script:AP_LfDir 'lf.ps1'
        Set-RawFile $script:AP_LfFile (Get-U8 "function Test-Lf {`nGet-Process`n}`n")

        # MIXED CRLF/LF mis-indented: apply ABORTS to suggest (OQ4). First body EOL CRLF, second LF.
        $script:AP_MixedDir = Join-Path $script:AP_Fixtures 'mixed'; New-Item -ItemType Directory -Force -Path $script:AP_MixedDir | Out-Null
        $script:AP_MixedFile = Join-Path $script:AP_MixedDir 'mixed.ps1'
        Set-RawFile $script:AP_MixedFile (Get-U8 "function Test-Mixed {`r`nGet-Process`n}`r`n")

        # CLEAN already-formatted (LF, 4-space): no-change = no write.
        $script:AP_CleanDir = Join-Path $script:AP_Fixtures 'clean'; New-Item -ItemType Directory -Force -Path $script:AP_CleanDir | Out-Null
        $script:AP_CleanFile = Join-Path $script:AP_CleanDir 'clean.ps1'
        Set-RawFile $script:AP_CleanFile (Get-U8 "function Test-Clean {`n    Get-Process`n}`n")

        # BAD-CFG malformed settings: formatter fails -> no write, exit 0, untouched.
        $script:AP_BadDir = Join-Path $script:AP_Fixtures 'badcfg'; New-Item -ItemType Directory -Force -Path $script:AP_BadDir | Out-Null
        Set-RawFile (Join-Path $script:AP_BadDir 'PSScriptAnalyzerSettings.psd1') (Get-U8 "@{ Rules = @{ PSUseConsistentIndentation = @{ Enable = `$true; IndentationSize")
        $script:AP_BadFile = Join-Path $script:AP_BadDir 'bad.ps1'
        Set-RawFile $script:AP_BadFile (Get-U8 "function Test-Bad {`nGet-Process`n}`n")

        function Get-ApplyHook {
            param([string]$File, [string]$Cwd, [string]$Mode)
            Invoke-PluginHook -ScriptPath (Join-Path $script:AP_ScriptsDir 'lsp-client.ps1') `
                -StdinJson (@{ session_id = $script:AP_Sid; tool_input = @{ file_path = $File }; cwd = $Cwd } | ConvertTo-Json -Compress) `
                -ExtraArgs @() -CapMs 30000 -DataRoot $script:AP_Data `
                -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_timeoutMs = '18000'; CLAUDE_PLUGIN_OPTION_formatOnEdit = $Mode }
        }

        $script:AP_Sid = 'apply-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        Invoke-PluginHook -ScriptPath (Join-Path $script:AP_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:AP_Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:AP_Data | Out-Null

        # Warm gate (two-stage; the 000059 rule: gate on the SAME kinds of request the Its depend on).
        # STAGE 1 -- SETTLE THE DIAGNOSTICS ENGINE: poll a diagnostics-only (Mode 'off') pass on the
        # unapproved-verb PLAIN file until its PSUseApprovedVerbs finding appears, proving PSES has
        # SETTLED (an 'incomplete' pass surfaces the 'analysis did not complete' banner, never the
        # finding). Without this a COLD first apply -- whose hook does a diagnostics pass THEN the apply
        # round-trip in one call -- can return 'incomplete' on a slow runner and exhaust the client hard
        # cap before the apply request, so no write happens and the WAS-MODIFIED surface never appears
        # (the CI-only flake this gate closes; suggest never writes, and neither does 'off', so PLAIN
        # stays mis-indented for the happy-apply It).
        $sw = [System.Diagnostics.Stopwatch]::StartNew(); $script:AP_DiagReady = $false
        while ($sw.ElapsedMilliseconds -lt 120000) {
            $o = Get-AddlContext (Get-ApplyHook -File $script:AP_PlainFile -Cwd $script:AP_PlainDir -Mode 'off')
            if ($o -match 'PSUseApprovedVerbs') { $script:AP_DiagReady = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $script:AP_DiagReady) { throw ('format-on-edit apply: diagnostics did not settle within 120000ms (daemon not ready)') }
        # STAGE 2 -- WARM THE FORMATTER: poll a suggest pass until a suggestion returns (Invoke-Formatter
        # imported + a real diff), so the first apply's format round-trip is warm too.
        $sw2 = [System.Diagnostics.Stopwatch]::StartNew(); $script:AP_FmtReady = $false
        while ($sw2.ElapsedMilliseconds -lt 60000) {
            $o = Get-AddlContext (Get-ApplyHook -File $script:AP_PlainFile -Cwd $script:AP_PlainDir -Mode 'suggest')
            if ($o -match 'formatting suggestion') { $script:AP_FmtReady = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $script:AP_FmtReady) { throw ('format-on-edit apply: formatter did not warm within 60000ms (daemon not ready)') }
    }

    AfterAll {
        [void](Stop-IntegrationDaemon -SessionId $script:AP_Sid -DataRoot $script:AP_Data)
        $sf = Join-Path $script:AP_Data ('session/' + $script:AP_Sid + '.json')
        if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $script:AP_Fixtures) { Remove-Item -LiteralPath $script:AP_Fixtures -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'apply WRITES the formatted result back and surfaces a visibly-distinct WAS-MODIFIED block' {
        $before = [System.IO.File]::ReadAllBytes($script:AP_PlainFile)
        ([System.Text.Encoding]::UTF8.GetString($before)) | Should -Not -Match '(?m)^    Get-Process$'   # pre: not yet indented
        $out = Get-ApplyHook -File $script:AP_PlainFile -Cwd $script:AP_PlainDir -Mode 'apply'
        $script:LastHookExit | Should -Be 0
        $ctx = Get-AddlContext $out
        $ctx | Should -Match 'formatting APPLIED'
        $ctx | Should -Match 'WAS MODIFIED'
        $ctx | Should -Match 'RE-READ'
        $ctx | Should -Not -Match 'NOT modified'
        # the file on disk WAS reformatted (now 4-space indented)
        ([System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($script:AP_PlainFile))) | Should -Match '(?m)^    Get-Process$'
    }

    It 'BYTE FIDELITY: a CRLF + BOM file round-trips with BOM and CRLF preserved, only the formatting delta' {
        $out = Get-ApplyHook -File $script:AP_CrlfFile -Cwd $script:AP_CrlfDir -Mode 'apply'
        $script:LastHookExit | Should -Be 0
        (Get-AddlContext $out) | Should -Match 'WAS MODIFIED'
        $after = [System.IO.File]::ReadAllBytes($script:AP_CrlfFile)
        # BOM preserved (first three bytes), and the body decoded from byte 3 is EXACTLY the 4-space
        # form with CRLF terminators -- so BOM state, EOL style, and content are all pinned at once.
        $after[0] | Should -Be 0xEF; $after[1] | Should -Be 0xBB; $after[2] | Should -Be 0xBF
        $text = [System.Text.Encoding]::UTF8.GetString($after, 3, $after.Length - 3)
        $text | Should -BeExactly "function Test-Crlf {`r`n    Get-Process`r`n}`r`n"
    }

    It 'BYTE FIDELITY: a LF + no-BOM file round-trips with no BOM and LF preserved, only the formatting delta' {
        $out = Get-ApplyHook -File $script:AP_LfFile -Cwd $script:AP_LfDir -Mode 'apply'
        $script:LastHookExit | Should -Be 0
        (Get-AddlContext $out) | Should -Match 'WAS MODIFIED'
        $after = [System.IO.File]::ReadAllBytes($script:AP_LfFile)
        $after[0] | Should -Be 0x66   # 'f' of function -- no BOM was added
        ([System.Text.Encoding]::UTF8.GetString($after)) | Should -BeExactly "function Test-Lf {`n    Get-Process`n}`n"
    }

    It 'NO-CHANGE = NO WRITE: an already-formatted file is byte-for-byte and mtime untouched, no apply surface' {
        $before = [System.IO.File]::ReadAllBytes($script:AP_CleanFile)
        $mtimeBefore = (Get-Item -LiteralPath $script:AP_CleanFile).LastWriteTimeUtc
        Start-Sleep -Milliseconds 50
        $out = Get-ApplyHook -File $script:AP_CleanFile -Cwd $script:AP_CleanDir -Mode 'apply'
        $script:LastHookExit | Should -Be 0
        $ctx = Get-AddlContext $out
        $ctx | Should -Not -Match 'formatting APPLIED'
        $ctx | Should -Not -Match 'formatting suggestion'
        [System.IO.File]::ReadAllBytes($script:AP_CleanFile) | Should -Be $before
        (Get-Item -LiteralPath $script:AP_CleanFile).LastWriteTimeUtc | Should -Be $mtimeBefore
    }

    It 'MIXED EOL: apply ABORTS to a suggestion (OQ4) -- file untouched, honest reason surfaced' {
        $before = [System.IO.File]::ReadAllBytes($script:AP_MixedFile)
        $out = Get-ApplyHook -File $script:AP_MixedFile -Cwd $script:AP_MixedDir -Mode 'apply'
        $script:LastHookExit | Should -Be 0
        $ctx = Get-AddlContext $out
        $ctx | Should -Match 'formatting suggestion'          # the suggest-shaped fallback
        $ctx | Should -Match 'apply did NOT run'
        $ctx | Should -Match 'mixed line endings'             # the honest one-line reason
        $ctx | Should -Not -Match 'WAS MODIFIED'
        [System.IO.File]::ReadAllBytes($script:AP_MixedFile) | Should -Be $before   # file untouched
    }

    It 'FAIL-SAFE: a malformed settings file degrades -- no write, hook exits 0, file untouched' {
        $before = [System.IO.File]::ReadAllBytes($script:AP_BadFile)
        $out = Get-ApplyHook -File $script:AP_BadFile -Cwd $script:AP_BadDir -Mode 'apply'
        $script:LastHookExit | Should -Be 0
        (Get-AddlContext $out) | Should -Not -Match 'WAS MODIFIED'
        [System.IO.File]::ReadAllBytes($script:AP_BadFile) | Should -Be $before
    }
}

Describe 'Integration: a live-but-busy daemon is never relaunched (dispatch 000225)' -Skip:$script:SkipIntegration {
    # 000225 repairs a MISCLASSIFICATION on the edit path. Get-Diagnostics returns $null for three
    # different conditions, and before this dispatch all three were treated as "no daemon" and
    # relaunched:
    #   1. the connect timed out because the daemon's single pipe instance was BUSY serving another
    #      edit (its serve loop is serial, so it does not accept while it analyzes);
    #   2. the connect SUCCEEDED and no response arrived within the hard cap (still analyzing);
    #   3. there is genuinely no pipe -- the only condition a relaunch can repair.
    # In 1 and 2 the daemon is alive and holding the pipe, so a replacement cannot even take the
    # name (max 1 instance) and dies before serving, while the user is told the analyzer "had
    # stopped" and, once the cooldown stamp is burnt, to "start a new session".
    #
    # SCENARIO CHOICE. The portable vehicle is the STALLED daemon (case 2): a real pipe server of
    # the daemon's exact shape that READS the request and never answers. It behaves identically on
    # all four CI legs because it does not depend on instance-limit semantics, which differ between
    # the Windows NPFS and the Unix sockets backing .NET named pipes on Linux/macOS. Case 1 is
    # asserted additionally, Windows-only, for that same reason.
    #
    # Reading the request before stalling is REQUIRED, not incidental: a pipe created without
    # explicit buffer sizes is unbuffered, so a server that never reads blocks the client's request
    # WRITE -- a different failure than the one under study.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # New-PluginHookOutcome (000231: Invoke-ThEdit is an instrumented collapser)

        $script:TH_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:TH_Client = Join-Path $script:TH_ScriptsDir 'lsp-client.ps1'
        $script:TH_Base = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000225-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:TH_Base | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:TH_Base -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:TH_Procs = New-Object System.Collections.Generic.List[object]

        # One fake daemon, two modes. 'stall' models a daemon whose settle cap outlives the
        # client's hard cap; 'respond' models a healthy warm daemon answering normally.
        $fakeSrc = @'
param([string]$PipeName, [string]$Mode = 'stall', [int]$StallMs = 20000, [int]$Requests = 12)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$server = New-Object System.IO.Pipes.NamedPipeServerStream(
    $PipeName, [System.IO.Pipes.PipeDirection]::InOut, 1,
    [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous)
Write-Host 'READY'
try {
    for ($i = 0; $i -lt $Requests; $i++) {
        $t = $server.WaitForConnectionAsync()
        if (-not $t.Wait(60000)) { break }
        try {
            $reader = New-Object System.IO.StreamReader($server, [System.Text.Encoding]::UTF8, $false, 4096, $true)
            $line = $reader.ReadLine()
            if ($Mode -eq 'respond') {
                $req = $null
                try { $req = $line | ConvertFrom-Json } catch { }
                $f = if ($null -ne $req) { [string]$req.file } else { '' }
                $d = [ordered]@{ severity = 'Warning'; line = 1; col = 10; source = 'PSScriptAnalyzer'
                    code = 'PSLS225SyntheticRule'; message = 'synthetic warm-path finding'
                    correction = ''; correctionCount = 0 }
                $payload = [ordered]@{ ok = $true; action = 'diagnostics'; file = $f; cached = $false
                    count = 1; omitted = 0; diagnostics = @($d)
                    scopeApplied = $false; scopeTotal = 1; scopeSurfaced = 1
                    path = 'daemon-analyze'; analysisMs = 100; codeActionMs = 1
                    recordCount = 1; correctionCount = 0 }
                $writer = New-Object System.IO.StreamWriter($server, (New-Object System.Text.UTF8Encoding($false)), 4096, $true)
                $writer.NewLine = "`n"; $writer.AutoFlush = $true
                $writer.WriteLine(($payload | ConvertTo-Json -Depth 8 -Compress))
                $writer.Flush()
            } else {
                Start-Sleep -Milliseconds $StallMs
            }
        } catch {
        } finally {
            try { if ($server.IsConnected) { $server.Disconnect() } } catch { }
        }
    }
} finally { try { $server.Dispose() } catch { } }
'@
        $script:TH_FakePath = Join-Path $script:TH_Base 'fake-daemon.ps1'
        Set-Content -LiteralPath $script:TH_FakePath -Value $fakeSrc -Encoding ascii

        function New-ThRoot {
            param([string]$Name)
            $r = Join-Path $script:TH_Base $Name
            foreach ($d in @($r, (Join-Path $r 'session'), (Join-Path $r 'logs'))) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
            return $r
        }

        function Start-FakeDaemon {
            param([string]$PipeName, [string]$Mode = 'stall', [int]$Requests = 12)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                $script:TH_FakePath, '-PipeName', $PipeName, '-Mode', $Mode, '-StallMs', '20000', '-Requests', [string]$Requests)
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardError.ReadToEndAsync()
            $ready = $p.StandardOutput.ReadLine()
            if ($ready -ne 'READY') { throw ('fake daemon (' + $Mode + ') did not come up; got: ' + [string]$ready) }
            $script:TH_Procs.Add($p)
            return $p
        }

        function Invoke-ThEdit {
            # Drive ONE real PostToolUse edit through a given client, against a given data root.
            #
            # INSTRUMENTED COLLAPSER (dispatch 000231). This helper answers a bare string, so the
            # three distinct ways it can answer EMPTY -- killed at the cap, a stdout drain that did
            # not finish, and a clean exit that wrote nothing -- are indistinguishable at the call
            # site unless each records WHY. That is the defect class the 000159 instrumentation
            # closes, and the suite-wide guard in PowerShellLsp.HookInstrumentation.Tests.ps1 holds
            # every collapsing spawner to it. The shape is the sibling hooks' shape verbatim
            # (Invoke-HookEnvU, Invoke-PluginHook): record into $script:PslsHookOutcome via
            # New-PluginHookOutcome, leave the RETURN VALUE untouched.
            #
            # The cap path previously threw. Returning '' instead is what puts this helper in the
            # collapser set rather than the excluded set -- the exclusion list stays at the two
            # capture helpers, which earn their place by returning a RECORD (ExitCode = -999,
            # Err = 'timeout') that already discriminates. Widening that list was the naive repair
            # and is prohibited: it would trade a guard for a hand-list.
            param([string]$ClientPath, [string]$DataRoot, [string]$SessionId, [string]$Fixture)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ClientPath)
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $null = $p.StandardError.ReadToEndAsync()
            $json = @{ session_id = $SessionId; tool_input = @{ file_path = $Fixture }; cwd = $DataRoot } | ConvertTo-Json -Compress
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
            $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $p.StandardInput.BaseStream.Flush()
            $p.StandardInput.Close()
            $swEdit = [System.Diagnostics.Stopwatch]::StartNew()
            $capMs = 60000
            if (-not $p.WaitForExit($capMs)) {
                try { $p.Kill() } catch { }
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $capMs -ElapsedMs ([int]$swEdit.ElapsedMilliseconds) -ScriptPath $ClientPath -DataRoot $DataRoot
                return ''
            }
            [void]$outTask.Wait(5000)
            if (-not $outTask.IsCompleted) {
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'stdout-read-timeout' -CapMs $capMs -ElapsedMs ([int]$swEdit.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ClientPath -DataRoot $DataRoot
                return ''
            }
            $editReason = 'ok'
            if ([string]::IsNullOrEmpty($outTask.Result)) { $editReason = 'exited-empty-stdout' }
            $script:PslsHookOutcome = New-PluginHookOutcome -Reason $editReason -CapMs $capMs -ElapsedMs ([int]$swEdit.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath $ClientPath -DataRoot $DataRoot
            return [string]$outTask.Result
        }

        function Get-ThLogCount {
            param([string]$DataRoot, [string]$Needle)
            $log = Join-Path $DataRoot 'logs/lsp-client.log'
            if (-not (Test-Path -LiteralPath $log)) { return 0 }
            return @(Get-Content -LiteralPath $log | Where-Object { $_ -like ('*' + $Needle + '*') }).Count
        }

        function New-ThFixture {
            param([string]$Root, [string]$Name)
            $f = Join-Path $Root $Name
            "function Frobnicate-Th {`n    Get-Process`n}" | Set-Content -LiteralPath $f -Encoding ascii
            return $f
        }

        function New-MutantClient {
            # Pre-000225 routing, reconstructed from the SHIPPED client by neutralizing exactly the
            # one gate this dispatch added. String.Replace substitutes GLOBALLY, and the anchor
            # count is asserted to be exactly 1, so the mutation can never silently under-apply and
            # leave a half-mutated control that passes for the wrong reason.
            param([string]$Dest)
            Copy-Item -LiteralPath $script:TH_ScriptsDir -Destination $Dest -Recurse -Force
            $client = Join-Path $Dest 'lsp-client.ps1'
            $src = Get-Content -LiteralPath $client -Raw
            $anchor = 'if (Test-DaemonPipePresent -PipeName $pipeName) {'
            $hits = ([regex]::Matches($src, [regex]::Escape($anchor))).Count
            if ($hits -ne 1) { throw ('mutant anchor must appear EXACTLY once in the shipped client; found ' + $hits) }
            Set-Content -LiteralPath $client -Value ($src.Replace($anchor, 'if ($false) {')) -Encoding ascii -NoNewline
            return $client
        }
    }

    AfterAll {
        foreach ($p in $script:TH_Procs) { try { if ($null -ne $p -and -not $p.HasExited) { $p.Kill() } } catch { } }
        # Any daemon this block's relaunch controls spawned is scoped to TH_Base by its -DataRoot
        # argument, so the sweep predicate cannot reach a co-tenant or a sibling suite's daemon.
        try {
            if ($script:OnWindows) {
                Get-CimInstance Win32_Process -Filter "Name='pwsh.exe'" -ErrorAction SilentlyContinue |
                    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -like ('*' + $script:TH_Base + '*') } |
                    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            }
        } catch { }
        Start-Sleep -Milliseconds 400
        # RETRY, not one-shot (dispatch 000295 fix-forward): the 400ms sleep above is a fixed
        # guess at handle-drain, not a bound tied to Remove-PslsRootWithRetry's own MEASURED
        # window -- and this block's whole premise is a daemon that may have been relaunched (a
        # real pses-daemon.ps1 + PSES child under TH_Base), the exact heavy-process-tree shape
        # that helper exists for. See Remove-PslsRootWithRetry's own header for why a kill alone
        # is not enough on Windows.
        Remove-PslsRootWithRetry -Path $script:TH_Base
    }

    It '(control 1 -- RED) pre-000225 routing DOES relaunch a live daemon: the gate is what stops it' {
        # Falsifiability control. Without this, control 2 could pass because the scenario never
        # reaches the relaunch seam at all rather than because the gate held it back.
        $root = New-ThRoot 'red'
        $mutant = New-MutantClient -Dest (Join-Path $script:TH_Base 'mutant-scripts')
        $sid = 'th225red-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $fix = New-ThFixture -Root $root -Name 'red-fixture.ps1'
        $null = Start-FakeDaemon -PipeName (Get-DaemonPipeName -SessionId $sid) -Mode 'stall' -Requests 6

        $out = Invoke-ThEdit -ClientPath $mutant -DataRoot $root -SessionId $sid -Fixture $fix

        (Test-Path -LiteralPath (Join-Path $root ('session/' + $sid + '.relaunch'))) | Should -BeTrue -Because 'pre-000225 routing relaunches a daemon that is alive and analyzing -- this is the defect'
        (Get-ThLogCount -DataRoot $root -Needle 'auto-relaunch: daemon launch fired') | Should -BeGreaterThan 0
        $out | Should -Match 'is being restarted'   # and it tells the user the analyzer had stopped
    }

    It '(control 2 -- GREEN) the shipped client does NOT relaunch a daemon that is alive and analyzing' {
        $root = New-ThRoot 'green'
        $sid = 'th225grn-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $fix = New-ThFixture -Root $root -Name 'green-fixture.ps1'
        $null = Start-FakeDaemon -PipeName (Get-DaemonPipeName -SessionId $sid) -Mode 'stall' -Requests 6

        $out = Invoke-ThEdit -ClientPath $script:TH_Client -DataRoot $root -SessionId $sid -Fixture $fix

        (Test-Path -LiteralPath (Join-Path $root ('session/' + $sid + '.relaunch'))) | Should -BeFalse -Because 'a live daemon must never be relaunched, and the cooldown budget must stay unspent'
        (Get-ThLogCount -DataRoot $root -Needle 'auto-relaunch') | Should -Be 0
        # Resolves through the EXISTING transient token, with its existing wording. Never silence.
        $out | Should -Not -BeNullOrEmpty
        $out | Should -Match 'analysis did not complete'
        $out | Should -Match 'this edit was NOT checked'
        $out | Should -Not -Match 'is being restarted'
        $out | Should -Not -Match 'could not be restarted automatically'
        $out | Should -Not -Match 'Start a new session'
    }

    It '(control 2b -- GREEN, Windows) a BUSY single pipe instance is also not a relaunch trigger' -Skip:(-not $script:OnWindows) {
        # Case 1 rather than case 2: nothing stalls, the instance is simply already taken, which is
        # what a second concurrent edit meets. Windows-only because Unix pipe instance limits do
        # not reject a second connect the same way.
        $root = New-ThRoot 'greenbusy'
        $sid = 'th225busy-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $pipeName = Get-DaemonPipeName -SessionId $sid
        $fix = New-ThFixture -Root $root -Name 'busy-fixture.ps1'
        $server = New-Object System.IO.Pipes.NamedPipeServerStream(
            $pipeName, [System.IO.Pipes.PipeDirection]::InOut, 1,
            [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous)
        try {
            $null = $server.WaitForConnectionAsync()
            $squatter = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName,
                [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
            $squatter.Connect(2000)
            Start-Sleep -Milliseconds 250
            $server.IsConnected | Should -BeTrue -Because 'the scenario requires the single instance to be genuinely occupied'

            $out = Invoke-ThEdit -ClientPath $script:TH_Client -DataRoot $root -SessionId $sid -Fixture $fix

            (Test-Path -LiteralPath (Join-Path $root ('session/' + $sid + '.relaunch'))) | Should -BeFalse
            (Get-ThLogCount -DataRoot $root -Needle 'auto-relaunch') | Should -Be 0
            $out | Should -Match 'analysis did not complete'
        } finally {
            try { $squatter.Dispose() } catch { }
            try { $server.Dispose() } catch { }
        }
    }

    It '(control 3 -- positive) a genuinely unreachable daemon STILL relaunches and recovers' {
        # The property this fix must not break. No pipe at all: the one condition a relaunch can
        # actually repair, and the 000030 behavior must survive untouched.
        $root = New-ThRoot 'unreach'
        $sid = 'th225unr-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $fix = New-ThFixture -Root $root -Name 'unreach-fixture.ps1'
        (Test-DaemonPipePresent -PipeName (Get-DaemonPipeName -SessionId $sid)) | Should -BeFalse -Because 'the scenario requires no pipe'

        $out = Invoke-ThEdit -ClientPath $script:TH_Client -DataRoot $root -SessionId $sid -Fixture $fix

        (Test-Path -LiteralPath (Join-Path $root ('session/' + $sid + '.relaunch'))) | Should -BeTrue -Because 'a genuinely absent daemon must still be relaunched -- the gate must not disable recovery'
        (Get-ThLogCount -DataRoot $root -Needle 'auto-relaunch: daemon launch fired') | Should -Be 1
        $out | Should -Not -BeNullOrEmpty
        $out | Should -Match 'this edit was NOT checked'
    }

    It '(control 4 -- regression) the warm path is untouched: identical emitted context pre-fix and post-fix' {
        # A HEALTHY round-trip never reaches the $null branch, so neither the probe nor the relaunch
        # can run. Proven by comparing the shipped client's emitted surface against the pre-000225
        # mutant's on the same response. The fixture path is shared between the two runs precisely
        # so the compared surfaces can be equal.
        #
        # COMPARED ON THE CONTRACT SURFACE, NOT RAW BYTES, and the distinction is not a dodge:
        # Write-HookContext serializes an UNORDERED @{} hashtable, so the two JSON keys
        # (hookEventName, additionalContext) come out in an order that varies from one client
        # process to the next. That was measured varying BETWEEN EDITS inside a single run of
        # unmodified origin/main code, so it predates this dispatch and is independent of it.
        # Asserting raw bytes here would fail at random on unrelated code. The emitted context and
        # the event name are the surface the contract actually defines, and both are deterministic.
        $rootA = New-ThRoot 'warmnew'
        $rootB = New-ThRoot 'warmold'
        $fix = New-ThFixture -Root $script:TH_Base -Name 'warm-fixture.ps1'
        $mutant = New-MutantClient -Dest (Join-Path $script:TH_Base 'mutant-warm')

        $sidA = 'th225wa-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $null = Start-FakeDaemon -PipeName (Get-DaemonPipeName -SessionId $sidA) -Mode 'respond' -Requests 4
        $outNew = Invoke-ThEdit -ClientPath $script:TH_Client -DataRoot $rootA -SessionId $sidA -Fixture $fix

        $sidB = 'th225wb-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $null = Start-FakeDaemon -PipeName (Get-DaemonPipeName -SessionId $sidB) -Mode 'respond' -Requests 4
        $outOld = Invoke-ThEdit -ClientPath $mutant -DataRoot $rootB -SessionId $sidB -Fixture $fix

        $outNew | Should -Match 'PSLS225SyntheticRule'          # a real analyzed edit, not a banner
        $outNew | Should -Not -Match 'NOT checked'
        $ctxNew = ($outNew | ConvertFrom-Json).hookSpecificOutput
        $ctxOld = ($outOld | ConvertFrom-Json).hookSpecificOutput
        $ctxNew.additionalContext | Should -Be $ctxOld.additionalContext -Because 'the 000225 gate must be invisible on a healthy edit'
        $ctxNew.hookEventName | Should -Be $ctxOld.hookEventName
        # Guard against the comparison passing on two empty surfaces (a vacuous pass).
        $ctxNew.additionalContext | Should -Not -BeNullOrEmpty
        # And the healthy path did no relaunch work at all -- no probe log line, no stamp.
        (Get-ThLogCount -DataRoot $rootA -Needle 'auto-relaunch') | Should -Be 0
        (Get-ThLogCount -DataRoot $rootA -Needle 'pipe present') | Should -Be 0
        (Test-Path -LiteralPath (Join-Path $rootA ('session/' + $sidA + '.relaunch'))) | Should -BeFalse
    }

    It '(control 5 -- bounded) relaunches across repeated busy edits is exactly 0, the derived intended value' {
        # INTENDED VALUE, derived before observation and stated here rather than read off the run:
        # strictly 0, with no bounded exception. The daemon owns its pipe name for its whole life
        # (the server stream is disposed only in its exit finally), so while it is alive a
        # replacement can NEVER take the name -- a relaunch in this scenario has exactly zero
        # chance of producing a serving daemon. A relaunch that cannot help, against a daemon that
        # is alive, is unnecessary by the required property's own words, so no exception is
        # warranted and the target is 0 rather than "0 with an allowance".
        $root = New-ThRoot 'bounded'
        $sid = 'th225bnd-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $fix = New-ThFixture -Root $root -Name 'bounded-fixture.ps1'
        $null = Start-FakeDaemon -PipeName (Get-DaemonPipeName -SessionId $sid) -Mode 'stall' -Requests 12

        $edits = 3
        $outs = @()
        for ($i = 1; $i -le $edits; $i++) {
            Add-Content -LiteralPath $fix -Value ('# nonce ' + [guid]::NewGuid().ToString('N')) -Encoding ascii
            $outs += (Invoke-ThEdit -ClientPath $script:TH_Client -DataRoot $root -SessionId $sid -Fixture $fix)
        }

        (Get-ThLogCount -DataRoot $root -Needle 'auto-relaunch: daemon launch fired') | Should -Be 0
        # Zero SUPPRESSED relaunches too: a suppressed attempt still means the stamp was burnt on an
        # earlier busy edit, which is the state that turned later busy edits into "start a new
        # session". Counting only fired relaunches would miss that.
        (Get-ThLogCount -DataRoot $root -Needle 'auto-relaunch suppressed') | Should -Be 0
        (Test-Path -LiteralPath (Join-Path $root ('session/' + $sid + '.relaunch'))) | Should -BeFalse
        # Every edit resolved to a truthful terminal status, and none advised a session restart.
        @($outs).Count | Should -Be $edits
        foreach ($o in $outs) {
            $o | Should -Match 'analysis did not complete'
            $o | Should -Not -Match 'Start a new session'
        }
    }
}

Describe 'Integration: Get-IntegrationDaemonLeak recognizes a daemon by DATA ROOT, not SessionId prefix (dispatch 000293)' -Skip:$script:SkipIntegration {
    # PROOF that the fix bites against the actual dispatch 000225 miss: a daemon whose
    # -SessionId is 'th225unr-*' was NEVER in the old hand-maintained prefix allowlist
    # (`^(pester|honor|scope|restart|incomplete|degraded|exhaust|unavail|ss-surface|pf|rl|
    # loop|bench|no-daemon|fmt)-`) and survived a full suite run undetected. Reverting
    # Get-IntegrationDaemonLeak to that allowlist and re-running case 1 alone turns it RED
    # (measured 2026-09-11, manual revert -- CI checks out shallow, so this is not encoded
    # as a git-show RED control per Hub Rule; see the outbox). Case 2 is the control: same
    # unlisted prefix, but a DataRoot that is NOT a suite-minted temp root must NOT be
    # flagged, proving the new gate is the data root and not "any pses-daemon.ps1 process".
    #
    # Every case uses a FAKE script merely NAMED pses-daemon.ps1 (accepting the same flags,
    # doing nothing but wait) so the census's command-line match fires without paying for
    # a real PSES child.
    #
    # THE FAKE LIVES UNTIL AfterAll STOPS IT (dispatch 000309, B1e item T1). It used to sleep
    # 60 s and exit, so a census slower than that reached it after it had gone and case 1 read
    # 0 for 1: B1d's first F2 (2026-10-22), when this host's WMI took about 3.6 s a process and
    # a census 72 to 98 s. Reproduced deterministically by holding a census's first
    # Win32_Process answer 90 s, never by waiting for slow WMI (see the dispatch's outbox). It
    # now reads its stdin to the end, and only this test host holds that pipe open: AfterAll
    # stops it, and a host that dies first closes the pipe and takes the fake with it, so it
    # cannot be left behind.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        $script:Db_FakeDir = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000293fake-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:Db_FakeDir | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:Db_FakeDir -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        $script:Db_FakeScript = Join-Path $script:Db_FakeDir 'pses-daemon.ps1'
        Set-Content -LiteralPath $script:Db_FakeScript -Encoding ASCII -Value @(
            'param($SessionId, $PsHost, $DataRoot, $SeverityThreshold, $DebounceMs, $IdleTtlMin, $PerFileCap)',
            '$in = [Console]::OpenStandardInput(); $buf = New-Object byte[] 64',
            'while ($in.Read($buf, 0, $buf.Length) -gt 0) { }'
        )
        $script:Db_Procs = New-Object System.Collections.ArrayList
        $script:Db_OtherRoots = New-Object System.Collections.ArrayList

        function Start-DbFakeDaemon {
            param([string]$SessionId, [string]$DataRoot)
            New-Item -ItemType Directory -Force -Path $DataRoot | Out-Null
            # A data root made outside this Describe's own psls-000293fake-* directory -- the control's
            # not-a-suite-root-* under the OS temp root -- is recorded, so AfterAll removes it (dispatch 000309, B1e).
            if (-not $DataRoot.StartsWith($script:Db_FakeDir, [System.StringComparison]::OrdinalIgnoreCase)) { [void]$script:Db_OtherRoots.Add($DataRoot) }
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                $script:Db_FakeScript, '-SessionId', $SessionId, '-PsHost', 'pwsh', '-DataRoot', $DataRoot,
                '-SeverityThreshold', 'Hint', '-DebounceMs', '150', '-IdleTtlMin', '30', '-PerFileCap', '20')
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardOutput.ReadLineAsync()
            $null = $p.StandardError.ReadLineAsync()
            Start-Sleep -Milliseconds 300
            [void]$script:Db_Procs.Add($p)
            return $p
        }
    }
    AfterAll {
        foreach ($p in $script:Db_Procs) {
            try { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } } catch { }
        }
        # RETRY, not one-shot (dispatch 000295 fix-forward) -- see Remove-PslsRootWithRetry's own
        # header for why a Stop-Process with no subsequent wait cannot be followed by a single
        # removal attempt.
        Remove-PslsRootWithRetry -Path $script:Db_FakeDir
        # THE CONTROL'S DATA ROOT IS REMOVED TOO (dispatch 000309, B1e). It sits directly under the OS temp
        # root, named not-a-suite-root-<8 hex> -- no psls* name, so no census or janitor ever sees it -- and
        # nothing removed it: fifty had accumulated in one host's default TEMP by 2026-10-23. The fake that
        # was handed it is stopped above.
        foreach ($root in @($script:Db_OtherRoots)) { Remove-PslsRootWithRetry -Path $root }
    }

    It 'finds a daemon whose SessionId prefix (th225unr-) was never in the old allowlist, via its DataRoot' {
        $sid = 'th225unr-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $dataRoot = Join-Path $script:Db_FakeDir 'case1'
        $fake = Start-DbFakeDaemon -SessionId $sid -DataRoot $dataRoot

        $found = @(Get-IntegrationDaemonLeak | Where-Object { $_.Id -eq $fake.Id })

        $found.Count | Should -Be 1 -Because 'the daemon-leak backstop must see a suite daemon by its DataRoot regardless of SessionId prefix'
        $found[0].SessionId | Should -Be $sid
        $found[0].DataRoot | Should -Be $dataRoot
    }

    It 'does NOT flag a pses-daemon.ps1-shaped process whose DataRoot is not a suite-minted temp root (control)' {
        $sid = 'th225unr-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $prodLikeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('not-a-suite-root-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $fake = Start-DbFakeDaemon -SessionId $sid -DataRoot $prodLikeRoot

        $found = @(Get-IntegrationDaemonLeak | Where-Object { $_.Id -eq $fake.Id })

        $found.Count | Should -Be 0 -Because 'a DataRoot that is not a suite-minted psls* temp root must never be treated as ours, even with an unlisted SessionId prefix'
    }

    It 'asks Windows for every PowerShell process''s command line in ONE Win32_Process query (dispatch 000309, T1)' -Skip:(-not $script:OnWindows) {
        # The census's cost must not grow with the number of pwsh and powershell processes: at
        # be1f38e it made one query per process (this It counts at least two there: this host and
        # the fake). Only the count is mocked; every query still reaches the real cmdlet, through
        # its CommandInfo -- Pester mocks the module-qualified name too, so CimCmdlets\Get-CimInstance
        # would call the mock again.
        $sid = 't1query-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $fake = Start-DbFakeDaemon -SessionId $sid -DataRoot (Join-Path $script:Db_FakeDir 'case3')
        $script:Db_RealGetCim = Get-Command -Name 'Get-CimInstance' -CommandType Cmdlet
        Mock Get-CimInstance { & $script:Db_RealGetCim @PesterBoundParameters }

        $found = @(Get-IntegrationDaemonLeak | Where-Object { $_.Id -eq $fake.Id })

        $found.Count | Should -Be 1 -Because 'the one query still finds the suite daemon by its DataRoot'
        $found[0].SessionId | Should -BeExactly $sid
        Should -Invoke Get-CimInstance -Times 1 -Exactly -Scope It -Because 'one census is one Win32_Process query, however many PowerShell processes are running'
    }
}

Describe 'Integration: the dispatch 000293 Describe leaves no data root behind under the OS temp root (dispatch 000309, B1e)' -Skip:$script:SkipIntegration {
    # The Describe above records every data root it makes outside its own psls-000293fake-* directory -- its
    # control's not-a-suite-root-* under the OS temp root, which no census or janitor ever sees -- and removes
    # each in its AfterAll. This runs after that AfterAll, so each recorded directory must be gone; without the
    # removal it stays, one more after every run.
    It 'every data root the dispatch 000293 Describe made outside its own directory is gone once that Describe has ended' {
        if ($null -eq $script:Db_OtherRoots) {
            Set-ItResult -Skipped -Because 'the dispatch 000293 Describe did not run in this invocation'
            return
        }
        @($script:Db_OtherRoots).Count | Should -Be 1 -Because 'its control makes exactly one such data root'
        foreach ($d in @($script:Db_OtherRoots)) { Test-Path -LiteralPath $d | Should -BeFalse -Because ($d + ' must be removed by that Describe''s AfterAll') }
    }
}

Describe 'Integration: Remove-StalePslsRoots janitor refuses everything except marker+dead-pid+old (dispatch 000295)' {
    # WHAT IS ON TRIAL. Remove-StalePslsRoots deletes a directory, so the interesting property is
    # NEGATIVE: what it REFUSES. Its four conditions (a parseable .psls-owner.json, a DEAD
    # ownerPid, an age past -MinAgeHours, a psls*-leafed name) are each a separate `continue`,
    # and a `continue` that silently stopped being reached is indistinguishable from a green
    # test -- so each of the three survivor guards carries its own MEASURED red control below.
    #
    # NEVER THE REAL TEMP ROOT. Every case lives inside a synthetic root passed as -TempRoot, so
    # the worst a bug in this block can do is delete its own fixtures. A test that swept
    # [IO.Path]::GetTempPath() would have the live fixtures of every other Describe in range,
    # and the ~1,000 pre-existing roots 000293 found are R29's hand sweep to deal with -- this
    # block must not be able to touch one.
    #
    # THE RED CONTROLS ARE IN-FILE MUTANTS, not a historical diff. 000293 reconstructed its
    # prior implementation from git because one existed; this code is new in this dispatch, so
    # there is nothing to check out. Each mutant is a copy of the shipped body with EXACTLY ONE
    # guard neutralized, run against a fresh root holding only that guard's case, asserting the
    # directory that survived the real janitor is GONE. Every mutant is called from exactly one
    # It, so a mutant can never be what a green assertion elsewhere measured.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')

        $script:Jn_Base = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-000295-jan-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:Jn_Base | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:Jn_Base -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'

        # A REAL dead pid: spawned, reaped, then PROVEN gone by the first It below. Never a
        # number assumed to be free -- the dead-pid arm would otherwise pass because Get-Process
        # missed a pid that was never a process at all, which is a different claim than "the
        # owner exited". Raw ProcessStartInfo, the idiom every other block in this file uses,
        # rather than Start-Process -WindowStyle: CreateNoWindow is honoured on all four legs
        # and -WindowStyle is a Windows concept this suite cannot verify on the POSIX legs.
        $jpsi = New-Object System.Diagnostics.ProcessStartInfo
        $jpsi.FileName = (Get-Process -Id $PID).Path
        $jpsi.UseShellExecute = $false
        $jpsi.CreateNoWindow = $true
        Add-ProcessArguments $jpsi @('-NoLogo', '-NoProfile', '-NonInteractive', '-Command', 'exit 0')
        $jproc = [System.Diagnostics.Process]::Start($jpsi)
        $script:Jn_DeadPid = $jproc.Id
        [void]$jproc.WaitForExit(60000)
        for ($i = 0; $i -lt 100 -and $null -ne (Get-Process -Id $script:Jn_DeadPid -ErrorAction SilentlyContinue); $i++) {
            Start-Sleep -Milliseconds 50
        }

        function New-JnCase {
            # One synthetic psls*-leafed case directory under $Parent, with or without a marker.
            param(
                [Parameter(Mandatory = $true)][string]$Parent,
                [Parameter(Mandatory = $true)][string]$Leaf,
                [switch]$NoMarker,
                [int]$OwnerPid = 0,
                [double]$AgeHours = 25
            )
            $d = Join-Path $Parent $Leaf
            New-Item -ItemType Directory -Force -Path $d | Out-Null
            if (-not $NoMarker) {
                $m = [ordered]@{
                    ownerPid  = $OwnerPid
                    runId     = 'jn-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
                    createdAt = (Get-Date).ToUniversalTime().AddHours(-$AgeHours).ToString('o')
                    mintedBy  = 'tests/PowerShellLsp.Integration.Tests.ps1 (dispatch 000295 synthetic case)'
                }
                Set-Content -LiteralPath (Join-Path $d '.psls-owner.json') -Encoding ascii -Force `
                    -Value ($m | ConvertTo-Json -Compress)
            }
            return $d
        }

        function New-JnRoot {
            # A fresh synthetic -TempRoot, so no two Its (or mutants) can see each other's cases.
            param([Parameter(Mandatory = $true)][string]$Tag)
            $r = Join-Path $script:Jn_Base ($Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            New-Item -ItemType Directory -Force -Path $r | Out-Null
            return $r
        }

        # ---- the three mutants: the shipped body, each missing exactly one guard -------------
        # Kept deliberately verbatim against Remove-StalePslsRoots except for the single named
        # omission, so what a red proves is that guard and not a rewrite.

        function Invoke-JnMutantNoLiveCheck {
            # OMITS: the live-owner guard (`if (Get-Process -Id $ownerPid) { continue }`).
            param([string]$TempRoot, [double]$MinAgeHours = 24)
            $acted = New-Object System.Collections.ArrayList
            foreach ($d in @(Get-ChildItem -LiteralPath $TempRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^psls' })) {
                $markerPath = Join-Path $d.FullName '.psls-owner.json'
                if (-not (Test-Path -LiteralPath $markerPath)) { continue }
                $marker = $null
                try { $marker = (Get-Content -LiteralPath $markerPath -Raw -ErrorAction Stop) | ConvertFrom-Json } catch { continue }
                if ($null -eq $marker) { continue }
                $ownerPid = 0
                try { $ownerPid = [int](Get-Prop $marker 'ownerPid') } catch { continue }
                if ($ownerPid -le 0) { continue }
                $createdAt = $null
                try { $createdAt = [datetime](Get-Prop $marker 'createdAt') } catch { continue }
                if (((Get-Date).ToUniversalTime() - $createdAt.ToUniversalTime()).TotalHours -lt $MinAgeHours) { continue }
                [void]$acted.Add($d.FullName)
                try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop } catch { }
            }
            return $acted.ToArray()
        }

        function Invoke-JnMutantNoMarkerCheck {
            # OMITS: the marker requirement entirely -- a BARE psls* GLOB, which is precisely the
            # pre-000295 behaviour Remove-StalePslsRoots' header forbids by name. With no marker
            # there is no pid and no createdAt to test, so this mutant deletes on the name alone.
            param([string]$TempRoot, [double]$MinAgeHours = 24)
            $acted = New-Object System.Collections.ArrayList
            foreach ($d in @(Get-ChildItem -LiteralPath $TempRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^psls' })) {
                [void]$acted.Add($d.FullName)
                try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop } catch { }
            }
            return $acted.ToArray()
        }

        function Invoke-JnMutantNoAgeCheck {
            # OMITS: the minimum-age guard (`if ($ageHours -lt $MinAgeHours) { continue }`).
            param([string]$TempRoot, [double]$MinAgeHours = 24)
            $acted = New-Object System.Collections.ArrayList
            foreach ($d in @(Get-ChildItem -LiteralPath $TempRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^psls' })) {
                $markerPath = Join-Path $d.FullName '.psls-owner.json'
                if (-not (Test-Path -LiteralPath $markerPath)) { continue }
                $marker = $null
                try { $marker = (Get-Content -LiteralPath $markerPath -Raw -ErrorAction Stop) | ConvertFrom-Json } catch { continue }
                if ($null -eq $marker) { continue }
                $ownerPid = 0
                try { $ownerPid = [int](Get-Prop $marker 'ownerPid') } catch { continue }
                if ($ownerPid -le 0) { continue }
                if ($null -ne (Get-Process -Id $ownerPid -ErrorAction SilentlyContinue)) { continue }
                [void]$acted.Add($d.FullName)
                try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop } catch { }
            }
            return $acted.ToArray()
        }
    }

    AfterAll {
        if ($script:Jn_Base -and (Test-Path -LiteralPath $script:Jn_Base)) {
            Remove-Item -LiteralPath $script:Jn_Base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'the reaped owner pid really is dead (this block cannot pass on a pid that was never alive)' {
        $script:Jn_DeadPid | Should -BeGreaterThan 0
        (Get-Process -Id $script:Jn_DeadPid -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
    }

    It 'deletes ONLY the marker+dead-pid+old root, and leaves the other three strictly alone' {
        $root = New-JnRoot -Tag 'main'
        $oldDead = New-JnCase -Parent $root -Leaf 'psls-red-old-dead' -OwnerPid $script:Jn_DeadPid -AgeHours 25
        $live = New-JnCase -Parent $root -Leaf 'psls-red-live' -OwnerPid $PID -AgeHours 25
        $noMarker = New-JnCase -Parent $root -Leaf 'psls-red-nomarker' -NoMarker
        $young = New-JnCase -Parent $root -Leaf 'psls-red-young' -OwnerPid $script:Jn_DeadPid -AgeHours 1

        $acted = @(Remove-StalePslsRoots -TempRoot $root -DryRun:$false)

        (Test-Path -LiteralPath $oldDead) | Should -BeFalse -Because 'marker + dead ownerPid + older than 24h is the ONLY deletable shape'
        (Test-Path -LiteralPath $live) | Should -BeTrue -Because 'a LIVE owner pid is refused regardless of age'
        (Test-Path -LiteralPath $noMarker) | Should -BeTrue -Because 'no .psls-owner.json means nothing proved ownership, so it is never touched'
        (Test-Path -LiteralPath $young) | Should -BeTrue -Because 'younger than -MinAgeHours is refused even with a dead owner'
        # The return value must agree with the disk, or "nothing was deleted" and "the report is
        # empty" would be indistinguishable.
        @($acted).Count | Should -Be 1
        @($acted)[0].Path | Should -BeExactly $oldDead
    }

    It 'DryRun is the default: it reports the deletable root and deletes NOTHING' {
        $root = New-JnRoot -Tag 'dry'
        $oldDead = New-JnCase -Parent $root -Leaf 'psls-red-old-dead' -OwnerPid $script:Jn_DeadPid -AgeHours 25

        $acted = @(Remove-StalePslsRoots -TempRoot $root)

        @($acted).Count | Should -Be 1 -Because 'the report is what makes a report-only invocation useful'
        (Test-Path -LiteralPath $oldDead) | Should -BeTrue -Because 'the DEFAULT must not delete'
    }

    It 'RED CONTROL -- without the live-pid guard, the LIVE-owner root is destroyed' {
        $root = New-JnRoot -Tag 'red-live'
        $live = New-JnCase -Parent $root -Leaf 'psls-red-live' -OwnerPid $PID -AgeHours 25

        (Test-Path -LiteralPath $live) | Should -BeTrue -Because 'the case must exist before the mutant runs, or the red is vacuous'
        $acted = @(Invoke-JnMutantNoLiveCheck -TempRoot $root)

        @($acted).Count | Should -Be 1
        (Test-Path -LiteralPath $live) | Should -BeFalse -Because 'the surviving-case guard IS the live-pid continue, not an accident of the fixture'
    }

    It 'RED CONTROL -- without the marker requirement, the UNMARKED root is destroyed' {
        $root = New-JnRoot -Tag 'red-nomarker'
        $noMarker = New-JnCase -Parent $root -Leaf 'psls-red-nomarker' -NoMarker

        (Test-Path -LiteralPath $noMarker) | Should -BeTrue -Because 'the case must exist before the mutant runs, or the red is vacuous'
        $acted = @(Invoke-JnMutantNoMarkerCheck -TempRoot $root)

        @($acted).Count | Should -Be 1
        (Test-Path -LiteralPath $noMarker) | Should -BeFalse -Because 'a bare psls* glob deletes what nothing claimed -- the exact pre-000295 hazard'
    }

    It 'RED CONTROL -- without the minimum-age guard, the ONE-HOUR-OLD root is destroyed' {
        $root = New-JnRoot -Tag 'red-young'
        $young = New-JnCase -Parent $root -Leaf 'psls-red-young' -OwnerPid $script:Jn_DeadPid -AgeHours 1

        (Test-Path -LiteralPath $young) | Should -BeTrue -Because 'the case must exist before the mutant runs, or the red is vacuous'
        $acted = @(Invoke-JnMutantNoAgeCheck -TempRoot $root)

        @($acted).Count | Should -Be 1
        (Test-Path -LiteralPath $young) | Should -BeFalse -Because 'the surviving-case guard IS the age continue'
    }

    It 'an UNPARSEABLE marker is refused, not treated as absent-and-deletable' {
        $root = New-JnRoot -Tag 'garbage'
        $bad = Join-Path $root 'psls-red-badjson'
        New-Item -ItemType Directory -Force -Path $bad | Out-Null
        Set-Content -LiteralPath (Join-Path $bad '.psls-owner.json') -Encoding ascii -Value 'this is not json {{{'

        $acted = @(Remove-StalePslsRoots -TempRoot $root -DryRun:$false)

        @($acted).Count | Should -Be 0
        (Test-Path -LiteralPath $bad) | Should -BeTrue -Because 'an unreadable marker must fail CLOSED, and must not abort the sweep either'
    }

    It 'a NON-psls leaf is invisible to the sweep even with a perfect marker' {
        $root = New-JnRoot -Tag 'leaf'
        $notOurs = New-JnCase -Parent $root -Leaf 'not-a-psls-root' -OwnerPid $script:Jn_DeadPid -AgeHours 99

        $acted = @(Remove-StalePslsRoots -TempRoot $root -DryRun:$false)

        @($acted).Count | Should -Be 0
        (Test-Path -LiteralPath $notOurs) | Should -BeTrue -Because 'the leaf pattern is a condition in its own right, not decoration'
    }
}

Describe 'Integration: suite-final daemon-leak backstop (dispatch 000078)' -Skip:$script:SkipIntegration {
    # The teardown guarantee + in-suite proof. After every daemon block's AfterAll has run its
    # info-independent per-session reap (Stop-IntegrationDaemon), sweep any STRAGGLER suite-owned
    # daemon -- one whose block AfterAll was somehow bypassed, or a leak carried over from a prior
    # interrupted run -- and PROVE zero remain, so a run cannot leave a daemon that contends the
    # next (the dispatch 000078 root cause). Verify-before-kill, scoped to processes whose command
    # line references pses-daemon.ps1 AND a suite-owned -SessionId: it can NEVER match a
    # co-developer's editor host or the operator's interactive shell (the 000078 hard line).
    # Placed LAST in the file so it runs after every daemon Describe.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
    }
    It 'leaves ZERO leaked suite-owned daemon processes (sweeps stragglers, verify-before-kill)' {
        $before = @(Get-IntegrationDaemonLeak)
        foreach ($d in $before) {
            # Verify-before-kill: the scanned pid must STILL be our daemon for that exact sid
            # (immune to PID reuse; never an editor/shell). Re-read the session file to also
            # retire its PSES child when resolvable; otherwise the next session-start reap does.
            if (Test-IsOurIntegrationDaemon -ProcessIdValue $d.Id -SessionId $d.SessionId) {
                try { Stop-Process -Id $d.Id -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        if ($before.Count -gt 0) { Start-Sleep -Milliseconds 800 }   # let the OS retire the killed processes
        $after = @(Get-IntegrationDaemonLeak)
        $after.Count | Should -Be 0 -Because ('no suite-owned daemon may survive a full run (dispatch 000078); swept ' +
            $before.Count + ', remaining sessions: ' + (($after | ForEach-Object { $_.SessionId }) -join ', '))
    }

    It 'leaves ZERO NET NEW psls* data-root directories under the OS temp root (dispatch 000295)' {
        # The DIRECTORY half of the backstop whose PROCESS half is the assertion above. 000293
        # found ~1,000 psls* temp dirs / ~11 GB accumulated on the dev machine because every
        # per-Describe data root was minted and nothing proved it was ever torn down.
        #
        # A SET DIFFERENCE against the census this file's FIRST BeforeAll took, never a bare
        # count and never a bare glob: a root that pre-dates this run belongs to R29's separate
        # hand sweep, and a co-tenant process minting its own root mid-run would fail a count
        # comparison while adding nothing of ours.
        # NO BASELINE, NO VERDICT. The census is taken by the FIRST Describe in this file, so a
        # filtered run that selects only this block has nothing to difference against. Saying so
        # by name beats the two silent alternatives: an unset baseline is @($null) -- Count 1,
        # holding $null -- which makes every pre-existing root look new and reddens an innocent
        # run, and defaulting it to @() would make the assertion trivially green instead.
        if (-not (Test-Path 'Variable:PreRootCensus295')) {
            Set-ItResult -Inconclusive -Because ('the suite-start directory census never ran, so there is no ' +
                'baseline to difference against; this arm is meaningful only in a full-file run')
            return
        }
        $afterRoots = @(Get-ChildItem -Path ([IO.Path]::GetTempPath()) -Directory -Filter 'psls*' -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty Name)
        # LONG-LIVED BY DESIGN: reused across runs, deliberately never torn down, and for that
        # same reason never given an ownership marker (Set-PslsOwnerMarker's header names this
        # set). A first run on a clean machine legitimately creates these, so a new one here is
        # not debris.
        $longLived = @(
            'psls-pester-data', 'psls-bench-data', 'psls-corpus-data', 'psls-corpus-test-data',
            'psls-sarifscan-test-data', 'psls-maxwait-test-data', 'psls-serveshim-data',
            'psls-posix-measure', 'psls-profile-sweep-scratch', 'psls-n1-000229-data',
            'psls-000039-data'
        )
        $preRoots = @($script:PreRootCensus295)
        $newRoots = @($afterRoots | Where-Object { $preRoots -notcontains $_ -and $longLived -notcontains $_ })
        # @() around the count. Under Windows PowerShell 5.1 a filtered result that matches
        # EXACTLY ONE item is a scalar string, whose .Count is $null -- and $null -eq 0 reports
        # as a PASS, so the one-leak case is exactly the case a bare .Count would hide.
        @($newRoots).Count | Should -Be 0 -Because ('a full run must leave no new psls* temp root behind (dispatch 000295); surviving: ' +
            (@($newRoots) -join ', '))
    }
}

Describe 'P1-2 DAEMON HALF -- the real round trip, one op of EACH KIND (dispatch 000289)' -Skip:$script:SkipIntegration {
    # WHAT THIS COVERS AND WHY IT DID NOT EXIST. Dispatch 000288 built the CLIENT half of the
    # query round trip -- scripts/lsp-query.ps1 driven against a canned pipe server -- after
    # discovering that the surface had never worked at all. The DAEMON half,
    # Invoke-SemanticQuery in pses-daemon.ps1 (document open, request send, response pump,
    # result shaping, against a REAL PSES), was exercised by nothing. This is that half.
    #
    # ONE OP OF EACH KIND, because the kinds take genuinely different paths through the
    # function: `position` and `document` resolve a file and tell PSES about it first, and
    # `query` skips BOTH -- no file resolution, no didOpen. A suite that exercised only the
    # position ops would leave the two branches that were restructured in 000288 untested.
    #
    # HOW THE DAEMON IS BROUGHT UP, which is the question 000288 left open. Its own probe never
    # got PSES up from a bare `pses-daemon.ps1` launch. The harness does three things a bare
    # launch does not, and all three are load-bearing:
    #   1. it points $env:CLAUDE_PLUGIN_DATA at a data root;
    #   2. it runs ensure-pses.ps1 and ensure-pssa.ps1 FIRST -- the idempotent, pin-keyed vendor
    #      steps that put PowerShellEditorServices and PSScriptAnalyzer in that data root at all;
    #   3. it launches through the REAL SessionStart hook (scripts/session-start.ps1), whose own
    #      header names those two as steps 1 and 2 of five, not by invoking the daemon directly.
    # A bare daemon launch skips the vendoring, so the bundle PSES starts from is simply absent.
    #
    # POSITIONS ARE DERIVED FROM THE FIXTURE TEXT, never written as literals. A test pinned to a
    # line number is a future false RED that teaches people to edit the assertion; here the
    # fixture and the position come from the same array of lines, so they cannot drift apart.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        $script:Q_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:Q_DataDir = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        New-Item -ItemType Directory -Force -Path $script:Q_DataDir | Out-Null
        $env:CLAUDE_PLUGIN_DATA = $script:Q_DataDir
        $script:Q_Sid = 'qdaemon-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:Q_Pipe = Get-DaemonPipeName -SessionId $script:Q_Sid

        # THE FIXTURE: purpose-made, small, and written from an array so every position below is
        # DERIVED from the same source the file is written from.
        $script:Q_Lines = @(
            'function Get-QueryFixtureAlpha {'
            '    param([int] $Value)'
            '    return ($Value + 1)'
            '}'
            ''
            'function Get-QueryFixtureBeta {'
            '    return (Get-QueryFixtureAlpha -Value 41)'
            '}'
            ''
        )
        $script:Q_File = Join-Path $script:Q_DataDir ('queryfixture-' + $script:Q_Sid + '.ps1')
        Set-Content -LiteralPath $script:Q_File -Value ($script:Q_Lines -join "`n") -Encoding ascii -Force

        # Derive the call site of Alpha inside Beta: 1-based line, 1-based column.
        $script:Q_CallLineIdx = -1
        for ($i = 0; $i -lt $script:Q_Lines.Count; $i++) {
            if ($script:Q_Lines[$i].Contains('return (Get-QueryFixtureAlpha')) { $script:Q_CallLineIdx = $i; break }
        }
        $script:Q_CallLine = $script:Q_CallLineIdx + 1
        $script:Q_CallCol = if ($script:Q_CallLineIdx -ge 0) {
            $script:Q_Lines[$script:Q_CallLineIdx].IndexOf('Get-QueryFixtureAlpha') + 1
        } else { 0 }
        # And the line the declaration is on, likewise derived -- the answer definition should give.
        $script:Q_DeclLine = 0
        for ($i = 0; $i -lt $script:Q_Lines.Count; $i++) {
            if ($script:Q_Lines[$i].StartsWith('function Get-QueryFixtureAlpha')) { $script:Q_DeclLine = $i + 1; break }
        }

        # Bring-up, exactly as the sibling integration blocks do it.
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Q_ScriptsDir 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Q_ScriptsDir 'ensure-pssa.ps1') 2>&1 | Out-Null
        Invoke-PluginHook -ScriptPath (Join-Path $script:Q_ScriptsDir 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:Q_Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:Q_DataDir | Out-Null

        # Readiness: the serve loop is answering AND a real request has completed. PSES itself
        # must additionally be READY before a query can be answered -- the session file says so.
        $script:Q_Ready = Wait-DaemonRequestReady -SessionId $script:Q_Sid -DataRoot $script:Q_DataDir -TimeoutMs 60000
        $sf = Join-Path $script:Q_DataDir ('session/' + $script:Q_Sid + '.json')
        $script:Q_PsesReady = $false
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 90000) {
            if (Test-Path -LiteralPath $sf) {
                $o = $null
                try { $o = Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json } catch { $o = $null }
                if ($null -ne $o -and [string](Get-Prop $o 'state') -eq 'ready') { $script:Q_PsesReady = $true; break }
            }
            Start-Sleep -Milliseconds 500
        }
    }
    AfterAll {
        [void](Stop-IntegrationDaemon -SessionId $script:Q_Sid -DataRoot $script:Q_DataDir)
        try { if (Test-Path -LiteralPath $script:Q_File) { Remove-Item -LiteralPath $script:Q_File -Force -ErrorAction SilentlyContinue } } catch { }
    }

    It 'the harness brought a REAL daemon up to ready, and the derived fixture positions are sane' {
        # The floor. Every assertion below is about a live PSES, so a block that silently failed
        # to bring one up would report a wall of green nothings.
        $script:Q_Ready | Should -BeTrue -Because 'the daemon must be serving before any query is sent'
        $script:Q_PsesReady | Should -BeTrue -Because 'a query cannot be answered until PSES itself is ready'
        $script:Q_CallLine | Should -BeGreaterThan 0
        $script:Q_CallCol | Should -BeGreaterThan 0
        $script:Q_DeclLine | Should -BeGreaterThan 0
        $script:Q_CallLine | Should -Not -Be $script:Q_DeclLine -Because 'the call and the declaration must be different lines for definition to prove anything'
    }

    It 'POSITION kind -- definition resolves the call site to the declaration, through a real PSES' {
        $resp = Invoke-DaemonRequest -PipeName $script:Q_Pipe -Request @{
            action = 'query'; op = 'definition'; file = $script:Q_File
            line = $script:Q_CallLine; col = $script:Q_CallCol
        }
        $resp | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $resp 'ok') | Should -BeTrue -Because ('definition failed: ' + [string](Get-Prop $resp 'error'))
        [string](Get-Prop $resp 'kind') | Should -BeExactly 'position'
        [int](Get-Prop $resp 'count') | Should -BeGreaterThan 0
        # The ANSWER, not merely a well-formed envelope: LSP is 0-based, the fixture is 1-based.
        $first = @(Get-Prop $resp 'results')[0]
        $range = Get-Prop $first 'range'
        $start = Get-Prop $range 'start'
        ([int](Get-Prop $start 'line') + 1) | Should -Be $script:Q_DeclLine
    }

    It 'DOCUMENT kind -- documentSymbol answers about the whole file and takes NO position' {
        $resp = Invoke-DaemonRequest -PipeName $script:Q_Pipe -Request @{
            action = 'query'; op = 'documentSymbol'; file = $script:Q_File
        }
        $resp | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $resp 'ok') | Should -BeTrue -Because ('documentSymbol failed: ' + [string](Get-Prop $resp 'error'))
        [string](Get-Prop $resp 'kind') | Should -BeExactly 'document'
        [int](Get-Prop $resp 'count') | Should -BeGreaterThan 0
        # It found the fixture's OWN symbols -- not just any symbols.
        $names = @(@(Get-Prop $resp 'results') | ForEach-Object { [string](Get-Prop $_ 'name') })
        @($names | Where-Object { $_ -like '*Get-QueryFixtureAlpha*' }).Count | Should -BeGreaterThan 0
        # ...and it needed no position: line/col were never sent and it still answered.
    }

    It 'QUERY kind -- workspaceSymbol skips file resolution ENTIRELY, proven with a path that does not exist' {
        # The sharpest available proof that the query kind takes a different path: hand it a file
        # that is NOT on disk. A position or document op answers 'file not found' for exactly this
        # input (asserted in the next case, so this is a discrimination and not a universal); the
        # query kind never looks, because workspace/symbol asks the SERVER and not a document.
        $ghost = Join-Path $script:Q_DataDir ('no-such-file-' + [guid]::NewGuid().ToString('N') + '.ps1')
        (Test-Path -LiteralPath $ghost) | Should -BeFalse
        $resp = Invoke-DaemonRequest -PipeName $script:Q_Pipe -Request @{
            action = 'query'; op = 'workspaceSymbol'; file = $ghost; query = 'Get-QueryFixture'
        }
        $resp | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $resp 'ok') | Should -BeTrue -Because ('workspaceSymbol failed: ' + [string](Get-Prop $resp 'error'))
        [string](Get-Prop $resp 'kind') | Should -BeExactly 'query'
    }

    It 'the OTHER direction -- a document-scoped op DOES refuse the same missing path' {
        # Without this the case above proves nothing: "did not complain" is only meaningful next
        # to something that does complain about the very same input.
        $ghost = Join-Path $script:Q_DataDir ('no-such-file-' + [guid]::NewGuid().ToString('N') + '.ps1')
        $resp = Invoke-DaemonRequest -PipeName $script:Q_Pipe -Request @{
            action = 'query'; op = 'documentSymbol'; file = $ghost
        }
        $resp | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $resp 'ok') | Should -BeFalse
        [string](Get-Prop $resp 'error') | Should -BeExactly 'file not found'
    }
}

Describe 'P1-2 DAEMON HALF -- what deleting the didOpen/didChange block actually does (dispatch 000289)' -Skip:$script:SkipIntegration {
    # THIS WAS CHARTERED AS A RED CONTROL AND IT IS NOT ONE. The 000289 charter predicted that
    # "a RED control that deletes the didOpen/didChange block must fail the two document-scoped
    # kinds and NOT the query kind". Built and MEASURED against a real PSES, that prediction is
    # FALSE, and the measurement is recorded here rather than the prediction:
    #
    #     under a mutant proved to have landed, on a daemon proved to be up:
    #         definition     -> 1 result   (still answers)
    #         documentSymbol -> 2 results  (still answers)
    #         workspaceSymbol-> ok         (untouched, as predicted)
    #
    # WHY, and it is a property of the design rather than a defect. Invoke-SemanticQuery reads the
    # document's text FROM DISK (`[System.IO.File]::ReadAllText`) and sends exactly that as the
    # didOpen payload. So for a file that exists on disk inside the workspace PSES has indexed,
    # didOpen carries NO information PSES does not already have, and removing it changes nothing.
    # didOpen is load-bearing for a buffer whose content differs from disk -- which this call path
    # never constructs, because it always reads disk.
    #
    # So this block is kept as a CHARACTERIZATION plus a regression guard, honestly labelled. It
    # asserts what the daemon actually does today; if the daemon ever starts depending on didOpen
    # for these ops, or stops answering them, this goes red and says so.
    #
    # The parts that DO discriminate live in the sibling block above: workspaceSymbol answers for
    # a path that does not exist while documentSymbol refuses the same input with 'file not found'.
    # That pair is a real discrimination and it is where the kind-branching is actually proven.
    #
    # The mutant is built by UNDOING the behaviour on a COPY of the shipped source, with the
    # substitution anchor asserted to occur exactly once -- never by reading history with
    # `git show <sha>:<path>`, which exits 128 under CI's shallow checkout (dispatch 000288).
    #
    # The anchor must span TWO lines: `if ($kind -ne 'query') {` appears twice in the function --
    # once guarding file resolution, once guarding the open -- and mutating the wrong one would
    # control something else entirely.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        $script:QR_ScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:QR_DataDir = if (-not [string]::IsNullOrWhiteSpace($env:PSLS_TEST_DATA_DIR)) {
            $env:PSLS_TEST_DATA_DIR
        } else {
            Join-Path ([System.IO.Path]::GetTempPath()) 'psls-pester-data'
        }
        $env:CLAUDE_PLUGIN_DATA = $script:QR_DataDir
        $script:QR_Root = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-p2red-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:QR_Scripts = Join-Path $script:QR_Root 'scripts'
        New-Item -ItemType Directory -Force -Path $script:QR_Root | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:QR_Root -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'
        # A VALID PLUGIN LAYOUT, not just scripts/. Measured the hard way: copying scripts/ alone
        # produces a daemon that reports version '0.0.0-unknown' (no .claude-plugin manifest to
        # resolve from) and whose PSES child EXITS DURING INIT. The mutant then "passed" the
        # document-scoped arm for the wrong reason -- PSES was never up -- which is a vacuous
        # control, and only the surviving-arm assertion caught it. Three directories are what the
        # daemon actually needs; the rest of the repo is not in its path.
        $pluginRoot = Split-Path -Parent $PSScriptRoot
        foreach ($d in @('scripts', 'rulesets', '.claude-plugin')) {
            $src = Join-Path $pluginRoot $d
            if (Test-Path -LiteralPath $src) {
                Copy-Item -LiteralPath $src -Destination (Join-Path $script:QR_Root $d) -Recurse -Force
            }
        }

        $script:QR_Daemon = Join-Path $script:QR_Scripts 'pses-daemon.ps1'
        $script:QR_Orig = Get-Content -LiteralPath $script:QR_Daemon -Raw
        $nl = if ($script:QR_Orig.Contains("`r`n")) { "`r`n" } else { "`n" }
        $script:QR_Anchor = "    if (`$kind -ne 'query') {" + $nl + "        `$text = ''"
        $script:QR_AnchorCount = ([regex]::Matches($script:QR_Orig, [regex]::Escape($script:QR_Anchor))).Count
        $script:QR_Mutated = $script:QR_Orig.Replace($script:QR_Anchor, "    if (`$false) {" + $nl + "        `$text = ''")
        Set-Content -LiteralPath $script:QR_Daemon -Value $script:QR_Mutated -Encoding utf8 -NoNewline

        $script:QR_Sid = 'qred-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:QR_Pipe = Get-DaemonPipeName -SessionId $script:QR_Sid
        $script:QR_Lines = @(
            'function Get-RedFixtureAlpha {'
            '    param([int] $Value)'
            '    return ($Value + 1)'
            '}'
            ''
            'function Get-RedFixtureBeta {'
            '    return (Get-RedFixtureAlpha -Value 41)'
            '}'
            ''
        )
        $script:QR_File = Join-Path $script:QR_DataDir ('redfixture-' + $script:QR_Sid + '.ps1')
        Set-Content -LiteralPath $script:QR_File -Value ($script:QR_Lines -join "`n") -Encoding ascii -Force
        $script:QR_CallIdx = -1
        for ($i = 0; $i -lt $script:QR_Lines.Count; $i++) {
            if ($script:QR_Lines[$i].Contains('return (Get-RedFixtureAlpha')) { $script:QR_CallIdx = $i; break }
        }
        $script:QR_CallLine = $script:QR_CallIdx + 1
        $script:QR_CallCol = if ($script:QR_CallIdx -ge 0) { $script:QR_Lines[$script:QR_CallIdx].IndexOf('Get-RedFixtureAlpha') + 1 } else { 0 }

        # Launch the MUTANT daemon from the copied tree, through the copied real hook. PSES and
        # PSSA are already vendored in the shared data root by the sibling block's ensure steps,
        # and both are idempotent, so this re-runs them for free rather than assuming.
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:QR_Scripts 'ensure-pses.ps1') 2>&1 | Out-Null
        & pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:QR_Scripts 'ensure-pssa.ps1') 2>&1 | Out-Null
        Invoke-PluginHook -ScriptPath (Join-Path $script:QR_Scripts 'session-start.ps1') `
            -StdinJson (@{ session_id = $script:QR_Sid } | ConvertTo-Json -Compress) `
            -ExtraArgs @('-PreferredHost', 'pwsh') -CapMs 60000 -DataRoot $script:QR_DataDir | Out-Null
        $script:QR_Ready = Wait-DaemonRequestReady -SessionId $script:QR_Sid -DataRoot $script:QR_DataDir -TimeoutMs 60000
        $sf = Join-Path $script:QR_DataDir ('session/' + $script:QR_Sid + '.json')
        $script:QR_PsesReady = $false
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 90000) {
            if (Test-Path -LiteralPath $sf) {
                $o = $null
                try { $o = Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json } catch { $o = $null }
                if ($null -ne $o -and [string](Get-Prop $o 'state') -eq 'ready') { $script:QR_PsesReady = $true; break }
            }
            Start-Sleep -Milliseconds 500
        }
    }
    AfterAll {
        [void](Stop-IntegrationDaemon -SessionId $script:QR_Sid -DataRoot $script:QR_DataDir)
        try { if (Test-Path -LiteralPath $script:QR_File) { Remove-Item -LiteralPath $script:QR_File -Force -ErrorAction SilentlyContinue } } catch { }
        # RETRY, not one-shot (dispatch 000295 fix-forward): QR_Root hosts the COPIED scripts/ the
        # mutant daemon actually ran from (a real pses-daemon.ps1 + PSES child), so Stop-
        # IntegrationDaemon's kill above is exactly the heavy-process-tree case Remove-
        # PslsRootWithRetry's own header describes -- see it for why a single Remove-Item
        # immediately after cannot be trusted on Windows.
        Remove-PslsRootWithRetry -Path $script:QR_Root
    }

    It 'the mutation anchor occurs EXACTLY ONCE, and the mutant LANDED and still parses' {
        $script:QR_AnchorCount | Should -Be 1 -Because 'a two-line anchor must pick the didOpen guard and not the file-resolution guard'
        $script:QR_Mutated | Should -Not -BeExactly $script:QR_Orig
        $script:QR_Mutated.Contains($script:QR_Anchor) | Should -BeFalse
        $errs = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script:QR_Daemon, [ref]$null, [ref]$errs)
        @($errs).Count | Should -Be 0
        # ...and the mutant really did come up, or nothing below means anything.
        $script:QR_Ready | Should -BeTrue
        $script:QR_PsesReady | Should -BeTrue
    }

    It 'the QUERY kind is UNTOUCHED by the mutation -- it never opened a document to begin with' {
        # The surviving arm. This is what makes the control narrow rather than a proof that a
        # broken file breaks everything.
        $resp = Invoke-DaemonRequest -PipeName $script:QR_Pipe -Request @{
            action = 'query'; op = 'workspaceSymbol'; file = ''; query = 'Get-RedFixture'
        }
        $resp | Should -Not -BeNullOrEmpty
        [bool](Get-Prop $resp 'ok') | Should -BeTrue -Because ('the query kind must survive the mutant: ' + [string](Get-Prop $resp 'error'))
        [string](Get-Prop $resp 'kind') | Should -BeExactly 'query'
    }

    It 'CHARACTERIZED: both document kinds still answer without didOpen, because the payload is read from disk' {
        $def = Invoke-DaemonRequest -PipeName $script:QR_Pipe -Request @{
            action = 'query'; op = 'definition'; file = $script:QR_File
            line = $script:QR_CallLine; col = $script:QR_CallCol
        }
        $doc = Invoke-DaemonRequest -PipeName $script:QR_Pipe -Request @{
            action = 'query'; op = 'documentSymbol'; file = $script:QR_File
        }
        $def | Should -Not -BeNullOrEmpty
        $doc | Should -Not -BeNullOrEmpty
        # "Lost its answer" is either a refusal or an empty result set -- PSES answers about a
        # document it was told about and about no other, and "nothing here" is a legitimate
        # answer shape the shipped code reports as count 0.
        $defCount = if ([bool](Get-Prop $def 'ok')) { [int](Get-Prop $def 'count') } else { 0 }
        $docCount = if ([bool](Get-Prop $doc 'ok')) { [int](Get-Prop $doc 'count') } else { 0 }
        # Asserted as MEASURED, not as PREDICTED. Non-vacuous in both directions: the sibling
        # block proves the shipped daemon answers these same two ops for this same shape of file,
        # so "still answers" here is a comparison and not a lone reading. If a future change makes
        # didOpen load-bearing for either op, or breaks either op outright, this goes red.
        $defCount | Should -BeGreaterThan 0 -Because 'PSES resolves definition from its workspace index, not only from an opened document'
        $docCount | Should -BeGreaterThan 0 -Because 'documentSymbol likewise answers for a file that is on disk in the indexed workspace'
    }
}

# ===========================================================================
# Managed mode: fail-closed on policy (dispatch 000299, W3-3)
# ===========================================================================
Describe 'Integration: managed mode fail-closed on policy (dispatch 000299, W3-3)' -Skip:$script:SkipIntegration {
    # The MEASURED RED CONTROL the dispatch's acceptance names explicitly: under `closed` with a
    # hash-mismatched policy, an edit resolves to the existing `unavailable` token; under `open`
    # with the SAME mismatch, it resolves exactly as it does today (fail-open, T4.2). Real
    # subprocess, real policy file, real sidecar. A deliberately BROKEN .ps1 plus a NO-DAEMON
    # session id (the dogfood block's own trick above) keeps every non-triggering case on the
    # in-process parser pre-pass -- no live PSES/daemon needed either way: `closed` never even
    # reaches Track B (Test-PolicyEnforcementFailClosed resolves before the parser pre-pass, let
    # alone the pipe connect), and `open`/unset reach it exactly as they do today.
    BeforeAll {
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/lib/lsp-common.ps1')
        . (Join-Path $PSScriptRoot 'Integration.Common.ps1')
        $script:PmScriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
        $script:PmData = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-pm-itg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $script:PmData | Out-Null
        Set-PslsOwnerMarker -DataRoot $script:PmData -MintingFile 'tests/PowerShellLsp.Integration.Tests.ps1'

        $script:PmBroken = Join-Path $script:PmData 'broken-fixture.ps1'
        "function Test-PmBroken {`n    Get-Process" | Set-Content -LiteralPath $script:PmBroken -Encoding ascii

        $script:PmPolicy = Join-Path $script:PmData 'org-policy.psd1'
        Set-Content -LiteralPath $script:PmPolicy -Encoding ascii -Value "@{ ExcludeRules = @('PSAvoidUsingWriteHost') }"
        # A sidecar declaring the WRONG digest -- a real, on-disk hash MISMATCH, not a simulated one.
        Set-Content -LiteralPath ($script:PmPolicy + '.sha256') -Encoding ascii -Value ('0' * 64)

        function Invoke-PolicyHook {
            # Instrumented the same shape every other collapsing hook in this file uses
            # (dispatch 000159 leg 1a; see PowerShellLsp.HookInstrumentation.Tests.ps1, which
            # mechanically scans this file for exactly this pattern): the caller reads the exit
            # code from $script:PmHookExit (set the instant WaitForExit confirms the process is
            # gone) and the stdout drain is bounded by the CALLER's cap, never a bare constant.
            param([hashtable]$ExtraEnv, [int]$CapMs = 15000)
            $stdin = (@{ session_id = ('no-daemon-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
                    tool_input = @{ file_path = $script:PmBroken }; cwd = $script:PmData } | ConvertTo-Json -Compress)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'pwsh'; $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:PmScriptsDir 'lsp-client.ps1'))
            $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $script:PmData
            if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
            $p = [System.Diagnostics.Process]::Start($psi)
            $stdoutTask = $p.StandardOutput.ReadToEndAsync()
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($stdin)
            $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $p.StandardInput.BaseStream.Flush()
            $p.StandardInput.Close()
            $script:PmHookExit = $null
            $swHook = [System.Diagnostics.Stopwatch]::StartNew()
            if (-not $p.WaitForExit($CapMs)) {
                try { $p.Kill($true) } catch { }
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'killed-at-cap' -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ScriptPath 'lsp-client.ps1' -DataRoot $script:PmData
                return ''
            }
            $script:PmHookExit = $p.ExitCode
            [void]$stdoutTask.Wait([Math]::Max(1500, $CapMs))
            if (-not $stdoutTask.IsCompleted) {
                $script:PslsHookOutcome = New-PluginHookOutcome -Reason 'stdout-read-timeout' -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath 'lsp-client.ps1' -DataRoot $script:PmData
                return ''
            }
            $hookReason = 'ok'
            if ([string]::IsNullOrEmpty($stdoutTask.Result)) { $hookReason = 'exited-empty-stdout' }
            $script:PslsHookOutcome = New-PluginHookOutcome -Reason $hookReason -CapMs $CapMs -ElapsedMs ([int]$swHook.ElapsedMilliseconds) -ExitCode $p.ExitCode -ScriptPath 'lsp-client.ps1' -DataRoot $script:PmData
            return $stdoutTask.Result
        }
    }
    AfterAll {
        [void](Save-IsolatedDataRootLog -DataRoot $script:PmData -Tag '000299-policy-fail-closed')
        Remove-Item -LiteralPath $script:PmData -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'MEASURED: CLOSED + a hash-mismatched policy resolves the edit to the unavailable banner' {
        $out = Invoke-PolicyHook -ExtraEnv @{
            CLAUDE_PLUGIN_OPTION_ORGPOLICY = $script:PmPolicy
            POWERSHELL_LSP_POLICY_MODE     = 'closed'
        }
        $script:PmHookExit | Should -Be 0
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $ctx | Should -Match 'unavailable'
        $ctx | Should -Match 'organization policy'
        $ctx | Should -Not -Match 'PowerShell editor services could not start' `
            -Because 'the reason text is NEW -- this is not the PSES-startup cause -- the token is not'
        $ctx | Should -Not -Match '\(parser\)' -Because 'closed resolves BEFORE the parser pre-pass runs -- this file was never checked'
    }

    It 'MEASURED (the paired control): OPEN + the SAME mismatch behaves exactly as today -- never the policy banner' {
        $out = Invoke-PolicyHook -ExtraEnv @{
            CLAUDE_PLUGIN_OPTION_ORGPOLICY = $script:PmPolicy
            POWERSHELL_LSP_POLICY_MODE     = 'open'
        }
        $script:PmHookExit | Should -Be 0
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $ctx | Should -Not -Match 'organization policy' -Because 'T4.2 fail-open is unchanged under open: a degraded policy never blocks the edit'
        $ctx | Should -Match '\(parser\)' -Because 'the edit proceeded to be checked, exactly as before this dispatch'
    }

    It 'the DEFAULT (POWERSHELL_LSP_POLICY_MODE unset) is BYTE-IDENTICAL to explicit open, on the same mismatch' {
        # "An installed host that sets no new variable must behave byte-identically" -- proven by
        # comparison, not by re-asserting the same string twice.
        $defOut = Invoke-PolicyHook -ExtraEnv @{ CLAUDE_PLUGIN_OPTION_ORGPOLICY = $script:PmPolicy }
        $defExit = $script:PmHookExit
        $openOut = Invoke-PolicyHook -ExtraEnv @{
            CLAUDE_PLUGIN_OPTION_ORGPOLICY = $script:PmPolicy
            POWERSHELL_LSP_POLICY_MODE     = 'open'
        }
        $openExit = $script:PmHookExit
        $defCtx = ($defOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $openCtx = ($openOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $defCtx | Should -BeExactly $openCtx
        $defExit | Should -Be $openExit
    }

    It 'CLOSED with the policy knob UNSET is NOT a trigger -- nothing configured, nothing to fail closed on' {
        $out = Invoke-PolicyHook -ExtraEnv @{ POWERSHELL_LSP_POLICY_MODE = 'closed' }
        $script:PmHookExit | Should -Be 0
        $ctx = ($out | ConvertFrom-Json).hookSpecificOutput.additionalContext
        $ctx | Should -Not -Match 'organization policy'
        $ctx | Should -Match '\(parser\)' -Because 'no policy was ever configured, so closed has nothing to validate and the edit proceeds'
    }
}
