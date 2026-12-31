# setup-user-opencode.ps1 -- Deploy OpenCode V2 AGENTS.md and opencode.json (Windows)
# Safe to re-run -- checks each file and skips what is already up to date.
# Platform: Windows. On macOS/Linux, use setup-user-opencode.sh.
# Tool registry metadata: managed via the /tool-registry skill.
# Windows OpenCode config path (%USERPROFILE%\.config\opencode) is # UNVERIFIED pending Windows 11 trial.
#
# Does two things (only when %USERPROFILE%\.config\opencode exists or `opencode` is on PATH --
# never creates .config\opencode when OpenCode is not installed, and NEVER
# creates %USERPROFILE%\.opencode\ or .config\opencode\skills\):
#   1. Deploys .config\opencode\AGENTS.md from .aitools\instructions\USER.md
#      via Deploy-ManagedFile (no adopt-back; post-write non-empty validation).
#   2. Read-then-merges .config\opencode\opencode.json using strictly OpenCode V2
#      schema keys ($schema, instructions, plugins, permissions, policies -- NEVER
#      writes V1 plugin/permission/tools): ensures "~/.aitools/rules/*.md" is in
#      "instructions", strips stale managed .claude/rules* overlap entries, preserves
#      all user keys and custom instructions, warns non-destructively on legacy V1
#      keys or existing .opencode\opencode.json*, backs up before overwrite, and
#      validates post-write JSON.
#
# Relies exclusively on universal %USERPROFILE%\.agents\skills\ (managed by setup-user-agents.ps1).
#
# Managed:
#   %USERPROFILE%\.config\opencode\AGENTS.md (from .aitools\instructions\USER.md)
#   %USERPROFILE%\.config\opencode\opencode.json managed fields: instructions ("~/.aitools/rules/*.md"
#     added; stale ~/.claude/rules/*.md, .claude/rules/*.md, ~/.claude/rules, .claude/rules
#     removed) and $schema (on fresh creation)
# Preserved / untouched:
#   %USERPROFILE%\.config\opencode\opencode.json: all other user keys (experimental, model, provider,
#     mcp, plugins, permissions, policies, etc.), user-authored instructions, and any
#     pre-existing legacy V1 keys (warned non-destructively, never silently deleted)
#   %USERPROFILE%\.opencode\ (NEVER created; existing .opencode\opencode.json* warned non-destructively)
#   %USERPROFILE%\.config\opencode\skills\ (NEVER created; universal .agents\skills\ only)
#
# Usage: setup-user-opencode.ps1 [-DryRun] [-Force] [-Help]

# --- BEGIN opencode body (extracted by build-deploy) ---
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
Initialize-Logging "setup-user-opencode"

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
    Write-AitError "opencode" "bad arguments" "unknown option: $($args -join ' ') (see -Help)"
    exit 1
}
if ($Force) { $env:AITOOLS_FORCE = "1" }
if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# --- Presence guard: never create %USERPROFILE%\.config\opencode on non-OpenCode machines ---
# UNVERIFIED on Windows 11 (Get-OpencodeConfigDir honors OPENCODE_CONFIG_DIR)
$opencodeConfigDir = Get-OpencodeConfigDir
if (-not (Test-OpencodeInstalled)) {
    Log "OpenCode not detected ($opencodeConfigDir absent and opencode not on PATH) -- skipping (not installed)"
    Write-Summary "OK" "opencode" "n/a (not installed)"
    exit 0
}

# Create config dir if OpenCode is installed via PATH binary and dir is absent (never touches .opencode)
if (-not (Test-Path -LiteralPath $opencodeConfigDir -PathType Container)) {
    if (Test-Path -LiteralPath $opencodeConfigDir) {
        Write-AitError "opencode" "cannot create config dir" "$opencodeConfigDir exists and is not a directory"
        exit 1
    } elseif ($DryRun) {
        Log "[DRY RUN] Would create $opencodeConfigDir"
    } else {
        $mkErr = ""
        try {
            [void][IO.Directory]::CreateDirectory($opencodeConfigDir)
        } catch {
            $mkErr = Get-AitErrorReason -ErrorRecord $_
        }
        if (-not (Test-Path -LiteralPath $opencodeConfigDir -PathType Container)) {
            if (-not $mkErr) { $mkErr = "$opencodeConfigDir not created" }
            Write-AitError "opencode" "cannot create config dir" $mkErr
            exit 1
        }
    }
}

$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# --- Non-destructive shadowing guard: warn if .opencode\opencode.json* already exists ---
# OpenCode walks ancestor directories from CWD up to home, so .opencode\opencode.json*
# shadows .config\opencode\ for repos under repos\. NEVER create .opencode\ and NEVER
# silently delete user files there.
$legacyShadowDir = Join-Path $homeDir ".opencode"
foreach ($shadowName in @("opencode.json", "opencode.jsonc")) {
    $shadowPath = Join-Path $legacyShadowDir $shadowName
    if (Test-Path -LiteralPath $shadowPath) {
        Write-AitWarn "opencode" "found $shadowPath which shadows $opencodeConfigDir for repos under repos\ -- migrate settings into $(Join-Path $opencodeConfigDir 'opencode.json') and remove $shadowPath"
    }
}

# =========================================================================
# Step 1: Deploy .config\opencode\AGENTS.md (from .aitools\instructions\USER.md)
# =========================================================================
$userMdSrc = Join-Path (Join-Path (Join-Path $homeDir ".aitools") "instructions") "USER.md"
$agentsDest = Join-Path $opencodeConfigDir "AGENTS.md"
Log "Step 1: OpenCode user instructions ($agentsDest)"

if (-not (Test-Path -LiteralPath $userMdSrc -PathType Leaf)) {
    Log "No staged user instructions at $userMdSrc -- skipping AGENTS.md"
    Write-Summary "OK" "opencode agents" "n/a (no staged instructions)"
} else {
    Initialize-DeployTracker
    $aErrsBefore = $script:errors
    $userContent = ""
    $readOk = $true
    try {
        $userContent = [IO.File]::ReadAllText($userMdSrc, $utf8NoBom)
    } catch {
        Write-AitError "opencode agents" "cannot read USER.md" (Get-AitErrorReason -ErrorRecord $_)
        Record-DeployOutcome -Outcome "failed" -ToolName "opencode agents" -ItemName "AGENTS.md"
        $readOk = $false
    }
    if ($readOk) {
        if (-not $userContent.Trim()) {
            Write-AitError "opencode agents" "validation failed: AGENTS.md" "source $userMdSrc is empty"
            Record-DeployOutcome -Outcome "failed" -ToolName "opencode agents" -ItemName "AGENTS.md"
        } else {
            $agentsHadExisting = $false
            $agentsOrigBytes = $null
            if (-not $DryRun -and (Test-Path -LiteralPath $agentsDest -PathType Leaf)) {
                $agentsHadExisting = $true
                try { $agentsOrigBytes = [IO.File]::ReadAllBytes($agentsDest) } catch { LogDetail "AGENTS.md rollback capture failed: $_" }
            }
            $aRes = Deploy-ManagedFile -Content $userContent -DestPath $agentsDest -ToolName "opencode agents" -ItemName "AGENTS.md" -AdoptPath ""
            if ($aRes -is [array]) { $aRes = $aRes[-1] }
            switch ($aRes) {
                { $_ -in @("created", "updated", "verified", "skipped", "failed") } { }
                "accept & adopt" {
                    Write-AitError "opencode agents" "failed: AGENTS.md" "unexpected accept & adopt (no adopt target)"
                    $aRes = "failed"
                }
                default {
                    Write-AitError "opencode agents" "unexpected deploy result for AGENTS.md" "$aRes"
                    $aRes = "failed"
                }
            }
            if (-not $DryRun -and ($aRes -in @("created", "updated", "verified"))) {
                $postValid = $false
                try {
                    if ((Test-Path -LiteralPath $agentsDest -PathType Leaf) -and ((Get-Item -LiteralPath $agentsDest).Length -gt 0)) {
                        $postText = [IO.File]::ReadAllText($agentsDest, $utf8NoBom)
                        if ($postText.Trim()) { $postValid = $true }
                    }
                } catch {
                    LogDetail "AGENTS.md post-write validation read failed: $_"
                }
                if (-not $postValid) {
                    Write-AitError "opencode agents" "validation failed: AGENTS.md" "deployed file is empty or missing"
                    if ($aRes -ceq "updated" -and $agentsHadExisting -and $null -ne $agentsOrigBytes) {
                        try { [IO.File]::WriteAllBytes($agentsDest, $agentsOrigBytes) } catch { LogDetail "AGENTS.md rollback restore failed: $_" }
                    } elseif ($aRes -ceq "created" -and (Test-Path -LiteralPath $agentsDest)) {
                        try { Remove-Item -LiteralPath $agentsDest -Force -ErrorAction Stop } catch { LogDetail "invalid AGENTS.md cleanup failed: $_" }
                    }
                    $aRes = "failed"
                }
            }
            Record-DeployOutcome -Outcome $aRes -ToolName "opencode agents" -ItemName "AGENTS.md"
        }
    }

    if ($DryRun) {
        Write-Summary "OK" "opencode agents" "dry run (no files written)"
    } else {
        Write-DeployTrackerSummary "opencode agents"
        if ($script:dtFailed -eq 0 -and $script:errors -eq $aErrsBefore) {
            LogOk "OpenCode agents: $($script:deployTrackerText) ($agentsDest)"
        } else {
            Log "OpenCode agents: $($script:deployTrackerText) ($agentsDest)"
        }
    }
}

# =========================================================================
# Step 2: Read-then-merge .config\opencode\opencode.json (OpenCode V2)
# =========================================================================
$opencodeJson = Join-Path $opencodeConfigDir "opencode.json"
Log "Step 2: OpenCode V2 configuration ($opencodeJson)"

$ocSchemaUrl = "https://opencode.ai/config.json"
$ocManagedInstr = "~/.aitools/rules/*.md"
$ocStaleSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    "~/.claude/rules/*.md",
    ".claude/rules/*.md",
    "./.claude/rules/*.md",
    "~/.claude/rules",
    ".claude/rules",
    "./.claude/rules"
), [StringComparer]::Ordinal)
$ocV1Keys = @("plugin", "permission", "tools")

function Test-OcStaleOverlap([string]$Entry) {
    $norm = ($Entry -replace '\\', '/').TrimEnd('/')
    return $ocStaleSet.Contains($norm)
}

$ocExists = Test-Path -LiteralPath $opencodeJson -PathType Leaf
$ocCorrupt = $false
$ocCorruptReason = ""
$ocParseableObject = $false
$ocDoc = [pscustomobject]@{}
$hadInstrKey = $false
$oldInstr = @()

if ($ocExists) {
    try {
        $rawOc = ([IO.File]::ReadAllText($opencodeJson, $utf8NoBom)) -replace '^\uFEFF', ''
        $parsedOc = $rawOc | ConvertFrom-Json -NoEnumerate
        if (-not (Test-AitLibJsonObject $parsedOc)) {
            $ocCorrupt = $true
            $ocCorruptReason = "root is not a JSON object"
        } else {
            $ocParseableObject = $true
            $propNames = @($parsedOc.PSObject.Properties.Name)
            if ($propNames -ccontains "instructions") {
                $insVal = $parsedOc.instructions
                if ($null -eq $insVal -or ($insVal -isnot [System.Collections.IList] -and $insVal -isnot [array])) {
                    $ocCorrupt = $true
                    $ocCorruptReason = "instructions is not an array of strings"
                    $ocDoc = $parsedOc
                } else {
                    $badElem = $false
                    foreach ($item in @($insVal)) {
                        if ($item -isnot [string]) { $badElem = $true; break }
                    }
                    if ($badElem) {
                        $ocCorrupt = $true
                        $ocCorruptReason = "instructions is not an array of strings"
                        $ocDoc = $parsedOc
                    } else {
                        $hadInstrKey = $true
                        $oldInstr = @($insVal)
                        $ocDoc = $parsedOc
                    }
                }
            } else {
                $ocDoc = $parsedOc
            }
        }
    } catch {
        $ocCorrupt = $true
        $ocCorruptReason = $_.Exception.Message
    }
}

if ($ocCorrupt -and -not $Force) {
    Write-AitError "opencode config" "invalid opencode.json" "$opencodeJson is invalid JSON ($ocCorruptReason) -- fix it or re-run with -Force"
} else {
    if ($ocCorrupt -and $Force -and -not $ocParseableObject) {
        $ocDoc = [pscustomobject]@{}
        $ocDoc | Add-Member -MemberType NoteProperty -Name '$schema' -Value $ocSchemaUrl -Force
        $oldInstr = @()
        $hadInstrKey = $false
    }

    $docProps = @($ocDoc.PSObject.Properties.Name)
    $origV1 = @($ocV1Keys | Where-Object { $docProps -ccontains $_ })
    $origV1Set = [System.Collections.Generic.HashSet[string]]::new([string[]]$origV1, [StringComparer]::Ordinal)
    if ($origV1.Count -gt 0) {
        Write-AitWarn "opencode config" "legacy OpenCode V1 key(s) found in ${opencodeJson}: $($origV1 -join ', ') -- migrate to V2 keys (plugins, permissions, policies)"
    }

    $newInstrList = New-Object System.Collections.Generic.List[string]
    $seenInstr = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $strippedList = New-Object System.Collections.Generic.List[string]
    foreach ($item in $oldInstr) {
        if (Test-OcStaleOverlap $item) {
            $strippedList.Add($item)
            continue
        }
        if ($seenInstr.Add($item)) {
            $newInstrList.Add($item)
        }
    }
    if (-not $seenInstr.Contains($ocManagedInstr)) {
        $newInstrList.Add($ocManagedInstr)
    }
    $newInstrArr = [string[]]$newInstrList.ToArray()

    $same = $ocExists -and -not $ocCorrupt -and $hadInstrKey -and ($oldInstr.Count -eq $newInstrArr.Count)
    if ($same) {
        for ($i = 0; $i -lt $oldInstr.Count; $i++) {
            if ($oldInstr[$i] -cne $newInstrArr[$i]) { $same = $false; break }
        }
    }

    if ($same) {
        if ($DryRun) {
            Log "[DRY RUN] $opencodeJson already up to date"
            Write-Summary "OK" "opencode config" "dry run (no files written)"
        } else {
            Write-Summary "DETAIL" "opencode config" "instructions: ~/.aitools/rules/*.md"
            LogOk "OpenCode opencode.json verified ($opencodeJson)"
            Write-Summary "OK" "opencode config" "verified"
        }
    } elseif ($DryRun) {
        Log "[DRY RUN] Would write $opencodeJson"
        Write-Summary "OK" "opencode config" "dry run (no files written)"
    } else {
        $oldJsonArr = ConvertTo-Json -InputObject @($oldInstr) -Compress
        $newJsonArr = ConvertTo-Json -InputObject @($newInstrArr) -Compress
        LogDetail "opencode.json: instructions: $oldJsonArr -> $newJsonArr"
        foreach ($s in $strippedList) {
            LogDetail "opencode.json: stripped stale instruction: $s"
        }
        if (-not $hadInstrKey -or -not ($oldInstr -ccontains $ocManagedInstr)) {
            LogDetail "opencode.json: added instruction: $ocManagedInstr"
        }

        $origBytes = $null
        if ($ocExists) {
            try { $origBytes = [IO.File]::ReadAllBytes($opencodeJson) } catch { LogDetail "opencode.json rollback capture failed: $_" }
            if ($ocCorrupt) {
                Write-AitWarn "opencode config" "overwriting invalid $opencodeJson (-Force; backup kept)"
            }
            Backup-File -FilePath $opencodeJson
        }

        if (-not $ocExists) {
            $outDoc = [ordered]@{
                '$schema'    = $ocSchemaUrl
                instructions = $newInstrArr
            }
        } else {
            $outDoc = $ocDoc
            if ($ocCorrupt -and $Force -and -not ($outDoc.PSObject.Properties.Name -ccontains '$schema')) {
                $outDoc | Add-Member -MemberType NoteProperty -Name '$schema' -Value $ocSchemaUrl -Force
            }
            $outDoc | Add-Member -MemberType NoteProperty -Name "instructions" -Value $newInstrArr -Force
        }

        $jsonText = (($outDoc | ConvertTo-Json -Depth 20) -replace "`r`n", "`n") + "`n"
        $tmpTarget = "$opencodeJson.tmp.$PID"
        $writeOk = $true
        try {
            [IO.File]::WriteAllText($tmpTarget, $jsonText, $utf8NoBom)
            [IO.File]::Move($tmpTarget, $opencodeJson, $true)
        } catch {
            $writeOk = $false
            if (Test-Path -LiteralPath $tmpTarget) {
                try { Remove-Item -LiteralPath $tmpTarget -Force -ErrorAction Stop } catch { LogDetail "temp file cleanup failed: $_" }
            }
            Write-AitError "opencode config" "cannot write opencode.json" (Get-AitErrorReason -ErrorRecord $_)
        }

        if ($writeOk) {
            $valOk = $true
            $valReason = ""
            try {
                $vRaw = ([IO.File]::ReadAllText($opencodeJson, $utf8NoBom)) -replace '^\uFEFF', ''
                if (-not $vRaw.Trim()) { throw "file is empty" }
                $vObj = $vRaw | ConvertFrom-Json -NoEnumerate
                if (-not (Test-AitLibJsonObject $vObj)) { throw "not a JSON object" }
                $vProps = @($vObj.PSObject.Properties.Name)
                if (-not ($vProps -ccontains "instructions")) { throw "missing instructions key" }
                $vIns = $vObj.instructions
                if ($null -eq $vIns -or ($vIns -isnot [System.Collections.IList] -and $vIns -isnot [array])) { throw "instructions must be an array of strings" }
                $vArr = @($vIns)
                foreach ($it in $vArr) {
                    if ($it -isnot [string]) { throw "instructions must be an array of strings" }
                    if (Test-OcStaleOverlap $it) { throw "stale .claude/rules entry still present: $it" }
                }
                if (-not ($vArr -ccontains $ocManagedInstr)) { throw "missing ~/.aitools/rules/*.md in instructions" }
                foreach ($vk in $ocV1Keys) {
                    if (($vProps -ccontains $vk) -and (-not $origV1Set.Contains($vk))) {
                        throw "unexpected V1 key introduced: $vk"
                    }
                }
            } catch {
                $valOk = $false
                $valReason = $_.Exception.Message
            }

            if (-not $valOk) {
                if ($ocExists -and $null -ne $origBytes) {
                    try { [IO.File]::WriteAllBytes($opencodeJson, $origBytes) } catch { LogDetail "opencode.json rollback restore failed: $_" }
                } elseif (-not $ocExists) {
                    try { Remove-Item -LiteralPath $opencodeJson -Force -ErrorAction Stop } catch { LogDetail "invalid opencode.json cleanup failed: $_" }
                }
                Write-AitError "opencode config" "validation failed: opencode.json" $valReason
            } else {
                Write-Summary "DETAIL" "opencode config" "instructions: ~/.aitools/rules/*.md"
                if ($strippedList.Count -gt 0) {
                    Write-Summary "DETAIL" "opencode config" "stripped $($strippedList.Count) stale .claude/rules entry(s)"
                }
                $verb = if (-not $ocExists) { "created" } else { "updated" }
                LogOk "OpenCode opencode.json ${verb} ($opencodeJson)"
                Write-Summary "OK" "opencode config" $verb
            }
        }
    }
}
# --- END opencode body (extracted by build-deploy) ---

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
