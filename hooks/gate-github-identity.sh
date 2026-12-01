#!/usr/bin/env bash
# gate-github-identity.sh — refuse a state-changing GitHub call made under the wrong identity.
#
# Ruling C-15.4 (Ry, 2026-09-02). ONE script, BOTH signs, selected by WP_HOOK_GH_ROLE:
#
#   implementer (default)  the login must NOT be the reviewer — it must be the human.
#                          Claude Code always; Codex under any profile but `review`.
#   reviewer               the login must BE the reviewer — Codex under `-p review`.
#
# The two roles are the same rule read from opposite ends, so they are one script rather than
# two: a second copy would drift, and the half that drifted would be the half nobody ran.
# wp-codex-sop's `hooks/codex-gate-github-identity.sh` decides the role and execs this.
#
# Model-neutral: reads one hook event object on stdin, decides, and says why in one line.
# Bound to PreToolUse on the shell tools (Claude: Bash / PowerShell; Codex: every tool, via the
# normalising adapter — see wp-codex-sop `hooks/`).
#
# Before any state-changing `gh` call or `git push`, all three of these must hold:
#
#   1. The command does not itself set or read a credential variable.
#   2. None of them is set in the environment the tool call will inherit.
#   3. `gh api user --jq .login` is the login this role must speak as.
#
# The role changes exactly one thing, and it is narrower than it first looks: whether an
# INHERITED GH_CONFIG_DIR is acceptable. Under `-p review` Codex's own profile sets that variable
# for every command it runs (`~/.codex/review.config.toml`, `[shell_environment_policy.set]`), so
# refusing it there would refuse the reviewer's whole job.
#
# **A GH_CONFIG_DIR the COMMAND ITSELF sets is refused in both roles**, and the distinction is
# not pedantry — it is PR #54 finding PR54-001. Exempting the variable wholesale in reviewer mode
# let the probe and the write disagree: the probe reads the inherited reviewer directory and
# answers `main-wolfpack`, while `GH_CONFIG_DIR=~/.config/gh gh pr review ...` posts through a
# different directory entirely. The gate must bind the credential it CHECKED to the credential the
# command will USE, and an inline assignment breaks that binding by construction. GH_TOKEN and
# GITHUB_TOKEN are refused in both roles and in both positions — no profile sets those, so either
# one is somebody smuggling a credential in by hand.
#
# Each variable is tested BY NAME. Pattern-matching GH_CONFIG_DIR alone — the obvious shape,
# because the reviewer's credential lives in a config directory — would miss the GH_TOKEN path
# completely: `GH_TOKEN=… gh pr review` posts as whoever owns that token and never touches a
# config directory at all. Three variables, three explicit tests.
#
# Check 3 is the one that catches what the other two cannot: a credential switched by any means
# this script never thought of. It asks GitHub who is speaking rather than inspecting how the
# credential got there — the same "verify identity by asking, not by inspecting" that the Notion
# preflight uses (docs/05 §5).
#
# Reads under the reviewer's config directory are ALLOWED, with a notice. The SOP itself runs
# `GH_CONFIG_DIR=~/.codex/gh-reviewer gh api user --jq .login` to prove the reviewer's identity
# (wp-github-sop docs/sop/machine-setup/00-preflight.md, and the post-migration runbook's
# step 1.3). A gate that refuses its own SOP's verification step gets switched off within a day.
# What is refused is that credential reaching a WRITE.
#
#   allow  exit 0
#   refuse exit 2 (WP_HOOK_DENY_EXIT), one line on stderr
#
# Config:
#   WP_HOOK_GH_ROLE             implementer (default) | reviewer
#   WP_HOOK_GH_EXPECTED_LOGIN   the human's login (default: ryan-wolfpack)
#   WP_HOOK_GH_REVIEWER_LOGIN   the AI Reviewer's login (default: main-wolfpack)
#   WP_HOOK_GH_PROBE_CONFIG_DIR run the login probe with this GH_CONFIG_DIR, set for that ONE
#                               command and never exported. Reviewer role only.
#   WP_HOOK_GH_LOGIN_TTL        seconds to cache the login per session (default 900)
#   WP_HOOK_GH_LOGIN_CMD        stub for the login probe — honoured ONLY with WP_HOOK_SELFTEST=1
set -uf

WP_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/wp-hook-lib.sh
. "$WP_HOOK_DIR/lib/wp-hook-lib.sh"

HUMAN_LOGIN="${WP_HOOK_GH_EXPECTED_LOGIN:-ryan-wolfpack}"
REVIEWER_LOGIN="${WP_HOOK_GH_REVIEWER_LOGIN:-main-wolfpack}"
LOGIN_TTL="${WP_HOOK_GH_LOGIN_TTL:-900}"
ROLE="${WP_HOOK_GH_ROLE:-implementer}"

case "$ROLE" in
  implementer)
    EXPECTED_LOGIN="$HUMAN_LOGIN"
    FORBIDDEN_LOGIN="$REVIEWER_LOGIN"
    FORBIDDEN_WHY="an implementer never posts as the AI Reviewer; the reviewer posts as itself, from Codex under \`-p review\` (C-15.4)."
    INHERITED_VARS="GH_TOKEN GITHUB_TOKEN GH_CONFIG_DIR"
    ;;
  reviewer)
    EXPECTED_LOGIN="$REVIEWER_LOGIN"
    FORBIDDEN_LOGIN="$HUMAN_LOGIN"
    FORBIDDEN_WHY="a review posted under the human's own account is not an independent review, which is the entire point of the second account (C-15.4)."
    # GH_CONFIG_DIR is absent from the INHERITED list only: the review profile sets it, and
    # refusing it here would refuse the reviewer's own credential. It stays on COMMAND_VARS.
    INHERITED_VARS="GH_TOKEN GITHUB_TOKEN"
    ;;
  *)
    printf 'wp-hooks: refused: WP_HOOK_GH_ROLE=%s is neither implementer nor reviewer. An identity gate that cannot tell which side it is on must refuse.\n' "$ROLE" >&2
    exit "${WP_HOOK_DENY_EXIT:-2}"
    ;;
esac

wp_hook_read_input

tool="$(wp_hook_tool_name || true)"
case "$tool" in
  Bash|bash|PowerShell|powershell|Shell|shell|local_shell|exec_command|"") ;;
  *) wp_allow ;;
esac

cmd="$(wp_hook_command || true)"
[ -n "$cmd" ] || wp_allow

# --------------------------------------------------------------- what kind of call is this?

# `gh` nouns whose verbs change state on GitHub. `gh auth` is deliberately absent: it writes a
# credential file, not the forge, and installing the reviewer's PAT is a documented setup step.
GH_WRITE_VERBS="create edit merge close reopen ready review comment delete transfer pin unpin
lock unlock rename archive fork sync run enable disable cancel rerun set upload develop clone
add remove restore approve"

# `gh api` writes without ever saying POST.
#
# The obvious classifier — look for `-X POST` — passes `gh api repos/o/r/issues/1/comments
# -f body=hi` straight through, and that call posts a comment: gh switches the method to POST as
# soon as a request parameter is present (PR #52, finding PR52-001). So a body parameter *is* the
# method. Both flag spellings are accepted (`-X POST`, `--method=post`), case-insensitively.
#
# `gh api graphql` is the partial exception: `-f query=…` is how a plain read is written there,
# so the mere presence of a request parameter cannot mean "write" as it does everywhere else.
#
# But the exemption only ever held for an operation spelled ON THE COMMAND LINE, where the test
# above can see the word `mutation`. A body the hook cannot read cannot be *proven* a read, and
# gh offers two ways to hand it one: `--input <file>` (or `--input -`, from stdin) carries the
# whole request, and `-f query=@file` carries a single field. In both, `mutation` lives in the
# file and never appears in the segment — so the graphql exemption used to wave the call
# through with neither the identity probe nor the forbidden-environment refusal run at all
# (PR #56, finding PR56-001). An unreadable body is therefore classified as a WRITE: the gate
# may cost an operator one explicit method flag on a file-backed read, and that is the correct
# side to be wrong on for a guard whose failure mode is a write under the wrong identity.
api_is_write() {
  local seg="$1" parsed="$2" lc first
  lc="$(wp_lower "$seg")"

  wp_match "$lc" '(-x|--method)(=|[[:space:]]+)(post|patch|put|delete)' && return 0
  case "$lc" in *mutation*) return 0 ;; esac

  first="$(printf '%s' "$parsed" | sed -n 2p)"
  if [ "$first" = "graphql" ]; then
    # A whole request read from a file or from stdin — opaque here, so: write.
    wp_match "$lc" '(^|[[:space:]])--input([=[:space:]]|$)' && return 0
    # A field whose value is `@something` is read from a file by gh — equally opaque: write.
    wp_match "$lc" '(^|[[:space:]])(-f|--field|--raw-field)(=|[[:space:]]+)[^[:space:]]*@' && return 0
    return 1
  fi

  # Any request parameter implies a body, and a body implies POST. Unanchored on the right so
  # `-fbody=hi` counts as much as `-f body=hi`.
  wp_match "$lc" '(^|[[:space:]])(-f|--field|--raw-field|--input)' && return 0
  return 1
}

gh_write_in_segment() {
  local seg="$1" parsed noun verb a
  parsed="$(wp_cmd_parse "$seg" gh)" || return 1
  noun="$(printf '%s' "$parsed" | sed -n 1p)"
  case "$noun" in
    api)
      if api_is_write "$seg" "$parsed"; then printf 'api'; return 0; fi
      return 1 ;;
    auth) return 1 ;;
  esac
  for a in $(printf '%s' "$parsed" | tail -n +2); do
    case "$a" in -*) continue ;; esac
    for verb in $GH_WRITE_VERBS; do
      if [ "$a" = "$verb" ]; then printf '%s %s' "$noun" "$a"; return 0; fi
    done
  done
  return 1
}

git_push_in_segment() {
  local seg="$1" parsed
  parsed="$(wp_cmd_parse "$seg" git '-C -c --exec-path --namespace')" || return 1
  [ "$(printf '%s' "$parsed" | sed -n 1p)" = "push" ] || return 1
  printf 'git push'
  return 0
}

action=""
while IFS= read -r segment; do
  [ -n "$segment" ] || continue
  if a="$(gh_write_in_segment "$segment")"; then action="gh $a"; break; fi
  if a="$(git_push_in_segment "$segment")"; then action="$a"; break; fi
done <<WP_EOF
$(wp_cmd_segments "$cmd")
WP_EOF

# --------------------------------------------------------------- the reviewer's config dir

reviewer_dir_pattern="$(wp_hook_reviewer_dir_pattern)"
touches_reviewer_dir=0
if wp_match "$cmd" "$reviewer_dir_pattern"; then touches_reviewer_dir=1; fi

if [ -z "$action" ]; then
  if [ $touches_reviewer_dir -eq 1 ] && [ "$ROLE" = "implementer" ]; then
    wp_warn "notice: this command reads the AI Reviewer's gh config directory. That is allowed for the SOP's identity probe (\`gh api user --jq .login\`) and nothing else — a write under that credential is refused."
  fi
  wp_allow
fi

# --------------------------------------------------------------- 0. what the reviewer may not do
#
# The reviewer reads and posts reviews. It never pushes (PR #54, finding PR54-002), and this is
# refused BEFORE the identity probe rather than after it, because the probe cannot answer the
# question a push raises. `gh` authenticates through GH_CONFIG_DIR; **git does not** — on this
# box `credential.helper=manager` over HTTPS, an entirely separate credential chain that no
# `gh api user` call inspects. So a reviewer-role push that passed the probe would have been
# waved through on evidence about a different credential than the one it was going to use.

if [ "$ROLE" = "reviewer" ] && [ "$action" = "git push" ]; then
  wp_deny "refused (git push): the AI Reviewer reviews and never pushes. \`git\` authenticates through its own credential helper, not through the reviewer's gh config directory, so no identity probe can vouch for this (C-15.4)."
fi

# --------------------------------------------------------------- 1. the command's own env
#
# ALL THREE variables, in BOTH roles. An inline assignment is the one shape that can make the
# probe and the write disagree: the gate asks `gh` who it is using the inherited environment,
# then the command overrides that environment for itself. Whatever the role, the credential this
# gate checked has to be the credential the command uses (PR #54, finding PR54-001).

COMMAND_VARS="GH_TOKEN GITHUB_TOKEN GH_CONFIG_DIR"
for v in $COMMAND_VARS; do
  if wp_cmd_sets_var "$cmd" "$v"; then
    wp_deny "refused ($action): the command sets or reads \$$v. A state-changing GitHub call runs under the credential this session was verified on — never one supplied inline, which would make the identity that was checked and the identity that acts two different things (C-15.4)."
  fi
done

if [ $touches_reviewer_dir -eq 1 ] && [ "$ROLE" = "implementer" ]; then
  wp_deny "refused ($action): the command combines the AI Reviewer's gh config directory with a write. An implementer never posts as $REVIEWER_LOGIN — only Codex under \`-p review\` does (C-15.4)."
fi

# --------------------------------------------------------------- 2. the inherited environment

for v in $INHERITED_VARS; do
  if wp_var_is_set "$v"; then
    wp_deny "refused ($action): \$$v is set in this session's environment, so \`gh\` would authenticate as whoever that credential belongs to. Unset it and restart the session (C-15.4)."
  fi
done

# --------------------------------------------------------------- 3. ask GitHub who is speaking

login_probe() {
  if [ "${WP_HOOK_SELFTEST:-0}" = "1" ] && [ -n "${WP_HOOK_GH_LOGIN_CMD:-}" ]; then
    # Test seam. Honoured only under WP_HOOK_SELFTEST, which the installed adapter never sets:
    # a guardrail whose stub is reachable in production is not a guardrail.
    sh -c "$WP_HOOK_GH_LOGIN_CMD" 2>/dev/null
    return $?
  fi
  # `env NAME=…` sets the variable for THIS ONE command. Never exported: an export would leak
  # the reviewer's credential into everything else the hook and its children run.
  if [ "$ROLE" = "reviewer" ] && [ -n "${WP_HOOK_GH_PROBE_CONFIG_DIR:-}" ]; then
    env GH_CONFIG_DIR="$WP_HOOK_GH_PROBE_CONFIG_DIR" gh api user --jq .login 2>/dev/null
    return $?
  fi
  gh api user --jq .login 2>/dev/null
}

session="$(wp_hook_session_id || true)"
cache=""
login=""
now="$(date +%s 2>/dev/null || printf '0')"

if [ -n "$session" ] && [ "${WP_HOOK_SELFTEST:-0}" != "1" ]; then
  # The role is part of the cache key: the two roles ask a different `gh` (a different config
  # directory) and must never read each other's answer back.
  cache="$(wp_state_dir)/gh-login/$session.$ROLE"
  if [ -f "$cache" ]; then
    cached_at="$(head -n 1 "$cache" 2>/dev/null || printf '0')"
    cached_login="$(sed -n 2p "$cache" 2>/dev/null || true)"
    case "$cached_at" in
      ''|*[!0-9]*) cached_at=0 ;;
    esac
    if [ -n "$cached_login" ] && [ "$now" -ge "$cached_at" ] &&
       [ $((now - cached_at)) -lt "$LOGIN_TTL" ]; then
      login="$cached_login"
    fi
  fi
fi

if [ -z "$login" ]; then
  login="$(login_probe || true)"
  if [ -n "$login" ] && [ -n "$cache" ]; then
    mkdir -p "$(dirname "$cache")" 2>/dev/null || true
    printf '%s\n%s\n' "$now" "$login" > "$cache" 2>/dev/null || true
  fi
fi

if [ -z "$login" ]; then
  wp_deny "refused ($action): \`gh api user --jq .login\` returned nothing, so this session's GitHub identity is unknown. An identity gate that cannot tell must refuse. Run \`gh auth login\` and retry."
fi

# The forbidden login is named separately from "not the expected one" because it is the case
# worth its own sentence: it is not a misconfiguration, it is the two identities crossing.
if [ "$login" = "$FORBIDDEN_LOGIN" ]; then
  wp_deny "refused ($action): this session is authenticated as $login and its role is $ROLE — $FORBIDDEN_WHY"
fi

if [ "$login" != "$EXPECTED_LOGIN" ]; then
  wp_deny "refused ($action): authenticated as '$login', expected '$EXPECTED_LOGIN' for role $ROLE. Work under the identity this role speaks as, or set WP_HOOK_GH_EXPECTED_LOGIN / WP_HOOK_GH_REVIEWER_LOGIN on a box where that is a different account."
fi

wp_allow
