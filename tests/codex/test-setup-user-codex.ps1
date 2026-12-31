# test-setup-user-codex.ps1 -- isolated-HOME tests for scripts/setup-user-codex.ps1
# and Get-CodexConfigDir / Test-CodexInstalled library helpers on Windows.
#
# Intent:
#   Purpose: Verify scripts/setup-user-codex.ps1 presence guarding, inlined
#     %USERPROFILE%\.codex\AGENTS.md assembly with .aitools-rules-manifest
#     retirement and 65,536-byte cap enforcement + rollback, AGENTS.override.md
#     warning, config.toml merge via Invoke-TomlConfigMerge (preserving
#     [hooks.state] and user settings), strict prohibition on creating
#     .codex\skills\ or .codex\rules\, dry-run, help, idempotent reruns,
#     library helpers, and zero-BOM CRLF compliance.
#   Scope: Isolated Windows unit tests for scripts/setup-user-codex.ps1 and
#     Get-CodexConfigDir / Test-CodexInstalled in scripts/aitools-lib.ps1 (zero
#     real-HOME mutations, sanitized PATH). POSIX tests live in
#     tests/codex/test-setup-user-codex.sh.
#   Audience: Contributors, Windows CI (pwsh 7), and reviewers verifying
#     OpenAI Codex user-scope fan-out.
#
# Platform: Windows only (native pwsh; macOS/Linux runs
# tests/codex/test-setup-user-codex.sh with bash).
# Usage: pwsh -NoProfile -File tests/codex/test-setup-user-codex.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content -LiteralPath $PSCommandPath)) {
        if ($l -notmatch '^#') { break }
        $l -replace '^# ?', ''
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/codex/test-setup-user-codex.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests\lib\platform-lib.ps1")
$codexScript = Join-Path $root "scripts\setup-user-codex.ps1"
$libScript = Join-Path $root "scripts\aitools-lib.ps1"
$tmpRoot = New-TestTempRoot "setup-user-codex"
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$pwshExe = (Get-Process -Id $PID).Path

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

function Summary-Match([string]$Pattern) {
    $sf = Join-Path $script:C "summary"
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return $false }
    $lines = @(([System.IO.File]::ReadAllText($sf, $Utf8) -replace "`r", "") -split "`n")
    foreach ($l in $lines) {
        if ($l -cmatch $Pattern) { return $true }
    }
    return $false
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
    $script:LocalApp = Join-Path $script:C "localappdata"
    $script:BinDir = Join-Path $script:C "bin"
    MkDirs @($script:H, $script:LocalApp, $script:BinDir, (Join-Path $script:C "logs"))
    Write-Utf8 (Join-Path $script:C "summary") ""
}

function Stage-UserAndRules([string]$HomeDir) {
    $instDir = Join-Path $HomeDir ".aitools\instructions"
    $rulesDir = Join-Path $HomeDir ".aitools\rules"
    $skillsDir = Join-Path $HomeDir ".aitools\skills\delegate"
    MkDirs @($instDir, $rulesDir, $skillsDir)
    Write-Utf8 (Join-Path $instDir "USER.md") "# Shared AI Harness Preferences`n`nPrefer simple, minimal solutions.`n"
    Write-Utf8 (Join-Path $rulesDir "delegation.md") "---`npaths:`n  - `"**/*`"`n---`n## Delegation`n`nFollow delegation rule.`n"
    Write-Utf8 (Join-Path $rulesDir "prompt-turn.md") "## Prompt Turn`n`nFollow prompt-turn checklist.`n"
    Write-Utf8 (Join-Path $rulesDir "scratch.md") "## Scratch`n`nUse session scratch.`n"
    Write-Utf8 (Join-Path $rulesDir "subagent-first.md") "## Subagent First`n`nDelegate first.`n"
    Write-Utf8 (Join-Path $rulesDir "tool-ops.md") "## Tool Ops`n`nCheck tool ops.`n"
    Write-Utf8 (Join-Path $rulesDir "web-sources.md") "## Web Sources`n`nRead web in real browser.`n"
    Write-Utf8 (Join-Path $rulesDir "retired-rule.md") "## Retired Rule`n`nShould never appear in AGENTS.md.`n"
    Write-Utf8 (Join-Path $rulesDir "delegation.md.bak.2026-01-01T000000Z") "Backup copy should be ignored.`n"
    Write-Utf8 (Join-Path $rulesDir "notes.txt") "Non-markdown file should be ignored.`n"
    $manifest = @(
        "# aitools rules manifest v1",
        "delegation.md`tshared",
        "prompt-turn.md`tshared",
        "retired-rule.md`tretired",
        "scratch.md`tshared",
        "subagent-first.md`tshared",
        "tool-ops.md`tshared",
        "web-sources.md`tshared"
    ) -join "`n"
    Write-Utf8 (Join-Path $rulesDir ".aitools-rules-manifest") ($manifest + "`n")
    Write-Utf8 (Join-Path $skillsDir "SKILL.md") "# delegate skill`n"
}

function Run-CodexScript {
    param(
        [string[]]$ScriptArgs = @(),
        [hashtable]$ExtraEnv = @{}
    )
    Write-Utf8 (Join-Path $script:C "summary") ""
    # Minimal PATH (pwsh dir + case bin + System32) so host codex never leaks in
    $pwshDir = Split-Path -Parent $pwshExe
    $sys32 = Join-Path $env:SystemRoot "System32"
    $cleanPath = "$($script:BinDir);$pwshDir;$sys32"
    $envMap = @{
        HOME = $script:H
        USERPROFILE = $script:H
        LOCALAPPDATA = $script:LocalApp
        PATH = $cleanPath
        AITOOLS_LOG_DIR = (Join-Path $script:C "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $script:C "summary")
        AITOOLS_FORCE = $null
        AITOOLS_DRY_RUN = $null
        AITOOLS_USER_REPO_PATH = $null
        AITOOLS_PROFILE_FILE = $null
        AITOOLS_PROFILE_PS1 = $null
        CODEX_HOME = $null
        AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES = $null
    }
    foreach ($k in $ExtraEnv.Keys) { $envMap[$k] = $ExtraEnv[$k] }
    $argList = @("-NoProfile", "-NonInteractive", "-File", $codexScript) + $ScriptArgs
    $script:CaseRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList $argList -Environment $envMap -OutFile (Join-Path $script:C "out")
}

try {
    # =========================================================================
    # 0. Library helpers: Get-CodexConfigDir & Test-CodexInstalled
    # =========================================================================
    Setup-Case "lib-helpers"
    $driver = Join-Path $script:C "driver.ps1"
    $pwshDir = Split-Path -Parent $pwshExe
    $sys32 = Join-Path $env:SystemRoot "System32"
    $cleanPath = "$($script:BinDir);$pwshDir;$sys32"

    Write-Utf8 $driver @"
. "$libScript"
Write-Output ("DEFAULT=" + (Get-CodexConfigDir))
Write-Output ("INSTALLED_ABSENT=" + (Test-CodexInstalled))
`$env:CODEX_HOME = "$($script:C)\custom-codex\"
Write-Output ("OVERRIDE=" + (Get-CodexConfigDir))
`$env:CODEX_HOME = ""
[void][IO.Directory]::CreateDirectory("$($script:H)\.codex")
Write-Output ("INSTALLED_DIR=" + (Test-CodexInstalled))
[IO.Directory]::Delete("$($script:H)\.codex", `$true)
`$exe = "$($script:LocalApp)\Programs\OpenAI\Codex\bin\codex.exe"
[void][IO.Directory]::CreateDirectory((Split-Path -Parent `$exe))
[IO.File]::WriteAllText(`$exe, "stub")
Write-Output ("INSTALLED_EXE=" + (Test-CodexInstalled))
"@
    $libEnv = @{
        HOME = $script:H
        USERPROFILE = $script:H
        LOCALAPPDATA = $script:LocalApp
        PATH = $cleanPath
        CODEX_HOME = $null
        AITOOLS_LOG_DIR = (Join-Path $script:C "logs")
    }
    $libRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-NonInteractive", "-File", $driver) -Environment $libEnv -OutFile (Join-Path $script:C "out")
    $libOut = [IO.File]::ReadAllText((Join-Path $script:C "out"), $Utf8)
    Check "lib: Get-CodexConfigDir default + CODEX_HOME override + Test-CodexInstalled states" {
        ($libRc -eq 0) -and
        $libOut.Contains("DEFAULT=$(Join-Path $script:H '.codex')") -and
        $libOut.Contains("INSTALLED_ABSENT=False") -and
        $libOut.Contains("OVERRIDE=$(Join-Path $script:C 'custom-codex')") -and
        $libOut.Contains("INSTALLED_DIR=True") -and
        $libOut.Contains("INSTALLED_EXE=True")
    }

    # =========================================================================
    # 1. -Help and bad argument
    # =========================================================================
    Setup-Case "help-and-args"
    Run-CodexScript -ScriptArgs @("-Help")
    Check "help -Help: exit 0, prints Usage, .codex NOT created, no summary rows" {
        ($script:CaseRc -eq 0) -and
        (Out-Contains "Usage: setup-user-codex.ps1") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex"))) -and
        ((Get-Item -LiteralPath (Join-Path $script:C "summary")).Length -eq 0)
    }

    Run-CodexScript -ScriptArgs @("bogus-arg")
    Check "bad arg: exit 1, ERROR row under codex, .codex NOT created" {
        ($script:CaseRc -eq 1) -and
        (Summary-HasLine "ERROR|codex|bad arguments|unknown option: bogus-arg (see -Help)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex")))
    }

    # =========================================================================
    # 2. Presence guard: absent, PATH bin, standalone exe, CODEX_HOME, blocked dir
    # =========================================================================
    Setup-Case "absent"
    Stage-UserAndRules $script:H
    Run-CodexScript
    Check "absent: exit 0, OK|codex|n/a (not installed), .codex NOT created" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex|n/a (not installed)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex")))
    }

    Setup-Case "present-via-path-bin"
    Stage-UserAndRules $script:H
    Write-Utf8 (Join-Path $script:BinDir "codex.cmd") "@echo off`r`necho codex-cli 0.180.0`r`n"
    Run-CodexScript
    Check "present via PATH binary: creates .codex and deploys AGENTS.md + config.toml" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex") -PathType Container) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex\AGENTS.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex\config.toml") -PathType Leaf) -and
        (Summary-HasLine "OK|codex agents|1 added") -and
        (Summary-HasLine "OK|codex config|created")
    }

    Setup-Case "present-via-standalone-exe"
    Stage-UserAndRules $script:H
    Write-Utf8 (Join-Path $script:LocalApp "Programs\OpenAI\Codex\bin\codex.exe") "stub"
    Run-CodexScript
    Check "present via standalone codex.exe: creates .codex and deploys AGENTS.md + config.toml" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex\AGENTS.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex\config.toml") -PathType Leaf)
    }

    Setup-Case "present-via-codex-home"
    Stage-UserAndRules $script:H
    $customCodex = Join-Path $script:C "custom-codex"
    MkDirs @($customCodex)
    Run-CodexScript -ExtraEnv @{ CODEX_HOME = $customCodex }
    Check "present via CODEX_HOME: deploys into CODEX_HOME and does NOT create .codex" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $customCodex "AGENTS.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $customCodex "config.toml") -PathType Leaf) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex")))
    }

    Setup-Case "config-dir-blocked-by-file"
    Stage-UserAndRules $script:H
    Write-Utf8 (Join-Path $script:BinDir "codex.cmd") "@echo off`r`necho codex-cli 0.180.0`r`n"
    Write-Utf8 (Join-Path $script:H ".codex") "not a dir`n"
    Run-CodexScript
    Check "blocked config dir (regular file): exit 1, ERROR|codex|cannot create config dir" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|codex\|cannot create config dir\|')
    }

    # =========================================================================
    # 3. Full AGENTS.md assembly, manifest retirement, frontmatter strip, order, idempotency
    # =========================================================================
    Setup-Case "full-deploy"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    Run-CodexScript
    Check "full deploy: exit 0, OK codex agents + OK codex config, zero WARN/ERROR" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex agents|1 added") -and
        (Summary-HasLine "OK|codex config|created") -and
        (-not (Summary-Match '^(WARN|ERROR)\|'))
    }

    $agentsPath = Join-Path $script:H ".codex\AGENTS.md"
    $agentsText = [IO.File]::ReadAllText($agentsPath, $Utf8)
    $agentsBytes = [IO.File]::ReadAllBytes($agentsPath).Length
    Check "AGENTS.md: includes USER.md and all 6 active rules in sorted order" {
        $need = @(
            "Prefer simple, minimal solutions.",
            "<!-- rule: delegation.md -->",
            "Follow delegation rule.",
            "<!-- rule: prompt-turn.md -->",
            "Follow prompt-turn checklist.",
            "<!-- rule: scratch.md -->",
            "Use session scratch.",
            "<!-- rule: subagent-first.md -->",
            "Delegate first.",
            "<!-- rule: tool-ops.md -->",
            "Check tool ops.",
            "<!-- rule: web-sources.md -->",
            "Read web in real browser."
        )
        $ok = ($agentsBytes -gt 0 -and $agentsBytes -le 65536)
        $pos = -1
        foreach ($s in $need) {
            $idx = $agentsText.IndexOf($s, [StringComparison]::Ordinal)
            if ($idx -lt 0 -or $idx -le $pos) { $ok = $false; break }
            $pos = $idx
        }
        $ok
    }

    Check "AGENTS.md: excludes retired rule, backups, non-.md, and stripped YAML frontmatter" {
        (-not $agentsText.Contains("Should never appear in AGENTS.md.")) -and
        (-not $agentsText.Contains("retired-rule.md")) -and
        (-not $agentsText.Contains("Backup copy should be ignored.")) -and
        (-not $agentsText.Contains("Non-markdown file should be ignored.")) -and
        (-not $agentsText.Contains("paths:"))
    }

    $cfgPath = Join-Path $script:H ".codex\config.toml"
    $cfgText = [IO.File]::ReadAllText($cfgPath, $Utf8) -replace "`r", ""
    Check "config.toml (no dotprofile): sets project_doc_max_bytes = 65536 and [features] multi_agent = true" {
        ($cfgText -cmatch '(?m)^project_doc_max_bytes\s*=\s*65536\s*$') -and
        ($cfgText -cmatch '(?m)^\[features\]\s*$') -and
        ($cfgText -cmatch '(?m)^multi_agent\s*=\s*true\s*$')
    }

    Check "Review Focus #2: NEVER creates .codex\skills\ or .codex\rules\" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\skills"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\rules")))
    }

    # Idempotent rerun
    $agentsSnap = [IO.File]::ReadAllBytes($agentsPath)
    $cfgSnap = [IO.File]::ReadAllBytes($cfgPath)
    Run-CodexScript
    Check "idempotent rerun: exit 0, OK verified for both, zero WARN/ERROR, files byte-identical" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex agents|1 verified") -and
        (Summary-HasLine "OK|codex config|verified") -and
        (-not (Summary-Match '^(WARN|ERROR)\|')) -and
        ([Linq.Enumerable]::SequenceEqual($agentsSnap, [IO.File]::ReadAllBytes($agentsPath))) -and
        ([Linq.Enumerable]::SequenceEqual($cfgSnap, [IO.File]::ReadAllBytes($cfgPath)))
    }

    # =========================================================================
    # 4. Review Focus #2: preserve existing .codex\skills\.system\ and .codex\rules\*.rules
    # =========================================================================
    Setup-Case "review-focus-2-preserve"
    Stage-UserAndRules $script:H
    Write-Utf8 (Join-Path $script:H ".codex\skills\.system\builtin.md") "openai-system-skill`n"
    Write-Utf8 (Join-Path $script:H ".codex\rules\user.rules") "prefix_rule(pattern=[`"git`"], decision=`"allow`")`n"
    Run-CodexScript
    Check "Review Focus #2 preserve: .codex\skills\.system untouched, no harness skills added" {
        ($script:CaseRc -eq 0) -and
        (([IO.File]::ReadAllText((Join-Path $script:H ".codex\skills\.system\builtin.md"), $Utf8)).Trim() -ceq "openai-system-skill") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\skills\delegate")))
    }
    Check "Review Focus #2 preserve: .codex\rules\user.rules untouched, zero .md written there" {
        ($script:CaseRc -eq 0) -and
        (([IO.File]::ReadAllText((Join-Path $script:H ".codex\rules\user.rules"), $Utf8)).Contains("prefix_rule")) -and
        (@(Get-ChildItem -LiteralPath (Join-Path $script:H ".codex\rules") -Filter "*.md" -ErrorAction SilentlyContinue).Count -eq 0)
    }

    # =========================================================================
    # 5. Missing staged instructions & rules
    # =========================================================================
    Setup-Case "no-staged-instructions"
    MkDirs @((Join-Path $script:H ".codex"))
    Run-CodexScript
    Check "no staged instructions/rules: AGENTS.md skipped n/a, config.toml still created" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex agents|n/a (no staged instructions)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\AGENTS.md"))) -and
        (Summary-HasLine "OK|codex config|created") -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex\config.toml") -PathType Leaf)
    }

    # =========================================================================
    # 6. Byte cap: exact 65,536 B PASS, 65,537 B REJECT, post-write ROLLBACK
    # =========================================================================
    Setup-Case "byte-cap-exact"
    MkDirs @((Join-Path $script:H ".codex"), (Join-Path $script:H ".aitools\instructions"))
    $hdr = "<!-- aitools-generated: setup-user-codex (managed file -- edit ~/.aitools sources, not this file) -->`n`n"
    $exactNeed = 65536 - $Utf8.GetByteCount($hdr) - 1
    Write-Utf8 (Join-Path $script:H ".aitools\instructions\USER.md") (([string]::new('A', $exactNeed)) + "`n")
    Run-CodexScript
    Check "byte cap exact 65,536 B: exit 0, AGENTS.md created at exact 65536 bytes" {
        ($script:CaseRc -eq 0) -and
        (([IO.File]::ReadAllBytes((Join-Path $script:H ".codex\AGENTS.md"))).Length -eq 65536) -and
        (Summary-HasLine "OK|codex agents|1 added")
    }

    Setup-Case "byte-cap-overflow"
    MkDirs @((Join-Path $script:H ".codex"), (Join-Path $script:H ".aitools\instructions"))
    Write-Utf8 (Join-Path $script:H ".codex\AGENTS.md") "existing safe agents`n"
    $overNeed = 65537 - $Utf8.GetByteCount($hdr) - 1
    Write-Utf8 (Join-Path $script:H ".aitools\instructions\USER.md") (([string]::new('B', $overNeed)) + "`n")
    Run-CodexScript
    Check "byte cap overflow 65,537 B: exit 1, ERROR validation failed, existing AGENTS.md untouched" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|codex agents\|validation failed: AGENTS\.md\|.*65536') -and
        (([IO.File]::ReadAllText((Join-Path $script:H ".codex\AGENTS.md"), $Utf8)).Trim() -ceq "existing safe agents")
    }

    Setup-Case "byte-cap-postwrite-rollback-update"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    Write-Utf8 (Join-Path $script:H ".codex\AGENTS.md") "original prior agents`n"
    Run-CodexScript -ExtraEnv @{ AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES = "10" }
    Check "post-write rollback (update): exit 1, ERROR recorded, prior AGENTS.md restored" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|codex agents\|validation failed: AGENTS\.md\|') -and
        (([IO.File]::ReadAllText((Join-Path $script:H ".codex\AGENTS.md"), $Utf8)).Trim() -ceq "original prior agents")
    }

    Setup-Case "byte-cap-postwrite-rollback-create"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    Run-CodexScript -ExtraEnv @{ AITOOLS_TEST_CODEX_POSTWRITE_MAX_BYTES = "10" }
    Check "post-write rollback (create): exit 1, ERROR recorded, newly created AGENTS.md removed" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|codex agents\|validation failed: AGENTS\.md\|') -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\AGENTS.md")))
    }

    # =========================================================================
    # 7. AGENTS.override.md warning (non-blocking)
    # =========================================================================
    Setup-Case "agents-override-warn"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    Write-Utf8 (Join-Path $script:H ".codex\AGENTS.override.md") "# Local override`n"
    Run-CodexScript
    Check "AGENTS.override.md: exit 0, WARN recorded, override untouched, AGENTS.md still deployed" {
        ($script:CaseRc -eq 0) -and
        (Summary-Match '^WARN\|codex agents\|.*AGENTS\.override\.md') -and
        (([IO.File]::ReadAllText((Join-Path $script:H ".codex\AGENTS.override.md"), $Utf8)).Trim() -ceq "# Local override") -and
        (Test-Path -LiteralPath (Join-Path $script:H ".codex\AGENTS.md") -PathType Leaf)
    }

    # =========================================================================
    # 8. config.toml merge: preserve [hooks.state], profile override, corrupt file
    # =========================================================================
    Setup-Case "config-preserve-and-backup"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    $origToml = @"
# Personal Codex configuration
model = "gpt-5.4"

[hooks.state]
last_session = "2026-12-30T00:00:00Z"
mode = "observe"

[mcp_servers.custom]
command = "echo"
"@
    Write-Utf8 (Join-Path $script:H ".codex\config.toml") ($origToml + "`n")
    Run-CodexScript
    $mergedToml = ([IO.File]::ReadAllText((Join-Path $script:H ".codex\config.toml"), $Utf8)) -replace "`r", ""
    $baks = @(Get-ChildItem -LiteralPath (Join-Path $script:H ".codex") -Filter "config.toml.bak.*" -ErrorAction SilentlyContinue)
    Check "config merge preserve: exit 0, updated, backup created, preserves [hooks.state], user keys & comments" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex config|updated") -and
        ($baks.Count -ge 1) -and
        ($mergedToml -cmatch '(?m)^# Personal Codex configuration$') -and
        ($mergedToml -cmatch '(?m)^model = "gpt-5\.4"$') -and
        ($mergedToml -cmatch '(?m)^project_doc_max_bytes = 65536$') -and
        ($mergedToml -cmatch '(?m)^\[hooks\.state\]$') -and
        ($mergedToml -cmatch '(?m)^last_session = "2026-12-30T00:00:00Z"$') -and
        ($mergedToml -cmatch '(?m)^\[mcp_servers\.custom\]$') -and
        ($mergedToml -cmatch '(?m)^\[features\]$') -and
        ($mergedToml -cmatch '(?m)^multi_agent = true$')
    }

    Setup-Case "config-profile-override"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"), (Join-Path $script:C "dotprofile"))
    $profJson = @"
{
  "version": 2,
  "codex": {
    "config": {
      "model": "gpt-5.4-codex",
      "features": {
        "custom_experimental": true
      }
    }
  }
}
"@
    Write-Utf8 (Join-Path $script:C "dotprofile\profile.json") ($profJson + "`n")
    Run-CodexScript -ExtraEnv @{ AITOOLS_USER_REPO_PATH = (Join-Path $script:C "dotprofile") }
    $profToml = ([IO.File]::ReadAllText((Join-Path $script:H ".codex\config.toml"), $Utf8)) -replace "`r", ""
    Check "profile.json codex.config: merges defaults + profile overrides/additions" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex config|created") -and
        ($profToml -cmatch '(?m)^model = "gpt-5\.4-codex"$') -and
        ($profToml -cmatch '(?m)^project_doc_max_bytes = 65536$') -and
        ($profToml -cmatch '(?m)^\[features\]$') -and
        ($profToml -cmatch '(?m)^multi_agent = true$') -and
        ($profToml -cmatch '(?m)^custom_experimental = true$')
    }

    Setup-Case "config-corrupt-safe-error"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    Write-Utf8 (Join-Path $script:H ".codex\config.toml") "[[[broken toml`n"
    Run-CodexScript
    Check "corrupt config.toml: exit 1, ERROR recorded, corrupt file left untouched" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|codex config\|config\.toml not merged\|') -and
        (([IO.File]::ReadAllText((Join-Path $script:H ".codex\config.toml"), $Utf8)).Trim() -ceq "[[[broken toml")
    }

    # =========================================================================
    # 9. -DryRun and AITOOLS_DRY_RUN=1
    # =========================================================================
    Setup-Case "dryrun-flag"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    Run-CodexScript -ScriptArgs @("-DryRun")
    Check "dry-run (-DryRun): exit 0, dry-run summary rows, zero files written" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|codex agents|dry run (no files written)") -and
        (Summary-HasLine "OK|codex config|dry-run: would create") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\AGENTS.md"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex\config.toml")))
    }

    Setup-Case "dryrun-env-no-dir"
    Stage-UserAndRules $script:H
    Write-Utf8 (Join-Path $script:BinDir "codex.cmd") "@echo off`r`necho codex-cli 0.180.0`r`n"
    Run-CodexScript -ExtraEnv @{ AITOOLS_DRY_RUN = "1" }
    Check "dry-run (AITOOLS_DRY_RUN=1, bin only): exit 0, does NOT create .codex" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".codex"))) -and
        (Summary-HasLine "OK|codex agents|dry run (no files written)") -and
        (Summary-HasLine "OK|codex config|dry-run: would create")
    }

    # =========================================================================
    # 9b. Symlinked AGENTS.md post-write byte length validation (Critical #1)
    # =========================================================================
    Setup-Case "agents-symlink"
    Stage-UserAndRules $script:H
    MkDirs @((Join-Path $script:H ".codex"))
    $realAgents = Join-Path $script:C "real-agents.md"
    Write-Utf8 $realAgents "# prior symlink target`n"
    $linkAgents = Join-Path $script:H ".codex\AGENTS.md"
    $linkOk = $true
    $linkWhy = ""
    try { [IO.File]::CreateSymbolicLink($linkAgents, $realAgents) | Out-Null } catch { $linkOk = $false; $linkWhy = $_.Exception.Message }
    if (-not $linkOk) {
        Write-Host "SKIP agents-symlink: cannot create symbolic link ($linkWhy)"
    } else {
        Run-CodexScript
        $targetText = [IO.File]::ReadAllText($realAgents, $Utf8)
        Check "agents-symlink: exit 0, OK 1 updated, symlink preserved, target updated" {
            ($script:CaseRc -eq 0) -and
            (Summary-HasLine "OK|codex agents|1 updated") -and
            (-not (Summary-Match '^ERROR\|')) -and
            ($null -ne ([IO.FileInfo]::new($linkAgents)).LinkTarget) -and
            $targetText.Contains("Prefer simple, minimal solutions.") -and
            $targetText.Contains("<!-- rule: delegation.md -->")
        }
        Run-CodexScript
        Check "agents-symlink rerun: exit 0, OK 1 verified, zero ERROR" {
            ($script:CaseRc -eq 0) -and
            (Summary-HasLine "OK|codex agents|1 verified") -and
            (-not (Summary-Match '^ERROR\|'))
        }
    }

    # =========================================================================
    # 10. Encoding check: zero UTF-8 BOM and CRLF on setup-user-codex.ps1
    # =========================================================================
    $script:C = $null
    $psBytes = [IO.File]::ReadAllBytes($codexScript)
    $hasBom = ($psBytes.Length -ge 3 -and $psBytes[0] -eq 0xEF -and $psBytes[1] -eq 0xBB -and $psBytes[2] -eq 0xBF)
    $bareLf = $false
    for ($bi = 0; $bi -lt $psBytes.Length; $bi++) {
        if ($psBytes[$bi] -eq 0x0A -and ($bi -eq 0 -or $psBytes[$bi - 1] -ne 0x0D)) { $bareLf = $true; break }
    }
    Check "nobom-crlf: scripts/setup-user-codex.ps1 has zero UTF-8 BOM and strict CRLF" { (-not $hasBom) -and (-not $bareLf) }
} finally {
    Remove-TestTempRoot $tmpRoot
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Host ""
Write-Host "$($script:pass) passed, $($script:fail) failed (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
