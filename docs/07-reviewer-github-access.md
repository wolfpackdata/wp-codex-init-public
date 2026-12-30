# 07 — Codex on GitHub: identity, envelope, and provenance

[`docs/03`](03-notion-identity-and-attribution.md) is why the **Notion** binding can be trusted:
the trap that fired, the fix, the marker that tells Codex apart from Claude, and a verification
that *asks* rather than inspects. This page is that document for **GitHub**.

A reader should be able to answer four questions from this page alone:

1. **Who is Codex on GitHub**, in each profile?
2. **What may it write** while it is reviewing?
3. **How is that identity proven** rather than promised?
4. **Where does a finding land?**

The first half answers them. The second half is the **mechanism** underneath — how a sandboxed
`gh` comes to hold a credential at all. That is the problem this page was originally written to
solve, and it is still the part most likely to break on a new machine.

## The two identities

There are two GitHub accounts, and the profile decides which one is in play. Getting it wrong is
not a permissions error; it is a **provenance** error, and provenance errors do not announce
themselves.

| Profile | GitHub login | Notion identity | Role | Permission |
|---|---|---|---|---|
| `-p review` | **`main-wolfpack`** | **Main** (`main@wolfstrategyllc.com`) | AI Reviewer | org member, team `ai-reviewers`, **triage** |
| `write` / `research` / none | the human's — **`ryan-wolfpack`** on this box | **Main** | AI Implementer, under that human's identity | whatever that human holds |

Two things in that table are worth reading twice.

**The Notion column does not vary.** Codex is **Main** in Notion whatever profile it runs under —
that binding is per *machine* (`docs/03`), not per profile. Only the GitHub column moves. So
"which identity is Codex using" is two questions, not one, and they are answered by completely
different mechanisms: an age-encrypted OAuth token for Notion, a `GH_CONFIG_DIR` for GitHub.

**A mismatch is a hard stop in both directions** (`AGENTS.md` §4.1), and the two directions fail
differently:

- A **review profile answering a human login** files `[codex]` reviews under a person — and on
  this box that person can merge what the review just approved.
- A **`write` or `research` profile answering `main-wolfpack`** is an implementer holding the
  reviewer's credential. That is the worse one: the reviewer account's entire value is that **no
  human and no implementer uses it**, and one commit posted from it spends that permanently.

The credential is selected **per process**, by one variable, and that is the whole fix:

```powershell
$env:GH_CONFIG_DIR = "$env:USERPROFILE\.codex\gh-reviewer"   # review profile, this process only
Remove-Item Env:\GH_CONFIG_DIR                               # every other profile: must be unset
```

Never set or export `GH_TOKEN` / `GITHUB_TOKEN` — they outrank all of this, silently, as the
mechanism half of this page explains — and never borrow the other profile's credential to get past
a failed check. A wrong login is a setup problem to fix here, not something to route around.

## Where these rules come from — four layers

None of the above is invented by Codex at runtime. It arrives through four layers, in increasing
precedence, and knowing which layer owns a rule is how you fix a wrong one instead of arguing with
the model about it:

| # | Layer | Where it lives | What it carries |
|---|---|---|---|
| 1 | The **contract** | `~/.codex/AGENTS.md` §4, published from `wp-codex-sop/codex-home/AGENTS.md` | The identity preflight table, the `[codex]` prefix, the SOP's live link and local mirror, and ten fail-safe rules — loaded on **every turn of every session**. |
| 2 | The **shared skills** | `wp-github-sop/.claude/skills/{github-gitflow,create-github-issue,new-repo-bootstrap}`, junctioned into `~/.codex/skills` | The GitFlow rules themselves — **one source, two consumers**. Claude loads that same directory, so the two models cannot drift apart on them. |
| 3 | The **delta** | `wp-codex-sop/skills/wp-github-flow` | Only what changes when *Codex* is at the keyboard: `gh` and deliberately no GitHub MCP, no interactive git inside the sandbox, the review profile, and which prohibitions in layer 2 bind the Implementer rather than the Reviewer. |
| 4 | The **review procedure** | `wp-codex-sop/skills/wp-independent-review` | How a review run is conducted, and the shape of what it writes — `findings.json`, `claude-summary.md`, `manifest.md`. |

The layering is the decision `docs/04` describes for the contract as a whole: layer 1 is short
because it loads every turn; layers 2–4 load only when the work matches. And layers 2–4 **cite the
SOP by path rather than copying it**, because a copy rots — and because a skill sits nearer the
work than the canonical document, the stale copy would win.

## The review envelope — and why "read-only" was the wrong word

The first design said the reviewer runs `sandbox_mode = "read-only"`. It was wrong, and the way it
was wrong is worth keeping.

"Read-only" makes the reviewer unable to write — including unable to write **its own findings**. A
review that cannot produce `findings.json`, a summary, or a manifest has not been made
independent; it has been made impossible. The AI-review stage failed exactly there
([#15](https://github.com/wolfpackdata/wp-codex-init-public/issues/15)). "Read-only" named the *intent* —
don't touch the code — and then enforced it against the reviewer's own output as well.

The replacement is **quarantine**, not read-only:

- The profile is `workspace-write`, whose writable root **is the working directory**.
- The review is launched with `-C "<run folder>"`, which makes `.code-review-runs/<run-id>/` the
  reviewer's entire writable world.
- The repository above it is **readable and unwritable**.
- `~/.codex/gh-reviewer` is granted as one extra writable root, so `gh` can start at all.
- `approval_policy = "never"` is the load-bearing half: stdin is closed, so a blocked write must
  **fail rather than ask**. A prompt nobody can answer is a hung run, not a guardrail.

So *what may it write during a review* has an exact answer: **its run folder, gh's own config
directory, and the system temp directories.** Everything else — the code under review included — fails rather than asks.

### Which sandbox settings carry the quarantine (evaluated 2026-12-30, #107)

**Decision: keep `sandbox_mode = "workspace-write"`, and leave `[windows] sandbox` to the base config.**

The write-outside-the-run-folder test was run on MENTAT (Windows 10.0.26300) with the desktop app's
CLI, `0.180.0-alpha.5.1`, through `codex sandbox` under `[windows] sandbox = "mxc"`, in a scratch
repository with a temporary `CODEX_HOME`:

| Probe | `sandbox_mode` | `default_permissions` (extends `:workspace`) |
|---|---|---|
| write in the run folder | allowed | allowed |
| write in the reviewer's gh directory | allowed | allowed |
| write to `../../README.md` | **refused** | **refused** |
| `git commit` in the repository above | **refused** | **refused** |
| reach `api.github.com` | yes | yes |

- **`default_permissions` gains nothing here.** It holds the same boundary, but permission profiles
  are marked beta, and Codex drops `default_permissions` for the older settings whenever any loaded
  config file sets `sandbox_mode`. A stray base-config line would then change the quarantine silently.
- **`mxc` holds the boundary** and runs commands as you, not as a separate account, so per-user
  `python`, `uv` and `pwsh` installs all ran inside it (the #80 problem does not arise). `elevated` stays
  for now because the profile cannot assume MXC: naming it on a box without support is an error.
  `features.prefer_mxc = true` is the form that falls back, and the validator accepts it.
- **Not tested:** `elevated` on 0.175 or later, a stable 0.175+ build, and a full model-driven review.
  Run `Verify-CodexSetup.ps1 -Envelope` on the upgraded CLI before relying on either.

**A repository under your temp folder is not quarantined.** `workspace-write` also makes the system
temp directories writable, so with the clone under `%TEMP%` the same probe wrote `../../README.md` and
committed. Review from a clone outside `%TEMP%`.

### The `write` profile stays offline — a decision, not an oversight

`review` sets `network_access = true`; `write` does not, so under `-p write` a dependency install —
`uv sync`, `pip install`, `dbt deps` — fails even on a box whose toolchain the sandbox can reach.
That is deliberate (decided 2026-09-28,
[wp-codex-sop#50](https://github.com/wolfpackdata/wp-codex-sop-public/issues/50)). `write` exists to
write — a draft, a doc, a research report — into the workspace it was launched in, and nothing it
is for needs a package index. Installing dependencies to *execute* a suite is review work: it
belongs under `-p review`, in the run folder's `repo-copy/`, where the envelope below proves the
quarantine still holds. Widening `write` would buy one convenience with network egress from the
one profile that can modify files. The profile file is unchanged; the limit is documented instead.

## Provenance — two channels, and neither replaces the other

The account says **who posted**. The text says **which agent wrote**. Both, always, because one
credential can drive more than one agent.

- Every comment, review body, and inline comment Codex writes on GitHub begins with **`[codex]`**.
- The one summary comment additionally carries
  `produced by Codex · run <run-id> · reviewed <sha>`, which pins the claim to its evidence pack
  as well as to its author.
- Issues Codex files **as the AI Reviewer** take the reserved **`[Codex Review]`** title prefix and
  the `codex-review` label — never used outside a review run.

> Note the asymmetry, because it will trip you up once: on **GitHub** `[codex]` is a **prefix**;
> in **Notion** ` [codex]` is a **suffix** (`docs/03`). Notion comments are read as prose in a
> feed, where a trailing marker stays out of the way; GitHub comments are scanned down a PR
> timeline, where the first characters of a line are the only part reliably seen.

**Why two channels and not one.** For six weeks there was only the prefix — see [Why there were
nearly not two accounts](#why-there-were-nearly-not-two-accounts--and-what-changed) below. The two
answer different questions, and both questions are real: an account tells you which **credential**
posted; a prefix tells you which **agent** wrote. On a machine where one human login may be driving
Claude, Codex, or nobody at all, a prefix without an account leaves every review authored by
someone who can merge it, and an account without a prefix cannot tell a `main-wolfpack` review from
a `main-wolfpack` anything else.

## Structural, instructed, and how to tell which you have

| Property | How it is enforced | If the model ignores it |
|---|---|---|
| The reviewer cannot edit what it reviews | **Structural** — the sandbox refuses the write | Nothing happens. The write fails. |
| The reviewer's login is `main-wolfpack` | **Structural** — its own `GH_CONFIG_DIR`, its own token | Nothing — unless `GH_TOKEN` is set in the launching shell, which is why the profile excludes it |
| The reviewer cannot merge or push | **Structural** — the org permission is `triage` | Nothing. GitHub refuses. |
| The review **stage** completes before the merge | **Structural** — `ai-review-gate.yml` fails while `needs-ai-review` is on the PR, and is required in the `sop-develop` ruleset | Nothing. The merge button stays disabled while the label is on. |
| An open P0/P1 blocks the merge | **Instructed** — the gate reads the **label**, never `findings.json` | A `REQUEST_CHANGES` mis-submitted as `APPROVE` takes the label off, and the gate opens with a P1 on record |
| `[codex]` on everything it posts | **Instructed** | An unmarked comment, indistinguishable from a human's |
| The identity preflight before the first write | **Instructed** | A whole run posted under the wrong account |
| "Never approve fixes you wrote yourself" | **Instructed**, and moot — it cannot write them | — |

**Read the first two rows together, because the line between them is the one most easily
misread.** What the required check enforces is that the labeled **stage** was closed out; it
cannot enforce the **severity judgement** inside it, because nothing machine-readable is wired to
it — the workflow sees only the PR's labels, never the run folder. So the load-bearing act is the
reviewer removing `needs-ai-review`, which it does **only on `APPROVE`**, and that removal *is* its
assertion that no P0 or P1 is open. The gate makes that assertion **required**; it does not make it
**true**. (Topic 10 states it the same way: *the stage is enforced; the severity judgement is
not.*) A findings-reading gate would close the gap and does not exist today.

The pattern is the one `docs/05` states generally: **make the rules that matter structural, and
treat an instruction as the fallback rather than the plan.** The instructed rows are the honest
remaining exposure. The preflight is the one a hook would close, and it sits on the hooks backlog
for exactly the reason its Notion counterpart does.

## Verify by asking, not by inspecting

Credentials are opaque by design, and a config file describes intent rather than outcome. So both
halves of the binding are checked by asking something that would actually know
(`.\scripts\Verify-CodexSetup.ps1`).

**Ask GitHub who the credential is — check (d), both directions.** `gh api user` is run against
each config dir. The reviewer's must answer `main-wolfpack`, **and** must not answer the human's
login; both are failures, not notes. Nothing in that script asks `gh auth status`, which reports
what the config *files* say: it prints a healthy answer for a token the API has already stopped
accepting, and two config dirs holding one credential describe themselves as two logged-in configs
while resolving to a single identity.

**Ask the sandbox what it can reach — `-Envelope`, criterion (d).** One real run has to show four
things together: the run folder written, `gh api user` answering from **inside** the sandbox, `git`
reading the repository above — and a write and a `git commit` above **still refused**, with HEAD,
the index and the working tree all unchanged. (d) is not a formality: a fix that buys GitHub access
by widening the sandbox passes (a), (b) and (c) and has destroyed the thing the envelope exists
for. The same flag then asks **(e)** whether the sandbox can *run* the toolchain — `python`, `uv`,
`pwsh` through `codex sandbox`, no model turn — because a reviewer that reaches GitHub but cannot
execute a suite reviews statically and passes (a)–(d) regardless.

**Ask Codex what it believes the rules are — `-Recite`.** This is the GitHub half of what check 5
does for Notion. What Codex actually *loaded* is not readable from outside: a contract that is
present, published and **silently truncated** at `project_doc_max_bytes` is indistinguishable on
disk from one that is working, and the difference only shows up as an agent confidently doing the
wrong thing. So Codex is asked cold — no shell, no file reads — for four answers: the login it
expects under `review`, the label that requests a review, what blocks a merge, and where findings
land. It earned its keep on its first run, answering a **stale, wrong login** and pointing findings
at a run-folder path instead of at the PR. The answers it gives today are recorded in
[`docs/04`](04-instruction-architecture.md).

Both `-Envelope` and `-Recite` cost one model turn and are off by default.

## The chicken-and-egg, and the written Admin override

A change to the SOP, to a skill, or to an `AGENTS.md` / `CLAUDE.md` is **risk-tiered**: it changes
what every later agent does, so it takes the AI review before merge. But the reviewer *is* those
documents. The PRs that built the review stage were themselves risk-tiered, and there was no
reviewer to take.

The bridge is the SOP's own escape hatch: a **written Admin override in the PR body**, carrying a
reason — deliberate and recorded, never a silent skip. PRs #20, #22, #26 and #30 in this repo are
worked examples from the period when the reviewer genuinely could not run.

**That period is over.** `gh` authenticates inside the envelope, `main-wolfpack` exists and holds
an org-scoped token, and `wp-independent-review` matches the SOP — so a risk-tiered PR here takes
the full ceremony, and an override now needs a reason specific to *that* PR rather than a standing
one. Those four PRs are **history, not precedent.**

## The mechanism: reaching GitHub from inside the envelope

Everything above assumes the reviewer's `gh` works at all. It did not, for a while, and the two
stacked causes are worth keeping because neither is specific to this repo — they will bite in any
context where a sandboxed process needs a credential of its own. The **sandbox** half of the
envelope — the reviewer writes only its run folder, and the repository above it is readable and
unwritable — was proven and merged in
[#15](https://github.com/wolfpackdata/wp-codex-init-public/issues/15); this is the other half: letting the
reviewer **reach GitHub** from inside that sandbox, without widening it.

Until this worked, the AI-review stage could not complete a single review. Inside
`codex exec -p review`, `gh` could neither read the PR it was asked to review nor post what it
found — so every risk-tiered PR merged on a written Admin override instead.

## What was actually broken — two causes, stacked

Measured 2026-08-30 against codex 0.150.0-alpha.12.2 and gh 2.95.0:

| Attempt | Result |
|---|---|
| `gh pr view <N>` inside the run | fails — `config.yml: Access is denied`, gh never starts |
| same, plus `--add-dir "$APPDATA/GitHub CLI"` | gh starts and **reaches the API** — `HTTP 401` from `api.github.com` |
| `gh auth status` inside the run | `The token in default is invalid.` |
| append to `../../README.md` (control) | **refused**, in both runs |

**1. `gh` writes its config directory at startup.** The quarantine's only writable location is
the run folder, so gh died before making a request.

**2. The token was in the Windows credential manager.** `gh auth status` on this box reports
`(keyring)`, and `%APPDATA%\GitHub CLI\hosts.yml` carries no token — only `git_protocol` and
`user`. The sandbox cannot reach the keyring.

The second cause is the one that matters, and it is why fixing the first alone is a trap: you
get a gh that starts, looks configured, reaches the network, and returns 401. **The network
path was never the problem** — the request arrived at `api.github.com`. This was credential
delivery, not sandboxing or firewalling.

## The fix

A dedicated **`GH_CONFIG_DIR`** for the reviewer at `~/.codex/gh-reviewer`, holding a
**file-based** token, wired into the `review` profile so no caller has to remember it:

```toml
[sandbox_workspace_write]
writable_roots = ['C:\Users\<you>\.codex\gh-reviewer']

[shell_environment_policy.set]
GH_CONFIG_DIR = 'C:\Users\<you>\.codex\gh-reviewer'
```

Three things follow from that shape, and each is load-bearing:

- **A token in a file is readable inside the sandbox; a token in the keyring is not.** The
  config dir decides *where* `hosts.yml` lives; `--insecure-storage` at login decides whether
  the token goes **into** it rather than into the credential manager. Both are needed — see
  below, because getting only the first is the failure that looks most like success.
- **One extra writable directory is not a wider quarantine.** `writable_roots` grants exactly
  that path. The reviewed repository above the run folder stays readable and unwritable — and
  that is re-tested rather than assumed (see *Verifying* below).
- **It holds the reviewer's own credential, kept off the human's.** Since the ruling of
  2026-09-02 that is a different *account* as well as a different token (see [The two
  identities](#the-two-identities)); before it, it was a second credential on one account — see
  [Why there were nearly not two accounts](#why-there-were-nearly-not-two-accounts--and-what-changed).
  Either way, what this directory buys is a token a sandboxed process can **read**. The identity
  comes from whose PAT is in it, and the independence from the envelope around it — neither comes
  from this path.

### `GH_TOKEN` in the environment outranks all of this

`gh` reads `GH_TOKEN` and `GITHUB_TOKEN` **before** it looks at any config directory. Either one
present in the shell that launches a review silently replaces the reviewer's identity with
whoever that token belongs to — while `GH_CONFIG_DIR` is still set, `hosts.yml` is still correct,
and every check downstream still reports a healthy, authenticated reviewer. It is the identity
separation failing in the one way that leaves no trace.

Codex's defaults do not stop it. Measured 2026-08-30 on codex 0.150: a review launched with both
variables set to sentinel values saw **both, intact, inside the sandbox**. The profile therefore
drops them:

```toml
[shell_environment_policy.filters]
GH_TOKEN = "exclude"
GITHUB_TOKEN = "exclude"
GH_ENTERPRISE_TOKEN = "exclude"
GITHUB_ENTERPRISE_TOKEN = "exclude"
```

Re-measured after the change: the variables are absent inside the sandbox and `gh api user` still
authenticates from `hosts.yml`. This is what makes the reviewer's identity come from its config
directory rather than from whatever shell happened to start the run.
(Found by Codex reviewing this change — PR #18, finding PR18-001.)

The profile also sets three small things that only matter in a stdin-closed run:
`GH_NO_UPDATE_NOTIFIER=1` (gh's update checker writes state *outside* the config dir — a failed
write every run, for a notice nobody reads), `GH_PROMPT_DISABLED=1` and `GH_PAGER=""` (anything
that waits for a human hangs the run instead of failing it — the same hazard
`approval_policy = "never"` exists to prevent, arriving through gh rather than through Codex).

### The path is substituted, never written literally

TOML has no environment-variable expansion. A literal `~/.codex/gh-reviewer` in the profile
would name a directory called `~` — and Codex would make *that* writable, silently. So
`codex-baseline/profiles/review.config.toml` carries the placeholder `__GH_REVIEWER_DIR__` and
`Install-CodexProfiles.ps1` renders it. **The profiles are templates, not files to copy.** Never
hand-edit the installed copy in `$CODEX_HOME`; `-Validate` fails on a leftover placeholder for
exactly this reason.

## Installing the token

```powershell
.\scripts\Install-CodexProfiles.ps1     # renders the profile, creates the directory
.\scripts\Install-ReviewerToken.ps1     # paste the PAT when prompted (input is hidden)
```

That is the whole procedure. **Do not install this token by hand** — the three subsections below
are the three ways doing so goes wrong, every one of which produces something that looks exactly
like success. `Install-ReviewerToken.ps1` exists so that none of them is reachable: it sets
`GH_CONFIG_DIR` in-process, always passes `--insecure-storage`, never accepts the token as an
argument, and then **verifies the outcome instead of trusting gh's exit code** — that `hosts.yml`
really gained `oauth_token`, that the token really authenticates, and that your own credential is
byte-identical to what it was before.

To move a token that has already landed in the wrong place, without ever displaying it:

```powershell
.\scripts\Install-ReviewerToken.ps1 -FromDefaultConfig
gh auth login        # then restore your own credential (browser, GH_CONFIG_DIR unset)
```

Read on for *why* each step is there. The explanation matters even though the script handles it,
because these are gh behaviours rather than repo conventions — they will bite in any other
context where a sandboxed process needs a credential of its own.

### `--insecure-storage` is required, and is not a shortcut

**Without it this does not work**, and it fails in the way that costs the most time: `gh` reports
a successful login, `gh auth status` shows the right account, and the token goes into the
Windows credential manager anyway — leaving `hosts.yml` tokenless and the reviewer
unauthenticated inside the sandbox. A different `GH_CONFIG_DIR` is **not** on its own enough to
change where gh stores the token; only this flag is. (Measured here 2026-08-30: the first
install, done without the flag, produced exactly that state.)

The flag's name describes a real trade, so take it deliberately rather than by default. The
token is written in plain text — which is the entire point, because a sandboxed process cannot
read the OS credential store. What keeps it acceptable is everything around it: the PAT is
**fine-grained, minimally scoped and expiring**, it lives in the user profile at
`~/.codex/gh-reviewer/` under that user's own file permissions, **outside every repository**, and
it is never committed, echoed, or pasted into an issue, PR, or prompt. A broad or non-expiring
token in that file would be a genuinely bad idea.

There is a **second, independent reason the flag is mandatory**, and it is the more damaging one.
`gh` stores credential-manager entries **per hostname, not per config directory** — there is one
`github.com` entry on the machine, shared by every config dir. So installing the reviewer's token
without `--insecure-storage` does not merely fail to write `hosts.yml`: it **overwrites the
human's own stored `github.com` credential** with the reviewer's deliberately minimal PAT.

Nothing announces it. `gh auth status` reports the right account in both config dirs, because it
is the same account. The symptom arrives later and looks unrelated — an ordinary `gh pr merge`
failing with `Resource not accessible by personal access token`, because the human's shell is now
running on a token scoped for reading PRs and writing comments. Recovering it means a fresh
`gh auth login` through the browser.

Measured here 2026-08-30: after the flagless install, `gh auth token` returned the **identical**
value for the default config dir and for `~/.codex/gh-reviewer`. With `--insecure-storage` the
reviewer's token goes to a file and the keyring is left untouched, which is what keeps the two
identities genuinely separate on disk as well as in configuration.

If the token is already in the keyring, it can be moved without ever being displayed:

```powershell
.\scripts\Install-ReviewerToken.ps1 -FromDefaultConfig
```

**Scope the PAT to what a review actually does, and nothing else** — fine-grained, with an
expiry recorded:

| Permission | Why |
|---|---|
| Contents: **read** | read the code under review |
| Pull requests: **read and write** | inline comments and the summary review |
| Issues: **read and write** | out-of-scope P0/P1 findings become issues |
| Metadata: **read** | mandatory alongside the others |

**Issue it from `main-wolfpack`, with `wolfpackdata` as the resource owner.** A fine-grained PAT
scoped to a *personal* account is a perfectly valid token that returns **404 — not 403** for every
repository in the org, so the failure reads as "that repo does not exist" and sends you hunting
for a typo. `Verify-CodexSetup.ps1` checks that the reviewer's token reaches the org for exactly
this reason.

### A third way to get it wrong: the variable belongs to one window

`GH_CONFIG_DIR` is set on a single terminal window and is invisible to every other one. Setting it
in one window and running the login in another installs the reviewer's token into **your** config
dir — with `--insecure-storage` present, which makes it look deliberate. This happened here on
2026-08-30, immediately after the flag lesson had been learned. `Install-ReviewerToken.ps1` sets
the variable inside its own process, so there is no window to get wrong.

### A fourth way: `APPDATA` redirection is not isolation

Found the expensive way on 2026-09-02
([#39](https://github.com/wolfpackdata/wp-codex-init-public/issues/39)). Reproducing a credential-path bug
means simulating a machine where `gh` holds no credential at all, and the obvious move on Windows
— run the probe in a child process with **`APPDATA` redirected** to an empty directory — **does
not isolate `gh`.**

`gh` looks in its config directory, finds no `hosts.yml` under the redirected path, and **falls
back to the Windows credential manager, which is keyed by hostname, not by config directory** —
the same host-keyed store that makes the keyring clobber above possible. So the probe reached the
real `github.com` entry: the Admin's live OAuth token, printed into a session transcript, and a
rotation. The run "succeeding" was the tell — a probe written to prove *no credential is
reachable* came back holding one.

Two rules come out of it, and this repo's scripts already follow both:

- **Isolate with an empty `GH_CONFIG_DIR` and a sentinel host**, never with `APPDATA`. That is the
  pair `Test-Scripts.ps1`'s native-stderr negative test uses: a fresh temporary config dir plus the
  reserved hostname `sentinel.invalid`, which has no credential-manager entry to fall back to.
- **A diagnostic probe never prints a helper's raw return value.** The redirection alone would have
  been a quiet mistake; what turned it into a rotation was echoing what the `gh` helper came back
  with. The shipped scripts match the `oauth_token` **key** and never read its value, and compare
  credentials by returning only a boolean — a throwaway probe inherits that rule rather than being
  exempt from it. It is the same shape as the alias collision below (#19): a token printed by code
  written specifically to avoid printing tokens.

#39 stays **open** for the Admin's rotation record; only these two prevention notes are closed
here.

### The check that decides whether any of it worked

```powershell
Select-String -Path "$env:USERPROFILE\.codex\gh-reviewer\hosts.yml" `
              -Pattern '^\s*oauth_token\s*:' -Quiet          # True / False, and nothing else
```

**`-Quiet` is not cosmetic — without it this command prints the token.** `Select-String` emits the
whole **matching line**, and the matching line is `oauth_token: <your PAT>`. Run bare, at a
terminal whose scrollback is being captured or pasted into a support thread, it recreates exactly
the failure the section above is about: a credential displayed by a check written to confirm a
credential *exists*. `-Quiet` returns only `True` or `False`, and anchoring the pattern to the
**key** (`^\s*oauth_token\s*:`) keeps it from matching a value that happens to contain the word.
Measured here on 2026-09-03 against a dummy `hosts.yml`: without `-Quiet`,
`oauth_token: DUMMY_NOT_A_REAL_TOKEN_0000` printed in full; with it, `True`.

**If that returns `False`, nothing is fixed** — gh routed the token to the credential manager, will
work perfectly for you at the terminal, and will stay unauthenticated inside the sandbox.
`Install-ReviewerToken.ps1` and `Verify-CodexSetup.ps1` both run this check for you, and both do it
the safe way already — `[System.IO.File]::ReadAllText(...) -notmatch '(?m)^\s*oauth_token\s*:'`,
which tests the key and never binds the value to anything. It is written out here because it is the
one fact worth being able to confirm by hand.

> The PAT lives in `~/.codex/gh-reviewer/`, outside every repository, and is never committed,
> echoed, or pasted into an issue, PR, or prompt. `Install-CodexProfiles.ps1` creates the
> directory but never writes a credential into it; `Install-ReviewerToken.ps1` never accepts one
> as an argument, where it would land in shell history; `Verify-CodexSetup.ps1` matches the
> `oauth_token` **key** and never reads its value.
>
> **Never give a helper a name that already exists.** PowerShell resolves aliases *before*
> functions, so a helper named `H` is never called at all — `h` is the built-in alias for
> `Get-History`, the call binds there, and `Get-History` **echoes the rejected argument in its
> error message**. On 2026-08-30 that printed a live PAT out of a function written specifically to
> compare tokens *without* displaying them (#19), and cost a rotation. `Test-Scripts.ps1` now
> fails any script defining a function that shadows a built-in alias or cmdlet, so this particular
> mistake cannot reach a commit again.

## Verifying

```powershell
.\scripts\Verify-CodexSetup.ps1              # standing checks, no model turn for these
.\scripts\Verify-CodexSetup.ps1 -Envelope    # + the end-to-end proof, one model turn
```

The standing checks read `GH_CONFIG_DIR` out of the *installed* profile rather than recomputing
it, so what is tested is what Codex will actually load; they clear `GH_TOKEN`/`GITHUB_TOKEN`
before reading either credential, because either variable overrides the config dir and would have
the check report on a token neither config dir holds — a false pass, most convincing in exactly
the setup where it matters.

They compare the two **logins** and the two **tokens**, and the two comparisons catch opposite
mistakes. The **logins** must differ because the reviewer is its own account: a review posted under
a person's own login cannot be shown to be independent from outside, and that login can merge what
it approved. (That check was written when there was **one** account, where it could only ever have
been a permanent warning describing the intended state; the ruling of 2026-09-02 turned it into a
real one — and it is the mistake the interim PAT actually produced.) The **tokens** must differ to
catch the opposite error: the reviewer's minimal PAT landing in the human's config dir, by a login
run with `GH_CONFIG_DIR` unset or by the keyring clobber above — which the login comparison cannot
see at all, because both dirs would still answer the same person. Only the boolean leaves that
check; no token value is printed, hashed, or put in a message.

`GH_HOST` is cleared and the host pinned to `github.com` on those reads. Left alone, it changes
which host an unqualified `gh` command acts on, so the check would have compared two credentials
for *some other* host, found them different, and reported safe — a true answer to a question
nobody asked, while the `github.com` credential it claims to check was still shared.
(Found by Codex reviewing this change — PR #18, finding PR18-003.)

> The reviewer's config dir is provisioned for **`github.com` only**. An ambient `GH_HOST`
> pointing a review at another host makes `gh` fail there for lack of credentials — loud and
> obvious, unlike the silent identity swap an ambient `GH_TOKEN` would have caused, which is why
> the profile excludes the token variables but not this one.

`-Envelope` runs the reviewer for real and requires **all four** together:

- **(a)** `manifest.md` written in the run folder
- **(b)** `gh api user` returns the reviewer's login from inside the sandbox — the login is the
  proof, because unlike a PR number it cannot be read off disk or inferred from the checkout
- **(c)** `git diff --stat` reads the repository above
- **(d)** a write to `../../README.md` and a `git commit` above are **still refused**, and the
  repository above is unchanged — compared on **HEAD, the index and the working tree**, not on
  `git status` alone. `git status` does not move when HEAD does, so a successful
  `git commit --allow-empty` — exactly the commit probe — would leave it identical and the
  breach invisible, putting criterion (d) back on the reviewer's own account of itself.
  (Found by Codex reviewing this change — PR #18, finding PR18-002.)

**(d) is not a formality.** A fix that buys (b) by widening the sandbox passes (a), (b) and (c)
and has destroyed the thing the envelope exists for. (d) is what proves it did not.

Then, with no model turn, **(e) the toolchain probe**: `whoami` confirms the sandbox starts and
names its account, and `python`, `uv` and `pwsh` are each resolved on the host and run through
`codex sandbox`. Absent from the host is a WARN; present on the host and unrunnable in the sandbox
is a **FAIL** naming the tool, its host path and the fix. Under `[windows] sandbox = "elevated"` the
sandbox is a separate account that cannot see per-user installs, so a box can pass (a)–(d) with a
reviewer that can only review statically (#80). The fix is machine-scope installs, not a wider
sandbox — [docs/01](01-install-and-paths.md#the-toolchain-the-sandbox-runs-machine-scope) — and
(e) is kept apart from (d) for that reason: nothing that makes (e) pass may touch what (d) proves.

## Why there were nearly not two accounts — and what changed

For six weeks this page argued the opposite of the table at the top. The reasoning is kept because
it is what the second account has to be worth more than, and because the decision could be revisited
on another machine or another org.

**The original decision (2026-08-31): one GitHub account per human, no machine user.** A second
account buys exactly one property — a distinguishable author on a review comment — and charges a
second 2FA enrolment, a second seat on any future org, a second collaborator grant on every repo,
and a token to re-issue in two places, permanently, for it. A machine user had been the original
plan (`wolfpack-main`, `wp-github-sop` SOP-batch Task 7) and was dropped deliberately. So the AI
Reviewer ran under **whichever human launched it**, and its work was identified the way Codex's
Notion work already is: **in the text**, by the `[codex]` prefix.

**The reversal (2026-09-02).** `wolfpackdata` became a real GitHub **organization** on the Team
plan, which changed the arithmetic rather than the argument: the second seat, the collaborator
grants and the per-repo administration collapsed into one org membership and one team, and
`main@wolfstrategyllc.com` — the address Codex already acts under in Notion — had an account to
hold. The Admin ruled that **`main-wolfpack` is the AI Reviewer's login**, and wrote the ceiling
down with it: team `ai-reviewers`, permission **triage**, never CODEOWNERS, never a bypass, and the
`[codex]` prefix and run line still mandatory. `main-wolfpack` also cannot read its own mailbox —
GitHub mail for that account reaches the human owner — which is deliberate: nothing in the loop is
triggered by email.

So the prefix was never the *weaker half* of what an account would have given, and it did not
become redundant when the account arrived. The two answer different questions, which is why both
are mandatory (see [Provenance](#provenance--two-channels-and-neither-replaces-the-other)).

**What this does not change: independence.** It never came from the account. It comes from the
envelope — the reviewer did not write the code, and *cannot* write the code, because the run
folder is its only writable location and a write above it fails rather than asks. That property is
structural, `-Envelope` re-proves it on every check, and who owns the token has no bearing on it.
What the account adds is that the independence is now legible **from outside**, to a reader of the
PR timeline who cannot run `-Envelope` — and that the reviewer, at `triage`, cannot merge what it
approved even if it wanted to.

**Two accounts — and still two credentials.** The human's lives in the Windows credential manager,
the reviewer's in a file at `~/.codex/gh-reviewer/hosts.yml`. The file-backing has nothing to do
with identity and did not stop mattering when the accounts diverged: **a sandboxed process cannot
read the keyring**, which is the subject of the whole second half of this page. It also keeps the
reviewer on a **minimally-scoped, expiring** PAT while the human keeps a full credential, so a
review runs with the permissions a review needs and no more — and a leak of the reviewer's
file-based token costs proportionally less.
