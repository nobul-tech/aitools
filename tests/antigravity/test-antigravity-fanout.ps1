# test-antigravity-fanout.ps1 -- isolated-HOME tests for Option AGY-Direct
# native Antigravity fan-out (scripts/setup-user-antigravity.ps1), retirement
# of shared/antigravity/*, and anchored skills.json "exclude" 3-state guard on Windows.
#
# Covers:
#   - Retirement proof: shared\antigravity\{plugin.json,rules\aitools-bootstrap.md} absent
#   - Absence guard: .gemini\config absent -> OK|antigravity|n/a (not installed), dir NOT created
#   - Legacy .gemini\config\plugins\aitools\ cleanup (backup OUTSIDE plugins\ to .aitools\backups\,
#     unrecognized dir preserved with WARN + ACTION)
#   - .gemini\config\AGENTS.md deploy from .aitools\instructions\USER.md (no frontmatter,
#     missing USER.md -> OK n/a, >= 24,000 B rejected with ERROR)
#   - .gemini\config\rules\*.md fan-out (trigger: always_on, >= 24,000 B rejected, retired-rule
#     backup OUTSIDE rules\ to .aitools\backups\antigravity-rules\, user-authored retired rule
#     kept with WARN + ACTION, unmanaged user rule preserved, > 60,000 B aggregate budget WARN)
#   - Version-lag informational notice (enabled lagging plugin logs info, zero WARN/ERROR)
#   - .gemini\config\skills.json "exclude" 3-state guard (anchored "/.agents/skills/<name>",
#     omits "entries" by default, enabled=true, omitted default-true, disabled=true, enabled=false,
#     preserves user entries/inherits/custom excludes, corrupt JSON refusal vs -Force backup+rewrite)
#   - -DryRun preview without writes
#
# Platform targeting (plans/ci-platform-targeting.md): Windows only (native pwsh).
# macOS/Linux runs tests/antigravity/test-antigravity-fanout.sh with bash.
#
# Usage: pwsh -NoProfile -File tests/antigravity/test-antigravity-fanout.ps1 [-Help]

param([switch]$Help)
if ($Help) { Get-Content $PSCommandPath -TotalCount 24 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/antigravity/test-antigravity-fanout.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$agScript = Join-Path $root "scripts/setup-user-antigravity.ps1"
$tmpRoot = New-TestTempRoot "antigravity-fanout"
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$pwshExe = [Environment]::ProcessPath

$script:pass = 0
$script:fail = 0
$script:C = $null
$script:H = $null
$script:CaseRc = 0

function MkDirs([string[]]$Paths) {
    foreach ($p in $Paths) {
        if (-not (Test-Path -LiteralPath $p)) {
            New-Item -ItemType Directory -Path $p -Force | Out-Null
        }
    }
}

function Write-Utf8([string]$Path, [string]$Text) {
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8)
}

function Same-Bytes([string]$A, [string]$B) {
    if (-not (Test-Path -LiteralPath $A -PathType Leaf) -or -not (Test-Path -LiteralPath $B -PathType Leaf)) { return $false }
    return ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($A)) -ceq [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($B)))
}

function Summary-HasLine([string]$Line) {
    $sf = Join-Path $script:C "summary"
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return $false }
    $lines = @(([System.IO.File]::ReadAllText($sf, $Utf8) -replace "`r", "") -split "`n")
    return ($lines -ccontains $Line)
}

function Summary-Match([string]$Regex) {
    $sf = Join-Path $script:C "summary"
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return $false }
    $lines = @(([System.IO.File]::ReadAllText($sf, $Utf8) -replace "`r", "") -split "`n")
    foreach ($l in $lines) { if ($l -cmatch $Regex) { return $true } }
    return $false
}

function Summary-Contains([string]$Needle) {
    $sf = Join-Path $script:C "summary"
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return $false }
    return ([System.IO.File]::ReadAllText($sf, $Utf8)).Contains($Needle)
}

function Log-Contains([string]$Needle) {
    $lf = Join-Path $script:C "logs/deploy.log"
    if (-not (Test-Path -LiteralPath $lf -PathType Leaf)) { return $false }
    return ([System.IO.File]::ReadAllText($lf, $Utf8)).Contains($Needle)
}

function Check([string]$Name, [scriptblock]$Cond) {
    $why = ""
    try {
        $res = @(& $Cond)
        $ok = ($res.Count -eq 1 -and $res[0] -is [bool] -and $res[0])
        if (-not $ok -and ($res.Count -ne 1 -or $res[0] -isnot [bool])) {
            $why = "condition returned $($res.Count) value(s): $($res -join ', ')"
        }
    } catch {
        $ok = $false
        $why = $_.Exception.Message
    }
    if ($ok) {
        Write-Host "PASS $Name"
        $script:pass++
    } else {
        $suffix = if ($why) { " ($why)" } else { "" }
        Write-Host "FAIL $Name$suffix"
        $script:fail++
        if ($script:C) {
            $sf = Join-Path $script:C "summary"
            if (Test-Path -LiteralPath $sf -PathType Leaf) {
                Write-Host "      | -- summary"
                ([System.IO.File]::ReadAllText($sf, $Utf8) -replace "`r", "") -split "`n" | Where-Object { $_ } | ForEach-Object { Write-Host "      | $_" }
            }
            $of = Join-Path $script:C "out"
            if (Test-Path -LiteralPath $of -PathType Leaf) {
                Write-Host "      | -- out (tail)"
                (([System.IO.File]::ReadAllText($of, $Utf8) -replace "`r", "") -split "`n") | Select-Object -Last 25 | ForEach-Object { Write-Host "      | $_" }
            }
        }
    }
}

function Setup-Case([string]$Name) {
    $script:C = Join-Path $tmpRoot $Name
    $script:H = Join-Path $script:C "home"
    MkDirs @($script:H, (Join-Path $script:C "logs"))
    Write-Utf8 (Join-Path $script:C "summary") ""
}

function Stage-Harness([string]$HomeDir) {
    $insDir = Join-Path $HomeDir ".aitools\instructions"
    $rulDir = Join-Path $HomeDir ".aitools\rules"
    $skDir = Join-Path $HomeDir ".aitools\skills"
    MkDirs @(
        $insDir,
        $rulDir,
        (Join-Path $skDir "chrome-devtools"),
        (Join-Path $skDir "a11y-debugging"),
        (Join-Path $skDir "chrome-devtools-aitools"),
        (Join-Path $skDir "delegate"),
        (Join-Path $skDir "scratch")
    )
    Write-Utf8 (Join-Path $insDir "USER.md") "# User Preferences`n`nFollow standing orders.`n`n## Machine-Specific`n`n- Machine: test`n"
    Write-Utf8 (Join-Path $rulDir "delegation.md") "# Delegation`n`nAlways load /delegate.`n"
    Write-Utf8 (Join-Path $rulDir "scratch.md") "# Scratch`n`nPut temp files in session scratch.`n"
    Write-Utf8 (Join-Path $rulDir ".aitools-rules-manifest") "# aitools rules manifest v1`ndelegation.md`tshared`nscratch.md`tshared`n"
    Write-Utf8 (Join-Path $skDir "chrome-devtools\SKILL.md") "# chrome-devtools v1.16.0`n"
    Write-Utf8 (Join-Path $skDir "a11y-debugging\SKILL.md") "# a11y-debugging v1.16.0`n"
    Write-Utf8 (Join-Path $skDir "chrome-devtools-aitools\SKILL.md") "# chrome-devtools-aitools addendum`n"
    Write-Utf8 (Join-Path $skDir "delegate\SKILL.md") "# delegate skill`n"
    Write-Utf8 (Join-Path $skDir "scratch\SKILL.md") "# scratch skill`n"
    Write-Utf8 (Join-Path $skDir ".aitools-skills-manifest") "# aitools skills manifest v1`na11y-debugging`tshared`nchrome-devtools`tshared`nchrome-devtools-aitools`tshared`ndelegate`tshared`nscratch`tshared`n"
}

function Run-Setup([string[]]$ExtraArgs = @()) {
    Write-Utf8 (Join-Path $script:C "summary") ""
    $envs = @{
        HOME = $script:H
        USERPROFILE = $script:H
        AITOOLS_LOG_DIR = (Join-Path $script:C "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $script:C "summary")
        AITOOLS_FORCE = $null
        AITOOLS_DRY_RUN = $null
        AITOOLS_ANTIGRAVITY_CONFIG_DIR = $null
    }
    $argv = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $agScript) + $ExtraArgs
    $script:CaseRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList $argv -Environment $envs -OutFile (Join-Path $script:C "out")
}

try {
    # =========================================================================
    # 1. Retirement proof: shared/antigravity/* removed 100%
    # =========================================================================
    Check "retired: shared\antigravity\plugin.json and aitools-bootstrap.md removed" {
        (-not (Test-Path -LiteralPath (Join-Path $root "shared\antigravity\plugin.json"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $root "shared\antigravity\rules\aitools-bootstrap.md")))
    }

    # =========================================================================
    # 2. Absence guard
    # =========================================================================
    Setup-Case "absence"
    Stage-Harness $script:H
    Run-Setup
    Check "absence: exit 0, OK n/a (not installed), .gemini NOT created" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|antigravity|n/a (not installed)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".gemini")))
    }

    # =========================================================================
    # 3. Legacy plugins\aitools\ cleanup
    # =========================================================================
    Setup-Case "legacy-plugin-cleanup"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $legacyDir = Join-Path $cfgDir "plugins\aitools"
    MkDirs @((Join-Path $legacyDir "rules"), (Join-Path $legacyDir "skills\delegate"))
    Write-Utf8 (Join-Path $legacyDir "plugin.json") '{"name":"aitools","version":"0.100.0"}'
    Write-Utf8 (Join-Path $legacyDir "rules\aitools-bootstrap.md") "---`ntrigger: always_on`n---`nold bootstrap`n"
    Write-Utf8 (Join-Path $legacyDir "skills\delegate\SKILL.md") "# old skill`n"
    Run-Setup
    Check "legacy cleanup (name=aitools): removed and backed up OUTSIDE plugins\ to .aitools\backups\" {
        $bakRoot = Join-Path $script:H ".aitools\backups"
        $baks = if (Test-Path -LiteralPath $bakRoot -PathType Container) {
            @([System.IO.Directory]::GetDirectories($bakRoot, "antigravity-plugin-aitools.bak.*") | Where-Object { Test-Path -LiteralPath (Join-Path $_ "plugin.json") -PathType Leaf })
        } else { @() }
        $inPlugins = @([System.IO.Directory]::GetDirectories((Join-Path $cfgDir "plugins"), "*bak*"))
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath $legacyDir)) -and
        ($baks.Count -ge 1) -and ($inPlugins.Count -eq 0)
    }

    Setup-Case "legacy-plugin-unrecognized"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $legacyDir = Join-Path $cfgDir "plugins\aitools"
    MkDirs @($legacyDir)
    Write-Utf8 (Join-Path $legacyDir "plugin.json") '{"name":"custom-user-plugin"}'
    Run-Setup
    Check "legacy cleanup (unrecognized): preserved intact with WARN and ACTION" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $legacyDir "plugin.json") -PathType Leaf) -and
        (Summary-Match '^WARN\|antigravity\|') -and
        (Summary-Match '^ACTION\|')
    }

    # =========================================================================
    # 4. Fresh native deploy + rerun + AGENTS.md edge cases
    # =========================================================================
    Setup-Case "fresh"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    MkDirs @($cfgDir)
    Write-Utf8 (Join-Path $cfgDir "config.json") "{`n  `"plugins`": {},`n  `"userSettings`": { `"theme`": `"dark`" }`n}`n"
    Copy-Item -LiteralPath (Join-Path $cfgDir "config.json") -Destination (Join-Path $script:C "config.json.orig")
    Write-Utf8 (Join-Path $cfgDir "mcp_config.json") "{`n  `"mcpServers`": { `"custom`": { `"command`": `"echo`" } }`n}`n"
    Copy-Item -LiteralPath (Join-Path $cfgDir "mcp_config.json") -Destination (Join-Path $script:C "mcp_config.json.orig")

    Run-Setup
    Check "fresh: exit 0, AGENTS.md deployed without frontmatter, rules deployed with trigger: always_on" {
        $agText = [System.IO.File]::ReadAllText((Join-Path $cfgDir "AGENTS.md"), $Utf8)
        $delText = [System.IO.File]::ReadAllText((Join-Path $cfgDir "rules\delegation.md"), $Utf8)
        ($script:CaseRc -eq 0) -and
        (-not $agText.StartsWith("---")) -and
        $agText.Contains("# User Preferences") -and
        $delText.StartsWith("---`ntrigger: always_on`n---`n<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/delegation.md; edit that rule, not this file -->`n") -and
        (Test-Path -LiteralPath (Join-Path $cfgDir "rules\scratch.md") -PathType Leaf) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "plugins\aitools"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".gemini\AGENTS.md"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "skills.json")))
    }
    Check "fresh: config.json & mcp_config.json untouched and OK rows emitted" {
        (Same-Bytes (Join-Path $script:C "config.json.orig") (Join-Path $cfgDir "config.json")) -and
        (Same-Bytes (Join-Path $script:C "mcp_config.json.orig") (Join-Path $cfgDir "mcp_config.json")) -and
        (Summary-HasLine "OK|antigravity agents|1 added") -and
        (Summary-HasLine "OK|antigravity rules|2 added") -and
        (Summary-HasLine "OK|antigravity skills|verified (no collisions)")
    }

    Run-Setup
    Check "rerun: exit 0, verified rows, config.json untouched" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|antigravity agents|1 verified") -and
        (Summary-HasLine "OK|antigravity rules|2 verified") -and
        (Summary-HasLine "OK|antigravity skills|verified (no collisions)") -and
        (Same-Bytes (Join-Path $script:C "config.json.orig") (Join-Path $cfgDir "config.json"))
    }

    Setup-Case "missing-user-md"
    Stage-Harness $script:H
    Remove-Item -LiteralPath (Join-Path $script:H ".aitools\instructions\USER.md") -Force
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Check "missing USER.md: exit 0, OK n/a (no staged instructions), AGENTS.md absent" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|antigravity agents|n/a (no staged instructions)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".gemini\config\AGENTS.md")))
    }

    Setup-Case "oversized-agents-md"
    Stage-Harness $script:H
    Write-Utf8 (Join-Path $script:H ".aitools\instructions\USER.md") ("# Big`n" + ("a" * 24050) + "`n")
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Check "oversized AGENTS.md: exit 1, ERROR mentioning 24,000, AGENTS.md NOT written" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|antigravity agents\|.*24,000') -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".gemini\config\AGENTS.md")))
    }

    Setup-Case "frontmatter-agents-md"
    Stage-Harness $script:H
    Write-Utf8 (Join-Path $script:H ".aitools\instructions\USER.md") "---`ntitle: invalid`n---`n# User Preferences`n"
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Check "frontmatter AGENTS.md (fresh): exit 1, ERROR rejecting YAML frontmatter, AGENTS.md NOT created" {
        ($script:CaseRc -eq 1) -and
        (Summary-HasLine "ERROR|antigravity agents|validation failed: AGENTS.md|YAML frontmatter is not allowed in AGENTS.md") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".gemini\config\AGENTS.md")))
    }

    Setup-Case "frontmatter-agents-md-existing"
    Stage-Harness $script:H
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Copy-Item -LiteralPath (Join-Path $script:H ".gemini\config\AGENTS.md") -Destination (Join-Path $script:C "agents.valid.orig")
    [System.IO.File]::WriteAllBytes((Join-Path $script:H ".aitools\instructions\USER.md"), ([byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes("---`r`ntitle: bad`r`n---`r`n# Bad`r`n")))
    Run-Setup
    Check "frontmatter AGENTS.md (existing): exit 1, ERROR rejecting YAML frontmatter, existing AGENTS.md untouched" {
        ($script:CaseRc -eq 1) -and
        (Summary-HasLine "ERROR|antigravity agents|validation failed: AGENTS.md|YAML frontmatter is not allowed in AGENTS.md") -and
        (Same-Bytes (Join-Path $script:C "agents.valid.orig") (Join-Path $script:H ".gemini\config\AGENTS.md"))
    }

    Setup-Case "horizontal-rule-agents-md"
    Stage-Harness $script:H
    Write-Utf8 (Join-Path $script:H ".aitools\instructions\USER.md") "# User Preferences`n`n---`n`nSection two.`n"
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Check "horizontal-rule AGENTS.md: exit 0, mid-doc --- allowed and deployed verbatim" {
        ($script:CaseRc -eq 0) -and
        (Same-Bytes (Join-Path $script:H ".aitools\instructions\USER.md") (Join-Path $script:H ".gemini\config\AGENTS.md"))
    }

    # =========================================================================
    # 5. Rules fan-out edge cases
    # =========================================================================
    Setup-Case "rules-retire-and-preserve"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    MkDirs @((Join-Path $cfgDir "rules"))
    Run-Setup
    Write-Utf8 (Join-Path $cfgDir "rules\my-user-rule.md") "---`ntrigger: always_on`n---`n# My personal rule`n"
    Write-Utf8 (Join-Path $cfgDir "rules\tool-eval.md") "---`ntrigger: always_on`n---`n# My own hand-written tool-eval`n"
    Remove-Item -LiteralPath (Join-Path $script:H ".aitools\rules\scratch.md") -Force
    Write-Utf8 (Join-Path $script:H ".aitools\rules\.aitools-rules-manifest") "# aitools rules manifest v1`ndelegation.md`tshared`nscratch.md`tretired`ntool-eval.md`tretired`n"
    Run-Setup
    Check "rules retire & preserve: fanout scratch.md backed up OUTSIDE rules\ and removed; non-fanout kept with WARN+ACTION; unmanaged kept" {
        $bakDir = Join-Path $script:H ".aitools\backups\antigravity-rules"
        $extBaks = if (Test-Path -LiteralPath $bakDir -PathType Container) { @(Get-ChildItem -LiteralPath $bakDir -Filter "scratch.md.bak.*") } else { @() }
        $inRulesBaks = @(Get-ChildItem -LiteralPath (Join-Path $cfgDir "rules") -Filter "scratch.md.bak.*" -ErrorAction SilentlyContinue)
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "rules\scratch.md"))) -and
        ($extBaks.Count -ge 1) -and ($inRulesBaks.Count -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $cfgDir "rules\tool-eval.md") -PathType Leaf) -and
        (Summary-Match '^WARN\|antigravity rules\|kept tool-eval\.md:') -and
        (Summary-Match '^ACTION\|') -and
        (Test-Path -LiteralPath (Join-Path $cfgDir "rules\my-user-rule.md") -PathType Leaf)
    }

    Setup-Case "rules-oversized-and-budget"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    MkDirs @($cfgDir)
    Write-Utf8 (Join-Path $script:H ".aitools\rules\too-big.md") ("# Too Big`n" + ("x" * 24000) + "`n")
    Write-Utf8 (Join-Path $script:H ".aitools\rules\r1.md") ("# R1`n" + ("a" * 21500) + "`n")
    Write-Utf8 (Join-Path $script:H ".aitools\rules\r2.md") ("# R2`n" + ("b" * 21500) + "`n")
    Write-Utf8 (Join-Path $script:H ".aitools\rules\r3.md") ("# R3`n" + ("c" * 21500) + "`n")
    Write-Utf8 (Join-Path $script:H ".aitools\rules\.aitools-rules-manifest") "# aitools rules manifest v1`ndelegation.md`tshared`nr1.md`tshared`nr2.md`tshared`nr3.md`tshared`nscratch.md`tshared`ntoo-big.md`tshared`n"
    Run-Setup
    Check "oversized rule rejected and >60,000 B aggregate warns" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|antigravity rules\|failed: too-big\.md\|.*24,000') -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "rules\too-big.md"))) -and
        (Summary-Match '^WARN\|antigravity rules\|aggregate Antigravity rules size .* exceeds 60,000-byte')
    }

    # =========================================================================
    # 6. skills.json "exclude" 3-state collision guard
    # =========================================================================
    Setup-Case "skills-explicit-true"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"), (Join-Path $cdPlugin "skills\a11y-debugging"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin","version":"1.14.0"}'
    Write-Utf8 (Join-Path $cdPlugin "installed_version.json") '{"version":"1.14.0"}'
    Write-Utf8 (Join-Path $cdPlugin "skills\chrome-devtools\SKILL.md") "# marketplace chrome-devtools`n"
    Write-Utf8 (Join-Path $cdPlugin "skills\a11y-debugging\SKILL.md") "# marketplace a11y`n"
    Write-Utf8 (Join-Path $cfgDir "config.json") "{`n  `"plugins`": { `"chrome-devtools-plugin`": { `"enabled`": true } }`n}`n"
    Copy-Item -LiteralPath (Join-Path $cfgDir "config.json") -Destination (Join-Path $script:C "config.json.orig")

    Run-Setup
    Check "skills-explicit-true: exit 0, anchored /.agents/skills/* excludes, omits entries, version-lag info only" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $props = @($skObj.PSObject.Properties.Name)
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and
        ($props -cnotcontains "entries") -and
        ($ex.Count -eq 2) -and
        ($ex[0] -ceq "/.agents/skills/a11y-debugging") -and
        ($ex[1] -ceq "/.agents/skills/chrome-devtools") -and
        (Same-Bytes (Join-Path $script:C "config.json.orig") (Join-Path $cfgDir "config.json")) -and
        (Log-Contains "v1.14.0") -and (Log-Contains "v1.16.0") -and
        (-not (Summary-Contains "WARN|")) -and (-not (Summary-Contains "ERROR|"))
    }

    Run-Setup
    Check "skills-explicit-true rerun: exit 0 and no backup created when unchanged" {
        $baks = @(Get-ChildItem -LiteralPath $cfgDir -Filter "skills.json.bak.*" -ErrorAction SilentlyContinue)
        ($script:CaseRc -eq 0) -and ($baks.Count -eq 0)
    }

    Setup-Case "skills-omitted-enabled"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin","version":"1.16.0"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"installedFrom":{"marketplace":"official"}}}}'
    Run-Setup
    Check "skills-omitted-enabled: excludes /.agents/skills/chrome-devtools" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and ($ex.Count -eq 1) -and ($ex[0] -ceq "/.agents/skills/chrome-devtools")
    }

    Setup-Case "skills-manifest-disabled"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin","disabled":true,"version":"1.14.0"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{}}'
    Run-Setup
    Check "skills-manifest-disabled: leaves skills.json absent" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "skills.json"))) -and
        (Summary-HasLine "OK|antigravity skills|verified (no collisions)")
    }

    Setup-Case "skills-disable-preserves-user"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"), (Join-Path $cdPlugin "skills\a11y-debugging"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}'
    Write-Utf8 (Join-Path $cfgDir "skills.json") "{`n  `"inherits`": true,`n  `"entries`": [{`"path`": `"~/my-skills`"}],`n  `"customKey`": 42,`n  `"exclude`": [`"/.agents/skills/my-private-skill`", `"custom-glob`"]`n}`n"
    Run-Setup
    Check "skills-merge (enabled): preserves user keys/entries/excludes and appends managed excludes" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $baks = @(Get-ChildItem -LiteralPath $cfgDir -Filter "skills.json.bak.*" -ErrorAction SilentlyContinue)
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and ($baks.Count -ge 1) -and
        ($skObj.inherits -eq $true) -and ($skObj.customKey -eq 42) -and
        (@($skObj.entries).Count -eq 1) -and ($skObj.entries[0].path -ceq "~/my-skills") -and
        (($ex -join ",") -ceq "/.agents/skills/my-private-skill,custom-glob,/.agents/skills/a11y-debugging,/.agents/skills/chrome-devtools")
    }

    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":false}}}'
    Run-Setup
    Check "skills-merge (disabled): removes managed excludes and preserves user keys/entries/excludes" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and
        ($skObj.inherits -eq $true) -and ($skObj.customKey -eq 42) -and
        (@($skObj.entries).Count -eq 1) -and ($skObj.entries[0].path -ceq "~/my-skills") -and
        (($ex -join ",") -ceq "/.agents/skills/my-private-skill,custom-glob")
    }

    Setup-Case "skills-corrupt-json"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}'
    Write-Utf8 (Join-Path $cfgDir "skills.json") "{ not valid json`n"
    Run-Setup
    Check "skills-corrupt (no -Force): exit 1, ERROR row, file untouched" {
        $raw = [System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)
        ($script:CaseRc -eq 1) -and (Summary-Match '^ERROR\|antigravity skills\|') -and ($raw.Trim() -ceq "{ not valid json")
    }
    Run-Setup @("-Force")
    Check "skills-corrupt (-Force): exit 0, backup kept, valid skills.json written" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $baks = @(Get-ChildItem -LiteralPath $cfgDir -Filter "skills.json.bak.*" -ErrorAction SilentlyContinue)
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and ($baks.Count -ge 1) -and ($ex.Count -eq 1) -and ($ex[0] -ceq "/.agents/skills/chrome-devtools")
    }

    Setup-Case "skills-non-colliding-plugin"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $fooPlugin = Join-Path $cfgDir "plugins\foo-plugin"
    MkDirs @(
        (Join-Path $script:H ".aitools\skills\retired-skill"),
        (Join-Path $fooPlugin "skills\third-party-only"),
        (Join-Path $fooPlugin "skills\retired-skill")
    )
    Write-Utf8 (Join-Path $script:H ".aitools\skills\retired-skill\SKILL.md") "# retired skill`n"
    $smPath = Join-Path $script:H ".aitools\skills\.aitools-skills-manifest"
    Write-Utf8 $smPath (([System.IO.File]::ReadAllText($smPath, $Utf8)) + "retired-skill`tretired`n")
    Write-Utf8 (Join-Path $fooPlugin "plugin.json") '{"name":"foo-plugin"}'
    Write-Utf8 (Join-Path $fooPlugin "skills\third-party-only\SKILL.md") "# third party`n"
    Write-Utf8 (Join-Path $fooPlugin "skills\retired-skill\SKILL.md") "# retired`n"
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"foo-plugin":{"enabled":true}}}'
    Run-Setup
    Check "skills-non-colliding (only non-colliding + retired): exit 0, skills.json stays absent" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "skills.json"))) -and
        (Summary-HasLine "OK|antigravity skills|verified (no collisions)")
    }
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin"}'
    Write-Utf8 (Join-Path $cdPlugin "skills\chrome-devtools\SKILL.md") "# marketplace`n"
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"foo-plugin":{"enabled":true},"chrome-devtools-plugin":{"enabled":true}}}'
    Run-Setup
    Check "skills-non-colliding (mixed with colliding plugin): excludes ONLY colliding harness skill" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and ($ex.Count -eq 1) -and ($ex[0] -ceq "/.agents/skills/chrome-devtools")
    }

    Setup-Case "skills-uninstall-colliding-plugin"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin"}'
    Write-Utf8 (Join-Path $cdPlugin "skills\chrome-devtools\SKILL.md") "# marketplace`n"
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}'
    Write-Utf8 (Join-Path $cfgDir "skills.json") "{`n  `"inherits`": true,`n  `"entries`": [{`"path`": `"~/my-skills`"}],`n  `"customKey`": 7,`n  `"exclude`": [`"/.agents/skills/my-private-skill`", `"custom-glob`"]`n}`n"
    Run-Setup
    Check "skills-uninstall (before uninstall): adds colliding plugin exclude alongside user excludes" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and (($ex -join ",") -ceq "/.agents/skills/my-private-skill,custom-glob,/.agents/skills/chrome-devtools")
    }
    Remove-Item -LiteralPath $cdPlugin -Recurse -Force
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{}}'
    Run-Setup
    Check "skills-uninstall (after uninstall): removes colliding exclude and preserves user keys/excludes" {
        $skObj = ([System.IO.File]::ReadAllText((Join-Path $cfgDir "skills.json"), $Utf8)) | ConvertFrom-Json -NoEnumerate
        $ex = @($skObj.exclude)
        ($script:CaseRc -eq 0) -and
        ($skObj.inherits -eq $true) -and ($skObj.customKey -eq 7) -and
        (@($skObj.entries).Count -eq 1) -and ($skObj.entries[0].path -ceq "~/my-skills") -and
        (($ex -join ",") -ceq "/.agents/skills/my-private-skill,custom-glob")
    }

    # =========================================================================
    # 7. -DryRun test
    # =========================================================================
    Setup-Case "dryrun"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    MkDirs @((Join-Path $cfgDir "plugins\aitools"), (Join-Path $cfgDir "plugins\chrome-devtools-plugin\skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cfgDir "plugins\aitools\plugin.json") '{"name":"aitools"}'
    Write-Utf8 (Join-Path $cfgDir "plugins\chrome-devtools-plugin\plugin.json") '{"name":"chrome-devtools-plugin"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}'
    Run-Setup @("-DryRun")
    Check "dryrun: exit 0, nothing written or deleted, dry run rows emitted" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $cfgDir "plugins\aitools\plugin.json") -PathType Leaf) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "AGENTS.md"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "rules"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "skills.json"))) -and
        (Summary-HasLine "OK|antigravity agents|dry run (no files written)") -and
        (Summary-HasLine "OK|antigravity rules|dry run (no files written)") -and
        (Summary-HasLine "OK|antigravity skills|dry run (no files written)")
    }
} finally {
    if ($tmpRoot -and (Test-Path -LiteralPath $tmpRoot)) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: temp cleanup in finally block
    }
}

Write-Host ""
Write-Host "=== test-antigravity-fanout.ps1: $($script:pass) PASS, $($script:fail) FAIL ==="
if ($script:fail -gt 0) { exit 1 }
exit 0
