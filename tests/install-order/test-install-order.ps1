# test-install-order.ps1 -- Windows TDD tests for Issue #236:
#   - Phases A-E exact topological ordering & .sh/.ps1 parity in aitools-install.{sh,ps1}
#   - H5 unified Deploy-Configs / deploy_configs order in scripts/aitools.ps1 and scripts/aitools
#   - H7 Step 25 & Sync-RelayToCursorAgents Python lookup via Get-HarnessPython (finds bare python)
#   - Preservation of extraction markers and no UTF-8 BOM on modified .ps1 files
#
# Platform: Windows only (macOS/Linux twin: tests/install-order/test-install-order.sh).
# Safe to re-run under isolated temp HOME/USERPROFILE. Exit 1 on failure.
#
# Usage: pwsh -NoProfile -File tests/install-order/test-install-order.ps1 [-Help]

param([switch]$Help)
if ($Help) {
    foreach ($l in @(Get-Content -LiteralPath $PSCommandPath)) {
        if ($l -notmatch '^#') { break }
        $l -replace '^# ?', ''
    }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/install-order/test-install-order.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$suiteStart = Get-Date
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("install-order-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpRoot | Out-Null
$pwshExe = (Get-Process -Id $PID).Path

$script:pass = 0
$script:fail = 0
$script:skip = 0

function Check([string]$Name, [bool]$Cond, [string]$Detail = "") {
    if ($Cond) {
        Write-Output "PASS $Name"
        $script:pass++
    } else {
        Write-Output "FAIL $Name"
        if ($Detail) { Write-Output "      | $Detail" }
        $script:fail++
    }
}

function ReadLf([string]$Path) {
    ([IO.File]::ReadAllText($Path)) -replace "`r", ""
}

$expectedSteps = @(
    'Step 1: Homebrew',
    'Step 2: uv',
    'Step 3: Python',
    'Step 3b: pywinpty',
    'Step 4: Perl',
    'Step 5: Bash',
    'Step 6: Node.js',
    'Step 7: Rust (cargo)',
    'Step 8: Go',
    'Step 9: gh CLI',
    'Step 10: gh authentication',
    'Step 11: repos directory',
    'Step 11b: Google Drive detection',
    'Step 12: Writing config',
    'Step 13: Install aitools command',
    'Step 14: Shell integration',
    'Step 15: Claude Code CLI',
    'Step 16: Antigravity',
    'Step 17: Vercel CLI',
    'Step 18: Pandoc',
    'Step 19: Typst',
    'Step 20: Modal CLI',
    'Step 21: Datadog CLI',
    'Step 21b: markdownlint-cli2',
    'Step 22: Google Chrome',
    'Step 23: Deployed harness',
    'Step 24: Deploy configurations',
    'Step 25: Relay'
)

function Test-StepOrder([string]$Text, [string]$Pattern) {
    $matches = [regex]::Matches($Text, $Pattern, [Text.RegularExpressions.RegexOptions]::Multiline)
    $found = @($matches | ForEach-Object { $_.Groups[1].Value })
    if ($found.Count -ne $expectedSteps.Count) {
        return @{ Ok = $false; Detail = "step count $($found.Count) != $($expectedSteps.Count): $($found -join ', ')" }
    }
    for ($i = 0; $i -lt $expectedSteps.Count; $i++) {
        if (-not $found[$i].StartsWith($expectedSteps[$i], [StringComparison]::Ordinal)) {
            return @{ Ok = $false; Detail = "step[$i] got '$($found[$i])', want prefix '$($expectedSteps[$i])'" }
        }
    }
    return @{ Ok = $true; Detail = "" }
}

try {
    # --- 1. Static topological order & .sh/.ps1 parity -----------------------
    $instSh  = ReadLf (Join-Path $root "scripts\aitools-install.sh")
    $instPs1 = ReadLf (Join-Path $root "scripts\aitools-install.ps1")

    $rPs = Test-StepOrder $instPs1 '^Log "(Step [^"]+)"'
    Check "order: scripts/aitools-install.ps1 matches exact Phases A-E step sequence" $rPs.Ok $rPs.Detail

    $rSh = Test-StepOrder $instSh '^log "(Step [^"]+)"'
    Check "order: scripts/aitools-install.sh matches exact Phases A-E step sequence" $rSh.Ok $rSh.Detail

    Check "order: Get-InstallTool and install_tool map setup-markdownlint-cli2 -> markdownlint-cli2" `
        (($instPs1 -match '"setup-markdownlint-cli2"\s*\{\s*return\s+"markdownlint-cli2"\s*\}') -and ($instSh -match "setup-markdownlint-cli2\)\s*printf\s+'markdownlint-cli2'"))

    $wantDeploy = @(
        "setup-user-claude",
        "setup-user-cursor",
        "setup-user-antigravity",
        "setup-user-mcp",
        "setup-cursor-ide-mcp",
        "setup-user-skills",
        "setup-user-settings",
        "setup-user-hooks"
    )
    $mSh = [regex]::Match($instSh, '^DEPLOY_SCRIPTS="([^"]+)"', [Text.RegularExpressions.RegexOptions]::Multiline)
    $shDeploy = if ($mSh.Success) { @($mSh.Groups[1].Value -split '\s+' | ForEach-Object { $_ -replace '\.sh$', '' }) } else { @() }
    $mPs = [regex]::Match($instPs1, '\$deployScripts = @\(([\s\S]*?)\)')
    $psDeploy = if ($mPs.Success) { @([regex]::Matches($mPs.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\.ps1$', '' }) } else { @() }
    $wantStr = $wantDeploy -join ","
    Check "order: aitools-install.ps1 and .sh have identical Step 24 deploy script order" (($psDeploy -join ",") -ceq $wantStr -and ($shDeploy -join ",") -ceq $wantStr) "ps=$($psDeploy -join ',') sh=$($shDeploy -join ',')"

    $markersOk = $true
    foreach ($text in @($instSh, $instPs1)) {
        foreach ($m in @(
            "# --- BEGIN install log helpers",
            "# --- END install log helpers ---",
            "# --- BEGIN install log options",
            "# --- END install log options ---"
        )) {
            if (-not $text.Contains($m)) { $markersOk = $false }
        }
    }
    Check "markers: install log helpers & options extraction markers preserved in .ps1 and .sh" $markersOk

    # --- 2. H5: Unified Deploy-Configs / deploy_configs order ----------------
    $aitoolsPs1  = ReadLf (Join-Path $root "scripts\aitools.ps1")
    $aitoolsBash = ReadLf (Join-Path $root "scripts\aitools")

    $wantSync = @("deploy-harness") + $wantDeploy
    $wantSyncStr = $wantSync -join ","

    $mSyncPs = [regex]::Match($aitoolsPs1, '^ +\$deployScripts = @\(([^\n]+)\)', [Text.RegularExpressions.RegexOptions]::Multiline)
    $gotSyncPs = if ($mSyncPs.Success) { @([regex]::Matches($mSyncPs.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\.ps1$', '' }) } else { @() }
    Check "H5: scripts/aitools.ps1 Deploy-Configs matches unified Phase E order (cursor before cursor-ide-mcp)" (($gotSyncPs -join ",") -ceq $wantSyncStr) "got=$($gotSyncPs -join ',')"

    $mSyncSh = [regex]::Match($aitoolsBash, '^ +local deploy_scripts="([^"]+)"', [Text.RegularExpressions.RegexOptions]::Multiline)
    $gotSyncSh = if ($mSyncSh.Success) { @($mSyncSh.Groups[1].Value -split '\s+' | ForEach-Object { $_ -replace '\.sh$', '' }) } else { @() }
    Check "H5: scripts/aitools deploy_configs matches unified Phase E order (cursor before cursor-ide-mcp)" (($gotSyncSh -join ",") -ceq $wantSyncStr) "got=$($gotSyncSh -join ',')"

    # --- 3. H7: Step 25 & Sync-RelayToCursorAgents use Get-HarnessPython -----
    $idx25 = $instPs1.IndexOf("Step 25:")
    $tail25 = if ($idx25 -ge 0) { $instPs1.Substring($idx25) } else { "" }
    Check "H7 static: aitools-install.ps1 Step 25 uses Get-HarnessPython" ($tail25.Contains("Get-HarnessPython"))

    $idxSyncFn = $aitoolsPs1.IndexOf("function Sync-RelayToCursorAgents")
    $segSyncFn = if ($idxSyncFn -ge 0) { $aitoolsPs1.Substring($idxSyncFn, [Math]::Min(1400, $aitoolsPs1.Length - $idxSyncFn)) } else { "" }
    Check "H7 static: scripts/aitools.ps1 Sync-RelayToCursorAgents uses Get-HarnessPython" ($segSyncFn.Contains("Get-HarnessPython"))

    # H7 behavioral: run extracted Sync-RelayToCursorAgents with ONLY bare python.cmd on PATH
    $h7Dir = Join-Path $tmpRoot "h7-bare-python"
    $h7Home = Join-Path $h7Dir "home"
    $h7Scripts = Join-Path $h7Dir "scripts"
    $h7Bin = Join-Path $h7Dir "bin"
    $h7Logs = Join-Path $h7Dir "logs"
    foreach ($d in @($h7Home, $h7Scripts, $h7Bin, $h7Logs)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    $h7Sum = Join-Path $h7Dir "summary.txt"
    [IO.File]::WriteAllText($h7Sum, "")
    [IO.File]::WriteAllText((Join-Path $h7Scripts "sync-relay-to-cursor-agents.py"), "# stub`n")
    # Bare python.cmd stub: writes its args to a marker file and exits 0 (no python3, no py)
    $markFile = Join-Path $h7Home "bare-python-ran.txt"
    $pyCmd = "@echo off`r`necho %* > `"$markFile`"`r`nexit /b 0`r`n"
    [IO.File]::WriteAllText((Join-Path $h7Bin "python.cmd"), $pyCmd)

    # Extract Sync-RelayToCursorAgents function via PowerShell AST
    $tokens = $null; $parseErr = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "scripts\aitools.ps1"), [ref]$tokens, [ref]$parseErr)
    $fnAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Sync-RelayToCursorAgents" }, $true)
    $driverPath = Join-Path $h7Dir "run-h7.ps1"
    $driverCode = @(
        ". `"$(Join-Path $root 'scripts\aitools-lib.ps1')`""
        'Initialize-Logging "aitools"'
        '$DryRun = $false'
        $fnAst.Extent.Text
        "Sync-RelayToCursorAgents -ScriptDir `"$h7Scripts`""
    ) -join "`n"
    [IO.File]::WriteAllText($driverPath, $driverCode)

    $saved = @{}
    $envs = @{
        HOME = $h7Home
        USERPROFILE = $h7Home
        PATH = $h7Bin
        AITOOLS_LOG_DIR = $h7Logs
        AITOOLS_SUMMARY_FILE = $h7Sum
    }
    foreach ($k in $envs.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $envs[$k])
    }
    try {
        $null | & $pwshExe -NoProfile -NonInteractive -File $driverPath *> (Join-Path $h7Dir "out.txt")
        $h7Rc = $LASTEXITCODE
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    $h7SumText = if (Test-Path -LiteralPath $h7Sum) { [IO.File]::ReadAllText($h7Sum) } else { "" }
    $h7Ran = (Test-Path -LiteralPath $markFile -PathType Leaf) -and ([IO.File]::ReadAllText($markFile).Contains("sync-relay-to-cursor-agents.py"))
    Check "H7 live: Sync-RelayToCursorAgents finds bare python on Windows (no python3/py on PATH)" ($h7Rc -eq 0 -and $h7Ran -and (-not $h7SumText.Contains("Python not found"))) "rc=$h7Rc ran=$h7Ran sum=$h7SumText"

    # --- 4. CLI usage text reflects Step 25 (no stale Step 22 relay reference) ---
    $usageOut = (& $pwshExe -NoProfile -NonInteractive -File (Join-Path $root "scripts\aitools.ps1") -Help 2>&1 | Out-String)
    Check "usage: scripts/aitools.ps1 -Help cites Step 25 (not Step 22) for relay sync" ($usageOut.Contains("install Step 25") -and (-not $usageOut.Contains("install Step 22"))) "out=$usageOut"

    # --- 5. No UTF-8 BOM on modified .ps1 files ------------------------------
    foreach ($rel in @("scripts\aitools-install.ps1", "scripts\aitools.ps1", "scripts\setup-pywinpty.ps1", "scripts\setup-brew.ps1", "scripts\setup-markdownlint-cli2.ps1", "scripts\aitools-lib.ps1", "tests\install-order\test-install-order.ps1")) {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $root $rel))
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        Check "nobom: $rel has no leading UTF-8 BOM" (-not $hasBom)
    }
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

$secs = [int]((Get-Date) - $suiteStart).TotalSeconds
Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped (windows, $secs s)"
if ($script:fail -gt 0) { exit 1 }
exit 0
