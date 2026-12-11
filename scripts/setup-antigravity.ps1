# setup-antigravity.ps1 -- Installs/updates Google Antigravity (CLI, Agents UI, IDE) on Windows.
# Safe to re-run -- detects existing installs and upgrades or verifies as needed.
#
# Three surfaces (distinct distributions, shared OAuth auth layer):
#   1. antigravity cli  (agy): official native install.ps1; updates via `agy update`;
#                       checks auth via `agy login --status`.
#   2. antigravity      (Agents UI / App 2.0): WinGet `Google.Antigravity` (Scope: user,
#                       no admin required; vendor auto-updates).
#   3. antigravity ide  (standalone IDE): WinGet `Google.AntigravityIDE` (Scope: user,
#                       no admin required; vendor auto-updates).
#
# Usage: setup-antigravity.ps1 [-DryRun]   (AITOOLS_DRY_RUN=1 is the same)
# Test overrides:
#   AITOOLS_AGY_INSTALL_SCRIPT  Optional local .ps1 installer path for offline tests
#                               (default: downloads https://antigravity.google/cli/install.ps1)
#   AITOOLS_SKIP_REFRESH_PATH   Set to 1 in isolated tests to prevent Refresh-Path from
#                               merging host Machine/User PATH entries
#
# Note: Windows install paths (%LOCALAPPDATA%\agy\bin\agy.exe and WinGet per-user app paths)
# are marked # UNVERIFIED until verified on a live Windows 11 workstation.
# See the /tool-registry skill and reference/evaluations/antigravity-multiplatform-2026-12-10.md.

param(
    [switch]$DryRun
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-antigravity"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($DryRun) {
    Log "[DRY RUN] Preview mode -- nothing will be installed or upgraded"
}

$AgyInstallUrl = "https://antigravity.google/cli/install.ps1"

# OK status text: at most 30 characters (script-standards.md).
function Get-ShortDetail([string]$Text) {
    if ($Text.Length -gt 30) { return $Text.Substring(0, 27) + "..." }
    return $Text
}

# ============================================================
# 1. Antigravity CLI (agy)
# ============================================================
Log "Antigravity CLI (agy)"

$agyCmd = $null
$agyOnPath = $false
# Get-Command exempt: command-existence check with if/else fallback
$foundCmd = Get-Command agy -ErrorAction SilentlyContinue
if ($foundCmd) {
    $agyCmd = $foundCmd.Source
    $agyOnPath = $true
} elseif ($env:LOCALAPPDATA) {
    # UNVERIFIED on live Windows: %LOCALAPPDATA%\agy\bin\agy.exe per official install.ps1
    $fallbackExe = Join-Path $env:LOCALAPPDATA "agy\bin\agy.exe"
    if (Test-Path -LiteralPath $fallbackExe -PathType Leaf) {
        $agyCmd = $fallbackExe
    }
}

if ($agyCmd) {
    # 2>$null: version probe stderr ignored; fallback handles empty output
    $agyVersion = (& $agyCmd --version 2>$null | Select-Object -First 1)
    if ($agyVersion) { $agyVersion = "$agyVersion".Trim() }
    LogOk "Antigravity CLI already installed ($(if ($agyVersion) { $agyVersion } else { 'unknown' }))"
    Log "Install path: $agyCmd"

    if (-not $agyOnPath) {
        $agyDir = Split-Path -Parent $agyCmd
        Write-AitError "antigravity cli" "installed but not on PATH" "$agyDir is not on PATH"
        Write-Summary "ACTION" "" "Add $agyDir to PATH and restart your terminal"
    } elseif ($DryRun) {
        Log "[DRY RUN] Would run: agy update"
        $dryVer = if ($agyVersion) { $agyVersion } else { "installed" }
        Write-Summary "OK" "antigravity cli" (Get-ShortDetail "dry-run: $dryVer")
    } else {
        Log "Running agy update..."
        $global:LASTEXITCODE = 0
        $updateOut = (& $agyCmd update 2>&1 | Out-String)
        $updateRc = $LASTEXITCODE
        if ($updateRc -ne 0) {
            # Installed binary still works: Standard 3 WARN + OK
            Write-AitWarn "antigravity cli" ("agy update failed (exit $updateRc): " + (Get-AitErrorReason -Output $updateOut -ExitCode $updateRc))
        } else {
            foreach ($uLine in ($updateOut -split "`r?`n")) {
                if ($uLine.Trim()) { Log $uLine.TrimEnd() }
            }
            LogOk "agy update finished"
        }
        # Re-read version after update; 2>$null stderr ignored, fallback keeps prior version
        $newVer = (& $agyCmd --version 2>$null | Select-Object -First 1)
        if ($newVer) { $agyVersion = "$newVer".Trim() }
        Write-Summary "OK" "antigravity cli" (Get-ShortDetail $(if ($agyVersion) { $agyVersion } else { "installed" }))
    }
} else {
    if ($DryRun) {
        Log "[DRY RUN] Would run: irm $AgyInstallUrl | iex"
        Write-Summary "OK" "antigravity cli" "dry-run: would install"
    } else {
        Log "Installing Antigravity CLI via official native installer..."
        $installOut = ""
        $installFailed = $false
        $tmpInstall = $null
        try {
            $installerToRun = $null
            if ($env:AITOOLS_AGY_INSTALL_SCRIPT) {
                $installerToRun = $env:AITOOLS_AGY_INSTALL_SCRIPT
            } else {
                $tmpInstall = Join-Path ([IO.Path]::GetTempPath()) ("antigravity-install-" + [guid]::NewGuid().ToString("N") + ".ps1")
                Invoke-RestMethod -Uri $AgyInstallUrl -OutFile $tmpInstall -ErrorAction Stop
                $installerToRun = $tmpInstall
            }
            # Run in a child pwsh process so an `exit 0`/`exit 1` inside install.ps1
            # cannot terminate setup-antigravity.ps1 before Sub-steps 2 and 3 run.
            $pwshExe = (Get-Process -Id $PID).Path
            $global:LASTEXITCODE = 0
            $installOut = (& $pwshExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $installerToRun 2>&1 | Out-String)
            $installRc = $LASTEXITCODE
            foreach ($iLine in ($installOut -split "`r?`n")) {
                if ($iLine.Trim()) { Log $iLine.TrimEnd() }
            }
            if ($installRc -ne 0) {
                $installFailed = $true
                Write-AitError "antigravity cli" "Antigravity CLI install script failed (exit $installRc)" (Get-AitErrorReason -Output $installOut -ExitCode $installRc)
            }
        } catch {
            $installFailed = $true
            Write-AitError "antigravity cli" "Antigravity CLI install failed" (Get-AitErrorReason -Output $installOut -ExitCode 1 -ErrorRecord $_)
        } finally {
            if ($tmpInstall -and (Test-Path -LiteralPath $tmpInstall)) {
                # SilentlyContinue: temp file cleanup is best-effort; verified right below
                Remove-Item -LiteralPath $tmpInstall -Force -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $tmpInstall) {
                    LogDetail "setup-antigravity: could not remove temp installer $tmpInstall"
                }
            }
        }

        if (-not $installFailed) {
            if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") { Refresh-Path }
            # Get-Command exempt: command-existence check with if/else fallback
            $postCmd = Get-Command agy -ErrorAction SilentlyContinue
            if ($postCmd) {
                $agyCmd = $postCmd.Source
                $agyOnPath = $true
                # 2>$null: version probe stderr ignored; fallback handles empty output
                $agyVersion = (& $agyCmd --version 2>$null | Select-Object -First 1)
                if ($agyVersion) { $agyVersion = "$agyVersion".Trim() }
                LogOk "Antigravity CLI installed ($(if ($agyVersion) { $agyVersion } else { 'unknown' }))"
                Log "Install path: $agyCmd"
                Write-Summary "OK" "antigravity cli" (Get-ShortDetail $(if ($agyVersion) { $agyVersion } else { "installed" }))
            } else {
                # UNVERIFIED on live Windows: %LOCALAPPDATA%\agy\bin\agy.exe per official install.ps1
                $fallbackExe = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "agy\bin\agy.exe" } else { "" }
                if ($fallbackExe -and (Test-Path -LiteralPath $fallbackExe -PathType Leaf)) {
                    $agyCmd = $fallbackExe
                    $agyDir = Split-Path -Parent $fallbackExe
                    Write-AitError "antigravity cli" "installed but not on PATH" "$agyDir is not on PATH"
                    Write-Summary "ACTION" "" "Add $agyDir to PATH and restart your terminal"
                } else {
                    Write-AitError "antigravity cli" "installed but not on PATH" "restart the terminal and re-run"
                }
            }
        }
    }
}

# Read-only auth status check (when agy is on PATH and not dry-run)
if ($agyOnPath -and $agyCmd -and -not $DryRun) {
    $global:LASTEXITCODE = 0
    $authOut = (& $agyCmd login --status 2>&1 | Out-String)
    $authRc = $LASTEXITCODE
    if ($authRc -eq 0) {
        $authLine = (($authOut -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 1)
        LogOk "Antigravity auth: $(if ($authLine) { $authLine.Trim() } else { 'authenticated' })"
    } elseif ($env:AGY_ADC_AUTH -eq "true") {
        LogOk "Antigravity auth: AGY_ADC_AUTH=true set (ADC mode)"
    } else {
        Write-AitAction "antigravity cli" "not authenticated -- run: agy login (agy login --status exit $authRc)" "Run: agy login"
    }
}

# ============================================================
# Helper: Windows WinGet GUI app installer (Antigravity App & IDE)
# ============================================================
function Get-WingetInstalledVersion {
    param([string]$ListOutput, [string]$PackageId)
    $idPattern = '(?:^|\s)' + [regex]::Escape($PackageId) + '\s+([0-9][0-9A-Za-z._-]*)'
    foreach ($line in ($ListOutput -split "`r?`n")) {
        if ($line -match $idPattern) {
            return $Matches[1]
        }
    }
    return "installed"
}

function Install-AntigravityWingetApp {
    param(
        [Parameter(Mandatory)][string]$ToolName,
        [Parameter(Mandatory)][string]$DisplayName,
        [Parameter(Mandatory)][string]$PackageId
    )
    Log $DisplayName

    # Get-Command exempt: command-existence check with if/else fallback
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-AitAction $ToolName "winget not found -- install $DisplayName manually" "Install winget (App Installer) or download $DisplayName from https://antigravity.google/download"
        return
    }

    $exactIdRegex = '(?m)(?:^|\s)' + [regex]::Escape($PackageId) + '(?:\s|$)'

    # Check existing installation (Scope: user per-user installer; # UNVERIFIED on live Windows)
    $global:LASTEXITCODE = 0
    $listOut = (winget list --exact --id $PackageId --accept-source-agreements 2>&1 | Out-String)
    $listRc = $LASTEXITCODE
    if ($listRc -eq 0 -and ($listOut -match $exactIdRegex)) {
        $ver = Get-WingetInstalledVersion -ListOutput $listOut -PackageId $PackageId
        LogOk "$DisplayName already installed ($ver; auto-updates natively)"
        if ($DryRun) {
            Write-Summary "OK" $ToolName (Get-ShortDetail "dry-run: $ver")
        } else {
            Write-Summary "OK" $ToolName (Get-ShortDetail $ver)
        }
        return
    }

    if ($DryRun) {
        Log "[DRY RUN] Would run: winget install --exact --id $PackageId --source winget --accept-package-agreements --accept-source-agreements"
        Write-Summary "OK" $ToolName "dry-run: would install"
        return
    }

    Log "Installing $DisplayName via winget ($PackageId)..."
    $global:LASTEXITCODE = 0
    $wingetOut = (winget install --exact --id $PackageId --source winget --accept-package-agreements --accept-source-agreements 2>&1 | Out-String)
    $installRc = $LASTEXITCODE
    if ($installRc -ne 0) {
        Write-AitError $ToolName "winget install failed" (Get-AitErrorReason -Output $wingetOut -ExitCode $installRc)
        return
    }
    Log-WingetOutput $wingetOut
    if ($env:AITOOLS_SKIP_REFRESH_PATH -ne "1") { Refresh-Path }

    # Verify installed version via winget list
    $global:LASTEXITCODE = 0
    $verifyOut = (winget list --exact --id $PackageId --accept-source-agreements 2>&1 | Out-String)
    $verifyRc = $LASTEXITCODE
    $ver = if ($verifyRc -eq 0 -and ($verifyOut -match $exactIdRegex)) {
        Get-WingetInstalledVersion -ListOutput $verifyOut -PackageId $PackageId
    } else {
        "installed"
    }
    LogOk "$DisplayName installed ($ver)"
    Write-Summary "OK" $ToolName (Get-ShortDetail $ver)
}

# ============================================================
# 2. Antigravity App / Agents UI (2.0)
# ============================================================
Install-AntigravityWingetApp -ToolName "antigravity" -DisplayName "Antigravity (Agents UI)" -PackageId "Google.Antigravity"

# ============================================================
# 3. Antigravity IDE (standalone)
# ============================================================
Install-AntigravityWingetApp -ToolName "antigravity ide" -DisplayName "Antigravity IDE" -PackageId "Google.AntigravityIDE"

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
