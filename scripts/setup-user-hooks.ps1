# setup-user-hooks.ps1 -- Register multi-harness aitools hooks from ~/.aitools/hooks/ (Windows)
# Safe to re-run -- read-then-merge with backups, idempotent when configs are up to date.
# Platform: Windows. On macOS/Linux, use setup-user-hooks.sh.
# Tool registry metadata: managed via the /tool-registry skill.
# Windows Antigravity config path (%USERPROFILE%\.gemini\config) is # UNVERIFIED pending Windows 11 trial.
#
# Unified aitools-lib wrapper over %USERPROFILE%\.aitools\bin\register-hooks.py (Q-HAK-2, HAK-9).
# Deterministic deployment order (Q-HAK-4): deploy-harness MUST run first to populate
# %USERPROFILE%\.aitools\hooks\hooks-manifest.json and %USERPROFILE%\.aitools\bin\register-hooks.py;
# if any prerequisite is missing, this script records an ERROR via Write-AitError and exits 1
# without touching any harness config file.
#
# Managed fields (read-then-merge; all other keys and user hooks preserved):
#   - Claude Code (%USERPROFILE%\.claude\settings.json): aitools-managed command handlers under hooks.*
#   - Antigravity (%USERPROFILE%\.gemini\config\hooks.json, single global target per RFI 1d6c-19):
#       aitools-* hook groups only (never creates .gemini\config, never touches
#       config.json or mcp_config.json, never writes plugin-root hooks.json)
#   - Cursor (%USERPROFILE%\.cursor\hooks.json): version and aitools-managed entries under hooks.*
#   - OpenCode V2 (%USERPROFILE%\.config\opencode\plugins\aitools\{index.ts,package.json}):
#       thin async TypeScript plugin auto-discovered by OpenCode V2 (never creates
#       .config\opencode or .opencode\, never touches opencode.json)
#   - Legacy %USERPROFILE%\.claude\hooks\: backs up and removes only manifest retired/migrated files;
#       user-created hooks are preserved and offered for dotprofile adoption interactively.
# Preserved: permissions, enabledPlugins, all non-hook top-level keys, and user hooks.
#
# Usage: setup-user-hooks.ps1 [-DryRun] [-Force] [-Harness <csv>|-Harnesses <csv>] [-Help]

# --- BEGIN hooks body (extracted by build-deploy) ---
param(
    [switch]$DryRun,
    [switch]$Force,
    [Alias("Harnesses")]
    [string]$Harness = "auto",
    [switch]$Help
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }
if ($env:AITOOLS_FORCE -eq "1") { $Force = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-user-hooks"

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
    Write-AitError "claude hooks" "bad arguments" "unknown option: $($args -join ' ') (see -Help)"
    exit 1
}
if (-not $Harness -or -not $Harness.Trim()) {
    $Harness = "auto"
}
if ($Force) { $env:AITOOLS_FORCE = "1" }
if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# --- Deterministic deployment order check (Q-HAK-4) ---
$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$aitoolsDir = Join-Path $homeDir ".aitools"
$hooksRoot = Join-Path $aitoolsDir "hooks"
$manifestPath = Join-Path $hooksRoot "hooks-manifest.json"
$registerScript = Join-Path (Join-Path $aitoolsDir "bin") "register-hooks.py"

if (-not (Test-Path -LiteralPath $hooksRoot -PathType Container)) {
    Write-AitError "claude hooks" "deploy-harness must run before setup-user-hooks" "missing hooks directory: $hooksRoot"
    exit 1
}
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Write-AitError "claude hooks" "deploy-harness must run before setup-user-hooks" "missing hook manifest: $manifestPath"
    exit 1
}
if (-not (Test-Path -LiteralPath $registerScript -PathType Leaf)) {
    Write-AitError "claude hooks" "deploy-harness must run before setup-user-hooks" "missing registration engine: $registerScript"
    exit 1
}

# --- Resolve absolute non-shim Python 3.10+ interpreter ---
function Resolve-AitoolsPython310 {
    $shimPattern = '(?i)(^|[\\/])(WindowsApps|System32|Sysnative)([\\/]|$)'
    $candidates = @()

    foreach ($cmdName in @("python", "python3")) {
        $found = @(Get-Command $cmdName -CommandType Application -All -ErrorAction SilentlyContinue)
        if ($found.Count -gt 0) {
            foreach ($item in $found) {
                if ($item.Source -and ($candidates -notcontains $item.Source)) {
                    $candidates += $item.Source
                }
            }
        }
    }

    $pyLauncher = Get-Command py -CommandType Application -ErrorAction SilentlyContinue
    if ($pyLauncher -and $pyLauncher.Source) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $pyExe = (& $pyLauncher.Source -3 -c "import sys; print(sys.executable)" 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -eq 0 -and $pyExe -and ($candidates -notcontains $pyExe)) {
                $candidates += $pyExe
            }
        } catch {
            LogDetail "py -3 probe failed: $($_.Exception.Message)"
        } finally {
            $ErrorActionPreference = $prevEap
        }
    }

    foreach ($cand in $candidates) {
        if (-not $cand -or ($cand -match $shimPattern)) { continue }
        if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $resolved = ""
        $probeRc = 1
        try {
            $resolved = (& $cand -c "import os, sys; sys.exit(1) if sys.version_info < (3, 10) else print(os.path.realpath(sys.executable))" 2>$null | Out-String).Trim()
            $probeRc = $LASTEXITCODE
        } catch {
            LogDetail "python probe failed for ${cand}: $($_.Exception.Message)"
            $probeRc = 1
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($probeRc -ne 0 -or -not $resolved) { continue }
        if ($resolved -match $shimPattern) { continue }
        if (Test-Path -LiteralPath $resolved -PathType Leaf) {
            return $resolved
        }
    }
    return $null
}

$pythonExe = Resolve-AitoolsPython310
if (-not $pythonExe) {
    Write-AitError "claude hooks" "python 3.10+ required for hook registration" "no non-shim Python 3.10+ interpreter found (WindowsApps/System32/Sysnative shims rejected)"
    exit 1
}
LogDetail "Using Python 3.10+ interpreter: $pythonExe"

# --- Antigravity presence detection (PR #213 aitools-lib helpers) ---
# Never creates %USERPROFILE%\.gemini\config and never touches config.json or mcp_config.json.
$agyConfigDir = Get-AntigravityConfigDir
if (Test-AntigravityInstalled) {
    Log "Antigravity detected (config dir: $agyConfigDir)"
} else {
    LogDetail "Antigravity not detected ($agyConfigDir)"
}

function Get-HookToolName([string]$HarnessId) {
    if ($HarnessId -eq "claude-code") { return "claude hooks" }
    return "$HarnessId hooks"
}

function Get-HookMsgToolName([string]$Message) {
    $low = $Message.ToLowerInvariant()
    if ($low.StartsWith("antigravity:")) { return "antigravity hooks" }
    if ($low.StartsWith("cursor:")) { return "cursor hooks" }
    if ($low.StartsWith("opencode:")) { return "opencode hooks" }
    if ($low.StartsWith("grok-tui:")) { return "grok-tui hooks" }
    if ($low.StartsWith("codex:")) { return "codex hooks" }
    if ($low.StartsWith("gemini-cli:")) { return "gemini-cli hooks" }
    return "claude hooks"
}

# --- Invoke %USERPROFILE%\.aitools\bin\register-hooks.py ---
$regSummaryFile = $null
try {
    $regSummaryFile = [System.IO.Path]::GetTempFileName()
} catch {
    Write-AitError "claude hooks" "hook registration failed" (Get-AitErrorReason -ErrorRecord $_)
    exit 1
}

$regArgs = @(
    $registerScript,
    "--hooks-root", $hooksRoot,
    "--python", $pythonExe,
    "--harnesses", $Harness,
    "--summary-file", $regSummaryFile
)
if ($DryRun) { $regArgs += "--dry-run" }
if ($Force) { $regArgs += "--force" }

$prevAgyEnv = [Environment]::GetEnvironmentVariable("AITOOLS_ANTIGRAVITY_CONFIG_DIR")
$prevHomeEnv = [Environment]::GetEnvironmentVariable("HOME")
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$regOut = ""
$regRc = 1
try {
    $env:AITOOLS_ANTIGRAVITY_CONFIG_DIR = $agyConfigDir
    $env:HOME = $homeDir
    $regOut = (& $pythonExe @regArgs 2>&1 | Out-String)
    $regRc = $LASTEXITCODE
} catch {
    $regOut = "$($_.Exception.Message)"
    $regRc = 1
} finally {
    [Environment]::SetEnvironmentVariable("AITOOLS_ANTIGRAVITY_CONFIG_DIR", $prevAgyEnv)
    [Environment]::SetEnvironmentVariable("HOME", $prevHomeEnv)
    $ErrorActionPreference = $prevEap
}

$summaryObj = $null
if (Test-Path -LiteralPath $regSummaryFile -PathType Leaf) {
    try {
        $rawSummary = [System.IO.File]::ReadAllText($regSummaryFile, [System.Text.UTF8Encoding]::new($false))
        if ($rawSummary.Trim()) {
            $summaryObj = $rawSummary | ConvertFrom-Json -ErrorAction Stop
        }
    } catch {
        LogDetail "register-hooks summary parse failed: $($_.Exception.Message)"
        $summaryObj = $null
    }
    Remove-Item -LiteralPath $regSummaryFile -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $regSummaryFile) {
        LogDetail "Could not remove temporary summary file: $regSummaryFile"
    }
}

if ($null -eq $summaryObj) {
    Write-AitError "claude hooks" "hook registration failed (exit $regRc)" (Get-AitErrorReason -Output $regOut -ExitCode $regRc)
} else {
    $isDry = [bool]$summaryObj.dry_run
    if ($summaryObj.harnesses) {
        foreach ($prop in $summaryObj.harnesses.PSObject.Properties) {
            $hid = $prop.Name
            $info = $prop.Value
            if ($null -eq $info) { continue }
            $hTool = Get-HookToolName $hid
            $hStatus = [string]$info.status
            $hCfg = [string]$info.config_path
            switch ($hStatus) {
                { $_ -in @("added", "updated", "verified") } {
                    if ($isDry) {
                        Log "[DRY RUN] $hid hooks ($hStatus): $hCfg"
                        Write-Summary "OK" $hTool "dry-run: $hStatus"
                    } else {
                        LogOk "$hid hooks ${hStatus}: $hCfg"
                        Write-Summary "OK" $hTool $hStatus
                    }
                }
                "skipped" {
                    if ($hCfg) { Log "$hid hooks skipped ($hCfg)" } else { Log "$hid hooks skipped" }
                    Write-Summary "OK" $hTool "n/a (skipped)"
                }
                "error" {
                    LogDetail "register-hooks: $hid reported error status"
                }
                default {
                    LogDetail "register-hooks: $hid status=$hStatus"
                }
            }
        }
    }

    foreach ($remName in @($summaryObj.removed)) {
        if (-not $remName) { continue }
        if ($isDry) {
            Log "[DRY RUN] Would back up and remove legacy hook: $remName"
        } else {
            LogOk "Removed legacy hook: $remName"
            Write-Summary "DETAIL" "claude hooks" "removed legacy: $remName"
        }
    }

    foreach ($actMsg in @($summaryObj.actions)) {
        if (-not $actMsg) { continue }
        LogDetail "register-hooks: $actMsg"
    }

    foreach ($userAct in @($summaryObj.user_actions)) {
        if (-not $userAct) { continue }
        Write-Summary "ACTION" "" ([string]$userAct)
    }

    foreach ($warnMsg in @($summaryObj.warnings)) {
        if (-not $warnMsg) { continue }
        $wStr = [string]$warnMsg
        Write-AitWarn (Get-HookMsgToolName $wStr) $wStr
    }

    $regErrorCount = 0
    foreach ($errMsg in @($summaryObj.errors)) {
        if (-not $errMsg) { continue }
        $eStr = [string]$errMsg
        Write-AitError (Get-HookMsgToolName $eStr) "hook registration failed" $eStr
        $regErrorCount++
    }

    if ($regRc -ne 0 -and $regErrorCount -eq 0) {
        Write-AitError "claude hooks" "hook registration failed (exit $regRc)" (Get-AitErrorReason -Output $regOut -ExitCode $regRc)
    }
}

# --- Reverse discovery for unmanaged ~/.claude/hooks/*.sh ---
# Preserves user-created hooks and offers dotprofile adoption interactively.
# Skips dry-run, .bak.* backups, manifest retired/migrated/subprocess filenames,
# and hooks already present in <userRepoPath>\claude\hooks\.
$hooksDir = Join-Path (Join-Path $homeDir ".claude") "hooks"
if (-not $DryRun -and (Test-Path -LiteralPath $hooksDir -PathType Container)) {
    $userRepoPath = ReadConfigKey -File (Join-Path $aitoolsDir "config.json") -Key "userRepoPath"
    $dotprofileHooks = $null
    if ($userRepoPath) {
        $dpHooksPath = Join-Path $userRepoPath "claude\hooks"
        if (Test-Path -LiteralPath $dpHooksPath -PathType Container) {
            $dotprofileHooks = $dpHooksPath
        }
    }

    if ($userRepoPath) {
        $managedNames = @{}
        try {
            $mRaw = [System.IO.File]::ReadAllText($manifestPath, [System.Text.UTF8Encoding]::new($false))
            $mObj = $mRaw | ConvertFrom-Json -ErrorAction Stop
            foreach ($k in @("retired", "migrated_legacy")) {
                if ($mObj.PSObject.Properties.Name -contains $k) {
                    foreach ($item in @($mObj.$k)) {
                        if ($item -is [string] -and $item.Trim()) {
                            $managedNames[(Split-Path -Leaf $item.Trim()).ToLowerInvariant()] = $true
                        }
                    }
                }
            }
            foreach ($h in @($mObj.hooks)) {
                if ($h -and ($h.PSObject.Properties.Name -contains "script") -and $h.script -is [string] -and $h.script.Trim()) {
                    $managedNames[(Split-Path -Leaf $h.script.Trim()).ToLowerInvariant()] = $true
                }
            }
        } catch {
            LogDetail "reverse-discovery: could not read managed names from manifest: $($_.Exception.Message)"
        }

        foreach ($hookFile in @(Get-ChildItem -LiteralPath $hooksDir -Filter "*.sh" -File)) {
            $hookName = $hookFile.Name

            if ($hookName -match '(?i)\.bak\.') { continue }
            if ($managedNames.ContainsKey($hookName.ToLowerInvariant())) { continue }
            if ($dotprofileHooks -and (Test-Path -LiteralPath (Join-Path $dotprofileHooks $hookName) -PathType Leaf)) { continue }

            Log "Found user-created hook: $hookName"
            # Test-InteractiveConsole + Read-MenuChoice (incident #81, GitHub #29):
            # a redirected stdin never prompts. Read-MenuChoice prints the prompt,
            # lowercases the answer, logs it at detail, and re-asks on an empty or
            # unrecognised answer; only EOF takes [s]kip.
            if (-not (Test-InteractiveConsole)) {
                Log "Non-interactive: skipped adoption prompt for $hookName"
                continue
            }
            [Console]::WriteLine("")
            [Console]::WriteLine("  User-created hook detected: $hookName")
            [Console]::WriteLine("  [a]dopt to dotprofile  [s]kip")
            $choice = Read-MenuChoice -Valid @("a", "adopt", "s", "skip") -Default "s" -DefaultDesc "skip" `
                -Context "adopt hook $hookName" -Prompt "  > "
            switch ($choice) {
                { $_ -in @("a", "adopt") } {
                    $errorsBeforeAdopt = $errors
                    $adoptedCount = Adopt-ManagedFile -SourceFile $hookFile.FullName `
                        -Targets @(Join-Path $userRepoPath "claude\hooks\$hookName") -Tool "claude hooks"
                    if (-not $adoptedCount -and $errors -eq $errorsBeforeAdopt) {
                        Write-AitError "claude hooks" "adopt failed: $hookName" "no file adopted"
                    }
                }
                { $_ -in @("s", "skip") } {
                    Log "Skipped adoption of $hookName"
                }
                default {
                    Write-AitWarn "claude hooks" "unexpected answer `"$choice`" at adopt hook $hookName -- adoption skipped"
                }
            }
        }
    }
}
# --- END hooks body (extracted by build-deploy) ---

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
