# test-antigravity-plugin.ps1 -- isolated-HOME tests for shared/antigravity/,
# scripts/setup-user-antigravity.ps1, and aitools-lib.ps1 dynamic 3-state skill
# collision guard on Windows.
#
# Covers:
#   - shared/antigravity/plugin.json schema & rules/aitools-bootstrap.md (<2048 B,
#     trigger: always_on, tool-ops-antigravity.md pointer, no /Users/ path)
#   - Absence guard: ~/.gemini/config absent -> OK n/a (not installed), dir NOT created
#   - Fresh presence deploy + idempotent re-run (aitools excluded from self-collision,
#     config.json & mcp_config.json untouched byte-for-byte, no hooks.json)
#   - Dynamic 3-state enabled-plugin skill collision guard (explicit enabled=true,
#     omitted enabled default-true, omitted enabled + plugin.json disabled=true,
#     explicit enabled=false, plus stale copy cleanup & user-modified preservation)
#   - Version-lag informational notice (enabled chrome-devtools-plugin 1.14.0 vs 1.16.0)
#   - -DryRun preview without writes
#
# Platform targeting (plans/ci-platform-targeting.md): Windows only (native pwsh).
# macOS/Linux runs tests/antigravity/test-antigravity-plugin.sh with bash.
#
# Usage: pwsh -NoProfile -File tests/antigravity/test-antigravity-plugin.ps1 [-Help]

param([switch]$Help)
if ($Help) { Get-Content $PSCommandPath -TotalCount 20 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/antigravity/test-antigravity-plugin.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$agScript = Join-Path $root "scripts/setup-user-antigravity.ps1"
$tmpRoot = New-TestTempRoot "antigravity-plugin"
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
                (([System.IO.File]::ReadAllText($of, $Utf8) -replace "`r", "") -split "`n") | Select-Object -Last 20 | ForEach-Object { Write-Host "      | $_" }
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
    $agyDir = Join-Path $HomeDir ".aitools\antigravity"
    $skDir = Join-Path $HomeDir ".aitools\skills"
    MkDirs @(
        (Join-Path $agyDir "rules"),
        (Join-Path $skDir "chrome-devtools"),
        (Join-Path $skDir "a11y-debugging\references"),
        (Join-Path $skDir "chrome-devtools-aitools"),
        (Join-Path $skDir "delegate"),
        (Join-Path $skDir "scratch")
    )
    Copy-Item -LiteralPath (Join-Path $root "shared\antigravity\plugin.json") -Destination (Join-Path $agyDir "plugin.json")
    Copy-Item -LiteralPath (Join-Path $root "shared\antigravity\rules\aitools-bootstrap.md") -Destination (Join-Path $agyDir "rules\aitools-bootstrap.md")
    Write-Utf8 (Join-Path $skDir "chrome-devtools\SKILL.md") "# chrome-devtools v1.16.0`n"
    Write-Utf8 (Join-Path $skDir "a11y-debugging\SKILL.md") "# a11y-debugging v1.16.0`n"
    Write-Utf8 (Join-Path $skDir "a11y-debugging\references\a11y-snippets.md") "# snippets`n"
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
    # 1. Payload schema & size validation
    # =========================================================================
    $pjPath = Join-Path $root "shared\antigravity\plugin.json"
    $brPath = Join-Path $root "shared\antigravity\rules\aitools-bootstrap.md"
    Check "payload: plugin.json and aitools-bootstrap.md exist" { (Test-Path -LiteralPath $pjPath -PathType Leaf) -and (Test-Path -LiteralPath $brPath -PathType Leaf) }
    Check "payload: plugin.json schema valid" {
        $pj = [System.IO.File]::ReadAllText($pjPath, $Utf8) | ConvertFrom-Json -NoEnumerate
        $props = @($pj.PSObject.Properties.Name)
        ($pj.name -ceq "aitools") -and
        ($pj.displayName -is [string] -and $pj.displayName.Trim().Length -gt 0) -and
        ($pj.version -cmatch '^\d+\.\d+\.\d+$') -and
        ($pj.description -is [string] -and $pj.description.Length -gt 0 -and $pj.description.Length -le 160) -and
        ($props -ccontains "author") -and ($props -ccontains "repository") -and ($props -ccontains "license") -and
        ($props -cnotcontains "skills") -and ($props -cnotcontains "mcpServers")
    }
    Check "payload: aitools-bootstrap.md < 2048 B, trigger: always_on, portable" {
        $len = (Get-Item -LiteralPath $brPath).Length
        $txt = [System.IO.File]::ReadAllText($brPath, $Utf8)
        ($len -lt 2048) -and
        ($txt -cmatch '\A---\r?\ntrigger: always_on\r?\n---\r?\n') -and
        $txt.Contains('~/.aitools/reference/tool-ops-antigravity.md') -and
        (-not $txt.Contains('/Users/')) -and
        $txt.Contains('Read IN FULL') -and
        $txt.Contains('Follow Every Loaded Instruction')
    }

    # =========================================================================
    # 2. Absence guard
    # =========================================================================
    Setup-Case "absence"
    Stage-Harness $script:H
    Run-Setup
    Check "absence: exit 0" { $script:CaseRc -eq 0 }
    Check "absence: summary reports OK antigravity n/a (not installed)" { Summary-HasLine "OK|antigravity|n/a (not installed)" }
    Check "absence: .gemini\config was NOT created" { -not (Test-Path -LiteralPath (Join-Path $script:H ".gemini")) }

    # =========================================================================
    # 3. Fresh presence deploy + idempotent re-run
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
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Check "fresh: exit 0" { $script:CaseRc -eq 0 }
    Check "fresh: plugin.json and rules/aitools-bootstrap.md deployed" {
        (Test-Path -LiteralPath (Join-Path $pDir "plugin.json") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "rules\aitools-bootstrap.md") -PathType Leaf)
    }
    Check "fresh: all skills deployed including chrome-devtools and chrome-devtools-aitools" {
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\a11y-debugging\references\a11y-snippets.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools-aitools\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\delegate\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\scratch\SKILL.md") -PathType Leaf)
    }
    Check "fresh: config.json untouched byte-for-byte" { Same-Bytes (Join-Path $script:C "config.json.orig") (Join-Path $cfgDir "config.json") }
    Check "fresh: mcp_config.json untouched byte-for-byte" { Same-Bytes (Join-Path $script:C "mcp_config.json.orig") (Join-Path $cfgDir "mcp_config.json") }
    Check "fresh: plugin hooks.json absent" { -not (Test-Path -LiteralPath (Join-Path $pDir "hooks.json")) }
    Check "fresh: summary has OK antigravity plugin (2 added)" { Summary-HasLine "OK|antigravity plugin|2 added" }

    Run-Setup
    Check "rerun: exit 0 and 2 verified + 6 verified (not self-skipped)" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|antigravity plugin|2 verified") -and
        (Summary-HasLine "OK|antigravity skills|6 verified")
    }
    Check "rerun: config.json still untouched" { Same-Bytes (Join-Path $script:C "config.json.orig") (Join-Path $cfgDir "config.json") }

    # =========================================================================
    # 4. Dynamic 3-state enabled-plugin collision guard
    # =========================================================================
    # 4a. Explicit enabled: true + version-lag notice
    Setup-Case "guard-explicit-true"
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
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Check "guard-explicit-true: exit 0" { $script:CaseRc -eq 0 }
    Check "guard-explicit-true: skips overlapping chrome-devtools and a11y-debugging" {
        (-not (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $pDir "skills\a11y-debugging")))
    }
    Check "guard-explicit-true: still deploys chrome-devtools-aitools, delegate, scratch" {
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools-aitools\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\delegate\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\scratch\SKILL.md") -PathType Leaf)
    }
    Check "guard-explicit-true: DETAIL rows report plugin ownership" {
        (Summary-HasLine "DETAIL|antigravity skills|chrome-devtools: owned by plugin chrome-devtools-plugin") -and
        (Summary-HasLine "DETAIL|antigravity skills|a11y-debugging: owned by plugin chrome-devtools-plugin")
    }
    Check "guard-explicit-true: config.json untouched" { Same-Bytes (Join-Path $script:C "config.json.orig") (Join-Path $cfgDir "config.json") }
    Check "guard-explicit-true: logs informational version-lag notice (1.14.0 vs 1.16.0) without WARN/ERROR" {
        (Log-Contains "v1.14.0") -and (Log-Contains "v1.16.0") -and
        (-not (Summary-Contains "WARN|")) -and (-not (Summary-Contains "ERROR|"))
    }

    # 4b. Omitted enabled key (defaults to enabled)
    Setup-Case "guard-omitted-enabled"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"), (Join-Path $cdPlugin "skills\a11y-debugging"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin","version":"1.16.0"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"installedFrom":{"marketplace":"official"}}}}'

    Run-Setup
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Check "guard-omitted-enabled: skips overlapping skills and deploys companion" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $pDir "skills\a11y-debugging"))) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools-aitools\SKILL.md") -PathType Leaf)
    }

    # 4c. Omitted enabled key + plugin.json disabled: true
    Setup-Case "guard-manifest-disabled"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin","disabled":true,"version":"1.14.0"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{}}'

    Run-Setup
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Check "guard-manifest-disabled: deploys chrome-devtools when manifest disabled:true" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools-aitools\SKILL.md") -PathType Leaf)
    }

    # 4d. Explicit enabled: false
    Setup-Case "guard-explicit-false"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"), (Join-Path $cdPlugin "skills\a11y-debugging"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin","version":"1.14.0"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":false}}}'

    Run-Setup
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Check "guard-explicit-false: deploys our v1.16.0 chrome-devtools when plugin disabled" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\a11y-debugging\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools-aitools\SKILL.md") -PathType Leaf)
    }

    # 4e. Stale copy cleanup when chrome-devtools-plugin is later enabled
    Setup-Case "guard-stale-cleanup"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    $cdPlugin = Join-Path $cfgDir "plugins\chrome-devtools-plugin"
    MkDirs @((Join-Path $cdPlugin "skills\chrome-devtools"), (Join-Path $cdPlugin "skills\a11y-debugging"))
    Write-Utf8 (Join-Path $cdPlugin "plugin.json") '{"name":"chrome-devtools-plugin"}'
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":false}}}'
    Run-Setup
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Write-Utf8 (Join-Path $pDir "skills\a11y-debugging\SKILL.md") "# my custom a11y edit`n"
    Write-Utf8 (Join-Path $cfgDir "config.json") '{"plugins":{"chrome-devtools-plugin":{"enabled":true}}}'
    Run-Setup
    Check "guard-stale-cleanup: untouched chrome-devtools backed up and removed, user-modified a11y kept with WARN" {
        $bakDirs = @([System.IO.Directory]::GetDirectories($pDir, "skills.bak.*") | Where-Object { Test-Path -LiteralPath (Join-Path $_ "chrome-devtools") -PathType Container })
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $pDir "skills\chrome-devtools"))) -and
        ($bakDirs.Count -ge 1) -and
        (Test-Path -LiteralPath (Join-Path $pDir "skills\a11y-debugging\SKILL.md") -PathType Leaf) -and
        (Summary-Contains "WARN|antigravity skills|Kept a11y-debugging:")
    }

    # =========================================================================
    # 4f. plugin.json deploys read-only (-NoReview): removed keys dropped,
    #     backup kept, read-only logged, zero warnings (Incident #185)
    # =========================================================================
    Setup-Case "plugin-json-readonly"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    MkDirs @($cfgDir)
    Run-Setup
    $pDir = Join-Path $cfgDir "plugins\aitools"
    Write-Utf8 (Join-Path $pDir "plugin.json") '{"name":"aitools","version":"0.0.1","deprecated":true}'
    Write-Utf8 (Join-Path $script:C "logs\deploy.log") ""
    Run-Setup
    Check "plugin-json-readonly: exit 0, source wins verbatim (deprecated key gone), backup kept, read-only logged, zero warnings" {
        $pjText = [System.IO.File]::ReadAllText((Join-Path $pDir "plugin.json"), $Utf8)
        $baks = @(Get-ChildItem -LiteralPath $pDir -Filter "plugin.json.bak.*" -ErrorAction SilentlyContinue)
        ($script:CaseRc -eq 0) -and
        (-not $pjText.Contains('"deprecated"')) -and
        (Same-Bytes (Join-Path $root "shared\antigravity\plugin.json") (Join-Path $pDir "plugin.json")) -and
        ($baks.Count -ge 1) -and
        (Log-Contains "read-only copy: source wins, backup kept") -and
        (-not (Summary-Contains "WARN|"))
    }

    # =========================================================================
    # 5. -DryRun test
    # =========================================================================
    Setup-Case "dryrun"
    Stage-Harness $script:H
    $cfgDir = Join-Path $script:H ".gemini\config"
    MkDirs @($cfgDir)
    Run-Setup @("-DryRun")
    Check "dryrun: exit 0, nothing written, dry run rows recorded" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $cfgDir "plugins\aitools"))) -and
        (Summary-HasLine "OK|antigravity plugin|dry run (no files written)") -and
        (Summary-HasLine "OK|antigravity skills|dry run (no files written)")
    }
} finally {
    if ($tmpRoot -and (Test-Path -LiteralPath $tmpRoot)) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: temp cleanup in finally block
    }
}

Write-Host ""
Write-Host "=== test-antigravity-plugin.ps1: $($script:pass) PASS, $($script:fail) FAIL ==="
if ($script:fail -gt 0) { exit 1 }
exit 0
