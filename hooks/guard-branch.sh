#!/usr/bin/env bash
# guard-branch.sh — refuse a commit or a push aimed at a protected branch.
#
# Model-neutral: reads one hook event object on stdin, decides, and says why in one line.
# Bound to PreToolUse on the shell tool (Claude: Bash / PowerShell; Codex: its shell tool).
#
# The rule it enforces is the Wolfpack GitHub SOP's permanent-branch rule: `main` and `develop`
# are never committed to or pushed to directly — work lands on `prefix/issue-slug`, through a
# PR, squash-merged. The forge already rejects the push (`sop-develop`'s "changes must be made
# through a pull request"), which is the real enforcement; this hook moves the refusal from
# *after* a commit exists to *before* one is written, where it is cheap to obey.
#
#   allow  exit 0
#   refuse exit 2 (WP_HOOK_DENY_EXIT), one line on stderr
#
# Config:
#   WP_HOOK_PROTECTED_BRANCHES  space-separated (default: "main develop")
set -uf

WP_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/wp-hook-lib.sh
. "$WP_HOOK_DIR/lib/wp-hook-lib.sh"

PROTECTED="${WP_HOOK_PROTECTED_BRANCHES:-main develop}"

wp_hook_read_input

tool="$(wp_hook_tool_name || true)"
case "$tool" in
  Bash|bash|PowerShell|powershell|Shell|shell|local_shell|exec_command|"") ;;
  *) wp_allow ;;
esac

cmd="$(wp_hook_command || true)"
[ -n "$cmd" ] || wp_allow

# The event's cwd is IMMUTABLE. A `git -C <dir>` applies to its own segment and to nothing else:
# it does not change the shell's working directory, so letting it leak forward made
# `git -C /some/feature-repo status; git commit -m x` check the feature repository's branch while
# the commit landed on the event's `develop` (PR #52, finding PR52-003).
event_cwd="$(wp_hook_cwd || true)"

is_protected() {
  local b="$1" p
  b="${b#refs/heads/}"
  for p in $PROTECTED; do
    if [ "$b" = "$p" ]; then return 0; fi
  done
  return 1
}

# The branch a commit would land on / an argument-less push would target. Empty when the
# directory is not a work tree — in which case there is no branch to protect and no refusal to
# make; the identity gates are the ones that fail closed, not this one.
current_branch() {
  local dir="${1:-.}" b
  [ -n "$dir" ] || dir="."
  [ -d "$dir" ] || return 1
  # symbolic-ref, not rev-parse: it still names the branch in a repository with no commits yet,
  # which is exactly when a first commit lands straight on `develop`.
  b="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 1
  [ -n "$b" ] || return 1
  printf '%s' "$b"
}

# A segment that plainly runs git with `commit` or `push` among its words, but that the parser
# could not classify. `echo "git push origin develop"` does not qualify — quoting keeps that one
# token — so the net catches shapes like `xargs git commit`, not prose about git.
segment_looks_like_git_write() {
  local seg="$1" t has_git=0 has_write=0
  while IFS= read -r t; do
    case "$t" in
      git|git.exe|*/git|*/git.exe) has_git=1 ;;
      commit|push) has_write=1 ;;
    esac
  done <<EOF
$(wp_tokens "$seg")
EOF
  [ $has_git -eq 1 ] && [ $has_write -eq 1 ]
}

while IFS= read -r segment; do
  [ -n "$segment" ] || continue

  if ! parsed="$(wp_cmd_parse "$segment" git '-C -c --exec-path --namespace')"; then
    # Safety net: a segment that invokes git with `commit` or `push` in it, which the parser
    # could not classify, is refused rather than waved through. An unparseable git command is the
    # one case where "I could not tell" must not mean "allow".
    if segment_looks_like_git_write "$segment"; then
      wp_deny "refused: this segment invokes \`git\` with commit/push in it but could not be parsed safely, so the target branch is unknown. Run it as a plain command the guard can read."
    fi
    continue
  fi
  sub="$(printf '%s' "$parsed" | sed -n 1p)"
  args="$(printf '%s' "$parsed" | tail -n +2)"

  # `git -C <dir>` scopes THIS segment only — never the next one.
  seg_dir="$(wp_cmd_optval "$segment" -C || true)"
  if [ -n "$seg_dir" ]; then
    seg_cwd="$(printf '%s' "$seg_dir" | sed 's|\\|/|g')"
  else
    seg_cwd="$event_cwd"
  fi

  case "$sub" in
    commit)
      branch="$(current_branch "$seg_cwd" || true)"
      if [ -n "$branch" ] && is_protected "$branch"; then
        wp_deny "refused: \`git commit\` on the protected branch '$branch'. Cut a branch (prefix/issue-slug) and open a PR — the SOP's permanent branches are never committed to directly."
      fi
      ;;
    push)
      # options first, then remote, then refspecs
      saw_remote=0
      targets=""
      delete=0
      skip_next=0
      while IFS= read -r a; do
        [ -n "$a" ] || continue
        if [ $skip_next -eq 1 ]; then skip_next=0; continue; fi
        case "$a" in
          --delete|-d) delete=1; continue ;;
          --all|--mirror)
            wp_deny "refused: \`git push $a\` would push every ref, including $PROTECTED. Push one feature branch explicitly."
            ;;
          --repo|-o|--push-option|--receive-pack|--exec) skip_next=1; continue ;;
          -*) continue ;;
        esac
        if [ $saw_remote -eq 0 ]; then saw_remote=1; continue; fi
        targets="$targets $a"
      done <<EOF
$args
EOF

      if [ -z "$targets" ]; then
        branch="$(current_branch "$seg_cwd" || true)"
        if [ -n "$branch" ] && is_protected "$branch"; then
          wp_deny "refused: \`git push\` with no refspec would push the protected branch '$branch'. Push your feature branch and open a PR."
        fi
        continue
      fi

      for spec in $targets; do
        spec="${spec#+}"
        case "$spec" in
          *:*) dst="${spec##*:}" ;;
          HEAD) dst="$(current_branch "$seg_cwd" || true)" ;;
          *)    dst="$spec" ;;
        esac
        [ -n "$dst" ] || continue
        if is_protected "$dst"; then
          if [ $delete -eq 1 ]; then
            wp_deny "refused: \`git push --delete\` targets the protected branch '${dst#refs/heads/}'."
          fi
          wp_deny "refused: \`git push\` targets the protected branch '${dst#refs/heads/}'. Push a feature branch and open a PR — \`develop\` and \`main\` only move through a merged PR."
        fi
      done
      ;;
  esac
done <<EOF
$(wp_cmd_segments "$cmd")
EOF

wp_allow
