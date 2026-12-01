#!/usr/bin/env bash
# record-notion-identity.sh — record the result of the Notion identity preflight for a session.
#
# NOT a hook: a helper the session runs once, after fetching the Notion id `self`, to satisfy
# gate-notion-identity.sh. It takes the raw `self` output on stdin (or --file) and looks for
# Main's user id AND Main's email in it — the agent asserts nothing, it pastes the evidence.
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

MAIN_ID="${WP_HOOK_NOTION_MAIN_ID:-39cd872b-594c-817a-8412-00023f0d7dc8}"
MAIN_EMAIL="${WP_HOOK_NOTION_MAIN_EMAIL:-main@wolfstrategyllc.com}"

session=""
file=""
while [ $# -gt 0 ]; do
  case "$1" in
    --session) session="${2-}"; shift 2 ;;
    --file)    file="${2-}"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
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

dir="$(wp_state_dir)/notion-identity"
mkdir -p "$dir"
out="$dir/$session"

# Containment tested with `case`, not `grep -q`: on MSYS a `grep -q` that stops reading mid-pipe
# aborts the writer, and this check answered "not Main" for a payload that plainly was
# (measured on AKASHA, 2026-09-03). A pure-bash test cannot fail that way.
payload_lc="$(wp_lower "$payload")"
main_email_lc="$(wp_lower "$MAIN_EMAIL")"
is_main=0
case "$payload" in *"$MAIN_ID"*) case "$payload_lc" in *"$main_email_lc"*) is_main=1 ;; esac ;; esac

if [ "$is_main" = "1" ]; then
  printf '%s\n' "$MAIN_ID" > "$out"
  printf 'record-notion-identity: session %s verified as Main (%s)\n' "$session" "$MAIN_EMAIL"
  exit 0
fi

# Not Main. Name whoever it is, so the refusal is actionable rather than mysterious.
# `awk NR==1` rather than `| head -1`, for the same reason as above.
other="$(printf '%s' "$payload" | grep -Eio '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' | awk 'NR==1{print}')"
if [ -z "$other" ]; then
  other="$(printf '%s' "$payload" | grep -Eio '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | awk 'NR==1{print}')"
fi
[ -n "$other" ] || other="unrecognised-self-payload"

printf '%s\n' "$other" > "$out"
# The recovery names the HOST's CLI (WP_HOOK_HOST; see wp_hook_notion_recovery), not Claude's
# unconditionally — the same sentence the gate prints, from the same function (#68).
printf 'record-notion-identity: session %s is NOT Main — recorded as %s. Do not write to Notion. %s, then re-run this.\n' \
  "$session" "$other" "$(wp_hook_notion_recovery)" >&2
exit 3
