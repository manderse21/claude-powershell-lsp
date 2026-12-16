# powershell-lsp evidence bundle -- v1.36.0

Raw measurement evidence for the v1.36.0 release freeze (REL6), run on 2026-12-16, committed by dispatch
000330 (REL6E). Every figure below is read from a file in this bundle unless its statement names dispatch
000330 or the repository at C (the measured commit; see Provenance), and each statement names its source: a
file here; the repository at C (C's commit message, or a file outside this bundle); or, for what dispatch
000330 did itself or an owner ruling that neither a file here nor the repository at C records, that
dispatch.
**Standing at v1.36.0: 5 of the 6 adopted SLOs are met; T3 is MISSED.**

## Provenance

- Release: powershell-lsp **v1.36.0**. Measured commit **C = `51724d7e652f0c525bd7c898fb97b7d837b21d8c`**
  (`results/rel6-summary.json`, `c`), the merge commit of plugin PR #290 (its commit message). Each run's
  preflight confirmed that plugin `origin/main` was still C before it measured ("plugin origin/main is
  still C (51724d7)" in `results/rel6-run-part1.log`, `results/rel6-run-part2.log` and
  `results/t3-sample1-1038/rel6-run-1038.log`).
- Every block JSON and every equality proof stamps `commit` = C, as does `results/slo-regression.json`.
- **C is not the commit that will carry the tag.** This bundle reaches `main` in a later merge commit, C'
  (dispatch 000330). The figures here were measured at C. The proof that C' runs the same plugin as C -- that
  the runtime files at C' are byte-identical to C's, as `evidence/v1.32.0/results/cprime-verify.json` records
  for v1.32.0 -- is run after this bundle merges (verify-cprime; dispatch 000330) and is not part of it.
- Owner rulings the freeze ran under (`results/rel6-summary.json`, `rulings`): "T3: measure at freeze,
  disclose (Mike Andersen, 2026-12-07)"; and "Freeze main at C; T3 judged on the PowerShell 7 host, Windows
  PowerShell 5.1 disclosed; evidence written by hub dispatch REL6E (Mike Andersen, 2026-12-16)".

## Measurement environment

From `results/rel6-summary.json` (`host`) and the runners' preflight lines in the three run logs:

| Parameter | Value |
|---|---|
| OS | Microsoft Windows 11 Pro 10.0.26300 |
| CPU | AMD Ryzen AI 7 PRO 350 w/ Radeon 860M |
| RAM | 31.1 GiB |
| Last boot | 2026-12-16 10:02:37 -05:00; 1.1 h of uptime when the 11:06 run started |
| PowerShell 7 (the measured host) | 7.6.11 |
| Windows PowerShell (the T3 disclosure arm, and the 5.1 arm of the security gate) | 5.1.26100.10248 |
| PSES / PSScriptAnalyzer | v4.6.0 / 1.25.0, live markers `pses-v4.6.0.ok` and `.pssa-1.25.0.ok`, matching the pins at C |
| Preflight, every run | no claude, node or codex process running; on mains power; 16.2-16.4 GiB memory available |
| Claude Code | not in the measured path: `harness/measure.ps1` drives the hook scripts directly over stdin |

## What ran, in which order, with which runner

The freeze took three starts. The two runner scripts are in `harness/runner/`, as staged with the freeze's
inputs: the freeze recorded no hash of its runners, so their identity rests on the inputs' `manifest.csv`
(outside this bundle; dispatch 000330 checked these two files against it) and on the logs matching their text.

1. **10:38, runner v1** (`harness/runner/Run-REL6-Freeze.ps1`). Step A ran `t3-quiet-rerun.ps1` under
   PowerShell 7: quiescence pre-flight met, C staged, equality proof before, block m2 (10 small-file
   sessions), block m4b (5 large-file sessions), equality proof after -- then the script threw in its
   read-out ("The property 'per_session' cannot be found on this object") and the runner stopped
   (`results/t3-sample1-1038/rel6-run-1038.log`, `results/t3-sample1-1038/t3-quiet-rerun.log`). It was a
   complete measurement on a host that met the quiescence gate. The runner's stop line said: "If its log says
   QUIESCENCE GATE: NOT MET, close what it lists and run this again; otherwise paste this window to
   Strategic-Claude" -- that is, escalate, not measure again. Its raw outputs were kept and are this bundle's
   **10:38 sample**, `results/t3-sample1-1038/`.
2. **10:54, runner v1 again.** It renamed the first run's scratch folders aside (not deleted) and ran step A
   again: a second complete measurement, which crashed at the same point (`results/rel6-run-part1.log`,
   `results/t3-quiet-rerun.log`). These raw outputs are the **10:54 sample**. No file in this bundle records
   why step A was measured again rather than the 10:38 run rendered, which is what the harness's own rule
   asks of a complete run that crashed: `t3-render-result.ps1` exists because "a second run is a DIFFERENT
   sample", and v2's header says "A second T3 run would be a different sample, and swapping it in would be
   re-running for a different number."
3. **11:06, runner v2 with `-ResumeRenderA`** (`harness/runner/Run-REL6-Freeze-v2.ps1`; its log line
   "resume: keeping the bundle and %TEMP%\psl-t3 from the first run; step A will be rendered, not
   re-measured" exists only in v2). It did not measure T3 again. Step A2 rendered the raw outputs of the
   most recent run -- the 10:54 sample -- with `harness/t3-render-result.ps1`, which is how the 10:54 sample
   became the T3 of record; then B1 staged C, B2 ran the quantitative suite
   (`run-quant.ps1`: m1, m2, m35, m4b), C built the SLO table, D ran the security gate, E ran blocks m2 and m4b
   under Windows PowerShell 5.1 between two equality proofs, and F ran the release gates
   (`results/rel6-run-part2.log`). Every step exited 0 (`results/rel6-summary.json`, `steps`); the run
   measured from 11:06:14 to 11:39:07.

v1 assembled 12 harness scripts and v2 assembled 13 (v2 adds `t3-render-result.ps1`), per the "harness
assembled" line of each log.

## The SLO table, T1-T6

`results/slo-regression.json` (and `slo-regression.log`) is built by `slo-report.ps1` from the run-quant
blocks of step B2. Its T3 row judges that sample alone; the T3 of record is the next section.

| # | Measured at C (`results/slo-regression.json`) | Standing at v1.36.0 |
|---|---|---|
| T1 | 100% of 220 warm edits within 5000 ms; worst observed round trip 2118 ms | **MET** |
| T2 | worst per-edit wall 6708 ms across all warm blocks; the 1 s aspiration is not met | **MET** |
| T3 | run-quant sample: max 1 per session, 0 of 15 sessions over one (the table reads PASS on this sample) | **MISSED** -- of record: 1 of 15, `results/t3-quiet-rerun.json` |
| T4 | p100 runtime file (485868 bytes) converged in 5 of 5 sessions, cap 15 | **MET** |
| T5 | daemon + PSES working set median 336.1 MB, peak 344.7 MB | **MET** |
| T6 | wall Q1->Q4 -1%, analysisMs Q1->Q4 -0.3%, daemon+PSES WS drift 11.7 MB over 120 edits / 299.9 s, 0 excluded | **MET** |

The standing column is `results/rel6-summary.json` (`t3_of_record.standing` = MISSED, `slo_table` for the
other five). The convergence fixture is the largest shipped runtime file, `scripts/lib/lsp-common.ps1` of
the tree under test: 485868 bytes, 7958 lines at C (`results/m4b.json`, `fixture`). The load-insensitive
comparator (`results/slo-regression.json`, `comparator`): m1 `analysisMs` median 1410.5 ms (wall median
2510 ms); m4b `analysisMs` median 1817.5 ms.

Load at the block boundaries of step B2 (`results/slo-regression.json`, `load_context`, and each block JSON's
`load_before` / `load_after`): CPU median 4% before / 3% after m1, 4% / 2% m2, 10% / 11% m35, 6% / 0% m4b, with
286-305 processes. These boundary readings are the only load record for T1, T2, T4, T5 and T6: the whole-freeze
sampler did not start (see "What did not go cleanly").

## T3 -- the measurement of record, and every other sample

T3, as ratified in `docs/roadmap-ii/SLO-BASELINES.md` section 9: at most ONE edit per session returns
"NOT checked", and only during cold start. A sample is 15 sessions: 10 on a small file (block m2) and 5 on
the p100 file (block m4b).

| Sample | Host | Sessions over one | Max | Cold-start clause | Quiescence | File |
|---|---|---|---|---|---|---|
| **10:54 -- T3 of record** | PowerShell 7.6.11 | **1 of 15** (small session 5) | 2 | holds | COMPLIANT | `results/t3-quiet-rerun.json` |
| 10:38 | PowerShell 7.6.11 | 1 of 15 (small session 1) | 2 | holds | COMPLIANT | `results/t3-sample1-1038/t3-render.json` |
| run-quant (step B2) | PowerShell 7.6.11 | 0 of 15 | 1 | holds | block-boundary readings only | `results/m2.json`, `results/m4b.json` |
| 5.1 arm (step E) -- disclosure only | Windows PowerShell 5.1.26100.10248 | 10 of 15 (all 10 small-file sessions) | 2 | holds | block-boundary readings only | `results/t3-ps51.json` |

Across the three PowerShell 7 samples, **2 of 45 sessions** returned two NOT-checked edits (1, 1 and 0 of
15). Every session over the bound, in every sample, took three edits to settle: edits 1
and 2 were answered NOT checked and edit 3 was checked (`sessions[].editDetail` in `results/t3-rerun-m2.json`,
`results/t3-sample1-1038/m2.json` and `results/ps51-m2.json`). The extra unchecked edit was the second edit
of the cold start, so the **cold-start clause holds and the count clause is what is missed**. No large-file
session, in any sample, returned more than one.

**The T3 of record** (`results/t3-quiet-rerun.json`; `results/rel6-summary.json` names it in
`t3_of_record`, and its `t3_second_sample` says "the verdict of record is t3-quiet-rerun, as at v1.33.0"):
the 10:54 sample, measured under PowerShell 7 as ratified, rendered at 11:06:22 by `t3-render-result.ps1`
from the run's raw outputs, because `t3-quiet-rerun.ps1` crashed after measuring. Verdict FAIL. It is of
record because v2 rendered the most recent run (above); the first complete sample, 10:38, reads the same 1
of 15. Its continuous load record (`results/t3-load-samples.txt`, 102 samples, nominally every 5 s -- about
5.3 s apart -- from 10:55:31 to 11:04:28, 9.0 minutes): CPU median 17.5%, p95 29%, max 52% (2 samples over
the 35% bar), agent processes 0, 283-305 processes in total -- COMPLIANT. Its raw outputs are
`results/t3-rerun-m2.json`, `results/t3-rerun-m4b.json` and `results/t3-equality-{before,after}.json`.

**The 10:38 sample** (`results/t3-sample1-1038/`): the five raw files the 10:38 run kept (`m2.json`,
`m4b.json`, `equality-before-t3.json`, `equality-after-t3.json`, `load-samples.txt`), its two logs, the
harness provenance that run wrote (`harness-provenance-1038.json`), and `t3-render.json`. Dispatch 000330
made `t3-render.json` on 2026-12-16 at 12:33 by running this bundle's own `harness/t3-render-result.ps1`,
unchanged, with `-RawOut` and `-Samples` on those raw files and `-Bundle` on a scratch folder, and copying the
`results/t3-quiet-rerun.json` it wrote; nothing was measured again. The file records only `rendered_at`; the
host (PowerShell 7.6.11) and the command line are dispatch 000330's record, in its hub artifacts. It
reports 15 sessions, 1 over one, max 2, cold-start clause holds, verdict FAIL, and its own quiescence: 112
samples over 9.8 minutes (10:39:51 to 10:49:41), CPU median 18%, p95 26%, max 43% (1 sample over 35%),
agent processes 0, 284-303 in total -- COMPLIANT. Two strings in it are the renderer's fixed wording for a
run of record (`gate` and `comparison_to_the_v1_33_0_loaded_freeze_run.reading`, "T3 at v1.36.0 is judged
on this run alone"); they do not make this sample the T3 of record. The files in this folder keep the CRLF
line endings they were written with: the runner's LF pass covered only the bundle it wrote.

**The run-quant sample** (`results/m2.json`, `results/m4b.json`, step B2, 11:08-11:22): 0 of 15 over one.
`results/slo-regression.json` judges T3 on this sample alone and reads PASS (`slo-regression.log`: "MET 6 of
6"). `results/rel6-summary.json` (`t3_second_sample`) records it as disclosed, not of record.

**Windows PowerShell 5.1, disclosure only** (`results/t3-ps51.json`, from `results/ps51-m2.json` and
`results/ps51-m4b.json`): by the owner's ruling T3 is judged on the PowerShell 7 daemon host as ratified;
this is the same 15-session measurement with `measure.ps1` and every hook running under `powershell.exe`
and `-HostExe powershell` naming it as the host SessionStart prefers for the daemon and PSES, on C staged
separately between `results/ps51-equality-before.json` and `results/ps51-equality-after.json`. 10 of 15
sessions over one -- every small-file cold start, 0 of 5 large-file sessions; max 2;
`verdict_if_it_were_judged` FAIL.

## The security gate

`results/security-gate.json`, verdict **PASS** (T5.1 pipe restriction at C, measured 11:22:21; the
descriptor read off a live pipe handle with `GetSecurityInfo` and rendered as SDDL):

- PowerShell 7.6.11 arm (`ps_host` = pwsh): the live daemon pipe's one access entry is the user's own SID --
  no Everyone, no Anonymous entry; `restricted` true.
- Windows PowerShell 5.1 arm (`ps_host` = powershell): the live daemon pipe grants read to Everyone and to
  Anonymous; `restricted` false. 5.1's pipe options have no `CurrentUserOnly` member (`host_powershell`), and
  the gate records this as the disclosed residual (`verdict_residual_as_disclosed` true).
- Both RED controls behaved: the pre-fix constructor yields Everyone and Anonymous entries, and C's own
  `New-DaemonPipeServer` yields a restricted pipe.

## The release gates -- each gate's own JSON is its record

| Gate | Record | Result |
|---|---|---|
| repo gates: corpus recompute | `results/repo-gates.json`, `results/pester-corpus.json` | 256 passed, 0 failed, 0 skipped -- PASS |
| repo gates: release workflow, SBOM, provenance configuration | `results/repo-gates.json`, `results/pester-release.json` | 73 passed, 0 failed, 13 skipped -- PASS |
| repo gates: signing (Authenticode org-signing path) | `results/repo-gates.json`, `results/pester-signplugin.json` | 13 passed, 0 failed, 2 skipped -- PASS |
| repo gates: GitHub Actions pinned by 40-character SHA | `results/repo-gates.json`, `results/pester-pinning.json` | 16 passed, 0 failed -- PASS |
| repo gates: offline bootstrap contract suite | `results/repo-gates.json`, `results/pester-airgap.json` | 45 passed, 0 failed -- PASS |
| LICENSE is Apache-2.0 and CONTINUITY matches | `results/license-gate.json` | 13 of 13 checks pass -- PASS |
| offline / air-gapped bootstrap | `results/airgap-gate.json` | RED control (network blocked, no bundle) did not bootstrap; GREEN (network blocked, bundle configured) bootstrapped PSES and PSScriptAnalyzer from the bundle layer -- PASS |
| clean install + doctor | `results/cleaninstall-doctor.json`, `results/doctor-output.txt` | install exit 0 in 13700 ms; the analyzer surfaced PSUseApprovedVerbs on the specimen; doctor exit 0, "summary: 12 pass, 0 fail, 2 unknown (of 14 checks)" -- PASS |

The doctor gate's `fail_lines` = 2 counts output lines that match FAIL without regard to case
(`harness/cleaninstall-doctor-gate.ps1`): the summary line ("0 fail") and a line of help text that begins
"failed for a reason" (`fail_excerpt`); no check failed. The skipped tests are covered under "What did
not go cleanly".

## Equality proofs -- the measured build was C

Each proof compares every file of the staged plugin root (C staged from `git archive` by
`harness/stage-c.ps1`) with C's own tree by git object id (`harness/prove-equals-c.ps1`). All 17 report
**EQUAL** at C: 647 tracked paths, 0 missing, 0 differing, 0 unexplained extra, the data root outside the
plugin root, and the same tracked-tree digest
`787602c214e93d0d8c749140023be60b5e8dadac886858694f897e9d2a8ebe82` in every one:

- `results/equality-pre-suite.json`, `equality-{before,after}-{m1,m2,m35,m4b}.json`,
  `equality-post-suite.json`, `equality-post-gates.json` (step B2 and step F);
- `results/t3-equality-before.json`, `t3-equality-after.json` (the 10:54 sample);
- `results/ps51-equality-before.json`, `ps51-equality-after.json` (the 5.1 arm);
- `results/t3-sample1-1038/equality-before-t3.json`, `equality-after-t3.json` (the 10:38 sample).

Every block JSON also records the staged client and daemon SHA-256 before and after its block (`head_before`,
`head_after`); they are the same in every block. No `-RedControl` arm of the proof was run in this freeze;
the arm's demonstration is in `evidence/v1.33.0/results/equality-baseline.json`.

## Harness provenance

`results/harness-provenance.json`: the v1.36.0 freeze harness is 12 of the 16 files of the v1.33.0 freeze
harness as committed at C (`evidence/v1.33.0/harness/`; not `attest-verify.ps1`, `replay-checks.ps1` or
`sig-verify.ps1`, and not its `measure.ps1`), with dispatch 000323's `measure-t3.ps1` (hub
`projects/powershell-lsp/outbox/000323-artifacts/probes/measure-t3.ps1`) replacing its `measure.ps1`. For
each file it records the source blob, the SHA-256 of the source and of the file as run, and every literal
replacement with its expected count (commit, worktree path, version and label strings); `run-quant.ps1` and
`run-gates.ps1` ran unchanged. Twelve of the thirteen files in `harness/` hash to their `sha256_as_run`.
`harness/measure.ps1` matches its `sha256_as_run` only with its line endings converted back to CRLF: it was
run as a CRLF file, and the runner rewrote the bundle's text files with LF endings before writing the
original `SHA256SUMS.txt` (`harness/runner/Run-REL6-Freeze-v2.ps1`, "LF line endings for text results").

This `harness-provenance.json` is the 11:06 run's record (`resumed_render_a` true). The 10:54 run wrote its
own record to the same path, and the 11:06 run, which kept the bundle, assembled the harness again and wrote
over both the record and `harness/*.ps1` (the "harness assembled" lines of `results/rel6-run-part1.log` and
`rel6-run-part2.log`). No as-run record survives for the harness that measured the T3 of record; its
identity rests on the 10:38 run's record (`results/t3-sample1-1038/harness-provenance-1038.json`) and the
11:06 record agreeing file for file -- the same sources and the same as-run hashes for the twelve files the
10:38 run assembled. `results/pester-runner.ps1` is the small runner the repo gates used to produce
`results/pester-*.json`.

## What did not go cleanly

- **The whole-freeze load sampler never started.** `results/rel6-summary.json` `freeze_quiescence` has 0
  samples, and its `COMPLIANT` reads false for that reason. The runner started the sampler with
  `Start-Process` and an `-ArgumentList` array (`harness/runner/Run-REL6-Freeze-v2.ps1`, line 388; the same
  call is at line 360 of v1); `Start-Process` joins the array with spaces without quoting, and the sampler's
  path lies under `C:\Users\mande\Downloads\addtional PK\`, which holds a space. The cause is inferred from
  the code -- no file captures the child's error -- and the bundle corroborates it: the sampler's first act
  is to write the header of `results/load-samples-freeze.csv` (v2, lines 372-376), and that file is not
  among the freeze's 59 (the freeze's own SHA256SUMS.txt; see Contents). Each run still logged "load sampler
  started" with a pid. Consequence: steps B2
  and E have only the block-boundary load readings each block JSON records (`load_before`, `load_after`);
  steps C, D and F have no load reading at all; and only the 10:54 and 10:38 T3 samples have continuous
  records (`results/t3-load-samples.txt`; `results/t3-sample1-1038/load-samples.txt`), which
  `t3-quiet-rerun.ps1`'s own sampler wrote.
- **The inherited `run-gates.ps1` summary rows fail under PowerShell 7 strict mode.** It prints its GATE
  SUMMARY by reading `.gate` and `.exit` from every captured output item. The rows for the four gate objects
  printed (PASS each), as did the equality row and "GATES DONE"; the rows for the 99 captured text lines
  each raised PropertyNotFoundException at `run-gates.ps1:38` ("The property 'exit' ..." and "The property
  'gate' cannot be found on this object"), 198 in all (`results/rel6-run-part2.log`). Step F still exited 0.
  So `results/gate-summary.json` is a captured log of the gates' output -- the 99 text lines and the four
  per-gate objects -- and not a summary table; each gate's own JSON, above, is its record.
- **Tests skipped on the freeze host.** 13 Release tests were skipped: they drive Gate 4, which pipes
  through jq, and jq was not on the freeze host's PATH (`results/gate-summary.json`: "Gate 4 harness: ...
  jq= skip=no jq on PATH"). At C those 13 passed on ubuntu-pwsh, macos-pwsh, windows-pwsh and
  windows-powershell; container-pwsh skips them too (its image has no jq, as
  `tests/PowerShellLsp.Release.Tests.ps1` at C says). 2 SignPlugin tests were skipped for reasons other than
  jq, by the test file's own conditions: the non-Windows host-gate test, which every Windows host skips (it
  passed at C on container-pwsh, macos-pwsh and ubuntu-pwsh), and the Windows test that expects `Valid` for
  every signed file, which skips when the throwaway certificate's chain cannot be trusted without elevation
  (it passed at C on windows-pwsh and windows-powershell). The freeze recorded only the counts
  (`results/pester-release.json`: 73 passed, 13 skipped; `pester-signplugin.json`: 13 passed, 2 skipped).
  Dispatch 000330 named the 15 by running the two test files again on the same host after the freeze, in a
  worktree at C before this bundle's first commit (4deac82), with 70 of its files in the bytes that commit
  holds (the freeze's 59, the 10:38 sample's 9 and the two runner scripts) and `results/ci-at-C.json`, this
  README and `SHA256SUMS.txt` not yet in their committed form; that run reproduced 73/13 and 13/2, and its
  result files are in dispatch 000330's hub artifacts, not in this bundle. Every one of the 15 is listed with
  its result on each CI leg at C in `results/ci-at-C.json`, `tests_skipped_on_the_freeze_host`, whose note's
  "at C's tree" refers to that same re-run.
- **CI at C is not all green.** `results/ci-at-C.json`: the push run of the CI workflow at C (run
  49719450523) concluded failure. ubuntu-pwsh failed one test, `tests/PowerShellLsp.ArgumentBoundary.Tests.ps1`
  line 311, "data root that ends in a directory separator, with a space" ("Expected a value, because the
  stand-in daemon must start and record what it received within 45 s ... but got $null or empty"; 3967
  passed, 1 failed, 53 skipped on that leg). The other four required legs and the advisory
  claude-code-compat job passed. The pull-request run on PR #290's head `c29a5d0` (run 49710631819), whose
  tree is C's tree, passed all six jobs. The file's `verdict` is FAIL.
- **The `t3-quiet-rerun.ps1` read-out defect.** In both the 10:38 and 10:54 runs it threw after both blocks
  and both equality proofs had completed. `results/harness-provenance.json` (`note`) names the cause: it
  reads `per_session` from every block that has converged, and m2 has converged but has no `per_session`,
  so under `Set-StrictMode` it throws. It was kept as run, and the verdict is rendered from retained raw
  outputs by `t3-render-result.ps1`, which never measures. v1.33.0 rendered its crashed first run that way
  (`evidence/v1.33.0/results/t3-quiet-rerun.json` at C, `rendered_from`); this freeze measured step A a
  second time (10:54) before rendering, and rendered that second run.
- **The runner stopped leftover processes.** At collect, the 11:06 run stopped three `pwsh.exe` processes
  (pids 16088, 23400 and 14568; `results/rel6-run-part2.log`, which calls them processes "this freeze
  started"). v2 selects them by command lines naming `\psl-273\`, `\psl-t3\`, `\psl-p5\` or `\rel6-freeze\`
  (lines 143-153), which would also match a process left by the 10:38 or 10:54 starts.

## Contents

- `harness/` -- the 13 harness scripts as the 11:06 run assembled them (see Harness provenance).
  `harness/runner/` -- the two runner scripts, as staged with the freeze's inputs, added by dispatch 000330.
- `results/` -- the freeze's outputs: `m1.json` (warm per-edit latency, N=30), `m2.json` (cold start, 10
  sessions), `m35.json` (memory and 120-edit stability), `m4b.json` (large-file convergence, 5 sessions, cap
  15); `t3-quiet-rerun.json`, `t3-rerun-*.json`, `t3-equality-*.json`, `t3-load-samples.txt` and
  `t3-quiet-rerun.log` (the T3 of record); `t3-ps51.json`, `ps51-*.json` (the 5.1 arm);
  `slo-regression.json` / `.log`; `security-gate.json`; the gate JSONs, `gate-summary.json`,
  `doctor-output.txt`, `pester-*.json` and `pester-runner.ps1`; the equality proofs;
  `harness-provenance.json`; `rel6-summary.json`; the run logs `rel6-run-part1.log` (10:54) and
  `rel6-run-part2.log` (11:06).
- Added by dispatch 000330: `results/t3-sample1-1038/` (the 10:38 sample, above), `results/ci-at-C.json`
  (the server CI runs on C, read with `gh`), and this README.
- `SHA256SUMS.txt` -- the SHA-256 of every other file in the bundle, one `<sha256>  <relative path>` line
  each, LF. Dispatch 000330 regenerated it after adding the files above. The freeze's own `SHA256SUMS.txt`
  (SHA-256 `0707673368482c7e7732d5f0070f3f20609ead195ef39b32e995f7f272290f60`) listed 59 files; each of them
  is here byte for byte, with the same hash.

## Re-rendering a T3 verdict

`t3-render-result.ps1` never measures; it reads a sample's raw block JSONs, its two equality proofs and its
load samples, and writes `<Bundle>\results\t3-quiet-rerun.json` (its header: "the same bytes always yield
the same verdict"). Its default paths are the freeze host's. It reads `m2.json`, `m4b.json`,
`equality-before-t3.json` and `equality-after-t3.json` from `-RawOut`. For the 10:38 sample, from the bundle
root:

```
pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\harness\t3-render-result.ps1 -RawOut .\results\t3-sample1-1038 -Samples .\results\t3-sample1-1038\load-samples.txt -Bundle <scratch folder>
```

For the 10:54 sample, whose raw files the runner copied into `results/` under other names, first copy
`results/t3-rerun-m2.json`, `t3-rerun-m4b.json`, `t3-equality-before.json` and `t3-equality-after.json` into
an empty folder as `m2.json`, `m4b.json`, `equality-before-t3.json` and `equality-after-t3.json`, and run the
same command with `-RawOut` on that folder and `-Samples .\results\t3-load-samples.txt`.

## What this bundle does NOT establish

- **One host, one OS, one analyzer pin.** No cross-platform latency claim; the CI legs cover other platforms
  functionally, not for latency.
- **No whole-freeze load record for steps B to F** (the sampler gap above): the latency figures of steps B2
  and E rest on block-boundary load readings only, and steps C, D and F have none.
- **No published-artifact claim.** The bundle measures commit C; nothing in it checks tags. The C to C'
  proof, the tag and the attestation of this bundle come after it merges (dispatch 000330).
- **T3's further disposition and its spread basis are not settled here.** The owner ruled the disposition
  for this release: "T3: measure at freeze, disclose" (`results/rel6-summary.json`, `rulings`), and, on
  2026-12-16, T3 at v1.36.0 recorded as MISSED with every sample disclosed (dispatch 000330, ruling
  REL6E-R1). Re-ratifying T3's spread basis (ruling R12 of 2026-09-05, recorded in
  `docs/roadmap-ii/SLO-BASELINES.md` at C) is the owner's and is not decided by this bundle.
