# 08 — Hooks: one guardrail, both models

The payoff of two models sharing an event vocabulary is **one guardrail enforced identically on
both**. A rule that binds Codex but not Claude is not a guardrail, it is a preference — and the
gap is exactly where a mistake lands.

This page is the shared half: the event vocabulary, the script contract, what binds where, what
stays deliberately asymmetric, and how a box installs it. The scripts live in
[`hooks/`](../hooks/). The Codex-side adapter lives in
[`wp-codex-sop`](https://github.com/wolfpackdata/wp-codex-sop-public) → `hooks/`, and cites this page.

## 1. What a hook is for here — and what it is not

[docs/05 §6](05-multi-model-practices.md) settled the general rule: **match the enforcement
point to where the effect lands.** A merge happens on the forge, so the forge gates it — a
required status check, not a hook. A reviewer must not edit what it judges, so the sandbox gates
it — a writable root, not a hook.

What is left is the job hooks are actually good at: **shaping what an agent does inside a
session, where nothing else can see.** All three guardrails here are of that kind. Every one of
them protects against a mistake that is *invisible until after it lands*:

| Guardrail | The failure it is built for | Why nothing else catches it |
|---|---|---|
| Branch guard | a commit written straight onto `develop` | the forge rejects the **push**, by which time the commits exist on the wrong branch and have to be moved |
| Notion identity gate | a session silently bound to `ryan@` writing as Ryan | `Created by` is system-managed and **cannot be corrected afterwards** |
| GitHub identity gate | a write reaching GitHub under the reviewer's credential | the timeline shows `main-wolfpack` posting an implementer's work, and the review loop's whole point — two distinct authors — is gone |

None of these is a security boundary. A session that means to get around them can: they run on
the same box, under the same user, from files that user owns. They are **forcing functions** —
they convert "remember to check" into "the call does not go through until you have" — and that
is the honest claim to make for them.

## 2. The shape: model-neutral scripts, thin adapters

```
      Claude Code                      Codex
   settings.json hooks            hooks.json + trusted_hash
            |                              |
            +---------- one event ---------+
                     JSON on stdin
                            |
              hooks/<guard>.sh   (model-neutral: the whole decision)
                            |
              exit 0 allow  /  exit 2 refuse + one line on stderr
```

The adapter is **only** the binding — which event, which tool matcher, which interpreter path.
Everything that decides anything is in the script, so the two models cannot drift apart by one
of them being updated and the other forgotten.

Two seams keep the adapter thin instead of pushing per-host logic into the scripts:

- **`WP_HOOK_DENY_EXIT`** — the host's blocking exit code (2 for Claude Code). A host that
  blocks on a different code needs one adapter line, not a forked script.
- **Candidate field names** — every field is read by a list of candidate keys
  (`tool_name` / `toolName` / `tool`, `session_id` / `sessionId`, `cwd` / `workingDirectory`),
  because the Codex payload shape is **not yet verified** (see §3).

## 3. The shared event vocabulary

Both models expose essentially the same events, and that is not a coincidence: **Codex's hook
system is an implementation of Claude Code's hook contract.** The measurement below found
Codex's own binary carrying the sentence *"Claude requires `reason` when `decision` is `block`;
we enforce that semantic rule during output parsing rather than in the JSON schema"* — same
event names, same snake_case payload keys, same `exit 2` refusal. A single script layer is not
a clever alignment somebody engineered here; it is what the two hosts already agree on.

Measured on AKASHA 2026-09-03 against **`codex-cli 0.152.1`**, from three sources that agree:
the JSON Schemas the binary validates hook I/O against (`pre-tool-use.command.input`,
`stop.command.output`, and ten more, extracted from `codex.exe`), the CLI's own `--help` and
`codex features list`, and the published reference at
[learn.chatgpt.com/docs/hooks](https://learn.chatgpt.com/docs/hooks).

| Event | Claude Code | Codex | Fires | Used here |
|---|---|---|---|---|
| `PreToolUse` | yes | yes | before a tool call runs; can refuse it | **all three guardrails** |
| `PostToolUse` | yes | yes | after a tool call returns | — |
| `UserPromptSubmit` | yes | yes | on each user message | — |
| `SessionStart` | yes | yes | session begins / resumes / clears / compacts | `session-preflight.sh` |
| `SessionEnd` | yes | yes | session ends | — |
| `Stop` | yes | yes | the agent finished responding | Codex only: attribution lint (§6) |
| `SubagentStop` | yes | yes | a subagent finished | — |
| `PreCompact` | yes | yes | before context compaction | — |
| `Notification` | **yes** | **no** | host notification | — |
| `PermissionRequest` | no | **yes** | an approval is about to be asked for | — |
| `PostCompact` | no | **yes** | after compaction | — |
| `SubagentStart` | no | **yes** | a subagent begins | — |
| `Interrupt` | no | **yes** | the user interrupts (main thread only) | — |

> **`TurnStart` / `TurnEnd` are not hook events.** [docs/05 §6](05-multi-model-practices.md) and
> `wp-codex-sop`'s own `hooks/README.md` both listed them, on the strength of those strings being
> present in the binary. They are present — as *session events* (`TurnStartedEvent`,
> `codex.turn.started`), which is a different vocabulary that never reaches a hook. The hook
> event list is exactly the thirteen names above. This is the ordinary failure of measuring by
> grep: a string in a binary proves the string, not the feature.

Where they differ, and it matters:

| | Claude Code | Codex |
|---|---|---|
| Declared in | `~/.claude/settings.json`, `hooks` key | `~/.codex/hooks.json`, **or** `[hooks]` in `~/.codex/config.toml`; same pair again in a repo's `.codex/`. Both in one layer loads both and warns |
| Layering | one file | every layer that matches **runs**; a nearer layer does not replace a further one |
| Selects tools by | `matcher` — a **regex on the tool name** (`^(Bash\|PowerShell)$`) | the same: `matcher`, a regex on the tool name (`"^Bash$"`, `"mcp__filesystem__.*"`). On `SessionStart` it matches the start source, on `PreCompact` the trigger, and on `Stop` it is ignored |
| Change control | edit the file; it takes effect on the next session | a persisted **`trusted_hash`**: a hook whose definition changed stops running until re-trusted — a real safety property and a real footgun in automation (§7) |
| Refusal | **`exit 2`** blocks and feeds stderr back to the model. Any other non-zero is a *non-blocking* error: **the tool call proceeds** and only the user sees stderr | **the same.** The binary's own error strings say so: *"PreToolUse hook exited with code 2 but did not write a blocking reason to stderr"*. A structured `{"hookSpecificOutput":{"permissionDecision":"deny","permissionDecisionReason":…}}` on stdout is the alternative, not the requirement |
| `SessionStart` stdout | added to the session's context | the same, via `hookSpecificOutput.additionalContext`; oversized output spills to a file |
| Handler fields | `type`, `command`, `timeout` | `type`, `command`, **`commandWindows`** (a per-OS command, which removes the need for two adapter files), `timeout`, `async`, `statusMessage`, `additionalContextLimit` |
| Extra handler kinds | — | `mcp_tool` exists in the schema and is **rejected at load** in 0.152.1 (*"MCP hooks are not supported"*), as are `prompt` and `agent` handlers. `type = "command"` is the only one that runs |

> **The exit-code line is the one to get wrong at your peril.** A hook that exits `1` to refuse
> looks like it is working — there is a message, in red — and refuses nothing. Every script here
> exits `2`, and never exits `1` deliberately: a decision is allow or refuse, and "the script
> broke" must not read as either. That the two hosts agree on `2` is the single fact that lets
> one script serve both without a translation layer.

### The one place a script can trip over the difference

The payload keys are identical — `session_id`, `cwd`, `hook_event_name`, `tool_name`,
`tool_input`, `transcript_path`, plus Codex's own `turn_id`, `model` and `permission_mode`. The
shell tool is the one place where two *different* answers are on the table, and it is worth being
precise about which is which, because they come from different layers:

| | What it says | Where it comes from |
|---|---|---|
| **The hook contract** | a shell call reaches `PreToolUse` as **`tool_name: "Bash"`** with the command under **`tool_input.command`** — "*Unified exec (`exec_command`) … Match as `Bash`*", "*`Bash` and `apply_patch` use `tool_input.command`*" | the published reference, [learn.chatgpt.com/docs/hooks](https://learn.chatgpt.com/docs/hooks) |
| **The model-facing tool** | the same call is issued by the model as `tool_name: "exec"` whose input is *JavaScript*: `const r = await tools.exec_command({"cmd":"git commit -m x", …});` | a real session's rollout, `~/.codex/sessions/…/rollout-*.jsonl`, AKASHA 2026-09-03 |

**The first is authoritative for hooks and the second is not**, and an earlier draft of this page
got that backwards — it read the rollout, which is what the *model* sent, and reported it as what
the *hook* receives. Codex normalises between the two; the rollout is the wrong side of that
normalisation to measure from. (PR #54, finding PR54-003. It is the same failure this page warns
about two paragraphs up, committed while writing the warning.)

**Which one a hook actually sees was not verified, and could not be**: seeing it requires a hook
that runs, and enabling one is Ry's call, one at a time, with a sign-off (§7). So the Codex
adapter in `wp-codex-sop` → `hooks/lib/codex-hook-lib.sh` **handles both** and asserts neither: it
takes `tool_input.command` when it is there — a string or an argv array — and falls back to
scanning the decoded `tool_input` for an `exec_command({"cmd": …})` call when it is not. If the
documented contract holds, the fallback never fires and the adapter is a rename; if the payload
ever arrives in the code-mode shape, the guard still sees the command instead of reading
"no `command` key → nothing to check → allow".

That is the right shape for an unresolved seam in a guardrail: **cover both, claim neither, and
name the one experiment that settles it** — the first real session with the hook enabled.

## 4. What binds where

| Script | Event | Matcher (Claude) | Decides |
|---|---|---|---|
| [`guard-branch.sh`](../hooks/guard-branch.sh) | `PreToolUse` | `^(Bash\|PowerShell)$` | refuses `git commit` / `git push` targeting `main` or `develop` |
| [`gate-notion-identity.sh`](../hooks/gate-notion-identity.sh) | `PreToolUse` | `^mcp__(notion__\|.+__notion-)` | refuses a Notion **write** until the session's identity is recorded as Main |
| [`gate-github-identity.sh`](../hooks/gate-github-identity.sh) | `PreToolUse` | `^(Bash\|PowerShell)$` | refuses a state-changing `gh` call or `git push` under the wrong identity (C-15.4) |
| [`session-preflight.sh`](../hooks/session-preflight.sh) | `SessionStart` | — | publishes the session id, prunes stale state, states what is still owed, including the GitHub rule for the session's role. Never refuses |
| [`record-notion-identity-hook.sh`](../hooks/record-notion-identity-hook.sh) | `PostToolUse` | `^mcp__.+__notion-fetch$` | on a fetch of `self` only, records the identity from the real `tool_response`, the result that opens the Notion gate (#96). Never blocks the fetch |
| [`record-notion-identity.sh`](../hooks/record-notion-identity.sh) | *not a hook* | — | the same record, made by hand from piped `self` output: the Codex path (no MCP `PostToolUse` there) and manual recovery |

**The two Notion matchers cover every server name the connector arrives under (#101).** Claude
Code names an MCP tool `mcp__<server>__<tool>`, and the server segment depends on how the box
reaches Notion: `notion` for a locally configured server, `claude_ai_Notion` for the claude.ai
Notion connector (STEV), and an auto-generated id, `mcp__<uuid>__notion-*`, for the same
connector inside the Claude desktop app (AKASHA loads it that way beside the local `notion`
one). The host applies the adapter's matcher **before** it runs a script, so a matcher that
misses a server name switches the gate off for that server, however loosely the script itself
matches (`*notion*` in the gate, `*notion*fetch*` in the recorder). Until #101 the matchers were
`^mcp__notion__` and `^mcp__notion__notion-fetch$`, and on STEV neither hook ever ran: Notion
writes were not gated at all. So the matchers key on the **tool** name, which is stable, not on
the server name, which is not:

- the gate, `^mcp__(notion__|.+__notion-)`: any `notion-*` tool under any server, **plus**
  everything on a server named `notion`, so it is a strict superset of the old matcher and a
  local server whose tools are not `notion-`-prefixed stays gated;
- the recorder, `^mcp__.+__notion-fetch$`: `notion-fetch` under any server, and nothing else.

`run-dry-tests.sh` applies each adapter's matchers as regexes to the three server-name forms and
to names that must not match (`Bash`, `mcp__github__create_issue`, other MCP tools,
`notion-fetch-something`), and sends connector-named events through the gate and the recorder.

## 5. What each gate can and cannot know

**The branch guard** reads the command text and asks git for the branch. Matching shell text is
pattern-matching, not parsing, so it is approximate by construction and biased toward refusing
too much. It is a *convenience over* the real rule, which the `sop-develop` ruleset enforces on
the server: *changes must be made through a pull request.* The hook moves that refusal from
after the commits exist to before the first one is written.

**The Notion identity gate cannot call Notion.** The connector's OAuth token is age-encrypted
and unreadable from a shell, so there is no independent oracle. What it can do is refuse to let
the session write until the SOP's rule A6 preflight has actually been run and its **raw `self`
output** recorded — the agent asserts nothing, it pastes the evidence, and the recorder rejects
a payload that is not Main's. That turns a documented habit into a precondition. It is a forcing
function, not a proof of provenance: a session determined to fabricate a payload would satisfy
it. The failure it is built for is the one that actually happened on 2026-08-28 — a
re-authorisation against a browser signed in as `ryan@`, which printed *"Successfully logged
in"* and bound the wrong identity — not an adversary.

**Who records the `self` result (#96).** On Claude Code it is the `PostToolUse` hook
`record-notion-identity-hook.sh`, not the agent. The original design had the agent pipe its own
`self` output into `record-notion-identity.sh`; auto mode's safety classifier blocked that
command — reasonably, since it reads as an agent writing the pass that opens a security gate on
itself — and every Notion write in the session was then refused. The hook takes the payload from
the host's root-level `tool_response` (never from `tool_input`, which the agent controls), acts
only when `tool_input.id` is `self`, applies the one containment check both paths share
(`wp_notion_payload_is_main`: Main's id **and** Main's email), writes the same state file, and
hands the session `additionalContext` saying what it recorded. It **fails open on recording and
never on writing**: it always exits 0, so it cannot block the fetch, and any error leaves the
state absent or non-Main, so the gate — which fails closed — keeps refusing. The preflight line
and the gate's denial on Claude hosts now say *"fetch `self`; the hook records it"* and name the
manual pipe only as the fallback. Codex has no MCP `PostToolUse` and keeps the manual recorder as
its primary path (`WP_HOOK_HOST=codex` selects that wording).

**The GitHub identity gate** (ruling C-15.4, Claude side) makes three checks before any
state-changing `gh` call or `git push`:

1. the command does not itself set or read `GH_TOKEN`, `GITHUB_TOKEN` or `GH_CONFIG_DIR`;
2. none of those three is set in the environment the call will inherit;
3. `gh api user --jq .login` is the human's login.

**Each variable is tested by name, and that is the whole point.** The obvious shape of this
check is a pattern match on `GH_CONFIG_DIR`, because the reviewer's credential lives in a config
directory — and it misses the `GH_TOKEN` path completely: `GH_TOKEN=… gh pr review` posts as
whoever owns that token and never touches a config directory at all. Three variables, three
tests. Check 3 then catches what neither of the other two can: a credential switched by a means
this script never thought of. It asks GitHub who is speaking instead of inspecting how the
credential got there — the same *verify by asking, not by inspecting* as the Notion preflight
([docs/05 §5](05-multi-model-practices.md)).

**Classifying "is this a write" is where this gate is easiest to get wrong**, and the review of
PR #52 found three ways it had been:

- **A request parameter *is* the method.** `gh api repos/o/r/issues/1/comments -f body=hi` posts a
  comment: `gh` switches to POST as soon as a field parameter appears. A classifier that looks
  for `-X POST` waves it through. `gh api graphql` is the partial exception — `-f query=…` is
  how a *read* is written there — so it takes a write on an explicit method, the word
  `mutation`, **or a body the hook cannot read**: `--input <file>`, `--input -`, and
  `-f query=@file` all carry the operation in a file, where no classifier can see it. The
  review of PR #56 found the gate waving those through as reads (finding PR56-001); an opaque
  body is now a write, because *unprovable* and *safe* are not the same claim.
- **Splitting a command on whitespace is not tokenizing it.** `git -C "C:/work/repo with spaces"
  commit -m x` splits into words that no longer line up, the parser finds no `commit`, and the
  commit lands on `develop`. `wp_tokens` honours quotes for exactly that reason.
- **`git -C <dir>` scopes one command, not the rest of the line.** Letting it overwrite the
  event's cwd made `git -C ../feature-repo status; git commit -m x` check the feature
  repository's branch while the commit went to the event's `develop`.

All three shared one shape: **the guard answered "allow" because it could not see the write**,
which is the failure mode to hunt for in anything built like this. The parser now refuses a
segment that plainly runs `git … commit`/`push` and cannot be parsed, because "I could not tell"
must not resolve to "allow".

**Reads under the reviewer's config directory are allowed, with a notice.** The SOP itself runs
`GH_CONFIG_DIR=~/.codex/gh-reviewer gh api user --jq .login` to prove the reviewer's identity
(`wp-github-sop` → `docs/sop/machine-setup/00-preflight.md`, and the post-migration runbook's
step 1.3). A gate that refuses its own SOP's verification step gets switched off within a day.
What is refused is that credential reaching a **write**.

**The symmetric Codex-side gate is the same script, not a second one.** Under `-p review` the
login must **be** `main-wolfpack`; under every other profile it must **not** be. That is one rule
read from opposite ends, so `WP_HOOK_GH_ROLE` selects the end (`implementer`, the default, or
`reviewer`) and everything else — the write classifier, the tokenizer, the three variable tests,
the probe — is shared. A second copy would drift, and the half that drifted would be the half
nobody ran.

The role changes exactly one thing besides the sign: **which variables count as smuggled
credentials.** Under `-p review` Codex's own profile sets `GH_CONFIG_DIR` for every command it
runs (`~/.codex/review.config.toml`, `[shell_environment_policy.set]`), so refusing it there
would refuse the reviewer's entire job. `GH_TOKEN` and `GITHUB_TOKEN` stay refused in **both**
roles, because no profile sets those — either one is a credential somebody passed by hand. An
unrecognised role value refuses rather than guessing: a gate that cannot tell which side it is
on has nothing to enforce.

Which role a session is in is decided by the Codex adapter, not by this script
(`wp-codex-sop` → `hooks/codex-gate-github-identity.sh`).

**The session preflight states the rule for the session's own role (#73).** It used to print only
the implementer's rule, in every session. Once the Codex SessionStart hooks ran, the AI Reviewer
read that line, concluded its own verdict was refused, and never posted, even though no hook
refused anything. Now `session-preflight.sh` takes the role from `wp_hook_gh_role`
(`hooks/lib/wp-hook-lib.sh`), which checks the adapter's four signals in the adapter's order:
`WP_HOOK_GH_ROLE`, `--role`, `GH_CONFIG_DIR` naming the reviewer's directory, and an event `cwd`
under `.code-review-runs/`. None of these is host-specific, so the check lives in the neutral
layer. Where the gate adapter falls back to `implementer`, the preflight prints **both** ends
instead. A gate has to enforce one side, but a message can describe both, and describing both
cannot mislead a reviewer. The Claude adapters pass `--role implementer`, so a Claude Code
session sees exactly the line it always did.

## 6. What stays asymmetric, deliberately

**The attribution lint is Codex-only. Do not "fix" this.**

Both models act in Notion as Main, so the platform's own `Created by` cannot tell them apart and
provenance is carried in content: **Codex suffixes every Notion comment it writes with
` [codex]`; Claude's are unmarked** ([docs/03](03-notion-identity-and-attribution.md),
[docs/05 §4](05-multi-model-practices.md)). A `Stop`-time lint that flags an unmarked Codex
comment therefore has a real job. The same lint on the Claude side would have **nothing to
check**: Claude's correct behaviour is the *absence* of a marker, and absence is the default —
there is no forgetting to fail at.

This is the general shape worth keeping: **symmetry belongs to the invariant, not to the
implementation.** The invariant is "a reader can tell which agent wrote this". On one side that
requires an action and so can be forgotten; on the other it requires nothing. Mirroring the
*mechanism* would produce a hook that always passes — which is worse than no hook, because a
guardrail that has never once refused anything is indistinguishable from a broken one.

Two candidates are recorded here rather than built, so a later session does not have to
rediscover them:

- **A Claude-side inverse lint** — refuse a Notion comment from Claude that *carries* ` [codex]`.
  This one is genuinely available in the same `PreToolUse` gate and would cost almost nothing.
  It is not built because no such mistake has occurred, and every hook that is enabled is a hook
  someone has to trust; the C-15.4 gates earned their place with a failure behind them.
- **`SessionStart` SOP-freshness** — `Sync-CodexAgents.ps1 -Check` warns when the machine copy of
  the contract has drifted from the repo. Codex-side and PowerShell-bound, so it lives in
  `wp-codex-sop` → `hooks/codex-session-freshness.sh`, delivered alongside the adapters.

## 7. Install per box — nothing is installed by this repo

The scripts are inert until a `settings.json` names them. **Nothing here installs itself**, and
the install is per box: **AKASHA** by a session with Ry's go-ahead, **MENTAT** and **STEV** by
Ry. Enable them **one at a time**, with a sign-off per hook — a guardrail nobody agreed to is a
guardrail that gets ripped out at the first false refusal.

Merge the `hooks` key from the adapter into `~/.claude/settings.json`; **do not replace the
file**, which carries other keys.

### Windows (AKASHA, MENTAT) — PowerShell 5.1

```powershell
# 1. back up first
Copy-Item "$env:USERPROFILE\.claude\settings.json" `
          "$env:USERPROFILE\.claude\settings.json.bak-$(Get-Date -Format 'yyyyMMdd-HHmm')"

# 2. read the adapter, then paste its `hooks` key into settings.json by hand,
#    one stanza at a time as each hook is signed off
Get-Content c:\wp\wp-codex-init\hooks\adapters\claude\settings.hooks.windows.json

# 3. new terminal, new Claude Code session; /hooks lists what is registered
```

**The per-OS shim is the interpreter path, and it is not optional.** Measured on AKASHA
2026-09-03: `Get-Command bash` → **not found**. Git for Windows puts `git.exe` on the PATH
(`C:\Program Files\Git\cmd`) but not `bash.exe`, so a hook command of `bash script.sh` silently
never runs. The Windows adapter names the interpreter absolutely:
`"C:/Program Files/Git/bin/bash.exe"`.

### macOS (STEV)

```bash
cp ~/.claude/settings.json ~/.claude/settings.json.bak-$(date +%Y%m%d-%H%M)
cat ~/wp/wp-codex-init/hooks/adapters/claude/settings.hooks.macos.json   # paste the hooks key
```

macOS ships bash **3.2** at `/bin/bash`. Every script here is written to that floor: no `${!var}`
indirection with modifiers, no associative arrays, no `mapfile`. `/bin/bash` is named explicitly
rather than `bash`, so a Homebrew bash 5 on the PATH cannot quietly become the thing that was
tested.

Adjust the repository path in either adapter if the clone is not at `c:/wp/wp-codex-init`
(Windows) or `~/wp/wp-codex-init` (macOS).

### Codex — and the trust gate that has no Claude Code equivalent

The Codex adapter lives in [`wp-codex-sop`](https://github.com/wolfpackdata/wp-codex-sop-public) →
`hooks/`, with its own install page. Two things about it are worth knowing from here, because
they have no counterpart on the Claude side and they are how a Codex hook silently stops working:

- **A hook does not run until it is trusted, and editing its definition un-trusts it.** Codex
  records a hash per hook; a changed hook is marked *modified* and skipped until it is reviewed
  again with the `/hooks` command. The hash covers the **definition** in `hooks.json` (event,
  matcher, command), not the script the command runs: read from Codex's `hook_hash` at 0.175.0 and
  0.180.0. So re-trust after reinstalling a changed `hooks.json`; a `git pull` that only edits a
  script neither disables the hook nor asks you to review it. `Verify-CodexSetup.ps1` warns about
  modified and untrusted hooks.
- **`--dangerously-bypass-hook-trust` exists and is not a fix.** It runs enabled-but-untrusted
  hooks for one invocation. It belongs in a deliberate experiment, never in a script or an alias
  — an automation that carries it has turned the trust gate off permanently while still looking
  like it has one.

## 8. Testing without installing

```bash
bash hooks/tests/run-dry-tests.sh
```

Every script is run exactly as a host runs it — one JSON event on stdin — and the exit code is
asserted. The suite is self-contained: state goes to a temporary `WP_HOOK_STATE_DIR`, the
branch-guard cases run against throwaway repositories it creates, and `GH_TOKEN` /
`GITHUB_TOKEN` / `GH_CONFIG_DIR` are set **per command with `env`**, never exported into the
caller's shell.

Every refusal message is printed, because the message is half the deliverable: a guardrail that
refuses without saying what to do instead gets switched off.

**What it proves:** each gate refuses the wrong-identity cases and passes the right ones,
including one live case that asks the real `gh` who you are.
**What it does not prove:** that Claude Code invokes them as configured. That is only knowable
after the install, which is Ry's call per box.

## 9. Measured on AKASHA, 2026-09-03

Facts the scripts are built on, recorded because each one silently changes what is possible:

- **`jq` is not on the PATH** of a stock Git Bash. Every JSON field these scripts read is
  extracted by a small awk scanner in `hooks/lib/wp-hook-lib.sh`. A hook that needs an extra
  install is a hook that silently does not run.
- **`bash` is not on the Windows PATH** (see §7).
- **`printf … | grep -q` aborts the writer on MSYS.** `grep -q` stops reading as soon as it
  matches; the write end takes the signal and the pipeline reports `Aborted`. It made the
  identity recorder answer *"not Main"* for a payload that plainly was Main. Containment tests
  are now pure-bash `case`, regex tests are bash `=~`, and where a pipe is unavoidable the
  reader consumes all of it (`sed -n 1p`, `awk 'NR==1'`, never `head -1`). **A guardrail that
  can answer wrongly under a shell quirk is worse than no guardrail**, because the wrong answer
  it gives is "allow".
