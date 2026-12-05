#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# No progress display (dispatch 000322, owner ruling FU7-RC2, option P): no one sees an installer's, and on
# Windows PowerShell 5.1 drawing it took most of a download's time and most of an extraction's.
$ProgressPreference = 'SilentlyContinue'

# ensure-pssa.ps1 -- idempotent vendor of a PINNED PSScriptAnalyzer (PSSA) into
# CLAUDE_PLUGIN_DATA/modules. PSES emits only parser errors without PSSA on its
# module path; PSSA supplies the lint/semantic rule diagnostics. The daemon
# prepends this dir to the PSES child's PSModulePath so the analyzer pass runs.
#
# Pin: resolved against the PowerShell Gallery latest stable on 2026-06-05. To
# bump, change $PssaVersion (and the PSES pin lives in ensure-pses.ps1). See
# README "Pinned versions". Do not invent a version.
#
# Silent on stdout; logs to CLAUDE_PLUGIN_DATA/logs/ensure-pssa.log. No-op once a
# matching pinned version is vendored and importable.
#
# Author: Mike Andersen / powershell-lsp plugin.

. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')

$PssaVersion = '1.25.0'
# SHA-256 of the pinned PSScriptAnalyzer .nupkg from the PowerShell Gallery, computed with
# Get-FileHash on the REAL 1.25.0 download (dispatch 000046, Gap B L2). The .nupkg is verified
# against this AFTER download and BEFORE expansion; a mismatch FAILS CLOSED. Recompute with
# Get-FileHash if $PssaVersion is bumped -- never invent or guess it.
$PssaSha256 = '14E634C828EB98EFB9F40B2918BA90F139ED5ECCDF663A2A747736D996995D60'

# Explicit User-Agent for the Gallery download (dispatch 000047). The PowerShell Gallery / Azure CDN
# has been observed to intermittently 403 GitHub-Actions egress IPs; an explicit UA is a cheap hedge.
# It is NOT the root cause -- both CI windows legs already fetch under pwsh 7 with the same default
# UA -- so the bounded retry on the download (Method 1) is the actual transient-403 mitigation.
$PssaUserAgent = 'powershell-lsp-plugin (ensure-pssa)'

# The PowerShell Gallery NuGet v2 feed, used by the gallery-fallback LAYER below (dispatch
# 000279, ruling R10 = ENTERPRISE-PROGRAM-DOCKET R-C option (a)). PackageManagement's own
# transport is a genuinely different route to the same bytes than Invoke-WebRequest -- it
# honours NuGet/proxy configuration this script does not read -- which is the whole reason a
# fallback exists. It is named explicitly rather than resolved through a registered
# PSRepository so the fallback depends on nothing an operator may have unregistered.
$PssaGallerySource = 'https://www.powershellgallery.com/api/v2'

# Pinned-.nupkg cache (dispatch 000049): the STRUCTURAL cure for the 000047 PowerShell Gallery /
# Azure-CDN egress flake. When POWERSHELL_LSP_PSSA_CACHE names a directory, the pinned .nupkg is
# restored from there on a cache HIT (so the Gallery is contacted ONLY on a miss) and saved there
# after a verified miss. CI wires this to actions/cache (keyed pssa-<os>-<version>-<sha256>) so the
# windows-powershell (5.1) leg is structurally unable to flake on Gallery egress. TWO load-bearing
# invariants keep the pin the ONLY trust anchor:
#   1. VERIFY ON EVERY HIT -- a restored .nupkg is run through the SAME Test-PinnedFileHash gate,
#      byte-for-byte as a fresh download, BEFORE use. A poisoned/stale cache entry (right name,
#      wrong bytes) fails CLOSED exactly like a tampered download. The cache is a transport
#      optimization, NEVER a trust shortcut.
#   2. KEY BINDS TO THE PIN -- the cached filename embeds BOTH $PssaVersion AND $PssaSha256, so a
#      pin bump (version or hash) yields a different filename: a guaranteed miss, never a stale
#      draw. (CI's actions/cache key binds to the same pin; the filename binds it on every path.)
# When the env var is UNSET (the default for a normal install) there is no cache and acquisition is
# byte-identical to the 000047 path.
function Get-PssaCachedNupkgPath {
    $cacheDir = $env:POWERSHELL_LSP_PSSA_CACHE
    if ([string]::IsNullOrWhiteSpace($cacheDir)) { return '' }
    return (Join-Path $cacheDir ('PSScriptAnalyzer-' + $PssaVersion + '-' + $PssaSha256 + '.nupkg'))
}

$dataRoot = Get-PluginDataRoot
if ([string]::IsNullOrWhiteSpace($dataRoot)) { return }

$vendorDir = Get-PssaModuleDir
$logDir = Get-LogDir
New-ContainedDirectory -Path $logDir
$log = Join-Path $logDir 'ensure-pssa.log'
$marker = Join-Path $vendorDir ('.pssa-' + $PssaVersion + '.ok')

function Write-Log([string]$m) {
    try { ('[' + (Get-Date -Format 'o') + '] ' + $m) | Out-File -FilePath $log -Append -Encoding ascii } catch { }
}

function Find-PssaManifest([string]$searchRoot) {
    if (-not (Test-Path -LiteralPath $searchRoot)) { return $null }
    Get-ChildItem -LiteralPath $searchRoot -Recurse -Filter 'PSScriptAnalyzer.psd1' -File -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } | Select-Object -First 1
}

function Test-PssaImportable {
    $manifest = Find-PssaManifest $vendorDir
    if ($null -eq $manifest) { return $false }
    try {
        $data = Import-PowerShellDataFile -LiteralPath $manifest.FullName
        if ($data.ModuleVersion -ne $PssaVersion) {
            Write-Log ('found PSSA ' + $data.ModuleVersion + ' but pin is ' + $PssaVersion)
            return $false
        }
        Import-Module $manifest.FullName -Force -ErrorAction Stop
        return ($null -ne (Get-Command Invoke-ScriptAnalyzer -ErrorAction Stop))
    } catch {
        Write-Log ('import check failed: ' + $_.Exception.Message)
        return $false
    }
}

# Fast path: pinned version already vendored and importable.
if ((Test-Path -LiteralPath $marker) -and (Test-PssaImportable)) {
    Write-Log ('PSSA ' + $PssaVersion + ' already vendored; no-op.')
    return
}

# ONE INSTALLER AT A TIME (dispatch 000316, owner rulings ER4-R2 and ER4-R3). Taken AFTER the
# fast path above, which stays lock-free, and held from before any staging until after the
# marker is written: the delete-and-copy into the shared final directory below runs only while
# holding it. A wait that reaches the bound fails the way this script already fails -- stderr,
# then exit 1 -- naming the lock, and vendors nothing.
$installLock = Enter-InstallLock -Path (Get-InstallLockPath -DataRoot $dataRoot -Component 'pssa') `
    -TimeoutMs (Get-InstallLockWaitMs)
if (-not $installLock.Acquired) {
    $lockMsg = 'install lock ' + $installLock.Path + ' not acquired: ' + $installLock.Error +
        '; nothing was vendored'
    [Console]::Error.WriteLine('ensure-pssa: failed to vendor PSScriptAnalyzer ' + $PssaVersion + ' (' + $lockMsg + '); see ' + $log)
    Write-Log ('FAILED to vendor PSScriptAnalyzer (pid ' + $PID + '): ' + $lockMsg)
    exit 1
}
if ($installLock.Waited) {
    Write-Log ('waited ' + $installLock.WaitedMs + ' ms for install lock ' + $installLock.Path + ' (pid ' + $PID + ')')
}
# RE-CHECK under the lock: an arrival that waited finds the work another installer just did.
if ((Test-Path -LiteralPath $marker) -and (Test-PssaImportable)) {
    Write-Log ('PSSA ' + $PssaVersion + ' marker found under the install lock (pid ' + $PID +
        '): another installer completed it; nothing to do.')
    Exit-InstallLock -Lock $installLock
    return
}
# Leftovers of an installer that died -- its per-process staging directory, which lives under
# the data root so that this lock covers it -- are removed here and only here (ER4-R3).
$leftover = Remove-InstallStagingLeftover -DataRoot $dataRoot -Pattern @('^pssa-stage-[0-9a-f]{8}$')
foreach ($n in $leftover.Removed) { Write-Log ('removed staging a stopped installer left behind: ' + $n) }
foreach ($n in $leftover.Kept) { Write-Log ('could not remove leftover staging (ignored; staging names are per-process): ' + $n) }

New-ContainedDirectory -Path $vendorDir
Write-Log ('vendoring PSScriptAnalyzer ' + $PssaVersion)
$installed = $false
# Declared BEFORE the try (dispatch 000244), the same StrictMode discipline ensure-pses.ps1
# applies to its staging paths: Method 1 can throw before the layering block runs, and the
# marker write and the gallery-fallback layer below both read this. Referencing an unset
# variable under Set-StrictMode -Version Latest is a terminating error, so it is initialized once.
$sourceLayer = ''

# Method 1 (PRIMARY, hash-verified -- dispatch 000046 Gap B L2): download the pinned .nupkg,
# verify it against $PssaSha256, then expand. The VERIFIED path is primary on purpose so the
# integrity pin is LOAD-BEARING (it gates the install on the happy path) rather than bypassed
# by an unverified installer. A hash MISMATCH is a tamper signal -> FAIL CLOSED immediately
# (exit 1, loud, NO retry, NO fallback to an unverified install). A DOWNLOAD failure (offline /
# proxy / a transient Gallery 403) falls through to the gallery-fallback LAYER, which acquires the
# same pinned .nupkg over PackageManagement's transport and feeds it to the SAME pin gate. Layout
# is identical to the prior nupkg path (vendorDir/PSScriptAnalyzer/<version>), so Find-PssaManifest
# resolves it unchanged.
#
# 000279 (ruling R10 = docket R-C option (a)): there is NO LONGER an unverified acquisition route.
# Until this dispatch the fallback was Save-Module, which leaves an EXTRACTED module tree and no
# .nupkg, so the pinned SHA-256 -- a digest OF THE .nupkg -- could not be computed from what it
# produced, and those bytes were installed on the Gallery's publisher/catalog integrity alone.
# Save-Package over the NuGet provider retrieves the .nupkg ITSELF (measured: the file it saves
# for PSScriptAnalyzer 1.25.0 hashes to exactly $PssaSha256), so the fallback now enters the
# SINGLE Test-PinnedFileHash gate below as one more layer and fails closed identically. The
# consequence is deliberate: a fallback whose bytes cannot be verified no longer installs.
#
# 000047: the DOWNLOAD (only) is wrapped in a bounded retry. The PowerShell Gallery / Azure CDN
# intermittently 403s GitHub-Actions egress IPs -- observed on one CI leg while the others fetched
# the identical request (same pwsh 7, same User-Agent) fine, so it is an egress/CDN flake, NOT a
# host- or UA-specific fault. The retry lets a transient 403 self-recover; an explicit User-Agent is
# also set as a cheap hedge. CRITICAL: the retry re-attempts the network fetch ONLY -- the pin is
# still checked exactly once, AFTER a fetch succeeds, and a hash MISMATCH never retries and never
# falls back; it fails closed. The retried bytes are the SAME pinned artifact (the pin re-verifies them).
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    # PER-PROCESS STAGING UNDER THE DATA ROOT (ER4-R3). It was already per-process, but in the
    # shared temp directory, where a lock on this data root cannot tell its leftovers from
    # another data root's work; here the lock above covers it. Every path staged under it is
    # shorter than the same file's path in the final directory.
    $tmp = Join-Path $dataRoot ('pssa-stage-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-ContainedDirectory -Path $tmp
    $nupkg = Join-Path $tmp 'pssa.zip'
    $url = 'https://www.powershellgallery.com/api/v2/package/PSScriptAnalyzer/' + $PssaVersion

    # ACQUISITION STALL BOUND (dispatch 000320, owner ruling FU4-R1). Each web request below -- the
    # mirror fetch inside Resolve-PinnedArtifactSource and every attempt of the download -- fails once
    # it has waited 60 s for its response, or 60 s for the next byte of its body, and then takes the
    # path this script already has for its failure: a mirror miss falls through to the next layer, a
    # failed attempt to the next attempt and then to the gallery fallback, which is bounded where it
    # runs, except that an attempt which used its whole bound is not tried again (dispatch 000322,
    # ruling FU7-RC2): the fallback comes next. Three stalled attempts and their retry sleeps took
    # 186 s, longer than another installer's 180 s lock wait (review F2 of dispatch 000320), and the
    # deadline below now bounds the whole acquisition as well. The request lines are
    # unchanged: the bound reaches them as default parameter values, and on Windows PowerShell 5.1 as
    # a per-read timeout set where each request is created (see scripts/lib/lsp-common.ps1). A line is
    # logged only when the body reads cannot be bounded (5.1 without the creator, or PowerShell 7.0 to
    # 7.3).
    $PSDefaultParameterValues = Get-AcquisitionStallDefaults -Defaults $PSDefaultParameterValues
    $stallNote = Enable-AcquisitionReadBound
    if (-not [string]::IsNullOrEmpty($stallNote)) { Write-Log ('acquisition stall bound: ' + $stallNote) }

    # ACQUISITION DEADLINE (dispatch 000322, owner ruling FU7-R1, amended by FU7-RC2). The block below is
    # this run's whole acquisition -- mirror, bundle, cache, the download's three attempts and their sleeps,
    # the gallery fallback -- and it has 140 s from its first request. At the deadline it is stopped where it
    # stands (scripts/lib/lsp-common.ps1 lists what a stop cannot reach) and fails into the catch at the end
    # of this method like a failed download: no further attempt or source, then the existing loud failure,
    # whose exit lets the lock go inside another installer's 180 s wait. A download attempt that stays
    # silent for its whole bound is not tried again (below), so behind it the gallery fallback is reached,
    # with what is left of the 140 s. Each request keeps its own bound, above. The lines inside the block
    # keep their bytes and indentation. It has a scope of its own, so its last line hands back what the rest
    # of this method reads; $trying names the source for the failure's message (see scripts/lib/lsp-common.ps1).
    $trying = @{ Now = 'the mirror or bundle' }
    $acquired = Invoke-WithinAcquisitionDeadline -Trying $trying -Action {
    # SOURCE LAYERING (dispatch 000244): mirror -> bundle -> [the existing 000049 cache ->
    # download]. This EXTENDS the 000049 pattern rather than replacing it: the cache and its
    # bounded retry keep their exact behavior and simply become the innermost layer, reached
    # only when neither 000244 source resolved. With neither new env var set, nothing below
    # this block observes any difference and acquisition is byte-identical to pre-000244.
    #
    # The 000049 invariants are the reason this composes safely, and they now govern four
    # sources instead of two: VERIFY ON EVERY HIT (every layer feeds the one Test-PinnedFileHash
    # gate below), and the pin stays the ONLY trust root.
    $artifactName = Get-PinnedArtifactFileName -Component 'pssa' -Version $PssaVersion
    $sourced = Resolve-PinnedArtifactSource -FileName $artifactName -Destination $nupkg
    $trying.Now = 'the cache'
    foreach ($note in $sourced.Notes) { Write-Log ('artifact-source: ' + $note) }
    if ($sourced.Resolved) {
        $sourceLayer = $sourced.Layer
        Write-Log ('artifact-source: resolved from ' + $sourceLayer + ' (' + $sourced.Source +
            '); pin is still verified before use')
    }

    # CACHE LOOKUP (000049): restore the pinned .nupkg from the cache on a HIT so the Gallery is
    # contacted ONLY on a miss. The restored bytes are NOT trusted here -- they are copied into the
    # SAME $nupkg the verify runs on and then pass through the identical Test-PinnedFileHash gate
    # below (invariant 1). A copy failure simply falls through to the download (treat as a miss).
    # 000244: skipped entirely when a mirror or bundle already produced the artifact.
    $cachedNupkg = Get-PssaCachedNupkgPath
    $fromCache = $false
    if (-not $sourced.Resolved -and -not [string]::IsNullOrWhiteSpace($cachedNupkg) -and (Test-Path -LiteralPath $cachedNupkg -PathType Leaf)) {
        try {
            Copy-Item -LiteralPath $cachedNupkg -Destination $nupkg -Force
            $fromCache = $true
            $sourceLayer = 'cache'
            Write-Log ('cache HIT: restored pinned .nupkg from ' + $cachedNupkg + ' (pin still verified before use)')
        } catch {
            $fromCache = $false
            Write-Log ('cache hit but restore-copy failed; falling through to download: ' + $_.Exception.Message)
        }
    }

    # DOWNLOAD on a cache MISS only. Bounded retry on the network fetch ONLY (000047), preserved
    # verbatim as the miss path. A genuine hash mismatch is handled below and never reaches a retry;
    # this loop only re-attempts a failed/transient DOWNLOAD before handing off to the
    # gallery-fallback layer. Backoff: 2s, then 4s (last attempt does not sleep). The Gallery is
    # never contacted on a cache hit.
    if (-not $sourced.Resolved -and -not $fromCache) {
        $trying.Now = 'the direct download'
        $sourceLayer = 'download'
        $downloaded = $false
        $lastDownloadError = ''
        # ONE EXCEPTION to the retries (dispatch 000322, owner ruling FU7-RC2, option N): an attempt that used
        # its whole stall bound -- it ran for the bound (Get-AcquisitionStallMs) and a timeout ended it
        # (Test-AcquisitionStallTimeout) -- is not tried again, and the gallery fallback comes next. The retries
        # are for 000047's transient refusals, which come back at once; a route that stayed silent for the bound
        # stays silent, and two more attempts and their sleeps would spend the deadline before the fallback is
        # reached. Any other failure, a quicker one or one that ends late another way (on PowerShell 7 a
        # connection cut after a minute of receiving; Windows PowerShell 5.1 takes such a cut for a finished
        # download, which the pin check then refuses), is retried as before. The log line after the loop still
        # says "after 3 attempts" (that line is unchanged); the attempt lines before it say how many were made.
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $attemptClock = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                Invoke-WebRequest -Uri $url -OutFile $nupkg -UseBasicParsing -UserAgent $PssaUserAgent
                $downloaded = $true
                break
            } catch {
                $lastDownloadError = $_.Exception.Message
                Write-Log ('verified .nupkg download attempt ' + $attempt + ' of 3 failed: ' + $lastDownloadError)
                if ($attemptClock.ElapsedMilliseconds -ge ((Get-AcquisitionStallMs) - 1000) -and (Test-AcquisitionStallTimeout -Exception $_.Exception)) { break }
                if ($attempt -lt 3) { Start-Sleep -Seconds ($attempt * 2) }
            }
        }
        if (-not $downloaded) {
            # GALLERY FALLBACK, now a PINNED LAYER (dispatch 000279). The direct download could
            # not complete; reach the same artifact over PackageManagement's transport, stage the
            # .nupkg it saves as $nupkg, and let the ONE Test-PinnedFileHash gate below decide.
            # Nothing here verifies anything itself -- the resolver discipline 000244 established
            # for the mirror and bundle layers, applied to the last route that lacked it.
            $sourceLayer = 'gallery-fallback'
            Write-Log ('direct download failed after 3 attempts (' + $lastDownloadError +
                '); trying the gallery fallback, whose bytes pass the SAME pin gate.')
            $galleryStaging = Join-Path $tmp 'gallery'
            New-ContainedDirectory -Path $galleryStaging
            # The fallback's stall bound (dispatch 000320, owner ruling FU4-R1). Save-Package has no
            # timeout setting and shows no progress, so it runs inside Invoke-WithinAcquisitionStallBound,
            # which stops it once this process has received no byte for 60 s and throws; the catch at
            # the end of this method takes that like any failed fallback. The two lines inside the block
            # keep their bytes and indentation.
            $trying.Now = 'the gallery fallback'
            $stallNote = Initialize-AcquisitionNetTypes
            if (-not [string]::IsNullOrEmpty($stallNote)) { Write-Log ('gallery fallback runs without its stall bound: ' + $stallNote) }
            Invoke-WithinAcquisitionStallBound -Action {
            Save-Package -Name PSScriptAnalyzer -RequiredVersion $PssaVersion -Source $PssaGallerySource `
                -ProviderName NuGet -Path $galleryStaging -Force -ErrorAction Stop | Out-Null
            }
            $galleryNupkg = @(Get-ChildItem -LiteralPath $galleryStaging -Filter '*.nupkg' -File -ErrorAction SilentlyContinue |
                    Sort-Object { $_.FullName.Length }) | Select-Object -First 1
            if ($null -eq $galleryNupkg) {
                throw ('gallery fallback produced no .nupkg (direct download had failed with: ' +
                    $lastDownloadError + ')')
            }
            Copy-Item -LiteralPath $galleryNupkg.FullName -Destination $nupkg -Force
            Write-Log ('gallery fallback staged ' + $galleryNupkg.Name + '; the pin is still verified before use.')
        }
    }
    [pscustomobject]@{ SourceLayer = $sourceLayer; CachedNupkg = $cachedNupkg }
    }
    $sourceLayer = $acquired.SourceLayer
    $cachedNupkg = $acquired.CachedNupkg

    # VERIFY: the pin gate runs on the .nupkg REGARDLESS of source (cache hit OR fresh download),
    # byte-for-byte identically (invariant 1). A poisoned/stale CACHE entry fails here exactly like a
    # tampered download: FAIL CLOSED (exit 1, no expand, no fallback, no self-heal -- a genuine
    # cache poison is a tamper signal you WANT to surface loudly, not silently paper over). Unchanged
    # from 000046/000047 except that it now also guards the cache-restore path.
    if (-not (Test-PinnedFileHash -Path $nupkg -ExpectedSha256 $PssaSha256)) {
        $actualHash = ''
        try { $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $nupkg -ErrorAction Stop).Hash } catch { }
        # 000244: the label is now the resolved LAYER (mirror / bundle / cache / download) rather
        # than the two-valued cached-or-downloaded. A tampered mirror artifact must fail exactly
        # like a tampered download -- same gate, same exit -- and the only thing that may differ
        # is which layer the banner NAMES, because that is what tells the admin what to go fix.
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log ('PSSA .nupkg integrity check FAILED (' + $sourceLayer + ') -- refusing unverified package. expected ' +
            $PssaSha256 + ' got ' + $actualHash)
        # FAIL CLOSED: a tamper signal must NOT fall back to an unverified install. Exit loud so
        # SessionStart surfaces the honest 'unavailable' surface; the hook itself still exits 0.
        [Console]::Error.WriteLine('ensure-pssa: PSScriptAnalyzer ' + $PssaVersion +
            ' integrity check failed (hash mismatch) for the ' + $sourceLayer +
            ' source; refusing unverified package; see ' + $log)
        exit 1
    }

    # POPULATE the cache after a VERIFIED download (the miss path) so the next run is an egress-free
    # hit. Only on a miss -- a hit already holds the verified bytes. Best-effort: a populate failure
    # is non-fatal (the install proceeds; the next run simply re-downloads). Only verified bytes are
    # ever written to the cache.
    # 000244: TIGHTENED from `-not $fromCache` to an explicit download test. Those were the same
    # condition when download was the only alternative to a cache hit; with mirror and bundle
    # layers they are not, and the loose form would start copying mirror/bundle bytes into a CI
    # cache that 000049 defined as holding only artifacts this script itself downloaded. The
    # populate stays exactly what it was: after a VERIFIED download, on the miss path only.
    if ($sourceLayer -eq 'download' -and -not [string]::IsNullOrWhiteSpace($cachedNupkg)) {
        try {
            $cacheDir = Split-Path -Parent $cachedNupkg
            if (-not [string]::IsNullOrWhiteSpace($cacheDir) -and -not (Test-Path -LiteralPath $cacheDir)) {
                New-ContainedDirectory -Path $cacheDir
            }
            Copy-Item -LiteralPath $nupkg -Destination $cachedNupkg -Force
            Write-Log ('cache POPULATED with verified .nupkg at ' + $cachedNupkg)
        } catch {
            Write-Log ('cache populate failed (non-fatal): ' + $_.Exception.Message)
        }
    }

    $expand = Join-Path $tmp 'expand'
    Expand-Archive -LiteralPath $nupkg -DestinationPath $expand -Force
    $psd1 = Get-ChildItem -LiteralPath $expand -Recurse -Filter 'PSScriptAnalyzer.psd1' -File |
        Sort-Object { $_.FullName.Length } | Select-Object -First 1
    if ($null -eq $psd1) { throw 'PSScriptAnalyzer.psd1 not found in package.' }
    $moduleSrc = $psd1.Directory.FullName

    $dest = Join-Path (Join-Path $vendorDir 'PSScriptAnalyzer') $PssaVersion
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    New-ContainedDirectory -Path $dest
    $skip = @('_rels', 'package', '[Content_Types].xml')
    Get-ChildItem -LiteralPath $moduleSrc -Force | Where-Object {
        ($skip -notcontains $_.Name) -and ($_.Extension -ne '.nuspec')
    } | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $dest -Recurse -Force }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue

    if (Test-PssaImportable) { $installed = $true; Write-Log 'verified .nupkg method succeeded.' }
    else { Write-Log 'pinned .nupkg expanded but module not importable.' }
} catch {
    Write-Log ('verified .nupkg method failed (download/expand): ' + $_.Exception.Message)
}

if (-not $installed) {
    Write-Log 'FAILED to vendor PSScriptAnalyzer by any method.'
    [Console]::Error.WriteLine('ensure-pssa: failed to vendor PSScriptAnalyzer ' + $PssaVersion + '; see ' + $log)
    exit 1
}

# RECORD THE RESOLVED LAYER IN THE MARKER (dispatch 000244), matching ensure-pses.ps1: the
# doctor reports where THIS install came from rather than re-deriving a guess from whatever the
# environment happens to say later. Only the marker's EXISTENCE gates the fast path above, so
# giving it content changes no control flow, and a marker written by an older version simply
# carries no layer -- which the doctor reports as unrecorded instead of inventing an answer.
Set-Content -LiteralPath $marker -Value $sourceLayer -Encoding ascii -Force
Write-Log ('PSSA ' + $PssaVersion + ' vendored at ' + (Find-PssaManifest $vendorDir).FullName +
    ' (source: ' + $sourceLayer + ')')
# Released only now, after the marker and its log line (ER4-R2). Every exit 1 above ends the
# process instead, and the system releases the lock with it.
Exit-InstallLock -Lock $installLock
