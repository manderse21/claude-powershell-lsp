# Developer notes -- the quirks that bite

Hard-won, non-obvious things about this codebase. If you are about to change the
runtime, skim this first: most of these are bugs that already happened once and are now
guarded, and the guard is easy to defeat by accident. Each note says where it is
enforced so you can confirm it is still true rather than trusting this prose.

## ASCII-only in every `.ps1`

Windows PowerShell 5.1 reads a UTF-8-without-BOM file through the Windows-1252 codepage,
so a single em dash, curly quote, or other non-ASCII byte silently corrupts the parse on
the 5.1 CI leg. **Keep every `.ps1`/`.psm1`/`.psd1` byte in ASCII (0x00-0x7F)** -- write
`--` not an em dash, straight quotes only. This is why source comments use `--`
everywhere. The corpus generator even writes its scratch files with `ASCIIEncoding` for
the same reason. When in doubt, grep for non-ASCII before committing:
`grep -rnP '[^\x00-\x7F]' scripts tests`.

## PowerShell 5.1 traps

The shared library (`scripts/lib/lsp-common.ps1`) must keep working under 5.1 as the PSES
child host, so:

- **No `$IsWindows` / `$IsLinux` / `$IsMacOS`** -- those automatic variables do not exist
  in 5.1. Gate platform with `Test-Path 'Variable:\IsWindows'` first (StrictMode-safe), or
  go through the shared `Test-OnWindows` helper.
- **The `ArgumentList`-vs-quoted-`.Arguments` split.** Process launches are built through
  the shared `Add-ProcessArguments` helper because 5.1 and 7 quote process arguments
  differently; do not hand-build a `.Arguments` string.
- **Empty-array -> `$null` collapse.** Returning `@()` from a function or binding it to a
  param can collapse to `$null`. The corpus helpers wrap returns in `@(... )` and filter
  `$null` for exactly this reason; mirror that when a function may return zero items.
- **BOM-tolerant stdin.** Hook stdin may arrive with or without a BOM; the framing code
  tolerates both. Do not assume a clean UTF-8 stream.
- **`Process.Kill($true)` does not exist on .NET Framework** (dispatch 000326, REL3-B): under 5.1 the call throws a MethodException, and a bare `catch` around it stops nothing. Stop a tree with `Kill($true)` where the runtime has it, `taskkill /T /F` on .NET Framework, and `Kill()` of the root last on every path (`Stop-DoctorProcessTree`; `Stop-ScanProcessTree` and the test harness's `Stop-SvProcessTree` also run taskkill when `Kill($true)` throws). Where the tree can be listed, judge the stop by what still runs, not by the stop's own error -- a process of the tree may end by itself while it goes: `Stop-DoctorProcessTree` lists the tree on Windows first (Win32_Process, keyed by pid and creation time, bounded at 30 s) and names every process of it still running 2 s after the stop, or reports the stop as not confirmed when a later listing fails; where nothing can be listed, it names the tree kill's exception (PowerShell 7) or judges taskkill by whether the root still runs (Windows PowerShell 5.1), and on Windows it reports the stop of the rest of the tree as not confirmed, keeping taskkill's error. `Stop-ScanProcessTree` returns nothing -- its caller reads whether the scan child exited -- and `Stop-SvProcessTree` reports nothing. Dispatch 000326's record holds the census of every `Kill($true)` under `scripts/`.
- **`Get-Content` without `-Encoding` reads a BOM-less file in the ANSI code page on 5.1** (dispatch 000326, REL3-E): read every file the plugin writes as UTF-8 with `-Encoding UTF8` (`[System.IO.File]::ReadAllText(path)` is UTF-8 on both hosts already); dispatch 000326's record holds the census of every read under `scripts/`.

## Never write to stdout on the daemon/LSP path

The hooks communicate with Claude Code over stdout (the `additionalContext` JSON). Any
stray `Write-Output` / `Write-Host` on the daemon or client path corrupts that channel.
All scripts run `-NoLogo -NoProfile`, and the daemon's own stdout/stderr are redirected to
files. Related and subtle: on **non-Windows**, a detached daemon launched with a bare
`Start-Process` inherited the hook's standard handles and stalled the session (dispatch
000026). The daemon's three standard streams are redirected to files on non-Windows on
purpose -- do not "simplify" that away.

## The daemon is pipe-first, and that is load-bearing

`pses-daemon.ps1` opens its request pipe **before** bringing PSES up (dispatch 000028).
This is what lets a first edit that races startup receive an honest `incomplete` /
`unavailable` banner instead of silence. **Never reintroduce blocking-before-pipe** (e.g.
"just initialize PSES first, then open the pipe") -- that recreates the no-pipe silent
miss the design exists to prevent. The client (`lsp-client.ps1`) carries a second backstop
for the residual no-pipe window (the ~150 ms launch sliver, or a daemon that stopped after
idle): it surfaces its own "analyzer not reachable" banner on a `$null` result. The
auto-relaunch on that `$null` seam (dispatch 000030) is spin-proof *because* a permanently
failed daemon parks **alive** as `unavailable` (never `$null`), so it is never relaunched
in a loop. Keep that distinction: `$null` = no daemon (relaunch); `unavailable` =
parked-permanent (do not).

## The daemon's answers mean what they say -- and there is a scripted server to prove it

Three invariants of `pses-daemon.ps1`, each from dispatch 000315 (ER3), each guarded through the REAL
daemon in `tests/PowerShellLsp.DaemonAnswers.Tests.ps1` -- and one rule that did not change:

- **A response is a result or an error.** `Invoke-LspMessage` records a JSON-RPC `error` beside the
  `result` under the same id (`$script:respError`). Any new request/response caller must check it
  before reading the result: a `null` result is "nothing here", an error is "the server could not
  answer", and the two must never read alike.
- **A cache hit serves the stored analysis.** `$script:analysisCache` holds what a SETTLED pass
  completed -- hash, records, status -- and the hit returns exactly that. Never answer a hit from the
  live publication slot (`$script:diag`), which any later publication overwrites. And never store a
  pass that began with an earlier open or change of its document unanswered (`$script:unanswered`):
  PSES publishes without a document version, so that pass may hold the earlier text's late answer.
  Anything that sends `didOpen`/`didChange` for a document a pass may read must count it there (the
  warm-up open, whose document no pass reads, is the one exception). The count assumes one publication per
  event, and PSES (upstream v4.6.0, `AnalysisService.cs`) breaks that both ways. It publishes an empty
  list for every open document on each configuration change, which a pass starting at zero can settle
  on and store (review R9 of dispatch 000315), so a settings push counts too (dispatch 000319,
  `Add-SettingsPushEvent`): whatever sends `workspace/didChangeConfiguration` must count one event for
  every document open at that moment -- measured, PSES answers every push, changed or not, with that
  list. R9 stays open through a path with no push, measured by dispatch 000319's review and identical
  at its base: when the settings file a push named is deleted mid-session, PSES's next open or change
  clears every open document the same way, inside that pass, which is stored -- settings-file
  revalidation, left to leg B2. And one cancellation token serves every file, so a request that
  supersedes another within the 750 ms analysis delay leaves it forever unanswered and that document
  uncached until a respawn (R10, accepted as a cost by owner ruling FU1-R2: re-analysis, never a
  wrong answer).
- **Settled still means "a publication exists".** Dispatch 000315 proposed the pump's own verdict (the
  last publication must have had `SettleMs` of quiet before `MaxWaitMs`) and did not land it: a change
  here can add NOT-checked answers that SLO target T3 counts, and of two counts taken at the base (15
  cold-start sessions per host each) the second was not zero on Windows PowerShell 5.1 (a large file's
  second cold-start pass reaching the cap with a fresh publication). Count again before changing it;
  the decision waits on ruling R12.
- **Every map keyed by a document is built by `New-UriKeyMap`** and keyed by `ConvertTo-UriKey`:
  case-folding wherever PSES folds its own document key (every platform but Linux:
  `Test-UriKeyFoldsCase`), ordinal on Linux. A key that disagrees with the server's stops correlating
  with its answers (review N1 of dispatch 000315). A census test fails on a `$script:` map built from a bare
  `@{}` that is indexed by a document key -- a variable assigned from `ConvertTo-UriKey`, or the call
  inline. It cannot follow a key handed in through a parameter, nor a map local to a function: keep
  document maps at script scope and index them in one of those two forms.

To test a server behaviour the real PSES cannot be made to show -- an error to `initialize`, an error
to one request, a publication at a chosen moment, a second one later -- stage the scripted stand-in
`tests/fixtures/lsp-double/Start-EditorServices.ps1` with `tests/LspDouble.Common.ps1`. It stands in
through the data-root bundle path the daemon already reads; never add a daemon parameter, environment
variable or branch for a test's sake.

The native-serve probe (`scripts/probe-native-serve.ps1`, doctor check 7) is held to the same rule, and the stand-in drives it too:

- **An initialize result is an object carrying a capabilities object** (dispatch 000326, REL3-A): the native-serve probe counts no other answer to initialize as received, so check 7 reads it UNKNOWN. Under StrictMode, `.Name` over an EMPTY property list throws -- read names with `@($o.PSObject.Properties | ForEach-Object { $_.Name })`.

## Lifecycle rules: one installer at a time, a bounded request, an acknowledged shutdown

From dispatch 000316 (ER4); each is guarded through real processes on both Windows hosts.

- **An installer holds `<data root>/<component>-install.lock` from before staging until after its
  marker.** The lock is the file opened with `FileShare.None` (`Enter-InstallLock`): a sharing check on
  Windows, `flock(LOCK_EX | LOCK_NB)` as .NET emulates it on Linux and macOS. It belongs to the open
  handle, so a killed holder loses it with its process. Never delete the lock file -- that is how two
  processes come to hold "the" lock on two different files. The marker fast path stays lock-free.
- **An install's log lines are written while holding the lock.** Two installers appending to one log
  at once is itself a failure (`Out-File -Append` opens with `FileShare.Read`, so the second writer
  throws; at the base this was one of the measured failures). Two kinds of write stay outside the
  lock by design: the PSScriptAnalyzer fast path's own lines -- its import check's, and "already
  vendored; no-op." (the fast path is lock-free) -- and the failure line of a waiter that reaches
  the 180 s bound. Either can meet the
  holder's write at the same instant and lose a line: `ensure-pssa`'s log writer swallows the error;
  the waiter writes stderr first and its log line under `try`; and `ensure-pses` guards its lock-path
  lines. Its pre-existing install lines are not guarded, so a collision at that one instant can fail
  the holder's run; the next session start repeats it.
- **Staging names are per process, and leftovers are removed only under the lock**
  (`Remove-InstallStagingLeftover`, anchored patterns). PSScriptAnalyzer stages under the data root
  (`pssa-stage-<token>`), not the shared temp directory, because a lock on one data root cannot tell its
  leftovers from another root's work there. Keep a PSES staging name no longer than 19 characters: the
  extraction directory's name bounds the deepest path an install writes (MAX_PATH on 5.1).
- **Every acquisition request is bounded at 60 s** on Windows PowerShell 5.1 and PowerShell 7.4+
  (dispatch 000320, owner ruling FU4-R1), so a hung request cannot hold the install lock indefinitely
  there; the installer then takes that request's existing failure path. The web cmdlet takes the bound as
  default parameter values (`Get-AcquisitionStallDefaults`): `TimeoutSec` for the wait for the response
  -- 60 s in total, so headers that trickle in over longer are cut (review F4) -- and
  `OperationTimeoutSeconds` for each read of the body, 60 s without a byte, on PowerShell 7.4 and later.
  Windows PowerShell 5.1's cmdlet has no per-read setting and a pipeline stop does not interrupt its
  read, so its reads take the bound from a WebRequest creator registered in the installer's process
  (`Enable-AcquisitionReadBound`); on PowerShell 7.0 to 7.3 a body read keeps no bound, and the installer
  logs that. Save-Package has no setting and no progress to read, so it runs inside
  `Invoke-WithinAcquisitionStallBound`, stopped once the process has received no byte for the bound. On
  5.1 that counter counts the process's file I/O too, appends included: never write or read a file inside
  the wrapped block, or the bound stops firing there. PowerShell 7.0's .NET has no byte counter, so there
  the fallback runs without this bound and the installer logs it. A new acquisition call must take one of these.
  Bounded requests still add up: three stalled PSScriptAnalyzer attempts and their retry sleeps took 186 s,
  past another installer's 180 s lock wait (review F2). Since dispatch 000322 an attempt that used its whole
  bound -- that ran for it and that a timeout ended (`Test-AcquisitionStallTimeout`) -- is not tried again, and
  the deadline below bounds the whole.
- **One installer run's whole acquisition has a deadline, 140 s from its first request** (dispatch 000322, owner rulings FU7-R1 and FU7-R2, FU7-R1 as amended by FU7-RC2; `Get-AcquisitionDeadlineMs`): both installers run theirs inside `Invoke-WithinAcquisitionDeadline`, which at the deadline stops the block where it stands (its own `catch` does not run) and, because a pipeline stop does not interrupt a body read on Windows PowerShell 5.1, aborts the request there; the installer then fails as it already does. Put every new source or request inside that block, with `$trying.Now` naming it for the failure's message, and the pin check, the extraction and the swap after it; the block has a scope of its own, so what is read after it goes into the object its last line hands back. `Invoke-WithinAcquisitionStallBound` hands its own pipeline to the deadline's watcher through `$deadlineState`, so keep that name. Keep the deadline, plus the longest hold measured after acquisition (12.55 s on 5.1, 9.09 s on PowerShell 7, with the installers' progress display off), plus 15 s, under the lock's 180 s, and keep `$ProgressPreference = 'SilentlyContinue'` in both installers: on 5.1 the display was most of a download's and an extraction's time. The CHANGELOG entry says what the deadline costs (a download that needs longer; a run whose only source is a local copy that needs longer, accepted by ruling FU7-RC3) and what it cannot stop (a body read on PowerShell 7.0; a copy from a share that is slow or hangs).
- **The daemon reads one request line within 5,000 ms and 1 MiB** (`Read-BoundedRequestLine`). A client
  that is refused is disconnected at once; measured on both Windows hosts, `Disconnect()` ends the
  abandoned overlapped read with zero bytes in about 15 ms and the same pipe instance then serves the
  next client intact. If that read is ever still pending after the disconnect, the loop rebuilds the
  pipe rather than reuse it.
- **SessionEnd counts only an acknowledgement as success.** Claude Code documents a 1.5-second budget
  for SessionEnd hooks (measured below); the two-second wait for an acknowledgement is longer than
  that budget, so an unanswered shutdown may be cut off before the hook logs it. Either way the
  session record stays, which is the point -- and where the hook runs long enough to reach it (under
  Claude Code it usually does not, below), the unreachable-pipe fallback keeps the record too unless
  it stopped a verified process -- and, since dispatch 000326, whenever the kill of a verified daemon
  failed -- and logs why (dispatch 000318).
- **The SessionEnd budget, measured (dispatch 000318; Windows, headless; Claude Code 2.1.332, 2.1.263, 2.1.261):** counted from the start of the bash that runs it, a plugin's SessionEnd hook is killed at 1.9 to 2.4 s whether its manifest declares no `timeout`, 5 or 10 (with `--plugin-dir`; no `timeout` or 5 when installed), while a `timeout` declared in settings is honoured for that hook alone (5: killed at 5.3 to 5.5 s on all three clients; 10: at 10.3 s, on 2.1.332, one trial); the hook's first line runs 0.8 to 1.7 s after that start (pwsh itself takes 0.7 to 1.5 s), so the shipped `session-end.ps1`, run as the plugin's hook on 2.1.332, was cut in all 9 trials -- with a stand-in on the pipe it sent the shutdown in 3 of 6, and with nobody there it was cut inside the 1.5 s connect wait or before its first line in all 3, so its fallback never ran.
- **Testing a stdin-fed hook from Windows PowerShell 5.1:** give the child no window of its own (no
  `CreateNoWindow`) and set `[Console]::InputEncoding` to UTF-8 without a BOM around the launch.
  Otherwise the child's console starts at the OEM code page, the parent's byte order mark is not
  recognised, and the hook reads no session id.
- **The SessionStart reap handles each session record in its own try** (dispatch 000326, REL3-C): a record whose pid or psesPid cannot be read as a process id is logged (`reap: skipped session record <file>: ...`) and left in place, and the reap goes on; one try around the loop used to end the reap at the first such record.
- **SessionEnd keeps the record of a verified daemon whose kill failed** (dispatch 000326, owner ruling REL3-R1), even when it stopped the recorded PSES child. To reach that branch in a test, run the unchanged hook through a wrapper that defines a global function `Stop-Process` failing for one pid: PowerShell resolves a function before a cmdlet.

## PSES (v4.6.0) quirks

- **`PrepareRenameHandler` NullReferenceException.** PSES v4.6.0 dereferences a null
  `RenameCapability` when a client omits `rename` from its `textDocument` capabilities.
  The daemon declares a **minimal `rename` capability on purpose** to dodge this. If you
  trim the declared capabilities, you can resurrect the NRE.
- **PSES surfaces a narrower default ruleset than the PSScriptAnalyzer CLI.** On the fly
  it emits six rules (see the [corpus section](../README.md#diagnostic-correctness-corpus));
  the CLI default flags more. The plugin's config knobs can suppress or narrow what PSES
  reports; they cannot add a rule PSES does not run.
- **Native `.lsp.json` registration is inert** for plugin-provided servers through Claude
  Code 2.1.183 (re-probed; see the README). The hook is the product; native registration
  is a future bonus, which is why `pses-stdio.ps1` exists but no root `.lsp.json` ships.
- **PSScriptAnalyzer 1.25.0 refuses to load on PowerShell 7 below 7.4.6, and doctor check 1 says so** (dispatch 000326, owner ruling REL3-R2): `Test-DoctorPwsh` fails a PowerShell 7 below the floor README states, so a test that feeds it a version expecting a pass uses 7.4.6 or later.

## The dependency download fails closed -- and CI egress flakes

`ensure-pses.ps1` / `ensure-pssa.ps1` verify each download against a SHA-256 computed from
the real known-good artifact **before** use; a mismatch is refused (the session reads
`unavailable`, editing keeps working). Two things to know:

- **A hash mismatch never falls back and never retries** -- it fails closed. Only a
  *download failure* (offline/proxy) falls back, and only within the run's 140 s (PSScriptAnalyzer: direct
  `.nupkg` download first -- an attempt that its 60 s bound ended is not tried again -- then
  the same `.nupkg` over PackageManagement) -- and **both** feed the one
  `Test-PinnedFileHash` gate, so the fallback fails closed exactly as the primary does.
- **The PowerShell Gallery / CDN throws transient 403s on hosted CI** (dispatch 000047).
  The fix already in place is an explicit User-Agent, a bounded 3-try retry on the
  download only, and a fallback that names the Gallery feed explicitly rather than depending
  on a registered `PSRepository`. If you see a
  one-off 403 on a CI leg, it is almost certainly this egress flake, not a 5.1 or
  User-Agent bug -- re-run before assuming a real regression.

## The corpus snapshots are tool-DERIVED, never hand-authored

Every `tests/corpus/expected/*.json` is produced by running the **real tool** over the
sample (`tests/corpus/Update-CorpusSnapshots.ps1`) and recording what it actually emitted,
through the plugin's own dogfood capture channel. The corpus test re-derives the same way
and asserts a match. **A hand-edited snapshot cannot make the test pass** -- it would
simply disagree with the live tool. To add or change a case: write the `.ps1` sample, run
the generator, review the diff, commit. A clean (known-good) sample must derive to `[]`; a
known-bad sample must surface its expected rule (the first dot-segment of its filename). If
a "clean" sample you believe is idiomatic surfaces a finding, that is either an authoring
mistake (fix the sample) or a real false positive (surface it -- do not suppress it to keep
the published 0% rate).

## Pester gotchas

- **`Should -Be` is case-insensitive.** For a case-sensitive assertion (URI drive-letter
  casing, exact tokens) use `Should -BeExactly`, or an adversarial control will pass when
  it should fail. The integration and corpus suites use `-BeExactly` deliberately.
- **Angle brackets in a test title are a `-ForEach` template.** A literal `<plugin-root>`
  in an `It` / `Describe` name is parsed as `$($plugin-root)` and throws at run time. Keep
  `<...>` out of non-`-ForEach` test titles.
- **Discovery-time `$script:` variables do not survive into the run phase** for a
  data-driven `-ForEach` block; re-enumerate inside the `It` if you need the data at run
  time (the corpus test does this).

## Timing-sensitive tests: arrange the order, do not bet on it

A test whose verdict depends on one process acting before another must arrange that order: hold the
first until the second has acted, let the message that comes first release the one that must come
later, or record a fact before anyone can react to it. A delay is a bet on the host's load, and now
and then it loses. A longer timeout is the same bet at better odds, and it also hides a slower
product, so it is not a fix here (owner rulings FU6-R1 and FU6-R2). Dispatch 000321 took the known
flaky tests one by one -- each line names the test, what it raced and what was done:

- **ER3 respawn, "the scenario landed" (`tests/PowerShellLsp.DaemonAnswers.Tests.ps1`):** the stand-in server recorded its answer to `initialize` after writing it, and the daemon stops a server that refused `initialize` as soon as it has read that answer, so a stop between the two lost the record ("Expected 1, but got 0.", now and then in container-pwsh). The stand-in now records a message, then writes it, and the test's refusing server stands still for 5 s after its answer (`pauseAfterSendMs`), so on every host the stop lands where the gap was.
- **Cache-stale (`tests/PowerShellLsp.DaemonAnswers.Tests.ps1`):** the stand-in's late answers came on a clock that left the third request 0.1 to 0.5 s to spare on an unloaded host, and a later one began with nothing unanswered and was cached. Each late answer is now released by the document's next change (`holdUntilChange`), and the test waits for the quiet point in the daemon's own log instead of sleeping 4 s.
- **`INJECTION 2` (`tests/PowerShellLsp.HookInstrumentation.Tests.ps1`):** a 1,500 ms cap also had to cover a cold `pwsh` start, so a start slower than that read as `killed-at-cap`. The same capped wait now begins once the child has exited (`-AfterExit`).
- **The orchestrated installer pair, `pses` and `pssa` (`tests/PowerShellLsp.InstallLock.Tests.ps1`):** the second installer's start-up raced what was left of the first one's work (a PSES install takes about two seconds), and one that arrived late found the install finished and never waited for the lock. A driver around the unchanged installers now holds the first one's extraction until the second is waiting, and the test checks that it did. Run with the installers from before the lock (`654f824`), the two collide, and the test's outcome fails, not only its log count. Today's installers stage under names of their own, so with a broken lock the outcome can stay clean; then it is the checks that the second one waited that fail.
- **Benchmark warm path (`tests/PowerShellLsp.Benchmark.Tests.ps1`), left as it was then:** once its SessionStart hook had returned, it polled 80 times, 100 ms apart, for its warm daemon to be ready; a daemon that took longer left nothing to measure and three tests failed, though the same start could be inside the 20 s the file allows a cold-start median (measured: with PSES delayed 9 s the cold-start median was 17 s and those three failed, on both hosts). Every fix gives that daemon more time, which was the owner's to rule on: ruling FU6-R2 took option (b), landed by dispatch 000327 (below).
- **The honor tests of dispatch 000018 (`tests/PowerShellLsp.Integration.Tests.ps1`), left as they were:** their daemon gives PSES 30 s to answer `initialize` and then serves `unavailable` for the session, so a host that enters Modern Standby across that start fails them (ruling FU4-RC4). Keep the host awake.
- **Same kind, not on that dispatch's list and not changed then:** "three cold installers" (`tests/PowerShellLsp.InstallLock.Tests.ps1`) expects two of its three to wait for the lock, so one that started only after the first had finished would fail it; and the broken-pipe guard (`tests/PowerShellLsp.ServeShim.Tests.ps1`) reads its stub's pid file once, as soon as the file exists, and twice on ubuntu-pwsh it got 0. Both made deterministic by dispatch 000327 (below).

Dispatch 000327 (leg REL4, tests only) took the rest, all but the honor tests -- one line per item:

- **Benchmark warm path, option (b) (ruling FU6-R2):** the last cold-start iteration keeps the daemon it has just timed to `ready` (`Measure-BenchColdStartMs -KeepDaemon`), and the warm path runs on it with no wait of its own; the only wait for a daemon is the cold start's own (up to 60 s an iteration), and the 20 s bound on the cold-start median is unchanged.
- **Broken-pipe guard:** the stub writes its pid file whole -- to `stub.pid.part`, then renamed -- and the test holds until the file holds a non-zero pid, the fact its first assertion checks. `Set-Content` creates a file before it writes it; a read in between got 0.
- **Three cold installers:** the three run, started together, under the orchestrated pair's driver (`New-Er4PairDriver`, roles `c1` to `c3`): the one that takes the lock is held in its extraction until the other two have recorded that they found the lock held, and the test asserts that overlap -- one extracted, two waited. Open, for the owner (product code, which this leg does not change): on a loaded Windows PowerShell 5.1 host one PSES installer of the three once exited 1 with a sharing violation inside its own install steps (`scripts/ensure-pses.ps1`, the catch of its install `try`); a failed installer's log and the driver's files are now printed before the test asserts.
- **Three cold installers off Windows (amendment REL4-RC1):** the driver counted every question about the lock file as an attempt to take it, and on Linux and macOS the installer that creates the lock file asks about it once more -- `Set-OwnerOnlyMode` tests the path before its `chmod` -- so the lock's holder was recorded as waiting and the test failed on every non-Windows host (`Expected 2 ... but got 3`). The driver now counts only `Enter-InstallLock`'s own questions and logs which function asked each one (`<role>-asked`); the `lock-driver` Describe pins both arms on every host, through a stand-in installer that runs the library's `Enter-InstallLock` on its Linux and macOS path.
- **Four of the suite's spawners on Windows PowerShell 5.1 (the four the charter names):** `Invoke-HiHook`, `Invoke-PluginHook`, `Invoke-CaptureU` and `Invoke-CaptureC` stop a child they gave up on at their cap with `Stop-PslsChildTree` (`tests/Integration.Common.ps1`: Stop-SvProcessTree's fallback, then a wait) and throw if it still runs; `Invoke-HiHook`'s Describe asserts after each case that no child it started survives. The bare `try { $p.Kill($true) } catch { }` left three `never-exits.ps1` children per run of the HookInstrumentation file on 5.1. Still giving up with that bare tree kill, for a follow-up: `Invoke-HookEnvU`, `Invoke-DfHook` and `Invoke-PolicyHook` (`tests/PowerShellLsp.Integration.Tests.ps1`), `Invoke-BenchHook` (`tests/bench/Benchmark.Common.ps1`), `Invoke-CorpusHook` (`tests/corpus/Corpus.Common.ps1`) and `Invoke-ServeShimDriver` (`tests/ServeShim.Common.ps1`), and the pses-stdio test of dispatch 000025 (`tests/PowerShellLsp.Integration.Tests.ps1`), which starts its child itself; `Invoke-ThEdit` stops only its root, with `Kill()`.
- **Option W's race control, held (FU7's Describe):** a second control holds the deadline's stop -- through the deadline state's lock, a stand-in for the wrapper's `Get-Variable` and a handler on the wrapper's pipeline -- until the wrapper starts its pipeline, after its last command and before PowerShell registers it, and the test's own cmdlet reports the stop carried out; with W's handover removed (its read kept, dispatch 000322's red-noW) every run loses the stop, with W none does. The stand-in rides on W's own read, so a rewrite of that read away from `Get-Variable` fails the control loudly, on its record of the arrangement. FU7's 24-run race is kept as it was.
- **The settings-push guard's no-push arm (review F10 of dispatch 000319):** session C of the FU1 CONTROL Describe has no settings file; a document a query opened before the first diagnostics request is stored, its identical request a hit. It passes at the base (the daemon was right) and fails on a guard that counts the push whenever one is due.
- **`Complete-Fu4Child` on Linux and macOS (ruling FU4-RC5):** no longer fails -- it measures from the start time `Start-Fu4Child` records (dispatch 000320's second correction round), and at this dispatch's base the FU4 stall-bound Describe passed in the ubuntu-pwsh, macos-pwsh and container-pwsh jobs; nothing changed.

## Temporary RED exclusions are bounded, not blanket

Some tests are committed **failing on purpose**: they measure a defect that a later leg fixes
(dispatch 000302 measured the scan-verdict and scan read-only findings this way). Each such `It`
carries an owner tag (`ScanRed-A2`, `ScanRed-A3`) and `tests/run-tests.ps1` excludes those tags
by default, so CI stays green while the failures stay recorded. Three things keep that honest:

- **One list.** `tests/fixtures/scan-verdict/expected-red.psd1` names every excluded test, its
  owner, and the exact assertion message it is expected to fail with.
- **The oracle.** `tests/assert-expected-red.ps1` runs the listed files in full in a fresh
  process and passes only if each listed test fails with its declared assertion and every other
  test in those files passes. A setup crash, zero discovery, an unexpected pass, an unrelated
  failure, or an extra tagged test is a rejection. Run it under **both** hosts.
- **The guard.** `PowerShellLsp.ScanVerdict.Tests.ps1` fails if a RED tag -- one the list declares,
  or any `ScanRed-*` tag -- sits on a `Describe` or `Context` (that would hide every test inside it),
  on a test the list does not name, or as a computed value -- or if the runner's default and the
  list disagree.

When a fix lands, its tests turn green and the oracle rejects them as unexpected passes. That is the
signal: remove the tag from the `It`, remove the entry from the list, and drop the tag from the
runner default once it has no entries left. Never widen a declared message to fit a different
failure. Dispatch 000304 (A2) did exactly that for all 39 `ScanRed-A2` tests and retired the tag;
dispatch 000314 (ER2) did it for the 15 `ScanRed-A3` tests. **No test is excluded today**: the list
declares no file, tag or entry, the runner's default exclusion is empty, and the oracle accepts that
empty list explicitly ("nothing is expected RED") instead of rejecting it as zero discovery. A later
leg that measures a defect RED adds a new owner tag the same way, and the guard holds it to the list.

## A scanned file is analyzed only on a COMPLETE receipt

`scripts/lsp-scan.ps1` does not infer "analyzed" from silence -- a clean pass is silent by design, so
silence cannot tell a clean file from a child that never analyzed it (dispatch 000302 measured seven
ways that went wrong). In scan mode the client writes a typed completion receipt
(`scripts/lib/lsp-scan-receipt.ps1`), and `Invoke-ScanFileDiagnostics` reports a file analyzed only
when `Test-ScanReceipt` finds it complete: right request id, right file, the daemon-consumed SHA-256
equal to the bytes on disk before and after, a settled PSScriptAnalyzer pass, and the finding digest
equal to the records read back. Things that bite when you change this path:

- **Scan mode rides the hook PAYLOAD, never the environment** (`powershell_lsp_scan`). An ambient
  variable must never be able to turn an interactive edit into a scan; the client loads the receipt
  library only for a scan-mode payload, so the edit path does not even parse it.
- **The receipt is written in the client's `finally`**, so every exit -- including the fail-safe ones
  -- leaves exactly one receipt. Add a new early exit? Record its reason with `Add-ScanOutcomeReason`
  first, or the scan will read it as a generic `analysis-not-run`.
- **Do not wrap a receipt field read in `@(...)`.** `Get-ScanReceiptField` returns an array as ONE
  object (the comma operator, so a one-element array is not unrolled); `@(Get-ScanReceiptField ...)`
  nests it and a multi-reason list stringifies into one element. Assign first, then wrap.
- **A new reason code is a schema change**: add it to the reason table AND to
  `docs/scan-receipt.schema.json`; `tests/PowerShellLsp.ScanReceipt.Tests.ps1` fails until both agree.
- **Every scan child goes through `Invoke-ScanChildProcess`**, which drains both streams before it
  waits, kills the tree on both Windows hosts (`Kill($true)` does not exist on 5.1; it falls back to
  `taskkill /T`) and contains `formatOnEdit` off under every spelling. The HookInstrumentation guard
  holds it to that by name.
- **A scan child's stdin payload is pure ASCII.** The child decodes stdin with the code page of the
  console it is attached to, and inheriting the scanner's console does not make that UTF-8: a stock
  Windows console sits at the OEM code page (437 on en-US). So `Invoke-ScanChildProcess` writes every
  payload through `ConvertTo-ScanAsciiJson`, which turns each non-ASCII character into a JSON `\uXXXX`
  escape; without it a non-ASCII file path or data root (the default data root is under the user
  profile) arrives mangled and every file reads receipt-missing (dispatch 000304, review A2-F01).
- **Do not set `CreateNoWindow` on a scan child either** -- for the BOM, not the code page. A Windows
  PowerShell 5.1 parent on a UTF-8 console writes a UTF-8 BOM ahead of the payload; a child sharing that
  console strips it (`Get-StdinText`), but a child on a new console (OEM again) reads three characters
  nothing strips, and nothing parses. `tests/PowerShellLsp.ScanReceipt.Tests.ps1` pins a console of its
  own to code page 437 and round-trips a non-ASCII path and data root under it on whichever host runs
  it, beside a raw-UTF-8 control that must arrive mangled -- so the test cannot pass on a UTF-8 console
  alone, which is how the guard it replaced did.

## Policy has one resolver, and evidence is not a verdict

`scripts/lib/lsp-policy.ps1` (dispatch 000305) is the only place an org policy's EFFECTIVE form and
identity are computed; the hook, the daemon and the scan all read the file through `Import-OrgPolicy`
and never parse it a second way. Things that bite when you change this path:

- **`Get-Prop` cannot read a dictionary.** It sees PSObject properties only, and `Import-OrgPolicy`
  returns a `[hashtable]`; a key read through `Get-Prop` comes back `$null` and a policy silently
  reads as empty. Use `Get-PolicyField` (both shapes) in policy code.
- **`Get-PolicyStringList` returns its array through the comma operator.** Assign it, then count it:
  `@(Get-PolicyStringList ...)` nests the array and every count reads 1.
- **A receipt carries evidence; only a managed scan certifies.** `policy.state` is `unbound` or
  `observed`, never `verified`; `Test-ScanPolicyCertification` decides, from evidence, and every code it
  can return must be in `Get-PolicyReasonTable` (a test reads the function body and holds them together).
- **The merged settings file is content-addressed** (`orgpolicy-settings/merged-settings-<sha16>.psd1`)
  because PSES hands PSScriptAnalyzer the settings PATH on every pass: a shared fixed name let one
  daemon rewrite what another enforced. Never write it in place; `Write-MergedPssaSettingsFile` returns a
  path only after re-hashing the bytes on disk. Keep its catch around the rename: two daemons writing the
  same new text race to it, and the loser must accept the winner's file (same name, same digest) rather
  than report `merge-write-failed` -- which a managed scan refuses and an unmanaged session runs without.
- **The merged settings file opens with a UTF-8 BOM exactly when its text holds a character outside
  ASCII** (dispatch 000308, B1d; owner ruling RR-02). Windows PowerShell 5.1's parser -- which both
  PSScriptAnalyzer and `Read-PssaSettingsFile` use -- reads a file with no BOM in the system code page
  (Windows-1252 here), PowerShell 7's in UTF-8, so a Kelvin-sign rule-list entry or an accented
  `CustomRulePath` written without the mark reached a 5.1 analysis as other characters (measured through
  the real daemon). `ConvertTo-MergedPssaSettingsBytes` makes the bytes and the file is named by their
  SHA-256, so an all-ASCII text keeps the bytes and the name it always had (every pinned merged text is
  ASCII) and a non-ASCII text gets a name an earlier daemon's BOM-less file never had. Never add the mark
  unconditionally -- it renames every merged file -- and never test "outside ASCII" with `-match`, whose
  IgnoreCase lets U+212A through as `k`; compare each character's code. A repository's OWN settings file is
  read as each host reads it: saved without a BOM, 5.1 reads it in the system ANSI code page (Windows-1252 on a
  US or Western-European system), merged or not.
- **No file, no proof.** A managed verdict over zero files is `analysis-empty`, never certified: O03
  certifies only on evidence the policy was applied, and an empty target produces none.
- **A rule code is a rule name, and the identity folds ASCII `A`-`Z` only.** `Test-OrgPolicyRuleCode`
  (ASCII letters, digits, `_ - . \`) keeps the canonical text injective -- no TAB or LF inside a code --
  and the same on every host. Never fold with `ToLowerInvariant` (it folds U+212A KELVIN SIGN to `k` on
  PowerShell 7 only), and never test the set with `-match`: it ignores case, and `[A-Z]` then admits
  U+212A on both hosts. Use `[regex]::IsMatch` with no options, and `\z`, not `$`.
- **A daemon's record starts `pending`** and stays so until its first analyzed PowerShell file; it
  carries no resolution, so every reader treats it as not yet applied -- the managed verdict as
  `policy-evidence-missing`, doctor as `not-observed` (`pending`) -- never as a disagreement. Build it
  only with `New-PolicyStartupEvidence`: `Reset-PsesState` returns to it on every PSES re-spawn (and
  clears `settingsPathInUse`), because a re-spawned child was never sent the dead child's settings
  (dispatch 000306, B1-K05). Every exit of `Initialize-PssaSettings` must record what it did -- a
  settings resolution that throws records the TERMINAL `settings-unresolved`, which doctor reads as
  `not-observed` (`settings-unresolved`) and the managed verdict as `policy-evidence-missing`; an early
  `return` that records nothing leaves `pending` standing for the daemon's whole life (B1-OOB-I01).
- **PSScriptAnalyzer rejects an unknown settings key, and then nothing is analyzed.** Its valid keys are
  `CustomRulePath`, `ExcludeRules`, `IncludeRules`, `IncludeDefaultRules`, `RecurseCustomRulePath`,
  `Rules` and `Severity`; a settings file with any other key (`RuleArguments`, `Severities`) makes every
  analysis fail inside PSES, which still publishes an empty, settled result -- zero findings that look
  clean (measured 2026-10-13 against the vendored PSSA). Do not build a test fixture on such a key.
  The same is true of a value of the wrong shape and, under PSES, of a RELATIVE `CustomRulePath` (PSES
  runs from the daemon's log directory) -- drive-relative `C:rules` and root-relative `\rules` included:
  .NET calls those "rooted", but they still depend on a current directory PSES does not share. A
  `CustomRulePath` entry is checked with `Test-PssaSettingsRulePathAnchored` and then with PowerShell's
  own resolver (`GetResolvedPSPathFromPSPath`, the call PSScriptAnalyzer makes): it refuses the settings
  exactly when that call throws, so `~`, `FileSystem::` and wildcards behave as they do under PSES
  (measured). Since dispatch 000306 the daemon reads every settings file it
  would hand PSES through `Read-PssaSettingsFile` and hands none it rejects; the merge carries only the
  entries it accepts. The rules that reader encodes were MEASURED on both hosts (identical, with and
  without PSES's own `-Severity` argument) and `tests/PowerShellLsp.PolicySettings.Tests.ps1` re-measures
  parity against the vendored analyzer on every leg -- change a rule there, not here from memory. Two
  things it deliberately mirrors: PSScriptAnalyzer reads the FIRST table in the file (a statement before
  it is fine), and it does not refuse a parse error by itself. PSScriptAnalyzer evaluates a value the
  way `Ast.SafeGetValue` does (measured, both hosts): parentheses around a pure expression, a sign,
  `-not`/`!`/`-bnot` and a sub-expression holding data are all accepted. The reader accepts the first
  two (B1b-R02 -- `ExcludeRules = ('A', 'B')` is ordinary PowerShell, and refusing it cost a repository
  its settings file in every unmanaged session) and still refuses the other two, the safe direction,
  kept visible by a test. Without `IncludeDefaultRules = $true`, PSScriptAnalyzer refuses settings
  whose custom paths reach no rule source (B1b-K01, measured): a `CustomRulePath` DIRECTORY loads a
  module only when it is a module directory (`X\X.psm1`, `X\X.psd1`, or either in a version folder)
  and otherwise loads its `*.dll` files -- a module file under another name in it yields nothing, and
  `RecurseCustomRulePath` walks the directories below for the same; a file loads only as `.psm1`,
  `.psd1` or `.dll` (a `.ps1` warns "Cannot find rule extension"). The reader mirrors that
  (`Test-PssaSettingsRulePathYieldsRule`). One thing it cannot see without loading it: a rule source
  PSScriptAnalyzer cannot load or run, or that holds no rule -- a module whose manifest names a nested
  root module, a rule that throws, a module with no rule function (owner ruling K01b; left to A3's
  runtime signal; the no-rule case is a measured boundary, kept visible by a test).
- **A required rule is switched on in the merged file, under its canonical name.** Of PSScriptAnalyzer
  1.25.0's 75 built-in rules, 21 are configurable (derive from `ConfigurableRule`); their `Enable` flag
  in `Rules` switches them off however `IncludeRules` names them, and 17 of the 21 are off by default --
  `IncludeRules` alone does not run them. `Enable` on any other rule is ignored. PSScriptAnalyzer
  matches a `Rules` KEY to a rule name case-sensitively (`psusesingularnouns = @{...}` configures nothing)
  but a setting name in any case (`enable` works) -- all measured on both hosts. So
  `Set-PssaRequiredRulesEnabled` writes `Enable = $true` under the canonical key for every required
  configurable rule (B1b-R01). `Get-PssaBuiltinRuleNames` and `Get-PssaConfigurableRuleNames` are pinned
  from the vendored analyzer and re-measured by a test on every leg; re-measure them on a PSScriptAnalyzer
  bump. A settings file with a `CustomRulePath` and without `IncludeDefaultRules = $true` loads ONLY the
  custom rules -- no built-in rule runs, whatever `IncludeRules` says -- so a merge carrying one sets
  `IncludeDefaultRules = $true` when a required rule is built-in (B1b-K02).
- **Read a settings file's rule lists the way PSScriptAnalyzer reads them** (dispatch 000307, B1c). An
  `IncludeRules` or `ExcludeRules` entry matches the WHOLE rule name, ignoring case the way .NET regular
  expressions fold it (U+212A KELVIN SIGN matches `k`), with `*` the one wildcard: `?`, `[s]`, `.`,
  regex syntax and surrounding blanks are literal. A custom rule is matched by its BARE name
  (`Measure-Name`), never by the `Module\Measure-Name` its findings carry. `IncludeRules = @()` is no
  `IncludeRules`; `@('')` selects nothing. An unknown name selects nothing and PSScriptAnalyzer says
  nothing about it. A rule source it cannot load, or whose rule throws, stops every custom rule source
  listed AFTER it (built-in rules still run). All measured on both hosts and re-judged on every leg by the
  parity Context in `tests/PowerShellLsp.PolicyRoutes.Tests.ps1`: `Test-PssaRuleNameMatch` and
  `Get-PssaRuleMatchName` are the one mirror -- never compare rule entries with `-eq`, `-like` or a
  HashSet. So the merge takes out an entry that names a required rule and narrows a pattern that does to
  the built-in rules it matches minus the required ones (exact only with no `CustomRulePath`: beside one a
  pattern may match custom rules no static read lists, and it is kept), and
  `Get-RequiredRulesNotRunnable` names, in the daemon's `requiredRules.cannotRun`, every required rule the
  merged file cannot run -- which a managed scan refuses (`policy-required-rule-cannot-run`, correction
  round 1). Match and write every entry exactly as the repository gave it, never trimmed: a trimmed padded
  entry names a rule the repository's did not (owner ruling RV-04).
- **One settings file governs a scan: the one nearest its FIRST analyzed file** (dispatch 000307,
  correction round 1, owner rulings Q07 and RV-01). The daemon resolves settings once per PSES session, from
  the first file in `Get-ScanTargets`' sorted order, walking up to the scan root, so a nested
  `PSScriptAnalyzerSettings.psd1` (under `lib\`, which sorts first) can govern every file. A managed scan
  refuses a tree holding one below its root (`policy-settings-nested`); `Get-ScanNestedSettingsFiles` finds
  them as `Resolve-PssaSettingsPath` looks -- `Test-Path` in each directory between an analyzed file and the
  root -- because the target list itself omits a hidden file the lookup still resolves (measured).
- **A scan's settings walk ends at the repository root, not the scan root** (dispatch 000324, REL1-R1): `lsp-scan.ps1` hands each hook `Get-ScanRepositoryRoot` (nearest `.git` directory or file at or above the scan root) as its cwd, the one bound `Initialize-PssaSettings` walks to; with none, the scan root, as before.
- **No repository root: a settings file above the scan root is named, and refused when managed** (dispatch 000324, REL1-R2): `Get-ScanSettingsAboveRoot` returns one only when a scanned file has no settings file between it and the scan root, so a nearer file still certifies (`policy-settings-above-root`).
- **`Invoke-ScriptAnalyzer -Path` reads `[ ] * ?` as wildcards and has no `-LiteralPath`** (dispatch 000324, REL1-R3; measured on both hosts): `thing[1].ps1` analyzed `thing1.ps1` or nothing; pass `ConvertTo-ScanLiteralPathPattern $path`, never the bare path -- `[WildcardPattern]::Escape` leaves a backtick unescaped on 5.1.
- **The daemon's document URI must be spelled as PSES publishes it** (dispatch 000324): `[System.Uri].AbsoluteUri` left `! $ & ' ( ) + , ; = @` (and `[ ]` on .NET Core) unencoded while PSES encodes them, so those files never settled; `ConvertTo-FileUri` now encodes every byte but A-Z a-z 0-9 `- . _ ~` for a drive-letter path (a UNC path is unchanged, not measured).
- **Decide a scan child's option spellings with `Test-ScanOptionSpelling`, never the host's own `-eq`** (dispatch 000325, REL2-R1): the two runtimes read different characters as nothing (U+200B on PowerShell 7, U+A7F2 on 5.1), and a child may run on the other one; `Set-ScanChildFormatterOff` and `Set-ScanChildPolicy` now use it, as `Set-ScanChildDeclaredOptions` did.
- **A Windows PowerShell 5.1 child of PowerShell 7 inherits PowerShell 7's module directories unless the call operator starts it** (dispatch 000325, REL2-R2; measured): `ProcessStartInfo` and `Start-Process -WindowStyle Hidden` pass them on and 5.1 cannot load its core modules; hand such a child `Get-WindowsPowerShellModulePath` (`Set-WindowsPowerShellChildModulePath` for a start info; `Start-PsesDaemonDetached` swaps the value around its ShellExecute start).
- **lsp-query.ps1 uses a rooted `-File` as given** (dispatch 000325): `Join-Path (Get-Location) 'C:\x'` gives `<cwd>\C:\x`, which PowerShell 7's `GetFullPath` accepts as a path that does not exist (5.1 throws and fell back).
- **A respawn that times out must leave the state 'respawning'** (dispatch 000325): `Start-PsesProcess` sets 'initializing', and the loop's first-start path (`Complete-PsesInit`) then pumped a released server under StrictMode and the daemon exited; `Start-Pses` now puts the state back, so `Restart-Pses` spends the budget.
- **A cache hit already carries its pass's status** (dispatch 000325, measured not reproduced): a parser-only daemon's hit says `degraded` and the edit path renders it; an unsettled pass is never stored, so never served as a hit.
- **A scan root is compared by its final path** (dispatch 000325, REL2-R4): `Get-ScanRootAlias` reads it with `GetFinalPathNameByHandleW` (Windows, `Add-Type` once per scan) or a realpath walk (POSIX) and refuses a root whose final walk finds a repository root or settings file the given walk does not (`policy-scan-root-aliased`); since dispatch 000326 (owner ruling REL3-R4, REL2's review finding R1) the reverse disagreement is refused too, with the same code -- `Found` names what only the final walk finds, `GivenOnly` what only the walk as given finds, and the warning names both.
- **PSScriptAnalyzer resolves a settings PATH as a wildcard** (dispatch 000325, REL2-R5; measured on both hosts): `p[1]\PSScriptAnalyzerSettings.psd1` beside `p1\` reads `p1`'s; the daemon hands PSES and `Invoke-Formatter` `Get-LiteralPssaSettingsPath`'s copy under `orgpolicy-settings/` instead (`policy-settings-path-wildcard` when no copy can be made, and then the formatter is not run at all); the records name the copy, the format answer the resolved file.
- **A merged settings file writes every number with its type.** PSScriptAnalyzer evaluates a cast only
  to a .NET primitive, so `[decimal]'1.5'` and `[string]'x'` are REFUSED (measured, both hosts):
  `ConvertTo-Psd1Literal` writes a decimal as a `d` literal (`1.5d`), an `[int]` bare, and every other
  primitive number behind a cast of its invariant-culture text (`[uint32]'120'`), doubles and singles with
  17 and 9 significant digits -- .NET Framework's `R` format does not always round-trip. A shape it does
  not know still renders `$null`, which the merged file's own validation then rejects (B1b-I01).
- **A merged settings file is removed only when no LIVE daemon names it.** `Remove-StaleMergedPssaSettings`
  (dispatch 000306, B1-K07) runs after every merge and reads the session records on the same data root:
  a file a live daemon's record names (by FILE NAME -- one data root can be spelled two ways) is kept
  however old, anything younger than the grace window is kept (a reused file has its write time
  refreshed), an unreadable record stops the sweep, and nothing outside `orgpolicy-settings/` but the one
  legacy `orgpolicy-merged-settings.psd1` is ever touched. Deleting another daemon's file would not fail
  loudly: PSES would analyze nothing on every later pass.

## The public contract has teeth

The `userConfig` knob **names** and the status **token set** are drift-guarded in CI
against `plugin.json` and the banner functions. Add a knob to the manifest or rename a
token, and CI goes red until [CONTRACT.md](../CONTRACT.md) **and** the README are updated to
match (they are guarded by separate tests so the red leg names which doc drifted). Read
CONTRACT.md before touching either source.
