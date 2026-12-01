# 01 — Install and paths

## What's installed on AKASHA

| Component | Where | Notes |
|---|---|---|
| Codex CLI | `%LOCALAPPDATA%\OpenAI\Codex\bin\<build-hash>\codex.exe` | `0.150.0-alpha.8` as of 2026-08-28 |
| VS Code extension | `openai.chatgpt-26.825.32147-win32-x64` | the in-editor surface |
| Codex home | `%USERPROFILE%\.codex` (`C:\Users\ryanp\.codex`) | config, skills, credentials |
| Auth mode | `auth_mode: "chatgpt"` | ChatGPT account, **no** `OPENAI_API_KEY` |
| ripgrep | `%LOCALAPPDATA%\OpenAI\Codex\bin\<build-hash>\rg.exe` | bundled, but not on PATH |

## The hash-versioned path problem

The Codex desktop app installs its CLI under a directory named for the build hash:

```
C:\Users\ryanp\AppData\Local\OpenAI\Codex\bin\d0097be4feba73d0\codex.exe
```

Two consequences, both of which bite automation rather than interactive use:

1. **That directory is not on PATH.** `codex` is not a command in a fresh shell. Anything that
   shells out to `codex` — a hook, a `/loop`, a CI step, a script — cannot find it.
2. **The hash changes on every update.** So the obvious workaround, pasting the full path into
   a script, works until the next update and then fails. Worse, it fails *later*, in a context
   you have stopped thinking about.

### Fix: resolve, never hardcode

[`scripts/Resolve-CodexCli.ps1`](../scripts/Resolve-CodexCli.ps1) finds the CLI in three steps:
`codex` already on PATH → newest `codex.exe` under the install root (by `LastWriteTime`) →
`$env:CODEX_CLI_PATH`, which the Codex app sets for its own child processes.

```powershell
$codex = & .\scripts\Resolve-CodexCli.ps1 -Quiet
& $codex mcp list
```

Every script in this repo starts this way. **No script hardcodes the path.**

### Fix: stable shims on PATH

Resolution solves it for scripts in this repo, not for `codex` typed at a prompt or invoked by
something you don't control. [`scripts/Install-CodexShims.ps1`](../scripts/Install-CodexShims.ps1)
creates a **stable** directory that never changes and populates it:

```
%LOCALAPPDATA%\Wolfpack\bin\codex.cmd   shim -> newest ...\bin\<hash>\codex.exe
%LOCALAPPDATA%\Wolfpack\bin\codex       POSIX shim, same resolution, for Git Bash
%LOCALAPPDATA%\Wolfpack\bin\rg.exe      a COPY of the bundled ripgrep (not a shim)
```

Only that one stable directory goes on the **user** PATH (HKCU — no elevation). Because the
shims resolve at call time, a Codex update does not break them.

### Confirmed against a real update

On 2026-08-28, restarting the ChatGPT app pulled Codex `0.150.0-alpha.8` → `0.150.0-alpha.12.2`
and **replaced both build directories** — `d0097be4…` and `b91d382e…` became `fac60c5e…` and
`532be593…`. The old paths no longer exist.

| | Outcome |
|---|---|
| A hardcoded `…\bin\d0097be4feba73d0\codex.exe` | **broken** — the path is gone, one day after it was current |
| `codex.cmd` / `codex` shims | **survived untouched**, PowerShell and Git Bash, no installer re-run |
| `Resolve-CodexCli.ps1` | resolved correctly with no change |
| The copied `rg.exe` | **went stale** — hashes differed against the new build |

**So: after a Codex update, re-run `Install-CodexShims.ps1`.** The `codex` shims genuinely do
not need it — they re-resolve at call time — but the ripgrep *copy* does, and a stale one leaves
`codex doctor` reporting a version mismatch against the bundled build. The installer is
idempotent, so re-running it is free.

This is also the sharpest available argument for the resolve-never-hardcode rule: the hardcoded
path did not survive a single day.

**Two shims for `codex`, and a copy for `rg`** — both non-obvious, both learned the hard way:

- **Git Bash does not honour `PATHEXT`.** It looks for an exact filename, so a bare `codex`
  misses `codex.cmd` and reports "command not found" even with the directory on PATH. Since
  hooks and CI steps are frequently shell scripts, an extensionless POSIX shim sits alongside
  the `.cmd` doing the same newest-build resolution.
- **Codex needs a literal `rg.exe`, so ripgrep is copied rather than shimmed.** Codex resolves
  its search tool by exact filename. With `rg.cmd` on PATH and `rg` resolving perfectly,
  `codex doctor` still reported `program not found` and Codex stayed on its degraded fallback
  search for the entire session. Copying the bundled binary in fixes it:
  `✓ search  ripgrep 15.2.0 (system, rg.exe)`. The installer refreshes the copy when the
  bundled build is newer — a slightly stale ripgrep is harmless, unlike a stale CLI.

> **Gotcha the extensionless shim introduces.** With both `codex.cmd` and `codex` in one
> directory, PowerShell counts *both* as Applications, so `Get-Command codex` returns **two**
> objects. Calling `.Source` on that array yields the two paths joined by a space, which fails
> at the call site with a confusing "term is not recognized" naming a doubled path.
> `Resolve-CodexCli.ps1` takes `[0]` — correct rather than arbitrary, since Get-Command returns
> matches in PATHEXT order, preferring the real `.cmd` over the shell shim.

```powershell
.\scripts\Install-CodexShims.ps1 -WhatIf   # inspect
.\scripts\Install-CodexShims.ps1           # apply
# then open a NEW terminal
codex --version
rg --version
```

> Already-open terminals keep the old PATH. If `codex` still isn't found, that's almost
> certainly why.

## The ripgrep problem (same cause, different symptom)

`codex doctor` reports:

```
⚠ search   search command could not be verified — Install ripgrep or repair the bundled Codex package.
      search command      rg.exe
      search provider     system
      search command readiness   program not found
```

Codex shells out to `rg.exe` **from PATH** for file search. Ripgrep ships inside the same
hash-versioned bin directory — so it is present, and unreachable, for exactly the same reason
`codex` is. The failure is quiet: Codex does not error, it falls back to a slower and less
accurate search for the **whole session**, and you get worse answers without being told why.

The shim installer fixes this by copying the bundled `rg.exe` into the stable directory. Note
that a `.cmd` shim is **not** sufficient here — Codex matches on the literal filename `rg.exe`,
so `rg` resolving on PATH is not the same thing as Codex finding it. Verify with `codex doctor`,
which should read:

```
✓ search       ripgrep 15.2.0 (rev e89fff89ac) (system, `rg.exe`)
```

## The toolchain the sandbox runs: machine scope

**Rule.** Python, `uv` and PowerShell 7 are installed **machine-scope** on every Wolfpack box —
the same scope that has always made `git` work inside the sandbox.

| Tool | Install | Not |
|---|---|---|
| Python 3.12 | python.org installer, **Install for all users** — or `winget install --id Python.Python.3.12 --scope machine --override "/passive InstallAllUsers=1 PrependPath=1"` | the default per-user install, `%LOCALAPPDATA%\Programs\Python\…` |
| `uv` | `winget install --scope machine astral-sh.uv`, **then reset its ACL** (below) | a user-scope WinGet package, `%LOCALAPPDATA%\Microsoft\WinGet\{Links,Packages}` |
| PowerShell 7 | the **MSI** — `winget install --id Microsoft.PowerShell --source winget --scope machine --installer-type wix` | the Store / MSIX package under `C:\Program Files\WindowsApps\…` |

Each needs UAC, so it is an Admin step. Run them from **Windows PowerShell 5.1 as Administrator**,
not from `pwsh` (step 3 removes it), with editors and terminals closed. Measured on MENTAT on
2026-09-30 ([#80](https://github.com/wolfpackdata/wp-codex-init-public/issues/80)); each step below is
one the table alone got wrong:

1. **Python: uninstall the per-user copy first.** The installer will not switch an installed
   version from per-user to all-users, so `winget uninstall --id Python.Python.3.12` comes first.
   That uninstall also removes every package pip installed into that interpreter, so save them
   to a file first and reinstall from it, in the same elevated shell:

   ```powershell
   # before the uninstall -- the per-user interpreter, by path
   & "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe" -m pip freeze |
       Set-Content "$HOME\python312-packages.txt"
   # after the machine-scope install
   & "C:\Program Files\Python312\python.exe" -m pip install -r "$HOME\python312-packages.txt"
   ```

   `pip freeze` without `--all` leaves `pip` itself out, so the new interpreter keeps its own. An
   `-e` or `@ file:` line points at a checkout; reinstall those by hand. Without elevation pip
   quietly falls back to your user site.
2. **`uv`: reset the ACL winget leaves behind.** For a portable package, winget extracts into your
   temp folder and *moves* the result to `C:\Program Files\WinGet\Packages\…`. A move keeps the
   temp folder's ACL (you, `Administrators`, `SYSTEM`, and no `Users`). So the sandbox gets
   `Access is denied` on `uv.exe`, and `No application is associated with the specified file` on
   the `WinGet\Links` symlink. Re-inherit the folder's `BUILTIN\Users:(RX)`:

   ```powershell
   Get-ChildItem "C:\Program Files\WinGet\Packages\astral-sh.uv_*\*.exe" | ForEach-Object { icacls $_.FullName /reset }
   ```

   Repeat it after every `winget upgrade astral-sh.uv`; an upgrade repeats the move. Any other
   *portable* package installed machine-scope needs the same reset.
3. **PowerShell 7: remove the Store package, don't just outrank it.** `pwsh` puts its own install
   folder first on `PATH` for every process it starts. A `codex` launched from the Store `pwsh`
   therefore hands the sandbox a `PATH` that begins under `WindowsApps`, and `pwsh` resolves to
   the copy the sandbox cannot run, even with the MSI installed.
   `Get-AppxPackage Microsoft.PowerShell | Remove-AppxPackage` comes before the MSI install.

Then **reopen every shell and editor**. A running process keeps the `PATH` it started with, and
the sandbox inherits it. The user-scope `uv` can go too
(`winget uninstall --id astral-sh.uv --scope user`); machine `PATH` wins anyway, but two copies
is one more thing to reason about.

**Why.** `~/.codex/config.toml` sets `[windows] sandbox = "elevated"`, which runs every sandboxed
command as a **separate local account** — `whoami` inside `codex sandbox` answers
`<box>\codexsandboxonline` (or `…offline`), group `CodexSandboxUsers`. That account can read what
is installed for the machine and nothing installed for *you*: `icacls` on `Python312` and
`WinGet\Links` / `Packages` shows `SYSTEM`, `Administrators` and the owner, and no ACE for the
sandbox. So a tool that runs perfectly at your prompt does not exist for the reviewer, and the
failure is quiet where it matters: the review falls back to static, and its manifest blames "not
installed". Measured on MENTAT on 2026-09-28 —
[wp-codex-sop#50](https://github.com/wolfpackdata/wp-codex-sop-public/issues/50).

**Rejected: grant `CodexSandboxUsers` read/execute on the per-user directories.** It works, and it
is the wrong trade. It opens a path into the user profile to the one account whose job is not to
have one, it is a grant per tool that every new per-user install silently needs again, and it
widens what a review can read for convenience. Machine scope gives the sandbox nothing it did not
already have. (Switching to the unelevated sandbox is rejected for the same reason, harder: it
trades away the envelope — [docs/05](05-multi-model-practices.md), [docs/07](07-reviewer-github-access.md).)

**Then recreate the venvs.** A venv does not carry its interpreter: `pyvenv.cfg`'s `home =` names
the one that built it. A venv whose `home =` is under `%LOCALAPPDATA%` goes on failing inside the
sandbox after the machine-scope install — its `pytest.exe` "cannot start because its configured
Python interpreter is missing". Find them, delete each, and rebuild it (`uv venv` / `uv sync`):

```powershell
Get-ChildItem C:\wp -Filter pyvenv.cfg -Recurse -Depth 3 -ErrorAction SilentlyContinue |
    Where-Object { (Get-Content $_.FullName) -match ('^home\s*=\s*' + [regex]::Escape($env:LOCALAPPDATA)) } |
    ForEach-Object { $_.DirectoryName }
```

What this does **not** change: `uv`'s default cache, `%LOCALAPPDATA%\uv`, stays read-only to the
sandbox (measured 2026-09-28; `%TEMP%` *is* writable), and under `-C` quarantine it cannot write the
repo either. Suites run in the review's `repo-copy/` with
their caches pointed inside the run folder — that procedure lives in
[`wp-codex-sop`](https://github.com/wolfpackdata/wp-codex-sop-public) (`skills/wp-independent-review/`).

`Verify-CodexSetup.ps1 -Envelope` checks all three tools through the sandbox (below), so a new box
cannot ship a static-only reviewer without the report saying so.

## Other things `codex doctor` flags

- **Microsoft Defender exclusions not verified.** Defender can interfere with Codex and its
  helpers (`codex.exe`, `codex-windows-sandbox-setup.exe`, `codex-command-runner.exe`,
  `codex-code-mode-host.exe`). Not addressed here; worth doing if you see unexplained slowness.
- **Not on a Dev Drive.** `c:\wp` is a normal volume. Repo and filesystem performance would
  improve on a trusted Windows Dev Drive. Cosmetic for now.

## Verifying

```powershell
.\scripts\Verify-CodexSetup.ps1
```

Checks the CLI resolves, `rg` is reachable, MCP servers are configured and authenticated, the
Notion identity is Main, the profiles are valid, and both `AGENTS.md` files are present and
under the truncation limit.

It then checks the **GitHub** binding to the same standard — proving each fact rather than
assuming it:

- the shared skill junctions resolve into `wp-github-sop`, and the SOP clones those skills and
  docs cite **by path** (`wp-github-sop`, `wp-notion-team`, `wp-codex-sop`) are present, on
  `develop`, and not behind `origin/develop`. Found by looking at what this machine already
  points at, never by assuming `c:\wp`. It **fetches and never pulls**;
- the human's `gh` is authenticated, and the AI Reviewer's config dir authenticates as
  `main-wolfpack` — **not** as the human. Equal logins is a failure, not a note: a review
  posted under a person's own account cannot be shown to be independent, and that account can
  merge what it approved;
- the reviewer's permission on this repo is **`triage`** — the ceiling
  [topic 09](https://github.com/wolfpackdata/wp-github-sop-public/blob/develop/docs/sop/09-roles-and-permissions.md)
  fixes, "the least that can submit reviews". `admin` and `maintain` fail; `write` warns rather
  than fails, because the Codex-GitHub-SOP ruling is phrased more loosely and the script does not
  get to silently pick a winner. Its PAT has time left, its token is file-based, and it actually
  reaches the org — a fine-grained PAT scoped to the wrong resource owner authenticates perfectly
  and returns **404** on every org repo;
- `.code-review-runs/` is git-ignored here, so a review's run folder never becomes a commit.

Every identity question is asked with `gh api user`, never `gh auth status`: status reports what
the config *files* say, and prints a healthy answer for a token the API has already stopped
accepting.

Two checks cost a model turn and are therefore **opt-in**:

```powershell
.\scripts\Verify-CodexSetup.ps1 -Recite      # ask Codex what it believes the GitHub rules are
.\scripts\Verify-CodexSetup.ps1 -Envelope    # run the review envelope end to end
```

`-Recite` is the GitHub half of the Notion identity check, and it exists for the same reason:
what Codex actually loaded is not readable from outside. A contract that is present, published,
and **silently truncated** at `project_doc_max_bytes` looks identical on disk to one that is
working — the difference only shows up as an agent confidently doing the wrong thing. So the
script asks Codex, cold, for four answers: the login it expects under the `review` profile, the
label that requests a review, what blocks a merge, and where findings land.

`-Envelope` also runs the **toolchain probe**, which costs no model turn: `python`, `uv` and
`pwsh` are each resolved on the host and then run through `codex sandbox`. Absent from the host is
a WARN. Present on the host but unrunnable in the sandbox is a **FAIL** naming the tool, its host
path and the fix above. On a box still carrying per-user installs, all three fail:

```
  [FAIL] toolchain in the sandbox: uv
         uv is installed at C:\Users\ryanp\AppData\Local\Microsoft\WinGet\Links\uv.exe, but the elevated sandbox cannot run it: the sandbox account cannot see it ("The term 'uv' is not recognized").
```
