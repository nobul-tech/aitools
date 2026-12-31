# setup-opencode.ps1 -- Installs/upgrades OpenCode CLI V2 (anomalyco/opencode) on Windows.
# Safe to re-run -- runs `npm install -g @opencode/cli@latest` (adding
# `--allow-scripts=@opencode/cli` on npm >= 11) on every run so already-installed
# copies stay current (no silent skip).
#
# Collision guards:
#   - Detects and uninstalls legacy V1 npm package `opencode-ai` BEFORE installing
#     `@opencode/cli@latest` to avoid bin/opencode EEXIST collisions.
#   - Detects non-preferred Windows channels (community WinGet `Anomaly.OpenCode`,
#     Scoop `opencode`, or standalone binaries outside the global npm prefix),
#     warns explicitly, installs `@opencode/cli@latest` install-first, and errors
#     if a non-preferred binary still shadows PATH (never silent false-OK).
#   - Enforces minimum safe release 2.2.6 (CVE-2026-154438).
#   - Checks running background daemon read-only via `opencode service status` and
#     emits a non-destructive restart notice if older than the CLI (never restarts).
#   - Checks auth read-only via `opencode auth list --format json` (never calls
#     `opencode auth export`).
#
# Platform: Windows 11 (environment always local; macOS/Linux live in setup-opencode.sh).
# Note: Live Windows 11 install paths are marked # UNVERIFIED until verified on Windows 11.
# Install source and platform status: the /tool-registry skill, entry "opencode",
# and reference/evaluations/opencode-multiplatform-2026-12-29.md.
#
# Usage: setup-opencode.ps1 [-DryRun] [-Help]   (AITOOLS_DRY_RUN=1 is the same)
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
Initialize-Logging "setup-opencode"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($Help) {
    Write-Output "Usage: setup-opencode.ps1 [-DryRun] [-Help]"
    Write-Output ""
    Write-Output "Installs or upgrades OpenCode CLI V2 (anomalyco/opencode) globally via npm on Windows."
    Write-Output "Safe to re-run -- upgrades on every run; never auto-restarts a running daemon."
    Write-Output ""
    Write-Output "Options:"
    Write-Output "  -DryRun   Preview actions without installing, upgrading, or uninstalling (same as AITOOLS_DRY_RUN=1)"
    Write-Output "  -Help     Show this help message and exit 0"
    exit 0
}

$OpencodeMinVersion = "2.2.6"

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

# Run a native command (or .cmd/.ps1 shim) safely without throwing on non-zero exit codes.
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

# Extract semver X.Y.Z from `opencode --version` (accepts V2 `opencode v2.7.0` and V1 `1.19.6`).
function Get-OpencodeVersion([string]$Bin = "opencode") {
    $res = Invoke-NativeCapture -Command $Bin -Arguments @("--version")
    $out = $res.Output
    $rc = $res.ExitCode
    if ($rc -eq 0 -and ($out -match '(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])')) {
        return $Matches[1]
    }
    Write-OutputDetail "opencode --version (exit $rc)" $out
    return ""
}

# Numeric semantic version comparison: true when VerA < VerB.
function Test-SemverLessThan([string]$VerA, [string]$VerB) {
    $aParts = ($VerA -split '-', 2)[0] -split '\.'
    $bParts = ($VerB -split '-', 2)[0] -split '\.'
    for ($i = 0; $i -lt 3; $i++) {
        $av = if ($i -lt $aParts.Count -and $aParts[$i] -match '^\d+$') { [int]$aParts[$i] } else { 0 }
        $bv = if ($i -lt $bParts.Count -and $bParts[$i] -match '^\d+$') { [int]$bParts[$i] } else { 0 }
        if ($av -ne $bv) { return ($av -lt $bv) }
    }
    return $false
}

# Enforce minimum safe version 2.2.6 (CVE-2026-154438).
function Test-MinSafeVersion([string]$Ver) {
    if (Test-SemverLessThan $Ver $OpencodeMinVersion) {
        Write-AitError "opencode" "version $Ver is below minimum safe release $OpencodeMinVersion (CVE-2026-154438)" "installed version $Ver is < $OpencodeMinVersion -- upgrade OpenCode CLI immediately"
        Write-Summary "ACTION" "" "Upgrade OpenCode CLI to >= $OpencodeMinVersion (CVE-2026-154438)"
        return $false
    }
    return $true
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
    if ($env:AITOOLS_SKIP_REFRESH_PATH -eq "1" -and (-not (Test-Path Env:\AITOOLS_PERSISTENT_PATH))) {
        return $true
    }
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

# Determine npm install args: add --allow-scripts=@opencode/cli when npm major >= 11.
function Get-NpmInstallArgs {
    $verRes = Invoke-NativeCapture -Command "npm" -Arguments @("--version")
    $npmMajor = 0
    if ($verRes.ExitCode -eq 0 -and ($verRes.Output.Trim() -match '^v?(\d+)\.')) {
        $npmMajor = [int]$Matches[1]
    }
    if ($npmMajor -ge 11) {
        return @("install", "-g", "--allow-scripts=@opencode/cli", "@opencode/cli@latest")
    }
    return @("install", "-g", "@opencode/cli@latest")
}

# Non-destructive shared daemon check (NEVER runs stop or restart).
function Invoke-OpencodeServiceCheck([string]$Bin, [string]$InstalledVer) {
    $svcRes = Invoke-NativeCapture -Command $Bin -Arguments @("service", "status")
    $svcOut = $svcRes.Output
    $svcRc = $svcRes.ExitCode
    if ($svcRc -ne 0) {
        Write-OutputDetail "opencode-service-status (exit $svcRc)" $svcOut
        return
    }
    Write-OutputDetail "opencode-service-status" $svcOut
    if ($svcOut -match '(?i)not running|stopped|inactive') {
        return
    }
    $daemonVer = ""
    if ($svcOut -match '(?im)(?:version|ver|cli[/\\]|opencode)[^\r\n]*?(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])') {
        $daemonVer = $Matches[1]
    } elseif ($svcOut -match '(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])') {
        $daemonVer = $Matches[1]
    }
    if ($daemonVer -and (Test-SemverLessThan $daemonVer $InstalledVer)) {
        Write-AitAction "opencode" "running background service ($daemonVer) is older than CLI ($InstalledVer) -- run: opencode service restart" "opencode service restart -- restart shared OpenCode background service to activate $InstalledVer"
    }
}

# Return $true when parsed JSON from `opencode auth list --format json` indicates
# at least one connected integration; return $false for [], {}, or empty connections: [].
function Test-OpencodeAuthJson([object]$Node) {
    if ($null -eq $Node) { return $false }
    if ($Node -is [System.Collections.IDictionary]) {
        if ($Node.Count -eq 0) { return $false }
        if ($Node.Contains("connections") -and ($Node["connections"] -is [System.Collections.IEnumerable]) -and -not ($Node["connections"] -is [string])) {
            return (@($Node["connections"]).Count -gt 0)
        }
        foreach ($listKey in @("integrations", "providers")) {
            if ($Node.Contains($listKey) -and ($Node[$listKey] -is [System.Collections.IEnumerable]) -and -not ($Node[$listKey] -is [string])) {
                return (Test-OpencodeAuthJson $Node[$listKey])
            }
        }
        foreach ($v in $Node.Values) {
            if ($v -is [System.Collections.IDictionary] -or (($v -is [System.Collections.IEnumerable]) -and -not ($v -is [string]))) {
                if (Test-OpencodeAuthJson $v) { return $true }
            } elseif ($v) {
                return $true
            }
        }
        return $false
    }
    if (($Node -is [System.Collections.IEnumerable]) -and -not ($Node -is [string])) {
        $items = @($Node)
        if ($items.Count -eq 0) { return $false }
        foreach ($item in $items) {
            if ($item -is [System.Collections.IDictionary]) {
                if ($item.Contains("connections")) {
                    $conns = $item["connections"]
                    if (($conns -is [System.Collections.IEnumerable]) -and -not ($conns -is [string]) -and (@($conns).Count -gt 0)) {
                        return $true
                    }
                    continue
                }
                if ($item.Count -gt 0) { return $true }
            } elseif ($item) {
                return $true
            }
        }
        return $false
    }
    return $false
}

# Read-only auth check via `opencode auth list --format json` (NEVER calls `auth export`).
function Invoke-OpencodeAuthCheck([string]$Bin) {
    $authRes = Invoke-NativeCapture -Command $Bin -Arguments @("auth", "list", "--format", "json")
    $authOut = $authRes.Output
    $authRc = $authRes.ExitCode
    if ($authRc -ne 0) {
        Write-OutputDetail "opencode-auth-list (exit $authRc)" $authOut
        Write-AitAction "opencode" "not authenticated -- run: opencode auth login" "opencode auth login -- authenticate OpenCode CLI"
        return
    }
    $compact = ($authOut -replace '\s+', '')
    if (-not $compact -or $compact -eq "[]" -or $compact -eq "{}") {
        Write-AitAction "opencode" "not authenticated -- run: opencode auth login" "opencode auth login -- authenticate OpenCode CLI"
        return
    }
    $isAuthed = $false
    try {
        $parsedAuth = ConvertFrom-Json -InputObject $authOut -AsHashtable -NoEnumerate -ErrorAction Stop
        $isAuthed = Test-OpencodeAuthJson $parsedAuth
    } catch {
        LogDetail "opencode-auth-list JSON parse failed: $($_.Exception.Message)"
        $isAuthed = $false
    }
    if ($isAuthed) {
        LogDetail "opencode-auth: connected integration(s) detected"
    } else {
        Write-AitAction "opencode" "not authenticated -- run: opencode auth login" "opencode auth login -- authenticate OpenCode CLI"
    }
}

# --- Main ---
if ($DryRun) {
    Log "[DRY RUN] Preview mode -- nothing will be installed, upgraded, or uninstalled"
}

# Guard Node.js >= 22 and npm presence (installed at Step 6 of aitools-install.ps1)
# Get-Command exempt: command-existence check with if/else fallback
$hasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
$nodeVerRaw = ""
$nodeMajor = 0
if ($hasNode) {
    $nodeRes = Invoke-NativeCapture -Command "node" -Arguments @("--version")
    if ($nodeRes.ExitCode -eq 0 -and ($nodeRes.Output.Trim() -match '^v?(\d+)\.')) {
        $nodeVerRaw = $nodeRes.Output.Trim()
        $nodeMajor = [int]$Matches[1]
    }
}
# Get-Command exempt: command-existence check with if/else fallback
$hasNpm = [bool](Get-Command npm -ErrorAction SilentlyContinue)
if (-not $hasNode) {
    if ($DryRun) {
        Log "[DRY RUN] Would install OpenCode CLI V2 via npm install -g @opencode/cli@latest (Node.js >= 22 not currently on PATH)"
        Write-Summary "OK" "opencode" "dry-run: would install"
    } else {
        Write-AitError "opencode" "Node.js not found" "node is not on PATH -- install Node.js >= 22 with npm first (aitools install Step 6)"
        Write-Summary "ACTION" "" "Install Node.js >= 22 with npm (aitools install Step 6) and re-run"
    }
} elseif ($nodeMajor -lt 22) {
    $shownNode = if ($nodeVerRaw) { $nodeVerRaw } else { "unknown" }
    if ($DryRun) {
        Log "[DRY RUN] Node.js $shownNode is below minimum required Node.js >= 22 for @opencode/cli"
        Write-Summary "OK" "opencode" "dry-run: needs Node >= 22"
    } else {
        Write-AitError "opencode" "Node.js >= 22 required" "found Node.js $shownNode -- @opencode/cli requires Node.js >= 22 (aitools install Step 6)"
        Write-Summary "ACTION" "" "Upgrade Node.js to >= 22 (aitools install Step 6) and re-run"
    }
} elseif (-not $hasNpm) {
    if ($DryRun) {
        Log "[DRY RUN] Would install OpenCode CLI V2 via npm install -g @opencode/cli@latest (npm not currently on PATH)"
        Write-Summary "OK" "opencode" "dry-run: would install"
    } else {
        Write-AitError "opencode" "npm not found" "npm is not on PATH -- install Node.js >= 22 with npm first (aitools install Step 6)"
        Write-Summary "ACTION" "" "Install Node.js >= 22 with npm (aitools install Step 6) and re-run"
    }
} else {
    $npmInstallArgs = Get-NpmInstallArgs
    $npmInstallCmd = "npm " + ($npmInstallArgs -join " ")

    $prefixRes = Invoke-NativeCapture -Command "npm" -Arguments @("prefix", "-g")
    $npmPrefix = if ($prefixRes.ExitCode -eq 0) { $prefixRes.Output.Trim() } else { "" }

    # Detect legacy V1 npm package `opencode-ai` (collides on bin/opencode with EEXIST)
    $hasLegacyV1Npm = $false
    $v1ListRes = Invoke-NativeCapture -Command "npm" -Arguments @("list", "-g", "--depth=0", "opencode-ai")
    if ($v1ListRes.ExitCode -eq 0 -and ($v1ListRes.Output -match 'opencode-ai@')) {
        $hasLegacyV1Npm = $true
    } else {
        Write-OutputDetail "npm-list-opencode-ai (exit $($v1ListRes.ExitCode))" $v1ListRes.Output
    }

    # Detect community WinGet `Anomaly.OpenCode` (unsupported upstream)
    $hasWingetOpenCode = $false
    # Get-Command exempt: command-existence check with if/else fallback
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $wgRes = Invoke-NativeCapture -Command "winget" -Arguments @("list", "--exact", "--id", "Anomaly.OpenCode", "--accept-source-agreements")
        if ($wgRes.ExitCode -eq 0 -and ($wgRes.Output -match '(?m)(?:^|\s)Anomaly\.OpenCode(?:\s|$)')) {
            $hasWingetOpenCode = $true
        }
    }

    # Check existing opencode binary on PATH
    $existingPath = ""
    $existingInNpmPrefix = $false
    $nonPrefDesc = ""
    # Get-Command exempt: command-existence check with if/else fallback
    $existingCmd = Get-Command opencode -ErrorAction SilentlyContinue
    if ($existingCmd) {
        $existingPath = $existingCmd.Source
        if ($npmPrefix) {
            $existingDirNorm = Get-NormalizedDir (Split-Path $existingPath -Parent)
            $npmPrefixNorm = Get-NormalizedDir $npmPrefix
            if ($existingDirNorm -and $npmPrefixNorm -and ($existingDirNorm -ieq $npmPrefixNorm)) {
                $existingInNpmPrefix = $true
            }
        }
        if (-not $existingInNpmPrefix) {
            if ($existingPath -match '(?i)\\scoop\\shims\\') {
                $nonPrefDesc = "Scoop ($existingPath)"
            } elseif ($existingPath -match '(?i)\\WinGet\\') {
                $nonPrefDesc = "WinGet ($existingPath)"
            } else {
                $nonPrefDesc = "standalone binary outside npm prefix ($existingPath)"
            }
        }
    }
    if ($hasWingetOpenCode) {
        $nonPrefDesc = if ($nonPrefDesc) { "WinGet Anomaly.OpenCode and $nonPrefDesc" } else { "WinGet Anomaly.OpenCode" }
    }

    if ($DryRun) {
        if ($hasLegacyV1Npm) {
            Log "[DRY RUN] Legacy V1 npm package opencode-ai detected -- would run: npm uninstall -g opencode-ai && $npmInstallCmd"
            Write-Summary "OK" "opencode" "dry-run: would migrate"
        } elseif ($nonPrefDesc) {
            Log "[DRY RUN] Non-preferred OpenCode channel detected ($nonPrefDesc) -- would run: $npmInstallCmd"
            Write-Summary "OK" "opencode" "dry-run: would migrate"
        } elseif ($existingCmd) {
            $curVer = Get-OpencodeVersion $existingPath
            $shown = if ($curVer) { $curVer } else { "unknown" }
            Log "[DRY RUN] Would run: $npmInstallCmd (current: $shown)"
            Write-Summary "OK" "opencode" "dry-run: would upgrade"
        } else {
            Log "[DRY RUN] Would run: $npmInstallCmd"
            Write-Summary "OK" "opencode" "dry-run: would install"
        }
    } else {
        $abortInstall = $false
        $migratedChannel = $false
        $hadExisting = $false
        $prevVer = ""

        # Guard 3: Uninstall legacy V1 npm package `opencode-ai` BEFORE installing `@opencode/cli@latest`
        if ($hasLegacyV1Npm) {
            Write-AitWarn "opencode" "legacy V1 npm package opencode-ai detected -- uninstalling first to prevent bin/opencode EEXIST collision"
            $unRes = Invoke-NativeCapture -Command "npm" -Arguments @("uninstall", "-g", "opencode-ai")
            if ($unRes.ExitCode -ne 0) {
                $abortInstall = $true
                Write-AitError "opencode" "npm uninstall -g opencode-ai failed" (Get-AitErrorReason -Output $unRes.Output -ExitCode $unRes.ExitCode)
                Write-Summary "ACTION" "" "Run: npm uninstall -g opencode-ai, then re-run setup-opencode.ps1"
            } else {
                Write-OutputDetail "npm-uninstall-opencode-ai" $unRes.Output
                $migratedChannel = $true
            }
        }

        # Guard 4: Warn explicitly on non-preferred Windows channels (WinGet / Scoop / standalone)
        if (-not $abortInstall -and $nonPrefDesc) {
            $alreadyOnNpm = ($existingInNpmPrefix -and (-not $hasLegacyV1Npm))
            if ($hasWingetOpenCode) {
                $wgWarnMsg = if ($alreadyOnNpm) {
                    "non-preferred OpenCode channel detected ($nonPrefDesc) -- remove non-preferred WinGet package"
                } else {
                    "non-preferred OpenCode channel detected ($nonPrefDesc) -- installing official npm package @opencode/cli@latest"
                }
                Write-AitAction "opencode" $wgWarnMsg "winget uninstall Anomaly.OpenCode -- remove non-preferred WinGet package"
            } else {
                Write-AitWarn "opencode" "non-preferred OpenCode channel detected ($nonPrefDesc) -- installing official npm package @opencode/cli@latest"
            }
            if (-not $alreadyOnNpm) {
                $migratedChannel = $true
            }
        }

        if (-not $abortInstall) {
            if ($existingCmd -and $existingInNpmPrefix -and (-not $hasLegacyV1Npm)) {
                $prevVer = Get-OpencodeVersion $existingPath
                if ($prevVer) {
                    $hadExisting = $true
                    Log "Found existing OpenCode CLI $prevVer at $existingPath -- upgrading via $npmInstallCmd..."
                } else {
                    Log "Found existing OpenCode CLI at $existingPath (version unreadable) -- reinstalling via $npmInstallCmd..."
                }
            } else {
                Log "Installing OpenCode CLI V2 via $npmInstallCmd..."
            }

            $npmRes = Invoke-NativeCapture -Command "npm" -Arguments $npmInstallArgs
            $npmOut = $npmRes.Output
            $npmRc = $npmRes.ExitCode
            if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") { Refresh-Path }

            if ($npmRc -ne 0) {
                if ($hadExisting -and $existingInNpmPrefix) {
                    $stillVer = Get-OpencodeVersion $existingPath
                    if ($stillVer -and (-not (Test-SemverLessThan $stillVer $OpencodeMinVersion))) {
                        # Standard 3: existing safe npm-global CLI still works -> WARN + OK
                        Write-AitWarn "opencode" "npm upgrade failed (exit $npmRc): $(Get-AitErrorReason -Output $npmOut -ExitCode $npmRc)"
                        Write-Summary "OK" "opencode" (Format-ShortDetail $stillVer)
                        Invoke-OpencodeServiceCheck -Bin $existingPath -InstalledVer $stillVer
                        Invoke-OpencodeAuthCheck -Bin $existingPath
                    } else {
                        Write-AitError "opencode" "npm upgrade failed" (Get-AitErrorReason -Output $npmOut -ExitCode $npmRc)
                    }
                } else {
                    Write-AitError "opencode" "npm install failed" (Get-AitErrorReason -Output $npmOut -ExitCode $npmRc)
                }
            } else {
                Write-OutputDetail "npm-install-opencode" $npmOut

                # Re-query npm prefix in case Refresh-Path changed anything
                $prefixPost = Invoke-NativeCapture -Command "npm" -Arguments @("prefix", "-g")
                if ($prefixPost.ExitCode -eq 0 -and $prefixPost.Output.Trim()) {
                    $npmPrefix = $prefixPost.Output.Trim()
                }

                # Get-Command exempt: command-existence check with if/else fallback
                $resolvedCmd = Get-Command opencode -ErrorAction SilentlyContinue
                if (-not $resolvedCmd) {
                    Write-AitError "opencode" "installed but not on PATH" "Get-Command opencode found nothing after npm install -g"
                    $hintDir = if ($npmPrefix) { $npmPrefix } else { "%APPDATA%\npm" }
                    Write-Summary "ACTION" "" "Add $hintDir to persistent PATH -- opencode not accessible"
                } else {
                    $resolvedPath = $resolvedCmd.Source
                    $resolvedDir = Split-Path $resolvedPath -Parent

                    # Check whether a non-preferred binary earlier in PATH shadows the global npm shim
                    $shadowed = $false
                    if ($npmPrefix) {
                        $hasNpmShim = (Test-Path -LiteralPath (Join-Path $npmPrefix "opencode.cmd")) -or
                                      (Test-Path -LiteralPath (Join-Path $npmPrefix "opencode.ps1")) -or
                                      (Test-Path -LiteralPath (Join-Path $npmPrefix "opencode.exe")) -or
                                      (Test-Path -LiteralPath (Join-Path $npmPrefix "opencode"))
                        if ($hasNpmShim) {
                            $resolvedDirNorm = Get-NormalizedDir $resolvedDir
                            $npmPrefixNorm = Get-NormalizedDir $npmPrefix
                            if ($resolvedDirNorm -ine $npmPrefixNorm) {
                                $shadowed = $true
                            }
                        }
                    }

                    if ($shadowed) {
                        Write-AitError "opencode" "shadowed" "Get-Command opencode resolves to $resolvedPath instead of npm global prefix ($npmPrefix)"
                        Write-Summary "ACTION" "" "Remove or uninstall $resolvedPath (e.g. winget uninstall Anomaly.OpenCode) or place $npmPrefix ahead of $resolvedDir in persistent PATH"
                    } else {
                        $newVer = Get-OpencodeVersion $resolvedPath
                        if (-not $newVer) {
                            Write-AitError "opencode" "verification failed" "opencode --version did not return a valid version"
                        } elseif (-not (Test-InPersistentPath $resolvedDir)) {
                            Write-AitError "opencode" "installed but not on PATH" "$resolvedDir is not in the persistent PATH"
                            Write-Summary "ACTION" "" "Add $resolvedDir to persistent PATH -- opencode not accessible"
                        } elseif (Test-MinSafeVersion $newVer) {
                            if ($migratedChannel) {
                                LogOk "Migrated to official npm channel (@opencode/cli): OpenCode CLI $newVer"
                            } elseif ($hadExisting) {
                                if ($prevVer -eq $newVer) {
                                    LogOk "OpenCode CLI already up to date ($newVer)"
                                } else {
                                    LogOk "Upgraded OpenCode CLI ($prevVer -> $newVer)"
                                }
                            } else {
                                LogOk "OpenCode CLI installed ($newVer)"
                            }
                            Log "Install path: $resolvedPath"
                            Write-Summary "OK" "opencode" (Format-ShortDetail $newVer)
                            Invoke-OpencodeServiceCheck -Bin $resolvedPath -InstalledVer $newVer
                            Invoke-OpencodeAuthCheck -Bin $resolvedPath
                        }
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
