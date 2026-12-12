<!-- GENERATED FILE -- DO NOT EDIT.

     Produced by scripts/gen-changelog-recent.ps1 from CHANGELOG.md, which is the release
     artifact and the only file to edit. This companion is a strict PREFIX of that file:
     the header, the versioning policy, [Unreleased], and every entry down to and including
     the ## [1.33.0] - 2026-08-22 band -- the third-most-recent MINOR line, derived at
     generation time rather than pinned. Nothing is rephrased and nothing is dropped from
     the middle; the file stops.

     It exists so the project-knowledge bundle can carry a recent changelog without carrying
     the whole one, and so CHANGELOG.md itself never has to be truncated to fit a budget
     (dispatch 000283, ruling R6). Regenerate with:

         pwsh -File scripts/gen-changelog-recent.ps1

     Verify it is current with -Check, which exits 1 when this file is stale.
-->

# Changelog

All notable changes to the `powershell-lsp` plugin are documented here.
This project adheres to [Semantic Versioning](https://semver.org/).

## Versioning

Releases follow [Semantic Versioning](https://semver.org/):

- **PATCH** (`1.1.x`) -- bug fixes and internal hardening with no user-visible
  contract change (a portability fix, a log-sweep tweak, a docs correction).
- **MINOR** (`1.x.0`) -- a new backward-compatible capability: a new `userConfig`
  knob, an added diagnostics feature, a newly CI-verified platform.
- **MAJOR** (`x.0.0`) -- a breaking contract change: removing or renaming a knob,
  rewiring the hook/registration contract, or anything that forces users to adjust
  their config or workflow.

### Pinned dependency bumps

Two external components are version-pinned. Bump either by editing a single
variable and starting a fresh session (the ensure-step re-vendors at the new pin,
keyed by a per-version marker):

| Component        | Pin variable   | File                      |
|------------------|----------------|---------------------------|
| PSES             | `$PsesTag`     | `scripts/ensure-pses.ps1` |
| PSScriptAnalyzer | `$PssaVersion` | `scripts/ensure-pssa.ps1` |

A pin bump that changes observable diagnostics behavior ships as a MINOR; a pure
security/patch re-pin with no behavior change ships as a PATCH.

## [Unreleased]
PATCH: **The known timing-sensitive tests, all but the honor tests of dispatch 000018 (ruling FU4-RC4), no longer
depend on how fast the host is, and four of the suite's own spawners no longer leave a child running on Windows
PowerShell 5.1** (test-only; dispatch 000327, leg REL4; owner
ruling FU6-R2, option (b); rulings REL4-R1 and REL4-R2). Tests and their fixtures only: nothing under `scripts/`
changes, no assertion, expected value, timeout or bound is loosened, and nothing is skipped, retried or tagged out of
a run. The Benchmark's warm-path tests now run on the daemon the last cold-start iteration has just timed to ready and
keep no wait of their own; they used to start a daemon of their own and ask 80 times, 100 ms apart, whether it was
ready, so with PSES's start delayed 9 s -- the cold-start median still inside its 20 s bound, which is unchanged --
three of them failed. The broken-pipe guard's stub writes its pid file whole, to a temporary name and then renamed,
and the test holds until that file holds a non-zero pid: a read between the file's creation and its content got 0 in 2
of 16 ubuntu-pwsh jobs. The three cold installers run under the orchestrated pair's driver, so the one that takes the
install lock is held until the other two have found it held, and the test asserts that overlap; one that started only
after another had finished used to fail it. The driver counts as a wait only a second question from `Enter-InstallLock`
itself: on Linux and macOS the installer that creates the lock file asks about it once more before its `chmod`, and
counted, that holder of the lock failed the test on every non-Windows host (amendment REL4-RC1). FU7's race control
guarded option W only by chance; a second control now holds the acquisition deadline's stop until the gallery
fallback's wrapper starts its pipeline, so with W's handover removed every run loses the stop and with W none does.
Four of the suite's spawners -- `Invoke-HiHook`,
`Invoke-PluginHook`, `Invoke-CaptureU` and `Invoke-CaptureC`, the four the leg's charter names -- stopped a child they
gave up on with `Process.Kill($true)`, which Windows PowerShell 5.1 does not have, behind a `catch` that hid the
failure, so each run of the hook-instrumentation tests left three children running there; they now stop the child's
tree on either host, fail the case if it survives, and the hook-instrumentation tests check after each case that none
does. Six more spawners, and one test that starts its child itself, still give up that way; `docs/DEV_NOTES.md`
names them for a follow-up. Review finding F10
of dispatch 000319 gets its test: with no settings file, a document a query opened before the first diagnostics
request is cached as before. Ruling FU4-RC5's question is answered without a change: the FU4 tests' elapsed-time
helper no longer fails on Linux or macOS. Each new or changed test fails with its trigger or its defect put back and
passes now; `docs/DEV_NOTES.md` gives one line per item. No knob, status token, CLI flag or exit code is added.

MINOR: **The doctor holds PowerShell 7 to the 7.4.6 floor and reads an answer to initialize without an initialize
result as UNKNOWN; it stops a probe driver it gave up on under Windows PowerShell 5.1 too; the SessionStart reap
survives a session record it cannot read; SessionEnd keeps the record of a daemon it could not stop; the plugin reads
its own UTF-8 logs as UTF-8 on Windows PowerShell 5.1; a managed scan refuses a scan root whose two settings walks
disagree in either direction** (dispatch 000326, leg REL3; owner rulings REL3-R1 to REL3-R4). Classified MINOR, as
every earlier entry that added a managed-scan refusal: a managed scan that certified now exits `4`, and the doctor now
fails a host it passed; no knob, status token, CLI flag, doctor check number, exit code or reason code is added.
**Doctor check 1** (`Test-DoctorPwsh`) passed any PowerShell 7, while README states 7.4.6 or later: the pinned
PSScriptAnalyzer 1.25.0 refuses to load below it, so its installer fails in every session there. A PowerShell 7 below
7.4.6 now reads FAIL -- the check's existing failing status -- naming the floor, with `winget upgrade
Microsoft.PowerShell` as its fix (REL3-R2); 7.4.6 and later pass as before, and a pwsh below 7, a missing pwsh and an
undeterminable version keep their status and detail (the last one's fix now names 7.4.6); its fixes point to README's
Prerequisites section, not a Requirements section README does not have. **Check 7**
(`-ProbeNativeServe`): `scripts/probe-native-serve.ps1` counted any id-1 response that was not an
error as a received initialize, so one with neither a result nor an error, a null result, or a result without
capabilities read PASS "still GATED" (dispatch 000317's review, R2). A response is now received only when its result is
an object carrying a capabilities object; any other answer takes check 7's existing UNKNOWN row ("did not return an
initialize result"), its detail naming what came. A result whose capabilities object is empty is still received, and the
driver no longer throws reading it (it recorded the exception as its error and skipped its graceful teardown).
**Process stops.** `Get-DoctorNativeServeObservation` stopped a probe driver past its wait with `Process.Kill($true)`,
which does not exist on .NET Framework: under Windows PowerShell 5.1 the call threw, was swallowed, and the driver and
what it had started kept running. `Stop-DoctorProcessTree` now stops the tree on either host with the fallback the
test harness's `Stop-SvProcessTree` carries -- `Kill($true)` where the runtime has it, else `taskkill /T /F`, then
`Kill()` -- and judges the stop by what still runs: on Windows it lists the tree first (Win32_Process, each process
keyed by pid and creation time, within 30 s) and names in check 7's detail each process of it still running 2 s after
the stop, with the stop's own error, or says the stop was not confirmed when the tree could not be listed again; when
it could not be listed at all, only the root is judged, and the stop of the rest of the tree reads as not confirmed,
with any `taskkill` error kept; elsewhere an exception from `Kill($true)` is named. A failed stop is no longer
swallowed, and a `taskkill` error for a process of a listed tree that ended by itself is not one. Of the
`Kill($true)` calls under `scripts/`, that was the one a .NET Framework host reaches without a fallback (the census is
in the dispatch record). **The SessionStart reap** (`Invoke-Reap`) held its whole loop in one try, so the first session
record whose pid or psesPid could not be read as a process id ended it, and every record after it -- other sessions'
stale daemons included -- went unreaped (dispatch 000318's review, R6). Each record now has its own try: such a record
is logged (`reap: skipped session record <file>: ...`) and left in place, and the reap goes on. **SessionEnd** (REL3-R1):
when the verified-pid fallback's kill of a verified daemon fails, the session record is now kept even if the recorded
PSES child was stopped -- the daemon is still running and the record is what names it, so the reap at a later
SessionStart retries it -- and `session-end.log` says so ("fallback stopped the recorded PSES child but not the daemon
(the kill of daemon pid <pid> failed); ..."). What is killed, and when, is unchanged. **UTF-8 logs.**
`Read-DogfoodLog`, `Read-DogfoodAnnotations` and `Test-DogfoodLogNonEmpty` (`scripts/lib/dogfood-reader.psm1`), the
`Read-StatsLines` of `scripts/export-otel.ps1` and of `scripts/show-stats.ps1`, and `Read-LifecycleLog`
(`scripts/lib/lifecycle-provenance.ps1`) read the plugin's BOM-less UTF-8 logs with a bare `Get-Content`, which Windows
PowerShell 5.1 decodes with the ANSI code page, so a non-ASCII message, snippet, path or rule name came back garbled
there (dispatch 000304's census). They read UTF-8 on both hosts now; every other read under `scripts/` reads a file
written as ASCII, a shipped file, a file the plugin does not write, or reads UTF-8 already (the census is in the
dispatch record). **An aliased scan root,
both directions** (REL3-R4): a link whose walk from the path as given finds a settings file or a repository root that
the walk from its final path does not -- inside a repository, next to a settings file that does not govern where the
link leads, or onto a folder outside any repository -- certified with that settings file's rules (dispatch 000325's
review, R1; measured on both hosts). A managed scan now refuses it with the existing reason code
`policy-scan-root-aliased`, every scan warns, naming what each walk found, and an unmanaged scan proceeds as before;
the code's description reads either direction; with only the direction dispatch 000325 refused, the warning's words are
unchanged. Tests, each named `REL3-<item>`: `tests/PowerShellLsp.NativeServeProbe.Tests.ps1` (A, B),
`tests/PowerShellLsp.SessionStartReap.Tests.ps1` (C, new), `tests/PowerShellLsp.SessionEndAck.Tests.ps1` (D, which runs
the unchanged hook through a wrapper whose function `Stop-Process` fails for the daemon's pid only),
`tests/PowerShellLsp.Utf8Readers.Tests.ps1` (E, new), `tests/PowerShellLsp.Unit.Tests.ps1` (F; three tests that passed
7.4.2 now use 7.4.6) and `tests/PowerShellLsp.ScanDaemonRobustness.Tests.ps1` (G). Docs:
[repository scanning](docs/repository-scanning.md#a-scan-root-reached-through-a-link-and-a-settings-path-read-as-a-wildcard-owner-rulings-rel2-r4-and-rel2-r5)
and [the preflight doctor](docs/preflight-doctor.md).

MINOR: **A Windows PowerShell 5.1 analysis works when PowerShell 7 starts it; a scan root reached through a link that
hides the repository's settings from the settings walk, and a settings path PSScriptAnalyzer would read as a wildcard,
no longer certify on the wrong settings; a scan child never
receives formatOnEdit or orgPolicy under a spelling only its own PowerShell reads; a respawn whose initialize times out
no longer ends the daemon; lsp-query takes an absolute path** (dispatch 000325, leg REL2; owner rulings REL2-R1 to
REL2-R6). **`ps_host` powershell, and a scan's `-PsHost powershell`, under PowerShell 7.** Every hook runs under pwsh,
and PowerShell 7 puts its own module directories at the front of `PSModulePath`; a Windows PowerShell 5.1 process it
started through `ProcessStartInfo` or `Start-Process` inherited them, resolved its core modules to PowerShell 7's copies
and could not load them (`Import-PowerShellDataFile` "not recognized"; only the call operator gives such a child its own
directories, measured). So a session whose `ps_host` was `powershell` came up `unavailable` -- PSES never answered
initialize -- and a PowerShell 7 scan given `-PsHost powershell` exited `4` ("the analyzer daemon did not become
ready"). Every place the plugin starts Windows PowerShell 5.1 another way -- each scan child, the detached daemon, the
daemon's PSES and the native-serve shim's PSES -- now hands it the module path without PowerShell 7's CurrentUser,
AllUsers and `$PSHOME` module directories, and nothing else about its environment changes (REL2-R2): that session comes
up ready and analyzes, and that scan's findings equal a Windows PowerShell 5.1 scan's of the same tree (measured on
Windows). **An aliased scan root.** The settings walk climbs the scan root as given, so a root reached through a
junction, a symbolic link, a substituted drive or a mapped network drive into a repository's `src\` found neither the
repository root nor its settings file, and a managed scan certified on PSES's defaults (measured at the base on both
hosts for a junction, a subst drive, a mapped drive and a file reached through a junction). The scan now reads the root's
final path; when the walk from there finds a repository root or a settings file the walk from the given path does not,
or the final path cannot be read, every scan names both paths on stderr, a managed scan is NOT CERTIFIED with the new
reason code `policy-scan-root-aliased`, and an unmanaged scan proceeds as before (REL2-R4); when both walks agree --
a plain root, a link inside the repository onto its own `src`, a drive mapped onto the repository root -- nothing
changes. The reverse -- the walk from the given path finds a settings file or a repository root that the walk from the
final path does not -- is not refused by this leg: REL2-R4 does not cover it (the leg's independent review, finding R1,
left for the owner to rule on). [Since dispatch 000326 (ruling REL3-R4, above) the reverse is refused too.]
**A settings path read as a wildcard.** PSScriptAnalyzer opens the settings path it is handed as a wildcard
pattern, so in a repository directory named `p[1]` beside a sibling `p1` holding its own settings file, `p1`'s settings
governed PSES's analysis and the formatter, and a managed scan certified (measured on both hosts: `Invoke-ScriptAnalyzer
-Settings` and `Invoke-Formatter -Settings` alike; a backtick alone, and a bracket with no matching sibling, are read as
written). A settings path holding `*`, `?`, `[` or `]` is now handed to PSES and to `Invoke-Formatter` as a copy of the
same bytes under the data root (`orgpolicy-settings/literal-settings-<hash>.psd1`, swept like the merged settings
files), so the file that governs is exactly the one resolved; where no copy can be made, a managed scan is NOT CERTIFIED
with the new reason code `policy-settings-path-wildcard`, every scan warns, and the formatter is not run at all (its
answer is the fail-safe error, so format-on-edit neither suggests nor writes) (REL2-R5). The session record and each
scan receipt name the copy PSES reads -- the same bytes, so the same SHA-256 -- and the format answer still names the
resolved file. Because PSES then reads the copy, an edit to such a settings file reaches the analysis at the next
session, as its validation already did.
**Spellings.** A scan removes formatOnEdit and orgPolicy from its children's environment under every spelling either
PowerShell reads (`Test-ScanOptionSpelling`), not only the ones its own runtime reads: in three measurements of 8 runs at
the base, a PowerShell 7 scan's 5.1 child read `format<U+A7F2>OnEdit=apply` in 8 of 8 each time, and a 5.1 scan's
PowerShell 7 child read `format<U+200B>OnEdit=apply` in 2, 5 and 4 of 8 and took an exotic `orgPolicy` over the declared
one in 1, 3 and 4 of 8 (which spelling a PowerShell 7 child enumerates first changes from one process to the next); 0 of
8 for each now (REL2-R1). The "keep option names plain ASCII" caveat is gone. **The daemon's restart budget.** A respawn whose
initialize timed out set the first start's state, and the daemon then exited after that one attempt (measured on both
hosts with the scripted server: "re-spawn attempt 1 FAILED", then "main loop ended"). It now counts against the
existing budget like any other failed respawn: a later attempt that answers brings the daemon back to ready, and an
exhausted budget leaves it up and `degraded`, serving `incomplete`. No timing changes. **lsp-query.ps1** uses a rooted
`-File` as given; under PowerShell 7 an absolute path was joined to the working directory and the daemon answered "file
not found" (Windows PowerShell 5.1 fell back to the path as given). **Measured, not changed:** a cache hit already
carries the status a fresh pass would, and the edit path renders it, and a pass that does not settle is never served as
a cache hit (both hosts) -- the two leftovers dispatch 000304 recorded did not survive dispatch 000315.
`tests/PowerShellLsp.ScanDaemonRobustness.Tests.ps1` holds the units, the scripted-server cases and the real-daemon
cases (`-FullNameFilter '*000325*'`); the scripted language server learns `initializeByStart`. Docs:
[repository scanning](docs/repository-scanning.md#a-scan-root-reached-through-a-link-and-a-settings-path-read-as-a-wildcard-owner-rulings-rel2-r4-and-rel2-r5)
and [configuration](docs/configuration.md#ps_host). Two managed-scan reason codes and two stderr warning lines are added;
`docs/scan-receipt.schema.json` is unchanged. No knob, status token, CLI flag, exit code or timing constant is added.

MINOR: **A scan below the repository's settings file is governed by it; with no repository root, a settings file above
the scan root is named and a managed scan refuses it; and a file whose name holds `[`, `(`, `&` or a like character is
analyzed and its prohibited suppressions re-surfaced like any other** (dispatch 000324, leg B1i -- the two
certification routes of dispatch 000312, B1h; owner rulings REL1-R1 to REL1-R5). **Route 1.** A managed scan of
`./src`, or of one file in it, never consulted the repository's root `PSScriptAnalyzerSettings.psd1`: the settings
lookup stopped at the scan root, PSES ran its default rules, and the scan certified without the rules the repository
declared (B1h's reproducer, run unchanged at the base: reproduced on Windows PowerShell 5.1 and PowerShell 7). The
lookup now walks up from each analyzed file past the scan root to the repository root -- the nearest directory at or
above the scan root that holds a `.git` entry, a directory or a file (REL1-R1) -- so such a scan runs the repository's
rules and certifies; a settings file nearer the analyzed file, in the scan root or between it and the repository root,
still wins. This is what the edit hook does in a Claude Code session whose working directory is the repository root
(measured through the real hooks on both hosts: such a session resolves the root settings file for `src\a.ps1`, and a
session started in `src\` resolves none). **With no repository root** (an export or a scratch copy) the walk stops at
the scan root as before, and a settings file above it that a scanned file has no nearer one than is named on stderr by
every scan, in the same words, and a managed scan is NOT CERTIFIED with the new reason code
`policy-settings-above-root`; an unmanaged scan proceeds as before (REL1-R2). **Route 2.** On Windows PowerShell 5.1 a
managed scan of `thing[1].ps1` certified although its prohibited suppression was never re-surfaced: the
`ProhibitedSuppressions` pass called `Invoke-ScriptAnalyzer -Path`, which has no `-LiteralPath` and reads `[`, `]`, `*`
and `?` as wildcards, so it analyzed `thing1.ps1` when one existed -- charging that file's suppression to
`thing[1].ps1` -- and nothing when none did (measured on both hosts). The pass now hands it each path with a backtick
before every backtick, `[`, `]`, `*` and `?` -- written by the plugin, because `[WildcardPattern]::Escape` leaves a
backtick on Windows PowerShell 5.1, where `` p`[1].ps1 `` was still not re-surfaced (the leg's independent review,
finding R1) -- which analyzes exactly the named file on both hosts (REL1-R3). Under PowerShell 7 the same
file was never analyzed at all, and that was one case of a wider defect: the daemon keys every document by the URI it
spells, PSES publishes its diagnostics under its own spelling, and on Windows the two differed for a file name holding
any of `! $ & ' ( ) + , ; = @`, and `[ ]` too under PowerShell 7 -- so every analysis of such a file timed out unsettled
and the file was never analyzed, by the edit hook or by a scan (26 names measured at the base: 11 never analyzed on
5.1, 13 on 7). The daemon now spells a drive-letter path's URI as PSES does, each byte but the RFC 3986 unreserved
characters percent-encoded, and every one of the 26 names is analyzed on both hosts; a UNC path is spelled by .NET as
before. The same spelling now writes the SARIF report's `originalUriBaseIds.SRCROOT` for a drive-letter scan root, so a
root holding one of those characters, or a space, is percent-encoded there too. An unmanaged scan run with
`referenceSurfacing` set in its environment now builds its reference index from the repository root, the directory its
hooks are handed (a managed scan refuses that option as ambient, as before). A census of every call on the scan and
edit paths that hands a path to a cmdlet that expands wildcards (333 calls) found no other that can receive an analyzed
file's path; it is in the dispatch record. Two cases the leg's independent review found stay as they were, for the
owner to rule on, and are stated under "It does NOT prove" in the repository-scanning page: a scan root reached through
a junction or a symbolic link (finding R2), and a repository settings path holding `[` or `]` beside a sibling that
matches it as a wildcard (finding R7). `tests/PowerShellLsp.ScanSettingsRoot.Tests.ps1` holds the units, the pass and
both routes through the real daemon on the host running it (`-FullNameFilter '*000324*'`); the tests named `B1i-R1:`
to `B1i-R3:` and `B1i-URI:` fail at the base -- most of the units because the functions they call are new there -- and
the `B1i control:` tests pass at both. Docs:
[repository scanning](docs/repository-scanning.md#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01) and
[configuration](docs/configuration.md#prohibitedsuppressions----forbidding-a-suppression-enforced-two-ways-dispatch-000294).
One managed-scan reason code and one stderr warning line are added; `docs/scan-receipt.schema.json` is unchanged. No
knob, status token, CLI flag or exit code is added.

PATCH: **An installer waiting for the install lock no longer fails behind another one whose downloads stall: all that
one installer run downloads now has one deadline, 140 seconds from its first request** (dispatch 000322, leg FU7 --
review finding F2 of leg FU4, dispatch 000320, by ruling FU4-RC1, option (c); owner rulings FU7-R1 to FU7-R4, FU7-R1 as
amended by FU7-RC2, and FU7-RC3). This is the case that the entry of leg FU4, below, leaves for the owner. That leg
ended each stalled request after 60 s, but an installer makes its requests one after another: with every
PSScriptAnalyzer source silent the first installer held the lock for about 250 s, or 310 s with a silent mirror in
front, and the one waiting for it failed at 181 s with exit 1, naming the lock (measured again at the base on Windows
PowerShell 5.1 and PowerShell 7). A download that kept receiving, however slowly, had no limit at all. Both installers
now run their whole acquisition -- mirror, bundle, cache, every attempt of the download and the sleeps between them, the
gallery fallback -- under one deadline, 140 s from the first request (FU7-R1 set 120 s; FU7-RC2 made it 140 s). At the
deadline it is stopped where it stands, no further attempt or source is tried, and the installer fails the way it
already did: its log names the deadline and the source it was trying, its stderr line and exit 1 are the existing ones,
and the lock goes with the process. Each request keeps its own 60 s bound; whichever comes first ends it. Three more
changes come with it, by ruling FU7-RC2. **A direct PSScriptAnalyzer download attempt that used its whole 60 s bound is
not tried again** (option N: one that ran for the bound and that a timeout ended); the gallery fallback comes next. So
with every source silent the first installer now ends after about 125 s at the fallback's own bound, or at the deadline
with a silent mirror in front, and the waiter installs, on both hosts; and behind a direct download that connects and
stays silent, a working fallback is reached and installs (after about 77 s, where the deadline's first form, 120 s,
failed after about 126 s and the base installed after 203 to 211 s). Any other failure is retried as before: a quicker
one, such as the transient refusals the retries are for, or one that comes late another way, such as, on PowerShell 7, a
connection cut after a minute of receiving (Windows PowerShell 5.1 takes such a cut for a finished download, which the
pin check then refuses, as before). The log line before the fallback still says "after 3 attempts". **The installers
draw no progress display** (option P, one line each): on Windows PowerShell 5.1 it was nearly all of a download's time
-- ten normal PSES downloads took 60 to 156 s at full link speed on a busy machine, against 2 to 3.5 s in five with this
change -- and most of an extraction's. **The gallery fallback's wrapper hands its pipeline to the deadline's watcher**
(option W), inside its own try, so that a stop there still disposes what it set up: a deadline that fell in the 50 ms or
so in which that wrapper set up its own watcher missed the fallback, which then ran to its own 60 s bound or for as long
as it kept receiving (26 and 23 of 69 such runs per host in the review, and 54 and 49 of 69 on the same machine under
more load); now none of 69 do, on either host. The acquisition runs in a nested pipeline of the installer's own
runspace, which a watcher stops. On both hosts the stop reaches the wait for a response, Save-Package and a retry sleep,
and on PowerShell 7.6 a read of a response body; Windows PowerShell 5.1's web cmdlet stays in a body read until that
read returns, so there the watcher also aborts the request, which the WebRequest creator of leg FU4 now remembers. What
answers to neither still ends only by itself and holds the lock until then: a body read on PowerShell 7.0 (by
PowerShell's source a stop reaches one from 7.1 on; no host of 7.0 to 7.3 was measured), and a file copy from a bundle
or cache directory on storage that is slow or hangs. A run whose only source is such a copy and that needs longer than
the deadline fails where it used to install, and lets the lock go no sooner; ruling FU7-RC3 accepts that as it is. The
deadline fits inside the lock's 180 s wait (FU7-R2): the longest a normal install held the lock after its acquisition
was 12.55 s on Windows PowerShell 5.1 and 9.09 s on PowerShell 7 (five downloads and five offline-bundle installs of
each installer per host, with this change, on a machine 92 % busy on average), and 140, 12.55 and 15 s are 167.55 s.
**What it costs**, by the rulings, and measured. A download that needs more than 140 s fails however steadily it
receives, and fails again in every session; before, it finished, and so did an installer waiting for it whenever the
lock was free again within its 180 s. The 20.5 MB PSES archive needs at least 147 kB/s and the 14.7 MB PSScriptAnalyzer
package 105 kB/s, and more where a silent mirror or a stalled attempt came first; behind both, the fallback has some 20
s left. A nearer mirror is a way out of a slow link, the offline bundle on local storage of both. A bundle behind a
mirror that keeps sending too slowly is not tried. And the deadline is one run's: where the sources of several
installers on one data root all stay silent, each may hold the lock for 140 s, and a third one can still reach its 180
s. Pins, hashes, URLs and source layers are unchanged line for line; so are the retries and their order, but for the one
that option N drops, and the lock, its wait and the 60 s bound. `tests/PowerShellLsp.InstallLock.Tests.ps1` gains one
Describe beside FU4's (`-FullNameFilter '*FU7 deadline*'`, 13 cases, 12 of them on Windows PowerShell 5.1): every
PSScriptAnalyzer request stalled, with a silent mirror in front (the fallback reached at once behind the stalled
download, then stopped at the deadline); a download of each component, and a mirror, that keeps receiving but never
finishes; what the installers rely on in the wrapper; a stalled body read; a deadline that falls while the fallback's
wrapper sets up its watcher (24 runs, none of which may leave a runspace open); the failures option N tells apart (a
response that never comes and a body that stops are timeouts; a cut, an HTTP error and a refusal are not); the two
numbers; and four controls, which pass at the base too (the cut download there by way of the gallery fallback, over the
network) -- a download of each component that takes 90 s is not cut off and installs, a stalled gallery fallback is
still stopped by its own bound, and on PowerShell 7 a direct download cut after a minute of receiving is tried again.
FU4's ten cases, its fallback case among them, and ER4's lock tests are as they were. **`README.md` states the supported
PowerShell 7 floor, 7.4.6** (FU7-R3, from ruling FU4-RC3): the pinned PSScriptAnalyzer 1.25.0 refuses to load below it;
on PowerShell 7.0 to 7.3 a body read keeps no bound of its own, and on 7.0 the gallery fallback has the deadline but not
its own 60 s bound; the installer logs both. Documentation only. No knob, status token, CLI flag or exit code is added.

PATCH: **Four timing-sensitive tests no longer depend on how fast the host is; two more are left as they were, with
their causes recorded** (dispatch 000321, leg FU6; owner rulings FU6-R1 to FU6-R3; the follow-up that ruling FU4-RC6
of dispatch 000320 asked for). Tests and their fixtures only: nothing under `scripts/` changes, and no assertion,
expected value, timeout or bound is loosened. First, leg ER3's respawn test (dispatch 000315), which failed now and
then in the container-pwsh CI job with "Expected 1, but got 0.": the scripted stand-in server recorded its answer to
`initialize` after writing it, and the daemon stops a server that refused `initialize` as soon as it has read that
answer, so a stop between the two lost the record of an answer the daemon had received. The stand-in now records a
message before it writes it. The test's refusing server also stands still for 5 s after its answer, so the daemon's
stop lands in that gap every time, on every host: with the old order the test then fails on Windows PowerShell 5.1 and
PowerShell 7 with the CI job's message, and with the new order it passes. Three more were treated the same way, each
failing at the base on both hosts with its gap held open on purpose and passing now with the same delay in place.
ER3's cache-stale test: its stand-in answered late on a clock that left the third request 0.1 to 0.5 s to spare on an
unloaded host; each late answer is now released by the document's next change. The hook instrumentation's
`INJECTION 2`: its 1,500 ms cap also had to cover a cold `pwsh` start; the capped wait now begins once the child has
exited. And leg ER4's orchestrated installer pairs (dispatch 000316): the second installer's start-up raced what was
left of the first one's work, about two seconds in all for PSES; a driver around the unchanged installers now holds
the first one's extraction until the second is waiting for the lock. Each of the four still fails when the defect it
was written for is put back; run against the installers from before the install lock, both pairs failed every time,
twelve runs on each host, by the damage the two installers do each other. Left as they were: the Benchmark's warm-path
tests, which poll 80 times, 100 ms apart, for their daemon to be ready once its SessionStart hook has returned --
every fix would give that daemon more time, so it is put to the owner (ruling FU6-R2) -- and the honor tests of
dispatch 000018, which fail when the host enters Modern Standby while their daemon starts PSES (ruling FU4-RC4).
`docs/DEV_NOTES.md` gives the cause and the treatment of each, one line per test. No knob, status token, CLI flag or
exit code is added.

PATCH: **A hung download no longer holds the install lock indefinitely: each acquisition request fails once it has
waited 60 seconds for its response, or 60 seconds for the next byte of its body (on Windows PowerShell 5.1 and
PowerShell 7.4 and later)** (dispatch 000320, leg FU4 -- review finding R2 of leg ER4, dispatch 000316; owner rulings
FU4-R1 to FU4-R3). The installers hold their install lock across acquisition, and no request had a time bound, so an
installer whose request waited forever for a byte held the lock: every other installer of that data root waited its
180 s, failed with exit 1 naming the lock, and SessionStart showed the bootstrap-failure banner, until the first
process was stopped. Measured at the base on Windows PowerShell 5.1 and PowerShell 7 with a loopback endpoint that
accepts the connection and sends nothing -- as the mirror, and as the proxy of the direct download and of the gallery
fallback: the first installer never returned and the second failed at 180 s. Each request is now bounded (FU4-R1), and
the installer takes the path it already had for its failure: a mirror miss falls through to the next source, a failed
download attempt to the next attempt and then to the gallery fallback, and the last failure to the existing loud exit
1. The web requests -- the mirror fetch and both installers' downloads -- take the bound as default parameter values,
so no request line changes: `TimeoutSec` bounds the wait for the response (connection, TLS and headers) at 60 s in
total on every host, so a response whose headers trickle in over more than 60 s is cut, though it never went 60 s
without a byte (measured; put to the owner), and `OperationTimeoutSeconds` bounds each read of the body on PowerShell
7.4 and later. Windows PowerShell 5.1's web cmdlet has no per-read setting -- it leaves .NET Framework's 300 s read
timeout in place, and a stop does not interrupt its read -- so the installer's process registers a WebRequest creator
that sets each request's read timeout to the bound. PowerShell 7.0 to 7.3 have no per-read setting either, so there a
body read keeps no bound and the installer logs that (no such host measured; a choice, since the plugin's analyzer
needs 7.4.6). Save-Package has no timeout setting and shows no progress (a throttled download that kept receiving left
its file unchanged for 95 to 121 s), so it runs in a nested pipeline of the installer's own runspace, which a watcher
stops once the process has received no byte for 60 s -- read from System.Net.Sockets' bytes-received counter on
PowerShell 7.1 and later and from the kernel's read and other I/O transfer counters on Windows PowerShell 5.1, which
count the process's file I/O too, appends included, so a file write inside that window would keep the bound from
firing there (nothing writes today). PowerShell 7.0's .NET has no such counter: there the fallback runs unwatched, as
before, and the installer logs that. Both are compiled with Add-Type; where Add-Type is refused (a policy that allows
the plugin's scripts but not a compiled assembly, say; unmeasured) the installer logs why and acquires as before. At
the head, on both hosts, the first installer abandons a silent mirror after the bound and installs from the next
source, a stalled download fails at the bound, and a download whose first attempt stalls, followed by a stalled
fallback, fails after about two bounds; each time the waiting installer then proceeds. A download that keeps receiving
-- 80 s in all, never 40 s without a byte -- is not cut off. The offline bundle path installs and logs as before on
Windows PowerShell 5.1 and PowerShell 7.4 and later (on 5.1 it now first compiles the read bound, 0.3 to 0.4 s); on
7.0 to 7.3 it logs the note above as well. Pins, hashes, URLs, source layers, retries and fallbacks are unchanged line
for line (FU4-R2), as are the lock and its 180 s wait -- and so one case is left for the owner: three stalled
PSScriptAnalyzer download attempts and their retry sleeps take 186 s, longer than a waiter's 180 s, so when that
download stalls persistently the installer waiting on the lock still fails, as before (measured: the waiter fails at
181 s); the hold now ends by itself, at about 190 s, at 249 s when the fallback stalls too (measured on both hosts),
and later still with a stalled mirror. `tests/PowerShellLsp.InstallLock.Tests.ps1` gains one Describe beside ER4's
(`-FullNameFilter '*FU4 stall-bound*'`, 10 cases): the four lock cases above (the fallback case stalls the download's
first attempt only), a stalled body read and a progressing one under each of the two mechanisms, and the offline
bundle path; RED at the base on both hosts in the six cases that need the bound, while the controls pass there too;
like the analyzer, the tests assume Windows PowerShell 5.1 or PowerShell 7.4 and later. No knob, status token, CLI
flag or exit code is added.

PATCH: **A settings push counts as an event for every open document, so the cache no longer keeps the false clean it
can cause** (dispatch 000319, leg FU1 -- review finding R9 of leg ER3, dispatch 000315; owner ruling FU1-R1, option
(b); pre-existing). PSES answers each settings push (`workspace/didChangeConfiguration`) with an empty diagnostics list
for every document it has open -- measured here with the pinned PSES v4.6.0 on Windows PowerShell 5.1 and PowerShell 7:
21 to 32 ms after the push, with no document version, again on an unchanged repeat push, and nothing when no document
is open. The push that carries the settings file goes out on the daemon's first diagnostics request when one resolves,
so a document a semantic query opened before then receives that empty list. When it landed inside the document's next
pass, after that pass's change, the pass settled on it and served zero records, and the cache stored it: every
identical request was then served zero records from the cache, a false clean. Measured at the base on both hosts with
the scripted server publishing the empty list late; with the real PSES on this machine the empty list reached the
daemon 65 to 163 ms after the push, inside its 150 ms debounce, and the base answered correctly in all four runs. Each
settings push the daemon sends now counts as one unanswered event for every document open at that moment, answered by
that document's next publication through the count the cache's store rule already keeps (dispatch 000315, review R1):
a pass that begins with it unanswered is served as before and not stored, and the identical request analyzes again.
What a pass serves, the settle decision, every timing value and the push itself are unchanged. The cost is review
R10's, ruled acceptable (FU1-R2) -- re-analysis, never a wrong answer: a document whose event PSES never answers stays
uncached until a respawn, and the push's empty list no longer answers such an event by accident. Measured with the
real PSES on both hosts: when a second semantic query's open made PSES drop the analysis of the first document's open,
the base cached that document after the push and the head re-analyzes it on every request, with the same findings.
`tests/PowerShellLsp.DaemonAnswers.Tests.ps1` gains one Describe beside ER3's [cache] ones, through the scripted
server, which now publishes an empty list for every open document on a configuration change when its scenario asks:
two documents opened by semantic queries before the push are not stored and their identical requests get their
findings (RED at the base on both hosts), caching resumes once the push is answered, and a document opened after the
push is stored as before (control); a second Describe, a control, pins PSES's own timing -- the empty list taken in
during the debounce, before the pass reads its count -- and a push that finds nothing open, each stored as before.
R9 itself stays open: the leg's independent review measured a second path with no push, identical at the base on both
hosts -- when the settings file a push named is deleted mid-session, PSES's next open or change clears every open
document's diagnostics inside that pass, and the pass is stored as a false clean. That path is settings-file
revalidation within a PSES session, which the owner's routing leaves to leg B2; it is not changed here.

PATCH: **SessionEnd keeps the session record when its fallback stopped nothing, and says why** (dispatch 000318, leg
FU5 -- review finding R1 of leg ER4, dispatch 000316; owner ruling FU5-R1; pre-existing). When SessionEnd could not
reach the daemon's pipe, or could not write the shutdown request, the verified-pid fallback in `scripts/session-end.ps1`
removed the session record whether or not it stopped anything -- so a live daemon it could not verify (one whose
single pipe instance stayed busy past the 1.5-second connect timeout, say, and whose command line could not be read)
was left with nothing that named it. Measured at the base on Windows PowerShell 5.1 and PowerShell 7, with the real
hook run against an unreachable pipe: the record was removed when it named a live process that is not a daemon, a pid
no process has, or no pid at all, and when it could not be read. The fallback now removes the record only when it
stopped a verified process -- the recorded daemon, or the recorded PSES child, each verified by its command line as
before. When it stopped nothing, the record stays for the reap at a later SessionStart, and `session-end.log` says why:
"fallback stopped nothing (<reason>); session record left in place for the reap at a later SessionStart: <path>".
Which processes it may stop, the 1.5-second connect timeout, the two-second wait for an acknowledgement and the exit 0
are unchanged; a kill of the PSES child that fails is now logged as failed rather than as done, and a record whose pid
or psesPid cannot be read as a process id is kept with its reason, where it used to end the hook in its fail-safe line
-- nothing it names is stopped, as before -- and its line says the SessionStart reap cannot read it either, so it stays
until removed by hand (that reap stopped at such a record, as at the base; it is another hook, not changed here).
[Since dispatch 000326 (above) that reap logs and skips such a record and reaps every record after it.]
`tests/PowerShellLsp.SessionEndAck.Tests.ps1`: ER4's unreachable-pipe control
now expects the record kept (the one assertion that encoded the old removal, with its title and comment), and a second
Describe runs the hook against eight records the fallback stops nothing for -- a live process that is not a daemon, a
pid no process has, a record that cannot be read, one naming no pid, a dead daemon whose recorded PSES pid no process
has or is held by a process that is not PSES (PowerShell or not), and a psesPid that cannot be read as one -- and two
controls in which a verified daemon, or a verified PSES child, is still stopped and its record removed. The SessionEnd
hook budget was measured, not changed (ruling FU5-R2; `.claude-plugin/plugin.json` is unchanged): on Claude Code
2.1.332, 2.1.263 and 2.1.261 on Windows, a `timeout` declared on a plugin's SessionEnd hook did not extend that hook's
budget, and run as the plugin's hook on 2.1.332, `session-end.ps1` was cut before it reached the fallback in every
trial, so the fallback's rule takes effect where the hook is given longer -- the scan's teardown, for one
(docs/DEV_NOTES.md).

PATCH: **A refused initialize is not a received one: the native-serve probe records the server's error, and the doctor
reports it UNKNOWN** (dispatch 000317, leg FU2 -- review finding R5 of leg ER3, dispatch 000315; owner ruling FU2-R1;
pre-existing). The opt-in removability probe (`doctor.ps1 -ProbeNativeServe`, check 7) took any response to its
`initialize` as the initialize result, so a server that answered with a JSON-RPC error read as an initialize received
with no static navigation, and the doctor reported PASS "native serve is still GATED" about a server that never
initialized. Measured at the base on Windows PowerShell 5.1 and PowerShell 7, with the shipped driver and doctor run
against ER3's scripted stand-in staged as the PSES bundle: the driver wrote `InitReceived: true` and check 7 read PASS
"still GATED". `scripts/probe-native-serve.ps1` now records a response whose `error` member is present and not null
-- an error object, or whatever a malformed server puts there -- as an error: `InitError`, with the server's code and
message as text in `InitErrorCode` and `InitErrorMessage` ('' for a part it did not send), and not as a received
initialize. When a response carries a result and an error object the error wins, as it does in the daemon's response
reducer. Only the id-1 response decides: an error with a null id, JSON-RPC's answer to any message the server could
not read, is not taken as the answer to initialize. The three fields are new in the driver's result file, which only the doctor reads, and the doctor now reads that file as UTF-8 on Windows
PowerShell 5.1 too, so a message that is not ASCII is named as the server sent it. Check 7 (`Test-DoctorNativeServe`
in `scripts/doctor.ps1`) maps the error to UNKNOWN, naming it in the wording the daemon uses for a JSON-RPC error
("server error <code>: <message>", with "(no code)" or "(no message)" for a part the server did not send), ahead of
both PASS rows. Check 7 keeps the pass/fail/unknown vocabulary and still never fails, and what it decides for an
initialize result ("still gated" or "removable") and for no answer at all (UNKNOWN) is unchanged. Because
`-RequireProven` exits 2 when nothing failed and any check is UNKNOWN, `-ProbeNativeServe -RequireProven` against a
server that refuses initialize now exits 2 where it exited 0, check 7 reading PASS, if no other check failed or was
unknown. `tests/PowerShellLsp.NativeServeProbe.Tests.ps1` runs the shipped driver and
`doctor.ps1 -ProbeNativeServe -Json` against ER3's stand-in -- which gains a `raw` answer mode, so a test can send a
result and an error together, an error that is not an object, or a null-id error followed by a result -- for each of
those, a well-formed error, a result without static navigation, a result with it, and no answer, and observes a
message that is not ASCII through the doctor's own observation on the host running the test;
`tests/PowerShellLsp.Unit.Tests.ps1` adds the error input to check 7's decision tests, whose existing tests are
unedited.

PATCH: **One installer at a time: two sessions starting together no longer break each other's install** (dispatch
000316, leg ER4 -- enterprise-review finding ER-F06, owner rulings ER4-R2 to ER4-R4; pre-existing). Two first sessions
on one data root both ran `scripts/ensure-pses.ps1` and `scripts/ensure-pssa.ps1` before either marker existed, and
neither held a lock: `ensure-pses` named its download, extraction directory and swap-aside backup from the version tag
alone and deleted all three on entry, and `ensure-pssa` deleted the shared final directory and copied into it.
Measured at the base on both local hosts with the shipped installers run offline, in an orchestrated pair -- the
second started the moment the first was extracting: every trial ended with a failed installer or an install that
failed verification for PSES on both hosts (10 of 10 each; in 12 of those 20 a first installer exited 0 and wrote its
marker over a module missing between 1 and 158 of its 168 files) and for PSScriptAnalyzer on Windows PowerShell 5.1
(10 of 10), and 24 of 30 trials did for PSScriptAnalyzer on PowerShell 7, where the race is therefore shown
statistically; three cold installers on one empty data root ended with an installer failing. Each installer now takes
an exclusive operating-system lock on `<data root>/<component>-install.lock` (`pses-install.lock`,
`pssa-install.lock`; the file opened with `FileShare.None` -- a sharing check on Windows, `flock` on Linux and macOS
-- and released by the system if its holder dies) after its marker fast path, which is unchanged and takes no lock,
and holds it until its marker is written. An installer that waited re-checks the marker and exits 0 without installing
when another process did the work. The wait is bounded at 180 seconds, inside the SessionStart hook's budget (the
plugin declares none, and Claude Code's documented default for a command hook is 600 seconds); past it the installer
fails with its existing exit 1, naming the lock, and installs nothing. Staging names are per process
(`pses-stage-<token>`, `pses-old-<token>`, `pssa-stage-<token>` -- PSScriptAnalyzer's staging moves from the shared
temp directory to the data root, where the lock covers it), and what an installer that died left behind is removed
only while holding the lock. The swap keeps its order and its rollback, and every pin, hash, URL, source layer, retry,
fallback and pre-swap verification is unchanged line for line; the only lines that name the version and changed are
the three PSES staging names ruling ER4-R3 replaces. At the head the same pair ended clean in every trial: 10 per
installer and host, and 30 for PSScriptAnalyzer on PowerShell 7. `tests/PowerShellLsp.InstallLock.Tests.ps1` drives
the shipped installers as real child processes from an offline bundle on Windows PowerShell 5.1 and PowerShell 7:
three cold installers, the orchestrated pair, an installer stopped mid-extraction, the lock held past the bound, and
the marker-present control. The pin and airgap tests pass unedited.

PATCH: **A client that connects and sends nothing can no longer hold the daemon** (dispatch 000316, leg ER4 --
enterprise-review finding ER-F10, owner ruling ER4-R5; pre-existing). The daemon serves every client, writes its
heartbeat, checks its idle expiry and honours shutdown from one loop, and it read each request with an unbounded
`ReadLine` -- so a client that connected and stayed silent, or sent a line that never ended, held all of it, and with
the pipe's single instance no other client could even connect. The request line must now arrive within 5,000 ms of the
connection and within 1 MiB (`Read-BoundedRequestLine`, `Get-DaemonRequestTimeoutMs` and `Get-DaemonRequestMaxBytes`
in `scripts/lib/lsp-common.ps1`; constants, not knobs). A client outside either is disconnected and logged ("request
refused: ..."), and the loop goes on serving. The cap is ruling ER4-R5's 1 MiB floor, because four times the largest
request a shipped client sends is far below it: measured in this leg against a capture double on both hosts, the
largest was 1,015 bytes (a scan-mode request carrying 28 touched ranges, the most in 3,492 real scoped edits recorded
on the measuring machine), 53,152 bytes for a stress edit of 2,000 ranges; the longest pause from connecting to the
end of a request was 110 ms. A shipped client never sends a line over the cap: an edit's touched ranges -- one per
hunk, the one part of a request that grows without bound -- are dropped when they would carry the line past it, and
the edit is analyzed whole-file, the scoping fail-open (`ConvertTo-DaemonRequestLine`; the independent review's
finding R3). And the PostToolUse client now builds its request before connecting, so however many ranges an edit has,
building them never spends the daemon's 5,000 ms (review finding R10). Otherwise a line is read exactly as before: it
ends at LF, CR or CR LF, a leading byte order mark is dropped, and a client that connects and closes without sending
-- the POSIX presence probe does -- is still an empty request, not a refusal. Measured RED at the base on both hosts
(a second client was never answered while the first stayed silent, the heartbeat stopped, and an oversized line was
read on), green after; `tests/PowerShellLsp.DaemonRequestBound.Tests.ps1`.

PATCH: **An unacknowledged shutdown is not reported as a success** (dispatch 000316, leg ER4 -- finding ER-F10, ruling
ER4-R6; pre-existing). `scripts/session-end.ps1` sent the daemon its shutdown, waited two seconds for a reply, ignored
whether one came, logged "graceful shutdown sent" and removed the session record -- so a daemon that took the request
and never answered stayed alive with nothing left that named it. Success now needs a valid acknowledgement, the
daemon's own `{"ok":true,"action":"shutdown"}`. When the request was delivered but no valid acknowledgement came -- no
answer within the same two seconds, a refusal, text that is not JSON, or a connection that failed after the request
went out -- the hook leaves the session record in place for the reap at a later SessionStart and the daemon's own idle
expiry, kills nothing, and still exits 0, now without the 600 ms the success path waits; given the time, it logs that
the daemon did not acknowledge (Claude Code gives SessionEnd hooks a shared 1.5-second budget unless a hook declares
more, and the plugin declares none, so that line can be cut off -- the record stays either way). An acknowledged
shutdown behaves as before. When the pipe cannot be reached, or the request cannot be written, the existing
verified-pid fallback runs unchanged: it stops a daemon it can verify as this plugin's, and removes the record.
Measured RED at the base on both hosts against a test double that accepts the request and never answers;
`tests/PowerShellLsp.SessionEndAck.Tests.ps1`.

PATCH: **Exported counters start at the oldest record in the window they summed** (dispatch 000316, leg ER4 -- finding
ER-F12, rulings ER4-R7 and ER4-R8; pre-existing since 1.35.0). `scripts/export-otel.ps1` labels its sums cumulative
and monotonic and recomputes them on every run from the log and its one rolled sibling, but stamped every sum with a
start time of the export itself, so each export claimed to begin a new series. Each sum now carries the timestamp of
the oldest record in the window it summed (`Get-OtelWindowStart`, `scripts/lib/otel-common.ps1`) -- the stats log for
the stats sums, the capture log for the shapes sum -- so successive exports of a growing log form one series, and a
rotation, the rolled sibling replaced, moves the start forward: the reset it is. A record with no usable timestamp is
skipped when the start is chosen; when no record has one, that export keeps its own time as its start, as before, and
`-Show` says so. Names, types, units, attributes and values do not change: for a fixed log the payload differs from
the base's only in its start times. No host identifier is added: `-Show`, `docs/configuration.md` and
`docs/fleet-deployment.md` now say a fleet adds the writer identity at its collector. Measured RED at the base on both
hosts; `tests/PowerShellLsp.OtelStart.Tests.ps1`. No existing export test changed: every one pins its start with an
explicit `-Start`, which still applies.

PATCH: **A language-server error is reported as an error, never as an empty answer** (dispatch 000315, leg ER3 --
enterprise-review finding ER-F04, owner ruling ER3-R3; pre-existing). The daemon's response reducer kept only a
response's `result`, so a JSON-RPC error read as a null result: an error to `initialize` completed the handshake
(the daemon reported ready and went on to analyze with a server that had said it could not start), an error to a
semantic query returned `ok` with zero results (the query client exited 0 with "nothing here"), and an error to
the code-action request vanished without a trace. Each response is now recorded as a result or an error. An error
to `initialize` is a permanent start failure served as the existing `unavailable`, and the daemon never reports
ready -- on a first start and on a mid-session respawn alike (a respawned server that answers `initialize` with an
error will not do better on the next attempt) -- and the server that refused is stopped, on Windows PowerShell 5.1
too, where `Process.Kill(bool)` does not exist and the failed server used to live as long as the daemon. A semantic
query is served only by a server that completed the handshake, as diagnostics already were; otherwise it is refused.
An error to a semantic query returns `ok=false` with the server's code and message, which `scripts/lsp-query.ps1`
relays as exit 4 on stderr, as it already did for every daemon refusal; a null result is still an empty answer. An
error to the code-action request costs that pass its suggested corrections and nothing else, and is logged.
Measured RED at the base by four tests on both hosts against a scripted language server, and green after; the
query refusal, the stopped server and the respawn case were added after the independent review (its findings R2,
R3 and R4).

PATCH: **A cache hit returns the analysis it cached, with that analysis's status** (dispatch 000315, leg ER3 --
finding ER-F03, ruling ER3-R5; pre-existing). The content-hash hit returned the daemon's live publication slot and
no status. So a degraded (parser-only) pass came back as a clean one on the next identical request; a publication
that arrived after the analysis completed -- unsolicited, or provoked by a semantic query re-sending the document --
became what the hit returned, for content it never analyzed; and after a pass that did not settle, going back to
content analyzed earlier was a hit on an emptied slot: zero records, no status. The completed analysis itself --
its content hash, its records with their suggested corrections, and its status -- is now stored when a settled
pass completes, and a hit serves exactly that; only settled passes are stored, as before. And only a pass that
began with no earlier open or change of the document still unanswered: PSES publishes without a document
version, so the late answer to earlier text can land in a later pass and be taken for its answer (pre-existing,
and served as before); such a pass is not stored, and the identical request that follows analyzes again -- the
independent review's finding R1, measured against the scripted server and the real one. That rule is a heuristic
with two known limits, left open for the owner (the review's findings R9 and R10): a server that publishes twice for
one change can still have the extra answer stored as the next text's analysis -- PSES publishes an empty list for
every open document when its configuration changes -- and a change the server never answers (PSES drops an analysis
that a newer request supersedes within its 750 ms delay) leaves that document uncached until the analyzer restarts,
each identical request then analyzing afresh. The one visible
difference is the one ruling ER3-R7 names: a `status` (for instance `degraded`) may now appear on a cache hit where
it was missing. Measured RED at the base by four tests on both hosts, green after; the R1 case failed at the leg's
first head, before that fix.

PATCH: **On Linux, two files whose names differ only in case are two documents** (dispatch 000315, leg ER3 --
finding ER-F09, ruling ER3-R6; pre-existing). The daemon keyed every per-document map by the URI lowercased, in
PowerShell hashtables that fold case anyway, so on a case-sensitive filesystem `Foo.ps1` and `foo.ps1` shared one
key: one open document, one set of diagnostics, one document version, one cache entry. On Linux -- where PowerShell
Editor Services itself keys a document by its path as given -- the key is now the URI as spelled and every map the
daemon keys by document compares it ordinally (`New-UriKeyMap`, `scripts/lib/lsp-common.ps1`), except that the hex
digits of a percent-escape compare without regard to case -- a server may echo them in the other case -- and a
Windows drive letter in either case is still one key. Everywhere else the key still folds case, byte for byte as
before, because PSES folds its own key there: on Windows it echoes the drive letter in the other case, and on macOS
a key that kept two spellings of one file apart would never see the answer PSES gives under the first spelling (the
independent review's finding N1; the charter's fork for exactly that case keeps the base's folding there). A test
through the real daemon runs on Linux where the filesystem is case-sensitive (the Linux CI legs) and skips, saying
why, elsewhere; on every host a path holding a space and a non-ASCII character still receives its diagnostics, from
the scripted server echoing its escapes in the other case and from the real PowerShell Editor Services.

PATCH: **A scripted language server for the daemon's tests** (test-only; dispatch 000315, leg ER3 -- ruling ER3-R2).
`tests/fixtures/lsp-double/Start-EditorServices.ps1` stands in for PowerShell Editor Services: staged as the bundle's
start script in a temporary data root (`tests/LspDouble.Common.ps1`), it is started by the real daemon exactly as the
real server is, and a scenario file beside it decides what it answers -- `initialize` with a result, an error or
nothing; any request with a result, a null result, an error or nothing; publications at chosen times after an open
or a change, derived from the document text. It records every message it receives and sends, so a test can assert
what the daemon sent, and both processes are stopped and proven gone. The daemon gained no parameter, environment
variable or branch for it, and nothing under `scripts/` names it. `tests/PowerShellLsp.DaemonAnswers.Tests.ps1`
drives the shipped daemon against it on Windows PowerShell 5.1 and PowerShell 7. No shipped file changes.

MINOR: **A scan declares its children's configuration: an ambient rule list, profile or analysis host no longer
changes what a scan reports** (dispatch 000314, leg ER2 -- enterprise-review finding ER-F02, owner rulings ER2-R2,
ER2-R3, ER2-R6; pre-existing, measured by dispatch 000302). A scan's children -- the session-start that launches its
daemon, the client run per file, session-end -- inherited the environment the scan was started in, and the option
resolver reads any `CLAUDE_PLUGIN_OPTION_*` name that normalizes to a knob, so an ambient `ruleInclude` or
`ruleExclude` narrowed the finding set (in dispatch 000302's fixture, to nothing), an ambient `profile` widened it, an ambient `ps_host` moved the scan onto
another analysis host, and a cap, threshold, scoping value or client timeout under a second spelling reached a
child beside the scan's own value and won at random: the same repository could scan differently on two machines.
Every scan child now receives eight knobs only as the scan declares them -- `perFileCap=0`,
`severityThreshold=Hint`, `scopeToEdit=false`, `timeoutMs=18000`, `profile=safe`, `ps_host` the host the scan runs
its children on, and no `ruleInclude` or `ruleExclude` -- each under one spelling, after every spelling either
PowerShell's resolver could read is removed (`Set-ScanChildDeclaredOptions`, `scripts/lib/lsp-scan-common.ps1`).
That removal is not a replay of the resolver on the scan's own runtime: the resolver compares names with a
culture-aware comparison, and the two runtimes read different characters as letters or as nothing (measured over
every code point: PowerShell 7 reads a name holding a zero-width space, a circled, combining or mathematical letter
as the knob; Windows PowerShell 5.1 reads a thorn as `th`, an oe ligature as `oe` and a Japanese repetition mark as
the letter before it, and U+A7F2, which PowerShell 7 reads as `c`, as nothing), and a scan started by one runs its
children on the other when both are installed. So a name's characters outside printable ASCII each stand for any run
of letters, whatever either runtime's Unicode data makes of them, and the name is removed when one of the eight
knobs fits it; the census in the dispatch 000314 record finds no single-character spelling either runtime reads that
survives, and no single-character spelling of another knob that is removed. A name built from several such characters can
fit a declared knob although a PowerShell reads it as another one (`rule` followed by circled s, e, t is `ruleset` to
PowerShell 7) and is removed too: over-removal, of names no configuration writes. Measured RED at the base by fifteen tests on both hosts and green
after; `tests/PowerShellLsp.ScanDeclaredConfig.Tests.ps1` adds the routine's own cases, the cross-runtime spellings
through real children, and an in-agent control: an interactive SessionStart and client launched from the same
hostile environment resolve exactly what they did before. Unchanged: every other knob still reaches a scan child
(`settingsPath`, `editContextLines`, an undeclared `orgPolicy`, and `ruleset`, `moduleAwareness` and
`referenceSurfacing` set directly -- measured, ruling ER2-R3), a managed scan still refuses an ambient analysis
option (`config-ambient`, ruling ER2-R4), interactive sessions, the hooks, the daemon and the resolver.
`scripts/lib/lsp-policy.ps1` and `docs/scan-receipt.schema.json` are unchanged, and no knob, status token, CLI flag
or exit code is added. Binding the declared configuration into the scan receipt stays with leg A3.

PATCH: **No test is excluded from the normal suite: the last temporary RED tag is retired** (test-only; dispatch
000314, leg ER2 -- owner ruling ER2-R5). The fifteen `ScanRed-A3` tests in
`tests/PowerShellLsp.ScanReadOnly.Tests.ps1` lost their tag, `tests/fixtures/scan-verdict/expected-red.psd1` lost
their entries, the tag and its file, and `tests/run-tests.ps1` excludes no tag by default -- in the change that
turned the tests green, as the manifest's own rule requires. `tests/assert-expected-red.ps1` accepts an empty
manifest explicitly ("nothing is expected RED"; it used to refuse one as a usage error) and still rejects a
manifest that names a tag no test carries. The guard in `tests/PowerShellLsp.ScanVerdict.Tests.ps1` now treats any
`ScanRed-*` tag as RED, so a ScanRed tag put back on a test fails it although the manifest names none, and proves its
tag census on a synthetic file now that the suite holds no tag. No shipped file changes.

PATCH: **The daemon starts from an install path, data root or host path that holds a space** (dispatch 000313, leg
ER1 -- enterprise-review finding ER-F05, owner ruling ER1-R2; pre-existing). `Start-PsesDaemonDetached` handed
`Start-Process` its argument vector as an array, which `Start-Process` joins with single spaces and quotes nothing
(measured on Windows PowerShell 5.1 and PowerShell 7.6), so a plugin tree, data root or host path holding a space
arrived as two or more arguments: the child host reported that the first half of the path is not a script file,
the daemon never started, and the launcher still reported the launch fired -- for the SessionStart hook and the
PostToolUse auto-relaunch alike. A rule list, settings path or org-policy path holding a space split the same way.
One routine, `ConvertTo-ProcessArgumentString`, now builds every command line string the plugin hands a child, by
the Windows command line rules (a value is quoted when it is empty or holds white space or a double quote; a
backslash run is doubled before a double quote and before the closing quote; a double quote is escaped), and both
arms of the detached launch and the Windows PowerShell 5.1 arm of `Add-ProcessArguments` use it -- the latter's
hand quoting lost a value ending in a backslash inside quotes, a backslash run before a double quote, and an empty
value. The daemon's argument vector is unchanged element for element, a value holding no white space and no double
quote is emitted verbatim (so the default launch's command line is byte-identical), the PowerShell 7
`ArgumentList` arm is unchanged, and no hook gains a wait, a probe or a process.
`tests/PowerShellLsp.ArgumentBoundary.Tests.ps1` compares the argument vector a stand-in daemon actually received
with the one the launcher intended, for each plugin-tree and data-root shape, and starts one real daemon from a
spaced install path with a spaced data root.

PATCH: **The test runner's exit code is the suite's verdict, never a count** (test-only; dispatch 000313, leg ER1
-- enterprise-review finding ER-F08, owner ruling ER1-R3). `tests/run-tests.ps1` exited with Pester's failed-test
count, so a `-FullNameFilter` that selected nothing, a test file that failed at discovery and a run whose every
selected test was skipped all exited `0`, and on Linux and macOS 256 failed tests exited `0` (an exit status is one
byte there). It now exits `0` only when Pester reports the run passed and at least one test was executed (reached
a passed or failed verdict), `1` for any failed test, failed `BeforeAll`/`AfterAll` block or failed container, and
`2` when no test was executed. The `Pester: N passed, N failed, N skipped` line is unchanged; one line after it
reports how many tests were discovered and how many were not run, the failed blocks and failed containers, the
Pester version and the host edition and version. The runner's parameters and defaults -- the `ScanRed-A3`
exclusion included -- are unchanged, and no workflow changed. `tests/PowerShellLsp.RunnerVerdict.Tests.ps1` runs a
copy of the runner over seven fixture suites in a child process; `docs/corpus.md` no longer tells a reader to check
the selected count by hand. No shipped file changes.

MINOR: **A scan names a directory it could not list instead of reading clean** (dispatch 000313, leg ER1 --
enterprise-review finding ER-F07, owner ruling ER1-R4; pre-existing). `Get-ScanTargets` listed the scan tree with
its errors silenced and returned only what it could read, so a directory below the scan root that the current user
cannot list vanished from coverage: the scan exited `0` with `executionSuccessful=true`, and a managed scan
CERTIFIED the files it happened to see (measured on Windows PowerShell 5.1 and PowerShell 7 with an access rule
denying the user ListDirectory). Every such directory is now NOT analyzed and travels the existing not-analyzed
channel -- named on stderr, in the text report and in a SARIF not-analyzed notification, with
`executionSuccessful=false` and exit `4` -- beside the one new display reason `directory-unreadable`, and a managed
scan is NOT CERTIFIED with the existing `analysis-incomplete` (and `analysis-empty` beside it when no readable
PowerShell file was found). Under Windows PowerShell 5.1 a directory the host cannot address -- a path longer than
260 characters, or a name ending in a dot or a space -- is one it could not list, and is named the same way (found
by the leg's independent review, measured). `directory-unreadable` is not a receipt reason:
`scripts/lib/lsp-policy.ps1` and `docs/scan-receipt.schema.json` are unchanged, and no exit code, status token,
knob or CLI flag is added. A tree whose directories are all readable scans exactly as before. The scan root itself,
and a listing failure on something that is not a directory, keep their previous behavior (measured; see
`docs/repository-scanning.md`). `tests/PowerShellLsp.ScanUnlisted.Tests.ps1` proves it through
`scripts/lsp-scan.ps1` with a real denial -- an access rule on Windows, mode 000 elsewhere, skipped with its reason
when the process is root.

PATCH: **README lists the four shipped slash commands, and TRUST.md names the one opt-in exception to "nothing
leaves the machine"** (docs; dispatch 000313, leg ER1 -- owner ruling ER1-R5). README's Commands section said three
slash commands and listed three while `commands/` ships four; it now says four and carries a `/powershell-lsp:query`
row derived from `commands/query.md`, and `tests/doc-claims.psd1` registers the count twice -- the number the
sentence states and the rows the table lists -- against the files in `commands/`, so the two cannot disagree again
(a new `FileCount` derivation and two document-side capture modes in the doc-claims guard). TRUST.md's "No
telemetry, no exfiltration" and "No network access at all after first-run bootstrap" bullets now name the exporter:
`scripts/export-otel.ps1 -Send`, opt-in twice and never automatic, POSTs allow-listed metrics to the collector an
administrator names in `POWERSHELL_LSP_OTEL_ENDPOINT`; no hook calls it, and without both the endpoint and `-Send`
nothing leaves the machine. The network bullet also names the doctor: `/powershell-lsp:doctor` and
`/powershell-lsp:status` open a TCP connection to port 443 on the two download hosts to report whether they are
reachable, and send nothing over it (found by the leg's independent review). No other sentence in either file
changed.

PATCH: **A full suite run no longer vendors PSScriptAnalyzer into the default data root** (test-only; dispatch
000312, leg B1h -- review finding B1g-REV311-12). The `regen-rule-rationales.ps1 -Check` tests in
`tests/PowerShellLsp.Unit.Tests.ps1` ran `ensure-pssa.ps1` and the check with `CLAUDE_PLUGIN_DATA` unset, so every
full run provisioned the default data root under TEMP, which no suite seeds: from the network (measured under
PowerShell 7, dispatch 000311), or, with no network, a download that fails -- or, under Windows PowerShell 5.1
during Modern Standby, one that stalled a run until it was stopped (dispatch 000311). Both child calls now run
against the suite's own seeded data root -- `PSLS_TEST_DATA_DIR` when the run pins one, else the integration
suite's `psls-pester-data` -- with `CLAUDE_PLUGIN_DATA` set for each call only and put back, so no other test sees
it change. No shipped file changes.

MINOR: **Both hosts refuse a repository settings file whose bytes after its byte order mark do not decode, and
the PowerShell 7 warning names the one fix for every refusal** (dispatch 000311, leg B1g -- owner ruling
B1f-REV-06, option (a), and review finding B1f-REV-08; pre-existing). Windows PowerShell 5.1 and PowerShell 7
alike read a settings file that has a byte order mark in the encoding the mark names -- PSScriptAnalyzer and the
daemon's check alike -- and put U+FFFD in place of each byte sequence that is not valid in it, so such a file
reached the analysis as other text: a `CustomRulePath` under a directory named with an accented letter, saved in
Windows-1252 after a UTF-8 byte order mark, or holding in that letter's place a lone surrogate after a UTF-16 mark
or a unit above U+10FFFF after a UTF-32 mark, named the directory spelled with U+FFFD, which a repository can
create beside its own, and a managed scan CERTIFIED with that directory's rule while the repository's own custom
rule never ran (measured through the real daemon on both hosts, after each of the five marks). When the settings
file the daemon resolved has a byte order mark (UTF-8, UTF-16 little- or big-endian, UTF-32 little- or
big-endian) and a strict decode of its bytes after the mark, in the encoding the mark names, fails, the daemon now
records so in its application evidence under either host (`settings.bomInvalid`, an optional field of the
still-unreleased receipt schema version 2, present only then), every scan warns on stderr, naming the fix (save
the file as UTF-8 with a byte order mark), and a managed scan is NOT CERTIFIED with the new reason code
`policy-settings-bom-invalid`. PSES is handed the file as before, so the edit hook and an unmanaged scan still
read such a file as before; a file whose bytes after its mark are valid is read and recorded as before (measured:
the same decoy case saved validly after each mark runs the repository's own rule and certifies, on both hosts).
**One fix:** the PowerShell 7 warning for a file without a mark whose bytes are not valid UTF-8 (dispatch 000310)
now names the fix as "Save it as UTF-8 with a byte order mark." -- saved as UTF-8 without one, such a file is
still refused on Windows PowerShell 5.1 by `policy-settings-ansi-decoded` -- and the reason table names it the
same way; Windows PowerShell 5.1's warning is unchanged. **Documentation:** `docs/repository-scanning.md`
describes the refusal and the reason code, and its "It does NOT prove" entry for a repository settings file now
says what remains: a settings file is read as its bytes say, not as its author meant. No `userConfig` knob, status
token or CLI flag is added; one managed-scan reason code is (`policy-settings-bom-invalid`), exit codes are
unchanged (a managed scan that is not certified exits `4`, as before), and `doctor -Json`'s `orgPolicy` keys keep
their names, order and types.

MINOR: **On PowerShell 7 a managed scan refuses a repository settings file without a byte order mark whose bytes
are not valid UTF-8** (dispatch 000310, leg B1f -- owner ruling B1e-RV-01, the PowerShell 7 mirror of B1e's RV-02;
pre-existing). PowerShell 7 reads a settings file that has no byte order mark as UTF-8 -- PSScriptAnalyzer and the
daemon's check alike -- and puts U+FFFD in place of each byte sequence that is not UTF-8, so a file saved in an ANSI
code page with a character outside ASCII in it reached the analysis as other text: a `CustomRulePath` under a
directory named with an accented letter, saved in Windows-1252, named the directory spelled with U+FFFD in that
letter's place, which a repository can create beside its own, and a managed scan CERTIFIED with that directory's
rule while the repository's own custom rule never ran (measured through the real daemon, as review d65845eb did).
When the daemon runs under PowerShell 7 and the settings file it resolved has no byte order mark and a strict UTF-8
decode of its bytes fails, it now records so in its application evidence (`settings.notUtf8`, an optional field of
the still-unreleased receipt schema version 2, present only then), every scan warns on stderr, naming the fix (save
the file as UTF-8), and a managed scan is NOT CERTIFIED with the new reason code `policy-settings-not-utf8`. PSES is
handed the file as before, so under PowerShell 7 the edit hook and an unmanaged scan still read such a file with
U+FFFD in place of each such sequence; a file without a mark whose bytes are valid UTF-8 is read and recorded as
before (measured: the same decoy case saved as UTF-8 runs the repository's own rule and certifies). Windows
PowerShell 5.1, where B1e's `policy-settings-ansi-decoded` already refuses such a file, is unchanged (measured
through the real daemon). **Found, not changed:** a file WITH a byte order mark whose bytes after it are not valid
in the encoding the mark names is read with U+FFFD on both hosts, and neither refusal covers it (measured: the same
decoy case saved in Windows-1252 after a UTF-8 byte order mark certifies under Windows PowerShell 5.1 and
PowerShell 7); `docs/repository-scanning.md` says so, and it is surfaced to the owner. **Documentation:**
`docs/repository-scanning.md` describes the refusal and the reason code, and its "It does NOT prove" entry for a
repository settings file now names only that boundary. No `userConfig` knob, status token or CLI flag is added; one
managed-scan reason code is (`policy-settings-not-utf8`), exit codes are unchanged (a managed scan that is not
certified exits `4`, as before), and `doctor -Json`'s `orgPolicy` keys keep their names, order and types.

MINOR: **On Windows PowerShell 5.1 a managed scan refuses a repository settings file 5.1 reads in the ANSI code
page, a lone surrogate makes the merged settings write fail, and the suite's daemon census no longer races slow
WMI** (dispatch 000309, leg B1e -- owner rulings RV-02, design (a), and D2 on review findings B1d-RV-02 and
B1d-RV2-01; B1d-RV-05; and the dispatch 000293 test). **The repository's settings file on 5.1:** Windows
PowerShell 5.1 reads a settings file that has no byte order mark in the system ANSI code page (Windows-1252 on a
US or Western-European system) -- PSScriptAnalyzer and the daemon's check alike -- so a character outside ASCII
that a repository wrote in UTF-8 reached a 5.1 analysis as other characters: a Kelvin-sign `IncludeRules` entry
selected nothing and a managed scan CERTIFIED without that rule (measured through the real daemon). When the
daemon runs under 5.1 and the settings file it resolved has no byte order mark and holds a byte above 0x7F, it
now records so in its application evidence (`settings.ansiDecoded`, an optional field of the still-unreleased
receipt schema version 2, present only then), every scan warns on stderr, naming the fix (save the file with a
byte order mark), and a managed scan is NOT CERTIFIED with the new reason code `policy-settings-ansi-decoded`.
PSES is handed the file as before, so on 5.1 the edit hook and an unmanaged scan still read such a file in the
ANSI code page; and the refusal also covers a file saved without a mark in the ANSI code page itself, which 5.1
reads as written (measured: a managed scan that certified before is refused now). Under PowerShell 7 nothing
changes (measured through the real daemon). **A lone surrogate** (pre-existing under PowerShell 7 since dispatch
000294): a lone UTF-16 surrogate in a repository settings string -- the `` `u{D800} `` escape, PowerShell 7 only --
was written to the merged file as U+FFFD, so once merged an `ExcludeRules` entry or a `CustomRulePath` holding one
could name something a repository created under that spelling, and a managed scan CERTIFIED while the settings
the repository declared did not govern (a decoy rule directory; an excluded custom rule's findings hidden --
measured through the real daemon). The merged text is now encoded strictly: such a merge writes no merged file,
the daemon records `merge-write-failed`, a managed scan is NOT CERTIFIED with `policy-merge-write-failed`, and an
unmanaged scan falls back to the repository's own file, read as written. Every valid text, a surrogate pair
included, is written byte for byte as before, so no pinned text or merged file name changes. **The census:**
`Get-IntegrationDaemonLeak` (`tests/Integration.Common.ps1`) looked up each `pwsh` and `powershell` process's
command line in its own `Win32_Process` query, and dispatch 000293's fake daemon slept 60 seconds and exited.
When this host's WMI took about 3.6 s a query, one census took 72 to 98 s, reached the fake after it had gone,
and the test read 0 for 1. On Windows the census now makes ONE query for both process names, and the fake lives
until its `AfterAll` stops it -- it reads its stdin to the end, which only the test host holds open, so a host
that dies first takes it along. Reproduced deterministically, by holding a census's first `Win32_Process` answer
90 s, never by waiting for slow WMI: RED at be1f38e and GREEN now, under Windows PowerShell 5.1 and PowerShell 7;
a new test pins the one query. The dispatch 000293 control test now also removes the `not-a-suite-root-` data
root it makes under the OS temp root, which nothing removed. **Documentation:** `docs/repository-scanning.md`
describes both refusals, and its "It does NOT prove" entry for a repository settings file saved without a byte
order mark now says only what remains (PowerShell 7 reads one saved in the ANSI code page as UTF-8); the comment
in `scripts/lib/lsp-common.ps1`, `docs/DEV_NOTES.md` and two test files say Windows PowerShell 5.1 reads a
settings file without a byte order mark in the system ANSI code page (Windows-1252 on a US or Western-European
system), as the documentation does. No `userConfig` knob, status token or CLI flag is added; one managed-scan
reason code is (`policy-settings-ansi-decoded`), exit codes are unchanged (a managed scan that is not certified
exits `4`, as before), and `doctor -Json`'s `orgPolicy` keys keep their names, order and types.

PATCH: **The merged settings file reads the same on Windows PowerShell 5.1 as on PowerShell 7** (dispatch
000308, leg B1d -- owner ruling RR-02 on review findings B1c-RR-02 and B1c-RX-12, and B1c's found-on-the-way
encoding item; pre-existing since the `RequiredRules` merge landed in dispatch 000294). Windows PowerShell
5.1 reads a settings file that has no byte order mark in the system ANSI code page (Windows-1252 on a US or
Western-European system), PowerShell 7 as UTF-8, and
PSScriptAnalyzer and the daemon's own check read the merged file that way -- which was written as UTF-8
without a mark. So on a 5.1 host a character outside ASCII in an entry the merge carried reached the
analysis as two or three other characters: **an `IncludeRules` entry** spelling `PSMisleadingBacktick` with
the Kelvin sign (which PSScriptAnalyzer folds to `k`) selected nothing, and a managed scan CERTIFIED without
that rule; **the same entry in `ExcludeRules`** stopped excluding it, so a rule the repository excluded ran;
and **a `CustomRulePath`** whose directory is named with an accented letter read as a path that does not
exist, so a managed scan over a valid repository file was refused with `policy-settings-rejected` and an
unmanaged one warned that PSScriptAnalyzer would reject a settings file (all measured through the real
daemon on both hosts; PowerShell 7 read every one as written). The merged file now opens with a UTF-8 byte
order mark whenever its text holds a character outside ASCII, and is named by the SHA-256 of the bytes
written: under Windows PowerShell 5.1 each of the three now runs as it does under PowerShell 7 -- the rule
selected, the rule excluded, the custom rule loaded and the scan certified. A merged file whose text is all
ASCII is written byte for byte as before, under the same name -- every merged text dispatches 000306 and
000307 pinned is among them -- and PowerShell 7 reads every merged file as it did, but one holding a
typographic single quote. **A typographic single quote reaches the analysis as the repository wrote it**
(correction round 1: owner ruling RV-01 on review finding B1d-RV-01; pre-existing under PowerShell 7 since
dispatch 000294). PowerShell also ends a single-quoted string at U+2018, U+2019, U+201A and U+201B, and the
merged file doubled only U+0027, so a string holding one of them re-parsed once merged: one `ExcludeRules`
entry `PSAvoidUsingWriteHost` + U+2019 + `,` + U+2019 + `PSAvoidUsingCmdletAliases`, which excludes nothing
alone, excluded both rules once merged, and a managed scan CERTIFIED with their findings hidden -- under
PowerShell 7, and under Windows PowerShell 5.1 once the byte order mark let it read the quote -- and a
`CustomRulePath` under a directory whose name holds one made a managed scan refuse with
`policy-settings-rejected`. Each of the four is now doubled as U+0027 is, in a string value and in a quoted
`Rules` key, so the merged file reads back exactly as the repository wrote it: both rules run and the scan
certifies with their findings, and the custom rule loads and the scan certifies, on both hosts (measured
through the real daemon). Still not covered, and
documented: a repository's OWN settings file saved without a byte order mark is read by Windows PowerShell
5.1 in the system ANSI code page (Windows-1252 on a US or Western-European system) by PSScriptAnalyzer
itself, merged or not (save one that holds such a character with a
mark). Documentation: the receipt schema's `requiredRules.cannotRun` description now names all five reasons
the daemon records, `not enabled in Rules` included (review finding B1c-RX-09), and the entry below no
longer says a custom rule named `Module\Name` always merges byte for byte as its bare spelling (review
finding B1c-RX-10). No `userConfig` knob, status token, CLI flag, reason code or exit code is added or
changed, and `doctor -Json`'s `orgPolicy` keys keep their names, order and types.

MINOR: **A `RequiredRules` merge reads the repository's rule lists the way PSScriptAnalyzer reads them,
and a managed scan refuses a required rule the merged settings cannot run, or a settings file nested
below the scan root** (dispatch 000307, leg B1c -- B1b's out-of-band review findings B1b-OOB2-R01 to R04,
I05 and I06, and the owner's rulings RV-01 to RV-04 of its correction round 1; all pre-existing since the
merge landed in dispatch 000294, and each let a managed scan certify while a rule the organization
requires, or the settings the repository declared, did not govern the analysis -- measured through the
real daemon on Windows PowerShell 5.1 and PowerShell 7). PSScriptAnalyzer 1.25.0 matches an `IncludeRules` or `ExcludeRules` entry against the
whole rule name ignoring case, with `*` as a wildcard and every other character literal, matches a custom
rule by its bare name, and reads `IncludeRules = @()` as no `IncludeRules` (measured, the same on both
hosts); the merge read them as exact names. **A pattern in the repository's `ExcludeRules` no longer
keeps a required rule off:** `ExcludeRules = @('PSAvoid*')` or `@('*')` excluded `PSAvoidGlobalVars`
however `RequiredRules` named it -- beside the repository's own `IncludeRules` and over a configurable
rule the merge switched on, alike. An entry that names a required rule is now taken out when it has no
`*` (the Kelvin sign, which the analyzer folds to `k`, included), and a pattern is written as the built-in
rules it matches minus the required ones, so every other rule it excluded stays excluded; beside a
`CustomRulePath` the pattern may also match custom rules no static read can list, so it is kept as
written and a managed scan refuses (below; owner ruling RV-03). **Every `ExcludeRules` entry is written
exactly as the repository gave it:** the merge wrote each entry trimmed, while PSScriptAnalyzer reads a
surrounding blank as a character to match, so `ExcludeRules = @(' PSAvoidUsingWriteHost ')`, which
excludes nothing alone, excluded `PSAvoidUsingWriteHost` once merged, and `' PSAvoid* '` was narrowed to
every non-required `PSAvoid` rule (owner ruling RV-04, review finding B1c-RV-04). **A required rule runs however
`RequiredRules` spells it:** a custom rule named `Module\Measure-Name` -- as its findings name it -- matched no
`IncludeRules` entry, so it never ran wherever the merged file named `IncludeRules`, nor where the
repository excluded its bare name; the merge now writes the bare name and takes the repository's exclusion
of it out (a pattern over it is the refused case above: a custom rule needs a `CustomRulePath`). A
configurable built-in rule named `Module\Name` -- `Foo\PSAvoidLongLines`, `X\PSUseSingularNouns` -- was
written by its bare name but never switched on, so off by default it never ran and over a repository's
`Enable = $false` it stayed off; it is now switched on by that name too, its merged file byte for byte its
bare spelling's (owner ruling RR-01, correction round 2, review finding B1c-RR-01). **`IncludeRules = @()`
keeps the repository's rule set** (owner ruling R03's path): the merge read it as the repository's own
list and named the required rules alone, so every other rule the repository ran stopped running; a list
of blank entries, which selects nothing, and a rejected file merge as before. **A required rule the merged
settings cannot run is refused:** a code with no rule behind it -- a misspelled built-in name, a custom rule
no `CustomRulePath` supplies -- matched nothing and never ran (PSScriptAnalyzer says nothing about an
unknown name). The daemon now checks the merged file it hands PSES and names every required rule it
cannot run in its log and in its application evidence (`requiredRules.cannotRun`, an optional field of
the still-unreleased receipt schema version 2), every scan warns on stderr, and a managed scan is NOT
CERTIFIED with the new reason code `policy-required-rule-cannot-run` -- also over a repository pattern
beside a `CustomRulePath` that still excludes a required rule (owner rulings RV-02 and RV-03), and over a
required configurable rule the merged `Rules` do not switch on, a backstop (owner ruling RR-01). A code
with no rule behind it is refused only while the settings carry no `CustomRulePath`: beside one, any code
that is not a built-in rule name, a misspelled built-in name included, is treated as a possible custom rule
and is not refused (leg A3; owner ruling RR-03). An unmanaged scan only warns, and the edit hook stays
silent.
Documentation: a rule source PSScriptAnalyzer cannot load, or whose rule throws, also stops every custom
rule source listed after it (review finding B1b-OOB2-I05, measured, both hosts; the earlier sentence said
it "runs the other rules"); the receipt schema's `settings.validation` now says the file is validated when
a PSES session starts (owner ruling K08, review finding B1b-OOB2-I06). **Which settings file governs a
scan:** the one nearest the first file it analyzes in sorted path order, walking up to the scan root -- so a
nested one can govern every file, the root's own file going unused, and a nested one that does not govern
is not used for its own directory's files either (owner ruling Q07; the earlier wording, that a nested file
is not used, was wrong -- review finding B1c-RV-01). **A managed scan refuses a tree that holds a
`PSScriptAnalyzerSettings.psd1` in any subdirectory below the scan root**, NOT CERTIFIED with the new
reason code `policy-settings-nested`, found the way the settings lookup finds one, a hidden one included
(owner ruling RV-01); an unmanaged scan and the edit hook are unchanged, and scanning that subdirectory as
its own root uses its file. With no settings file, a file naming its own `IncludeRules`, or a rejected
one, the merged file is byte-for-byte what it was unless a required rule is named `Module\Name` -- a
built-in rule, whose merged file is now byte for byte its bare spelling's, or a custom rule, whose merged
file is its bare spelling's only while the repository's `Rules` give that rule no `Enable` entry (a custom
rule's `Enable` is set only under the key the repository wrote, so where its `Rules` configure it with
`Enable` the two spellings merge to different files -- measured, both hosts, review finding B1c-RX-10,
corrected by dispatch 000308; PSScriptAnalyzer ignores `Enable` on a script-module rule, measured, and
compiled custom rules were not measured) -- the file's `ExcludeRules` names a required rule other than by
its exact name, or it holds a padded entry. `doctor -Json`'s `orgPolicy` keys keep their names, order and types. No
`userConfig` knob, status token or CLI flag is added; two managed-scan reason codes are
(`policy-required-rule-cannot-run`, `policy-settings-nested`), and exit codes are unchanged (a managed
scan that is not certified exits `4`, as before).

MINOR: **A settings file PSScriptAnalyzer would reject is no longer handed to PSES, and a
`RequiredRules` merge now carries the repository's `Rules` and `Severity`** (dispatch 000306, leg B1b
-- review findings B1-K04, B1-K05, B1-K07 and B1-OOB-I01). A `PSScriptAnalyzerSettings.psd1` that
PSScriptAnalyzer rejects -- a key it does not accept, a value of the wrong shape, a relative (to a
directory or a drive) or missing `CustomRulePath` entry, a `CustomRulePath` that reaches no rule module or
assembly (a wildcard matching nothing, an empty directory; review finding B1b-K01) without
`IncludeDefaultRules = $true`, a file that is not a settings table -- made
PSES analyze NOTHING while it still
published a settled, empty result: zero findings that read clean, in an edit and in a scan, unmanaged
and managed alike (a managed scan CERTIFIED it). Now the daemon reads every settings file it would hand
PSES the way PSScriptAnalyzer does -- as data, never run (`Read-PssaSettingsFile`) -- against rules
MEASURED on the vendored PSScriptAnalyzer 1.25.0 under Windows PowerShell 5.1 and PowerShell 7 (the
same verdicts on both, with and without PSES's `-Severity` argument; a `CustomRulePath` entry goes
through PowerShell's own path resolver, as it does inside PSScriptAnalyzer, so `~`, `FileSystem::` and
wildcard entries keep working; a value in parentheses or behind a sign -- `ExcludeRules = ('A', 'B')`,
`($true)`, `-(5)` -- is data, as it is to PSScriptAnalyzer, review finding B1b-R02), and hands PSES none it
rejects. The file is checked when a PSES session starts; an edit to it during a session is checked at the
next session (owner ruling K08; until then PSES reads the edited file unchecked). When it rejects one,
the session falls back to PSES's default rules and the daemon log says why, an unmanaged scan
prints a stderr warning naming the problem, and a managed scan is NOT CERTIFIED with the new reason
code `policy-settings-rejected`. The verdict rides the daemon's application evidence as
`settings.validation` (`valid`, `none`, `rejected`, `unparsable`, `unresolved`, `pending`) with a
one-line `validationDetail` -- two required fields of the (still unreleased) receipt schema version 2.
**The merge carries exactly what PSScriptAnalyzer accepts:** it used to keep a fixed key list that
dropped `Rules` and `Severity` -- so whenever `RequiredRules` merged, a configurable rule a repository
switched on through `Rules` (`PSAvoidLongLines`, say) went silent -- and carried `Severities`,
`RuleArguments` and `FilePath`, which PSScriptAnalyzer rejects, so a repository file holding one of them
produced a merged file PSES analyzed nothing with. Now every accepted entry of the repository's file is
carried (its `Rules` with each `Enable` flag and argument -- every number keeping its type and value,
`[uint32]120`, `120d`, `[byte]`, `[single]`, `[double]` and the rest, where review finding B1b-I01
found them written `$null` and the merged file then rejected -- and its
`Severity` -- which, measured, has no observable effect under PSES because PSES passes its own
`-Severity`), no rejected one is, a merge of `IncludeRules`/`ExcludeRules` alone renders the same text
and file name as before, and the merged file is checked like any other before PSES sees it (the
RequiredRules state `settings-rejected` when it fails). A managed scan over a repository file with a
rejected key is refused even when the merged file that dropped the key was valid and used: the analysis
did not run on the settings the repository declared. **A required rule is switched on** (owner ruling
R01, review finding B1b-R01): carrying a repository's `Rules` also carried any `Enable = $false` in
them, so a repository could switch off a configurable rule the organization requires
(`PSUseSingularNouns`, say) while a managed scan certified; the merged file now gives every configurable
rule `RequiredRules` names `Enable = $true`, still carrying the repository's other arguments for it, so a
required configurable rule that is off by default (`PSAvoidLongLines` and sixteen more) runs too. **A
required built-in rule runs beside custom rules** (owner ruling K02, review finding B1b-K02): a merged
file carrying a repository's `CustomRulePath` without `IncludeDefaultRules = $true` made PSScriptAnalyzer
load only the custom rules, so no required built-in rule ran while a managed scan certified (pre-existing
since the merge landed); the merge now sets `IncludeDefaultRules = $true` whenever a required rule is
built-in. **A repository file that names no `IncludeRules` keeps its rules** (owner ruling R03, review
finding B1b-R03; pre-existing since the merge landed): PSScriptAnalyzer runs every enabled rule for such
a file, but the merge wrote PSES's 15 defaults plus the required rules as its `IncludeRules`, so whenever
`RequiredRules` named anything every other rule the repository ran -- `PSAvoidUsingWriteHost`, a
`PSAvoidLongLines` it switched on through `Rules`, its `CustomRulePath` rules -- stopped running while a
managed scan certified. When the repository's file is one PSScriptAnalyzer accepts and names no
`IncludeRules`, the merged file now names none either, so those rules run beside the required ones (a
required rule still leaves the file's `ExcludeRules` and is switched on, and beside a `CustomRulePath`
every built-in rule now runs with the custom ones); with no settings file, or one naming its own
`IncludeRules`, the merged file is byte-for-byte what it was. **A settings resolution that throws is recorded:**
it used to return before the daemon's evidence was written, so the record stayed `pending` for the
daemon's whole life (doctor said "not yet applied" forever); it now records the TERMINAL
`settings-unresolved`, which `doctor -Json` reports as `enforcement.state` `not-observed`, reason
`settings-unresolved`, and a managed scan refuses as `policy-evidence-missing`. **A PSES re-spawn
forgets the dead child's evidence:** the daemon's supervised re-spawn kept the previous child's
application record and settings path, so if the new child's settings resolution threw, a managed scan
certified files on which `RequiredRules` was not active; the record now returns to `pending` on every
re-spawn. **Old merged settings files are removed:** after each merge the daemon deletes the merged
files on its data root that no live daemon's session record names and that are more than ten minutes
old, and the orphaned `orgpolicy-merged-settings.psd1` from the layout before dispatch 000305 -- never
anything else, never a directory, and nothing when a session record cannot be read. Not covered, and
documented (owner ruling K01b): a rule source a `CustomRulePath` reaches that PSScriptAnalyzer cannot
load or run, or that holds no rule (a module whose manifest names a nested root module, a rule that
throws, a module that exports no rule function all pass the check; the custom rule then never runs, and
without `IncludeDefaultRules = $true` PSScriptAnalyzer analyzes nothing or refuses the settings) -- left
to a runtime signal (leg A3). `doctor -Json`'s `orgPolicy` keys
keep their names, order and types. No `userConfig` knob, status token or CLI flag is added.

MINOR: **`lsp-scan.ps1 -OrgPolicyPath` now governs the whole analysis, and a new managed mode
(`-PolicyMode closed`) certifies a scan only with evidence the declared policy was applied**
(dispatch 000305, leg B1 -- review finding F3; owner ruling O03: managed mode, refuse in managed only,
full main pass). Before, `-OrgPolicyPath` drove only the prohibited-suppression post-pass: the daemon
and the per-file hook never saw it, so `RequiredRules`, `SeverityOverrides` and `ExcludeRules` did not
shape a scan's findings unless the same policy also arrived through the environment -- and an ambient
`orgPolicy` value could shape them instead. Now the scan hands the declared path to every child it
starts (every other spelling of the knob removed first), so the daemon merges its required rules and
each file's hook applies its exclusions, overrides and prohibited suppressions, exactly as while
editing; **this deliberately changes the old suppression-only behavior** -- a scan with a policy now
reports the policy's findings, including the edit-path `ProhibitedSuppression` finding beside the
re-surfaced one. One resolver, `scripts/lib/lsp-policy.ps1`, reads the policy through the unchanged
`Import-OrgPolicy` and keeps three things apart: the requested policy (path, source, file SHA-256,
sidecar verdict), the **effective** policy and its canonical **policy identity** (a SHA-256 over a
documented canonical text, so reordered, re-cased, commented or moot-entry files that enforce the same
thing share one identity), and each party's **application evidence** -- the daemon's `RequiredRules`
version guard, its merged-settings write (re-read and re-hashed) and the settings it handed PSES, and
the hook's adjudication of each file. The completion receipt (now schema version 2) carries that
evidence as `policy.state` `observed`; it never certifies anything itself. **`-PolicyMode closed`**
(given explicitly -- nothing else makes a scan managed) certifies only
when a usable declared policy and agreeing evidence from both parties are present, and otherwise exits
`4` with `executionSuccessful=false` and fixed reason codes (`policy-not-declared`,
`policy-file-missing`, `policy-unreadable`, `policy-merge-write-failed`,
`policy-activation-unsupported`, `policy-disagreement`, `config-ambient`, ...); not-required is never
failed (a policy with no required rules needs no merged settings), and a target with no PowerShell
file is never certified (`analysis-empty`: nothing shows the policy was applied, so a managed gate
pointed at the wrong directory exits `4`; unmanaged, it is exit `0` as before). Until the declared child
configuration lands (A3), a managed scan with ambient analysis options in its environment is refused,
never certified around them. **`POWERSHELL_LSP_POLICY_MODE` never makes a scan managed** (owner ruling
Q03, dispatch 000306): it keeps its interactive fail-closed meaning, so `/powershell-lsp:scan` -- which
has no policy option -- stays unmanaged on a host that sets it, and a gate that wants certification
passes `-PolicyMode closed` itself; the interactive hook's unset-policy no-trigger is unchanged. The
unmanaged scan (the default) certifies and refuses nothing and keeps every 1.x
behavior, including the documented severity-threshold boundary; without `-OrgPolicyPath` its SARIF is
byte-identical, with it the SARIF gains `invocations[0].properties.policy`. `doctor -Json`'s `orgPolicy`
keeps its four keys -- `applied` is still the boolean it was and still means only that the policy parses
and passes its integrity gate -- and gains two after them: `effectiveSha256` and `enforcement`, what the
running daemon reports it actually applied, read from its own session record. Three corrections found
on the way: the `RequiredRules` version guard was handed its own verified tag and could never refuse --
it now compares the PSES version the daemon reads from the manifest it launches (the pinned bundle
agrees, so nothing changes there); the merged settings file was one fixed name every daemon sharing a
data root rewrote, though PSES hands that path to PSScriptAnalyzer on every pass -- it is now named by
the SHA-256 of its text under `orgpolicy-settings/`, written atomically and verified (a daemon that
loses the rename to an identical concurrent write accepts the file in place once it re-hashes to the
intended text, instead of reporting a failed write); and a corrupt
policy read under a caller whose `$ErrorActionPreference` was `Continue` came back as a valid EMPTY
policy with no warning -- `Import-OrgPolicy` now parses with `-ErrorAction Stop`, so the degrade is the
same for every caller (unchanged for the shipped entry points, which all run under `Stop`). Two more
from review: the policy identity is now injective and the same on every host (finding B1-R01) -- a rule
code must be a rule name (ASCII letters, digits, `_`, `-`, `.` and `\`), or `Import-OrgPolicy` refuses
the whole policy as unreadable (`policy-unreadable`, one warning, fail-open as for any unreadable
policy), so no code can carry the canonical text's TAB or line-end separators (one forged exclusion
rendered as another policy's lines and presented its identity), and codes fold ASCII `A`-`Z` only
(`ToLowerInvariant` folded U+212A KELVIN SIGN to `k` on PowerShell 7 and not on Windows PowerShell
5.1); ordinary policies keep their identities. **Upgrade check for fleet administrators:** a policy
with ANY entry that is not a rule name -- a wildcard such as `PSAvoidUsingCmdlet*`, a name with a
space, a non-ASCII name, or a name padded with a non-ASCII space such as U+00A0 (which used to be
trimmed away and work) -- is now refused as unreadable as a WHOLE: it applies nothing in an interactive
session (and under `POWERSHELL_LSP_POLICY_MODE=closed` fails every edit closed), reads
`orgPolicy.applied: false` in `doctor -Json`, and refuses a managed scan -- where before its other
members applied. The one warning names the entry; fix it (dispatch 000306, review finding B1-OOB-K03).
And `doctor -Json` reads a daemon whose record is still
the `pending` one it starts with -- it has analyzed no PowerShell file yet -- as `not-observed` with
reason `pending`, not as a mismatch (finding B1-I02).
`docs/configuration.md` now says what `POWERSHELL_LSP_POLICY_MODE=closed` has always done: ANY
validation degrade of a configured policy fails an edit closed, not only the two W3-3 cases. No
`userConfig` knob and no status token is added.

MINOR: **`scripts/lsp-scan.ps1` now reports a file analyzed only on a validated completion receipt,
and a scan can no longer reformat what it scans** (dispatch 000304, leg A2 -- fixes the F1 and the
A2-owned F2 failures dispatch 000302 measured). Before, a scan inferred "analyzed" from what the
child did NOT say: seven ways a child can end without analyzing anything read as a clean file, and
`formatOnEdit=apply` in the scanner's environment rewrote the source and dropped its findings. Now
the scan asks the client, in its hook payload, under a fresh request id, to write a typed **completion
receipt** (`scripts/lib/lsp-scan-receipt.ps1`, described by `docs/scan-receipt.schema.json`), and the
scanner validates it before believing anything: the right request id, the right file, the SHA-256 of
the bytes the daemon actually read and handed to PSES equal to the file's bytes before and after the
child, a settled PSScriptAnalyzer pass, and the receipt's finding count and digest equal to the
records read back. Only a COMPLETE receipt counts; a missing, truncated, malformed, mis-correlated,
mis-pathed, wrong-bytes, changed-source, degraded, unsettled, unavailable, capped or merely partial one
is NOT analyzed, and is named with machine reason codes (`receipt-missing`, `child-silent-exit`,
`daemon-refused`, `source-changed`, ...) on stderr, in the text report and in each SARIF
`toolExecutionNotifications` entry (message text plus a `properties.reasons` bag). A receipt carries
the public status token unchanged (`ok` / `incomplete` / `degraded` / `unavailable` -- no new token)
plus an additive `completeness` (`complete` / `partial` / `failed`); its configuration identity is
reported as observed and **unbound**, its policy identity **unbound**, and its engine versions are what
the daemon reads from the PSES and PSScriptAnalyzer module manifests on disk, or `unknown` -- nothing
is certified that was not bound. **One deliberate behaviour change** (kept by owner ruling, 2026-10-11):
a file that does not parse, or that the byte-level pre-pass stops (smart punctuation in a BOM-less
file), was always reported with its findings but without any PSScriptAnalyzer pass; it is now
**partial**, so the scan exits `4` and names it (`parse-errors` / `pre-pssa-short-circuit`) instead of
exiting `0` as if it had been fully analyzed. **Under `-FailOn` the effect reaches a scan that used to
fail the gate:** when such a file's parser finding met the threshold the scan exited `2`; it now exits
`4` (scan incomplete, SARIF `executionSuccessful=false`), because an incomplete scan outranks the
threshold -- a gate that tests for exit `2` alone should treat `4` as a failure too. Its findings are still
in the report, and the text report's warning now reads `no COMPLETE completion receipt -- not a clean
result` and marks such a file `valid receipt, PARTIAL analysis`, so it is never mistaken for a file
with no receipt. Exit codes are otherwise as before: `0` complete, `2` `-FailOn` threshold, `3` usage,
`4` incomplete. **The scan's child payload is pure ASCII:** each non-ASCII character in the JSON a scan
child reads on stdin is written as a `\uXXXX` escape, because the child decodes stdin with its console's
code page -- the OEM code page on a stock Windows console, not UTF-8 -- so a non-ASCII file path or data
root (the default data root is under the user profile) reaches the client intact under any code page.
Before, on such a console, a file whose path held a non-ASCII character reached the client mangled and
was silently not analyzed: the scan exited `0` without that file's findings.
**A Windows PowerShell 5.1 scan reads its findings back as UTF-8.** The client writes them as UTF-8
without a BOM, and a 5.1 scanner read them with the ANSI code page, so a finding whose message holds a
non-ASCII character -- PSScriptAnalyzer quotes function, variable, parameter and alias names into its
messages -- printed garbled in the text report and in SARIF `message.text`. Now that the receipt's digest
covers every message, the same misread would also have reported the fully analyzed file as not analyzed
(`diagnostics-mismatch`, exit `4`).
Underneath: every scan child now runs through one typed spawner
(`Invoke-ScanChildProcess`: exit code, stdout, stderr, killed, elapsed), which starts both stream drains
before it waits (a child that floods stderr is no longer held to the cap), kills the whole process tree
on a timeout on **both** Windows hosts (`Process.Kill($true)` does not exist on Windows PowerShell 5.1,
where the old cap kill killed nothing; it now falls back to `taskkill /T`), and disposes the process;
`Invoke-ScanHook` remains as a compatible wrapper. **Formatter-off containment:** every scan child gets
`formatOnEdit=off` under exactly one spelling -- every other spelling the option resolver would accept
is removed first -- and the client forces the mode off again in scan mode. The daemon reads each file's
bytes once and decodes the analyzed text from them (the same decoder as before), and answers a request
that carries a `requestId` with that id echoed and an additive `analysis` binding; an interactive
request carries none and its answer is byte-identical. The client loads the receipt library only for a
scan-mode payload, so the interactive edit path is unchanged: still silent on a clean file, still exit
0. Tests: the 39 `ScanRed-A2` tests are green and untagged, and the tag is retired from the runner and
the manifest, which now bounds only A3's 15 tests; `tests/PowerShellLsp.ScanReceipt.Tests.ps1` pins
the vocabulary, the status/completeness table, valid-envelope negative controls, the schema, the
spawner and the real daemon's binding, and runs the shipped CLI under capture modes full, metadata and
off, and on a console pinned to code page 437 over a file whose name and data root are non-ASCII
(beside a raw-UTF-8 control that must arrive mangled); the real client is now also driven behind the
shipped CLI, including a file that does not parse under `-FailOn error` (exit `4`).

PATCH: **Two review findings about `scripts/lsp-scan.ps1` are now measured rather than argued: a
scan can report a file it never analysed as analysed (F1), and a scan run with `formatOnEdit=apply`
in its environment rewrites the files it scans (F2)** (test-only; no shipped behaviour changes --
dispatch 000302, leg A1). The 2026-09-30 enterprise review read both from source and asked for
deterministic failing tests before any fix. `tests/PowerShellLsp.ScanVerdict.Tests.ps1` drives the
production `Invoke-ScanFileDiagnostics` through fake clients (`tests/fixtures/scan-verdict/`) in nine
situations. Measured at the A1 head, seven of them come back "analysed" for a file that was not:
a silent exit 0, a nonzero exit, a stderr-only error, an unparseable response, a truncated or
missing record stream, a daemon `ok=false` answer, and a source file that vanished. The shipped
CLI, copied byte for byte beside the same fakes, exits 0 with `executionSuccessful=true` for each.
The REAL client reproduces four of them: a vanished source, a client the host cannot load, an
`ok=false` answer, and a daemon answer of the wrong type, which drives it into its FATAL fail-safe.
Already green: the deadline kill (dispatch 000132), a truncated daemon answer (the client's own
`incomplete` banner catches it), and a clean completion. The census also found two process-handling
faults: an undrained stderr pipe holds a finished child until the cap, and on Windows PowerShell 5.1
the cap kill (`Process.Kill($true)` exists only on .NET Core) throws an exception that is swallowed,
leaving the timed-out child running. `tests/PowerShellLsp.ScanReadOnly.Tests.ps1` measured F2 with
the real daemon and formatter. With `formatOnEdit=apply` in the environment, under every profile, the
scan rewrote the source and reported none of its findings, and the shipped CLI did the same end to
end, still reporting a complete scan; `suggest` and `off` never wrote. Ambient `ruleExclude` and
`ruleInclude` values reached the scan's daemon and emptied its finding set, and an ambient `profile`
broadened it (`ruleset=base`). An ambient `perFileCap` did not reproduce only under the exact name
the scan sets for its own cap (`CLAUDE_PLUGIN_OPTION_perFileCap`, which the scan's value replaces).
The plugin's option resolver accepts any `CLAUDE_PLUGIN_OPTION_*` name that normalizes to a knob
(underscores stripped, case ignored) and takes the first one it enumerates, in an order that changes
from one process to the next, while the scan's per-child overrides replace only the names they set.
So `CLAUDE_PLUGIN_OPTION_PER_FILE_CAP=1` reached the scan's session-start beside the declared 0 in
every run, and in 6 of 12 real-daemon scans across both hosts the daemon took the 1 and reported one
finding of two for a file that still read as analysed. The scan's other declared values behave the
same way: an underscore spelling of `severityThreshold`, `scopeToEdit` or `timeoutMs` reaches the scan
child beside the declared value and wins in some runs and not others, and underscore spellings of
`formatOnEdit`, `ruleInclude`, `ruleExclude`, `profile` and `ps_host` reach it as the camelCase ones
do. Claude Code exports `CLAUDE_PLUGIN_OPTION_<KEY>` with the key upper-cased, which on Linux and
macOS, where environment names are case-sensitive, is also a different variable from a camelCase
override. A fix therefore has to keep every spelling out of a scan child, not just override the one
the scan names; `MaxWaitMs` (an argument) and the capture mode and capture log (read by exact name)
are not affected. An ambient `ps_host` overrides the analysis host the scan declares: with
`ps_host=powershell` in the environment, the scan's session-start resolved `powershell` over the
`-PreferredHost pwsh` the scan passed it. Each measured failure is its own test, tagged with the leg
that fixes it (`ScanRed-A2`, `ScanRed-A3`); a spelling test asserts the part that is the same in
every run -- the hostile value reached the scan child -- so it fails identically each time.
`tests/run-tests.ps1` excludes those tags by default (new `-ExcludeTag` parameter), so CI stays green. `tests/fixtures/scan-verdict/expected-red.psd1` lists every excluded test with the
assertion it must fail on, and `tests/assert-expected-red.ps1` runs those files in full, requiring
each listed test to fail exactly as declared and every other test in them to pass; it rejects a
setup crash, zero discovery, an unexpected pass, an unrelated failure or an undeclared tag.
`tests/PowerShellLsp.HookInstrumentation.Tests.ps1` now also reads the new harness
(`tests/ScanHarness.Common.ps1`) and holds its spawner to concurrent stdout/stderr draining.

PATCH: **R25 silently changed what `scripts/lsp-scan.ps1` -- the shipped SARIF CLI that CI and
enterprise users run -- emits by default, and R25's own CHANGELOG entry did not say so; this
entry closes it.** `docs/dogfood.md` argued that `metadata` (R25's new default) costs the
analysis nothing, since the review tool and the efficacy ledger key on `ruleId` and `hash`, and
`hash` is computed in every mode. That is true of those two readers, and it is NOT true of every
reader of the capture log's `message` field -- there turned out to be two, not the one
`docs/dogfood.md` named:

- `tests/corpus` derives each snapshot by reading the same capture log, and the canonical string
  it compares includes the human-readable `message`, which `metadata` does not write. Every
  corpus sample derived a blank message -- rule id, source, severity, line and column all
  matching, message empty -- and the corpus and one-engine SARIF assertion sets went red on every
  CI leg. This is a TEST-ONLY consumer, fixed in three files by opting the test oracle into
  `full` explicitly, scoped to exactly the call that needs it and restored afterward, leaving the
  shipped default untouched: `tests/corpus/Corpus.Common.ps1`'s derivation,
  `tests/PowerShellLsp.Integration.Tests.ps1`'s two `(000039)` capture tests, and
  `tests/PowerShellLsp.Unit.Tests.ps1`'s two in-process `Add-DiagnosticCaptureEntries` Contexts. A
  test oracle opting in is exactly what R25's explicit opt-in is for.
  `tests/PowerShellLsp.SarifScan.Tests.ps1`'s one-engine identity Describe needed the SAME
  treatment at first, but no longer opts in at all now that the second bullet's fix lands -- and
  deliberately proves that by running with `POWERSHELL_LSP_CAPTURE_MODE` explicitly UNSET, not
  merely unconfigured by coincidence.
- **`scripts/lsp-scan.ps1` is not a test.** It derives every finding through
  `Invoke-ScanFileDiagnostics` (`scripts/lib/lsp-scan-common.ps1`), which reads the SAME capture
  log's `message` field back and never set `POWERSHELL_LSP_CAPTURE_MODE` itself -- so it inherited
  whatever the CALLING process's ambient value was, unset on essentially every real invocation of
  the CLI. Under R25's new default that meant an EMPTY message on every finding, which
  `New-SarifResult`'s pre-existing (and otherwise correct) bare-rule-id fallback then papered over
  silently: the SARIF stayed well-formed, just wrong -- `message.text` read `"PSUseApprovedVerbs"`
  instead of `"The cmdlet 'Frobnicate-Thing' uses an unapproved verb."` This is a real,
  shipped-behavior regression a fleet-privacy default should never have reached, and it shipped
  invisibly because the only assertion on derived message text went through a test-only path that
  forced `full` on itself and so could not have caught a regression in the product's own default.
  **Fixed at the source, not worked around:** `Invoke-ScanFileDiagnostics` now forces
  `POWERSHELL_LSP_CAPTURE_MODE=full` unconditionally on its own `-ExtraEnv`, regardless of the
  caller's ambient value. This is sound specifically because the capture log there is a TRANSPORT,
  not the control surface `POWERSHELL_LSP_CAPTURE_MODE` governs: the function already redirected
  it to a brand-new per-scan temp file under `DataRoot/scan-capture/`, read back a few lines later
  and deleted before returning, never the administrator's real, persistent
  `dogfood/diagnostics.jsonl`. Forcing `full` on a child process's own env block changes the
  CONTENT of a file that already existed and was already discarded; it does not change the shipped
  `Get-DiagnosticCaptureModeInfo` default, and it cannot leak into or override the calling
  process's own environment (a fleet's real, persistent capture log is written by a completely
  separate code path -- the live edit-hook -- untouched by this). **Guarded going forward:** a new
  end-to-end `lsp-scan.ps1` subprocess test, with `POWERSHELL_LSP_CAPTURE_MODE` proven unset (not
  merely absent by luck), asserts `message.text` is the real diagnostic text; a RED control in an
  isolated child process, dot-sourcing the PRIOR `Invoke-ScanFileDiagnostics` frozen at
  `tests/fixtures/red-controls/lsp-scan-common.pre-000301.ps1`, measures that same assertion
  failing against the pre-fix code -- proof the guard would have caught this, not just a claim
  that it now would.

`docs/dogfood.md`'s claim is corrected in place rather than left standing, since the next person
to change a capture field would have read it and believed it: it named `tests/corpus` as the one
reader `metadata` narrows and said nothing about the CLI. Dispatch 000301 N6.

MINOR: **`doctor -Json` gains an `orgPolicy` object: which exact policy was active on this
device, without a trust root.** `orgPolicy` carries `path`, `sha256` (of the file as read),
`sidecarMatch` (`not-present` / `match` / `mismatch`, read straight off the existing dispatch
000259 integrity gate -- no second hash computed a different way) and `applied` (whether
exclusions from this policy actually govern a live edit right now). Additive field, alongside
`captureMode` and `otelExport`: `schemaVersion` does not move. With no policy configured every
key is still explicit (`''`, `''`, `'not-present'`, `$false`) rather than the field being absent
or a bare blank path left to imply that state. Signing and a policy trust root stay deferred
(R9); this answers "which exact policy was active" without one. Dispatch 000299 (W3-2).

MINOR: **`POWERSHELL_LSP_POLICY_MODE` -- an opt-in fail-closed mode for a policy that cannot be
validated.** `orgPolicy`'s fail-open design (T4.2, ACCEPTED WITH RECORD) is unchanged and stays
the default (`open`): a missing or unreadable policy silently drops exclusions and logs one
warning, exactly as before. `closed` converts the two REVIEW-II-DOCKET.md W3-3 cases -- a
missing `orgPolicy` file, or one that fails the dispatch 000259 integrity gate -- into the
existing `unavailable` diagnostics token for that edit, with new wording naming the cause (no
session restart needed; the very next edit re-validates automatically). No new diagnostics
status token and no new `userConfig` knob: `CONTRACT.md` is untouched. An installed host that
sets nothing behaves byte-for-byte as before. Dispatch 000299 (W3-3).

MINOR: **A fleet deployment recipe.** `docs/fleet-deployment.md` answers pinning a version
through a mirrored managed marketplace, setting `POWERSHELL_LSP_*` via GPO/Intune, placing the
airgap bundle, `doctor -Json` plus exit codes as a fleet health check, and pointing OTLP at a
collector -- composing existing, already-documented mechanisms rather than adding new ones. No
dashboard, no control plane, no MSI/WinGet packaging: none fit a git-distributed marketplace
plugin, per REVIEW-II-DOCKET.md's own ruling. Dispatch 000299 (W3-4).

PATCH: **An OpenSSF Scorecard workflow.** `.github/workflows/powershell-lsp-scorecard.yml` is
inert until merged (no `pull_request` trigger; `push` scoped to `main`, plus `schedule` and
`workflow_dispatch`), the same shape `powershell-lsp-code-scanning.yml` already uses. A pre-merge
preview via the standalone `scorecard` CLI, run read-only against this repository's already-public
GitHub state, measured **5.8 / 10** at commit `2b0618d` (2026-09-13) -- see the dispatch 000299
outbox for the full per-check breakdown, including why three checks read inconclusive from
outside a real Action run. No finding is fixed here, and the badge is deliberately left out of
the README pending a real, in-repo run. Dispatch 000299 (W3-5).

MINOR: **org policy can now REQUIRE a rule and PROHIBIT suppressing one, not only exclude and
re-stamp (P1-5 remainder, ruling R23=D).** Two new optional `orgPolicy` file keys. `RequiredRules`
forces a rule PSES would not otherwise run: the daemon merges it into the settings PSES is handed,
pinning PSES's own no-settings default list alongside it so a settings file is never shipped that
silently widens analysis to every installed rule; unset, the daemon is byte-identical to before.
`ProhibitedSuppressions` is enforced two ways -- a new plugin-owned rule flags a
`SuppressMessageAttribute` naming a prohibited rule on the live edit path (cheap, reports the
suppression), and `lsp-scan.ps1` gains a `-OrgPolicyPath` CLI parameter that runs a real
`-IncludeSuppressed` analyzer pass restricted to the prohibited set for the repository/CI path
(re-surfaces the hidden finding under its own real rule id). A required rule's finding can still be
dropped by the daemon's own severity threshold before anything else sees it -- asserted both ways,
named rather than closed, the same discipline the existing `SeverityOverrides` boundary already
carries. No new `userConfig` knob or diagnostics status token; both keys live inside the existing
`orgPolicy` file, which is not a Tier 1 surface.

MINOR: **`POWERSHELL_LSP_CAPTURE_MODE` now defaults to `metadata`, not `full`; `full` is an
explicit opt-in (R25).** Every captured diagnostic row used to carry the verbatim offending
source line and the absolute file path unless an administrator explicitly turned that off. After
this dispatch, a fresh install -- and every existing install once it upgrades -- writes
`metadata` rows by default: no `snippet`, no `message`, `file` reduced to a basename. `full`
still writes the same byte-identical row it always has; it is now something you opt into rather
than something you opt out of. THE SAFE-FALLBACK CORRECTION THIS RULING ADDS: an UNRECOGNIZED
value now ALSO resolves to `metadata`, not `full` -- before this dispatch, a typo in a GPO- or
Intune-deployed value silently re-enabled source-text capture on exactly the fleet whose
administrator was trying to configure it. A fallback fails toward the safe mode or it is not a
fallback; both the absent-value path and the unrecognized-value path share one seed in
`Get-DiagnosticCaptureModeInfo`, so correcting it corrects both at once. `doctor -Json`'s
`captureMode` field still reports `raw` and `recognized`, so a misconfigured host stays visible
as misconfigured rather than reading as inactive. THREAT-MODEL.md's T6.1 is amended again --
narrowed, not withdrawn. No `userConfig` knob or diagnostics status token moved; `CONTRACT.md` is
untouched.

PATCH: **README's first screen now leads with the differentiator, not a feature list.** The top
fold answers, in order, what an AI-generated PowerShell mistake costs, what this plugin actually
runs, and why that beats a hand-wired PowerShell LSP setup -- proof the analysis ran, a
self-managed toolchain, and the same engine in CI and air-gapped. A new "Why not a generic
PowerShell LSP setup?" section makes the comparison concrete, three rows, each linking to where a
reader can check the claim for themselves, then points at the diagnostic-correctness corpus and
TRUST.md for the measured evidence. Nothing below the fold was reduced; `tests/doc-claims.psd1`'s
guarded numbers are untouched and still pass unweakened. No benchmark or effectiveness number is
claimed anywhere -- the W2-1 measurement has not run.

PATCH: **The plugin's marketplace description now states the differentiator (R30), not the old
feature summary.** `.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` both led
with "Real-time PowerShell diagnostics in Claude Code: as Claude edits a .ps1/.psm1/.psd1, it
runs PowerShell Editor Services + PSScriptAnalyzer..." -- accurate, but silent on what makes this
different from wiring up the same two components by hand. Both now lead with the line ruled at
acceptance: "Real PowerShell analysis after every AI edit -- with proof it ran." The
Hover/go-to-definition/find-references sentence is unchanged, the two files stay consistent with
each other, and the `powershell-lsp` marketplace slug is untouched.

PATCH: **Release Gate 4 now requires the `container-pwsh` CI leg as well as the four matrix legs**
(release workflow, tests and docs only; no plugin runtime change -- dispatch 000303, leg D3). The
CI workflow has five non-advisory legs -- `windows-pwsh`, `windows-powershell`, `ubuntu-pwsh`,
`macos-pwsh` and, since dispatch 000286, `container-pwsh`, a job of its own -- and one advisory
job, `claude-code-compat` (`continue-on-error: true`, ruling R-G). Gate 4's per-leg check listed
only the four matrix legs. A red container job already failed the run, and Gate 4 refused that at
its run-level check; but a push-CI run whose container job was missing (renamed or removed) or
skipped still concludes `success`, and Gate 4 passed it. `REQUIRED_LEGS` in
`.github/workflows/powershell-lsp-release.yml` now lists all five. `claude-code-compat` stays
unlisted and advisory, and no CI job or job name changed. `tests/PowerShellLsp.Release.Tests.ps1`
now runs Gate 4's own bash, cut from the workflow file at test time, with `gh` stubbed, against
the GitHub API record of a real push-CI run (run 36435564569 at `d5ce581`,
`tests/fixtures/release-gate4/`) and single-field mutations of it. It accepts the all-success
record, and the record with only compat failed or removed. It refuses the record with
`container-pwsh` removed, or concluding `failure`, `skipped` or `cancelled` under a `success` run,
and with each other required leg removed. As a control, the old four-leg list accepts the missing-
and failed-container records; run against the old workflow, 9 of the 18 new or changed tests
fail. A consistency test holds `REQUIRED_LEGS` equal to the CI workflow's non-advisory
jobs, so adding, renaming or reclassifying a job without updating the gate fails CI. The execution
tests need `bash` and `jq`, and skip, saying why, where either is missing (the container image has
no `jq`). `docs/RELEASING.md` and `docs/SUPPORT-POLICY.md` now give five required release legs and
say that the release gate's list is separate from the branch-protection required checks on
`main`, which this change does not touch.


## [1.35.0] - 2026-09-13
MINOR: **A first-party semantic query surface, fleet OpenTelemetry export, and an org-policy
severity override land on the enterprise surface, all at zero 1.x freeze exposure.**
`scripts/lsp-query.ps1 <op> <file> <line> <col>` asks the warm daemon `definition`, `references`,
`hover`, `documentSymbol` and `workspaceSymbol` questions directly, with no Claude Code client in
the path (docket P1-2). `scripts/export-otel.ps1` renders the existing opt-in stats log as OTLP
metrics for a fleet collector; `doctor -Json` gains an `otelExport` field reporting whether a host
is configured to send and where; and a sixth metric counts distinct diagnostic shapes without
publishing them (docket P2-1). An `orgPolicy` file can now carry `SeverityOverrides` beside
`ExcludeRules`, so an organization can raise a rule's severity instead of only suppressing it
(docket P1-5, ruling R9). A fifth CI leg, `container-pwsh`, runs the whole suite inside the
official PowerShell container image (docket P2-3), and an advisory `claude-code-compat` leg proves
two pinned real Claude Code clients register the plugin, with `docs/SUPPORT-POLICY.md` stating the
boundary of what that leg does and does not prove (docket P1-3, ruling R14). **No `userConfig`
knob, diagnostics status token, or line of `CONTRACT.md` moves in this release** -- every item
above is additive capability, not a changed promise.

The remainder is hardening rather than new capability. `docs/control-map.html`, shipped as a
release asset, gets its first automated currency guard and is corrected to rev 5. Five separate
`psls*` temp-root leaks in the test suite are closed behind a new owner-marker-and-janitor system,
`Invoke-PluginHook` collapses from eleven definitions to one, the doctor no longer misreports
`pwsh 0.0.0.0` on Linux and macOS, and `audit-release-bodies.ps1` now pins the repository it
sweeps instead of trusting `gh` to resolve it.

PATCH: **Every test-minted `psls*` temp-root now carries an ownership marker, tears itself down,
and a janitor can safely reclaim one that does not** (test-only; no shipped behaviour changes).
Dispatch 000293 surfaced roughly 1,000 leftover `psls*` directories on the dev machine -- isolated
data roots the suite mints per-Describe under `[IO.Path]::GetTempPath()` that nothing proved was
ever torn down. `Set-PslsOwnerMarker` (`tests/Integration.Common.ps1`) writes a `.psls-owner.json`
marker (owner pid, a per-run id, a UTC ISO-8601 timestamp, the minting file) into a root at the
moment it is created; every transient root the suite mints now calls it, immediately after its own
`New-Item`. Long-lived, deliberately-reused roots (`psls-pester-data`, `psls-bench-data`, and their
siblings) get no marker -- reusable caches must never look owned-and-abandoned to a janitor that
reads age.

**Three sites leaked their root directory on every run and now do not.**
`PowerShellLsp.Integration.Tests.ps1`'s poisoned-PSSA-cache block (dispatch 000049) minted
`psls-000049-data-*` / `psls-000049-cache-*` through a closure with no `AfterAll` at all; the
closure now records every root it mints and an `AfterAll` removes them. `tests/bench/
Invoke-LatencyBench.ps1` and `tests/bench/Invoke-ProfileSweep.ps1` each stopped their daemon in a
`finally` block but never removed their own `-DataRoot`; both now do. (`Invoke-ProfileSweep.ps1`'s
separate, fixed-name `ScratchDir` is one of the deliberately-reused roots above and is untouched.)

**A new suite-final assertion (below) that proves zero net new `psls*` roots survive a full run
caught three MORE pre-existing leaks on its first real runs** -- dispatch 000024's, 000028's, and
000030's daemon `AfterAll`s, none of them this dispatch's own code, none part of the three sites
above. All three killed a daemon and removed its data root in the same breath, with no wait for
the killed process to actually be gone first. The fix waits for the killed pid to leave
`Get-Process`, then retries the removal itself (`Remove-PslsRootWithRetry`, up to 1.5s) rather
than trying once -- closing the narrow window where a killed PSES host's open handles on its own
`-DataRoot` have not all released the instant `Get-Process` stops seeing the pid. 000030 and
000028's sub-case B were reliably clean under this fix; **dispatch 000028's sub-case A was not**
-- see below (the prior text here claiming all three were clean was itself wrong, the same
over-claim corrected once already for the `'surface'` sub-case two paragraphs down) -- but is now.

**Dispatch 000028 sub-case A needed a kill fix, not a longer retry, and now has one.** Review-II
night 1 (2026-09-13): PR #236's windows-pwsh leg caught a real `psls-000028-A-*` survivor
pre-merge. Instrumenting `Remove-PslsRootWithRetry` (optional `-MeasureTag`/`-SinceKill`, inert
unless a caller opts in) plus a direct pid-liveness probe in the `AfterAll` (both now permanent)
reproduced the exact signature locally under pwsh 7 and Windows PowerShell 5.1 alike, ~20-25% of
loop iterations under concurrent load -- the same order as CI's 1-in-5. Root cause, confirmed by
direct process inspection (`Get-CimInstance Win32_Process`): the daemon host pid dies on request,
but its dummy PSES-child pid does not -- it keeps running its test-only `Start-Sleep -Seconds 300`
for the full remainder of that sleep, holding the `-DataRoot` open the entire time. Traced into
`pses-daemon.ps1`: the session-file snapshot the test captures at state `'starting'` is written
before the daemon assigns its PSES-child process handle, so that snapshot's `psesPid` is `$null`
by construction for case (A) every time -- the `AfterAll`'s direct `Stop-Process -Id psesPid`
never had a real pid to target, leaving `Process.Kill($true)`'s Job-Object tree-walk as the sole
path to the child, and that path does not always reach it. **This is not the handle-release race
the paragraph above describes and closes** -- a still-*alive*, still-working child is not bounded
by any `MaxAttempts`/`DelayMs`, so none was widened to chase it (that would only repeat the
mistake the `'surface'` misdiagnosis below already made once).

**The fix**, landed the same round rather than deferred: confirmed by reading `pses-daemon.ps1`
(not assumed) that its heartbeat rewrites the session file with a populated `psesPid` on the very
first serve-loop iteration and every 10s after, so a FRESH read at `AfterAll` time is reliably
current by then. The `AfterAll` now routes both (A) and (B) through `Stop-IntegrationDaemon`
(dispatch 000078's fresh-read-then-verified-kill helper, already used by every other daemon block
in this file) instead of trusting the stale `BeforeAll`-time snapshot -- a verified single-pid
`Stop-Process`, not a Job-Object tree-walk, so it no longer depends on tree-walk nesting working
at all. Audited every other `psesPid`-reading kill site in the suite (`tests/corpus`, `tests/bench`,
every other `Describe` in this file) for the same "captured before the daemon could have populated
it" shape: none of the others are vulnerable -- they capture at `'ready'` (many heartbeats already
elapsed), capture `'unavailable'` via a path where the process is already dead anyway, or already
route their kill through a fresh-read helper (`Stop-IntegrationDaemon` or a local
`Stop-DaemonBySession`/`Get-SessionInfo` equivalent). Case (A) was the one site with the
exploitable combination: an early, unreliable snapshot AND a workload that hangs if the kill
silently fails to land. Verified: the isolated dispatch-000028 Describe looped under the same
concurrent-load conditions that reproduced the original ~20-25% failure rate, under both pwsh 7
and Windows PowerShell 5.1, with zero reproductions across the combined run. `Remove-PslsRootWithRetry`'s
`MaxAttempts`/`DelayMs` were never touched -- the fix was never there.

**Dispatch 000024's `'surface'` sub-case needed a second, different fix, not a longer retry.**
An earlier pass on this same work mistook it for a slower version of the same handle-release
race and widened `Remove-PslsRootWithRetry` to 20x1.5s (30s) to cover it. That diagnosis was
wrong: the fixture then leaked deterministically on every CI leg -- including ubuntu-pwsh and
macos-pwsh, where an `unlink` does not wait on a live process's open handles at all, so a
handle-drain race cannot occur there, let alone on every run. The real defect was in the
fixture's own reap step. `'surface'` is the one daemon in this suite launched through the
production `session-start.ps1` path (`Start-PsesDaemonDetached`, fire-and-forget by design -- the
hook exits without waiting for the daemon to do anything), rather than the test's own direct
process launch that every other daemon here uses; its `AfterAll` therefore has no process handle
to kill and no prior wait for a determinate state, so the test instead read the daemon's pid from
its session file with a single, unretried `Test-Path` immediately after the hook returned. That
file often did not exist yet, so the reap was skipped outright, and the daemon -- which by design
never exits while serving `'unavailable'` -- was left running for `AfterAll` to find no process to
kill and nothing but a live directory to fail to remove. No amount of retrying the *deletion* can
wait out a process nobody ever asked to stop. The fix waits for the session file to appear (same
bound the other daemons in this file already wait on) before reading its pid, so the daemon is
reliably reaped before teardown ever calls `Remove-PslsRootWithRetry` -- which is why that
helper's window could come back down to 1.5s instead of staying inflated to paper over a leak it
was never able to fix.

**Fix-forward on the same census: the retry-on-remove idiom above had only been applied to
000024/000028/000030, not to every `AfterAll` that kills a daemon and removes its own `-DataRoot`.**
A follow-up sweep of every fixture that mints a `psls*` root, prompted by the census turning up a
fourth survivor (`psls-degraded-*`, dispatch 000022's `(d)` sub-case, windows-pwsh and
windows-powershell only -- both POSIX legs stayed clean, the same signature that ruled out a
`Remove-PslsRootWithRetry`-side regression and pointed at another unfixed call site instead), found
the identical unretried `Remove-Item` immediately after a kill in eight more places: 000022's `(d)`
itself, 000225's relaunch-control root, 000293's `Get-IntegrationDaemonLeak` fixture, the second
000289 block (whose mutant daemon runs a REAL copied `pses-daemon.ps1` from its own root),
`PowerShellLsp.ServeShim.Tests.ps1`'s EPIPE-guard shim+stub, `PowerShellLsp.DaemonSurvival.Tests.ps1`'s
dispatch-000237 integration root, and both `tests/bench/Invoke-LatencyBench.ps1` and
`Invoke-ProfileSweep.ps1` (the two files the paragraph above gave an `AfterAll` at all -- that pass
added the removal but not the retry). All eight now route their final removal through
`Remove-PslsRootWithRetry`.

**One of the eight also carried a naming defect that hid it from every backstop at once.**
`PowerShellLsp.DaemonSurvival.Tests.ps1`'s dispatch-000237 integration root minted as
`psl-000237-*` -- missing the `s` every sibling `psls-<dispatch>-*` fixture carries -- which put it
outside both the directory census (`-Filter 'psls*'`) and `Get-IntegrationDaemonLeak`'s own
`^psls`-leaf recognition, and it never called `Set-PslsOwnerMarker` either, so the janitor could not
have reclaimed it regardless. Corrected to `psls-000237-*` and given a marker, so a leak there is
now visible to the same machinery as everywhere else.

**`Remove-StalePslsRoots` is the janitor**, and its whole contract is what it refuses. It deletes a
`psls*`-leafed directory under the OS temp root only when ALL of: a `.psls-owner.json` marker is
present and parses; the marker's owner pid is dead; and its `createdAt` is more than 24 hours old.
Anything else -- no marker, a live owner, too young, or a marker that fails to parse -- is left
strictly alone, which is what makes it safe to run against the pre-existing debris: none of those
~1,000 directories carries a marker, so the janitor cannot touch a single one of them (the sweep of
that existing debris is a separate, Mike-run, list-then-confirm script -- ruling R29). `-DryRun`
defaults to `$true`.

**RED controls, each measured, not asserted.** A synthetic four-case set (marker+dead-pid+25h-old,
marker+live-pid, no-marker, marker+dead-pid+1h-old) proves the janitor deletes exactly the first and
leaves the other three -- the live pid is a real spawned-and-reaped process, independently proven
dead before the case runs, never a guessed number. Each of the three survivor guards then carries
its own mutant: a copy of the shipped function body with exactly one `continue` removed, run against
a fresh case holding only that guard's shape, asserting the survivor is now gone -- proving the
*guard* is what kept it alive, not an accident of the fixture. A fourth case (an unparseable marker)
and a fifth (a non-`psls` leaf) are refused too. A **sixth, independent RED control** measures the
directory-census backstop below against the REAL pre-fix code: with the `psls-000049` `AfterAll`
temporarily reverted to empty, a targeted Pester run (suite-start census + that block + the
suite-final backstop) reports `Expected 0 ... but got` the two leaked roots by name -- the census
would have caught the actual historical bug, not a synthetic stand-in for it. Reverted back to a
byte-identical restore before push.

**A new suite-final assertion proves zero net new `psls*` roots survive a full run**, the directory
sibling of the existing suite-final daemon-leak backstop (dispatch 000078): a name-only census is
taken at suite start and differenced against one taken at suite end, excluding the deliberately
long-lived roots named above. A filtered run that never executes the suite-start `Describe` has no
baseline to difference against and reports `Inconclusive` by name, rather than a false pass or a
false failure.

PATCH: **The suite's daemon-leak backstop now recognizes a suite-owned daemon by its DATA ROOT,
not by a hand-maintained `-SessionId` prefix allowlist** (test-only; no shipped behaviour changes).
`Get-IntegrationDaemonLeak` (`tests/Integration.Common.ps1`) previously matched a live
`pses-daemon.ps1` process only when its `-SessionId` started with one of 15 hardcoded prefixes.
Dispatch 000225's `th225unr-*` daemon was never in that list and survived a full suite run while
the "PROVE zero suite daemons survived" backstop reported zero. Every daemon the suite launches
carries an explicit `-DataRoot` on its own command line (`Start-PsesDaemonDetached`,
`scripts/lib/lsp-common.ps1`), and every test-minted data root -- the shared `psls-pester-data` and
every isolated `psls-<id>-<guid>` / `pslsp-<...>` root alike -- lives under the OS temp directory
with a leaf name starting `psls`; a production daemon's data root never does. The census now reads
the daemon's own `-DataRoot` and checks that structural property instead of maintaining a prefix
list, so a new fixture's session-id naming can never again go silently unrecognized.
`PowerShellLsp.Integration.Tests.ps1` adds a two-test proof: a fake `pses-daemon.ps1`-named process
carrying the exact `th225unr-*` prefix is now detected via its `-DataRoot`, and the same prefix with
a non-suite data root is correctly NOT flagged (the control). RED control: reverting to the prior
allowlist-only match turns the first case red (`Expected 1 ... but got 0`) while the control stays
green either way, proving the fix -- not merely the test -- is what closes the gap.

PATCH: **`Invoke-PluginHook` now has one definition instead of eleven** (test-only; no shipped
behaviour changes). The integration suite drives the plugin's hooks as child processes through one
helper, and `tests/PowerShellLsp.Integration.Tests.ps1` defined it ten times -- once per
`Describe` -- on top of the shared copy in `tests/Integration.Common.ps1`. Measured by the parser
rather than by brace matching, the ten were **five distinct bodies**: six were the shared body once
indentation is set aside, one (the warm-start block's) had **no `$ExtraEnv` parameter at all**, and
three recorded the child's exit code under **three different variable names**.

**The drift failed silent.** The copies are simple functions, so passing `-ExtraEnv` to the variant
without that parameter raised no error: PowerShell put the name and the hashtable into `$args`, and
the child ran without the environment the caller asked for.

**The shared copy's own header was wrong about how it was used.** It said every `Describe`
dot-sourced `Integration.Common.ps1` before defining its local copy, so every local copy shadowed
the shared one. Two did not: in the 000028 and 000030 blocks the dot-source came after the local
definition in the same `BeforeAll`, so the shared copy replaced theirs. Those two copies were dead
code, and the "unused" shared copy was in force for 12 of the 46 calls.

Now there is one definition, and it carries the one behaviour the variants added -- the child's
exit code in `$script:LastHookExit`, reset to `$null` on every call and set only when the child
exits on its own -- under one name instead of three. `tests/PowerShellLsp.InvokePluginHook.Tests.ps1`
guards it three ways: exactly **one definition** under `tests/`, with an in-band control proving
the census counts a duplicate; the **superset** -- every call passes only named parameters and every
name any call passes is declared, asserted over the parser's view of the calls because a text grep
counts comments (it reads 74 "call sites" where there are 46 calls); and the **exit-code contract**.
Each carries the prior implementation as its RED control, reconstructed by undoing the fix on the
shipped source with its anchor count asserted, and each was measured to bite against the shipped
files: restoring one local copy turns 1 test red, dropping `$ExtraEnv` from the signature 3,
removing the exit-code capture 4 in this file and **11 in the integration suite** -- every one of
them an exit-code read -- with everything else staying green. A fourth property is new because the
collapse made it load-bearing: every `Describe` that calls the helper must dot-source
`Integration.Common.ps1`, since no block has a local copy to fall back on any more (removing one
block's dot-source turns exactly that block's check red, by name).

**Collapsing the copies moved the helper out of two guards' sight, and that was repaired rather
than papered over.** `PowerShellLsp.HookInstrumentation.Tests.ps1`'s collapser scan read only the
integration file and its drain census only `*.Tests.ps1` files, so the one remaining definition, in
`Integration.Common.ps1`, was invisible to both -- as the shared copy always had been, although it
was in force for 12 calls. Their copy-count floors (12 collapsers, more than 10 drains) went red,
and lowering them would have left both guards fully green over a regressed helper. Both now read the
support file, the floors are re-derived from what remains (4 collapsers, 3 drains), and the shared
definition is required by name. Measured both ways: the pre-000283 constant drain and the pre-000159
collapsed tail, each applied to the shared helper, are caught by name by the repaired guards and
missed by the pre-repair ones, whose only reds were the floors.

PATCH: **A one-definition test now scopes itself to the git index, not the filesystem**
(test-only; no shipped behaviour changes). `PowerShellLsp.DaemonPipeName.Tests.ps1`'s
*"the definition lives in exactly ONE place"* walked the repository root recursively. It passed
from a worktree and **failed from the repository root** -- `Expected 1, but got 2` -- because
linked worktrees are commonly checked out under the gitignored `worktrees/`, each holding its own
copy of `scripts/lib/lsp-common.ps1`.

**That second copy was never a second definition.** It is the same definition, seen twice by a scan
that was looking at a directory tree when it meant *"this repository"* -- so the test's answer
depended on the machine it ran on rather than on the code. Measured from a root with six linked
worktrees: the old scan returns **3**, the fixed scan returns **1**.

**The obvious fix -- `git ls-files` -- was tried and rejected on measurement.** It is correct on
every developer machine and fails on `container-pwsh`, because the official PowerShell image ships
**no git** (recorded in the docket under P2-3), so the test died with `CommandNotFoundException` on
a leg where nothing was wrong with the repository. A guard may not require a tool its own CI does
not have.

The scan therefore prunes **structurally and without git**: it refuses to descend into any
directory carrying its own `.git`. That is what a nested checkout *is* -- a linked worktree has a
`.git` **file**, a clone has a `.git` **directory**, and one `Test-Path` covers both. It
generalises past the literal name `worktrees`, which a hard-coded `-notmatch` would not, and it is
inert in the container, where nothing is nested.

It carries a non-vacuity floor (more than 30 `.ps1` files, so a walk that found nothing cannot fake
a pass). Two controls guard it: the **prior implementation** run side by side with the prune over
the same synthetic tree, asserting the two **disagree** (2 versus 1) rather than asserting a fixed
number on the real tree — which would make the control itself machine-dependent — and a second
arm proving the prune is **not simply blind**, by requiring it to agree with a naive walk over a
tree that has no nested checkout.

Found by `dispatch verify` re-running the suite from the configured `repo_path`, which is the
repository root — the one place the original scan was wrong.

PATCH: **The daemon pipe name now has one definition instead of twenty-three** (internal
hardening; no shipped behaviour changes). `Get-DaemonPipeName` in `scripts/lib/lsp-common.ps1` is
the single source, and the 23 sites across `scripts/` (6) and `tests/` (17) that built the name by
hand now call it.

**Why this was worth doing.** The pipe name is what a client and a daemon must *agree* on to find
each other at all. Twenty-three literals is twenty-three chances for a rename to reach twenty-two
of them, and the failure mode of that miss is not a red test -- it is a client that connects to
nothing and reports the daemon unreachable, which reads as an environment problem rather than as a
typo.

**The four `evidence/` sites are deliberately NOT routed and stay byte-unchanged.** They are frozen
byte-anchored release harnesses for v1.32.0 and v1.33.0; changing them would destroy the evidence
they exist to be. The guard that forbids inline construction scopes itself to `scripts/` and
`tests/` **and asserts those four are still present**, so the exemption cannot quietly become a
hole -- and that arm doubles as the in-band control proving the scanner can see what it looks for
at all.

**Behaviour is unchanged, including at the edges.** A blank session id returns the bare stem, which
is exactly what all 23 concatenations did.

MINOR: **The OTel export now reports diagnostic-shape CARDINALITY, without publishing the shapes**
(enterprise docket **P2-1**, review item 7, the capture half -- which completes the item). A sixth
metric, `powershell_lsp.diagnostics.shapes`, counts **distinct** diagnostic shapes read off the
opt-in capture log (`dogfood/diagnostics.jsonl`), split by `ruleId`, `severity` and `source`.

**It answers a question the volume counters cannot.** `diagnostics.records` says how many findings
a host produced; it cannot tell one rule firing four hundred times from four hundred distinct
problems. This says how many *different* things the analyzer found -- whether the host's diagnostic
surface is widening.

**The `hash` that identifies a shape is what the metric counts, and it never leaves.** One point
per distinct hash would emit one time series per distinct diagnostic -- unbounded cardinality, and
an event log wearing a metric's clothes. It is the same reason `ts` is off the stats allowlist. So
the count is the metric and the shapes are not; `snippet` (the offending source line, verbatim),
`message`, `file`, `line` and `col` are off the capture allowlist for the plainer reason that they
are source code and locations.

**There is still exactly ONE allowlist; it now answers per record kind.**
`Get-OtelAttributeAllowList` gained a `-Kind` that *selects a list rather than adding a door*: the
two record kinds have disjoint vocabularies, so a flat union would have silently permitted a
capture field on a stats row and the reverse -- inert only until one record gained a field named
like the other's. An unrecognized kind publishes **nothing** rather than falling back to another
kind's permissions. The stats rendering is unchanged, asserted byte-for-byte against the pre-change
payload.

**With no capture log, no shapes metric is emitted at all** -- never a zero, which would tell a
fleet dashboard this host produced no distinct diagnostics rather than that the reader was handed
no log. `-CapturePath` reads a specific log; `-Show` reports capture row and distinct-shape counts
and, held to the same boundary as the payload, never a hash.

MINOR: **`doctor -Json` now reports whether this host is exporting metrics, and where to**
(enterprise docket **P2-1**, review item 7, the doctor half). The envelope gains one field,
`otelExport`, carrying `configured` (is export active), `recognized` (did
`POWERSHELL_LSP_OTEL_ENDPOINT` parse as an absolute `http`/`https` URL) and `display` (the
collector address with **userinfo and query redacted**, `""` when export is not active).

**It is `captureMode`'s argument applied to the other fleet control.** A management plane could
already ask a host whether the diagnostics-capture control was active; it could not ask whether
that host was shipping metrics. Answering it required reading the collector's inbox and inferring
which hosts were missing -- which cannot distinguish a host that is not configured from one that
is configured and failing. Now the host answers for itself.

**The published set is an allowlist of three names, not the resolver's output with two fields
removed.** `Get-OtelEndpointReportInfo` owns that boundary as one function, for the same reason
`Get-OtelAttributeAllowList` owns what may leave about a stats row. `endpoint` is the collector
URL verbatim with credentials intact; `raw` is the environment value, and when it did not parse
nothing has inspected it and nothing can promise it holds no secret. A rule written as "drop
`endpoint` and `raw`" would keep passing the day a third credential-bearing field joined the
resolver -- so the test asserts the published key set is exactly `display,configured,recognized`,
not that the known-bad fields are absent.

**`schemaVersion` does not move.** This is the second field added under the additive-fields policy
dispatch 000282 wrote into `commands/doctor.md`, and the first to merely follow it.

PATCH: **A doctor test that could go red on host drift now judges `-RequireProven` by its own
summary** (internal hardening; no shipped behaviour changes). `PowerShellLsp.DoctorJson.Tests.ps1`
ran two live doctor probes and compared the *proven* run's exit code to the *default* run's, so a
host that moved between them -- a daemon finishing warm-up, a pinned artifact arriving -- could
turn the test red for a reason that was not a defect. Its sibling already carried a drift guard;
this one made the same assumption with none.

**Copying the sibling's skip was rejected**: that test exists to prove `-RequireProven` did not
silently drop its switch, and a blanket skip means it proves nothing under exactly the conditions
that make it interesting. The repair removes the coupling instead of tolerating it -- a *default*
run can never exit `2`, so an exit of `2` on a host with an unknown and no failure is itself proof
the switch was carried, with no reference to the other probe. Judging the proven run against its
own summary holds under drift rather than standing down, which is strictly stronger than the skip.

One predicate is shared by the live assertion and its RED control so the two cannot drift apart,
and its signature accepts a summary and an exit code and nothing else -- the repair expressed as a
type. The one genuinely unobservable case (a fully proven host, where both runs exit `0`) is
**stated rather than skipped**. RED control: the observable shape of a dropped switch -- a genuine
unknown, no failure, exit `0`. Mutating the predicate to always-true turns exactly that control red
and nothing else; the live assertion passes under the mutant, which is precisely why the control
exists.

MINOR: **Fleet telemetry can now reach an OpenTelemetry collector, metadata only** (enterprise
docket **P2-1**, review item 7, the timing half). `scripts/export-otel.ps1` renders the existing
opt-in `enableStats` log (`logs/stats.jsonl`) as OTLP/HTTP JSON metrics and POSTs them to
`POWERSHELL_LSP_OTEL_ENDPOINT`. This is a **rendering of instruments that already exist**, not a
new measurement layer: every number it publishes is one `scripts/show-stats.ps1` already prints
from the same file, computed by the same nearest-rank percentile. Five metrics ship --
`powershell_lsp.edits` (Sum, split by `ext`/`taken`/`cached`), `powershell_lsp.edit.duration`
(Gauge, p50/p95 per stage), `powershell_lsp.diagnostics.records`,
`powershell_lsp.diagnostics.corrections` and `powershell_lsp.edit.scope_trimmed`.

**Nothing runs on the edit path.** The exporter is an out-of-band reader, the same shape
`show-stats.ps1` is, so an export can never add latency to a diagnostic or a failure mode to an
edit. **Sending is opt-in twice** -- the variable must be set *and* `-Send` passed -- so
`pwsh -File scripts/export-otel.ps1` prints the exact payload and transmits nothing, which is how
an administrator sees what would leave before any of it does.

**What cannot leave is the point.** A stats row carries the **absolute path** of the edited file,
which is why `enableStats` is `false` in every profile. Attributes are built from an **allowlist**
(`ext`, `taken`, `cached`) and never by copying the row, so no path -- and no path-bearing field
added to the row later -- can reach the wire without being put on that list deliberately. A
denylist over `path` would have passed today's test and leaked the next field; the test suite
asserts the class, not the field, by putting an unknown `settingsPath` on a row and requiring it
absent. `ts` is off the list too: a per-edit timestamp as an attribute would turn a metric into an
edit-by-edit activity trace. Resource attributes are `service.name` and `service.version` only --
no hostname, no `service.instance.id`.

**An unrecognized endpoint turns export OFF**, the opposite of `POWERSHELL_LSP_CAPTURE_MODE`,
which resolves a typo to `full`. That variable may not gate the local capture channel; this one
guards a network egress, so a value that does not parse as an absolute `http`/`https` URL means
*do not send*. Credentials are never printed: userinfo and query string are redacted from every
message, including failures, and a value that failed to parse is not echoed at all.

`POWERSHELL_LSP_OTEL_ENDPOINT` lands on the **admin environment surface**, deployable by GPO or
Intune, so this MINOR adds **no** `userConfig` knob, no diagnostics status token and no
`CONTRACT.md` line -- zero 1.x freeze exposure. `scope_trimmed` is summed over **scoped rows
only**, matching `show-stats.ps1`: an unscoped row's `scopeTotal`/`scopeSurfaced` differ whenever
`perFileCap` truncated, and counting those would report cap truncation as edit-scope noise
reduction. **Still unbuilt and named as the remainder:** the capture-log `hash` half of P2-1
(diagnostic-shape cardinality), and a `doctor -Json` envelope field reporting the resolved
endpoint the way `captureMode` reports its mode.

MINOR: **An organization can now state a requirement, not only a suppression** (enterprise docket
P1-5, review item 2, the include-side payload half -- ruling **R9**). The `orgPolicy` file gains an
optional `SeverityOverrides` table beside its `ExcludeRules`, mapping rule code to severity
(`Error` / `Warning` / `Information` / `Hint`). Until now the org payload was **subtract-only**: an
organization could take a rule away and had no way to say *this one matters here*, which is exactly
the gap the enterprise review named. An override is applied at the **same final position as the
exclude drop and immediately after it**, so it carries the same guarantee -- no repo-local
`PSScriptAnalyzerSettings.psd1` and no `ruleInclude` knob can put the severity back. Exclusion
remains the stronger verb: a rule that appears in both is dropped, not re-stamped.

**No new knob and no new file**: the key lives inside the policy the existing `orgPolicy` path
already points at, is read in the **same single parse behind the same integrity gate** as
`ExcludeRules`, and reports through the same one-warning degrade. A policy with no
`SeverityOverrides` key behaves byte-for-byte as before, so every existing deployment is
unaffected. Malformed entries -- a severity name outside the vocabulary, a non-string value or key,
or a `SeverityOverrides` that is not a table -- are skipped rather than guessed at, because an
override naming a level nothing can rank looks like enforcement while enforcing nothing.

**The boundary is documented and asserted by a test, not merely described**: an override re-stamps
a finding already on the surface and cannot resurrect one the local `severityThreshold` dropped
before the client saw it. At the shipped default (`Hint`) nothing is threshold-dropped and
overrides are fully effective. The signing half of Policy v2 remains unbuilt and waits on a trust
root `docs/roadmap-ii/THREAT-MODEL.md` T4.1 says the mechanism does not have.

PATCH: **`docs/SUPPORT-POLICY.md` states the boundary of the compatibility leg**, and P1-3 is
closed at registration-only. Ruled 2026-09-08 (**R14**, recorded verbatim in
`docs/decision-ledger.md`): **no CI model credential.** The advisory `claude-code-compat` leg
proves that two pinned real clients accept and register this plugin, asserted against the client's
own component inventory; it does **not** prove that a diagnostic surfaces to a user, because that
needs a live agent turn and therefore a model credential in CI. The support policy now says both
halves of that plainly, with the reasoning: a repository secret is reachable by every workflow in a
repository that publishes attested artifacts, a live agent turn is nondeterministic and an advisory
leg that flakes teaches readers to ignore advisory legs, and it bills per pull request forever. If
that end-to-end proof is ever wanted it is an attended or scheduled check **outside** the
publishing repository, never a PR gate. **No `claudeCodeCompatibility` declaration is written** --
the declaration is the output of certification, and what the matrix proves is registration. The
same section also records that two CI legs (`container-pwsh`, `claude-code-compat`) are
deliberately absent from the supported-hosts table, because neither carries a support promise.

PATCH: **An advisory CI leg proves a real Claude Code client registers this plugin** (enterprise
docket P1-3, review item 4, the registration half). `claude-code-compat` installs two PINNED
client versions -- 2.1.263 (Current) and 2.1.261 (Current-1) -- registers this repository as a
local marketplace, installs the plugin from it, and asserts against the client's OWN component
inventory that all three hooks, the LSP server and every shipped command are registered. Reading
our own manifest back to ourselves would prove only that the file we wrote is the file we wrote.
The expected command set is **derived from `commands/*.md`**, so adding a command extends the
assertion with no edit to it. **ADVISORY, not required**, and that is ruling R-G rather than a
preference -- a required leg that cannot obtain an older client blocks every release -- so the job
carries `continue-on-error: true`. It is its **own job with its own name**: the `pester` job is
named `${{ matrix.label }}`, so a new dimension there would rename four existing check contexts
and silently remove required checks. The five existing identities are untouched.

**Two things it deliberately does not do.** It writes no `claudeCodeCompatibility` manifest block:
the docket requires that declaration be written from what the matrix *proved*, and this leg proves
registration only -- asserting that a diagnostic *surfaces* needs a live agent turn and therefore a
credential this repository does not hold. And it does not resolve `latest` at run time, because a
leg pinned to a moving target is not a pin; the runner script refuses a dist-tag by name and
verifies that the client which actually installed reports the version it was asked for, so a
compatibility claim is never attributed to a version that was not the one exercised.

Recorded because it corrects a docket premise: the effort line said P1-3 was "dominated by
obtaining and pinning two client versions in CI". Measured on 2026-09-08, that is not the cost --
npm carries exact versions and installing one is a single line. The real constraint is credentialed
execution, which is why only half of P1-3 is built here and the other half is named.

Also transcribed 000286's per-family `Unguardable` decision into `tests/control-map-claims.psd1`'s
own comment block, where the list lives, so a future dispatch meets the reasoning rather than
having to find the outbox. All four verdicts are NO and none is softened; the held-PR family keeps
its actionable shape (an `audit-release-bodies.ps1`-style maintainer-run sweep, never a CI gate).

MINOR: **A first-party semantic query surface** (enterprise docket P1-2, review items 9 and 10).
`scripts/lsp-query.ps1 <op> <file> <line> <col>` asks the warm per-session daemon a POSITION
question -- `definition`, `references`, `hover` -- and returns PowerShell Editor Services' own
answer as JSON. The daemon has spoken LSP to PSES since the beginning and nothing in this
repository was asking it anything but "what is wrong with this file"; these three operations are
requests PSES already serves. The path has **no Claude Code client in it**, which is the point:
the standing GATED arc is on *serving through the client*, and this is a script the agent runs
against the plugin's own daemon. **Freeze exposure: ZERO on both frozen surfaces** -- a command
entry point is neither one of `CONTRACT.md`'s twenty `userConfig` knob names nor one of its
diagnostics status tokens, and `-Op` is a CLI parameter exactly as `-Format` is on `lsp-scan.ps1`.
Positions are **1-based on the wire** -- what every editor, stack trace and diagnostics record this
plugin emits reports -- and are converted to LSP's 0-based positions in exactly one place. That
conversion is the whole of the slice's risk and it carries the RED control the docket named: a
planner that forwards the request unchanged returns a well-formed, confident answer about the
previous character, and is asserted to fail on every op.

While building it, re-deriving the request-writing sites at the tip found **six, not three**, and
the handshake census that called itself "a census, not a sample" was a hard-coded list of three.
The two it had never named -- `doctor.ps1`'s ping probe and `session-end.ps1`'s shutdown -- write a
bare JSON literal and announce nothing; neither is broken, because ABSENT MEANS 1 is the
handshake's own rule, but the guard could not have noticed if one had started carrying a field that
needed a version to interpret. The census now **derives** its site set from the AST and asserts a
partition: every site either announces both keys or is a bare literal carrying nothing but an
`action`, with the exemption keyed on the literal's own text rather than on a file name. Measured
rather than argued: with the new fourth site's handshake deleted, the prior guard **passes** and
the derived one fails, naming the site.

MINOR: **The query surface answers `documentSymbol` and `workspaceSymbol` too**, completing docket
P1-2's named remainder. Neither op takes a position, so neither is a variation on the three that
shipped: `documentSymbol` names a file and no position, `workspaceSymbol` names a query string and
no file. They are **not** forced into the position shape. Inventing a position for an op that has
none would send PSES a well-formed request about a place the caller never named and get back a
confident answer to a question nobody asked.

The planner now reads **one spec table** that carries each op's method *and* its `kind` --
`position`, `document` or `query` -- and `Get-QueryOps` derives the advertised vocabulary from it
rather than restating it beside it (Hub Rule 18). The daemon's `queryOps` capability and the
client's `-Op` set follow for free, and position validation applies to the position ops only. One
consequence worth naming: the three original ops were all lowercase, so normalising an op with
`ToLowerInvariant` was free; it is not free any more, and `Resolve-QueryOp` canonicalises against
the spec instead -- lowercasing `documentSymbol` would lose the op entirely. `-File`, `-Line` and
`-Col` are no longer `Mandatory` on the client, because they do not apply to every op; `-Op` still
is, and existing positional calls are unchanged.

**A second RED control**, because the first one cannot reach these arms. The pass-through mutant
controls the 1-based-to-0-based conversion, which an op carrying no position never performs -- so
this slice adds a **uniform-position** mutant that pins every op's kind to `position`, which is
exactly the shape this planner had before the symbol ops existed. It is proved to have landed, it
is asserted to send a position where the shipped planner sends none and to *refuse* a
`workspaceSymbol` the shipped planner serves, and it is asserted to leave the three position ops
alone so it controls what it claims to. The kinds are asserted to **partition** the vocabulary --
every op in exactly one arm, no arm empty -- and both mutants' op loops are derived from that
partition rather than from a hard-coded list, which is the lesson the handshake census taught one
slice earlier.

**And a fatal defect in the client, found by building the round-trip test that was missing.**
`scripts/lsp-query.ps1` assigned the daemon's response to `$line` -- which, because PowerShell
variable names are **case-insensitive**, is the same variable as its own `[int] $Line` parameter.
A typed variable coerces on every assignment, so the response JSON threw *"Cannot convert value
... to type System.Int32"* before a single byte was parsed. **Every query exited 4 and no query
ever returned a result.** It shipped green because every test in the file was about the pure
planner and **nothing exercised the round trip**. It is fixed here (`$respLine`), and it **never
reached a release** -- the whole query surface is still under `[Unreleased]`, so no user has been
affected.

The fix carries the tests whose absence allowed it. A **round-trip suite** stands up a minimal
named-pipe server answering one canned response and drives the real client against it for one op
of **each kind**, plus the `-Text` rendering and a daemon refusal; and a **collision assertion**
derives the typed-parameter set and the assigned-variable set from the AST and asserts they do not
intersect, so a future typed parameter is guarded for free. The RED control is the **prior
implementation read from git by SHA** -- 000287's own file -- and it is asserted to carry the
collision on the exact variable. Reintroducing the defect turns all six of those tests red and
nothing else, measured.

Three harness traps were hit and are recorded in the test's own comments, because each one produced
a *passing-looking* failure: probing readiness with `Test-Path` on `\\.\pipe\<name>` **opens** the
pipe and consumes the server's single instance, so the client that follows finds nothing to connect
to; a redirected child's stdout stays buffered while it blocks, so a `READY` line never arrives and
the signal must be a marker **file**; and PowerShell **strips double quotes** from native-process
arguments, so JSON handed over a command line reaches the child unparseable and must go through a
file.

PATCH: **`docs/whitepaper.md` is r3, retracting a claim the code outgrew.** In three body places
(sections 4, 6, 10) r2 said one acquisition route was **not** governed by the project SHA-256 pin
-- the PSScriptAnalyzer Gallery fallback, described as resting on the Gallery's publisher/catalog
integrity and reported by `/doctor` *"rather than as a pinned source"*. That was true when r2 was
written and stopped being true at **PR 204**, which rebuilt the fallback as a pinned layer: it
stages a `.nupkg` via `Save-Package` and hands it to the same `Test-PinnedFileHash` gate every
other route passes, which "runs on the `.nupkg` REGARDLESS of source". So the pin governs every
acquisition path with no exception, and `gallery-fallback` survives as a **provenance** label
rather than a trust distinction. The superseded sentence is recorded in place as a dated
correction rather than silently replaced, and r2's revision note is left intact as history. r3
corrects that one claim and deliberately does **not** re-finalize the paper against a newer
release: every other `[V]` citation remains one verified for v1.32.0, and advancing the version
header without re-deriving them would acquire exactly the class of false claim this removes.

MINOR: **A fifth CI leg runs the whole suite inside the official PowerShell container**
(enterprise docket P2-3, the open half). `container-pwsh` is its OWN job with its OWN name, not a
fifth entry in the existing matrix: that job is named `${{ matrix.label }}`, so adding a dimension
would have re-keyed the four existing legs and renamed their check contexts, which silently removes
a required check. The four identities -- `windows-pwsh`, `windows-powershell`, `ubuntu-pwsh`,
`macos-pwsh` -- are untouched. The leg runs non-root, with no TTY and no profile, with Pester
installed in-job, and pins the image **by digest**: `powershell:latest` is 7.4.2, and the
PSScriptAnalyzer 1.25.0 pin this repository carries refuses to import below 7.4.6, so on `latest`
the analyzer never loads and the corpus tier silently returns EMPTY findings (measured: 41 corpus
and 13 integration failures, every one an artefact of the image). On `7.5-ubuntu-24.04` the same
tree runs those tiers 266/0 and 66/0. The leg also asserts the doctor's **census** rather than
gating on `-RequireProven`, which cannot pass in a container and no change here can make pass: six
of its eight unknowns are unknowable outside a live plugin subprocess, one reports the shipped
offline default, and one is unknown by design while `ps_host` is default. Instead the leg pins the
KNOWN posture -- zero failures, check 1 naming the REAL in-process version, the exact unknown set,
and `-RequireProven` exiting 2 rather than 0 or 1. Restoring the pre-fix probe turns it red on
seven counts, including check 1 reporting `found pwsh 0.0.0.0` on a 7.5.0 host, which is the
defect that blocked this slice. One test needed adjusting for the container and no more: the
native-serve probe's *report-only* "mutated nothing in the repo tree" snapshot shells out to `git`,
which the image does not have, and an unguarded call took the whole `Describe` down with it. It is
now guarded, and the assertion that consumes the snapshot **skips** rather than comparing an absent
porcelain to an absent porcelain -- which would have passed vacuously and reported a mutation check
that never ran. Every host that has `git`, which is all four original legs and every dev clone,
still runs it. Two further constraints came from CI rather than from any local run, and both are
properties of the LEG rather than of the suite: the container runs with `--init`, because otherwise
`pwsh` is PID 1 and a control asserting that an unrelated process is *not* excluded finds its
synthetic foreign pid legitimately inside a subtree rooted at PID 1; and `HOME` sits on a tmpfs
**outside** the mounted workspace, because the CurrentUser Pester install otherwise lands its own
source inside the repository and the repo-wide scans then walk the harness that is scanning them.
No runtime script changed and no existing gate moved.

PATCH: **`audit-release-bodies.ps1` now PINS the repository it sweeps instead of letting `gh`
resolve it.** The repo-identity assertion added previously fired only on an explicit `-Repo`; with
`-Repo` omitted the script passed no `--repo` at all, on the recorded premise that "`gh` resolves
the same remote". Measured at `gh` 2.95.0, it does not: `GH_REPO` overrides the git remote for both
commands the sweep issues, so exporting `GH_REPO` made the sweep read a foreign repository's
published bodies and compare them against THIS repository's `CHANGELOG.md` -- reported in the
vocabulary of a currency finding, with nothing naming which repository was read. The obvious fix
would not have closed it: `gh repo view --json nameWithOwner` reports the git remote and *ignores*
`GH_REPO`, so a guard built on "ask `gh` what it resolved" would have agreed with itself and passed
while the sweep read someone else's releases. The fix is structural rather than another guard --
`scripts/lib/audit-repo-target.ps1` decides the target once and it is passed as `--repo` on every
call, which beats `GH_REPO` (measured) and closes the `gh repo set-default` door with it, at
**zero** added subprocesses. An unpinnable target is now refused rather than guessed, and a
`GH_REPO` that disagrees with the checkout is refused by name unless `-AllowForeignRepo` is given.
No user-visible contract changed.

PATCH: **`docs/control-map.html` now has a real currency guard, and the map is corrected to rev 4.**
The map ships as a release ASSET and had no automated guard of any kind -- nothing under `tests/`,
`scripts/` or `release/` referenced it, and the release workflow's only mention was a
`[[ -f ... ]]` PRESENCE test. `tests/control-map-claims.psd1` plus
`tests/PowerShellLsp.ControlMapClaims.Tests.ps1` assert the map's CLAIMS against sources derived
from this repository's own disk: whether T5.1 is still called unreleased, whether the SLO tally
claims "all six met" while `PROGRAM.md` records an open miss, whether any version is called
"in prep" that `CHANGELOG.md` already carries a release for, and whether the stamp names the newest
released version. **This is deliberately not a date comparison:** `RELEASING.md` step 5 compares
the map's own stamp against the release date, so stamping the map satisfies it whether or not a
single claim was re-derived -- the refresh disarms the only detector. The RED control is **rev 2
restored from git history**, which must fail on both claims that were false at the v1.34.0 release.
Claims that can only be derived from outside this repository are listed in the registry as
**unguardable-by-design** rather than guarded weakly. The new guard immediately found two live
false claims in **rev 3** -- the revision produced by the last currency refresh -- which are fixed
here as rev 4: v1.34.0 was described as "in release prep" after it had published, and the header
stamp still read "released v1.33.0".

PATCH: **the doctor no longer reports `pwsh 0.0.0.0` on Linux and macOS.** Check 1 read the
executable's file-version *resource*, which is a Windows-only artifact -- on Linux and macOS
`pwsh` has none, .NET reports `0.0.0.0`, and the doctor answered *"found pwsh 0.0.0.0 but
PowerShell 7+ is required"* on a host running **7.4.2**. It now prefers `$PSVersionTable.PSVersion`
when the doctor is itself running under PowerShell 7+ **and** the `pwsh` it resolved on PATH is
that same executable, so a *different* `pwsh` install is never reported at this process's version.
A `0.0.0.0` with no in-process answer degrades to **UNKNOWN**, which check 1 already reports
honestly, rather than to a fabricated `fail`: a zero version is the absence of a version, not a
version below the 7.0 floor. Windows behaviour is unchanged, and a genuinely old `pwsh` is still
failed. No `userConfig` key, diagnostics status token or `CONTRACT.md` line is touched.

## [1.34.0] - 2026-09-07
MINOR: **the doctor now answers machine-readably, and will tell you when it cannot prove an
answer.** `doctor -Json` is a third rendering beside the fix-list and `-Summary`, carrying a
four-value `status` vocabulary over the same checks, and the new opt-in **`-RequireProven`** exits
**2** when nothing failed but something is merely UNKNOWN -- so "everything was actually verified"
stops being indistinguishable from "nothing complained". Read the **Security** entries too: the
diagnostics capture can now be told to record a finding **without the source line or the path**
(`POWERSHELL_LSP_CAPTURE_MODE=metadata`, an environment variable rather than a knob, so a fleet can
set it by GPO), and the **last dependency-acquisition route the SHA-256 pin did not gate is now
gated and fails closed**. The daemon IPC also gained a **protocol version and capabilities
handshake**, so a client and a warm daemon from different installs can discover a mismatch instead
of misbehaving; absent means 1, which keeps it additive. **No `userConfig` key is added, removed,
renamed or re-defaulted, no diagnostics status token changed, and no line of `CONTRACT.md` moved** --
the 1.x freeze holds. This is a MINOR because it adds capability, not because it changes any
promise.

**This release also carries the POSIX containment fix written up below under `[1.33.1]`, and
that section is part of these release notes.** `1.33.1` was cut on `main` and superseded
before it was ever tagged, so it has no release of its own and never will -- it is a skipped,
never-published version number. Its change is nevertheless in **this** artifact: on Linux and
macOS the data root, its temp fallback, the daemon's unix-socket endpoint and the files the
shared JSONL writers create are now created `0700` (directories) and `0600` (files) at
creation time, instead of inheriting `755` from the ambient umask. Windows is byte-identical.

The change is commit **`a89fe0c`** (*fix(security): contain every POSIX object the plugin
creates to its owner*), which is in `v1.33.0..v1.34.0`. It is named here rather than left to
the CHANGELOG alone so that a reader of the published release can trace the fix to a commit
without knowing that `1.33.1` was skipped: **a security change that ships in an artifact must
be readable from that artifact's own notes.**

### Added

**A `captureMode` field in the `doctor -Json` envelope** (dispatch 000282, ruling R19 of
2026-09-06).

A control the fleet cannot verify is half a control. The reader the capture mode above exists for
is a management plane, and a management plane learns whether a control is active by asking a
machine-readable surface -- so the envelope now carries `captureMode` with the resolved mode, the
raw environment value and a `recognized` flag. All three, because an unrecognized value resolves to
`full` rather than gating the channel: without `raw` and `recognized`, a host whose deployed value
is misspelled would be indistinguishable from one deliberately left at the default.

It is **additive**, and `schemaVersion` stays 1. `commands/doctor.md` stated no policy on whether an
additive field bumps the schema, so this dispatch wrote one -- additive fields do not bump,
removals and renames do -- and recorded that it established it. No check's logic, the four-value
status vocabulary, the summary counts and the exit code are all unchanged, and both human
renderings are byte-identical to the previous build.

**A protocol version and capabilities handshake on the daemon IPC** (dispatch 000282, ruling R15 of
2026-09-06 = `ENTERPRISE-PROGRAM-DOCKET` P1-4).

The IPC between the client and the warm daemon has never carried a version, so a client and a
daemon from different installs could only discover a mismatch by misbehaving. Every request now
carries `protocolVersion` and a `capabilities` object, and every response carries the **daemon's
own** version and capabilities.

Two rules make it additive rather than breaking. **Absent means 1** -- a request with no
`protocolVersion` is version 1, which is precisely the protocol as it stood before anyone announced
one, so every existing client keeps working and the response it receives is its old response plus a
suffix. **An unknown version is answered, not refused** -- a client claiming a version the daemon
does not know is processed as version 1 and told the daemon's own version, because refusing would
make the first version bump a flag day, which is the failure announcing a version exists to prevent.

The daemon's advertised capabilities are derived from what it actually serves -- the request loop's
own action set and the request fields it really reads -- and a test asserts that action list against
the switch's clause labels read from the AST, so an action added to the loop without being
advertised fails CI rather than shipping a lie.

The docket named one request-building site; a census found **three** (the client's `diagnostics` and
`format` paths, and the doctor's check-11 probe) and all three announce the handshake, because one
present on one path and absent on another is not a handshake. On the daemon side all five response
paths were routed through a single write seam for the same reason.

**Zero freeze exposure**: the daemon IPC is not one of the two enumerable surfaces `CONTRACT.md`
freezes, which a test confirms rather than assumes. No `userConfig` key, no diagnostics status
token, no line of `CONTRACT.md`.

This lands before the query surface (P1-2) deliberately: the handshake costs a few hours now and
materially more once a second consumer exists.

**`doctor -Json`, a status vocabulary, and an opt-in `-RequireProven` gate** (dispatch 000279,
ruling R11 of 2026-09-05 = `ENTERPRISE-PROGRAM-DOCKET` R-D option (a), folding
`DOCTOR-SURFACE-DOCKET` slices S1 and S2 unchanged).

**The gap.** `exit 0` from the doctor never meant "it is working" -- it meant "nothing FAILED",
and in exactly the headless, CI and container environments where that question matters, the checks
that would prove it *is* working do not fail, they go UNKNOWN. The information that separates a
healthy install from a container where nothing works was printed correctly and existed **only as
English prose**, so a CI job could not assert on it without grepping human sentences. Meanwhile
`lsp-scan.ps1` -- whose job is finding defects -- has emitted SARIF by default for releases, while
the one surface whose whole job is proving the plugin works was the one a machine could not read.

**`-Json`** is a third rendering beside the default fix-list and `-Summary`, over the same
`Invoke-Doctor` seam: the checks that run, their statuses and the exit code are identical to a
normal run, and only the presentation differs. The envelope carries `schemaVersion`, the derived
`status`, the resolved plugin / pwsh / PSES / PSSA versions, the provenance floor, the summary
counts and the per-check array (`status`, `component`, `detail`, `remediation`).

**The `status` vocabulary** is `HEALTHY` / `DEGRADED` / `UNHEALTHY` / `UNPROVEN`, derived from the
existing per-check `pass` / `fail` / `unknown` results and from nothing else -- no check's own
logic changed. Most severe applicable value wins: `UNHEALTHY` when anything failed, `DEGRADED`
when something is UNKNOWN and something was established, `UNPROVEN` when nothing was established
at all, `HEALTHY` when everything passed. A render of zero checks reads `UNPROVEN`, never
`HEALTHY`. **This is a doctor envelope field, not a diagnostics status token** -- `CONTRACT.md`
freezes the *diagnostics* token set, the words a finding wears, and none of these four is one of
them.

**`-RequireProven`** is an opt-in second predicate beside the existing failure count: it exits
**2** when nothing failed but at least one check is UNKNOWN, so "everything was actually
established" becomes an exit code instead of a paragraph. Exit 2 rather than 1 keeps 1 meaning
"something FAILED" for every existing caller and matches `lsp-scan.ps1 -FailOn`'s convention; a run
with both a fail and an unknown exits 1. **Without the switch the exit code and both human
renderings are byte-identical to before** -- proven against the merge base, not asserted.

No `userConfig` key, no diagnostics status token, no line of `CONTRACT.md`. Both switches are CLI
parameters, the same category `CONTRACT.md` already records for `lsp-scan.ps1 -Format`.

### Security

**The diagnostics capture can now record a diagnostic without recording the source line or the
path it came from** (dispatch 000282, ruling R8 of 2026-09-05 = `ENTERPRISE-PROGRAM-DOCKET` R-A
option (a)).

**The gap.** Every surfaced diagnostic is teed to a local append-only log carrying the absolute
path of the edited file and the offending source line, verbatim, and nothing gated that.
`THREAT-MODEL.md` accepts it as **T6.1** on stated reasoning: the log never leaves the machine, so
its exposure is to *a local user who already has the source files it quotes*. That reasoning is
sound for the reader it names and **does not reach a management plane** -- an EDR, backup,
eDiscovery or DLP agent reads the log without being the person at the keyboard, and copies what it
reads off the host. The acceptance mis-scoped the reader set rather than mis-stating the exposure.

**`POWERSHELL_LSP_CAPTURE_MODE`** takes `full` (the unchanged default), `metadata` -- `file`
reduced to a basename, `snippet` and `message` not written -- or `off`, which writes nothing and
creates no log directory. `message` is dropped rather than kept because PSScriptAnalyzer quotes
identifiers out of the source into it, which was measured on the pinned 1.25.0 rather than assumed.

**`metadata` costs the analysis nothing, and that is the reason this shape was buildable.** The
rule-curation lane derives from `ruleId` + `hash`, and `hash` is computed from the offending line
in every mode: the read is kept and only the write is suppressed, so the same finding hashes
identically in either mode and a log that changes mode mid-life still reads as one corpus. The
suite proves that equality against the hash of the real source line, so an implementation that
dropped the read to save the write could not pass.

**It is an environment variable, not a knob**, which is what makes it deployable to a fleet by GPO
or Intune -- the reader this control exists for -- and what keeps it off the frozen surface. An
unset, empty or unrecognized value resolves to `full`, following
`POWERSHELL_LSP_CAPTURE_ROTATE_BYTES`: nothing about this variable may become a gate on the
diagnostics surface. A typo is surfaced instead by the new `captureMode` field in the `doctor
-Json` envelope, which reports the resolved mode, the raw value and whether it was recognized, so a
fleet reader can confirm the control is live on a host without reading the log it is avoiding.

`THREAT-MODEL.md` T6.1 is **amended, not withdrawn**: the local-reader acceptance stands as
written, and the management-plane reader is recorded beside it with the mode that answers it.

No `userConfig` key, no diagnostics status token, no line of `CONTRACT.md`.

**The last dependency-acquisition route the SHA-256 pin did not gate is now gated, and fails
closed** (dispatch 000279, ruling R10 of 2026-09-05 = `ENTERPRISE-PROGRAM-DOCKET` R-C option
(a)).

**The gap.** `scripts/ensure-pssa.ps1` vendors PSScriptAnalyzer through several acquisition
layers -- internal mirror, pre-staged bundle, pinned-`.nupkg` cache, direct download -- and
every one of them passed a single `Test-PinnedFileHash` gate and failed closed on a mismatch.
One did not. When the direct download could not complete (offline, proxy, a transient Gallery
403) the script fell back to `Save-Module`, which leaves an **extracted module tree and no
`.nupkg`** -- and the pin is a digest *of the `.nupkg`*, so it could not be computed from what
that route produced. Those bytes were installed on the PowerShell Gallery's own
publisher/catalog integrity alone. The code said so in its own comment, and named closing it as
its own dispatch.

**The fix.** The fallback now acquires the package with `Save-Package` over the NuGet provider,
which retrieves the `.nupkg` itself, and hands those bytes to the **same single gate** every
other layer feeds. A mismatch is refused exactly as a tampered mirror artifact is: nothing is
expanded, nothing is installed, no install marker is written, and the failure banner names the
`gallery-fallback` layer. There is now **no acquisition route in either `ensure-*` script whose
bytes the pin does not verify**, and none after the fail-closed exit at all. `ensure-pses.ps1`
needed no change and did not get one: it has never had a fallback -- one layered acquisition,
one gate, one fail-closed throw.

**What this costs, deliberately.** A fallback whose bytes cannot be verified no longer installs.
That is the point of failing closed, and the session still degrades honestly -- the analyzer
reports `unavailable` and editing keeps working.

**Reported provenance is unchanged in shape and more honest in content.** `/doctor` still names
the `gallery-fallback` layer, so an operator can still tell which transport supplied an install.
Its note inverted with the gate and kept the case it must not lose: a marker records the *layer*
and never the build that wrote it, so a `gallery-fallback` marker left by an install predating
this gate still describes bytes the pin did not verify, and the check says so.

No `userConfig` key, no diagnostics status token, no line of `CONTRACT.md`.

## [1.33.1] - 2026-09-05
> Cut on `main` and superseded before tagging -- a skipped, never-published number.
PATCH: **every filesystem object the plugin creates on Linux and macOS is now created
owner-only.** The data root, its temp fallback, the daemon's unix-socket endpoint and the
files the shared JSONL writers create all landed at `755` under the ambient umask -- readable
by every other local account on the host, and on Linux contained by nothing above them either.
They are now created at `0700` (directories) and `0600` (files) at creation time, in one shared
helper. **Windows is byte-identical**: the mode work short-circuits before it starts, the
creation call is the one that always ran, and the suite asserts the ACL is unchanged. This is a
default, not a knob -- **no `userConfig` key is added, removed, renamed or re-defaulted, no
status token changed, and no line of `CONTRACT.md` moved**, which is why this cut is a PATCH.

### Security

**Everything the plugin creates on Linux and macOS was world-readable, and is not any more**
(threat-model findings **T5.1** and **T6.2**, POSIX arms; dispatch 000277, ruling R4 of
2026-09-05). Windows is unaffected and unchanged.

**The exposure.** Both rows had carried their POSIX arms as *unmeasured* -- the register said so in
its own words, refusing to write platform convention into the table as if it had been observed.
Dispatch 000276 took the measurement on the two POSIX CI legs (run `33949910984`, headSha
`7fbe9ba`), and both arms came back exposed on both platforms:

| Object | ubuntu-pwsh | macos-pwsh |
|---|---|---|
| data-root temp fallback directory | `755` (`/tmp/powershell-lsp-data`) | `755` |
| daemon pipe unix-socket endpoint | `755` (`/tmp/CoreFxPipe_powershell-lsp-<sid>`) | `755` |
| containing temp directory | `/tmp` at `1777` -- world-writable, no containment | per-user temp at `700` |

`755` is `exposed-beyond-user`: any other local account could read the capture log, the stats
log, the daemon logs and the session state, and could reach the socket file. On Linux nothing
above them contained them either. macOS was contained only by where its per-user temp happens to
live, not by anything this plugin did.

`CurrentUserOnly` -- the v1.33.0 fix for the Windows arm of T5.1 -- did not cover this. Off-Windows
.NET enforces it at accept time on the connecting peer's credentials; it does not narrow the socket
file's mode, which lands at `0777` masked by the ambient umask (`0022` on both runners).

**The fix.** Every filesystem object the plugin creates on a POSIX host is now created owner-only:
**`0700` for directories**, and **`0600` for the socket endpoint and for the files the shared
JSONL writers create** (the diagnostic capture log, `stats.jsonl`, the per-rule lifecycle log, and
dogfood annotations). This is a default, not a knob: **no `userConfig` key, no status token, and no
line of `CONTRACT.md` changed.** Containment happens at creation, in one shared helper
(`New-ContainedDirectory` / `Set-OwnerOnlyMode` in `scripts/lib/lsp-common.ps1`), used at all 24
runtime creation sites.

**Measured after the fix**, on this change's own CI run `33979971327` (head `dee89b5`, all four
legs green), by the same record-only measurement step that took the before reading:

| Object | ubuntu-pwsh | macos-pwsh |
|---|---|---|
| data-root temp fallback directory | `755` -> **`700`** | `755` -> **`700`** |
| daemon pipe unix-socket endpoint | `755` -> **`600`** | `755` -> **`600`** |

Both arms now read *user-only -- no group or other access*.

**What is deliberately still permissive, and why.** Only segments the plugin itself creates are
contained. `/tmp` at `1777` on Linux is the platform's, and a data root you point
`CLAUDE_PLUGIN_DATA` at is yours; re-moding either would be this plugin reaching outside its own
objects. Text logs written by the per-script `Write-Log` helpers keep the ambient file mode and are
contained by their `0700` parent directory rather than by their own bits. The socket is contained
on the statement after the constructor binds it, so a window exists in which it carries the umask
default; `CurrentUserOnly` covers that window by rejecting a foreign peer's credentials, which is
why the file mode is defence in depth and not the only thing standing there.

**Windows is byte-identical.** The mode work is short-circuited before it starts on Windows, the
creation call is the one that always ran, and the suite asserts that a directory created through
the new helper carries the same ACL as one created the prior way in the same parent.

## [1.33.0] - 2026-08-22
MINOR: **`doctor` and `status` now answer "which version is actually running?"** -- the report
reconciles the tree's version against the live daemon's own stamp instead of naming the tree and
warning you the number may be wrong. Read the **Security** entry first, though: **the daemon's
diagnostics pipe is now restricted to the invoking user**, closing a local read surface that every
release up to and including v1.32.0 shipped. Two capture-log defects close alongside it -- the log
**leaves the read-only plugin tree** for `CLAUDE_PLUGIN_DATA`, where it also stops fragmenting across
upgrades, and it is **size-bounded** by the sweep that already existed. The **correctness corpus
publishes as a commons under Apache-2.0**, with a consumer-facing page and reproduction steps, and
the project's white paper plus the raw v1.32.0 evidence bundle now ship in the tree. **No
`userConfig` knob is added, removed, renamed or re-defaulted**, and no status token changed.

### Security

**The daemon's diagnostics pipe was readable by every local user, and is not any more**
(threat-model finding **T5.1**, dispatch 000269). The row had stood as *unknown* since the threat
model was written -- not because the risk had been judged low, but because nobody had measured it.
This finding is why this release was cut when it was.

**The exposure.** The daemon created its named pipe with no explicit `PipeSecurity` and no
`CurrentUserOnly`, so the pipe took the OS default DACL. Measured 2026-08-21 on Windows 11
10.0.26200 / pwsh 7.6.5 by reading the kernel object's security descriptor off the live pipe handle
(`GetSecurityInfo`, `SE_KERNEL_OBJECT`), the shipped pipe read:

```
D:(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;<user SID>)(A;;FR;;;WD)(A;;FR;;;AN)
```

`WD` is **Everyone** and `AN` is **Anonymous**, each granted `FILE_GENERIC_READ`. What crosses that
pipe is diagnostics -- **absolute paths and verbatim source lines from the file being edited** --
so any other principal able to run code on that host could read them. This is **local information
disclosure**: the daemon makes no network connection and the pipe is not reachable off the machine.
It is correspondingly low-consequence on a single-user workstation, and real on the hosts this
project explicitly targets -- **multi-user machines, RDP and terminal servers, and shared CI
runners**.

**Affected versions: every release up to and including v1.32.0.** All 44 tagged releases from v1.1.0
create the pipe server with no `PipeSecurity` and no `CurrentUserOnly`. The finding and its remedy
have been public in [`docs/roadmap-ii/THREAT-MODEL.md`](docs/roadmap-ii/THREAT-MODEL.md) on `main`
since 2026-08-22 while the released artifact still carried the permissive DACL; this release closes
that gap.

**The fix.** The server stream now sets `PipeOptions.CurrentUserOnly`, so the pipe is restricted to
the invoking user: the DACL becomes `D:(A;;0x1f019f;;;<user SID>)`, and no other principal appears
in it. The option is resolved by **name at runtime**, not written as a compile-time enum literal:
`CurrentUserOnly` arrived with .NET Core 3.0 and does not exist under Windows PowerShell 5.1, where
a literal would have thrown at daemon start. On such a host the shipped options are used unchanged,
**so a daemon running under Windows PowerShell 5.1 does not get the restriction** -- the guard is on
runtime capability, not on platform name. Client constructions are untouched, and the pipe's
single-instance property -- which the busy-versus-unreachable discriminator depends on -- is
unchanged.

**What was measured, and what was not.** The before and after DACLs above were measured on
**Windows**. The **POSIX arm is unmeasured.** Off-Windows, .NET backs the pipe with a unix domain
socket file and is documented to narrow that file's permissions to the owner, but this project has
not measured it, and an expectation that has not been measured is not a result. Treat the exposure on
Linux and macOS as **unknown**, not as fixed.

### The correctness corpus is a commons: published under Apache-2.0, reproducible from a clean clone

**Documentation and a licensing statement** (dispatch 000251). **PATCH-class by SemVer**: no API,
knob, or behavior change, and every corpus file is byte-identical -- `git diff` over the audited
surface reports no change of any kind.

**The corpus publishes under the project license, Apache-2.0** -- one license across the
repository, no second regime for the fixtures, no per-file headers. This closes the last thing
holding the Arc B corpus-commons gate: the provenance audit (dispatch 000222) had already
established that all 137 files in the audited surface are authored in this repository with zero
external rightsholders, so the relicense (dispatch 000247) was the only remaining input. You can
now vendor cases into a differently-licensed test suite of your own.

New [`docs/corpus.md`](docs/corpus.md) is the consumer-facing page: what the corpus is, where every
file came from, the derivation invariant (expected findings are **never** hand-authored or
model-authored -- they are snapshots of what the real tool emitted), how the false-positive and
true-positive rates are defined, **the exact steps to reproduce those numbers from a clean clone**,
a citation form, and what the corpus deliberately does *not* attest. The AI co-authorship of 21 of
the 137 files is disclosed there rather than left for a consumer to discover.

`README.md` gains the pointer and a link-map row, `TRUST.md` gains an honest-limits entry drawing
the line between what the corpus attests (diagnostics) and what it does not (security), and
`ROADMAP.md` plus `docs/roadmap-ii/PROGRAM.md` record the arc as un-gated.

**Nothing was published externally.** No announcement, no submission to any list or benchmark site,
no new repository -- that is a maintainer action and remains one. Do not infer submission state
from these pages.

The provenance audit's per-file `GPL-3.0-or-later` License column is **deliberately preserved, not
rewritten**: it records what an instrument observed on a dated tree, and a dated note now heads the
document pointing forward to the current license. Historical records stay true.

PATCH: the first hardening slice chartered off `docs/roadmap-ii/THREAT-MODEL.md` -- three findings
close, two of them by measurement.

### Changed

- **The dogfood capture log moved out of the plugin tree** (threat-model finding **T2.3**). It now
  lands at `dogfood/diagnostics.jsonl` under **`CLAUDE_PLUGIN_DATA`**, beside the logs, pids and
  session files, instead of under `CLAUDE_PLUGIN_ROOT`. `ARCHITECTURE.md`, `TRUST.md` and the shared
  library's own header all describe the plugin tree as read-only; the capture was writing to it on
  every surfaced diagnostic, so the code moved to match the documented contract rather than the
  documentation being softened to match the code.

  A second, quieter defect closes with it: the plugin tree is a *versioned* marketplace-cache
  directory, so every upgrade previously started an empty log and stranded the old one. Capture
  history for the rule-curation lane fragmented across version roots by construction. The data root
  carries no version segment, so captures now accrue in one place across upgrades.

  **No log is moved or deleted, and nothing is orphaned.** Pre-relocation logs stay readable:
  `scripts/review-dogfood.ps1` and `scripts/rule-efficacy-ledger.ps1` gain a `-Source data` rung for
  the new location, `auto`/`union` lead with it, and the existing `cache` and `checkout` rungs still
  reach the older locations.

### Added

- **`doctor` and `status` now reconcile the tree's version against the daemon that is actually
  running** (DX-audit finding **O2**). After an upgrade the old daemon keeps serving until the
  session ends -- which is the right behaviour -- but the report named only the tree's version, so
  *"which version is actually running?"*, the first question of any support thread, got a
  confidently wrong answer. v1.32.0 closed the honesty half of this by adding a caveat ("a live
  daemon may be older -- see logs/pses-daemon.log"); that stopped the report being wrong but still
  did not answer the question.

  It is answered now. The daemon stamps a `pluginVersion` field into its own session record at
  startup, and the report renders one of four lines: the two versions **agree**; they **differ**,
  naming both and why that is expected after an upgrade; the daemon **predates version stamping**,
  so its version is unknown; or there is **no live daemon** to reconcile against. An absent version
  is reported as unknown and never inferred to be a mismatch.

  This is an additive JSON field plus a header line: **no `userConfig` knob and no status token
  changed**, and the version line remains a header rather than a check row, so the "of N checks"
  count and the exit code are computed from exactly the same inputs as before.

- **The capture log is now size-bounded** (threat-model finding **T6.4**). It was a single append-only
  file the `keepLastN` sweep never touched, because that sweep bounds only stamped rolling families;
  a live log measured 5,279,427 bytes over 10,161 rows with nothing that would ever have stopped it.
  At session start a log at or past **8 MB** is renamed to `diagnostics-<yyyyMMdd-HHmmss-fff>.jsonl`
  -- which *is* the stamped-family shape the existing sweep already recognises -- so the bound comes
  from the sweep's own `keepLastN` and no second retention policy exists. The ceiling is
  `(keepLastN + 1) x 8 MB`, i.e. **88 MB** at the shipped default.

  Rotation renames rather than truncates, so no byte is lost, and every reader reads the **whole
  retained family** -- bounding the log does not narrow what a review or the efficacy ledger sees.
  `POWERSHELL_LSP_CAPTURE_ROTATE_BYTES` overrides the threshold for testing; a non-numeric or
  non-positive value falls back to the default rather than disabling the bound.

No `userConfig` knob name and no status token changed.

### The white paper and its raw measurement evidence now ship in the tree

**Documentation and published measurement records** (dispatches 000267 and 000268). **PATCH-class by
SemVer**: no API, knob, or behavior change -- these are files added to the repository. Like the other
PATCH-class entries here, they ride the MINOR above without raising it.

[`docs/whitepaper.md`](docs/whitepaper.md) is the whole system in one document -- design rationale,
measured evidence, and stated limits -- finalized against v1.32.0 and carried at revision **r2**, a
corrective revision that narrows claims rather than restating them: the status-honesty claim drops
from "a result is never silently wrong" to the analyzed-and-clean property it actually supports,
`-ExecutionPolicy Bypass` is disclosed, the PSScriptAnalyzer `Save-Module` fallback is stated as
Gallery-verified rather than covered by the project's SHA-256 pin, and "no leak" is narrowed to what
the runs support. Every claim carries a label -- verified, measured, inferred, proposed, unverified
-- and an unverified claim never appears as fact. `README.md` gains the link-map row.

The measurements behind it publish at `evidence/v1.32.0/`: the measurement harness, the result JSONs
every measured figure traces to, the measurement environment down to the host and the timer method,
and `SHA256SUMS.txt` over the set. A new maintainer-triggered `attest evidence bundle` workflow
builds that tree into an archive, attests it with SLSA build provenance, and uploads it as a release
asset -- attesting and uploading the same bytes in one job, because the archive format is not
byte-stable across runs.

**Nothing was published externally.** No submission and no announcement -- that is a maintainer
action and remains one.
