<#
.SYNOPSIS
    Install Codex's role profiles into CODEX_HOME, and validate them.

.DESCRIPTION
    Codex layers `$CODEX_HOME/<name>.config.toml` over the base config when invoked as
    `codex -p <name>`. This repo keeps the canonical profiles under
    codex-baseline/profiles/ and publishes them here.

    Three roles, and the split is about capability, not just cost:

      review    high reasoning effort, QUARANTINED workspace-write sandbox
                Codex's value as a reviewer is that it did not write the code, and the
                sandbox makes that independence structural rather than instructed. The
                mechanism is quarantine, not read-only: a review has to write its run
                folder and reach GitHub, so the profile is workspace-write with
                `approval_policy = "never"` and network access, and the CALL SITE pins
                the working directory to the run folder (`codex exec -p review -C
                "<run folder>"`). The writable root under workspace-write is the working
                directory, so the run folder becomes the reviewer's whole writable world
                and the repository above it stays readable and unwritable -- a write
                there FAILS rather than prompting, which is what makes a stdin-closed
                run safe.

      research  medium effort, READ-ONLY sandbox
                Investigation should not mutate its subject.

      write     medium effort, workspace-write
                The only profile that can change files. Deliberately NOT the default,
                so an absent-minded `codex` invocation cannot edit anything.

    VALIDATION IS THE POINT
        A typo in a profile key is not an error at runtime -- Codex loads the file and
        ignores the field, so `model_reasoning_efort = "high"` leaves you silently on
        medium while you believe you are on high.

        Codex's own `--strict-config` turns that into a hard error, but it is accepted
        ONLY by `codex exec` (not by `mcp list`, `doctor`, or `debug prompt-input`), and
        `-p` is likewise exec-only -- so a real strict check costs one model turn per
        profile. This script therefore does a cheap local check by default (TOML parses,
        every key is one Codex actually recognises, every value is in range) and offers
        -Deep for the authoritative check when you have changed a profile.

.PARAMETER Validate
    Only validate the installed profiles; install nothing.

.PARAMETER GhReviewerDir
    The AI Reviewer's own GH_CONFIG_DIR. Defaults to $CODEX_HOME\gh-reviewer. The `review`
    profile carries the placeholder __GH_REVIEWER_DIR__ and this script substitutes it, because
    TOML has no environment-variable expansion: a literal "~/.codex/gh-reviewer" in the profile
    would name a directory called "~" and Codex would make THAT writable. The directory is
    created if missing so the writable root resolves; the TOKEN is never written by this script.

.PARAMETER Deep
    Validate with Codex itself via `codex exec --strict-config -p <name>`. Authoritative,
    but spends one small model turn per profile. Worth it after editing a profile.

.EXAMPLE
    .\scripts\Install-CodexProfiles.ps1
    mkdir .code-review-runs\v1.1.0-20260830-1030
    codex exec -p review -C .code-review-runs\v1.1.0-20260830-1030 "review PR #12 ..."
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch] $Validate,
    [switch] $Deep,
    [string] $GhReviewerDir
)

# Keys and values this repo's profiles are allowed to use. Deliberately a small
# allowlist rather than Codex's full schema: a profile should be a handful of
# deliberate overrides, and anything outside this set deserves a second look.
#
# The effort list is the set Codex's model cache reports for the current models
# (measured 2026-12-09, client 0.174.0): low, medium, high, xhigh, max, ultra.
# `minimal` no longer exists, and a validator that still accepted it would pass a
# profile Codex quietly runs at some other effort (#105).
$AllowedKeys = @{
    'model'                  = $null   # any string
    'review_model'           = $null   # any string; the model `/review` uses (#105)
    'model_reasoning_effort' = @('low', 'medium', 'high', 'xhigh', 'max', 'ultra')
    'sandbox_mode'           = @('read-only', 'workspace-write', 'danger-full-access')
    # 'untrusted' is unsupported and 'on-failure' deprecated in the config reference (#107).
    'approval_policy'        = @('on-request', 'never')
    'notify'                 = $null   # a TOML array; [] silences the base config's notifier
}

# TOML tables a profile may open, and the keys allowed inside each. Kept separate from
# $AllowedKeys because the table is part of the name: `network_access` is meaningful
# under [sandbox_workspace_write] and meaningless at the top level, and a validator that
# accepted it in both places would wave through exactly the silent no-op this script
# exists to catch.
$AllowedTables = @{
    'sandbox_workspace_write' = @{
        'network_access' = @('true', 'false')
        # Any value: this is a TOML array of paths, not an enum. It gets a stronger,
        # structural check below -- every root it names must actually EXIST, because a
        # writable root pointing at a missing directory is precisely the silent no-op this
        # script exists to catch. Codex neither creates it nor complains about it.
        'writable_roots' = $null
    }
    'shell_environment_policy' = @{
        'inherit' = @('all', 'core', 'none')
    }
    # '*' = any key, but the value is still checked. The keys are variable-name patterns.
    # This replaces the legacy `exclude` / `include_only` arrays (#107).
    'shell_environment_policy.filters' = @{ '*' = @('include', 'exclude') }
    # $null instead of a key hashtable = any key is allowed in this table. Environment
    # variable names are open-ended by nature, so an allowlist here would only ever be a
    # list of whatever happened to be needed the day it was written.
    'shell_environment_policy.set' = $null
    'features' = @{
        'computer_use'         = @('true', 'false')
        'browser_use'          = @('true', 'false')
        'browser_use_external' = @('true', 'false')
        'prefer_mxc'           = @('true', 'false')
    }
    # '<table>.*' = one named entry under that table: [mcp_servers.node_repl],
    # [plugins."computer-use@openai-bundled"]. Only what turning one OFF needs (#86).
    'mcp_servers.*' = @{
        'enabled' = @('true', 'false')
        'command' = $null
    }
    'plugins.*' = @{ 'enabled' = @('true', 'false') }
}

# Settings the config reference marks deprecated, legacy, removed or unsupported, and what
# replaces each. Read 2026-12-30 from
# https://learn.chatgpt.com/docs/config-file/config-reference (and config-advanced, for
# profile / profiles). A profile using one FAILS; the base config only gets a note.
$DeprecatedSettings = @{
    'personality'                                = 'remove it; friendly and pragmatic no longer select a style'
    'profile'                                    = 'remove it; select a profile with -p <name>'
    'disable_paste_burst'                        = 'use tui.disable_paste_burst'
    'experimental_use_unified_exec_tool'         = 'use features.unified_exec'
    'experimental_instructions_file'             = 'use model_instructions_file'
    'agents.max_threads'                         = 'use agents.max_concurrent_threads_per_session'
    'memories.no_memories_if_mcp_or_web_search'  = 'use memories.disable_on_external_context'
    'features.codex_hooks'                       = 'use features.hooks'
    'features.personality'                       = 'remove it; the flag is ignored'
    'features.web_search'                        = 'use the top-level web_search setting'
    'features.web_search_cached'                 = 'use the top-level web_search setting'
    'features.web_search_request'                = 'use the top-level web_search setting'
    'shell_environment_policy.exclude'           = 'use [shell_environment_policy.filters]'
    'shell_environment_policy.include_only'      = 'use [shell_environment_policy.filters]'
}

$ErrorActionPreference = 'Stop'

$codex     = & (Join-Path $PSScriptRoot 'Resolve-CodexCli.ps1') -Quiet
$repoRoot  = Split-Path -Parent $PSScriptRoot
$sourceDir = Join-Path $repoRoot 'codex-baseline\profiles'

$codexHome = $env:CODEX_HOME
if ([string]::IsNullOrWhiteSpace($codexHome)) { $codexHome = Join-Path $env:USERPROFILE '.codex' }

if ([string]::IsNullOrWhiteSpace($GhReviewerDir)) { $GhReviewerDir = Join-Path $codexHome 'gh-reviewer' }

# The profile writes the path inside a TOML *literal* string ('...'), which takes its
# content verbatim -- no backslash escaping, which is what makes a Windows path bearable
# here. The one character a literal string cannot contain is the single quote that ends
# it, so refuse outright rather than emit TOML that parses into something else.
if ($GhReviewerDir.Contains("'")) {
    throw "GhReviewerDir must not contain a single quote (it goes into a TOML literal string): $GhReviewerDir"
}

function Get-RenderedProfile {
    # Profiles are TEMPLATES, not files to copy. TOML has no environment-variable
    # expansion, so the reviewer's config dir cannot be written portably in the source --
    # a literal "~/.codex/gh-reviewer" would make Codex treat a directory named "~" as
    # writable, which is both wrong and silently wrong.
    param([Parameter(Mandatory = $true)] [string] $Path)
    [System.IO.File]::ReadAllText($Path).Replace('__GH_REVIEWER_DIR__', $GhReviewerDir)
}

function Get-DeprecatedConfigSetting {
    # One line per deprecated setting in a config text, or nothing. Pure, like
    # Get-BaseModelPin below, so Test-Scripts.ps1 can feed it fixtures. It names keys and
    # never values: a base config can hold secrets.
    param(
        [AllowEmptyString()] [string] $ConfigText,
        [Parameter(Mandatory = $true)] [hashtable] $Deprecated
    )
    $table = ''
    foreach ($line in ($ConfigText -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -match '^\[+\s*([^\]]+?)\s*\]+\s*(#.*)?$') {
            $table = $Matches[1]
            if ($table -match '^profiles\.') { "[$table]: move it to <name>.config.toml; -p no longer reads it" }
            continue
        }
        if ($t -notmatch '^([A-Za-z0-9_.-]+)\s*=\s*(.*)$') { continue }
        $name  = if ($table -eq '') { $Matches[1] } else { "$table.$($Matches[1])" }
        $value = $Matches[2]
        if ($Deprecated.ContainsKey($name)) { "${name}: $($Deprecated[$name])" }
        if ($name -eq 'approval_policy' -and $value -match '^["''](untrusted|on-failure)["'']') {
            "approval_policy = $($Matches[1]): use on-request or never"
        }
    }
}

function Get-BaseModelPin {
    # The top-level `model` value in a base config.toml, or $null when there is none. Pure:
    # it reads only the text it is given, so Test-Scripts.ps1 can lift it out by AST and
    # hand it fixtures.
    #
    # Only keys BEFORE the first [table] header are top-level in TOML. A `model = ...` under
    # [profiles.x] or [mcp_servers.y] is someone else's setting, not a base pin, and reporting
    # it would send the operator to delete the wrong line.
    param([AllowEmptyString()] [string] $ConfigText)
    if ([string]::IsNullOrEmpty($ConfigText)) { return $null }
    foreach ($line in ($ConfigText -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        if ($t.StartsWith('[')) { return $null }
        if ($t -match '^model\s*=\s*(.+?)\s*(#.*)?$') {
            return $Matches[1].Trim().Trim('"', "'")
        }
    }
    return $null
}

if (-not (Test-Path -LiteralPath $sourceDir)) { throw "No profiles at '$sourceDir'." }

$profiles = Get-ChildItem -LiteralPath $sourceDir -Filter '*.config.toml' -File
if ($profiles.Count -eq 0) { throw "No *.config.toml files in '$sourceDir'." }

# --- Install ---------------------------------------------------------------------
if (-not $Validate) {
    # Create the reviewer's config dir before naming it as a writable root. Codex neither
    # creates a missing writable root nor complains about one -- the profile simply grants
    # one fewer directory than it appears to, and gh fails inside the sandbox for what
    # looks like the original reason. Only the DIRECTORY is created here: the token is
    # installed by hand with `gh auth login --with-token`, and this script never writes,
    # reads, or echoes a credential.
    if (-not (Test-Path -LiteralPath $GhReviewerDir)) {
        if ($PSCmdlet.ShouldProcess($GhReviewerDir, "Create the reviewer's GH_CONFIG_DIR")) {
            New-Item -ItemType Directory -Path $GhReviewerDir -Force | Out-Null
            Write-Host ("[MKDIR] {0}" -f $GhReviewerDir) -ForegroundColor Green
        }
    }

    foreach ($p in $profiles) {
        $target   = Join-Path $codexHome $p.Name
        $rendered = Get-RenderedProfile -Path $p.FullName

        # Compare the RENDERED text against the installed file, not the two files. After
        # substitution the source and the target differ by design, so a file-hash check
        # would reinstall every profile on every run and never report one as current --
        # losing the idempotence this repo's scripts are supposed to have.
        $same = $false
        if (Test-Path -LiteralPath $target) {
            $same = ([System.IO.File]::ReadAllText($target) -ceq $rendered)
        }
        if ($same) {
            Write-Host ("[ OK ] {0} already current" -f $p.Name)
            continue
        }
        if ($PSCmdlet.ShouldProcess($target, 'Install profile')) {
            # UTF8Encoding($false) = no BOM. Set-Content would write the system ANSI
            # codepage and Out-File a BOM; TOML is defined as UTF-8, and a BOM lands in
            # the first key name.
            [System.IO.File]::WriteAllText($target, $rendered, (New-Object System.Text.UTF8Encoding($false)))
            Write-Host ("[WRITE] {0} -> {1}" -f $p.Name, $target) -ForegroundColor Green
        }
    }
}

# --- Base config: recommend, never edit -------------------------------------------
#
# The base config.toml should carry no `model` key, so interactive work follows OpenAI's
# recommended model instead of going stale behind a hand pin (#105). The base config is
# hand-maintained and holds far more than this repo owns -- plugins, MCP servers, trusted
# projects -- so this script NEVER writes it. A pin found there is left exactly as it is
# and the operator is told what to do about it; whether to keep it is their call.
$baseConfig = Join-Path $codexHome 'config.toml'
if (Test-Path -LiteralPath $baseConfig) {
    # Verify-CodexSetup.ps1 reads the [DEPRECATED] marker out of this output.
    foreach ($d in @(Get-DeprecatedConfigSetting -ConfigText ([System.IO.File]::ReadAllText($baseConfig)) -Deprecated $DeprecatedSettings)) {
        Write-Host ("[DEPRECATED] {0} (left unchanged): {1}" -f $baseConfig, $d) -ForegroundColor Yellow
    }
    $basePin = Get-BaseModelPin -ConfigText ([System.IO.File]::ReadAllText($baseConfig))
    if ($null -ne $basePin) {
        Write-Host ''
        Write-Host ("[NOTE] {0} pins model = ""{1}"" (left unchanged)." -f $baseConfig, $basePin) -ForegroundColor Yellow
        Write-Host '       Recommendation: remove that top-level `model` line so interactive work' -ForegroundColor DarkGray
        Write-Host '       follows OpenAI''s recommended model and cannot go stale. The review profile' -ForegroundColor DarkGray
        Write-Host '       keeps its own pin, which is the only one a review needs.' -ForegroundColor DarkGray
    }
}

# --- Validate --------------------------------------------------------------------
Write-Host ''
if ($Deep) {
    Write-Host 'Validating with Codex (--strict-config, one model turn per profile)...'
} else {
    Write-Host 'Validating profiles locally (use -Deep for Codex''s own strict check)...'
}

# Does the resolved `codex` command actually REPORT failure? -Deep's whole verdict is
# $LASTEXITCODE, so a command that cannot fail makes every [ OK ] below meaningless.
#
# That is not hypothetical. The generated Windows shim used to end with `exit /b
# %ERRORLEVEL%` inside a parenthesised block, which cmd.exe expands at PARSE time -- before
# the child runs -- so the shim returned 0 no matter what Codex said, and -Deep certified
# profiles Codex had rejected out loud (PR #56, finding PR56-002). Install-CodexShims.ps1 no
# longer writes that, but fixing the generator does not repair a shim already sitting on a
# box, and Resolve-CodexCli.ps1's standalone CLI is itself a .cmd (npm's codex.cmd). So -Deep
# proves the channel before trusting it.
#
# The probe is an unknown option: Codex rejects it during argument parsing, with no model
# turn, no network and no config read. A zero here means the exit code is not reaching us.
$exitCodeChannelBroken = $false
if ($Deep) {
    $probeErr = Join-Path $env:TEMP ("codex-exit-probe-" + [guid]::NewGuid().ToString('N') + '.txt')
    try {
        # 'Continue' for the length of the native call: under 'Stop', a native command's
        # stderr becomes a terminating ErrorRecord and this guard would die instead of
        # reporting (the #28 / #38 defect, in the shape it takes here).
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & $codex --wp-exit-code-probe-not-a-real-option 2> $probeErr | Out-Null
        $probeCode = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
    } catch {
        $probeCode = -1
    } finally {
        Remove-Item -LiteralPath $probeErr -Force -ErrorAction SilentlyContinue
    }
    if ($probeCode -eq 0) {
        $exitCodeChannelBroken = $true
        Write-Host ''
        Write-Host '  [FAIL] the resolved codex command does not propagate exit codes.' -ForegroundColor Red
        Write-Host ("         resolved: {0}" -f $codex) -ForegroundColor DarkGray
        Write-Host '         It returned 0 for an option it must reject, so -Deep cannot tell a' -ForegroundColor DarkGray
        Write-Host '         profile Codex accepted from one it refused. This is the stale-shim' -ForegroundColor DarkGray
        Write-Host '         defect (PR #56 / PR56-002): re-run scripts\Install-CodexShims.ps1 to' -ForegroundColor DarkGray
        Write-Host '         rewrite codex.cmd, open a new terminal, and validate again.' -ForegroundColor DarkGray
        Write-Host '         No profile is reported valid while this holds.' -ForegroundColor DarkGray
    }
}

$bad = 0
foreach ($p in $profiles) {
    $name   = $p.Name -replace '\.config\.toml$', ''
    $target = Join-Path $codexHome $p.Name

    if (-not (Test-Path -LiteralPath $target)) {
        Write-Host ("  [FAIL] {0}: not installed" -f $name) -ForegroundColor Red
        $bad++
        continue
    }

    $installed = [System.IO.File]::ReadAllText($target)

    $problems = @()
    $settings = @()
    $table    = ''      # '' = top level, i.e. before any [table] header
    $rules    = $AllowedKeys
    foreach ($d in @(Get-DeprecatedConfigSetting -ConfigText $installed -Deprecated $DeprecatedSettings)) {
        $problems += "deprecated setting $d"
    }

    foreach ($line in (Get-Content -LiteralPath $target)) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }

        # A [table] header switches the namespace that every following key is validated
        # in, until the next header or end of file -- which is how TOML scopes keys.
        if ($trimmed -match '^\[((?:[A-Za-z0-9_.-]|"[^"]+")+)\]$') {
            $table = $Matches[1]
            # A named entry ([plugins."x@y"]) is checked against its '<table>.*' rule.
            $ruleName = $table -replace '^(mcp_servers|plugins)\.(?:"[^"]+"|[A-Za-z0-9_-]+)$', '$1.*'
            $known    = $AllowedTables.ContainsKey($ruleName)
            $rules    = if ($known) { $AllowedTables[$ruleName] } else { $null }
            if (-not $known) { $problems += "unknown table '[$table]'" }
            # Without a transport the entry only loads where the base config happens to
            # supply one; anywhere else Codex refuses the whole profile.
            if ($ruleName -eq 'mcp_servers.*' -and $installed -notmatch ('(?m)^\[' + [regex]::Escape($table) + '\][^\[]*^command\s*=')) {
                $problems += "[$table] has no 'command'; Codex rejects it as 'invalid transport' when the base config does not define that server"
            }
            continue
        }

        if ($trimmed -notmatch '^\s*([A-Za-z0-9_.]+|"[^"]+")\s*=\s*(.+?)\s*$') {
            $problems += "unparsable line: $trimmed"
            continue
        }
        $key   = $Matches[1]
        $val   = $Matches[2].Trim('"', "'")
        $label = if ($table -eq '') { $key } else { "$table.$key" }
        $settings += "$label=$val"

        # $null = any key: either [shell_environment_policy.set], whose keys are environment
        # variable names, or an unknown table, which is already reported -- don't bury that
        # under one further complaint per key it contains.
        if ($null -eq $rules) { continue }

        $ruleKey = if ($rules.ContainsKey($key)) { $key } else { '*' }
        if (-not $rules.ContainsKey($ruleKey)) {
            $problems += "unknown key '$label'"
            continue
        }
        $allowedValues = $rules[$ruleKey]
        if ($null -ne $allowedValues -and $allowedValues -notcontains $val) {
            $problems += "'$label' = '$val' is not one of: $($allowedValues -join ', ')"
        }
    }

    # Two checks the line-by-line loop structurally cannot make, both guarding the same
    # failure: a path that is syntactically perfect and does not exist.
    #
    # An unsubstituted placeholder means the installed profile points Codex at a directory
    # literally named __GH_REVIEWER_DIR__ and sets GH_CONFIG_DIR to it. Codex reports
    # nothing, gh writes nowhere, and the symptom is indistinguishable from the bug this
    # whole mechanism exists to fix.
    $ph = [regex]::Match($installed, '__[A-Z][A-Z0-9_]*__')
    if ($ph.Success) {
        $problems += "unsubstituted placeholder '$($ph.Value)' -- reinstall (this file was hand-copied, not rendered)"
    }

    # Same failure, arrived at differently: a writable root that names a missing directory
    # is silently no writable root at all.
    foreach ($m in [regex]::Matches($installed, '(?m)^\s*writable_roots\s*=\s*\[([^\]]*)\]')) {
        foreach ($rootRaw in ($m.Groups[1].Value -split ',')) {
            $root = $rootRaw.Trim().Trim('"', "'")
            if ($root -eq '') { continue }
            if (-not (Test-Path -LiteralPath $root -PathType Container)) {
                $problems += "writable_roots names a directory that does not exist: $root"
            }
        }
    }

    if ($Deep -and $exitCodeChannelBroken) {
        # Refuse rather than run it: a check whose only signal is an exit code the caller
        # has just been shown it cannot read reports success on every input, which is worse
        # than not running at all.
        $problems += "not verified: the resolved codex command does not propagate exit codes (see above)"
    } elseif ($Deep -and $problems.Count -eq 0) {
        # Only `codex exec` accepts both -p and --strict-config, and it needs a model
        # turn. Empty stdin is piped so exec does not block waiting for EOF.
        '' | & $codex exec -p $name --strict-config --ephemeral --skip-git-repo-check `
                 'Reply with exactly: OK' | Out-Null
        if ($LASTEXITCODE -ne 0) {
            $problems += "rejected by codex --strict-config"
        }
    }

    if ($problems.Count -eq 0) {
        Write-Host ("  [ OK ] {0}  ({1})" -f $name, ($settings -join '; ')) -ForegroundColor Green
    } else {
        Write-Host ("  [FAIL] {0}" -f $name) -ForegroundColor Red
        foreach ($x in $problems) { Write-Host ("         {0}" -f $x) -ForegroundColor DarkGray }
        $bad++
    }
}

Write-Host ''
if ($bad -gt 0) {
    Write-Host ("{0} profile(s) invalid." -f $bad) -ForegroundColor Red
    exit 1
}
if ($exitCodeChannelBroken) {
    # Unreachable while the check above adds a problem per profile, and kept anyway: this is
    # the line that guarantees a broken exit-code channel can never leave THIS script
    # reporting success, whatever a later edit does to the per-profile branch.
    Write-Host 'Profiles not verified: the resolved codex command does not propagate exit codes.' -ForegroundColor Red
    exit 1
}
Write-Host 'All profiles valid.' -ForegroundColor Green
Write-Host ''
Write-Host '  codex exec -p review -C "$RUN" "review PR #N ..."     (high effort; writes only $RUN)'
Write-Host '  codex -p research  "compare X and Y"                  (read-only)'
Write-Host '  codex -p write     "draft the README"                 (workspace-write)'
Write-Host ''
Write-Host '  review runs from a run folder you create first -- that folder is its only'
Write-Host '  writable location; the repo above it is readable and unwritable.'
