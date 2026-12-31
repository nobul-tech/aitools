# test-install-order.ps1 -- Windows TDD tests for Issue #236:
#   - Phases A-E exact topological ordering & .sh/.ps1 parity in aitools-install.{sh,ps1}
#   - H5 unified Deploy-Configs / deploy_configs order in scripts/aitools.ps1 and scripts/aitools
#   - Codex + OpenCode in one install order: setup-user-opencode and setup-user-codex before
#     setup-user-agents, each once, in all four orchestrators
#   - Real run in the orchestrator's own order (RFI d8de-19): setup-user-opencode,
#     setup-user-codex and setup-user-agents as $deployScripts lists them, under an isolated
#     USERPROFILE: a machine with only the codex CLI gets .agents\skills\ on the first run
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
. (Join-Path $root "tests/lib/platform-lib.ps1")   # Invoke-TestScript (the fanout run cases)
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
        "setup-user-codex",
        "setup-user-agents",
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
    Check "H5: scripts/aitools.ps1 Deploy-Configs matches unified Phase E order (opencode and codex before agents; cursor before cursor-ide-mcp)" (($gotSyncPs -join ",") -ceq $wantSyncStr) "got=$($gotSyncPs -join ',')"

    $mSyncSh = [regex]::Match($aitoolsBash, '^ +local deploy_scripts="([^"]+)"', [Text.RegularExpressions.RegexOptions]::Multiline)
    $gotSyncSh = if ($mSyncSh.Success) { @($mSyncSh.Groups[1].Value -split '\s+' | ForEach-Object { $_ -replace '\.sh$', '' }) } else { @() }
    Check "H5: scripts/aitools deploy_configs matches unified Phase E order (opencode and codex before agents; cursor before cursor-ide-mcp)" (($gotSyncSh -join ",") -ceq $wantSyncStr) "got=$($gotSyncSh -join ',')"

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
    # setup-user-opencode and setup-user-codex before setup-user-agents (so
    # .config\opencode and .codex exist when .agents\skills\ is filled; RFI
    # d8de-19), each exactly once, in all four orchestrators (twin of the .sh
    # "combined" check).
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
        $iAg = [Array]::IndexOf([string[]]$l, "setup-user-agents")
        foreach ($before in @("setup-user-opencode", "setup-user-codex")) {
            $iBefore = [Array]::IndexOf([string[]]$l, $before)
            if ($iBefore -ge 0 -and $iAg -ge 0 -and $iBefore -gt $iAg) { $combinedProblems += "${name}: $before runs after setup-user-agents" }
        }
    }
    Check "combined: all four orchestrators run setup-user-opencode and setup-user-codex before setup-user-agents, each exactly once" ($combinedProblems.Count -eq 0) ($combinedProblems -join "; ")

    # --- 2c. Real run in the orchestrator's own order (RFI d8de-19) ----------
    # The setup-user-opencode, setup-user-codex and setup-user-agents entries of
    # $deployScripts in scripts\aitools.ps1, in that list's order, run for real
    # (this checkout's .ps1 scripts, native pwsh) under an isolated USERPROFILE
    # with a staged .aitools. PATH is a stub bin directory, the pwsh directory
    # and System32, and LOCALAPPDATA is isolated, so a real codex or opencode on
    # this machine is never found. A machine with only the codex CLI must get
    # .agents\skills\ on the first run (setup-user-codex creates .codex, the
    # consumer directory setup-user-agents looks for). Twin of the .sh case.
    $foOrder = @($gotSyncPs | Where-Object { $_ -cin @("setup-user-opencode", "setup-user-codex", "setup-user-agents") })
    Check "fanout run: `$deployScripts in scripts/aitools.ps1 lists setup-user-opencode, setup-user-codex and setup-user-agents once each" (
        $foOrder.Count -eq 3 -and (@($foOrder | Sort-Object -CaseSensitive) -join ",") -ceq "setup-user-agents,setup-user-codex,setup-user-opencode") "got=$($foOrder -join ',')"
    $foUtf8 = [System.Text.UTF8Encoding]::new($false)
    $foPwshDir = Split-Path -Parent $pwshExe
    $foSys32 = Join-Path $env:SystemRoot "System32"

    # Fo-Run NAME CLI...: a fresh isolated USERPROFILE with a staged .aitools
    # (one skill, USER.md, one rule), a stub bin directory holding a fake .cmd
    # for each CLI named, then ONE pass of the three scripts in $foOrder.
    # Returns the case directory; each script's exit code goes to <case>\rcs.
    function Fo-Run([string]$Name, [string[]]$Clis = @()) {
        $c = Join-Path $tmpRoot $Name
        $h = Join-Path $c "home"
        $b = Join-Path $c "bin"
        $la = Join-Path $c "localappdata"
        foreach ($d in @((Join-Path $h ".aitools\skills\demo"), (Join-Path $h ".aitools\instructions"), (Join-Path $h ".aitools\rules"), $b, $la, (Join-Path $c "logs"))) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
        [IO.File]::WriteAllText((Join-Path $h ".aitools\skills\demo\SKILL.md"), "# demo skill`n", $foUtf8)
        [IO.File]::WriteAllText((Join-Path $h ".aitools\skills\.aitools-skills-manifest"), "# aitools skills manifest v1`ndemo`tshared`n", $foUtf8)
        [IO.File]::WriteAllText((Join-Path $h ".aitools\instructions\USER.md"), "# Shared AI Harness Preferences`n`nPrefer simple, minimal solutions.`n", $foUtf8)
        [IO.File]::WriteAllText((Join-Path $h ".aitools\rules\scratch.md"), "## Scratch`n`nUse session scratch.`n", $foUtf8)
        [IO.File]::WriteAllText((Join-Path $h ".aitools\rules\.aitools-rules-manifest"), "# aitools rules manifest v1`nscratch.md`tshared`n", $foUtf8)
        foreach ($t in $Clis) {
            [IO.File]::WriteAllText((Join-Path $b "$t.cmd"), "@echo off`r`necho $t 0.0.0-stub`r`n", $foUtf8)
        }
        [IO.File]::WriteAllText((Join-Path $c "summary"), "", $foUtf8)
        $rcs = @()
        foreach ($s in $foOrder) {
            $envs = @{
                HOME = $h; USERPROFILE = $h; LOCALAPPDATA = $la
                PATH = "$b;$foPwshDir;$foSys32"
                AITOOLS_LOG_DIR = (Join-Path $c "logs"); AITOOLS_SUMMARY_FILE = (Join-Path $c "summary")
                AITOOLS_FORCE = $null; AITOOLS_DRY_RUN = $null; AITOOLS_RUN_ID = $null
                AITOOLS_USER_REPO_PATH = $null; AITOOLS_PROFILE_FILE = $null; AITOOLS_PROFILE_PS1 = $null
                AITOOLS_ANTIGRAVITY_CONFIG_DIR = $null; CODEX_HOME = $null; OPENCODE_CONFIG_DIR = $null
                GROK_HOME = $null; XDG_CONFIG_HOME = $null
            }
            $argv = @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $root "scripts\$s.ps1"))
            $rc = Invoke-TestScript -FilePath $pwshExe -ArgumentList $argv -Environment $envs -OutFile (Join-Path $c "$s.out")
            $rcs += "$s $rc"
        }
        [IO.File]::WriteAllText((Join-Path $c "rcs"), (($rcs -join "`n") + "`n"), $foUtf8)
        return $c
    }
    function Fo-AllOk([string]$CaseDir) {
        $rcLines = @(([IO.File]::ReadAllText((Join-Path $CaseDir "rcs")) -replace "`r", "") -split "`n" | Where-Object { $_ })
        $okCount = @($rcLines | Where-Object { $_ -cmatch ' 0$' }).Count
        $errRows = @(([IO.File]::ReadAllText((Join-Path $CaseDir "summary")) -replace "`r", "") -split "`n" | Where-Object { $_.StartsWith("ERROR|", [StringComparison]::Ordinal) })
        return ($okCount -eq 3 -and $errRows.Count -eq 0)
    }
    function Fo-Detail([string]$CaseDir) {
        $parts = @("rcs=" + (([IO.File]::ReadAllText((Join-Path $CaseDir "rcs")) -replace "`r", "") -replace "`n", "; "))
        foreach ($s in $foOrder) {
            $of = Join-Path $CaseDir "$s.out"
            if (Test-Path -LiteralPath $of -PathType Leaf) {
                $parts += "${s}: " + ((@(([IO.File]::ReadAllText($of) -replace "`r", "") -split "`n" | Where-Object { $_ }) | Select-Object -Last 3) -join " / ")
            }
        }
        return ($parts -join " || ")
    }

    # (a) only the codex CLI (codex.cmd on PATH), no .codex yet
    $foC = Fo-Run "fanout-codex-only" @("codex")
    $foH = Join-Path $foC "home"
    Check "fanout run (codex CLI only): every script exits 0, no ERROR record" (Fo-AllOk $foC) (Fo-Detail $foC)
    Check "fanout run (codex CLI only): .agents\skills\demo\SKILL.md after ONE pass" (Test-Path -LiteralPath (Join-Path $foH ".agents\skills\demo\SKILL.md") -PathType Leaf) (Fo-Detail $foC)
    Check "fanout run (codex CLI only): .codex created, .codex\skills never" (
        (Test-Path -LiteralPath (Join-Path $foH ".codex") -PathType Container) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".codex\skills")))
    Check "fanout run (codex CLI only): no .agents\rules, .agents\AGENTS.md, .opencode or .config\opencode" (
        -not (Test-Path -LiteralPath (Join-Path $foH ".agents\rules")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".agents\AGENTS.md")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".opencode")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".config\opencode")))

    # (b) no codex, no opencode, no consumer directory
    $foC = Fo-Run "fanout-none"
    $foH = Join-Path $foC "home"
    $foProbe = Join-Path $foC "probe.ps1"
    [IO.File]::WriteAllText($foProbe, "if (Get-Command codex -ErrorAction SilentlyContinue) { exit 1 }`nif (Get-Command opencode -ErrorAction SilentlyContinue) { exit 1 }`nexit 0`n", $foUtf8)
    $foProbeRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-NonInteractive", "-File", $foProbe) -Environment @{ PATH = "$(Join-Path $foC 'bin');$foPwshDir;$foSys32" } -OutFile (Join-Path $foC "probe.out")
    Check "fanout run (no consumer): codex and opencode are not on the test PATH" ($foProbeRc -eq 0)
    Check "fanout run (no consumer): every script exits 0, no ERROR record" (Fo-AllOk $foC) (Fo-Detail $foC)
    Check "fanout run (no consumer): no .codex, .agents, .config\opencode or .opencode" (
        -not (Test-Path -LiteralPath (Join-Path $foH ".codex")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".agents")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".config\opencode")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".opencode")))

    # (c) only the opencode CLI (opencode.cmd on PATH): still works
    $foC = Fo-Run "fanout-opencode-only" @("opencode")
    $foH = Join-Path $foC "home"
    Check "fanout run (opencode CLI only): every script exits 0, no ERROR record" (Fo-AllOk $foC) (Fo-Detail $foC)
    Check "fanout run (opencode CLI only): .agents\skills\demo\SKILL.md after ONE pass, .config\opencode created" (
        (Test-Path -LiteralPath (Join-Path $foH ".agents\skills\demo\SKILL.md") -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $foH ".config\opencode") -PathType Container)) (Fo-Detail $foC)
    Check "fanout run (opencode CLI only): no .codex, .opencode or .config\opencode\skills" (
        -not (Test-Path -LiteralPath (Join-Path $foH ".codex")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".opencode")) -and
        -not (Test-Path -LiteralPath (Join-Path $foH ".config\opencode\skills")))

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
