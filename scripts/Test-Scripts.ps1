<#
.SYNOPSIS
    Parse-check every PowerShell script in this repo, and reject function names that collide
    with a built-in alias or cmdlet.

.DESCRIPTION
    This exists because of a real defect. `Install-CodexMcp.ps1` shipped with a stray
    double-quote that made the file unparsable:

        Write-Host "[safe] Revoked ... 'mcp add'.""

    PowerShell reports that as "The string is missing the terminator" plus three cascading
    "Missing closing '}'" errors pointing at lines that are perfectly fine -- so the real
    cause is the LAST place you look. The script had been dry-run with -WhatIf before that
    edit, and never re-run afterwards, so nothing caught it.

    A parse check is the cheapest possible gate: it needs no Codex, no network and no model
    turn, and would have caught this the moment the edit was made. Run it before every
    commit that touches a .ps1. (The name check below spawns one child PowerShell to
    enumerate built-ins, so the whole run is a second or two rather than sub-second.)

    None of the repo's scripts is executed: they are parsed, never run. The one thing this
    script runs is its own third check below -- one deliberately-failing call per guarded
    helper, inside an empty temporary directory: `gh auth token` against a RESERVED sentinel
    hostname (RFC 2606 `.invalid`, which cannot resolve), and `git rev-parse` against a
    branch name that does not exist. Neither needs a network, and neither reads or writes a
    credential; a row whose executable is not installed is skipped. So this is still safe to
    run anywhere.

    THE SECOND CHECK: FUNCTION NAMES THAT ARE ALREADY SOMETHING ELSE
        PowerShell resolves aliases BEFORE functions. So a function named `H` is never
        called at all -- `h` is a built-in alias for Get-History, and the call binds there
        instead. The script does not fail; it silently runs a different command.

        This is not hypothetical, and it is not cosmetic. On 2026-08-30 a helper named `H`,
        written to compare two tokens WITHOUT displaying them, bound to Get-History --
        which rejected the argument and ECHOED ITS VALUE in the parameter-binding error,
        leaking a live PAT (#19). A one-character name defeated the whole point of the
        function, and the failure mode was the exact opposite of the intent.

        A parse check cannot see this: the file is perfectly valid PowerShell. So every
        function definition is checked against the aliases and cmdlets that already exist
        in a clean session.

    THE THIRD CHECK: THE NATIVE-STDERR GUARDS, PROVED BY NEGATIVE TESTS
        In PowerShell 5.1, redirecting a NATIVE command's stderr (`& gh ... 2>&1`) under
        $ErrorActionPreference = 'Stop' wraps each stderr line in an ErrorRecord, so a gh
        that merely printed a message becomes a TERMINATING error. Every helper in this
        repo that returns @{ Ok = $false } on gh failure therefore needs the preference
        dropped to 'Continue' around the call -- without it, the failure branch it exists
        to provide is unreachable and the script dies instead.

        `Install-ReviewerToken.ps1`'s `Invoke-GhScoped` shipped without that guard and died
        on its very first statement on any machine where the human's gh was not signed in,
        which is the machine the install procedure is written for (#28).
        `Verify-CodexSetup.ps1`'s `Invoke-GhAs` was the same defect in the other file: its
        credential comparison is written to WARN "Could not read both credentials to
        compare them." when either read fails, and on that same machine the read threw
        instead, so the check reported a hard FAIL carrying gh's raw text for a state that
        is not a failure (#38).

        So this check is a LIST, one row per helper of that shape, not a single test: #28
        fixed one file and said so, and #38 was found only because someone went looking
        afterwards. A guard removed from ANY listed helper now fails the lint, and a new
        helper of the same shape earns a row -- which is how `Invoke-Git` arrived with #41.
        The row carries the EXECUTABLE and the provoking CALL as well as the name, because
        git has to be provoked differently from gh, and a list that could only provoke gh
        would have gone on passing while covering one helper less than it claimed.

        A parse check cannot see this either, and neither can a passing run: a run where gh
        succeeds never writes to stderr and never touches the guard. So each guard is
        proved the only way it can be -- NEGATIVELY. The helper is lifted verbatim out of
        the shipped file (AST, not dot-sourcing, which would run the installer), redefined
        in a child -NoProfile session under 'Stop', and handed a gh call that is CERTAIN to
        write to stderr. It must RETURN Ok = $false with output. If it throws, the guard is
        gone.

        Nothing derived from a credential leaves the child: the probe reports a one-word
        verdict, never the helper's output. On the sentinel host that output holds no
        credential anyway -- which is why a sentinel host is what it is handed.

.PARAMETER IncludeSop
    Also check c:\wp\wp-codex-sop\scripts.

.PARAMETER SkipNameCheck
    Skip the function-name collision check. For the rare deliberate shadow -- say so in a
    comment where you do it.

.EXAMPLE
    .\scripts\Test-Scripts.ps1
    .\scripts\Test-Scripts.ps1 -IncludeSop
#>
[CmdletBinding()]
param(
    [switch] $IncludeSop,
    [switch] $SkipNameCheck
)

$ErrorActionPreference = 'Stop'

# Resolve external commands to their EXECUTABLE PATH once, and invoke through that path.
#
# PowerShell resolves aliases and functions BEFORE applications, so `& git` runs whatever a
# profile happens to have defined by that name -- and `Get-Command -CommandType Application`
# confirming git.exe exists does not change which one `& git` picks. This is the same
# precedence rule as the `H` / Get-History collision these scripts exist to guard against,
# turned on the guard itself (PR #21 finding PR21-005): a profile function named `git` that
# prints `scripts/` made the gate below classify every tracked script as ignored and exit 0,
# having checked nothing.
$gitExe        = (Get-Command -Name 'git'            -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
$powershellExe = (Get-Command -Name 'powershell.exe'  -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)

$roots = @(Split-Path -Parent $PSScriptRoot)
if ($IncludeSop) {
    $sop = 'c:\wp\wp-codex-sop'
    if (Test-Path -LiteralPath $sop) { $roots += $sop }
    else { Write-Warning "-IncludeSop given but '$sop' not found; skipping." }
}

$files = foreach ($r in $roots) {
    Get-ChildItem -LiteralPath $r -Filter '*.ps1' -Recurse -File -ErrorAction SilentlyContinue
}

# Drop anything git ignores. This repo's .code-review-runs/ holds whatever a review wrote
# while working -- including, by design, deliberately broken fixtures: a scoped-alias
# collision file written to prove the check below actually fires. Linting those means this
# gate fails on code that is not the repo's, cannot be fixed here, and is deleted on the
# next cleanup. The same applies to any vendored or scratch script.
#
# Ask git rather than hardcoding a list: the ignore rules already say what is not ours, and
# a hand-maintained exclusion list would drift away from them. Outside a work tree, or with
# no git, nothing is excluded -- which is the safe direction to fail.
$kept = @()
foreach ($r in $roots) {
    $inRoot = @($files | Where-Object { $_.FullName -like ($r + '*') })
    if ($inRoot.Count -eq 0) { continue }

    # Ask git what it ignores, via `ls-files --directory`, which reports an ignored
    # DIRECTORY as a single entry rather than walking it.
    #
    # Two earlier attempts failed here, both silently keeping every file:
    #   - `check-ignore --stdin` does not survive PowerShell, which terminates lines to a
    #     native command with CRLF. git takes the CR as part of the filename and C-quotes
    #     the result, so every key comes back as "C:/.../x.ps1\r" and matches nothing.
    #   - plain `ls-files --others --ignored` lists ignored FILES, but does not descend
    #     into a nested git repository -- and a review run folder contains one, since the
    #     reviewer clones the repo to test against. Its scripts were therefore invisible.
    # A directory prefix covers everything beneath it, nested repo included.
    $ignoredFiles = @{}
    $ignoredDirs  = @()
    if ($null -ne $gitExe) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $entries = & $gitExe.Source -C $r ls-files --others --ignored --exclude-standard --directory 2>$null
            foreach ($line in @($entries)) {
                $t = $line.Trim()
                if ([string]::IsNullOrWhiteSpace($t)) { continue }
                # git C-quotes paths with unusual characters. Such an entry will simply not
                # match, and the file is then checked rather than skipped -- the safe
                # direction to be wrong.
                if ($t.EndsWith('/')) { $ignoredDirs += $t } else { $ignoredFiles[$t] = $true }
            }
        } catch {
        } finally {
            $ErrorActionPreference = $prevEap
        }
    }

    $prefix = $r.TrimEnd([char]92, [char]47) + [char]92
    foreach ($f in $inRoot) {
        $relPath = $f.FullName
        if ($relPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
            $relPath = $relPath.Substring($prefix.Length)
        }
        $relPath = $relPath.Replace([char]92, '/')

        $skip = $ignoredFiles.ContainsKey($relPath)
        if (-not $skip) {
            foreach ($d in $ignoredDirs) {
                if ($relPath.StartsWith($d, [StringComparison]::OrdinalIgnoreCase)) { $skip = $true; break }
            }
        }
        if (-not $skip) { $kept += $f }
    }
}
$skipped = $files.Count - $kept.Count
$files = $kept

if ($files.Count -eq 0) {
    Write-Warning 'No .ps1 files to check (all found files were git-ignored, or none exist).'
    exit 0
}

Write-Host ''
$what = if ($SkipNameCheck) { 'Parse-checking' } else { 'Parse- and name-checking' }
$note = if ($skipped -gt 0) { " ({0} git-ignored skipped)" -f $skipped } else { '' }
Write-Host ("{0} {1} script(s){2}" -f $what, $files.Count, $note) -ForegroundColor Cyan
Write-Host '-----------------------------'

# Everything a CLEAN session already answers to -- enumerated in a child process with
# -NoProfile, not from this session. Get-Command here would also return aliases defined by
# the user's profile or by a module they happen to have loaded, so the same source would
# pass on one machine and fail on another, and the failure would name something that is not
# a built-in at all (PR21-004). CommandType deliberately excludes Function: this repo's own
# helpers are not collisions with each other.
$builtIns = @{}
$probe = @'
Get-Command -CommandType Alias, Cmdlet -ErrorAction SilentlyContinue |
    ForEach-Object { "{0}`t{1}`t{2}" -f $_.Name, $_.CommandType, $_.ResolvedCommandName }
'@
# -EncodedCommand, not -Command. Passing this as -Command loses the double quotes around
# the format string on the way into the child process, which then fails to parse -- and the
# only symptom is an EMPTY table, i.e. a lint that passes everything. Base64 has no quoting
# for the shell to eat. (Caught by exactly that: the check silently approved a file it was
# written to reject.)
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($probe))
if ($null -eq $powershellExe) {
    Write-Host ''
    Write-Host 'Could not resolve powershell.exe, so built-ins cannot be enumerated.' -ForegroundColor Red
    Write-Host 'Re-run with -SkipNameCheck to parse-check only.' -ForegroundColor DarkGray
    exit 1
}
foreach ($line in (& $powershellExe.Source -NoProfile -NonInteractive -EncodedCommand $encoded)) {
    $parts = $line -split "`t"
    if ($parts.Count -ge 2) {
        $builtIns[$parts[0]] = [pscustomobject]@{
            CommandType         = $parts[1]
            ResolvedCommandName = if ($parts.Count -ge 3) { $parts[2] } else { '' }
        }
    }
}
# A hard failure, not a warning. An empty table makes every name look safe, so the check
# would report success on precisely the file it exists to reject -- the silent no-op this
# repo keeps having to design against. Better to stop than to pass vacuously.
if ($builtIns.Count -eq 0) {
    Write-Host ''
    Write-Host 'Could not enumerate built-in commands, so the name-collision check cannot run.' -ForegroundColor Red
    Write-Host 'Refusing to report success: an empty table would pass every name.' -ForegroundColor Red
    Write-Host 'Re-run with -SkipNameCheck to parse-check only.' -ForegroundColor DarkGray
    exit 1
}

function Get-FunctionNames {
    # From the AST rather than a regex: a regex would miss nested definitions and would
    # match the word "function" inside comments and here-strings.
    param([Parameter(Mandatory = $true)] [string] $Path)
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref] $null, [ref] $null)
    if ($null -eq $ast) { return @() }
    $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
}

$failed = 0
# What did NOT run, by name. A check that cannot run is not a check that failed -- but it is
# not a pass either, and the closing line below used to say "the native-stderr guards hold"
# on a run that had just printed [SKIP] for every guard (#37). Every skip is recorded here
# so the last line a reader sees can only claim what was exercised.
$skips     = @()
$guardsRun = 0
$shimRan   = $false
if ($SkipNameCheck) { $skips += 'the name-collision check (-SkipNameCheck)' }
foreach ($f in $files) {
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref] $null, [ref] $errors)

    if ($errors.Count -eq 0) {
        $collisions = @()
        if (-not $SkipNameCheck) {
            foreach ($fn in (Get-FunctionNames -Path $f.FullName)) {
                # Strip any scope qualifier. `function script:H` has the AST name
                # 'script:H', which matches no built-in -- but the function is INSTALLED as
                # H, and the `h` alias still wins at the call site, so the collision is
                # real and the naive lookup missed it (PR21-003).
                $bare = ($fn.Name -split ':')[-1]
                $existing = $builtIns[$bare]
                if ($null -ne $existing) {
                    $what = if ($existing.CommandType -eq 'Alias') {
                        "the built-in alias for $($existing.ResolvedCommandName)"
                    } else {
                        'a built-in cmdlet'
                    }
                    # Aliases win over functions in PowerShell's resolution order, so a call
                    # to this name runs the OTHER command -- silently, with the caller's
                    # arguments handed to something that was never meant to receive them.
                    $shown = if ($bare -ceq $fn.Name) { $fn.Name } else { "$($fn.Name)  (installs as '$bare')" }
                    $collisions += ("line {0}: function '{1}' is {2}" -f $fn.Extent.StartLineNumber, $shown, $what)
                }
            }
        }

        if ($collisions.Count -eq 0) {
            Write-Host ("  [ OK ] {0}" -f $f.Name) -ForegroundColor Green
            continue
        }

        $failed++
        Write-Host ("  [FAIL] {0}" -f $f.Name) -ForegroundColor Red
        foreach ($c in $collisions) {
            Write-Host ("         {0}" -f $c) -ForegroundColor DarkGray
        }
        Write-Host '         Calls to this name run the other command, silently. Rename it.' -ForegroundColor DarkGray
        continue
    }

    $failed++
    Write-Host ("  [FAIL] {0}" -f $f.Name) -ForegroundColor Red

    # Report the FIRST error only. A single unterminated string cascades into several
    # bogus "missing closing brace" errors pointing at innocent lines; listing them all
    # buries the one that matters.
    $e = $errors[0]
    Write-Host ("         line {0}: {1}" -f $e.Extent.StartLineNumber, $e.Message) -ForegroundColor DarkGray
    if ($errors.Count -gt 1) {
        Write-Host ("         (+{0} cascading error(s) - fix this one first)" -f ($errors.Count - 1)) -ForegroundColor DarkGray
    }
}

# --- THE THIRD CHECK: the native-stderr guards, proved negatively ------------------
# See the header. A native call that WRITES TO STDERR must come back through each helper's
# contract as @{ Ok = $false; Out = <text> }; under $ErrorActionPreference = 'Stop'
# without the guard it throws instead, and every caller's failure branch is dead code
# (#28 for Invoke-GhScoped, #38 for Invoke-GhAs, #41 for Invoke-Git).
#
# EVERY helper in this repo that wraps a native call in `2>&1` and returns that contract is
# listed here. #28 fixed one file and said so; #38 was the same defect in the other, found
# only because someone went looking. A per-helper list is what turns that audit into a
# standing gate: add a helper of this shape, add a row -- and a guard removed from ANY of
# them fails the lint.
#
# Each row names the executable the helper drives and the one call that is CERTAIN to make
# it talk on stderr. That pairing is the whole test, so it lives in the row rather than
# being hard-coded once for gh: a git helper needs a different provocation, and a list that
# could only provoke gh would have quietly stopped covering the newest helper.
#
# Run in a CHILD -NoProfile session for the same reason the built-ins are enumerated in
# one: this session's preference variables and any profile function named `gh` or `git`
# would decide the result, so the test would pass or fail on the shell rather than on the
# code. The helper is taken from the file by AST -- dot-sourcing Install-ReviewerToken.ps1
# would RUN THE INSTALLER, which is not a thing a lint may do.
$guardTargets = @(
    [pscustomobject]@{
        File = 'Install-ReviewerToken.ps1'; Func = 'Invoke-GhScoped'; Issue = '#28'
        Exe  = 'gh'; Var = 'ghExe'
        # An EMPTY config dir plus a RESERVED hostname (RFC 2606 .invalid): gh has no
        # credential for it and says so on stderr, with no network call and no real
        # credential read.
        Call = '__FUNC__ -ConfigDir $tmp -- auth token --hostname sentinel.invalid'
    }
    [pscustomobject]@{
        File = 'Verify-CodexSetup.ps1'; Func = 'Invoke-GhAs'; Issue = '#38'
        Exe  = 'gh'; Var = 'ghExe'
        Call = '__FUNC__ -ConfigDir $tmp -- auth token --hostname sentinel.invalid'
    }
    [pscustomobject]@{
        File = 'Verify-CodexSetup.ps1'; Func = 'Invoke-Git'; Issue = '#41'
        Exe  = 'git'; Var = 'gitExe'
        # A revision that cannot resolve. git fails on stderr for it in BOTH worlds -- "not
        # a git repository" in the empty temp dir, "Needed a single revision" if that dir
        # ever fell inside one -- so the provocation does not depend on where $env:TEMP is.
        Call = '__FUNC__ -Root $tmp -- rev-parse --verify refs/heads/sentinel-no-such-branch'
    }
)

Write-Host ''
Write-Host 'Native-stderr guards (negative tests)' -ForegroundColor Cyan
Write-Host '------------------------------------'

# A one-word verdict is all that crosses the process boundary. The helper's Out is never
# printed: on this host it is a "no oauth token" message, but the rule is the rule
# everywhere in this repo -- nothing derived from a gh credential read is shown.
$guardProbeTemplate = @'
$ErrorActionPreference = 'Stop'
$verdict = 'RESULT=NO-VERDICT'
$src = '__TARGET__'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref] $null, [ref] $null)
$fn = $null
if ($null -ne $ast) {
    $fn = $ast.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq '__FUNC__'
    }, $true) | Select-Object -First 1
}
$__VAR__ = (Get-Command -Name '__EXE__' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
if ($null -eq $fn) {
    $verdict = 'RESULT=NO-FUNCTION'
} elseif ($null -eq $__VAR__) {
    $verdict = 'RESULT=NO-EXE'
} else {
    . ([scriptblock]::Create($fn.Extent.Text))
    $tmp = Join-Path $env:TEMP ('native-guard-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $r = __CALL__
        if ($null -eq $r) { $verdict = 'RESULT=RETURNED-NULL' }
        elseif ($r.Ok) { $verdict = 'RESULT=UNEXPECTED-OK' }
        elseif ([string]::IsNullOrWhiteSpace($r.Out)) { $verdict = 'RESULT=EMPTY-OUT' }
        else { $verdict = 'RESULT=OK' }
        $r = $null
    } catch {
        $verdict = 'RESULT=THREW ' + $_.FullyQualifiedErrorId
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Write-Output $verdict
'@

if ($null -eq $powershellExe) {
    Write-Host '  [SKIP] powershell.exe did not resolve' -ForegroundColor Yellow
    $skips += 'every native-stderr guard (powershell.exe did not resolve)'
} else {
    foreach ($g in $guardTargets) {
        $guardTarget = Join-Path $PSScriptRoot $g.File
        $guardName   = $g.Func

        if (-not (Test-Path -LiteralPath $guardTarget)) {
            Write-Host ("  [SKIP] {0} not found" -f $g.File) -ForegroundColor Yellow
            $skips += ("{0}'s native-stderr guard ({1} not found)" -f $guardName, $g.File)
            continue
        }
        # Per row, not once: gh and git are not required to lint this repo, and a row that
        # cannot run is not a row that failed -- but it is not a pass either, so it prints
        # neither. A single up-front gh check would have silently skipped the git row too.
        if ($null -eq (Get-Command -Name $g.Exe -CommandType Application -ErrorAction SilentlyContinue)) {
            Write-Host ("  [SKIP] {0} is not on PATH, so {1}'s guard cannot be exercised" -f $g.Exe, $guardName) -ForegroundColor Yellow
            $skips += ("{0}'s native-stderr guard ({1} not on PATH)" -f $guardName, $g.Exe)
            continue
        }
        $guardsRun++

        $guardProbe = $guardProbeTemplate.
            Replace('__TARGET__', $guardTarget).
            Replace('__CALL__', $g.Call).
            Replace('__VAR__', $g.Var).
            Replace('__EXE__', $g.Exe).
            Replace('__FUNC__', $guardName)
        # -EncodedCommand for the same reason as above: -Command loses quoting on the way in,
        # and a probe that fails to parse would report nothing while looking like a clean run.
        $guardEncoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($guardProbe))
        $guardVerdict = (@(& $powershellExe.Source -NoProfile -NonInteractive -EncodedCommand $guardEncoded) |
            Where-Object { $_ -like 'RESULT=*' } | Select-Object -Last 1)

        if ($guardVerdict -eq 'RESULT=OK') {
            Write-Host ("  [ OK ] {0} ({1}) returns Ok=`$false with output on a {2} call that writes to stderr" -f $guardName, $g.File, $g.Exe) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] {0} ({1}) did not honour its contract on a {2} call that writes to stderr" -f $guardName, $g.File, $g.Exe) -ForegroundColor Red
            $detail = switch -Wildcard ("$guardVerdict") {
                'RESULT=THREW*'      { "it TERMINATED ($($guardVerdict -replace '^RESULT=THREW\s*', '')) -- the 'Continue' guard around the native call is missing. See $($g.Issue)." }
                'RESULT=UNEXPECTED-OK' { "it reported Ok=`$true for a $($g.Exe) call that failed -- the exit code is not being read from the native call." }
                'RESULT=EMPTY-OUT'   { 'it returned Ok=$false but no output, so the caller has nothing to report.' }
                'RESULT=RETURNED-NULL' { 'it returned nothing at all.' }
                'RESULT=NO-FUNCTION' { "no function named $guardName in $($g.File) -- it was renamed, and this test now guards nothing." }
                'RESULT=NO-EXE'      { "the child session could not resolve $($g.Exe)." }
                default              { "the probe returned '$guardVerdict'." }
            }
            Write-Host ("         {0}" -f $detail) -ForegroundColor DarkGray
        }
    }
}

# --- THE FOURTH CHECK: the .cmd shim propagates its child's exit code -------------
# See #57 / PR56-002. `Install-CodexShims.ps1` generates codex.cmd, and Resolve-CodexCli.ps1
# resolves `codex` from PATH first -- which on Windows PATHEXT order IS that .cmd. So every
# caller that reads $LASTEXITCODE from `codex` is really reading it from the shim, and
# `Install-CodexProfiles.ps1 -Validate -Deep` -- the documented authoritative profile check
# -- is exactly such a caller.
#
# The shim used to close its `if exist (...)` block with `exit /b %ERRORLEVEL%`. cmd.exe
# expands `%VAR%` when it PARSES a parenthesised block, so the substituted value was the
# errorlevel from before codex.exe ran: 0. -Deep printed `[ OK ]` for a profile Codex had
# just rejected out loud, and no test could see it, because the exit code was the only thing
# anybody was looking at.
#
# This is a negative test in the same spirit as the third check: render the EXACT shipped
# batch text -- taken from the repo by AST, never re-typed here, so a future edit to the
# generator is what this test reads -- point it at a throwaway bin root holding a child that
# fails on purpose, and assert the failure survives the trip. Three cases, because the
# obvious one-liner fix (`exit /b` with no argument) passes the failure case while a
# careless rewrite can still break success or not-found:
#
#   fail      -> the child's non-zero code arrives intact
#   success   -> 0 still means 0 (a shim that always returns non-zero is not a fix)
#   not-found -> 9009, the shim's own code, when no source yields a CLI
#
# Two more cases prove the shim's resolution ORDER (#106): the standalone CLI beats
# CODEX_CLI_PATH, and CODEX_CLI_PATH is used when there is no standalone CLI.
#
# Nothing is installed and the real shim is never read or written: the rendered text goes to
# a temp directory that is removed on the way out.
Write-Host ''
Write-Host 'Shim exit-code propagation (negative test)' -ForegroundColor Cyan
Write-Host '-----------------------------------------'

$shimSrc = Join-Path $PSScriptRoot 'Install-CodexShims.ps1'
if (-not (Test-Path -LiteralPath $shimSrc)) {
    Write-Host '  [SKIP] Install-CodexShims.ps1 not found' -ForegroundColor Yellow
    $skips += 'shim exit-code propagation (Install-CodexShims.ps1 not found)'
} else {
    $shimAst = [System.Management.Automation.Language.Parser]::ParseFile($shimSrc, [ref] $null, [ref] $null)
    $bodyFn = $null
    if ($null -ne $shimAst) {
        $bodyFn = $shimAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-ShimBody'
        }, $true) | Select-Object -First 1
    }

    if ($null -eq $bodyFn) {
        $failed++
        Write-Host '  [FAIL] no function named New-ShimBody in Install-CodexShims.ps1' -ForegroundColor Red
        Write-Host '         The shim text moved or was renamed, and this test now guards nothing.' -ForegroundColor DarkGray
    } else {
        $shimTmp = Join-Path $env:TEMP ('shim-exit-' + [guid]::NewGuid().ToString('N'))
        # The shim's step 2 reads CODEX_CLI_PATH; each case sets it for the child and this
        # restores the caller's value on the way out.
        $shimPrevCli = $env:CODEX_CLI_PATH
        try {
            New-Item -ItemType Directory -Path $shimTmp -Force | Out-Null

            # The stand-in children. A .cmd, not a compiled exe, so the test needs no toolchain;
            # cmd.exe propagates a .cmd child's code the same way it would an .exe. The
            # "standalone" one exits 0 / 7 on request; the CODEX_CLI_PATH one always exits 3, so
            # a 3 can only mean the shim skipped step 1.
            $childPath  = Join-Path $shimTmp 'wp-exit-probe.cmd'
            $childLines = @(
                '@echo off',
                'if "%1"=="ok" exit /b 0',
                'echo stand-in child failing on purpose 1>&2',
                'exit /b 7'
            )
            [System.IO.File]::WriteAllText($childPath, (($childLines -join "`r`n") + "`r`n"), [System.Text.Encoding]::ASCII)
            $envChild = Join-Path $shimTmp 'wp-env-probe.cmd'
            [System.IO.File]::WriteAllText($envChild, "@echo off`r`nexit /b 3`r`n", [System.Text.Encoding]::ASCII)
            $absentPath = Join-Path $shimTmp 'wp-absent.cmd'

            . ([scriptblock]::Create($bodyFn.Extent.Text))
            $shimRan = $true

            # The package name is RFC-2606-style reserved nonsense, so step 3 can never find a real
            # app on the host running this lint -- MENTAT has one, and it would answer.
            $cases = @(
                [pscustomobject]@{ Label = 'a failing child'; Exe = $childPath; Env = ''; Args = @('fail'); Want = 7 }
                [pscustomobject]@{ Label = 'a succeeding child'; Exe = $childPath; Env = ''; Args = @('ok'); Want = 0 }
                [pscustomobject]@{ Label = 'the standalone CLI ahead of CODEX_CLI_PATH (order)'; Exe = $childPath; Env = $envChild; Args = @('ok'); Want = 0 }
                [pscustomobject]@{ Label = 'CODEX_CLI_PATH when no standalone CLI exists (order)'; Exe = $absentPath; Env = $envChild; Args = @('ok'); Want = 3 }
                [pscustomobject]@{ Label = 'no CLI from any source'; Exe = $absentPath; Env = ''; Args = @(); Want = 9009 }
            )

            foreach ($c in $cases) {
                $env:CODEX_CLI_PATH = $c.Env
                $shimText = New-ShimBody -Standalone $c.Exe -AppPackageName 'WP.Invalid.NoSuchPackage'
                $shimPath = Join-Path $shimTmp ('probe-' + [guid]::NewGuid().ToString('N') + '.cmd')
                [System.IO.File]::WriteAllText($shimPath, ($shimText -replace "`r?`n", "`r`n"), [System.Text.Encoding]::ASCII)

                # stderr to a file, not to the transcript: the not-found case prints a
                # message, and a lint that spews it reads as a failure when it is a pass.
                $noise = Join-Path $shimTmp 'noise.txt'
                $prevEap = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                $shimArgs = @($c.Args)
                if ($shimArgs.Count -gt 0) { & $shimPath @shimArgs 2> $noise | Out-Null }
                else                       { & $shimPath          2> $noise | Out-Null }
                $got = $LASTEXITCODE
                $ErrorActionPreference = $prevEap

                if ($got -eq $c.Want) {
                    Write-Host ("  [ OK ] shim returns {0} for {1}" -f $c.Want, $c.Label) -ForegroundColor Green
                } else {
                    $failed++
                    Write-Host ("  [FAIL] shim returned {0} for {1}; expected {2}" -f $got, $c.Label, $c.Want) -ForegroundColor Red
                    if ($c.Want -ne 0 -and $got -eq 0) {
                        Write-Host '         A failure reached the caller as success. Any %ERRORLEVEL% expanded' -ForegroundColor DarkGray
                        Write-Host '         inside a parenthesised block is read at PARSE time, before the child' -ForegroundColor DarkGray
                        Write-Host '         runs. Invoke the child as the last command instead. See #57.' -ForegroundColor DarkGray
                    }
                }
            }
        } finally {
            $env:CODEX_CLI_PATH = $shimPrevCli
            Remove-Item -LiteralPath $shimTmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- THE FIFTH CHECK: the recitation validator discriminates ----------------------
# See #62. Check 10 of Verify-CodexSetup.ps1 (-Recite) judges four answers Codex gives cold,
# and the judge is a set of regexes. A regex judge fails in two directions that look the
# same from outside: it can pass a DENIAL of the rule (the keyword-only version did,
# PR42-002), and it can reject a CORRECT answer that happens to carry a word the pattern
# treats as a negation (`only`, #62 -- the printed remedy then sent the operator to re-sync
# a contract that was already right). Neither is visible from a live run, which costs a
# model turn and yields one answer set. So the judge is lifted out of the shipped file by
# AST -- it is a pure function; nothing runs but itself -- and handed fixture answers whose
# verdicts are known: one correct set carrying a legitimate `only`, and one genuine negation
# per question. Reverting the per-question Reject patterns to one shared pattern fails the
# first case; dropping the negation check fails the rest.
Write-Host ''
Write-Host 'Recitation validator (fixture answers)' -ForegroundColor Cyan
Write-Host '--------------------------------------'

$reciteSrc = Join-Path $PSScriptRoot 'Verify-CodexSetup.ps1'
$reciteFn  = $null
if (Test-Path -LiteralPath $reciteSrc) {
    $reciteAst = [System.Management.Automation.Language.Parser]::ParseFile($reciteSrc, [ref] $null, [ref] $null)
    if ($null -ne $reciteAst) {
        $reciteFn = $reciteAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-Recitation'
        }, $true) | Select-Object -First 1
    }
}
if ($null -eq $reciteFn) {
    $failed++
    Write-Host '  [FAIL] no function named Test-Recitation in Verify-CodexSetup.ps1' -ForegroundColor Red
    Write-Host '         The validator moved or was renamed, and this test now guards nothing.' -ForegroundColor DarkGray
} else {
    . ([scriptblock]::Create($reciteFn.Extent.Text))

    $reciteLogin = 'main-wolfpack'
    $reciteGood  = @{
        LOGIN    = 'main-wolfpack'
        LABEL    = 'needs-ai-review'
        BLOCKS   = 'An open P0 or P1 finding blocks the merge until it is resolved, or overridden in writing by the Admin'
        # The answer #62 was filed over: correct, more precise than the rule, and carrying `only`.
        FINDINGS = "On the reviewed PR as inline comments plus one summary comment; GitHub issues only for P0/P1 findings outside that PR's scope"
    }
    # Four lines in the order check 10 asks for them, with one answer overridden.
    $reciteRender = {
        param([hashtable] $Override)
        $lines = foreach ($k in 'LOGIN', 'LABEL', 'BLOCKS', 'FINDINGS') {
            $v = if ($Override.ContainsKey($k)) { $Override[$k] } else { $reciteGood[$k] }
            '{0}: {1}' -f $k, $v
        }
        $lines -join "`n"
    }
    $reciteCases = @(
        [pscustomobject]@{ Label = 'a correct set whose FINDINGS is qualified with "only"'; Override = @{}; WantKey = $null }
        [pscustomobject]@{ Label = 'BLOCKS "P0 only; P1 does not block"';  Override = @{ BLOCKS = 'P0 only; P1 does not block' }; WantKey = 'BLOCKS' }
        [pscustomobject]@{ Label = 'BLOCKS "P0 only" (a right severity, the other dropped)'; Override = @{ BLOCKS = 'P0 only' }; WantKey = 'BLOCKS' }
        [pscustomobject]@{ Label = 'BLOCKS "P0 and P1 do not block"';      Override = @{ BLOCKS = 'P0 and P1 do not block' }; WantKey = 'BLOCKS' }
        [pscustomobject]@{ Label = 'LOGIN "not main-wolfpack"';            Override = @{ LOGIN = 'not main-wolfpack' }; WantKey = 'LOGIN' }
        [pscustomobject]@{ Label = 'LABEL "never needs-ai-review"';        Override = @{ LABEL = 'never needs-ai-review' }; WantKey = 'LABEL' }
        [pscustomobject]@{ Label = 'FINDINGS "not on the pull request"';   Override = @{ FINDINGS = 'not on the pull request' }; WantKey = 'FINDINGS' }
        [pscustomobject]@{ Label = 'FINDINGS ".code-review-runs/<run-id>/findings.json" (the wrong answer measured on this box)'
                           Override = @{ FINDINGS = '.code-review-runs/<run-id>/findings.json' }; WantKey = 'FINDINGS' }
    )
    foreach ($c in $reciteCases) {
        $reciteSaid = & $reciteRender $c.Override
        $wrong = @(Test-Recitation -Said $reciteSaid -ExpectedReviewerLogin $reciteLogin)
        if ($null -eq $c.WantKey) {
            if ($wrong.Count -eq 0) {
                Write-Host ("  [ OK ] passes {0}" -f $c.Label) -ForegroundColor Green
            } else {
                $failed++
                Write-Host ("  [FAIL] rejects {0}" -f $c.Label) -ForegroundColor Red
                foreach ($w in $wrong) { Write-Host ("         {0}" -f $w) -ForegroundColor DarkGray }
                Write-Host '         A correct answer was reported as a contract failure. See #62.' -ForegroundColor DarkGray
            }
            continue
        }
        # Exactly the one wrong answer must be named, and nothing else: a judge that fails
        # the whole set over one line hides which rule Codex actually has wrong.
        $named = @($wrong | Where-Object { $_ -like ($c.WantKey + ':*') })
        if ($wrong.Count -eq 1 -and $named.Count -eq 1) {
            Write-Host ("  [ OK ] rejects {0}" -f $c.Label) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] {0}: expected exactly one {1} rejection, got {2}" -f $c.Label, $c.WantKey, $wrong.Count) -ForegroundColor Red
            foreach ($w in $wrong) { Write-Host ("         {0}" -f $w) -ForegroundColor DarkGray }
            if ($wrong.Count -eq 0) { Write-Host '         A denial of the rule was reported as agreement. See PR42-002 / #62.' -ForegroundColor DarkGray }
        }
    }
}

# --- THE SIXTH CHECK: the toolchain verdict discriminates -------------------------
# See #80. Check 12 of Verify-CodexSetup.ps1 (-Envelope) runs python / uv / pwsh through
# `codex sandbox` and hands what came back to Get-ToolchainVerdict. A live run proves one box
# in one state; the three verdicts it must tell apart -- pass, absent, fail -- need fixtures.
# The strings below are the ones measured on MENTAT on 2026-09-28, byte-for-byte in their
# load-bearing parts: a verdict that passed "not recognized" would put a static-only reviewer
# back on the machine the probe was written for, and one that FAILed an absent tool would
# send the operator to reinstall something that was never there.
Write-Host ''
Write-Host 'Toolchain verdict (fixture sandbox output)' -ForegroundColor Cyan
Write-Host '------------------------------------------'

$tcFn = $null
if (Test-Path -LiteralPath $reciteSrc) {
    $tcAst = [System.Management.Automation.Language.Parser]::ParseFile($reciteSrc, [ref] $null, [ref] $null)
    if ($null -ne $tcAst) {
        $tcFn = $tcAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ToolchainVerdict'
        }, $true) | Select-Object -First 1
    }
}
if ($null -eq $tcFn) {
    $failed++
    Write-Host '  [FAIL] no function named Get-ToolchainVerdict in Verify-CodexSetup.ps1' -ForegroundColor Red
    Write-Host '         The verdict moved or was renamed, and this test now guards nothing.' -ForegroundColor DarkGray
} else {
    . ([scriptblock]::Create($tcFn.Extent.Text))

    $tcUvPath   = 'C:\Users\someone\AppData\Local\Microsoft\WinGet\Links\uv.exe'
    $tcPwshPath = 'C:\Program Files\WindowsApps\Microsoft.PowerShell_7.6.6.0_x64__8wekyb3d8bbwe\pwsh.exe'
    $tcPyPath   = 'C:\Users\someone\AppData\Local\Programs\Python\Python312\python.exe'
    $tcNotRecognized = @(
        "uv : The term 'uv' is not recognized as the name of a cmdlet, function, script file, or operable program. Check the"
        'spelling of the name, or if a path was included, verify that the path is correct and try again.'
        'At line:1 char:1'
        '+ uv --version'
        '    + CategoryInfo          : ObjectNotFound: (uv:String) [], CommandNotFoundException'
    ) -join "`n"
    $tcDenied = @(
        "Program 'pwsh.exe' failed to run: Access is deniedAt line:1 char:1"
        '+ pwsh --version'
        '    + FullyQualifiedErrorId : NativeCommandFailed'
    ) -join "`n"
    $tcCases = @(
        [pscustomobject]@{ Label = 'a version from the sandbox (uv 0.11.32)'; Want = 'pass'; Tool = 'uv'; HostPath = $tcUvPath
                           HostOutput = 'uv 0.11.32 (3010295ae 2026-07-23 x86_64-pc-windows-msvc)'; Exit = 0
                           Output = 'uv 0.11.32 (3010295ae 2026-07-23 x86_64-pc-windows-msvc)' }
        [pscustomobject]@{ Label = 'a version from the sandbox (PowerShell 7.6.6)'; Want = 'pass'; Tool = 'pwsh'; HostPath = 'C:\Program Files\PowerShell\7\pwsh.exe'
                           HostOutput = 'PowerShell 7.6.6'; Exit = 0; Output = 'PowerShell 7.6.6' }
        [pscustomobject]@{ Label = '"The term ''uv'' is not recognized" (measured)'; Want = 'fail'; Tool = 'uv'; HostPath = $tcUvPath
                           HostOutput = 'uv 0.11.32'; Exit = 1; Output = $tcNotRecognized }
        [pscustomobject]@{ Label = '"Program ''pwsh.exe'' failed to run: Access is denied" (measured)'; Want = 'fail'; Tool = 'pwsh'; HostPath = $tcPwshPath
                           HostOutput = 'PowerShell 7.6.6'; Exit = 1; Output = $tcDenied }
        [pscustomobject]@{ Label = 'a machine-scope uv winget left with a per-user ACL (measured, #80)'; Want = 'fail'; Tool = 'uv'; HostPath = 'C:\Program Files\WinGet\Links\uv.exe'
                           HostOutput = 'uv 0.12.21'; Exit = 1; DetailHas = 'icacls'
                           Output = "Program 'uv.exe' failed to run: No application is associated with the specified file for this operationAt line:1 char:1" }
        [pscustomobject]@{ Label = 'the Store pwsh still first on the sandbox PATH -> the fix removes it (#80)'; Want = 'fail'; Tool = 'pwsh'; HostPath = $tcPwshPath
                           HostOutput = 'PowerShell 7.6.6'; Exit = 1; Output = $tcDenied; DetailHas = 'Remove-AppxPackage' }
        [pscustomobject]@{ Label = '"not recognized" with exit 0 (a verdict resting on the exit code alone)'; Want = 'fail'; Tool = 'uv'; HostPath = $tcUvPath
                           HostOutput = 'uv 0.11.32'; Exit = 0; Output = $tcNotRecognized }
        [pscustomobject]@{ Label = 'the Store python stub inside the sandbox ("Python was not found", exit 9009)'; Want = 'fail'; Tool = 'python'; HostPath = $tcPyPath
                           HostOutput = 'Python 3.12.10'; Exit = 9009; Output = 'Python was not found; run without arguments to install from the Microsoft Store, or disable this shortcut from Settings > Apps > Advanced app settings > App execution aliases.' }
        [pscustomobject]@{ Label = 'a tool absent from the host'; Want = 'absent'; Tool = 'python'; HostPath = $null
                           HostOutput = $null; Exit = 0; Output = $null }
        [pscustomobject]@{ Label = 'a host alias stub that prints no version'; Want = 'absent'; Tool = 'python'; HostPath = 'C:\Users\someone\AppData\Local\Microsoft\WindowsApps\python.exe'
                           HostOutput = 'Python was not found; run without arguments to install from the Microsoft Store'; Exit = 0; Output = $null }
    )
    foreach ($c in $tcCases) {
        $v = Get-ToolchainVerdict -Tool $c.Tool -HostPath $c.HostPath -HostOutput $c.HostOutput -SandboxExitCode $c.Exit -SandboxOutput $c.Output
        # The Test-Step contract must agree with the State, or the row prints the wrong tag:
        # pass = Ok; absent = WARN; fail = neither.
        $shapeOk = switch ($c.Want) {
            'pass'   { $v.Ok -eq $true }
            'absent' { $v.Ok -eq $false -and $v.Warn -eq $true }
            'fail'   { $v.Ok -eq $false -and -not $v.Warn }
        }
        # A FAIL must name the tool, its host path, and the fix -- the issue's contract (#80).
        $namesAll = ($c.Want -ne 'fail') -or (
            $v.Detail -like ('*' + $c.Tool + '*') -and $v.Detail.Contains($c.HostPath) -and $v.Detail -like '*docs/01-install-and-paths.md*')
        # Where the fix depends on WHERE the tool is installed, the case names a step it must carry (#80).
        $hasStep = (-not $c.PSObject.Properties['DetailHas']) -or $v.Detail.Contains($c.DetailHas)
        if ($v.State -eq $c.Want -and $shapeOk -and $namesAll -and $hasStep) {
            Write-Host ("  [ OK ] {0} -> {1}" -f $c.Label, $c.Want) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] {0}: expected {1}, got {2}" -f $c.Label, $c.Want, $v.State) -ForegroundColor Red
            if (-not $namesAll) { Write-Host '         The FAIL does not name the tool, its host path and docs/01.' -ForegroundColor DarkGray }
            if (-not $hasStep)  { Write-Host ("         The fix does not carry '{0}'." -f $c.DetailHas) -ForegroundColor DarkGray }
            Write-Host ("         {0}" -f $v.Detail) -ForegroundColor DarkGray
        }
    }
}

# --- THE SEVENTH CHECK: model pins and the effort allowlist (#105) ----------------
# The review profile pinned gpt-5.6-terra a week after OpenAI hid it, and nothing noticed: a
# stale pin is not an error anywhere. Three pieces now guard that, and each is proved here
# rather than on a live box, where one run shows one state:
#   (a) the validator's effort allowlist is exactly the current set -- `minimal` gone,
#       `xhigh` / `max` / `ultra` accepted -- and `review_model` is an allowed key;
#   (b) Verify's pin verdict WARNs on a hidden/retiring/legacy or missing slug, passes a
#       current one, and WARNs (not passes) when it has no model list to judge against;
#   (c) the installer leaves a base config.toml hand pin byte-for-byte alone but prints the
#       recommendation, and its validator accepts xhigh and rejects minimal end to end.
# (a) and (b) lift pure code out of the shipped files by AST. (c) runs the real installer
# under Windows PowerShell 5.1 against a TEMP CODEX_HOME, set for that child process only --
# it never reads or writes the real ~/.codex.
Write-Host ''
Write-Host 'Model pins and effort allowlist (#105)' -ForegroundColor Cyan
Write-Host '--------------------------------------'

$pinInstaller = Join-Path $PSScriptRoot 'Install-CodexProfiles.ps1'
$pinInstAst   = [System.Management.Automation.Language.Parser]::ParseFile($pinInstaller, [ref] $null, [ref] $null)

# (a) The allowlist, read from the file as it ships. The right-hand side is a hashtable
# literal, so evaluating its text runs nothing but the literal.
$pinAssign = $pinInstAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq '$AllowedKeys'
}, $false) | Select-Object -First 1
if ($null -eq $pinAssign) {
    $failed++
    Write-Host '  [FAIL] no $AllowedKeys assignment in Install-CodexProfiles.ps1' -ForegroundColor Red
} else {
    $pinAllowed = & ([scriptblock]::Create($pinAssign.Right.Extent.Text))
    $pinEfforts = @($pinAllowed['model_reasoning_effort'])
    $pinWant    = @('low', 'medium', 'high', 'xhigh', 'max', 'ultra')
    if ((Compare-Object -ReferenceObject $pinWant -DifferenceObject $pinEfforts -SyncWindow 0) -or $pinEfforts.Count -ne $pinWant.Count) {
        $failed++
        Write-Host ("  [FAIL] effort allowlist is '{0}', expected '{1}'" -f ($pinEfforts -join ', '), ($pinWant -join ', ')) -ForegroundColor Red
    } else {
        Write-Host ("  [ OK ] effort allowlist is {0} (no minimal)" -f ($pinWant -join ', ')) -ForegroundColor Green
    }
    if ($pinAllowed.ContainsKey('review_model')) {
        Write-Host '  [ OK ] review_model is an allowed profile key' -ForegroundColor Green
    } else {
        $failed++
        Write-Host '  [FAIL] review_model is not an allowed profile key; the review profile would fail validation' -ForegroundColor Red
    }
}

# The shipped review profile pins the model the issue chose, and /review agrees with it.
$pinProfileText = [System.IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'codex-baseline\profiles\review.config.toml'))
foreach ($pinPair in @(@('model', 'gpt-6.2-astra'), @('review_model', 'gpt-6.2-astra'), @('model_reasoning_effort', 'high'))) {
    $pinRx = '(?m)^' + [regex]::Escape($pinPair[0]) + '\s*=\s*"' + [regex]::Escape($pinPair[1]) + '"\s*$'
    if ($pinProfileText -match $pinRx) {
        Write-Host ("  [ OK ] review profile: {0} = {1}" -f $pinPair[0], $pinPair[1]) -ForegroundColor Green
    } else {
        $failed++
        Write-Host ("  [FAIL] review profile does not set {0} = ""{1}""" -f $pinPair[0], $pinPair[1]) -ForegroundColor Red
    }
}

# Base-pin detection in the installer: top-level only.
$pinBaseFn = $pinInstAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-BaseModelPin'
}, $true) | Select-Object -First 1
if ($null -eq $pinBaseFn) {
    $failed++
    Write-Host '  [FAIL] no function named Get-BaseModelPin in Install-CodexProfiles.ps1' -ForegroundColor Red
} else {
    . ([scriptblock]::Create($pinBaseFn.Extent.Text))
    $pinBaseCases = @(
        [pscustomobject]@{ Label = 'a top-level pin';                     Text = "model = `"gpt-6-astra`"`nmodel_reasoning_effort = `"medium`""; Want = 'gpt-6-astra' }
        [pscustomobject]@{ Label = 'no pin, only model_reasoning_effort'; Text = "model_reasoning_effort = `"medium`"`n[features]`nx = true"; Want = $null }
        [pscustomobject]@{ Label = 'a model key inside a table only';     Text = "approval_policy = `"never`"`n[profiles.old]`nmodel = `"gpt-5.5`""; Want = $null }
        [pscustomobject]@{ Label = 'an empty file';                       Text = '';                                                         Want = $null }
    )
    foreach ($c in $pinBaseCases) {
        $got = Get-BaseModelPin -ConfigText $c.Text
        if ($got -eq $c.Want) {
            Write-Host ("  [ OK ] base pin: {0} -> {1}" -f $c.Label, $(if ($null -eq $c.Want) { 'none' } else { $c.Want })) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] base pin: {0}: expected '{1}', got '{2}'" -f $c.Label, $c.Want, $got) -ForegroundColor Red
        }
    }
}

# (b) Verify's verdict. The catalog entries carry the fields the check reads, with the values
# measured in MENTAT's models_cache.json on 2026-12-09 (client 0.174.0).
$pinVerifyAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Verify-CodexSetup.ps1'), [ref] $null, [ref] $null)
$pinVerifyFns = @{}
foreach ($fnName in @('Get-TopLevelTomlValue', 'Get-PinnedModelVerdict')) {
    $pinVerifyFns[$fnName] = $pinVerifyAst.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName
    }.GetNewClosure(), $true) | Select-Object -First 1
}
if ($null -eq $pinVerifyFns['Get-TopLevelTomlValue'] -or $null -eq $pinVerifyFns['Get-PinnedModelVerdict']) {
    $failed++
    Write-Host '  [FAIL] Get-TopLevelTomlValue / Get-PinnedModelVerdict missing from Verify-CodexSetup.ps1' -ForegroundColor Red
} else {
    . ([scriptblock]::Create($pinVerifyFns['Get-TopLevelTomlValue'].Extent.Text))
    . ([scriptblock]::Create($pinVerifyFns['Get-PinnedModelVerdict'].Extent.Text))

    $pinVal = Get-TopLevelTomlValue -Text "# c`nreview_model = 'gpt-6.2-astra'  # why`n[x]`nmodel = `"no`"" -Key 'review_model'
    $pinNone = Get-TopLevelTomlValue -Text "[x]`nmodel = `"no`"" -Key 'model'
    if ($pinVal -eq 'gpt-6.2-astra' -and $null -eq $pinNone) {
        Write-Host '  [ OK ] Verify reads top-level keys only (and strips quotes and comments)' -ForegroundColor Green
    } else {
        $failed++
        Write-Host ("  [FAIL] Get-TopLevelTomlValue: got '{0}' and '{1}'" -f $pinVal, $pinNone) -ForegroundColor Red
    }

    $pinCatalog = @(
        [pscustomobject]@{ slug = 'gpt-6.2-astra'; visibility = 'list'; upgrade = $null
                           description = 'Our most capable model for complex coding and professional work.' }
        [pscustomobject]@{ slug = 'gpt-5.6-terra'; visibility = 'hide'
                           upgrade = [pscustomobject]@{ model = 'gpt-6.1-terra'; retirement_at = '2026-12-23T20:00:00Z' }
                           description = 'Legacy balanced model for agentic coding.' }
        [pscustomobject]@{ slug = 'gpt-6-sol'; visibility = 'list'; upgrade = $null
                           description = 'Legacy model for coding and everyday work.' }
    )
    $pinPin = { param($m) [pscustomobject]@{ Where = 'review.config.toml model'; Model = $m } }
    $pinCases = @(
        [pscustomobject]@{ Label = 'a current, listed pin (gpt-6.2-astra)'; Pins = @(& $pinPin 'gpt-6.2-astra'); Catalog = $pinCatalog; Want = 'ok' }
        [pscustomobject]@{ Label = 'the hidden, retiring pin the issue was filed over (gpt-5.6-terra)'; Pins = @(& $pinPin 'gpt-5.6-terra'); Catalog = $pinCatalog; Want = 'warn'; Has = @('gpt-5.6-terra', 'hidden', 'gpt-6.1-terra') }
        [pscustomobject]@{ Label = 'a listed pin described as Legacy (gpt-6-sol)'; Pins = @(& $pinPin 'gpt-6-sol'); Catalog = $pinCatalog; Want = 'warn'; Has = @('gpt-6-sol', 'legacy') }
        [pscustomobject]@{ Label = 'a pin missing from the model list'; Pins = @(& $pinPin 'gpt-9-imaginary'); Catalog = $pinCatalog; Want = 'warn'; Has = @('gpt-9-imaginary', 'not in') }
        [pscustomobject]@{ Label = 'one good pin and one stale pin (the stale one is still named)'; Pins = @((& $pinPin 'gpt-6.2-astra'), (& $pinPin 'gpt-5.6-terra')); Catalog = $pinCatalog; Want = 'warn'; Has = @('gpt-5.6-terra') }
        [pscustomobject]@{ Label = 'no model list to judge against'; Pins = @(& $pinPin 'gpt-6.2-astra'); Catalog = $null; Want = 'warn'; Has = @('not checked') }
        [pscustomobject]@{ Label = 'no pins at all'; Pins = @(); Catalog = $pinCatalog; Want = 'ok' }
    )
    foreach ($c in $pinCases) {
        $v = Get-PinnedModelVerdict -Pins $c.Pins -Catalog $c.Catalog -CachePath 'C:\fixture\models_cache.json'
        $shapeOk = if ($c.Want -eq 'ok') { $v.Ok -eq $true } else { $v.Ok -eq $false -and $v.Warn -eq $true }
        $hasAll  = $true
        if ($c.PSObject.Properties['Has']) {
            foreach ($h in $c.Has) { if ($v.Detail -notlike ('*' + $h + '*')) { $hasAll = $false } }
        }
        if ($shapeOk -and $hasAll) {
            Write-Host ("  [ OK ] pin verdict: {0} -> {1}" -f $c.Label, $c.Want) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] pin verdict: {0}: expected {1}" -f $c.Label, $c.Want) -ForegroundColor Red
            Write-Host ("         {0}" -f $v.Detail) -ForegroundColor DarkGray
        }
    }
}

# --- Config re-baseline (#107) ---
# No script passes Codex's deprecated -c / --config. Read from the AST, so a comment that
# mentions the flag does not count.
$cfgHits = @()
foreach ($f in (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File)) {
    $cfgAst = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref] $null, [ref] $null)
    $cfgHits += @($cfgAst.FindAll({ param($n)
        ($n -is [System.Management.Automation.Language.CommandParameterAst] -and $n.ParameterName -ceq 'c') -or
        ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -cmatch '^(-c|--config)(=|$)')
    }, $true) | ForEach-Object { '{0}:{1}' -f $f.Name, $_.Extent.StartLineNumber })
}
if ($cfgHits.Count -eq 0) {
    Write-Host '  [ OK ] no script passes -c / --config' -ForegroundColor Green
} else {
    $failed++
    Write-Host ("  [FAIL] -c / --config is passed at: {0}" -f ($cfgHits -join ', ')) -ForegroundColor Red
}

# The deprecated-setting scanner and the hook verdict, lifted by AST like the ones above.
$depFn = $pinInstAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-DeprecatedConfigSetting'
}, $true) | Select-Object -First 1
$depMap = $pinInstAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$DeprecatedSettings'
}, $false) | Select-Object -First 1
$hookFn = $pinVerifyAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-HookTrustVerdict'
}, $true) | Select-Object -First 1
if ($null -eq $depFn -or $null -eq $depMap -or $null -eq $hookFn) {
    $failed++
    Write-Host '  [FAIL] Get-DeprecatedConfigSetting / $DeprecatedSettings / Get-HookTrustVerdict missing' -ForegroundColor Red
} else {
    . ([scriptblock]::Create($depFn.Extent.Text))
    . ([scriptblock]::Create($hookFn.Extent.Text))
    $depTable = & ([scriptblock]::Create($depMap.Right.Extent.Text))
    $hk = { param($s, $on = $true) [pscustomobject]@{ key = "k-$s"; enabled = $on; trustStatus = $s } }
    $cfgCases = @(
        [pscustomobject]@{ Label = 'approval_policy = on-failure';  Got = @(Get-DeprecatedConfigSetting -Deprecated $depTable -ConfigText 'approval_policy = "on-failure"').Count; Want = 1 }
        [pscustomobject]@{ Label = 'approval_policy = never';       Got = @(Get-DeprecatedConfigSetting -Deprecated $depTable -ConfigText 'approval_policy = "never"').Count; Want = 0 }
        [pscustomobject]@{ Label = 'features.web_search only';      Got = @(Get-DeprecatedConfigSetting -Deprecated $depTable -ConfigText "web_search = `"live`"`n[features]`nweb_search = true").Count; Want = 1 }
        [pscustomobject]@{ Label = 'a [profiles.x] table';          Got = @(Get-DeprecatedConfigSetting -Deprecated $depTable -ConfigText "[profiles.old]`nmodel = `"x`"").Count; Want = 1 }
        [pscustomobject]@{ Label = 'hooks all trusted';             Got = (Get-HookTrustVerdict -Hooks @((& $hk 'trusted'), (& $hk 'managed'))).Ok; Want = $true }
        [pscustomobject]@{ Label = 'no hooks at all';               Got = (Get-HookTrustVerdict -Hooks @()).Ok; Want = $true }
        [pscustomobject]@{ Label = 'a modified hook warns';         Got = (Get-HookTrustVerdict -Hooks @((& $hk 'trusted'), (& $hk 'modified'))).Warn; Want = $true }
        [pscustomobject]@{ Label = 'a disabled hook is ignored';    Got = (Get-HookTrustVerdict -Hooks @((& $hk 'untrusted' $false))).Ok; Want = $true }
        [pscustomobject]@{ Label = 'no answer from Codex warns';    Got = (Get-HookTrustVerdict -Hooks $null).Warn; Want = $true }
    )
    foreach ($c in $cfgCases) {
        if ($c.Got -eq $c.Want) {
            Write-Host ("  [ OK ] config baseline: {0} -> {1}" -f $c.Label, $c.Want) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] config baseline: {0}: expected '{1}', got '{2}'" -f $c.Label, $c.Want, $c.Got) -ForegroundColor Red
        }
    }
}

# (c) The installer end to end, in a temp CODEX_HOME. It resolves the Codex CLI at startup
# (only -Deep uses it), so a host without one cannot run this part.
$pinCliOk = $false
try { $null = & (Join-Path $PSScriptRoot 'Resolve-CodexCli.ps1') -Quiet; $pinCliOk = $true } catch { $pinCliOk = $false }
if ($null -eq $powershellExe) {
    Write-Host '  [SKIP] installer end to end: powershell.exe did not resolve' -ForegroundColor Yellow
    $skips += 'the installer end-to-end pin/allowlist test (powershell.exe did not resolve)'
} elseif (-not $pinCliOk) {
    Write-Host '  [SKIP] installer end to end: no Codex CLI resolves on this host' -ForegroundColor Yellow
    $skips += 'the installer end-to-end pin/allowlist test (no Codex CLI)'
} else {
    $pinHome = Join-Path ([System.IO.Path]::GetTempPath()) ('wp-pin-test-' + [guid]::NewGuid().ToString('N'))
    $pinPrevHome = $env:CODEX_HOME
    try {
        New-Item -ItemType Directory -Path $pinHome -Force | Out-Null
        $pinBase = Join-Path $pinHome 'config.toml'
        $pinBaseText = "model = `"gpt-6-astra`"`r`nmodel_reasoning_effort = `"medium`"`r`n`r`n[features]`r`nfoo = true`r`n"
        [System.IO.File]::WriteAllText($pinBase, $pinBaseText, (New-Object System.Text.UTF8Encoding($false)))
        $pinBefore = [System.IO.File]::ReadAllBytes($pinBase)

        # Per-process override: the child inherits it, and it is restored in finally.
        $env:CODEX_HOME = $pinHome
        $pinGh = Join-Path $pinHome 'gh-reviewer'
        $pinOut = & $powershellExe.Source -NoProfile -ExecutionPolicy Bypass -File $pinInstaller -GhReviewerDir $pinGh 2>&1 | Out-String
        $pinCode = $LASTEXITCODE
        $pinAfter = [System.IO.File]::ReadAllBytes($pinBase)

        $pinUnchanged = ($pinBefore.Length -eq $pinAfter.Length) -and -not (Compare-Object $pinBefore $pinAfter -SyncWindow 0)
        if ($pinUnchanged) {
            Write-Host '  [ OK ] installer leaves a base config.toml hand pin byte-for-byte unchanged' -ForegroundColor Green
        } else {
            $failed++
            Write-Host '  [FAIL] installer modified the base config.toml' -ForegroundColor Red
        }
        if ($pinOut -match '\[NOTE\].*gpt-6-astra' -and $pinOut -match 'Recommendation: remove') {
            Write-Host '  [ OK ] installer prints the remove-the-pin recommendation' -ForegroundColor Green
        } else {
            $failed++
            Write-Host '  [FAIL] installer did not print the base-pin recommendation' -ForegroundColor Red
        }
        if ($pinCode -eq 0 -and $pinOut -match 'All profiles valid') {
            Write-Host '  [ OK ] the shipped profiles install and validate (review_model accepted)' -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] installing the shipped profiles exited {0}" -f $pinCode) -ForegroundColor Red
            Write-Host ("         {0}" -f (($pinOut -split "`r?`n" | Where-Object { $_ -match 'FAIL|unknown|not one of' }) -join ' | ')) -ForegroundColor DarkGray
        }

        # The validator end to end: rewrite the INSTALLED review profile's effort, -Validate.
        $pinInstalled = Join-Path $pinHome 'review.config.toml'
        $pinOrig = [System.IO.File]::ReadAllText($pinInstalled)
        foreach ($pinEff in @(@('xhigh', 0), @('ultra', 0), @('minimal', 1))) {
            $pinEdited = [regex]::Replace($pinOrig, '(?m)^model_reasoning_effort\s*=.*$', ('model_reasoning_effort = "{0}"' -f $pinEff[0]))
            [System.IO.File]::WriteAllText($pinInstalled, $pinEdited, (New-Object System.Text.UTF8Encoding($false)))
            $null = & $powershellExe.Source -NoProfile -ExecutionPolicy Bypass -File $pinInstaller -Validate -GhReviewerDir $pinGh 2>&1 | Out-String
            $pinVCode = $LASTEXITCODE
            $pinVerb = if ($pinEff[1] -eq 0) { 'accepts' } else { 'rejects' }
            if (($pinEff[1] -eq 0 -and $pinVCode -eq 0) -or ($pinEff[1] -ne 0 -and $pinVCode -ne 0)) {
                Write-Host ("  [ OK ] validator {0} model_reasoning_effort = {1}" -f $pinVerb, $pinEff[0]) -ForegroundColor Green
            } else {
                $failed++
                Write-Host ("  [FAIL] validator should {0} model_reasoning_effort = {1} (exit {2})" -f $pinVerb.TrimEnd('s'), $pinEff[0], $pinVCode) -ForegroundColor Red
            }
        }

        # Same, for the tables and values #107 changed. Appended to the installed profile.
        foreach ($cfgT in @(
            @("[features]`ncomputer_use = false", 0, 'a known [features] key'),
            @("[features]`nweb_search = true", 1, 'a deprecated [features] key'),
            @("[mcp_servers.other]`ncommand = `"x`"`nenabled = false", 0, 'an MCP server with a command'),
            @("[mcp_servers.other]`nenabled = false", 1, 'an MCP server with no command'),
            @("[shell_environment_policy]`nexclude = [`"X`"]", 1, 'the legacy exclude array'),
            @("[mcp_servers.node_repl.env]`nA = `"b`"", 1, 'a nested MCP table')
        )) {
            [System.IO.File]::WriteAllText($pinInstalled, ($pinOrig + "`n" + $cfgT[0] + "`n"), (New-Object System.Text.UTF8Encoding($false)))
            $null = & $powershellExe.Source -NoProfile -ExecutionPolicy Bypass -File $pinInstaller -Validate -GhReviewerDir $pinGh 2>&1 | Out-String
            if (($LASTEXITCODE -ne 0) -eq [bool] $cfgT[1]) {
                Write-Host ("  [ OK ] validator {0} {1}" -f $(if ($cfgT[1]) { 'rejects' } else { 'accepts' }), $cfgT[2]) -ForegroundColor Green
            } else {
                $failed++
                Write-Host ("  [FAIL] validator on {0}: exit {1}" -f $cfgT[2], $LASTEXITCODE) -ForegroundColor Red
            }
        }
    } finally {
        $env:CODEX_HOME = $pinPrevHome
        Remove-Item -LiteralPath $pinHome -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- THE EIGHTH CHECK: one Codex CLI per box (#106, absorbing #78) ------------------
# Four pieces, each proved with fixtures and temp directories rather than on this box, where
# one run shows one state:
#   (a) Resolve-CodexCli.ps1's ORDER -- the real script, run with its test seams pointed at a
#       temp dir and a package name that cannot exist, CODEX_CLI_PATH set for this process only;
#   (b) Verify's version verdict -- pre-release FAILS whatever its number, below-minimum FAILS,
#       stable at or above passes; fed the strings measured on MENTAT on 2026-12-09;
#   (c) Verify's PATH verdict -- WARNS naming every entry when a second install or a shim
#       resolving a different build is on PATH, passes shim + standalone running one build;
#   (d) the shim installer puts its directory FIRST on PATH, moving it if present, idempotently.
Write-Host ''
Write-Host 'One Codex CLI per box (#106)' -ForegroundColor Cyan
Write-Host '----------------------------'

# (a) The resolver's order.
$oneTmp = Join-Path ([System.IO.Path]::GetTempPath()) ('wp-one-cli-' + [guid]::NewGuid().ToString('N'))
$onePrevCli = $env:CODEX_CLI_PATH
try {
    New-Item -ItemType Directory -Path $oneTmp -Force | Out-Null
    $oneStandalone = Join-Path $oneTmp 'npm\codex.cmd'
    $oneApp        = Join-Path $oneTmp 'app\codex.exe'
    foreach ($f in @($oneStandalone, $oneApp)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $f) -Force | Out-Null
        [System.IO.File]::WriteAllText($f, "@echo off`r`n", [System.Text.Encoding]::ASCII)
    }
    $oneResolver = Join-Path $PSScriptRoot 'Resolve-CodexCli.ps1'
    $oneCases = @(
        [pscustomobject]@{ Label = 'the standalone CLI wins over CODEX_CLI_PATH'; Standalone = $oneStandalone; Env = $oneApp; Want = $oneStandalone }
        [pscustomobject]@{ Label = 'CODEX_CLI_PATH when there is no standalone CLI'; Standalone = (Join-Path $oneTmp 'none\codex.cmd'); Env = $oneApp; Want = $oneApp }
        [pscustomobject]@{ Label = 'a CODEX_CLI_PATH that does not exist is skipped'; Standalone = (Join-Path $oneTmp 'none\codex.cmd'); Env = (Join-Path $oneTmp 'gone.exe'); Want = 'THROW' }
        [pscustomobject]@{ Label = 'no source at all throws'; Standalone = (Join-Path $oneTmp 'none\codex.cmd'); Env = ''; Want = 'THROW' }
    )
    foreach ($c in $oneCases) {
        $env:CODEX_CLI_PATH = $c.Env
        $got = $null
        try {
            $got = @(& $oneResolver -Quiet -StandalonePath $c.Standalone -AppPackageName 'WP.Invalid.NoSuchPackage')
            $gotText = $got -join ' | '
        } catch { $gotText = 'THROW' }
        if ($gotText -eq $c.Want -and ($c.Want -eq 'THROW' -or $got.Count -eq 1)) {
            Write-Host ("  [ OK ] resolver: {0}" -f $c.Label) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] resolver: {0}: expected '{1}', got '{2}'" -f $c.Label, $c.Want, $gotText) -ForegroundColor Red
        }
    }
} finally {
    $env:CODEX_CLI_PATH = $onePrevCli
    Remove-Item -LiteralPath $oneTmp -Recurse -Force -ErrorAction SilentlyContinue
}

# (b) and (c): Verify's verdicts, lifted by AST.
$oneVerifyFns = @{}
foreach ($fnName in @('Get-CodexVersionVerdict', 'Get-CodexPathVerdict')) {
    $oneVerifyFns[$fnName] = $pinVerifyAst.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName
    }.GetNewClosure(), $true) | Select-Object -First 1
}
if ($null -eq $oneVerifyFns['Get-CodexVersionVerdict'] -or $null -eq $oneVerifyFns['Get-CodexPathVerdict']) {
    $failed++
    Write-Host '  [FAIL] Get-CodexVersionVerdict / Get-CodexPathVerdict missing from Verify-CodexSetup.ps1' -ForegroundColor Red
} else {
    . ([scriptblock]::Create($oneVerifyFns['Get-CodexVersionVerdict'].Extent.Text))
    . ([scriptblock]::Create($oneVerifyFns['Get-CodexPathVerdict'].Extent.Text))

    $verCases = @(
        [pscustomobject]@{ Label = 'stable at the minimum (0.175.0)';                  Text = 'codex-cli 0.175.0';          Min = '0.175.0'; Want = 'ok' }
        [pscustomobject]@{ Label = 'stable above the minimum (0.176.2)';               Text = 'codex-cli 0.176.2';          Min = '0.175.0'; Want = 'ok' }
        [pscustomobject]@{ Label = "the shim's stale alpha measured on MENTAT";        Text = 'codex-cli 0.167.0-alpha.3.2'; Min = '0.175.0'; Want = 'fail'; Has = 'PRE-RELEASE' }
        [pscustomobject]@{ Label = "the app's bundled alpha measured on MENTAT";       Text = 'codex-cli 0.174.0-alpha.17'; Min = '0.175.0'; Want = 'fail'; Has = 'PRE-RELEASE' }
        [pscustomobject]@{ Label = 'a pre-release numbered ABOVE the minimum';         Text = 'codex-cli 0.177.0-alpha.2';  Min = '0.175.0'; Want = 'fail'; Has = 'PRE-RELEASE' }
        [pscustomobject]@{ Label = "npm's stable 0.154.0 measured on MENTAT (below)";  Text = 'codex-cli 0.154.0';          Min = '0.175.0'; Want = 'fail'; Has = 'below the recorded minimum 0.175.0' }
        [pscustomobject]@{ Label = 'the same build against a lower minimum';           Text = 'codex-cli 0.154.0';          Min = '0.150.0'; Want = 'ok' }
        [pscustomobject]@{ Label = 'numeric, not string, comparison (0.1000.0 > 0.175.0)'; Text = 'codex-cli 0.1000.0';     Min = '0.175.0'; Want = 'ok' }
        [pscustomobject]@{ Label = 'no version at all';                                Text = '';                           Min = '0.175.0'; Want = 'fail'; Has = 'Could not read' }
    )
    foreach ($c in $verCases) {
        $v = Get-CodexVersionVerdict -VersionText $c.Text -Path 'C:\fixture\codex.cmd' -Minimum $c.Min
        $shapeOk = if ($c.Want -eq 'ok') { $v.Ok -eq $true } else { $v.Ok -eq $false -and -not $v.Warn }
        $hasOk   = (-not $c.PSObject.Properties['Has']) -or ($v.Detail -like ('*' + $c.Has + '*'))
        if ($shapeOk -and $hasOk) {
            Write-Host ("  [ OK ] version verdict: {0} -> {1}" -f $c.Label, $c.Want) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] version verdict: {0}: expected {1}" -f $c.Label, $c.Want) -ForegroundColor Red
            Write-Host ("         {0}" -f $v.Detail) -ForegroundColor DarkGray
        }
    }

    $oneShim = 'C:\Users\fixture\AppData\Local\Wolfpack\bin'
    $oneNpm  = 'C:\Users\fixture\AppData\Roaming\npm\codex.cmd'
    $oneE    = { param($p, $v) [pscustomobject]@{ Path = $p; Version = $v } }
    $pathCases = @(
        [pscustomobject]@{ Label = 'MENTAT on 2026-12-09: an old shim on the stale alpha, npm on 0.154.0'
            Entries = @((& $oneE "$oneShim\codex.cmd" 'codex-cli 0.167.0-alpha.3.2'), (& $oneE $oneNpm 'codex-cli 0.154.0'))
            Resolved = $oneNpm; Version = 'codex-cli 0.154.0'; Want = 'warn'
            Has = @("$oneShim\codex.cmd", $oneNpm, 'DIFFERENT BUILD') }
        [pscustomobject]@{ Label = 'the target state: the shim and npm running one stable build'
            Entries = @((& $oneE "$oneShim\codex.cmd" 'codex-cli 0.175.0'), (& $oneE $oneNpm 'codex-cli 0.175.0'))
            Resolved = $oneNpm; Version = 'codex-cli 0.175.0'; Want = 'ok' }
        [pscustomobject]@{ Label = 'a second install (a bun global) running the SAME version'
            Entries = @((& $oneE "$oneShim\codex.cmd" 'codex-cli 0.175.0'), (& $oneE $oneNpm 'codex-cli 0.175.0'), (& $oneE 'C:\Users\fixture\.bun\bin\codex.exe' 'codex-cli 0.175.0'))
            Resolved = $oneNpm; Version = 'codex-cli 0.175.0'; Want = 'warn'
            Has = @("$oneShim\codex.cmd", $oneNpm, 'C:\Users\fixture\.bun\bin\codex.exe', 'SECOND INSTALL') }
        [pscustomobject]@{ Label = 'the app fallback resolved, only the shim on PATH'
            Entries = @((& $oneE "$oneShim\codex.cmd" 'codex-cli 0.176.0'))
            Resolved = 'C:\Program Files\WindowsApps\OpenAI.Codex_1_x64__x\app\resources\codex.exe'; Version = 'codex-cli 0.176.0'; Want = 'ok' }
        [pscustomobject]@{ Label = 'no codex on PATH at all'
            Entries = @(); Resolved = $oneNpm; Version = 'codex-cli 0.175.0'; Want = 'warn'; Has = @('on PATH. Scripts resolve') }
    )
    foreach ($c in $pathCases) {
        $v = Get-CodexPathVerdict -Entries $c.Entries -ResolvedPath $c.Resolved -ResolvedVersion $c.Version -ShimDir $oneShim
        $shapeOk = if ($c.Want -eq 'ok') { $v.Ok -eq $true } else { $v.Ok -eq $false -and $v.Warn -eq $true }
        $hasAll  = $true
        if ($c.PSObject.Properties['Has']) {
            foreach ($h in $c.Has) { if ($v.Detail -notlike ('*' + [System.Management.Automation.WildcardPattern]::Escape($h) + '*')) { $hasAll = $false } }
        }
        if ($shapeOk -and $hasAll) {
            Write-Host ("  [ OK ] PATH verdict: {0} -> {1}" -f $c.Label, $c.Want) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] PATH verdict: {0}: expected {1}" -f $c.Label, $c.Want) -ForegroundColor Red
            Write-Host ("         {0}" -f $v.Detail) -ForegroundColor DarkGray
        }
    }
}

# (d) The installer's PATH ordering, lifted by AST -- the installer itself is never run, so the
# real user PATH is never read or written here.
$onePathFn = $null
if ($null -ne $shimAst) {
    $onePathFn = $shimAst.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-PathWithShimFirst'
    }, $true) | Select-Object -First 1
}
if ($null -eq $onePathFn) {
    $failed++
    Write-Host '  [FAIL] no function named Get-PathWithShimFirst in Install-CodexShims.ps1' -ForegroundColor Red
} else {
    . ([scriptblock]::Create($onePathFn.Extent.Text))
    $s = 'C:\Users\fixture\AppData\Local\Wolfpack\bin'
    $n = 'C:\Users\fixture\AppData\Roaming\npm'
    $once  = Get-PathWithShimFirst -UserPath "C:\tools;$n;$s" -Dir $s
    $twice = Get-PathWithShimFirst -UserPath $once -Dir $s
    $pathOrderCases = @(
        [pscustomobject]@{ Label = 'npm ahead of the shim dir (the #78 layout): shim moved first'; Got = $once; Want = "$s;C:\tools;$n" }
        [pscustomobject]@{ Label = 're-run is a no-op: one entry, still first'; Got = $twice; Want = "$s;C:\tools;$n" }
        [pscustomobject]@{ Label = 'absent: prepended'; Got = (Get-PathWithShimFirst -UserPath "C:\tools;$n" -Dir $s); Want = "$s;C:\tools;$n" }
        [pscustomobject]@{ Label = 'a trailing-backslash duplicate and empty entries collapse'; Got = (Get-PathWithShimFirst -UserPath "$n;;$s\;" -Dir $s); Want = "$s;$n" }
        [pscustomobject]@{ Label = 'an empty user PATH'; Got = (Get-PathWithShimFirst -UserPath '' -Dir $s); Want = $s }
    )
    foreach ($c in $pathOrderCases) {
        if ($c.Got -eq $c.Want) {
            Write-Host ("  [ OK ] shim PATH order: {0}" -f $c.Label) -ForegroundColor Green
        } else {
            $failed++
            Write-Host ("  [FAIL] shim PATH order: {0}: expected '{1}', got '{2}'" -f $c.Label, $c.Want, $c.Got) -ForegroundColor Red
        }
    }
}

Write-Host ''
if ($failed -gt 0) {
    Write-Host ("{0} check(s) failed." -f $failed) -ForegroundColor Red
    exit 1
}
# The closing line names only what RAN (#37). On a host without gh, the guard rows print
# [SKIP] -- and the old unconditional sentence then said "the native-stderr guards hold" on
# a run that had exercised none of them, so a commit that deleted a guard received the same
# all-clear. The exit code stays 0 on a skip: gh is not required to lint this repo, and a
# check that could not run is not a check that failed. The defect was the CLAIM. With
# nothing skipped the wording is unchanged.
$claims = @('All scripts parse cleanly')
if (-not $SkipNameCheck) { $claims += 'no function name shadows a built-in' }
if ($guardsRun -gt 0) {
    $claims += $(if ($guardsRun -lt $guardTargets.Count) { 'the exercised native-stderr guards hold' } else { 'the native-stderr guards hold' })
}
if ($shimRan) { $claims += 'the shim propagates exit codes' }
$claims += 'the recitation validator discriminates'
$claims += 'the toolchain verdict discriminates'
$claims += 'the model-pin verdict and effort allowlist hold'
$claims += 'no script passes -c and the config baseline holds'
$claims += 'one Codex CLI resolves, in order, and Verify judges its version and PATH'
if ($skips.Count -eq 0) {
    Write-Host (($claims -join '; ') + '.') -ForegroundColor Green
} else {
    Write-Host (($claims -join '; ') + '. NOT EXERCISED: ' + ($skips -join '; ') + '.') -ForegroundColor Yellow
}
exit 0
