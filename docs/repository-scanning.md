# Repository and CI validation

The same diagnostics engine, run as a standalone gate over a path instead of over the file Claude
just edited. Summarized in
[README, Repository and CI validation](../README.md#3-repository-and-ci-validation-opt-in); this
page is the full text.

The same diagnostics engine is also a standalone gate. `scripts/lsp-scan.ps1` runs over a path --
one file or a whole directory -- and emits **SARIF 2.1.0** for GitHub code scanning, or a
human-readable text report.

```powershell
# Scan a directory, emit SARIF for code scanning (the default format):
pwsh -File scripts/lsp-scan.ps1 ./src -OutputPath results.sarif

# Scan a single file, human-readable text:
pwsh -File scripts/lsp-scan.ps1 ./build.ps1 -Format text

# Fail the build (exit 2) if any warning-or-worse finding is present:
pwsh -File scripts/lsp-scan.ps1 ./src -Format text -FailOn warning

# Apply an organization policy to the whole analysis, and certify that it was applied:
pwsh -File scripts/lsp-scan.ps1 ./src -OrgPolicyPath C:\policy\org.psd1 -PolicyMode closed
```

**One engine, in-agent and in-CI.** The scan is a *sibling* invocation of the exact path the
PostToolUse hook uses -- same warm daemon, same `scripts/lsp-client.ps1`, same pinned
SHA-256-verified analyzer -- so a finding is identical whether it surfaces while Claude edits or
in your CI, for a file analyzed under the same settings file. A scan resolves that file the way the
edit hook does in a Claude Code session whose working directory is the repository root: walking up from
the file to the repository root (dispatch 000324,
[below](#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01)). A session started in a
subdirectory stops the hook's walk at that subdirectory, so a settings file above it governs a scan
of the file but not that session's edits (measured through the real hooks on both hosts). A test
(`tests/PowerShellLsp.SarifScan.Tests.ps1`) runs the whole correctness corpus through the scan entry
point and asserts its findings match the in-agent snapshots exactly. Since dispatch 000324 a file on a
drive-letter path whose name holds a character such as `(`, `&`, `'` or `[` is analyzed on both paths
like any other: the daemon used to spell such a name in a document URI differently from PowerShell
Editor Services, so the analysis never settled and the file was never analyzed -- on Windows
PowerShell 5.1 a name holding `! $ & ' ( ) + , ; = @`, and on PowerShell 7 `[` and `]` too. A file on
a UNC path (`\\server\share\...`) is spelled by .NET as before; how PowerShell Editor Services spells
one was not measured.

Only `.ps1` / `.psm1` / `.psd1` are scanned; a directory recurses by default (`-NoRecurse` limits
to the top level). Severity maps honestly to SARIF's four levels (Error -> `error`, Warning ->
`warning`, Information and Hint -> `note`; nothing maps to `none`, and an unknown severity maps to
`warning` so a finding is never silently dropped). Exit codes: `0` completed, `2` `-FailOn`
threshold met, `3` usage error, `4` scan incomplete (an unanalyzed file, or a directory below the scan
root that the scan could not list, is never reported clean --
[below](#a-directory-the-scan-could-not-list-dispatch-000313)) --
or, for a managed scan (`-PolicyMode closed`), NOT CERTIFIED: the scan cannot vouch that the declared
policy was applied ([below](#policy-the-full-main-pass-and-managed-scans)).

## Completion receipts: when a file counts as analyzed

A file counts as analyzed **only** when the scan holds positive evidence that its analysis
completed. Silence is not evidence: a healthy clean pass is silent on the edit path by design, so
"the child said nothing" cannot tell a clean file from a child that never ran the analysis.

For each file the scan mints a fresh request id and asks the client, in its hook payload, to write
a **completion receipt** (`scripts/lib/lsp-scan-receipt.ps1`; schema in
[`scan-receipt.schema.json`](scan-receipt.schema.json)). The daemon answers that request with the id
echoed and a binding of what it actually analyzed: the normalized path, the SHA-256 of the exact bytes
it read and handed to PSES, whether the pass settled and whether PSScriptAnalyzer was available. The
scan then validates the receipt:

- the request id and the file are the ones it asked about;
- the bytes the daemon consumed are the file's bytes on disk, read by the scan just before and just
  after the analysis (a file that changed or vanished meanwhile is not certified);
- the receipt's own facts support what it claims (a well-formed receipt that says `degraded` and
  `complete` is refused -- a valid envelope proves nothing on its own);
- the finding records read back match the receipt's count and digest (the digest covers each
  message, so a transport that dropped messages cannot pass);
- the child exited on its own with exit code 0.

A receipt carries two separate fields. **status** is one of the four public tokens
([CONTRACT.md](../CONTRACT.md) 1.2) and means what it means on the edit path. **completeness** is an
additive, scan-only field:

| status | what ran | completeness | counted as analyzed |
|---|---|---|---|
| `ok` | settled PSScriptAnalyzer pass over bound bytes | `complete` | yes |
| `ok` | the file does not parse (parser short-circuit) | `partial` (`parse-errors`) | no -- findings reported, exit 4 |
| `ok` | the byte pre-pass stopped the analysis (smart punctuation) | `partial` (`pre-pssa-short-circuit`) | no -- findings reported, exit 4 |
| `ok` | a per-file cap or an edit-range scope applied | `partial` | no |
| `degraded` | parser-only pass, PSScriptAnalyzer absent | `partial` (`pssa-unavailable`) | no |
| `incomplete` | the pass did not settle | `failed` (`analysis-not-settled`) | no |
| `unavailable` | PSES could not start, or managed policy refused | `failed` | no |
| (none) | no receipt, an unreadable one, or one for another request, file or bytes | `failed` | no |
| (none) | nothing: a directory below the scan root that the scan could not list (`directory-unreadable`) | -- | no -- the directory is named, exit 4 |

Every file that is not complete is named in the INCOMPLETE report with machine reason codes -- on
stderr, in text mode, and in the SARIF `invocations[].toolExecutionNotifications[]` entry for the
file (in the message text and in a `properties.reasons` array). The full code list, with what each
means, is the reason table in `scripts/lib/lsp-scan-receipt.ps1`; the one reason outside it is
`directory-unreadable` (next). Findings from a file that is not complete are still reported; they are
simply never presented as a complete result.

### A directory the scan could not list (dispatch 000313)

A directory below the scan root that the listing cannot read -- one the current user is denied
listing -- is **not analyzed**: whatever it holds was never seen (owner ruling ER1-R4). It is named
the way an unanalyzed file is, with a trailing `/` and the reason `directory-unreadable`: on stderr
(`... and N directory(ies) could NOT be listed -- scan is INCOMPLETE`, then `  <dir>/ (directory could
not be listed; reasons: directory-unreadable)`), in the text report, and in a SARIF not-analyzed
notification (`powershell-lsp: could not list <dir>/ ...`, with `properties.reasons`
`directory-unreadable`). The scan exits `4` with `executionSuccessful=false`, and a managed scan is NOT
CERTIFIED with `analysis-incomplete`, the directory listed among its files exactly as a file with no
receipt is (under a usable policy it also carries `policy-evidence-missing`); when the target holds no
readable PowerShell file at all, the verdict names `analysis-empty` beside them. `directory-unreadable` is a
reason for display beside such a path, not a receipt reason, so it is not in the receipt reason table.
Before dispatch 000313 such a directory simply vanished from coverage: the scan exited `0` and a managed
scan certified the files it happened to see. A tree whose directories are all readable scans exactly as
before.

A directory the host cannot address is one it could not list. Under Windows PowerShell 5.1 a directory
whose path is longer than 260 characters, or whose name ends in a dot or a space, cannot be enumerated, and
the scan names it the same way (measured); PowerShell 7 lists such a directory and scans what it holds.

Two cases keep their earlier behavior, measured on Windows PowerShell 5.1 and PowerShell 7:

- **The scan root itself.** A root the user cannot list reads as a target that holds no PowerShell file:
  an unmanaged scan says so on stderr and exits `0` with `executionSuccessful=true`, and a managed scan is
  NOT CERTIFIED with `analysis-empty`. Point a gate at a directory it can list.
- **Something that is not a directory.** A file the user cannot read is still listed; its own analysis
  then fails and it is named not analyzed with its receipt reasons (`source-vanished` among them), exit
  `4`. No listing failure on something that is not a directory was observed.

**What a receipt does not certify.** The configuration the daemon was launched with is recorded as
*observed* and the receipt marks it **unbound**. Since dispatch 000314 a scan declares eight of its
children's knobs (below), but binding that declaration into the receipt is separate, later work (A3). Since schema version 2 (dispatch 000305) a receipt also carries the policy
application evidence each party recorded -- `policy.state` `observed` -- but that is evidence, never a
verdict: a receipt that claims its policy `verified` or `certified` is malformed, and only a managed
scan certifies, from that evidence (next section). Engine versions are the ones the daemon reads from the PSES and
PSScriptAnalyzer module manifests it launches with, or `unknown` -- never a pinned value standing in
for an observation; the version PSES loaded in-process is not queried. A scan child's output is held
in memory while it is drained, so a pathological child that writes without limit costs memory up to
the per-file cap.

## Policy: the full main pass and managed scans

**`-OrgPolicyPath` governs the whole analysis** (dispatch 000305; owner ruling O03). The scan resolves
the policy once ([`scripts/lib/lsp-policy.ps1`](../scripts/lib/lsp-policy.ps1), through the same reader
the edit hook uses) and hands the declared path to every child it starts, removing any ambient
`orgPolicy` under every spelling first: the daemon merges `RequiredRules` into the rules PSES runs, and
each file's hook applies `ExcludeRules`, `SeverityOverrides` and `ProhibitedSuppressions` -- exactly as
while editing -- before the scan's own suppression re-surfacing pass runs. Before this release the flag
drove only that last pass. A scan given `-OrgPolicyPath` reports the policy in its SARIF
(`runs[0].invocations[0].properties.policy`: the mode, the declared path and file hash, the **policy
identity** `effective.sha256`, member counts, obligations and the verdict) and in the text report's
`Policy:` lines; a scan without it, unmanaged, emits exactly what it always did. The canonical
identity's hashing rules are in [configuration](configuration.md#policy-identity-and-application-evidence-dispatch-000305).

**`-PolicyMode closed` is the managed mode, and only when given explicitly** (owner ruling Q03, dispatch
000306). `POWERSHELL_LSP_POLICY_MODE` keeps its interactive fail-closed meaning and never makes a scan
managed, so `/powershell-lsp:scan` -- which has no policy option -- is always unmanaged. A managed scan
is **CERTIFIED** only when every one of these holds; each failure is named by its code on stderr, in
the text report, and as a SARIF `toolExecutionNotifications` entry with `properties.reason`, and the
scan exits `4` with `executionSuccessful=false`:

| Code | The scan refuses because |
|---|---|
| `policy-not-declared` | no `-OrgPolicyPath` -- a managed scan needs a declared policy (an interactive edit with no policy is still a no-trigger) |
| `policy-file-missing`, `policy-path-relative`, `policy-unreadable`, `policy-integrity-*` | the declared policy cannot be used (the same degrades the edit hook fails closed on) |
| `config-ambient` | a `CLAUDE_PLUGIN_OPTION_*` that changes analysis (rule lists, threshold, cap, settings, ruleset, profile, host, ...) reached the scan from its environment |
| `analysis-incomplete` | a file has no COMPLETE receipt |
| `analysis-empty` | the target holds no PowerShell file, so nothing shows the policy was applied (an unmanaged scan of such a target still exits `0`) |
| `policy-settings-nested` | the scanned tree holds a `PSScriptAnalyzerSettings.psd1` in a subdirectory below the scan root, so the settings the repository declared did not govern every file ([below](#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01)) |
| `policy-settings-above-root` | no repository root (a directory holding a `.git` entry) lies at or above the scan root, so the settings lookup stops at the scan root, and a `PSScriptAnalyzerSettings.psd1` in a directory above the scan root -- which a scanned file has no nearer settings file than -- was not consulted; the warning names it ([below](#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01)) |
| `policy-scan-root-aliased` | the scan root is reached through a junction, a symbolic link or a substituted or mapped drive, and the settings walk from its final path and the walk from the path as given disagree in either direction -- one finds a repository root or a settings file that the other does not -- or its final path could not be read; the warning names both paths and what each walk found ([below](#a-scan-root-reached-through-a-link-and-a-settings-path-read-as-a-wildcard-owner-rulings-rel2-r4-and-rel2-r5)) |
| `policy-settings-path-wildcard` | the settings file path the daemon handed PSES holds `*`, `?`, `[` or `]`, which PSScriptAnalyzer reads as a wildcard, because no copy of the file at a path without one could be made -- so the file that governed may not be the one resolved ([below](#a-scan-root-reached-through-a-link-and-a-settings-path-read-as-a-wildcard-owner-rulings-rel2-r4-and-rel2-r5)) |
| `policy-evidence-missing` | a file's receipt carries no application record from the hook or the daemon -- or the daemon's record says it has applied nothing: still `pending`, or `settings-unresolved` (its settings resolution threw, so nothing was handed to PSES), or it carries no settings verdict |
| `policy-disagreement` | the hook or the daemon applied a policy whose identity differs from the declared one |
| `policy-activation-unsupported` | `RequiredRules` could not be activated: the running PSES version is not one the pinned default list was verified for |
| `policy-merge-write-failed` | the merged settings file could not be written and read back intact |
| `policy-activation-not-delivered` | the merged settings were not pushed to PSES, or the settings file changed after they were |
| `policy-settings-rejected` | PSScriptAnalyzer would reject, or could not read, a settings file the analysis rests on -- the repository's, or the merged one ([below](#settings-files-the-analysis-rests-on-dispatch-000306)) |
| `policy-settings-ansi-decoded` | the daemon ran under Windows PowerShell 5.1, and the settings file it resolved has no byte order mark and holds a byte above 0x7F, which 5.1 reads in the system ANSI code page -- so the analysis may not rest on the settings as the repository wrote them ([below](#settings-files-the-analysis-rests-on-dispatch-000306)); save the file with a byte order mark |
| `policy-settings-not-utf8` | the daemon ran under PowerShell 7, and the settings file it resolved has no byte order mark and its bytes are not valid UTF-8 (a strict UTF-8 decode fails), which PowerShell 7 reads as UTF-8 with U+FFFD for each byte sequence that is not -- so the analysis may not rest on the settings as the repository wrote them ([below](#settings-files-the-analysis-rests-on-dispatch-000306)); save the file as UTF-8 with a byte order mark |
| `policy-settings-bom-invalid` | the settings file the daemon resolved has a byte order mark (UTF-8, UTF-16 or UTF-32) and its bytes after the mark are not valid in the encoding the mark names (a strict decode in that encoding fails), which Windows PowerShell 5.1 and PowerShell 7 alike do not read as written -- so the analysis may not rest on the settings as the repository wrote them ([below](#settings-files-the-analysis-rests-on-dispatch-000306)); save the file as UTF-8 with a byte order mark |
| `policy-required-rule-cannot-run` | a rule the policy requires cannot run under the merged settings handed to PSES, by the daemon's static check (`requiredRules.cannotRun`): a code with no rule behind it (decided only while the settings carry no `CustomRulePath`; see below), one a repository pattern beside a `CustomRulePath` still excludes, or a configurable rule whose entry in the merged `Rules` does not set `Enable = $true` |
| `policy-suppression-pass-failed` | the `ProhibitedSuppressions` re-surfacing pass could not run |
| `config-observed-mismatch` | the daemon reports an analysis configuration other than the scan's declared one |
| `engine-unknown` | the engine versions could not be observed |

**Not required is not failed.** A policy with no `RequiredRules` needs no merged settings, one with no
prohibitions needs no suppression pass; the daemon reports `not-required` and the scan certifies.

**A required rule that cannot run is refused** (dispatch 000307, review finding B1b-OOB2-R04; owner
rulings RV-02 and RV-03, correction round 1, and RR-01, correction round 2). When the daemon finds the
merged settings it hands PSES cannot run a required rule -- a code with no rule behind it, such as a
misspelled built-in name or a custom rule no `CustomRulePath` supplies; one a repository pattern beside a
`CustomRulePath` still excludes; or a configurable rule, however `RequiredRules` spells it, whose entry in
the merged `Rules` under its canonical name does not set `Enable = $true` (a backstop: the merge switches
every required one on) -- its evidence names it (`requiredRules.cannotRun`) and its log says so, every scan
says so on stderr (`lsp-scan: warning: a rule the policy requires cannot run under the settings PSES was
handed (PSAvoidGlobalVarz: no rule of that name), ...`), and a managed scan is NOT CERTIFIED with
`policy-required-rule-cannot-run`. An unmanaged scan only warns; the edit hook stays silent. **A code with
no rule behind it is refused only while the settings carry no `CustomRulePath`:** beside one, any code that
is not a built-in rule name, a misspelled built-in name included, is treated as a possible custom rule and
is not refused (leg A3; measured on Windows PowerShell 5.1 and PowerShell 7: `PSAvoidGlobalVarz` beside a
`CustomRulePath` certifies).

**Unmanaged stays unmanaged.** Without `-PolicyMode closed` nothing is certified or refused: an unusable
`-OrgPolicyPath` is a warning on stderr and the findings are reported without it (fail-open, as
before), a failed merged-settings write simply leaves the required rule inactive, and a settings file
PSScriptAnalyzer would reject is a warning on stderr while the findings come from PSES's default rules
instead ([below](#settings-files-the-analysis-rests-on-dispatch-000306)). The local
severity-threshold boundary ([configuration](configuration.md#severityoverrides----how-an-organization-states-a-requirement))
applies to developer assistance only; a managed scan declares `Hint` and refuses anything else.

**What certification does and does not prove.** It proves that, at each file's analysis, the hook and
the daemon both applied the policy whose identity the scan resolved; that a required rule's merged
settings were written, verified and handed to PSES; that the settings file PSES reads still hashed to
what was written; and -- since dispatch 000306 -- that the daemon found every settings file the analysis
rests on, the repository's and the merged one, to be one PSScriptAnalyzer accepts, by the checks
[below](#settings-files-the-analysis-rests-on-dispatch-000306); and -- since dispatch 000307's
correction round 1 -- that the merged settings can run every required rule by the daemon's static check,
and that the scanned tree held no `PSScriptAnalyzerSettings.psd1` below the scan root
([below](#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01)); and -- since dispatch 000309 -- that under
Windows PowerShell 5.1 the settings file the daemon resolved is not one 5.1 reads in the system ANSI code page, and
that the merged file holds the merge's text exactly, a text that cannot be written as UTF-8 never being written
([below](#settings-files-the-analysis-rests-on-dispatch-000306)); and -- since dispatch 000310 -- that under
PowerShell 7 the settings file the daemon resolved is not one without a byte order mark whose bytes are not valid
UTF-8 ([below](#settings-files-the-analysis-rests-on-dispatch-000306)); and -- since dispatch 000311 -- that under
either host the settings file the daemon resolved is not one with a byte order mark whose bytes after the mark are
not valid in the encoding the mark names ([below](#settings-files-the-analysis-rests-on-dispatch-000306)); and -- since
dispatch 000324 -- that the settings file the daemon resolved is the nearest one walking up from the first analyzed file
to the repository root, or, where no repository root lies at or above the scan root, that no
`PSScriptAnalyzerSettings.psd1` above the scan root was left out while a scanned file had no nearer one
([below](#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01)), and that the `ProhibitedSuppressions` pass
re-surfaced from every analyzed file, whatever its name holds
([configuration](configuration.md#prohibitedsuppressions----forbidding-a-suppression-enforced-two-ways-dispatch-000294)); and
-- since dispatch 000325 -- that the scan root is not one whose final path leads the settings walk to a repository root or
a settings file the path as given does not (and -- since dispatch 000326 -- nor one whose path as given leads it to a
repository root or a settings file its final path does not), and that the settings file PSES was handed is the file the
daemon resolved, whatever its path holds ([below](#a-scan-root-reached-through-a-link-and-a-settings-path-read-as-a-wildcard-owner-rulings-rel2-r4-and-rel2-r5)). What
the merged settings do for a required rule is this: it is named in `IncludeRules` when the merged file has one -- by the name
PSScriptAnalyzer matches, the bare `Measure-Name` for a custom rule written `Module\Measure-Name` in
`RequiredRules` (dispatch 000307, review finding B1b-OOB2-R02); it is taken out of a repository's
`ExcludeRules` wherever an entry names it the way PSScriptAnalyzer reads that entry -- by name in any
case, and, where the merged settings carry no `CustomRulePath`, from under a pattern such as `'PSAvoid*'`
or `'*'`, which is written as the built-in rules it matches minus the required ones, so every other rule
it excluded stays excluded (review finding B1b-OOB2-R01; beside a `CustomRulePath` the pattern is kept as
written, and a managed scan refuses, above); and it is switched on when it is configurable, so a
repository's `Enable = $false` cannot keep one off (review finding B1b-R01). Every other entry of the
repository's `ExcludeRules` is written exactly as the repository gave it, never trimmed: PSScriptAnalyzer
reads a surrounding blank as a character to match, so `' PSAvoidUsingWriteHost '` names no rule alone and
still names none merged (owner ruling RV-04, review finding B1c-RV-04).
Every rule the repository's own settings file runs still runs: a
file PSScriptAnalyzer accepts that names no `IncludeRules`, or whose `IncludeRules` has no entry, gets
none in the merged file either (owner ruling R03, review findings B1b-R03 and B1b-OOB2-R03). Beside a
repository's `CustomRulePath` the merged settings also set `IncludeDefaultRules = $true` whenever a
required rule is a built-in one (review finding B1b-K02): without it PSScriptAnalyzer loads only the
custom rules, and a required built-in rule never ran while the scan certified; in a file that names no
`IncludeRules` it runs every enabled built-in rule beside the custom ones, more than that file runs alone.

It does NOT prove:

- that a rule source a `CustomRulePath` reaches is one PSScriptAnalyzer can load and run, or that it
  holds a rule, nor that a faulty source has not stopped the custom rule sources listed after it (the
  boundary that check leaves, described [there](#settings-files-the-analysis-rests-on-dispatch-000306)
  and left to leg A3's runtime signal); nor, beside a `CustomRulePath`, that a required custom rule is in
  the modules it loads, or that a required code names any rule at all: there any code that is not a
  built-in rule name, a misspelled built-in name included, is treated as a possible custom rule and is not
  refused (leg A3);
- that a settings file is read as its author meant it, rather than as its bytes say. A settings file is refused
  wherever a host does not read it as its bytes say [below](#settings-files-the-analysis-rests-on-dispatch-000306):
  one WITH a byte order mark, under either host, when its bytes after the mark are not valid in the encoding the
  mark names (`policy-settings-bom-invalid`, dispatch 000311; before it, a `CustomRulePath` saved in Windows-1252
  after a UTF-8 byte order mark named a directory spelled with U+FFFD that the repository created beside its own,
  and a managed scan certified under Windows PowerShell 5.1 and PowerShell 7 while the repository's own custom rule
  never ran); one WITHOUT a mark under Windows PowerShell 5.1 when it holds a byte above 0x7F -- 5.1 reads one in
  the system ANSI code page (Windows-1252 on a US or Western-European system), PSScriptAnalyzer itself, so an
  `IncludeRules` entry spelling `PSMisleadingBacktick` with the Kelvin sign selected nothing while a managed scan
  certified (`policy-settings-ansi-decoded`, dispatch 000309) -- and under PowerShell 7 when its bytes are not
  valid UTF-8 (`policy-settings-not-utf8`, dispatch 000310). Each is decided from the file's bytes, not from what
  its author meant: a file whose bytes are valid in the encoding it is read in -- with a mark, the encoding the
  mark names; without one, under PowerShell 7, UTF-8 -- is read that way and never refused, whatever encoding its
  author saved it in. Save a settings file that holds a character outside ASCII as UTF-8 with a byte order mark:
  both hosts read it as written;
- that a required rule that needs settings the repository does not give it could run
  (`PSUseCompatibleCommands` and `PSUseCompatibleTypes` need `TargetProfiles`, and without them find
  nothing -- [configuration](configuration.md#requiredrules----forcing-a-rule-onto-the-analysis-surface-dispatch-000294));
- that a settings file above the repository root governs, or that the repository root is the one the repository
  means: the lookup stops at the nearest directory at or above the scan root that holds a `.git` entry, taken as it
  stands -- a `.git` left in a vendored subdirectory makes that subdirectory the repository root of a scan below it --
  and a settings file above that directory is neither consulted nor refused
  ([below](#which-settings-file-governs-a-scan-owner-rulings-q07-and-rv-01));
- that a junction or a link BELOW the scan root, inside the scanned tree, leads where the settings walk goes: the check
  that refuses an aliased scan root ([below](#a-scan-root-reached-through-a-link-and-a-settings-path-read-as-a-wildcard-owner-rulings-rel2-r4-and-rel2-r5))
  reads the root's final path only, and a link further down was not examined or measured; nor, on Windows, a scan root
  reached through a symbolic link (not measured: creating one needs a privilege the measuring run lacked; a junction, a
  substituted drive and a mapped drive were measured);
- that a `CustomRulePath` entry is read as written when its path holds `[` or `]`: the copy the daemon hands PSES
  holds the settings file's own bytes, so such an entry reaches PSScriptAnalyzer as the repository wrote it, and whether
  PSScriptAnalyzer reads it as a wildcard was not measured;
- that the plugin is tamper-proof: a process running as the same user can edit the policy, its sidecar,
  the plugin and its evidence. Run release gates on a protected runner whose policy someone other than
  the change's author controls.

**Gating a release on a certified scan** (owner rulings REV312-02 and REV312-03, dispatch 000312). With what
the list above leaves out disclosed, a release gate may rest on a certified managed scan only when the release
policy requires at least one built-in rule and relies on no custom rule, and only for a repository whose settings
declare no `CustomRulePath`. Under a policy with no built-in `RequiredRules`, a settings file that loads only its own
custom rules, from a rule source that throws or holds no rule, left the whole analysis empty, and a required custom
rule absent from, or throwing in, the repository's modules never ran; the scan certified in both cases (measured on
Windows PowerShell 5.1 and PowerShell 7). With a built-in rule required, the merge switches the built-in rules on
beside any `CustomRulePath`, and the required rule ran in every such case. And a settings file edited during a scan
is not checked until the next session ([below](#settings-files-the-analysis-rests-on-dispatch-000306)): with no
`RequiredRules`, one rewritten during the scan to a file PSScriptAnalyzer rejects left PSES analyzing nothing in
every file, and the scan certified on the verdict recorded when the session started (with `RequiredRules` merged,
PSES reads the merged file and the rewrite never reached it). A repository that declares a `CustomRulePath` runs its
own rule code inside the scan, controlled by the change's author, and that code could make such an edit; it is an
untrusted input the certification audit did not cover ([threat model](roadmap-ii/THREAT-MODEL.md), T3.2), and
gating such a repository's release on a certified scan waits on later work: a recheck of the settings file at
analysis time (leg B2), or a policy option that refuses a repository's `CustomRulePath`.

A managed scan run with ambient plugin options that change analysis set is refused (`config-ambient`) rather
than certified around them. The declared child configuration (next paragraphs, dispatch 000314) keeps eight of
those options from reaching the analysis at all, but the refusal is unchanged (owner ruling ER2-R4): whether a
managed scan may certify around an ambient value of one of them is a later decision.

**A scan never formats.** Every scan child gets `formatOnEdit=off` under exactly one spelling --
every other spelling EITHER PowerShell reads is removed from its environment first, by the rule the declared
options below use -- so a `formatOnEdit=apply` inherited from the caller cannot rewrite the files being scanned,
whichever PowerShell runs the scan and which its children. The same holds for a declared `-OrgPolicyPath`, which
replaces every `orgPolicy` spelling (owner ruling REL2-R1, dispatch 000325). Before, only the spellings the scan's
own PowerShell read were removed: in three measurements of 8 runs at that leg's base, a PowerShell 7 scan's Windows
PowerShell 5.1 child read `format<U+A7F2>OnEdit=apply` in 8 runs of 8 each time, and a 5.1 scan's PowerShell 7 child
read `format<U+200B>OnEdit=apply` in 2, 5 and 4 of 8 and an exotic `orgPolicy` over the declared one in 1, 3 and 4 of
8 -- which of two spellings a PowerShell 7 child enumerates first changes from one process to the next.

**A scan declares its children's configuration (dispatch 000314).** Eight plugin options reach every scan child
-- the session-start that launches the scan's daemon, the client run per file, and session-end -- only as the
scan declares them, never from the environment the scan was started in: `perFileCap=0` (every finding),
`severityThreshold=Hint` (every severity), `scopeToEdit=false` (the whole file), `timeoutMs=18000`,
`profile=safe` (which maps nothing), and `ps_host` set to the host the scan runs its children on; `ruleInclude`
and `ruleExclude` are removed and not set, so a scan runs the whole rule set its settings select. So the same
repository scans the same way on two machines whatever those eight hold in the caller's environment -- before,
an ambient rule list or profile narrowed or widened the finding set, and an ambient `ps_host` moved the scan onto
another analysis host. Every spelling the option resolver could read is removed first, under the rules of either
PowerShell: the resolver compares names with a culture-aware comparison, and the two runtimes read different
characters as letters or as nothing (measured: PowerShell 7 reads a name holding a zero-width space, a circled or
combining letter as the option; Windows PowerShell 5.1 reads a thorn as `th` and U+A7F2, which PowerShell 7 reads
as `c`, as nothing). So every character of a name outside printable ASCII is treated as unknown -- it may stand for
any letters or none -- and a name that either runtime reads as one of the eight is removed whichever one runs the
scan and its children. The price is over-removal of names no configuration writes: a name built from several such
characters can fit one of the eight although a PowerShell reads it as another option, and is removed as well. Interactive sessions are unaffected: the
declaration edits only each scan child's environment block.

The other options that change analysis still reach a scan's children from its environment, measured under both
ASCII spellings: `settingsPath`, `editContextLines`, `orgPolicy` when the scan declares no policy (a declared
`-OrgPolicyPath` replaces it, as before), and `ruleset`, `moduleAwareness` and `referenceSurfacing` set directly.
A managed scan refuses them as ambient (`config-ambient`); an unmanaged scan honors them. Whether an ordinary
scan should keep honoring them is a later decision.

**This repository scans itself.** `.github/workflows/powershell-lsp-code-scanning.yml` uploads
SARIF to GitHub code scanning on every push to `main`, weekly, and on demand -- a separate
workflow from the CI legs, so it can never turn a merge gate red. Copy it as a starting point;
two details are deliberate: it scans `scripts/` rather than the repo root (because
`tests/corpus/samples/` is deliberately-bad code), and it pins `upload-sarif` by **commit SHA**,
not by tag.

## Which settings file governs a scan (owner rulings Q07 and RV-01)

One settings file governs a scan (owner ruling Q07). PSES resolves its settings once per session, from the
first file the scan analyzes in sorted path order: the `PSScriptAnalyzerSettings.psd1` nearest that file,
walking up past the scan root to the **repository root**, governs every file of the scan (owner ruling REL1-R1,
dispatch 000324). The repository root is the nearest directory at or above the scan root that holds a `.git`
entry -- a directory, as in a clone, or a file, as in a worktree or a submodule. So a scan of `./src`, or of one
file in it, is governed by the repository's root `PSScriptAnalyzerSettings.psd1`, as the edit hook is in a Claude
Code session whose working directory is the repository root (both measured through the real daemon on Windows
PowerShell 5.1 and PowerShell 7). Before, the walk stopped at the scan root: such a scan resolved no settings file,
ran PSES's default rules, and a managed scan certified without the rules the repository declared (dispatch 000312,
B1h). A settings file nearer the analyzed file still wins: one in the scan root, or between it and the repository
root, governs instead of the root's.

**With no repository root, a settings file above the scan root is named, and a managed scan refuses it** (owner
ruling REL1-R2). When no directory at or above the scan root holds `.git` -- a tarball, an export, a scratch
copy -- the walk stops at the scan root, as before, so it cannot tell which settings file above the scan root the
repository meant. If one lies above it while a scanned file has no nearer settings file, every scan says so on
stderr, naming the file (`lsp-scan: warning: <path> is a settings file in a directory above the scan root
(<root>), and no repository root (a directory holding .git) lies above the scan root, so this scan does not
consult it ...`), a managed scan is NOT CERTIFIED with `policy-settings-above-root`, and an unmanaged scan
proceeds as before. When every scanned file has a nearer settings file, the one above could govern none of them,
and nothing is named. Scan from the repository root, or from the directory that holds the settings file.

## A scan root reached through a link, and a settings path read as a wildcard (owner rulings REL2-R4 and REL2-R5)

**A scan root reached through a link is refused when managed** (owner ruling REL2-R4, dispatch 000325). The settings
walk climbs the scan root as given, so a root reached through a junction, a symbolic link, a substituted drive (`subst`)
or a mapped network drive into a repository's `src\` climbed the alias's parents: it found neither the repository root
nor its settings file, and a managed scan certified on PSES's default rules (measured on Windows PowerShell 5.1 and
PowerShell 7 for a junction, a substituted drive, a mapped drive and a file reached through a junction). The scan now
reads the root's final path -- where the file system holds it, every link on the way resolved; for a one-file scan, the
folder of the file's final path -- and walks from there too. When that walk finds a repository root or a settings file
that the walk from the path as given does not, every scan says so on stderr, naming both paths (`lsp-scan: warning: the
scan root <given> is reached through a junction, a symbolic link or a substituted or mapped drive; its final path is
<final>, and the settings walk from there finds ...`), a managed scan is NOT CERTIFIED with `policy-scan-root-aliased`,
and an unmanaged scan proceeds as before. A root whose final path cannot be read is treated the same way, the warning
naming why. When both walks find the same -- a plain root, a link inside the repository onto its own `src`, a drive
mapped or substituted onto the repository root -- nothing changes. **The reverse is refused too** (owner ruling
REL3-R4, dispatch 000326): when the walk from the path as given finds a repository root or a settings file that the walk
from the final path does not -- a link inside a repository, from below a directory's settings file to a directory that
settings file does not govern, or a link inside a repository to a directory outside any repository -- what governed the
scan may not govern the files where the file system holds them: before this, a managed scan of either link certified
with that settings file's rules (measured on both hosts by dispatch 000325's independent review, finding R1). Every scan
now says so on stderr, naming what the walk from the path as given finds (`..., and the settings walk from the scan root
as given finds ..., which the walk from its final path does not, so what governed this scan may not govern these files
where the file system holds them.`), a managed scan is NOT CERTIFIED with the same reason code,
`policy-scan-root-aliased`, and an unmanaged scan proceeds as before -- also when only a repository root differs and both
walks reach the same settings file. When the walks disagree both ways, the warning names both. Scan the final path. On
Windows the final path is read with `GetFinalPathNameByHandleW`, compiled once per scan (the first call took 0.4 to 0.8 s
under either PowerShell in five fresh processes each on the measuring laptop, longer under load, and later calls a few
milliseconds); on Linux and macOS each symbolic link on the way is followed, so macOS's `/var`, a link to `/private/var`,
leads where it always did.

**The settings file that governs is exactly the one resolved** (owner ruling REL2-R5, dispatch 000325). PSScriptAnalyzer
opens the settings PATH it is handed as a wildcard pattern -- `Invoke-ScriptAnalyzer -Settings` and `Invoke-Formatter
-Settings` alike, and so PSES, which hands it the path -- so in a repository directory named `p[1]` beside a sibling `p1`
holding its own `PSScriptAnalyzerSettings.psd1`, `p1`'s settings governed the analysis and the formatter, and a managed
scan certified (measured on both hosts with PSScriptAnalyzer 1.25.0; a directory named with a backtick alone, and a
bracket directory with no sibling it matches, were read as written). When the path of the settings file the daemon
hands PSES holds `*`, `?`, `[` or `]`, it now hands a copy of the same bytes under its data root instead
(`orgpolicy-settings/literal-settings-<hash>.psd1`, beside the merged settings files and swept with them), and
`Invoke-Formatter` gets the same copy. The format answer still names the file that was resolved; the daemon's record --
and so the session record and each scan receipt -- names the copy PSES reads, whose bytes, and so whose SHA-256, are
the resolved file's, and the daemon log names both. Moving the file changes nothing it means: a settings file is handed
on only after the daemon's check, which refuses a `CustomRulePath` that is not a full path. Because PSES then reads the
copy, an edit to such a settings file reaches the analysis at the next session -- as its validation already did. If no
copy can be made -- a write that fails -- the path is handed to PSES as it is, every scan warns, and a managed scan is
NOT CERTIFIED with `policy-settings-path-wildcard` (measured on both hosts, with a data root whose `orgpolicy-settings`
is a file); the formatter is not run at all then, so its answer is the fail-safe error and format-on-edit neither
suggests nor writes anything. Under a data root whose own path holds one of those characters the daemon cannot write its
session record or its log -- it writes them with `Out-File -FilePath`, which reads the path as a wildcard pattern, as it
did before dispatch 000325 -- so a scan, which waits for that record, exits `4` ("the analyzer daemon did not become
ready") before any verdict. An interactive session still analyzes edits there, without a record or a log; no copy can be
made under such a root, so a settings file whose own path holds one of those characters is handed to PSES as it is, with
no word on the edit path, and the formatter is not run.

A settings file nested below the scan root
can govern every file, and the root's own file then goes unused -- `lib\` sorts before the root's
`PSScriptAnalyzerSettings.psd1`, so a `lib\PSScriptAnalyzerSettings.psd1` governs the root's files too --
and a nested file that does not govern, under `zz\` say, is not used for its own directory's files either;
which one governs turns on sort order alone (measured through the real daemon on Windows PowerShell 5.1 and
PowerShell 7, review finding B1c-RV-01). **So a managed scan refuses a tree that holds a
`PSScriptAnalyzerSettings.psd1` in any subdirectory below the scan root:** it is NOT CERTIFIED, with
`policy-settings-nested` (owner ruling RV-01). The scan finds such a file the way the settings lookup
does, in each directory between a file it analyzes and the scan root -- a hidden one included -- and reads
or loads nothing; a directory the scan does not enter (a hidden one) holds no file it analyzes, so a
settings file there governs nothing. An unmanaged scan and the edit hook are unchanged. Scanning that
subdirectory as its own root uses its file.

## Settings files the analysis rests on (dispatch 000306)

A `PSScriptAnalyzerSettings.psd1` that PSScriptAnalyzer rejects does not make PSES fail visibly: PSES
analyzes **nothing** and still publishes a settled, empty result, so a scan over such a repository
used to read complete and clean -- unmanaged and managed alike. So before PSES is handed any settings
file, the daemon reads it the way PSScriptAnalyzer does, as data (parsed, never run:
`Read-PssaSettingsFile`), and checks what PSScriptAnalyzer 1.25.0 was **measured** to require, on
Windows PowerShell 5.1 and PowerShell 7 alike:

- the file holds a settings table, and every value in it is data: a constant, `$true`/`$false`/`$null`,
  an array, a table, a cast, or one of those in parentheses or behind a sign (`('A', 'B')`, `($true)`,
  `-(5)`) -- no command, no variable but `$true`/`$false`/`$null`, no expandable string;
- every key is one PSScriptAnalyzer accepts -- `CustomRulePath`, `ExcludeRules`, `IncludeRules`,
  `IncludeDefaultRules`, `RecurseCustomRulePath`, `Rules`, `Severity`, in any case;
- `Severity`, `IncludeRules`, `ExcludeRules` and `CustomRulePath` are a string or an array of strings;
  every `Severity` entry names a PSScriptAnalyzer severity (`Hint` does not); `IncludeDefaultRules` and
  `RecurseCustomRulePath` are booleans; `Rules` is a table of tables; no value anywhere in a table is
  `$null`;
- `CustomRulePath` is not empty, and every entry is a path that means the same thing from any directory
  -- a full path (`C:\rules`, `\\server\share\rules`, `/opt/rules`), a `~` path, or either behind
  `FileSystem::` -- that PowerShell's own path resolver, the call PSScriptAnalyzer makes for each entry,
  resolves without error (a wildcard that matches is used; one that matches nothing is no error by
  itself -- but see the next point). PSES
  runs from the daemon's own working directory, not the repository's, so through the real daemon a
  relative entry made PSES analyze nothing, `IncludeDefaultRules` or not; a drive-relative entry
  (`C:rules`) or a root-relative one (`\rules`) depends on the current directory too and is refused the
  same way;
- unless `IncludeDefaultRules = $true`, the `CustomRulePath` entries together reach a rule source
  PSScriptAnalyzer loads (review finding B1b-K01): a `.psm1`, `.psd1` or `.dll` file, a module directory
  (one holding a module named for it, itself or in a version folder), or a directory holding
  assemblies -- and, with `RecurseCustomRulePath = $true`, any such directory below it. A wildcard that
  matches nothing, an empty directory, a `.txt` or `.ps1`, or a directory whose module is named
  otherwise reaches none; PSScriptAnalyzer then finds no rules ("Cannot find ScriptAnalyzer rules in the
  specified path") and PSES analyzes nothing. One entry that reaches nothing beside one that does is
  fine, as it is to PSScriptAnalyzer.

The verdict -- `valid`, `rejected`, `unparsable`, or `none` when no settings file was resolved -- is
recorded in the daemon's application evidence (`policy.daemon.settings.validation`, with a one-line
`validationDetail`), which every scan receipt carries. A file that fails is **not handed to PSES**: an
unmanaged scan says so on stderr and its findings come from PSES's default rules; a managed scan is NOT
CERTIFIED with `policy-settings-rejected`. **The settings file is validated when a PSES session starts**
-- the daemon resolves and checks it once per PSES session, at that session's first analyzed file -- and
**an edit to it during a session is validated at the next session** (owner ruling K08, review finding
B1b-K08). Until then PSES re-reads the edited file on every pass, unchecked, and the session's evidence
still carries the verdict it recorded when the session started; rechecking the file at analysis time is
left to leg B2.

When `RequiredRules` merges, the merged file carries exactly the repository file's **accepted** entries
-- its `Rules` (each rule's `Enable` flag and arguments, every number keeping its type: `[uint32]`,
`[byte]`, `[single]`, a decimal and the rest -- review finding B1b-I01) and `Severity` included -- and
never a rejected one, and it is checked the same way before PSES sees it. Before this release the merge dropped `Rules`
and `Severity` and carried `Severities`, `RuleArguments` and `FilePath`, which PSScriptAnalyzer rejects:
a repository's configurable rules (`PSAvoidLongLines` switched on through `Rules`, say) went silent, and
a repository file already holding one of those keys produced a merged file PSES analyzed nothing with.
(`Severity` in a settings file has no observable effect under PSES, which passes its own `-Severity`
beside it -- measured -- so carrying it changes nothing you can see; `Rules` is the one that matters.)
And the merge narrows nothing the repository runs (owner ruling R03, review finding B1b-R03): when the
repository's file is one PSScriptAnalyzer accepts and names no `IncludeRules` -- or names
`IncludeRules = @()`, which PSScriptAnalyzer reads as none (dispatch 000307, review finding
B1b-OOB2-R03) -- the merged file names none
either, so every rule that file runs -- those its `Rules` entries switch on and its `CustomRulePath`
rules included -- still runs beside the required ones. Before, the merge wrote PSES's 15 defaults plus
the required rules as `IncludeRules` there: carrying `Rules` did not make `PSAvoidLongLines` run unless
the file also named it in its own `IncludeRules`, and a managed scan certified without the repository's
other rules (measured through the real daemon, both hosts). With no settings file, or one that names its
own `IncludeRules`, the merged file is byte-for-byte what it was, except where a required custom rule is
written `Module\Measure-Name` (its bare name is written now) or the repository's `ExcludeRules` names a
required rule in a form other than its exact name (dispatch 000307). A
managed scan over a repository file with a rejected key is refused even though the merged file, without
that key, was valid and was used: the analysis did not run on the settings the repository declared.
One entry of `Rules` is not the repository's to keep: every configurable rule `RequiredRules` names is
written with `Enable = $true` (owner ruling R01, review finding B1b-R01) -- before, a repository's
`Enable = $false` switched a required rule off while a managed scan certified, and a required rule that
is off by default never ran ([configuration](configuration.md#requiredrules----forcing-a-rule-onto-the-analysis-surface-dispatch-000294)).

**The merged file reads the same on both hosts** (dispatch 000308, leg B1d; owner ruling RR-02, review
findings B1c-RR-02 and B1c-RX-12). Windows PowerShell 5.1 reads a settings file that has no byte order
mark in the system ANSI code page (Windows-1252 on a US or Western-European system), PowerShell 7 as UTF-8,
and PSScriptAnalyzer and the daemon's check read the merged
file the same way. It was written as UTF-8 without a mark (since the merge landed, dispatch 000294), so on a
5.1 host a character outside ASCII in an entry the merge carried reached the analysis as two or three other
characters: an `IncludeRules` entry spelling `PSMisleadingBacktick` with the Kelvin sign selected nothing,
and a managed scan certified without that rule; the same entry in `ExcludeRules` stopped excluding it; and a
`CustomRulePath` whose directory is named with an accented letter read as a path that does not exist, so a
managed scan over a valid repository file was refused with `policy-settings-rejected` and an unmanaged one
warned. The merged file now opens with a UTF-8 byte order mark whenever it holds a character outside ASCII,
and under Windows PowerShell 5.1 each of the three runs as it does under PowerShell 7 -- the rule selected,
the rule excluded, the custom rule loaded and the scan certified (measured through the real daemon on both
hosts, for those three). A merged file whose text is all ASCII is
written byte for byte as before, under the same name. The repository's own file is read as each host reads
it -- one saved without a mark is read by 5.1 in the system ANSI code page (Windows-1252 on a US or
Western-European system), merged or not, which a managed scan now refuses (below) -- and the merged file
carries what the host read. **A lone UTF-16 surrogate makes the merge fail** (dispatch 000309, leg B1e; owner
ruling D2 on review finding B1d-RV2-01). Only PowerShell 7 can write one in a settings string (the
`` `u{D800} `` escape in a double-quoted string), and the merged text is encoded strictly: a merge that would
carry one -- in an `IncludeRules` or `ExcludeRules` entry, a `CustomRulePath`, a string a `Rules` entry gives a
rule, or a `Rules` key -- writes no merged file, so the daemon records `merge-write-failed`, a managed scan is NOT
CERTIFIED with `policy-merge-write-failed`, and an unmanaged scan falls back to the repository's own file, which
PSES reads as written (measured at the writer for all five, on both hosts, and through the real daemon under
PowerShell 7 for an `ExcludeRules` entry and a `CustomRulePath`). Before, the merged file held U+FFFD in its
place, so once merged such an entry named that spelling instead -- something a repository can create -- and a
managed scan certified while the settings the repository declared did not govern: a `CustomRulePath` whose U+FFFD
spelling named another directory that exists, and an `ExcludeRules` entry whose U+FFFD spelling named a custom
rule, which was hidden (measured). A valid surrogate pair is written byte for byte as before.

**A settings file Windows PowerShell 5.1 reads in the ANSI code page is refused** (dispatch 000309, leg B1e; owner
ruling RV-02, design (a), on review finding B1d-RV-02). PSScriptAnalyzer and the daemon's check read the
repository's own file as each host reads it, and 5.1 reads one saved without a byte order mark in the system ANSI
code page, so on a 5.1 host a character outside ASCII in it reached the analysis as other characters, merged or
not: an `IncludeRules` entry spelling `PSMisleadingBacktick` with the Kelvin sign selected nothing, and a managed
scan certified without that rule (measured through the real daemon; PowerShell 7, which reads the file as UTF-8,
ran it). When the daemon runs under Windows PowerShell 5.1 and the settings file it resolved has no byte order mark
(UTF-8, UTF-16 or UTF-32) and holds a byte above 0x7F -- anywhere in it, a comment included -- it records so
(`policy.daemon.settings.ansiDecoded`, present only then), every scan says so on stderr (`lsp-scan: warning:
Windows PowerShell 5.1 read the repository's settings file in the system ANSI code page (...). Save it with a byte
order mark. ...`), and a managed scan is NOT CERTIFIED with `policy-settings-ansi-decoded`. Nothing else changes:
PSES is handed the file it was handed before, so on 5.1 the edit hook -- which says nothing about it -- and an
unmanaged scan still read such a file in the ANSI code page, and a file with a mark whose bytes are valid in its
encoding, or all ASCII, is read and recorded as before (one whose bytes after the mark are not is refused since
dispatch 000311, below). **The refusal is decided from the file's bytes, not from what its author meant**, so it also
refuses a file saved without a mark in the ANSI code page itself, which 5.1 reads as written (measured: a
`CustomRulePath` under a directory named with an accent, saved in Windows-1252, certified under 5.1 before and is
refused now). Saving the file with a byte order mark, the fix the warning names, lets both hosts read it as written
and nothing is refused (measured: every row whose file has a mark). PowerShell 7 was unchanged by that leg
(measured: all 24 rows); the next paragraph is what changed there since.

**A settings file PowerShell 7 reads as UTF-8 though its bytes are not UTF-8 is refused** (dispatch 000310, leg
B1f; owner ruling B1e-RV-01, the PowerShell 7 mirror of RV-02). PowerShell 7 reads a settings file that has no byte
order mark as UTF-8 -- PSScriptAnalyzer and the daemon's check alike -- and puts U+FFFD in place of each byte
sequence that is not UTF-8, so a file saved in an ANSI code page with a character outside ASCII in it reached a
PowerShell 7 analysis as other text, merged or not: a `CustomRulePath` under a directory named with an accented
letter, saved in Windows-1252, named the directory spelled with U+FFFD in that letter's place, which a repository
can create beside its own, and a managed scan certified with that directory's rule while the repository's own
custom rule never ran (measured through the real daemon; with no such directory the scan was refused,
`policy-settings-rejected`, as a path that does not exist). When the daemon runs under PowerShell 7 and the
settings file it resolved has no byte order mark and its bytes are not valid UTF-8 -- a strict UTF-8 decode of the
whole file fails, wherever the bytes are, a comment included -- it records so (`policy.daemon.settings.notUtf8`,
present only then), every scan says so on stderr (`lsp-scan: warning: PowerShell 7 read the repository's settings
file as UTF-8, but it has no byte order mark and its bytes are not valid UTF-8, (...). Save it as UTF-8 with a byte
order mark. ...`), and a managed scan is NOT CERTIFIED with `policy-settings-not-utf8` (measured through the real
daemon: that decoy case, the same file without the decoy, and an `ExcludeRules` and an `IncludeRules` entry saved
the same way). Nothing
else changes: PSES is handed the file it was handed before, so under PowerShell 7 the edit hook -- which says
nothing about it -- and an unmanaged scan still read such a file with U+FFFD in place of each such sequence; a file
without a mark whose bytes are valid UTF-8 -- a character outside ASCII saved as UTF-8, or a U+FFFD the repository
wrote itself -- is read and recorded as before (measured: the decoy case saved as UTF-8 runs the repository's own
rule and certifies); and Windows PowerShell 5.1, which reads such a file in the system ANSI code page and refuses it
with `policy-settings-ansi-decoded` (above), is unchanged (measured: every row, on both trees).

**A settings file whose bytes after its byte order mark do not decode is refused** (dispatch 000311, leg B1g;
owner ruling B1f-REV-06, option (a)). Windows PowerShell 5.1 and PowerShell 7 alike read a settings file that has a
byte order mark in the encoding the mark names -- PSScriptAnalyzer and the daemon's check alike -- and put U+FFFD in
place of each byte sequence that is not valid in it (Windows PowerShell 5.1 drops one cut off at the end of the file
instead), so such a file reached the analysis as other text, merged or not: a `CustomRulePath` under a directory
named with an accented letter, saved in Windows-1252 after a UTF-8 mark, or holding in that letter's place a lone
surrogate after a UTF-16 mark or a unit above U+10FFFF after a UTF-32 mark, named the directory spelled with U+FFFD,
which a repository can create beside its own, and a managed scan certified with that directory's rule while the
repository's own custom rule never ran (measured through the real daemon on both hosts, after each of the five
marks; with no such directory the scan was refused, `policy-settings-rejected`). When the settings file the daemon
resolved has a byte order mark -- UTF-8 (EF BB BF), UTF-16 little-endian (FF FE) or big-endian (FE FF), UTF-32
little-endian (FF FE 00 00) or big-endian (00 00 FE FF), told apart as both hosts' reader tells them apart -- and a
strict decode of its bytes after the mark, in that encoding, fails wherever the bytes are, the end of the file
included, the daemon records so (`policy.daemon.settings.bomInvalid`, present only then) under either host, every
scan says so on stderr (`lsp-scan: warning: the repository's settings file has a byte order mark, but its bytes
after the mark are not valid in the encoding the mark names, (...). Save it as UTF-8 with a byte order mark.
...`), and a managed scan is NOT CERTIFIED with `policy-settings-bom-invalid` (measured through the real daemon on
both hosts: the decoy case after each mark, the same file without the decoy, and an `ExcludeRules` and an
`IncludeRules` entry saved the same way). Nothing else changes: PSES is handed the file it was handed before, so
the edit hook -- which says nothing about it -- and an unmanaged scan still read such a file as before; a file whose
bytes after its mark are valid in the encoding the mark names -- a character outside ASCII saved as UTF-8, UTF-16 or
UTF-32 with its mark -- is read and recorded as before (measured: the decoy case saved validly after each of the
five marks runs the repository's own rule and certifies, on both hosts); and the two refusals above, for a file
without a mark, are unchanged. Saving the file as UTF-8 with a byte order mark -- the fix this warning and, since
this leg, the PowerShell 7 warning above name (review finding B1f-REV-08) -- clears all three refusals.

**What the check cannot see.** It reads the settings file and lists the directories a `CustomRulePath`
reaches, but loads nothing: **a rule source PSScriptAnalyzer cannot load or run, or that holds no rule**,
passes the check (owner ruling K01b, review finding B1b-K01b). A module directory whose manifest names
a nested root module is listed by PSScriptAnalyzer but cannot be loaded when it analyzes ("The module
... could not be loaded"), and a rule that throws cannot run. PSScriptAnalyzer reports the error, still
runs the built-in rules and the custom rule sources listed BEFORE the faulty one -- and runs no custom
rule source listed AFTER it, a working one included (measured, both hosts; review finding
B1b-OOB2-I05). So a file that loads only its custom rules can analyze nothing, a repository's working
custom rule listed after a faulty source never runs, and a managed scan over either can certify. A module that exports no rule function, or
a `.dll` that is no rule assembly, holds no rule: unless the file also sets `IncludeDefaultRules = $true`,
PSScriptAnalyzer then refuses the settings ("Cannot find ScriptAnalyzer rules in the specified path") and
PSES analyzes nothing. That boundary is left to a runtime signal (leg A3); its no-rule case is measured
and kept visible by a test. Every other way a `CustomRulePath` reaches no rule is
refused as above (since review finding B1b-K01; before it, `CustomRulePath = @('~/*.nomatch')` alone read
valid and a managed scan certified an empty result).

**Where the check is stricter than PSScriptAnalyzer.** A few forms PSScriptAnalyzer accepts are refused
by design -- the safe direction: a managed scan refuses, an unmanaged one warns and uses PSES's default
rules. A root-relative `CustomRulePath` entry (`\rules`, which follows PSES's current drive) or one on
another PowerShell drive (`Temp:\` exists under PowerShell 7 only); and a value built with a
sub-expression (`$('Warning')`) or with `-not`, `!` or `-bnot`. Each is measured and kept visible by a
test.
