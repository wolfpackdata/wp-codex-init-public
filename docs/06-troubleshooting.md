# 06 — Troubleshooting

Failure modes actually hit during setup, with the symptom first — that's how you'll arrive.

---

## `codex exec` hangs forever and never returns

**Symptom.** A `codex exec` invocation from a script produces no output and never exits.
Interactive `codex` is fine.

**Cause.** `codex exec` reads stdin and appends it to the prompt as a `<stdin>` block. If stdin
is an **open handle that never closes** — which is normal when a script or CI runner inherits
it — Codex waits for EOF forever. The tell is this line, which is easy to skim past:

```
Reading additional input from stdin...
```

**Fix.** Always close stdin.

```bash
codex exec "..." < /dev/null
```

```powershell
'' | & $codex exec "..."          # piping an empty string gives immediate EOF
```

This is the single most likely cause of "Codex works interactively but hangs in automation."

---

## PowerShell aborts on a native command that "succeeded"

**Symptom.**

```
codex.exe : Error: No MCP server named 'notion' found.
    + CategoryInfo          : NotSpecified: (...) [], RemoteException
    + FullyQualifiedErrorId : NativeCommandError
```

...from a line that was only *probing* for existence, with `$ErrorActionPreference = 'Stop'`.

**Cause.** Windows PowerShell 5.1 wraps a native command's stderr in an `ErrorRecord` when you
redirect it with `2>&1`. With `ErrorActionPreference = 'Stop'` that terminates the script, even
though the exit code was perfectly meaningful.

**Fix.** Don't redirect stderr from native commands. Enumerate with a JSON-emitting command and
test membership:

```powershell
$configured = @()
$listJson = & $codex mcp list --json
if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($listJson)) {
    $configured = ($listJson | ConvertFrom-Json) | ForEach-Object { $_.name }
}
if ($configured -contains 'notion') { ... }
```

---

## Codex is authorized to Notion as the wrong person

**Symptom.** `codex mcp list --json` shows `"auth_status": "o_auth"` — healthy — but Notion
pages come out attributed to Ryan, or `Verify-CodexSetup.ps1` reports an identity mismatch.

**Cause.** `codex mcp add --url` runs OAuth as a side effect against the default browser's
existing session. See [03](03-notion-identity-and-attribution.md) for the full account.

**Fix.**

```powershell
codex mcp logout notion
# sign the default browser in to Notion as main@wolfstrategyllc.com (or sign out of ryan@)
.\scripts\Install-CodexMcp.ps1 -Login
.\scripts\Verify-CodexSetup.ps1
```

Incognito does not help unless incognito is your default browser — Codex opens the default.

---

## An MCP server I added has vanished

**Symptom.** `codex mcp list` no longer shows a server you added hours or days ago. No error
was ever reported. `config.toml` has no stanza for it.

**Cause.** The ChatGPT desktop app rewrites `~/.codex/config.toml` from its own state, and a
server the CLI added is not in that state. Confirm by looking for round-trip artifacts in the
file — reordered keys, `120` rendered as `120.0`, `args = []` dropped — and by comparing
`config.toml`'s mtime against when you added the server.

**Fix.** Re-register it, ideally with the app closed:

```powershell
# quit the ChatGPT app fully (tray icon -> Quit)
.\scripts\Install-CodexMcp.ps1
# reopen the app, then confirm it survived:
codex mcp list
```

`Install-CodexMcp.ps1` warns when the app is running. **Always re-check after the app
restarts** — this failure is invisible except by noticing the absence.

---

## `codex mcp add` hangs, or logs in as the wrong person

**Symptom.** Either it blocks for minutes with no output, or it prints "Successfully logged in"
and you later discover Codex is authorized as the wrong Notion account.

**Cause.** `codex mcp add --url` always attempts OAuth against the **default browser**. With a
session present it auto-approves as whoever that is; with no session it waits for a human.
There is no `--no-login` flag.

**Fix.** Don't call `codex mcp add`. Use `Install-CodexMcp.ps1`, which writes the TOML stanza
directly and cannot authorize anything, then authorize deliberately with `-Login`. See
[02](02-mcp-connections.md) and [03](03-notion-identity-and-attribution.md).

---

## A script fails with "missing closing '}'" on a line that looks fine

**Symptom.** PowerShell reports a parser error — often several — pointing at `foreach`, `if`, or
`else` lines that are obviously balanced.

**Cause.** Almost always an **unterminated string earlier in the file**. One stray quote makes
the parser treat everything after it as string content, so every subsequent brace looks
unmatched. The reported lines are collateral; the real error is the *first* one listed.

This exact defect shipped in `Install-CodexMcp.ps1` — a trailing `."` instead of `.` — and
produced three bogus brace errors.

**Fix.** Run the parse gate, which reports only the first error for this reason:

```powershell
.\scripts\Test-Scripts.ps1 -IncludeSop
```

Sub-second, no Codex, no network, no model turn. Run it before committing any `.ps1`.

---

## `codex doctor`: "search command could not be verified"

**Symptom.**

```
⚠ search   search command could not be verified — Install ripgrep or repair the bundled Codex package.
      search command readiness   program not found
```

**Cause.** Codex shells out to `rg.exe` from PATH. Ripgrep ships bundled inside the
npm package and the app package, neither of which is on PATH. Codex does not error — it silently falls
back to a slower, less accurate search for the **whole session**.

**Fix.** `.\scripts\Install-CodexShims.ps1`, then open a **new** terminal.

**If it persists after that**, check you have a literal `rg.exe` — not just something that
answers to `rg`:

```powershell
Get-Command rg.exe -ErrorAction SilentlyContinue    # must return a path
```

Codex matches on the exact filename. An `rg.cmd` shim resolves fine for you and is invisible to
Codex, which keeps reporting `program not found` and stays on the degraded search. The installer
copies the real binary in for this reason.

---

## `codex` is not recognized as a command **in Git Bash** (but works in PowerShell)

**Cause.** Git Bash does not honour `PATHEXT` — it looks for an exact filename, so a bare
`codex` never matches `codex.cmd`.

**Fix.** Re-run `.\scripts\Install-CodexShims.ps1`; it writes an extensionless POSIX shim
(`codex`) alongside the `.cmd`. Verify with `type -a codex` in bash.

---

## "The term '<path> <path>' is not recognized" — a doubled path

**Symptom.** A script fails naming two full paths joined by a space, as though one were a single
command name.

**Cause.** `Get-Command <name> -CommandType Application` returned **more than one** match and the
caller used `.Source` on the collection. This happens as soon as both `codex.cmd` and the
extensionless `codex` shim are on PATH — PowerShell counts both as Applications.

**Fix.** Index the first match: `@(Get-Command ...)[0].Source`. Get-Command returns matches in
PATHEXT order, so index 0 prefers the real executable over the shell shim. Worth remembering for any new script that resolves a command this way.

---

## `codex` is not recognized as a command

**Cause.** No standalone CLI is installed (`%APPDATA%\npm\codex.cmd`), and the app's bundled CLI
is never added to PATH. See docs/01, "One Codex CLI per box".

**Fix.** `.\scripts\Install-CodexShims.ps1`, then a new terminal. If it still fails, the shell
predates the PATH change — PATH is read at process start.

Inside scripts, resolve rather than rely on PATH:

```powershell
$codex = & .\scripts\Resolve-CodexCli.ps1 -Quiet
```

---

## A review under `-p review` cannot create its run folder, or hangs at a blocked write

**Symptom.** `codex exec -p review` either reports it cannot write `.code-review-runs/<run-id>/`,
or produces nothing and never returns.

**Cause.** The `review` profile used to be `sandbox_mode = "read-only"`, which forbids the two
things a review has to do: write its findings, and reach `api.github.com` to read the PR. Worse,
under an approval policy that *asks*, a blocked write raises an approval request — and a review
runs with stdin closed, so there is nobody to answer it and the run blocks forever. It looks
exactly like the stdin hang at the top of this file, but the cause is different.

**Fix.** The profile is now **quarantined, not read-only** — `sandbox_mode = "workspace-write"`,
`approval_policy = "never"`, `[sandbox_workspace_write] network_access = true` — and the *call
site* pins the working directory to the run folder:

```bash
RUN=".code-review-runs/<version>-$(date +%Y%m%d-%H%M)"
mkdir -p "$RUN"                      # -C cannot create its own cwd; make it first
codex exec -p review -C "$RUN" "..." < /dev/null
```

Under workspace-write the writable root **is** the working directory, so the run folder becomes
the reviewer's whole writable world and the repository above it stays readable and unwritable.

**Why `approval_policy = "never"` is not optional.** A guardrail on a non-interactive run must
**fail, not ask.** An approval prompt with stdin closed does not weaken the boundary — it hangs
the process, which is strictly worse than a refusal because it is indistinguishable from any
other hang. Verified 2026-08-30 against codex 0.150, writing to the repo above the run folder:

```
Add-Content : Access to the path 'C:\wp\wp-github-sop\README.md' is denied.
    + CategoryInfo          : PermissionDenied: (C:\wp\wp-github-sop\README.md:String) [Add-Content], UnauthorizedAccessException
    + FullyQualifiedErrorId : GetContentWriterUnauthorizedAccessError,Microsoft.PowerShell.Commands.AddContentCommand
```

and attempting to commit there:

```
fatal: Unable to create 'C:/wp/wp-github-sop/.git/index.lock': Permission denied
```

Both are immediate hard failures — no prompt, and the session ran to completion. Reads outside
the run folder are unaffected: `git diff --stat v1.0.0..develop` succeeded in the same run, and
the reviewed tree's `git status` was clean afterwards.

**Note `-a` is not an `exec` flag.** `codex exec` has no `-a` / `--ask-for-approval` (it is
interactive-only) and rejects it with `error: unexpected argument '-a' found`. The approval
policy must therefore come from the profile. Don't reach for `-c`: Codex 0.175.0 deprecated it, and
no script here passes it.

---

## `gh` fails inside a review run: "config.yml: Access is denied", then "token is invalid"

**Symptom.** Inside `codex exec -p review -C "$RUN"`, `gh` fails in one of two ways:

```
failed to create root command: failed to read configuration: open C:\Users\ryanp\AppData\Roaming\GitHub CLI\config.yml: Access is denied.
```

and, once that is resolved:

```
X Failed to log in to github.com account wolfpackdata (default)
- The token in default is invalid.
```

> That transcript is from **2026-08-30**, before the org migration: `wolfpackdata` was then the
> human's *personal account* name. It is now the **organization**, the human is `ryan-wolfpack`,
> and the reviewer is `main-wolfpack` ([07](07-reviewer-github-access.md)). The output is quoted
> as it was actually printed.

**Cause — two separate problems, in order.**

1. `gh` **writes** to its own config directory on startup, and that directory is outside the
   run folder, so the quarantine denies it. This is not a network problem: *reads* outside the
   run folder are allowed (that is why `git diff` works), but this is a write.
2. Once `gh` can start, it still cannot authenticate, because on this box the token is held in
   the **Windows credential manager** (`gh auth status` reports `(keyring)`), which the sandbox
   cannot reach. `hosts.yml` contains no token to fall back on — only `git_protocol` and `user`.

**Fix (both causes at once, #17).** The `review` profile gives the reviewer its own config
directory and makes that one directory writable:

```toml
[sandbox_workspace_write]
writable_roots = ['C:\Users\<you>\.codex\gh-reviewer']

[shell_environment_policy.set]
GH_CONFIG_DIR = 'C:\Users\<you>\.codex\gh-reviewer'
```

```powershell
.\scripts\Install-CodexProfiles.ps1       # renders the path, creates the directory
.\scripts\Install-ReviewerToken.ps1       # installs the PAT correctly, then verifies it
.\scripts\Verify-CodexSetup.ps1 -Envelope # proves all four criteria together
```

**`--insecure-storage` is not optional.** Without it gh reports a successful login, shows the
right account, and puts the token in the Windows credential manager anyway — leaving `hosts.yml`
tokenless and the reviewer unauthenticated inside the sandbox. Setting `GH_CONFIG_DIR` alone does
**not** change where gh stores the token. **If `hosts.yml` has no `oauth_token`, nothing is
fixed**, and it will look fixed from your terminal. To move a token already in the keyring
without displaying it: `gh auth token | gh auth login --with-token --insecure-storage`, with
`GH_CONFIG_DIR` set. Why plain text is the right trade here, and what keeps it acceptable:
[docs/07](07-reviewer-github-access.md).

This does **not** widen the quarantine over the reviewed tree — verified, both with the earlier
`--add-dir "$APPDATA/GitHub CLI"` workaround and with `writable_roots`: the write to
`../../README.md` is refused identically, and `-Envelope` re-runs that control on every check.

Full walkthrough, including the PAT's scopes: [docs/07](07-reviewer-github-access.md).

---

## Python, `uv` or `pwsh` "is not recognized" / "Access is denied" inside the sandbox

**Symptom.** A tool that works at your prompt fails inside `codex exec` or `codex sandbox`, in one
of these shapes:

```
uv : The term 'uv' is not recognized as the name of a cmdlet, function, script file, or operable program.
python : The term 'python' is not recognized as the name of a cmdlet, function, script file, or operable program.
Program 'pwsh.exe' failed to run: Access is denied
```

or a venv's `pytest.exe` "cannot start because its configured Python interpreter is missing". In a
review, the manifest then says the tool is "not installed" and the check ran statically.

**Cause.** The tool is installed **per-user**. `[windows] sandbox = "elevated"` runs sandboxed
commands as a separate local account (`CodexSandboxUsers`), which has no access to
`%LOCALAPPDATA%\Programs\Python`, `%LOCALAPPDATA%\Microsoft\WinGet\…` or the Store/MSIX `pwsh` under
`C:\Program Files\WindowsApps`. `git`, installed machine-wide, works — which is the tell.

Two causes survive a machine-scope install:
- **`uv` under `C:\Program Files\WinGet\…` still denied.** winget moved the portable package into
  place with your temp folder's ACL. `icacls` on the `.exe` shows no `BUILTIN\Users` entry.
- **`pwsh` resolves under `WindowsApps` inside the sandbox though the MSI is installed.** The
  Store package is still installed, and the shell that launched `codex` was the Store `pwsh`,
  which put its own folder first on `PATH`.

**Diagnose.** From a scratch folder (the sandbox's working directory becomes its writable root):

```powershell
$codex = & .\scripts\Resolve-CodexCli.ps1 -Quiet
Set-Location (New-Item -ItemType Directory (Join-Path $env:TEMP ([guid]::NewGuid()))).FullName
& $codex sandbox --permission-profile ':workspace' -- powershell.exe -NoProfile -Command 'whoami'
& $codex sandbox --permission-profile ':workspace' -- powershell.exe -NoProfile -Command 'uv --version'
(Get-Command uv).Source   # the host path -- under %LOCALAPPDATA% or WindowsApps is the cause
$uv = Get-Item (Get-Command uv).Source
icacls $(if ($uv.Target) { @($uv.Target)[0] } else { $uv.FullName })   # no BUILTIN\Users line is the cause
```

`whoami` answers `<box>\codexsandboxonline` or `…offline`, not you. `.\scripts\Verify-CodexSetup.ps1
-Envelope` runs the same probe for `python`, `uv` and `pwsh` and names each unreachable tool.

**Fix.** Reinstall the tool **machine-scope**, following all three numbered steps under the table,
and recreate any venv whose `pyvenv.cfg` `home =` is under `%LOCALAPPDATA%`:
[docs/01 — The toolchain the sandbox runs](01-install-and-paths.md#the-toolchain-the-sandbox-runs-machine-scope).
**Not** an ACL grant to `CodexSandboxUsers` under your profile, and not the unelevated sandbox —
docs/01 says why.

---

## Every command in a review fails with "setup refresh had errors"

**Symptom.** `Failed to create unified exec process: helper_unknown_error: setup refresh had errors`,
usually on the first command, and the reviewer reports it is blocked (#86). `codex sandbox … whoami`
passing does **not** rule it out: that command starts no plugins.

**Cause.** The bundled computer-use plugins start `node_repl.exe` when a session opens. The
`elevated` sandbox then tries to rewrite that running file's ACL and gets a sharing violation.
`~/.codex/.sandbox/sandbox.<date>.log` names the file, with `os error 32`.

**Fix.** The `review` profile turns off both plugins and the `node_repl` server. Reinstall it with
`.\scripts\Install-CodexProfiles.ps1`. The `features.computer_use` and `features.browser_use` flags do
not stop the runtime. This was measured on 0.162; it has not been re-run on 0.175 or later.

---

## A profile seems to have no effect

**Symptom.** `codex -p review` behaves as though effort is still medium, or a profile's sandbox
is not the one the file asks for.

**Cause.** Codex **ignores unknown config fields**. A typo — `model_reasoning_efort` — is not an
error; the file loads, the field is dropped, and the base value applies.

**Fix.**

```powershell
.\scripts\Install-CodexProfiles.ps1 -Validate        # cheap key/value check
.\scripts\Install-CodexProfiles.ps1 -Deep            # Codex's own --strict-config, 1 turn/profile
```

Note that `--strict-config` and `-p` are accepted **only by `codex exec`** — not by `mcp list`,
`doctor`, or `debug prompt-input` — which is why the authoritative check costs a model turn.

---

## `--strict-config` is rejected as an unexpected argument

**Symptom.**

```
error: unexpected argument '--strict-config' found
```

**Cause.** It is an `exec`-level flag, not global. Same for `-p/--profile`.

**Fix.** Use `codex exec --strict-config -p <name> ...`.

---

## Codex doesn't seem to know a rule that's in AGENTS.md

**First check the size.** Codex truncates instruction files at `project_doc_max_bytes` (default
32,768) **silently**. If the rule is near the end of an oversized file, it never reached the
model.

```powershell
cd c:\wp\wp-codex-sop
.\scripts\Sync-CodexAgents.ps1 -Check
```

**Then check for drift.** `~/.codex/AGENTS.md` is a published copy. If someone edited the
machine copy directly, the next sync silently overwrites it; if the repo changed and nothing
was synced, the machine is stale. `-Check` reports both.

**Then check it isn't a skill.** Skills load on demand, not every turn. If the rule lives in
`skills/<name>/SKILL.md`, Codex sees it only when the task matches the skill's `description`.
A rule that must *always* hold belongs in `AGENTS.md`.

---

## A skill isn't discovered

```powershell
cd c:\wp\wp-codex-sop
.\scripts\Link-CodexSkills.ps1
```

Then confirm the junctions are real junctions, not directories:

```
cmd /c dir /AL "%USERPROFILE%\.codex\skills"
```

Expect `<JUNCTION>` with the `c:\wp\wp-codex-sop\skills\...` target in brackets. A **real
directory** where a junction belongs means someone copied a skill in; the linker deliberately
refuses to delete it — move it out yourself and re-run.

A skill directory must contain `SKILL.md` with `name` and `description` front-matter. The
linker skips directories without one.
