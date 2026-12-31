# test-setup-codex.ps1 -- isolated-HOME tests for scripts/setup-codex.ps1 on Windows.
#
# Intent:
#   Purpose: Verify scripts/setup-codex.ps1 install, rerun upgrade, minVersion
#     enforcement, install-first non-preferred channel migration, Windows
#     legacy flat-bin backup, stderr-aware auth check, strict native EAP
#     handling, dry-run, help, and encoding compliance under an isolated HOME.
#   Scope: Isolated Windows unit tests for scripts/setup-codex.ps1 (zero network
#     access, zero real-HOME mutations). POSIX tests live in
#     tests/codex/test-setup-codex.sh.
#   Audience: Contributors, Windows CI (pwsh 7), and reviewers verifying
#     OpenAI Codex CLI adoption.
#
# Cases (each runs under its own temp HOME, LOCALAPPDATA, CODEX_HOME, log dir,
# summary file, stubbed PATH, AITOOLS_CODEX_INSTALL_SCRIPT,
# AITOOLS_PERSISTENT_PATH, and AITOOLS_SKIP_REFRESH_PATH=1 -- never touches
# real HOME or the network):
#   fresh-install                   absent -> install.ps1 (CODEX_NON_INTERACTIVE=1) -> OK|0.180.0
#   upgrade-outdated                standalone junction 0.177.4 -> codex update -> OK|0.180.0
#   uptodate                        standalone junction 0.180.0 -> codex update idempotent -> OK|0.180.0, 0 WARN/ERROR
#   upgrade-fail-allowed-ver        standalone 0.179.0 (>= 0.39.0), update fails -> exit 0, WARN + OK|0.179.0
#   upgrade-fail-blocked-ver        standalone 0.38.0 (< 0.39.0), update fails -> exit 1, ERROR + ACTION, no OK
#   blocked-version-install         installer yields 0.38.0 (<= 0.38.0) -> exit 1, ERROR + ACTION, no OK
#   min-version-boundary            installer yields 0.39.0 -> exit 0, OK|0.39.0
#   migrate-winget                  winget OpenAI.Codex -> install-first verify then winget uninstall; preserves app-server-daemon
#   migrate-npm                     npm @openai/codex -> install-first verify then npm uninstall -g @openai/codex
#   migrate-bun                     bun @openai/codex -> install-first verify then bun remove -g @openai/codex
#   migrate-install-fail-keeps-old  npm present, standalone fails -> npm uninstall NOT called, npm kept
#   unknown-source-shadow           unknown binary earlier on PATH -> NOT deleted, exit 1, shadowed ERROR + ACTION
#   legacy-flat-bin-migrate         non-ReparsePoint flat bin dir -> renamed to bin.bak.<UTC> before install.ps1 -> OK|0.180.0
#   legacy-flat-bin-standalone-path non-ReparsePoint flat bin dir + standalone on PATH -> routes to backup+install (never crashes codex update)
#   legacy-flat-bin-dryrun          -DryRun with flat bin dir -> preview only, dir untouched, zero mutations
#   auth-not-logged-in-stderr       codex login status exit 1 + stderr (empty stdout) -> exit 0, OK + WARN + ACTION
#   persistent-path-missing         standalone bin dir absent from persistent PATH -> exit 1, ERROR + ACTION
#   persistent-path-empty           explicit empty AITOOLS_PERSISTENT_PATH=";" -> exit 1, verified zero host-registry fallback
#   unit-helpers-hardening          Invoke-NativeCapture catch + NullString restore; Test-StandaloneCodexBinary prefix boundary
#   strict-native-eap               in-process under strict native EAP with auth exit 1 -> exit 0, caller EAP restored
#   strict-native-eap-upgfail       in-process under strict native EAP with failing update on 0.179.0 -> exit 0, WARN + OK
#   dryrun-fresh                    -DryRun absent -> exit 0, dry-run: would install, zero mutations
#   dryrun-existing-env             AITOOLS_DRY_RUN=1 existing -> exit 0, dry-run: would upgrade, zero mutations
#   cli-help                        -Help -> exit 0, prints Usage:, zero mutations, no summary rows
#   nobom-crlf                      scripts/setup-codex.ps1 has zero UTF-8 BOM and CRLF line endings
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/codex/test-setup-codex.sh).
# Usage: pwsh -NoProfile -File tests/codex/test-setup-codex.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/codex/test-setup-codex.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests\lib\platform-lib.ps1")
$setup = Join-Path $root "scripts\setup-codex.ps1"
$tmpRoot = New-TestTempRoot "codex-test"
$pwshExe = (Get-Process -Id $PID).Path
$utf8NoBom = [Text.UTF8Encoding]::new($false)

$script:pass = 0
$script:fail = 0
$script:skip = 0
$script:C = $null

function Check([string]$Name, [bool]$Cond) {
    if ($Cond) {
        Write-Output "PASS $Name"
        $script:pass++
    } else {
        Write-Output "FAIL $Name"
        $script:fail++
        if ($script:C) {
            foreach ($f in @("rc", "summary", "order.log", "install.calls", "codex.calls", "winget.calls", "npm.calls", "bun.calls", "out")) {
                $p = Join-Path $script:C $f
                if (Test-Path -LiteralPath $p) {
                    Write-Output "      | -- $f"
                    (Get-Content -LiteralPath $p -Tail 20) | ForEach-Object { Write-Output ("      | " + ($_ -replace "`e\[[0-9;]*m", "")) }
                }
            }
        }
    }
}

function Write-NoBom([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, $utf8NoBom)
}

function Make-CodexStub([string]$Dir, [string]$Ver, [string]$UpgMode = "uptodate", [string]$UpgTarget = "", [int]$AuthRc = 0) {
    if (-not $UpgTarget) { $UpgTarget = $Ver }
    $verFile = Join-Path $Dir "codex.ver"
    Write-NoBom $verFile $Ver
    $ps = Join-Path $Dir "codex-stub.ps1"
    $body = @'
$A = @($args)
if ($env:STUB_CODEX_LOG) { Add-Content -LiteralPath $env:STUB_CODEX_LOG -Value ($A -join " ") }
if ($env:STUB_ORDER_LOG) { Add-Content -LiteralPath $env:STUB_ORDER_LOG -Value ("codex " + ($A -join " ")) }
$verFile = "__VER_FILE__"
$upgMode = "__UPG_MODE__"
$upgTarget = "__UPG_TARGET__"
$authRc = [int]"__AUTH_RC__"
$curVer = if (Test-Path -LiteralPath $verFile) { ([IO.File]::ReadAllText($verFile)).Trim() } else { "__VER__" }
if ($A.Count -ge 1 -and ($A[0] -eq "--version" -or $A[0] -eq "-V")) {
    Write-Output "codex-cli $curVer"
    exit 0
}
if ($A.Count -ge 1 -and $A[0] -eq "update") {
    if ($env:CODEX_NON_INTERACTIVE -ne "1") {
        [Console]::Error.WriteLine("FATAL: CODEX_NON_INTERACTIVE=1 required for codex update")
        exit 99
    }
    if ($upgMode -eq "fail") {
        [Console]::Error.WriteLine("error: network timeout while fetching release metadata")
        exit 1
    }
    if ($upgMode -eq "upgrade") {
        [IO.File]::WriteAllText($verFile, $upgTarget, [Text.UTF8Encoding]::new($false))
        Write-Output "==> Updating Codex CLI from $curVer to $upgTarget"
        Write-Output "Update ran successfully!"
        exit 0
    }
    Write-Output "Update ran successfully!"
    exit 0
}
if ($A.Count -ge 2 -and $A[0] -eq "login" -and $A[1] -eq "status") {
    if ($authRc -eq 0) {
        [Console]::Error.WriteLine("Logged in using ChatGPT")
        exit 0
    }
    [Console]::Error.WriteLine("Not logged in")
    exit 1
}
exit 0
'@
    $body = $body.Replace("__VER_FILE__", $verFile).Replace("__UPG_MODE__", $UpgMode).Replace("__UPG_TARGET__", $UpgTarget).Replace("__AUTH_RC__", "$AuthRc").Replace("__VER__", $Ver)
    Write-NoBom $ps $body
    Write-NoBom (Join-Path $Dir "codex.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Make-StandaloneInstalled([string]$CaseDir, [string]$Ver, [string]$UpgMode = "uptodate", [string]$UpgTarget = "", [int]$AuthRc = 0) {
    $codexHome = Join-Path $CaseDir "home\.codex"
    $relBin = Join-Path $codexHome "packages\standalone\releases\$Ver\bin"
    New-Item -ItemType Directory -Path $relBin -Force | Out-Null
    Make-CodexStub $relBin $Ver $UpgMode $UpgTarget $AuthRc
    $currentDir = Join-Path $codexHome "packages\standalone\current"
    $relRoot = Join-Path $codexHome "packages\standalone\releases\$Ver"
    if (Test-Path -LiteralPath $currentDir) { Remove-Item -LiteralPath $currentDir -Force }
    New-Item -ItemType Junction -Path $currentDir -Target $relRoot | Out-Null
    $localAppOpenAI = Join-Path $CaseDir "localappdata\Programs\OpenAI\Codex"
    New-Item -ItemType Directory -Path $localAppOpenAI -Force | Out-Null
    $binJunction = Join-Path $localAppOpenAI "bin"
    if (Test-Path -LiteralPath $binJunction) { Remove-Item -LiteralPath $binJunction -Force }
    New-Item -ItemType Junction -Path $binJunction -Target (Join-Path $currentDir "bin") | Out-Null
}

function Make-InstallerScript([string]$DestPath, [string]$TargetVer, [int]$InstallRc = 0, [int]$AuthRc = 0) {
    $body = @'
if ($env:STUB_INSTALL_LOG) { Add-Content -LiteralPath $env:STUB_INSTALL_LOG -Value "install.ps1 CODEX_NON_INTERACTIVE=$($env:CODEX_NON_INTERACTIVE)" }
if ($env:STUB_ORDER_LOG) { Add-Content -LiteralPath $env:STUB_ORDER_LOG -Value "install.ps1" }
if ($env:CODEX_NON_INTERACTIVE -ne "1") {
    [Console]::Error.WriteLine("FATAL: CODEX_NON_INTERACTIVE=1 must be set when running install.ps1")
    exit 99
}
$targetVer = "__TARGET_VER__"
$instRc = [int]"__INST_RC__"
$authRc = [int]"__AUTH_RC__"
$pwsh = "__PWSH_EXE__"
if ($instRc -ne 0) {
    [Console]::Error.WriteLine("error: simulated standalone installer failure")
    exit $instRc
}
$codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE ".codex" }
$relRoot = Join-Path $codexHome "packages\standalone\releases\$targetVer"
$relBin = Join-Path $relRoot "bin"
New-Item -ItemType Directory -Path $relBin -Force | Out-Null
$localAppOpenAI = Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex"
New-Item -ItemType Directory -Path $localAppOpenAI -Force | Out-Null
$binJunction = Join-Path $localAppOpenAI "bin"
if (Test-Path -LiteralPath $binJunction) {
    $item = Get-Item -LiteralPath $binJunction -Force
    if (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        [Console]::Error.WriteLine("error: Move-OldStandaloneBinIfApproved refuses flat bin dir under CODEX_NON_INTERACTIVE=1")
        exit 1
    }
    Remove-Item -LiteralPath $binJunction -Force
}
$utf8 = [Text.UTF8Encoding]::new($false)
$stubPs = Join-Path $relBin "codex-stub.ps1"
$stubBody = @"
`$A = @(`$args)
if (`$env:STUB_CODEX_LOG) { Add-Content -LiteralPath `$env:STUB_CODEX_LOG -Value (`$A -join " ") }
if (`$env:STUB_ORDER_LOG) { Add-Content -LiteralPath `$env:STUB_ORDER_LOG -Value ("codex " + (`$A -join " ")) }
if (`$A.Count -ge 1 -and (`$A[0] -eq "--version" -or `$A[0] -eq "-V")) {
    Write-Output "codex-cli $targetVer"
    exit 0
}
if (`$A.Count -ge 1 -and `$A[0] -eq "update") {
    if (`$env:CODEX_NON_INTERACTIVE -ne "1") {
        [Console]::Error.WriteLine("FATAL: CODEX_NON_INTERACTIVE=1 required")
        exit 99
    }
    Write-Output "Update ran successfully!"
    exit 0
}
if (`$A.Count -ge 2 -and `$A[0] -eq "login" -and `$A[1] -eq "status") {
    if ($authRc -eq 0) {
        [Console]::Error.WriteLine("Logged in using ChatGPT")
        exit 0
    }
    [Console]::Error.WriteLine("Not logged in")
    exit 1
}
exit 0
"@
[IO.File]::WriteAllText($stubPs, $stubBody, $utf8)
[IO.File]::WriteAllText((Join-Path $relBin "codex.cmd"), "@echo off`r`n`"$pwsh`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$stubPs`" %*`r`nexit /b %ERRORLEVEL%`r`n", $utf8)
$currentDir = Join-Path $codexHome "packages\standalone\current"
if (Test-Path -LiteralPath $currentDir) { Remove-Item -LiteralPath $currentDir -Force }
New-Item -ItemType Junction -Path $currentDir -Target $relRoot | Out-Null
New-Item -ItemType Junction -Path $binJunction -Target (Join-Path $currentDir "bin") | Out-Null
Write-Output "Codex CLI $targetVer installed successfully."
exit 0
'@
    $body = $body.Replace("__TARGET_VER__", $TargetVer).Replace("__INST_RC__", "$InstallRc").Replace("__AUTH_RC__", "$AuthRc").Replace("__PWSH_EXE__", $pwshExe)
    Write-NoBom $DestPath $body
}

function Make-WingetCodex([string]$ToolsDir, [string]$WingetBinDir, [string]$Ver) {
    New-Item -ItemType Directory -Path $WingetBinDir -Force | Out-Null
    Make-CodexStub $WingetBinDir $Ver "uptodate" $Ver 0
    $marker = Join-Path $WingetBinDir "winget-installed.flag"
    Write-NoBom $marker $Ver
    $ps = Join-Path $ToolsDir "winget-stub.ps1"
    $body = @'
$A = @($args)
if ($env:STUB_WINGET_LOG) { Add-Content -LiteralPath $env:STUB_WINGET_LOG -Value ($A -join " ") }
if ($env:STUB_ORDER_LOG) { Add-Content -LiteralPath $env:STUB_ORDER_LOG -Value ("winget " + ($A -join " ")) }
$marker = "__MARKER__"
$wdir = "__WDIR__"
$ver = "__VER__"
if ($A.Count -ge 1 -and $A[0] -eq "list") {
    if (($A -contains "OpenAI.Codex") -and (Test-Path -LiteralPath $marker)) {
        Write-Output "Name   Id           Version Source"
        Write-Output "Codex  OpenAI.Codex $ver winget"
        exit 0
    }
    Write-Output "No installed package found matching input criteria."
    exit 1
}
if ($A.Count -ge 1 -and $A[0] -eq "uninstall") {
    if ($A -contains "OpenAI.Codex") {
        Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $wdir "codex.cmd") -Force -ErrorAction SilentlyContinue
        Write-Output "Successfully uninstalled"
        exit 0
    }
    [Console]::Error.WriteLine("FATAL: unexpected winget uninstall target")
    exit 98
}
exit 0
'@
    $body = $body.Replace("__MARKER__", $marker).Replace("__WDIR__", $WingetBinDir).Replace("__VER__", $Ver)
    Write-NoBom $ps $body
    Write-NoBom (Join-Path $ToolsDir "winget.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Make-NpmCodex([string]$ToolsDir, [string]$NpmPrefix, [string]$Ver) {
    $pkgDir = Join-Path $NpmPrefix "node_modules\@openai\codex"
    New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
    Make-CodexStub $NpmPrefix $Ver "uptodate" $Ver 0
    $ps = Join-Path $ToolsDir "npm-stub.ps1"
    $body = @'
$A = @($args)
if ($env:STUB_NPM_LOG) { Add-Content -LiteralPath $env:STUB_NPM_LOG -Value ($A -join " ") }
if ($env:STUB_ORDER_LOG) { Add-Content -LiteralPath $env:STUB_ORDER_LOG -Value ("npm " + ($A -join " ")) }
$prefix = "__PREFIX__"
$pkgDir = "__PKG_DIR__"
$ver = "__VER__"
if ($A.Count -ge 1 -and $A[0] -eq "prefix") {
    Write-Output $prefix
    exit 0
}
if ($A.Count -ge 1 -and ($A[0] -eq "ls" -or $A[0] -eq "list")) {
    if (Test-Path -LiteralPath $pkgDir) {
        Write-Output "$prefix"
        Write-Output "+-- @openai/codex@$ver"
        exit 0
    }
    exit 1
}
if ($A.Count -ge 1 -and $A[0] -eq "uninstall") {
    Remove-Item -LiteralPath (Join-Path $prefix "codex.cmd") -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $pkgDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "removed 1 package in 90ms"
    exit 0
}
exit 0
'@
    $body = $body.Replace("__PREFIX__", $NpmPrefix).Replace("__PKG_DIR__", $pkgDir).Replace("__VER__", $Ver)
    Write-NoBom $ps $body
    Write-NoBom (Join-Path $ToolsDir "npm.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Make-BunCodex([string]$ToolsDir, [string]$BunHome, [string]$Ver) {
    $bunBin = Join-Path $BunHome "bin"
    $pkgDir = Join-Path $BunHome "install\global\node_modules\@openai\codex"
    New-Item -ItemType Directory -Path $bunBin, $pkgDir -Force | Out-Null
    Make-CodexStub $bunBin $Ver "uptodate" $Ver 0
    $ps = Join-Path $ToolsDir "bun-stub.ps1"
    $body = @'
$A = @($args)
if ($env:STUB_BUN_LOG) { Add-Content -LiteralPath $env:STUB_BUN_LOG -Value ($A -join " ") }
if ($env:STUB_ORDER_LOG) { Add-Content -LiteralPath $env:STUB_ORDER_LOG -Value ("bun " + ($A -join " ")) }
$bunBin = "__BUN_BIN__"
$pkgDir = "__PKG_DIR__"
$ver = "__VER__"
if ($A.Count -ge 2 -and $A[0] -eq "pm" -and $A[1] -eq "ls") {
    if (Test-Path -LiteralPath $pkgDir) {
        Write-Output "global node_modules"
        Write-Output "+-- @openai/codex@$ver"
        exit 0
    }
    Write-Output "global node_modules"
    exit 0
}
if ($A.Count -ge 1 -and $A[0] -eq "remove") {
    Remove-Item -LiteralPath (Join-Path $bunBin "codex.cmd") -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $pkgDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "removed @openai/codex"
    exit 0
}
exit 0
'@
    $body = $body.Replace("__BUN_BIN__", $bunBin).Replace("__PKG_DIR__", $pkgDir).Replace("__VER__", $Ver)
    Write-NoBom $ps $body
    Write-NoBom (Join-Path $ToolsDir "bun.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Run-CodexCase {
    param(
        [string]$Name,
        [string]$ExistingVer = "",
        [string]$UpgMode = "uptodate",
        [string]$UpgTarget = "0.180.0",
        [string]$TargetVer = "0.180.0",
        [int]$InstallRc = 0,
        [int]$AuthRc = 0,
        [string]$WingetVer = "",
        [string]$NpmVer = "",
        [string]$BunVer = "",
        [string]$ShadowVer = "",
        [bool]$LegacyFlatBin = $false,
        [bool]$StandaloneOnPath = $false,
        [bool]$SeedAppServerDaemon = $false,
        [string]$PersistentPathMode = "match",
        [bool]$StrictNativeEap = $false,
        [string[]]$ScriptArgs = @(),
        [hashtable]$ExtraEnv = @{}
    )
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    $homeDir = Join-Path $c "home"
    $codexHome = Join-Path $homeDir ".codex"
    $localApp = Join-Path $c "localappdata"
    $logsDir = Join-Path $c "logs"
    $toolsDir = Join-Path $c "tools"
    $standaloneBinDir = Join-Path $localApp "Programs\OpenAI\Codex\bin"
    foreach ($d in @($homeDir, $codexHome, $localApp, $logsDir, $toolsDir)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    $installerScript = Join-Path $c "fake-install.ps1"
    Make-InstallerScript $installerScript $TargetVer $InstallRc $AuthRc

    if ($ExistingVer) {
        Make-StandaloneInstalled $c $ExistingVer $UpgMode $UpgTarget $AuthRc
    }
    if ($LegacyFlatBin) {
        New-Item -ItemType Directory -Path $standaloneBinDir -Force | Out-Null
        Write-NoBom (Join-Path $standaloneBinDir "legacy-marker.txt") "legacy-flat-dir"
    }
    $standaloneCurrentBin = ""
    if ($StandaloneOnPath) {
        $relRoot = Join-Path $codexHome "packages\standalone\releases\0.177.4"
        $relBin = Join-Path $relRoot "bin"
        New-Item -ItemType Directory -Path $relBin -Force | Out-Null
        Make-CodexStub $relBin "0.177.4" "fail" "0.180.0" $AuthRc
        $curLink = Join-Path $codexHome "packages\standalone\current"
        if (Test-Path -LiteralPath $curLink) { Remove-Item -LiteralPath $curLink -Force }
        New-Item -ItemType Junction -Path $curLink -Target $relRoot | Out-Null
        $standaloneCurrentBin = Join-Path $curLink "bin"
    }
    if ($SeedAppServerDaemon) {
        $daemonBin = Join-Path $codexHome "packages\app-server-daemon\current\bin"
        New-Item -ItemType Directory -Path $daemonBin -Force | Out-Null
        Write-NoBom (Join-Path $daemonBin "codex.exe") "keep-daemon"
    }

    $pathParts = @()
    if ($ShadowVer) {
        $shadowDir = Join-Path $c "custom-bin"
        New-Item -ItemType Directory -Path $shadowDir -Force | Out-Null
        Make-CodexStub $shadowDir $ShadowVer "uptodate" $ShadowVer $AuthRc
        $pathParts += $shadowDir
    }
    if ($WingetVer) {
        $wingetBin = Join-Path $c "winget-bin"
        Make-WingetCodex $toolsDir $wingetBin $WingetVer
        $pathParts += $wingetBin
    }
    if ($NpmVer) {
        $npmPrefix = Join-Path $c "npm-global"
        Make-NpmCodex $toolsDir $npmPrefix $NpmVer
        $pathParts += $npmPrefix
    }
    $bunHome = Join-Path $c "bun-home"
    if ($BunVer) {
        Make-BunCodex $toolsDir $bunHome $BunVer
        $pathParts += (Join-Path $bunHome "bin")
    }
    if ($standaloneCurrentBin) {
        $pathParts += $standaloneCurrentBin
    }
    $pathParts += $standaloneBinDir
    $pathParts += $toolsDir
    $pathParts += "$env:SystemRoot\System32"
    $pathParts += "$env:SystemRoot"

    $summaryFile = Join-Path $c "summary"
    $orderLog = Join-Path $c "order.log"
    $instLog = Join-Path $c "install.calls"
    $codexLog = Join-Path $c "codex.calls"
    $wingetLog = Join-Path $c "winget.calls"
    $npmLog = Join-Path $c "npm.calls"
    $bunLog = Join-Path $c "bun.calls"
    foreach ($lf in @($summaryFile, $orderLog, $instLog, $codexLog, $wingetLog, $npmLog, $bunLog)) {
        Write-NoBom $lf ""
    }

    $matchPersist = if ($standaloneCurrentBin) { "$standaloneCurrentBin;$standaloneBinDir" } else { $standaloneBinDir }
    $persistPath = switch ($PersistentPathMode) {
        "match"   { $matchPersist }
        "missing" { Join-Path $c "unrelated-dir" }
        "empty"   { ";" }
        default   { $matchPersist }
    }

    $vars = @{
        HOME                         = $homeDir
        USERPROFILE                  = $homeDir
        LOCALAPPDATA                 = $localApp
        CODEX_HOME                   = $codexHome
        BUN_INSTALL                  = $bunHome
        PATH                         = ($pathParts -join ";")
        AITOOLS_LOG_DIR              = $logsDir
        AITOOLS_SUMMARY_FILE         = $summaryFile
        AITOOLS_DRY_RUN              = $null
        AITOOLS_CODEX_INSTALL_SCRIPT = $installerScript
        AITOOLS_PERSISTENT_PATH      = $persistPath
        AITOOLS_SKIP_REFRESH_PATH    = "1"
        STUB_ORDER_LOG               = $orderLog
        STUB_INSTALL_LOG             = $instLog
        STUB_CODEX_LOG               = $codexLog
        STUB_WINGET_LOG              = $wingetLog
        STUB_NPM_LOG                 = $npmLog
        STUB_BUN_LOG                 = $bunLog
        STUB_SETUP_SCRIPT            = $setup
    }
    foreach ($k in $ExtraEnv.Keys) { $vars[$k] = $ExtraEnv[$k] }

    $saved = @{}
    foreach ($k in $vars.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        Set-TestEnvVar $k $vars[$k]
    }
    try {
        if ($StrictNativeEap) {
            $wrapper = Join-Path $c "strict-eap-wrapper.ps1"
            $wrapBody = @'
$ErrorActionPreference = 'Stop'
if (Test-Path Variable:\PSNativeCommandUseErrorActionPreference) {
    $PSNativeCommandUseErrorActionPreference = $true
}
& $env:STUB_SETUP_SCRIPT @args
$childRc = $LASTEXITCODE
$eapOk = ($ErrorActionPreference -eq 'Stop')
$nativeOk = (-not (Test-Path Variable:\PSNativeCommandUseErrorActionPreference)) -or ($PSNativeCommandUseErrorActionPreference -eq $true)
Write-Output "STRICT_EAP_RESTORED=$eapOk STRICT_NATIVE_RESTORED=$nativeOk CHILD_RC=$childRc"
if (-not $eapOk -or -not $nativeOk) { exit 98 }
exit $childRc
'@
            Write-NoBom $wrapper $wrapBody
            $null | & $pwshExe -NoProfile -NonInteractive -File $wrapper @ScriptArgs *> (Join-Path $c "out")
        } else {
            $null | & $pwshExe -NoProfile -NonInteractive -File $setup @ScriptArgs *> (Join-Path $c "out")
        }
        Write-NoBom (Join-Path $c "rc") "$LASTEXITCODE"
    } finally {
        foreach ($k in $saved.Keys) { Set-TestEnvVar $k $saved[$k] }
    }
    return $c
}

function Rc($c) { [IO.File]::ReadAllText((Join-Path $c "rc")).Trim() }
function Rows($c) { @([IO.File]::ReadAllLines((Join-Path $c "summary")) | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ }) }
function HasRow($c, [string]$Row) { (Rows $c) -contains $Row }
function RowLike($c, [string]$Pattern) { [bool](@(Rows $c) | Where-Object { $_ -match $Pattern }) }
function FileText($p) { if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { "" } }

try {
    # --- 1. Fresh install ----------------------------------------------------
    $c = Run-CodexCase -Name "fresh-install"
    Check "fresh-install: exit 0" ((Rc $c) -eq "0")
    Check "fresh-install: install.ps1 ran with CODEX_NON_INTERACTIVE=1" ((FileText (Join-Path $c "install.calls")) -match 'install\.ps1 CODEX_NON_INTERACTIVE=1')
    Check "fresh-install: OK|codex|0.180.0 emitted" (HasRow $c "OK|codex|0.180.0")
    Check "fresh-install: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 2. Outdated rerun upgrade -------------------------------------------
    $c = Run-CodexCase -Name "upgrade-outdated" -ExistingVer "0.177.4" -UpgMode "upgrade" -UpgTarget "0.180.0"
    Check "upgrade-outdated: exit 0" ((Rc $c) -eq "0")
    Check "upgrade-outdated: codex update invoked" ((FileText (Join-Path $c "codex.calls")) -match '(?m)^update\r?$')
    Check "upgrade-outdated: OK|codex|0.180.0 emitted" (HasRow $c "OK|codex|0.180.0")
    Check "upgrade-outdated: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 3. Already up-to-date idempotency -----------------------------------
    $c = Run-CodexCase -Name "uptodate" -ExistingVer "0.180.0" -UpgMode "uptodate" -UpgTarget "0.180.0"
    Check "uptodate: exit 0" ((Rc $c) -eq "0")
    Check "uptodate: codex update invoked" ((FileText (Join-Path $c "codex.calls")) -match '(?m)^update\r?$')
    Check "uptodate: OK|codex|0.180.0 emitted" (HasRow $c "OK|codex|0.180.0")
    Check "uptodate: zero WARN and zero ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 4. Upgrade failure on allowed version (>= 0.39.0) -> WARN + OK ------
    $c = Run-CodexCase -Name "upgrade-fail-allowed-ver" -ExistingVer "0.179.0" -UpgMode "fail"
    Check "upgrade-fail-allowed-ver: exit 0 (Standard 3 fallback)" ((Rc $c) -eq "0")
    Check "upgrade-fail-allowed-ver: WARN codex update failed" (RowLike $c '^WARN\|codex\|codex update failed')
    Check "upgrade-fail-allowed-ver: OK|codex|0.179.0 emitted" (HasRow $c "OK|codex|0.179.0")
    Check "upgrade-fail-allowed-ver: no ERROR rows" (-not (RowLike $c '^ERROR\|'))

    # --- 5. Upgrade failure on blocked version (< 0.39.0) -> ERROR, no OK ----
    $c = Run-CodexCase -Name "upgrade-fail-blocked-ver" -ExistingVer "0.38.0" -UpgMode "fail"
    Check "upgrade-fail-blocked-ver: exit 1" ((Rc $c) -eq "1")
    Check "upgrade-fail-blocked-ver: ERROR blocked version" (RowLike $c '^ERROR\|codex\|codex update failed on blocked version')
    Check "upgrade-fail-blocked-ver: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "upgrade-fail-blocked-ver: no OK emitted" (-not (RowLike $c '^OK\|codex\|'))

    # --- 6. Blocked version installed (0.38.0 <= 0.38.0) -> ERROR + ACTION ---
    $c = Run-CodexCase -Name "blocked-version-install" -TargetVer "0.38.0"
    Check "blocked-version-install: exit 1" ((Rc $c) -eq "1")
    Check "blocked-version-install: ERROR blocked version" (RowLike $c '^ERROR\|codex\|blocked version \(0\.38\.0 < 0\.39\.0\)\|')
    Check "blocked-version-install: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "blocked-version-install: no OK emitted" (-not (RowLike $c '^OK\|codex\|'))

    # --- 7. Exact minVersion boundary (0.39.0) -> PASS -----------------------
    $c = Run-CodexCase -Name "min-version-boundary" -TargetVer "0.39.0"
    Check "min-version-boundary: exit 0" ((Rc $c) -eq "0")
    Check "min-version-boundary: OK|codex|0.39.0 emitted" (HasRow $c "OK|codex|0.39.0")

    # --- 8. Non-preferred WinGet OpenAI.Codex -> install-first + preserve daemon
    $c = Run-CodexCase -Name "migrate-winget" -WingetVer "0.176.0" -SeedAppServerDaemon $true
    $orderLines = @((FileText (Join-Path $c "order.log")) -split "`r?`n")
    $instIdx = -1; $uninstIdx = -1
    for ($k = 0; $k -lt $orderLines.Count; $k++) {
        if ($instIdx -lt 0 -and $orderLines[$k] -eq "install.ps1") { $instIdx = $k }
        if ($uninstIdx -lt 0 -and $orderLines[$k] -match '^winget uninstall .*OpenAI\.Codex') { $uninstIdx = $k }
    }
    Check "migrate-winget: exit 0" ((Rc $c) -eq "0")
    Check "migrate-winget: install.ps1 ran BEFORE winget uninstall" ($instIdx -ge 0 -and $uninstIdx -gt $instIdx)
    Check "migrate-winget: passes --disable-interactivity to winget uninstall" ((FileText (Join-Path $c "winget.calls")) -match 'uninstall .*--disable-interactivity')
    Check "migrate-winget: app-server-daemon preserved" (Test-Path -LiteralPath (Join-Path $c "home\.codex\packages\app-server-daemon\current\bin\codex.exe"))
    Check "migrate-winget: WARN + OK|codex|0.180.0 + no ERROR" ((RowLike $c '^WARN\|codex\|') -and (HasRow $c "OK|codex|0.180.0") -and (-not (RowLike $c '^ERROR\|')))

    # --- 9. Non-preferred npm @openai/codex -> install-first -----------------
    $c = Run-CodexCase -Name "migrate-npm" -NpmVer "0.176.0"
    $orderLines = @((FileText (Join-Path $c "order.log")) -split "`r?`n")
    $instIdx = -1; $uninstIdx = -1
    for ($k = 0; $k -lt $orderLines.Count; $k++) {
        if ($instIdx -lt 0 -and $orderLines[$k] -eq "install.ps1") { $instIdx = $k }
        if ($uninstIdx -lt 0 -and $orderLines[$k] -eq "npm uninstall -g @openai/codex") { $uninstIdx = $k }
    }
    Check "migrate-npm: exit 0" ((Rc $c) -eq "0")
    Check "migrate-npm: install.ps1 ran BEFORE npm uninstall" ($instIdx -ge 0 -and $uninstIdx -gt $instIdx)
    Check "migrate-npm: old npm shim removed" (-not (Test-Path -LiteralPath (Join-Path $c "npm-global\codex.cmd")))
    Check "migrate-npm: WARN + OK|codex|0.180.0 + no ERROR" ((RowLike $c '^WARN\|codex\|') -and (HasRow $c "OK|codex|0.180.0") -and (-not (RowLike $c '^ERROR\|')))

    # --- 10. Non-preferred bun @openai/codex -> install-first ----------------
    $c = Run-CodexCase -Name "migrate-bun" -BunVer "0.176.0"
    $orderLines = @((FileText (Join-Path $c "order.log")) -split "`r?`n")
    $instIdx = -1; $uninstIdx = -1
    for ($k = 0; $k -lt $orderLines.Count; $k++) {
        if ($instIdx -lt 0 -and $orderLines[$k] -eq "install.ps1") { $instIdx = $k }
        if ($uninstIdx -lt 0 -and $orderLines[$k] -eq "bun remove -g @openai/codex") { $uninstIdx = $k }
    }
    Check "migrate-bun: exit 0" ((Rc $c) -eq "0")
    Check "migrate-bun: install.ps1 ran BEFORE bun remove" ($instIdx -ge 0 -and $uninstIdx -gt $instIdx)
    Check "migrate-bun: old bun shim removed" (-not (Test-Path -LiteralPath (Join-Path $c "bun-home\bin\codex.cmd")))
    Check "migrate-bun: WARN + OK|codex|0.180.0 + no ERROR" ((RowLike $c '^WARN\|codex\|') -and (HasRow $c "OK|codex|0.180.0") -and (-not (RowLike $c '^ERROR\|')))

    # --- 11. Install failure during migration preserves old npm --------------
    $c = Run-CodexCase -Name "migrate-install-fail-keeps-old" -NpmVer "0.176.0" -InstallRc 1
    Check "migrate-install-fail-keeps-old: exit 1" ((Rc $c) -eq "1")
    Check "migrate-install-fail-keeps-old: npm uninstall NOT called" ((FileText (Join-Path $c "npm.calls")) -notmatch 'uninstall')
    Check "migrate-install-fail-keeps-old: old npm shim intact" (Test-Path -LiteralPath (Join-Path $c "npm-global\codex.cmd"))
    Check "migrate-install-fail-keeps-old: ERROR recorded, no OK" ((RowLike $c '^ERROR\|codex\|') -and (-not (RowLike $c '^OK\|codex\|')))

    # --- 12. Unknown shadow binary -> never deleted, ERROR shadowed ----------
    $c = Run-CodexCase -Name "unknown-source-shadow" -ShadowVer "0.170.0"
    Check "unknown-source-shadow: exit 1" ((Rc $c) -eq "1")
    Check "unknown-source-shadow: shadow binary NOT deleted" (Test-Path -LiteralPath (Join-Path $c "custom-bin\codex.cmd"))
    Check "unknown-source-shadow: ERROR shadowed recorded" (RowLike $c '^ERROR\|codex\|shadowed\|')
    Check "unknown-source-shadow: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "unknown-source-shadow: no OK emitted" (-not (RowLike $c '^OK\|codex\|'))

    # --- 13. Windows pre-junction legacy flat bin dir -> safe backup + install
    $c = Run-CodexCase -Name "legacy-flat-bin-migrate" -LegacyFlatBin $true
    $codexParent = Join-Path $c "localappdata\Programs\OpenAI\Codex"
    $bakDirs = @(Get-ChildItem -LiteralPath $codexParent -Directory -Filter "bin.bak.*")
    $binItem = Get-Item -LiteralPath (Join-Path $codexParent "bin") -Force -ErrorAction SilentlyContinue
    Check "legacy-flat-bin-migrate: exit 0" ((Rc $c) -eq "0")
    Check "legacy-flat-bin-migrate: legacy flat dir backed up to bin.bak.<UTC>" ($bakDirs.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $bakDirs[0].FullName "legacy-marker.txt")))
    Check "legacy-flat-bin-migrate: new bin is a ReparsePoint junction" ($null -ne $binItem -and [bool]($binItem.Attributes -band [IO.FileAttributes]::ReparsePoint))
    Check "legacy-flat-bin-migrate: WARN + OK|codex|0.180.0 + no ERROR" ((RowLike $c '^WARN\|codex\|') -and (HasRow $c "OK|codex|0.180.0") -and (-not (RowLike $c '^ERROR\|')))

    # --- 13b. Legacy flat bin dir + standalone binary on PATH -> backup + install
    $c = Run-CodexCase -Name "legacy-flat-bin-standalone-path" -LegacyFlatBin $true -StandaloneOnPath $true
    $codexParent = Join-Path $c "localappdata\Programs\OpenAI\Codex"
    $bakDirs = @(Get-ChildItem -LiteralPath $codexParent -Directory -Filter "bin.bak.*")
    $binItem = Get-Item -LiteralPath (Join-Path $codexParent "bin") -Force -ErrorAction SilentlyContinue
    Check "legacy-flat-bin-standalone-path: exit 0" ((Rc $c) -eq "0")
    Check "legacy-flat-bin-standalone-path: legacy flat dir backed up to bin.bak.<UTC>" ($bakDirs.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $bakDirs[0].FullName "legacy-marker.txt")))
    Check "legacy-flat-bin-standalone-path: routed to install.ps1 instead of codex update" (((FileText (Join-Path $c "install.calls")) -match 'install\.ps1 CODEX_NON_INTERACTIVE=1') -and ((FileText (Join-Path $c "codex.calls")) -notmatch '(?m)^update\r?$'))
    Check "legacy-flat-bin-standalone-path: new bin is a ReparsePoint junction" ($null -ne $binItem -and [bool]($binItem.Attributes -band [IO.FileAttributes]::ReparsePoint))
    Check "legacy-flat-bin-standalone-path: WARN + OK|codex|0.180.0 + no ERROR" ((RowLike $c '^WARN\|codex\|') -and (HasRow $c "OK|codex|0.180.0") -and (-not (RowLike $c '^ERROR\|')))

    # --- 14. Legacy flat bin dir in -DryRun -> untouched ---------------------
    $c = Run-CodexCase -Name "legacy-flat-bin-dryrun" -LegacyFlatBin $true -InstallRc 1 -ScriptArgs @("-DryRun")
    $codexParent = Join-Path $c "localappdata\Programs\OpenAI\Codex"
    $bakDirs = @(Get-ChildItem -LiteralPath $codexParent -Directory -Filter "bin.bak.*" -ErrorAction SilentlyContinue)
    Check "legacy-flat-bin-dryrun: exit 0" ((Rc $c) -eq "0")
    Check "legacy-flat-bin-dryrun: no backup created in dry-run" ($bakDirs.Count -eq 0)
    Check "legacy-flat-bin-dryrun: flat dir preserved" (Test-Path -LiteralPath (Join-Path $codexParent "bin\legacy-marker.txt"))
    Check "legacy-flat-bin-dryrun: installer NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "install.calls"))))

    # --- 15. Auth not logged in (stderr output, exit 1, empty stdout) --------
    $c = Run-CodexCase -Name "auth-not-logged-in-stderr" -ExistingVer "0.180.0" -AuthRc 1
    Check "auth-not-logged-in-stderr: exit 0 (warning only)" ((Rc $c) -eq "0")
    Check "auth-not-logged-in-stderr: OK|codex|0.180.0 emitted" (HasRow $c "OK|codex|0.180.0")
    Check "auth-not-logged-in-stderr: WARN not authenticated" (RowLike $c '^WARN\|codex\|not authenticated -- run: codex login')
    Check "auth-not-logged-in-stderr: ACTION codex login" (RowLike $c '^ACTION\|\|codex login')
    Check "auth-not-logged-in-stderr: stderr logged to deploy.log" ((FileText (Join-Path $c "logs\deploy.log")) -match 'Not logged in')
    Check "auth-not-logged-in-stderr: no ERROR rows" (-not (RowLike $c '^ERROR\|'))

    # --- 16. Persistent PATH missing -> ERROR + ACTION -----------------------
    $c = Run-CodexCase -Name "persistent-path-missing" -PersistentPathMode "missing"
    Check "persistent-path-missing: exit 1" ((Rc $c) -eq "1")
    Check "persistent-path-missing: ERROR installed but not on PATH" (RowLike $c '^ERROR\|codex\|installed but not on PATH\|')
    Check "persistent-path-missing: ACTION emitted" (RowLike $c '^ACTION\|\|')

    # --- 17. Explicit empty AITOOLS_PERSISTENT_PATH=";" -> no host fallback --
    $c = Run-CodexCase -Name "persistent-path-empty" -PersistentPathMode "empty"
    Check "persistent-path-empty: exit 1" ((Rc $c) -eq "1")
    Check "persistent-path-empty: ERROR installed but not on PATH" (RowLike $c '^ERROR\|codex\|installed but not on PATH\|')
    Check "persistent-path-empty: no OK emitted" (-not (RowLike $c '^OK\|codex\|'))

    # --- 17b. Helper unit assertions (AST-extracted from scripts/setup-codex.ps1)
    $unitDir = Join-Path $tmpRoot "unit-helpers-hardening"
    New-Item -ItemType Directory -Path $unitDir -Force | Out-Null
    $script:C = $unitDir
    $unitScript = Join-Path $unitDir "run-unit.ps1"
    $unitOut = Join-Path $unitDir "out"
    $unitBody = @'
param([string]$SetupPath, [string]$WorkDir)
$ErrorActionPreference = 'Stop'
function LogDetail([string]$m) {}
$parseErrs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($SetupPath, [ref]$null, [ref]$parseErrs)
if ($parseErrs) { throw "parse error in $SetupPath" }
foreach ($fnName in @('Invoke-NativeCapture', 'Get-NormalizedDir', 'Test-InPersistentPath', 'Test-ProtectedDesktopCodex', 'Test-StandaloneCodexBinary')) {
    $fnAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
    if (-not $fnAst) { throw "missing function $fnName" }
    . ([scriptblock]::Create($fnAst.Extent.Text))
}

# 1. Explicit empty AITOOLS_PERSISTENT_PATH=";" MUST NOT fall back to host User/Machine PATH
$hostRaw = [Environment]::GetEnvironmentVariable("Path", "User") + ";" + [Environment]::GetEnvironmentVariable("Path", "Machine")
$hostEntry = @($hostRaw -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) | Select-Object -First 1
if (-not $hostEntry) { throw "expected at least one host persistent PATH entry" }
[Environment]::SetEnvironmentVariable("AITOOLS_PERSISTENT_PATH", [NullString]::Value)
$unsetMatch = Test-InPersistentPath $hostEntry
[Environment]::SetEnvironmentVariable("AITOOLS_PERSISTENT_PATH", ";")
$semiMatch = Test-InPersistentPath $hostEntry
[Environment]::SetEnvironmentVariable("AITOOLS_PERSISTENT_PATH", [NullString]::Value)
Write-Output "PERSIST_UNSET=$unsetMatch PERSIST_SEMI=$semiMatch"

# 2. Invoke-NativeCapture catches native launch exceptions and restores $null env vars via [NullString]::Value
[Environment]::SetEnvironmentVariable("AITOOLS_TEST_CAP_TEMP", [NullString]::Value)
$capRes = Invoke-NativeCapture -Command (Join-Path $WorkDir "nonexistent-binary-12345.exe") -EnvVars @{ AITOOLS_TEST_CAP_TEMP = "1" }
$capVarStillPresent = Test-Path Env:\AITOOLS_TEST_CAP_TEMP
$capEapRestored = ($ErrorActionPreference -eq 'Stop')
Write-Output "CAP_RC=$($capRes.ExitCode) CAP_HAS_MSG=$(-not [string]::IsNullOrWhiteSpace($capRes.Output)) CAP_VAR_REMOVED=$(-not $capVarStillPresent) CAP_EAP=$capEapRestored"

# 3. Test-StandaloneCodexBinary requires exact root or trailing backslash boundary
$CodexHomeDir = Join-Path $WorkDir "codex-home"
$StandaloneBinDir = Join-Path $WorkDir "local-bin"
$goodBin = Join-Path $CodexHomeDir "packages\standalone\current\bin\codex.exe"
$evilBin = Join-Path $CodexHomeDir "packages\standalone-evil\bin\codex.exe"
$goodOk = Test-StandaloneCodexBinary $goodBin
$evilOk = Test-StandaloneCodexBinary $evilBin
Write-Output "BOUNDARY_GOOD=$goodOk BOUNDARY_EVIL=$evilOk"
'@
    Write-NoBom $unitScript $unitBody
    $null | & $pwshExe -NoProfile -NonInteractive -File $unitScript -SetupPath $setup -WorkDir $unitDir *> $unitOut
    $unitRc = $LASTEXITCODE
    Write-NoBom (Join-Path $unitDir "rc") "$unitRc"
    $unitTxt = FileText $unitOut
    Check "persistent-path-empty: semicolon sentinel blocks host-registry PATH fallback" (($unitRc -eq 0) -and ($unitTxt -match 'PERSIST_UNSET=True PERSIST_SEMI=False'))
    Check "Invoke-NativeCapture: catches launch exception, returns rc=1 + message, restores EAP & NullString env" (($unitRc -eq 0) -and ($unitTxt -match 'CAP_RC=1 CAP_HAS_MSG=True CAP_VAR_REMOVED=True CAP_EAP=True'))
    Check "Test-StandaloneCodexBinary: rejects sibling prefix packages\standalone-evil while accepting packages\standalone\..." (($unitRc -eq 0) -and ($unitTxt -match 'BOUNDARY_GOOD=True BOUNDARY_EVIL=False'))

    # --- 18. Strict native EAP with non-zero codex login status --------------
    $c = Run-CodexCase -Name "strict-native-eap" -ExistingVer "0.180.0" -AuthRc 1 -StrictNativeEap $true
    Check "strict-native-eap: exit 0 under strict native EAP" ((Rc $c) -eq "0")
    Check "strict-native-eap: OK|codex|0.180.0 + WARN auth emitted" ((HasRow $c "OK|codex|0.180.0") -and (RowLike $c '^WARN\|codex\|not authenticated'))
    Check "strict-native-eap: no NativeCommandExitException" ((FileText (Join-Path $c "out")) -notmatch 'NativeCommandExitException')
    Check "strict-native-eap: caller EAP restored" ((FileText (Join-Path $c "out")) -match 'STRICT_EAP_RESTORED=True STRICT_NATIVE_RESTORED=True CHILD_RC=0')

    # --- 19. Strict native EAP with failing codex update on 0.179.0 ----------
    $c = Run-CodexCase -Name "strict-native-eap-upgfail" -ExistingVer "0.179.0" -UpgMode "fail" -StrictNativeEap $true
    Check "strict-native-eap-upgfail: exit 0" ((Rc $c) -eq "0")
    Check "strict-native-eap-upgfail: WARN + OK|codex|0.179.0" ((RowLike $c '^WARN\|codex\|codex update failed') -and (HasRow $c "OK|codex|0.179.0"))
    Check "strict-native-eap-upgfail: no NativeCommandExitException" ((FileText (Join-Path $c "out")) -notmatch 'NativeCommandExitException')
    Check "strict-native-eap-upgfail: caller EAP restored" ((FileText (Join-Path $c "out")) -match 'STRICT_EAP_RESTORED=True STRICT_NATIVE_RESTORED=True CHILD_RC=0')

    # --- 20. Dry-run fresh ---------------------------------------------------
    $c = Run-CodexCase -Name "dryrun-fresh" -InstallRc 1 -ScriptArgs @("-DryRun")
    Check "dryrun-fresh: exit 0" ((Rc $c) -eq "0")
    Check "dryrun-fresh: installer NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "install.calls"))))
    Check "dryrun-fresh: OK|codex|dry-run: would install" (HasRow $c "OK|codex|dry-run: would install")

    # --- 21. Dry-run existing via AITOOLS_DRY_RUN=1 --------------------------
    $c = Run-CodexCase -Name "dryrun-existing-env" -ExistingVer "0.180.0" -UpgMode "fail" -ExtraEnv @{ AITOOLS_DRY_RUN = "1" }
    Check "dryrun-existing-env: exit 0" ((Rc $c) -eq "0")
    Check "dryrun-existing-env: codex update NOT called" ((FileText (Join-Path $c "codex.calls")) -notmatch '(?m)^update\r?$')
    Check "dryrun-existing-env: OK|codex|dry-run: would upgrade" (HasRow $c "OK|codex|dry-run: would upgrade")

    # --- 22. -Help flag ------------------------------------------------------
    $c = Run-CodexCase -Name "cli-help" -InstallRc 1 -ScriptArgs @("-Help")
    Check "cli-help: exit 0" ((Rc $c) -eq "0")
    Check "cli-help: prints usage" ((FileText (Join-Path $c "out")) -match 'Usage:')
    Check "cli-help: installer NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "install.calls"))))
    Check "cli-help: no summary rows emitted" ((Rows $c).Count -eq 0)

    # --- 23. Zero UTF-8 BOM + CRLF on scripts/setup-codex.ps1 ----------------
    $script:C = $null
    $bytes = [IO.File]::ReadAllBytes($setup)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Check "nobom: scripts/setup-codex.ps1 has zero UTF-8 BOM" (-not $hasBom)
    $rawText = [IO.File]::ReadAllText($setup, $utf8NoBom)
    $hasBareLf = [regex]::IsMatch($rawText, '(?<!\r)\n')
    Check "crlf: scripts/setup-codex.ps1 uses CRLF line endings" (-not $hasBareLf)
} finally {
    Remove-TestTempRoot $tmpRoot
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
