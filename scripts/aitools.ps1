# aitools.ps1 -- pull latest aitools scaffolding and manage dev tools
# Installed to ~/.local/bin/ by scripts/aitools-install.ps1
# Native PowerShell CLI -- Windows counterpart to scripts/aitools (bash).

param(
    [Parameter(Position = 0)]
    [string]$Command = "",
    [switch]$Version,
    [Alias("h")]
    [switch]$Help,
    [switch]$Patch,
    [switch]$DryRun,
    [switch]$Force,
    [string[]]$AddMcp,
    [switch]$SkipGhAuth,
    [string]$ReposPath,
    [switch]$SkipDriveDetection,
    [string]$Alias,
    [Parameter(ValueFromRemainingArguments)]
    [string[]]$Remaining
)

$AITOOLS_INSTALLED_VERSION = "dev"

# --- OS guard ---
# It runs before the library loads (the library is found through repoPath below),
# so it prints the structured line itself, to stderr (logging.md 8.1; the pattern
# of relay-outbound-prompt.ps1)
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("[" + [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) + "] [aitools] [error] This script is for Windows. On macOS/Linux, use the bash 'aitools' command instead.")
    exit 1
}

# --- PS 5.1 compat: --flag arrives as positional $Command since PS 5.1 doesn't support -- prefix ---
if ($Command -eq "--addmcp" -or $Command -eq "-addmcp") {
    $AddMcp = $Remaining
    $script:AddMcpGiven = $true
    $Remaining = @()
    $Command = ""
}
if ($Command -eq "--version" -or $Command -eq "-v") {
    $Version = $true
    $Command = ""
}
if ($Command -eq "--help" -or $Command -eq "-h") {
    $Help = $true
    $Command = ""
}
if ($Command -eq "--dry-run" -or $Command -eq "-dry-run") {
    $DryRun = [switch]::Present
    $Command = ""
}
if ($Command -eq "--force" -or $Command -eq "-force") {
    $Force = [switch]::Present
    $Command = ""
}
# A flag given first in a native call (`aitools --force install`) took the place of
# the command above. Read on: more leading --dry-run / --force, an --addmcp list,
# or the command
while (-not $Command -and -not $AddMcp -and $Remaining -and @($Remaining).Count -gt 0) {
    $first = @($Remaining)[0]
    if ($first -eq "--dry-run" -or $first -eq "-dry-run") { $DryRun = [switch]::Present }
    elseif ($first -eq "--force" -or $first -eq "-force") { $Force = [switch]::Present }
    elseif ($first -eq "--addmcp" -or $first -eq "-addmcp") {
        $AddMcp = @($Remaining | Select-Object -Skip 1)
        $script:AddMcpGiven = $true
        $Remaining = @()
        break
    } elseif ($first -in @("install", "gitpull", "mcp", "user", "sessions", "dashboard")) {
        $Command = $first
    } else { break }
    $Remaining = @($Remaining | Select-Object -Skip 1)
}
# Also check Remaining for --dry-run / --force (may come after a command); not for
# dashboard, whose arguments go to aitools-dashboard.ps1 unchanged (as in bash)
if ($Command -ne "dashboard" -and $Remaining -and $Remaining -contains "--dry-run") {
    $DryRun = [switch]::Present
    $Remaining = @($Remaining | Where-Object { $_ -ne "--dry-run" })
}
if ($Command -ne "dashboard" -and $Remaining -and $Remaining -contains "--force") {
    $Force = [switch]::Present
    $Remaining = @($Remaining | Where-Object { $_ -ne "--force" })
}
# Under pwsh -File a list arrives as one string: the bash entry point forwards
# `--addmcp a b` on Windows as -AddMcp "a,b" (scripts/aitools, aitools_ps1_args).
# Split on commas and drop empty names (an empty list is reported below).
if ($null -ne $AddMcp) {
    $AddMcp = @($AddMcp | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# ---------------------------------------------------------------------------
# Bootstrap helper -- needed to find aitools-lib.ps1 (repoPath in config.json).
# Everything else (logging, Write-Summary, ...) comes from the lib, which is
# dot-sourced as soon as repoPath is known (see "Load aitools-lib" below).
# ---------------------------------------------------------------------------

function Read-ConfigKey {
    param([string]$File, [string]$Key)
    if (-not (Test-Path $File)) { return $null }
    $content = Get-Content $File -Raw -ErrorAction SilentlyContinue
    if (-not $content) { return $null }
    # Remove UTF-8 BOM if present
    $content = $content -replace '^\xEF\xBB\xBF', ''
    if ($content -match "`"$Key`"\s*:\s*`"([^`"]*)`"") {
        return $Matches[1] -replace '\\\\', '\'
    }
    return $null
}


# Check profile.json for issues and optionally prompt for fixes.
# Usage: Invoke-ProfileCheck -Mode "warn" or "interactive"
# Requires: node, $repoPath, $configFile
function Invoke-ProfileCheck {
    param([string]$Mode = "warn")
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) { return }
    if (-not (Test-Path $repoPath)) { return }

    $checkScript = Join-Path $repoPath "scripts\profile-check.js"
    if (-not (Test-Path $checkScript)) { return }

    try {
        $resultJson = node $checkScript --config $configFile 2>$null
    } catch { return }
    if (-not $resultJson) { return }

    try {
        $result = $resultJson | ConvertFrom-Json
    } catch { return }

    switch ($result.status) {
        "ok" { return }
        "unconfigured" { return }
        "error" {
            $msg = if ($result.issues -and $result.issues.Count -gt 0) { $result.issues[0].message } else { "profile.json has issues" }
            Write-AitWarn "profile.json" $msg
        }
        "warn" {
            # One warning per issue, then one ACTION
            foreach ($issue in $result.issues) {
                if ($issue.message) { Write-AitWarn "profile.json" $issue.message }
            }
            Write-Summary "ACTION" "" "Run: aitools user init (fixes profile.json)"
        }
        "migrate" {
            Write-AitAction "profile.json" "profile.json is v1 (legacy) -- migrate it to v2: aitools user init" "Run: aitools user init (migrates profile.json to v2)"
            if ($Mode -eq "interactive" -and (Test-UiCanAsk)) {
                $answer = Read-MenuChoice -Valid @("y", "yes", "n", "no") -Default "n" -DefaultDesc "no" -Context "profile migrate" -Prompt "Migrate profile.json to v2 now? [y/n]: "
                if ($answer -in @("y", "yes") -and $result.profilePath) {
                    $null = Invoke-UiV1Migrate (Split-Path $result.profilePath -Parent)
                }
            }
        }
    }
}

# Version string from a git repo using tag-based scheme.
# v0.14.0              -> 0.14.0       (on tag exactly)
# v0.14.0-5-gabcdef    -> 0.14.0+5    (5 commits ahead of tag)
# The +N suffix indicates unreleased commits; it is never a real version.
function Get-RepoVersion {
    param([string]$RepoPath)
    try {
        $desc = git -C $RepoPath describe --tags --match "v*" 2>$null
        if ($desc) {
            $base = $desc.TrimStart("v")
            if ($base -match '^(.+)-(\d+)-g[0-9a-f]+$') {
                $tagPart = $Matches[1]       # 0.14.0
                $commits = $Matches[2]       # 5
                return "${tagPart}+${commits}"
            } else {
                return $base                 # 0.14.0
            }
        }
        # No tags -- fallback
        $log = git -C $RepoPath log -1 --format='%cd (%h)' --date=short 2>$null
        if ($log) { return $log } else { return "unknown" }
    } catch { return "unknown" }
}

# Console input mode guard (Windows): Save-ConsoleInputMode / Restore-ConsoleInputMode
# (used around build-deploy in Step 2) live in scripts/aitools-lib.ps1, next to
# Read-ConsoleChoice, on the one shared type AitConsoleInput; the lib is dot-sourced
# below, before Step 2.

# Invoke-DeployAbort SCRIPT -- deploy-harness exited 2: the user chose [x]abort at a
# review menu (D-TS13; abort ends the whole run, T-Q3). The relay
# (-AbortAsWarning) recorded the one warning, "harness files" "aborted by user";
# this only logs it. The remaining deploy steps are not run; the caller shows the
# summary and exits 2. Parity: deploy_abort in scripts/aitools.
function Invoke-DeployAbort([string]$AbortedScript) {
    # Not $ScriptName: it would hide the lib's $scriptName, the [script] field Log writes
    $script:deployAborted = $true
    Log "${AbortedScript}: aborted by user at a review menu -- remaining deploy steps not run"
}

# Deploy all config scripts from the repo's scripts/ directory. Each script is
# checked with ParseFile and run in-process and relayed with its tool name
# (Invoke-ChildRelayed): its lines reach the console and deploy.jsonl, the review
# menus read and write the console directly, and a failed script (exit code or
# throw) is one error of this run, recorded by the relay only when the script
# recorded none (reference/logging.md 8.3). deploy-harness runs first with
# -AbortAsWarning: its [x]abort is one warning and stops the run. Returns the
# number of failed scripts. Parity: deploy_configs in scripts/aitools.
function Deploy-Configs {
    param([string]$ScriptDir)
    # deploy-harness first: it fills .aitools and runs the config writer
    # (setup-user-config) itself, so the writer is not in this list (once per run).
    # Unified Phase E order (Issue #236 H5): matches aitools-install Step 24
    # (setup-user-cursor runs before setup-cursor-ide-mcp so `agent` exists).
    $deployScripts = @("deploy-harness.ps1", "setup-user-claude.ps1", "setup-user-cursor.ps1", "setup-user-antigravity.ps1", "setup-user-mcp.ps1", "setup-cursor-ide-mcp.ps1", "setup-user-skills.ps1", "setup-user-settings.ps1", "setup-user-hooks.ps1")
    $errors = 0
    $script:deployAborted = $false   # the caller reads it (Invoke-DeployAbort sets it)
    $env:AITOOLS_DEPLOY = "1"
    if ($DryRun) { $env:AITOOLS_DRY_RUN = "1" }
    if ($Force) { $env:AITOOLS_FORCE = "1" }
    foreach ($script in $deployScripts) {
        $scriptPath = Join-Path $ScriptDir $script
        # The tool name the script records under (the tool name table,
        # reference/script-standards-detail.md), the relay's summary tool; a script
        # that records under several tools gets the first (A6 Q7). Parity:
        # deploy_configs in scripts/aitools.
        $tool = switch ($script -replace '\.ps1$', '') {
            "deploy-harness"       { "harness files"; break }
            "setup-user-claude"    { "claude.md"; break }
            "setup-user-mcp"       { "claude mcp"; break }
            "setup-user-skills"    { "skills"; break }
            "setup-cursor-ide-mcp" { "cursor ide mcp"; break }
            "setup-user-cursor"      { "cursor cli"; break }
            "setup-user-antigravity" { "antigravity plugin"; break }
            "setup-user-settings"    { "claude settings"; break }
            "setup-user-hooks"     { "claude hooks"; break }
            default                { $script -replace '\.ps1$', '' }
        }
        if (Test-Path $scriptPath) {
            # Validate PS1 syntax before executing: the first parse error is the
            # reason, every one a detail line
            $parseErrors = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile(
                $scriptPath, [ref]$null, [ref]$parseErrors)
            if ($parseErrors.Count -gt 0) {
                foreach ($err in $parseErrors) {
                    LogDetail "$script parse: line $($err.Extent.StartLineNumber): $($err.Message)"
                }
                $first = $parseErrors[0]
                Write-AitError $tool "$script parse check failed -- skipped" "line $($first.Extent.StartLineNumber): $($first.Message)"
                $errors++
                continue
            }
            if ($script -eq "deploy-harness.ps1") {
                $childRc = Invoke-ChildRelayed $script $scriptPath @{} $tool -AbortAsWarning
                if ($childRc -ne 0 -and $script:AitLibChildRc -eq 2) {
                    Invoke-DeployAbort $script
                    break
                }
            } else {
                $childRc = Invoke-ChildRelayed $script $scriptPath @{} $tool
            }
            # Counted (and, when needed, recorded) by the relay: one error of this run
            if ($childRc -ne 0) { $errors++ }
        } else {
            Write-AitWarn $tool "$script not found -- skipped"
        }
        # Show cloud MCP status after setup-user-mcp
        if ($script -eq "setup-user-mcp.ps1") {
            Show-CloudMcp -Context "install"
        }
    }

    # [x]abort in deploy-harness: the run stops here (the caller exits 2)
    if ($script:deployAborted) {
        if (Test-Path Env:\AITOOLS_DEPLOY) { Remove-Item Env:\AITOOLS_DEPLOY }
        if (Test-Path Env:\AITOOLS_DRY_RUN) { Remove-Item Env:\AITOOLS_DRY_RUN }
        if (Test-Path Env:\AITOOLS_FORCE) { Remove-Item Env:\AITOOLS_FORCE }
        return $errors
    }

    # Best-effort: mirror relay.md into ~/.cursor/AGENTS.md (same as scripts/aitools bash).
    Sync-RelayToCursorAgents -ScriptDir $ScriptDir

    Remove-Item Env:\AITOOLS_DEPLOY -ErrorAction SilentlyContinue
    Remove-Item Env:\AITOOLS_DRY_RUN -ErrorAction SilentlyContinue
    Remove-Item Env:\AITOOLS_FORCE -ErrorAction SilentlyContinue
    return $errors
}

# Mirror .aitools/channel/relay.md into user Cursor AGENTS.md (non-fatal) through
# the library's Invoke-RelaySync, which logs the sync's output as detail lines and
# records a failure as one "relay sync" warning, with its reason. Parity with
# scripts/aitools deploy_configs tail + aitools-install.ps1 Step 25.
function Sync-RelayToCursorAgents {
    param([string]$ScriptDir)
    $syncPy = Join-Path $ScriptDir "sync-relay-to-cursor-agents.py"
    if (-not (Test-Path $syncPy)) {
        Write-AitWarn "relay sync" "sync-relay-to-cursor-agents.py not found -- sync skipped"
        return
    }
    if (-not $DryRun) { $env:AITOOLS_SYNC_DEPLOY_LOG = "1" }
    $target = Join-Path $env:USERPROFILE ".cursor\AGENTS.md"
    $syncArgs = @($syncPy, "--target", $target)
    if ($DryRun) { $syncArgs += "--dry-run" }
    $exitCode = -1
    try {
        $syncPyExe = Get-HarnessPython
        if ($syncPyExe) {
            $exitCode = Invoke-RelaySync $syncPyExe $syncArgs
        } elseif (Get-Command py -ErrorAction SilentlyContinue) {
            $pyArgs = @("-3") + $syncArgs
            $exitCode = Invoke-RelaySync "py" $pyArgs
        } else {
            Write-AitWarn "relay sync" "Python not found -- relay -> AGENTS.md sync skipped"
        }
        if ($exitCode -eq 0 -and $DryRun) { LogOk "relay -> AGENTS.md sync (dry-run)" }
    } catch {
        Write-AitWarn "relay sync" "relay -> AGENTS.md sync failed: $($_.Exception.Message -replace '\s*\r?\n\s*', ' ')"
    }
    Remove-Item Env:\AITOOLS_SYNC_DEPLOY_LOG -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
# MCP server registry
# ---------------------------------------------------------------------------

function Get-McpServerUrl {
    param([string]$Name)
    switch ($Name) {
        "vercel"  { return "https://mcp.vercel.com" }
        "webflow" { return "https://mcp.webflow.com/mcp" }
        default   { return "" }
    }
}

# Display cloud MCP servers from claude.ai configuration.
# Usage: Show-CloudMcp -Context "mcp" or "install"
#   mcp: `aitools mcp` (plain console lines); install: the deploy sequence (one
#   info log line per server, through the library, under this script's name)
# Silent no-op if claude CLI unavailable or no cloud servers found.
# Parity: show_cloud_mcp in scripts/aitools.
function Show-CloudMcp {
    param(
        [string]$Context = "mcp"
    )
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { return }

    $savedClaudeCode = $env:CLAUDECODE
    Remove-Item Env:\CLAUDECODE -ErrorAction SilentlyContinue

    try {
        $savedEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $raw = claude mcp list 2>$null
        [Console]::OutputEncoding = $savedEncoding
    } catch {
        $raw = $null
    }

    if ($savedClaudeCode) {
        $env:CLAUDECODE = $savedClaudeCode
    }

    if (-not $raw) { return }

    $entries = @()
    foreach ($line in $raw) {
        $clean = $line -replace '\e\[[0-9;]*m', ''
        if ($clean -match '^claude\.ai\s+(.+?):\s+.+\s+-\s+(.+)$') {
            $name = $Matches[1].Trim()
            $status = $Matches[2].Trim()
            $entries += [PSCustomObject]@{ Name = $name; Status = $status }
        }
    }

    if ($entries.Count -eq 0) { return }

    if ($Context -eq "install") {
        # Deploy sequence: info lines through the library (also in deploy.log)
        Log "Cloud MCP servers (configured at claude.ai):"
        foreach ($entry in $entries) {
            if ($entry.Name.Length -lt 24) {
                $pad = " " * (24 - $entry.Name.Length)
            } else {
                $pad = " "
            }
            Log "  $($entry.Name)$pad$($entry.Status)"
        }
    } else {
        Write-Host ""
        Write-Host "Cloud (claude.ai):"
        foreach ($entry in $entries) {
            if ($entry.Name.Length -lt 24) {
                $pad = " " * (24 - $entry.Name.Length)
            } else {
                $pad = " "
            }
            Write-Host "  $($entry.Name)$pad$($entry.Status)"
        }
    }
}

# ---------------------------------------------------------------------------
# Usage / flags
# ---------------------------------------------------------------------------

function Show-Usage {
    @"
Usage: aitools [COMMAND] [OPTIONS]

Commands:
  (none)               Sync configs: pull + rebuild + deploy all configurations
                       (deploy includes relay -> ~/.cursor/AGENTS.md when Python is available)
  gitpull [--patch]    Update source: pull + rebuild + deploy + changelog + version tag
                       --patch: bump patch (v0.14.0 -> v0.14.1) instead of minor
  install              Full setup: pull + rebuild + install tools + deploy configs
                       (install Step 25 / deploy: relay -> Cursor AGENTS.md mirror)
  mcp                  Show MCP server status for current project
  user init            Set up user repo, register this machine's profile, configure session archiving hook
  user init --alias A  Same, registering this machine as profile A without a prompt
  sessions list [proj] List archived sessions (optionally filter by project)
  sessions archive ID  Manually archive a session by ID (full or prefix)
  sessions move F proj Refile an archived session under a different project
  dashboard            Start the live mission control dashboard server
                       --stop: stop the server  --status: show server status
                       --snapshot: generate static HTML  --background: for hooks

Options:
  --addmcp <name...>   Enable MCP server(s) for current project (vercel, webflow)
  --dry-run            Preview what would change without writing any files
  --force              No prompts: managed files take the source version (backups
                       kept); with install, also skips gh login and path prompts
  --version, -v        Show installed and repo version
  --help, -h           Show this help

Install flags (passed through to installer):
  --skip-gh-auth       Skip GitHub CLI authentication
  --repos-path PATH    Set repos directory without prompting
  --skip-drive-detection  Skip Google Drive auto-detection
"@
}

if ($Help) {
    Show-Usage
    exit 0
}

# Handle positional command
$doInstall = $Command -eq "install"
$doGitpull = $Command -eq "gitpull"
$doMcpStatus = $Command -eq "mcp"
$doUser = $Command -eq "user"
$doSessions = $Command -eq "sessions"
$doDashboard = $Command -eq "dashboard"

# --patch flag for gitpull (may come via -Patch switch or positional $Remaining)
$gitpullPatch = $false
if ($doGitpull) {
    if ($Patch) { $gitpullPatch = $true }
    if ($Remaining -and $Remaining -contains "--patch") {
        $gitpullPatch = $true
        $Remaining = @($Remaining | Where-Object { $_ -ne "--patch" })
    }
}

# aitools user init --alias <alias> / -Alias <alias>: register this machine without a
# prompt (P-Q12). PowerShell binds --alias to -Alias itself under pwsh -File
# (Review3 #82 minor 7: the former scan of $Remaining for --alias never ran).
$script:UserAlias = $Alias

# Extract subcommand and remaining args for user/sessions
$subCmd = ""
$subArgs = @()
if ($doUser -or $doSessions) {
    if ($Remaining -and $Remaining.Count -gt 0) {
        $subCmd = $Remaining[0]
        if ($Remaining.Count -gt 1) {
            $subArgs = $Remaining[1..($Remaining.Count - 1)]
        }
    }
}

# Warnings and notes found before the lib is loaded (it holds the logging); logged right after.
$preLibWarnings = @()
$preLibNotes = @()

# ---------------------------------------------------------------------------
# Migrate config directory: ~\.config\ai-tooling\ -> ~\.aitools\
# ---------------------------------------------------------------------------

$oldConfigDir = Join-Path $env:USERPROFILE ".config\ai-tooling"
$newConfigDir = Join-Path $env:USERPROFILE ".aitools"

if ((Test-Path $oldConfigDir) -and -not (Test-Path $newConfigDir)) {
    Move-Item -Path $oldConfigDir -Destination $newConfigDir
} elseif ((Test-Path $oldConfigDir) -and (Test-Path $newConfigDir)) {
    $preLibWarnings += "both $oldConfigDir and $newConfigDir exist -- using $newConfigDir"
}

# ---------------------------------------------------------------------------
# Resolve repo path from config
# ---------------------------------------------------------------------------

$configFile = Join-Path $env:USERPROFILE ".aitools\config.json"
$repoPath = ""

$raw = Read-ConfigKey -File $configFile -Key "repoPath"
if (-not $raw) { $raw = Read-ConfigKey -File $configFile -Key "aiToolingRepoPath" }
if ($raw) { $repoPath = $raw }
if (-not $repoPath) { $repoPath = Join-Path $env:USERPROFILE "repos\aitools" }

# Auto-migrate: aiToolingRepoPath -> repoPath (repo renamed ai-tooling -> aitools)
$oldKey = Read-ConfigKey -File $configFile -Key "aiToolingRepoPath"
if ($oldKey) {
    try {
        $cfgObj = Get-Content $configFile -Raw | ConvertFrom-Json
        if (-not $cfgObj.repoPath -and $cfgObj.aiToolingRepoPath) {
            $newVal = $cfgObj.aiToolingRepoPath -replace 'ai-tooling', 'aitools'
            $cfgObj | Add-Member -NotePropertyName "repoPath" -NotePropertyValue $newVal -Force
        }
        $cfgObj.PSObject.Properties.Remove("aiToolingRepoPath")
        $json = $cfgObj | ConvertTo-Json -Depth 10
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($configFile)
        [System.IO.File]::WriteAllText($resolved, $json + "`n", [System.Text.UTF8Encoding]::new($false))
        $preLibNotes += "Migrated config: aiToolingRepoPath -> repoPath"
        # Re-read after migration
        $repoPath = Read-ConfigKey -File $configFile -Key "repoPath"
    } catch {
        $preLibWarnings += "Config key migration failed: $_"
        # Non-fatal: continue with whatever repoPath was already resolved
    }
}

# ---------------------------------------------------------------------------
# Verify repo exists (clone fresh if missing). Runs before the lib is loaded --
# the lib lives in the repo -- so status goes to the console directly and the
# event is logged as a warning once the lib is up.
# ---------------------------------------------------------------------------

if (-not (Test-Path (Join-Path $repoPath ".git")) -and -not $Version) {
    Write-Host "aitools: repo not found at $repoPath -- cloning fresh..."
    $reposDir = Split-Path $repoPath -Parent
    if (-not (Test-Path $reposDir)) { New-Item -ItemType Directory -Path $reposDir -Force | Out-Null }
    git clone https://github.com/nobul-tech/aitools.git $repoPath
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("error: failed to clone the aitools repo to $repoPath")
        exit 1
    }
    $preLibWarnings += "Repo was not found at $repoPath -- cloned fresh"
}

# ---------------------------------------------------------------------------
# Load aitools-lib (logging, Write-Summary, ...) for every command.
# Without the repo nothing below can run; -Version still answers.
# ---------------------------------------------------------------------------

$aitoolsLib = Join-Path $repoPath "scripts" "aitools-lib.ps1"
if (-not (Test-Path $aitoolsLib)) {
    if ($Version) {
        Write-Host "aitools $AITOOLS_INSTALLED_VERSION"
        Write-Host "  repo: not found at $repoPath"
        exit 0
    }
    [Console]::Error.WriteLine("error: aitools-lib.ps1 not found at $aitoolsLib -- check repoPath in $configFile")
    exit 1
}
. $aitoolsLib
$aitoolsJson = Join-Path $repoPath "scripts" "aitools-json.ps1"
if (Test-Path $aitoolsJson) { . $aitoolsJson }
Initialize-Logging "aitools"
foreach ($note in $preLibNotes) { Log $note }
foreach ($w in $preLibWarnings) { LogWarn $w }
# --alias / -Alias with a value that is an option-like word (audit A-15; same text as
# bash), e.g. "-x". A missing value -- "--alias" last, or followed by one of this
# script's own switches such as --force -- is a parameter-binding error that pwsh
# reports under -File before this script runs (review B m-1), so it never gets here.
if ($script:UserAlias -and $script:UserAlias.StartsWith("-")) {
    LogError "--alias needs a value (aitools user init --alias <name>)"
    exit 1
}

# Reject unknown commands (typos like "installs", "mcpp", etc.)
$knownCommands = @("install", "gitpull", "mcp", "user", "sessions", "dashboard", "")
if ($Command -and $Command -notin $knownCommands) {
    LogError "unknown command '$Command'"
    Write-Host "Run 'aitools --help' for usage."
    exit 1
}

# Reject unknown arguments when not installing (typos like "--forse"; bash parity,
# scripts/aitools): only install, user, sessions and dashboard take more arguments,
# and the installer flags belong to install. Without this an unknown flag ran the sync.
$unknownArg = ""
if (-not $doInstall) {
    if ($SkipGhAuth) { $unknownArg = "--skip-gh-auth" }
    elseif ($PSBoundParameters.ContainsKey('ReposPath')) { $unknownArg = "--repos-path" }
    elseif ($SkipDriveDetection) { $unknownArg = "--skip-drive-detection" }
    elseif (-not ($doUser -or $doSessions -or $doDashboard) -and $Remaining -and @($Remaining).Count -gt 0) { $unknownArg = @($Remaining)[0] }
}
if ($unknownArg) {
    LogError "unknown argument '$unknownArg'"
    Write-Host "Run 'aitools --help' for usage."
    exit 1
}

# Reject --addmcp with no server names
if (($PSBoundParameters.ContainsKey('AddMcp') -or $script:AddMcpGiven) -and @($AddMcp | Where-Object { $_ }).Count -eq 0) {
    LogError "--addmcp requires at least one server name (vercel, webflow)"
    exit 1
}

# ---------------------------------------------------------------------------
# --version
# ---------------------------------------------------------------------------

if ($Version) {
    Write-Host "aitools $AITOOLS_INSTALLED_VERSION"
    if (Test-Path (Join-Path $repoPath ".git")) {
        Write-Host "  repo: $(Get-RepoVersion $repoPath) @ $repoPath"
    }
    exit 0
}

# ---------------------------------------------------------------------------
# mcp -- show MCP server status
# ---------------------------------------------------------------------------

if ($doMcpStatus) {
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        LogError "node required for mcp status"
        exit 1
    }

    node -e @'
const fs = require("fs");
const path = require("path");
const os = require("os");

const home = os.homedir();
const cwd = process.cwd();

function readJson(f) {
    try { return JSON.parse(fs.readFileSync(f, "utf8")); } catch { return null; }
}

// --- Claude Code ---
const claudeJson = readJson(path.join(home, ".claude.json"));
const claudeSettings = readJson(path.join(home, ".claude", "settings.json"));
const projectSettings = readJson(path.join(cwd, ".claude", "settings.json"));
const projectLocalSettings = readJson(path.join(cwd, ".claude", "settings.local.json"));

const claudeDeny = claudeSettings?.permissions?.deny || [];
const projectAllow = [
    ...(projectSettings?.permissions?.allow || []),
    ...(projectLocalSettings?.permissions?.allow || []),
];

console.log("MCP Server Status (" + cwd + ")\n");

if (claudeJson?.mcpServers) {
    console.log("Claude Code:");
    const servers = claudeJson.mcpServers;
    for (const [name, cfg] of Object.entries(servers)) {
        const transport = cfg.type === "http" || cfg.url ? "http" : "stdio";
        const denyPattern = "MCP(" + name + ")";
        const denied = claudeDeny.includes(denyPattern);
        const allowed = projectAllow.includes(denyPattern);
        const status = denied && !allowed ? "disabled" : "enabled";
        const pad = name.length < 16 ? " ".repeat(16 - name.length) : " ";
        console.log("  " + name + pad + status.padEnd(10) + "(user)   " + transport);
    }

    // Show project overrides if any
    const overrides = [];
    for (const rule of projectAllow) {
        const match = rule.match(/^MCP\((.+)\)$/);
        if (match) {
            const source = projectLocalSettings?.permissions?.allow?.includes(rule)
                ? ".claude/settings.local.json"
                : ".claude/settings.json";
            overrides.push({ name: match[1], source });
        }
    }
    if (overrides.length > 0) {
        console.log("  Project overrides:");
        for (const o of overrides) {
            const pad = o.name.length < 16 ? " ".repeat(16 - o.name.length) : " ";
            console.log("    " + o.name + pad + "enabled   (" + o.source + ")");
        }
    }
} else {
    console.log("Claude Code: no user-level MCP config found (~/.claude.json)");
}

console.log("");

// --- Cursor ---
const cursorJson = readJson(path.join(home, ".cursor", "mcp.json"));
const projectCursorJson = readJson(path.join(cwd, ".cursor", "mcp.json"));

if (cursorJson?.mcpServers) {
    console.log("Cursor:");
    const servers = cursorJson.mcpServers;
    for (const [name, cfg] of Object.entries(servers)) {
        const transport = cfg.url ? "http" : "stdio";
        const pad = name.length < 16 ? " ".repeat(16 - name.length) : " ";
        console.log("  " + name + pad + "(user)   " + transport);
    }
    if (projectCursorJson?.mcpServers) {
        console.log("  Project overrides (.cursor/mcp.json):");
        for (const [name, cfg] of Object.entries(projectCursorJson.mcpServers)) {
            const transport = cfg.url ? "http" : "stdio";
            const pad = name.length < 16 ? " ".repeat(16 - name.length) : " ";
            console.log("    " + name + pad + "enabled   " + transport);
        }
    }
} else {
    console.log("Cursor: no user-level MCP config found (~/.cursor/mcp.json)");
}
'@
    Show-CloudMcp -Context "mcp"
    exit 0
}

# ---------------------------------------------------------------------------
# dashboard -- mission control dashboard lifecycle
# ---------------------------------------------------------------------------

if ($doDashboard) {
    # Dashboard is a standalone script that handles its own logging and summary.
    $dashboardScript = Join-Path $repoPath "scripts\aitools-dashboard.ps1"
    if (-not (Test-Path $dashboardScript)) {
        LogError "aitools-dashboard.ps1 not found at $dashboardScript"
        exit 1
    }
    # Forward all remaining args to the dashboard script with pwsh -File, which binds
    # --background to -Background, --status to -Status, and so on (the bash entry
    # point's dispatch; the dashboard-serve hook passes --background). An in-process
    # call with an array splat binds every string by position (to -Port first) and
    # fails: "Cannot convert value "--background" to type "System.Int32"".
    $dashArgs = @()
    if ($Remaining) { $dashArgs = $Remaining }
    $pwshExe = [Environment]::ProcessPath
    if (-not $pwshExe) {
        LogError "cannot find the path of this PowerShell process to run aitools-dashboard.ps1"
        exit 1
    }
    & $pwshExe -NoProfile -ExecutionPolicy Bypass -File $dashboardScript @dashArgs
    exit $LASTEXITCODE
}

# ---------------------------------------------------------------------------
# --addmcp -- enable MCP server(s) for current project
# ---------------------------------------------------------------------------

if ($AddMcp -and $AddMcp.Count -gt 0) {
    # Validate all server names first
    foreach ($name in $AddMcp) {
        $url = Get-McpServerUrl $name
        if (-not $url) {
            LogError "unknown MCP server '$name'"
            Write-Host "Supported servers: vercel, webflow"
            exit 1
        }
    }

    # Warn if cwd doesn't look like a project
    if (-not (Test-Path ".git") -and -not (Test-Path "package.json") -and -not (Test-Path "pyproject.toml")) {
        LogWarn "current directory doesn't look like a project root"
        Write-Host "  cwd: $(Get-Location)"
        Write-Host ""
    }

    foreach ($name in $AddMcp) {
        $url = Get-McpServerUrl $name
        Write-Host "Enabling $name for this project..."

        # --- Claude Code: .claude/settings.local.json (allow override) ---
        $settingsLocal = ".claude\settings.local.json"
        if (Get-Command node -ErrorAction SilentlyContinue) {
            if (-not (Test-Path ".claude")) { New-Item -ItemType Directory -Path ".claude" -Force | Out-Null }
            node -e @"
const fs = require('fs');
const f = process.argv[1];
let settings = {};
try { settings = JSON.parse(fs.readFileSync(f, 'utf8')); } catch (e) { if (e.code !== 'ENOENT') console.error('Warning: ' + f + ' is invalid JSON, starting with empty config'); }
if (!settings.permissions) settings.permissions = {};
if (!Array.isArray(settings.permissions.allow)) settings.permissions.allow = [];
const rule = 'MCP($name)';
if (!settings.permissions.allow.includes(rule)) {
    settings.permissions.allow.push(rule);
}
fs.writeFileSync(f, JSON.stringify(settings, null, 2) + '\n');

// Post-write validation
const _v = JSON.parse(fs.readFileSync(f, 'utf8'));
if (!_v.permissions) { console.error('Validation failed: missing permissions'); process.exit(1); }
"@ "$settingsLocal"
            Write-Host "  Claude Code: $name enabled in $settingsLocal"
        } else {
            Write-Host "  Claude Code: skipped (node not found)"
        }

        # --- Cursor: try agent mcp enable, fall back to project .cursor/mcp.json ---
        $cursorDone = $false
        if (Get-Command agent -ErrorAction SilentlyContinue) {
            $result = agent mcp enable $name 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  Cursor CLI: $name enabled (agent mcp enable)"
                $cursorDone = $true
            }
        }
        if (-not $cursorDone -and (Get-Command node -ErrorAction SilentlyContinue)) {
            $cursorMcp = ".cursor\mcp.json"
            if (-not (Test-Path ".cursor")) { New-Item -ItemType Directory -Path ".cursor" -Force | Out-Null }
            node -e @"
const fs = require('fs');
const f = process.argv[1];
let cfg = {};
try { cfg = JSON.parse(fs.readFileSync(f, 'utf8')); } catch (e) { if (e.code !== 'ENOENT') console.error('Warning: ' + f + ' is invalid JSON, starting with empty config'); }
if (!cfg.mcpServers) cfg.mcpServers = {};
cfg.mcpServers['$name'] = { url: '$url' };
fs.writeFileSync(f, JSON.stringify(cfg, null, 2) + '\n');
"@ "$cursorMcp"
            Write-Host "  Cursor: $name added to $cursorMcp"
        }
        if (-not $cursorDone -and -not (Get-Command node -ErrorAction SilentlyContinue)) {
            Write-Host "  Cursor: skipped (neither agent nor node found)"
        }

        Write-Host ""
    }

    Write-Host "Done. MCP servers enabled for project at $(Get-Location)"
    exit 0
}

# --- BEGIN user init ---
# ---------------------------------------------------------------------------
# aitools user init: this machine's profile (reference/user-repo.md
# "Registration"; re-key design S3-M3-Register-keydesign.md sections b, c, f, g;
# PR #86 batch 5). Machine profiles are keyed by this machine's id
# (profiles.<machine id, lower-cased>); the human-readable name is the profile's
# alias field. The native resolver (aitools-profile.ps1) decides which profile
# this machine is, writes only this machine's key (register, to a temp file that
# is validated, backed up and moved here) and re-keys alias-keyed revision 2.1
# profiles (migrate). Only profile.json is committed and pushed (N-Q2). Menus,
# prompts, summary rows and exit codes are identical in scripts/aitools
# (interactive-menus.md). Without a terminal, with -Force or AITOOLS_FORCE=1,
# nothing prompts: the default applies, or the step reports ERROR + ACTION.
# This block (BEGIN/END markers) holds every user-init function; the parity
# tests (tests/profile/test-user-init.sh) run it on macOS/Linux. Functions
# return only their declared value; console output uses [Console].
# ---------------------------------------------------------------------------

# Decision 2 (PENDING with the commander -- S3-M3Lead plan section 2 item 2; re-key
# design (b) step 4L): config.json's cached machineAlias names an alias-keyed
# profile without machine.id (resolver via=alias). $false = today's behaviour: ask
# on a terminal (that profile suggested), ERROR + ACTION without one. $true =
# claim that profile for this machine without asking. Flipping the decision is
# this one line (and AITOOLS_REGISTER_CACHED_ALIAS_SILENTLY in scripts/aitools).
$script:RegisterCachedAliasSilently = $false

# Test-UiCanAsk -- $true when user init may prompt: a console, and neither -Force
# nor AITOOLS_FORCE=1 (interactive-menus.md "Non-interactive fallback")
function Test-UiCanAsk {
    if ($Force -or $env:AITOOLS_FORCE -eq "1") { return $false }
    return (Test-InteractiveConsole)
}

# machine.shell (Review3 #82 minor 6): one stable value per platform, so the two
# Windows entry points (Git Bash aitools and aitools.ps1) do not rewrite it on
# alternate runs. Windows: pwsh, the managed shell there; scripts/aitools records
# the login shell on macOS/Linux.
$script:UiMachineShell = "pwsh"

# Write-UiLogLines PREFIX TEXT -- each non-empty line of TEXT as a detail line
function Write-UiLogLines([string]$Prefix, [string]$Text) {
    foreach ($l in ($Text -split "`r?`n")) { if ($l) { LogDetail "$Prefix$l" } }
}

# Remove-UiTmp FILE -- remove a temp file; a failure is a warning, never silent
function Remove-UiTmp([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        try { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
        catch { Write-AitWarn "machine profile" "could not remove the temporary file $Path" }
    }
}

# Invoke-UiProfile ARGS -- run the resolver through the lib runner
# (Invoke-AitLibProfile in aitools-lib.ps1: aitools-profile.ps1, in-process) and
# copy its results right after the call (the lib's result-variable contract):
# $script:UiProfOut (key<TAB>value lines; for hostname the bare value) and
# $script:UiProfRc (0 ok, 1 nothing found, 2 error -- also no resolver, a throw,
# or an exit 0/1 without result lines -- 3 refused, 4 alias in use). The
# resolver's own log lines become detail lines. AITOOLS_PROFILE_PS1 overrides the
# resolver, as for every lib caller (register and migrate then write through it).
# Returns nothing.
function Invoke-UiProfile([string[]]$Arguments) {
    # $false = no resolver: AitLibProfileRc is then 2 with an "error" line naming
    # it, which every caller reads (UiProfRc, Get-UiLines): the result check
    $null = Invoke-AitLibProfile $Arguments
    $script:UiProfOut = @($script:AitLibProfileOut); $script:UiProfRc = $script:AitLibProfileRc
}

function Get-UiTag([string]$Key) {
    foreach ($l in $script:UiProfOut) {
        $kv = $l -split "`t", 2
        if ($kv.Count -eq 2 -and $kv[0] -ceq $Key) { return $kv[1] }
    }
    return ""
}
function Get-UiLines([string]$Kind) {
    return @($script:UiProfOut | ForEach-Object { $kv = $_ -split "`t", 2; if ($kv.Count -eq 2 -and $kv[0] -ceq $Kind) { $kv[1] } })
}
function Get-UiFirstError {
    $found = @(Get-UiLines "error" | Where-Object { $_ -match '\S' })
    if ($found.Count -gt 0) { return $found[0] }
    return ""
}

# Test-UiHandled MSG -- $true when MSG is a resolver warning or error that user
# init resolves itself (it registers, claims, re-keys or refreshes the profile);
# those are logged at info, every other one at its own level (the resolver's
# library-style contract -- re-key design (j) finding 1, Review3 #82 M2)
function Test-UiHandled([string]$Msg) {
    foreach ($p in @("*keyed by alias -- run: aitools-profile migrate*", "*has no machine.id -- run: aitools user init*",
            "*has no machine.id -- left as is*", "*matched by hostname only*", "*no profile matches this machine*",
            "*profile.json has no machine profiles*", "*was registered with hostname*")) {
        if ($Msg -clike $p) { return $true }
    }
    return $false
}

# Write-UiResolverWarnings -- the last resolver call's warn lines: handled ones at
# info, every other one a warning of "machine profile" (logging.md section 7: the
# caller logs a resolver warning with Write-AitWarn <tool>)
function Write-UiResolverWarnings {
    foreach ($w in (Get-UiLines "warn")) {
        if (-not $w) { continue }
        if (Test-UiHandled $w) { Log "machine profile: $w (user init handles this)" }
        else { Write-AitWarn "machine profile" $w }
    }
}

# Write-UiPushAction DIR -- the ACTION for a commit or push the resolver reported
# as failed (its warning, recorded by Write-UiResolverWarnings, says why;
# identical ACTIONs show once in the panel)
function Write-UiPushAction([string]$Dir) {
    if ((Get-UiTag "committed") -cne "true") { Write-Summary "ACTION" "" "commit and push profile.json in $Dir" }
    elseif (@(Get-UiLines "warn" | Where-Object { $_ -like "*pull --rebase*" }).Count -gt 0) { Write-Summary "ACTION" "" "git pull --rebase, then git push in $Dir" }
    else { Write-Summary "ACTION" "" "run git push in $Dir" }
}

# Invoke-UiPush DIR -- push DIR. Without a console git may not prompt
# (GIT_TERMINAL_PROMPT=0; ssh BatchMode unless GIT_SSH_COMMAND is set). A push the
# remote rejected (it has newer commits) is told to pull --rebase first (Review3
# #82 minor 4). Returns $true pushed, $false not pushed (one Write-AitAction).
function Invoke-UiPush([string]$Dir) {
    $prevPrompt = $env:GIT_TERMINAL_PROMPT
    $prevSsh = $env:GIT_SSH_COMMAND
    $ask = Test-UiCanAsk
    try {
        if (-not $ask) {
            $env:GIT_TERMINAL_PROMPT = "0"
            if (-not $env:GIT_SSH_COMMAND) { $env:GIT_SSH_COMMAND = "ssh -o BatchMode=yes" }
        }
        $out = (& git -C $Dir push 2>&1 | Out-String)
        $rc = $LASTEXITCODE
    } finally {
        $env:GIT_TERMINAL_PROMPT = $prevPrompt
        $env:GIT_SSH_COMMAND = $prevSsh
    }
    Write-UiLogLines "git push: " $out
    if ($rc -eq 0) { return $true }
    if ($out -match 'rejected|non-fast-forward|fetch first') {
        Write-AitAction "dotprofile" "dotprofile push rejected (exit $rc): the remote has newer commits -- run git pull --rebase, then git push in $Dir" "git pull --rebase, then git push in $Dir"
    } else {
        Write-AitAction "dotprofile" "dotprofile push failed (exit $rc) -- run git push in $Dir" "run git push in $Dir"
    }
    return $false
}

# Invoke-UiCommit DIR MESSAGE FILE... -- commit only FILE... in DIR, then push
# (N-Q2). No git identity on this machine yet: commits as the profile's
# identity.git. Returns 0 committed and pushed, 1 commit failed, 2 committed but
# not pushed; each failure is one Write-AitAction.
function Invoke-UiCommit([string]$Dir, [string]$Message, [string[]]$Files) {
    $who = @()
    $curName = (& git -C $Dir config user.name 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { $curName = "" }   # unset = exit 1
    $curMail = (& git -C $Dir config user.email 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { $curMail = "" }   # unset = exit 1
    if ((-not $curName -or -not $curMail) -and (Test-Path -LiteralPath (Join-Path $Dir "profile.json"))) {
        $r = Read-JsonFile (Join-Path $Dir "profile.json")
        if ($r.State -eq "valid") {
            $gname = Get-JText $r.Value @("identity", "git", "name")
            $gmail = Get-JText $r.Value @("identity", "git", "email")
            if ($gname -and $gmail) { $who = @("-c", "user.name=$gname", "-c", "user.email=$gmail") }
        }
    }
    $out = (& git -C $Dir add -- @Files 2>&1 | Out-String)
    $rc = $LASTEXITCODE
    if ($rc -eq 0) {
        $out = (& git -C $Dir @who commit -m $Message -- @Files 2>&1 | Out-String)
        $rc = $LASTEXITCODE
    }
    Write-UiLogLines "git commit: " $out
    $fileList = $Files -join " "
    if ($rc -ne 0) {
        Write-AitAction "dotprofile" "dotprofile commit failed (exit $rc) -- commit and push $fileList in $Dir by hand" "commit and push $fileList in $Dir"
        return 1
    }
    if (-not (Invoke-UiPush $Dir)) { return 2 }
    LogOk "machine profile: $fileList committed and pushed ($Message)"
    return 0
}

# Test-UiProfileDirty DIR -- $true when DIR/profile.json is tracked and has
# uncommitted changes (Review3 #82 minor 5); $false when clean, untracked, or DIR
# is not a git repository
function Test-UiProfileDirty([string]$Dir) {
    $null = & git -C $Dir rev-parse --is-inside-work-tree 2>&1
    if ($LASTEXITCODE -ne 0) { return $false }   # not a repository: nothing is committed there
    $null = & git -C $Dir ls-files --error-unmatch -- profile.json 2>&1
    if ($LASTEXITCODE -ne 0) { return $false }   # untracked: no committed version to protect
    $null = & git -C $Dir diff --quiet -- profile.json 2>&1
    if ($LASTEXITCODE -ne 0) { return $true }
    $null = & git -C $Dir diff --cached --quiet -- profile.json 2>&1
    return ($LASTEXITCODE -ne 0)
}

# Get-UiEntries PF THIS_ID -- the profiles in PF, in file order: @{ Key; Alias
# (alias field, else the key); Owner (this | other | unregistered: whose profile it
# is, by machine.id / machine.environment -- the resolver's owner rule) }
function Get-UiEntries([string]$Pf, [string]$ThisId) {
    $list = @()
    $r = Read-JsonFile $Pf
    if ($r.State -ne "valid") { return @() }
    $tid = $ThisId.ToLowerInvariant()
    foreach ($k in (Get-JKeys $r.Value @("profiles"))) {
        if ((Get-JType $r.Value @("profiles", $k)) -cne "object") { continue }
        $al = Get-JText $r.Value @("profiles", $k, "alias")
        $mid = Get-JText $r.Value @("profiles", $k, "machine", "id")
        $menv = Get-JText $r.Value @("profiles", $k, "machine", "environment")
        $kl = $k.ToLowerInvariant()
        if ($kl.StartsWith("environment:")) {
            $owner = if ($kl -ceq "environment:$($script:AitoolsEnvironment)") { "this" } else { "other" }
        } elseif ($menv) {
            $owner = if ($menv -ceq $script:AitoolsEnvironment) { "this" } else { "other" }
        } elseif (-not $mid) {
            $owner = if ($tid -and $kl -ceq $tid) { "this" } else { "unregistered" }
        } elseif (-not $tid) {
            $owner = "unknown"   # this machine's id is unknown (review n4)
        } elseif ($mid.ToLowerInvariant() -ceq $tid) {
            $owner = "this"
        } else {
            $owner = "other"
        }
        $shown = if ($al) { $al } else { $k }
        $list += @{ Key = $k; Alias = $shown; Owner = $owner }
    }
    return $list
}

# Read-UiChoose PF SUGGESTED_KEY THIS_ID -- ask which profile this machine is
# (parity: ui_choose). Sets $script:UiChoiceKind (claim | new) and
# $script:UiChoice. Returns 0 chosen; 1 no console to ask (one error + ACTION); 2
# skipped at the prompt (one warning, recorded here).
function Read-UiChoose([string]$Pf, [string]$Suggested, [string]$ThisId) {
    $script:UiChoiceKind = ""; $script:UiChoice = ""
    if (-not (Test-UiCanAsk)) {
        Write-AitError "machine profile" "not registered" "this machine has no profile and there is no terminal to ask"
        Write-Summary "ACTION" "" "Run: aitools user init --alias <name> (or on a terminal)"
        return 1
    }
    $entries = @(Get-UiEntries $Pf $ThisId)
    $nums = @()
    [Console]::WriteLine("Which profile is this machine?")
    foreach ($en in $entries) {
        $label = $en.Alias
        if ($en.Owner -ceq "unregistered") {
            $nums += $en.Key
            if ($en.Key -ceq $Suggested) { $label = "$label (suggested)" }
            [Console]::WriteLine("  [$($nums.Count)] $label")
        } elseif ($en.Owner -ceq "other") {
            if ($en.Key -ceq $Suggested) { $label = "$label (suggested, registered to another machine)" }
            else { $label = "$label (registered to another machine)" }
            [Console]::WriteLine("  [-] $label")
        } elseif ($en.Owner -ceq "unknown") {
            [Console]::WriteLine("  [-] $label (owner unknown: this machine's id cannot be detected)")
        }
    }
    [Console]::WriteLine("  [n] new profile for this machine")
    [Console]::WriteLine("  [s] skip")
    # Only the numbered entries, n and s are answers; anything else (an empty
    # line included) is asked again by Read-MenuChoice; EOF = s (skip)
    $valid = @()
    for ($i = 1; $i -le $nums.Count; $i++) { $valid += "$i" }
    $valid += @("n", "s")
    $choice = Read-MenuChoice -Valid $valid -Default "s" -DefaultDesc "skip" -Context "which profile" -Prompt "Choice: "
    if ($choice -eq "s") {
        Write-AitWarn "machine profile" "registration skipped -- deploys will report no machine match"
        return 2
    }
    if ($choice -eq "n") {
        [Console]::Write("New alias (e.g., laptop, workstation): ")
        $script:UiChoice = Read-ConsoleChoice "skip"
        if (-not $script:UiChoice) {
            Write-AitWarn "machine profile" "no alias entered -- registration skipped"
            return 2
        }
        $script:UiChoiceKind = "new"
        return 0
    }
    # a listed number (Read-MenuChoice accepts nothing else)
    $script:UiChoice = $nums[[int]$choice - 1]; $script:UiChoiceKind = "claim"
    return 0
}

# Read-UiNameCompany ALIAS -- on a console, a new profile's display name and
# company (Enter = the identity's). Sets $script:UiName, $script:UiCompany.
function Read-UiNameCompany([string]$AliasName) {
    $script:UiName = ""; $script:UiCompany = ""
    if (-not (Test-UiCanAsk)) { return }
    [Console]::Write("Display name for $AliasName (Enter = identity name): ")
    $script:UiName = Read-ConsoleChoice "identity name"
    [Console]::Write("Company for $AliasName (Enter = identity company): ")
    $script:UiCompany = Read-ConsoleChoice "identity company"
}

# Invoke-UiRegister DIR MODE VALUE COMMIT [NAME COMPANY EMAIL] -- register this
# machine (parity: ui_register; see there for MODE and the exit-4 rules). Sets
# $script:UiKey, UiAlias, UiOwner. Writes the "machine profile" OK record.
# Returns 0 registered or verified, 1 failed (one error), 2 skipped at the
# confirm (one warning).
function Invoke-UiRegister([string]$Dir, [string]$Mode, [string]$Value, [bool]$Commit, [string]$Name = "", [string]$Company = "", [string]$Email = "") {
    $pf = Join-Path $Dir "profile.json"
    $tmp = "$pf.tmp.$PID"
    $extra = @()
    if ($Mode -ceq "claim") { $extra = @("--claim", $Value) }
    elseif ($Value) { $extra = @("--alias", $Value) }
    $tries = 0
    while ($true) {
        $tries++
        $regArgs = @("register", "--profile", $pf, "--out", $tmp, "--shell", $script:UiMachineShell, "--environment", $script:AitoolsEnvironment)
        if ($Name) { $regArgs += @("--name", $Name) }
        if ($Company) { $regArgs += @("--company", $Company) }
        if (-not (Test-Path -LiteralPath $pf)) { $regArgs += @("--create", "--github-user", $script:UiGhUser, "--email", $Email) }
        $null = Invoke-UiProfile ($regArgs + $extra)
        $rc = $script:UiProfRc
        Write-UiResolverWarnings
        if ($rc -ne 4 -or $Mode -ceq "claim" -or $tries -ge 3) { break }
        Remove-UiTmp $tmp
        $owner = Get-UiTag "owner"; $okey = Get-UiTag "ownerKey"
        if ($owner -ceq "unregistered" -and $okey) {
            Log "machine profile: alias `"$Value`" names profile $okey, which belongs to no machine -- claiming it for this machine"
            $extra += @("--claim", $okey); $Mode = "claim"
            continue
        }
        if (-not (Test-UiCanAsk)) {
            Write-AitError "machine profile" "not registered" "alias `"$Value`" is used by another machine's profile ($okey) and there is no terminal to confirm"
            Write-Summary "ACTION" "" "Run: aitools user init --alias <another name> (or confirm on a terminal)"
            return 1
        }
        $ans = Read-MenuChoice -Valid @("y", "yes", "n", "no") -Default "n" -DefaultDesc "no" -Context "alias $Value" -Prompt "Alias `"$Value`" is used by another machine's profile ($okey). Use it for this machine too? [y/n]: "
        if ($ans -in @("y", "yes")) {
            Log "machine profile: alias `"$Value`" shared with profile $okey (confirmed at the prompt)"
            $extra += @("--allow-duplicate-alias")
            continue
        }
        Write-AitWarn "machine profile" "registration skipped: alias `"$Value`" is used by another machine's profile ($okey)"
        return 2
    }
    if ($rc -ne 0) {
        Remove-UiTmp $tmp
        $errText = Get-UiFirstError
        if (-not $errText) { $errText = "no error line from the resolver" }
        if ($rc -eq 3 -or $rc -eq 4) {
            Write-AitError "machine profile" "registration refused (resolver exit $rc)" $errText
        } else {
            Write-AitError "machine profile" "register failed (resolver exit $rc)" $errText
        }
        Write-Summary "ACTION" "" "see deploy.log -- fix profile.json, then run: aitools user init"
        return 1
    }
    $result = Get-UiTag "result"
    $script:UiKey = Get-UiTag "key"; $script:UiAlias = Get-UiTag "alias"; $script:UiOwner = Get-UiTag "owner"
    $claimed = Get-UiTag "claimed"
    if ($result -ceq "unchanged") {
        Remove-UiTmp $tmp
        LogOk "machine profile: this machine is '$($script:UiAlias)' (profile $($script:UiKey), verified)"
        Write-Summary "OK" "machine profile" "verified ($($script:UiAlias))"
        return 0
    }
    $check = Read-JsonFile $tmp
    if ($check.State -ne "valid") {
        Remove-UiTmp $tmp
        Write-AitError "machine profile" "register wrote an invalid file -- profile.json left untouched" $check.Message
        return 1
    }
    Backup-File $pf
    try {
        Move-Item -LiteralPath $tmp -Destination $pf -Force -ErrorAction Stop
    } catch {
        $mvWhy = Get-AitErrorReason -Output "" -ExitCode 1 -ErrorRecord $_
        Remove-UiTmp $tmp
        Write-AitError "machine profile" "could not replace $pf" $mvWhy
        return 1
    }
    $from = if ($claimed) { ", claimed from $claimed" } else { "" }
    LogOk "machine profile: registered this machine as '$($script:UiAlias)' ($result, profile $($script:UiKey)$from)"
    if ($Commit -and (Test-Path -LiteralPath (Join-Path $Dir ".git"))) {
        $null = Invoke-UiCommit $Dir "Register machine profile: $($script:UiAlias)" @("profile.json")   # failures: Write-AitAction inside
    }
    Write-Summary "OK" "machine profile" "$result ($($script:UiAlias))"
    return 0
}

# Invoke-UiMigrate DIR -- re-key alias-keyed (revision 2.1) profiles by machine id
# (parity: ui_migrate). Row "profile keys". Returns 0, 1 failed.
function Invoke-UiMigrate([string]$Dir) {
    $null = Invoke-UiProfile @("migrate", "--profile", (Join-Path $Dir "profile.json"))
    $rc = $script:UiProfRc
    Write-UiResolverWarnings
    if ($rc -ne 0) {
        # One error: the resolver's first error line is its reason, the others are
        # detail lines (lead decision for the resolver wrappers)
        $first = Get-UiFirstError
        foreach ($e1 in @(Get-UiLines "error" | Where-Object { $_ })) {
            if ($e1 -cne $first) { LogDetail "machine profile: re-key: $e1" }
        }
        if (-not $first) { $first = "no error line from the resolver" }
        Write-AitError "profile keys" "re-key failed (resolver exit $rc)" $first
        Write-Summary "ACTION" "" "see deploy.log -- fix profile.json, then run: aitools user init"
        return 1
    }
    if ((Get-UiTag "result") -ceq "migrated") {
        LogOk "machine profile: profiles re-keyed by machine id: $(Get-UiTag 'renamed')"
        if ((Get-UiTag "pushed") -cne "true") { Write-UiPushAction $Dir }
        Write-Summary "OK" "profile keys" "re-keyed by machine id"
    } else {
        LogDetail "machine profile: re-key: $(Get-UiTag 'result') (every profile is keyed by machine id)"
    }
    return 0
}

# Invoke-UiResolve DIR -- which profile this machine is (parity: ui_resolve; no
# override is passed: -Alias goes to register, Review3 #82 M1). Sets
# $script:UiVia, UiKey, UiAlias, UiOwner, UiThisId. Returns 0, or 1 on a resolver
# error user init cannot resolve (one error, its reason the first such resolver
# error line, the others detail lines; plus an ACTION).
function Invoke-UiResolve([string]$Dir) {
    $null = Invoke-UiProfile @("resolve", "--profile", (Join-Path $Dir "profile.json"), "--environment", $script:AitoolsEnvironment)
    $script:UiVia = Get-UiTag "via"; $script:UiKey = Get-UiTag "key"; $script:UiAlias = Get-UiTag "alias"
    $script:UiOwner = Get-UiTag "owner"; $script:UiThisId = Get-UiTag "machineId"
    if (-not $script:UiKey) { $script:UiVia = "none" }
    Write-UiResolverWarnings
    $aShown = if ($script:UiAlias) { $script:UiAlias } else { "none" }
    $kShown = if ($script:UiKey) { $script:UiKey } else { "none" }
    $oShown = if ($script:UiOwner) { $script:UiOwner } else { "absent" }
    Log "machine profile: alias=$aShown via=$($script:UiVia) key=$kShown owner=$oShown"
    if ($script:UiProfRc -eq 0) { return 0 }
    $real = $false; $first = ""
    foreach ($e1 in (Get-UiLines "error")) {
        if (-not $e1) { continue }
        if (Test-UiHandled $e1) { Log "machine profile: $e1 (user init handles this)" }
        elseif (-not $real) { $first = $e1; $real = $true }
        else { LogDetail "machine profile: resolver error: $e1" }
    }
    if (-not (Get-UiFirstError)) { $real = $true }
    if (-not $real) { return 0 }
    if (-not $first) { $first = "no error line from the resolver" }
    Write-AitError "machine profile" "resolver error (exit $($script:UiProfRc))" $first
    Write-Summary "ACTION" "" "see deploy.log -- fix profile.json, then run: aitools user init"
    return 1
}

# Read-UiIdentity DIR -- identity for a new profile.json (parity: ui_identity).
# Sets $script:UiIdName, UiIdEmail, UiIdCompany.
function Read-UiIdentity([string]$Dir) {
    $script:UiIdName = ""; $script:UiIdEmail = ""; $script:UiIdCompany = ""
    if (Test-Path -LiteralPath $Dir) {
        $v = (& git -C $Dir config user.name 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -eq 0) { $script:UiIdName = $v }   # unset (exit 1): the fallback below
        $v = (& git -C $Dir config user.email 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -eq 0) { $script:UiIdEmail = $v }   # unset: asked below, else empty
    }
    if (-not $script:UiIdName) { $script:UiIdName = [Environment]::UserName }
    if (-not (Test-UiCanAsk)) { return }
    [Console]::Write("Display name [$($script:UiIdName)]: ")
    $v = Read-ConsoleChoice $script:UiIdName
    if ($v) { $script:UiIdName = $v }
    [Console]::Write("Email [$($script:UiIdEmail)]: ")
    $dflt = if ($script:UiIdEmail) { $script:UiIdEmail } else { "none" }
    $v = Read-ConsoleChoice $dflt
    if ($v) { $script:UiIdEmail = $v }
    [Console]::Write("Company: ")
    $script:UiIdCompany = Read-ConsoleChoice "none"
}

# Invoke-UiScaffold DIR COMMIT -- decision 6: DIR has no profile.json (parity:
# ui_scaffold). Returns Invoke-UiRegister's code.
function Invoke-UiScaffold([string]$Dir, [bool]$Commit) {
    Log "machine profile: no profile.json in $Dir -- creating it (identity + this machine's profile)"
    Read-UiIdentity $Dir
    $aliasName = $script:UserAlias
    if (-not $aliasName -and (Test-UiCanAsk)) {
        [Console]::Write("Alias for this machine (Enter = hostname): ")
        $aliasName = Read-ConsoleChoice "the hostname"
    }
    return (Invoke-UiRegister $Dir "alias" $aliasName $Commit $script:UiIdName $script:UiIdCompany $script:UiIdEmail)
}

# Invoke-UiRegisterFlow DIR COMMIT -- register this machine in DIR (parity:
# ui_register_flow). Sets $script:UiMachineKey, UiMachineAlias, UiMachineOwner
# ("" when not registered). Returns 0 registered, verified or skipped by the user
# (WARN row), 1 not registered (ERROR row).
function Invoke-UiRegisterFlow([string]$Dir, [bool]$Commit) {
    $script:UiMachineKey = ""; $script:UiMachineAlias = ""; $script:UiMachineOwner = ""
    $want = $script:UserAlias
    $rc = 0; $sug = ""
    if (-not (Test-Path -LiteralPath (Join-Path $Dir "profile.json"))) {
        $rc = Invoke-UiScaffold $Dir $Commit
    } elseif (Test-UiProfileDirty $Dir) {
        if ((Invoke-UiResolve $Dir) -ne 0) { return 1 }
        if ($script:UiOwner -ceq "this" -and ($script:UiVia -ceq "id" -or $script:UiVia -ceq "environment")) {
            $script:UiMachineKey = $script:UiKey; $script:UiMachineAlias = $script:UiAlias; $script:UiMachineOwner = "this"
            Write-AitAction "machine profile" "profile.json in $Dir has uncommitted changes -- this machine's profile was not refreshed; commit or discard them, then run: aitools user init" "commit or discard the changes to profile.json in $Dir, then run: aitools user init"
            return 0
        }
        Write-AitError "machine profile" "not registered" "profile.json in $Dir has uncommitted changes (they would be committed with it)"
        Write-Summary "ACTION" "" "commit or discard the changes to profile.json in $Dir, then run: aitools user init"
        return 1
    } else {
        $null = Invoke-UiMigrate $Dir   # failure: logged + ERROR row; resolution still reads legacy profiles
        if ((Invoke-UiResolve $Dir) -ne 0) { return 1 }
        # AITOOLS_MACHINE_ALIAS naming an existing profile (resolver via=override) is used as
        # -Alias would be; an unknown one is a resolver error (design (b) step 1). With
        # -Alias it is ignored (Invoke-UserInit clears it).
        if (-not $want -and $script:UiVia -ceq "override") { $want = $script:UiAlias }
        if ($want) {
            if ($script:UiOwner -cne "this") { Read-UiNameCompany $want } else { $script:UiName = ""; $script:UiCompany = "" }
            $rc = Invoke-UiRegister $Dir "alias" $want $Commit $script:UiName $script:UiCompany ""
        } else {
            switch -CaseSensitive ($script:UiVia) {
                { $_ -ceq "id" -or $_ -ceq "environment" } {
                    # Refresh the machine facts (hostname, os, arch, shell) of this machine's profile
                    $rc = Invoke-UiRegister $Dir "refresh" "" $Commit
                    break
                }
                "config" {
                    # This machine's id cannot be detected: config.json's cached key vouches for
                    # the profile, but register needs the id (it would refuse with exit 3)
                    Write-AitWarn "machine profile" "profile '$($script:UiAlias)' not refreshed: this machine's id cannot be detected (key from config.json machineId)"
                    # owner "config": the key is NOT passed to setup-user-config, which re-derives it
                    # (via=config) and keeps the cached machineId (review M2)
                    $script:UiMachineKey = $script:UiKey; $script:UiMachineAlias = $script:UiAlias; $script:UiMachineOwner = "config"
                    return 0
                }
                "alias" {
                    if ($script:RegisterCachedAliasSilently) {
                        Log "machine profile: config.json names profile '$($script:UiKey)' (no machine.id) -- claiming it for this machine (decision 2)"
                        $rc = Invoke-UiRegister $Dir "claim" $script:UiKey $Commit
                    } else {
                        $sug = $script:UiKey; $rc = 100
                    }
                    break
                }
                "hostname" { $sug = $script:UiKey; $rc = 100; break }
                default { $rc = 100 }
            }
            if ($rc -eq 100) {
                $rc = Read-UiChoose (Join-Path $Dir "profile.json") $sug $script:UiThisId
                if ($rc -eq 0) {
                    if ($script:UiChoiceKind -ceq "claim") {
                        $rc = Invoke-UiRegister $Dir "claim" $script:UiChoice $Commit
                    } else {
                        Read-UiNameCompany $script:UiChoice
                        $rc = Invoke-UiRegister $Dir "alias" $script:UiChoice $Commit $script:UiName $script:UiCompany ""
                    }
                }
                # 2: skipped at the prompt -- Read-UiChoose recorded its warning
            }
        }
    }
    if ($rc -eq 0) {
        $script:UiMachineKey = $script:UiKey; $script:UiMachineAlias = $script:UiAlias; $script:UiMachineOwner = $script:UiOwner
        return 0
    }
    if ($rc -eq 2) { return 0 }
    return 1
}

# Invoke-UiV1Migrate DIR -- DIR/profile.json is v1: convert it to v2 revision 2.2
# and register this machine under its id (parity: migrate_profile_v1_to_v2).
# Returns 0 (also when nothing to do), 1 failed.
function Invoke-UiV1Migrate([string]$Dir) {
    $pf = Join-Path $Dir "profile.json"
    if (-not (Test-Path -LiteralPath $pf)) { return 0 }
    $r = Read-JsonFile $pf
    if ($r.State -eq "valid" -and (Get-JText $r.Value @("version")) -ceq "2") { return 0 }
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        Write-AitAction "machine profile" "profile.json in $Dir is v1 and was not migrated -- install node, then run: aitools user init" "install node, then run: aitools user init"
        return 0
    }
    if (Test-UiProfileDirty $Dir) {
        Write-AitAction "machine profile" "profile.json in $Dir is v1 and has uncommitted changes -- not migrated; commit or discard them, then run: aitools user init" "commit or discard the changes to profile.json in $Dir, then run: aitools user init"
        return 0
    }
    Log "profile.json in $Dir is v1 (legacy) -- migrating to v2 (profiles keyed by machine id)"
    $null = Invoke-UiProfile @("hostname")
    $hostName = if ($script:UiProfRc -eq 0 -and $script:UiProfOut.Count -gt 0) { $script:UiProfOut[0] } else { "" }
    $tmp = "$pf.tmp.$PID"
    $js = @'
const fs = require("fs");
const [src, dst, host] = process.argv.slice(1);
const old = JSON.parse(fs.readFileSync(src, "utf8").replace(/^﻿/, ""));
const name = (old.git && old.git.name) || old.name || "";
const email = (old.git && old.git.email) || old.email || "";
const v2 = { version: 2, meta: { schemaRevision: "2.2" },
    identity: { github: old.github || "", email: email, name: name, company: old.company || "", git: { name: name, email: email } },
    profiles: {} };
// The other v1 machines: profiles that belong to no machine yet (claimable)
if (Array.isArray(old.machines)) {
    let n = 1;
    for (const m of old.machines) {
        const h = String((m && m.hostname) || "").split(".")[0].toLowerCase();
        if (host && h === host) continue;
        while (v2.profiles["machine" + n]) n++;
        v2.profiles["machine" + n] = { machine: m };
    }
}
// Non-v1 sections (e.g. cursor) are kept
const v1Keys = ["name", "email", "github", "company", "git", "machines", "version"];
for (const k of Object.keys(old)) { if (!v1Keys.includes(k) && !(k in v2)) v2[k] = old[k]; }
fs.writeFileSync(dst, JSON.stringify(v2, null, 2) + "\n");
'@
    $out = (& node -e $js $pf $tmp $hostName 2>&1 | Out-String)
    $nodeRc = $LASTEXITCODE
    $check = if ($nodeRc -eq 0) { Read-JsonFile $tmp } else { $null }
    if ($nodeRc -ne 0 -or $check.State -ne "valid") {
        # The reason from node's output, with the check's message when node succeeded
        # (Get-AitErrorReason logs it as detail lines)
        $why = $out
        $whyRc = $nodeRc
        if ($nodeRc -eq 0) { $why = "$out`n$($check.Message)"; $whyRc = 1 }
        $reason = Get-AitErrorReason -Output $why -ExitCode $whyRc
        Remove-UiTmp $tmp
        Write-AitError "machine profile" "v1 migration failed -- profile.json left untouched" $reason
        return 1
    }
    Backup-File $pf
    try {
        Move-Item -LiteralPath $tmp -Destination $pf -Force -ErrorAction Stop
    } catch {
        $mvWhy = Get-AitErrorReason -Output "" -ExitCode 1 -ErrorRecord $_
        Remove-UiTmp $tmp
        Write-AitError "machine profile" "v1 migration not written: could not replace profile.json in $Dir" $mvWhy
        return 1
    }
    LogOk "profile.json in $Dir migrated to v2"
    $aliasName = $script:UserAlias
    if (-not $aliasName -and (Test-UiCanAsk)) {
        [Console]::Write("Alias for this machine (Enter = hostname): ")
        $aliasName = Read-ConsoleChoice "the hostname"
    }
    $reg = Invoke-UiRegister $Dir "alias" $aliasName $false   # failure or skip: recorded inside; the migration is committed either way
    if (Test-Path -LiteralPath (Join-Path $Dir ".git")) { $null = Invoke-UiCommit $Dir "Migrate profile.json from v1 to v2" @("profile.json") }
    if ($reg -eq 1) { return 1 }
    return 0
}

# Invoke-UiCreateDotprofile DIR -- Path 3: a new local dotprofile, committed, then
# a private GitHub repo created and pushed (parity: ui_create_dotprofile). Writes
# the "dotprofile" OK record. Returns 0, 1 failed (one error).
function Invoke-UiCreateDotprofile([string]$Dir) {
    Log "user init: creating the dotprofile $Dir"
    try {
        $null = New-Item -ItemType Directory -Path (Join-Path $Dir "sessions") -Force -ErrorAction Stop
    } catch {
        Write-AitError "dotprofile" "could not create $Dir" (Get-AitErrorReason -Output "" -ExitCode 1 -ErrorRecord $_)
        return 1
    }
    $reg = 0
    if ((Invoke-UiRegisterFlow $Dir $false) -ne 0) { $reg = 1 }   # failure: recorded inside; the repo is still created
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    try {
        [IO.File]::WriteAllText((Join-Path $Dir ".gitattributes"), "* text=auto eol=lf`n*.jsonl text eol=lf`n", $utf8)
        [IO.File]::WriteAllText((Join-Path $Dir ".gitignore"), ".scratch/`n*.bak.*`n.DS_Store`n", $utf8)
        [IO.File]::WriteAllText((Join-Path $Dir "README.md"), "# $($script:UiRepoName)`n`nPrivate user repo for session archives and profile data.`nSee [aitools](https://github.com/$($script:UiGhUser)/aitools) for details.`n", $utf8)
    } catch {
        Write-AitError "dotprofile" "could not write the dotprofile files in $Dir" (Get-AitErrorReason -Output "" -ExitCode 1 -ErrorRecord $_)
        return 1
    }
    # The chain stops at the first failing git command, so $out holds its output
    $out = (& git -C $Dir init -b main 2>&1 | Out-String); $grc = $LASTEXITCODE
    if ($grc -eq 0 -and $script:UiIdName) { $out = (& git -C $Dir config user.name $script:UiIdName 2>&1 | Out-String); $grc = $LASTEXITCODE }
    if ($grc -eq 0 -and $script:UiIdEmail) { $out = (& git -C $Dir config user.email $script:UiIdEmail 2>&1 | Out-String); $grc = $LASTEXITCODE }
    if ($grc -eq 0) { $out = (& git -C $Dir add -A 2>&1 | Out-String); $grc = $LASTEXITCODE }
    if ($grc -eq 0) { $out = (& git -C $Dir commit -m "Initial commit: profile and session archive structure" 2>&1 | Out-String); $grc = $LASTEXITCODE }
    if ($grc -ne 0) {
        # Get-AitErrorReason logs git's output as detail lines
        Write-AitError "dotprofile" "git init / first commit failed in $Dir (exit $grc)" (Get-AitErrorReason -Output $out -ExitCode $grc)
        Write-Summary "ACTION" "" "commit the dotprofile in $Dir, then run: aitools user init"
        return 1
    }
    Write-UiLogLines "git: " $out
    LogOk "user init: dotprofile created and committed"
    $create = "Run: gh repo create $($script:UiRepoName) --private --source $Dir --push"
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-AitAction "dotprofile" "dotprofile created, not pushed: gh not found -- create the private GitHub repo $($script:UiRepoName) and push it" $create
        return $reg
    }
    $ans = "y"
    if (Test-UiCanAsk) {
        $ans = Read-MenuChoice -Valid @("y", "yes", "n", "no") -Default "y" -DefaultDesc "yes" -Context "create dotprofile $($script:UiRepoName)" -Prompt "Create the private GitHub repo '$($script:UiRepoName)' and push? [y/n]: "
    }
    if ($ans -notin @("y", "yes")) {
        # A decline stays a warning: it leaves the dotprofile unpushed
        Write-AitAction "dotprofile" "dotprofile created, not pushed (you answered no) -- create it and push: gh repo create $($script:UiRepoName) --private --source $Dir --push" $create
        return $reg
    }
    $prevPrompt = $env:GIT_TERMINAL_PROMPT; $prevSsh = $env:GIT_SSH_COMMAND
    $ask = Test-UiCanAsk
    try {
        if (-not $ask) {
            $env:GIT_TERMINAL_PROMPT = "0"
            if (-not $env:GIT_SSH_COMMAND) { $env:GIT_SSH_COMMAND = "ssh -o BatchMode=yes" }
        }
        $out = (& gh repo create $script:UiRepoName --private --source $Dir --push 2>&1 | Out-String)
        $grc = $LASTEXITCODE
    } finally {
        $env:GIT_TERMINAL_PROMPT = $prevPrompt; $env:GIT_SSH_COMMAND = $prevSsh
    }
    if ($grc -ne 0) {
        # A failed optional step: a warning, with its reason (Get-AitErrorReason logs
        # gh's output as detail lines)
        Write-AitAction "dotprofile" "gh repo create failed (exit $grc): $(Get-AitErrorReason -Output $out -ExitCode $grc) -- the dotprofile stays local" $create
        return $reg
    }
    Write-UiLogLines "gh repo create: " $out
    LogOk "user init: private GitHub repo $($script:UiGhUser)/$($script:UiRepoName) created and pushed"
    Write-Summary "OK" "dotprofile" "created"
    return $reg
}

# Invoke-UiScaffoldClaudeMd DIR -- the dotprofile's claude/CLAUDE.md from the
# shared template when it is missing, committed (only that file) and pushed
# (parity: ui_scaffold_claude_md). Returns 0, 1 failed.
function Invoke-UiScaffoldClaudeMd([string]$Dir) {
    $dest = Join-Path $Dir "claude" "CLAUDE.md"
    $src = Join-Path $repoPath "shared" "claude-shared.md"
    if (Test-Path -LiteralPath $dest) { return 0 }
    if (-not (Test-Path -LiteralPath $src)) {
        Write-AitWarn "claude template" "$src not found -- claude/CLAUDE.md not created in the dotprofile"
        return 0
    }
    try {
        $null = New-Item -ItemType Directory -Path (Join-Path $Dir "claude") -Force -ErrorAction Stop
        Copy-Item -LiteralPath $src -Destination $dest -ErrorAction Stop
    } catch {
        Write-AitError "claude template" "could not create claude/CLAUDE.md in the dotprofile" (Get-AitErrorReason -Output "" -ExitCode 1 -ErrorRecord $_)
        return 1
    }
    LogOk "user init: created claude/CLAUDE.md in the dotprofile (template with placeholders)"
    if (Test-Path -LiteralPath (Join-Path $Dir ".git")) { $null = Invoke-UiCommit $Dir "Add claude/CLAUDE.md template" @("claude/CLAUDE.md") }
    Write-Summary "OK" "claude template" "created"
    return 0
}

# Invoke-UserInit -- `aitools user init` (parity: user_init in scripts/aitools).
# Returns 0 done (warnings possible), 1 any failure, 2 user abort in a review
# menu (D-TS13).
function Invoke-UserInit {
    $rc = 0
    $script:UiGhUser = ""; $script:UiRepoName = ""
    $script:UiMachineKey = ""; $script:UiMachineAlias = ""; $script:UiMachineOwner = ""
    # -Force: no prompts here, and the review menus of setup-user-hooks take the source
    if ($Force) { $env:AITOOLS_FORCE = "1" }

    # GitHub user: gh, else config.json githubUser, else asked on a console
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        $v = (& gh api user --jq '.login' 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -eq 0) { $script:UiGhUser = $v }   # not signed in: the fallbacks below
    }
    if (-not $script:UiGhUser) {
        $v = ReadConfigKey -File $configFile -Key "githubUser"
        if ($v) { $script:UiGhUser = [string]$v }
    }
    if (-not $script:UiGhUser -and (Test-UiCanAsk)) {
        [Console]::Write("GitHub username: ")
        $script:UiGhUser = Read-ConsoleChoice "none"
    }
    if (-not $script:UiGhUser) {
        Write-AitError "dotprofile" "GitHub username unknown" "gh not signed in, no githubUser in config.json, no terminal to ask"
        Write-Summary "ACTION" "" "Run: gh auth login, then aitools user init"
        return 1
    }
    Log "user init: GitHub user $($script:UiGhUser)"
    $script:UiRepoName = "aitools-$($script:UiGhUser)"

    # Repos directory from config.json (a leading ~ is the home directory)
    $reposDir = [string](ReadConfigKey -File $configFile -Key "reposPath")
    if ($reposDir -ceq "~") { $reposDir = $HOME }
    elseif ($reposDir.StartsWith("~/") -or $reposDir.StartsWith("~\")) { $reposDir = Join-Path $HOME $reposDir.Substring(2) }
    if (-not $reposDir) { $reposDir = Join-Path $HOME "repos" }
    # A relative reposPath would put the dotprofile (and its GitHub repo) under the
    # current directory, and setup-user-config refuses it anyway (review M1): refused
    if (-not [IO.Path]::IsPathRooted($reposDir)) {
        Write-AitError "dotprofile" "reposPath not absolute" "'$reposDir' in $configFile"
        Write-Summary "ACTION" "" "Set an absolute reposPath in $configFile, then run: aitools user init"
        return 1
    }
    $userRepoDir = Join-Path $reposDir $script:UiRepoName
    # -Alias wins over a (possibly stale) AITOOLS_MACHINE_ALIAS, for the resolver and
    # the writer alike (review m3)
    if ($script:UserAlias -and $env:AITOOLS_MACHINE_ALIAS) {
        Log "user init: AITOOLS_MACHINE_ALIAS=$($env:AITOOLS_MACHINE_ALIAS) ignored (--alias $($script:UserAlias) given)"
        Remove-Item Env:\AITOOLS_MACHINE_ALIAS -ErrorAction SilentlyContinue
        if ($env:AITOOLS_MACHINE_ALIAS) { LogWarn "user init: AITOOLS_MACHINE_ALIAS could not be cleared" }
    }

    if (Test-Path -LiteralPath (Join-Path $userRepoDir ".git")) {
        # --- Path 1: local dotprofile present ---
        Log "user init: dotprofile $userRepoDir (present)"
        Write-Summary "OK" "dotprofile" "verified"
        if ((Invoke-UiV1Migrate $userRepoDir) -ne 0) { $rc = 1 }
        if ((Invoke-UiRegisterFlow $userRepoDir $true) -ne 0) { $rc = 1 }
    } else {
        $ghRepo = $false
        if (Get-Command gh -ErrorAction SilentlyContinue) {
            $null = & gh repo view "$($script:UiGhUser)/$($script:UiRepoName)" --json name 2>&1
            $ghRepo = ($LASTEXITCODE -eq 0)   # non-zero: no such repo (or gh not signed in)
        }
        if ($ghRepo) {
            # --- Path 2: GitHub repo present, no local clone ---
            Log "user init: cloning $($script:UiGhUser)/$($script:UiRepoName) to $userRepoDir"
            $out = (& gh repo clone "$($script:UiGhUser)/$($script:UiRepoName)" $userRepoDir 2>&1 | Out-String)
            $crc = $LASTEXITCODE
            if ($crc -ne 0) {
                # Get-AitErrorReason logs gh's output as detail lines
                Write-AitError "dotprofile" "gh repo clone $($script:UiGhUser)/$($script:UiRepoName) failed (exit $crc)" (Get-AitErrorReason -Output $out -ExitCode $crc)
                Write-Summary "ACTION" "" "Run: gh repo clone $($script:UiGhUser)/$($script:UiRepoName) $userRepoDir, then aitools user init"
                return 1
            }
            Write-UiLogLines "gh repo clone: " $out
            Write-Summary "OK" "dotprofile" "cloned"
            # Git identity for this clone from the profile (Review3 #82 minor 8: results checked)
            $pr = Read-JsonFile (Join-Path $userRepoDir "profile.json")
            if ($pr.State -eq "valid") {
                $dn = Get-JText $pr.Value @("identity", "git", "name")
                $de = Get-JText $pr.Value @("identity", "git", "email")
                if ($dn -and $de) {
                    $out = (& git -C $userRepoDir config user.name $dn 2>&1 | Out-String); $crc = $LASTEXITCODE
                    if ($crc -eq 0) { $out = (& git -C $userRepoDir config user.email $de 2>&1 | Out-String); $crc = $LASTEXITCODE }
                    if ($crc -ne 0) { Write-AitWarn "dotprofile" "could not set the git identity of the clone (exit ${crc}: $($out.Trim())) -- commits use git's own identity" }
                }
            }
            if ((Invoke-UiV1Migrate $userRepoDir) -ne 0) { $rc = 1 }
            if ((Invoke-UiRegisterFlow $userRepoDir $true) -ne 0) { $rc = 1 }
        } else {
            # --- Path 3: fresh setup ---
            if ((Invoke-UiCreateDotprofile $userRepoDir) -ne 0) { $rc = 1 }
        }
    }
    # This machine without a profile at the end (skipped at a prompt, refused, failed)
    # is one outcome with one exit code, 1 (Review3 #82 minor 3)
    $noMachine = $false
    if (-not $script:UiMachineKey) {
        # A skip at a prompt recorded its warning: name the reason for the exit code
        # (review n1), at info (lead decision: the skip already has its warning)
        if ($rc -eq 0) { Log "machine profile: this machine is not registered (skipped) -- run: aitools user init" }
        $rc = 1
        # Reported here: setup-user-config gets -NoMachine, so it adds no second
        # machine-profile ERROR / ACTION (M3-FINISH item 2). Decided here, not from an
        # empty $machineKey at the writer call: the owner "config" branch below also
        # empties it for a registered machine whose id cannot be detected.
        $noMachine = $true
    }

    if (Test-Path -LiteralPath $userRepoDir) {
        if ((Invoke-UiScaffoldClaudeMd $userRepoDir) -ne 0) { $rc = 1 }
    }

    # config.json has one writer (setup-user-config): GitHub user, dotprofile path and
    # this machine's profile key (-MachineId; ConfigKey contract). Another machine's
    # key is never passed (ConfigKey Q3); a key that only config.json vouches for (owner
    # "config") is left to the writer to re-derive (review M2); an unregistered machine
    # ($noMachine) gets -NoMachine instead of a key. Both child scripts run in-process
    # through the lib relay (Invoke-ChildRelayed; audit A-12, A-13): their lines are
    # shown and mirrored to deploy.jsonl, their warnings are counted here, and a failed
    # child (exit code or throw) is one error (logged by the relay) with an ERROR row of
    # its own, or the relay's when it died before writing one. The relay consumes the
    # child's output, so none reaches this function's return value (review m1:
    # `exit (Invoke-UserInitCommand)` would otherwise exit 0).
    $machineKey = $script:UiMachineKey
    if ($script:UiMachineOwner -ceq "config") {
        LogDetail "user init: machine id undetectable -- -MachineId not passed (the writer keeps the cached machineId)"
        $machineKey = ""
    } elseif ($machineKey -and $script:UiMachineOwner -cne "this") {
        $ownerShown = if ($script:UiMachineOwner) { $script:UiMachineOwner } else { "unknown" }
        Write-AitError "machine profile" "profile $machineKey not passed to setup-user-config" "it is not this machine's (owner $ownerShown)"
        $machineKey = ""; $rc = 1
    }
    $configWriter = Join-Path $repoPath "scripts" "setup-user-config.ps1"
    $writerArgs = @{ GithubUser = $script:UiGhUser; UserRepoPath = $userRepoDir }
    if ($machineKey) { $writerArgs["MachineId"] = $machineKey }
    elseif ($noMachine) { $writerArgs["NoMachine"] = $true }
    $writerRelay = Invoke-ChildRelayed "user init: setup-user-config" $configWriter $writerArgs "aitools config"
    if ($writerRelay -ne 0) { $rc = 1 }   # the relay counted the failure and, when needed, recorded it

    # Session archive hook. Exit 2 = the user aborted in the review menu (D-TS13):
    # stop with exit 2 (the relay records it once: ERROR "claude hooks" "user init:
    # setup-user-hooks failed (exit 2)" "aborted by user", unless the hook script
    # recorded an abort record itself); any other failure is counted by the relay.
    Log "user init: deploying the session archive hook"
    $hookSetup = Join-Path $repoPath "scripts" "setup-user-hooks.ps1"
    $hookRc = 0
    if (-not (Test-Path -LiteralPath $hookSetup)) {
        $hookRc = 127
    } else {
        $hookRelay = Invoke-ChildRelayed "user init: setup-user-hooks" $hookSetup @{} "claude hooks"
        if ($hookRelay -ne 0) {
            $hookRc = $script:AitLibChildRc
            if ($hookRc -eq 0) { $hookRc = 1 }   # error lines with exit 0: a failure
        }
    }
    if ($hookRc -eq 2) {
        Log "user init: aborted by user"
        return 2
    }
    if ($hookRc -eq 127) {
        Write-AitError "claude hooks" "session archive hook not deployed" "$hookSetup not found"
        $rc = 1
    } elseif ($hookRc -ne 0) {
        $rc = 1   # the relay counted the failure and, when needed, recorded it
    }
    if ($rc -eq 0) {
        LogOk "user init: done -- sessions will be archived to $(Join-Path $userRepoDir 'sessions')"
    }
    return $rc
}

# Invoke-UserInitCommand -- decision 3: user init has its own run summary, created
# before the user block (its records and those of its child scripts) when no
# caller set one, and drawn before it returns only when it created it
# (reference/logging.md 8.4, 8.5: Start-AitSummary / Complete-AitSummary; a new
# temp file per run). Returns Invoke-UserInit's exit code.
function Invoke-UserInitCommand {
    Start-AitSummary
    $initOut = @(Invoke-UserInit)
    # The exit code is the last value; anything before it leaked into the output stream
    $initRc = 1
    if ($initOut.Count -gt 0 -and $initOut[-1] -is [int]) { $initRc = $initOut[-1] }
    else { LogError "user init: no exit code returned (internal error) -- exit 1" }
    if ($initOut.Count -gt 1) { LogDetail "user init: $($initOut.Count - 1) stray output value(s) before the exit code" }
    Complete-AitSummary
    return $initRc
}
# --- END user init ---

# ---------------------------------------------------------------------------
# user -- user repo management
# ---------------------------------------------------------------------------

if ($doUser) {
    switch ($subCmd) {
        "init" {
            exit (Invoke-UserInitCommand)
        }
        "" {
            LogError "missing subcommand"
            Write-Host "Usage: aitools user init"
            exit 1
        }
        default {
            LogError "unknown subcommand 'user $subCmd'"
            Write-Host "Usage: aitools user init"
            exit 1
        }
    }
    exit 0
}

# ---------------------------------------------------------------------------
# sessions -- session archive management
# ---------------------------------------------------------------------------

if ($doSessions) {
    # Resolve user repo path
    $userRepo = Read-ConfigKey -File $configFile -Key "userRepoPath"
    if (-not $userRepo -or -not (Test-Path $userRepo)) {
        LogError "user repo not configured. Run 'aitools user init' first."
        exit 1
    }
    $sessionsDir = Join-Path $userRepo "sessions"

    switch ($subCmd) {
        "list" {
            $filter = if ($subArgs.Count -gt 0) { $subArgs[0] } else { "" }
            if (-not (Test-Path $sessionsDir)) {
                Write-Host "No sessions archived yet."
                exit 0
            }
            $files = Get-ChildItem -Path $sessionsDir -Filter "*.jsonl" -Recurse -File | Sort-Object FullName
            $found = $false
            foreach ($file in $files) {
                $rel = $file.FullName.Substring($sessionsDir.Length + 1) -replace '\\', '/'
                $project = $rel.Split('/')[0]
                if ($filter -and $project -ne $filter) { continue }
                $size = if ($file.Length -ge 1MB) {
                    "{0:N1}M" -f ($file.Length / 1MB)
                } elseif ($file.Length -ge 1KB) {
                    "{0:N0}K" -f ($file.Length / 1KB)
                } else {
                    "{0}B" -f $file.Length
                }
                Write-Host "$rel  ($size)"
                $found = $true
            }
            if (-not $found) {
                if ($filter) {
                    Write-Host "No sessions found for project '$filter'."
                } else {
                    Write-Host "No sessions archived yet."
                }
            }
        }
        "archive" {
            $sessionId = if ($subArgs.Count -gt 0) { $subArgs[0] } else { "" }
            if (-not $sessionId) {
                LogError "session ID required"
                Write-Host "Usage: aitools sessions archive <session-id>"
                exit 1
            }

            # Search for matching session
            $claudeProjects = Join-Path $env:USERPROFILE ".claude\projects"
            if (-not (Test-Path $claudeProjects)) {
                LogError "no Claude Code sessions found at $claudeProjects"
                exit 1
            }

            $matches = Get-ChildItem -Path $claudeProjects -Filter "${sessionId}*.jsonl" -Recurse -File
            if ($matches.Count -eq 0) {
                LogError "no session found matching '$sessionId'"
                exit 1
            }
            if ($matches.Count -gt 1) {
                Write-Host "Multiple sessions match '$sessionId':"
                foreach ($m in $matches) { Write-Host "  $($m.BaseName)" }
                Write-Host "Provide a longer prefix to disambiguate."
                exit 1
            }

            $transcript = $matches[0]
            $fullId = $transcript.BaseName

            # Delegate the actual archive (project derivation, subagents,
            # idempotent dest-exists, commit/push) to ait-harvest.py -- the
            # single source of truth shared with the SessionEnd hook.
            # Resolve a Python interpreter (existence check + explicit fallback).
            $archivePy = $null
            if (Get-Command python -ErrorAction SilentlyContinue) {
                $archivePy = "python"
            } elseif (Get-Command python3 -ErrorAction SilentlyContinue) {
                $archivePy = "python3"
            }
            if (-not $archivePy) {
                LogError "Python 3 not found; cannot archive"
                exit 1
            }
            $archiveHelper = $null
            $candidate = Join-Path $repoPath "scripts\ait-harvest.py"
            if (Test-Path $candidate) {
                $archiveHelper = $candidate
            } else {
                $fallback = Join-Path $env:USERPROFILE "repos\aitools\scripts\ait-harvest.py"
                if (Test-Path $fallback) { $archiveHelper = $fallback }
            }
            if (-not $archiveHelper) {
                LogError "ait-harvest.py not found; cannot archive"
                exit 1
            }
            & $archivePy $archiveHelper archive --session $fullId --transcript $transcript.FullName
            $archiveRc = $LASTEXITCODE
            if ($archiveRc -ne 0) {
                # The archiver logs its own cause in ait-harvest.log
                LogError "session archive failed (exit $archiveRc) -- see ~/.aitools/logs/ait-harvest.log"
                exit 1
            }
            Write-Host "Archive requested for $fullId (see ~/.aitools/logs/ait-harvest.log)"
        }
        "move" {
            $src = if ($subArgs.Count -gt 0) { $subArgs[0] } else { "" }
            $destProject = if ($subArgs.Count -gt 1) { $subArgs[1] } else { "" }
            if (-not $src -or -not $destProject) {
                LogError "source file and destination project required"
                Write-Host "Usage: aitools sessions move <file> <project>"
                exit 1
            }

            # Resolve source path
            if ([System.IO.Path]::IsPathRooted($src)) {
                $srcFile = $src
            } else {
                $srcFile = Join-Path $sessionsDir $src
            }

            if (-not (Test-Path $srcFile)) {
                LogError "session file not found: $src"
                exit 1
            }

            $destDir = Join-Path $sessionsDir $destProject
            $destFile = Join-Path $destDir (Split-Path $srcFile -Leaf)
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
            Move-Item -Path $srcFile -Destination $destFile
            Write-Host "Moved: $(Split-Path $srcFile -Leaf) -> $destProject/"
            Write-Host "Note: Claude Code sessions are tied to the original working directory and cannot be moved."

            # Clean up empty source directory
            $oldDir = Split-Path $srcFile -Parent
            if ((Test-Path $oldDir) -and (Get-ChildItem $oldDir | Measure-Object).Count -eq 0) {
                Remove-Item $oldDir
            }
        }
        "" {
            LogError "missing subcommand"
            Write-Host "Usage: aitools sessions list|archive|move"
            exit 1
        }
        default {
            LogError "unknown subcommand 'sessions $subCmd'"
            Write-Host "Usage: aitools sessions list|archive|move"
            exit 1
        }
    }
    exit 0
}

# ---------------------------------------------------------------------------
# Run update (pull + rebuild + deploy/install)
# ---------------------------------------------------------------------------

$env:AITOOLS_RUN_ID = -join ((1..6) | ForEach-Object { '{0:x2}' -f (Get-Random -Max 256) })

# The run summary file (reference/logging.md 8.4, 8.5): created and exported here
# when no caller set one (Start-AitSummary); child scripts, the installer included,
# record into it and draw nothing. Drawn once at the end, only by the script that
# created it (Complete-AitSummary).
# Smart reload (below): the reloaded entry point runs in-process and inherits the
# file; this one exits right after it. The owner hands the ownership on
# ($env:AITOOLS_SUMMARY_OWNER_HANDOFF = "1") and the reloaded one takes it: it
# draws the panel, and the records written before the reload are kept.
# (aitools-lib's Start-AitSummary has no hand-off of its own: this sets its owner
# flag.)
Start-AitSummary
if ($env:AITOOLS_SUMMARY_OWNER_HANDOFF -eq "1" -and $env:AITOOLS_SUMMARY_FILE) {
    $script:AitLibSummaryOwner = $true
    LogDetail "run summary: ownership taken over after the reload ($($env:AITOOLS_SUMMARY_FILE))"
}
$env:AITOOLS_SUMMARY_OWNER_HANDOFF = $null


Log "aitools $AITOOLS_INSTALLED_VERSION"

if ($doInstall) {
    $steps = 3
} elseif ($doGitpull) {
    $steps = 4
} else {
    # no-args: quiet pull + rebuild + deploy
    $steps = 3
}

# --- Smart reload: skip steps 1-2 if re-execing after deploy list change ---
$_prebuildDone = $false
if ($env:AITOOLS_PREBUILD_DONE -eq "1") {
    $_prebuildDone = $true
    $pulledUpdates = $false
    if ($env:AITOOLS_PULLED_UPDATES -eq "1") { $pulledUpdates = $true }
    Remove-Item Env:\AITOOLS_PREBUILD_DONE -ErrorAction SilentlyContinue
    Remove-Item Env:\AITOOLS_PULLED_UPDATES -ErrorAction SilentlyContinue
    Log "Steps 1-2 already complete (reloaded)"
}

if (-not $_prebuildDone) {
# [1/N] Pull latest
Log "Step 1/$steps`: Pulling latest"
$pulledUpdates = $false
Push-Location $repoPath
try {
    # Reset generated files before pull (line-ending diffs, mode changes)
    git checkout HEAD -- "deploy/" 2>$null
    if ($doGitpull) {
        $pullOut = git pull --tags origin main 2>&1 | Out-String
    } else {
        $pullOut = git pull origin main 2>&1 | Out-String
    }
    $pullRc = $LASTEXITCODE
    if ($pullRc -ne 0) {
        # Get-AitErrorReason logs git's output as detail lines
        $pullWhy = Get-AitErrorReason -Output $pullOut -ExitCode $pullRc
        if ($doGitpull) {
            Write-AitError "source" "git pull failed" $pullWhy
            Complete-AitSummary
            exit 1
        } else {
            # One warning; its reason is git's own (e.g. "fatal: unable to access
            # ...: Could not resolve host")
            Write-AitWarn "source" "git pull failed -- deploying from the local checkout: $pullWhy"
        }
    } elseif ($pullOut -match "Already up to date") {
        LogOk "Already up to date"
    } else {
        $pulledUpdates = $true
        LogOk "Updated"
    }
} finally {
    Pop-Location
}

# The dotprofile, as the resolver finds it (env, config.json, convention, scan):
# pulled here (quiet, non-blocking -- stale local data is better than failing) and
# passed to build-deploy below. A resolver error is logged with its ERROR row and
# ACTION by the lib; the build then resolves (and skips) on its own.
$buildUserRepo = ""
if ((Resolve-UserRepoPath) -eq 0) {
    $userRepoPath = $script:AitLibUserRepoPath
    if (Test-Path (Join-Path $userRepoPath ".git")) {
        $urPull = git -C $userRepoPath pull --ff-only --quiet 2>&1 | Out-String
        $urPullRc = $LASTEXITCODE
        if ($urPullRc -ne 0) {
            # Get-AitErrorReason logs git's output as detail lines
            Write-AitWarn "dotprofile" "dotprofile pull failed -- using the local copy: $(Get-AitErrorReason -Output $urPull -ExitCode $urPullRc)"
        }
    }
    # Forward slashes (C:/Users/...), the form Git Bash and pwsh both read
    $buildUserRepo = $userRepoPath -replace '\\', '/'
}

# [2/N] Rebuild deploy scripts
Log "Step 2/$steps`: Rebuilding deploy scripts"
# build-deploy.sh is intentionally bash-only (text-processing-heavy, no .ps1 variant).
# Invoke via Git Bash, which is a prerequisite for Claude Code on Windows.
# See .claude/rules/cross-platform.md "Approved exceptions" for why.
$bashExe = "$env:ProgramFiles\Git\bin\bash.exe"
if (-not (Test-Path $bashExe)) {
    Write-AitError "build-deploy" "build not run" "Git Bash not found at $bashExe"
    Complete-AitSummary
    exit 1
}
# Convert Windows path to Unix-style for Git Bash (C:\repos\... → /c/repos/...)
$unixRepoPath = $repoPath -replace '^([A-Za-z]):\\', '/$1/' -replace '\\', '/'
if ($unixRepoPath -match '^/([A-Za-z])/') {
    $unixRepoPath = '/' + $Matches[1].ToLower() + $unixRepoPath.Substring(2)
}
# The dotprofile resolved above reaches the build as AITOOLS_USER_REPO_PATH, scoped
# to this one call (B5a Q1; PR #95 follow-up, review H5): restored right after it
$prevUserRepoEnv = $env:AITOOLS_USER_REPO_PATH
# Console input mode: with the console as stdin, the build's MSYS processes switch
# the console input mode (0x1F7 -> 0x2E8/0xE7, dozens of times per build) and may
# leave it raw; the review menus of the later steps read in that console. The build
# reads no stdin, so it gets /dev/null: Invoke-NativeRelayed hands the child this
# console's stdin, so bash runs the build with "< /dev/null" and every MSYS process
# of the build inherits that, not the console. Save-ConsoleInputMode /
# Restore-ConsoleInputMode (aitools-lib.ps1) put the mode back afterwards (the
# outer bash.exe still starts on the console; no-op without a console).
# Relayed (Invoke-NativeRelayed -SummaryTool "build-deploy" -Quiet): build-deploy
# logs through the library itself (every line in deploy.log), the relay shows only
# its warn and error lines, and a failed build is one error, recorded by the relay
# when the build recorded none.
$consoleInMode = Save-ConsoleInputMode
try {
    if ($buildUserRepo) { $env:AITOOLS_USER_REPO_PATH = $buildUserRepo }
    $buildRelay = Invoke-NativeRelayed -Label "Step 2: build-deploy.sh" -FilePath $bashExe -ArgumentList @("-c", 'exec bash "$0" < /dev/null', "$unixRepoPath/scripts/build-deploy.sh") -SummaryTool "build-deploy" -Quiet
} finally {
    $env:AITOOLS_USER_REPO_PATH = $prevUserRepoEnv
    $null = Restore-ConsoleInputMode $consoleInMode "build-deploy"
}
if ($buildRelay -eq 0) {
    LogOk "Rebuilt"
} else {
    # Counted and, when needed, recorded by the relay; the run stops here
    Complete-AitSummary
    exit 1
}

# Check if repo has a different deploy list than the running binary.
# If so, self-update and re-exec so Deploy-Configs uses the current list.
# Cost when lists match: one string comparison (~0ms). No extra work.
$repoAitools = Join-Path $repoPath "scripts\aitools.ps1"
if (Test-Path $repoAitools) {
    $_repoList = (Select-String -Path $repoAitools -Pattern 'deployScripts\s*=\s*@\(' | Select-Object -Last 1)
    $_selfList = (Select-String -Path $PSCommandPath -Pattern 'deployScripts\s*=\s*@\(' | Select-Object -Last 1)
    if ($_repoList -and $_selfList -and $_repoList.Line.Trim() -ne $_selfList.Line.Trim()) {
        Log "Deploy script list changed -- reloading entry point"
        # Validate syntax before overwriting
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($repoAitools, [ref]$null, [ref]$parseErrors)
        if ($parseErrors.Count -eq 0) {
            $newVersion = Get-RepoVersion $repoPath
            $srcContent = Get-Content $repoAitools -Raw
            $stampedContent = $srcContent -replace '^\$AITOOLS_INSTALLED_VERSION = ".*"', "`$AITOOLS_INSTALLED_VERSION = `"$newVersion`""
            $installedPath = Join-Path $env:USERPROFILE ".local\bin\aitools.ps1"
            [System.IO.File]::WriteAllText($installedPath, $stampedContent, [System.Text.UTF8Encoding]::new($false))
            $env:AITOOLS_PREBUILD_DONE = "1"
            if ($pulledUpdates) { $env:AITOOLS_PULLED_UPDATES = "1" }
            # The reloaded entry point keeps this run's summary file and, when this
            # script created it, draws it (X2: Start-AitSummary above)
            if ($script:AitLibSummaryOwner) { $env:AITOOLS_SUMMARY_OWNER_HANDOFF = "1" }
            & $installedPath @PSBoundParameters
            exit $LASTEXITCODE
        } else {
            foreach ($err in $parseErrors) {
                LogDetail "aitools.ps1 parse: line $($err.Extent.StartLineNumber): $($err.Message)"
            }
            LogWarn "Repo scripts/aitools.ps1 has parse errors -- continuing with current list (see $logFile)"
        }
    }
}

}  # _prebuildDone

# Overall exit status: any failed installer/deploy step makes `aitools` exit non-zero
$overallRc = 0

if ($doInstall) {
    # --- install: pull + rebuild + run installer (includes deploy) ---
    Log "Step 3/$steps`: Running installer"
    $installerArgs = @{}
    if ($SkipGhAuth) { $installerArgs["SkipGhAuth"] = $true }
    if ($SkipDriveDetection) { $installerArgs["SkipDriveDetection"] = $true }
    if ($ReposPath) { $installerArgs["ReposPath"] = $ReposPath }
    # Interactive iff run from a console: the installer and its setup scripts decide
    # for themselves. -Force makes every review prompt take the source version
    # (backup kept), console or not.
    if ($Force) { $env:AITOOLS_FORCE = "1" }
    # In-process and relayed (Invoke-ChildRelayed "aitools install"
    # -AbortAsWarning): its lines reach the console and, mirrored by this outermost
    # relay, deploy.jsonl (inside the relay the installer writes no records of its
    # own: logging.md 8.3); its prompts read and write the console directly (gh auth
    # login through Start-Process); it records into this run's summary file and
    # draws nothing. A failed installer (exit code or throw) is one error of this
    # run (recorded by the relay only when the installer recorded none); its
    # [x]abort (exit 2) was recorded inside it, once, as a warning.
    $installerRc = 0
    if ((Invoke-ChildRelayed "Step 3: aitools-install.ps1" "$repoPath\scripts\aitools-install.ps1" $installerArgs "aitools install" -AbortAsWarning) -ne 0) {
        $installerRc = $script:AitLibChildRc
        if ($installerRc -eq 0) { $installerRc = 1 }   # error lines with exit 0: a failure
    }
    if (Test-Path Env:\AITOOLS_FORCE) { Remove-Item Env:\AITOOLS_FORCE }
    Write-Host ""
    # Exit 2 = the user chose [x]abort at a review menu (D-TS13): the run stops
    if ($installerRc -eq 2) {
        Log "Installer aborted by user at a review menu -- run stopped (exit 2)"
        Complete-AitSummary
        exit 2
    }
    if ($installerRc -eq 0) {
        LogOk "All up to date ($(Get-RepoVersion $repoPath))"
        # Session archive hint (after final status line): a hint, not a warning
        $userRepo = Read-ConfigKey -File $configFile -Key "userRepoPath"
        if (-not $userRepo) {
            Log "hint: To archive sessions across machines, run 'aitools user init'."
        }
        Invoke-ProfileCheck -Mode "interactive"
    } else {
        # Counted (and, when needed, recorded) by the relay
        $overallRc = 1
    }

} elseif ($doGitpull) {
    # --- gitpull: pull + rebuild + deploy + changelog + version tag ---
    Log "Step 3/$steps`: Deploying configurations"
    $deployRc = Deploy-Configs (Join-Path $repoPath "scripts")
    # [x]abort in deploy-harness (D-TS13): show what ran and stop with exit 2
    if ($script:deployAborted) {
        Complete-AitSummary
        exit 2
    }
    if ($deployRc -eq 0) {
        LogOk "Done"
    } else {
        # The errors were counted and recorded where they happened
        Log "Completed with $deployRc error(s) (see $logFile)"
        $overallRc = 1
    }

    Log "Step 4/$steps`: Tagging version"
    # Skip if HEAD already has a tag (e.g., re-running gitpull without new commits)
    $existing = git -C $repoPath describe --tags --match "v*" --exact-match HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $existing) {
        LogOk "HEAD already tagged ($existing) -- skipping"
        $tag = $existing
    } else {
        $latestTag = git -C $repoPath describe --tags --match "v*" --abbrev=0 2>$null
        if (-not $latestTag) { $latestTag = "v0.0.0" }
        if ($gitpullPatch) {
            # Patch bump: v0.14.0 -> v0.14.1
            $parts = $latestTag.TrimStart("v").Split(".")
            $parts[2] = [string]([int]$parts[2] + 1)
            $tag = "v" + ($parts -join ".")
        } else {
            # Minor bump: v0.14.0 -> v0.15.0 (existing default)
            $latestMinor = [int](($latestTag -replace '^v0\.(\d+)\..*', '$1'))
            $nextMinor = $latestMinor + 1
            $tag = "v0.${nextMinor}.0"
        }
        # Release notes gate: require a matching entry before tagging
        $tagShort = $tag -replace '\.0$', ''  # v0.18.0 -> v0.18, v0.18.1 stays v0.18.1
        $rnFile = Join-Path $repoPath "RELEASE_NOTES.md"
        $tagEsc = [regex]::Escape($tag)
        $tagShortEsc = [regex]::Escape($tagShort)
        $rnMatch = $false
        if (Test-Path $rnFile) {
            $rnMatch = (Select-String -Path $rnFile -Pattern "^## $tagEsc |^## $tagShortEsc " -Quiet) -eq $true
        }
        if (-not $rnMatch) {
            $today = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd")
            LogWarn "RELEASE_NOTES.md has no entry for $tag -- skipping tag"
            Log "Add a '## $tag -- Title ($today)' section first"
            $tag = "(skipped)"
        } else {
            git -C $repoPath tag $tag
            $pushResult = git -C $repoPath push origin $tag 2>&1 | Out-String
            $pushRc = $LASTEXITCODE
            if ($pushRc -eq 0) {
                LogOk "Tagged $tag"
            } else {
                # Get-AitErrorReason logs git's output as detail lines
                LogWarn "Tagged $tag (local only -- push failed): $(Get-AitErrorReason -Output $pushResult -ExitCode $pushRc)"
            }
        }
    }

    if ($pulledUpdates) {
        LogOk "Updated and deployed ($tag)"
        # Show date-formatted changelog (no hashes)
        Push-Location $repoPath
        git log --format='  %ad  %s' --date=short ORIG_HEAD..HEAD 2>$null | ForEach-Object { Write-Host $_ }
        Pop-Location
    } else {
        LogOk "Deployed ($tag)"
    }

} else {
    # --- no-args: quiet pull + rebuild + deploy ---
    Log "Step 3/$steps`: Deploying configurations"
    $deployRc = Deploy-Configs (Join-Path $repoPath "scripts")
    # [x]abort in deploy-harness (D-TS13): show what ran and stop with exit 2
    if ($script:deployAborted) {
        Complete-AitSummary
        exit 2
    }
    if ($deployRc -eq 0) {
        LogOk "Done"
    } else {
        # The errors were counted and recorded where they happened
        Log "Completed with $deployRc error(s) (see $logFile)"
        $overallRc = 1
    }

    LogOk "Configs deployed ($(Get-RepoVersion $repoPath))"

    Invoke-ProfileCheck -Mode "interactive"

    # Session archive hook (after the final status line, before the panel)
    $settingsFile = Join-Path $env:USERPROFILE ".claude\settings.json"
    $hookInstalled = $false
    if (Test-Path $settingsFile) {
        $settingsContent = Get-Content $settingsFile -Raw -ErrorAction SilentlyContinue
        if ($settingsContent -and $settingsContent -match 'dispatch\.py|session-archive\.sh') {
            $hookInstalled = $true
        }
    }
    if ($hookInstalled) {
        $userRepo = Read-ConfigKey -File $configFile -Key "userRepoPath"
        if (-not $userRepo) {
            Write-AitAction "claude hooks" "session archive hook installed but inactive: userRepoPath not configured -- run: aitools user init" "Run: aitools user init (activates session archiving)"
        }
    } else {
        # A hint, not a warning
        Log "hint: session archive hook not installed. Run 'aitools user init' to set up."
    }
}

# Self-update: bake version into installed copy AFTER installer
$newVersion = Get-RepoVersion $repoPath

# Update PS1 copy (validate syntax on current PS version before overwriting)
$aitoolsSrc = Join-Path $repoPath "scripts\aitools.ps1"
$aitoolsDst = Join-Path $env:USERPROFILE ".local\bin\aitools.ps1"
if (Test-Path $aitoolsSrc) {
    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($aitoolsSrc, [ref]$null, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) {
        foreach ($err in $parseErrors) {
            LogDetail "aitools.ps1 parse: line $($err.Extent.StartLineNumber): $($err.Message)"
        }
        LogWarn "skipping PS1 self-update (new aitools.ps1 has parse errors on this PowerShell version; see $logFile)"
    } else {
        $srcContent = Get-Content $aitoolsSrc -Raw
        $stampedContent = $srcContent -replace '^\$AITOOLS_INSTALLED_VERSION = ".*"', "`$AITOOLS_INSTALLED_VERSION = `"$newVersion`""
        [System.IO.File]::WriteAllText($aitoolsDst, $stampedContent, [System.Text.UTF8Encoding]::new($false))
    }
}

# Update bash copy (keeps both in sync when PS1 is invoked directly)
$bashSrc = Join-Path $repoPath "scripts\aitools"
$bashDst = Join-Path $env:USERPROFILE ".local\bin\aitools"
if (Test-Path $bashSrc) {
    $bashContent = Get-Content $bashSrc -Raw
    $bashStamped = $bashContent -replace '^AITOOLS_INSTALLED_VERSION=".*"', "AITOOLS_INSTALLED_VERSION=`"$newVersion`""
    [System.IO.File]::WriteAllText($bashDst, $bashStamped, [System.Text.UTF8Encoding]::new($false))
}

# The panel, only when this script created the run summary file (Start-AitSummary)
Complete-AitSummary

$relayPrompt = Join-Path $repoPath "scripts\relay-outbound-prompt.ps1"
if (Test-Path $relayPrompt) {
    . $relayPrompt
    $relayRc = Invoke-RelayOutboundPrompt -RepoPath $repoPath
    if ($relayRc -eq 2) { exit 2 }
}

Remove-Item Env:\AITOOLS_RUN_ID -ErrorAction SilentlyContinue

exit $overallRc
