# T3 cold start -- FINDINGS ONLY

> ## NOTHING HERE IS IMPLEMENTED, RULED OR RE-RATIFIED
>
> No runtime, test, tool or workflow file was changed: this document is the only file dispatch
> **000333** (REL9) adds. `SLO-BASELINES.md`, `PROGRAM.md` and the T3 target are untouched, and **the T3
> verdicts of record stand as recorded** -- MISSED at v1.33.0 and MISSED at v1.36.0. Section 4 **ranks**
> fix candidates and says how a quiet-host freeze would prove each one; choosing one, or none, is Mike
> Andersen's. Section 5 sets out the options for ruling **R12**; R12 is Mike Andersen's, and nothing here
> decides it.
>
> The code is traced at commit `ea2c515`, the base this document is added to. `scripts/` and
> `.claude-plugin/` there are byte-identical to the same folders at `51724d7`, the commit the v1.36.0
> freeze measured, so the code traced is the code that produced the v1.36.0 evidence. Every file and line
> this document cites is listed in section 1.5 and checked at the head by the leg's check G3; every
> figure in sections 2 and 5 is recomputed from the JSON file it names by the leg's check G2. No daemon,
> analyzer or timing run was made for it: the host it was written on was not quiet.

## Findings in brief

- **Two mechanisms produce every NOT-checked cold-start edit on record at v1.36.0, on both hosts.** On
  the small file the daemon refuses a request it reads before PSES has answered `initialize` (the
  readiness gate, section 1.2 A). On the large file the first analysis runs past the client's own 5000 ms
  cap and the client gives up first (the cap race, section 1.2 B). The per-edit records carry a signature
  for each, and every NOT-checked edit with a per-edit record carries one of the two (section 2.5).
- **A second NOT-checked edit is a second refusal by the readiness gate.** The harness sends edits back to
  back and a refused edit comes back in about one hook start-up, so the count in a session is set by how
  long the daemon takes to turn ready after its pipe answers, measured in hook start-ups. On PowerShell 7
  the second edit usually found the daemon ready; on Windows PowerShell 5.1 it never did (section 2.6).
- **The 5.1 arm's hooks were not slower than PowerShell 7's.** Its refused edits came back as quickly or
  quicker, so the extra refusal comes from the daemon side turning ready later. The evidence cannot
  apportion that between PSES's own start under 5.1 and the daemon loop's lag, because the daemon's
  timeline was not kept (section 2.7).
- **Nothing on the cold-start path has changed since v1.33.0's C.** The gate, the initialization poll,
  the warm start's place in the loop, the accept wait and every cap are present unchanged at `6ab2d24`
  (section 3).
- **The ranked fix is to hold the first request instead of refusing it** (section 4, candidate 1), with
  a client-side re-ask as the alternative. Either can reach T3 MET on both hosts as T3 is measured, if
  the held edit still fits the client's cap. The evidence cannot show that it does; a quiet-host freeze
  that keeps the daemon logs can.
- **For R12:** at `51724d7` the PowerShell 7 sample of record reads MISSED on the ratified basis, and the
  three PowerShell 7 samples together read MISSED on a basis of 45 sessions; a single sample could have
  read either way (section 5.3). Section 5.4 sets out what a sample of each size can say, and section 5.5
  lists the options without choosing.

## 1. The mechanism, traced in code

### 1.1 How a cold-start edit reaches the daemon

1. **The session starts.** Claude Code runs the SessionStart hook `scripts/session-start.ps1`
   (`.claude-plugin/plugin.json:162`). It runs `ensure-pses.ps1` and `ensure-pssa.ps1` one after the
   other as child processes (`scripts/session-start.ps1:237`), launches the daemon detached
   (`scripts/session-start.ps1:299`) and exits. Nothing in the hook waits for the daemon.
2. **The daemon comes up pipe-first.** `scripts/pses-daemon.ps1` loads its libraries
   (`scripts/pses-daemon.ps1:104`), starts in state `'initializing'` (`scripts/pses-daemon.ps1:217`),
   creates its pipe (`scripts/pses-daemon.ps1:2203`), which has exactly one instance
   (`scripts/lib/lsp-common.ps1:4708`), writes its session record, stamping `pluginVersion` as it does
   (`scripts/pses-daemon.ps1:2204`, `scripts/pses-daemon.ps1:2177`), and only then starts PSES
   (`scripts/pses-daemon.ps1:2207`, `scripts/pses-daemon.ps1:504`) and sends `initialize` without
   waiting for the answer (`scripts/pses-daemon.ps1:519`).
3. **The serve loop does one thing at a time.** On each pass, while PSES is initializing, the loop reads
   PSES's output for at most 80 ms (`scripts/pses-daemon.ps1:2249`, `scripts/pses-daemon.ps1:594`). When
   the answer to `initialize` is there and is not an error (`scripts/pses-daemon.ps1:600`), it sets the
   state to `'ready'` (`scripts/pses-daemon.ps1:537`) and runs the warm start
   (`scripts/pses-daemon.ps1:540`): one synthetic document, analyzed while the loop waits up to
   `MaxWaitMs` for its publication (`scripts/pses-daemon.ps1:570`). The loop then waits up to 500 ms for a
   client (`scripts/pses-daemon.ps1:2281`, `scripts/pses-daemon.ps1:2282`), reads its request line within
   5000 ms (`scripts/pses-daemon.ps1:2301`, `scripts/lib/lsp-common.ps1:4805`) and serves it before
   anything else happens. A `ping` is answered in every state (`scripts/pses-daemon.ps1:2484`); the
   harness's "segment A" is the time until a ping is first answered
   (`evidence/v1.36.0/harness/measure.ps1:261`).
4. **Each edit is a new hook process.** Claude Code runs `scripts/lsp-client.ps1` after Write, Edit or
   MultiEdit (`.claude-plugin/plugin.json:169`, `.claude-plugin/plugin.json:173`). The client parses the
   file in its own process first (`scripts/lsp-client.ps1:433`); a file that parses goes on to the daemon
   (`scripts/lsp-client.ps1:640`) under a hard cap of `TimeoutMs`, 5000 ms by default
   (`scripts/lsp-client.ps1:21`, `scripts/lsp-client.ps1:34`): at most two connect attempts of up to
   2000 ms each (`scripts/lsp-client.ps1:22`, `scripts/lsp-client.ps1:192`, `scripts/lsp-client.ps1:198`),
   then a read that waits only for what is left of the cap (`scripts/lsp-client.ps1:220`).

### 1.2 The two ways a cold-start edit comes back NOT checked

**A. The readiness gate -- the daemon refuses at once.** A diagnostics request the loop reads while the
state is not `'ready'` is answered immediately with `status = 'incomplete'`, `path = 'daemon-incomplete'`
and `analysisMs = 0` (`scripts/pses-daemon.ps1:1760`, `scripts/pses-daemon.ps1:1762`,
`scripts/pses-daemon.ps1:1763`). The client reads the status (`scripts/lsp-client.ps1:819`) and renders
the banner (`scripts/lsp-client.ps1:886`; its words, `scripts/lib/lsp-common.ps1:5494`), and because the
daemon did answer, it writes a stats line whose `taken` is that path (`scripts/lsp-client.ps1:1066`;
stats are on in every harness run, `evidence/v1.36.0/harness/measure.ps1:83`).
Nothing waits: a refused edit costs the hook its own start-up and one pipe round trip.

**B. The cap race -- the client gives up first.** A request the loop reads once the state is `'ready'`
is analyzed: a debounce (`scripts/pses-daemon.ps1:1812`; `DebounceMs` 150, `scripts/pses-daemon.ps1:31`),
then a wait for PSES's publication and a quiet window after it (`SettleMs` 600,
`scripts/pses-daemon.ps1:28`), capped at `MaxWaitMs` 5000 (`scripts/pses-daemon.ps1:1847`,
`scripts/pses-daemon.ps1:33`). A pass with no publication by then is `'incomplete'`
(`scripts/pses-daemon.ps1:1857`, `scripts/pses-daemon.ps1:1885`, `scripts/lib/lsp-common.ps1:5455`). But
the client's cap is the same 5000 ms and started earlier, before its connect, so a pass that runs near the
daemon's cap is lost at the client first: the read gives up (`scripts/lsp-client.ps1:220`), the pipe is
still there (`scripts/lsp-client.ps1:664`), and the client writes the same banner itself
(`scripts/lsp-client.ps1:673`) -- with no stats line, because no answer came.

Both carry the words "NOT checked", which is what the harness counts
(`evidence/v1.36.0/harness/measure.ps1:300`, `evidence/v1.36.0/harness/measure.ps1:299`). The harness
also records how many stats lines each edit added (`evidence/v1.36.0/harness/measure.ps1:298`), and that
field, with `analysisMs`, is what tells the two apart in the evidence (section 2.5).

### 1.3 Every wait, bound and fallback on the path

| Where | What it waits for | Bound | When the bound is reached | Cited |
|---|---|---|---|---|
| daemon, start | PSES's answer to `initialize` | `InitTimeoutMs` 30000 ms | permanent `'unavailable'` | `scripts/pses-daemon.ps1:75` |
| daemon loop, each pass while initializing | PSES's output | 80 ms | the pass goes on | `scripts/pses-daemon.ps1:594` |
| daemon loop, right after `'ready'` | the warm start's publication | `MaxWaitMs` 5000 ms | result discarded; the pass goes on | `scripts/pses-daemon.ps1:570` |
| daemon loop, accept | a client connection | 500 ms | next pass | `scripts/pses-daemon.ps1:2282` |
| daemon, request line | the client's one line | 5000 ms | client disconnected | `scripts/lib/lsp-common.ps1:4805` |
| daemon, not ready | nothing: refused at once | none | `'incomplete'` (A) | `scripts/pses-daemon.ps1:1760` |
| daemon, debounce | later edits to fold in | `DebounceMs` 150 ms | the pass starts | `scripts/pses-daemon.ps1:1812` |
| daemon, settle | a publication, then 600 ms quiet | `MaxWaitMs` 5000 ms | `'incomplete'` | `scripts/pses-daemon.ps1:1847` |
| client, connect | the pipe's one instance | two attempts of 2000 ms, within the cap | no answer | `scripts/lsp-client.ps1:192` |
| client, read | the daemon's answer | what is left of the 5000 ms cap | no answer | `scripts/lsp-client.ps1:220` |
| client, no answer | is the pipe there? | none | banner (B); no pipe: the relaunch path | `scripts/lsp-client.ps1:664` |

### 1.4 Why a second NOT-checked edit happens

The number of NOT-checked edits in a session is not a property of any one edit. It is how many edits the
daemon reads before it turns ready (mechanism A), plus any that lose the cap race (B).

- **The harness sends edits back to back.** After the pipe first answers a ping, it runs one hook at a
  time, each as soon as the last exits, until one comes back checked
  (`evidence/v1.36.0/harness/measure.ps1:446`, `evidence/v1.36.0/harness/measure.ps1:451`), with a fresh
  line in the file each time so that no edit is a cache hit (`evidence/v1.36.0/harness/measure.ps1:283`).
- **A refused edit is quick, so the next one arrives early.** A refusal costs one hook start-up and one
  round trip (A above). The second edit is therefore read about one hook start-up after the first, and it
  is refused exactly when the daemon has not turned ready by then.
- **The loop notices readiness only between requests.** It reads PSES's output for at most 80 ms per pass
  (`scripts/pses-daemon.ps1:594`) and then waits up to 500 ms for a client
  (`scripts/pses-daemon.ps1:2282`). A request accepted during that wait is answered with the state as it
  stood before the wait (`scripts/pses-daemon.ps1:1760`), even if PSES answered `initialize` meanwhile. So
  the daemon can refuse for up to one pass longer than PSES itself needs.
- **What decides it is not recorded.** When PSES answered `initialize`, and when the loop read the answer,
  are in each session's daemon log, which the evidence does not hold (section 2.7). The evidence shows the
  outcome only: on PowerShell 7 the second request usually found the daemon ready, and on Windows
  PowerShell 5.1 it never did (section 2.6).
- **The warm start delays the first checked edit; it does not refuse one.** It runs inside the loop right
  after `'ready'` (`scripts/pses-daemon.ps1:540`), so the first request after readiness waits for it. No
  NOT-checked edit on record has the cap race's signature on the small file (section 2.5).
- **The large file never meets the gate in the evidence.** Its client spends longer before it asks: it
  parses a far larger file in its own process (`scripts/lsp-client.ps1:433`). The records are consistent
  with its first request arriving after the daemon is ready; its first analysis then runs past the cap
  (B), once per session (section 2.5). That is an inference from the records, not a recorded time.

### 1.5 Citation table

Every `file:line` above and below is a row here. G3 checks each row at the head: the file exists, the
line exists, and it contains the literal text in the third column. The last column says whether the same
text is in the same file at `6ab2d24`, the v1.33.0 release commit; `n/a` marks evidence and maintainer
files, which are not part of the shipped path.

| Id | File:line | Literal text on that line | At `6ab2d24` |
|---|---|---|---|
| C01 | `.claude-plugin/plugin.json:162` | `scripts/session-start.ps1` | yes |
| C02 | `.claude-plugin/plugin.json:169` | `"matcher": "Write` | yes |
| C03 | `.claude-plugin/plugin.json:173` | `scripts/lsp-client.ps1` | yes |
| C04 | `scripts/session-start.ps1:237` | `foreach ($step in @('ensure-pses.ps1', 'ensure-pssa.ps1'))` | yes |
| C05 | `scripts/session-start.ps1:299` | `$launched = Start-PsesDaemonDetached` | yes |
| C06 | `scripts/pses-daemon.ps1:104` | `. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')` | yes |
| C07 | `scripts/pses-daemon.ps1:217` | `$script:psesState     = 'initializing'` | yes |
| C08 | `scripts/pses-daemon.ps1:2203` | `$server = New-DaemonPipeServer -PipeName $pipeName` | yes |
| C09 | `scripts/pses-daemon.ps1:2204` | `Write-SessionFile $pipeName 'starting'` | yes |
| C10 | `scripts/pses-daemon.ps1:2177` | `pluginVersion = (Get-PluginVersion)` | yes |
| C11 | `scripts/pses-daemon.ps1:2207` | `if (-not (Start-PsesProcess)) {` | yes |
| C12 | `scripts/pses-daemon.ps1:504` | `$script:proc = [System.Diagnostics.Process]::Start($psi)` | yes |
| C13 | `scripts/pses-daemon.ps1:519` | `jsonrpc = '2.0'; id = 1; method = 'initialize'` | yes |
| C14 | `scripts/pses-daemon.ps1:2249` | `if ($script:psesState -eq 'initializing') { Complete-PsesInit }` | yes |
| C15 | `scripts/pses-daemon.ps1:594` | `Invoke-LspPump -Until { $script:respSeen.ContainsKey('1') } -MaxMs 80` | yes |
| C16 | `scripts/pses-daemon.ps1:600` | `if (-not $script:respError.ContainsKey('1')) { Complete-PsesReady; return }` | no |
| C17 | `scripts/pses-daemon.ps1:537` | `$script:psesState = 'ready'` | yes |
| C18 | `scripts/pses-daemon.ps1:540` | `Invoke-WarmStart` | yes |
| C19 | `scripts/pses-daemon.ps1:570` | `Invoke-LspPump -Until { $script:diag.ContainsKey($warmKey) } -MaxMs $MaxWaitMs` | yes |
| C20 | `scripts/pses-daemon.ps1:2281` | `$connectTask = $server.WaitForConnectionAsync()` | yes |
| C21 | `scripts/pses-daemon.ps1:2282` | `$connected = $connectTask.Wait(500)` | yes |
| C22 | `scripts/pses-daemon.ps1:2301` | `$read = Read-BoundedRequestLine` | no |
| C23 | `scripts/lib/lsp-common.ps1:4805` | `return 5000` | no |
| C24 | `scripts/pses-daemon.ps1:2484` | `'ping' {` | yes |
| C25 | `scripts/pses-daemon.ps1:1760` | `if ($script:psesState -ne 'ready' -or -not (Test-PsesAlive)) {` | yes |
| C26 | `scripts/pses-daemon.ps1:1762` | `status = 'incomplete'` | yes |
| C27 | `scripts/pses-daemon.ps1:1763` | `path = 'daemon-incomplete'; analysisMs = 0` | yes |
| C28 | `scripts/pses-daemon.ps1:1812` | `Invoke-LspPump -Until { $false } -MaxMs $DebounceMs` | yes |
| C29 | `scripts/pses-daemon.ps1:1847` | `} -MaxMs $MaxWaitMs` | yes |
| C30 | `scripts/pses-daemon.ps1:1857` | `$settled = ($null -ne $entry)` | yes |
| C31 | `scripts/pses-daemon.ps1:1885` | `$status = Resolve-AnalysisStatus -Settled $settled` | yes |
| C32 | `scripts/lib/lsp-common.ps1:5455` | `if (-not $Settled) { return 'incomplete' }` | yes |
| C33 | `scripts/pses-daemon.ps1:28` | `[int] $SettleMs = 600` | yes |
| C34 | `scripts/pses-daemon.ps1:31` | `[int] $DebounceMs = 150` | yes |
| C35 | `scripts/pses-daemon.ps1:33` | `[int] $MaxWaitMs = 5000` | yes |
| C36 | `scripts/pses-daemon.ps1:75` | `[int] $InitTimeoutMs = 30000` | yes |
| C37 | `scripts/lib/lsp-common.ps1:4708` | `$PipeName, [System.IO.Pipes.PipeDirection]::InOut, 1,` | yes |
| C38 | `scripts/lsp-client.ps1:21` | `[int] $TimeoutMs = 5000` | yes |
| C39 | `scripts/lsp-client.ps1:22` | `[int] $ConnectTimeoutMs = 2000` | yes |
| C40 | `scripts/lsp-client.ps1:34` | `$HardCapMs = $TimeoutMs` | yes |
| C41 | `scripts/lsp-client.ps1:192` | `while ($attempts -lt 2 -and -not $connected) {` | yes |
| C42 | `scripts/lsp-client.ps1:198` | `$client.Connect([Math]::Min($connectMs, $remaining))` | yes |
| C43 | `scripts/lsp-client.ps1:220` | `Write-CLog 'response timed out (hard cap)'; return $null` | yes |
| C44 | `scripts/lsp-client.ps1:433` | `[System.Management.Automation.Language.Parser]::ParseFile($path` | yes |
| C45 | `scripts/lsp-client.ps1:640` | `$resp = Get-Diagnostics $pipeName $path $ConnectTimeoutMs $HardCapMs` | yes |
| C46 | `scripts/lsp-client.ps1:664` | `if (Test-DaemonPipePresent -PipeName $pipeName) {` | yes |
| C47 | `scripts/lsp-client.ps1:673` | `Write-HookContext (Get-DiagnosticsStatusBanner 'incomplete' $path)` | yes |
| C48 | `scripts/lsp-client.ps1:819` | `$status = [string](Get-Prop $resp 'status')` | yes |
| C49 | `scripts/lsp-client.ps1:886` | `} elseif ($status -eq 'incomplete' -or $status -eq 'unavailable') {` | yes |
| C50 | `scripts/lsp-client.ps1:1066` | `taken = [string](Get-Prop $resp 'path')` | yes |
| C51 | `scripts/lib/lsp-common.ps1:5494` | `analysis did not complete -- this edit was NOT checked.` | yes |
| C52 | `scripts/lsp-client.ps1:686` | `Start-Sleep -Milliseconds 250` | yes |
| C53 | `scripts/lsp-client.ps1:166` | `THE REQUEST LINE IS BUILT BEFORE CONNECTING` | no |
| C54 | `scripts/pses-daemon.ps1:484` | `if (Test-WindowsPowerShellHost -HostExe $hostExe) { $childModulePath = Get-WindowsPowerShellModulePath` | no |
| H01 | `evidence/v1.36.0/harness/measure.ps1:66` | `$psi.FileName = $HostExe` | n/a |
| H02 | `evidence/v1.36.0/harness/measure.ps1:261` | `$ping = Invoke-DaemonAction -SessionId $Sid -Action 'ping' -ConnectMs 300` | n/a |
| H03 | `evidence/v1.36.0/harness/measure.ps1:298` | `StatsDelta  = ($after - $before)` | n/a |
| H04 | `evidence/v1.36.0/harness/measure.ps1:299` | `Checked     = (($after -gt $before) -and ($banner -notmatch 'NOT checked'))` | n/a |
| H05 | `evidence/v1.36.0/harness/measure.ps1:300` | `NotChecked  = ($banner -match 'NOT checked')` | n/a |
| H06 | `evidence/v1.36.0/harness/measure.ps1:446` | `while ($edits -lt 15) {` | n/a |
| H07 | `evidence/v1.36.0/harness/measure.ps1:451` | `if ($e.Checked) { $coldMs = [int]$sw.ElapsedMilliseconds; break }` | n/a |
| H08 | `evidence/v1.36.0/harness/measure.ps1:579` | `-Nonce $k -CapMs 40000` | n/a |
| H09 | `evidence/v1.36.0/harness/measure.ps1:604` | `'analysis did not settle'` | n/a |
| H10 | `evidence/v1.33.0/harness/measure.ps1:49` | `$psi.FileName = 'pwsh'` | n/a |
| H11 | `evidence/v1.36.0/harness/measure.ps1:283` | `nonce " + $Nonce` | n/a |
| H12 | `evidence/v1.36.0/harness/measure.ps1:578` | `for ($k = 1; $k -le $Cap; $k++) {` | n/a |
| H13 | `evidence/v1.36.0/harness/measure.ps1:83` | `$psi.EnvironmentVariables['CLAUDE_PLUGIN_OPTION_enableStats'] = 'true'` | n/a |
| H14 | `evidence/v1.36.0/harness/measure.ps1:561` | `param([int] $Sessions = 5, [int] $Cap = 15)` | n/a |
| T01 | `tools/freeze/t3-quiet-rerun.ps1:264` | `-Block $b.name -Base $Base -Commit $Commit -Tree $Tree -RunTag $RunTag` | n/a |
| T02 | `tools/freeze/run-quant.ps1:53` | `-Block $b.name -Commit $Commit -Tree $Tree -RunTag $RunTag` | n/a |
| T03 | `tools/freeze/runner/Run-REL6-Freeze-v2.ps1:465` | `'-HostExe', 'powershell'` | n/a |
| T04 | `tools/freeze/measure.ps1:39` | `[string] $KeepLogs = ''` | n/a |
| T05 | `tools/freeze/measure.ps1:228` | `if ([string]::IsNullOrWhiteSpace($KeepLogs)) { return }` | n/a |
| T06 | `tools/freeze/t3-quiet-rerun.ps1:49` | `[int] $MaxCpuMedian = 35` | n/a |
| T07 | `tools/freeze/slo-report.ps1:77` | `$t1Pass = ($t1Pct -ge 99.0)` | n/a |
| T08 | `tools/freeze/slo-report.ps1:85` | `@{ block = 'm4b (large, converged)';` | n/a |
| T09 | `tools/freeze/slo-report.ps1:88` | `$t2Pass = ($t2Max -lt 10000)` | n/a |
| T10 | `tools/freeze/slo-report.ps1:99` | `$t3Pass  = ($t3Over.Count -eq 0)` | n/a |
| T11 | `tools/freeze/slo-report.ps1:104` | `$t4Pass = ([int]$m4b.converged -eq @($m4b.per_session).Count` | n/a |
| T12 | `tools/freeze/slo-report.ps1:115` | `$t5Pass   = ($t5Peak -lt 512)` | n/a |
| T13 | `tools/freeze/slo-report.ps1:125` | `$t6Pass = ($wallDrift -le 0` | n/a |
| T14 | `tools/freeze/measure.ps1:666` | `'m2'   { Invoke-M2   -Reps $(if ($N) { $N } else { 10 })` | n/a |
| T15 | `tools/freeze/measure.ps1:668` | `'m4b'  { Invoke-M4b  -Sessions $(if ($N) { $N } else { 5 })` | n/a |

## 2. What the evidence shows

Every figure in this section is computed from the JSON file it names by check G2 (paths are under
`evidence/`); no figure is typed. An "edit" is one run of the PostToolUse hook; its "wall" is that hook
process, start to exit, as the harness timed it. A session is "over one" when more than one of its edits
came back NOT checked.

### 2.1 The samples

| Sample | `host` in the file | Commit | Files | Sessions (small + large) | Over one | Per-edit record |
|---|---|---|---|---|---|---|
| v1.33.0 quiet re-run | not in the file | `6ab2d24` | `v1.33.0/results/t3-rerun-m2.json`, `t3-rerun-m4b.json` | 10 + 5 | 1 | no |
| v1.33.0 loaded reading | not in the file | `6ab2d24` | `v1.33.0/results/m2.json`, `m4b.json` | 10 + 5 | 6 | no |
| v1.36.0 10:54 | pwsh 7.6.11 | `51724d7` | `v1.36.0/results/t3-rerun-m2.json`, `t3-rerun-m4b.json` | 10 + 5 | 1 | yes |
| v1.36.0 10:38 | pwsh 7.6.11 | `51724d7` | `v1.36.0/results/t3-sample1-1038/m2.json`, `m4b.json` | 10 + 5 | 1 | yes |
| v1.36.0 run-quant | pwsh 7.6.11 | `51724d7` | `v1.36.0/results/m2.json`, `m4b.json` | 10 + 5 | 0 | yes |
| v1.36.0 5.1 arm | powershell 5.1.26100.10248 | `51724d7` | `v1.36.0/results/ps51-m2.json`, `ps51-m4b.json` | 10 + 5 | 10 | yes |

The raw files agree with the verdict files rendered from them: `v1.33.0/results/t3-quiet-rerun.json`,
`v1.36.0/results/t3-quiet-rerun.json`, `v1.36.0/results/t3-sample1-1038/t3-render.json` and
`v1.36.0/results/t3-ps51.json` list the same per-session counts, and the v1.33.0 verdict file's loaded
count is the loaded reading's own (G2 fails on any disagreement). The v1.33.0 files do not name a host;
that harness started every hook with `pwsh` (`evidence/v1.33.0/harness/measure.ps1:49`). The v1.36.0
harness started every hook with the host it was given (`evidence/v1.36.0/harness/measure.ps1:66`), and
the 5.1 arm gave it `powershell` (`tools/freeze/runner/Run-REL6-Freeze-v2.ps1:465`).

### 2.2 Every NOT-checked edit at v1.36.0 -- small file

Read each cell `eN W (s, a)` as: edit N, wall W ms, stats lines added s, `analysisMs` a. The first checked
edit is `eN W (a)`. Files: `v1.36.0/results/t3-rerun-m2.json` (10:54), `t3-sample1-1038/m2.json`
(10:38), `m2.json` (run-quant) and `ps51-m2.json` (5.1 arm), each from its `sessions[]` and their
`editDetail`.

| Sample | Session | Ping answered, ms from start (`segAMs`) | NOT-checked edits | First checked edit | First checked, ms from start (`coldMs`) |
|---|---|---|---|---|---|
| v1.36.0 10:54 | 1 | 3114 | e1 1095 (1, 0) | e2 3786 (1405) | 8044 |
| v1.36.0 10:54 | 2 | 2742 | e1 1051 (1, 0) | e2 3734 (1414) | 7544 |
| v1.36.0 10:54 | 3 | 2767 | e1 1061 (1, 0) | e2 3896 (1427) | 7732 |
| v1.36.0 10:54 | 4 | 3413 | e1 1335 (1, 0) | e2 3972 (1428) | 8729 |
| v1.36.0 10:54 | 5 | 3309 | e1 1248 (1, 0); e2 1161 (1, 0) | e3 3266 (1434) | 8996 |
| v1.36.0 10:54 | 6 | 3168 | e1 1276 (1, 0) | e2 4224 (1412) | 8676 |
| v1.36.0 10:54 | 7 | 3054 | e1 1258 (1, 0) | e2 3819 (1404) | 8157 |
| v1.36.0 10:54 | 8 | 3174 | e1 1255 (1, 0) | e2 3924 (1404) | 8361 |
| v1.36.0 10:54 | 9 | 3277 | e1 1298 (1, 0) | e2 3867 (1419) | 8448 |
| v1.36.0 10:54 | 10 | 2694 | e1 1089 (1, 0) | e2 3780 (1446) | 7570 |
| v1.36.0 10:38 | 1 | 4909 | e1 1692 (1, 0); e2 1313 (1, 0) | e3 4117 (1416) | 12115 |
| v1.36.0 10:38 | 2 | 3370 | e1 1295 (1, 0) | e2 3940 (1434) | 8613 |
| v1.36.0 10:38 | 3 | 3248 | e1 1260 (1, 0) | e2 4473 (1434) | 8990 |
| v1.36.0 10:38 | 4 | 3322 | e1 1183 (1, 0) | e2 3832 (1438) | 8346 |
| v1.36.0 10:38 | 5 | 3059 | e1 1214 (1, 0) | e2 3768 (1426) | 8050 |
| v1.36.0 10:38 | 6 | 3055 | e1 1204 (1, 0) | e2 3913 (1418) | 8179 |
| v1.36.0 10:38 | 7 | 3048 | e1 1213 (1, 0) | e2 3798 (1438) | 8081 |
| v1.36.0 10:38 | 8 | 2971 | e1 1195 (1, 0) | e2 3879 (1432) | 8053 |
| v1.36.0 10:38 | 9 | 3081 | e1 1239 (1, 0) | e2 3912 (1403) | 8239 |
| v1.36.0 10:38 | 10 | 3132 | e1 1243 (1, 0) | e2 3840 (1396) | 8223 |
| v1.36.0 run-quant | 1 | 2843 | e1 1032 (1, 0) | e2 3733 (1423) | 7656 |
| v1.36.0 run-quant | 2 | 2756 | e1 1054 (1, 0) | e2 3775 (1425) | 7600 |
| v1.36.0 run-quant | 3 | 2737 | e1 995 (1, 0) | e2 3698 (1408) | 7438 |
| v1.36.0 run-quant | 4 | 2697 | e1 1004 (1, 0) | e2 3738 (1417) | 7445 |
| v1.36.0 run-quant | 5 | 2807 | e1 1034 (1, 0) | e2 3719 (1435) | 7568 |
| v1.36.0 run-quant | 6 | 2685 | e1 1025 (1, 0) | e2 3748 (1418) | 7465 |
| v1.36.0 run-quant | 7 | 2707 | e1 1000 (1, 0) | e2 3771 (1420) | 7501 |
| v1.36.0 run-quant | 8 | 2723 | e1 1079 (1, 0) | e2 3749 (1423) | 7559 |
| v1.36.0 run-quant | 9 | 2695 | e1 1008 (1, 0) | e2 3742 (1413) | 7451 |
| v1.36.0 run-quant | 10 | 2736 | e1 1084 (1, 0) | e2 3715 (1422) | 7541 |
| v1.36.0 5.1 arm | 1 | 3033 | e1 1078 (1, 0); e2 941 (1, 0) | e3 4331 (1446) | 9452 |
| v1.36.0 5.1 arm | 2 | 2681 | e1 1097 (1, 0); e2 964 (1, 0) | e3 4133 (1413) | 8890 |
| v1.36.0 5.1 arm | 3 | 2804 | e1 1127 (1, 0); e2 955 (1, 0) | e3 4121 (1423) | 9020 |
| v1.36.0 5.1 arm | 4 | 2704 | e1 1120 (1, 0); e2 969 (1, 0) | e3 4095 (1419) | 8903 |
| v1.36.0 5.1 arm | 5 | 2711 | e1 1105 (1, 0); e2 963 (1, 0) | e3 4192 (1451) | 8985 |
| v1.36.0 5.1 arm | 6 | 2703 | e1 1079 (1, 0); e2 943 (1, 0) | e3 4114 (1397) | 8852 |
| v1.36.0 5.1 arm | 7 | 2739 | e1 1092 (1, 0); e2 945 (1, 0) | e3 4111 (1416) | 8904 |
| v1.36.0 5.1 arm | 8 | 2702 | e1 1102 (1, 0); e2 986 (1, 0) | e3 4080 (1398) | 8885 |
| v1.36.0 5.1 arm | 9 | 2717 | e1 1124 (1, 0); e2 958 (1, 0) | e3 4175 (1451) | 8989 |
| v1.36.0 5.1 arm | 10 | 2713 | e1 1106 (1, 0); e2 956 (1, 0) | e3 4103 (1404) | 8897 |

### 2.3 Every NOT-checked edit at v1.36.0 -- large file

Same cell notation. Files: `v1.36.0/results/t3-rerun-m4b.json`, `t3-sample1-1038/m4b.json`, `m4b.json`
and `ps51-m4b.json`, each from `per_session[]`. "Not settled" counts the daemon log's `analysis did not
settle` lines for the session, which the harness read before deleting the log
(`evidence/v1.36.0/harness/measure.ps1:604`). Every large-file session ran the same fixed number of edits
whatever their answers (`evidence/v1.36.0/harness/measure.ps1:561`,
`evidence/v1.36.0/harness/measure.ps1:578`), each with a cap of its own far above the client's
(`evidence/v1.36.0/harness/measure.ps1:579`); only the NOT-checked ones and the first checked one are
shown.

| Sample | Session | Ping answered, ms from start | NOT-checked edits | First checked edit | Not settled | First checked, ms from start (`convergeMs`) |
|---|---|---|---|---|---|---|
| v1.36.0 10:54 | 1 | 2816 | e1 7815 (0, 0) | e2 5387 (1864) | 1 | 16097 |
| v1.36.0 10:54 | 2 | 2719 | e1 7785 (0, 0) | e2 5422 (1858) | 1 | 15959 |
| v1.36.0 10:54 | 3 | 2727 | e1 7712 (0, 0) | e2 5794 (1880) | 1 | 16265 |
| v1.36.0 10:54 | 4 | 2760 | e1 8288 (0, 0) | e2 5746 (1941) | 1 | 16822 |
| v1.36.0 10:54 | 5 | 2692 | e1 8040 (0, 0) | e2 5699 (1868) | 1 | 16464 |
| v1.36.0 10:38 | 1 | 3147 | e1 8383 (0, 0) | e2 5955 (1957) | 1 | 17587 |
| v1.36.0 10:38 | 2 | 3148 | e1 8691 (0, 0) | e2 4941 (738) | 1 | 16815 |
| v1.36.0 10:38 | 3 | 3161 | e1 8467 (0, 0) | e2 5910 (1978) | 1 | 17574 |
| v1.36.0 10:38 | 4 | 3086 | e1 8848 (0, 0) | e2 5880 (1977) | 1 | 17858 |
| v1.36.0 10:38 | 5 | 2951 | e1 8253 (0, 0) | e2 6240 (2002) | 1 | 17473 |
| v1.36.0 run-quant | 1 | 3321 | e1 8561 (0, 0) | e2 6708 (2118) | 1 | 18690 |
| v1.36.0 run-quant | 2 | 2671 | e1 7887 (0, 0) | e2 5379 (1955) | 1 | 15968 |
| v1.36.0 run-quant | 3 | 2700 | e1 7786 (0, 0) | e2 5430 (1876) | 1 | 15946 |
| v1.36.0 run-quant | 4 | 2702 | e1 8099 (0, 0) | e2 4160 (740) | 1 | 14993 |
| v1.36.0 run-quant | 5 | 2719 | e1 7912 (0, 0) | e2 5224 (1847) | 1 | 15885 |
| v1.36.0 5.1 arm | 1 | 3188 | e1 8766 (0, 0) | e2 6648 (2101) | 1 | 18678 |
| v1.36.0 5.1 arm | 2 | 2822 | e1 8034 (0, 0) | e2 5450 (1820) | 1 | 16338 |
| v1.36.0 5.1 arm | 3 | 2703 | e1 8061 (0, 0) | e2 5405 (1788) | 1 | 16191 |
| v1.36.0 5.1 arm | 4 | 2696 | e1 7935 (0, 0) | e2 5303 (1820) | 1 | 15958 |
| v1.36.0 5.1 arm | 5 | 2802 | e1 8047 (0, 0) | e2 5279 (1763) | 1 | 16149 |

The large file is `scripts/lib/lsp-common.ps1` of the tree measured, and it grew between the releases:

| Sample | Fixture | File |
|---|---|---|
| v1.33.0 quiet re-run | 263073 bytes, 4595 lines | `v1.33.0/results/t3-rerun-m4b.json` |
| v1.36.0 10:54 | 485868 bytes, 7958 lines | `v1.36.0/results/t3-rerun-m4b.json` |

### 2.4 v1.33.0 -- sessions only, no per-edit record

**The per-edit timing of the NOT-checked edits at v1.33.0 is not in the evidence.**
`evidence/v1.33.0/results/t3-rerun-m2.json`, `t3-rerun-m4b.json`, `m2.json` and `m4b.json` record each
session, not each edit (the per-edit record, `editDetail`, was first kept at v1.36.0; section 2.1). What
they do hold, for every session (files as in section 2.1; the last column is the daemon log's `settled=True`
and `analysis did not settle` counts, large file only):

| Sample | Fixture | Session | Ping answered, ms from start | First checked, ms from start | Edits to the first checked | NOT checked | Daemon passes settled / not settled |
|---|---|---|---|---|---|---|---|
| v1.33.0 quiet re-run | small | 1 | 2848 | 7953 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 2 | 2375 | 7237 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 3 | 2459 | 7039 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 4 | 2430 | 7014 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 5 | 2286 | 7777 | 3 | 2 | - |
| v1.33.0 quiet re-run | small | 6 | 2325 | 7147 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 7 | 2283 | 6901 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 8 | 2295 | 6865 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 9 | 2217 | 6759 | 2 | 1 | - |
| v1.33.0 quiet re-run | small | 10 | 2216 | 6719 | 2 | 1 | - |
| v1.33.0 quiet re-run | large | 1 | 2389 | 13667 | 2 | 1 | 15 / 0 of 15 edits |
| v1.33.0 quiet re-run | large | 2 | 2407 | 13926 | 2 | 1 | 15 / 0 of 15 edits |
| v1.33.0 quiet re-run | large | 3 | 2226 | 13310 | 2 | 1 | 15 / 0 of 15 edits |
| v1.33.0 quiet re-run | large | 4 | 2504 | 13630 | 2 | 1 | 14 / 1 of 15 edits |
| v1.33.0 quiet re-run | large | 5 | 2412 | 14260 | 2 | 1 | 14 / 1 of 15 edits |
| v1.33.0 loaded reading | small | 1 | 8307 | 17656 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 2 | 7632 | 17164 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 3 | 7809 | 17474 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 4 | 7607 | 16735 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 5 | 7968 | 19356 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 6 | 7349 | 16167 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 7 | 5887 | 15561 | 3 | 2 | - |
| v1.33.0 loaded reading | small | 8 | 9406 | 20056 | 2 | 1 | - |
| v1.33.0 loaded reading | small | 9 | 15931 | 28925 | 3 | 2 | - |
| v1.33.0 loaded reading | small | 10 | 8773 | 20650 | 3 | 2 | - |
| v1.33.0 loaded reading | large | 1 | 7634 | 27578 | 2 | 1 | 14 / 1 of 15 edits |
| v1.33.0 loaded reading | large | 2 | 6545 | 32947 | 3 | 2 | 13 / 1 of 15 edits |
| v1.33.0 loaded reading | large | 3 | 10218 | 32020 | 2 | 1 | 14 / 1 of 15 edits |
| v1.33.0 loaded reading | large | 4 | 7123 | 32901 | 3 | 2 | 13 / 1 of 15 edits |
| v1.33.0 loaded reading | large | 5 | 7086 | 32978 | 3 | 2 | 13 / 1 of 15 edits |

Two things follow from these rows without a per-edit record. In some of the quiet re-run's large-file
sessions the daemon logged a settled pass for every edit, and still one edit came back NOT checked: that
edit's pass finished inside the daemon's cap but after the client's, which is the cap race (B) seen from
the daemon's side. And in the loaded reading's large-file sessions over one, the daemon logged one
pass fewer than the session had edits: one edit left no pass at all, which is what a refusal by the gate
(A) leaves -- an inference, as no per-edit record exists to confirm it.

### 2.5 Two signatures, and every NOT-checked edit has one

Mechanism A leaves a stats line (the daemon answered, `scripts/lsp-client.ps1:1066`) with a zero
`analysisMs` (`scripts/pses-daemon.ps1:1763`). No other answer fits, in a session whose file changes on
every edit and which later checks one: a pass that did not settle reports the time it waited; a cache
hit, which also reports zero, cannot happen when every edit changes the file; and `'unavailable'` and
`'degraded'`, the other answers that carry the words, last for the daemon's whole life. Mechanism B
leaves no stats line, because the client got no answer, after a wall longer than the client's cap.
Counted over every NOT-checked edit at v1.36.0 (files as in sections 2.2 and 2.3):

| Sample | Small-file NOT-checked edits | of them: stats line added, zero `analysisMs` (wall range) | Large-file NOT-checked edits | of them: no stats line (wall range) | Neither signature |
|---|---|---|---|---|---|
| v1.36.0 10:54 | 11 | 11 (1051-1335 ms) | 5 | 5 (7712-8288 ms) | 0 |
| v1.36.0 10:38 | 11 | 11 (1183-1692 ms) | 5 | 5 (8253-8848 ms) | 0 |
| v1.36.0 run-quant | 10 | 10 (995-1084 ms) | 5 | 5 (7786-8561 ms) | 0 |
| v1.36.0 5.1 arm | 20 | 20 (941-1127 ms) | 5 | 5 (7935-8766 ms) | 0 |
| every NOT-checked edit precedes its session's first checked edit | yes, in all 60 sessions |

So, at v1.36.0: every small-file NOT-checked edit was a refusal by the readiness gate, on both hosts;
every large-file NOT-checked edit was a lost cap race, on both hosts; and no session was refused after
its first checked edit, so the cold-start clause holds everywhere.

### 2.6 The timing envelope, and why Windows PowerShell 5.1 misses on every small-file cold start

Small file, v1.36.0. "Begins after the ping" adds up the walls of the edits before the first checked one;
it leaves out the harness's own time between edits, shown in the last row. Files as in section 2.2.

| Small file | PowerShell 7, the three v1.36.0 samples | Windows PowerShell 5.1 arm |
|---|---|---|
| sessions with one NOT-checked edit / with two | 28 / 2 | 0 / 10 |
| ping answered (segA), sessions with one | 2685-3413 | - |
| ping answered (segA), sessions with two | 3309, 4909 | 2681-3033 |
| edit 1 wall (NOT checked), sessions with one | 995-1335 | - |
| edit 1 wall (NOT checked), sessions with two | 1248, 1692 | 1078-1127 |
| edit 2 wall when NOT checked | 1161, 1313 | 941-986 |
| first checked edit: its wall, sessions with one | 3698-4473 | - |
| first checked edit: its wall, sessions with two | 3266, 4117 | 4080-4331 |
| first checked edit begins after the ping (sum of earlier walls), sessions with one | 995-1335 | - |
| first checked edit begins after the ping (sum of earlier walls), sessions with two | 2409, 3005 | 2019-2089 |
| the harness's own time between edits (cold - segA - sum of walls) | 6-84 | 13-69 |

- **Windows PowerShell 5.1.** Its refusals took no longer than PowerShell 7's: its first-edit walls lie
  inside the PowerShell 7 range, and its second-edit walls below both PowerShell 7 second refusals (the
  "wall" rows). So its second edit reached the daemon at about the point after the ping where a
  PowerShell 7 second edit did. In every 5.1 session the daemon was still refusing then, and the first
  checked edit began later after the ping than in any PowerShell 7 session with one refusal (the "begins
  after the ping" rows). The daemon side turned ready later on 5.1, in every session; whether that is PSES
  starting under Windows PowerShell 5.1, the loop's lag, or both, is not recorded (section 2.7).
- **PowerShell 7.** The second edit found the daemon ready in all but the sessions over one. The two
  sessions over one sit as below against the sessions with one refusal (files as in section 2.2):

| Session with two refusals | Ping answered (ms) against the range of the sessions with one | First edit's wall (ms) against that range |
|---|---|---|
| v1.36.0 10:54 session 5 | 3309, inside | 1248, inside |
| v1.36.0 10:38 session 1 | 4909, above | 1692, above |

One of the two lies inside both ranges and the other above both. So no threshold on the recorded timings
separates them -- the same finding the 000275 survey made at v1.33.0 (its section 5) -- and a slow moment
on the host is not excluded as a cause of the other.

- **What the 5.1 arm measured.** It ran every hook under `powershell.exe`
  (`evidence/v1.36.0/harness/measure.ps1:66`). Claude Code starts every hook with `pwsh` whatever
  `ps_host` says (`.claude-plugin/plugin.json:162`, `.claude-plugin/plugin.json:173`); only the daemon and
  PSES run under the chosen host. So the arm's hooks are not the hooks a `ps_host` = `powershell` user
  runs. That changes the hook's start-up, and with it how early the second edit arrives; it does not change
  the daemon side, which is where the 5.1 difference shows.

### 2.7 What the evidence does not hold

| Missing | Count |
|---|---|
| session logs (`pses-daemon.log`, `lsp-client.log`, `stats.jsonl`) anywhere under `evidence/` | 0 |
| Windows PowerShell 5.1 T3 files (`ps51-*`) in `v1.33.0/results/` | 0 |
| v1.33.0 sessions without a per-edit record (`editDetail`) | 30 of 30 |

- **The daemon's own timeline.** When PSES answered `initialize`, when the loop read it, how long the warm
  start took and which path answered each edit are written to each session's `pses-daemon.log` and
  `stats.jsonl`. The harness copies them out only when given `-KeepLogs` (`tools/freeze/measure.ps1:39`,
  `tools/freeze/measure.ps1:228`), and no freeze step passes it (`tools/freeze/t3-quiet-rerun.ps1:264`,
  `tools/freeze/run-quant.ps1:53`, `tools/freeze/runner/Run-REL6-Freeze-v2.ps1:465`). So section 2.5
  classifies each edit from the fields the harness kept and from the code, not from the daemon's record,
  and section 1.4's account of why the second edit is refused cannot be timed from the evidence.
- **v1.33.0's per-edit record, and any 5.1 record at v1.33.0**, as the table above shows.

## 3. The 000275 survey: what it proposed, and what has changed since

The survey (`docs/roadmap-ii/T3-REGRESSION-SURVEY.md`, dispatch 000275, at v1.33.0's C `6ab2d24`) found
the v1.33.0 miss to be one session in its sample of record and could not tell a low-rate defect from an
unlucky draw at that sample size (its section 5). Its section 6 proposed four things:

| # | Proposed | Where it stands at the head |
|---|---|---|
| P1 | Re-run the small-file block on a genuinely quiet host, at least three blocks of ten, before any fix | **Taken in part by the v1.36.0 freeze**, at `51724d7`: three PowerShell 7 samples of 15, two with continuous load records that met the bar and one with block-boundary readings only (section 2.1; `SLO-BASELINES.md`, "Standing at v1.36.0"). Whether that meets R12's precondition is left to Mike Andersen there, and here. |
| P2 | Move `Get-PluginVersion` off the path before the pipe accepts | **Not taken.** The session record, with `pluginVersion`, is still written between the pipe and the PSES start (`scripts/pses-daemon.ps1:2204`, `scripts/pses-daemon.ps1:2177`, `scripts/pses-daemon.ps1:2207`). The survey framed it as recovering part of segment A, not as a fix for the miss. |
| P3 | Re-ratify T3's spread basis at N=45 | **Open as ruling R12** ("decide later", 2026-09-05; `PROGRAM.md`). Section 5. |
| P4 | Do nothing; record the miss as a single-sample event | **For v1.36.0 only**, Mike Andersen ruled "T3: measure at freeze, disclose" (2026-12-07) and recorded T3 as MISSED with every sample disclosed (2026-12-16, REL6E-R1). The v1.33.0 item, "T3 post-release miss", stays open in `PROGRAM.md`. |

**What has changed on the cold-start path since `6ab2d24`.** Read from the citation table's last column:

- **Unchanged:** the readiness gate (`scripts/pses-daemon.ps1:1760`, `scripts/pses-daemon.ps1:1763`), the
  80 ms initialization poll (`scripts/pses-daemon.ps1:594`), the warm start inside the loop
  (`scripts/pses-daemon.ps1:540`, `scripts/pses-daemon.ps1:570`), the 500 ms accept wait
  (`scripts/pses-daemon.ps1:2282`), the pipe-first order (`scripts/pses-daemon.ps1:2203`,
  `scripts/pses-daemon.ps1:2204`, `scripts/pses-daemon.ps1:2207`), the single pipe instance
  (`scripts/lib/lsp-common.ps1:4708`), and every cap: `SettleMs`, `DebounceMs`, `MaxWaitMs`,
  `InitTimeoutMs` (`scripts/pses-daemon.ps1:28`, `scripts/pses-daemon.ps1:31`,
  `scripts/pses-daemon.ps1:33`, `scripts/pses-daemon.ps1:75`) and the client's `TimeoutMs` and connect
  timeout (`scripts/lsp-client.ps1:21`, `scripts/lsp-client.ps1:22`).
- **Added since, none of it on the timing of readiness:** an `initialize` answered with an error is a
  failed start, not readiness (`scripts/pses-daemon.ps1:600`, dispatch 000315); the daemon bounds the
  request line it waits for (`scripts/pses-daemon.ps1:2301`, `scripts/lib/lsp-common.ps1:4805`, dispatch
  000316), and the client builds its request before it connects (`scripts/lsp-client.ps1:166`, the same
  dispatch); a Windows PowerShell 5.1 PSES starts with PowerShell 7's module folders taken out of its
  module path (`scripts/pses-daemon.ps1:484`, dispatch 000325).
- **Added and taken back out:** the ER3 settle rule (commit `e1dd636`, removed by `062a650`), so the settle
  wait is as it was.
- **The large file grew** by more than four fifths between the releases (section 2.3), and the cap race
  moved with it: at v1.33.0 the quiet re-run's lost pass sometimes still settled inside the daemon's cap;
  at v1.36.0 it never did (sections 2.3 and 2.4).
- **What the evidence gained:** the per-edit record (section 2.1), which is what lets section 2.5 tell the
  two mechanisms apart at all; and the 5.1 arm. What it still lacks is the daemon's timeline (section
  2.7).

## 4. Fix candidates, ranked

**What T3 MET on both hosts needs, read from section 2.** On the small file, the second refusal must go:
always on Windows PowerShell 5.1, sometimes on PowerShell 7. On the large file, the one lost cap race may
stay -- T3 allows one NOT-checked edit -- but no refusal may be added before it. A fix does not need to
make the first edit checked; it must make sure the second is.

Ranked by (1) whether the candidate can reach T3 MET on both hosts as T3 is measured, (2) its risk to T1,
T2, T4, T5 and T6, and (3) its size. T1 counts warm edits against the 5000 ms cap
(`tools/freeze/slo-report.ps1:77`); T2 counts warm blocks and the large file's checked edits
(`tools/freeze/slo-report.ps1:85`, `tools/freeze/slo-report.ps1:88`); T4 is large-file convergence
(`tools/freeze/slo-report.ps1:104`); T5 is memory (`tools/freeze/slo-report.ps1:115`); T6 is drift over
a long warm run (`tools/freeze/slo-report.ps1:125`). T3's own verdict is `tools/freeze/slo-report.ps1:99`.

### Candidate 1 (ranked first): hold the request instead of refusing it -- daemon

- **What it changes.** The not-ready branch of the daemon's `Get-Diagnostics`
  (`scripts/pses-daemon.ps1:1760`): while the state is `'initializing'`, keep reading PSES's output
  (`scripts/pses-daemon.ps1:594`) until `initialize` is answered or a budget runs out, then analyze as
  usual; skip the synthetic warm start for that request (`scripts/pses-daemon.ps1:540`), since the request
  itself warms the analyzer. Past the budget, refuse exactly as now. The budget must end early enough for
  a small-file pass to fit what is left of the client's cap (`scripts/lsp-client.ps1:21`,
  `scripts/lsp-client.ps1:220`), connect time included.
- **Effect.** A request that arrives during start-up waits for readiness instead of costing an edit.
  PowerShell 7: the second refusal can no longer happen while the first edit is held, and the first edit
  is checked whenever PSES is ready within the budget. Windows PowerShell 5.1: the first edit is held; if
  readiness comes too late for it, it is refused at the end of the budget, and the second edit arrives a
  hook start-up later still -- after the point by which every 5.1 session in the evidence was ready
  (section 2.6) -- so at most one, if that holds on the host measured. Large file: no change while its
  first request keeps arriving after readiness.
- **Can it reach T3 MET on both hosts?** Yes, as long as a held edit that misses the budget is refused
  before the client's cap and the loop is free again before the next edit connects. How much room there
  is depends on PSES's ready time, which the evidence does not hold (section 2.7); the proof below
  measures it.
- **Risk to T1, T5, T6:** none expected -- the change runs only while the state is `'initializing'`, and
  those targets count warm edits and steady memory. **T2:** a held cold edit's wall grows from a refusal's
  towards the hook's start-up plus the cap. T2 counts warm blocks and the large file's checked edits, so it
  moves only if a held large-file first edit becomes checked; its wall then enters T2's set
  (`tools/freeze/slo-report.ps1:85`). **T4 and T3 on the large file:** if a held large-file request's pass
  outlives the client's cap, the loop is still busy when the next edit tries the single pipe instance
  (`scripts/lib/lsp-common.ps1:4708`; two connect attempts, `scripts/lsp-client.ps1:192`), and that edit
  can also come back NOT checked -- two in one session. This can only happen when a large-file request
  arrives during start-up, which the evidence does not show on this host, but a slower host could.
  **Other:** while a request is held the loop serves nothing else, so a `ping` (doctor, the harness) or a
  `shutdown` (SessionEnd) waits up to the budget.

### Candidate 2: ask again while refused -- client

- **What it changes.** After `Get-Diagnostics` (`scripts/lsp-client.ps1:640`), when the answer is the
  start-up refusal (`path = 'daemon-incomplete'`, `scripts/pses-daemon.ps1:1763`), sleep briefly and ask
  again within the cap, as the relaunch path already does (`scripts/lsp-client.ps1:686`); stop asking once
  what is left of the cap cannot fit a small-file pass.
- **Effect and reach.** The same as candidate 1, with up to one sleep interval of extra delay, and with
  each re-ask a fresh connection, so the loop stays free between them and still flips state between
  requests (section 1.4). No daemon change. Reaches T3 MET on both hosts under the same condition as
  candidate 1.
- **Risk.** T1, T5, T6: none expected. T2: as candidate 1. T4 and T3 on the large file: the last re-ask can
  start a pass that outlives the cap, as in candidate 1. Other: every cold-start edit's hook waits up to
  the cap instead of returning at once, and so does every file of a scan started against a cold daemon,
  since the scan runs this client per file.
- **Why it ranks second.** It reaches the same result with more delay and more connections, and it puts
  start-up knowledge in the client that the daemon already has.

### Candidate 3: notice readiness at once -- daemon

- **What it changes.** Before refusing, read PSES's output once more (`scripts/pses-daemon.ps1:594`), and
  while initializing wait a much shorter time for a client (`scripts/pses-daemon.ps1:2282`), so an answer to
  `initialize` that has already arrived is never behind a refusal (section 1.4).
- **Effect and reach.** It removes only the loop's own lag, not PSES's time. On PowerShell 7 it removes
  the second refusals that fell inside that lag; the evidence cannot say how many did (section 2.7). On
  Windows PowerShell 5.1 there is no evidence it is enough: every session refused a second time (section
  2.6). It cannot be shown to reach T3 MET on both hosts alone.
- **Risk.** Low: nothing after `'ready'` changes. If readiness is noticed on a request, the warm start
  runs first (`scripts/pses-daemon.ps1:540`) and that request waits for it, so it belongs with candidate 4.

### Candidate 4: let the warm start yield to a waiting request -- daemon

- **What it changes.** Run the warm start (`scripts/pses-daemon.ps1:540`, `scripts/pses-daemon.ps1:570`)
  only when no client is waiting, or let the first real request take its place.
- **Effect and reach.** No NOT-checked edit on record comes from the warm start (section 2.5), so alone it
  does not move T3. It shortens the first checked edit, and it makes candidates 1 and 3 safer by keeping
  the warm start's wait out of a held or newly ready request. **Risk:** the first warm edit pays the
  analyzer's own warm-up; T1 counts warm edits only and is not expected to move.

### Candidate 5: start PSES sooner -- daemon and SessionStart

- **What it changes.** Start PSES before the session record is written (the survey's P2;
  `scripts/pses-daemon.ps1:2204`, `scripts/pses-daemon.ps1:2207`), or before the daemon loads its
  libraries (`scripts/pses-daemon.ps1:104`), or launch the daemon before the bootstrap steps when the
  bundle is already present (`scripts/session-start.ps1:237`, `scripts/session-start.ps1:299`).
- **Effect and reach.** Readiness moves earlier by the daemon's own start-up, a cost the evidence does not
  record. It cannot be shown to reach Windows PowerShell 5.1. **Risk:** pipe-first (dispatch 000028)
  exists so that no edit ever finds no pipe; any reordering must keep the pipe before the first request
  can arrive, and launching before the bootstrap must keep a missing bundle visible as `'unavailable'`.

### Candidate 6: check the first edits in the client -- client

- **What it changes.** While the daemon starts, run PSScriptAnalyzer in the hook's own process for the
  edited file.
- **Effect and reach.** It would remove refusals on both hosts, but by checking those edits with a
  different engine and settings path than every later edit, and by loading the analyzer into every cold
  hook. **Risk:** T2 is not expected to move (it counts warm blocks), but every cold-start edit's wall
  grows by the analyzer's load; the status a user sees would mean two things. Ranked last.

### Not ranked as fixes

- **Raising the `timeoutMs` default** (`scripts/lsp-client.ps1:21`) acts on the cap race (B), not on the
  refusals (A) that make sessions go over one. T1 is defined against the shipped 5000 ms cap
  (`SLO-BASELINES.md`, section 9), so this moves a target's basis.
- **Changing the harness's pacing, or what T3 counts,** changes the measurement or the target. Those are
  Mike Andersen's, and R12 is part of that question (section 5).

### How a quiet-host freeze with `tools/freeze` would prove a candidate

The same plan serves every candidate above; candidates 1 and 2 add the last item.

- **Samples.** At the fix commit, `tools/freeze/t3-quiet-rerun.ps1` three times: three samples of 15
  sessions on PowerShell 7 (ten small-file and five large-file sessions each, the blocks' defaults:
  `tools/freeze/measure.ps1:666`, `tools/freeze/measure.ps1:668`), as the v1.36.0 freeze produced.
  Windows PowerShell 5.1: `tools/freeze/measure.ps1` blocks m2 and m4b with `-HostExe powershell`, three
  times, as the runner's arm runs them once
  (`tools/freeze/runner/Run-REL6-Freeze-v2.ps1:465`).
- **Hosts and bar.** One host, both PowerShell 7 and Windows PowerShell 5.1, meeting the quiet bar
  (`tools/freeze/t3-quiet-rerun.ps1:49`; `tools/freeze/README.md`, "The quiet-host bar"). Mike Andersen
  may also choose whether the 5.1 bar is the arm as it ran (hooks under `powershell.exe`) or the
  configuration a user runs (hooks under `pwsh`, daemon and PSES under `powershell`; section 2.6).
- **Keep the logs.** Give each block `-KeepLogs` (`tools/freeze/measure.ps1:39`), which no freeze step
  passes today (section 2.7), so each session's daemon log records when PSES answered `initialize`, when
  the daemon turned ready, how long the warm start took, and which path answered each edit. This is a
  change to `tools/freeze` for the fix's own dispatch.
- **RED control.** The same measurement at the base must still go over one on Windows PowerShell 5.1, as
  every small-file session did at v1.36.0, or the harness is not discriminating on that host that day.
- **Pass condition.** On both hosts, every session has at most one NOT-checked edit and every NOT-checked
  edit comes before the session's first checked edit, on the basis R12 settles (N=15 or N=45, section 5);
  and T1, T2, T4, T5 and T6 are met by `run-quant.ps1` and `slo-report.ps1` at the fix commit
  (`tools/freeze/slo-report.ps1:77` to `tools/freeze/slo-report.ps1:125` as cited above).
- **For candidates 1 and 2.** Record each held or re-asked edit's wall and whether any large-file session
  gains a second NOT-checked edit; and run one stress case in which PSES answers `initialize` late (a test
  seam in the fix), to show that the budget's fallback still leaves at most one.

## 5. Decision brief for ruling R12

### 5.1 R12 as recorded

- **The ruling.** R12, 2026-09-05, Mike Andersen: "Decide T3's spread basis after the quiet-host re-runs.
  Not tonight; the re-runs are a human leg on a quiet host." (`PROGRAM.md`, row "T3 spread-basis
  re-ratification (R-F)".)
- **The target.** T3 as ratified on 2026-08-21: at most one NOT-checked edit per session, and only during
  cold start. It was ratified with spread zero, and `SLO-BASELINES.md` section 9 says a T3 miss is to be
  read as a behavioural regression, not measurement noise.
- **The precondition.** The quiet-host re-runs of the survey's P1 (`SLO-BASELINES.md`, "Standing at
  v1.33.0"). The v1.36.0 block records the freeze's samples "as a fact only" and leaves whether they meet
  it to Mike Andersen. This brief does the same.

### 5.2 The sessions on record

Files as in section 2.1.

| Sessions | Count | Over one | Small file | Large file |
|---|---|---|---|---|
| PowerShell 7 at `51724d7`, all three samples | 45 | 2 of 45 | 2 of 30 | 0 of 15 |
| v1.36.0 10:54 | 15 | 1 of 15 | - | - |
| v1.36.0 10:38 | 15 | 1 of 15 | - | - |
| v1.36.0 run-quant | 15 | 0 of 15 | - | - |
| v1.33.0 at `6ab2d24`: quiet re-run + loaded reading | 30 | 1 of 15 + 6 of 15 | - | - |
| Windows PowerShell 5.1 at `51724d7` | 15 | 10 of 15 | - | - |

What one sample costs to take, as the two continuously sampled v1.36.0 samples ran:

| Sample | Run window | Quiescence | File |
|---|---|---|---|
| v1.36.0 10:54 | 9.0 minutes | COMPLIANT | `v1.36.0/results/t3-quiet-rerun.json` |
| v1.36.0 10:38 | 9.8 minutes | COMPLIANT | `v1.36.0/results/t3-sample1-1038/t3-render.json` |

### 5.3 What each basis would have read

| Basis | At v1.33.0 (`6ab2d24`) | At v1.36.0 (`51724d7`, PowerShell 7) |
|---|---|---|
| N=15, the sample of record, every session at most one (as ratified) | MISSED (1 of 15) | MISSED (1 of 15) |
| N=15, whichever single sample is judged | MISSED (1 of 15) | MISSED, MISSED or MET (1, 1 or 0 of 15) |
| N=45 at one commit, every session at most one | cannot be read: 30 sessions at `6ab2d24`, 15 of them loaded | MISSED (2 of 45) |

Windows PowerShell 5.1 has one sample at `51724d7` (section 5.2) and none at `6ab2d24` (section 2.7). T3
is judged on PowerShell 7 as ratified, with 5.1 disclosed (owner ruling of 2026-12-16, recorded in
`evidence/v1.36.0/README.md`); the aim of T3 MET on both hosts (owner ruling of 2026-12-16, carried into
dispatch 000333) raises whether R12's basis applies to 5.1 as well.

### 5.4 What a sample of 15, or of 45, can say

Exact two-sided 95% intervals (Clopper-Pearson) for the per-session rate of going over one, from the counts
in section 5.2:

| Sample | Over one | Rate | 95% interval for the per-session rate |
|---|---|---|---|
| v1.33.0 sample of record | 1 of 15 | 6.7% | 0.2% - 31.9% |
| v1.36.0 sample of record | 1 of 15 | 6.7% | 0.2% - 31.9% |
| v1.36.0 run-quant sample | 0 of 15 | 0.0% | 0.0% - 21.8% |
| v1.36.0, all three PowerShell 7 samples | 2 of 45 | 4.4% | 0.5% - 15.1% |
| a future clean N=45 sample | 0 of 45 | 0.0% | 0.0% - 7.9% |
| v1.36.0 Windows PowerShell 5.1 arm | 10 of 15 | 66.7% | 38.4% - 88.2% |

And what spread zero asks of a sample, if every session goes over one independently at the same rate:

| If each session goes over one at the pooled PowerShell 7 rate at `51724d7` | Probability the sample reads spread zero | Largest per-session rate at which it reads spread zero nine times in ten |
|---|---|---|
| a sample of 15 reads spread zero | 50.6% | 0.7% |
| a sample of 45 reads spread zero | 12.9% | 0.2% |
| the pooled rate used above | 2 of 45 = 4.4% | - |

Both tables assume sessions are independent and alike. The evidence does not test that: the sessions over
one fell in different samples on different runs, and section 2.6 found no recorded timing that separates
them. The tables describe what a sample size can distinguish; they do not say what the rate is.

### 5.5 The options

Stated as options. None is recommended here.

- **Option A -- keep the ratified basis: N=15, spread zero, judged on the sample of record.** No new
  measurement cost. At v1.33.0 and v1.36.0 it reads MISSED on the samples of record. Section 5.3 shows that
  at v1.36.0 the reading turns on which sample is of record, and section 5.4 shows how often a sample of the
  ratified size reads spread zero at the pooled rate.
- **Option B -- N=45 at one commit, spread zero kept.** Three T3 samples per host at each release, about
  three times one sample's run window (section 5.2). At v1.36.0 it reads MISSED; at v1.33.0 it cannot be
  read, because `6ab2d24` has too few compliant sessions (section 5.2). It asks more of a fix than option
  A: a smaller per-session rate passes nine times in ten (section 5.4).
- **Option C -- N=45 with a stated tolerance.** A count of sessions over one, or an upper bound on the
  per-session rate at a stated confidence, would be a new target line, and so a re-ratification of T3
  itself rather than of its basis alone. What it reads at v1.36.0 depends on the line chosen
  (sections 5.3 and 5.4).
- **Option D -- decide later again.** Keep R12 open until a fix from section 4 has been measured, so the
  basis is chosen with that measurement in hand. The "T3 post-release miss" item stays open alongside it.

Whichever option is taken, two questions sit next to it: whether the same basis applies to Windows
PowerShell 5.1 (section 5.3), and whether the v1.36.0 samples meet R12's precondition (section 5.1).

### 5.6 What this brief does not decide

It does not rule R12, re-ratify T3, move T3's target, change which sample is of record, or set a standing
rule for which samples count. Those are Mike Andersen's.

## 6. What this document deliberately did not do

- **No runtime, test, tool or workflow change**, including none of the candidates in section 4 and not the
  `-KeepLogs` wiring the proof plan needs.
- **No measurement of any kind.** Every figure is read from the shipped evidence; the host this was written
  on was not quiet, so nothing was timed.
- **`SLO-BASELINES.md`, `PROGRAM.md` and the T3 target are untouched**, the verdicts of record for v1.33.0
  and v1.36.0 stand, and no earlier standing block is re-rendered.
- **No ruling.** Section 4 ranks and section 5 sets out options; both are Mike Andersen's to decide.
