# test-setup-user-opencode.ps1 -- isolated-HOME tests for scripts/setup-user-opencode.ps1
# and aitools-lib.ps1 OpenCode helpers (Get-OpencodeConfigDir, Test-OpencodeInstalled) on Windows.
#
# Covers:
#   - -Help (exit 0, usage shown, nothing created) and unknown arg (exit 1, ERROR row)
#   - Static guards: pure-extract markers, NEVER creates ~/.opencode/ or
#     ~/.config/opencode/skills/, all 6 Deploy-ManagedFile outcomes handled, zero UTF-8 BOM
#   - Library helpers: Get-OpencodeConfigDir default + OPENCODE_CONFIG_DIR override,
#     Test-OpencodeInstalled (dir vs PATH binary vs neither)
#   - Not-installed skip: neither dir nor binary -> OK|opencode|n/a (not installed),
#     creates neither .config\opencode nor .opencode
#   - Fresh deploy via .config\opencode dir: AGENTS.md from USER.md, V2 opencode.json
#     with $schema + instructions, zero V1 keys, no .opencode or skills dir
#   - Fresh deploy via opencode.cmd on PATH (config dir absent initially)
#   - Missing staged USER.md -> OK|opencode agents|n/a (no staged instructions),
#     opencode.json still deployed cleanly
#   - Read-then-merge: preserves experimental.subagent_depth, model, plugins,
#     permissions, policies, custom instructions; strips stale .claude/rules* overlap
#     (POSIX and backslash Windows variants); backup-before-overwrite; diff details logged
#   - Idempotent rerun: verified + zero new backup
#   - Corrupt JSON & bad instructions type refusal vs -Force backup+overwrite
#   - Non-destructive legacy V1 key warning (plugin, permission, tools preserved)
#   - Non-destructive .opencode\opencode.json & opencode.jsonc shadowing warning
#   - OPENCODE_CONFIG_DIR override
#   - -DryRun and AITOOLS_DRY_RUN=1 preview without writes
#
# Platform: Windows only (native pwsh 7; macOS/Linux twin is
# tests/opencode/test-setup-user-opencode.sh).
# Usage: pwsh -NoProfile -File tests/opencode/test-setup-user-opencode.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content -LiteralPath $PSCommandPath)) {
        if ($l -notmatch '^#') { break }
        $l -replace '^# ?', ''
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/opencode/test-setup-user-opencode.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$ocScript = Join-Path $root "scripts/setup-user-opencode.ps1"
$shScript = Join-Path $root "scripts/setup-user-opencode.sh"
$libPs1 = Join-Path $root "scripts/aitools-lib.ps1"
$tmpRoot = New-TestTempRoot "setup-user-opencode"
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$pwshExe = [Environment]::ProcessPath

$script:pass = 0
$script:fail = 0
$script:C = $null
$script:H = $null
$script:CaseRc = 0

function Get-CleanPathWithoutOpencode {
    $parts = @()
    foreach ($dir in ($env:PATH -split [IO.Path]::PathSeparator)) {
        if (-not $dir) { continue }
        $hasOc = $false
        foreach ($cand in @("opencode", "opencode.exe", "opencode.cmd", "opencode.bat", "opencode.ps1")) {
            if (Test-Path -LiteralPath (Join-Path $dir $cand) -PathType Leaf) {
                $hasOc = $true
                break
            }
        }
        if (-not $hasOc) { $parts += $dir }
    }
    return ($parts -join [IO.Path]::PathSeparator)
}

$cleanPath = Get-CleanPathWithoutOpencode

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
    } catch {
        $ok = $false
        $why = $_.Exception.Message
    }
    if ($ok) {
        Write-Output "PASS $Name"
        $script:pass++
    } else {
        Write-Output "FAIL $Name"
        $script:fail++
        if ($why) { Write-Output "      | exception: $why" }
        if ($script:C) {
            foreach ($f in @("summary", "logs/deploy.log", "out")) {
                $p = Join-Path $script:C $f
                if (Test-Path -LiteralPath $p -PathType Leaf) {
                    Write-Output "      | -- $f"
                    @(Get-Content -LiteralPath $p -Tail 20) | ForEach-Object {
                        Write-Output ("      | " + ($_ -replace "`e\[[0-9;]*m", ""))
                    }
                }
            }
        }
    }
}

function Setup-Case([string]$Name) {
    $script:C = Join-Path $tmpRoot $Name
    $script:H = Join-Path $script:C "home"
    MkDirs @($script:H, (Join-Path $script:C "logs"))
    Write-Utf8 (Join-Path $script:C "summary") ""
    $script:CaseRc = 0
}

function Stage-UserMd([string]$HomeDir, [string]$Text = "# Shared User Instructions`n`nAlways prefer simple, verified solutions.`n") {
    Write-Utf8 (Join-Path $HomeDir ".aitools\instructions\USER.md") $Text
}

function New-OpencodeCmdStub([string]$BinDir) {
    MkDirs @($BinDir)
    Write-Utf8 (Join-Path $BinDir "opencode.cmd") "@echo off`r`necho opencode v2.7.0`r`nexit /b 0`r`n"
}

function Run-Script([string[]]$ScriptArgs = @(), [hashtable]$ExtraEnv = @{}, [string]$PathOverride = "") {
    Write-Utf8 (Join-Path $script:C "summary") ""
    $envs = @{
        HOME                         = $script:H
        USERPROFILE                  = $script:H
        PATH                         = if ($PathOverride) { $PathOverride } else { $cleanPath }
        AITOOLS_LOG_DIR              = (Join-Path $script:C "logs")
        AITOOLS_SUMMARY_FILE         = (Join-Path $script:C "summary")
        AITOOLS_FORCE                = $null
        AITOOLS_DRY_RUN              = $null
        OPENCODE_CONFIG_DIR          = $null
        AITOOLS_ANTIGRAVITY_CONFIG_DIR = $null
    }
    foreach ($k in $ExtraEnv.Keys) { $envs[$k] = $ExtraEnv[$k] }
    $argv = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $ocScript) + $ScriptArgs
    $script:CaseRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList $argv -Environment $envs -OutFile (Join-Path $script:C "out")
}

function Get-BackupFiles([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return @() }
    return @(Get-ChildItem -LiteralPath $Dir -File -Filter "opencode.json.bak.*" -ErrorAction SilentlyContinue)
}

try {
    # =========================================================================
    # 1. Static invariants, -Help, and bad arguments
    # =========================================================================
    $script:C = $null
    Check "static: scripts/setup-user-opencode.ps1 and .sh exist" {
        (Test-Path -LiteralPath $ocScript -PathType Leaf) -and (Test-Path -LiteralPath $shScript -PathType Leaf)
    }

    Check "static: pure-extract markers present in setup-user-opencode.ps1 and .sh" {
        $psText = ([IO.File]::ReadAllText($ocScript, $Utf8)) -replace "`r", ""
        $shText = ([IO.File]::ReadAllText($shScript, $Utf8)) -replace "`r", ""
        $markers = @(
            "# --- BEGIN opencode body (extracted by build-deploy) ---",
            "# --- END opencode body (extracted by build-deploy) ---",
            "# --- BEGIN exit (extracted by build-deploy) ---",
            "# --- END exit (extracted by build-deploy) ---"
        )
        $ok = $true
        foreach ($m in $markers) {
            if (-not $psText.Contains($m) -or -not $shText.Contains($m)) { $ok = $false }
        }
        $ok
    }

    Check "static: setup-user-opencode.{ps1,sh} NEVER create ~/.opencode/ or ~/.config/opencode/skills/" {
        $psText = ([IO.File]::ReadAllText($ocScript, $Utf8)) -replace "`r", ""
        $shText = ([IO.File]::ReadAllText($shScript, $Utf8)) -replace "`r", ""
        (-not ($psText -match '(?i)(?:mkdir|CreateDirectory|New-Item)[^\n]*\.opencode')) -and
        (-not ($psText -match '(?i)(?:mkdir|CreateDirectory|New-Item)[^\n]*skills')) -and
        (-not ($shText -match '(?i)(?:mkdir|CreateDirectory|New-Item)[^\n]*\.opencode')) -and
        (-not ($shText -match '(?i)(?:mkdir|CreateDirectory|New-Item)[^\n]*skills'))
    }

    Check "static: setup-user-opencode.{ps1,sh} handle all 6 Deploy-ManagedFile outcomes" {
        $psText = ([IO.File]::ReadAllText($ocScript, $Utf8)) -replace "`r", ""
        $shText = ([IO.File]::ReadAllText($shScript, $Utf8)) -replace "`r", ""
        $ok = $true
        foreach ($tok in @("created", "updated", "verified", "accept & adopt", "skipped", "failed")) {
            if (-not $psText.Contains($tok) -or -not $shText.Contains($tok)) { $ok = $false }
        }
        $ok
    }

    Check "static: setup-user-opencode.ps1 has no leading UTF-8 BOM" {
        $b = [IO.File]::ReadAllBytes($ocScript)
        -not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
    }

    Setup-Case "help-flag"
    Run-Script @("-Help")
    Check "cli: -Help exits 0, prints Usage, creates neither .config\opencode nor .opencode" {
        ($script:CaseRc -eq 0) -and
        ([IO.File]::ReadAllText((Join-Path $script:C "out"), $Utf8)).Contains("Usage: setup-user-opencode.ps1") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode")))
    }

    Setup-Case "bad-flag"
    Run-Script @("bogus-arg")
    Check "cli: unknown argument exits 1 and records ERROR|opencode|bad arguments" {
        ($script:CaseRc -eq 1) -and (Summary-Match '^ERROR\|opencode\|bad arguments\|')
    }

    # =========================================================================
    # 2. Library helpers: Get-OpencodeConfigDir & Test-OpencodeInstalled
    # =========================================================================
    Setup-Case "lib-helpers"
    $drv = Join-Path $script:C "lib-driver.ps1"
    Write-Utf8 $drv @"
. "$libPs1"
Write-Output ("DIR=" + (Get-OpencodeConfigDir))
Write-Output ("INST=" + (Test-OpencodeInstalled))
"@
    $libOut1 = Join-Path $script:C "lib1.out"
    $rc1 = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-File", $drv) -Environment @{
        HOME = $script:H; USERPROFILE = $script:H; PATH = $cleanPath; OPENCODE_CONFIG_DIR = $null
    } -OutFile $libOut1
    $t1 = [IO.File]::ReadAllText($libOut1, $Utf8)
    Check "lib: Get-OpencodeConfigDir defaults to USERPROFILE\.config\opencode and Test-OpencodeInstalled is False" {
        ($rc1 -eq 0) -and $t1.Contains("DIR=$(Join-Path $script:H '.config\opencode')") -and $t1.Contains("INST=False")
    }

    $customOcLib = Join-Path $script:C "custom-lib-oc"
    MkDirs @($customOcLib)
    $libOut2 = Join-Path $script:C "lib2.out"
    $rc2 = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-File", $drv) -Environment @{
        HOME = $script:H; USERPROFILE = $script:H; PATH = $cleanPath; OPENCODE_CONFIG_DIR = $customOcLib
    } -OutFile $libOut2
    $t2 = [IO.File]::ReadAllText($libOut2, $Utf8)
    Check "lib: Get-OpencodeConfigDir honors OPENCODE_CONFIG_DIR and Test-OpencodeInstalled is True when dir exists" {
        ($rc2 -eq 0) -and $t2.Contains("DIR=$customOcLib") -and $t2.Contains("INST=True")
    }

    $stubBinLib = Join-Path $script:C "ocbin-lib"
    New-OpencodeCmdStub $stubBinLib
    $libOut3 = Join-Path $script:C "lib3.out"
    $rc3 = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-File", $drv) -Environment @{
        HOME = $script:H; USERPROFILE = $script:H; PATH = ($stubBinLib + [IO.Path]::PathSeparator + $cleanPath); OPENCODE_CONFIG_DIR = $null
    } -OutFile $libOut3
    $t3 = [IO.File]::ReadAllText($libOut3, $Utf8)
    Check "lib: Test-OpencodeInstalled is True when opencode binary is on PATH" {
        ($rc3 -eq 0) -and $t3.Contains("INST=True")
    }

    # =========================================================================
    # 3. Not-installed presence guard
    # =========================================================================
    Setup-Case "not-installed"
    Stage-UserMd $script:H
    Run-Script
    Check "presence-guard: exit 0, OK|opencode|n/a (not installed), creates neither .config\opencode nor .opencode" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|opencode|n/a (not installed)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode")))
    }

    # =========================================================================
    # 4. Fresh deploy via .config\opencode dir
    # =========================================================================
    Setup-Case "fresh-dir"
    Stage-UserMd $script:H
    MkDirs @((Join-Path $script:H ".config\opencode"))
    Run-Script
    Check "fresh-dir: exit 0, AGENTS.md deployed matching USER.md, OK|opencode agents|1 added" {
        ($script:CaseRc -eq 0) -and
        (Same-Bytes (Join-Path $script:H ".aitools\instructions\USER.md") (Join-Path $script:H ".config\opencode\AGENTS.md")) -and
        (Summary-HasLine "OK|opencode agents|1 added")
    }
    Check "fresh-dir: opencode.json created with V2 schema + instructions, zero V1 keys, OK + DETAIL" {
        $jp = Join-Path $script:H ".config\opencode\opencode.json"
        if (-not (Test-Path -LiteralPath $jp -PathType Leaf)) { return $false }
        $d = ([IO.File]::ReadAllText($jp, $Utf8)) | ConvertFrom-Json -NoEnumerate
        $names = @($d.PSObject.Properties.Name)
        ($d.'$schema' -ceq "https://opencode.ai/config.json") -and
        (@($d.instructions).Count -eq 1) -and
        (@($d.instructions)[0] -ceq "~/.aitools/rules/*.md") -and
        (-not ($names -ccontains "plugin")) -and
        (-not ($names -ccontains "permission")) -and
        (-not ($names -ccontains "tools")) -and
        (Summary-HasLine "OK|opencode config|created") -and
        (Summary-Match '^DETAIL\|opencode config\|')
    }
    Check "fresh-dir: NEVER creates .opencode or .config\opencode\skills" {
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode\skills")))
    }

    # =========================================================================
    # 5. Fresh deploy via opencode.cmd on PATH (config dir absent initially)
    # =========================================================================
    Setup-Case "fresh-bin"
    Stage-UserMd $script:H
    $ocBin = Join-Path $script:C "ocbin"
    New-OpencodeCmdStub $ocBin
    Run-Script -PathOverride ($ocBin + [IO.Path]::PathSeparator + $cleanPath)
    Check "fresh-bin: exit 0, creates .config\opencode, deploys AGENTS.md + opencode.json, never creates .opencode or skills" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode\AGENTS.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode\opencode.json") -PathType Leaf) -and
        (Summary-HasLine "OK|opencode agents|1 added") -and
        (Summary-HasLine "OK|opencode config|created") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode\skills")))
    }

    # =========================================================================
    # 6. Missing staged USER.md -> n/a (no staged instructions)
    # =========================================================================
    Setup-Case "no-user-md"
    MkDirs @((Join-Path $script:H ".config\opencode"))
    Run-Script
    Check "no-user-md: exit 0, OK|opencode agents|n/a (no staged instructions), AGENTS.md absent, opencode.json created" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|opencode agents|n/a (no staged instructions)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode\AGENTS.md"))) -and
        (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode\opencode.json") -PathType Leaf) -and
        (Summary-HasLine "OK|opencode config|created") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode")))
    }

    # =========================================================================
    # 7. Read-then-merge + stale .claude/rules* stripping + backup + idempotency
    # =========================================================================
    Setup-Case "merge-and-idempotent"
    Stage-UserMd $script:H
    $ocDir = Join-Path $script:H ".config\opencode"
    $ocJson = Join-Path $ocDir "opencode.json"
    $origJson = @'
{
  "model": "anthropic/claude-opus-4-6",
  "experimental": {
    "subagent_depth": 4
  },
  "plugins": ["my-v2-plugin"],
  "permissions": {
    "bash": "allow"
  },
  "policies": {
    "strict": true
  },
  "instructions": [
    "~/notes/custom.md",
    "~/.claude/rules/*.md",
    ".claude/rules/*.md",
    "~/.claude/rules",
    ".claude/rules",
    "~\\.claude\\rules\\*.md",
    ".claude\\rules\\*.md",
    "./docs/team.md"
  ]
}
'@ + "`n"
    Write-Utf8 $ocJson $origJson
    $origCopy = Join-Path $script:C "orig-opencode.json"
    Write-Utf8 $origCopy $origJson

    Run-Script
    Check "merge: exit 0, OK|opencode config|updated, preserves V2 user keys + custom instructions, strips stale .claude/rules*" {
        if ($script:CaseRc -ne 0) { return $false }
        $d = ([IO.File]::ReadAllText($ocJson, $Utf8)) | ConvertFrom-Json -NoEnumerate
        $names = @($d.PSObject.Properties.Name)
        $inst = @($d.instructions)
        (Summary-HasLine "OK|opencode config|updated") -and
        ($d.model -ceq "anthropic/claude-opus-4-6") -and
        ($d.experimental.subagent_depth -eq 4) -and
        ((@($d.plugins) -join ",") -ceq "my-v2-plugin") -and
        ($d.permissions.bash -ceq "allow") -and
        ($d.policies.strict -eq $true) -and
        (($inst -join "|") -ceq "~/notes/custom.md|./docs/team.md|~/.aitools/rules/*.md") -and
        (-not ($names -ccontains "plugin")) -and
        (-not ($names -ccontains "permission")) -and
        (-not ($names -ccontains "tools"))
    }
    $baks1 = Get-BackupFiles $ocDir
    Check "merge: backup created before overwrite matching pre-merge JSON, diff logged to deploy.log" {
        ($baks1.Count -eq 1) -and
        (Same-Bytes $origCopy $baks1[0].FullName) -and
        (Log-Contains "opencode.json:")
    }

    Run-Script
    $baks2 = Get-BackupFiles $ocDir
    Check "idempotent rerun: exit 0, agents 1 verified, config verified, zero new backup" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|opencode agents|1 verified") -and
        (Summary-HasLine "OK|opencode config|verified") -and
        ($baks2.Count -eq $baks1.Count) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode")))
    }

    # =========================================================================
    # 8. Corrupt JSON refusal vs -Force
    # =========================================================================
    Setup-Case "corrupt-json"
    Stage-UserMd $script:H
    $ocDir = Join-Path $script:H ".config\opencode"
    $ocJson = Join-Path $ocDir "opencode.json"
    Write-Utf8 $ocJson "{not valid json`n"

    Run-Script
    Check "corrupt-json (default): exit 1, ERROR|opencode config|, corrupt file preserved untouched" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|opencode config\|') -and
        (([IO.File]::ReadAllText($ocJson, $Utf8)).Trim() -ceq "{not valid json")
    }

    Run-Script @("-Force")
    $cbaks = Get-BackupFiles $ocDir
    Check "corrupt-json (-Force): exit 0, WARN recorded, backup kept, rewritten as valid V2 JSON" {
        $d = ([IO.File]::ReadAllText($ocJson, $Utf8)) | ConvertFrom-Json -NoEnumerate
        ($script:CaseRc -eq 0) -and
        (Summary-Match '^WARN\|opencode config\|') -and
        ($cbaks.Count -eq 1) -and
        ($d.'$schema' -ceq "https://opencode.ai/config.json") -and
        ((@($d.instructions) -join "|") -ceq "~/.aitools/rules/*.md")
    }

    Setup-Case "bad-instructions-type"
    Stage-UserMd $script:H
    $ocJson = Join-Path $script:H ".config\opencode\opencode.json"
    Write-Utf8 $ocJson '{"model":"x","instructions":"not-an-array"}'
    Run-Script
    Check "bad-instructions-type (default): exit 1, ERROR|opencode config|, original file untouched" {
        ($script:CaseRc -eq 1) -and
        (Summary-Match '^ERROR\|opencode config\|') -and
        ([IO.File]::ReadAllText($ocJson, $Utf8)).Contains('"not-an-array"')
    }

    # =========================================================================
    # 9. Non-destructive legacy V1 key warning (plugin, permission, tools)
    # =========================================================================
    Setup-Case "v1-keys-warn"
    Stage-UserMd $script:H
    $ocJson = Join-Path $script:H ".config\opencode\opencode.json"
    Write-Utf8 $ocJson @'
{
  "plugin": ["legacy-plugin"],
  "permission": {"edit": "ask"},
  "tools": {"bash": true},
  "instructions": ["~/.claude/rules/*.md"]
}
'@
    Run-Script
    Check "v1-keys-warn: exit 0, WARN|opencode config| mentions legacy V1 keys, preserves existing keys while updating instructions" {
        $d = ([IO.File]::ReadAllText($ocJson, $Utf8)) | ConvertFrom-Json -NoEnumerate
        ($script:CaseRc -eq 0) -and
        (Summary-Match '^WARN\|opencode config\|.*plugin.*permission.*tools') -and
        (Summary-HasLine "OK|opencode config|updated") -and
        ((@($d.plugin) -join ",") -ceq "legacy-plugin") -and
        ($d.permission.edit -ceq "ask") -and
        ($d.tools.bash -eq $true) -and
        ((@($d.instructions) -join "|") -ceq "~/.aitools/rules/*.md")
    }

    Run-Script
    Check "v1-keys-warn (rerun verified): still warns non-destructively and reports verified" {
        ($script:CaseRc -eq 0) -and
        (Summary-Match '^WARN\|opencode config\|') -and
        (Summary-HasLine "OK|opencode config|verified")
    }

    # =========================================================================
    # 10. Non-destructive .opencode\opencode.json* ancestor-shadowing warning
    # =========================================================================
    Setup-Case "shadow-warn-json"
    Stage-UserMd $script:H
    MkDirs @((Join-Path $script:H ".config\opencode"))
    $shadowFile = Join-Path $script:H ".opencode\opencode.json"
    Write-Utf8 $shadowFile '{"model":"shadow-test"}'
    Run-Script
    Check "shadow-warn (opencode.json): exit 0, WARN|opencode| warns about .opencode shadowing, does NOT delete user file" {
        ($script:CaseRc -eq 0) -and
        (Summary-Match '^WARN\|opencode\|.*\.opencode') -and
        (Test-Path -LiteralPath $shadowFile -PathType Leaf) -and
        ([IO.File]::ReadAllText($shadowFile, $Utf8)).Contains("shadow-test")
    }

    Setup-Case "shadow-warn-jsonc"
    Stage-UserMd $script:H
    MkDirs @((Join-Path $script:H ".config\opencode"))
    $shadowJsonc = Join-Path $script:H ".opencode\opencode.jsonc"
    Write-Utf8 $shadowJsonc "// comment`n{`"model`":`"shadow-jsonc`"}"
    Run-Script
    Check "shadow-warn (opencode.jsonc): exit 0, WARN|opencode| warns about .opencode\opencode.jsonc, does NOT delete user file" {
        ($script:CaseRc -eq 0) -and
        (Summary-Match '^WARN\|opencode\|.*\.opencode') -and
        (Test-Path -LiteralPath $shadowJsonc -PathType Leaf) -and
        ([IO.File]::ReadAllText($shadowJsonc, $Utf8)).Contains("shadow-jsonc")
    }

    # =========================================================================
    # 11. OPENCODE_CONFIG_DIR override
    # =========================================================================
    Setup-Case "custom-config-dir"
    Stage-UserMd $script:H
    $customOc = Join-Path $script:C "custom-opencode"
    MkDirs @($customOc)
    Run-Script -ExtraEnv @{ OPENCODE_CONFIG_DIR = $customOc }
    Check "custom-config-dir: deploys AGENTS.md + opencode.json to OPENCODE_CONFIG_DIR, never touches default dir or .opencode" {
        ($script:CaseRc -eq 0) -and
        (Test-Path -LiteralPath (Join-Path $customOc "AGENTS.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $customOc "opencode.json") -PathType Leaf) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode")))
    }

    # =========================================================================
    # 12. -DryRun and AITOOLS_DRY_RUN=1
    # =========================================================================
    Setup-Case "dryrun-bin"
    Stage-UserMd $script:H
    $ocBin = Join-Path $script:C "ocbin"
    New-OpencodeCmdStub $ocBin
    Run-Script @("-DryRun") -PathOverride ($ocBin + [IO.Path]::PathSeparator + $cleanPath)
    Check "dryrun (via PATH binary): exit 0, dry-run summary rows, creates neither .config\opencode nor .opencode" {
        ($script:CaseRc -eq 0) -and
        (Summary-HasLine "OK|opencode agents|dry run (no files written)") -and
        (Summary-HasLine "OK|opencode config|dry run (no files written)") -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".config\opencode"))) -and
        (-not (Test-Path -LiteralPath (Join-Path $script:H ".opencode")))
    }

    Setup-Case "dryrun-env"
    Stage-UserMd $script:H
    $ocDir = Join-Path $script:H ".config\opencode"
    $ocJson = Join-Path $ocDir "opencode.json"
    Write-Utf8 $ocJson '{"instructions":["~/.claude/rules/*.md"]}'
    Run-Script -ExtraEnv @{ AITOOLS_DRY_RUN = "1" }
    $dryBaks = Get-BackupFiles $ocDir
    Check "dryrun (AITOOLS_DRY_RUN=1): exit 0, existing opencode.json untouched, AGENTS.md not created, zero backups" {
        ($script:CaseRc -eq 0) -and
        (-not (Test-Path -LiteralPath (Join-Path $ocDir "AGENTS.md"))) -and
        ([IO.File]::ReadAllText($ocJson, $Utf8)).Contains("~/.claude/rules/*.md") -and
        ($dryBaks.Count -eq 0)
    }
} finally {
    Remove-TestTempRoot $tmpRoot
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
