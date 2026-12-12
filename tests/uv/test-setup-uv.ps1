# test-setup-uv.ps1 -- isolated-HOME regression tests for P0 fixes in
# scripts/setup-uv.ps1 on Windows.
#
# Cases (each runs under its own temp HOME, log dir, summary file, stub PATH):
#   winget-uptodate              winget reports 'No available upgrade' -> OK, no WARN
#   winget-no-pkg-self-ok        winget reports 'No installed package' -> MUST NOT log
#                                'uv already up to date'; runs `uv self update` + WARN
#   winget-no-pkg-self-fail      winget reports 'No installed package' and `uv self
#                                update` fails -> WARN + ACTION, MUST NOT log up to date
#   winget-upgrade-ok            winget upgrades uv cleanly -> OK, no WARN
#   nobom                        scripts/setup-uv.ps1 has no leading UTF-8 BOM
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/uv/test-setup-uv.sh).
# Usage: pwsh -NoProfile -File tests/uv/test-setup-uv.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/uv/test-setup-uv.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$setup = Join-Path $root "scripts\setup-uv.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("uv-test-" + [guid]::NewGuid().ToString("N"))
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
            foreach ($f in @("rc", "summary", "uv.calls", "winget.calls", "out")) {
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

function Make-Stubs([string]$BinDir) {
    $uvPs = Join-Path $BinDir "uv-stub.ps1"
    Write-NoBom $uvPs @'
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$UvArgs)
if ($env:STUB_UV_LOG) { Add-Content -LiteralPath $env:STUB_UV_LOG -Value ($UvArgs -join " ") }
if ($UvArgs.Count -ge 1 -and $UvArgs[0] -eq "--version") {
    if ($env:STUB_UV_VER_FILE -and (Test-Path -LiteralPath $env:STUB_UV_VER_FILE)) {
        Write-Output ([IO.File]::ReadAllText($env:STUB_UV_VER_FILE).Trim())
    } else {
        Write-Output "uv $($env:STUB_UV_VER)"
    }
    exit 0
}
if ($UvArgs.Count -ge 2 -and $UvArgs[0] -eq "self" -and $UvArgs[1] -eq "update") {
    if ($env:STUB_UV_SELF_RC -eq "0") {
        if ($env:STUB_UV_VER_FILE -and $env:STUB_UV_NEW_VER) {
            [IO.File]::WriteAllText($env:STUB_UV_VER_FILE, "uv $($env:STUB_UV_NEW_VER)")
        }
        Write-Output "Successfully upgraded uv"
        exit 0
    } else {
        [Console]::Error.WriteLine("error: self-update is not available for this installation")
        exit ([int]$env:STUB_UV_SELF_RC)
    }
}
exit 0
'@
    Write-NoBom (Join-Path $BinDir "uv.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$uvPs`" %*`r`nexit /b %ERRORLEVEL%`r`n"

    $wgPs = Join-Path $BinDir "winget-stub.ps1"
    Write-NoBom $wgPs @'
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$WgArgs)
if ($env:STUB_WINGET_LOG) { Add-Content -LiteralPath $env:STUB_WINGET_LOG -Value ($WgArgs -join " ") }
if ($env:STUB_WINGET_OUT) { Write-Output $env:STUB_WINGET_OUT }
exit ([int]$env:STUB_WINGET_RC)
'@
    Write-NoBom (Join-Path $BinDir "winget.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$wgPs`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Run-UvCase {
    param(
        [string]$Name,
        [string]$UvVer = "0.10.8",
        [string]$UvNewVer = "0.13.15",
        [int]$SelfRc = 0,
        [string]$WingetOut = "",
        [int]$WingetRc = 0
    )
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    $homeDir = Join-Path $c "home"
    $binDir = Join-Path $c "bin"
    $logsDir = Join-Path $c "logs"
    foreach ($d in @($homeDir, $binDir, $logsDir)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    Make-Stubs $binDir
    $summaryFile = Join-Path $c "summary"
    $uvLog = Join-Path $c "uv.calls"
    $wgLog = Join-Path $c "winget.calls"
    $verFile = Join-Path $c "uv.ver"
    Write-NoBom $summaryFile ""
    Write-NoBom $uvLog ""
    Write-NoBom $wgLog ""
    Write-NoBom $verFile "uv $UvVer"

    $vars = @{
        HOME                 = $homeDir
        USERPROFILE          = $homeDir
        PATH                 = "$binDir;$env:SystemRoot\System32;$env:SystemRoot"
        AITOOLS_LOG_DIR      = $logsDir
        AITOOLS_SUMMARY_FILE = $summaryFile
        STUB_UV_LOG          = $uvLog
        STUB_UV_VER          = $UvVer
        STUB_UV_NEW_VER      = $UvNewVer
        STUB_UV_VER_FILE     = $verFile
        STUB_UV_SELF_RC      = "$SelfRc"
        STUB_WINGET_LOG      = $wgLog
        STUB_WINGET_OUT      = $WingetOut
        STUB_WINGET_RC       = "$WingetRc"
    }
    $saved = @{}
    foreach ($k in $vars.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $vars[$k])
    }
    try {
        $null | & $pwshExe -NoProfile -NonInteractive -File $setup *> (Join-Path $c "out")
        Write-NoBom (Join-Path $c "rc") "$LASTEXITCODE"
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
function HasUvCall($c, [string]$Text) { (FileText (Join-Path $c "uv.calls")).Contains($Text) }
function OutText($c) { FileText (Join-Path $c "out") }

try {
    # --- 1. Winget up to date ------------------------------------------------
    $c = Run-UvCase -Name "winget-uptodate" -UvVer "0.13.15" -WingetOut "No available upgrade found." -WingetRc 0
    Check "winget-uptodate: exit 0" ((Rc $c) -eq "0")
    Check "winget-uptodate: OK|uv|uv 0.13.15" (HasRow $c "OK|uv|uv 0.13.15")
    Check "winget-uptodate: no WARN or ERROR" (-not (HasRowPrefix $c "WARN|") -and -not (HasRowPrefix $c "ERROR|"))

    # --- 2. Winget 'No installed package' + uv self update succeeds ----------
    $c = Run-UvCase -Name "winget-no-pkg-self-ok" -UvVer "0.10.8" -UvNewVer "0.13.15" -SelfRc 0 -WingetOut "No installed package found matching input criteria." -WingetRc 1
    Check "winget-no-pkg-self-ok: exit 0" ((Rc $c) -eq "0")
    Check "winget-no-pkg-self-ok: MUST NOT say 'uv already up to date'" (-not (OutText $c).Contains("uv already up to date"))
    Check "winget-no-pkg-self-ok: runs uv self update" (HasUvCall $c "self update")
    Check "winget-no-pkg-self-ok: emits WARN about non-winget uv" (HasRowPrefix $c "WARN|uv|")
    Check "winget-no-pkg-self-ok: emits OK|uv|uv 0.13.15" (HasRow $c "OK|uv|uv 0.13.15")

    # --- 3. Winget 'No installed package' + uv self update fails -------------
    $c = Run-UvCase -Name "winget-no-pkg-self-fail" -UvVer "0.10.8" -UvNewVer "0.10.8" -SelfRc 1 -WingetOut "No installed package found matching input criteria." -WingetRc 1
    Check "winget-no-pkg-self-fail: exit 0 (existing uv works)" ((Rc $c) -eq "0")
    Check "winget-no-pkg-self-fail: MUST NOT say 'uv already up to date'" (-not (OutText $c).Contains("uv already up to date"))
    Check "winget-no-pkg-self-fail: runs uv self update" (HasUvCall $c "self update")
    Check "winget-no-pkg-self-fail: emits WARN and ACTION" ((HasRowPrefix $c "WARN|uv|") -and (HasRowPrefix $c "ACTION||"))
    Check "winget-no-pkg-self-fail: still emits OK|uv|uv 0.10.8" (HasRow $c "OK|uv|uv 0.10.8")

    # --- 4. Winget upgrade succeeds ------------------------------------------
    $c = Run-UvCase -Name "winget-upgrade-ok" -UvVer "0.13.15" -WingetOut "Successfully installed" -WingetRc 0
    Check "winget-upgrade-ok: exit 0" ((Rc $c) -eq "0")
    Check "winget-upgrade-ok: OK|uv|uv 0.13.15" (HasRow $c "OK|uv|uv 0.13.15")
    Check "winget-upgrade-ok: no WARN or ERROR" (-not (HasRowPrefix $c "WARN|") -and -not (HasRowPrefix $c "ERROR|"))

    # --- 5. No UTF-8 BOM on scripts/setup-uv.ps1 -----------------------------
    $script:C = $null
    $bytes = [IO.File]::ReadAllBytes($setup)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Check "nobom: scripts/setup-uv.ps1 has no UTF-8 BOM" (-not $hasBom)
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tmpRoot) { Write-Output "warning: could not remove $tmpRoot" }
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
