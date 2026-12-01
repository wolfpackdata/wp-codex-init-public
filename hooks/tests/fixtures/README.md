# Fixtures

One JSON file per event shape the hooks read, exactly as Claude Code delivers it on stdin.
`run-dry-tests.sh` feeds these to the scripts; the branch-guard cases are built by the test
instead, because they need a real repository path in `cwd` and a temporary repository is created
per run.

`sessionstart-review-run.json` is a SessionStart event whose `cwd` is a Windows-style path
inside `.code-review-runs/`. That is where the SOP launches the AI Reviewer, so the preflight
must infer the `reviewer` role from it (#73).

`session_id` is `dry-test-session` throughout, so the test can plant matching state under
`WP_HOOK_STATE_DIR` and remove it again.
