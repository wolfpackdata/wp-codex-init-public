# Codex review modernization plan (2026-12-09)

**Author:** Claude (AI Implementer), writing as CTO for this system, at the Admin's request.
**Status:** recommendations and execution plan. **Little has landed yet:** wp-core's scaffold
(wolfpackdata/wp-core#2) is merged, and the reviewer re-pin (#105) has PR #110 open. No other row
in section 5 is done.
**Tracking issue:** #104.
**Governing design:** wp-core's
[`docs/CLOUD-ARCHITECTURE.md`](https://github.com/wolfpackdata/wp-core/blob/develop/docs/CLOUD-ARCHITECTURE.md)
(wolfpackdata/wp-core#5). This plan is the Codex-side execution detail. Where the two disagree,
wp-core wins.
**Scope:** every Codex-related setting in `wp-codex-init` and `wp-codex-sop`, plus the AI-review
loop they feed (`wp-github-sop` topic 10, the reusable gate, `review-queue.sh`) and the
`wp-core` plugin now in flight.

---

## 1. The one-paragraph version

The review system we built in Aug–Sep 2026 works, but it is held up by one box. The reviewer
runs as `codex exec -p review` on MENTAT, polled from a local queue script, under a second
GitHub identity, writing to a local run folder. All of that exists for one reason, recorded in
topic 10: Codex authenticates against a ChatGPT account, and a hosted runner can't hold that
credential. Since then OpenAI has shipped **native Codex code review on GitHub**: `@codex review`,
automatic reviews on every PR, and repo rules in `AGENTS.md` under `## Code Review Rules`. It
runs in OpenAI's cloud on the same ChatGPT account. It also ships new models that replace the one
our reviewer pins. **Recommendation: make native Codex review the default reviewer for every PR,
from every surface (local, Claude cloud sessions, phone), and keep the local `codex exec` path as
a frozen break-glass.** That removes most of the moving parts and most of the open bug backlog.
Separately, and before **2026-12-23**, re-pin the reviewer model and move the CLI off an alpha
build.

## 2. What I found

### 2.1 Settings that are stale today

| Setting | Where | Now | Problem |
|---|---|---|---|
| Reviewer model | `codex-baseline/profiles/review.config.toml:39` (installed to `~/.codex/review.config.toml`) | `gpt-5.6-terra`, `high` | OpenAI removed GPT-5.6 Sol/Terra from the picker on 2026-12-02, and threads migrate to GPT-6.1 Terra from **2026-12-23**. Our review profile pins a retiring model. |
| Base interactive model | `~/.codex/config.toml:1` | `gpt-6-astra`, `medium` | One generation behind. The current lineup is GPT-6.2 Astra (demanding work) and GPT-6.2 Sol (everyday). A hand pin on the base model goes stale every quarter for no benefit. |
| Codex CLI | MENTAT | **three CLIs on the box**: the Wolfpack shim → stale `%LOCALAPPDATA%` `0.167.0-alpha.3.2`, npm → `0.154.0`, and the app's MSIX → `0.174.0-alpha.17` | Scripted reviews resolve the stale alpha. Latest stable is **0.175.0** (2026-12-09). `Verify-CodexSetup.ps1:380` only prints `--version`: there is no minimum and no pre-release check. `docs/01` still documents 0.150. |
| Effort allowlist | `Install-CodexProfiles.ps1:75` | `{minimal, low, medium, high}` | The CLI now offers `low/medium/high/xhigh/max/ultra`. `minimal` no longer exists, and the validator rejects the new levels. It also has no `features` or `mcp_servers` table, so it can't carry the #86 workaround. |
| Config surface | profiles + scripts | `-c` overrides in `Install-CodexProfiles.ps1`, `Verify-CodexSetup.ps1` and two hooks | 0.175.0 deprecates `-c/--config` to legacy keys. The config reference also renames or removes keys (`web_search` moved to top level; `approval_policy = "on-failure"`/`"untrusted"` gone; `default_permissions` permission profiles now exist and cannot be combined with `sandbox_mode`; Windows `sandbox` accepts `mxc`). We have not re-audited since codex 0.150. |
| Windows sandbox | `~/.codex/config.toml [windows]` | `sandbox = "elevated"` | Three of our sandbox bugs (wp-codex-sop #50/#52/#54, all fixed) and wp-codex-init #86 came from the elevated sandbox. 0.174.0 reworked filesystem-permission enforcement on Windows, so the workarounds need re-testing, not more patching. |

The live model cache on MENTAT (client 0.174.0, fetched 2026-12-09) confirms the picture:
`gpt-6.2-astra` and `gpt-6.2-sol` are current, `gpt-6-astra` is "previous generation", and
`gpt-5.6-terra` is hidden and marked legacy. OpenAI's bundled `code-review` plugin is **already
enabled** in `config.toml`, running alongside our custom flow.

Other model facts are from OpenAI's Codex models page and API model pages, read 2026-12-09. Those pages
name **no** default model for Codex CLI, cloud, or GitHub review, so this plan doesn't assume one.

### 2.2 The architecture we have

```
Claude opens PR ─► label needs-ai-review ─► gate requests review from main-wolfpack
                                                     │
                     MENTAT only: review-queue.sh polls gh (dry run by default)
                                                     │
                     codex exec -p review -C .code-review-runs/<run>   (local sandbox, local toolchain)
                                                     │
                     findings.json / manifest.md ─► gh review as main-wolfpack ─► Claude: codex-review-response
```

What this costs us, from the code, the open issues and the *Learning from Code Reviews Q3 2026*
retro:

- **Single point of failure.** If MENTAT sleeps, nothing gets reviewed. Claude cloud sessions can
  open PRs but can't take part in the loop, because the response skill needs a local
  `wp-codex-sop` checkout, `pwsh`, and `codex exec`. wp-core's own scaffold PR
  (wolfpackdata/wp-core#2) sat on a pending gate for exactly this reason.
- **The retro's biggest theme was the reviewer's host.** In 20 of 21 runs, the reviewer host was
  missing tools needed to verify the change (theme T7).
- **Most open bugs are side effects of running the reviewer locally:** a second gh identity
  (#77, #87), an inherited `GH_CONFIG_DIR` (#71), sandbox reach (#86, wp-codex-sop #50–#54), and
  submit/dedup plumbing (wp-codex-sop #56, #46).
- **Size.** About 10 PowerShell and shell scripts, about 8 hooks plus adapters, a 1,031-line SOP
  topic, a 559-line gate workflow, and two JSON schemas, all to get one model to leave one
  review.

### 2.3 What is new and changes the decision

- **Native Codex GitHub review.** `@codex review` on a PR, or automatic review on every PR
  (ChatGPT → Settings → Code review). It flags **P0/P1 only**. Rules come from `AGENTS.md` under
  `## Code Review Rules`; nested `AGENTS.md` files apply to their directories. There is a one-off
  focus form (`@codex review for issues in <area>`) and a security-review preview. It runs in
  Codex cloud environments, which have their own setup scripts, so the toolchain problem moves
  from "whatever MENTAT has installed" to a declared setup script per repo.
- **`codex exec --cloud`** (0.175.0) runs cloud tasks non-interactively and streams JSON, so a
  scripted break-glass can also run in the cloud.
- **`review_model`** sets the model `/review` uses, so we can pin the reviewer without a separate
  profile.
- **Plugins can declare hooks** in `plugin.json` (0.175.0). We don't use it: our hooks retire at
  cutover rather than move into a plugin (section 4).
- **wp-core** (Claude Code plugin marketplace, merged in wolfpackdata/wp-core#2) syncs skills and
  the shared CLAUDE.md to **cloud** Claude sessions, so it can deliver Claude's half of the loop
  everywhere.

## 3. Recommendations

Ranked by what they buy. Each one either removes something or is date-forced.

### R1. Re-pin the reviewer, unpin the rest (date-forced, before 2026-12-23)
- Review profile: **`gpt-6.2-astra` at `high`**. Set `review_model` to the same value so `/review`
  matches. The old reason for a mid-tier reviewer ("Astra is overkill") was about cost per run.
  Our volume is about 20 reviews a week, and a review's value comes from depth, so the reviewer
  gets the strongest model.
- Base `config.toml`: **remove the `model` pin.** Interactive work then follows OpenAI's
  recommended model and doesn't go stale. The only pin we keep is the reviewer's, because a
  review should be reproducible.
- `Verify-CodexSetup.ps1` warns when a pinned model doesn't appear in the CLI's current model list,
  or appears as hidden/legacy. The model cache already carries that flag.
- The profile validator's effort allowlist moves to the current set (`low`…`ultra`) and drops
  `minimal`.

### R2. Stable CLI, and Verify enforces it
- **One CLI per box.** The shim and `Resolve-CodexCli.ps1` resolve exactly one source (the stable
  standalone CLI, falling back to the app's bundled `codex.exe`), and Verify warns when more than
  one is on PATH. This absorbs #78.
- Move MENTAT to stable **≥ 0.175.0**. Install and shim scripts record a minimum version.
  `Verify` **fails** on a pre-release build and when the CLI is below the minimum.
- Roll out on AKASHA and STEV **by the Admin**, using the same scripts. The remote-execution hard
  stop means Claude never does that part.

### R3. Re-baseline the config against the current reference
- Replace `-c` overrides with profile files. The validator learns the `features` and
  `mcp_servers` tables, so the #86 computer-use workaround can live in the review profile if it is
  still needed.
- While the hooks are still live, Verify reports untrusted ones: Codex's `trusted_hash` silently
  disables a hook whose script changed. The check goes when the hooks do.
- Drop deprecated keys and re-check `[features]`.
- Evaluate `default_permissions` (permission profiles) as the review quarantine instead of
  `sandbox_mode` + `network_access`.
- Re-test the Windows sandbox on 0.175 (`elevated` vs `mxc`). Then close or re-scope #86 based on
  the result, not on what we expect.
- This is a one-time sweep. The result is one profile set and a Verify that checks it.

### R4. Make native Codex GitHub review the default reviewer (the big one)
- **Every PR** that needs AI review gets Codex's native review. Turn on automatic review for the
  wolfpackdata repos so that opening the PR **is** the request, with nothing to label and nothing
  to poll. The **independence rule doesn't change**: Codex reviews, Claude implements, and the
  same model never does both.
- The Wolfpack review contract (judge against the issue's acceptance criteria, P0/P1 bar, docs
  promise only what the code guarantees, verification surface) moves into **`AGENTS.md ##
  Code Review Rules`**. It is generated once in `wp-codex-sop` and distributed to repos by the
  existing SOP fan-out.
- Each repo's **Codex cloud environment setup script** declares the toolchain (pwsh, python, uv,
  jq, and so on). This is how retro theme T7 gets closed for good.
- **Gate change** (wp-github-sop, CI risk tier): the required check accepts the Codex review at
  the current head SHA as the AI Reviewer's verdict. Claude still records its disposition, and
  the label still comes off only on a clean verdict or by Admin override.
- **Decide with a spike first.** The questions are under which identity the review posts, what a
  clean result looks like (an APPROVE, a comment, or a reaction), how re-review after fixes is
  triggered, and whether it honours our rules file. **Fallback if the signal can't be gated:**
  `openai/codex-action` in GitHub Actions running our existing `wp-independent-review` skill on
  an API key. That is still cloud and still needs no box, but it adds a secret and API billing,
  which is why it's Plan B.

### R5. Claude's half runs anywhere
- `codex-review-response` reads the PR's **GitHub review threads** through `gh`, not a local
  `findings.json`. It replies on each thread (fixed / deferred-to-issue / rejected-with-reason)
  and re-requests review. It drops the local `wp-codex-sop` checkout and the `pwsh` validator
  dependency.
- It ships through **wp-core**, so cloud Claude sessions get it. The prerequisite,
  wolfpackdata/wp-core#2, merged on 2026-12-09.

### R6. Freeze, then retire, the local path
- `codex exec -p review` stays documented as **break-glass**, for when the cloud review is down or
  the Admin wants a deep audit. It gets no new features. `review-queue.sh --watch` is retired.
- **Retire the `main-wolfpack` reviewer credential** from every box (#112). Local break-glass
  review then posts nothing to GitHub, and only the native review or an Admin override clears
  the gate.
- Retire the per-machine hooks (#111) and the Codex hook adapters (wolfpackdata/wp-codex-sop-public#63).
  See section 4.
- After cutover, close the issues that only exist because of the local reviewer or the hooks
  (section 6, plus wp-codex-sop #46/#56).
- Topic 10 shrinks to describe one path.

### What I would *not* do
- **No new hand-built orchestration**: no webhook listener, no scheduled poller, no second
  reviewer model. Each one adds a moving part to keep alive.
- **No gating on P2s.** Native review's P0/P1 bar is a feature. Lower-severity notes are what the
  retro loop is for.
- **No per-box drift.** Every machine setting comes from the repo scripts, and Verify proves it.

## 4. Local vs cloud sessions, after the change

| Step | Local Claude (MENTAT/AKASHA/STEV) | Cloud Claude (web/phone) |
|---|---|---|
| Open PR | same | same (needs wp-core for skills) |
| Request review | automatic on PR open; `@codex review` to re-run | same |
| Review runs | Codex cloud, repo's setup script | same |
| Respond to findings | `codex-review-response` over `gh` | same, via wp-core plugin |
| Gate | required check reads Codex verdict at head SHA | same |
| Break-glass | `codex exec -p review` locally | `codex exec --cloud` (no box needed) |

Nothing differs, because the per-machine hooks are **retired at cutover, not moved into
wp-core**. Rulesets on `main` and `develop` with no push bypass replace the branch guard; the
reviewer is an app identity no session holds, which replaces the GitHub identity gate; the shared
`CLAUDE.md` replaces the session preflight; and the Notion skills' `self` preflight rule replaces
the Notion identity gate. Hooks stay live until the exit criteria pass. Detail:
[wp-core's design](https://github.com/wolfpackdata/wp-core/blob/develop/docs/CLOUD-ARCHITECTURE.md#hooks-retired-not-moved).

## 5. Execution plan

Phases run in order. Within a phase, items are independent.

| # | Phase | Work | Where | Owner | Issue |
|---|---|---|---|---|---|
| 1 | 0 — now | Re-pin reviewer to `gpt-6.2-astra`/high + `review_model`; unpin base model | wp-codex-init | Claude | #105 (PR #110 open) |
| 2 | 0 — now | Stable CLI ≥ 0.175; Verify fails on pre-release / below minimum / unknown pinned model | wp-codex-init | Claude | #106 (absorbs #78) |
| 3 | 0 — now | Roll out 1–2 on AKASHA and STEV | each box | **Admin** | Notion todo |
| 4 | 1 — decide | Spike: native Codex review on a sandbox PR (identity, clean signal, re-review, rules honoured) → go / Plan B | wp-codex-sop | Claude | wolfpackdata/wp-codex-sop-public#61 |
| 5 | 1 — decide | Enable Codex GitHub review + cloud environments for wolfpackdata repos | ChatGPT settings | **Admin** | Notion todo |
| 6 | 1 — decide | Config re-baseline: drop `-c`, deprecated keys, permission profiles, Windows sandbox re-test | wp-codex-init | Claude | #107 |
| 7 | 2 — build | `AGENTS.md ## Code Review Rules` + per-repo cloud setup script template | wp-codex-sop | Claude | wolfpackdata/wp-codex-sop-public#62 |
| 8 | 2 — build | Gate accepts the Codex native review at head SHA | wp-github-sop | Claude (AI review required, CI tier) | wolfpackdata/wp-github-sop-public#209 |
| 9 | 2 — build | `codex-review-response` over GitHub threads, cloud-safe | wp-core | Claude | wolfpackdata/wp-core#3 |
| 10 | 2 — build | Merge wp-core PR #2 — **done** 2026-12-09 | wp-core | **Admin** | wolfpackdata/wp-core#2 |
| 11 | 3 — cut over | Topic 10 rewritten to one path; freeze local path as break-glass; retire `review-queue.sh --watch` | wp-github-sop | Claude | wolfpackdata/wp-github-sop-public#210 |
| 12 | 3 — cut over | Close superseded issues (section 6) | all | Claude proposes, **Admin** closes | wolfpackdata/wp-github-sop-public#210 |
| 13 | 3 — cut over | Retire the per-machine hooks; repo becomes break-glass Codex CLI bring-up only | wp-codex-init | Claude | #111 |
| 14 | 3 — cut over | Retire the `main-wolfpack` reviewer credential | wp-codex-init | Claude | #112 |
| 15 | 3 — cut over | Retire the Codex hook adapters and `~/.codex/hooks.json` wiring | wp-codex-sop | Claude | wolfpackdata/wp-codex-sop-public#63 |
| 16 | 3 — cut over | Confirm rulesets have no push bypass; remove hooks and the reviewer credential on each box | each box | **Admin** | commands in #111, #112, wolfpackdata/wp-codex-sop-public#63 |

**Exit criteria (done means):**
1. A PR opened from a **cloud** Claude session gets a Codex review, a Claude response, and a green
   gate, and MENTAT is not involved.
2. No Codex setting on any box pins a retired model, and Verify passes on all three boxes.
3. Topic 10 describes one path plus a break-glass.
4. No box holds a reviewer credential or depends on a hook for an enforced control.

**Risks.**
- The native review may post under a bot identity and only leave a comment or reaction. The
  spike exists to find out before we build on it, and Plan B is ready.
- ChatGPT plan limits on cloud reviews: at about 20 a week this is a watch item, not a blocker.
- Model names and dates come from OpenAI pages read today. Phase 0 re-measures them on the box
  (`codex --version`, the model list) before pinning anything.

## 6. Housekeeping done with this plan

- **Notion:**
  - *Codex Reviewer Update v1.0.2* is shelved, and its live task (#71) moves to the new project
    (where #71 is now proposed superseded, below).
  - *Learning from Code Reviews Q3 2026* is closed as delivered. Its still-valid items (reviewer
    toolchain contract → R4 setup scripts; CI read access → R4 gate; acceptance-criteria
    discipline) are carried into this plan.
  - The 11 unnumbered-project "v2 worktree" tasks from 2026-08-05 are superseded and flagged for
    archive.
  - A new project, *Codex Review Modernization*, holds the tasks above, each linked to its issue.
- **Open-issue triage (wp-codex-init)**, aligned with the wp-core design:
  - Keep and do: #101 (real Notion matcher bug in a hook that stays live until cutover; PR #102),
    and #78 (closes with #106).
  - Proposed superseded, for the Admin to close: #103 and #83 (bootstrap carve-out; no hook to
    carve out of once `guard-branch` retires), #94, #95, #79 and #71 (hook features and hook test
    plumbing), #77 and #87 (the reviewer identity and its gh config).
  - Blocked: #86, decided by #107's sandbox re-test on 0.175.
  - Adjusted to the design: #109 (the fix lands in the Codex cloud setup script, gated on
    wolfpackdata/wp-codex-sop-public#62) and #107 (no new hook work).
