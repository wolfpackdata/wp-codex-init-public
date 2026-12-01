<#
.SYNOPSIS
    Create (and verify) the MCP connections Codex needs to work under the Wolfpack SOPs.

.DESCRIPTION
    A stock Codex install has no SOP-relevant MCP servers -- only its own `node_repl`
    bridge. This script adds what the Wolfpack SOPs actually require and leaves
    everything else alone.

    Notion (required)
        Streamable-HTTP MCP server at https://mcp.notion.com/mcp, authorized by OAuth.
        Needed for every Notion SOP behaviour: task status lifecycle, comments,
        interlinking, the `self` identity preflight.

    GitHub (deliberately NOT added)
        The Wolfpack GitHub SOP is written in `gh` CLI terms, and `gh` is already
        installed and authenticated as `wolfpackdata`. Adding a GitHub MCP server would
        create a second, differently-authenticated path to the same operations -- two
        ways to open a PR, two identities that can drift apart. Codex has shell access;
        it uses `gh`. See docs/02-mcp-connections.md for the full reasoning.

    THE IDENTITY TRAP -- verified behaviour, not a hypothetical
        `codex mcp add --url ...` does NOT merely write config. Codex 0.150 probes the
        endpoint, detects OAuth support, and immediately runs the whole authorization
        flow against your DEFAULT browser -- no flag, no prompt, no confirmation. If that
        browser holds a Notion session for ryan@wolfstrategyllc.com, it auto-approves and
        prints "Successfully logged in."

        Observed on 2026-08-28: a bare `codex mcp add notion` bound Codex to Notion as
        Ryan (255d872b-...), not Main. Nothing in the output indicated anything was wrong.

        There is no way to tell `mcp add` not to authorize -- no --no-login flag exists.
        And when the browser has NO Notion session, `add` does not fail fast either: it
        blocks waiting for a human, observed hanging past three minutes.

        So this script does not call `codex mcp add` at all. It writes the TOML stanza
        directly, which is deterministic, non-blocking, and cannot authorize anything --
        then confirms Codex parses the result. The server ends up configured and
        unauthenticated, and authorization is a separate deliberate step (-Login), only
        trustworthy once Verify-CodexSetup.ps1 confirms `self` resolves to Main.

.PARAMETER Login
    Also run the interactive OAuth flow for any server that needs it. Omitted by
    default because the flow is browser-interactive and identity-critical.

.PARAMETER BackupConfig
    Copy ~/.codex/config.toml to config.toml.bak-<timestamp> before modifying. Default: on.

.EXAMPLE
    .\scripts\Install-CodexMcp.ps1
    .\scripts\Install-CodexMcp.ps1 -Login     # after signing the DEFAULT browser in as main@
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch] $Login,
    [bool]   $BackupConfig = $true
)

$ErrorActionPreference = 'Stop'

$codex = & (Join-Path $PSScriptRoot 'Resolve-CodexCli.ps1') -Quiet
Write-Host "Codex CLI: $codex"

$codexHome = $env:CODEX_HOME
if ([string]::IsNullOrWhiteSpace($codexHome)) { $codexHome = Join-Path $env:USERPROFILE '.codex' }
$configPath = Join-Path $codexHome 'config.toml'

if ($BackupConfig -and (Test-Path -LiteralPath $configPath)) {
    $stamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = "$configPath.bak-$stamp"
    if ($PSCmdlet.ShouldProcess($configPath, "Back up to $backup")) {
        Copy-Item -LiteralPath $configPath -Destination $backup -Force
        Write-Host "Backed up config.toml -> $backup"
    }
}

# --- The desktop app clobbers CLI-added servers ----------------------------------
# Observed 2026-08-28: a `notion` server added at 10:41 was GONE from config.toml by
# 20:18. The file had been re-serialized by a TOML writer (key order changed,
# `startup_timeout_sec = 120` became `120.0`, `args = []` dropped) and the notion stanza
# was simply absent, while node_repl -- which the app manages itself -- survived.
#
# Established: the app rewrote the file and the CLI-added server did not survive.
# NOT established: exactly what triggered the rewrite (an app update was pending, so it
# may be update- or settings-driven rather than continuous). Do not over-claim -- but the
# mitigation is the same either way, and the add reports success regardless, so the only
# reliable defence is to re-check after the fact.
$appProcs = @(Get-Process -Name 'ChatGPT' -ErrorAction SilentlyContinue)
if ($appProcs.Count -gt 0) {
    Write-Host ''
    Write-Warning "The ChatGPT desktop app is running ($($appProcs.Count) process(es))."
    Write-Warning "It rewrites config.toml from its own state, and a server added here can be"
    Write-Warning "dropped when that happens - silently, some time later, with no error."
    Write-Warning "Most reliable: quit the app fully (tray -> Quit), re-run this, then reopen it."
    Write-Warning "Either way, re-check with 'codex mcp list' after the app has restarted."
    Write-Host ''
}

# --- Servers this setup requires -------------------------------------------------
$servers = @(
    [pscustomobject]@{
        Name  = 'notion'
        Url   = 'https://mcp.notion.com/mcp'
        Needs = 'OAuth -- MUST be authorized as main@wolfstrategyllc.com'
    }
)

# Enumerate once via --json. Do NOT probe with `codex mcp get <name>`: on a missing
# server it writes to stderr, and PowerShell 5.1 turns a native command's stderr into a
# NativeCommandError that aborts the script even though the exit code is meaningful.
$configured = @()
$listJson = & $codex mcp list --json
if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($listJson)) {
    $configured = ($listJson | ConvertFrom-Json) | ForEach-Object { $_.name }
}

# Registration writes the TOML stanza directly instead of calling `codex mcp add`.
#
# `codex mcp add --url` cannot be told not to authorize. It probes the endpoint, detects
# OAuth, and runs the flow -- there is no --no-login flag (checked: no such string exists
# in the binary). That gives two failure modes, and this setup hit both:
#
#   * If the default browser holds a Notion session, it AUTO-APPROVES and binds Codex to
#     whoever that is. On 2026-08-28 that silently bound Codex as Ryan, not Main, and
#     printed "Successfully logged in."
#   * If it does not, `add` BLOCKS waiting for a human to complete the flow -- observed
#     hanging past three minutes in a non-interactive run.
#
# Writing the stanza avoids both: it is deterministic, non-blocking, and cannot authorize
# anything. The server ends up configured and unauthenticated, which is exactly the state
# we want; authorization stays a separate deliberate step (-Login).
#
# Appending a new [table] header at EOF is always valid TOML -- the header terminates
# whatever table preceded it -- so this cannot corrupt an existing key.
foreach ($s in $servers) {
    if ($configured -contains $s.Name) {
        Write-Host "[skip] MCP server '$($s.Name)' already configured."
        continue
    }

    if (-not $PSCmdlet.ShouldProcess($configPath, "Register MCP server '$($s.Name)' -> $($s.Url)")) {
        continue
    }

    $stanza = @(
        '',
        "[mcp_servers.$($s.Name)]",
        "url = `"$($s.Url)`""
    ) -join "`r`n"

    Add-Content -LiteralPath $configPath -Value $stanza -Encoding UTF8
    Write-Host "[add]  MCP server '$($s.Name)' -> $($s.Url)" -ForegroundColor Green

    # Trust nothing: confirm Codex itself parses the file and sees the server.
    $recheck = & $codex mcp list --json
    $seen = $false
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($recheck)) {
        $seen = @(($recheck | ConvertFrom-Json) | ForEach-Object { $_.name }) -contains $s.Name
    }
    if ($seen) {
        Write-Host "[ ok ] Codex parses config.toml and sees '$($s.Name)', unauthenticated." -ForegroundColor Green
    } else {
        throw "Wrote the stanza for '$($s.Name)' but 'codex mcp list' does not show it. Inspect $configPath (restore from the .bak- file taken above if needed)."
    }
}

# --- OAuth ----------------------------------------------------------------------
if ($Login) {
    Write-Host ''
    Write-Warning 'OAuth opens your DEFAULT browser.'
    Write-Warning 'If it is signed in to Notion as ryan@, Codex is authorized as RYAN, not Main --'
    Write-Warning 'silently, and it looks like it succeeded.'
    Write-Warning 'An incognito window does NOT help: Codex opens the DEFAULT browser, so incognito'
    Write-Warning 'only helps if incognito IS your default. Sign the default browser in as main@,'
    Write-Warning 'or sign it out of ryan@, before continuing.'
    Write-Host ''
    foreach ($s in $servers) {
        if ($PSCmdlet.ShouldProcess($s.Name, 'codex mcp login')) {
            & $codex mcp login $s.Name
        }
    }
} else {
    Write-Host ''
    Write-Host 'Authorization not attempted (no -Login).' -ForegroundColor Yellow
    Write-Host 'Next, in THIS order:'
    Write-Host '  1. Sign your DEFAULT browser in to Notion as main@wolfstrategyllc.com'
    Write-Host '     (or sign it out of ryan@). Incognito does not help - Codex opens the default.'
    Write-Host '  2. Run:  .\scripts\Install-CodexMcp.ps1 -Login'
    Write-Host '  3. Run:  .\scripts\Verify-CodexSetup.ps1     (proves the bound identity is Main)'
}

Write-Host ''
& $codex mcp list
