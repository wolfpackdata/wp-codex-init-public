# Changelog

All notable changes to this project are documented here.
Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) · Versioning: [SemVer](https://semver.org/).

## [Unreleased]

### Changed
- **One Codex CLI per box, and Verify fails on a pre-release or below-minimum build** (#106, absorbing #78). `Resolve-CodexCli.ps1` and both `codex` shims now resolve one source in a documented order. The stable standalone CLI (`%APPDATA%\npm\codex.cmd`) comes first, then `$env:CODEX_CLI_PATH`, then the app's bundled `codex.exe` from its MSIX package. The legacy `%LOCALAPPDATA%\OpenAI\Codex\bin\<hash>` builds are no longer resolved. `Verify-CodexSetup.ps1` check 1 fails when the resolved CLI is a pre-release or below `-MinimumCodexVersion` (default `0.175.0`, the npm `latest` on 2026-12-09). It warns when another Codex CLI is on PATH, naming every entry with its version. `Install-CodexShims.ps1` puts the shim directory first on the user PATH, moving it if present. It also copies `rg.exe` from the npm package or the app package. docs/01 records the layout measured on MENTAT and the Admin's procedure for moving a box to stable.

### Fixed
- **The review profile pins a current model** (#105). `gpt-5.6-terra` was hidden in the model cache and retires 2026-12-23. The reviewer now runs `gpt-6.2-astra` at `high`, and `review_model` is set to the same slug so `/review` matches. `Install-CodexProfiles.ps1` leaves a base `config.toml` `model` pin alone but recommends removing it. The profile validator's effort allowlist is now `low, medium, high, xhigh, max, ultra`; `minimal` is gone. `Verify-CodexSetup.ps1` warns when a pinned model is missing from the CLI's model cache or marked hidden/legacy there.
- **The Notion write gate and identity recorder fire for every Notion server name** (#101). The Claude adapters' matchers were `^mcp__notion__` (gate) and `^mcp__notion__notion-fetch$` (recorder), which match only a local server named `notion`. The claude.ai connector's tools are `mcp__claude_ai_Notion__notion-*`, and the desktop app loads it under an auto-generated id (`mcp__<uuid>__notion-*`). Claude Code filters on the matcher before it runs a script, so on those paths neither hook ran: Notion writes were not gated, and fetching `self` recorded nothing. The matchers are now `^mcp__(notion__|.+__notion-)` and `^mcp__.+__notion-fetch$` in both adapters. `run-dry-tests.sh` checks each adapter's matchers as regexes against the server-name forms and against names that must not match, and sends connector-named events through the gate and the recorder. The Codex adapter's matcher (`notion`, unanchored, in `wp-codex-sop`) already matched every server name.

## [1.1.0] — 2026-12-07

Round report: [`docs/reports/v1.1.0-report.md`](docs/reports/v1.1.0-report.md) — the deep record for this round (issues, PRs, verification, follow-ups).

A minor release. Its highest-impact change is a new feature, the public-facing copy (#92). It also makes Notion writes work in auto mode (#96) and gets the Codex toolchain running inside the elevated Windows sandbox (#80).

### Added
- **A public-facing copy of this repo** (#92). A generator publishes a filtered, redacted, history-free snapshot to `wolfpackdata/wp-codex-init-public`. A workflow re-runs it on every push to `develop`, and a runbook covers it.

### Changed
- **The PR template mirrors the `Delivers:` / `Refs` lines** from wp-github-sop#198 (#88). It no longer says `fixed-on-develop` comes from the `Refs` lines.

### Fixed
- **Python, `uv` and `pwsh` run inside the elevated Codex sandbox, and the envelope check notices when they don't** (#80). docs/01 installs the toolchain machine-scope, with the measured corrections for `uv`'s per-user ACL, Python's per-user to all-users switch, and `pwsh`'s `$PSHOME` PATH prepend. `Verify-CodexSetup.ps1 -Envelope` gains a toolchain probe, and troubleshooting has entries keyed on the real error strings.
- **Notion writes work in auto mode: a `PostToolUse` hook records the identity preflight** (#96). The Notion gate's precondition used to be an agent-run command, piping the agent's own `fetch self` output into `record-notion-identity.sh`, and auto mode's safety classifier blocked it, so every Notion write in the session was refused. The new `hooks/record-notion-identity-hook.sh` (matcher `^mcp__notion__notion-fetch$`, wired in both Claude adapters) records the identity from the real root-level `tool_response` of a fetch of `self` only. It never blocks the fetch, fails open on recording while the gate still fails closed on writing, and returns `additionalContext` naming a non-Main identity and its recovery. The recorder and the hook share one containment check (`wp_notion_payload_is_main`, `wp_notion_record` in `lib/wp-hook-lib.sh`). On Claude hosts the session preflight and the gate's denial now say "fetch `self`; the hook records it", with the manual pipe named only as the fallback. Codex (`WP_HOOK_HOST=codex`) keeps the manual recorder.
- **A `self` payload carrying Main's id without Main's email no longer opens the gate.** The check rejected it, but the not-Main fallback recorded the first UUID it found, Main's own id, which is exactly the value the gate opens on. Found while writing the #96 forgery test. Affected the manual recorder too.
- **The hooks read host-supplied fields at the event's root only** (#96 review, PR97-001). `session_id`, `tool_name` and `cwd` used to be read at any depth, so a copy nested in the agent-controlled `tool_input`, placed before the root key, was the one used. A Notion write from an unverified session could borrow a verified session's record, or pass itself off as a read. `wp_hook_session_id`, `wp_hook_tool_name` and `wp_hook_cwd` now use a root-only reader (`wp_json_top_str`). `command`, which lives inside `tool_input`, keeps the any-depth lookup.

## [1.0.1] — 2026-09-16

Round report: [`docs/reports/v1.0.1-report.md`](docs/reports/v1.0.1-report.md) — the deep record for this round (issues, PRs, verification, follow-ups).

A single-fix patch release. It restores the AI-review stage on every box whose Codex SessionStart hooks run.

### Fixed
- **The session preflight no longer tells the AI Reviewer that its own verdict is refused** (#73).
  Every session, the reviewer's included, used to be told the implementer's end of ruling C-15.4:
  a state-changing `gh` call is refused unless the login is the human. Once the Codex hooks ran,
  the reviewer believed that line and never submitted its verdict, though no hook refused
  anything. The GitHub line now follows the session's role:
  - **Implementer:** the original line, byte for byte.
  - **Reviewer:** writes go out as `main-wolfpack`, submitting the verdict is expected, and `git push` is refused.
  - **Unknown:** both ends of the rule.

  The role comes from a shared `wp_hook_gh_role` helper. It checks `WP_HOOK_GH_ROLE`, then `--role`, then a `GH_CONFIG_DIR` that names the reviewer's directory, then a `.code-review-runs/` working directory. The Claude adapters now pass `--role implementer`.

## [1.0.0] — 2026-09-13

Round report: [`docs/reports/v1.0.0-report.md`](docs/reports/v1.0.0-report.md) — the deep record for this round (issues, PRs, verification, follow-ups).

Everything since `v0.1.0`: the post-migration Round B work (#51, #53, #57), which reached `main`
in release PR #56 under `[Unreleased]` without a version of its own, and the 2026-09-11 fix round
(#59, #60, #61, #62, #37, #68). The Admin sized the round **major** on 2026-09-12.

### Added
- **The guardrails exist as hooks now — model-neutral scripts plus thin per-model adapters**
  (#51). Claude Code and Codex expose essentially the same event vocabulary, so the whole
  decision lives in one Bash script per rule and the adapter is only the binding (which event,
  which tool matcher, which interpreter path). Three gates, each built for a mistake that is
  invisible until after it lands: a **branch guard** (no `git commit` / `git push` onto `main`
  or `develop` — the forge rejects the push, by which time the commits are on the wrong branch);
  a **Notion identity gate** (no Notion *write* until the session has run the SOP's rule A6
  preflight and recorded the raw `self` output — `Created by` cannot be corrected afterwards);
  and the **GitHub identity gate** of ruling C-15.4 (no state-changing `gh` call or `git push`
  unless `gh api user --jq .login` is the human **and** `GH_TOKEN`, `GITHUB_TOKEN`,
  `GH_CONFIG_DIR` are *each* unset — pattern-matching `GH_CONFIG_DIR` alone misses the
  `GH_TOKEN` path entirely, which posts as somebody else without touching a config directory).
  Reads under the reviewer's config dir stay allowed, with a notice: the SOP's own identity
  probe is one, and a gate that refuses its own verification step gets switched off within a
  day. **Nothing is installed** — the scripts are inert until a `settings.json` names them, per
  box, one hook at a time, with Ry's sign-off.
- **`docs/08` — the shared event vocabulary** (#51): which events both models expose, where they
  differ (Codex gates hooks behind a `trusted_hash`; Claude
  selects tools by a regex matcher and blocks **only** on `exit 2` — any other non-zero is a
  non-blocking error and the tool call proceeds), and what stays deliberately asymmetric: the
  ` [codex]` attribution lint is Codex-only, because Claude's correct behaviour is the *absence*
  of the marker and absence cannot be forgotten. Mirroring the mechanism would produce a hook
  that always passes, which is worse than no hook. Written down so a later session does not
  "fix" it.
- **`hooks/tests/run-dry-tests.sh`** (#51) — 36 cases, every script driven by fixture stdin,
  self-contained: temporary state dir, throwaway repositories, the three credential variables
  set **per command with `env`** and never exported, and one live case that asks the real `gh`
  who you are.

### Changed
- **The `review` profile pins its model to `gpt-5.6-terra`, at high reasoning effort** (#59, PR
  #63). Reviews are low-volume and high-consequence, so the depth stays in the reasoning setting,
  and the frontier model in the base config is kept for interactive work. `research` and `write`
  are unchanged. Measured on MENTAT: `Install-CodexProfiles.ps1` published the rendered profile,
  `-Validate` passed all three, and a confined `codex exec -p review` run reported
  `model: gpt-5.6-terra`, `reasoning effort: high`, authenticated as `main-wolfpack`, and wrote
  only inside its run folder.
- **The GitHub identity gate is one script with two signs, not one sign and a promise** (#53).
  `WP_HOOK_GH_ROLE` selects which end of ruling C-15.4 a session is on: `implementer` (the
  default — the login must **not** be the reviewer) or `reviewer` (it must **be**). Everything
  else is shared: the write classifier, the tokenizer, the three variable tests, the probe. The
  role also decides which variables count as smuggled credentials, and that part is forced —
  under `-p review` Codex's own profile sets `GH_CONFIG_DIR` for every command it runs, so
  refusing it there would refuse the reviewer's whole job; `GH_TOKEN` and `GITHUB_TOKEN` stay
  refused in **both** roles, because no profile sets those. **Anything supplied inline in the
  command is refused in both roles too**, `GH_CONFIG_DIR` included: exempting it wholesale in
  reviewer mode let the probe read the inherited reviewer directory while the write went through
  a different one, so the credential that was checked and the credential that acted came apart
  (PR #54, finding PR54-001). And **the reviewer never pushes** — `git push` is refused in that
  role before the probe runs, because `git` authenticates through its own credential helper and
  no `gh api user` call can vouch for it (PR54-002). An unrecognised role refuses rather than
  guessing. `WP_HOOK_GH_PROBE_CONFIG_DIR` lets the reviewer role ask `gh` who it is through
  the reviewer's config directory, set **per command with `env`** and never exported.
- **`docs/08` §3 rewritten from measurement** (#53). The Codex column's four *not verified*
  cells are closed against `codex-cli 0.152.1`: hooks are declared in `~/.codex/hooks.json` **or**
  `[hooks]` in `config.toml` (and again per repo under `.codex/`, where all matching layers run);
  the matcher is the same tool-name regex Claude Code uses; and the refusal convention is
  **identical** — `exit 2` plus one line on stderr — which is not a coincidence, because Codex's
  hook system is an implementation of Claude Code's contract, down to a comment in its own binary
  citing what "Claude requires". Also corrected: `TurnStart` / `TurnEnd` are **not** hook events
  (they are session events whose names happened to appear in the binary — the ordinary failure of
  measuring by grep), `Notification` is Claude-only, and Codex adds `PermissionRequest`,
  `PostCompact`, `SubagentStart` and `Interrupt`. `docs/04` and `docs/05` carried the same wrong
  claim and are corrected with it.
- **The shell tool's two shapes, and which one is authoritative** (#53). The published hook
  contract says a shell call reaches `PreToolUse` as `tool_name: "Bash"` with the command under
  `tool_input.command`; a real session's rollout shows the *model-facing* call as `tool_name:
  "exec"` with JavaScript calling `tools.exec_command({"cmd": …})`. Those are different layers,
  Codex normalises between them, and the first is the one a hook sees. An earlier draft of this
  page reported the rollout as the hook payload — the same measuring-by-grep failure it warns
  about, committed while writing the warning (PR #54, finding PR54-003). Which shape actually
  arrives cannot be verified until a hook is enabled, which is Ry's call, so the Codex adapter in
  `wp-codex-sop` handles **both** and claims neither.
- **`hooks/tests/run-dry-tests.sh` — 67 cases**, up from 36 (#53), including both directions of
  the reviewer role and a **live pair**: the real `gh` answering as the human, and the real `gh`
  answering as `main-wolfpack` through the reviewer's config directory. Task 15's criterion is
  that both wrong-identity cases refuse and both right ones pass; that is now demonstrated
  rather than asserted.

### Fixed
- **The Notion identity gate's recovery names the host's own CLI** (#68, PR #69).
  `gate-notion-identity.sh`'s wrong-identity denial and `record-notion-identity.sh`'s not-Main
  message both said *"Re-authorise with `claude mcp login notion --no-browser`"* on every host,
  and on a Codex session that advice leaves Codex bound to the wrong identity, so the next write
  is refused again. A helper in the neutral library, `wp_hook_notion_recovery`, reads
  `WP_HOOK_HOST` (`claude` by default, `codex` when the Codex adapter sets it, anything else names
  both), and both messages take their sentence from it, so the two cannot drift. The decision stays
  host-neutral; only the recovery is per host. `hooks/tests/run-dry-tests.sh` gains six per-host
  cases — **81** in all — and `hooks/README.md` documents the variable.
- **`-Envelope` no longer reports a healthy quarantine as broken** (#61, PR #64). It passed a
  multi-line here-string prompt to `codex.cmd` as an argument; the batch shim mangled it, the
  reviewer never wrote `manifest.md`, and check 11 failed on a correctly installed reviewer. One
  helper, `Invoke-CodexPrompt`, now delivers every prompt `Verify-CodexSetup.ps1` sends (checks 5,
  10 and 11) on **stdin**, which `cmd.exe` passes through untouched, so the prompt arrives intact
  whichever shim PATH resolves; the closed pipe still gives `codex exec` its EOF. Measured on
  MENTAT: `(a) FAILED: no manifest.md` before, `PASSED, 0 failures` after.
- **The token-collision check no longer calls an absent reviewer credential a collision** (#60,
  PR #65). With an empty reviewer config dir, `gh auth token` falls through to the OS credential
  manager — keyed by hostname, not by config dir — and returns the **human's** token, so both reads
  matched and the check told the operator to restore a credential that was never lost. The
  file-based check now records whether the reviewer's token is on disk, and the collision check
  refuses to compare until it is, pointing at `Install-ReviewerToken.ps1` instead. The new branch
  returns before either token is read.
- **`-Recite` accepts a correct FINDINGS answer** (#62, PR #66). One negation pattern served all
  four answers, and its `only` — there to catch the BLOCKS wrong answer *"P0 only; P1 does not
  block"* — rejected the correct *"…GitHub issues only for P0/P1 findings outside that PR's
  scope"*, then told the operator to re-sync a contract that was already right. The judge is now a
  function, `Test-Recitation`, with a per-question reject pattern. `Test-Scripts.ps1` gains a fifth
  check that lifts it by AST and runs eight fixture answer sets with known verdicts; with `only`
  put back into the shared pattern, that check fails and the script exits 1.
- **`Test-Scripts.ps1`'s closing line names only what ran** (#37, PR #67). On a host without `gh`
  it printed `[SKIP]` for the gh guard rows and then asserted *"the native-stderr guards hold"*,
  exit 0 — the skip restated as a pass. Every skip site now records itself, and when anything was
  skipped the line ends with `NOT EXERCISED: …` naming it; when nothing was, the wording is
  byte-for-byte unchanged. `-SkipNameCheck` no longer claims the name-collision check passed. The
  exit code is unchanged.
- **Two guards that reported success on the input they exist to catch** (#57), both found by the
  AI review of the release PR #56 and both reproduced before being touched.

  **The GitHub identity gate let a file-backed GraphQL mutation through.**
  `hooks/gate-github-identity.sh` exempted `gh api graphql` from the "a request parameter means a
  write" rule, correctly — `-f query='query { … }'` is how an ordinary GraphQL *read* is spelled.
  But the exemption only ever held for an operation written on the command line, where the
  classifier can see the word `mutation`. `--input payload.json`, `--input -` and
  `-f query=@op.graphql` all carry the operation in a **file**, so the word never appeared in the
  segment and the call was waved through as a read — with neither the identity probe nor the
  `GH_TOKEN` / `GH_CONFIG_DIR` refusal run at all. A body the hook cannot read is no longer
  assumed to be a read: it is classified as a write. Eight cases were added to
  `hooks/tests/run-dry-tests.sh`, and they fail seven-for-seven against the previous hook. The
  `@file` fixtures are named `op.graphql` on purpose — a fixture called `mutation.graphql`
  passes against the *unfixed* hook, because the classifier matches that word anywhere in the
  segment, and a test that cannot fail is not a test.

  **The Windows `codex` shim swallowed its child's exit code.** The generated `codex.cmd` closed
  its `if exist (...)` block with `exit /b %ERRORLEVEL%`, and `cmd.exe` expands `%VAR%` when it
  *parses* a parenthesised block — before the child has run. The shim therefore returned the
  errorlevel from before the call: 0. Because `Resolve-CodexCli.ps1` prefers PATH, and PATHEXT
  order makes that the `.cmd`, `Install-CodexProfiles.ps1 -Validate -Deep` — this repo's
  documented authoritative profile check — printed `[ OK ]` for a profile Codex had just
  rejected out loud. The batch text is now generated by a separate `New-ShimBody` function that
  resolves into a variable and invokes the child as the file's **last** command, so there is no
  percent-expansion left to get wrong; `Test-Scripts.ps1` gained a fourth check that renders that
  exact text (by AST, never re-typed) against a throwaway child and asserts all three outcomes —
  failure, success, and not-found. The POSIX shim beside it never had the bug: `exec` replaces
  the process.

  Fixing the generator does not repair a shim already installed on a box, so `-Validate -Deep`
  now **proves the exit-code channel before trusting it** — one invalid-option probe, no model
  turn — and refuses to certify any profile when a zero comes back, naming
  `Install-CodexShims.ps1` as the remedy. On AKASHA, which still carries the old shim, that guard
  fires today.
- Three portability traps, measured on AKASHA while building the above (#51): **`jq` is not on
  the PATH** of a stock Git Bash, so JSON is parsed by a small awk scanner in the hook library;
  **`bash` is not on the Windows PATH**, so the Windows adapter names Git's `bash.exe`
  absolutely, and a hook command of `bash script.sh` would have silently never run; and
  **`printf … | grep -q` aborts the writer on MSYS**, which made the identity recorder answer
  "not Main" for a payload that plainly was Main — containment is now pure-bash `case`, regexes
  are bash `=~`, and unavoidable pipes are consumed whole (`sed -n 1p`, never `head -1`).

## [0.1.0] — 2026-09-03

Round report: [`docs/reports/v0.1.0-report.md`](docs/reports/v0.1.0-report.md) — the deep record for this round (issues, PRs, verification, follow-ups).

### Changed
- **`docs/07` widened from one mechanism into the GitHub binding itself** (#45). The page was
  scoped to a single question — how a sandboxed `gh` gets a credential it can read — and answered
  none of the four a reader arrives with, while its closing section still argued *"there is no
  machine user, and there will not be one"*, which the Admin ruling of 2026-09-02 reversed. It is
  now the GitHub counterpart of `docs/03`, in the same shape and under the same test — *a reader of
  this page alone can answer it*: **who** Codex is per profile (a two-identity table, Notion **Main**
  ↔ GitHub **`main-wolfpack`** for the reviewer and **`ryan-wolfpack`** for everything else, and why
  the hard stop runs in *both* directions); **what** it may write while reviewing (its run folder and
  gh's config dir — nothing else — and why "read-only" was the wrong word for that, having forbidden
  the reviewer its own findings); **how** the identity is proven (check (d) both directions,
  `-Envelope` criterion (d), and `-Recite` for the half that is only in the model's head); and
  **where** a finding lands. Plus the four instruction layers in precedence order (`AGENTS.md` §4 →
  the shared skills by junction → the `wp-github-flow` delta → `wp-independent-review`), the
  structural-vs-instructed table that names the two rules still resting on model compliance, the two
  provenance channels and why neither replaces the other, and the risk-tier chicken-and-egg with the
  written Admin override as its bridge — now marked **history, not precedent**, since the reviewer
  runs. The mechanism half is unchanged; it moves below the rationale under its own heading.
- **#39's two prevention notes land in `docs/07`** (#45, Refs #39). **`APPDATA` redirection is not an
  isolation technique for `gh` on Windows** — with no `hosts.yml` under the redirected path, `gh`
  falls back to the Windows credential manager, which is keyed by **hostname, not by config
  directory**, so a probe written to prove *no credential is reachable* came back holding the
  Admin's live one. Isolate with an **empty `GH_CONFIG_DIR` and a sentinel host** (`sentinel.invalid`,
  the pair `Test-Scripts.ps1`'s negative test already uses) instead. And **a diagnostic probe never
  prints a helper's raw return value** — the redirection alone would have been a quiet mistake; the
  echo is what cost a rotation, the same shape as the #19 alias collision. #39 itself stays **open**
  for the Admin's rotation record.
- **`docs/02` no longer says `gh` is authenticated "as `wolfpackdata`"** (#45). `wolfpackdata` is the
  **organization** that owns the repositories — it is not an account and nothing authenticates as it.
  The *why no GitHub MCP* argument now names the real logins and roles, and reads better for it: an
  MCP server would be a **third** token beside the human's and the reviewer's, with no profile
  deciding which is in play.
- **The structural-vs-instructed table draws the line where the gate actually is** (#45,
  PR46-001). The first draft called *"an open P0/P1 blocks the merge"* **structural**, on the
  strength of `ai-review-gate.yml`. It is not: the workflow reads the PR's **labels** and cannot
  read `findings.json`, so what is enforced is that the labeled **stage** was closed out — the
  severity judgement inside it rests on the reviewer removing `needs-ai-review` only on `APPROVE`.
  The gate makes that assertion *required*; it does not make it *true*. Two rows now, with the
  failure spelled out: a `REQUEST_CHANGES` mis-submitted as `APPROVE` takes the label off and opens
  the gate with a P1 on record. Topic 10 states it the same way, and a page teaching other agents
  what is structural is the worst possible place to over-claim it.
- **The hand check for `oauth_token` gains `-Quiet`** (#45, PR46-002). `Select-String` emits the
  whole **matching line**, and that line is `oauth_token: <the PAT>` — so the command this page has
  offered since #18 for confirming the token *landed* has been printing it, three paragraphs below
  a new section about a credential printed by a probe written not to print credentials. It is now
  `-Quiet` with the pattern anchored to the key, returning only `True`/`False`, with the reason
  written out; measured against a dummy `hosts.yml` on 2026-09-03. The **scripts** were never
  affected — both match the key with `-notmatch` and never bind the value.
- **`docs/06`'s pre-rename `gh` transcript is dated rather than doctored** (#45). Its quoted
  *"Failed to log in to github.com account wolfpackdata"* is what gh actually printed on
  2026-08-30, when that was the human's personal-account name; the output stands and a note above
  it says so and names the three current identities. A transcript edited to match today's facts is
  no longer evidence.
- **`docs/00`, the README docs table, and `docs/04` follow** (#45). Both indexes carry `07`'s widened
  subject rather than its old one-mechanism title, and `docs/04`'s *Verified end to end* — which
  recorded only the Notion cold recitation — now carries the **GitHub** one of 2026-09-02
  (`LOGIN` / `LABEL` / `BLOCKS` / `FINDINGS`, plus the both-directions probe) and points at
  `-Recite`, which turned that one-off into a standing check.
- **`AGENTS.md` and `CLAUDE.md` brought up to the v1.1.0 bootstrap template** (#43). The
  v1.1.0 retrofit added `AGENTS.md` only where absent and never restructured an existing
  `CLAUDE.md`, so this repo — one of the two that *define* Codex — kept its 2026-08-28
  files: `AGENTS.md` still said "Ryan closes issues himself after verifying" and "Ryan's
  explicit instruction", carried pre-role hard stops, and duplicated `~/.codex/AGENTS.md`
  §2 (remote-execution / write-scope / `main` hard stops) instead of pointing at it, while
  its *Notion — identity and attribution* section duplicated §3 of the same file;
  `CLAUDE.md` lacked the template's AI-review sentence entirely. *Canonical repository*,
  *GitHub workflow*, and *Notion workspace* are now copied verbatim from
  `wp-github-sop`'s `new-repo-bootstrap` templates (carrying the `main-wolfpack` AI
  Reviewer identity), both files' *What this repo is* section is now identical word for
  word, and `AGENTS.md`'s dropped *Hard stops* / *Notion identity* blocks are replaced by
  a one-line pointer to `~/.codex/AGENTS.md` §2. `grep -n "Ryan" AGENTS.md CLAUDE.md` is
  now clean.

### Fixed
- **`Verify-CodexSetup.ps1`'s credential comparison can reach its own WARN branch** (#38).
  `Invoke-GhAs` — the helper every `gh` call in that script goes through — carried the same
  unguarded native-stderr redirect #28 fixed in `Install-ReviewerToken.ps1`'s `Invoke-GhScoped`:
  under the script-wide `$ErrorActionPreference = 'Stop'`, PowerShell 5.1 wraps each stderr line
  of a native command in an `ErrorRecord`, so any `gh` that merely *printed a message* raised a
  **terminating** error and the helper's `@{ Ok = $false; Out = … }` contract was never returned.
  Check 7 is written to report **WARN — *"Could not read both credentials to compare them."*** when
  either read fails; that branch was unreachable, because the read threw first and `Test-Step`'s
  catch turned it into a **FAIL** carrying gh's raw `no oauth token found`. So on the fresh machine
  `docs/07`'s procedure is written for — where the human's `gh` is simply not signed in yet — the
  verifier reported a hard failure and a non-zero exit for a state that is not a failure, naming
  neither the cause nor the fix. The guard is the same `Continue`-and-restore-in-`finally` pair the
  `codex exec` call in check 4 already carried, placed at the helper rather than at one call site,
  with `$LASTEXITCODE` captured inside it so the verdict cannot go stale. Measured on AKASHA
  against the reserved sentinel hostname with an empty config dir: `RESULT=THREW
  NativeCommandError` before, `RESULT=OK` after. `Verify-CodexSetup.ps1` on this box is unchanged
  — `PASSED`, exit 0.
- **`Test-Scripts.ps1`'s native-stderr check becomes a list, not a single test** (#38). #28 scoped
  itself to one file and said so; #38 was the same defect in the other file, found only because
  someone went looking afterwards. The negative test now runs once **per guarded helper** —
  `Invoke-GhScoped` in `Install-ReviewerToken.ps1` and `Invoke-GhAs` in `Verify-CodexSetup.ps1` —
  each lifted by AST into its own child `-NoProfile` session under `'Stop'` and handed the same
  sentinel-hostname call, so a guard removed from **either** helper fails the lint, and a new
  helper of that shape earns a row rather than a new audit. Each failure names the file, the
  helper, and the issue that put the guard there.
- **`Install-ReviewerToken.ps1` no longer dies on a `NativeCommandError` before its first check**
  (#28). `Invoke-GhScoped` — the helper every `gh` call in that script goes through — redirected a
  native command's stderr under the script-wide `$ErrorActionPreference = 'Stop'`, and in
  PowerShell 5.1 that wraps each stderr line in an `ErrorRecord`. A `gh` that merely *printed a
  message* therefore raised a **terminating** error, and the helper's `@{ Ok = $false }` contract
  was never returned at all. The script's very first statement is `gh auth token` against the
  human's default config — and on the fresh machine `docs/07`'s procedure is written for, gh holds
  no token there and says so on stderr. So the install threw before reaching any of its own logic:
  the `$humanTokenBefore = $null` branch was unreachable, `-FromDefaultConfig`'s actionable
  *"sign in there first"* message was unreachable, and **the reviewer's token could not be
  installed at all on the one kind of machine the script exists for** — with a failure naming
  neither the cause nor the fix. The guard is the same `Continue`-and-restore-in-`finally` pair the
  login call twenty lines below already carried; putting it at the helper rather than at one call
  site fixes the other three callers with it. Measured before and after on a reserved sentinel
  hostname with an empty config dir: `NativeCommandError: no oauth token found` became the script's
  own message.
- **`Test-Scripts.ps1` proves that guard with a negative test** (#28) — the only way it can be
  proved. A run where `gh` succeeds never writes to stderr and so never touches the guard, and a
  parse check cannot see a preference variable; a guard removed in an edit would fail nothing.
  So the helper is lifted out of the shipped file by **AST** — dot-sourcing it would run the
  installer, which is not a thing a lint may do — redefined in a child `-NoProfile` session under
  `'Stop'`, and handed a `gh` call that is *certain* to write to stderr: an empty temporary config
  dir and the reserved hostname `sentinel.invalid`. It must come back `Ok = $false` **with**
  output; if it throws, the guard is gone and the check says which one and why. No network, no
  credential read, and only a one-word verdict crosses the process boundary.

### Added
- **`Verify-CodexSetup.ps1` proves the GitHub binding the way check 5 proves Notion** (#41). The
  script made Codex call `fetch self` to prove *who it is in Notion*, and then took the whole
  GitHub half largely on trust. Seven checks close that, each with a one-line Fix hint, and each
  chosen because its failure is **silent** and surfaces mid-review, after the budget is spent:
  - **the human's `gh` is authenticated**, asked with `gh api user`. Nothing in this script now
    asks `gh auth status` — it reports what the config *files* say and prints "Logged in" for a
    token the API has already stopped accepting.
  - **the SOP mirrors are present, on `develop`, and not behind `origin/develop`** —
    `wp-github-sop`, `wp-notion-team`, `wp-codex-sop`, the repos these scripts, skills and docs
    cite **by path**. A stale clone is the *"a copy rots"* failure the junction discipline was
    invented to prevent, arriving through the back door: the junctions still resolve, the skills
    still load, and what they say is last month's SOP. Found by **looking** — every junction under
    `~/.codex/skills` and `~/.claude/skills` is resolved to its target and walked up to the
    working tree containing it, which is the machine's own statement about where these repos are —
    never by assuming `c:\wp`, with this repo's own siblings as the fallback. The fetch is
    **read-only**: `git fetch`, never `pull`, because the script does not own those working trees
    and they may carry somebody's work. Behind is a WARN naming the repo and the count; missing is
    a FAIL.
  - **the reviewer is `main-wolfpack`, and is NOT the human** (ruled 2026-09-02). The reviewer's
    login had been printed for orientation and *"never compared against anything"* — that
    sentence, and the "one account per human, no machine user" reasoning under it, are gone. Both
    directions are now failures: a config dir that authenticates as anything but the reviewer, and
    a reviewer login equal to the human's. The second is the one that matters — it is what the
    interim PAT actually produced, and it means every `[codex]` review lands under a person's own
    account, an account that can then merge what it approved. Independence that depends on
    remembering which shell you are in is not independence.
  - **the reviewer's permission here is `triage` — the ceiling SOP topic 09 fixes, never above
    it.** An over-permissioned reviewer works perfectly and passes every other check; the only
    thing that changed is that the structural half of reviewer independence quietly became a
    promise. `admin` and `maintain` fail; `write` and `push` are a **warning** rather than a
    failure, because Codex-GitHub-SOP's C-5.1(g) is phrased more loosely than topic 09 — the
    script refuses to call `write` correct, names the document it is measuring against, and
    leaves the two to be reconciled by the Admin rather than silently picking one. Read as the
    Admin, because reading a collaborator's permission needs push access the reviewer
    deliberately does not have.
  - **the reviewer's token reaches the org.** A fine-grained PAT scoped to the personal account is
    a perfectly valid token that returns **404** — not 403 — for every repository in
    `wolfpackdata`, so the failure reads as "that repo does not exist" and sends you hunting for a
    typo. Measured on this box on 2026-09-02.
  - **`.code-review-runs/` is git-ignored here**, via `git check-ignore` rather than a read of one
    file, so the global excludes and `.git/info/exclude` count too. This is the one part of the
    arrangement that varies per *repo* rather than per machine, so it cannot be verified once.
  - **`-Recite` (opt-in, one model turn)** — the GitHub half of check 5. What Codex actually
    loaded is not readable from outside: a contract that is present, published and **silently
    truncated** at `project_doc_max_bytes` is indistinguishable on disk from one that is working,
    and the difference only appears as an agent confidently doing the wrong thing. So Codex is
    asked, cold, for four answers (C-2.7's): the login it expects under `review`, the label that
    requests a review, what blocks a merge, and where findings land. It earned its keep on the
    first run — the loaded contract answered a **stale, wrong login** and pointed findings at a
    run-folder path instead of a PR review.

  Check (c) — the shared junctions — and the README clone prerequisite landed earlier in #31/#32;
  the token's file-backing and remaining days in #20/#24. This adds only what was missing.
  `GH_CONFIG_DIR` is set on the child `gh` process only, never in the session, and no token value
  is read, printed, or logged on any path.
- **`Test-Scripts.ps1`'s native-stderr list covers `Invoke-Git` too** (#41), and each row now
  carries the executable it drives and the one call certain to make it talk on stderr. A list that
  could only provoke `gh` would have gone on passing while covering one helper fewer than it
  claimed — which is exactly how #38 came to exist after #28. The per-row skip replaces the single
  up-front `gh` check for the same reason.
- **README, `docs/00` and `docs/01` follow** (#41, C-5.3): the quick start clones all four repos
  **before** `Link-CodexSkills.ps1` and says why; `docs/00`'s diagram gains the
  `wp-github-sop/.claude/skills → ~/.codex/skills` arrows (one source, two consumers, never a
  copy); `docs/01`'s *Verifying* section describes what the script now proves and what the two
  opt-in switches cost.
- **`Verify-CodexSetup.ps1` reports the reviewer PAT's remaining life on every run** (#24), as its
  own named check rather than as trailing grey text on another one. Above `-RenewalWarningDays`
  (default 14) it is an OK line carrying the number, so the operator watches it shrink; at or
  below, a WARN; at or below `-FailAtDays` (default 3), or already past, a **failure with a
  non-zero exit**. Every non-OK state prints the renewal procedure instead of leaving it to be
  found. Both thresholds are parameters for one reason: **a threshold that cannot be moved cannot
  be tested**, and the failure branch would otherwise have shipped as the only branch of this
  check that had never run. Token expiry is the single failure guaranteed to arrive and
  guaranteed to arrive silently — a review returns `HTTP 401` one morning, mid-run, with the
  tokens already spent.
- **`.github/workflows/ai-review-gate.yml` — the AI-review rule becomes a merge gate** (#25). "An
  open P0/P1 blocks the merge" had been convention with nothing behind it, and `needs-ai-review`
  meant *pending* while stopping nothing. The check fails while that label is on the PR and passes
  when it is not; marked required in the `sop-develop` ruleset, the merge button stays disabled
  until the stage is closed out. It re-evaluates on `labeled`/`unlabeled` as well as on pushes —
  without that pair, removing the label would leave a stale red check and the only way to open the
  gate would be an empty commit. It passes when the label is absent, including on PRs that never
  requested a review, which is what makes it safe to require on every PR instead of encoding the
  risk tier in YAML. No token is requested: the labels arrive in the event payload.
  `docs/05 §6` is rewritten to record why **hooks were the wrong layer** — a hook runs on the
  developer's machine and is trusted by the process it constrains, so it can advise an agent but
  cannot gate a merge button.
- **`scripts/Install-ReviewerToken.ps1`** (#20) — installing the reviewer's PAT by hand had three
  ways to go wrong and all three produced something that looked like success; two fired on this
  box within an hour and the third cost a rotation. The script sets `GH_CONFIG_DIR` in-process
  (so there is no second window to get wrong), always passes `--insecure-storage`, and never
  accepts the token as an argument, where it would land in shell history. It then **verifies
  rather than trusting gh's exit code**: that `hosts.yml` gained `oauth_token`, that the token
  authenticates, and that the human's own credential is byte-identical across the install — which
  turns the keyring clobber from something detected afterwards into something prevented.
  `-FromDefaultConfig` migrates a misplaced token without displaying it.

### Security
- **Every external command is invoked by its resolved executable path** — `gh`, `git`,
  `powershell.exe` — across `Test-Scripts.ps1`, `Verify-CodexSetup.ps1` and
  `Install-ReviewerToken.ps1` (#20, PR #21 finding PR21-005). PowerShell resolves aliases and
  functions **before** applications, so `& git` ran whatever a profile had defined by that name,
  and `Get-Command -CommandType Application` confirming `git.exe` exists did not change which one
  `& git` picked. This is the same precedence rule as the `H` / `Get-History` collision these
  scripts were written to guard against, turned on the guard itself: a profile function named
  `git` printing `scripts/` made the gate treat every tracked script as ignored and exit 0 having
  checked nothing. The credential scripts were exposed the same way, and worse — a `gh` that is
  not gh **receives the token on stdin** and can report whatever it likes about where it landed.
- `Install-ReviewerToken.ps1` accepts pipeline input, because **not** accepting it leaked the
  credential (#20, PR #21 finding PR21-001). With no `ValueFromPipeline` parameter, PowerShell
  rejects a piped object with `InputObjectNotBound`, whose `CategoryInfo` line carries the **full
  piped value** — so `gh auth token | .\scripts\Install-ReviewerToken.ps1` printed the PAT.
  Measured with sentinels: the value appears even when it comes from a command rather than a
  literal. The same failure class as #19, inside the script written to prevent it.

### Changed
- **The AI Reviewer no longer aims at a GitHub machine user; there is one account per human, and
  `[codex]` carries the provenance** (#23). `wolfpack-main` was planned for weeks and dropped
  after independent testing: a second account buys exactly one property — a distinguishable
  author on a review comment — and charges a second 2FA enrolment, a second seat, a second
  collaborator grant *per repo*, and a second token to rotate, permanently. It also answers the
  wrong question. An account says which **credential** posted; a reader of a PR wants to know
  which **agent wrote**, and where one human account may be driving Claude, Codex, or nobody, the
  credential answers wrongly as often as not. So every comment, review body, and inline comment
  Codex writes on GitHub now begins with `[codex]` — a prefix there, where the start of a line is
  what gets scanned, against the ` [codex]` suffix Notion already uses, where a trailing marker
  stays out of the way of prose.
  - `Verify-CodexSetup.ps1` drops the *"reviewer and human are different GitHub identities"*
    check. It could only ever warn, because matching logins are now the intended state, and a
    report that always warns is a report nobody reads.
  - What the reviewer still needs two of is **credentials, not identities**: the human's in the
    Windows credential manager, the reviewer's in a file at `~/.codex/gh-reviewer/hosts.yml`,
    because **a sandboxed process cannot read the keyring**. The check that those two tokens
    differ is unchanged and matters more now, not less — it is the only thing standing between
    the everyday `gh` and the reviewer's deliberately minimal PAT.
  - Independence was never bought with the account. It comes from the envelope — the reviewer
    did not write the code and *cannot* write the code — which `-Envelope` re-proves on every
    check, whoever owns the token.
- `Install-ReviewerToken.ps1` distinguishes *"observed identical"* from *"observed nothing,
  twice"* when proving the human's credential survived (#20, PR #21 finding PR21-002). Two failed
  reads both became `$null`, compared equal, and reported the credential untouched on the strength
  of never having seen it — a reassuring message derived from an absence, arriving exactly when
  `gh` is misbehaving.
- `Test-Scripts.ps1` skips git-ignored paths (#20). It recursed the whole repo, so a review's
  run folder — which holds deliberately broken fixtures, including a scoped-alias collision file
  written to prove this very check fires — failed the gate on code that is not the repo's and is
  deleted on the next cleanup. Ignored paths come from `ls-files --others --ignored --directory`:
  `check-ignore --stdin` does not survive PowerShell, which terminates lines to a native command
  with CRLF, so git takes the CR as part of the filename and C-quotes the result; and plain
  `ls-files` does not descend into the nested git repository a review clones to test against.
  A directory prefix covers both.
- `Test-Scripts.ps1` strips scope qualifiers before checking for collisions (#20, PR #21 finding
  PR21-003). `function script:H` has the AST name `script:H`, matched no built-in, and was
  installed as `H` where the `h` alias still won at the call site.
- `Test-Scripts.ps1` enumerates built-ins in a child `-NoProfile` session, so a user's own aliases
  cannot fail an otherwise valid function and results stop being machine-dependent (#20, PR #21
  finding PR21-004). The probe is passed with `-EncodedCommand`: as `-Command` the shell ate the
  quotes around the format string, the child failed to parse, and the table came back **empty** —
  a lint that passed every name. An empty table is now a hard failure rather than a silent pass.
- `Test-Scripts.ps1` fails any script defining a function whose name **shadows a built-in alias
  or cmdlet** (#20). PowerShell resolves aliases before functions, so such a function is never
  called at all and the script silently runs something else — a parse check cannot see it,
  because the file is valid. This is the class of bug behind #19, where a helper named `H` bound
  to `Get-History`, which echoed the argument it rejected and leaked a live PAT out of a function
  written to compare tokens *without* displaying them.

### Fixed
- **`gh` can authenticate from inside the review envelope** (#17). The AI-review stage could not
  complete a single review: `gh` neither read the PR it was given nor posted its findings. Two
  stacked causes — `gh` writes its config directory at startup, which the quarantine denied, and
  the token lived in the Windows credential manager, which a sandbox cannot reach, with no token
  in `hosts.yml` to fall back on. Fixing only the first yields a gh that starts, reaches
  `api.github.com`, and returns 401. The `review` profile now sets `GH_CONFIG_DIR` to the
  reviewer's own directory and grants that one directory via `writable_roots`; the token lives
  there as a **file**, which is what a sandboxed process can read. The reviewed repository above
  the run folder stays readable and unwritable — re-proved, not assumed.

### Added
- `docs/07-reviewer-github-access.md` — the two causes as measured, the fix, the PAT's scopes,
  the **`--insecure-storage`** requirement (without it gh reports success and stores the token in
  the credential manager anyway, which is the failure that looks most like working),
  and the `hosts.yml` check that decides whether it worked (#17).
- `Verify-CodexSetup.ps1` check 7 — `gh` resolves, the installed profile carries a substituted
  `GH_CONFIG_DIR`, the reviewer's token is **file-based rather than in the keyring**, the
  reviewer authenticates, its PAT's expiry is warned on, and its login is compared against the
  human's. The comparison clears `GH_TOKEN`/`GITHUB_TOKEN` first, since either would override
  the config dir and make both logins match — a false pass (#17).
- `Verify-CodexSetup.ps1 -Envelope` — the end-to-end proof, one model turn: the run folder is
  written, `gh api user` returns the reviewer's login **from inside the sandbox**, `git` reads
  the repo above, and a write and a commit above the run folder are **still refused** with the
  tree left clean. The last is the control — a fix that bought GitHub access by widening the
  sandbox would pass every other check (#17).
- `Install-CodexProfiles.ps1 -GhReviewerDir` — profiles are now **rendered**, not copied:
  `__GH_REVIEWER_DIR__` is substituted, because TOML has no environment-variable expansion and a
  literal `~/.codex/gh-reviewer` would make a directory named `~` writable. Validation gained
  two structural checks — an unsubstituted placeholder, and a `writable_roots` entry naming a
  directory that does not exist — each a silent no-op Codex reports nothing about (#17).

### Security
- `Verify-CodexSetup.ps1` clears **`GH_HOST`** and pins `--hostname github.com` on its credential
  reads (#17, PR #18 finding PR18-003). An unqualified `gh` command follows ambient `GH_HOST`, so
  the token comparison below could faithfully compare two credentials for a different host, find
  them different, and report safe — while the shared `github.com` credential it claimed to be
  checking went undetected.
- `Verify-CodexSetup.ps1` compares the reviewer's **token** against the human's, not just their
  logins (#19). The reviewer's PAT landing in the human's config dir — via a login run with
  `GH_CONFIG_DIR` unset, or via the keyring clobber below — leaves the everyday `gh` on a
  read-PRs-and-comment token, and surfaces much later as an unrelated-looking
  `Resource not accessible by personal access token`. Comparing logins cannot catch it: under the
  interim PAT both are the same account by design. Only a boolean leaves the check — no token
  value is printed, hashed, or placed in a message.
- `docs/07` documents that **gh's credential manager is keyed by hostname, not by config
  directory** (#19). Installing the reviewer's token without `--insecure-storage` therefore
  overwrites the human's own stored `github.com` credential with the reviewer's minimal PAT —
  silently, since `gh auth status` reports the right account either way. It surfaces later as an
  unrelated-looking `Resource not accessible by personal access token` on an ordinary
  `gh pr merge`. A second, independent reason the flag is mandatory.
- **The `review` profile drops `GH_TOKEN` / `GITHUB_TOKEN` from the reviewer's environment**
  (#17, PR #18 finding PR18-001). `gh` reads them before any config directory, so either one set
  in the launching shell silently replaced the reviewer's GitHub identity with whoever that token
  belonged to — with `GH_CONFIG_DIR` still set, `hosts.yml` still correct, and every downstream
  check still reporting a healthy authenticated reviewer. Codex's defaults do not filter them:
  measured on codex 0.150, a review launched with both set to sentinel values saw both intact
  inside the sandbox. Re-measured after the fix, they are absent and `gh` still authenticates
  from `hosts.yml`.

### Changed
- `Verify-CodexSetup.ps1 -Envelope` compares the repository above the run folder on **HEAD, the
  index and the working tree** rather than on `git status --porcelain` alone (#17, PR #18 finding
  PR18-002). `git status` does not move when HEAD does, so a successful `git commit --allow-empty`
  — the commit probe itself — left it identical and the breach invisible; and it reports only
  *that* a file is modified, so a further edit to an already-modified file read as no change.
  Criterion (d) had been resting partly on the reviewer's own account of itself.
- **The `review` profile is quarantined, not read-only** (#15). `sandbox_mode` moves from
  `read-only` to `workspace-write` with `approval_policy = "never"` and
  `[sandbox_workspace_write] network_access = true`; the run folder is pinned at the call site
  with `codex exec -p review -C "<run folder>"`. Read-only forbade the two things a review must
  do — write its findings and reach GitHub — so the profile could not perform the job the
  AI-review design gave it. Independence is preserved by the working directory, not by a blanket
  write ban: the run folder is the reviewer's only writable location and the reviewed repo stays
  readable and unwritable.
- `scripts/Install-CodexProfiles.ps1` validates TOML **table** headers and the keys inside them
  (`[sandbox_workspace_write] network_access`), reporting table-scoped keys namespace-qualified.
  A key is validated against its own table, so a misspelled table, a misspelled key inside a
  table, a misspelled top-level key, and an out-of-range value each still fail (#15).
- `README.md` gains a profile table; `docs/00` and `docs/05` §2 no longer describe the reviewer
  as read-only (#15).

### Added
- `docs/05` §2a — why the first structural mechanism you reach for is often too blunt, and why a
  guardrail on a non-interactive run must **fail rather than ask** (#15).
- `docs/06` — two entries: the verbatim refusal text proving the quarantine holds, and the `gh`
  failure inside a review run (config-dir write denial, then the keyring-held token the sandbox
  cannot reach) (#15).

### Added — repo bootstrap, 2026-08-28
- Repo bootstrapped under the Wolfpack GitHub SOP (Release-train profile: `main` + `develop`).
- `CLAUDE.md` from the canonical `new-repo-bootstrap` template; `AGENTS.md` as Codex's
  repo-level contract.
- `docs/` — the setup walkthrough and the rationale behind each choice
  (install, MCP connections, Notion identity, instruction architecture, GitHub SOP,
  multi-model practice, troubleshooting).
- `scripts/` — idempotent PowerShell setup: Codex CLI resolution, MCP install,
  skills junction, and a verification pass.
- `codex-baseline/` — annotated reference for the `~/.codex/config.toml` additions this
  setup makes, so a rebuild is a diff rather than an archaeology exercise.
