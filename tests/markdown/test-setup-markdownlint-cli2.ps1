# test-setup-markdownlint-cli2.ps1 -- isolated-HOME tests for scripts/setup-markdownlint-cli2.ps1 on Windows.
#
# Cases (each runs under its own temp HOME, log dir, summary file, stubbed PATH,
# AITOOLS_PERSISTENT_PATH, and AITOOLS_SKIP_REFRESH_PATH=1 -- never touches real
# HOME or host global npm):
#   fresh-install                node 22 + npm, absent -> npm install -g @latest, --help exit 2, OK|0.25.0
#   upgrade-outdated             existing 0.24.1 -> npm install -g @latest runs (no silent skip) -> OK|0.25.0
#   uptodate                     existing 0.25.0 -> npm install -g @latest runs -> OK|0.25.0, no WARN/ERROR
#   upgrade-fail                 existing 0.24.1 in npm prefix, npm fails -> exit 0, WARN + OK|0.24.1
#   shadow-install-fail          shadow binary outside npm prefix, npm fails -> exit 1, ERROR + ACTION, no OK
#   shadow-nonpreferred          unknown binary earlier on PATH -> not deleted, exit 1, shadowed ERROR+ACTION
#   missing-node                 node absent -> exit 1, ERROR + ACTION, npm not called
#   old-node                     node v20.18.0 (< 22) -> exit 1, ERROR + ACTION, npm not called
#   missing-npm                  node 22 present, npm absent -> exit 1, ERROR + ACTION
#   persistent-path-missing      install dir absent from persistent PATH -> exit 1, ERROR + ACTION
#   persistent-path-empty        explicit empty AITOOLS_PERSISTENT_PATH -> exit 1, no host registry fallback
#   persistent-path-case         install dir in persistent PATH with different case -> exit 0, OK|0.25.0
#   dryrun-fresh                 -DryRun absent -> exit 0, dry-run: would install, zero npm calls
#   dryrun-existing-env          AITOOLS_DRY_RUN=1 existing -> exit 0, dry-run: would upgrade, zero npm calls
#   cli-help                     -Help -> exit 0, prints usage, zero npm calls, no summary rows
#   ps1-shim-install             npm .ps1 shim only -> Get-MdlintVersion & PATH check succeed, OK|0.25.0
#   ps1-shim-shadow              shadow .ps1 shim earlier on PATH -> not deleted, exit 1, shadowed ERROR+ACTION
#   strict-native-eap            in-process under $ErrorActionPreference=Stop + $PSNativeCommandUseErrorActionPreference=true -> exit 0
#   strict-native-eap-upgfail    in-process upgrade failure under strict native EAP -> exit 0, WARN + OK
#   help-exit-0                  --help exit 0 (not just exit 2) also parses bare semver
#   nobom-crlf                   scripts/setup-markdownlint-cli2.ps1 has zero UTF-8 BOM and CRLF endings
#
# Platform: Windows only (pwsh 7; on macOS/Linux refuses with exit 1; macOS/Linux
# twin is tests/markdown/test-setup-markdownlint-cli2.sh).
# Usage: pwsh -NoProfile -File tests/markdown/test-setup-markdownlint-cli2.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content $PSCommandPath | Select-Object -Skip 1)) {
        if ($l -notmatch '^#') { break }
        $l
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/markdown/test-setup-markdownlint-cli2.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$setup = Join-Path $root "scripts\setup-markdownlint-cli2.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("mdlint-test-" + [guid]::NewGuid().ToString("N"))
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
            foreach ($f in @("rc", "summary", "npm.calls", "mdlint.calls", "out")) {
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

function Make-MdlintStub([string]$Dir, [string]$Ver, [int]$HelpRc = 2, [string]$ShimType = "cmd") {
    $body = @'
$A = @($args)
if ($env:STUB_MDLINT_LOG) { Add-Content -LiteralPath $env:STUB_MDLINT_LOG -Value ($A -join " ") }
foreach ($x in $A) {
    if ($x -eq "--version" -or $x -eq "-v") {
        [Console]::Error.WriteLine("FATAL: --version must NEVER be invoked on markdownlint-cli2")
        exit 99
    }
}
if ($A.Count -ge 1 -and ($A[0] -eq "--help" -or $A[0] -eq "-h")) {
    Write-Output "markdownlint-cli2 v__VER__ (markdownlint v0.42.2)"
    Write-Output "https://github.com/DavidAnson/markdownlint-cli2"
    & "$env:SystemRoot\System32\cmd.exe" /c "exit __HRC__"
    exit $LASTEXITCODE
}
exit 0
'@
    $body = $body.Replace("__VER__", $Ver).Replace("__HRC__", "$HelpRc")
    if ($ShimType -eq "cmd" -or $ShimType -eq "both") {
        $ps = Join-Path $Dir "markdownlint-cli2-stub.ps1"
        Write-NoBom $ps $body
        Write-NoBom (Join-Path $Dir "markdownlint-cli2.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
    }
    if ($ShimType -eq "ps1" -or $ShimType -eq "both") {
        Write-NoBom (Join-Path $Dir "markdownlint-cli2.ps1") $body
    }
}

function Make-NodeStub([string]$Dir, [string]$Ver) {
    $ps = Join-Path $Dir "node-stub.ps1"
    Write-NoBom $ps "if (`$args.Count -ge 1 -and (`$args[0] -eq '--version' -or `$args[0] -eq '-v')) { Write-Output '$Ver'; exit 0 }`r`nexit 0`r`n"
    Write-NoBom (Join-Path $Dir "node.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Make-NpmStub([string]$ToolsDir, [string]$NpmPrefix, [string]$TargetVer, [string]$Mode = "ok", [int]$HelpRc = 2) {
    $ps = Join-Path $ToolsDir "npm-stub.ps1"
    $body = @'
$A = @($args)
if ($env:STUB_NPM_LOG) { Add-Content -LiteralPath $env:STUB_NPM_LOG -Value ($A -join " ") }
$prefix = $env:STUB_NPM_PREFIX
$targetVer = $env:STUB_TARGET_VER
$mode = $env:STUB_NPM_MODE
$helpRc = [int]$env:STUB_HELP_RC
$pwsh = $env:STUB_PWSH_EXE
if ($A.Count -ge 1 -and $A[0] -eq "prefix") {
    Write-Output $prefix
    exit 0
}
if ($A.Count -ge 3 -and $A[0] -eq "config" -and $A[1] -eq "get" -and $A[2] -eq "prefix") {
    Write-Output $prefix
    exit 0
}
if ($A.Count -ge 1 -and $A[0] -eq "install") {
    if ($mode -eq "fail") {
        [Console]::Error.WriteLine("npm error network request failed")
        exit 1
    }
    if (-not (Test-Path -LiteralPath $prefix)) { New-Item -ItemType Directory -Path $prefix -Force | Out-Null }
    $mdBody = @"
`$M = @(`$args)
if (`$env:STUB_MDLINT_LOG) { Add-Content -LiteralPath `$env:STUB_MDLINT_LOG -Value (`$M -join " ") }
foreach (`$x in `$M) {
    if (`$x -eq "--version" -or `$x -eq "-v") {
        [Console]::Error.WriteLine("FATAL: --version must NEVER be invoked on markdownlint-cli2")
        exit 99
    }
}
if (`$M.Count -ge 1 -and (`$M[0] -eq "--help" -or `$M[0] -eq "-h")) {
    Write-Output "markdownlint-cli2 v$targetVer (markdownlint v0.42.2)"
    Write-Output "https://github.com/DavidAnson/markdownlint-cli2"
    & "`$env:SystemRoot\System32\cmd.exe" /c "exit $helpRc"
    exit `$LASTEXITCODE
}
exit 0
"@
    $shimType = if ($env:STUB_SHIM_TYPE) { $env:STUB_SHIM_TYPE } else { "cmd" }
    $utf8 = [Text.UTF8Encoding]::new($false)
    if ($shimType -eq "cmd" -or $shimType -eq "both") {
        $mdPs = Join-Path $prefix "markdownlint-cli2-stub.ps1"
        [IO.File]::WriteAllText($mdPs, $mdBody, $utf8)
        [IO.File]::WriteAllText((Join-Path $prefix "markdownlint-cli2.cmd"), "@echo off`r`n`"$pwsh`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$mdPs`" %*`r`nexit /b %ERRORLEVEL%`r`n", $utf8)
    }
    if ($shimType -eq "ps1" -or $shimType -eq "both") {
        [IO.File]::WriteAllText((Join-Path $prefix "markdownlint-cli2.ps1"), $mdBody, $utf8)
    }
    Write-Output "changed 88 packages in 329ms"
    exit 0
}
exit 0
'@
    Write-NoBom $ps $body
    Write-NoBom (Join-Path $ToolsDir "npm.cmd") "@echo off`r`n`"$pwshExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$ps`" %*`r`nexit /b %ERRORLEVEL%`r`n"
}

function Run-MdlintCase {
    param(
        [string]$Name,
        [string]$NodeVer = "v22.14.0",
        [bool]$WithNode = $true,
        [bool]$WithNpm = $true,
        [string]$ExistingVer = "",
        [string]$ShadowVer = "",
        [string]$TargetVer = "0.25.0",
        [string]$NpmMode = "ok",
        [int]$HelpRc = 2,
        [string]$PersistentPathMode = "match",
        [string]$ShimType = "cmd",
        [bool]$StrictNativeEap = $false,
        [string[]]$ScriptArgs = @(),
        [hashtable]$ExtraEnv = @{}
    )
    $c = Join-Path $tmpRoot $Name
    $script:C = $c
    $homeDir = Join-Path $c "home"
    $logsDir = Join-Path $c "logs"
    $toolsDir = Join-Path $c "tools"
    $npmPrefix = Join-Path $c "npm-global"
    $shadowDir = Join-Path $c "custom-bin"
    foreach ($d in @($homeDir, $logsDir, $toolsDir, $npmPrefix, $shadowDir)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    if ($WithNode) { Make-NodeStub $toolsDir $NodeVer }
    if ($WithNpm) { Make-NpmStub $toolsDir $npmPrefix $TargetVer $NpmMode $HelpRc }
    if ($ExistingVer) { Make-MdlintStub $npmPrefix $ExistingVer $HelpRc $ShimType }
    if ($ShadowVer) { Make-MdlintStub $shadowDir $ShadowVer $HelpRc $ShimType }

    $summaryFile = Join-Path $c "summary"
    $npmLog = Join-Path $c "npm.calls"
    $mdLog = Join-Path $c "mdlint.calls"
    Write-NoBom $summaryFile ""
    Write-NoBom $npmLog ""
    Write-NoBom $mdLog ""

    $pathParts = @()
    if ($ShadowVer) { $pathParts += $shadowDir }
    $pathParts += $npmPrefix
    $pathParts += $toolsDir
    $pathParts += "$env:SystemRoot\System32"
    $pathParts += "$env:SystemRoot"

    $persistPath = switch ($PersistentPathMode) {
        "match"   { $npmPrefix }
        "upper"   { $npmPrefix.ToUpperInvariant() }
        "missing" { Join-Path $c "unrelated-dir" }
        "empty"   { "" }
        default   { $npmPrefix }
    }

    $vars = @{
        HOME                      = $homeDir
        USERPROFILE               = $homeDir
        PATH                      = ($pathParts -join ";")
        AITOOLS_LOG_DIR           = $logsDir
        AITOOLS_SUMMARY_FILE      = $summaryFile
        AITOOLS_DRY_RUN           = $null
        AITOOLS_PERSISTENT_PATH   = $persistPath
        AITOOLS_SKIP_REFRESH_PATH = "1"
        STUB_NPM_LOG              = $npmLog
        STUB_MDLINT_LOG           = $mdLog
        STUB_NPM_PREFIX           = $npmPrefix
        STUB_TARGET_VER           = $TargetVer
        STUB_NPM_MODE             = $NpmMode
        STUB_HELP_RC              = "$HelpRc"
        STUB_SHIM_TYPE            = $ShimType
        STUB_PWSH_EXE             = $pwshExe
        STUB_SETUP_SCRIPT         = $setup
    }
    foreach ($k in $ExtraEnv.Keys) { $vars[$k] = $ExtraEnv[$k] }

    $saved = @{}
    foreach ($k in $vars.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $vars[$k])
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
    # --- 1. Fresh install ----------------------------------------------------
    $c = Run-MdlintCase -Name "fresh-install"
    Check "fresh-install: exit 0" ((Rc $c) -eq "0")
    Check "fresh-install: npm install -g markdownlint-cli2@latest invoked" ((FileText (Join-Path $c "npm.calls")) -match 'install -g markdownlint-cli2@latest')
    Check "fresh-install: --help invoked and --version NEVER invoked" (((FileText (Join-Path $c "mdlint.calls")) -match '--help') -and ((FileText (Join-Path $c "mdlint.calls")) -notmatch '--version'))
    Check "fresh-install: OK|markdownlint-cli2|0.25.0 emitted" (HasRow $c "OK|markdownlint-cli2|0.25.0")
    Check "fresh-install: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 2. Outdated rerun upgrade -------------------------------------------
    $c = Run-MdlintCase -Name "upgrade-outdated" -ExistingVer "0.24.1" -TargetVer "0.25.0"
    Check "upgrade-outdated: exit 0" ((Rc $c) -eq "0")
    Check "upgrade-outdated: npm install -g markdownlint-cli2@latest invoked" ((FileText (Join-Path $c "npm.calls")) -match 'install -g markdownlint-cli2@latest')
    Check "upgrade-outdated: OK|markdownlint-cli2|0.25.0 emitted" (HasRow $c "OK|markdownlint-cli2|0.25.0")
    Check "upgrade-outdated: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 3. Already up-to-date idempotency -----------------------------------
    $c = Run-MdlintCase -Name "uptodate" -ExistingVer "0.25.0" -TargetVer "0.25.0"
    Check "uptodate: exit 0" ((Rc $c) -eq "0")
    Check "uptodate: npm install -g markdownlint-cli2@latest invoked" ((FileText (Join-Path $c "npm.calls")) -match 'install -g markdownlint-cli2@latest')
    Check "uptodate: OK|markdownlint-cli2|0.25.0 emitted" (HasRow $c "OK|markdownlint-cli2|0.25.0")
    Check "uptodate: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    # --- 4. Upgrade failure fallback -> WARN + OK, exit 0 --------------------
    $c = Run-MdlintCase -Name "upgrade-fail" -ExistingVer "0.24.1" -NpmMode "fail"
    Check "upgrade-fail: exit 0 (existing CLI works)" ((Rc $c) -eq "0")
    Check "upgrade-fail: WARN npm upgrade failed" (RowLike $c '^WARN\|markdownlint-cli2\|npm upgrade failed')
    Check "upgrade-fail: still emits OK|markdownlint-cli2|0.24.1" (HasRow $c "OK|markdownlint-cli2|0.24.1")
    Check "upgrade-fail: no ERROR rows" (-not (RowLike $c '^ERROR\|'))

    # --- 4b. Shadow binary outside npm prefix + npm install fails -> ERROR ---
    $c = Run-MdlintCase -Name "shadow-install-fail" -ShadowVer "0.19.0" -NpmMode "fail"
    Check "shadow-install-fail: exit 1 (shadow binary must NOT produce false OK)" ((Rc $c) -eq "1")
    Check "shadow-install-fail: shadow binary NOT deleted" (Test-Path -LiteralPath (Join-Path $c "custom-bin\markdownlint-cli2.cmd"))
    Check "shadow-install-fail: ERROR npm install failed" (RowLike $c '^ERROR\|markdownlint-cli2\|npm install failed\|')
    Check "shadow-install-fail: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "shadow-install-fail: no false-OK emitted" (-not (RowLike $c '^OK\|markdownlint-cli2\|'))

    # --- 5. Non-preferred shadow binary -> not deleted, ERROR shadowed -------
    $c = Run-MdlintCase -Name "shadow-nonpreferred" -ShadowVer "0.20.0"
    Check "shadow-nonpreferred: exit 1" ((Rc $c) -eq "1")
    Check "shadow-nonpreferred: shadow binary NOT deleted" (Test-Path -LiteralPath (Join-Path $c "custom-bin\markdownlint-cli2.cmd"))
    Check "shadow-nonpreferred: ERROR shadowed recorded" (RowLike $c '^ERROR\|markdownlint-cli2\|shadowed\|')
    Check "shadow-nonpreferred: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "shadow-nonpreferred: no false-OK emitted" (-not (RowLike $c '^OK\|markdownlint-cli2\|'))

    # --- 6. Missing node -> exit 1 + ERROR + ACTION --------------------------
    $c = Run-MdlintCase -Name "missing-node" -WithNode $false
    Check "missing-node: exit 1" ((Rc $c) -eq "1")
    Check "missing-node: ERROR Node.js not found" (RowLike $c '^ERROR\|markdownlint-cli2\|Node\.js not found\|')
    Check "missing-node: npm NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "npm.calls"))))
    Check "missing-node: ACTION emitted" (RowLike $c '^ACTION\|\|')

    # --- 7. Node < 22 -> exit 1 + ERROR + ACTION -----------------------------
    $c = Run-MdlintCase -Name "old-node" -NodeVer "v20.18.0"
    Check "old-node: exit 1" ((Rc $c) -eq "1")
    Check "old-node: ERROR Node.js >= 22 required" (RowLike $c '^ERROR\|markdownlint-cli2\|Node\.js >= 22 required\|')
    Check "old-node: npm NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "npm.calls"))))
    Check "old-node: ACTION emitted" (RowLike $c '^ACTION\|\|')

    # --- 8. Missing npm -> exit 1 + ERROR + ACTION ---------------------------
    $c = Run-MdlintCase -Name "missing-npm" -WithNpm $false
    Check "missing-npm: exit 1" ((Rc $c) -eq "1")
    Check "missing-npm: ERROR npm not found" (RowLike $c '^ERROR\|markdownlint-cli2\|npm not found\|')
    Check "missing-npm: ACTION emitted" (RowLike $c '^ACTION\|\|')

    # --- 9. Missing from persistent PATH -> exit 1 + ERROR + ACTION ----------
    $c = Run-MdlintCase -Name "persistent-path-missing" -PersistentPathMode "missing"
    Check "persistent-path-missing: exit 1" ((Rc $c) -eq "1")
    Check "persistent-path-missing: ERROR installed but not on PATH" (RowLike $c '^ERROR\|markdownlint-cli2\|installed but not on PATH\|')
    Check "persistent-path-missing: ACTION emitted" (RowLike $c '^ACTION\|\|')

    # --- 9b. Explicit empty AITOOLS_PERSISTENT_PATH -> no host registry fallback
    $c = Run-MdlintCase -Name "persistent-path-empty" -PersistentPathMode "empty"
    Check "persistent-path-empty: exit 1" ((Rc $c) -eq "1")
    Check "persistent-path-empty: ERROR installed but not on PATH" (RowLike $c '^ERROR\|markdownlint-cli2\|installed but not on PATH\|')
    Check "persistent-path-empty: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "persistent-path-empty: no OK emitted" (-not (RowLike $c '^OK\|markdownlint-cli2\|'))
    $setupSrc = [IO.File]::ReadAllText($setup, $utf8NoBom)
    Check "persistent-path-empty: setup script checks Test-Path Env:\AITOOLS_PERSISTENT_PATH" ($setupSrc -match 'Test-Path\s+Env:\\AITOOLS_PERSISTENT_PATH')

    # --- 10. Persistent PATH case-insensitive match --------------------------
    $c = Run-MdlintCase -Name "persistent-path-case" -PersistentPathMode "upper"
    Check "persistent-path-case: exit 0" ((Rc $c) -eq "0")
    Check "persistent-path-case: OK|markdownlint-cli2|0.25.0 emitted" (HasRow $c "OK|markdownlint-cli2|0.25.0")

    # --- 11. Dry-run cases (-DryRun and AITOOLS_DRY_RUN=1) -------------------
    $c = Run-MdlintCase -Name "dryrun-fresh" -NpmMode "fail" -ScriptArgs @("-DryRun")
    Check "dryrun-fresh: exit 0" ((Rc $c) -eq "0")
    Check "dryrun-fresh: npm NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "npm.calls"))))
    Check "dryrun-fresh: OK|markdownlint-cli2|dry-run: would install" (HasRow $c "OK|markdownlint-cli2|dry-run: would install")

    $c = Run-MdlintCase -Name "dryrun-existing-env" -ExistingVer "0.25.0" -NpmMode "fail" -ExtraEnv @{ AITOOLS_DRY_RUN = "1" }
    Check "dryrun-existing-env: exit 0" ((Rc $c) -eq "0")
    Check "dryrun-existing-env: npm NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "npm.calls"))))
    Check "dryrun-existing-env: OK|markdownlint-cli2|dry-run: would upgrade" (HasRow $c "OK|markdownlint-cli2|dry-run: would upgrade")

    # --- 11b. -Help flag -> exit 0, prints usage, zero mutations -------------
    $c = Run-MdlintCase -Name "cli-help" -NpmMode "fail" -ScriptArgs @("-Help")
    Check "cli-help: exit 0" ((Rc $c) -eq "0")
    Check "cli-help: prints usage" ((FileText (Join-Path $c "out")) -match 'Usage:')
    Check "cli-help: npm NOT called" ([string]::IsNullOrWhiteSpace((FileText (Join-Path $c "npm.calls"))))
    Check "cli-help: no summary rows emitted" ((Rows $c).Count -eq 0)

    # --- 11c. .ps1-shim install and shadow detection (real npm shim layout) --
    $c = Run-MdlintCase -Name "ps1-shim-install" -ShimType "ps1"
    Check "ps1-shim-install: exit 0" ((Rc $c) -eq "0")
    Check "ps1-shim-install: OK|markdownlint-cli2|0.25.0 emitted" (HasRow $c "OK|markdownlint-cli2|0.25.0")
    Check "ps1-shim-install: resolved .ps1 shim path logged" ((FileText (Join-Path $c "out")) -match 'markdownlint-cli2\.ps1')
    Check "ps1-shim-install: --help invoked and --version NEVER invoked" (((FileText (Join-Path $c "mdlint.calls")) -match '--help') -and ((FileText (Join-Path $c "mdlint.calls")) -notmatch '--version'))
    Check "ps1-shim-install: no WARN or ERROR rows" (-not (RowLike $c '^(WARN|ERROR)\|'))

    $c = Run-MdlintCase -Name "ps1-shim-shadow" -ShimType "ps1" -ShadowVer "0.20.0"
    Check "ps1-shim-shadow: exit 1" ((Rc $c) -eq "1")
    Check "ps1-shim-shadow: shadow .ps1 NOT deleted" (Test-Path -LiteralPath (Join-Path $c "custom-bin\markdownlint-cli2.ps1"))
    Check "ps1-shim-shadow: ERROR shadowed recorded" (RowLike $c '^ERROR\|markdownlint-cli2\|shadowed\|')
    Check "ps1-shim-shadow: ACTION emitted" (RowLike $c '^ACTION\|\|')
    Check "ps1-shim-shadow: no false-OK emitted" (-not (RowLike $c '^OK\|markdownlint-cli2\|'))

    # --- 11d. In-process under strict EAP + PSNativeCommandUseErrorActionPreference
    $c = Run-MdlintCase -Name "strict-native-eap" -ShimType "both" -StrictNativeEap $true
    Check "strict-native-eap: exit 0 under strict native EAP" ((Rc $c) -eq "0")
    Check "strict-native-eap: OK|markdownlint-cli2|0.25.0 emitted" (HasRow $c "OK|markdownlint-cli2|0.25.0")
    Check "strict-native-eap: no NativeCommandExitException" ((FileText (Join-Path $c "out")) -notmatch 'NativeCommandExitException')
    Check "strict-native-eap: caller EAP and PSNativeCommandUseErrorActionPreference restored" ((FileText (Join-Path $c "out")) -match 'STRICT_EAP_RESTORED=True STRICT_NATIVE_RESTORED=True CHILD_RC=0')

    $c = Run-MdlintCase -Name "strict-native-eap-upgfail" -ExistingVer "0.24.1" -NpmMode "fail" -ShimType "both" -StrictNativeEap $true
    Check "strict-native-eap-upgfail: exit 0 on failing npm upgrade under strict native EAP" ((Rc $c) -eq "0")
    Check "strict-native-eap-upgfail: WARN + OK|0.24.1 emitted" ((RowLike $c '^WARN\|markdownlint-cli2\|npm upgrade failed') -and (HasRow $c "OK|markdownlint-cli2|0.24.1"))
    Check "strict-native-eap-upgfail: no NativeCommandExitException" ((FileText (Join-Path $c "out")) -notmatch 'NativeCommandExitException')
    Check "strict-native-eap-upgfail: caller EAP restored" ((FileText (Join-Path $c "out")) -match 'STRICT_EAP_RESTORED=True STRICT_NATIVE_RESTORED=True CHILD_RC=0')

    # --- 12. --help exit 0 also accepted -------------------------------------
    $c = Run-MdlintCase -Name "help-exit-0" -HelpRc 0
    Check "help-exit-0: exit 0 and OK|markdownlint-cli2|0.25.0" (((Rc $c) -eq "0") -and (HasRow $c "OK|markdownlint-cli2|0.25.0"))

    # --- 13. No UTF-8 BOM + CRLF on setup-markdownlint-cli2.ps1 --------------
    $script:C = $null
    $bytes = [IO.File]::ReadAllBytes($setup)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Check "nobom: scripts/setup-markdownlint-cli2.ps1 has zero UTF-8 BOM" (-not $hasBom)
    $rawText = [IO.File]::ReadAllText($setup, $utf8NoBom)
    $hasBareLf = [regex]::IsMatch($rawText, '(?<!\r)\n')
    Check "crlf: scripts/setup-markdownlint-cli2.ps1 uses CRLF line endings" (-not $hasBareLf)
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tmpRoot) { Write-Output "warning: could not remove $tmpRoot" }
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
