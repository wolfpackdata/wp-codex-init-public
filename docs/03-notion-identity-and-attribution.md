# 03 — Notion identity and attribution

The most important document here. Everything else is convenience; this is correctness.

## The two problems

1. **Codex must act as Main, not Ryan.** The whole Wolfpack provenance model rests on
   `Created by: Main` meaning "an assistant did this" and `Created by: Ryan` meaning "Ryan did
   this." An assistant bound to Ryan's account destroys that signal, and `Created by` is
   system-managed — it cannot be corrected afterwards.
2. **Codex must be distinguishable from Claude.** Both act as Main, so `Created by` and
   `Last edited by` read identically for both. Without a marker there is no way to tell which
   model wrote what.

## Problem 1: the identity trap, as it actually fired

On **2026-08-28**, adding the Notion MCP server bound Codex to the wrong account.

```
$ codex mcp add notion --url https://mcp.notion.com/mcp
Added global MCP server 'notion'.
Detected OAuth support. Starting OAuth flow…
Successfully logged in.
```

No warning, no prompt, and `codex mcp list --json` reported a healthy `"auth_status": "o_auth"`.
Everything looked right.

Asking Codex who it was:

```
$ codex exec -s read-only --ephemeral "Call the Notion MCP tool fetch with id=self..."
IDENTITY Ryan | ryan@wolfstrategyllc.com | 255d872b-594c-8138-bcae-000259c16f42
```

**Ryan.** Had Codex written a single Notion page in that state, the page would permanently read
`Created by: Ryan`.

### Why it happened

`codex mcp add --url` auto-detects OAuth and runs the flow against the **default browser**,
which held a live Notion session for `ryan@`. It auto-approved.

This is a sharper version of the hazard rule **A6** already warns about for Claude's connector.
For Claude, the risk is a *deliberate* re-auth done in the wrong browser. For Codex, **merely
adding the server** is enough.

### Why an incognito window is not the fix here

The standing advice — "authorize from an incognito window signed in as `main@`" — assumes you
control which browser context receives the flow. Codex opens the **default** browser. Incognito
only helps if incognito *is* the default. The reliable fixes are:

- sign the default browser out of `ryan@` before authorizing, or
- keep a browser profile that is only ever signed in as `main@` and make it default for this.

### The fix, in order

```powershell
codex mcp logout notion                       # revoke the wrong credential FIRST
# sign the default browser in to Notion as main@wolfstrategyllc.com
.\scripts\Install-CodexMcp.ps1 -Login
.\scripts\Verify-CodexSetup.ps1               # prove it
```

Expected:

```
[ OK ] Notion identity is Main (not Ryan)
       IDENTITY Main | main@wolfstrategyllc.com | 39cd872b-594c-817a-8412-00023f0d7dc8
```

### Why verification requires a model turn

The OAuth token is stored **age-encrypted** at `~/.codex/secrets/mcp_oauth.age`. It cannot be
read, and `codex mcp list --json` reports only *whether* a credential exists — never whose.

So the only way to learn who Codex is in Notion is to **make Codex ask**:

```powershell
'' | & $codex exec -s read-only --ephemeral --skip-git-repo-check -c 'notify=[]' -o $tmp `
  'Call the Notion MCP tool named fetch with argument id set to the exact string self...'
```

About 18k tokens, read-only sandbox, ephemeral session. Cheap insurance against a failure that
is otherwise invisible until it has already mis-attributed real work.

**Re-verify after:** any Codex update, any MCP re-auth, any new machine, and any time
attribution looks wrong.

## Problem 2: the `[codex]` suffix

Codex **suffixes every Notion comment it writes with ` [codex]`**:

```
2026-08-28 11:04 AM PT — Working this task end to end. [codex]
2026-08-28 12:20 PM PT — Review complete; 3 findings filed as #12–#14. [codex]
```

Rules:

- The suffix goes **inside the comment, after the sentence** — never as its own comment, never
  in the page body.
- **Claude's comments carry no marker.** This is deliberate, not an oversight.
- Never add ` [codex]` to a comment Codex didn't write; never strip it from one it did.

### The known trade-off

Because only Codex marks itself, an **unmarked comment is ambiguous** — it could be Claude, or
Ryan posting manually as Main. The alternative considered was symmetric marking (`[codex]` /
`[claude]`), which resolves the ambiguity but requires editing Claude's SOP.

Chosen deliberately: **smallest change, no destabilisation of a working system.** The ambiguity
is acceptable because in practice Ryan posts as himself, not as Main.

Revisit if a third agent joins, or if unmarked comments start needing attribution in anger.

### Why a suffix and not a prefix

A prefix survives truncation in Notion's sidebar and Updates-feed previews, where a suffix is
the first thing cut. That argues for a prefix. Suffix was chosen anyway, for the reason above —
it is the smaller change. Worth remembering as a known weakness rather than pretending it isn't
one.

## Preflight, restated

Before the **first Notion write of every session**, Codex calls the Notion MCP `fetch` tool
with `id: "self"` and confirms:

```
main@wolfstrategyllc.com
39cd872b-594c-817a-8412-00023f0d7dc8
```

Anything else is a **hard stop**: write nothing, tell Ryan.

This is currently an *instruction*, in `~/.codex/AGENTS.md` and the `wp-notion-write` skill —
which means it is only as reliable as model compliance. Making it a `PreToolUse` hook that
blocks the first Notion write until `self` has resolved to Main is task 8 of the project, and
it is the single highest-value hook on the list, because it is the one that would have caught
2026-08-28 automatically.
