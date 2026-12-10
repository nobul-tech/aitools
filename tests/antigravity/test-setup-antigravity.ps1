# test-setup-antigravity.ps1 -- isolated-HOME tests for scripts/setup-antigravity.ps1
# on Windows (PowerShell 7).
#
# Cases (each runs under its own temp HOME, LOCALAPPDATA, log dir, summary file,
# AITOOLS_SKIP_REFRESH_PATH=1, and stubbed bin dir prepended to PATH -- never
# touches real HOME or installs real packages):
#   dryrun      -DryRun and AITOOLS_DRY_RUN=1: exit 0, dry-run summary rows, no
#               installer or winget install invoked
#   existing    existing agy (authenticated) + winget reports Google.Antigravity and
#               Google.AntigravityIDE already installed -> exit 0, OK rows, no winget install
#   warnings    existing agy: agy update fails + unauthenticated -> exit 0, OK + WARN + ACTION
#   fresh       missing agy (AITOOLS_AGY_INSTALL_SCRIPT stub calling exit 0) + winget
#               installs Google.Antigravity and Google.AntigravityIDE -> exit 0, all 3 OK rows
#   instfail    installer script calls exit 1 -> setup-antigravity.ps1 does NOT abort early:
#               records ERROR for CLI and still runs Sub-steps 2 and 3
#   nopath      fresh agy installs to %LOCALAPPDATA%\agy\bin\agy.exe without adding to
#               PATH -> exit 1, ERROR + ACTION
#   nowinget    missing winget -> WARN + ACTION for both GUI apps
#   wingetfail  winget install fails (exit 5) -> exit 1, ERROR for both GUI apps
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/antigravity/test-setup-antigravity.sh).
# Usage: pwsh -NoProfile -File tests/antigravity/test-setup-antigravity.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/antigravity/test-setup-antigravity.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$setup = Join-Path $root "scripts\setup-antigravity.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("antigravity-test-" + [guid]::NewGuid().ToString("N"))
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
                    (Get-Content -LiteralPath $p -Tail 15) | ForEach-Object { Write-Output ("      | " + ($_ -replace "`e\[[0-9;]*m", "")) }
                }
            }
        }
    }
}

function New-AgyStub([string]$Dir, [string]$Version, [int]$UpdateRc, [int]$AuthRc) {
    $cmdPath = Join-Path $Dir "agy.cmd"
    $content = @"
@echo off
if not "%STUB_AGY_LOG%"=="" >>"%STUB_AGY_LOG%" echo %*
if "%1"=="--version" (
    echo $Version
    exit /b 0
)
if "%1"=="update" (
    if "$UpdateRc"=="0" (
        echo Already up to date
    ) else (
        echo network unreachable 1>&2
    )
    exit /b $UpdateRc
)
if "%1"=="login" if "%2"=="--status" (
    if "$AuthRc"=="0" (
        echo Signed in as test@example.invalid (Google OAuth^).
    ) else (
        echo Not signed in. 1>&2
    )
    exit /b $AuthRc
)
exit /b 0
"@
    [IO.File]::WriteAllText($cmdPath, $content, [Text.UTF8Encoding]::new($false))
}

function New-WingetStub([string]$Dir, [string]$Mode) {
    # Mode: "installed", "installable", "dryfail", "failinstall"
    # Uses flat goto labels (no setlocal / nested parentheses around exit /b) so cmd.exe
    # propagates every non-zero exit code reliably back to PowerShell $LASTEXITCODE.
    $cmdPath = Join-Path $Dir "winget.cmd"
    $content = @"
@echo off
if not "%STUB_WINGET_LOG%"=="" >>"%STUB_WINGET_LOG%" echo %*
if "%1"=="list" goto do_list
if "%1"=="install" goto do_install
exit /b 0

:do_list
if "$Mode"=="installed" goto list_installed
if "$Mode"=="installable" goto list_installable
echo No installed package found matching input criteria.
exit /b 1

:list_installed
echo %* | findstr /C:"Google.AntigravityIDE" >nul
if not errorlevel 1 goto out_ide
echo Name            Id                     Version Source
echo Antigravity     Google.Antigravity     2.39.0  winget
exit /b 0

:out_ide
echo Name            Id                     Version Source
echo Antigravity IDE Google.AntigravityIDE  2.10.0  winget
exit /b 0

:list_installable
echo %* | findstr /C:"Google.AntigravityIDE" >nul
if not errorlevel 1 goto check_ide_state
if exist "%STUB_WINGET_STATE%\app.ok" goto out_app_installed
echo No installed package found matching input criteria.
exit /b 1

:out_app_installed
echo Antigravity     Google.Antigravity     2.39.0  winget
exit /b 0

:check_ide_state
if exist "%STUB_WINGET_STATE%\ide.ok" goto out_ide
echo No installed package found matching input criteria.
exit /b 1

:do_install
if "$Mode"=="dryfail" goto inst_dryfail
if "$Mode"=="failinstall" goto inst_fail
echo %* | findstr /C:"Google.AntigravityIDE" >nul
if not errorlevel 1 goto inst_ide
echo ok>"%STUB_WINGET_STATE%\app.ok"
echo Successfully installed Google.Antigravity
exit /b 0

:inst_ide
echo ok>"%STUB_WINGET_STATE%\ide.ok"
echo Successfully installed Google.AntigravityIDE
exit /b 0

:inst_dryfail
echo winget install should not run 1>&2
exit /b 99

:inst_fail
echo winget source unavailable 1>&2
exit /b 5
"@
    [IO.File]::WriteAllText($cmdPath, $content, [Text.UTF8Encoding]::new($false))
}

function Run-Case {
    param([string]$Name, [string[]]$ScriptArgs = @(), [hashtable]$Env = @{})
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    foreach ($d in @("home", "localappdata", "logs", "bin", "wgstate")) {
        New-Item -ItemType Directory -Path (Join-Path $c $d) -Force | Out-Null
    }
    $pwshDir = Split-Path -Parent $pwshExe
    $sys32 = Join-Path $env:SystemRoot "System32"
    $basePath = (Join-Path $c "bin") + ";" + $pwshDir + ";" + $sys32
    $vars = @{
        HOME = (Join-Path $c "home")
        USERPROFILE = (Join-Path $c "home")
        LOCALAPPDATA = (Join-Path $c "localappdata")
        AITOOLS_LOG_DIR = (Join-Path $c "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $c "summary")
        AITOOLS_DRY_RUN = $null
        AITOOLS_AGY_INSTALL_SCRIPT = $null
        AITOOLS_SKIP_REFRESH_PATH = "1"
        AGY_ADC_AUTH = $null
        STUB_AGY_LOG = (Join-Path $c "agy.calls")
        STUB_WINGET_LOG = (Join-Path $c "winget.calls")
        STUB_WINGET_STATE = (Join-Path $c "wgstate")
        PATH = $basePath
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
    # --- 1. Dry run (-DryRun and AITOOLS_DRY_RUN=1) --------------------------
    $d1 = Join-Path $tmpRoot "dryrun-flag\bin"
    New-Item -ItemType Directory -Path $d1 -Force | Out-Null
    New-WingetStub $d1 "dryfail"
    $c = Run-Case -Name "dryrun-flag" -ScriptArgs @("-DryRun")
    Check "dryrun -DryRun: exit 0" ((Rc $c) -eq "0")
    Check "dryrun -DryRun: CLI dry-run row" (HasRow $c "OK|antigravity cli|dry-run: would install")
    Check "dryrun -DryRun: App dry-run row" (HasRow $c "OK|antigravity|dry-run: would install")
    Check "dryrun -DryRun: IDE dry-run row" (HasRow $c "OK|antigravity ide|dry-run: would install")

    $d2 = Join-Path $tmpRoot "dryrun-env\bin"
    New-Item -ItemType Directory -Path $d2 -Force | Out-Null
    New-WingetStub $d2 "dryfail"
    $c = Run-Case -Name "dryrun-env" -Env @{ AITOOLS_DRY_RUN = "1" }
    Check "dryrun AITOOLS_DRY_RUN=1: exit 0" ((Rc $c) -eq "0")
    Check "dryrun AITOOLS_DRY_RUN=1: CLI dry-run row" (HasRow $c "OK|antigravity cli|dry-run: would install")

    # --- 2. Existing agy + winget apps already installed ---------------------
    $d3 = Join-Path $tmpRoot "existing\bin"
    New-Item -ItemType Directory -Path $d3 -Force | Out-Null
    New-AgyStub $d3 "1.5.28" 0 0
    New-WingetStub $d3 "installed"
    $c = Run-Case -Name "existing"
    Check "existing: exit 0" ((Rc $c) -eq "0")
    Check "existing: CLI OK 1.5.28" (HasRow $c "OK|antigravity cli|1.5.28")
    Check "existing: App OK 2.39.0" (HasRow $c "OK|antigravity|2.39.0")
    Check "existing: IDE OK 2.10.0" (HasRow $c "OK|antigravity ide|2.10.0")
    Check "existing: agy update invoked" ((FileText (Join-Path $c "agy.calls")) -match '(?m)^update\s*$')
    Check "existing: agy login --status invoked" ((FileText (Join-Path $c "agy.calls")) -match '(?m)^login --status\s*$')
    Check "existing: winget install NOT invoked" (-not ((FileText (Join-Path $c "winget.calls")) -match '(?m)^install '))

    # --- 3. Warnings: agy update fail + unauthenticated ----------------------
    $d4 = Join-Path $tmpRoot "warnings\bin"
    New-Item -ItemType Directory -Path $d4 -Force | Out-Null
    New-AgyStub $d4 "1.5.28" 1 1
    New-WingetStub $d4 "installed"
    $c = Run-Case -Name "warnings"
    Check "warnings: exit 0" ((Rc $c) -eq "0")
    Check "warnings: CLI still OK 1.5.28" (HasRow $c "OK|antigravity cli|1.5.28")
    Check "warnings: agy update failure warned" (RowLike $c '^WARN\|antigravity cli\|agy update failed')
    Check "warnings: unauthenticated warned with remediation" (RowLike $c '^WARN\|antigravity cli\|not authenticated -- run: agy login')
    Check "warnings: ACTION Run: agy login" (HasRow $c "ACTION||Run: agy login")

    # --- 4. Fresh install: child script calls explicit exit 0 + winget apps --
    $d5 = Join-Path $tmpRoot "fresh\bin"
    New-Item -ItemType Directory -Path $d5 -Force | Out-Null
    New-WingetStub $d5 "installable"
    $fakeInst = Join-Path $tmpRoot "fake-agy-install.ps1"
    [IO.File]::WriteAllText($fakeInst, @"
`$cmd = @'
@echo off
if "%1"=="--version" (
    echo 1.5.28
    exit /b 0
)
if "%1"=="login" if "%2"=="--status" (
    echo Signed in as fresh@example.invalid
    exit /b 0
)
exit /b 0
'@
[IO.File]::WriteAllText((Join-Path '$d5' 'agy.cmd'), `$cmd, [Text.UTF8Encoding]::new(`$false))
Write-Output "Installed agy 1.5.28"
exit 0
"@, [Text.UTF8Encoding]::new($false))
    $c = Run-Case -Name "fresh" -Env @{ AITOOLS_AGY_INSTALL_SCRIPT = $fakeInst }
    Check "fresh (child exit 0): exit 0" ((Rc $c) -eq "0")
    Check "fresh (child exit 0): CLI OK 1.5.28" (HasRow $c "OK|antigravity cli|1.5.28")
    Check "fresh (child exit 0): App OK 2.39.0" (HasRow $c "OK|antigravity|2.39.0")
    Check "fresh (child exit 0): IDE OK 2.10.0" (HasRow $c "OK|antigravity ide|2.10.0")
    Check "fresh: winget installed Google.Antigravity" ((FileText (Join-Path $c "winget.calls")) -match 'install --exact --id Google\.Antigravity ')
    Check "fresh: winget installed Google.AntigravityIDE" ((FileText (Join-Path $c "winget.calls")) -match 'install --exact --id Google\.AntigravityIDE ')

    # --- 4b. Child installer exits 1: Sub-steps 2 and 3 still execute --------
    $d5b = Join-Path $tmpRoot "instfail\bin"
    New-Item -ItemType Directory -Path $d5b -Force | Out-Null
    New-WingetStub $d5b "installed"
    $fakeFail = Join-Path $tmpRoot "fake-agy-fail.ps1"
    [IO.File]::WriteAllText($fakeFail, "Write-Output 'checksum mismatch'`nexit 1`n", [Text.UTF8Encoding]::new($false))
    $c = Run-Case -Name "instfail" -Env @{ AITOOLS_AGY_INSTALL_SCRIPT = $fakeFail }
    Check "instfail (child exit 1): exit 1" ((Rc $c) -eq "1")
    Check "instfail (child exit 1): CLI ERROR recorded" (RowLike $c '^ERROR\|antigravity cli\|Antigravity CLI install script failed \(exit 1\)\|')
    Check "instfail (child exit 1): Sub-step 2 App still ran" (HasRow $c "OK|antigravity|2.39.0")
    Check "instfail (child exit 1): Sub-step 3 IDE still ran" (HasRow $c "OK|antigravity ide|2.10.0")

    # --- 5. Fresh install writes %LOCALAPPDATA%\agy\bin\agy.exe not on PATH --
    $d6 = Join-Path $tmpRoot "nopath\bin"
    New-Item -ItemType Directory -Path $d6 -Force | Out-Null
    New-WingetStub $d6 "installed"
    $fakeInstNoPath = Join-Path $tmpRoot "fake-agy-nopath.ps1"
    [IO.File]::WriteAllText($fakeInstNoPath, @'
$dir = Join-Path $env:LOCALAPPDATA "agy\bin"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dir "agy.exe"), "stub", [Text.UTF8Encoding]::new($false))
Write-Output "Installed to $dir"
exit 0
'@, [Text.UTF8Encoding]::new($false))
    $c = Run-Case -Name "nopath" -Env @{ AITOOLS_AGY_INSTALL_SCRIPT = $fakeInstNoPath }
    Check "nopath: exit 1" ((Rc $c) -eq "1")
    Check "nopath: ERROR installed but not on PATH" (RowLike $c '^ERROR\|antigravity cli\|installed but not on PATH\|')
    Check "nopath: ACTION add directory to PATH" (RowLike $c '^ACTION\|\|Add .*agy\\bin to PATH')

    # --- 6. Missing winget -> WARN + ACTION for both GUI apps ----------------
    $d7 = Join-Path $tmpRoot "nowinget\bin"
    New-Item -ItemType Directory -Path $d7 -Force | Out-Null
    New-AgyStub $d7 "1.5.28" 0 0
    $c = Run-Case -Name "nowinget"
    Check "nowinget: exit 0 (warnings only)" ((Rc $c) -eq "0")
    Check "nowinget: App WARN winget not found" (RowLike $c '^WARN\|antigravity\|winget not found')
    Check "nowinget: IDE WARN winget not found" (RowLike $c '^WARN\|antigravity ide\|winget not found')

    # --- 7. winget install failure -> exit 1 + ERROR rows --------------------
    $d8 = Join-Path $tmpRoot "wingetfail\bin"
    New-Item -ItemType Directory -Path $d8 -Force | Out-Null
    New-AgyStub $d8 "1.5.28" 0 0
    New-WingetStub $d8 "failinstall"
    $c = Run-Case -Name "wingetfail"
    Check "wingetfail: exit 1" ((Rc $c) -eq "1")
    Check "wingetfail: App ERROR winget install failed" (RowLike $c '^ERROR\|antigravity\|winget install failed\|')
    Check "wingetfail: IDE ERROR winget install failed" (RowLike $c '^ERROR\|antigravity ide\|winget install failed\|')
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tmpRoot) { Write-Output "warning: could not remove $tmpRoot" }
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
