# Platform support

Which hosts run the hooks, which host can serve as the PSES child, and what CI actually proves.
Summarized in [README, Platform support](../README.md#platform-support); this page is the full
text. For the support window and version policy see [SUPPORT-POLICY.md](SUPPORT-POLICY.md).

As of 1.1.1 the **hooks require `pwsh` (PowerShell 7)**. Windows PowerShell 5.1 is supported as
the **PSES child host** (set `ps_host` to `powershell`), not as the hook interpreter.

**The supported PowerShell 7 floor is 7.4.6**: the pinned PSScriptAnalyzer 1.25.0 refuses to load on
PowerShell 7 below 7.4.6, so its installer, run there, fails in every session, and the preflight doctor's
first check reads `FAIL` for such a `pwsh`, naming the floor ([the preflight doctor](preflight-doctor.md)).
On PowerShell 7.0 to 7.3, while the plugin downloads its two components, a body read keeps no bound (on the
supported versions it fails after 60 s without a byte), and on 7.0 the gallery fallback runs unwatched (its
.NET has no byte counter); the installer logs both. The 140 s that one run's downloads may take end both all
the same, except a body read on 7.0: there a download that stops half way is waited for, with the install
lock held. No such host was measured.

CI runs the Pester suite on a four-leg matrix: **Windows `pwsh` 7**, **Windows PowerShell 5.1**,
**Ubuntu `pwsh`**, and (as of 1.3.0) **macOS `pwsh`**. The full warm-daemon **integration suite**
runs and is **green on all four legs**, so the Linux and macOS daemon paths are CI-verified, not
merely authored. The 5.1 leg's distinct value is exercising the **shared-library surface under
5.1** -- file-URI casing, BOM-tolerant stdin, the `ArgumentList`-vs-quoted-`.Arguments` split, and
the config-env fallback. The scripts are cross-platform: paths go through `Join-Path`, the single
Windows-only call is guarded behind `Test-OnWindows` with Linux `/proc` and macOS `ps` fallbacks,
and the transport is `System.IO.Pipes`.
