# test-setup-brew.ps1 -- isolated-HOME tests for scripts/setup-brew.ps1 on Windows.
#
# Homebrew is macOS-only in aitools; on Windows setup-brew.ps1 reports one OK row
# "n/a (windows)" and changes nothing.
#
# Cases (each runs under its own temp HOME, log dir, and summary file):
#   plain       exits 0, emits OK|brew|n/a (windows), no WARN or ERROR rows
#   dryrun-flag -DryRun -> exits 0, logs [DRY RUN], emits OK|brew|n/a (windows)
#   dryrun-env  AITOOLS_DRY_RUN=1 -> exits 0, logs [DRY RUN], emits OK|brew|n/a (windows)
#   wiring      aitools-install.ps1 has Step 0b: Homebrew before Step 1: gh CLI
#               and "setup-brew" in Get-InstallTool
#   nobom       scripts/setup-brew.ps1 has no leading UTF-8 BOM
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/brew/test-setup-brew.sh).
# Usage: pwsh -NoProfile -File tests/brew/test-setup-brew.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/brew/test-setup-brew.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$setup = Join-Path $root "scripts\setup-brew.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("brew-test-" + [guid]::NewGuid().ToString("N"))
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

function Run-Case {
    param([string]$Name, [string[]]$ScriptArgs = @(), [hashtable]$Env = @{})
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    foreach ($d in @("home", "logs")) {
        New-Item -ItemType Directory -Path (Join-Path $c $d) -Force | Out-Null
    }
    $vars = @{
        HOME                 = (Join-Path $c "home")
        USERPROFILE          = (Join-Path $c "home")
        AITOOLS_LOG_DIR      = (Join-Path $c "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $c "summary")
        AITOOLS_DRY_RUN      = $null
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
    # --- 1. Plain run -> n/a (windows) ---------------------------------------
    $c = Run-Case -Name "plain"
    Check "plain: exit 0" ((Rc $c) -eq "0")
    Check "plain: OK|brew|n/a (windows)" (HasRow $c "OK|brew|n/a (windows)")
    Check "plain: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))
    Check "plain: log explains macOS-only" ((FileText (Join-Path $c "out")) -match 'n/a on windows')

    # --- 2. -DryRun flag -----------------------------------------------------
    $c = Run-Case -Name "dryrun-flag" -ScriptArgs @("-DryRun")
    Check "dryrun -DryRun: exit 0" ((Rc $c) -eq "0")
    Check "dryrun -DryRun: logs [DRY RUN]" ((FileText (Join-Path $c "out")) -match '\[DRY RUN\]')
    Check "dryrun -DryRun: OK|brew|n/a (windows)" (HasRow $c "OK|brew|n/a (windows)")

    # --- 3. AITOOLS_DRY_RUN=1 env var ----------------------------------------
    $c = Run-Case -Name "dryrun-env" -Env @{ AITOOLS_DRY_RUN = "1" }
    Check "dryrun AITOOLS_DRY_RUN=1: exit 0" ((Rc $c) -eq "0")
    Check "dryrun AITOOLS_DRY_RUN=1: logs [DRY RUN]" ((FileText (Join-Path $c "out")) -match '\[DRY RUN\]')
    Check "dryrun AITOOLS_DRY_RUN=1: OK|brew|n/a (windows)" (HasRow $c "OK|brew|n/a (windows)")

    # --- 4. Installer wiring & no UTF-8 BOM ----------------------------------
    $script:C = $null
    $instText = [IO.File]::ReadAllText((Join-Path $root "scripts\aitools-install.ps1"))
    $s0 = $instText.IndexOf("0. System prerequisites")
    $s0b = $instText.IndexOf("Step 0b: Homebrew")
    $s1 = $instText.IndexOf("Step 1: gh CLI")
    $hasTool = $instText.Contains('"setup-brew"')
    Check "wiring: aitools-install.ps1 has Step 0b: Homebrew before Step 1: gh CLI" ($s0 -gt 0 -and $s0 -lt $s0b -and $s0b -lt $s1 -and $hasTool)

    $bytes = [IO.File]::ReadAllBytes($setup)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Check "nobom: scripts/setup-brew.ps1 has no UTF-8 BOM" (-not $hasBom)
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tmpRoot) { Write-Output "warning: could not remove $tmpRoot" }
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
