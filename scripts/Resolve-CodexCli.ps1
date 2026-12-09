<#
.SYNOPSIS
    Resolve THE Codex CLI on this machine -- one source, in a fixed order.

.DESCRIPTION
    One CLI per box (#106). A box that carries several Codex CLIs runs whichever one some PATH
    order or directory listing happens to pick: on 2026-12-09 MENTAT's shim resolved a stale
    `0.167.0-alpha.3.2` under %LOCALAPPDATA%, npm had `0.154.0`, and the desktop app's own
    package carried `0.174.0-alpha.17`. Scripted reviews ran the stale alpha and nothing said so.

    Resolution order -- the FIRST hit wins, and nothing else is consulted:
      1. The stable standalone CLI: the npm global install of @openai/codex,
         %APPDATA%\npm\codex.cmd (npm's default global prefix on Windows).
      2. $env:CODEX_CLI_PATH, which the Codex app sets for its own child processes -- the
         app's bundled CLI, named by the app itself.
      3. The Codex app's bundled codex.exe: <InstallLocation>\app\resources\codex.exe of the
         `OpenAI.Codex` MSIX package (Get-AppxPackage; C:\Program Files\WindowsApps cannot be
         listed by a normal user, so the package is asked, never the directory).

    The standalone CLI comes first because it is the channel the Admin chooses and updates on
    purpose. The app updates on its own schedule and has shipped alpha builds, so it is the
    fallback, not the source. The legacy %LOCALAPPDATA%\OpenAI\Codex\bin\<hash>\codex.exe
    builds are no longer consulted at all: that is where the stale alpha lived.

    Install-CodexShims.ps1 writes `codex` shims that resolve in this same order at call time,
    so `codex` at a prompt and this script name the same CLI. Verify-CodexSetup.ps1 then FAILS
    if that CLI is a pre-release or below the recorded minimum.

.PARAMETER Quiet
    Emit only the resolved path, with no diagnostic output. For use in `$(...)`.

.PARAMETER StandalonePath
    Where the standalone CLI lives. Default %APPDATA%\npm\codex.cmd. A parameter so the order
    can be proved against a temp directory (Test-Scripts.ps1) without touching this box.

.PARAMETER AppPackageName
    The desktop app's MSIX package name. Default OpenAI.Codex. A parameter for the same reason.

.OUTPUTS
    System.String -- the full path to the CLI. Throws if none is found.

.EXAMPLE
    $codex = & .\scripts\Resolve-CodexCli.ps1 -Quiet
    & $codex mcp list
#>
[CmdletBinding()]
param(
    [switch] $Quiet,
    [string] $StandalonePath = (Join-Path $env:APPDATA 'npm\codex.cmd'),
    [string] $AppPackageName = 'OpenAI.Codex'
)

$ErrorActionPreference = 'Stop'

function Write-Note([string] $Message) {
    if (-not $Quiet) { Write-Verbose $Message -Verbose }
}

# 1. The stable standalone CLI.
if (-not [string]::IsNullOrWhiteSpace($StandalonePath) -and (Test-Path -LiteralPath $StandalonePath -PathType Leaf)) {
    Write-Note "Resolved the standalone CLI: $StandalonePath"
    return $StandalonePath
}

# 2. The app names its own bundled CLI for its child processes.
if (-not [string]::IsNullOrWhiteSpace($env:CODEX_CLI_PATH) -and (Test-Path -LiteralPath $env:CODEX_CLI_PATH -PathType Leaf)) {
    Write-Note "Resolved from `$env:CODEX_CLI_PATH: $env:CODEX_CLI_PATH"
    return $env:CODEX_CLI_PATH
}

# 3. The app's bundled CLI, found through its package. Get-AppxPackage exists on every Windows
# 10/11 PowerShell 5.1 and pwsh 7; the try covers a host where the Appx module will not load.
$pkgs = @()
try {
    $pkgs = @(Get-AppxPackage -Name $AppPackageName -ErrorAction Stop | Sort-Object -Property Version -Descending)
} catch {
    Write-Note "Get-AppxPackage unavailable: $($_.Exception.Message)"
}
foreach ($p in $pkgs) {
    $bundled = Join-Path $p.InstallLocation 'app\resources\codex.exe'
    if (Test-Path -LiteralPath $bundled -PathType Leaf) {
        Write-Note "Resolved the app's bundled CLI ($AppPackageName $($p.Version)): $bundled"
        return $bundled
    }
}

throw "Codex CLI not found. Looked for the standalone CLI at '$StandalonePath', in `$env:CODEX_CLI_PATH, and in the '$AppPackageName' app package. Install the stable CLI: npm install -g @openai/codex@latest (docs/01-install-and-paths.md)."
