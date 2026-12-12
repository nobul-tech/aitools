# test-setup-python.ps1 -- isolated-HOME tests for scripts/setup-python.ps1 on Windows.
#
# Cases (every case runs under its own temp HOME, log dir, summary file,
# UV_PYTHON_BIN_DIR, and stubbed PATH -- never touches real HOME or uv):
#   fresh-install        0 managed Pythons -> installs latest stable 3.15
#                        (ignoring 3.16.0a2 prerelease and +freethreaded)
#   patch-upgrade-latest 3.15.2 installed, 3.15.3 available -> runs
#                        `uv python upgrade` with zero prompt
#   interactive-u        3.14.11 installed, 3.15.3 available, input `u` ->
#                        installs 3.15 --default --upgrade, verifies python
#                        is 3.15, uninstalls 3.14, NO default [y/n] prompt
#   interactive-u-guard  input `u`, python stays on 3.14 -> MUST NOT run
#                        `uv python uninstall 3.14`; reports ERROR, exits 1
#   interactive-i-yes    input `i` then `y` -> installs 3.15 --default
#                        --upgrade, keeps 3.14 (no uninstall)
#   interactive-i-no     input `i` then `n` -> installs 3.15 --upgrade
#                        (NO --default), runs `uv python upgrade`, keeps 3.14
#   interactive-skip     input `s` -> stays on 3.14, runs `uv python upgrade`
#   interactive-abort    input `x` -> exits 2, runs no install/upgrade
#   interactive-reask    empty Enter + invalid tokens + `s` -> prints
#                        `please type one of u/i/s/x`, re-asks, exits 0
#   interactive-eof-main EOF at main menu -> safe default `s`, warns, exits 0
#   interactive-eof-def  `i` then EOF at [y/n] -> safe default `n`, warns
#   force-flag           AITOOLS_FORCE=1 -> no prompt, installs 3.15
#                        --default --upgrade, keeps 3.14
#   noninteractive-stdin redirected stdin -> no prompt, installs 3.15
#                        --default --upgrade, keeps 3.14
#   dry-run              -DryRun and AITOOLS_DRY_RUN=1 -> no prompt, no uv
#                        mutation, OK|python|dry-run: ...
#   stderr-isolation     stderr warnings on `uv python list --output-format
#                        json` and `python --version` never corrupt parsing
#   old-uv-fallback      uv lacking --upgrade and --output-format -> warns
#                        with ACTION and falls back cleanly
#   nobom                scripts/setup-python.ps1 has no leading UTF-8 BOM
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/python/test-setup-python.sh).
# Usage: pwsh -NoProfile -File tests/python/test-setup-python.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/python/test-setup-python.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$setup = Join-Path $root "scripts\setup-python.ps1"
$lib = Join-Path $root "scripts\aitools-lib.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("py-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpRoot | Out-Null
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
            foreach ($f in @("rc", "summary", "uv.calls", "console.txt", "out")) {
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

function Write-PyShim([string]$BinDir, [string]$Version, [string]$StderrLine = "") {
    $shim = Join-Path $BinDir "python.cmd"
    $lines = @("@echo off")
    if ($StderrLine) { $lines += "echo $StderrLine 1>&2" }
    $lines += "echo Python $Version"
    $lines += "exit /b 0"
    Write-NoBom $shim (($lines -join "`r`n") + "`r`n")
}

function Make-UvStub([string]$BinDir) {
    $psStub = Join-Path $BinDir "uv-stub.ps1"
    $cmdStub = Join-Path $BinDir "uv.cmd"
    $stubBody = @'
$UvArgs = @($args)
if ($env:STUB_UV_LOG) {
    Add-Content -LiteralPath $env:STUB_UV_LOG -Value ($UvArgs -join " ")
}
if ($UvArgs.Count -ge 1 -and $UvArgs[0] -eq "--version") {
    if ($env:STUB_UV_OLD -eq "1") { Write-Output "uv 0.8.17" } else { Write-Output "uv 0.13.15" }
    exit 0
}
if ($UvArgs.Count -ge 2 -and $UvArgs[0] -eq "python") {
    $sub = $UvArgs[1]
    $rest = if ($UvArgs.Count -gt 2) { @($UvArgs[2..($UvArgs.Count - 1)]) } else { @() }
    switch ($sub) {
        "install" {
            if ($rest -contains "--help") {
                if ($env:STUB_UV_OLD -eq "1") {
                    Write-Output "Install Python versions"
                    Write-Output "  --default  Use as default"
                } else {
                    Write-Output "Install Python versions"
                    Write-Output "  -U, --upgrade  Upgrade existing"
                    Write-Output "  --default  Use as default"
                }
                exit 0
            }
            $target = ""
            $isDefault = $false
            $skipNext = $false
            foreach ($a in $rest) {
                if ($skipNext) { $skipNext = $false; continue }
                if ($a -eq "--preview-features") { $skipNext = $true; continue }
                if ($a -eq "--default") { $isDefault = $true; continue }
                if ($a -notlike "-*" -and -not $target) { $target = $a }
            }
            $ver = if ($target -like "3.14*") { "3.14.11" } elseif ($target -like "3.15*" -or -not $target) { "3.15.3" } else { "$target.0" }
            if ($isDefault -and $env:STUB_UV_NO_SHIM_SWITCH -ne "1" -and $env:UV_PYTHON_BIN_DIR) {
                $shim = Join-Path $env:UV_PYTHON_BIN_DIR "python.cmd"
                $lines = @("@echo off")
                if ($env:STUB_UV_PY_STDERR) { $lines += "echo $($env:STUB_UV_PY_STDERR) 1>&2" }
                $lines += "echo Python $ver"
                $lines += "exit /b 0"
                [IO.File]::WriteAllText($shim, (($lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($false))
            }
            [Console]::Error.WriteLine("Installed Python $ver")
            exit 0
        }
        "upgrade" {
            if ($rest -contains "--help") {
                Write-Output "Upgrade Python versions"
                exit 0
            }
            if ($env:STUB_UV_UPGRADE_VER -and $env:UV_PYTHON_BIN_DIR) {
                $shim = Join-Path $env:UV_PYTHON_BIN_DIR "python.cmd"
                $lines = @("@echo off")
                if ($env:STUB_UV_PY_STDERR) { $lines += "echo $($env:STUB_UV_PY_STDERR) 1>&2" }
                $lines += "echo Python $($env:STUB_UV_UPGRADE_VER)"
                $lines += "exit /b 0"
                [IO.File]::WriteAllText($shim, (($lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($false))
            }
            [Console]::Error.WriteLine("Upgraded Python")
            exit 0
        }
        "uninstall" {
            [Console]::Error.WriteLine("Uninstalled Python $($rest -join ' ')")
            exit 0
        }
        "list" {
            if ($rest -contains "--help") {
                if ($env:STUB_UV_OLD -eq "1") {
                    Write-Output "List Python versions"
                    Write-Output "  --only-installed"
                } else {
                    Write-Output "List Python versions"
                    Write-Output "  --only-installed"
                    Write-Output "  --output-format <OUTPUT_FORMAT>"
                }
                exit 0
            }
            if ($env:STUB_UV_LIST_STDERR) {
                [Console]::Error.WriteLine($env:STUB_UV_LIST_STDERR)
            }
            if ($env:STUB_UV_JSON_FILE -and (Test-Path -LiteralPath $env:STUB_UV_JSON_FILE)) {
                [Console]::Out.Write([IO.File]::ReadAllText($env:STUB_UV_JSON_FILE))
                exit 0
            }
            Write-Output "[]"
            exit 0
        }
    }
}
exit 0
'@
    Write-NoBom $psStub $stubBody
    $cmdBody = "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$psStub`" %*`r`nexit /b %ERRORLEVEL%`r`n"
    Write-NoBom $cmdStub $cmdBody
}

function Json-Fresh {
    return @'
[
  {"key":"cpython-3.16.0a2-windows-x86_64-none","version":"3.16.0a2","version_parts":{"major":3,"minor":16,"patch":0},"path":null,"symlink":null,"url":"https://example.invalid/3.16.0a2","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.3+freethreaded-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3ft","os":"windows","variant":"freethreaded","implementation":"cpython"},
  {"key":"cpython-3.15.3-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-windows-x86_64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":null,"symlink":null,"url":"https://example.invalid/3.14.11","os":"windows","variant":"default","implementation":"cpython"}
]
'@
}

function Json-315Patch([string]$BinDir) {
    $p = ($BinDir -replace '\\', '\\') + '\\python.exe'
    $inst = 'C:\\Users\\test\\AppData\\Roaming\\uv\\python\\cpython-3.15.2-windows-x86_64-none\\python.exe'
    return @"
[
  {"key":"cpython-3.16.0a2-windows-x86_64-none","version":"3.16.0a2","version_parts":{"major":3,"minor":16,"patch":0},"path":null,"symlink":null,"url":"https://example.invalid/3.16.0a2","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.3-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.2-windows-x86_64-none","version":"3.15.2","version_parts":{"major":3,"minor":15,"patch":2},"path":"$p","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.2-windows-x86_64-none","version":"3.15.2","version_parts":{"major":3,"minor":15,"patch":2},"path":"$inst","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"}
]
"@
}

function Json-314Older([string]$BinDir) {
    $p = ($BinDir -replace '\\', '\\') + '\\python.exe'
    $p14 = ($BinDir -replace '\\', '\\') + '\\python3.14.exe'
    $inst = 'C:\\Users\\test\\AppData\\Roaming\\uv\\python\\cpython-3.14.11-windows-x86_64-none\\python.exe'
    return @"
[
  {"key":"cpython-3.16.0a2-windows-x86_64-none","version":"3.16.0a2","version_parts":{"major":3,"minor":16,"patch":0},"path":null,"symlink":null,"url":"https://example.invalid/3.16.0a2","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.15.3+freethreaded-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3ft","os":"windows","variant":"freethreaded","implementation":"cpython"},
  {"key":"cpython-3.15.3-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-windows-x86_64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$p","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-windows-x86_64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$p14","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-windows-x86_64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$inst","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"}
]
"@
}

function Json-MultiMinorDefault313([string]$BinDir) {
    $p13 = ($BinDir -replace '\\', '\\') + '\\python.exe'
    $p14 = ($BinDir -replace '\\', '\\') + '\\python3.14.exe'
    $inst13 = 'C:\\Users\\test\\AppData\\Roaming\\uv\\python\\cpython-3.13.5-windows-x86_64-none\\python.exe'
    $inst14 = 'C:\\Users\\test\\AppData\\Roaming\\uv\\python\\cpython-3.14.11-windows-x86_64-none\\python.exe'
    return @"
[
  {"key":"cpython-3.15.3-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":null,"symlink":null,"url":"https://example.invalid/3.15.3","os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-windows-x86_64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$p14","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.14.11-windows-x86_64-none","version":"3.14.11","version_parts":{"major":3,"minor":14,"patch":11},"path":"$inst14","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.13.5-windows-x86_64-none","version":"3.13.5","version_parts":{"major":3,"minor":13,"patch":5},"path":"$p13","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"},
  {"key":"cpython-3.13.5-windows-x86_64-none","version":"3.13.5","version_parts":{"major":3,"minor":13,"patch":5},"path":"$inst13","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"}
]
"@
}

function Json-315NoDefault {
    $inst15 = 'C:\\Users\\test\\AppData\\Roaming\\uv\\python\\cpython-3.15.3-windows-x86_64-none\\python.exe'
    return @"
[
  {"key":"cpython-3.15.3-windows-x86_64-none","version":"3.15.3","version_parts":{"major":3,"minor":15,"patch":3},"path":"$inst15","symlink":null,"url":null,"os":"windows","variant":"default","implementation":"cpython"}
]
"@
}

function Run-PyCase {
    param(
        [string]$Name,
        [string]$CatalogJson = "[]",
        [string]$InitialPyVer = "",
        [string]$InitialPyStderr = "",
        [switch]$Interactive,
        [string]$InteractiveInput = "",
        [string[]]$ScriptArgs = @(),
        [hashtable]$ExtraEnv = @{}
    )
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    $homeDir = Join-Path $c "home"
    $uvBinDir = Join-Path $homeDir ".local\bin"
    $stubBinDir = Join-Path $c "bin"
    $logsDir = Join-Path $c "logs"
    foreach ($d in @($homeDir, $uvBinDir, $stubBinDir, $logsDir)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    Make-UvStub $stubBinDir
    if ($InitialPyVer) { Write-PyShim $uvBinDir $InitialPyVer $InitialPyStderr }
    $jsonFile = Join-Path $c "list.json"
    Write-NoBom $jsonFile $CatalogJson
    $summaryFile = Join-Path $c "summary"
    $callsFile = Join-Path $c "uv.calls"
    Write-NoBom $summaryFile ""
    Write-NoBom $callsFile ""

    $sysPath = "$uvBinDir;$stubBinDir;$env:SystemRoot\System32;$env:SystemRoot"
    $vars = @{
        HOME                    = $homeDir
        USERPROFILE             = $homeDir
        PATH                    = $sysPath
        UV_PYTHON_BIN_DIR       = $uvBinDir
        AITOOLS_LOG_DIR         = $logsDir
        AITOOLS_SUMMARY_FILE    = $summaryFile
        AITOOLS_DRY_RUN         = $null
        AITOOLS_FORCE           = $null
        STUB_UV_LOG             = $callsFile
        STUB_UV_JSON_FILE       = $jsonFile
        STUB_UV_OLD             = "0"
        STUB_UV_NO_SHIM_SWITCH  = "0"
        STUB_UV_LIST_STDERR     = ""
        STUB_UV_PY_STDERR       = ""
        STUB_UV_UPGRADE_VER     = ""
    }
    foreach ($k in $ExtraEnv.Keys) { $vars[$k] = $ExtraEnv[$k] }

    $saved = @{}
    foreach ($k in $vars.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $vars[$k])
    }
    try {
        if ($Interactive) {
            # Copy setup-python.ps1 beside a thin aitools-lib.ps1 shim that loads the real
            # library and overrides ONLY Test-InteractiveConsole to return $true, while feeding
            # real Read-MenuChoice / Read-ConsoleChoice via [Console]::SetIn(StringReader).
            $runDir = Join-Path $c "run-scripts"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            Copy-Item -LiteralPath $setup -Destination (Join-Path $runDir "setup-python.ps1")
            $libShim = ". `"$lib`"`r`nfunction Test-InteractiveConsole { return `$true }`r`n"
            Write-NoBom (Join-Path $runDir "aitools-lib.ps1") $libShim
            $inFile = Join-Path $c "input.txt"
            Write-NoBom $inFile $InteractiveInput
            $runnerFile = Join-Path $c "runner.ps1"
            $invokeLine = if ($ScriptArgs.Count -gt 0) { "& `"$runDir\setup-python.ps1`" " + ($ScriptArgs -join " ") } else { "& `"$runDir\setup-python.ps1`"" }
            $runnerBody = @"
`$ErrorActionPreference = "Stop"
[Console]::SetIn([IO.StringReader]::new([IO.File]::ReadAllText("$inFile")))
`$origOut = [Console]::Out
`$sw = [IO.StringWriter]::new()
[Console]::SetOut(`$sw)
`$rc = 0
try {
    $invokeLine
    `$rc = `$LASTEXITCODE
} finally {
    [Console]::SetOut(`$origOut)
    [IO.File]::WriteAllText("$c\console.txt", `$sw.ToString(), [Text.UTF8Encoding]::new(`$false))
}
exit `$rc
"@
            Write-NoBom $runnerFile $runnerBody
            $null | & $pwshExe -NoProfile -NonInteractive -File $runnerFile *> (Join-Path $c "out")
            Write-NoBom (Join-Path $c "rc") "$LASTEXITCODE"
        } else {
            $null | & $pwshExe -NoProfile -NonInteractive -File $setup @ScriptArgs *> (Join-Path $c "out")
            Write-NoBom (Join-Path $c "rc") "$LASTEXITCODE"
        }
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    return $c
}

function Rc($c) { [IO.File]::ReadAllText((Join-Path $c "rc")).Trim() }
function Rows($c) { @([IO.File]::ReadAllLines((Join-Path $c "summary")) | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ }) }
function HasRow($c, [string]$Row) { (Rows $c) -contains $Row }
function HasRowPrefix($c, [string]$Prefix) { [bool](@(Rows $c) | Where-Object { $_.Contains($Prefix) }) }
function FileText($p) { if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { "" } }
function HasCall($c, [string]$Text) { (FileText (Join-Path $c "uv.calls")).Contains($Text) }
function ConsoleOut($c) { FileText (Join-Path $c "console.txt") }
function LogText($c) { FileText (Join-Path $c "logs\deploy.log") }

try {
    # --- 1. Fresh install -> latest stable 3.15 ------------------------------
    $c = Run-PyCase -Name "fresh-install" -CatalogJson (Json-Fresh)
    Check "fresh-install: exit 0" ((Rc $c) -eq "0")
    Check "fresh-install: installs 3.15 --default --upgrade" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "fresh-install: does NOT install prerelease 3.16" (-not (HasCall $c "python install 3.16"))
    Check "fresh-install: does NOT hardcode 3.14" (-not (HasCall $c "python install 3.14"))
    Check "fresh-install: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 2. Already on latest minor (3.15.2 -> 3.15.3 patch upgrade, no prompt)
    $uvBin = Join-Path $tmpRoot "patch-upgrade-latest\home\.local\bin"
    $c = Run-PyCase -Name "patch-upgrade-latest" -CatalogJson (Json-315Patch $uvBin) -InitialPyVer "3.15.2" -Interactive -InteractiveInput "" -ExtraEnv @{ STUB_UV_UPGRADE_VER = "3.15.3" }
    Check "patch-upgrade-latest: exit 0" ((Rc $c) -eq "0")
    Check "patch-upgrade-latest: runs uv python upgrade" (HasCall $c "python upgrade")
    Check "patch-upgrade-latest: zero prompt" (-not (ConsoleOut $c).Contains("choice [u/i/s/x]"))
    Check "patch-upgrade-latest: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 3. Interactive [u] -> replace 3.14 with 3.15, no [y/n] prompt -------
    $uvBin = Join-Path $tmpRoot "interactive-u\home\.local\bin"
    $c = Run-PyCase -Name "interactive-u" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "u`n"
    Check "interactive-u: exit 0" ((Rc $c) -eq "0")
    Check "interactive-u: installs 3.15 --default --upgrade" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "interactive-u: uninstalls 3.14 after verify" (HasCall $c "python uninstall 3.14")
    Check "interactive-u: NO default [y/n] prompt" (-not (ConsoleOut $c).Contains("Set Python 3.15 as default? [y/n]"))
    Check "interactive-u: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 4. Interactive [u] safety guard -> shim stays 3.14 -> NO uninstall --
    $uvBin = Join-Path $tmpRoot "interactive-u-guard\home\.local\bin"
    $c = Run-PyCase -Name "interactive-u-guard" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "u`n" -ExtraEnv @{ STUB_UV_NO_SHIM_SWITCH = "1" }
    Check "interactive-u-guard: exit 1" ((Rc $c) -eq "1")
    Check "interactive-u-guard: MUST NOT uninstall 3.14" (-not (HasCall $c "python uninstall"))
    Check "interactive-u-guard: ERROR row recorded" (HasRowPrefix $c "ERROR|python|")

    # --- 5. Interactive [i] + [y] -> installs 3.15 --default, keeps 3.14 -----
    $uvBin = Join-Path $tmpRoot "interactive-i-yes\home\.local\bin"
    $c = Run-PyCase -Name "interactive-i-yes" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "i`ny`n"
    Check "interactive-i-yes: exit 0" ((Rc $c) -eq "0")
    Check "interactive-i-yes: asks lowercase [y/n]" ((ConsoleOut $c).Contains("Set Python 3.15 as default? [y/n]:"))
    Check "interactive-i-yes: installs 3.15 --default --upgrade" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "interactive-i-yes: keeps 3.14 (no uninstall)" (-not (HasCall $c "python uninstall"))
    Check "interactive-i-yes: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 6. Interactive [i] + [n] -> installs 3.15 --upgrade (NO --default) --
    $uvBin = Join-Path $tmpRoot "interactive-i-no\home\.local\bin"
    $c = Run-PyCase -Name "interactive-i-no" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "i`nn`n"
    Check "interactive-i-no: exit 0" ((Rc $c) -eq "0")
    Check "interactive-i-no: installs 3.15 --upgrade without --default" ((HasCall $c "python install 3.15 --upgrade") -and -not (HasCall $c "python install 3.15 --default"))
    Check "interactive-i-no: runs uv python upgrade" (HasCall $c "python upgrade")
    Check "interactive-i-no: keeps 3.14 (no uninstall)" (-not (HasCall $c "python uninstall"))
    Check "interactive-i-no: OK|python|Python 3.14.11 (uv)" (HasRow $c "OK|python|Python 3.14.11 (uv)")

    # --- 7. Interactive [s] skip -> stays on 3.14, runs uv python upgrade ----
    $uvBin = Join-Path $tmpRoot "interactive-skip\home\.local\bin"
    $c = Run-PyCase -Name "interactive-skip" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "s`n"
    Check "interactive-skip: exit 0" ((Rc $c) -eq "0")
    Check "interactive-skip: does NOT install 3.15" (-not (HasCall $c "python install 3.15"))
    Check "interactive-skip: runs uv python upgrade" (HasCall $c "python upgrade")
    Check "interactive-skip: logs skip" ((LogText $c).Contains("Skipping Python 3.15"))
    Check "interactive-skip: OK|python|Python 3.14.11 (uv)" (HasRow $c "OK|python|Python 3.14.11 (uv)")

    # --- 8. Interactive [x] abort -> exits 2, no mutations -------------------
    $uvBin = Join-Path $tmpRoot "interactive-abort\home\.local\bin"
    $c = Run-PyCase -Name "interactive-abort" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "x`n"
    Check "interactive-abort: exit 2" ((Rc $c) -eq "2")
    Check "interactive-abort: no mutations" (-not (HasCall $c "python install 3.") -and -not (HasCall $c "python install --default") -and -not (HasCall $c "python upgrade") -and -not (HasCall $c "python uninstall"))

    # --- 9. Invalid input & empty Enter -> re-asks ---------------------------
    $uvBin = Join-Path $tmpRoot "interactive-reask\home\.local\bin"
    $c = Run-PyCase -Name "interactive-reask" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "`nbogus`nz`ns`n"
    Check "interactive-reask: exit 0" ((Rc $c) -eq "0")
    Check "interactive-reask: prints please type one of u/i/s/x" ((ConsoleOut $c).Contains("please type one of u/i/s/x"))
    Check "interactive-reask: runs skip path" (HasCall $c "python upgrade")

    # --- 10. EOF at main menu -> safe default s ------------------------------
    $uvBin = Join-Path $tmpRoot "interactive-eof-main\home\.local\bin"
    $c = Run-PyCase -Name "interactive-eof-main" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput ""
    Check "interactive-eof-main: exit 0" ((Rc $c) -eq "0")
    Check "interactive-eof-main: defaults to s" (-not (HasCall $c "python install 3.15") -and (HasCall $c "python upgrade"))
    Check "interactive-eof-main: EOF warning logged" ((LogText $c).Contains("No input at prompt (EOF)"))

    # --- 11. EOF at [y/n] -> safe default n ----------------------------------
    $uvBin = Join-Path $tmpRoot "interactive-eof-def\home\.local\bin"
    $c = Run-PyCase -Name "interactive-eof-def" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "i`n"
    Check "interactive-eof-def: exit 0" ((Rc $c) -eq "0")
    Check "interactive-eof-def: defaults to n (no --default)" ((HasCall $c "python install 3.15 --upgrade") -and -not (HasCall $c "python install 3.15 --default"))
    Check "interactive-eof-def: EOF warning logged" ((LogText $c).Contains("No input at prompt (EOF)"))

    # --- 11b. Multi-minor: 3.13 default + 3.14 install-dir alongside -> [u] uninstalls 3.13 (NOT 3.14)
    $uvBin = Join-Path $tmpRoot "multi-minor-default\home\.local\bin"
    $c = Run-PyCase -Name "multi-minor-default" -CatalogJson (Json-MultiMinorDefault313 $uvBin) -InitialPyVer "3.13.5" -Interactive -InteractiveInput "u`n"
    Check "multi-minor-default: exit 0" ((Rc $c) -eq "0")
    Check "multi-minor-default: uninstalls default 3.13" (HasCall $c "python uninstall 3.13")
    Check "multi-minor-default: MUST NOT uninstall alongside 3.14" (-not (HasCall $c "python uninstall 3.14"))
    Check "multi-minor-default: logs remaining minor 3.14 without uninstalled 3.13" ((LogText $c).Contains("Other installed Python minors (3.14) were left untouched"))
    Check "multi-minor-default: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 12. AITOOLS_FORCE=1 on interactive console -> no prompt, install + default
    $uvBin = Join-Path $tmpRoot "force-flag\home\.local\bin"
    $c = Run-PyCase -Name "force-flag" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -Interactive -InteractiveInput "" -ExtraEnv @{ AITOOLS_FORCE = "1" }
    Check "force-flag: exit 0" ((Rc $c) -eq "0")
    Check "force-flag: zero prompt" (-not (ConsoleOut $c).Contains("choice [u/i/s/x]"))
    Check "force-flag: installs 3.15 --default --upgrade" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "force-flag: keeps 3.14 (no uninstall)" (-not (HasCall $c "python uninstall"))
    Check "force-flag: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 13. Non-interactive stdin -> no prompt, install + default -----------
    $uvBin = Join-Path $tmpRoot "noninteractive-stdin\home\.local\bin"
    $c = Run-PyCase -Name "noninteractive-stdin" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11"
    Check "noninteractive-stdin: exit 0" ((Rc $c) -eq "0")
    Check "noninteractive-stdin: installs 3.15 --default --upgrade" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "noninteractive-stdin: keeps 3.14 (no uninstall)" (-not (HasCall $c "python uninstall"))
    Check "noninteractive-stdin: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 14. -DryRun and AITOOLS_DRY_RUN=1 -----------------------------------
    $uvBin = Join-Path $tmpRoot "dry-run-flag\home\.local\bin"
    $c = Run-PyCase -Name "dry-run-flag" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -ScriptArgs @("-DryRun")
    Check "dry-run -DryRun: exit 0" ((Rc $c) -eq "0")
    Check "dry-run -DryRun: no mutation" (-not (HasCall $c "python install 3.") -and -not (HasCall $c "python upgrade") -and -not (HasCall $c "python uninstall"))
    Check "dry-run -DryRun: OK|python|dry-run:" (HasRowPrefix $c "OK|python|dry-run:")

    $uvBin = Join-Path $tmpRoot "dry-run-env\home\.local\bin"
    $c = Run-PyCase -Name "dry-run-env" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -ExtraEnv @{ AITOOLS_DRY_RUN = "1" }
    Check "dry-run AITOOLS_DRY_RUN=1: exit 0" ((Rc $c) -eq "0")
    Check "dry-run AITOOLS_DRY_RUN=1: no mutation" (-not (HasCall $c "python install 3.") -and -not (HasCall $c "python upgrade") -and -not (HasCall $c "python uninstall"))
    Check "dry-run AITOOLS_DRY_RUN=1: OK|python|dry-run:" (HasRowPrefix $c "OK|python|dry-run:")

    # --- 15. Stderr isolation ------------------------------------------------
    $uvBin = Join-Path $tmpRoot "stderr-isolation\home\.local\bin"
    $c = Run-PyCase -Name "stderr-isolation" -CatalogJson (Json-314Older $uvBin) -InitialPyVer "3.14.11" -InitialPyStderr "Warning: noisy python stderr" -ExtraEnv @{
        STUB_UV_LIST_STDERR = "warning: noisy uv stderr {not json"
        STUB_UV_PY_STDERR   = "Warning: noisy python stderr"
    }
    Check "stderr-isolation: exit 0" ((Rc $c) -eq "0")
    Check "stderr-isolation: JSON parsed cleanly and installed 3.15" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "stderr-isolation: OK|python|Python 3.15.3 (uv) clean" (HasRow $c "OK|python|Python 3.15.3 (uv)")
    Check "stderr-isolation: no Warning leaked to summary" (-not (FileText (Join-Path $c "summary")).Contains("Warning:"))

    # --- 16b. No-default latest minor (install-dir binary only, no bin shim) -> repairs default
    $c = Run-PyCase -Name "no-default-repair" -CatalogJson (Json-315NoDefault)
    Check "no-default-repair: exit 0" ((Rc $c) -eq "0")
    Check "no-default-repair: runs install 3.15 --default to repair missing shim" (HasCall $c "python install 3.15 --default --upgrade --preview-features python-install-default")
    Check "no-default-repair: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 16. Old uv lacking --upgrade and --output-format --------------------
    $c = Run-PyCase -Name "old-uv-fallback" -ExtraEnv @{ STUB_UV_OLD = "1" }
    Check "old-uv-fallback: exit 0" ((Rc $c) -eq "0")
    Check "old-uv-fallback: emits WARN and ACTION" ((HasRowPrefix $c "WARN|python|") -and (HasRowPrefix $c "ACTION||Upgrade uv"))
    Check "old-uv-fallback: runs unpinned install without --upgrade" ((HasCall $c "python install --default --preview-features python-install-default") -and -not (HasCall $c "--upgrade"))
    Check "old-uv-fallback: OK|python|Python 3.15.3 (uv)" (HasRow $c "OK|python|Python 3.15.3 (uv)")

    # --- 17. No UTF-8 BOM on scripts/setup-python.ps1 ------------------------
    $script:C = $null
    $bytes = [IO.File]::ReadAllBytes($setup)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Check "nobom: scripts/setup-python.ps1 has no UTF-8 BOM" (-not $hasBom)
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tmpRoot) { Write-Output "warning: could not remove $tmpRoot" }
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
