# test-setup-opencode.ps1 -- isolated-HOME tests for scripts/setup-opencode.ps1
# on Windows (PowerShell 7).
#
# Cases (each runs under its own temp HOME, log dir, summary file,
# AITOOLS_SKIP_REFRESH_PATH=1, AITOOLS_PERSISTENT_PATH, and stubbed bin dir on
# PATH -- never touches real HOME, host registry PATH, or live OpenCode daemon):
#   help              -Help exits 0 and prints usage
#   dryrun-flag       -DryRun on fresh state -> exit 0, dry-run row, no npm install
#   dryrun-env        AITOOLS_DRY_RUN=1 on existing install -> exit 0, dry-run upgrade row
#   fresh-npm11       npm 11.21.3 -> npm install -g --allow-scripts=@opencode/cli @opencode/cli@latest
#   fresh-npm10       npm 10.9.2 -> npm install -g @opencode/cli@latest (no --allow-scripts)
#   v1-npm-collision  legacy V1 opencode-ai -> npm uninstall -g opencode-ai BEFORE install
#   outdated-upgrade  existing 2.6.6 -> npm install -g @opencode/cli@latest -> 2.7.0
#   uptodate          existing 2.7.0 -> npm install -g @opencode/cli@latest -> OK, zero WARN
#   winget-shadow     WinGet Anomaly.OpenCode + shadow binary outside npm prefix -> WARN + ERROR
#   winget-clean      WinGet Anomaly.OpenCode present while npm prefix wins PATH -> WARN + OK
#   minversion-fail   installed version 2.2.5 (< 2.2.6 CVE-2026-154438) -> exit 1 ERROR, no OK
#   semver-numeric    installed version 2.10.0 (>= 2.2.6 numeric) -> exit 0 OK
#   daemon-stale      running daemon 2.6.7 < CLI 2.7.0 -> WARN + ACTION, never restart/stop
#   auth-empty        opencode auth list --format json returns [] -> WARN + ACTION, never auth export
#   nonpm             missing npm -> exit 1 ERROR + ACTION
#   nopath            npm install succeeds but opencode not on PATH -> exit 1 ERROR + ACTION
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/opencode/test-setup-opencode.sh).
# Usage: pwsh -NoProfile -File tests/opencode/test-setup-opencode.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/opencode/test-setup-opencode.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$setup = Join-Path $root "scripts\setup-opencode.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("opencode-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpRoot | Out-Null
$pwshExe = (Get-Process -Id $PID).Path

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
            foreach ($f in @("summary", "out")) {
                $p = Join-Path $script:C $f
                if (Test-Path -LiteralPath $p) {
                    Write-Output "      | -- $f"
                    (Get-Content -LiteralPath $p -Tail 20) | ForEach-Object { Write-Output ("      | " + ($_ -replace "`e\[[0-9;]*m", "")) }
                }
            }
        }
    }
}

# Write a cmd.exe stub for opencode using flat goto labels (no parentheses around exit /b).
function New-OpencodeStub {
    param(
        [string]$Dir,
        [string]$VerOut = "opencode v2.7.0",
        [string]$DaemonMode = "match",
        [string]$AuthMode = "connected"
    )
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $cmdPath = Join-Path $Dir "opencode.cmd"
    $daemonVer = "2.7.0"
    if ($DaemonMode -match '^stale:(.+)$') {
        $daemonVer = $Matches[1]
    } elseif ($VerOut -match '(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])') {
        $daemonVer = $Matches[1]
    }
    $content = @"
@echo off
if not "%STUB_OPENCODE_LOG%"=="" >>"%STUB_OPENCODE_LOG%" echo %*
if "%1"=="--version" goto do_ver
if "%1"=="service" goto do_service
if "%1"=="auth" goto do_auth
exit /b 0

:do_ver
echo $VerOut
exit /b 0

:do_service
if "%2"=="status" goto do_svc_status
if "%2"=="restart" goto do_svc_forbidden
if "%2"=="stop" goto do_svc_forbidden
exit /b 0

:do_svc_status
if "$DaemonMode"=="stopped" goto svc_stopped
if "$DaemonMode"=="err" goto svc_err
echo Status: running
echo URL: http://127.0.0.1:49374
echo Version: $daemonVer
exit /b 0

:svc_stopped
echo Status: stopped
exit /b 0

:svc_err
echo service not configured 1>&2
exit /b 1

:do_svc_forbidden
echo FORBIDDEN_DAEMON_MUTATION 1>&2
exit /b 99

:do_auth
if "%2"=="list" goto do_auth_list
if "%2"=="export" goto do_auth_forbidden
exit /b 0

:do_auth_list
if "$AuthMode"=="empty" goto auth_empty
if "$AuthMode"=="empty_obj" goto auth_empty_obj
if "$AuthMode"=="empty_conns" goto auth_empty_conns
if "$AuthMode"=="err" goto auth_err
echo [{"id":"openai","name":"OpenAI","connections":[{"id":"default"}]}]
exit /b 0

:auth_empty
echo []
exit /b 0

:auth_empty_obj
echo {}
exit /b 0

:auth_empty_conns
echo [{"id":"openai","name":"OpenAI","connections":[]}]
exit /b 0

:auth_err
echo auth store unreadable 1>&2
exit /b 1

:do_auth_forbidden
echo FORBIDDEN_AUTH_EXPORT 1>&2
exit /b 99
"@
    [IO.File]::WriteAllText($cmdPath, $content, [Text.UTF8Encoding]::new($false))
}

# Write a cmd.exe stub for node --version.
function New-NodeStub {
    param(
        [string]$BinDir,
        [string]$NodeVersion = "v22.14.0"
    )
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
    $cmdPath = Join-Path $BinDir "node.cmd"
    $content = @"
@echo off
if "%1"=="--version" goto do_ver
if "%1"=="-v" goto do_ver
exit /b 0

:do_ver
echo $NodeVersion
exit /b 0
"@
    [IO.File]::WriteAllText($cmdPath, $content, [Text.UTF8Encoding]::new($false))
}

# Write a stateful npm.cmd stub using flat goto labels.
function New-NpmStub {
    param(
        [string]$BinDir,
        [string]$NpmPrefix,
        [string]$NpmVersion = "11.21.3",
        [string]$NodeVersion = "v22.14.0",
        [string]$InstallVerOut = "opencode v2.7.0",
        [string]$DaemonMode = "match",
        [string]$AuthMode = "connected",
        [bool]$DryFail = $false,
        [bool]$NoBin = $false,
        [bool]$SkipNodeStub = $false
    )
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
    New-Item -ItemType Directory -Path $NpmPrefix -Force | Out-Null
    if (-not $SkipNodeStub) {
        New-NodeStub -BinDir $BinDir -NodeVersion $NodeVersion
    }
    $cmdPath = Join-Path $BinDir "npm.cmd"
    $tmplDir = Join-Path $BinDir "_tmpl"
    New-OpencodeStub -Dir $tmplDir -VerOut $InstallVerOut -DaemonMode $DaemonMode -AuthMode $AuthMode
    $tmplCmd = Join-Path $tmplDir "opencode.cmd"
    $dryFlag = if ($DryFail) { "1" } else { "0" }
    $noBinFlag = if ($NoBin) { "1" } else { "0" }
    $content = @"
@echo off
if not "%STUB_NPM_LOG%"=="" >>"%STUB_NPM_LOG%" echo %*
if "%1"=="--version" goto do_ver
if "%1"=="prefix" goto do_prefix
if "%1"=="list" goto do_list
if "%1"=="uninstall" goto do_uninstall
if "%1"=="install" goto do_install
exit /b 0

:do_ver
echo $NpmVersion
exit /b 0

:do_prefix
echo $NpmPrefix
exit /b 0

:do_list
echo %* | findstr /C:"opencode-ai" >nul
if not errorlevel 1 goto list_v1
echo %* | findstr /C:"@opencode/cli" >nul
if not errorlevel 1 goto list_v2
exit /b 1

:list_v1
if exist "%STUB_NPM_STATE%\has_v1" goto list_v1_yes
echo $NpmPrefix
echo +-- (empty)
exit /b 1

:list_v1_yes
echo $NpmPrefix
echo +-- opencode-ai@1.19.6
exit /b 0

:list_v2
if exist "%STUB_NPM_STATE%\has_v2" goto list_v2_yes
echo $NpmPrefix
echo +-- (empty)
exit /b 1

:list_v2_yes
echo $NpmPrefix
echo +-- @opencode/cli@2.7.0
exit /b 0

:do_uninstall
if "$dryFlag"=="1" goto fail_dry
echo %* | findstr /C:"opencode-ai" >nul
if not errorlevel 1 goto uninst_v1
exit /b 1

:uninst_v1
if exist "%STUB_NPM_STATE%\has_v1" del /F /Q "%STUB_NPM_STATE%\has_v1"
if exist "$NpmPrefix\opencode.cmd" del /F /Q "$NpmPrefix\opencode.cmd"
echo removed 1 package
exit /b 0

:do_install
if "$dryFlag"=="1" goto fail_dry
if exist "%STUB_NPM_STATE%\has_v1" goto fail_eexist
echo ok>"%STUB_NPM_STATE%\has_v2"
if "$noBinFlag"=="1" goto install_done
copy /Y "$tmplCmd" "$NpmPrefix\opencode.cmd" >nul
:install_done
echo added 2 packages in 2s
exit /b 0

:fail_eexist
echo npm error code EEXIST 1>&2
echo npm error File exists: $NpmPrefix\opencode.cmd 1>&2
exit /b 1

:fail_dry
echo npm should not run in dry-run 1>&2
exit /b 99
"@
    [IO.File]::WriteAllText($cmdPath, $content, [Text.UTF8Encoding]::new($false))
}

function New-WingetStub([string]$BinDir, [bool]$HasAnomaly) {
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
    $cmdPath = Join-Path $BinDir "winget.cmd"
    $flag = if ($HasAnomaly) { "1" } else { "0" }
    $content = @"
@echo off
if not "%STUB_WINGET_LOG%"=="" >>"%STUB_WINGET_LOG%" echo %*
if "$flag"=="1" goto has_pkg
echo No installed package found matching input criteria.
exit /b 1

:has_pkg
echo Name      Id               Version Source
echo OpenCode  Anomaly.OpenCode 2.7.0   winget
exit /b 0
"@
    [IO.File]::WriteAllText($cmdPath, $content, [Text.UTF8Encoding]::new($false))
}

function Run-Case {
    param(
        [string]$Name,
        [string[]]$ScriptArgs = @(),
        [hashtable]$Env = @{},
        [string[]]$ExtraPathBefore = @(),
        [string[]]$ExtraPathAfter = @(),
        [bool]$IncludeNpmPrefixInPath = $true
    )
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    foreach ($d in @("home", "logs", "bin", "npmprefix", "npmstate")) {
        New-Item -ItemType Directory -Path (Join-Path $c $d) -Force | Out-Null
    }
    $pwshDir = Split-Path -Parent $pwshExe
    $sys32 = Join-Path $env:SystemRoot "System32"
    $pathParts = @()
    $pathParts += $ExtraPathBefore
    if ($IncludeNpmPrefixInPath) { $pathParts += (Join-Path $c "npmprefix") }
    $pathParts += (Join-Path $c "bin")
    $pathParts += $ExtraPathAfter
    $pathParts += @($pwshDir, $sys32)
    $runPath = ($pathParts | Where-Object { $_ }) -join ";"

    $vars = @{
        HOME = (Join-Path $c "home")
        USERPROFILE = (Join-Path $c "home")
        AITOOLS_LOG_DIR = (Join-Path $c "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $c "summary")
        AITOOLS_DRY_RUN = $null
        AITOOLS_SKIP_REFRESH_PATH = "1"
        AITOOLS_PERSISTENT_PATH = $runPath
        STUB_NPM_LOG = (Join-Path $c "npm.calls")
        STUB_NPM_STATE = (Join-Path $c "npmstate")
        STUB_OPENCODE_LOG = (Join-Path $c "opencode.calls")
        STUB_WINGET_LOG = (Join-Path $c "winget.calls")
        PATH = $runPath
    }
    foreach ($k in $Env.Keys) { $vars[$k] = $Env[$k] }
    [IO.File]::WriteAllText($vars.AITOOLS_SUMMARY_FILE, "")
    $saved = @{}
    foreach ($k in $vars.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $vars[$k])
    }
    try {
        $null | & $pwshExe -NoProfile -NonInteractive -File $setup @ScriptArgs *> (Join-Path $c "out")
        [IO.File]::WriteAllText((Join-Path $c "rc"), "$LASTEXITCODE")
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    return $c
}

function Rc($c) { [IO.File]::ReadAllText((Join-Path $c "rc")).Trim() }
function Rows($c) { @([IO.File]::ReadAllLines((Join-Path $c "summary")) | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ }) }
function HasRow($c, [string]$Row) { (Rows $c) -contains $Row }
function RowLike($c, [string]$Pattern) { [bool](@(Rows $c) | Where-Object { $_ -match $Pattern }) }
function FileText($p) { if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { "" } }

try {
    # --- 1. -Help ------------------------------------------------------------
    $c = Run-Case -Name "help" -ScriptArgs @("-Help")
    Check "help: exit 0" ((Rc $c) -eq "0")
    Check "help: prints usage" ((FileText (Join-Path $c "out")) -match 'setup-opencode\.ps1' -and (FileText (Join-Path $c "out")) -match '-DryRun')

    # --- 2. Dry run (-DryRun and AITOOLS_DRY_RUN=1) --------------------------
    $d1 = Join-Path $tmpRoot "dryrun-flag\bin"
    $p1 = Join-Path $tmpRoot "dryrun-flag\npmprefix"
    New-NpmStub -BinDir $d1 -NpmPrefix $p1 -DryFail $true
    $c = Run-Case -Name "dryrun-flag" -ScriptArgs @("-DryRun")
    Check "dryrun -DryRun: exit 0" ((Rc $c) -eq "0")
    Check "dryrun -DryRun: OK dry-run would install" (HasRow $c "OK|opencode|dry-run: would install")
    Check "dryrun -DryRun: npm install NOT called" (-not ((FileText (Join-Path $c "npm.calls")) -match '(?m)^(install|uninstall) '))

    $d2 = Join-Path $tmpRoot "dryrun-env\bin"
    $p2 = Join-Path $tmpRoot "dryrun-env\npmprefix"
    New-NpmStub -BinDir $d2 -NpmPrefix $p2 -DryFail $true
    New-OpencodeStub -Dir $p2 -VerOut "opencode v2.6.6"
    $c = Run-Case -Name "dryrun-env" -Env @{ AITOOLS_DRY_RUN = "1" }
    Check "dryrun AITOOLS_DRY_RUN=1: exit 0" ((Rc $c) -eq "0")
    Check "dryrun AITOOLS_DRY_RUN=1: OK dry-run would upgrade" (HasRow $c "OK|opencode|dry-run: would upgrade")
    Check "dryrun AITOOLS_DRY_RUN=1: npm install NOT called" (-not ((FileText (Join-Path $c "npm.calls")) -match '(?m)^(install|uninstall) '))

    # --- 3. Fresh install on npm 11+ (passes --allow-scripts=@opencode/cli) --
    $d3 = Join-Path $tmpRoot "fresh-npm11\bin"
    $p3 = Join-Path $tmpRoot "fresh-npm11\npmprefix"
    New-NpmStub -BinDir $d3 -NpmPrefix $p3 -NpmVersion "11.21.3"
    $c = Run-Case -Name "fresh-npm11"
    Check "fresh-npm11: exit 0" ((Rc $c) -eq "0")
    Check "fresh-npm11: passed --allow-scripts=@opencode/cli" ((FileText (Join-Path $c "npm.calls")) -match 'install -g --allow-scripts=@opencode/cli @opencode/cli@latest')
    Check "fresh-npm11: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")
    Check "fresh-npm11: zero WARN or ERROR" (-not (RowLike $c '^(WARN|ERROR)\|'))
    Check "fresh-npm11: auth list --format json invoked" ((FileText (Join-Path $c "opencode.calls")) -match '(?m)^auth list --format json\s*$')
    Check "fresh-npm11: auth export NEVER invoked" (-not ((FileText (Join-Path $c "opencode.calls")) -match 'auth export'))
    Check "fresh-npm11: service restart/stop NEVER invoked" (-not ((FileText (Join-Path $c "opencode.calls")) -match '(?m)^service (restart|stop)'))

    # --- 4. Fresh install on npm < 11 (omits --allow-scripts) ----------------
    $d4 = Join-Path $tmpRoot "fresh-npm10\bin"
    $p4 = Join-Path $tmpRoot "fresh-npm10\npmprefix"
    New-NpmStub -BinDir $d4 -NpmPrefix $p4 -NpmVersion "10.9.2"
    $c = Run-Case -Name "fresh-npm10"
    Check "fresh-npm10: exit 0" ((Rc $c) -eq "0")
    Check "fresh-npm10: ran npm install -g @opencode/cli@latest without --allow-scripts" ((FileText (Join-Path $c "npm.calls")) -match '(?m)^install -g @opencode/cli@latest\s*$')
    Check "fresh-npm10: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")

    # --- 5. Legacy V1 npm opencode-ai collision -> uninstall BEFORE install --
    $d5 = Join-Path $tmpRoot "v1-npm-collision\bin"
    $p5 = Join-Path $tmpRoot "v1-npm-collision\npmprefix"
    $s5 = Join-Path $tmpRoot "v1-npm-collision\npmstate"
    New-Item -ItemType Directory -Path $s5 -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $s5 "has_v1"), "1")
    New-NpmStub -BinDir $d5 -NpmPrefix $p5 -NpmVersion "11.21.3"
    New-OpencodeStub -Dir $p5 -VerOut "1.19.6" -DaemonMode "stopped"
    $c = Run-Case -Name "v1-npm-collision"
    $npmLog5 = FileText (Join-Path $c "npm.calls")
    $uIdx = $npmLog5.IndexOf("uninstall -g opencode-ai")
    $iIdx = $npmLog5.IndexOf("install -g --allow-scripts=@opencode/cli @opencode/cli@latest")
    Check "v1-npm-collision: exit 0" ((Rc $c) -eq "0")
    Check "v1-npm-collision: uninstalled opencode-ai BEFORE install" ($uIdx -ge 0 -and $iIdx -gt $uIdx)
    Check "v1-npm-collision: emitted WARN" (RowLike $c '^WARN\|opencode\|')
    Check "v1-npm-collision: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")

    # --- 6. Outdated rerun upgrade (2.6.6 -> 2.7.0) --------------------------
    $d6 = Join-Path $tmpRoot "outdated-upgrade\bin"
    $p6 = Join-Path $tmpRoot "outdated-upgrade\npmprefix"
    $s6 = Join-Path $tmpRoot "outdated-upgrade\npmstate"
    New-Item -ItemType Directory -Path $s6 -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $s6 "has_v2"), "1")
    New-NpmStub -BinDir $d6 -NpmPrefix $p6 -NpmVersion "11.21.3" -InstallVerOut "opencode v2.7.0"
    New-OpencodeStub -Dir $p6 -VerOut "opencode v2.6.6"
    $c = Run-Case -Name "outdated-upgrade"
    Check "outdated-upgrade: exit 0" ((Rc $c) -eq "0")
    Check "outdated-upgrade: npm install @opencode/cli@latest invoked" ((FileText (Join-Path $c "npm.calls")) -match 'install -g --allow-scripts=@opencode/cli @opencode/cli@latest')
    Check "outdated-upgrade: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")
    Check "outdated-upgrade: zero WARN or ERROR" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 7. Already latest (2.7.0) -------------------------------------------
    $d7 = Join-Path $tmpRoot "uptodate\bin"
    $p7 = Join-Path $tmpRoot "uptodate\npmprefix"
    $s7 = Join-Path $tmpRoot "uptodate\npmstate"
    New-Item -ItemType Directory -Path $s7 -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $s7 "has_v2"), "1")
    New-NpmStub -BinDir $d7 -NpmPrefix $p7 -NpmVersion "11.21.3" -InstallVerOut "opencode v2.7.0"
    New-OpencodeStub -Dir $p7 -VerOut "opencode v2.7.0"
    $c = Run-Case -Name "uptodate"
    Check "uptodate: exit 0" ((Rc $c) -eq "0")
    Check "uptodate: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")
    Check "uptodate: zero WARN or ERROR" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 8. WinGet non-preferred channel shadowing npm prefix ----------------
    $d8 = Join-Path $tmpRoot "winget-shadow\bin"
    $p8 = Join-Path $tmpRoot "winget-shadow\npmprefix"
    $wg8 = Join-Path $tmpRoot "winget-shadow\wingetlinks"
    New-NpmStub -BinDir $d8 -NpmPrefix $p8 -NpmVersion "11.21.3"
    New-WingetStub -BinDir $d8 -HasAnomaly $true
    New-OpencodeStub -Dir $wg8 -VerOut "opencode v2.6.6" -DaemonMode "stopped"
    $c = Run-Case -Name "winget-shadow" -ExtraPathBefore @($wg8)
    Check "winget-shadow: exit 1 (shadowed)" ((Rc $c) -eq "1")
    Check "winget-shadow: emitted non-preferred WARN" (RowLike $c '^WARN\|opencode\|')
    Check "winget-shadow: ran install-first @opencode/cli@latest" ((FileText (Join-Path $c "npm.calls")) -match 'install -g --allow-scripts=@opencode/cli @opencode/cli@latest')
    Check "winget-shadow: ERROR shadowed (never silent false-OK)" (RowLike $c '^ERROR\|opencode\|shadowed\|')
    Check "winget-shadow: no OK row emitted" (-not (RowLike $c '^OK\|opencode\|'))

    # --- 9. WinGet non-preferred present while npm prefix wins PATH ----------
    $d9 = Join-Path $tmpRoot "winget-clean\bin"
    $p9 = Join-Path $tmpRoot "winget-clean\npmprefix"
    New-NpmStub -BinDir $d9 -NpmPrefix $p9 -NpmVersion "11.21.3"
    New-OpencodeStub -Dir $p9 -VerOut "opencode v2.7.0"
    New-WingetStub -BinDir $d9 -HasAnomaly $true
    $c = Run-Case -Name "winget-clean"
    Check "winget-clean: exit 0" ((Rc $c) -eq "0")
    Check "winget-clean: emitted WinGet WARN" (RowLike $c '^WARN\|opencode\|.*Anomaly\.OpenCode')
    Check "winget-clean: emitted WinGet uninstall ACTION" (RowLike $c '^ACTION\|\|winget uninstall Anomaly\.OpenCode')
    Check "winget-clean: does NOT falsely claim Migrated on npm rerun" (-not ((FileText (Join-Path $c "out")) -match 'Migrated to official npm channel'))
    Check "winget-clean: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")

    # --- 10. minVersion < 2.2.6 (CVE-2026-154438) & semver numeric -----------
    $d10 = Join-Path $tmpRoot "minversion-fail\bin"
    $p10 = Join-Path $tmpRoot "minversion-fail\npmprefix"
    New-NpmStub -BinDir $d10 -NpmPrefix $p10 -InstallVerOut "opencode v2.2.5"
    $c = Run-Case -Name "minversion-fail"
    Check "minversion-fail: exit 1" ((Rc $c) -eq "1")
    Check "minversion-fail: ERROR mentions 2.2.6 and CVE-2026-154438" (RowLike $c '^ERROR\|opencode\|.*2\.2\.6.*CVE-2026-154438')
    Check "minversion-fail: no OK row emitted" (-not (RowLike $c '^OK\|opencode\|'))

    $d11 = Join-Path $tmpRoot "semver-numeric\bin"
    $p11 = Join-Path $tmpRoot "semver-numeric\npmprefix"
    New-NpmStub -BinDir $d11 -NpmPrefix $p11 -InstallVerOut "opencode v2.10.0"
    $c = Run-Case -Name "semver-numeric"
    Check "semver-numeric: exit 0 (2.10.0 >= 2.2.6)" ((Rc $c) -eq "0")
    Check "semver-numeric: OK 2.10.0" (HasRow $c "OK|opencode|2.10.0")
    Check "semver-numeric: zero WARN or ERROR" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 11. Stale background daemon notice (never auto-restart) -------------
    $d12 = Join-Path $tmpRoot "daemon-stale\bin"
    $p12 = Join-Path $tmpRoot "daemon-stale\npmprefix"
    New-NpmStub -BinDir $d12 -NpmPrefix $p12 -InstallVerOut "opencode v2.7.0" -DaemonMode "stale:2.6.7"
    $c = Run-Case -Name "daemon-stale"
    Check "daemon-stale: exit 0" ((Rc $c) -eq "0")
    Check "daemon-stale: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")
    Check "daemon-stale: WARN mentions 2.6.7 and opencode service restart" (RowLike $c '^WARN\|opencode\|.*2\.6\.7.*opencode service restart')
    Check "daemon-stale: ACTION advises opencode service restart" (RowLike $c '^ACTION\|\|.*opencode service restart')
    Check "daemon-stale: NEVER ran service restart or stop" (-not ((FileText (Join-Path $c "opencode.calls")) -match '(?m)^service (restart|stop)'))

    # --- 12. Auth check empty [] -> WARN + ACTION, never auth export ---------
    $d13 = Join-Path $tmpRoot "auth-empty\bin"
    $p13 = Join-Path $tmpRoot "auth-empty\npmprefix"
    New-NpmStub -BinDir $d13 -NpmPrefix $p13 -InstallVerOut "opencode v2.7.0" -AuthMode "empty"
    $c = Run-Case -Name "auth-empty"
    Check "auth-empty: exit 0" ((Rc $c) -eq "0")
    Check "auth-empty: OK 2.7.0" (HasRow $c "OK|opencode|2.7.0")
    Check "auth-empty: WARN advises opencode auth login" (RowLike $c '^WARN\|opencode\|not authenticated -- run: opencode auth login')
    Check "auth-empty: ACTION advises opencode auth login" (RowLike $c '^ACTION\|\|opencode auth login')
    Check "auth-empty: auth export NEVER invoked" (-not ((FileText (Join-Path $c "opencode.calls")) -match 'auth export'))

    # --- 13. Missing npm (with Node 22 present) -> exit 1 ERROR + ACTION -----
    $d13b = Join-Path $tmpRoot "nonpm\bin"
    New-NodeStub -BinDir $d13b -NodeVersion "v22.14.0"
    $c = Run-Case -Name "nonpm" -IncludeNpmPrefixInPath $false
    Check "nonpm: exit 1" ((Rc $c) -eq "1")
    Check "nonpm: ERROR npm not found" (RowLike $c '^ERROR\|opencode\|npm not found\|')
    Check "nonpm: ACTION install Node.js" (RowLike $c '^ACTION\|\|.*Node\.js')

    # --- 14. Installed but not on PATH ---------------------------------------
    $d14 = Join-Path $tmpRoot "nopath\bin"
    $p14 = Join-Path $tmpRoot "nopath\npmprefix"
    New-NpmStub -BinDir $d14 -NpmPrefix $p14 -NoBin $true
    $c = Run-Case -Name "nopath" -IncludeNpmPrefixInPath $false
    Check "nopath: exit 1" ((Rc $c) -eq "1")
    Check "nopath: ERROR installed but not on PATH" (RowLike $c '^ERROR\|opencode\|installed but not on PATH\|')
    Check "nopath: ACTION add npm prefix to PATH" (RowLike $c '^ACTION\|\|Add ')

    # --- 15. Scoop shadow (\scoop\shims\) -> WARN + install-first + ERROR ----
    $d15 = Join-Path $tmpRoot "scoop-shadow\bin"
    $p15 = Join-Path $tmpRoot "scoop-shadow\npmprefix"
    $sc15 = Join-Path $tmpRoot "scoop-shadow\scoop\shims"
    New-NpmStub -BinDir $d15 -NpmPrefix $p15 -NpmVersion "11.21.3"
    New-OpencodeStub -Dir $sc15 -VerOut "opencode v2.6.6" -DaemonMode "stopped"
    $c = Run-Case -Name "scoop-shadow" -ExtraPathBefore @($sc15)
    Check "scoop-shadow: exit 1 (shadowed)" ((Rc $c) -eq "1")
    Check "scoop-shadow: emitted Scoop WARN" (RowLike $c '^WARN\|opencode\|.*Scoop')
    Check "scoop-shadow: ran install-first @opencode/cli@latest" ((FileText (Join-Path $c "npm.calls")) -match 'install -g --allow-scripts=@opencode/cli @opencode/cli@latest')
    Check "scoop-shadow: ERROR shadowed" (RowLike $c '^ERROR\|opencode\|shadowed\|')
    Check "scoop-shadow: no OK row emitted" (-not (RowLike $c '^OK\|opencode\|'))

    # --- 16. Node.js < 22 rejection & missing node ---------------------------
    $d16 = Join-Path $tmpRoot "node-too-old\bin"
    $p16 = Join-Path $tmpRoot "node-too-old\npmprefix"
    New-NpmStub -BinDir $d16 -NpmPrefix $p16 -NodeVersion "v20.18.0" -DryFail $true
    $c = Run-Case -Name "node-too-old"
    Check "node-too-old: exit 1" ((Rc $c) -eq "1")
    Check "node-too-old: ERROR Node.js >= 22 required" (RowLike $c '^ERROR\|opencode\|Node\.js >= 22 required\|')
    Check "node-too-old: ACTION upgrade Node.js" (RowLike $c '^ACTION\|\|.*Node\.js')
    Check "node-too-old: npm install NOT called" (-not ((FileText (Join-Path $c "npm.calls")) -match '(?m)^(install|uninstall) '))

    $d16b = Join-Path $tmpRoot "nonode\bin"
    $p16b = Join-Path $tmpRoot "nonode\npmprefix"
    New-NpmStub -BinDir $d16b -NpmPrefix $p16b -SkipNodeStub $true -DryFail $true
    $c = Run-Case -Name "nonode"
    Check "nonode: exit 1" ((Rc $c) -eq "1")
    Check "nonode: ERROR Node.js not found" (RowLike $c '^ERROR\|opencode\|Node\.js not found\|')
    Check "nonode: ACTION install Node.js" (RowLike $c '^ACTION\|\|.*Node\.js')

    # --- 17. Auth JSON {} and connections: [] treated as unauthenticated -----
    $d17a = Join-Path $tmpRoot "auth-empty-obj\bin"
    $p17a = Join-Path $tmpRoot "auth-empty-obj\npmprefix"
    New-NpmStub -BinDir $d17a -NpmPrefix $p17a -InstallVerOut "opencode v2.7.0" -AuthMode "empty_obj"
    $c = Run-Case -Name "auth-empty-obj"
    Check "auth-empty-obj: exit 0 with WARN+ACTION for {}" ((Rc $c) -eq "0" -and (RowLike $c '^WARN\|opencode\|not authenticated -- run: opencode auth login') -and (RowLike $c '^ACTION\|\|opencode auth login'))

    $d17b = Join-Path $tmpRoot "auth-empty-conns\bin"
    $p17b = Join-Path $tmpRoot "auth-empty-conns\npmprefix"
    New-NpmStub -BinDir $d17b -NpmPrefix $p17b -InstallVerOut "opencode v2.7.0" -AuthMode "empty_conns"
    $c = Run-Case -Name "auth-empty-conns"
    Check "auth-empty-conns: exit 0 with WARN+ACTION for connections:[]" ((Rc $c) -eq "0" -and (RowLike $c '^WARN\|opencode\|not authenticated -- run: opencode auth login') -and (RowLike $c '^ACTION\|\|opencode auth login'))
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tmpRoot) { Write-Output "warning: could not remove $tmpRoot" }
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
