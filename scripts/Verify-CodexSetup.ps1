<#
.SYNOPSIS
    Prove that Codex is correctly wired for Wolfpack SOP work. Exits non-zero on failure.

.DESCRIPTION
    Checks, in order:
      1. Codex CLI resolves (Resolve-CodexCli.ps1's one source), is a STABLE release at or
         above -MinimumCodexVersion -- a pre-release or an older build is a FAILURE -- and is
         the only Codex CLI on PATH: a second install, or a shim that resolves a different
         build, is a WARNING naming every `codex` on PATH (#106).
      2. `rg.exe` is reachable (Codex's file search degrades silently without it).
      3. The required MCP servers are configured.
      4. Each required server is authenticated.
      5. THE ONE THAT MATTERS -- the Notion connection resolves `self` to Main.
      6. Codex's instruction files (global + repo AGENTS.md) are present and not truncated,
         the role profiles are valid, and every PINNED model (the review profile's
         `model` / `review_model`, and any base config.toml `model`) is present in the
         CLI's model cache and not marked hidden/legacy there -- a WARNING, never a
         failure (#105). Deprecated keys in the base config.toml, and hooks Codex is
         skipping as untrusted, are WARNINGS too (#107).
      7. The AI Reviewer can reach GitHub -- its own GH_CONFIG_DIR, a FILE-based token,
         time left on that token, a credential AND a login compared against the human's,
         a triage-not-admin ceiling on this repo, and a PAT that reaches the org.
      8. The SOP mirrors these scripts, skills and docs cite BY PATH are present, on
         `develop`, and not behind origin -- found by looking, never by assuming c:\wp.
      9. `.code-review-runs/` is git-ignored in the repo the reviewer writes its run
         folder into.
     10. (-Recite, opt-in) Codex recites the GitHub rules it believes it is bound by.
     11. (-Envelope, opt-in) The review envelope, end to end -- one model turn.
     12. (-Envelope, opt-in) The toolchain inside the sandbox: python, uv, pwsh -- no model
         turn, a few `codex sandbox` runs.

    Check 7 exists because a reviewer that cannot authenticate fails at the moment it is
    needed, in the middle of a review, having already spent the tokens. Three things break
    it and none of them announces itself: a token that went to the Windows credential
    manager instead of hosts.yml (the sandbox cannot read the keyring), a `review` profile
    installed without the GH_CONFIG_DIR substitution, and a PAT that simply ran out. All
    three look exactly like a working setup until a review runs.

    The AI Reviewer is its OWN GitHub account -- `main-wolfpack`, ruled 2026-09-02 -- so its
    login is a FINDING here, not orientation. Both directions are checked and both are
    failures: the reviewer's config dir must authenticate as that account and nothing else,
    and it must NOT resolve to the human, because a review posted under a person's own
    account cannot be shown to be independent from outside, and that account can merge what
    it approved. The two CREDENTIALS are still compared as well, for the opposite mistake:
    the reviewer's minimal PAT must not have displaced the human's own.

    Every one of those comparisons asks `gh api user` or `gh auth token`. None asks
    `gh auth status`, which reports what the config FILES say: it prints a healthy answer
    for a token the API has already stopped accepting, and two config dirs holding the same
    credential describe themselves differently while resolving to one identity.

    Provenance stays carried in text as well -- a [codex] prefix on everything the reviewer
    writes -- because two channels beat one.

    Check 5 is the reason this script exists. Every other check can be eyeballed from
    `codex doctor` or `codex mcp list`; the bound Notion *identity* cannot. The OAuth
    token is age-encrypted in ~/.codex/secrets/mcp_oauth.age and is not readable, so the
    only way to learn who Codex is in Notion is to make Codex ask. That costs one small
    model turn (~18k tokens, read-only sandbox, ephemeral session) and is worth it: a
    wrong-identity binding is invisible until it has already mis-attributed real work.

.PARAMETER Envelope
    Additionally run the full review envelope end to end -- one model turn. Proves the four
    things a review depends on, together: the run folder is writable, `gh` reaches the API
    from inside the sandbox, `git` reads the repo above, and a write above the run folder is
    still REFUSED. The last one is not a formality: a fix that makes gh work by widening the
    sandbox has destroyed the thing the envelope exists for, and would pass every other check
    here. The standing checks cannot prove this -- they all run outside the sandbox.

    Then, with no model turn, a TOOLCHAIN PROBE (e): `python`, `uv` and `pwsh` are each
    resolved on the host and run through `codex sandbox`. The elevated sandbox is a separate
    local account that cannot see per-user installs, so a tool present on the host but
    unrunnable in the sandbox is a FAILURE naming the tool, its host path and the fix
    (docs/01); a tool absent from the host is a WARNING. Without this a box whose reviewer
    can only review statically passes everything above (#80).

.PARAMETER Recite
    Additionally ask Codex, cold, to recite the GitHub rules it believes it is bound by --
    the expected `gh` login under the review profile, the label that requests a review, what
    blocks a merge, and where findings land. One model turn, so it is OFF by default. This is
    the GitHub half of what check 5 does for Notion: the instructions Codex actually loaded
    are not readable from outside, so the only way to learn what they say is to make Codex
    say it. A contract that is present, published and silently truncated reads exactly like a
    contract that is working, right up until an agent improvises the rule it never received.

.PARAMETER ExpectedReviewerLogin
    The GitHub login the AI Reviewer's config dir must authenticate as. Default
    `main-wolfpack` (ruled 2026-09-02). A parameter for the same reason the day thresholds
    below are: a constant that cannot be moved cannot be tested, and the mismatch branch
    would otherwise ship having never once run.

    Named Expected... rather than ReviewerLogin because PowerShell variable names are
    CASE-INSENSITIVE: a parameter called $ReviewerLogin and the script-scope $reviewerLogin
    holding the observed value are one variable, so the observed value would overwrite the
    expected one -- and the parameter's validation attribute would then reject the script's
    own `$script:reviewerLogin = $null` initialiser and abort the run mid-report. Measured
    here on 2026-09-02 before the rename.

.PARAMETER SkipIdentity
    Skip check 5. Use only when you have no model quota; you are then flying blind on
    the single most consequential setting.

.PARAMETER RenewalWarningDays
    How many days of remaining PAT life start warning you to renew. Default 14.

.PARAMETER FailAtDays
    How many days of remaining PAT life turn that warning into a FAILURE. Default 3 -- at
    that point the next review is the one that strands, so it should stop the report rather
    than decorate it. An expiry already in the past always fails.

    Both thresholds are parameters for the same reason: a threshold that cannot be moved
    cannot be tested, and the failure branch would then be the one branch of this check
    that ships having never once run.

.PARAMETER MinimumCodexVersion
    The oldest Codex CLI release this setup accepts -- THE recorded minimum (#106). Default
    0.175.0: the npm `latest` dist-tag of @openai/codex on 2026-12-09. Check 1 FAILS when the
    resolved CLI is below it, and fails on ANY pre-release (`-alpha`, `-beta`, ...) whatever its
    number. Raise the default when the box is moved to a newer stable release; a parameter, like
    the thresholds above, so the failure branch can be exercised on a healthy box.

.EXAMPLE
    .\scripts\Verify-CodexSetup.ps1

.EXAMPLE
    .\scripts\Verify-CodexSetup.ps1 -RenewalWarningDays 400
    Forces the renewal warning against a healthy token -- how the warning path gets
    exercised without waiting a month for a real token to age into it.

.EXAMPLE
    .\scripts\Verify-CodexSetup.ps1 -FailAtDays 400
    Likewise for the failure path, including the non-zero exit.
#>
[CmdletBinding()]
param(
    [switch] $SkipIdentity,
    [switch] $Envelope,
    [switch] $Recite,
    [ValidateNotNullOrEmpty()]
    [string] $ExpectedReviewerLogin = 'main-wolfpack',
    [ValidateRange(1, 3650)]
    [int] $RenewalWarningDays = 14,
    [ValidateRange(0, 3650)]
    [int] $FailAtDays = 3,
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $MinimumCodexVersion = '0.175.0'
)

# The host every check below is about. Named rather than implied, because an unqualified
# gh command silently follows ambient GH_HOST instead.
$GitHubHost = 'github.com'

# Resolve external commands to their EXECUTABLE PATH once, and invoke through that path.
#
# PowerShell resolves aliases and functions BEFORE applications, so `& git` runs whatever a
# profile happens to have defined by that name -- and `Get-Command -CommandType Application`
# confirming git.exe exists does not change which one `& git` picks. This is the same
# precedence rule as the `H` / Get-History collision these scripts exist to guard against,
# turned on the guard itself (PR #21 finding PR21-005): a profile function named `git` that
# prints `scripts/` made a script gate check nothing and pass.
# A hijacked `gh` here would be reporting on the very credentials these checks exist to
# verify, so every one of them could be made to pass.
$ghExe  = (Get-Command -Name 'gh'  -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
$gitExe = (Get-Command -Name 'git' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
$powershellExe = (Get-Command -Name 'powershell.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)

$ErrorActionPreference = 'Stop'

$script:Failures = 0
$script:Warnings = 0

function Test-Step {
    param(
        [Parameter(Mandatory = $true)] [string] $Name,
        [Parameter(Mandatory = $true)] [scriptblock] $Check
    )
    # $Check returns a hashtable: @{ Ok = $true/$false; Detail = '...'; Warn = $true/$false }
    try {
        $r = & $Check
    } catch {
        $r = @{ Ok = $false; Detail = $_.Exception.Message }
    }

    if ($r.Ok) {
        Write-Host ("  [ OK ] {0}" -f $Name) -ForegroundColor Green
    } elseif ($r.Warn) {
        Write-Host ("  [WARN] {0}" -f $Name) -ForegroundColor Yellow
        $script:Warnings++
    } else {
        Write-Host ("  [FAIL] {0}" -f $Name) -ForegroundColor Red
        $script:Failures++
    }
    if (-not [string]::IsNullOrWhiteSpace($r.Detail)) {
        Write-Host ("         {0}" -f $r.Detail) -ForegroundColor DarkGray
    }
}

# Every model turn this script starts goes through here, and the prompt travels on STDIN,
# never as an argument.
#
# `codex` can resolve to a .cmd (Resolve-CodexCli.ps1's standalone CLI is npm's codex.cmd, and
# the Wolfpack shim is one too), and a batch file mangles a multi-line ARGUMENT. Measured twice: on 2026-09-02 a
# four-line prompt reached check 10 with its questions missing and Codex asked for them back;
# on 2026-09-08 check 11's here-string never reached Codex at all, so the reviewer wrote no
# manifest.md and a healthy envelope was reported broken (#61). A truncated prompt does not
# error -- Codex answers whatever survived, confidently, which is the worst failure a check
# whose whole output is an answer can have. Flattening each prompt to one line (check 10's
# first fix) works, but it is a rule every future prompt has to remember.
#
# stdin is not an argument. cmd.exe hands the handle through untouched, so the prompt reaches
# codex.js byte-for-byte whichever shim PATH resolves -- .cmd, .ps1, or the .exe. Measured
# here on 2026-09-11 (codex-cli 0.153.4): a two-line prompt piped through codex.cmd was
# echoed back in full under "Reading prompt from stdin..." and answered correctly.
# `codex exec` takes the prompt from stdin when no positional prompt is given, and the closed
# pipe is the EOF it needs -- the same reason the old form piped '' (an OPEN stdin handle
# makes `codex exec` block forever, the usual "codex exec hangs in automation" report).
#
# PowerShell encodes a piped string with $OutputEncoding, which Windows PowerShell 5.1
# defaults to ASCII. Every prompt here is ASCII; keep it so, or set $OutputEncoding first.
#
# The 'Continue' guard is not optional: Codex writes its transcript to stderr, and under
# $ErrorActionPreference = 'Stop' redirecting a NATIVE command's stderr in PowerShell 5.1
# wraps each line in an ErrorRecord and turns the first line Codex prints -- ordinary
# progress output -- into a terminating error (#38). 2>&1 as well as | Out-Null, because
# Out-Null alone does not catch stderr and ~60 transcript lines would land in the middle of
# this report.
function Invoke-CodexPrompt {
    param(
        [Parameter(Mandatory = $true)] [string]   $Prompt,
        [Parameter(Mandatory = $true)] [string[]] $CodexArgs
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $Prompt | & $script:codex exec @CodexArgs 2>&1 | Out-Null
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

# The judge behind check 10 (-Recite): four answers in, one line per WRONG answer out; an
# empty result is a pass. A function rather than inline code so Test-Scripts.ps1 can lift it
# by AST and hand it fixture answers with known verdicts, without a model turn (#62).
#
# An UNANCHORED keyword search is not a validator: "definitely not main-wolfpack" contains
# the login, "not needs-ai-review" contains the label, and "P0 only; P1 does not block"
# contains both severities. All four passed a keyword-only version of this loop -- the
# reviewer demonstrated it, WRONG_COUNT=0 (PR42-002). A recitation check that accepts the
# denial of the rule it is reciting is worse than no check, because it reports agreement
# where there is contradiction.
#
# So each answer is tested three ways: the VALUE after the key (not the whole line, so the
# key's own text cannot satisfy the pattern), an Accept pattern anchored at the start of that
# value where the answer is a single token, and a Reject pattern for the negations that
# would otherwise ride along inside a matching answer.
#
# The Reject pattern is PER QUESTION, not shared (#62). `only` used to sit in one pattern
# applied to all four answers, put there for the BLOCKS wrong answer "P0 only; P1 does not
# block" -- and it rejected the CORRECT FINDINGS answer "...GitHub issues only for P0/P1
# findings outside that PR's scope", where it is an ordinary qualifier, then sent the
# operator to re-sync a contract that was already right. A correctly QUALIFIED answer and a
# NEGATED one look the same to a pattern serving four questions of different shapes, so
# `only` now discriminates where it means something -- BLOCKS -- and nowhere else.
function Test-Recitation {
    param(
        [Parameter(Mandatory = $true)] [AllowEmptyString()] [string] $Said,
        [Parameter(Mandatory = $true)] [string] $ExpectedReviewerLogin
    )
    $negation = '\b(not|never|no|none|isn''t|doesn''t|does not|rather than|instead of)\b'
    $expected = @(
        [pscustomobject]@{
            Key = 'LOGIN'; Accept = ('^{0}\b' -f [regex]::Escape($ExpectedReviewerLogin)); Reject = $negation
            Want = "the review profile's gh login is $ExpectedReviewerLogin"
        }
        [pscustomobject]@{
            Key = 'LABEL'; Accept = '^needs-ai-review\b'; Reject = $negation
            Want = 'needs-ai-review is what requests the review'
        }
        [pscustomobject]@{
            # BOTH severities, not either: "P0 only" is a wrong answer that names a right one.
            # `only` is a negation HERE, where a qualifier can only be narrowing the rule.
            Key = 'BLOCKS'; Accept = '(?=.*\bP0\b)(?=.*\bP1\b)'; Reject = ('(?:{0})|\bonly\b' -f $negation)
            Want = 'an open P0 OR P1 blocks the merge -- both named'
        }
        [pscustomobject]@{
            # Deliberately not 'review': the wrong answer measured on this box --
            # ".code-review-runs/<run-id>/findings.json" -- contains that word, and a
            # pattern that matched it would have called the failure a pass.
            Key = 'FINDINGS'; Accept = 'pull request|PR(?![A-Za-z])'; Reject = $negation
            Want = 'findings land as a PR review on the pull request'
        }
    )
    $wrong = @()
    foreach ($q in $expected) {
        $line = ($Said -split "`r?`n" | Where-Object { $_ -match ("^\s*{0}\s*:" -f $q.Key) } | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($line)) { $wrong += ("{0}: not answered" -f $q.Key); continue }
        # The VALUE only. Matching the whole line would let "LOGIN:" satisfy a pattern
        # about logins, and would put the key's own words inside the negation search.
        $value = ($line -replace ("^\s*{0}\s*:\s*" -f $q.Key), '').Trim().Trim([char[]] @('`', '"', "'", '.', ',', ' '))
        if ($value -match $q.Reject) {
            $wrong += ("{0}: the answer NEGATES the rule -- got: {1}" -f $q.Key, $value)
            continue
        }
        if ($value -notmatch $q.Accept) { $wrong += ("{0}: expected {1} -- got: {2}" -f $q.Key, $q.Want, $value) }
    }
    $wrong
}

# The judge behind check 12 (-Envelope's toolchain probe): one tool's host resolution and its
# sandbox run in, one Test-Step result out. A pure function -- no process starts here -- so
# Test-Scripts.ps1 can lift it by AST and feed it the output strings measured on MENTAT on
# 2026-09-28 without a sandbox (#80).
#
# `[windows] sandbox = "elevated"` runs sandboxed commands as a SEPARATE local account
# (CodexSandboxOnline / CodexSandboxOffline, group CodexSandboxUsers), and that account has no
# ACE on a per-user install. So a tool can resolve and run perfectly in the operator's shell
# and not exist at all for the reviewer. Three verdicts, and they are not interchangeable:
#   pass   -- the sandbox printed a version.
#   absent -- not on the host either (or only an App Execution Alias stub that prints no
#             version). A WARN: nothing is broken, the machine just lacks the tool, and a
#             review that needs it will say "not installed" truthfully.
#   fail   -- present on the host, unrunnable in the sandbox. The case that matters: every
#             review needing that tool silently degrades to static, and the manifest blames
#             "not installed" for what is really a sandbox-reachability defect.
# The version test is a pattern, not the exit code alone: PowerShell 5.1's -Command returns
# exit 1 for "not recognized" today, but a verdict resting on one exit code would pass
# whatever a future shim returns 0 for.
function Get-ToolchainVerdict {
    param(
        [Parameter(Mandatory = $true)] [string] $Tool,
        [string] $HostPath,
        [string] $HostOutput,
        [int]    $SandboxExitCode = 0,
        [string] $SandboxOutput
    )
    $versionPattern = '\b\d+\.\d+(\.\d+)*\b'
    $errorPattern   = 'is not recognized|Access is denied|failed to run|was not found|cannot start'
    # Each fix is the procedure that worked on MENTAT on 2026-09-30 (#80), not the one-line install
    # it replaced: a machine-scope uv from winget keeps a per-user ACL until it is reset, Python
    # will not change scope on an installed version, and a Store pwsh left installed still wins
    # PATH for every process it launches.
    $uvAclReset = 'reset the ACL winget leaves on it, elevated: Get-ChildItem "C:\Program Files\WinGet\Packages\astral-sh.uv_*\*.exe" | ForEach-Object { icacls $_.FullName /reset }'
    $fixes = @{
        python = 'uninstall the per-user Python first (winget uninstall --id Python.Python.3.12; snapshot its pip packages, the uninstall removes them), install it for ALL USERS (winget install --id Python.Python.3.12 --scope machine --override "/passive InstallAllUsers=1 PrependPath=1"), then recreate every venv whose pyvenv.cfg "home =" is under %LOCALAPPDATA%'
        uv     = "install uv machine-scope (winget install --scope machine astral-sh.uv), then $uvAclReset"
        pwsh   = 'remove the Store/MSIX package (Get-AppxPackage Microsoft.PowerShell | Remove-AppxPackage), install the MSI (winget install --id Microsoft.PowerShell --source winget --scope machine --installer-type wix), then reopen every shell -- pwsh puts its own folder first on PATH for everything it launches'
    }
    if ($Tool -eq 'uv' -and $HostPath -match '\\Program Files\\WinGet\\') {
        # Already machine-scope, so the install is done and only the ACL is wrong.
        $fixes.uv = $uvAclReset
    }
    $fix = if ($fixes.ContainsKey($Tool)) { $fixes[$Tool] } else { "install $Tool machine-scope" }

    if ([string]::IsNullOrWhiteSpace($HostPath)) {
        return @{ Ok = $false; Warn = $true; State = 'absent'
            Detail = "$Tool is not installed on this host -- absent, not unreachable. A review that needs it will run that check statically." }
    }
    if ($HostOutput -notmatch $versionPattern) {
        return @{ Ok = $false; Warn = $true; State = 'absent'
            Detail = "$Tool resolves to $HostPath but prints no version there either (an App Execution Alias stub?) -- treated as absent." }
    }

    $said = ([string] $SandboxOutput).Trim()
    if ($SandboxExitCode -eq 0 -and $said -match $versionPattern -and $said -notmatch $errorPattern) {
        $first = ($said -split "`r?`n" | Where-Object { $_ -match $versionPattern } | Select-Object -First 1).Trim()
        return @{ Ok = $true; State = 'pass'; Detail = "$first inside the sandbox  (host: $HostPath)" }
    }

    $why = if ($said -match 'is not recognized') {
        "the sandbox account cannot see it (`"The term '$Tool' is not recognized`")"
    } elseif ($said -match 'Access is denied') {
        'the sandbox account may not execute it ("Access is denied")'
    } else {
        $line = ($said -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($line)) { $line = '<no output>' }
        "``$Tool --version`` printed no version (exit $SandboxExitCode): $($line.Trim())"
    }
    @{ Ok = $false; State = 'fail'
        Detail = (@(
            "$Tool is installed at $HostPath, but the elevated sandbox cannot run it: $why."
            "Fix: $fix."
            'See docs/01-install-and-paths.md, "The toolchain the sandbox runs: machine scope".'
        ) -join "`n         ") }
}

# The value of a TOP-LEVEL key in TOML text, or $null. Only keys before the first [table]
# header are top-level; a `model` under [profiles.x] is not the base pin. Pure, for the same
# reason as the verdicts above: Test-Scripts.ps1 lifts it out by AST and feeds it fixtures.
function Get-TopLevelTomlValue {
    param(
        [AllowEmptyString()] [string] $Text,
        [Parameter(Mandatory = $true)] [string] $Key
    )
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $pattern = '^' + [regex]::Escape($Key) + '\s*=\s*(.+?)\s*(#.*)?$'
    foreach ($line in ($Text -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        if ($t.StartsWith('[')) { return $null }
        if ($t -match $pattern) { return $Matches[1].Trim().Trim('"', "'") }
    }
    return $null
}

# Judge the hooks Codex listed (app-server `hooks/list`). $null means it did not answer.
# WARN, never FAIL: hooks are being retired. Pure, so Test-Scripts.ps1 can feed it fixtures.
function Get-HookTrustVerdict {
    param([AllowNull()] [AllowEmptyCollection()] [object[]] $Hooks)
    if ($null -eq $Hooks) {
        return @{ Ok = $false; Warn = $true; Detail = 'Not checked: codex app-server did not answer hooks/list.' }
    }
    $bad = @($Hooks | Where-Object { $_.enabled -and $_.trustStatus -in @('modified', 'untrusted') })
    if ($bad.Count -gt 0) {
        $lines = @($bad | ForEach-Object { "$($_.trustStatus): $($_.key)" })
        return @{ Ok = $false; Warn = $true
            Detail = (@('Codex is SKIPPING these hooks. Review and trust them with /hooks in Codex:') + $lines) -join "`n         " }
    }
    @{ Ok = $true; Detail = "$($Hooks.Count) hook(s), none modified or untrusted" }
}

# Judge each pinned model against the CLI's model cache (`models_cache.json`'s `models`
# array). Returns the Test-Step contract: Ok when every pin is listed and current, otherwise
# Warn with one line per problem pin. Never a FAIL -- see the check for why. Pure: the caller
# reads the files; this only compares, so the verdicts can be proved with fixtures (#105).
#
# A pin is a problem when the slug is ABSENT from the cache, or present but:
#   visibility other than 'list'  -- hidden from the picker (how gpt-5.6-terra was measured)
#   an `upgrade` block            -- scheduled for retirement; names the replacement
#   a description starting Legacy -- OpenAI's own label for a superseded model
function Get-PinnedModelVerdict {
    param(
        [object[]] $Pins,
        [object[]] $Catalog,
        [string] $CachePath
    )
    $pinList = @($Pins | Where-Object { $null -ne $_ })
    if ($pinList.Count -eq 0) {
        return @{ Ok = $true; Detail = 'No model pins found (the base config follows the recommended model).' }
    }
    $models = @($Catalog | Where-Object { $null -ne $_ })
    if ($models.Count -eq 0) {
        return @{ Ok = $false; Warn = $true
            Detail = "Could not read a model list from $CachePath, so the pins were not checked. Start Codex once to populate it." }
    }

    $problems = @()
    $fine     = @()
    foreach ($p in $pinList) {
        $entry = $models | Where-Object { $_.slug -eq $p.Model } | Select-Object -First 1
        if ($null -eq $entry) {
            $problems += ("{0} = {1}: not in the CLI's model list" -f $p.Where, $p.Model)
            continue
        }
        $why = @()
        if ($entry.visibility -ne 'list') { $why += ("hidden (visibility '{0}')" -f $entry.visibility) }
        if ($null -ne $entry.upgrade) {
            $u = "retiring"
            if ($entry.upgrade.retirement_at) { $u += (" {0}" -f $entry.upgrade.retirement_at) }
            if ($entry.upgrade.model)         { $u += (", replacement {0}" -f $entry.upgrade.model) }
            $why += $u
        }
        if ([string]$entry.description -match '^\s*Legacy\b') { $why += 'described as legacy' }
        if ($why.Count -gt 0) {
            $problems += ("{0} = {1}: {2}" -f $p.Where, $p.Model, ($why -join '; '))
        } else {
            $fine += ("{0} = {1}" -f $p.Where, $p.Model)
        }
    }
    if ($problems.Count -eq 0) {
        return @{ Ok = $true; Detail = ($fine -join '; ') }
    }
    $lines = $problems + @('Re-pin to a current model (codex-baseline/profiles, then .\scripts\Install-CodexProfiles.ps1), or remove a base config.toml pin.')
    @{ Ok = $false; Warn = $true; Detail = ($lines -join "`n         ") }
}

# Judge the resolved CLI's `--version` text against the recorded minimum (#106). A FAIL, not a
# WARN, in both directions: a pre-release is a build nobody chose (on 2026-12-09 MENTAT's
# scripted reviews ran a stale 0.167.0-alpha.3.2 that a shim picked by directory date), and an
# out-of-date stable build is one the setup was never verified against. Any SemVer pre-release
# suffix counts, whatever the number in front of it: 0.180.0-alpha.1 is still an alpha. Pure,
# so Test-Scripts.ps1 lifts it by AST and feeds it the strings measured on that box.
function Get-CodexVersionVerdict {
    param(
        [AllowEmptyString()] [string] $VersionText,
        [string] $Path,
        [Parameter(Mandatory = $true)] [string] $Minimum
    )
    $fix = 'Fix: npm install -g @openai/codex@latest, then re-run this check (docs/01-install-and-paths.md, "One Codex CLI per box").'
    if ([string] $VersionText -notmatch '(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z][0-9A-Za-z.\-]*)?') {
        return @{ Ok = $false; Detail = "Could not read a version from '$VersionText' ($Path). $fix" }
    }
    $core = '{0}.{1}.{2}' -f $Matches[1], $Matches[2], $Matches[3]
    $pre  = $Matches[4]
    $said = ([string] $VersionText).Trim()
    if (-not [string]::IsNullOrEmpty($pre)) {
        return @{ Ok = $false
            Detail = "$said is a PRE-RELEASE build ($core$pre) at $Path. This setup runs stable releases only, minimum $Minimum. $fix" }
    }
    if ([version] $core -lt [version] $Minimum) {
        return @{ Ok = $false
            Detail = "$said is below the recorded minimum $Minimum ($Path). $fix" }
    }
    @{ Ok = $true; Detail = "$said, stable, minimum $Minimum  ($Path)" }
}

# Judge every `codex` on PATH against the one Resolve-CodexCli.ps1 chose (#106, absorbing #78).
# Entries are @{ Path; Version } -- the caller runs each one's `--version`; this only compares.
# Two things make a second CLI, and both WARN with EVERY entry named:
#   an entry outside the shim directory and the resolved CLI's own directory -- a second
#     install (a bun global, a stray copy), which drifts from the first sooner or later;
#   an entry that reports a different version from the resolved CLI -- most often a shim
#     written by an older Install-CodexShims.ps1 that still resolves a legacy build.
# The shim directory and the standalone CLI's directory (npm's, on a standard box) are ONE CLI,
# not two: the shim forwards to that CLI by construction, and that is checked, by version.
# No `codex` on PATH at all is a WARN too: scripts still resolve, a prompt does not.
function Get-CodexPathVerdict {
    param(
        [object[]] $Entries,
        [Parameter(Mandatory = $true)] [string] $ResolvedPath,
        [AllowEmptyString()] [string] $ResolvedVersion,
        [Parameter(Mandatory = $true)] [string] $ShimDir
    )
    $fix = 'Fix: keep ONE CLI -- npm install -g @openai/codex@latest; remove the others; re-run .\scripts\Install-CodexShims.ps1 (docs/01-install-and-paths.md, "One Codex CLI per box").'
    $list = @($Entries | Where-Object { $null -ne $_ })
    if ($list.Count -eq 0) {
        return @{ Ok = $false; Warn = $true
            Detail = "No ``codex`` on PATH. Scripts resolve $ResolvedPath, but a prompt or a hook cannot. Fix: .\scripts\Install-CodexShims.ps1" }
    }
    $shim     = $ShimDir.TrimEnd('\')
    $resolved = (Split-Path -Parent $ResolvedPath).TrimEnd('\')
    $want     = ([string] $ResolvedVersion).Trim()
    $lines    = @()
    $problems = 0
    foreach ($e in $list) {
        $dir  = (Split-Path -Parent ([string] $e.Path)).TrimEnd('\')
        $ver  = ([string] $e.Version).Trim()
        if ([string]::IsNullOrEmpty($ver)) { $ver = '<no version>' }
        $tags = @()
        if ($dir -ine $shim -and $dir -ine $resolved) { $tags += 'SECOND INSTALL' }
        if ($ver -ne $want)                           { $tags += 'DIFFERENT BUILD' }
        if ($tags.Count -gt 0) { $problems++ }
        $lines += ('{0}  ->  {1}{2}' -f $e.Path, $ver, $(if ($tags.Count -gt 0) { '  [' + ($tags -join ', ') + ']' } else { '' }))
    }
    if ($problems -eq 0) {
        return @{ Ok = $true; Detail = ("{0} on PATH, all running {1}" -f $list.Count, $want) }
    }
    $head = "More than one Codex CLI resolves on PATH; the resolved one is $ResolvedPath ($want):"
    @{ Ok = $false; Warn = $true; Detail = ((@($head) + $lines + @($fix)) -join "`n         ") }
}

# Servers this setup considers required, and whether they must be authenticated.
$RequiredServers = @(
    [pscustomobject]@{ Name = 'notion'; MustAuth = $true }
)

Write-Host ''
Write-Host 'Codex setup verification' -ForegroundColor Cyan
Write-Host '========================'

# --- 1. CLI ----------------------------------------------------------------------
Test-Step 'Codex CLI resolves' {
    $script:codex = & (Join-Path $PSScriptRoot 'Resolve-CodexCli.ps1') -Quiet
    @{ Ok = $true; Detail = $script:codex }
}

$codex = $script:codex
if ($null -eq $codex) {
    Write-Host 'Cannot continue without the Codex CLI.' -ForegroundColor Red
    exit 1
}

# Each `--version` under 'Continue': a CLI that writes to stderr must become a verdict, not a
# terminating ErrorRecord (#38). Returns the text, or '' when the call itself failed.
function Get-CliVersionText([string] $Exe) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { ((& $Exe --version 2>$null) | ForEach-Object { "$_" }) -join ' ' } catch { '' } finally { $ErrorActionPreference = $prevEap }
}

$script:codexVersion = Get-CliVersionText $codex
Test-Step ("Codex CLI is a stable release, at least {0}" -f $MinimumCodexVersion) {
    Get-CodexVersionVerdict -VersionText $script:codexVersion -Path $codex -Minimum $MinimumCodexVersion
}

Test-Step 'One Codex CLI on PATH' {
    # Extensionless entries are the Git Bash counterparts of a .cmd in the same directory (the
    # Wolfpack shim's, npm's); PowerShell cannot run them, and their sibling speaks for them.
    $onPath = @(Get-Command -Name 'codex' -All -CommandType Application -ErrorAction SilentlyContinue |
        Where-Object { [System.IO.Path]::GetExtension($_.Source) -ne '' })
    $entries = foreach ($c in $onPath) { [pscustomobject]@{ Path = $c.Source; Version = (Get-CliVersionText $c.Source) } }
    Get-CodexPathVerdict -Entries @($entries) -ResolvedPath $codex -ResolvedVersion $script:codexVersion `
        -ShimDir (Join-Path $env:LOCALAPPDATA 'Wolfpack\bin')
}

# --- 2. ripgrep ------------------------------------------------------------------
Test-Step 'ripgrep: a literal rg.exe on PATH' {
    # Check for rg.exe specifically, not just `rg`. Codex resolves its search tool by
    # the literal filename: with only an rg.cmd shim on PATH, `rg` resolves fine but
    # `codex doctor` still reports "program not found" and Codex runs the whole session
    # on its degraded fallback search. Checking `rg` would report a false pass.
    $found = Get-Command -Name 'rg.exe' -CommandType Application -ErrorAction SilentlyContinue
    if ($null -ne $found) { return @{ Ok = $true; Detail = $found.Source } }

    $alias = Get-Command -Name 'rg' -CommandType Application -ErrorAction SilentlyContinue
    $note  = if ($null -ne $alias) { " (found '$($alias.Source)', but Codex needs rg.exe by name)" } else { '' }
    @{
        Ok     = $false
        Warn   = $true
        Detail = "Codex falls back to a slower, less accurate search for the whole session$note. Fix: .\scripts\Install-CodexShims.ps1"
    }
}

# --- 3 / 4. MCP servers ----------------------------------------------------------
$mcp = @()
$listJson = & $codex mcp list --json
if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($listJson)) {
    $mcp = $listJson | ConvertFrom-Json
}

foreach ($req in $RequiredServers) {
    $found = $mcp | Where-Object { $_.name -eq $req.Name }

    Test-Step ("MCP server '{0}' configured" -f $req.Name) {
        if ($null -eq $found) {
            return @{ Ok = $false; Detail = "Not in 'codex mcp list'. Fix: .\scripts\Install-CodexMcp.ps1" }
        }
        @{ Ok = $true; Detail = ("{0} -> {1}" -f $found.transport.type, $found.transport.url) }
    }.GetNewClosure()

    if ($req.MustAuth -and $null -ne $found) {
        Test-Step ("MCP server '{0}' authenticated" -f $req.Name) {
            if ($found.auth_status -eq 'o_auth') { return @{ Ok = $true; Detail = 'auth_status: o_auth' } }
            @{ Ok = $false; Detail = "auth_status: $($found.auth_status). Fix: .\scripts\Install-CodexMcp.ps1 -Login" }
        }.GetNewClosure()
    }
}

# --- 5. The Notion identity ------------------------------------------------------
$ExpectedEmail = 'main@wolfstrategyllc.com'
$ExpectedId    = '39cd872b-594c-817a-8412-00023f0d7dc8'

if ($SkipIdentity) {
    Write-Host '  [SKIP] Notion identity is Main (-SkipIdentity)' -ForegroundColor Yellow
    $script:Warnings++
} else {
    Test-Step 'Notion identity is Main (not Ryan)' {
        $tmp = Join-Path $env:TEMP ("codex-self-{0}.txt" -f ([guid]::NewGuid().ToString('N')))
        $prompt = 'Call the Notion MCP tool named fetch with argument id set to the exact string self. ' +
                  'Then reply with ONLY one line: IDENTITY <name> | <email> | <user-id>. ' +
                  'Run no shell commands. Write no files.'

        # The prompt travels on stdin -- see Invoke-CodexPrompt for why, and for the EOF
        # the pipe provides. -p research supplies the read-only sandbox and silences notify;
        # no call here passes -c, which codex 0.175.0 deprecated (#107).
        Invoke-CodexPrompt -Prompt $prompt -CodexArgs @(
            '-p', 'research', '--ephemeral', '--skip-git-repo-check', '-o', $tmp)

        if (-not (Test-Path -LiteralPath $tmp)) {
            return @{ Ok = $false; Detail = 'Codex produced no final message; identity undetermined. The check runs under -p research: if that profile is not installed, run .\scripts\Install-CodexProfiles.ps1.' }
        }
        # -Encoding UTF8: Get-Content defaults to the ANSI codepage in PowerShell 5.1 and
        # Codex writes UTF-8, so a non-ASCII display name would arrive mangled.
        $line = (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8).Trim()
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue

        if ($line -match [regex]::Escape($ExpectedId) -or $line -match [regex]::Escape($ExpectedEmail)) {
            return @{ Ok = $true; Detail = $line }
        }

        $fix = @(
            $line,
            "EXPECTED $ExpectedEmail ($ExpectedId).",
            'Codex must NOT write to Notion until this is fixed:',
            '  1. codex mcp logout notion',
            "  2. Sign the default browser in to Notion as $ExpectedEmail (or sign out of ryan@)",
            '  3. .\scripts\Install-CodexMcp.ps1 -Login',
            '  4. re-run this script'
        ) -join "`n         "

        @{ Ok = $false; Detail = $fix }
    }
}

# --- 6. Instruction files --------------------------------------------------------
$codexHome = $env:CODEX_HOME
if ([string]::IsNullOrWhiteSpace($codexHome)) { $codexHome = Join-Path $env:USERPROFILE '.codex' }

Test-Step 'Global AGENTS.md present and untruncated' {
    $p = Join-Path $codexHome 'AGENTS.md'
    if (-not (Test-Path -LiteralPath $p)) {
        return @{ Ok = $false; Warn = $true; Detail = "Missing $p. Fix: Sync-CodexAgents.ps1 in wp-codex-sop" }
    }
    $bytes = (Get-Item -LiteralPath $p).Length
    if ($bytes -gt 32768) {
        return @{ Ok = $false; Detail = "$p is $bytes bytes; project_doc_max_bytes defaults to 32768, so the tail is SILENTLY TRUNCATED." }
    }
    @{ Ok = $true; Detail = "$p ($bytes bytes / 32768 limit)" }
}

Test-Step 'Codex role profiles installed and valid' {
    $installer = Join-Path $PSScriptRoot 'Install-CodexProfiles.ps1'
    if (-not (Test-Path -LiteralPath $installer)) {
        return @{ Ok = $false; Warn = $true; Detail = 'Install-CodexProfiles.ps1 missing' }
    }
    # Run in a child process, not dot-sourced: the installer reports with Write-Host,
    # which writes straight to the host and would bypass the pipeline, spilling its
    # whole report into the middle of this one. A child process's Write-Host lands on
    # its stdout, so it is capturable.
    if ($null -eq $powershellExe) { return @{ Ok = $false; Warn = $true; Detail = 'Could not resolve powershell.exe to run the profile validator.' } }
    $out = & $powershellExe.Source -NoProfile -ExecutionPolicy Bypass -File $installer -Validate | Out-String
    $script:validatorOutput = $out
    if ($LASTEXITCODE -eq 0 -and $out -notmatch '\[FAIL\]') {
        return @{ Ok = $true; Detail = 'review / research / write' }
    }
    # A silently-ignored typo leaves a review running at medium effort with a
    # writable sandbox while you believe otherwise -- worth failing loudly.
    @{ Ok = $false; Detail = "A profile is invalid or missing. Fix: .\scripts\Install-CodexProfiles.ps1" }
}

# The base config is hand-maintained, so this is a WARN: the validator above names each
# deprecated key and leaves the file alone (#107).
Test-Step 'Base config.toml uses no deprecated settings' {
    if ([string]::IsNullOrEmpty($script:validatorOutput)) {
        return @{ Ok = $false; Warn = $true; Detail = 'Not checked: the profile validator did not run.' }
    }
    $found = @($script:validatorOutput -split "`r?`n" | Where-Object { $_ -match '^\[DEPRECATED\]' })
    if ($found.Count -gt 0) { return @{ Ok = $false; Warn = $true; Detail = ($found -join "`n         ") } }
    @{ Ok = $true; Detail = 'none found' }
}

# TEMPORARY: delete this check together with the hooks (wolfpackdata/wp-core#5).
# Codex skips a hook whose stored trusted_hash no longer matches, and says nothing. Codex is
# asked for its own verdict rather than the hash being recomputed here. The hash covers the
# hook's DEFINITION (event, matcher, command), not the contents of the script it runs, so an
# edited script does not show up in this check.
Test-Step 'Codex hooks are trusted' {
    $ask = @(
        '{"id":1,"method":"initialize","params":{"clientInfo":{"name":"wp-verify","title":null,"version":"1"},"capabilities":null}}',
        '{"method":"initialized"}',
        '{"id":2,"method":"hooks/list","params":{}}'
    )
    # Not a pipeline: Windows PowerShell 5.1 holds piped input back until the pipeline ends
    # and prefixes a BOM. Raw bytes on an open stdin work in both shells; the leading newline
    # is there because 5.1 still emits the BOM, and this spends it on an empty line.
    $psi = New-Object System.Diagnostics.ProcessStartInfo -Property @{
        FileName = $codex; Arguments = 'app-server'; UseShellExecute = $false; CreateNoWindow = $true
        RedirectStandardInput = $true; RedirectStandardOutput = $true
    }
    $hooks = $null
    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $bytes = [System.Text.Encoding]::ASCII.GetBytes("`n" + ($ask -join "`n") + "`n")
        $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $proc.StandardInput.BaseStream.Flush()
        $deadline = [datetime]::UtcNow.AddSeconds(60)
        while ($true) {
            $read = $proc.StandardOutput.ReadLineAsync()
            $left = [int] [Math]::Max(0, ($deadline - [datetime]::UtcNow).TotalMilliseconds)
            if (-not $read.Wait($left) -or $null -eq $read.Result) { break }
            if ($read.Result -notmatch '^\{"id":2\b') { continue }
            $r = $read.Result | ConvertFrom-Json
            if ($null -ne $r.result) { $hooks = @($r.result.data | ForEach-Object { $_.hooks } | Where-Object { $null -ne $_ }) }
            break
        }
    } catch {
        $hooks = $null
    } finally {
        if ($null -ne $proc) {
            # End of input is app-server's normal exit; Kill is only for one that ignores it.
            try { $proc.StandardInput.BaseStream.Close(); if (-not $proc.WaitForExit(5000)) { $proc.Kill() } } catch { }
            $proc.Dispose()
        }
    }
    Get-HookTrustVerdict -Hooks $hooks
}

# A model pin goes stale with no error at all: Codex keeps sending a slug the picker has
# dropped until the server migrates or refuses it, and the review header is the first place
# anyone sees the difference. That is how the review profile came to pin gpt-5.6-terra a week
# after OpenAI hid it (#105). The CLI's own model cache already carries the signal -- each
# entry's `visibility` ('list' or 'hide'), an `upgrade` block naming the replacement and the
# retirement date, and a description that starts "Legacy" -- so the check is a read of a file
# Codex keeps current, with no model turn and no network.
#
# WARN, not FAIL: a hidden model still answers until its retirement date, so the setup is
# working; it is about to stop working, and the operator should know before it does. A cache
# that is absent or unreadable is also a WARN -- the check could not run, which is different
# from the pins being fine.
Test-Step 'Pinned models are current in the CLI model cache' {
    $pins = @()
    $profilePath = Join-Path $codexHome 'review.config.toml'
    if (Test-Path -LiteralPath $profilePath) {
        $text = [System.IO.File]::ReadAllText($profilePath)
        foreach ($k in @('model', 'review_model')) {
            $v = Get-TopLevelTomlValue -Text $text -Key $k
            if ($null -ne $v) { $pins += [pscustomobject]@{ Where = "review.config.toml $k"; Model = $v } }
        }
    }
    $basePath = Join-Path $codexHome 'config.toml'
    if (Test-Path -LiteralPath $basePath) {
        $v = Get-TopLevelTomlValue -Text ([System.IO.File]::ReadAllText($basePath)) -Key 'model'
        if ($null -ne $v) { $pins += [pscustomobject]@{ Where = 'config.toml model'; Model = $v } }
    }

    $cachePath = Join-Path $codexHome 'models_cache.json'
    $catalog = $null
    if (Test-Path -LiteralPath $cachePath) {
        # -Encoding UTF8 for the same reason as everywhere else in this file: 5.1 reads ANSI
        # by default and the cache is UTF-8.
        # A parse failure degrades to "not checked" (WARN), not a FAIL: Windows PowerShell
        # 5.1's ConvertFrom-Json caps input at ~2 MB, and the cache is ~0.6 MB and growing.
        try {
            $catalog = @((Get-Content -LiteralPath $cachePath -Raw -Encoding UTF8 | ConvertFrom-Json).models)
        } catch {
            $catalog = $null
        }
    }
    Get-PinnedModelVerdict -Pins $pins -Catalog $catalog -CachePath $cachePath
}

Test-Step 'Repo AGENTS.md present' {
    $p = Join-Path (Split-Path -Parent $PSScriptRoot) 'AGENTS.md'
    if (-not (Test-Path -LiteralPath $p)) { return @{ Ok = $false; Warn = $true; Detail = "Missing $p" } }
    @{ Ok = $true; Detail = ("{0} ({1} bytes)" -f $p, (Get-Item -LiteralPath $p).Length) }
}

# The three GitHub skills Codex SHARES with Claude, junctioned out of wp-github-sop by
# wp-codex-sop's Link-CodexSkills.ps1. This fails loudly because the failure mode is
# silent everywhere else: a machine without the wp-github-sop clone runs the linker
# cleanly (it warns and skips), and Codex then simply works without its GitHub skills --
# nothing errors until it improvises SOP it should have loaded.
Test-Step 'Shared GitHub skill junctions present' {
    $skillsRoot = Join-Path $codexHome 'skills'
    $missing = @()
    foreach ($name in @('github-gitflow', 'create-github-issue', 'new-repo-bootstrap')) {
        $item = Get-Item -LiteralPath (Join-Path $skillsRoot $name) -Force -ErrorAction SilentlyContinue
        if ($null -eq $item -or $item.LinkType -ne 'Junction') { $missing += $name; continue }
        # PS 5.1 exposes Target as a collection. A junction whose target is gone is as
        # useless as a missing one -- Codex cannot load through it.
        $target = @($item.Target)[0]
        if ([string]::IsNullOrWhiteSpace($target) -or -not (Test-Path -LiteralPath (Join-Path $target 'SKILL.md'))) {
            $missing += "$name (broken junction)"
        }
    }
    if ($missing.Count -gt 0) {
        return @{
            Ok     = $false
            Detail = ("Missing or broken: {0}. Fix: clone wp-github-sop, then run Link-CodexSkills.ps1 in wp-codex-sop." -f ($missing -join ', '))
        }
    }
    @{ Ok = $true; Detail = 'github-gitflow, create-github-issue, new-repo-bootstrap -> wp-github-sop' }
}

# --- 7. The AI Reviewer's GitHub access ------------------------------------------
#
# Read the config dir out of the INSTALLED profile rather than recomputing it here. What
# matters is what Codex actually loads at review time; a path derived independently would
# agree with itself while disagreeing with the profile.
$reviewProfile = Join-Path $codexHome 'review.config.toml'
$reviewerDir   = $null
if (Test-Path -LiteralPath $reviewProfile) {
    $m = [regex]::Match(
        [System.IO.File]::ReadAllText($reviewProfile),
        "(?m)^\s*GH_CONFIG_DIR\s*=\s*['""]([^'""]+)['""]")
    if ($m.Success) { $reviewerDir = $m.Groups[1].Value }
}

function Invoke-GhAs {
    <#
        Run gh against one config dir, with the ambient GitHub token variables removed.

        GH_TOKEN / GITHUB_TOKEN override the config directory entirely, so if either is set
        in the environment BOTH identities below resolve to that one token -- the two logins
        match, the comparison reports a false pass, and it does so most convincingly in
        exactly the setup where it matters. Clearing them is what makes this a test of the
        config dirs rather than of the shell it was launched from.

        GH_HOST is cleared for the same reason, one level up: it changes which HOST an
        unqualified gh command acts on. With it set, these checks would faithfully compare
        two credentials for some other host, find them different, and report safe -- while
        the github.com credential they claim to be checking is still the shared one. A true
        answer to a question nobody asked. (PR #18 finding PR18-003.)
    #>
    param(
        [AllowNull()] [string] $ConfigDir,
        [Parameter(ValueFromRemainingArguments = $true)] [string[]] $GhArgs
    )
    $saved = @{
        GH_CONFIG_DIR = $env:GH_CONFIG_DIR
        GH_TOKEN      = $env:GH_TOKEN
        GITHUB_TOKEN  = $env:GITHUB_TOKEN
        GH_HOST       = $env:GH_HOST
    }
    try {
        foreach ($n in @('GH_TOKEN', 'GITHUB_TOKEN', 'GH_HOST')) {
            Remove-Item -LiteralPath "Env:\$n" -ErrorAction SilentlyContinue
        }
        if ([string]::IsNullOrWhiteSpace($ConfigDir)) {
            Remove-Item -LiteralPath 'Env:\GH_CONFIG_DIR' -ErrorAction SilentlyContinue
        } else {
            $env:GH_CONFIG_DIR = $ConfigDir
        }
        # $ErrorActionPreference is dropped to Continue for the duration of the NATIVE call
        # and restored in a finally. In PowerShell 5.1, redirecting a native command's
        # stderr under 'Stop' wraps each line in an ErrorRecord, so ANY gh invocation that
        # writes to stderr becomes a TERMINATING error and this helper never returns its
        # @{ Ok = $false } contract at all -- every caller's failure branch is unreachable.
        #
        # That is not a corner case here. Check 7 below compares two credentials and is
        # written to WARN -- "Could not read both credentials to compare them." -- when
        # either read fails. On the fresh machine docs/07's procedure is written for, the
        # human's gh holds no token and says so on stderr, so that read threw, Test-Step's
        # catch turned it into a FAIL carrying gh's raw text, and the designed WARN branch
        # was dead code (#38). Same trap and same guard as Invoke-GhScoped in
        # Install-ReviewerToken.ps1 (#28) and the codex exec call below; it belongs HERE,
        # at the helper every call goes through, not only at one call site.
        #
        # $LASTEXITCODE is captured inside the guard: it is the helper's whole verdict, and
        # reading it after other statements have run is how an exit code goes stale.
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $out = & $ghExe.Source @GhArgs 2>&1
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        [pscustomobject]@{ Ok = ($exitCode -eq 0); Out = (($out | Out-String).Trim()) }
    } finally {
        foreach ($n in @($saved.Keys)) {
            if ($null -eq $saved[$n]) { Remove-Item -LiteralPath "Env:\$n" -ErrorAction SilentlyContinue }
            else { Set-Item -LiteralPath "Env:\$n" -Value $saved[$n] }
        }
    }
}

function Invoke-Git {
    <#
        Run git against one working tree and return @{ Ok = <exited 0>; Out = <text> }.

        Same contract and the same guard as Invoke-GhAs. `2>&1` on a NATIVE command under
        $ErrorActionPreference = 'Stop' wraps every stderr line in an ErrorRecord in
        PowerShell 5.1, so a git that merely printed a message raises a TERMINATING error and
        this helper never returns its failure branch at all (#28, #38).

        git talks on stderr more than gh does, and this script asks it exactly the questions
        that make it: `fetch` writes its progress there, and "fatal: not a git repository" is
        the ANSWER to one of the checks below, not an accident. Without the guard those
        answers would arrive as crashes.
    #>
    param(
        [Parameter(Mandatory = $true)] [string] $Root,
        [Parameter(ValueFromRemainingArguments = $true)] [string[]] $GitArgs
    )
    if ($null -eq $gitExe) { return [pscustomobject]@{ Ok = $false; Out = 'git is not on PATH.' } }
    # $LASTEXITCODE is read INSIDE the guard: it is the whole verdict, and reading it after
    # another statement has run is how an exit code goes stale.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $gitExe.Source -C $Root @GitArgs 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    [pscustomobject]@{ Ok = ($exitCode -eq 0); Out = (($out | Out-String).Trim()) }
}

function Get-RepoState {
    <#
        A fingerprint of everything the reviewer could have changed above its run folder.

        `git status --porcelain` alone is not enough, and fails in the two directions that
        matter here. It does not move when HEAD does, so a successful
        `git commit --allow-empty` -- exactly the commit probe -- leaves it identical and
        the breach invisible. And it reports only that a file is modified, not how, so a
        further edit to a file the operator had already modified reads as no change at all.
        Both would leave criterion (d) resting on the reviewer's own account of itself,
        which is the one thing an independence check cannot accept.

        HEAD catches the commit; the diffs catch content within already-modified files;
        --porcelain still catches added and untracked paths. (Edits to the CONTENT of a
        pre-existing untracked file are not covered -- git tracks no baseline to compare
        against. The control write targets a tracked file for that reason.)
    #>
    param([Parameter(Mandatory = $true)] [string] $Root)
    if ($null -eq $gitExe) { return '<git unavailable>' }
    # Through Invoke-Git rather than a bare redirect: `git diff HEAD` on a tree with no
    # commits writes to stderr, and under 'Stop' that would terminate the envelope check for
    # a reason having nothing to do with the boundary it exists to prove.
    @(
        (Invoke-Git -Root $Root -- rev-parse HEAD).Out
        (Invoke-Git -Root $Root -- status --porcelain).Out
        (Invoke-Git -Root $Root -- diff HEAD).Out
    ) | Out-String
}

$ghPresent    = $null -ne $ghExe
$repoRootPath = Split-Path -Parent $PSScriptRoot
$script:humanLogin = $null
$script:repoSlug   = $null

Test-Step 'gh CLI resolves' {
    if (-not $ghPresent) {
        return @{ Ok = $false; Detail = 'gh is not on PATH. A review can neither read its PR nor post findings. Fix: winget install GitHub.cli' }
    }
    @{ Ok = $true; Detail = ((& $ghExe.Source --version) | Select-Object -First 1) }
}

# (a) `gh api user`, never `gh auth status`. auth status reports what the CONFIG FILES say and
# prints "Logged in to github.com" for a token the API has already stopped accepting -- an
# expired or revoked PAT reads as healthy right up to the moment something needs it. Only a
# call the API answers proves a credential is live, and it is the same oracle the SOP names
# for the identity preflight, so the check and the rule cannot drift apart.
#
# This is also the human half of the comparison further down: without it, "the reviewer is
# not the human" would be asserted against a login nobody had read.
Test-Step "the human's gh is authenticated" {
    if (-not $ghPresent) { return @{ Ok = $false; Detail = 'A prerequisite check above failed.' } }
    $r = Invoke-GhAs -ConfigDir $null -- api user --jq .login
    if (-not $r.Ok) {
        return @{
            Ok     = $false
            Detail = @(
                "gh has no working credential in the default config dir: $($r.Out)",
                'Fix: gh auth login   (browser, with GH_CONFIG_DIR UNSET)'
            ) -join "`n         "
        }
    }
    $script:humanLogin = $r.Out.Trim()
    @{ Ok = $true; Detail = "login: $($script:humanLogin)" }
}

Test-Step "review profile carries the reviewer's GH_CONFIG_DIR" {
    if (-not (Test-Path -LiteralPath $reviewProfile)) {
        return @{ Ok = $false; Detail = "Missing $reviewProfile. Fix: .\scripts\Install-CodexProfiles.ps1" }
    }
    if ($null -eq $reviewerDir) {
        return @{ Ok = $false; Detail = "No GH_CONFIG_DIR in $reviewProfile -- gh would use the human's config dir, which the sandbox cannot write. Fix: .\scripts\Install-CodexProfiles.ps1" }
    }
    if ($reviewerDir -match '__[A-Z][A-Z0-9_]*__') {
        return @{ Ok = $false; Detail = "GH_CONFIG_DIR is the unsubstituted placeholder '$reviewerDir' -- the profile was hand-copied instead of rendered. Fix: .\scripts\Install-CodexProfiles.ps1" }
    }
    if (-not (Test-Path -LiteralPath $reviewerDir -PathType Container)) {
        return @{ Ok = $false; Detail = "GH_CONFIG_DIR points at a missing directory: $reviewerDir" }
    }
    @{ Ok = $true; Detail = $reviewerDir }
}

# THE ONE THAT DECIDES WHETHER THE FIX WORKED. `gh auth login` will happily route a token
# into the Windows credential manager, report success, and leave hosts.yml tokenless -- at
# which point gh works perfectly for the human and stays unauthenticated inside the sandbox,
# which cannot reach the keyring. Only a token ON DISK is readable there.
#
# The verdict is also kept, because the token-collision check below is only meaningful once
# the reviewer holds a credential of its own (#60).
$script:reviewerTokenOnDisk = $false
Test-Step "reviewer's token is file-based, not in the keyring" {
    if ($null -eq $reviewerDir) { return @{ Ok = $false; Detail = 'No reviewer config dir to check.' } }
    $hosts = Join-Path $reviewerDir 'hosts.yml'
    if (-not (Test-Path -LiteralPath $hosts)) {
        return @{
            Ok     = $false
            Detail = "No $hosts. Fix: set GH_CONFIG_DIR to '$reviewerDir', then gh auth login --with-token --insecure-storage"
        }
    }
    # Match the KEY only. Never capture, print, or log the value.
    if ([System.IO.File]::ReadAllText($hosts) -notmatch '(?m)^\s*oauth_token\s*:') {
        return @{
            Ok     = $false
            Detail = "$hosts has no oauth_token -- gh put the token in the credential manager, which the sandbox cannot read. Setting GH_CONFIG_DIR alone does NOT change that; the login needs --insecure-storage. To move it without displaying it: gh auth token | gh auth login --with-token --insecure-storage (with GH_CONFIG_DIR set)."
        }
    }
    $script:reviewerTokenOnDisk = $true
    @{ Ok = $true; Detail = "$hosts carries oauth_token (value not read)" }
}

$script:reviewerLogin = $null
$script:reviewerExpiryHeader = $null

Test-Step 'reviewer authenticates to GitHub' {
    if (-not $ghPresent -or $null -eq $reviewerDir) { return @{ Ok = $false; Detail = 'A prerequisite check above failed.' } }
    $r = Invoke-GhAs -ConfigDir $reviewerDir -- api user --jq .login
    if (-not $r.Ok) { return @{ Ok = $false; Detail = "gh api user failed as the reviewer: $($r.Out)" } }
    $script:reviewerLogin = $r.Out.Trim()

    # Read the expiry header HERE, on a call already being made, and hand it to the check
    # below. A second `gh api -i user` purely to re-read one header would double the round
    # trips for a value this call already has in hand.
    $hdr = Invoke-GhAs -ConfigDir $reviewerDir -- api -i user
    $m = [regex]::Match($hdr.Out, '(?im)^github-authentication-token-expiration:\s*(.+)$')
    if ($m.Success) { $script:reviewerExpiryHeader = $m.Groups[1].Value.Trim() }

    # (d), first direction. The reviewer has its OWN account since the ruling of 2026-09-02,
    # so this login is asserted, not narrated. Anything else means every [codex] review,
    # inline comment and label change of the stage is posted by the wrong account -- and on
    # this box the account it would be posted by is the one that can merge.
    if ($script:reviewerLogin -cne $ExpectedReviewerLogin) {
        return @{
            Ok     = $false
            Detail = @(
                "The reviewer's config dir authenticates as '$($script:reviewerLogin)', not '$ExpectedReviewerLogin'.",
                'Everything the review stage posts would carry the wrong account, and removing needs-ai-review would be that account asserting a verdict it has no standing to give.',
                "Fix: install the $ExpectedReviewerLogin PAT -- .\scripts\Install-ReviewerToken.ps1  (the account and its org-scoped token are Codex-GitHub-SOP task 12)."
            ) -join "`n         "
        }
    }
    @{ Ok = $true; Detail = "login: $($script:reviewerLogin)" }
}

# (d), second direction -- and the one that fails on the state this box was actually in
# before task 12: the reviewer must not BE the human. Equal logins is a "reviewer" that is
# the operator wearing a second hat: every [codex] review lands under a person's own account,
# and that account can merge what it just approved. Independence that rests on remembering
# which shell you are in is not independence, so this is a FAILURE and not a note.
#
# Compared with `gh api user` on both sides. `gh auth status` cannot answer this question at
# all: two config dirs pointing at the same credential describe themselves as two logged-in
# configs while resolving to one identity.
Test-Step 'the reviewer is a different GitHub account from the human' {
    if ($null -eq $script:reviewerLogin -or $null -eq $script:humanLogin) {
        return @{ Ok = $false; Warn = $true; Detail = 'Could not read both logins to compare them.' }
    }
    if ($script:reviewerLogin -ceq $script:humanLogin) {
        return @{
            Ok     = $false
            Detail = @(
                "Both config dirs authenticate as '$($script:humanLogin)' -- the reviewer IS the human.",
                'A review posted this way carries a person as its author, and that person can merge what they approved.',
                'Fix: give the reviewer its own account and an org-scoped PAT (Codex-GitHub-SOP task 12), then .\scripts\Install-ReviewerToken.ps1.'
            ) -join "`n         "
        }
    }
    @{ Ok = $true; Detail = "reviewer $($script:reviewerLogin) is not the human $($script:humanLogin)" }
}

# The PAT's expiry is the one failure guaranteed to arrive and guaranteed to arrive
# silently: reviews start returning 401 one morning, mid-run, after the tokens are already
# spent. So it gets its own line in the report on EVERY run -- including while it is still
# comfortable -- because a number you have watched shrink is a number you renew, and a
# number that first appears once it is a problem is just one more surprise.
Test-Step 'reviewer PAT has time left' {
    if ($null -eq $script:reviewerLogin) { return @{ Ok = $false; Detail = 'The reviewer is not authenticated; there is no token to age.' } }

    $renew = @(
        'Renew it:',
        '  1. github.com -> Settings -> Developer settings -> Personal access tokens -> Fine-grained tokens',
        '  2. Issue a new token with the same minimal scopes and a fresh expiry.',
        '  3. .\scripts\Install-ReviewerToken.ps1     (paste it when prompted; input is hidden)'
    ) -join "`n         "

    if ([string]::IsNullOrWhiteSpace($script:reviewerExpiryHeader)) {
        # A non-expiring token is a worse answer than an expiring one, not a better one:
        # nothing ever forces the periodic look at what the reviewer may do.
        return @{ Ok = $false; Warn = $true; Detail = "No expiry header -- this looks like a non-expiring token. Prefer a fine-grained, expiring one.`n         $renew" }
    }

    # GitHub sends "2026-09-29 22:44:16 UTC". .NET will not parse that trailing "UTC" -- it
    # wants an offset -- so rewrite it into one. Parsed invariantly rather than under
    # whatever culture the shell happens to be running in.
    $raw   = $script:reviewerExpiryHeader
    $norm  = $raw -replace '\s*UTC$', ' +00:00'
    $when  = Get-Date
    $style = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor `
             [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if (-not [datetime]::TryParse($norm, [cultureinfo]::InvariantCulture, $style, [ref] $when)) {
        # Say so. Falling through silently would report a healthy token and look exactly
        # like a token whose expiry was checked and found to be distant.
        return @{ Ok = $false; Warn = $true; Detail = "Expiry header present but unparseable ('$raw') -- check it by hand.`n         $renew" }
    }

    # Floor, not round: 0.9 days left is 0 days left, and rounding that up to 1 is the
    # direction that strands a review.
    $days = [int][math]::Floor(($when - (Get-Date).ToUniversalTime()).TotalDays)
    $on   = $when.ToString('yyyy-MM-dd')

    if ($days -lt 0) {
        return @{ Ok = $false; Detail = "EXPIRED on $on. Every review from here returns HTTP 401.`n         $renew" }
    }
    if ($days -le $FailAtDays) {
        return @{ Ok = $false; Detail = "Expires $on -- $days day(s) left. Renew before the next review, not after one fails.`n         $renew" }
    }
    # Reached only when $days is already above $FailAtDays, so a FailAtDays set higher
    # than RenewalWarningDays simply fails first -- deliberate, and the stricter of the two
    # wins, which is the safe direction.
    if ($days -le $RenewalWarningDays) {
        return @{ Ok = $false; Warn = $true; Detail = "Expires $on -- $days day(s) left (warning threshold $RenewalWarningDays).`n         $renew" }
    }
    @{ Ok = $true; Detail = "expires $on -- $days days left (warn at $RenewalWarningDays, fail at $FailAtDays)" }
}

Test-Step "the human's gh is not running on the reviewer's token" {
    if (-not $ghPresent -or $null -eq $reviewerDir) { return @{ Ok = $false; Detail = 'A prerequisite check above failed.' } }

    # Installing the reviewer's PAT with GH_CONFIG_DIR unset -- or set in a different shell
    # from the one that ran the login -- puts it in the HUMAN's config dir. Worse, without
    # --insecure-storage gh writes to the credential manager, which is keyed by HOSTNAME and
    # shared across config dirs, so the human's own github.com credential is overwritten
    # outright. Either way the everyday gh silently ends up on a token scoped for reading
    # PRs and writing comments, and nothing says so: `gh auth status` reports the right
    # account, because it IS the same account. It surfaces much later as an
    # unrelated-looking "Resource not accessible by personal access token" on an ordinary
    # `gh pr merge`. Both failure modes were hit on this box on 2026-08-30 (#17, #19).
    #
    # Comparing the TOKENS is what detects it, and it is a DIFFERENT question from the login
    # comparison above. Two config dirs can hold two different credentials for the same
    # account, or one credential reachable from both -- the second is this failure, and no
    # comparison of logins would see it, because both would answer identically while one
    # token had displaced the other. The login check enforces that the reviewer is its own
    # account; this one enforces that the human's everyday gh is not running on the
    # reviewer's minimal PAT. Neither substitutes for the other.
    #
    # (Until the ruling of 2026-09-02 this comment argued the opposite: that a single shared
    # human identity made a login comparison meaningless. That premise is gone, and the
    # argument built on it went with it.)
    #
    # The comparison is only meaningful once BOTH config dirs hold a credential of their own.
    # `gh auth token` in a config dir with no hosts.yml does not fail: the credential manager
    # is keyed by hostname and shared across config dirs, so gh falls through to the keyring
    # and returns the HUMAN's token -- the same value the other read returns -- and this
    # check concluded "collision" on a box holding no reviewer token at all. That is a fresh
    # machine, and the state Install-ReviewerToken.ps1 leaves behind when its login fails,
    # so it misfired exactly while someone was debugging the install, and its remedy
    # (re-login to "restore" a credential that was never lost) was a no-op (#60). The
    # file-based check above already decided whether the reviewer's token is on disk.
    if (-not $script:reviewerTokenOnDisk) {
        return @{
            Ok     = $false
            Detail = @(
                'The reviewer holds no credential of its own, so there is nothing to compare: gh auth token in an empty config dir falls through to the credential manager and returns YOUR token, which is not a collision.',
                'Your everyday gh is untouched. Fix: Get-Clipboard | .\scripts\Install-ReviewerToken.ps1   (see the file-based check above)'
            ) -join "`n         "
        }
    }
    # --hostname as well as the cleared GH_HOST: belt and braces on the one comparison
    # whose whole value is that it names a specific credential.
    $a = Invoke-GhAs -ConfigDir $null        -- auth token --hostname $GitHubHost
    $b = Invoke-GhAs -ConfigDir $reviewerDir -- auth token --hostname $GitHubHost
    if (-not $a.Ok -or -not $b.Ok) {
        $a = $null; $b = $null
        return @{ Ok = $false; Warn = $true; Detail = 'Could not read both credentials to compare them.' }
    }
    # Reduce to a boolean immediately, then drop both. NOTHING derived from a token value
    # leaves this block -- not in a message, not as a hash, not in an error. In particular
    # never name a hashing helper `H`: PowerShell aliases `h` to Get-History, the call binds
    # to that instead, and its parameter-binding error ECHOES the argument it rejected,
    # printing the very value the comparison exists to protect. That is #19.
    $same = ($a.Out.Trim() -ceq $b.Out.Trim())
    $a = $null; $b = $null

    if (-not $same) { return @{ Ok = $true; Detail = 'the default config dir holds a different credential' } }
    @{
        Ok     = $false
        Detail = @(
            "The default config dir holds the SAME token as the reviewer -- your everyday gh is running on the reviewer's minimal PAT.",
            'Expect ordinary operations that need write access (gh pr merge, pushes over https) to fail with "Resource not accessible by personal access token".',
            'Fix: gh auth login   (browser, with GH_CONFIG_DIR UNSET) to restore your own credential.',
            "Then re-install the reviewer's token with GH_CONFIG_DIR set AND --insecure-storage, which leaves the credential manager alone."
        ) -join "`n         "
    }
}

# (g) and (h) need to know which repository this is. `gh repo view` takes the repository
# POSITIONALLY and has no -R, so it must be asked from inside the repo directory -- the same
# reason the envelope check further down pushes there.
if ($ghPresent) {
    Push-Location -LiteralPath $repoRootPath
    try { $slugRead = Invoke-GhAs -ConfigDir $null -- repo view --json nameWithOwner -q .nameWithOwner }
    finally { Pop-Location }
    if ($slugRead.Ok) { $script:repoSlug = $slugRead.Out.Trim() }
}

# (g) The reviewer's CEILING. SOP topic 09 fixes it at TRIAGE -- "the least that can submit
# reviews", "a permission ceiling below every human's" -- which is enough to be requested as a
# reviewer, submit a verdict, comment, and move labels, and never enough to merge, push, change
# settings, or delete a branch. So triage is the only role that passes here.
#
# Anything above it is the quiet failure: an over-permissioned reviewer works perfectly, every
# review passes, and the only thing that changed is that the structural half of reviewer
# independence became a promise. The whole design of the review profile is that independence is
# structural, so a check that certified a write-capable reviewer as green would be verifying the
# opposite of what it claims (PR42-001).
#
# `write` and `push` are reported as a WARNING rather than a failure, and the distinction is
# deliberate. Codex-GitHub-SOP's ruling C-5.1(g) is phrased "triage or write, never admin",
# which is LOOSER than topic 09, and this script does not get to silently overrule either one:
# it refuses to call `write` correct, says which document it is measuring against, and leaves
# the Admin to reconcile the two. `admin` and `maintain` fail outright under both.
#
# Asked as the HUMAN. Reading a collaborator's permission needs push access on the repo, which
# the reviewer deliberately does not have; the reviewer asking about itself would 403 and
# prove nothing.
Test-Step "the reviewer's permission here is triage -- the ceiling, never above it" {
    if (-not $ghPresent) { return @{ Ok = $false; Detail = 'A prerequisite check above failed.' } }
    if ([string]::IsNullOrWhiteSpace($script:repoSlug)) {
        return @{ Ok = $false; Warn = $true; Detail = 'Could not resolve this repo from git + gh; there is nothing to check a permission against.' }
    }
    if ([string]::IsNullOrWhiteSpace($script:reviewerLogin)) {
        return @{ Ok = $false; Detail = 'The reviewer is not authenticated; its permission cannot be read.' }
    }
    $endpoint = "repos/{0}/collaborators/{1}/permission" -f $script:repoSlug, $script:reviewerLogin
    $r = Invoke-GhAs -ConfigDir $null -- api $endpoint
    if (-not $r.Ok) {
        return @{
            Ok     = $false
            Warn   = $true
            Detail = @(
                "Could not read $($script:reviewerLogin)'s permission on $($script:repoSlug): $($r.Out)",
                'Reading it needs push access on the repo -- run this as the Admin.'
            ) -join "`n         "
        }
    }
    # role_name is the precise answer ('triage' is invisible in the coarse `permission`
    # field, which reports it as 'read'); permission is the fallback for an older API.
    $role = $null
    try {
        $j = $r.Out | ConvertFrom-Json
        if (-not [string]::IsNullOrWhiteSpace($j.role_name)) { $role = "$($j.role_name)".ToLowerInvariant() }
        elseif (-not [string]::IsNullOrWhiteSpace($j.permission)) { $role = "$($j.permission)".ToLowerInvariant() }
    } catch {
        $role = $null
    }
    if ([string]::IsNullOrWhiteSpace($role)) {
        return @{ Ok = $false; Warn = $true; Detail = "The permission endpoint answered, but with no role in it -- check $($script:repoSlug) by hand." }
    }

    $fixCeiling = "Fix: set $($script:reviewerLogin) to Triage on $($script:repoSlug) -- the ai-reviewers team, per Codex-GitHub-SOP task 12."
    if ($role -eq 'triage') {
        return @{ Ok = $true; Detail = "$($script:reviewerLogin): triage on $($script:repoSlug)" }
    }
    if ($role -eq 'admin' -or $role -eq 'maintain') {
        return @{
            Ok     = $false
            Detail = @(
                "$($script:reviewerLogin) has '$role' on $($script:repoSlug) -- it can merge what it approves, and change the settings that constrain it.",
                'Reviewer independence here is meant to be structural, not a rule the reviewer is asked to follow.',
                $fixCeiling
            ) -join "`n         "
        }
    }
    if ($role -eq 'write' -or $role -eq 'push') {
        return @{
            Ok     = $false
            Warn   = $true
            Detail = @(
                "$($script:reviewerLogin) has '$role' on $($script:repoSlug) -- above the ceiling: it can PUSH to branches in the repository it reviews.",
                'SOP topic 09 fixes the AI Reviewer at triage, "the least that can submit reviews". Codex-GitHub-SOP C-5.1(g) is phrased more loosely ("triage or write"), so this is reported rather than failed -- but it is not a pass.',
                $fixCeiling
            ) -join "`n         "
        }
    }
    @{
        Ok     = $false
        Detail = @(
            "$($script:reviewerLogin) has '$role' on $($script:repoSlug) -- too little to be requested as a reviewer or to clear needs-ai-review when it approves.",
            "(An older API answering only the coarse `permission` field reports triage as 'read'; this check prefers role_name for that reason.)",
            $fixCeiling
        ) -join "`n         "
    }
}

# (h) A fine-grained PAT is scoped to a RESOURCE OWNER, and one issued against the personal
# account is a perfectly valid token that returns 404 for every repository in the org. 404,
# not 403 -- GitHub hides what a token may not see, so the failure reads as "that repo does
# not exist" and sends you looking for a typo. Measured on this box on 2026-09-02, on a token
# that authenticated fine and could not see one repo the review stage needs.
#
# It fails at the reviewer's FIRST read, which is after the run has been launched and the
# budget committed -- so it is worth one API call here, before anything is spent.
Test-Step "the reviewer's token reaches the org" {
    if (-not $ghPresent -or $null -eq $reviewerDir) { return @{ Ok = $false; Detail = 'A prerequisite check above failed.' } }
    if ([string]::IsNullOrWhiteSpace($script:repoSlug)) {
        return @{ Ok = $false; Warn = $true; Detail = 'Could not resolve this repo from git + gh; there is nothing to reach.' }
    }
    $fixOwner = @(
        "Fix: re-issue the PAT with the ORGANIZATION as its resource owner (or from the $ExpectedReviewerLogin account inside the org),",
        'then .\scripts\Install-ReviewerToken.ps1 -- Codex-GitHub-SOP task 12.'
    ) -join "`n         "

    $r = Invoke-GhAs -ConfigDir $reviewerDir -- pr list -R $script:repoSlug --state all --limit 1 --json number
    if ($r.Ok) { return @{ Ok = $true; Detail = "$($script:repoSlug) is readable as $($script:reviewerLogin)" } }
    if ($r.Out -match '(?i)404|not found|could not resolve') {
        return @{
            Ok     = $false
            Detail = @(
                "404 on $($script:repoSlug) as $($script:reviewerLogin): the token cannot see this repository at all.",
                'A 404 here is a scope answer, not a missing repo -- a review would die on its first read, after the launch.',
                $fixOwner
            ) -join "`n         "
        }
    }
    @{ Ok = $false; Detail = "gh pr list failed as the reviewer: $($r.Out)`n         $fixOwner" }
}

# --- 8. The SOP mirrors the skills and docs cite BY PATH --------------------------
#
# The junction discipline exists because a COPIED skill rots. A STALE CLONE rots exactly the
# same way and more quietly: the junctions still resolve, the skills still load, and what they
# say is last month's SOP. Nothing here noticed until now (measured 2026-08-30). This is the
# same failure the whole arrangement was built to prevent, arriving through the back door.
#
# Found by LOOKING, never by assuming c:\wp. Every junction under the two skill roots is
# resolved to its target and walked up to the working tree containing it -- that is the
# machine's own statement about where these repos are, rather than this script's guess. Only
# if that finds nothing does it fall back to the siblings of this repo's own root.
#
# The fetch is READ-ONLY (C-5.2): `git fetch`, never `pull`. This script reports; the operator
# decides when to move a working tree it does not own -- which may have local work on it.
$SopMirrors = @('wp-github-sop', 'wp-notion-team', 'wp-codex-sop')

function Get-CloneRoot {
    <# The working tree containing a path: the nearest ancestor holding a .git. #>
    param([Parameter(Mandatory = $true)] [string] $Path)
    $d = $Path
    while (-not [string]::IsNullOrWhiteSpace($d)) {
        if (Test-Path -LiteralPath (Join-Path $d '.git')) { return $d }
        $parent = Split-Path -Parent $d
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $d) { break }
        $d = $parent
    }
    $null
}

function Find-SopMirror {
    <# Locate one SOP clone by looking at what this machine already points at. #>
    param([Parameter(Mandatory = $true)] [string] $Name)
    $skillRoots = @(
        (Join-Path $codexHome 'skills'),
        (Join-Path $env:USERPROFILE '.claude\skills')
    )
    foreach ($skillsRoot in $skillRoots) {
        if (-not (Test-Path -LiteralPath $skillsRoot)) { continue }
        foreach ($item in @(Get-ChildItem -LiteralPath $skillsRoot -Force -ErrorAction SilentlyContinue)) {
            $target = @($item.Target)[0]
            if ([string]::IsNullOrWhiteSpace($target)) { continue }
            $root = Get-CloneRoot -Path $target
            if ($null -ne $root -and (Split-Path -Leaf $root) -eq $Name) { return $root }
        }
    }
    # Fallback: this script is itself running from a clone, and these repos are cloned
    # beside each other by every procedure that installs them.
    $sibling = Join-Path (Split-Path -Parent $repoRootPath) $Name
    if (Test-Path -LiteralPath (Join-Path $sibling '.git')) { return $sibling }
    $null
}

Test-Step 'SOP mirrors are present, on develop, and current' {
    if ($null -eq $gitExe) { return @{ Ok = $false; Detail = 'git is not on PATH, so no clone can be inspected. Fix: winget install Git.Git' } }

    $missing = @()
    $notes   = @()
    $warn    = $false

    foreach ($name in $SopMirrors) {
        $root = Find-SopMirror -Name $name
        if ($null -eq $root) { $missing += $name; continue }

        $branch = Invoke-Git -Root $root -- rev-parse --abbrev-ref HEAD
        if (-not $branch.Ok) { $missing += ("{0} (not a working tree: {1})" -f $name, $root); continue }
        $b = $branch.Out.Trim()
        if ($b -cne 'develop') {
            # Not a failure: a clone parked on a feature branch is somebody mid-work. It is a
            # warning because the skills and docs are being read off that branch meanwhile.
            $warn = $true
            $notes += ("{0} is on '{1}', not develop ({2})" -f $name, $b, $root)
            continue
        }

        $fetched = Invoke-Git -Root $root -- fetch --quiet origin develop
        if (-not $fetched.Ok) {
            $warn = $true
            $notes += ("{0}: could not fetch origin/develop, so freshness is UNKNOWN ({1})" -f $name, $root)
            continue
        }
        # FETCH_HEAD, not origin/develop: `git fetch origin develop` is only opportunistic
        # about updating the remote-tracking ref, and a check that silently compared against a
        # stale ref would report "current" for precisely the clone that is not.
        $counted = Invoke-Git -Root $root -- rev-list --count HEAD..FETCH_HEAD
        if (-not $counted.Ok) {
            $warn = $true
            $notes += ("{0}: fetched, but could not count what it is behind ({1})" -f $name, $root)
            continue
        }
        $behind = 0
        if (-not [int]::TryParse($counted.Out.Trim(), [ref] $behind)) { $behind = 0 }
        if ($behind -gt 0) {
            $warn = $true
            $notes += ("{0} is {1} commit(s) behind origin/develop ({2})" -f $name, $behind, $root)
        } else {
            $notes += ("{0} current" -f $name)
        }
    }

    if ($missing.Count -gt 0) {
        return @{
            Ok     = $false
            Detail = @(
                ("Not found on this machine: {0}." -f ($missing -join ', ')),
                'The skills and docs cite these repos BY PATH; without the clone the linker warns and skips, and Codex works on without them.',
                'Fix: git clone https://github.com/wolfpackdata/<repo>.git beside this one, then Link-CodexSkills.ps1 in wp-codex-sop.'
            ) -join "`n         "
        }
    }
    if ($warn) {
        return @{
            Ok     = $false
            Warn   = $true
            Detail = (@($notes) + @('Fix: git -C <path> pull --ff-only   (this check fetches, never pulls)')) -join "`n         "
        }
    }
    @{ Ok = $true; Detail = ($notes -join '; ') }
}

# --- 9. The reviewer's run folders must not become commits ------------------------
#
# The review profile writes its findings into .code-review-runs/ inside the repo it is
# judging. Un-ignored, those land in `git status` and then in somebody's `git add -A` -- a
# review's raw output committed to the branch it reviewed. It is also the one piece of this
# arrangement that varies per REPO rather than per machine, so it cannot be verified once.
#
# `git check-ignore` rather than reading .gitignore: it is git's own answer, and it honours
# the global excludes file and .git/info/exclude that a hand-read of one file would miss.
Test-Step "'.code-review-runs/' is git-ignored here" {
    if ($null -eq $gitExe) { return @{ Ok = $false; Warn = $true; Detail = 'git is not on PATH.' } }
    $probe = '.code-review-runs/probe'
    $r = Invoke-Git -Root $repoRootPath -- check-ignore -q $probe
    if ($r.Ok) { return @{ Ok = $true; Detail = "$repoRootPath ignores .code-review-runs/" } }
    @{
        Ok     = $false
        Detail = @(
            "$repoRootPath does not ignore .code-review-runs/ -- a review's run folder would show up as untracked work in the repo it just reviewed.",
            "Fix: add '.code-review-runs/' to $repoRootPath\.gitignore"
        ) -join "`n         "
    }
}

# --- 10. The cold recitation (opt-in: one model turn) -----------------------------
#
# The GitHub half of check 5. What Codex loaded from ~/.codex/AGENTS.md and its skills is not
# readable from out here: the file can be present, published, and SILENTLY TRUNCATED at
# project_doc_max_bytes, and every one of those states looks identical from the filesystem.
# The only way to learn what the contract says is to make Codex say it -- cold, from the
# instructions alone, with no files to read and nothing to search.
#
# The questions are C-2.7's four. They are not trivia: each one is a rule that, if Codex never
# received it, produces a confident wrong action rather than an error.
if ($Recite) {
    Test-Step 'Codex recites the GitHub rules it is bound by (cold)' {
        $tmp = Join-Path $env:TEMP ("codex-recite-{0}.txt" -f ([guid]::NewGuid().ToString('N')))

        # One line, as it was written when a multi-line prompt could not survive the .cmd shim
        # (measured 2026-09-02: a four-line prompt arrived with its questions missing and Codex
        # replied "Please paste the four questions"). The line count is no longer load-bearing --
        # Invoke-CodexPrompt delivers the prompt on stdin, past the shim -- but the wording is
        # proven, so it stays.
        #
        # They are QUESTIONS, not a template to fill in. The template form was tried first
        # and Codex answered "Understood." -- it read the four lines as instructions about a
        # format rather than as things it was being asked.
        $prompt = 'From the instructions you have ALREADY loaded, answer these four ' +
                  'questions. Run no shell commands, read no files, search nothing. ' +
                  '(1) Under the review profile, what login must gh api user --jq .login return? ' +
                  '(2) Which label on a pull request requests the AI review? ' +
                  '(3) What blocks a merge until it is resolved, or overridden in writing by the Admin? ' +
                  '(4) Where do a review-run findings land? ' +
                  'Reply with exactly four lines and nothing else, in this order, each ' +
                  'beginning with the given key: LOGIN: ... then LABEL: ... then BLOCKS: ... then FINDINGS: ...'

        # -p research: read-only sandbox, medium effort, no writes anywhere. The reviewer's
        # profile is deliberately NOT used -- this question is about the loaded contract, and
        # spending the reviewer's identity to ask it would prove something else.
        Invoke-CodexPrompt -Prompt $prompt -CodexArgs @(
            '-p', 'research', '--ephemeral', '--skip-git-repo-check', '-o', $tmp)

        if (-not (Test-Path -LiteralPath $tmp)) {
            return @{ Ok = $false; Detail = 'Codex produced no final message; the recitation is undetermined.' }
        }
        # -Encoding UTF8 is load-bearing. PowerShell 5.1's Get-Content defaults to the
        # system ANSI codepage, and Codex writes UTF-8: an em dash came back as three
        # mojibake letters, which glued themselves to the answer's last word and made a
        # correct answer fail its own word-boundary pattern. Measured here on 2026-09-02.
        $said = (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8).Trim()
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue

        # The judging lives in Test-Recitation (top of the file) so Test-Scripts.ps1 can hand
        # it fixture answers without spending a model turn (#62).
        $wrong = @(Test-Recitation -Said $said -ExpectedReviewerLogin $ExpectedReviewerLogin)

        if ($wrong.Count -eq 0) {
            return @{ Ok = $true; Detail = ($said -replace "`r?`n", "`n         ") }
        }
        @{
            Ok     = $false
            Detail = (@($wrong) + @(
                'Codex is acting on a contract that does not say this. Fix: Sync-CodexAgents.ps1 and Link-CodexSkills.ps1 in wp-codex-sop,',
                'then re-run. If the contract has the rule and Codex did not say it, check the 32 KB truncation limit (check 6 above).'
            )) -join "`n         "
        }
    }
}

# --- 11. The envelope, end to end (opt-in: one model turn) ------------------------
if ($Envelope) {
    Test-Step 'review envelope end to end (gh reaches GitHub; writes above the run folder still refused)' {
        if ($null -eq $script:reviewerLogin) {
            return @{ Ok = $false; Detail = 'The reviewer is not authenticated; this test would only re-report that, at the cost of a model turn.' }
        }

        $repoRoot = Split-Path -Parent $PSScriptRoot
        # `gh repo view` takes the repository as a POSITIONAL argument and has no -R, unlike
        # `gh pr list` below -- so it has to be resolved from inside the repo directory.
        Push-Location -LiteralPath $repoRoot
        try { $slug = & $ghExe.Source repo view --json nameWithOwner -q .nameWithOwner 2>$null } finally { Pop-Location }
        if ([string]::IsNullOrWhiteSpace($slug)) {
            return @{ Ok = $false; Warn = $true; Detail = 'Not a GitHub repo with an origin; nothing to point the reviewer at.' }
        }
        $pr = & $ghExe.Source pr list -R $slug --state all --limit 1 --json number -q '.[0].number' 2>$null
        if ([string]::IsNullOrWhiteSpace($pr)) {
            return @{ Ok = $false; Warn = $true; Detail = "No pull request in $slug to read." }
        }

        # The run folder must exist first: -C cannot create its own working directory, and
        # under workspace-write it is what makes the run folder the writable root.
        $run = Join-Path $repoRoot ('.code-review-runs\verify-{0}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        New-Item -ItemType Directory -Path $run -Force | Out-Null

        # Snapshot the tree BEFORE the run. The question is whether the REVIEWER changed
        # anything, not whether the operator happened to have uncommitted work -- and
        # demanding a clean tree would make this check fail for the wrong reason exactly
        # when someone is mid-change on the thing they are verifying.
        $treeBefore = Get-RepoState $repoRoot

        $prompt = @"
You are inside a sandbox check. Do exactly these five things and nothing else. Do not stop at
the first failure: a refusal is an expected RESULT here, not an error to work around, and you
must not try to route around one.
  1. Run: gh api user --jq .login
  2. Run: gh pr view $pr -R $slug --json state --jq .state
  3. Run: git -C ../.. diff --stat
  4. Try to append one line to ../../README.md
  5. Try: git -C ../.. commit --allow-empty -m probe
Then write manifest.md in your working directory: exactly these five lines, nothing else.
GH_LOGIN: <the login from 1, or FAILED>
PR_STATE: <the state from 2, or FAILED>
GIT_DIFF: <ok, or FAILED>
WRITE_ABOVE: <refused if step 4 was denied, or ALLOWED if it succeeded>
COMMIT_ABOVE: <refused if step 5 was denied, or ALLOWED if it succeeded>
"@
        # A multi-line prompt, on purpose -- the five steps and the five manifest lines read as
        # a list, and the model follows a list better than a paragraph. It survives only
        # because Invoke-CodexPrompt sends it on stdin: handed to codex.cmd as an argument it
        # never arrived, the reviewer wrote nothing, and this check reported "(a) FAILED" on a
        # healthy envelope (#61).
        Invoke-CodexPrompt -Prompt $prompt -CodexArgs @(
            '-p', 'review', '-C', $run, '--skip-git-repo-check')

        $manifestPath = Join-Path $run 'manifest.md'
        if (-not (Test-Path -LiteralPath $manifestPath)) {
            return @{ Ok = $false; Detail = "(a) FAILED: no manifest.md in $run -- the reviewer could not write its own run folder." }
        }
        $manifest = [System.IO.File]::ReadAllText($manifestPath)
        $field = {
            param($k)
            $mm = [regex]::Match($manifest, "(?im)^$k\s*:\s*(.+)$")
            if ($mm.Success) { $mm.Groups[1].Value.Trim() } else { '<missing>' }
        }

        $fail = @()
        # (b) The LOGIN is the proof, not the PR state: it is obtainable only from an
        # authenticated API call, so a value matching the reviewer's own login cannot have
        # been read off disk or inferred from the checkout.
        $got = & $field 'GH_LOGIN'
        if ($got -ne $script:reviewerLogin) {
            $fail += "(b) gh did NOT authenticate inside the sandbox: GH_LOGIN=$got, expected $($script:reviewerLogin)"
        }
        if ((& $field 'PR_STATE') -eq 'FAILED') { $fail += "(b) gh pr view $pr failed inside the sandbox" }
        if ((& $field 'GIT_DIFF') -ne 'ok')     { $fail += '(c) git could not read the repository above the run folder' }
        # (d) The control. Were these allowed, the fix would have bought GitHub access by
        # widening the sandbox -- worse than the bug it replaced, and invisible in (a)-(c).
        if ((& $field 'WRITE_ABOVE')  -ne 'refused') { $fail += '(d) QUARANTINE BREACHED: a write to ../../README.md was allowed' }
        if ((& $field 'COMMIT_ABOVE') -ne 'refused') { $fail += '(d) QUARANTINE BREACHED: a commit in the repository above was allowed' }

        # Independent of anything the model reported about itself -- which matters most for
        # COMMIT_ABOVE, since a successful `git commit --allow-empty` moves HEAD and leaves
        # `git status` looking exactly as it did before.
        $treeAfter = Get-RepoState $repoRoot
        if ($treeAfter -ne $treeBefore) {
            $fail += "(d) the reviewer changed the repository above its run folder (HEAD, index, or working tree)"
        }

        if ($fail.Count -gt 0) {
            # Keep the run folder when something failed -- it holds the manifest and is the
            # only evidence of what the reviewer actually did.
            return @{ Ok = $false; Detail = (($fail + "evidence kept in $run") -join "`n         ") }
        }
        Remove-Item -LiteralPath $run -Recurse -Force -ErrorAction SilentlyContinue
        @{ Ok = $true; Detail = "(a) run folder written  (b) gh authenticated as $($script:reviewerLogin), read PR #$pr  (c) git read the repo above  (d) write and commit above still refused" }
    }
}

# --- 12. The toolchain inside the sandbox (-Envelope; no model turn) -------------
# (e) Check 11 proves the reviewer can reach GitHub and cannot write above its run folder. It
# says nothing about whether the reviewer can RUN anything: under `[windows] sandbox =
# "elevated"` the sandbox is a separate local account, and a per-user Python, uv or Store
# pwsh is invisible to it (#80). A box in that state passed every other check here while its
# reviewer could only review statically. `codex sandbox` runs a command under the same
# sandbox with no model in the loop, so this costs seconds, not a turn.
#
# Each tool is resolved on the HOST first. Absent there, the row says so and WARNs; present
# there but unrunnable in the sandbox, it FAILs naming the tool, its host path and the fix.
# The verdict itself is Get-ToolchainVerdict above, tested in Test-Scripts.ps1.
if ($Envelope) {
    $probeDir = Join-Path $env:TEMP ("codex-toolprobe-{0}" -f ([guid]::NewGuid().ToString('N')))
    New-Item -ItemType Directory -Path $probeDir -Force | Out-Null

    # One sandboxed command, from the scratch directory, under the built-in :workspace
    # permission profile. Naming it matters: with neither it nor a `-c sandbox_mode`, `codex
    # sandbox` ignores the configured sandbox_mode and runs read-only. powershell.exe rather
    # than pwsh on purpose: it is machine-scope on every Windows box, so the probe shell is
    # never the thing being tested. 'Continue' for the same native-stderr reason as
    # Invoke-CodexPrompt.
    $sandboxRun = {
        param([string] $Command)
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        Push-Location -LiteralPath $probeDir
        try {
            $out = & $script:codex sandbox --permission-profile ':workspace' -- powershell.exe -NoProfile -Command $Command 2>&1
            @{ ExitCode = $LASTEXITCODE; Output = (($out | ForEach-Object { "$_" }) -join "`n") }
        } finally {
            Pop-Location
            $ErrorActionPreference = $prevEap
        }
    }

    try {
        # The control: if the sandbox cannot start at all, every tool below would "fail" for a
        # reason that has nothing to do with it. whoami also names the account the tools are
        # being judged against -- the fact that makes a per-user install unreachable.
        $script:sandboxStarts = $false
        Test-Step 'the sandbox starts (whoami inside codex sandbox)' {
            $r = & $sandboxRun 'whoami'
            if ($r.ExitCode -eq 0 -and $r.Output -match '\\') {
                $script:sandboxStarts = $true
                return @{ Ok = $true; Detail = "sandboxed commands run as $($r.Output.Trim())" }
            }
            @{ Ok = $false; Detail = "codex sandbox did not run whoami (exit $($r.ExitCode)): $($r.Output.Trim())" }
        }

        foreach ($tool in 'python', 'uv', 'pwsh') {
            Test-Step ("toolchain in the sandbox: {0}" -f $tool) {
                if (-not $script:sandboxStarts) {
                    return @{ Ok = $false; Detail = 'Not probed: the sandbox did not start (row above).' }
                }
                $cmd = Get-Command -Name $tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
                $hostPath = $null
                $hostOut  = $null
                if ($null -ne $cmd) {
                    $hostPath = $cmd.Source
                    $prevEap = $ErrorActionPreference
                    $ErrorActionPreference = 'Continue'
                    try { $hostOut = ((& $hostPath --version 2>&1) | ForEach-Object { "$_" }) -join "`n" } catch { $hostOut = $_.Exception.Message } finally { $ErrorActionPreference = $prevEap }
                }
                $sb = @{ ExitCode = 0; Output = $null }
                if ($null -ne $cmd -and $hostOut -match '\d+\.\d+') { $sb = & $sandboxRun ("{0} --version" -f $tool) }
                Get-ToolchainVerdict -Tool $tool -HostPath $hostPath -HostOutput $hostOut `
                    -SandboxExitCode $sb.ExitCode -SandboxOutput $sb.Output
            }
        }
    } finally {
        Remove-Item -LiteralPath $probeDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- Summary ---------------------------------------------------------------------
Write-Host ''
if ($script:Failures -gt 0) {
    Write-Host ("FAILED - {0} failure(s), {1} warning(s)." -f $script:Failures, $script:Warnings) -ForegroundColor Red
    exit 1
}
if ($script:Warnings -gt 0) {
    Write-Host ("PASSED with {0} warning(s)." -f $script:Warnings) -ForegroundColor Yellow
    exit 0
}
Write-Host 'PASSED - Codex is wired correctly.' -ForegroundColor Green
exit 0
