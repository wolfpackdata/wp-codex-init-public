#!/usr/bin/env bash
# record-notion-identity.sh — record the result of the Notion identity preflight for a session.
#
# NOT a hook: a helper run once, after fetching the Notion id `self`, to satisfy
# gate-notion-identity.sh. On Claude Code the PostToolUse hook record-notion-identity-hook.sh
# records the same result from the real tool response, so a session never runs this (#96); it
# stays for Codex, whose hook surface has no MCP PostToolUse, and for manual recovery.
# It takes the raw `self` output on stdin (or --file) and looks for Main's user id AND Main's
# email in it — the agent asserts nothing, it pastes the evidence.
#
#   fetch self  ->  pipe the output here  ->  the gate opens for this session
#
#   usage: record-notion-identity.sh [--session ID] [--file PATH]
#          --session  defaults to the id recorded by the SessionStart hook
#
# Exit 0 when the payload is Main's. Exit 3 when it is not: the identity is recorded anyway, so
# the gate can name what the session is actually bound to instead of saying "unverified".
set -uf

WP_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/wp-hook-lib.sh
. "$WP_HOOK_DIR/lib/wp-hook-lib.sh"

session=""
file=""
while [ $# -gt 0 ]; do
  case "$1" in
    --session) session="${2-}"; shift 2 ;;
    --file)    file="${2-}"; shift 2 ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) printf 'record-notion-identity: unknown argument: %s\n' "$1" >&2; exit 64 ;;
  esac
done

if [ -z "$session" ]; then
  pointer="$(wp_state_dir)/current-session"
  if [ -f "$pointer" ]; then session="$(head -n 1 "$pointer")"; fi
fi
if [ -z "$session" ]; then
  printf 'record-notion-identity: no session id (pass --session; the SessionStart hook prints it)\n' >&2
  exit 64
fi

if [ -n "$file" ]; then payload="$(cat "$file")"; else payload="$(cat)"; fi

# The containment check and the state-file format live in the shared library, so this manual
# recorder and the PostToolUse hook (record-notion-identity-hook.sh) cannot drift (#96).
recorded="$(wp_notion_record "$session" "$payload")"; rc=$?

if [ "$rc" = "0" ]; then
  printf 'record-notion-identity: session %s verified as Main (%s)
' "$session" "$(wp_notion_main_email)"
  exit 0
fi
if [ "$rc" != "3" ]; then
  printf 'record-notion-identity: could not write the identity state for session %s under %s
'     "$session" "$(wp_state_dir)/notion-identity" >&2
  exit 1
fi

# Not Main. The recovery names the HOST's CLI (WP_HOOK_HOST; see wp_hook_notion_recovery), not
# Claude's unconditionally — the same sentence the gate prints, from the same function (#68).
printf 'record-notion-identity: session %s is NOT Main — recorded as %s. Do not write to Notion. %s, then re-run this.
'   "$session" "$recorded" "$(wp_hook_notion_recovery)" >&2
exit 3
