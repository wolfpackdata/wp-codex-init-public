# hooks/ — model-neutral guardrails, thin per-model adapters

**Nothing here is installed by cloning this repo.** These scripts are inert until a
`settings.json` (Claude Code) or a `hooks.json` (Codex) names them, and that install is per box:
AKASHA by a session with Ry's go-ahead, MENTAT and STEV by Ry, **one hook at a time**.

The reasoning, the shared event vocabulary, the deliberate asymmetry, and the exact install
commands per OS are in [`docs/08`](../docs/08-hooks-and-event-vocabulary.md). This page is the
operator's half.

## Layout

| Path | |
|---|---|
| `guard-branch.sh` | `PreToolUse` — refuses `git commit` / `git push` targeting `main` or `develop` |
| `gate-notion-identity.sh` | `PreToolUse` — refuses a Notion **write** until the session is recorded as Main |
| `gate-github-identity.sh` | `PreToolUse` — refuses a state-changing `gh` call or `git push` under the wrong identity (ruling C-15.4), **both signs**: see `WP_HOOK_GH_ROLE` below |
| `session-preflight.sh` | `SessionStart` — publishes the session id, prunes stale state, states what is owed. Never refuses. Its GitHub line follows the session's role: see *The preflight's GitHub line* below |
| `record-notion-identity-hook.sh` | `PostToolUse` on `^mcp__.+__notion-fetch$` — on a fetch of `self`, records the identity from the real tool response; opens the Notion gate with no agent-run command (#96). Never blocks |
| `record-notion-identity.sh` | not a hook: the same record made by hand — the Codex path and manual recovery |
| `lib/wp-hook-lib.sh` | shared helpers — JSON scanner, decisions, state, shell-text matching |
| `adapters/claude/settings.hooks.{windows,macos}.json` | the `hooks` stanzas to merge into `~/.claude/settings.json` |
| `tests/run-dry-tests.sh` | runs every script against fixture stdin; installs nothing |

## The contract

Each script reads **one JSON event object on stdin** and answers with its exit code:

| Exit | Meaning |
|---|---|
| `0` | allow. Anything on stdout is informational |
| `2` | refuse. **One line** on stderr saying why, and what to do instead |
| `1` | never used deliberately — "the script broke" must not read as allow *or* refuse |

`2` is Claude Code's blocking code for `PreToolUse`; **any other non-zero there is a
non-blocking error and the tool call proceeds.** Override with `WP_HOOK_DENY_EXIT` for a host
that blocks on something else.

The identity gates **fail closed**: cannot tell → refuse. The branch guard does not — a
directory that is not a work tree has no branch to protect.

## Configuration

All optional; every default is the AKASHA/Wolfpack value.

| Variable | Default | |
|---|---|---|
| `WP_HOOK_DENY_EXIT` | `2` | the host's blocking exit code |
| `WP_HOOK_STATE_DIR` | `$HOME/.wolfpack/hook-state` | per-session state. Deliberately **not** under `~/.claude` or `~/.codex` — it belongs to the shared layer, not to either host |
| `WP_HOOK_PROTECTED_BRANCHES` | `main develop` | branch guard |
| `WP_HOOK_NOTION_MAIN_ID` | Main's user id | Notion gate |
| `WP_HOOK_NOTION_MAIN_EMAIL` | `main@wolfstrategyllc.com` | recorder |
| `WP_HOOK_HOST` | `claude` | which host is running the hook — `claude` or `codex`. Read only by the Notion gate's wrong-identity denial and the recorder's not-Main message, to name the **host's** re-authorisation command (`claude mcp login notion --no-browser` vs `codex mcp logout notion` + `codex mcp login notion`); any other value names both. The decision is host-neutral, the recovery is not (#68). The Claude adapters leave it unset; wp-codex-sop's Codex adapter sets `codex` |
| `WP_HOOK_GH_ROLE` | `implementer` | which side of C-15.4 this session is on. `implementer` — the login must **not** be the reviewer; `reviewer` — it must **be** the reviewer, an **inherited** `GH_CONFIG_DIR` is expected rather than suspicious (the review profile sets it), and `git push` is refused outright. In both roles a credential variable the **command itself** sets is refused: the credential that was checked has to be the credential that acts. Anything else refuses rather than guessing |
| `WP_HOOK_GH_EXPECTED_LOGIN` | `ryan-wolfpack` | the human's GitHub login on this box |
| `WP_HOOK_GH_REVIEWER_LOGIN` | `main-wolfpack` | the AI Reviewer's login |
| `WP_HOOK_GH_PROBE_CONFIG_DIR` | unset | reviewer role only: run the login probe with this `GH_CONFIG_DIR`, set **per command with `env`** and never exported |
| `WP_HOOK_GH_LOGIN_TTL` | `900` | seconds the login probe is cached per session |
| `WP_HOOK_SELFTEST` + `WP_HOOK_GH_LOGIN_CMD` | unset | test seam for the login probe. **The stub is honoured only under `WP_HOOK_SELFTEST=1`, which the installed adapters never set** — a guardrail whose stub is reachable in production is not a guardrail |

## The preflight's GitHub line

Rule C-15.4 holds the two roles to opposite rules, so `session-preflight.sh` states the rule for
**this** session's role (#73). The role comes from `wp_hook_gh_role` in `lib/wp-hook-lib.sh`,
which checks the same signals, in the same order, as wp-codex-sop's gate adapter:
`WP_HOOK_GH_ROLE`, then `--role`, then `GH_CONFIG_DIR` naming the reviewer's config directory,
then an event `cwd` inside `.code-review-runs/`.

| Role | What the session is told |
|---|---|
| `implementer` | the original line, byte for byte: writes are refused unless the login is the human and all three credential variables are unset |
| `reviewer` | writes go out as `main-wolfpack` through the reviewer's `GH_CONFIG_DIR`. Submitting the review verdict, and removing `needs-ai-review` on APPROVE, is expected. `git push` is refused |
| `unknown` | both ends, stated accurately, so that neither role is misled |

The gate never works out a role for itself: it defaults to `implementer`, and an adapter tells it
otherwise. The preflight has a third answer, `unknown`, because a message can state both rules
where a gate must enforce one. **The Claude adapters pass `--role implementer`**, so Claude Code's
output does not change. A `~/.claude/settings.json` merged before #73 lacks the flag and gets the
`unknown` text until the stanza is merged again. That text is accurate, just longer.

## Opening the Notion gate in a session

The gate cannot call Notion itself — the connector's token is age-encrypted and unreadable from
a shell — so it requires the SOP rule A6 preflight to have been run and its **raw output**
recorded.

**On Claude Code, just fetch `self`.** The `PostToolUse` hook `record-notion-identity-hook.sh`
reads the fetch's real response and records it for the session, and tells the session what it
recorded. Nothing else to run (#96).

**Whatever server name Notion is loaded under.** The adapters' matchers are
`^mcp__(notion__|.+__notion-)` for the gate and `^mcp__.+__notion-fetch$` for the recorder, so
they key on the `notion-*` tool name and not the server name (#101). The same connector arrives
as `mcp__notion__…` (a local server), `mcp__claude_ai_Notion__…` (the claude.ai connector, as on
STEV) or `mcp__<uuid>__…` (the desktop app), and Claude Code filters on the matcher before it
runs a script: a matcher that missed one of those switched both hooks off for it, so Notion
writes went ungated and fetching `self` recorded nothing. After pulling a change to the
matchers, re-merge the adapter into `~/.claude/settings.json`.

**On Codex, or as a fallback,** record it by hand. The `SessionStart` hook prints the session id
and this instruction:

```bash
# 1. fetch the Notion id `self`, and keep the raw output
# 2. record it:
bash hooks/record-notion-identity.sh --session <session_id> < self-output.json
```

Exit `0` — verified as Main, the gate opens for that session. Exit `3` — not Main: the identity
is recorded anyway, so the refusal can name who the session is actually bound to instead of
saying "unverified".

## Dry test

```bash
bash hooks/tests/run-dry-tests.sh    # 97 cases, ~15s, exits non-zero if any fail
```

Self-contained: a temporary state dir, throwaway git repositories, and the credential variables
set **per command with `env`** — never exported into your shell. Four cases are live: they ask
the real `gh` who you are, once as yourself and once through the reviewer's config directory,
which is what proves the C-15.4 gate refuses in **both** directions rather than only the one it
was written facing.
