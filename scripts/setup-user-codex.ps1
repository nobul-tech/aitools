# setup-user-codex.ps1 -- Deploy %USERPROFILE%\.codex\AGENTS.md and merge config.toml (Windows)
# Safe to re-run -- checks each file and skips what is already up to date.
# Platform: Windows. On macOS/Linux, use setup-user-codex.sh.
# Tool registry metadata: managed via the /tool-registry skill.
#
# Intent:
#   Purpose: Deploy inlined user instructions and Always-On harness rules into
#     %USERPROFILE%\.codex\AGENTS.md (enforcing Codex's 65,536-byte
#     project_doc_max_bytes cap) and merge managed keys into
#     %USERPROFILE%\.codex\config.toml via Invoke-TomlConfigMerge when OpenAI
#     Codex CLI or its config directory is installed.
#   Scope: Windows user-scope Codex fan-out (.codex\AGENTS.md and
#     .codex\config.toml). Relies exclusively on universal .agents\skills\ for
#     skills and never creates .codex\skills\ or .codex\rules\. macOS/Linux
#     lives in scripts/setup-user-codex.sh.
#   Audience: `aitools` / `aitools install` orchestrators, MDM endpoints, Codex
#     CLI users on Windows 11, and automated test suites.
#
# Does two things (only when $env:CODEX_HOME / %USERPROFILE%\.codex exists or codex CLI is installed):
#   1. Deploys inlined .codex\AGENTS.md from .aitools\instructions\USER.md and
#      non-retired .aitools\rules\*.md (honoring .aitools-rules-manifest),
#      enforcing <= 65,536 UTF-8 bytes pre-write and post-write (with rollback on
#      violation) and emitting a non-blocking WARN if AGENTS.override.md exists.
#   2. Merges managed defaults (project_doc_max_bytes = 65536,
#      [features] multi_agent = true) + optional profile.json codex.config leaves
#      into .codex\config.toml via Invoke-TomlConfigMerge (preserving [hooks.state],
#      user tables/keys, and comments).
#
# Managed:
#   %USERPROFILE%\.codex\AGENTS.md (compiled from .aitools\instructions\USER.md + .aitools\rules\*.md; no adopt)
#   %USERPROFILE%\.codex\config.toml managed keys: project_doc_max_bytes, features.multi_agent,
#     plus every leaf of profile.json codex.config (profile overrides defaults)
# Preserved / untouched:
#   %USERPROFILE%\.codex\config.toml: [hooks.state], all other user keys, tables, comments, blank lines
#   %USERPROFILE%\.codex\AGENTS.override.md (never modified; non-blocking WARN when present)
#   %USERPROFILE%\.codex\skills\ (including .codex\skills\.system\): NEVER created or modified
#     (Codex reads universal .agents\skills\ fanned out by setup-user-agents.ps1)
#   %USERPROFILE%\.codex\rules\: NEVER created or written with Markdown (Starlark execpolicy only)
#
# Usage: setup-user-codex.ps1 [-DryRun] [-Force] [-Help]

# --- BEGIN codex body (extracted by build-deploy) ---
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
Initialize-Logging "setup-user-codex"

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
    Write-AitError "codex" "bad arguments" "unknown option: $($args -join ' ') (see -Help)"
    exit 1
}
if ($Force) { $env:AITOOLS_FORCE = "1" }
if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# --- Presence guard: never create .codex when neither dir nor codex CLI exists ---
$codexDir = Get-CodexConfigDir
if (-not (Test-CodexInstalled)) {
    Log "Codex CLI and config directory ($codexDir) not found -- skipping (not installed)"
    Write-Summary "OK" "codex" "n/a (not installed)"
    exit 0
}

# Ensure $codexDir exists when codex CLI is installed (respecting -DryRun)
if ((Test-Path -LiteralPath $codexDir) -and -not (Test-Path -LiteralPath $codexDir -PathType Container)) {
    Write-AitError "codex" "cannot create config dir" "$codexDir is not a directory"
    exit 1
}
if (-not (Test-Path -LiteralPath $codexDir -PathType Container)) {
    if ($DryRun) {
        Log "[DRY RUN] Would create $codexDir"
    } else {
        try {
            New-Item -ItemType Directory -Path $codexDir -Force -ErrorAction Stop | Out-Null
        } catch {
            Write-AitError "codex" "cannot create config dir" (Get-AitErrorReason -ErrorRecord $_)
            exit 1
        }
        if (-not (Test-Path -LiteralPath $codexDir -PathType Container)) {
            Write-AitError "codex" "cannot create config dir" "$codexDir is not a directory"
            exit 1
        }
    }
}

$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Format-CodexNormalizedMd([string]$RawText) {
    $t = $RawText -replace '^\uFEFF', ''
    $t = $t -replace "`r`n?", "`n"
    $fmMatch = [regex]::Match($t, '\A---[ \t]*\n(?:.*?\n)?---[ \t]*(?:\n|\z)', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if ($fmMatch.Success) {
        $t = $t.Substring($fmMatch.Length)
        $t = $t -replace '\A\n+', ''
    }
    $t = $t -replace '\n+\z', ''
    return $t
}

# =========================================================================
# Step 1: Deploy inlined .codex\AGENTS.md (USER.md + Always-On harness rules)
# =========================================================================
$userMdSrc = Join-Path (Join-Path (Join-Path $homeDir ".aitools") "instructions") "USER.md"
$harnessRulesDir = Join-Path (Join-Path $homeDir ".aitools") "rules"
$codexRulesManifest = Join-Path $harnessRulesDir ".aitools-rules-manifest"
$agentsDest = Join-Path $codexDir "AGENTS.md"
$codexOverride = Join-Path $codexDir "AGENTS.override.md"
$codexAgentsMaxBytes = 65536
$codexPostWriteMaxBytes = $codexAgentsMaxBytes
if ($env:AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES -match '^\d+$') {
    $codexPostWriteMaxBytes = [int]$env:AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES
}

Log "Step 1: Codex user instructions ($agentsDest)"

# Non-blocking warning if AGENTS.override.md exists (Codex gives it precedence over AGENTS.md)
if (Test-Path -LiteralPath $codexOverride) {
    Write-AitWarn "codex agents" "AGENTS.override.md exists at $codexOverride and shadows AGENTS.md in Codex"
}

$manifestFailed = $false
$rulesNeedRebuild = $false
$listedNames = New-Object System.Collections.Generic.List[string]
$retiredSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$rulesRebuildHint = "Run aitools to rebuild ~/.aitools/rules and its manifest"

$entries = @()
$rulesDirReadable = $false
$rulesDirFailed = $false
if (Test-Path -LiteralPath $harnessRulesDir -PathType Container) {
    try {
        $entries = @(Get-ChildItem -LiteralPath $harnessRulesDir -Force -ErrorAction Stop)
        [Array]::Sort($entries, [Comparison[object]]{ param($x, $y) [string]::CompareOrdinal($x.Name, $y.Name) })
        $rulesDirReadable = $true
    } catch {
        Write-AitError "codex agents" "cannot read harness rules" (Get-AitErrorReason -ErrorRecord $_)
        $rulesDirFailed = $true
    }
}

if ($rulesDirReadable) {
    if (-not (Test-Path -LiteralPath $codexRulesManifest)) {
        Log "No rules manifest at $codexRulesManifest -- every rule inlined"
    } else {
        $manifest = $null
        try {
            $manifest = Read-RulesManifest $codexRulesManifest
        } catch {
            Write-AitError "codex agents" "cannot read rules manifest" (Get-AitErrorReason -ErrorRecord $_)
            Log "every rule inlined"
            $manifestFailed = $true
        }
        if ($manifest -and $manifest.Status -eq "header-bad") {
            LogDetail "rules manifest ${codexRulesManifest}: the first line is not `"$rulesManifestHeader`""
            Write-AitAction "codex agents" "bad rules manifest header -- run: aitools (every rule inlined)" $rulesRebuildHint
        } elseif ($manifest) {
            foreach ($bad in $manifest.Invalid) {
                $rulesNeedRebuild = $true
                Write-AitWarn "codex agents" "rules manifest line ignored: $bad -- run: aitools"
            }
            foreach ($r in $manifest.Rules) {
                if ($r.Source -ceq "retired") {
                    [void]$retiredSet.Add($r.Name)
                } else {
                    $listedNames.Add($r.Name)
                }
            }
        }
    }
}

$ruleSources = @()
$foundSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$ruleBroken = @()
if ($rulesDirReadable) {
    foreach ($entry in $entries) {
        $kind = Get-RuleNameKind $entry.Name
        if ($kind -eq "backup" -or $kind -eq "hidden") { continue }
        if ($kind -ne "rule") {
            Log "Ignoring non-rule file in harness rules: $($entry.Name) (only *.md is inlined)"
            continue
        }
        if ($retiredSet.Contains($entry.Name)) {
            Log "Not inlined: $($entry.Name) (retired in the rules manifest)"
            continue
        }
        [void]$foundSet.Add($entry.Name)
        if ($entry.LinkType) {
            $linkOk = $false
            try { $linkOk = [bool]$entry.ResolveLinkTarget($true).Exists } catch { LogDetail "codex agents: cannot resolve link $($entry.FullName): $_" }
            if (-not $linkOk) { $ruleBroken += $entry.Name; continue }
        }
        if ($entry.PSIsContainer) { Log "Ignoring non-file in harness rules: $($entry.Name)"; continue }
        $ruleSources += $entry
    }

    foreach ($name in $listedNames) {
        if (-not $foundSet.Contains($name)) {
            $rulesNeedRebuild = $true
            Write-AitWarn "codex agents" "not inlined: $name is in the rules manifest but not in $harnessRulesDir -- run: aitools"
        }
    }
    if ($rulesNeedRebuild) { Write-Summary "ACTION" "" $rulesRebuildHint }
}

$hasUserMd = Test-Path -LiteralPath $userMdSrc -PathType Leaf

if (-not $hasUserMd -and $ruleSources.Count -eq 0 -and $ruleBroken.Count -eq 0) {
    Log "No staged user instructions or harness rules -- skipping AGENTS.md"
    if (-not $manifestFailed -and -not $rulesDirFailed) {
        Write-Summary "OK" "codex agents" "n/a (no staged instructions)"
    }
} else {
    Initialize-DeployTracker
    $aErrsBefore = $script:errors
    $srcErr = $false

    if ($rulesDirFailed) {
        Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName "rules"
        $srcErr = $true
    }
    if ($manifestFailed) {
        Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName ".aitools-rules-manifest"
    }
    foreach ($brokenName in $ruleBroken) {
        Write-AitError "codex agents" "failed: $brokenName" "dangling symlink in $harnessRulesDir"
        Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName $brokenName
        $srcErr = $true
    }

    $seenRuleLc = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $validRules = New-Object System.Collections.Generic.List[object]
    foreach ($src in $ruleSources) {
        if ($seenRuleLc.Contains($src.Name)) {
            Write-AitError "codex agents" "failed: $($src.Name)" "$($src.Name) duplicates another harness rule differing only in case"
            Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName $src.Name
            $srcErr = $true
            continue
        }
        [void]$seenRuleLc.Add($src.Name)
        try {
            $rawRule = [IO.File]::ReadAllText($src.FullName, $utf8NoBom)
            $validRules.Add(@{ Name = $src.Name; Body = (Format-CodexNormalizedMd $rawRule) })
        } catch {
            Write-AitError "codex agents" "failed: $($src.Name)" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName $src.Name
            $srcErr = $true
        }
    }

    $userBody = ""
    if ($hasUserMd) {
        try {
            $rawUser = [IO.File]::ReadAllText($userMdSrc, $utf8NoBom)
            $userBody = Format-CodexNormalizedMd $rawUser
        } catch {
            Write-AitError "codex agents" "cannot read USER.md" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName "AGENTS.md"
            $srcErr = $true
        }
    }

    if (-not $srcErr) {
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append("<!-- aitools-generated: setup-user-codex (managed file -- edit ~/.aitools sources, not this file) -->`n`n")
        $wroteUser = $false
        if ($userBody.Length -gt 0) {
            [void]$sb.Append($userBody)
            [void]$sb.Append("`n")
            $wroteUser = $true
        }
        if ($validRules.Count -gt 0) {
            if ($wroteUser) { [void]$sb.Append("`n---`n`n") }
            [void]$sb.Append("# Shared Harness Rules`n")
            foreach ($r in $validRules) {
                [void]$sb.Append("`n<!-- rule: $($r.Name) -->`n`n")
                if ($r.Body.Length -gt 0) {
                    [void]$sb.Append($r.Body)
                    [void]$sb.Append("`n")
                }
            }
        }
        $assembled = ($sb.ToString() -replace '\n+\z', '') + "`n"
        $preBytes = $utf8NoBom.GetByteCount($assembled)

        if ($preBytes -le 0) {
            Write-AitError "codex agents" "validation failed: AGENTS.md" "assembled AGENTS.md is empty"
            Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName "AGENTS.md"
        } elseif ($preBytes -gt $codexAgentsMaxBytes) {
            Write-AitError "codex agents" "validation failed: AGENTS.md" "AGENTS.md is $preBytes bytes (exceeds Codex project_doc_max_bytes cap of $codexAgentsMaxBytes bytes)"
            Record-DeployOutcome -Outcome "failed" -ToolName "codex agents" -ItemName "AGENTS.md"
        } else {
            $agentsHadExisting = $false
            $agentsOrigBytes = $null
            if (-not $DryRun -and (Test-Path -LiteralPath $agentsDest -PathType Leaf)) {
                $agentsHadExisting = $true
                try { $agentsOrigBytes = [IO.File]::ReadAllBytes($agentsDest) } catch { LogDetail "AGENTS.md rollback capture failed: $_" }
            }

            $aRes = Deploy-ManagedFile -Content $assembled -DestPath $agentsDest -ToolName "codex agents" -ItemName "AGENTS.md" -AdoptPath ""
            if ($aRes -is [array]) { $aRes = $aRes[-1] }
            switch ($aRes) {
                { $_ -in @("created", "updated", "verified", "skipped", "failed") } { }
                "accept & adopt" {
                    Write-AitError "codex agents" "failed: AGENTS.md" "unexpected accept & adopt (no adopt target)"
                    $aRes = "failed"
                }
                default {
                    Write-AitError "codex agents" "unexpected deploy result for AGENTS.md" "$aRes"
                    $aRes = "failed"
                }
            }

            if (-not $DryRun -and $aRes -in @("created", "updated", "verified")) {
                $postBytes = -1
                try {
                    $postBytes = ([IO.File]::ReadAllBytes($agentsDest)).Length
                } catch {
                    LogDetail "AGENTS.md post-write size check failed: $_"
                }
                if ($postBytes -le 0 -or $postBytes -gt $codexPostWriteMaxBytes) {
                    Write-AitError "codex agents" "validation failed: AGENTS.md" "written AGENTS.md is $postBytes bytes (must be 1..$codexPostWriteMaxBytes bytes)"
                    if ($aRes -ceq "updated" -and $agentsHadExisting -and $null -ne $agentsOrigBytes) {
                        try { [IO.File]::WriteAllBytes($agentsDest, $agentsOrigBytes) } catch { LogWarn "Rollback of $agentsDest failed: $_" }
                    } elseif ($aRes -ceq "created") {
                        try { Remove-Item -LiteralPath $agentsDest -Force -ErrorAction Stop } catch { LogWarn "Cleanup of invalid $agentsDest failed: $_" }
                    }
                    $aRes = "failed"
                }
            }
            Record-DeployOutcome -Outcome $aRes -ToolName "codex agents" -ItemName "AGENTS.md"
        }
    }

    if ($DryRun) {
        Write-Summary "OK" "codex agents" "dry run (no files written)"
    } else {
        Write-DeployTrackerSummary "codex agents"
        if ($script:dtFailed -eq 0 -and $script:errors -eq $aErrsBefore) {
            LogOk "Codex agents: $($script:deployTrackerText) ($agentsDest)"
        } else {
            Log "Codex agents: $($script:deployTrackerText) ($agentsDest)"
        }
    }
}

# =========================================================================
# Step 2: Merge managed keys into .codex\config.toml (via Invoke-TomlConfigMerge)
# =========================================================================
$codexConfigTarget = Join-Path $codexDir "config.toml"
$codexDefaultsJson = '{"project_doc_max_bytes":65536,"features":{"multi_agent":true}}'
Log "Step 2: Codex config.toml ($codexConfigTarget)"

$urpRc = Resolve-UserRepoPath
$codexProfile = ""
if ($urpRc -eq 0) {
    $codexProfile = Join-Path $script:AitLibUserRepoPath "profile.json"
} elseif ($urpRc -eq 1) {
    Log "No dotprofile -- applying managed Codex defaults to $codexConfigTarget"
} else {
    Log "Dotprofile unresolved (resolver error above) -- $codexConfigTarget not merged"
}

if ($urpRc -eq 0 -or $urpRc -eq 1) {
    $merge = Invoke-TomlConfigMerge -ProfilePath $codexProfile -TargetPath $codexConfigTarget -DryRun:([bool]$DryRun) -ProfileKey "codex.config" -DefaultsJson $codexDefaultsJson -LogLabel "codex config"
    $cxStatus = [string]$merge.Status
    $cxApplied = ($cxStatus -ceq "created" -or $cxStatus -ceq "updated")
    foreach ($cxLine in @($merge.Lines)) {
        if (-not $cxLine) { continue }
        if ($cxLine.StartsWith("WARN: ", [StringComparison]::Ordinal)) {
            Write-AitWarn "codex config" $cxLine.Substring(6)
        } elseif ($cxApplied -and $cxLine.StartsWith("CHANGED: ", [StringComparison]::Ordinal)) {
            Write-Summary "DETAIL" "codex config" $cxLine.Substring(9)
        } elseif ($cxApplied -and $cxLine.StartsWith("ADDED: ", [StringComparison]::Ordinal)) {
            Write-Summary "DETAIL" "codex config" $cxLine.Substring(7)
        }
    }
    if ($cxStatus -ceq "created") {
        if ($DryRun) {
            Log "[DRY RUN] Would create $codexConfigTarget"
            Write-Summary "OK" "codex config" "dry-run: would create"
        } else {
            LogOk "Created: $codexConfigTarget"
            Write-Summary "OK" "codex config" "created"
        }
    } elseif ($cxStatus -ceq "updated") {
        if ($DryRun) {
            Log "[DRY RUN] Would update $codexConfigTarget"
            Write-Summary "OK" "codex config" "dry-run: would update"
        } else {
            LogOk "Updated: $codexConfigTarget"
            Write-Summary "OK" "codex config" "updated"
        }
    } elseif ($cxStatus -ceq "unchanged") {
        LogOk "Already up to date: $codexConfigTarget"
        Write-Summary "OK" "codex config" "verified"
    } elseif ($cxStatus -ceq "n/a") {
        Log "No codex.config keys to merge: $codexConfigTarget unchanged"
        Write-Summary "OK" "codex config" "n/a (no codex.config)"
    } elseif ($cxStatus.StartsWith("error-", [StringComparison]::Ordinal)) {
        $cxReason = [string]$merge.Reason
        if ([string]::IsNullOrEmpty($cxReason)) { $cxReason = "unknown error" }
        Write-AitError "codex config" "config.toml not merged" $cxReason
    } else {
        $shown = $cxStatus
        if ([string]::IsNullOrEmpty($shown)) { $shown = "nothing" }
        Write-AitError "codex config" "config.toml not merged" "unexpected status: $shown"
    }
}
# --- END codex body (extracted by build-deploy) ---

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
