# test-install-order.ps1 -- Windows TDD tests for Issue #236:
#   - Phases A-E exact topological ordering & .sh/.ps1 parity in aitools-install.{sh,ps1}
#   - H5 unified Deploy-Configs / deploy_configs order in scripts/aitools.ps1 and scripts/aitools
#   - Codex + OpenCode in one install order: setup-user-opencode before setup-user-agents and
#     setup-user-codex once in all four orchestrators
#   - H7 Get-HarnessPython lookup (finds bare python on Windows)
#   - Agent Relay Channel retirement (no Step 25, no relay callers or artifacts)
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
    'Step 16b: OpenAI Codex CLI',
    'Step 16c: OpenCode CLI',
    'Step 17: Vercel CLI',
    'Step 18: Pandoc',
    'Step 19: Typst',
    'Step 20: Modal CLI',
    'Step 21: Datadog CLI',
    'Step 21b: markdownlint-cli2',
    'Step 22: Google Chrome',
    'Step 23: Deployed harness',
    'Step 24: Deploy configurations'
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
        "setup-user-opencode",
        "setup-user-agents",
        "setup-user-cursor",
        "setup-user-antigravity",
        "setup-user-codex",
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

    $mapOk = (
        ($aitoolsBash -cmatch 'setup-user-agents\)\s+tool="agents skills"') -and
        ($aitoolsBash -cmatch 'setup-user-antigravity\)\s+tool="antigravity"') -and
        ($aitoolsBash -cmatch 'setup-user-codex\)\s+tool="codex"') -and
        ($aitoolsBash -cmatch 'setup-user-opencode\)\s+tool="opencode"') -and
        (-not $aitoolsBash.Contains('antigravity plugin')) -and
        ($aitoolsPs1 -cmatch '"setup-user-agents"\s*\{\s*"agents skills"') -and
        ($aitoolsPs1 -cmatch '"setup-user-antigravity"\s*\{\s*"antigravity"') -and
        ($aitoolsPs1 -cmatch '"setup-user-codex"\s*\{\s*"codex"') -and
        ($aitoolsPs1 -cmatch '"setup-user-opencode"\s*\{\s*"opencode"') -and
        (-not $aitoolsPs1.Contains('antigravity plugin')) -and
        ($instSh -cmatch "setup-codex\)\s+printf 'codex'") -and
        ($instSh -cmatch "setup-opencode\)\s+printf 'opencode'") -and
        ($instSh -cmatch "setup-user-agents\)\s+printf 'agents skills'") -and
        ($instSh -cmatch "setup-user-antigravity\)\s+printf 'antigravity'") -and
        ($instSh -cmatch "setup-user-codex\)\s+printf 'codex'") -and
        ($instSh -cmatch "setup-user-opencode\)\s+printf 'opencode'") -and
        (-not $instSh.Contains('antigravity plugin')) -and
        ($instPs1 -cmatch '"setup-codex"\s*\{\s*return\s+"codex"') -and
        ($instPs1 -cmatch '"setup-opencode"\s*\{\s*return\s+"opencode"') -and
        ($instPs1 -cmatch '"setup-user-agents"\s*\{\s*return\s+"agents skills"') -and
        ($instPs1 -cmatch '"setup-user-antigravity"\s*\{\s*return\s+"antigravity"') -and
        ($instPs1 -cmatch '"setup-user-codex"\s*\{\s*return\s+"codex"') -and
        ($instPs1 -cmatch '"setup-user-opencode"\s*\{\s*return\s+"opencode"') -and
        (-not $instPs1.Contains('antigravity plugin'))
    )
    Check "H5: all four orchestrators map setup-user-agents -> agents skills, setup-user-antigravity -> antigravity, setup-user-codex/setup-codex -> codex, and setup-user-opencode/setup-opencode -> opencode" $mapOk

    # --- 2b. Codex + OpenCode in one install order ---------------------------
    # setup-user-opencode before setup-user-agents (so .config\opencode exists
    # when .agents\skills\ is filled) and setup-user-codex exactly once, in all
    # four orchestrators (twin of the .sh "combined" check).
    $combinedLists = [ordered]@{
        "scripts/aitools"             = $gotSyncSh
        "scripts/aitools.ps1"         = $gotSyncPs
        "scripts/aitools-install.sh"  = $shDeploy
        "scripts/aitools-install.ps1" = $psDeploy
    }
    $combinedProblems = @()
    foreach ($name in $combinedLists.Keys) {
        $l = @($combinedLists[$name])
        foreach ($need in @("setup-user-opencode", "setup-user-agents", "setup-user-codex")) {
            $n = @($l | Where-Object { $_ -ceq $need }).Count
            if ($n -ne 1) { $combinedProblems += "${name}: $need appears $n time(s), expected exactly 1" }
        }
        $iOc = [Array]::IndexOf([string[]]$l, "setup-user-opencode")
        $iAg = [Array]::IndexOf([string[]]$l, "setup-user-agents")
        if ($iOc -ge 0 -and $iAg -ge 0 -and $iOc -gt $iAg) { $combinedProblems += "${name}: setup-user-opencode runs after setup-user-agents" }
    }
    Check "combined: all four orchestrators run setup-user-opencode before setup-user-agents and setup-user-codex exactly once" ($combinedProblems.Count -eq 0) ($combinedProblems -join "; ")

    # --- 3. Agent Relay Channel retirement & H7 Get-HarnessPython ------------
    $retiredFiles = @(
        "scripts\sync-relay-to-cursor-agents.py",
        "scripts\relay-outbound-prompt.sh",
        "scripts\relay-outbound-prompt.ps1",
        "tests\relay-outbound\test-relay-outbound.sh",
        "tests\relay-outbound\test-relay-outbound.ps1",
        ".aitools\channel\relay.md"
    )
    $remaining = @($retiredFiles | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) })
    Check "relay retired: 6 Agent Relay Channel files are removed" ($remaining.Count -eq 0) ("still present: " + ($remaining -join ", "))

    $instRelayRe = 'Step 25:|sync-relay-to-cursor-agents\.py|run_relay_sync|Invoke-RelaySync'
    Check "relay retired: aitools-install.{sh,ps1} have no Step 25 or relay sync caller" ((-not ($instSh -match $instRelayRe)) -and (-not ($instPs1 -match $instRelayRe)))

    $entryRelayRe = 'sync-relay-to-cursor-agents\.py|Sync-RelayToCursorAgents|relay-outbound-prompt|run_relay_sync|Invoke-RelaySync|relay_outbound_prompt|Invoke-RelayOutboundPrompt'
    Check "relay retired: scripts/aitools and scripts/aitools.ps1 have no relay sync or outbound prompt callers" ((-not ($aitoolsBash -match $entryRelayRe)) -and (-not ($aitoolsPs1 -match $entryRelayRe)))

    $libSh = ReadLf (Join-Path $root "scripts\aitools-lib.sh")
    $libPs = ReadLf (Join-Path $root "scripts\aitools-lib.ps1")
    Check "relay retired: aitools-lib.{sh,ps1} removed run_relay_sync/Invoke-RelaySync while preserving child-log relay" (
        (-not ($libSh -match '\brun_relay_sync\b')) -and
        (-not ($libPs -match '\bInvoke-RelaySync\b')) -and
        ($libSh -match '\brun_child_relayed\(\)\s*\{') -and
        ($libPs -match 'function Invoke-ChildRelayed\b') -and
        ($libPs -match 'function Test-AitLibRelayed\b')
    )

    # H7 behavioral: Get-HarnessPython finds bare python.cmd on Windows (no python3/py on PATH)
    $h7Dir = Join-Path $tmpRoot "h7-bare-python"
    $h7Home = Join-Path $h7Dir "home"
    $h7Bin = Join-Path $h7Dir "bin"
    $h7Logs = Join-Path $h7Dir "logs"
    foreach ($d in @($h7Home, $h7Bin, $h7Logs)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    $pyCmd = "@echo off`r`nexit /b 0`r`n"
    [IO.File]::WriteAllText((Join-Path $h7Bin "python.cmd"), $pyCmd)

    $driverPath = Join-Path $h7Dir "run-h7.ps1"
    $driverCode = @(
        ". `"$(Join-Path $root 'scripts\aitools-lib.ps1')`""
        'Write-Output "PY=$(Get-HarnessPython)"'
    ) -join "`n"
    [IO.File]::WriteAllText($driverPath, $driverCode)

    $saved = @{}
    $envs = @{
        HOME = $h7Home
        USERPROFILE = $h7Home
        PATH = $h7Bin
        AITOOLS_LOG_DIR = $h7Logs
    }
    foreach ($k in $envs.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $envs[$k])
    }
    try {
        $h7Out = (& $pwshExe -NoProfile -NonInteractive -File $driverPath 2>&1 | Out-String)
        $h7Rc = $LASTEXITCODE
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    Check "H7 live: Get-HarnessPython finds bare python on Windows (no python3/py on PATH)" ($h7Rc -eq 0 -and ($h7Out -match '(?m)^PY=python\r?$')) "rc=$h7Rc out=$h7Out"

    # --- 4. CLI usage text has no retired relay / Step 25 references ---------
    $usageOut = (& $pwshExe -NoProfile -NonInteractive -File (Join-Path $root "scripts\aitools.ps1") -Help 2>&1 | Out-String)
    Check "usage: scripts/aitools.ps1 -Help has no retired relay or Step 25 text" (-not ($usageOut -match 'Step 25|Step 22|relay|AGENTS\.md')) "out=$usageOut"

    # --- 5. No UTF-8 BOM on modified .ps1 files ------------------------------
    foreach ($rel in @("scripts\aitools-install.ps1", "scripts\aitools.ps1", "scripts\setup-pywinpty.ps1", "scripts\setup-brew.ps1", "scripts\setup-markdownlint-cli2.ps1", "scripts\setup-codex.ps1", "scripts\setup-user-codex.ps1", "scripts\aitools-lib.ps1", "scripts\setup-user-agents.ps1", "scripts\setup-user-cursor.ps1", "scripts\setup-user-claude.ps1", "scripts\setup-user-skills.ps1", "scripts\setup-opencode.ps1", "scripts\setup-user-opencode.ps1", "scripts\check-post-push.ps1", "tests\install-order\test-install-order.ps1", "tests\opencode\test-setup-opencode.ps1", "tests\opencode\test-setup-user-opencode.ps1")) {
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
