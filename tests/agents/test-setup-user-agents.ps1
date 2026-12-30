# test-setup-user-agents.ps1 -- isolated-HOME tests for scripts/setup-user-agents.ps1 on Windows.
#
# Covers:
#   - -Help (exit 0, usage shown, nothing created) and unknown option (exit 1, ERROR row)
#   - Absence guard: no consumer dir exists -> OK|agents skills|n/a (not installed), .agents NOT created
#   - Presence triggers for all 6 consumers: .gemini\config, .cursor, GROK_HOME/.grok,
#     CODEX_HOME/.codex, OPENCODE_CONFIG_DIR/.config\opencode, and existing .agents
#   - Full skill fan-out + idempotent rerun + STRICTLY ZERO .agents\rules or .agents\AGENTS.md
#   - Missing .aitools\skills -> OK|agents skills|n/a (no harness skills), .agents\skills NOT created
#   - Stale aitool-continue and tool-adopt retirement pruning via .aitools-skills-manifest
#   - User-created skill directory & symlink/junction preservation
#   - -DryRun preview without writes
#
# Platform targeting (plans/ci-platform-targeting.md): Windows only (native pwsh).
# macOS/Linux runs tests/agents/test-setup-user-agents.sh with bash.
#
# Usage: pwsh -NoProfile -File tests/agents/test-setup-user-agents.ps1 [-Help]

param([switch]$Help)
if ($Help) { Get-Content $PSCommandPath -TotalCount 17 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/agents/test-setup-user-agents.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$agentsScript = Join-Path $root "scripts/setup-user-agents.ps1"
$tmpRoot = New-TestTempRoot "setup-user-agents"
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

function Summary-HasLine([string]$Line) {
    $sf = Join-Path $script:C "summary"
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return $false }
    $lines = @(([System.IO.File]::ReadAllText($sf, $Utf8) -replace "`r", "") -split "`n")
    return ($lines -ccontains $Line)
}

function Out-Contains([string]$Needle) {
    $of = Join-Path $script:C "out"
    if (-not (Test-Path -LiteralPath $of -PathType Leaf)) { return $false }
    return ([System.IO.File]::ReadAllText($of, $Utf8)).Contains($Needle)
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

function Stage-HarnessSkills([string]$HomeDir) {
    $skDir = Join-Path $HomeDir ".aitools\skills"
    MkDirs @(
        (Join-Path $skDir "delegate\references"),
        (Join-Path $skDir "scratch"),
        (Join-Path $skDir "chrome-devtools")
    )
    Write-Utf8 (Join-Path $skDir "delegate\SKILL.md") "# delegate skill`n"
    Write-Utf8 (Join-Path $skDir "delegate\references\antigravity.md") "# antigravity ref`n"
    Write-Utf8 (Join-Path $skDir "scratch\SKILL.md") "# scratch skill`n"
    Write-Utf8 (Join-Path $skDir "chrome-devtools\SKILL.md") "# chrome-devtools skill`n"
    Write-Utf8 (Join-Path $skDir ".aitools-skills-manifest") "# aitools skills manifest v1`nchrome-devtools`tshared`ndelegate`tshared`nscratch`tshared`n"
}

function Run-Setup([string[]]$ExtraArgs = @(), [hashtable]$ExtraEnv = @{}) {
    Write-Utf8 (Join-Path $script:C "summary") ""
    $envs = @{
        HOME = $script:H
        USERPROFILE = $script:H
        AITOOLS_LOG_DIR = (Join-Path $script:C "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $script:C "summary")
        AITOOLS_FORCE = $null
        AITOOLS_DRY_RUN = $null
        AITOOLS_ANTIGRAVITY_CONFIG_DIR = $null
        GROK_HOME = $null
        CODEX_HOME = $null
        OPENCODE_CONFIG_DIR = $null
    }
    foreach ($k in $ExtraEnv.Keys) { $envs[$k] = $ExtraEnv[$k] }
    $argv = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $agentsScript) + $ExtraArgs
    $script:CaseRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList $argv -Environment $envs -OutFile (Join-Path $script:C "out")
}

try {
    # =========================================================================
    # 1. -Help and bad argument
    # =========================================================================
    Setup-Case "help-and-args"
    Run-Setup @("-Help")
    Check "help: exit 0, usage shown, .agents NOT created" {
        ($script:CaseRc -eq 0) -and
        (Out-Contains "Usage: setup-user-agents.ps1") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents")))
    }

    Run-Setup @("--bogus-flag")
    Check "bad arg: exit 1 and ERROR row" {
        ($script:CaseRc -eq 1) -and
        (Summary-HasLine "ERROR|agents skills|bad arguments|unknown option: --bogus-flag (see -Help)")
    }

    # =========================================================================
    # 2. Absence guard
    # =========================================================================
    Setup-Case "absence"
    Stage-HarnessSkills $script:H
    Run-Setup
    Check "absence: exit 0, OK n/a (not installed), .agents NOT created" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|agents skills|n/a (not installed)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents")))
    }

    # =========================================================================
    # 3. Presence triggers for all 6 consumers
    # =========================================================================
    foreach ($consumer in @("gemini-config", "cursor", "grok", "codex", "opencode", "agents-dir")) {
        Setup-Case "trigger-$consumer"
        Stage-HarnessSkills $script:H
        switch ($consumer) {
            "gemini-config" { MkDirs @((Join-Path $script:H ".gemini\config")) }
            "cursor"        { MkDirs @((Join-Path $script:H ".cursor")) }
            "grok"          { MkDirs @((Join-Path $script:H ".grok")) }
            "codex"         { MkDirs @((Join-Path $script:H ".codex")) }
            "opencode"      { MkDirs @((Join-Path $script:H ".config\opencode")) }
            "agents-dir"    { MkDirs @((Join-Path $script:H ".agents")) }
        }
        Run-Setup
        $agRoot = Join-Path $script:H ".agents"
        Check "trigger ($consumer): exit 0, skills fanned out, zero rules/ or AGENTS.md" {
            ($script:CaseRc -eq 0) -and
            (Test-Path -LiteralPath (Join-Path $agRoot "skills\delegate\SKILL.md") -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $agRoot "skills\delegate\references\antigravity.md") -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $agRoot "skills\scratch\SKILL.md") -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $agRoot "skills\chrome-devtools\SKILL.md") -PathType Leaf) -and
            (-not (Test-Path -LiteralPath (Join-Path $agRoot "rules"))) -and
            (-not (Test-Path -LiteralPath (Join-Path $agRoot "AGENTS.md")))
        }
    }

    Setup-Case "trigger-env-codex"
    Stage-HarnessSkills $script:H
    $customCodex = Join-Path $script:C "custom-codex"
    MkDirs @($customCodex)
    Run-Setup @() @{ CODEX_HOME = $customCodex }
    Check "trigger (CODEX_HOME override): exit 0 and fans out skills" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".agents\skills\delegate\SKILL.md") -PathType Leaf) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents\rules"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents\AGENTS.md")))
    }

    # =========================================================================
    # 4. Full fan-out, rerun, missing harness skills
    # =========================================================================
    Setup-Case "fanout-and-rerun"
    Stage-HarnessSkills $script:H
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Check "fanout: exit 0, 4 added, zero rules/ or AGENTS.md" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|agents skills|4 added") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents\rules"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents\AGENTS.md")))
    }
    Run-Setup
    Check "rerun: exit 0 and 4 verified" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|agents skills|4 verified")
    }

    Setup-Case "missing-harness-skills"
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup
    Check "missing harness skills: exit 0, OK n/a (no harness skills), .agents\skills NOT created" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|agents skills|n/a (no harness skills)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents\skills")))
    }

    # =========================================================================
    # 5. Stale aitool-continue & tool-adopt retirement pruning
    # =========================================================================
    Setup-Case "retire-stale"
    Stage-HarnessSkills $script:H
    MkDirs @(
        (Join-Path $script:H ".gemini\config"),
        (Join-Path $script:H ".aitools\skills\aitool-continue.bak.2026-12-29T000000Z"),
        (Join-Path $script:H ".aitools\skills\tool-adopt.bak.2026-12-29T000000Z"),
        (Join-Path $script:H ".agents\skills\aitool-continue"),
        (Join-Path $script:H ".agents\skills\tool-adopt")
    )
    Write-Utf8 (Join-Path $script:H ".aitools\skills\aitool-continue.bak.2026-12-29T000000Z\SKILL.md") "# retired aitool-continue`n"
    Write-Utf8 (Join-Path $script:H ".aitools\skills\tool-adopt.bak.2026-12-29T000000Z\SKILL.md") "# retired tool-adopt`n"
    Write-Utf8 (Join-Path $script:H ".agents\skills\aitool-continue\SKILL.md") "# retired aitool-continue`n"
    Write-Utf8 (Join-Path $script:H ".agents\skills\tool-adopt\SKILL.md") "# retired tool-adopt`n"
    Write-Utf8 (Join-Path $script:H ".aitools\skills\.aitools-skills-manifest") "# aitools skills manifest v1`naitool-continue`tretired`nchrome-devtools`tshared`ndelegate`tshared`nscratch`tshared`ntool-adopt`tretired`n"

    Run-Setup
    Check "retire stale: exit 0, aitool-continue and tool-adopt backed up outside skills/ and removed" {
        $agDir = Join-Path $script:H ".agents"
        $bakAc = @([System.IO.Directory]::GetDirectories($agDir, "skills.bak.*") | Where-Object { Test-Path -LiteralPath (Join-Path $_ "aitool-continue") -PathType Container })
        $bakTa = @([System.IO.Directory]::GetDirectories($agDir, "skills.bak.*") | Where-Object { Test-Path -LiteralPath (Join-Path $_ "tool-adopt") -PathType Container })
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $agDir "skills\aitool-continue"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $agDir "skills\tool-adopt"))) -and
        ($bakAc.Count -ge 1) -and ($bakTa.Count -ge 1)
    }

    # =========================================================================
    # 6. User-created skill directory & junction preservation
    # =========================================================================
    Setup-Case "user-preserve"
    Stage-HarnessSkills $script:H
    $extDir = Join-Path $script:C "external-skill"
    MkDirs @((Join-Path $script:H ".cursor"), (Join-Path $script:H ".agents\skills\my-custom-skill"), $extDir)
    Write-Utf8 (Join-Path $script:H ".agents\skills\my-custom-skill\SKILL.md") "# my custom skill`n"
    Write-Utf8 (Join-Path $extDir "SKILL.md") "# linked skill`n"
    $linkPath = Join-Path $script:H ".agents\skills\my-linked-skill"
    New-Item -ItemType Junction -Path $linkPath -Target $extDir | Out-Null

    Run-Setup
    Check "user preserve: exit 0, custom skill and junction preserved intact" {
        $custom = [System.IO.File]::ReadAllText((Join-Path $script:H ".agents\skills\my-custom-skill\SKILL.md"), $Utf8)
        $linked = [System.IO.File]::ReadAllText((Join-Path $linkPath "SKILL.md"), $Utf8)
        $linkItem = Get-Item -LiteralPath $linkPath -Force
        ($script:CaseRc -eq 0) -and
        ($custom.Trim() -ceq "# my custom skill") -and
        ([bool]$linkItem.LinkType) -and
        ($linked.Trim() -ceq "# linked skill")
    }

    # =========================================================================
    # 7. -DryRun preview without writes
    # =========================================================================
    Setup-Case "dryrun"
    Stage-HarnessSkills $script:H
    MkDirs @((Join-Path $script:H ".gemini\config"))
    Run-Setup @("-DryRun")
    Check "dryrun: exit 0, .agents NOT created, dry run summary row" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".agents"))) -and
        (Summary-HasLine "OK|agents skills|dry run (no files written)")
    }
} finally {
    if ($tmpRoot -and (Test-Path -LiteralPath $tmpRoot)) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: temp cleanup in finally block
    }
}

Write-Host ""
Write-Host "=== test-setup-user-agents.ps1: $($script:pass) PASS, $($script:fail) FAIL ==="
if ($script:fail -gt 0) { exit 1 }
exit 0
