# 00 — Overview: two models, two repos

## What this is

A record of how OpenAI Codex was brought up alongside Claude Code on `AKASHA`, bound to the
Wolfpack GitHub and Notion SOPs, and given an identity that can be told apart from Claude's.

Written for an operator — you, in six months, or on `MENTAT`. Nothing is abstracted: real
paths, real commands, real account addresses. Where something went wrong during setup, the
failure is written down as it actually looked, because "it printed success and was wrong" is
the only kind of bug worth a whole document.

## Why two repos

| Repo | Job | Test |
|---|---|---|
| [`wp-codex-init`](https://github.com/wolfpackdata/wp-codex-init-public) | **Stands the system up** on a machine — install, PATH, MCP, profiles, verification, and these docs. | *A machine needs it to get Codex running.* |
| [`wp-codex-sop`](https://github.com/wolfpackdata/wp-codex-sop-public) | **Is the system** — the global `AGENTS.md`, the skill library, and (later) hooks. | *Codex reads it while working.* |

The split matters because the two have different change rates and different blast radii.
Setup scripts change when Codex changes; the contract changes when the SOP changes. Editing
the contract affects Codex's behaviour in **every repo on the machine**, so it deserves its own
review surface rather than being buried among install scripts.

This mirrors the arrangement that already works: `wp-github-sop` and `wp-notion-team` hold the
SOPs and graduate skills into `~/.claude/skills` as junctions. `wp-codex-sop` is the Codex-side
equivalent, and it is junctioned the same way.

## How the pieces connect

```
c:\wp\wp-codex-sop\                         c:\wp\wp-codex-init\
├─ codex-home\AGENTS.md                     ├─ scripts\
│      │  Sync-CodexAgents.ps1 (copy        │    Resolve-CodexCli.ps1
│      │  + hash stamp + size gate)         │    Install-CodexShims.ps1
│      ▼                                    │    Install-CodexMcp.ps1
│   ~\.codex\AGENTS.md                      │    Install-CodexProfiles.ps1
│                                           │    Install-ReviewerToken.ps1
└─ skills\                                  │    Verify-CodexSetup.ps1
   ├─ wp-notion-write\                      └─ codex-baseline\profiles\
   ├─ wp-independent-review\                      │  Install-CodexProfiles.ps1
   └─ wp-github-flow\                             ▼
          │  Link-CodexSkills.ps1            ~\.codex\{review,research,write}.config.toml
          ▼  (directory junctions)
   ~\.codex\skills\wp-*


c:\wp\wp-github-sop\.claude\skills\        the three skills Codex SHARES with Claude
├─ github-gitflow\                          (one source, two consumers -- never a copy)
├─ create-github-issue\
└─ new-repo-bootstrap\
       │                     │  Link-CodexSkills.ps1        (junctions, ~\.claude\skills\
       │  Link-CodexSkills.  │  ▼                            is Claude's own, made the same
       │  ps1  ▼             │  ~\.claude\skills\<same 3>    way by its own linker)
       └─────────────────────┴─▶ ~\.codex\skills\{github-gitflow, create-github-issue,
                                                   new-repo-bootstrap}
```

Everything on the right of an arrow is **generated**. Nothing under `~\.codex\` is edited by
hand — edits go in the repo and get republished. This is the same discipline as the Claude
skill junctions, and for the same reason: *a copy rots, and the two machines diverge silently.*

Which is why `wp-github-sop` — and `wp-notion-team`, cited by path from the Notion skill — are
**clone prerequisites**, not optional extras: the junctions on the bottom row have nowhere to
point without them. And a clone that is merely *stale* fails the same way without saying so, so
`Verify-CodexSetup.ps1` checks the SOP clones are present, on `develop`, and not behind
`origin/develop`, alongside checking that the junctions themselves resolve.

## Where Codex's authority comes from

Codex loads instructions from, in increasing precedence:

1. `~/.codex/AGENTS.md` — the global contract (published from `wp-codex-sop`)
2. The repo's own `AGENTS.md` — nearer the work, so it wins
3. Skills — loaded on demand when the task matches

Both instruction files are subject to `project_doc_max_bytes` (default **32,768**) and are
**silently truncated** past it. See [04 — instruction architecture](04-instruction-architecture.md).

## What Codex is for

Codex is a **second opinion**, not a second pair of hands. Claude Code implements; Codex
reviews, researches, and drafts prose. The value is entirely in the independence — an
implementer signing off on its own work proves nothing — so the `review` profile is
**quarantined in its run folder**: it writes its findings there and nowhere else, leaving the
code it is judging readable and unwritable, which makes that independence structural rather
than merely instructed ([05 §2a](05-multi-model-practices.md)).

## Read next

- [01 — install and paths](01-install-and-paths.md) — why `codex` isn't on PATH, and the fix
- [02 — MCP connections](02-mcp-connections.md) — Notion, and why deliberately no GitHub MCP
- [03 — Notion identity and attribution](03-notion-identity-and-attribution.md) — the trap that fired
- [04 — instruction architecture](04-instruction-architecture.md) — `AGENTS.md`, and the 32 KB cliff
- [05 — multi-model practices](05-multi-model-practices.md) — what generalizes
- [06 — troubleshooting](06-troubleshooting.md) — the failure modes hit so far
- [07 — Codex on GitHub](07-reviewer-github-access.md) — the two identities, the review envelope,
  provenance, and `gh` inside it
