<#
.SYNOPSIS
    Install the AI Reviewer's GitHub token into its own config directory, correctly, and
    prove it landed where a sandboxed process can read it.

.DESCRIPTION
    Installing this token by hand has three ways to go wrong, and all three produce something
    that LOOKS like success. This script exists so the right thing is the only thing you can
    do. See docs/07-reviewer-github-access.md; the failures, all observed on 2026-08-30:

    1. `gh auth login --with-token` DECIDES ITS STORAGE INDEPENDENTLY OF GH_CONFIG_DIR.
       Without --insecure-storage it writes to the Windows credential manager, reports a
       successful login, and shows the right account in `gh auth status` -- while hosts.yml
       stays tokenless and the reviewer remains unauthenticated inside the sandbox, which
       cannot reach the keyring. This script always passes the flag, and then CHECKS the
       file rather than trusting the exit code.

    2. GH'S CREDENTIAL MANAGER IS KEYED BY HOSTNAME, NOT BY CONFIG DIR. There is one
       github.com entry per machine, shared by every config directory -- so a flagless
       install does not merely fail to write hosts.yml, it OVERWRITES THE HUMAN'S OWN
       credential with the reviewer's minimal PAT. Nothing announces it; `gh auth status`
       reports the right account because it is the same account, and it surfaces days later
       as "Resource not accessible by personal access token" on an ordinary `gh pr merge`.
       This script captures the human's credential before the install and verifies it is
       byte-identical afterwards.

    3. GH_CONFIG_DIR SET IN A DIFFERENT SHELL IS NOT SET HERE. An environment variable
       belongs to one window; the token then installs into the human's config dir with a
       flag that made it look deliberate. This script sets it in-process, so there is no
       window to get wrong.

    THE TOKEN IS NEVER A PARAMETER. A PAT passed as an argument lands in shell history, in
    `ps` output, and in any transcript of the session. It arrives on stdin or out of the
    existing gh config, is held only as long as the login call needs it, and is never
    printed, hashed, logged, or interpolated into a message -- including error messages,
    which is how one was leaked (#19).

.PARAMETER FromDefaultConfig
    Migrate the token already in the human's default gh config into the reviewer's directory,
    without displaying it. Use when a login went to the wrong place. This does NOT remove it
    from the default config: run `gh auth login` yourself afterwards to put your own
    credential back, which is the only way to recover it.

.PARAMETER GhReviewerDir
    Override the reviewer's config directory. Defaults to the GH_CONFIG_DIR already published
    in the installed `review` profile, so this script and Codex cannot disagree about where
    the token belongs.

.PARAMETER Hostname
    GitHub host. Defaults to github.com. Passed explicitly to every gh call, because an
    unqualified gh command silently follows ambient GH_HOST instead.

.EXAMPLE
    # Paste a fresh PAT (input is hidden):
    .\scripts\Install-ReviewerToken.ps1

.EXAMPLE
    # A login went to the wrong config dir; move it across:
    .\scripts\Install-ReviewerToken.ps1 -FromDefaultConfig
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    # ACCEPTS A TOKEN ON THE PIPELINE. This parameter exists to make piping SAFE, and its
    # absence was a credential leak: with no pipeline-bound parameter, PowerShell rejects
    # the piped object with InputObjectNotBound, whose CategoryInfo line contains THE FULL
    # PIPED VALUE. So `gh auth token | .\scripts\Install-ReviewerToken.ps1` printed the PAT
    # -- the same failure class as #19, inside the script written to prevent it (PR21-001).
    # Measured with sentinels: the value appears even when it comes from a command rather
    # than a literal, so it is not merely the source line being echoed.
    #
    # DontShow keeps it out of completion and help so it does not read like something to
    # type. Never pass it by name on a command line: a token in an argument lands in shell
    # history and in `ps` output, which is the whole reason this script takes stdin.
    [Parameter(ValueFromPipeline = $true, DontShow = $true)]
    [string] $PipedToken,

    [switch] $FromDefaultConfig,
    [string] $GhReviewerDir,
    [string] $Hostname = 'github.com'
)

$ErrorActionPreference = 'Stop'

# Resolve external commands to their EXECUTABLE PATH once, and invoke through that path.
#
# PowerShell resolves aliases and functions BEFORE applications, so `& gh` runs whatever a
# profile happens to have defined by that name -- and `Get-Command -CommandType Application`
# confirming gh.exe exists does not change which one `& git` picks. This is the same
# precedence rule as the `H` / Get-History collision these scripts exist to guard against,
# turned on the guard itself (PR #21 finding PR21-005): a profile function named `gh` that
# prints `scripts/` made a script gate check nothing and pass.
# Here the stakes are higher than a skipped check: a `gh` that is not gh RECEIVES THE
# TOKEN on stdin, and could report whatever it liked about where the token landed.
$ghExe = (Get-Command -Name 'gh' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
if ($null -eq $ghExe) {
    throw 'gh is not on PATH. Fix: winget install GitHub.cli'
}

# --- Where the token belongs ------------------------------------------------------
# Read it out of the INSTALLED profile, not from a constant here. That file is what Codex
# actually loads at review time; a path recomputed independently would agree with itself
# while disagreeing with the reviewer.
$codexHome = $env:CODEX_HOME
if ([string]::IsNullOrWhiteSpace($codexHome)) { $codexHome = Join-Path $env:USERPROFILE '.codex' }

if ([string]::IsNullOrWhiteSpace($GhReviewerDir)) {
    $profilePath = Join-Path $codexHome 'review.config.toml'
    if (-not (Test-Path -LiteralPath $profilePath)) {
        throw "No $profilePath. Run .\scripts\Install-CodexProfiles.ps1 first -- it publishes the directory this token goes into."
    }
    $m = [regex]::Match(
        [System.IO.File]::ReadAllText($profilePath),
        "(?m)^\s*GH_CONFIG_DIR\s*=\s*['""]([^'""]+)['""]")
    if (-not $m.Success) {
        throw "$profilePath sets no GH_CONFIG_DIR. Run .\scripts\Install-CodexProfiles.ps1."
    }
    $GhReviewerDir = $m.Groups[1].Value
}
if ($GhReviewerDir -match '__[A-Z][A-Z0-9_]*__') {
    throw "The review profile's GH_CONFIG_DIR is the unsubstituted placeholder '$GhReviewerDir' -- it was hand-copied instead of rendered. Fix: .\scripts\Install-CodexProfiles.ps1"
}

$hostsFile = Join-Path $GhReviewerDir 'hosts.yml'

Write-Host ''
Write-Host 'Install the AI Reviewer''s GitHub token' -ForegroundColor Cyan
Write-Host '======================================'
Write-Host ("  config dir : {0}" -f $GhReviewerDir)
Write-Host ("  host       : {0}" -f $Hostname)

function Invoke-GhScoped {
    <#
        Run gh with an explicit config dir and with every ambient variable that could
        redirect it removed.

        GH_TOKEN / GITHUB_TOKEN outrank the config directory entirely, and GH_HOST changes
        which host an unqualified command acts on -- so leaving either in place would let
        this script read or verify a credential other than the one it is installing, and
        report success about the wrong thing.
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
        # That is not a corner case here. The first thing this script does (line 173 below)
        # is `gh auth token` against the human's default config, and on the fresh machine
        # docs/07's install procedure is written for, gh holds no token there and says so on
        # stderr. The script therefore threw before reaching any of its own logic, and the
        # actionable "-FromDefaultConfig: sign in there first" message could never print
        # (#28). Same trap and same guard as the login call below and Verify-CodexSetup.ps1;
        # it belongs HERE, at the helper every call goes through, not only at one call site.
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

# --- Trap 2, before: what does the human's config dir hold right now? --------------
# Captured so the install can be PROVEN not to have disturbed it. Held as a value, never
# shown; only the equality result is ever reported.
$humanBefore = (Invoke-GhScoped -ConfigDir $null -- auth token --hostname $Hostname)
$humanTokenBefore = if ($humanBefore.Ok) { $humanBefore.Out.Trim() } else { $null }
$humanBefore = $null

# --- Decide before asking ---------------------------------------------------------
# The gate comes BEFORE the token is requested, deliberately. Prompting for a PAT and then
# announcing that nothing will be done with it teaches people to paste credentials into
# commands that do not need them.
if (-not $PSCmdlet.ShouldProcess($hostsFile, "Install the reviewer's token")) {
    Write-Host ''
    Write-Host 'WhatIf: nothing written, and no token requested.' -ForegroundColor Yellow
    return
}

if (-not (Test-Path -LiteralPath $GhReviewerDir)) {
    New-Item -ItemType Directory -Path $GhReviewerDir -Force | Out-Null
    Write-Host ("  [MKDIR] {0}" -f $GhReviewerDir) -ForegroundColor Green
}

# --- Obtain the token -------------------------------------------------------------
$token = $null
if ($FromDefaultConfig) {
    if ($null -eq $humanTokenBefore) {
        throw "No token in the default gh config to migrate. Sign in there first, or run without -FromDefaultConfig and paste one."
    }
    Write-Host '  source     : the default gh config (migrating, never displayed)'
    $token = $humanTokenBefore
} elseif (-not [string]::IsNullOrWhiteSpace($PipedToken)) {
    # Bound from the PowerShell pipeline. There is no `process` block, so for a multi-object
    # pipeline this holds the last one -- fine for a token, which is one line.
    Write-Host '  source     : pipeline'
    $token = $PipedToken.Trim()
} elseif ([Console]::IsInputRedirected) {
    # Redirected stdin, e.g. `powershell -File ... < token.txt`. Distinct from the pipeline
    # case above: that path never reaches Console.In.
    Write-Host '  source     : stdin'
    $token = ([Console]::In.ReadToEnd()).Trim()
} else {
    Write-Host '  source     : prompt (input hidden)'
    # Read-Host -AsSecureString so the PAT is not echoed to the terminal and does not reach
    # the console buffer or a screen recording.
    $secure = Read-Host -Prompt '  Paste the reviewer PAT' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try   { $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

if ([string]::IsNullOrWhiteSpace($token)) { throw 'No token supplied.' }

# --- Install ----------------------------------------------------------------------
# --insecure-storage is MANDATORY and deliberate, not a shortcut: it is what puts the token
# in a FILE the sandbox can read, and what keeps this install away from the shared keyring
# entry that trap 2 destroys. A token in the credential manager is unreachable from inside
# the review sandbox, which is the entire problem this directory exists to solve.
# gh reads --with-token from STDIN, so this cannot go through Invoke-GhScoped -- the token
# has to be piped into the process directly. The same environment scrubbing is repeated
# inline instead, for the same reasons.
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
    $env:GH_CONFIG_DIR = $GhReviewerDir
    # $ErrorActionPreference is dropped to Continue for the duration: redirecting a NATIVE
    # command's stderr under 'Stop' in PowerShell 5.1 wraps each line in an ErrorRecord and
    # turns ordinary gh progress output into a terminating error.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $token | & $ghExe.Source auth login --hostname $Hostname --with-token --insecure-storage 2>&1 | Out-Null
        $loginExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
} finally {
    foreach ($n in @($saved.Keys)) {
        if ($null -eq $saved[$n]) { Remove-Item -LiteralPath "Env:\$n" -ErrorAction SilentlyContinue }
        else { Set-Item -LiteralPath "Env:\$n" -Value $saved[$n] }
    }
    # Drop the plaintext as soon as gh has it. It still existed in this process's memory for
    # the duration; that is unavoidable, and is why it is never also written to a log.
    $token = $null
    [GC]::Collect()
}

Write-Host ''
Write-Host 'Verifying (the exit code is not the evidence)...' -ForegroundColor Cyan

$problems = @()

if ($loginExit -ne 0) { $problems += "gh auth login exited $loginExit" }

# --- Trap 1: did the token actually reach the FILE? --------------------------------
# The decisive check. gh reports success either way; only the file distinguishes a token
# the sandbox can read from one it cannot. Match the KEY -- never capture the value.
if (-not (Test-Path -LiteralPath $hostsFile)) {
    $problems += "no $hostsFile was written"
} elseif ([System.IO.File]::ReadAllText($hostsFile) -notmatch '(?m)^\s*oauth_token\s*:') {
    $problems += "$hostsFile has no oauth_token -- gh routed the token to the credential manager despite --insecure-storage, and the sandbox cannot read it"
} else {
    Write-Host ("  [ OK ] token is in the file, not the keyring  ({0})" -f $hostsFile) -ForegroundColor Green
}

# --- Does it actually work? -------------------------------------------------------
$who = Invoke-GhScoped -ConfigDir $GhReviewerDir -- api user --jq .login
if (-not $who.Ok) {
    $problems += "the installed token does not authenticate: $($who.Out)"
} else {
    Write-Host ("  [ OK ] authenticates as '{0}'" -f $who.Out.Trim()) -ForegroundColor Green
}

# --- Trap 2: is the human's credential exactly as it was? -------------------------
$humanAfter = (Invoke-GhScoped -ConfigDir $null -- auth token --hostname $Hostname)
$humanTokenAfter = if ($humanAfter.Ok) { $humanAfter.Out.Trim() } else { $null }
$humanAfter = $null

# Only the comparison result escapes this block -- no value, no hash, no error text
# carrying either token. (A helper here must never be named `H`: PowerShell aliases `h` to
# Get-History, whose parameter-binding error ECHOES the argument it rejected. That is #19.)
# Distinguish "observed identical" from "observed nothing, twice". Both reads returning
# $null compares equal, which would report the human's credential as untouched on the
# strength of never having seen it -- a reassuring message derived from an absence
# (PR21-002). The distinction matters most when gh is failing transiently, which is exactly
# when a false all-clear is most costly.
$humanObserved  = ($null -ne $humanTokenBefore) -or ($null -ne $humanTokenAfter)
$humanUnchanged = ($humanTokenBefore -ceq $humanTokenAfter)
$humanEqualsReviewer = $false
if ($null -ne $humanTokenAfter) {
    $rev = Invoke-GhScoped -ConfigDir $GhReviewerDir -- auth token --hostname $Hostname
    if ($rev.Ok) { $humanEqualsReviewer = ($humanTokenAfter -ceq $rev.Out.Trim()) }
    $rev = $null
}
$humanTokenBefore = $null
$humanTokenAfter  = $null
[GC]::Collect()

if (-not $humanUnchanged) {
    $problems += "YOUR OWN github.com credential changed during this install. gh's credential manager is keyed by hostname, so a keyring write from any config dir overwrites it. Recover with: gh auth login   (browser, GH_CONFIG_DIR unset)"
} elseif (-not $humanObserved) {
    # Not a failure: a machine with no default login has no credential to protect. But it
    # is not the proof the OK line claims, so it does not get that line.
    Write-Host '  [WARN] no default gh credential seen before or after -- nothing to compare,' -ForegroundColor Yellow
    Write-Host '         so this run did NOT prove your own credential survived. If you expected' -ForegroundColor Yellow
    Write-Host '         to be logged in there, check: gh auth status' -ForegroundColor Yellow
} else {
    Write-Host '  [ OK ] your own credential is untouched' -ForegroundColor Green
}

if ($humanEqualsReviewer -and -not $FromDefaultConfig) {
    $problems += "your default gh config now holds the SAME token as the reviewer -- everyday commands needing write access will fail. Recover with: gh auth login   (browser, GH_CONFIG_DIR unset)"
} elseif ($humanEqualsReviewer) {
    Write-Host '  [WARN] your default config still holds this same token (expected after -FromDefaultConfig).' -ForegroundColor Yellow
    Write-Host '         Run: gh auth login   (browser, GH_CONFIG_DIR unset) to restore your own credential.' -ForegroundColor Yellow
}

Write-Host ''
if ($problems.Count -gt 0) {
    foreach ($p in $problems) { Write-Host ("  [FAIL] {0}" -f $p) -ForegroundColor Red }
    Write-Host ''
    Write-Host 'The reviewer is NOT ready.' -ForegroundColor Red
    exit 1
}

Write-Host 'Reviewer token installed.' -ForegroundColor Green
Write-Host ''
Write-Host '  .\scripts\Verify-CodexSetup.ps1 -Envelope    # prove the whole envelope end to end'
Write-Host ''
