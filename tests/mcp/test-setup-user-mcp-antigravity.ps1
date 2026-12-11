# test-setup-user-mcp-antigravity.ps1 -- isolated-HOME tests for unified MCP
# configuration in scripts/aitools-lib.ps1 and scripts/setup-user-mcp.ps1.
#
# Covers:
#   - Fresh Antigravity mcp_config.json creation (chrome-devtools-mcp with cmd /c npx -y --isolated,
#     vercel & webflow with serverUrl + disabled: true)
#   - Idempotent re-run (verified, 0 new backups)
#   - Healing missing --isolated while preserving unmanaged servers & top-level keys
#   - Legacy "chrome-devtools" key migration & deduplication into "chrome-devtools-mcp"
#   - Preserving user-added extra flags & merging profile.json mcp.chromeDevtoolsArgs
#   - Preserving user "disabled": false toggle & "url" alias equivalence (plus stale URL heal)
#   - 3-state Antigravity enabled-plugin collision guard (explicit true, explicit false,
#     omitted enabled key default-true, omitted enabled + plugin.json disabled: true)
#     and verifying config.json is NEVER modified
#   - Corrupt JSON & non-object JSON refusal without -Force, recovery with -Force
#   - -DryRun preview without writes
#   - Claude-absent / Antigravity-present and Claude-present / Antigravity-absent
#     independence, plus neither-installed error
#
# Platform targeting (plans/ci-platform-targeting.md): Windows only (native pwsh).
# macOS/Linux runs tests/mcp/test-setup-user-mcp-antigravity.sh with bash.
#
# Usage: pwsh -NoProfile -File tests/mcp/test-setup-user-mcp-antigravity.ps1 [-Help]

param([switch]$Help)
if ($Help) { Get-Content $PSCommandPath -TotalCount 23 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/mcp/test-setup-user-mcp-antigravity.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$mcpScript = Join-Path $root "scripts/setup-user-mcp.ps1"
$tmpRoot = New-TestTempRoot "mcp-antigravity"
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$pwshExe = [Environment]::ProcessPath

$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $nodeCmd) {
    Write-Error "node not found on PATH -- required by test-setup-user-mcp-antigravity.ps1"
    exit 1
}
$nodeDir = Split-Path -Parent $nodeCmd.Source
$cleanBasePath = "$nodeDir;$env:SystemRoot\System32;$env:SystemRoot"

$script:pass = 0
$script:fail = 0
$script:C = $null
$script:CaseRc = 0
$script:CaseProfile = ""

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

function Read-JsonFile([string]$Path) {
    return ([System.IO.File]::ReadAllText($Path, $Utf8) | ConvertFrom-Json)
}

function Get-BackupCount([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return 0 }
    return @([System.IO.Directory]::GetFiles($Dir, "mcp_config.json.bak.*")).Count
}

function Same-Bytes([string]$A, [string]$B) {
    if (-not (Test-Path -LiteralPath $A -PathType Leaf) -or -not (Test-Path -LiteralPath $B -PathType Leaf)) { return $false }
    $ba = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($A))
    $bb = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($B))
    return ($ba -ceq $bb)
}

function Summary-Contains([string]$Needle) {
    $sumFile = Join-Path $script:C "summary"
    if (-not (Test-Path -LiteralPath $sumFile -PathType Leaf)) { return $false }
    $txt = [System.IO.File]::ReadAllText($sumFile, $Utf8)
    return $txt.Contains($Needle)
}

function Check([string]$Name, [scriptblock]$Cond) {
    $why = ""
    try {
        $res = @(& $Cond)
        $ok = ($res.Count -eq 1 -and $res[0] -is [bool] -and $res[0])
        if ($res.Count -ne 1 -or $res[0] -isnot [bool]) {
            $why = "condition gave $($res.Count) value(s): $($res -join ', ')"
        }
    } catch {
        $ok = $false
        $why = "condition threw: $($_.Exception.Message)"
    }
    if ($ok) {
        Write-Output "PASS $Name"
        $script:pass++
        return
    }
    Write-Output "FAIL $Name"
    $script:fail++
    if ($why) { Write-Output "      | $why" }
    if ($script:C) {
        $outFile = Join-Path $script:C "out"
        if (Test-Path -LiteralPath $outFile) {
            foreach ($l in (Get-Content -LiteralPath $outFile)) { Write-Output "      | $l" }
        }
        $sumFile = Join-Path $script:C "summary"
        if (Test-Path -LiteralPath $sumFile) {
            foreach ($l in (Get-Content -LiteralPath $sumFile)) { Write-Output "   SUM| $l" }
        }
    }
}

function Setup-Case([string]$Name) {
    $script:C = Join-Path $tmpRoot $Name
    MkDirs @(
        (Join-Path $script:C "home"),
        (Join-Path $script:C "logs"),
        (Join-Path $script:C "bin")
    )
    Write-Utf8 (Join-Path $script:C "summary") ""
    $script:CaseProfile = ""
}

function Write-ClaudeStub([string]$BinDir) {
    $cmd = @"
@echo off
if "%1"=="mcp" if "%2"=="list" exit /b 0
if "%1"=="mcp" if "%2"=="remove" exit /b 0
if "%1"=="mcp" if "%2"=="add" (
    if not exist "%USERPROFILE%\.claude-stub" mkdir "%USERPROFILE%\.claude-stub"
    echo %*>> "%USERPROFILE%\.claude-stub\add.log"
    exit /b 0
)
exit /b 0
"@
    Write-Utf8 (Join-Path $BinDir "claude.cmd") ($cmd -replace "`r?`n", "`r`n")
}

function Run-Mcp([string]$ExtraPath = "", [string[]]$ScriptArgs = @()) {
    $sumFile = Join-Path $script:C "summary"
    $outFile = Join-Path $script:C "out"
    Write-Utf8 $sumFile ""

    $saved = @{
        HOME                         = $env:HOME
        USERPROFILE                  = $env:USERPROFILE
        PATH                         = $env:PATH
        AITOOLS_LOG_DIR              = $env:AITOOLS_LOG_DIR
        AITOOLS_SUMMARY_FILE         = $env:AITOOLS_SUMMARY_FILE
        AITOOLS_PROFILE_FILE         = $env:AITOOLS_PROFILE_FILE
        AITOOLS_ANTIGRAVITY_CONFIG_DIR = $env:AITOOLS_ANTIGRAVITY_CONFIG_DIR
        AITOOLS_DRY_RUN              = $env:AITOOLS_DRY_RUN
        AITOOLS_FORCE                = $env:AITOOLS_FORCE
    }
    try {
        $env:HOME = Join-Path $script:C "home"
        $env:USERPROFILE = Join-Path $script:C "home"
        $env:PATH = if ($ExtraPath) { "$ExtraPath;$cleanBasePath" } else { $cleanBasePath }
        $env:AITOOLS_LOG_DIR = Join-Path $script:C "logs"
        $env:AITOOLS_SUMMARY_FILE = $sumFile
        if ($script:CaseProfile) { $env:AITOOLS_PROFILE_FILE = $script:CaseProfile } else { Remove-Item Env:\AITOOLS_PROFILE_FILE -ErrorAction SilentlyContinue }
        Remove-Item Env:\AITOOLS_ANTIGRAVITY_CONFIG_DIR -ErrorAction SilentlyContinue
        Remove-Item Env:\AITOOLS_DRY_RUN -ErrorAction SilentlyContinue
        Remove-Item Env:\AITOOLS_FORCE -ErrorAction SilentlyContinue

        $output = @(& $pwshExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $mcpScript @ScriptArgs 2>&1 | ForEach-Object { "$_" })
        $script:CaseRc = $LASTEXITCODE
        Write-Utf8 $outFile (($output -join "`n") + "`n")
    } finally {
        foreach ($k in $saved.Keys) {
            if ($null -eq $saved[$k]) {
                Remove-Item "Env:\$k" -ErrorAction SilentlyContinue
            } else {
                Set-Item "Env:\$k" $saved[$k]
            }
        }
    }
}

try {
    # -----------------------------------------------------------------------
    # Case 1: Fresh create (Antigravity only, claude CLI absent)
    # -----------------------------------------------------------------------
    Setup-Case "fresh-agy-only"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    Run-Mcp
    Check "fresh-agy-only: exit 0 without claude CLI" { $script:CaseRc -eq 0 }
    Check "fresh-agy-only: claude mcp reported n/a" { Summary-Contains "OK|claude mcp|n/a (not installed)" }
    Check "fresh-agy-only: antigravity mcp reported created" { Summary-Contains "OK|antigravity mcp|created" }
    Check "fresh-agy-only: chrome-devtools-mcp uses cmd /c npx -y --isolated" {
        $d = Read-JsonFile $mcpFile
        $srv = $d.mcpServers.'chrome-devtools-mcp'
        ($srv.command -ceq "cmd") -and ((@($srv.args) -join " ") -ceq "/c npx -y chrome-devtools-mcp@latest --isolated")
    }
    Check "fresh-agy-only: vercel has serverUrl and disabled true" {
        $d = Read-JsonFile $mcpFile
        ($d.mcpServers.vercel.serverUrl -ceq "https://mcp.vercel.com") -and ($d.mcpServers.vercel.disabled -eq $true)
    }
    Check "fresh-agy-only: webflow has serverUrl and disabled true" {
        $d = Read-JsonFile $mcpFile
        ($d.mcpServers.webflow.serverUrl -ceq "https://mcp.webflow.com/mcp") -and ($d.mcpServers.webflow.disabled -eq $true)
    }
    Check "fresh-agy-only: zero backups on fresh create" { (Get-BackupCount $agyDir) -eq 0 }

    # -----------------------------------------------------------------------
    # Case 2: Idempotent re-run on Case 1 output
    # -----------------------------------------------------------------------
    $beforeSnap = Join-Path $script:C "before.json"
    Copy-Item -LiteralPath $mcpFile -Destination $beforeSnap
    Run-Mcp
    Check "idempotent: exit 0" { $script:CaseRc -eq 0 }
    Check "idempotent: antigravity mcp reported verified" { Summary-Contains "OK|antigravity mcp|verified" }
    Check "idempotent: file byte-identical" { Same-Bytes $beforeSnap $mcpFile }
    Check "idempotent: still zero backups" { (Get-BackupCount $agyDir) -eq 0 }

    # -----------------------------------------------------------------------
    # Case 3: Heal missing --isolated + preserve unmanaged server & top-level key
    # -----------------------------------------------------------------------
    Setup-Case "heal-isolated"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    Write-Utf8 $mcpFile @"
{
  "customTopLevel": { "keep": true },
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "cmd",
      "args": ["/c", "npx", "-y", "chrome-devtools-mcp@latest"]
    },
    "my-custom-server": {
      "command": "python",
      "args": ["server.py"]
    }
  }
}
"@
    $origSnap = Join-Path $script:C "orig.json"
    Copy-Item -LiteralPath $mcpFile -Destination $origSnap
    Run-Mcp
    Check "heal-isolated: exit 0" { $script:CaseRc -eq 0 }
    Check "heal-isolated: antigravity mcp updated" { Summary-Contains "OK|antigravity mcp|updated" }
    Check "heal-isolated: --isolated added" {
        $d = Read-JsonFile $mcpFile
        @($d.mcpServers.'chrome-devtools-mcp'.args) -ccontains "--isolated"
    }
    Check "heal-isolated: unmanaged server preserved" {
        $d = Read-JsonFile $mcpFile
        $d.mcpServers.'my-custom-server'.command -ceq "python"
    }
    Check "heal-isolated: unmanaged top-level key preserved" {
        $d = Read-JsonFile $mcpFile
        $d.customTopLevel.keep -eq $true
    }
    Check "heal-isolated: 1 backup created matching original" {
        $baks = @([System.IO.Directory]::GetFiles($agyDir, "mcp_config.json.bak.*"))
        ($baks.Count -eq 1) -and (Same-Bytes $origSnap $baks[0])
    }

    # -----------------------------------------------------------------------
    # Case 4: Legacy "chrome-devtools" key migration & deduplication
    # -----------------------------------------------------------------------
    Setup-Case "dedupe-legacy"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    Write-Utf8 $mcpFile @"
{
  "mcpServers": {
    "chrome-devtools": {
      "command": "cmd",
      "args": ["/c", "npx", "-y", "chrome-devtools-mcp@1.14.0", "--categoryExtensions"],
      "env": { "LEGACY_VAR": "1" }
    },
    "chrome-devtools-mcp": {
      "command": "cmd",
      "args": ["/c", "npx", "-y", "chrome-devtools-mcp@latest", "--memoryDebugging"],
      "timeoutSeconds": 240
    }
  }
}
"@
    Run-Mcp
    Check "dedupe-legacy: exit 0" { $script:CaseRc -eq 0 }
    Check "dedupe-legacy: legacy chrome-devtools key deleted" {
        $d = Read-JsonFile $mcpFile
        -not ($d.mcpServers.PSObject.Properties.Name -ccontains "chrome-devtools")
    }
    Check "dedupe-legacy: chrome-devtools-mcp has canonical + both extra flags" {
        $d = Read-JsonFile $mcpFile
        (@($d.mcpServers.'chrome-devtools-mcp'.args) -join " ") -ceq "/c npx -y chrome-devtools-mcp@latest --isolated --memoryDebugging --categoryExtensions"
    }
    Check "dedupe-legacy: inherited env and preserved timeoutSeconds" {
        $d = Read-JsonFile $mcpFile
        ($d.mcpServers.'chrome-devtools-mcp'.env.LEGACY_VAR -ceq "1") -and ($d.mcpServers.'chrome-devtools-mcp'.timeoutSeconds -eq 240)
    }

    # -----------------------------------------------------------------------
    # Case 5: profile.json mcp.chromeDevtoolsArgs merge + idempotency
    # -----------------------------------------------------------------------
    Setup-Case "profile-extra-args"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    $profFile = Join-Path $script:C "profile.json"
    MkDirs @($agyDir)
    Write-Utf8 $profFile @"
{
  "version": 2,
  "mcp": {
    "chromeDevtoolsArgs": ["--backgroundNewPages", "--categoryExtensions"]
  }
}
"@
    Write-Utf8 $mcpFile @"
{
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "cmd",
      "args": ["/c", "npx", "-y", "chrome-devtools-mcp@latest", "--categoryExtensions", "--memoryDebugging"]
    }
  }
}
"@
    $script:CaseProfile = $profFile
    Run-Mcp
    Check "profile-extra-args: exit 0" { $script:CaseRc -eq 0 }
    Check "profile-extra-args: merged without duplicate --categoryExtensions" {
        $d = Read-JsonFile $mcpFile
        (@($d.mcpServers.'chrome-devtools-mcp'.args) -join " ") -ceq "/c npx -y chrome-devtools-mcp@latest --isolated --backgroundNewPages --categoryExtensions --memoryDebugging"
    }
    Run-Mcp
    Check "profile-extra-args: second run verified (idempotent)" { Summary-Contains "OK|antigravity mcp|verified" }
    $script:CaseProfile = ""

    # -----------------------------------------------------------------------
    # Case 6: Preserve user disabled: false, url alias equivalence, stale URL heal
    # -----------------------------------------------------------------------
    Setup-Case "preserve-disabled"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    Write-Utf8 $mcpFile @"
{
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "cmd",
      "args": ["/c", "npx", "-y", "chrome-devtools-mcp@latest", "--isolated"]
    },
    "vercel": {
      "serverUrl": "https://mcp.vercel.com",
      "disabled": false,
      "timeoutSeconds": 120
    },
    "webflow": {
      "url": "https://mcp.webflow.com/mcp",
      "disabled": false
    }
  }
}
"@
    $origSnap = Join-Path $script:C "orig.json"
    Copy-Item -LiteralPath $mcpFile -Destination $origSnap
    Run-Mcp
    Check "preserve-disabled: exit 0" { $script:CaseRc -eq 0 }
    Check "preserve-disabled: url alias treated as equivalent -> verified" { Summary-Contains "OK|antigravity mcp|verified" }
    Check "preserve-disabled: file untouched" { Same-Bytes $origSnap $mcpFile }

    Write-Utf8 $mcpFile @"
{
  "mcpServers": {
    "chrome-devtools-mcp": {
      "command": "cmd",
      "args": ["/c", "npx", "-y", "chrome-devtools-mcp@latest", "--isolated"]
    },
    "vercel": {
      "serverUrl": "https://mcp.vercel.com",
      "disabled": false
    },
    "webflow": {
      "url": "https://mcp.webflow.com/sse",
      "disabled": false
    }
  }
}
"@
    Run-Mcp
    Check "stale-url-heal: exit 0" { $script:CaseRc -eq 0 }
    Check "stale-url-heal: webflow healed to serverUrl and old url removed" {
        $d = Read-JsonFile $mcpFile
        ($d.mcpServers.webflow.serverUrl -ceq "https://mcp.webflow.com/mcp") -and (-not ($d.mcpServers.webflow.PSObject.Properties.Name -ccontains "url"))
    }
    Check "stale-url-heal: webflow disabled: false preserved" {
        $d = Read-JsonFile $mcpFile
        $d.mcpServers.webflow.disabled -eq $false
    }

    # -----------------------------------------------------------------------
    # Case 7: 3-state Antigravity enabled-plugin collision guard
    # -----------------------------------------------------------------------
    Setup-Case "plugin-guard"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    $cfgFile = Join-Path $agyDir "config.json"
    MkDirs @(
        (Join-Path $agyDir "plugins\vercel-plugin"),
        (Join-Path $agyDir "plugins\webflow-omitted\.antigravity-plugin"),
        (Join-Path $agyDir "plugins\disabled-explicit"),
        (Join-Path $agyDir "plugins\disabled-manifest")
    )
    Write-Utf8 $cfgFile @"
{
  "plugins": {
    "vercel-plugin": {
      "enabled": true
    },
    "webflow-omitted": {
      "installedFrom": { "id": "webflow/webflow-skills" }
    },
    "disabled-explicit": {
      "enabled": false
    }
  }
}
"@
    $cfgOrig = Join-Path $script:C "config-orig.json"
    Copy-Item -LiteralPath $cfgFile -Destination $cfgOrig

    Write-Utf8 (Join-Path $agyDir "plugins\vercel-plugin\mcp_config.json") '{ "mcpServers": { "vercel": { "serverUrl": "https://mcp.vercel.com" } } }'
    Write-Utf8 (Join-Path $agyDir "plugins\webflow-omitted\.antigravity-plugin\plugin.json") '{ "name": "webflow-skills", "version": "1.0.10" }'
    Write-Utf8 (Join-Path $agyDir "plugins\webflow-omitted\mcp_config.json") '{ "mcpServers": { "webflow": { "serverUrl": "https://mcp.webflow.com/mcp" } } }'
    Write-Utf8 (Join-Path $agyDir "plugins\disabled-explicit\mcp_config.json") '{ "mcpServers": { "chrome-devtools-mcp": { "command": "cmd", "args": ["/c", "foo"] } } }'
    Write-Utf8 (Join-Path $agyDir "plugins\disabled-manifest\plugin.json") '{ "name": "disabled-manifest", "disabled": true }'
    Write-Utf8 (Join-Path $agyDir "plugins\disabled-manifest\mcp_config.json") '{ "mcpServers": { "chrome-devtools-mcp": { "command": "cmd", "args": ["/c", "bar"] } } }'

    Run-Mcp
    Check "plugin-guard: exit 0" { $script:CaseRc -eq 0 }
    Check "plugin-guard: vercel skipped (explicit enabled=true)" {
        $d = Read-JsonFile $mcpFile
        -not ($d.mcpServers.PSObject.Properties.Name -ccontains "vercel")
    }
    Check "plugin-guard: webflow skipped (omitted enabled defaults to true)" {
        $d = Read-JsonFile $mcpFile
        -not ($d.mcpServers.PSObject.Properties.Name -ccontains "webflow")
    }
    Check "plugin-guard: chrome-devtools-mcp managed (disabled plugins ignored)" {
        $d = Read-JsonFile $mcpFile
        @($d.mcpServers.'chrome-devtools-mcp'.args) -ccontains "--isolated"
    }
    Check "plugin-guard: DETAIL logged for vercel plugin ownership" { Summary-Contains "DETAIL|antigravity mcp|vercel: owned by plugin vercel-plugin" }
    Check "plugin-guard: DETAIL logged for webflow plugin ownership" { Summary-Contains "DETAIL|antigravity mcp|webflow: owned by plugin webflow-omitted" }
    Check "plugin-guard: config.json never modified" { Same-Bytes $cfgOrig $cfgFile }

    # -----------------------------------------------------------------------
    # Case 8: Corrupt JSON refusal & -Force recovery
    # -----------------------------------------------------------------------
    Setup-Case "corrupt-json"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    Write-Utf8 $mcpFile "{ not valid json`n"
    $corruptOrig = Join-Path $script:C "corrupt-orig"
    Copy-Item -LiteralPath $mcpFile -Destination $corruptOrig

    Run-Mcp
    Check "corrupt-refuse: exits non-zero without -Force" { $script:CaseRc -ne 0 }
    Check "corrupt-refuse: records config corrupt error" { Summary-Contains "ERROR|antigravity mcp|config corrupt|" }
    Check "corrupt-refuse: corrupt file untouched" { Same-Bytes $corruptOrig $mcpFile }
    Check "corrupt-refuse: zero backups created" { (Get-BackupCount $agyDir) -eq 0 }

    Write-Utf8 $mcpFile "[1, 2, 3]`n"
    Run-Mcp
    Check "corrupt-array: exits non-zero without -Force" { $script:CaseRc -ne 0 }

    Write-Utf8 $mcpFile "`"hello`"`n"
    Run-Mcp
    Check "corrupt-scalar: exits non-zero without -Force" { ($script:CaseRc -ne 0) -and (Summary-Contains "ERROR|antigravity mcp|config corrupt|") }

    Write-Utf8 $mcpFile "{`"mcpServers`": null}`n"
    Run-Mcp
    Check "corrupt-null-servers: exits non-zero without -Force" { ($script:CaseRc -ne 0) -and (Summary-Contains "ERROR|antigravity mcp|config corrupt|") }

    Write-Utf8 $mcpFile "{ not valid json`n"
    Run-Mcp -ScriptArgs @("-Force")
    Check "corrupt-force: exits 0" { $script:CaseRc -eq 0 }
    Check "corrupt-force: warns about corrupt overwrite" { Summary-Contains "WARN|antigravity mcp|overwrote corrupt" }
    Check "corrupt-force: 1 backup saved" { (Get-BackupCount $agyDir) -eq 1 }
    Check "corrupt-force: valid JSON written" {
        $d = Read-JsonFile $mcpFile
        @($d.mcpServers.'chrome-devtools-mcp'.args) -ccontains "--isolated"
    }

    # Isolated case for non-array chromeDevtoolsArgs scalar so backup count cannot collide with corrupt-force
    Setup-Case "bad-profile-scalar"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    $badProf = Join-Path $script:C "bad-profile.json"
    Write-Utf8 $badProf "{`"version`":2,`"mcp`":{`"chromeDevtoolsArgs`":123}}`n"
    Write-Utf8 $mcpFile "{}`n"
    $script:CaseProfile = $badProf
    Run-Mcp
    Check "bad-profile-scalar: warns and succeeds with default args" {
        $outTxt = [System.IO.File]::ReadAllText((Join-Path $script:C "out"), $Utf8)
        ($script:CaseRc -eq 0) -and $outTxt.Contains("must be an array of strings -- ignored")
    }
    $script:CaseProfile = ""

    # -----------------------------------------------------------------------
    # Case 9: -DryRun writes nothing
    # -----------------------------------------------------------------------
    Setup-Case "dry-run"
    $agyDir = Join-Path $script:C "home\.gemini\config"
    $mcpFile = Join-Path $agyDir "mcp_config.json"
    MkDirs @($agyDir)
    Run-Mcp -ScriptArgs @("-DryRun")
    Check "dry-run-fresh: exits 0" { $script:CaseRc -eq 0 }
    Check "dry-run-fresh: mcp_config.json not created" { -not (Test-Path -LiteralPath $mcpFile) }

    Write-Utf8 $mcpFile "{ broken`n"
    Run-Mcp -ScriptArgs @("-DryRun")
    Check "dry-run-corrupt: exits 0 with warning" { ($script:CaseRc -eq 0) -and (Summary-Contains "WARN|antigravity mcp|[DRY RUN] mcp_config.json is corrupt") }

    # -----------------------------------------------------------------------
    # Case 10: Harness independence (Claude-only and Neither-installed)
    # -----------------------------------------------------------------------
    Setup-Case "claude-only"
    Write-ClaudeStub (Join-Path $script:C "bin")
    $claudeProf = Join-Path $script:C "profile.json"
    Write-Utf8 $claudeProf "{`"version`":2,`"mcp`":{`"chromeDevtoolsArgs`":[`"--categoryExtensions`"]}}`n"
    $script:CaseProfile = $claudeProf
    Run-Mcp -ExtraPath (Join-Path $script:C "bin")
    Check "claude-only: exits 0" { $script:CaseRc -eq 0 }
    Check "claude-only: claude mcp configured" { Summary-Contains "OK|claude mcp|configured" }
    Check "claude-only: profile.json mcp.chromeDevtoolsArgs passed to claude mcp add" {
        $addLog = Join-Path $script:C "home\.claude-stub\add.log"
        (Test-Path -LiteralPath $addLog -PathType Leaf) -and ([System.IO.File]::ReadAllText($addLog, $Utf8).Contains("--categoryExtensions"))
    }
    Check "claude-only: antigravity mcp n/a" { Summary-Contains "OK|antigravity mcp|n/a (not installed)" }
    Check "claude-only: ~/.gemini/config not spuriously created" { -not (Test-Path -LiteralPath (Join-Path $script:C "home\.gemini\config")) }
    $script:CaseProfile = ""

    Setup-Case "neither-installed"
    Run-Mcp
    Check "neither-installed: exits 1" { $script:CaseRc -eq 1 }
    Check "neither-installed: records error" { Summary-Contains "ERROR|claude mcp|MCP servers not registered|" }

    Write-Output ""
    Write-Output "=== test-setup-user-mcp-antigravity.ps1: $($script:pass) PASS, $($script:fail) FAIL ==="
    if ($script:fail -gt 0) { exit 1 }
    exit 0
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}
