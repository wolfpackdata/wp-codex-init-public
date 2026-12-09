# wp-codex-init

Setup and R&D for running **OpenAI Codex alongside Claude Code** on a Wolfpack dev box —
install, MCP wiring, Notion identity, role profiles, and SOP integration, with the reasoning
behind each choice.

Documentation and idempotent PowerShell only. No application code.

**Sibling repo:** [`wolfpackdata/wp-codex-sop-public`](https://github.com/wolfpackdata/wp-codex-sop-public)
holds Codex's global `AGENTS.md`, its skill library, and its hooks. This repo *stands the
system up*; that repo *is* the system.

---

## Quick start on a fresh machine

```powershell
# Clone all four FIRST. The last two are not optional extras: Link-CodexSkills.ps1
# junctions out of wp-github-sop, and the skills cite both SOP repos by path.
git clone https://github.com/wolfpackdata/wp-codex-init-public.git  c:\wp\wp-codex-init
git clone https://github.com/wolfpackdata/wp-codex-sop-public.git   c:\wp\wp-codex-sop
git clone https://github.com/wolfpackdata/wp-github-sop-public.git  c:\wp\wp-github-sop
git clone https://github.com/wolfpackdata/wp-notion-team-public.git c:\wp\wp-notion-team
cd c:\wp\wp-codex-init

.\scripts\Install-CodexShims.ps1        # codex + rg on PATH, update-proof
.\scripts\Install-CodexProfiles.ps1     # review / research / write profiles
.\scripts\Install-CodexMcp.ps1          # register the Notion MCP server (leaves it UNauthenticated)

# now sign the DEFAULT browser in to Notion as main@wolfstrategyllc.com
# (incognito does not help - Codex opens the default browser)
.\scripts\Install-CodexMcp.ps1 -Login

cd c:\wp\wp-codex-sop
.\scripts\Sync-CodexAgents.ps1          # publish the global contract
.\scripts\Link-CodexSkills.ps1          # junction the skills (needs wp-github-sop cloned)

cd c:\wp\wp-codex-init
.\scripts\Verify-CodexSetup.ps1         # must pass before Codex touches Notion
```

Open a **new terminal** after the shims step — PATH is read at process start.

> **The SOP clones are prerequisites, not extras.** `Link-CodexSkills.ps1` junctions three
> skills Codex shares with Claude straight out of `wp-github-sop/.claude/skills/`
> (`github-gitflow`, `create-github-issue`, `new-repo-bootstrap`), and the `wp-*` skills cite
> `wp-github-sop/docs/sop/` and `wp-notion-team/docs/notion-sop/` **by path**. Without the
> clone, the linker warns and skips the shared skills — and Codex quietly works without its
> GitHub skills. That is why the clones come first in the block above, before the linker runs.
>
> **A stale clone fails the same way, more quietly.** The junctions still resolve, the skills
> still load, and what they say is last month's SOP — the *"a copy rots"* failure the whole
> junction discipline exists to prevent, arriving through the back door.
> `Verify-CodexSetup.ps1` checks both: that the three junctions exist, and that each SOP clone
> is present, on `develop`, and not behind `origin/develop`. It **fetches and never pulls** —
> it reports; you decide when to move a working tree that may have your own work on it.
>
> **The one step you cannot skip.** `Install-CodexMcp.ps1` deliberately leaves the Notion server
> *configured but unauthenticated*. `codex mcp add` is never used, because it always attempts
> OAuth: against an existing browser session it auto-approves as whoever that is — on 2026-08-28
> that silently bound Codex as **Ryan**, printing "Successfully logged in" — and with no session
> it simply blocks. `Verify-CodexSetup.ps1` proves the bound identity by making Codex call
> `fetch self`. Run it. See [docs/03](docs/03-notion-identity-and-attribution.md).
>
> **Then check again after the ChatGPT app restarts.** It re-serializes `config.toml` from its
> own state and a CLI-registered server can vanish silently. See [docs/02](docs/02-mcp-connections.md).

---

## Scripts

| Script | Does |
|---|---|
| [`Resolve-CodexCli.ps1`](scripts/Resolve-CodexCli.ps1) | Resolves the box's one Codex CLI: the stable npm CLI, else the app's bundled build. Never hardcode it. |
| [`Install-CodexShims.ps1`](scripts/Install-CodexShims.ps1) | Stable `codex` / `rg` shims first on the user PATH, resolving that same one CLI. |
| [`Install-CodexMcp.ps1`](scripts/Install-CodexMcp.ps1) | Registers the Notion MCP server by writing the TOML stanza directly — never `codex mcp add`, which always attempts OAuth. `-Login` authorizes deliberately. |
| [`Test-Scripts.ps1`](scripts/Test-Scripts.ps1) | Parse-checks every `.ps1`, and fails any function name that shadows a built-in alias or cmdlet. Sub-second. Run it before any commit touching a script. |
| [`Install-CodexProfiles.ps1`](scripts/Install-CodexProfiles.ps1) | Renders and validates the `review` / `research` / `write` profiles, substituting the reviewer's `GH_CONFIG_DIR`. |
| [`Install-ReviewerToken.ps1`](scripts/Install-ReviewerToken.ps1) | Installs the AI Reviewer's PAT into its own config dir — and verifies it landed in a file, authenticates, and left your own credential untouched. Never takes the token as an argument. |
| [`Verify-CodexSetup.ps1`](scripts/Verify-CodexSetup.ps1) | Proves the whole setup — Notion identity, SOP-mirror freshness, and the reviewer's GitHub access (its own account, not the human's; the triage ceiling; a token that reaches the org). `-Envelope` adds the end-to-end sandbox proof; `-Recite` asks Codex what it believes the GitHub rules are. Both cost one model turn and are off by default. Exits non-zero on failure. |

All are idempotent and support `-WhatIf`.

## Profiles

| Profile | Effort | Sandbox | Writable |
|---|---|---|---|
| `review` | high | `workspace-write`, `approval_policy = never`, network on | **only its run folder** — plus the reviewer's own `GH_CONFIG_DIR`; the reviewed repo is readable and unwritable |
| `research` | medium | `read-only` | nothing |
| `write` | medium | `workspace-write` | the repo it was launched in |

```powershell
# review — create the run folder first; -C makes it the reviewer's whole writable world
$RUN = ".code-review-runs/v1.1.0-$(Get-Date -Format 'yyyyMMdd-HHmm')"
mkdir $RUN
codex exec -p review -C $RUN "review PR #12 against its acceptance criteria ..."

codex -p research  "compare X and Y"                   # medium effort, read-only
codex -p write     "draft the README"                  # medium effort, workspace-write
```

`review` is **quarantined, not read-only** — a review has to write its findings and reach
GitHub, so forbidding writes outright would forbid the job. Because `workspace-write`'s writable
root *is* the working directory, `-C "<run folder>"` makes that folder the reviewer's entire
writable world and leaves the code it is judging readable and unwritable. Reviewer independence
stays **structural** rather than a rule Codex is asked to follow. `approval_policy = "never"` is
the load-bearing half: a review runs with stdin closed, so a blocked write must **fail, not ask**
— a prompt nobody can answer is a hung run, not a guardrail. See
[docs/05 §2a](docs/05-multi-model-practices.md) and [docs/06](docs/06-troubleshooting.md).

`write` is deliberately *not* the default, so the safe posture is the one you get by forgetting
the flag.

## Hooks

[`hooks/`](hooks/) holds **model-neutral guardrail scripts plus thin per-model adapters** — one
rule, enforced identically on Claude Code and Codex, because the two expose essentially the same
event vocabulary. A branch guard (no commit or push to `main` / `develop`), a Notion identity
gate (no write until the session is recorded as Main; on Claude Code a `PostToolUse` hook records
that from the session's own `fetch self`, so no agent-run command is involved, #96; Codex keeps the
manual `record-notion-identity.sh`), and a GitHub identity gate (ruling C-15.4:
no state-changing `gh` call or `git push` unless `gh api user --jq .login` is the human and
`GH_TOKEN` / `GITHUB_TOKEN` / `GH_CONFIG_DIR` are each unset).

```bash
bash hooks/tests/run-dry-tests.sh    # every script against fixture stdin; installs nothing
```

**Nothing installs itself.** The scripts are inert until a `settings.json` names them, and that
is per box, one hook at a time, with Ry's sign-off: AKASHA by a session with his go-ahead,
MENTAT and STEV by him. Contract and configuration: [`hooks/README.md`](hooks/README.md).
Reasoning, the event table, and the install commands per OS:
[docs/08](docs/08-hooks-and-event-vocabulary.md).

A review also has to **reach GitHub**, and on this box that needed more than network access: `gh`
writes its config directory at startup, and the token lived in the Windows credential manager
where a sandbox cannot read it. The profile therefore points `GH_CONFIG_DIR` at
`~/.codex/gh-reviewer` — a **file-based** token gh can read from inside the sandbox, on a
minimally-scoped, expiring PAT — and grants that one directory as a writable root. One directory
is not a wider quarantine: the reviewed repo above the run folder stays readable and unwritable,
and `Verify-CodexSetup.ps1 -Envelope` re-proves that on every check rather than assuming it. Set
it up with [docs/07](docs/07-reviewer-github-access.md).

> **Profiles are templates, not files to copy.** TOML has no environment-variable expansion, so
> `review.config.toml` carries `__GH_REVIEWER_DIR__` and `Install-CodexProfiles.ps1` substitutes
> the real path. Never hand-edit the installed copy in `$CODEX_HOME` — a literal `~` there is a
> directory named `~`, silently made writable.

## Docs

| | |
|---|---|
| [00 — Overview](docs/00-overview.md) | the two repos and how the pieces connect |
| [01 — Install and paths](docs/01-install-and-paths.md) | the hash-versioned CLI, and ripgrep |
| [02 — MCP connections](docs/02-mcp-connections.md) | Notion, and why deliberately no GitHub MCP |
| [03 — Notion identity and attribution](docs/03-notion-identity-and-attribution.md) | the trap that fired, and the `[codex]` suffix |
| [04 — Instruction architecture](docs/04-instruction-architecture.md) | `AGENTS.md` vs `CLAUDE.md`, and the 32 KB cliff |
| [05 — Multi-model practices](docs/05-multi-model-practices.md) | what generalizes |
| [06 — Troubleshooting](docs/06-troubleshooting.md) | failure modes actually hit |
| [07 — Codex on GitHub](docs/07-reviewer-github-access.md) | the two identities, the review envelope, provenance, and `gh` inside it |
| [08 — Hooks and the event vocabulary](docs/08-hooks-and-event-vocabulary.md) | one guardrail on both models: the shared events, the script contract, the deliberate asymmetry, install per box |

## Repo conventions

Wolfpack GitHub SOP, Release-train profile: `main` (releasable only) + `develop` (integration,
default). Work lands via `prefix/issue-number-slug` → PR → squash-merge into `develop`. Issues
are labeled `fixed-on-develop` and stay **open** until Ry verifies them.

`.github/workflows/ai-review-gate.yml` fails while `needs-ai-review` is on a PR and passes when
it is not, so marking it required in the `sop-develop` ruleset holds the merge button until the
review stage is closed out. See [docs/05 §6](docs/05-multi-model-practices.md).

PowerShell 5.1 compatible — no `&&`, no ternary, no null-coalescing.
