# AGENTS.md — wp-codex-init

Codex reads this file automatically at the repo root. It is the **repo-level** contract. The
**global** contract — the one that binds Codex in *every* Wolfpack repo — lives at
`~/.codex/AGENTS.md` and is maintained in
[`wolfpackdata/wp-codex-sop-public`](https://github.com/wolfpackdata/wp-codex-sop-public). Where the two
disagree, **this file wins** (it is nearer the work).

Keep this file thin. It carries **pointers, not copies**: Codex truncates instruction files
past `project_doc_max_bytes` with no warning, and a stale copy of an SOP silently overrides
the good one.

## Canonical repository
**`wolfpackdata/wp-codex-init-public`** — always target this `owner/repo` for issues, PRs, and labels.
Resolve it from git (`gh repo view --json nameWithOwner`), never from the selected subfolder
name.

## GitHub workflow
This repo follows the Wolfpack GitHub SOP —
[`wolfpackdata/wp-github-sop-public`](https://github.com/wolfpackdata/wp-github-sop-public), authoritative
text in that repo's `docs/sop/`. **Read it before the first git or GitHub action of a
session**; nothing here overrides it. Risk-tiered changes — auth, data migration, security,
release tooling, CI/rulesets, or the SOP and skills other agents obey — and **every** release
PR take the **AI-review stage** before merge, with Codex as the AI Reviewer: see
`docs/sop/10-ai-review.md` and `docs/sop/runbooks/ai-review.md` in that repo, and
`docs/sop/09-roles-and-permissions.md` for what the AI Reviewer may and may not do (it
reviews; its approval never satisfies the `main` gate). Under `-p review` Codex is the AI
Reviewer (`main-wolfpack`); in every other profile it acts under the human's identity as an
AI Implementer.

## Notion workspace
Work that touches the Notion team space follows the Wolfpack Notion SOP —
[Wolfpack Notion SOP](https://app.notion.com/p/39dc70e5c7b481078ab8e2f2de4603b8) (mirror:
`wolfpackdata/wp-notion-team-public` → `docs/notion-sop/`). **Read it before the first Notion write
of a session**, and before that write confirm via `self` that the identity is **Main**
(`main@wolfstrategyllc.com`, `39cd872b-594c-817a-8412-00023f0d7dc8`) — any other identity is
a hard stop. Codex and Claude both act as Main, so **Codex suffixes every Notion comment it
writes with ` [codex]`**; Claude's are unmarked. If the SOP link doesn't resolve, warn the
Requester it's dead, then search the Notion teamspace for the *Wolfpack Notion SOP* page
(Wolfpack Document Hub) to recover the current URL.

## This repo's own conventions

- Scripts target **Windows PowerShell 5.1** — no `&&`/`||`, no ternary, no null-coalescing.
- Every script must be **idempotent**: safe to re-run after a Codex update.
- **Never hardcode the Codex CLI path.** The app's bundled CLI sits under a versioned package
  path that changes on every update, and a box runs one CLI chosen in a fixed order (#106).
  Resolve it with `scripts/Resolve-CodexCli.ps1`.
- Docs carry **rationale, not just steps** — the "why" is the deliverable here.

General hard stops beyond the sections above (execute only on the local machine, never write
outside the working directory, never merge to `main`) are in `~/.codex/AGENTS.md` §2, which
already binds this session.

## What this repo is

The **setup and R&D repo** for running OpenAI Codex alongside Claude Code on a Wolfpack dev
box: how Codex is installed, wired to MCP, bound to the Main Notion identity, and brought
under the Wolfpack GitHub and Notion SOPs — plus the rationale for each choice. It is
**documentation and setup scripts only**; no application code.

The permanent home for Codex's own skills, hooks, and `AGENTS.md` is the sibling repo
[`wolfpackdata/wp-codex-sop-public`](https://github.com/wolfpackdata/wp-codex-sop-public). This repo
*stands up* the system; that repo *is* the system. When in doubt about where a file goes:
if a machine needs it to get Codex running, it belongs here; if Codex reads it while
working, it belongs there.

**SOP bends for this repo:** none. Scripts are PowerShell 5.1-compatible (this box's
default shell) and must be idempotent — every script here is expected to be re-runnable
after a Codex update without side effects.

## Code Review Rules

<!-- Canonical: wolfpackdata/wp-codex-sop-public review/code-review-rules.md. Generated copy: never edit it where it lands. -->

The Wolfpack review contract (wp-github-sop `docs/sop/10-ai-review.md`), for every PR in this repo.

**Bar: report P0, P1 and P2.** Post nothing lower. Start each finding with its severity, e.g. `[P1]`.
- **P0, blocks release:** an exploitable security hole, data loss, a crash on a core path, or a broken build.
- **P1, fix this cycle:** a real defect the PR introduces or leaves in what it touches, that someone will hit.
- **P2, schedule it:** a real defect that is not urgent. It never blocks; it is filed as an issue or accepted in the PR.
- P0 and P1 block the merge. A finding you cannot show is a guess: drop it.

**Every finding carries** the claim in one sentence, `file:line`, a **concrete failure scenario** (the
inputs or state, then the wrong output or the crash), and whether you ran that case or reasoned it from
the code. No failure scenario, no finding.

**Judge the PR against its issue.** Read the issue it delivers (`Delivers: #N`, or the `N` in a
`prefix/N-slug` branch). An acceptance criterion the PR claims but does not meet is P1.

**Risk tiers get a line-by-line read:** auth, data migration, security, release tooling, CI workflows,
rulesets and repository configuration, and the instructions agents obey (`docs/sop/`, `docs/notion-sop/`,
`skills/`, `.claude/skills/`, `CLAUDE.md`, `AGENTS.md`). There, an instruction that contradicts another
rule, or lets an agent skip a required step, is P1.

**Docs promise only what is guaranteed.** A doc, comment or PR body that claims behaviour the code or the
vendor's documentation does not guarantee is P1 when someone would act on it.

**Validate by meaning, not shape.** A check that gates anything and accepts an impossible value because
it matches a pattern (a date that does not exist, an id that resolves to nothing) is P1.

**Secrets.** A credential, token or key in the diff, a log, a command line or a URL is P0. Never quote
it: give `file:line` and write `[redacted]`.

**This section.** Outside wolfpackdata/wp-codex-sop-public, a PR that changes this section is P1 unless its
body links the wp-codex-sop change it copies.

**Say what you could not verify.** Run the checks this file names where the environment allows. In the
summary, list any check you could not run, and why.
