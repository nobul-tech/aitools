# setup-codex.ps1 -- Installs/upgrades OpenAI Codex CLI on Windows 11.
# Safe to re-run -- upgrades on every run via `codex update` (no silent skip).
#
# Intent:
#   Purpose: Install and upgrade standalone OpenAI Codex CLI (`codex`) on
#     Windows 11, back up pre-junction legacy flat bin directories safely
#     before running install.ps1 under CODEX_NON_INTERACTIVE=1, enforce
#     minVersion 0.39.0 (blocking <= 0.38.0 advisories), migrate non-preferred
#     CLI channels (WinGet OpenAI.Codex, global npm, global bun) install-first
#     without touching ChatGPT Desktop or app-server-daemon, and check auth.
#   Scope: Windows standalone Codex CLI installation, rerun upgrade, legacy
#     flat-bin backup, channel migration, version floor enforcement, persistent
#     PATH verification, and read-only `codex login status` check. macOS/Linux
#     live in scripts/setup-codex.sh.
#   Audience: `aitools install` orchestrators, Codex CLI users on Windows 11,
#     and automated test suites (tests/codex/test-setup-codex.ps1).
#
# Preferred channel (Phase-2 approved, RFI e7bd-24):
#   Install: $env:CODEX_NON_INTERACTIVE='1'; irm https://chatgpt.com/codex/install.ps1 | iex
#   Upgrade: $env:CODEX_NON_INTERACTIVE='1'; codex update
#   Path:    %LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe (# UNVERIFIED on live Windows 11)
#
# Platform: Windows 11 (environment always local; macOS/Linux live in setup-codex.sh).
# Install source and platform status: the /tool-registry skill, entry "codex",
# and reference/evaluations/codex-multiplatform-2026-12-29.md.
#
# Usage: setup-codex.ps1 [-DryRun] [-Help]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_CODEX_INSTALL_SCRIPT  Optional local .ps1 installer path for offline tests
#                                 (default: downloads https://chatgpt.com/codex/install.ps1).
#   AITOOLS_CODEX_INSTALL_URL     Override installer URL.
#   AITOOLS_PERSISTENT_PATH       Semicolon-separated PATH override for persistent PATH
#                                 verification (default: User + Machine Path env vars).
#                                 Use ";" on Windows to simulate an explicit empty
#                                 persistent PATH (Win32 SetEnvironmentVariable(k, "")
#                                 deletes the variable).
#   AITOOLS_SKIP_REFRESH_PATH     Set to "1" in isolated tests to skip host Refresh-Path.

param(
    [switch]$DryRun,
    [switch]$Help
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-codex"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use setup-codex.sh."
    exit 1
}

if ($Help) {
    Write-Output "Usage: setup-codex.ps1 [-DryRun] [-Help]"
    Write-Output ""
    Write-Output "Installs or upgrades OpenAI Codex CLI via the official standalone installer on Windows 11."
    Write-Output "Safe to re-run -- upgrades via codex update on every run and enforces minVersion >= 0.39.0."
    Write-Output ""
    Write-Output "Options:"
    Write-Output "  -DryRun   Preview actions without installing, upgrading, or uninstalling (same as AITOOLS_DRY_RUN=1)"
    Write-Output "  -Help     Show this help message and exit 0"
    exit 0
}

$CodexMinVersion = "0.39.0"
$CodexInstallUrl = if ($env:AITOOLS_CODEX_INSTALL_URL) { $env:AITOOLS_CODEX_INSTALL_URL } else { "https://chatgpt.com/codex/install.ps1" }
$CodexHomeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } elseif ($env:USERPROFILE) { Join-Path $env:USERPROFILE ".codex" } else { Join-Path $HOME ".codex" }
# UNVERIFIED on live Windows 11: official install.ps1 links %LOCALAPPDATA%\Programs\OpenAI\Codex\bin as an NTFS junction
$StandaloneBinDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex\bin" } else { "" }
# UNVERIFIED on live Windows 11: %LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe
$StandaloneExe = if ($StandaloneBinDir) { Join-Path $StandaloneBinDir "codex.exe" } else { "" }

# Keep OK status text at or under 30 chars (script-standards.md).
function Format-ShortDetail([string]$Text) {
    if ($Text.Length -gt 30) { return ($Text.Substring(0, 27) + "...") }
    return $Text
}

# Log captured command output to deploy.log as detail lines (blank lines skipped).
function Write-OutputDetail([string]$Label, [string]$Output) {
    if (-not $Output) { return }
    foreach ($l in ($Output -split "`r?`n")) {
        if ($l.Trim()) { LogDetail "${Label}: $($l.TrimEnd())" }
    }
}

# Run a native command (or .cmd/.ps1 shim) safely under strict ErrorActionPreference /
# PSNativeCommandUseErrorActionPreference so expected non-zero exits (e.g. codex login
# status exit 1, codex update failure, winget/npm/bun checks) never throw
# NativeCommandExitException. Restores caller preferences, env vars, and LASTEXITCODE.
function Invoke-NativeCapture {
    param(
        [Parameter(Mandatory)][string]$Command,
        [string[]]$Arguments = @(),
        [hashtable]$EnvVars = @{}
    )
    $prevEap = $ErrorActionPreference
    $hadNativeVar = Test-Path Variable:\PSNativeCommandUseErrorActionPreference
    $prevNativeEap = if ($hadNativeVar) { $PSNativeCommandUseErrorActionPreference } else { $false }
    $savedEnv = @{}
    foreach ($k in $EnvVars.Keys) {
        $savedEnv[$k] = [Environment]::GetEnvironmentVariable($k)
        if ($null -eq $EnvVars[$k]) {
            [Environment]::SetEnvironmentVariable($k, [NullString]::Value)
        } else {
            [Environment]::SetEnvironmentVariable($k, [string]$EnvVars[$k])
        }
    }
    $ErrorActionPreference = "Continue"
    if ($hadNativeVar) { $PSNativeCommandUseErrorActionPreference = $false }
    $out = ""
    $rc = 0
    try {
        $global:LASTEXITCODE = 0
        $out = & $Command @Arguments 2>&1 | Out-String
        $rc = $LASTEXITCODE
    } catch {
        $out = $_.Exception.Message
        $rc = 1
    } finally {
        $ErrorActionPreference = $prevEap
        if ($hadNativeVar) { $PSNativeCommandUseErrorActionPreference = $prevNativeEap }
        foreach ($k in $savedEnv.Keys) {
            if ($null -eq $savedEnv[$k]) {
                [Environment]::SetEnvironmentVariable($k, [NullString]::Value)
            } else {
                [Environment]::SetEnvironmentVariable($k, [string]$savedEnv[$k])
            }
        }
        $global:LASTEXITCODE = 0
    }
    return @{ Output = $out; ExitCode = $rc }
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
# When AITOOLS_PERSISTENT_PATH is set, it overrides registry lookup (use ";" for an
# explicit empty persistent PATH because Win32 SetEnvironmentVariable(k, "") deletes vars).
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

# Extract semver (X.Y.Z or X.Y.Z-prerelease) from `codex --version`.
function Get-CodexVersion([string]$Bin = "codex") {
    $res = Invoke-NativeCapture -Command $Bin -Arguments @("--version")
    $out = $res.Output
    $rc = $res.ExitCode
    if ($rc -eq 0 -and ($out -match 'codex-cli\s+v?(\d+\.\d+\.\d+(?:-[0-9A-Za-z._-]+)?)')) {
        return $Matches[1]
    }
    Write-OutputDetail "codex --version (exit $rc)" $out
    return ""
}

# True when $Ver >= $MinVer (semver; prereleases sort below release of same X.Y.Z).
function Test-VersionMeetsMin([string]$Ver, [string]$MinVer = "0.39.0") {
    if ($Ver -notmatch '^(\d+)\.(\d+)\.(\d+)(?:-(.+))?$') { return $false }
    $maj = [int]$Matches[1]; $min = [int]$Matches[2]; $pat = [int]$Matches[3]; $pre = $Matches[4]
    if ($MinVer -notmatch '^(\d+)\.(\d+)\.(\d+)$') { return $false }
    $mmaj = [int]$Matches[1]; $mmin = [int]$Matches[2]; $mpat = [int]$Matches[3]
    if ($maj -gt $mmaj) { return $true }
    if ($maj -lt $mmaj) { return $false }
    if ($min -gt $mmin) { return $true }
    if ($min -lt $mmin) { return $false }
    if ($pat -gt $mpat) { return $true }
    if ($pat -lt $mpat) { return $false }
    if ($pre) { return $false }
    return $true
}

# True when $BinDir exists as a regular pre-junction flat directory (NOT a ReparsePoint).
# install.ps1 (Move-OldStandaloneBinIfApproved) throws under CODEX_NON_INTERACTIVE=1 on flat dirs.
function Test-LegacyFlatCodexBin([string]$BinDir) {
    if (-not $BinDir) { return $false }
    if (-not (Test-Path -LiteralPath $BinDir -PathType Container)) { return $false }
    $item = Get-Item -LiteralPath $BinDir -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $false }
    return (-not [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint))
}

# Back up a pre-junction flat bin directory to bin.bak.<UTC> before install.ps1 runs.
# Returns the backup path on success, or "" on failure (error already recorded).
function Move-LegacyFlatCodexBin([string]$BinDir) {
    $parentDir = Split-Path -Parent $BinDir
    $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
    $backupPath = Join-Path $parentDir "bin.bak.$stamp"
    if (Test-Path -LiteralPath $backupPath) {
        $backupPath = Join-Path $parentDir "bin.bak.$stamp-$PID"
    }
    Write-AitWarn "codex" "pre-junction legacy flat directory at $BinDir -- backing up to $backupPath before install.ps1"
    try {
        Move-Item -LiteralPath $BinDir -Destination $backupPath -ErrorAction Stop
        Log "Backed up legacy flat directory to $backupPath"
        return $backupPath
    } catch {
        Write-AitError "codex" "legacy flat bin backup failed" (Get-AitErrorReason -Output "" -ExitCode 1 -ErrorRecord $_)
        Write-Summary "ACTION" "" "Close running codex processes, move $BinDir out of the way, and re-run"
        return ""
    }
}

# True when $BinPath belongs to protected desktop app or app-server-daemon (NEVER touch).
function Test-ProtectedDesktopCodex([string]$BinPath) {
    if (-not $BinPath) { return $false }
    $norm = Get-NormalizedDir $BinPath
    if ($norm -match '(?i)\\packages\\app-server-daemon(\\|$)') { return $true }
    return $false
}

# Find the standalone binary inside $StandaloneBinDir (supports codex.exe in production
# and codex.cmd/.ps1 shims in isolated Windows tests).
function Find-StandaloneExecutable([string]$BinDir) {
    if (-not $BinDir) { return "" }
    if (-not (Test-Path -LiteralPath $BinDir -PathType Container)) { return "" }
    $item = Get-Item -LiteralPath $BinDir -Force -ErrorAction SilentlyContinue
    if (-not $item) { return "" }
    if (-not [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return "" }
    foreach ($name in @("codex.exe", "codex.cmd", "codex.ps1")) {
        $cand = Join-Path $BinDir $name
        if (Test-Path -LiteralPath $cand -PathType Leaf) {
            return $cand
        }
    }
    return ""
}

# True when $BinPath is the preferred standalone Codex CLI installation.
function Test-StandaloneCodexBinary([string]$BinPath) {
    if (-not $BinPath) { return $false }
    if (Test-ProtectedDesktopCodex $BinPath) { return $false }
    $binDirNorm = Get-NormalizedDir (Split-Path -Parent $BinPath)
    if ($StandaloneBinDir) {
        $standaloneNorm = Get-NormalizedDir $StandaloneBinDir
        if ($binDirNorm -and $standaloneNorm -and ($binDirNorm -ieq $standaloneNorm)) {
            $dirItem = Get-Item -LiteralPath $StandaloneBinDir -Force -ErrorAction SilentlyContinue
            if ($dirItem -and [bool]($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                return $true
            }
            return $false
        }
    }
    # UNVERIFIED on live Windows 11: %USERPROFILE%\.codex\packages\standalone\current\bin
    $standaloneRootNorm = Get-NormalizedDir (Join-Path $CodexHomeDir "packages\standalone")
    if ($standaloneRootNorm -and $binDirNorm -and (
        ($binDirNorm -ieq $standaloneRootNorm) -or
        $binDirNorm.StartsWith("$standaloneRootNorm\", [StringComparison]::OrdinalIgnoreCase)
    )) {
        return $true
    }
    return $false
}

# Read-only post-install authentication check.
# NOTE: `codex login status` writes human status text strictly to STDERR
# (stdout is empty!), exiting 0 when logged in and 1 when not logged in.
function Invoke-CodexAuthCheck([string]$Bin) {
    $authRes = Invoke-NativeCapture -Command $Bin -Arguments @("login", "status")
    Write-OutputDetail "codex login status (exit $($authRes.ExitCode))" $authRes.Output
    if ($authRes.ExitCode -eq 0) {
        return
    }
    Write-AitAction "codex" "not authenticated -- run: codex login" "codex login -- authenticate Codex CLI"
}

# Run standalone installer (offline test override or official install.ps1 download)
# with CODEX_NON_INTERACTIVE=1. Returns $true on success, $false on failure.
function Invoke-StandaloneInstaller {
    $tmpInstall = $null
    $installOut = ""
    try {
        $installerToRun = $null
        if ($env:AITOOLS_CODEX_INSTALL_SCRIPT) {
            if (-not (Test-Path -LiteralPath $env:AITOOLS_CODEX_INSTALL_SCRIPT -PathType Leaf)) {
                Write-AitError "codex" "Codex CLI install failed" "AITOOLS_CODEX_INSTALL_SCRIPT not found: $($env:AITOOLS_CODEX_INSTALL_SCRIPT)"
                return $false
            }
            $installerToRun = $env:AITOOLS_CODEX_INSTALL_SCRIPT
            Log "Installing Codex CLI via standalone installer ($installerToRun)..."
        } else {
            $tmpInstall = Join-Path ([IO.Path]::GetTempPath()) ("codex-install-" + [guid]::NewGuid().ToString("N") + ".ps1")
            Log "Downloading Codex CLI standalone installer from $CodexInstallUrl..."
            Invoke-RestMethod -Uri $CodexInstallUrl -OutFile $tmpInstall -ErrorAction Stop
            $installerToRun = $tmpInstall
            Log "Running Codex CLI standalone installer (CODEX_NON_INTERACTIVE=1)..."
        }
        $pwshExe = (Get-Process -Id $PID).Path
        $instRes = Invoke-NativeCapture -Command $pwshExe `
            -Arguments @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", $installerToRun) `
            -EnvVars @{ CODEX_NON_INTERACTIVE = "1" }
        $installOut = $instRes.Output
        if ($instRes.ExitCode -ne 0) {
            Write-AitError "codex" "Codex CLI install script failed (exit $($instRes.ExitCode))" (Get-AitErrorReason -Output $installOut -ExitCode $instRes.ExitCode)
            return $false
        }
        Write-OutputDetail "codex-install" $installOut
        return $true
    } catch {
        Write-AitError "codex" "Codex CLI install failed" (Get-AitErrorReason -Output $installOut -ExitCode 1 -ErrorRecord $_)
        return $false
    } finally {
        if ($tmpInstall -and (Test-Path -LiteralPath $tmpInstall)) {
            # SilentlyContinue: temp cleanup is best-effort; verified right below
            Remove-Item -LiteralPath $tmpInstall -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $tmpInstall) {
                LogDetail "setup-codex: could not remove temp installer $tmpInstall"
            }
        }
    }
}

# Remove detected non-preferred CLI channels ONLY AFTER standalone binary has been
# verified working and >= $CodexMinVersion. NEVER touches ChatGPT Desktop or app-server-daemon.
$script:MigratedAny = $false
function Remove-NonPreferredChannels {
    if ($script:HasWingetCodex) {
        # Get-Command exempt: command-existence check with if/else fallback
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            Log "Removing non-preferred WinGet package OpenAI.Codex..."
            $uRes = Invoke-NativeCapture -Command "winget" -Arguments @("uninstall", "--exact", "--id", "OpenAI.Codex", "--accept-source-agreements", "--disable-interactivity")
            if ($uRes.ExitCode -ne 0) {
                Write-AitWarn "codex" ("winget uninstall OpenAI.Codex failed: " + (Get-AitErrorReason -Output $uRes.Output -ExitCode $uRes.ExitCode))
            } else {
                Write-OutputDetail "winget-uninstall-codex" $uRes.Output
                $script:MigratedAny = $true
            }
        } else {
            Write-AitWarn "codex" "winget not found on PATH to uninstall non-preferred OpenAI.Codex"
        }
    }
    if ($script:HasNpmCodex) {
        # Get-Command exempt: command-existence check with if/else fallback
        if (Get-Command npm -ErrorAction SilentlyContinue) {
            Log "Removing non-preferred global npm @openai/codex..."
            $uRes = Invoke-NativeCapture -Command "npm" -Arguments @("uninstall", "-g", "@openai/codex")
            if ($uRes.ExitCode -ne 0) {
                Write-AitWarn "codex" ("npm uninstall -g @openai/codex failed: " + (Get-AitErrorReason -Output $uRes.Output -ExitCode $uRes.ExitCode))
            } else {
                Write-OutputDetail "npm-uninstall-codex" $uRes.Output
                $script:MigratedAny = $true
            }
        } else {
            Write-AitWarn "codex" "npm not found on PATH to uninstall non-preferred global @openai/codex"
        }
    }
    if ($script:HasBunCodex) {
        # Get-Command exempt: command-existence check with if/else fallback
        if (Get-Command bun -ErrorAction SilentlyContinue) {
            Log "Removing non-preferred global bun @openai/codex..."
            $uRes = Invoke-NativeCapture -Command "bun" -Arguments @("remove", "-g", "@openai/codex")
            if ($uRes.ExitCode -ne 0) {
                Write-AitWarn "codex" ("bun remove -g @openai/codex failed: " + (Get-AitErrorReason -Output $uRes.Output -ExitCode $uRes.ExitCode))
            } else {
                Write-OutputDetail "bun-remove-codex" $uRes.Output
                $script:MigratedAny = $true
            }
        } else {
            Write-AitWarn "codex" "bun not found on PATH to remove non-preferred global @openai/codex"
        }
    }
    if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") {
        Refresh-Path
    }
}

# Verify PATH resolution, absence of shadowing, valid version >= minVersion,
# persistent PATH membership, emit OK summary, and run auth check.
function Complete-CodexVerification {
    param(
        [string]$Verb,
        [string]$PrevVer,
        [string]$ExpectedStandaloneBin
    )
    if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") {
        Refresh-Path
    }
    # Get-Command exempt: command-existence check with if/else fallback
    $resolvedCmd = Get-Command codex -ErrorAction SilentlyContinue
    if (-not $resolvedCmd) {
        $hint = if ($StandaloneBinDir) { $StandaloneBinDir } else { "%LOCALAPPDATA%\Programs\OpenAI\Codex\bin" }
        Write-AitError "codex" "installed but not on PATH" "Get-Command codex found nothing (expected under $hint)"
        Write-Summary "ACTION" "" "Add $hint to persistent PATH and restart your terminal"
        return $false
    }
    $resolvedPath = $resolvedCmd.Source
    if (-not (Test-StandaloneCodexBinary $resolvedPath)) {
        $hint = if ($ExpectedStandaloneBin) { $ExpectedStandaloneBin } else { $StandaloneExe }
        Write-AitError "codex" "shadowed" "Get-Command codex resolves to $resolvedPath instead of standalone ($hint)"
        Write-Summary "ACTION" "" "Remove $resolvedPath or place $StandaloneBinDir ahead of it in persistent PATH"
        return $false
    }
    $ver = Get-CodexVersion $resolvedPath
    if (-not $ver) {
        Write-AitError "codex" "verification failed" "codex --version did not return a valid version"
        return $false
    }
    if (-not (Test-VersionMeetsMin $ver $CodexMinVersion)) {
        Write-AitError "codex" "blocked version ($ver < $CodexMinVersion)" "Codex CLI <= 0.38.0 is blocked (CVE-2025-59532 / CVE-2025-61260); minimum version is $CodexMinVersion"
        Write-Summary "ACTION" "" "Upgrade Codex CLI to >= $CodexMinVersion via: codex update"
        return $false
    }
    $resolvedDir = Split-Path -Parent $resolvedPath
    if (-not (Test-InPersistentPath $resolvedDir)) {
        Write-AitError "codex" "installed but not on PATH" "$resolvedDir is not in persistent PATH"
        Write-Summary "ACTION" "" "Add $resolvedDir to persistent PATH and restart your terminal"
        return $false
    }

    switch ($Verb) {
        "migrated" { LogOk "Migrated Codex CLI to standalone ($ver)" }
        "uptodate" { LogOk "Codex CLI already up to date ($ver)" }
        "upgraded" {
            if ($PrevVer -and $PrevVer -ne $ver) { LogOk "Upgraded Codex CLI ($PrevVer -> $ver)" }
            else { LogOk "Codex CLI $ver" }
        }
        default    { LogOk "Codex CLI installed ($ver)" }
    }
    Log "Install path: $resolvedPath"
    Write-Summary "OK" "codex" (Format-ShortDetail $ver)
    Invoke-CodexAuthCheck $resolvedPath
    return $true
}

# --- Main ---
if ($DryRun) {
    Log "[DRY RUN] Preview mode -- nothing will be installed, upgraded, or uninstalled"
}

# 1. Inspect current state (read-only)
# Get-Command exempt: command-existence check with if/else fallback
$pathCmd = Get-Command codex -ErrorAction SilentlyContinue
$pathCodex = if ($pathCmd) { $pathCmd.Source } else { "" }

$hasLegacyFlatBin = Test-LegacyFlatCodexBin $StandaloneBinDir

$standaloneFound = ""
if ($pathCodex -and (Test-StandaloneCodexBinary $pathCodex)) {
    $standaloneFound = $pathCodex
} else {
    $standaloneFound = Find-StandaloneExecutable $StandaloneBinDir
}

$script:HasWingetCodex = $false
# Get-Command exempt: command-existence check with if/else fallback
if (Get-Command winget -ErrorAction SilentlyContinue) {
    $wRes = Invoke-NativeCapture -Command "winget" -Arguments @("list", "--exact", "--id", "OpenAI.Codex", "--accept-source-agreements")
    if ($wRes.ExitCode -eq 0 -and ($wRes.Output -match '(?m)(?:^|\s)OpenAI\.Codex(?:\s|$)')) {
        $script:HasWingetCodex = $true
    } else {
        Write-OutputDetail "winget-list-codex (exit $($wRes.ExitCode))" $wRes.Output
    }
}

$script:HasNpmCodex = $false
# Get-Command exempt: command-existence check with if/else fallback
if (Get-Command npm -ErrorAction SilentlyContinue) {
    $nRes = Invoke-NativeCapture -Command "npm" -Arguments @("ls", "-g", "--depth=0", "@openai/codex")
    if ($nRes.ExitCode -eq 0) {
        $script:HasNpmCodex = $true
    } else {
        Write-OutputDetail "npm-ls-codex (exit $($nRes.ExitCode))" $nRes.Output
    }
}

$script:HasBunCodex = $false
# Get-Command exempt: command-existence check with if/else fallback
if (Get-Command bun -ErrorAction SilentlyContinue) {
    $bRes = Invoke-NativeCapture -Command "bun" -Arguments @("pm", "ls", "-g")
    if ($bRes.ExitCode -eq 0 -and ($bRes.Output -match '@openai/codex')) {
        $script:HasBunCodex = $true
    } else {
        Write-OutputDetail "bun-pm-ls (exit $($bRes.ExitCode))" $bRes.Output
    }
}

$nonPrefChannels = @()
if ($script:HasWingetCodex) { $nonPrefChannels += "winget" }
if ($script:HasNpmCodex)    { $nonPrefChannels += "npm" }
if ($script:HasBunCodex)    { $nonPrefChannels += "bun" }
$nonPrefList = ($nonPrefChannels -join ", ")

# 2. Dry-run preview
if ($DryRun) {
    if ($hasLegacyFlatBin) {
        Log "[DRY RUN] Detected pre-junction legacy flat directory at $StandaloneBinDir -- would rename to bin.bak.<UTC> before running install.ps1"
    }
    $installDesc = if ($env:AITOOLS_CODEX_INSTALL_SCRIPT) {
        "CODEX_NON_INTERACTIVE=1 pwsh -File $($env:AITOOLS_CODEX_INSTALL_SCRIPT)"
    } else {
        "CODEX_NON_INTERACTIVE=1 irm $CodexInstallUrl | iex"
    }
    if ($standaloneFound -and -not $hasLegacyFlatBin -and $nonPrefList) {
        $curVer = Get-CodexVersion $standaloneFound
        $shown = if ($curVer) { $curVer } else { "unknown" }
        Log "[DRY RUN] Would run: CODEX_NON_INTERACTIVE=1 codex update (current: $shown)"
        Log "[DRY RUN] Would remove non-preferred channel(s): $nonPrefList (preserving ChatGPT Desktop and app-server-daemon)"
        Write-Summary "OK" "codex" "dry-run: would migrate"
    } elseif ($standaloneFound -and -not $hasLegacyFlatBin) {
        $curVer = Get-CodexVersion $standaloneFound
        $shown = if ($curVer) { $curVer } else { "unknown" }
        Log "[DRY RUN] Would run: CODEX_NON_INTERACTIVE=1 codex update (current: $shown)"
        Write-Summary "OK" "codex" "dry-run: would upgrade"
    } elseif ($nonPrefList) {
        Log "[DRY RUN] Would install standalone Codex CLI ($installDesc) and then uninstall non-preferred channel(s): $nonPrefList (install-first; preserving ChatGPT Desktop and app-server-daemon)"
        Write-Summary "OK" "codex" "dry-run: would migrate"
    } else {
        if ($pathCodex -and -not $hasLegacyFlatBin) {
            Log "[DRY RUN] Non-standalone binary at $pathCodex (will not delete); would run: $installDesc"
        } else {
            Log "[DRY RUN] Would run: $installDesc"
        }
        Write-Summary "OK" "codex" "dry-run: would install"
    }
} elseif ($standaloneFound -and -not $hasLegacyFlatBin) {
    # 3A. Standalone already installed -> rerun upgrade via `codex update`
    $prevVer = Get-CodexVersion $standaloneFound
    $shownPrev = if ($prevVer) { $prevVer } else { "unknown" }
    Log "Codex CLI ($shownPrev) already installed via standalone channel -- running codex update..."

    $upgRes = Invoke-NativeCapture -Command $standaloneFound -Arguments @("update") -EnvVars @{ CODEX_NON_INTERACTIVE = "1" }
    if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") { Refresh-Path }

    if ($upgRes.ExitCode -ne 0) {
        $stillVer = Get-CodexVersion $standaloneFound
        if ($stillVer -and (Test-VersionMeetsMin $stillVer $CodexMinVersion)) {
            # Get-Command exempt: command-existence check with if/else fallback
            $postCmd = Get-Command codex -ErrorAction SilentlyContinue
            if (-not $postCmd) {
                Write-AitWarn "codex" ("codex update failed (exit $($upgRes.ExitCode)): " + (Get-AitErrorReason -Output $upgRes.Output -ExitCode $upgRes.ExitCode))
                Write-AitError "codex" "installed but not on PATH" "standalone binary at $standaloneFound is not on PATH"
                Write-Summary "ACTION" "" "Add $StandaloneBinDir to persistent PATH and restart your terminal"
            } elseif (-not (Test-StandaloneCodexBinary $postCmd.Source)) {
                Write-AitWarn "codex" ("codex update failed (exit $($upgRes.ExitCode)): " + (Get-AitErrorReason -Output $upgRes.Output -ExitCode $upgRes.ExitCode))
                Write-AitError "codex" "shadowed" "Get-Command codex resolves to $($postCmd.Source) instead of standalone ($standaloneFound)"
                Write-Summary "ACTION" "" "Remove $($postCmd.Source) or place $StandaloneBinDir ahead of it in persistent PATH"
            } else {
                # Standard 3: existing standalone binary works and >= minVersion -> WARN + OK (exit 0)
                Write-AitWarn "codex" ("codex update failed (exit $($upgRes.ExitCode)): " + (Get-AitErrorReason -Output $upgRes.Output -ExitCode $upgRes.ExitCode))
                Write-Summary "OK" "codex" (Format-ShortDetail $stillVer)
                Invoke-CodexAuthCheck $postCmd.Source
            }
        } elseif ($stillVer) {
            Write-AitError "codex" "codex update failed on blocked version ($stillVer < $CodexMinVersion)" (Get-AitErrorReason -Output $upgRes.Output -ExitCode $upgRes.ExitCode)
            Write-Summary "ACTION" "" "Upgrade Codex CLI to >= $CodexMinVersion (`$env:CODEX_NON_INTERACTIVE='1'; irm $CodexInstallUrl | iex)"
        } else {
            Write-AitError "codex" "codex update failed" (Get-AitErrorReason -Output $upgRes.Output -ExitCode $upgRes.ExitCode)
        }
    } else {
        Write-OutputDetail "codex-update" $upgRes.Output
        $postVer = Get-CodexVersion $standaloneFound
        if (-not $postVer) {
            Write-AitError "codex" "verification failed after update" "codex --version did not return a valid version"
        } elseif (-not (Test-VersionMeetsMin $postVer $CodexMinVersion)) {
            Write-AitError "codex" "blocked version ($postVer < $CodexMinVersion)" "Codex CLI <= 0.38.0 is blocked (CVE-2025-59532 / CVE-2025-61260); minimum version is $CodexMinVersion"
            Write-Summary "ACTION" "" "Upgrade Codex CLI to >= $CodexMinVersion via: codex update"
        } else {
            if ($nonPrefList) {
                Write-AitWarn "codex" "detected non-preferred Codex CLI channel(s) ($nonPrefList) -- removing after standalone verification"
                Remove-NonPreferredChannels
            }
            $verb = if ($script:MigratedAny) { "migrated" } elseif ($prevVer -and $prevVer -eq $postVer) { "uptodate" } else { "upgraded" }
            $null = Complete-CodexVerification -Verb $verb -PrevVer $prevVer -ExpectedStandaloneBin $standaloneFound
        }
    }
} else {
    # 3B. Fresh install, legacy flat-bin migration, OR install-first migration from non-preferred channel(s)
    if ($nonPrefList) {
        Write-AitWarn "codex" "detected non-preferred Codex CLI channel(s) ($nonPrefList) -- migrating to standalone installer (install-first)"
    } elseif ($pathCodex -and -not $hasLegacyFlatBin) {
        Log "Found non-standalone codex at $pathCodex (unknown/external source -- will not delete)"
    }

    $legacyBackupPath = ""
    $proceedInstall = $true
    if ($hasLegacyFlatBin) {
        $legacyBackupPath = Move-LegacyFlatCodexBin $StandaloneBinDir
        if (-not $legacyBackupPath) {
            $proceedInstall = $false
        }
    }

    if ($proceedInstall) {
        $instOk = Invoke-StandaloneInstaller
        if (-not $instOk) {
            # Best-effort rollback if legacy flat bin was moved and installer did not recreate it
            if ($legacyBackupPath -and (Test-Path -LiteralPath $legacyBackupPath) -and (-not (Test-Path -LiteralPath $StandaloneBinDir))) {
                try {
                    Move-Item -LiteralPath $legacyBackupPath -Destination $StandaloneBinDir -ErrorAction Stop
                    Log "Restored legacy flat directory from $legacyBackupPath after failed install"
                } catch {
                    LogDetail "Could not restore legacy flat directory from ${legacyBackupPath}: $($_.Exception.Message)"
                }
            }
        } else {
            if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") { Refresh-Path }
            $newStandalone = Find-StandaloneExecutable $StandaloneBinDir
            if (-not $newStandalone) {
                # Get-Command exempt: command-existence check with if/else fallback
                $candCmd = Get-Command codex -ErrorAction SilentlyContinue
                if ($candCmd -and (Test-StandaloneCodexBinary $candCmd.Source)) {
                    $newStandalone = $candCmd.Source
                }
            }

            if (-not $newStandalone) {
                Write-AitError "codex" "verification failed after install" "standalone binary not found under $StandaloneBinDir after installer succeeded"
            } else {
                $newVer = Get-CodexVersion $newStandalone
                if (-not $newVer) {
                    Write-AitError "codex" "verification failed after install" "standalone binary $newStandalone did not respond to --version"
                } elseif (-not (Test-VersionMeetsMin $newVer $CodexMinVersion)) {
                    # Install-first safety: do NOT uninstall non-preferred channels when standalone is blocked!
                    Write-AitError "codex" "blocked version ($newVer < $CodexMinVersion)" "Codex CLI <= 0.38.0 is blocked (CVE-2025-59532 / CVE-2025-61260); minimum version is $CodexMinVersion"
                    Write-Summary "ACTION" "" "Upgrade Codex CLI to >= $CodexMinVersion via: codex update"
                } else {
                    if ($nonPrefList) {
                        Remove-NonPreferredChannels
                    }
                    $verb = if ($script:MigratedAny) { "migrated" } else { "installed" }
                    $null = Complete-CodexVerification -Verb $verb -PrevVer "" -ExpectedStandaloneBin $newStandalone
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
