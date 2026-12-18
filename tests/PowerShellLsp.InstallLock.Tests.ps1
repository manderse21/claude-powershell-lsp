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
# The orchestrated pair (lock-pair) runs each of its two installers, unchanged, under a driver
# that stands in for a command or two the installer calls, so that "the second waited for the
# first" is arranged and not won by whichever process happens to be faster (dispatch 000321).
# The three cold installers (lock-concurrency) run under the same driver: the one that takes the
# lock is held until the other two have found it held (dispatch 000327). The driver counts a wait
# only where Enter-InstallLock asked about the lock file again (lock-driver; dispatch 000327,
# amendment REL4-RC1).
#
# RED CONTROL. This file, copied into the base tree (654f824) and run there, fails the cases
# that depend on the lock: three cold installers (an installer fails, or the install does not
# verify, or -- since dispatch 000327 holds the one that takes the lock -- all three extract at
# once: there, on both local hosts, one PSES installer failed and the three PSScriptAnalyzer
# installers all extracted), the orchestrated pair, and the held-lock bound (the base installs
# straight through a lock it does not know about). Measured on both local hosts; recorded in the
# dispatch 000316 and 000327 records. The staging recognisers below therefore know the base's
# names as well as the new ones.
#
# OFFLINE (dispatch 000332, ruling REL8-R1). The file-level setup fetches each pinned artifact that no configured
# bundle or cache holds. When that fetch fails because the network fails -- a name that does not resolve, a
# connection that cannot be made, a timeout, told by exception type and status -- every test in the file is
# reported SKIPPED with one reason that names the artifact and the error, where one DNS error used to fail all 40
# (dispatch 000330's first F2). Anything else still fails every test, as before: a pin mismatch, a missing pin, an
# HTTP error, a TLS failure, and a configured copy that does not match its pin, which the network cannot excuse.
# THE SHAPE: Pester cannot mark a file's tests skipped from a failed file-level BeforeAll, so that setup records the
# reason instead of throwing; each Describe's BeforeEach skips its tests with it (Set-ItResult -Skipped -Because);
# and the Describe setups that start installers or child processes return at once. The fetch stays in the run
# phase, so it happens only when this file's tests are to run, at the moment they run.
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

    function script:Get-Er4NetworkFailure {
        # Ruling REL8-R1 (dispatch 000332): the network's failure, described, or '' when the failure is anything else.
        # The network's failure is one of three, told by exception type and status along the exception chain, never by
        # message text: a name that does not resolve, a connection that cannot be made, a timeout. An HTTP error
        # status, a TLS or certificate failure, a file that cannot be written are not the network's.
        param([System.Exception]$Exception)
        $kind = ''
        for ($e = $Exception; $null -ne $e -and $kind -eq ''; $e = $e.InnerException) {
            if ($e -is [System.Net.WebException]) {
                $st = [string]$e.Status
                if ($st -eq 'NameResolutionFailure' -or $st -eq 'ProxyNameResolutionFailure') { $kind = 'name resolution' }
                elseif ($st -eq 'ConnectFailure') { $kind = 'connection' }
                elseif ($st -eq 'Timeout') { $kind = 'timeout' }
            } elseif ($e -is [System.Net.Sockets.SocketException]) {
                $code = [string]$e.SocketErrorCode
                if (@('HostNotFound', 'TryAgain', 'NoData') -contains $code) { $kind = 'name resolution' }
                elseif (@('ConnectionRefused', 'NetworkUnreachable', 'HostUnreachable', 'NetworkDown') -contains $code) { $kind = 'connection' }
                elseif ($code -eq 'TimedOut') { $kind = 'timeout' }
            } elseif ($e -is [System.TimeoutException]) { $kind = 'timeout' }
        }
        if ($kind -eq '') { return '' }
        return ($kind + ': ' + $Exception.GetType().FullName + ': ' + $Exception.Message)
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
    # THE NETWORK ARM (dispatch 000332, ruling REL8-R1). A fetch that fails because the network fails is recorded, not
    # thrown, and every test below is then skipped with the record as its reason (each Describe's BeforeEach). It is
    # recorded only where no configured copy of that artifact failed its pin: a mismatched copy is a pin failure
    # whatever the network does, and the original error is thrown, as before. Every other failure throws, as before.
    $script:Er4Offline = ''
    $er4Unfetched = @()
    foreach ($w in $wanted) {
        $dest = Join-Path $script:Er4Bundle $w.Name
        $candidates = @()
        if (-not [string]::IsNullOrWhiteSpace($env:POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR)) {
            $candidates += (Join-Path $env:POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR $w.Name)
        }
        if (-not [string]::IsNullOrWhiteSpace($w.Cache) -and -not [string]::IsNullOrWhiteSpace($env:POWERSHELL_LSP_PSSA_CACHE)) {
            $candidates += (Join-Path $env:POWERSHELL_LSP_PSSA_CACHE $w.Cache)
        }
        $mismatched = 0
        foreach ($c in $candidates) {
            if (-not (Test-Path -LiteralPath $c -PathType Leaf)) { continue }
            if (Test-PinnedFileHash -Path $c -ExpectedSha256 $w.Sha) {
                Copy-Item -LiteralPath $c -Destination $dest -Force
                break
            }
            $mismatched++
        }
        if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $prevProgress = $ProgressPreference
            $ProgressPreference = 'SilentlyContinue'
            try { Invoke-WebRequest -Uri $w.Url -OutFile $dest -UseBasicParsing }
            catch {
                $net = Get-Er4NetworkFailure -Exception $_.Exception
                if ($net -eq '' -or $mismatched -gt 0) { throw }
                $er4Unfetched += ($w.Name + ' from ' + $w.Url + ' (' + $net + ')')
                continue
            }
            finally { $ProgressPreference = $prevProgress }
        }
        if (-not (Test-PinnedFileHash -Path $dest -ExpectedSha256 $w.Sha)) {
            throw ('the offline source for ' + $w.Name + ' does not match its pin; refusing to test with it')
        }
    }
    if ($er4Unfetched.Count -gt 0) {
        $script:Er4Offline = ('the network failed while fetching the pinned artifact ' + ($er4Unfetched -join ' and the pinned artifact ') +
            ', and no configured bundle or cache held it')
        Write-Host ('InstallLock: every test in this file is skipped, because ' + $script:Er4Offline)
    }

    function script:Get-Er4PairDir {
        # Where the lock-pair driver of $DataRoot lives, and the files its two installers and the test meet through.
        param([string]$DataRoot)
        return (Join-Path $DataRoot 'pair')
    }

    function script:New-Er4PairDriver {
        # THE LOCK-PAIR DRIVER (dispatch 000321). It runs one shipped installer, unchanged, with '&' -- as the
        # gallery-fallback pin tests' driver does -- and stands in for commands that installer calls: a function
        # beats the command of the same name, and one defined here is visible inside the installer.
        #   Expand-Archive, for both: the real extraction, which then does not return at once.
        #     The FIRST installer writes 'first-extracted' and stays there until the test writes 'go': still
        #     extracting, and still holding the lock if it took one, for as long as the test wants. (A test run
        #     that died leaves it 5 minutes.)
        #     The SECOND gets there only where no lock held it back. It writes 'second-extracted' and stays until the
        #     first one's module file is in the final directory, 60 s at most. What it does next is to clear that
        #     directory, and so it takes the module away from a PSScriptAnalyzer installer that has yet to import it.
        #     With the installers from before the lock (654f824) the outcome then failed every time it was run;
        #     PSES's two mostly fail earlier, over the download and the extraction directory, whose names were fixed
        #     then. Today's stage under names of their own, so a broken lock can leave the outcome clean; the checks
        #     that the second one waited fail all the same.
        #   Test-Path, for the second: the real one, which writes 'second-waiting' the SECOND time Enter-InstallLock
        #     asks about the installer's lock file. Enter-InstallLock asks before each attempt to open it, so its second
        #     question means its first attempt found the lock held: the installer is waiting for it. Only its questions
        #     count (dispatch 000327, amendment REL4-RC1): on Linux and macOS the installer that creates the lock file
        #     asks about it once more, from Set-OwnerOnlyMode before its chmod, and that is the lock's holder, not a
        #     waiter -- counted, it failed the three cold installers on every non-Windows host. Every question about the
        #     lock file is logged, one line naming the function that asked, to '<role>-asked'.
        # THE THREE COLD INSTALLERS (dispatch 000327) run under the same driver as 'c1', 'c2' and 'c3', started
        # together. Each is held where the first one of the pair is -- the one that takes the lock extracts, writes
        # '<role>-extracted' and stays there until the test writes 'go' -- and each writes '<role>-waiting' where the
        # second one of the pair writes 'second-waiting'.
        # The driver exits as the installer would under -File: its exit code, 1 for an error that ends it, else 0.
        # (For an installer that sets $ErrorActionPreference to Stop, as both do: the 'try' below would also end one
        # that means to go on after an error.)
        param([string]$DataRoot)
        $dir = Get-Er4PairDir -DataRoot $DataRoot
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $driver = Join-Path $dir 'pair-driver.ps1'
        if (Test-Path -LiteralPath $driver) { return $driver }
        Set-Content -LiteralPath $driver -Encoding ascii -Value @'
param([string]$PairRole, [string]$PairInstaller, [string]$PairDir, [string]$PairLockName, [string]$PairFinalFile)
function Expand-Archive {
    param([string]$LiteralPath, [string]$DestinationPath, [switch]$Force)
    Microsoft.PowerShell.Archive\Expand-Archive @PSBoundParameters
    $pairClock = [System.Diagnostics.Stopwatch]::StartNew()
    if ($PairRole -eq 'second') {
        [System.IO.File]::WriteAllText((Join-Path $PairDir 'second-extracted'), $PairRole)
        while (-not [System.IO.File]::Exists($PairFinalFile) -and $pairClock.ElapsedMilliseconds -lt 60000) { [System.Threading.Thread]::Sleep(5) }
        return
    }
    [System.IO.File]::WriteAllText((Join-Path $PairDir ($PairRole + '-extracted')), $PairRole)
    while (-not [System.IO.File]::Exists((Join-Path $PairDir 'go')) -and $pairClock.ElapsedMilliseconds -lt 300000) {
        [System.Threading.Thread]::Sleep(20)
    }
}
if ($PairRole -ne 'first') {
    $global:PairLockAsked = 0
    function Test-Path {
        # No param block: $args carries every argument on exactly as the installer gave it, named ones included.
        if (@($args | Where-Object { ([string]$_).EndsWith($PairLockName, [System.StringComparison]::Ordinal) }).Count -gt 0) {
            # Frame 0 is this stand-in; frame 1 is the function that asked.
            $pairAsker = [string]@(Get-PSCallStack)[1].FunctionName
            [System.IO.File]::AppendAllText((Join-Path $PairDir ($PairRole + '-asked')), ($pairAsker + "`n"))
            if ($pairAsker -eq 'Enter-InstallLock') {
                $global:PairLockAsked++
                if ($global:PairLockAsked -eq 2) { [System.IO.File]::WriteAllText((Join-Path $PairDir ($PairRole + '-waiting')), $PairRole) }
            }
        }
        Microsoft.PowerShell.Management\Test-Path @args
    }
}
$global:LASTEXITCODE = 0
try { & $PairInstaller; $pairOk = $? } catch { [Console]::Error.WriteLine([string]$_); exit 1 }
if ($pairOk) { exit 0 }
exit $global:LASTEXITCODE
'@
        return $driver
    }

    function script:Start-Er4Installer {
        # Start one shipped installer as a child process against $DataRoot, offline from the
        # bundle. Its temp directory is private (under the root), which is where ensure-pssa
        # staged before this leg -- so the base's staging is observable too. -Pair runs it, unchanged,
        # under the lock-pair driver (New-Er4PairDriver) as that pair's 'first' or 'second' installer, or as
        # one of the three cold installers ('c1', 'c2', 'c3').
        param([string]$Component, [string]$DataRoot, [string]$ScriptsDir = $script:ScriptsDir, [ValidateSet('', 'first', 'second', 'c1', 'c2', 'c3')][string]$Pair = '')
        $tmp = Join-Path $DataRoot 'tmp'
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:HostExe
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $installer = Join-Path $ScriptsDir ('ensure-' + $Component + '.ps1')
        $run = @($installer)
        if ($Pair) {
            $final = Join-Path $DataRoot 'PowerShellEditorServices/PowerShellEditorServices/Start-EditorServices.ps1'
            if ($Component -eq 'pssa') { $final = Join-Path $DataRoot ('modules/PSScriptAnalyzer/' + $script:PssaVer + '/PSScriptAnalyzer.psd1') }
            $run = @((New-Er4PairDriver -DataRoot $DataRoot), '-PairRole', $Pair, '-PairInstaller', $installer,
                '-PairDir', (Get-Er4PairDir -DataRoot $DataRoot), '-PairLockName', ($Component + '-install.lock'), '-PairFinalFile', $final)
        }
        Add-ProcessArguments $psi (@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File') + $run)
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
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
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
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
    It 'three cold <Component> installers started together all exit 0, exactly one installs, the others waited and found the marker, and the install verifies' -ForEach @(
        @{ Component = 'pses'; Starts = 'Bootstrapping PSES '; Done = 'PSES bootstrap complete \(source: bundle\)' },
        @{ Component = 'pssa'; Starts = 'vendoring PSScriptAnalyzer '; Done = 'vendored at .*\(source: bundle\)' }
    ) {
        # THE OVERLAP IS ARRANGED, NOT HOPED FOR (dispatch 000327). The three used to be started together and left to
        # it, and the test failed whenever one of them started only after another had finished (on a loaded host a
        # cold start can take longer than a whole install): the late one found the marker, took the lock-free fast
        # path, and never waited. Now each runs, unchanged, under the lock-pair driver (New-Er4PairDriver): the one
        # that takes the lock is held in its extraction until the other two have found the lock held -- the facts
        # the driver records -- and only then does the test let it go on. Every wait is on such a fact (or on every
        # installer having ended), never on time.
        $root = New-Er4Root -Tag ('c3' + $Component)
        $pairDir = Get-Er4PairDir -DataRoot $root
        $roles = @('c1', 'c2', 'c3')
        $runs = @($roles | ForEach-Object { Start-Er4Installer -Component $Component -DataRoot $root -Pair $_ })
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ((@($roles | Where-Object { Test-Path -LiteralPath (Join-Path $pairDir ($_ + '-extracted')) }).Count -lt 1 -or
                @($roles | Where-Object { Test-Path -LiteralPath (Join-Path $pairDir ($_ + '-waiting')) }).Count -lt 2) -and
            @($runs | Where-Object { -not $_.Process.HasExited }).Count -gt 0 -and $sw.ElapsedMilliseconds -lt 120000) { Start-Sleep -Milliseconds 10 }
        Set-Content -LiteralPath (Join-Path $pairDir 'go') -Value 'go' -Encoding ascii
        $results = @($runs | ForEach-Object { Wait-Er4Installer -Run $_ })
        # A FAILED INSTALLER LEAVES ITS RECORD (dispatch 000327, review S1 of the successor run). On a loaded Windows
        # PowerShell 5.1 host one PSES installer once exited 1 here with a sharing violation inside its own install steps
        # (scripts/ensure-pses.ps1, the catch of its install try), and the AfterAll then removed the log that said how far
        # it had got. So before any assertion: the component's log and the files the driver wrote, to the output. This
        # prints only; it asserts and retries nothing.
        if (@($results | Where-Object { $_.TimedOut -or $_.ExitCode -ne 0 }).Count -gt 0) {
            Write-Host ('[three cold installers] ' + $Component + ': an installer failed; the driver wrote: ' +
                ((@(Get-ChildItem -LiteralPath $pairDir -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) | Sort-Object) -join ', '))
            Write-Host ('[three cold installers] ' + $Component + ': its log:' + [Environment]::NewLine + (Get-Er4Log -Component $Component -DataRoot $root))
        }
        foreach ($r in $results) {
            $r.TimedOut | Should -BeFalse
            $r.ExitCode | Should -Be 0 -Because ('every installer must succeed; stderr: ' + $r.Err)
        }
        # The overlap the test exists for, as the driver recorded it: one installer extracted, holding the lock, while
        # each of the other two found the lock held.
        $extracted = @($roles | Where-Object { Test-Path -LiteralPath (Join-Path $pairDir ($_ + '-extracted')) })
        $waiting = @($roles | Where-Object { Test-Path -LiteralPath (Join-Path $pairDir ($_ + '-waiting')) })
        $extracted.Count | Should -Be 1 -Because 'exactly one installer extracts, under the driver, which holds it there'
        $waiting.Count | Should -Be 2 -Because 'the driver must have seen each of the other two find the lock held'
        $waiting | Should -Not -Contain $extracted[0] -Because 'the one that extracted held the lock; it never waited for it'
        $log = Get-Er4Log -Component $Component -DataRoot $root
        Get-Er4Count -Text $log -Pattern ([regex]::Escape($Starts)) | Should -Be 1 -Because 'exactly one installer installs'
        Get-Er4Count -Text $log -Pattern $Done | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 2 -Because 'the other two waited'
        Get-Er4Count -Text $log -Pattern 'marker found under the install lock' | Should -Be 2 -Because 'and found the marker'
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
        @(Get-Er4StagingItem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty -Because 'no staging survives a clean install'
    }
}

Describe 'ER4 lock-driver: the driver records a wait only where Enter-InstallLock asked again (dispatch 000327)' {
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
    # WHY (dispatch 000327, amendment REL4-RC1). The three cold installers above failed on every Linux, macOS and
    # container host -- 'Expected 2 ... but got 3' at their count of waiters -- because the driver's Test-Path stand-in
    # counted every question about the lock file, and there the installer that creates the lock file asks about it once
    # more: Enter-InstallLock contains the new file (Set-ContainedFileMode), and Set-OwnerOnlyMode tests the path before
    # its chmod. The lock's holder was recorded as a waiter. The stand-in now counts Enter-InstallLock's own questions
    # only, and logs who asked each one. These two cases pin that on every host: a stand-in installer runs the
    # library's own Enter-InstallLock under the driver, with Test-OnWindows answering $false, so that Windows takes the
    # Linux and macOS path as well (there it changes nothing).
    BeforeAll {
        function script:New-Er4DriverInstaller {
            # A stand-in for ensure-pses.ps1, run by the driver: it takes and lets go of its data root's pses lock the way
            # the installer does, through the library's Enter-InstallLock. Exit 3 when it could not take the lock.
            param([string]$DataRoot)
            $dir = Join-Path $DataRoot 'standin'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $lib = (Join-Path $script:ScriptsDir 'lib/lsp-common.ps1').Replace("'", "''")
            Set-Content -LiteralPath (Join-Path $dir 'ensure-pses.ps1') -Encoding ascii -Value @(
                '$ErrorActionPreference = ''Stop''',
                (". '" + $lib + "'"),
                '# From here on the library takes its Linux and macOS path, on every host.',
                'function Test-OnWindows { return $false }',
                '$l = Enter-InstallLock -Path (Get-InstallLockPath -DataRoot $env:CLAUDE_PLUGIN_DATA -Component ''pses'') -TimeoutMs 60000 -PollMs 50',
                'if (-not $l.Acquired) { [Console]::Error.WriteLine($l.Error); exit 3 }',
                'Exit-InstallLock -Lock $l',
                'exit 0')
            return $dir
        }
    }

    It 'the installer that creates the lock file asks about it again, and the driver records no wait for it' {
        $root = New-Er4Root -Tag 'drvh'
        $pairDir = Get-Er4PairDir -DataRoot $root
        $r = Wait-Er4Installer -Run (Start-Er4Installer -Component 'pses' -DataRoot $root -ScriptsDir (New-Er4DriverInstaller -DataRoot $root) -Pair 'c1') -TimeoutMs 120000
        $r.TimedOut | Should -BeFalse
        $r.ExitCode | Should -Be 0 -Because ('the stand-in installer takes the lock and lets it go; stderr: ' + $r.Err)
        Test-Path -LiteralPath (Join-Path $pairDir 'c1-waiting') | Should -BeFalse -Because 'the installer that took the lock at once never waited for it'
        # The question the driver must not count was asked: without it this case would pass having shown nothing.
        (@([System.IO.File]::ReadAllLines((Join-Path $pairDir 'c1-asked'))) -join ',') |
            Should -BeExactly 'Enter-InstallLock,Set-OwnerOnlyMode' -Because 'the holder asks before it opens the lock file, and again in Set-OwnerOnlyMode once it has created it'
    }

    It 'an installer that finds the lock held is recorded as waiting, and takes the lock once it is let go' {
        $root = New-Er4Root -Tag 'drvw'
        $pairDir = Get-Er4PairDir -DataRoot $root
        $held = Lock-Er4File -Path (Get-Er4LockPath -Component 'pses' -DataRoot $root)
        try {
            $run = Start-Er4Installer -Component 'pses' -DataRoot $root -ScriptsDir (New-Er4DriverInstaller -DataRoot $root) -Pair 'c1'
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-Path -LiteralPath (Join-Path $pairDir 'c1-waiting')) -and -not $run.Process.HasExited -and
                $sw.ElapsedMilliseconds -lt 60000) { Start-Sleep -Milliseconds 10 }
        } finally { $held.Dispose() }
        $r = Wait-Er4Installer -Run $run -TimeoutMs 120000
        $r.TimedOut | Should -BeFalse
        $r.ExitCode | Should -Be 0 -Because ('the stand-in installer takes the lock once this test lets it go; stderr: ' + $r.Err)
        Test-Path -LiteralPath (Join-Path $pairDir 'c1-waiting') | Should -BeTrue -Because 'its first attempt found the lock held'
        $asked = @([System.IO.File]::ReadAllLines((Join-Path $pairDir 'c1-asked')))
        $asked.Count | Should -BeGreaterOrEqual 2
        @($asked | Where-Object { $_ -cne 'Enter-InstallLock' }) | Should -BeNullOrEmpty -Because 'an installer that found the lock file there never contains it'
    }
}

Describe 'ER4 lock-pair: a second installer started when the first one''s staging appears (dispatch 000316)' {
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
    It 'the orchestrated <Component> pair ends clean: both exit 0, the second waited and found the marker, and the install verifies' -ForEach @(
        @{ Component = 'pses' },
        @{ Component = 'pssa' }
    ) {
        # THE ORCHESTRATION, from outside the scripts: the second process starts the moment the
        # first one's extraction is under way -- PSES's extraction directory, or PSSA's staging
        # directory holding its 'expand' directory. Before the lock the second process then
        # deleted (PSES) or re-filled (PSSA) what the first was using.
        # THE FIRST ONE THEN WAITS FOR THE SECOND (dispatch 000321): its extraction does not end until the
        # second has found the lock held -- or, where no lock holds it, has extracted too and is about to run into
        # the first (New-Er4PairDriver), or has ended. This used to be a race between the second one's start-up and
        # what was left of the first one's work -- the whole PSES install takes about two seconds -- and on a loaded
        # host the second arrived at a finished install, took the lock-free fast path, and never waited.
        $root = New-Er4Root -Tag ('pr' + $Component)
        $pairDir = Get-Er4PairDir -DataRoot $root
        $a = Start-Er4Installer -Component $Component -DataRoot $root -Pair 'first'
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (@(Get-Er4StagingItem -Component $Component -DataRoot $root -Extracting).Count -eq 0 -and
            -not $a.Process.HasExited -and $sw.ElapsedMilliseconds -lt 120000) { Start-Sleep -Milliseconds 10 }
        @(Get-Er4StagingItem -Component $Component -DataRoot $root -Extracting).Count | Should -BeGreaterThan 0 -Because 'the trigger must have fired while the first installer was extracting'
        $b = Start-Er4Installer -Component $Component -DataRoot $root -Pair 'second'
        $sw.Restart()
        while (-not (Test-Path -LiteralPath (Join-Path $pairDir 'second-waiting')) -and
            -not (Test-Path -LiteralPath (Join-Path $pairDir 'second-extracted')) -and
            -not $b.Process.HasExited -and $sw.ElapsedMilliseconds -lt 120000) { Start-Sleep -Milliseconds 10 }
        Set-Content -LiteralPath (Join-Path $pairDir 'go') -Value 'go' -Encoding ascii
        $ra = Wait-Er4Installer -Run $a
        $rb = Wait-Er4Installer -Run $b
        $ra.ExitCode | Should -Be 0 -Because ('the first installer; stderr: ' + $ra.Err)
        $rb.ExitCode | Should -Be 0 -Because ('the second installer; stderr: ' + $rb.Err)
        # The order was arranged, not won: the driver's stand-ins write these two files, and an installer that gets
        # round a stand-in (a module-qualified call would) brings the old race back.
        Test-Path -LiteralPath (Join-Path $pairDir 'first-extracted') | Should -BeTrue -Because 'the first installer must extract through the driver, which holds it there'
        Test-Path -LiteralPath (Join-Path $pairDir 'second-waiting') | Should -BeTrue -Because 'the driver must have seen the second installer find the lock held'
        $log = Get-Er4Log -Component $Component -DataRoot $root
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'marker found under the install lock' | Should -Be 1
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
        @(Get-Er4StagingItem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
    }
}

Describe 'ER4 lock-recovery: an installer stopped mid-staging leaves nothing the next run cannot recover from (dispatch 000316)' {
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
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
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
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
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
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

# ------------------------------------------------------------------------------------------------------
# FU4 -- a hung acquisition cannot hold the install lock (dispatch 000320; ER4 review R2; owner rulings
# FU4-R1 to FU4-R3). Above, the lock is held across the installers' acquisition. At the base no request
# had a time bound, so an installer whose request waited forever for a byte held the lock, and every
# other installer of that data root waited its 180 s and failed with exit 1 naming the lock, until the
# first process was stopped. Each request now fails once it has gone 60 s without a byte (FU4-R1), and
# the installer takes that request's existing failure path.
#
# HOW. Loopback endpoints in THIS process accept connections and never send a byte: an HTTPS mirror base
# (the TLS handshake never completes), and a proxy (the CONNECT is never answered) -- PowerShell 7 reads
# HTTPS_PROXY; Windows PowerShell 5.1 reads no proxy variable, so its installer runs, unchanged, after
# the process-wide default proxy is set. The scripted proxy of the gallery-fallback case tells the
# download from Save-Package by the User-Agent each puts on its CONNECT (measured on both hosts). The
# shipped installers run as real child processes; each case's second installer starts the moment the
# first one's request has reached its endpoint -- so it starts while the first holds the lock. Every
# case and control runs at once, so the file pays the 60 s bound about twice, not once per case.
#
# WHAT THE FALLBACK CASE DOES NOT SHOW. It stalls only the download's FIRST attempt (the next two are
# answered 502 at once), so the first installer releases the lock after about two bounds. When all three
# attempts stall, they and the retry sleeps take 186 s, longer than the waiter's 180 s, and the waiter
# still fails -- review F2 of dispatch 000320, measured there and left to the owner (the retries and the
# lock wait are unchanged by this leg).
#
# RED AT THE BASE: this file, copied into the base tree and run there, fails the four lock cases (the
# first installer never returns; the second fails at its 180 s) and the two stalled-read cases (no
# bound); the two progressing-read controls and the offline control pass there too.
# ------------------------------------------------------------------------------------------------------

Describe 'FU4 stall-bound: a request that receives nothing for 60 s fails its own way, and the installer waiting on the lock proceeds (dispatch 000320)' {
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
    BeforeAll {
        # Offline (ruling REL8-R1, dispatch 000332): every test in this file is skipped, so nothing here is started.
        if ($script:Er4Offline) { return }
        # The bound, spelled here rather than read from Get-AcquisitionStallMs so this file runs -- and
        # fails for the right reason -- in the base tree, which has no such function.
        $script:Fu4BoundSec = 60
        $script:Fu4MarginSec = 20
        $script:Fu4Endpoints = New-Object System.Collections.ArrayList
        $script:Fu4Held = New-Object System.Collections.ArrayList
        $script:Fu4Trickles = New-Object System.Collections.ArrayList
        $script:Fu4Clock = [System.Diagnostics.Stopwatch]::StartNew()

        function script:New-Fu4Endpoint {
            # A loopback endpoint. hold: accept and hold every connection, read nothing, send nothing.
            # script: the gallery-fallback proxy (see Update-Fu4Endpoint). trickle / headstall: an HTTP
            # server for the read controls.
            param([ValidateSet('hold', 'script', 'trickle', 'headstall')][string]$Kind, [int]$GapMs = 0, [int]$Pieces = 0)
            $l = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
            $l.Start(64)
            $ep = [pscustomobject]@{
                Kind = $Kind; Listener = $l; Port = ([System.Net.IPEndPoint]$l.LocalEndpoint).Port
                Accepted = 0; PluginConnects = 0; NuGetConnects = 0; GapMs = $GapMs; Pieces = $Pieces
            }
            [void]$script:Fu4Endpoints.Add($ep)
            return $ep
        }

        function script:Read-Fu4Head {
            # The request head a client sends first (an HTTP request or a CONNECT), or '' after 3 s.
            param($Client)
            $Client.ReceiveTimeout = 3000
            $head = ''
            try {
                $s = $Client.GetStream()
                $buf = New-Object byte[] 4096
                while ($head.IndexOf("`r`n`r`n") -lt 0) {
                    $n = $s.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $head += [System.Text.Encoding]::ASCII.GetString($buf, 0, $n)
                }
            } catch { $head = $head + '' }
            return $head
        }

        function script:Send-Fu4Bytes {
            param($Client, [byte[]]$Bytes)
            $s = $Client.GetStream()
            $s.Write($Bytes, 0, $Bytes.Length)
            $s.Flush()
        }

        function script:Update-Fu4Endpoint {
            # Accept what is pending. The scripted proxy reads each CONNECT's head: it holds the first one
            # carrying ensure-pssa's own User-Agent (the download's first attempt) and every one carrying
            # Save-Package's (Mozilla/5.0 NuGet), and answers the download's later attempts 502 at once, so
            # the fallback is reached after one stalled attempt instead of three.
            param($Ep)
            while ($Ep.Listener.Pending()) {
                $c = $Ep.Listener.AcceptTcpClient()
                $Ep.Accepted++
                if ($Ep.Kind -eq 'hold') { [void]$script:Fu4Held.Add($c); continue }
                $head = Read-Fu4Head -Client $c
                if ($Ep.Kind -eq 'script') {
                    if ($head -match 'User-Agent: powershell-lsp-plugin') {
                        $Ep.PluginConnects++
                        if ($Ep.PluginConnects -gt 1) {
                            try { Send-Fu4Bytes -Client $c -Bytes ([System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 502 Bad Gateway`r`nContent-Length: 0`r`nConnection: close`r`n`r`n")) } catch { $head = '' }
                            $c.Close()
                            continue
                        }
                    } elseif ($head -match 'User-Agent: [^\r\n]*NuGet') {
                        $Ep.NuGetConnects++
                    }
                    [void]$script:Fu4Held.Add($c)
                    continue
                }
                $len = 20000
                if ($Ep.Kind -eq 'headstall') { $len = 1000000 }
                if ($Ep.Kind -eq 'trickle') { $len = 1000 * $Ep.Pieces }
                Send-Fu4Bytes -Client $c -Bytes ([System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`nContent-Length: $len`r`nConnection: close`r`n`r`n"))
                if ($Ep.Kind -eq 'headstall') {
                    Send-Fu4Bytes -Client $c -Bytes (New-Object byte[] 20000)
                    [void]$script:Fu4Held.Add($c)
                } else {
                    [void]$script:Fu4Trickles.Add([pscustomobject]@{ Client = $c; Ep = $Ep; Left = $Ep.Pieces; Next = 0L })
                }
            }
        }

        function script:Update-Fu4Trickles {
            # Send each trickle's next 1000-byte piece when it is due: the first at once, then one every
            # GapMs; close the connection after the last.
            foreach ($t in @($script:Fu4Trickles)) {
                if ($t.Left -le 0 -or $script:Fu4Clock.ElapsedMilliseconds -lt $t.Next) { continue }
                try { Send-Fu4Bytes -Client $t.Client -Bytes (New-Object byte[] 1000) } catch { $t.Left = 1 }
                $t.Left--
                $t.Next = $script:Fu4Clock.ElapsedMilliseconds + $t.Ep.GapMs
                if ($t.Left -le 0) { try { $t.Client.Close() } catch { $t.Left = 0 } }
            }
        }

        function script:Start-Fu4Child {
            # One child of this host. -Script runs a file; -ProxyFor51 first sets Windows PowerShell 5.1's
            # process-wide default proxy and then runs the file unchanged. -Environment adds variables;
            # every artifact-source and proxy variable of this process is removed first.
            param([string]$Script, [string[]]$ScriptArgs = @(), [hashtable]$Environment = @{}, [string]$ProxyFor51 = '', [string]$TempDir)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:HostExe
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            if (-not [string]::IsNullOrEmpty($ProxyFor51)) {
                $cmd = "[System.Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy('" + $ProxyFor51 +
                    "'); & '" + $Script.Replace("'", "''") + "'; exit `$LASTEXITCODE"
                Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand',
                    [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmd)))
            } else {
                Add-ProcessArguments $psi (@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script) + $ScriptArgs)
            }
            foreach ($n in @('POWERSHELL_LSP_ARTIFACT_MIRROR_BASE', 'POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR', 'POWERSHELL_LSP_PSSA_CACHE',
                    'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'NO_PROXY', 'https_proxy', 'http_proxy', 'all_proxy', 'no_proxy')) {
                if ($psi.EnvironmentVariables.ContainsKey($n)) { $psi.EnvironmentVariables.Remove($n) }
            }
            $psi.EnvironmentVariables['POWERSHELL_TELEMETRY_OPTOUT'] = '1'
            foreach ($k in @($Environment.Keys)) { $psi.EnvironmentVariables[$k] = [string]$Environment[$k] }
            New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
            foreach ($n in @('TEMP', 'TMP', 'TMPDIR')) { $psi.EnvironmentVariables[$n] = $TempDir }
            # The start time is kept here for Complete-Fu4Child: Linux and macOS cannot report an exited child's StartTime.
            $clock = [System.Diagnostics.Stopwatch]::StartNew()
            $started = [datetime]::Now
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:Er4Children.Add($p)
            return [pscustomobject]@{ Process = $p; Clock = $clock; Started = $started; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync()
                Done = $false; ExitCode = -999; ElapsedMs = -1L; Killed = $false; Gone = $true; StdOut = ''; StdErr = '' }
        }

        function script:Start-Fu4Installer {
            # A shipped installer against $DataRoot: -Mirror sets the mirror base, -Bundle the offline bundle,
            # -Proxy routes its web requests through a loopback proxy (HTTPS_PROXY on PowerShell 7; the
            # process-wide default proxy on Windows PowerShell 5.1).
            param([string]$Component, [string]$DataRoot, [string]$Mirror = '', [switch]$Bundle, [string]$Proxy = '')
            $envs = @{ CLAUDE_PLUGIN_DATA = $DataRoot }
            if ($Mirror) { $envs['POWERSHELL_LSP_ARTIFACT_MIRROR_BASE'] = $Mirror }
            if ($Bundle) { $envs['POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR'] = $script:Er4Bundle }
            $p51 = ''
            if ($Proxy) {
                if ($PSVersionTable.PSEdition -eq 'Core') { foreach ($n in @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY')) { $envs[$n] = $Proxy } }
                else { $p51 = $Proxy }
            }
            return (Start-Fu4Child -Script (Join-Path $script:ScriptsDir ('ensure-' + $Component + '.ps1')) -Environment $envs `
                    -ProxyFor51 $p51 -TempDir (Join-Path $DataRoot ('tmp-' + [guid]::NewGuid().ToString('N').Substring(0, 6))))
        }

        function script:Complete-Fu4Child {
            # Record a child that exited; stop one still running and prove it gone.
            param($Run)
            if ($null -eq $Run -or $Run.Done) { return }
            if (-not $Run.Process.HasExited) {
                try { $Run.Process.Kill() } catch { $Run.Killed = $true }
                [void]$Run.Process.WaitForExit(15000)
                $Run.Killed = $true
                $Run.Gone = ($null -eq (Get-Process -Id $Run.Process.Id -ErrorAction SilentlyContinue))
                $Run.ElapsedMs = [long]$Run.Clock.ElapsedMilliseconds
            } else {
                $Run.ExitCode = $Run.Process.ExitCode
                $Run.ElapsedMs = [long]($Run.Process.ExitTime - $Run.Started).TotalMilliseconds
            }
            [void]$Run.Out.Wait(5000)
            [void]$Run.Err.Wait(5000)
            $Run.StdOut = [string]$Run.Out.Result
            $Run.StdErr = [string]$Run.Err.Result
            $Run.Done = $true
        }

        function script:Get-Fu4LogLine {
            # The installer log as (Time, Text) records.
            param([string]$Component, [string]$DataRoot)
            $out = @()
            foreach ($line in ((Get-Er4Log -Component $Component -DataRoot $DataRoot) -split "`r?`n")) {
                $m = [regex]::Match($line, '^\[([^\]]+)\] (.*)$')
                if ($m.Success) {
                    $out += [pscustomobject]@{ Time = [DateTimeOffset]::Parse($m.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture); Text = $m.Groups[2].Value }
                }
            }
            return , $out
        }

        function script:Get-Fu4GapSec {
            # Seconds from the first line matching $From to the first line after it matching $To; -1 if either is absent.
            param($Lines, [string]$From, [string]$To)
            $start = $null
            foreach ($l in @($Lines)) {
                if ($null -eq $start) { if ($l.Text -match $From) { $start = $l.Time } }
                elseif ($l.Text -match $To) { return [Math]::Round(($l.Time - $start).TotalSeconds, 1) }
            }
            return -1
        }

        # THE CASES. A is the installer whose request stalls; B waits on the lock behind it.
        $mirrorEp = New-Fu4Endpoint -Kind 'hold'
        $mirrorEp2 = New-Fu4Endpoint -Kind 'hold'
        $proxyEp = New-Fu4Endpoint -Kind 'hold'
        $scriptEp = New-Fu4Endpoint -Kind 'script'
        $script:Fu4Cases = @(
            [pscustomobject]@{ Name = 'pses-mirror'; Component = 'pses'; Ep = $mirrorEp; Root = (New-Er4Root -Tag 'f4ms')
                AArgs = @{ Mirror = ('https://127.0.0.1:' + $mirrorEp.Port); Bundle = $true }; BArgs = @{ Mirror = ('https://127.0.0.1:' + $mirrorEp.Port); Bundle = $true }; A = $null; B = $null },
            [pscustomobject]@{ Name = 'pssa-mirror'; Component = 'pssa'; Ep = $mirrorEp2; Root = (New-Er4Root -Tag 'f4mp')
                AArgs = @{ Mirror = ('https://127.0.0.1:' + $mirrorEp2.Port); Bundle = $true }; BArgs = @{ Mirror = ('https://127.0.0.1:' + $mirrorEp2.Port); Bundle = $true }; A = $null; B = $null },
            [pscustomobject]@{ Name = 'pses-download'; Component = 'pses'; Ep = $proxyEp; Root = (New-Er4Root -Tag 'f4ds')
                AArgs = @{ Proxy = ('http://127.0.0.1:' + $proxyEp.Port) }; BArgs = @{ Bundle = $true }; A = $null; B = $null },
            [pscustomobject]@{ Name = 'pssa-fallback'; Component = 'pssa'; Ep = $scriptEp; Root = (New-Er4Root -Tag 'f4dp')
                AArgs = @{ Proxy = ('http://127.0.0.1:' + $scriptEp.Port) }; BArgs = @{ Bundle = $true }; A = $null; B = $null }
        )

        # THE READ CONTROLS, each in a child of this host, against a loopback HTTP server. 'defaults': the
        # real web cmdlet with the bound the installers give it (default parameter values, and on 5.1 the
        # read bound). 'watch': the watcher the gallery fallback runs in, around a plain socket reader that
        # honours a pipeline stop between reads, as Save-Package does (5.1's web cmdlet does not, mid-body,
        # which is why it takes the read bound instead). In the base tree, which has neither, no bound.
        $ctlRoot = New-Er4Root -Tag 'f4ct'
        $ctlScript = Join-Path $ctlRoot 'read-control.ps1'
        Set-Content -LiteralPath $ctlScript -Encoding ascii -Value @(
            'param([string]$Lib, [string]$Url, [string]$OutFile, [string]$Mode)',
            '$ErrorActionPreference = ''Stop''',
            '$ProgressPreference = ''SilentlyContinue''',
            '. $Lib',
            '$bound = ($null -ne (Get-Command Get-AcquisitionStallDefaults -ErrorAction SilentlyContinue))',
            'function Receive-Fu4Http {',
            '    param([string]$Url, [string]$OutFile)',
            '    $u = [Uri]$Url',
            '    $client = New-Object System.Net.Sockets.TcpClient',
            '    $client.Connect($u.Host, $u.Port)',
            '    $s = $client.GetStream()',
            '    $req = [System.Text.Encoding]::ASCII.GetBytes(''GET '' + $u.PathAndQuery + " HTTP/1.1`r`nHost: " + $u.Authority + "`r`nConnection: close`r`n`r`n")',
            '    $s.Write($req, 0, $req.Length)',
            '    $fs = [System.IO.File]::Create($OutFile)',
            '    $head = New-Object System.IO.MemoryStream',
            '    $inBody = $false',
            '    $buf = New-Object byte[] 65536',
            '    try {',
            '        while ($true) {',
            '            $t = $s.ReadAsync($buf, 0, $buf.Length)',
            '            while (-not $t.Wait(200)) { }',
            '            $n = $t.Result',
            '            if ($n -le 0) { break }',
            '            if ($inBody) { $fs.Write($buf, 0, $n); continue }',
            '            $head.Write($buf, 0, $n)',
            '            $all = $head.ToArray()',
            '            $text = [System.Text.Encoding]::ASCII.GetString($all)',
            '            $end = $text.IndexOf("`r`n`r`n")',
            '            if ($end -ge 0) { $inBody = $true; $fs.Write($all, $end + 4, $all.Length - $end - 4) }',
            '        }',
            '    } finally { $fs.Dispose(); $client.Close() }',
            '}',
            '$sw = [System.Diagnostics.Stopwatch]::StartNew()',
            'try {',
            '    if ($bound -and $Mode -eq ''defaults'') {',
            '        $PSDefaultParameterValues = Get-AcquisitionStallDefaults -Defaults $PSDefaultParameterValues',
            '        $note = Enable-AcquisitionReadBound',
            '        if ($note) { throw (''read bound not in place: '' + $note) }',
            '    }',
            '    if ($Mode -eq ''watch'') {',
            '        if ($bound) { Invoke-WithinAcquisitionStallBound -Action { Receive-Fu4Http -Url $Url -OutFile $OutFile } }',
            '        else { Receive-Fu4Http -Url $Url -OutFile $OutFile }',
            '    } else { Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing }',
            '    $o = ''ok''',
            '} catch { $o = ''error: '' + $_.Exception.Message }',
            '$len = -1',
            'if (Test-Path -LiteralPath $OutFile) { $len = (Get-Item -LiteralPath $OutFile).Length }',
            '''RESULT|'' + $o + ''|'' + $sw.ElapsedMilliseconds + ''|'' + $len + ''|'' + $bound'
        )
        $lib = Join-Path $script:ScriptsDir 'lib/lsp-common.ps1'
        $script:Fu4Controls = @()
        foreach ($c in @(
                @{ Name = 'progress-defaults'; Kind = 'trickle'; Mode = 'defaults' },
                @{ Name = 'progress-watch'; Kind = 'trickle'; Mode = 'watch' },
                @{ Name = 'stall-defaults'; Kind = 'headstall'; Mode = 'defaults' },
                @{ Name = 'stall-watch'; Kind = 'headstall'; Mode = 'watch' })) {
            # A trickle: three 1000-byte pieces 40 s apart -- 80 s in all, no wait for a byte longer than 40 s.
            $ep = New-Fu4Endpoint -Kind $c.Kind -GapMs 40000 -Pieces 3
            $out = Join-Path $ctlRoot ($c.Name + '.bin')
            $script:Fu4Controls += [pscustomobject]@{ Name = $c.Name; Kind = $c.Kind; Ep = $ep
                Run = (Start-Fu4Child -Script $ctlScript -ScriptArgs @('-Lib', $lib, '-Url', ('http://127.0.0.1:' + $ep.Port + '/x'), '-OutFile', $out, '-Mode', $c.Mode) `
                        -TempDir (Join-Path $ctlRoot ('tmp-' + $c.Name))) }
        }

        foreach ($k in $script:Fu4Cases) {
            $a = $k.AArgs
            $k.A = Start-Fu4Installer -Component $k.Component -DataRoot $k.Root -Mirror ([string]$a['Mirror']) -Bundle:([bool]$a['Bundle']) -Proxy ([string]$a['Proxy'])
        }
        # Serve every endpoint; start each case's B once its A's request has reached the endpoint (A then
        # holds the lock: every request is made under it). Done when every case's B has finished -- or its A
        # finished without ever reaching the endpoint -- and every control has, or 150 s have passed.
        while ($script:Fu4Clock.ElapsedMilliseconds -lt 360000) {
            foreach ($ep in @($script:Fu4Endpoints)) { Update-Fu4Endpoint -Ep $ep }
            Update-Fu4Trickles
            $casesDone = $true
            foreach ($k in $script:Fu4Cases) {
                $reached = ($k.Ep.Accepted -ge 1)
                if ($k.Ep.Kind -eq 'script') { $reached = ($k.Ep.PluginConnects -ge 1) }
                if ($null -eq $k.B -and $reached) {
                    $b = $k.BArgs
                    $k.B = Start-Fu4Installer -Component $k.Component -DataRoot $k.Root -Mirror ([string]$b['Mirror']) -Bundle:([bool]$b['Bundle']) -Proxy ([string]$b['Proxy'])
                }
                if ($null -ne $k.B) { if (-not $k.B.Process.HasExited) { $casesDone = $false } }
                elseif (-not $k.A.Process.HasExited) { $casesDone = $false }
            }
            $controlsDone = (@($script:Fu4Controls | Where-Object { -not $_.Run.Process.HasExited }).Count -eq 0)
            if ($casesDone -and ($controlsDone -or $script:Fu4Clock.ElapsedMilliseconds -ge 150000)) { break }
            Start-Sleep -Milliseconds 100
        }
        foreach ($k in $script:Fu4Cases) { Complete-Fu4Child -Run $k.A; Complete-Fu4Child -Run $k.B }
        foreach ($c in $script:Fu4Controls) { Complete-Fu4Child -Run $c.Run }
        foreach ($k in $script:Fu4Cases) {
            $k | Add-Member -NotePropertyName Log -NotePropertyValue (Get-Fu4LogLine -Component $k.Component -DataRoot $k.Root)
            $bl = 'B not started'
            if ($null -ne $k.B) { $bl = ('B exit ' + $k.B.ExitCode + ' after ' + $k.B.ElapsedMs + ' ms' + $(if ($k.B.Killed) { ' (stopped)' } else { '' })) }
            Write-Host ('FU4 ' + $k.Name + ': A exit ' + $k.A.ExitCode + ' after ' + $k.A.ElapsedMs + ' ms' + $(if ($k.A.Killed) { ' (stopped)' } else { '' }) +
                '; ' + $bl + '; endpoint accepted ' + $k.Ep.Accepted + ' (download CONNECTs ' + $k.Ep.PluginConnects + ', Save-Package CONNECTs ' + $k.Ep.NuGetConnects + ')')
        }
        foreach ($c in $script:Fu4Controls) {
            Write-Host ('FU4 ' + $c.Name + ': ' + ($c.Run.StdOut.Trim()) + $(if ($c.Run.Killed) { ' (stopped after ' + $c.Run.ElapsedMs + ' ms)' } else { '' }))
        }
    }
    AfterAll {
        # Offline (ruling REL8-R1): the setup above started nothing.
        if ($script:Er4Offline) { return }
        foreach ($c in @($script:Fu4Held)) { try { $c.Close() } catch { $c = $null } }
        foreach ($ep in @($script:Fu4Endpoints)) { try { $ep.Listener.Stop() } catch { $ep = $null } }
    }

    It 'the stalled <Name> installer abandons its silent mirror after the bound, installs from the next layer and releases the lock; the waiter proceeds' -ForEach @(
        @{ Name = 'pses-mirror'; Start = '^Bootstrapping PSES '; Done = 'PSES bootstrap complete \(source: bundle\)' },
        @{ Name = 'pssa-mirror'; Start = '^vendoring PSScriptAnalyzer '; Done = 'vendored at .*\(source: bundle\)' }
    ) {
        $k = @($script:Fu4Cases | Where-Object { $_.Name -eq $Name })[0]
        $k.Ep.Accepted | Should -BeGreaterOrEqual 1 -Because 'the first installer''s mirror fetch must have reached the silent endpoint'
        $k.A.Killed | Should -BeFalse -Because 'the first installer must end by itself (at the base it never does)'
        $k.A.ExitCode | Should -Be 0 -Because ('it falls through to the bundle; stderr: ' + $k.A.StdErr)
        $stall = Get-Fu4GapSec -Lines $k.Log -From $Start -To '^artifact-source: mirror miss \('
        $stall | Should -BeGreaterOrEqual ($script:Fu4BoundSec - 1) -Because 'the mirror is abandoned at the bound, not before'
        $stall | Should -BeLessOrEqual ($script:Fu4BoundSec + $script:Fu4MarginSec) -Because 'and within the bound plus the margin'
        ((@($k.Log) | ForEach-Object { $_.Text }) -join "`n") | Should -Match 'resolved from bundle'
        ($null -ne $k.B) | Should -BeTrue -Because 'the waiter must have started while the first installer held the lock'
        $k.B.Killed | Should -BeFalse
        $k.B.ExitCode | Should -Be 0 -Because ('the waiter must not reach its 180 s lock bound; stderr: ' + $k.B.StdErr)
        $log = (@($k.Log) | ForEach-Object { $_.Text }) -join "`n"
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1 -Because 'the second installer waited on the lock'
        Get-Er4Count -Text $log -Pattern 'marker found under the install lock' | Should -Be 1 -Because 'and found the first one''s install'
        Get-Er4Count -Text $log -Pattern $Done | Should -Be 1
        @(Get-Er4InstallProblem -Component $k.Component -DataRoot $k.Root) | Should -BeNullOrEmpty
    }

    It 'the stalled PSES download fails at the bound with its existing loud failure and releases the lock; the waiter installs' {
        $k = @($script:Fu4Cases | Where-Object { $_.Name -eq 'pses-download' })[0]
        $k.Ep.Accepted | Should -BeGreaterOrEqual 1 -Because 'the download must have reached the silent proxy'
        $k.A.Killed | Should -BeFalse -Because 'the stalled installer must end by itself (at the base it never does)'
        $k.A.ExitCode | Should -Be 1 -Because 'a failed download ends in the existing exit 1'
        $k.A.StdErr | Should -Match 'ensure-pses: PSES bootstrap failed for '
        ($null -ne $k.B) | Should -BeTrue -Because 'the waiter must have started while the first installer held the lock'
        $stall = Get-Fu4GapSec -Lines $k.Log -From '^Bootstrapping PSES ' -To '^PSES bootstrap FAILED: '
        $stall | Should -BeGreaterOrEqual ($script:Fu4BoundSec - 1)
        $stall | Should -BeLessOrEqual ($script:Fu4BoundSec + $script:Fu4MarginSec)
        $k.B.Killed | Should -BeFalse
        $k.B.ExitCode | Should -Be 0 -Because ('the waiter installs once the lock is released; stderr: ' + $k.B.StdErr)
        $log = (@($k.Log) | ForEach-Object { $_.Text }) -join "`n"
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'PSES bootstrap complete \(source: bundle\)' | Should -Be 1
        @(Get-Er4InstallProblem -Component 'pses' -DataRoot $k.Root) | Should -BeNullOrEmpty
    }

    It 'the stalled PSScriptAnalyzer download times out at the bound, its gallery fallback is stopped at the bound, the existing loud failure follows and releases the lock; the waiter installs' {
        $k = @($script:Fu4Cases | Where-Object { $_.Name -eq 'pssa-fallback' })[0]
        $k.Ep.PluginConnects | Should -BeGreaterOrEqual 1 -Because 'the download''s first attempt must have reached the scripted proxy'
        $k.A.Killed | Should -BeFalse -Because 'the stalled installer must end by itself (at the base it never does)'
        $k.A.ExitCode | Should -Be 1 -Because 'a failed fallback ends in the existing exit 1'
        $k.A.StdErr | Should -Match 'ensure-pssa: failed to vendor PSScriptAnalyzer '
        ($null -ne $k.B) | Should -BeTrue -Because 'the waiter must have started while the first installer held the lock'
        $first = Get-Fu4GapSec -Lines $k.Log -From '^vendoring PSScriptAnalyzer ' -To '^verified \.nupkg download attempt 1 of 3 failed: '
        $first | Should -BeGreaterOrEqual ($script:Fu4BoundSec - 1) -Because 'the first attempt waits the bound'
        $first | Should -BeLessOrEqual ($script:Fu4BoundSec + $script:Fu4MarginSec)
        $k.Ep.NuGetConnects | Should -BeGreaterOrEqual 1 -Because 'the gallery fallback must have reached the scripted proxy'
        $fallback = Get-Fu4GapSec -Lines $k.Log -From 'trying the gallery fallback' -To '^verified \.nupkg method failed \(download/expand\): no byte received for 60 s'
        $fallback | Should -BeGreaterOrEqual ($script:Fu4BoundSec - 1) -Because 'the fallback is stopped at the bound, not before'
        $fallback | Should -BeLessOrEqual ($script:Fu4BoundSec + $script:Fu4MarginSec)
        $k.B.Killed | Should -BeFalse
        $k.B.ExitCode | Should -Be 0 -Because ('the waiter installs once the lock is released; stderr: ' + $k.B.StdErr)
        $log = (@($k.Log) | ForEach-Object { $_.Text }) -join "`n"
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'vendored at .*\(source: bundle\)' | Should -Be 1
        @(Get-Er4InstallProblem -Component 'pssa' -DataRoot $k.Root) | Should -BeNullOrEmpty
    }

    It 'a body that stops after its first bytes fails at the bound -- <Name>' -ForEach @(
        @{ Name = 'stall-defaults'; Message = 'timed out|OperationTimeout' },
        @{ Name = 'stall-watch'; Message = 'no byte received for 60 s' }
    ) {
        $c = @($script:Fu4Controls | Where-Object { $_.Name -eq $Name })[0]
        $c.Ep.Accepted | Should -Be 1
        $c.Run.Killed | Should -BeFalse -Because 'the read must end by itself (at the base it never does)'
        $f = $c.Run.StdOut.Trim().Split('|')
        $f[0] | Should -Be 'RESULT'
        $f[4] | Should -Be 'True' -Because 'the tree under test carries the bound'
        $f[1] | Should -Match $Message
        [long]$f[2] | Should -BeGreaterOrEqual (($script:Fu4BoundSec - 1) * 1000)
        [long]$f[2] | Should -BeLessOrEqual (($script:Fu4BoundSec + $script:Fu4MarginSec) * 1000)
    }

    It 'CONTROL: a download that keeps receiving -- 80 s in all, no wait for a byte over 40 s -- is not cut off -- <Name>' -ForEach @(
        @{ Name = 'progress-defaults' },
        @{ Name = 'progress-watch' }
    ) {
        $c = @($script:Fu4Controls | Where-Object { $_.Name -eq $Name })[0]
        $c.Ep.Accepted | Should -Be 1
        $c.Run.Killed | Should -BeFalse
        $f = $c.Run.StdOut.Trim().Split('|')
        $f[0] | Should -Be 'RESULT'
        $f[1] | Should -Be 'ok' -Because 'a download that keeps receiving is never cut off'
        [long]$f[3] | Should -Be 3000 -Because 'every byte arrived'
        [long]$f[2] | Should -BeGreaterThan (($script:Fu4BoundSec + 10) * 1000) -Because 'the download outlasted the bound, so the bound is not a total-time limit'
    }

    It 'CONTROL: the offline bundle path is unchanged -- an installed <Component> root from the bundle alone, at once, logging only what it logged before' -ForEach @(
        @{ Component = 'pses'; Expect = @('^Bootstrapping PSES v', '^artifact-source: resolved from bundle \(', '^PSES bootstrap complete \(source: bundle\)\.$') },
        @{ Component = 'pssa'; Expect = @('^vendoring PSScriptAnalyzer ', '^artifact-source: resolved from bundle \(', '^verified \.nupkg method succeeded\.$', '^PSSA .* vendored at .*\(source: bundle\)$') }
    ) {
        $root = New-Er4Root -Tag ('f4o' + $Component)
        $r = Wait-Er4Installer -Run (Start-Er4Installer -Component $Component -DataRoot $root) -TimeoutMs 120000
        $r.TimedOut | Should -BeFalse
        $r.ExitCode | Should -Be 0 -Because ('stderr: ' + $r.Err)
        $r.ElapsedMs | Should -BeLessThan 45000 -Because 'no request is made, so nothing waits on the bound'
        $records = Get-Fu4LogLine -Component $Component -DataRoot $root
        $lines = @($records | ForEach-Object { $_.Text })
        $lines.Count | Should -Be $Expect.Count -Because ('the log is exactly the bundle install''s: ' + ($lines -join ' | '))
        for ($i = 0; $i -lt $Expect.Count; $i++) { $lines[$i] | Should -Match $Expect[$i] }
        @(Get-Er4InstallProblem -Component $Component -DataRoot $root) | Should -BeNullOrEmpty
    }
}

# ------------------------------------------------------------------------------------------------------
# FU7 -- one deadline for the whole acquisition, inside the lock's wait (dispatch 000322; review F2 of
# dispatch 000320; owner rulings FU7-R1 and FU7-R2, and FU7-RC2, which amended FU7-R1's 120 s to 140 s).
# Above, each request ends by itself. A run of them did not end in time: with every PSScriptAnalyzer request
# stalled the first installer held the lock for 250 s and the one waiting for it failed at its 180 s -- as it
# did behind a download that kept receiving too slowly, which had no limit at all. The whole acquisition of
# one installer run now has 140 s from its first request; then it is stopped and the installer takes its
# existing failure path, which lets the lock go.
#
# HOW. As above: loopback endpoints in THIS process, the shipped installers as real child processes, the
# second one started the moment the first one's request arrives, and everything at once, so the file pays
# the 140 s once. Two arrangements are new. A PROXY THAT REFUSES the download's CONNECTs and holds
# Save-Package's takes the installer to its gallery fallback within seconds. And a PLAIN HTTP SERVER stands
# in for the download's host, so that a body can arrive in pieces at chosen times (the installers' own hosts
# answer over TLS only): a driver runs the installer, unchanged, with '&', and defines a function for the web
# cmdlet -- a function beats a cmdlet of the same name -- that makes the installer's own request with the real
# cmdlet, but to that server, and without its progress display, which on Windows PowerShell 5.1 makes reading
# these bytes take as long as the host is slow. Everything else, the default parameter values included, is the
# installer's.
#
# FU4'S FALLBACK CASE, above, is as dispatch 000320 left it, byte for byte (ruling FU7-RC2): with the deadline
# at 140 s its stall, the fallback's and what lies between fit in one run again. Its header's last paragraph
# tells of the time before this dispatch: a download attempt that stalls is no longer tried again (FU7-RC2,
# option N), and when every source is silent the waiter now installs (the first case below).
#
# RED AT THE BASE: this file, copied into the base tree (57a4c92) and run there, fails the cases the
# deadline exists for (every request stalled; a download that keeps receiving too slowly, per component; a
# mirror that does) and the ones that ask the library for it. The CONTROLs pass there too (the one of a download cut after a
# minute, on PowerShell 7 only, by way of the gallery fallback over the network, which the base reaches after three attempts).
# ------------------------------------------------------------------------------------------------------

Describe 'FU7 deadline: the whole acquisition ends 140 s after its first request, and the installer waiting on the lock proceeds (dispatch 000322)' {
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
    BeforeAll {
        # Offline (ruling REL8-R1, dispatch 000332): every test in this file is skipped, so nothing here is started.
        if ($script:Er4Offline) { return }
        # The numbers, spelled here rather than read from the library, so this file runs -- and fails for the
        # right reason -- in the base tree, which has no deadline. The margin is what a loaded host may add.
        $script:Fu7DeadlineSec = 140
        $script:Fu7BoundSec = 60
        $script:Fu7MarginSec = 20
        $script:Fu7Endpoints = New-Object System.Collections.ArrayList
        $script:Fu7Held = New-Object System.Collections.ArrayList
        $script:Fu7Bodies = New-Object System.Collections.ArrayList
        $script:Fu7Clock = [System.Diagnostics.Stopwatch]::StartNew()

        function script:New-Fu7Endpoint {
            # hold: a proxy that accepts every connection and never answers. refuse: a proxy that answers the
            # download's CONNECT (the installer's own User-Agent) 502 at once and holds Save-Package's. body: an
            # HTTP server that answers every request with $Pieces, each due $GapMs after the one before it was due;
            # -Endless repeats the last piece for as long as the client stays, and never completes the body; -Reset sends the
            # pieces of a longer body and then ends the connection with a reset, the body unfinished.
            param([ValidateSet('hold', 'refuse', 'body')][string]$Kind, [object[]]$Pieces = @(), [int]$GapMs = 0, [switch]$Endless, [switch]$Reset)
            $l = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
            $l.Start(64)
            $ep = [pscustomobject]@{
                Kind = $Kind; Listener = $l; Port = ([System.Net.IPEndPoint]$l.LocalEndpoint).Port
                Accepted = 0; Refused = 0; NuGetConnects = 0; Sent = 0; Pieces = $Pieces; GapMs = $GapMs; Endless = [bool]$Endless; Reset = [bool]$Reset
            }
            [void]$script:Fu7Endpoints.Add($ep)
            return $ep
        }

        function script:Read-Fu7Head {
            # The request head a client sends first (an HTTP request or a CONNECT), or '' after 3 s.
            param($Client)
            $Client.ReceiveTimeout = 3000
            $head = ''
            try {
                $s = $Client.GetStream()
                $buf = New-Object byte[] 4096
                while ($head.IndexOf("`r`n`r`n") -lt 0) {
                    $n = $s.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $head += [System.Text.Encoding]::ASCII.GetString($buf, 0, $n)
                }
            } catch { $head = $head + '' }
            return $head
        }

        function script:Update-Fu7Endpoint {
            # Accept what is pending, and send each body's next piece when it is due. A piece is written without
            # waiting for the client to take it, so a client that reads slowly holds up no other endpoint.
            param($Ep)
            while ($Ep.Listener.Pending()) {
                $c = $Ep.Listener.AcceptTcpClient()
                $Ep.Accepted++
                [void]$script:Fu7Held.Add($c)
                if ($Ep.Kind -eq 'hold') { continue }
                $head = Read-Fu7Head -Client $c
                if ($Ep.Kind -eq 'refuse') {
                    if ($head -match 'User-Agent: [^\r\n]*NuGet') { $Ep.NuGetConnects++; continue }
                    $Ep.Refused++
                    $no = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 502 Bad Gateway`r`nContent-Length: 0`r`nConnection: close`r`n`r`n")
                    try { $c.GetStream().Write($no, 0, $no.Length) } catch { $head = '' }
                    $c.Close()
                    continue
                }
                $length = 100000000L
                if (-not $Ep.Endless -and -not $Ep.Reset) { $length = 0L; foreach ($p in $Ep.Pieces) { $length += $p.Length } }
                $ok = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`nContent-Length: $length`r`nConnection: close`r`n`r`n")
                [void]$script:Fu7Bodies.Add([pscustomobject]@{ Client = $c; Ep = $Ep; Index = 0; Start = $script:Fu7Clock.ElapsedMilliseconds; Write = $c.GetStream().WriteAsync($ok, 0, $ok.Length); Open = $true })
            }
            foreach ($b in @($script:Fu7Bodies)) {
                if ($b.Ep.Port -ne $Ep.Port -or -not $b.Open -or -not $b.Write.IsCompleted) { continue }
                if ($b.Write.IsFaulted) { $b.Open = $false; continue }
                if (-not $Ep.Endless -and $b.Index -ge $Ep.Pieces.Count) {
                    if ($Ep.Reset) { $b.Client.LingerState = New-Object System.Net.Sockets.LingerOption($true, 0) }
                    $b.Client.Close(); $b.Open = $false; continue
                }
                if ($script:Fu7Clock.ElapsedMilliseconds -lt ($b.Start + $b.Index * $Ep.GapMs)) { continue }
                [byte[]]$piece = $Ep.Pieces[[Math]::Min($b.Index, $Ep.Pieces.Count - 1)]
                try { $b.Write = $b.Client.GetStream().WriteAsync($piece, 0, $piece.Length); $Ep.Sent++ } catch { $b.Open = $false }
                $b.Index++
            }
        }

        function script:Start-Fu7Child {
            # One child of this host, running $Script with its arguments. -ProxyFor51 first sets Windows PowerShell
            # 5.1's process-wide default proxy and then runs the file unchanged. Every artifact-source and proxy
            # variable of this process is removed; -Environment adds the child's own.
            param([string]$Script, [string[]]$ScriptArgs = @(), [hashtable]$Environment = @{}, [string]$ProxyFor51 = '', [string]$TempDir)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:HostExe
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            if (-not [string]::IsNullOrEmpty($ProxyFor51)) {
                $cmd = "[System.Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy('" + $ProxyFor51 +
                    "'); & '" + $Script.Replace("'", "''") + "'; exit `$LASTEXITCODE"
                Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand',
                    [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmd)))
            } else {
                Add-ProcessArguments $psi (@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script) + $ScriptArgs)
            }
            foreach ($n in @('POWERSHELL_LSP_ARTIFACT_MIRROR_BASE', 'POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR', 'POWERSHELL_LSP_PSSA_CACHE',
                    'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'NO_PROXY', 'https_proxy', 'http_proxy', 'all_proxy', 'no_proxy')) {
                if ($psi.EnvironmentVariables.ContainsKey($n)) { $psi.EnvironmentVariables.Remove($n) }
            }
            $psi.EnvironmentVariables['POWERSHELL_TELEMETRY_OPTOUT'] = '1'
            foreach ($k in @($Environment.Keys)) { $psi.EnvironmentVariables[$k] = [string]$Environment[$k] }
            New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
            foreach ($n in @('TEMP', 'TMP', 'TMPDIR')) { $psi.EnvironmentVariables[$n] = $TempDir }
            # The start time is kept here: Linux and macOS cannot report an exited child's.
            $started = [datetime]::Now
            $p = [System.Diagnostics.Process]::Start($psi)
            [void]$script:Er4Children.Add($p)
            return [pscustomobject]@{ Process = $p; Started = $started; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync()
                ExitCode = -999; ElapsedMs = -1L; Killed = $false; StdOut = ''; StdErr = '' }
        }

        function script:Start-Fu7Installer {
            # A shipped installer against $DataRoot. -Bundle: it has the offline bundle. -Proxy: its requests go through
            # a loopback proxy. -Server: they go to a loopback HTTP server, under the driver. -Mirror: it also has a mirror,
            # whose name is never resolved, since the driver sends that request to the server too, and a proxy is asked
            # for it by name.
            param([string]$Component, [string]$DataRoot, [switch]$Bundle, [switch]$Mirror, [string]$Proxy = '', [string]$Server = '')
            $envs = @{ CLAUDE_PLUGIN_DATA = $DataRoot }
            if ($Mirror) { $envs['POWERSHELL_LSP_ARTIFACT_MIRROR_BASE'] = 'https://mirror.invalid/psls' }
            if ($Bundle) { $envs['POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR'] = $script:Er4Bundle }
            $p51 = ''
            if ($Proxy) {
                if ($PSVersionTable.PSEdition -eq 'Core') { foreach ($n in @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY')) { $envs[$n] = $Proxy } }
                else { $p51 = $Proxy }
            }
            $run = Join-Path $script:ScriptsDir ('ensure-' + $Component + '.ps1')
            $runArgs = @()
            if ($Server) { $runArgs = @('-Installer', $run, '-Server', $Server); $run = $script:Fu7Driver }
            return (Start-Fu7Child -Script $run -ScriptArgs $runArgs -Environment $envs -ProxyFor51 $p51 `
                    -TempDir (Join-Path $DataRoot ('tmp-' + [guid]::NewGuid().ToString('N').Substring(0, 6))))
        }

        function script:Complete-Fu7Child {
            # Record a child that exited; stop one still running.
            param($Run)
            if ($null -eq $Run) { return }
            if (-not $Run.Process.HasExited) {
                $Run.Killed = $true
                try { $Run.Process.Kill() } catch { $Run.Killed = $true }
                [void]$Run.Process.WaitForExit(15000)
                $Run.ElapsedMs = [long]([datetime]::Now - $Run.Started).TotalMilliseconds
            } else {
                $Run.ExitCode = $Run.Process.ExitCode
                $Run.ElapsedMs = [long]($Run.Process.ExitTime - $Run.Started).TotalMilliseconds
            }
            [void]$Run.Out.Wait(5000)
            [void]$Run.Err.Wait(5000)
            $Run.StdOut = [string]$Run.Out.Result
            $Run.StdErr = [string]$Run.Err.Result
        }

        function script:Get-Fu7LogLine {
            # The installers' log of one data root as (Time, Text) records.
            param([string]$Component, [string]$DataRoot)
            $out = @()
            foreach ($line in ((Get-Er4Log -Component $Component -DataRoot $DataRoot) -split "`r?`n")) {
                $m = [regex]::Match($line, '^\[([^\]]+)\] (.*)$')
                if ($m.Success) {
                    $out += [pscustomobject]@{ Time = [DateTimeOffset]::Parse($m.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture); Text = $m.Groups[2].Value }
                }
            }
            return , $out
        }

        function script:Get-Fu7GapSec {
            # Seconds from the first line matching $From to the first line after it matching $To; -1 if either is absent.
            param($Lines, [string]$From, [string]$To)
            $start = $null
            foreach ($l in @($Lines)) {
                if ($null -eq $start) { if ($l.Text -match $From) { $start = $l.Time } }
                elseif ($l.Text -match $To) { return [Math]::Round(($l.Time - $start).TotalSeconds, 1) }
            }
            return -1
        }

        $driverRoot = New-Er4Root -Tag 'f7dr'
        $script:Fu7Driver = Join-Path $driverRoot 'download-driver.ps1'
        Set-Content -LiteralPath $script:Fu7Driver -Encoding ascii -Value @(
            'param([string]$Installer, [string]$Server)',
            '# The installer''s own request line calls this; the real cmdlet makes the request, to the loopback server.',
            'function Invoke-WebRequest {',
            '    param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing, [string]$UserAgent)',
            '    $ProgressPreference = ''SilentlyContinue''',
            '    Microsoft.PowerShell.Utility\Invoke-WebRequest -Uri $Server -OutFile $OutFile -UseBasicParsing',
            '}',
            '$global:LASTEXITCODE = 0',
            'try { & $Installer; $ok = $? } catch { [Console]::Error.WriteLine([string]$_); exit 1 }',
            'if ($ok) { exit 0 }',
            'exit $global:LASTEXITCODE')

        # The two pinned artifacts in three pieces: all but the last 2000 bytes at once, 1000 after 45 s, the last 1000
        # after 90 s.
        $slow = @{}
        foreach ($w in @(@{ C = 'pses'; V = $script:PsesTag }, @{ C = 'pssa'; V = $script:PssaVer })) {
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:Er4Bundle (Get-PinnedArtifactFileName -Component $w.C -Version $w.V)))
            $one = New-Object byte[] ($bytes.Length - 2000); [Array]::Copy($bytes, 0, $one, 0, $one.Length)
            $two = New-Object byte[] 1000; [Array]::Copy($bytes, $one.Length, $two, 0, 1000)
            $three = New-Object byte[] 1000; [Array]::Copy($bytes, $one.Length + 1000, $three, 0, 1000)
            $slow[$w.C] = @($one, $two, $three)
        }
        $crumb = @(, (New-Object byte[] 1000))
        $cut = @(foreach ($i in 1..13) { , (New-Object byte[] 1000) })

        # THE CASES. A is the installer whose acquisition is too slow (or, in the controls, not); B, where there is one,
        # starts once A's first request has arrived -- A holds the lock then -- and has the offline bundle.
        $script:Fu7Cases = @(
            [pscustomobject]@{ Name = 'pssa-stalled'; Component = 'pssa'; Via = 'ProxyMirror'; Waiter = $true; Ep = (New-Fu7Endpoint -Kind 'hold') },
            [pscustomobject]@{ Name = 'pses-trickle'; Component = 'pses'; Via = 'Server'; Waiter = $true; Ep = (New-Fu7Endpoint -Kind 'body' -Pieces $crumb -GapMs 35000 -Endless) },
            [pscustomobject]@{ Name = 'pssa-trickle'; Component = 'pssa'; Via = 'Server'; Waiter = $true; Ep = (New-Fu7Endpoint -Kind 'body' -Pieces $crumb -GapMs 35000 -Endless) },
            [pscustomobject]@{ Name = 'pses-mirror'; Component = 'pses'; Via = 'Mirror'; Waiter = $false; Ep = (New-Fu7Endpoint -Kind 'body' -Pieces $crumb -GapMs 35000 -Endless) },
            [pscustomobject]@{ Name = 'pssa-fallback'; Component = 'pssa'; Via = 'Proxy'; Waiter = $true; Ep = (New-Fu7Endpoint -Kind 'refuse') },
            [pscustomobject]@{ Name = 'pses-slow'; Component = 'pses'; Via = 'Server'; Waiter = $false; Ep = (New-Fu7Endpoint -Kind 'body' -Pieces $slow['pses'] -GapMs 45000) },
            [pscustomobject]@{ Name = 'pssa-slow'; Component = 'pssa'; Via = 'Server'; Waiter = $false; Ep = (New-Fu7Endpoint -Kind 'body' -Pieces $slow['pssa'] -GapMs 45000) }
        )
        # A download that keeps receiving, a piece every 5 s, and is cut after 60 s: a late failure that is no timeout, while the attempt
        # has run for its bound (so its second attempt fails some 15 s before the deadline, which stops the third). Windows PowerShell
        # 5.1's web cmdlet takes a body cut short for a finished one, so the case runs on PowerShell only.
        if ($PSVersionTable.PSEdition -eq 'Core') {
            $script:Fu7Cases += [pscustomobject]@{ Name = 'pssa-reset'; Component = 'pssa'; Via = 'Server'; Waiter = $false; Ep = (New-Fu7Endpoint -Kind 'body' -Pieces $cut -GapMs 5000 -Reset) }
        }
        foreach ($k in $script:Fu7Cases) {
            $k | Add-Member -NotePropertyName Root -NotePropertyValue (New-Er4Root -Tag ('f7' + $k.Component.Substring(2) + $k.Name.Substring(5, 2)))
            $k | Add-Member -NotePropertyName A -NotePropertyValue $null
            $k | Add-Member -NotePropertyName B -NotePropertyValue $null
        }

        # THE WRAPPER ITSELF, with a short deadline, in children of this host. 'rules' (5 s): what the installers rely on --
        # the block reads the caller's variables and functions, hands back its last line and leaves the caller's own variables
        # alone, a failure comes out as it would inline, a stopped block ends where it stands, its catch and the rest of its
        # loop unrun, and the message names what the block was trying last. 'stalled-body' (15 s, so that a busy test process
        # still serves it in time): the real web cmdlet, with the bound the installers give it, reading a body that stops after
        # 20000 bytes -- on Windows PowerShell 5.1 a pipeline stop does not interrupt that read, so this is the case that needs
        # the request aborted. 'race' (0.4 s, 24 times): a block that calls Invoke-WithinAcquisitionStallBound 330 to 398 ms in,
        # so that the deadline falls 2 to 70 ms after that call, while it sets up its own watcher; the wrapped call sleeps and
        # its own bound is 10 s, so a run that takes 6 s or more has lost the stop (ruling FU7-RC2, option W), and a run after
        # which more runspaces are Opened than before it has left the wrapper's watcher undisposed. ($did is one object,
        # changed by the block and read by the caller.) 'timeouts' (5 s bounds): what option N relies on, the web cmdlet's
        # failures against a server that never answers, a body that stops, a body cut by a reset, a 502 and a closed port, each
        # put to Test-AcquisitionStallTimeout.
        $ctlRoot = New-Er4Root -Tag 'f7ct'
        $ctlScript = Join-Path $ctlRoot 'deadline-control.ps1'
        Set-Content -LiteralPath $ctlScript -Encoding ascii -Value @(
            'param([string]$Lib, [string]$Mode, [string]$Url = '''', [string]$OutFile = '''')',
            'Set-StrictMode -Version Latest',
            '$ErrorActionPreference = ''Stop''',
            '$ProgressPreference = ''SilentlyContinue''',
            '. $Lib',
            'if ($null -eq (Get-Command Invoke-WithinAcquisitionDeadline -ErrorAction SilentlyContinue)) { ''RESULT|no deadline in this tree''; exit 0 }',
            'function Get-FromCaller { return ''function'' }',
            '$seen = ''''',
            '$did = @{ caught = 0; after = 0 }',
            'if ($Mode -eq ''rules'') {',
            '    $layer = ''outside''',
            '    $fromCaller = ''variable''',
            '    $back = Invoke-WithinAcquisitionDeadline -DeadlineMs 60000 -Action {',
            '    $layer = ''inside''',
            '    [pscustomobject]@{ Layer = $layer; Read = $fromCaller + '' and '' + (Get-FromCaller) }',
            '    }',
            '    $seen = ''handed back '' + $back.Layer + ''; read the caller '' + $back.Read + ''; the caller keeps '' + $layer',
            '    $inline = ''''',
            '    try { Get-Item -LiteralPath (Join-Path $PSScriptRoot ''absent'') } catch { $inline = $_.Exception.GetType().Name + '': '' + $_.Exception.Message }',
            '    $wrapped = ''''',
            '    try { Invoke-WithinAcquisitionDeadline -DeadlineMs 60000 -Action { Get-Item -LiteralPath (Join-Path $PSScriptRoot ''absent'') } } catch { $wrapped = $_.Exception.GetType().Name + '': '' + $_.Exception.Message }',
            '    $seen += ''; a failure '' + $(if ($inline -ceq $wrapped -and $inline) { ''as inline'' } else { ''differs: '' + $wrapped })',
            '}',
            'if ($Mode -eq ''timeouts'') {',
            '    $PSDefaultParameterValues = Get-AcquisitionStallDefaults -Defaults $PSDefaultParameterValues',
            '    $PSDefaultParameterValues[''Invoke-WebRequest:TimeoutSec''] = 5',
            '    $PSDefaultParameterValues[''Invoke-WebRequest:OperationTimeoutSeconds''] = 5',
            '    if ($PSVersionTable.PSEdition -ne ''Core'') { [void](Initialize-AcquisitionNetTypes); [void][PowerShellLsp.Acquisition.ReadBoundWebRequestCreate]::Register(5000) }',
            '    $said = @()',
            '    foreach ($pair in $Url.Split('','')) {',
            '        $name, $to = $pair.Split(''='', 2)',
            '        $got = ''none''',
            '        try { Invoke-WebRequest -Uri $to -OutFile $OutFile -UseBasicParsing } catch { $got = [string](Test-AcquisitionStallTimeout -Exception $_.Exception) }',
            '        $said += ($name + ''='' + $got)',
            '    }',
            '    ''RESULT|timeouts|'' + ($said -join '';'')',
            '    exit 0',
            '}',
            'if ($Mode -eq ''race'') {',
            '    $why = Initialize-AcquisitionNetTypes',
            '    $lost = @()',
            '    $longest = 0L',
            '    $leaked = 0',
            '    for ($i = 0; $i -lt 24; $i++) {',
            '        $lead = 330 + [int][Math]::Floor($i * 68 / 23)',
            '        $open = @(Get-Runspace | Where-Object { $_.RunspaceStateInfo.State -eq ''Opened'' }).Count',
            '        $one = [System.Diagnostics.Stopwatch]::StartNew()',
            '        try {',
            '            $null = Invoke-WithinAcquisitionDeadline -DeadlineMs 400 -Action {',
            '            [System.Threading.Thread]::Sleep($lead)',
            '            Invoke-WithinAcquisitionStallBound -StallMs 10000 -Action { Start-Sleep -Seconds 60 }',
            '            }',
            '        } catch { $did.caught++ }',
            '        if ($one.ElapsedMilliseconds -ge 6000) { $lost += $lead }',
            '        if ($one.ElapsedMilliseconds -gt $longest) { $longest = $one.ElapsedMilliseconds }',
            '        if (@(Get-Runspace | Where-Object { $_.RunspaceStateInfo.State -eq ''Opened'' }).Count -gt $open) { $leaked++ }',
            '    }',
            '    ''RESULT|race|'' + $lost.Count + ''|'' + $longest + ''|'' + ($lost -join '' '') + ''|'' + $leaked + ''|'' + $why',
            '    exit 0',
            '}',
            '$sw = [System.Diagnostics.Stopwatch]::StartNew()',
            '$o = ''ended by itself''',
            'try {',
            '    if ($Mode -eq ''rules'') {',
            '        $trying = @{ Now = ''the first thing'' }',
            '        Invoke-WithinAcquisitionDeadline -DeadlineMs 5000 -Trying $trying -Action {',
            '        $trying.Now = ''the second thing''',
            '        for ($i = 1; $i -le 3; $i++) { try { Start-Sleep -Seconds 60; break } catch { $did.caught++ } }',
            '        $did.after = 1',
            '        }',
            '    } else {',
            '        $PSDefaultParameterValues = Get-AcquisitionStallDefaults -Defaults $PSDefaultParameterValues',
            '        $note = Enable-AcquisitionReadBound',
            '        if ($note) { throw (''read bound not in place: '' + $note) }',
            '        Invoke-WithinAcquisitionDeadline -DeadlineMs 15000 -Action {',
            '        try { Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing } catch { $did.caught++ }',
            '        $did.after = 1',
            '        }',
            '    }',
            '} catch { $o = $_.Exception.GetType().Name + '': '' + $_.Exception.Message }',
            '''RESULT|'' + $o + ''|'' + $sw.ElapsedMilliseconds + ''|caught '' + $did.caught + '', after '' + $did.after + ''|'' + $seen'
        )
        $lib = Join-Path $script:ScriptsDir 'lib/lsp-common.ps1'
        $stallEp = New-Fu7Endpoint -Kind 'body' -Pieces @((New-Object byte[] 20000), (New-Object byte[] 1000)) -GapMs 600000
        $gone = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $gone.Start(1)
        $gonePort = ([System.Net.IPEndPoint]$gone.LocalEndpoint).Port
        $gone.Stop()
        $toUrls = @(
            ('nohead=http://127.0.0.1:' + (New-Fu7Endpoint -Kind 'hold').Port + '/x'),
            ('stall=http://127.0.0.1:' + (New-Fu7Endpoint -Kind 'body' -Pieces @((New-Object byte[] 1000), (New-Object byte[] 1000)) -GapMs 600000).Port + '/x'),
            ('reset=http://127.0.0.1:' + (New-Fu7Endpoint -Kind 'body' -Pieces @((New-Object byte[] 1000), (New-Object byte[] 1000), (New-Object byte[] 1000)) -GapMs 1000 -Reset).Port + '/x'),
            ('http502=http://127.0.0.1:' + (New-Fu7Endpoint -Kind 'refuse').Port + '/x'),
            ('refused=http://127.0.0.1:' + $gonePort + '/x')) -join ','
        $script:Fu7Controls = @(
            [pscustomobject]@{ Name = 'rules'; Ep = $null; Run = (Start-Fu7Child -Script $ctlScript -ScriptArgs @('-Lib', $lib, '-Mode', 'rules') -TempDir (Join-Path $ctlRoot 'tmp-r')) },
            [pscustomobject]@{ Name = 'race'; Ep = $null; Run = (Start-Fu7Child -Script $ctlScript -ScriptArgs @('-Lib', $lib, '-Mode', 'race') -TempDir (Join-Path $ctlRoot 'tmp-w')) },
            [pscustomobject]@{ Name = 'timeouts'; Ep = $null; Run = (Start-Fu7Child -Script $ctlScript -TempDir (Join-Path $ctlRoot 'tmp-t') `
                        -ScriptArgs @('-Lib', $lib, '-Mode', 'timeouts', '-Url', $toUrls, '-OutFile', (Join-Path $ctlRoot 'to.bin'))) },
            [pscustomobject]@{ Name = 'stalled-body'; Ep = $stallEp; Run = (Start-Fu7Child -Script $ctlScript -TempDir (Join-Path $ctlRoot 'tmp-b') `
                        -ScriptArgs @('-Lib', $lib, '-Mode', 'stalled-body', '-Url', ('http://127.0.0.1:' + $stallEp.Port + '/x'), '-OutFile', (Join-Path $ctlRoot 'body.bin'))) }
        )

        foreach ($k in $script:Fu7Cases) {
            $to = 'http://127.0.0.1:' + $k.Ep.Port
            if ($k.Via -eq 'Proxy') { $k.A = Start-Fu7Installer -Component $k.Component -DataRoot $k.Root -Proxy $to }
            elseif ($k.Via -eq 'ProxyMirror') { $k.A = Start-Fu7Installer -Component $k.Component -DataRoot $k.Root -Proxy $to -Mirror }
            elseif ($k.Via -eq 'Mirror') { $k.A = Start-Fu7Installer -Component $k.Component -DataRoot $k.Root -Server ($to + '/x') -Mirror -Bundle }
            else { $k.A = Start-Fu7Installer -Component $k.Component -DataRoot $k.Root -Server ($to + '/x') }
        }
        # Serve every endpoint; start each waiter once its A's first request has arrived. Done when every waiter (an A, where
        # there is none) and every control has ended, or after 300 s: at the base an A behind a trickle never ends.
        while ($script:Fu7Clock.ElapsedMilliseconds -lt 300000) {
            foreach ($ep in @($script:Fu7Endpoints)) { Update-Fu7Endpoint -Ep $ep }
            $open = 0
            foreach ($k in $script:Fu7Cases) {
                if ($k.Waiter -and $null -eq $k.B -and $k.Ep.Accepted -ge 1) { $k.B = Start-Fu7Installer -Component $k.Component -DataRoot $k.Root -Bundle }
                if ($null -ne $k.B) { if (-not $k.B.Process.HasExited) { $open++ } }
                elseif (-not $k.A.Process.HasExited) { $open++ }
            }
            foreach ($c in $script:Fu7Controls) { if (-not $c.Run.Process.HasExited) { $open++ } }
            if ($open -eq 0) { break }
            Start-Sleep -Milliseconds 100
        }
        foreach ($k in $script:Fu7Cases) { Complete-Fu7Child -Run $k.A; Complete-Fu7Child -Run $k.B }
        foreach ($c in $script:Fu7Controls) { Complete-Fu7Child -Run $c.Run }
        foreach ($k in $script:Fu7Cases) {
            $k | Add-Member -NotePropertyName Log -NotePropertyValue (Get-Fu7LogLine -Component $k.Component -DataRoot $k.Root)
            $bl = ''
            if ($k.Waiter) { $bl = '; B not started' }
            if ($null -ne $k.B) { $bl = ('; B exit ' + $k.B.ExitCode + ' after ' + $k.B.ElapsedMs + ' ms' + $(if ($k.B.Killed) { ' (stopped)' } else { '' })) }
            Write-Host ('FU7 ' + $k.Name + ': A exit ' + $k.A.ExitCode + ' after ' + $k.A.ElapsedMs + ' ms' + $(if ($k.A.Killed) { ' (stopped)' } else { '' }) + $bl +
                '; endpoint accepted ' + $k.Ep.Accepted + ' (refused ' + $k.Ep.Refused + ', Save-Package ' + $k.Ep.NuGetConnects + '), pieces sent ' + $k.Ep.Sent)
        }
        foreach ($c in $script:Fu7Controls) { Write-Host ('FU7 ' + $c.Name + ': ' + ($c.Run.StdOut.Trim()) + $(if ($c.Run.Killed) { ' (stopped after ' + $c.Run.ElapsedMs + ' ms)' } else { '' })) }
    }
    AfterAll {
        # Offline (ruling REL8-R1): the setup above started nothing.
        if ($script:Er4Offline) { return }
        foreach ($c in @($script:Fu7Held)) { try { $c.Close() } catch { $c = $null } }
        foreach ($ep in @($script:Fu7Endpoints)) { try { $ep.Listener.Stop() } catch { $ep = $null } }
    }

    It 'the deadline is 140 s, and leaves 40 s of another installer''s 180 s lock wait for what an install does after its acquisition' {
        Get-AcquisitionDeadlineMs | Should -Be ($script:Fu7DeadlineSec * 1000)
        # Ruling FU7-R2: the deadline, plus the longest hold measured after acquisition, plus 15 s, is within the wait. With the
        # installers' progress display off (ruling FU7-RC2, option P) that hold was 12.55 s at the leg's correction round 1
        # (Windows PowerShell 5.1, on a busy machine), so the sum is 167.55 s. This pins the two constants against each other.
        (Get-InstallLockWaitMs) - (Get-AcquisitionDeadlineMs) | Should -BeGreaterOrEqual 40000
    }

    It 'with every PSScriptAnalyzer request stalled -- a mirror, the download and the gallery fallback -- the stalled download is not tried again, the fallback is reached and stopped at the deadline, the first installer fails its existing loud way and releases the lock; the waiter installs' {
        # Review F2 of dispatch 000320 with a silent mirror in front: the mirror's 60 s, the download's first attempt's 60 s and,
        # since ruling FU7-RC2 (option N), no second attempt -- the gallery fallback comes next, and the deadline stops it.
        $k = @($script:Fu7Cases | Where-Object { $_.Name -eq 'pssa-stalled' })[0]
        ($null -ne $k.B) | Should -BeTrue -Because 'the waiter must have started while the first installer held the lock'
        $k.B.Killed | Should -BeFalse
        $k.B.ExitCode | Should -Be 0 -Because ('the waiter must not reach its 180 s lock bound (at the base it does); stderr: ' + $k.B.StdErr)
        $k.Ep.Accepted | Should -BeGreaterOrEqual 3 -Because 'the mirror, the download and the gallery fallback must each have reached the silent proxy'
        $k.A.Killed | Should -BeFalse -Because 'the first installer must end by itself'
        $k.A.ExitCode | Should -Be 1 -Because 'it ends in the existing exit 1'
        $k.A.StdErr | Should -Match 'ensure-pssa: failed to vendor PSScriptAnalyzer '
        $mirror = Get-Fu7GapSec -Lines $k.Log -From '^vendoring PSScriptAnalyzer ' -To '^artifact-source: mirror miss \('
        $mirror | Should -BeGreaterOrEqual ($script:Fu7BoundSec - 1) -Because 'the mirror keeps its own bound'
        $mirror | Should -BeLessOrEqual ($script:Fu7BoundSec + $script:Fu7MarginSec)
        $first = Get-Fu7GapSec -Lines $k.Log -From '^artifact-source: mirror miss \(' -To '^verified \.nupkg download attempt 1 of 3 failed: '
        $first | Should -BeGreaterOrEqual ($script:Fu7BoundSec - 1) -Because 'the first attempt keeps its own bound'
        $first | Should -BeLessOrEqual ($script:Fu7BoundSec + $script:Fu7MarginSec)
        $next = Get-Fu7GapSec -Lines $k.Log -From '^verified \.nupkg download attempt 1 of 3 failed: ' -To 'trying the gallery fallback'
        $next | Should -BeGreaterOrEqual 0 -Because 'the gallery fallback must be reached behind the silent download'
        $next | Should -BeLessOrEqual 1.9 -Because 'and at once: an attempt that used its whole bound is neither slept on nor tried again'
        $whole = Get-Fu7GapSec -Lines $k.Log -From '^vendoring PSScriptAnalyzer ' -To '^verified \.nupkg method failed \(download/expand\): acquisition did not finish within 140 s of its first request; it was stopped while trying the gallery fallback, '
        $whole | Should -BeGreaterOrEqual ($script:Fu7DeadlineSec - 1) -Because 'the acquisition is stopped at the deadline, not before'
        $whole | Should -BeLessOrEqual ($script:Fu7DeadlineSec + $script:Fu7MarginSec) -Because 'and not after it'
        $log = (@($k.Log) | ForEach-Object { $_.Text }) -join "`n"
        $log | Should -Not -Match 'attempt 2 of 3' -Because 'the stalled download is not tried again'
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1
        Get-Er4Count -Text $log -Pattern 'vendored at .*\(source: bundle\)' | Should -Be 1
        @(Get-Er4InstallProblem -Component 'pssa' -DataRoot $k.Root) | Should -BeNullOrEmpty
    }

    It 'a <Component> download that keeps receiving but never finishes is stopped at the deadline, fails its existing loud way and releases the lock; the waiter installs' -ForEach @(
        @{ Component = 'pses'; Name = 'pses-trickle'; Start = '^Bootstrapping PSES '; Stop = '^PSES bootstrap FAILED: acquisition did not finish within 140 s of its first request; it was stopped while trying the direct download, '; Err = 'ensure-pses: PSES bootstrap failed for .*stopped while trying the direct download'; Done = 'PSES bootstrap complete \(source: bundle\)' },
        @{ Component = 'pssa'; Name = 'pssa-trickle'; Start = '^vendoring PSScriptAnalyzer '; Stop = '^verified \.nupkg method failed \(download/expand\): acquisition did not finish within 140 s of its first request; it was stopped while trying the direct download, '; Err = 'ensure-pssa: failed to vendor PSScriptAnalyzer '; Done = 'vendored at .*\(source: bundle\)' }
    ) {
        $k = @($script:Fu7Cases | Where-Object { $_.Name -eq $Name })[0]
        ($null -ne $k.B) | Should -BeTrue -Because 'the waiter must have started while the first installer held the lock'
        $k.B.Killed | Should -BeFalse
        $k.B.ExitCode | Should -Be 0 -Because ('the waiter must not reach its 180 s lock bound (at the base it does); stderr: ' + $k.B.StdErr)
        $k.Ep.Accepted | Should -Be 1 -Because 'it is one download, which its own stall bound never ends'
        $k.Ep.Sent | Should -BeGreaterOrEqual 3 -Because 'the download must have kept receiving, a piece every 35 s'
        $k.A.Killed | Should -BeFalse -Because 'the first installer must end by itself (at the base it does not)'
        $k.A.ExitCode | Should -Be 1 -Because 'it ends in the existing exit 1'
        $k.A.StdErr | Should -Match $Err
        $whole = Get-Fu7GapSec -Lines $k.Log -From $Start -To $Stop
        $whole | Should -BeGreaterOrEqual ($script:Fu7DeadlineSec - 1) -Because 'the acquisition is stopped at the deadline, not before'
        $whole | Should -BeLessOrEqual ($script:Fu7DeadlineSec + $script:Fu7MarginSec) -Because 'and not after it'
        $log = (@($k.Log) | ForEach-Object { $_.Text }) -join "`n"
        $log | Should -Not -Match 'attempt \d of 3 failed' -Because 'the stop ends the download where it stands'
        Get-Er4Count -Text $log -Pattern 'waited \d+ ms for install lock' | Should -Be 1
        Get-Er4Count -Text $log -Pattern $Done | Should -Be 1
        @(Get-Er4InstallProblem -Component $Component -DataRoot $k.Root) | Should -BeNullOrEmpty
    }

    It 'a mirror that keeps receiving but never finishes is stopped at the deadline too, and the failure says that the mirror was being tried; the bundle behind it is not tried' {
        # Review F4 of dispatch 000322: the stop ends the mirror fetch inside Resolve-PinnedArtifactSource, whose notes are lost
        # with it, so the message itself must name the source. That no further source is tried is ruling FU7-R1's letter.
        $k = @($script:Fu7Cases | Where-Object { $_.Name -eq 'pses-mirror' })[0]
        $k.A.Killed | Should -BeFalse -Because 'the installer must end by itself (at the base it does not)'
        $k.A.ExitCode | Should -Be 1
        $k.Ep.Accepted | Should -Be 1 -Because 'the mirror is asked once'
        $k.Ep.Sent | Should -BeGreaterOrEqual 3 -Because 'the mirror must have kept sending, a piece every 35 s'
        $k.A.StdErr | Should -Match 'ensure-pses: PSES bootstrap failed for .*stopped while trying the mirror or bundle'
        $whole = Get-Fu7GapSec -Lines $k.Log -From '^Bootstrapping PSES ' -To '^PSES bootstrap FAILED: acquisition did not finish within 140 s of its first request; it was stopped while trying the mirror or bundle, '
        $whole | Should -BeGreaterOrEqual ($script:Fu7DeadlineSec - 1)
        $whole | Should -BeLessOrEqual ($script:Fu7DeadlineSec + $script:Fu7MarginSec)
        ((@($k.Log) | ForEach-Object { $_.Text }) -join "`n") | Should -Not -Match 'resolved from bundle'
        @(Get-Er4InstalledAnything -Component 'pses' -DataRoot $k.Root) | Should -BeNullOrEmpty -Because 'nothing was installed and no partial archive is left'
    }

    It 'what the installers rely on: the wrapped block reads its caller and hands back its last line, fails as it would inline, and ends where it stands when it is stopped' {
        $c = @($script:Fu7Controls | Where-Object { $_.Name -eq 'rules' })[0]
        $c.Run.Killed | Should -BeFalse
        $f = $c.Run.StdOut.Trim().Split('|')
        $f.Count | Should -Be 5 -Because ('the library under test must have the deadline: ' + $c.Run.StdOut + $c.Run.StdErr)
        $f[4] | Should -BeExactly 'handed back inside; read the caller variable and function; the caller keeps outside; a failure as inline'
        $f[1] | Should -BeExactly 'TimeoutException: acquisition did not finish within 5 s of its first request; it was stopped while trying the second thing, and no further attempt or source was tried'
        [long]$f[2] | Should -BeGreaterOrEqual 4900 -Because 'not before the deadline'
        [long]$f[2] | Should -BeLessOrEqual 25000 -Because 'the 60 s sleep is interrupted'
        $f[3] | Should -BeExactly 'caught 0, after 0' -Because 'the block''s own catch, its loop and the rest of it do not run'
    }

    It 'a body read that has stalled is cut at the deadline, not at its own 60 s bound (a pipeline stop alone does not reach it on Windows PowerShell 5.1)' {
        $c = @($script:Fu7Controls | Where-Object { $_.Name -eq 'stalled-body' })[0]
        $c.Run.Killed | Should -BeFalse
        $f = $c.Run.StdOut.Trim().Split('|')
        $f.Count | Should -Be 5 -Because ('the library under test must have the deadline: ' + $c.Run.StdOut + $c.Run.StdErr)
        $c.Ep.Sent | Should -Be 1 -Because 'the body must have stopped after its first piece'
        $f[1] | Should -BeExactly 'TimeoutException: acquisition did not finish within 15 s of its first request; it was stopped, and no further attempt or source was tried'
        [long]$f[2] | Should -BeGreaterOrEqual 14900 -Because 'not before the deadline'
        [long]$f[2] | Should -BeLessOrEqual 40000 -Because 'the stalled read would last 60 s by itself'
        $f[3] | Should -BeExactly 'caught 0, after 0'
    }

    It 'a stop that falls while the gallery fallback''s wrapper sets up its own watcher still stops what that wrapper runs, and leaves none of its runspaces open -- 24 runs, each deadline falling 2 to 70 ms after the wrapper is called' {
        # Ruling FU7-RC2, option W: Invoke-WithinAcquisitionStallBound hands its pipeline to the deadline's watcher. Without the
        # handover the stop missed that pipeline in about a third of such runs (the successor run's review of dispatch 000322,
        # F2), which then ran on to the wrapped call's own bound; with the handover made before the wrapper's try, a stop that took
        # effect at it skipped the finally that disposes the wrapper's watcher (this dispatch's correction round, 9 and 4 of 24).
        $c = @($script:Fu7Controls | Where-Object { $_.Name -eq 'race' })[0]
        $c.Run.Killed | Should -BeFalse
        $f = $c.Run.StdOut.Trim().Split('|')
        $f.Count | Should -Be 7 -Because ('the library under test must have the deadline: ' + $c.Run.StdOut + $c.Run.StdErr)
        $f[6] | Should -BeNullOrEmpty -Because 'the stall bound''s types must have been built, or the wrapper runs its block inline and this shows nothing'
        $f[2] | Should -Be '0' -Because ('no stop may be lost (the leads, in ms, of the runs that lost it: ' + $f[4] + ')')
        [long]$f[3] | Should -BeLessThan 6000 -Because 'every run, the longest included, ends well before the wrapped call''s own 10 s bound'
        $f[5] | Should -Be '0' -Because 'no run may leave a runspace of the wrapper open (its finally not run)'
    }

    It 'what option N relies on: a timeout that ends a request is told from other failures, by type -- a response that never comes and a body that stops are timeouts; a cut, an HTTP error and a refusal are not' {
        # Ruling FU7-RC2's option N drops the retry of an attempt that used its whole stall bound, and only of it (review R1 of the
        # leg's correction round: an attempt that ran for a minute and then failed another way was taken for one).
        $c = @($script:Fu7Controls | Where-Object { $_.Name -eq 'timeouts' })[0]
        $c.Run.Killed | Should -BeFalse
        $f = $c.Run.StdOut.Trim().Split('|')
        $f.Count | Should -Be 3 -Because ('the library under test must have the deadline and Test-AcquisitionStallTimeout: ' + $c.Run.StdOut + $c.Run.StdErr)
        $said = @{}
        foreach ($one in $f[2].Split(';')) { $kv = $one.Split('='); $said[$kv[0]] = $kv[1] }
        $said['nohead'] | Should -Be 'True' -Because 'a response that never comes ends in a timeout'
        $said['stall'] | Should -Be 'True' -Because 'a body read that waits out its bound ends in a timeout'
        $said['reset'] | Should -Not -Be 'True' -Because 'a body cut by a reset is no timeout (Windows PowerShell 5.1 takes it for a finished body: none)'
        $said['http502'] | Should -Be 'False'
        $said['refused'] | Should -Be 'False'
    }

    It 'CONTROL: a direct PSScriptAnalyzer download that keeps receiving and is cut after a minute is tried again: only a timeout uses up the bound (PowerShell 7)' -Skip:($PSVersionTable.PSEdition -ne 'Core') {
        # Windows PowerShell 5.1's web cmdlet takes a body cut short for a finished one, so no such failure reaches its retry loop.
        $k = @($script:Fu7Cases | Where-Object { $_.Name -eq 'pssa-reset' })[0]
        $k.A.Killed | Should -BeFalse -Because 'the installer must end by itself'
        $first = Get-Fu7GapSec -Lines $k.Log -From '^vendoring PSScriptAnalyzer ' -To '^verified \.nupkg download attempt 1 of 3 failed: '
        $first | Should -BeGreaterOrEqual ($script:Fu7BoundSec - 1) -Because 'the first attempt must have run for the bound, or the case shows nothing'
        $k.Ep.Accepted | Should -BeGreaterOrEqual 2 -Because 'an attempt cut after a minute of receiving must be tried again'
        ((@($k.Log) | ForEach-Object { $_.Text }) -join "`n") | Should -Match 'attempt 2 of 3 failed' -Because 'the second attempt must have been made, and cut in its turn'
    }

    It 'CONTROL: a slow <Component> download that keeps receiving and finishes within the deadline -- 90 s, 45 s between pieces -- is not cut off and installs' -ForEach @(
        @{ Component = 'pses'; Name = 'pses-slow'; Start = '^Bootstrapping PSES '; Done = '^PSES bootstrap complete \(source: download\)\.$' },
        @{ Component = 'pssa'; Name = 'pssa-slow'; Start = '^vendoring PSScriptAnalyzer '; Done = '^PSSA .* vendored at .*\(source: download\)$' }
    ) {
        $k = @($script:Fu7Cases | Where-Object { $_.Name -eq $Name })[0]
        $k.Ep.Accepted | Should -Be 1 -Because 'one download, not retried'
        $k.Ep.Sent | Should -Be 3
        $k.A.Killed | Should -BeFalse
        $k.A.ExitCode | Should -Be 0 -Because ('a download that finishes in time is never cut off; stderr: ' + $k.A.StdErr)
        $k.A.StdOut | Should -BeNullOrEmpty -Because 'an installer says nothing on stdout'
        $took = Get-Fu7GapSec -Lines $k.Log -From $Start -To $Done
        $took | Should -BeGreaterOrEqual 89 -Because 'the download must have taken the 90 s of its schedule, or this control shows nothing'
        ((@($k.Log) | ForEach-Object { $_.Text }) -join "`n") | Should -Not -Match 'failed|FAILED'
        @(Get-Er4InstallProblem -Component $Component -DataRoot $k.Root) | Should -BeNullOrEmpty
    }

    It 'CONTROL: a gallery fallback that stalls is still stopped by its own 60 s bound when the deadline is further off; the waiter installs' {
        # The assertions dispatch 000320 made of its fallback case, which stalls the download's first attempt too and, with the
        # deadline at 140 s (ruling FU7-RC2), makes them again; here every attempt is refused at once, so the deadline is further off.
        # A refusal comes back at once, so it is still tried again: option N of that ruling drops only the retry of a stalled attempt.
        $k = @($script:Fu7Cases | Where-Object { $_.Name -eq 'pssa-fallback' })[0]
        $k.Ep.Refused | Should -BeGreaterOrEqual 3 -Because 'the download''s three attempts must have been refused'
        $k.Ep.NuGetConnects | Should -BeGreaterOrEqual 1 -Because 'the gallery fallback must have reached the proxy'
        $k.A.Killed | Should -BeFalse
        $k.A.ExitCode | Should -Be 1 -Because 'a failed fallback ends in the existing exit 1'
        $k.A.StdErr | Should -Match 'ensure-pssa: failed to vendor PSScriptAnalyzer '
        $fallback = Get-Fu7GapSec -Lines $k.Log -From 'trying the gallery fallback' -To '^verified \.nupkg method failed \(download/expand\): no byte received for 60 s'
        $fallback | Should -BeGreaterOrEqual ($script:Fu7BoundSec - 1) -Because 'the fallback is stopped at the bound, not before'
        $fallback | Should -BeLessOrEqual ($script:Fu7BoundSec + $script:Fu7MarginSec)
        ($null -ne $k.B) | Should -BeTrue
        $k.B.Killed | Should -BeFalse
        $k.B.ExitCode | Should -Be 0 -Because ('the waiter installs once the lock is released; stderr: ' + $k.B.StdErr)
        @(Get-Er4InstallProblem -Component 'pssa' -DataRoot $k.Root) | Should -BeNullOrEmpty
    }
}

# ------------------------------------------------------------------------------------------------------
# FU7's race control, made deterministic (dispatch 000327, item E). The 'race' control above guards option W
# by chance: its 24 deadlines fall 2 to 70 ms after the gallery fallback's wrapper (Invoke-WithinAcquisitionStallBound)
# is called, and without W it fails only when one of them happens to fall where a stop is lost -- after the wrapper's
# last PowerShell command and before PowerShell registers the wrapper's pipeline with the runspace. Its RED control,
# W taken out, went red in 2 of 5 runs (dispatch 000322).
#
# HERE THE STOP IS HELD UNTIL THE WRAPPER IS THERE, on every run, through the test's own stand-ins (in a child of this
# host, against the shipped library, unchanged):
#   1. The block takes the deadline state's lock. The deadline's watcher sets Fired before it stops anything, and a
#      synchronized hashtable takes that lock to set a value: the stop cannot start.
#   2. A stand-in for the wrapper's one Get-Variable call -- the line that reads $deadlineState for option W -- makes the
#      real call, then puts a handler on the wrapper's pipeline. PowerShell raises its 'Running' state on this thread
#      inside Invoke(), before it registers the pipeline (PowerShell.Prepare, then PipelineBase.CoreInvoke).
#   3. The handler lets the lock go and waits until the stop has been carried out: the stop thread stops the pipelines
#      nested in the deadline's (none is registered yet), marks the deadline's pipeline stopping, and then calls
#      StopProcessing on each command running in it -- the test's own cmdlet among them (Invoke-HeldStopBlock), which
#      sets what the handler waits on (LocalPipeline.StopHelper, PipelineStopper.Stop, PipelineProcessor.Stop).
#   4. Invoke() goes on and the wrapper's pipeline runs: only option W's handover lets the deadline's watcher stop it.
#      Without W it runs on to its own 10 s bound.
# Without W it fails on every run; with W it passes on every run (both hosts, dispatch 000327). "Without W" is dispatch
# 000322's red-noW: the handover ($stallOuter.Inner = $stallNested) removed and W's read -- the Get-Variable call the
# stand-in rides on -- kept. With the read gone too, or rewritten as anything but a Get-Variable call, the stand-in never
# puts its handler on and the case fails on its own record of the arrangement (the counts below), not on a lost stop.
# Every hold is on a fact. The one assumption: the block takes the lock within the deadline, which is 2 s here so that a
# slow start of the block is not a race; the case checks on every run that the arrangement was made, so a slower host
# fails it loudly, never vacuously.
# ------------------------------------------------------------------------------------------------------

Describe 'FU7 deadline, option W held: a stop held until the gallery fallback''s wrapper starts its pipeline still stops what that wrapper runs, on every run (dispatch 000327)' {
    BeforeEach { if ($script:Er4Offline) { Set-ItResult -Skipped -Because $script:Er4Offline } }
    BeforeAll {
        # Offline (ruling REL8-R1, dispatch 000332): every test in this file is skipped, so nothing here is started.
        if ($script:Er4Offline) { return }
        $script:HeldRuns = 6
        $root = New-Er4Root -Tag 'f7hd'
        $script:HeldTypes = Join-Path $root 'held-types.cs'
        Set-Content -LiteralPath $script:HeldTypes -Encoding ascii -Value @'
using System;
using System.Collections;
using System.Management.Automation;
using System.Threading;
namespace PowerShellLspTests.HeldStop {
    public static class Hold {
        private static object root;
        public static readonly ManualResetEventSlim StopSeen = new ManualResetEventSlim(false);
        public static int Attached;
        public static int Reached;
        public static int Released;
        public static int Held;
        // The block, on the thread that runs it: take the deadline state's lock, so its watcher cannot set Fired.
        public static void Take(Hashtable deadlineState) {
            StopSeen.Reset();
            object r = deadlineState.SyncRoot;
            Monitor.Enter(r);
            root = r;
        }
        // The block's finally: let the lock go if the handler has not.
        public static void Drop() {
            object r = root;
            if (r != null && Monitor.IsEntered(r)) { Monitor.Exit(r); }
            root = null;
        }
        public static void Attach(PowerShell pipeline) {
            pipeline.InvocationStateChanged += OnState;
            Interlocked.Increment(ref Attached);
        }
        // On this thread, inside Invoke(), before the pipeline is registered: let the stop go, and wait until it has
        // been carried out (the cmdlet below is told to stop only after that).
        private static void OnState(object sender, PSInvocationStateChangedEventArgs e) {
            if (e.InvocationStateInfo.State != PSInvocationState.Running) { return; }
            Interlocked.Increment(ref Reached);
            object r = root;
            if (r != null && Monitor.IsEntered(r)) { Monitor.Exit(r); Interlocked.Increment(ref Released); }
            if (StopSeen.Wait(30000)) { Interlocked.Increment(ref Held); }
        }
    }
    [Cmdlet(VerbsLifecycle.Invoke, "HeldStopBlock")]
    public class InvokeHeldStopBlockCommand : PSCmdlet {
        [Parameter(Mandatory = true)]
        public ScriptBlock Action { get; set; }
        protected override void ProcessRecord() {
            foreach (PSObject o in Action.Invoke()) { WriteObject(o); }
        }
        protected override void StopProcessing() { Hold.StopSeen.Set(); }
    }
}
'@
        $script:HeldScript = Join-Path $root 'held-control.ps1'
        Set-Content -LiteralPath $script:HeldScript -Encoding ascii -Value @'
param([string]$Lib, [string]$TypesFile, [int]$Runs)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. $Lib
if ($null -eq (Get-Command Invoke-WithinAcquisitionDeadline -ErrorAction SilentlyContinue)) { 'RESULT|no deadline in this tree'; exit 0 }
$why = Initialize-AcquisitionNetTypes
Add-Type -TypeDefinition ([System.IO.File]::ReadAllText($TypesFile))
Import-Module -Assembly ([PowerShellLspTests.HeldStop.Hold].Assembly)
$armed = @{ On = $false }
function Get-Variable {
    # The stand-in for the one Get-Variable call in Invoke-WithinAcquisitionStallBound: the real call, then, once a run,
    # the handler on the wrapper's pipeline ($stallNested, read through the scopes as the wrapper reads $deadlineState).
    $value = Microsoft.PowerShell.Utility\Get-Variable @args
    if ($armed.On -and (@($args) -contains 'deadlineState')) {
        $armed.On = $false
        [PowerShellLspTests.HeldStop.Hold]::Attach($stallNested)
    }
    $value
}
$lost = @()
$longest = 0L
$leaked = 0
for ($i = 0; $i -lt $Runs; $i++) {
    $open = @(Get-Runspace | Where-Object { $_.RunspaceStateInfo.State -eq 'Opened' }).Count
    $armed.On = $true
    $one = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $null = Invoke-WithinAcquisitionDeadline -DeadlineMs 2000 -Action {
            [PowerShellLspTests.HeldStop.Hold]::Take($deadlineState)
            try {
                Invoke-HeldStopBlock -Action { Invoke-WithinAcquisitionStallBound -StallMs 10000 -Action { Start-Sleep -Seconds 60 } }
            } finally { [PowerShellLspTests.HeldStop.Hold]::Drop() }
        }
    } catch { $armed.On = $false }
    if ($one.ElapsedMilliseconds -ge 6000) { $lost += $one.ElapsedMilliseconds }
    if ($one.ElapsedMilliseconds -gt $longest) { $longest = $one.ElapsedMilliseconds }
    if (@(Get-Runspace | Where-Object { $_.RunspaceStateInfo.State -eq 'Opened' }).Count -gt $open) { $leaked++ }
}
'RESULT|held|' + $lost.Count + '|' + $longest + '|' + ($lost -join ' ') + '|' + $leaked + '|' + $why + '|' +
    [PowerShellLspTests.HeldStop.Hold]::Attached + '|' + [PowerShellLspTests.HeldStop.Hold]::Reached + '|' +
    [PowerShellLspTests.HeldStop.Hold]::Released + '|' + [PowerShellLspTests.HeldStop.Hold]::Held
exit 0
'@
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:HostExe
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        Add-ProcessArguments $psi @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:HeldScript,
            '-Lib', (Join-Path $script:ScriptsDir 'lib/lsp-common.ps1'), '-TypesFile', $script:HeldTypes, '-Runs', [string]$script:HeldRuns)
        $p = [System.Diagnostics.Process]::Start($psi)
        [void]$script:Er4Children.Add($p)
        $out = $p.StandardOutput.ReadToEndAsync()
        $err = $p.StandardError.ReadToEndAsync()
        # A guard on a child that hangs, never the measure: six runs end in about 20 s with W, in about 80 s without it.
        $script:HeldDone = $p.WaitForExit(300000)
        if (-not $script:HeldDone) { try { $p.Kill() } catch { }; [void]$p.WaitForExit(15000) }
        [void]$out.Wait(5000); [void]$err.Wait(5000)
        $script:HeldOut = [string]$out.Result
        $script:HeldErr = [string]$err.Result
        Write-Host ('FU7 held: ' + $script:HeldOut.Trim())
    }

    It 'the stop is held until the wrapper starts its pipeline -- after its last command, before the runspace registers it -- and still stops it, on every one of 6 runs: none lost, none leaves a runspace open' {
        $script:HeldDone | Should -BeTrue -Because ('the control must end by itself; stderr: ' + $script:HeldErr)
        $line = @($script:HeldOut -split "`r?`n" | Where-Object { $_.StartsWith('RESULT|') })
        $line.Count | Should -Be 1 -Because ('one result line; stdout: ' + $script:HeldOut + ' stderr: ' + $script:HeldErr)
        $f = $line[0].Split('|')
        $f.Count | Should -Be 11 -Because ('the library under test must have the deadline: ' + $line[0])
        $f[6] | Should -BeNullOrEmpty -Because 'the stall bound''s types must have been built, or the wrapper runs its block inline and this shows nothing'
        # The arrangement, as the stand-ins recorded it: on every run the handler was put on the wrapper's pipeline, was
        # reached as that pipeline started, let the held stop go, and saw it carried out before the pipeline ran.
        [int]$f[7] | Should -Be $script:HeldRuns -Because 'the stand-in must have put the handler on the wrapper''s pipeline on every run'
        [int]$f[8] | Should -Be $script:HeldRuns -Because 'the handler must have been reached as the pipeline started, on every run'
        [int]$f[9] | Should -Be $script:HeldRuns -Because 'the stop must have been held until then, on every run'
        [int]$f[10] | Should -Be $script:HeldRuns -Because 'the stop must have been carried out before the pipeline ran, on every run'
        $f[2] | Should -Be '0' -Because ('no stop may be lost (the runs that lost it took, in ms: ' + $f[4] + ')')
        [long]$f[3] | Should -BeLessThan 6000 -Because 'every run, the longest included, ends well before the wrapped call''s own 10 s bound'
        $f[5] | Should -Be '0' -Because 'no run may leave a runspace of the wrapper open'
    }
}
