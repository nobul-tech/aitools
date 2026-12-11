# setup-user-antigravity.ps1 -- Deploy the local aitools Antigravity plugin and shared skills (Windows)
# Safe to re-run -- checks each file and skill and skips what is already up to date.
# Platform: Windows. On macOS/Linux, use setup-user-antigravity.sh.
# Tool registry metadata: managed via the /tool-registry skill.
# Windows Antigravity config path (%USERPROFILE%\.gemini\config) is # UNVERIFIED pending Windows 11 trial.
#
# Does three things (only when %USERPROFILE%\.gemini\config exists -- never creates it):
#   1. Deploys plugin.json (-NoReview: read-only internal manifest, backup kept)
#      and rules\aitools-bootstrap.md (diff review + adopt) from .aitools\antigravity\
#      (fallback: <repo>\shared\antigravity\) into .gemini\config\plugins\aitools\
#      via Deploy-ManagedFile (backup, validation).
#   2. Logs an informational notice if enabled chrome-devtools-plugin is behind
#      scripts\vendored-skills.json (read-only).
#   3. Fans out .aitools\skills\* into .gemini\config\plugins\aitools\skills\
#      via Invoke-HarnessSkillsFanout with a dynamic 3-state enabled-plugin collision guard
#      (reusing Get-AntigravityEnabledPluginInfo; excludes 'aitools' itself so overlapping
#      skills from enabled Marketplace plugins like chrome-devtools-plugin are skipped
#      while chrome-devtools-aitools and all non-overlapping skills always deploy).
#
# Managed:
#   %USERPROFILE%\.gemini\config\plugins\aitools\plugin.json
#   %USERPROFILE%\.gemini\config\plugins\aitools\rules\aitools-bootstrap.md
#   %USERPROFILE%\.gemini\config\plugins\aitools\skills\<name>\** (non-colliding harness skills)
# Preserved / untouched:
#   %USERPROFILE%\.gemini\config\config.json (read-only inspection only; NEVER modified)
#   %USERPROFILE%\.gemini\config\mcp_config.json (owned by setup-user-mcp.ps1)
#   %USERPROFILE%\.gemini\config\plugins\aitools\hooks.json (kept absent; hooks owned by setup-user-hooks)
#   All other plugins under %USERPROFILE%\.gemini\config\plugins\ and any unmanaged files/skills.
#
# Usage: setup-user-antigravity.ps1 [-DryRun] [-Force] [-Help]

# --- BEGIN antigravity body (extracted by build-deploy) ---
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
Initialize-Logging "setup-user-antigravity"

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
    Write-AitError "antigravity" "bad arguments" "unknown option: $($args -join ' ') (see -Help)"
    exit 1
}
if ($Force) { $env:AITOOLS_FORCE = "1" }
if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# --- Presence guard: never create %USERPROFILE%\.gemini\config on non-Antigravity machines ---
# UNVERIFIED on Windows 11 (Get-AntigravityConfigDir honors AITOOLS_ANTIGRAVITY_CONFIG_DIR in tests)
$geminiConfigDir = Get-AntigravityConfigDir
if (-not (Test-Path -LiteralPath $geminiConfigDir -PathType Container)) {
    Log "Antigravity config directory not found ($geminiConfigDir) -- skipping (not installed)"
    Write-Summary "OK" "antigravity" "n/a (not installed)"
    exit 0
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoDir = Split-Path -Parent $scriptDir
$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$harnessAgyDir = Join-Path (Join-Path $homeDir ".aitools") "antigravity"
$repoAgyDir = Join-Path (Join-Path $repoDir "shared") "antigravity"
$pluginDir = Join-Path (Join-Path $geminiConfigDir "plugins") "aitools"

if (Test-Path -LiteralPath $harnessAgyDir -PathType Container) {
    $payloadSrc = $harnessAgyDir
} elseif (Test-Path -LiteralPath $repoAgyDir -PathType Container) {
    $payloadSrc = $repoAgyDir
} else {
    $payloadSrc = ""
}

$adoptRepo = ""
if (Test-Path -LiteralPath (Join-Path (Join-Path $repoDir "shared") "skills") -PathType Container) {
    $adoptRepo = $repoDir
}

# =========================================================================
# Step 1: Deploy local plugin manifest and <2 KB always-on bootstrap rule
# =========================================================================
Log "Step 1: Antigravity bootstrap plugin ($pluginDir)"

if (-not $payloadSrc) {
    Write-AitError "antigravity plugin" "plugin payload not found" "neither $harnessAgyDir nor $repoAgyDir exists -- run deploy-harness first"
} else {
    $dirOk = $true
    if (-not $DryRun) {
        $rulesDestDir = Join-Path $pluginDir "rules"
        try {
            [void][System.IO.Directory]::CreateDirectory($rulesDestDir)
        } catch {
            Write-AitError "antigravity plugin" "cannot create plugin directory" (Get-AitErrorReason -ErrorRecord $_)
            $dirOk = $false
        }
        if ($dirOk -and -not (Test-Path -LiteralPath $rulesDestDir -PathType Container)) {
            Write-AitError "antigravity plugin" "cannot create plugin directory" "$rulesDestDir is not a directory"
            $dirOk = $false
        }
    }

    if ($dirOk) {
        Initialize-DeployTracker
        $errsBefore = $script:errors
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)

        foreach ($rel in @("plugin.json", "rules/aitools-bootstrap.md")) {
            $relNative = $rel -replace '/', [IO.Path]::DirectorySeparatorChar
            $srcPath = Join-Path $payloadSrc $relNative
            $destPath = Join-Path $pluginDir $relNative
            $adoptPath = ""
            $repoCand = Join-Path $repoAgyDir $relNative
            if (Test-Path -LiteralPath $repoCand -PathType Leaf) {
                $adoptPath = $repoCand
            }

            if (-not (Test-Path -LiteralPath $srcPath -PathType Leaf)) {
                Write-AitError "antigravity plugin" "missing source: $rel" "$srcPath not found"
                Record-DeployOutcome -Outcome "failed" -ToolName "antigravity plugin" -ItemName $rel
                continue
            }

            $content = ""
            try {
                $content = [System.IO.File]::ReadAllText($srcPath, $utf8NoBom)
            } catch {
                Write-AitError "antigravity plugin" "cannot read $rel" (Get-AitErrorReason -ErrorRecord $_)
                Record-DeployOutcome -Outcome "failed" -ToolName "antigravity plugin" -ItemName $rel
                continue
            }

            $noReview = ($rel -ceq "plugin.json")
            $res = Deploy-ManagedFile -NoReview:$noReview -Content $content -DestPath $destPath -ToolName "antigravity plugin" -ItemName $rel -AdoptPath $adoptPath
            if ($res -is [array]) { $res = $res[-1] }
            if ($res -notin @("created", "updated", "verified", "accept & adopt", "skipped", "failed")) {
                Write-AitError "antigravity plugin" "unexpected deploy result for $rel" "$res"
                $res = "failed"
            }

            # Post-write validation on live runs
            if (-not $DryRun -and (Test-Path -LiteralPath $destPath -PathType Leaf) -and
                    $res -in @("created", "updated", "verified", "accept & adopt")) {
                $destInfo = Get-Item -LiteralPath $destPath
                if ($destInfo.Length -eq 0) {
                    Write-AitError "antigravity plugin" "validation failed: $rel" "$destPath is empty after deploy"
                    $res = "failed"
                } elseif ($rel -ceq "plugin.json") {
                    try {
                        $vRaw = ([System.IO.File]::ReadAllText($destPath, $utf8NoBom)) -replace '^\uFEFF', ''
                        $vObj = $vRaw | ConvertFrom-Json -NoEnumerate
                        if (-not (Test-AitLibJsonObject $vObj) -or -not ($vObj.PSObject.Properties.Name -contains "name") -or $vObj.name -isnot [string] -or -not $vObj.name.Trim()) {
                            throw "missing string name"
                        }
                    } catch {
                        Write-AitError "antigravity plugin" "validation failed: plugin.json" $_.Exception.Message
                        $res = "failed"
                    }
                } elseif ($rel -ceq "rules/aitools-bootstrap.md") {
                    try {
                        $bRaw = ([System.IO.File]::ReadAllText($destPath, $utf8NoBom)) -replace '^\uFEFF', ''
                        $firstLine = ($bRaw -split "`r?`n", 2)[0]
                        if (-not $firstLine.StartsWith("---")) {
                            Write-AitError "antigravity plugin" "validation failed: $rel" "missing YAML frontmatter (trigger: always_on)"
                            $res = "failed"
                        } elseif ($destInfo.Length -ge 2048) {
                            Write-AitError "antigravity plugin" "validation failed: $rel" "size $($destInfo.Length) bytes exceeds 2048-byte budget"
                            $res = "failed"
                        }
                    } catch {
                        Write-AitError "antigravity plugin" "validation failed: $rel" $_.Exception.Message
                        $res = "failed"
                    }
                }
            }

            Record-DeployOutcome -Outcome $res -ToolName "antigravity plugin" -ItemName $rel
        }

        if ($DryRun) {
            $dryText = if ($script:dtFailed -gt 0) { "dry run (no files written), $($script:dtFailed) failed" } else { "dry run (no files written)" }
            Write-Summary "OK" "antigravity plugin" $dryText
        } else {
            Write-DeployTrackerSummary "antigravity plugin"
            if ($script:dtFailed -eq 0 -and $script:errors -eq $errsBefore) {
                LogOk "Antigravity plugin: $($script:deployTrackerText) in $pluginDir"
            } else {
                Log "Antigravity plugin: $($script:deployTrackerText) in $pluginDir"
            }
        }
    }
}

# =========================================================================
# Step 2: Informational check for lagging enabled chrome-devtools-plugin
# =========================================================================
$vendoredManifest = Join-Path $scriptDir "vendored-skills.json"
if (Test-Path -LiteralPath $vendoredManifest -PathType Leaf) {
    Test-AntigravityPluginVersionLag -GeminiConfigDir $geminiConfigDir -VendoredManifest $vendoredManifest
}

# =========================================================================
# Step 3: Fan out shared skills with dynamic 3-state enabled-plugin guard
# =========================================================================
$skillsDest = Join-Path $pluginDir "skills"
Log "Step 3: Antigravity skills fan-out ($skillsDest)"

$pluginInfo = Get-AntigravityEnabledPluginInfo -GeminiConfigDir $geminiConfigDir -ExcludePlugin "aitools"
Invoke-HarnessSkillsFanout -ToolName "antigravity skills" -DestDir $skillsDest -AitoolsRepo $adoptRepo -Dotprofile "" -SkipSkills $pluginInfo.Skills
# --- END antigravity body (extracted by build-deploy) ---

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
