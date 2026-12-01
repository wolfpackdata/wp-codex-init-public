#!/usr/bin/env bash
# gate-notion-identity.sh — refuse a Notion WRITE until this session has proved it is Main.
#
# Model-neutral: reads one hook event object on stdin, decides, and says why in one line.
# Bound to PreToolUse on the Notion MCP tools.
#
# Why it exists: both models act in Notion as Main (main@wolfstrategyllc.com,
# 39cd872b-594c-817a-8412-00023f0d7dc8). A re-authorisation performed while the default browser
# is signed in as ryan@ silently rebinds the connector to Ryan and *looks like it succeeded* —
# it did exactly that to Codex on 2026-08-28. Nothing in the tool call reveals which identity is
# bound, so the SOP's rule A6 preflight (`fetch self` before the first write) is the only
# detector, and today it is an instruction: it holds exactly as well as model compliance.
#
# What this hook can and cannot do — stated plainly, because the difference matters:
#   It CANNOT call Notion itself. The connector's OAuth token is age-encrypted and unreadable
#   from outside the host, so there is no independent oracle available to a shell script.
#   It CAN refuse to let the session write until the preflight has actually been run and its
#   raw `self` output recorded (record-notion-identity.sh). That makes the preflight a
#   PRECONDITION instead of a habit: a forgotten check now blocks, and the recorder rejects a
#   `self` output that is not Main's.
#   It is therefore a FORCING FUNCTION, not a proof of provenance: a session determined to
#   fabricate a `self` payload could satisfy it. The failure it is built for is the one that
#   actually happened — a silent rebinding nobody thought to re-check — not an adversary.
#
#   allow  exit 0
#   refuse exit 2 (WP_HOOK_DENY_EXIT), one line on stderr
#
# Config:
#   WP_HOOK_NOTION_MAIN_ID  expected Notion user id (default: Main's)
#   WP_HOOK_STATE_DIR       where the recorded identity lives
#   WP_HOOK_HOST            which host is running this hook — `claude` (default) or `codex`.
#                           Only the wrong-identity denial reads it, to name the recovery
#                           command for the CLI that is actually bound to the wrong identity
#                           (wp-codex-init #68, from wp-codex-sop #35). The decision itself
#                           is host-neutral; the recovery is not.
set -uf

WP_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/wp-hook-lib.sh
. "$WP_HOOK_DIR/lib/wp-hook-lib.sh"

MAIN_ID="${WP_HOOK_NOTION_MAIN_ID:-39cd872b-594c-817a-8412-00023f0d7dc8}"

wp_hook_read_input

tool="$(wp_hook_tool_name || true)"

# Only Notion MCP tools are in scope. Tool names arrive as mcp__<server>__<tool>; the server
# segment is matched loosely so a renamed connector still gates.
case "$tool" in
  *notion*) ;;
  *) wp_allow ;;
esac

# Read vs write. An allow-list of reads, so an unrecognised tool — a new one, a renamed one —
# is treated as a write and gated. Fail closed: the cost of gating a read is one recorded
# preflight; the cost of missing a write is a mis-attributed page nobody can repair, because
# `Created by` is not editable after the fact.
case "$tool" in
  *fetch*|*search*|*get-comments*|*get_comments*|*query-*|*query_*|*list-*|*list_*|\
  *get-users*|*get_users*|*get-teams*|*get_teams*|*get-async-task*|*get_async_task*|\
  *get-session-status*|*read-session-event*|*download-attachment*|*next-steps*)
    wp_allow ;;
esac

session="$(wp_hook_session_id || true)"
if [ -z "$session" ]; then
  wp_deny "Notion write refused: the event carries no session id, so this hook cannot tell whether the identity preflight ran. Verify with \`fetch self\` and record it (hooks/record-notion-identity.sh)."
fi

state_file="$(wp_state_dir)/notion-identity/$session"

if [ ! -f "$state_file" ]; then
  wp_deny "Notion write refused ($tool): this session has not verified its Notion identity. Run \`fetch\` on the id \`self\`, then pipe that output to hooks/record-notion-identity.sh --session $session (Wolfpack Notion SOP rule A6)."
fi

recorded="$(head -n 1 "$state_file" 2>/dev/null || true)"
if [ "$recorded" != "$MAIN_ID" ]; then
  # The recovery names the HOST's CLI. Telling a Codex session to re-authorise the Claude CLI
  # leaves Codex bound to the wrong identity, so the next write is refused again and the
  # message meant to unblock the user cannot (#68).
  wp_deny "Notion write refused ($tool): this session is bound to Notion user '$recorded', not Main ($MAIN_ID). $(wp_hook_notion_recovery), then re-record."
fi

wp_allow
