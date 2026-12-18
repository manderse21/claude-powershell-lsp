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
> this document cites is listed in section 1.5 and checked by the leg's check G3, as are the file sizes in
> section 3; every figure in sections 2 and 5 is recomputed from the JSON file it names by the leg's check
> G2. No daemon, analyzer or timing run was made for it: the host it was written on was not quiet.

## Findings in brief

- **Two mechanisms produce every NOT-checked cold-start edit that has a per-edit record (v1.36.0, both
  hosts).** On the small file the daemon refuses a request it reads before it has noticed PSES's answer to
  `initialize` (the readiness gate, section 1.2 A). On the large file the first analysis runs past the
  client's own 5000 ms cap and the client gives up first (the cap race, 1.2 B). The code has a third path
  to the same answer, a connect that never lands while the loop is busy (1.2 C); the records show it did
  not occur. Each mechanism leaves a signature in the per-edit records, and every NOT-checked edit with a
  per-edit record carries the gate's or the cap race's (section 2.5).
- **At v1.36.0 a second NOT-checked edit was always a second refusal by the gate.** The harness sends
  edits back to back and a refused edit comes back in about one hook start-up, so the count in a session
  is set by how long the daemon takes to turn ready after its pipe answers, measured in hook start-ups. On
  PowerShell 7 the second edit usually found the daemon ready; on Windows PowerShell 5.1 it never did
  (section 2.6). At v1.33.0, which has no per-edit record, the loaded reading's large-file sessions over one
  fit a refusal followed by a lost cap race (section 2.4).
- **Why Windows PowerShell 5.1 is refused twice is an inference, not a measurement.** Beside the
  PowerShell 7 run-quant sample, whose refused first edits took about as long and whose sessions all found
  the daemon ready at the second edit, the 5.1 arm's daemon side turned ready later. The runs differ in
  host and time, and nothing kept separates PSES's own start from the loop's lag: the daemon log records
  when the loop noticed PSES's answer, not when PSES gave it, and PSES's own log was never kept (sections
  2.6 and 2.7).
- **The gate, the initialization poll, the warm start's place in the loop, the accept wait and every cap
  are unchanged since v1.33.0's C; what each process loads at start is not.** The daemon now loads two more
  libraries before its pipe, and what it loads there roughly doubled in size; the time from the SessionStart
  hook's exit to the first answered ping grew with it (sections 2.6 and 3).
- **The top-ranked candidate holds a start-up request instead of refusing it** (section 4, candidate 1);
  a client-side re-ask ranks second. Either can reach T3 MET on both hosts as T3 is measured, as long as a
  held edit that misses its budget is refused before the client's cap and the loop is free again before the
  next edit connects. The evidence cannot show that it is; a quiet-host freeze that keeps the daemon's and
  PSES's logs can.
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
2. **The daemon comes up pipe-first.** `scripts/pses-daemon.ps1` loads three libraries
   (`scripts/pses-daemon.ps1:104`, `scripts/pses-daemon.ps1:107`, `scripts/pses-daemon.ps1:111`) and
   starts in state `'initializing'` (`scripts/pses-daemon.ps1:217`). Its start line in the log reads the
   plugin's version for the first time in the process (`scripts/pses-daemon.ps1:2194`,
   `scripts/lib/lsp-common.ps1:336`). It then creates its pipe (`scripts/pses-daemon.ps1:2203`), which has
   exactly one instance (`scripts/lib/lsp-common.ps1:4708`), writes its session record, whose
   `pluginVersion` comes from that first read's cache (`scripts/pses-daemon.ps1:2204`,
   `scripts/pses-daemon.ps1:2177`, `scripts/lib/lsp-common.ps1:316`), and only then starts PSES
   (`scripts/pses-daemon.ps1:2207`, `scripts/pses-daemon.ps1:504`) and sends `initialize` without waiting
   for the answer (`scripts/pses-daemon.ps1:519`), logging that it did (`scripts/pses-daemon.ps1:524`).
3. **The serve loop does one thing at a time.** On each pass, while PSES is initializing, the loop reads
   PSES's output for at most 80 ms (`scripts/pses-daemon.ps1:2249`, `scripts/pses-daemon.ps1:594`). A
   response frame is only marked as seen (`scripts/pses-daemon.ps1:372`). When a pass finds the answer to
   `initialize` and it is not an error (`scripts/pses-daemon.ps1:600`), it sets the state to `'ready'`
   (`scripts/pses-daemon.ps1:537`), logs that PSES is initialized (`scripts/pses-daemon.ps1:538`), writes
   `'ready'` to the session record (`scripts/pses-daemon.ps1:539`) and runs the warm start
   (`scripts/pses-daemon.ps1:540`): one synthetic document, analyzed while the loop waits up to
   `MaxWaitMs` for its publication (`scripts/pses-daemon.ps1:570`). Only then does the pass arm the pipe to
   accept a client, if no accept is already pending (`scripts/pses-daemon.ps1:2281`), and wait up to
   500 ms for one (`scripts/pses-daemon.ps1:2282`). It reads the request line within 5000 ms
   (`scripts/pses-daemon.ps1:2301`, `scripts/lib/lsp-common.ps1:4805`), logs it
   (`scripts/pses-daemon.ps1:2327`), serves it before anything else happens, and drops the finished
   accept, so the next one is armed only on a later pass (`scripts/pses-daemon.ps1:2290`). A `ping` is
   answered in every state (`scripts/pses-daemon.ps1:2484`); the harness's "segment A" is the time until a
   ping is first answered (`evidence/v1.36.0/harness/measure.ps1:261`).
4. **Each edit is a new hook process.** Claude Code runs `scripts/lsp-client.ps1` after Write, Edit or
   MultiEdit (`.claude-plugin/plugin.json:169`, `.claude-plugin/plugin.json:173`). The client loads the
   same large library the daemon does (`scripts/lsp-client.ps1:28`; the SessionStart hook too,
   `scripts/session-start.ps1:45`), then runs its own passes over the file before it asks: a byte scan for
   non-ASCII punctuation (`scripts/lsp-client.ps1:413`), the parser (`scripts/lsp-client.ps1:433`), and a
   placeholder, a PowerShell-7-syntax and a bash-ism pass (`scripts/lsp-client.ps1:450`,
   `scripts/lsp-client.ps1:470`, `scripts/lsp-client.ps1:489`). A parse error, or a byte-scan or
   placeholder finding, ends the edit in the client (`scripts/lsp-client.ps1:544`); otherwise -- as for
   both T3 fixtures -- it asks the daemon (`scripts/lsp-client.ps1:640`) under a hard cap of `TimeoutMs`,
   5000 ms by default (`scripts/lsp-client.ps1:21`, `scripts/lsp-client.ps1:34`): at most two connect
   attempts of up to 2000 ms each (`scripts/lsp-client.ps1:22`, `scripts/lsp-client.ps1:192`,
   `scripts/lsp-client.ps1:198`), then a read that waits only for what is left of the cap
   (`scripts/lsp-client.ps1:220`).

### 1.2 The ways a cold-start edit comes back NOT checked

**A. The readiness gate -- the daemon refuses at once.** A diagnostics request the loop reads while the
state is not `'ready'` -- or while the PSES process is not alive -- is answered immediately with
`status = 'incomplete'`, `path = 'daemon-incomplete'` and `analysisMs = 0` (`scripts/pses-daemon.ps1:1760`,
`scripts/pses-daemon.ps1:1762`, `scripts/pses-daemon.ps1:1763`), and the refusal is logged
(`scripts/pses-daemon.ps1:1761`). During a cold start it is the state that refuses. The client reads the
status (`scripts/lsp-client.ps1:819`) and, when it merged no findings of its own into the answer
(`scripts/lsp-client.ps1:850`), renders the banner (`scripts/lsp-client.ps1:886`; its words,
`scripts/lib/lsp-common.ps1:5494`). With findings of its own it renders those and no banner, and the
harness, which keys on the banner, would count the edit checked (`evidence/v1.36.0/harness/measure.ps1:299`);
neither T3 fixture has such findings. Because the daemon did answer, the client writes a stats line whose
`taken` is that path (`scripts/lsp-client.ps1:1066`; stats are on in every harness run,
`evidence/v1.36.0/harness/measure.ps1:83`). Nothing waits: a refused edit costs the hook its own start-up
and one pipe round trip.

**B. The cap race -- the client gives up first.** A request the loop reads once the state is `'ready'`
is analyzed: a debounce (`scripts/pses-daemon.ps1:1812`; `DebounceMs` 150, `scripts/pses-daemon.ps1:31`),
then a wait for PSES's publication and a quiet window after it (`SettleMs` 600,
`scripts/pses-daemon.ps1:28`), capped at `MaxWaitMs` 5000 (`scripts/pses-daemon.ps1:1847`,
`scripts/pses-daemon.ps1:33`). A pass with no publication by then is `'incomplete'`
(`scripts/pses-daemon.ps1:1857`, `scripts/pses-daemon.ps1:1885`, `scripts/lib/lsp-common.ps1:5455`). A
pass that finds anything then asks PSES for code actions and waits up to 1500 ms more for them
(`scripts/pses-daemon.ps1:770`, `scripts/pses-daemon.ps1:790`); the small fixture always has one finding,
so every checked small-file edit includes that round trip, however short. The client's cap is the same
5000 ms and started earlier, before its connect, so a pass that runs near the daemon's cap is lost at the
client first: the read gives up (`scripts/lsp-client.ps1:220`), the pipe is still there
(`scripts/lsp-client.ps1:664`), and the client writes the same banner itself (`scripts/lsp-client.ps1:673`)
-- with no stats line, because no answer came.

**C. A connect that never lands -- the client gives up before it is served.** After serving a request
the loop drops its accept and arms the next one only on a later pass, after the initialization poll and, at
readiness, after the warm start (`scripts/pses-daemon.ps1:2290`, `scripts/pses-daemon.ps1:2281`,
`scripts/pses-daemon.ps1:540`). A client that arrives in between waits in its connect, two attempts of up
to 2000 ms within the cap (`scripts/lsp-client.ps1:192`, `scripts/lsp-client.ps1:198`); if neither lands it
logs `daemon unreachable` (`scripts/lsp-client.ps1:210`), finds the pipe present
(`scripts/lsp-client.ps1:664`) and writes the same banner (`scripts/lsp-client.ps1:673`), again with no
stats line. In the edit records C looks like B; the client log tells them apart, and the harness counted
that log line for every large-file session (`evidence/v1.36.0/harness/measure.ps1:596`), finding none at
either release (sections 2.3 and 2.4). The harness's other connect counter matches no line the client
writes (`evidence/v1.36.0/harness/measure.ps1:597` against `scripts/lsp-client.ps1:204`) and is not used
here.

All three carry the words "NOT checked", which is what the harness counts
(`evidence/v1.36.0/harness/measure.ps1:300`, `evidence/v1.36.0/harness/measure.ps1:299`). The harness
also records how many stats lines each edit added (`evidence/v1.36.0/harness/measure.ps1:298`), and that
field, with `analysisMs`, is what tells A from B and C in the evidence (section 2.5).

### 1.3 Every wait, bound and fallback on the path

| Where | What it waits for | Bound | When the bound is reached | Cited |
|---|---|---|---|---|
| daemon, start | PSES's answer to `initialize` | `InitTimeoutMs` 30000 ms | permanent `'unavailable'` | `scripts/pses-daemon.ps1:75` |
| daemon loop, each pass while initializing | PSES's output | 80 ms | the pass goes on | `scripts/pses-daemon.ps1:594` |
| daemon loop, right after `'ready'` | the warm start's publication | `MaxWaitMs` 5000 ms | result discarded; the pass goes on | `scripts/pses-daemon.ps1:570` |
| daemon loop, accept | a client connection | 500 ms | next pass | `scripts/pses-daemon.ps1:2282` |
| daemon loop, after serving a request | nothing: the accept is dropped | until a later pass re-arms it | a client in between waits in its connect (C) | `scripts/pses-daemon.ps1:2290` |
| daemon, request line | the client's one line | 5000 ms | client disconnected | `scripts/lib/lsp-common.ps1:4805` |
| daemon, not ready | nothing: refused at once | none | `'incomplete'` (A) | `scripts/pses-daemon.ps1:1760` |
| daemon, debounce | later edits to fold in | `DebounceMs` 150 ms | the pass starts | `scripts/pses-daemon.ps1:1812` |
| daemon, settle | a publication, then 600 ms quiet | `MaxWaitMs` 5000 ms | `'incomplete'` | `scripts/pses-daemon.ps1:1847` |
| daemon, code actions | PSES's code actions, after a pass with findings | 1500 ms | answered without corrections | `scripts/pses-daemon.ps1:790` |
| client, connect | the pipe's one instance, accepting | two attempts of 2000 ms, within the cap | no answer (C) | `scripts/lsp-client.ps1:192` |
| client, read | the daemon's answer | what is left of the 5000 ms cap | no answer (B) | `scripts/lsp-client.ps1:220` |
| client, no answer | is the pipe there? | none | banner (B or C); no pipe: the relaunch path | `scripts/lsp-client.ps1:664` |

### 1.4 Why a second NOT-checked edit happens

The number of NOT-checked edits in a session is not a property of any one edit. It is how many edits the
daemon reads before it turns ready (mechanism A), plus any that lose the cap race (B) or never connect
(C).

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
  the daemon can refuse for up to one pass longer than PSES itself needs. And once it has served a request,
  it accepts the next only after its next poll and, at readiness, after the warm start
  (`scripts/pses-daemon.ps1:2290`), which is when C could happen.
- **What decides it is not recorded.** When PSES answered `initialize` is recorded nowhere in the
  evidence, and the daemon log would not hold it either: the daemon logs when it sent `initialize`
  (`scripts/pses-daemon.ps1:524`) and when the loop noticed the answer (`scripts/pses-daemon.ps1:538`),
  but only marks the answer when it reads it (`scripts/pses-daemon.ps1:372`). PSES's own log, which the
  daemon names when it starts PSES (`scripts/pses-daemon.ps1:460`, `scripts/pses-daemon.ps1:476`), would
  hold PSES's side. Neither log is in the evidence (section 2.7). The evidence shows the outcome only: on
  PowerShell 7 the second request usually found the daemon ready, and on Windows PowerShell 5.1 it never
  did (section 2.6).
- **The warm start delays the first checked edit; on record it refused none and no connect failed.** It
  runs inside the loop right after `'ready'` (`scripts/pses-daemon.ps1:540`), so the first request after
  readiness waits for it, either connected or, after a served request, in its connect (C). No NOT-checked
  edit on record has the cap race's signature on the small file, and no large-file session logged a failed
  connect (section 2.5).
- **The large file met the gate only under load.** At v1.36.0 no large-file NOT-checked edit has the
  gate's signature. Its client spends longer before it asks: it scans and parses a far larger file in its
  own process (`scripts/lsp-client.ps1:413`, `scripts/lsp-client.ps1:433`); with its start-up and exit,
  that is the part of each large-file NOT-checked wall that lies outside the cap (section 2.3). The records
  fit its first request arriving after the daemon is ready and its first analysis then losing the cap race,
  once per session. At v1.33.0, in the loaded reading's large-file sessions over one, they fit a refusal
  followed by a lost race (section 2.4). Both are inferences from the records, not recorded times.

### 1.5 Citation table

Every `file:line` above and below is a row here. G3 checks each row: the file exists, the line exists,
and it contains the literal text in the third column -- at the head, or at `6ab2d24` for a row whose
location starts with that commit. The last column says whether a head row's text is in the same file at
`6ab2d24`, the v1.33.0 release commit; `n/a` marks evidence and maintainer files, which are not part of the
shipped path, and the rows read at `6ab2d24` themselves.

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
| C55 | `scripts/pses-daemon.ps1:461` | `$sess = Join-Path $logDir ('pses-server-' + $stamp + '.json')` | yes |
| C56 | `scripts/session-start.ps1:57` | `$PreferredHost     = Get-PluginOption    'ps_host'` | yes |
| C57 | `scripts/session-start.ps1:239` | `$stepOut = & $hostExe -NoLogo` | yes |
| C58 | `scripts/pses-daemon.ps1:552` | `~0.77s warm / ~2.2s cold-box on top` | yes |
| C59 | `scripts/pses-daemon.ps1:107` | `. (Join-Path $PSScriptRoot 'lib/lsp-scan-receipt.ps1')` | no |
| C60 | `scripts/pses-daemon.ps1:111` | `. (Join-Path $PSScriptRoot 'lib/lsp-policy.ps1')` | no |
| C61 | `scripts/pses-daemon.ps1:2194` | `(Get-VersionStamp)` | yes |
| C62 | `scripts/lib/lsp-common.ps1:336` | `return ('powershell-lsp ' + (Get-PluginVersion))` | yes |
| C63 | `scripts/lib/lsp-common.ps1:316` | `return $script:PluginVersionCache` | yes |
| C64 | `scripts/pses-daemon.ps1:524` | `Write-DLog 'PSES launched; initialize sent` | yes |
| C65 | `scripts/pses-daemon.ps1:538` | `Write-DLog 'PSES initialized'` | yes |
| C66 | `scripts/pses-daemon.ps1:372` | `$script:respSeen[[string]$id] = $true` | yes |
| C67 | `scripts/pses-daemon.ps1:460` | `$pseLog = Join-Path $logDir ('pses-server-' + $stamp + '.log')` | yes |
| C68 | `scripts/pses-daemon.ps1:476` | `'-LogPath', $pseLog` | yes |
| C69 | `scripts/pses-daemon.ps1:1761` | `diagnostics request while not ready (state=` | yes |
| C70 | `scripts/pses-daemon.ps1:2327` | `Write-DLog ('request action=` | yes |
| C71 | `scripts/pses-daemon.ps1:2290` | `$connectTask = $null` | yes |
| C72 | `scripts/pses-daemon.ps1:790` | `-MaxMs $WaitMs` | yes |
| C73 | `scripts/pses-daemon.ps1:770` | `[int]$WaitMs = 1500` | yes |
| C74 | `scripts/pses-daemon.ps1:720` | `$script:psesState = 'respawning'` | yes |
| C75 | `scripts/pses-daemon.ps1:737` | `$script:psesGaveUp = $true` | yes |
| C76 | `scripts/lsp-client.ps1:204` | `'connect attempt '` | yes |
| C77 | `scripts/lsp-client.ps1:210` | `daemon unreachable (degrading to log-only)` | yes |
| C78 | `scripts/lsp-client.ps1:850` | `if ($diags.Count -gt 0) {` | yes |
| C79 | `scripts/lsp-client.ps1:413` | `Find-NonAsciiSmuggling -Path $path` | yes |
| C80 | `scripts/lsp-client.ps1:450` | `Find-CommandLinePlaceholder -Tokens $ptoks` | yes |
| C81 | `scripts/lsp-client.ps1:470` | `Find-Ps7OnlySyntax -Ast $parsedAst` | yes |
| C82 | `scripts/lsp-client.ps1:489` | `Find-BashIsm -Ast $parsedAst` | yes |
| C83 | `scripts/lsp-client.ps1:544` | `if ($hasParseErrors -or $hasPrePssa) {` | yes |
| C84 | `scripts/lsp-client.ps1:685` | `while ($null -eq $resp -and $swTotal.ElapsedMilliseconds -lt $HardCapMs) {` | yes |
| C85 | `scripts/lib/lsp-scan-common.ps1:1400` | `-eq 'ready') { return $o }` | yes |
| C86 | `scripts/lib/lsp-scan-common.ps1:1153` | `timeoutMs         = '18000'` | no |
| C87 | `scripts/session-start.ps1:286` | `Invoke-Reap $sessionId` | yes |
| C88 | `scripts/session-start.ps1:208` | `'stale-or-superseded current session'` | yes |
| C89 | `scripts/ensure-pses.ps1:201` | `Rename-Item -LiteralPath $installDir` | yes |
| C90 | `scripts/ensure-pses.ps1:34` | `$marker = Join-Path $dataRoot ('pses-' + $PsesTag + '.ok')` | yes |
| C91 | `scripts/ensure-pssa.ps1:374` | `Remove-Item -LiteralPath $dest -Recurse -Force` | yes |
| C92 | `scripts/ensure-pssa.ps1:73` | `$marker = Join-Path $vendorDir ('.pssa-' + $PssaVersion + '.ok')` | yes |
| C93 | `scripts/pses-daemon.ps1:539` | `Write-SessionFile $pipeName 'ready'` | yes |
| C94 | `scripts/lsp-client.ps1:28` | `. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')` | yes |
| C95 | `scripts/session-start.ps1:45` | `. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')` | yes |
| C96 | `scripts/lsp-client.ps1:687` | `$resp = Get-Diagnostics $pipeName $path $ConnectTimeoutMs $HardCapMs` | yes |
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
| H15 | `evidence/v1.36.0/harness/runner/Run-REL6-Freeze-v2.ps1:443` | `'-HostExe', 'powershell'` | n/a |
| H16 | `evidence/v1.36.0/harness/measure.ps1:590` | `-Filter 'pses-server-*.json'` | n/a |
| H17 | `evidence/v1.36.0/harness/measure.ps1:596` | `'daemon unreachable'` | n/a |
| H18 | `evidence/v1.36.0/harness/measure.ps1:597` | `'connect attempt failed'` | n/a |
| H19 | `evidence/v1.36.0/harness/measure.ps1:231` | `foreach ($f in @('pses-daemon.log', 'lsp-client.log', 'stats.jsonl'))` | n/a |
| H20 | `evidence/v1.36.0/harness/t3-quiet-rerun.ps1:261` | `-Block $b.name -Base $Base 2>&1` | n/a |
| H21 | `evidence/v1.36.0/harness/run-quant.ps1:47` | `-File (Join-Path $bin 'measure.ps1') -Block $b.name` | n/a |
| H22 | `evidence/v1.36.0/README.md:114` | `5.1 arm (step E) -- disclosure only` | n/a |
| H23 | `evidence/v1.36.0/README.md:113` | `run-quant (step B2)` | n/a |
| H24 | `evidence/v1.36.0/harness/measure.ps1:386` | `while ($prime -lt 8) {` | n/a |
| O01 | `6ab2d24:scripts/pses-daemon.ps1:1462` | `(Get-VersionStamp)` | n/a |
| O02 | `6ab2d24:scripts/pses-daemon.ps1:1471` | `$server = New-DaemonPipeServer -PipeName $pipeName` | n/a |
| O03 | `6ab2d24:scripts/pses-daemon.ps1:95` | `. (Join-Path $PSScriptRoot 'lib/lsp-common.ps1')` | n/a |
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
| T16 | `tools/freeze/measure.ps1:231` | `foreach ($f in @('pses-daemon.log', 'lsp-client.log', 'stats.jsonl'))` | n/a |
| T17 | `tools/freeze/slo-report.ps1:62` | `$roundTrips.Add([double]$s.keptAnalysis[$i] + $ca)` | n/a |
| T18 | `tools/freeze/slo-report.ps1:71` | `$m1Over   = $(if ($m1Worst  -gt $cap)` | n/a |
| T19 | `tools/freeze/t3-render-result.ps1:121` | `if ([int]$s.unchecked -gt ([int]$s.edits - 1)) { $coldStartOnly = $false }` | n/a |
| T20 | `tools/freeze/t3-quiet-rerun.ps1:263` | `& pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Harness 'measure.ps1')` | n/a |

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
the 5.1 arm gave it `powershell` (`evidence/v1.36.0/harness/runner/Run-REL6-Freeze-v2.ps1:443`).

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
and `ps51-m4b.json`, each from `per_session[]`. Every large-file session ran the same fixed number of
edits whatever their answers (`evidence/v1.36.0/harness/measure.ps1:561`,
`evidence/v1.36.0/harness/measure.ps1:578`), each with a cap of its own far above the client's
(`evidence/v1.36.0/harness/measure.ps1:579`); only the NOT-checked ones and the first checked one are
shown. The harness read each session's logs before deleting them: "not settled" counts the daemon log's
`analysis did not settle` lines (`evidence/v1.36.0/harness/measure.ps1:604`), "client unreachable" the
client log's `daemon unreachable` lines (`evidence/v1.36.0/harness/measure.ps1:596`), and "PSES starts"
the session's PSES session-details files, one per PSES the daemon starts (`scripts/pses-daemon.ps1:461`,
`evidence/v1.36.0/harness/measure.ps1:590`); "stats lines" is the session's stats-line count against its
edits.

| Sample | Session | Ping answered, ms from start | NOT-checked edits | First checked edit | Not settled | Client unreachable | PSES starts | Stats lines | First checked, ms from start (`convergeMs`) |
|---|---|---|---|---|---|---|---|---|---|
| v1.36.0 10:54 | 1 | 2816 | e1 7815 (0, 0) | e2 5387 (1864) | 1 | 0 | 1 | 14 of 15 | 16097 |
| v1.36.0 10:54 | 2 | 2719 | e1 7785 (0, 0) | e2 5422 (1858) | 1 | 0 | 1 | 14 of 15 | 15959 |
| v1.36.0 10:54 | 3 | 2727 | e1 7712 (0, 0) | e2 5794 (1880) | 1 | 0 | 1 | 14 of 15 | 16265 |
| v1.36.0 10:54 | 4 | 2760 | e1 8288 (0, 0) | e2 5746 (1941) | 1 | 0 | 1 | 14 of 15 | 16822 |
| v1.36.0 10:54 | 5 | 2692 | e1 8040 (0, 0) | e2 5699 (1868) | 1 | 0 | 1 | 14 of 15 | 16464 |
| v1.36.0 10:38 | 1 | 3147 | e1 8383 (0, 0) | e2 5955 (1957) | 1 | 0 | 1 | 14 of 15 | 17587 |
| v1.36.0 10:38 | 2 | 3148 | e1 8691 (0, 0) | e2 4941 (738) | 1 | 0 | 1 | 14 of 15 | 16815 |
| v1.36.0 10:38 | 3 | 3161 | e1 8467 (0, 0) | e2 5910 (1978) | 1 | 0 | 1 | 14 of 15 | 17574 |
| v1.36.0 10:38 | 4 | 3086 | e1 8848 (0, 0) | e2 5880 (1977) | 1 | 0 | 1 | 14 of 15 | 17858 |
| v1.36.0 10:38 | 5 | 2951 | e1 8253 (0, 0) | e2 6240 (2002) | 1 | 0 | 1 | 14 of 15 | 17473 |
| v1.36.0 run-quant | 1 | 3321 | e1 8561 (0, 0) | e2 6708 (2118) | 1 | 0 | 1 | 14 of 15 | 18690 |
| v1.36.0 run-quant | 2 | 2671 | e1 7887 (0, 0) | e2 5379 (1955) | 1 | 0 | 1 | 14 of 15 | 15968 |
| v1.36.0 run-quant | 3 | 2700 | e1 7786 (0, 0) | e2 5430 (1876) | 1 | 0 | 1 | 14 of 15 | 15946 |
| v1.36.0 run-quant | 4 | 2702 | e1 8099 (0, 0) | e2 4160 (740) | 1 | 0 | 1 | 14 of 15 | 14993 |
| v1.36.0 run-quant | 5 | 2719 | e1 7912 (0, 0) | e2 5224 (1847) | 1 | 0 | 1 | 14 of 15 | 15885 |
| v1.36.0 5.1 arm | 1 | 3188 | e1 8766 (0, 0) | e2 6648 (2101) | 1 | 0 | 1 | 14 of 15 | 18678 |
| v1.36.0 5.1 arm | 2 | 2822 | e1 8034 (0, 0) | e2 5450 (1820) | 1 | 0 | 1 | 14 of 15 | 16338 |
| v1.36.0 5.1 arm | 3 | 2703 | e1 8061 (0, 0) | e2 5405 (1788) | 1 | 0 | 1 | 14 of 15 | 16191 |
| v1.36.0 5.1 arm | 4 | 2696 | e1 7935 (0, 0) | e2 5303 (1820) | 1 | 0 | 1 | 14 of 15 | 15958 |
| v1.36.0 5.1 arm | 5 | 2802 | e1 8047 (0, 0) | e2 5279 (1763) | 1 | 0 | 1 | 14 of 15 | 16149 |

The large file is `scripts/lib/lsp-common.ps1` of the tree measured, and it grew between the releases:

| Sample | Fixture | File |
|---|---|---|
| v1.33.0 quiet re-run | 263073 bytes, 4595 lines | `v1.33.0/results/t3-rerun-m4b.json` |
| v1.36.0 10:54 | 485868 bytes, 7958 lines | `v1.36.0/results/t3-rerun-m4b.json` |

The hook's time outside the client's cap on these edits -- its start-up, its own passes over the file and
its exit -- read as each large-file NOT-checked wall less the cap (`TimeoutMs`, `scripts/lsp-client.ps1:21`):

| Large-file NOT-checked edits | Wall less the cap, ms |
|---|---|
| v1.36.0 10:54 (5) | 2712-3288 |
| v1.36.0 10:38 (5) | 3253-3848 |
| v1.36.0 run-quant (5) | 2786-3561 |
| v1.36.0 5.1 arm (5) | 2935-3766 |
| all four samples (20) | 2712-3848 |

### 2.4 v1.33.0 -- sessions only, no per-edit record

**The per-edit timing of the NOT-checked edits at v1.33.0 is not in the evidence.**
`evidence/v1.33.0/results/t3-rerun-m2.json`, `t3-rerun-m4b.json`, `m2.json` and `m4b.json` record each
session, not each edit (the per-edit record, `editDetail`, was first kept at v1.36.0; section 2.1). What
they do hold, for every session (files as in section 2.1; the last three columns, large file only, are the
daemon log's settled and not-settled pass counts, the stats lines against the edits, and the client log's
`daemon unreachable` count):

| Sample | Fixture | Session | Ping answered, ms from start | First checked, ms from start | Edits to the first checked | NOT checked | Daemon passes settled / not settled | Stats lines | Client unreachable |
|---|---|---|---|---|---|---|---|---|---|
| v1.33.0 quiet re-run | small | 1 | 2848 | 7953 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 2 | 2375 | 7237 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 3 | 2459 | 7039 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 4 | 2430 | 7014 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 5 | 2286 | 7777 | 3 | 2 | - | - | - |
| v1.33.0 quiet re-run | small | 6 | 2325 | 7147 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 7 | 2283 | 6901 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 8 | 2295 | 6865 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 9 | 2217 | 6759 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | small | 10 | 2216 | 6719 | 2 | 1 | - | - | - |
| v1.33.0 quiet re-run | large | 1 | 2389 | 13667 | 2 | 1 | 15 / 0 | 14 of 15 | 0 |
| v1.33.0 quiet re-run | large | 2 | 2407 | 13926 | 2 | 1 | 15 / 0 | 14 of 15 | 0 |
| v1.33.0 quiet re-run | large | 3 | 2226 | 13310 | 2 | 1 | 15 / 0 | 14 of 15 | 0 |
| v1.33.0 quiet re-run | large | 4 | 2504 | 13630 | 2 | 1 | 14 / 1 | 14 of 15 | 0 |
| v1.33.0 quiet re-run | large | 5 | 2412 | 14260 | 2 | 1 | 14 / 1 | 14 of 15 | 0 |
| v1.33.0 loaded reading | small | 1 | 8307 | 17656 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 2 | 7632 | 17164 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 3 | 7809 | 17474 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 4 | 7607 | 16735 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 5 | 7968 | 19356 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 6 | 7349 | 16167 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 7 | 5887 | 15561 | 3 | 2 | - | - | - |
| v1.33.0 loaded reading | small | 8 | 9406 | 20056 | 2 | 1 | - | - | - |
| v1.33.0 loaded reading | small | 9 | 15931 | 28925 | 3 | 2 | - | - | - |
| v1.33.0 loaded reading | small | 10 | 8773 | 20650 | 3 | 2 | - | - | - |
| v1.33.0 loaded reading | large | 1 | 7634 | 27578 | 2 | 1 | 14 / 1 | 14 of 15 | 0 |
| v1.33.0 loaded reading | large | 2 | 6545 | 32947 | 3 | 2 | 13 / 1 | 14 of 15 | 0 |
| v1.33.0 loaded reading | large | 3 | 10218 | 32020 | 2 | 1 | 14 / 1 | 14 of 15 | 0 |
| v1.33.0 loaded reading | large | 4 | 7123 | 32901 | 3 | 2 | 13 / 1 | 14 of 15 | 0 |
| v1.33.0 loaded reading | large | 5 | 7086 | 32978 | 3 | 2 | 13 / 1 | 14 of 15 | 0 |

Two things follow from these rows without a per-edit record. In some of the quiet re-run's large-file
sessions the daemon logged a settled pass for every edit, and still one edit came back NOT checked, with
one stats line missing and no failed connect: that edit's pass finished inside the daemon's cap but after
the client's -- the cap race (B) seen from the daemon's side. And in the loaded reading's large-file
sessions over one, the daemon logged one pass fewer than the session had edits, one stats line is missing,
and no connect failed: that fits one edit refused by the gate (A: a stats line and no pass) and one lost
cap race (B: a pass and no stats line). It is an inference; no per-edit record exists to confirm it.

### 2.5 Two signatures, and every NOT-checked edit has one

Mechanism A leaves a stats line (the daemon answered, `scripts/lsp-client.ps1:1066`) with a zero
`analysisMs` (`scripts/pses-daemon.ps1:1763`). No other answer fits, in a session whose file changes on
every edit and which later checks one: a pass that did not settle reports the time it waited; a cache
hit, which also reports zero, cannot happen when every edit changes the file; and `'unavailable'` and
`'degraded'`, the other answers that carry the words, last for the daemon's whole life. The signature
identifies the gate's branch, not the `'initializing'` state: the same branch refuses while PSES is being
restarted (`scripts/pses-daemon.ps1:720`) and once restarts are exhausted (`scripts/pses-daemon.ps1:737`).
The large-file sessions record one PSES start each (section 2.3), so none restarted; the small-file block
keeps no such count, so a restart there is not excluded by any record. Mechanisms B and C leave no stats
line, after a wall longer than the client's cap; no large-file session logged a failed connect (section
2.3), so those NOT-checked edits are lost cap races. Counted over every NOT-checked edit at v1.36.0 (files
as in sections 2.2 and 2.3):

| Sample | Small-file NOT-checked edits | of them: stats line added, zero `analysisMs` (wall range) | Large-file NOT-checked edits | of them: no stats line (wall range) | Neither signature |
|---|---|---|---|---|---|
| v1.36.0 10:54 | 11 | 11 (1051-1335 ms) | 5 | 5 (7712-8288 ms) | 0 |
| v1.36.0 10:38 | 11 | 11 (1183-1692 ms) | 5 | 5 (8253-8848 ms) | 0 |
| v1.36.0 run-quant | 10 | 10 (995-1084 ms) | 5 | 5 (7786-8561 ms) | 0 |
| v1.36.0 5.1 arm | 20 | 20 (941-1127 ms) | 5 | 5 (7935-8766 ms) | 0 |
| no NOT-checked edit after the session's first checked edit | observed in the 20 large-file sessions, which run every edit; the 40 small-file sessions end at their first checked edit |

So, at v1.36.0: every small-file NOT-checked edit was a refusal by the gate's branch, on both hosts; every
large-file NOT-checked edit was a lost cap race, on both hosts; and no large-file session had a NOT-checked
edit after its first checked edit. The small-file block stops at its first checked edit
(`evidence/v1.36.0/harness/measure.ps1:451`), so it cannot show one, and the cold-start clause holds there by
construction.

### 2.6 The timing envelope, and why Windows PowerShell 5.1 misses on every small-file cold start

Small file, v1.36.0. "Begins after the ping" adds up the walls of the edits before the first checked one;
it leaves out the harness's own time between edits, shown in its own row. Files as in section 2.2.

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
| run-quant sample only: sessions with one NOT-checked edit / with two | 10 / 0 | - |
| run-quant sample only: edit 1 wall (NOT checked) | 995-1084 | - |

- **Windows PowerShell 5.1.** Every 5.1 session was refused a second time. Its hooks were not slower:
  its first-edit walls lie inside the PowerShell 7 range and its second-edit walls below both PowerShell 7
  second refusals (the "wall" rows). That alone does not place the difference on the daemon side -- a
  quicker hook brings the second request earlier, which favours a refusal. The nearest comparison is the
  PowerShell 7 run-quant sample: its first-edit walls sit close to the 5.1 arm's (the "run-quant sample
  only" rows), so its second requests arrived at about the same point after the ping, and every one of its
  sessions found the daemon ready by then. Read against it, the 5.1 arm's daemon side turned ready later.
  That is an inference across two runs that differ in hook host, daemon and PSES host, time and load
  record -- the 5.1 arm has block-boundary load readings only (`evidence/v1.36.0/README.md:114`) -- and
  whether the later readiness is PSES's own start under Windows PowerShell 5.1, the loop's lag, or both, is
  not recorded (section 2.7).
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
  `ps_host` says (`.claude-plugin/plugin.json:162`, `.claude-plugin/plugin.json:173`); `ps_host` chooses the
  host only for what the SessionStart hook starts -- the bootstrap steps, the daemon and PSES
  (`scripts/session-start.ps1:57`, `scripts/session-start.ps1:239`, `scripts/session-start.ps1:299`). So the
  arm's hooks are not the hooks a `ps_host` = `powershell` user runs. That changes the hooks' start-up, and
  with it how early the second edit arrives. Whether it also changes the daemon side is not known: the
  arm's daemon was started from `powershell.exe` and inherited its environment, the case the Windows
  PowerShell 5.1 module-path change was written for (`scripts/pses-daemon.ps1:484`).
- **Start-up between the releases.** The time from the SessionStart hook's exit to the first answered
  ping covers the daemon's start, its libraries' load and its pipe (section 1.1, the daemon's step). It
  grew from the v1.33.0 quiet re-run to every v1.36.0 sample; the v1.33.0 loaded reading, taken on a heavily
  loaded host (`SLO-BASELINES.md`, "Standing at v1.33.0"), is longer still (files as in section 2.1):

| Sample | SessionStart hook exit to the first answered ping (`segAMs` - `hookWallMs`), ms |
|---|---|
| v1.33.0 quiet re-run | 599-765 |
| v1.33.0 loaded reading | 1372-3206 |
| v1.36.0 10:54 | 824-1048 |
| v1.36.0 10:38 | 899-1383 |
| v1.36.0 run-quant | 806-891 |
| v1.36.0 5.1 arm | 995-1182 |

### 2.7 What the evidence does not hold

| Missing | Count |
|---|---|
| session logs (`pses-daemon.log`, `lsp-client.log`, `stats.jsonl`) anywhere under `evidence/` | 0 |
| Windows PowerShell 5.1 T3 files (`ps51-*`) in `v1.33.0/results/` | 0 |
| v1.33.0 sessions without a per-edit record (`editDetail`) | 30 of 30 |

- **The daemon's own timeline, and PSES's.** The daemon log records when `initialize` was sent, when the
  loop noticed the answer, each refusal and each request (`scripts/pses-daemon.ps1:524`,
  `scripts/pses-daemon.ps1:538`, `scripts/pses-daemon.ps1:1761`, `scripts/pses-daemon.ps1:2327`) -- enough
  to bound the loop's lag, not to time PSES's answer, which only PSES's own log would hold
  (`scripts/pses-daemon.ps1:460`). Given `-KeepLogs`, the harness keeps three files -- the daemon log, the
  client log and the stats -- and not PSES's log (`evidence/v1.36.0/harness/measure.ps1:231`); and no step
  of the v1.36.0 freeze passed `-KeepLogs` (`evidence/v1.36.0/harness/t3-quiet-rerun.ps1:261`,
  `evidence/v1.36.0/harness/run-quant.ps1:47`, `evidence/v1.36.0/harness/runner/Run-REL6-Freeze-v2.ps1:443`).
  So section 2.5 classifies each edit from the fields the harness kept and from the code, and section 1.4's
  account of why the second edit is refused cannot be timed from the evidence.
- **v1.33.0's per-edit record, and any 5.1 record at v1.33.0**, as the table above shows.

## 3. The 000275 survey: what it proposed, and what has changed since

The survey (`docs/roadmap-ii/T3-REGRESSION-SURVEY.md`, dispatch 000275, at v1.33.0's C `6ab2d24`) found
the v1.33.0 miss to be one session in its sample of record and could not tell a low-rate defect from an
unlucky draw at that sample size (its section 5). Its section 6 proposed four things:

| # | Proposed | Where it stands at the head |
|---|---|---|
| P1 | Re-run the small-file block on a genuinely quiet host, at least three blocks of ten, before any fix | **Taken in part by the v1.36.0 freeze**, at `51724d7`: three PowerShell 7 samples of 15, two with continuous load records that met the bar and one with block-boundary readings only (section 2.1; `SLO-BASELINES.md`, "Standing at v1.36.0"). Whether that meets R12's precondition is left to Mike Andersen there, and here. |
| P2 | Move `Get-PluginVersion` off the path before the pipe accepts | **Not taken, and its premise does not hold at either commit.** The survey placed the daemon's first `Get-PluginVersion` at the session record, between the pipe and the first accept (its section 3.2). The first call is the daemon's start log line (`scripts/pses-daemon.ps1:2194`, through `scripts/lib/lsp-common.ps1:336`), before the pipe; the session record reads the cached value (`scripts/pses-daemon.ps1:2177`, `scripts/lib/lsp-common.ps1:316`). At `6ab2d24` the order is the same (`6ab2d24:scripts/pses-daemon.ps1:1462`, `6ab2d24:scripts/pses-daemon.ps1:1471`), so the survey's other option, resolving the version before the pipe is built, describes the code as it already stood. Whether the cost still falls inside segment A, as the survey measured, is not re-examined here. |
| P3 | Re-ratify T3's spread basis at N=45 | **Open as ruling R12** ("decide later", 2026-09-05; `PROGRAM.md`). Section 5. |
| P4 | Do nothing; record the miss as a single-sample event | **Not taken.** For v1.36.0, Mike Andersen ruled "T3: measure at freeze, disclose" (2026-12-07) and recorded T3 as MISSED with every sample disclosed (2026-12-16, REL6E-R1) -- not as a single-sample event. The v1.33.0 item, "T3 post-release miss", stays open in `PROGRAM.md`. |

**What has changed on the cold-start path since `6ab2d24`.**

- **Unchanged** (the citation table's last column): the readiness gate (`scripts/pses-daemon.ps1:1760`,
  `scripts/pses-daemon.ps1:1763`), the 80 ms initialization poll (`scripts/pses-daemon.ps1:594`), the warm
  start inside the loop (`scripts/pses-daemon.ps1:540`, `scripts/pses-daemon.ps1:570`), the 500 ms accept
  wait and the accept re-armed only on a later pass (`scripts/pses-daemon.ps1:2282`,
  `scripts/pses-daemon.ps1:2290`), the pipe-first order (`scripts/pses-daemon.ps1:2203`,
  `scripts/pses-daemon.ps1:2204`, `scripts/pses-daemon.ps1:2207`), the single pipe instance
  (`scripts/lib/lsp-common.ps1:4708`), and every cap: `SettleMs`, `DebounceMs`, `MaxWaitMs`,
  `InitTimeoutMs` (`scripts/pses-daemon.ps1:28`, `scripts/pses-daemon.ps1:31`,
  `scripts/pses-daemon.ps1:33`, `scripts/pses-daemon.ps1:75`), the code-action wait
  (`scripts/pses-daemon.ps1:770`), and the client's `TimeoutMs` and connect timeout
  (`scripts/lsp-client.ps1:21`, `scripts/lsp-client.ps1:22`).
- **Grown: what each process loads at start.** At `6ab2d24` the daemon loads one library before its pipe
  (`6ab2d24:scripts/pses-daemon.ps1:95`); at the head it loads three (`scripts/pses-daemon.ps1:104`,
  `scripts/pses-daemon.ps1:107`, `scripts/pses-daemon.ps1:111`), two of them new. Every hook loads the
  largest, `lsp-common.ps1`, before it reads its input (`scripts/lsp-client.ps1:28`,
  `scripts/session-start.ps1:45`). Sizes in bytes, read from git at both commits by check G3 -- a measure
  of how much is parsed, not a timing:

| File | Bytes at `6ab2d24` | Bytes at the head |
|---|---|---|
| `scripts/pses-daemon.ps1` | 108178 | 165656 |
| `scripts/lib/lsp-common.ps1` | 263073 | 485868 |
| `scripts/lib/lsp-scan-receipt.ps1` | absent | 55322 |
| `scripts/lib/lsp-policy.ps1` | absent | 81730 |
| what the daemon loads before its pipe | 371251 | 788576 |

  The time from the SessionStart hook's exit to the first answered ping, which spans that load, grew
  between the releases (section 2.6). Hook start-up, the unit section 1.4 measures the race in, loads the
  same `lsp-common.ps1`; v1.33.0 has no per-edit walls to show how much that moved.
- **Added since:** an `initialize` answered with an error is a failed start, not readiness
  (`scripts/pses-daemon.ps1:600`, dispatch 000315); the daemon bounds the request line it waits for
  (`scripts/pses-daemon.ps1:2301`, `scripts/lib/lsp-common.ps1:4805`, dispatch 000316), and the client
  builds its request before it connects (`scripts/lsp-client.ps1:166`, the same dispatch); and a Windows
  PowerShell 5.1 PSES starts with PowerShell 7's module folders taken out of its module path
  (`scripts/pses-daemon.ps1:484`, dispatch 000325), which changes what such a PSES loads at start -- the
  interval section 2.6 finds longer on 5.1.
- **Added and taken back out:** the ER3 settle rule (commit `e1dd636`, removed by `062a650`), so the settle
  wait is as it was.
- **The large file grew** by more than four fifths between the releases (section 2.3) -- it is that same
  `lsp-common.ps1` -- and the cap race moved with it: at v1.33.0 the quiet re-run's lost pass sometimes
  still settled inside the daemon's cap; at v1.36.0 it never did (sections 2.3 and 2.4).
- **What the evidence gained:** the per-edit record (section 2.1), which is what lets section 2.5 tell the
  mechanisms apart at all; and the 5.1 arm. What it still lacks is the daemon's and PSES's timeline (section
  2.7).

## 4. Fix candidates, ranked

**What T3 MET on both hosts needs, read from section 2.** On the small file, the second refusal must go:
always on Windows PowerShell 5.1, sometimes on PowerShell 7. On the large file, the one lost cap race may
stay -- T3 allows one NOT-checked edit -- but no refusal may be added before it. A fix does not need to
make the first edit checked; it must make sure the second is.

Ranked by (1) whether the candidate can reach T3 MET on both hosts as T3 is measured, (2) its risk to T1,
T2, T4, T5 and T6, and (3) its size. As `tools/freeze/slo-report.ps1` computes them: T1 counts the warm
blocks and every checked large-file edit, each session's first included, against the 5000 ms cap
(`tools/freeze/slo-report.ps1:62`), and judges the small warm block on its maxima, so one slow edit there
counts the whole block over (`tools/freeze/slo-report.ps1:71`); its verdict is
`tools/freeze/slo-report.ps1:77`. T2 counts the warm blocks and the large file's checked edits
(`tools/freeze/slo-report.ps1:85`, `tools/freeze/slo-report.ps1:88`). T4 is large-file convergence
(`tools/freeze/slo-report.ps1:104`). T5 is the daemon's and PSES's memory
(`tools/freeze/slo-report.ps1:115`). T6 is drift over a long warm run, with nothing excluded and no rise in
wall time (`tools/freeze/slo-report.ps1:125`). T3's own verdict is `tools/freeze/slo-report.ps1:99`. The
small warm block primes untimed until it sees a checked edit (`evidence/v1.36.0/harness/measure.ps1:386`),
so a change that touches only the first edits after a cold start does not reach it.

### Candidate 1 (ranked first): hold the request instead of refusing it -- daemon

- **What it changes.** The not-ready branch of the daemon's `Get-Diagnostics`
  (`scripts/pses-daemon.ps1:1760`): while the state is `'initializing'`, keep reading PSES's output
  (`scripts/pses-daemon.ps1:594`) until `initialize` is answered or a budget runs out, then analyze as
  usual; skip the synthetic warm start for that request (`scripts/pses-daemon.ps1:540`), since the
  request's own pass then warms the analyzer. Past the budget, refuse exactly as now. The held request's
  pass is then a cold-analyzer pass, a kind not on record: every small-file `analysisMs` in section 2.2 was
  taken after a warm start. By the code's own note the analyzer's first use costs about 0.77 s warm and
  2.2 s on a cold machine on top of the per-file pass (`scripts/pses-daemon.ps1:552`). The budget must
  leave room for that, the code-action wait (`scripts/pses-daemon.ps1:790`) and the connect inside the
  client's cap (`scripts/lsp-client.ps1:21`, `scripts/lsp-client.ps1:220`). The alternative is to keep the
  warm start and size the budget to include its wait.
- **Effect and reach.** A request that arrives during start-up waits for readiness instead of costing an
  edit. PowerShell 7: no second refusal can happen while the first edit is held, and the first edit is
  checked whenever PSES is ready within the budget. Windows PowerShell 5.1: the first edit is held; if
  readiness comes too late for it, it is refused at the end of the budget -- still one NOT-checked edit --
  and the second edit arrives the budget and a hook start-up after the first. With a budget longer than about
  one refused edit's wall, that is later than the point by which every 5.1 session in the evidence was ready
  (section 2.6). Large file: no change while its first request keeps arriving after readiness. **It can
  reach T3 MET on both hosts** as long as a held edit that misses its budget is refused before the client's
  cap and the loop is free again before the next edit connects. How much room there is depends on PSES's
  ready time, which the evidence does not hold (section 2.7); the proof below measures it.
- **T1:** none expected -- the change runs only while the state is `'initializing'`, before any warm block
  -- unless a large-file request is held and then checked; its round trip then enters T1's large-file count
  (`tools/freeze/slo-report.ps1:62`). **T2:** a held cold edit's wall grows from a refusal's towards the
  hook's start-up plus the cap; T2 counts only warm blocks and the large file's checked edits, so it moves
  only if a held large-file first edit becomes checked (`tools/freeze/slo-report.ps1:85`). **T4, and T3 on
  the large file:** if a held large-file request's pass outlives the client's cap, the loop is still busy
  when the next edit tries the single pipe instance (`scripts/lib/lsp-common.ps1:4708`; two connect
  attempts, `scripts/lsp-client.ps1:192`), and that edit can also come back NOT checked -- two in one
  session. This needs a large-file request to arrive during start-up, which the evidence does not show on
  this host, but a slower host could. **T5:** none expected; no process or cache is added. **T6:** none
  expected; the change ends at readiness, before the long warm run.
- **Other.** While a request is held the loop serves nothing else, so a `ping` (doctor, the harness) or a
  `shutdown` (SessionEnd) waits up to the budget.

### Candidate 2: ask again while refused -- client

- **What it changes.** After `Get-Diagnostics` (`scripts/lsp-client.ps1:640`), when the daemon answers from
  its gate (`path = 'daemon-incomplete'`, `scripts/pses-daemon.ps1:1763`), wait briefly and ask again within
  the cap, stopping once what is left cannot fit a pass. The relaunch path's retry loop
  (`scripts/lsp-client.ps1:685`) is not the model for that bound: it checks the hook's total time, but each
  attempt in it gets a full cap of its own (`scripts/lsp-client.ps1:687`), so it can run past the cap. The
  gate's answer is not specific to start-up either: the same branch answers while PSES is being restarted
  and, once restarts are exhausted, for the rest of the session (`scripts/pses-daemon.ps1:720`,
  `scripts/pses-daemon.ps1:737`). Keyed on that path, every such edit would wait up to the cap before its
  banner; a re-ask for start-up only needs a signal of its own in the answer, which is a protocol change.
- **Effect and reach.** As candidate 1, with more delay: up to one wait interval per re-ask, each a fresh
  connection, so the loop stays free between them and flips state between requests (section 1.4). One
  difference: a re-ask that lands just after readiness meets the warm start (`scripts/pses-daemon.ps1:540`)
  before the accept is armed again (`scripts/pses-daemon.ps1:2290`, `scripts/pses-daemon.ps1:2281`), and
  waits in its connect inside its cap (C). **It can reach T3 MET on both hosts** under candidate 1's
  condition, with that wait inside the budget.
- **T1:** none expected (it changes only edits the gate answers). **T2:** as candidate 1. **T4, and T3 on
  the large file:** the last re-ask can start a pass that outlives the cap, as in candidate 1. **T5:** none
  expected. **T6:** none expected.
- **Other.** Every edit the gate answers -- at start, during a restart, after the restart budget is spent --
  waits up to the cap instead of returning at once, unless the signal is start-up's alone. A scan waits for
  its daemon's session record to read `'ready'` before its first file (`scripts/lib/lsp-scan-common.ps1:1400`),
  and `'ready'` is written before the warm start (`scripts/pses-daemon.ps1:539`), so no scan file meets the
  start-up refusal; a scan meets the re-ask only after its PSES has died, within its own client cap
  (`scripts/lib/lsp-scan-common.ps1:1153`).
- **Why it ranks second.** It reaches the same result with more delay and more connections, and it puts
  start-up knowledge in the client that the daemon already has.

### Candidate 3: notice readiness at once -- daemon

- **What it changes.** Before refusing, read PSES's output once more (`scripts/pses-daemon.ps1:594`), and
  while initializing wait a much shorter time for a client (`scripts/pses-daemon.ps1:2282`), so an answer to
  `initialize` that has already arrived is never behind a refusal (section 1.4).
- **Effect and reach.** It removes only the loop's own lag, not PSES's time. On PowerShell 7 it removes
  the second refusals that fell inside that lag; the evidence cannot say how many did (section 2.7). On
  Windows PowerShell 5.1 there is no evidence it is enough: every session refused a second time (section
  2.6). **It cannot be shown to reach T3 MET on both hosts alone**; it is proved only together with
  candidate 1 or 2.
- **T1, T2, T4, T5, T6:** none expected; nothing after `'ready'` changes and nothing warm is touched.
- **Other.** If readiness is noticed on a request, the warm start runs first (`scripts/pses-daemon.ps1:540`)
  and that request waits for it, so it belongs with candidate 4.

### Candidate 4: let the warm start yield to a waiting request -- daemon

- **What it changes.** Run the warm start (`scripts/pses-daemon.ps1:540`, `scripts/pses-daemon.ps1:570`)
  only when no client is waiting, or let the first real request take its place.
- **Effect and reach.** No NOT-checked edit on record comes from the warm start (section 2.5), so alone it
  does not move T3 towards MET; it shortens the first checked edit and makes candidates 1 and 3 safer. It
  can move T3 the other way: where the first real request takes the warm start's place, that pass carries
  the analyzer's first-use cost (`scripts/pses-daemon.ps1:552`) inside the client's cap, and on a slow host
  it can lose the cap race and add a NOT-checked small-file edit with the cap race's signature -- exactly
  what T3 counts. **It cannot reach T3 MET on both hosts alone**; it is proved only together with candidate
  1 or 3.
- **T1:** none expected; the small warm block primes until it sees a checked edit, so the analyzer is warm
  before timing starts (`evidence/v1.36.0/harness/measure.ps1:386`). **T2:** none expected, for the same
  reason. **T4:** the large file's first post-ready pass already loses the cap race at v1.36.0; a cold
  analyzer makes it no more likely to converge later. **T5, T6:** none expected.

### Candidate 5: start PSES sooner -- daemon and SessionStart

- **What it changes.** Start PSES before the session record is written (`scripts/pses-daemon.ps1:2204`,
  `scripts/pses-daemon.ps1:2207`) -- which saves only that record's serialization and write, not the version
  read, which comes earlier (`scripts/pses-daemon.ps1:2194`) -- or before the daemon loads its libraries
  (`scripts/pses-daemon.ps1:104`), or launch the daemon before the bootstrap steps when the bundle is
  already present (`scripts/session-start.ps1:237`, `scripts/session-start.ps1:299`).
- **Effect and reach.** Readiness moves earlier by part of the daemon's own start-up, a cost the evidence
  does not record. **It cannot be shown to reach T3 MET on both hosts alone**; it is proved only together
  with candidate 1 or 2.
- **T1, T2, T4, T5, T6:** none expected; the reorderings move start-up work, not steady-state work.
- **Other.** Pipe-first (dispatch 000028) exists so that no edit ever finds no pipe; any reordering must
  keep the pipe before the first request can arrive, and launching before the bootstrap must keep a missing
  bundle visible as `'unavailable'`. Launching before the bootstrap also meets two concrete obstacles.
  SessionStart reaps any daemon of this session it finds (`scripts/session-start.ps1:286`,
  `scripts/session-start.ps1:208`), and it does so between the bootstrap and the launch: a daemon launched
  earlier would have written its record by then and be killed, and a previous daemon still holding the
  single pipe would make the new one's pipe creation fail. So the launch must stay after the reap, or the
  reap must change. And a PSES started before the bootstrap runs from folders the bootstrap renames or
  removes when a pinned version changes (`scripts/ensure-pses.ps1:201`, `scripts/ensure-pssa.ps1:374`),
  which open files block on Windows; "already present" must be the bootstrap's own markers
  (`scripts/ensure-pses.ps1:34`, `scripts/ensure-pssa.ps1:73`).

### Candidate 6: check the first edits in the client -- client

- **What it changes.** While the daemon starts, run PSScriptAnalyzer in the hook's own process for the
  edited file.
- **Effect and reach.** It could reach T3 MET on both hosts -- the first edits would no longer depend on
  the daemon -- but by checking those edits with a different analyzer instance and settings path than every
  later edit, and by loading the analyzer into every cold hook.
- **T1, T4, T6:** none expected; warm and large-file edits go to the daemon as now. **T2:** not expected to
  move, as it counts warm blocks, though every cold-start edit's wall grows by the analyzer's load.
  **T5:** the analyzer would run in the hook process, which T5, counting the daemon and PSES, does not
  measure.
- **Other.** The status a user sees would mean two things. Ranked last.

### Not ranked as fixes

- **Raising the `timeoutMs` default** (`scripts/lsp-client.ps1:21`) acts on the cap race (B), not on the
  refusals (A) that make sessions go over one. T1 is defined against the shipped 5000 ms cap
  (`SLO-BASELINES.md`, section 9), so this moves a target's basis.
- **Changing the harness's pacing, or what T3 counts,** changes the measurement or the target. Those are
  Mike Andersen's, and R12 is part of that question (section 5).

### How a quiet-host freeze with `tools/freeze` would prove a candidate

The plan proves candidate 1 or 2, alone or with candidates 3 to 5 alongside; candidates 3 to 5 alone cannot
pass it, and a freeze of one of them alone would show only whether it moved the count.

- **Samples.** At the fix commit, three T3 samples of 15 on PowerShell 7 (ten small-file and five
  large-file sessions each, the blocks' defaults: `tools/freeze/measure.ps1:666`,
  `tools/freeze/measure.ps1:668`). The v1.36.0 freeze took two of its three with `t3-quiet-rerun.ps1` and
  one with `run-quant.ps1` (`evidence/v1.36.0/README.md:113`). On Windows PowerShell 5.1, the same blocks
  with `-HostExe powershell`, as the runner's arm runs them once
  (`tools/freeze/runner/Run-REL6-Freeze-v2.ps1:465`), three times if R12's basis applies to 5.1.
- **Hosts and bar.** One host, meeting the quiet bar for every block on both hosts.
  `tools/freeze/t3-quiet-rerun.ps1` gates and samples PowerShell 7 blocks only: it runs `measure.ps1` under
  `pwsh` with no `-HostExe` (`tools/freeze/t3-quiet-rerun.ps1:263`, `tools/freeze/t3-quiet-rerun.ps1:264`;
  its bar, `tools/freeze/t3-quiet-rerun.ps1:49`). A 5.1 block run on its own records load only at its
  boundaries, as the v1.36.0 arm did (`evidence/v1.36.0/README.md:114`); it is shown quiet only inside the
  runner, under its whole-freeze sampler, or once `t3-quiet-rerun.ps1` takes a `-HostExe` -- a change to
  `tools/freeze`. Mike Andersen may also choose whether the 5.1 bar is the arm as it ran (hooks under
  `powershell.exe`) or the configuration a user runs (hooks under `pwsh`, the rest under `powershell`;
  section 2.6).
- **Keep the logs, PSES's included.** Give each block `-KeepLogs` (`tools/freeze/measure.ps1:39`), which no
  freeze step passes, and extend what it keeps (`tools/freeze/measure.ps1:231`) to PSES's own log, so each
  session records when `initialize` was sent, when PSES answered, when the loop noticed, each refusal and
  request, how long the warm start took and which path answered each edit. Both are changes to
  `tools/freeze` for the fix's dispatch; timing PSES's answer from the daemon log instead would need a log
  line where the answer is read (`scripts/pses-daemon.ps1:372`), a runtime change.
- **Watch past the first checked edit.** The small-file block stops at its first checked edit
  (`evidence/v1.36.0/harness/measure.ps1:451`), and the verdict judges the cold-start clause there only as
  "not checked at most edits minus one" (`tools/freeze/t3-render-result.ps1:121`), which holds by
  construction. A candidate that changes what happens right after readiness (1, 3, 4) needs the small-file
  block to run some edits past the first checked one, so that a NOT-checked edit there would show -- a
  change to `tools/freeze`. Until then only the large-file block tests the clause.
- **RED control.** The same measurement at the base must still go over one on Windows PowerShell 5.1, as
  every small-file session did at v1.36.0, or the harness is not discriminating on that host that day.
- **Pass condition.** On both hosts, every session has at most one NOT-checked edit and every NOT-checked
  edit comes before the session's first checked edit, on the basis R12 settles (section 5); and T1, T2,
  T4, T5 and T6 are met by `run-quant.ps1` and `slo-report.ps1` at the fix commit
  (`tools/freeze/slo-report.ps1:77` to `tools/freeze/slo-report.ps1:125` as cited above).
- **For candidates 1 and 2.** Record each held or re-asked edit's wall and `analysisMs` -- the held pass is
  a cold-analyzer pass (candidate 1) -- and whether any large-file session gains a second NOT-checked edit;
  and run one stress case in which PSES answers `initialize` late (a test seam in the fix), to show that the
  budget's fallback still leaves at most one.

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

The run window is the load sampler's span over the two blocks; the quiescence pre-flight, the staging of
the commit and the equality proofs come on top.

### 5.3 What each basis would have read

| Basis | At v1.33.0 (`6ab2d24`) | At v1.36.0 (`51724d7`, PowerShell 7) |
|---|---|---|
| N=15, the sample of record, every session at most one (as ratified) | MISSED (1 of 15) | MISSED (1 of 15) |
| N=15, whichever single sample is judged | MISSED either way (quiet re-run 1 of 15; loaded reading 6 of 15) | MISSED, MISSED or MET (1, 1 or 0 of 15) |
| N=45 at one commit, every session at most one | MISSED on any set that includes the 15 compliant sessions (1 of them over one); 15 compliant sessions exist at `6ab2d24`, not 45 | MISSED (2 of 45) |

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
| v1.36.0, small file only, all three PowerShell 7 samples | 2 of 30 | 6.7% | 0.8% - 22.1% |
| a future clean N=45 sample | 0 of 45 | 0.0% | 0.0% - 7.9% |
| v1.36.0 Windows PowerShell 5.1 arm | 10 of 15 | 66.7% | 38.4% - 88.2% |

And what spread zero asks of a sample, if every session goes over one independently at the same rate. The
pooled rate mixes two fixtures that section 2 shows behave differently -- every session over one was a
small-file session -- so the small-file rate is shown beside it:

| Sample, and the rate assumed | Probability the sample reads spread zero | Largest per-session rate at which it reads spread zero nine times in ten |
|---|---|---|
| 15 sessions, at the pooled rate (2 of 45) | 50.6% | 0.7% |
| 45 sessions, at the pooled rate | 12.9% | 0.2% |
| 10 small-file sessions, at the small-file rate (2 of 30) | 50.2% | 1.0% |
| 30 small-file sessions, at the small-file rate | 12.6% | 0.4% |

These tables assume sessions are independent and alike within the rate assumed. The evidence does not
test that: the sessions over one fell in different samples on different runs, and section 2.6 found no
recorded timing that separates them. They describe what a sample size can distinguish; they do not say
what the rate is.

### 5.5 The options

Stated as options, each with what it costs and what follows from it. None is recommended here. The survey
called widening the sample to N=45 itself a change to the target (its section 6, P3); this brief does not
draw a line between a change of basis and a change of target, and treats options B and C alike as changes
to what T3 is judged on.

- **Option A -- keep the ratified basis: N=15, spread zero, judged on the sample of record.** *Costs:*
  nothing beyond the freeze as it runs. *What follows:* MISSED at v1.33.0 and at v1.36.0 on the samples of
  record; at v1.36.0 the reading turns on which sample is of record (section 5.3), and at the pooled rate a
  sample of the ratified size reads spread zero about half the time (section 5.4).
- **Option B -- N=45 at one commit, spread zero kept.** *Costs:* three T3 samples on PowerShell 7 at each
  release, and three on Windows PowerShell 5.1 if the basis applies to it; each about one sample's run
  window plus its pre-flight and staging (section 5.2). *What follows:* MISSED at v1.36.0, and MISSED at
  v1.33.0 on any set of sessions that includes its compliant ones (section 5.3); a fix must reach a smaller
  per-session rate to pass nine times in ten (section 5.4).
- **Option C -- N=45 with a stated tolerance** (a count of sessions over one, or an upper bound on the
  per-session rate at a stated confidence). *Costs:* as option B, and a new line to ratify. *What follows:*
  the reading at v1.33.0 and v1.36.0 depends on the line chosen (sections 5.3 and 5.4).
- **Option D -- decide later again.** *Costs:* nothing now. *What follows:* R12, deferred once already on
  2026-09-05, stays open; until it is ruled, the next freeze's T3 is read on the ratified basis -- option A
  by default -- and the "T3 post-release miss" item stays open beside it.

Whichever option is taken, two questions sit next to it: whether the same basis applies to Windows
PowerShell 5.1 (section 5.3), and whether the v1.36.0 samples meet R12's precondition (section 5.1).

### 5.6 What this brief does not decide

It does not rule R12, re-ratify T3, move T3's target, change which sample is of record, or set a standing
rule for which samples count. Those are Mike Andersen's.

## 6. What this document deliberately did not do

- **No runtime, test, tool or workflow change**, including none of the candidates in section 4 and none of
  the `tools/freeze` changes the proof plan needs.
- **No measurement of any kind.** Every figure is read from the shipped evidence; the host this was written
  on was not quiet, so nothing was timed.
- **`SLO-BASELINES.md`, `PROGRAM.md` and the T3 target are untouched**, the verdicts of record for v1.33.0
  and v1.36.0 stand, and no earlier standing block is re-rendered.
- **No ruling.** Section 4 ranks and section 5 sets out options; both are Mike Andersen's to decide.
