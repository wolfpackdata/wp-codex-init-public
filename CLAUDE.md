# CLAUDE.md — wp-codex-init

## Canonical repository
**`wolfpackdata/wp-codex-init-public`** — always target this `owner/repo` for issues, PRs,
and labels. Resolve it from git (`gh repo view --json nameWithOwner`), never from the
selected subfolder name.

## GitHub workflow
This repo follows the Wolfpack GitHub SOP (the `github-gitflow` and `create-github-issue`
skills + the [`wolfpackdata/wp-github-sop-public`](https://github.com/wolfpackdata/wp-github-sop-public)
repo). Nothing here overrides it — see those for branching, commits, PRs, labels,
versioning, and releases. Risk-tiered changes — auth, data migration, security, release
tooling, CI/rulesets, or the SOP and skills other agents obey — and every release PR take
the **AI-review stage** (Codex as the AI Reviewer) before merge; see
`docs/sop/10-ai-review.md` in that repo. Under `-p review` Codex is the AI Reviewer
(`main-wolfpack`); in every other profile it acts under the human's identity as an AI
Implementer. Sessions that can't load the skills (e.g. the
mobile app) read the SOP from that repo's `docs/sop/`.

## Notion workspace
Work that touches the Notion team space follows the Wolfpack Notion SOP (the
`notion-create-project` / `-task` / `-product` / `-client` and `notion-link-task-github`
skills + the `wolfpackdata/wp-notion-team-public` repo's `docs/notion-sop/`). Nothing here
overrides it — the live Notion team space is authoritative for icons, templates, and schema.
Full SOP page (readable from any session, mobile included):
[Wolfpack Notion SOP](https://app.notion.com/p/39dc70e5c7b481078ab8e2f2de4603b8). If that
link doesn't resolve, warn the Requester it's dead, then search the Notion teamspace for
the *Wolfpack Notion SOP* page (Wolfpack Document Hub) to recover the current URL.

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

## Repo specifics

- **Version strings:** the only version string this project carries is [`VERSION`](VERSION);
  the root [`CHANGELOG.md`](CHANGELOG.md) carries the dated sections. No script header,
  `README.md`, or `AGENTS.md` embeds one. A bump updates both and tags the `develop` merge
  commit `vX.Y.Z`.
- **Round reports:** `docs/reports/vX.Y.Z-report.md`, from
  [`docs/sop/reports/TEMPLATE.md`](https://github.com/wolfpackdata/wp-github-sop-public/blob/develop/docs/sop/reports/TEMPLATE.md)
  in `wp-github-sop`. The report is the deep record and the `CHANGELOG.md` version section
  links it.

**SOP bends for this repo:** none. Scripts are PowerShell 5.1-compatible (this box's
default shell) and must be idempotent — every script here is expected to be re-runnable
after a Codex update without side effects.
