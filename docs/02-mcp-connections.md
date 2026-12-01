# 02 — MCP connections

## What a stock Codex install has

Nothing useful for SOP work. `codex mcp list` on a fresh machine shows exactly one server:

```
node_repl   ...\runtimes\cua_node\<hash>\bin\node_repl.exe   (Codex's own browser / computer-use bridge)
```

Plus bundled plugins (`browser`, `visualize`, `sites`, `documents`, `pdf`, `spreadsheets`,
`presentations`, `codex-app-tools`) and curated ones (`google-calendar`, `slack`). None of
these touch Notion or GitHub.

## What this setup adds

**One server: Notion.** That's it.

```toml
[mcp_servers.notion]
url = "https://mcp.notion.com/mcp"
```

Transport is `streamable_http`, authorized by OAuth. It is required for every Notion SOP
behaviour: the `self` identity preflight, task status transitions, comments, interlinking,
schema fetches.

Install with [`scripts/Install-CodexMcp.ps1`](../scripts/Install-CodexMcp.ps1). It backs up
`config.toml` first, adds the server, and then — see below — immediately revokes.

### The `review` profile switches `private-repo` off

A base `config.toml` that also runs the `private-repo` server starts it for every session, the
reviewer's included, because profiles layer over the base config. `private-repo` carries the
implementer's Notion grant, bound to Main, so
[`review.config.toml`](../codex-baseline/profiles/review.config.toml) sets
`[mcp_servers.private-repo] enabled = false` (private-repo `docs/spec/02-identity.md`, layer 1).
`codex -p review mcp list --json` reports it `enabled: false`; the base listing still reports
it enabled. The profile validator allows an `[mcp_servers.<name>]` table with `enabled` only (#84).

## Why there is deliberately no GitHub MCP server

This is a decision, not an omission. Reasons, in order of weight:

1. **The SOP is written in `gh` terms.** `wp-github-sop` specifies `gh repo view --json
   nameWithOwner`, `gh pr merge --squash`, `gh issue edit --add-label`. A GitHub MCP server
   would give Codex a *second* vocabulary for the same operations, and the SOP would only
   describe one of them.
2. **Two authenticated paths can drift.** `gh` is already authenticated — as the human **Admin**
   (`ryan-wolfpack` on this box) by default, and as the **AI Reviewer** (`main-wolfpack`) under
   the `review` profile's own `GH_CONFIG_DIR`. Two logins, two tokens, one CLI, selected per
   process: [07](07-reviewer-github-access.md) is the whole of it. (`wolfpackdata` is the
   **organization** that owns the repositories — it is not an account and nothing authenticates
   as it.) An MCP server would carry a *third* token, with its own scopes, expiring on its own
   schedule, and no profile deciding which one is in play. Identities that can silently diverge
   are precisely the class of problem that produced the Notion incident in
   [03](03-notion-identity-and-attribution.md).
3. **Codex already has shell access.** The capability is not missing; adding an MCP server buys
   a different interface to something Codex can already do.

The cost is real and accepted: MCP tool calls are more structured than parsing `gh` output.
That is worth less than a single provenance vocabulary.

**Revisit if:** the SOP itself moves to an MCP-first idiom, or `gh` proves unusable inside
Codex's sandbox.

## The trap: `mcp add` authorizes as a side effect

**`codex mcp add --url` does not merely write config.** It probes the endpoint, detects OAuth
support, and immediately runs the full authorization flow against your **default browser** — no
flag, no prompt, no confirmation. Observed output from a bare add:

```
Added global MCP server 'notion'.
Detected OAuth support. Starting OAuth flow…
Authorize `notion` by opening this URL in your browser:
https://mcp.notion.com/authorize?...
Successfully logged in.
```

If that browser already holds a Notion session, it auto-approves and you are bound to
**whoever that session belongs to**. On 2026-08-28 that was `ryan@wolfstrategyllc.com`, not
Main. Nothing in the output suggested a problem.

### And when the browser has *no* session, it hangs

The mirror-image failure, hit on the same day: with no Notion session in the default browser,
`codex mcp add` does not fail fast — it **blocks**, waiting for a human to complete the flow.
Observed hanging past three minutes in a non-interactive run.

There is no way to opt out. `codex mcp add --help` offers `--bearer-token-env-var`,
`--oauth-client-id`, `--oauth-client-registration` and `--oauth-resource` — but **no
`--no-login`**, and no such string exists anywhere in the binary.

### Consequence for the installer: don't use `mcp add` at all

`Install-CodexMcp.ps1` **writes the TOML stanza directly**:

```toml
[mcp_servers.notion]
url = "https://mcp.notion.com/mcp"
```

Deterministic, non-blocking, and it **cannot authorize anything**. Appending a new `[table]`
header at end-of-file is always valid TOML — the header terminates whatever table preceded it —
so this cannot corrupt an existing key. The script then runs `codex mcp list --json` to confirm
Codex actually parses the result, rather than assuming the write worked.

That leaves the server *configured but unauthenticated* — a state where Codex simply cannot
write to Notion. Authorization is a separate, deliberate step (`-Login`), trusted only once
`Verify-CodexSetup.ps1` proves the bound identity.

**The safe state is the one you get by default.**

> An earlier version called `codex mcp add` and then immediately `codex mcp logout` to discard
> whatever it had bound. That covered the auto-approve case but not the hang, and it was
> strictly worse than not calling `add` at all.

## The desktop app can silently drop CLI-added servers

**Observed 2026-08-28.** A `notion` server added at 10:41 was **absent** from `config.toml` by
20:18 the same day. Nothing reported an error; the server simply stopped existing.

The evidence that this was an app rewrite rather than a human edit:

- The file had been **re-serialized by a TOML writer** — key order changed within
  `[mcp_servers.node_repl.env]`, `startup_timeout_sec = 120` became `120.0`, and `args = []`
  was dropped. Those are round-trip artifacts, not hand edits.
- `node_repl`, which the **app** manages, survived. `notion`, which the **CLI** added, did not.
- The ChatGPT desktop app had been running continuously since 08-26, and `config.toml`'s mtime
  was 20:18.

**Not established:** what triggered the rewrite.

### It did not recur — so this is intermittent, not deterministic

Later the same evening (21:00) the app was restarted deliberately, which also pulled a Codex
update. `config.toml` was rewritten again — and this time **`notion` survived**:

```
cua_repl  | unsupported     <- newly added by the app
node_repl | unsupported
notion    | o_auth          <- survived the rewrite and the update
```

So the app rewriting `config.toml` does **not** reliably drop a CLI-registered server. One
rewrite dropped it, a later one did not. The difference is unexplained — plausibly the state
the app held at the moment of each write, but that is a guess and should be treated as one.

**What this changes:** treat the risk as *intermittent and silent* rather than certain. That
argues for checking rather than for ceremony:

- `Install-CodexMcp.ps1` **warns when the ChatGPT app is running**, and registration is cheap
  and idempotent, so re-running it costs nothing.
- Quitting the app before registering is the belt-and-braces option, not a requirement.
- **Always re-check with `codex mcp list` after the app has restarted.** This is the actual
  mitigation. The failure is invisible except by noticing the server has vanished, and an
  intermittent silent failure is precisely the kind you cannot reason your way past — you have
  to look.

## Commands

```powershell
codex mcp list                 # human-readable table
codex mcp list --json          # scriptable; use this for idempotency checks
codex mcp get <name>           # NOTE: writes to stderr when absent - see below
codex mcp login <name>         # interactive OAuth
codex mcp logout <name>        # revoke stored credentials
```

> **Do not probe with `codex mcp get <name>` from PowerShell.** On a missing server it writes
> to stderr, and PowerShell 5.1 turns a native command's stderr into a `NativeCommandError`
> that aborts the script even though the exit code was meaningful. Enumerate once with
> `codex mcp list --json` and test membership instead. See [06](06-troubleshooting.md).

## Where credentials live

```
~/.codex/auth.json                 ChatGPT account tokens (Codex itself)
~/.codex/secrets/mcp_oauth.age     MCP OAuth tokens - age-encrypted, NOT readable
~/.codex/mcp-oauth-locks/          flow locks
```

`mcp_oauth.age` being unreadable is why the identity check has to *ask Codex* rather than
inspect a file. See [03](03-notion-identity-and-attribution.md).

`auth.json` and `*.age` are covered by this repo's `.gitignore`. Never commit either.
