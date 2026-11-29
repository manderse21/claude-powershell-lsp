#Requires -Version 5.1
# One installer at a time (dispatch 000316, leg ER4 -- enterprise-review finding ER-F06, owner
# rulings ER4-R2 to ER4-R4).
#
# WHAT IS UNDER TEST. Two first sessions on one data root both run scripts/ensure-pses.ps1 and
# scripts/ensure-pssa.ps1 before either marker exists. Before this leg ensure-pses named its
# download, its extraction directory and its backup from the version tag alone and deleted them
# on entry, and ensure-pssa deleted and re-filled the shared final directory -- with no lock, so
# each could destroy the other's staging or leave a half-replaced install. Each installer now
# takes an exclusive per-data-root file lock after its marker fast path, re-checks the marker
# once it holds it, and stages under per-process names.
#
# HOW. Every case below drives the SHIPPED installers as real child processes of this host, from
# an offline bundle directory (POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR) holding the two pinned
# artifacts, each pin-verified before use. The race is orchestrated from OUTSIDE the scripts --
# the installers carry no test hook, delay, variable or parameter for it (the charter's rule).
#
# RED CONTROL. This file, copied into the base tree (654f824) and run there, fails the cases
# that depend on the lock: three cold installers (an installer fails or the install does not
# verify), the orchestrated pair, and the held-lock bound (the base installs straight through a
# lock it does not know about). Measured on both local hosts; recorded in the dispatch 000316
# record. The staging recognisers below therefore know the base's names as well as the new ones.
#
# ASCII only (Windows PowerShell 5.1 reads UTF-8 without a BOM as Windows-1252).

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:ScriptsDir = Join-Path $script:RepoRoot 'scripts'
    . (Join-Path $script:ScriptsDir 'lib/lsp-common.ps1')
    . (Join-Path $PSScriptRoot 'Integration.Common.ps1')   # Set-PslsOwnerMarker, Remove-PslsRootWithRetry
    # The zip reader: System.IO.Compression.FileSystem on Windows PowerShell 5.1; on PowerShell 7 that
    # name is a facade over System.IO.Compression.ZipFile. Either may supply it on a given runtime.
    foreach ($asm in @('System.IO.Compression.FileSystem', 'System.IO.Compression.ZipFile')) {
        try { Add-Type -AssemblyName $asm -ErrorAction Stop } catch { }
    }

    # The child host is THIS host, so the file proves the installers on whichever interpreter
    # runs it -- Windows PowerShell 5.1 as well as PowerShell 7.
    $script:HostExe = (Get-Process -Id $PID).Path
    $script:Er4Children = New-Object System.Collections.ArrayList
    $script:Er4Roots = New-Object System.Collections.ArrayList
    $script:Er4Held = New-Object System.Collections.ArrayList

    function script:Read-Er4Pin {
        # A pinned literal read out of an installer WITHOUT running it (the doctor's own way).
        param([string]$Script, [string]$VarName)
        $src = Get-Content -LiteralPath (Join-Path $script:ScriptsDir $Script) -Raw
        $m = [regex]::Match($src, ('(?m)^\$' + [regex]::Escape($VarName) + "\s*=\s*'([^']+)'"))
        if (-not $m.Success) { throw ('no ' + $VarName + ' pin in ' + $Script) }
        return $m.Groups[1].Value
    }
    $script:PsesTag = Read-Er4Pin -Script 'ensure-pses.ps1' -VarName 'PsesTag'
    $script:PsesSha = Read-Er4Pin -Script 'ensure-pses.ps1' -VarName 'PsesSha256'
    $script:PssaVer = Read-Er4Pin -Script 'ensure-pssa.ps1' -VarName 'PssaVersion'
    $script:PssaSha = Read-Er4Pin -Script 'ensure-pssa.ps1' -VarName 'PssaSha256'

    function script:New-Er4Root {
        # A short, owner-marked data root under the OS temp directory, torn down in AfterAll.
        param([string]$Tag)
        $d = Join-Path ([System.IO.Path]::GetTempPath()) ('psls-er4-' + $Tag + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $d | Out-Null
        Set-PslsOwnerMarker -DataRoot $d -MintingFile 'tests/PowerShellLsp.InstallLock.Tests.ps1'
        [void]$script:Er4Roots.Add($d)
        return $d
    }

    # THE OFFLINE SOURCE. Both pinned artifacts, copied into a bundle directory this file owns.
    # Taken, in order, from an artifact bundle the caller configured, from the CI leg's pinned
    # .nupkg cache, or downloaded once from the installers' own URLs -- and in every case
    # verified against the pin before a single installer runs, so a wrong byte here fails the
    # setup loudly instead of being read later as the installers' fault. Every installer child
    # below is offline: it reads only this directory.
    $script:Er4Bundle = New-Er4Root -Tag 'bundle'
    $wanted = @(
        @{ Name = (Get-PinnedArtifactFileName -Component 'pses' -Version $script:PsesTag); Sha = $script:PsesSha
            Cache = ''
            Url = ('https://github.com/PowerShell/PowerShellEditorServices/releases/download/' + $script:PsesTag + '/PowerShellEditorServices.zip') },
        @{ Name = (Get-PinnedArtifactFileName -Component 'pssa' -Version $script:PssaVer); Sha = $script:PssaSha
            Cache = ('PSScriptAnalyzer-' + $script:PssaVer + '-' + $script:PssaSha + '.nupkg')
            Url = ('https://www.powershellgallery.com/api/v2/package/PSScriptAnalyzer/' + $script:PssaVer) }
    )
    foreach ($w in $wanted) {
        $dest = Join-Path $script:Er4Bundle $w.Name
        $candidates = @()
        if (-not [string]::IsNullOrWhiteSpace($env:POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR)) {
            $candidates += (Join-Path $env:POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR $w.Name)
        }
        if (-not [string]::IsNullOrWhiteSpace($w.Cache) -and -not [string]::IsNullOrWhiteSpace($env:POWERSHELL_LSP_PSSA_CACHE)) {
            $candidates += (Join-Path $env:POWERSHELL_LSP_PSSA_CACHE $w.Cache)
        }
        foreach ($c in $candidates) {
            if ((Test-Path -LiteralPath $c -PathType Leaf) -and (Test-PinnedFileHash -Path $c -ExpectedSha256 $w.Sha)) {
                Copy-Item -LiteralPath $c -Destination $dest -Force
                break
            }
        }
        if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $prevProgress = $ProgressPreference
            $ProgressPreference = 'SilentlyContinue'
            try { Invoke-WebRequest -Uri $w.Url -OutFile $dest -UseBasicParsing } finally { $ProgressPreference = $prevProgress }
        }
        if (-not (Test-PinnedFileHash -Path $dest -ExpectedSha256 $w.Sha)) {
            throw ('the offline source for ' + $w.Name + ' does not match its pin; refusing to test with it')
        }
    }

    function script:Start-Er4Installer {
        # Start one shipped installer as a child process against $DataRoot, offline from the
        # bundle. Its temp directory is private (under the root), which is where ensure-pssa
        # staged before this leg -- so the base's staging is observable too.
        param([string]$Component, [string]$DataRoot, [string]$ScriptsDir = $script:ScriptsDir)
        $tmp = Join-Path $DataRoot 'tmp'
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:HostExe
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            (Join-Path $ScriptsDir ('ensure-' + $Component + '.ps1')))
        foreach ($n in @('POWERSHELL_LSP_ARTIFACT_MIRROR_BASE', 'POWERSHELL_LSP_PSSA_CACHE')) {
            if ($psi.EnvironmentVariables.ContainsKey($n)) { $psi.EnvironmentVariables.Remove($n) }
        }
        $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot
        $psi.EnvironmentVariables['POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR'] = $script:Er4Bundle
        foreach ($n in @('TEMP', 'TMP', 'TMPDIR')) { $psi.EnvironmentVariables[$n] = $tmp }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $p = [System.Diagnostics.Process]::Start($psi)
        [void]$script:Er4Children.Add($p)
        return [pscustomobject]@{
            Process = $p; Clock = $clock; Component = $Component; DataRoot = $DataRoot
            Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync()
        }
    }

    function script:Wait-Er4Installer {
        param($Run, [int]$TimeoutMs = 300000)
        $done = $Run.Process.WaitForExit($TimeoutMs)
        if (-not $done) {
            try { $Run.Process.Kill() } catch { }
            [void]$Run.Process.WaitForExit(15000)
        }
        $Run.Clock.Stop()
        [void]$Run.Out.Wait(5000)
        [void]$Run.Err.Wait(5000)
        $code = -999
        if ($done) { $code = $Run.Process.ExitCode }
        return [pscustomobject]@{
            TimedOut = (-not $done); ExitCode = $code; ElapsedMs = [long]$Run.Clock.ElapsedMilliseconds
            Out = [string]$Run.Out.Result; Err = [string]$Run.Err.Result
        }
    }

    function script:Get-Er4Log {
        param([string]$Component, [string]$DataRoot)
        $p = Join-Path (Join-Path $DataRoot 'logs') ('ensure-' + $Component + '.log')
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return '' }
        return [System.IO.File]::ReadAllText($p)
    }

    function script:Get-Er4Count {
        param([string]$Text, [string]$Pattern)
        return @([regex]::Matches($Text, $Pattern)).Count
    }

    function script:Get-Er4StagingItem {
        # Staging an installer of $Component has on disk under $DataRoot: the per-process names of
        # this leg and the names before it (the base's fixed PSES names; ensure-pssa's temp-dir
        # staging, which Start-Er4Installer makes private to the root). -Extracting narrows it to
        # an extraction in progress: PSES's extraction directory, or a PSSA staging directory
        # that holds its 'expand' directory.
        param([string]$Component, [string]$DataRoot, [switch]$Extracting)
        $found = @()
        $top = @(Get-ChildItem -LiteralPath $DataRoot -Force -ErrorAction SilentlyContinue)
        if ($Component -eq 'pses') {
            foreach ($i in $top) {
                $isExtract = ($i.PSIsContainer -and ($i.Name -cmatch '^pses-stage-[0-9a-f]{8}$' -or $i.Name -cmatch '^pses-extract-'))
                $isOther = ($i.Name -cmatch '^pses-stage-[0-9a-f]{8}\.zip$' -or $i.Name -cmatch '^pses-old-[0-9a-f]{8}$' -or
                    $i.Name -cmatch '^pses-v[0-9][^\\/]*\.zip$' -or $i.Name -cmatch '^PowerShellEditorServices\.old-')
                if ($isExtract -or (-not $Extracting -and $isOther)) { $found += $i.FullName }
            }
        } else {
            $dirs = @($top | Where-Object { $_.PSIsContainer -and $_.Name -cmatch '^pssa-stage-[0-9a-f]{8}$' })
            $tmp = Join-Path $DataRoot 'tmp'
            if (Test-Path -LiteralPath $tmp) {
                $dirs += @(Get-ChildItem -LiteralPath $tmp -Directory -Force -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -cmatch '^pssa-[0-9a-f]{32}$' })
            }
            foreach ($d in $dirs) {
                if ($Extracting -and -not (Test-Path -LiteralPath (Join-Path $d.FullName 'expand'))) { continue }
                $found += $d.FullName
            }
        }
        return @($found)
    }

    function script:Get-Er4ZipFiles {
        # path (relative, '/') -> "length:sha256" for every FILE entry of an archive under
        # $Prefix, minus top-level names in $Skip. Read from the archive itself, not from any
        # extraction, so it is an independent account of what the install must contain.
        param([string]$Archive, [string]$Prefix = '', [string[]]$Skip = @())
        $map = @{}
        $z = [System.IO.Compression.ZipFile]::OpenRead($Archive)
        try {
            foreach ($e in $z.Entries) {
                $name = $e.FullName.Replace('\', '/')
                if ($name.EndsWith('/')) { continue }
                if (-not $name.StartsWith($Prefix, [System.StringComparison]::Ordinal)) { continue }
                $rel = $name.Substring($Prefix.Length)
                $first = $rel.Split('/')[0]
                if ($Skip -contains $first -or ($rel.IndexOf('/') -lt 0 -and $rel.EndsWith('.nuspec'))) { continue }
                $s = $e.Open()
                try {
                    $sha = [System.Security.Cryptography.SHA256]::Create()
                    $h = [BitConverter]::ToString($sha.ComputeHash($s)).Replace('-', '')
                } finally { $s.Dispose() }
                $map[$rel] = ([string]$e.Length + ':' + $h)
            }
        } finally { $z.Dispose() }
        return $map
    }

    function script:Get-Er4TreeFiles {
        param([string]$Dir)
        $map = @{}
        $root = (Get-Item -LiteralPath $Dir).FullName.TrimEnd('\', '/')
        foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force)) {
            $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
            $map[$rel] = ([string]$f.Length + ':' + (Get-FileHash -Algorithm SHA256 -LiteralPath $f.FullName).Hash)
        }
        return $map
    }

    function script:Get-Er4InstallProblem {
        # The install is VERIFIED when this returns nothing: the installer's own fast-path facts
        # (marker; PSES's start script; PSSA importable at the pinned version in a fresh process,
        # the way ensure-pssa itself tests it), and every file of the pinned archive's module
        # present byte for byte with nothing extra.
        param([string]$Component, [string]$DataRoot)
        $problems = @()
        if ($Component -eq 'pses') {
            $install = Join-Path (Join-Path $DataRoot 'PowerShellEditorServices') 'PowerShellEditorServices'
            if (-not (Test-Path -LiteralPath (Join-Path $DataRoot ('pses-' + $script:PsesTag + '.ok')))) { $problems += 'marker missing' }
            if (-not (Test-Path -LiteralPath (Join-Path $install 'Start-EditorServices.ps1'))) { return @($problems + 'start script missing') }
            $want = Get-Er4ZipFiles -Archive (Join-Path $script:Er4Bundle (Get-PinnedArtifactFileName -Component 'pses' -Version $script:PsesTag)) -Prefix 'PowerShellEditorServices/'
            $have = Get-Er4TreeFiles -Dir $install
        } else {
            $install = Join-Path (Join-Path (Join-Path $DataRoot 'modules') 'PSScriptAnalyzer') $script:PssaVer
            if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $DataRoot 'modules') ('.pssa-' + $script:PssaVer + '.ok')))) { $problems += 'marker missing' }
            $psd1 = Join-Path $install 'PSScriptAnalyzer.psd1'
            if (-not (Test-Path -LiteralPath $psd1)) { return @($problems + 'manifest missing') }
            # Importability in a CHILD process: loading the vendored module here would lock its
            # assemblies into the test host and the data root could not be removed afterwards.
            $probe = Join-Path (Join-Path $DataRoot 'tmp') 'import-probe.ps1'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $probe) | Out-Null
            Set-Content -LiteralPath $probe -Encoding ascii -Value @(
                'param([string]$Manifest, [string]$Version)',
                '$ErrorActionPreference = ''Stop''',
                'try { $m = Import-Module $Manifest -Force -PassThru } catch { exit 3 }',
                'if ($null -eq (Get-Command Invoke-ScriptAnalyzer -ErrorAction SilentlyContinue)) { exit 4 }',
                'if ([string]$m.Version -ne $Version) { exit 5 }',
                'exit 0')
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:HostExe
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $probe, '-Manifest', $psd1, '-Version', $script:PssaVer)
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:Er4Children.Add($p)
            if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { }; $problems += 'import probe timed out' }
            elseif ($p.ExitCode -ne 0) { $problems += ('not importable at the pin (probe exit ' + $p.ExitCode + ')') }
            $want = Get-Er4ZipFiles -Archive (Join-Path $script:Er4Bundle (Get-PinnedArtifactFileName -Component 'pssa' -Version $script:PssaVer)) `
                -Skip @('_rels', 'package', '[Content_Types].xml')
            $have = Get-Er4TreeFiles -Dir $install
        }
        foreach ($k in @($want.Keys)) {
            if (-not $have.ContainsKey($k)) { $problems += ('missing ' + $k) }
            elseif ($have[$k] -ne $want[$k]) { $problems += ('differs ' + $k) }
        }
        foreach ($k in @($have.Keys)) { if (-not $want.ContainsKey($k)) { $problems += ('extra ' + $k) } }
        if ($want.Count -lt 10) { $problems += ('the archive account is implausibly small (' + $want.Count + ' files)') }
        return @($problems)
    }

    function script:Get-Er4InstalledAnything {
        # What an installer that must install NOTHING could have left: its marker, its install
        # directory, its staging.
        param([string]$Component, [string]$DataRoot)
        $left = @()
        if ($Component -eq 'pses') {
            foreach ($n in @(('pses-' + $script:PsesTag + '.ok'), 'PowerShellEditorServices')) {
                if (Test-Path -LiteralPath (Join-Path $DataRoot $n)) { $left += $n }
            }
        } else {
            $mods = Join-Path $DataRoot 'modules'
            foreach ($n in @(('.pssa-' + $script:PssaVer + '.ok'), 'PSScriptAnalyzer')) {
                if (Test-Path -LiteralPath (Join-Path $mods $n)) { $left += ('modules/' + $n) }
            }
        }
        return @($left + @(Get-Er4StagingItem -Component $Component -DataRoot $DataRoot))
    }

    function script:Get-Er4LockPath {
        # Spelled here rather than read from Get-InstallLockPath so this file still runs -- and
        # fails for the right reason -- in the base tree, which has no such function.
        param([string]$Component, [string]$DataRoot)
        return (Join-Path $DataRoot ($Component + '-install.lock'))
    }

    function script:Lock-Er4File {
        # Hold the lock file the way an installer would, from THIS process.
        param([string]$Path)
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        [void]$script:Er4Held.Add($fs)
        return $fs
    }
}

AfterAll {
    # Stop exactly the children this file started, prove each is gone, then remove the roots.
    foreach ($p in @($script:Er4Children)) {
        try {
            if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(15000) }
        } catch { }
    }
    foreach ($fs in @($script:Er4Held)) { try { $fs.Dispose() } catch { } }
    foreach ($r in @($script:Er4Roots)) { if ($r) { Remove-PslsRootWithRetry -Path $r } }
}

Describe 'ER4 lock-helpers: the install lock primitive (dispatch 000316)' {
    BeforeAll { $script:HelperRoot = New-Er4Root -Tag 'helper' }

    It 'names one lock file per component directly under the data root, and bounds the wait at 180 s' {
        Get-InstallLockPath -DataRoot $script:HelperRoot -Component 'pses' |
            Should -BeExactly (Join-Path $script:HelperRoot 'pses-install.lock')
        Get-InstallLockPath -DataRoot $script:HelperRoot -Component 'pssa' |
            Should -BeExactly (Join-Path $script:HelperRoot 'pssa-install.lock')
        Get-InstallLockWaitMs | Should -Be 180000
    }
    It 'a second taker of a held lock waits, then gives up at its bound and says why' {
        $path = Join-Path $script:HelperRoot 'held.lock'
        $first = Enter-InstallLock -Path $path -TimeoutMs 1000
        try {
            $first.Acquired | Should -BeTrue
            $first.Waited | Should -BeFalse
            $second = Enter-InstallLock -Path $path -TimeoutMs 1500 -PollMs 100
            $second.Acquired | Should -BeFalse
            $second.Stream | Should -BeNullOrEmpty
            $second.Waited | Should -BeTrue
            $second.WaitedMs | Should -BeGreaterOrEqual 1400
            $second.WaitedMs | Should -BeLessThan 6000
            $second.Error | Should -Match 'still held it when the wait reached its bound of 1500 ms'
        } finally { Exit-InstallLock -Lock $first }
    }
    It 'a waiter takes the lock once another PROCESS holding it exits' {
        $path = Join-Path $script:HelperRoot 'cross.lock'
        $ready = Join-Path $script:HelperRoot 'holder.ready'
        $holder = Join-Path $script:HelperRoot 'holder.ps1'
        Set-Content -LiteralPath $holder -Encoding ascii -Value @(
            'param([string]$Path, [string]$Ready)',
            '$fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)',
            'Set-Content -LiteralPath $Ready -Value ''held'' -Encoding ascii',
            '[System.Threading.Thread]::Sleep(1500)',
            'exit 0')
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:HostExe
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $holder, '-Path', $path, '-Ready', $ready)
        $p = [System.Diagnostics.Process]::Start($psi)
        [void]$script:Er4Children.Add($p)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $ready) -and $sw.ElapsedMilliseconds -lt 60000 -and -not $p.HasExited) { Start-Sleep -Milliseconds 50 }
        Test-Path -LiteralPath $ready | Should -BeTrue -Because 'the holder must hold the lock before the waiter starts'
        $got = Enter-InstallLock -Path $path -TimeoutMs 60000 -PollMs 100
        try {
            $got.Acquired | Should -BeTrue
            $got.Waited | Should -BeTrue -Because 'the other process held it when the waiter arrived'
        } finally { Exit-InstallLock -Lock $got }
        $p.WaitForExit(15000) | Should -BeTrue
        Get-Process -Id $p.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
    It 'a lock file that cannot be opened at all fails at once -- it is not waited out' {
        $path = Join-Path (Join-Path $script:HelperRoot 'no-such-dir') 'x.lock'
        $r = Enter-InstallLock -Path $path -TimeoutMs 60000
        $r.Acquired | Should -BeFalse
        $r.WaitedMs | Should -BeLessThan 5000
        $r.Error | Should -Match 'could not be opened'
    }
    It 'release is idempotent and never deletes the lock file' {
        $path = Join-Path $script:HelperRoot 'release.lock'
        $l = Enter-InstallLock -Path $path -TimeoutMs 1000
        $l.Acquired | Should -BeTrue
        Exit-InstallLock -Lock $l
        Exit-InstallLock -Lock $l
        Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
        $again = Enter-InstallLock -Path $path -TimeoutMs 1000
        try { $again.Acquired | Should -BeTrue; $again.Waited | Should -BeFalse } finally { Exit-InstallLock -Lock $again }
    }
}

Describe 'ER4 lock-concurrency: three cold installers on one empty data root (dispatch 000316)' {
    It 'three cold <Component> installers started together all exit 0, exactly one installs, the others waited and found the marker, and the install verifies' -ForEach @(
        @{ Component = 'pses'; Starts = 'Bootstrapping PSES '; Done = 'PSES bootstrap complete \(source: bundle\)' },
        @{ Component = 'pssa'; Starts = 'vendoring PSScriptAnalyzer '; Done = 'vendored at .*\(source: bundle\)' }
    ) {
        $root = New-Er4Root -Tag ('c3' + $Component)
        $runs = @(1..3 | ForEach-Object { Start-Er4Installer -Component $Component -DataRoot $root })
        $results = @($runs | ForEach-Object { Wait-Er4Installer -Run $_ })
        foreach ($r in $results) {
            $r.TimedOut | Should -BeFalse
            $r.ExitCode | Should -Be 0 -Because ('every installer must succeed; stderr: ' + $r.Err)
        }
        $log = Get-Er4Log -Component $Component -DataRoot $root
        Get-Er4Count -Text $log -Pattern ([regex]::Escape($Starts)) | Should -Be 1 -Because 'exactly one installer installs'
        Get-Er4Count -Text $log -Pattern $Done | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 2 -Because 'the other two waited'
        Get-Er4Count -Text $log -Pattern 'marker found under the install lock' | Should -Be 2 -Because 'and found the marker'
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
        @(Get-Er4StagingItem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty -Because 'no staging survives a clean install'
    }
}

Describe 'ER4 lock-pair: a second installer started when the first one''s staging appears (dispatch 000316)' {
    It 'the orchestrated <Component> pair ends clean: both exit 0, the second waited and found the marker, and the install verifies' -ForEach @(
        @{ Component = 'pses' },
        @{ Component = 'pssa' }
    ) {
        # THE ORCHESTRATION, from outside the scripts: the second process starts the moment the
        # first one's extraction is under way -- PSES's extraction directory, or PSSA's staging
        # directory holding its 'expand' directory. Before the lock the second process then
        # deleted (PSES) or re-filled (PSSA) what the first was using.
        $root = New-Er4Root -Tag ('pr' + $Component)
        $a = Start-Er4Installer -Component $Component -DataRoot $root
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (@(Get-Er4StagingItem -Component $Component -DataRoot $root -Extracting).Count -eq 0 -and
            -not $a.Process.HasExited -and $sw.ElapsedMilliseconds -lt 120000) { Start-Sleep -Milliseconds 10 }
        @(Get-Er4StagingItem -Component $Component -DataRoot $root -Extracting).Count | Should -BeGreaterThan 0 -Because 'the trigger must have fired while the first installer was extracting'
        $b = Start-Er4Installer -Component $Component -DataRoot $root
        $ra = Wait-Er4Installer -Run $a
        $rb = Wait-Er4Installer -Run $b
        $ra.ExitCode | Should -Be 0 -Because ('the first installer; stderr: ' + $ra.Err)
        $rb.ExitCode | Should -Be 0 -Because ('the second installer; stderr: ' + $rb.Err)
        $log = Get-Er4Log -Component $Component -DataRoot $root
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'marker found under the install lock' | Should -Be 1
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
        @(Get-Er4StagingItem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
    }
}

Describe 'ER4 lock-recovery: an installer stopped mid-staging leaves nothing the next run cannot recover from (dispatch 000316)' {
    It 'after a <Component> installer is stopped mid-extraction, the next run completes, the leftovers are gone, and the install verifies' -ForEach @(
        @{ Component = 'pses' },
        @{ Component = 'pssa' }
    ) {
        $root = New-Er4Root -Tag ('rc' + $Component)
        $a = Start-Er4Installer -Component $Component -DataRoot $root
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (@(Get-Er4StagingItem -Component $Component -DataRoot $root -Extracting).Count -eq 0 -and
            -not $a.Process.HasExited -and $sw.ElapsedMilliseconds -lt 120000) { Start-Sleep -Milliseconds 10 }
        $a.Process.HasExited | Should -BeFalse -Because 'the installer must be stopped while it is still staging'
        # Stop exactly the process this test started, and prove it is gone.
        $a.Process.Kill()
        $a.Process.WaitForExit(30000) | Should -BeTrue
        Get-Process -Id $a.Process.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        $leftovers = @(Get-Er4StagingItem -Component $Component -DataRoot $root)
        $leftovers.Count | Should -BeGreaterThan 0 -Because 'a stop mid-staging must leave staging behind, or this case proves nothing'
        @(Get-Er4InstalledAnything -Component $Component -DataRoot $root | Where-Object { $_ -match '\.ok$' }) |
            Should -BeNullOrEmpty -Because 'the stopped installer never reached its marker'

        $r = Wait-Er4Installer -Run (Start-Er4Installer -Component $Component -DataRoot $root)
        $r.ExitCode | Should -Be 0 -Because ('the next run must complete; stderr: ' + $r.Err)
        foreach ($l in $leftovers) { Test-Path -LiteralPath $l | Should -BeFalse -Because ($l + ' must be gone') }
        @(Get-Er4StagingItem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
        $log = Get-Er4Log -Component $Component -DataRoot $root
        foreach ($l in $leftovers) {
            $log | Should -Match ('removed staging a stopped installer left behind: ' + [regex]::Escape((Split-Path -Leaf $l)))
        }
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
    }
}

Describe 'ER4 lock-bound: an installer never proceeds unlocked (dispatch 000316)' {
    It 'with each lock held past the bound, both installers fail with exit 1 within the bound, name the lock, and install nothing' {
        # Both installers at once, each against its own held lock, so the bound is paid once.
        $cases = @()
        foreach ($c in @('pses', 'pssa')) {
            $root = New-Er4Root -Tag ('bd' + $c)
            $lockPath = Get-Er4LockPath -Component $c -DataRoot $root
            $held = Lock-Er4File -Path $lockPath
            $cases += [pscustomobject]@{ Component = $c; Root = $root; Lock = $lockPath; Held = $held
                Run = (Start-Er4Installer -Component $c -DataRoot $root) }
        }
        try {
            foreach ($k in $cases) {
                $r = Wait-Er4Installer -Run $k.Run -TimeoutMs 300000
                $r.TimedOut | Should -BeFalse
                $r.ExitCode | Should -Be 1 -Because ('a held lock must fail the ' + $k.Component + ' installer the way it already fails')
                $r.ElapsedMs | Should -BeGreaterOrEqual 179000 -Because 'it waits out the whole bound before giving up'
                $r.ElapsedMs | Should -BeLessThan 225000 -Because 'and gives up within the bound (plus process start-up)'
                $r.Err | Should -Match ([regex]::Escape($k.Lock)) -Because 'the failure names the lock'
                Get-Er4Log -Component $k.Component -DataRoot $k.Root | Should -Match ('install lock ' + [regex]::Escape($k.Lock) + ' not acquired')
                @(Get-Er4InstalledAnything -Component $k.Component -DataRoot $k.Root) | Should -BeNullOrEmpty -Because 'nothing may be installed or staged'
            }
        } finally {
            foreach ($k in $cases) { try { $k.Held.Dispose() } catch { } }
        }
    }
}

Describe 'ER4 lock-control: with the marker present the lock is never created or touched (dispatch 000316)' {
    It 'an installed <Component> root: no lock file appears, and a lock held elsewhere does not delay the fast path' -ForEach @(
        @{ Component = 'pses' },
        @{ Component = 'pssa' }
    ) {
        $root = New-Er4Root -Tag ('ct' + $Component)
        (Wait-Er4Installer -Run (Start-Er4Installer -Component $Component -DataRoot $root)).ExitCode | Should -Be 0
        $lockPath = Get-Er4LockPath -Component $Component -DataRoot $root
        if (Test-Path -LiteralPath $lockPath) { Remove-Item -LiteralPath $lockPath -Force }

        $r1 = Wait-Er4Installer -Run (Start-Er4Installer -Component $Component -DataRoot $root)
        $r1.ExitCode | Should -Be 0
        Test-Path -LiteralPath $lockPath | Should -BeFalse -Because 'the marker fast path creates no lock file'

        # Not touched either: with the lock HELD by this process, an installer that so much as
        # opened it would wait out the 180 s bound. The fast path returns at once.
        $held = Lock-Er4File -Path $lockPath
        try {
            $r2 = Wait-Er4Installer -Run (Start-Er4Installer -Component $Component -DataRoot $root) -TimeoutMs 120000
            $r2.TimedOut | Should -BeFalse
            $r2.ExitCode | Should -Be 0
            $r2.ElapsedMs | Should -BeLessThan 60000
        } finally { $held.Dispose() }
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
    }
}
