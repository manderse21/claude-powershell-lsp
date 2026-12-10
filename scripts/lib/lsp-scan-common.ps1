#Requires -Version 5.1

# lsp-scan-common.ps1 -- shared helpers for the standalone SARIF / CI scan entry
# point (scripts/lsp-scan.ps1, dispatch 000057, PL-5). Dot-sourced by the entry point
# AND the SARIF-scan test. Defines functions only; no side effects on import. ASCII-only
# (PS 5.1 reads a UTF-8-without-BOM file through Windows-1252; keep to bytes 0x00-0x7F --
# "--" not an em-dash, straight quotes only). StrictMode-safe.
#
# THE ONE-ENGINE INVARIANT (dispatch 000057): the CI scan's findings come from the EXACT
# same analysis path as the in-agent PostToolUse hook -- this module NEVER reimplements
# rule logic. It brings up the real warm daemon (scripts/session-start.ps1) and runs the
# real scripts/lsp-client.ps1 per file, reading back the structured records the tool tees
# through its own capture channel (POWERSHELL_LSP_DOGFOOD_LOG), redirected to a hermetic
# throwaway file per run -- NEVER the repo dogfood log. This is the SAME derivation the
# diagnostic-correctness corpus (tests/corpus/Corpus.Common.ps1) uses to prove the tool's
# findings, so a divergence between in-agent and in-CI is a corpus regression caught in
# CI, not a silent defect. No second PSScriptAnalyzer acquisition path and no pinned-hash
# change: the daemon vendors PSSA via the existing ensure-pssa.ps1 (000046 L2), unchanged.
#
# THE VERDICT IS A RECEIPT (dispatch 000304, A2). Whether a file was analyzed is no longer
# inferred from what the child did NOT say: the client writes a typed completion receipt in scan
# mode (scripts/lib/lsp-scan-receipt.ps1), and Invoke-ScanFileDiagnostics reports a file analyzed
# only when that receipt validates as COMPLETE for this request, this file and these bytes. The
# findings still come from the capture transport above; the receipt binds their count and digest.
# REQUIRES scripts/lib/lsp-scan-receipt.ps1 to be dot-sourced by the caller (scripts/lsp-scan.ps1
# does): a library may not dot-source at top level (tests/PowerShellLsp.LibPurity.Tests.ps1), and
# Invoke-ScanFileDiagnostics refuses to run without the validator rather than guess.
#
# Author: Mike Andersen / powershell-lsp plugin.

$script:LspScanCommonDir = $PSScriptRoot
# Get-Prop, Add-ProcessArguments, Resolve-PsHost, ConvertTo-FileUri, Get-PluginVersion.
. (Join-Path $script:LspScanCommonDir 'lsp-common.ps1')

# --- target enumeration ----------------------------------------------------

function Get-ScanPowerShellExtensions {
    # The EXACT file-type set the in-agent hook handles (lsp-client.ps1): .ps1/.psm1/.psd1.
    # Single source so the entry point, this module, and the tests can never disagree about
    # which files are analyzed. Other extensions are skipped (never analyzed, never a finding).
    return @('.ps1', '.psm1', '.psd1')
}

function Get-ScanTargets {
    # Resolve a scan path (a single file OR a directory) into the set of PowerShell files to
    # analyze, the count of non-PowerShell files skipped, and the scan root (the base for SARIF
    # relative URIs). A directory recurses by default; pass -Recurse:$false for top-level only.
    # Only .ps1/.psm1/.psd1 are returned; every other file is counted in Skipped and otherwise
    # ignored (the documented behavior: analyze the types the tool handles, skip the rest).
    #
    # Unlisted (dispatch 000313, ruling ER1-R4): every directory BELOW the scan root that the listing
    # could not read, sorted. The listing still silences its errors -- one unreadable directory must not
    # stop the rest of the tree being scanned -- but it no longer drops them: the caller names each such
    # directory as not analyzed (directory-unreadable), because whatever it holds was never seen. The scan
    # root itself, and a listing error about something that is not a directory, are not reported here;
    # both keep their previous behavior (see Get-ScanUnlistedDirectories).
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [bool]$Recurse = $true
    )
    $exts = Get-ScanPowerShellExtensions
    $full = $Path
    try { $full = [System.IO.Path]::GetFullPath($Path) } catch { $full = $Path }
    $result = @{ Files = @(); Skipped = 0; Root = $full; Unlisted = @() }
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        $result['Root'] = [System.IO.Path]::GetDirectoryName($full)
        $ext = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
        if ($exts -contains $ext) { $result['Files'] = @($full) } else { $result['Skipped'] = 1 }
        return $result
    }
    if (Test-Path -LiteralPath $full -PathType Container) {
        $listErrors = $null
        $all = @(Get-ChildItem -LiteralPath $full -File -Recurse:$Recurse -ErrorAction SilentlyContinue -ErrorVariable listErrors)
        $ps = New-Object System.Collections.ArrayList
        $skip = 0
        foreach ($f in $all) {
            $ext = [System.IO.Path]::GetExtension($f.Name).ToLowerInvariant()
            if ($exts -contains $ext) { [void]$ps.Add($f.FullName) } else { $skip++ }
        }
        $result['Files'] = @(@($ps) | Sort-Object)
        $result['Skipped'] = $skip
        $result['Unlisted'] = @(Get-ScanUnlistedDirectories -ListErrors @($listErrors) -Root $full)
        return $result
    }
    return $result   # path does not exist -> empty set; the caller surfaces a loud error
}

function Get-ScanUnlistedDirectories {
    # The directories below $Root that a listing could not read, from the error records the listing
    # silenced (dispatch 000313, ruling ER1-R4). Pure over those records, except that it may ask the file
    # system whether a target is a directory. A record counts only when its target is a path BELOW the
    # root that names a directory:
    #   * Get-ChildItem reports a directory it failed to enumerate under an error id that starts 'Dir'
    #     (DirUnauthorizedAccessError, DirIOError, DirArgumentError), with that directory as the target --
    #     on Windows PowerShell 5.1 and PowerShell 7 alike an access-denied subdirectory is
    #     DirUnauthorizedAccessError (measured, dispatch 000313). Such a record is trusted as it stands,
    #     because the host may be unable to address the path to check it: under Windows PowerShell 5.1 a
    #     directory whose path is longer than MAX_PATH, or whose name ends in a dot or a space, is reported
    #     as DirIOError while Test-Path says it is not there (independent review finding R1, measured);
    #   * any other record counts only when its target is a directory this host can see (Test-Path).
    # The root itself is left out -- an unreadable root keeps its previous behavior, an empty target --
    # and so is a record about anything that is not a directory, whose handling is likewise unchanged.
    # A root of '/' trims to '', and every absolute target is then below it (review finding R7).
    # Returns sorted, distinct full paths, as the listing reported them; never throws.
    param([object[]]$ListErrors = @(), [string]$Root = '')
    if ([string]::IsNullOrWhiteSpace($Root)) { return @() }
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $cmp = $(if (Test-OnWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal })
    $rootTrim = ([string]$Root).TrimEnd($sep, $alt)
    $prefix = $rootTrim + $sep
    $found = New-Object System.Collections.ArrayList
    foreach ($e in @($ListErrors)) {
        if ($null -eq $e) { continue }
        $target = ''
        $errorId = ''
        try {
            $t = $e.TargetObject
            if ($t -is [System.IO.FileSystemInfo]) { $target = [string]$t.FullName } elseif ($t -is [string]) { $target = [string]$t }
            $errorId = [string]$e.FullyQualifiedErrorId
        } catch { $target = '' }
        if ([string]::IsNullOrWhiteSpace($target)) { continue }
        $target = $target.TrimEnd($sep, $alt)
        if ([string]::Equals($target, $rootTrim, $cmp)) { continue }
        if (-not $target.StartsWith($prefix, $cmp)) { continue }
        $isDir = ($errorId -match '^Dir[A-Za-z]*Error,')
        if (-not $isDir) {
            try { $isDir = Test-Path -LiteralPath $target -PathType Container } catch { $isDir = $false }
        }
        if (-not $isDir) { continue }
        $seen = $false
        foreach ($d in $found) { if ([string]::Equals([string]$d, $target, $cmp)) { $seen = $true; break } }
        if (-not $seen) { [void]$found.Add($target) }
    }
    return @(@($found) | Sort-Object)
}

function Get-ScanDirectoryDisplayName {
    # A directory below the scan root as the scan names it (dispatch 000313): root-relative, forward
    # slashes, and a trailing '/' so no surface can take it for a file. Cut from the path exactly as the
    # listing reported it and never normalized, so a name that ends in a dot or a space keeps it and a
    # path longer than MAX_PATH needs no full-path call Windows PowerShell 5.1 cannot make; a path that is
    # not below the root falls back to Get-ScanRelativeUri. Never throws.
    param([string]$Path, [string]$Root)
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $cmp = $(if (Test-OnWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal })
    $prefix = ([string]$Root).TrimEnd($sep, $alt) + $sep
    $p = ([string]$Path).TrimEnd($sep, $alt)
    $rel = ''
    if (-not [string]::IsNullOrWhiteSpace($Root) -and $p.Length -gt $prefix.Length -and $p.StartsWith($prefix, $cmp)) {
        $rel = $p.Substring($prefix.Length) -replace '\\', '/'
    } else {
        $rel = Get-ScanRelativeUri -FilePath $Path -Root $Root
    }
    if (-not $rel.EndsWith('/')) { $rel = $rel + '/' }
    return $rel
}

function Get-ScanNestedSettingsFiles {
    # The PSScriptAnalyzerSettings.psd1 files BELOW the scan root $Root that the settings lookup could resolve
    # for a file this scan analyzes (dispatch 000307, correction round 1; owner ruling RV-01, review finding
    # B1c-RV-01). The daemon resolves settings ONCE per PSES session, from the first file a scan analyzes (the
    # targets' sorted order), as the nearest PSScriptAnalyzerSettings.psd1 walking up from it
    # (Resolve-PssaSettingsPath), and analyzes every file under that one file -- so a nested file can govern
    # every file of the scan, the root's own going unused, and a nested file that does not govern is not used
    # for its own directory's files either (measured through the real daemon, both hosts). A managed scan
    # refuses either (policy-settings-nested). Found the way the lookup finds one: for each of $Files, every
    # directory from its own up to -- not including -- $Root is probed for PSScriptAnalyzerSettings.psd1
    # (Join-Path, Test-Path -PathType Leaf), so one the target list omits -- a hidden file, measured -- is found
    # too. Nothing is read or loaded. Distinct full paths, ordinal-sorted; none for a single-file scan or
    # -NoRecurse, where no target lies below $Root.
    param([string[]]$Files = @(), [string]$Root = '')
    $found = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $rootFull = ''
    if (-not [string]::IsNullOrWhiteSpace($Root)) {
        try { $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd($sep, $alt) } catch { $rootFull = '' }
    }
    if ($rootFull -ne '') {
        $probed = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($f in @($Files)) {
            if ([string]::IsNullOrWhiteSpace($f)) { continue }
            $dir = ''
            try { $dir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($f)) } catch { $dir = '' }
            while (-not [string]::IsNullOrWhiteSpace($dir)) {
                $d = $dir.TrimEnd($sep, $alt)
                if ($d -eq $rootFull -or -not $d.StartsWith($rootFull + $sep, [System.StringComparison]::OrdinalIgnoreCase)) { break }
                if (-not $probed.Add($d)) { break }   # this directory, and so every one above it, was probed already
                $candidate = Join-Path $d 'PSScriptAnalyzerSettings.psd1'
                if (Test-Path -LiteralPath $candidate -PathType Leaf) { [void]$found.Add([System.IO.Path]::GetFullPath($candidate)) }
                $dir = [System.IO.Path]::GetDirectoryName($d)
            }
        }
    }
    $arr = [string[]]@($found)
    [System.Array]::Sort($arr, [System.StringComparer]::Ordinal)
    return $arr   # an ordinary pipeline return: wrap the call in @(...) -- an empty result is nothing
}

function Get-ScanRepositoryRoot {
    # THE REPOSITORY ROOT OF A SCAN (dispatch 000324, B1i; owner ruling REL1-R1): the nearest directory, from the scan
    # root $Root itself up through each of its ancestors, that holds an entry named .git -- a directory (a clone) or a
    # file (a worktree or a submodule). The settings lookup for every file a scan analyzes walks up from that file past
    # the scan root to this directory, as the edit hook's lookup does in a session whose working directory is the
    # repository root (measured through the real hooks on both hosts), so a scan rooted below the repository's
    # PSScriptAnalyzerSettings.psd1 is governed by it. '' when no such directory exists: the walk then stops at the scan
    # root, as before. The walk is lexical, as Resolve-PssaSettingsPath's is: GetDirectoryName on the full path, each
    # probe Join-Path and Test-Path -LiteralPath, so no name is read as a wildcard. Nothing is read. Never throws.
    param([string]$Root = '')
    if ([string]::IsNullOrWhiteSpace($Root)) { return '' }
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $cur = ''
    try { $cur = [System.IO.Path]::GetFullPath($Root) } catch { return '' }
    while (-not [string]::IsNullOrWhiteSpace($cur)) {
        $probe = $false
        try { $probe = Test-Path -LiteralPath (Join-Path $cur '.git') } catch { $probe = $false }
        if ($probe) {
            $trimmed = $cur.TrimEnd($sep, $alt)
            # A filesystem root ('C:\', '/') keeps its separator: trimming it away names another directory.
            if ([string]::IsNullOrEmpty($trimmed) -or $trimmed.EndsWith(':')) { return $cur }
            return $trimmed
        }
        $parent = ''
        try { $parent = [System.IO.Path]::GetDirectoryName($cur) } catch { $parent = '' }
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cur) { break }
        $cur = $parent
    }
    return ''
}

function Get-ScanSettingsAboveRoot {
    # A PSScriptAnalyzerSettings.psd1 ABOVE A SCAN ROOT THAT HAS NO REPOSITORY ROOT (dispatch 000324, B1i; owner ruling
    # REL1-R2). Call it only when Get-ScanRepositoryRoot found none: the settings lookup then stops at the scan root, and
    # a settings file in a directory above it -- possibly the one the repository declared -- governs nothing. Returns the
    # full path of the nearest such file, walking up from the scan root's parent, when it is the file an unbounded walk
    # would have reached for at least one of $Files: that file has no PSScriptAnalyzerSettings.psd1 in its own directory
    # or any directory between it and the scan root, the scan root included. When every file has a nearer settings file
    # at or below the scan root, the file above could not govern any of them even without the bound -- a settings file
    # nearer the analyzed file wins -- and '' is returned. '' too when there is no file or no settings file above.
    # Found the way the lookup finds one (Join-Path, Test-Path -LiteralPath -PathType Leaf); nothing is read. Never
    # throws.
    param([string[]]$Files = @(), [string]$Root = '')
    if ([string]::IsNullOrWhiteSpace($Root)) { return '' }
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $rootFull = ''
    try { $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd($sep, $alt) } catch { return '' }
    if ([string]::IsNullOrEmpty($rootFull) -or $rootFull.EndsWith(':')) { return '' }   # a filesystem root has nothing above it
    $cmp = $(if (Test-OnWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal })
    $keyCmp = $(if (Test-OnWindows) { [System.StringComparer]::OrdinalIgnoreCase } else { [System.StringComparer]::Ordinal })
    $unGoverned = $false
    $haveSettings = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ($keyCmp)
    foreach ($f in @($Files)) {
        if ([string]::IsNullOrWhiteSpace($f)) { continue }
        $dir = ''
        try { $dir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($f)) } catch { $dir = '' }
        $found = $false
        while (-not [string]::IsNullOrWhiteSpace($dir)) {
            $d = $dir.TrimEnd($sep, $alt)
            if (-not ([string]::Equals($d, $rootFull, $cmp) -or $d.StartsWith($rootFull + $sep, $cmp))) { break }   # left the scan root
            $has = $false
            if (-not $haveSettings.TryGetValue($d, [ref]$has)) {
                try { $has = Test-Path -LiteralPath (Join-Path $d 'PSScriptAnalyzerSettings.psd1') -PathType Leaf } catch { $has = $false }
                $haveSettings[$d] = $has
            }
            if ($has) { $found = $true; break }
            if ([string]::Equals($d, $rootFull, $cmp)) { break }
            $dir = [System.IO.Path]::GetDirectoryName($d)
        }
        if (-not $found) { $unGoverned = $true; break }
    }
    if (-not $unGoverned) { return '' }
    $cur = ''
    try { $cur = [System.IO.Path]::GetDirectoryName($rootFull) } catch { $cur = '' }
    while (-not [string]::IsNullOrWhiteSpace($cur)) {
        $candidate = Join-Path $cur 'PSScriptAnalyzerSettings.psd1'
        $leaf = $false
        try { $leaf = Test-Path -LiteralPath $candidate -PathType Leaf } catch { $leaf = $false }
        if ($leaf) { return [System.IO.Path]::GetFullPath($candidate) }
        $parent = ''
        try { $parent = [System.IO.Path]::GetDirectoryName($cur) } catch { $parent = '' }
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cur) { break }
        $cur = $parent
    }
    return ''
}

function Get-ScanSettingsAboveRootWarning {
    # The one line every scan prints on stderr, managed or not, when Get-ScanSettingsAboveRoot names a file (dispatch
    # 000324, B1i; owner ruling REL1-R2): a managed scan is also NOT CERTIFIED (policy-settings-above-root); an unmanaged
    # scan proceeds as before. Names the file and the scan root.
    param([string]$SettingsPath, [string]$Root)
    return ('lsp-scan: warning: ' + $SettingsPath + ' is a settings file in a directory above the scan root (' + $Root +
        '), and no repository root (a directory holding .git) lies above the scan root, so this scan does not consult it' +
        ' and the settings it declares did not govern the files scanned. Scan from the repository root, or from the' +
        ' directory that holds the settings file. See docs/repository-scanning.md.')
}

# --- an aliased scan root (dispatch 000325, REL2; owner rulings REL2-R4 and REL1-RC1) ----------------------------------
# The settings walk (REL1-R1, REL1-R2) is lexical: it climbs the scan root AS GIVEN. A scan root reached through a
# junction, a symbolic link, a substituted drive or a mapped network drive therefore climbs the alias's parents, not the
# repository's: a managed scan of an alias into a repository's src\ found neither the repository root nor its settings
# file, and certified on PSES's defaults (dispatch 000324, row r1-junction-alias, both hosts). Measured again at the base
# of this leg for a junction, a substituted drive, a mapped drive and a file reached through a junction, on both hosts.
# The functions below read the root's FINAL path -- where the file system holds it -- and compare what the walk from
# there finds with what the walk from the path as given finds.

function Get-ScanFinalPathSource {
    # The C# behind Get-ScanFinalPath on Windows: GetFinalPathNameByHandleW on a handle opened for its attributes only
    # (FILE_READ_ATTRIBUTES; FILE_FLAG_BACKUP_SEMANTICS, so a directory opens too), with VOLUME_NAME_DOS. Every junction,
    # symbolic link, substituted drive and mapped network drive on the way is resolved: measured on both hosts, a
    # junction and a subst drive give the drive path they lead to, a mapped drive gives \\?\UNC\server\share\... The
    # \\?\ and \\?\UNC\ prefixes are turned back into an ordinary drive or UNC path. A path is opened with the \\?\
    # prefix, so a long one opens too. Compiles under Windows PowerShell 5.1 (C# 5) and PowerShell 7 alike.
    return @'
using System;
using System.Runtime.InteropServices;
using System.Text;
namespace PowerShellLsp.ScanAlias {
    public static class FinalPath {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandleW(IntPtr handle, StringBuilder buffer, uint size, uint flags);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr handle);
        public static string Get(string path, out int error) {
            error = 0;
            string open = path;
            if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) { open = path; }
            else if (path.StartsWith(@"\\", StringComparison.Ordinal)) { open = @"\\?\UNC\" + path.Substring(2); }
            else { open = @"\\?\" + path; }
            IntPtr h = CreateFileW(open, 0x80, 0x7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero);
            if (h == new IntPtr(-1)) { error = Marshal.GetLastWin32Error(); return null; }
            try {
                StringBuilder sb = new StringBuilder(1024);
                uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
                if (n >= (uint)sb.Capacity) {
                    sb = new StringBuilder((int)n + 1);
                    n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
                    if (n >= (uint)sb.Capacity) { n = 0; }
                }
                if (n == 0) { error = Marshal.GetLastWin32Error(); if (error == 0) { error = -1; } return null; }
                string s = sb.ToString();
                if (s.StartsWith(@"\\?\UNC\", StringComparison.Ordinal)) { return @"\\" + s.Substring(8); }
                if (s.StartsWith(@"\\?\", StringComparison.Ordinal)) { return s.Substring(4); }
                return s;
            } finally { CloseHandle(h); }
        }
    }
}
'@
}

function Get-ScanFinalPath {
    # THE FINAL PATH of $Path (dispatch 000325, REL2; ruling REL2-R4): where the file system holds it, every link on the way
    # resolved. Windows: GetFinalPathNameByHandleW (Get-ScanFinalPathSource), the type compiled once per process. Linux
    # and macOS: each component in turn, a symbolic link replaced by its target (resolved against the link's directory
    # when relative), as realpath(3) does -- so macOS's /var, a link to /private/var, resolves. Returns @{ Path; Error }:
    # Path is '' and Error says why when the final path cannot be read (the reader could not be compiled, a link that
    # leads nowhere, a permission error, a loop). Never throws.
    param([string]$Path = '')
    $out = [pscustomobject]@{ Path = ''; Error = '' }
    if ([string]::IsNullOrWhiteSpace($Path)) { $out.Error = 'no path'; return $out }
    $full = ''
    try { $full = [System.IO.Path]::GetFullPath($Path) } catch { $out.Error = [string]$_.Exception.Message; return $out }
    if (Test-OnWindows) {
        if ($null -eq ('PowerShellLsp.ScanAlias.FinalPath' -as [type])) {
            try { Add-Type -TypeDefinition (Get-ScanFinalPathSource) -ErrorAction Stop }
            catch { $out.Error = ('the final-path reader could not be compiled: ' + [string]$_.Exception.Message); return $out }
        }
        $err = 0
        $final = $null
        try { $final = [PowerShellLsp.ScanAlias.FinalPath]::Get($full, [ref]$err) } catch { $out.Error = [string]$_.Exception.Message; return $out }
        if ([string]::IsNullOrEmpty($final)) { $out.Error = ('the file system gave no final path (Windows error ' + $err + ')'); return $out }
        $out.Path = [string]$final
        return $out
    }
    try {
        $pending = New-Object 'System.Collections.Generic.List[string]'
        foreach ($p in $full.Split('/')) { if ($p -ne '') { $pending.Add($p) } }
        $cur = '/'
        $hops = 0
        $i = 0
        while ($i -lt $pending.Count) {
            $part = $pending[$i]; $i++
            if ($part -eq '.') { continue }
            if ($part -eq '..') { $up = [System.IO.Path]::GetDirectoryName($cur); if (-not [string]::IsNullOrEmpty($up)) { $cur = $up }; continue }
            $next = $(if ($cur -eq '/') { '/' + $part } else { $cur + '/' + $part })
            $item = Get-Item -LiteralPath $next -Force -ErrorAction Stop
            $target = ''
            if ([string]$item.LinkType -eq 'SymbolicLink') { $target = [string](@($item.Target)[0]) }
            if ([string]::IsNullOrEmpty($target)) { $cur = $next; continue }
            $hops++
            if ($hops -gt 40) { throw 'too many levels of symbolic links' }
            $rest = New-Object 'System.Collections.Generic.List[string]'
            foreach ($t in $target.Split('/')) { if ($t -ne '') { $rest.Add($t) } }
            for ($j = $i; $j -lt $pending.Count; $j++) { $rest.Add($pending[$j]) }
            if ($target.StartsWith('/')) { $cur = '/' }
            $pending = $rest
            $i = 0
        }
        $out.Path = $cur
    } catch {
        $out.Path = ''
        $out.Error = [string]$_.Exception.Message
    }
    return $out
}

function Get-ScanWalkFindings {
    # What the settings walk from $Root finds (dispatch 000325; the walk of rulings REL1-R1 and REL1-R2): RepositoryRoot,
    # the nearest directory at or above $Root holding .git (Get-ScanRepositoryRoot), and Settings, the nearest
    # PSScriptAnalyzerSettings.psd1 at or above $Root -- up to and including the repository root when there is one, else up
    # to the filesystem root, where REL1-R2 looks for one above a scan root. '' for either when there is none. Lexical, as
    # the lookup is; found the way the lookup finds one (Join-Path, Test-Path -LiteralPath -PathType Leaf). Never throws.
    param([string]$Root = '')
    $repo = Get-ScanRepositoryRoot -Root $Root
    $settings = ''
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $cmp = $(if (Test-OnWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal })
    $cur = ''
    try { $cur = [System.IO.Path]::GetFullPath($Root) } catch { $cur = '' }
    while (-not [string]::IsNullOrWhiteSpace($cur)) {
        $leaf = $false
        try { $leaf = Test-Path -LiteralPath (Join-Path $cur 'PSScriptAnalyzerSettings.psd1') -PathType Leaf } catch { $leaf = $false }
        if ($leaf) { $settings = [System.IO.Path]::GetFullPath((Join-Path $cur 'PSScriptAnalyzerSettings.psd1')); break }
        if ($repo -ne '' -and [string]::Equals($cur.TrimEnd($sep, $alt), ([string]$repo).TrimEnd($sep, $alt), $cmp)) { break }
        $parent = ''
        try { $parent = [System.IO.Path]::GetDirectoryName($cur) } catch { $parent = '' }
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cur) { break }
        $cur = $parent
    }
    return [pscustomobject]@{ RepositoryRoot = [string]$repo; Settings = $settings }
}

function Test-ScanSamePlace {
    # $true when $A and $B -- two paths the walks found -- are one file system object: their final paths (Get-ScanFinalPath)
    # are equal, compared as the platform compares paths, a trailing separator aside. $false when either is '' or either
    # final path cannot be read.
    param([string]$A = '', [string]$B = '')
    if ([string]::IsNullOrWhiteSpace($A) -or [string]::IsNullOrWhiteSpace($B)) { return $false }
    $fa = Get-ScanFinalPath -Path $A
    $fb = Get-ScanFinalPath -Path $B
    if ([string]::IsNullOrEmpty($fa.Path) -or [string]::IsNullOrEmpty($fb.Path)) { return $false }
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    $cmp = $(if (Test-OnWindows) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal })
    return [string]::Equals(([string]$fa.Path).TrimEnd($sep, $alt), ([string]$fb.Path).TrimEnd($sep, $alt), $cmp)
}

function Get-ScanRootAlias {
    # IS THE SCAN ROOT ALIASED? (dispatch 000325, REL2; owner rulings REL2-R4 and REL1-RC1, review finding R2 of dispatch
    # 000324; dispatch 000326, REL3, owner ruling REL3-R4.) $Root is the scan root as given (Get-ScanTargets' Root); $Target
    # is the path the scan was asked for, so a single-file scan reads the final path of the FILE (a file reached through a
    # link) and takes its folder. The root is ALIASED when the walk from its final path and the walk from the root as given
    # (Get-ScanWalkFindings) DISAGREE, IN EITHER DIRECTION: one finds a repository root or a settings file the other does not
    # -- compared as file system objects (Test-ScanSamePlace), so a drive letter and the UNC path it maps to, or two
    # spellings of one directory, are one place. REL2 refused only the direction where the final walk finds what the given
    # walk does not (ruling REL2-R4); the reverse -- a link whose walk as given finds a settings file or repository root the
    # walk from its final path does not -- certified with that file's rules (REL2 review finding R1), and ruling REL3-R4
    # refuses it too: REL2's option (a), adopted. When the final path is the given one, or both walks find the same, the root
    # is not aliased and nothing changes. A final path that cannot be read is ALIASED too, with Unreadable set: whether a
    # link leads elsewhere is then unknown (the charter's pre-authorized fork). Returns
    # @{ Aliased; Unreadable; Given; Final; Found; FoundSettings; GivenOnly; Detail }: Found names what only the final walk
    # found (FoundSettings: a settings file among it), GivenOnly what only the walk from the root as given found. Never throws.
    param([string]$Root = '', [string]$Target = '')
    $given = $Root
    try { $given = [System.IO.Path]::GetFullPath($Root) } catch { $given = $Root }
    $out = [pscustomobject]@{ Aliased = $false; Unreadable = $false; Given = $given; Final = ''; Found = ''; FoundSettings = $false; GivenOnly = ''; Detail = '' }
    if ([string]::IsNullOrWhiteSpace($Root)) { return $out }
    $probe = $given
    $isFile = $false
    if (-not [string]::IsNullOrWhiteSpace($Target)) {
        try { $isFile = Test-Path -LiteralPath $Target -PathType Leaf } catch { $isFile = $false }
        if ($isFile) { try { $probe = [System.IO.Path]::GetFullPath($Target) } catch { $probe = $Target } }
    }
    $fin = Get-ScanFinalPath -Path $probe
    if ([string]::IsNullOrEmpty($fin.Path)) {
        $out.Aliased = $true
        $out.Unreadable = $true
        $out.Detail = [string]$fin.Error
        return $out
    }
    $final = [string]$fin.Path
    if ($isFile) { try { $final = [System.IO.Path]::GetDirectoryName($final) } catch { } }
    $out.Final = $final
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $alt = [System.IO.Path]::AltDirectorySeparatorChar
    if ([string]::Equals($final.TrimEnd($sep, $alt), $given.TrimEnd($sep, $alt), [System.StringComparison]::Ordinal)) { return $out }
    $fromGiven = Get-ScanWalkFindings -Root $given
    $fromFinal = Get-ScanWalkFindings -Root $final
    $found = New-Object System.Collections.Generic.List[string]
    if ([string]$fromFinal.RepositoryRoot -ne '' -and -not (Test-ScanSamePlace -A $fromFinal.RepositoryRoot -B $fromGiven.RepositoryRoot)) {
        $found.Add('the repository root ' + [string]$fromFinal.RepositoryRoot)
    }
    if ([string]$fromFinal.Settings -ne '' -and -not (Test-ScanSamePlace -A $fromFinal.Settings -B $fromGiven.Settings)) {
        $found.Add('the settings file ' + [string]$fromFinal.Settings)
        $out.FoundSettings = $true
    }
    # The reverse direction (ruling REL3-R4): what the walk from the root as given finds and the walk from its final path
    # does not.
    $givenOnly = New-Object System.Collections.Generic.List[string]
    if ([string]$fromGiven.RepositoryRoot -ne '' -and -not (Test-ScanSamePlace -A $fromGiven.RepositoryRoot -B $fromFinal.RepositoryRoot)) {
        $givenOnly.Add('the repository root ' + [string]$fromGiven.RepositoryRoot)
    }
    if ([string]$fromGiven.Settings -ne '' -and -not (Test-ScanSamePlace -A $fromGiven.Settings -B $fromFinal.Settings)) {
        $givenOnly.Add('the settings file ' + [string]$fromGiven.Settings)
    }
    if ($found.Count -gt 0 -or $givenOnly.Count -gt 0) {
        $out.Aliased = $true
        $out.Found = ($found.ToArray() -join ' and ')
        $out.GivenOnly = ($givenOnly.ToArray() -join ' and ')
    }
    return $out
}

function Get-ScanRootAliasWarning {
    # The one line every scan prints on stderr, managed or not, when Get-ScanRootAlias reads the root as aliased (dispatch
    # 000325, ruling REL2-R4; dispatch 000326, ruling REL3-R4): a managed scan is also NOT CERTIFIED
    # (policy-scan-root-aliased); an unmanaged scan proceeds as before. Names both paths and what each walk found that the
    # other does not -- or, when the final path could not be read, the path and why. With only the direction REL2 refused,
    # the words are exactly REL2's. Otherwise the ending is definite ("did not govern") only when the final walk found a
    # settings file the other did not (FoundSettings); else it is hedged ("may not govern"): when only repository roots
    # differ, both walks can reach one settings file (the leg's review, R3 and S4).
    param($Alias)
    if ([bool]$Alias.Unreadable) {
        return ('lsp-scan: warning: the final path of the scan root ' + [string]$Alias.Given + ' could not be read (' + [string]$Alias.Detail +
            '), so whether a junction, a symbolic link or a substituted or mapped drive leads it to a repository root or a settings' +
            ' file this scan does not consult is unknown. Scan a path that is not reached through a link. See docs/repository-scanning.md.')
    }
    $found = [string]$Alias.Found
    $givenOnly = ''
    if ($null -ne $Alias.PSObject.Properties['GivenOnly']) { $givenOnly = [string]$Alias.GivenOnly }
    $text = 'lsp-scan: warning: the scan root ' + [string]$Alias.Given + ' is reached through a junction, a symbolic link or a substituted' +
        ' or mapped drive; its final path is ' + [string]$Alias.Final
    if (-not [string]::IsNullOrEmpty($found)) {
        $text += ', and the settings walk from there finds ' + $found + ', which the walk from the scan root as given does not'
    }
    if (-not [string]::IsNullOrEmpty($givenOnly)) {
        $text += $(if ([string]::IsNullOrEmpty($found)) { ', and' } else { ', while' })
        $text += ' the settings walk from the scan root as given finds ' + $givenOnly + ', which the walk from its final path does not'
    }
    # An alias object without FoundSettings (one built by hand) reads a non-empty Found as naming a settings file.
    $foundSettings = -not [string]::IsNullOrEmpty($found)
    if ($null -ne $Alias.PSObject.Properties['FoundSettings']) { $foundSettings = [bool]$Alias.FoundSettings }
    if (-not [string]::IsNullOrEmpty($found) -and ([string]::IsNullOrEmpty($givenOnly) -or $foundSettings)) {
        $text += ', so the settings that govern the repository did not govern this scan.'
    } else {
        $text += ', so what governed this scan may not govern these files where the file system holds them.'
    }
    return ($text + ' Scan the final path. See docs/repository-scanning.md.')
}

function Get-ScanRelativeUri {
    # A SARIF artifactLocation.uri: the file path relative to the scan root, with forward
    # slashes (the SARIF + GitHub code-scanning convention). A file under the root yields a
    # root-relative path; a file outside the root (or no root) yields the absolute path with
    # forward slashes. Never throws.
    param([string]$FilePath, [string]$Root)
    $full = $FilePath
    try { $full = [System.IO.Path]::GetFullPath($FilePath) } catch { $full = $FilePath }
    $rootFull = ''
    if (-not [string]::IsNullOrWhiteSpace($Root)) {
        try { $rootFull = [System.IO.Path]::GetFullPath($Root) } catch { $rootFull = '' }
    }
    $rel = $full
    if (-not [string]::IsNullOrWhiteSpace($rootFull)) {
        $sep = [System.IO.Path]::DirectorySeparatorChar
        $alt = [System.IO.Path]::AltDirectorySeparatorChar
        $rootTrim = $rootFull.TrimEnd($sep, $alt)
        if ($full.StartsWith($rootTrim + $sep, [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = $full.Substring($rootTrim.Length + 1)
        } elseif ([string]::Equals($full, $rootTrim, [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = [System.IO.Path]::GetFileName($full)
        }
    }
    return ($rel -replace '\\', '/')
}

# --- SARIF 2.1.0 assembly (honest severity mapping) ------------------------
# Severity-to-SARIF-level mapping (dispatch 000057 OQ2 -- map honestly, never inflate or
# deflate). The tool's diagnostic severities are Error / Warning / Information / Hint
# (ConvertTo-DiagRecord in lsp-common.ps1) plus parser 'Error'. SARIF 2.1.0 defines exactly
# four result levels: error, warning, note, none. The mapping is one-to-one where SARIF has
# a matching level (Error->error, Warning->warning); the ONLY fold is Information AND Hint
# -> note, because SARIF has no separate "info"/"hint" level below warning -- note is its
# least-alarming non-suppressed level. Nothing is mapped to 'none' (which suppresses a
# result from code-scanning views): an unknown severity maps to 'warning', so a finding is
# never silently dropped by a mapping gap. Documented in CHANGELOG.md and README.md.

function Get-ScanSeverityRank {
    # Rank a SARIF level for threshold comparison: LOWER means MORE severe, so an at-or-above
    # test is a single `-le`. 99 is the never-gates rank for a level outside the ordered set
    # ('none', or an unmappable value) -- it can never satisfy `-le` against any real threshold.
    param([string]$SarifLevel)
    switch (([string]$SarifLevel).ToLowerInvariant()) {
        'error'   { return 1 }
        'warning' { return 2 }
        'note'    { return 3 }
        default   { return 99 }
    }
}

function Get-FailExitCode {
    # The -FailOn exit-code policy (dispatch 000057; moved here from lsp-scan.ps1 by dispatch
    # 000127 so the policy is unit-testable as a PURE function -- lsp-scan.ps1 runs a scan on
    # dot-source, so a matrix test could not reach it in place. Behavior is unchanged: the
    # script dot-sources this library, and the default 'none' still never gates).
    #
    # Returns 2 when ANY finding's SARIF level is at or above $FailOn, else 0. 'none' (the
    # default) never gates: absent the parameter, the exit code is exactly what it has been
    # since 000057 -- the SARIF-upload pattern is to emit and let code scanning surface.
    param([object[]]$Findings, [string]$FailOn)
    if ($FailOn -eq 'none') { return 0 }
    $threshold = Get-ScanSeverityRank $FailOn
    foreach ($f in @($Findings)) {
        $rank = Get-ScanSeverityRank (ConvertTo-SarifLevel ([string](Get-Prop $f 'severity')))
        if ($rank -le $threshold) { return 2 }
    }
    return 0
}

function ConvertTo-SarifLevel {
    param([string]$Severity)
    switch (([string]$Severity).ToLowerInvariant()) {
        'error'       { return 'error' }
        'warning'     { return 'warning' }
        'information' { return 'note' }
        'hint'        { return 'note' }
        default       { return 'warning' }
    }
}

function Get-ScanRuleKey {
    # The stable rule id for a finding, used for BOTH the SARIF rule table (driver.rules[].id)
    # and each result's ruleId so they always agree. Prefer the analyzer rule code (ruleId);
    # fall back to the source label (e.g. 'parser') when a finding has no rule code; finally
    # 'powershell-lsp'. Never empty (an empty ruleId weakens a SARIF result).
    param($Finding)
    $ruleId = [string](Get-Prop $Finding 'ruleId')
    if (-not [string]::IsNullOrWhiteSpace($ruleId)) { return $ruleId }
    $src = [string](Get-Prop $Finding 'source')
    if (-not [string]::IsNullOrWhiteSpace($src)) { return $src }
    return 'powershell-lsp'
}

function New-SarifResult {
    # One SARIF result object for a single finding. Line/col are clamped to >= 1 (SARIF region
    # numbers are 1-based and must be positive; the tool already emits 1-based, this is a
    # defensive floor). message.text falls back to the rule key when a finding carries no
    # message, so a result is never empty-texted.
    param($Finding, [int]$RuleIndex, [string]$RelativeUri, [string]$RuleKey)
    $line = 1
    $lv = Get-Prop $Finding 'line'; if ($null -ne $lv -and [int]$lv -ge 1) { $line = [int]$lv }
    $col = 1
    $cv = Get-Prop $Finding 'col'; if ($null -ne $cv -and [int]$cv -ge 1) { $col = [int]$cv }
    $sev = [string](Get-Prop $Finding 'severity')
    $msg = [string](Get-Prop $Finding 'message')
    if ([string]::IsNullOrWhiteSpace($msg)) { $msg = [string]$RuleKey }
    return [ordered]@{
        ruleId    = [string]$RuleKey
        ruleIndex = [int]$RuleIndex
        level     = (ConvertTo-SarifLevel $sev)
        message   = [ordered]@{ text = $msg }
        locations = @(
            [ordered]@{
                physicalLocation = [ordered]@{
                    artifactLocation = [ordered]@{ uri = [string]$RelativeUri; uriBaseId = 'SRCROOT' }
                    region           = [ordered]@{ startLine = $line; startColumn = $col }
                }
            }
        )
    }
}

# Bounded enumeration cap for not-analyzed file names surfaced to CI (the SARIF invocation
# notifications and the incomplete-scan stderr line). scripts/ holds ~two dozen PowerShell
# files, so a realistic INCOMPLETE names every unanalyzed file; the cap only engages on a
# pathological large-tree scan, where it shows the first $Cap (sorted) names and states the
# total. Text mode (a local, human-invoked full report) is intentionally NOT capped.
$script:ScanNotAnalyzedNameCap = 50

function Get-ScanNotAnalyzedNames {
    # Map a set of not-analyzed files to sorted, root-relative names (bounded to $Cap), each with the
    # elapsed ms it ran before the budget cut it (dispatch 000132 leg 2). ONE source so the SARIF
    # notifications and the incomplete-scan stderr line bound, order, and time the names identically.
    # Accepts EITHER bare path strings (elapsed unknown -> $null) OR objects carrying .Path (or .File),
    # .ElapsedMs and, since dispatch 000304, .Reasons (the receipt reason codes; absent -> none).
    # Returns @{
    #   Names    = <string[]> (<= Cap, sorted, forward-slash relative) -- the unchanged 000131 surface;
    #   Items    = <object[]> of @{ Name = <rel>; ElapsedMs = <int|$null>; Reasons = <string[]>;
    #              Kind = 'file' | 'directory' }, in the same order as Names;
    #   Total    = <int>; Overflow = <int>;
    #   DirectoryTotal = <int> -- how many of Total are directories the scan could not list }.
    # An entry whose .Kind is 'directory' (dispatch 000313: a directory below the scan root the listing
    # could not read) is named with a trailing '/', so no surface can mistake it for a file.
    # $Cap <= 0 means no cap (enumerate all). Blank/null entries are dropped; never throws on empty.
    param(
        [object[]]$NotAnalyzed,
        [string]$Root,
        [int]$Cap = $script:ScanNotAnalyzedNameCap
    )
    $items = New-Object System.Collections.ArrayList
    foreach ($entry in @($NotAnalyzed)) {
        if ($null -eq $entry) { continue }
        $path = ''
        $elapsed = $null
        $why = @()
        $kind = 'file'
        if ($entry -is [string]) {
            $path = [string]$entry
        } else {
            $path = [string](Get-Prop $entry 'Path')
            if ([string]::IsNullOrWhiteSpace($path)) { $path = [string](Get-Prop $entry 'File') }
            $ev = Get-Prop $entry 'ElapsedMs'
            if ($null -ne $ev -and "$ev" -ne '') { $elapsed = [int]$ev }
            $why = @(@(Get-Prop $entry 'Reasons') | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ })
            if ([string](Get-Prop $entry 'Kind') -eq 'directory') { $kind = 'directory' }
        }
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        $name = $(if ($kind -eq 'directory') { Get-ScanDirectoryDisplayName -Path $path -Root $Root } else { Get-ScanRelativeUri -FilePath $path -Root $Root })
        [void]$items.Add([pscustomobject]@{ Name = $name; ElapsedMs = $elapsed; Reasons = $why; Kind = $kind })
    }
    $sorted = @(@($items) | Sort-Object -Property Name)
    $total = $sorted.Count
    $shown = if ($Cap -gt 0 -and $total -gt $Cap) { @($sorted[0..($Cap - 1)]) } else { @($sorted) }
    return @{
        Names          = @(@($shown) | ForEach-Object { [string]$_.Name })
        Items          = @($shown)
        Total          = $total
        Overflow       = ($total - @($shown).Count)
        DirectoryTotal = @($sorted | Where-Object { [string]$_.Kind -eq 'directory' }).Count
    }
}

function New-SarifReport {
    # Assemble a SARIF 2.1.0 log object (ready for ConvertTo-Json) from the flat finding set.
    # Each finding is expected to carry file / line / col / severity / ruleId / source / message.
    # The single run declares the tool driver (name/version/informationUri) and a deduplicated
    # rule table (reportingDescriptor[]); each result references its rule by index. A scan that
    # could not fully analyze every file is reported via invocations[].executionSuccessful=$false
    # (never a silent clean report), and each unanalyzed file is NAMED via an
    # invocations[].toolExecutionNotifications[] entry (dispatch 000131 -- diagnosability: a timeout
    # you cannot attribute to a file is one you cannot fix). That notification vehicle keeps the
    # SARIF schema-valid and is ingested as tool status by code scanning (never a spurious alert),
    # so the finding set is byte-identical to before and a COMPLETE scan grows no notifications
    # array at all. originalUriBaseIds.SRCROOT anchors the relative URIs to the scan root.
    #
    # -PolicyReport (dispatch 000305, B1; New-ScanPolicyReport in scripts/lib/lsp-policy.ps1) rides as
    # invocations[0].properties.policy -- the declared policy's identity, the obligations and the
    # managed verdict -- and a managed scan that is NOT certified adds one error notification per
    # reason. $null (an unmanaged scan with no -OrgPolicyPath) adds nothing: that SARIF is
    # byte-identical to before.
    param(
        [object[]]$Findings,
        [string]$Root,
        [string]$ToolVersion = '',
        [bool]$ExecutionSuccessful = $true,
        [object[]]$NotAnalyzed = @(),
        $PolicyReport = $null
    )
    $items = @(@($Findings) | Where-Object { $null -ne $_ })
    if ([string]::IsNullOrWhiteSpace($ToolVersion)) { $ToolVersion = Get-PluginVersion }

    # Distinct rule table in first-seen order; map rule key -> index for the result references.
    $ruleOrder = New-Object System.Collections.ArrayList
    $ruleIndex = @{}
    foreach ($f in $items) {
        $key = Get-ScanRuleKey $f
        if (-not $ruleIndex.ContainsKey($key)) {
            $ruleIndex[$key] = $ruleOrder.Count
            [void]$ruleOrder.Add($key)
        }
    }
    $rules = New-Object System.Collections.ArrayList
    foreach ($key in $ruleOrder) {
        [void]$rules.Add([ordered]@{
            id               = [string]$key
            name             = [string]$key
            shortDescription = [ordered]@{ text = ('PowerShell diagnostic rule ' + [string]$key) }
        })
    }

    $results = New-Object System.Collections.ArrayList
    foreach ($f in $items) {
        $key = Get-ScanRuleKey $f
        $idx = [int]$ruleIndex[$key]
        $rel = Get-ScanRelativeUri -FilePath ([string](Get-Prop $f 'file')) -Root $Root
        [void]$results.Add((New-SarifResult -Finding $f -RuleIndex $idx -RelativeUri $rel -RuleKey $key))
    }

    $driver = [ordered]@{
        name           = 'powershell-lsp'
        version        = [string]$ToolVersion
        informationUri = 'https://github.com/manderse21/claude-powershell-lsp'
        rules          = @($rules)
    }
    $invocation = [ordered]@{ executionSuccessful = [bool]$ExecutionSuccessful }
    # Name the unanalyzed files (dispatch 000131), each WITH the elapsed ms it ran before the budget
    # cut it (dispatch 000132 leg 2 -- the elapsed rides IN the message text so the workflow annotation,
    # which echoes message.text, surfaces it for free). Only when there ARE any, so a complete scan's
    # invocation stays byte-identical to before. Each name is a SARIF toolExecutionNotification --
    # a runtime tool-status entry (NOT a result), carrying the file's SRCROOT-relative location so
    # it is navigable in code scanning without becoming a spurious alert. Bounded to the cap, with
    # a trailing summary notification when the set overflows.
    $na = Get-ScanNotAnalyzedNames -NotAnalyzed $NotAnalyzed -Root $Root
    $notifs = New-Object System.Collections.ArrayList
    if ($na.Total -gt 0) {
        foreach ($it in $na.Items) {
            $rel = [string]$it.Name
            $elapsed = $it.ElapsedMs
            $why = @($it.Reasons)
            # The receipt reason codes (dispatch 000304) ride IN the text, so the workflow annotation
            # that echoes message.text names the cause, and in a property bag, so a reader can parse
            # them. A bare-path entry carries none, and its text is byte-identical to before.
            $tail = if ($why.Count -gt 0) { ' (scan INCOMPLETE for this file; reasons: ' + ($why -join ', ') + ').' } else { ' (scan INCOMPLETE for this file).' }
            $text = if ([string]$it.Kind -eq 'directory') {
                # A directory below the scan root the listing could not read (dispatch 000313): whatever it
                # holds was never seen, so the notification says so rather than naming it like a file.
                'powershell-lsp: could not list ' + $rel + ' (scan INCOMPLETE: nothing under this directory was analyzed; reasons: ' + ($why -join ', ') + ').'
            } elseif ($null -ne $elapsed) {
                'powershell-lsp: could not analyze ' + $rel + ' after ' + [int]$elapsed + 'ms' + $tail
            } else {
                'powershell-lsp: could not analyze ' + $rel + $tail
            }
            $notif = [ordered]@{
                level     = 'error'
                message   = [ordered]@{ text = $text }
                locations = @(
                    [ordered]@{
                        physicalLocation = [ordered]@{
                            artifactLocation = [ordered]@{ uri = $rel; uriBaseId = 'SRCROOT' }
                        }
                    }
                )
            }
            if ($why.Count -gt 0) { $notif['properties'] = [ordered]@{ reasons = @($why) } }
            [void]$notifs.Add($notif)
        }
        if ($na.Overflow -gt 0) {
            [void]$notifs.Add([ordered]@{
                level   = 'error'
                message = [ordered]@{ text = ('powershell-lsp: and ' + $na.Overflow + ' more file(s) could not be analyzed (' + $na.Total + ' total).') }
            })
        }
    }
    # A managed scan that is not certified says why, one notification per reason code (dispatch 000305).
    if ($null -ne $PolicyReport -and [string]$PolicyReport['certification'] -eq 'not-certified') {
        foreach ($note in @($PolicyReport['notes'])) {
            if ($null -eq $note) { continue }
            [void]$notifs.Add([ordered]@{
                level      = 'error'
                message    = [ordered]@{ text = ('powershell-lsp: managed policy NOT CERTIFIED -- ' + [string]$note.code + ': ' + [string]$note.meaning) }
                properties = [ordered]@{ reason = [string]$note.code }
            })
        }
    }
    if ($notifs.Count -gt 0) { $invocation['toolExecutionNotifications'] = @($notifs) }
    if ($null -ne $PolicyReport) { $invocation['properties'] = [ordered]@{ policy = $PolicyReport } }
    $run = [ordered]@{
        tool        = [ordered]@{ driver = $driver }
        results     = @($results)
        invocations = @( $invocation )
    }
    # Anchor relative URIs to the scan root so a code-scanning consumer can resolve them.
    $rootUri = ''
    try { $rootUri = ConvertTo-FileUri $Root } catch { $rootUri = '' }
    if (-not [string]::IsNullOrWhiteSpace($rootUri)) {
        if (-not $rootUri.EndsWith('/')) { $rootUri = $rootUri + '/' }
        $run['originalUriBaseIds'] = [ordered]@{ SRCROOT = [ordered]@{ uri = $rootUri } }
    }
    return [ordered]@{
        '$schema' = 'https://json.schemastore.org/sarif-2.1.0.json'
        version   = '2.1.0'
        runs      = @($run)
    }
}

function Format-ScanTextReport {
    # The human-readable text mode: one line per finding grouped by file, then a summary.
    # Mirrors the in-agent hook's rendering idiom ([Level] line N, col C -- message (label))
    # so a finding reads the same in-CI as in-agent. Returns a single multi-line string.
    # -NotAnalyzed takes bare paths or the lsp-scan.ps1 records (.Path/.ElapsedMs/.Reasons/.Completeness,
    # dispatch 000304); a record's reason codes are printed beside its name. A record whose completeness
    # is 'partial' had a VALID receipt for a partial analysis (a file that does not parse, say), and
    # says so, so it is never mistaken for a file with no receipt (owner ruling A2-Q01, 2026-10-11).
    # -PolicyReport (dispatch 000305) appends a Policy section -- the mode, the declared policy and its
    # identity, and a managed scan's verdict with each reason. $null appends nothing.
    param(
        [object[]]$Findings,
        [string]$Root,
        [int]$Skipped = 0,
        [int]$FilesScanned = 0,
        [object[]]$NotAnalyzed = @(),
        $PolicyReport = $null
    )
    $items = @(@($Findings) | Where-Object { $null -ne $_ })
    $sb = New-Object System.Text.StringBuilder
    # Group by relative file path, preserving a stable (sorted) file order.
    $byFile = @{}
    foreach ($f in $items) {
        $rel = Get-ScanRelativeUri -FilePath ([string](Get-Prop $f 'file')) -Root $Root
        if (-not $byFile.ContainsKey($rel)) { $byFile[$rel] = New-Object System.Collections.ArrayList }
        [void]$byFile[$rel].Add($f)
    }
    foreach ($rel in (@($byFile.Keys) | Sort-Object)) {
        [void]$sb.AppendLine($rel + ':')
        $rows = @($byFile[$rel] | Sort-Object @{ Expression = { [int](Get-Prop $_ 'line') } }, @{ Expression = { [int](Get-Prop $_ 'col') } })
        foreach ($f in $rows) {
            $sev = [string](Get-Prop $f 'severity')
            $line = [string](Get-Prop $f 'line')
            $col = [string](Get-Prop $f 'col')
            $src = [string](Get-Prop $f 'source')
            $code = [string](Get-Prop $f 'ruleId')
            $msg = [string](Get-Prop $f 'message')
            $hasCode = $code -and ($code -ne '0')
            $label = if ($hasCode -and $src) { $src + '/' + $code } elseif ($src) { $src } else { 'parser' }
            [void]$sb.AppendLine('  [' + $sev + '] line ' + $line + ', col ' + $col + ' -- ' + $msg + ' (' + $label + ')')
        }
    }
    $fileCount = @($byFile.Keys).Count
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine($items.Count.ToString() + ' finding(s) in ' + $fileCount + ' file(s); ' +
        $FilesScanned + ' PowerShell file(s) scanned, ' + $Skipped + ' non-PowerShell file(s) skipped.')
    $na = @(@($NotAnalyzed) | Where-Object { $null -ne $_ -and -not ($_ -is [string] -and [string]::IsNullOrWhiteSpace($_)) })
    if ($na.Count -gt 0) {
        # A directory the listing could not read (dispatch 000313) is counted apart from the files, so the
        # header stays exactly what it was when there is none.
        $dirCount = @($na | Where-Object { -not ($_ -is [string]) -and [string](Get-Prop $_ 'Kind') -eq 'directory' }).Count
        $head = 'WARNING: ' + ($na.Count - $dirCount) + ' file(s) could NOT be analyzed'
        if ($dirCount -gt 0) { $head = $head + ' and ' + $dirCount + ' directory(ies) could NOT be listed' }
        [void]$sb.AppendLine($head + ' (no COMPLETE completion receipt -- not a clean result):')
        foreach ($entry in $na) {
            if ($entry -is [string]) { [void]$sb.AppendLine('  ' + (Get-ScanRelativeUri -FilePath $entry -Root $Root)); continue }
            $p = [string](Get-Prop $entry 'Path')
            if ([string]::IsNullOrWhiteSpace($p)) { $p = [string](Get-Prop $entry 'File') }
            $why = @(@(Get-Prop $entry 'Reasons') | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
            $partial = ([string](Get-Prop $entry 'Completeness') -eq 'partial')
            if ([string](Get-Prop $entry 'Kind') -eq 'directory') {
                [void]$sb.AppendLine('  ' + (Get-ScanDirectoryDisplayName -Path $p -Root $Root) + ' (directory could not be listed; reasons: ' + ($why -join ', ') + ')')
                continue
            }
            $line = '  ' + (Get-ScanRelativeUri -FilePath $p -Root $Root)
            if ($partial) {
                $line = $line + ' (valid receipt, PARTIAL analysis'
                if ($why.Count -gt 0) { $line = $line + '; reasons: ' + ($why -join ', ') }
                $line = $line + ')'
            } elseif ($why.Count -gt 0) { $line = $line + ' (reasons: ' + ($why -join ', ') + ')' }
            [void]$sb.AppendLine($line)
        }
    }
    if ($null -ne $PolicyReport) {
        $mode = [string]$PolicyReport['mode'] + ' (' + [string]$PolicyReport['modeSource'] + ')'
        $decl = $PolicyReport['declared']
        if ($null -eq $decl) {
            [void]$sb.AppendLine('Policy: mode ' + $mode + '; no policy declared (-OrgPolicyPath).')
        } else {
            $state = $(if ([bool]$decl['usable']) { 'usable' } else { 'NOT usable (' + [string]$decl['reason'] + ')' })
            $line = 'Policy: mode ' + $mode + '; declared ' + [string]$decl['path'] + ' -- ' + $state
            $eff = $PolicyReport['effective']
            if ($null -ne $eff -and -not [string]::IsNullOrWhiteSpace([string]$eff['sha256'])) { $line = $line + '; effective policy sha256 ' + [string]$eff['sha256'] }
            [void]$sb.AppendLine($line + '.')
        }
        switch ([string]$PolicyReport['certification']) {
            'certified' { [void]$sb.AppendLine('Policy: CERTIFIED (managed mode) -- the declared policy was applied to every file, with evidence from each party.') }
            'not-certified' {
                [void]$sb.AppendLine('Policy: NOT CERTIFIED (managed mode):')
                foreach ($note in @($PolicyReport['notes'])) {
                    if ($null -ne $note) { [void]$sb.AppendLine('  ' + [string]$note.code + ': ' + [string]$note.meaning) }
                }
            }
            default { [void]$sb.AppendLine('Policy: unmanaged scan -- nothing is certified or refused (-PolicyMode closed certifies).') }
        }
    }
    return $sb.ToString().TrimEnd()
}

# --- one-engine derivation: drive the real hook over a real file -----------
# These wrap the real session lifecycle + PostToolUse client so the scan reuses the EXACT
# request/shape path of the in-agent hook (dispatch 000057: a SIBLING invocation, not a fork).
# They mirror tests/corpus/Corpus.Common.ps1 (the corpus's proven derivation) but are the
# production path; the SARIF-scan test cross-checks them against the committed corpus snapshots.

function Set-ScanChildFormatterOff {
    # FORMATTER-OFF CONTAINMENT for a scan child (dispatch 000304, A2 -- the narrow slice moved here
    # from A3; the eight analysis knobs followed in dispatch 000314, Set-ScanChildDeclaredOptions
    # below). formatOnEdit=apply makes the client
    # ask the daemon to REWRITE the analyzed file and then drop the pre-rewrite findings, so a scan
    # that inherited it rewrote what it scanned and reported nothing (A1 measured it). Overriding the
    # one spelling the scan names is not enough: the option resolver (Get-RawPluginOption) accepts
    # ANY CLAUDE_PLUGIN_OPTION_* name that normalizes to the knob -- underscores stripped, case
    # ignored -- and takes the first non-blank one it enumerates, so FORMAT_ON_EDIT (or, on Linux and
    # macOS, Claude Code's own upper-cased export) would still win some runs. So EVERY spelling is
    # removed from the child's block, and exactly one is set, to off. Explicit beats a profile
    # mapping, so a profile that maps formatOnEdit=suggest resolves off as well. Edits the child's
    # ProcessStartInfo only -- never this process's environment.
    # EVERY SPELLING EITHER RUNTIME READS (dispatch 000325, REL2; owner ruling REL2-R1; review finding R2 of
    # dispatch 000314). Which names were spellings used to be decided by the scan host's own comparison, and a
    # child can run on the other runtime: PowerShell 7 reads U+200B ZERO WIDTH SPACE as nothing and Windows
    # PowerShell 5.1 does not; 5.1 reads U+A7F2 as nothing and PowerShell 7 does not. Measured at the base, three
    # times 8 runs: a PowerShell 7 scan's 5.1 child resolved format<U+A7F2>OnEdit=apply in 8 of 8 each time, and a
    # 5.1 scan's PowerShell 7 child format<U+200B>OnEdit=apply in 2, 5 and 4 of 8 (which spelling a PowerShell 7
    # child enumerates first changes from one process to the next) -- formatting on, so the daemon could rewrite
    # the scanned file. Test-ScanOptionSpelling decides now, as it does for the eight declared knobs below.
    param([Parameter(Mandatory = $true)][System.Diagnostics.ProcessStartInfo]$StartInfo)
    foreach ($name in @($StartInfo.EnvironmentVariables.Keys)) {
        $n = [string]$name
        if (Test-ScanOptionSpelling -Name $n -Key @('formatOnEdit')) { $StartInfo.EnvironmentVariables.Remove($n) }
    }
    $StartInfo.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_formatOnEdit'] = 'off'
}

function Set-ScanChildPolicy {
    # THE DECLARED POLICY REACHES THE MAIN PASS (dispatch 000305, B1; owner ruling O03 "full main
    # pass"). An explicit -OrgPolicyPath used to drive only the scan's own post-pass; the daemon and the
    # per-file client read orgPolicy from their environment, which the scan never touched -- so the
    # flag alone did not make RequiredRules, SeverityOverrides or ExcludeRules govern the findings, and
    # an ambient orgPolicy could. Every scan child now carries the DECLARED path the way it already
    # reads the knob: session-start forwards it to the daemon (RequiredRules) and the client applies
    # it (ExcludeRules, SeverityOverrides, ProhibitedSuppressions, and the closed-mode fail-closed). As
    # with formatOnEdit above, EVERY spelling the option resolver accepts is removed first and exactly
    # one is set, so an ambient orgPolicy under another spelling cannot win the enumeration -- every
    # spelling EITHER runtime reads, decided by Test-ScanOptionSpelling (dispatch 000325, ruling REL2-R1):
    # at the base an org<U+200B>Policy displaced a declared -OrgPolicyPath in 1, 3 and 4 of 8 runs (three
    # measurements) of a 5.1 scan whose child was PowerShell 7, and a PowerShell 7 scan left org<U+A7F2>Policy for
    # its 5.1 children.
    # $PolicyMode, when given (an explicit -PolicyMode), is set as POWERSHELL_LSP_POLICY_MODE so the
    # children fail closed exactly when the scan is managed; when it is '' the children inherit the
    # same environment value the scan resolved its mode from. An empty -OrgPolicyPath changes nothing:
    # the unmanaged default scan's children are exactly what they were.
    param(
        [Parameter(Mandatory = $true)][System.Diagnostics.ProcessStartInfo]$StartInfo,
        [string]$OrgPolicyPath = '',
        [string]$PolicyMode = ''
    )
    if (-not [string]::IsNullOrWhiteSpace($OrgPolicyPath)) {
        foreach ($name in @($StartInfo.EnvironmentVariables.Keys)) {
            $n = [string]$name
            if (Test-ScanOptionSpelling -Name $n -Key @('orgPolicy')) { $StartInfo.EnvironmentVariables.Remove($n) }
        }
        $StartInfo.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_orgPolicy'] = $OrgPolicyPath
    }
    if (-not [string]::IsNullOrWhiteSpace($PolicyMode)) {
        $StartInfo.EnvironmentVariables['POWERSHELL_LSP_POLICY_MODE'] = $PolicyMode
    }
}

function ConvertTo-ScanOptionPattern {
    # A knob's name as ANY host's option resolver may read it (dispatch 000314, ER2). Get-RawPluginOption
    # (scripts/lib/lsp-common.ps1) strips underscores, lower-cases, and compares with PowerShell -eq: a
    # case-insensitive comparison under the invariant culture, which reads some characters as nothing and
    # others as letters -- and which ones depends on the runtime and on the Unicode data it carries. Measured
    # by the dispatch 000314 census of every code point and by its review: PowerShell 7 (ICU) reads a
    # zero-width space or an ASCII control character as nothing, and a circled, negative-circled,
    # mathematical or combining letter (U+0364 COMBINING LATIN SMALL LETTER E) as that letter; Windows
    # PowerShell 5.1 (NLS) reads none of those so, but reads a thorn as 'th', an oe ligature as 'oe', a
    # Japanese repetition mark as the letter before it -- and U+A7F2 MODIFIER LETTER CAPITAL C, which
    # PowerShell 7 reads (and decomposes) as c, as nothing. A scan run by one host spawns its children on the
    # other whenever both are installed (they prefer pwsh; -PsHost chooses), so neither the resolver replayed
    # on the scan's runtime nor that runtime's Unicode decomposition tells what a child reads.
    # So the pattern assumes nothing about a character outside printable ASCII. A printable ASCII character
    # stands for itself (A-Z lowered, the underscore dropped); every other character -- any letter, mark,
    # symbol, control or format character, an unpaired surrogate -- stands for any run of characters, or
    # none ([char]0 in the result, a run of them collapsed to one). A name any runtime reads as a knob
    # therefore fits that knob's name, whatever that runtime's Unicode data. It can also fit a name no
    # resolver reads, or an exotic name some runtime reads as another knob whose ASCII letters happen to fit
    # around the wildcards; neither is a name a configuration writes (Claude Code exports ASCII names), and
    # the census puts every character into every other knob's name without one of the declared knobs fitting.
    param([string]$Text)
    $sb = New-Object System.Text.StringBuilder
    $wild = $false
    foreach ($ch in $Text.ToCharArray()) {
        $n = [int]$ch
        if ($n -eq 0x5F) { continue }
        if ($n -ge 0x20 -and $n -le 0x7E) {
            if ($n -ge 0x41 -and $n -le 0x5A) { $n = $n + 0x20 }
            [void]$sb.Append([char]$n)
            $wild = $false
        } elseif (-not $wild) {
            [void]$sb.Append([char]0)
            $wild = $true
        }
    }
    return $sb.ToString()
}

function Test-ScanOptionPatternMatch {
    # Does ALL of $Target fit $Pattern (ConvertTo-ScanOptionPattern; [char]0 = any run of characters, or
    # none)? The greedy wildcard match: no regular expression, so no name, however long or crafted, can make
    # it backtrack without bound -- at worst it is the product of the two lengths.
    param([string]$Pattern, [string]$Target)
    $t = 0; $p = 0; $star = -1; $mark = 0
    while ($t -lt $Target.Length) {
        if ($p -lt $Pattern.Length -and [int]$Pattern[$p] -eq 0) { $star = $p; $mark = $t; $p++; continue }
        if ($p -lt $Pattern.Length -and [int]$Pattern[$p] -eq [int]$Target[$t]) { $p++; $t++; continue }
        if ($star -ge 0) { $p = $star + 1; $mark++; $t = $mark; continue }
        return $false
    }
    while ($p -lt $Pattern.Length -and [int]$Pattern[$p] -eq 0) { $p++ }
    return ($p -eq $Pattern.Length)
}

function Test-ScanOptionSpelling {
    # $true when the environment variable $Name is a spelling of any knob in $Key that a scan child could
    # read: by the option resolver's own rule as THIS host evaluates it (Get-RawPluginOption), or because
    # the knob's name fits the name's runtime-independent pattern (ConvertTo-ScanOptionPattern) -- the
    # wider of the two, so a child on the other runtime reads nothing this misses. The CLAUDE_PLUGIN_OPTION_
    # prefix is matched the way the resolver matches it (ordinal, case-insensitive); measured, no character
    # outside ASCII passes for one of its letters that way on either runtime.
    param([string]$Name, [string[]]$Key)
    $prefix = 'CLAUDE_PLUGIN_OPTION_'
    if ([string]::IsNullOrEmpty($Name) -or -not $Name.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    $rest = $Name.Substring($prefix.Length)
    $byHost = ($rest -replace '_', '').ToLowerInvariant()
    $pattern = ConvertTo-ScanOptionPattern -Text $rest
    foreach ($k in @($Key)) {
        $target = ([string]$k -replace '_', '').ToLowerInvariant()
        if ($byHost -eq $target) { return $true }
        if (Test-ScanOptionPatternMatch -Pattern $pattern -Target $target) { return $true }
    }
    return $false
}

function Get-ScanChildDeclaredOptions {
    # THE DECLARED SCAN CHILD CONFIGURATION (dispatch 000314, ER2; owner ruling ER2-R2). A scan's children
    # used to inherit the scan's environment, and the resolver reads any spelling that normalizes to a knob,
    # so an ambient value narrowed or redirected what a scan analysed and the same repository could scan
    # differently on two machines (enterprise-review finding ER-F02; dispatch 000302 measured it). These
    # eight knobs now reach every scan child only as declared here, each value under exactly the spelling
    # named; $null removes the knob and sets nothing, so the child resolves its own default:
    #   perFileCap 0            every finding, never an "and N more" elision
    #   severityThreshold Hint  every severity
    #   scopeToEdit false       the whole file -- a scan carries no edit range
    #   timeoutMs 18000         the client's wait, above the scan daemon's 15000 ms settle cap (Start-ScanDaemon)
    #   profile safe            the scan's own profile, which maps nothing: ruleset, moduleAwareness,
    #                           referenceSurfacing and editContextLines resolve only from their own variables
    #   ps_host                 the host the scan resolved and spawns every child with
    #   ruleInclude, ruleExclude  removed: a scan runs the whole rule set its settings select
    # Every other knob still reaches a scan child from the scan's environment -- settingsPath,
    # editContextLines, orgPolicy unless the scan declares one, and ruleset, moduleAwareness and
    # referenceSurfacing set directly (ruling ER2-R3: measured and reported, not changed; the census is in the
    # dispatch 000314 record). formatOnEdit and a declared orgPolicy keep their own routines above.
    param([Parameter(Mandatory = $true)][string]$HostExe)
    return [ordered]@{
        perFileCap        = '0'
        severityThreshold = 'Hint'
        scopeToEdit       = 'false'
        timeoutMs         = '18000'
        profile           = 'safe'
        ps_host           = $HostExe
        ruleInclude       = $null
        ruleExclude       = $null
    }
}

function Set-ScanChildDeclaredOptions {
    # Apply Get-ScanChildDeclaredOptions to ONE scan child's ProcessStartInfo (dispatch 000314, ER2):
    # every variable that spells one of its knobs (Test-ScanOptionSpelling) is removed from the child's
    # block, then each declared value is set under its one spelling. It edits that block only -- never this
    # process's environment -- so an interactive hook started from the same shell resolves exactly what it
    # did before (ruling ER2-R6). Invoke-ScanChildProcess applies it to every scan child (session-start, the
    # client per file, session-end) after the caller's -ExtraEnv, so no caller puts another value on a
    # declared knob.
    param(
        [Parameter(Mandatory = $true)][System.Diagnostics.ProcessStartInfo]$StartInfo,
        [Parameter(Mandatory = $true)][string]$HostExe
    )
    $declared = Get-ScanChildDeclaredOptions -HostExe $HostExe
    $keys = @($declared.Keys | ForEach-Object { [string]$_ })
    foreach ($name in @($StartInfo.EnvironmentVariables.Keys)) {
        $n = [string]$name
        if (Test-ScanOptionSpelling -Name $n -Key $keys) { $StartInfo.EnvironmentVariables.Remove($n) }
    }
    foreach ($k in $keys) {
        if ($null -ne $declared[$k]) { $StartInfo.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_' + $k] = [string]$declared[$k] }
    }
}

function Stop-ScanProcessTree {
    # Kill a timed-out scan child AND its descendants, on both Windows hosts. Process.Kill($true) --
    # the tree kill -- exists only on .NET Core 3.0+; under Windows PowerShell 5.1 the call throws a
    # MethodException, and the old `try { $p.Kill($true) } catch { }` swallowed it and killed NOTHING
    # (dispatch 000302 measured the child alive after the "kill": S7b). So: the tree kill where it
    # exists, else `taskkill /T /F` on Windows (the error preference relaxed, because 5.1 turns a
    # native command's stderr into a terminating error under Stop), and a plain Kill() last.
    param([Parameter(Mandatory = $true)][System.Diagnostics.Process]$Process)
    $treeKilled = $false
    try { $Process.Kill($true); $treeKilled = $true } catch { $treeKilled = $false }
    if (-not $treeKilled -and (Test-OnWindows)) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { & taskkill.exe /PID $Process.Id /T /F *> $null } catch { } finally { $ErrorActionPreference = $prevEap }
    }
    try { if (-not $Process.HasExited) { $Process.Kill() } } catch { }
}

function ConvertTo-ScanAsciiJson {
    # A scan child's stdin payload, made independent of the console code page (dispatch 000304, review
    # A2-F01). The child decodes stdin with the input code page of the console it is attached to
    # (Get-StdinText reads [Console]::In), and that console is the scanner's -- on a stock Windows
    # console the OEM code page (437 on en-US), not UTF-8. So a non-ASCII character in a payload path
    # arrived mangled: a receipt path under a non-ASCII data root (the default one is under the user
    # profile) named a directory that does not exist, and every file read receipt-missing. Here every
    # character above 0x7F is written as a JSON escape -- a backslash, 'u' and four hex digits; a
    # character outside the BMP becomes its two UTF-16 surrogates, as JSON specifies -- so the payload
    # is pure ASCII, which every console code page decodes alike, and ConvertFrom-Json turns each escape
    # back into the same character. JSON text only: outside its string literals JSON is ASCII already,
    # so only the spelling of string contents changes. One pass on both hosts (Windows PowerShell 5.1
    # has no ConvertTo-Json -EscapeHandling), so a child receives the same bytes from either parent.
    param([string]$Json)
    if ([string]::IsNullOrEmpty($Json)) { return $Json }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Json.ToCharArray()) {
        $code = [int]$ch
        if ($code -gt 0x7F) { [void]$sb.Append('\u').Append($code.ToString('x4')) } else { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

function Invoke-ScanChildProcess {
    # THE scan spawner (dispatch 000304, A2): every scan child -- session-start, the client per file,
    # session-end -- runs through here. It returns a TYPED record, never a bare string:
    #   ExitCode        the child's exit code; $null when a killed child never reported one
    #   StdOut, StdErr  everything each stream carried (each drained to EOF, or '' if a drain did not end)
    #   Killed          the cap expired and the tree was killed
    #   Exited          the process is gone (after the kill, if any) -- $false is a kill that failed
    #   ElapsedMs       wall-clock from start to exit (or to the kill)
    #   StdOutComplete, StdErrComplete  whether each drain reached EOF
    #   StdinError      why the payload could not be written ('' when it was)
    # BOTH streams are drained CONCURRENTLY: each ReadToEndAsync starts before stdin is written and
    # before any wait, so a child that fills one pipe can never be held to the cap by the other (the
    # old spawner redirected stderr and never read it: dispatch 000302's S3b held a finished child to
    # the cap). The process is disposed on every path. No verdict is taken from any of this: whether a
    # file was analyzed is the receipt's to say (Test-ScanReceipt); this record is the evidence about
    # how the child ended. The analysis host is ALWAYS a real PowerShell (pwsh preferred), so findings
    # are host-consistent regardless of who launched the scan.
    param(
        [Parameter(Mandatory = $true)][string]$HostExe,
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [string]$StdinJson = '',
        [int]$CapMs = 25000,
        [string]$DataRoot = '',
        [string[]]$ExtraArgs = @(),
        [hashtable]$ExtraEnv,
        # The scan's declared policy and explicit policy mode (dispatch 000305): see Set-ScanChildPolicy.
        [string]$OrgPolicyPath = '',
        [string]$PolicyMode = ''
    )
    # THE PAYLOAD IS ASCII (ConvertTo-ScanAsciiJson, below): the child decodes stdin with the code page
    # of the console it inherits, which is this process's -- often an OEM code page, not UTF-8 -- so
    # only an ASCII payload reaches it intact whatever that code page is (dispatch 000304, A2-F01).
    # NO CreateNoWindow either, for a different reason: a Windows PowerShell 5.1 parent's StandardInput
    # writer uses the console's input encoding, so on a UTF-8 console it writes a UTF-8 BOM ahead of
    # the payload (measured: EF BB BF first, although the payload itself goes to the raw stream). A
    # child sharing that console decodes it as UTF-8 and Get-StdinText strips the U+FEFF; a child given
    # a NEW console (437 on en-US) reads three characters nothing strips, and no payload parses.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $HostExe; $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    Add-ProcessArguments $psi (@(@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($ExtraArgs)) | Where-Object { $_ })
    if (-not [string]::IsNullOrWhiteSpace($DataRoot)) { $psi.EnvironmentVariables['CLAUDE_PLUGIN_DATA'] = $DataRoot }
    if ($ExtraEnv) { foreach ($k in $ExtraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$ExtraEnv[$k] } }
    # The scan's declared child configuration (dispatch 000314): after -ExtraEnv, so it has the last word.
    Set-ScanChildDeclaredOptions -StartInfo $psi -HostExe $HostExe
    Set-ScanChildFormatterOff -StartInfo $psi
    Set-ScanChildPolicy -StartInfo $psi -OrgPolicyPath $OrgPolicyPath -PolicyMode $PolicyMode
    # A Windows PowerShell 5.1 child gets a module path without PowerShell 7's directories (dispatch 000325, ruling
    # REL2-R2; Set-WindowsPowerShellChildModulePath, lib/lsp-common.ps1): a PowerShell 7 scan given -PsHost powershell
    # exited 4 at the base because its 5.1 children inherited them.
    [void](Set-WindowsPowerShellChildModulePath -StartInfo $psi -HostExe $HostExe)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $stdoutTask = $p.StandardOutput.ReadToEndAsync()
        $stderrTask = $p.StandardError.ReadToEndAsync()
        $stdinError = ''
        try {
            if (-not [string]::IsNullOrEmpty($StdinJson)) {
                # Every non-ASCII character escaped, so the child's console code page cannot change
                # what it parses; written to the raw stream, so this side adds no BOM of its own.
                $payload = ConvertTo-ScanAsciiJson -Json $StdinJson
                $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($payload)   # no BOM
                $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
                $p.StandardInput.BaseStream.Flush()
            }
        } catch { $stdinError = $_.Exception.Message }
        try { $p.StandardInput.Close() } catch { if ($stdinError -eq '') { $stdinError = $_.Exception.Message } }
        $killed = $false
        if (-not $p.WaitForExit($CapMs)) {
            $killed = $true
            Stop-ScanProcessTree -Process $p
            try { [void]$p.WaitForExit(5000) } catch { }
        }
        $elapsed = [int]$sw.ElapsedMilliseconds
        # Both drains end at EOF once the child (and anything holding its handles) is gone. Bounded,
        # so a grandchild that inherited a handle costs a wait, never a hang.
        $drainMs = [Math]::Max(1500, [Math]::Min($CapMs, 5000))
        try { [void]$stdoutTask.Wait($drainMs) } catch { }
        try { [void]$stderrTask.Wait($drainMs) } catch { }
        $outDone = ($stdoutTask.IsCompleted -and -not $stdoutTask.IsFaulted)
        $errDone = ($stderrTask.IsCompleted -and -not $stderrTask.IsFaulted)
        $exited = $false
        try { $exited = $p.HasExited } catch { $exited = $false }
        $exitCode = $null
        if ($exited) { try { $exitCode = [int]$p.ExitCode } catch { $exitCode = $null } }
        return [pscustomobject]@{
            ExitCode       = $exitCode
            StdOut         = $(if ($outDone) { [string]$stdoutTask.Result } else { '' })
            StdErr         = $(if ($errDone) { [string]$stderrTask.Result } else { '' })
            Killed         = $killed
            Exited         = $exited
            ElapsedMs      = $elapsed
            StdOutComplete = $outDone
            StdErrComplete = $errDone
            StdinError     = $stdinError
        }
    } finally {
        try { $p.Dispose() } catch { }
    }
}

function Invoke-ScanHook {
    # COMPATIBILITY WRAPPER over Invoke-ScanChildProcess, for callers that want only a hook's stdout:
    # Start-ScanDaemon / Stop-ScanDaemon below, and the frozen pre-000301 Invoke-ScanFileDiagnostics
    # in tests/fixtures/red-controls/, which must keep running verbatim. Same parameters and return as
    # before dispatch 000304 -- the stdout text, '' on a cap kill -- so every existing caller is
    # preserved; what changed underneath is that stderr is now drained, the kill reaches the tree on
    # Windows PowerShell 5.1 too, formatOnEdit is contained off in every child it starts, and (dispatch
    # 000314) every child it starts gets the scan's declared configuration.
    param(
        [string]$HostExe,
        [string]$ScriptPath,
        [string]$StdinJson,
        [int]$CapMs,
        [string]$DataRoot,
        [string[]]$ExtraArgs = @(),
        [hashtable]$ExtraEnv,
        # A [ref][bool] the caller may pass to learn whether the process was KILLED because it did
        # not exit within $CapMs (the client cap). Untyped so an omitted argument stays $null and
        # StrictMode-safe; when supplied it is set $true on the cap kill so the caller can treat a
        # killed analysis as NOT analyzed (dispatch 000132 leg 1 -- never-silent: a killed file is
        # not a clean file). The stdout return is unchanged ('' on a kill).
        $Killed = $null,
        # Passed through to Invoke-ScanChildProcess (dispatch 000305); '' = unchanged.
        [string]$OrgPolicyPath = '',
        [string]$PolicyMode = ''
    )
    $r = Invoke-ScanChildProcess -HostExe $HostExe -ScriptPath $ScriptPath -StdinJson $StdinJson -CapMs $CapMs `
        -DataRoot $DataRoot -ExtraArgs $ExtraArgs -ExtraEnv $ExtraEnv -OrgPolicyPath $OrgPolicyPath -PolicyMode $PolicyMode
    if ($r.Killed) {
        if ($null -ne $Killed) { $Killed.Value = $true }
        return ''
    }
    return [string]$r.StdOut
}

function Start-ScanDaemon {
    # Bring up ONE warm daemon for the whole scan via the REAL SessionStart hook, exactly as
    # the corpus does: perFileCap=0 (capture every finding, never an "and N more" elision) and
    # severityThreshold=Hint (keep all severities) so the scan's output is the tool's full,
    # faithful set, mapped honestly to SARIF afterward. Since dispatch 000314 those two values -- with
    # ps_host the scan's own host, profile safe, and no rule list -- arrive through the scan's declared
    # child configuration (Set-ScanChildDeclaredOptions, applied by Invoke-ScanChildProcess to every
    # child), never from the scan's environment. Returns the daemon details object (the
    # session file once it reports state 'ready'), or $null on timeout (the caller fails loud --
    # an unready daemon must never read as a clean scan).
    # MaxWaitMs (dispatch 000133, option B -- scan-specific settle cap): the SCAN's daemon gets a larger
    # settle cap than the in-agent daemon's 5000 default, because the largest scripts (lib/lsp-common.ps1,
    # ensure-pssa.ps1) need ~6-7 s of PSSA analysis on a loaded ubuntu runner and were reported INCOMPLETE
    # at 5000 (dispatch 000132). Only the scan raises it -- a batch job with no interactive waiter absorbs
    # the longer worst case for free; the in-agent daemon keeps 5000, so edit latency is untouched (the
    # forward is INTERNAL, not a userConfig knob). Passed as an explicit arg to the real SessionStart hook,
    # the same way -PreferredHost is (session-start.ps1 does NOT self-source it from CLAUDE_PLUGIN_OPTION_*).
    # 15000 ms is sized from measurement, NOT the worst measured value: across 4 ubuntu-24.04 diagnostic runs
    # the binding file lib/lsp-common.ps1 settled at 5643-8784 ms CLIENT round-trip (~1.5 s of that is
    # spawn/connect/read overhead, so ~7.3 s worst-case daemon SETTLE), a 1.56x run-to-run swing. 15000 is
    # ~2.05x that worst settle / 1.71x the worst round-trip -- above the observed variance envelope with a
    # further safety factor for an unobserved heavier-load tail. The client caps stay strictly above it and
    # were proven non-truncating at this cap (Invoke-ScanFileDiagnostics timeoutMs 18000 < lsp-scan.ps1
    # -TimeoutMs 25000; both > 15000). Full arithmetic: the 000133 outbox and CHANGELOG.
    # -OrgPolicyPath / -PolicyMode (dispatch 000305): the scan's declared policy and explicit mode,
    # carried to session-start -- and so to the daemon's RequiredRules merge -- by Set-ScanChildPolicy.
    param([string]$ScriptsDir, [string]$DataRoot, [string]$SessionId, [string]$HostExe, [int]$MaxWaitMs = 15000,
        [string]$OrgPolicyPath = '', [string]$PolicyMode = '')
    New-ContainedDirectory -Path $DataRoot
    Invoke-ScanHook -HostExe $HostExe -ScriptPath (Join-Path $ScriptsDir 'session-start.ps1') `
        -StdinJson (@{ session_id = $SessionId } | ConvertTo-Json -Compress) `
        -ExtraArgs @('-PreferredHost', $HostExe, '-MaxWaitMs', [string]$MaxWaitMs) -CapMs 180000 -DataRoot $DataRoot `
        -OrgPolicyPath $OrgPolicyPath -PolicyMode $PolicyMode | Out-Null
    $sf = Join-Path $DataRoot ('session/' + $SessionId + '.json')
    for ($i = 0; $i -lt 200; $i++) {
        if (Test-Path -LiteralPath $sf) {
            $o = $null
            try { $o = Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json } catch { $o = $null }
            if ($null -ne $o -and [string](Get-Prop $o 'state') -eq 'ready') { return $o }
        }
        Start-Sleep -Milliseconds 500
    }
    return $null
}

function Stop-ScanDaemon {
    # Tear the scan daemon down via the REAL SessionEnd hook, then best-effort kill the recorded
    # daemon + PSES pids (mirrors the corpus teardown). Fail-safe: never throws.
    param([string]$ScriptsDir, [string]$DataRoot, [string]$SessionId, [string]$HostExe, $DaemonInfo)
    try {
        Invoke-ScanHook -HostExe $HostExe -ScriptPath (Join-Path $ScriptsDir 'session-end.ps1') `
            -StdinJson (@{ session_id = $SessionId } | ConvertTo-Json -Compress) `
            -ExtraArgs @() -CapMs 15000 -DataRoot $DataRoot | Out-Null
    } catch { }
    if ($null -ne $DaemonInfo) {
        foreach ($pidVal in @((Get-Prop $DaemonInfo 'pid'), (Get-Prop $DaemonInfo 'psesPid'))) {
            if ($pidVal) { try { Stop-Process -Id ([int]$pidVal) -Force -ErrorAction SilentlyContinue } catch { } }
        }
    }
}

function Invoke-ScanFileDiagnostics {
    # Derive the REAL tool's findings for ONE file by running the REAL lsp-client.ps1 hook over
    # it (the same engine the in-agent edit path uses), with the dogfood capture log redirected
    # to a hermetic throwaway file and whole-file scoping (scopeToEdit=false -- a scan has no
    # edit range). Reads back the structured records the tool teed and returns:
    #   @{ File; Findings = @({ file; ruleId; source; severity; line; col; message }); Analyzed; ElapsedMs;
    #      Completeness; Status; Pass; Reasons; Certification; Child }
    # ElapsedMs (dispatch 000132 leg 2) is the wall-clock the per-file hook round-trip took -- for a
    # timed-out or cap-killed file this is ~the budget it hit, the "how long did it run" a bare count
    # lacked, so an INCOMPLETE can name the file AND how long it ran before the budget cut it.
    # The file is analyzed IN PLACE so SARIF carries its real path and the repo's own
    # PSScriptAnalyzerSettings.psd1 is honored, exactly as the in-agent hook honors it (000018).
    #
    # ANALYZED COMES FROM A VALIDATED RECEIPT, NOTHING ELSE (dispatch 000304, A2). The scan used to
    # start from Analyzed=$true and flip it only on a cap kill or a 'NOT checked' banner, so seven
    # ways a child can end without analyzing anything read as a clean file (dispatch 000302). Now the
    # child is asked -- in its hook payload, under a fresh request id -- to write a completion receipt,
    # and the file is analyzed only when Test-ScanReceipt finds it COMPLETE: the right request, the
    # right file, the bytes the daemon consumed equal to the bytes on disk before and after the child,
    # the settled PSScriptAnalyzer pass, and the receipt's finding count and digest equal to the
    # records read back here. A missing, truncated, malformed, mismatched or merely partial receipt is
    # NOT analyzed, with machine reasons (Reasons) the caller names in its INCOMPLETE report. Neither
    # the hook's stdout banner nor the capture telemetry decides the verdict; they are evidence only.
    #
    # `message` on the returned finding is ALWAYS the real diagnostic text, regardless of the
    # caller's ambient POWERSHELL_LSP_CAPTURE_MODE (dispatch 000301 N6): see the CAPTURE_MODE=full
    # line inside, which forces it on the throwaway transport this function owns end to end. This
    # is the ONLY thing scripts/lsp-scan.ps1's SARIF `message.text` renders, so a caller must never
    # see it degrade to a bare rule id just because nobody set a telemetry-log env var. (A degraded
    # transport could not pass anyway now: the receipt's digest covers each message.)
    #
    # -OrgPolicyPath / -PolicyMode (dispatch 000305, B1) carry the scan's declared policy and explicit
    # mode into the client (Set-ScanChildPolicy), and the result's Receipt is the parsed receipt the
    # verdict was taken from -- the policy application evidence a managed scan certifies on.
    param(
        [string]$ScriptsDir,
        [string]$DataRoot,
        [string]$SessionId,
        [string]$HostExe,
        [string]$FilePath,
        [string]$Cwd = '',
        [int]$CapMs = 25000,
        [string]$CaptureDir = '',
        [string]$OrgPolicyPath = '',
        [string]$PolicyMode = ''
    )
    if ($null -eq (Get-Command -Name 'Test-ScanReceipt' -CommandType Function -ErrorAction SilentlyContinue)) {
        # Never guess a verdict without the validator: dot-source scripts/lib/lsp-scan-receipt.ps1.
        throw 'Invoke-ScanFileDiagnostics: scripts/lib/lsp-scan-receipt.ps1 is not loaded (dot-source it after lsp-scan-common.ps1)'
    }
    $full = $FilePath
    try { $full = [System.IO.Path]::GetFullPath($FilePath) } catch { $full = $FilePath }
    if ([string]::IsNullOrWhiteSpace($Cwd)) { $Cwd = [System.IO.Path]::GetDirectoryName($full) }
    if ([string]::IsNullOrWhiteSpace($CaptureDir)) { $CaptureDir = Join-Path $DataRoot 'scan-capture' }
    if (-not (Test-Path -LiteralPath $CaptureDir)) { New-ContainedDirectory -Path $CaptureDir }
    $log = Join-Path $CaptureDir ('scan-' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.jsonl')

    # The completion receipt this request asks for (dispatch 000304): a fresh request id and a fresh
    # path in an owner-only directory, carried in the hook payload. The path must not pre-exist (the
    # producer never overwrites), so a stale file can never be mistaken for this request's receipt.
    $receiptDir = Join-Path $DataRoot 'scan-receipts'
    if (-not (Test-Path -LiteralPath $receiptDir)) { New-ContainedDirectory -Path $receiptDir }
    $requestId = New-ScanRequestId
    $receiptPath = Join-Path $receiptDir ($requestId + '.json')
    if (Test-Path -LiteralPath $receiptPath) { Remove-Item -LiteralPath $receiptPath -Force -ErrorAction SilentlyContinue }

    $stdin = ([ordered]@{
            session_id          = $SessionId
            tool_input          = @{ file_path = $full }
            cwd                 = $Cwd
            powershell_lsp_scan = (New-ScanRequestField -RequestId $requestId -ReceiptPath $receiptPath)
        } | ConvertTo-Json -Compress -Depth 4)
    # scopeToEdit=false => whole-file (a scan carries no edit patch); timeoutMs=18000 so a first
    # cold analysis on a slow leg still settles inside the client cap. Both now arrive through the scan's
    # declared child configuration (Set-ScanChildDeclaredOptions, dispatch 000314), which removes every
    # other spelling of them first. NOTE (dispatch 000132): this
    # client-side cap is NOT the binding per-file budget -- the daemon's own settle cap (MaxWaitMs,
    # pses-daemon.ps1, default 5000) is; see the 000132 outbox and the 000133 charter. The dogfood log
    # is the SAME structured-finding channel the corpus reads, pointed at a throwaway file (never the repo log).
    #
    # CAPTURE_MODE=full is FORCED here, unconditionally, regardless of the CALLER's ambient value
    # (dispatch 000301 N6 -- a genuine product-surface defect, not a preference). $log above is a
    # TRANSPORT, not the control surface POWERSHELL_LSP_CAPTURE_MODE governs: it is a brand-new
    # per-scan temp file under DataRoot/scan-capture/, read back three lines down, then deleted --
    # never the administrator's real, persistent dogfood/diagnostics.jsonl. Before this line, this
    # function inherited whatever CAPTURE_MODE the CALLING process happened to have, which is unset
    # on essentially every real invocation of scripts/lsp-scan.ps1 (nobody runs a CI scanner with an
    # env var tuned for a fleet telemetry log they've never heard of) -- so R25's metadata default
    # silently dropped `message` from this throwaway file too, and every SARIF result's message.text
    # fell back to New-SarifResult's bare-rule-id fallback (scan-correct, but not the diagnostic
    # text). Forcing `full` here fixes that WITHOUT touching Get-DiagnosticCaptureModeInfo's shipped
    # default or the real dogfood log's fleet-visible behavior: this is a NEW key on a per-CHILD-
    # PROCESS env block (ProcessStartInfo.EnvironmentVariables), so it overrides nothing in the
    # CALLING process's own environment and cannot leak into it, and it changes the CONTENT of a
    # file that already existed and was already deleted immediately -- never where source text is
    # written, only what this one ephemeral round-trip carries before it is discarded.
    $extraEnv = @{
        POWERSHELL_LSP_DOGFOOD_LOG  = $log
        POWERSHELL_LSP_CAPTURE_MODE = 'full'
    }
    # The bytes on disk BEFORE and AFTER the child: the receipt's daemon-consumed SHA-256 must equal
    # both, so a file that changed or vanished while it was being scanned can never be certified.
    $pre = Read-ScanSourceSnapshot -Path $full -NoText
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $child = Invoke-ScanChildProcess -HostExe $HostExe -ScriptPath (Join-Path $ScriptsDir 'lsp-client.ps1') `
        -StdinJson $stdin -CapMs $CapMs -DataRoot $DataRoot -ExtraEnv $extraEnv -OrgPolicyPath $OrgPolicyPath -PolicyMode $PolicyMode
    $sw.Stop()
    $elapsedMs = [int]$sw.Elapsed.TotalMilliseconds
    $post = Read-ScanSourceSnapshot -Path $full -NoText

    $findings = New-Object System.Collections.ArrayList
    if (Test-Path -LiteralPath $log) {
        # Read the log as UTF-8 on BOTH hosts (dispatch 000304, review A2-F03). The client writes it as
        # BOM-less UTF-8 (Add-DiagnosticCaptureEntries), and a bare Get-Content on Windows PowerShell 5.1
        # decodes a BOM-less file with the ANSI code page. PSScriptAnalyzer quotes identifiers into its
        # messages, so a non-ASCII one came back garbled -- in the SARIF and text output, and against the
        # receipt's digest, which covers every message: a fully analyzed file read diagnostics-mismatch.
        foreach ($entry in @(Get-Content -LiteralPath $log -Encoding UTF8)) {
            if ([string]::IsNullOrWhiteSpace($entry)) { continue }
            $o = $null
            try { $o = $entry | ConvertFrom-Json } catch { $o = $null }
            if ($null -eq $o) { continue }
            [void]$findings.Add([pscustomobject]@{
                file     = $full
                ruleId   = [string](Get-Prop $o 'ruleId')
                source   = [string](Get-Prop $o 'source')
                severity = [string](Get-Prop $o 'severity')
                line     = [int](Get-Prop $o 'line')
                col      = [int](Get-Prop $o 'col')
                message  = [string](Get-Prop $o 'message')
            })
        }
        try { Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue } catch { }
    }
    $findingList = @(@($findings) | Where-Object { $null -ne $_ })
    # Never-silent: a file is "analyzed" only with POSITIVE evidence the analysis reached a verdict --
    # a receipt Test-ScanReceipt validates as COMPLETE (dispatch 000304). A cap kill (dispatch 000132
    # leg 1), a degraded or unsettled pass, a refusal, a crash, a vanished or changed source, and a
    # child that simply said nothing all land here as NOT analyzed, each with its reason codes, so the
    # caller names the file and the scan exits 4 -- never reporting any of them as a clean file.
    $verdict = Test-ScanReceipt -Path $receiptPath -RequestId $requestId -FilePath $full `
        -PreSnapshot $pre -PostSnapshot $post -Child $child -Records $findingList
    try { if (Test-Path -LiteralPath $receiptPath) { Remove-Item -LiteralPath $receiptPath -Force -ErrorAction SilentlyContinue } } catch { }
    return [pscustomobject]@{
        File          = $full
        Findings      = $findingList
        Analyzed      = ([string]$verdict.Completeness -eq 'complete')
        ElapsedMs     = $elapsedMs
        Completeness  = [string]$verdict.Completeness
        Status        = [string]$verdict.Status
        Pass          = [string]$verdict.Pass
        Reasons       = @($verdict.Reasons)
        Certification = $verdict.Certification
        Receipt       = $verdict.Receipt
        Child         = [pscustomobject]@{
            ExitCode   = $child.ExitCode
            Killed     = [bool]$child.Killed
            Exited     = [bool]$child.Exited
            StdErr     = [string]$child.StdErr
            StdinError = [string]$child.StdinError
        }
    }
}

# --- prohibitedSuppressions, repo/CI path (P1-5 remainder, R23=D member A, dispatch 000294) ---
# True re-surfacing: Invoke-ScriptAnalyzer -IncludeSuppressed, restricted to the org-prohibited
# rule set, re-surfaces a SuppressMessageAttribute-hidden finding UNDER ITS OWN rule identity --
# "true enforcement", per R23's own option-A text, at a cost this codebase's cost table
# (000292-PHASE-RECORDS.md) explicitly declined to pay on the per-edit daemon path but accepts
# here, where a scan runs once per CI invocation rather than once per keystroke. This is a
# SEPARATE, ONE-SHOT PSScriptAnalyzer pass in THIS process (lsp-scan.ps1 is itself already a
# one-shot CI process with no warm state to preserve, unlike the rest of this file's
# daemon-routed per-file loop) -- never routed through PSES, which 000292 measured never
# requests suppressed records at all and so structurally cannot carry this member.

function Resolve-ScanPssaModulePath {
    # The vendored PSScriptAnalyzer.psd1 under CLAUDE_PLUGIN_DATA/modules -- the SAME
    # bootstrap-only acquisition path this file's own header comment names (ensure-pssa.ps1,
    # dispatch 000046 L2). Returns '' when not found rather than throwing, so a missing vendor
    # copy degrades this ONE member (logged by the caller) without failing the whole scan.
    $vendor = Get-PssaModuleDir
    if (-not (Test-Path -LiteralPath $vendor)) { return '' }
    $m = Get-ChildItem -LiteralPath $vendor -Recurse -Filter 'PSScriptAnalyzer.psd1' -File -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } | Select-Object -First 1
    if ($null -eq $m) { return '' }
    return $m.FullName
}

function ConvertTo-ScanLiteralPathPattern {
    # A path written so that PowerShell's wildcard expansion reads it as itself (dispatch 000324, B1i; owner ruling
    # REL1-R3, independent review finding R1): each backtick, [, ], * and ? gets a backtick before it, the backtick
    # itself included. For a cmdlet whose path parameter expands wildcards and that has no -LiteralPath. Pure; never
    # throws. [WildcardPattern]::Escape writes the same on PowerShell 7, but on Windows PowerShell 5.1 it leaves a
    # backtick as it is, so p`[1].ps1 was still read as a pattern there and its suppression was not re-surfaced
    # (measured through the real daemon).
    param([string]$Path = '')
    return [regex]::Replace([string]$Path, '[`\[\]\*\?]', { param($m) '`' + $m.Value })
}

function Invoke-ProhibitedSuppressionScan {
    # Run the restricted -IncludeSuppressed pass over $Files and return findings in the SAME
    # flat shape every other lsp-scan finding uses (file/ruleId/source/severity/line/col/message
    # -- New-SarifReport's own documented expectation), so the caller can simply append this
    # function's return value onto $allFindings with no special-casing downstream. Returns @()
    # immediately when $ProhibitedRules is empty (the knob-off default) or the vendored module
    # cannot be resolved -- BOTH degrades are fail-open (a scan that cannot run this ONE member
    # still reports every other finding) and BOTH are logged by the caller via $WarningOut, never
    # silently.
    #
    # ruleId is the REAL suppressed rule's own name (e.g. PSAvoidUsingPlainTextForPassword), not
    # a wrapper id -- this is what makes it "true enforcement" rather than a restatement of the
    # edit-path's Find-ProhibitedSuppression (which deliberately reports the SUPPRESSION under
    # its OWN id, 'ProhibitedSuppression', because the daemon cannot afford a real second pass).
    # The two members of R23=D are intentionally NOT the same shape; this is the costlier,
    # CI-affordable half named "A" in the ruling text, not a second copy of "B".
    #
    # Adversarial control: drop the SuppressedRecord type-name filter and an ORDINARY
    # (non-suppressed) finding of the same restricted rule would double-report; drop
    # -IncludeRule and the pass re-scans every installed PSSA rule per file instead of the
    # restricted set the ruling text specifically bounds cost to; use the type's own Severity
    # enum without Resolve-SeverityName and an unrecognized or future PSSA severity name would
    # surface as an unranked value instead of being rejected the way every other org-policy
    # degrade in this codebase rejects an unrecognized severity name.
    param(
        [string[]]$Files,
        [string[]]$ProhibitedRules,
        [ref]$WarningOut
    )
    $prohibited = @($ProhibitedRules | Where-Object { $_ })
    if ($prohibited.Count -eq 0) { return @() }

    $modPath = Resolve-ScanPssaModulePath
    if ([string]::IsNullOrWhiteSpace($modPath)) {
        if ($null -ne $WarningOut) { $WarningOut.Value = 'prohibitedSuppressions (repo/CI path): vendored PSScriptAnalyzer not found; this member was NOT run' }
        return @()
    }
    try {
        Import-Module -Name $modPath -Force -ErrorAction Stop
    } catch {
        if ($null -ne $WarningOut) { $WarningOut.Value = 'prohibitedSuppressions (repo/CI path): PSScriptAnalyzer import failed (' + $_.Exception.Message + '); this member was NOT run' }
        return @()
    }

    $findings = New-Object System.Collections.ArrayList
    foreach ($file in @($Files)) {
        $records = $null
        try {
            # THE PATH IS PASSED ESCAPED, SO IT NAMES EXACTLY THIS FILE (dispatch 000324, B1i; owner ruling REL1-R3).
            # Invoke-ScriptAnalyzer has no -LiteralPath (PSScriptAnalyzer 1.25.0, both hosts) and its -Path expands
            # wildcards: thing[1].ps1 analyzed thing1.ps1 when one existed and nothing when none did (measured, both
            # hosts), and on Windows PowerShell 5.1 a managed scan certified having re-surfaced nothing for the file it
            # named. Escaped by ConvertTo-ScanLiteralPathPattern, the same path analyzes exactly the named file on both.
            $records = @(Invoke-ScriptAnalyzer -Path (ConvertTo-ScanLiteralPathPattern -Path ([string]$file)) -IncludeRule $prohibited -IncludeSuppressed -ErrorAction Stop)
        } catch {
            if ($null -ne $WarningOut) { $WarningOut.Value = 'prohibitedSuppressions (repo/CI path): analysis error on ' + $file + ' (' + $_.Exception.Message + ')' }
            continue
        }
        foreach ($r in $records) {
            $tn = ''
            try { $tn = $r.GetType().Name } catch { $tn = '' }
            if ($tn -ne 'SuppressedRecord') { continue }   # an ordinary finding of a restricted rule: not a suppression
            $ruleName = ''
            try { $ruleName = [string]$r.RuleName } catch { $ruleName = '' }
            if ([string]::IsNullOrWhiteSpace($ruleName)) { continue }
            $sevRaw = ''
            try { $sevRaw = [string]$r.Severity } catch { $sevRaw = '' }
            $sev = Resolve-SeverityName $sevRaw
            if ($sev -eq '') { $sev = 'Warning' }   # PSSA's own Severity is never 'Hint' (no such PSSA level); default stays conservative
            $line = 1; $col = 1
            try { $line = [int]$r.Extent.StartLineNumber } catch { $line = 1 }
            try { $col = [int]$r.Extent.StartColumnNumber } catch { $col = 1 }
            $msg = ''
            try { $msg = [string]$r.Message } catch { $msg = '' }
            [void]$findings.Add([pscustomobject]@{
                    file     = $file
                    ruleId   = $ruleName
                    source   = 'PSScriptAnalyzer'
                    severity = $sev
                    line     = $line
                    col      = $col
                    message  = $msg + ' (SUPPRESSED in source; org policy prohibits suppressing ' + $ruleName + ' -- enforced by the repository/CI scan)'
                })
        }
    }
    return @($findings)
}
