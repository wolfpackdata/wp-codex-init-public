<#
.SYNOPSIS
    Resolve the Codex CLI executable path on this machine.

.DESCRIPTION
    The Codex desktop app installs its CLI under a *hash-versioned* directory:

        %LOCALAPPDATA%\OpenAI\Codex\bin\<build-hash>\codex.exe

    That hash changes on every Codex update, and the directory is NOT added to PATH.
    Any script, hook, or loop that hardcodes the path silently breaks on the next update
    -- which is the single most common way a Codex automation rots. Always resolve.

    Resolution order:
      1. `codex` already on PATH (a shim, or a global npm/bun install).
      2. Newest build under %LOCALAPPDATA%\OpenAI\Codex\bin\*\codex.exe.
      3. $env:CODEX_CLI_PATH, which the Codex app sets for its own child processes.

.PARAMETER Quiet
    Emit only the resolved path, with no diagnostic output. For use in `$(...)`.

.OUTPUTS
    System.String -- the full path to codex.exe. Throws if none is found.

.EXAMPLE
    $codex = & .\scripts\Resolve-CodexCli.ps1 -Quiet
    & $codex mcp list
#>
[CmdletBinding()]
param(
    [switch] $Quiet
)

$ErrorActionPreference = 'Stop'

function Write-Note([string] $Message) {
    if (-not $Quiet) { Write-Verbose $Message -Verbose }
}

# 1. Already on PATH?
#
# Must take the FIRST match, not the collection. Once Install-CodexShims.ps1 places both
# `codex.cmd` and an extensionless POSIX `codex` in the same directory, PowerShell counts
# BOTH as Applications and Get-Command returns two objects -- and `.Source` on that array
# yields the two paths joined by a space, which is not a path and fails at the call site
# with a baffling "term is not recognized" naming a doubled path.
#
# Index 0 is correct rather than arbitrary: Get-Command returns matches in PATHEXT order,
# so a real .exe or .cmd is preferred over the extensionless shell shim.
$onPath = @(Get-Command -Name 'codex' -CommandType Application -ErrorAction SilentlyContinue)
if ($onPath.Count -gt 0) {
    $picked = $onPath[0].Source
    if ($onPath.Count -gt 1) {
        Write-Note "PATH has $($onPath.Count) 'codex' entries; using $picked"
    }
    Write-Note "Resolved from PATH: $picked"
    return $picked
}

# 2. Newest hash-versioned build under LOCALAPPDATA.
$binRoot = Join-Path $env:LOCALAPPDATA 'OpenAI\Codex\bin'
if (Test-Path -LiteralPath $binRoot) {
    $candidates = Get-ChildItem -LiteralPath $binRoot -Filter 'codex.exe' -Recurse -File -ErrorAction SilentlyContinue |
        Sort-Object -Property LastWriteTime -Descending
    if ($candidates.Count -gt 0) {
        $picked = $candidates[0]
        if ($candidates.Count -gt 1) {
            Write-Note "Found $($candidates.Count) builds; using newest ($($picked.LastWriteTime))."
        }
        Write-Note "Resolved from install root: $($picked.FullName)"
        return $picked.FullName
    }
}

# 3. The app exports this for its own child processes.
if (-not [string]::IsNullOrWhiteSpace($env:CODEX_CLI_PATH)) {
    if (Test-Path -LiteralPath $env:CODEX_CLI_PATH) {
        Write-Note "Resolved from `$env:CODEX_CLI_PATH."
        return $env:CODEX_CLI_PATH
    }
}

throw "Codex CLI not found. Looked on PATH, under '$binRoot', and in `$env:CODEX_CLI_PATH. Install the Codex desktop app, or run 'npm i -g @openai/codex'."
