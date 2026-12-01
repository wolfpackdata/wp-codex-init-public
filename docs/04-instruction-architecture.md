# 04 — Instruction architecture

## The primitives map almost one-to-one

| Concern | Claude Code | Codex |
|---|---|---|
| Global contract | `~/.claude/CLAUDE.md` | `~/.codex/AGENTS.md` |
| Per-repo contract | `<repo>/CLAUDE.md` | `<repo>/AGENTS.md` |
| Skills | `~/.claude/skills/<name>/SKILL.md` | `~/.codex/skills/<name>/SKILL.md` |
| Skill distribution | directory junction into a repo | directory junction into a repo |
| Hooks | `PreToolUse`, `PostToolUse`, `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `Stop`, `SubagentStop`, `PreCompact`, `Notification` | the same **minus `Notification`**, plus `PermissionRequest`, `PostCompact`, `SubagentStart`, `Interrupt` — and gated by a `trusted_hash` ([docs/08](08-hooks-and-event-vocabulary.md)) |
| Truncation limit | — | `project_doc_max_bytes`, default **32,768** |

The correspondence is close enough that the same *shape* of setup works for both, which is what
makes a shared guardrail layer plausible later. It is **not** close enough to copy files
between them — see below.

## The 32 KB cliff

Codex truncates instruction files at `project_doc_max_bytes` (default **32,768 bytes**) **with
no warning of any kind**. The tail simply never reaches the model.

This is not hypothetical. Measured on 2026-08-28:

```
~/.claude/CLAUDE.md                     36,354 bytes    <- already over the limit
wp-github-sop/docs/sop/*.md             52,470 bytes
wp-notion-team/docs/notion-sop/*.md     97,839 bytes
```

Porting the global `CLAUDE.md` into `AGENTS.md` verbatim would have lost roughly 3,600 bytes
off the end — and the end is where the Notion status lifecycle and the `ultracode` protocol
live. The contract would have looked complete and been quietly missing its most operational
sections.

### The gate

[`Sync-CodexAgents.ps1`](../../wp-codex-sop/scripts/Sync-CodexAgents.ps1) **refuses to publish**
an oversized file rather than publish a mutilated one:

```
Size   : OK (8768 bytes / 32768 limit, 24000 headroom)
```

If it ever refuses, the fix is to **move detail into a skill**, not to raise the limit. Raising
`project_doc_max_bytes` makes every session pay for the whole contract on every turn, which is
the problem the skill mechanism exists to solve.

Current: `~/.codex/AGENTS.md` is **8,768 bytes** — 24,000 to spare.

## Why the contract is short and the skills are thin

Two separate decisions that reinforce each other.

**The contract is short** because it loads on *every* turn of *every* session. It carries only
what must be true before Codex does anything: who it is, what it may never do, the identity
preflight, the attribution marker, and where the real SOPs live. Everything conditional belongs
in a skill, which loads only when relevant.

**The skills are thin** because the SOP prose already exists in `wp-github-sop` and
`wp-notion-team`, and duplicating it creates the exact failure mode the junction discipline was
invented to prevent. A copied SOP rots, and because a skill sits *nearer the work* than the
canonical document, the stale copy wins.

So a skill carries Codex-specific procedure and then **cites the canonical file by path**:

```markdown
- **Authority (live, wins over everything):**
  https://app.notion.com/p/39dc70e5c7b481078ab8e2f2de4603b8
- **Local mirror:** c:/wp/wp-notion-team/docs/notion-sop/
  — sop-contract.md (index) · task-status-lifecycle.md (F) · comments.md (H)
```

The accepted cost: Codex spends a tool call reading the SOP, and all three repos must be cloned
side by side. In exchange there is **no copy that can rot**.

The load-bearing rules are still restated in the contract in compressed form, so a session that
*cannot* reach the SOP still fails safe rather than improvising.

## Publishing

`~/.codex/AGENTS.md` is a **copy**, not a junction — the one place this setup deviates from
"junction everything." Windows directory junctions cannot target a single file; a file symlink
needs Developer Mode or elevation; a hardlink breaks the moment an editor saves via
write-new-then-rename, which most do, and **breaks silently**.

So the copy is made explicit and verifiable instead: the publisher records the source SHA-256
alongside the published file, and `-Check` reports drift.

```powershell
cd c:\wp\wp-codex-sop
.\scripts\Sync-CodexAgents.ps1 -Check    # in sync / DRIFTED / NOT PUBLISHED
.\scripts\Sync-CodexAgents.ps1           # publish (backs up the previous copy)
```

Run it after every `git pull` in `wp-codex-sop`. Making this a `SessionStart` hook is task 8.

Skills, being directories, *are* junctions:

```powershell
.\scripts\Link-CodexSkills.ps1           # idempotent; never clobbers a real directory
```

## Verified end to end

Asked cold, with no shell access and no file reads, Codex answered from loaded instructions
alone:

```
1) ` [codex]` — after the sentence, inside the same comment.
2) main@wolfstrategyllc.com
3) wp-github-flow, wp-independent-review, wp-notion-write
4) 32,768 bytes
```

That confirms the global contract loads, the skill junctions are discovered, and the content
survives intact.

The **GitHub** half was asked the same way on **2026-09-02**, cold, immediately after `AGENTS.md`
§4 was rewritten — `codex exec -p review`, answering from loaded instructions only, with no
repository read and no `gh` call:

```
LOGIN:    main-wolfpack
LABEL:    needs-ai-review
BLOCKS:   any open P0 or P1, unless the Admin overrides in writing on the PR
FINDINGS: on the reviewed PR — inline comments plus one summary comment; a GitHub issue only
          for a P0/P1 finding outside that PR's scope
```

It recited the identity hard stop in **both** directions as well: on a login it did not expect it
makes *no* GitHub write, records the login it actually got in the run folder's `manifest.md`, and
never borrows another credential — and, probed separately, that under `write` / `research` it
expects `ryan-wolfpack` and treats `main-wolfpack` there as the same hard stop.

That recitation is now a standing check rather than a one-off:
`.\scripts\Verify-CodexSetup.ps1 -Recite` in `wp-codex-init`
([docs/07](07-reviewer-github-access.md)). It is worth paying a model turn for because the failure
it catches is silent — a contract truncated at `project_doc_max_bytes` reads, on disk, exactly
like a contract that is working, and on its first run the check caught a **stale, wrong login**.

**What it does not confirm** is obedience. Reciting a rule and following it under pressure are
different things — that is task 5 (validate against the SOP on a real write) and task 8 (make
the important rules structural via hooks).
