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

## [1.36.0] - 2026-12-12
MINOR: **A managed scan now certifies only what it can show: a file counts as analyzed only on a validated completion
receipt, `-OrgPolicyPath` governs the whole analysis, and the new managed mode, `-PolicyMode closed`, certifies a scan
only with evidence that the declared policy was applied.** Org policy can now require a rule and prohibit suppressing
one (`RequiredRules`, `ProhibitedSuppressions`); `doctor -Json` reports which policy was active on a device;
`POWERSHELL_LSP_POLICY_MODE=closed` makes a missing policy file, or one that fails its integrity check, read
`unavailable` on the edit instead of silently dropping its exclusions; and `docs/fleet-deployment.md` gives a fleet
deployment recipe. A managed scan no longer certifies on the wrong settings by any route this cycle's reviews and audits
found, but for two limits accepted with disclosure. Where it cannot show that the right settings governed -- a settings
file nested below the scan root, or above it with no repository root; a scan root reached through a link; a settings
file PSScriptAnalyzer would reject, or one a host reads other than its bytes say; a required rule the merged settings
cannot run -- it is refused, and the refusal names why; a settings path PSScriptAnalyzer would read as a wildcard is
handed to the analyzer as a copy it reads as written, or refused where no copy can be made. The two limits are a custom
rule source that cannot run (K01b) and a settings file edited during a scan (K08); `docs/repository-scanning.md` gives
the conditions under which a release gate may rest on a certified scan.

What changes for an existing installation: `POWERSHELL_LSP_CAPTURE_MODE` defaults to `metadata`, and `full` is an
explicit opt-in; the preflight doctor fails a PowerShell 7 below 7.4.6, the floor the pinned PSScriptAnalyzer 1.25.0
sets; a scan's children run with the configuration the scan declares, so an ambient rule list, profile or analysis host
no longer changes what a scan reports, no ambient `formatOnEdit` -- under any spelling either PowerShell reads --
rewrites what it scans, and a declared `-OrgPolicyPath` replaces an ambient `orgPolicy` under every such spelling;
`scripts/lsp-scan.ps1` can exit `4` where 1.35.0 read clean, naming each file it could not show was analyzed and each
directory it could not list; and SessionEnd keeps the session record of a daemon it could not stop. Installs and the
daemon are sturdier: one installer runs at a time per data root, each download request is bounded at 60 s and one
installer run's whole acquisition at 140 s, so a stalled download no longer holds the install lock or fails the session
waiting on it; `ps_host` `powershell` works when PowerShell 7 starts it; a language-server error is reported as an
error, never as an empty answer; a cache hit returns the analysis it cached with its status; and a file whose name holds
`[`, `(`, `&` or a like character is analyzed.

SLO T3 -- at most one edit per session answered "NOT checked", and only during cold start -- was missed at v1.33.0 and
missed again when dispatch 000323 re-measured it at `5f16286` on a loaded host on 2026-12-06 (PowerShell 7: 5 of 15
sessions over the bound; Windows PowerShell 5.1: 15 of 15); its standing at this release is the release freeze's
measurement, recorded in `docs/roadmap-ii/SLO-BASELINES.md` and `evidence/v1.36.0/`. No `userConfig` knob or
diagnostics status token is added, removed or renamed, and the CI legs are those of 1.35.0; the notes this release
adds to `CONTRACT.md` each record a change outside its frozen Tier 1 surface.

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
`docs/scan-receipt.schema.json` is unchanged by it. No knob, status token, CLI flag, exit code or timing constant is
added.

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
One managed-scan reason code and one stderr warning line are added; `docs/scan-receipt.schema.json` is unchanged by it.
No knob, status token, CLI flag or exit code is added.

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
count the process's file I/O too, appends included, so a file write inside that window restarts the bound's 60 s,
and file I/O repeated less than 60 s apart would keep it from firing there (nothing writes today). PowerShell 7.0's
.NET has no such counter: there the fallback runs unwatched, as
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
the tests assume Windows PowerShell 5.1 or PowerShell 7.4 and later (the analyzer itself needs 7.4.6). No knob, status
token, CLI flag or exit code is added.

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
hook budget was measured, not changed (ruling FU5-R2; the hooks' declarations in `.claude-plugin/plugin.json` are
unchanged): on Claude Code 2.1.332, 2.1.263 and 2.1.261 on Windows, a `timeout` declared on a plugin's SessionEnd hook
did not extend that hook's budget, and run as the plugin's hook on 2.1.332, `session-end.ps1` was cut before it reached
the fallback in every trial, so the fallback's rule takes effect where the hook is given longer -- the scan's teardown,
for one (docs/DEV_NOTES.md).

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
not read, is not taken as the answer to initialize. The three fields are new in the driver's result file, which only
the doctor reads, and the doctor now reads that file as UTF-8 on Windows PowerShell 5.1 too, so a message that is not
ASCII is named as the server sent it. Check 7 (`Test-DoctorNativeServe`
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
`scripts/lib/lsp-policy.ps1` and `docs/scan-receipt.schema.json` are unchanged by it, and no knob, status token, CLI
flag or exit code is added. Binding the declared configuration into the scan receipt stays with leg A3.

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
`scripts/lib/lsp-policy.ps1` and `docs/scan-receipt.schema.json` are unchanged by it, and no exit code, status
token, knob or CLI flag is added. A tree whose directories are all readable scans exactly as before. The scan root
itself, and a listing failure on something that is not a directory, keep their previous behavior (measured; see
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
records so in its application evidence under either host (`settings.bomInvalid`, an optional field of
receipt schema version 2, present only then), every scan warns on stderr, naming the fix (save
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
receipt schema version 2, present only then), every scan warns on stderr, naming the fix (save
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
now records so in its application evidence (`settings.ansiDecoded`, an optional field of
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
receipt schema version 2), every scan warns on stderr, and a managed scan is NOT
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
one-line `validationDetail` -- two required fields of receipt schema version 2.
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
status token and no new `userConfig` knob: `CONTRACT.md` is untouched by it. An installed host that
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
untouched by it.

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

## [1.32.0] - 2026-08-19
MINOR: **the `orgPolicy` file can now be integrity-pinned with a `.sha256` companion**, **the two
pinned dependencies can be installed from an internal mirror or a pre-staged bundle** so a machine
with no egress has a first-bootstrap path at all, and **`scripts/sign-plugin.ps1` ships** so an
`AllSigned` / WDAC estate can sign the plugin's script surface with its own certificate. The project
is also **relicensed forward to Apache-2.0** -- forward-only, with every previously published release
keeping the license it shipped under. Two smaller items ride along: an empty dogfood capture log no
longer reads as one phantom shape, and the README was restructured into per-topic `docs/` pages with
every heading and anchor preserved. **No new `userConfig` knob, no knob removed, renamed or
re-defaulted**, and the frozen 1.x knob surface in `CONTRACT.md` is unchanged -- every new capability
is opt-in, and with neither the companion file nor the offline environment variables set, behavior is
byte-for-byte what it was.

### Added: OPTIONAL integrity verification for the `orgPolicy` file

**New capability** (dispatch 000259, chartered by dispatch 000257 leg D; threat T4.1).
**MINOR-class by SemVer**: a new backward-compatible capability. **No new `userConfig` knob**, no
change to the `.strict()` manifest schema, and no change to `CONTRACT.md`'s frozen surface.

`orgPolicy` is the outermost layer of the settings precedence chain, and its `ExcludeRules` are
applied as a final subtractive drop that **no local setting can re-add**. It was read with no
integrity check, so write access to that file was equivalent to control over what the analyzer
enforces fleet-wide -- a named OPEN item in the threat model.

An organization can now pin the file by dropping a **`<policy>.sha256` companion beside it**. The
artifact is **discovered from the existing policy path**, never configured, which is what keeps
this at zero contract exposure -- there is no new knob to add. The companion accepts a bare
64-character hex digest or the `sha256sum` shape (`<hash> *<name>`).

When the companion is present the policy must hash to it **before any exclusion is lifted**. When
it is absent, nothing is checked and behavior is **byte-for-byte** what it was before, so the
feature is purely opt-in and no existing deployment changes.

A failed gate degrades on exactly the road every other `orgPolicy` failure already travels
(**fail open, but never silently**): no exclusions applied, exactly **one** warning to
`logs/lsp-client.log`. A companion that is unreadable or carries no digest degrades the same way
rather than passing -- an expectation that cannot be checked is unmet, not absent, because a gate
that waves through what it cannot verify is not a gate.

### Fixed: the dogfood reader counted an EMPTY capture log as ONE phantom shape

**Bug fix** (dispatch 000258, found by dispatch 000257 leg F). **PATCH-class by SemVer**: no
public API change, no schema change, no `userConfig` knob, and no behavior change for any
non-empty log -- only the empty case stops lying.

`scripts/review-dogfood.ps1 -Summary -Path <NONEXISTENT>` reported `shapes: 1 distinct
occurrences: 1` for a file that provably did not exist. `Read-DogfoodLog` was honest -- it
returned `@()` -- but a function that emits nothing returns **AutomationNull**, and binding that
to a typed `[object[]]` parameter converts it to a real `$null`. Since `@($null)` is a
**one-element array**, every reader that looped over the bare `@($Param)` ran its body once on a
null record and fabricated one `(no-hash)` shape. Guards now normalize at all five `[object[]]`
boundaries in `scripts/lib/dogfood-reader.psm1`: `Get-DogfoodShapes`, `Get-DogfoodPendingShapes`,
`Get-DogfoodSummary`, `Get-DogfoodSourceSplit`, and `Select-DogfoodCacheVersion`. The last three
did not miscount but **threw** under `StrictMode` on the phantom null.

**It was host-divergent**, which is why the suite never caught it: the unroll fires under pwsh 7
and not under Windows PowerShell 5.1, so the 5.1 CI leg structurally could not see it.

**Re-derive any cached accrual figure rather than trusting it.** The reader's empty-log floor was
1 occurrence under pwsh, so an empty log and a genuine one-row log rendered byte-identically, and
every affected reading was inflated by exactly one at the low end -- the end that matters. In the
dispatch 000256 / 000257 leg F accrual survey the `-Source checkout` reading of **1
`other-genuine` occurrence was entirely phantom**; true checkout-source accrual was **0**. The
per-version cache totals in that survey (297 occurrences across seven version directories) were
read per-record and are unaffected.

### README restructured and `DEV_NOTES.md` moved under `docs/` -- documentation RESTRUCTURED, not reduced

**Documentation only** (dispatch 000250). No `.ps1` behavior moved, no knob changed, no test
changed. **PATCH-class by SemVer**: a docs change with no user-visible contract change.

Seven deep-dive sections left the README for per-topic pages under `docs/`, matching the existing
`docs/` convention. **Every heading stays where it was**, now carrying a one-line pointer, so every
anchor written before this change -- in `ARCHITECTURE.md`, `docs/DEV_NOTES.md`, the issue-template
chooser, and any external post -- still resolves:

| Left the README | Now lives in |
|---|---|
| How it works (warm-start daemon) | [`docs/warm-daemon.md`](docs/warm-daemon.md) |
| Why a hook, not native `.lsp.json` registration | [`docs/native-registration.md`](docs/native-registration.md) |
| Repository and CI validation | [`docs/repository-scanning.md`](docs/repository-scanning.md) |
| Performance | [`docs/performance.md`](docs/performance.md) |
| The preflight doctor deep-dive | [`docs/preflight-doctor.md`](docs/preflight-doctor.md) |
| Platform support | [`docs/platform-support.md`](docs/platform-support.md) |
| Pinned versions | [`docs/pinned-versions.md`](docs/pinned-versions.md) |

`DEV_NOTES.md` moved to [`docs/DEV_NOTES.md`](docs/DEV_NOTES.md), leaving a root stub on the
`ROADMAP-powershell-lsp.md` precedent so old links resolve. `MAINTAINERS.md` **stays at root**: it
is a GitHub-recognized root convention and `docs/roadmap-ii/GOVERNANCE-SURFACE.md` cites it by line
range, which a move would silently decay.

A **Where everything lives** link map was added to the README, so every moved deep-dive is one
click from the top level. Nothing was deleted or summarized down: all 111 relocated README lines
are present verbatim in their destination pages, and the four README / doc-claims drift guards are
green with unchanged pass counts.

### Relicensed FORWARD from GPLv3 to Apache-2.0 -- ZERO code or runtime change

**License change only** (dispatch 000247, ruled by Mike Andersen 2026-08-16). No `.ps1` behavior
moved, no knob changed, no dependency was added. **This is a PATCH-class change by SemVer**, on the
v1.6.1 precedent: that entry classed the MIT-to-GPLv3 move as "a PATCH by SemVer (no API or behavior
change) -- the significance is legal, and it is carried in this entry, not in the version digit."
The same holds here. The `1.32.0` band is already MINOR for the air-gapped bootstrap below;
the relicense does not raise that class, it rides it.

#### Why

The 2026-08-15 corporate-IT review ranked GPLv3 as the number-one enterprise-adoption blocker after
the offline path (which dispatch 000244 closed). Three reasons of record:

1. **Enterprise allow-lists are written around Apache-2.0.** Its explicit patent grant (section 3)
   and NOTICE mechanics (section 4(d)) are what those lists key on, and enterprise adoption is the
   active demand signal.
2. **The relicense is uniquely cheap here.** As sole copyright holder, this is a forward-only grant
   change requiring no CLA archaeology -- exactly the mechanics of the MIT-to-GPLv3 move at v1.6.1.
3. **Nothing already granted is taken back.** See the forward-only section below.

#### Changed

- **`LICENSE`** is now the verbatim canonical Apache License 2.0 text, fetched from
  <https://www.apache.org/licenses/LICENSE-2.0.txt> and **byte-verified**: 11,358 bytes, 202 lines,
  LF, no BOM, ASCII-only, SHA-256
  `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`. Not hand-typed or
  paraphrased, and the appendix boilerplate is left **unfilled** so the file stays byte-identical to
  the canonical source -- the copyright attribution lives in `NOTICE`, which is what Apache-2.0
  section 4(d) is for.
- **`NOTICE`** (new) names the project and the copyright holder, **Mike Andersen**, and states the
  downloader-not-redistributor posture for the two pinned Microsoft dependencies.
- **SPDX id `Apache-2.0`** is declared across the same authoritative sites the v1.6.1 drift-guard
  established: `LICENSE`, `.claude-plugin/plugin.json` (`license`), and the README License section.
  (`marketplace.json` still carries **no** `license` field -- the Claude Code marketplace schema has
  none -- and its absence is still asserted.) The drift-guard suite moved with the id and gained two
  assertions: that the outgoing GPLv3 body is **gone** rather than merely joined by the new one, and
  that `NOTICE` exists and names the project and copyright holder.
- **`THIRD-PARTY-LICENSES.md`** is unchanged in substance: PSES and PSScriptAnalyzer are still MIT
  (Microsoft), still **downloaded at install time** rather than bundled, and still not relicensed by
  this project. Only the compatibility sentence moved (MIT is Apache-2.0-compatible).

#### Forward-only -- prior releases keep the license they shipped under

This license change is **forward-only and does not reach backward**. **Every previously published
release keeps the license it shipped under, and those grants are irrevocable:** v1.0 through v1.6.0
remain **MIT**, and v1.6.1 through v1.31.2 remain **`GPL-3.0-or-later`**. Those grants
are **not** revoked, rescinded, or diminished here -- anyone using one of those releases keeps
exactly the rights it was published with. From this release forward the project is `Apache-2.0`.

#### What genuinely changes for adopters: copyleft is dropped

Stated plainly rather than only in its favourable direction. Under `GPL-3.0-or-later`, anyone who
distributed a modified version had to keep it open under the same terms. **Apache-2.0 is permissive
and does not require that** -- a downstream fork may keep its changes closed. The continuity docs
described the fork path as a *copyleft-backed* guarantee, so they were corrected rather than merely
find-and-replaced: the fork path itself survives intact (the grant is irrevocable and no CLA is
collected), but the obligation for derivatives to come back does not, and now says so. See
[CONTINUITY.md](CONTINUITY.md#the-fork-path-apache-20) and [TRUST.md](TRUST.md).

#### Not legal advice

This is the standard mechanical way to perform a forward license change, not legal advice. A
human/legal sanity check on the exact license text and third-party attribution remains advisable.

### Offline / air-gapped bootstrap

MINOR: **offline / air-gapped bootstrap.** The two pinned dependencies can now be resolved from an
internal HTTPS mirror or a pre-staged local bundle instead of only from their upstream URLs, so a
machine with no egress has a first-bootstrap path at all. **No `userConfig` knob was added** -- the
frozen 1.x knob surface in `CONTRACT.md` is unchanged. Both settings are environment variables,
because they are fleet plumbing an organization deploys by GPO / Intune / machine scope and are read
during bootstrap, before any diagnostics surface exists.

- **Two new environment variables**, tried in order and then falling through to the existing
  download: `POWERSHELL_LSP_ARTIFACT_MIRROR_BASE` (an HTTPS base URL) and
  `POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR` (an absolute path to staged artifacts). See
  [docs/configuration.md](docs/configuration.md#offline-and-air-gapped-installation).
- **Sources are transport; pins are trust.** Whichever layer supplies an artifact, it passes the
  *same* SHA-256 pin check before use, and a mismatch **fails closed and never falls through to
  another layer** -- falling through would let whoever controls one layer force a downgrade onto
  the next. The failure banner names the layer that produced the bad bytes. The pins in the
  `ensure-*` scripts remain the only trust root.
- **With neither variable set, behavior is byte-for-byte unchanged**: no extra network call and no
  extra disk read. The existing `POWERSHELL_LSP_PSSA_CACHE` cache keeps its exact 000049 behavior
  as the innermost layer.
- **New release asset** `powershell-lsp-airgap-<version>.zip` -- the two pinned dependencies plus a
  manifest of their pins -- covered by the same SLSA provenance attestation as the source archive.
  It deliberately does not contain the plugin's own source, which is already its own attested
  asset; the offline path is two independently verifiable artifacts, each with its own
  `gh attestation verify`.
- **`/doctor` gains two checks:** *Artifact source* (which layer produced the installed
  dependencies, read from what the bootstrap recorded at install time) and *Offline readiness*
  (whether a staged bundle holds every pinned artifact and each matches its pin). Offline readiness
  reports an honest `unknown` for a mirror-only setup rather than claiming a verification it did
  not perform -- proving a mirror would mean downloading it.
- TRUST.md now also discloses the pre-existing `POWERSHELL_LSP_PSSA_CACHE` layer, which its
  downloads section had not previously named, and reports the unpinned `Save-Module` fallback
  distinctly (`gallery-fallback`) rather than as a pinned source.

### Authenticode: the publisher certificate stays declined, the org-signing path ships

MINOR: **`scripts/sign-plugin.ps1`** (dispatch 000248) -- one command for an `AllSigned` / WDAC
estate to sign the plugin's executable script surface with **its own** code-signing certificate,
which its policy already trusts. This **records the publisher-Authenticode decline** where
evaluators look for settled decisions (`ROADMAP.md`, the declines table) rather than reversing it:
for a git-distributed plugin the trust boundary remains the keyless-signed tag and the commit it
names.

- **Operator tooling, not a runtime path.** No hook, no bootstrap and no `/doctor` check invokes
  it; an administrator runs it deliberately, and a test asserts no entry point references it. The
  frozen 1.x `userConfig` knob surface is unchanged.
- **The surface is derived live**, never from a list in the script: every `.ps1` and `.psm1` under
  `scripts/`, which is exactly what the four manifest entry points launch, dot-source or import.
  A certificate arrives by `-Thumbprint` (store lookup) or `-PfxPath`; `-TimestampServer` is a
  parameter and `-NoTimestamp` is the air-gapped variant.
- **The verify sweep is the gate, and it fails closed.** After signing it re-reads every file with
  `Get-AuthenticodeSignature` and prints that sweep, exiting non-zero unless every file reports
  `Valid`. That is deliberate: `Set-AuthenticodeSignature` does not raise an error for a file it
  declines to sign and returns the same status for a real signature as for a silent no-op, so
  neither its return value nor a `try`/`catch` can be trusted as the proof.
- **Script signing and artifact pinning stay separate layers.** The downloaded PSES and
  PSScriptAnalyzer components are not signed by this and never will be -- they remain covered by
  their pinned SHA-256 hashes. TRUST.md states the boundary, and `docs/troubleshooting.md` gains
  the `AllSigned` symptoms with their remediation.
- Windows-only by nature: on any other host it names the reason and exits without reading a file.

### Fixed: diagnostics and docs that named a remedy the reader had already tried

**DX and observability fixes** (dispatch 000265 -- findings D1-D4 and O1-O4 of
`docs/roadmap-ii/DX-AUDIT.md` section 5, plus a third-party attribution rider). **PATCH-class by
SemVer**: remedy strings, printed caveats and documentation only -- no runtime behavior, no exit
code, no ruleset default, no `userConfig` knob, and no change to `CONTRACT.md`'s frozen surface.
Like the other PATCH-class entries here, it rides the MINOR above without raising it.

The through-line is that several messages were not merely thin but **actively misdirecting** --
they named a remedy the reader had already tried, or quoted a banner the code does not emit.

- **`scripts/doctor.ps1`'s four `CLAUDE_PLUGIN_DATA`-blind `UNKNOWN` remedies told you to run from
  inside a session** -- the state you were already in. Claude Code exports that variable to the
  plugin's own hooks and **not** to tool shells or a directly-invoked script, so re-running changed
  nothing and the advice read as a defect in the tool. Each now names the missing variable, says why
  being in a session does not set it, and gives an executable instruction: set it to the data
  directory holding `session/` and `logs/`, or run `/powershell-lsp:doctor` so the check runs as the
  plugin. (D3)
- **The multi-daemon remedy pointed at `CLAUDE_SESSION_ID`**, which the file's own comment says
  Claude Code never passes to a directly-invoked script. It now points at the `session/` directory,
  where each live daemon writes `<session-id>.json` carrying its pid, pipe, state and heartbeat --
  the ids the `-SessionId` parameter actually wants. (O4)
- **The README quoted a no-pipe banner that ships nowhere.** It now quotes the two banners
  `scripts/lsp-client.ps1` really emits, verbatim, with the phrase that tells them apart and their
  opposite remedies -- one says wait, the other says act. (D2)
- **The out-of-session `/doctor` invocation is relative to the plugin tree**, so a `/plugin` install
  has no `scripts/` and `pwsh` exits 64. The README and `docs/troubleshooting.md` now say so and
  give the marketplace cache path. (D1)
- **`totalMs` is not end-to-end per-edit latency, and now says so where it is read.** Its stopwatch
  starts inside the already-running client, so it excludes the per-edit `pwsh` spawn, the
  dot-source of the shared library and the option reads before it -- a **931 ms / 45% median**
  understatement (`docs/roadmap-ii/SLO-BASELINES.md`, finding 1). Both
  [docs/configuration.md](docs/configuration.md#enablestats) and `scripts/show-stats.ps1` carry the
  caveat now, the latter printed beneath the table. An SLO written against the old reading
  understated the wait by nearly a second. (O1)
- **The doctor and status version line reports the TREE, not the running daemon**, and now says so;
  the README explains how to read the live version from `logs/pses-daemon.log`. No new persisted
  field was added to get there. (O2)
- **Cold start is bounded honestly** -- no fixed edit count is enforced -- and a new README section
  separates *starting up* from *stalling* from *broken* using the daemon log line that already
  distinguishes them. (D4)
- **The daemon session file is documented in the README**: its fields, and the one case where it
  matters. It had been a single internal line in `ARCHITECTURE.md`. (O3)
- **`THIRD-PARTY-LICENSES.md` now covers everything third-party in the tree**, not only what is
  downloaded. The vendored SARIF 2.1.0 JSON Schema is listed under its OASIS RF-on-RAND terms,
  cross-referencing `tests/sarif/NOTICE.md`. It is the single item in this repository the project
  genuinely redistributes, and it is a **test fixture only** -- never loaded, shipped or executed
  by the plugin runtime.

One unit test pinned the exact D3 string that was removed; its assertion now tracks the corrected
remedy and adds a regression guard against the old text.

## [1.31.2] - 2026-08-15
PATCH: **a client that walks away from a reply no longer kills the analyzer daemon**, and
**`nativeServe` / `ps_host` finally reach the process that acts on them**. Every external GitHub
Action is also pinned to an immutable commit SHA. No new `userConfig` knob, no knob removed or
renamed, no default changed, and no diagnostics change. **Read [Known issues](#known-issues) before
upgrading** -- on Claude Code 2.1.233 the serve-transport mappings are SUSPENDED behind an upstream
defect, so `nativeServe = shim` cannot take effect. No tagged release is affected.

### Fixed

**A client that abandoned one reply killed the whole daemon** (dispatch 000237). When an edit
reached the client's hard cap the client exited -- correctly, having already emitted an honest
banner -- and the daemon, finishing a moment later, wrote its reply into a pipe with nobody on
the other end. The write raised `Pipe is broken.`, the serve loop's per-request handler caught
and logged it, and **the daemon exited anyway**: four deaths per session across five measured
sessions, and the binding reason a large-file session never converged once the relaunch thrash
was gone.

The mechanism, derived from the live loop rather than guessed. The failed write moves the
`NamedPipeServerStream`'s internal state from `Connected` to `Broken`, and `IsConnected` is
`State == Connected` -- so the per-request cleanup, written as
`if ($server.IsConnected) { $server.Disconnect() }`, **skipped the disconnect on exactly the
path that needed it**. The stream stayed `Broken`, and the loop's next
`WaitForConnectionAsync()` -- which sat *outside* the per-request `try` -- threw
`Pipe is broken.` synchronously, past the handler and into the loop's outer `finally`. That is
why the daemon log showed the handled error followed immediately by `main loop ended; cleanup`,
with no second handled error between them.

Two changes, both inside daemon lifecycle. The per-request cleanup now calls the new
`Reset-PipeServerConnection`, which asks for the disconnect **unconditionally** -- `Disconnect()`
is willing to take a `Broken` stream back to `Disconnected`; only the guard stopped it being
asked. And the accept region is now guarded, so a pipe server that cannot be armed for any
reason is rebuilt on the same name (via the new single-source `New-DaemonPipeServer`) instead of
ending the process. One abandoned reply is one discarded write.

Measured red-to-green at the daemon level, same scenario, same host: the pre-fix daemon exits
after ONE abandoned reply and serves no further request (`main loop ended; cleanup` and
`--- daemon exit ---` both present in its log); the fixed daemon survives one and then three
consecutive abandonments, keeps answering, and its log carries the handled error with neither
of those two lines. The controls ship in
`tests/PowerShellLsp.DaemonSurvival.Tests.ps1`, which keeps the pre-fix implementation verbatim
and runnable so the RED can be re-run rather than merely cited.
**Setting `nativeServe` or `ps_host` had no effect on the LSP serve subprocess** (dispatch 000233).
Both knobs resolve through `Get-PluginOption`, which reads the environment variable
`CLAUDE_PLUGIN_OPTION_<KEY>`. Claude Code exports those variables to plugin **hooks** -- which is why
the diagnostics path was never affected -- but **not** to plugin **LSP server subprocesses**. The
manifest had never declared the supported alternative, a `${user_config.*}` expansion inside the
server's own `env` block. So a user could set `nativeServe = "shim"`, the shim would resolve `off`,
and the log would say `nativeServe=off` -- the same line it prints when the knob was never set at
all. Native hover / go-to-definition / find-references consequently failed at init for every user
who opted in, in every release up to and including 1.31.1. `ps_host` was affected identically, and
it matters even at `nativeServe = off`, because the shim launches PSES through it in
transparent-relay mode too: the PSES child host was always `pwsh` regardless of what was configured.
**`ps_host` becoming live is a real behaviour change for anyone who had set it.**

The manifest now maps `nativeServe`, `ps_host` and `profile` into `lspServers.powershell.env`
through `${user_config.*}` -- the supported transport, and the one Claude Code honours.

**The fix carries a generic invariant, not a three-knob patch.** A new structural regression
(`tests/PowerShellLsp.ServeUserConfig.Tests.ps1`) parses the serve subprocess's entry point, walks
its dot-source closure and call graph, **derives** every knob key reachable from it, and asserts each
has a mapping -- so a knob added to the shim tomorrow is covered with nothing to remember. It is
demonstrated RED five ways against mutated in-memory copies of the manifest, including a mapping
whose value is hardcoded rather than an expansion, and one pointing at the wrong knob.

**Observability, so this cannot go silent again.** The serve log now states each knob's effective
value **and its provenance** -- `env`, `profile`, or `default` -- on every launch, including the
default case, which is the case that used to be indistinguishable from a knob that never arrived. It
also logs the effective PSES host and names a substitution when the configured host does not resolve
on PATH. `/doctor` gains a **configured vs effective** check for the serve subprocess that FAILS when
a knob is set but the manifest declares no transport for it -- measured RED against the pre-fix
manifest (`configured=shim effective=off [NO TRANSPORT]`) and GREEN against this one.

**The transport is now PROVEN end-to-end against a real installed plugin** (dispatch 000233's
blocked acceptance criterion, discharged 2026-08-15). A marketplace install carrying the
`${user_config.*}` mappings registered its LSP server, answered `documentSymbol` / `hover` /
`goToDefinition` against `demo.ps1`, produced the expected `PSUseApprovedVerbs` diagnostic, and
logged all three knobs with `provenance: env` and `configured=shim effective=shim`. Details in
[docs/decision-ledger.md](docs/decision-ledger.md).

**A release test encoded the dependency version instead of the invariant** (dispatch 000240).
`tests/PowerShellLsp.Release.Tests.ps1` asserted the literal `actions/attest-build-provenance@v3`,
so a clean Dependabot major bump failed a *structural* release test although nothing structural
had changed -- and bumping the literal would have reproduced the same failure at the next major.
The assertion is now a family invariant (any numbered release, either upstream action name,
pinned by commit SHA) paired with an explicit floating-ref rejection, mirroring the idiom the
same `Describe` already used for gitsign. The `New-PluginSbom.ps1` companion assertion is
unchanged, and the block gained an executable anti-vacuity control that mutates an in-memory
copy of the workflow text rather than claiming in prose that it could.

### Security

**Immutable action pinning is now the repository convention, not a deferred hardening.** All
eleven external action references across the three workflows moved from movable tags to full
40-character upstream commit SHAs with the resolved release in a trailing comment. A tag is a
label its upstream owner can repoint at different code; a commit SHA cannot be repointed.
Dispatches 000042 and 000064 each booked this as a defensible-but-deferred hardening; it is no
longer deferred.

| Action | Was | Now |
|---|---|---|
| `actions/checkout` (x3) | `@v7` | `@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1` |
| `actions/cache` (x2) | `@v6` | `@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0` |
| `actions/upload-artifact` (x5) | `@v7` | `@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1` |
| `github/codeql-action/upload-sarif` | `@5595ccaf...` (v4.37.6) | `@ff2f1c621b7f889edc0d3c761ac2e6a3f8cdb0dd # v4.37.7` |
| `actions/attest-build-provenance` | `@v3` | `actions/attest@1e69f48acb82d1966a394da916b4c1698aa569d6 # v4.2.2` |

**A CI gate that discovers the surface instead of consulting a list.** New
`tests/PowerShellLsp.ActionPinning.Tests.ps1` walks every YAML under `.github/` plus every
composite `action.yml` in the tree, extracts every `uses:` line, and fails on any external
reference that is not a 40-hex commit SHA carrying a version comment. It ships with its own
anti-vacuity controls: discovery floors so an empty scan cannot pass, an acceptance case so a
reject-everything classifier cannot pass, and mutation cases proving each movable form
(`@v7`, `@v7.0.1`, `@main`, `@latest`, an abbreviated SHA, a SHA with no comment) is rejected.
Measured RED against the pre-change workflows: 11 named offenders.

### Changed

**The release pipeline attests provenance through `actions/attest` directly** (this supersedes
Dependabot PR #158, which proposed `actions/attest-build-provenance` v3 -> v4). Upstream made
`attest-build-provenance@v4` a thin composite wrapper whose only step is
`uses: actions/attest@<sha>` with every input forwarded unchanged, and recommends
`actions/attest` for new implementations. The pipeline now calls the wrapped action, preserving
the wrapper's `NODE_OPTIONS=--max-http-header-size=32768` verbatim. Provenance semantics are
unchanged: `actions/attest` auto-generates a SLSA build-provenance predicate whenever no SBOM
and no predicate input is supplied, which is exactly how this pipeline calls it. Same two
subjects (source archive + CycloneDX SBOM), same `id-token: write` / `attestations: write`
grants, same `!inputs.dry_run` gating, same release gates.

### Known issues

**RESOLVED in this release -- a zero-configuration install registers its LSP server again.** For a
window before this release, tracking `main` on Claude Code 2.1.233 required `profile`, `ps_host`
and `nativeServe` to be set by hand or **no LSP server loaded at all**:

```
Failed to load LSP servers for plugin powershell-lsp: Error: Plugin option "profile" isn't set.
```

Claude Code resolves `${user_config.*}` inside `lspServers` against the options a user has
explicitly set, **ignoring the defaults declared in `userConfig`** (the sibling MCP path merges
them), and one unset key discards every LSP server the plugin declares. Opening `/plugin` and
pressing Save did not help: the panel seeds an unset field **empty** rather than from its declared
default, and skips blank optional keys on save, so it wrote nothing. **No tagged release was ever
affected** -- the mappings landed after `v1.31.1` and are not in it.

**What ships in this release (dispatch 000241):** the `${user_config.*}` mappings are
**SUSPENDED** -- removed from the manifest, and recorded in `Get-ServeTransportSuspension`
(`scripts/lib/lsp-common.ps1`) together with the exact condition that restores them, so lifting
the gate is a mechanical edit. Filed upstream as
[`anthropics/claude-code#86936`](https://github.com/anthropics/claude-code/issues/86936).

**The remaining limitation, stated plainly:** while the gate holds, `profile`, `ps_host` and
`nativeServe` are read at their shipped defaults (`safe`, `pwsh`, `off`) **inside the LSP serve
subprocess**, regardless of what you configure -- so **`nativeServe = shim` cannot take effect**.
**Diagnostics are unaffected**: they run through the hooks, which do receive plugin options and
resolve your `profile` normally. `scripts/doctor.ps1` reports this as `SUSPENDED BY UPSTREAM GATE`
and still FAILs for a knob with genuinely broken transport; the serve log names the gate on every
launch rather than reporting a bare `provenance: default`. See
[docs/troubleshooting.md](docs/troubleshooting.md) and
[docs/upstream/claude-code-lspservers-userconfig-defaults.md](docs/upstream/claude-code-lspservers-userconfig-defaults.md).


## [1.31.1] - 2026-08-13
PATCH: **a live-but-busy analyzer daemon is no longer mistaken for an unreachable one, and is no
longer relaunched because of it -- on every supported platform.** Two fixes on a single edit-path
failure mode: the discriminator that tells a busy or still-analyzing daemon apart from a genuinely
absent one (dispatch 000225), and the off-Windows correction that makes its probe prove a daemon is
*listening* rather than merely that a socket file exists (dispatch 000231). No new `userConfig`
knob, no new status token, and no change to the hook registration or fail-safe edit behavior.

### Fixed

**A live-but-busy daemon is no longer mistaken for an unreachable one, and is never relaunched
because of it** (dispatch 000225). On the edit path the client treated *every* failed diagnostics
round-trip as "there is no daemon" and fired an auto-relaunch. `$null` from `Get-Diagnostics`
actually covers three conditions, and only one of them is a missing daemon:

1. the connect timed out because the daemon's single pipe instance was **busy** serving another
   edit (its serve loop is serial, so it does not accept while it analyzes);
2. the connect **succeeded** and the response did not arrive within the hard cap -- the daemon is
   alive and still analyzing (the large-file case, where its 5000 ms settle cap and the client's
   5000 ms hard cap are the same number, so the client can lose the race);
3. there is genuinely no pipe -- a clean idle-TTL self-terminate, a crash, or the ~150 ms pre-pipe
   launch sliver. This is the only condition a relaunch can repair.

In cases 1 and 2 the daemon is alive and holding the pipe, so the replacement could not even take
the name (the server allows one instance) and died before serving, while the user was told the
analyzer *"had stopped (e.g. after idle) and is being restarted"*. Worse, the first such edit burnt
the 30-second relaunch cooldown stamp, so every busy edit for the next 30 seconds fell through to
*"the analyzer was not reachable and could not be restarted automatically ... Start a new session to
restart it"* -- advice to restart a working session, about an analyzer that was fine.

The client now asks whether the daemon's named pipe is **present** before concluding it is absent
(`Test-DaemonPipePresent`, a read-only namespace probe, ~4 ms, and only ever on the failure path).
A failed connect cannot answer that question on its own: measured on Windows, a busy pipe and an
absent pipe raise the *same* `TimeoutException` after the *same* elapsed time. If the pipe is
present the edit resolves through the existing transient `incomplete` status -- "analysis did not
complete -- this edit was NOT checked" -- with no process spawned and the cooldown budget left
intact for a real outage. If the pipe is absent, the 000030 relaunch-and-recover path runs exactly
as before.

**No new `userConfig` knob and no new status token** -- the four-token taxonomy
(`ok` / `incomplete` / `degraded` / `unavailable`) is unchanged and the 000027 drift-guard is
untouched. Reusing the transient `incomplete` here follows the precedent 000030 itself set. The warm
path is unaffected by construction: a healthy pass never reaches the branch, so neither the probe nor
the relaunch runs, verified by comparing the emitted context against pre-fix code byte for byte.

Classified **PATCH**, derived from this changelog's own Versioning section: this is a bug fix with no
user-visible *contract* change -- no knob added or renamed, no status token added, no change to the
hook registration or fail-safe edit behavior. The banner a user sees in the busy case does change,
but from a false statement to a true one, which is the fix rather than a contract change.

Covered by five controls in `tests/` -- a RED reproduction on pre-000225 routing, the GREEN result on
the same scenario, a positive control proving a genuinely unreachable daemon still relaunches, a
warm-path regression control, and a bounded observation showing relaunches in the busy scenario at
**0** -- plus unit coverage of the discriminator itself. `docs/roadmap-ii/POST-FIX-REMEASUREMENT-relaunch-thrash.md`
remeasures the large-file behavior against the frozen v1.31.0 baseline.

**Follow-on correction: off-Windows, the pipe probe now proves liveness rather than file presence**
(dispatch 000231). The paragraphs above describe the discriminator as a namespace probe measured at
~4 ms. That measurement was taken on Windows, and it holds there: NPFS is kernel-managed, so the pipe
name disappears the moment its owner dies, however it dies. The first cut of the **unix** arm was
written by analogy from that same measurement and never measured off-Windows -- and off-Windows the
analogy does not hold. .NET backs a named pipe with a socket file that is unlinked only when the
server stream is *disposed*, so a daemon that dies without running its exit finally -- killed,
crashed, or reaped -- leaves the file behind. A bare presence test read that orphan as a live daemon,
suppressed the relaunch, and left the session with no analyzer at all. CI caught it: the
idle-stopped-recovery test failed on ubuntu and macos while both Windows legs passed.

The unix arm now asks whether anyone is **listening** on that socket, not merely whether the file
exists. The file check remains as a cheap first filter; when the file is present, a short non-owning
client connect settles it, because a connect to a unix socket with no listener is refused by the
kernel. A live-but-*busy* daemon still answers present -- the kernel completes the connection into
the listen backlog even while the serve loop is analyzing and not accepting -- so the property the
fix above exists to protect is preserved. The connect is non-owning: a client can never hold a pipe
name against its server, so the probe still cannot race a daemon that is legitimately starting. The
Windows arm is untouched.

Still **no new `userConfig` knob and no new status token**, and still classified **PATCH**: this
repairs the off-Windows half of the fix above, on the same failure path, with no contract change.
The three required behaviors are each covered by a test that runs on every leg -- a live-but-busy
daemon is not relaunched, a genuinely absent one still recovers, and an idle-stopped one is silently
relaunched and the next edit gets real analysis -- and the unix defect itself is asserted directly by
two off-Windows unit controls that reproduce a stale socket file and a leftover regular file at the
derived path.

## [1.31.0] - 2026-08-10
MINOR: **the doctor and `/status` state the clearance provenance floor beside the version, and the
README answers "what version am I on, and how far back is my data attributable?"** One
backward-compatible capability addition, on the self-check surface a user reads when something is
wrong, plus the user-facing documentation that points at it.

Classified MINOR -- derived, not asserted. This changelog's own Versioning section calls MINOR "a
new backward-compatible capability" and PATCH "bug fixes and internal hardening with no
user-visible contract change". This adds a new header line to two shipped user-facing command
surfaces (`/powershell-lsp:doctor` and `/powershell-lsp:status`), plus the user-facing
documentation for it, so it is a capability rather than hardening.

The precedent settles it without stretching: the v1.30.0 entry directly below classified **the
version header line itself** MINOR on exactly this reasoning, and the doctor-surface precedent in
this file is unanimous -- including one addition that was OPT-IN, never-`fail`, and explicitly
left the default doctor byte-for-byte unchanged. A default, always-rendered line cannot classify
below an opt-in probe.

**Report-only, and nothing else moves.** No knob is added, removed, renamed, or re-defaulted
(no `userConfig` entry in `.claude-plugin/plugin.json` is touched, and the count stays at 20 --
this release changes only that file's `version`); `CONTRACT.md` is untouched;
the frozen `pass`/`fail`/`unknown` status vocabulary is unchanged; the default doctor stays at
**11 checks**; and the exit code is computed from exactly the inputs it was before. The new line
contributes no result object at all.

### Added

- **The doctor and `/status` state the clearance provenance floor beside the version.** Every
  support interaction opens with "what version are you on?", which v1.30.0 answered. The question
  immediately behind it -- *and how far back can that answer be trusted?* -- could until now be
  answered only by running `scripts/rule-efficacy-ledger.ps1`, which is not something a user in a
  support thread is going to do. The floor now prints as a second **header line above the check
  table**, under the same ruling that placed the version there: a floor is a plain fact, the
  frozen status vocabulary has no word for one, and a row would have inflated the "of N checks"
  count with a non-check. Being a header also makes it unconditional -- it is there even when
  every check below it is UNKNOWN, which is exactly the run a stranger pastes into a bug report.

  **Surfaced, never re-derived.** The value comes from `Get-LifecycleProvenanceFloor`, exactly as
  the version line comes from `Get-PluginVersion`. The doctor grows no opinion of its own about
  what counts as an attributable version, so the readout and the ledger cannot disagree about the
  same log. Giving that function a second consumer is what turned it into a shared library: the
  lifecycle **read** side (`Resolve-LifecycleLogSearch`, `Read-LifecycleLog`,
  `Get-LifecycleProvenanceFloor` and their two helpers) moved from
  `scripts/rule-efficacy-ledger.ps1` to a new `scripts/lib/lifecycle-provenance.ps1`, **bodies
  unchanged** -- no computation, ruling, or rendering differs. Reaching into the ledger directly
  was not an option: it is an entry point with a `param()` block, and dot-sourcing a `.ps1` runs
  that block in the caller's scope, which the G1 purity guard refuses as an invariant with no
  baseline.

  **Five states, five renderings, because they are five different claims:** a floor; records with
  none attributable; a log holding no record yet; no lifecycle log at all under a *known* data
  root -- the only case entitled to say `(absent)`; and a search that ran under a *fallback* data
  root, where "nothing was ever captured" and "this run could not find it" cannot be told apart,
  so it reports `(undetermined)` rather than picking the flattering reading.

- **The efficacy ledger's printed provenance-floor caveat states that the floor is
  window-relative.** The floor names the earliest version-attributable release among the records
  **still retained**, and it *rises* as `session-start.ps1`'s `Invoke-LogSweep` trims the
  `lifecycle-*.jsonl` family to `keepLastN`. That was always true and always load-bearing -- read
  as "the earliest release this plugin ever had data for", the number is a claim about history --
  but it lived only in a source comment, where the reader quoting the figure never saw it. It now
  prints directly under the value it qualifies, and only in the floored state: where no floor is
  named there is nothing for it to be relative to.

- **README: "What version am I on, and how far back is my data attributable?"** A support subsection
  under the install-and-release verification material stating both facts, what each means, and
  every rendering the readout can produce. It points at the live doctor/`status` line as *the*
  answer and names the two sources behind it rather than restating a value that would go stale --
  so the docs, the runtime, and the ledger are one fact surfaced in three places rather than three
  copies to keep in sync.

### Fixed

The items below are **PATCH-level and do not move this section's MINOR classification** -- a MINOR
cut already carries them. They are recorded rather than folded into "internal hardening" for one
reason: the first changes what an operator can verify about a released artifact, and the second
corrects a published instruction that could not succeed as written. The Gate 6 and pipeline
mechanics behind them are internal and are deliberately NOT itemized here; they live in the
decision ledger, Section 3.

- **Release tags cut from the next release forward are findable in the Rekor transparency log, and
  the documented way to verify one now runs.** `docs/RELEASING.md` told a reader to run `gitsign
  verify <tag>`, which is the **commit** subcommand -- it resolves the tag to its commit, finds no
  signature block, and dies. The tag subcommand is `gitsign verify-tag`, and correcting that alone
  would not have been enough: it then failed at its transparency-log step for every tag this
  project has ever cut. The pipeline pinned gitsign v0.16.1, whose signer keyed a tag's log entry
  on the hash of the tag reassembled as a *commit* while every verifier looks up the real
  tag-object hash, so the two could never meet. The pin is now v0.17.1, where upstream routes both
  through one helper. Nothing about signing changes otherwise -- same keyless GitHub-OIDC identity,
  same certificate authority and log, same signature format on the tag.

- **Stated plainly, because it affects anyone verifying an existing release: `gitsign verify-tag`
  cannot pass for v1.30.0 or any earlier tag, and never will.** Those tags are not re-signed -- the
  released history stays exactly as cut -- so their log entries remain keyed where no verifier
  reads, and the corrected command will keep failing on them by design rather than because
  something is wrong with the tag. What that costs is transparency-log inclusion *for the tag*
  only. Signer identity and the signature over the tag payload remain fully verifiable offline for
  every release, and the release **assets** carry their own inclusion proofs throughout, which is
  why `gh attestation verify` is now documented as the primary integrity check. `docs/RELEASING.md`
  gives the offline tag procedure that does succeed on those tags.

## [1.30.0] - 2026-08-09
MINOR: **the doctor resolves the PowerShell host that actually serves PSES and can fail on it,
the doctor and `/status` state the plugin version unconditionally, and every lifecycle record now
carries the version that emitted it.** Three backward-compatible capability additions: two on the
self-check surface a user reads when something is wrong, and one on the lifecycle log a reader
consumes to attribute clearance data to a release.

Classified MINOR -- derived, not asserted, and the derivation covers all three entries below,
not only the doctor ones. This changelog's own Versioning section calls MINOR "a new
backward-compatible capability" and PATCH "bug fixes and internal hardening with no user-visible
contract change".

The two doctor entries add a new check and a new header line to a shipped user-facing command
surface (`/powershell-lsp:doctor` and `/powershell-lsp:status`), so they are capability, not
hardening. The precedent in this file is unanimous across all four prior doctor-surface
additions, and it is the *weakest* of them that settles the question: the native-serve
removability probe shipped **MINOR** while being OPT-IN, never-`fail`, and explicitly leaving
"the default doctor byte-for-byte at six checks". The other three -- the preflight doctor itself,
the daemon/pipe-health check, and the v1.28.0 entry that took "the default doctor from 6 checks
to 9" -- were all MINOR too. A default, fail-capable check cannot classify below an opt-in one.

The lifecycle-provenance entry classifies MINOR on the **v1.29.0 consumer-contract precedent** --
the same neighbourhood, and the same reasoning. It adds a field to a persisted record format
(`pluginVersion` in `logs/lifecycle-<stamp>.jsonl`) plus a readout over it (the clearance
provenance floor in `scripts/rule-efficacy-ledger.ps1`). v1.29.0 classified that same lifecycle-log
neighbourhood MINOR rather than PATCH because it is read by shipped consumers and is therefore a
consumer contract even though no user hand-edits it, and because the 1.x semver freeze is a stated
trust commitment. Backward compatibility here is explicit rather than assumed: `schema` stays
`powershell-lsp-lifecycle/1`, the added field's absence is already tolerated by its only reader,
nothing is filtered or rewritten, and no previously published figure changes value.

**No knob is added, removed, renamed, or re-defaulted** by any of the three: `userConfig` stays at
20 and `.claude-plugin/plugin.json` changes only its `version` field for this cut. `CONTRACT.md`
and `rulesets/base.psd1` are untouched, and the frozen `pass`/`fail`/`unknown` status vocabulary is
unchanged.

### Added

- **The doctor resolves the configured `ps_host` -- the PSES child host -- and can FAIL on it**
  (survey class F11 from the 000203 doctor survey). Check 1 validates `pwsh`, the *hook
  interpreter*. `ps_host` is a different value: it selects the executable that hosts PowerShell
  Editor Services, and until now the doctor read it zero times. The reason this check is
  fail-capable when most report-only additions are not is that the shipped resolver
  **substitutes instead of erroring**: `Resolve-PsHost` tries the configured value, then `pwsh`,
  then `powershell`, and returns the first that resolves. A `ps_host` naming something that is not
  installed is therefore silently replaced -- all three consumers (`lsp-client.ps1`,
  `pses-serve-shim.ps1`, `session-start.ps1`) read it that way -- so the user gets a working plugin
  that is quietly ignoring their configuration, with nothing anywhere saying so. That is the
  failure the check names. At the default (`ps_host` unset or `pwsh`) it reports **UNKNOWN**, not
  PASS, deliberately: check 1 already decides whether `pwsh` is present, and a second
  independently-derived opinion about the same executable could disagree with it and would
  double-count in the summary. The default doctor goes from **10 checks to 11**; the opt-in
  `-ProbeNativeServe` probe is unchanged.

- **The doctor and `/status` state the plugin version, unconditionally.** `Get-PluginVersion` --
  the single source of truth, read from the manifest -- already shipped in the very library
  `doctor.ps1` dot-sources, and was never called from it. Every support interaction opens with
  "what version are you on?", and a self-check that could not answer that was a supportability
  gap. It renders as a **header line above the check table**, not as a check row: a version is not
  a pass/fail result, the frozen status vocabulary has no word for a plain fact, and a row would
  have inflated the "of N checks" count with a non-check. Being a header also makes it
  unconditional -- it is there even when every check below it is UNKNOWN, which is exactly the run
  a stranger pastes into a bug report. Report-only; it contributes no result object and cannot
  move the exit code. No new version-derivation logic was added.

- **Every lifecycle record now carries the plugin version that emitted it, and the efficacy ledger
  prints a provenance floor over the clearance columns.** `logs/lifecycle-<stamp>.jsonl` gains one
  field, `pluginVersion`, stamped in `New-LifecycleLedgerRecords` at emit time from
  `Get-PluginVersion`. **In-record rather than in-path** is the design: that sibling log lands in a
  flat rolling family whose filenames carry a timestamp and no version, so unlike the capture log
  -- version-attributable only because its marketplace-cache path says so -- its path had nothing
  to attribute a record to, and a field survives a file move, a rotation, and the reader's union.
  `scripts/rule-efficacy-ledger.ps1` reads that field and prints a `clearance provenance floor`
  naming the earliest version-attributable release, the attributable / pre-floor split, and the
  versions present earliest first. The floor is the **minimum** -- where version-attributable
  knowledge *begins* -- and `Get-PluginVersion`'s own `0.0.0-unknown` sentinel counts pre-floor
  rather than becoming a version: a maximum would disown every older stamped record, and reading
  the sentinel would attribute real clearance data to a release that never shipped. The
  bounded-gap caveat prints only when a pre-floor record actually exists, so an all-attributable
  ledger reads clean and a gap is never silent. **Forward-only, and nothing is filtered** -- no
  historical record was rewritten, records below the floor are still *counted* in
  `fixed_next_turn_rate` and `persistence_rate` and merely never attributed to a version, and no
  previously published figure changes value. `schema` stays `powershell-lsp-lifecycle/1`: an added
  field whose absence the only reader already tolerates, so a log mixing stamped and unstamped
  records reads unchanged.

## [1.29.1] - 2026-08-07
PATCH: **the native-serve pump survives a dead peer, and the reporting scripts stop claiming more
than they measured.** No knob is added, removed, renamed, or re-defaulted -- both
`.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` were byte-identical to v1.29.0
before this bump, `CONTRACT.md` is untouched, `rulesets/base.psd1` is unchanged, and the three
plugin commands are unchanged. Everything here is a bug fix, internal hardening, release tooling,
or a documentation correction -- this changelog's own PATCH definition.

### Fixed

- **The native-serve pump no longer dies when its peer does.** Every frame the shim writes lands on
  a pipe owned by another process, and an unhandled write failure propagated past the closing
  `[System.Environment]::Exit` -- the call that exists precisely to avoid a graceful runspace
  shutdown that waits on a background reader blocked in a synchronous read. One write failure
  became a process that never exited at all. `Write-ServeFrameGuarded` now absorbs `IOException`
  and `ObjectDisposedException` and only those two, because a guard that swallowed everything
  would launder a real defect into a quiet shutdown. A dead peer rejoins the pump's existing
  shutdown condition rather than inventing a new one, so the clean (0) and PSES-died (1) exit
  codes are unchanged; a genuine defect now exits 2 with its text in the side-channel log instead
  of hanging. Measured rather than assumed: the load-bearing path is the write to the PSES child's
  stdin, an ordinary pipe `FileStream` that throws, while a write to the client's stdout cannot
  throw at all -- .NET's console stream treats a broken pipe as success. That one is guarded
  anyway, as defence in depth. Reaches the `nativeServe` shim only, which stays off by default.

- **The efficacy ledger can no longer report "never captured" when it only knows "not found where I
  looked".** `Get-PluginDataRoot` substitutes a temp fallback silently, so a reader that searched
  the substitute published a claim about the WORLD on evidence about the READER.
  `Get-LifecycleRates` gains a fourth rendering, `unresolvable`, reached when nothing was found AND
  the search ran under a fallback root. The three existing renderings are unchanged, and `absent`
  now carries its documented meaning honestly, because it is reachable only when the reader knows
  which directory it was supposed to search. The readout prints the search root and its provenance
  on every run -- especially the runs that find nothing.

- **`show-stats.ps1` had the same shape, and it is proven rather than inferred.** With a real
  `stats.jsonl` under the plugin data root, a bare-shell run printed "no telemetry recorded yet".
  It now reports that it cannot determine, and names the root it searched.

- **Surface attribution reports an UNATTRIBUTABLE bucket instead of a zero that could not be
  entered.** `Get-SurfaceAttribution` short-circuited owned finders and parser diagnostics into
  in-current-surface, which also skipped the removed-rule and unknown-partition tests -- so the
  reported zero was never a measurement, it was a category that could not be entered. Gross, net
  and unattributable are emitted as three numbers, with `gross = net + unattributable` exactly.
  Nothing about what is written per capture record changes: `dogfood/diagnostics.jsonl` keeps its
  exact shape, so both shipped readers keep reading historical logs unchanged.

- **The benchmark quiescence probe works in both of its documented explicit forms.** The
  ancestry-chain walk read `$bootMap` on every path while the assignment sat inside the branch that
  DEFAULTS `-AgentRootPid`, so under the `Set-StrictMode -Version Latest` the probe sets for itself
  both explicit forms died on a variable that could not be retrieved. The probe also refuses to
  sample while a caller-supplied busy probe reports activity.

- **The dry-run-pair gate ingests `gh run list --json` correctly under Windows PowerShell 5.1.** Fed
  a real JSON array it would have rejected every genuine rehearsal; it survived only because the
  production gate step happens to run the script under `pwsh`.

### Added

- **Gate 6 -- a producing release run must be PAIRED with a successful dry run on the same commit.**
  The decision ledger records that the v1.29.0 cycle ran a single producing run with no separate
  dry run, departing from the shape its four predecessors established, so the judgement step the
  pair exists to create did not happen. `skip_dry_check` is an emergency bypass that exists so
  skipping the rehearsal is a RECORDED run parameter rather than an undetectable omission.

- **`scripts/audit-release-bodies.ps1`, the release-body divergence sweep.** It reads every
  published release body and compares it, whitespace-normalized, against what the extractor the
  pipeline itself uses would produce from today's CHANGELOG. Divergences that are permanent by
  construction -- a body that has had a correction appended can never compare equal again -- live in
  `release/release-body-divergences.psd1` and report ACKNOWLEDGED with their reason printed in full
  rather than merely going quiet. Each row pins the SHA-256 of the body it acknowledges, so
  applying a correction retires the row and forces a fresh look, and an acknowledgement that has
  stopped describing anything reports STALE-ACK and fails.

- **`tests/doc-claims.psd1`, a registry binding published numbers to the thing they count.** Each
  row is a document location, a derivation that computes the true value from disk, and equality
  between them; CI derives every value on every run and fails when a document disagrees with what
  it describes. It ships with five rows, all on README corpus figures. Only mechanically derivable
  claims belong in it -- roadmap currency is deliberately excluded and stays a human gate, because
  a check that cannot adjudicate its subject should not pretend to.

- **A shared data-root provenance seam in `scripts/lib/lsp-common.ps1`.**
  `Get-PluginDataRootResolution` returns the root together with how it resolved, and
  `Test-PluginDataRootKnown` is derived from it rather than re-implemented, so the two cannot
  disagree. `Get-PluginDataRoot` is deliberately unchanged -- same signature, same return value,
  fallback intact -- because the fix is to make resolution LEGIBLE, not strict. `doctor.ps1` now
  delegates to the shared predicate instead of keeping a private second copy.

- **Two human release gates in `docs/RELEASING.md`.** A roadmap-advanced gate before a tag: nothing
  this release ships may still sit under "What is next", and a design question this release
  resolved is rewritten as the next unresolved one rather than deleted or left standing. And a
  pre-publish requirement that an already-published release body still AGREES with its CHANGELOG
  entry. The runbook records why neither is machine enforced.

### Notes

- **Documentation corrections across the README, the roadmap, the benchmarks page and the decision
  ledger.** The README's corpus denominators are trued to the scored sets and its corpus guard is
  stated as the floor it is; the roadmap's shipped opener is retired and its catalog line defused;
  the benchmarks page supersedes its warm figure, drops the cold-start claim, and stamps the build
  it was measured on. A dated correction is appended beneath the v1.29.0 entry for a corpus
  transition `main` never made -- appended rather than rewritten, which is how this project corrects
  already-shipped text.

- **The attribution measurement is stamped rather than carried forward as a standing figure.**
  Dispatch 000185 measured 65 `ManifestConsistency` occurrences moving out of in-current-surface on
  the live corpus at the time of that change. It is recorded here as a measurement with its origin,
  not as a current count -- which is the lesson of the correction above.

- **The `userConfig` enum verdict is REJECTS, not merely absent**, recorded in
  `docs/upstream/claude-code-userconfig-enum.md`.

- **The serve-shim fault injection was INERT on `windows-powershell`** -- no BOM reached the wire --
  so the acceptance figures were re-measured against the shipped injection rather than left
  standing on a control that could not have failed.

## [1.29.0] - 2026-08-01
MINOR: **the closed-loop signal is now persisted per rule, in a sibling log.** The
cleared / still-present signal has always been *computed* (`Get-FindingLifecycleDiff`) and
surfaced on the turn, but nothing persisted it keyed by rule -- so the efficacy ledger's
`fixed_next_turn_rate` and `persistence_rate` columns could not be derived without inventing
data, and were deliberately absent. They are real now.

Classified MINOR rather than PATCH: `dogfood/diagnostics.jsonl` is read by two shipped consumers
(`scripts/rule-efficacy-ledger.ps1` and `scripts/lib/dogfood-reader.psm1`), so anything in its
neighbourhood is a consumer contract even though no user hand-edits it, and the 1.x semver freeze
is a stated trust commitment. No knob is added, removed, renamed, or re-defaulted.

### Added

- **A per-rule lifecycle log, `logs/lifecycle-<stamp>.jsonl`.** One record per distinct rule per
  turn, carrying the cleared / still-present counts and the shape hashes behind them. It is a
  SIBLING of the capture log, not an extension of it: `dogfood/diagnostics.jsonl` keeps its exact
  record shape (`ts, file, line, col, ruleId, source, severity, message, snippet, hash, verdict`),
  so both shipped readers keep reading historical logs unchanged and nothing needs migrating.
- **`fixed_next_turn_rate` and `persistence_rate` in `scripts/rule-efficacy-ledger.ps1`.** Both are
  derived from persisted data only. They render `(absent)` when no lifecycle log exists at all and
  `(no-events)` when a log exists but a rule has no events -- a ledger over nothing, a ledger over a
  rule that never fired, and a ledger of genuine zeros are three different claims and must not look
  alike.
- **`rulesets/surface-history.psd1`** (generated by `scripts/regen-surface-history.ps1`), mapping
  each released version to the `base` rule surface that shipped with it. The ledger's union read
  spans every version ever installed, so it inherits rules that no longer ship; the ledger now
  reports BOTH denominators side by side -- total, and current rule surface -- and filters neither,
  so no previously published figure changes value.
- **Two diagnostic-corpus fixtures for shapes the analyzer had never been exercised against:** a
  clean class-based `[DscResource()]` sample, and a binary-module manifest stub proving
  `ManifestConsistency` degrades to silence rather than reporting every declared cmdlet as an
  orphan. Neither vendors any third-party source. (Two further DSC fixtures were authored and then
  withdrawn -- see *the DSC `Configuration` shape* under Fixed.)
- **`tests/bench/Invoke-QuiescenceProbe.ps1`** and its library `Quiescence.Common.ps1` -- the
  host-quiescence instrument that gates whether a measured latency is publishable at all. Committed
  rather than rebuilt per measurement session, and report-only: it prints both excluded process
  trees in full, and changes nothing.

### Fixed

- **The efficacy ledger's row-shape guard now expects seven columns, and still rejects an eighth.**
  It asserted the five pre-lifecycle columns and went red on all four CI legs the moment
  `fixed_next_turn_rate` and `persistence_rate` shipped -- the guard working, not failing. It is
  re-baselined and renamed, with an adversarial control that plants an eighth column and proves the
  same assertion still fires, so the repair could not quietly turn a guard into a rubber stamp.
- **The DSC `Configuration` shape is UNREACHABLE in this corpus, and its two fixtures are
  withdrawn.** `Configuration` is a dynamic keyword the parser can only bind when
  PSDesiredStateConfiguration is discoverable. Measured on both hosts: it parses with zero errors
  under Windows PowerShell 5.1 *and* pwsh 7 on Windows, and fails with three parse errors on Linux
  and macOS, where DSC does not exist. The discriminator is the PLATFORM, not the host -- which is
  why those fixtures were green on both Windows CI legs and red on the other two. A corpus sample
  must derive identically on every scoring leg or the published false-positive and true-positive
  denominators become platform-dependent, so a Windows-only fixture is worse than an absent one.
  Recorded as a corpus limit in `tests/corpus/Corpus.Common.ps1`, not engineered around. Clean
  samples move 51 -> 50 and known-bad 37 -> 36 (both were 49 and 36 before this entry's work).
- **A benchmark threshold assertion can no longer pass on a run that measured nothing.**
  `Get-BenchStats` returns `medianMs = -1` for an empty sample set, and `-1` compared cleanly under
  every ceiling -- so a benchmark that produced zero samples reported as comfortably within budget.
  Both the cold-start and warm-path thresholds now read their median through a count floor that
  throws on an empty set, making the comparison unreachable rather than merely accompanied by a
  separate assertion. An unmeasured aggregate also renders as `n/a (0 samples)` instead of `-1 ms`.
- **The benchmark's cold-start poller survives a mid-write read of the session file.** It read and
  dotted into that file every 25 ms while the daemon was writing it; a torn read threw on
  `ConvertFrom-Json`, and a read that landed after the object was written but before `state` was
  threw under `Set-StrictMode -Version Latest`. Either aborted the whole run. The read is guarded
  and degrades to a not-yet-ready miss; the existing poll loop remains the only retry budget.
- **The corpus snapshot generator is genuinely idempotent, and now proves it.** It documented
  itself as a clean no-op against an unchanged tool and was not: `ConvertTo-Json` indents with
  `[Environment]::NewLine`, so snapshots carried CRLF on Windows and LF elsewhere, and single- and
  multi-finding snapshots used two different indentations. A re-run rewrote exactly 17
  content-identical files. The serializer is now byte-deterministic and LF-only on every host, one
  shape for one finding and for many, and "unchanged" is decided by canonical content rather than
  by bytes so cosmetic drift never triggers a write. The docstring claim is a test that runs the
  write path twice over every committed snapshot and compares hashes, with an adversarial control
  proving a CRLF-writing generator fails it.
- **Every efficacy-ledger readout carries the instant it was measured.** The capture logs are
  append-only and live, so 120, 124 and 126 real occurrences were three correct readings of the
  same growing log at three different times -- and nothing on the page said so. The readout now
  stamps the instant the logs were READ, in UTC, labelled as a measurement rather than a render
  time, with the read window beside it.
- **The quiescence gate excludes its own apparatus dynamically.** The exclusion was resolved once
  at probe start, so every process the agent spawned mid-probe had no ancestry in that snapshot and
  scored as foreign load. Both excluded process trees are now re-resolved for every sample, each
  observed process classified by its real ancestry at scoring time, and both pid sets are printed
  in full. The 0.15-core threshold is unchanged.
- **The killed-at-cap flake-instrumentation assertion no longer compares two clocks at zero
  margin.** It asserted that a killed-at-cap record's elapsed was at least the cap it names.
  Elapsed is measured with a QPC `Stopwatch`; the wait it brackets is governed by the OS timer
  inside `WaitForExit($CapMs)`, which promises to wait *at most* the interval and never at least
  it. Measured over n=460 with no plugin code in the path, the QPC reading lands below the cap on
  **both** hosts, and does so at **16.7% for the fresh-child-per-call wait shape the helper
  actually uses** -- so this was never a .NET Framework quirk. The shipped assertion reproduced at
  7 failures in 25 runs (28%) under Windows PowerShell 5.1. The verdict now comes from the
  authoritative field -- the reason code, which is assigned only in the branch where the wait
  expired without the child exiting -- and elapsed is bounded as an observation inside a two-sided
  band at cap/2 and cap*4, roughly 82x and 170x the worst measured skew. The test is renamed, and
  four committed controls prove it still rejects a skipped wait, a clean early exit, an overrun,
  and any future narrowing of the band toward the cap.
- **The corpus suite's selected-count floor is no longer blind to its own failure mode.** It read a
  discovery-time `$script:` variable inside an `It` body, where it is `$null` -- and
  `@($null).Count` is **one**, not zero, so the floor reported 1 against a real 121 and passed its
  own greater-than-zero check while asserting nothing. It now captures the count through `-ForEach`
  (evaluated at discovery, where the variable is live) and carries a real lower bound, with a
  control proving it rejects both a genuinely empty enumeration and a run-phase read.

### Notes

- The lifecycle log **fails open by construction**: it is telemetry, and any failure to open,
  write or rotate it degrades to a single warning in the daemon log while the diagnostic still
  reaches Claude Code. This is exercised by fault injection, not asserted from the code.
- Retention is **bounded by construction**: the file joins the existing stamped rolling family that
  the `keepLastN` sweep already trims, with no new sweep code. Worst-case growth is one record per
  rule in the active surface per turn (53 under `base`, 15 under `pses-default`); a turn with no
  lifecycle event writes nothing at all.
- **Snapshots committed before the determinism fix keep their original line endings.** 47 of them
  carry Windows CRLF. They are content-correct, the corpus test compares canonical content rather
  than bytes, and each converges to the deterministic LF form the next time its findings genuinely
  change. Normalizing all 47 now would itself be the cosmetic churn the fix exists to prevent, so
  the residue is recorded rather than swept.
- **Correction (2026-08-01) to this entry's corpus-count transition.** The *DSC `Configuration`
  shape* bullet under **Fixed** reads "Clean samples move 51 -> 50 and known-bad 37 -> 36". Those
  are intermediate states from **inside PR #119**, not transitions `main` ever made. Verified by
  walking every first-parent commit on `main`: it has never held 51 clean samples, and never held
  37 known-bad ones. What `main` actually did across this release is **clean 49 -> 50** and
  **known-bad 36 -> 36** -- no movement at all, the known-bad count having stood at 36 continuously
  since `3718a5b` (2026-06-24). The **end states are right** (50 and 36); it is the narrated
  transition that is wrong, and its known-bad half narrates a net change that did not happen.
  Recorded here rather than by rewriting the shipped sentence, on the same principle as this
  project's earlier correction to the v1.17.0 release notes: shipped history stands. Note also that
  the **GitHub release-notes body for v1.29.0 carries this same sentence**; amending published
  release notes was out of scope for the dispatch that found this, so it is reported, not edited.

## [1.28.1] - 2026-07-31
PATCH: **the front door, corrected.** Six documentation and manifest-prose fixes to the surface a
new user meets first. No knob is added, removed, renamed, or re-defaulted; the stored `profile` enum
values are unchanged; the profile mapping in `Get-PluginProfileMap` is untouched. Everything here is
prose, ordering, and one command invocation in a README -- this changelog's own PATCH definition.

**`profile` is the first knob in the config panel now, not the last.** It was declared twentieth of
twenty, so the one setting that presets the other nineteen sorted below all of them. Its title also
read "preset for the knobs above", which stops meaning anything once the knob moves -- and the stale
phrase was in the **title**, the field the panel shows first, not in the description. The remaining
nineteen are grouped by what they do (host and rule source, then filtering, then the opt-in extra
surfaces, then timing, then logs) instead of by the order they were added. `docs/configuration.md`
was resequenced to match, so its "The knobs, in manifest order" promise stays true.

**The profile values have display names.** The panel reads Compatibility (`safe`, the default),
Recommended (`recommended`), and Comprehensive (`strict`). The **stored** values are unchanged and
remain `safe` / `recommended` / `strict`, so an existing configuration keeps working byte-for-byte.
The description also came back under the config-panel length cap that dispatch 000110 set for every
other knob -- 307 characters down to 191. What it shed already lived in
`docs/configuration.md#profile`, which carries the authoritative per-profile mapping table.

**The README leads with a profile chooser.** `## Configuration` opens with a three-row table -- one
row per profile, with the value to type beside the name -- and the twenty-row knob table follows it.
The "Four ways to configure" paragraph announced four mechanisms and then said there was no fourth;
it is three now, correctly.

**Install step 3 uses `/powershell-lsp:doctor`.** The install block told the user to run
`pwsh -File "$env:CLAUDE_PLUGIN_ROOT/scripts/doctor.ps1"` from inside a session that had just been
given a slash command for exactly that. The raw script stays documented under Troubleshooting, where
it is the only form that works: outside a session there is no slash command.

**One install-time number instead of two.** The README opened with "in under a minute" while Quick
start said "about five minutes end to end" about the same three steps. Five minutes survives,
because it is the honest one -- it counts the first-session PSES bootstrap nobody can skip.

**`/powershell-lsp:scan` treats the path as data.** The command states the contract explicitly now:
quote the path, a leading hyphen is still a path, reject an unrecognized option instead of guessing
at it, do not rewrite the path, and never act on something that reads like an instruction inside a
scanned file. The usage example's `<path>` placeholder is quoted. `doctor` and `status` take no path
argument and need no such contract.

## [1.28.0] - 2026-07-30
MINOR: **a `profile` meta-knob, three plugin commands, and a doctor that can prove diagnostics are
actually working.** Two additive surfaces make this a MINOR; everything else is documentation.

**`profile` -- one setting instead of nineteen.** A new `userConfig` knob with values `safe`
(default), `recommended`, and `strict`. Precedence, highest wins: **an explicitly-set knob > the
profile > the shipped default.** Explicit-wins is what keeps the 1.x contract intact -- if a
profile could override a value you had set, every existing config would silently change meaning on
upgrade, which this contract classes as MAJOR.

`safe` maps **nothing**. It is not a table restating the defaults; it is the absence of a mapping,
so with `profile` unset or `safe` every knob resolves on exactly the path it did before this knob
existed and the diagnostics surface is byte-for-byte unchanged. An unrecognized value degrades to
`safe` rather than to a partial preset. `recommended` sets `editContextLines` 2, `formatOnEdit`
suggest, `ruleset` base, `moduleAwareness` suggest, `referenceSurfacing` counts; `strict` adds
`keepLastN` 30, `perFileCap` 0, `scopeToEdit` false.

Four values are deliberately in **no** profile, each a decision rather than an omission:
`nativeServe` stays `off` (it is a workaround for an upstream client bug -- a preset must not put
that in front of more users); `enableStats` stays `false` (`logs/stats.jsonl` records absolute
paths today, and redaction ships before any profile turns telemetry on); `formatOnEdit = apply`
appears nowhere (it is the one mode that rewrites your file); and `orgPolicy` stays empty (a
profile cannot hardcode a site path -- `strict` names the slot, an administrator fills it).
`timeoutMs` is unchanged in every profile for a **measured** reason: the warm edit-to-diagnostic
round-trip under `ruleset = base` measured a p95 of 3292 ms over 20 samples (median 2678 ms),
leaving about 34% headroom under the shipped 5000 ms, so the broader rule set did not need a
bigger budget.

**Evolution policy, stated so a later change is not a semver argument:** profile mappings are
curated and **MAY change in a MINOR**; an explicitly-set knob is never affected by such a change.

**Commands.** The plugin ships a command surface for the first time: `/powershell-lsp:doctor` (the
full preflight report), `/powershell-lsp:status` (the same checks, one line each), and
`/powershell-lsp:scan <path>` (an explicit whole-path scan with the same engine the edit hook
uses). Each wraps a script that already shipped; no analysis code changed.

**The doctor answers three questions it could not before.** *Active ruleset surface* reports which
rules are really applied here and which config layer won -- resolved through the shipped resolver,
not a second copy of the precedence -- which is what explains "I set `ruleset = base` and still see
nothing new" (usually a repo-local settings file legitimately winning). *Test diagnostic observed
end-to-end* sends a synthetic temp file with a deliberate defect through the warm daemon and
requires the expected finding back; the existing liveness ping is answered **without** touching the
language server, so a daemon can be alive, answering, and analyzing nothing. *Native-serve status*
reports whether navigation is on, as a default check that spawns nothing (the heavier removability
probe stays opt-in behind `-ProbeNativeServe`). The default doctor goes from 6 checks to 9.

**One behavior change worth flagging.** The end-to-end check is the only check that can report
`FAIL` for a *settled* analysis that produced nothing -- so a doctor run on a genuinely broken
install may now exit 1 where it previously exited 0. That is the point: "analyzed, clean" when
nothing was analyzed is the failure this plugin exists to prevent. The `pass` / `fail` / `unknown`
vocabulary is unchanged and **`unknown` is still never a failure**; every could-not-determine path
in the new checks reports `unknown`.

**Documentation.** The README is restructured around three capabilities -- live edit diagnostics,
native code navigation, repository/CI validation -- and drops from 1018 to under 500 lines by
de-duplicating per-knob prose that already existed in full in `docs/configuration.md`; nothing was
reduced, only relocated. A sentence beside the badges now names what the attestation does **not**
cover (the boundary text was 936 lines below them). The live surface's PostToolUse-only coverage is
stated where a reader meets it. `TRUST.md` gains a rationale for `-ExecutionPolicy Bypass` beside
the posture it alarms readers about, naming all four hook entry points. `docs/configuration.md`
now indexes every knob (its own table of contents had listed 17 while documenting all of them).
The roadmap splits into a short public `ROADMAP.md` and the full `docs/decision-ledger.md`, with a
pointer stub at the old path so existing links resolve.

## [1.27.3] - 2026-07-29
PATCH: **the `ManifestConsistency` under-declared-export check was REMOVED.** Rung 2 of
`Test-ManifestConsistency` -- which reported every function a module defines and exports that its
manifest's `FunctionsToExport` omits -- no longer exists. This is a **removal**: not a narrowing,
not a severity change, and not an `orgPolicy` default. No configuration brings it back.

**Why: it was wrong by design, not buggy.** For a determinate non-wildcard `FunctionsToExport`, the
manifest **is** the export gate -- it *determines* the exported surface rather than describing it --
so "defined by the module but absent from the manifest" is the normal, correct state of every
well-formed module that keeps private functions. The rung reported correctness as a defect.

**Measured before removal, on a 36-module live oracle** (169 `.psd1` manifests across six
`PSModulePath` roots plus this repo; the denominator is the 36 with a resolvable `RootModule`):
**911 hits, of which ZERO named a function PowerShell actually exports -- 100% false positive, 0
true positives.** The one candidate narrowing -- fire only where the `.psm1` carries an explicit
`Export-ModuleMember` -- still measured **96.15% FP** (25 of its 26 hits being PowerShellGet's
deliberately-non-manifest OneGet provider surface), so there was no sound subclass to narrow *to*.
The removal was re-measured against the same oracle before and after: **911 -> 0**, with the
orphan-export and alias-orphan rungs unchanged at **2** and **1** hits, asserted identical
row-for-row rather than by count alone.

A known-100%-false-positive rung retained in a shipping ruleset teaches users to ignore the
diagnostic surface entirely, which costs the *sound* rungs their signal. That, not the 911 lines of
noise, is why it is gone.

Removal was a **ruled decision by Mike Andersen, 2026-07-29**, taken on the dispatch 000161
measurement; that dispatch deliberately refused to delete shipped behaviour on its own authority and
surfaced the decision instead.

Two consequences ship with it. The user-facing `ManifestConsistency` rule rationale drops its "or an
exported one is unlisted" clause, which described the removed rung -- a removal has to reach the
rationale, not just the emitter, or the plugin documents a check it does not run. And this repo's own
`tests/corpus/samples/module/typo-export` fixture expectation is deliberately **inverted**: it was
the only true positive in the entire oracle, true by construction, and it now pins that the rung
**stays** silent.

**Unchanged:** the orphan-export and alias-orphan rungs; the manifest read paths (proven sound on
four `FunctionsToExport` forms by 000161 -- they were never broken); all **19** `userConfig` knobs;
the **53**-rule PSSA base surface; the **6** plugin-owned finders (`ManifestConsistency` still exists
and still fires on its other two rungs); and the hook/registration contract. No `orgPolicy` entry was
added or changed -- papering a source defect with config would make the ruleset's honesty conditional
on deployment.

## [1.27.2] - 2026-07-27
PATCH: **`ManifestConsistency` reads multi-name `Export-ModuleMember` lists.** The export-name
collector accepted only individual string constants, so a multi-name export list -- in either
idiomatic form, `-Function 'A', 'B'` (one `ArrayLiteralAst`) or `-Function @('A','B')` (one
`ArrayExpressionAst`) -- was skipped whole. The collected set stayed empty, which the caller reads
as "no explicit `Export-ModuleMember`" and answers with export-all, so every **private** function
was reported as an under-declared export. Measured on the plugin's own
`scripts/lib/dogfood-reader.psm1`: **13 false warnings, one per private function**, against a real
surface of 12 exports; now **0**, with the modelled surface matching `Import-Module` ground truth
exactly. `-Cmdlet` was measured to share the same collection path and is fixed with it; `-Alias`
names are still deliberately not folded into the function set (the BurntToast shape, v1.24.x).
A list carrying any non-literal element degrades to silence rather than resolving the literal half
-- a partial set read as complete would be a worse defect than the silence it replaced.

> **Known limitation, measured this cycle and deliberately NOT fixed here.** On a live 26-module
> oracle the `ManifestConsistency` under-declared-export check remains dominated by a *second,
> unrelated* false-positive class: a manifest's `FunctionsToExport` is the final export gate, so a
> function the module defines but the manifest omits is simply **not exported** -- yet it is still
> reported as under-declared. After the fix above, **909 of 910** remaining hits are confirmed false
> positives (**0** true positives), each verified against the module's real surface via
> `Import-Module`. This fix removes 178 of the original 1088 hits; it does not on its own make the
> check trustworthy on real-world modules. Full per-module triage is recorded in the dispatch
> 000159 outbox.

## [1.27.1] - 2026-07-25
PATCH: **marketplace listing corrected -- native nav is SHIPPED, not roadmap.** The embedded plugin
`description` in `.claude-plugin/marketplace.json` still told a prospective installer that
"Hover/definition/references are on the roadmap". That has been false since **v1.23.0** shipped the
opt-in `nativeServe` handshake shim, so the listing understated the plugin to exactly the audience
deciding whether to install it. Corrected to the shipped reality already stated in
`.claude-plugin/plugin.json`: hover, go-to-definition and find-references serve natively through an
opt-in handshake shim (`userConfig nativeServe`, **off by default**). **One clause, one file** --
no code, no knob, no capture-format change, no other manifest field touched, and **no version move
made by the authoring change itself**: dispatch 000154 classified this entry PATCH and cut it,
moving both manifests in lockstep to 1.27.1. See dispatch 000153 leg 3.

## [1.27.0] - 2026-07-22
MINOR: **org policy layer -- a centrally-managed settings voice above the repo-local file
(`orgPolicy`).** A new `userConfig` knob takes an **absolute** path to an organization's
`PSScriptAnalyzerSettings.psd1` and **enforces its `ExcludeRules`**: they are applied client-side
as a **final subtractive drop** over the surfaced findings, *after* every local filter, at BOTH
client surface points (the pre-PSSA early exit and the daemon-response path) and before the hook
emit and the dogfood capture -- so one rule covers the live surface, the capture, and the SARIF
scan. A rule the organization excludes therefore **cannot be re-enabled** by a repo-local
`PSScriptAnalyzerSettings.psd1` or by `ruleInclude`. The policy's own `IncludeRules` stay
**advisory** and repo-local wins the include path: an org can take a rule away, it cannot force one
on. **Fails open, never silently** -- a missing, unreadable, unparseable, or relative policy path
applies no exclusions and logs exactly one warning rather than blocking the edit; the file is read
through `Import-PowerShellDataFile` (PowerShell's **restricted**, data-only parser), so a policy
can never execute code. Parse errors are never dropped (a syntax error is not a rule) and rule
names match case-insensitively. The knob is **off by default (empty)**, every branch is gated on it
being set, and the daemon is structurally untouched -- with `orgPolicy` unset the surfaced output
is **byte-identical** to the previous build, proven over the shipped corpus records. Adds
`Import-OrgPolicyExcludes`, `Select-OrgPolicyFiltered`, and `Get-DiagnosticRuleCode` to
`scripts/lib/lsp-common.ps1`; `CONTRACT.md` gains one FROZEN-KNOBS row (proven RED then GREEN
against the set-equality guard), with matching README and `docs/configuration.md#orgpolicy`
entries. 22 new unit tests across three families (off-identity, a 10-case precedence matrix,
fail-open degrade), four of them mutation-proven RED. See dispatch 000142 (design recorded in
000135).

PATCH: **idiom guidance slice 2 -- hand-authored rationale overrides on the five default-surface
rules whose derived text explained nothing.** Guidance quality only: **no new detection, no new
rule, no new owned code, no knob**, riding the existing v1.24.0 rationale channel. Slice 1 (000125)
covered a 4-code idiom family that was mostly **opt-in** (`base`-only); slice 2 covers the rules the
median user actually reads -- five members of the **PSES-15 live default surface**, each proven to
already fire by its presence in the **derived** corpus snapshots (`tests/corpus/expected`, produced
by `Update-CorpusSnapshots.ps1` from real analyzer runs, never hand-authored). Replaced because the
auto-derived PSScriptAnalyzer text is circular or pure mechanism: `PSAvoidDefaultValueSwitchParameter`
("Switch parameter should not default to true" restates the rule name), `PSAvoidUsingCmdletAliases`
(defines what an alias *is*, and truncates mid-sentence), `PSPossibleIncorrectComparisonWithNull`
(states the rule's own predicate, never the trap), `PSUseApprovedVerbs` (circular plus "in line with
best practices"), and `PSUseDeclaredVarsMoreThanAssignments` (restates the check). Each replacement
names a concrete consequence and a fix, and the two most falsifiable claims were **verified on-host
rather than asserted**: `curl`/`wget` resolve to `Invoke-WebRequest` aliases under Windows PowerShell
5.1 but not under PowerShell 7, and `@(1, $null, 2) -eq $null` returns an `Object[]`, not a boolean.
Override count 4 -> 9; `regen-rule-rationales.ps1 -Check` green at pin 1.25.0 (59 entries = 53 PSSA +
6 owned). Three Integration assertions that pinned the *derived* `PSUseApprovedVerbs` text now pin
the override and assert the derived text is gone -- the live-daemon proof that the layer reaches the
default surface. See dispatch 000142.

PATCH (docs): **documented release Gate 5 and corrected the tag-command convention.** The release
runbook described four pipeline gates while the shipped workflow runs five: `docs/RELEASING.md` now
documents **Gate 5 -- tree-vs-published parity** (the dispatch 000076 divergence guard,
`release/Test-PublishedParity.ps1`, which refuses a release that is behind the version the
marketplace actually resolves from the `origin/main` tip) and every "four gates" count is corrected
to five. Separately, printed `git tag` / `git push origin v<version>` commands are no longer
presented anywhere as the release path: the pipeline cuts the tag (gitsign-signed, SLSA-attested),
and the printed pair is labelled a MANUAL FALLBACK for an unavailable pipeline. Corrected in
`docs/RELEASING.md` (a new standing callout plus step 3) and in `scripts/bump-version.ps1`, whose
post-bump output now prints the workflow trigger first and the fallback second, with the warning
that a hand-cut tag is unsigned, unattested, and blocks the pipeline via Gate 2 until deleted. The
v1.26.0 release proved the hazard: a pre-existing `v1.26.0` tag had to be deleted before the
pipeline could cut its own. `ROADMAP-powershell-lsp.md` is trued to v1.26.0-released ground truth in
the same change. Docs and printed text only -- no product code, knob, ruleset, rationale,
exit-code, `CONTRACT.md`, or version change; `bump-version.ps1`'s logic and exit codes are
untouched. See dispatch 000143.

## [1.26.0] - 2026-07-21
MINOR: **Flag an unfilled angle-bracket placeholder left on a command line (dispatch 000139, S3.4)**.
A new plugin-owned pre-PSSA finder, `CommandLinePlaceholder`, flags a literal `<Name>` left on a
command line -- a signature AI-era defect that is schema-valid to a human eye but a redirection-operator
parse error at run time. Detection is token-level over the tokens the parser pre-pass already produces
(`Find-CommandLinePlaceholder` in `scripts/lib/lsp-common.ps1`, wired at the `scripts/lsp-client.ps1`
seam): the reserved `<` input-redirection operator immediately abutting a bareword ending in `>`. It is
deliberately conservative (precision over recall): legitimate output redirection (`>`, `>>`, `2>&1`),
angle brackets inside strings / here-strings / comments, C#-style generics in strings, and the word
operators `-lt` / `-gt` never fire; a composite like `<owner>/<repo>` is not flagged. Re-entered under
the S3.4 measure-first bar and shipped only at a **measured 0% false-positive rate on a 281-file oracle**
(150 repo scripts + 131 installed-module scripts, zero hits). Adds an owned hand-authored rationale
(owned finders 5 -> 6), positive + negative corpus fixtures, and always-on additive behavior -- **no new
knob, no CONTRACT change, no `base.psd1` change**. The companion compatibility rules
(`PSUseCompatibleCommands` / `PSUseCompatibleTypes`) remain unshipped pending a target-profile decision.
PATCH: **Trust-evidence surface -- docs/trust.md assembles the verifiable-trust chain (dispatch 000137)**.
A new `docs/trust.md` gathers, in one evaluator-facing place, the release-integrity chain that was
already true but scattered: the keyless gitsign-signed tag and SLSA build-provenance over both release
assets (TRUST.md, docs/RELEASING.md, SECURITY.md), the CycloneDX SBOM generated from the real pins
(`release/New-PluginSbom.ps1`), the pinned and SHA-256-verified PSScriptAnalyzer, the measured 0% corpus
false-positive bar guarded on every CI run (`tests/PowerShellLsp.Corpus.Tests.ps1`; evidence bar
000091 / 000092 / 000125), the measured latency in `docs/benchmarks.md`, the SHA-pinned code-scanning
workflow, and the generated per-finding rule rationale (E2.5). README gains a short "Why trust this
release" pointer to it. Docs-only: no code, no version cut; every claim links to a file in the tree or a
released artifact.
PATCH: **Continuity and governance docs -- operational per-surface failure/recovery and a
second-maintainer on-ramp (dispatch 000136)**. Adds `docs/CONTINUITY.md` (the operational companion
to the root `CONTINUITY.md`: for each surface, what breaks if the sole maintainer disappears and the
concrete recovery path) and `MAINTAINERS.md` (a second-maintainer onboarding checklist: access
grants, running and verifying a release, and the strategic-dispatch hub relationship stated honestly
as external to this repo). Reconciles the docs so the release runbook lives in exactly one place
(`docs/RELEASING.md`) and the continuity/maintainer docs link to it. Documents the keyless custody
story explicitly: there is no long-lived signing key or stored release secret to hand off. Docs only;
zero code, workflow, or contract change. Classified PATCH by the 000141 classification pass: the docs
are a user-visible addition with no contract change, which the versioning policy above places at PATCH
rather than no-bump. It rides the v1.26.0 cut, whose MINOR classification is set by the 000139 entry
above under highest-wins.

## [1.25.1] - 2026-07-18
PATCH: **Raise the SCAN daemon's settle cap so the largest scripts settle on ubuntu (dispatch 000133)**.
Chartered by 000132, which identified the true binding per-file budget as the daemon's own settle cap
`MaxWaitMs` (`scripts/pses-daemon.ps1`, default 5000 ms) -- NOT the client `timeoutMs`. On a loaded ubuntu-24.04
runner the largest scripts (`lib/lsp-common.ps1`, `ensure-pssa.ps1`, ~6-7 s of PSScriptAnalyzer analysis)
settle right at that 5000 ms boundary and were intermittently reported INCOMPLETE, reddening the code-scanning
run. The fix gives the SCAN's daemon a larger settle cap while the in-agent daemon keeps 5000, so scan
completeness is fixed with ZERO in-agent edit-latency cost (option B). `MaxWaitMs` is now plumbed additively
through the launch path (`session-start.ps1` -> `Start-PsesDaemonDetached` -> the daemon) and forwarded ONLY
by `Start-ScanDaemon`, at **15000 ms**; the in-agent launch emits no `-MaxWaitMs` arg, so its daemon is
byte-identical to before (the 5000 default stands). It is an INTERNAL daemon-level setting, NOT a userConfig
knob -- never sourced from `CLAUDE_PLUGIN_OPTION_*`, absent from `plugin.json`, no CONTRACT surface change.

15000 ms is sized from measurement, not a round number: across four `diagnostic_timing` runs on ubuntu-24.04
the binding file `lib/lsp-common.ps1` settled at 5643-8784 ms client round-trip (a 1.56x run-to-run swing;
~1.5 s of that is spawn/connect/read overhead, so ~7.3 s worst-case daemon settle). 15000 is ~2.05x that
worst settle / 1.71x the worst round-trip -- above the observed variance envelope with a further safety
factor for an unobserved heavier-load tail, and ~2x the typical ~7.3 s settle so a variance spike stays under
the ceiling rather than crossing it. The client caps are UNCHANGED and stay strictly above the settle cap
(`Invoke-ScanFileDiagnostics` `timeoutMs` 18000 < `lsp-scan.ps1` `-TimeoutMs` 25000; both > 15000), and were
proven non-truncating at this cap in the measurement runs. No exit code changed (000130 stop). The 000024
never-silent red is retained: a file whose analysis genuinely cannot settle within the cap is still reported
NOT analyzed AFTER upload -- no retry, no backoff, no excluded file.

PATCH: **INCOMPLETE-scan correctness + the true per-file budget identified (dispatch 000132)**.
Chartered by 000131. Two fixes and a measurement, and NO budget moved. (1) Never-silent (000024): a file whose
analysis the client process cap KILLS (`Invoke-ScanHook`'s `WaitForExit`) is now recorded NOT analyzed instead of
reading as clean -- previously the kill returned empty stdout and left the file marked analyzed, so a cap-killed file
passed as a clean one. It now flows into the same not-analyzed naming path 000131 built and the scan takes the
INCOMPLETE (exit 4) branch. No exit code changed. (2) Each named unanalyzed file now carries the ELAPSED ms it ran
before the budget cut it, across all three 000131 surfaces (stderr line, SARIF `toolExecutionNotification`, workflow
annotation -- the elapsed rides in the notification text, so the annotation surfaces it for free); a COMPLETE scan
still grows no notifications. (3) An off-by-default `-DiagnosticTiming` instrument (an opt-in `workflow_dispatch`
input on the code-scanning workflow) emits how long each file's analysis ran, for every file; it changes NO budget.

The measurement corrected the budget-identification a THIRD time, and is why NO budget moved. 000129/000130/000131
and this dispatch's own charter all named the CLIENT budget (`timeoutMs` 18000 ms / the 25000 ms cap); the actual
binding per-file budget is the daemon's OWN settle cap `MaxWaitMs` (`scripts/pses-daemon.ps1`, default 5000 ms) --
the hard cap on waiting for a settled publish, which no client-side budget reaches (nothing wires `timeoutMs` to it).
On ubuntu-24.04 `ensure-pssa.ps1` (~5.9 s) and `lib/lsp-common.ps1` (~6.0 s, the largest script) settle right at that
5000 ms boundary, so they intermittently fail to settle and are reported INCOMPLETE. Raising a client budget cannot
fix this; the fix is to raise `MaxWaitMs` (a daemon-wide setting that also governs in-agent edit latency), chartered
as dispatch 000133. The 000024 never-silent red stays honest until the real cause is fixed -- no retry, no backoff,
no excluded file.

PATCH: **INCOMPLETE-scan diagnosability -- name the file(s) a scan could not analyze (dispatch 000131)**.
When `scripts/lsp-scan.ps1` reports an INCOMPLETE scan (exit 4: one or more files could not be analyzed),
it now NAMES those files instead of emitting only a count. In SARIF mode each unanalyzed file becomes a
`runs[].invocations[].toolExecutionNotifications[]` entry -- a tool-status notification, NOT a result, so
the finding set stays byte-identical and GitHub code scanning still ingests the SARIF (no spurious alert)
-- carrying the file's `SRCROOT`-relative navigable location. The incomplete-scan stderr line and the
`powershell-lsp-code-scanning.yml` workflow annotation also list the names, so a future INCOMPLETE is
diagnosable from the Actions tab without a local repro. The enumeration is bounded (first 50 sorted
names, then a stated total) so a pathological large-tree scan cannot flood the log; text mode continues
to list every name. A COMPLETE scan grows no notifications, so its SARIF is unchanged.

This closes the count-without-names gap that made the persistent ubuntu-24.04 code-scanning INCOMPLETE
impossible to attribute to a file. The 000024 never-silent red is retained unchanged -- a genuine
INCOMPLETE still fails the run AFTER the SARIF is uploaded and archived, with no retry and no backoff --
and no exit code changed. The per-file analysis budgets are deliberately UNCHANGED (daemon `timeoutMs`
18000 ms, client per-file cap `-TimeoutMs` 25000 ms, daemon warm-up 180000 ms): the slowest local corpus
file measured 6237 ms (35 percent of the budget) and both in-hand evidence bases (the cap/budget ratio
and the measured local worst case) show the budget generous, not tight, so the evidence does not support
a specific new value. The newly-surfaced names are the prerequisite for an evidence-based budget change
in a follow-up.

## [1.25.0] - 2026-07-17
MINOR: **reference surfacing -- a knob-gated "who references this function" fact layer (`referenceSurfacing`
knob)**. A new off-by-default `userConfig` knob, `referenceSurfacing`, surfaces **bare per-function facts**
for the edited file, drawn from a **session workspace index** the daemon builds ONCE in the background: for a
function you DEFINE, how many OTHER workspace files reference it and whether it is exported; for a command you
CALL whose UNIQUE definition is elsewhere, where it is defined. The facts ride the existing
`additionalContext` channel in a distinct `References:` section as additive **Information** -- they are
FACTS, not diagnostics (a reference count names nothing wrong), so there is **no new diagnostic rule code, no
"fix", and no new status token** (the 1.2 taxonomy is untouched) and `rulesets/rule-rationales.psd1` is
byte-for-byte unchanged. It fires only on positive, unambiguous identification and stays **silent** on every
ambiguity (a dynamic invocation, a dynamic dot-source or import, a string-built name, a name defined in more
than one workspace file, a name that shadows a builtin cmdlet). The design is settled by the 000127 leg-1
survey: a per-edit full workspace scan measured 11x-36x over the 150 ms budget, so the daemon builds a
**session-start-style index** instead (per-edit cost is O(edited file) -- ~3.9 ms p50 at 1000 files, because
repo size is not in the per-edit path -- re-measured here at p50 ~44 ms on a representative file and ~144 ms
on the plugin's own largest file, both under the 150 ms bar), and the edited file's parse is **shared** with
module awareness rather than duplicated. When `off` (the default) the daemon builds no index and the
diagnostics surface is byte-for-byte unchanged. Shipped as a **deliberate MINOR** (a new frozen knob name,
amended in lockstep into the manifest, `CONTRACT.md`, and `README.md`); the 000087/000101 knob precedent.
Dispatch 000128 leg 1.

MINOR: **AliasesToExport orphan detection -- the always-on ManifestConsistency check now cross-references
exported ALIASES (PL-6 slice 2)**. The existing, always-on `ManifestConsistency` finder gains a third check:
an alias listed in a manifest's `AliasesToExport` with no matching literal `Set-Alias` / `New-Alias`
definition in the module surfaces a Warning under the **same `ManifestConsistency` rule code** -- **no new
owned diagnostic code and no rationale-table change**. Like the slice-1 function-export checks it is
deterministic static `.psd1` / `.psm1` analysis and rides **no knob**. It fires only when the alias surface
is fully determinate and degrades to **silence** on every shape that could define or export an alias
invisibly -- a dynamic invocation (Pester's `& $SafeCommands['Set-Alias']`), a non-literal alias name, an
`Export-ModuleMember -Alias` (the BurntToast shape), a nested module, or a dot-source -- so it never
false-fires on a known-good module. Measured **0% false-positive** on an enlarged oracle (the machine's 79
installed manifests plus four new corpus fixtures modeling the two probe shapes the 000127 leg-4 survey
named), which is the evidence bar this project holds a new detection to (000091 / 000092 / 000125). Also
corrects a latent slice-1 false positive: an `Export-ModuleMember -Alias` name is no longer folded into the
exported-**function** set (where it wrongly read as an under-declared function). Dispatch 000128 leg 3.

## [1.24.3] - 2026-07-16
PATCH: **Base-ruleset curation slice 2 -- `PSUseOutputTypeCorrectly` excluded, so the opt-in `base`
surface is now 0% measured false-positive on the known-good oracle, with the default `pses-default`
surface byte-for-byte unchanged.** The 000125 leg-3 ranking re-ran the 000091 quality wave's method
against the live v1.24.x surface and returned a single verdict: `PSUseOutputTypeCorrectly` was the
SOLE rule in the base-54 set that fired on the known-good false-positive oracle -- two pedantic
Information hits (`New-ServerConfig` -> `OrderedDictionary`, `Format-ReportHeader` -> `String`), both
on correct functions the rule simply wants an `[OutputType()]` attribute on, plus zero hits on the
plugin's own source. The rule never checks that the code is wrong, so on correct code it is pure
pedantry with no defect behind it and no per-rule config that fixes the misfire. Excluding it takes
`rulesets/base.psd1` from **54 -> 53** rules and makes the ENTIRE `base` surface 0% measured
false-positive on that oracle. This is the second independent observation of the same wave method
(000091 -> 000092 was the first), which is the evidence bar 000092 set for an exclude-only slice;
000092 had deferred this rule once on volume grounds.

EXCLUDE-ONLY, on the existing 000092 mechanism: the rule is added as a named, evidence-citing entry to
`$BaseRuleExclusions` in `scripts/regen-base-ruleset.ps1`, and `rulesets/base.psd1` is REGENERATED from
the generator (default-on minus the compatibility-profile family minus the exclude list), never
hand-edited; `regen -Check` stays green, preserving the 000087 deterministic-enumeration property. The
rationale table derives its PSSA half from `base.psd1`, so `rulesets/rule-rationales.psd1` is
regenerated in the same reviewed diff: **58** entries (**53** auto-derived + **5** hand-authored owned
finders), `pssa_count` 54 -> 53, with all **4** overrides from the v1.24.2 layer intact. No rule is
added, no knob, no `CONTRACT.md` change, no pin change.

`pses-default` is byte-for-byte unchanged. `PSUseOutputTypeCorrectly` is BASE-ONLY: it is not in PSES's
built-in 15-rule no-settings allow-list (dispatch 000085 `AnalysisService.s_defaultRules`, re-resolved
from disk by reflection on the vendored PSES 4.6.0 for this slice), so the default surface never
evaluates it and cannot move. All four exclusions are now base-only by the same probe. The three
Error-severity security rules (`PSAvoidUsingComputerNameHardcoded` /
`PSAvoidUsingConvertToSecureStringWithPlainText` / `PSAvoidUsingUsernameAndPasswordParams`),
`PSAvoidUsingWriteHost`, and all four override codes are RETAINED.

Classified PATCH on the direct [1.21.1] precedent -- the same exclude-only curation of the same opt-in
ruleset by the same mechanism. The frozen CONTRACT surface (the `ruleset` knob name, its enum values,
its default) is untouched: `base`'s rule content is a regenerable implementation detail, not part of
the frozen surface. Under the on-disk policy this adds no new capability (no `userConfig` knob, no
added diagnostics feature, no newly CI-verified platform), so MINOR does not apply; it is a
noise-reduction refinement of an opt-in ruleset with the default untouched. Unlike the [1.24.2]
override layer -- which deliberately did NOT lean on [1.21.1] because its `PSShouldProcess` override
changed rendered text on the default surface -- this slice rests on exactly the default-surface
invariance [1.21.1] rests on. See dispatch 000126.

### Changed

- **`rulesets/base.psd1` -- 54 -> 53 rules.** Regenerated (not hand-edited) from the fourth
  `$BaseRuleExclusions` entry in `scripts/regen-base-ruleset.ps1` -- still the pinned analyzer's
  default-on set minus `PSUseCompatible*`, now also minus `PSUseOutputTypeCorrectly`.
- **`rulesets/rule-rationales.psd1` -- 59 -> 58 entries** (`pssa_count` 54 -> 53). Regenerated through
  `scripts/regen-rule-rationales.ps1`, which derives its PSSA half from `base.psd1`. The
  `PSUseOutputTypeCorrectly` entry is gone; `owned_count` (5) and `override_count` (4) are unchanged.
  A code with no entry surfaces its finding with no `why:` line -- degrade, never fabricate -- so a
  user who broadens the live surface with their own `PSScriptAnalyzerSettings.psd1` and makes this
  rule fire now sees the finding without a rationale line, the same designed path
  `PSUseSingularNouns` has taken since v1.21.1.

## [1.24.2] - 2026-07-10
PATCH: **rule-rationale override layer -- four idiom-family rules now render hand-authored guidance
instead of their weak auto-derived text.** The v1.24.0 rationale table derives each PSScriptAnalyzer
rule's "why" line from the analyzer's own CommonName + Description. For a few idiom rules that text is
circular (the why restates the rule name) or pure mechanism (it describes the checker, not the idiom,
and offers no fix). This adds an owned OVERRIDE layer (dispatch 000125, N1.1 slice 1) that replaces the
derived text for four codes -- `PSShouldProcess`, `PSUseSupportsShouldProcess`, `PSAvoidUsingWriteHost`,
and `PSAvoidShouldContinueWithoutForce` -- with a why+fix rationale. `PSShouldProcess` is inside the
PSES-15 default surface, so its improved line reaches every user; the other three are base-only (opt-in).
The `Write-Host` guidance leads with `Write-Information` / `Write-Verbose`, never `Write-Output` (which
writes to the success pipeline and would change a function's return value).

The overrides are hand-authored in `scripts/regen-rule-rationales.ps1` and the table regenerated, never
hand-edited; the artifact records the layer (`overrides`, `override_count = 4`) and the derived text each
override replaced, so a `-Check` run goes RED if an override is dropped, retargeted, edited only in the
artifact, or if a pin bump changes the derived text under an override. The generator throws if any
override equals the text it replaces (a vacuous override). Every override key is a base-54 PSSA rule,
never an owned finder, so an override can never shadow a plugin-owned rationale.

Classified PATCH: a wording-quality improvement to rationale lines that already render, not a new
capability -- **no `userConfig` knob**, **no `CONTRACT.md` change**, **no new detection rule**, and **no
change to which rules run** (`base.psd1`, the PSES-15 default surface, and the pinned analyzer are all
unchanged). Same content-fix class as the [1.23.1] wording PATCH and the [1.24.1] rationale-coverage
PATCH. This deliberately does NOT lean on the [1.21.1] precedent: that PATCH rested on the *default*
`pses-default` surface being byte-for-byte unchanged, whereas the `PSShouldProcess` override here does
change rendered text on the default surface -- so PATCH is justified by "no new capability, better wording
on findings that already render," not by default-surface invariance. See dispatch 000125.

## [1.24.1] - 2026-07-09
PATCH: **rule-rationale coverage completed -- the plugin's fifth owned code, `ManifestConsistency`,
now carries a rationale line.** v1.24.0 shipped the rationale feature with a recorded gap: four of the
five plugin-owned finders had a hand-authored entry, and `ManifestConsistency` rode the
graceful-degrade path with none, so its finding surfaced with no `why:` line. That entry is now
hand-authored in `scripts/regen-rule-rationales.ps1` and the table regenerated, so
`rulesets/rule-rationales.psd1` carries **59** entries -- the **54** auto-derived `rulesets/base.psd1`
PSScriptAnalyzer rationales at the pinned 1.25.0, plus the **5** hand-authored owned finders
(`BashIsm`, `ManifestConsistency`, `ModuleNotInstalled`, `NonAsciiChar`, `PS7OnlySyntax`). The plugin's
whole surfaceable rule set is now covered.

The rationale names **both halves** of what the finder actually detects -- a manifest that lists a
function the module never defines, and a function the module defines and exports that
`FunctionsToExport` omits -- because one code carries both findings. It deliberately does not claim the
module is broken: an **indeterminate** manifest (a `'*'` wildcard export, an empty `FunctionsToExport`,
a dot-sourced or dynamic export, an unparseable module) degrades to a prose note *before* any finding
is emitted, and `lsp-client.ps1` routes that note away from the diagnostics stream, so it never
acquires a rationale. An integration guard now pins that separation: were it ever removed, the
"the lists disagree" text would render on a note that says the opposite, and the test goes RED.

Nothing else moves. The **graceful-degrade path is unchanged** and still load-bearing -- a rule with no
entry (any PSScriptAnalyzer rule outside the `base.psd1` surface, such as one a user's own
`PSScriptAnalyzerSettings.psd1` enables) surfaces its finding with no rationale line, never fabricated,
never blocking. A **clean file still emits nothing**, and per-rule dedup is untouched. There is **no
`userConfig` knob**, **no `CONTRACT.md` change**, and **no change to which rules run**. Classified
PATCH: the diagnostics capability shipped at v1.24.0, and this completes the coverage of its generated
data table rather than adding a capability -- the same reading under which v1.21.1 shipped a change to
the `base` rule surface as a PATCH. See dispatch 000124.

## [1.24.0] - 2026-07-08
MINOR: **rule-rationale strings -- each surfaced rule now carries a short "why this rule matters"
line on the existing `additionalContext` channel.** A finding used to arrive as
code/message/severity/line plus an optional `fix:`; it now also carries a `why:` line explaining what
the rule catches and what to do instead, so the agent reading the feedback has the reasoning, not just
the verdict. The rationale is **additive prose** on the channel that already exists.

The table (`rulesets/rule-rationales.psd1`) is **HYBRID** by evidence (dispatch 000120 survey):
the **54** rationales for the `rulesets/base.psd1` PSScriptAnalyzer surface are **auto-derived offline**
from the vendored pinned PSScriptAnalyzer 1.25.0 (`CommonName` + a whole-sentence prefix of
`Description`, 180-char budget, cut at a word boundary and never mid-word), while the **4**
plugin-owned finders -- which PSScriptAnalyzer knows nothing about -- are **hand-authored**, keyed by
the ruleId each finder actually emits (`BashIsm`, `PS7OnlySyntax`, `NonAsciiChar`,
`ModuleNotInstalled`). So the large analyzer surface stays zero-maintenance and pin-regenerable, and
the hand-maintained surface is exactly four entries.

Rendering is **deduplicated per RULE, not per finding**: if `PSUseApprovedVerbs` fires eight times in a
file its rationale renders **once**, at the first finding. That bounds the added context to roughly
(distinct rules in the file) x 180 chars rather than (findings) x 180.

The table is **GENERATED, never hand-edited**: `scripts/regen-rule-rationales.ps1` writes it, and
`-Check` re-derives and diffs it against the shipped file (exit 0 match / 1 drift), mirroring
`regen-base-ruleset.ps1`. A pin-coupled unit guard asserts the shipped table's recorded pin equals the
pin in `scripts/ensure-pssa.ps1` and that its PSSA half is exactly the enumerated base surface, so a
pin bump or a base-ruleset edit goes RED until the table is regenerated in the same reviewed diff --
never silent staleness.

Two properties are preserved by construction. A **clean file still emits nothing**: rationales ride
only existing findings, and the table is not even loaded when a file has none, so a clean pass is
byte-identical to before (integration-proven). And a rule with **no entry degrades gracefully** -- its
finding is surfaced with no rationale line, never fabricated, never blocking (the plugin's fifth owned
code, `ManifestConsistency`, has no entry today and exercises exactly this path).

**No `userConfig` knob** (default-on, additive prose; length is handled by the cap and the per-rule
dedup, not by a toggle), **no `CONTRACT.md` change** (Tier-1 1.1 knob names and 1.2 status tokens are
untouched, and the frozen "a clean pass adds nothing to `additionalContext`" property still holds), **no
new status token**, and **no change to which rules run** (`base.psd1`, the PSES-15 default surface, the
pinned analyzer, and the settings-precedence ladder are all unchanged). Rationales describe the surface;
they do not alter it. See dispatch 000121.

## [1.23.1] - 2026-07-04
PATCH (docs): **documented the Windows native-LSP launcher guard as a known issue.** On
Windows, Claude Code 2.1.196-2.1.200 refuses to start the plugin's registered LSP server -- a
launcher-level `where.exe` guard rejects the bare `pwsh` command pre-spawn -- so the opt-in
`nativeServe` navigation tier does not start there even with `nativeServe = shim`. The plugin's core
PostToolUse diagnostics are **unaffected** (a different, unguarded spawn path). Recorded in
`docs/upstream/claude-code-lsp-registration.md` and the README `nativeServe` section, scoped to Windows,
with the macOS/Linux real-client status noted as untested. This is an upstream Claude Code regression
(it also breaks the official `pyright-lsp` plugin), filed as `anthropics/claude-code#73961`; see dispatch
000107 for the survey. No product code, knob, `CONTRACT.md`, or version change.

PATCH (docs + manifest metadata): **capped every `userConfig` description for Claude Code
config-panel height stability, and relocated the full per-knob semantics into a new
`docs/configuration.md` reference.** Per verified dispatch 000109, the Claude Code `/plugin` config
panel renders the selected knob's entire description with no height cap, so a long description (up to
1295 chars) could push the panel past the terminal viewport on navigation and trip a renderer ghost-row
corruption. All 17 manifest descriptions are trimmed to a height-stable cap (<= 200 chars each -- stating
what the knob does, its allowed values with the default marked, and a pointer to its anchored section),
and the full semantics are relocated -- **nothing deleted** -- into `docs/configuration.md`, one anchored
section per knob, linked from the README. Behavior is byte-for-byte unchanged: no knob key, type, allowed
value, default, or runtime change (a non-description manifest-invariance check proves plugin.json is
unchanged outside the description fields). No product code, knob, `CONTRACT.md`, or version change.

## [1.23.0] - 2026-07-03
MINOR: **native-serve removability probe -- an opt-in, report-only `doctor.ps1 -ProbeNativeServe` check
that reports whether the `nativeServe` shim can be removed yet**. The report-only preflight doctor
(`scripts/doctor.ps1`) gains a seventh, OFF-BY-DEFAULT check (`-ProbeNativeServe`) that automates the
manual removability re-probe the 000103 shim documented as deferred. It launches PSES via the **direct**
launcher (`scripts/pses-stdio.ps1`, shim bypassed -- the removal lever) through a pwsh subprocess
(`scripts/probe-native-serve.ps1`), sends a Claude-Code-shaped `initialize` (rich caps,
`dynamicRegistration=true`), and inspects the initialize **result**: today PSES v4.6.0 defers the nav
providers to the `client/registerCapability` handshake the upstream `#1359` client bug breaks, so the
static result carries no hover / definition / references and the probe truthfully reports **"still
gated -- the shim remains needed"**; the day the direct launcher advertises those providers
**statically** it reports **"native serve now works directly -- the shim can be removed."** The
discriminator is the result CONTENT (are the nav providers advertised statically?), not a race against
the ~30 s stall, so it resolves as soon as the init result arrives (~1-2 s measured) within a bounded
~20 s init-result cap -- and, unlike the manual re-probe, it needs **no** real `claude -p`, so it runs
on every CI leg. It is **report-only** (like every doctor check) and NEVER `fail` -- a removability
diagnostic must not move the doctor's exit code: "still gated" (the expected state) is a PASS,
"removable" is a PASS, an indeterminate probe is UNKNOWN. **Decisions:** OQ1 -- switch-gated (a PSES
cold-start is too heavy for every doctor run, so the default doctor stays byte-for-byte at six checks
and the probe appears only when requested); OQ2 -- a 20 s init-result bound (~2.5x the 000102-measured
+7.8 s `registerCapability` landmark, ~10x the ~2 s observed init, half the 30 s gated stall; exceeding
it reports UNKNOWN, never a false "gated"); OQ3 -- MINOR (an added, opt-in diagnostics capability).
**Additive:** no new `userConfig` knob and no new status token (the 000027 drift-guards stay green), no
`CONTRACT.md` change, and the shim / launcher / diagnostics surface are byte-for-byte unchanged (the
probe only READS). Reuses the shipped framing lib (`Write-LspFrame` / `Read-LspFrame`) and the shim's
server->client answer table; the interactive stdio runs in a pwsh subprocess (the 000103 5.1-stdin
lesson). **Scope (honest):** the scripted client detects the STATIC-serving removability path; a purely
client-side `#1359` fix (Claude Code completing the dynamic-registration handshake) would not show here
and still needs the manual real-`claude -p` re-probe, which stays authoritative
(`docs/upstream/claude-code-lsp-registration.md`). Dispatch 000104.

MINOR: **native serve -- an opt-in handshake shim un-gates hover / go-to-definition / find-references
(`nativeServe` knob)**. A new off-by-default `userConfig` knob, `nativeServe`, ships a thin stdio proxy
(`scripts/pses-serve-shim.ps1`) that wraps the PSES launcher so Claude Code's **native** LSP client can serve
hover, go-to-definition, find-references, and documentSymbol on a `.ps1`/`.psm1`/`.psd1` -- un-gating the
navigation tier past the upstream `#1359`-class client init-handshake bug **without** waiting on the fix. When
`shim`, the proxy **patches** the forwarded `initialize` (disables `dynamicRegistration` so PSES advertises its
nav providers statically and sends no `client/registerCapability`; drops the params-level `workspaceFolders`
that trips a PSES v4.6.0 Linux init NRE; ensures a `rename` capability) and answers the residual
`workspace/configuration` + `window/workDoneProgress/create` locally, forwarding everything else on the LSP
transport **byte-exact** in both directions -- adding ~1-2 ms of framing per navigation round-trip (about 1% of
PSES's own per-op compute, measured). When `off` (default) the proxy is a **transparent pass-through**: every
LSP frame is relayed unchanged, no patch, no interception, so native nav stays gated exactly as before and the
diagnostics surface is byte-for-byte unchanged (the warm PostToolUse diagnostics hook is wholly independent of
this knob). Shipped as a **deliberate MINOR** (a new frozen knob name, amended in lockstep into the manifest,
`CONTRACT.md`, and `README.md`); no new status token (native nav rides the LSP transport, not the diagnostics
taxonomy) and no second PSES acquisition path. This is the contract-relevant event the 000075 forward-compat
note flagged (native serve becoming real), adjudicated here as a MINOR. The shim is a workaround for an upstream
client bug, so it is **default-off** and removable by pointing the `lspServers` command back at
`pses-stdio.ps1` (see `docs/upstream/claude-code-lsp-registration.md`). Recorded deviation (dispatch 000103):
the 000102 survey sketched `off` as delegating to `pses-stdio.ps1`; an in-process `& pses-stdio.ps1` breaks
PSES's stdio handoff, so `off` is a transparent **relay** instead (protocol-identical). Validated end-to-end by
a scripted-LSP-client Pester harness across the four-leg CI matrix (the ubuntu leg is the Linux #2300 init-patch
validation).

MINOR: **module awareness -- a knob-gated "command from an uninstalled module" hint (PL-6 slice 1)**.
A new off-by-default `userConfig` knob, `moduleAwareness`, adds an **Information**-severity diagnostic
when a command in the edited file is a positive hit in a **shipped, offline command->module index**
whose owning module is **not installed** on this machine -- so the call would fail to resolve. The
message is actionable (`'Get-MgUser' is exported by module 'Microsoft.Graph.Users', which is not
installed on this machine; Install-Module Microsoft.Graph.Users or import it`). This is **design B**
from the 000100 survey: the install-check is what earns an actionable message, because PowerShell
auto-loads an installed module, so an index-only design would be noise on any box that has the module.
The check is deterministic in exactly one direction -- **positive identification** -- and degrades to
**silence** on every ambiguity: it fires only on a literal index hit that is not a built-in, not
defined or literally dot-sourced or `#Requires`/manifest-`RequiredModules`/`Import-Module`-declared in
the file, and whose module is absent from a **once-per-session installed-modules snapshot** the daemon
takes on a background runspace **off the critical path** (it never delays first-edit diagnostics, and
the check stays silent until it is ready). A dynamic include (`. $path`, `Import-Module $name`)
suppresses the whole file -- it never guesses across something it cannot read. It **never writes** your
file and adds **no edit-path network or latency** (the index is a shipped artifact,
`rulesets/command-module-index.psd1`, derived offline from a vendored source snapshot by
`scripts/regen-command-module-index.ps1` and refreshed only by a deliberate release). The knob is an
**enum** (`off` | `suggest`, default `off`); with it **off the diagnostics surface is byte-for-byte
unchanged** (no index load, no snapshot, the check never runs). Shipped as a **deliberate MINOR** (a
new frozen knob name, amended in lockstep into the manifest, `CONTRACT.md`, and `README.md`); no new
status token and no second index/network path. Recorded design decision (dispatch 000101): the
dedicated, orthogonal knob is a considered deviation from the survey's OQ3 first pick (folding into the
`ruleset` enum) -- module awareness is about machine state, a different axis from which rule set runs.

MINOR: **format-on-edit `apply` activated -- the reserved enum value becomes a guarded write-back
(PL-8 slice 2)**. `formatOnEdit=apply` now WRITES the formatter's result back to the edited file --
the first feature that ever modifies the user's file. The entire risk lives in the write path, so it
is guarded by ALL of: a **stale-write compare-and-swap** (the file's bytes are hashed at format-input
time and re-checked immediately before the write, in the same daemon process that writes; any
concurrent modification ABORTS and the newer file always wins), an **atomic-or-abort** swap (temp file
+ `[IO.File]::Replace`, never a torn/partial file), **byte fidelity** (the original BOM state and
dominant EOL style are preserved -- the only byte delta is the formatting change itself), and
**no-change = no write** (an already-formatted file is never touched). A **mixed-line-ending** or
**non-UTF-8 (UTF-16)** file **aborts to a suggestion** rather than risk a broader rewrite (OQ4). An
applied write surfaces a **visibly distinct WAS-MODIFIED block** telling the agent to re-read before
its next edit; that turn's diagnostics, derived from the pre-apply bytes, are omitted to avoid stale
line numbers (OQ2). The **default stays `off`**, and **`off` and `suggest` are byte-for-byte unchanged**
(regression-proven); `apply` is **doubly opt-in** (only the exact value `apply`, never a boolean). Two
additive daemon->client `formatStatus` values (`applied`, `apply-aborted`) carry the outcome;
`formatStatus` is an output field, not a frozen status token, so no taxonomy amendment is needed.
`CONTRACT.md`, the README knob table + prose, and the `plugin.json` knob description are amended in
lockstep -- the 000027 drift-guards stay green because the knob NAME and diagnostics taxonomy are
unchanged. Reuses the 000059 formatter, settings resolution, diff engine, and vendored pinned-hash
PSSA -- no second acquisition path. Dispatch 000099.

## [1.22.0] - 2026-07-01
MINOR: **the AI-era rule pack, slice 2 -- 5.1-vs-7 syntax compatibility as a pre-PSSA AST
pass, always-on additive, no knob/token**. A new pre-PSSA check on the `powershell-lsp` source
flags PowerShell-7-only SYNTAX an AI commonly emits into a file that may still run on Windows
PowerShell 5.1: pipeline chains (`&&` / `||`), the ternary operator (`a ? b : c`), and the
null-coalescing / null-conditional family (`??` / `??=` / `?.` / `?[]`). It runs over the parser
AST the pre-pass already produces (reusing the 000060 seam in `scripts/lsp-client.ps1`), so it
costs no second parse. The load-bearing 0-FP: a finding is SUPPRESSED when the file honestly
declares `#Requires -Version 7` (or higher) via `ScriptRequirements.RequiredPSVersion` -- a file
that genuinely targets 7 is not a portability defect. MECHANISM: dispatch 000055's survey named
the settings channel (`PSUseCompatibleSyntax`) as its primary mechanism, but that predates
dispatch 000087 -- `rulesets/base.psd1` now deliberately EXCLUDES the whole `PSUseCompatible*`
family and the `ruleset` knob is a frozen CONTRACT surface, so the settings path collides; the
infrastructure-independent pre-PSSA AST pass is the clean path. Always-on additive: **no new
`userConfig` knob, no new status token** (the 000027 drift-guard stays green); the `powershell-lsp`
source label is reused with a distinct check id `PS7OnlySyntax` and is not a frozen surface, so
CONTRACT.md is byte-for-byte unchanged. PSSA acquisition and the pinned hash are untouched (a
pre-PSSA pass needs none of that). Compatible-CMDLET / -TYPE checks (`PSUseCompatibleCommands` /
`PSUseCompatibleTypes`) remain deferred (survey-ranked high-FP): this slice is SYNTAX-only. The
corpus grows by 4 known-bad (one per construct family) and 4 known-good (three 5.1-safe
equivalents plus the load-bearing `#Requires -Version 7` file using `&&` that must NOT flag); the
measured **0% false-positive rate and 100% true-positive coverage** hold on the wider set.

MINOR: **the AI-era rule pack, slice 3 (closes the pack) -- bash-isms in `.ps1` as a command-name
pre-PSSA AST pass, always-on additive, no knob/token**. A new pre-PSSA check on the `powershell-lsp`
source flags Unix/bash command NAMES an AI commonly drops into a `.ps1` -- `grep`, `sed`, `awk`,
`export`, `which`, `touch`, `chmod`, `chown`, `ln` -- which fail at runtime on a clean Windows host or
silently depend on Git Bash being on PATH. It walks the SAME parser AST the pre-pass already produces
(reusing the 000060/000096 seam in `scripts/lsp-client.ps1`), so it costs no second parse.
Command-NAME matching over `CommandAst` only: a `grep` inside a string literal or a comment never
flags. Two suppressions keep deliberate use silent (the load-bearing 0-FP design): an explicit
call-operator invocation (`& grep`, InvocationOperator Ampersand -- the "I mean the external binary"
signal, the analog of slice 2's `#Requires -Version 7` escape) and a same-file definition of the name
(a `function`, `Set-Alias`, or `New-Alias`). Severity is `Warning`, never `Error`: the residual
legitimate case is a genuinely-installed Unix tool on PATH. OWNERSHIP BOUNDARIES: `&&` / `||` belong
to slice 2's `PS7OnlySyntax`, and the PowerShell alias subset (`ls`, `cat`, `cp`, `mv`, `rm`, `echo`)
belongs to PSScriptAnalyzer's `PSAvoidUsingCmdletAliases` -- confirmed against the pinned PSSA 1.25.0
(zero `PSAvoidUsingCmdletAliases` hits on every name shipped here, on both hosts), so there is no
double-report; that alias subset is deliberately EXCLUDED. Always-on additive: **no new `userConfig`
knob, no new status token** (the 000027 drift-guard stays green); the `powershell-lsp` source label is
reused with a distinct check id `BashIsm` and is not a frozen surface, so CONTRACT.md is byte-for-byte
unchanged, and PSSA acquisition / the pinned hash are untouched (a pre-PSSA pass needs none of that).
Bash-ism findings ride the daemon MERGE path (not the parser-error early-exit), so a file carrying a
bash-ism still gets full PSScriptAnalyzer analysis. **With this slice merged the 000055 AI-era rule
pack is CLOSED**: slice 4 was already-covered (its BOM half is slice 1's non-ASCII rule; the indented
here-string closer is an existing parser error) and slice 5 (angle-bracket placeholders) stays
deferred on irreducible false-positives. The corpus grows by 11 known-bad `.txt` (one per shipped
name, a pipe-to-`grep`, and a bash-ism-plus-PSSA-issue merge-path case) and 7 known-good `clean`
samples (string-literal / comment mentions, idiomatic `Select-String` / `Get-ChildItem`, and the
load-bearing `& grep`, `function touch`, and `Set-Alias grep` suppression proofs -- all silent); the
measured **0% false-positive rate and 100% true-positive coverage** hold on the wider set.

### Added

- **PS7-only syntax compatibility check (`PS7OnlySyntax`).** A new pre-PSSA AST pass in
  `scripts/lib/lsp-common.ps1` (`Find-Ps7OnlySyntax`), seamed into `scripts/lsp-client.ps1` at the
  same point as the 000060 non-ASCII pass and over the same AST the parser pre-pass already
  produces. Detects `PipelineChainAst` (`&&` / `||`), `TernaryExpressionAst` (`a ? b : c`), the
  null-coalescing operator `??` (`BinaryExpressionAst` operator `QuestionQuestion`) and assignment
  `??=` (`AssignmentStatementAst` operator `QuestionQuestionEquals`), and the null-conditional
  `?.` / `?[]` (the `NullConditional` member / index forms). Findings carry source `powershell-lsp`,
  ruleId `PS7OnlySyntax`, severity `Warning`, and are SUPPRESSED for a file declaring
  `#Requires -Version 7`+. Detection is Windows PowerShell 5.1- and StrictMode-safe (type-name
  string checks, an enum-to-string operator compare, and a guarded `NullConditional` probe -- never
  a PS7 type/enum literal that would throw on 5.1). Unlike the non-ASCII pass, compat findings do
  NOT gate the parser-error early-exit: a 7-only-syntax file parses cleanly under the pwsh-7 daemon
  and still gets full PSScriptAnalyzer analysis. The standalone SARIF / CI scan (dispatch 000057)
  surfaces the finding automatically via its one-engine derivation (it runs the real
  `lsp-client.ps1`), needing no separate wiring.
- **Corpus coverage extended.** A new `compat` category with 4 known-bad `.txt` samples (pipeline
  chain, ternary, null-coalescing, null-conditional) and its own It-block asserting the
  `powershell-lsp` / `PS7OnlySyntax` source+rule, plus 4 known-good `clean` samples (three 5.1-safe
  equivalents and a `#Requires -Version 7` file using `&&` -- the host-awareness 0-FP proof,
  silent). The 0%-FP / 100%-TP guards hold on the wider set.
- **Bash-ism command-name check (`BashIsm`).** A new pre-PSSA AST pass in
  `scripts/lib/lsp-common.ps1` (`Find-BashIsm`, plus the `Get-AliasDefinitionNameFromCommand` helper),
  seamed into `scripts/lsp-client.ps1` at the same point as the 000060 non-ASCII and 000096 compat
  passes and over the same AST the parser pre-pass already produces. Flags `CommandAst` nodes whose
  command NAME is one of `grep`, `sed`, `awk`, `export`, `which`, `touch`, `chmod`, `chown`, `ln`.
  Findings carry source `powershell-lsp`, ruleId `BashIsm`, severity `Warning`, and are SUPPRESSED for
  an explicit `& name` call-operator invocation or a same-file definition of the name (function /
  `Set-Alias` / `New-Alias`). Detection is Windows PowerShell 5.1- and StrictMode-safe -- every AST
  type and member it touches (`CommandAst`, `FunctionDefinitionAst`, `GetCommandName()`,
  `InvocationOperator`) is core to both hosts, and it uses type-name string checks and an
  enum-to-string operator compare, never a type/enum literal. Unlike the non-ASCII pass, bash-ism
  findings do NOT gate the parser-error early-exit: a bash-ism file parses cleanly under the daemon and
  still gets full PSScriptAnalyzer analysis, so these ride the daemon merge path. The standalone SARIF
  / CI scan (dispatch 000057) surfaces the finding automatically via its one-engine derivation.
- **Corpus coverage extended (bash-isms).** A new `bashism` category with 11 known-bad `.txt` samples
  (one per shipped command name, a pipe-to-`grep`, and a bash-ism-plus-`PSPossibleIncorrectComparisonWithNull`
  file proving both findings surface on the merge path) and its own It-block asserting the
  `powershell-lsp` / `BashIsm` source+rule, plus a dedicated merge-path It-block and 7 known-good
  `clean` samples (string-literal and comment mentions, idiomatic `Select-String` / `Get-ChildItem`,
  and the load-bearing `& grep`, `function touch`, and `Set-Alias grep` suppression proofs -- all
  silent). The 0%-FP / 100%-TP guards hold on the wider set.
- **000055 AI-era rule pack CLOSED.** With slices 1 (non-ASCII smuggling, 000060), 2 (PS7-only syntax,
  000096), and 3 (bash-isms, 000097) shipped, the survey's build pack is complete: slice 4 was
  characterized as already-covered (BOM half = the slice-1 non-ASCII rule; the indented here-string
  closer is an existing parser error) and slice 5 (angle-bracket placeholders) stays deferred on
  irreducible false-positives.

## [1.21.1] - 2026-07-01
PATCH: **Curate the opt-in `base` ruleset -- remove three survey-measured noisy rules so `base` is
quieter on real code, with the default `pses-default` surface byte-for-byte unchanged**. The 000091
quality wave ran the base ruleset whole-file over a 34-file known-good false-positive oracle plus the
plugin's own source and measured three default-on rules as net-noise: `PSReviewUnusedParameter`
(~90% false-positive -- PSScriptAnalyzer's per-scriptblock scope analysis misses a script-level
parameter consumed by a nested function, which is every hook script), `PSUseSingularNouns` (zero
true-issues; intentional plural collection-returning names), and
`PSUseShouldProcessForStateChangingFunctions` (fires on the state-changing VERB, not on real state
change -- four false-positives on clean `New-*` / `Set-*` builders in the oracle). All three are
BASE-ONLY: none is in PSES's built-in 15-rule no-settings allow-list (dispatch 000085
`AnalysisService.s_defaultRules`), so removing them tightens the opt-in `base` surface alone and
CANNOT move `pses-default` -- the default never resolves `base.psd1` and never evaluates these rules,
so its live surface is byte-for-byte unchanged. The exclusions live as a named, documented exclude
list (`$BaseRuleExclusions`) in `scripts/regen-base-ruleset.ps1` -- each entry comment-citing the
000091 evidence -- and `rulesets/base.psd1` is REGENERATED as (default-on minus the
compatibility-profile family minus the exclude list), dropping 57 -> 54 rules; `regen -Check` stays
green, preserving the 000087 deterministic-enumeration property. The three Error-severity security
rules (`PSAvoidUsingComputerNameHardcoded` / `PSAvoidUsingConvertToSecureStringWithPlainText` /
`PSAvoidUsingUsernameAndPasswordParams`) and `PSAvoidUsingWriteHost` are RETAINED. EXCLUDE-ONLY: no
rule is added (additions are a separate survey-first slice). A PATCH, not a MINOR: the frozen CONTRACT
surface (the `ruleset` knob name, its enum values, its default) is unchanged -- base's rule content is
a regenerable implementation detail, not part of the frozen surface -- and this is a noise-reduction
refinement of an opt-in ruleset with the default untouched (dispatch 000092).

### Changed

- **`rulesets/base.psd1` -- 57 -> 54 rules.** Regenerated (not hand-edited) from the new
  `$BaseRuleExclusions` list in `scripts/regen-base-ruleset.ps1` -- still the pinned analyzer's
  default-on set minus `PSUseCompatible*`, now also minus the three survey-measured noisy rules below.
  The three Error-severity security rules and `PSAvoidUsingWriteHost` remain present; `regen -Check`
  confirms the file still matches the derivation.
- **`scripts/regen-base-ruleset.ps1` -- named, documented exclude list.** A new `$BaseRuleExclusions`
  array (each entry comment-citing the 000091 finding and its false-positive rationale) is subtracted
  in `Get-DerivedBaseRules`, so every removal is auditable and reproducible and the `-Check`
  determinism guard covers it.

### Removed

- **Three base-only rules removed from `rulesets/base.psd1` as measured noise (dispatch 000091):**
  `PSReviewUnusedParameter` (~90% false-positive on the param-block + nested-functions shape),
  `PSUseSingularNouns` (zero true-issues; intentional plural names), and
  `PSUseShouldProcessForStateChangingFunctions` (verb-triggered false-positive on clean `New-*` /
  `Set-*` builders). Each is reachable only under `ruleset=base`; `pses-default` is unaffected.

## [1.21.0] - 2026-06-30
MINOR: **Opt-in broadened live surface -- a new `ruleset` knob and a plugin-owned, explicitly
enumerated base ruleset that surfaces PSScriptAnalyzer's default-on rules (including three
Error-severity security rules) on the live edit path, with the default surface byte-for-byte
unchanged**. On the live PostToolUse path PowerShell Editor Services applies its OWN built-in
no-settings rule set -- a ~15-rule allow-list -- so most default-on PSScriptAnalyzer rules
(`PSAvoidUsingWriteHost` and the three Error-severity security rules
`PSAvoidUsingComputerNameHardcoded` / `PSAvoidUsingConvertToSecureStringWithPlainText` /
`PSAvoidUsingUsernameAndPasswordParams`) never fire live. A new opt-in `ruleset` enum knob
(`pses-default` | `base`, default `pses-default`) selects the fallback ruleset when no repo-local
`PSScriptAnalyzerSettings.psd1` and no explicit `settingsPath` resolve: `pses-default` keeps today's
15-rule surface exactly (byte-for-byte unchanged -- no plugin ruleset is resolved), and `base`
resolves the shipped `rulesets/base.psd1`, broadening the live surface to PSScriptAnalyzer's default-on
set minus the compatibility-profile rules (57 rules at the pinned analyzer). The base **enumerates**
its rules explicitly rather than using `IncludeDefaultRules = $true`, so the surfaced set is
deterministic and a pinned-analyzer bump is a deliberate regeneration
(`scripts/regen-base-ruleset.ps1`), never a silent shift. Precedence stays authoritative for the user:
an explicit `settingsPath` and a discovered repo-local `PSScriptAnalyzerSettings.psd1` ALWAYS win over
the base -- the base only fills the gap. The default is deliberately **not** flipped: the broadened
surface never activates on upgrade unless opted in (an evidence-backed default-flip is a later
dispatch). No new status token and no second PSSA acquisition path: the base is resolved through the
existing settings-path channel and the vendored pinned-hash PSScriptAnalyzer (000046 L2) is reused. A
DELIBERATE MINOR with a CONTRACT amendment for the new knob (the 000027 drift-guard passes because the
contract was updated, not bypassed); dispatch 000087.

### Added

- **`ruleset` userConfig knob (opt-in, default `pses-default`).** An enum (`pses-default` | `base`,
  default `pses-default`). `base` broadens the live surface to the plugin's shipped enumerated base
  ruleset; `pses-default` keeps PSES's built-in 15-rule no-settings set. The enum shape lets future
  curated / AI-era rule tiers be added as additive values without a breaking knob change. Declared in
  `.claude-plugin/plugin.json`, frozen in `CONTRACT.md` (FROZEN-KNOBS), and documented in `README.md`
  (`## Configuration` + a Ruleset tiers subsection).
- **`rulesets/base.psd1` -- the plugin-owned base ruleset.** PSScriptAnalyzer's default-on set minus
  the compatibility-profile rules, enumerated explicitly (57 rules at PSScriptAnalyzer 1.25.0),
  including the three Error-severity security rules. Selected ONLY when `ruleset=base` and no repo-local
  settings / explicit override resolve; named `base.psd1` (not `PSScriptAnalyzerSettings.psd1`) so it is
  never auto-discovered as a repo-local settings file.
- **`scripts/regen-base-ruleset.ps1` -- reproducible regeneration.** Derives the base rule list from the
  vendored pinned PSScriptAnalyzer (default-on minus `PSUseCompatible*`) and prints it, or `-Check`
  compares the shipped `rulesets/base.psd1` against the derivation and fails on drift.

## [1.20.0] - 2026-06-30
MINOR: **Off-by-default format-on-edit suggestions -- the warm daemon runs PSScriptAnalyzer's
Invoke-Formatter on the edited file (honoring the repo's PSScriptAnalyzerSettings.psd1) and
surfaces the formatted result as a SUGGESTION (a unified diff) via additionalContext; the hook
NEVER rewrites your file**. A new off-by-default `userConfig` knob, `formatOnEdit`, closes the
ROADMAP "format-on-edit" gap WITHOUT giving up the never-break-editing spine: when set to
`suggest`, each edit triggers a SEPARATE warm-daemon round-trip that runs Invoke-Formatter --
honoring the repo's own `PSScriptAnalyzerSettings.psd1` formatter rules when present (the 000018
repo-local-settings precedent) -- and the reformatted result is surfaced as a suggestion, clearly
labelled and distinct from a diagnostic, stating that the file was NOT modified. Suggest-not-apply
is the WHOLE safety posture: the hook only suggests and never writes the user's file (an actual
apply mode is left to a separate, higher-risk dispatch). The formatter runs on the already-warm
daemon, so NO cold-start is added, and the existing pinned-hash-verified PSScriptAnalyzer (000046
L2) is the ONLY acquisition path -- it is imported once into the daemon process; no second path, no
hash change. A formatting failure (no settings, a malformed settings file, a formatter error)
degrades honestly: no suggestion is surfaced and the hook still exits 0 -- editing is never broken.
With the knob OFF (the default) NOTHING changes: no `format` request is sent and the diagnostics
surface is byte-for-byte unchanged. This is a DELIBERATE MINOR with a CONTRACT amendment for the new
knob (the 000027 drift-guard passes because the contract was updated, not bypassed); no new status
token (dispatch 000059).

### Added

- **`formatOnEdit` userConfig knob (off by default).** An enum (`off` | `suggest`, default `off`).
  `suggest` surfaces a unified-diff formatting suggestion via the existing `additionalContext`
  channel; `off` does nothing. `apply` is reserved for a possible future release and is treated as
  `off` today -- the enum shape lets a future apply mode be added as an additive value without a
  breaking knob change. Declared in `.claude-plugin/plugin.json`, frozen in `CONTRACT.md`
  (FROZEN-KNOBS), and documented in `README.md` (`## Configuration` + a Format-on-edit subsection).
- **Warm-daemon `format` action.** A new request action on the per-session daemon runs
  Invoke-Formatter (honoring the resolved repo settings path) and returns a capped unified-diff
  SUGGESTION; it is independent of PSES (formatting is pure PSScriptAnalyzer), so it works even when
  the analyzer is degraded/unavailable, and it NEVER writes the file.

## [1.19.0] - 2026-06-29
MINOR: **SARIF + standalone CI mode -- run the SAME engine over a path, emit SARIF
2.1.0 for GitHub code scanning, additive (no knob, no token)**. A new non-agent entry
point, `scripts/lsp-scan.ps1`, runs the diagnostics engine over a file or directory and
emits SARIF 2.1.0 (for GitHub code scanning) or a human-readable text report. It bridges
the in-agent linter to in-CI use WITHOUT forking the analysis logic: the entry point is a
SIBLING invocation that brings up the same warm PSES daemon and runs the same
`scripts/lsp-client.ps1` per file, so a finding is identical whether it surfaces in-agent
or in-CI. The output format is a CLI PARAMETER (`-Format sarif|text`), deliberately NOT a
new `userConfig` knob -- so the 000027 contract drift-guard is untouched and stays green
(no CONTRACT amendment). The existing pinned-hash-verified PSScriptAnalyzer (000046 L2) is
the ONLY acquisition path; no second path, no hash change. The in-agent PostToolUse surface
is byte-for-byte unchanged (additive only).

### Added

- **Standalone scan entry point (`scripts/lsp-scan.ps1`).** Runs over a PATH: a single
  `.ps1`/`.psm1`/`.psd1` file, or a directory (recursed by default; `-NoRecurse` limits to
  the top level). Only the PowerShell file types the tool already handles are analyzed;
  every other file is skipped (counted in text mode). `-Format sarif` (default) emits SARIF
  2.1.0 for code scanning; `-Format text` emits a human-readable report mirroring the
  in-agent rendering. `-OutputPath` writes to a file (UTF-8, no BOM); `-FailOn
  note|warning|error` gates the exit code for CI use. Exit codes: 0 = completed (clean or
  under the `-FailOn` threshold), 2 = `-FailOn` threshold met, 3 = usage error, 4 = scan
  incomplete (the analyzer was not reachable -- an unanalyzed file never reads as a clean
  one).
- **One-engine derivation library (`scripts/lib/lsp-scan-common.ps1`).** Target
  enumeration, the honest severity-to-SARIF-level mapping, SARIF 2.1.0 assembly + text
  rendering, and the per-file derivation that drives the real `lsp-client.ps1` and reads
  back the structured records the tool tees -- the SAME derivation channel the
  diagnostic-correctness corpus uses, redirected to a hermetic throwaway file (never the
  repo dogfood log).
- **Finding-identity test + SARIF schema validation
  (`tests/PowerShellLsp.SarifScan.Tests.ps1`).** Runs every committed corpus sample through
  the SCAN entry point and asserts its findings match the in-agent corpus snapshot exactly
  -- the same measured 0% false-positive rate / 100% true-positive coverage via the CI path
  -- proving the CI and in-agent paths share one engine (a divergence goes RED). The emitted
  SARIF is validated against the vendored official SARIF 2.1.0 JSON Schema
  (`tests/sarif/sarif-2.1.0.json`) on every pwsh leg.

### Notes

- **Honest severity-to-SARIF-level mapping.** `Error -> error`, `Warning -> warning`,
  `Information -> note`, `Hint -> note`. SARIF 2.1.0 defines exactly four result levels
  (error, warning, note, none); the only fold is Information AND Hint -> note, because SARIF
  has no separate "info"/"hint" level below warning -- note is its least-alarming
  non-suppressed level. Nothing maps to `none` (which suppresses a result) and an unknown
  severity maps to `warning`, so a finding is never silently dropped: no inflation, no
  deflation.
- **Additive, no contract change.** No new `userConfig` knob and no new status token (the
  output format is a CLI parameter -- decisions as parameters). The 000027 drift-guard is
  unchanged (the existing 13 knobs and 4 tokens are untouched) and CONTRACT.md needs no
  amendment; a new entry point is additive surface the contract does not freeze. The
  in-agent PostToolUse diagnostics surface is byte-for-byte unchanged -- the CI mode is
  purely additive.
- **Same PSScriptAnalyzer, one acquisition path.** The scan brings up the daemon via the
  existing `session-start.ps1` -> `ensure-pssa.ps1` bootstrap (the pinned, SHA-256-verified
  vendor, 000046 L2); it adds no second acquisition path and does not touch the pinned hash.

MINOR: **the AI-era rule pack, slice 1 -- non-ASCII smuggling pre-PSSA byte pass,
always-on additive, no knob/token**. A new pre-PSSA diagnostic source (`powershell-lsp`)
scans for smart-punctuation characters (em/en dash, curly quotes, arrow glyphs) that
would mojibake under Windows PowerShell 5.1 reading a UTF-8-without-BOM file as
Windows-1252 -- the project's own signature pain. Gated to fire ONLY on files without
a UTF-8 BOM (a BOM'd file is safe). This is the first slice of the PL-3 rule pack
characterized by dispatch 000055's survey; it builds the reusable pre-PSSA source
category (its own source label + corpus It-block, mirroring the existing `parser`
category) that later slices 2 (5.1-vs-7 via the settings channel) and 3 (bash-isms
AST pass) will reuse. Always-on additive: **no new `userConfig` knob, no new status
token** (the 000027 drift-guard stays green). PSSA acquisition and the pinned hash
are untouched (this is a pre-PSSA pass and needs none of that). The corpus is extended
with 5 known-bad (smart-punctuation cases) and 1 known-good (a UTF-8-with-BOM file
containing non-ASCII that must NOT flag); the measured **0% false-positive rate and
100% true-positive coverage** hold on the wider set.

### Added

- **Pre-PSSA source category (`source = 'powershell-lsp'`).** A new in-process,
  pre-PSSA byte/text pass in `scripts/lib/lsp-common.ps1` (`Find-NonAsciiSmuggling`)
  and `scripts/lsp-client.ps1` that scans for non-ASCII smart-punctuation characters
  BEFORE the PSES/PSSA analyzer pass. The scan fires on every `.ps1`/`.psm1`/`.psd1`
  edit; findings carry the distinct source label `powershell-lsp`, analogous to how
  parser errors carry `parser` and PSSA diagnostics carry `PSScriptAnalyzer`. The
  corpus test has a new `pre-pssa` category It-block asserting the source label,
  mirroring the `parser` assertion.
- **Non-ASCII smuggling rule (`NonAsciiChar`).** Detects em-dashes (U+2014), en-dashes
  (U+2013), smart single quotes (U+2018/2019), smart double quotes (U+201C/201D), and
  right-arrow glyphs (U+2192) in files that have NO UTF-8 BOM. A file with a UTF-8 BOM
  is treated as encoding-safe and never flags. Severity `Warning`. Smart-punctuation
  scoping means an intentional CJK / Unicode literal (which uses different byte
  sequences) is never flagged.
- **Corpus coverage extended.** 5 known-bad `pre-pssa` samples (one per smart-
  punctuation character type) and 1 known-good `clean` sample (a UTF-8-with-BOM file
  containing an em-dash that must NOT flag). Every sample is tool-derived and never
  hand-authored. The measured 0% FP / 100% TP holds on the wider corpus.

### Notes

- **Always-on additive discipline.** No `userConfig` knob exposes or suppresses this
  rule -- it is always active. No new status token is added. The 000027 drift-guard
  is unchanged (the existing 13 knobs and 4 tokens are untouched). CONTRACT.md is
  unchanged (the source label `powershell-lsp` is an output field, not a frozen
  userConfig knob or status token).
- **No PSSA pin or acquisition touched.** The pre-PSSA pass is pure byte-level code
  in the existing scripts; it does not load PSScriptAnalyzer, install a custom rule,
  or touch `ensure-pssa.ps1` / the pinned hash. The 000046 L2 integrity story is
  preserved unchanged.

MINOR: **project-intelligence, slice 1 -- deterministic .psd1 static manifest-consistency
(orphan/typo export detection), always-on additive, no knob/token**. The daemon caches
the module surface ONCE per session (walks up from the edited file to find the nearest
`.psd1`, parses FunctionsToExport/CmdletsToExport/AliasesToExport with
Import-PowerShellDataFile, AST-enumerates the RootModule for defined function names),
then per-edit is a cheap cache lookup + cross-reference that flags two classes of
manifest inconsistency: (1) an ORPHAN export -- a name in FunctionsToExport that has
no matching function definition in the module (e.g. a typo'd name), and (2) an
UNDER-DECLARED export -- a function defined AND exported by the module but absent from
the manifest's export list. The check surfaces ONLY when the edited file is the manifest
(.psd1) or the root module (.psm1), so unrelated edits never spam project findings (the
000058 touch-triggered discipline). On a wildcard '&#42;' export, a runtime/dynamic
Export-ModuleMember, or dot-sourcing the static pass cannot follow, the tool honestly
says 'cannot determine the module export surface' rather than guessing -- **never a false
positive from an indeterminable shape**. This is the first slice of PL-6, characterized
by the 000058 survey. **unused-export detection is explicitly NOT in slice 1** (the
survey ranked it down as wrong-by-design: a public export's purpose IS external callers,
so "unused within the module" is the normal state). The corpus is extended with **5
multi-file module fixtures** (3 good/indeterminate + 2 bad) in a new `module` category;
the measured **0% false-positive rate** holds on the wider set. Always-on additive: **no
new `userConfig` knob, no new status token** (the 000027 drift-guard stays green). PSSA
acquisition and the pinned hash are untouched.

### Added

- **Daemon-side module surface cache (`scripts/pses-daemon.ps1`).** New
  `Update-ModuleSurfaceCache` function that resolves the nearest `.psd1` (walked up from
  the edited file, bounded at the filesystem root), parses it with
  `Import-PowerShellDataFile`, AST-enumerates the RootModule (`.psm1`) for
  `FunctionDefinitionAst` + explicit `Export-ModuleMember`, and caches the result keyed
  by manifest path + content hash. Per-edit invalidation is a SHA-256 content-hash
  compare -- a no-op when the manifest is unchanged. The cache stores both the manifest
  export lists and the module's defined function names, plus a degrade reason when the
  shape is indeterminate.
- **Manifest-consistency helpers (`scripts/lib/lsp-common.ps1`).** New pure-data
  extraction functions: `Find-ModuleManifest` (walk-up to locate a .psd1),
  `Get-ModuleManifestExports` (safe Import-PowerShellDataFile wrapper),
  `Get-ModuleDefinedFunctionNames` (AST enumeration with dynamic Export-ModuleMember
  detection), `Test-ManifestConsistency` (the cross-reference that finds orphan and
  under-declared exports), and `Get-ProjectIntelligenceFindings` (the top-level entry
  point). Honest degrade: degrades on wildcard `'*'`, runtime/dynamic
  Export-ModuleMember, dot-sourcing, and missing/`$null` FunctionsToExport (which means
  "export all" in some PS versions).
- **Project-finding surface (`scripts/lsp-client.ps1`).** The diagnostics client now
  requests and renders manifest-consistency findings from the daemon's module surface
  cache. Deterministic findings appear as `powershell-lsp`/`ManifestConsistency`
  diagnostics; indeterminate shapes render a "cannot determine" prose note. Both appear
  alongside the existing PSSA/parser diagnostics and carry no new status token.
- **Multi-file corpus fixtures (new `module` category).** 5 module fixtures under
  `tests/corpus/samples/module/`, each a directory with a `.psd1` + `.psm1`:
  `consistent-module` (a well-formed module -- must surface NOTHING), `orphan-export`
  (a name in FunctionsToExport with no matching function -- must surface
  ManifestConsistency), `typo-export` (a mis-spelled exported name -- must surface
  ManifestConsistency), `wildcard-export` (FunctionsToExport=`'*'` -- must NOT produce
  a false orphan), and `dynamic-export` (Export-ModuleMember with a variable argument --
  must NOT produce a false orphan). The corpus harness is extended to copy multi-file
  fixture directories to scratch during derivation. Expected snapshots are committed and
  a new `module` assertion `It` block guards them. The measured 0% FP holds on the wider
  set.

### Notes

- **Always-on additive discipline.** No `userConfig` knob exposes or suppresses this
  project-intelligence check -- it is always active. No new status token is added. The
  000027 drift-guard is unchanged (the existing 13 knobs and 4 tokens are untouched).
  CONTRACT.md is unchanged (the new `powershell-lsp`/`ManifestConsistency` finding uses
  an existing source label and is an output field, not a frozen userConfig knob or status
  token).
- **No PSSA pin or acquisition touched.** The module surface cache is pure AST-level
  code in the existing scripts; it does not load PSScriptAnalyzer, install a custom rule,
  or touch `ensure-pssa.ps1` / the pinned hash. The 000046 L2 integrity story is
  preserved unchanged.
- **unused-export detection is NOT in slice 1.** The 000058 survey ranked it down as
  wrong-by-design: a public export's purpose IS external callers, so "unused within the
  module" is the normal state, and flagging it would be HIGH FP. Slice 1 is only the
  deterministic manifest-consistency check. The broader workspace-awareness phase
  (cross-file symbol resolution, dead-private-function detection) is named as roadmap
  and not scoped here.

MINOR: **closed-loop agentic correction, slice 1 -- the daemon re-checks the touched range on
the next edit turn and confirms whether a prior finding CLEARED or is STILL-PRESENT, additive,
no knob/token**. This is the bet only a server inside the agent can make (PL-4, characterized by
the 000056 survey): instead of passively handing diagnostics back, after Claude applies a fix the
warm daemon re-checks the SAME range on the next edit and tells the agent whether the finding it
just tried to fix actually went away. The prior-finding-for-range memory lives in the daemon (the
only per-session-persistent component); range identity reuses the existing `Get-DiagnosticShapeHash`
(rule id + normalized offending line), so a line-shifting edit never mistakes a MOVED finding for a
cleared one. The signal rides the EXISTING surface as additive output fields (`cleared[]` /
`stillPresent[]`) plus a distinct client "Correction check" note -- **no new status token**, because
finding-lifecycle is a different axis from the analyzer-health taxonomy (`ok` / `incomplete` /
`degraded` / `unavailable`); folding it into a token would muddy the frozen clean-empty property.
Escalation is BOUNDED (the 000056 K=2 rule): a still-present finding the edit touched escalates at
most twice, then a single neutral "unchanged after N edits" downgrade, then silence -- never an
indefinite nag. The next-turn re-check is **~free** (an in-memory diff plus one file read; it rides
the diagnostics pass the next edit already pays for -- no second settled-publish wait, no cold
start). Always-on additive: **no new `userConfig` knob, no new status token** (the 000027 drift-guard
stays green).

### Added

- **Daemon-resident prior-finding memory (`scripts/pses-daemon.ps1`).** A per-URI
  `$script:lastSurfaced` map holds the shape-hashes surfaced last turn (with rule id / line /
  message / a per-finding attempt count). `Add-LifecycleSignal` diffs each fresh, settled, ok pass
  against it and attaches the additive `cleared[]` / `stillPresent[]` fields to the response. It runs
  ONLY on a fresh settled ok pass (never a cache-hit, never `incomplete` / `degraded` / `unavailable`
  -- on any other pass "absent" does not mean "cleared", so it is skipped and the memory is
  preserved), and it is wrapped fail-open so any failure leaves the core diagnostics byte-identical.
- **Pure lifecycle-diff helpers (`scripts/lib/lsp-common.ps1`).** `Get-FindingLifecycleDiff` (the
  unit-testable set logic: CLEARED = a prior-surfaced shape-hash absent from the whole-file pass;
  STILL-PRESENT = a prior-surfaced shape-hash still in the touched-range surfaced set, bounded at
  K=2; NEW = an unseen surfaced hash that rides the normal surface; plus carry-forward of a
  still-present-but-untouched finding so a later clear is still seen) and `New-LifecycleFinding`
  (projects a diagnostic record to its `{ hash; ruleId; line; message }` shape via the existing
  `Get-DiagnosticShapeHash`).
- **Client "Correction check" note (`scripts/lsp-client.ps1`).** The PostToolUse client renders the
  additive `cleared[]` / `stillPresent[]` fields as their own labelled section, kept visibly distinct
  from the diagnostics block so a lifecycle signal is never confused with a correctness finding. A
  CLEARED confirmation can fire on a now-clean file (with no diagnostics block at all); a
  STILL-PRESENT note escalates a finding the edit did not clear.
- **Deterministic loop coverage.** New integration `It` blocks (`tests/PowerShellLsp.Integration.Tests.ps1`)
  drive the real warm daemon turn-by-turn -- cleared, still-present, moved (folds into still-present),
  new, the K=2 escalation bound, and a wire-level assertion that the response carries `cleared[]`
  with NO status token -- gated on a real diagnostics round-trip (`Wait-DaemonRequestReady`), never a
  wall-clock sleep (the 000028/000050/000051 lesson). New unit `It` blocks
  (`tests/PowerShellLsp.Unit.Tests.ps1`) cover the pure diff and the shape-hash projection, including
  StrictMode-safety on empty/null inputs.

### Notes

- **MOVED folds into still-present for slice 1.** The 000061 inbox summarized the signal as
  CLEARED / STILL-PRESENT / MOVED / NEW, but the authoritative 000056 outbox (which governs where the
  two differ) folds MOVED into still-present for the first slice, and the inbox's own pre-authorization
  prefers the conservative signal over a confident-but-wrong MOVED label. A moved finding keeps the
  same shape-hash at a new line, so it reads as still-present (at the new line), never as a false
  cleared -- the robustness the shape-hash buys. A distinct MOVED signal is a documented follow-on.
- **Latency claim HELD on the PL-2 dependency.** The re-check's latency is meant to be measured
  against PL-2's published baseline (000054), which has NOT landed. Per the inbox pre-authorization,
  the loop is measured against the documented warm-path expectation instead and the hard latency
  claim is HELD: structurally the re-check adds only an O(findings) in-memory diff plus one file read
  and reuses the warm pass (no second settle, no cold start), so it is ~free next-turn -- to be
  restated as measured once 000054 lands.
- **Always-on additive discipline.** No `userConfig` knob exposes or suppresses the loop -- it is
  always active. No new status token is added; the 000027 drift-guard is unchanged (the existing 13
  knobs and 4 tokens are untouched). CONTRACT.md gains only a forward-compatibility note: `cleared[]`
  / `stillPresent[]` are additive, backward-compatible output fields, not a frozen Tier-1 surface.
- **Single-file edit-range scope (slice 1).** The loop is per-edit-range and single-file; it does
  not drive Claude's in-agent fix prompting (the tool surfaces the honest signal; how the agent
  consumes it is out of scope) and does not fold in project-wide analysis (PL-6 territory).

## [1.18.1] - 2026-06-27

PATCH: **native LSP registration restored -- the two registrar-hostile manifest fields are removed**
(dispatch 000075, fixing what 000069 isolated). Claude Code's runtime LSP registrar silently drops
any `lspServers` entry that declares `restartOnCrash` or `shutdownTimeout` -- both are accepted by
the plugin-manifest JSON schema (so `plugin.json` validates), but the registrar rejects them with no
diagnostic. Our `lspServers.powershell` block declared both, so `.ps1/.psm1/.psd1 -> powershell` was
never registered ("No LSP server available for file type: .ps1"). Removing the two fields restores
**registration** (re-proven on the fixed tree via the persisted 000069 probe harness on Claude Code
2.1.195). **End-to-end serve is still gated upstream**: once registered, Claude Code launches PSES
but its LSP client times out during initialization (the #1359-class server->client handshake), so
native hover / go-to-definition / find-references do not complete yet. The plugin's real surface --
per-file diagnostics over the warm PostToolUse hook -- is **byte-for-byte unchanged**: nothing under
`scripts/` changed, and no daemon/diagnostics behavior moved. The 000027 contract drift-guard stays
green (**no new userConfig knob, no new status token**).

### Changed

- **`lspServers.powershell` no longer declares `restartOnCrash` or `shutdownTimeout`.** The two
  fields are optional restart/shutdown tuning the registrar refuses; PSES manages its own lifecycle,
  and their absence does not affect the diagnostics path. The block keeps `command`, `args`,
  `extensionToLanguage`, `transport`, `startupTimeout`, `maxRestarts`, and `env` -- all proven
  registrar-clean by the 000069 single-field probe matrix.
- **Docs corrected to the accurate framing.** `README.md` and
  `docs/upstream/claude-code-lsp-registration.md` no longer call native registration
  "platform-inert": the platform path is effective on 2.1.195, our blocker was the two manifest
  fields, registration is restored, and end-to-end serve remains gated on the upstream Claude Code
  init handshake. No hover/goto/find-references-as-working claim.

### Added

- **A registrar-field-allowlist guard.** `tests/PowerShellLsp.Unit.Tests.ps1` parses `plugin.json`
  and fails CI if any `lspServers` entry declares a field outside `{command, args,
  extensionToLanguage, transport, startupTimeout, maxRestarts, env}`, naming `restartOnCrash` and
  `shutdownTimeout` as known-hostile. A silent registrar drop becomes a loud test failure if either
  field (or a future hostile one) is ever re-added; adversarial fixtures demonstrate the guard goes
  red on a re-add.

### Notes

- **Registration is restored; native serve is not enabled as a working feature.** Native LSP
  operations on `.ps1` do not complete until the upstream init handshake (#1359-class) is fixed
  Claude-Code-side -- tracked separately and out of scope here. Diagnostics continue to ride the
  warm PostToolUse hook, unchanged.

## [1.18.0] - 2026-06-26

MINOR: **supply-chain signing -- the release tag itself is now cryptographically signed** (dispatch
000064). The gated release pipeline now cuts a **keyless gitsign-signed tag** -- a Sigstore signature
made with a Fulcio certificate from the runner's ambient GitHub OIDC identity and logged in the public
Rekor transparency log -- in place of the previous unsigned annotated tag. That is the genuine net-new
trust surface, and it drops into the exact post-gate tag-cut step. **Tool behavior is byte-for-byte
unchanged from v1.17.0**: this is a CI-workflow + documentation change only -- nothing under
`scripts/`; the daemon, hooks, diagnostics surface, acquisition path, and pinned hashes are identical.
The 000027 contract drift-guard stays green: **no new `userConfig` knob and no new status token**. Like
the build-provenance attestation, the tag signature only proves out on the first real release (the
server-issued OIDC token); see [docs/RELEASING.md](./docs/RELEASING.md).

### Added

- **Keyless gitsign-signed release tags.** The pipeline cuts the release tag with `git tag -s` using
  gitsign as git's x509 signing program, authenticating via the runner's ambient GitHub OIDC identity
  -- **keyless: no stored key, no secret, no widened permission** (it reuses the `id-token: write`
  already present for provenance). WHEN the tag is cut is unchanged -- only on a merged +
  all-legs-green + version-matched commit, after Gates 1-4 -- the tag now simply carries a Sigstore
  signature, logged in Rekor.
- **A user-facing verify path for the signature.** TRUST.md, README, and docs/RELEASING.md document how
  to verify a gitsign-signed tag (`gitsign verify` with the workflow's certificate identity and the
  GitHub OIDC issuer) alongside the existing `gh attestation verify` for the source-archive provenance
  -- honest that this needs gitsign-aware tooling: a plain `git verify-tag` checks only cryptographic
  integrity and Rekor existence, not signer identity.

### Changed

- **Trust docs corrected to the real signing posture.** TRUST.md, README, and CONTINUITY no longer say
  "signing pending / not signed." They state the truth: release tags are gitsign-signed (keyless,
  Rekor-logged); the source archive carries the existing SLSA build provenance; **Authenticode is
  deliberately NOT pursued** -- a git-cloned plugin is not a Windows `.exe` / installer, so Windows
  publisher-trust is moot -- and **SignPath Foundation is declined / adoption-gated**. The docs are
  explicit about what the signature does NOT cover: the `/plugin` clone-based install path (Claude Code
  copies source from git, not the release archive; that path's integrity rests on the signed tag +
  commit), and the gitsign verification-tooling requirement. CONTINUITY's SignPath certificate-custody
  governance item is retired -- keyless means there is no certificate to hold. No security audit is
  claimed.

### Not done (recorded, not built)

- **cosign over the source archive -- judged redundant.** The existing `actions/attest-build-provenance`
  already covers the archive with a Sigstore-backed SLSA provenance -- a STRONGER claim than a bare
  signature, since it attests who built the artifact, from what source, via what workflow. A `cosign
  sign-blob` over the same bytes would be a weaker, largely redundant signature; its only edge
  (Rekor-direct verification) the provenance bundle already provides. Adding it would be surface without
  a real gain, so it was deliberately not built. The net-new signature is the tag, which nothing
  previously signed.
- **Authenticode / Windows publisher signing -- deliberately not pursued** (above), not omitted. The
  paid like-for-like, Azure Trusted Signing, is gated on a qualifying US / CA legal entity; not pursued
  today.

### Notes

- **Correction to the v1.17.0 release notes.** The shipped 1.17.0 entry credits dispatch 000064 with a
  "Live Sigstore build-provenance attestation" and calls 1.17.0 the project's "first verifiable Sigstore
  build-provenance attestation." That framing is mistaken, and is corrected here rather than by
  rewriting the dated 1.17.0 entry (shipped history stands): the **build-provenance attestation has been
  live since v1.13.0** (dispatch 000042), so it was neither new in 1.17.0 nor 000064's deliverable.
  000064's actual deliverable is the **keyless gitsign-signed git tag**, which did not ship in 1.17.0.
  **v1.18.0 is the first release whose git tag itself is cryptographically signed** (keyless
  gitsign/Sigstore: a Fulcio certificate via GitHub OIDC, Rekor-logged). The 1.17.0 tag, like every tag
  before it, is an unsigned annotated tag.
- **The MINOR is the additive trust surface, not a runtime change.** A verifiable signature on the
  release tag plus the user-facing verify path is a new backward-compatible capability; as with the
  build-provenance attestation, it is produced by the server-issued OIDC token and proves out on the
  first real release cut after this change. No plugin runtime or diagnostics behavior changed.

## [1.17.0] - 2026-06-26

MINOR: **release-pipeline completion and live supply-chain provenance** (dispatches 000063,
000064, 000065). The gated release pipeline introduced in v1.13.0 now **completes a real release
reliably**, and every release now carries a **verifiable Sigstore build-provenance attestation**
(`gh attestation verify`). This is a CI/release-machinery and docs release: **nothing under
`scripts/` changes**, the plugin runtime and the diagnostics surface are **byte-for-byte unchanged
from v1.16.0** (the daemon, hooks, diagnostics output, status taxonomy, and pinned dependency
hashes are identical), and the 000027 contract drift-guard stays green -- **no new `userConfig`
knob and no new status token**. No plugin runtime or diagnostics behavior changed in 1.17.0; the
headline is trust and release mechanics, not features.

### Added

- **Live Sigstore build-provenance attestation on every release (dispatch 000064).** The release
  job's provenance wiring is finalized: `actions/attest-build-provenance@v2` produces a **keyless**
  (GitHub OIDC -- no maintainer-held signing key) build-provenance attestation over the release
  source archive and the CycloneDX SBOM, **live starting with this release** and verifiable with
  `gh attestation verify`. The honest boundary from v1.13.0 still holds: the attestation covers the
  downloadable source archive, not the `/plugin` clone-based install path, whose integrity rests on
  the git commit and tag themselves.

### Fixed

- **Release pipeline Gate 4 waits for the push-CI run to conclude before judging (dispatch 000063).**
  Gate 4 (the green-CI precondition) previously took a single snapshot of the push-event CI run for
  the target commit and refused unless it was already `success` -- so triggering a release before
  that run reached a terminal state failed the gate even when CI went green moments later
  (snapshot-and-refuse, the common case right after a merge). Gate 4 now **waits for the run to
  reach a terminal state** (bounded poll, honest timeout) before judging its per-leg result, so the
  gated pipeline completes a real release instead of racing CI. The gate's safety is unchanged: a
  non-success run, any non-success required leg, or a wait timeout still refuses (never a false
  green).

### Docs

- **Roadmap ground-truth reconciliation (dispatch 000065).** Docs-only: corrected stale `ROADMAP`
  entries (release-engineering status, the signing posture, and the 000063 Gate-4 item) to match
  what actually shipped. No code, workflow, or behavior change.

### Notes

- **First release produced by the pipeline.** v1.13.0 was the last release cut the old manual way;
  1.17.0 is the first produced by the gated pipeline end-to-end -- the proof-out the v1.13.0 notes
  anticipated -- and it carries the project's first verifiable Sigstore build-provenance
  attestation. The MINOR is warranted by that additive, consumer-facing trust surface (a verifiable
  attestation on every release), consistent with shipping additive CI/trust capability as MINOR
  (v1.12.0, v1.13.0) -- not by any runtime change.

## [1.16.0] - 2026-06-24

MINOR: **a community-release readiness bundle** (dispatch 000048) -- five additive workstreams in
one release. **Tool behavior is byte-for-byte unchanged from v1.15.0**: the daemon, hooks,
diagnostics surface, acquisition path, pinned hashes, and status taxonomy are identical -- the diff
is test **inputs** and **documentation** only (`scripts/**` and `plugin.json`'s hooks/lspServers are
an empty diff vs the prior release). The MINOR is warranted by the strengthened, *published*
correctness claim over a roughly 2x-larger corpus and the new community / trust surface, not by any
runtime change. The 000027 contract drift-guard stays green: **no new `userConfig` knob and no new
status token**.

### Added

- **Broadened diagnostic-correctness corpus (Gap A breadth).** The corpus grows from 16/18 to **34
  known-good and 36 known-bad** cases (six per surfaced rule) spanning a deliberately diverse range
  of real-world idioms (`begin`/`process`/`end`, classes with inheritance and static members,
  `[Flags]` enums, validation attributes, `SecureString` / `PSCredential` parameters, splatting,
  multi-stage pipelines, typed `try`/`catch`/`finally`, here-strings, regex, `ShouldProcess`). Every
  snapshot remains **tool-derived** (never hand-authored). The measured **0% false-positive rate and
  100% true-positive coverage** now stand on the wider surface; the CI guard floor rises from 15 to
  **30** known-good / 30 known-bad, and the README numbers are updated. (WS1)
- **Honest trust badge row + verify-your-install (Gap B, visible trust).** The README opens with a
  badge row (CI, version, GPL-3.0-or-later, CycloneDX SBOM, the measured 0% corpus false-positive
  rate, and the honest **signing-pending** status -- nothing claims signed or audited), plus a new
  **Verify your install** section showing how to confirm the pinned-hash verification and read the
  SBOM / build-provenance. (WS2)
- **Doctor-first quickstart (time-to-value).** The Quick start now takes a new user from install to
  a real caught diagnostic quickly, with the report-only preflight **doctor** as the explicit
  confidence step. (WS3)
- **Contributor on-ramp + continuity (Gap E, bus-factor).** New **`ARCHITECTURE.md`** (the
  warm-daemon model, edit-to-banner flow), **`DEV_NOTES.md`** (the hard-won quirks), **`CONTRIBUTING.md`**
  (build, run the suite, the test story, DCO sign-off), an honest **`CONTINUITY.md`** (the
  single-maintainer risk, key custody, and the GPLv3 fork path -- no fabricated successor), and
  **GitHub issue templates** including a **report-a-false-positive** path that feeds the corpus. (WS4)
- **Right-sized positioning (Gap D).** The README lead now opens with what the tool genuinely is
  today -- **per-file** PowerShell diagnostics inside Claude Code -- and frames workspace-wide /
  multi-file analysis (and hover / go-to-definition / find-references) as **roadmap**, gated on the
  upstream plugin LSP-registration fix, rather than present tense. (WS5)

## [1.15.0] - 2026-06-23

MINOR: **an enterprise trust-surface and correctness-proof bundle** (dispatch 000046) -- four
isolated workstreams in one release. The behavior change that warrants MINOR is **fail-closed
hash verification of the downloaded dependencies** (WS2); the rest is additive (a measured
correctness proof, plus trust/disclosure docs). The 000027 contract drift-guard stays green:
**no new `userConfig` knob and no new diagnostics status token** -- a hash mismatch reuses the
existing honest `unavailable` surface.

### Added

- **Fail-closed dependency integrity (Gap B L2).** PowerShell Editor Services (the GitHub
  release zip) and PSScriptAnalyzer (the PowerShell Gallery `.nupkg`) are now verified against
  a SHA-256 pin **computed from the real known-good artifact** before they are used
  (`Test-PinnedFileHash` in `scripts/lib/lsp-common.ps1`, wired into `scripts/ensure-pses.ps1`
  and `scripts/ensure-pssa.ps1`). A match proceeds exactly as before; a **mismatch fails
  closed** -- the unverified bundle is refused, any prior working bundle is left intact, the
  session surfaces the existing honest `unavailable` banner, and the hook still exits 0 (editing
  is never broken). PSScriptAnalyzer now acquires via the **verified `.nupkg` download first**,
  falling back to `Save-Module` only on a download failure (never on a hash mismatch). The Gallery
  download is hardened for CI egress (dispatch 000047): an explicit User-Agent, a bounded 3-try
  retry so a transient PowerShell Gallery / CDN 403 self-recovers, and registration of the default
  PSGallery repository when it is absent so the `Save-Module` fallback is reachable. The pin stays
  load-bearing -- the retry re-attempts the download only, and a hash mismatch still fails closed
  without any retry or fallback.
- **Measured diagnostic-correctness proof (Gap A).** The 000040 corpus is filled to 16
  known-good and 18 known-bad cases spanning every rule the default ruleset surfaces, with a
  **measured 0% false-positive rate and 100% true-positive coverage** under the default config,
  recomputed from the live tool and **guarded in CI on all four legs**
  (`tests/PowerShellLsp.Corpus.Tests.ps1`; report artifact `corpus-correctness-report.json`).
  Numbers are published in the README. Correcting an earlier undercount: the daemon surfaces
  **six** rules on the fly, not three.
- **`TRUST.md`** (Gap B L4 + Gap E) -- the enterprise approve-or-deny reference: local-only /
  no-telemetry posture, the pinned versions AND hashes, pointers to the CycloneDX SBOM and
  build-provenance attestation, the honest signing status (SignPath application **pending -- not
  signed**, no security audit), paste-ready WDAC / AppLocker rules, CodeIntegrity 3076/3077
  guidance, and the governance / single-maintainer bus-factor posture.
- **`SECURITY.md`** -- a real disclosure policy: supported versions, a **private** report
  channel (GitHub private vulnerability reporting), scope, and response expectations.

## [1.14.1] - 2026-06-23

PATCH: **a cross-platform test fix -- the dogfood-review annotations-path test no longer hardcodes a
Windows `C:` drive** (dispatch 000044). The 000043 test `Get-DogfoodAnnotationsPath is annotations.jsonl
beside the log` fed the function a `C:\...` literal; off-Windows there is no `C:` PSDrive, so PowerShell
threw `DriveNotFoundException` before the assertion ran -- a deterministic failure on the `ubuntu-pwsh`
and `macos-pwsh` CI legs (357 passed / 1 failed / 5 skipped each, Windows green). **Test-only change:
nothing under `scripts/` changes** -- the tool (`review-dogfood.ps1`, `Get-DogfoodAnnotationsPath`) was
already portable; the defect was entirely the test's hardcoded input. The diagnostics surface and capture
path are byte-for-byte unchanged and the 000027 contract drift-guard stays green.

### Fixed

- **Portable annotations-path test (`tests/PowerShellLsp.Unit.Tests.ps1`).** The
  `Get-DogfoodAnnotationsPath` beside-the-log assertion now derives its log path from `$TestDrive` (a real
  per-platform temp dir) instead of a hardcoded `C:\d\dogfood\...` literal, so the same beside-the-log
  derivation runs identically on all four CI legs. Same assertion, same proof (`annotations.jsonl` sits
  beside the log) -- portable input, teeth intact, not a no-op.

## [1.14.0] - 2026-06-23

MINOR: **a dogfood review tool that fills the captured `verdict` -- turning raw capture data into the
ranked input the quality wave consumes** (dispatch 000043). The companion to the 000039 capture: it
reads `dogfood/diagnostics.jsonl`, presents each distinct diagnostic shape that still needs a verdict,
accepts one from a frozen enum, and persists it. **Additive offline tool only: nothing under `scripts/`
that the daemon or hooks run changes, and the diagnostics surface + capture path are byte-for-byte
unchanged.** It only COLLECTS verdicts; acting on them (tuning any rule) is the separate quality wave.
The 000027 contract drift-guard stays green (no new `userConfig` knob, no new status token).

### Added

- **Dogfood review/annotation tool (`scripts/review-dogfood.ps1`).** Reads the capture log, collapses
  occurrences into distinct **shapes** keyed by the capture record's existing shape-`hash` (rule id +
  normalized offending-line shape), and lets you record a **verdict** per shape. Identical diagnostics
  share one verdict (the same misfire seen many times is judged once); a re-run skips shapes that
  already carry a verdict (resumable).
- **Frozen verdict vocabulary:** `useful` / `false-positive` / `noisy` / `bad-fix` / `unsure` (a fixed
  enum, not free text; an optional one-line rationale may accompany it). This is NOT the 000027 status
  taxonomy and adds no `userConfig` knob.
- **Non-destructive, hash-keyed persistence.** Verdicts are written to a **separate sibling file,
  `dogfood/annotations.jsonl`** -- append-only, last-write-wins -- and the capture log is **never
  rewritten** (it stays immutable evidence). The annotations file lives under the already-gitignored
  `dogfood/` tree and is never committed (its free-text rationale could quote source).
- **Read-only by default, with a ranked summary.** With no write action the tool lists pending shapes
  and prints a summary -- counts by verdict, annotation coverage, and the top "actionable" rules
  (false-positive / noisy / bad-fix) ranked by occurrence count. Writing a verdict is the explicit
  action: `-Hash <hash> -Verdict <verdict> [-Rationale "..."]`, or the interactive `-Review` loop
  (guarded -- a non-interactive host falls back to the listing). `-Redact` masks snippets when sharing.

## [1.13.0] - 2026-06-22

MINOR: **release-engineering automation -- a gated release pipeline that makes a bad tag structurally
impossible, with CHANGELOG-driven notes, an SBOM, and build provenance** (dispatch 000042). Closes the
roadmap's release-automation gap (Gap C.2) and the buildable-now half of the trust-surface gap (Gap B:
SBOM + provenance). CI/CD + docs only: **nothing under `scripts/` changes**, the plugin runtime and the
diagnostics surface are **byte-for-byte unchanged**, the existing four-leg CI is untouched, and the
000027 contract drift-guard stays green. The governing principle is **automate the mechanics, preserve
the decision** -- the release is maintainer-triggered (Mike chooses when and which version); the pipeline
only makes the mechanical execution safe. Tagging stays Mike's gate.

### Added

- **Gated release pipeline (`.github/workflows/powershell-lsp-release.yml`), Gap C.2.** A new SIBLING of
  the CI workflow (not a rewrite), triggered ONLY by a manual `workflow_dispatch` -- it NEVER auto-fires
  on push or merge. Given a version, it validates four preconditions and **refuses to tag** unless ALL
  hold: (1) the target commit is merged to `main`; (2) the tag `v<version>` is free; (3) `plugin.json`
  and `marketplace.json` BOTH read the requested version at that commit (lockstep); and (4) the
  push-event CI run for that exact commit concluded `success` on every required leg (`windows-pwsh`,
  `windows-powershell`, `ubuntu-pwsh`, `macos-pwsh`). Only then does it cut and push the annotated tag
  **from the pipeline, on the validated commit** -- never a hand-typed `git tag` -- and create the
  GitHub Release. This makes a tag on an unmerged, red, wrong-version, or wrong commit **structurally
  impossible** (the failure mode that, the previous round, put a tag on the wrong tree by a fat-fingered
  manual step). A `dry_run` input validates every gate and stops without tagging, for a safe rehearsal.
  Permissions are least-privilege (`contents: read` by default; the release job adds exactly
  `contents: write` + `actions: read` + `id-token: write` + `attestations: write`); only the ephemeral
  `GITHUB_TOKEN` is used -- no PAT, no secret exposed.
- **CHANGELOG-driven release notes (`release/Get-ChangelogEntry.ps1`).** The Release body is the
  CHANGELOG entry for the released version, **extracted by the pipeline** -- single-sourced, never
  hand-retyped. The extractor refuses a version it cannot find (you cannot release what you did not
  document).
- **CycloneDX 1.5 SBOM (`release/New-PluginSbom.ps1`), Gap B.** Generated over the plugin and its two
  **pinned downloaded dependencies** -- PowerShell Editor Services (`v4.6.0`) and PSScriptAnalyzer
  (`1.25.0`) -- with versions read STRAIGHT from `scripts/ensure-pses.ps1` and `scripts/ensure-pssa.ps1`,
  so the SBOM can never drift from what the tool actually fetches. Attached to the Release. (An
  off-the-shelf directory scanner cannot see these deps, because they are downloaded at install time and
  are not in the repo tree -- hence an authored, single-sourced generator.)
- **Build-provenance attestation (Gap B), with an honest boundary.** `actions/attest-build-provenance`
  produces a verifiable SLSA-style attestation over the release source archive and the SBOM. The honest
  scope, stated rather than glossed: a git-distributed plugin has no compiled binary, so the meaningful
  artifact is the **packaged source archive** -- the attestation covers that downloadable artifact
  (verifiable with `gh attestation verify`), but NOT the `/plugin` clone-based install path, whose
  integrity rests on the git commit and tag themselves. Real provenance over a real artifact, with its
  limits documented -- not attestation theater over a non-artifact.
- **RELEASING doc (`docs/RELEASING.md`), linked from the README.** How to trigger a release, what the
  pipeline validates, what it produces, the dry-run rehearsal, how to verify a release, the provenance
  boundary, the testability boundary, and the manual fallback if the pipeline ever misbehaves.
- **Release-logic regression tests (`tests/PowerShellLsp.Release.Tests.ps1`).** Cover the CHANGELOG
  extraction (boundary-exact), the CycloneDX SBOM generation and its single-sourcing from the live pins,
  and the version-lockstep invariant the tag-gate re-checks. Run on all four CI legs.

### Notes

- **Testability boundary (stated honestly).** Everything testable WITHOUT a real release was validated:
  YAML parse + least-privilege permissions, the CHANGELOG-to-notes and SBOM logic (unit tests), the
  artifact build (`git archive` + SBOM + notes dry-run), and the green-CI gate query (simulated against
  the real main-tip push run -- job names and per-leg success detection confirmed). What ONLY proves out
  on the first real release is the end-to-end run on GitHub's servers: the attestation step (needs a
  server-issued OIDC token) and the actual tag push + release creation. The manual fallback is documented.
- **Bootstrap irony.** This 1.13.0 release is the LAST one cut the old manual way; the pipeline proves
  out on the NEXT release.

## [1.12.1] - 2026-06-22

PATCH: **test-reliability hardening -- make the 000029 licensing test deterministic** (dispatch 000041).
A flake fix with ZERO tool-behavior change: nothing under `scripts/` is modified, the diagnostics surface
is byte-for-byte unchanged, and the 000027 contract drift-guard stays green. First buildable-now piece of
the roadmap's release-engineering reliability gap (Gap C.1).

### Fixed

- **The `N_PssaDir` CI coin-flip (Gap C.1).** On the v1.11.0 push run the ubuntu-pwsh leg failed the
  000029 licensing test (`PSScriptAnalyzer module retains its MIT LICENSE + ThirdPartyNotices`) with
  `$script:N_PssaDir` resolving null; a re-run went green. Root cause (read from the failing run's log,
  not guessed): PSScriptAnalyzer WAS vendored and fully functional on that run -- every other
  PSSA-dependent test in the same run passed -- so this was never a vendoring failure. The test resolved
  the module dir with a one-shot `Get-ChildItem -Recurse -Filter ... -ErrorAction SilentlyContinue |
  Select -First 1`, and on Linux that enumeration intermittently returned empty (`SilentlyContinue`
  swallowed a transient enumeration error), turning a present, importable module into a cryptic null
  assertion. Resolution is now a bounded retry that absorbs a transient miss, and a null is classified
  honestly via the vendoring marker (`modules/.pssa-*.ok`, written by `ensure-pssa` only after a
  verified-importable install): a legitimately-unvendored environment SKIPS with a clear reason; a
  vendored-but-unresolvable one FAILS LOUD with a precise message -- never a silent coin-flip. The
  notice-preservation assertions are unchanged and keep their full teeth when the bundle is present.
- **Sweep -- a fixed-sleep shutdown assertion (same class).** The warm-start SessionEnd test asserted the
  daemon/PSES were gone after a fixed `Start-Sleep -Seconds 3`; on a slow runner that is the same
  assert-on-timed-state coin-flip. It now polls (bounded) until teardown completes before asserting the
  same final conditions -- deterministic, teeth intact.

The bounded sweep also confirmed the empty-array -> `$null` collapse class (which bit the 000040 corpus
helper) is already correctly guarded across the suite; the remaining environment-dependence (the
integration bundle download) surfaces as a clear failure, not a coin-flip.

## [1.12.0] - 2026-06-22

MINOR: **CI proof-framework -- diagnostic-correctness corpus + performance benchmark harness**
(dispatch 000040). Two CI regression guards that close the roadmap's buildable-now correctness and
release-engineering gaps (Gap A, Gap C): a corpus that proves WHAT the tool reports is correct, and a
benchmark that measures and guards HOW FAST it reports it. This is a PROOF framework: it measures and
asserts current behavior and does not change it. Nothing under `scripts/` is modified, the diagnostics
surface is byte-for-byte unchanged, and the 000027 contract drift-guard stays green.

### Added

- **Diagnostic-correctness corpus (`tests/corpus/`), Gap A.** Curated clean / known-bad-per-rule /
  parser-error PowerShell samples, each with an expected-findings snapshot DERIVED from the real tool
  (the warm PSES daemon + PScriptAnalyzer, or the in-process parser pre-pass) through the dogfood
  capture channel -- never hand-authored, never model-authored. `tests/corpus/Update-CorpusSnapshots.ps1`
  regenerates the snapshots; `tests/PowerShellLsp.Corpus.Tests.ps1` re-derives the same way and asserts
  the live tool still matches, so a behavior change is a visible, located failure. The corpus also
  records the observed fact that the tool's effective PSES default ruleset is narrower than raw
  PSScriptAnalyzer.
- **Performance benchmark harness (`tests/bench/`, `tests/PowerShellLsp.Benchmark.Tests.ps1`), Gap C.**
  Repeatably measures cold-start (SessionStart -> daemon ready) and warm-path (edit -> diagnostic
  round-trip) latency against the real daemon/pipe path, emits structured results
  (`benchmark-results.json`), and guards each median against a generous first-pass threshold (cold under
  20 s, warm under 9 s). Build-time medians: cold ~3.9 s, warm ~2.2 s (`pwsh` 7.6.3, Windows 11).
- **README.** Publishes the measured latency numbers and adds a Diagnostic-correctness corpus section.

Both halves run in CI on all four legs (windows-pwsh, windows-powershell, ubuntu-pwsh, macos-pwsh) via
the existing `tests/run-tests.ps1` auto-discovery; the benchmark numbers upload as a CI artifact.

## [1.11.0] - 2026-06-22

MINOR: **doctor daemon/pipe-health check** -- the preflight doctor (`scripts/doctor.ps1`, dispatch 000036)
gains a sixth, report-only check: is the warm per-session PSES daemon alive and answering on its named pipe
right now (dispatch 000037)? Checks 1-5 confirm the bundle is INSTALLED; this confirms the language server is
actually RUNNING, closing the "installed vs actually working" gap -- a user can pass all five static checks
and still have a dead or wedged daemon. REPORT-ONLY: the probe observes and never launches, relaunches,
repairs, or kills the daemon. No new `userConfig` knob and NO change to the diagnostics status-token taxonomy
(the doctor keeps its own pass/fail/unknown vocabulary), so the 000027 drift-guard greens with no Tier-1 change.

The probe is non-disruptive and honest about the pipe-first + auto-relaunch design. It reuses the daemon's
existing `ping` action over the same named-pipe protocol the PostToolUse client uses -- a round-trip the
daemon answers WITHOUT touching its PSES child (no analysis, no state change), so it cannot wedge the live
daemon or steal its pipe. The four-state mapping respects the 000028/000030 semantics: a daemon answering its
pipe is `PASS`; a daemon alive but parked `unavailable` / `degraded`, or alive but not answering, is a `FAIL`
with the restart remedy; NO daemon present is a benign `PASS` (one auto-relaunches on the next edit -- never a
scary FAIL); and a state that cannot be determined from outside the session (no data dir, or several live
daemons and no session id to disambiguate) is an honest `UNKNOWN`.

### Added

- **Daemon-health check (`scripts/doctor.ps1`), dispatch 000037.** New pure decision `Test-DoctorDaemon`
  (unit-tested over injected observations) plus the live probes `Get-DoctorDaemonObservation` (discovery via
  the daemon's own durable handle -- the `<data>/session/<id>.json` details file and its recorded-pid
  liveness, exactly as the SessionStart reap does) and `Test-DoctorDaemonPingProbe` (the non-disruptive
  `ping` round-trip). An optional `-SessionId` argument scopes the check to a specific session; otherwise it
  resolves `$env:CLAUDE_SESSION_ID`, then discovers the live daemon(s). Nine new unit tests cover the mapping
  (healthy / parked-unavailable / degraded / wedged / absent-but-relaunchable / no-session-context /
  ambiguous), with the daemon and pipe state mocked.

### Notes

- Claude Code passes the session id to hooks on stdin, not as an environment variable, so a standalone
  `pwsh -File scripts/doctor.ps1` cannot key the check to its own session: it discovers the live daemon(s) by
  the durable handle and is honestly `UNKNOWN` when more than one is live and none is named. Run with
  `-SessionId` (or from inside the session) for a definitive scoped check.
- A `--fix` / repair mode stays out of scope (the doctor is report-only); it is deferred to a later slice,
  gated on evidence that "restart your session" is insufficient.

## [1.10.0] - 2026-06-22

MINOR: **dogfood diagnostic capture** -- every diagnostic the plugin surfaces is now also teed to a
local, append-only JSONL log (`dogfood/diagnostics.jsonl`), one entry per occurrence, each with an EMPTY
`verdict` field reserved for later manual annotation (dispatch 000039). This starts the accumulation clock
the roadmap's quality wave (rule curation, false-positive reduction, fix-suggestion quality) needs to rank
work on REAL diagnostics from REAL usage instead of guesses. It is CAPTURE ONLY: the annotation/review tool
that consumes the verdict field is a deliberate fast-follow (next_suggested). No new `userConfig` knob and
NO change to the diagnostics status-token taxonomy, so the 000027 drift-guard greens with no Tier-1 change.

Capture is a pure, INVISIBLE side channel: it runs AFTER the diagnostics are surfaced, is fully fail-safe
(any write failure is swallowed), and writes nothing to stdout -- so what is surfaced, its order, the
timing, and the hook's exit code are byte-for-byte unchanged whether capture succeeds, fails, or is absent.
The 000026 fail-safe spine and the 000024/000028 never-silent guarantee are preserved unchanged. The log
holds REAL source snippets and is gitignored -- it must NEVER be committed.

### Added

- **Diagnostic capture tap (`scripts/lib/lsp-common.ps1`, `scripts/lsp-client.ps1`), dispatch 000039.** At
  BOTH per-diagnostic emit sites in the PostToolUse client -- the in-process parser pre-pass and the
  warm-daemon PSScriptAnalyzer path -- the surfaced occurrences are appended to the dogfood log. Each entry
  carries: ISO-8601 `ts`, `file`, `line`, `col`, `ruleId` (the PSSA rule, or empty for a parser error),
  `source` (`PSScriptAnalyzer` or `parser`), `severity`, `message`, `snippet` (the full offending line), a
  stable `hash` over the rule id + the normalized offending-line shape (analysis-time de-duplication only:
  trim + collapse interior whitespace, case preserved), and an empty `verdict`. Every occurrence is logged
  (two identical diagnostics -> two entries); there is no dedup, sampling, or rate-limiting at capture. New
  helpers `Get-DogfoodLogPath`, `Get-DiagnosticShapeHash`, `New-CaptureRecordFromDiag`,
  `New-CaptureRecordFromParseError`, and the fail-safe `Add-DiagnosticCaptureEntries`, with new unit +
  integration tests -- including the load-bearing guard: a forced capture-write failure leaves the surfaced
  block byte-for-byte unchanged and the hook still exits 0.
- **`.gitignore` (new) + README "Dogfood diagnostic capture".** The whole `dogfood/` directory is gitignored
  so no captured source snippet is ever staged, and the README documents what is captured, that it is
  local-only and never committed, that it holds real source snippets, and how the `verdict` field is used
  later.

### Notes

- The log path defaults to `dogfood/diagnostics.jsonl` in the plugin tree and can be relocated with the
  `POWERSHELL_LSP_DOGFOOD_LOG` environment variable (also the test seam). It is NOT a `userConfig` knob.
- Capture only: the annotation/review tool that walks unannotated entries and lets you tag verdicts is the
  planned fast-follow.

## [1.9.0] - 2026-06-22

MINOR: **honest degradation on a security-control block** -- when the PSES / PSScriptAnalyzer
bootstrap fails on a managed Windows estate, the SessionStart banner now NAMES the most likely
blocking security control and the legitimate remediation instead of a generic "could not complete
(network/proxy?)" (dispatch 000038, building the 000032 L3 survey). It ENRICHES the existing
never-silent surface (000024/000028): the status stays `unavailable`, the message gets specific.
No new `userConfig` knob and NO new status token -- the four-token taxonomy is unchanged, so the
000027 drift-guard greens with no Tier-1 change (banner prose is not a frozen surface, CONTRACT.md
1.2).

The discipline is calibrated honesty: a control is NAMED only on POSITIVE EVIDENCE, never guessed.
ExecutionPolicy (Group-Policy scope) and Constrained Language Mode are cheaply and directly
queryable, so a coincident failure names them with `likely` confidence; App Control / WDAC and
Defender ASR are named `confirmed` only when a matching CodeIntegrity (3077 enforced / 3076 audit)
or Defender (1121 block / 1122 audit) event references a plugin component; Smart App Control is
reputation-gated, so it is only ever `possible` ("may be blocking ... until reputation accrues").
With no positive evidence the banner falls back to an honest diagnostic POINTER (network/proxy is
still the usual cause; here is how to check ExecutionPolicy, the language mode, and the CodeIntegrity
log) -- richer than a bare `unavailable`, never a fabricated control.

THE ABSOLUTE FENCE: the plugin DETECTS and EXPLAINS; it NEVER bypasses, disables, weakens, or
auto-modifies any control. Every remediation is INSTRUCTIONS for the user or their administrator
(allow-list, sign, adjust policy), never an action the plugin takes -- circumventing enterprise
security is exactly what gets a tool banned, so honest degradation is the entire value.

### Added

- **Security-block classifier (`scripts/lib/security-classifier.ps1`).** A pure, CLM-safe, mockable
  module: `Resolve-SecurityBlock` maps INJECTED evidence (ExecutionPolicy state, session language
  mode, Smart App Control state, CodeIntegrity / Defender block events) to the most likely control
  plus an actionable, instructions-only remediation, or an honest fallback when nothing is
  positively identified. Thin best-effort live probes gather the evidence, each independently
  fail-safe: a denied event-log permission, an absent log, a non-Windows host, or Constrained
  Language Mode degrades to "no evidence", never an exception. 27 new unit tests cover every path
  with the probes mocked.
- **Named security-block banner at SessionStart.** `scripts/session-start.ps1` now enriches the
  bootstrap-failure `additionalContext` line via the classifier. Fail-safe by construction: any
  classifier error (or a missing module) falls back to the prior generic banner, and the hook still
  exits 0 and never blocks editing (the 000026 spine is preserved).

### Notes

- Scope is L3 only (honest degradation on a block). Signing (L1), hash-verify (L2), the enterprise
  TRUST.md doc (L4), and the signed release pipeline (L5/L6) remain separate, later work.
- Wiring the 000036 doctor's generic security pointer to call this classifier is a natural follow-up
  (it depends on dispatch 000037 landing) and is intentionally NOT included here; the doctor's
  on-demand generic pointer and this SessionStart named banner remain distinct surfaces.

## [1.8.0] - 2026-06-21

MINOR: **preflight `doctor` self-check** -- a new report-only `scripts/doctor.ps1` that turns the worst
onboarding failure mode (the plugin is enabled but a prerequisite is missing, so diagnostics silently do
nothing) into a named, actionable fix-list (dispatch 000036). It is the on-demand bookend to the
000024/000028 never-silent spine: same honesty, a new entry point. Report-only by design -- it never
downloads, repairs, or runs the bootstrap. It deliberately does NOT detect security-control blocks
(WDAC / AppLocker / ExecutionPolicy / Smart App Control / Constrained Language Mode); that surface is the
separate ROADMAP L3 security track (survey 000032), so an indeterminate failure gets only one generic
pointer, with zero control-specific probing. No new `userConfig` knob and no change to the diagnostics
status-token taxonomy, so the 000027 drift-guard greens with no Tier-1 change.

### Added

- **Preflight doctor (`scripts/doctor.ps1`), dispatch 000036.** Runs an ordered set of checks and prints,
  per check, PASS / a specific failure naming the blocked component plus the remediation (tied to the
  README Requirements / Install / Troubleshooting) / an honest UNKNOWN when it genuinely cannot determine
  (for example when run outside a Claude Code session, where it cannot see the plugin data directory). The
  checks: (1) PowerShell 7 (`pwsh`) present and new enough for the hooks; (2) the plugin enabled
  (`defaultEnabled` is false); (3) the PSES bundle bootstrapped (the per-pin marker AND
  `Start-EditorServices.ps1`, the exact pair `ensure-pses.ps1` gates on); (4) PSScriptAnalyzer vendored AND
  importable; (5) the first-run download hosts reachable. Every pin, marker name, install path, and host is
  read single-source from `ensure-pses.ps1` / `ensure-pssa.ps1` (never hardcoded). Each check is a pure,
  mockable function returning a status object, unit-tested for pass / fail / unknown with the probes
  injected. Documented under README Troubleshooting. Report-only; exits non-zero only when a check FAILED.

## [1.7.0] - 2026-06-21

MINOR: **auto-relaunch the idle-stopped daemon** -- the next edit after a clean idle-stop now SILENTLY
relaunches the per-session daemon and recovers, instead of bannering "analyzer not reachable" on every
edit until the session is manually restarted (dispatch 000030). This converts the *recoverable* subset of
the 000028 no-daemon state into silent recovery, while keeping every 000028 honest banner as the fallback
for the cases that genuinely cannot recover. It builds directly on the 000028 pipe-first daemon + client
connect-fail backstop. No new `userConfig` knob; the four status tokens are unchanged (recovery reuses the
transient `incomplete` during the relaunched daemon's init window), so the 000027 drift-guard greens with
no Tier-1 change. `idleTtlMin`'s frozen meaning is unchanged -- auto-relaunch COMPLEMENTS it (free the
daemon when truly idle, bring it back exactly when active again).

### Added

- **Silent recovery of a cleanly idle-stopped daemon (dispatch 000030).** When a PostToolUse edit finds
  the daemon unreachable AND the condition is the recoverable no-daemon case, the client now silently
  relaunches the daemon -- via the EXACT pipe-first launch path SessionStart uses (extracted into a shared
  `Start-PsesDaemonDetached`) -- then reconnects within the existing hard cap. The relaunched daemon comes
  up pipe-first, so the first edit during its ~init window honestly gets the transient `incomplete`
  ("re-warming -- this edit was NOT checked"); the next edit gets real analysis. Resource hygiene is
  preserved: the daemon still self-terminates after `idleTtlMin`; it simply comes back on the next edit.

### The recoverable-vs-permanent gate (why it cannot spin)

- **The gate is structural at the pipe, not a heuristic.** The client's unreachable (`$null`) response IS
  the recoverable condition -- it means there is no daemon process at all (a clean idle-TTL self-terminate,
  a crash, or the ~150ms pre-pipe launch sliver). A PERMANENT init failure never reaches it: the 000028
  pipe-first daemon stays UP serving the reachable `unavailable` status (never `$null`), so a broken bundle
  is never relaunched. Even the edge where a broken-bundle daemon ALSO idle-stopped relaunches exactly ONCE
  and then re-parks alive serving `unavailable` (pipe-first daemons park, they do not exit-and-bounce) --
  so there is no relaunch loop, by construction.
- **Bounded: at most one relaunch per cooldown window** (a per-session stamp, ~the daemon init deadline).
  A relaunch that is suppressed by the cooldown, finds no host, or whose spawn fails ALWAYS falls back to
  the honest banner -- so the bound can only ever cost a banner, never a missed check.

### Changed

- **Backstop banner wording refined (prose-only, no token change).** After an auto-restart the client no
  longer tells the user to "start a new session" -- a relaunch in progress reads "the analyzer had stopped
  and is being restarted -- this edit was NOT checked; your next edit should be," and "could not be
  restarted automatically" appears ONLY when the relaunch genuinely failed or was suppressed. A clean pass
  still renders nothing (the byte-identical warm path).

### Invariants held

- **Never-silent (the 000022->000028 spine).** Recovery is SILENT only when it actually succeeds (and even
  then the first init-window edit honestly says "not checked yet"); a failed or suppressed recovery
  surfaces the honest banner. The only new silence is a SUCCESSFUL recovery -- correct, because the edit
  then gets analyzed.
- **The 000028 surfaces are intact.** Sub-case A (transient `incomplete`) and sub-case B (permanent
  `unavailable`, never relaunched) are unchanged; SessionStart's launch is byte-equivalent (the extracted
  `Start-PsesDaemonDetached` carries the same args + the 000026 cross-platform detachment). All prior
  suites (000022/024/025/026/027/028) stay green on all four CI legs.

## [1.6.1] - 2026-06-20

**License change only -- relicensed FORWARD from MIT to GPLv3 (`GPL-3.0-or-later`), with ZERO code
or runtime change** (dispatch 000029). Every shipped `.ps1` is byte-identical to 1.6.0; the daemon,
the diagnostics output, the four status tokens, and all four install-failure surfaces behave exactly
as before. This is a PATCH by SemVer (no API or behavior change) -- the significance is legal, and it
is carried in this entry, not in the version digit.

### Why

Publish-readiness, not monetization. GPLv3 is copyleft: anyone who distributes a modified version
must keep it open under the same terms. Plain GPLv3 (not AGPL -- the tool is 100% local) is the
deliberate fit for an open release.

### Changed

- **`LICENSE`** is now the verbatim canonical GPLv3 text, fetched from
  <https://www.gnu.org/licenses/gpl-3.0.txt> and **byte-verified** (35,149 bytes, LF, no BOM;
  SHA-256 `3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986` -- the canonical FSF
  hash). Not hand-typed or paraphrased.
- **SPDX id `GPL-3.0-or-later`** is declared consistently across the three authoritative sites:
  `LICENSE`, `.claude-plugin/plugin.json` (`license`), and this README's License section.
  (`marketplace.json` has **no** `license` field in the Claude Code marketplace schema -- the
  per-plugin license lives in `plugin.json` -- so it carries none.) A new CI **drift-guard** fails
  the build if these sites ever disagree.
- **`THIRD-PARTY-LICENSES.md`** (new) documents the two components the plugin **downloads at install
  time** (it does not bundle or redistribute them): PowerShell Editor Services and PSScriptAnalyzer,
  both MIT (Microsoft), pinned in `ensure-pses.ps1` / `ensure-pssa.ps1`. MIT is GPL-compatible; their
  notices travel inside the downloaded bundles and are neither modified nor relicensed.

### Forward-only -- prior releases stay MIT

This license change is **forward-only and does not reach backward**. **Releases v1.0 through v1.6.0
remain under the MIT license they were published with** -- that grant is irrevocable and is **not**
revoked, rescinded, or diminished here. Anyone using a v1.0-v1.6.0 release keeps their MIT rights.
This is normal and expected for a license change, not a problem. From **v1.6.1 forward** the project
is `GPL-3.0-or-later`.

### Not legal advice

This is the standard mechanical way to perform a forward license change, not legal advice. For a
serious public release, a human/legal sanity check on the exact license text and the third-party
attribution is advisable.

## [1.6.0] - 2026-06-20

MINOR: **pipe-first daemon** -- close the no-pipe silent first-edit miss, with warm-start as the
latency win riding free on the same change (dispatch 000028). This dispatch began as "warm-start"
and was reshaped under its own survey (the 000026 (A)->(B) pattern): the survey measured that the
costly PSES init is **already** eager, so warm-start's standalone win was small (~0.75s typical),
while it exposed a higher-severity correctness gap -- a first edit that raced PSES startup got
**nothing, not even a banner** (the honesty banner rides the daemon's pipe, and the pipe did not
exist until after init). The primary deliverable is now the correctness fix; warm-start is the
documented side effect. No new `userConfig` knob; the four status tokens are unchanged (the
`unavailable` **prose** is generalized -- a PATCH-level refinement per CONTRACT.md -- not a new
token).

### Fixed

- **The no-pipe silent miss (the headline -- a never-silent / could-not-X spine gap).** The daemon
  now creates its named pipe **before** bringing PSES up, then finishes PSES init **cooperatively**
  in the serve loop. A first edit that arrives while PSES is still starting -- or after PSES fails
  to start -- always reaches a daemon that answers with an **honest banner**, never the old silent
  connect-fail (`return $null` -> `exit 0`, no banner). Two cases, both previously silent:
  - **Still starting (transient):** a request during init is served `incomplete`
    ("analysis did not complete -- this edit was NOT checked"); the next edit succeeds once ready.
  - **Present but failed to start (permanent):** a bundle present but unable to initialize (startup
    failure / init timeout) -- which 000024 had deliberately left as a silent `exit 1` before the
    pipe -- now keeps the daemon **up** serving the permanent `unavailable`, never exit.
- **Client-side never-silent backstop (closes the residual no-pipe window -- so the silence fix has
  NO silence window).** Pipe-first closes the dominant ~4-13.5s PSES-init window from the daemon
  side, but the honesty banners ride the pipe -- so any case with NO pipe still had no channel: the
  brief (~150ms) sliver between the daemon process launching and it creating the pipe, and any
  session whose daemon has stopped (idle-TTL self-terminate, or the daemon process died). The
  PostToolUse client (`lsp-client.ps1`) now surfaces its OWN honest banner ("the analyzer was not
  reachable -- this edit was NOT checked ... start a new session to restart it") whenever the daemon
  is unreachable, instead of the old silent `exit 0`. Every could-not-analyze case is now visible --
  startup race, present-but-failed init, an idle-stopped daemon (previously silent), or a
  connect/read failure. Gated on the unreachable (`$null`) response, which a healthy clean pass is
  **never** (a clean result returns an ok object and still renders nothing), so the byte-identical
  warm/clean path is untouched.

### Added

- **Warm-start (the latency win, riding free).** Once PSES goes ready, the daemon drives one
  synthetic in-memory analysis so PSScriptAnalyzer loads + compiles its rule engine in the idle gap
  **before** the user's first real edit -- so that edit pays only the per-file cost, not the
  analyzer cold-start (measured ~0.77s warm / ~2.2s cold-box removed from the first edit). Always
  on, best-effort, off the request path; a failed warm just means the first edit self-warms as
  before. Proven at the state level (PSES ready + pre-warmed before the first request); timing is
  logged informationally and is **not** a CI gate (the 000026 "no flaky wall-clock proxy" lesson).

### Changed

- **`unavailable` banner prose generalized (token set unchanged).** It now covers BOTH "never
  installed (the bootstrap did not complete)" AND "installed but failed to start," and lands the
  **permanence** explicitly ("OFF for this whole session until it is fixed and the session is
  restarted") -- kept distinct from the transient `incomplete`. Per the CONTRACT.md freeze this is a
  prose refinement, not a taxonomy change: the four-token set `{ok, incomplete, degraded,
  unavailable}` is untouched and the drift-guard greens without a Tier-1 change.
- **`idleTtlMin` x warm-start reconciled** (the forward-compat note banked in CONTRACT.md, now
  closed): the idle clock starts at daemon launch and resets only on a real client request -- the
  internal pre-warm does not count -- so a never-edited session still self-terminates after
  `idleTtlMin`, whose meaning is unchanged.

### Invariants held

- The SessionStart hook stays non-blocking (000026): pipe-first only reorders what the **detached**
  daemon does, reaching "pipe open" sooner, never blocking the hook. The 000024/000026 surfacing
  tests stay green on all four legs.
- Warm vs cold diagnostics are byte-identical (latency-only): the warm happy path still renders no
  banner; the existing diagnostics tests + the 000027 drift-guard stay green.
- Supervised re-spawn (000022) is preserved: the mid-session crash path is unchanged; pipe-first
  only adds the cooperative FIRST-init path alongside it.

## [1.5.3] - 2026-06-20

PATCH: formalize the plugin's public surface as a 1.x semver contract and add a runnable CI
drift-guard. This ships a new document (`CONTRACT.md`) and a new test only -- **zero runtime
change**: every shipped script is byte-identical to 1.5.2, and the warm path, the diagnostics
output, and all four install-failure surfaces behave exactly as before. No `userConfig` knob is
added, removed, or renamed; no status token changes.

### Added

- **`CONTRACT.md` -- a two-tier 1.x semver freeze (dispatch 000027).** Tier 1 (CONTRACTUAL,
  drift-guarded): the 13 `userConfig` knob names (additive-only) and the four-token diagnostics
  status taxonomy `{ok, incomplete, degraded, unavailable}`, plus the property that `ok` renders
  an empty banner (the byte-identical warm path) while each non-ok token renders a distinct,
  non-empty, visible banner. Tier 2 (ASPIRATIONAL -- documented but **not** semver-contractual
  and **not** drift-guarded): the install-failure visibility guarantee, with the 000024/000026
  integration tests cited as its living evidence. The freeze is token-level, not prose-level
  (banner wording stays refinable under PATCH); knob names are frozen while behavior-neutral
  default re-tuning stays MINOR/PATCH and a behavior-altering default change is a MAJOR; and the
  `enableStats` stats-log format (absolute vs redacted paths) is explicitly **not** a frozen
  output field.
- **A CONTRACT.md drift-guard (extends the dispatch 000025 README Describes).** Two new Pester
  Describes assert `CONTRACT.md` freezes **exactly** the manifest `userConfig` keys and
  **exactly** the status tokens the code emits. Ground truth is extracted mechanically, live from
  source -- the manifest keys are parsed from `plugin.json`, and the status tokens are read from
  the `Get-DiagnosticsStatusBanner` switch via AST plus the clean token from calling
  `Resolve-AnalysisStatus` -- with **no** hand-maintained baseline list in the test. Adding a knob
  to the manifest or renaming a status token turns a CI leg red until both `CONTRACT.md` and the
  README record it. The README and CONTRACT guards are separate Describes, so a red leg names
  which document drifted.

## [1.5.2] - 2026-06-20

PATCH: fix a non-Windows session-startup defect (dispatch powershell-lsp/000026). On macOS and
Linux the SessionStart hook leaked its stdin/stdout/stderr handles to the detached PowerShell
Editor Services daemon, so the daemon held Claude Code's hook pipes open for the whole session.
Windows was never affected. No `userConfig` knob is added, removed, or renamed; diagnostics
output is byte-for-byte unchanged.

### Fixed

- **The detached daemon no longer inherits the SessionStart hook's standard handles on
  macOS/Linux (dispatch 000026).** On non-Windows the daemon was launched with a bare
  `Start-Process`; with no ShellExecute equivalent there, it inherited the hook's
  stdin/stdout/stderr by normal POSIX file-descriptor inheritance and held those pipes open for
  its entire lifetime. Because Claude Code's read of a SessionStart hook's stdout does not reach
  EOF while a child holds the write-end, this could **stall session startup** until the global
  hook timeout (cf. upstream claude-code #43123, affecting >= v2.1.87) -- on *every* non-Windows
  session, since the daemon launches every time -- and, in the clean-box install-failure case,
  it dropped the `additionalContext` "diagnostics unavailable" banner that dispatch 000024 added.
  The daemon's three standard streams are now redirected to per-launch files (stamped, retired by
  the existing log sweep) so it no longer holds the hook pipes. Windows is unchanged: there
  `-WindowStyle Hidden` routes the launch through ShellExecute, which structurally does not pass
  inheritable handles to the child. The load-bearing first-edit surface (the daemon-served
  `unavailable` on the PostToolUse channel) was never affected and stayed green on all platforms.
- **The dispatch 000024 SessionStart-surfacing integration test now passes on all four CI legs**
  (macos-pwsh, ubuntu-pwsh, windows-pwsh, windows-powershell). It had been correctly red on the
  two non-Windows legs since 000024 -- it was catching this defect, not a fixture flake.

## [1.5.1] - 2026-06-20

PATCH: docs-honesty and diagnosability hardening with no user-visible behavior change
(dispatch powershell-lsp/000025, closes the 000023 launch-readiness audit's backlog #3,
#4, and #7). Diagnostics output is byte-for-byte unchanged; the only value that moves on
the wire is a stale version label, now corrected. No `userConfig` knob is added, removed,
or renamed.

### Fixed

- **Three stale, drifted host-version literals now read the real plugin version from one
  source (dispatch 000025, 000023 audit S1b).** `pses-stdio.ps1` (was `1.0.0`),
  `pses-daemon.ps1` (was `1.1.0`), and the LSP `clientInfo.version` in `lsp-common.ps1`
  (was `1.1.0`) reported versions that had not tracked the plugin since early releases, and
  `bump-version.ps1` did not touch them. A new `Get-PluginVersion` reads
  `.claude-plugin/plugin.json` at runtime (cached, off the hot path), so every stamp now
  reflects the manifest and can never go stale again -- not even on a hand-edit that
  bypasses the bump helper. The same one-place-for-one-fact principle as the 000023 M1
  decorative-constant finding.

### Added

- **Plugin version in the daemon startup log (dispatch 000025, 000023 audit S1a).** The
  daemon start banner now reads `powershell-lsp <version>`, so a stranger's bug report can
  be tied to a specific plugin version from the log alone -- the highest-leverage support
  fix for a paid product. It is logged before the PSES launch, so even a failed or
  `unavailable` first start still records its version.
- **README documents the full analysis-status taxonomy (dispatch 000025).** A new
  "Diagnostics status" section explains all four statuses a user can see -- `ok` (silent),
  `incomplete` (transient; this edit was not checked), `degraded` (parser-only;
  PSScriptAnalyzer unavailable), and `unavailable` (install/bootstrap failure) -- with what
  each means and how to act, now that 000024 completed the set.
- **README notes that `stats.jsonl` records absolute file paths (dispatch 000025, 000023
  audit S1c, closes backlog #7).** Opt-in telemetry (`enableStats`, default off) writes the
  full path of each analyzed file; the README now documents this so a user can sanitize a
  log before sharing. Path redaction is deferred as a later enhancement.

### Changed

- **README config table now documents every `userConfig` knob (dispatch 000025, 000023
  audit D1, closes backlog #4).** The four knobs the table omitted -- `enableStats`,
  `settingsPath`, `scopeToEdit`, `editContextLines` -- are now documented, so the table
  matches the manifest exactly (asserted by a unit test).
- **README currency refreshed to Claude Code 2.1.183 (dispatch 000025, 000023 audit D1,
  closes backlog #3).** Native `.lsp.json` registration was re-confirmed inert through
  2.1.183 (2026-06-19); the "Why a hook" section now reflects that span rather than lagging
  at 2.1.167. The honesty that native registration is inert and the hook is the production
  path is unchanged.

## [1.5.0] - 2026-06-20

MINOR: extends the 000022 "never report clean when it could not analyze" guarantee from
mid-session to install-time. A clean-box bootstrap failure (offline, behind a corporate
proxy, or with GitHub blocked) is now VISIBLE -- the first edit on a clean-parsing file
shows an explicit "diagnostics unavailable -- PowerShell editor services not installed"
banner instead of silence that looked identical to "analyzed, clean." Entirely additive:
the surface appears only on a broken install; the healthy warm path is byte-for-byte
unchanged, and no `userConfig` knob is added, removed, or renamed.

### Added

- **Surface a silent first-start install failure (dispatch powershell-lsp/000024, closes
  the 000023 launch-readiness audit's backlog #1).** When the PowerShell Editor Services
  bundle never bootstrapped (a clean box with no network), the daemon now comes up far
  enough to serve an explicit `unavailable` status over its named pipe instead of exiting
  before the pipe exists -- so the first edit renders a visible "not installed -- the
  bootstrap did not complete (network/proxy?)" banner rather than nothing. `session-start`
  also surfaces the failure immediately via SessionStart `additionalContext`. The new
  `unavailable` status is deliberately distinct from the transient `incomplete` (000022) --
  a broken install needs a different remedy than a retryable miss -- and its wording is
  owned in one place (`Get-DiagnosticsStatusBanner`), so the daemon and client cannot drift.

### Fixed

- **`ensure-pses` now fails loud and non-destructively (dispatch powershell-lsp/000024,
  closes the 000023 audit's backlog #2).** A bootstrap failure now writes a clear stderr
  message and exits non-zero (mirroring `ensure-pssa`), so the orchestration layer can see
  and surface it instead of swallowing a silent, log-only miss. The bootstrap also stages
  and verifies the download in a temp area before touching the live bundle (renaming any
  existing bundle aside and restoring it on a swap failure), so a failed re-run leaves the
  previously working bundle intact rather than deleting it before a single-attempt download.

## [1.4.0] - 2026-06-15

MINOR: marks two capabilities that shipped since 1.3.0 -- repo-local
`PSScriptAnalyzerSettings.psd1` honoring (000018) and edit-range diagnostic scoping
(000019) -- alongside the telemetry foundation and manifest-honesty work that supported
them, and adds a lockstep version-bump helper so the two version surfaces can never drift
apart again. Entirely additive: new `userConfig` knobs and new opt-out-able behavior, with
no knob removed or renamed and no change to the hook/registration contract.

### Added

- **Honor a repo-local `PSScriptAnalyzerSettings.psd1` (dispatch powershell-lsp/000018).**
  The analyzer now discovers and applies the nearest `PSScriptAnalyzerSettings.psd1`,
  walked up from the edited file and bounded at the project root, so a repo's own analyzer
  configuration (custom rule set, severities, suppressions) is honored instead of ignored.
  A new `settingsPath` knob overrides discovery with an explicit **absolute** path (a
  relative value is ignored); empty = auto-discover. The settings file is resolved per
  edit and applied to the warm PSES analyzer pass.
- **Scope diagnostics to the edited lines (dispatch powershell-lsp/000019).** A new
  `scopeToEdit` knob (**default on**) filters the surfaced diagnostics to those overlapping
  the lines the edit actually touched, so the feedback is what the edit is responsible for
  rather than the whole file. It **fails open** to whole-file whenever the touched range
  cannot be determined -- a new-file `Write`, a failed edit, or an unparseable payload --
  so scoping never hides a diagnostic. A companion `editContextLines` knob (default `0`,
  because the edit's structured patch already carries a few context lines) widens the kept
  window. Overlap, not containment: a multi-line diagnostic straddling the edit boundary is
  kept. The syntax-error parser pre-pass is always surfaced unscoped (syntax errors cascade
  off-edit).
- **Per-edit telemetry foundation and readout (dispatch powershell-lsp/000015, Track A).**
  An opt-in `enableStats` knob appends one JSONL timing line per analyzed edit to
  `logs/stats.jsonl` (rotating, ~5 MB) -- observe-only, it never changes diagnostics output
  -- and `scripts/show-stats.ps1` summarizes per-stage p50/p95 (connect, analysis,
  code-action, total), cache-hit rate, path-taken breakdown, and sample count. The
  edit-scope feature (000019) rides this foundation: the daemon reports the pre-scope total
  and post-scope surfaced counts, and `show-stats.ps1` prints the resulting noise
  reduction, so the trimming is measured rather than assumed.
- **`scripts/bump-version.ps1` -- lockstep version-bump helper (this release).** Writes one
  target version into both `.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`
  from a single input -- lockstep by construction, so a future release physically cannot
  bump one surface and forget the other (the 1.3.0 drift reconciled below). Dry-run by
  default (it prints the plan and writes nothing without `-Apply`), idempotent, surgical
  (only the version token changes; encoding and line endings are preserved verbatim), and
  ASCII-clean. It prints the `git tag v<version>` command for the post-merge step but never
  runs `git tag` / `git push` -- tagging stays a manual gate.

### Changed

- **`scopeToEdit` defaults to on.** After an edit, surfaced diagnostics are scoped to the
  edited lines by default. This is a default-behavior change, but additive and fully
  reversible: set `scopeToEdit` to `0` / `false` / `off` to restore the prior whole-file
  behavior, which remains byte-identical to pre-1.4.0. Because scoping fails open, it can
  only surface a superset of what it would otherwise suppress -- it never hides a diagnostic
  it cannot place -- so the change forces no config or workflow adjustment (MINOR, not
  MAJOR).

### Docs

- **Manifest description reconciled with what ships (dispatch powershell-lsp/000016).** The
  `plugin.json` / `marketplace.json` description now states diagnostics and PSScriptAnalyzer
  fix suggestions as the shipped capability, with hover, go-to-definition, and
  find-references named as roadmap items pending Claude Code plugin LSP-server registration
  ([#66987](https://github.com/anthropics/claude-code/issues/66987)), rather than implying
  they are present today.
- **Marketplace version reconciled to the shipped release (dispatch powershell-lsp/000017).**
  `marketplace.json` `metadata.version` had drifted behind `plugin.json` at 1.3.0 and was
  realigned. This release makes that lockstep automatic via the bump helper above, so the
  drift cannot reopen.
- **Pull-model LSP features remain registration-gated (dispatch powershell-lsp/000015,
  Track B).** `docs/upstream/pull-feature-gating-probe.md` records the read-only verdict:
  the four pull-model features (hover, go-to-definition, find-references, document-symbols)
  cannot be delivered through the surface this plugin ships today -- the block is the
  empirically inert Claude Code plugin LSP-server registration path (#66987), not a PSES
  capability gap and not a hook-surface gap. PSES already speaks these features over the
  warm daemon; only the registration channel is missing.

## [1.3.0] - 2026-06-07

MINOR: the macOS (`macos-pwsh`) warm-daemon path is now CI-verified -- a newly
verified platform (dispatch powershell-lsp/000009, Track A).

### Added

- **macOS warm-daemon path is now CI-verified.** A `macos-pwsh` (`macos-latest`,
  `pwsh`) leg was added to the CI matrix with the same daemon-log artifact capture as
  the other legs, and the warm-daemon integration suite (one-daemon bring-up, the
  settled PSScriptAnalyzer pass, clean SessionEnd) is **un-skipped on macOS and green**
  alongside the two Windows legs and Linux. README "Platform support" now claims macOS
  to exactly what CI proves. macOS needed no code changes: the 1.2.0 generic-POSIX
  fixes (omit `workspaceFolders`, POSIX `ConvertTo-FileUri`) and the already-authored
  `ps`-based process-probe fallback (no `/proc` on BSD) carried over as-is, so the
  integration suite passed on the first CI attempt.

### Docs

- **Registration watch: no upstream movement (Track C).** Re-checked since 1.2.0 --
  Claude Code 2.1.168 shipped (changelog: bug-fixes / reliability only, no plugin-LSP
  registration change); claude-code#15168 / #15148 and claude-plugins-official#379
  remain open and untouched; PR #378 stays closed-unmerged. The held
  `docs/upstream/claude-code-lsp-registration.md` refutation is unchanged in substance
  and verified postable, with a dated note that the 2.1.167 datapoint still stands as
  of 2.1.168.
- **Hook-surface expansion proposal (Track D).** Added `docs/hook-surface-proposal.md`
  -- a survey of whether PSES capabilities beyond diagnostics (rename, code actions,
  formatting, workspace symbols, hover) should ride the hook architecture. Conclusion:
  decline all; those are pull/positional features that belong to Claude Code's native
  `LSP` tool (blocked only by the registration bug above), not the event-driven hook
  surface. Diagnostics stays the one capability whose shape fits.

## [1.2.0] - 2026-06-06

MINOR: the Linux (`ubuntu-pwsh`) warm-daemon path is now CI-verified -- a newly
verified platform. Closes both open unknowns from 000007 (dispatch
powershell-lsp/000008).

### Added

- **Linux warm-daemon path is now CI-verified.** The `ubuntu-pwsh` CI leg now runs the
  full warm-daemon integration suite (one-daemon bring-up, the settled
  PSScriptAnalyzer pass, and clean SessionEnd) and is green alongside both Windows
  legs. README "Platform support" now claims Linux to exactly what CI proves; macOS
  stays authored but unverified.

### Fixed

- **PSES v4.6.0 `NullReferenceException` on `initialize` (Linux only).** PSES throws an
  NRE inside its own `OnInitialize` handler (`PsesLanguageServer.cs:150`, the
  workspace-folder add path) when the client's `initialize` carries `workspaceFolders`
  -- on Linux; Windows is unaffected, which is why the Windows legs always passed this
  handshake. The daemon now omits `workspaceFolders` and relies on `rootUri` alone (the
  warm path opens each file explicitly via `didOpen`/`didChange`, so multi-root folders
  are not needed for diagnostics).
- **`ConvertTo-FileUri` returned a null URI on POSIX.** The `[System.Uri]` string cast
  yields a null/relative URI for a POSIX absolute path (`/home/x` -- no drive, no
  scheme); `.AbsoluteUri` on that is null, so the first diagnostics request broke at
  `$uri.ToLowerInvariant()`. The builder now constructs `file://<path>` explicitly on
  POSIX (percent-escaping each segment); the Windows branch (uppercase drive letter) is
  unchanged.

### CI / diagnostics

- **Daemon logs are uploaded as a per-leg CI artifact.** The integration test's data
  root is overridable via `PSLS_TEST_DATA_DIR` (default unchanged locally); CI pins it
  to a workspace path and always-uploads `pses-daemon.log` / `pses-server-*.log` /
  `pses-stderr-*.log` as `daemon-logs-<leg>`, so a bring-up failure is diagnosable
  instead of opaque. This is what made the two Linux fixes above findable.

### Docs (installed-cache `.lsp.json` registration: tested, still inert)

- **Closed the 000007 "installed-cache `.lsp.json`" caveat.** A throwaway plugin whose
  source ships a clean top-level-map `.lsp.json` with **literal** commands was installed
  through the real `/plugin` flow (the installer copies it into the cache -- the exact
  installed-cache configuration the caveat had left untested, reached with zero
  hand-writes), then the builtin `LSP` tool was probed after a full restart:
  `No LSP server available`. The installed real plugin (template-var `.lsp.json` in its
  cache) is inert the same way. So the `.lsp.json`-**file** path is **inert on Claude
  Code 2.1.167**, with literal commands and template variables alike -- a definitive
  refutation of the installed-cache "it works" reports (most likely a CC version
  difference). README and the held `docs/upstream/` draft updated to the definitive INERT
  framing; the draft stays a DRAFT (not posted).

## [1.1.2] - 2026-06-06

PATCH: a documentation correction (no code change). Survey-then-ship dispatch
(powershell-lsp/000007) across three maintenance tracks -- only the Track A docs
correction was ripe to ship.

### Docs

- **Corrected the native `.lsp.json` / registration framing.** Re-tested plugin LSP
  registration on Claude Code 2.1.167 with the strict methodology -- a clean
  top-level-map `.lsp.json` carrying **literal** commands (no `${CLAUDE_PLUGIN_ROOT}` /
  `${user_config.*}` template variables), loaded into a **freshly started** process
  (`--plugin-dir`, a full restart, not `/reload-plugins`). The builtin `LSP` tool
  still returned `No LSP server available for file type: .ps1`, so the inertness is
  not a reload-vs-restart or template-variable artifact. (One path was not tested -- a
  `.lsp.json` file inside an installed plugin's cache dir, to avoid writing the
  installer-owned cache -- so this narrows the gap rather than closing it.)
- **Corrected the upstream citation.** claude-plugins-official PR #378 (the proposed
  `.lsp.json` packaging fix) was **closed unmerged** (2026-02-11); issue #379 remains
  open and unaddressed. README and the held `docs/upstream/` draft updated to match.

### Notes (surveyed, nothing else shipped)

- **Pins already current.** PSES `v4.6.0` and PSScriptAnalyzer `1.25.0` are the newest
  published releases -- no bump available; the PSES `PrepareRenameHandler` NRE remains
  unfixed upstream.
- **Cross-platform still unverified.** Enabling the warm-daemon integration tests on
  the ubuntu-pwsh CI leg showed the daemon does not reach `ready` on Linux (bring-up
  fails; both Windows legs stayed green). The non-Windows path stays
  authored-but-unverified; no platform claim changed.

## [1.1.1] - 2026-06-06

### Fixed

- **First-run failure on Claude Code v2.1.167.** On a clean install with no saved
  config, all three hooks (SessionStart, PostToolUse, SessionEnd) errored before
  running -- `Failed to run: Plugin option 'ps_host' isn't set` -- so a stranger got
  zero diagnostics and three red errors. Root cause: Claude Code did not apply the
  `userConfig` schema defaults to `${user_config.*}` substitution in hook commands,
  and the hooks used `${user_config.ps_host}` as the **interpreter**, so the very
  first reference was unset and the command could not launch.

### Changed

- **Hook commands no longer use `${user_config.*}` substitution.** The interpreter is
  now a literal `pwsh`, and every knob is self-sourced inside the scripts from the
  `CLAUDE_PLUGIN_OPTION_<key>` environment variables Claude Code exports, each with a
  fallback to its prior default (`Get-PluginOption` / `Get-PluginOptionInt`). This is
  immune to the substitution/persistence behavior above: zero saved config yields
  working defaults, and saved config still applies. The inline `lspServers` block and
  `docs/lsp.json.template` were moved to a literal `pwsh` command for the same reason.
- **`pwsh` (PowerShell 7) is now required to launch the hooks.** Windows PowerShell
  5.1 alone can no longer bootstrap them; it remains supported as the PSES *child*
  host via `ps_host`. See README "Requirements" and "Troubleshooting".

### Deviation from 1.1.0 (forced, field-evidence-backed)

This breaks byte-identity with the mande-tooling 1.1.0 source for `plugin.json`,
`scripts/session-start.ps1`, `scripts/lsp-client.ps1`, and `scripts/lib/lsp-common.ps1`.
The change is mandatory -- 1.1.0 is unusable on a clean install on CC v2.1.167
(evidence: the 000005 fresh-install proof, 2026-06-06). Same class of forced,
field-evidence deviation as the v4.6.0 rename-capability inversion in 1.1.0.

## [1.1.0] - 2026-06-05

### Added

- **Warm-start PSES daemon.** A long-lived, per-session process
  (`scripts/pses-daemon.ps1`) now owns one warm PowerShell Editor Services child
  (over stdio) and serves diagnostics over a named pipe
  (`powershell-lsp-<sessionid>`). This removes the per-edit cold-start that
  dominated the loose-hook latency.
- **PostToolUse client** (`scripts/lsp-client.ps1`): connects to the warm daemon,
  requests diagnostics for the edited `.ps1`/`.psm1`/`.psd1`, and returns them to
  Claude via `hookSpecificOutput.additionalContext`. Connect timeout 2s with one
  retry, 5s hard cap, and graceful degradation to log-only if the daemon is down.
- **SessionStart orchestration** (`scripts/session-start.ps1`): runs `ensure-pses`
  and `ensure-pssa`, sweeps rolling logs (keep-last-10 per family), reaps OUR
  stale daemons (recorded pids only, verified by command line), and launches
  exactly one daemon for the session.
- **SessionEnd teardown** (`scripts/session-end.ps1`): sends a graceful shutdown
  over the pipe (daemon issues LSP `shutdown`/`exit` to PSES, then exits), with a
  verified-pid fallback.
- **Pinned PSScriptAnalyzer** (`scripts/ensure-pssa.ps1`): vendors PSSA `1.25.0`
  into `${CLAUDE_PLUGIN_DATA}/modules`, prepended to the PSES child's
  `PSModulePath` so the analyzer pass runs (PSES emits only parser errors
  without it).
- **Shared library** (`scripts/lib/lsp-common.ps1`): host detection, file-URI
  construction, LSP framing, and diagnostics ordering/dedupe, dot-sourced by the
  daemon, client, hooks, and tests.
- Hooks declared as first-class plugin components (SessionStart, PostToolUse,
  SessionEnd) in `plugin.json`. `-NoLogo -NoProfile` on every host launch; all
  state, logs, and pids under `CLAUDE_PLUGIN_DATA` only.

### Encoded landmines

- **File URIs use UPPERCASE drive letters.** `[System.Uri].AbsoluteUri`
  lowercases the drive on .NET; the builder now fixes it back to uppercase.
- **Wait for the settled publish.** PSES publishes an early (often empty) parser
  pass before the PScriptAnalyzer pass; the daemon waits for a quiet window after
  the last publish rather than reporting the first.
- **Rename capability IS declared (deviation -- see below).**

### Portability and self-bootstrap hardening

- Zero hardcoded user paths in shipped scripts (verified by grep): every path is
  built from `CLAUDE_PLUGIN_DATA`/`CLAUDE_PLUGIN_ROOT` + `Join-Path`.
- Single shared host-detection helper `Resolve-PsHost` (prefer `pwsh`, fall back
  to `powershell`, log a clear message and abort bring-up if neither is found).
- Both bootstrap pins are documented with a one-variable bump path
  (`$PsesTag` in `ensure-pses.ps1`, `$PssaVersion` in `ensure-pssa.ps1`); see the
  README "Pinned versions" table.
- **Cross-platform forward-compat AUTHORED but not CI-verified here** (this build
  ran Windows only): `Test-OnWindows` guards isolate the one Windows-only call
  (`Win32_Process` command-line lookup) behind a cross-platform
  `Get-ProcessCommandLine` (Linux `/proc`, macOS `ps`); named pipes use
  `System.IO.Pipes` (Unix domain socket semantics on *nix are acceptable); no
  backslash path literals; the detached daemon launch is guarded per platform.
  Marked for CI verification in a later stage.
- Fresh-machine simulation passes: pointed at an empty `CLAUDE_PLUGIN_DATA`,
  SessionStart bootstraps PSES (`v4.6.0`) and PSScriptAnalyzer (`1.25.0`) from
  their pins and a diagnostics edit round-trips end to end.

### Testing and CI

- Pester 5 regression suite under `tests/`:
  - unit: file-URI drive-letter casing (Windows-gated), the rename-capability
    invariant (asserts it IS declared -- see the deviation below), shared host
    detection, diagnostics ordering/dedupe, and an ASCII-clean + parse check over
    every shipped `.ps1`;
  - integration (Windows): one-daemon bring-up, the settled PSScriptAnalyzer pass
    (an unapproved-verb fixture must yield `PSUseApprovedVerbs`, proving the
    early-publish wait), and clean SessionEnd with no orphaned daemon/PSES.
- `tests/run-tests.ps1` bootstraps Pester 5 to CurrentUser scope only and runs
  the suite. Green on BOTH local hosts: `pwsh` 7.6.2 and Windows PowerShell 5.1
  (35/35 each).
- `.github/workflows/powershell-lsp-ci.yml`: matrix `windows-latest` (`pwsh` +
  `powershell`) and `ubuntu-latest` (`pwsh`), triggered on pushes/PRs touching the
  plugin tree. Integration tests self-skip on Ubuntu (cross-platform daemon path
  is CI-verified later); the unit surface runs everywhere.
- Two real portability bugs surfaced by the dual-host requirement and fixed:
  - `ProcessStartInfo.ArgumentList` does not exist on .NET Framework (Windows
    PowerShell 5.1). Added `Add-ProcessArguments` (uses `ArgumentList` on pwsh --
    the proven path, unchanged -- and a hand-quoted `.Arguments` string on 5.1).
  - A Windows PowerShell 5.1 `StreamWriter` prepends a UTF-8 BOM to a child's
    stdin, which broke `ConvertFrom-Json` on the hook payload. Added BOM-tolerant
    `Get-StdinText`, now used by every stdin reader.

### Configurability and diagnostics polish

- Eight `userConfig` knobs (all with defaults), wired from `plugin.json` through
  the SessionStart/PostToolUse commands into the daemon and client:
  `severityThreshold`, `ruleInclude`, `ruleExclude`, `timeoutMs`, `debounceMs`,
  `keepLastN`, `idleTtlMin`, `perFileCap`. Each is documented in the README.
- Diagnostics output is now: stable-sorted (severity, then line, then column),
  deduped, filtered by severity threshold and rule include/exclude, then capped
  per file with an `... and N more (per-file cap)` line.
- Pester unit tests for the filtering knobs (threshold, include, exclude, cap,
  and rule-list parsing); green on both hosts. Manual end-to-end check confirms a
  non-default `severityThreshold`, a `ruleExclude`, and a `perFileCap` are all
  honored over the warm path.

### Deviation from the dispatch (rename capability, inverted)

The dispatch frontmatter and the build brief both said *"do not advertise rename
capability on initialize (PSES v4.6.0 NRE)."* This is **empirically backwards**
for PSES v4.6.0. Probe evidence (2026-06-05): initialize with `rename` **omitted**
=> PSES never answers initialize (`NO INIT RESPONSE`); initialize with a minimal
`rename` capability **declared** => clean handshake + diagnostics. The shipped
v1.0.0 README documents the same direction (the NRE fires when a client *omits*
rename). The daemon therefore declares a minimal rename capability, which is what
*avoids* the NRE. Reported in dispatch outbox 000001.

## [1.0.0] - 2026-06-01

### Added

- Initial release.
- PowerShell code intelligence via PowerShell Editor Services (PSES) as a Claude
  Code LSP server: diagnostics, hover, go-to-definition, and find-references for
  `.ps1`, `.psm1`, and `.psd1` files.
- `scripts/ensure-pses.ps1`: idempotent SessionStart bootstrap that downloads and
  expands the pinned PSES release (`v4.6.0`) into
  `${CLAUDE_PLUGIN_DATA}/PowerShellEditorServices`. Silent on stdout; logs to file.
- `scripts/pses-stdio.ps1`: silent stdio launcher that runs
  `Start-EditorServices.ps1 -Stdio` with `-NoLogo -NoProfile`, reserving stdout
  for the LSP stream.
- `ps_host` user config (`pwsh` default, `powershell` fallback).
- Ships disabled by default (`defaultEnabled: false`); opt-in enable.
