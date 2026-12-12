# setup-python.ps1 -- Manages Python via uv (unified manager, Windows)
# Safe to re-run -- idempotent; upgrades installed patches and detects newer
# stable CPython minor/major releases at runtime.
#
# uv is the single source of truth for Python on Windows, macOS, and Linux.
# Behavior on rerun:
#   - Fresh machine (0 uv-managed CPython installed): installs latest stable
#     CPython minor as default (`python`/`python3` shims in %USERPROFILE%\.local\bin).
#   - Already on latest stable minor: runs `uv python upgrade` (patch-upgrades
#     all installed managed minors, zero prompt).
#   - Newer stable minor/major available:
#       * -DryRun / AITOOLS_DRY_RUN=1: logs planned action, changes nothing.
#       * -Force / AITOOLS_FORCE=1 or non-interactive: installs latest stable
#         alongside existing minor and sets latest as default (keeps old minor).
#       * Interactive console: prompts via Read-MenuChoice:
#           [u]pgrade : install latest --default --upgrade, verify python
#                       resolves to latest uv shim, then uninstall old default
#           [i]nstall : install latest alongside + prompt [y/n] for default
#           [s]kip    : stay on current minor (patch-upgrade via uv python
#                       upgrade; asked again next interactive run)
#           [x]abort  : stop this script (exit 2)
#
# Requires uv -- setup-uv.ps1 MUST run before this script.
#
# NOTE: Replaces the previous pymanager-based flow. A legacy pymanager, Microsoft
# Store (MSIX) Python, or winget Python.Python.3.x may still shadow the uv shim on
# PATH -- this script reports the shadowed shim as an error, with an ACTION (D-TS11),
# and does not auto-remove it, so you can clean those up.
#
# See the /tool-registry skill for install source details.
# Usage: setup-python.ps1 [-DryRun] [-Force]

param(
    [switch]$DryRun,
    [switch]$Force
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }
if ($env:AITOOLS_FORCE -eq "1") { $Force = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-python"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

# --- Helpers ---

function Compare-MinorGt([string]$A, [string]$B) {
    $ap = $A.Split('.')
    $bp = $B.Split('.')
    $aMaj = [int]$ap[0]; $aMin = [int]$ap[1]
    $bMaj = [int]$bp[0]; $bMin = [int]$bp[1]
    if ($aMaj -gt $bMaj) { return $true }
    if ($aMaj -lt $bMaj) { return $false }
    return ($aMin -gt $bMin)
}

function Flush-ErrFile([string]$Path, [string]$Label) {
    if ($Path -and (Test-Path -LiteralPath $Path)) {
        try {
            $errText = [IO.File]::ReadAllText($Path)
            if ($errText -and $errText.Trim()) {
                foreach ($line in ($errText -split "`r?`n")) {
                    if ($line.Trim()) { LogDetail "$Label stderr: $line" }
                }
            }
        } finally {
            Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $Path) { LogDetail "Could not remove temp stderr file: $Path" }
        }
    }
}

function Invoke-UvPythonInstall([string[]]$InstallArgs) {
    $out = uv python install @InstallArgs 2>&1 | Out-String
    $rc = $LASTEXITCODE
    if ($rc -ne 0) {
        # Get-AitErrorReason logs the output as detail lines
        Write-AitError "python" "uv python install failed" (Get-AitErrorReason -Output $out -ExitCode $rc)
        return $false
    }
    foreach ($line in ($out.Trim() -split "`r?`n")) {
        $l = $line.TrimEnd()
        if ($l.Trim()) { Log $l }
    }
    return $true
}

function Invoke-UvPythonUpgrade([bool]$HasUpgrade) {
    if (-not $HasUpgrade) { return }
    Log "Upgrading uv-managed Python patch versions..."
    $out = uv python upgrade 2>&1 | Out-String
    $rc = $LASTEXITCODE
    if ($rc -ne 0) {
        Write-AitWarn "python" "uv python upgrade failed: $(Get-AitErrorReason -Output $out -ExitCode $rc)"
        return
    }
    foreach ($line in ($out.Trim() -split "`r?`n")) {
        $l = $line.TrimEnd()
        if ($l.Trim()) { Log $l }
    }
}

function Get-UvPythonProbe {
    Refresh-Path
    $res = @{ Found = $false; IsUv = $false; Path = ""; Version = "" }
    # Get-Command exempt: command-existence check with explicit return
    $pythonCmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $pythonCmd) { return $res }

    $res.Found = $true
    $src = $pythonCmd.Source
    $res.Path = $src

    # Capture stdout ONLY (stderr isolated to temp file so warnings never corrupt version)
    $errFile = [IO.Path]::GetTempFileName()
    $verRaw = ""
    $verRc = 0
    try {
        $verRaw = (python --version 2>$errFile | Out-String)
        $verRc = $LASTEXITCODE
    } finally {
        Flush-ErrFile $errFile "python --version"
    }
    $verLine = ""
    if ($verRc -eq 0 -and $verRaw) {
        $verLine = ($verRaw -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^Python\s+\S' } | Select-Object -First 1)
    }
    if (-not $verLine) { $verLine = "version unknown" }
    $res.Version = $verLine

    $uvBinDir = if ($env:UV_PYTHON_BIN_DIR) { $env:UV_PYTHON_BIN_DIR.TrimEnd('\', '/') } else { "" }
    if ($src -match '\\uv\\' -or $src -match '\.local\\bin') {
        $res.IsUv = $true
    } elseif ($uvBinDir -and ($src.StartsWith("$uvBinDir\", [StringComparison]::OrdinalIgnoreCase) -or $src.StartsWith("$uvBinDir/", [StringComparison]::OrdinalIgnoreCase))) {
        $res.IsUv = $true
    }
    return $res
}

function Write-PythonVerification {
    $probe = Get-UvPythonProbe
    if ($probe.Found) {
        if ($probe.IsUv) {
            LogOk "$($probe.Version) (uv-managed at $($probe.Path))"
            Write-Summary "OK" "python" "$($probe.Version) (uv)"
        } else {
            # A shadowed managed tool is an error, plus an ACTION (D-TS11)
            $shadowDir = Split-Path $probe.Path -Parent
            Write-AitError "python" "shadowed" "python resolves to $($probe.Path) ($($probe.Version)), not the uv shim at $env:USERPROFILE\.local\bin\python.exe"
            Log "$shadowDir precedes %USERPROFILE%\.local\bin in PATH -- the uv shim is shadowed (legacy pymanager / MS Store / winget Python?)"
            Write-Summary "ACTION" "" "Put %USERPROFILE%\.local\bin before $shadowDir in PATH -- python default"
        }
    } else {
        Write-AitError "python" "python not on PATH after uv install" "Get-Command python found nothing; %USERPROFILE%\.local\bin is probably not on PATH"
        Write-Summary "ACTION" "" "Add %USERPROFILE%\.local\bin to PATH -- uv python shims"
    }
}

function Get-UvPythonCatalog {
    $cat = @{
        Ok                = $false
        LatestMinor       = ""
        LatestVersion     = ""
        HighestInstMinor  = ""
        HighestInstVer    = ""
        DefaultMinor      = ""
        DefaultVersion    = ""
        InstalledCount    = 0
        InstalledMinors   = ""
    }
    $errFile = [IO.Path]::GetTempFileName()
    $jsonRaw = ""
    $listRc = 0
    try {
        $jsonRaw = (uv python list --managed-python --output-format json 2>$errFile | Out-String)
        $listRc = $LASTEXITCODE
    } finally {
        Flush-ErrFile $errFile "uv python list"
    }
    if ($listRc -ne 0 -or -not $jsonRaw.Trim()) {
        LogDetail "uv python list --managed-python --output-format json failed (exit $listRc)"
        return $cat
    }

    $items = $null
    try {
        $items = @($jsonRaw | ConvertFrom-Json)
    } catch {
        LogDetail "Failed to parse uv python list JSON output: $($_.Exception.Message)"
        return $cat
    }

    $latest = $null
    $hInst = $null
    $def = $null
    $instSet = @{}
    $uvBinDirNorm = if ($env:UV_PYTHON_BIN_DIR) { $env:UV_PYTHON_BIN_DIR.TrimEnd('\', '/') } else { "" }

    foreach ($item in $items) {
        if (-not $item) { continue }
        if ($item.implementation -ne "cpython") { continue }
        if ($item.variant -ne "default") { continue }
        $vStr = [string]$item.version
        if ($vStr -notmatch '^(\d+)\.(\d+)\.(\d+)$') { continue }
        $maj = [int]$Matches[1]
        $min = [int]$Matches[2]
        $pat = [int]$Matches[3]
        $t = @{ Maj = $maj; Min = $min; Pat = $pat; Minor = "$maj.$min"; Ver = $vStr }

        $isNewerLatest = ($null -eq $latest) -or ($maj -gt $latest.Maj) -or ($maj -eq $latest.Maj -and $min -gt $latest.Min) -or ($maj -eq $latest.Maj -and $min -eq $latest.Min -and $pat -gt $latest.Pat)
        if ($isNewerLatest) { $latest = $t }

        $p = [string]$item.path
        if ($p) {
            $instSet["$maj.$min"] = $true
            $isNewerInst = ($null -eq $hInst) -or ($maj -gt $hInst.Maj) -or ($maj -eq $hInst.Maj -and $min -gt $hInst.Min) -or ($maj -eq $hInst.Maj -and $min -eq $hInst.Min -and $pat -gt $hInst.Pat)
            if ($isNewerInst) { $hInst = $t }
            $leaf = $p -replace '^.*[/\\]', ''
            $leafBase = ($leaf -replace '\.(exe|cmd|bat)$', '').ToLowerInvariant()
            $parentDir = ($p -replace '[/\\][^/\\]*$', '').TrimEnd('\', '/')
            $isDefaultShim = $false
            if (($leafBase -eq "python" -or $leafBase -eq "python3") -and $p -notmatch '[/\\]uv[/\\]python[/\\]') {
                if ($parentDir -match '(^|[/\\])\.local[/\\]bin$' -or ($uvBinDirNorm -and $parentDir.Equals($uvBinDirNorm, [StringComparison]::OrdinalIgnoreCase))) {
                    $isDefaultShim = $true
                }
            }
            if ($isDefaultShim) {
                $isNewerDef = ($null -eq $def) -or ($maj -gt $def.Maj) -or ($maj -eq $def.Maj -and $min -gt $def.Min) -or ($maj -eq $def.Maj -and $min -eq $def.Min -and $pat -gt $def.Pat)
                if ($isNewerDef) { $def = $t }
            }
        }
    }

    if ($null -eq $latest) { return $cat }
    $sortedMinors = @($instSet.Keys | Sort-Object {
        $sp = $_.Split('.')
        ([int]$sp[0]) * 10000 + ([int]$sp[1])
    })

    $cat.Ok = $true
    $cat.LatestMinor = $latest.Minor
    $cat.LatestVersion = $latest.Ver
    if ($hInst) { $cat.HighestInstMinor = $hInst.Minor; $cat.HighestInstVer = $hInst.Ver }
    if ($def) { $cat.DefaultMinor = $def.Minor; $cat.DefaultVersion = $def.Ver }
    $cat.InstalledCount = $sortedMinors.Count
    $cat.InstalledMinors = ($sortedMinors -join ",")
    return $cat
}

# Refresh PATH to pick up tools installed by prior steps (e.g., setup-uv)
Refresh-Path

# --- Require uv (the manager) ---
# Get-Command exempt: command-existence check with explicit error/exit
if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-AitError "python" "uv not installed" "uv is not on PATH; setup-uv must run before setup-python"
    exit 1
}

# --- Feature-detect uv capabilities ---
$uvInstallHelp = uv python install --help 2>&1 | Out-String
$uvListHelp = uv python list --help 2>&1 | Out-String

$hasUpgrade = $false
$upgradeArgs = @()
if ($uvInstallHelp -match '--upgrade') {
    $hasUpgrade = $true
    $upgradeArgs = @('--upgrade')
} else {
    $uvVersion = (uv --version 2>&1 | Out-String).Trim()
    Write-AitAction "python" "$uvVersion is too old for 'uv python install --upgrade' (installing without it) -- upgrade uv" "Upgrade uv, then re-run aitools install"
}

$hasListJson = $false
if ($uvListHelp -match '--output-format') {
    $hasListJson = $true
} else {
    if ($hasUpgrade) {
        $uvVersion = (uv --version 2>&1 | Out-String).Trim()
        Write-AitAction "python" "$uvVersion is too old for 'uv python list --output-format json' (cannot detect newer Python minor releases) -- upgrade uv" "Upgrade uv, then re-run aitools install"
    } else {
        LogDetail "uv also lacks 'uv python list --output-format json'; falling back to unpinned install"
    }
}

# --- Inspect catalog & decide action ---
$catalog = @{ Ok = $false }
if ($hasListJson) {
    $catalog = Get-UvPythonCatalog
}

if (-not $catalog.Ok) {
    if ($hasListJson) {
        Write-AitWarn "python" "could not inspect available Python versions via uv python list -- falling back to unpinned uv python install"
    }
    if ($DryRun) {
        Log "[DRY RUN] Would run unpinned uv python install --default"
        Write-Summary "OK" "python" "dry-run: would install/upgrade"
    } else {
        Log "Installing/updating default uv-managed Python (unpinned fallback)..."
        $cmdArgs = @('--default') + $upgradeArgs + @('--preview-features', 'python-install-default')
        if (Invoke-UvPythonInstall $cmdArgs) { Write-PythonVerification }
    }
} elseif ($catalog.InstalledCount -eq 0) {
    # --- Fresh machine: install latest stable minor as default ---
    $latestMinor = $catalog.LatestMinor
    $latestVer = $catalog.LatestVersion
    if ($DryRun) {
        Log "[DRY RUN] Would install latest stable uv-managed Python $latestVer ($latestMinor) as default"
        Write-Summary "OK" "python" "dry-run: would install $latestMinor"
    } else {
        Log "Installing latest stable uv-managed Python $latestVer ($latestMinor) as default..."
        $cmdArgs = @($latestMinor, '--default') + $upgradeArgs + @('--preview-features', 'python-install-default')
        if (Invoke-UvPythonInstall $cmdArgs) { Write-PythonVerification }
    }
} elseif (-not (Compare-MinorGt $catalog.LatestMinor $catalog.HighestInstMinor)) {
    # --- Already on latest (or newer) stable minor: patch upgrade only ---
    $curMinor = $catalog.HighestInstMinor
    $curVer = $catalog.HighestInstVer
    $latestMinor = $catalog.LatestMinor
    $latestVer = $catalog.LatestVersion
    if ($DryRun) {
        if ($curVer -ne $latestVer) {
            Log "[DRY RUN] Would patch-upgrade uv-managed Python ($curVer -> $latestVer) via uv python upgrade"
            Write-Summary "OK" "python" "dry-run: would upgrade $curMinor"
        } else {
            Log "[DRY RUN] uv-managed Python $curVer is already on latest minor ($latestMinor)"
            Write-Summary "OK" "python" "dry-run: up to date ($curVer)"
        }
    } else {
        if (-not $catalog.DefaultMinor) {
            Log "Setting uv-managed Python $curMinor as default and upgrading patches..."
            $cmdArgs = @($curMinor, '--default') + $upgradeArgs + @('--preview-features', 'python-install-default')
            if (Invoke-UvPythonInstall $cmdArgs) { Write-PythonVerification }
        } elseif ($hasUpgrade) {
            Invoke-UvPythonUpgrade $hasUpgrade
            Write-PythonVerification
        } else {
            Log "Ensuring uv-managed Python $($catalog.DefaultMinor) is installed..."
            $cmdArgs = @($catalog.DefaultMinor, '--default', '--preview-features', 'python-install-default')
            if (Invoke-UvPythonInstall $cmdArgs) { Write-PythonVerification }
        }
    }
} else {
    # --- Newer stable minor/major release available ---
    $latestMinor = $catalog.LatestMinor
    $latestVer = $catalog.LatestVersion
    $oldMinor = if ($catalog.DefaultMinor) { $catalog.DefaultMinor } else { $catalog.HighestInstMinor }
    $oldVer = if ($catalog.DefaultVersion) { $catalog.DefaultVersion } else { $catalog.HighestInstVer }

    if ($DryRun) {
        Log "[DRY RUN] Newer stable Python available: $latestVer (current: $oldVer)"
        if ($Force -or -not (Test-InteractiveConsole)) {
            Log "[DRY RUN] Non-interactive/--force would install Python $latestMinor alongside $oldMinor and set $latestMinor as default"
        } else {
            Log "[DRY RUN] Interactive run would prompt to [u]pgrade or [i]nstall Python $latestMinor (currently $oldVer)"
        }
        Write-Summary "OK" "python" "dry-run: $oldMinor -> $latestMinor"
    } elseif ($Force -or -not (Test-InteractiveConsole)) {
        Log "Newer stable Python $latestVer available (current: $oldVer) -- installing $latestMinor alongside $oldMinor and setting as default..."
        $cmdArgs = @($latestMinor, '--default') + $upgradeArgs + @('--preview-features', 'python-install-default')
        if (Invoke-UvPythonInstall $cmdArgs) { Write-PythonVerification }
    } else {
        # Interactive console: prompt via Read-MenuChoice (interactive-menus.md)
        [Console]::WriteLine("")
        [Console]::WriteLine("[PYTHON] Newer stable Python release available: $latestVer (current: $oldVer)")
        [Console]::WriteLine("")
        [Console]::WriteLine("  [u]pgrade : replace Python $oldMinor with $latestMinor as default (uninstalls $oldMinor)")
        [Console]::WriteLine("  [i]nstall : install Python $latestMinor alongside $oldMinor (asks whether to set as default)")
        [Console]::WriteLine("  [s]kip    : stay on Python $oldMinor (patch-upgrade only; asked again next run)")
        [Console]::WriteLine("  [x]abort  : stop this script (exit 2)")

        $pyChoice = Read-MenuChoice -Valid @("u","i","s","x") -Default "s" -DefaultDesc "skip (stay on Python $oldMinor)" -Context "python minor upgrade" -Prompt "  choice [u/i/s/x]: "

        switch ($pyChoice) {
            "u" {
                Log "Upgrading uv-managed Python from $oldMinor to $latestMinor (will replace $oldMinor after verification)..."
                $cmdArgs = @($latestMinor, '--default') + $upgradeArgs + @('--preview-features', 'python-install-default')
                if (Invoke-UvPythonInstall $cmdArgs) {
                    # CRITICAL UNINSTALL SAFETY GUARD:
                    # Never uninstall $oldMinor until python resolves to the new
                    # $latestMinor uv-managed shim.
                    $probe = Get-UvPythonProbe
                    $expectedPrefix = "Python $latestMinor."
                    if (-not $probe.Found -or -not $probe.IsUv -or -not $probe.Version.StartsWith($expectedPrefix)) {
                        $gotPath = if ($probe.Path) { $probe.Path } else { "not found" }
                        $gotVer = if ($probe.Version) { $probe.Version } else { "unknown" }
                        Write-AitError "python" "upgrade verification failed" "expected uv-managed Python $latestMinor after install, got $gotPath ($gotVer); kept Python $oldMinor installed"
                    } else {
                        Log "Verified $($probe.Version) at $($probe.Path) -- uninstalling replaced Python $oldMinor..."
                        $uninstOut = uv python uninstall $oldMinor 2>&1 | Out-String
                        $uninstRc = $LASTEXITCODE
                        if ($uninstRc -ne 0) {
                            Write-AitWarn "python" "installed Python $latestMinor as default, but could not uninstall Python ${oldMinor}: $(Get-AitErrorReason -Output $uninstOut -ExitCode $uninstRc)"
                        } else {
                            LogOk "Replaced Python $oldMinor with $latestMinor (uninstalled $oldMinor)"
                            if ($catalog.InstalledCount -gt 1) {
                                $otherMinors = @($catalog.InstalledMinors -split ',' | Where-Object { $_ -and $_ -ne $oldMinor })
                                if ($otherMinors.Count -gt 0) {
                                    Log "Other installed Python minors ($($otherMinors -join ',')) were left untouched"
                                }
                            }
                        }
                        LogOk "$($probe.Version) (uv-managed at $($probe.Path))"
                        Write-Summary "OK" "python" "$($probe.Version) (uv)"
                    }
                }
            }
            "i" {
                $setDefault = Read-MenuChoice -Valid @("y","yes","n","no") -Default "n" -DefaultDesc "keep Python $oldMinor as default" -Context "python default" -Prompt "  Set Python $latestMinor as default? [y/n]: "
                if ($setDefault -eq "y" -or $setDefault -eq "yes") {
                    Log "Installing uv-managed Python $latestMinor alongside $oldMinor and setting as default..."
                    $cmdArgs = @($latestMinor, '--default') + $upgradeArgs + @('--preview-features', 'python-install-default')
                    if (Invoke-UvPythonInstall $cmdArgs) { Write-PythonVerification }
                } else {
                    Log "Installing uv-managed Python $latestMinor alongside $oldMinor (keeping $oldMinor as default)..."
                    $cmdArgs = @($latestMinor) + $upgradeArgs
                    if (Invoke-UvPythonInstall $cmdArgs) {
                        Invoke-UvPythonUpgrade $hasUpgrade
                        Write-PythonVerification
                    }
                }
            }
            "s" {
                Log "Skipping Python $latestMinor (staying on $oldMinor; will ask again on next interactive run)"
                Invoke-UvPythonUpgrade $hasUpgrade
                Write-PythonVerification
            }
            "x" {
                Invoke-ManagedAbort
            }
        }
    }
}

# --- pip note ---
# uv-managed CPython bundles pip; prefer `uv pip` for project work.
if (-not $DryRun -and $errors -eq 0) {
    # Get-Command exempt: command-existence check with if/else fallback
    if (Get-Command pip -ErrorAction SilentlyContinue) {
        $pipVersion = pip --version 2>$null
        if ($pipVersion) { LogOk "pip available: $pipVersion" }
    } else {
        Log "pip not on PATH as a standalone command -- use 'uv pip' or 'python -m pip'"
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
