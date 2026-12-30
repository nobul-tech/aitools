# test-environment-detection.ps1 -- native PowerShell unit tests for P-2
# cursor-cloud environment detection and Batch 2 aitools-lib.ps1 helpers.
#
# Covers:
#   1. Environment detection (Resolve-AitoolsEnvironment, Test-CursorCloud,
#      Test-ClaudeCodeWeb, Test-LocalEnvironment, Write-AitoolsEnvironmentLog):
#      - Backwards-compatible 3-arg Resolve-AitoolsEnvironment calls
#      - 4-arg -CursorSocketExists:$true/$false on linux/macos/windows
#      - Precedence, case-sensitivity, off-Linux clamp + warning
#   2. Test-AgentsSkillsApplicable (strict directory checks, no PATH probes)
#   3. Invoke-HarnessSkillsFanout -ToolName "agents skills" ("Agents" label)
#   4. ConvertTo-AntigravityRule, Test-AntigravityFanoutRule,
#      Test-AntigravityRuleBytes, Test-AntigravityRulesBudget
#   5. Get-RenderedUserInstructions (single-pass interpolation, literal special
#      chars, %USERPROFILE% display, ## Machine-Specific footer parity)
#
# Platform: Windows only (Windows-guarded; macOS/Linux twin is
# tests/cross-platform/test-environment-detection.sh).
# Usage: pwsh -NoProfile -File tests/cross-platform/test-environment-detection.ps1 [-Help]

param([switch]$Help)

if ($Help) {
    $lines = Get-Content -LiteralPath $MyInvocation.MyCommand.Path
    $lines[0..18] | ForEach-Object { Write-Output $_ }
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/cross-platform/test-environment-detection.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Continue"

$root = (Resolve-Path (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "..\..")).Path
$libPath = Join-Path $root "scripts\aitools-lib.ps1"
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("ait-env-ps-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

$pass = 0
$fail = 0

function Check([string]$Name, [bool]$Cond) {
    if ($Cond) {
        Write-Host "PASS $Name"
        $script:pass++
    } else {
        Write-Host "FAIL $Name"
        $script:fail++
    }
}

try {
    . $libPath

    # =========================================================================
    # 1. P-2 cursor-cloud environment detection (pure resolver + live Windows)
    # =========================================================================
    # Backwards-compatible 3-arg calls (existing callers omit -CursorSocketExists)
    Check "Resolve-AitoolsEnvironment (3-arg): linux local default" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "" -Remote "") -ceq "local")
    Check "Resolve-AitoolsEnvironment (3-arg): linux claude-code-web via remote" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "" -Remote "true") -ceq "claude-code-web")
    Check "Resolve-AitoolsEnvironment (3-arg): linux cursor-cloud override" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "cursor-cloud" -Remote "") -ceq "cursor-cloud")
    Check "Resolve-AitoolsEnvironment (3-arg): windows clamps cursor-cloud to local" `
        ((Resolve-AitoolsEnvironment -Platform "windows" -Requested "cursor-cloud" -Remote "") -ceq "local")
    Check "Resolve-AitoolsEnvironment (3-arg): macos clamps cursor-cloud to local" `
        ((Resolve-AitoolsEnvironment -Platform "macos" -Requested "cursor-cloud" -Remote "") -ceq "local")

    # 4-arg -CursorSocketExists matrix
    Check "Resolve-AitoolsEnvironment (4-arg): linux socket -> cursor-cloud" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "" -Remote "" -CursorSocketExists $true) -ceq "cursor-cloud")
    Check "Resolve-AitoolsEnvironment (4-arg): linux no socket -> local" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "" -Remote "" -CursorSocketExists $false) -ceq "local")
    Check "Resolve-AitoolsEnvironment (4-arg): linux local override beats remote + socket" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "local" -Remote "true" -CursorSocketExists $true) -ceq "local")
    Check "Resolve-AitoolsEnvironment (4-arg): linux cursor-cloud override beats CLAUDE_CODE_REMOTE=true" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "cursor-cloud" -Remote "true" -CursorSocketExists $false) -ceq "cursor-cloud")
    Check "Resolve-AitoolsEnvironment (4-arg): linux CLAUDE_CODE_REMOTE=true beats socket when no override" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "" -Remote "true" -CursorSocketExists $true) -ceq "claude-code-web")
    Check "Resolve-AitoolsEnvironment (4-arg): case-sensitive Cursor-Cloud is not accepted as override" `
        ((Resolve-AitoolsEnvironment -Platform "linux" -Requested "Cursor-Cloud" -Remote "" -CursorSocketExists $false) -ceq "local")
    Check "Resolve-AitoolsEnvironment (4-arg): windows clamps socket to local" `
        ((Resolve-AitoolsEnvironment -Platform "windows" -Requested "" -Remote "" -CursorSocketExists $true) -ceq "local")
    Check "Resolve-AitoolsEnvironment (4-arg): macos clamps socket to local" `
        ((Resolve-AitoolsEnvironment -Platform "macos" -Requested "" -Remote "" -CursorSocketExists $true) -ceq "local")

    # Predicates (Test-CursorCloud, Test-ClaudeCodeWeb, Test-LocalEnvironment)
    $origEnv = $script:AitoolsEnvironment
    try {
        $script:AitoolsEnvironment = "cursor-cloud"
        Check "predicates: Test-CursorCloud true for cursor-cloud" ((Test-CursorCloud) -and -not (Test-ClaudeCodeWeb) -and -not (Test-LocalEnvironment))
        $script:AitoolsEnvironment = "claude-code-web"
        Check "predicates: Test-ClaudeCodeWeb true for claude-code-web" ((Test-ClaudeCodeWeb) -and -not (Test-CursorCloud) -and -not (Test-LocalEnvironment))
        $script:AitoolsEnvironment = "local"
        Check "predicates: Test-LocalEnvironment true for local" ((Test-LocalEnvironment) -and -not (Test-CursorCloud) -and -not (Test-ClaudeCodeWeb))
    } finally {
        $script:AitoolsEnvironment = $origEnv
    }

    # Warning log on Windows when AITOOLS_ENVIRONMENT=cursor-cloud
    $warnLogDir = Join-Path $tmpRoot "warn-logs"
    New-Item -ItemType Directory -Path $warnLogDir -Force | Out-Null
    $warnChild = Join-Path $tmpRoot "warn-child.ps1"
    [IO.File]::WriteAllText($warnChild, ". '$libPath'`nInitialize-Logging 'env-test' | Out-Null`nWrite-Output `$script:AitoolsEnvironment`n", [Text.UTF8Encoding]::new($false))
    $oldEnvReq = $env:AITOOLS_ENVIRONMENT; $oldLogDir = $env:AITOOLS_LOG_DIR
    try {
        $env:AITOOLS_ENVIRONMENT = "cursor-cloud"
        $env:AITOOLS_LOG_DIR = $warnLogDir
        $warnOut = (& pwsh -NoProfile -NonInteractive -File $warnChild 2>&1 | Out-String)
    } finally {
        $env:AITOOLS_ENVIRONMENT = $oldEnvReq; $env:AITOOLS_LOG_DIR = $oldLogDir
    }
    $warnLog = [IO.File]::ReadAllText((Join-Path $warnLogDir "deploy.log"))
    Check "Windows clamp: AITOOLS_ENVIRONMENT=cursor-cloud clamps to local and logs warning mentioning cursor-cloud" `
        (($warnLog -match "AITOOLS_ENVIRONMENT='cursor-cloud' ignored") -and ($warnLog -match "claude-code-web, cursor-cloud on Linux only"))

    # =========================================================================
    # 2. Test-AgentsSkillsApplicable (strict directory checks, no PATH probes)
    # =========================================================================
    function Invoke-AgentsAppTest([string]$FakeHome, [hashtable]$ExtraEnv = @{}) {
        $saved = @{
            USERPROFILE = $env:USERPROFILE; HOME = $env:HOME
            AITOOLS_ANTIGRAVITY_CONFIG_DIR = $env:AITOOLS_ANTIGRAVITY_CONFIG_DIR
            GROK_HOME = $env:GROK_HOME; CODEX_HOME = $env:CODEX_HOME; OPENCODE_CONFIG_DIR = $env:OPENCODE_CONFIG_DIR
        }
        try {
            $env:USERPROFILE = $FakeHome; $env:HOME = $FakeHome
            $env:AITOOLS_ANTIGRAVITY_CONFIG_DIR = $null
            $env:GROK_HOME = $null; $env:CODEX_HOME = $null; $env:OPENCODE_CONFIG_DIR = $null
            foreach ($k in $ExtraEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $ExtraEnv[$k]) }
            return (Test-AgentsSkillsApplicable)
        } finally {
            foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
        }
    }

    $hEmpty = Join-Path $tmpRoot "app-empty"
    New-Item -ItemType Directory -Path $hEmpty -Force | Out-Null
    Check "Test-AgentsSkillsApplicable: clean isolated HOME returns false" (-not (Invoke-AgentsAppTest $hEmpty))

    $hFiles = Join-Path $tmpRoot "app-files"
    New-Item -ItemType Directory -Path (Join-Path $hFiles ".gemini"), (Join-Path $hFiles ".config") -Force | Out-Null
    foreach ($f in @(".gemini\config", ".cursor", ".grok", ".codex", ".config\opencode", ".agents")) {
        [IO.File]::WriteAllText((Join-Path $hFiles $f), "x")
    }
    Check "Test-AgentsSkillsApplicable: regular files (non-dirs) return false" (-not (Invoke-AgentsAppTest $hFiles))

    foreach ($rel in @(".gemini\config", ".cursor", ".grok", ".codex", ".config\opencode", ".agents")) {
        $hd = Join-Path $tmpRoot ("app-" + ($rel -replace '[^a-zA-Z0-9]', '_'))
        New-Item -ItemType Directory -Path (Join-Path $hd $rel) -Force | Out-Null
        Check "Test-AgentsSkillsApplicable: true when $rel exists" (Invoke-AgentsAppTest $hd)
    }

    $hOvr = Join-Path $tmpRoot "app-ovr"
    New-Item -ItemType Directory -Path $hOvr -Force | Out-Null
    foreach ($envKey in @("AITOOLS_ANTIGRAVITY_CONFIG_DIR", "GROK_HOME", "CODEX_HOME", "OPENCODE_CONFIG_DIR")) {
        $cd = Join-Path $tmpRoot ("custom-" + $envKey)
        New-Item -ItemType Directory -Path $cd -Force | Out-Null
        Check "Test-AgentsSkillsApplicable: honors $envKey override" (Invoke-AgentsAppTest $hOvr @{ $envKey = $cd })
    }

    # =========================================================================
    # 3. Invoke-HarnessSkillsFanout -ToolName "agents skills"
    # =========================================================================
    $hFs = Join-Path $tmpRoot "fs-home"
    New-Item -ItemType Directory -Path (Join-Path $hFs ".aitools\skills\demo-skill"), (Join-Path $hFs ".agents\skills") -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $hFs ".aitools\skills\demo-skill\SKILL.md"), "# demo skill`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $hFs ".aitools\skills\.aitools-skills-manifest"), "# aitools skills manifest v1`ndemo-skill`tshared`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $hFs ".agents\skills\demo-skill"), "blocker`n", [Text.UTF8Encoding]::new($false))
    $fsSumBlocked = Join-Path $tmpRoot "fs-sum-blocked.txt"
    $fsLogs = Join-Path $tmpRoot "fs-logs"
    New-Item -ItemType Directory -Path $fsLogs -Force | Out-Null
    [IO.File]::WriteAllText($fsSumBlocked, "")
    $oldUp = $env:USERPROFILE; $oldSum = $env:AITOOLS_SUMMARY_FILE; $oldLd = $env:AITOOLS_LOG_DIR
    try {
        $env:USERPROFILE = $hFs; $env:AITOOLS_SUMMARY_FILE = $fsSumBlocked; $env:AITOOLS_LOG_DIR = $fsLogs
        Initialize-Logging "fs-test" | Out-Null
        Invoke-HarnessSkillsFanout -ToolName "agents skills" -DestDir (Join-Path $hFs ".agents\skills")
    } finally {
        $env:USERPROFILE = $oldUp; $env:AITOOLS_SUMMARY_FILE = $oldSum; $env:AITOOLS_LOG_DIR = $oldLd
    }
    $sumBlockedText = [IO.File]::ReadAllText($fsSumBlocked)
    Check "Invoke-HarnessSkillsFanout: agents skills uses 'Agents' label in ACTION row" `
        ($sumBlockedText.Contains("ACTION||Agents skills in ~/.agents/skills not updated"))

    Remove-Item -LiteralPath (Join-Path $hFs ".agents\skills\demo-skill") -Force
    $fsSumOk = Join-Path $tmpRoot "fs-sum-ok.txt"
    [IO.File]::WriteAllText($fsSumOk, "")
    try {
        $env:USERPROFILE = $hFs; $env:AITOOLS_SUMMARY_FILE = $fsSumOk; $env:AITOOLS_LOG_DIR = $fsLogs
        Initialize-Logging "fs-test" | Out-Null
        Invoke-HarnessSkillsFanout -ToolName "agents skills" -DestDir (Join-Path $hFs ".agents\skills")
    } finally {
        $env:USERPROFILE = $oldUp; $env:AITOOLS_SUMMARY_FILE = $oldSum; $env:AITOOLS_LOG_DIR = $oldLd
    }
    $sumOkText = [IO.File]::ReadAllText($fsSumOk)
    Check "Invoke-HarnessSkillsFanout: agents skills deploys skill cleanly" `
        ((Test-Path -LiteralPath (Join-Path $hFs ".agents\skills\demo-skill\SKILL.md") -PathType Leaf) -and $sumOkText.Contains("OK|agents skills|1 added"))

    # =========================================================================
    # 4. ConvertTo-AntigravityRule, Test-AntigravityFanoutRule, byte caps
    # =========================================================================
    $plainIn = "# Plain Rule`n`nBody line.`n"
    $plainOut = ConvertTo-AntigravityRule -Text $plainIn -Name "plain.md"
    $plainWant = "---`ntrigger: always_on`n---`n<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/plain.md; edit that rule, not this file -->`n# Plain Rule`n`nBody line.`n"
    Check "ConvertTo-AntigravityRule: plain .md -> trigger: always_on + marker + body" ($plainOut -ceq $plainWant)

    $bomFmIn = ([string][char]0xFEFF) + "---`r`npaths:`r`n  - scripts/*.sh`r`nalwaysApply: false`r`n---`r`n# Scoped Rule`r`n`r`nLine two.`r`n"
    $bomFmOut = ConvertTo-AntigravityRule -Text $bomFmIn -Name "bom-fm.md"
    $bomFmWant = "---`ntrigger: always_on`n---`n<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/bom-fm.md; edit that rule, not this file -->`n# Scoped Rule`n`nLine two.`n"
    Check "ConvertTo-AntigravityRule: strips BOM, normalizes CRLF, strips existing frontmatter" ($bomFmOut -ceq $bomFmWant)

    $noMarkOut = ConvertTo-AntigravityRule -Text $plainIn -Name ""
    $noMarkWant = "---`ntrigger: always_on`n---`n# Plain Rule`n`nBody line.`n"
    Check "ConvertTo-AntigravityRule: empty Name omits fanout marker" ($noMarkOut -ceq $noMarkWant)

    $spoof = "---`ntrigger: always_on`n---`n# User rule`n---`n<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/spoof.md; edit that rule, not this file -->`n"
    Check "Test-AntigravityFanoutRule: true on generated rule" (Test-AntigravityFanoutRule -Text $plainOut)
    Check "Test-AntigravityFanoutRule: false on user rule without marker" (-not (Test-AntigravityFanoutRule -Text $noMarkOut))
    Check "Test-AntigravityFanoutRule: false on plain markdown" (-not (Test-AntigravityFanoutRule -Text $plainIn))
    Check "Test-AntigravityFanoutRule: false on spoofed marker after body ---" (-not (Test-AntigravityFanoutRule -Text $spoof))

    $bOk = Test-AntigravityRuleBytes -Text ("a" * 23999)
    $bBig = Test-AntigravityRuleBytes -Text ("a" * 24000)
    $bEmpty = Test-AntigravityRuleBytes -Text ""
    $bUtf8 = Test-AntigravityRuleBytes -Text (([string][char]0x2014) * 10000)
    Check "Test-AntigravityRuleBytes: 23999 B passes, 24000 B / 0 B / 30000 B UTF-8 fail" `
        ($bOk.Ok -and ($bOk.Bytes -eq 23999) -and (-not $bBig.Ok) -and ($bBig.Bytes -eq 24000) -and ($bBig.Reason -match "24,000") -and (-not $bEmpty.Ok) -and (-not $bUtf8.Ok) -and ($bUtf8.Bytes -eq 30000))

    $gOk = Test-AntigravityRulesBudget -TotalBytes 60000
    $gWarn = Test-AntigravityRulesBudget -TotalBytes 60001
    Check "Test-AntigravityRulesBudget: 60000 ok, 60001 warns" `
        ((-not $gOk.Exceeded) -and (-not $gOk.Message) -and $gWarn.Exceeded -and ($gWarn.Message -match "60,000"))

    # =========================================================================
    # 5. Get-RenderedUserInstructions
    # =========================================================================
    $tplDir = Join-Path $tmpRoot "tpl"
    New-Item -ItemType Directory -Path $tplDir -Force | Out-Null
    $tplPath = Join-Path $tplDir "claude.md"
    [IO.File]::WriteAllText($tplPath, "# Instructions`nName: {{PROFILE_NAME}}`nCompany: {{PROFILE_COMPANY}}`nGit: {{IDENTITY_GIT_NAME}} <{{IDENTITY_GIT_EMAIL}}>`nDotprofile: {{USER_REPO_PATH}}", [Text.UTF8Encoding]::new($false))
    $emptyTpl = Join-Path $tplDir "empty.md"
    [IO.File]::WriteAllText($emptyTpl, "", [Text.UTF8Encoding]::new($false))

    $oldUp2 = $env:USERPROFILE
    try {
        $env:USERPROFILE = "C:\Users\tester"
        $rendered = Get-RenderedUserInstructions -TemplatePath $tplPath `
            -ProfileName 'A&B $1 {{PROFILE_COMPANY}}' `
            -ProfileCompany 'nobul/tech @x' `
            -IdentityGitName 'Jose P.' `
            -IdentityGitEmail 'jose@nobul.tech' `
            -UserRepoPath 'C:\Users\tester\repos\aitools-nobul-jose' `
            -MachineHost 'nobul-win' `
            -MachineAlias 'win-work' `
            -OsInfo 'Microsoft Windows 11 Pro'
        $unresolved = Get-RenderedUserInstructions -TemplatePath $tplPath -OsInfo 'Microsoft Windows 11 Pro'
    } finally {
        $env:USERPROFILE = $oldUp2
    }
    $renderedNorm = $rendered -replace "`r`n", "`n"
    $wantRendered = "# Instructions`nName: A&B `$1 {{PROFILE_COMPANY}}`nCompany: nobul/tech @x`nGit: Jose P. <jose@nobul.tech>`nDotprofile: %USERPROFILE%\repos\aitools-nobul-jose`n`n## Machine-Specific`n`n- Machine: Microsoft Windows 11 Pro (nobul-win; profile win-work)`n- Shell: PowerShell and Git Bash (Claude Code on Windows: a PowerShell tool, and a Bash tool that runs Git Bash)"
    Check "Get-RenderedUserInstructions: single-pass literal interpolation + %USERPROFILE% display + footer parity" `
        ($renderedNorm -ceq $wantRendered)

    $unresolvedNorm = $unresolved -replace "`r`n", "`n"
    $wantUnresolved = "# Instructions`nName: {{PROFILE_NAME}}`nCompany: {{PROFILE_COMPANY}}`nGit: {{IDENTITY_GIT_NAME}} <{{IDENTITY_GIT_EMAIL}}>`nDotprofile: {{USER_REPO_PATH}}`n`n## Machine-Specific`n`n- Machine: Microsoft Windows 11 Pro (unknown; profile unresolved)`n- Shell: PowerShell and Git Bash (Claude Code on Windows: a PowerShell tool, and a Bash tool that runs Git Bash)"
    Check "Get-RenderedUserInstructions: empty values preserve placeholders and default unknown/unresolved" `
        ($unresolvedNorm -ceq $wantUnresolved)

    $threwEmpty = $false
    try { $null = Get-RenderedUserInstructions -TemplatePath $emptyTpl -OsInfo 'Windows' } catch { $threwEmpty = $true }
    $threwMissing = $false
    try { $null = Get-RenderedUserInstructions -TemplatePath (Join-Path $tplDir "missing.md") -OsInfo 'Windows' } catch { $threwMissing = $true }
    Check "Get-RenderedUserInstructions: throws on empty or missing template" ($threwEmpty -and $threwMissing)
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "$pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
exit 0
