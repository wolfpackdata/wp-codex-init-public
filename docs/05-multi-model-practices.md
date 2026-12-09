# 05 — Multi-model practices

What generalizes from this setup, separated from the Codex-specific mechanics. These are
claims with reasons, not rules — and where something is untested, it says so.

## 1. Separate the roles before separating the models

The temptation with two models is to route by *capability* ("which is better at X"). That
produces churn, because the answer changes with every model release.

Route by **role** instead, and let role determine posture:

| Role | Model | Why |
|---|---|---|
| Implementer | Claude Code | holds long multi-file context; already carries the SOPs |
| Independent reviewer | Codex | its value is *not having written the code* |
| Research | Codex | offloads breadth-first reading from the implementer's context |
| Copywriting | Codex | a genuinely different voice is useful for prose |

Roles are stable across model releases; capability rankings are not.

## 2. Make independence structural, not instructed

The single most transferable idea here.

`wp-independent-review` tells Codex not to fix what it reviews. That is an **instruction**, and
instructions hold only as well as model compliance — which decays as context fills and as the
model finds a plausible reason to help.

Running the review under a sandbox makes the same rule a **boundary**. Codex cannot edit the
code it is judging, whatever it decides mid-session.

Generalizing: **for any rule that actually matters, ask what makes it structural.** A sandbox
boundary, a hook that refuses the call, a credential that lacks the scope. An instruction is the
weakest form of a guardrail, and should be the fallback rather than the plan.

Corollary: **the safe posture should be the one you get by forgetting.** `write` is not the
default profile, so an absent-minded `codex` invocation gets read-only.

### 2a. The first structural mechanism you reach for is often too blunt

This setup originally made the boundary `sandbox_mode = "read-only"`, and wrote that down as the
whole idea. It was wrong — not in spirit, but in mechanism, and the mechanism is what runs.

A review is not a passive act. It has to **write its findings somewhere** and **reach GitHub to
read the PR**. Read-only forbids both, so the profile as written could not perform the job the
design gave it. The rule was structural and also useless, which is a worse failure than an
instruction that at least works most of the time — and it stayed invisible for as long as nobody
ran a real review under it.

The fix keeps the property and drops the blunt instrument. The property was never "the reviewer
cannot write"; it was **"the reviewer cannot write *the thing it is judging*"**. So:

```
sandbox_mode    = "workspace-write"   # writable root == the working directory
approval_policy = "never"
[sandbox_workspace_write] network_access = true
```

…paired with `codex exec -p review -C "<run folder>"` at the call site. Because workspace-write's
writable root *is* the working directory, pointing the working directory at
`.code-review-runs/<run-id>/` makes the run folder the reviewer's entire writable world and
leaves the repository above it readable and unwritable. **Quarantine, not read-only.**

Two things this teaches beyond Codex:

- **State the property, then pick the mechanism — and re-derive the mechanism when the job
  changes.** "Read-only" was a mechanism that got mistaken for the property. Had the property been
  written down first, the conflict would have been visible on paper instead of at the first run.
- **A guardrail must fail, not ask.** `approval_policy = "never"` is the load-bearing half of the
  pair. A review runs non-interactively with stdin closed, so an approval *prompt* is not a
  weaker boundary than a refusal — it is a **hung process**, which is indistinguishable from a
  hang for any other reason. A boundary that asks a question nobody can answer has not stopped
  the write; it has stopped the run. Verified: the blocked write returns
  `UnauthorizedAccessException` immediately and the session completes.

And the general form of how this was caught: **run the guardrail against the real job before
writing down that it works.** The read-only claim survived being written into a profile comment, a
script's help text, two docs and a README — five places, all confidently wrong, because none of
them had been tested against an actual review.

## 3. Files are the API between models

Two models do not share a session, a context window, or a memory. Anything that must cross
between them has to be **written down**.

```
findings.json                 Codex writes    structured findings
claude-summary.md             Codex writes    prose for Claude; READ-ONLY for Claude
claude-review-response.json   Claude writes   fixed / rejected / deferred, with reasons
```

Three properties that make this work:

- **Versioned run ids** (`v0.3.1-20260828-1104`) so a finding is always traceable to the exact
  code it was made against.
- **One writer per file.** `claude-summary.md` being read-only for Claude means the record of
  what Codex claimed cannot be quietly edited by the model being critiqued.
- **A required "what I did not cover" section.** An unstated gap reads as a clean bill of
  health — that is how a review does real damage.

## 4. Provenance needs its own channel — and content is usually the right one

Both models act as Main in Notion, so the platform's own `Created by` cannot distinguish them.
GitHub is worse: `gh` authenticates as a human's account and there is no per-agent identity at
all.

So **provenance is carried in content**:

| Platform | Marker | Placement |
|---|---|---|
| Notion | ` [codex]` | **suffix**, on every comment Codex writes |
| GitHub | `[codex]` | **prefix**, on every comment, review body, and inline comment |
| GitHub issues filed by the reviewer | `[Codex Review]` | title prefix, reserved for it |

The placements differ on purpose. A Notion comment is read as prose in a feed, where a trailing
marker stays out of the way; a GitHub comment is scanned down a PR timeline, where the first
characters of a line are the only part reliably seen. **The marker goes where the reader's eye
already is**, which is a per-platform question, not a global style choice.

### The identity was buildable, and was still the wrong answer

The obvious alternative was a dedicated GitHub machine user, and this setup planned one for
weeks (`wolfpack-main`). It was **dropped on 2026-08-31 after independent testing**, and the
reasoning generalizes past GitHub:

- **A platform identity is a recurring tax, not a one-time build.** A second account is a second
  2FA enrolment, a second seat, a second collaborator grant *per repo*, a second token to rotate,
  and a second thing to remember in every runbook — forever, on every repo added later.
- **It answers a question nobody asked.** An account tells a reader which **credential** posted.
  What they want to know is which **agent wrote**. Where one human account may be driving Claude,
  Codex, or nobody, the credential answers wrongly as often as not.
- **It buys no safety.** Independence here is enforced by the sandbox — the reviewer cannot write
  what it judges — and none of that is bought with an account. Spending on a discriminator that
  carries no enforcement is spending on the appearance of a boundary.

**Reach for a platform identity when it carries *permissions* you actually want to differ; reach
for a content marker when all you need is attribution.** Those get conflated because a second
account happens to provide both, so the cheaper half never gets priced separately.

The general lesson stands, with a sharper edge: when you add a second agent to a system that
assumed one, **check whether the system can still tell them apart** — add the discriminator
*before* the second agent starts writing — and then ask whether attribution or authority is what
you were actually missing.

## 5. Verify identity by asking, not by inspecting

Credentials are increasingly opaque by design — Codex's MCP OAuth token is age-encrypted and
unreadable. Connection *status* (`auth_status: o_auth`) tells you a credential exists, never
whose it is.

So identity checks have to be **behavioural**: make the agent call the API and report who it
is. It costs a model turn. Do it anyway — a wrong-identity binding is invisible until it has
already mis-attributed real work, and by then `Created by` is unfixable.

## 6. Put the enforcement where the thing being enforced happens

The AI-review stage has a rule: **an open P0 or P1 blocks the merge.** The first plan for
enforcing it was model hooks, on the strength of a real observation — Codex and Claude Code
expose essentially the same hook events (`PreToolUse`, `PostToolUse`, `SessionStart`,
`SessionEnd`, `UserPromptSubmit`, `Stop`, `SubagentStop`, `PreCompact`; Codex adds
`PermissionRequest`, `PostCompact`, `SubagentStart` and `Interrupt`, and has no `Notification`
— measured, see [docs/08 §3](08-hooks-and-event-vocabulary.md)), so one model-neutral script
could bind both.

**That observation is true and it was the wrong layer.** A merge happens on GitHub. A hook runs
on a developer's laptop, binds whichever model happens to be running, and is trusted by the very
process it is meant to constrain — so it can *advise* an agent and cannot *gate* a merge button.
Enforcing a forge rule from inside the agent is enforcing it in the one place the rule does not
take effect.

The mechanism that fits is the ordinary one, and the one any engineer joining the repo already
expects: **a required status check.**
`.github/workflows/ai-review-gate.yml` fails while `needs-ai-review` is on the PR and passes when
it is not; marked required in the `sop-develop` ruleset, the merge button is disabled until the
label comes off. It is enforced by the forge, applies to every author including automation, and
needs no token — the labels arrive in the event payload.

Three properties worth stealing:

- **It re-evaluates on `labeled` / `unlabeled`, not only on a push.** Without that pair, removing
  the label leaves a stale red check and the only way to open the gate is an empty commit — a
  guardrail whose release valve is a lie about the code.
- **It passes when the label is absent**, including on a PR that never requested a review. That
  is what makes it safe to require on *every* PR rather than only the risk-tiered ones, which
  would have meant deciding the tier in YAML.
- **The release valve is a deliberate human act.** Taking the label off is the moment someone
  says the stage is done, so the gate opens exactly there rather than on a schedule or a guess.

Hooks keep the job they are actually good at — shaping what an agent does *inside* a session,
where nothing else can see. **Match the enforcement point to where the effect lands:** the forge
gates merges, the sandbox gates writes, hooks gate turns. A control placed one layer away from
its effect looks like enforcement in a diagram and is advice in practice.

> The hook path remains unexercised, and is no longer on the critical path for this rule. The
> event names are confirmed present in the Codex binary; the `hooks.json` schema and the
> `trusted_hash` gate have not been tested.

## 7. Loops need a stop condition before they need a trigger

A review loop that runs until "no findings" can run forever, because a sufficiently motivated
reviewer always finds something. Decide the stop condition — a severity floor, a round cap —
**before** automating the trigger.

**A loop with no stop condition is a bill, not a system.**

Related: run the loop by hand at least twice before automating it, once on something messy.
Automating a loop you have not run by hand automates your misunderstanding of it.

## 8. Cost and posture are per-role, not global

Reviews are low-volume and high-consequence, so `high` reasoning effort is right. Research is
breadth-first, so `medium` is usually enough. A single global setting forces one compromise
across both.

Config profiles (`codex exec -p review`) make this a per-invocation choice. Same idea applies
to sandbox mode, and probably to model choice as the roster changes.

Model choice is where a pin goes stale without telling you. The review profile pinned
`gpt-5.6-terra` until #105, a week after OpenAI hid it from the picker. So the setup now pins
**one** model only: the reviewer's (`gpt-6.2-astra` at `high`, and `review_model` set to the
same slug so `/review` agrees). A review should be reproducible, so it names its model.
Interactive work carries no pin and follows OpenAI's recommended model. `Install-CodexProfiles.ps1`
recommends removing a base `config.toml` pin but never edits that file, and
`Verify-CodexSetup.ps1` warns when any pin is missing from the CLI's model cache
(`models_cache.json`) or marked hidden/legacy there.

## 9. Validate config that fails silently

Codex ignores unknown config fields. `model_reasoning_efort = "high"` is not an error — it
leaves you on medium while you believe you are on high.

**Any config that can be wrong without saying so needs a validator.** `Install-CodexProfiles.ps1`
checks every key and value; the negative test (deliberately misspelling a key and confirming
the check fails) is part of the setup, not an afterthought.

Same principle behind the 32 KB size gate: the failure is silent, so something has to fail
loudly on its behalf.
