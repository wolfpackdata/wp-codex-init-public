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
#   raw `self` output recorded: on Claude Code by the PostToolUse hook
#   record-notion-identity-hook.sh, from the real tool response (#96); on Codex and in manual
#   recovery by record-notion-identity.sh. That makes the preflight a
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

MAIN_ID="$(wp_notion_main_id)"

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

# How the session records its identity, per host (#96). On Claude Code a PostToolUse hook
# (record-notion-identity-hook.sh) records the `self` fetch from the real tool response, so the
# instruction is only "fetch self" and the manual pipe is named as the fallback. Codex has no
# MCP PostToolUse and keeps the manual recorder as its primary path.
case "$(wp_hook_host)" in
  claude)
    how="Run \`fetch\` on the id \`self\`; the hook records it (fallback only if this refusal repeats: pipe that output to hooks/record-notion-identity.sh --session ${session:-<session_id>})"
    rerecord="then fetch \`self\` again; the hook re-records it" ;;
  *)
    how="Run \`fetch\` on the id \`self\`, then pipe that output to hooks/record-notion-identity.sh --session ${session:-<session_id>}"
    rerecord="then re-record" ;;
esac

if [ -z "$session" ]; then
  wp_deny "Notion write refused: the event carries no session id, so this hook cannot tell whether the identity preflight ran. $how."
fi

state_file="$(wp_state_dir)/notion-identity/$session"

if [ ! -f "$state_file" ]; then
  wp_deny "Notion write refused ($tool): this session has not verified its Notion identity. $how (Wolfpack Notion SOP rule A6)."
fi

recorded="$(head -n 1 "$state_file" 2>/dev/null || true)"
if [ "$recorded" != "$MAIN_ID" ]; then
  # The recovery names the HOST's CLI. Telling a Codex session to re-authorise the Claude CLI
  # leaves Codex bound to the wrong identity, so the next write is refused again and the
  # message meant to unblock the user cannot (#68).
  wp_deny "Notion write refused ($tool): this session is bound to Notion user '$recorded', not Main ($MAIN_ID). $(wp_hook_notion_recovery), $rerecord."
fi

wp_allow
