# wp-hook-lib.sh — shared helpers for the Wolfpack model-neutral hook scripts.
#
# Sourced, never executed. Portable to bash 3.2 (macOS /bin/bash) and bash 5 (Git Bash on
# Windows). Uses only awk, grep, sed and bash builtins: `jq` is NOT on the PATH of a stock Git
# Bash (measured on AKASHA 2026-09-03), and a hook that needs an extra install is a hook that
# silently does not run.
#
# The contract every script here obeys:
#   stdin   one JSON event object from the host (Claude Code, or Codex through its adapter)
#   exit 0  allow  — stdout is informational
#   exit 2  refuse — one line on stderr saying why; overridable with WP_HOOK_DENY_EXIT
#   exit 1  never used deliberately: a decision is allow or refuse, and "the script broke"
#           must not read as either. Identity gates fail CLOSED (refuse) when they cannot tell.
#
# Exit 2 is Claude Code's blocking code for PreToolUse; any other non-zero is a *non-blocking*
# error there — the tool call proceeds and only the user sees stderr. WP_HOOK_DENY_EXIT exists
# so a host with a different blocking code needs a new adapter line, not a new script.

# ---------------------------------------------------------------------------- input

# Read the whole event object from stdin into WP_HOOK_INPUT.
wp_hook_read_input() {
  WP_HOOK_INPUT="$(cat)"
  export WP_HOOK_INPUT
}

# wp_json_str KEY — print the first JSON string value whose key is KEY, at any depth.
#
# A real scanner rather than a regex, because a `command` value is arbitrary shell text: it
# contains quotes, braces and colons, and a regex over that reports whatever the shell text
# happens to look like. Keys are recognised only outside strings, so a JSON-shaped fragment
# inside a command cannot be mistaken for one. Escapes are unescaped; \uXXXX is left literal
# (it cannot become shell syntax any check here matches on). Returns 1 when the key is absent.
wp_json_str() {
  printf '%s' "${WP_HOOK_INPUT-}" | awk -v key="$1" '
    { buf = buf $0 "\n" }
    END {
      n = length(buf); i = 1; lastkey = ""
      while (i <= n) {
        c = substr(buf, i, 1)
        if (c == "\"") {
          i++; s = ""
          while (i <= n) {
            ch = substr(buf, i, 1)
            if (ch == "\\") {
              e = substr(buf, i + 1, 1)
              if      (e == "n") s = s "\n"
              else if (e == "t") s = s "\t"
              else if (e == "r") s = s "\r"
              else if (e == "b") s = s "\b"
              else if (e == "f") s = s "\f"
              else if (e == "u") { s = s substr(buf, i, 6); i += 4 }
              else s = s e
              i += 2; continue
            }
            if (ch == "\"") { i++; break }
            s = s ch; i++
          }
          j = i
          while (j <= n && substr(buf, j, 1) ~ /[ \t\r\n]/) j++
          if (substr(buf, j, 1) == ":") { lastkey = s; i = j + 1; continue }
          if (lastkey == key) { printf "%s", s; exit 0 }
          lastkey = ""; continue
        }
        if (c == "," || c == "{" || c == "}" || c == "[" || c == "]") lastkey = ""
        i++
      }
      exit 1
    }'
}

# wp_json_first KEY [KEY...] — print the first of several candidate keys that is present.
# The two hosts do not name every field identically and the Codex payload shape is still
# unverified (docs/08), so every field this layer reads is looked up by candidate list.
wp_json_first() {
  local k v
  for k in "$@"; do
    if v="$(wp_json_str "$k")" && [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
  done
  return 1
}

# wp_json_top KEY — print the RAW value (object, array, string with its quotes, or scalar) of
# KEY as a key of the ROOT object only. Unlike wp_json_str, a key nested anywhere deeper is
# never matched, so a field the agent controls (inside tool_input) cannot stand in for one the
# host supplies (tool_response, session_id). Returns 1 when the root has no such key.
wp_json_top() {
  printf '%s' "${WP_HOOK_INPUT-}" | awk -v key="$1" '
    { buf = buf $0 "\n" }
    END {
      n = length(buf); i = 1; depth = 0
      while (i <= n) {
        c = substr(buf, i, 1)
        if (c == "\"") {
          i++; s = ""
          while (i <= n) {
            ch = substr(buf, i, 1)
            if (ch == "\\") { s = s substr(buf, i, 2); i += 2; continue }
            if (ch == "\"") { i++; break }
            s = s ch; i++
          }
          if (depth != 1 || s != key) continue
          j = i
          while (j <= n && substr(buf, j, 1) ~ /[ \t\r\n]/) j++
          if (substr(buf, j, 1) != ":") continue
          j++
          while (j <= n && substr(buf, j, 1) ~ /[ \t\r\n]/) j++
          vs = j; k = j; d = 0
          while (k <= n) {
            ch = substr(buf, k, 1)
            if (ch == "\"") {
              k++
              while (k <= n) {
                c2 = substr(buf, k, 1)
                if (c2 == "\\") { k += 2; continue }
                k++
                if (c2 == "\"") break
              }
              if (d == 0) break
              continue
            }
            if (ch == "{" || ch == "[") d++
            else if (ch == "}" || ch == "]") { if (d == 0) break; d--; if (d == 0) { k++; break } }
            else if (ch == "," && d == 0) break
            k++
          }
          v = substr(buf, vs, k - vs)
          sub(/[ \t\r\n]+$/, "", v)
          printf "%s", v
          exit 0
        }
        if (c == "{" || c == "[") depth++
        else if (c == "}" || c == "]") depth--
        i++
      }
      exit 1
    }'
}

# wp_json_top_str KEY [KEY...] — the first candidate KEY present as a STRING at the root, with
# its quotes removed and \" \\ \/ unescaped. Returns 1 when none is.
wp_json_top_str() {
  local k v
  for k in "$@"; do
    v="$(wp_json_top "$k" 2>/dev/null)" || continue
    case "$v" in \"*\") ;; *) continue ;; esac
    v="${v#\"}"; v="${v%\"}"
    v="$(printf '%s' "$v" | sed -e 's/\\"/"/g' -e 's|\\/|/|g' -e 's/\\\\/\\/g')"
    [ -n "$v" ] && { printf '%s' "$v"; return 0; }
  done
  return 1
}

# Fields the HOST supplies are read at the root only (#97 review, PR97-001). With the any-depth
# scanner, a `session_id` or `tool_name` nested inside the agent-controlled tool_input — placed
# before the root key — was the one the gate read: a write from an unverified session could
# borrow a verified session's record, or pass itself off as a read. Both hosts put these at the
# root (Codex spells them as Claude Code does). `command` is the exception: it lives INSIDE
# tool_input by design, so it keeps the any-depth lookup.
wp_hook_tool_name()  { wp_json_top_str tool_name toolName tool; }
wp_hook_session_id() { wp_json_top_str session_id sessionId; }
wp_hook_command()    { wp_json_first command 2>/dev/null; }

# The host reports cwd with the platform's separator; every consumer here wants forward
# slashes (MSYS bash cannot reliably cd into a backslash path). Root-only, like the fields above.
wp_hook_cwd() {
  local d
  d="$(wp_json_top_str cwd workingDirectory working_dir)" || return 1
  printf '%s' "$d" | sed 's|\\|/|g'
}

# ---------------------------------------------------------------------------- decisions

wp_deny() {
  printf 'wp-hooks: %s\n' "$1" >&2
  exit "${WP_HOOK_DENY_EXIT:-2}"
}

wp_warn() { printf 'wp-hooks: %s\n' "$1" >&2; }

wp_allow() {
  if [ -n "${1-}" ]; then printf 'wp-hooks: %s\n' "$1"; fi
  exit 0
}

# ---------------------------------------------------------------------------- state

# Deliberately NOT under ~/.claude or ~/.codex: this state belongs to the shared hook layer,
# not to either host, and both hosts' directories are managed by their own installers.
wp_state_dir() { printf '%s' "${WP_HOOK_STATE_DIR:-$HOME/.wolfpack/hook-state}"; }

# ---------------------------------------------------------------------------- host

# wp_hook_host — which host is running this hook: `claude` (the default) or `codex`, from
# WP_HOOK_HOST, lower-cased. The adapters set it; a script never guesses it from the payload.
wp_hook_host() { printf '%s' "${WP_HOOK_HOST:-claude}" | tr '[:upper:]' '[:lower:]'; }

# wp_hook_notion_recovery — the sentence that tells the user how to re-bind the Notion
# connector to Main, for THIS host. Printed by the Notion gate's wrong-identity denial and by
# the recorder's not-Main message, from one place so the two cannot drift.
#
# Why per host: the decision is host-neutral but the recovery is not. The Claude CLI is
# re-authorised with `claude mcp login notion --no-browser` (so the window that is signed in
# as Main is the one that gets bound); Codex needs `codex mcp logout notion` and then
# `codex mcp login notion` (wp-codex-sop codex-home/AGENTS.md §3.1). Telling a Codex session
# to run the Claude command leaves Codex bound to the wrong identity, the next write is
# refused again, and the message meant to unblock the user cannot (#68, wp-codex-sop #35).
# An unrecognised host gets both, in full, rather than a guess.
wp_hook_notion_recovery() {
  local claude codex
  claude='Re-authorise with `claude mcp login notion --no-browser` in a window signed in as main@wolfstrategyllc.com'
  codex='Re-authorise with `codex mcp logout notion` then `codex mcp login notion`, with the default browser signed in as main@wolfstrategyllc.com'
  case "$(wp_hook_host)" in
    claude) printf '%s' "$claude" ;;
    codex)  printf '%s' "$codex" ;;
    *)      printf '%s (Claude Code) or %s (Codex)' "$claude" "$codex" ;;
  esac
}

# ---------------------------------------------------------------------------- Notion identity
#
# One containment check, shared by the manual recorder (record-notion-identity.sh, the Codex
# and recovery path) and the PostToolUse hook (record-notion-identity-hook.sh, the Claude path),
# so the two cannot drift (#96).

wp_notion_main_id()    { printf '%s' "${WP_HOOK_NOTION_MAIN_ID:-39cd872b-594c-817a-8412-00023f0d7dc8}"; }
wp_notion_main_email() { printf '%s' "${WP_HOOK_NOTION_MAIN_EMAIL:-main@wolfstrategyllc.com}"; }

# wp_notion_payload_is_main PAYLOAD — 0 when PAYLOAD contains Main's user id AND Main's email
# (the email case-insensitively), 1 otherwise. Either one alone is not Main.
#
# Containment tested with `case`, not `grep -q`: on MSYS a `grep -q` that stops reading mid-pipe
# aborts the writer, and this check answered "not Main" for a payload that plainly was
# (measured on AKASHA, 2026-09-03). A pure-bash test cannot fail that way.
wp_notion_payload_is_main() {
  local payload="$1" id email
  id="$(wp_notion_main_id)"
  email="$(wp_lower "$(wp_notion_main_email)")"
  [ -n "$payload" ] || return 1
  case "$payload" in *"$id"*) ;; *) return 1 ;; esac
  case "$(wp_lower "$payload")" in *"$email"*) return 0 ;; esac
  return 1
}

# wp_notion_other_identity PAYLOAD — name whoever a non-Main payload is bound to: the first
# email, else the first UUID, else `unrecognised-self-payload`. So a refusal is actionable
# rather than mysterious. `awk` rather than `| head -1`, for the MSYS reason above.
#
# Never prints Main's own id. The gate opens on exactly that value, so a payload carrying Main's
# id without Main's email used to be recorded as Main's id by this fallback — and the gate
# opened on a payload the check had just rejected (found while writing the #96 forgery test).
wp_notion_other_identity() {
  local other main_id
  main_id="$(wp_lower "$(wp_notion_main_id)")"
  other="$(printf '%s' "$1" | grep -Eio '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' | awk 'NR==1{print}')"
  if [ -z "$other" ]; then
    other="$(printf '%s' "$1" | grep -Eio '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' \
      | awk -v m="$main_id" 'tolower($0) != m { print; exit }')"
  fi
  case "$(wp_lower "$other")" in "$main_id") other="" ;; esac
  printf '%s' "${other:-unrecognised-self-payload}"
}

# wp_notion_record SESSION PAYLOAD — write the session's identity state file in the one format
# the gate reads: Main's id when the payload is Main's, otherwise the other identity. Prints the
# value recorded. Returns 0 (Main), 3 (not Main, recorded anyway), or 1 (nothing written: an
# empty or path-like session id, or a state directory that cannot be written).
wp_notion_record() {
  local session="$1" payload="$2" dir value rc
  case "$session" in ""|.|..|*/*|*\\*) return 1 ;; esac
  if wp_notion_payload_is_main "$payload"; then
    value="$(wp_notion_main_id)"; rc=0
  else
    value="$(wp_notion_other_identity "$payload")"; rc=3
  fi
  dir="$(wp_state_dir)/notion-identity"
  mkdir -p "$dir" 2>/dev/null || return 1
  { printf '%s\n' "$value" > "$dir/$session"; } 2>/dev/null || return 1
  printf '%s' "$value"
  return "$rc"
}

# ---------------------------------------------------------------------------- GitHub role

# wp_hook_reviewer_dir_pattern — the ERE that recognises the AI Reviewer's gh config directory
# (`~/.codex/gh-reviewer`), overridable with WP_HOOK_GH_REVIEWER_DIR_PATTERN. One definition,
# read by the identity gate (a command that names the directory) and by wp_hook_gh_role (a
# session that inherits it). Single-quoted: the class holds both separators.
wp_hook_reviewer_dir_pattern() {
  if [ -n "${WP_HOOK_GH_REVIEWER_DIR_PATTERN:-}" ]; then
    printf '%s' "$WP_HOOK_GH_REVIEWER_DIR_PATTERN"
  else
    printf '%s' '[.]codex[/\]+gh-reviewer'
  fi
}

# wp_hook_gh_role [EXPLICIT] — which end of ruling C-15.4 this session is on: prints
# `implementer`, `reviewer` or `unknown`. Call it after wp_hook_read_input.
#
# The same four signals, in the same order, as wp-codex-sop `hooks/codex-gate-github-identity.sh`,
# which decides the role for the gate:
#   1. WP_HOOK_GH_ROLE          an explicit answer always wins
#   2. EXPLICIT                 the caller's --role
#   3. GH_CONFIG_DIR            visible here and naming the reviewer's config directory
#   4. the event's cwd          inside `.code-review-runs/`, where the SOP always launches the
#                               reviewer (wp-github-sop runbook ai-review.md §2)
# None of these is host-specific, so they live here, not in an adapter.
#
# Where that adapter falls through to `implementer`, this prints `unknown`, and the caller
# decides what that means. A gate must pick a side, so the adapter picks the safe one. A
# message has a third choice: it can state both sides. An explicit value that is neither role
# is `unknown` too, because the gate refuses everything under that value.
wp_hook_gh_role() {
  local role="${WP_HOOK_GH_ROLE:-${1-}}" cwd
  case "$role" in
    implementer|reviewer) printf '%s' "$role"; return 0 ;;
    '') ;;
    *) printf 'unknown'; return 0 ;;
  esac
  if [ -n "${GH_CONFIG_DIR:-}" ] && wp_match "$GH_CONFIG_DIR" "$(wp_hook_reviewer_dir_pattern)"; then
    printf 'reviewer'; return 0
  fi
  cwd="$(wp_hook_cwd || true)"
  if [ -n "$cwd" ] && wp_match "$cwd" '[.]code-review-runs(/|$)'; then
    printf 'reviewer'; return 0
  fi
  printf 'unknown'
}

# ---------------------------------------------------------------------------- environment

# wp_var_is_set NAME — true when NAME exists in this process's environment, even if empty.
# `eval` rather than ${!name+x} so it behaves identically on bash 3.2 (macOS /bin/bash).
wp_var_is_set() {
  case "$1" in
    [A-Za-z_]*) ;;
    *) return 1 ;;
  esac
  eval "[ -n \"\${$1+x}\" ]"
}

# ---------------------------------------------------------------------------- shell text

# wp_cmd_segments CMD — split a command line into rough segments, one per line.
# Approximate by construction: matching shell text is pattern-matching, not parsing. That is
# acceptable because these hooks ADVISE a session — the merge button is gated by the forge
# (docs/05 §6) and the reviewer's writes by the sandbox. Bias is toward refusing too much.
wp_cmd_segments() {
  local s="$1"
  s="${s//&&/$'\n'}"
  s="${s//||/$'\n'}"
  s="${s//|/$'\n'}"
  s="${s//;/$'\n'}"
  s="${s//$'\r'/$'\n'}"
  printf '%s\n' "$s"
}

# wp_cmd_sets_var CMD NAME — true when CMD assigns, exports, or reads the environment
# variable NAME, in either shell.
#
# Each variable is tested BY NAME, on purpose. A check that pattern-matches GH_CONFIG_DIR
# alone misses the GH_TOKEN path entirely — and that path is the one that silently posts as
# somebody else.
#
# Matching is done with bash's own `=~` rather than `grep -q`: a `grep -q` on the reading end
# of a pipe exits as soon as it matches, and on MSYS that aborts the writing end — measured on
# AKASHA 2026-09-03, where it made this very function return the wrong answer. Anything that can
# make a guardrail answer wrongly under load is not an optimisation worth keeping.
wp_cmd_sets_var() {
  local cmd="$1" name="$2" lc lname re
  # POSIX inline prefix / assignment: `NAME=…`, `export NAME=…`, at a word boundary.
  re="(^|[[:space:];&|(])$name="
  [[ "$cmd" =~ $re ]] && return 0
  lc="$(wp_lower "$cmd")"
  lname="$(wp_lower "$name")"
  # PowerShell: $env:NAME = …  /  $env:NAME
  re='\$env:'"$lname"
  [[ "$lc" =~ $re ]] && return 0
  # PowerShell provider paths: Env:NAME, Env:\NAME (Set-Item / Remove-Item / Get-Item)
  re='env:\\?'"$lname"
  [[ "$lc" =~ $re ]] && return 0
  # .NET: [Environment]::SetEnvironmentVariable('NAME', …)
  re='setenvironmentvariable\(.'"$lname"
  [[ "$lc" =~ $re ]] && return 0
  return 1
}

# wp_lower TEXT — lowercase. `tr` reads its whole input, so it is safe on a pipe.
wp_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# wp_match TEXT ERE — bash regex match, pattern given as a variable (bash 3.2 treats a quoted
# pattern as a literal, so it must never be quoted inside [[ ]]).
wp_match() {
  local text="$1" re="$2"
  [[ "$text" =~ $re ]]
}

# wp_tokens SEGMENT — split one segment into shell words, one per line.
#
# Quote-aware, because plain whitespace splitting is not merely imprecise here — it is
# exploitable. `git -C "C:/work/repo with spaces" commit -m x` splits into tokens that no longer
# line up: the parser looks for the subcommand where a fragment of the path now sits, finds no
# `commit`, and lets a commit onto `develop` through (PR #52, finding PR52-002). Honouring
# quotes restores the grouping git itself sees.
#
# Handles single quotes (literal), double quotes, and backslash escapes.
#
# **A backslash is an escape only when what follows it says so.** The first version of this
# tokenizer treated every backslash as an escape and dropped it, which is right for POSIX and
# catastrophic for the hook's other supported shell: `git -C "C:\work\repo with spaces" commit`
# came out with its separators gone, `current_branch` could not resolve the path, and the guard
# allowed the commit — the same finding again, one shell over (PR #52, re-review of PR52-002).
# So a backslash consumes the next character only before ` " ' \ $ ` and whitespace — the
# characters an escape is actually used on — and stays literal everywhere else, which is exactly
# POSIX double-quote semantics and close enough to PowerShell, where `\` is never an escape.
#
# An unterminated quote still yields the partial token — callers treat a segment they cannot
# parse as suspicious rather than safe. No expansion is performed: `$VAR` and `*` stay as
# written, so nothing here can glob against the hook's own directory.
wp_tokens() {
  printf '%s' "$1" | awk '
    function escapes(ch) {
      return (ch == "\"" || ch == "'"'"'" || ch == "\\" || ch == "$" || ch == "`" ||
              ch == " " || ch == "\t" || ch == "\n")
    }
    { buf = (NR == 1 ? $0 : buf "\n" $0) }
    END {
      n = length(buf); i = 1; q = ""; cur = ""; started = 0
      while (i <= n) {
        c = substr(buf, i, 1)
        if (q == "") {
          if (c == " " || c == "\t" || c == "\n") {
            if (started) { print cur; cur = ""; started = 0 }
            i++; continue
          }
          if (c == "'"'"'" || c == "\"") { q = c; started = 1; i++; continue }
          if (c == "\\" && i < n && escapes(substr(buf, i + 1, 1))) {
            cur = cur substr(buf, i + 1, 1); started = 1; i += 2; continue
          }
          cur = cur c; started = 1; i++; continue
        }
        if (q == "'"'"'") {
          if (c == "'"'"'") { q = ""; i++; continue }
          cur = cur c; i++; continue
        }
        if (c == "\"") { q = ""; i++; continue }
        if (c == "\\" && i < n && escapes(substr(buf, i + 1, 1))) {
          cur = cur substr(buf, i + 1, 1); i += 2; continue
        }
        cur = cur c; i++
      }
      if (started) print cur
    }'
}

# wp_cmd_parse SEGMENT PROG [VALUE_OPTS] — when SEGMENT invokes PROG (`git`, `gh`), print its
# subcommand on the first line and every remaining argument on its own line; return 1 when the
# segment does not invoke PROG at all. VALUE_OPTS names the program's options that consume the
# following token (git's `-C`, `-c`), so a path is never mistaken for a subcommand.
wp_cmd_parse() {
  local seg="$1" prog="$2" valopts="${3-}"
  local toks=() t o
  while IFS= read -r t; do toks[${#toks[@]}]="$t"; done <<WP_EOF
$(wp_tokens "$seg")
WP_EOF

  local n=${#toks[@]} i=0 found=0
  while [ $i -lt $n ]; do
    case "${toks[$i]}" in
      *=*)                        i=$((i + 1)); continue ;;   # inline env prefix
      sudo|env|command|time|nice)  i=$((i + 1)); continue ;;
      "$prog"|"$prog.exe"|*/"$prog"|*/"$prog.exe") found=1; i=$((i + 1)); break ;;
      *) return 1 ;;
    esac
  done
  [ $found -eq 1 ] || return 1

  while [ $i -lt $n ]; do
    case "${toks[$i]}" in
      -*)
        for o in $valopts; do
          if [ "${toks[$i]}" = "$o" ]; then i=$((i + 1)); break; fi
        done
        i=$((i + 1)); continue ;;
      *) break ;;
    esac
  done
  [ $i -lt $n ] || return 1

  printf '%s\n' "${toks[$i]}"
  i=$((i + 1))
  while [ $i -lt $n ]; do printf '%s\n' "${toks[$i]}"; i=$((i + 1)); done
  return 0
}

# wp_cmd_optval SEGMENT OPT — print the token that follows OPT in SEGMENT (git's `-C <dir>`).
wp_cmd_optval() {
  local seg="$1" opt="$2" prev="" t
  while IFS= read -r t; do
    if [ "$prev" = "$opt" ]; then printf '%s' "$t"; return 0; fi
    prev="$t"
  done <<WP_EOF
$(wp_tokens "$seg")
WP_EOF
  return 1
}
