#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# No progress display (dispatch 000322, owner ruling FU7-RC2, option P): no one sees an installer's, and on
# Windows PowerShell 5.1 drawing it took most of a download's time and most of an extraction's.
$ProgressPreference = 'SilentlyContinue'

# Shared helpers -- Test-PinnedFileHash for the WS2 download-integrity check (dispatch 000046).
# Load-silent, defines-only; dot-sourced the same way ensure-pssa.ps1 already does.
. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')

# Pin resolved at build time against GitHub PowerShell/PowerShellEditorServices
# (latest stable release). Resolved 2026-06-01. Do not invent or hand-edit.
$PsesTag = 'v4.6.0'
# SHA-256 of the pinned PowerShellEditorServices.zip release asset, computed with Get-FileHash
# on the REAL v4.6.0 download (dispatch 000046, Gap B L2). The archive is verified against this
# AFTER download and BEFORE extraction; a mismatch FAILS CLOSED (the bundle is refused, the
# prior working bundle is left intact, and SessionStart surfaces the honest 'unavailable'
# banner). Recompute with Get-FileHash if $PsesTag is bumped -- never invent or guess it.
$PsesSha256 = '0D91898F73D4FAEB64291336F6386F0C890A933DF012827571ADF7008480A04A'

$dataRoot = $env:CLAUDE_PLUGIN_DATA
if ([string]::IsNullOrWhiteSpace($dataRoot)) {
    # Hook env not present; nothing to do. Stay silent.
    return
}

# RENAMED from $bundleDir (dispatch 000244). This is the INSTALL DESTINATION -- where the
# verified module lands. Since 000244 "bundle" also names an artifact SOURCE (a pre-staged
# directory an admin points POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR at), and one word meaning both
# the place bytes come FROM and the place they go TO is exactly the confusion that produces a
# wrong edit later.
$installDir = Join-Path $dataRoot 'PowerShellEditorServices'
$marker = Join-Path $dataRoot ('pses-' + $PsesTag + '.ok')
# The launcher (pses-stdio.ps1) starts this exact path; gate the no-op fast path on
# the start script actually being present, not just on the bundle directory existing.
$startScript = Join-Path $installDir 'PowerShellEditorServices/Start-EditorServices.ps1'

if ((Test-Path -LiteralPath $startScript) -and (Test-Path -LiteralPath $marker)) {
    return
}

$logDir = Join-Path $dataRoot 'logs'
New-ContainedDirectory -Path $logDir
$log = Join-Path $logDir 'ensure-pses.log'
function Write-Log([string]$m) {
    ('[' + (Get-Date -Format 'o') + '] ' + $m) | Out-File -FilePath $log -Append -Encoding ascii
}

# ONE INSTALLER AT A TIME (dispatch 000316, owner rulings ER4-R2 and ER4-R3). Taken AFTER the
# marker fast path above, which stays lock-free, so a healthy session never pays for it; held
# from before any staging until after the marker is written. Every line this script logs from
# here on is written while holding it. A wait that reaches the bound fails the way this script
# already fails -- stderr, then exit 1 -- naming the lock, and installs nothing.
$installLock = Enter-InstallLock -Path (Get-InstallLockPath -DataRoot $dataRoot -Component 'pses') `
    -TimeoutMs (Get-InstallLockWaitMs)
if (-not $installLock.Acquired) {
    $lockMsg = 'install lock ' + $installLock.Path + ' not acquired: ' + $installLock.Error +
        '; nothing was installed'
    [Console]::Error.WriteLine('ensure-pses: PSES bootstrap failed for ' + $PsesTag + ' (' + $lockMsg + '); see ' + $log)
    try { Write-Log ('PSES bootstrap FAILED (pid ' + $PID + '): ' + $lockMsg) } catch { }
    exit 1
}
# These lock-path log lines are diagnostics, so a failed write (another process appending at the
# same instant) is ignored rather than allowed to end the run.
if ($installLock.Waited) {
    try { Write-Log ('waited ' + $installLock.WaitedMs + ' ms for install lock ' + $installLock.Path + ' (pid ' + $PID + ')') } catch { }
}
# RE-CHECK under the lock: an arrival that waited finds the work another installer just did.
if ((Test-Path -LiteralPath $startScript) -and (Test-Path -LiteralPath $marker)) {
    try {
        Write-Log ('PSES ' + $PsesTag + ' marker found under the install lock (pid ' + $PID +
            '): another installer completed it; nothing to do.')
    } catch { }
    Exit-InstallLock -Lock $installLock
    return
}
# Leftovers of an installer that died -- its per-process staging below, or the fixed names an
# earlier version used -- are removed here and only here, under the lock (ER4-R3).
$leftover = Remove-InstallStagingLeftover -DataRoot $dataRoot -Pattern @(
    '^pses-stage-[0-9a-f]{8}(\.zip)?$', '^pses-old-[0-9a-f]{8}$',
    ('^' + [regex]::Escape('pses-' + $PsesTag + '.zip') + '$'),
    ('^' + [regex]::Escape('pses-extract-' + $PsesTag) + '$'),
    ('^' + [regex]::Escape('PowerShellEditorServices.old-' + $PsesTag) + '$'))
foreach ($n in $leftover.Removed) { try { Write-Log ('removed staging a stopped installer left behind: ' + $n) } catch { } }
foreach ($n in $leftover.Kept) { try { Write-Log ('could not remove leftover staging (ignored; staging names are per-process): ' + $n) } catch { } }

# Path handles for the staging area and the swap-aside backup. Defined BEFORE the try so the
# catch can always clean them up (StrictMode: referencing an unset var would throw).
# PER-PROCESS NAMES (ER4-R3): a fresh token per run, so no two processes ever share one. The
# extraction directory's name is exactly as long as the one it replaces (19 characters), so
# no extracted path is longer than before.
$stagingId = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$tmpZip = Join-Path $dataRoot ('pses-stage-' + $stagingId + '.zip')
$extractRoot = Join-Path $dataRoot ('pses-stage-' + $stagingId)
$backupDir = Join-Path $dataRoot ('pses-old-' + $stagingId)
$url = 'https://github.com/PowerShell/PowerShellEditorServices/releases/download/' + $PsesTag + '/PowerShellEditorServices.zip'

try {
    Write-Log ('Bootstrapping PSES ' + $PsesTag)

    # NON-DESTRUCTIVE (000024): download + extract + VERIFY entirely in a temp staging area
    # FIRST. Do not touch the live $installDir until a verified-good module is in hand, so a
    # failed re-bootstrap (offline / proxy / corrupt zip) leaves the PRIOR working bundle
    # intact rather than deleting it before a single-attempt download (the old :34-35 hazard).
    if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $extractRoot) { Remove-Item -LiteralPath $extractRoot -Recurse -Force }

    # ACQUISITION STALL BOUND (dispatch 000320, owner ruling FU4-R1). Each web request below -- the
    # mirror fetch inside Resolve-PinnedArtifactSource and this script's own download -- fails once it
    # has waited 60 s for its response, or 60 s for the next byte of its body, and then takes the path
    # this script already has for its failure: a mirror miss falls through to the next layer, a failed
    # download ends in the loud failure below. The request lines are unchanged: the bound reaches them
    # as default parameter values, and on Windows PowerShell 5.1 as a per-read timeout set where each
    # request is created (see scripts/lib/lsp-common.ps1). A line is logged only when the body reads
    # cannot be bounded (5.1 without the creator, or PowerShell 7.0 to 7.3).
    $PSDefaultParameterValues = Get-AcquisitionStallDefaults -Defaults $PSDefaultParameterValues
    $stallNote = Enable-AcquisitionReadBound
    if (-not [string]::IsNullOrEmpty($stallNote)) { try { Write-Log ('acquisition stall bound: ' + $stallNote) } catch { } }

    # ACQUISITION DEADLINE (dispatch 000322, owner ruling FU7-R1, amended by FU7-RC2). The block below is
    # this run's whole acquisition, and it has 140 s from its first request. At the deadline it is stopped
    # where it stands (scripts/lib/lsp-common.ps1 lists what a stop cannot reach) and fails into the loud
    # failure at the end of this script like a failed download; the exit there lets the lock go, inside
    # another installer's 180 s wait. Each request keeps its own bound, above. The lines inside the block
    # keep their bytes and indentation. It has a scope of its own, so its last line hands back what the rest
    # of this script reads; $trying names the source for the failure's message (see scripts/lib/lsp-common.ps1).
    $trying = @{ Now = 'the mirror or bundle' }
    $acquired = Invoke-WithinAcquisitionDeadline -Trying $trying -Action {
    # SOURCE LAYERING (dispatch 000244): mirror -> bundle -> this script's own download. The
    # FIRST layer that yields the archive wins, and the pin check on the very next lines then
    # runs on it byte-for-byte identically regardless of which layer that was -- the resolver
    # deliberately does NOT verify anything itself, so exactly one gate exists per artifact.
    #
    # This is the layer ensure-pssa has had since 000049 (its pinned-.nupkg cache) and PSES has
    # not: until now this script had a single unlayered download, no retry and no fallback. The
    # asymmetry is preserved on purpose -- nothing here adds a retry or a fallback, only sources.
    #
    # With NEITHER env var set, Resolve-PinnedArtifactSource returns unresolved without touching
    # the network or the disk, and the download below runs exactly as it did pre-000244.
    $artifactName = Get-PinnedArtifactFileName -Component 'pses' -Version $PsesTag
    $sourced = Resolve-PinnedArtifactSource -FileName $artifactName -Destination $tmpZip
    $trying.Now = 'the direct download'
    foreach ($note in $sourced.Notes) { Write-Log ('artifact-source: ' + $note) }
    $sourceLayer = 'download'
    if ($sourced.Resolved) {
        $sourceLayer = $sourced.Layer
        Write-Log ('artifact-source: resolved from ' + $sourceLayer + ' (' + $sourced.Source +
            '); pin is still verified before use')
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $url -OutFile $tmpZip -UseBasicParsing
    }
    [pscustomobject]@{ SourceLayer = $sourceLayer }
    }
    $sourceLayer = $acquired.SourceLayer

    # WS2 (dispatch 000046, Gap B L2): FAIL CLOSED on a hash mismatch. Verify the downloaded
    # archive against the pinned SHA-256 BEFORE extracting or swapping. A mismatch means the
    # bytes are NOT the known-good pinned artifact (tampered mirror, MITM, truncation) -- refuse
    # it and throw, so the catch below cleans up the staging area, leaves the PRIOR working
    # bundle intact (non-destructive, 000024), and fails LOUD (stderr + exit 1). SessionStart
    # then surfaces the honest 'unavailable' banner and the hook still exits 0 -- editing is
    # never broken, the analyzer is just OFF until a verified bundle lands. No new status token.
    if (-not (Test-PinnedFileHash -Path $tmpZip -ExpectedSha256 $PsesSha256)) {
        $actualHash = ''
        try { $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $tmpZip -ErrorAction Stop).Hash } catch { }
        # NAME THE LAYER (000244). A mismatch fails CLOSED here and is NEVER retried against
        # another source: falling through would let whoever controls one layer force a
        # downgrade onto the next, and would turn a tamper signal into a retry. Saying WHICH
        # layer produced the bad bytes is what makes the banner actionable -- "refresh your
        # mirror" and "your bundle is corrupt" are different admin actions.
        throw ('PSES archive integrity check FAILED for the ' + $sourceLayer + ' source -- refusing ' +
            'unverified bundle. Expected SHA-256 ' + $PsesSha256 + ' but got ' + $actualHash +
            '. The artifact from the ' + $sourceLayer + ' source does not match the pinned ' + $PsesTag + ' artifact.')
    }

    Expand-Archive -LiteralPath $tmpZip -DestinationPath $extractRoot -Force

    # Normalize the layout regardless of how the archive nests things. The PSES
    # release zip extracts to a top-level 'PowerShellEditorServices' folder that IS
    # the module itself -- Start-EditorServices.ps1 and PowerShellEditorServices.psd1
    # live directly inside it. We want that module to land at
    # $installDir/PowerShellEditorServices so that $installDir is a valid
    # -BundledModulesPath and the start script resolves at
    # $installDir/PowerShellEditorServices/Start-EditorServices.ps1. Locate the module
    # by finding Start-EditorServices.ps1 (shallowest match) rather than assuming a
    # fixed nesting depth. This locate doubles as the download VERIFY -- a partial or
    # wrong archive yields no match and throws BEFORE any destructive swap.
    $startLeaf = Get-ChildItem -LiteralPath $extractRoot -Recurse -Filter 'Start-EditorServices.ps1' -File |
        Sort-Object { $_.FullName.Length } | Select-Object -First 1
    if ($null -eq $startLeaf) {
        throw 'Start-EditorServices.ps1 not found in the extracted PSES archive.'
    }

    # SWAP -- only now, with a verified-good module staged. Rename any existing bundle aside,
    # build the new one, then drop the old. On a swap failure restore the prior bundle, so the
    # user is never left with NO bundle. ($installDir is absent only for the few local FS ops
    # between rename and move, and only after a verified download -- never on a network miss.)
    if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
    if (Test-Path -LiteralPath $installDir) { Rename-Item -LiteralPath $installDir -NewName (Split-Path -Leaf $backupDir) }
    try {
        New-ContainedDirectory -Path $installDir
        # MIT-notice preservation (dispatch 000029): the PSES release zip carries its MIT LICENSE +
        # NOTICE.txt at the distribution root (siblings of the PowerShellEditorServices module dir).
        # The module-only move below would drop them, leaving the installed bundle with NO upstream
        # notice -- an MIT violation ('included in all copies'). Capture that root BEFORE the move,
        # then copy the notices into the bundle root after. License-files only: ZERO runtime/behavior
        # change (the daemon reads the same module byte-for-byte); best-effort, so a missing or
        # uncopyable notice never aborts the install (the swap is already complete).
        $psesNoticeRoot = $startLeaf.Directory.Parent.FullName
        Move-Item -LiteralPath $startLeaf.Directory.FullName -Destination (Join-Path $installDir 'PowerShellEditorServices')
        foreach ($noticeName in @('LICENSE', 'NOTICE.txt')) {
            $noticeSrc = Join-Path $psesNoticeRoot $noticeName
            if (Test-Path -LiteralPath $noticeSrc -PathType Leaf) {
                Copy-Item -LiteralPath $noticeSrc -Destination (Join-Path $installDir $noticeName) -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
        if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $backupDir) { Rename-Item -LiteralPath $backupDir -NewName (Split-Path -Leaf $installDir) }
        throw
    }
    if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue }

    Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $extractRoot) { Remove-Item -LiteralPath $extractRoot -Recurse -Force -ErrorAction SilentlyContinue }

    # RECORD THE RESOLVED LAYER IN THE MARKER (dispatch 000244) so the doctor's artifact-source
    # check can report where THIS install actually came from instead of re-deriving a guess from
    # current configuration -- the env vars may have changed since the install, and a check that
    # reads today's config to describe yesterday's install would state a falsehood confidently.
    # The marker's EXISTENCE is still the only thing the fast path above tests, so writing
    # content to it changes no control flow; a marker left by an older version simply has no
    # layer recorded and the doctor reports that honestly rather than inventing one.
    Set-Content -LiteralPath $marker -Value $sourceLayer -Encoding ascii -Force
    Write-Log ('PSES bootstrap complete (source: ' + $sourceLayer + ').')
    # Released only now, after the marker and its log line (ER4-R2). The failure path below
    # needs no release: its exit ends the process, and the system releases the lock with it.
    Exit-InstallLock -Lock $installLock
}
catch {
    $msg = $_.Exception.Message
    Write-Log ('PSES bootstrap FAILED: ' + $msg)
    # Clean up partial staging only -- NEVER the live bundle (non-destructive, 000024).
    foreach ($tmp in @($tmpZip, $extractRoot)) {
        try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
    }
    # Fail LOUD (000024, mirrors ensure-pssa.ps1 :111-114): a clear stderr line + non-zero exit
    # so the orchestration layer (session-start) can SURFACE the failure instead of swallowing a
    # silent, log-only miss. The one component without which nothing works must not fail quietly.
    [Console]::Error.WriteLine('ensure-pses: PSES bootstrap failed for ' + $PsesTag + ' (' + $msg + '); see ' + $log)
    exit 1
}
