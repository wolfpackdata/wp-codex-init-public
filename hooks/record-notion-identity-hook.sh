#!/usr/bin/env bash
# record-notion-identity-hook.sh — PostToolUse: record the Notion identity preflight from the
# real `self` tool response, so no agent-run shell command is needed to open the Notion gate.
#
# Bound to PostToolUse with matcher ^mcp__.+__notion-fetch$ (Claude adapters), so a fetch
# through any Notion server name -- local `notion`, the claude.ai connector, a desktop UUID -- records (#101).
#
# Why it exists (#96): the gate's precondition used to be a manual step — the agent piped its
# own `self` output into record-notion-identity.sh. Auto mode's safety classifier blocks that,
# reasonably: it reads as an agent writing the pass that opens a security gate on itself. Here
# the payload comes from the host's tool_response, not from the agent, so there is nothing to
# self-attest.
#
# What it does:
#   * acts only on a fetch whose tool_input.id is `self` (case-insensitive); every other fetch
#     exits 0 at once and writes nothing;
#   * applies the SAME containment check as the recorder (wp_notion_payload_is_main, shared in
#     lib/wp-hook-lib.sh) to the ROOT-level tool_response only — never to tool_input, which the
#     agent controls — and writes the same state file in the same format (wp_notion_record);
#   * returns additionalContext saying what it recorded. On a non-Main identity that names the
#     identity and the recovery, so the session stops before the gate has to deny.
#
# Fails OPEN on recording, never on writing: every path exits 0 and nothing here can block the
# fetch. A hook error records nothing (or records a non-Main value), so the gate — which fails
# CLOSED — keeps refusing writes. Nothing this script can do wrong opens the gate.
#
# record-notion-identity.sh stays the fallback for Codex (no MCP PostToolUse) and for recovery.
set -uf
trap 'exit 0' EXIT

WP_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/wp-hook-lib.sh
. "$WP_HOOK_DIR/lib/wp-hook-lib.sh"

# emit MESSAGE — hand MESSAGE to the session as PostToolUse additionalContext, then stop.
emit() {
  local msg
  msg="$(printf 'wp-hooks: %s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\r\n\t' '   ')"
  printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s"}}\n' "$msg"
  exit 0
}

wp_hook_read_input

tool="$(wp_hook_tool_name || true)"
case "$tool" in
  *notion*fetch*) ;;
  *) exit 0 ;;
esac

# Is this a fetch of `self`? Read tool_input as a root key, then its id.
tool_input="$(wp_json_top tool_input || true)"
fetched_id="$(WP_HOOK_INPUT="$tool_input" wp_json_str id 2>/dev/null || true)"
fetched_id="$(wp_lower "$fetched_id" | tr -d ' \t\r\n')"
[ "$fetched_id" = "self" ] || exit 0

FALLBACK='If the gate still refuses, pipe the self output to hooks/record-notion-identity.sh --session <session_id> by hand.'

session="$(wp_hook_session_id || true)"   # root-only, the same helper the gate reads (#97 review)
if [ -z "$session" ]; then
  emit "Notion identity NOT recorded: the PostToolUse event carries no session id, so this hook cannot tell the gate which session verified. Notion writes stay refused. $FALLBACK"
fi

response="$(wp_json_top tool_response || wp_json_top toolResponse || wp_json_top tool_output || true)"
case "$response" in
  ""|null|'""'|'[]'|'{}')
    emit "Notion identity NOT recorded for session $session: the fetch of self returned no response to check. Notion writes stay refused. Fetch self again; $FALLBACK" ;;
esac

recorded="$(wp_notion_record "$session" "$response")"; rc=$?
case "$rc" in
  0) emit "Notion identity verified from the fetch of self and recorded for session $session: Main ($(wp_notion_main_email)). Notion writes are open; do not run record-notion-identity.sh." ;;
  3) emit "Notion identity for session $session is NOT Main: the fetch of self is bound to '$recorded', and that is recorded. Do not write to Notion. $(wp_hook_notion_recovery), then fetch self again." ;;
  *) emit "Notion identity NOT recorded for session $session: the state directory $(wp_state_dir)/notion-identity could not be written. Notion writes stay refused. $FALLBACK" ;;
esac
