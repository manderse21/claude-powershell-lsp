# tools/freeze -- the release-freeze harness

These scripts measure a release candidate and run its release gates on a quiet Windows host before the release is
tagged. They are **maintainer tools: the plugin never runs them.** No hook, skill, command or file under `scripts/`
calls them. They travel in the source archive and the installed plugin root like every other tracked file, unused.

**`evidence/v<version>/harness/` stays the frozen record of what actually ran** at that release, and is never edited.
This folder is the maintained copy the next freeze starts from. It began (dispatch 000332) as a byte-for-byte copy of
`evidence/v1.36.0/harness/` and its `runner/`. Dispatch 000332 changed only the four defects that freeze recorded
in `evidence/v1.36.0/README.md` ("What did not go cleanly") and the parameters below -- and making the identifiers
parameters changed how the runner assembles the harness: it no longer patches literals into the v1.33.0 scripts but
copies this folder as committed at C (below), so it cannot re-run a freeze at a commit older than this folder;
`evidence/v1.36.0/harness/` keeps what that freeze ran. Dispatch 000334 (ruling T3B-R2) then made the harness measure
and judge SLO T3 as ruling R12 of 2026-09-05 (R-F) requires (below, "Judging T3 by ruling R12 of 2026-09-05 (R-F)"):
the host configuration, the logs every session keeps, a small-file block that runs past its first checked edit, and
`t3-judge.ps1`. Nothing that decides how an edit is answered or classified was changed by either dispatch.

## Required parameters

Every commit, version and path identifier the v1.36.0 freeze patched into its scripts by hand (`replacements` in
`evidence/v1.36.0/results/harness-provenance.json`), and every label built from one, is now a parameter with no
default or is built from one. Two labels it rewrote stay as written, because they name the fixed v1.33.0 figures they
sit beside: `t3-render-result.ps1`'s key `comparison_to_the_v1_33_0_loaded_freeze_run` and the `v1.33.0` and
`6ab2d24` in its `reading`. PowerShell does not start a script without its mandatory parameters: an interactive
console asks for each one, and a non-interactive host stops with an error that names it.

| Parameter | What it is | At v1.36.0 |
|---|---|---|
| `-Commit` | C, the full commit being measured | `51724d7e652f0c525bd7c898fb97b7d837b21d8c` |
| `-Version` | the release version, without the `v` | `1.36.0` |
| `-Repo`, `-Worktree` | the detached freeze worktree at C | `<plugin>\worktrees\rel6-freeze` |
| `-Tree` | that worktree's folder name; it must be a name no other process's command line holds (see below) | `rel6-freeze` |
| `-RunTag` | the tag in the session ids of blocks m2 and m4b (m1's and m35's stay `m1-267` and `m35-267`); the runner gives the 5.1 arm `<RunTag>p5` | `rel6` |
| `-Bundle` | the evidence folder `t3-render-result.ps1` writes `results\t3-quiet-rerun.json` into | `<worktree>\evidence\v1.36.0` |

| Script | Requires |
|---|---|
| `runner\Run-REL6-Freeze-v2.ps1`, `runner\Run-REL6-Freeze.ps1` | `-Commit -Version -Tree -RunTag` |
| `t3-quiet-rerun.ps1` | `-Worktree -Commit -Version -Tree -RunTag` |
| `t3-render-result.ps1` | `-Bundle -Commit -Version` |
| `run-quant.ps1` | `-Commit -Repo -Tree -RunTag` |
| `measure.ps1` | `-Block -Commit -Tree -RunTag` |
| `run-gates.ps1`, `stage-c.ps1`, `prove-equals-c.ps1` | `-Commit -Repo` |
| `repo-gates.ps1` | `-Worktree -Commit` |
| `slo-report.ps1` | `-Commit -Version` |
| `security-gate.ps1`, `license-gate.ps1`, `airgap-gate.ps1`, `cleaninstall-doctor-gate.ps1` | `-Commit` |
| `t3-judge.ps1` | `-Sample` |
| `selftest\t3-judge-selftest.ps1`, `selftest\measure-stub-proof.ps1` | `-Work` |

The parameters dispatch 000334 added all have defaults that give SessionStart the host it was given before. Two things
an existing call does differently: block m2 now runs past its first checked edit, and every hook now gets
`CLAUDE_PLUGIN_OPTION_ps_host`, so for a call with `-HostExe powershell` a relaunch by the client starts the daemon
under `powershell` where it started it under `pwsh`.

| Script | Parameter | Default | What it is |
|---|---|---|---|
| `measure.ps1` | `-PreferredHost` | `-HostExe` | `pwsh` or `powershell`: the `ps_host` SessionStart prefers for the daemon and PSES. It is passed to SessionStart, and every hook also gets it as `CLAUDE_PLUGIN_OPTION_ps_host`, as Claude Code passes a user's `ps_host` (the client reads it when it relaunches the daemon); any inherited spelling of that variable is removed first |
| `measure.ps1` | `-EditsAfterFirstChecked` | `3` | how many edits block m2 runs after a session's first checked edit; `0` ends the session there, as before |
| `t3-quiet-rerun.ps1` | `-HostExe` | `pwsh` | the host every hook runs under |
| `t3-quiet-rerun.ps1` | `-PreferredHost` | `-HostExe` | as `measure.ps1`'s |
| `t3-quiet-rerun.ps1` | `-ResultsDir` | `<bundle>\results` | where the sample's result files and session logs go; a judged T3 needs one folder per sample. Given, the sample is also written as one line of the ledger `t3-samples-taken.txt` in the folder above it |
| `run-quant.ps1` | `-KeepLogs` | `<Base>\out\session-logs` | where blocks m2 and m4b keep each session's logs; the runner passes `results\quant-session-logs` |
| `t3-judge.ps1` | `-JsonOut` | none | a file for the verdict and every count behind it, as JSON |

`run-quant.ps1`, `run-gates.ps1` and `t3-quiet-rerun.ps1` pass on what the scripts they start require, and the runner
passes every step its values. The runner no longer patches anything: it copies the scripts from `tools/freeze` **at C**
into the bundle's `harness\` folder as committed, and records each one's source blob and SHA-256 in
`results\harness-provenance.json`. So C must contain this folder.

`-Tree` is also how the runner recognises its own processes: `Stop-OwnProcesses` stops every `pwsh` and
`powershell` whose command line contains `\psl-273\`, `\psl-t3\`, `\psl-p5\` or `\<Tree>\`. Give it a name no
other process's command line holds, as `rel6-freeze` was; a common folder name such as `work` or `src` would make
the runner stop processes that are not its own.

Defaults that were not identifiers the freeze patched keep the values the v1.36.0 freeze ran with: the scratch roots
under `%TEMP%` (`psl-273`, `psl-t3`, `psl-p5`), the live plugin data root, the runner's repository, `%TEMP%` and output
folders (`Downloads\addtional PK\REL6-freeze-<time>\`), and the PSES `v4.6.0` and PSScriptAnalyzer `1.25.0` pins the
runner's preflight checks for. A freeze on another host or at other pins changes them. So do the runner's file and log
names (`REL6`, `rel6-summary.json`) and the `rulings` and `next` text it writes into `rel6-summary.json`, which are the
v1.36.0 freeze's own.

## What each script does

- `runner\Run-REL6-Freeze-v2.ps1` -- runs the whole freeze, below. `runner\Run-REL6-Freeze.ps1` is the v1 runner the
  v1.36.0 freeze started with: the same steps without `-ResumeRenderA` and without `t3-render-result.ps1`.
- `t3-quiet-rerun.ps1` -- one T3 sample on a quiet host: a quiescence pre-flight, its own load sampler every 5 s, C
  staged into `%TEMP%\psl-t3`, an equality proof, blocks m2 (10 cold-start sessions on a small file) and m4b (5 sessions
  on the largest shipped runtime file) in the configuration `-HostExe` and `-PreferredHost` name, a second equality
  proof, then that sample's one-sample reading in `t3-quiet-rerun.json` (with `hook_host`, `preferred_host`,
  `supported`, `run_window` -- its load sampler's first and last sample -- the largest gap between two samples,
  `max_gap_seconds`, and, with `-ResultsDir`, `ledger`). It also copies the two block JSONs to `t3-rerun-*.json` and the
  sampler's raw record to `t3-load-samples.txt`, keeps every session's logs in `t3-session-logs\<session id>\`, all in
  `-ResultsDir` (default `results\`), and regenerates the bundle's `SHA256SUMS.txt`. With `-ResultsDir` it then writes
  the sample as one line of `t3-samples-taken.txt` in the folder above: when it ran, the commit, the configuration, the
  run tag, the folder, whether it is countable (compliant and complete) and the SHA-256 of its `t3-quiet-rerun.json`.
  It records C by its full 40-character SHA, however `-Commit` gave it, in every file it writes and in the ledger.
  It writes `SHA256SUMS.txt` over the folder above its own, so it runs from the assembled `<bundle>\harness`, not from
  `tools\freeze`. Its closing advice says that one sample is not the verdict and that no sample is replaced.
- `t3-render-result.ps1` -- renders the same one-sample reading from a completed run's retained raw outputs
  (`m2.json`, `m4b.json`, the two equality proofs, the load samples). It never measures: the same bytes always give the
  same reading.
- `t3-judge.ps1` -- the T3 verdict by ruling R12 of 2026-09-05 (R-F) for one host configuration at one commit, from the
  sample folders it is given (below). It never measures.
- `stage-c.ps1` -- stages C from `git archive` into `<Base>\root` (the plugin root measured) and a second, independent
  extraction `<Base>\ref`, and builds a private data root `<Base>\data` with junctions to the live PSES and
  PSScriptAnalyzer installs and their version markers, so the installers do nothing.
- `prove-equals-c.ps1` -- the equality proof: every tracked file of the staged plugin root has the git object id C's
  tree records, nothing is missing, and every extra path is one C's own `.gitignore` ignores.
- `measure.ps1` -- one measurement block (m1, m2, m35 or m4b), driving the plugin's hook entry points over stdin as
  Claude Code does, and writing `<Base>\out\<block>.json` with the configuration it ran (`hook_host`,
  `preferred_host`, `supported`: true only when the hooks ran under `pwsh`). Blocks m2 and m4b record every edit of a
  session (`editDetail`) and, given `-KeepLogs`, keep each session's logs before its data root is removed: the
  daemon's, the client's, the stats, SessionStart's (`session-start.log`, which names the host it launched the daemon
  with) and PSES's own: `pses-server-*.log`, which PSES v4.6.0 makes a folder holding `StartEditorServices-<pid>.log`,
  the session-details file `pses-server-*.json`, which names the PowerShell version PSES ran under, and
  `pses-stderr-*.log`. At the level the daemon starts PSES (`-LogLevel Information`) none of them times PSES's answer
  to `initialize`; the daemon's log times when it sent `initialize` and when its loop saw PSES ready. Block m2 runs
  `-EditsAfterFirstChecked` edits past each session's first checked edit; a NOT-checked one among them is counted as
  `late` and in the session's `unchecked` total, while `edits` and `coldMs` stay the cold start's.
- `run-quant.ps1` -- the quantitative suite: m1, m2, m35 and m4b, each between an equality proof before and after, with
  one more proof before and after the suite; blocks m2 and m4b keep their sessions' logs in `-KeepLogs`.
- `slo-report.ps1` -- the T1-T6 table from run-quant's block JSONs, written to `slo-regression.json`.
- `security-gate.ps1` -- T5.1: the access entries of a live daemon pipe under PowerShell 7 and under Windows PowerShell
  5.1, with RED controls, written to `security-gate.json`.
- `run-gates.ps1` -- the release gates: `repo-gates.ps1`, `license-gate.ps1`, `airgap-gate.ps1` and
  `cleaninstall-doctor-gate.ps1`, then an equality proof; it prints a summary row per gate and one for the equality
  proof, and writes the four per-gate records to `gate-summary.json`.
- `repo-gates.ps1` -- Pester at the freeze worktree: the corpus recompute, the release, signing, action-pinning and
  offline-bootstrap suites, each held to a selected-count floor, written to `repo-gates.json` and `pester-*.json`.
- `license-gate.ps1` -- LICENSE is Apache-2.0 and the continuity documents agree, written to `license-gate.json`.
- `airgap-gate.ps1` -- offline bootstrap: with the network blocked and no bundle it must not install, and with a bundle
  it must, written to `airgap-gate.json`.
- `cleaninstall-doctor-gate.ps1` -- a clean install on a cold data root, the doctor, and the analyzer reporting a rule
  on a specimen, written to `cleaninstall-doctor.json` and `doctor-output.txt`.

## In what order the freeze runs them

The runner, in a plain Windows PowerShell window (its preflight stops if its input or output is redirected):

```
powershell -ExecutionPolicy Bypass -File <a copy of runner\Run-REL6-Freeze-v2.ps1> -Commit <C> -Version <x.y.z> -Tree <name> -RunTag <tag>
```

0. Preflight: PowerShell 7 and Windows PowerShell 5.1, git and Windows `tar.exe` present; jq on PATH unless
   `-SkipGates`; no Claude Code, node or Codex process; it asks before going on when the host has been up more than
   4 h, is on battery or has under 8 GiB free; the live PSES and PSScriptAnalyzer installs at the pins; plugin
   `origin/main` still equal to C.
1. The detached worktree `<plugin>\worktrees\<Tree>` at C.
2. The harness: `tools/freeze` at C copied into `<worktree>\evidence\v<Version>\harness`, with its provenance.
3. After you type `FREEZE`, with the whole-freeze load sampler running:
   - A. `t3-quiet-rerun.ps1` (required), `ps_host` = `pwsh`, its sessions' logs in `results\t3-session-logs`. In v2, if
     it wrote no result but its raw outputs are complete, A2 renders them with `t3-render-result.ps1`; with
     `-ResumeRenderA`, v2 renders the previous run's raw outputs instead of measuring.
   - B. `stage-c.ps1`, then `run-quant.ps1` (required), its T3 blocks' session logs in `results\quant-session-logs`.
   - C. `slo-report.ps1` (required).
   - D. `security-gate.ps1` (recorded).
   - E. The Windows PowerShell 5.1 arm: `stage-c.ps1` into `%TEMP%\psl-p5`, `prove-equals-c.ps1`, `measure.ps1` m2 and
     m4b with the hooks under `pwsh` and `-PreferredHost powershell` -- `ps_host` = `powershell` as a user runs it, the
     daemon and PSES under Windows PowerShell 5.1 -- with the sessions' logs in `results\ps51-session-logs`, then
     `prove-equals-c.ps1` again (recorded; `-SkipPs51Arm` skips it). Until dispatch 000334 this arm ran every hook
     under `powershell.exe`, a configuration `docs/platform-support.md` does not support. It is one sample with
     block-boundary load readings only, so `t3-judge.ps1` excludes it: `ps_host` = `powershell` is judged by the
     procedure below.
   - F. `run-gates.ps1` (recorded; `-SkipGates` skips it).
4. Collect: `results\rel6-summary.json`, LF line endings, `SHA256SUMS.txt` over the bundle, and a copy and zip of it.

The runner takes the T3 samples the v1.36.0 freeze took -- for `ps_host` = `pwsh`, step A's and the run-quant blocks of
step B, which have block-boundary load readings only; for `ps_host` = `powershell`, step E's, likewise -- not the three
compliant samples per configuration the ruling below asks for, and it does not run `t3-judge.ps1`. Its
`rel6-summary.json` keeps the v1.36.0 freeze's T3 fields (`t3_of_record`, `t3_second_sample`, the `rulings` it lists),
which ruling R12 of 2026-09-05 (R-F) supersedes from the next freeze.

## Judging T3 by ruling R12 of 2026-09-05 (R-F)

Ruling R12 of 2026-09-05 (R-F), decided by Mike Andersen on 2026-12-18, is quoted verbatim in
`docs/roadmap-ii/SLO-BASELINES.md` (block "Ruling R12 decided -- recorded 2026-12-18"). T3 is judged for each
supported host configuration on 45 cold-start sessions at one commit: three samples of 15, each meeting the quiet-host
bar, with the daemon, client and PSES logs kept. It is MET for a configuration when at most 1 of its 45 sessions has
more than one NOT-checked edit and no session has a NOT-checked edit after its first checked edit. The supported
configurations run every hook under `pwsh`, as Claude Code does (`docs/platform-support.md`):

| Configuration | `t3-quiet-rerun.ps1` takes |
|---|---|
| `ps_host` = `pwsh` | `-HostExe pwsh` (the default) |
| `ps_host` = `powershell` | `-HostExe pwsh -PreferredHost powershell` |

**The procedure, for a freeze at C.** On a quiet host, after the runner's steps 1 and 2 (or the same by hand) have made
the freeze worktree and assembled `<bundle>\harness`:

1. For each configuration, take three samples, each with a `-RunTag` and a `-ResultsDir` of its own:

   ```
   pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File <bundle>\harness\t3-quiet-rerun.ps1 -Worktree <worktree> -Commit <C> -Version <x.y.z> -Tree <name> -RunTag <tag>pwsh1 -ResultsDir <bundle>\results\t3-r12\pwsh-1
   pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File <bundle>\harness\t3-quiet-rerun.ps1 -Worktree <worktree> -Commit <C> -Version <x.y.z> -Tree <name> -RunTag <tag>ps1 -PreferredHost powershell -ResultsDir <bundle>\results\t3-r12\powershell-1
   ```

   and so on to the third of each. Each folder then holds `t3-quiet-rerun.json`, `t3-rerun-m2.json`,
   `t3-rerun-m4b.json`, `t3-load-samples.txt`, `t3-quiet-rerun.log` and `t3-session-logs\<session id>\`, and
   `<bundle>\results\t3-r12\t3-samples-taken.txt` holds one line per sample. Each run ends with its own one-sample
   reading (`T3 VERDICT` PASS or FAIL, on the 2026-08-21 basis of 15 sessions), which is not the verdict.
   **Every sample taken counts.** A sample that is not countable -- not compliant, or not complete -- is not a reading
   and may be followed by another; a countable sample is never replaced or dropped, which would be a re-run for a
   better number.
2. Judge each configuration from a PowerShell prompt, with the judge as committed at C (an array does not pass through
   `-File`), giving it every countable sample of that configuration:

   ```
   & <worktree>\tools\freeze\t3-judge.ps1 -Sample '<bundle>\results\t3-r12\pwsh-1', '<bundle>\results\t3-r12\pwsh-2', '<bundle>\results\t3-r12\pwsh-3' -JsonOut '<bundle>\results\t3-r12\t3-judge-pwsh.json'
   ```

   The judge reads the ledger the samples name and refuses the judgment if a countable sample of the same
   configuration at the same commit is left out, so the rule is checked, not only stated. It matches samples and
   ledger lines by the commit as written, so it refuses a commit that is not a full 40-character lower-case SHA, in a
   result file or a ledger line, rather than guess whether two spellings name one commit: `t3-quiet-rerun.ps1`
   records C that way, while `measure.ps1` run by hand records `-Commit` as given, so give it the full SHA. It cannot
   see a sample taken without `-ResultsDir` or written to another folder's ledger.

The judge's verdicts, and its exit codes: **MET** (0); **MISSED** (1) -- among compliant sessions, more than 1 over one
or any with a NOT-checked edit after its first checked edit, which more sessions cannot rescue; **INSUFFICIENT** (3) --
fewer than 45 compliant sessions that can show the cold-start clause, or fewer than 3 compliant full samples of 15 (at
least 10 small-file and 5 large-file sessions), and it says how many are missing; **NOT-JUDGED** (4) -- the hooks ran
under `powershell`, which is not supported (a result with no `hook_host` field takes it from its `host` field);
**REFUSED** (2) -- samples from different commits or configurations; a commit, in a result file or a ledger line, that
is not a full 40-character lower-case SHA; the same sample twice (a folder, a block file or quiet record, or a session
given twice); a sample whose own files disagree; a .json file that is not valid JSON; or a ledger that is missing or
leaves a countable sample out.

A sample is compliant only when its quiet record -- `t3-quiet-rerun.json`, or the record `t3-render-result.ps1` writes --
is a continuous load record of its sessions that met the quiet-host bar below, whatever bar the record was given: a CPU
median of at most 35% and no agent process, as JSON numbers; COMPLIANT and sampled continuously as JSON `true`; at least
20 load samples; its own bar no looser; a sampling window that brackets every session's start and end within 15 s; no
field the judge reads given twice; and, in `t3-quiet-rerun.ps1`'s record, a pre-flight of at least 30 s that met the
bar, the gate not overridden, no gap over 30 s between load samples and no run failure. Every session also needs an id,
a start and an end time and its per-edit record. A small-file session that ended at its first checked edit -- as every
one did before dispatch 000334 -- cannot show the cold-start clause, so it is judged for a miss but not counted toward
the 45. For information only, the judge prints the upper end of the exact two-sided 95% Clopper-Pearson interval for
the over-one rate. The script's header has the whole rule; `t3-render-result.ps1` still renders a single sample.

**The RED control a fix leg needs.** The same procedure at the base commit -- three samples per configuration with
`-Commit <base>`, judged the same way -- recorded whatever it reads, beside the fix commit's. It shows whether the
measurement discriminates on that host that day. At v1.36.0 every small-file session of the 5.1 arm went over one, with
its hooks under `powershell.exe`; whether that holds with the hooks under `pwsh` is first known from this control.

**Replayed on v1.36.0.** Over the retained v1.36.0 samples the judge reads MISSED for `ps_host` = `pwsh` (2 sessions
over one among the 30 of the 10:54 and 10:38 samples; the run-quant sample is excluded for its block-boundary load
readings) and NOT-JUDGED for the 5.1 arm.

## Self-tests

Neither starts a daemon or PSES.

- `selftest\t3-judge-selftest.ps1 -Work <scratch> [-MutationControl]` runs `t3-judge.ps1` over the synthetic samples
  in `selftest\t3-judge-fixtures\`, and over samples it generates in the scratch folder from the same definitions, and
  asserts 36 verdicts with the counts and reasons behind them. It defines and generates those fixtures, and first requires
  the committed ones to be byte-identical to what it generates (`-Regenerate` rewrites them). `-MutationControl` also
  makes three mutants of the judge in the scratch folder, never committed -- the over-one threshold raised to 2, the
  late clause dropped, and the full-SHA rule dropped -- and requires each to turn a MISSED or REFUSED fixture into
  MET, so the fixtures are shown to discriminate.
- `selftest\measure-stub-proof.ps1 -Work <scratch>` runs `measure.ps1` against a scratch plugin tree whose hooks are
  stubs that start no process, and asserts the dispatch 000334 changes: the configuration reaching SessionStart and
  every hook, the logs kept, and block m2 running past its first checked edit. With no daemon there is no pipe, so each
  session waits out `measure.ps1`'s 60 s ping wait; it takes about five minutes.

## The quiet-host bar

`t3-quiet-rerun.ps1` measures only on a quiet host. Over its pre-flight (30 s by default; the runner passes 60) the CPU
median must be at most 35% (`-MaxCpuMedian`) and no `claude` or `node` process may run (`-MaxAgentProcs 0`), or it
stops without measuring unless `-IgnoreQuiescenceGate` is given, which the result records. The bar's basis is the
v1.32.0 run that ratified T1-T6, which measured 13-32% CPU median with about 385 processes. Its sampler then records
CPU, agent and process counts every 5 s, and the result is `COMPLIANT` only if the pre-flight met the bar and the
samples taken during the run, of which there must be at least one, meet it too (CPU median at most 35%, no agent
process). The bar is the same for every host configuration. The runner records the same bar across the whole freeze
(`freeze_quiescence` in `rel6-summary.json`, counting `codex` as well) and refuses to start while a Claude Code, node
or Codex process runs.

## The four defects fixed here

1. `t3-quiet-rerun.ps1`'s convergence read-out read `per_session` from every block with a `converged` field; m2 has one
   but keeps its records under `sessions`, so under strict mode it threw after both blocks and both equality proofs had
   completed. It now reads `per_session` only from a block that carries it.
2. `run-gates.ps1` let each gate's printed lines into its list of results, so the summary rows read `.gate` and `.exit`
   off text lines and threw under PowerShell 7 strict mode. The gates' lines now go to the console: the list and
   `gate-summary.json` hold only the four per-gate records, and the summary prints a row for each and one for the
   equality proof.
3. The runner started the whole-freeze sampler with `Start-Process` and an argument array, which it joins with spaces
   and does not quote, so the sampler's path under `Downloads\addtional PK` arrived split in two and the sampler never
   started. Both runners now pass one command line quoted by the Windows rules.
4. jq: the release suite's Gate 4 tests pipe through jq and skip without it, which the gates would read as a pass. The
   runner's preflight now stops when jq is not on PATH (unless `-SkipGates`), and `repo-gates.ps1` stops before any
   suite runs when the release suite is selected.
