# Configuration reference

This is the **authoritative reference** for every `powershell-lsp` `userConfig` knob. Each
knob's one-line description in the plugin manifest (`.claude-plugin/plugin.json`, surfaced in
the Claude Code `/plugin` config panel) is a **summary of the section here** -- the manifest
descriptions are deliberately capped so the config panel stays height-stable (see dispatch
000109), and the full semantics live below with one anchored section per knob.

Set these via the `/plugin` config UI for `powershell-lsp`, or leave the defaults.

**Do not want to set nineteen knobs?** Set one: [`profile`](#profile). `safe` (the default) is
exactly today's shipped behavior; `recommended` and `strict` are curated presets over everything
below. Any knob you set explicitly always wins over the profile.

**Administrators:** the offline / air-gapped artifact sources are configured by **environment
variable, not by a knob**, and are documented separately in
[Offline and air-gapped installation](#offline-and-air-gapped-installation) at the end of this
page. They are not part of the `userConfig` surface below.

The knobs, in manifest order:

- [`profile`](#profile) -- one preset over all the knobs below
- [`ps_host`](#ps_host) -- PSES host executable
- [`ruleset`](#ruleset) -- live diagnostics ruleset tier
- [`settingsPath`](#settingspath) -- absolute PSScriptAnalyzerSettings.psd1 override
- [`orgPolicy`](#orgpolicy) -- org-wide policy path (`ExcludeRules`, `SeverityOverrides`, `RequiredRules`, `ProhibitedSuppressions`)
- [`severityThreshold`](#severitythreshold) -- least-severe level surfaced
- [`ruleInclude`](#ruleinclude) -- exclusive rule-code allowlist
- [`ruleExclude`](#ruleexclude) -- rule-code suppression list
- [`perFileCap`](#perfilecap) -- max diagnostics surfaced per file
- [`scopeToEdit`](#scopetoedit) -- scope diagnostics to the edited lines
- [`editContextLines`](#editcontextlines) -- context lines around the touched range
- [`formatOnEdit`](#formatonedit) -- format-on-edit suggestion / guarded apply
- [`moduleAwareness`](#moduleawareness) -- uninstalled-module command hint
- [`referenceSurfacing`](#referencesurfacing) -- workspace reference-count facts
- [`nativeServe`](#nativeserve) -- native hover / definition / references serve
- [`timeoutMs`](#timeoutms) -- client hard cap before log-only degrade
- [`debounceMs`](#debouncems) -- edit-coalescing window
- [`idleTtlMin`](#idlettlmin) -- daemon idle self-terminate window
- [`keepLastN`](#keeplastn) -- rolling log files kept per family
- [`enableStats`](#enablestats) -- opt-in per-edit timing telemetry

### A note on knob types

Every knob is declared `"type": "string"` in the manifest, and Claude Code exports each as a
`CLAUDE_PLUGIN_OPTION_<key>` environment variable -- so numbers and booleans arrive as text such
as `"20"` or `"true"`, and the plugin parses them (`Get-PluginOptionInt`, `Get-PluginOptionBool`),
falling back to the documented default on anything unparseable.

**This is a deliberate choice, not a platform limit.** The plugin-manifest schema this repo
validates against (`https://json.schemastore.org/claude-code-plugin-manifest.json`) permits
`"type"` to be any of `string`, `number`, `boolean`, `directory`, or `file`, and a `number` knob
may additionally declare `min` / `max`. Typing `timeoutMs` as `number` or `enableStats` as
`boolean` is therefore available, and would move range validation into the config panel instead of
into the plugin's fallback logic.

It is recorded here as a **future backward-compatible migration**, deliberately not performed in
this build. Two things make it a considered change rather than a tidy-up: the knob values still
arrive as environment text either way, so the parsing layer stays regardless; and CONTRACT.md's
capstone rule -- when in doubt whether a change is observable to an existing 1.x user, treat it as
observable -- means the migration needs its own dispatch to establish that a saved 1.x config
survives the retype unchanged. Until then, string-typed with parse-and-fall-back is the contract.

One genuine platform gap is worth naming precisely, because it is the reason the values below are
documented in prose rather than picked from a list: the `userConfig` schema has **no `enum`
property**. A knob like `formatOnEdit` cannot advertise `off | suggest | apply` to the config
panel, so the panel renders a free-text field and the plugin validates the value itself.

---

## profile

**What it does.** Applies a curated **preset** across the other knobs, so a useful configuration
is one setting rather than nineteen.

**Type:** string. **Values:** `safe` (default), `recommended`, `strict`.

**Precedence -- highest wins:**

```text
an explicitly-set knob   >   the profile's value   >   the shipped default
```

An explicitly-set knob **always** wins. That is not a convenience, it is what keeps the 1.x
contract intact: if a profile could override a value you had set, every existing configuration
would silently change meaning on upgrade, which CONTRACT.md classes as a MAJOR.

**`safe` (default) maps nothing.** It is not a table that restates the defaults -- it is the
absence of a mapping, so with `profile` unset or set to `safe` every knob resolves exactly as it
did before this knob existed and the diagnostics surface is byte-for-byte unchanged. An
unrecognized value (a typo, or a profile a future version adds) degrades to `safe` rather than to
a partial or guessed preset.

| Knob | shipped default | `safe` | `recommended` | `strict` |
|---|---|---|---|---|
| [`editContextLines`](#editcontextlines) | `0` | `0` | `2` | `2` (inert) |
| [`formatOnEdit`](#formatonedit) | `off` | `off` | `suggest` | `suggest` |
| [`ruleset`](#ruleset) | `pses-default` | `pses-default` | `base` | `base` |
| [`moduleAwareness`](#moduleawareness) | `off` | `off` | `suggest` | `suggest` |
| [`referenceSurfacing`](#referencesurfacing) | `off` | `off` | `counts` | `counts` |
| [`keepLastN`](#keeplastn) | `10` | `10` | `10` | `30` |
| [`perFileCap`](#perfilecap) | `20` | `20` | `20` | `0` |
| [`scopeToEdit`](#scopetoedit) | `true` | `true` | `true` | `false` |

Every knob not listed above is identical in all three profiles -- the profiles change only these
eight. `strict` is `recommended` plus the last three rows; `editContextLines` rides along from
`recommended` into `strict` and is **inert** there, because `scopeToEdit = false` already reports
whole-file.

**Why each departure.** `recommended` broadens what you see: `base` surfaces
`PSAvoidUsingWriteHost` and the three Error-severity security rules PSES's built-in set omits;
`suggest` modes surface a diff or a hint and never write; `counts` adds facts, not diagnostics;
two context lines keep the surrounding construct visible when a fix spans the boundary. `strict`
adds an enforcement posture: no per-file cap (a cap **hides** violations from an audit),
whole-file scope (a violation elsewhere is not invisible because the edit missed it), and a longer
log retention where an audit trail matters.

**Four values are deliberately in NO profile.** Each is a decision, not an omission:

- **`nativeServe` stays `off` everywhere.** The shim works around an upstream client bug. A preset
  must not put a workaround in front of more users.
- **`enableStats` stays `false` everywhere.** `logs/stats.jsonl` records absolute file paths
  today; path redaction ships **before** any profile turns telemetry on.
- **`formatOnEdit = apply` appears in no profile.** `apply` is the one mode that rewrites your
  file, and it is deliberately doubly opt-in. A preset goes as far as `suggest`.
- **`orgPolicy` is left empty.** `strict` is its use case, but a profile cannot hardcode a
  site-specific path -- the profile names the slot and your administrator supplies the value.

`timeoutMs` is unchanged in every profile for a **measured** reason rather than a ruling: the warm
edit-to-diagnostic round-trip under `ruleset = base` measured a p95 of 3292 ms over 20 samples on
the build host (median 2678 ms), leaving about 34% headroom under the shipped 5000 ms cap. The
broader rule set did not need a bigger budget, so it did not get one. If your host is
substantially slower, raise `timeoutMs` explicitly -- an explicit value always wins.

**Custom is the fourth option, and it is not a profile value.** Set knobs yourself, with or
without a profile also set; the explicit value wins either way. There is no `profile = custom`.

**Evolution policy.** These mappings are **curated, and MAY change in a MINOR release** -- for
example when stats-path redaction ships and `enableStats` becomes eligible. **An explicitly-set
knob is never affected by such a change.** That is what makes a future re-mapping a documented
curation update rather than a semver argument: the only configurations that move are the ones
that asked for "whatever the current recommendation is".
## ps_host

**What it does.** Selects the executable used to host PowerShell Editor Services (PSES).

**Type:** string. **Default:** `pwsh`.

The value is used as-is as the host executable and is resolved on `PATH`; any resolvable
PowerShell host is accepted, so this is not a fixed two-value enum. The two **recommended and
supported** values are `pwsh` (PowerShell 7.4.6 or later, the default, and the only combination tested in
CI) and `powershell` (Windows PowerShell 5.1). If the preferred executable cannot be resolved,
the plugin falls back through `pwsh` then `powershell`.

With `powershell`, every Windows PowerShell 5.1 process the plugin starts -- the daemon, PSES, the native-serve shim's
PSES and each scan child -- gets the parent's `PSModulePath` without PowerShell 7's CurrentUser, AllUsers and `$PSHOME`
module directories, as PowerShell 7's own call operator gives a `powershell.exe` it starts; nothing else about its
environment changes (dispatch 000325, owner ruling REL2-R2). Every hook runs under `pwsh`, and before this a 5.1 daemon
started from one inherited those directories, could not load its core modules, and its PSES never answered initialize:
a session whose `ps_host` was `powershell` came up `unavailable`, and a PowerShell 7 scan given `-PsHost powershell`
exited `4` (measured on Windows).

## ruleset

**What it does.** Selects which PSScriptAnalyzer rule set applies on the **live edit path** when
no repo-local `PSScriptAnalyzerSettings.psd1` and no `settingsPath` override resolve first.

**Type:** string. **Values:** `pses-default` (default), `base`.

- **`pses-default` (default).** Keeps PowerShell Editor Services' built-in no-settings rule set
  (about 15 rules) -- the live surface is unchanged from prior versions.
- **`base`.** Opts in to the plugin's shipped, **explicitly enumerated** base ruleset
  (`rulesets/base.psd1`): PSScriptAnalyzer's full default-on set **minus** the compatibility-profile
  rules. It is enumerated explicitly so the surfaced set is deterministic and does not drift when
  the pinned analyzer is bumped (regenerate with `scripts/regen-base-ruleset.ps1`). Opting in
  broadens the live surface -- notably `PSAvoidUsingWriteHost` and the three Error-severity
  security rules `PSAvoidUsingComputerNameHardcoded`,
  `PSAvoidUsingConvertToSecureStringWithPlainText`, and `PSAvoidUsingUsernameAndPasswordParams`
  start surfacing where the built-in set omits them.

**This knob selects among PSScriptAnalyzer rule sets only.** Six of the rules this plugin can
surface are **not** PSScriptAnalyzer rules -- they are written here, because the judgment each makes
cannot be reached from a file's own syntax tree. They are named, with the test that decides what
belongs among them, in [the Assurance Pack](assurance-pack.md), and this knob does not select them.

**Precedence: repo settings always win.** An explicit `settingsPath` and a repo-local
`PSScriptAnalyzerSettings.psd1` **both win over the base** -- the base only fills the gap when
neither is present. The existing noise controls (`scopeToEdit`, `perFileCap`,
`severityThreshold`) still apply on top, and the default is deliberately **not** flipped: the
broadened surface never activates unless you opt in.

## settingsPath

**What it does.** An **absolute** path to a `PSScriptAnalyzerSettings.psd1` the analyzer should
honor, overriding auto-discovery.

**Type:** string (absolute path). **Default:** empty (auto-discover).

Auto-discovery walks up from the edited file to the nearest `PSScriptAnalyzerSettings.psd1`,
bounded at the project root. The path **must be absolute** -- a relative value is ignored -- and
the plugin never executes the file; PSES is the trusted consumer. An empty value uses
auto-discovery.

**A settings file PSScriptAnalyzer would reject is not handed to PSES** (dispatch 000306). Such a
file -- a key it does not accept, a value of the wrong shape, a `CustomRulePath` entry that is relative
(to a directory or a drive) or that does not exist, a `CustomRulePath` that reaches no rule module or
assembly without `IncludeDefaultRules = $true`, a file that is not a settings table -- makes PSES
analyze *nothing* while it still
publishes a settled, empty result: zero findings that look clean. So the daemon first reads the file
the way PSScriptAnalyzer does, as data (parsed, never run), and when PSScriptAnalyzer would refuse it,
the session falls back to PSES's default rules and the daemon log says why. The file is checked when a
PSES session starts; an edit to it during a session is checked at the next session (owner ruling K08).
Deleting it during a session is not checked either, and can make an edit read clean when it is not: PSES's
next open or change then clears the diagnostics of every document it has open inside that pass, and the
daemon stores that pass, so an identical request is served zero findings from its cache (measured by
dispatch 000319's review, finding F1, on Windows PowerShell 5.1 and PowerShell 7; rechecking the settings
file within a session is left to leg B2).
The rules it checks, and what it cannot see, are in
[repository scanning](repository-scanning.md#settings-files-the-analysis-rests-on-dispatch-000306).

## orgPolicy

**What it does.** Points the plugin at a centrally-managed `PSScriptAnalyzerSettings.psd1` -- an
organization's own settings layer -- and **enforces its `ExcludeRules` and `SeverityOverrides`**
over whatever the local project configures.

**Type:** string (absolute path). **Default:** empty (off).

This is the **outermost** layer in the settings precedence chain, the only one that sits *above*
the repo-local file:

| Layer | Source | Effect |
|-------|--------|--------|
| **org policy** | `orgPolicy` (this knob) | its `ExcludeRules`, `SeverityOverrides`, `RequiredRules` and `ProhibitedSuppressions` are **enforced** and cannot be undone locally |
| explicit override | `settingsPath` | wins over discovery for everything below |
| repo-local | nearest `PSScriptAnalyzerSettings.psd1`, walked up from the edited file | wins over the ruleset and the default |
| plugin base ruleset | shipped `rulesets/base.psd1` when `ruleset` = `base` | wins over the default only |
| PSES default | -- | PSES's own no-settings rule set |

**The exclude path: the org wins.** Rules listed in the policy's `ExcludeRules` are applied as a
**final subtractive drop** over the surfaced findings, *after* every other filter has run. A rule
your organization excludes therefore cannot be brought back by a repo-local
`PSScriptAnalyzerSettings.psd1`, by `ruleInclude`, or by any other local setting -- there is no
code path that re-adds a dropped finding.

**The include path: repo-local still wins for `IncludeRules`.** The policy's own `IncludeRules` are
**advisory** and are not read. Forcing extra rules onto a project that has deliberately excluded
them produces findings nobody acts on, so the *membership* of the rule set stays a local decision.
This is a statement about the `IncludeRules` key specifically -- see `RequiredRules` below for the
one org-policy member that **does** force a rule's membership, deliberately named differently so
the two are never confused.

### `SeverityOverrides` -- how an organization states a requirement

`ExcludeRules` alone is **subtract-only**: it lets an organization take a rule away, and gives it
no way to say *"this one matters here."* `SeverityOverrides` is that missing half. It is an
optional table beside `ExcludeRules` in the same policy file, mapping **rule code** to
**severity**:

```powershell
@{
    ExcludeRules = @('PSAvoidUsingPositionalParameters')

    SeverityOverrides = @{
        'PSAvoidUsingWriteHost'     = 'Error'
        'PSAvoidUsingCmdletAliases' = 'Error'
        'PSUseApprovedVerbs'        = 'Information'
    }
}
```

An override is applied at the **same final position as the exclude drop, immediately after it**, so
it carries the same guarantee: **no repo-local settings file and no `ruleInclude` knob can put the
severity back.** A project that narrows its surface to a single rule still sees that rule at the
severity the organization set.

The severity names are `Error`, `Warning`, `Information`, `Hint`. Matching on rule code is
case-insensitive, as PSScriptAnalyzer's own matching is.

**Exclusion is the stronger verb.** A rule that appears in *both* `ExcludeRules` and
`SeverityOverrides` is **dropped**, not re-stamped. The drop runs first, and "an org exclude is
final" stays true without exception.

**Malformed entries are skipped, never guessed at.** A value that is not one of the four severity
names, a non-string value, a non-string key, or a `SeverityOverrides` that is not a table at all --
each is ignored, exactly as a non-string entry in `ExcludeRules` is ignored. An override naming a
severity nothing can rank would look like enforcement while enforcing nothing.

**The boundary, stated plainly.** An override **re-stamps a finding that is already on the
surface**; it cannot resurrect one that your local severity threshold dropped before the client
ever saw it. At the shipped default threshold (`Hint` -- the least severe level) nothing is
threshold-dropped and overrides are fully effective. A site that **raises** `severityThreshold`
can still hide a rule the organization wanted raised. Closing that gap means moving the org layer
into the analyzer's own filter rather than applying it to the results, which is a larger change
with a real compatibility cost; it is deliberately not done here, and this limitation is asserted
by a test rather than only described.

**A v1 policy file is unaffected.** A policy with no `SeverityOverrides` key behaves byte-for-byte
as it did before this feature existed, and adds no new knob: the key lives inside the policy file
the `orgPolicy` path already points at.

**It fails open, but never silently.** Every failure -- a missing file, an unreadable file, an
unparseable one, a rule code that is not a rule name (see
[the canonical hashing rules](#policy-identity-and-application-evidence-dispatch-000305)), or a
**relative** path (only absolute paths are honored, for the same reason as
`settingsPath`: a relative path would resolve against whatever directory Claude Code launched in)
-- applies **no** exclusions and writes exactly **one** warning to `logs/lsp-client.log`. A policy
that cannot be read never blocks your edit, and never quietly stops enforcing without saying so. A
readable policy that simply declares no `ExcludeRules` is a valid no-op and warns about nothing.

**It cannot execute code.** The policy file is read through `Import-PowerShellDataFile`, which
parses in PowerShell's **restricted** language mode -- data only, no commands, no expressions. A
policy file containing a command invocation fails to parse (and degrades as above) rather than
running it.

**Optional integrity verification.** Because this layer's `ExcludeRules` cannot be re-enabled
locally, whoever can **write** the policy file controls what the analyzer enforces fleet-wide. If
you want that file pinned, drop a **`.sha256` companion beside it** -- same name, plus the
extension:

```
\\share\pssa\PSScriptAnalyzerSettings.psd1
\\share\pssa\PSScriptAnalyzerSettings.psd1.sha256
```

The companion holds the expected SHA-256 of the policy file, either as a bare 64-character hex
digest or in the familiar `sha256sum` shape (`<hash> *<filename>`). Generate it with:

```powershell
(Get-FileHash -Algorithm SHA256 -LiteralPath '\\share\pssa\PSScriptAnalyzerSettings.psd1').Hash |
    Set-Content -LiteralPath '\\share\pssa\PSScriptAnalyzerSettings.psd1.sha256'
```

When the companion is present the policy must hash to it **before any exclusion is lifted**. A
mismatch -- or a companion that is unreadable or declares no digest -- applies **no** exclusions
and writes exactly **one** warning, exactly like every other failure above. An expectation that
cannot be checked is treated as unmet rather than waved through, because a gate that passes what
it cannot verify is not a gate.

There is **no knob for this**: the companion is discovered from the policy path itself. When no
`.sha256` file is present nothing is checked and behavior is byte-for-byte what it was before the
feature existed, so this is purely opt-in and existing deployments are unaffected.

**A failed integrity check still fails OPEN by default** -- exclusions drop, analysis proceeds. A
fleet that wants a missing or mismatched policy to block the edit instead can opt into
[`POWERSHELL_LSP_POLICY_MODE=closed`](#powershell_lsp_policy_mode).

Parse errors are never dropped: an `ExcludeRules` list names PSScriptAnalyzer rules, and a syntax
error is not a rule. Rule names match **case-insensitively**, as PSScriptAnalyzer's own do. Empty
(the default) reads no file, applies no filter, and leaves the diagnostics surface byte-for-byte
identical to a build without this layer.

Example policy on a share:

```powershell
@{
    ExcludeRules = @(
        'PSAvoidUsingWriteHost',
        'PSUseShouldProcessForStateChangingFunctions'
    )
}
```

### `RequiredRules` -- forcing a rule onto the analysis surface (dispatch 000294)

`ExcludeRules` and `SeverityOverrides` both only ever act on a rule PSES already runs. `RequiredRules`
is the one org-policy member that can turn on a rule that would not otherwise fire at all -- an
optional list beside `ExcludeRules`, naming PSScriptAnalyzer rule codes:

```powershell
@{
    RequiredRules = @('PSAvoidGlobalVars', 'PSAvoidUsingConvertToSecureStringWithPlainText')
}
```

**How it reaches PSES.** PSES's own no-settings default is a fixed 15-rule list, pinned from the
PowerShellEditorServices source at the tag this build verified it against. When `RequiredRules`
names anything, the daemon writes a **new** settings file under the plugin's own data root that runs
the required rules beside the rules that would otherwise run (dispatch 000306, owner ruling R03):

- **no settings file** (none in the repository, no `settingsPath` override, `ruleset` left at
  `pses-default`): its `IncludeRules` is the shipped 15-rule default plus the required rules;
- **a settings file that names its own `IncludeRules`** (the shipped `ruleset = base` file does): its
  `IncludeRules` is that list plus the required rules;
- **a settings file PSScriptAnalyzer accepts that names no `IncludeRules`** -- the usual repository
  file (or `settingsPath` override), with `ExcludeRules`, `Rules` or a `CustomRulePath` -- or whose
  `IncludeRules` has no entry (`IncludeRules = @()`, which PSScriptAnalyzer reads exactly as none:
  dispatch 000307, review finding B1b-OOB2-R03): it names no `IncludeRules` either. PSScriptAnalyzer
  runs every enabled rule for such a file, and so it does for
  the merged one: the repository's rules, those its `Rules` entries switch on and its custom rules all
  still run, and the required rules run because a required rule is taken out of the file's
  `ExcludeRules` (by name, in any case, and -- when the file carries no `CustomRulePath` -- from under a
  pattern: below), a required configurable rule is switched on, and `IncludeDefaultRules = $true` is set
  beside a `CustomRulePath` (all below). Before this release the merge wrote the 15-rule default plus
  the required rules here too, so whenever `RequiredRules` named anything every other rule the
  repository ran stopped running -- `PSAvoidUsingWriteHost`, a `PSAvoidLongLines` it switched on
  through `Rules`, its `CustomRulePath` rules -- while a managed scan certified (review finding
  B1b-R03; measured, both hosts); and for `IncludeRules = @()` it wrote the required rules alone.

A settings file PSScriptAnalyzer rejects merges as before: its accepted entries are carried, onto its
own `IncludeRules` when it names one PSScriptAnalyzer accepts and onto the 15-rule default otherwise --
the session already uses PSES's defaults in place of such a file, and a managed scan refuses it.
Nothing in the repository, and no file the user or the project owns, is ever edited to do this.

**What the merged file carries** (dispatch 000306). Every entry of the repository's settings file that
PSScriptAnalyzer accepts -- its `Rules` (each rule's `Enable` flag and arguments, except that a required
rule is switched on: below) and `Severity` included -- and nothing it rejects. Before this release the merge kept a fixed key list instead: it
dropped `Rules` and `Severity`, the keys PSScriptAnalyzer reads, and carried `Severities`,
`RuleArguments` and `FilePath`, which it rejects. So whenever `RequiredRules` merged, a repository's
rule configuration vanished -- a configurable rule it had switched on with `Enable = $true`, such as
`PSAvoidLongLines`, went silent -- and a repository file already holding one of those rejected keys
produced a merged file PSScriptAnalyzer refused, so PSES analyzed nothing at all. Carrying `Rules` was
not enough on its own: in a file that names no `IncludeRules`, the 15-rule `IncludeRules` the merge
then wrote kept `PSAvoidLongLines` from running anyway, until owner ruling R03 (above). (Dropping
`Severity` changed nothing observable: PSES passes its own `-Severity` beside the settings file, which
overrides a settings file's `Severity` -- measured.) Every number a rule argument holds keeps its type
and value in the merged file (review finding B1b-I01): an `[int]` as itself, a decimal as a `d`
literal, and any other -- `[uint32]`, `[byte]`, `[single]`, `[long]`, `[double]` and the rest -- behind a
cast of its text; such an argument used to be written `$null`, the merged file then read rejected, and
`RequiredRules` went unenforced for that session. The merged file is read back and checked like any
other settings file before PSES sees it.

**Guarded against version drift.** The pinned 15-rule default is trusted only when the running
PSES's own version tag matches what that list was verified against. On a mismatch, and only when the
merge would use that list (no settings file, or a rejected one with no accepted `IncludeRules` of its
own), the daemon **declines to merge** rather than
risk shipping a stale list as PSES's replacement default -- one warning, `RequiredRules` goes
unenforced for that session, and every other diagnostic is unaffected. The "running" version is the
`ModuleVersion` of the PowerShellEditorServices manifest the daemon actually launches, read from disk
(since dispatch 000305; before it, the guard was handed its own verified tag and could never refuse).
With the pinned bundle the two agree and nothing changes; an unreadable manifest reads `unknown` and
the guard declines.

**Where the merged file lives.** Under `orgpolicy-settings/` in the plugin's data root, named by the
SHA-256 of its exact bytes (`merged-settings-<16 hex>.psd1`) -- its text as UTF-8, opened with a UTF-8 byte
order mark when the text holds a character outside ASCII, so Windows PowerShell 5.1 reads it as PowerShell 7
does (dispatch 000308; an all-ASCII file is written, and named, exactly as before) -- written to a temporary
file and renamed into place, then read back and re-hashed before the daemon uses it. PSES hands that path to
PSScriptAnalyzer on every pass, so two daemons sharing a data root with different policies (a scan
beside an interactive session, say) must never rewrite one file; identical settings share one file
and different settings never do. **Old files are removed** (dispatch 000306): after each merge the
daemon deletes the merged files on its data root that no LIVE daemon's session record names and that
were last written more than ten minutes ago, and the orphaned `orgpolicy-merged-settings.psd1` an
earlier release left in the data root (unless a daemon from that earlier release is still running).
It removes nothing else: never a file outside `orgpolicy-settings/` but that one, never a directory,
and nothing at all when a session record cannot be read.

**Exclusion is still the stronger verb.** A rule named in *both* `RequiredRules` and `ExcludeRules`
is dropped from the merge, not forced on -- the same ordering `SeverityOverrides` above already uses
against `ExcludeRules`. A rule `RequiredRules` names but only a **repo-local** settings file
excludes is forced on regardless: the org is the outermost voice on the include side exactly as it
already is on the exclude side.

**The repository's rule lists are read the way PSScriptAnalyzer reads them** (dispatch 000307, leg
B1c). PSScriptAnalyzer 1.25.0 matches an `IncludeRules` or `ExcludeRules` entry against the whole rule
name, ignoring case, with `*` standing for any run of characters; every other character is literal --
`?`, `[s]`, `.`, a backslash and surrounding blanks included (`' PSAvoidGlobalVars '` names no rule) --
and it matches a custom rule by its bare name, `Measure-Name`, never by the `Module\Measure-Name` its
findings carry (all measured, the same on Windows PowerShell 5.1 and PowerShell 7). An exclusion beats
`IncludeRules` and an `Enable = $true`. So:

- **A pattern in the repository's `ExcludeRules` no longer keeps a required rule off** (review finding
  B1b-OOB2-R01). The merge used to take out only an entry spelled like the required rule, so
  `ExcludeRules = @('PSAvoid*')` or `@('*')` kept `PSAvoidGlobalVars` from running -- beside the
  repository's own `IncludeRules`, and over a required configurable rule the merge switched on, alike --
  while a managed scan certified. Now an entry PSScriptAnalyzer reads as naming a required rule is taken
  out when it has no `*`, and a pattern is written instead as the built-in rules it matches, minus the
  required ones: with no `CustomRulePath` those are the only rules the analysis has, so every other rule
  the repository's pattern excluded stays excluded. **Refused beside a `CustomRulePath`** (owner ruling
  RV-03, dispatch 000307 correction round 1): there the pattern may also match custom rules that no static
  read can list, and narrowing it to the built-in rules would run custom rules the repository excluded; so
  it is kept as written, the required rule it shuts out is named as one that cannot run, and a managed
  scan refuses (below).
- **A required custom rule runs however `RequiredRules` spells it** (review finding B1b-OOB2-R02).
  Written into `IncludeRules` as `Module\Measure-Name`, a required custom rule matched nothing, so
  wherever the merged file named `IncludeRules` -- a repository naming its own, with or without
  `IncludeDefaultRules` -- it never ran, and a repository's exclusion of its bare name kept it off, while
  a managed scan certified. Now the merge writes the bare name into `IncludeRules` and takes the
  repository's exclusion of that name out; `RequiredRules` may name the rule either way. A pattern over
  the bare name is the case above: a custom rule needs a `CustomRulePath`, so such a pattern is kept, the
  rule is named as one that cannot run, and a managed scan refuses.
- **`IncludeRules = @()` is no `IncludeRules`** (review finding B1b-OOB2-R03), as the list above says. A
  list of blank entries (`@('')`) selects nothing in PSScriptAnalyzer and is still merged onto.
- **Every `ExcludeRules` entry is written exactly as the repository gave it** (owner ruling RV-04, review
  finding B1c-RV-04; dispatch 000307 correction round 1). The merge wrote each entry trimmed, so
  `ExcludeRules = @(' PSAvoidUsingWriteHost ')` -- which names no rule, and so excludes nothing -- excluded
  `PSAvoidUsingWriteHost` once merged, and `' PSAvoid* '` was narrowed to every non-required `PSAvoid`
  rule: rules the repository runs stopped running while a managed scan certified. Now an entry is matched
  and written as given, so a padded one still names no rule once merged. An entry spelled like a required
  code is still taken out, padded or not, and a blank one is still dropped; neither names a rule.

**A required rule the merged settings cannot run is named** (review finding B1b-OOB2-R04). A
`RequiredRules` code with no rule behind it -- a misspelled built-in name, a rule only another analyzer
version has, or a custom rule whose module no `CustomRulePath` loads -- was written into the merged file,
matched nothing (PSScriptAnalyzer says nothing about an unknown name: measured) and never ran, while a
managed scan certified. The daemon now checks the merged file it hands PSES for every required rule it
cannot run: a code that is none of PSScriptAnalyzer's 75 built-in rules while the settings carry no
`CustomRulePath`, a rule an `ExcludeRules` entry still matches, one a non-empty `IncludeRules` does not
select, a built-in rule beside a `CustomRulePath` without `IncludeDefaultRules = $true`, and -- a
backstop to the switch-on below (owner ruling RR-01, dispatch 000307 correction round 2) -- a
configurable rule, however `RequiredRules` spells it, whose `Rules` entry under its canonical name (the
key PSScriptAnalyzer matches, case-sensitively) does not set `Enable = $true`. Each is
named in the daemon log and in its application evidence (`requiredRules.cannotRun`), and every scan,
managed or not, names it on stderr. **A managed scan refuses it** (owner rulings RV-02 and RV-03,
dispatch 000307 correction round 1): it is NOT CERTIFIED, with `policy-required-rule-cannot-run`. An
unmanaged scan only warns, and the in-agent edit hook stays silent.
Beside a `CustomRulePath`, whether a required custom rule is in the modules it loads cannot be seen
without loading them: that is left to a runtime signal (leg A3, owner ruling K01b).

**A required rule is switched on, too** (owner ruling R01, review finding B1b-R01). A repository's
`Rules` can switch a *configurable* rule off with `Enable = $false` however `IncludeRules` names it, and
a configurable rule that is off by default does not run from `IncludeRules` alone. So the merged file
gives every configurable rule `RequiredRules` names `Enable = $true` -- overriding a repository's
`Enable = $false`, and carrying its other arguments for that rule -- and so a required configurable
rule that is off by default (`PSAvoidLongLines` and sixteen others) runs as well. A custom rule the
repository configures with an `Enable` key is switched on the same way. PSScriptAnalyzer 1.25.0 has 21
configurable rules (measured; the list is pinned and re-measured by a test); `Enable` means nothing to
any other rule. One limit, measured: a configurable rule that cannot run without settings the
repository does not give it -- `PSUseCompatibleCommands` and `PSUseCompatibleTypes` need
`TargetProfiles` -- is switched on and finds nothing (PSScriptAnalyzer reports "TargetProfiles cannot
be empty" and analyzes the rest).

**And beside a repository's custom rules** (owner ruling K02, review finding B1b-K02). A settings file
with a `CustomRulePath` and no `IncludeDefaultRules = $true` makes PSScriptAnalyzer load *only* the
custom rules, so no built-in rule `IncludeRules` names runs -- measured, a merged file of that shape
analyzed nothing at all. When the merge carries a repository's `CustomRulePath` and a required rule is a
built-in one, the merged file sets `IncludeDefaultRules = $true` (over the repository's `$false`, if it
wrote one). When the repository's file names no `IncludeRules` (above), that runs every enabled
built-in rule beside the custom ones, not only the required one -- more than the repository's file
runs alone, never less (measured).

**The boundary, stated plainly.** Exactly like `SeverityOverrides` above: a required rule's finding
still passes through your local `severityThreshold` once it fires. At the shipped default (`Hint`)
nothing is dropped; a site that raises the threshold can still hide a rule the organization
required. Closing that gap is the same larger, not-yet-made change named above, and is asserted by a
test rather than only described.

**Empty is the pre-existing behavior, byte-for-byte, and every other guarantee above still holds.**
No `RequiredRules` key -- true of every policy written before this feature existed -- takes the
daemon down its exact prior path. The key is read from the same parse, behind the same integrity
gate, into the same single warning as `ExcludeRules` and `SeverityOverrides`, so the fail-open,
no-code-execution and `.sha256` integrity guarantees described above apply to it identically. No new
`userConfig` knob is added; the key lives inside the same `orgPolicy` file this section already
describes.

### `ProhibitedSuppressions` -- forbidding a suppression, enforced two ways (dispatch 000294)

An optional list, beside `ExcludeRules`, naming rule codes an organization has decided may never be
silenced with a `[SuppressMessageAttribute(...)]` in source:

```powershell
@{
    ProhibitedSuppressions = @('PSAvoidUsingPlainTextForPassword')
}
```

PSScriptAnalyzer's own settings object has no suppression-aware property at all, so this cannot ride
the same settings-file channel `RequiredRules` uses. It is enforced at **two** different points
instead, deliberately not the same shape:

- **On the live edit path**, a plugin-owned rule (`ProhibitedSuppression`, listed in
  [the assurance pack](assurance-pack.md)) flags the `SuppressMessageAttribute` itself -- cheap, and
  it reports the *suppression*, not the finding hidden underneath it. It fires on the
  fully-qualified, conventional, and `using namespace`-bare spellings of the attribute alike.
- **On the repository / CI path**, `lsp-scan.ps1` takes a `-OrgPolicyPath` CLI parameter
  (deliberately a parameter, not a `userConfig` knob, matching `-Format` / `-FailOn`'s own
  rationale: a CI invocation names its inputs explicitly). When set, the scan runs one additional,
  restricted `-IncludeSuppressed` analyzer pass and re-surfaces a hidden finding under its **real**
  rule id -- true enforcement, paid once per scan rather than once per keystroke. Since dispatch
  000305 the same `-OrgPolicyPath` also drives the scan's MAIN pass (see below), so a scan reports
  the edit-path `ProhibitedSuppression` finding too -- the same finding the hook raises while editing.
  The pass covers every file the scan analyzed, whatever its name holds (dispatch 000324, owner ruling
  REL1-R3). `Invoke-ScriptAnalyzer` has no `-LiteralPath`, and its `-Path` reads `[`, `]`, `*` and `?`
  as wildcards, so the pass hands it each file's path with a backtick before every backtick, `[`, `]`,
  `*` and `?` -- written by the plugin itself, because `[WildcardPattern]::Escape` leaves a backtick
  as it is on Windows PowerShell 5.1. Before, a file named `thing[1].ps1` was read as a pattern: the
  pass analyzed `thing1.ps1` when one existed and nothing when none did (measured on Windows
  PowerShell 5.1 and PowerShell 7), so the file's own suppression was never re-surfaced, and on
  Windows PowerShell 5.1 a managed scan certified (on PowerShell 7 such a file was not analyzed at
  all, and the scan refused).

Empty (the default, and every policy written before this feature existed) runs neither pass, costs
nothing, and -- like `RequiredRules` above -- inherits the same fail-open and integrity guarantees
this section already describes, since it is read from the same parse behind the same gate.

### Policy identity and application evidence (dispatch 000305)

**`lsp-scan.ps1 -OrgPolicyPath` drives the whole analysis.** Until this release the flag reached only
the suppression pass above: the daemon and the per-file hook never saw it, so `RequiredRules`,
`SeverityOverrides` and `ExcludeRules` did not govern a scan's findings unless the same policy also
arrived through the environment -- and an ambient `orgPolicy` value could govern them instead. Now the
scan hands the declared path to every child it starts: the daemon merges its `RequiredRules`, and the
per-file hook applies its exclusions, overrides and prohibited suppressions. Every spelling of the
knob the option resolver accepts is removed from each child first, so an ambient value cannot win.
This changes the old suppression-only behavior on purpose (owner ruling O03, "full main pass").

**One resolver, three separate things.** `scripts/lib/lsp-policy.ps1` reads the policy through the
same `Import-OrgPolicy` the hook has always used -- same absolute-path rule, integrity gate, restricted
parse and single warning -- and keeps apart:

| | What it is |
|---|---|
| requested | the path, where it came from (`cli`, `knob`, `daemon`), the SHA-256 of the file as read, the `.sha256` sidecar verdict |
| effective | the policy that actually governs analysis, in a canonical form, and its **policy identity** (`effectiveSha256`) |
| applied | what each party recorded doing with it: the daemon's `RequiredRules` version guard, its merged-settings write (re-read and re-hashed), the settings file it handed PSES and -- since dispatch 000306 -- its verdict on whether PSScriptAnalyzer accepts the settings files the analysis rests on; the hook's adjudication of each file's findings |

**The canonical hashing rules.** The identity is the SHA-256 (lower-case hex) of this UTF-8 text, LF
line ends including the last: a first line `powershell-lsp/effective-policy 1`, then one line per
member in four sections in fixed order -- `exclude`, `override`, `prohibit`, `require` -- each the
verb, a TAB and the rule code with ASCII `A`-`Z` folded to `a`-`z` and nothing else folded (an
override adds a TAB and the canonical severity), sorted ordinally within its section. Rule codes are
folded because they match case-insensitively everywhere the policy is applied. **A rule code must be
a rule name** -- ASCII letters, digits, `_`, `-`, `.` and `\` (a custom rule reports itself as
`Module\Measure-Name`; `RequiredRules` may name it that way or bare, dispatch 000307), padded only by ASCII whitespace -- in every member and every
`SeverityOverrides` key; a policy naming anything else (a TAB or line end inside a code, a space, a
wildcard, a non-ASCII character) is refused as unreadable (`policy-unreadable`, one warning, fail-open
as for any unreadable policy). So no code can carry the text's separators, two different effective
policies never share an identity, and every host computes the same identity from the same file.
Exclusion stays the stronger verb in the
identity too: a rule the policy both requires and excludes is not required, and an override on an
excluded rule is moot, so neither appears. So two files that enforce the same thing -- reordered,
re-cased, commented, with duplicates or moot entries -- have one identity, while each member and each
override's severity moves it. An unusable policy has **no** identity.

**Not required is not failed.** A policy with no `RequiredRules` needs no merged settings file; one
with no exclusions, overrides or prohibitions asks nothing of the hook; one with no prohibitions needs
no suppression pass. Those are recorded as `not-required` and are never enforcement failures. Only an
obligation that was required and not met fails a managed scan.

**Managed scans.** `lsp-scan.ps1 -PolicyMode closed`, given explicitly, certifies a scan only when a
usable declared policy AND each party's evidence that it was applied are present. Nothing else makes
a scan managed: `POWERSHELL_LSP_POLICY_MODE` keeps its interactive meaning and never selects
certification (owner ruling, dispatch 000306), so `/powershell-lsp:scan` is always unmanaged. See
[repository scanning](repository-scanning.md#policy-the-full-main-pass-and-managed-scans) for every
refusal. An unmanaged scan (the default) certifies and refuses nothing; with `-OrgPolicyPath` it reports
the policy identity, and an unusable policy is still a fail-open warning there.

**The severity-threshold boundary is unchanged, and unmanaged.** The limitation described under
`SeverityOverrides` and `RequiredRules` -- a raised local `severityThreshold` can still hide a finding
the organization wanted -- belongs to developer assistance. A managed scan declares its own threshold
(`Hint`) and refuses to certify when the daemon reports anything else.

**The trust boundary.** Everything here runs as the same user as the analyzer. That user -- or an agent
acting as that user -- can edit the policy file, its `.sha256` sidecar, the plugin, and the evidence
the plugin writes. A checksum beside an editable file is integrity *evidence*, not an independent root
of trust, and the policy identity proves which policy was applied, not that nobody changed it. Enforce
a release requirement on a protected CI runner whose policy is controlled by someone other than the
author of the change.

## severityThreshold

**What it does.** Sets the least-severe diagnostic level to report. More-severe levels are
always included, so a threshold of `Warning` reports Errors and Warnings only.

**Type:** string. **Values:** `Error`, `Warning`, `Information`, `Hint` (default).

Severity ranks are `Error` (1) > `Warning` (2) > `Information` (3) > `Hint` (4); a diagnostic is
kept when its rank is at least as severe as the threshold. `Hint` (the default) keeps every
severity. This filter applies on top of whatever PSES publishes, alongside `ruleInclude` /
`ruleExclude`.

## ruleInclude

**What it does.** When set, reports **only** the listed PSScriptAnalyzer rule codes and drops
everything else -- an exclusive allowlist.

**Type:** string (comma-separated rule codes). **Default:** empty (report all rules).

Example: `PSUseApprovedVerbs,PSAvoidUsingCmdletAliases`. An empty value applies no allowlist.

## ruleExclude

**What it does.** Suppresses the listed PSScriptAnalyzer rule codes from the surfaced
diagnostics.

**Type:** string (comma-separated rule codes). **Default:** empty (suppress nothing).

Example: `PSAvoidUsingWriteHost`. An empty value suppresses no rules.

## perFileCap

**What it does.** Caps the number of diagnostics reported per file; any beyond the cap collapse
into a single `... and N more` line.

**Type:** string (integer count). **Default:** `20`. A value of `0` disables the cap (report
every diagnostic).

## scopeToEdit

**What it does.** Filters the surfaced diagnostics to those overlapping the lines the edit
touched (plus `editContextLines` of context), so the feedback is what the edit is responsible
for rather than the whole file.

**Type:** string (boolean). **Values:** `true` (default), `false`. `0` / `false` / `off` report
whole-file.

It **fails open to whole-file** whenever the touched range cannot be determined -- a new-file
`Write`, a failed edit, or an unparseable payload -- so scoping **never hides a diagnostic**; the
worst case is showing more than strictly necessary, never less.

## editContextLines

**What it does.** Extra lines of context kept above and below the touched range when
`scopeToEdit` is on.

**Type:** string (integer count). **Default:** `0`.

The edit's structured patch already includes a few context lines, so the default of `0` is
usually right; raise it to widen the window around each edited region.

## formatOnEdit

**What it does.** After an edit, optionally runs PSScriptAnalyzer's `Invoke-Formatter` over the
edited file -- honoring the repo's own `PSScriptAnalyzerSettings.psd1` formatter rules when
present -- and either suggests the formatted result or writes it back under guard.

**Type:** string. **Values:** `off` (default), `suggest`, `apply`.

- **`off` (default).** Does nothing; the diagnostics surface is unchanged.
- **`suggest`.** Surfaces the formatted result as a **suggestion** -- a compact unified diff,
  clearly labelled and distinct from a diagnostic. In this mode the hook **never rewrites your
  file**; it only suggests, so editing is never disrupted.
- **`apply`.** Additionally **writes the formatted result back** -- the one mode that ever
  touches your file -- behind a deliberately strict guard:
  - **Stale-write compare-and-swap.** The file's bytes are fingerprinted when formatting starts
    and re-checked immediately before the write; if anything changed the file in between, the
    apply **aborts** and your newer content is left untouched (the concurrent edit always wins).
  - **Atomic write.** The formatted bytes are staged and swapped in atomically, so a crashed
    write can never leave a torn or half-written file.
  - **Byte fidelity.** The original BOM state and dominant line-ending style are preserved; the
    only byte difference from your file is the formatting change itself.
  - **Abort to suggestion for risky inputs.** A file with **mixed** line endings, or a non-UTF-8
    (for example UTF-16) file, **aborts to a suggestion** rather than risk a broader rewrite.
  - **Loud, and re-read.** An applied write is **announced loudly**, plainly stating the file
    **was modified** and telling the agent to re-read before its next edit (its in-context copy
    is now stale). Diagnostics for that turn are omitted to avoid stale line numbers.

`apply` is **doubly opt-in**: only the exact value `apply` activates it -- a boolean-truthy value
like `true` maps to the safe `suggest`, never to `apply`. Any failure or ambiguity degrades to a
suggestion or to nothing, the hook always exits 0, and a file that already matches the configured
style is never touched.

## moduleAwareness

**What it does.** When enabled, adds an **Information**-severity hint when a command in the
edited file is exported by a **known** module that is **not installed** on this machine, so the
call would not resolve.

**Type:** string. **Values:** `off` (default), `suggest`.

The hint is driven by a **shipped, offline command-to-module index** (`rulesets/command-module-index.psd1`)
-- a curated map of common first-party and Gallery modules (Az, Microsoft.Graph, Exchange Online,
ActiveDirectory, Pester, and more) to the commands they export -- regenerated offline from a
vendored source snapshot by `scripts/regen-command-module-index.ps1` and refreshed only by a
deliberate release. The message is actionable, for example: *"`Get-MgUser` is exported by module
`Microsoft.Graph.Users`, which is not installed on this machine; Install-Module
Microsoft.Graph.Users or import it."*

It is built to be quiet and correct: it fires **only on positive identification** and degrades to
**silence** on any ambiguity.

- It flags only a **literal command name** that is a hit in the shipped index -- never an unknown
  command (an unknown name is not evidence of a missing module; it could be your own function or
  private tooling).
- It stays silent when the command is a **built-in**, is **defined in the file** (a function or
  alias), is pulled in by a **literal dot-source** the check follows, or when the module is
  **declared** via `#Requires -Modules`, the nearest manifest's `RequiredModules`, or a literal
  `Import-Module`.
- It suppresses the **whole file** on a **dynamic** include it cannot resolve (for example
  `. $path` or `Import-Module $name`) -- it never guesses across something it cannot read.
- Because PowerShell auto-loads an installed module on first use, a command whose module **is**
  installed resolves fine -- so the hint fires **only** when the module is absent. Install-state is
  read **once per session** by a background snapshot taken off the critical path; until that
  snapshot is ready, the check stays **silent**.

It **never rewrites your file** and adds **no** edit-path network or latency (the index is a
shipped artifact; install-state is read once per session). `off` (the default) does nothing and
the diagnostics surface is byte-for-byte unchanged.

## referenceSurfacing

**What it does.** When enabled, surfaces **bare per-function facts** for the edited file, drawn from a
**session workspace index**: for a function DEFINED in the file, how many OTHER workspace files reference
it and whether it is exported; for a command CALLED in the file whose UNIQUE definition is elsewhere,
where it is defined.

**Type:** string. **Values:** `off` (default), `counts`.

The facts ride the existing `additionalContext` channel in a distinct `References:` section as additive
**Information** -- they are **facts, not diagnostics**. A reference count names nothing wrong, so this
adds **no new diagnostic rule code, no "fix", and no new status token** (the 1.2 diagnostics taxonomy is
untouched); it is the shape `Project intelligence:` (dispatch 000062) and `Correction check:` (dispatch
000061) already use for non-defect signal. Example lines:

- `Get-Widget -- referenced by 3 files, exported`
- `Invoke-Helper -- defined in scripts/lib/helper.ps1`

Like module awareness, it is built to be quiet and correct -- a *wrong* count would teach you to distrust
every count -- so it fires only on **positive, unambiguous identification** and degrades to **silence**
on any ambiguity:

- A **dynamic invocation** (`& $name`), a **string-built** name, or any call with no literal name
  contributes nothing to a count and never surfaces.
- A **dynamic** dot-source or `Import-Module` (`. $path`, `Import-Module $name`) suppresses the **whole
  file** -- a dynamic include could define names the index cannot see, so it never guesses across it.
- A name **defined in more than one** workspace file is silent (a count cannot say WHICH definition is
  referenced); a name that **shadows a builtin cmdlet** is silent (ambiguous at the call site).
- A definition with **no** cross-file references AND no export has nothing positive to say, so it is
  silent; the section only lists functions it has a fact about. Export state is read from a manifest's
  literal `FunctionsToExport` (a wildcard export is treated as indeterminate).

**How the index is built.** Once per session, a **background** parse of the workspace's `.ps1` / `.psm1`
/ `.psd1` files, rooted at the project directory and taken **off the critical path** so it **never
delays your first edit**; until it latches ready the check stays **silent**. It is bounded (noise
directories such as `.git` and `node_modules` are skipped, and the file count is capped) and best-effort
(a per-file parse error is skipped). Each subsequent edit costs only a parse of the edited file --
**shared** with module awareness, never a second parse -- plus a few hashtable lookups (survey-measured
at a few milliseconds; the per-edit budget bar is 150 ms). Because the index is a **session snapshot**,
cross-file counts reflect the workspace as of session start.

It **never rewrites your file** and adds **no** edit-path network. `off` (the default) builds no index,
runs no check, and the diagnostics surface is byte-for-byte unchanged.

## nativeServe

**What it does.** When set to `shim`, serves **hover**, **go-to-definition**, **find-references**,
and **documentSymbol** to Claude Code's **native** LSP client on a `.ps1` / `.psm1` / `.psd1`, so
navigation resolves through PowerShell Editor Services rather than only the diagnostics from the
warm hook.

**Type:** string. **Values:** `off` (default), `shim`. Anything else -- including a typo, a blank,
or a value this build does not recognize -- resolves to `off`. `auto` is **not** a value.

> **Corrected in 1.31.2 (dispatch 000233): before this release, setting this knob had no effect.**
> The serve subprocess read the knob from the `CLAUDE_PLUGIN_OPTION_NATIVESERVE` environment
> variable, and Claude Code exports those variables to plugin **hooks** but not to plugin **LSP
> server subprocesses**. The manifest had not declared the supported alternative -- a
> `${user_config.*}` mapping inside the server's own `env` block -- so `nativeServe = shim` was
> configured by the user and resolved as `off` by the process that acts on it, silently, in every
> release up to and including 1.31.1. The manifest now declares that mapping for `nativeServe`,
> `ps_host` and `profile`, the serve log states each knob's effective value **and its provenance**
> on every launch, and `/doctor` reports configured against effective. **`ps_host` was affected the
> same way and matters even at `nativeServe = off`**, because the shim launches PSES through it in
> transparent-relay mode too: before this release the PSES child host was always `pwsh` regardless
> of what you set. Diagnostics -- the plugin's primary surface -- were never affected, because the
> hook and daemon path does receive those variables.

**Why it needs a shim.** Once the server is registered, Claude Code launches PSES but its LSP
client currently rejects the standard server-to-client requests PSES sends during initialization
(the upstream `#1359`-class handshake gap), so init times out (about 30 s) and nav never serves.
`nativeServe = shim` inserts a thin stdio proxy (`scripts/pses-serve-shim.ps1`) between Claude
Code and PSES that closes the gap locally, **without** waiting on the upstream fix. The proxy:

- **Patches the forwarded `initialize`:** it disables `dynamicRegistration` so PSES advertises its
  providers **statically** in the initialize result (and sends **no** `client/registerCapability`
  at all); it drops the params-level `workspaceFolders` that trips a PSES v4.6.0 Linux
  initialization NRE; and it ensures a `rename` capability (another PSES init NRE dodge).
- **Answers the residual requests locally:** it answers `workspace/configuration` and
  `window/workDoneProgress/create` itself (navigation is symbol-derived and settings-independent,
  so a local answer costs nothing).
- **Forwards everything else on the LSP transport byte-exact**, in both directions. Added latency
  is about 1-2 ms of framing per navigation round-trip (roughly 1% of PSES's own per-operation
  compute).

**`off` (the default) is a byte-exact, transparent pass-through.** The proxy still runs but
neither patches nor intercepts anything -- every LSP frame is relayed unchanged -- so the protocol
behavior is byte-for-byte what it is without the shim (native nav stays gated exactly as it does
today). The warm PostToolUse **diagnostics** hook -- the plugin's primary value -- is wholly
independent of this knob and unaffected in either mode.

**It is a workaround, so it is default-off and removable.** The shim exists only to route around
the upstream Claude Code client bug; when that bug is fixed, native nav will serve without it. To
remove the shim entirely, point the manifest `lspServers` command back at `scripts/pses-stdio.ps1`.
How you will *know* it is removable, and the full removal path, are recorded in
[`docs/upstream/claude-code-lsp-registration.md`](upstream/claude-code-lsp-registration.md).

> **Known issue -- Windows (Claude Code 2.1.196-2.1.200).** On Windows, these Claude Code versions
> refuse to start the plugin's LSP server -- a launcher-level guard rejects the bare `pwsh` command
> pre-spawn (`Command 'pwsh' not found or is in an unsafe location`) -- so the native nav tier does
> **not** start on Windows even with `nativeServe = shim`. This is an upstream Claude Code
> regression (it also breaks the official `pyright-lsp` plugin), filed as
> [`anthropics/claude-code#73961`](https://github.com/anthropics/claude-code/issues/73961). The
> plugin's core **PostToolUse diagnostics are unaffected** -- they run through a different,
> unguarded spawn path and keep working normally. The native-nav status on **macOS and Linux** under
> these Claude Code versions is **untested** with the real client. Full analysis:
> [`docs/upstream/claude-code-lsp-registration.md`](upstream/claude-code-lsp-registration.md)
> (dispatch 000107).

## timeoutMs

**What it does.** The total time, in milliseconds, the PostToolUse client waits for a
diagnostics round-trip before degrading to log-only (it never blocks the edit).

**Type:** string (integer milliseconds). **Default:** `5000`.

## debounceMs

**What it does.** Edits landing within this many milliseconds of each other fold into a single
analysis pass, so a burst of rapid edits is analyzed once.

**Type:** string (integer milliseconds). **Default:** `150`.

## idleTtlMin

**What it does.** The warm daemon self-terminates after this many minutes with no diagnostics
request, so an idle session does not leave a process running indefinitely.

**Type:** string (integer minutes). **Default:** `30`.

## keepLastN

**What it does.** At SessionStart the plugin sweeps each rolling log family down to this many
newest files, bounding on-disk log growth.

**Type:** string (integer count). **Default:** `10`.

## enableStats

**What it does.** When enabled, appends one JSONL timing line per analyzed edit to
`logs/stats.jsonl` for observing analysis latency.

**Type:** string (boolean). **Values:** `false` (default), `true`. Boolean aliases are accepted
case-insensitively: `true` / `1` / `yes` / `on` enable; `false` / `0` / `no` / `off` disable.

It is **observe-only**: it never changes the diagnostics output. The log rotates (about 5 MB).
View a summary with `scripts/show-stats.ps1`.

> **What `totalMs` does NOT include.** The stopwatch starts inside the already-running client
> process, so `totalMs` excludes the per-edit `pwsh` spawn, the dot-source of the shared library,
> and the option reads that precede it. That segment is real time you wait and it is **not small**:
> measured at a **931 ms** median, **45% on top of the recorded figure**
> (`docs/roadmap-ii/SLO-BASELINES.md`, finding 1). Treat `totalMs` as *analysis round-trip inside
> the client*, not as end-to-end per-edit latency -- an SLO written against it understates what a
> user actually experiences by nearly a second.

> **Privacy note.** Each timing line records the **absolute path** of the analyzed file. All
> logs stay under your plugin data directory and are never transmitted, but sanitize paths
> before sharing a log for a bug report.


---

## Offline and air-gapped installation

**These two settings are NOT `userConfig` knobs, and that is deliberate.** They are environment
variables, they do not appear in the `/plugin` config panel, and they are not part of the frozen
1.x knob surface in [CONTRACT.md](../CONTRACT.md) -- the twenty knobs above are still the whole
of it. Everything in this section is administrator plumbing.

**Why the split.** Every `POWERSHELL_LSP_*` variable this project has is infrastructure (the
PSScriptAnalyzer download cache, the SARIF artifact directory, the push guard); every `userConfig`
knob is user-facing diagnostics behavior. An artifact source is the first kind, not the second.
It is also the kind an organization has to deploy *to a fleet* -- via GPO, Intune, or machine-scope
environment -- which a per-user config panel cannot do, and it is read during **bootstrap**, before
any of the diagnostics surface exists.

### The problem these solve

The plugin downloads two pinned dependencies on first use (see
[TRUST.md](../TRUST.md#what-it-downloads-pinned-versions-and-pinned-hashes)). A machine with no
egress therefore has no first-bootstrap path at all. These variables add **places the bytes may
come from**. They do not add anything the plugin *trusts*.

> **The governing rule: a source is a transport optimization, never a trust shortcut.** Whichever
> layer supplies an artifact, it passes the **same SHA-256 pin check** as a fresh download before
> it is used, and a mismatch **fails closed**. The pins in `scripts/ensure-pses.ps1` and
> `scripts/ensure-pssa.ps1` remain the only trust root. A mirror or a bundle is not a trust root
> and cannot become one.

### Resolution order

Each artifact is resolved by trying, in order, and taking the **first layer that yields it**:

| Order | Layer | Set by |
|---|---|---|
| 1 | Internal HTTPS mirror | `POWERSHELL_LSP_ARTIFACT_MIRROR_BASE` |
| 2 | Pre-staged local bundle | `POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR` |
| 3 | The default upstream download | -- (unchanged; for PSScriptAnalyzer this still includes the existing `POWERSHELL_LSP_PSSA_CACHE` cache) |

**With neither variable set, nothing changes.** No network call, no disk read, no behavior
difference: acquisition is byte-for-byte what it was before this feature existed.

Two consequences are worth stating explicitly, because they are the difference between a source
layer and a trust layer:

- **A pin mismatch on any layer fails closed and is never retried against another layer.** If your
  mirror serves a corrupt or stale artifact, bootstrap refuses it and says so -- it does **not**
  quietly fall through to the internet. Falling through would let whoever controls one layer force
  a downgrade onto another, and would turn a tamper signal into a retry.
- **A layer *miss* is not a failure.** A mirror that 404s, or a bundle that does not hold the file,
  simply falls through to the next layer.

### `POWERSHELL_LSP_ARTIFACT_MIRROR_BASE`

**What it does.** An **HTTPS base URL** for an internal mirror holding the pinned artifacts. The
filename is appended to it, so `https://mirror.corp.example/powershell-lsp` is fetched as
`https://mirror.corp.example/powershell-lsp/PowerShellEditorServices-v4.6.0.zip`.

**Type:** absolute `https://` URL. **Default:** empty (no mirror). A trailing slash is optional.

A value that is not `https://` is **refused and reported**, not silently ignored -- a typo should
surface as a named banner rather than an inexplicable fall-through to the internet. Plain HTTP
would not actually break integrity (the pin is the trust root, which is the whole design), but the
layer is specified as an HTTPS mirror and refusing an unexpected scheme is the safe direction.

### `POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR`

**What it does.** An **absolute path** to a directory holding the pinned artifacts already staged
on local disk. This is the true air-gap path: with a valid bundle, a machine bootstraps with no
network access at all.

**Type:** absolute directory path. **Default:** empty (no bundle). A relative path is refused (it
would resolve against whatever directory Claude Code happened to launch in -- the same reasoning as
[`settingsPath`](#settingspath)).

**How to stage one.** Every release publishes `powershell-lsp-airgap-<version>.zip`. Unpack it and
point the variable at the result:

```powershell
# Verify the bundle before you trust it, then stage it.
gh attestation verify powershell-lsp-airgap-1.31.2.zip --repo manderse21/claude-powershell-lsp
Expand-Archive powershell-lsp-airgap-1.31.2.zip -DestinationPath C:\ProgramData\powershell-lsp\artifacts
[Environment]::SetEnvironmentVariable(
    'POWERSHELL_LSP_ARTIFACT_BUNDLE_DIR', 'C:\ProgramData\powershell-lsp\artifacts', 'Machine')
```

The bundle carries the two dependencies and a `MANIFEST.txt` listing both pins. It deliberately
does **not** carry the plugin's own source: that is already its own independently attested release
asset, so the offline install path is **two** verifiable artifacts -- the plugin source (a clone,
or `powershell-lsp-<version>.tar.gz`) and this bundle -- each with its own `gh attestation verify`.
Nesting one inside the other would create two attested paths to the same bytes.

Expect to re-stage when the pins are bumped: the filenames are version-qualified, so a new pin
looks for a file the old bundle does not contain. A **stale artifact under a re-used filename**
fails closed loudly rather than being silently substituted.

### Checking it worked

`/doctor` reports two things about this path:

- **Artifact source** -- which layer actually produced the installed dependencies, read from what
  the bootstrap recorded at install time (not from what the environment says now).
- **Offline readiness** -- whether a configured bundle holds every pinned artifact and each one
  matches its pin. It reports an honest **unknown** when nothing is configured, and also when only
  a *mirror* is configured: proving a mirror would mean downloading the artifacts to hash them, and
  this check will not claim a verification it did not perform.

---

## Diagnostics capture, and what it records

**This is not a `userConfig` knob either, and for the same reason as the two above.** It is an
environment variable, it does not appear in the `/plugin` config panel, and it is not part of the
frozen 1.x knob surface in [CONTRACT.md](../CONTRACT.md). It is administrator plumbing, and it is
the kind an organization deploys *to a fleet* by GPO, Intune or machine-scope environment.

### The problem it solves

Every diagnostic the plugin surfaces is also appended to a local, append-only capture log --
`dogfood/diagnostics.jsonl` under `CLAUDE_PLUGIN_DATA` -- which the rule-curation lane derives
from. By default each row carries only metadata: no source text and no absolute path. The
**absolute path** of the edited file and the **offending source line, verbatim** are recorded
only when `full` capture is explicitly opted into -- see the mode table below. See
[dogfood.md](dogfood.md) for what the channel is and how to review it.

That is recorded and accepted in [`THREAT-MODEL.md`](roadmap-ii/THREAT-MODEL.md) as **T6.1**, on
the stated reasoning that the log never leaves the machine and so its exposure is to *a local user
who already has the source files it quotes*. **That reasoning does not reach a management plane.**
An EDR, backup, eDiscovery or DLP agent reads the log without being the person at the keyboard, and
copies what it reads off the host. This variable exists for those readers.

### `POWERSHELL_LSP_CAPTURE_MODE`

**What it does.** Chooses how much of each diagnostic the capture log records.

| Value | What a row carries |
|---|---|
| `full` | Every field this row has always carried in this mode, unchanged: `ts`, `file` (absolute), `line`, `col`, `ruleId`, `source`, `severity`, `message`, `snippet` (the verbatim offending line), `hash`, `verdict` |
| `metadata` | The same row **without** `snippet` and **without** `message`, and with `file` reduced to a **basename** -- no absolute path, no source text |
| `off` | Nothing. No row, no log file, and no `dogfood` directory is created |

**Type:** one of `full`, `metadata`, `off` (case- and whitespace-insensitive).
**Default:** `metadata` (R25, ruled 2026-09-12) -- with the variable unset, capture writes no
`snippet`, no `message`, and a basename rather than an absolute path. `full` -- source text and
absolute paths, the pre-R25 default -- is now an explicit opt-in.

**An unrecognized value resolves to `metadata`, and the doctor reports it.** A fallback fails
toward the safe mode or it is not a fallback: a typo in a GPO- or Intune-deployed value must not
silently re-enable source-text capture on exactly the fleet whose administrator was trying to
configure it. A typo does not disable capture and does not fail the edit either -- nothing about
this variable may become a gate on whether the diagnostics surface is captured at all, which is
the same rule [`POWERSHELL_LSP_CAPTURE_ROTATE_BYTES`](dogfood.md#capture) follows when given a
non-numeric value. So that a typo is not merely swallowed, `doctor -Json` carries a `captureMode`
field reporting the resolved mode, the raw value it read, and whether that value was recognized --
which is how a fleet tool confirms the control is actually active on a host without reading the
log it is trying not to read.

**What `metadata` costs the analysis it protects: nothing.** The corpus derivation keys on `ruleId`
and `hash`, and `hash` is computed from the offending line in **every** mode -- `metadata` keeps
the read and suppresses only the write, so the same finding hashes identically either way. A log
that switches mode mid-life still reads as one corpus.

---

## Telemetry export, and what leaves the host

`enableStats` writes one JSONL timing line per analyzed edit to `logs/stats.jsonl` under
`CLAUDE_PLUGIN_DATA`. Those lines never leave the machine, and `scripts/show-stats.ps1` is a local
viewer for them. An organization running this plugin on a fleet usually wants the same numbers in
the place it already watches everything else, which is an OpenTelemetry collector.

`scripts/export-otel.ps1` renders that existing log as OTLP metrics. It adds no new measurement:
every number it publishes is one `show-stats.ps1` already prints from the same file, computed the
same way.

### `POWERSHELL_LSP_OTEL_ENDPOINT`

**What it does.** Names the OTLP/HTTP collector `scripts/export-otel.ps1` may POST to.

**Type:** an absolute `http` or `https` URL (for example `http://localhost:4318/v1/metrics`).
**Default:** unset -- no export.

**Nothing is exported during an edit.** The exporter is a separate script you run, or schedule; it
is not on the hook path, so it can never add latency to a diagnostic or a failure mode to an edit.

**Sending is opt-in twice: the variable must be set AND `-Send` must be passed.** Without `-Send`
the script prints the exact payload and exits, which is how you see what would be transmitted
before anything is:

```
pwsh -File scripts/export-otel.ps1 -Show      # what is configured; sends nothing
pwsh -File scripts/export-otel.ps1            # print the payload; sends nothing
pwsh -File scripts/export-otel.ps1 -Send      # print it AND POST it
```

**An unrecognized value turns export OFF, which lands in a different place than
[`POWERSHELL_LSP_CAPTURE_MODE`](#powershell_lsp_capture_mode) above, for a reason.** Both
variables fail toward safety on a typo, but "safe" means something different for each. That
variable resolves a typo to `metadata` -- source text and the absolute path suppressed, but the
occurrence still captures -- because nothing may become a gate on whether the local capture
channel captures at all. Here there is no reduced-information tier: a network POST to a
destination nobody named would be the unsafe outcome, so a value that does not parse as an
absolute `http`/`https` URL leaves export off entirely and `-Show` reports it as unrecognized.

### What the payload contains, and what it cannot contain

| Metric | Type | What it is |
|---|---|---|
| `powershell_lsp.edits` | Sum | Analyzed edits, split by `ext`, `taken` and `cached` |
| `powershell_lsp.edit.duration` | Gauge | p50 / p95 in ms per `stage` (`connect`, `analysis`, `code_action`, `total`) |
| `powershell_lsp.diagnostics.records` | Sum | Diagnostics produced |
| `powershell_lsp.diagnostics.corrections` | Sum | Corrections offered |
| `powershell_lsp.edit.scope_trimmed` | Sum | Diagnostics `scopeToEdit` withheld, over scoped edits only |
| `powershell_lsp.diagnostics.shapes` | Sum | **Distinct** diagnostic shapes seen, split by `ruleId`, `severity` and `source` |

Resource attributes are `service.name` and `service.version` and nothing else -- no hostname, no
`service.instance.id`, no user.

**Each sum starts at the oldest record in the window it summed.** The sums are cumulative and
monotonic, and every export recomputes them from `stats.jsonl` and its one rolled sibling,
`stats.jsonl.1` (the shapes sum from the capture log the exporter reads). Each sum's
`startTimeUnixNano` is the timestamp (`ts`) of the oldest record in that window -- for the shapes
sum, a row without a shape hash counts toward the window though it adds no shape. So successive exports of a growing log carry the same
start and form one series, and when the log rotates and the rolled sibling is replaced, the start
moves forward -- the reset a rotation is. The start comes from the data, so two machines, or one
machine run twice, agree on it without any state file. A record with no usable timestamp is skipped
when the start is chosen; when no record has one, that export's sums start at the time of the
export, as every export's did before (dispatch 000316), and `-Show` says so. `-Show` prints the
start an export would carry.

**The writer identity is added at the collector, not here.** With no host, instance or user in the
resource attributes, two machines' payloads carry the same attributes. A fleet that needs to tell
its writers apart adds the writer identity -- which host or instance sent a payload -- at its
collector, from the connection or a per-host collector agent. The plugin adds none; `-Show` prints
this as its writer-identity line.

**`powershell_lsp.diagnostics.shapes` reads the capture log, and it counts shapes without naming
them.** Its source is `dogfood/diagnostics.jsonl` -- the same opt-in capture log
[`POWERSHELL_LSP_CAPTURE_MODE`](#powershell_lsp_capture_mode) governs -- rather than
`stats.jsonl`. Each capture row carries a `hash` identifying the *shape* of a diagnostic (its rule
plus its offending line), and the metric publishes **how many distinct hashes** a bucket contained.

**The hashes themselves are never exported, and that is a cardinality decision as much as a privacy
one.** One point per distinct hash would emit one time series per distinct diagnostic on the host --
unbounded, and an event log wearing a metric's clothes. It is the same reason `ts` is off the stats
list. A count answers what the metric is for ("is this host's diagnostic surface widening?")
without publishing anything about which diagnostics those are. `snippet` -- the offending source
line, verbatim -- `message`, `file`, `line` and `col` are off the capture allowlist for the plainer
reason: they are source code and locations.

If there is no capture log, **no `powershell_lsp.diagnostics.shapes` metric is emitted at all** --
not a zero. A zero would tell a fleet dashboard this host produced no distinct diagnostics, which
is a different claim from "this reader was given no capture log". Pass `-CapturePath` to read a
specific log instead of the default.

**A stats row carries the absolute path of the edited file; the export does not.** Attributes are
built from an **allowlist** -- `ext`, `taken`, `cached` -- and never by copying the row. That is
deliberate and it is not the same as removing `path`: a rule that stripped one named field would
keep passing the day a second path-bearing field is added to the row, whereas a field that is not
on the allowlist is never exported no matter what it is called. `ts` is off the list too, because a
per-edit timestamp as an attribute would make every point unique and turn a metric into an
edit-by-edit activity trace.

**There is ONE allowlist, and it answers per record kind.** The capture log and the stats log have
disjoint field vocabularies, so the boundary names `ext`/`taken`/`cached` for a stats row and
`ruleId`/`severity`/`source` for a capture row. A single flat union would have permitted a capture
field on a stats row and the reverse -- inert only until one of the two records gained a field
named like the other's, which is the exact "safe until someone adds a field" shape an allowlist
exists to refuse. An unrecognized record kind publishes **no** attributes rather than falling back
to another kind's permissions.

**Credentials in the URL are never printed.** A collector is often addressed as
`https://user:token@host/v1/metrics` or with an api-key in the query string. The URL is POSTed to
verbatim, but every message this script prints -- including its failures -- shows userinfo and
query redacted. A value that failed to parse is not echoed at all, because nothing can promise
what it was.

**Nothing here is a `userConfig` knob.** This variable is on the admin environment surface, so it
is deployable by GPO or Intune to the fleet reader it is for, and it adds nothing to the frozen
1.x contract.

---

## Managed mode: fail-closed policy enforcement

**This is not a `userConfig` knob either, for the same reason as the three above.** It is an
environment variable, it does not appear in the `/plugin` config panel, and it is not part of the
frozen 1.x knob surface in [CONTRACT.md](../CONTRACT.md). It is administrator plumbing, deployed
*to a fleet* by GPO, Intune or machine-scope environment.

### The problem it solves

[`orgPolicy`](#orgpolicy) above is **fail-open by design**: if the policy file cannot be read at
all -- missing, unreadable, unparseable, or (with the [integrity
gate](#orgpolicy) opted in) hash-mismatched -- the plugin drops the exclusion layer and keeps
analyzing, logging exactly one warning. That is deliberate (an unreadable policy must never break
a user's edit; see [`THREAT-MODEL.md`](roadmap-ii/THREAT-MODEL.md) T4.2) and it is unchanged. But
it also means an adversary -- or a broken file share -- who merely makes the policy unreachable has
silently disabled the org's exclusions, with nothing louder than a log line to show for it. A fleet
that wants "failure to validate policy means analysis is noncompliant" instead of "failure to
validate policy means quietly unfiltered" needs a way to say so.

### `POWERSHELL_LSP_POLICY_MODE`

**What it does.** Chooses what happens when `orgPolicy` is configured but cannot be validated.

| Value | Behavior when the configured policy cannot be validated (any degrade -- see below) |
|---|---|
| `open` | The shipped, unchanged behavior: exclusions drop, analysis proceeds unfiltered, one warning is logged (T4.2, fail-open) |
| `closed` | The edit resolves to the existing `unavailable` diagnostics status -- the SAME token an unbootstrapped PSES uses, with a DIFFERENT reason: "the organization policy ... could not be validated." Diagnostics are not shown for that edit; the very next edit re-validates automatically (no session restart is needed, unlike a PSES `unavailable`) |

**Type:** one of `open`, `closed` (case- and whitespace-insensitive).
**Default:** `open` -- with the variable unset, behavior is byte-for-byte what it has always been.
Mike's ruling at acceptance: an installed host that sets nothing must behave identically to before
this variable existed.

**An unrecognized value resolves to `open`, and this is the SAME fallback direction as
[`POWERSHELL_LSP_CAPTURE_MODE`](#powershell_lsp_capture_mode), not the opposite one
[`POWERSHELL_LSP_OTEL_ENDPOINT`](#powershell_lsp_otel_endpoint) uses.** A GPO typo landing on
`closed` by accident would silently stop every edit on the fleet from being checked at all, which
is a far worse failure than the one this variable exists to close -- so a typo, or the variable
being merely absent, both fall back to the already-accepted `open` exposure rather than a
surprise fleet-wide diagnostics outage.

**`closed` reacts only to a policy that WAS configured and could not be validated.** With
`orgPolicy` itself unset, there is nothing to validate, and `closed` is a no-op for an edit -- it does
not retroactively require a policy to exist. When a policy IS configured, the trigger is **broad**,
and has been since this variable shipped (`Test-PolicyEnforcementFailClosed`): ANY validation degrade
fails the edit closed -- a missing file, an unreadable or unparseable one, a relative path, or a failed
[`<policy>.sha256` integrity gate](#orgpolicy). The two
[`REVIEW-II-DOCKET.md`](roadmap-ii/REVIEW-II-DOCKET.md) W3-3 cases (a missing file, a failed integrity
gate) are members of that set, not its boundary. (Earlier wording here named only those two; the code
never narrowed to them.)

**This variable never makes a scan managed** (owner ruling Q03, dispatch 000306). Only an explicit
`lsp-scan.ps1 -PolicyMode closed` asks for certification. B1 (dispatch 000305, never released) first
read this variable as a scan's mode when `-PolicyMode` was absent, so on a host that set it for the
interactive fail-closed above every scan -- `/powershell-lsp:scan` included -- ran managed and, with no
`-OrgPolicyPath`, read NOT CERTIFIED. What the variable still does in a scan is what it does on every
edit, because a scan's per-file hook children inherit it: a configured policy that does not validate
fails that file's analysis closed, and the scan reports the file not analyzed (exit `4`, reason
`policy-fail-closed`). A gate that wants a certified result says so on its own command line.

**No new diagnostics status token.** `closed` reuses the existing `unavailable` token
([CONTRACT.md](../CONTRACT.md) Tier 1.2, frozen) with new wording for this specific cause -- the
banner message prose is not frozen (a PATCH-level refinement), only the token set and the
clean-empty / non-ok-distinct-visible property are.

**Checking it worked.** `doctor -Json`'s [`orgPolicy` field](#orgpolicy) reports `applied: false`
whenever the configured policy is not governing a live edit -- whether because `open` silently
degraded it or `closed` would fail an edit closed over it -- so a fleet health check can confirm
the intended state without waiting for someone to hit an actual edit. `applied` means the policy
PARSES and passes its integrity gate, nothing more. Since dispatch 000305 two more fields say what was
actually enforced: `effectiveSha256` (the policy identity as parsed) and `enforcement`, read from the
running daemon's own record -- `observed` with the identity the daemon applied, whether it
`matchesParsed`, and its `RequiredRules` state (`activated`, `not-required`, `activation-unsupported`,
`merge-write-failed`, `settings-rejected`, ...), or `not-observed` with the reason (`no-daemon`,
`several-daemons`, `pending` -- a daemon that has not analyzed a PowerShell file yet, or whose PSES was
just re-spawned, and so has applied nothing yet; not a mismatch -- or `settings-unresolved`: resolving
the session's settings threw, so the daemon applied nothing and will not until PSES is re-spawned or
the session restarts; dispatch 000306).

---

## The config panel and this reference

Claude Code's `/plugin` "Configure options" panel renders the selected knob's **entire**
description with no height cap. Long descriptions can therefore push the panel past the terminal
viewport, and on some terminals a navigation keypress that changes the panel height triggers a
renderer ghost-row corruption (surveyed in dispatch 000109). To keep the panel height-stable, the
manifest descriptions are capped and the full semantics relocated here.

This mitigates but does not fix the underlying Claude Code behavior: on a terminal shorter than
about 28 rows the knob panel can still overflow regardless of description length (the base rows
alone exceed the viewport), and the renderer bug and the absence of an enum picker remain upstream
defects. This reference is the durable home for the details; the panel summaries point here.
