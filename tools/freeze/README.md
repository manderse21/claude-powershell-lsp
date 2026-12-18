# tools/freeze -- the release-freeze harness

These scripts measure a release candidate and run its release gates on a quiet Windows host before the release is
tagged. They are **maintainer tools: the plugin never runs them.** No hook, skill, command or file under `scripts/`
calls them. They travel in the source archive and the installed plugin root like every other tracked file, unused.

**`evidence/v<version>/harness/` stays the frozen record of what actually ran** at that release, and is never edited.
This folder is the maintained copy the next freeze starts from. It began (dispatch 000332) as a byte-for-byte copy of
`evidence/v1.36.0/harness/` and its `runner/`. Every change since then is one of the four defects that freeze
recorded in `evidence/v1.36.0/README.md` ("What did not go cleanly"), or the parameters below -- and making the
identifiers parameters changed how the runner assembles the harness: it no longer patches literals into the v1.33.0
scripts but copies this folder as committed at C (below), so it cannot re-run a freeze at a commit older than this
folder; `evidence/v1.36.0/harness/` keeps what that freeze ran. Nothing that decides how an edit is answered,
classified or summarised was changed.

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
- `t3-quiet-rerun.ps1` -- the T3 measurement of record: a quiescence pre-flight, its own load sampler every 5 s, C
  staged into `%TEMP%\psl-t3`, an equality proof, blocks m2 (10 cold-start sessions on a small file) and m4b (5 sessions
  on the largest shipped runtime file), a second equality proof, then the T3 verdict in `results\t3-quiet-rerun.json`.
  It also copies the two block JSONs to `results\t3-rerun-*.json` and regenerates the bundle's `SHA256SUMS.txt`.
- `t3-render-result.ps1` -- renders the same verdict from a completed run's retained raw outputs (`m2.json`,
  `m4b.json`, the two equality proofs, the load samples). It never measures: the same bytes always give the same
  verdict.
- `stage-c.ps1` -- stages C from `git archive` into `<Base>\root` (the plugin root measured) and a second, independent
  extraction `<Base>\ref`, and builds a private data root `<Base>\data` with junctions to the live PSES and
  PSScriptAnalyzer installs and their version markers, so the installers do nothing.
- `prove-equals-c.ps1` -- the equality proof: every tracked file of the staged plugin root has the git object id C's
  tree records, nothing is missing, and every extra path is one C's own `.gitignore` ignores.
- `measure.ps1` -- one measurement block (m1, m2, m35 or m4b), driving the plugin's hook entry points over stdin as
  Claude Code does, and writing `<Base>\out\<block>.json`.
- `run-quant.ps1` -- the quantitative suite: m1, m2, m35 and m4b, each between an equality proof before and after, with
  one more proof before and after the suite.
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
   - A. `t3-quiet-rerun.ps1` (required). In v2, if it wrote no result but its raw outputs are complete, A2 renders them
     with `t3-render-result.ps1`; with `-ResumeRenderA`, v2 renders the previous run's raw outputs instead of measuring.
   - B. `stage-c.ps1`, then `run-quant.ps1` (required).
   - C. `slo-report.ps1` (required).
   - D. `security-gate.ps1` (recorded).
   - E. The Windows PowerShell 5.1 arm: `stage-c.ps1` into `%TEMP%\psl-p5`, `prove-equals-c.ps1`, `measure.ps1` m2 and
     m4b under `powershell.exe`, `prove-equals-c.ps1` again (recorded; `-SkipPs51Arm` skips it).
   - F. `run-gates.ps1` (recorded; `-SkipGates` skips it).
4. Collect: `results\rel6-summary.json`, LF line endings, `SHA256SUMS.txt` over the bundle, and a copy and zip of it.

## The quiet-host bar

`t3-quiet-rerun.ps1` measures only on a quiet host. Over its pre-flight (30 s by default; the runner passes 60) the CPU
median must be at most 35% (`-MaxCpuMedian`) and no `claude` or `node` process may run (`-MaxAgentProcs 0`), or it
stops without measuring unless `-IgnoreQuiescenceGate` is given, which the result records. The bar's basis is the
v1.32.0 run that ratified T1-T6, which measured 13-32% CPU median with about 385 processes. Its sampler then records
CPU, agent and process counts every 5 s, and the result is `COMPLIANT` only if the pre-flight met the bar and the
samples taken during the run, of which there must be at least one, meet it too (CPU median at most 35%, no agent
process). The runner records the same bar across the whole freeze (`freeze_quiescence` in `rel6-summary.json`,
counting `codex` as well) and refuses to start while a Claude Code, node or Codex process runs.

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
