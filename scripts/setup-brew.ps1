# setup-brew.ps1 -- Homebrew on Windows: not applicable.
# Homebrew is macOS-only in aitools (commander decision 2026-12-12). This script
# reports one OK row "n/a (windows)" and exits; it exists so the .sh/.ps1 pair is
# complete and both installers run Step 0b in lockstep. The macOS install/update
# lives in setup-brew.sh.
# Safe to re-run -- changes nothing.
# Platform: Windows 11 (environment always local).
# Install source and platform status: the /tool-registry skill, entry "brew"
# (macOS supported, Windows n/a, Linux n/a).
#
# Usage: setup-brew.ps1 [-DryRun]   (AITOOLS_DRY_RUN=1 is the same; no other effect)

param(
    [switch]$DryRun
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-brew"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($DryRun) { Log "[DRY RUN] Preview mode -- nothing to install on this platform" }

Log "n/a on windows: Homebrew is macOS-only in aitools; nothing changed"
Write-Summary "OK" "brew" "n/a (windows)"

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
