# setup-user-mcp.ps1 — Installs/updates user-level MCP servers for Claude Code and Antigravity on Windows
# Safe to re-run — checks existing config, only updates when changed or -Force used.
#
# Registers/reconciles all three managed servers (chrome-devtools / chrome-devtools-mcp,
# vercel, webflow) independently for each installed harness:
#   - Claude Code (when `claude` CLI is on PATH): via `claude mcp add --scope user`
#   - Antigravity (when `~\.gemini\config` exists or `agy` CLI is on PATH):
#     read-then-merge into `~\.gemini\config\mcp_config.json` via aitools-lib
#     (`Invoke-AntigravityMcpReconcile`), with 3-state enabled-plugin collision guard.
#
# Managed fields:
#   - Claude Code: user-scope MCP registrations (chrome-devtools, vercel, webflow)
#   - Antigravity (~\.gemini\config\mcp_config.json):
#     mcpServers.chrome-devtools-mcp (dedupes legacy mcpServers.chrome-devtools),
#     mcpServers.vercel, mcpServers.webflow (unless owned by an enabled plugin)
# Preserved:
#   - ~\.claude\settings.json (not touched here; reconciled by setup-user-settings)
#   - ~\.gemini\config\config.json (read-only inspection only; never modified)
#   - All unmanaged mcpServers entries, user disabled toggles, user extra CLI flags
#     on chrome-devtools-mcp, and all other top-level keys in mcp_config.json
# Registry metadata: managed via the /tool-registry skill.

# --- BEGIN mcp body (extracted by build-deploy) ---
param(
    [switch]$DryRun,
    [switch]$Force
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }
if ($env:AITOOLS_FORCE -eq "1") { $Force = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-user-mcp"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# --- Detect installed harnesses independently ---
# Get-Command exempt: command-existence check; the branch is the fallback
$hasClaude = [bool](Get-Command claude -ErrorAction SilentlyContinue)
$hasAntigravity = Test-AntigravityInstalled

if (-not $hasClaude -and -not $hasAntigravity) {
    Write-AitError "claude mcp" "MCP servers not registered" "'claude' CLI not found in PATH and Antigravity not detected -- install Claude Code (https://claude.ai/download) or Antigravity first"
    exit 1
}

# Check that Node.js is available (required for Chrome DevTools MCP)
# Get-Command exempt: command-existence check; the branch is the fallback
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    if ($hasClaude) {
        Write-AitError "claude mcp" "MCP servers not registered" "Node.js not found -- install it with aitools install or from https://nodejs.org"
    }
    if ($hasAntigravity) {
        Write-AitError "antigravity mcp" "MCP servers not configured" "Node.js not found -- install it with aitools install or from https://nodejs.org"
    }
    exit 1
} else {
    $nodeVersion = (node --version)
    LogOk "Node.js $nodeVersion found"
}

# =========================================================================
# 1. Claude Code MCP (when claude CLI is installed)
# =========================================================================
if ($hasClaude) {
    $claudeErrorsBefore = $errors

    # Optional profile.json mcp.chromeDevtoolsArgs
    $profileExtraArgs = Get-McpProfileChromeDevtoolsArgs
    $chromeAddArgs = @("chrome-devtools", "--scope", "user", "cmd", "/c", "npx", $script:McpChromeDevtoolsPkg, "--", "--isolated")
    $chromeExpectedParts = @("cmd", "/c", "npx", $script:McpChromeDevtoolsPkg, "--isolated")
    foreach ($parg in @($profileExtraArgs)) {
        if ($parg -and ($chromeExpectedParts -cnotcontains $parg)) {
            $chromeAddArgs += $parg
            $chromeExpectedParts += $parg
        }
    }
    $chromeExpected = ($chromeExpectedParts -join " ")

    # --- Check existing MCP server configs via claude mcp list ---
    $mcpCurrent = @{}

    $savedClaudeCode = $env:CLAUDECODE
    if (Test-Path Env:\CLAUDECODE) { Remove-Item Env:\CLAUDECODE }

    # stderr is captured with the output (2>&1) and split off by type: only stdout is
    # parsed by the `name: details - status` pattern below; stderr is the reason.
    $mcpListErr = $null
    $mcpListErrRecord = $null
    try {
        $listAll = @(& claude mcp list 2>&1)
        $mcpListRc = $LASTEXITCODE
        $mcpListOutput = @($listAll | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
        $mcpListErr = @($listAll | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
    } catch {
        $mcpListOutput = $null
        $mcpListRc = 1
        $mcpListErrRecord = $_
    }

    if ($savedClaudeCode) {
        $env:CLAUDECODE = $savedClaudeCode
    }

    if ($mcpListRc -eq 0 -and $mcpListOutput) {
        foreach ($line in $mcpListOutput) {
            $clean = $line -replace '\e\[[0-9;]*m', ''
            if ($clean -match '^(.+?):\s+(.+)\s+-\s+.+$') {
                $name = $Matches[1]
                $details = $Matches[2] -replace '\s+\(HTTP\)$', ''
                $details = $details.TrimEnd()
                $mcpCurrent[$name] = $details
            }
        }
        LogOk "Checked existing MCP config ($($mcpCurrent.Count) servers found)"
    } else {
        # The reason: the exception, else the command's stderr, else its stdout
        # (Get-AitErrorReason logs it as detail)
        $listReasonOut = if ($mcpListErr) { $mcpListErr } else { $mcpListOutput }
        Write-AitWarn "claude mcp" "could not read the MCP server list -- re-adding all servers: $(Get-AitErrorReason -Output $listReasonOut -ExitCode $mcpListRc -ErrorRecord $mcpListErrRecord)"
    }

    function Test-ServerConfigMatches {
        param([string]$Name, [string]$Expected)
        $current = $mcpCurrent[$Name]
        return ($null -ne $current -and $current -eq $Expected)
    }

    # --- Add all three MCP servers at user scope ---
    function Add-McpServer {
        param(
            [string]$Name,
            [string[]]$AddArgs
        )

        # Unset CLAUDECODE to allow running inside a Claude Code session
        $savedClaudeCode = $env:CLAUDECODE
        if (Test-Path Env:\CLAUDECODE) { Remove-Item Env:\CLAUDECODE }

        # Remove existing (ignore errors if not found)
        $removeResult = claude mcp remove $Name --scope user 2>&1
        if ($LASTEXITCODE -eq 0) {
            Log "Removed existing $Name config"
        }

        Log "Adding $Name..."
        $addResult = @(& claude mcp add @AddArgs 2>&1)
        $addRc = $LASTEXITCODE
        if ($addRc -eq 0) {
            foreach ($l in $addResult) { if ("$l".Trim()) { LogDetail "claude mcp add $Name`: $l" } }
            LogOk "$Name configured"
            $script:mcpChanged = $true
        } else {
            # Get-AitErrorReason logs the output as detail lines
            Write-AitError "claude mcp" "claude mcp add $Name failed" (Get-AitErrorReason -Output $addResult -ExitCode $addRc)
        }

        # Restore CLAUDECODE
        if ($savedClaudeCode) {
            $env:CLAUDECODE = $savedClaudeCode
        }
    }

    $mcpChanged = $false
    Log "Setting up MCP servers for Claude Code (user scope)..."

    # Chrome DevTools -- local stdio server via npx (Windows needs cmd /c wrapper)
    if ($Force) {
        if ($DryRun) {
            Log "[DRY RUN] Would re-add MCP server: chrome-devtools (-Force)"
        } else {
            Add-McpServer -Name "chrome-devtools" -AddArgs $chromeAddArgs
        }
    } elseif (Test-ServerConfigMatches "chrome-devtools" $chromeExpected) {
        LogOk "chrome-devtools already configured, skipping (use -Force to re-add)"
    } else {
        if ($DryRun) {
            Log "[DRY RUN] Would add MCP server: chrome-devtools (stdio: $chromeExpected)"
        } else {
            Add-McpServer -Name "chrome-devtools" -AddArgs $chromeAddArgs
        }
    }

    # Vercel -- remote HTTP server
    if ($Force) {
        if ($DryRun) {
            Log "[DRY RUN] Would re-add MCP server: vercel (-Force)"
        } else {
            Add-McpServer -Name "vercel" -AddArgs @("--transport", "http", "--scope", "user", "vercel", $script:McpUrlVercel)
        }
    } elseif (Test-ServerConfigMatches "vercel" $script:McpUrlVercel) {
        LogOk "vercel already configured, skipping (use -Force to re-add)"
    } else {
        if ($DryRun) {
            Log "[DRY RUN] Would add MCP server: vercel (http)"
        } else {
            Add-McpServer -Name "vercel" -AddArgs @("--transport", "http", "--scope", "user", "vercel", $script:McpUrlVercel)
        }
    }

    # Webflow -- remote HTTP server
    if ($Force) {
        if ($DryRun) {
            Log "[DRY RUN] Would re-add MCP server: webflow (-Force)"
        } else {
            Add-McpServer -Name "webflow" -AddArgs @("--transport", "http", "--scope", "user", "webflow", $script:McpUrlWebflow)
        }
    } elseif (Test-ServerConfigMatches "webflow" $script:McpUrlWebflow) {
        LogOk "webflow already configured, skipping (use -Force to re-add)"
    } else {
        if ($DryRun) {
            Log "[DRY RUN] Would add MCP server: webflow (http)"
        } else {
            Add-McpServer -Name "webflow" -AddArgs @("--transport", "http", "--scope", "user", "webflow", $script:McpUrlWebflow)
        }
    }

    if ($DryRun) {
        Log "[DRY RUN] Would configure user-level MCP (chrome-devtools, vercel, webflow)"
    } else {
        LogOk "User-level MCP configured (chrome-devtools, vercel, webflow)"
        if ($errors -eq $claudeErrorsBefore) {
            Write-Summary "OK" "claude mcp" $(if ($mcpChanged) { "configured" } else { "verified" })
        }
    }
    Log "To check status: aitools mcp"
} else {
    Log "Claude CLI not found -- skipping Claude Code MCP (Antigravity detected)"
    Write-Summary "OK" "claude mcp" "n/a (not installed)"
}

# =========================================================================
# 2. Antigravity MCP (~\.gemini\config\mcp_config.json, when detected)
# =========================================================================
if ($hasAntigravity) {
    Log "Setting up MCP servers for Antigravity (user scope)..."
    $null = Invoke-AntigravityMcpReconcile -GeminiConfigDir (Get-AntigravityConfigDir) -DryRun:$DryRun -Force:$Force
} else {
    Log "Antigravity not detected (~\.gemini\config absent, agy not on PATH) -- skipping Antigravity MCP"
    Write-Summary "OK" "antigravity mcp" "n/a (not installed)"
}

# --- Settings.json: not managed here ---
# This script no longer writes ~\.claude\settings.json. Permission rules
# (allow/ask/deny) are profile-sourced and reconciled by setup-user-settings
# against profile.json. Obsolete deny rules (MCP(vercel)/MCP(webflow)/
# Agent(claude-code-guide)) are purged there.

# Display cloud MCP servers configured at claude.ai.
# Silent no-op if claude CLI unavailable or no cloud servers found.
function Show-CloudMcpStatus {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { return }
    $savedClaudeCode = $env:CLAUDECODE
    if (Test-Path Env:\CLAUDECODE) { Remove-Item Env:\CLAUDECODE }
    try {
        $savedEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $raw = claude mcp list 2>$null
        [Console]::OutputEncoding = $savedEncoding
    } catch { $raw = $null }
    if ($savedClaudeCode) { $env:CLAUDECODE = $savedClaudeCode }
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
    Log "Cloud MCP servers (configured at claude.ai):"
    foreach ($entry in $entries) {
        $pad = if ($entry.Name.Length -lt 24) { " " * (24 - $entry.Name.Length) } else { " " }
        Log "  $($entry.Name)$pad$($entry.Status)"
    }
}

# --- END mcp body (extracted by build-deploy) ---

# --- BEGIN exit (extracted by build-deploy) ---
if ($errors -gt 0) {
    Log "FAILED with $errors error(s). See log: $logFile" "error"
    exit 1
} elseif ($warnings -gt 0) {
    Show-CloudMcpStatus
    Log "COMPLETED with $warnings warning(s)" "warn"
    exit 0
} else {
    Show-CloudMcpStatus
    Log "COMPLETED successfully" "ok"
    exit 0
}
# --- END exit (extracted by build-deploy) ---
