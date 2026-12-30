# setup-user-agents.ps1 -- Fan out shared skills to %USERPROFILE%\.agents\skills\ (Windows)
# Safe to re-run -- checks each skill file and skips what is already up to date.
# Platform: Windows. On macOS/Linux, use setup-user-agents.sh.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Fans out %USERPROFILE%\.aitools\skills\* into %USERPROFILE%\.agents\skills\
# (universal user-scope skills hub natively auto-loaded by Antigravity App/CLI,
# Codex, OpenCode V2, Cursor IDE/CLI, and Grok Build 2.x; NOT Claude Code),
# presence-guarded via Test-AgentsSkillsApplicable (never creates .agents\ when
# no consumer exists).
#
# Managed:
#   %USERPROFILE%\.agents\skills\<name>\** (harness skills fanned out from .aitools\skills)
# Preserved / untouched:
#   All user-created skill directories and symlinks/junctions under .agents\skills\.
#   NEVER creates .agents\rules\ or .agents\AGENTS.md (0 of 5 harnesses read
#   them globally).
#
# Usage: setup-user-agents.ps1 [-DryRun] [-Force] [-Help]

# --- BEGIN agents body (extracted by build-deploy) ---
param(
    [switch]$DryRun,
    [switch]$Force,
    [switch]$Help
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }
if ($env:AITOOLS_FORCE -eq "1") { $Force = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-user-agents"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($Help) {
    foreach ($line in (Get-Content -LiteralPath $MyInvocation.MyCommand.Path)) {
        if ($line -notmatch '^#') { break }
        if ($line -match '^# --- (BEGIN|END) ') { continue }
        [Console]::WriteLine(($line -replace '^# ?', ''))
    }
    exit 0
}
if ($args.Count -gt 0) {
    Write-AitError "agents skills" "bad arguments" "unknown option: $($args -join ' ') (see -Help)"
    exit 1
}
if ($Force) { $env:AITOOLS_FORCE = "1" }
if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# --- Presence guard: never create %USERPROFILE%\.agents\ when no consumer is installed ---
if (-not (Test-AgentsSkillsApplicable)) {
    Log "No ~/.agents/skills/ consumer directory found -- skipping (not installed)"
    Write-Summary "OK" "agents skills" "n/a (not installed)"
    exit 0
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoDir = Split-Path -Parent $scriptDir
$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$adoptRepo = ""
if ((Test-Path -LiteralPath (Join-Path $repoDir ".git")) -and
        (Test-Path -LiteralPath (Join-Path (Join-Path $repoDir "shared") "skills") -PathType Container)) {
    $adoptRepo = $repoDir
}

$harnessSkillsDir = Join-Path (Join-Path $homeDir ".aitools") "skills"
$agentsSkillsDest = Join-Path (Join-Path $homeDir ".agents") "skills"

Log "Step 1: Universal ~/.agents/skills/ fan-out ($agentsSkillsDest)"

if (-not (Test-Path -LiteralPath $harnessSkillsDir -PathType Container)) {
    Log "No harness skills at $harnessSkillsDir (deploy-harness has not run) -- skipping"
    Write-Summary "OK" "agents skills" "n/a (no harness skills)"
} else {
    Invoke-HarnessSkillsFanout -ToolName "agents skills" -DestDir $agentsSkillsDest -AitoolsRepo $adoptRepo -Dotprofile ""
}
# --- END agents body (extracted by build-deploy) ---

# --- BEGIN exit (extracted by build-deploy) ---
if ($errors -gt 0) {
    Log "FAILED with $errors error(s). See log: $logFile" "error"
    exit 1
} elseif ($warnings -gt 0) {
    Log "COMPLETED with $warnings warning(s)" "warn"
    exit 0
} else {
    Log "COMPLETED successfully" "ok"
    exit 0
}
# --- END exit (extracted by build-deploy) ---
