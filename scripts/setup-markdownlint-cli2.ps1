# setup-markdownlint-cli2.ps1 -- Installs/upgrades markdownlint-cli2 globally on Windows.
# Safe to re-run -- runs `npm install -g markdownlint-cli2@latest` on every run so
# already-installed copies stay current (no silent skip; never uses npx/bunx).
#
# Platform: Windows 11 (environment always local; macOS/Linux live in setup-markdownlint-cli2.sh).
# Install source and platform status: the /tool-registry skill, entry "markdownlint-cli2"
# (official docs: https://github.com/DavidAnson/markdownlint-cli2, verified 2026-12-29).
#
# Usage: setup-markdownlint-cli2.ps1 [-DryRun] [-Help]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_PERSISTENT_PATH    Semicolon-separated PATH override for persistent PATH
#                              verification (default: User + Machine Path env vars).
#   AITOOLS_SKIP_REFRESH_PATH  Set to "1" in isolated tests to skip host registry Refresh-Path.

param(
    [switch]$DryRun,
    [switch]$Help
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-markdownlint-cli2"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($Help) {
    Write-Output "Usage: setup-markdownlint-cli2.ps1 [-DryRun] [-Help]"
    Write-Output ""
    Write-Output "Installs or upgrades markdownlint-cli2 globally via npm on Windows (Node.js >= 22)."
    Write-Output "Safe to re-run -- upgrades on every run; never uses npx/bunx."
    Write-Output ""
    Write-Output "Options:"
    Write-Output "  -DryRun   Preview actions without installing or upgrading (same as AITOOLS_DRY_RUN=1)"
    Write-Output "  -Help     Show this help message and exit 0"
    exit 0
}

# Keep OK status text at or under 30 chars (script-standards.md).
function Format-ShortDetail([string]$Text) {
    if ($Text.Length -gt 30) { return ($Text.Substring(0, 27) + "...") }
    return $Text
}

# Log captured command output to deploy.log as detail lines (blank lines skipped).
function Write-OutputDetail([string]$Label, [string]$Output) {
    foreach ($l in $Output.Split("`n")) {
        if ($l.Trim()) { LogDetail "${Label}: $($l.TrimEnd())" }
    }
}

# Run a native command (or .ps1/.cmd shim) safely under strict ErrorActionPreference /
# PSNativeCommandUseErrorActionPreference so expected non-zero exits (e.g. --help exit 2)
# never throw NativeCommandExitException, restoring caller preferences and resetting LASTEXITCODE.
function Invoke-NativeCapture([string]$Command, [string[]]$Arguments) {
    $prevEap = $ErrorActionPreference
    $hadNativeVar = Test-Path Variable:\PSNativeCommandUseErrorActionPreference
    $prevNativeEap = if ($hadNativeVar) { $PSNativeCommandUseErrorActionPreference } else { $false }
    $ErrorActionPreference = "Continue"
    if ($hadNativeVar) { $PSNativeCommandUseErrorActionPreference = $false }
    $out = ""
    $rc = 0
    try {
        $global:LASTEXITCODE = 0
        $out = & $Command @Arguments 2>&1 | Out-String
        $rc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
        if ($hadNativeVar) { $PSNativeCommandUseErrorActionPreference = $prevNativeEap }
        $global:LASTEXITCODE = 0
    }
    return @{ Output = $out; ExitCode = $rc }
}

# Extract bare semver X.Y.Z from `markdownlint-cli2 --help` (NEVER invoke --version:
# markdownlint-cli2 treats --version as a glob and exits 1; --help exits 2 by design).
# Accepts exit code 0 or 2; returns bare semver or "" on failure.
function Get-MdlintVersion([string]$Bin = "markdownlint-cli2") {
    $res = Invoke-NativeCapture -Command $Bin -Arguments @("--help")
    $out = $res.Output
    $rc = $res.ExitCode
    if ($rc -eq 0 -or $rc -eq 2) {
        if ($out -match '(?m)^markdownlint-cli2 v(\d+\.\d+\.\d+)') {
            return $Matches[1]
        }
    }
    Write-OutputDetail "markdownlint-cli2 --help (exit $rc)" $out
    return ""
}

# Normalize a directory path for case-insensitive Windows comparison.
function Get-NormalizedDir([string]$PathText) {
    if (-not $PathText) { return "" }
    $trimmed = $PathText.Trim().Trim('"').TrimEnd('\', '/')
    if (-not $trimmed) { return "" }
    try {
        $expanded = [Environment]::ExpandEnvironmentVariables($trimmed)
        return ([IO.Path]::GetFullPath($expanded)).TrimEnd('\', '/')
    } catch {
        LogDetail "path normalization fallback ($trimmed): $($_.Exception.Message)"
        return $trimmed
    }
}

# Check whether a directory is present in persistent Windows PATH (case-insensitive).
function Test-InPersistentPath([string]$TargetDir) {
    $persistentRaw = if (Test-Path Env:\AITOOLS_PERSISTENT_PATH) {
        $env:AITOOLS_PERSISTENT_PATH
    } else {
        [Environment]::GetEnvironmentVariable("Path", "User") + ";" + [Environment]::GetEnvironmentVariable("Path", "Machine")
    }
    $targetNorm = Get-NormalizedDir $TargetDir
    if (-not $targetNorm) { return $false }
    foreach ($entry in ($persistentRaw -split ';')) {
        $entryNorm = Get-NormalizedDir $entry
        if ($entryNorm -and ($entryNorm -ieq $targetNorm)) {
            return $true
        }
    }
    return $false
}

# --- Main ---
if ($DryRun) {
    Log "[DRY RUN] Preview mode -- nothing will be installed or upgraded"
    # Get-Command exempt: command-existence check with if/else fallback
    $dryCmd = Get-Command markdownlint-cli2 -ErrorAction SilentlyContinue
    if ($dryCmd) {
        $curVer = Get-MdlintVersion $dryCmd.Source
        $shown = if ($curVer) { $curVer } else { "unknown" }
        Log "[DRY RUN] Would run: npm install -g markdownlint-cli2@latest (current: $shown)"
        Write-Summary "OK" "markdownlint-cli2" "dry-run: would upgrade"
    } else {
        Log "[DRY RUN] Would run: npm install -g markdownlint-cli2@latest"
        Write-Summary "OK" "markdownlint-cli2" "dry-run: would install"
    }
} else {
    $prereqsOk = $true

    # Guard Node.js presence and major version >= 22 (engines.node >= 22)
    # Get-Command exempt: command-existence check with if/else fallback
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        $prereqsOk = $false
        Write-AitError "markdownlint-cli2" "Node.js not found" "node is not on PATH -- Node.js >= 22 is required (aitools install Step 6)"
        Write-Summary "ACTION" "" "Install Node.js >= 22 and re-run aitools install"
    } else {
        $nodeRes = Invoke-NativeCapture -Command "node" -Arguments @("--version")
        $nodeVerOut = $nodeRes.Output
        $nodeVerRc = $nodeRes.ExitCode
        if ($nodeVerRc -ne 0 -or ($nodeVerOut -notmatch 'v?(\d+)\.\d+\.\d+')) {
            $prereqsOk = $false
            Write-AitError "markdownlint-cli2" "Node.js version check failed" (Get-AitErrorReason -Output $nodeVerOut -ExitCode $nodeVerRc)
        } elseif ([int]$Matches[1] -lt 22) {
            $prereqsOk = $false
            $nodeVerClean = $nodeVerOut.Trim()
            Write-AitError "markdownlint-cli2" "Node.js >= 22 required" "found Node.js $nodeVerClean (markdownlint-cli2 requires Node.js >= 22)"
            Write-Summary "ACTION" "" "Upgrade Node.js to >= 22 and re-run aitools install"
        }
    }

    # Guard npm presence
    # Get-Command exempt: command-existence check with if/else fallback
    if ($prereqsOk -and (-not (Get-Command npm -ErrorAction SilentlyContinue))) {
        $prereqsOk = $false
        Write-AitError "markdownlint-cli2" "npm not found" "npm is not on PATH -- install Node.js >= 22 with npm first"
        Write-Summary "ACTION" "" "Ensure npm is installed with Node.js >= 22 and re-run"
    }

    if ($prereqsOk) {
        $hadExisting = $false
        $prevVer = ""
        $prevPath = ""
        # Get-Command exempt: command-existence check with if/else fallback
        $existingCmd = Get-Command markdownlint-cli2 -ErrorAction SilentlyContinue
        if ($existingCmd) {
            $prevPath = $existingCmd.Source
            $prevVer = Get-MdlintVersion $prevPath
            if ($prevVer) {
                $hadExisting = $true
                Log "Found existing markdownlint-cli2 $prevVer at $prevPath -- upgrading to latest..."
            } else {
                Log "Found existing markdownlint-cli2 at $prevPath (version unreadable) -- reinstalling..."
            }
        } else {
            Log "Installing markdownlint-cli2 via global npm..."
        }

        $npmRes = Invoke-NativeCapture -Command "npm" -Arguments @("install", "-g", "markdownlint-cli2@latest")
        $npmOutput = $npmRes.Output
        $npmRc = $npmRes.ExitCode
        if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") {
            Refresh-Path
        }

        if ($npmRc -ne 0) {
            if ($hadExisting) {
                $prefixRes = Invoke-NativeCapture -Command "npm" -Arguments @("prefix", "-g")
                $npmPrefix = if ($prefixRes.ExitCode -eq 0) { $prefixRes.Output.Trim() } else { "" }
                $existingInNpmPrefix = $false
                if ($npmPrefix -and $prevPath) {
                    $prevDirNorm = Get-NormalizedDir (Split-Path $prevPath -Parent)
                    $npmPrefixNorm = Get-NormalizedDir $npmPrefix
                    if ($prevDirNorm -and $npmPrefixNorm -and ($prevDirNorm -ieq $npmPrefixNorm)) {
                        $existingInNpmPrefix = $true
                    }
                }

                if ($existingInNpmPrefix) {
                    $stillVer = Get-MdlintVersion $prevPath
                    if ($stillVer) {
                        # Standard 3: existing preferred npm-global CLI still works -> WARN + OK (exit 0)
                        Write-AitWarn "markdownlint-cli2" "npm upgrade failed (exit $npmRc): $(Get-AitErrorReason -Output $npmOutput -ExitCode $npmRc)"
                        Write-Summary "OK" "markdownlint-cli2" (Format-ShortDetail $stillVer)
                    } else {
                        Write-AitError "markdownlint-cli2" "npm upgrade failed" (Get-AitErrorReason -Output $npmOutput -ExitCode $npmRc)
                    }
                } else {
                    $errReason = Get-AitErrorReason -Output $npmOutput -ExitCode $npmRc
                    $prefixDesc = if ($npmPrefix) { $npmPrefix } else { "unknown" }
                    Write-AitError "markdownlint-cli2" "npm install failed" "$errReason (existing binary at $prevPath is outside global npm prefix $prefixDesc)"
                    if ($npmPrefix) {
                        Write-Summary "ACTION" "" "Remove $prevPath or place $npmPrefix ahead of it in persistent PATH, then re-run"
                    } else {
                        Write-Summary "ACTION" "" "Resolve npm install failure and verify global npm prefix is ahead of $prevPath in persistent PATH"
                    }
                }
            } else {
                Write-AitError "markdownlint-cli2" "npm install failed" (Get-AitErrorReason -Output $npmOutput -ExitCode $npmRc)
            }
        } else {
            Write-OutputDetail "npm-install-markdownlint-cli2" $npmOutput

            $prefixRes = Invoke-NativeCapture -Command "npm" -Arguments @("prefix", "-g")
            $npmPrefixOut = $prefixRes.Output
            $npmPrefixRc = $prefixRes.ExitCode
            $npmPrefix = if ($npmPrefixRc -eq 0) { $npmPrefixOut.Trim() } else { "" }

            # Get-Command exempt: command-existence check with if/else fallback
            $resolvedCmd = Get-Command markdownlint-cli2 -ErrorAction SilentlyContinue
            if (-not $resolvedCmd) {
                Write-AitError "markdownlint-cli2" "installed but not on PATH" "Get-Command markdownlint-cli2 found nothing after npm install -g"
                $hintDir = if ($npmPrefix) { $npmPrefix } else { "%APPDATA%\npm" }
                Write-Summary "ACTION" "" "Add $hintDir to persistent PATH -- markdownlint-cli2 not accessible"
            } else {
                $resolvedPath = $resolvedCmd.Source
                $resolvedDir = Split-Path $resolvedPath -Parent

                # Detect non-preferred shadow binary earlier on PATH (never delete unknown binaries)
                $shadowed = $false
                if ($npmPrefix) {
                    $hasNpmShim = (Test-Path -LiteralPath (Join-Path $npmPrefix "markdownlint-cli2.cmd")) -or
                                  (Test-Path -LiteralPath (Join-Path $npmPrefix "markdownlint-cli2.ps1")) -or
                                  (Test-Path -LiteralPath (Join-Path $npmPrefix "markdownlint-cli2"))
                    if ($hasNpmShim) {
                        $resolvedDirNorm = Get-NormalizedDir $resolvedDir
                        $npmPrefixNorm = Get-NormalizedDir $npmPrefix
                        if ($resolvedDirNorm -ine $npmPrefixNorm) {
                            $shadowed = $true
                        }
                    }
                }

                if ($shadowed) {
                    Write-AitError "markdownlint-cli2" "shadowed" "Get-Command markdownlint-cli2 resolves to $resolvedPath instead of npm global prefix ($npmPrefix)"
                    Write-Summary "ACTION" "" "Remove $resolvedPath or place $npmPrefix ahead of it in persistent PATH"
                } else {
                    $newVer = Get-MdlintVersion $resolvedPath
                    if (-not $newVer) {
                        Write-AitError "markdownlint-cli2" "verification failed after install" "markdownlint-cli2 --help did not return a valid version"
                    } elseif (-not (Test-InPersistentPath $resolvedDir)) {
                        Write-AitError "markdownlint-cli2" "installed but not on PATH" "$resolvedDir is not in the persistent PATH"
                        Write-Summary "ACTION" "" "Add $resolvedDir to persistent PATH -- markdownlint-cli2 not accessible"
                    } else {
                        if ($hadExisting) {
                            if ($prevVer -eq $newVer) {
                                LogOk "markdownlint-cli2 already up to date ($newVer)"
                            } else {
                                LogOk "Upgraded markdownlint-cli2 ($prevVer -> $newVer)"
                            }
                        } else {
                            LogOk "markdownlint-cli2 installed ($newVer)"
                        }
                        Log "Install path: $resolvedPath"
                        Write-Summary "OK" "markdownlint-cli2" (Format-ShortDetail $newVer)
                    }
                }
            }
        }
    }
}

# --- Exit ---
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
