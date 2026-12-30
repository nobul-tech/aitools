# setup-user-antigravity.ps1 -- Deploy native Antigravity AGENTS.md, always_on rules,
# and anchored skills.json collision guard (Windows; Option AGY-Direct)
# Safe to re-run -- checks each file and skips what is already up to date.
# Platform: Windows. On macOS/Linux, use setup-user-antigravity.sh.
# Tool registry metadata: managed via the /tool-registry skill.
# Windows Antigravity config path (%USERPROFILE%\.gemini\config) is # UNVERIFIED pending Windows 11 trial.
#
# Does five things (only when %USERPROFILE%\.gemini\config exists -- never creates it):
#   1. Cleans up legacy .gemini\config\plugins\aitools\ when identifiable as the
#      retiring aitools plugin (plugin.json name=aitools or rules\aitools-bootstrap.md),
#      backing it up OUTSIDE plugins\ to .aitools\backups\antigravity-plugin-aitools.bak.<UTC>\
#      (verified copy) before removal; unrecognized directories are kept with WARN + ACTION.
#   2. Deploys .gemini\config\AGENTS.md from .aitools\instructions\USER.md
#      (RFI e7bd-15: no standalone IDE duplicate, no YAML frontmatter, < 24,000 B).
#   3. Fans out .aitools\rules\*.md -> .gemini\config\rules\*.md via
#      ConvertTo-AntigravityRule (trigger: always_on, no adopt-back, < 24,000 B/file),
#      retires manifest-retired fan-out rules with verified backups OUTSIDE rules\
#      (.aitools\backups\antigravity-rules\<name>.bak.<UTC>), preserves unmanaged user rules,
#      and runs aggregate budget check (AGENTS.md + deployed rules <= 60,000 B advisory).
#   4. Logs an informational notice if enabled chrome-devtools-plugin is behind
#      scripts\vendored-skills.json (read-only).
#   5. Reconciles .gemini\config\skills.json "exclude" with anchored
#      "/.agents/skills/<skill-name>" entries for skills owned by enabled non-aitools
#      plugins (3-state read-only config.json.plugins guard; omits "entries" per
#      RFI e7bd-15; preserves user keys & custom excludes).
#
# Managed:
#   %USERPROFILE%\.gemini\config\AGENTS.md (from .aitools\instructions\USER.md)
#   %USERPROFILE%\.gemini\config\rules\*.md (converted from .aitools\rules\*.md with trigger: always_on)
#   %USERPROFILE%\.gemini\config\skills.json managed fields: managed "/.agents/skills/<name>" items in exclude
# Preserved / untouched:
#   %USERPROFILE%\.gemini\config\config.json (read-only inspection only; NEVER modified)
#   %USERPROFILE%\.gemini\config\mcp_config.json (owned by setup-user-mcp.ps1)
#   %USERPROFILE%\.gemini\config\hooks.json (owned by setup-user-hooks.ps1)
#   %USERPROFILE%\.gemini\config\skills.json: user-authored exclude items, entries, inherits, and all other keys
#   All unmanaged user rules under %USERPROFILE%\.gemini\config\rules\ and all other plugins.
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
$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Copy-AgyTree([string]$Src, [string]$Dest) {
    $s = [IO.Path]::GetFullPath($Src).TrimEnd([IO.Path]::DirectorySeparatorChar)
    [void][IO.Directory]::CreateDirectory($Dest)
    foreach ($dir in [IO.Directory]::GetDirectories($s, "*", [IO.SearchOption]::AllDirectories)) {
        [void][IO.Directory]::CreateDirectory((Join-Path $Dest $dir.Substring($s.Length + 1)))
    }
    foreach ($file in [IO.Directory]::GetFiles($s, "*", [IO.SearchOption]::AllDirectories)) {
        [IO.File]::Copy($file, (Join-Path $Dest $file.Substring($s.Length + 1)), $false)
    }
}

function Get-AgyTreeDiff([string]$A, [string]$B) {
    $list = {
        param($root)
        $full = [IO.Path]::GetFullPath($root).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        $rels = @([IO.Directory]::GetFiles($full, "*", [IO.SearchOption]::AllDirectories) | ForEach-Object { $_.Substring($full.Length) })
        $arr = [string[]]$rels
        [Array]::Sort($arr, [StringComparer]::Ordinal)
        return ,$arr
    }
    $ra = & $list $A
    $rb = & $list $B
    $sb = [System.Collections.Generic.HashSet[string]]::new([string[]]$rb, [StringComparer]::Ordinal)
    foreach ($r in $ra) { if (-not $sb.Contains($r)) { return "Only in ${A}: $r" } }
    $sa = [System.Collections.Generic.HashSet[string]]::new([string[]]$ra, [StringComparer]::Ordinal)
    foreach ($r in $rb) { if (-not $sa.Contains($r)) { return "Only in ${B}: $r" } }
    foreach ($r in $ra) {
        $ha = (Get-FileHash -LiteralPath (Join-Path $A $r) -Algorithm SHA256 -ErrorAction Stop).Hash
        $hb = (Get-FileHash -LiteralPath (Join-Path $B $r) -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($ha -ne $hb) { return "Files $(Join-Path $A $r) and $(Join-Path $B $r) differ" }
    }
    return ""
}

function Test-RetiringAgyPluginJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $raw = ([IO.File]::ReadAllText($Path, $utf8NoBom)) -replace '^\uFEFF', ''
        $obj = $raw | ConvertFrom-Json -NoEnumerate
        return ((Test-AitLibJsonObject $obj) -and ($obj.PSObject.Properties.Name -contains "name") -and ($obj.name -ceq "aitools"))
    } catch {
        LogDetail "legacy plugin.json parse failed ($Path): $($_.Exception.Message)"
        return $false
    }
}

function Test-AgyHasYamlFrontmatter([string]$Text) {
    return [regex]::IsMatch($Text, '\A(?:\uFEFF)?---[ \t]*(?:\r?\n|\z)')
}

function Test-AgyRuleHasAlwaysOn([string]$Text) {
    return [regex]::IsMatch($Text, '\A(?:\uFEFF)?---[ \t]*\r?\ntrigger:[ \t]*always_on[ \t]*\r?\n---[ \t]*(?:\r?\n|\z)')
}

# =========================================================================
# Step 1: Clean legacy .gemini\config\plugins\aitools\ (backup OUTSIDE plugins\)
# =========================================================================
$legacyPluginDir = Join-Path (Join-Path $geminiConfigDir "plugins") "aitools"
$agyBackupsRoot = Join-Path (Join-Path $homeDir ".aitools") "backups"
$legacyItem = $null
try {
    $legacyItem = Get-Item -LiteralPath $legacyPluginDir -Force -ErrorAction Stop
} catch [System.Management.Automation.ItemNotFoundException] {
    $legacyItem = $null
} catch {
    Write-AitWarn "antigravity" "legacy ${legacyPluginDir}: cannot inspect ($_) -- left alone"
}

if ($null -ne $legacyItem) {
    if ($legacyItem.LinkType) {
        Write-AitAction "antigravity" "kept symlink $legacyPluginDir (not the retiring aitools plugin)" "Inspect $legacyPluginDir -- remove manually if obsolete"
    } elseif ($legacyItem.PSIsContainer) {
        Log "Step 1: Legacy Antigravity plugin cleanup ($legacyPluginDir)"
        $isLegacy = (Test-Path -LiteralPath (Join-Path (Join-Path $legacyPluginDir "rules") "aitools-bootstrap.md") -PathType Leaf) -or
            (Test-RetiringAgyPluginJson (Join-Path $legacyPluginDir "plugin.json"))
        if (-not $isLegacy) {
            Write-AitAction "antigravity" "kept unrecognized directory $legacyPluginDir (not the retiring aitools plugin)" "Inspect $legacyPluginDir -- left intact because it is not the retiring aitools plugin"
        } elseif ($DryRun) {
            Log "[DRY RUN] Would back up $legacyPluginDir to $agyBackupsRoot and remove it"
        } else {
            $bakDirOk = $true
            try {
                [void][IO.Directory]::CreateDirectory($agyBackupsRoot)
            } catch {
                Write-AitError "antigravity" "legacy plugin cleanup failed" "cannot create ${agyBackupsRoot}: $(Get-AitErrorReason -ErrorRecord $_)"
                $bakDirOk = $false
            }
            if ($bakDirOk) {
                $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHHmmssZ")
                $bakPath = Join-Path $agyBackupsRoot "antigravity-plugin-aitools.bak.$ts"
                $bn = 1
                while (Test-Path -LiteralPath $bakPath) {
                    $bn++
                    $bakPath = Join-Path $agyBackupsRoot "antigravity-plugin-aitools.bak.${ts}-${bn}"
                }
                $copyOk = $true
                try {
                    Copy-AgyTree $legacyPluginDir $bakPath
                } catch {
                    Write-AitError "antigravity" "legacy plugin cleanup failed" "backup failed: $(Get-AitErrorReason -ErrorRecord $_) -- $legacyPluginDir not removed"
                    $copyOk = $false
                    if (Test-Path -LiteralPath $bakPath) {
                        try { [IO.Directory]::Delete([IO.Path]::GetFullPath($bakPath), $true) } catch { LogDetail "legacy plugin partial backup cleanup failed: $_" }
                    }
                }
                if ($copyOk) {
                    try {
                        $diff = Get-AgyTreeDiff $legacyPluginDir $bakPath
                    } catch {
                        $diff = "comparison failed: $_"
                    }
                    if ($diff) {
                        Write-AitError "antigravity" "legacy plugin cleanup failed" "backup $bakPath differs from ${legacyPluginDir}: $diff -- not removed"
                        try { [IO.Directory]::Delete([IO.Path]::GetFullPath($bakPath), $true) } catch { LogDetail "legacy plugin unverified backup cleanup failed: $_" }
                    } else {
                        $rmErr = $null
                        try {
                            [IO.Directory]::Delete([IO.Path]::GetFullPath($legacyPluginDir), $true)
                        } catch {
                            $rmErr = $_
                        }
                        if (Test-Path -LiteralPath $legacyPluginDir) {
                            $why = if ($rmErr) { Get-AitErrorReason -ErrorRecord $rmErr } else { "$legacyPluginDir still exists after removal" }
                            Write-AitError "antigravity" "legacy plugin cleanup failed" $why
                        } else {
                            LogOk "Removed legacy $legacyPluginDir (backup: $bakPath)"
                            Write-Summary "DETAIL" "antigravity" "removed legacy plugins/aitools"
                            # Prune old backups keeping newest 5
                            try {
                                $allBaks = @(Get-ChildItem -LiteralPath $agyBackupsRoot -Directory -Force -ErrorAction Stop |
                                    Where-Object { -not $_.LinkType -and $_.Name -cmatch '\Aantigravity-plugin-aitools\.bak\.\d{4}-\d\d-\d\dT\d{6}Z(?:-\d+)?\z' } |
                                    ForEach-Object { $_.Name })
                                $bakNames = [string[]]$allBaks
                                [Array]::Sort($bakNames, [StringComparer]::Ordinal)
                                for ($i = 0; $i -lt $bakNames.Count - 5; $i++) {
                                    $oldBak = Join-Path $agyBackupsRoot $bakNames[$i]
                                    try { [IO.Directory]::Delete([IO.Path]::GetFullPath($oldBak), $true) } catch { Write-AitWarn "antigravity" "cannot prune old backup $oldBak" }
                                }
                            } catch {
                                LogDetail "legacy plugin backup prune skipped: $_"
                            }
                        }
                    }
                }
            }
        }
    } else {
        Write-AitAction "antigravity" "kept non-directory $legacyPluginDir" "Inspect $legacyPluginDir -- remove manually if obsolete"
    }
}

# =========================================================================
# Step 2: Deploy .gemini\config\AGENTS.md (from .aitools\instructions\USER.md)
# =========================================================================
$userMdSrc = Join-Path (Join-Path (Join-Path $homeDir ".aitools") "instructions") "USER.md"
$agentsDest = Join-Path $geminiConfigDir "AGENTS.md"
$agyAgentsBytes = 0
Log "Step 2: Antigravity user instructions ($agentsDest)"

if (-not (Test-Path -LiteralPath $userMdSrc -PathType Leaf)) {
    Log "No staged user instructions at $userMdSrc -- skipping AGENTS.md"
    Write-Summary "OK" "antigravity agents" "n/a (no staged instructions)"
} else {
    Initialize-DeployTracker
    $aErrsBefore = $script:errors
    $preChk = $null
    try {
        $preChk = Test-AntigravityRuleBytes -Path $userMdSrc
    } catch {
        Write-AitError "antigravity agents" "validation failed: AGENTS.md" (Get-AitErrorReason -ErrorRecord $_)
        Record-DeployOutcome -Outcome "failed" -ToolName "antigravity agents" -ItemName "AGENTS.md"
    }
    if ($null -ne $preChk -and -not $preChk.Ok) {
        Write-AitError "antigravity agents" "validation failed: AGENTS.md" $preChk.Reason
        Record-DeployOutcome -Outcome "failed" -ToolName "antigravity agents" -ItemName "AGENTS.md"
    } elseif ($null -ne $preChk) {
        $userContent = ""
        $readOk = $true
        try {
            $userContent = [IO.File]::ReadAllText($userMdSrc, $utf8NoBom)
        } catch {
            Write-AitError "antigravity agents" "cannot read USER.md" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity agents" -ItemName "AGENTS.md"
            $readOk = $false
        }
        if ($readOk) {
            if (Test-AgyHasYamlFrontmatter $userContent) {
                Write-AitError "antigravity agents" "validation failed: AGENTS.md" "YAML frontmatter is not allowed in AGENTS.md"
                Record-DeployOutcome -Outcome "failed" -ToolName "antigravity agents" -ItemName "AGENTS.md"
            } else {
                $agentsHadExisting = $false
                $agentsOrigBytes = $null
                if (-not $DryRun -and (Test-Path -LiteralPath $agentsDest -PathType Leaf)) {
                    $agentsHadExisting = $true
                    try { $agentsOrigBytes = [IO.File]::ReadAllBytes($agentsDest) } catch { LogDetail "AGENTS.md rollback capture failed: $_" }
                }
                $aRes = Deploy-ManagedFile -Content $userContent -DestPath $agentsDest -ToolName "antigravity agents" -ItemName "AGENTS.md" -AdoptPath ""
                if ($aRes -is [array]) { $aRes = $aRes[-1] }
                switch ($aRes) {
                    { $_ -in @("created", "updated", "verified", "skipped", "failed") } { }
                    "accept & adopt" {
                        Write-AitError "antigravity agents" "failed: AGENTS.md" "unexpected accept & adopt (no adopt target)"
                        $aRes = "failed"
                    }
                    default {
                        Write-AitError "antigravity agents" "unexpected deploy result for AGENTS.md" "$aRes"
                        $aRes = "failed"
                    }
                }
                if ($DryRun) {
                    $agyAgentsBytes = $preChk.Bytes
                } elseif ($aRes -in @("created", "updated", "verified")) {
                    try {
                        $postChk = Test-AntigravityRuleBytes -Path $agentsDest
                        if (-not $postChk.Ok) {
                            Write-AitError "antigravity agents" "validation failed: AGENTS.md" $postChk.Reason
                            $aRes = "failed"
                        } else {
                            $postAgentsText = [IO.File]::ReadAllText($agentsDest, $utf8NoBom)
                            if (Test-AgyHasYamlFrontmatter $postAgentsText) {
                                Write-AitError "antigravity agents" "validation failed: AGENTS.md" "YAML frontmatter is not allowed in AGENTS.md"
                                if ($aRes -ceq "updated" -and $agentsHadExisting -and $null -ne $agentsOrigBytes) {
                                    try { [IO.File]::WriteAllBytes($agentsDest, $agentsOrigBytes) } catch { LogDetail "AGENTS.md rollback restore failed: $_" }
                                } elseif ($aRes -ceq "created") {
                                    try { Remove-Item -LiteralPath $agentsDest -Force -ErrorAction Stop } catch { LogDetail "invalid AGENTS.md cleanup failed: $_" }
                                }
                                $aRes = "failed"
                            } else {
                                $agyAgentsBytes = $postChk.Bytes
                            }
                        }
                    } catch {
                        Write-AitError "antigravity agents" "validation failed: AGENTS.md" (Get-AitErrorReason -ErrorRecord $_)
                        $aRes = "failed"
                    }
                } elseif ($aRes -ceq "skipped" -and (Test-Path -LiteralPath $agentsDest -PathType Leaf)) {
                    try { $agyAgentsBytes = (Test-AntigravityRuleBytes -Path $agentsDest).Bytes } catch { LogDetail "skipped AGENTS.md byte count unavailable: $_" }
                }
                Record-DeployOutcome -Outcome $aRes -ToolName "antigravity agents" -ItemName "AGENTS.md"
            }
        }
    }

    if ($DryRun) {
        Write-Summary "OK" "antigravity agents" "dry run (no files written)"
    } else {
        Write-DeployTrackerSummary "antigravity agents"
        if ($script:dtFailed -eq 0 -and $script:errors -eq $aErrsBefore) {
            LogOk "Antigravity agents: $($script:deployTrackerText) ($agentsDest)"
        } else {
            Log "Antigravity agents: $($script:deployTrackerText) ($agentsDest)"
        }
    }
}

# =========================================================================
# Step 3: Fan out .aitools\rules\*.md -> .gemini\config\rules\*.md
# =========================================================================
$harnessRulesDir = Join-Path (Join-Path $homeDir ".aitools") "rules"
$agyRulesDir = Join-Path $geminiConfigDir "rules"
$agyRulesManifest = Join-Path $harnessRulesDir ".aitools-rules-manifest"
$agyRulesBakDir = Join-Path $agyBackupsRoot "antigravity-rules"
$agyTotalBytes = $agyAgentsBytes
Log "Step 3: Antigravity user rules ($agyRulesDir)"

$rulesGo = $true
$manifestFailed = $false
$rulesNeedRebuild = $false
$listedNames = New-Object System.Collections.Generic.List[string]
$retiredNames = New-Object System.Collections.Generic.List[string]
$retiredSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$rulesRebuildHint = "Run aitools to rebuild ~/.aitools/rules and its manifest"

if (-not (Test-Path -LiteralPath $harnessRulesDir -PathType Container)) {
    Log "No harness rules at $harnessRulesDir -- skipping"
    Write-Summary "OK" "antigravity rules" "n/a (no harness rules)"
    $rulesGo = $false
}

$entries = @()
if ($rulesGo) {
    try {
        $entries = @(Get-ChildItem -LiteralPath $harnessRulesDir -Force -ErrorAction Stop)
        [Array]::Sort($entries, [Comparison[object]]{ param($x, $y) [string]::CompareOrdinal($x.Name, $y.Name) })
    } catch {
        Write-AitError "antigravity rules" "cannot read harness rules" (Get-AitErrorReason -ErrorRecord $_)
        $rulesGo = $false
    }
}

if ($rulesGo) {
    if (-not (Test-Path -LiteralPath $agyRulesManifest)) {
        Log "No rules manifest at $agyRulesManifest -- every rule fanned out, none removed"
    } else {
        $manifest = $null
        try {
            $manifest = Read-RulesManifest $agyRulesManifest
        } catch {
            Write-AitError "antigravity rules" "cannot read rules manifest" (Get-AitErrorReason -ErrorRecord $_)
            Log "every rule fanned out, none removed"
            $manifestFailed = $true
        }
        if ($manifest -and $manifest.Status -eq "header-bad") {
            LogDetail "rules manifest ${agyRulesManifest}: the first line is not `"$rulesManifestHeader`""
            Write-AitAction "antigravity rules" "bad rules manifest header -- run: aitools (every rule fanned out, none removed)" $rulesRebuildHint
        } elseif ($manifest) {
            foreach ($bad in $manifest.Invalid) {
                $rulesNeedRebuild = $true
                Write-AitWarn "antigravity rules" "rules manifest line ignored: $bad -- run: aitools"
            }
            foreach ($r in $manifest.Rules) {
                if ($r.Source -ceq "retired") {
                    $retiredNames.Add($r.Name); [void]$retiredSet.Add($r.Name)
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
if ($rulesGo) {
    foreach ($entry in $entries) {
        $kind = Get-RuleNameKind $entry.Name
        if ($kind -eq "backup" -or $kind -eq "hidden") { continue }
        if ($kind -ne "rule") {
            Log "Ignoring non-rule file in harness rules: $($entry.Name) (only *.md is fanned out)"
            continue
        }
        if ($retiredSet.Contains($entry.Name)) {
            Log "Not fanned out: $($entry.Name) (retired in the rules manifest)"
            continue
        }
        [void]$foundSet.Add($entry.Name)
        if ($entry.LinkType) {
            $linkOk = $false
            try { $linkOk = [bool]$entry.ResolveLinkTarget($true).Exists } catch { LogDetail "antigravity rules: cannot resolve link $($entry.FullName): $_" }
            if (-not $linkOk) { $ruleBroken += $entry.Name; continue }
        }
        if ($entry.PSIsContainer) { Log "Ignoring non-file in harness rules: $($entry.Name)"; continue }
        $ruleSources += $entry
    }

    foreach ($name in $listedNames) {
        if (-not $foundSet.Contains($name)) {
            $rulesNeedRebuild = $true
            Write-AitWarn "antigravity rules" "not fanned out: $name is in the rules manifest but not in $harnessRulesDir -- run: aitools"
        }
    }
    if ($rulesNeedRebuild) { Write-Summary "ACTION" "" $rulesRebuildHint }

    if ($ruleSources.Count -eq 0 -and $ruleBroken.Count -eq 0 -and $retiredNames.Count -eq 0) {
        Log "No rules in $harnessRulesDir -- skipping"
        if (-not $manifestFailed) { Write-Summary "OK" "antigravity rules" "n/a (no harness rules)" }
        $rulesGo = $false
    } elseif ($DryRun) {
        if ((Test-Path -LiteralPath $agyRulesDir) -and -not (Test-Path -LiteralPath $agyRulesDir -PathType Container)) {
            Write-AitError "antigravity rules" "cannot create rules dir" "$agyRulesDir is not a directory (dry run)"
            $rulesGo = $false
        }
    } else {
        if (-not (Test-Path -LiteralPath $agyRulesDir -PathType Container)) {
            $mkdirErr = ""
            try { New-Item -ItemType Directory -Path $agyRulesDir -Force -ErrorAction Stop | Out-Null } catch { $mkdirErr = "$_" }
            if (-not (Test-Path -LiteralPath $agyRulesDir -PathType Container)) {
                if (-not $mkdirErr) { $mkdirErr = "$agyRulesDir is not a directory" }
                Write-AitError "antigravity rules" "cannot create rules dir" $mkdirErr
                $rulesGo = $false
            }
        }
    }
}

if ($rulesGo) {
    Initialize-DeployTracker
    $rErrsBefore = $script:errors
    if ($manifestFailed) {
        Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName ".aitools-rules-manifest"
    }
    foreach ($brokenName in $ruleBroken) {
        Write-AitError "antigravity rules" "failed: $brokenName" "dangling symlink in $harnessRulesDir"
        Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $brokenName
    }

    $ruleDests = New-Object System.Collections.Generic.List[string]
    $ruleDestsLc = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($src in $ruleSources) {
        $ruleBase = $src.Name
        $destName = $ruleBase
        if ($ruleDestsLc.Contains($destName)) {
            Write-AitError "antigravity rules" "failed: $ruleBase" "$destName was already deployed from a harness rule whose name differs only in case"
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $ruleBase
            continue
        }
        $ruleDests.Add($destName)
        [void]$ruleDestsLc.Add($destName)

        try {
            $raw = [IO.File]::ReadAllText($src.FullName, $utf8NoBom)
        } catch {
            Write-AitError "antigravity rules" "failed: $ruleBase" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $destName
            continue
        }
        $ruleContent = ConvertTo-AntigravityRule -Text $raw -Name $ruleBase
        $preSz = Test-AntigravityRuleBytes -Text $ruleContent
        if (-not $preSz.Ok) {
            Write-AitError "antigravity rules" "failed: $destName" $preSz.Reason
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $destName
            continue
        }

        $destPath = Join-Path $agyRulesDir $destName
        $rRes = Deploy-ManagedFile -Content $ruleContent -DestPath $destPath -ToolName "antigravity rules" -ItemName $destName -AdoptPath ""
        if ($rRes -is [array]) { $rRes = $rRes[-1] }
        switch ($rRes) {
            { $_ -in @("created", "updated", "verified", "skipped", "failed") } { }
            "accept & adopt" {
                Write-AitError "antigravity rules" "failed: $destName" "unexpected accept & adopt (no adopt target)"
                $rRes = "failed"
            }
            default {
                Write-AitError "antigravity rules" "failed: $destName" "unexpected deploy result: $rRes"
                $rRes = "failed"
            }
        }

        if ($DryRun) {
            $agyTotalBytes += $preSz.Bytes
        } elseif ($rRes -in @("created", "updated", "verified")) {
            try {
                $postSz = Test-AntigravityRuleBytes -Path $destPath
                if (-not $postSz.Ok) {
                    Write-AitError "antigravity rules" "validation failed: $destName" $postSz.Reason
                    $rRes = "failed"
                } else {
                    $postRuleText = [IO.File]::ReadAllText($destPath, $utf8NoBom)
                    if (-not (Test-AgyRuleHasAlwaysOn $postRuleText)) {
                        Write-AitError "antigravity rules" "validation failed: $destName" "missing leading YAML frontmatter trigger: always_on"
                        $rRes = "failed"
                    } else {
                        $agyTotalBytes += $postSz.Bytes
                    }
                }
            } catch {
                Write-AitError "antigravity rules" "validation failed: $destName" (Get-AitErrorReason -ErrorRecord $_)
                $rRes = "failed"
            }
        } elseif ($rRes -ceq "skipped" -and (Test-Path -LiteralPath $destPath -PathType Leaf)) {
            try { $agyTotalBytes += (Test-AntigravityRuleBytes -Path $destPath).Bytes } catch { LogDetail "skipped rule byte count unavailable ($destName): $_" }
        }

        Record-DeployOutcome -Outcome $rRes -ToolName "antigravity rules" -ItemName $destName
    }

    # Prune retired rules (backups go OUTSIDE rules\ into .aitools\backups\antigravity-rules\)
    $rmKept = New-Object System.Collections.Generic.List[string]
    foreach ($rmName in $retiredNames) {
        if ($ruleDestsLc.Contains($rmName)) { continue }
        if (-not (Test-Path -LiteralPath $agyRulesDir -PathType Container)) { continue }
        $rmPath = ""
        try {
            foreach ($f in @([IO.Directory]::GetFiles($agyRulesDir) | Sort-Object -CaseSensitive)) {
                if (-not [string]::Equals([IO.Path]::GetFileName($f), $rmName, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if ((Get-FanoutEntryType -Path $f -Follow) -eq "file") { $rmPath = $f; break }
            }
        } catch {
            LogDetail "antigravity rules: cannot list $agyRulesDir for retired rule ${rmName}: $_"
        }
        if (-not $rmPath) { continue }
        $rmDest = [IO.Path]::GetFileName($rmPath)
        $isFanout = $false
        try {
            $isFanout = Test-AntigravityFanoutRule -Path $rmPath
        } catch {
            Write-AitError "antigravity rules" "retired rule $rmDest not removed" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $rmDest
            continue
        }
        if (-not $isFanout) {
            Write-AitWarn "antigravity rules" "kept ${rmDest}: the rules manifest retires $rmName, but the fan-out did not create it -- delete it if it is an old fan-out copy"
            $rmKept.Add($rmDest)
            continue
        }
        if ($DryRun) {
            Log "[DRY RUN] Would back up and remove $rmDest (retired rule; aitools-fanout marker)"
            continue
        }
        try {
            [void][IO.Directory]::CreateDirectory($agyRulesBakDir)
        } catch {
            Write-AitError "antigravity rules" "retired rule $rmDest not removed" "backup dir failed: $(Get-AitErrorReason -ErrorRecord $_)"
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $rmDest
            continue
        }
        $rmTs = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHHmmssZ")
        $rmBak = Join-Path $agyRulesBakDir "$rmDest.bak.$rmTs"
        $rmBn = 1
        while (Test-Path -LiteralPath $rmBak) {
            $rmBn++
            $rmBak = Join-Path $agyRulesBakDir "$rmDest.bak.${rmTs}-${rmBn}"
        }
        try {
            Copy-Item -LiteralPath $rmPath -Destination $rmBak -Force -ErrorAction Stop
        } catch {
            Write-AitError "antigravity rules" "retired rule $rmDest not removed" "backup failed: $(Get-AitErrorReason -ErrorRecord $_)"
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $rmDest
            continue
        }
        if (-not (Test-Path -LiteralPath $rmBak -PathType Leaf) -or (Test-FanoutTextEqual $rmPath $rmBak) -ne 0) {
            Write-AitError "antigravity rules" "retired rule $rmDest not removed" "backup failed: $rmBak missing or different after copy"
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $rmDest
            continue
        }
        Log "Backed up $rmPath to $rmBak"
        try {
            Remove-Item -LiteralPath $rmPath -Force -ErrorAction Stop
        } catch {
            Write-AitError "antigravity rules" "cannot remove retired rule $rmDest" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $rmDest
            continue
        }
        if (Test-Path -LiteralPath $rmPath) {
            Write-AitError "antigravity rules" "cannot remove retired rule $rmDest" "still present after Remove-Item"
            Record-DeployOutcome -Outcome "failed" -ToolName "antigravity rules" -ItemName $rmDest
            continue
        }
        Log "Removed $rmDest (retired rule; aitools-fanout marker; backup kept outside rules\)"
        Record-DeployOutcome -Outcome "removed" -ToolName "antigravity rules" -ItemName $rmDest
    }
    if ($rmKept.Count -gt 0) {
        Write-Summary "ACTION" "" "Antigravity still loads retired rules in ~/.gemini/config/rules: $($rmKept -join ', ') -- delete them unless you wrote them"
    }

    if ($DryRun) {
        Write-Summary "OK" "antigravity rules" "dry run (no files written)"
    } else {
        $destEntries = @()
        try {
            $destEntries = @(Get-ChildItem -LiteralPath $agyRulesDir -File -ErrorAction Stop)
            [Array]::Sort($destEntries, [Comparison[object]]{ param($x, $y) [string]::CompareOrdinal($x.Name, $y.Name) })
        } catch {
            LogDetail "antigravity rules: cannot list $agyRulesDir for preserved report: $_"
        }
        foreach ($existing in $destEntries) {
            if ($existing.Name -like "*.bak.*") { continue }
            if (-not $ruleDestsLc.Contains($existing.Name)) {
                Log "Preserved unmanaged rule: $($existing.Name)"
                Record-DeployOutcome -Outcome "preserved" -ToolName "antigravity rules" -ItemName $existing.Name
            }
        }

        Write-DeployTrackerSummary "antigravity rules"
        if ($script:dtFailed -eq 0 -and $script:errors -eq $rErrsBefore) {
            LogOk "Antigravity rules: $($script:deployTrackerText) in $agyRulesDir"
        } else {
            Log "Antigravity rules: $($script:deployTrackerText) in $agyRulesDir"
        }
    }
}

# Aggregate budget check across AGENTS.md + all deployed rules\*.md
$budgetRes = Test-AntigravityRulesBudget -TotalBytes $agyTotalBytes
if ($budgetRes.Exceeded) {
    Write-AitWarn "antigravity rules" $budgetRes.Message
}

# =========================================================================
# Step 4: Informational check for lagging enabled chrome-devtools-plugin
# =========================================================================
$vendoredManifest = Join-Path $scriptDir "vendored-skills.json"
if (Test-Path -LiteralPath $vendoredManifest -PathType Leaf) {
    Test-AntigravityPluginVersionLag -GeminiConfigDir $geminiConfigDir -VendoredManifest $vendoredManifest
}

# =========================================================================
# Step 5: Reconcile .gemini\config\skills.json "exclude" collision guard
# =========================================================================
$skillsJson = Join-Path $geminiConfigDir "skills.json"
Log "Step 5: Antigravity skills.json exclude guard ($skillsJson)"

# Compute non-retired harnessSkills (case-insensitive -> actual name) and
# managedPool (case-insensitive): non-retired skills in .aitools\skills +
# all installed (enabled + disabled) non-aitools plugin skills under .gemini\config\plugins
$harnessSkills = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
$managedPool = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$harnessSkillsDir = Join-Path (Join-Path $homeDir ".aitools") "skills"
$retiredSkills = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$skillsManifest = Join-Path $harnessSkillsDir ".aitools-skills-manifest"
if (Test-Path -LiteralPath $skillsManifest -PathType Leaf) {
    try {
        $smLines = [IO.File]::ReadAllLines($skillsManifest, $utf8NoBom)
        for ($i = 1; $i -lt $smLines.Count; $i++) {
            $parts = $smLines[$i] -split "`t", 2
            if ($parts.Count -ge 2 -and $parts[1].Trim() -ceq "retired") {
                [void]$retiredSkills.Add($parts[0].Trim())
            }
        }
    } catch {
        LogWarn "could not read skills manifest ${skillsManifest}: $($_.Exception.Message)"
    }
}
if (Test-Path -LiteralPath $harnessSkillsDir -PathType Container) {
    try {
        $hsDirs = [string[]]@([IO.Directory]::GetDirectories($harnessSkillsDir))
        [Array]::Sort($hsDirs, [StringComparer]::Ordinal)
        foreach ($d in $hsDirs) {
            $dn = [IO.Path]::GetFileName($d)
            if (-not $dn -or $dn.StartsWith(".") -or $dn -like "*.bak.*") { continue }
            if ($retiredSkills.Contains($dn)) { continue }
            if (-not $harnessSkills.ContainsKey($dn)) { $harnessSkills[$dn] = $dn }
            [void]$managedPool.Add($dn)
        }
    } catch {
        LogWarn "could not list harness skills ${harnessSkillsDir}: $($_.Exception.Message)"
    }
}
$pluginsRoot = Join-Path $geminiConfigDir "plugins"
if (Test-Path -LiteralPath $pluginsRoot -PathType Container) {
    try {
        foreach ($pd in [IO.Directory]::GetDirectories($pluginsRoot)) {
            $pn = [IO.Path]::GetFileName($pd)
            if (-not $pn -or $pn.StartsWith(".") -or [string]::Equals($pn, "aitools", [StringComparison]::OrdinalIgnoreCase)) { continue }
            $pSkDir = Join-Path $pd "skills"
            if (-not (Test-Path -LiteralPath $pSkDir -PathType Container)) { continue }
            foreach ($sd in [IO.Directory]::GetDirectories($pSkDir)) {
                $sn = [IO.Path]::GetFileName($sd)
                if ($sn -and -not $sn.StartsWith(".")) { [void]$managedPool.Add($sn) }
            }
        }
    } catch {
        LogWarn "could not list plugins ${pluginsRoot}: $($_.Exception.Message)"
    }
}

$pluginInfo = Get-AntigravityEnabledPluginInfo -GeminiConfigDir $geminiConfigDir -ExcludePlugin "aitools"
$wantedOwners = @{}
foreach ($sk in @($pluginInfo.Skills.Keys | Sort-Object -CaseSensitive)) {
    if (-not $harnessSkills.ContainsKey($sk)) { continue }
    $hName = $harnessSkills[$sk]
    if (-not $wantedOwners.ContainsKey($hName)) {
        $wantedOwners[$hName] = $pluginInfo.Skills[$sk]
    }
}
$wantedNames = [string[]]@($wantedOwners.Keys)
[Array]::Sort($wantedNames, [StringComparer]::Ordinal)
$wantedExcludes = New-Object System.Collections.Generic.List[string]
$wantedExcludesSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
foreach ($sk in $wantedNames) {
    $entry = "/.agents/skills/$sk"
    $wantedExcludes.Add($entry)
    [void]$wantedExcludesSet.Add($entry)
    [void]$managedPool.Add($sk)
}

# Read existing skills.json
$skExists = Test-Path -LiteralPath $skillsJson -PathType Leaf
$skCorrupt = $false
$skCorruptReason = ""
$skDoc = [pscustomobject]@{}
$hadExcludeKey = $false
$oldExclude = @()

if ($skExists) {
    try {
        $rawSk = ([IO.File]::ReadAllText($skillsJson, $utf8NoBom)) -replace '^\uFEFF', ''
        $parsedSk = $rawSk | ConvertFrom-Json -NoEnumerate
        if (-not (Test-AitLibJsonObject $parsedSk)) {
            $skCorrupt = $true
            $skCorruptReason = "root is not a JSON object"
        } else {
            $propNames = @($parsedSk.PSObject.Properties.Name)
            if ($propNames -ccontains "exclude") {
                $exVal = $parsedSk.exclude
                if ($null -eq $exVal -or ($exVal -isnot [System.Collections.IList] -and $exVal -isnot [array])) {
                    $skCorrupt = $true
                    $skCorruptReason = "exclude is not an array of strings"
                } else {
                    $badElem = $false
                    foreach ($item in @($exVal)) {
                        if ($item -isnot [string]) { $badElem = $true; break }
                    }
                    if ($badElem) {
                        $skCorrupt = $true
                        $skCorruptReason = "exclude is not an array of strings"
                    } else {
                        $hadExcludeKey = $true
                        $oldExclude = @($exVal)
                        $skDoc = $parsedSk
                    }
                }
            } else {
                $skDoc = $parsedSk
            }
        }
    } catch {
        $skCorrupt = $true
        $skCorruptReason = $_.Exception.Message
    }
}

if ($skCorrupt -and -not $Force) {
    Write-AitError "antigravity skills" "invalid skills.json" "$skillsJson is invalid JSON ($skCorruptReason) -- fix it or re-run with -Force"
} elseif (-not $skExists -and $wantedExcludes.Count -eq 0) {
    if ($DryRun) {
        Log "[DRY RUN] No colliding enabled plugin skills and skills.json absent -- nothing to write"
        Write-Summary "OK" "antigravity skills" "dry run (no files written)"
    } else {
        Log "No colliding enabled plugin skills and skills.json absent -- nothing to write"
        Write-Summary "OK" "antigravity skills" "verified (no collisions)"
    }
} elseif ($skExists -and -not $skCorrupt -and -not $hadExcludeKey -and $wantedExcludes.Count -eq 0) {
    if ($DryRun) {
        Log "[DRY RUN] $skillsJson already up to date"
        Write-Summary "OK" "antigravity skills" "dry run (no files written)"
    } else {
        LogOk "Antigravity skills.json verified (no collisions)"
        Write-Summary "OK" "antigravity skills" "verified (no collisions)"
    }
} else {
    if ($skCorrupt -and $Force) {
        $skDoc = [pscustomobject]@{}
        $oldExclude = @()
        $hadExcludeKey = $false
    }

    $preservedExcludes = New-Object System.Collections.Generic.List[string]
    $seenPreserved = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $exclPrefix = "/.agents/skills/"
    foreach ($item in $oldExclude) {
        if ($item.StartsWith($exclPrefix, [StringComparison]::Ordinal)) {
            $suffix = $item.Substring($exclPrefix.Length)
            if ($suffix -and -not $suffix.Contains("/") -and $managedPool.Contains($suffix)) {
                continue
            }
        }
        if (-not $wantedExcludesSet.Contains($item) -and $seenPreserved.Add($item)) {
            $preservedExcludes.Add($item)
        }
    }

    $newExcludeList = New-Object System.Collections.Generic.List[string]
    foreach ($x in $preservedExcludes) { $newExcludeList.Add($x) }
    foreach ($x in $wantedExcludes) { $newExcludeList.Add($x) }
    $newExcludeArr = [string[]]$newExcludeList.ToArray()

    $same = $skExists -and -not $skCorrupt -and $hadExcludeKey -and ($oldExclude.Count -eq $newExcludeArr.Count)
    if ($same) {
        for ($i = 0; $i -lt $oldExclude.Count; $i++) {
            if ($oldExclude[$i] -cne $newExcludeArr[$i]) { $same = $false; break }
        }
    }

    if ($same) {
        if ($DryRun) {
            Log "[DRY RUN] $skillsJson already up to date"
            Write-Summary "OK" "antigravity skills" "dry run (no files written)"
        } else {
            foreach ($sk in $wantedNames) {
                Write-Summary "DETAIL" "antigravity skills" "/.agents/skills/${sk}: excluded (plugin $($wantedOwners[$sk]))"
            }
            if ($wantedExcludes.Count -gt 0) {
                LogOk "Antigravity skills.json verified ($($wantedExcludes.Count) excluded)"
                Write-Summary "OK" "antigravity skills" "verified ($($wantedExcludes.Count) excluded)"
            } else {
                LogOk "Antigravity skills.json verified (no collisions)"
                Write-Summary "OK" "antigravity skills" "verified (no collisions)"
            }
        }
    } elseif ($DryRun) {
        Log "[DRY RUN] Would write $skillsJson ($($wantedExcludes.Count) managed exclude(s))"
        Write-Summary "OK" "antigravity skills" "dry run (no files written)"
    } else {
        $oldSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        foreach ($x in $oldExclude) { [void]$oldSet.Add($x) }
        $newSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        foreach ($x in $newExcludeArr) { [void]$newSet.Add($x) }
        foreach ($x in $newExcludeArr) { if (-not $oldSet.Contains($x)) { LogDetail "skills.json: added exclude: $x" } }
        foreach ($x in $oldExclude) { if (-not $newSet.Contains($x)) { LogDetail "skills.json: removed exclude: $x" } }

        $origBytes = $null
        if ($skExists) {
            try { $origBytes = [IO.File]::ReadAllBytes($skillsJson) } catch { LogDetail "skills.json rollback capture failed: $_" }
            if ($skCorrupt) {
                Write-AitWarn "antigravity skills" "overwriting invalid $skillsJson (-Force; backup kept)"
            }
            Backup-File -FilePath $skillsJson
        }

        $skDoc | Add-Member -MemberType NoteProperty -Name "exclude" -Value $newExcludeArr -Force
        $jsonText = (($skDoc | ConvertTo-Json -Depth 20) -replace "`r`n", "`n") + "`n"
        $tmpTarget = "$skillsJson.tmp.$PID"
        $writeOk = $true
        try {
            [IO.File]::WriteAllText($tmpTarget, $jsonText, $utf8NoBom)
            [IO.File]::Move($tmpTarget, $skillsJson, $true)
        } catch {
            $writeOk = $false
            if (Test-Path -LiteralPath $tmpTarget) {
                try { Remove-Item -LiteralPath $tmpTarget -Force -ErrorAction Stop } catch { LogDetail "temp file cleanup failed: $_" }
            }
            Write-AitError "antigravity skills" "cannot write skills.json" (Get-AitErrorReason -ErrorRecord $_)
        }

        if ($writeOk) {
            $valOk = $true
            $valReason = ""
            try {
                $vRaw = ([IO.File]::ReadAllText($skillsJson, $utf8NoBom)) -replace '^\uFEFF', ''
                if (-not $vRaw.Trim()) { throw "file is empty" }
                $vObj = $vRaw | ConvertFrom-Json -NoEnumerate
                if (-not (Test-AitLibJsonObject $vObj)) { throw "not a JSON object" }
                if (-not ($vObj.PSObject.Properties.Name -ccontains "exclude")) { throw "missing exclude key" }
                $vEx = $vObj.exclude
                if ($null -eq $vEx -or ($vEx -isnot [System.Collections.IList] -and $vEx -isnot [array])) { throw "exclude must be an array of strings" }
                foreach ($it in @($vEx)) { if ($it -isnot [string]) { throw "exclude must be an array of strings" } }
            } catch {
                $valOk = $false
                $valReason = $_.Exception.Message
            }
            if (-not $valOk) {
                if ($skExists -and $null -ne $origBytes) {
                    try { [IO.File]::WriteAllBytes($skillsJson, $origBytes) } catch { LogDetail "skills.json rollback restore failed: $_" }
                } elseif (-not $skExists) {
                    try { Remove-Item -LiteralPath $skillsJson -Force -ErrorAction Stop } catch { LogDetail "invalid skills.json cleanup failed: $_" }
                }
                Write-AitError "antigravity skills" "validation failed: skills.json" $valReason
            } else {
                foreach ($sk in $wantedNames) {
                    Write-Summary "DETAIL" "antigravity skills" "/.agents/skills/${sk}: excluded (plugin $($wantedOwners[$sk]))"
                }
                $verb = if (-not $skExists) { "created" } else { "updated" }
                LogOk "Antigravity skills.json ${verb} ($($wantedExcludes.Count) excluded)"
                Write-Summary "OK" "antigravity skills" "${verb} ($($wantedExcludes.Count) excluded)"
            }
        }
    }
}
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
