# 01 — Install and paths

## One Codex CLI per box

**Rule.** A Wolfpack box runs **one** Codex CLI: the **stable standalone CLI** (`npm install -g
@openai/codex@latest`), at or above the **recorded minimum, 0.175.0**. Pre-releases (`-alpha`,
`-beta`, …) are never the reviewer's CLI, whatever their number. The desktop app's bundled
`codex.exe` is the fallback when no standalone CLI is installed, not a second channel.
([#106](https://github.com/wolfpackdata/wp-codex-init-public/issues/106), absorbing
[#78](https://github.com/wolfpackdata/wp-codex-init-public/issues/78).)

**Resolution order** — [`scripts/Resolve-CodexCli.ps1`](../scripts/Resolve-CodexCli.ps1) and both
`codex` shims use the same order, and the first hit wins:

1. **The standalone CLI** — `%APPDATA%\npm\codex.cmd` (npm's default global prefix on Windows).
2. **`$env:CODEX_CLI_PATH`** — the Codex app sets this for its own child processes, naming its
   bundled CLI.
3. **The app's bundled CLI** — `<InstallLocation>\app\resources\codex.exe` of the `OpenAI.Codex`
   MSIX package, found with `Get-AppxPackage`. `C:\Program Files\WindowsApps` cannot be listed by
   a normal user, so the scripts ask for the package and never list the directory.

The legacy `%LOCALAPPDATA%\OpenAI\Codex\bin\<hash>\codex.exe` builds are **no longer consulted**.
The old shim picked the newest directory there by date, and that is how MENTAT's scripted
reviews came to run a stale alpha.

**Why the standalone CLI first.** It is the channel the Admin chooses and updates on purpose. The
app updates on its own schedule and has shipped alpha builds (`0.174.0-alpha.17` in the 2026-12-01
package). Pinning to the app alone was considered and rejected for that reason.

**Why a minimum, and where it lives.** `Verify-CodexSetup.ps1 -MinimumCodexVersion` (default
`0.175.0`) is the one recorded value. On 2026-12-09 the npm registry's `latest` dist-tag for
`@openai/codex` was `0.175.0` (published 2026-12-09), and its `alpha` tag was `0.177.0-alpha.2`.
Raise the default when the boxes move to a newer stable release.

### What Verify checks

Check 1 of `Verify-CodexSetup.ps1` resolves the CLI, then:

- **FAIL** when the resolved CLI is a pre-release, or below the minimum. Each failure names the build,
  its path and the fix.
- **WARN** when more than one Codex CLI resolves on PATH, naming every `codex` there with its version.
  Two cases count. One is an entry outside the shim directory and the resolved CLI's own directory: a
  second install. The other is an entry that reports a different build from the resolved CLI. That is
  usually a shim written by an older `Install-CodexShims.ps1`, still resolving a legacy build. The shim
  and the npm CLI it forwards to are **one** CLI, so a healthy box has both on PATH and passes.

### Measured on MENTAT, 2026-12-09 (before the move to stable)

| Candidate | Path | `--version` |
|---|---|---|
| Wolfpack shim (old generator) | `%LOCALAPPDATA%\Wolfpack\bin\codex.cmd` → newest `%LOCALAPPDATA%\OpenAI\Codex\bin\5449c1f0f26f1f98\codex.exe` | `0.167.0-alpha.3.2` |
| npm global | `%APPDATA%\npm\codex.cmd` | `0.154.0` |
| App package `OpenAI.Codex` 26.1201.5006.0 | `C:\Program Files\WindowsApps\OpenAI.Codex_26.1201.5006.0_x64__2p2nqsd0c76g0\app\resources\codex.exe` | `0.174.0-alpha.17` |

`where.exe codex` listed the shim directory first, then npm. The old Verify printed `[ OK ] Codex CLI
resolves` for the alpha. The new one resolves npm's `0.154.0`, **fails** it as below the minimum,
and warns that the installed shim still runs a different build.

### Moving a box to the stable CLI (Admin)

Run these at the box itself, in **Windows PowerShell 5.1 or pwsh**, with Codex sessions closed. They
are the Admin's to run on each box: Claude never runs them on a remote machine.

```powershell
# 1. Install (or upgrade to) the stable standalone CLI.
npm install -g @openai/codex@latest
& "$env:APPDATA\npm\codex.cmd" --version          # expect codex-cli 0.175.0 or later, no -alpha

# 2. Remove the legacy hash-versioned builds. Nothing resolves them any more; the stale alpha lives here.
#    Look first; then remove. If an app update recreates the folder, that is harmless: nothing resolves it.
Get-ChildItem "$env:LOCALAPPDATA\OpenAI\Codex\bin" -Filter codex.exe -Recurse -ErrorAction SilentlyContinue |
    ForEach-Object { '{0}  {1}' -f $_.FullName, (& $_.FullName --version) }
if (Test-Path "$env:LOCALAPPDATA\OpenAI\Codex\bin") { Remove-Item "$env:LOCALAPPDATA\OpenAI\Codex\bin" -Recurse -Force }

# 3. Remove any other global Codex install that `where.exe codex` lists (bun, a stray copy), e.g.:
#    bun remove -g @openai/codex
where.exe codex                                    # expect only ...\Wolfpack\bin and ...\npm entries

# 4. Rewrite the shims (new resolution order), copy rg.exe from the npm package, put the shim dir first on PATH.
.\scripts\Install-CodexShims.ps1

# 5. In a NEW terminal:
codex --version                                    # same build as step 1
.\scripts\Verify-CodexSetup.ps1                    # [ OK ] stable release; [ OK ] One Codex CLI on PATH
```

The desktop app's bundled CLI stays where it is: it belongs to the app, and is reached only as
fallback 2 or 3. **Don't** uninstall the app to remove it.

## Stable shims on PATH

Resolution solves it for scripts in this repo, not for `codex` typed at a prompt or invoked by
something you don't control. [`scripts/Install-CodexShims.ps1`](../scripts/Install-CodexShims.ps1)
creates a **stable** directory and populates it:

```
%LOCALAPPDATA%\Wolfpack\bin\codex.cmd   shim -> the one CLI, in the order above
%LOCALAPPDATA%\Wolfpack\bin\codex       POSIX shim, same order, for Git Bash
%LOCALAPPDATA%\Wolfpack\bin\rg.exe      a COPY of the bundled ripgrep (not a shim)
```

**Precedence rule (#78): the shim directory comes first on the user PATH.** The installer puts it at
the front, and moves it there if it is already further back. It used to *append*, so anything
installed earlier, such as `%APPDATA%\npm`, shadowed it by construction. HKCU only, no elevation, and
a re-run is a no-op. Because the shims resolve at call time, an update to the npm CLI or to the app
does not break them.

**No script hardcodes a CLI path.** Every script resolves it:

```powershell
$codex = & .\scripts\Resolve-CodexCli.ps1 -Quiet
& $codex mcp list
```

### History: the hash-versioned path (before #106)

The desktop app used to install its CLI under `%LOCALAPPDATA%\OpenAI\Codex\bin\<build-hash>\`,
never on PATH, with a hash that changed on every update. On 2026-08-28 (AKASHA, `0.150.0-alpha.8` →
`0.150.0-alpha.12.2`) an update replaced both build directories. A hardcoded path broke one day after
it was current, while the shims and `Resolve-CodexCli.ps1` survived untouched. That is the
resolve-never-hardcode rule. The current app ships as an MSIX package instead, and the old
directories can linger with stale builds, which is why they are no longer resolved.

**Two shims for `codex`, and a copy for `rg`** — both non-obvious, both learned the hard way:

- **Git Bash does not honour `PATHEXT`.** It looks for an exact filename, so a bare `codex`
  misses `codex.cmd` and reports "command not found" even with the directory on PATH. Since
  hooks and CI steps are frequently shell scripts, an extensionless POSIX shim sits alongside
  the `.cmd`, resolving in the same order (npm writes its own extensionless `codex` too).
- **Codex needs a literal `rg.exe`, so ripgrep is copied rather than shimmed.** Codex resolves
  its search tool by exact filename. With `rg.cmd` on PATH and `rg` resolving perfectly,
  `codex doctor` still reported `program not found`. The installer copies `rg.exe` from the npm
  package (`node_modules\@openai\codex-win32-<arch>\vendor\…\codex-path\rg.exe`), else from the
  app package (`app\resources\rg.exe`), and refreshes the copy when it differs. **Re-run
  `Install-CodexShims.ps1` after a CLI upgrade** to refresh it.

> **Gotcha the extensionless shim introduces.** With both `codex.cmd` and `codex` in one
> directory, PowerShell counts *both* as Applications, so `Get-Command codex` returns **two**
> objects. Calling `.Source` on that array yields the two paths joined by a space, which fails
> at the call site with a confusing "term is not recognized" naming a doubled path. Take `[0]`,
> as every script here does.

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

Codex shells out to `rg.exe` **from PATH** for file search. Ripgrep ships alongside the CLI,
inside the npm package and the app package, and neither location is on PATH. So it is present
and still unreachable. The failure is quiet: Codex does not error, it falls back to a slower and less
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

Checks that the CLI resolves to one stable build at or above the minimum, and warns if PATH holds
another (see [One Codex CLI per box](#one-codex-cli-per-box)). Then it checks that `rg` is reachable, MCP servers are configured and authenticated, the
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
