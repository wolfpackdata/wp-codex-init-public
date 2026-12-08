#!/usr/bin/env bash
# session-preflight.sh — SessionStart: publish the session id, prune stale state, and say what
# this session still owes before it may write.
#
# Never refuses anything. SessionStart is not a gate — it is the one moment a script and the
# session can agree on an identifier, and both identity gates need one:
#   * gate-notion-identity.sh keys its verification on the session id;
#   * record-notion-identity.sh (the Codex and manual-recovery path) has to be told which
#     session it is recording for, and the agent has no other way to learn its own id. On Claude
#     Code the PostToolUse hook reads the id from its own event instead (#96).
# Claude Code adds a SessionStart hook's stdout to the session's context, so printing the id is
# what closes that loop.
#
# The GitHub line depends on the session's role (ruling C-15.4), because the two roles are held
# to opposite rules. It used to state only the implementer's rule, in every session. The AI
# Reviewer read it, believed its own verdict was refused, and never posted (#73). The role comes
# from wp_hook_gh_role: WP_HOOK_GH_ROLE, then --role, then inference.
#   implementer  the human's login, all three credential variables unset
#   reviewer     main-wolfpack through the reviewer's GH_CONFIG_DIR; posting the verdict is its
#                job; never pushes
#   unknown      both ends, stated so that neither role is misled
# Claude Code is always an implementer, and its adapter says so with --role implementer.
#
#   --role implementer|reviewer   optional; WP_HOOK_GH_ROLE wins over it
#
#   always exit 0 — a preflight that can block a session start is a preflight that gets removed
set -uf

WP_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/wp-hook-lib.sh
. "$WP_HOOK_DIR/lib/wp-hook-lib.sh"

role_arg=""
while [ $# -gt 0 ]; do
  case "$1" in
    --role) role_arg="${2-}"; shift; [ $# -gt 0 ] && shift ;;
    --role=*) role_arg="${1#--role=}"; shift ;;
    *) shift ;;
  esac
done

HUMAN_LOGIN="${WP_HOOK_GH_EXPECTED_LOGIN:-ryan-wolfpack}"
REVIEWER_LOGIN="${WP_HOOK_GH_REVIEWER_LOGIN:-main-wolfpack}"

wp_hook_read_input
role="$(wp_hook_gh_role "$role_arg")"

session="$(wp_hook_session_id || true)"
state="$(wp_state_dir)"
mkdir -p "$state/notion-identity" "$state/gh-login" 2>/dev/null || true

# Prune state older than a day. Session ids are never reused, so old files are only clutter —
# but clutter that holds a stale "verified" flag is worse than clutter, so it is swept.
find "$state/notion-identity" "$state/gh-login" -type f -mtime +1 -exec rm -f {} + 2>/dev/null || true

if [ -n "$session" ]; then
  printf '%s\n' "$session" > "$state/current-session" 2>/dev/null || true
  printf 'Wolfpack hooks are active in this session (session_id: %s).\n' "$session"
  # On Claude Code the PostToolUse hook records the `self` fetch itself, so the manual pipe is
  # only the fallback (#96). Codex has no MCP PostToolUse, so it keeps the manual recorder.
  case "$(wp_hook_host)" in
    claude)
      printf -- '- Notion writes are refused until the identity preflight is recorded: fetch the Notion id `self`; the hook records it. Fallback only if a write is still refused: pipe that output to `bash "%s/record-notion-identity.sh" --session %s`.\n' \
        "$WP_HOOK_DIR" "$session" ;;
    *)
      printf -- '- Notion writes are refused until the identity preflight is recorded: fetch the Notion id `self`, then pipe that output to `bash "%s/record-notion-identity.sh" --session %s`.\n' \
        "$WP_HOOK_DIR" "$session" ;;
  esac
else
  printf 'Wolfpack hooks are active in this session (no session id in the event payload).\n'
fi
case "$role" in
  implementer)
    printf -- '- State-changing `gh` calls and `git push` are refused unless `gh api user --jq .login` is the human and GH_TOKEN / GITHUB_TOKEN / GH_CONFIG_DIR are all unset.\n'
    ;;
  reviewer)
    printf -- '- This session is the AI Reviewer (C-15.4). State-changing `gh` calls go out as `%s` through the reviewer'"'"'s GH_CONFIG_DIR (`~/.codex/gh-reviewer`). They are refused under any other login, when GH_TOKEN or GITHUB_TOKEN is set, or when the command sets GH_CONFIG_DIR itself. Submitting your review verdict is expected and allowed, and so is removing `needs-ai-review` on APPROVE. `git push` is refused.\n' \
      "$REVIEWER_LOGIN"
    ;;
  *)
    printf -- '- State-changing `gh` calls and `git push` are checked against this session'"'"'s GitHub role (C-15.4), which this preflight could not determine. An implementer (Claude Code, or Codex under any profile except `review`) must be `%s` in `gh api user --jq .login`, with GH_TOKEN / GITHUB_TOKEN / GH_CONFIG_DIR all unset. The AI Reviewer (Codex under `-p review`) posts as `%s` through the reviewer'"'"'s GH_CONFIG_DIR, is expected to submit its review verdict and to remove `needs-ai-review` on APPROVE, and never pushes.\n' \
      "$HUMAN_LOGIN" "$REVIEWER_LOGIN"
    ;;
esac
printf -- '- Commits and pushes to `main` and `develop` are refused: branch, PR, squash-merge.\n'

exit 0
