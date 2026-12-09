#!/usr/bin/env bash
# run-dry-tests.sh — exercise every hook script against fixture stdin. Installs nothing.
#
# Runs each script exactly as a host would — one JSON event on stdin — and asserts the exit
# code: 0 allow, 2 refuse. Every refusal line is printed, because the message is half the
# deliverable: a guardrail that refuses without saying what to do instead gets switched off.
#
# Self-contained and side-effect-free:
#   * state goes to a temporary WP_HOOK_STATE_DIR, removed on exit;
#   * the branch-guard cases run against throwaway repositories created here;
#   * GH_TOKEN / GITHUB_TOKEN / GH_CONFIG_DIR are set per-command with `env`, NEVER exported
#     into the caller's shell;
#   * the one live case asks the real `gh` who you are — that is the point of it.
#
# Exit 0 when every case behaves as expected, 1 otherwise.
set -uf

HOOKS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIX="$HOOKS/tests/fixtures"

TMP="$(mktemp -d 2>/dev/null || mktemp -d -t wphooks)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

export WP_HOOK_STATE_DIR="$TMP/state"
mkdir -p "$WP_HOOK_STATE_DIR/notion-identity"

MAIN_ID="39cd872b-594c-817a-8412-00023f0d7dc8"
SESSION="dry-test-session"
NOTION_STATE="$WP_HOOK_STATE_DIR/notion-identity/$SESSION"

pass=0
fail=0

expect() {
  local want="$1" name="$2"; shift 2
  local err rc
  err="$("$@" 2>&1 >/dev/null)"; rc=$?
  local want_rc=0
  [ "$want" = "refuse" ] && want_rc=2
  if [ "$rc" -eq "$want_rc" ]; then
    pass=$((pass + 1))
    printf 'PASS  %-58s want=%-6s rc=%s\n' "$name" "$want" "$rc"
  else
    fail=$((fail + 1))
    printf 'FAIL  %-58s want=%-6s rc=%s\n' "$name" "$want" "$rc"
  fi
  [ -n "$err" ] && printf '      | %s\n' "$err"
  return 0
}

# expect_says WANT NAME MUST MUST_NOT -- COMMAND...: like expect, and additionally the stderr
# must contain MUST and must not contain MUST_NOT (fixed strings). For the messages whose
# wording is the deliverable — a refusal that names the wrong recovery command is a refusal
# the user cannot act on (#68).
expect_says() {
  local want="$1" name="$2" must="$3" must_not="$4"; shift 4
  [ "$1" = "--" ] && shift
  local err rc want_rc=0 ok=1
  err="$("$@" 2>&1 >/dev/null)"; rc=$?
  [ "$want" = "refuse" ] && want_rc=2
  [ "$rc" -eq "$want_rc" ] || ok=0
  printf '%s' "$err" | grep -qF -- "$must" || ok=0
  if [ -n "$must_not" ] && printf '%s' "$err" | grep -qF -- "$must_not"; then ok=0; fi
  if [ "$ok" -eq 1 ]; then
    pass=$((pass + 1))
    printf 'PASS  %-58s want=%-6s rc=%s says=[%s]\n' "$name" "$want" "$rc" "$must"
  else
    fail=$((fail + 1))
    printf 'FAIL  %-58s want=%-6s rc=%s must=[%s] must-not=[%s]\n' "$name" "$want" "$rc" "$must" "$must_not"
  fi
  [ -n "$err" ] && printf '      | %s\n' "$err"
  return 0
}

json_escape() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }

ev_bash() { # ev_bash COMMAND CWD [TOOL]
  printf '{"session_id":"%s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"command":"%s","description":"dry test"}}\n' \
    "$SESSION" "$(json_escape "$2")" "${3:-Bash}" "$(json_escape "$1")"
}

section() { printf '\n== %s ==\n' "$1"; }

# --------------------------------------------------------------------------- branch guard

GUARD="$HOOKS/guard-branch.sh"
repo_dev="$TMP/repo-develop"; repo_main="$TMP/repo-main"; repo_feat="$TMP/repo-feature"
for r in "$repo_dev" "$repo_main" "$repo_feat"; do git init -q "$r"; done
git -C "$repo_dev"  symbolic-ref HEAD refs/heads/develop
git -C "$repo_main" symbolic-ref HEAD refs/heads/main
git -C "$repo_feat" symbolic-ref HEAD refs/heads/feat/51-claude-hooks

section "branch guard (guard-branch.sh)"
expect refuse "commit on develop"                 bash "$GUARD" <<< "$(ev_bash 'git commit -m "docs: x"' "$repo_dev")"
expect refuse "commit on main"                    bash "$GUARD" <<< "$(ev_bash 'git commit -m "docs: x"' "$repo_main")"
expect allow  "commit on feat/51-claude-hooks"    bash "$GUARD" <<< "$(ev_bash 'git commit -m "docs: x"' "$repo_feat")"
expect refuse "commit on develop, chained"        bash "$GUARD" <<< "$(ev_bash 'git add -A && git commit -m "docs: x"' "$repo_dev")"
expect refuse "push with no refspec while on develop" bash "$GUARD" <<< "$(ev_bash 'git push' "$repo_dev")"
expect refuse "push origin develop from a feature branch" bash "$GUARD" <<< "$(ev_bash 'git push origin develop' "$repo_feat")"
expect refuse "push origin HEAD:main"             bash "$GUARD" <<< "$(ev_bash 'git push origin HEAD:main' "$repo_feat")"
expect refuse "push --delete origin develop"      bash "$GUARD" <<< "$(ev_bash 'git push --delete origin develop' "$repo_feat")"
expect refuse "push --all"                        bash "$GUARD" <<< "$(ev_bash 'git push --all origin' "$repo_feat")"
expect allow  "push -u origin feat/51-claude-hooks" bash "$GUARD" <<< "$(ev_bash 'git push -u origin feat/51-claude-hooks' "$repo_feat")"
expect allow  "git status on develop"             bash "$GUARD" <<< "$(ev_bash 'git status --short' "$repo_dev")"
expect allow  "a command that merely mentions develop" bash "$GUARD" <<< "$(ev_bash 'grep -rn develop docs/' "$repo_dev")"

# PR52-002: a quoted path with spaces must not shift the apparent subcommand
mkdir -p "$TMP/repo with spaces"
git init -q "$TMP/repo with spaces"
git -C "$TMP/repo with spaces" symbolic-ref HEAD refs/heads/develop
expect refuse "commit via git -C \"path with spaces\" on develop" \
  bash "$GUARD" <<< "$(ev_bash "git -C \"$TMP/repo with spaces\" commit -m x" "$repo_feat")"
expect allow  "commit via git -C \"path with spaces\" on a feature branch" \
  bash "$GUARD" <<< "$(ev_bash "git -C \"$repo_feat\" commit -m x" "$repo_dev")"

# PR52-003: an earlier segment's `git -C` must not scope the next segment
expect refuse "git -C <feature> status; git commit  (event cwd on develop)" \
  bash "$GUARD" <<< "$(ev_bash "git -C $repo_feat status --short; git commit -m x" "$repo_dev")"

# PR52-002, re-review: a backslash is a path separator, not an escape to be swallowed.
# Windows-only: these shapes cannot occur on macOS, and cygpath is how the native form is built.
if command -v cygpath >/dev/null 2>&1; then
  win_dev="$(cygpath -w "$TMP/repo with spaces")"
  win_feat="$(cygpath -w "$repo_feat")"
  expect refuse "PowerShell: git -C \"C:\\...\\repo with spaces\" commit on develop" \
    bash "$GUARD" <<< "$(ev_bash "git -C \"$win_dev\" commit -m x" "$repo_feat" PowerShell)"
  expect refuse "Bash: git -C \"C:\\...\\repo with spaces\" commit on develop" \
    bash "$GUARD" <<< "$(ev_bash "git -C \"$win_dev\" commit -m x" "$repo_feat")"
  expect allow  "PowerShell: the same native path on a feature branch" \
    bash "$GUARD" <<< "$(ev_bash "git -C \"$win_feat\" commit -m x" "$repo_dev" PowerShell)"
  expect refuse "unquoted native Windows path (no spaces) on develop" \
    bash "$GUARD" <<< "$(ev_bash "git -C $(cygpath -w "$repo_dev") commit -m x" "$repo_feat")"
else
  printf 'SKIP  %-58s (no cygpath: not a Windows box)\n' "native Windows path cases"
fi

# POSIX backslash-escaped spaces must still join into one token
expect refuse "POSIX: git -C /path/with\\ escaped\\ spaces commit on develop" \
  bash "$GUARD" <<< "$(ev_bash "git -C $(printf '%s' "$TMP/repo with spaces" | sed 's/ /\\ /g') commit -m x" "$repo_feat")"

# the safety net, and its false-positive guard
expect refuse "an unparseable git commit (xargs git commit)" \
  bash "$GUARD" <<< "$(ev_bash 'xargs git commit -m x' "$repo_dev")"
expect allow  "a quoted string that only looks like a push" \
  bash "$GUARD" <<< "$(ev_bash 'echo "git push origin develop"' "$repo_dev")"

# --------------------------------------------------------------------------- notion gate

NGATE="$HOOKS/gate-notion-identity.sh"
section "Notion identity gate (gate-notion-identity.sh)"

rm -f "$NOTION_STATE"
expect refuse "write, identity never verified"    bash "$NGATE" < "$FIX/notion-write.json"
expect refuse "comment, identity never verified"  bash "$NGATE" < "$FIX/notion-comment.json"
expect allow  "read (fetch self), unverified"     bash "$NGATE" < "$FIX/notion-read.json"

printf 'ryan@wolfstrategyllc.com\n' > "$NOTION_STATE"
expect refuse "write, session bound to ryan@"     bash "$NGATE" < "$FIX/notion-write.json"

# #68: the recovery in that refusal names the HOST's CLI. Both hosts, both directions -- the
# right command present AND the other host's absent -- because a message that names both
# would pass a one-sided check while still sending a Codex user to the Claude CLI.
CLAUDE_FIX='claude mcp login notion --no-browser'
CODEX_FIX='codex mcp logout notion'
expect_says refuse "…names the Claude recovery when WP_HOOK_HOST is unset" "$CLAUDE_FIX" "$CODEX_FIX" -- \
  env -u WP_HOOK_HOST bash "$NGATE" < "$FIX/notion-write.json"
expect_says refuse "…names the Claude recovery under WP_HOOK_HOST=claude" "$CLAUDE_FIX" "$CODEX_FIX" -- \
  env WP_HOOK_HOST=claude bash "$NGATE" < "$FIX/notion-write.json"
expect_says refuse "…names the Codex recovery under WP_HOOK_HOST=codex" "$CODEX_FIX" "$CLAUDE_FIX" -- \
  env WP_HOOK_HOST=codex bash "$NGATE" < "$FIX/notion-write.json"
expect_says refuse "…names both under an unknown WP_HOOK_HOST" "$CODEX_FIX" "" -- \
  env WP_HOOK_HOST=other bash "$NGATE" < "$FIX/notion-write.json"

printf '%s\n' "$MAIN_ID" > "$NOTION_STATE"
expect allow  "write, session verified as Main"   bash "$NGATE" < "$FIX/notion-write.json"

section "preflight recorder (record-notion-identity.sh) round trip"
rm -f "$NOTION_STATE"
cat > "$TMP/self-main.json" <<'SELF'
{"metadata":{"type":"self"},"self":{"workspace":{"id":"c9dc70e5-c7b4-817e-bdd5-000385b9c5df","name":"Ryan Universe"},
"user":{"type":"person","id":"39cd872b-594c-817a-8412-00023f0d7dc8","name":"Main","email":"main@wolfstrategyllc.com"}}}
SELF
cat > "$TMP/self-ryan.json" <<'SELF'
{"metadata":{"type":"self"},"self":{"workspace":{"id":"c9dc70e5-c7b4-817e-bdd5-000385b9c5df","name":"Ryan Universe"},
"user":{"type":"person","id":"255d872b-594c-8138-bcae-000259c16f42","name":"Ryan","email":"ryan@wolfstrategyllc.com"}}}
SELF

if bash "$HOOKS/record-notion-identity.sh" --session "$SESSION" --file "$TMP/self-ryan.json" >/dev/null 2>&1; then
  fail=$((fail + 1)); printf 'FAIL  %-58s recorder accepted a non-Main self payload\n' "recorder rejects ryan@"
else
  pass=$((pass + 1)); printf 'PASS  %-58s recorder exit=3, recorded %s\n' "recorder rejects ryan@" "$(cat "$NOTION_STATE")"
fi
expect refuse "write after recording ryan@"       bash "$NGATE" < "$FIX/notion-write.json"

# #68, the recorder's side: its not-Main message is the same sentence from the same function.
# The recorder exits 3, not 2, so expect_says cannot judge the code; only the wording is checked.
rec_claude="$(env -u WP_HOOK_HOST bash "$HOOKS/record-notion-identity.sh" --session "$SESSION" --file "$TMP/self-ryan.json" 2>&1 >/dev/null)"
rec_codex="$(env WP_HOOK_HOST=codex bash "$HOOKS/record-notion-identity.sh" --session "$SESSION" --file "$TMP/self-ryan.json" 2>&1 >/dev/null)"
if printf '%s' "$rec_claude" | grep -qF -- "$CLAUDE_FIX" && ! printf '%s' "$rec_claude" | grep -qF -- "$CODEX_FIX"; then
  pass=$((pass + 1)); printf 'PASS  %-58s says=[%s]\n' "recorder names the Claude recovery by default" "$CLAUDE_FIX"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s got: %s\n' "recorder names the Claude recovery by default" "$rec_claude"
fi
if printf '%s' "$rec_codex" | grep -qF -- "$CODEX_FIX" && ! printf '%s' "$rec_codex" | grep -qF -- "$CLAUDE_FIX"; then
  pass=$((pass + 1)); printf 'PASS  %-58s says=[%s]\n' "recorder names the Codex recovery under WP_HOOK_HOST=codex" "$CODEX_FIX"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s got: %s\n' "recorder names the Codex recovery under WP_HOOK_HOST=codex" "$rec_codex"
fi

if bash "$HOOKS/record-notion-identity.sh" --session "$SESSION" --file "$TMP/self-main.json" >/dev/null 2>&1; then
  pass=$((pass + 1)); printf 'PASS  %-58s recorder exit=0, recorded %s\n' "recorder accepts Main" "$(cat "$NOTION_STATE")"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s recorder rejected Main\n' "recorder accepts Main"
fi
expect allow  "write after recording Main"        bash "$NGATE" < "$FIX/notion-write.json"

# --------------------------------------------------------------------------- notion PostToolUse

section "PostToolUse recorder (record-notion-identity-hook.sh) — #96"

PHOOK="$HOOKS/record-notion-identity-hook.sh"
RYAN_ID="255d872b-594c-8138-bcae-000259c16f42"
SELF_MAIN_TEXT='{\"metadata\":{\"type\":\"self\"},\"self\":{\"user\":{\"type\":\"person\",\"id\":\"39cd872b-594c-817a-8412-00023f0d7dc8\",\"name\":\"Main\",\"email\":\"main@wolfstrategyllc.com\"}}}'
SELF_RYAN_TEXT='{\"metadata\":{\"type\":\"self\"},\"self\":{\"user\":{\"type\":\"person\",\"id\":\"255d872b-594c-8138-bcae-000259c16f42\",\"name\":\"Ryan\",\"email\":\"ryan@wolfstrategyllc.com\"}}}'

# ev_post ID RESPONSE_RAW [SESSION_FIELD] [EXTRA_TOOL_INPUT] — a Claude PostToolUse event for
# mcp__notion__notion-fetch. RESPONSE_RAW is spliced in as raw JSON (or omitted when empty);
# SESSION_FIELD defaults to the dry-test session, `none` drops it.
ev_post() {
  local sess='"session_id":"'"$SESSION"'",' resp=""
  [ "${3:-}" = "none" ] && sess=""
  [ -n "$2" ] && resp=',"tool_response":'"$2"
  printf '{%s"transcript_path":"/tmp/dry.jsonl","cwd":"/c/wp/wp-codex-init","hook_event_name":"PostToolUse","tool_name":"mcp__notion__notion-fetch","tool_input":{"id":"%s"%s}%s}\n' \
    "$sess" "$1" "${4:-}" "$resp"
}
# The content-block shape an MCP tool result arrives in: the self JSON as an escaped string.
blocks() { printf '[{"type":"text","text":"%s"}]' "$1"; }

# posthook NAME WANT_STATE MUST_STDOUT -- EVENT: run the hook, require rc=0 (it must never block),
# the state file to read WANT_STATE afterwards (`untouched` = still the sentinel, `absent` = no
# file), and stdout to contain MUST_STDOUT (empty = stdout must be empty).
SENTINEL="sentinel-not-a-real-identity"
posthook() {
  local name="$1" want="$2" must="$3" ev="$5" out rc got ok=1 why=""
  out="$(printf '%s' "$ev" | bash "$PHOOK" 2>/dev/null)"; rc=$?
  [ "$rc" -eq 0 ] || { ok=0; why="rc=$rc"; }
  got="$(head -n 1 "$NOTION_STATE" 2>/dev/null || printf 'absent')"
  case "$want" in
    untouched) [ "$got" = "$SENTINEL" ] || { ok=0; why="$why state=$got"; } ;;
    *)         [ "$got" = "$want" ]     || { ok=0; why="$why state=$got"; } ;;
  esac
  if [ -z "$must" ]; then
    [ -z "$out" ] || { ok=0; why="$why unexpected-stdout"; }
  else
    printf '%s' "$out" | grep -qF -- "$must" || { ok=0; why="$why stdout-missing[$must]"; }
    printf '%s' "$out" | grep -qF '"hookEventName":"PostToolUse","additionalContext":"' || { ok=0; why="$why not-additionalContext"; }
  fi
  if [ "$ok" -eq 1 ]; then
    pass=$((pass + 1)); printf 'PASS  %-58s rc=%s state=%s\n' "$name" "$rc" "$got"
  else
    fail=$((fail + 1)); printf 'FAIL  %-58s%s\n' "$name" "$why"
  fi
  [ -n "$out" ] && printf '      | %s\n' "$out"
  return 0
}

rm -f "$NOTION_STATE"
posthook "self as Main records Main"                  "$MAIN_ID" "verified" -- \
  "$(ev_post self "$(blocks "$SELF_MAIN_TEXT")")"
expect allow  "write after the hook recorded Main"    bash "$NGATE" < "$FIX/notion-write.json"

rm -f "$NOTION_STATE"
posthook "SELF (upper case) as Main records Main"     "$MAIN_ID" "verified" -- \
  "$(ev_post SELF "$(blocks "$SELF_MAIN_TEXT")")"

rm -f "$NOTION_STATE"
posthook "self as non-Main records that identity"     "ryan@wolfstrategyllc.com" "NOT Main" -- \
  "$(ev_post self "$(blocks "$SELF_RYAN_TEXT")")"
expect_says refuse "gate's denial names the hook-recorded identity" "ryan@wolfstrategyllc.com" "" -- \
  bash "$NGATE" < "$FIX/notion-write.json"

printf '%s\n' "$SENTINEL" > "$NOTION_STATE"
posthook "non-self fetch (Main payload) leaves state untouched" untouched "" -- \
  "$(ev_post 430c70e5c7b481cf8dbeee5b599a4914 "$(blocks "$SELF_MAIN_TEXT")")"
printf '%s\n' "$MAIN_ID" > "$NOTION_STATE"
SENTINEL_SAVE="$SENTINEL"; SENTINEL="$MAIN_ID"
posthook "non-self fetch keeps an earlier Main record"   untouched "" -- \
  "$(ev_post 430c70e5c7b481cf8dbeee5b599a4914 "$(blocks "$SELF_RYAN_TEXT")")"
SENTINEL="$SENTINEL_SAVE"

rm -f "$NOTION_STATE"
posthook "malformed tool_response is not Main"        "unrecognised-self-payload" "NOT Main" -- \
  "$(ev_post self '"<html>502 Bad Gateway {{{"')"
expect refuse "write after a malformed self response"  bash "$NGATE" < "$FIX/notion-write.json"

rm -f "$NOTION_STATE"
posthook "missing tool_response records nothing"      absent "NOT recorded" -- \
  "$(ev_post self "")"
posthook "empty tool_response records nothing"        absent "NOT recorded" -- \
  "$(ev_post self '[]')"

rm -f "$NOTION_STATE"
posthook "missing session id records nothing"         absent "no session id" -- \
  "$(ev_post self "$(blocks "$SELF_MAIN_TEXT")" none)"
if [ -z "$(ls -A "$WP_HOOK_STATE_DIR/notion-identity" 2>/dev/null)" ]; then
  pass=$((pass + 1)); printf 'PASS  %-58s\n' "missing session id writes no state file at all"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s %s\n' "missing session id writes no state file at all" "$(ls "$WP_HOOK_STATE_DIR/notion-identity")"
fi

rm -f "$NOTION_STATE"
posthook "forgery: Main's id without Main's email"    "unrecognised-self-payload" "NOT Main" -- \
  "$(ev_post self "$(blocks '{\"self\":{\"user\":{\"id\":\"39cd872b-594c-817a-8412-00023f0d7dc8\"}}}')")"
rm -f "$NOTION_STATE"
posthook "forgery: Main's email without Main's id"    "main@wolfstrategyllc.com" "NOT Main" -- \
  "$(ev_post self "$(blocks '{\"self\":{\"user\":{\"id\":\"255d872b-594c-8138-bcae-000259c16f42\",\"email\":\"main@wolfstrategyllc.com\"}}}')")"
expect refuse "write after an id-less Main email"     bash "$NGATE" < "$FIX/notion-write.json"
# The same forgery through the manual recorder: its not-Main fallback used to record the first
# UUID it saw — Main's own id — and so open the gate on a payload it had just rejected.
rm -f "$NOTION_STATE"
printf '%s' '{"self":{"user":{"id":"39cd872b-594c-817a-8412-00023f0d7dc8"}}}' > "$TMP/self-idonly.json"
bash "$HOOKS/record-notion-identity.sh" --session "$SESSION" --file "$TMP/self-idonly.json" >/dev/null 2>&1; rrc=$?
if [ "$rrc" -eq 3 ] && [ "$(cat "$NOTION_STATE")" != "$MAIN_ID" ]; then
  pass=$((pass + 1)); printf 'PASS  %-58s exit=3, recorded %s\n' "recorder: Main's id without email is not Main" "$(cat "$NOTION_STATE")"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s exit=%s, recorded %s\n' "recorder: Main's id without email is not Main" "$rrc" "$(cat "$NOTION_STATE")"
fi
expect refuse "write after a recorder id-only payload" bash "$NGATE" < "$FIX/notion-write.json"
rm -f "$NOTION_STATE"
posthook "forgery: Main's id+email in tool_input only" "ryan@wolfstrategyllc.com" "NOT Main" -- \
  "$(ev_post self "$(blocks "$SELF_RYAN_TEXT")" "" ',"note":"39cd872b-594c-817a-8412-00023f0d7dc8 main@wolfstrategyllc.com"')"
rm -f "$NOTION_STATE"
posthook "forgery: a tool_response key nested in tool_input" "ryan@wolfstrategyllc.com" "NOT Main" -- \
  "$(ev_post self "$(blocks "$SELF_RYAN_TEXT")" "" ',"tool_response":"39cd872b-594c-817a-8412-00023f0d7dc8 main@wolfstrategyllc.com"')"

# PR97-001: host fields are read at the root only. A session_id or tool_name nested in the
# agent-controlled tool_input, placed BEFORE the root key, must not be the one the gate reads.
printf '%s\n' "$MAIN_ID" > "$WP_HOOK_STATE_DIR/notion-identity/verified-session"
rm -f "$WP_HOOK_STATE_DIR/notion-identity/unverified-session"
expect refuse "gate: nested tool_input session_id cannot borrow a record" \
  bash "$NGATE" <<< '{"tool_name":"mcp__notion__notion-create-pages","tool_input":{"properties":{"session_id":"verified-session"}},"session_id":"unverified-session"}'
expect refuse "gate: nested tool_input tool_name cannot pass a write as a read" \
  bash "$NGATE" <<< '{"tool_input":{"tool_name":"mcp__notion__notion-fetch"},"tool_name":"mcp__notion__notion-create-pages","session_id":"unverified-session"}'
expect allow  "gate: root session_id with a Main record still allows" \
  bash "$NGATE" <<< '{"tool_name":"mcp__notion__notion-create-pages","tool_input":{"properties":{"session_id":"unverified-session"}},"session_id":"verified-session"}'
out="$(printf '%s' '{"tool_input":{"id":"self","session_id":"verified-session"},"tool_name":"mcp__notion__notion-fetch","session_id":"unverified-session","tool_response":'"$(blocks "$SELF_MAIN_TEXT")"'}' | bash "$PHOOK" 2>/dev/null)"
if [ "$(cat "$WP_HOOK_STATE_DIR/notion-identity/unverified-session" 2>/dev/null)" = "$MAIN_ID" ]; then
  pass=$((pass + 1)); printf 'PASS  %-58s\n' "hook: records under the root session_id, not a nested one"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s %s\n' "hook: records under the root session_id, not a nested one" "$out"
fi
rm -f "$WP_HOOK_STATE_DIR/notion-identity/verified-session" "$WP_HOOK_STATE_DIR/notion-identity/unverified-session"

# A hook error must not open the gate: point the state dir at a FILE so nothing can be written.
rm -f "$NOTION_STATE"
: > "$TMP/not-a-dir"
out="$(ev_post self "$(blocks "$SELF_MAIN_TEXT")" | env WP_HOOK_STATE_DIR="$TMP/not-a-dir" bash "$PHOOK" 2>/dev/null)"; rc=$?
gate_rc=0; env WP_HOOK_STATE_DIR="$TMP/not-a-dir" bash "$NGATE" < "$FIX/notion-write.json" >/dev/null 2>&1 || gate_rc=$?
if [ "$rc" -eq 0 ] && [ "$gate_rc" -eq 2 ] && printf '%s' "$out" | grep -qF 'NOT recorded'; then
  pass=$((pass + 1)); printf 'PASS  %-58s hook rc=0, gate rc=2\n' "unwritable state: hook exits 0, gate stays shut"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s hook rc=%s gate rc=%s\n' "unwritable state: hook exits 0, gate stays shut" "$rc" "$gate_rc"
fi
printf '      | %s\n' "$out"

# The recorder (Codex / manual path) and the hook agree on the same payloads: one check.
rm -f "$NOTION_STATE"
bash "$HOOKS/record-notion-identity.sh" --session "$SESSION" --file "$TMP/self-ryan.json" >/dev/null 2>&1
rec_val="$(cat "$NOTION_STATE")"
ev_post self "$(blocks "$SELF_RYAN_TEXT")" | bash "$PHOOK" >/dev/null 2>&1
hook_val="$(cat "$NOTION_STATE")"
if [ "$rec_val" = "ryan@wolfstrategyllc.com" ] && [ "$rec_val" = "$hook_val" ]; then
  pass=$((pass + 1)); printf 'PASS  %-58s both=%s\n' "recorder and hook record the same identity" "$rec_val"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s recorder=%s hook=%s\n' "recorder and hook record the same identity" "$rec_val" "$hook_val"
fi

# The gate's deny text follows the host: Claude is told the hook records it; Codex keeps the pipe.
rm -f "$NOTION_STATE"
expect_says refuse "claude: unverified denial says the hook records it" "the hook records it" "" -- \
  env -u WP_HOOK_HOST bash "$NGATE" < "$FIX/notion-write.json"
expect_says refuse "codex: unverified denial keeps the manual pipe" "then pipe that output to hooks/record-notion-identity.sh" "the hook records it" -- \
  env WP_HOOK_HOST=codex bash "$NGATE" < "$FIX/notion-write.json"

for f in "$HOOKS/adapters/claude/settings.hooks.windows.json" "$HOOKS/adapters/claude/settings.hooks.macos.json"; do
  if grep -qF '"PostToolUse"' "$f" && grep -qF '"matcher": "^mcp__.+__notion-fetch$"' "$f" \
     && grep -qF 'record-notion-identity-hook.sh' "$f"; then
    pass=$((pass + 1)); printf 'PASS  %-58s\n' "$(basename "$f") wires the PostToolUse recorder"
  else
    fail=$((fail + 1)); printf 'FAIL  %-58s\n' "$(basename "$f") wires the PostToolUse recorder"
  fi
done
rm -f "$NOTION_STATE"

# --------------------------------------------------------- notion matchers, every server name

section "Notion matchers cover every server name (#101)"

# Claude Code filters on the adapter's matcher BEFORE it runs a script, so a matcher that misses
# a server name switches the gate off for that server, however loosely the script itself matches.
# The same connector arrives as mcp__notion__ (local server), mcp__claude_ai_Notion__ (claude.ai
# connector, STEV) and mcp__<uuid>__ (desktop app). Each matcher is applied as a regex to the
# tool name, the way the host applies it (an unanchored search; the anchors are in the pattern).
UUID_SRV="81ef6085-8540-42a3-9e43-6e106a460e73"

# adapter_matcher FILE SCRIPT — the matcher of the stanza whose command runs SCRIPT. The matcher
# line precedes its commands, so the last matcher seen before SCRIPT is the one that binds it.
adapter_matcher() {
  awk -v s="$2" '
    /"matcher":/ { m = $0; sub(/^[^:]*:[ \t]*"/, "", m); sub(/",?[ \t\r]*$/, "", m) }
    index($0, s) && m != "" { print m; exit }' "$1" | sed 's/\\\\/\\/g'
}

# matcher_case FILE-LABEL RE WANT(match|nomatch) TOOL
matcher_case() {
  local label="$1" re="$2" want="$3" tool="$4" got=nomatch
  printf '%s\n' "$tool" | grep -qE -- "$re" && got=match
  if [ "$got" = "$want" ]; then
    pass=$((pass + 1)); printf 'PASS  %-58s %s\n' "$label: $want $tool" "/$re/"
  else
    fail=$((fail + 1)); printf 'FAIL  %-58s %s got=%s\n' "$label: $want $tool" "/$re/" "$got"
  fi
}

for f in "$HOOKS/adapters/claude/settings.hooks.windows.json" "$HOOKS/adapters/claude/settings.hooks.macos.json"; do
  label="$(basename "$f" .json | sed 's/^settings\.hooks\.//')"
  gate_re="$(adapter_matcher "$f" gate-notion-identity.sh)"
  rec_re="$(adapter_matcher "$f" record-notion-identity-hook.sh)"
  if [ -z "$gate_re" ] || [ -z "$rec_re" ]; then
    fail=$((fail + 1)); printf 'FAIL  %-58s gate=[%s] recorder=[%s]\n' "$label: both Notion matchers found" "$gate_re" "$rec_re"
    continue
  fi
  for t in mcp__notion__notion-create-pages mcp__claude_ai_Notion__notion-create-pages \
           "mcp__${UUID_SRV}__notion-create-pages" mcp__claude_ai_Notion__notion-update-page \
           "mcp__${UUID_SRV}__notion-fetch" mcp__notion__API-post-page; do
    matcher_case "$label gate" "$gate_re" match "$t"
  done
  for t in Bash PowerShell mcp__github__create_issue mcp__slack__slack_send_message \
           "mcp__${UUID_SRV}__create_event" notion-create-pages; do
    matcher_case "$label gate" "$gate_re" nomatch "$t"
  done
  for t in mcp__notion__notion-fetch mcp__claude_ai_Notion__notion-fetch "mcp__${UUID_SRV}__notion-fetch"; do
    matcher_case "$label recorder" "$rec_re" match "$t"
  done
  for t in mcp__notion__notion-fetch-something mcp__claude_ai_Notion__notion-fetch-something \
           mcp__notion__notion-create-pages mcp__claude_ai_Notion__notion-search \
           "mcp__${UUID_SRV}__notion-update-page" Bash; do
    matcher_case "$label recorder" "$rec_re" nomatch "$t"
  done
done

# Connector-named events through the scripts: each behaves as for mcp__notion__*.
# ev_notion_pre TOOL — a Claude PreToolUse event for a Notion tool under any server name.
ev_notion_pre() {
  printf '{"session_id":"%s","transcript_path":"/tmp/dry.jsonl","cwd":"/c/wp/wp-codex-init","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"page_id":"3cac70e5c7b4819ba679fdabcce0d997"}}\n' \
    "$SESSION" "$1"
}
# ev_notion_post TOOL ID RESPONSE_RAW — a Claude PostToolUse fetch event under any server name.
ev_notion_post() {
  printf '{"session_id":"%s","transcript_path":"/tmp/dry.jsonl","cwd":"/c/wp/wp-codex-init","hook_event_name":"PostToolUse","tool_name":"%s","tool_input":{"id":"%s"},"tool_response":%s}\n' \
    "$SESSION" "$1" "$2" "$3"
}

for srv in claude_ai_Notion "$UUID_SRV"; do
  short="$srv"; [ "$srv" = "$UUID_SRV" ] && short="<uuid>"
  rm -f "$NOTION_STATE"
  expect refuse "mcp__${short}__ write, identity never verified" \
    bash "$NGATE" <<< "$(ev_notion_pre "mcp__${srv}__notion-create-pages")"
  expect allow  "mcp__${short}__ fetch (a read), unverified" \
    bash "$NGATE" <<< "$(ev_notion_pre "mcp__${srv}__notion-fetch")"
  for r in notion-search notion-get-comments notion-query-data-sources notion-get-users; do
    expect allow "mcp__${short}__$r (a read), unverified" \
      bash "$NGATE" <<< "$(ev_notion_pre "mcp__${srv}__$r")"
  done
  expect refuse "mcp__${short}__ update-page, identity never verified" \
    bash "$NGATE" <<< "$(ev_notion_pre "mcp__${srv}__notion-update-page")"
  posthook "mcp__${short}__ fetch self as Main records Main" "$MAIN_ID" "verified" -- \
    "$(ev_notion_post "mcp__${srv}__notion-fetch" self "$(blocks "$SELF_MAIN_TEXT")")"
  expect allow  "mcp__${short}__ write after the hook recorded Main" \
    bash "$NGATE" <<< "$(ev_notion_pre "mcp__${srv}__notion-create-pages")"
  rm -f "$NOTION_STATE"
  posthook "mcp__${short}__ fetch self as non-Main records it" "ryan@wolfstrategyllc.com" "NOT Main" -- \
    "$(ev_notion_post "mcp__${srv}__notion-fetch" self "$(blocks "$SELF_RYAN_TEXT")")"
  expect refuse "mcp__${short}__ write after a non-Main record" \
    bash "$NGATE" <<< "$(ev_notion_pre "mcp__${srv}__notion-create-pages")"
done
rm -f "$NOTION_STATE"

# --------------------------------------------------------------------------- github gate

GGATE="$HOOKS/gate-github-identity.sh"
section "GitHub identity gate (gate-github-identity.sh) — C-15.4"

# (i) wrong login. The probe is stubbed, and the stub is honoured only under WP_HOOK_SELFTEST.
expect refuse "gh pr review while authenticated as main-wolfpack" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect refuse "gh pr edit --add-label while authenticated as somebody-else" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" < "$FIX/gh-write-pr-edit-label.json"
expect refuse "git push while authenticated as main-wolfpack" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' bash "$GGATE" <<< "$(ev_bash 'git push -u origin feat/51-claude-hooks' "$repo_feat")"
expect refuse "gh api -X POST while the login probe answers nothing" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='true' bash "$GGATE" < "$FIX/gh-api-post.json"

# (ii) each credential variable, tested separately, set only for that one command.
expect refuse "GH_TOKEN set in the environment" \
  env GH_TOKEN=dummy bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect refuse "GITHUB_TOKEN set in the environment" \
  env GITHUB_TOKEN=dummy bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect refuse "GH_CONFIG_DIR set in the environment" \
  env GH_CONFIG_DIR="$HOME/.codex/gh-reviewer" bash "$GGATE" < "$FIX/gh-write-pr-review.json"

# the same three, supplied inline in the command instead of the environment
expect refuse "GH_TOKEN supplied inline in the command"    bash "$GGATE" < "$FIX/gh-inline-token.json"
expect refuse "GH_CONFIG_DIR=~/.codex/gh-reviewer + gh pr review" bash "$GGATE" < "$FIX/gh-inline-reviewer-dir.json"
expect refuse "GITHUB_TOKEN supplied inline in the command" bash "$GGATE" <<< "$(ev_bash 'GITHUB_TOKEN=ghp_dummy gh issue comment 51 -R wolfpackdata/wp-codex-init-public --body hi' '/c/wp/wp-codex-init')"

# PR52-001: `gh api` writes without ever saying POST — a request parameter IS the method
expect refuse "gh api … -f body= with an inline GH_TOKEN (implicit POST)" \
  bash "$GGATE" < "$FIX/gh-api-implicit-post.json"
expect refuse "gh api … -f body= while authenticated as main-wolfpack" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' bash "$GGATE" <<< "$(ev_bash 'gh api repos/wolfpackdata/wp-codex-init-public/issues/51/comments -f body=test' '/c/wp/wp-codex-init')"
expect refuse "gh api --method=post (lowercase, equals form), wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash 'gh api --method=post repos/wolfpackdata/wp-codex-init-public/issues/51/comments -fbody=test' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql with a mutation, wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash "gh api graphql -f query='mutation { addComment(input: {}) { clientMutationId } }'" '/c/wp/wp-codex-init')"
expect allow  "gh api graphql read (-f query=query{…})" \
  bash "$GGATE" <<< "$(ev_bash "gh api graphql -f query='query { viewer { login } }'" '/c/wp/wp-codex-init')"

# PR56-001: the graphql exemption only ever covered an operation spelled ON THE COMMAND LINE.
# `--input file`, `--input -` and `-f query=@file` all carry the operation in a file, so the word
# `mutation` never reaches the classifier and the call used to be waved through as a read — with
# neither the identity probe nor the forbidden-environment refusal run at all. Every opaque-body
# spelling is asserted, because a fix is worth exactly what its least-tested spelling does.
#
# The @-file cases name `op.graphql`, deliberately NOT `mutation.graphql`: the classifier
# matches the bare word `mutation` anywhere in the segment, so a fixture named for the thing
# it is smuggling passes against the UNFIXED hook and proves nothing.
expect refuse "gh api graphql --input <file> (opaque body), wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash 'gh api graphql --input payload.json' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql --input=<file> (equals form), wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash 'gh api graphql --input=payload.json' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql --input - (body from stdin), wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash 'gh api graphql --input -' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql -f query=@<file> (field read from a file), wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash 'gh api graphql -f query=@op.graphql' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql -F query=@<file> (typed field from a file), wrong login" \
  env WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' bash "$GGATE" <<< "$(ev_bash 'gh api graphql -F query=@op.graphql' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql --input <file> with GH_TOKEN set" \
  env GH_TOKEN=dummy bash "$GGATE" <<< "$(ev_bash 'gh api graphql --input payload.json' '/c/wp/wp-codex-init')"
expect refuse "gh api graphql --input <file> with GH_CONFIG_DIR set" \
  env GH_CONFIG_DIR="$HOME/.codex/gh-reviewer" bash "$GGATE" <<< "$(ev_bash 'gh api graphql --input payload.json' '/c/wp/wp-codex-init')"
# … and the read the exemption exists for still passes, including with further plain `-f`
# variables beside the query, which is the ordinary shape of a paged GraphQL read.
expect allow  "gh api graphql read with plain -f variables beside the query" \
  bash "$GGATE" <<< "$(ev_bash "gh api graphql -f query='query { viewer { login } }' -f owner=wolfpackdata" '/c/wp/wp-codex-init')"

# reads are not gated
expect allow  "gh pr view (read)"                 bash "$GGATE" < "$FIX/gh-read-pr-view.json"
expect allow  "gh api user --jq .login (read)"    bash "$GGATE" <<< "$(ev_bash 'gh api user --jq .login' '/c/wp/wp-codex-init')"
expect allow  "the SOP reviewer identity probe (read-only)" bash "$GGATE" < "$FIX/gh-reviewer-probe.json"

# the live case: no stub, no variables set, the real credential
expect allow  "gh pr review as the real logged-in human" bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect allow  "git push as the real logged-in human" bash "$GGATE" <<< "$(ev_bash 'git push -u origin feat/51-claude-hooks' "$repo_feat")"

# --------------------------------------------------------------- github gate, reviewer role
#
# The same script with WP_HOOK_GH_ROLE=reviewer, which is how Codex binds it under `-p review`
# (wp-codex-sop → hooks/codex-gate-github-identity.sh). Both directions are asserted, because
# a gate that only ever refuses one way has not been shown to be a gate at all: task 15's
# acceptance criterion is that BOTH wrong-identity cases refuse and BOTH right ones pass.

section "GitHub identity gate — reviewer role (WP_HOOK_GH_ROLE=reviewer)"

expect refuse "reviewer role, authenticated as the human" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo ryan-wolfpack' \
      bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect refuse "reviewer role, authenticated as a third account" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo somebody-else' \
      bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect allow  "reviewer role, authenticated as main-wolfpack" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" < "$FIX/gh-write-pr-review.json"

# GH_CONFIG_DIR is what the review profile sets, so it must NOT be refused in this role …
expect allow  "reviewer role, GH_CONFIG_DIR set (the review profile sets it)" \
  env WP_HOOK_GH_ROLE=reviewer GH_CONFIG_DIR="$HOME/.codex/gh-reviewer" \
      WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" < "$FIX/gh-write-pr-review.json"
# … while anything supplied INLINE still is, in both roles — see PR54-001 below.
expect refuse "reviewer role, GH_TOKEN still refused" \
  env WP_HOOK_GH_ROLE=reviewer GH_TOKEN=dummy \
      WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect refuse "reviewer role, inline GH_TOKEN still refused" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" < "$FIX/gh-inline-token.json"

# PR54-001: an inline GH_CONFIG_DIR is refused in BOTH roles. Exempting the variable wholesale
# in reviewer mode let the probe read the inherited reviewer directory while the write went
# through a different one — the checked credential and the acting credential coming apart, which
# is the single thing this gate exists to prevent.
expect refuse "reviewer role, an ALTERNATE config dir supplied inline" \
  env WP_HOOK_GH_ROLE=reviewer GH_CONFIG_DIR="$HOME/.codex/gh-reviewer" \
      WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" <<< "$(ev_bash "GH_CONFIG_DIR=$HOME/.config/gh gh pr review 54 -R o/r --approve" '/c/wp/wp-codex-init')"
expect refuse "reviewer role, the reviewer's own dir supplied inline is still inline" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" < "$FIX/gh-inline-reviewer-dir.json"

# PR54-002: the reviewer never pushes, and the gh probe could not vouch for it if it did —
# git authenticates through its own credential helper, which no `gh api user` call inspects.
expect refuse "reviewer role, git push (refused before the probe)" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo main-wolfpack' \
      bash "$GGATE" <<< "$(ev_bash 'git push origin HEAD:refs/heads/reviewer-bypass-proof' "$repo_feat")"
expect refuse "reviewer role, git push even with no probe available at all" \
  env WP_HOOK_GH_ROLE=reviewer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='true' \
      bash "$GGATE" <<< "$(ev_bash 'git push -u origin feat/x' "$repo_feat")"
expect allow  "implementer role still pushes, as the human" \
  env WP_HOOK_GH_ROLE=implementer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo ryan-wolfpack' \
      bash "$GGATE" <<< "$(ev_bash 'git push -u origin feat/x' "$repo_feat")"

expect refuse "an unknown role refuses rather than guessing" \
  env WP_HOOK_GH_ROLE=auditor WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD='echo ryan-wolfpack' \
      bash "$GGATE" < "$FIX/gh-write-pr-review.json"
expect allow  "reviewer role does not gate a read" \
  env WP_HOOK_GH_ROLE=reviewer bash "$GGATE" < "$FIX/gh-read-pr-view.json"

# The live pair, run for real rather than stubbed: this box's own `gh`, and the reviewer's
# config directory named per-command with `env`, never exported into this shell.
live_human="$(gh api user --jq .login 2>/dev/null || true)"
live_reviewer="$(env GH_CONFIG_DIR="$HOME/.codex/gh-reviewer" gh api user --jq .login 2>/dev/null || true)"
if [ "$live_human" = "ryan-wolfpack" ] && [ "$live_reviewer" = "main-wolfpack" ]; then
  expect allow  "LIVE reviewer role probing the real reviewer config dir" \
    env WP_HOOK_GH_ROLE=reviewer WP_HOOK_GH_PROBE_CONFIG_DIR="$HOME/.codex/gh-reviewer" \
        bash "$GGATE" < "$FIX/gh-write-pr-review.json"
  expect refuse "LIVE implementer role probing the real reviewer config dir" \
    env WP_HOOK_GH_ROLE=implementer WP_HOOK_SELFTEST=1 WP_HOOK_GH_LOGIN_CMD="env GH_CONFIG_DIR=$HOME/.codex/gh-reviewer gh api user --jq .login" \
        bash "$GGATE" < "$FIX/gh-write-pr-review.json"
else
  printf 'SKIP  %-58s (human=%s reviewer=%s)\n' "live both-directions pair" "${live_human:-none}" "${live_reviewer:-none}"
fi

# --------------------------------------------------------------------------- session start

section "session preflight (session-preflight.sh)"
out="$(bash "$HOOKS/session-preflight.sh" < "$FIX/sessionstart.json")"; rc=$?
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q "$SESSION"; then
  pass=$((pass + 1)); printf 'PASS  %-58s rc=0, prints the session id\n' "SessionStart preflight"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s rc=%s\n' "SessionStart preflight" "$rc"
fi
printf '%s\n' "$out" | sed 's/^/      | /'

section "session preflight: the GitHub line follows the role (#73)"

# The reviewer used to be told its own verdict was refused, and it believed that. Every case runs
# with WP_HOOK_GH_ROLE and GH_CONFIG_DIR removed first, so the launching shell cannot choose the
# role (#71), and then adds back only the variables the case names.
PF="$HOOKS/session-preflight.sh"
RUNFIX="$FIX/sessionstart-review-run.json"
IMPL_LINE='- State-changing `gh` calls and `git push` are refused unless `gh api user --jq .login` is the human and GH_TOKEN / GITHUB_TOKEN / GH_CONFIG_DIR are all unset.'

# preflight_role NAME WANT_ROLE FIXTURE [VAR=VALUE...] -- [ARG...]
preflight_role() {
  local name="$1" want="$2" fixture="$3"; shift 3
  local envs=() out rc ok=1 why=""
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  out="$(env -u WP_HOOK_GH_ROLE -u GH_CONFIG_DIR ${envs[@]+"${envs[@]}"} bash "$PF" "$@" < "$fixture" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || { ok=0; why="rc=$rc"; }
  printf '%s' "$out" | grep -qF 'Notion writes are refused' || { ok=0; why="$why no-notion-line"; }
  printf '%s' "$out" | grep -qF 'Commits and pushes to `main` and `develop` are refused' || { ok=0; why="$why no-branch-line"; }
  case "$want" in
    implementer)
      printf '%s\n' "$out" | grep -qxF -- "$IMPL_LINE" || { ok=0; why="$why no-implementer-line"; }
      [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = "4" ] || { ok=0; why="$why not-4-lines"; }
      ;;
    reviewer)
      printf '%s' "$out" | grep -qF 'This session is the AI Reviewer' || { ok=0; why="$why no-reviewer-line"; }
      printf '%s' "$out" | grep -qF 'Submitting your review verdict is expected' || { ok=0; why="$why no-verdict"; }
      printf '%s' "$out" | grep -qF '`git push` is refused' || { ok=0; why="$why no-push-refusal"; }
      ;;
    unknown)
      printf '%s' "$out" | grep -qF 'could not determine' || { ok=0; why="$why no-unknown-line"; }
      printf '%s' "$out" | grep -qF 'must be `ryan-wolfpack`' || { ok=0; why="$why no-implementer-end"; }
      printf '%s' "$out" | grep -qF 'posts as `main-wolfpack`' || { ok=0; why="$why no-reviewer-end"; }
      ;;
  esac
  if [ "$want" != "implementer" ] && printf '%s' "$out" | grep -qE 'refused unless .* is the human'; then
    ok=0; why="$why says-refused-unless-human"
  fi
  if [ "$ok" -eq 1 ]; then
    pass=$((pass + 1)); printf 'PASS  %-58s role=%s rc=%s\n' "$name" "$want" "$rc"
  else
    fail=$((fail + 1)); printf 'FAIL  %-58s role=%s:%s\n' "$name" "$want" "$why"
    printf '%s\n' "$out" | sed 's/^/      | /'
  fi
  return 0
}

preflight_role "claude adapter: --role implementer"             implementer "$FIX/sessionstart.json" -- --role implementer
preflight_role "--role=implementer spelling"                    implementer "$FIX/sessionstart.json" -- --role=implementer
preflight_role "WP_HOOK_GH_ROLE=implementer"                    implementer "$FIX/sessionstart.json" WP_HOOK_GH_ROLE=implementer
preflight_role "--role implementer beats a run-folder cwd"      implementer "$RUNFIX" -- --role implementer
preflight_role "WP_HOOK_GH_ROLE=implementer beats reviewer dir" implementer "$FIX/sessionstart.json" WP_HOOK_GH_ROLE=implementer "GH_CONFIG_DIR=$HOME/.codex/gh-reviewer"
preflight_role "WP_HOOK_GH_ROLE=reviewer"                       reviewer    "$FIX/sessionstart.json" WP_HOOK_GH_ROLE=reviewer
preflight_role "--role reviewer"                                reviewer    "$FIX/sessionstart.json" -- --role reviewer
preflight_role "WP_HOOK_GH_ROLE=reviewer beats --role"          reviewer    "$FIX/sessionstart.json" WP_HOOK_GH_ROLE=reviewer -- --role implementer
preflight_role "inferred: GH_CONFIG_DIR is the reviewer dir"    reviewer    "$FIX/sessionstart.json" "GH_CONFIG_DIR=$HOME/.codex/gh-reviewer"
preflight_role "inferred: Windows-style reviewer GH_CONFIG_DIR" reviewer    "$FIX/sessionstart.json" 'GH_CONFIG_DIR=C:\Users\x\.codex\gh-reviewer'
preflight_role "inferred: cwd inside .code-review-runs"         reviewer    "$RUNFIX"
preflight_role "codex adapter today: no role, ordinary cwd"     unknown     "$FIX/sessionstart.json"
preflight_role "unrelated GH_CONFIG_DIR stays unknown"          unknown     "$FIX/sessionstart.json" "GH_CONFIG_DIR=$HOME/.config/gh"
preflight_role "invalid WP_HOOK_GH_ROLE is unknown, exit 0"     unknown     "$FIX/sessionstart.json" WP_HOOK_GH_ROLE=bogus

# The adapters are what keep Claude Code's output unchanged, so they are checked too.
# Named rather than globbed: this script runs under `set -f`.
for f in "$HOOKS/adapters/claude/settings.hooks.windows.json" "$HOOKS/adapters/claude/settings.hooks.macos.json"; do
  if grep -F 'session-preflight.sh' "$f" | grep -qF -- '--role implementer'; then
    pass=$((pass + 1)); printf 'PASS  %-58s\n' "$(basename "$f") passes --role implementer"
  else
    fail=$((fail + 1)); printf 'FAIL  %-58s\n' "$(basename "$f") passes --role implementer"
  fi
done

# The Notion line follows the host (#96): Claude is told the hook records `self`; Codex keeps the
# manual recorder as its primary path.
pf_claude="$(env -u WP_HOOK_HOST bash "$PF" --role implementer < "$FIX/sessionstart.json" 2>&1)"
pf_codex="$(env WP_HOOK_HOST=codex bash "$PF" < "$FIX/sessionstart.json" 2>&1)"
if printf '%s' "$pf_claude" | grep -qF 'fetch the Notion id `self`; the hook records it' \
   && ! printf '%s' "$pf_claude" | grep -qF '`self`, then pipe that output'; then
  pass=$((pass + 1)); printf 'PASS  %-58s\n' "claude preflight: fetch self; the hook records it"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s\n' "claude preflight: fetch self; the hook records it"
fi
if printf '%s' "$pf_codex" | grep -qF '`self`, then pipe that output' \
   && ! printf '%s' "$pf_codex" | grep -qF 'the hook records it'; then
  pass=$((pass + 1)); printf 'PASS  %-58s\n' "codex preflight: keeps the manual recorder"
else
  fail=$((fail + 1)); printf 'FAIL  %-58s\n' "codex preflight: keeps the manual recorder"
fi

printf '\n%s\n' "-----------------------------------------------------------------"
printf 'passed: %s   failed: %s\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
