# aitools-lib.ps1 -- shared helpers for all aitools PowerShell scripts
# Dot-sourced, not executed directly.
#
# Provides: platform and environment detection ($AitoolsPlatform,
# $AitoolsEnvironment, Test-ClaudeCodeWeb, Test-CursorCloud,
# Test-LocalEnvironment, Write-EnvironmentSkip), ReadConfigKey,
# Resolve-UserRepoPath, Resolve-MachineProfile, Get-ToolException,
# Set-ToolException, Initialize-Logging, Log/LogOk/LogError/LogWarn/LogDetail,
# Write-AitWarn/Write-AitAction/Write-AitError, Get-AitErrorReason,
# Invoke-AI (Write-AiLog), Write-Summary, Start-AitSummary,
# Complete-AitSummary, Show-Summary, Invoke-ChildRelayed, Invoke-NativeRelayed,
# Send-ChildLog, Refresh-Path, Log-WingetOutput, Repair-UvToolEnv,
# Remove-OrphanedPythonDirs, Normalize-JsonForComparison,
# Get-TomlConfigMerge, Invoke-TomlConfigMerge, Get-GrokConfigMerge,
# Invoke-GrokConfigMerge, Get-McpProfileChromeDevtoolsArgs,
# Test-AgentsSkillsApplicable,
# Get-RenderedUserInstructions, Get-AntigravityConfigDir,
# Test-AntigravityInstalled, Get-CodexConfigDir, Test-CodexInstalled,
# Get-OpencodeConfigDir, Test-OpencodeInstalled,
# ConvertTo-AntigravityRule,
# Test-AntigravityFanoutRule, Test-AntigravityRuleBytes,
# Test-AntigravityRulesBudget, Get-AntigravityEnabledPluginInfo,
# Test-AntigravityPluginVersionLag, Invoke-AntigravityMcpReconcile.
#
# Usage:
#   . (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
#   Initialize-Logging "script-name"
#
# Logging, records and the panel: reference/logging.md section 8. No script
# overrides a log function: a script that needs other behaviour sets a library
# option after Initialize-Logging (the jsonl, stderr console and colour options;
# see Initialize-Logging).
#
# Platform detection builds on the PS 7+ built-ins $IsWindows/$IsMacOS/$IsLinux.

# ---------------------------------------------------------------------------
# Platform and environment detection -- parity with the "aitools environment
# block" in aitools-lib.sh (.claude/rules/cross-platform.md "Environment
# branches"; reference/cross-platform-detail.md "Platform and environment API").
# Resolved once, when this library is dot-sourced.
#   $AitoolsPlatform     windows | macos | linux | unknown
#   $AitoolsEnvironment  claude-code-web | cursor-cloud | local
#     override: $env:AITOOLS_ENVIRONMENT = claude-code-web|cursor-cloud|local (case-sensitive)
#     detect:   $env:CLAUDE_CODE_REMOTE = "true" -> claude-code-web;
#               else on linux with -CursorSocketExists:$true -> cursor-cloud (P-2, RFI e7bd-17);
#               else local
#     rule:     claude-code-web and cursor-cloud exist only on linux
# The resolvers are pure functions so tests can cover every platform (the
# $Is* automatic variables are read-only).
# ---------------------------------------------------------------------------
function Resolve-AitoolsPlatform {
    param([int]$PSMajor, [bool]$OnWindows, [bool]$OnMacOS, [bool]$OnLinux)
    # PS 5.1 runs only on Windows and has no $IsWindows.
    if ($PSMajor -lt 6 -or $OnWindows) { return "windows" }
    if ($OnMacOS) { return "macos" }
    if ($OnLinux) { return "linux" }
    return "unknown"
}

function Resolve-AitoolsEnvironment {
    param(
        [string]$Platform,
        [string]$Requested,
        [string]$Remote,
        [bool]$CursorSocketExists = $false
    )
    $resolved = "local"
    if ($Requested -ceq "claude-code-web" -or $Requested -ceq "cursor-cloud" -or $Requested -ceq "local") {
        $resolved = $Requested
    } elseif ($Remote -ceq "true") {
        $resolved = "claude-code-web"
    } elseif ($Platform -ceq "linux" -and $CursorSocketExists) {
        $resolved = "cursor-cloud"
    }
    if ($Platform -cne "linux") { $resolved = "local" }
    return $resolved
}

$script:AitoolsEnvironmentRequested = "$env:AITOOLS_ENVIRONMENT"
$script:AitoolsPlatform = Resolve-AitoolsPlatform -PSMajor $PSVersionTable.PSVersion.Major `
    -OnWindows ([bool]$IsWindows) -OnMacOS ([bool]$IsMacOS) -OnLinux ([bool]$IsLinux)
$script:AitoolsEnvironment = Resolve-AitoolsEnvironment -Platform $script:AitoolsPlatform `
    -Requested $script:AitoolsEnvironmentRequested -Remote "$env:CLAUDE_CODE_REMOTE"
# Parity with bash: an exported override carries the resolved value to child scripts.
if ($env:AITOOLS_ENVIRONMENT) { $env:AITOOLS_ENVIRONMENT = $script:AitoolsEnvironment }

# Predicates for environment branches (below the OS guard only).
function Test-ClaudeCodeWeb    { return ($script:AitoolsEnvironment -eq "claude-code-web") }
function Test-CursorCloud      { return ($script:AitoolsEnvironment -eq "cursor-cloud") }
function Test-LocalEnvironment { return ($script:AitoolsEnvironment -eq "local") }

# ---------------------------------------------------------------------------
# Config reader (PS 5.1 compatible)
# ---------------------------------------------------------------------------
function ReadConfigKey {
    param([string]$File, [string]$Key)
    if (-not (Test-Path $File)) { return $null }
    try {
        $json = Get-Content $File -Raw -ErrorAction Stop | ConvertFrom-Json
        $val = $json.$Key
        if ($val) { return $val }
    } catch {
        # File exists but is invalid JSON -- warn so callers know the null
        # return means "corrupt", not "missing key". Callers may run before
        # Initialize-Logging; without a log file, fall back to the warning stream.
        if ($script:logFile) { LogWarn "Could not parse $File" }
        else { Write-Warning "Could not parse $File" }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Dotprofile, machine-profile and tool-exception resolution
# (reference/user-repo.md "Resolution"; tool exceptions:
# reference/tool-support-decision-tree.md section 8)
# Intent: give every PowerShell consumer one answer to "where is the
# dotprofile" and "which profile is this machine", with the reason ("via")
# logged to deploy.log, and the tool-exception store's reader and writer. The
# logic lives in the native resolver aitools-profile.ps1, called in-process.
# NOT a writer of config.json (only setup-user-config writes it). NOT a writer
# of profile.json beyond Set-ToolException (which delegates to the resolver).
# Consumed by: setup-user-*.ps1, aitools.ps1, the tool setup scripts (tool
# exceptions) and the generated deploy/ scripts (they set AITOOLS_PROFILE_PS1
# to their embedded copy). Return codes follow the decision tree's helper rule:
# none returns 2. Functions write nothing to the output stream except their
# declared return value.
#
# Result-variable contract (PR #80 review3 B1/M1): this library is dot-sourced,
# so its script scope IS the caller's script scope, and PowerShell names are
# case-insensitive. Every result variable is therefore $script:AitLib* and every
# private helper is named *-AitLib*, so nothing can collide with a caller's
# parameter or variable ($UserRepoPath, $machineAlias, $profileFile, ...). They
# are assigned only inside these functions -- this section has no top-level
# assignment (a top-level assignment would run in the caller's scope at
# dot-source time). Read them only after the call; callers copy what they need
# right after it, e.g.:  $rc = Resolve-UserRepoPath; $userRepoPath = $script:AitLibUserRepoPath
# ACTION records: the wrapper emits the one ACTION for its failure (once per run:
# Write-AitLibActionOnce skips a record the run summary already holds); callers do
# not add their own ACTION for the same failure.
#
# Resolver exit codes -> wrapper return codes (re-key batch 3). The resolver
# (aitools-profile.ps1 --help) exits 0 ok, 1 nothing found, 2 error, 3 refused,
# 4 refused: alias used by another profile (register only). No wrapper returns
# 2 (D-TS13: a bare 2 means user abort), and no resolver code other than 1 is
# read as "nothing found":
#   resolver exit          0          1               2      3            4
#   Resolve-UserRepoPath   0 found    1 shared-only   3      3 (refused)  3 (unexpected)
#   Resolve-MachineProfile 0 match    1 shared-only   3      3 (refused)  3 (unexpected)
#   Get-ToolException      hashtable  $null           $null  $null        $null
#   Set-ToolException      0          1 failed        1      3 refused    1 (unexpected)
# Every 3 and 4 is logged with its code and meaning. An exit 0/1 without the
# resolver's result lines ("via" or "result"; a value for hostname and
# machine-id) is rewritten to 2 first (Invoke-AitLibProfile).
# ---------------------------------------------------------------------------

# Invoke-AitLibProfile ARGS -- run the resolver in-process; sets
# $script:AitLibProfileOut (tagged lines) and $script:AitLibProfileRc. Returns
# $true when it ran, $false when no resolver is available ($script:AitLibProfileRc
# is then 2 with an "error" line naming it; the caller logs it). Callers: the
# wrappers below and `aitools user init` (aitools.ps1 Invoke-UiProfile copies
# the results). $PSScriptRoot inside a function is the directory of the file
# that defines it (this library, or the generated deploy script it is inlined
# into). The resolver's stderr (its own log lines, written with
# [Console]::Error) is captured and copied to deploy.log as detail lines, as in
# bash. A throw is exit 2 with an "error" line, "aitools-profile CMD threw:
# MESSAGE". The exit code is trusted only with the result lines (parity with
# _aitlib_profile_run): hostname and machine-id need exit 0 with a non-empty
# value; every other command exit 0 or 1 with a "via" or a "result" line.
# Exit 0 or 1 without them is rewritten to 2 with an "error" line.
function Invoke-AitLibProfile([string[]]$Arguments) {
    $script:AitLibProfileOut = @(); $script:AitLibProfileRc = 0
    $cmd = if ($Arguments.Count -gt 0) { $Arguments[0] } else { "" }
    $ps1 = if ($env:AITOOLS_PROFILE_PS1) { $env:AITOOLS_PROFILE_PS1 } else { Join-Path $PSScriptRoot "aitools-profile.ps1" }
    if (-not (Test-Path -LiteralPath $ps1 -PathType Leaf)) {
        $script:AitLibProfileRc = 2
        $script:AitLibProfileOut = @("error`tresolver $(Split-Path -Leaf $ps1) not found ($(Split-Path -Parent $ps1))")
        return $false
    }
    $global:LASTEXITCODE = 0
    $origErr = [Console]::Error
    $errBuf = [IO.StringWriter]::new()
    [Console]::SetError($errBuf)
    try {
        $script:AitLibProfileOut = @(& $ps1 @Arguments | ForEach-Object { [string]$_ })
        $script:AitLibProfileRc = $LASTEXITCODE
    } catch {
        # The caller logs the failure (LogError / LogWarn with this "error" line)
        $m = "aitools-profile $cmd threw: $($_.Exception.Message -replace '\s*\r?\n\s*', ' ')"
        LogDetail $m
        $script:AitLibProfileOut = @($script:AitLibProfileOut) + @("error`t$m")
        $script:AitLibProfileRc = 2
    } finally {
        [Console]::SetError($origErr)
    }
    foreach ($l in ($errBuf.ToString() -split "`r?`n")) {
        if ($l) { LogDetail "aitools-profile ${cmd}: $l" }
    }
    if ($script:AitLibProfileRc -eq 0 -or $script:AitLibProfileRc -eq 1) {
        $ok = $false
        if ($cmd -ceq "hostname" -or $cmd -ceq "machine-id") {
            $ok = ($script:AitLibProfileRc -eq 0 -and @($script:AitLibProfileOut | Where-Object { $_ }).Count -gt 0)
        } else {
            $ok = @($script:AitLibProfileOut | Where-Object { $_.StartsWith("via`t") -or $_.StartsWith("result`t") }).Count -gt 0
        }
        if (-not $ok) {
            LogDetail "aitools-profile ${cmd}: exit $($script:AitLibProfileRc) without result lines -- treated as a resolver error"
            $script:AitLibProfileOut = @($script:AitLibProfileOut) + @("error`tresolver exited $($script:AitLibProfileRc) without result lines (see deploy.log)")
            $script:AitLibProfileRc = 2
        }
    }
    return $true
}

function Get-AitLibProfileTag([string]$Key) {
    foreach ($l in $script:AitLibProfileOut) {
        $kv = $l -split "`t", 2
        if ($kv.Count -eq 2 -and $kv[0] -ceq $Key) { return $kv[1] }
    }
    return ""
}
function Get-AitLibProfileLines([string]$Kind) {
    return @($script:AitLibProfileOut | ForEach-Object { $kv = $_ -split "`t", 2; if ($kv.Count -eq 2 -and $kv[0] -ceq $Kind) { $kv[1] } })
}

# Get-AitLibExitNote RC -- "" for resolver exit 1 (nothing found) and 2 (the
# plain error); for any other exit, " (resolver exit N: meaning)", so a 3 or 4 is
# never logged as a plain error or a "not found" (parity: _aitlib_exit_note)
function Get-AitLibExitNote([int]$Rc) {
    switch ($Rc) {
        1 { return "" }
        2 { return "" }
        3 { return " (resolver exit 3: refused)" }
        4 { return " (resolver exit 4: alias used by another profile -- not a result of this command)" }
        default { return " (resolver exit $Rc)" }
    }
}

# Write-AitLibActionOnce TEXT -- write the record ACTION||TEXT unless the run
# summary already holds it (several setup scripts in one run hit the same
# failure); logged at detail when it does. Used by Write-AitAction. Parity:
# _aitlib_action_once.
function Write-AitLibActionOnce([string]$Text) {
    if ($env:AITOOLS_SUMMARY_FILE) {
        $sf = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:AITOOLS_SUMMARY_FILE)
        if (Test-Path -LiteralPath $sf -PathType Leaf) {
            $have = $false
            $want = "ACTION||" + (ConvertTo-AitLibRecordField $Text -KeepBar)
            try {
                $have = @([IO.File]::ReadAllLines($sf, [System.Text.UTF8Encoding]::new($false)) | Where-Object { $_ -ceq $want }).Count -gt 0
            } catch {
                LogDetail "run summary unreadable ($($_.Exception.Message)) -- ACTION written without the duplicate check"
            }
            if ($have) { LogDetail "ACTION already in the run summary: $Text"; return }
        }
    }
    Write-Summary "ACTION" "" $Text
}

# Resolve-UserRepoPath -- sets $script:AitLibUserRepoPath and
# $script:AitLibUserRepoVia (env|argument|config|convention|scan|none). Returns 0
# found, 1 no dotprofile (shared-only mode; not an error), 3 resolver error or
# refusal (one Write-AitError "dotprofile" "resolver failed" whose reason is the
# resolver's first error line, the others at detail, + one ACTION per run, "see
# deploy.log -- the dotprofile could not be resolved").
function Resolve-UserRepoPath {
    $script:AitLibUserRepoPath = ""; $script:AitLibUserRepoVia = "none"
    if (-not (Invoke-AitLibProfile @("user-repo-path"))) {
        # The reason is the runner's error line ("resolver <file> not found (<dir>)"),
        # right also when AITOOLS_PROFILE_PS1 names another path (parity: bash)
        Write-AitError "dotprofile" "resolver missing" (Get-AitLibResolverReason)
        Write-AitLibActionOnce "see deploy.log -- the dotprofile could not be resolved"
        return 3
    }
    $script:AitLibUserRepoVia = Get-AitLibProfileTag "via"
    foreach ($w in (Get-AitLibProfileLines "warn")) { LogDetail "dotprofile: $w" }
    if ($script:AitLibProfileRc -eq 0) {
        $script:AitLibUserRepoPath = Get-AitLibProfileTag "path"
        LogDetail "dotprofile=$($script:AitLibUserRepoPath) via=$($script:AitLibUserRepoVia)"
        return 0
    }
    if ($script:AitLibProfileRc -eq 1) { LogDetail "dotprofile: none found (shared-only mode)"; return 1 }
    Write-AitError "dotprofile" "resolver failed" (Get-AitLibResolverReason)
    Write-AitLibActionOnce "see deploy.log -- the dotprofile could not be resolved"
    return 3
}

# Get-AitLibResolverReason -- the REASON of a failed resolver call (lead
# decision: one error per failure): its first "error" line with the exit note,
# the other error lines at detail; with none, "resolver exit N" with its
# meaning. Parity: _aitlib_resolver_reason.
function Get-AitLibResolverReason {
    $note = Get-AitLibExitNote $script:AitLibProfileRc
    $errs = @(Get-AitLibProfileLines "error")
    for ($i = 1; $i -lt $errs.Count; $i++) { LogDetail "resolver error: $($errs[$i])" }
    if ($errs.Count -gt 0) { return "$($errs[0])$note" }
    if ($note) { return $note.Trim().TrimStart('(').TrimEnd(')') }
    return "resolver exit $($script:AitLibProfileRc)"
}

# Resolve-MachineProfile -- sets $script:AitLibMachineAlias, AitLibMachineVia,
# AitLibProfileFile, AitLibProfileName, AitLibProfileCompany,
# AitLibIdentityGitName, AitLibIdentityGitEmail, AitLibIdentityGithub, and
# (re-key batch 3, the resolver's id-key fields):
#   $script:AitLibMachineKey      the profiles key that matched ("" when none)
#   $script:AitLibMachineOwner    this|other|unregistered|unknown|absent ("absent" when none)
#   $script:AitLibMachineLegacy   $true when the matched profile is still keyed by alias, else $false
#   $script:AitLibMachineHostname this machine's live short hostname ("" when unavailable)
# AitLibMachineAlias is the profile's alias field (its key for a legacy profile).
# A resolver without the id-key fields (an older embedded copy) leaves the
# defaults. Return 0 means a profile matched, not that it is this machine's: a
# caller that writes per-machine data checks AitLibMachineOwner -ceq "this".
# Logs one detail line. Resolver warnings are detail lines here: setup-user-config, the
# first script of every run, reports them once (a successful step stays OK,
# D-TS12). Returns 0 resolved, 1 no dotprofile (shared-only), 3 no match or
# error (one Write-AitError "machine profile" "no machine match" whose reason is
# the resolver's first error line + one ACTION per run; the
# AitLibProfile*/AitLibIdentity* values then hold identity-level values only).
function Resolve-MachineProfile {
    $script:AitLibMachineAlias = ""; $script:AitLibMachineVia = "none"; $script:AitLibProfileFile = ""
    $script:AitLibProfileName = ""; $script:AitLibProfileCompany = ""; $script:AitLibIdentityGitName = ""
    $script:AitLibIdentityGitEmail = ""; $script:AitLibIdentityGithub = ""
    $script:AitLibMachineKey = ""; $script:AitLibMachineOwner = "absent"; $script:AitLibMachineLegacy = $false
    $script:AitLibMachineHostname = ""
    if (-not (Invoke-AitLibProfile @("resolve", "--environment", $script:AitoolsEnvironment))) {
        # The runner's error line, as Resolve-UserRepoPath (parity: bash)
        Write-AitError "machine profile" "resolver missing" (Get-AitLibResolverReason)
        # Same text as Resolve-UserRepoPath's: one ACTION per run for a missing resolver
        Write-AitLibActionOnce "see deploy.log -- the dotprofile could not be resolved"
        return 3
    }
    $script:AitLibMachineAlias = Get-AitLibProfileTag "alias"
    $script:AitLibMachineVia = Get-AitLibProfileTag "via"
    $script:AitLibProfileFile = Get-AitLibProfileTag "profileFile"
    $script:AitLibProfileName = Get-AitLibProfileTag "name"
    $script:AitLibProfileCompany = Get-AitLibProfileTag "company"
    $script:AitLibIdentityGitName = Get-AitLibProfileTag "gitName"
    $script:AitLibIdentityGitEmail = Get-AitLibProfileTag "gitEmail"
    $script:AitLibIdentityGithub = Get-AitLibProfileTag "github"
    $script:AitLibMachineKey = Get-AitLibProfileTag "key"
    $ownerTag = Get-AitLibProfileTag "owner"
    if ($ownerTag) { $script:AitLibMachineOwner = $ownerTag }
    $script:AitLibMachineLegacy = ((Get-AitLibProfileTag "legacy") -ceq "true")
    $script:AitLibMachineHostname = Get-AitLibProfileTag "hostname"
    foreach ($w in (Get-AitLibProfileLines "warn")) { LogDetail "machine profile: $w" }
    $aliasShown = if ($script:AitLibMachineAlias) { $script:AitLibMachineAlias } else { "none" }
    $keyShown = if ($script:AitLibMachineKey) { $script:AitLibMachineKey } else { "none" }
    $legacyShown = if ($script:AitLibMachineLegacy) { "true" } else { "false" }
    LogDetail "machine profile: alias=$aliasShown via=$($script:AitLibMachineVia) key=$keyShown owner=$($script:AitLibMachineOwner) legacy=$legacyShown company=$($script:AitLibProfileCompany) host=$($script:AitLibMachineHostname) id=$(Get-AitLibProfileTag 'machineId')"
    if ($script:AitLibProfileRc -eq 0 -and $script:AitLibMachineAlias) { return 0 }
    if ($script:AitLibProfileRc -eq 1) { LogDetail "machine profile: no dotprofile -- shared-only mode"; return 1 }
    Write-AitError "machine profile" "no machine match" (Get-AitLibResolverReason)
    LogDetail "machine profile: unresolved -- no other machine's values are used"
    Write-AitLibActionOnce "Run: aitools user init (pick or register this machine's profile)"
    return 3
}

# Get-ToolException SLUG -- this machine's recorded tool exception (tree section
# 8 Reader; call only at T5). Returns @{ Found; Platform; Method; Path;
# DecidedAt }, or $null when the store is unavailable (one LogWarn; treated as
# no exception; recorded as a warning under the script name; the caller's own
# OK record is never changed). Sets no result variable. Resolver warnings are
# detail lines.
function Get-ToolException([string]$Slug) {
    if (-not (Invoke-AitLibProfile @("exception-get", "--slug", $Slug, "--environment", $script:AitoolsEnvironment))) {
        LogWarn "tool exceptions unavailable (resolver missing)"
        return $null
    }
    foreach ($w in (Get-AitLibProfileLines "warn")) { LogDetail "tool exceptions: $w" }
    if ($script:AitLibProfileRc -ne 0) {
        $reason = @(Get-AitLibProfileLines "error") | Select-Object -First 1
        if ($script:AitLibProfileRc -eq 1) { $reason = "no dotprofile" }
        if (-not $reason) { $reason = "resolver failed" }
        LogWarn "tool exceptions unavailable ($reason)$(Get-AitLibExitNote $script:AitLibProfileRc)"
        return $null
    }
    $r = @{ Found = $false; Platform = ""; Method = ""; Path = ""; DecidedAt = "" }
    if ((Get-AitLibProfileTag "found") -ceq "true") {
        $r.Found = $true
        $r.Platform = Get-AitLibProfileTag "platform"
        $r.Method = Get-AitLibProfileTag "method"
        $r.Path = Get-AitLibProfileTag "path"
        $r.DecidedAt = Get-AitLibProfileTag "decidedAt"
    }
    LogDetail "tool exceptions: $Slug found=$($r.Found) profile=$(Get-AitLibProfileTag 'alias') via=$(Get-AitLibProfileTag 'via')"
    return $r
}

# Set-ToolException SLUG METHOD PATH VERSION [REASON] -- record a [k]eep decision
# (tree section 8 Writer; only after [k]eep, never in dry run or non-interactive
# runs). decidedBy = the calling script's name. The resolver writes profile.json
# and commits and pushes it (N-Q2). Sets $script:AitLibToolExcResult
# (created|updated|unchanged|dry-run|refused|failed; never empty after the
# call) and $script:AitLibToolExcPushed. Returns 0 written or nothing to
# write (created/updated: a failed commit or push is a Write-AitAction "run git
# push in <dotprofile>"; unchanged and dry-run write nothing, so they need no
# push and get no warning), 1 failed, 3 refused (no dotprofile, or the machine
# profile matched by hostname only or not at all). 3 is Write-AitAction "run
# aitools user init to remember tool choices"; 1 (resolver missing, usage
# error, crash) is Write-AitAction "see deploy.log -- a tool choice (tool
# exception) was not saved". The tool itself is fine, so no ERROR row (D-TS12).
function Set-ToolException([string]$Slug, [string]$Method, [string]$Path, [string]$Version, [string]$Reason = "") {
    $script:AitLibToolExcPushed = $false; $script:AitLibToolExcResult = ""
    $by = if ($script:scriptName) { $script:scriptName } else { "unknown" }
    $a = @("exception-set", "--slug", $Slug, "--platform", $script:AitoolsPlatform, "--method", $Method,
        "--path", $Path, "--version", $Version, "--by", $by, "--environment", $script:AitoolsEnvironment)
    if ($Reason) { $a += @("--reason", $Reason) }
    if (-not (Invoke-AitLibProfile $a)) {
        $script:AitLibToolExcResult = "failed"
        Write-AitAction "" "tool exception for $Slug not saved (resolver missing)" "see deploy.log -- a tool choice (tool exception) was not saved"
        return 1
    }
    $script:AitLibToolExcResult = Get-AitLibProfileTag "result"
    foreach ($w in (Get-AitLibProfileLines "warn")) { LogDetail "tool exceptions: $w" }
    if ($script:AitLibProfileRc -eq 0) {
        if ((Get-AitLibProfileTag "pushed") -ceq "true") {
            $script:AitLibToolExcPushed = $true
            LogDetail "tool exceptions: $Slug recorded in $(Get-AitLibProfileTag 'profileFile') (committed and pushed)"
        } elseif ($script:AitLibToolExcResult -ceq "unchanged" -or $script:AitLibToolExcResult -ceq "dry-run") {
            LogDetail "tool exceptions: $Slug $($script:AitLibToolExcResult) -- nothing written, nothing to push"
        } else {
            $msg = @(Get-AitLibProfileLines "warn" | Where-Object { $_ -match 'commit|push|git repository' }) | Select-Object -First 1
            if (-not $msg) { $msg = "see deploy.log" }
            $pf = Get-AitLibProfileTag "profileFile"
            $dpDir = if ($pf) { Split-Path -Parent $pf } else { "your dotprofile" }
            Write-AitAction "" "tool exception for $Slug saved but not pushed ($msg)" "run git push in $dpDir"
        }
        return 0
    }
    $msg = @(Get-AitLibProfileLines "error") | Select-Object -First 1
    if ($script:AitLibProfileRc -eq 3) {
        $script:AitLibToolExcResult = "refused"
        if (-not $msg) { $msg = "refused" }
        Write-AitAction "" "tool exception for $Slug not saved ($msg)$(Get-AitLibExitNote 3)" "run aitools user init to remember tool choices"
        return 3
    }
    # 2 (error), 4 (not a result of exception-set) and any other code: failed
    $script:AitLibToolExcResult = "failed"
    if (-not $msg) { $msg = "resolver failed" }
    Write-AitAction "" "tool exception for $Slug not saved ($msg)$(Get-AitLibExitNote $script:AitLibProfileRc)" "see deploy.log -- a tool choice (tool exception) was not saved"
    return 1
}

# ---------------------------------------------------------------------------
# Child-script relay (reference/logging.md 8.0 "Relay", 8.3 "Children").
# A parent that runs a child script shows the child's console lines, mirrors
# each structured line ("[ts] [script] [level] msg") to deploy.jsonl (the child
# already wrote it to deploy.log), counts the child's warn and error lines and
# decides whether the child failed. Parity: the bash section of the same name.
#   Write-JsonlRecord TS SCRIPT LEVEL MSG    append one deploy.jsonl record
#   Send-ChildLog LINES                      relay captured child output (counts
#                                            only; the caller decides failure)
#   Invoke-ChildRelayed LABEL SCRIPT [ARGS] [SUMMARYTOOL] [-AbortAsWarning]
#                       [-NoMirror] [-Quiet]
#                                            run a .ps1 in-process; relay its
#                                            output (streams 1 and 6) line by line
#                                            as it comes; capture its error
#                                            records (stream 2, 2>&1)
#   Invoke-NativeRelayed -Label L -FilePath EXE [-ArgumentList A] [-SummaryTool T]
#                        [-AbortAsWarning] [-NoMirror] [-Quiet]
#                                            run a native command (bash.exe
#                                            build-deploy.sh, pwsh -File ...); relay
#                                            its stdout line by line as it comes;
#                                            tee its stderr (kept, and still
#                                            written to this console's stderr)
# Results (read after the call):
#   $script:AitLibChildWarnings / $script:AitLibChildErrors: the child's own
#     warn / error lines (the exit footer "COMPLETED with ..." / "FAILED with ..."
#     is relayed, not counted). "Own": when the child's script name is known
#     (the base name of the first .ps1 / .sh among the command and its
#     arguments: every aitools script passes that name to Initialize-Logging),
#     only lines whose [script] field is that name count. Lines the child relayed
#     from its own children are shown and mirrored, not counted again: a middle
#     script's own exit code and own error lines decide its outcome (nested
#     relays). Name unknown, or no structured line under that name (a child
#     that logs under another name): every structured line counts.
#   $script:AitLibChildRc: the child's exit code (1 for a throw, or a command
#     that could not start).
# Counts and records (8.3): a child's warnings are never added to the parent's
# $script:warnings. A failed child (non-zero exit, a throw, or error lines with
# exit 0) is one error of the parent ($script:errors +1), logged at error level
# as "<WHAT>: <REASON>". It is recorded, ERROR|<name>|<WHAT>|<REASON>, only when
# the child wrote no ERROR record while it ran; otherwise it is logged as
# "<WHAT> -- the child recorded its error" (no reason derived) and counted, not
# recorded (the non-recording path, 8.2).
#   <name>   the summary tool; else the base name of the first .sh / .ps1 among
#            the command and its arguments; else LABEL
#   <WHAT>   "<label> failed (exit N)" (N may be 0: error lines with exit 0), or
#            "<label> failed (exception)" when an in-process child threw
#   <REASON> the exception message; else Get-AitErrorReason over the child's
#            error records (in-process) or its last 20 stderr lines (native);
#            else over its last stdout line (the exit footer excluded) that is
#            not a warning line, or its last warning line when it printed
#            nothing else
# A user abort (exit 2) is recorded once: unless the child wrote an abort record
# while it ran (WARN|<name>|aborted by user, or an ERROR record whose reason is
# "aborted by user": an abort inside a relayed installer is recorded by the
# innermost relay). Its other WARN or ERROR records do not count. With
# -AbortAsWarning (the runner's request,
# for deploy-harness): WARN|<name>|aborted by user and one parent warning, no
# error. Without it: ERROR|<name>|<label> failed (exit 2)|aborted by user and one
# parent error. Not recorded: logged at its level and counted all the same.
# Not run (no command, or the command cannot start): Write-AitError <name>
# "<label> not run" <cause> (one parent error, recorded).
# Only the outermost relay mirrors (logging.md 8.3): each relay marks its child
# as relayed ($env:AITLIB_RELAYED = "1": in the native child's environment, or
# set for the in-process child's run and restored afterwards); inside a relay,
# the relays print and count but do not mirror, and the jsonl option writes
# nothing (Test-AitLibRelayed).
# Options: -NoMirror: no deploy.jsonl mirror (the child writes its own jsonl
# records: a relayed installer). -Quiet: only the child's warn and error lines
# (and its error records) reach the console; every line is still parsed,
# mirrored and counted.
# Return value: 0 when the child exited 0 with no own error line; otherwise 1.
# Private caches: $script:AitLibRunId, AitLibJsonlHost, AitLibJsonlOs; relay
# state $script:AitLibRelayName, AitLibRelayNoMirror, AitLibRelayQuiet,
# AitLibRelayLastOut, AitLibRelayLastOther (set by each relay call).
# ---------------------------------------------------------------------------

# Initialize-AitLibJsonl -- the host, os and run id fields, computed once
function Initialize-AitLibJsonl {
    if (-not $script:AitLibJsonlHost) {
        $h = ""
        try { $h = ([Environment]::MachineName -split '\.')[0] } catch { LogDetail "deploy.jsonl: host name unavailable ($($_.Exception.Message))" }
        $script:AitLibJsonlHost = if ($h) { $h } else { "unknown" }
    }
    if (-not $script:AitLibJsonlOs) {
        # The bash lib records uname -s; the installers recorded "Windows" on Windows
        $script:AitLibJsonlOs = if ($IsMacOS) { "Darwin" } elseif ($IsLinux) { "Linux" } else { "Windows" }
    }
    if (-not $script:AitLibRunId) {
        $script:AitLibRunId = if ($env:AITOOLS_RUN_ID) { $env:AITOOLS_RUN_ID } else { -join ((1..6) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) }) }
    }
}

# ConvertTo-AitLibJsonlText S -- S with every control character except tab and
# newline dropped (CR, ESC colour codes, ...), as the bash lib does; ConvertTo-Json
# then escapes backslash, quote, tab and newline. Records match the bash lib byte
# for byte for valid UTF-8 without U+0085, U+2028 and U+2029 (ConvertTo-Json
# escapes those; .NET has already replaced invalid bytes with U+FFFD)
function ConvertTo-AitLibJsonlText($Value) {
    return ([string]$Value) -creplace '[\x00-\x08\x0B-\x1F\x7F]', ''
}

# Write-JsonlRecord TS SCRIPT LEVEL MSG -- append one record to deploy.jsonl in the
# log directory ($script:logDir, set by Initialize-Logging). Key order: ts, host,
# os, script, run_id, level, msg (the installers' order). run_id = AITOOLS_RUN_ID,
# else one random id per process. Logging must not break the run it records
# (logging.md section 5): the first failed write is one LogWarn (audit A-16: the
# run goes on, and the warning says why its records are missing); later calls
# write nothing ($script:AitLibJsonlFailed, set before the warning so an
# installer whose Log calls Write-JsonlRecord does not recurse). Parity: jsonl_record.
function Write-JsonlRecord($Ts, $ScriptLabel, $Level, $Msg) {
    if ($script:AitLibJsonlFailed) { return }
    Initialize-AitLibJsonl
    $rec = [ordered]@{
        ts = (ConvertTo-AitLibJsonlText $Ts); host = (ConvertTo-AitLibJsonlText $script:AitLibJsonlHost)
        os = (ConvertTo-AitLibJsonlText $script:AitLibJsonlOs); script = (ConvertTo-AitLibJsonlText $ScriptLabel)
        run_id = (ConvertTo-AitLibJsonlText $script:AitLibRunId); level = (ConvertTo-AitLibJsonlText $Level)
        msg = (ConvertTo-AitLibJsonlText $Msg)
    }
    $f = "deploy.jsonl"
    try {
        $f = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath((Join-Path $script:logDir "deploy.jsonl"))
        [IO.File]::AppendAllText($f, (($rec | ConvertTo-Json -Compress) + "`n"), [System.Text.UTF8Encoding]::new($false))
    } catch {
        $script:AitLibJsonlFailed = $true
        LogDetail "deploy.jsonl: $($_.Exception.Message -replace '\s*\r?\n\s*', ' ')"
        LogWarn "deploy.jsonl: cannot write $f -- structured log records are skipped for the rest of this run"
    }
}

# Send-AitLibChildLine RECORD -- one child console line (a Write-Host record
# redirected with 6>&1, an output line, or a native stdout line): print it
# (with -Quiet only a warn or error line), mirror it to deploy.jsonl when it is
# a structured log line (not with -NoMirror), and count its warn / error level
# when it is the child's own line (see the section comment). Remembers the last
# non-footer line ($script:AitLibRelayLastOut) for the failure reason: a warning
# line only while no other line has been (reference/logging.md 8.3, RFI 5899-31;
# parity: _aitlib_relay_line).
function Send-AitLibChildLine($Record) {
    $line = [string]$Record
    if (-not $line) { return }
    $clean = $line -creplace "`r", '' -creplace "$([char]27)\[(31|33|0)m", ''
    $m = [regex]::Match($clean, '^\[([^\]]+)\] \[([^\]]+)\] \[([a-z]+)\] (.*)$')
    if (-not $m.Success) {
        if (-not $script:AitLibRelayQuiet) { Write-Host $line }
        if ($clean.Trim()) { $script:AitLibRelayLastOut = $clean; $script:AitLibRelayLastOther = $true }
        return
    }
    $level = $m.Groups[3].Value
    if ($level -ceq "error") { Write-Host $clean -ForegroundColor Red }
    elseif ($level -ceq "warn") { Write-Host $clean -ForegroundColor Yellow }
    elseif (-not $script:AitLibRelayQuiet) { Write-Host $clean }
    if (-not $script:AitLibRelayNoMirror) {
        Write-JsonlRecord $m.Groups[1].Value $m.Groups[2].Value $level $m.Groups[4].Value
    }
    $text = $m.Groups[4].Value
    # The exit footer restates the counts: relayed, not counted
    if ($text.StartsWith("COMPLETED with ") -or $text.StartsWith("FAILED with ")) { return }
    if ($level -cne "warn") {
        $script:AitLibRelayLastOut = $clean; $script:AitLibRelayLastOther = $true
    } elseif (-not $script:AitLibRelayLastOther) {
        $script:AitLibRelayLastOut = $clean
    }
    # Every line counts in the "all" counts; the child's own lines also in the
    # child counts (Resolve-AitLibChildCounts picks after the run)
    if ($level -ceq "warn") { $script:AitLibRelayAllWarnings++ }
    elseif ($level -ceq "error") { $script:AitLibRelayAllErrors++ }
    # A line the child relayed from its own child: shown, not counted again
    if ($script:AitLibRelayName -and $m.Groups[2].Value -cne $script:AitLibRelayName) { return }
    $script:AitLibRelaySawOwn = $true
    if ($level -ceq "warn") { $script:AitLibChildWarnings++ }
    elseif ($level -ceq "error") { $script:AitLibChildErrors++ }
}

# Resolve-AitLibChildCounts -- after a relayed run: when the child printed no
# structured line under its own name (it logs under another name than its
# file's base name), every structured line counts, as when the name is unknown
function Resolve-AitLibChildCounts {
    if ($script:AitLibRelayName -and -not $script:AitLibRelaySawOwn) {
        if ($script:AitLibRelayAllWarnings -gt 0 -or $script:AitLibRelayAllErrors -gt 0) {
            LogDetail "relay: no line under the child's name '$($script:AitLibRelayName)' -- every structured line counted"
        }
        $script:AitLibChildWarnings = $script:AitLibRelayAllWarnings
        $script:AitLibChildErrors = $script:AitLibRelayAllErrors
    }
}

# Test-AitLibRelayed -- $true when this process (or this in-process script) runs
# inside a relay ($env:AITLIB_RELAYED = "1", set by the relay that runs it):
# then its relays print and count but do not mirror to deploy.jsonl, and the
# jsonl option writes nothing; the outermost relay mirrors every structured line
# it prints, including the lines of nested children (logging.md 8.3; addendum 6)
function Test-AitLibRelayed { return ($env:AITLIB_RELAYED -eq "1") }

# Set-AitLibRelayState NAME NOMIRROR QUIET -- the relay state one relay call
# uses (see the section comment). Called before the relay marks its child as
# relayed, so a relay mirrors unless -NoMirror or it runs inside a relay itself.
function Set-AitLibRelayState([string]$Name, [bool]$NoMirror, [bool]$Quiet) {
    $script:AitLibRelayName = $Name
    $script:AitLibRelayNoMirror = ($NoMirror -or (Test-AitLibRelayed))
    $script:AitLibRelayQuiet = $Quiet
    $script:AitLibRelayLastOut = ""
    $script:AitLibRelayLastOther = $false
    $script:AitLibRelaySawOwn = $false
    $script:AitLibRelayAllWarnings = 0
    $script:AitLibRelayAllErrors = 0
}

# Send-ChildLog LINES -- relay the captured console output of a child script, line
# by line (see the section comment): printed, mirrored, every structured line
# counted (the child's name is not known here). Sets $script:AitLibChildWarnings
# and $script:AitLibChildErrors. Records nothing; the caller decides whether the
# child failed. Returns nothing.
function Send-ChildLog([object[]]$Lines) {
    $script:AitLibChildWarnings = 0; $script:AitLibChildErrors = 0
    Set-AitLibRelayState "" $false $false
    foreach ($l in @($Lines)) {
        foreach ($part in (([string]$l) -split "`n")) { Send-AitLibChildLine $part }
    }
}

# Get-AitLibSummaryCount KINDS -- the number of run summary records whose kind
# is one of KINDS (e.g. "ERROR", or "WARN","ERROR"); 0 outside a run. An
# unreadable summary counts 0 and is a detail line. Parity: _aitlib_summary_count.
function Get-AitLibSummaryCount([string[]]$Kinds) {
    if (-not $env:AITOOLS_SUMMARY_FILE) { return 0 }
    $sf = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:AITOOLS_SUMMARY_FILE)
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return 0 }
    try {
        return @([IO.File]::ReadAllLines($sf, [System.Text.UTF8Encoding]::new($false)) | Where-Object {
            $k = ($_ -split '\|', 2)[0]; $Kinds -ccontains $k
        }).Count
    } catch {
        LogDetail "run summary unreadable ($($_.Exception.Message)) -- its records are not counted"
        return 0
    }
}
# Get-AitLibSummaryErrorCount -- the number of ERROR records (kept for callers)
function Get-AitLibSummaryErrorCount { return (Get-AitLibSummaryCount @("ERROR")) }

# Get-AitLibAbortRecordCount -- the number of abort records in the run summary
# (logging.md 8.3 "A user abort"): WARN records whose text is "aborted by user"
# and ERROR records whose reason is "aborted by user"; 0 outside a run. An
# unreadable summary counts 0 and is a detail line. Parity:
# _aitlib_summary_abort_count.
function Get-AitLibAbortRecordCount {
    if (-not $env:AITOOLS_SUMMARY_FILE) { return 0 }
    $sf = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:AITOOLS_SUMMARY_FILE)
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { return 0 }
    try {
        return @([IO.File]::ReadAllLines($sf, [System.Text.UTF8Encoding]::new($false)) | Where-Object {
            $_ -cmatch '^WARN\|.*\|aborted by user$' -or $_ -cmatch '^ERROR\|.*\|.*\|aborted by user$'
        }).Count
    } catch {
        LogDetail "run summary unreadable ($($_.Exception.Message)) -- its abort records are not counted"
        return 0
    }
}

# Test-AitLibChildErrorRecorded BEFORE WHAT -- $true when the child wrote an
# ERROR record of its own while it ran (the run summary now holds more than
# BEFORE ERROR records): then the failed child is one parent error, logged
# "WHAT -- the child recorded its error" through the non-recording path, with
# no reason derived (the child's own record has it). $false otherwise (nothing
# logged). Parity: the failed-child branch of run_child_relayed.
function Test-AitLibChildErrorRecorded([int]$Before, [string]$What) {
    if ((Get-AitLibSummaryCount @("ERROR")) -le $Before) { return $false }
    Write-AitLibUnrecordedError "$What -- the child recorded its error"
    return $true
}

# Write-AitLibChildRow NAME WHAT REASON -- a failed child that recorded no error
# of its own: one parent error, logged "WHAT: REASON" at error level through
# the non-recording path, and recorded ERROR|NAME|WHAT|REASON (call
# Test-AitLibChildErrorRecorded first). Parity: run_child_relayed's write_error.
function Write-AitLibChildRow([string]$Name, [string]$What, [string]$Reason) {
    Write-AitLibUnrecordedError "${What}: $Reason"
    Write-AitLibRecord "ERROR" $Name $What $Reason
}

# Complete-AitLibChildRun -- the relay's decision after a child ran (see the
# section comment). Reads $script:AitLibChildRc and AitLibChildErrors; returns 0
# (success) or 1.
function Complete-AitLibChildRun {
    param(
        [string]$Label, [string]$Name, [int]$ErrBefore, [int]$AbortBefore,
        [bool]$Threw, [string]$Exception, [object[]]$ReasonLines, [bool]$AbortAsWarning
    )
    Resolve-AitLibChildCounts
    $rc = $script:AitLibChildRc
    if ($Threw) {
        $what = "$Label failed (exception)"
        if (Test-AitLibChildErrorRecorded $ErrBefore $what) { return 1 }
        $why = ("$Exception" -replace '\s*\r?\n\s*', ' ').Trim()
        if (-not $why) { $why = "no message" }
        Write-AitLibChildRow $Name $what $why
        return 1
    }
    if ($rc -eq 2) {
        # A user abort (8.3): recorded once, unless the child wrote an abort
        # record while it ran (a relay inside it recorded the abort); its other
        # WARN or ERROR records do not count
        $recorded = (Get-AitLibAbortRecordCount) -gt $AbortBefore
        LogDetail "${Label}: exited 2 (user abort)"
        $what = "$Label failed (exit 2)"
        if ($recorded) {
            # Parity with run_child_relayed: logged and counted, not recorded again
            if ($AbortAsWarning) { Write-AitLibUnrecordedWarn "$Label aborted by user -- the child recorded it" }
            else { Write-AitLibUnrecordedError "${what}: aborted by user -- the child recorded it" }
        } elseif ($AbortAsWarning) {
            Write-AitWarn $Name "aborted by user"
        } else {
            Write-AitError $Name $what "aborted by user"
        }
        return 1
    }
    if ($rc -ne 0 -or $script:AitLibChildErrors -gt 0) {
        $what = "$Label failed (exit $rc)"
        if (Test-AitLibChildErrorRecorded $ErrBefore $what) { return 1 }
        $lines = @($ReasonLines | Where-Object { "$_".Trim() })
        $reason = if ($lines.Count -gt 0) {
            Get-AitErrorReason -Output $lines -ExitCode $rc
        } elseif ($script:AitLibRelayLastOut) {
            Get-AitErrorReason -Output $script:AitLibRelayLastOut -ExitCode $rc
        } else {
            "no output (exit $rc)"
        }
        Write-AitLibChildRow $Name $what $reason
        return 1
    }
    return 0
}

# Get-AitLibChildName WORDS -- the base name (no extension) of the first word
# ending in .sh or .ps1, "" when none
function Get-AitLibChildName([string[]]$Words) {
    foreach ($w in @($Words)) {
        if ($w -match '\.(sh|ps1)$') { return [IO.Path]::GetFileNameWithoutExtension($w) }
    }
    return ""
}

# Invoke-ChildRelayed LABEL SCRIPT [ARGS] [SUMMARYTOOL] [-AbortAsWarning]
# [-NoMirror] [-Quiet] -- run a child .ps1 in-process (e.g.
# Invoke-ChildRelayed "Step 5: setup-user-config.ps1" $writer $writerArgs
# "aitools config"), relayed and decided as the section comment says. Its
# Write-Host output (stream 6) and output (stream 1) are relayed line by line
# as they arrive; its error records (stream 2, Write-Error) are captured, printed
# in red, and are the reason of a failure. A throw (or a parse error) is
# "<label> failed (exception)" with the exception message. No SCRIPT ("") is a
# "not run" error, not a no-op. Sets $script:AitLibChildRc,
# AitLibChildWarnings, AitLibChildErrors. Returns 0 or 1.
# The child must end with an explicit `exit N` (the standard exit footer): a
# .ps1 that just ends reports the exit code of the last native command it ran.
# The parameters and locals carry the lib prefix because the in-process child
# can read this function's variables through dynamic scope (an unset $Label in
# the child would otherwise see ours); the switches keep their contract names
# as aliases.
function Invoke-ChildRelayed(
    [string]$AitLibLabel, [string]$AitLibChildScript, [hashtable]$AitLibChildArgs = @{}, [string]$AitLibSummaryTool = "",
    [Alias("AbortAsWarning")][switch]$AitLibAbortAsWarning,
    [Alias("NoMirror")][switch]$AitLibNoMirror,
    [Alias("Quiet")][switch]$AitLibQuiet
) {
    $script:AitLibChildRc = 0; $script:AitLibChildWarnings = 0; $script:AitLibChildErrors = 0
    $AitLibOwn = Get-AitLibChildName @($AitLibChildScript)
    $AitLibName = if ($AitLibSummaryTool) { $AitLibSummaryTool } elseif ($AitLibOwn) { $AitLibOwn } else { $AitLibLabel }
    if (-not $AitLibChildScript) {
        $script:AitLibChildRc = 1
        Write-AitError $AitLibName "$AitLibLabel not run" "no command given"
        return 1
    }
    $AitLibErrBefore = Get-AitLibSummaryCount @("ERROR")
    $AitLibAbortBefore = Get-AitLibAbortRecordCount
    Set-AitLibRelayState $AitLibOwn ([bool]$AitLibNoMirror) ([bool]$AitLibQuiet)
    $AitLibErrRecs = [System.Collections.Generic.List[string]]::new()
    $AitLibThrew = $false; $AitLibExc = ""
    # The child runs inside a relay (Test-AitLibRelayed); restored afterwards
    $AitLibRelayedBefore = $env:AITLIB_RELAYED
    $env:AITLIB_RELAYED = "1"
    $global:LASTEXITCODE = 0
    try {
        & $AitLibChildScript @AitLibChildArgs 2>&1 6>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) {
                $AitLibMsg = "$($_.Exception.Message)"
                $AitLibErrRecs.Add($AitLibMsg)
                Write-Host $AitLibMsg -ForegroundColor Red
            } else {
                Send-AitLibChildLine $_
            }
        }
        $script:AitLibChildRc = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }
    } catch {
        $AitLibThrew = $true
        $AitLibExc = $_.Exception.Message
        $script:AitLibChildRc = 1
    } finally {
        $env:AITLIB_RELAYED = $AitLibRelayedBefore
    }
    return (Complete-AitLibChildRun -Label $AitLibLabel -Name $AitLibName -ErrBefore $AitLibErrBefore `
        -AbortBefore $AitLibAbortBefore -Threw $AitLibThrew -Exception $AitLibExc `
        -ReasonLines @($AitLibErrRecs) -AbortAsWarning ([bool]$AitLibAbortAsWarning))
}

# Invoke-NativeRelayed -Label L -FilePath EXE [-ArgumentList A] [-SummaryTool T]
# [-AbortAsWarning] [-NoMirror] [-Quiet] -- run a native command (e.g. bash.exe
# with build-deploy.sh, or pwsh -NoProfile -File child.ps1), relayed and
# decided as the section comment says. Its stdout is read as UTF-8 and relayed
# line by line as it arrives (Send-AitLibChildLine); its stderr is read as UTF-8
# on a second runspace, written to this process's stderr as it arrives, and its
# last 20 lines are kept for the failure reason (the tee). stdin is inherited.
# EXE is resolved on PATH (an application) or as a file; one that cannot be
# found or started is a "not run" error. Sets $script:AitLibChildRc,
# AitLibChildWarnings, AitLibChildErrors. Returns 0 or 1.
# Limits: the child's stdout and stderr are pipes, not the console (logging.md
# 8.3, plan 5.5 limit 5): colour and progress drawn there disappear, and a
# prompt written to stdout without a newline shows only when its line ends. A
# pwsh child writes its stdout in its own console encoding (on Windows the OEM
# code page unless it sets UTF-8); bash writes UTF-8.
function Invoke-NativeRelayed {
    param(
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$SummaryTool = "",
        [switch]$AbortAsWarning,
        [switch]$NoMirror,
        [switch]$Quiet
    )
    $script:AitLibChildRc = 0; $script:AitLibChildWarnings = 0; $script:AitLibChildErrors = 0
    $own = Get-AitLibChildName (@($FilePath) + @($ArgumentList))
    $name = if ($SummaryTool) { $SummaryTool } elseif ($own) { $own } else { $Label }
    # Get-Command exempt: command-existence check; the else branch is the fallback
    $app = Get-Command -Name $FilePath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $exe = if ($app) { $app.Source } elseif (Test-Path -LiteralPath $FilePath -PathType Leaf) { $FilePath } else { "" }
    if (-not $exe) {
        $script:AitLibChildRc = 1
        Write-AitError $name "$Label not run" "command not found: $FilePath"
        return 1
    }
    $errBefore = Get-AitLibSummaryCount @("ERROR")
    $abortBefore = Get-AitLibAbortRecordCount
    Set-AitLibRelayState $own ([bool]$NoMirror) ([bool]$Quiet)
    $psi = [System.Diagnostics.ProcessStartInfo]::new($exe)
    foreach ($a in @($ArgumentList)) { $psi.ArgumentList.Add([string]$a) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    # The child runs inside a relay (Test-AitLibRelayed): only its environment
    $psi.Environment["AITLIB_RELAYED"] = "1"
    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        $script:AitLibChildRc = 1
        Write-AitError $name "$Label not run" ($_.Exception.Message -replace '\s*\r?\n\s*', ' ')
        return 1
    }
    $errQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
    $rs = $null; $pump = $null
    try {
        # stderr pump on its own runspace: echo each line to this console's
        # stderr and keep it (the tee), while this thread relays stdout
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $pump = [powershell]::Create()
        $pump.Runspace = $rs
        [void]$pump.AddScript({
            param($Reader, $Queue)
            while ($null -ne ($l = $Reader.ReadLine())) {
                [Console]::Error.WriteLine($l)
                $Queue.Enqueue($l)
            }
        })
        [void]$pump.AddArgument($proc.StandardError)
        [void]$pump.AddArgument($errQueue)
        $pumpHandle = $pump.BeginInvoke()
        while ($null -ne ($line = $proc.StandardOutput.ReadLine())) { Send-AitLibChildLine $line }
        $proc.WaitForExit()
        [void]$pump.EndInvoke($pumpHandle)
        $script:AitLibChildRc = $proc.ExitCode
    } catch {
        LogDetail "${Label}: relay error: $($_.Exception.Message -replace '\s*\r?\n\s*', ' ')"
        if (-not $proc.HasExited) {
            try { $proc.Kill($true) } catch { LogDetail "${Label}: cannot stop the child: $($_.Exception.Message)" }
            $proc.WaitForExit()
        }
        $script:AitLibChildRc = if ($proc.ExitCode -ne 0) { $proc.ExitCode } else { 1 }
    } finally {
        if ($pump) { $pump.Dispose() }
        if ($rs) { $rs.Dispose() }
        $proc.Dispose()
    }
    $tail = @($errQueue.ToArray())
    if ($tail.Count -gt 20) { $tail = $tail[($tail.Count - 20)..($tail.Count - 1)] }
    return (Complete-AitLibChildRun -Label $Label -Name $name -ErrBefore $errBefore -AbortBefore $abortBefore `
        -Threw $false -Exception "" -ReasonLines $tail -AbortAsWarning ([bool]$AbortAsWarning))
}

# ---------------------------------------------------------------------------
# Logging init
# ---------------------------------------------------------------------------
# Sets $script:scriptName, $script:logDir, $script:logFile; resets
# $script:errors, $script:warnings. Creates log directory. The run summary file
# ($env:AITOOLS_SUMMARY_FILE) is untouched (reference/logging.md 8.6).
# Usage: Initialize-Logging "setup-foo"
# Log rotation (reference/logging.md §4): size-based, 5 MB x 5 backups.
# Fail-safe -- a broken rotate must never break the operation it records (§5).
#
# Options (reference/logging.md sections 3, 5, 7 and 8.2). Set once, after
# Initialize-Logging; default off; script-scoped, so never passed to a child.
# Parity: AITLIB_OPT_* in aitools-lib.sh.
#   $script:AitLibOptJsonl = $true         Log (and LogOk/LogWarn/LogError and the
#                                          Write-Ait* helpers) also writes each line
#                                          to deploy.jsonl (Write-JsonlRecord): the
#                                          installers' option
#   $script:AitLibOptConsoleStderr = $true console lines go to stderr, and recording
#                                          is off: the helpers log and count but
#                                          write no run summary record (a
#                                          library-style tool, logging.md 7: the
#                                          profile resolver)
#   $script:AitLibOptColorAuto = $true     warn/error console lines are coloured only
#                                          when the console stream in use is not
#                                          redirected ([Console]::IsOutputRedirected /
#                                          IsErrorRedirected)
# LogWarn records WARN|<script>|TEXT and LogError ERROR|<script>|TEXT|, as the
# Write-Ait* helpers record theirs (logging.md 8.2).
if ($null -eq (Get-Variable -Name AitLibOptJsonl -Scope Script -ErrorAction SilentlyContinue)) { $script:AitLibOptJsonl = $false }
if ($null -eq (Get-Variable -Name AitLibOptConsoleStderr -Scope Script -ErrorAction SilentlyContinue)) { $script:AitLibOptConsoleStderr = $false }
if ($null -eq (Get-Variable -Name AitLibOptColorAuto -Scope Script -ErrorAction SilentlyContinue)) { $script:AitLibOptColorAuto = $false }
$script:LogMaxBytes = 5242880   # 5 MB
$script:LogBackupCount = 5
function Rotate-Log {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return }
    $item = Get-Item $Path -ErrorAction SilentlyContinue
    if (-not $item -or $item.Length -lt $script:LogMaxBytes) { return }
    $n = $script:LogBackupCount
    Remove-Item "$Path.$n" -Force -ErrorAction SilentlyContinue
    for ($i = $n; $i -gt 1; $i--) {
        $prev = $i - 1
        Move-Item "$Path.$prev" "$Path.$i" -Force -ErrorAction SilentlyContinue
    }
    Move-Item $Path "$Path.1" -Force -ErrorAction SilentlyContinue
}

function Initialize-Logging {
    param([Parameter(Mandatory)][string]$Name)
    $script:scriptName = $Name
    # Unified cross-platform log dir (reference/logging.md §1): ~/.aitools/logs
    # on all platforms. Honors an explicit AITOOLS_LOG_DIR override (e.g. tests).
    if ($env:AITOOLS_LOG_DIR) {
        $script:logDir = $env:AITOOLS_LOG_DIR
    } else {
        $script:logDir = Join-Path $HOME ".aitools" "logs"
    }
    $script:logFile = Join-Path $script:logDir "deploy.log"
    if (-not (Test-Path $script:logDir)) {
        # Fail-safe (logging.md section 5): a log directory that cannot be
        # created leaves every log write failing, and each failed write is
        # swallowed (Add-AitLibLogText); the run goes on with its console output
        try { New-Item -ItemType Directory -Path $script:logDir -Force -ErrorAction Stop | Out-Null } catch { $null = $_ }
    }
    Rotate-Log $script:logFile
    $script:errors = 0
    $script:warnings = 0
    Write-AitoolsEnvironmentLog
}

# Record the resolved platform/environment (file-only detail line); warn when an
# AITOOLS_ENVIRONMENT override was invalid or not possible on this platform.
function Write-AitoolsEnvironmentLog {
    LogDetail "platform=$($script:AitoolsPlatform) environment=$($script:AitoolsEnvironment) (AITOOLS_ENVIRONMENT='$($script:AitoolsEnvironmentRequested)' CLAUDE_CODE_REMOTE='$env:CLAUDE_CODE_REMOTE' CURSOR_AGENT_SOCKET='$env:CURSOR_AGENT_SOCKET' type='$env:CLAUDE_CODE_REMOTE_ENVIRONMENT_TYPE')"
    if ($script:AitoolsEnvironmentRequested -and $script:AitoolsEnvironmentRequested -cne $script:AitoolsEnvironment) {
        LogWarn "AITOOLS_ENVIRONMENT='$($script:AitoolsEnvironmentRequested)' ignored (valid: local; claude-code-web, cursor-cloud on Linux only) -- environment is $($script:AitoolsEnvironment)"
    }
}

# ---------------------------------------------------------------------------
# Standard logging (console + log file, with [level] tag)
# ---------------------------------------------------------------------------
# Add-AitLibLogText TEXT -- append TEXT and a newline to the log file ($logFile).
# Fail-safe (reference/logging.md section 5: "A failed log write is swallowed
# (the only sanctioned silent-suppression in the harness), because a broken log
# must not break the operation it records"): a log another process holds locked,
# an unwritable or missing one, or no log file set never throws -- not even under
# $ErrorActionPreference = "Stop" or inside a caller's try -- and the caller's
# console line is still printed. Parity: _aitlib_log_append.
function Add-AitLibLogText([string]$Text) {
    try {
        $resolvedLog = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($logFile)
        [IO.File]::AppendAllText($resolvedLog, "$Text`n", [System.Text.UTF8Encoding]::new($false))
    } catch {
        $null = $_  # swallowed by design (logging.md section 5)
    }
}

function Log($msg, $level = "info") {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    $line = "[$ts] [$scriptName] [$level] $msg"
    Add-AitLibLogText $line
    $colour = switch ($level) { "error" { "Red" } "warn" { "Yellow" } default { "" } }
    if ($script:AitLibOptConsoleStderr) {
        # Library-style tool (logging.md 7): the console line goes to stderr
        if ($colour -and -not ($script:AitLibOptColorAuto -and [Console]::IsErrorRedirected)) {
            $code = if ($colour -eq "Red") { "31" } else { "33" }
            [Console]::Error.WriteLine("$([char]27)[${code}m$line$([char]27)[0m")
        } else {
            [Console]::Error.WriteLine($line)
        }
    } elseif ($colour -and -not ($script:AitLibOptColorAuto -and [Console]::IsOutputRedirected)) {
        Write-Host $line -ForegroundColor $colour
    } else {
        Write-Host $line
    }
    # Inside a relay the outermost relay mirrors this line (Test-AitLibRelayed)
    if ($script:AitLibOptJsonl -and -not (Test-AitLibRelayed)) { Write-JsonlRecord $ts $scriptName $level $msg }
}
function LogOk($msg)    { Log $msg "ok" }
# LogError / LogWarn: logged, counted and recorded (ERROR|<script>|TEXT| /
# WARN|<script>|TEXT; logging.md 8.2). Parity: log_error / log_warn.
function LogError($msg) {
    Log $msg "error"; $script:errors++
    Write-AitLibRecord "ERROR" $script:scriptName "$msg" ""
}
function LogWarn($msg)  {
    Log $msg "warn"; $script:warnings++
    Write-AitLibRecord "WARN" $script:scriptName "$msg"
}
function LogDetail($msg) {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Add-AitLibLogText "[$ts] [$scriptName] [detail] $msg"
}

# Write-AitLibUnrecordedError TEXT -- the non-recording path (logging.md 8.2):
# logged at error level and counted, never recorded. Only the abort path
# (Invoke-ManagedAbort) and the relay (a failed child it does not record, 8.3)
# use it.
function Write-AitLibUnrecordedError($msg) {
    Log $msg "error"; $script:errors++
}

# Write-AitLibUnrecordedWarn TEXT -- the same for a warning: the relay's
# -AbortAsWarning abort that the child already recorded (logged, counted, not
# recorded again). Used only by the relay. Parity: _aitlib_warn_norecord.
function Write-AitLibUnrecordedWarn($msg) {
    Log $msg "warn"; $script:warnings++
}

# ---------------------------------------------------------------------------
# Run summary records (reference/logging.md 8.4). One writer for every helper.
#   Write-AitLibRecord KIND NAME FIELD...  append "KIND|NAME|FIELD|..." to
#     $env:AITOOLS_SUMMARY_FILE. CR and LF in every field become a space; "|"
#     becomes "/" in every field except an ACTION's instruction. Outside a run
#     (no AITOOLS_SUMMARY_FILE), or with the stderr console option (a
#     library-style tool records nothing, logging.md 7), nothing is written.
#     Fail-safe (8.3): a record that cannot be written is ignored; the reason
#     is one detail line.
# Parity: _aitlib_record in aitools-lib.sh.
# ---------------------------------------------------------------------------
function ConvertTo-AitLibRecordField([string]$Value, [switch]$KeepBar) {
    $v = "$Value" -replace "`r|`n", " "
    if (-not $KeepBar) { $v = $v -replace '\|', '/' }
    return $v
}
function Write-AitLibRecord {
    param([string]$Kind, [string]$Name, [Parameter(ValueFromRemainingArguments)][string[]]$Fields)
    if (-not $env:AITOOLS_SUMMARY_FILE -or $script:AitLibOptConsoleStderr) { return }
    $parts = [System.Collections.Generic.List[string]]::new()
    $parts.Add($Kind)
    if ($Kind -ceq "ACTION") {
        $parts.Add("")
        $parts.Add((ConvertTo-AitLibRecordField (@($Fields) -join "|") -KeepBar))
    } else {
        $parts.Add((ConvertTo-AitLibRecordField $Name))
        foreach ($f in @($Fields)) { $parts.Add((ConvertTo-AitLibRecordField $f)) }
    }
    try {
        $sf = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:AITOOLS_SUMMARY_FILE)
        [IO.File]::AppendAllText($sf, (($parts -join "|") + "`n"), [System.Text.UTF8Encoding]::new($false))
    } catch {
        LogDetail "run summary record not written ($($_.Exception.Message -replace '\s*\r?\n\s*', ' ')): $($parts -join '|')"
    }
}

# ---------------------------------------------------------------------------
# Warning and error helpers (reference/logging.md 8.2; when to use which:
# .claude/rules/script-standards.md "Required logging helpers"). One call logs,
# counts and records once. An empty TOOL is the script name. Parity:
# write_warn, write_action, write_error in aitools-lib.sh.
#   Write-AitWarn TOOL TEXT          [warn] TEXT; warnings +1; WARN|TOOL|TEXT
#   Write-AitAction TOOL TEXT ACTION as Write-AitWarn, plus ACTION||ACTION (an
#                                    identical ACTION already in the run summary is
#                                    logged at detail and not written again)
#   Write-AitError TOOL WHAT REASON  [error] WHAT: REASON (WHAT alone when REASON is
#                                    empty); errors +1; ERROR|TOOL|WHAT|REASON
# ---------------------------------------------------------------------------
function Write-AitWarn([string]$Tool, [string]$Text) {
    if (-not $Tool) { $Tool = $script:scriptName }
    Log $Text "warn"; $script:warnings++
    Write-AitLibRecord "WARN" $Tool $Text
}
function Write-AitAction([string]$Tool, [string]$Text, [string]$Action) {
    Write-AitWarn $Tool $Text
    Write-AitLibActionOnce $Action
}
function Write-AitError([string]$Tool, [string]$What, [string]$Reason) {
    if (-not $Tool) { $Tool = $script:scriptName }
    $msg = if ($Reason) { "${What}: $Reason" } else { $What }
    Log $msg "error"; $script:errors++
    Write-AitLibRecord "ERROR" $Tool $What $Reason
}

# ---------------------------------------------------------------------------
# Get-AitErrorReason -Output OUT -ExitCode N [-ErrorRecord ER] -- one reason
# line for a failed command (reference/logging.md 8.3 "Every error has a
# reason"), the first that applies:
#   1. a known build-failure signature (Diagnose-BuildFailure): "<NAME>: <REMEDY>"
#   2. the exception message of -ErrorRecord (of the exception it wraps when a
#      .NET method threw: not 'Exception calling "X" with "N" argument(s): ...')
#   3. the first output line that is not a warning line with an error marker:
#      a word that ends in "error:"
#      ("error:", "Error:", "ERROR:", "SyntaxError:", "Write-Error:"; the word may
#      hold letters, digits, - and _) or "fatal:", any case, at the start of the
#      line or after whitespace; "E: " at the start of the line; "syntax error"
#      anywhere, any case
#   4. the last non-empty output line that is not a warning line
#   5. "exit N" when the output has a warning line (every non-empty line is one)
#   6. "no output (exit N)"
# Before matching, CR, ANSI CSI sequences and a leading "[ts] [script] [level] "
# prefix (the level in any case) are removed from each line; the reason
# returned is trimmed, and a line of only whitespace counts as empty. A warning
# line is one whose prefix has the level warn ("[ts] [script] [warn] "), decided
# after CR and ANSI are removed and before the prefix is removed (RFI 5899-31:
# rules 3 and 4 never take a warning line as the reason). OUTPUT (a string, or
# the items of a captured stream: strings, ErrorRecords, objects) is logged as
# detail lines ("output: <line>", CR and ANSI removed, the prefix kept, empty
# lines skipped: the same lines as bash); the caller does not log it again.
# Writes nothing to the output stream but the reason. Parity: error_reason in
# aitools-lib.sh.
# ---------------------------------------------------------------------------
function ConvertTo-AitLibReasonLine([string]$Line) {
    $l = $Line -replace "`r", ''
    $l = $l -replace "$([char]27)\[[0-?]*[ -/]*[@-~]", ''
    return ($l -creplace '^\[[^\]]*\] \[[^\]]*\] \[[A-Za-z]+\] ', '')
}
function Test-AitLibReasonWarnLine([string]$Line) {
    $l = $Line -replace "`r", ''
    $l = $l -replace "$([char]27)\[[0-?]*[ -/]*[@-~]", ''
    return ($l -cmatch '^\[[^\]]*\] \[[^\]]*\] \[warn\] ')
}
function Get-AitErrorReason {
    param(
        [AllowNull()][object]$Output,
        [int]$ExitCode = 0,
        [System.Management.Automation.ErrorRecord]$ErrorRecord = $null
    )
    $items = @(if ($null -ne $Output) { $Output })
    $text = (@($items | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
    }) -join "`n")
    $lines = @($text -split "`n")
    if ($text) {
        # Empty lines (after CR and ANSI are removed) are not logged, as in bash
        foreach ($l in $lines) {
            $r = ($l -replace "`r", '') -replace "$([char]27)\[[0-?]*[ -/]*[@-~]", ''
            if ($r.Trim()) { LogDetail "output: $r" }
        }
    }
    $clean = @($lines | ForEach-Object { ConvertTo-AitLibReasonLine $_ })
    $warn = @($lines | ForEach-Object { Test-AitLibReasonWarnLine $_ })
    $joined = $clean -join "`n"
    if ($joined.Trim()) {
        $sig = Diagnose-BuildFailure -Output $joined
        if ($sig) { return "$($sig.Name): $($sig.Remedy)" }
    }
    if ($ErrorRecord) {
        # A .NET method that throws reaches PowerShell wrapped in a
        # MethodInvocationException ('Exception calling "X" with "N" argument(s):
        # "..."'): the reason is the message of the exception it wraps
        $ex = $ErrorRecord.Exception
        while ($ex -and $ex.InnerException -and ($ex -is [System.Management.Automation.MethodInvocationException] -or
                $ex -is [System.Reflection.TargetInvocationException])) {
            $ex = $ex.InnerException
        }
        $m = if ($ex) { ("$($ex.Message)" -replace '\s*\r?\n\s*', ' ').Trim() } else { "" }
        if ($m) { return $m }
    }
    $markers = @(
        '(?<![^\s])[A-Za-z0-9_-]*(?i:error):'
        '(?<![^\s])(?i:fatal):'
        '^E: '
        '(?i)syntax error'
    )
    for ($i = 0; $i -lt $clean.Count; $i++) {
        if ($warn[$i]) { continue }
        foreach ($re in $markers) {
            if ($clean[$i] -cmatch $re) { return $clean[$i].Trim() }
        }
    }
    for ($i = $clean.Count - 1; $i -ge 0; $i--) {
        if ($warn[$i]) { continue }
        if ($clean[$i].Trim()) { return $clean[$i].Trim() }
    }
    if ($warn -contains $true) { return "exit $ExitCode" }
    return "no output (exit $ExitCode)"
}

# ---------------------------------------------------------------------------
# Agentic AI invocation -- generalized wrapper for claude/agent CLI
# ---------------------------------------------------------------------------
# Purpose: Standardized AI CLI invocation with speed/permission tiers,
#   validation callbacks, automatic retry, and telemetry logging.
# Inputs: Prompt (pipeline), Speed, Permissions, ValidateFn, MaxRetries
# Expected output: AI-generated text string, or $null on failure.
# Validation: Caller-provided ValidateFn (function name); receives output as
#   positional arg, must return $true/$false and set $script:AIRejectReason.
# Known limitations: Agent CLI has no --model flag; speed is hint-only via
#   prompt prefix. Retry prepends rejection reason but may not fix structural
#   issues (e.g., model always wrapping in code fences).
# Telemetry ("AI invocation: ..." lines) is file-only, through Write-AiLog.

# File-only AI telemetry (parity: _ai_log in aitools-lib.sh). The same line as
# Log ("[ts] [script] [level] msg", same log file), but nothing on the console:
# Invoke-AI's lines never print into the AI-merge spinner row (Start-AiSpinner),
# and its caller's console output stays its own. Counts no error or warning --
# callers decide whether an Invoke-AI failure counts.
function Write-AiLog([string]$Msg, [string]$Level = "info") {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Add-AitLibLogText "[$ts] [$scriptName] [$Level] $Msg"
}

$script:AIRejectReason = ""

function Invoke-AI {
    param(
        [Parameter(Mandatory, ValueFromPipeline)][string]$Prompt,
        [ValidateSet("fast","balanced","quality")][string]$Speed = "balanced",
        [ValidateSet("none","readonly","full","dangerous")][string]$Permissions = "none",
        [string]$ValidateFn = "",
        [int]$MaxRetries = 0
    )

    $script:AIRejectReason = ""

    # Detect backend
    # Get-Command exempt: command-existence check with explicit fallback chain
    $cliCmd = $null
    if (Get-Command claude -ErrorAction SilentlyContinue) {
        $cliCmd = "claude"
    } elseif (Get-Command agent -ErrorAction SilentlyContinue) {
        $cliCmd = "agent"
    }

    if (-not $cliCmd) {
        $script:AIRejectReason = "No AI CLI available (claude or agent)"
        Write-AiLog "AI invocation: no CLI available (claude or agent)" "error"
        return $null
    }

    # Build CLI flags
    $flags = @()

    if ($cliCmd -eq "claude") {
        $flags += "-p", "--no-session-persistence"
        # Speed mapping (claude CLI: explicit model + effort)
        switch ($Speed) {
            "fast"     { $flags += "--model", "haiku", "--effort", "low" }
            "balanced" { $flags += "--model", "sonnet" }
            "quality"  { $flags += "--model", "opus", "--effort", "high" }
        }
        # Permission mapping
        switch ($Permissions) {
            "none"      { $flags += "--allowedTools", "" }
            "readonly"  { $flags += "--allowedTools", "Read Glob Grep" }
            "full"      { } # default -- no restriction
            "dangerous" { $flags += "--dangerously-skip-permissions" }
        }
        # System prompt hints for speed tiers
        switch ($Speed) {
            "fast"    { $flags += "--append-system-prompt", "Be concise and direct." }
            "quality" { $flags += "--append-system-prompt", "Take your time. Be thorough." }
        }
    } else {
        # Agent CLI -- no --model flag; speed via prompt prefix only
        $flags += "-p", "--trust"
        # Permission mapping
        switch ($Permissions) {
            "none"      { $flags += "--mode", "ask" }
            "readonly"  { $flags += "--mode", "plan" }
            "full"      { } # default
            "dangerous" { $flags += "--force" }
        }
    }

    # Speed prefix for agent CLI (no model flag available)
    $speedPrefix = ""
    if ($cliCmd -eq "agent") {
        switch ($Speed) {
            "fast"    { $speedPrefix = "Be concise and direct. Prioritize speed.`n`n" }
            "quality" { $speedPrefix = "Take your time. Be thorough and precise.`n`n" }
        }
    }

    # Retry loop
    $currentPrompt = $Prompt
    for ($attempt = 1; $attempt -le ($MaxRetries + 1); $attempt++) {
        Write-AiLog "AI invocation: speed=$Speed backend=$cliCmd attempt=$attempt"

        $fullPrompt = "${speedPrefix}${currentPrompt}"

        $output = $null
        try {
            $output = $fullPrompt | & $cliCmd @flags 2>&1
            if ($LASTEXITCODE -ne 0) { $output = $null }
        } catch {
            # CLI invocation failed (e.g., binary not found despite Get-Command)
            Write-AiLog "AI invocation error: $_" "warn"
            $output = $null
        }

        # Normalize array output to string
        if ($output -is [array]) { $output = $output -join "`n" }

        if ([string]::IsNullOrWhiteSpace($output)) {
            $script:AIRejectReason = "Empty output from $cliCmd"
            Write-AiLog "AI invocation: speed=$Speed backend=$cliCmd attempt=$attempt result=empty" "warn"
            if ($attempt -le $MaxRetries) {
                $currentPrompt = "Your previous output was empty. Try again.`n`n$Prompt"
                continue
            }
            return $null
        }

        # Validate if function provided
        if ($ValidateFn) {
            $valid = & $ValidateFn $output
            if (-not $valid) {
                if (-not $script:AIRejectReason) { $script:AIRejectReason = "Validation failed" }
                Write-AiLog "AI invocation: speed=$Speed backend=$cliCmd attempt=$attempt result=rejected reason=$($script:AIRejectReason)" "warn"
                foreach ($rejLine in ($output -split "`n")) {
                    LogDetail "ai-rejected: $rejLine"
                }
                if ($attempt -le $MaxRetries) {
                    $currentPrompt = "Your previous output was rejected: $($script:AIRejectReason). Try again.`n`n$Prompt"
                    continue
                }
                Write-AiLog "AI invocation: speed=$Speed backend=$cliCmd exhausted after $attempt attempts" "warn"
                return $null
            }
        }

        # Success
        Write-AiLog "AI invocation: speed=$Speed backend=$cliCmd attempt=$attempt result=accepted"
        return $output
    }

    return $null
}

# ---------------------------------------------------------------------------
# Write-Summary CAT TOOL TEXT -- one run summary record, written as given
# (reference/logging.md 8.4): OK|TOOL|STATUS, DETAIL|TOOL|DETAIL, or
# ACTION||INSTRUCTION (TOOL is ignored for ACTION). It never changes the
# category. Any other CAT (the retired "WARN" and "ERROR", a lower-case word, a
# typo) writes no record: a WARN or ERROR record comes only from the warning
# and error helpers (8.2: Write-AitWarn, Write-AitAction, LogWarn,
# Write-AitError, LogError). So that such a call never vanishes, it is one
# LogWarn under the script name, quoting the call: "invalid summary category
# CAT -- not recorded: TOOL: TEXT" (8.3 "What is a warning").
# check-script-compliance steps 12 and 13 fail on such a call in scripts/.
# Fail-safe and outside a run as Write-AitLibRecord. Parity: write_summary in
# aitools-lib.sh.
# ---------------------------------------------------------------------------
function Write-Summary($cat, $tool, $detail) {
    switch -CaseSensitive ("$cat") {
        "OK"     { Write-AitLibRecord "OK" "$tool" "$detail" }
        "DETAIL" { Write-AitLibRecord "DETAIL" "$tool" "$detail" }
        "ACTION" { Write-AitLibRecord "ACTION" "" "$detail" }
        default  { LogWarn "invalid summary category $cat -- not recorded: ${tool}: $detail" }
    }
}

# ---------------------------------------------------------------------------
# Environment skip (parity with write_environment_skip in aitools-lib.sh): a
# step that does not apply in this environment reports one OK row
# "n/a (<environment>)" plus the reason in the log.
# ---------------------------------------------------------------------------
function Write-EnvironmentSkip {
    param([Parameter(Mandatory)][string]$Tool, [Parameter(Mandatory)][string]$Reason)
    Log "n/a in the $($script:AitoolsEnvironment) environment: $Reason"
    Write-Summary "OK" $Tool "n/a ($($script:AitoolsEnvironment))"
}

# ---------------------------------------------------------------------------
# Backup a file before overwriting. Keeps at most $MaxBackups copies.
# A failed copy is non-fatal here (warn, return) and sets
# $script:BackupFileOk = $false; callers that must not write without a backup
# check it (Write-ManagedFiles).
# ---------------------------------------------------------------------------
$script:BackupFileOk = $true
function Backup-File {
    param([string]$FilePath, [int]$MaxBackups = 20)
    $script:BackupFileOk = $true
    # -LiteralPath throughout: with -Path a name containing [ ] is a wildcard,
    # so Test-Path is false and the file silently gets no backup.
    if (-not (Test-Path -LiteralPath $FilePath)) { return }
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHHmmssZ")
    $backupPath = "${FilePath}.bak.${ts}"
    # A failed backup is non-fatal (config-file-safety.md "Backup before overwrite"):
    # warn and let the caller proceed.
    try {
        Copy-Item -LiteralPath $FilePath -Destination $backupPath -ErrorAction Stop
    } catch {
        $script:BackupFileOk = $false
        LogWarn "Could not back up $FilePath -- proceeding without backup: $_"
        return
    }
    # Prune oldest beyond limit (match the name prefix literally, not as a wildcard)
    $fullPath = [IO.Path]::GetFullPath($FilePath)
    $parentDir = [IO.Path]::GetDirectoryName($fullPath)
    $prefix = [IO.Path]::GetFileName($fullPath) + ".bak."
    $backups = @(Get-ChildItem -LiteralPath $parentDir -File |
        Where-Object { $_.Name.StartsWith($prefix, [StringComparison]::Ordinal) } |
        Sort-Object LastWriteTime -Descending)
    if ($backups.Count -gt $MaxBackups) {
        foreach ($old in ($backups | Select-Object -Skip $MaxBackups)) {
            try { Remove-Item -LiteralPath $old.FullName -Force -ErrorAction Stop }
            catch { LogWarn "Could not prune old backup $($old.FullName)" }
        }
    }
    Log "Backed up $FilePath"
}

# ---------------------------------------------------------------------------
# Back up a directory before modifying managed files: copy DirPath to
# DirPath.bak.<UTC> (DirPath.bak.<UTC>-<n> when that name is taken) and keep
# the newest $MaxBackups copies. Result variables (reset on every call):
#   $script:BackupDirOk      $true only when the copy exists after the copy
#   $script:BackupDirPath    the copy's path when BackupDirOk, else ""
#   $script:BackupDirReason  why not, when $false: "no directory", "no
#                            top-level *.md", "cannot list", "copy failed"
# Skip rule (kept: its callers, the setup-user-claude and setup-user-cursor
# rules fan-outs, back up only a directory that holds a top-level *.md file):
# no top-level regular *.md file (the extension compared case-insensitively,
# as the .sh: X.MD counts) -> no copy, a detail log line, reason "no top-level
# *.md". A failed copy is non-fatal (warn, return; config-file-safety.md
# "Backup before overwrite"): callers that must not write without a backup
# check BackupDirOk. A half-made copy is removed (or, when that fails, renamed
# to <dir>.bak.incomplete.<UTC>, which the prune never matches). A symlink
# inside the directory is copied as its content (Copy-DirectoryTree; the .sh's
# cp -R copies it as a link). Old backups are matched by
# literal name (the base name + ".bak." + the UTC stamp, optional "-<n>"),
# never a wildcard, so names with [ ] * ? work and another directory's backups
# are never pruned. Parity: backup_dir in aitools-lib.sh.
# ---------------------------------------------------------------------------
$script:BackupDirOk = $false
$script:BackupDirPath = ""
$script:BackupDirReason = ""

# Copy-DirectoryTree Source Dest: copy a directory tree with .NET calls. A
# symlink inside it is copied as its content (a file link as a file, a
# directory link as a directory), as Copy-Item -Recurse did: no Windows
# symlink privilege needed. A dangling link, or more than 64 levels (a link
# loop), throws. Not Copy-Item -Recurse: with a source name holding [ ] * ? and
# a sibling that the name matches as a wildcard, it creates Dest but copies
# nothing into it (pwsh 7.6, macOS). Throws on the first failure. Both paths
# absolute. (The .sh uses cp -R, which copies a link as a link.)
function Copy-DirectoryTree([string]$Source, [string]$Dest, [int]$Depth = 0) {
    if ($Depth -gt 64) { throw "more than 64 directory levels under $Source (a symlink loop?)" }
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    [System.IO.Directory]::CreateDirectory($Dest) | Out-Null
    foreach ($e in [System.IO.DirectoryInfo]::new($Source).GetFileSystemInfos()) {
        $to = [System.IO.Path]::Combine($Dest, $e.Name)
        $isDir = $e -is [System.IO.DirectoryInfo]
        if ($e.Attributes -band $reparse) {
            $final = $e.ResolveLinkTarget($true)
            if ($null -eq $final -or -not $final.Exists) { throw "dangling symlink $($e.FullName)" }
            $isDir = $final -is [System.IO.DirectoryInfo]
        }
        if ($isDir) {
            Copy-DirectoryTree -Source $e.FullName -Dest $to -Depth ($Depth + 1)
        } else {
            [System.IO.File]::Copy($e.FullName, $to, $false)
        }
    }
}

# Remove-IncompleteBackup Dest Full Ts: remove a half-made backup copy (ReadOnly
# attributes cleared first); when it cannot be removed, rename it to
# <Full>.bak.incomplete.<Ts>[-n], a name the prune never matches. Logged either
# way. Parity: _backup_dir_discard in aitools-lib.sh.
function Remove-IncompleteBackup([string]$Dest, [string]$Full, [string]$Ts) {
    if (-not [System.IO.Directory]::Exists($Dest)) { return }
    $ro = [System.IO.FileAttributes]::ReadOnly
    try {
        foreach ($i in [System.IO.DirectoryInfo]::new($Dest).EnumerateFileSystemInfos("*", [System.IO.SearchOption]::AllDirectories)) {
            if ($i.Attributes -band $ro) { $i.Attributes = $i.Attributes -band (-bnot $ro) }
        }
        [System.IO.Directory]::Delete($Dest, $true)
        if ([System.IO.Directory]::Exists($Dest)) { throw "still present after the delete" }
        Log "Removed the incomplete backup copy $Dest"
        return
    } catch {
        LogDetail "Backup-Dir: cannot remove the incomplete backup copy ${Dest}: $_"
    }
    $alt = "${Full}.bak.incomplete.${Ts}"
    $n = 0
    while ([System.IO.Directory]::Exists($alt) -or [System.IO.File]::Exists($alt)) { $n++; $alt = "${Full}.bak.incomplete.${Ts}-$n" }
    try {
        [System.IO.Directory]::Move($Dest, $alt)
        LogWarn "Could not remove the incomplete backup copy -- renamed it to $alt"
    } catch {
        LogWarn "Could not remove or rename the incomplete backup copy ${Dest}: $_"
    }
}

function Backup-Dir {
    param([string]$DirPath, [int]$MaxBackups = 5)
    $script:BackupDirOk = $false; $script:BackupDirPath = ""; $script:BackupDirReason = ""
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    $dir = if ($DirPath.Length -gt 1) { $DirPath.TrimEnd('/', '\') } else { $DirPath }
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) {
        $script:BackupDirReason = "no directory"
        LogDetail "Backup-Dir: ${DirPath}: not backed up (no directory)"
        return
    }
    # .NET resolves relative paths against the process directory: resolve first
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($dir)
    try {
        $mdCount = @([System.IO.DirectoryInfo]::new($full).GetFiles() | Where-Object {
            $_.Name.EndsWith(".md", [StringComparison]::OrdinalIgnoreCase) -and -not ($_.Attributes -band $reparse)
        }).Count
    } catch {
        $script:BackupDirReason = "cannot list"
        LogWarn "Could not back up $dir -- cannot list ${full}: $_"
        return
    }
    if ($mdCount -eq 0) {
        $script:BackupDirReason = "no top-level *.md"
        LogDetail "Backup-Dir: ${dir}: not backed up (no top-level *.md file)"
        return
    }
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHHmmssZ")
    $dest = "${full}.bak.${ts}"
    $n = 0
    while (Test-Path -LiteralPath $dest) { $n++; $dest = "${full}.bak.${ts}-$n" }
    try {
        Copy-DirectoryTree -Source $full -Dest $dest
    } catch {
        $script:BackupDirReason = "copy failed"
        LogWarn "Could not back up $dir -- proceeding without backup: $_"
        Remove-IncompleteBackup -Dest $dest -Full $full -Ts $ts
        return
    }
    if (-not [System.IO.Directory]::Exists($dest)) {
        $script:BackupDirReason = "copy failed"
        LogWarn "Could not back up $dir -- proceeding without backup (no copy at $dest)"
        return
    }
    $script:BackupDirOk = $true
    $script:BackupDirPath = $dest
    $parent = [IO.Path]::GetDirectoryName($full)
    $pattern = '\A' + [regex]::Escape([IO.Path]::GetFileName($full)) + '\.bak\.[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{6}Z(?:-[0-9]+)?\z'
    try {
        [string[]]$names = @([System.IO.DirectoryInfo]::new($parent).GetDirectories() | Where-Object {
            $_.Name -cmatch $pattern -and -not ($_.Attributes -band $reparse)
        } | ForEach-Object { $_.Name })
    } catch {
        LogWarn "Could not prune old backups of $dir -- cannot list ${parent}: $_"
        [string[]]$names = @()
    }
    # Newest first by name (the UTC stamp sorts by time), ordinal as perl's cmp
    [Array]::Sort($names, [StringComparer]::Ordinal)
    [Array]::Reverse($names)
    # .NET calls, not Join-Path / Remove-Item -LiteralPath -Recurse: on Linux
    # pwsh, removing "r[1]*?.bak.<stamp>" deleted a different sibling (CI run
    # 40445716292); Directory.Delete has no wildcard semantics and removes a
    # symlink inside the tree without following it
    for ($i = $MaxBackups; $i -lt $names.Count; $i++) {
        $old = [System.IO.Path]::Combine($parent, $names[$i])
        try {
            [System.IO.Directory]::Delete($old, $true)
            if ([System.IO.Directory]::Exists($old)) { throw "still present after the delete" }
            Log "Pruned old backup: $old"
        } catch {
            LogWarn "Could not prune old backup ${old}: $_"
        }
    }
    Log "Backed up $dir ($mdCount managed files)"
}

# ---------------------------------------------------------------------------
# Managed-file helpers for Deploy-ManagedFile, Review-JsonFields and the
# review prompts below. SOURCE is the source of truth; there is no deploy
# state (see the "Review choices" block above Prompt-DiffReview).
# ---------------------------------------------------------------------------

# [x]abort: log, then exit 2 (a bare exit 2 means user abort; commander
# decision 2026-10-21, D-TS13 reversed: no marker file). One helper for every
# review prompt. The line is logged and counted, not recorded (the
# non-recording path, logging.md 8.2): the relay that ran this script records
# the abort once (8.3 "A user abort"). Parity: _managed_abort in aitools-lib.sh.
function Invoke-ManagedAbort {
    Write-AitLibUnrecordedError "Aborted by user"
    exit 2
}

# Deploy state (~/.aitools/deploy-state/) is no longer used. Files from older
# versions are left on disk; say so once per script run (detail level).
$script:ManagedStateNoted = $false
function Write-ManagedStateNotice {
    if ($script:ManagedStateNoted) { return }
    $script:ManagedStateNoted = $true
    $homeDir = if ($IsWindows) { $env:USERPROFILE } else { $HOME }
    $stateDir = Join-Path (Join-Path $homeDir ".aitools") "deploy-state"
    if (Test-Path -LiteralPath $stateDir) {
        LogDetail "deploy state is no longer used (SOURCE is the source of truth); $stateDir left on disk"
    }
}

# ---------------------------------------------------------------------------
# Invoke-DotprofileCommitPush -File FILE -Message MESSAGE -- commit FILE, and
# only FILE, in the dotprofile and push it (N-Q2: dotprofile writes are
# committed and pushed automatically). Parity: dotprofile_commit_push in
# aitools-lib.sh.
#   -File     absolute path of a file this run wrote
#   -Message  commit message
#   -Tool     the record name of its warnings ("" = dotprofile)
# "In the dotprofile" is decided by git, not by the path string: FILE's git top
# level equals the dotprofile's git top level. The dotprofile is
# $script:AitLibUserRepoPath when the caller already ran Resolve-UserRepoPath
# (set, even to ""); otherwise the resolver is asked here, quietly (no ERROR
# row: a resolver failure means "not the dotprofile"; it overwrites
# $script:AitLibProfileOut / AitLibProfileRc).
# Pathspec commit (git add -- FILE, then git commit -m MESSAGE -- FILE), so other
# staged or unstaged changes in the dotprofile are never included. The push
# never prompts (GIT_TERMINAL_PROMPT=0; ssh BatchMode unless GIT_SSH_COMMAND is
# set); credential helpers still work. git's output goes to deploy.log (detail).
# Sets $script:AitLibDotprofilePush (never empty after the call):
#   committed-pushed  committed and pushed (LogOk)
#   unchanged         FILE matches HEAD: nothing committed, no push, no warning
#   commit-failed     Write-AitAction -Tool, ACTION "commit and push <file> in
#                     <dotprofile>" (git's output: detail lines)
#   push-failed       committed, not pushed: Write-AitAction -Tool, ACTION "git
#                     pull --rebase, then git push in <dotprofile>" (remote has
#                     newer commits) or "run git push in <dotprofile>" (any other
#                     failure)
#   not-dotprofile    FILE is not in the dotprofile, or there is none: nothing done
# A failed commit or push's warning text carries "(exit N: <reason>)", the reason
# from Get-AitErrorReason over git's output (reference/logging.md 8.3), as bash.
# Writes nothing to the output stream (it is called inside Deploy-ManagedFile,
# whose output is its result): a failed commit or push is a warning, the
# caller's own outcome (e.g. "accept & adopt") is unchanged and the run continues.
# ---------------------------------------------------------------------------
function Invoke-DotprofileCommitPush {
    param([string]$File, [string]$Message, [string]$Tool = "")
    $script:AitLibDotprofilePush = "not-dotprofile"
    # The record name of the warnings below (lead decision: fallback dotprofile)
    $dpTool = if ($Tool) { $Tool } else { "dotprofile" }
    $dir = Split-Path -Parent $File
    $base = Split-Path -Leaf $File
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        # Get-Command exempt: command-existence check; this branch is the fallback
        LogDetail "dotprofile commit: git not found -- $File not committed"
        return
    }
    $dp = ""
    $known = Get-Variable -Name AitLibUserRepoPath -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $known) {
        # Variable present = the caller ran Resolve-UserRepoPath ($null result checked above)
        $dp = [string]$known.Value
    } elseif ((Invoke-AitLibProfile @("user-repo-path")) -and $script:AitLibProfileRc -eq 0) {
        $dp = Get-AitLibProfileTag "path"
    }
    if (-not $dp -or -not (Test-Path -LiteralPath $dp -PathType Container) -or -not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) {
        LogDetail "dotprofile commit: $File -- no dotprofile resolved or no such directory; nothing committed"
        return
    }
    # 2>$null: outside a git repo rev-parse fails; $LASTEXITCODE and the empty result are checked below.
    $top = (& git -C $dir rev-parse --show-toplevel 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { $top = "" }
    $dpTop = (& git -C $dp rev-parse --show-toplevel 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { $dpTop = "" }   # same: empty checked below
    if (-not $dpTop) {
        $dpFull = [IO.Path]::GetFullPath($dp).TrimEnd('/', '\')
        $fileFull = [IO.Path]::GetFullPath($File)
        if ($fileFull.StartsWith($dpFull + [IO.Path]::DirectorySeparatorChar) -or $fileFull.StartsWith($dpFull + '/')) {
            $script:AitLibDotprofilePush = "commit-failed"
            Write-AitAction $dpTool "dotprofile $dp is not a git repository -- $base written but not committed" "commit and push $base in $dp"
        } else {
            LogDetail "dotprofile commit: $dp is not a git repository; $File is outside it"
        }
        return
    }
    if (-not $top -or $top -cne $dpTop) {
        LogDetail "dotprofile commit: $File is not in the dotprofile ($dp) -- not committed"
        return
    }
    $prefix = (& git -C $dir rev-parse --show-prefix 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { $prefix = "" }   # "" = file at the repo root (valid)
    $rel = "$prefix$base"
    $out = (& git -C $dir add -- $base 2>&1 | Out-String).Trim()
    $rc = $LASTEXITCODE
    if ($rc -eq 0) {
        $null = & git -C $dir diff --cached --quiet -- $base
        $drc = $LASTEXITCODE
        if ($drc -eq 0) {
            $script:AitLibDotprofilePush = "unchanged"
            LogDetail "dotprofile commit: $rel unchanged in $dp -- nothing to commit or push"
            return
        }
        # drc 1 = a staged change to commit; >1 = diff error: the commit reports a real problem
        $out = (& git -C $dir commit -m $Message -- $base 2>&1 | Out-String).Trim()
        $rc = $LASTEXITCODE
    }
    if ($rc -ne 0) {
        $script:AitLibDotprofilePush = "commit-failed"
        # Get-AitErrorReason logs git's output as detail lines (reference/logging.md 8.2)
        $why = Get-AitErrorReason -Output $out -ExitCode $rc
        Write-AitAction $dpTool "dotprofile commit failed (exit ${rc}: $why) -- commit and push $rel in $dp by hand" "commit and push $rel in $dp"
        return
    }
    if ($out) { LogDetail "git commit in ${dp}: $out" }
    $prevPrompt = $env:GIT_TERMINAL_PROMPT
    $prevSsh = $env:GIT_SSH_COMMAND
    try {
        $env:GIT_TERMINAL_PROMPT = "0"
        if (-not $env:GIT_SSH_COMMAND) { $env:GIT_SSH_COMMAND = "ssh -o BatchMode=yes" }
        $out = (& git -C $dir push 2>&1 | Out-String).Trim()
        $rc = $LASTEXITCODE
    } finally {
        $env:GIT_TERMINAL_PROMPT = $prevPrompt
        $env:GIT_SSH_COMMAND = $prevSsh
    }
    if ($rc -ne 0) {
        $script:AitLibDotprofilePush = "push-failed"
        # Get-AitErrorReason logs git's output as detail lines (reference/logging.md 8.2)
        $why = Get-AitErrorReason -Output $out -ExitCode $rc
        if ($out -match 'rejected|non-fast-forward|fetch first') {
            Write-AitAction $dpTool "dotprofile push rejected (exit ${rc}: $why): the remote has newer commits -- run git pull --rebase, then git push in $dp" "git pull --rebase, then git push in $dp"
        } else {
            Write-AitAction $dpTool "dotprofile push failed (exit ${rc}: $why) -- run git push in $dp" "run git push in $dp"
        }
        return
    }
    if ($out) { LogDetail "git push in ${dp}: $out" }
    $script:AitLibDotprofilePush = "committed-pushed"
    LogOk "dotprofile: $rel committed and pushed ($Message)"
}

# After adopt or merge: an adopt target in the dotprofile is committed and
# pushed (Invoke-DotprofileCommitPush, N-Q2). Any other adopt target (the
# aitools repo) stays a working-tree change: say that its repo has an
# uncommitted change to review (it is reviewed at commit, D-DEL5). Parity:
# _managed_adopt_notice.
function Write-ManagedAdoptNotice {
    param([string]$Target, [string]$Tool = "")
    Invoke-DotprofileCommitPush -File $Target -Message "Adopt $(Split-Path -Leaf $Target) from the deployed copy" -Tool $Tool
    if ($script:AitLibDotprofilePush -ne "not-dotprofile") { return }
    $dir = Split-Path -Parent $Target
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return }
    # 2>$null: outside a git repo there is nothing to commit ($LASTEXITCODE and the result are checked).
    $top = & git -C $dir rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -eq 0 -and $top) {
        Log "Uncommitted change in ${top}: $(Split-Path -Leaf $Target) -- review and commit it (cd $top && git diff)"
    }
}

# ---------------------------------------------------------------------------
# Write LOCAL and/or the adopt target as one step (parity: _managed_write).
#   -LocalPath ("" = LOCAL not written) / -LocalContent
#   -AdoptPath ("" = adopt target not written) / -AdoptContent
# Content is written as UTF-8 (no BOM) with exactly one trailing newline.
# Before anything is written, each existing file is snapshotted (for restore)
# and backed up (Backup-File: rotated .bak.<ts>); a failed backup fails the
# step with nothing written. After writing, each file is validated: non-empty,
# and for a name ending in .json: valid JSON (node) that has every top-level
# key in -LocalRequiredKeys / -AdoptRequiredKeys (JSON arrays; "" = none). On
# any failure every file this call touched is restored from its snapshot (a
# file that did not exist is removed), $script:ManagedWriteError is set, and
# $false is returned. The caller logs the error with LogError.
# ---------------------------------------------------------------------------
$script:ManagedWriteError = ""
$script:ManagedJsonCheck = @'
// node check.js FILE REQUIRED_KEYS_FILE (argv[1] is this script's own path)
const fs = require('fs');
let v;
try { v = JSON.parse(fs.readFileSync(process.argv[2], 'utf8')); }
catch (e) { console.error('not valid JSON: ' + e.message); process.exit(1); }
const req = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'));
const isObj = v !== null && typeof v === 'object' && !Array.isArray(v);
const miss = isObj ? req.filter(k => !Object.prototype.hasOwnProperty.call(v, k)) : req;
if (miss.length) { console.error('missing required keys: ' + miss.join(', ')); process.exit(1); }
'@
function Write-ManagedFiles {
    param(
        [string]$LocalPath = "",
        [string]$LocalContent = "",
        [string]$AdoptPath = "",
        [string]$AdoptContent = "",
        [string]$LocalRequiredKeys = "",
        [string]$AdoptRequiredKeys = ""
    )
    $script:ManagedWriteError = ""
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($pair in @(@{ P = $LocalPath; C = $LocalContent; R = $LocalRequiredKeys },
                        @{ P = $AdoptPath; C = $AdoptContent; R = $AdoptRequiredKeys })) {
        if (-not $pair.P) { continue }
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($pair.P)
        $entries.Add([PSCustomObject]@{
            Path     = $resolved
            Content  = $pair.C
            Required = $(if ($pair.R) { $pair.R } else { "[]" })
            Existed  = (Test-Path -LiteralPath $resolved -PathType Leaf)
            Snapshot = $null
        })
    }

    $snapDir = Join-Path ([IO.Path]::GetTempPath()) ("aitools-mf-" + [guid]::NewGuid().ToString("N"))
    try {
        New-Item -ItemType Directory -Path $snapDir -Force -ErrorAction Stop | Out-Null
    } catch {
        $script:ManagedWriteError = "could not create a restore snapshot directory -- nothing written: $_"
        return $false
    }

    $n = 0
    foreach ($e in $entries) {
        $n++
        if (-not $e.Existed) { continue }
        $e.Snapshot = Join-Path $snapDir "s$n"
        try {
            Copy-Item -LiteralPath $e.Path -Destination $e.Snapshot -ErrorAction Stop
        } catch {
            $script:ManagedWriteError = "could not snapshot $($e.Path) for restore -- nothing written: $_"
            Remove-Item -LiteralPath $snapDir -Recurse -Force -ErrorAction SilentlyContinue
            # ErrorAction exempt: temp snapshot cleanup; the failure is already reported
            return $false
        }
        Backup-File -FilePath $e.Path
        if (-not $script:BackupFileOk) {
            $script:ManagedWriteError = "backup of $($e.Path) failed -- nothing written"
            Remove-Item -LiteralPath $snapDir -Recurse -Force -ErrorAction SilentlyContinue
            # ErrorAction exempt: temp snapshot cleanup; the failure is already reported
            return $false
        }
    }

    $ok = $true
    foreach ($e in $entries) {
        try {
            $dir = Split-Path -Parent $e.Path
            if ($dir -and -not (Test-Path -LiteralPath $dir)) {
                New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
            }
            [IO.File]::WriteAllText($e.Path, "$($e.Content)`n", [System.Text.UTF8Encoding]::new($false))
        } catch {
            # The message of the exception WriteAllText threw, not its
            # 'Exception calling "WriteAllText" ...' wrapper (as bash, without
            # its "<script>: line N: " prefix)
            $script:ManagedWriteError = "write failed for $($e.Path): $(Get-AitErrorReason -ErrorRecord $_)"
            $ok = $false
            break
        }
        # FileInfo.Length (Get-Item) returns 0 for NTFS symbolic links on Windows;
        # measure target bytes via ReadAllBytes so live symlinks validate accurately.
        if (([IO.File]::ReadAllBytes($e.Path)).Length -eq 0) {
            $script:ManagedWriteError = "validation failed: $($e.Path) is empty after the write"
            $ok = $false
            break
        }
        if ($e.Path -like '*.json') {
            # Script and required keys go through files, not arguments (native
            # argument quoting differs across PowerShell versions on Windows).
            $checkJs = Join-Path $snapDir "check.js"
            $reqFile = Join-Path $snapDir "req.json"
            try {
                [IO.File]::WriteAllText($checkJs, $script:ManagedJsonCheck, [System.Text.UTF8Encoding]::new($false))
                [IO.File]::WriteAllText($reqFile, $e.Required, [System.Text.UTF8Encoding]::new($false))
            } catch {
                $script:ManagedWriteError = "validation failed: could not prepare the JSON check for $($e.Path): $_"
                $ok = $false
                break
            }
            $nodeOut = & node $checkJs $e.Path $reqFile 2>&1
            if ($LASTEXITCODE -ne 0) {
                $script:ManagedWriteError = "validation failed: $($e.Path): $nodeOut"
                $ok = $false
                break
            }
        }
    }

    if (-not $ok) {
        foreach ($e in $entries) {
            if ($e.Snapshot) {
                # Restore only what changed (a write refused at open changed nothing).
                $same = $false
                try {
                    $same = ([IO.File]::ReadAllText($e.Path) -ceq [IO.File]::ReadAllText($e.Snapshot))
                } catch {
                    LogDetail "Restore compare failed for $($e.Path) -- restoring: $_"
                    $same = $false
                }
                if (-not $same) {
                    try {
                        Copy-Item -LiteralPath $e.Snapshot -Destination $e.Path -Force -ErrorAction Stop
                        Log "Restored $($e.Path)"
                    } catch {
                        LogError "Restore failed for $($e.Path) -- its backup is next to it (.bak.*): $_"
                    }
                }
            } elseif (-not $e.Existed -and (Test-Path -LiteralPath $e.Path)) {
                try {
                    Remove-Item -LiteralPath $e.Path -Force -ErrorAction Stop
                    Log "Removed partial $($e.Path)"
                } catch {
                    LogError "Could not remove partial $($e.Path): $_"
                }
            }
        }
    }
    Remove-Item -LiteralPath $snapDir -Recurse -Force -ErrorAction SilentlyContinue
    # ErrorAction exempt: temp snapshot cleanup; nothing depends on it
    return $ok
}

# ---------------------------------------------------------------------------
# Merge file description lookup
# ---------------------------------------------------------------------------
# Purpose: Returns a human-readable description of a managed file for AI merge
#   prompts, providing context about the file's role in the config system.
function Get-MergeFileDescription {
    param([string]$FilePath)
    $name = Split-Path $FilePath -Leaf
    switch -Wildcard ($name) {
        "CLAUDE.md" { return "User-scope CLAUDE.md -- personal preferences and instructions for Claude Code" }
        "*.md"      { return "Configuration rule: $name" }
        "*.json"    { return "JSON config: $name" }
        default     { return "Managed file: $name" }
    }
}

# ---------------------------------------------------------------------------
# AI merge prompt builder (initial merge)
# ---------------------------------------------------------------------------
# Purpose: Builds a structured merge prompt following the Role/Context/Task/
#   Constraints/Format pattern for merging managed configuration files.
# Inputs: FilePath, SourceContent, LocalContent, DiffOutput
# Expected output: Complete prompt string suitable for Invoke-AI.
# Validation: Test-AiMergeOutput (5 checks: conversational, fences,
#   refusal, truncation, header preservation)
# Known limitations: Very large files may hit model context limits. Files with
#   no markdown headers rely on Check 4 (length) for rewrite detection.
function Get-AiMergePrompt {
    param(
        [string]$FilePath,
        [string]$SourceContent,
        [string]$LocalContent,
        [string]$DiffOutput
    )
    $fileDesc = Get-MergeFileDescription $FilePath
    return @"
You are merging a managed configuration file during automated deployment.

## What you are merging
$fileDesc

## Where changes come from
SOURCE: The canonical template, synced across machines -- the updated version being deployed
LOCAL: The user's current file on this machine, with their customizations

## What is happening
Updated configuration is being deployed. Source has changed and needs to be
incorporated without losing local customizations.

## Differences (unified diff: local vs source)
$DiffOutput

## Full local file (start from this)
<LOCAL>
$LocalContent
</LOCAL>

## Rules
1. Start with LOCAL as your base -- preserve all user customizations
2. Apply ONLY the changes shown in the diff
3. If a change conflicts with a local customization (contradicts its intent), keep local
4. If a change adds new content not in LOCAL, add it in the appropriate location
5. If a change updates content the user hasn't customized, apply it
6. CRITICAL: Do NOT wrap your output in markdown code fences (``````). Output raw file content ONLY
7. No commentary, no explanation, no preamble -- just the merged file content
"@
}

# ---------------------------------------------------------------------------
# AI merge prompt builder (refinement)
# ---------------------------------------------------------------------------
# Purpose: Builds a refinement prompt for iterating on a previous merge result
#   based on user feedback.
# Inputs: SourceContent, LocalContent, CurrentMerge, Feedback
# Validation: Same as initial merge (Test-AiMergeOutput).
function Get-AiMergeRefinePrompt {
    param(
        [string]$SourceContent,
        [string]$LocalContent,
        [string]$CurrentMerge,
        [string]$Feedback
    )
    return @"
You are refining a merged configuration file based on user feedback.

## Context
A previous merge produced CURRENT_MERGE from SOURCE + LOCAL. The user wants changes.

## SOURCE (original template)
<SOURCE>
$SourceContent
</SOURCE>

## LOCAL (original user file)
<LOCAL>
$LocalContent
</LOCAL>

## CURRENT MERGE (previous result)
<CURRENT_MERGE>
$CurrentMerge
</CURRENT_MERGE>

## User Feedback
$Feedback

## Rules
- Apply the user's feedback to CURRENT_MERGE
- Keep all content from CURRENT_MERGE not affected by the feedback
- Output the revised merged file content ONLY -- no preamble, no explanation, no markdown fences
"@
}

# Merge validation wrapper for Invoke-AI -- captures source/local context
# via script-level variables set by Invoke-AiMerge before calling Invoke-AI.
$script:_mergeValidateSource = ""
$script:_mergeValidateLocal = ""
function _MergeValidateWrapper {
    param([string]$Output)
    $result = Test-AiMergeOutput -Output $Output -SourceContent $script:_mergeValidateSource -LocalContent $script:_mergeValidateLocal
    $script:AIRejectReason = $script:MergeRejectReason
    return $result
}

$script:MergeRejectReason = ""

# ---------------------------------------------------------------------------
# Validate AI merge output before accepting it.
# Returns $true if valid, $false if invalid. Sets $script:MergeRejectReason.
# ---------------------------------------------------------------------------
function Test-AiMergeOutput {
    param(
        [string]$Output,
        [string]$SourceContent,
        [string]$LocalContent
    )
    $script:MergeRejectReason = ""

    # Check 1: conversational patterns (first non-empty line)
    $firstLine = ($Output -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
    if ($firstLine -and $firstLine -match '(?i)^(I |Here|Sure|Certainly|Let me)') {
        $truncated = $firstLine.Substring(0, [Math]::Min(60, $firstLine.Length))
        $script:MergeRejectReason = "AI responded conversationally instead of producing merged content"
        return $false
    }

    # Check 2: markdown code fences
    if ($Output -match '(?m)^```') {
        $script:MergeRejectReason = "AI wrapped output in code fences -- need raw content"
        return $false
    }

    # Check 3: conversational refusal patterns (not bare keywords -- content may
    # legitimately contain "permission", "access", etc.)
    if ($Output -match '(?i)(I don''t have permission|I cannot access|I''m not authorized|I need (your )?approval|permission denied|access denied|I''m unable to|I can''t (read|write|access|open|modify))') {
        $script:MergeRejectReason = "AI indicated it couldn't perform the merge"
        return $false
    }

    # Check 4: minimum length (output >= 50% of shorter input when shorter > 40 chars)
    $outLen = $Output.Length
    $minInputLen = [Math]::Min($SourceContent.Length, $LocalContent.Length)
    $threshold = [Math]::Floor($minInputLen / 2)
    if ($minInputLen -gt 40 -and $outLen -lt $threshold) {
        $script:MergeRejectReason = "Output too short ($outLen chars, expected ${threshold}+) -- likely truncated"
        return $false
    }

    # Check 5: header preservation -- deduplicated headers from source+local must
    # be >=60% preserved in output. Files with 0 headers pass (Check 4 handles truncation).
    $allHeaders = @()
    foreach ($line in (($SourceContent + "`n" + $LocalContent) -split "`n")) {
        if ($line -match '^#{1,6} ') { $allHeaders += $line }
    }
    $combinedHeaders = @($allHeaders | Sort-Object -Unique)
    $total = $combinedHeaders.Count
    if ($total -gt 0) {
        $preserved = 0
        foreach ($header in $combinedHeaders) {
            if ($Output.Contains($header)) { $preserved++ }
        }
        $threshold = [Math]::Ceiling($total * 60 / 100)
        if ($threshold -lt 1) { $threshold = 1 }
        if ($preserved -lt $threshold) {
            $script:MergeRejectReason = "Rewrote too much ($preserved/$total section headers preserved, need 60%+)"
            return $false
        }
    }

    return $true
}

# ---------------------------------------------------------------------------
# Spinner for AI operations (visual progress indicator).
# Parity: _start_spinner / _stop_spinner in aitools-lib.sh -- same frame
# "`r  <c> <msg>", chars / - \ |, 200 ms period, and the stop clears the line
# with "`r  `e[K". One difference: bash writes /dev/tty, so it draws even when
# stdout is redirected; here the frames reach the console through stdout, like
# the rest of Invoke-AiMerge, and the spinner is a no-op when stdout is
# redirected or the session is not interactive (no frames in a pipe, a log or
# CI output).
# In-process: the loop runs in a second runspace on its own thread
# ([powershell]::Create() + BeginInvoke), so [Console]::Write reaches this
# process's console. Not Start-Job: a job is a separate pwsh process with no
# console and a redirected stdout, so nothing it writes is ever shown.
# Start-AiSpinner stops a running spinner first (one at a time). Stop-AiSpinner
# is synchronous: it signals the loop, waits for it to end (2 s cap, then
# PowerShell.Stop()), disposes the runspace, and only then clears the line, so
# no spinner thread outlives it. With no spinner running it writes nothing
# (bash _stop_spinner clears the line anyway).
# ---------------------------------------------------------------------------
$script:_aiSpinner = $null

function Start-AiSpinner {
    param([string]$Message = "working...")
    Stop-AiSpinner
    if ([Console]::IsOutputRedirected -or -not [Environment]::UserInteractive) { return }
    $stop = $null; $ps = $null
    try {
        $stop = [System.Threading.ManualResetEventSlim]::new($false)
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($msg, $stop)
            $chars = '/-\|'
            $i = 0
            do {
                [Console]::Write("`r  $($chars[$i % 4]) $msg")
                $i++
            } while (-not $stop.Wait(200))
        }).AddArgument($Message).AddArgument($stop)
        $script:_aiSpinner = @{ PS = $ps; Stop = $stop; Handle = $ps.BeginInvoke() }
    } catch {
        # The spinner is cosmetic: the AI call goes on without it
        LogDetail "AI spinner not started: $($_.Exception.Message)"
        if ($ps) { $ps.Dispose() }
        if ($stop) { $stop.Dispose() }
        $script:_aiSpinner = $null
    }
}

function Stop-AiSpinner {
    $s = $script:_aiSpinner
    if (-not $s) { return }
    $script:_aiSpinner = $null
    try {
        $s.Stop.Set()
        if (-not $s.Handle.AsyncWaitHandle.WaitOne(2000)) {
            LogDetail "AI spinner did not stop within 2 s -- stopping its runspace"
            $s.PS.Stop()
        }
        $null = $s.PS.EndInvoke($s.Handle)
    } catch {
        LogDetail "AI spinner stop: $($_.Exception.Message)"
    } finally {
        if ($s.PS.Runspace) { $s.PS.Runspace.Dispose() }
        $s.PS.Dispose()
        $s.Stop.Dispose()
    }
    [Console]::Write("`r  `e[K")  # clear spinner line
}

# ---------------------------------------------------------------------------
# Console input mode helper (Windows only).
# The input mode belongs to the console, not to a process: a child run in this
# console (Git Bash / MSYS, node CLIs) can leave it raw (ENABLE_LINE_INPUT and
# ENABLE_ECHO_INPUT off, e.g. 0x2E8 or 0x208), and the next
# [Console]::ReadLine() then returns only when the NEXT key arrives, echoes
# nothing, and that key leaks into the following prompt.
# One Add-Type type, AitConsoleInput, serves Read-ConsoleChoice (cooked line
# input for the one read, the previous mode put back afterwards) and
# Save-ConsoleInputMode / Restore-ConsoleInputMode (around a child run in this
# console, e.g. build-deploy in scripts/aitools.ps1). The type is compiled
# lazily, at most once per process, and only when stdin is a Windows console
# (Initialize-AitConsoleInput); off Windows and with redirected stdin nothing is
# compiled and nothing changes. Typeahead is not flushed: keys typed before a
# prompt are read by it, as with read_tty_choice in aitools-lib.sh.
# ---------------------------------------------------------------------------
$script:AitConsoleInputError = ""
function Initialize-AitConsoleInput {
    # $true when stdin is a Windows console and the type is loaded.
    if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) { return $false }
    if ([Console]::IsInputRedirected) { return $false }
    if ('AitConsoleInput' -as [type]) { return $true }
    # A failed compile is not retried: one detail line, then every caller falls back
    if ($script:AitConsoleInputError) { return $false }
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AitConsoleInput {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetConsoleMode(IntPtr h, uint m);
    const uint ProcessedInput = 0x1, LineInput = 0x2, EchoInput = 0x4, VirtualTerminalInput = 0x200;
    // Win32 error of the last EnterCooked (0 = the cooked mode was set).
    public static int LastError;
    // Input mode of STD_INPUT_HANDLE (-10), or -1 when stdin is not a console.
    public static long Get() { uint m; return GetConsoleMode(GetStdHandle(-10), out m) ? (long)m : -1; }
    // 0 on success, else the Win32 error code.
    public static int Set(long m) {
        if (m < 0 || m > 0xFFFFFFFFL) return 87;
        return SetConsoleMode(GetStdHandle(-10), (uint)m) ? 0 : Marshal.GetLastWin32Error();
    }
    // Cooked line input for one read: PROCESSED | LINE | ECHO on,
    // VIRTUAL_TERMINAL_INPUT off. Returns the previous mode (put it back with
    // Set), or -1 when stdin is not a console. LastError is set either way.
    public static long EnterCooked() {
        IntPtr h = GetStdHandle(-10); uint m;
        if (!GetConsoleMode(h, out m)) { LastError = Marshal.GetLastWin32Error(); return -1; }
        LastError = SetConsoleMode(h, (m | ProcessedInput | LineInput | EchoInput) & ~VirtualTerminalInput) ? 0 : Marshal.GetLastWin32Error();
        return m;
    }
}
'@
    } catch {
        $script:AitConsoleInputError = $_.Exception.Message
        if (-not $script:AitConsoleInputError) { $script:AitConsoleInputError = "Add-Type failed" }
        LogDetail "console input helper unavailable: $($script:AitConsoleInputError)"
        return $false
    }
    return $true
}

# Save-ConsoleInputMode -- read the mode before running a child in this console.
# Returns [pscustomobject]@{ Mode; Reason } (Mode -1 = not guarded; Reason
# "console", "not Windows", "not a console" or "unavailable: <message>").
function Save-ConsoleInputMode {
    if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
        return [pscustomobject]@{ Mode = [long]-1; Reason = "not Windows" }
    }
    if ([Console]::IsInputRedirected) {
        return [pscustomobject]@{ Mode = [long]-1; Reason = "not a console" }
    }
    if (-not (Initialize-AitConsoleInput)) {
        return [pscustomobject]@{ Mode = [long]-1; Reason = "unavailable: $($script:AitConsoleInputError)" }
    }
    $mode = [AitConsoleInput]::Get()
    if ($mode -lt 0) { return [pscustomobject]@{ Mode = [long]-1; Reason = "not a console" } }
    return [pscustomobject]@{ Mode = [long]$mode; Reason = "console" }
}

# Restore-ConsoleInputMode SAVED LABEL -- put back the mode Save-ConsoleInputMode
# read and log (detail) any difference. Returns "restored", "unchanged",
# "restore failed", or the reason nothing was saved ("not saved", "not Windows",
# "not a console", "unavailable: ...").
function Restore-ConsoleInputMode {
    param($Saved, [string]$Label)
    if ($null -eq $Saved -or $Saved.Mode -lt 0) {
        $why = if ($null -eq $Saved) { "not saved" } else { $Saved.Reason }
        LogDetail "console input mode around ${Label}: not guarded ($why)"
        return $why
    }
    $now = [AitConsoleInput]::Get()
    if ($now -eq $Saved.Mode) {
        LogDetail ("console input mode 0x{0:X} unchanged after {1}" -f $now, $Label)
        return "unchanged"
    }
    $nowText = if ($now -lt 0) { "unreadable" } else { "0x{0:X}" -f $now }
    $rc = [AitConsoleInput]::Set($Saved.Mode)
    if ($rc -eq 0) {
        LogDetail ("console input mode {0} after {1}, restored 0x{2:X}" -f $nowText, $Label, $Saved.Mode)
        return "restored"
    }
    LogWarn ("Could not restore the console input mode after {0} ({1}, wanted 0x{2:X}, Win32 error {3}) -- review menus may not echo; open a new terminal if a menu does not react" -f $Label, $nowText, $Saved.Mode, $rc)
    return "restore failed"
}

# ---------------------------------------------------------------------------
# Prompt helpers (parity with aitools-lib.sh read_tty_choice / the /dev/tty check).
# Test-InteractiveConsole: one non-interactive test for every prompt -- a
# redirected stdin or a non-interactive session never prompts.
# Read-ConsoleChoice: [Console]::ReadLine() returns $null at EOF, and the
# callers' .ToLower() then threw. This logs and returns "", and sets
# $script:ReadConsoleEof = $true ($false after any other read), so a typed empty
# line and EOF can be told apart: Read-MenuChoice takes its EOF default only at
# EOF and asks again otherwise. On a Windows console the one read runs in cooked
# line mode (echo on, see the console input mode helper above) and the previous
# mode is put back afterwards; read_tty_choice needs no such step (Git Bash
# keeps its own terminal state, so a raw Windows console does not affect it).
# ---------------------------------------------------------------------------
function Test-InteractiveConsole {
    return ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected)
}

function Read-ConsoleChoice {
    param([string]$DefaultDesc)
    $script:ReadConsoleEof = $false
    $saved = [long]-1
    if (Initialize-AitConsoleInput) {
        $saved = [AitConsoleInput]::EnterCooked()
        if ([AitConsoleInput]::LastError -ne 0) {
            LogDetail ("console input mode: cooked mode not set at prompt (mode {0}, Win32 error {1})" -f $saved, [AitConsoleInput]::LastError)
        } elseif ($saved -ge 0 -and ($saved -band 0x6) -ne 0x6) {
            LogDetail ("console input mode 0x{0:X} at prompt (line input or echo off) -- read in cooked mode" -f $saved)
        }
    }
    try {
        $line = [Console]::ReadLine()
    } finally {
        if ($saved -ge 0) {
            $rc = [AitConsoleInput]::Set($saved)
            if ($rc -ne 0) { LogDetail ("console input mode 0x{0:X} not restored after prompt (Win32 error {1})" -f $saved, $rc) }
        }
    }
    if ($null -eq $line) {
        $script:ReadConsoleEof = $true
        [Console]::WriteLine("")
        LogWarn "No input at prompt (EOF) -- defaulting to $DefaultDesc"
        return ""
    }
    return $line
}

# ---------------------------------------------------------------------------
# Read-MenuChoice: choice-menu read. Usage:
#   $c = Read-MenuChoice -Valid @("o","a","s","x") -Default "o" -DefaultDesc "overwrite" `
#        -Context "review CLAUDE.md" -Prompt "  choice [o/a/s/x]: "
# -Valid: the accepted answers, lowercase. -Default: the answer taken only at
# EOF (one of -Valid). -DefaultDesc: what the default does (Read-ConsoleChoice's
# EOF warning). -Context: a short label for the log. -Prompt: printed before
# every read; the caller prints the menu.
# Reads through Read-ConsoleChoice, trims surrounding whitespace and lowercases.
# Returns an offered answer. Anything else -- an empty line, a word, a letter
# not offered -- prints "  please type one of a/b/c" and asks again (commander,
# 2026-11-13: "no default or other characters should re-ask"). EOF returns
# -Default. Every answer is logged at detail (deploy.log only). Writes nothing
# to the pipeline except the answer.
# EOF detection: Read-ConsoleChoice returns "" both at EOF and for a typed empty
# line. $script:ReadConsoleEof = $true after the read marks EOF (set by
# Read-ConsoleChoice); as a fallback for an older Read-ConsoleChoice, an empty
# answer with $script:warnings raised during the read is also EOF (its EOF
# branch calls LogWarn). 50 unrecognised
# answers in a row are treated as EOF, so a closed input that is not detected
# cannot loop forever.
# Spec: .claude/rules/interactive-menus.md "Answers";
# reference/managed-file-deployment.md "Menus". Parity: read_menu_choice in
# aitools-lib.sh.
# ---------------------------------------------------------------------------
$script:ReadConsoleEof = $false
function Read-MenuChoice {
    param(
        [string[]]$Valid,
        [string]$Default,
        [string]$DefaultDesc,
        [string]$Context,
        [string]$Prompt
    )
    $hint = $Valid -join "/"
    $tries = 0
    while ($true) {
        [Console]::Write($Prompt)
        $script:ReadConsoleEof = $false
        $w0 = [int]$script:warnings
        $raw = Read-ConsoleChoice $DefaultDesc
        if ($null -eq $raw) { $raw = "" }
        if ($script:ReadConsoleEof -or ($raw -eq "" -and [int]$script:warnings -gt $w0)) {
            LogDetail "menu answer (${Context}): EOF -> $Default"
            return $Default
        }
        $ans = $raw.Trim().ToLowerInvariant()
        if ($Valid -ccontains $ans) {
            LogDetail "menu answer (${Context}): `"$raw`" -> $ans"
            return $ans
        }
        LogDetail "menu answer (${Context}): `"$raw`" -> not one of $hint, asked again"
        $tries++
        if ($tries -ge 50) {
            LogWarn "No valid answer after 50 tries at $Context -- treating input as ended, defaulting to $DefaultDesc"
            return $Default
        }
        [Console]::WriteLine("  please type one of $hint")
    }
}

# ---------------------------------------------------------------------------
# Agentic merge via Invoke-AI with refinement loop ([m]erge & adopt).
# Uses structured prompts from Get-AiMergePrompt / Get-AiMergeRefinePrompt.
# Parity: _invoke_ai_merge in aitools-lib.sh. Returns:
#   "merge"  -- [y]es: $script:MergedContent holds the accepted merge
#   "menu"   -- [n]o: the preview was rejected; Prompt-DiffReview shows its
#               menu again (nothing written)
#   "failed" -- the AI merge produced no valid output; $script:ManagedMergeError
#               holds the reason (Deploy-ManagedFile logs it; nothing written)
# ---------------------------------------------------------------------------
$script:ManagedMergeError = ""
function Invoke-AiMerge {
    param(
        [string]$FilePath,
        [string]$SourceContent,
        [string]$LocalContent,
        [string]$DiffOutput = ""
    )

    $script:ManagedMergeError = ""

    # Detect backend for transparency display
    # Get-Command exempt: command-existence check with explicit fallback
    $aiBackend = "unknown"
    if (Get-Command claude -ErrorAction SilentlyContinue) {
        $aiBackend = "claude"
    } elseif (Get-Command agent -ErrorAction SilentlyContinue) {
        $aiBackend = "agent"
    }
    $displayName = Split-Path -Leaf $FilePath
    [Console]::WriteLine("  >> AI merge: $aiBackend (balanced) -- merging $displayName...")

    # Set validation context for _MergeValidateWrapper
    $script:_mergeValidateSource = $SourceContent
    $script:_mergeValidateLocal = $LocalContent

    $currentMerge = ""
    $iteration = 0

    while ($true) {
        $iteration++

        if (-not $currentMerge) {
            $promptText = Get-AiMergePrompt -FilePath $FilePath -SourceContent $SourceContent `
                -LocalContent $LocalContent -DiffOutput $DiffOutput
        } else {
            [Console]::Write("  refinement feedback: ")
            $feedback = Read-ConsoleChoice "no feedback"
            $promptText = Get-AiMergeRefinePrompt -SourceContent $SourceContent `
                -LocalContent $LocalContent -CurrentMerge $currentMerge -Feedback $feedback
        }

        Start-AiSpinner "merging $displayName (attempt $iteration)..."
        # finally: Ctrl+C or an error thrown inside Invoke-AI (e.g. a failed log
        # write) must not leave the spinner drawing over what runs next
        try {
            $merged = $promptText | Invoke-AI -Speed "balanced" -Permissions "none" `
                -ValidateFn "_MergeValidateWrapper" -MaxRetries 1
        } finally {
            Stop-AiSpinner
        }

        # Defense-in-depth: strip leading/trailing code fences if AI ignored instructions
        if ($merged) {
            $merged = $merged -replace '(?s)\A```[^\n]*\n', '' -replace '\n```\s*\z', ''
        }

        if (-not $merged) {
            $reason = if ($script:AIRejectReason) { $script:AIRejectReason } else { "unknown error" }
            $script:ManagedMergeError = "AI merge failed (iteration $iteration): $reason"
            [Console]::WriteLine("  >> $($script:ManagedMergeError) -- nothing written")
            return "failed"
        }

        # Show merge preview
        [Console]::WriteLine("")
        [Console]::WriteLine("  --- merged result preview (first 30 lines) ---")
        $mergedLines = $merged -split "`n"
        $previewCount = [Math]::Min(30, $mergedLines.Count)
        for ($i = 0; $i -lt $previewCount; $i++) {
            [Console]::WriteLine("  | $($mergedLines[$i])")
        }
        if ($mergedLines.Count -gt 30) {
            [Console]::WriteLine("  | ... ($($mergedLines.Count - 30) more lines)")
        }
        [Console]::WriteLine("")
        # Only y, r or n count; anything else asks again; EOF = n (reject)
        $accept = Read-MenuChoice -Valid @("y", "r", "n") -Default "n" `
            -DefaultDesc "reject the merge (back to the review menu)" `
            -Context "merge preview $displayName" -Prompt "  [y]es accept / [r]efine / [n]o reject: "
        switch ($accept) {
            "y" {
                $script:MergedContent = $merged
                [Console]::WriteLine("  >> merged: AI-merged content accepted (iteration $iteration)")
                return "merge"
            }
            "r" {
                $currentMerge = $merged
                [Console]::WriteLine("  >> refining merge (iteration $iteration)...")
                # continue loop
            }
            default {
                # n (Read-MenuChoice returns only y, r or n)
                [Console]::WriteLine("  >> merge rejected -- back to the review menu")
                return "menu"
            }
        }
    }
}

# ---------------------------------------------------------------------------
# Review choices -- what each one does. Applies to Prompt-DiffReview,
# Deploy-ManagedFile and Review-JsonFields below (bash twins:
# prompt_diff_review, deploy_managed_file, review_json_fields). Spec:
# reference/managed-file-deployment.md. Model and AI merge rules:
# .claude/rules/agentic-standards.md "Managed-file review choices and merge".
#
# Terms:
#   SOURCE       the content being deployed (repo or dotprofile); the source
#                of truth
#   LOCAL        the deployed file on disk
#   ADOPT TARGET the repo file SOURCE comes from (-AdoptPath). The caller
#                passes its path; this library writes it. "" = no adopt
#                target: adopt and merge are not offered.
# There is no ancestor and no deploy state: the only comparison is SOURCE
# against LOCAL (trailing newlines normalized, case-sensitive).
#
# No menu is shown when:
#   LOCAL missing                       -> SOURCE written, "created"
#   LOCAL == SOURCE                     -> nothing written, "verified"
#   no console, EOF, or AITOOLS_FORCE   -> SOURCE written (backup), "updated"
#   a read-only copy (-NoReview)        -> SOURCE written (backup), "updated";
#                                          JSON too (whole file, no field review)
#
# Text files (DestPath not ending in .json), one review per file:
#   [o]verwrite      -> SOURCE written to LOCAL (backup kept); "updated"
#   [a]ccept & adopt -> LOCAL kept; LOCAL copied to the adopt target now;
#                       "accept & adopt"
#   [m]erge & adopt  -> AI merge (Invoke-AiMerge: Invoke-AI balanced/none,
#                       validated, previewed; [y]es / [r]efine / [n]o). [y]:
#                       the merge is written to LOCAL and to the adopt target
#                       now; "accept & adopt". [n]: back to this menu. No valid
#                       merge output: nothing written; "failed".
#   [s]kip           -> nothing written; "skipped"; reviewed again next run
#   [x]abort         -> LogError, exit 2: ends this script
# After adopt or merge, SOURCE, LOCAL and the adopt target agree, so the next
# run verifies the file and asks nothing. A caller whose adopt target is not a
# plain copy of LOCAL (CLAUDE.md: machine footer stripped, profile tokens
# restored) passes -AdoptFilter; the adopt target gets the filtered content.
#
# JSON files (DestPath ending in .json; Review-JsonFields): node compares
# SOURCE and LOCAL field by field (key path; a whole array is one field). Each
# differing field is one Prompt-JsonFieldReview: [o]verwrite (SOURCE value to
# LOCAL, or remove from LOCAL when only in LOCAL), [a]dopt (LOCAL value to
# the adopt target), [s]kip, [x]abort. No merge. For a field only in LOCAL:
# interactive offers [o/a/s/x] (or [o/s/x] without an adopt target) with safe
# EOF default s (skip); -Force removes it so LOCAL converges to SOURCE;
# non-interactive without -Force keeps it. Key order is preserved in both
# files. One result per
# file, by precedence: failed > accept & adopt > skipped > updated > verified.
#
# Failure: every file a step writes (LOCAL, and the adopt target for adopt or
# merge) is snapshotted and backed up first (a failed backup of an existing
# file fails the step: nothing written) and validated after (non-empty; JSON
# parses and keeps SOURCE's top-level keys, except keys the review chose to
# leave absent). If a write, the merge or a validation fails, the files are
# restored, the reason is logged (LogError), the result is "failed" (the
# caller records it; Write-DeployTrackerSummary writes an ERROR row) and the
# run continues with the next file. After adopt or merge, an adopt target in
# the dotprofile is committed (that file only) and pushed
# (Invoke-DotprofileCommitPush, N-Q2; a failed commit or push is a warning +
# ACTION, the result stays "accept & adopt"). Any other adopt target (the
# aitools repo) is not committed: the library logs that its repo has an
# uncommitted change to review and ship.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Review diff shown by Prompt-DiffReview: LOCAL -> SOURCE, unified format.
# "-" lines are only on this machine, "+" lines only in the repo, so the diff
# reads as what [o]verwrite changes here. The hunks come from
# `git diff --no-index` (the same engine and options as _review_diff in
# aitools-lib.sh, so PS1 and bash print identical hunks); its own headers are
# replaced by:
#   --- this machine  <LOCAL path>
#   +++ repo          <SOURCE path, or "source (embedded)" when there is none>
# Spec: reference/managed-file-deployment.md "Diff Mechanism Detail".
# git's output is read as UTF-8 straight from the process stream (never
# through the PowerShell pipeline; see .claude/rules/interactive-menus.md
# "Encoding").
#
# Params: -LocalContent, -SourceContent, -LocalLabel (header), -SourceLabel
# (header; "" -> "source (embedded)").
# Sets $script:ReviewDiffLines (plain text, no colour; empty when git reports
# no line difference) and returns $true. Returns $false when the diff cannot
# be produced, with the reason in $script:ReviewDiffError; the caller logs it.
# ---------------------------------------------------------------------------
$script:ReviewDiffLines = @()
$script:ReviewDiffError = ""
function Get-ReviewDiff {
    param(
        [string]$LocalContent,
        [string]$SourceContent,
        [string]$LocalLabel,
        [string]$SourceLabel = ""
    )
    $script:ReviewDiffLines = @()
    $script:ReviewDiffError = ""
    if (-not $SourceLabel) { $SourceLabel = "source (embedded)" }

    $utf8 = [Text.UTF8Encoding]::new($false)
    $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ("aitools-diff-" + [guid]::NewGuid().ToString("N"))
    $raw = ""
    try {
        New-Item -ItemType Directory -Path $tmpDir -ErrorAction Stop | Out-Null
        $localFile = Join-Path $tmpDir "local"
        $sourceFile = Join-Path $tmpDir "source"
        # Same bytes as the bash twin: trailing newlines normalized to one LF.
        [IO.File]::WriteAllText($localFile, (($LocalContent -replace '[\r\n]+$', '') + "`n"), $utf8)
        [IO.File]::WriteAllText($sourceFile, (($SourceContent -replace '[\r\n]+$', '') + "`n"), $utf8)

        $psi = [Diagnostics.ProcessStartInfo]::new("git")
        # Pinned so user git config cannot change the hunks (GIT_DIFF_OPTS would
        # override -U3); --text keeps content with a NUL byte a text diff.
        foreach ($a in @("-c", "core.quotePath=false", "-c", "diff.suppressBlankEmpty=false",
                "-c", "diff.interHunkContext=0", "diff", "--no-index", "--no-color",
                "--no-ext-diff", "--no-textconv", "--text", "--diff-algorithm=myers",
                "--indent-heuristic", "-U3", "--", $localFile, $sourceFile)) {
            $psi.ArgumentList.Add($a)
        }
        $null = $psi.Environment.Remove("GIT_DIFF_OPTS")
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = $utf8
        $psi.StandardErrorEncoding = $utf8
        $proc = [Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $raw = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        $err = $errTask.Result
        # git diff exits 1 when the files differ (expected) and >1 on error.
        if ($proc.ExitCode -gt 1) {
            # Silent failure: the 8.3 form of an empty output, "no output (exit N)"
            $script:ReviewDiffError = if ($err -and $err.Trim()) { "git diff failed (exit $($proc.ExitCode)): $($err.Trim())" } else { "git diff failed: no output (exit $($proc.ExitCode))" }
            return $false
        }
    } catch {
        $script:ReviewDiffError = "git diff failed: $_"
        return $false
    } finally {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: temp directory cleanup; nothing depends on it
    }

    # Drop git's own header lines (everything before the first hunk).
    $lines = @($raw -split "`n")
    if ($lines.Count -gt 0 -and $lines[-1] -eq "") { $lines = @($lines | Select-Object -SkipLast 1) }
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].StartsWith("@@ ")) { $start = $i; break }
    }
    if ($start -lt 0) { return $true }
    $script:ReviewDiffLines = @("--- this machine  $LocalLabel", "+++ repo          $SourceLabel") + @($lines[$start..($lines.Count - 1)])
    return $true
}

# Colour for the review diff: on unless NO_COLOR is set or TERM is "dumb".
# Only called on an interactive console; the deploy log never gets colour.
function Test-ReviewColour {
    return (-not $env:NO_COLOR -and $env:TERM -ne "dumb")
}

# ---------------------------------------------------------------------------
# Show SOURCE against LOCAL and ask what to do ("Review choices" above).
#
# Params: -FilePath (LOCAL), -NewContent (SOURCE), -AdoptOffered ($true offers
# [a]ccept & adopt and [m]erge & adopt), -CurrentContent (optional; read from
# FilePath when empty).
# Returns "overwrite", "adopt", "merge", "skip" or "failed"; "merge" also sets
# $script:MergedContent; "failed" (the AI merge produced no valid output) sets
# $script:ManagedMergeError. Exits 2 on [x]abort (Invoke-ManagedAbort).
# Non-interactive, EOF at the prompt, -Force / AITOOLS_FORCE: "overwrite".
# ---------------------------------------------------------------------------
$script:MergedContent = $null
$script:PdrAdoptTarget = ""   # set by Deploy-ManagedFile; display only (+++ header, menu)
function Prompt-DiffReview {
    param(
        [string]$FilePath,
        [string]$NewContent,
        [bool]$AdoptOffered = $false,
        [string]$CurrentContent = ""
    )

    $script:MergedContent = $null
    # The record name of this review's warnings: the tool Deploy-ManagedFile
    # was given ($script:PdrToolName), else the script name
    $pdrTool = "$($script:PdrToolName)"

    # -Force or AITOOLS_FORCE: auto-overwrite. The user asked for it in this run
    # and it completes as asked: info, not a warning (logging.md 8.3 "What is a
    # warning"). Same text as the bash twin.
    if ($env:AITOOLS_FORCE -eq "1" -or $Force) {
        Log "Diff in $FilePath -- overwriting (--force)"
        return "overwrite"
    }

    # Non-interactive: auto-overwrite; local edits are lost, so a warning. The
    # cause comes first, the path last: the panel cuts a yellow line at 70
    # characters (8.5). Deploy-ManagedFile backs LOCAL up before it writes
    if (-not (Test-InteractiveConsole)) {
        Write-AitWarn $pdrTool "local edits overwritten (non-interactive run, backup kept): $FilePath"
        return "overwrite"
    }

    # Read current file if not provided
    if (-not $CurrentContent) {
        try {
            $CurrentContent = Get-Content $FilePath -Raw -ErrorAction Stop
        } catch {
            Write-AitWarn $pdrTool "Cannot read $FilePath for diff: $_"
            return "overwrite"
        }
    }

    # Context header
    [Console]::WriteLine("")
    # (the diff headers below name both paths)
    [Console]::WriteLine("[REVIEW] $FilePath differs from source.")
    [Console]::WriteLine("")

    # AI merge input ([m]erge & adopt): Compare-Object listing, unchanged from
    # before the display change; the display below does not use it.
    $srcLines = @($NewContent -split "`n")
    $curLines = @($CurrentContent -split "`n")
    $diffs = Compare-Object $srcLines $curLines -CaseSensitive
    $diffOutput = ""
    if ($diffs) {
        $diffLines = @()
        foreach ($d in $diffs) {
            $prefix = if ($d.SideIndicator -eq "=>") { "+ " } else { "- " }
            $diffLines += "${prefix}$($d.InputObject)"
        }
        $diffOutput = $diffLines -join "`n"
    }

    # Show the review diff: LOCAL -> SOURCE (Get-ReviewDiff). Parity:
    # prompt_diff_review in aitools-lib.sh prints the same lines.
    $esc = [char]27
    $useColour = Test-ReviewColour
    $adoptLabel = if ($script:PdrAdoptTarget) { $script:PdrAdoptTarget } else { "the repo" }
    $srcLabel = if ($script:PdrAdoptTarget) { $script:PdrAdoptTarget } else { "" }
    if ($useColour) {
        [Console]::WriteLine("  $esc[31mred -$esc[0m = only on this machine   $esc[32mgreen +$esc[0m = only in the repo")
    } else {
        [Console]::WriteLine("  red - = only on this machine   green + = only in the repo")
    }
    [Console]::WriteLine("")
    $leafName = Split-Path -Leaf $FilePath
    if (-not (Get-ReviewDiff -LocalContent $CurrentContent -SourceContent $NewContent -LocalLabel $FilePath -SourceLabel $srcLabel)) {
        Write-AitWarn $pdrTool "Review diff unavailable for ${FilePath}: $($script:ReviewDiffError)"
        [Console]::WriteLine("  (diff unavailable -- see deploy log)")
    } elseif ($script:ReviewDiffLines.Count -eq 0) {
        [Console]::WriteLine("  (whitespace-only differences)")
    } else {
        $all = $script:ReviewDiffLines
        $shown = if ($all.Count -gt 40) { $all[0..29] } else { $all }
        foreach ($line in $shown) {
            if ($useColour -and $line.StartsWith("-")) {
                [Console]::WriteLine("$esc[31m$line$esc[0m")
            } elseif ($useColour -and $line.StartsWith("+")) {
                [Console]::WriteLine("$esc[32m$line$esc[0m")
            } else {
                [Console]::WriteLine($line)
            }
        }
        if ($all.Count -gt 40) {
            [Console]::WriteLine("  ... ($($all.Count - 30) more lines -- full diff in deploy log)")
        }
        # Full diff as [detail] records at every size, plain text (the console truncates at 30).
        foreach ($dl in $all) { LogDetail "diff ${leafName}: $dl" }
    }

    # Menu (parity: prompt_diff_review in aitools-lib.sh). Each line says what
    # the choice does to the lines shown. A rejected merge preview ("menu")
    # shows the menu again.
    while ($true) {
        [Console]::WriteLine("")
        [Console]::WriteLine("  [o]verwrite       : this machine gets the green + lines (backup kept)")
        if ($AdoptOffered) {
            [Console]::WriteLine("  [a]ccept & adopt  : the repo gets the red - lines (your version) -> $adoptLabel")
            [Console]::WriteLine("  [m]erge & adopt   : AI combines both; written to this machine and $adoptLabel")
        }
        [Console]::WriteLine("  [s]kip            : nothing written; asked again next run")
        [Console]::WriteLine("  [x]abort          : stop this script (exit 2)")

        # Only an offered letter counts; an empty line or anything else asks
        # again (Read-MenuChoice); EOF = o (overwrite)
        if ($AdoptOffered) {
            $choice = Read-MenuChoice -Valid @("o", "a", "m", "s", "x") -Default "o" -DefaultDesc "overwrite" `
                -Context "review $leafName" -Prompt "  choice [o/a/m/s/x]: "
        } else {
            $choice = Read-MenuChoice -Valid @("o", "s", "x") -Default "o" -DefaultDesc "overwrite" `
                -Context "review $leafName" -Prompt "  choice [o/s/x]: "
        }
        switch ($choice) {
            "o" {
                [Console]::WriteLine("  >> overwritten: source deployed to local (backup kept)")
                return "overwrite"
            }
            "a" {
                [Console]::WriteLine("  >> accept & adopt: local kept, copied to the repo")
                return "adopt"
            }
            "m" {
                $mergeResult = Invoke-AiMerge -FilePath $FilePath -SourceContent $NewContent -LocalContent $CurrentContent -DiffOutput $diffOutput
                if ($mergeResult -ne "menu") { return $mergeResult }
            }
            "s" {
                [Console]::WriteLine("  >> skipped: local file unchanged")
                return "skip"
            }
            "x" {
                Invoke-ManagedAbort
            }
            default {
                # unreachable: Read-MenuChoice returns only an offered letter
                LogError "review ${leafName}: unexpected answer '$choice' -- asking again"
            }
        }
    }
}

# ---------------------------------------------------------------------------
# Deploy one managed file. SOURCE is the source of truth ("Review choices"
# above Prompt-DiffReview). Parity: deploy_managed_file in aitools-lib.sh.
#
# Params:
#   -Content      content to deploy (SOURCE)
#   -DestPath     deployed path (LOCAL). A name ending in .json is reviewed
#                 field by field (Review-JsonFields).
#   -ToolName     summary tool name (e.g. "claude rules")
#   -ItemName     item name for log lines (e.g. "concurrent-agents.md")
#   -AdoptPath    absolute path of the repo file that is the source of truth;
#                 "" = adopt and merge are not offered
#   -AdoptFilter  optional, text files only: scriptblock that takes LOCAL
#                 content and returns the content the adopt target gets
#                 (e.g. CLAUDE.md strips its machine footer). $null = copy.
#   -NoReview     LOCAL is a read-only copy (never edited there, e.g.
#                 deploy-harness reference\ and registries\): when it differs,
#                 SOURCE is written (backup kept) with no menu and no adopt;
#                 JSON is written whole, not reviewed field by field.
#
# Returns "created", "updated", "verified", "accept & adopt", "skipped" or
# "failed". The library records at the source (reference/logging.md 8.3
# "Managed files"), under -ToolName (empty: the script name): on "failed"
# nothing is left half-written (snapshots restored) and the error is recorded
# once (Write-AitError TOOL "Failed: <item>" <the write, AI merge, adopt filter
# or validation error>); on "skipped" the warning is recorded once
# (Write-AitWarn); a differing LOCAL overwritten in a non-interactive run is a
# warning, under --force it is logged at info. The caller records the outcome
# with the deploy tracker (Record-DeployOutcome: DETAIL records and the OK
# status) and writes no second WARN or ERROR record. Exits 2 on [x]abort.
# Honors $DryRun (reports, writes nothing).
# ---------------------------------------------------------------------------
function Deploy-ManagedFile {
    param(
        [string]$Content,
        [string]$DestPath,
        [string]$ToolName,
        [string]$ItemName,
        [string]$AdoptPath = "",
        [scriptblock]$AdoptFilter = $null,
        [switch]$NoReview
    )

    Write-ManagedStateNotice

    # Normalize trailing newlines for a stable comparison (parity with the bash
    # twin); every write adds exactly one back.
    $Content = $Content -replace '[\r\n]+$', ''

    # A dangling symlink at DestPath: never write through it (the write would
    # create the link's target, wherever it points). A live symlink is read and
    # written through, as before (dotfile managers link deployed files). Parity:
    # deploy_managed_file (same message, also in a dry run).
    # (Test-Path and File.Exists are both true for a dangling link on Unix:
    # resolve the final target instead; a link loop counts as dangling, as the
    # .sh's [ -e ] is false for it)
    $destFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DestPath)
    $destInfo = [System.IO.FileInfo]::new($destFull)
    if ($null -ne $destInfo.LinkTarget) {
        $dangling = $false
        try {
            $final = $destInfo.ResolveLinkTarget($true)
            $dangling = ($null -eq $final -or -not $final.Exists)
        } catch {
            LogDetail "Deploy-ManagedFile: cannot resolve the symlink ${DestPath}: $_"
            $dangling = $true
        }
        if ($dangling) {
            Write-AitError $ToolName "Failed: $ItemName" "$DestPath is a dangling symlink -- not written through it"
            return "failed"
        }
    }

    # Dry run: report what would happen without writing
    if ($DryRun) {
        if (Test-Path -LiteralPath $DestPath) {
            try {
                $existing = Get-Content -LiteralPath $DestPath -Raw -ErrorAction Stop
            } catch {
                Write-AitWarn $ToolName "Cannot read $DestPath for the dry-run comparison: $_"
                $existing = ""
            }
            $existing = "$existing" -replace '[\r\n]+$', ''
            if ($existing -ceq $Content) {
                Log "[DRY RUN] Unchanged: $ItemName"
            } else {
                Log "[DRY RUN] Would update: $ItemName -> $DestPath"
            }
        } else {
            Log "[DRY RUN] Would create: $ItemName -> $DestPath"
        }
        return "verified"
    }

    # JSON: field-by-field review (a read-only copy is written whole, below)
    if ($DestPath -like '*.json' -and -not $NoReview) {
        $srcTmp = $null
        try {
            $srcTmp = [IO.Path]::GetTempFileName()
            [IO.File]::WriteAllText($srcTmp, "$Content`n", [System.Text.UTF8Encoding]::new($false))
        } catch {
            Write-AitError $ToolName "Failed: $ItemName" "could not write a temp file for the JSON review: $_"
            if ($srcTmp) {
                Remove-Item -LiteralPath $srcTmp -Force -ErrorAction SilentlyContinue
                # ErrorAction exempt: temp file cleanup; the failure is already reported
            }
            return "failed"
        }
        $jsonResult = Review-JsonFields -SourceFile $srcTmp -DestPath $DestPath -AdoptPath $AdoptPath -ItemName $ItemName -ToolName $ToolName
        Remove-Item -LiteralPath $srcTmp -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: temp file cleanup; nothing depends on it
        return $jsonResult
    }

    # New file: create
    if (-not (Test-Path -LiteralPath $DestPath -PathType Leaf)) {
        if (Write-ManagedFiles -LocalPath $DestPath -LocalContent $Content) {
            LogOk "Created: $ItemName -> $DestPath"
            return "created"
        }
        Write-AitError $ToolName "Failed: $ItemName" "$($script:ManagedWriteError)"
        return "failed"
    }

    try {
        $existing = Get-Content -LiteralPath $DestPath -Raw -ErrorAction Stop
    } catch {
        Write-AitError $ToolName "Failed: $ItemName" "cannot read ${DestPath}: $_"
        return "failed"
    }
    $existing = "$existing" -replace '[\r\n]+$', ''
    if ($existing -ceq $Content) {
        return "verified"
    }

    # A read-only copy: SOURCE wins, no menu, no adopt (backup kept by Write-ManagedFiles)
    if ($NoReview) {
        if (Write-ManagedFiles -LocalPath $DestPath -LocalContent $Content) {
            LogOk "Updated: $ItemName -> $DestPath (read-only copy: source wins, backup kept)"
            return "updated"
        }
        Write-AitError $ToolName "Failed: $ItemName" "$($script:ManagedWriteError) (files restored)"
        return "failed"
    }

    # LOCAL differs from SOURCE: review (non-interactive / EOF / -Force -> overwrite)
    $script:PdrAdoptTarget = $AdoptPath
    $script:PdrToolName = $ToolName
    $choice = Prompt-DiffReview -FilePath $DestPath -NewContent $Content `
        -AdoptOffered ([bool]$AdoptPath) -CurrentContent $existing
    $script:PdrAdoptTarget = ""
    $script:PdrToolName = ""

    if ($choice -eq "skip") {
        # The cause first, the item last: the panel cuts at 70 (8.5). It is
        # reviewed again on the next run
        Write-AitWarn $ToolName "skipped at review, local differs from source: $ItemName"
        return "skipped"
    }
    if ($choice -eq "failed") {
        $mergeReason = if ($script:ManagedMergeError) { $script:ManagedMergeError } else { "AI merge failed" }
        Write-AitError $ToolName "Failed: $ItemName" "$mergeReason -- nothing written"
        return "failed"
    }

    $localPath = $DestPath
    $localOut = $Content
    $repoPath = ""
    $repoContent = ""
    if ($choice -eq "adopt") {
        $localPath = ""
        $localOut = ""
        $repoPath = $AdoptPath
        $repoContent = $existing
    } elseif ($choice -eq "merge") {
        $localOut = "$($script:MergedContent)" -replace '[\r\n]+$', ''
        $repoPath = $AdoptPath
        $repoContent = $localOut
    }

    # The adopt target gets LOCAL (or the merge), passed through the filter if any
    if ($repoPath -and $AdoptFilter) {
        try {
            $filtered = (& $AdoptFilter $repoContent) -join "`n"
        } catch {
            Write-AitError $ToolName "Failed: $ItemName" "adopt filter failed -- nothing written: $_"
            return "failed"
        }
        if ([string]::IsNullOrEmpty($filtered)) {
            Write-AitError $ToolName "Failed: $ItemName" "adopt filter returned nothing -- nothing written"
            return "failed"
        }
        $repoContent = $filtered -replace '[\r\n]+$', ''
    }

    if (-not (Write-ManagedFiles -LocalPath $localPath -LocalContent $localOut -AdoptPath $repoPath -AdoptContent $repoContent)) {
        Write-AitError $ToolName "Failed: $ItemName" "$($script:ManagedWriteError) (files restored)"
        return "failed"
    }

    if ($repoPath) {
        LogOk "Accept & adopt: $ItemName -> $repoPath"
        Write-ManagedAdoptNotice -Target $repoPath -Tool $ToolName
        return "accept & adopt"
    }
    LogOk "Updated: $ItemName -> $DestPath"
    return "updated"
}

# ---------------------------------------------------------------------------
# Review a JSON managed file field by field ("Review choices" above).
# Parity: review_json_fields in aitools-lib.sh (same embedded node script).
#
# Params: -SourceFile (file holding the SOURCE JSON), -DestPath (LOCAL JSON),
# -AdoptPath (repo JSON file that is the source of truth; "" = no adopt),
# -ItemName (the review header's name), -ToolName (the record name of its
# warning and errors; "" = the script name: Write-AitWarn / Write-AitError).
# Returns one result per file by precedence failed > accept & adopt > skipped
# > updated > verified: "created" (LOCAL was missing), "failed" (files
# restored, Write-AitError), "accept & adopt" (a field was adopted into AdoptPath;
# overwrites chosen in the same run are written too), "skipped" (a field was
# left differing), "updated" (fields overwritten from SOURCE), "verified"
# (nothing written). A field overwritten in a non-interactive run is one
# Write-AitWarn -ToolName (Prompt-JsonFieldReview; info under -Force).
# Requires node. Exits 2 on [x]abort.
# ---------------------------------------------------------------------------
$script:ReviewJsonNode = @'
// review_json_fields / Review-JsonFields: SOURCE against LOCAL, field by field.
// The same text is embedded in aitools-lib.sh and aitools-lib.ps1: keep them identical.
//   plan  SRC LOCAL OUT_PLAN
//     OUT_PLAN: one line per differing field: idx<TAB>kind<TAB>key<TAB>local<TAB>source<TAB>detail
//     kind: differ | source-only | local-only. A whole array is one field; its
//     detail lists the elements that differ (arrayDetail), "" for other fields.
//   apply SRC LOCAL ADOPT CHOICES OUT_LOCAL OUT_ADOPT OUT_RESULT OUT_REQ_LOCAL OUT_REQ_ADOPT
//     ADOPT: the adopt target, or "-" for none.
//     CHOICES: idx<TAB>overwrite|adopt|skip|keep per field (missing = skip).
//     OUT_LOCAL / OUT_ADOPT: new file content, or empty when that file is unchanged.
//     OUT_RESULT: "over=N adopt=N skip=N kept=N".
//     OUT_REQ_LOCAL / OUT_REQ_ADOPT: JSON array of SOURCE's top-level keys the
//     written file must keep (keys the review chose to leave absent excluded).
//   keys  SRC OUT_KEYS
//     OUT_KEYS: JSON array of SOURCE's top-level keys ([] when not an object).
// Key order is preserved: existing keys keep their position, new keys are appended.
// Exit 3 with the reason on stderr when a file cannot be read or parsed.
const fs = require('fs');
const mode = process.argv[2];
function readJson(p, label) {
    let text;
    try { text = fs.readFileSync(p, 'utf8'); }
    catch (e) {
        if (e.code === 'ENOENT') return undefined;
        throw new Error(label + ': cannot read ' + p + ': ' + e.message);
    }
    if (text.charCodeAt(0) === 0xFEFF) text = text.slice(1);
    try { return JSON.parse(text); }
    catch (e) { throw new Error(label + ': ' + p + ' is not valid JSON: ' + e.message); }
}
function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function has(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }
function canon(v) {
    if (Array.isArray(v)) return '[' + v.map(canon).join(',') + ']';
    if (isObj(v)) return '{' + Object.keys(v).sort().map(k => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}';
    return JSON.stringify(v);
}
function fields(src, loc) {
    const out = [];
    if (!isObj(src) || !isObj(loc)) {
        if (canon(src) !== canon(loc)) out.push({ path: [], kind: 'differ', s: src, l: loc });
        return out;
    }
    (function walk(s, l, path) {
        const keys = Object.keys(s).concat(Object.keys(l).filter(k => !has(s, k)));
        for (const k of keys) {
            const p = path.concat([k]);
            const inS = has(s, k), inL = has(l, k);
            if (inS && inL) {
                if (isObj(s[k]) && isObj(l[k])) walk(s[k], l[k], p);
                else if (canon(s[k]) !== canon(l[k])) out.push({ path: p, kind: 'differ', s: s[k], l: l[k] });
            } else if (inS) {
                out.push({ path: p, kind: 'source-only', s: s[k] });
            } else {
                out.push({ path: p, kind: 'local-only', l: l[k] });
            }
        }
    })(src, loc, []);
    return out;
}
function disp(v) {
    if (v === undefined) return '(absent)';
    let t = JSON.stringify(v);
    if (t.length > 200) t = t.slice(0, 197) + '...';
    return t;
}
function clean(t) { return String(t).replace(/[\t\r\n\x1f]/g, ' '); }
function clone(v) { return v === undefined ? undefined : JSON.parse(JSON.stringify(v)); }
function short(v, n) {
    const t = v === undefined ? '(absent)' : JSON.stringify(v);
    return t.length > n ? t.slice(0, n - 3) + '...' : t;
}
// identity(v): "id=172" for an object element with an id, name, key, file or
// slug (string or number), else undefined
function identity(v) {
    if (!isObj(v)) return undefined;
    for (const k of ['id', 'name', 'key', 'file', 'slug']) {
        if (has(v, k) && (typeof v[k] === 'string' || typeof v[k] === 'number')) return k + '=' + JSON.stringify(v[k]);
    }
    return undefined;
}
// arrayDetail(l, s): the plan's detail column for an array field ("" for
// anything else). Lines joined by \x1f: a count line, then "- [i] value" (only
// in LOCAL, its index there), "+ [j] value" (only in SOURCE, its index there)
// and "~ [j] id=..: key: local -> source" (an object element with the same
// identity in both, one line per changed key). Elements are matched by value,
// so a reorder alone is one "~ order differs" line. At most 20 element lines.
function arrayDetail(l, s) {
    if (!Array.isArray(l) || !Array.isArray(s)) return '';
    const left = new Map();
    l.forEach((v, i) => { const c = canon(v); if (!left.has(c)) left.set(c, []); left.get(c).push(i); });
    const added = [];
    s.forEach((v, j) => { const q = left.get(canon(v)); if (q && q.length) q.shift(); else added.push(j); });
    const removed = [];
    for (const q of left.values()) removed.push(...q);
    removed.sort((a, b) => a - b);
    const byId = new Map();
    for (const i of removed) { const id = identity(l[i]); if (id !== undefined && !byId.has(id)) byId.set(id, i); }
    const paired = new Set();
    const rows = [];
    for (const j of added) {
        const id = identity(s[j]);
        if (id !== undefined && byId.has(id) && !paired.has(byId.get(id))) {
            const i = byId.get(id), a = l[i], b = s[j];
            paired.add(i);
            const keys = Object.keys(a).concat(Object.keys(b).filter(k => !has(a, k)));
            const ls = keys.filter(k => canon(a[k]) !== canon(b[k]))
                .map(k => '~ [' + j + '] ' + id + ': ' + k + ': ' + short(a[k], 70) + ' -> ' + short(b[k], 70));
            rows.push([j, ls]);
        } else {
            rows.push([j, ['+ [' + j + '] ' + short(s[j], 160)]]);
        }
    }
    for (const i of removed) if (!paired.has(i)) rows.push([i, ['- [' + i + '] ' + short(l[i], 160)]]);
    rows.sort((x, y) => x[0] - y[0]);
    let out = [];
    for (const r of rows) out.push(...r[1]);
    if (out.length === 0) out.push('~ order differs (same elements)');
    if (out.length > 20) out = out.slice(0, 20).concat(['... ' + (out.length - 20) + ' more line(s)']);
    return [l.length + ' local, ' + s.length + ' source element(s)'].concat(out).map(clean).join('\x1f');
}
function setPath(obj, path, val) {
    let o = obj;
    for (let i = 0; i < path.length - 1; i++) {
        if (!isObj(o[path[i]])) o[path[i]] = {};
        o = o[path[i]];
    }
    o[path[path.length - 1]] = val;
}
function delPath(obj, path) {
    let o = obj;
    for (let i = 0; i < path.length - 1; i++) {
        if (!isObj(o[path[i]])) return;
        o = o[path[i]];
    }
    delete o[path[path.length - 1]];
}
function keptKeys(src, obj) {
    if (!isObj(src) || !isObj(obj)) return [];
    return Object.keys(src).filter(k => has(obj, k));
}
try {
    const src = readJson(process.argv[3], 'source');
    if (src === undefined) throw new Error('source: ' + process.argv[3] + ' not found');
    if (mode === 'keys') {
        fs.writeFileSync(process.argv[4], JSON.stringify(isObj(src) ? Object.keys(src) : []) + '\n');
        process.exit(0);
    }
    const loc = readJson(process.argv[4], 'local');
    if (loc === undefined) throw new Error('local: ' + process.argv[4] + ' not found');
    const list = fields(src, loc);
    if (mode === 'plan') {
        const lines = list.map((f, i) => [i, f.kind, f.path.length ? clean(f.path.join('.')) : '(document)',
            clean(disp(f.l)), clean(disp(f.s)), f.kind === 'differ' ? arrayDetail(f.l, f.s) : ''].join('\t'));
        fs.writeFileSync(process.argv[5], lines.length ? lines.join('\n') + '\n' : '');
    } else if (mode === 'apply') {
        const adoptPath = (process.argv[5] && process.argv[5] !== '-') ? process.argv[5] : '';
        const choices = {};
        for (const line of fs.readFileSync(process.argv[6], 'utf8').split(/\r?\n/)) {
            const m = /^(\d+)\t(\w+)$/.exec(line);
            if (m) choices[m[1]] = m[2];
        }
        let newLocal = clone(loc);
        let adoptObj;
        if (adoptPath) {
            adoptObj = readJson(adoptPath, 'adopt target');
            if (adoptObj === undefined) adoptObj = clone(src);
        }
        let over = 0, adopt = 0, skip = 0, kept = 0;
        list.forEach((f, i) => {
            const c = choices[String(i)] || 'skip';
            if (c === 'adopt' && adoptPath) {
                adopt++;
                if (f.path.length === 0) adoptObj = clone(f.l);
                else if (f.kind === 'source-only') delPath(adoptObj, f.path);
                else setPath(adoptObj, f.path, clone(f.l));
            } else if (c === 'overwrite') {
                over++;
                if (f.path.length === 0) newLocal = clone(f.s);
                else if (f.kind === 'local-only') delPath(newLocal, f.path);
                else setPath(newLocal, f.path, clone(f.s));
            } else if (f.kind === 'local-only' && c !== 'skip') {
                kept++;
            } else {
                skip++;
            }
        });
        fs.writeFileSync(process.argv[7], over ? JSON.stringify(newLocal, null, 2) + '\n' : '');
        fs.writeFileSync(process.argv[8], adopt ? JSON.stringify(adoptObj, null, 2) + '\n' : '');
        fs.writeFileSync(process.argv[9], 'over=' + over + ' adopt=' + adopt + ' skip=' + skip + ' kept=' + kept + '\n');
        fs.writeFileSync(process.argv[10], JSON.stringify(keptKeys(src, newLocal)) + '\n');
        fs.writeFileSync(process.argv[11], JSON.stringify(adoptPath ? keptKeys(src, adoptObj) : []) + '\n');
    } else {
        throw new Error('unknown mode: ' + mode);
    }
} catch (e) {
    process.stderr.write(String((e && e.message) || e) + '\n');
    process.exit(3);
}
'@
function Review-JsonFields {
    param(
        [string]$SourceFile,
        [string]$DestPath,
        [string]$AdoptPath = "",
        [string]$ItemName = "",
        [string]$ToolName = ""
    )
    $item = Split-Path -Leaf $DestPath
    # The review header names the file (the caller's item name, else the file name)
    $fileLabel = if ($ItemName) { $ItemName } else { $item }

    # Get-Command exempt: command-existence check with explicit failure branch
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        Write-AitError $ToolName "Failed: $item" "node is required for the JSON field review"
        return "failed"
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ("aitools-jf-" + [guid]::NewGuid().ToString("N"))
    try {
        New-Item -ItemType Directory -Path $work -Force -ErrorAction Stop | Out-Null
        $js = Join-Path $work "review.js"
        [IO.File]::WriteAllText($js, $script:ReviewJsonNode, [System.Text.UTF8Encoding]::new($false))
    } catch {
        Write-AitError $ToolName "Failed: $item" "could not create a work directory for the JSON review: $_"
        return "failed"
    }
    $destResolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DestPath)

    # node writes every output file itself (UTF-8), so nothing passes through
    # the console encoding (cross-platform-detail.md "PowerShell pipeline encoding").
    if (-not (Test-Path -LiteralPath $DestPath -PathType Leaf)) {
        $keysFile = Join-Path $work "keys.json"
        $nodeErr = & node $js keys $SourceFile $keysFile 2>&1
        $keysRc = $LASTEXITCODE
        $readWhy = $null
        if ($keysRc -ne 0) {
            # The reason is one line (Get-AitErrorReason: 8.3); node's whole
            # stderr is logged as detail lines. Parity: review_json_fields.
            $readWhy = Get-AitErrorReason -Output $nodeErr -ExitCode $keysRc
        } else {
            try {
                $srcJson = [IO.File]::ReadAllText($SourceFile, [Text.Encoding]::UTF8) -replace '[\r\n]+$', ''
                $reqKeys = [IO.File]::ReadAllText($keysFile, [Text.Encoding]::UTF8).Trim()
            } catch {
                $readWhy = Get-AitErrorReason -ErrorRecord $_
            }
        }
        if ($null -ne $readWhy) {
            Write-AitError $ToolName "Failed: $item" "cannot read the source JSON (node exit $keysRc): $readWhy"
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
            # ErrorAction exempt: work directory cleanup; the failure is already reported
            return "failed"
        }
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: work directory cleanup; nothing depends on it
        if (Write-ManagedFiles -LocalPath $DestPath -LocalContent $srcJson -LocalRequiredKeys $reqKeys) {
            LogOk "Created: $fileLabel -> $DestPath"
            return "created"
        }
        Write-AitError $ToolName "Failed: $item" "$($script:ManagedWriteError)"
        return "failed"
    }

    $planFile = Join-Path $work "plan.tsv"
    $nodeErr = & node $js plan $SourceFile $destResolved $planFile 2>&1
    $planRc = $LASTEXITCODE
    if ($planRc -ne 0) {
        Write-AitError $ToolName "Failed: $item" "field comparison failed (node exit $planRc): $(Get-AitErrorReason -Output $nodeErr -ExitCode $planRc)"
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: work directory cleanup; the failure is already reported
        return "failed"
    }
    $planLines = @([IO.File]::ReadAllLines($planFile, [Text.Encoding]::UTF8) | Where-Object { $_ })
    if ($planLines.Count -eq 0) {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: work directory cleanup; nothing depends on it
        return "verified"
    }

    # One review per differing field
    $adoptOk = if ($AdoptPath) { "1" } else { "0" }
    $forceRun = ($env:AITOOLS_FORCE -eq "1") -or [bool]$Force
    $canPrompt = (-not $forceRun) -and (Test-InteractiveConsole)
    $choices = [System.Collections.Generic.List[string]]::new()
    foreach ($pl in $planLines) {
        $f = $pl -split "`t"
        $idx = $f[0]; $kind = $f[1]; $key = $f[2]; $lDisp = $f[3]; $sDisp = $f[4]
        $detail = if ($f.Count -gt 5) { $f[5] } else { "" }
        if ($kind -eq "local-only") {
            # A field only in LOCAL: interactive offers [o]verwrite (remove
            # from local), [a]dopt (if adopt target), [s]kip, [x]abort (EOF -> s);
            # -Force removes it so LOCAL converges to SOURCE; non-interactive
            # without -Force keeps it safely.
            if ($forceRun) {
                Log "Divergence in ${fileLabel}: $key -- removing from local (--force)"
                $choice = "overwrite"
            } elseif ($canPrompt) {
                $choice = Prompt-JsonFieldReview -Leaf $key -Current $lDisp -Proposed "(not in source)" `
                    -SourceLabel "source" -AdoptAllowed $adoptOk -LocalLabel "local" -OverwriteAllowed "1" -FileLabel $fileLabel -Tool $ToolName
            } else {
                LogDetail "${item}: $key only in local -- kept"
                $choice = "keep"
            }
        } else {
            $choice = Prompt-JsonFieldReview -Leaf $key -Current $lDisp -Proposed $sDisp `
                -SourceLabel "source" -AdoptAllowed $adoptOk -LocalLabel "local" -FileLabel $fileLabel -Detail $detail -Tool $ToolName
        }
        $choices.Add("$idx`t$choice")
    }
    $choicesFile = Join-Path $work "choices.tsv"
    $localOutFile = Join-Path $work "local.out"
    $adoptOutFile = Join-Path $work "adopt.out"
    $resultFile = Join-Path $work "result.txt"
    $reqLocalFile = Join-Path $work "req-local.json"
    $reqAdoptFile = Join-Path $work "req-adopt.json"
    try {
        [IO.File]::WriteAllText($choicesFile, (($choices -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
    } catch {
        Write-AitError $ToolName "Failed: $item" "could not record the field choices: $_"
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: work directory cleanup; the failure is already reported
        return "failed"
    }

    # "-" = no adopt target (an empty argument can be dropped by native-argument passing)
    $adoptArg = if ($AdoptPath) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($AdoptPath) } else { "-" }
    $nodeErr = & node $js apply $SourceFile $destResolved $adoptArg $choicesFile $localOutFile $adoptOutFile $resultFile $reqLocalFile $reqAdoptFile 2>&1
    $applyRc = $LASTEXITCODE
    if ($applyRc -ne 0) {
        Write-AitError $ToolName "Failed: $item" "applying the field choices failed (node exit $applyRc): $(Get-AitErrorReason -Output $nodeErr -ExitCode $applyRc)"
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: work directory cleanup; the failure is already reported
        return "failed"
    }
    try {
        $counts = [IO.File]::ReadAllText($resultFile, [Text.Encoding]::UTF8).Trim()
        $cLocal = [IO.File]::ReadAllText($localOutFile, [Text.Encoding]::UTF8) -replace '[\r\n]+$', ''
        $cAdopt = [IO.File]::ReadAllText($adoptOutFile, [Text.Encoding]::UTF8) -replace '[\r\n]+$', ''
        $rLocal = [IO.File]::ReadAllText($reqLocalFile, [Text.Encoding]::UTF8).Trim()
        $rAdopt = [IO.File]::ReadAllText($reqAdoptFile, [Text.Encoding]::UTF8).Trim()
    } catch {
        Write-AitError $ToolName "Failed: $item" "could not read the field review result: $_"
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        # ErrorAction exempt: work directory cleanup; the failure is already reported
        return "failed"
    }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    # ErrorAction exempt: work directory cleanup; nothing depends on it
    LogDetail "${item}: field review $counts"
    $nOver = 0; $nAdopt = 0; $nSkip = 0
    if ($counts -match 'over=(\d+)') { $nOver = [int]$Matches[1] }
    if ($counts -match 'adopt=(\d+)') { $nAdopt = [int]$Matches[1] }
    if ($counts -match 'skip=(\d+)') { $nSkip = [int]$Matches[1] }

    $pLocal = if ($cLocal) { $DestPath } else { "" }
    $pAdopt = if ($cAdopt) { $AdoptPath } else { "" }
    if ($pLocal -or $pAdopt) {
        if (-not (Write-ManagedFiles -LocalPath $pLocal -LocalContent $cLocal -AdoptPath $pAdopt -AdoptContent $cAdopt `
                -LocalRequiredKeys $rLocal -AdoptRequiredKeys $rAdopt)) {
            Write-AitError $ToolName "Failed: $item" "$($script:ManagedWriteError) (files restored)"
            return "failed"
        }
    }
    if ($nOver -gt 0) {
        LogOk "Updated: $fileLabel -> $DestPath ($nOver field(s) from source)"
    }
    if ($nAdopt -gt 0) {
        LogOk "Accept & adopt: $fileLabel -> $AdoptPath ($nAdopt field(s))"
        Write-ManagedAdoptNotice -Target $AdoptPath -Tool $ToolName
    }
    if ($nSkip -gt 0) {
        Write-AitWarn $ToolName "Skipped: $fileLabel ($nSkip field(s) differ from source; reviewed again next run)"
    }
    if ($nAdopt -gt 0) { return "accept & adopt" }
    if ($nSkip -gt 0) { return "skipped" }
    if ($nOver -gt 0) { return "updated" }
    return "verified"
}

# ---------------------------------------------------------------------------
# Write an adopted file back to its source-of-truth target(s).
#
# Companion to Deploy-ManagedFile: when the diff review returns "accept & adopt",
# the local (deployed) file won and must propagate back to every canonical
# source it was deployed from -- e.g. the dotprofile AND the shared/ template.
# Centralizes the backup+rotate+copy+log that callers used to hand-roll, so all
# adopt paths behave identically.
#
# For each target: rotate a timestamped backup of the existing target (via
# Backup-File -- keeps 20, prunes oldest), ensure its parent dir, then copy the
# adopted content over it. Empty/null targets are skipped so callers may pass an
# optional path without branching.
#
# -Tool: the record name of its errors ("" = the script name; Write-AitError).
# Each failure is one Write-AitError with its reason ("cannot create its
# directory: <error>" when the parent directory cannot be made, else the copy
# error), as adopt_managed_file. Returns the count of targets written.
# ---------------------------------------------------------------------------
function Adopt-ManagedFile {
    param(
        [Parameter(Mandatory)][string]$SourceFile,
        [string[]]$Targets,
        [string]$Tool = ""
    )

    if (-not (Test-Path $SourceFile)) {
        Write-AitError $Tool "adopt failed" "adopted source not found: $SourceFile"
        return 0
    }

    $written = 0
    foreach ($target in $Targets) {
        if (-not $target) { continue }
        Backup-File -FilePath $target          # rotation; no-op if target absent
        $targetDir = Split-Path -Parent $target
        if ($targetDir -and -not (Test-Path $targetDir)) {
            # Parity with adopt_managed_file: the same reason prefix, the next target.
            # New-Item -Force returns without an error when a file blocks the path
            # (pwsh 7, macOS, 2026-11-16), so the directory is checked as well
            try {
                New-Item -ItemType Directory -Path $targetDir -Force -ErrorAction Stop | Out-Null
                if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                    throw "not created (a file is in its path?): $targetDir"
                }
            } catch {
                Write-AitError $Tool "adopt to $target failed" "cannot create its directory: $($_.Exception.Message -replace '\s*\r?\n\s*', ' ')"
                continue
            }
        }
        try {
            Copy-Item -Path $SourceFile -Destination $target -Force -ErrorAction Stop
            LogOk "Adopted -> $target"
            $written++
        } catch {
            Write-AitError $Tool "adopt to $target failed" "$_"
        }
    }

    return $written
}

# ---------------------------------------------------------------------------
# Deploy tracker: centralizes outcome counting and summary writing for
# loops that deploy multiple managed files (rules, skills, hooks).
# ---------------------------------------------------------------------------

$script:dtAdded = 0; $script:dtUpdated = 0; $script:dtVerified = 0
$script:dtAccepted = 0; $script:dtSkipped = 0; $script:dtPreserved = 0; $script:dtFailed = 0; $script:dtRemoved = 0
$script:deployTrackerText = ""

function Initialize-DeployTracker {
    $script:dtAdded = 0; $script:dtUpdated = 0; $script:dtVerified = 0
    $script:dtAccepted = 0; $script:dtSkipped = 0; $script:dtPreserved = 0; $script:dtFailed = 0; $script:dtRemoved = 0
    $script:deployTrackerText = ""
}

# Record a single file outcome. Increments counter and writes DETAIL summary.
# "removed": the caller backed up and deleted a deployed file (a fan-out
# consumer pruning a retired rule). An outcome the tracker does not know is a
# caller bug: it is logged and counted as failed, never dropped. Matched
# case-sensitively, as deploy_tracker_record's case statement does ("Removed"
# is unknown in both).
function Record-DeployOutcome {
    param([string]$Outcome, [string]$ToolName, [string]$ItemName)
    switch -CaseSensitive ($Outcome) {
        # two string clauses, not a { -eq } script block: -eq ignores case
        "added"     { $script:dtAdded++;     Write-Summary "DETAIL" $ToolName "added: $ItemName" }
        "created"   { $script:dtAdded++;     Write-Summary "DETAIL" $ToolName "added: $ItemName" }
        "updated"   { $script:dtUpdated++;   Write-Summary "DETAIL" $ToolName "updated: $ItemName" }
        "accept & adopt" { $script:dtAccepted++;  Write-Summary "DETAIL" $ToolName "accept & adopt: $ItemName" }
        "skipped"   { $script:dtSkipped++;   Write-Summary "DETAIL" $ToolName "skipped: $ItemName" }
        "failed"    { $script:dtFailed++;    Write-Summary "DETAIL" $ToolName "failed: $ItemName" }
        "removed"   { $script:dtRemoved++;   Write-Summary "DETAIL" $ToolName "removed: $ItemName" }
        "verified"  { $script:dtVerified++ }
        "preserved" { $script:dtPreserved++ }
        default {
            # The same text in deploy_tracker_record: its record is in the shared golden files
            LogError "deploy tracker: unknown outcome `"$Outcome`" for $ItemName ($ToolName) -- counted as failed"
            $script:dtFailed++
            Write-Summary "DETAIL" $ToolName "failed: $ItemName"
        }
    }
}

# Write the deploy loop's status: one OK record with the non-zero counts
# (reference/logging.md 8.3 "Managed files": the failures and skips are
# recorded at the source, by Deploy-ManagedFile, so the tracker writes the OK
# status record and the DETAIL records only; the tool's line is still yellow or
# red in the panel when an item warned or failed under its name).
function Write-DeployTrackerSummary {
    param([string]$ToolName)
    $parts = @()
    if ($script:dtAdded -gt 0)     { $parts += "$($script:dtAdded) added" }
    if ($script:dtUpdated -gt 0)   { $parts += "$($script:dtUpdated) updated" }
    if ($script:dtAccepted -gt 0)  { $parts += "$($script:dtAccepted) accepted" }
    if ($script:dtRemoved -gt 0)   { $parts += "$($script:dtRemoved) removed" }
    if ($script:dtVerified -gt 0)  { $parts += "$($script:dtVerified) verified" }
    if ($script:dtSkipped -gt 0)   { $parts += "$($script:dtSkipped) skipped" }
    if ($script:dtFailed -gt 0)    { $parts += "$($script:dtFailed) failed" }
    # Every count 0 (nothing recorded, or only preserved items): not
    # "verified", which would claim a check that never ran
    $text = if ($parts.Count -gt 0) { $parts -join ", " } else { "n/a (nothing to deploy)" }
    $script:deployTrackerText = $text

    Write-Summary "OK" $ToolName $text
}

# ---------------------------------------------------------------------------
# Fan-out helpers, for the consumers of .aitools\rules and .aitools\skills
# (setup-user-claude, setup-user-cursor; setup-user-cursor still defines its own
# Read-RulesManifest, which matches this one). deploy-harness writes one
# manifest per kind (rules: PR #100 contract; skills:
# plans/skills-and-rules-fanout.md section 3.2): first line $rulesManifestHeader
# or $skillsManifestHeader, then "<name><TAB><source>" lines, source shared |
# aitools | dotprofile | retired. Parity: rule_name_kind, skill_name_kind,
# read_harness_manifest, read_rules_manifest, fanout_text_equal and
# fanout_dir_matches in aitools-lib.sh (same results, same return codes).
# lower_name and in_list have no twin here: PowerShell callers use a
# HashSet with StringComparer.OrdinalIgnoreCase.
# ---------------------------------------------------------------------------
$rulesManifestHeader = "# aitools rules manifest v1"
$skillsManifestHeader = "# aitools skills manifest v1"

# The kind of a file name in .aitools\rules, compared case-insensitively
# (commander decision 2026-10-22): "hidden" (a dot file, e.g. the rules
# manifest), "backup" (*.bak.*, the library's backup naming), "rule" (*.md) or
# "other". Parity: rule_name_kind in aitools-lib.sh.
function Get-RuleNameKind([string]$Name) {
    if ($Name.StartsWith(".")) { return "hidden" }
    if ($Name -like "*.bak.*") { return "backup" }
    if ($Name -like "*.md") { return "rule" }
    return "other"
}

# The kind of an entry name in .aitools\skills, compared case-insensitively:
# "hidden" (a dot name, e.g. the skills manifest), "backup" (*.bak.*, a
# backed-up skill directory) or "skill" (anything else). The name only: the
# caller checks that a "skill" entry is a directory.
# Parity: skill_name_kind in aitools-lib.sh.
function Get-SkillNameKind([string]$Name) {
    if ($Name.StartsWith(".")) { return "hidden" }
    if ($Name -like "*.bak.*") { return "backup" }
    return "skill"
}

# Read the manifest at Path of Kind ("rules" or "skills", case-sensitive).
# Returns @{ Status = "ok" | "header-bad"; Rules = list of @{ Name; Source }
# (the same key for both kinds); Invalid = list of ignored lines (tabs shown as
# <TAB>) }. Status is "header-bad" when the first line (a UTF-8 BOM and a CR
# before the LF ignored) is not the kind's header. A valid line: a name with no
# / or \ and no .bak. (rules: a *.md name, any case; skills: not starting with a dot), a
# source of shared, aitools, dotprofile or retired, and a name not already
# listed (compared case-insensitively). Throws for an unknown Kind (the .sh
# exits 2) and when the file is missing, unreadable or a directory (the .sh
# exits 1); the caller wraps it in a try/catch that logs.
# Parity: read_harness_manifest in aitools-lib.sh.
function Read-HarnessManifest {
    param([string]$Path, [string]$Kind)
    switch -CaseSensitive ($Kind) {
        "rules"  { $header = $rulesManifestHeader;  $namePattern = '\A[^/\\]+\.[mM][dD]\z' }
        "skills" { $header = $skillsManifestHeader; $namePattern = '\A[^/\\.][^/\\]*\z' }
        default  { throw "Read-HarnessManifest: unknown kind `"$Kind`" (rules or skills)" }
    }
    $result = @{ Status = "ok"; Rules = New-Object System.Collections.Generic.List[object]; Invalid = New-Object System.Collections.Generic.List[string] }
    $text = [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false))
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    $lines = $text -split "`n"
    # A CR is a line ending only before an LF (as the .sh reads it): the last
    # piece, which no LF follows, keeps a trailing CR (and fails validation)
    $last = $lines.Count - 1
    $head = if ($last -gt 0) { $lines[0] -replace "`r$", "" } else { $lines[0] }
    if ($head -cne $header) { $result.Status = "header-bad"; return $result }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $l = if ($i -lt $last) { $lines[$i] -replace "`r$", "" } else { $lines[$i] }
        if ($l -eq "") { continue }
        $tab = $l.IndexOf("`t")
        $name = if ($tab -ge 0) { $l.Substring(0, $tab) } else { $l }
        $src = if ($tab -ge 0) { $l.Substring($tab + 1) } else { "" }
        if ($name -cnotmatch $namePattern -or $name -clike "*.bak.*" -or
            $src -cnotmatch '\A(?:shared|aitools|dotprofile|retired)\z' -or -not $seen.Add($name)) {
            $result.Invalid.Add(($l -replace "`t", "<TAB>"))
            continue
        }
        $result.Rules.Add(@{ Name = $name; Source = $src })
    }
    return $result
}

# Read the rules manifest: Read-HarnessManifest -Kind rules (the result of
# setup-user-cursor's own Read-RulesManifest). Throws when the file cannot be
# read. Parity: read_rules_manifest in aitools-lib.sh.
function Read-RulesManifest([string]$Path) {
    return Read-HarnessManifest -Path $Path -Kind "rules"
}

# Read-FanoutText Path: the file's bytes as text (Latin1 maps each byte to one
# char: a byte comparison, as the .sh does) without trailing CR/LF. Throws
# "is a directory" for a directory and the .NET reason when the file cannot be
# read (missing, no permission). Shared by Test-FanoutTextEqual and
# Test-FanoutDirMatches (the .sh does the same inside each perl block).
function Read-FanoutText([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Container) { throw "is a directory" }
    $t = [System.Text.Encoding]::Latin1.GetString([System.IO.File]::ReadAllBytes($Path))
    return ($t -replace '[\r\n]+\z', '')
}

# Get-FanoutEntryType Path [-Follow]: "file" (a regular file), "dir", "missing"
# (nothing there, or a dangling symlink) or "other" (a symlink without -Follow;
# a FIFO, socket, block or character device). The Unix file type comes from
# the provider's UnixStat (S_IFMT bits of Mode): .NET shows a FIFO as an
# ordinary FileInfo, and reading one blocks. Windows has no UnixStat; there a
# FileInfo that is not a reparse point is a file. Throws when the entry cannot
# be stat'ed. Parity: the lstat / -f tests in fanout_dir_matches (aitools-lib.sh).
function Get-FanoutEntryType([string]$Path, [switch]$Follow) {
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    if (-not (Test-Path -LiteralPath $Path)) { return "missing" }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.Attributes -band $reparse) {
        if (-not $Follow) { return "other" }
        $final = $item.ResolveLinkTarget($true)
        if ($null -eq $final -or -not $final.Exists) { return "missing" }
        $item = Get-Item -LiteralPath $final.FullName -Force -ErrorAction Stop
    }
    if ($item -is [System.IO.DirectoryInfo]) { return "dir" }
    $stat = $item.UnixStat
    if ($null -ne $stat -and (($stat.Mode -band 0xF000) -ne 0x8000)) { return "other" }
    return "file"
}

# 0 when files A and B hold the same bytes apart from trailing CR/LF
# (Deploy-ManagedFile normalizes trailing newlines), 1 when they differ, 2 when
# they cannot be compared: a file is missing, a directory or unreadable. Every
# 2 writes a detail log line "Test-FanoutTextEqual: cannot read <file>:
# <reason>". Parity: fanout_text_equal in aitools-lib.sh.
function Test-FanoutTextEqual([string]$A, [string]$B) {
    $texts = @()
    foreach ($f in @($A, $B)) {
        try {
            $texts += , (Read-FanoutText $f)
        } catch {
            LogDetail "Test-FanoutTextEqual: cannot read ${f}: $($_.Exception.Message)"
            return 2
        }
    }
    if ($texts[0] -ceq $texts[1]) { return 0 }
    return 1
}

# 0 when Target is a real directory (not a symlink), every regular file under
# it (recursive; a file whose base name is *.bak.*, compared case-insensitively,
# is ignored) exists as a regular file (a symlink to one counts) at the same
# relative path under Candidate and is equal to it as Test-FanoutTextEqual
# compares, and it holds at least one such file. 1 otherwise: Target or
# Candidate empty; Target missing, a file or a symlink; no such file; a file
# missing, different or not a regular file in Candidate; any non-regular entry
# anywhere under Target -- a symlink or other reparse point (never followed:
# what the fan-out did not write is the user's), a FIFO, a socket, a block or
# character device (rejected before any read: reading a FIFO blocks). 2 when an
# entry cannot be read: a directory that cannot be listed (also one without
# search permission, where the .sh fails on lstat of its entries), an entry
# that cannot be stat'ed, a file that cannot be read. 2 wins over 1 (the whole
# tree is checked). Every reason for 2 is its own detail log line
# "Test-FanoutDirMatches: cannot list <dir>: <reason>" / "Test-FanoutDirMatches:
# cannot read <path>: <reason>". Used before pruning a retired skill directory.
# Parity: fanout_dir_matches in aitools-lib.sh.
function Test-FanoutDirMatches([string]$Target, [string]$Candidate) {
    if ([string]::IsNullOrEmpty($Target) -or [string]::IsNullOrEmpty($Candidate)) { return 1 }
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    if (-not (Test-Path -LiteralPath $Target -PathType Container)) { return 1 }
    try {
        $root = [System.IO.DirectoryInfo]::new($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Target))
        if ($root.Attributes -band $reparse) { return 1 }
    } catch {
        LogDetail "Test-FanoutDirMatches: cannot read ${Target}: $($_.Exception.Message)"
        return 2
    }
    $n = 0; $bad = $false; $err = $false
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push("")
    while ($stack.Count -gt 0) {
        $rel = $stack.Pop()
        $dir = if ($rel -eq "") { $root.FullName } else { Join-Path $root.FullName $rel }
        try {
            $entries = @([System.IO.DirectoryInfo]::new($dir).GetFileSystemInfos())
        } catch {
            LogDetail "Test-FanoutDirMatches: cannot list ${dir}: $($_.Exception.Message)"
            $err = $true
            continue
        }
        foreach ($e in $entries) {
            $r = if ($rel -eq "") { $e.Name } else { "$rel/$($e.Name)" }
            if ($e.Attributes -band $reparse) { $bad = $true; continue }
            if ($e -is [System.IO.DirectoryInfo]) { $stack.Push($r); continue }
            try {
                $type = Get-FanoutEntryType -Path $e.FullName
            } catch {
                LogDetail "Test-FanoutDirMatches: cannot read $($e.FullName): $($_.Exception.Message)"
                $err = $true
                continue
            }
            if ($type -ne "file") { $bad = $true; continue }   # FIFO, socket, device
            if ($e.Name -like "*.bak.*") { continue }
            $n++
            $cp = Join-Path $Candidate $r
            try {
                $ctype = Get-FanoutEntryType -Path $cp -Follow
            } catch {
                LogDetail "Test-FanoutDirMatches: cannot read ${cp}: $($_.Exception.Message)"
                $err = $true
                continue
            }
            if ($ctype -ne "file") { $bad = $true; continue }   # missing, a directory, a FIFO ...
            try {
                $x = Read-FanoutText $e.FullName
            } catch {
                LogDetail "Test-FanoutDirMatches: cannot read $($e.FullName): $($_.Exception.Message)"
                $err = $true
                continue
            }
            try {
                $y = Read-FanoutText $cp
            } catch {
                LogDetail "Test-FanoutDirMatches: cannot read ${cp}: $($_.Exception.Message)"
                $err = $true
                continue
            }
            if ($x -cne $y) { $bad = $true }
        }
    }
    if ($err) { return 2 }
    if ($bad -or $n -eq 0) { return 1 }
    return 0
}

# Get-FanoutSortedNames Path: the entry names of directory Path, sorted
# ordinally (byte order for ASCII, as perl's sort in the .sh). Throws when Path
# cannot be listed. Used by Invoke-HarnessSkillsFanout.
function Get-FanoutSortedNames([string]$Path) {
    [string[]]$names = @([System.IO.DirectoryInfo]::new($Path).GetFileSystemInfos() | ForEach-Object { $_.Name })
    [Array]::Sort($names, [StringComparer]::Ordinal)
    return , $names
}

# Test-FanoutBinary Path: $true when the file holds a NUL byte or is not valid
# UTF-8 (reading it as text would corrupt it), $false when it is text. Throws
# when it cannot be read. Parity: _fanout_is_binary in aitools-lib.sh.
function Test-FanoutBinary([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { return $true }
    try {
        $null = [System.Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    } catch [System.Text.DecoderFallbackException] {
        return $true
    }
    return $false
}

# Copy-FanoutBinary Source Dest ItemName: deploy a non-text file byte for byte
# (no review menu: a binary has no line diff; SOURCE wins, as on a
# non-interactive run). Equal bytes -> "verified". Otherwise an existing Dest
# is backed up (Backup-File; no backup -> "failed", nothing written), Source is
# copied to a temp file beside Dest, compared, and moved over Dest. Returns
# created / updated / verified / failed (failed: Write-AitError under
# -ToolName, "" = the script name, with the reason).
# Honors $DryRun. Parity: _fanout_copy_binary in aitools-lib.sh.
function Copy-FanoutBinary([string]$Source, [string]$Dest, [string]$ItemName, [string]$ToolName = "") {
    $srcBytes = [System.IO.File]::ReadAllBytes($Source)
    $exists = [System.IO.File]::Exists($Dest)
    if ($exists) {
        try {
            $destBytes = [System.IO.File]::ReadAllBytes($Dest)
            if ([System.Linq.Enumerable]::SequenceEqual($srcBytes, $destBytes)) { return "verified" }
        } catch {
            LogDetail "Copy-FanoutBinary: cannot read ${Dest}: $($_.Exception.Message) (it is replaced)"
        }
    }
    if ($DryRun) {
        if ($exists) { Log "[DRY RUN] Would update: $ItemName (binary) -> $Dest" }
        else { Log "[DRY RUN] Would create: $ItemName (binary) -> $Dest" }
        return "verified"
    }
    try {
        [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Dest)) | Out-Null
    } catch {
        Write-AitError $ToolName "Failed: $ItemName" "cannot create the directory of ${Dest}: $($_.Exception.Message)"
        return "failed"
    }
    if ($exists) {
        Backup-File -FilePath $Dest
        if (-not $script:BackupFileOk) {
            Write-AitError $ToolName "Failed: $ItemName" "backup of $Dest failed -- nothing written"
            return "failed"
        }
    }
    $tmp = "$Dest.aitools-tmp.$PID"
    try {
        [System.IO.File]::Copy($Source, $tmp, $true)
        if (-not [System.Linq.Enumerable]::SequenceEqual($srcBytes, [System.IO.File]::ReadAllBytes($tmp))) { throw "the copy differs from the source" }
        [System.IO.File]::Move($tmp, $Dest, $true)
        if (-not [System.Linq.Enumerable]::SequenceEqual($srcBytes, [System.IO.File]::ReadAllBytes($Dest))) { throw "the written file differs from the source" }
    } catch {
        if ([System.IO.File]::Exists($tmp)) {
            try { [System.IO.File]::Delete($tmp) } catch { LogDetail "Copy-FanoutBinary: cannot remove ${tmp}: $($_.Exception.Message)" }
        }
        Write-AitError $ToolName "Failed: $ItemName" "cannot write $Dest (binary): $($_.Exception.Message)"
        return "failed"
    }
    if ($exists) {
        LogOk "Updated: $ItemName (binary, no review: source wins; backup kept) -> $Dest"
        return "updated"
    }
    LogOk "Created: $ItemName (binary) -> $Dest"
    return "created"
}

# Test-FanoutSkillReserved Name: $true when Name is a skills directory name
# Claude Code owns (synced, anthropic-skills*; case-insensitive): the fan-out
# never writes or removes it. Parity: _fanout_skill_reserved in aitools-lib.sh.
function Test-FanoutSkillReserved([string]$Name) {
    $lc = $Name.ToLowerInvariant()
    return ($lc -ceq "synced" -or $lc.StartsWith("anthropic-skills", [StringComparison]::Ordinal))
}

# Test-FanoutDirMatchesIgnoringJunk Target Candidate: Test-FanoutDirMatches on
# a temp copy of Target without OS junk files (.DS_Store, Thumbs.db,
# desktop.ini, any depth, case-insensitive), so a Finder or Explorer file never
# blocks a retired prune. Same return codes; 2 also when the temp copy fails
# (detail log). A Target that is or holds a symlink, junction or other reparse
# point is 1 before any copy (Test-FanoutTreeHasReparse; 2 when it cannot be
# listed): Copy-DirectoryTree follows links, so the temp copy would hide one
# from Test-FanoutDirMatches (PR #291 review N1, e238-3; the .sh's cp -R
# copies a link as a link). The temp copy is removed with Remove-FanoutTree (a
# ReadOnly file in it does not leave it behind). Parity:
# _fanout_matches_ignoring_junk in aitools-lib.sh.
function Test-FanoutDirMatchesIgnoringJunk([string]$Target, [string]$Candidate) {
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    # A missing Target reads as all attributes set: 1, as in Test-FanoutDirMatches
    if (([System.IO.DirectoryInfo]::new($Target)).Attributes -band $reparse) { return 1 }
    $hasLink = Test-FanoutTreeHasReparse $Target
    if ($hasLink -ne 0) { return $hasLink }
    $tmpd = Join-Path ([System.IO.Path]::GetTempPath()) ("aitools-fanout-" + [guid]::NewGuid().ToString("N"))
    try {
        Copy-DirectoryTree -Source $Target -Dest (Join-Path $tmpd "t")
        foreach ($f in [System.IO.Directory]::EnumerateFiles((Join-Path $tmpd "t"), "*", [System.IO.SearchOption]::AllDirectories)) {
            $info = [System.IO.FileInfo]::new($f)
            if ($info.Attributes -band $reparse) { continue }
            if ($info.Name.ToLowerInvariant() -in @(".ds_store", "thumbs.db", "desktop.ini")) {
                if ($info.Attributes -band [System.IO.FileAttributes]::ReadOnly) { $info.Attributes = $info.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly) }
                [System.IO.File]::Delete($f)
            }
        }
    } catch {
        LogDetail "fanout: cannot copy $Target to compare it: $($_.Exception.Message)"
        if ([System.IO.Directory]::Exists($tmpd)) {
            try { Remove-FanoutTree $tmpd } catch { LogDetail "fanout: cannot remove ${tmpd}: $($_.Exception.Message)" }
        }
        return 2
    }
    $rc = Test-FanoutDirMatches (Join-Path $tmpd "t") $Candidate
    try { Remove-FanoutTree $tmpd } catch { LogDetail "fanout: cannot remove ${tmpd}: $($_.Exception.Message)" }
    return $rc
}

# Remove-FanoutTree Path: delete the directory tree Path (Directory.Delete,
# recursive) after clearing the ReadOnly attribute on the regular files and
# directories inside it: on Windows Directory.Delete fails on a ReadOnly file,
# and File.Copy (Copy-DirectoryTree) keeps the attribute, so a backup copy
# holds it too (PR #291 review N9). A symlink, junction or other reparse point
# inside is never followed and its attribute never changed (Directory.Delete
# removes the link, not its target); Path itself being one throws, nothing
# removed. Throws when an entry cannot be listed or changed, when the delete
# fails, or when Path is still there after it. Accepted limits: a file hard
# linked from outside Path loses ReadOnly there too (NTFS keeps attributes per
# file, not per link; callers remove only a copy proven to match the harness
# copy), and a delete that fails partway does not restore ReadOnly on what is
# left (the verified backup keeps it). Used by
# Invoke-FanoutBackupRemove, Remove-FanoutOldDestBackups and
# Test-FanoutDirMatchesIgnoringJunk. Parity: rm -rf in aitools-lib.sh (there a
# read-only file in a writable directory is no obstacle).
function Remove-FanoutTree([string]$Path) {
    $ro = [System.IO.FileAttributes]::ReadOnly
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    $rootInfo = [System.IO.DirectoryInfo]::new($Path)
    if (-not $rootInfo.Exists) { return }
    if ($rootInfo.Attributes -band $reparse) { throw "$Path is a symlink or junction -- not removed" }
    $stack = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]
    $stack.Push($rootInfo)
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        if ($d.Attributes -band $ro) { $d.Attributes = $d.Attributes -band (-bnot $ro) }
        foreach ($e in $d.GetFileSystemInfos()) {
            if ($e.Attributes -band $reparse) { continue }
            if ($e -is [System.IO.DirectoryInfo]) { $stack.Push($e); continue }
            if ($e.Attributes -band $ro) { $e.Attributes = $e.Attributes -band (-bnot $ro) }
        }
    }
    [System.IO.Directory]::Delete($Path, $true)
    if ([System.IO.Directory]::Exists($Path)) { throw "still present after the delete" }
}

# Remove-FanoutOldDestBackups DestDir Keep: remove all but the newest Keep
# DestDir.bak.<UTC>[-n] directories beside DestDir (literal name match, never a
# wildcard; the pattern Backup-Dir prunes) with Remove-FanoutTree, so an old
# backup holding a ReadOnly file goes too. Failures are warnings.
# Parity: _fanout_prune_dest_backups in aitools-lib.sh.
function Remove-FanoutOldDestBackups([string]$DestDir, [int]$Keep) {
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    $parent = [System.IO.Path]::GetDirectoryName($DestDir)
    $pattern = '\A' + [regex]::Escape([System.IO.Path]::GetFileName($DestDir)) + '\.bak\.[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{6}Z(?:-[0-9]+)?\z'
    try {
        [string[]]$names = @([System.IO.DirectoryInfo]::new($parent).GetDirectories() | Where-Object {
            $_.Name -cmatch $pattern -and -not ($_.Attributes -band $reparse)
        } | ForEach-Object { $_.Name })
    } catch {
        LogWarn "Could not prune old backups of $DestDir -- cannot list ${parent}: $($_.Exception.Message)"
        return
    }
    [Array]::Sort($names, [StringComparer]::Ordinal)
    [Array]::Reverse($names)
    for ($i = $Keep; $i -lt $names.Count; $i++) {
        $old = Join-Path $parent $names[$i]
        try {
            Remove-FanoutTree $old
            Log "Pruned old backup: $old"
        } catch {
            LogWarn "Could not prune old backup ${old}: $($_.Exception.Message)"
        }
    }
}

# Invoke-FanoutBackupRemove -ToolName -DestDir -Path -Name -What -RemovedWhat
# -Why -State: back up the fan-out's copy Path (DestDir\Name) to
# DestDir.bak.<UTC>\Name beside DestDir and remove it; the one
# backup-and-remove step of the retired prune and the collision cleanup
# (Invoke-HarnessSkillsFanout) and of Invoke-LocalSkillsPrune (RFI d8de-24).
# The caller has proven Path the fan-out's copy and refused one that holds a
# reparse point (Test-FanoutTreeHasReparse), and passes one -State hashtable
# per run, @{ BakRoot = ""; Backed = 0 }: one DestDir.bak.<UTC> directory per
# run, made on the first copy (lazily). The copy is Copy-DirectoryTree
# (directory modes as cp -R keeps them, off Windows) verified with
# Test-FanoutDirMatches; the newest 5 DestDir.bak.<UTC> directories are kept,
# rotated only after this run's first verified copy (PR #291 review N3). A
# failed backup: one Write-AitError ToolName "Not removed: Name (What)" with
# its reason, a failed tracker item, its partial copy removed, and the backup
# directory too while it holds no verified copy. The copy is removed with
# Remove-FanoutTree (ReadOnly files and directories inside are no obstacle,
# PR #291 review N9); a failed remove: one Write-AitError ToolName "Cannot
# remove Path (What; it may be partly removed; backup in ...)" with the
# reason, a failed tracker item. Removed: an info log "Removed Name
# (RemovedWhat; Why; backup in ...)" and a "removed" tracker item.
# Parity: _fanout_backup_remove in aitools-lib.sh.
function Invoke-FanoutBackupRemove {
    param(
        [string]$ToolName,
        [string]$DestDir,
        [string]$Path,
        [string]$Name,
        [string]$What,
        [string]$RemovedWhat,
        [string]$Why,
        [hashtable]$State
    )
    if (-not $State.BakRoot) {
        $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHHmmssZ")
        $root = "${DestDir}.bak.${ts}"
        $bn = 0
        while (Test-Path -LiteralPath $root) { $bn++; $root = "${DestDir}.bak.${ts}-$bn" }
        $State.BakRoot = $root
        try {
            [System.IO.Directory]::CreateDirectory($root) | Out-Null
        } catch {
            Write-AitWarn $ToolName "Cannot create the backup directory ${root}: $($_.Exception.Message)"
        }
    }
    $bakRoot = $State.BakRoot
    $bakDir = Join-Path $bakRoot $Name
    $backed = $false
    $made = $false
    $bakWhy = "no backup directory"
    if ((Test-Path -LiteralPath $bakRoot -PathType Container) -and -not (Test-Path -LiteralPath $bakDir)) {
        $made = $true
        try {
            Copy-DirectoryTree -Source $Path -Dest $bakDir
            # Directory modes as cp -R keeps them (the .sh), not the default
            if (-not $IsWindows) {
                $rootFull = [System.IO.Path]::GetFullPath($Path)
                foreach ($d in @($rootFull) + @([System.IO.Directory]::EnumerateDirectories($rootFull, "*", [System.IO.SearchOption]::AllDirectories))) {
                    $to = Join-Path $bakDir ([System.IO.Path]::GetRelativePath($rootFull, $d))
                    if ([System.IO.Directory]::Exists($to) -and $null -eq ([System.IO.FileInfo]::new($to)).LinkTarget) {
                        [System.IO.File]::SetUnixFileMode($to, [System.IO.File]::GetUnixFileMode($d))
                    }
                }
            }
            $bakWhy = "the copy differs"
            $backed = ((Test-FanoutDirMatches $Path $bakDir) -eq 0)
        } catch {
            $bakWhy = $_.Exception.Message
            $backed = $false
        }
    }
    if (-not $backed) {
        Write-AitError $ToolName "Not removed: $Name ($What)" "backup to $bakRoot failed: $bakWhy"
        Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $Name
        # Leave no partial copy, and no backup directory that holds nothing
        # (PR #291 review N3); a failure is a detail log line
        if ($made -and (Test-Path -LiteralPath $bakDir)) {
            try { Remove-FanoutTree $bakDir } catch { LogDetail "fanout: cannot remove the partial backup ${bakDir}: $($_.Exception.Message)" }
        }
        if ($State.Backed -eq 0 -and (Test-Path -LiteralPath $bakRoot -PathType Container)) {
            try {
                [System.IO.Directory]::Delete($bakRoot, $false)
                $State.BakRoot = ""
            } catch {
                LogDetail "fanout: cannot remove the empty backup directory ${bakRoot}: $($_.Exception.Message)"
            }
        }
        return
    }
    $State.Backed = $State.Backed + 1
    if ($State.Backed -eq 1) {
        # Keep the newest 5 DestDir.bak.<UTC> directories (this one included),
        # rotated only once this run's backup holds a verified copy
        Remove-FanoutOldDestBackups $DestDir 5
    }
    $rmWhy = ""
    try {
        Remove-FanoutTree $Path
    } catch {
        $rmWhy = $_.Exception.Message
    }
    if ($rmWhy -or (Test-Path -LiteralPath $Path)) {
        if (-not $rmWhy) { $rmWhy = "still present" }
        Write-AitError $ToolName "Cannot remove $Path ($What; it may be partly removed; backup in $bakDir)" "$rmWhy"
        Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $Name
        return
    }
    Log "Removed $Name ($RemovedWhat; $Why; backup in $bakRoot)"
    Record-DeployOutcome -Outcome "removed" -ToolName $ToolName -ItemName $Name
}

# ---------------------------------------------------------------------------
# Invoke-HarnessSkillsFanout -ToolName -DestDir -AitoolsRepo -Dotprofile
# Skills fan-out (plans/skills-and-rules-fanout.md section 3.4): every skill
# directory in .aitools\skills (deploy-harness fills it, first source wins,
# and writes the skills manifest) except the ones the manifest retires ->
# DestDir\<name>\** through Deploy-ManagedFile, one item per file
# ("<name>/<rel>"). Callers: setup-user-claude ("claude skills",
# .claude\skills) and setup-user-cursor ("cursor skills", .cursor\skills).
#   -ToolName     summary tool name
#   -DestDir      the tool's skills directory (created when missing)
#   -AitoolsRepo  the aitools git checkout (adopt targets of shared and
#                 aitools skills); "" = none (deploy/ copy, package payload,
#                 Cursor)
#   -Dotprofile   the dotprofile (adopt target of dotprofile skills); "" = none
# Behaviour: names compared case-insensitively; hidden and *.bak.* entries
# skipped (also *.bak.* file names inside a skill); a top-level file ignored
# with a log line; a dangling symlink, a case-only duplicate name and an
# unexpected deploy result are failed items; the executable bit follows the
# harness copy (not on Windows). DestDir\<name> that is a symlink or a file is
# never written (preserved, WARN, one ACTION row), nor is any directory in
# DestDir the fan-out did not deploy this run (third-party skills, the
# firecrawl symlinks). The copy of a retired skill is removed only when
# Test-FanoutDirMatches says it holds the harness copy's files
# (.aitools\skills\<name> or a <name>.bak.* backup there), after a verified
# backup to DestDir.bak.<UTC>\<name>\ beside DestDir (not in DestDir, where the
# tool would still load it as a skill); else kept, WARN and one ACTION row;
# OS junk files (.DS_Store, Thumbs.db, desktop.ini) in the copy do not block
# it; a copy holding a symlink, junction or other reparse point is kept, never
# followed (Test-FanoutTreeHasReparse runs first, as in Invoke-LocalSkillsPrune;
# PR #291 review N1, e238-3). Backup and removal: Invoke-FanoutBackupRemove
# (one DestDir.bak.<UTC> directory per run, made lazily; the newest 5 kept,
# rotated only after this run's first verified copy; a failed backup leaves
# neither its partial copy nor an empty backup directory; ReadOnly files are
# no obstacle to the removal, PR #291 review N9). The collision cleanup
# (-SkipSkills) follows the same rules. A file with a NUL
# byte or invalid UTF-8 is copied byte for byte (no review menu, backup kept).
# The names synced and anthropic-skills* belong to Claude Code: a harness
# skill of that name is a failed item, never written, and is never removed
# from DestDir. No .aitools\skills: info log only, no row (setup-user-skills,
# the fallback, owns the ToolName rows then). $DryRun writes nothing. Returns nothing (each failure is one
# Write-AitError under ToolName, counted in $errors for the caller's exit footer; each warning one
# Write-AitWarn; the tracker writes the OK status record); [x]abort at a review
# exits 2 from the library. .NET IO for every name (no wildcard paths: a
# name with [ ] * ? works). Parity: fanout_harness_skills in aitools-lib.sh.
# ---------------------------------------------------------------------------
function Invoke-HarnessSkillsFanout {
    param(
        [string]$ToolName,
        [string]$DestDir,
        [string]$AitoolsRepo = "",
        [string]$Dotprofile = "",
        [hashtable]$SkipSkills = $null
    )
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $fsSrc = Join-Path (Join-Path $homeDir ".aitools") "skills"
    $fsManifest = Join-Path $fsSrc ".aitools-skills-manifest"
    if (-not $ToolName -or -not $DestDir) {
        $shownTool = if ($ToolName) { $ToolName } else { "skills" }
        Write-AitError $shownTool "fan-out not run" "Invoke-HarnessSkillsFanout: -ToolName and -DestDir are required (caller bug)"
        return
    }
    if ($DestDir.Length -gt 1) { $DestDir = $DestDir.TrimEnd('/', '\') }
    $who = switch -CaseSensitive ($ToolName) {
        "claude skills"      { "Claude Code" }
        "cursor skills"      { "Cursor" }
        "antigravity skills" { "Antigravity" }
        "agents skills"      { "Agents" }
        default              { $ToolName }
    }
    # DestDir as the ACTION rows show it: ~/... under the home directory, forward slashes
    $shown = $DestDir
    if ($homeDir -and $DestDir.StartsWith($homeDir + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        $shown = "~/" + $DestDir.Substring($homeDir.Length + 1)
    }
    $shown = $shown -replace '\\', '/'

    if (-not (Test-Path -LiteralPath $fsSrc -PathType Container)) {
        # No row: setup-user-skills (the fallback deployer, FO-6) owns this
        # tool's rows when .aitools\skills does not exist (PR #125 review N2)
        Log "No harness skills at $fsSrc (deploy-harness has not run) -- skipping; setup-user-skills deploys skills"
        return
    }
    try {
        $entries = Get-FanoutSortedNames $fsSrc
    } catch {
        Write-AitError $ToolName "cannot read harness skills" "cannot list ${fsSrc}: $($_.Exception.Message)"
        return
    }

    # Skills manifest: each skill's source (adopt target) and the retired names.
    # Without one every skill is fanned out, none is retired, adopt not offered.
    $mOk = $false
    $mFailed = $false
    $sourceOf = @{}   # name -> source; hashtable keys are case-insensitive
    $retired = New-Object System.Collections.Generic.List[string]
    $retiredSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-Path -LiteralPath $fsManifest)) {
        Log "No skills manifest at $fsManifest -- every skill fanned out, none retired, adopt not offered"
    } else {
        $manifest = $null
        try {
            $manifest = Read-HarnessManifest -Path $fsManifest -Kind "skills"
        } catch {
            Write-AitError $ToolName "cannot read skills manifest" "${fsManifest}: $($_.Exception.Message) -- every skill fanned out, none retired"
            $mFailed = $true
        }
        if ($manifest -and $manifest.Status -eq "header-bad") {
            Write-AitAction $ToolName "Skills manifest ${fsManifest}: the first line is not `"$skillsManifestHeader`" -- every skill fanned out, none retired, adopt not offered -- Run aitools to rebuild ~/.aitools/skills and its manifest" "Run aitools to rebuild ~/.aitools/skills and its manifest"
        } elseif ($manifest) {
            $mOk = $true
            # One warning per ignored line; the ACTION once (Write-AitAction de-duplicates it)
            foreach ($bad in $manifest.Invalid) { Write-AitAction $ToolName "Skills manifest ${fsManifest}: line ignored: $bad -- Run aitools to rebuild ~/.aitools/skills and its manifest" "Run aitools to rebuild ~/.aitools/skills and its manifest" }
            foreach ($r in $manifest.Rules) {
                if ($r.Source -ceq "retired") {
                    $retired.Add($r.Name); [void]$retiredSet.Add($r.Name)
                } else {
                    $sourceOf[$r.Name] = $r.Source
                }
            }
        }
    }

    # Optional caller-supplied skip map (e.g. skills owned by another enabled
    # Antigravity plugin, RFI 1d6c-23): skillName -> ownerPlugin
    $skipMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($null -ne $SkipSkills) {
        foreach ($skKey in @($SkipSkills.Keys)) {
            if ($skKey) { $skipMap[[string]$skKey] = [string]$SkipSkills[$skKey] }
        }
    }

    # Skill directories: every entry whose kind is "skill", not retired, not skipped
    $skills = New-Object System.Collections.Generic.List[string]
    $broken = New-Object System.Collections.Generic.List[string]
    $collisionRm = New-Object System.Collections.Generic.List[string]
    $collisionDetails = New-Object System.Collections.Generic.List[string]
    foreach ($ent in $entries) {
        if ((Get-SkillNameKind $ent) -ne "skill") { continue }   # hidden (the manifest), *.bak.* (deploy-harness backups)
        if ($retiredSet.Contains($ent)) {
            Log "Not fanned out: $ent (retired in the skills manifest)"
            continue
        }
        if ($skipMap.ContainsKey($ent)) {
            $skOwner = $skipMap[$ent]
            if ($skOwner) {
                Log "Not fanned out: $ent (owned by enabled plugin '$skOwner')"
                $collisionDetails.Add("${ent}: owned by plugin $skOwner")
            } else {
                Log "Not fanned out: $ent (skipped by collision guard)"
                $collisionDetails.Add("${ent}: skipped (collision guard)")
            }
            $collisionRm.Add($ent)
            continue
        }
        $entPath = Join-Path $fsSrc $ent
        try {
            $type = Get-FanoutEntryType -Path $entPath -Follow
        } catch {
            LogDetail "${ToolName}: cannot stat ${entPath}: $($_.Exception.Message)"
            $type = "missing"
        }
        if ($type -eq "missing") { $broken.Add($ent); continue }
        if ($type -ne "dir") {
            Log "Ignoring non-skill file in harness skills: $ent (only skill directories are fanned out)"
            continue
        }
        $skills.Add($ent)
    }

    if ($skills.Count -eq 0 -and $broken.Count -eq 0 -and $retired.Count -eq 0 -and $collisionRm.Count -eq 0) {
        Log "No skills in $fsSrc -- skipping"
        # An unreadable manifest already recorded this tool's error
        if (-not $mFailed) { Write-Summary "OK" $ToolName "n/a (no harness skills)" }
        return
    }
    if ($DryRun) {
        # The dry run predicts the real run's outcome for a DestDir that is not a directory
        if ((Test-Path -LiteralPath $DestDir) -and -not (Test-Path -LiteralPath $DestDir -PathType Container)) {
            Write-AitError $ToolName "cannot create skills dir" "$DestDir (a file is in the way) [DRY RUN]"
            return
        }
    } else {
        Backup-Dir -DirPath $DestDir
        if (-not (Test-Path -LiteralPath $DestDir -PathType Container)) {
            $mkdirError = ""
            try {
                [System.IO.Directory]::CreateDirectory($DestDir) | Out-Null
            } catch {
                $mkdirError = $_.Exception.Message
            }
            # Re-check: a file in the way (parity with mkdir -p in the .sh)
            if (-not (Test-Path -LiteralPath $DestDir -PathType Container)) {
                if (-not $mkdirError) { $mkdirError = "not a directory" }
                Write-AitError $ToolName "cannot create skills dir" "${DestDir}: $mkdirError"
                return
            }
        }
    }

    Initialize-DeployTracker
    $errorsBefore = $script:errors
    if ($mFailed) {
        Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName ".aitools-skills-manifest"
    }
    foreach ($b in $broken) {
        Write-AitError $ToolName "Failed: $b" "dangling symlink in $fsSrc"
        Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $b
    }

    # Per skill: claim the name, check DestDir\<name>, list its files
    $owned = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $kept = New-Object System.Collections.Generic.List[string]
    $list = New-Object System.Collections.Generic.List[object]   # @{ Name; Rel }
    foreach ($ent in $skills) {
        # A name Claude Code owns in its skills directory: never written
        if (Test-FanoutSkillReserved $ent) {
            Write-AitError $ToolName "Not fanned out: $ent" "a reserved skills directory name (synced and anthropic-skills* belong to Claude Code) -- rename the harness skill"
            Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $ent
            continue
        }
        # Two harness skills whose names differ only in case (possible on a
        # case-sensitive file system) map to one directory here: the first wins
        if ($owned.Contains($ent)) {
            Write-AitError $ToolName "Skipped duplicate: $ent" "a harness skill whose name differs only in case was already fanned out"
            Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $ent
            continue
        }
        [void]$owned.Add($ent)
        $destEnt = Join-Path $DestDir $ent
        # A symlink (dangling too: LinkTarget is set) or a file (not a directory)
        $destIsLink = $null -ne ([System.IO.FileInfo]::new($destEnt)).LinkTarget
        if ($destIsLink -or [System.IO.File]::Exists($destEnt)) {
            Write-AitWarn $ToolName "Kept ${ent}: not a directory this fan-out owns ($destEnt is a symlink or a file) -- the harness copy is not deployed; move it aside to get the aitools copy"
            Record-DeployOutcome -Outcome "preserved" -ToolName $ToolName -ItemName $ent
            $kept.Add($ent)
            continue
        }
        # Files under the skill: real directories walked (symlinked ones not
        # followed), regular files (or symlinks to one) listed, *.bak.* base
        # names skipped
        $files = New-Object System.Collections.Generic.List[object]   # @{ Rel; IsFile }
        $walkError = ""
        $stack = New-Object System.Collections.Generic.Stack[string]
        $stack.Push("")
        $root = Join-Path $fsSrc $ent
        while ($stack.Count -gt 0 -and -not $walkError) {
            $rel = $stack.Pop()
            $dir = if ($rel -eq "") { $root } else { Join-Path $root $rel }
            try {
                $children = @([System.IO.DirectoryInfo]::new($dir).GetFileSystemInfos())
            } catch {
                $walkError = "cannot list ${dir}: $($_.Exception.Message)"
                break
            }
            foreach ($c in $children) {
                $r = if ($rel -eq "") { $c.Name } else { "$rel/$($c.Name)" }
                if ($c -is [System.IO.DirectoryInfo] -and -not ($c.Attributes -band $reparse)) { $stack.Push($r); continue }
                if ($c.Name -like "*.bak.*") { continue }
                try {
                    $ctype = Get-FanoutEntryType -Path $c.FullName -Follow
                } catch {
                    LogDetail "${ToolName}: cannot stat $($c.FullName): $($_.Exception.Message)"
                    $ctype = "other"
                }
                $files.Add(@{ Rel = $r; IsFile = ($ctype -eq "file") })
            }
        }
        if ($walkError) {
            Write-AitError $ToolName "Failed: $ent" "$walkError"
            Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $ent
            continue
        }
        [string[]]$rels = @($files | ForEach-Object { $_.Rel })
        [object[]]$fileArr = $files.ToArray()
        [Array]::Sort($rels, $fileArr, [StringComparer]::Ordinal)
        foreach ($f in $fileArr) {
            if ($f.IsFile) { $list.Add(@{ Name = $ent; Rel = $f.Rel }) }
            else { Log "Ignoring non-file in harness skills: $ent/$($f.Rel)" }
        }
    }

    # Deploy loop. [x]abort exits 2 from the library here: no ToolName row is
    # written.
    $deployed = New-Object System.Collections.Generic.List[string]   # deployed file paths (validation)
    foreach ($item in $list) {
        $name = $item.Name
        $rel = $item.Rel
        $itemName = "$name/$rel"
        $srcFile = Join-Path (Join-Path $fsSrc $name) $rel
        $destFile = Join-Path (Join-Path $DestDir $name) $rel
        $mSrc = ""
        $adopt = ""
        if ($mOk -and $sourceOf.ContainsKey($name)) {
            $mSrc = $sourceOf[$name]
            $aBase = ""
            if ($mSrc -ceq "shared" -and $AitoolsRepo) {
                $aBase = Join-Path (Join-Path $AitoolsRepo "shared") "skills"
            } elseif ($mSrc -ceq "aitools" -and $AitoolsRepo) {
                $aBase = Join-Path (Join-Path $AitoolsRepo ".claude") "skills"
            } elseif ($mSrc -ceq "dotprofile" -and $Dotprofile) {
                $aBase = Join-Path (Join-Path $Dotprofile "claude") "skills"
            }
            if ($aBase) {
                $aCand = Join-Path (Join-Path $aBase $name) $rel
                if (Test-Path -LiteralPath $aCand -PathType Leaf) { $adopt = $aCand }
            }
        }
        $mSrcShown = if ($mSrc) { $mSrc } else { "unknown" }
        $adoptShown = if ($adopt) { $adopt } else { "none" }
        LogDetail "${ToolName}: $itemName source=$mSrcShown adopt=$adoptShown"
        # A file with a NUL byte or invalid UTF-8 is copied byte for byte
        # (reading it as text would corrupt it); text goes through the review menu
        try {
            $isBinary = Test-FanoutBinary $srcFile
            $content = if ($isBinary) { "" } else { [System.IO.File]::ReadAllText($srcFile, [System.Text.UTF8Encoding]::new($false)) }
        } catch {
            Write-AitError $ToolName "Cannot read harness skill file $srcFile" "$($_.Exception.Message)"
            Record-DeployOutcome -Outcome "failed" -ToolName $ToolName -ItemName $itemName
            continue
        }
        if ($isBinary) {
            try {
                $res = Copy-FanoutBinary $srcFile $destFile $itemName $ToolName
            } catch {
                Write-AitError $ToolName "Failed: $itemName" "$($_.Exception.Message)"
                $res = "failed"
            }
        } else {
            if (-not $DryRun) {
                # The library creates a missing parent with New-Item -Path (a
                # wildcard path): create it here with .NET so [ ] in a name works
                try {
                    [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($destFile)) | Out-Null
                } catch {
                    LogDetail "${ToolName}: cannot create the directory of ${destFile}: $($_.Exception.Message) (the deploy reports it)"
                }
            }
            $res = Deploy-ManagedFile -Content $content -DestPath $destFile -ToolName $ToolName -ItemName $itemName -AdoptPath $adopt
        }
        if ($res -notin @("created", "updated", "verified", "accept & adopt", "skipped", "failed")) {
            Write-AitError $ToolName "Unexpected deploy result for $itemName" "$res"
            $res = "failed"
        }
        # The executable bit follows the harness copy (a skill may ship scripts);
        # Windows has no executable bit
        if (-not $DryRun -and -not $IsWindows -and $res -in @("created", "updated", "verified", "accept & adopt") -and
                (Test-Path -LiteralPath $destFile -PathType Leaf)) {
            $xBits = [System.IO.UnixFileMode]::UserExecute -bor [System.IO.UnixFileMode]::GroupExecute -bor [System.IO.UnixFileMode]::OtherExecute
            $xVerb = "set"
            try {
                $srcX = ([System.IO.File]::GetUnixFileMode($srcFile) -band [System.IO.UnixFileMode]::UserExecute) -ne 0
                $destMode = [System.IO.File]::GetUnixFileMode($destFile)
                $destX = ($destMode -band [System.IO.UnixFileMode]::UserExecute) -ne 0
                if ($srcX -and -not $destX) {
                    [System.IO.File]::SetUnixFileMode($destFile, ($destMode -bor $xBits))
                } elseif (-not $srcX -and $destX) {
                    $xVerb = "clear"
                    [System.IO.File]::SetUnixFileMode($destFile, [System.IO.UnixFileMode]([int]$destMode -band (-bnot [int]$xBits)))
                }
            } catch {
                Write-AitError $ToolName "Failed: $itemName" "cannot $xVerb the executable bit on ${destFile}: $($_.Exception.Message)"
                $res = "failed"
            }
        }
        $deployed.Add($destFile)
        Record-DeployOutcome -Outcome $res -ToolName $ToolName -ItemName $itemName
    }
    if ($kept.Count -gt 0) {
        Write-Summary "ACTION" "" "$who skills in $shown not updated (a symlink or a file, not a directory the fan-out owns): $($kept -join ', ') -- move them aside to get the aitools copy"
    }

    # Retired skills: the copy in DestDir is backed up and removed when it holds
    # this fan-out's files -- those of the harness copy or of a backup
    # deploy-harness made when it retired the skill. Any other directory of that
    # name may be the user's own: kept, with a warning.
    $rmKept = New-Object System.Collections.Generic.List[string]
    # One DestDir.bak.<UTC> directory for this run's retired prune and
    # collision cleanup (Invoke-FanoutBackupRemove)
    $bakState = @{ BakRoot = ""; Backed = 0 }
    $dList = @()
    $unlisted = $false
    $rmSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if ($retired.Count -gt 0 -and (Test-Path -LiteralPath $DestDir -PathType Container)) {
        try {
            $dList = Get-FanoutSortedNames $DestDir
        } catch {
            Write-AitWarn $ToolName "Cannot list $DestDir for the retired skills -- $($_.Exception.Message) -- check its permissions"
            $dList = @()
            $unlisted = $true
        }
    }
    foreach ($rm in $retired) {
        # Deployed this run under a name that differs only in case
        if ($owned.Contains($rm)) { continue }
        # A name Claude Code owns is never removed
        if (Test-FanoutSkillReserved $rm) { continue }
        # The copy in DestDir, found case-insensitively; a real directory only
        $rmPath = ""
        foreach ($n in $dList) {
            if (-not [string]::Equals($n, $rm, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $cand = Join-Path $DestDir $n
            if ([System.IO.Directory]::Exists($cand) -and $null -eq ([System.IO.FileInfo]::new($cand)).LinkTarget) { $rmPath = $cand; break }
        }
        if (-not $rmPath) { continue }
        $rmDir = [System.IO.Path]::GetFileName($rmPath)
        # Reported here (kept, failed or removed): not counted again as preserved
        [void]$rmSeen.Add($rmDir)
        $cands = New-Object System.Collections.Generic.List[string]
        $cands.Add((Join-Path $fsSrc $rm))
        try {
            foreach ($n in (Get-FanoutSortedNames $fsSrc)) {
                if ($n.StartsWith("$rm.bak.", [StringComparison]::Ordinal)) { $cands.Add((Join-Path $fsSrc $n)) }
            }
        } catch {
            Write-AitWarn $ToolName "Cannot list the backups of $rm in ${fsSrc}: $($_.Exception.Message)"
        }
        $why = ""
        # A copy holding a link is never the fan-out's copy: refused before the
        # comparison, which copies with Copy-DirectoryTree and would follow it
        # (PR #291 review N1, e238-3; as Invoke-LocalSkillsPrune)
        $hasLink = Test-FanoutTreeHasReparse $rmPath
        if ($hasLink -eq 2) { Write-AitWarn $ToolName "Cannot compare $rmPath with the harness copies in $fsSrc" }
        if ($hasLink -eq 0) {
            foreach ($cand in $cands) {
                if (-not (Test-Path -LiteralPath $cand -PathType Container)) { continue }
                # OS junk files (.DS_Store, Thumbs.db, desktop.ini) in the copy do not count
                $rc = Test-FanoutDirMatchesIgnoringJunk $rmPath $cand
                if ($rc -eq 0) {
                    $why = "same files as $([System.IO.Path]::GetFileName($cand))"
                    break
                }
                if ($rc -ne 1) { Write-AitWarn $ToolName "Cannot compare $rmPath with $cand" }
            }
        }
        if (-not $why) {
            Write-AitWarn $ToolName "Kept ${rmDir}: the skills manifest retires $rm, but this directory matches no harness copy (it may be your own) -- $who still loads it; delete it if it is an old fan-out copy"
            $rmKept.Add($rmDir)
            continue
        }
        if ($DryRun) {
            Log "[DRY RUN] Would back up and remove $rmDir (retired skill; $why)"
            continue
        }
        # Backup beside DestDir (DestDir.bak.<UTC>\<name>, one directory per run), then remove
        Invoke-FanoutBackupRemove -ToolName $ToolName -DestDir $DestDir -Path $rmPath -Name $rmDir -What "retired skill" -RemovedWhat "retired skill" -Why $why -State $bakState
    }
    if ($rmKept.Count -gt 0) {
        Write-Summary "ACTION" "" "$who still loads retired skills in ${shown}: $($rmKept -join ', ') -- delete them unless you wrote them"
    }

    # Collision-guard cleanup: if a skill skipped by -SkipSkills was previously
    # fanned out by us into DestDir (matches .aitools\skills\<name> or a .bak.*
    # backup), back it up and remove our stale copy so it cannot shadow the
    # enabled plugin. Any user-modified directory of that name is kept with a warning.
    if ($collisionRm.Count -gt 0 -and (Test-Path -LiteralPath $DestDir -PathType Container)) {
        if ($dList.Count -eq 0 -and -not $unlisted) {
            try {
                $dList = Get-FanoutSortedNames $DestDir
            } catch {
                Write-AitWarn $ToolName "Cannot list $DestDir for colliding skills -- $($_.Exception.Message) -- check its permissions"
                $dList = @()
                $unlisted = $true
            }
        }
        foreach ($cm in $collisionRm) {
            if ($owned.Contains($cm)) { continue }
            if (Test-FanoutSkillReserved $cm) { continue }
            $rmPath = ""
            foreach ($n in $dList) {
                if (-not [string]::Equals($n, $cm, [StringComparison]::OrdinalIgnoreCase)) { continue }
                $cand = Join-Path $DestDir $n
                if ([System.IO.Directory]::Exists($cand) -and $null -eq ([System.IO.FileInfo]::new($cand)).LinkTarget) { $rmPath = $cand; break }
            }
            if (-not $rmPath) { continue }
            $rmDir = [System.IO.Path]::GetFileName($rmPath)
            [void]$rmSeen.Add($rmDir)
            $cands = New-Object System.Collections.Generic.List[string]
            $cands.Add((Join-Path $fsSrc $cm))
            try {
                foreach ($n in (Get-FanoutSortedNames $fsSrc)) {
                    if ($n.StartsWith("$cm.bak.", [StringComparison]::Ordinal)) { $cands.Add((Join-Path $fsSrc $n)) }
                }
            } catch {
                Write-AitWarn $ToolName "Cannot list the backups of $cm in ${fsSrc}: $($_.Exception.Message)"
            }
            $why = ""
            # A copy holding a link is never the fan-out's copy (as above)
            $hasLink = Test-FanoutTreeHasReparse $rmPath
            if ($hasLink -eq 2) { Write-AitWarn $ToolName "Cannot compare $rmPath with the harness copies in $fsSrc" }
            if ($hasLink -eq 0) {
                foreach ($cand in $cands) {
                    if (-not (Test-Path -LiteralPath $cand -PathType Container)) { continue }
                    $rc = Test-FanoutDirMatchesIgnoringJunk $rmPath $cand
                    if ($rc -eq 0) {
                        $why = "same files as $([System.IO.Path]::GetFileName($cand))"
                        break
                    }
                    if ($rc -ne 1) { Write-AitWarn $ToolName "Cannot compare $rmPath with $cand" }
                }
            }
            if (-not $why) {
                Write-AitWarn $ToolName "Kept ${rmDir}: collides with an enabled plugin, but this directory matches no harness copy (it may be your own) -- $who still loads it; delete it if it is an old fan-out copy"
                continue
            }
            if ($DryRun) {
                Log "[DRY RUN] Would back up and remove $rmDir (collides with enabled plugin; $why)"
                continue
            }
            # The same backup directory as the retired prune of this run
            Invoke-FanoutBackupRemove -ToolName $ToolName -DestDir $DestDir -Path $rmPath -Name $rmDir -What "collides with enabled plugin" -RemovedWhat "collides with enabled plugin" -Why $why -State $bakState
        }
    }

    foreach ($cd in $collisionDetails) {
        Write-Summary "DETAIL" $ToolName $cd
    }

    if ($DryRun) {
        if ($unlisted) {
            Write-Summary "ACTION" "" "$who skills in $shown cannot be listed: retired skills not checked -- check its permissions"
        }
        # The failures were recorded at the source; the status is one OK record
        $dryText = if ($script:dtFailed -gt 0) { "dry run (no files written), $($script:dtFailed) failed" } else { "dry run (no files written)" }
        Write-Summary "OK" $ToolName $dryText
        return
    }

    # Preserved: skills in DestDir this fan-out did not deploy this run
    # (directories and symlinks; never touched)
    $destNames = @()
    try {
        $destNames = Get-FanoutSortedNames $DestDir
    } catch {
        Write-AitWarn $ToolName "Cannot list $DestDir for the preserved report -- $($_.Exception.Message) -- check its permissions"
        $unlisted = $true
    }
    if ($unlisted) {
        Write-Summary "ACTION" "" "$who skills in $shown cannot be listed: retired skills not checked and other skills not counted -- check its permissions"
    }
    foreach ($n in $destNames) {
        if ((Get-SkillNameKind $n) -ne "skill") { continue }
        $p = Join-Path $DestDir $n
        # A directory or a symlink (dangling too); not a plain file
        if (-not [System.IO.Directory]::Exists($p) -and $null -eq ([System.IO.FileInfo]::new($p)).LinkTarget) { continue }
        if ($rmSeen.Contains($n)) { continue }
        if (-not $owned.Contains($n)) {
            Log "Preserved unmanaged skill: $n"
            Record-DeployOutcome -Outcome "preserved" -ToolName $ToolName -ItemName $n
        }
    }

    # Post-write validation: each deployed file is non-empty (a file whose
    # deploy failed is already reported; the library left it as it was)
    foreach ($f in $deployed) {
        if ((Test-Path -LiteralPath $f -PathType Leaf) -and (Get-Item -LiteralPath $f).Length -eq 0) {
            Write-AitError $ToolName "Validation failed" "$f is empty after deploy"
        }
    }

    $pres = if ($unlisted) { "preserved count unknown (cannot list)" } else { "$($script:dtPreserved) preserved" }
    # The OK status record; every failure (an item, or a validation error) was
    # recorded at its source under $ToolName, so the panel shows the tool red
    Write-DeployTrackerSummary -ToolName $ToolName
    if ($script:dtFailed -gt 0 -or $script:errors -ne $errorsBefore) {
        Log "Skills (${ToolName}): $($script:deployTrackerText), $pres in $DestDir"
    } else {
        LogOk "Skills (${ToolName}): $($script:deployTrackerText), $pres in $DestDir"
    }
}

# Test-FanoutFilesMatchHarness Target HarnessDir: 0 when Target is a real
# directory (not a symlink or other reparse point), every regular file under it
# (recursive; base names *.bak.* and the OS junk files .DS_Store, Thumbs.db and
# desktop.ini ignored, compared case-insensitively) is equal, as
# Test-FanoutTextEqual compares, to the regular file at the same relative path
# under HarnessDir or to one of that file's *.bak.* siblings there (the backups
# Deploy-ManagedFile leaves when it updates a harness file), and it holds at
# least one such file. 1 otherwise: Target or HarnessDir empty; Target missing,
# a file or a reparse point; any non-regular entry under Target (a reparse
# point, never followed; a FIFO, a socket, a device); a file equal to no
# harness file or backup; no file at all. 2 when an entry cannot be read (one
# detail log line per reason, "Test-FanoutFilesMatchHarness: cannot ..."); 2
# wins over 1. Used by Invoke-LocalSkillsPrune.
# Parity: _fanout_files_match_harness in aitools-lib.sh.
function Test-FanoutFilesMatchHarness([string]$Target, [string]$HarnessDir) {
    if ([string]::IsNullOrEmpty($Target) -or [string]::IsNullOrEmpty($HarnessDir)) { return 1 }
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    if (-not (Test-Path -LiteralPath $Target -PathType Container)) { return 1 }
    try {
        $root = [System.IO.DirectoryInfo]::new($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Target))
        if ($root.Attributes -band $reparse) { return 1 }
    } catch {
        LogDetail "Test-FanoutFilesMatchHarness: cannot read ${Target}: $($_.Exception.Message)"
        return 2
    }
    $junk = @(".ds_store", "thumbs.db", "desktop.ini")
    $n = 0; $bad = $false; $err = $false
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push("")
    while ($stack.Count -gt 0) {
        $rel = $stack.Pop()
        $dir = if ($rel -eq "") { $root.FullName } else { Join-Path $root.FullName $rel }
        try {
            $entries = @([System.IO.DirectoryInfo]::new($dir).GetFileSystemInfos())
        } catch {
            LogDetail "Test-FanoutFilesMatchHarness: cannot list ${dir}: $($_.Exception.Message)"
            $err = $true
            continue
        }
        foreach ($e in $entries) {
            $r = if ($rel -eq "") { $e.Name } else { "$rel/$($e.Name)" }
            if ($e.Attributes -band $reparse) { $bad = $true; continue }
            if ($e -is [System.IO.DirectoryInfo]) { $stack.Push($r); continue }
            try {
                $type = Get-FanoutEntryType -Path $e.FullName
            } catch {
                LogDetail "Test-FanoutFilesMatchHarness: cannot read $($e.FullName): $($_.Exception.Message)"
                $err = $true
                continue
            }
            if ($type -ne "file") { $bad = $true; continue }   # FIFO, socket, device
            if ($e.Name -like "*.bak.*" -or $e.Name.ToLowerInvariant() -in $junk) { continue }
            $n++
            try {
                $x = Read-FanoutText $e.FullName
            } catch {
                LogDetail "Test-FanoutFilesMatchHarness: cannot read $($e.FullName): $($_.Exception.Message)"
                $err = $true
                continue
            }
            # The harness file and its *.bak.* siblings, ordinal order
            $hd = if ($rel -eq "") { $HarnessDir } else { Join-Path $HarnessDir $rel }
            $cands = New-Object System.Collections.Generic.List[string]
            $cands.Add((Join-Path $hd $e.Name))
            if ([System.IO.Directory]::Exists($hd)) {
                try {
                    foreach ($s in (Get-FanoutSortedNames $hd)) {
                        if ($s.StartsWith("$($e.Name).bak.", [StringComparison]::Ordinal)) { $cands.Add((Join-Path $hd $s)) }
                    }
                } catch {
                    LogDetail "Test-FanoutFilesMatchHarness: cannot list ${hd}: $($_.Exception.Message)"
                    $err = $true
                }
            }
            $ok = $false
            foreach ($cp in $cands) {
                try {
                    if ((Get-FanoutEntryType -Path $cp -Follow) -ne "file") { continue }
                    $y = Read-FanoutText $cp
                } catch {
                    LogDetail "Test-FanoutFilesMatchHarness: cannot read ${cp}: $($_.Exception.Message)"
                    $err = $true
                    continue
                }
                if ($x -ceq $y) { $ok = $true; break }
            }
            if (-not $ok) { $bad = $true }
        }
    }
    if ($err) { return 2 }
    if ($bad -or $n -eq 0) { return 1 }
    return 0
}

# Test-FanoutTreeHasReparse Path: 1 when the directory Path holds a symlink,
# junction or other reparse point at any depth (never followed), 0 when it
# holds none, 2 when an entry cannot be listed (one detail log line per
# reason). Invoke-LocalSkillsPrune runs it before the <name>.bak.* comparison,
# and the retired prune and collision cleanup of Invoke-HarnessSkillsFanout
# before theirs: Test-FanoutDirMatchesIgnoringJunk copies the tree with
# Copy-DirectoryTree, which follows links, so the comparison alone would not
# see one (PR #291 review N1, e238-3; Test-FanoutDirMatchesIgnoringJunk runs
# it too; the .sh's cp -R copies a link as a link and fanout_dir_matches
# rejects it).
function Test-FanoutTreeHasReparse([string]$Path) {
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    $err = $false
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Path)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        try {
            $entries = @([System.IO.DirectoryInfo]::new($dir).GetFileSystemInfos())
        } catch {
            LogDetail "Test-FanoutTreeHasReparse: cannot list ${dir}: $($_.Exception.Message)"
            $err = $true
            continue
        }
        foreach ($e in $entries) {
            if ($e.Attributes -band $reparse) { return 1 }
            if ($e -is [System.IO.DirectoryInfo]) { $stack.Push($e.FullName) }
        }
    }
    if ($err) { return 2 }
    return 0
}

# ---------------------------------------------------------------------------
# Invoke-LocalSkillsPrune -ToolName -DestDir
# Local prune of old aitools skill copies (RFI d8de-3): on a local machine the
# tool loads .agents\skills (setup-user-agents), so the copies an older fan-out
# left in DestDir are duplicates. Caller: setup-user-cursor.ps1 step 5
# ("cursor skills", .cursor\skills; Windows is always local). A directory
# DestDir\<name> is an aitools copy only when (config-file-safety "Directory
# deployment"):
#   - its name, compared case-insensitively, is a skill directory in
#     .aitools\skills or a retired name (a retired line in the skills
#     manifest, or a <name>.bak.* directory in .aitools\skills), and
#   - every file in it matches (Test-FanoutFilesMatchHarness against
#     .aitools\skills\<name>: the harness file or one of its *.bak.* backups;
#     *.bak.* and OS junk files ignored), or the whole directory matches a
#     .aitools\skills\<name>.bak.* directory (Test-FanoutDirMatchesIgnoringJunk,
#     only for a copy that holds no reparse point: Test-FanoutTreeHasReparse).
# An aitools copy is copied to DestDir.bak.<UTC>\<name>\ beside DestDir (one
# directory per run, verified with Test-FanoutDirMatches) and removed: a
# "removed" tracker item (a DETAIL row), through Invoke-FanoutBackupRemove (the
# step Invoke-HarnessSkillsFanout shares). The newest 5 DestDir.bak.<UTC>
# directories are kept, rotated only after this run's first verified copy; a
# failed backup leaves neither its partial copy nor an empty backup directory;
# ReadOnly files in the copy or in an old backup are no obstacle to removing
# it (Remove-FanoutTree, PR #291 review N9).
# A copy with an aitools name that does not match stays: one Write-AitWarn
# ToolName, and one ACTION row for all of them. A symlink or other reparse
# point at DestDir\<name> or inside a copy is never followed or removed (a copy
# holding one is not an aitools copy); a directory with any other name is the
# user's (info log); hidden and *.bak.* entries and the names synced and
# anthropic-skills* are left alone. No .aitools\skills: nothing can be proven,
# nothing removed (info log). DestDir missing, or itself a symlink or junction
# (LinkTarget set, as the .sh tests -L): nothing to do. Another kind of reparse
# point at DestDir (a cloud-file placeholder, for example) is not a redirect
# and is walked; the checks above still reject any reparse point inside a
# copy. DestDir itself is never created or removed. $DryRun writes nothing and
# logs what it would do. Writes no OK row:
# the caller writes the tool's status. Failures: each one Write-AitError
# ToolName with its reason and a failed tracker item.
# Parity: fanout_prune_local_skills in aitools-lib.sh.
# ---------------------------------------------------------------------------
function Invoke-LocalSkillsPrune {
    param(
        [string]$ToolName,
        [string]$DestDir
    )
    $reparse = [System.IO.FileAttributes]::ReparsePoint
    if (-not $ToolName -or -not $DestDir) {
        $shownTool = if ($ToolName) { $ToolName } else { "skills" }
        Write-AitError $shownTool "prune not run" "Invoke-LocalSkillsPrune: -ToolName and -DestDir are required (caller bug)"
        return
    }
    $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $src = Join-Path (Join-Path $homeDir ".aitools") "skills"
    $manifestPath = Join-Path $src ".aitools-skills-manifest"
    if ($DestDir.Length -gt 1) { $DestDir = $DestDir.TrimEnd('/', '\') }
    $who = switch -CaseSensitive ($ToolName) {
        "cursor skills" { "Cursor" }
        default         { $ToolName }
    }
    # DestDir as the rows show it: ~/... under the home directory, forward slashes
    $shown = $DestDir
    if ($homeDir -and $DestDir.StartsWith($homeDir + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        $shown = "~/" + $DestDir.Substring($homeDir.Length + 1)
    }
    $shown = $shown -replace '\\', '/'

    if ([System.IO.Directory]::Exists($DestDir) -and $null -ne ([System.IO.FileInfo]::new($DestDir)).LinkTarget) {
        Log "$DestDir is a symlink -- never followed; nothing pruned"
        return
    }
    if (-not [System.IO.Directory]::Exists($DestDir)) {
        Log "No $DestDir -- no old aitools skill copies to prune"
        return
    }
    Log "Pruning old aitools skill copies in $DestDir (local: $who loads ~/.agents/skills)"
    if (-not (Test-Path -LiteralPath $src -PathType Container)) {
        Log "No harness skills at $src (deploy-harness has not run) -- old aitools copies in $DestDir cannot be recognised; none removed"
        return
    }
    try {
        $entries = Get-FanoutSortedNames $src
    } catch {
        Write-AitWarn $ToolName "Cannot list $src -- $($_.Exception.Message) -- old aitools copies in $shown not pruned"
        return
    }

    # The aitools names: harness skill directories, backup directories
    # (<name>.bak.*) and the manifest's retired names
    $names = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $harness = New-Object System.Collections.Generic.List[string]
    $baks = New-Object System.Collections.Generic.List[string]
    foreach ($ent in $entries) {
        if (-not [System.IO.Directory]::Exists((Join-Path $src $ent))) { continue }
        switch (Get-SkillNameKind $ent) {
            "skill" { $harness.Add($ent); [void]$names.Add($ent) }
            "backup" {
                $base = [regex]::Replace($ent, '\.bak\..*\z', '', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                if ($base) { $baks.Add($ent); [void]$names.Add($base) }
            }
        }
    }
    if ((Test-Path -LiteralPath $manifestPath) -or $null -ne ([System.IO.FileInfo]::new($manifestPath)).LinkTarget) {
        try {
            $m = Read-HarnessManifest -Path $manifestPath -Kind "skills"
            if ($m.Status -ceq "header-bad") {
                Log "Skills manifest $manifestPath has a bad header -- retired names taken from the backups in $src only"
            } else {
                foreach ($r in $m.Rules) { if ($r.Source -ceq "retired") { [void]$names.Add($r.Name) } }
            }
        } catch {
            Log "Cannot read the skills manifest ($($_.Exception.Message)) -- retired names taken from the backups in $src only"
        }
    }

    try {
        $dList = Get-FanoutSortedNames $DestDir
    } catch {
        Write-AitWarn $ToolName "Cannot list $DestDir -- $($_.Exception.Message) -- old aitools copies not pruned; check its permissions"
        return
    }

    Initialize-DeployTracker
    $kept = New-Object System.Collections.Generic.List[string]
    # One DestDir.bak.<UTC> directory for this run (Invoke-FanoutBackupRemove)
    $bakState = @{ BakRoot = ""; Backed = 0 }
    foreach ($ent in $dList) {
        # Hidden entries and *.bak.* directories are not skills
        if ((Get-SkillNameKind $ent) -ne "skill") { continue }
        $path = Join-Path $DestDir $ent
        # A symlink or junction (listed, so it exists; dangling too)
        $info = [System.IO.FileInfo]::new($path)
        if ($null -ne $info.LinkTarget -or ($info.Attributes -band $reparse)) {
            Log "Preserved ${ent}: a symlink (never followed)"
            continue
        }
        if (-not [System.IO.Directory]::Exists($path)) { continue }
        # Names Claude Code owns are never removed
        if (Test-FanoutSkillReserved $ent) { continue }
        if (-not $names.Contains($ent)) {
            Log "Preserved user skill: $ent"
            continue
        }
        $why = ""
        # Every file equal to the harness copy's file or one of its backups
        foreach ($h in $harness) {
            if (-not [string]::Equals($h, $ent, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $rc = Test-FanoutFilesMatchHarness $path (Join-Path $src $h)
            if ($rc -eq 0) { $why = "its files match $h in ~/.aitools/skills or their backups"; break }
            if ($rc -ne 1) { Write-AitWarn $ToolName "Cannot compare $path with $(Join-Path $src $h)" }
        }
        # Or the whole directory equal to a backup directory of that name; a
        # copy holding a link is never an aitools copy (PR #291 review N1)
        $hasLink = 0
        if (-not $why) {
            $hasLink = Test-FanoutTreeHasReparse $path
            if ($hasLink -eq 2) { Write-AitWarn $ToolName "Cannot compare $path with the backups in $src" }
        }
        if (-not $why -and $hasLink -eq 0) {
            foreach ($b in $baks) {
                if (-not $b.StartsWith("$ent.bak.", [StringComparison]::OrdinalIgnoreCase)) { continue }
                # OS junk files (.DS_Store, Thumbs.db, desktop.ini) in the copy do not count
                $rc = Test-FanoutDirMatchesIgnoringJunk $path (Join-Path $src $b)
                if ($rc -eq 0) { $why = "same files as $b"; break }
                if ($rc -ne 1) { Write-AitWarn $ToolName "Cannot compare $path with $(Join-Path $src $b)" }
            }
        }
        if (-not $why) {
            Write-AitWarn $ToolName "Kept ${ent}: an aitools skill name, but this directory matches no aitools copy (it may be your own) -- $who still loads it beside ~/.agents/skills; delete it if it is an old aitools copy"
            $kept.Add($ent)
            continue
        }
        if ($DryRun) {
            Log "[DRY RUN] Would back up and remove $ent (an old aitools copy; $why)"
            continue
        }
        # Backup beside DestDir (DestDir.bak.<UTC>\<name>, one directory per run), then remove
        Invoke-FanoutBackupRemove -ToolName $ToolName -DestDir $DestDir -Path $path -Name $ent -What "old aitools copy" -RemovedWhat "an old aitools copy" -Why $why -State $bakState
    }
    if ($kept.Count -gt 0) {
        Write-AitLibActionOnce "$who still loads old skill copies in $shown beside ~/.agents/skills: $($kept -join ', ') -- delete them unless you wrote them"
    }
}

# ---------------------------------------------------------------------------
# Write-JsonFieldDetail -What -Detail -LocalLabel -SourceLabel: the element
# lines of an array field under its review header, one per line, colour-coded
# when Test-ReviewColour (red "-" only in LOCAL, green "+" only in SOURCE,
# yellow "~" changed), after a legend. Each line also goes to deploy.log
# (detail). Parity: _json_field_detail in aitools-lib.sh.
# ---------------------------------------------------------------------------
function Write-JsonFieldDetail([string]$What, [string]$Detail, [string]$LocalLabel, [string]$SourceLabel) {
    $esc = [char]27
    $useColour = Test-ReviewColour
    if ($useColour) {
        [Console]::WriteLine("  $esc[31mred -$esc[0m = only in $LocalLabel   $esc[32mgreen +$esc[0m = only in $SourceLabel   $esc[33myellow ~$esc[0m = changed")
    } else {
        [Console]::WriteLine("  red - = only in $LocalLabel   green + = only in $SourceLabel   yellow ~ = changed")
    }
    foreach ($dl in ($Detail -split [char]0x1f)) {
        LogDetail "review ${What}: $dl"
        $code = if ($dl.StartsWith("-")) { "31" } elseif ($dl.StartsWith("+")) { "32" } elseif ($dl.StartsWith("~")) { "33" } else { "" }
        if ($useColour -and $code) {
            [Console]::WriteLine("  $esc[${code}m$dl$esc[0m")
        } else {
            [Console]::WriteLine("  $dl")
        }
    }
}

# ---------------------------------------------------------------------------
# Granular per-leaf review prompt for JSON settings sync (Sync-ManagedJson)
# and the JSON field review (Review-JsonFields). Mirror of
# prompt_json_field_review in aitools-lib.sh. One prompt per divergent
# setting/rule. overwrite/adopt/skip are per-leaf; abort (x) exits (code 2).
# -LocalLabel names the local file's side (default "settings.json").
# -OverwriteAllowed "0" hides [o]verwrite and sets the default answer to skip;
# when -Proposed is "(not in source)", [o]verwrite displays remove-from-local
# wording while keeping safe EOF default s.
# -FileLabel names the file in the header ("" = the leaf alone).
# -Detail: element lines for an array field, joined by U+001F (the plan's
# detail column, Review-JsonFields); shown colour-coded instead of the two
# value lines ("" = show the two value lines).
# -Tool: the record name of its warning (the caller's tool: Review-JsonFields,
# Sync-ManagedJson; "" = the script name).
# Returns "overwrite", "adopt", or "skip".
# -Force / AITOOLS_FORCE / non-interactive -> "overwrite" (source wins), or
# "skip" when overwrite is not allowed. A non-interactive overwrite replaces
# the local value without the user's choice: one Write-AitWarn -Tool per field
# ("Divergence in <field> -- overwriting from <source> (non-interactive)",
# reference/logging.md 8.3 "What is a warning"), as Prompt-DiffReview does for
# a text file. Under -Force it is info (the user asked for it); a field only in
# the local file is kept (skip) and logged at info.
# ---------------------------------------------------------------------------
function Prompt-JsonFieldReview {
    param(
        [string]$Leaf,
        [string]$Current,
        [string]$Proposed,
        [string]$SourceLabel = "profile.json",
        [string]$AdoptAllowed = "1",
        [string]$LocalLabel = "settings.json",
        [string]$OverwriteAllowed = "1",
        [string]$FileLabel = "",
        [string]$Detail = "",
        [string]$Tool = ""
    )

    $isLocalOnly = ($Proposed -ceq "(not in source)")
    $defaultChoice = "overwrite"
    $defaultDesc = "overwriting from $SourceLabel"
    if ($OverwriteAllowed -ne "1" -or $isLocalOnly) {
        $defaultChoice = "skip"
        $defaultDesc = "skipping (only in $LocalLabel)"
    }
    $what = if ($FileLabel) { "${FileLabel}: $Leaf" } else { $Leaf }

    if ($env:AITOOLS_FORCE -eq "1" -or $Force) {
        Log "Divergence in $what -- $defaultDesc (--force)"
        return $defaultChoice
    }
    if (-not (Test-InteractiveConsole)) {
        # Overwriting the local value without the user's choice is a warning
        # (8.3); keeping a local-only field is not
        if ($defaultChoice -eq "overwrite") {
            Write-AitWarn $Tool "Divergence in $what -- $defaultDesc (non-interactive)"
        } else {
            Log "Divergence in $what -- $defaultDesc (non-interactive)"
        }
        return $defaultChoice
    }

    [Console]::WriteLine("")
    [Console]::WriteLine("[REVIEW] $what differs from $SourceLabel.")
    if ($Detail) {
        Write-JsonFieldDetail -What $what -Detail $Detail -LocalLabel $LocalLabel -SourceLabel $SourceLabel
    } else {
        [Console]::WriteLine("  ${LocalLabel} : $Current")
        [Console]::WriteLine("  ${SourceLabel} : $Proposed")
    }
    [Console]::WriteLine("")
    if ($OverwriteAllowed -eq "1") {
        if ($isLocalOnly) {
            [Console]::WriteLine("  [o]verwrite : remove from $LocalLabel (not in $SourceLabel)")
        } else {
            [Console]::WriteLine("  [o]verwrite : $SourceLabel value -> $LocalLabel")
        }
    }
    if ($AdoptAllowed -eq "1") {
        [Console]::WriteLine("  [a]dopt     : keep $LocalLabel value -> write to $SourceLabel")
    }
    [Console]::WriteLine("  [s]kip      : leave this setting unchanged")
    [Console]::WriteLine("  [x]abort    : stop the run")

    # The offered letters, from the same flags as the menu lines. Only an
    # offered letter counts; an empty line or anything else asks again
    # (Read-MenuChoice); EOF = the default (o, or s without overwrite / local-only).
    $valid = @()
    $defaultLetter = if ($OverwriteAllowed -ne "1" -or $isLocalOnly) { "s" } else { "o" }
    if ($OverwriteAllowed -eq "1") { $valid += "o" }
    if ($AdoptAllowed -eq "1") { $valid += "a" }
    $valid += @("s", "x")
    $choice = Read-MenuChoice -Valid $valid -Default $defaultLetter -DefaultDesc $defaultDesc `
        -Context "json $what" -Prompt "  choice [$($valid -join '/')]: "
    switch ($choice) {
        "o" {
            if ($isLocalOnly) {
                [Console]::WriteLine("  >> removed from $LocalLabel")
            } else {
                [Console]::WriteLine("  >> overwritten from $SourceLabel")
            }
            return "overwrite"
        }
        "a" { [Console]::WriteLine("  >> adopted: $LocalLabel value kept -> $SourceLabel"); return "adopt" }
        "x" { Invoke-ManagedAbort }
        default {
            # s (Read-MenuChoice returns only an offered letter)
            [Console]::WriteLine("  >> skipped: $Leaf unchanged")
            return "skip"
        }
    }
}

# ---------------------------------------------------------------------------
# Generic settings.json <-> profile.json sync engine (mirror of
# sync_managed_json in aitools-lib.sh). Embeds the SAME node script so the
# JSON classification/apply logic is byte-identical across platforms.
#
# profile.json (under $SubPath, e.g. "claude.settings") is the source of truth
# for the live JSON file, EXCLUDING harness-managed keys (e.g. "hooks"). For
# every managed leaf (arbitrary keys; permissions per-rule across allow/ask/
# deny): live-only -> auto-adopt; equal -> no-op; differ/live-missing ->
# granular per-leaf prompt. Deprecated rules stripped before scan. Writes
# preserve key order. Both files backed up before write and validated after.
#
# Sets $script:SyncManagedJsonResult to "unchanged"/"updated"/"created".
# -Tool: the record name of its warnings and errors ("" = the script name): a
# skipped leaf is one Write-AitWarn, a leaf of an existing live file
# overwritten in a non-interactive run one Write-AitWarn (Prompt-JsonFieldReview;
# info under -Force; no warning when the live file is created), a failure one
# Write-AitError.
# Requires node. Honors $DryRun. Exits 2 on user abort.
# ---------------------------------------------------------------------------
$script:SyncManagedJsonResult = ""
function Sync-ManagedJson {
    param(
        [string]$LiveFile,
        [string]$ProfileFile,
        [string]$SubPath,
        [string]$ExcludeKeys = "hooks",
        [string]$DeprecatedRules = "",
        [string]$Tool = ""
    )

    $script:SyncManagedJsonResult = "unchanged"

    # Get-Command exempt: command-existence check; the branch is the fallback
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        Write-AitError $Tool "settings sync not run" "node is required for the JSON sync"
        return
    }

    $ns = [System.IO.Path]::GetTempFileName()
    $planJson = [System.IO.Path]::GetTempFileName()
    $choicesTsv = [System.IO.Path]::GetTempFileName()

    $nodeScript = @'
const fs = require('fs');
const mode = process.argv[2];
const PERM_CATS = ['allow', 'ask', 'deny'];

function readJson(p) {
    try { return JSON.parse(fs.readFileSync(p, 'utf8')); }
    catch (e) { if (e.code === 'ENOENT') return null; throw e; }
}
// Deep equality: object key order is ignored (Claude Code and editors may
// rewrite settings.json with its keys in another order), array order counts.
function jeq(a, b) {
    if (a === b) return true;
    if (a === null || b === null || typeof a !== 'object' || typeof b !== 'object') return false;
    if (Array.isArray(a) !== Array.isArray(b)) return false;
    if (Array.isArray(a)) return a.length === b.length && a.every((v, i) => jeq(v, b[i]));
    const ka = Object.keys(a), kb = Object.keys(b);
    return ka.length === kb.length && ka.every(k => Object.prototype.hasOwnProperty.call(b, k) && jeq(a[k], b[k]));
}
function getSub(obj, parts) { let o = obj; for (const k of parts) { if (o == null || typeof o !== 'object') return undefined; o = o[k]; } return o; }
function ensureSub(obj, parts) { let o = obj; for (const k of parts) { if (o[k] == null || typeof o[k] !== 'object') o[k] = {}; o = o[k]; } return o; }
function setPath(obj, parts, val) { let o = obj; for (let i = 0; i < parts.length - 1; i++) { if (o[parts[i]] == null || typeof o[parts[i]] !== 'object') o[parts[i]] = {}; o = o[parts[i]]; } o[parts[parts.length - 1]] = val; }
function delPath(obj, parts) { let o = obj; for (let i = 0; i < parts.length - 1; i++) { if (o[parts[i]] == null) return; o = o[parts[i]]; } delete o[parts[parts.length - 1]]; }
function disp(v) { return v === undefined ? '(not in settings.json)' : JSON.stringify(v); }

function buildPlan(live, profile, subParts, excludeKeys, deprecated) {
    live = live || {};
    const mirror = getSub(profile, subParts) || {};
    const deprecatedRemoved = [];
    if (live.permissions) {
        for (const cat of PERM_CATS) {
            if (Array.isArray(live.permissions[cat])) {
                for (const r of live.permissions[cat]) if (deprecated.includes(r)) deprecatedRemoved.push({ cat, rule: r });
                live.permissions[cat] = live.permissions[cat].filter(r => !deprecated.includes(r));
            }
        }
    }
    const decisions = {}; const autoAdopts = [];
    const keys = new Set([...Object.keys(live), ...Object.keys(mirror)]);
    for (const k of excludeKeys) keys.delete(k);
    for (const k of keys) {
        if (k === 'permissions') {
            const lp = live.permissions || {}; const mp = mirror.permissions || {};
            const lHas = Object.prototype.hasOwnProperty.call(lp, 'defaultMode');
            const mHas = Object.prototype.hasOwnProperty.call(mp, 'defaultMode');
            if (lHas && !mHas) autoAdopts.push({ kind: 'scalar', path: ['permissions', 'defaultMode'], value: lp.defaultMode });
            else if (mHas && !lHas) decisions['permissions.defaultMode'] = { type: 'permScalar', path: ['permissions', 'defaultMode'], kind: 'live-missing', currentDisplay: disp(undefined), proposedDisplay: disp(mp.defaultMode), profileValue: mp.defaultMode };
            else if (lHas && mHas && !jeq(lp.defaultMode, mp.defaultMode)) decisions['permissions.defaultMode'] = { type: 'permScalar', path: ['permissions', 'defaultMode'], kind: 'differ', currentDisplay: disp(lp.defaultMode), proposedDisplay: disp(mp.defaultMode), liveValue: lp.defaultMode, profileValue: mp.defaultMode };
            for (const cat of PERM_CATS) {
                const lr = Array.isArray(lp[cat]) ? lp[cat] : [];
                const mr = Array.isArray(mp[cat]) ? mp[cat] : [];
                for (const rule of new Set([...lr, ...mr])) {
                    const inL = lr.includes(rule), inM = mr.includes(rule);
                    if (inL && !inM) autoAdopts.push({ kind: 'permRule', cat, rule });
                    else if (inM && !inL) decisions['permissions.' + cat + ' ' + rule] = { type: 'permRule', cat, rule, kind: 'live-missing', currentDisplay: '(not in settings.json)', proposedDisplay: 'rule present in profile.json' };
                }
            }
        } else {
            const lHas = Object.prototype.hasOwnProperty.call(live, k);
            const mHas = Object.prototype.hasOwnProperty.call(mirror, k);
            if (lHas && !mHas) autoAdopts.push({ kind: 'scalar', path: [k], value: live[k] });
            else if (mHas && !lHas) decisions[k] = { type: 'scalar', path: [k], kind: 'live-missing', currentDisplay: disp(undefined), proposedDisplay: disp(mirror[k]), profileValue: mirror[k] };
            else if (lHas && mHas && !jeq(live[k], mirror[k])) decisions[k] = { type: 'scalar', path: [k], kind: 'differ', currentDisplay: disp(live[k]), proposedDisplay: disp(mirror[k]), liveValue: live[k], profileValue: mirror[k] };
        }
    }
    return { decisions, autoAdopts, deprecatedRemoved };
}

const subParts = process.argv[5] ? process.argv[5].split('.') : [];
const excludeKeys = process.argv[6] ? process.argv[6].split(',').filter(Boolean) : [];
const deprecated = process.argv[7] ? process.argv[7].split(',').filter(Boolean) : [];

if (mode === 'plan') {
    const livePath = process.argv[3], profilePath = process.argv[4], planOut = process.argv[8];
    const live = readJson(livePath) || {};
    const profile = readJson(profilePath) || {};
    const plan = buildPlan(live, profile, subParts, excludeKeys, deprecated);
    fs.writeFileSync(planOut, JSON.stringify(plan));
    const lines = [];
    for (const [id, d] of Object.entries(plan.decisions)) {
        lines.push([id, d.kind, d.currentDisplay, d.proposedDisplay, '1'].join('\t'));
    }
    process.stdout.write(lines.length ? lines.join('\n') + '\n' : '');
    process.stderr.write('adopts=' + plan.autoAdopts.length + ' deprecated=' + plan.deprecatedRemoved.length + ' decisions=' + Object.keys(plan.decisions).length + '\n');
} else if (mode === 'apply') {
    const livePath = process.argv[3], profilePath = process.argv[4];
    const planPath = process.argv[8], choicesPath = process.argv[9];
    const plan = readJson(planPath);
    const live = readJson(livePath) || {};
    const profile = readJson(profilePath) || {};
    const mirror = ensureSub(profile, subParts);
    const origLive = JSON.stringify(live), origProfile = JSON.stringify(profile);

    for (const d of plan.deprecatedRemoved) {
        if (live.permissions && Array.isArray(live.permissions[d.cat])) {
            live.permissions[d.cat] = live.permissions[d.cat].filter(r => r !== d.rule);
        }
    }
    for (const a of plan.autoAdopts) {
        if (a.kind === 'scalar') setPath(mirror, a.path, a.value);
        else if (a.kind === 'permRule') {
            if (!mirror.permissions || typeof mirror.permissions !== 'object') mirror.permissions = {};
            const arr = Array.isArray(mirror.permissions[a.cat]) ? mirror.permissions[a.cat] : [];
            if (!arr.includes(a.rule)) arr.push(a.rule);
            mirror.permissions[a.cat] = arr;
        }
    }
    const choices = {};
    try {
        const raw = fs.readFileSync(choicesPath, 'utf8');
        for (const ln of raw.split('\n')) { if (!ln) continue; const i = ln.indexOf('\t'); if (i < 0) continue; choices[ln.slice(0, i)] = ln.slice(i + 1); }
    } catch (e) { if (e.code !== 'ENOENT') throw e; }
    for (const [id, action] of Object.entries(choices)) {
        const d = plan.decisions[id]; if (!d || action === 'skip') continue;
        if (d.type === 'scalar' || d.type === 'permScalar') {
            if (action === 'overwrite') setPath(live, d.path, d.profileValue);
            else if (action === 'adopt') { if (d.kind === 'live-missing') delPath(mirror, d.path); else setPath(mirror, d.path, d.liveValue); }
        } else if (d.type === 'permRule') {
            if (action === 'overwrite') {
                if (!live.permissions || typeof live.permissions !== 'object') live.permissions = {};
                const arr = Array.isArray(live.permissions[d.cat]) ? live.permissions[d.cat] : [];
                if (!arr.includes(d.rule)) arr.push(d.rule);
                live.permissions[d.cat] = arr;
            } else if (action === 'adopt') {
                if (mirror.permissions && Array.isArray(mirror.permissions[d.cat])) mirror.permissions[d.cat] = mirror.permissions[d.cat].filter(r => r !== d.rule);
            }
        }
    }
    if (live.permissions && typeof live.permissions === 'object') {
        for (const cat of PERM_CATS) if (Array.isArray(live.permissions[cat]) && live.permissions[cat].length === 0) delete live.permissions[cat];
    }
    const liveChanged = JSON.stringify(live) !== origLive;
    const profileChanged = JSON.stringify(profile) !== origProfile;
    if (liveChanged) fs.writeFileSync(livePath, JSON.stringify(live, null, 2) + '\n');
    if (profileChanged) fs.writeFileSync(profilePath, JSON.stringify(profile, null, 2) + '\n');
    process.stdout.write((liveChanged ? 'live-changed' : 'live-unchanged') + ' ' + (profileChanged ? 'profile-changed' : 'profile-unchanged'));
}
'@
    [System.IO.File]::WriteAllText($ns, $nodeScript, [System.Text.UTF8Encoding]::new($false))

    $liveExisted = Test-Path $LiveFile

    # --- Plan pass --- (node stdout = decisions TSV; stderr = counts)
    $errFile = [System.IO.Path]::GetTempFileName()
    $decContent = & node $ns plan $LiveFile $ProfileFile $SubPath $ExcludeKeys $DeprecatedRules $planJson 2>$errFile
    $planRc = $LASTEXITCODE
    $planStderr = (Get-Content $errFile -Raw -ErrorAction SilentlyContinue)
    if ($planStderr) { $planStderr = $planStderr.Trim() }
    Remove-Item $errFile -ErrorAction SilentlyContinue
    if ($planRc -ne 0) {
        # node's stderr is multi-line (a stack, a temp path): one reason line,
        # the whole of it logged as detail lines by Get-AitErrorReason (8.3)
        Write-AitError $Tool "settings sync failed" "plan pass: $(Get-AitErrorReason -Output $planStderr -ExitCode $planRc)"
        Remove-Item $ns, $planJson, $choicesTsv -ErrorAction SilentlyContinue
        return
    }
    $decisions = @($decContent | Where-Object { $_ -ne "" })

    if ($DryRun) {
        Log "[DRY RUN] settings sync: $planStderr (would prompt for $($decisions.Count) divergent leaf/leaves)"
        Remove-Item $ns, $planJson, $choicesTsv -ErrorAction SilentlyContinue
        $script:SyncManagedJsonResult = "unchanged"
        return
    }

    # Nothing to adopt, purge, or decide -> no write, no backups (avoid churn).
    if ($planStderr -eq "adopts=0 deprecated=0 decisions=0") {
        LogOk "Settings unchanged: $LiveFile"
        Remove-Item $ns, $planJson, $choicesTsv -ErrorAction SilentlyContinue
        $script:SyncManagedJsonResult = "unchanged"
        return
    }

    # --- Prompt loop (granular, per leaf) ---
    $choiceLines = @()
    if (-not $liveExisted -and $decisions.Count -gt 0) {
        # No live file yet (fresh HOME): nothing local to protect, so every leaf is
        # created from the profile without prompting (#31).
        Log "No $LiveFile yet -- creating from profile ($($decisions.Count) setting(s))"
        $liveDir = Split-Path $LiveFile -Parent
        if (-not (Test-Path $liveDir)) { New-Item -ItemType Directory -Path $liveDir -Force | Out-Null }
    }
    foreach ($line in $decisions) {
        $cols = $line -split "`t"
        $id = $cols[0]; $cur = $cols[2]; $prop = $cols[3]; $adoptf = $cols[4]
        if ($liveExisted) {
            $action = Prompt-JsonFieldReview -Leaf $id -Current $cur -Proposed $prop -SourceLabel "profile.json" -AdoptAllowed $adoptf -Tool $Tool
            # A skipped leaf stays different: one warning (logging.md 8.3)
            if ($action -eq "skip") { Write-AitWarn $Tool "Skipped: $id in $LiveFile (differs from profile.json; reviewed again next run)" }
        } else {
            $action = "overwrite"
        }
        $choiceLines += "$id`t$action"
    }
    [System.IO.File]::WriteAllText($choicesTsv, (($choiceLines -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))

    # --- Backup before apply ---
    Backup-File -FilePath $LiveFile
    if (Test-Path $ProfileFile) { Backup-File -FilePath $ProfileFile }

    # --- Apply pass ---
    $applyOut = @(& node $ns apply $LiveFile $ProfileFile $SubPath $ExcludeKeys $DeprecatedRules $planJson $choicesTsv 2>&1)
    $applyRc = $LASTEXITCODE
    if ($applyRc -ne 0) {
        Write-AitError $Tool "settings sync failed" "apply pass: $(Get-AitErrorReason -Output $applyOut -ExitCode $applyRc)"
        Remove-Item $ns, $planJson, $choicesTsv -ErrorAction SilentlyContinue
        return
    }

    # --- Post-write validation ---
    if (Test-Path $LiveFile) {
        try { Get-Content $LiveFile -Raw | ConvertFrom-Json | Out-Null }
        catch { Write-AitError $Tool "settings sync failed" "$LiveFile is not valid JSON after write -- $_" ; Remove-Item $ns, $planJson, $choicesTsv -ErrorAction SilentlyContinue; return }
    }

    if ($applyOut -match 'live-changed') {
        LogOk "Settings synced: $LiveFile"
        $script:SyncManagedJsonResult = if ($liveExisted) { "updated" } else { "created" }
    } else {
        LogOk "Settings unchanged: $LiveFile"
        $script:SyncManagedJsonResult = "unchanged"
    }
    if ($applyOut -match 'profile-changed') { LogOk "Profile updated: $ProfileFile" }

    Remove-Item $ns, $planJson, $choicesTsv -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
# PATH helpers
# ---------------------------------------------------------------------------

# Refresh-Path: Merge registry PATH entries into current PATH (additive).
# Preserves runtime additions from Ensure-ToolOnPath and entries inherited
# from the parent process (e.g., Git Bash usr/bin). Only ADDS directories
# found in registry but missing from current PATH.
# Call after winget install/upgrade to pick up PATH changes in same session.
function Refresh-Path {
    $registryPath = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" +
                    [Environment]::GetEnvironmentVariable("Path", "User")
    $currentDirs = ($env:Path -split ';') | Where-Object { $_ }
    $currentSet = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]$currentDirs, [System.StringComparer]::OrdinalIgnoreCase)
    $newDirs = ($registryPath -split ';') | Where-Object { $_ -and -not $currentSet.Contains($_) }
    if ($newDirs) {
        $env:Path = $env:Path + ";" + ($newDirs -join ';')
    }
}

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]"Administrator"
    )
}

# Log-WingetOutput: Filter and log captured winget command output.
# Strips spinner characters (- \ | /), download progress bars (KB/MB/GB),
# and empty lines. Remaining lines are logged at info level.
function Log-WingetOutput([string]$Output) {
    $Output.Trim().Split("`n") | ForEach-Object {
        $l = $_.TrimEnd()
        if ($l.Trim() -and $l.Trim() -notmatch '^[-\\|/]+$' -and $l -notmatch '\d+(\.\d+)?\s*(KB|MB|GB)\s*/\s*\d+') {
            Log $l
        }
    }
}

# ---------------------------------------------------------------------------
# Repair broken uv tool environment (cross-platform)
# ---------------------------------------------------------------------------
# When `uv tool upgrade <tool>` fails with "missing a valid environment",
# find a working Python via `uv python find` (fallback: system python/python3)
# and reinstall with --force --python <path>.
# -ToolName: the uv tool (package) name, e.g. modal. -Tool: the record name of
# its warning and error (a tool name from the tool name table, e.g. "modal
# cli"; "" = the script name).
# Returns (identical in repair_uv_tool_env):
#   0  repaired (the broken environment and the repair are logged at info)
#   1  not applicable (the output does not show a broken environment): nothing
#      logged, the caller handles its own failure
#   3  the repair failed and the library has recorded it (one Write-AitError
#      with its reason): the caller records nothing more
function Repair-UvToolEnv {
    param(
        [Parameter(Mandatory)][string]$ToolName,
        [string]$UpgradeOutput = "",
        [string]$Tool = ""
    )

    if ($UpgradeOutput -notmatch 'missing a valid environment') { return 1 }

    # Info, not a warning: a successful automatic repair leaves nothing wrong
    # and nothing for the user (logging.md 8.3); a failed one is the error below
    Log "$ToolName uv environment is broken (Python removed?) -- repairing..."

    # Find a working Python -- uv's own Pythons first, then system
    # Get-Command exempt: command-existence check with fallback chain
    $workingPython = $null
    $uvPython = & uv python find 2>$null
    if ($LASTEXITCODE -eq 0 -and $uvPython -and (Test-Path $uvPython)) {
        $workingPython = $uvPython
    } elseif (Get-Command python -ErrorAction SilentlyContinue) {
        $workingPython = (Get-Command python).Source
    } elseif (Get-Command python3 -ErrorAction SilentlyContinue) {
        $workingPython = (Get-Command python3).Source
    }

    if (-not $workingPython) {
        Write-AitError $Tool "$ToolName uv environment repair failed" "no working Python found"
        return 3
    }

    Log "Repairing with: uv tool install --force --python $workingPython $ToolName"
    $global:LASTEXITCODE = 0
    $repairOutput = @(& uv tool install --force --python $workingPython $ToolName 2>&1)
    $repairRc = $LASTEXITCODE

    if ($repairRc -ne 0) {
        Write-AitError $Tool "$ToolName uv environment repair failed (uv exit $repairRc)" (Get-AitErrorReason -Output $repairOutput -ExitCode $repairRc)
        return 3
    }

    foreach ($l in $repairOutput) { $t = "$l".TrimEnd(); if ($t.Trim()) { LogDetail "uv: $t" } }
    LogOk "Repaired $ToolName uv environment"
    return 0
}

# ---------------------------------------------------------------------------
# Remove orphaned Python directories (Windows only)
# ---------------------------------------------------------------------------
# Scans %LOCALAPPDATA%\Programs\Python\ for PythonXYZ\ directories where
# python.exe is gone (uninstalled). Removes the orphaned directory tree and
# cleans stale entries from User PATH.
# Returns count of directories removed (0 = nothing to clean).
function Remove-OrphanedPythonDirs {
    if (-not $IsWindows) { return 0 }

    $pythonBase = Join-Path $env:LOCALAPPDATA "Programs\Python"
    if (-not (Test-Path $pythonBase)) { return 0 }

    $removedCount = 0
    $candidates = Get-ChildItem -Path $pythonBase -Directory -ErrorAction SilentlyContinue
    if (-not $candidates) { return 0 }

    foreach ($dir in $candidates) {
        # Skip the Launcher directory (belongs to pymanager)
        if ($dir.Name -eq "Launcher") { continue }

        # Orphaned = python.exe is gone
        $pythonExe = Join-Path $dir.FullName "python.exe"
        if (Test-Path $pythonExe) { continue }

        # Log stale executables for visibility
        $scriptsDir = Join-Path $dir.FullName "Scripts"
        if (Test-Path $scriptsDir) {
            $staleExes = Get-ChildItem $scriptsDir -Filter "*.exe" -File -ErrorAction SilentlyContinue
            if ($staleExes) {
                $names = ($staleExes | Select-Object -First 5 | ForEach-Object { $_.Name }) -join ", "
                LogWarn "Orphaned Python dir with stale executables: $($dir.Name) ($names)"
            }
        }

        try {
            Remove-Item -Path $dir.FullName -Recurse -Force -ErrorAction Stop
            LogOk "Removed orphaned directory: $($dir.FullName)"
            $removedCount++
        } catch {
            LogError "Failed to remove $($dir.FullName): $_"
        }
    }

    # Clean stale User PATH entries pointing to removed Python dirs
    if ($removedCount -gt 0) {
        $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
        if ($userPath) {
            $entries = $userPath -split ";"
            $cleanEntries = @()
            $removedEntries = @()

            foreach ($entry in $entries) {
                $trimmed = $entry.TrimEnd("\", "/")
                if ($trimmed -match '\\Programs\\Python\\Python\d+' -and -not (Test-Path $trimmed)) {
                    $removedEntries += $trimmed
                } else {
                    $cleanEntries += $entry
                }
            }

            if ($removedEntries.Count -gt 0) {
                $newPath = $cleanEntries -join ";"
                [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
                foreach ($re in $removedEntries) {
                    LogOk "Removed stale User PATH entry: $re"
                }
            }
        }

        Refresh-Path
    }

    return $removedCount
}

# ---------------------------------------------------------------------------
# PS 5.1 compatibility: ConvertFrom-Json -> Hashtable (recursive, array-aware)
# ---------------------------------------------------------------------------
function ConvertPSObjectToHashtable($obj) {
    if ($null -eq $obj) { return @{} }
    if ($obj -is [array]) {
        return ,@($obj | ForEach-Object { ConvertPSObjectToHashtable $_ })
    }
    if ($obj -isnot [System.Management.Automation.PSCustomObject]) { return $obj }
    $ht = @{}
    foreach ($prop in $obj.PSObject.Properties) {
        $ht[$prop.Name] = ConvertPSObjectToHashtable $prop.Value
    }
    return $ht
}

# ---------------------------------------------------------------------------
# Emit DETAIL summary entries from a list of change descriptions.
# Usage: Emit-MergeDetails -Changes @("key: old -> new") -ToolName "tool_name"
# ---------------------------------------------------------------------------
function Emit-MergeDetails {
    param(
        [string[]]$Changes,
        [string]$ToolName
    )
    foreach ($change in $Changes) {
        Log "  $change"
        Write-Summary "DETAIL" $ToolName "$change"
    }
}

# ---------------------------------------------------------------------------
# JSON normalization for comparison (sorted keys, deterministic output)
# ---------------------------------------------------------------------------
# PowerShell hashtable key ordering is non-deterministic. ConvertTo-Json
# produces different strings for semantically identical objects, causing
# false-positive change detection. These functions recursively sort keys
# before serializing, ensuring identical content produces identical JSON.
#
# Usage:
#   $norm = Normalize-JsonForComparison $hashtable
#   $norm = Normalize-JsonForComparison $hashtable -Depth 5 -Compress
function ConvertTo-CanonicalObject($obj) {
    if ($null -eq $obj) { return $null }
    if ($obj -is [array]) {
        return ,@($obj | ForEach-Object { ConvertTo-CanonicalObject $_ })
    }
    if ($obj -is [hashtable]) {
        $ordered = [ordered]@{}
        foreach ($key in ($obj.Keys | Sort-Object)) {
            $ordered[$key] = ConvertTo-CanonicalObject $obj[$key]
        }
        return [PSCustomObject]$ordered
    }
    if ($obj -is [System.Management.Automation.PSCustomObject]) {
        $ordered = [ordered]@{}
        foreach ($prop in ($obj.PSObject.Properties | Sort-Object Name)) {
            $ordered[$prop.Name] = ConvertTo-CanonicalObject $prop.Value
        }
        return [PSCustomObject]$ordered
    }
    return $obj
}

function Normalize-JsonForComparison {
    param($Value, [int]$Depth = 10, [switch]$Compress)
    if ($null -eq $Value) { return "null" }
    $canonical = ConvertTo-CanonicalObject $Value
    $canonical | ConvertTo-Json -Depth $Depth -Compress:$Compress
}

# ---------------------------------------------------------------------------
# Grok Build config.toml merge (plans/grok-build-profile-deploy/implementation-plan.md
# "Global Constraints"; .claude/rules/config-file-safety.md). Twin:
# grok_config_render / grok_config_merge in aitools-lib.sh; both give the same
# bytes for every fixture in tests/grok-config/fixtures/.
#
# Managed fields: every leaf of profile.json grok.config (a mirror of
#   config.toml: {"models": {"default": "x"}} is [models] default = "x").
# Preserved: every other byte of config.toml -- other keys, tables, comments,
#   blank lines, key spelling, spacing and trailing comments of managed keys.
# Overwrites: no (read-then-merge). A file the scanner cannot read is never
#   rewritten, -Force included.
#
# Get-GrokConfigMerge -ProfilePath P -TargetPath T
#   Pure: reads P and T (absent = created) and returns
#   [pscustomobject]@{ Status; Content; Lines; Reason }. Lines: the protocol, one
#   item per line, as grok_config_render prints it: every "WARN: <text>", then
#   every "CHANGED: <path>: <old raw> -> <new>" and "ADDED: <path> = <new>" in
#   leaf order, then at most one "REASON: <text>", then "STATUS: <status>"
#   (created, updated, unchanged, n/a, error-corrupt, error-conflict,
#   error-profile). Content: the merged text when the status is created or
#   updated (a kept BOM is its first character: write it as UTF-8 without a
#   BOM), else $null. Reason: the REASON text, or "".
#   Leaf order (R4): ordinal sort of the dotted path; a new table is placed in
#   the order of its first leaf. A multi-line old value is shown on one line.
#   profile.json is read with System.Text.Json (JsonDocument), not
#   ConvertFrom-Json, so a number is classified by its JSON text as in the
#   bash twin (a fraction or exponent is a float, an integer outside the signed
#   64-bit range is "integer out of range": both WARN, not deployed), a string
#   that looks like a date stays a string, and keys are case-sensitive (the
#   last of duplicate keys wins). An existing UTF-8 BOM is kept; a created file
#   has none. Throws only on an internal error (Invoke-GrokConfigMerge reports
#   it as error-render).
#   Known limits: [string]::CompareOrdinal sorts by UTF-16 code unit and the
#   bash twin by code point, so the leaf order differs only between a key
#   character above U+FFFF and one in U+E000-U+FFFF.
# Invoke-GrokConfigMerge -ProfilePath P -TargetPath T [-DryRun]
#   A symlinked T is resolved first (the whole chain; the last link may point
#   at a file not created yet): the render, backup, write and validation act on
#   the resolved file and the link stays a link.
#   Renders; on created/updated without -DryRun: backs up T (Backup-File),
#   writes a temp file beside it, renames it over T, then re-renders the written
#   file: anything but unchanged restores the old bytes (or deletes a created
#   file). Returns the same object, Status the render status or error-render,
#   error-write, error-validate (Reason says why). Logs each protocol line at
#   detail. Test hook (tests only): AITOOLS_TEST_GROK_RENDER_BROKEN=1 appends a
#   line that is not TOML to the written file; =crash makes the validation
#   render throw "simulated renderer crash". Both reach the restore path.
#   The error-write REASON texts differ from bash (accepted, Task 2 review):
#   they show the raw path and append the cause ("cannot copy <path>: <why>").
# Both take absolute paths: the .NET file APIs they use resolve a relative path
# against the process directory, not the PowerShell location.
# Needs PowerShell 7.2+ (FileInfo.LinkTarget, File.Move with overwrite). On an
# older PowerShell a symlinked target is error-write "symlinked config.toml
# needs PowerShell 7.2+" instead of being replaced; $script:AitLibGrokPsVersion
# (Major.Minor of the running PowerShell) is the version the wrapper checks.
# ---------------------------------------------------------------------------
$script:AitLibGrokPsVersion = [version]::new($PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor)
$script:AitLibGrokRx = @{
    Ws        = [regex]::new('\G[ \t]*')
    Bare      = [regex]::new('\G[A-Za-z0-9_-]+')
    Basic     = [regex]::new('\G"((?:[^"\\]|\\.)*)"')
    Literal   = [regex]::new("\G'([^']*)'")
    Dot       = [regex]::new('\G\.')
    Eq        = [regex]::new('\G[ \t]*=[ \t]*')
    Close     = [regex]::new('\G\]')
    Tail      = [regex]::new('\G[ \t]*(?:#.*)?\z')
    Blank     = [regex]::new('\A[ \t]*(?:#.*)?\z')
    Header    = [regex]::new('\A[ \t]*\[')
    ArrHeader = [regex]::new('\A[ \t]*\[\[')
    Lead      = [regex]::new('\A[ \t]*')
    BareSeg   = [regex]::new('\A[A-Za-z0-9_-]+\z')
    Tok       = [regex]::new('\A([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[^ \t#]*|[^ \t#]+)')
    TokOk     = [regex]::new('\A(?:true|false|[+-]?(?:inf|nan)|0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*|0o[0-7](?:_?[0-7])*|0b[01](?:_?[01])*|[+-]?(?:0|[1-9](?:_?[0-9])*)(?:\.[0-9](?:_?[0-9])*(?:[eE][+-]?[0-9](?:_?[0-9])*)?|[eE][+-]?[0-9](?:_?[0-9])*)?|[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:[Zz]|[+-][0-9]{2}:[0-9]{2})?)?|[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?)\z')
    BracketCh = [regex]::new('\A[A-Za-z0-9_ \t,=.:+-]\z')
    CBasic    = [regex]::new('\A"((?:[^"\\]|\\.)*)"\z')
    CLiteral  = [regex]::new("\A'([^']*)'\z")
    CInt      = [regex]::new('\A([+-]?)(0|[1-9](?:_?[0-9])*)\z')
    CArray    = [regex]::new('\A\[(.*)\]\z')
    CTok      = [regex]::new('\G"(?:[^"\\]|\\.)*"|\G''[^'']*''|\G[^,\s\[\]{}"'']+')
    Comma     = [regex]::new('\G,')
    Fold      = [regex]::new('\r?\n[ \t]*')
    LastBlank = [regex]::new('(?:\A|\n)[ \t]*\r?\n\z')
    Float     = [regex]::new('[.eE]')
}

# TOML basic string for TEXT: \ " \b \t \n \f \r escaped, other U+0000-U+001F
# and U+007F as \uXXXX (uppercase hex), everything else literal
function ConvertTo-AitLibGrokTomlString([string]$Text) {
    $sb = [Text.StringBuilder]::new($Text.Length + 2)
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -eq 0x5C) { [void]$sb.Append('\\') }
        elseif ($code -eq 0x22) { [void]$sb.Append('\"') }
        elseif ($code -eq 0x08) { [void]$sb.Append('\b') }
        elseif ($code -eq 0x09) { [void]$sb.Append('\t') }
        elseif ($code -eq 0x0A) { [void]$sb.Append('\n') }
        elseif ($code -eq 0x0C) { [void]$sb.Append('\f') }
        elseif ($code -eq 0x0D) { [void]$sb.Append('\r') }
        elseif ($code -lt 0x20 -or $code -eq 0x7F) { [void]$sb.Append('\u').Append($code.ToString("X4", [Globalization.CultureInfo]::InvariantCulture)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# The decoded text of a TOML basic string body, or $null when an escape is invalid
function ConvertFrom-AitLibGrokEscapes([string]$Text) {
    $sb = [Text.StringBuilder]::new($Text.Length)
    $i = 0
    while ($i -lt $Text.Length) {
        $ch = $Text[$i]
        if ($ch -cne '\') { [void]$sb.Append($ch); $i++; continue }
        $next = if ($i + 1 -lt $Text.Length) { [string]$Text[$i + 1] } else { "" }
        $simple = @{ b = "`b"; t = "`t"; n = "`n"; f = "`f"; r = "`r"; e = [string][char]0x1B; '"' = '"'; '\' = '\' }
        $hexLen = 0
        if ($next -cmatch '\A[btnfre"\\]\z') { [void]$sb.Append($simple[$next]); $i += 2; continue }
        elseif ($next -ceq "u") { $hexLen = 4 }
        elseif ($next -ceq "U") { $hexLen = 8 }
        elseif ($next -ceq "x") { $hexLen = 2 }
        if ($hexLen -eq 0 -or $i + 2 + $hexLen -gt $Text.Length) { return $null }
        $hex = $Text.Substring($i + 2, $hexLen)
        if ($hex -cnotmatch '\A[0-9A-Fa-f]+\z') { return $null }
        $code = [Convert]::ToInt64($hex, 16)
        if ($code -gt 0x10FFFF -or ($code -ge 0xD800 -and $code -le 0xDFFF)) { return $null }
        if ($code -le 0xFFFF) { [void]$sb.Append([char][int]$code) }
        else { [void]$sb.Append([char]::ConvertFromUtf32([int]$code)) }
        $i += 2 + $hexLen
    }
    return $sb.ToString()
}

function Get-AitLibGrokSeg([string]$Seg) {
    if ($script:AitLibGrokRx.BareSeg.IsMatch($Seg)) { return $Seg }
    return (ConvertTo-AitLibGrokTomlString $Seg)
}
function Get-AitLibGrokPath([string[]]$Segs) {
    $parts = foreach ($s in @($Segs)) { Get-AitLibGrokSeg $s }
    return (@($parts) -join ".")
}
function Get-AitLibGrokKey([string[]]$Segs) {
    $parts = foreach ($s in @($Segs)) { "$($s.Length):$s" }
    return [string]::Join([string][char]0, [string[]]@($parts))
}
function Test-AitLibGrokPrefix([string[]]$P, [string[]]$Q) {  # P is a strict prefix of Q
    $pa = @($P); $qa = @($Q)
    if ($pa.Count -ge $qa.Count) { return $false }
    for ($n = 0; $n -lt $pa.Count; $n++) { if ($pa[$n] -cne $qa[$n]) { return $false } }
    return $true
}
function Test-AitLibGrokSame([string[]]$P, [string[]]$Q) {
    $pa = @($P); $qa = @($Q)
    if ($pa.Count -ne $qa.Count) { return $false }
    for ($n = 0; $n -lt $pa.Count; $n++) { if ($pa[$n] -cne $qa[$n]) { return $false } }
    return $true
}

# profile.json JSON -> nodes: an ordinal Dictionary (object, last duplicate key
# wins), a List (array), or @{ T = string|bool|integer|float|integer out of
# range|null; V = text } (scalar). Numbers are classified by their JSON text.
function ConvertFrom-AitLibGrokJson($El) {
    $kind = $El.ValueKind
    if ($kind -eq [System.Text.Json.JsonValueKind]::Object) {
        $d = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
        foreach ($prop in $El.EnumerateObject()) { $d[$prop.Name] = ConvertFrom-AitLibGrokJson $prop.Value }
        return $d
    }
    if ($kind -eq [System.Text.Json.JsonValueKind]::Array) {
        $l = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $El.EnumerateArray()) { $l.Add((ConvertFrom-AitLibGrokJson $item)) }
        return , $l
    }
    if ($kind -eq [System.Text.Json.JsonValueKind]::String) { return @{ T = "string"; V = $El.GetString() } }
    if ($kind -eq [System.Text.Json.JsonValueKind]::True) { return @{ T = "bool"; V = $true } }
    if ($kind -eq [System.Text.Json.JsonValueKind]::False) { return @{ T = "bool"; V = $false } }
    if ($kind -eq [System.Text.Json.JsonValueKind]::Number) {
        $raw = $El.GetRawText()
        if ($script:AitLibGrokRx.Float.IsMatch($raw)) { return @{ T = "float" } }
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $bi = [System.Numerics.BigInteger]::Parse($raw, $inv)
        if ([System.Numerics.BigInteger]::Compare($bi, [System.Numerics.BigInteger]::new([long]::MaxValue)) -gt 0 -or
            [System.Numerics.BigInteger]::Compare($bi, [System.Numerics.BigInteger]::new([long]::MinValue)) -lt 0) {
            return @{ T = "integer out of range" }
        }
        return @{ T = "integer"; V = [long]::Parse($raw, [Globalization.NumberStyles]::AllowLeadingSign, $inv).ToString($inv) }
    }
    return @{ T = "null" }
}
function Get-AitLibGrokJsonType($Node) {
    if ($Node -is [System.Collections.Generic.Dictionary[string, object]]) { return "object" }
    if ($Node -is [System.Collections.Generic.List[object]]) { return "array" }
    return [string]$Node.T
}
# @{ Txt = the TOML text; Bad = $null } or @{ Txt = $null; Bad = the WARN type word }
function Get-AitLibGrokScalar($Node, [string]$Type) {
    if ($Type -ceq "string") { return @{ Txt = (ConvertTo-AitLibGrokTomlString $Node.V); Bad = $null } }
    if ($Type -ceq "bool") { return @{ Txt = $(if ($Node.V) { "true" } else { "false" }); Bad = $null } }
    if ($Type -ceq "integer") { return @{ Txt = [string]$Node.V; Bad = $null } }
    return @{ Txt = $null; Bad = $Type }
}
function Get-AitLibGrokValue($Node) {
    $type = Get-AitLibGrokJsonType $Node
    if ($type -cne "array") { return (Get-AitLibGrokScalar $Node $type) }
    $el = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $Node) {
        $itype = Get-AitLibGrokJsonType $item
        if ($itype -ceq "array") { return @{ Txt = $null; Bad = "nested array" } }
        $r = Get-AitLibGrokScalar $item $itype
        if ($null -eq $r.Txt) { return @{ Txt = $null; Bad = "$($r.Bad) in array" } }
        $el.Add($r.Txt)
    }
    return @{ Txt = "[" + ($el -join ", ") + "]"; Bad = $null }
}
function Add-AitLibGrokLeaves($Table, [string[]]$Prefix, $Leaves, $Warn, [string]$ProfileKey = "grok.config") {
    foreach ($key in $Table.Keys) {
        [string[]]$segs = @($Prefix) + @($key)
        $node = $Table[$key]
        if ($node -is [System.Collections.Generic.Dictionary[string, object]]) {
            Add-AitLibGrokLeaves $node $segs $Leaves $Warn $ProfileKey
            continue
        }
        $r = Get-AitLibGrokValue $node
        $path = Get-AitLibGrokPath $segs
        if ($null -ne $r.Bad) {
            $Warn.Add(@{ Path = $path; Text = "${ProfileKey}.${path}: unsupported value ($($r.Bad)), not deployed" })
            continue
        }
        $Leaves.Add(@{ Segs = $segs; Path = $path; Val = $r.Txt })
    }
}

function Merge-AitLibTomlObjects($Base, $Overlay) {
    $out = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    if ($Base -is [System.Collections.Generic.Dictionary[string, object]]) {
        foreach ($k in $Base.Keys) {
            if ($Base[$k] -is [System.Collections.Generic.Dictionary[string, object]]) {
                $out[$k] = Merge-AitLibTomlObjects $Base[$k] $null
            } else {
                $out[$k] = $Base[$k]
            }
        }
    }
    if ($Overlay -is [System.Collections.Generic.Dictionary[string, object]]) {
        foreach ($k in $Overlay.Keys) {
            if ($out.ContainsKey($k) -and ($out[$k] -is [System.Collections.Generic.Dictionary[string, object]]) -and ($Overlay[$k] -is [System.Collections.Generic.Dictionary[string, object]])) {
                $out[$k] = Merge-AitLibTomlObjects $out[$k] $Overlay[$k]
            } elseif ($Overlay[$k] -is [System.Collections.Generic.Dictionary[string, object]]) {
                $out[$k] = Merge-AitLibTomlObjects $Overlay[$k] $null
            } else {
                $out[$k] = $Overlay[$k]
            }
        }
    }
    return $out
}

# A TOML key (bare, quoted or dotted) at POS of LINE: @{ Segs; Pos = the
# position after it }, or $null when there is none
function Read-AitLibGrokKey([string]$Line, [int]$Pos) {
    $rx = $script:AitLibGrokRx
    $segs = [System.Collections.Generic.List[string]]::new()
    while ($true) {
        $Pos += $rx.Ws.Match($Line, $Pos).Length
        $m = $rx.Bare.Match($Line, $Pos)
        if ($m.Success) {
            $segs.Add($m.Value)
        } else {
            $m = $rx.Basic.Match($Line, $Pos)
            if ($m.Success) {
                $d = ConvertFrom-AitLibGrokEscapes $m.Groups[1].Value
                if ($null -eq $d) { return $null }
                $segs.Add($d)
            } else {
                $m = $rx.Literal.Match($Line, $Pos)
                if (-not $m.Success) { return $null }
                $segs.Add($m.Groups[1].Value)
            }
        }
        $Pos += $m.Length
        $save = $Pos
        $Pos += $rx.Ws.Match($Line, $Pos).Length
        if ($rx.Dot.Match($Line, $Pos).Success) { $Pos++; continue }
        return @{ Segs = [string[]]$segs.ToArray(); Pos = $save }
    }
}

# Value scanners: @{ J = the line the value ends on; E = the position after it }
# or @{ Err = "line N: ..." }
function Find-AitLibGrokMultiline($Content, [int]$I, [int]$Pos, [string]$Delim, [bool]$Esc) {
    $j = $I; $q = $Delim[0]
    while ($true) {
        $s = $Content[$j]
        while ($Pos -lt $s.Length) {
            if ($Esc -and $s[$Pos] -ceq '\') { $Pos += 2; continue }
            if ($Pos + 3 -le $s.Length -and [string]::CompareOrdinal($s, $Pos, $Delim, 0, 3) -eq 0) {
                $n = 3
                while ($n -lt 5 -and ($Pos + $n) -lt $s.Length -and $s[$Pos + $n] -ceq $q) { $n++ }
                return @{ J = $j; E = $Pos + $n; Err = $null }
            }
            $Pos++
        }
        $j++; $Pos = 0
        if ($j -ge $Content.Count) { return @{ Err = "line $($I + 1): unterminated multi-line value" } }
    }
}
function Find-AitLibGrokBracket($Content, [int]$I, [int]$Pos) {
    $rx = $script:AitLibGrokRx
    $j = $I
    $stack = [System.Collections.Generic.List[string]]::new()
    while ($true) {
        $s = $Content[$j]
        while ($Pos -lt $s.Length) {
            $ch = $s[$Pos]
            if ($ch -ceq '[') { $stack.Add("]"); $Pos++; continue }
            if ($ch -ceq '{') { $stack.Add("}"); $Pos++; continue }
            if ($ch -ceq ']' -or $ch -ceq '}') {
                if ($stack.Count -eq 0 -or $stack[$stack.Count - 1] -cne [string]$ch) {
                    return @{ Err = "line $($j + 1): mismatched bracket" }
                }
                $stack.RemoveAt($stack.Count - 1); $Pos++
                if ($stack.Count -eq 0) { return @{ J = $j; E = $Pos; Err = $null } }
                continue
            }
            if ($ch -ceq '#') { break }
            if ($ch -ceq '"' -or $ch -ceq "'") {
                $tri = [string]::new($ch, 3)
                if ($Pos + 3 -le $s.Length -and [string]::CompareOrdinal($s, $Pos, $tri, 0, 3) -eq 0) {
                    $r = Find-AitLibGrokMultiline $Content $j ($Pos + 3) $tri ($ch -ceq '"')
                    if ($null -ne $r.Err) { return $r }
                    $j = $r.J; $Pos = $r.E; $s = $Content[$j]
                    continue
                }
                if ($ch -ceq '"') {
                    $m = $rx.Basic.Match($s, $Pos)
                    if ($m.Success) {
                        if ($null -eq (ConvertFrom-AitLibGrokEscapes $m.Groups[1].Value)) {
                            return @{ Err = "line $($j + 1): invalid escape sequence" }
                        }
                        $Pos += $m.Length; continue
                    }
                } else {
                    $m = $rx.Literal.Match($s, $Pos)
                    if ($m.Success) { $Pos += $m.Length; continue }
                }
                return @{ Err = "line $($j + 1): unterminated string" }
            }
            if (-not $rx.BracketCh.IsMatch([string]$ch)) { return @{ Err = "line $($j + 1): invalid value" } }
            $Pos++
        }
        $j++; $Pos = 0
        if ($j -ge $Content.Count) { return @{ Err = "line $($I + 1): unterminated multi-line value" } }
    }
}
function Find-AitLibGrokValue($Content, [int]$I, [int]$Col) {
    $rx = $script:AitLibGrokRx
    $s = $Content[$I]; $rest = $s.Substring($Col)
    if ($rest.StartsWith('"""', [StringComparison]::Ordinal)) { return (Find-AitLibGrokMultiline $Content $I ($Col + 3) '"""' $true) }
    if ($rest.StartsWith("'''", [StringComparison]::Ordinal)) { return (Find-AitLibGrokMultiline $Content $I ($Col + 3) "'''" $false) }
    $m = $rx.Basic.Match($s, $Col)
    if ($m.Success) {
        if ($null -eq (ConvertFrom-AitLibGrokEscapes $m.Groups[1].Value)) {
            return @{ Err = "line $($I + 1): invalid escape sequence" }
        }
        return @{ J = $I; E = $Col + $m.Length; Err = $null }
    }
    $m = $rx.Literal.Match($s, $Col)
    if ($m.Success) { return @{ J = $I; E = $Col + $m.Length; Err = $null } }
    $first = if ($rest.Length -gt 0) { [string]$rest[0] } else { "" }
    if ($first -ceq '"' -or $first -ceq "'") { return @{ Err = "line $($I + 1): unterminated string" } }
    if ($first -ceq '[' -or $first -ceq '{') { return (Find-AitLibGrokBracket $Content $I $Col) }
    $m = $rx.Tok.Match($rest)
    if ($m.Success -and $rx.TokOk.IsMatch($m.Groups[1].Value)) { return @{ J = $I; E = $Col + $m.Groups[1].Length; Err = $null } }
    return @{ Err = "line $($I + 1): invalid value" }
}

# The canonical TOML text of an existing value RAW (one-line basic or literal
# string, true/false, decimal integer, one-line array of those), or $null
function ConvertTo-AitLibGrokCanon([string]$Raw) {
    $rx = $script:AitLibGrokRx
    $m = $rx.CBasic.Match($Raw)
    if ($m.Success) {
        $d = ConvertFrom-AitLibGrokEscapes $m.Groups[1].Value
        if ($null -eq $d) { return $null }
        return (ConvertTo-AitLibGrokTomlString $d)
    }
    $m = $rx.CLiteral.Match($Raw)
    if ($m.Success) { return (ConvertTo-AitLibGrokTomlString $m.Groups[1].Value) }
    if ($Raw -ceq "true" -or $Raw -ceq "false") { return $Raw }
    $m = $rx.CInt.Match($Raw)
    if ($m.Success) {
        $digits = $m.Groups[2].Value -creplace '_', ''
        $sign = if ($m.Groups[1].Value -ceq "-" -and $digits -cne "0") { "-" } else { "" }
        return $sign + $digits
    }
    $m = $rx.CArray.Match($Raw)
    if ($m.Success) {
        $in = $m.Groups[1].Value
        $el = [System.Collections.Generic.List[string]]::new()
        $pos = $rx.Ws.Match($in, 0).Length
        while ($pos -lt $in.Length) {
            $t = $rx.CTok.Match($in, $pos)
            if (-not $t.Success) { return $null }
            $pos += $t.Length
            $cv = ConvertTo-AitLibGrokCanon $t.Value
            if ($null -eq $cv -or $cv.StartsWith("[", [StringComparison]::Ordinal)) { return $null }
            $el.Add($cv)
            $pos += $rx.Ws.Match($in, $pos).Length
            if (-not $rx.Comma.Match($in, $pos).Success) { break }
            $pos++
            $pos += $rx.Ws.Match($in, $pos).Length
        }
        if ($pos -ne $in.Length) { return $null }
        return "[" + ($el -join ", ") + "]"
    }
    return $null
}

# The raw text of entry X's value (with the line breaks of a multi-line value)
function Get-AitLibGrokRaw($Content, $Term, $X) {
    if ($X.Line -eq $X.J) { return $Content[$X.Line].Substring($X.C, $X.E - $X.C) }
    $sb = [Text.StringBuilder]::new()
    [void]$sb.Append($Content[$X.Line].Substring($X.C)).Append($Term[$X.Line])
    for ($n = $X.Line + 1; $n -lt $X.J; $n++) { [void]$sb.Append($Content[$n]).Append($Term[$n]) }
    [void]$sb.Append($Content[$X.J].Substring(0, $X.E))
    return $sb.ToString()
}

function Get-TomlConfigMerge {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$ProfilePath = "",
        [Parameter(Mandatory)][string]$TargetPath,
        [string]$ProfileKey = "grok.config",
        [AllowEmptyString()][string]$DefaultsJson = ""
    )
    if (-not $ProfileKey) { $ProfileKey = "grok.config" }
    $rx = $script:AitLibGrokRx
    $warn = [System.Collections.Generic.List[object]]::new()
    $changes = [System.Collections.Generic.List[object]]::new()
    $byPath = [Comparison[object]] { param($x, $y) [string]::CompareOrdinal($x.Path, $y.Path) }
    $finish = {
        param([string]$Status, $Reason, $Merged)
        $out = [System.Collections.Generic.List[string]]::new()
        $warn.Sort($byPath)
        foreach ($wItem in $warn) { $out.Add("WARN: $($wItem.Text)") }
        if ($null -eq $Reason) {
            $changes.Sort($byPath)
            foreach ($cItem in $changes) { $out.Add($cItem.Text) }
        } else {
            $out.Add("REASON: $Reason")
        }
        $out.Add("STATUS: $Status")
        [pscustomobject]@{
            Status  = $Status
            Content = $Merged
            Lines   = [string[]]$out.ToArray()
            Reason  = $(if ($null -eq $Reason) { "" } else { [string]$Reason })
        }
    }
    $strict = [Text.UTF8Encoding]::new($false, $true)
    $isObject = { param($n) $n -is [System.Collections.Generic.Dictionary[string, object]] }
    if (-not $script:AitLibGrokJsonLoaded) { Add-Type -AssemblyName System.Text.Json; $script:AitLibGrokJsonLoaded = $true }

    # --- defaults JSON + profile.json -> leaves ----------------------------------
    $defaultsCfg = $null
    if ($DefaultsJson -and $DefaultsJson.Trim().Length -gt 0) {
        $dText = $DefaultsJson
        if ($dText.Length -gt 0 -and [int]$dText[0] -eq 0xFEFF) { $dText = $dText.Substring(1) }
        try {
            $dOpts = [System.Text.Json.JsonDocumentOptions]::new()
            $dOpts.MaxDepth = 512
            $dDoc = [System.Text.Json.JsonDocument]::Parse($dText, $dOpts)
            try { $defaultsCfg = ConvertFrom-AitLibGrokJson $dDoc.RootElement } finally { $dDoc.Dispose() }
        } catch [System.Text.Json.JsonException], [System.InvalidOperationException] {
            return (& $finish "error-profile" "defaults JSON is not valid JSON")
        }
        if (-not (& $isObject $defaultsCfg)) { return (& $finish "error-profile" "defaults JSON is not a JSON object") }
    }

    $profCfg = $null
    $hasProfile = (-not [string]::IsNullOrEmpty($ProfilePath)) -and (Test-AitLibGrokTargetExists $ProfilePath)
    if ($hasProfile -or $null -eq $defaultsCfg) {
        # Each catch below is the reported outcome: the protocol's REASON and STATUS
        if ([string]::IsNullOrEmpty($ProfilePath)) { return (& $finish "error-profile" "profile.json cannot be read") }
        try { $praw = [IO.File]::ReadAllBytes($ProfilePath) }
        catch { return (& $finish "error-profile" "profile.json cannot be read") }
        $off = 0
        if ($praw.Length -ge 3 -and $praw[0] -eq 0xEF -and $praw[1] -eq 0xBB -and $praw[2] -eq 0xBF) { $off = 3 }
        # Only the JSON reader's own errors are error-profile (invalid UTF-8, invalid
        # JSON, a lone surrogate in GetString); anything else is an internal error
        # and reaches the caller (Invoke-TomlConfigMerge: error-render)
        try {
            $json = $strict.GetString($praw, $off, $praw.Length - $off)
            $opts = [System.Text.Json.JsonDocumentOptions]::new()
            $opts.MaxDepth = 512
            $doc = [System.Text.Json.JsonDocument]::Parse($json, $opts)
            try { $prof = ConvertFrom-AitLibGrokJson $doc.RootElement } finally { $doc.Dispose() }
        } catch [System.Text.Json.JsonException], [System.Text.DecoderFallbackException], [System.InvalidOperationException] {
            return (& $finish "error-profile" "profile.json is not valid JSON")
        }
        if (-not (& $isObject $prof)) { return (& $finish "error-profile" "profile.json is not a JSON object") }
        $kSegs = $ProfileKey.Split('.')
        $node = $prof
        $found = $true
        for ($idx = 0; $idx -lt $kSegs.Count; $idx++) {
            $seg = $kSegs[$idx]
            if (-not $node.ContainsKey($seg)) { $found = $false; break }
            $next = $node[$seg]
            $sofar = ($kSegs[0..$idx] -join ".")
            if (-not (& $isObject $next)) { return (& $finish "error-profile" "$sofar is not an object") }
            $node = $next
        }
        if ($found) { $profCfg = $node }
    }
    if ($null -eq $defaultsCfg -and $null -eq $profCfg) { return (& $finish "n/a") }
    $cfg = Merge-AitLibTomlObjects $defaultsCfg $profCfg
    $leaves = [System.Collections.Generic.List[object]]::new()
    Add-AitLibGrokLeaves $cfg @() $leaves $warn $ProfileKey
    $leaves.Sort($byPath)
    if ($leaves.Count -eq 0) { return (& $finish "n/a") }

    # --- config.toml -> lines and entries ------------------------------------------
    $exists = Test-AitLibGrokTargetExists $TargetPath
    $text = ""; $bom = ""
    if ($exists) {
        if ([IO.Directory]::Exists($TargetPath)) { return (& $finish "error-corrupt" "config.toml cannot be read") }
        try { $traw = [IO.File]::ReadAllBytes($TargetPath) }
        catch { return (& $finish "error-corrupt" "config.toml cannot be read") }
        try { $text = $strict.GetString($traw) }
        catch { return (& $finish "error-corrupt" "config.toml is not valid UTF-8") }
        if ($text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) { $bom = [string][char]0xFEFF; $text = $text.Substring(1) }
    }
    $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $content = [System.Collections.Generic.List[string]]::new()
    $term = [System.Collections.Generic.List[string]]::new()
    $start = 0
    while ($start -lt $text.Length) {
        $nl = $text.IndexOf([char]10, $start)
        if ($nl -lt 0) { $piece = $text.Substring($start); $start = $text.Length }
        else { $piece = $text.Substring($start, $nl - $start + 1); $start = $nl + 1 }
        if ($piece.EndsWith("`r`n", [StringComparison]::Ordinal)) { $content.Add($piece.Substring(0, $piece.Length - 2)); $term.Add("`r`n") }
        elseif ($piece.EndsWith("`n", [StringComparison]::Ordinal)) { $content.Add($piece.Substring(0, $piece.Length - 1)); $term.Add("`n") }
        else { $content.Add($piece); $term.Add("") }
    }

    $root = @{ Segs = [string[]]@(); Line = $null; Array = $false; InArray = $false; Scope = ""; Last = $null; Id = "" }
    $tables = [System.Collections.Generic.List[object]]::new()
    $tables.Add($root)
    $entries = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
    $arrCur = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $enclosingArrScope = {
        param([string[]]$Segs)
        for ($len = $Segs.Count - 1; $len -ge 1; $len--) {
            [string[]]$sub = [string[]]::new($len)
            [Array]::Copy($Segs, $sub, $len)
            $subPk = Get-AitLibGrokKey $sub
            if ($arrCur.ContainsKey($subPk)) { return [string]$arrCur[$subPk].Id }
        }
        return ""
    }
    $firstHeader = $null
    $cur = $root; $aid = 0
    for ($i = 0; $i -lt $content.Count; $i++) {
        $s = $content[$i]
        if ($rx.Blank.IsMatch($s)) { continue }
        if ($rx.Header.IsMatch($s)) {
            $arr = $rx.ArrHeader.IsMatch($s)
            $key = Read-AitLibGrokKey $s ($rx.Lead.Match($s).Length + 1 + [int]$arr)
            if ($null -eq $key) { return (& $finish "error-corrupt" "line $($i + 1): invalid table header") }
            $pos = $key.Pos
            $pos += $rx.Ws.Match($s, $pos).Length
            $closed = $rx.Close.Match($s, $pos).Success
            if ($closed) { $pos++ }
            if ($closed -and $arr) { $closed = $rx.Close.Match($s, $pos).Success; if ($closed) { $pos++ } }
            if (-not ($closed -and $rx.Tail.Match($s, $pos).Success)) { return (& $finish "error-corrupt" "line $($i + 1): invalid table header") }
            $pscope = & $enclosingArrScope $key.Segs
            $pk = Get-AitLibGrokKey $key.Segs
            for ($len = 1; $len -lt $key.Segs.Count; $len++) {
                [string[]]$pre = [string[]]::new($len)
                [Array]::Copy($key.Segs, $pre, $len)
                $preScope = & $enclosingArrScope $pre
                $kk = "K" + $preScope + [char]0 + (Get-AitLibGrokKey $pre)
                if ($seen.ContainsKey($kk)) {
                    return (& $finish "error-corrupt" "line $($i + 1): $(Get-AitLibGrokPath $pre) is already defined at line $($seen[$kk] + 1)")
                }
            }
            if ($arr) {
                foreach ($kind in @("T", "K", "D")) {
                    $ck = $kind + $pscope + [char]0 + $pk
                    if ($seen.ContainsKey($ck)) {
                        return (& $finish "error-corrupt" "line $($i + 1): table [[$(Get-AitLibGrokPath $key.Segs)]] is already defined at line $($seen[$ck] + 1)")
                    }
                }
                $akSeen = "A" + $pscope + [char]0 + $pk
                if (-not $seen.ContainsKey($akSeen)) { $seen[$akSeen] = $i }
                $aid++
                $elemId = if ($pscope -cne "") { "$pscope/A$aid" } else { "A$aid" }
                $toDrop = [System.Collections.Generic.List[string]]::new()
                foreach ($ak in $arrCur.Keys) {
                    if (Test-AitLibGrokPrefix $key.Segs $arrCur[$ak].Segs) { $toDrop.Add($ak) }
                }
                foreach ($ak in $toDrop) { [void]$arrCur.Remove($ak) }
                $arrCur[$pk] = @{ Segs = $key.Segs; Id = $elemId }
                $tbl = @{ Segs = $key.Segs; Line = $i; Array = $true; InArray = $true; Scope = $elemId; Last = $null; Id = $elemId }
            } else {
                foreach ($kind in @("T", "A", "K", "D")) {
                    $ck = $kind + $pscope + [char]0 + $pk
                    if ($seen.ContainsKey($ck)) {
                        return (& $finish "error-corrupt" "line $($i + 1): table [$(Get-AitLibGrokPath $key.Segs)] is already defined at line $($seen[$ck] + 1)")
                    }
                }
                $seen["T" + $pscope + [char]0 + $pk] = $i
                $tbl = @{ Segs = $key.Segs; Line = $i; Array = $false; InArray = ($pscope -cne ""); Scope = $pscope; Last = $null; Id = "" }
            }
            $tables.Add($tbl)
            $entries.Add(@{ Kind = "table"; T = $tbl; Line = $i })
            if ($null -eq $firstHeader) { $firstHeader = $i }
            $cur = $tbl
            continue
        }
        $key = Read-AitLibGrokKey $s 0
        $eq = $null
        if ($null -ne $key) { $eq = $rx.Eq.Match($s, $key.Pos) }
        if ($null -eq $eq -or -not $eq.Success) { return (& $finish "error-corrupt" "line $($i + 1): not a TOML line") }
        $col = $key.Pos + $eq.Length
        $v = Find-AitLibGrokValue $content $i $col
        if ($null -ne $v.Err) { return (& $finish "error-corrupt" $v.Err) }
        $j = $v.J
        if (-not $rx.Tail.Match($content[$j], $v.E).Success) { return (& $finish "error-corrupt" "line $($j + 1): text after value") }
        [string[]]$full = @($cur.Segs) + @($key.Segs)
        $scope = [string]$cur.Scope
        for ($len = @($cur.Segs).Count + 1; $len -lt $full.Count; $len++) {
            [string[]]$pre = [string[]]::new($len)
            [Array]::Copy($full, $pre, $len)
            $prePk = Get-AitLibGrokKey $pre
            foreach ($kind in @("K", "T", "A")) {
                $ck = $kind + $scope + [char]0 + $prePk
                if ($seen.ContainsKey($ck)) {
                    return (& $finish "error-corrupt" "line $($i + 1): $(Get-AitLibGrokPath $pre) is already defined at line $($seen[$ck] + 1)")
                }
            }
            $dk = "D" + $scope + [char]0 + $prePk
            if (-not $seen.ContainsKey($dk)) { $seen[$dk] = $i }
        }
        $fpk = Get-AitLibGrokKey $full
        foreach ($kind in @("K", "T", "A", "D")) {
            $ck = $kind + $scope + [char]0 + $fpk
            if ($seen.ContainsKey($ck)) {
                return (& $finish "error-corrupt" "line $($i + 1): $(Get-AitLibGrokPath $full) is already defined at line $($seen[$ck] + 1)")
            }
        }
        $seen["K" + $scope + [char]0 + $fpk] = $i
        $entries.Add(@{ Kind = "kv"; Full = $full; KeySegs = $key.Segs; T = $cur; Line = $i; J = $j; C = $col; E = $v.E })
        $cur.Last = $j
        $i = $j
    }

    # --- merge ---------------------------------------------------------------------
    $repl = [System.Collections.Generic.Dictionary[int, object]]::new()
    $after = [System.Collections.Generic.Dictionary[int, System.Collections.Generic.List[string]]]::new()
    $addAfter = {
        param([int]$At, [string]$Entry)
        if (-not $after.ContainsKey($At)) { $after[$At] = [System.Collections.Generic.List[string]]::new() }
        $after[$At].Add($Entry)
    }
    $insertAfter = {
        param($Tbl, [string]$Entry)
        $atLine = if ($null -ne $Tbl.Last) { $Tbl.Last } else { $Tbl.Line }
        & $addAfter $atLine $Entry
    }
    $newt = [System.Collections.Generic.List[object]]::new()
    $newtByKey = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($lf in $leaves) {
        $leafSegs = $lf.Segs; $match = $null
        foreach ($x in $entries) {
            $ln = $x.Line + 1
            if ($x.Kind -ceq "kv") {
                $entrySegs = $x.Full
                if (Test-AitLibGrokSame $entrySegs $leafSegs) { if ($null -eq $match) { $match = $x }; continue }
                if ((Test-AitLibGrokPrefix $entrySegs $leafSegs) -or (Test-AitLibGrokPrefix $leafSegs $entrySegs)) {
                    return (& $finish "error-conflict" "$($lf.Path): $(Get-AitLibGrokPath $entrySegs) is already set at line $ln")
                }
            } else {
                $tableSegs = $x.T.Segs
                if ($x.T.Array) {
                    if ((Test-AitLibGrokPrefix $tableSegs $leafSegs) -or (Test-AitLibGrokSame $tableSegs $leafSegs) -or (Test-AitLibGrokPrefix $leafSegs $tableSegs)) {
                        return (& $finish "error-conflict" "$($lf.Path): [[$(Get-AitLibGrokPath $tableSegs)]] is an array of tables at line $ln")
                    }
                } elseif ((Test-AitLibGrokSame $tableSegs $leafSegs) -or (Test-AitLibGrokPrefix $leafSegs $tableSegs)) {
                    return (& $finish "error-conflict" "$($lf.Path): [$(Get-AitLibGrokPath $tableSegs)] is a table at line $ln")
                }
            }
        }
        if ($null -ne $match) {
            $raw = Get-AitLibGrokRaw $content $term $match
            if ($raw -ceq $lf.Val) { continue }
            $cv = ConvertTo-AitLibGrokCanon $raw
            if ($null -ne $cv -and $cv -ceq $lf.Val) { continue }
            $shown = $rx.Fold.Replace($raw, " ")
            $repl[$match.Line] = @{ J = $match.J; C = $match.C; E = $match.E; Val = $lf.Val }
            $changes.Add(@{ Path = $lf.Path; Text = "CHANGED: $($lf.Path): $shown -> $($lf.Val)" })
            continue
        }
        $changes.Add(@{ Path = $lf.Path; Text = "ADDED: $($lf.Path) = $($lf.Val)" })
        $tp = [string[]]::new($leafSegs.Count - 1)
        [Array]::Copy($leafSegs, $tp, $leafSegs.Count - 1)
        $lastSeg = Get-AitLibGrokSeg $leafSegs[$leafSegs.Count - 1]
        $hostTable = $null
        foreach ($tb in $tables) { if (-not $tb.InArray -and (Test-AitLibGrokSame $tb.Segs $tp)) { $hostTable = $tb; break } }
        if ($null -ne $hostTable -and $tp.Count -eq 0) {
            if ($null -ne $root.Last) { $at = $root.Last }
            elseif ($null -ne $firstHeader) { $at = $firstHeader - 1 }
            else { $at = $content.Count - 1 }
            & $addAfter $at "$($lf.Path) = $($lf.Val)"
            continue
        }
        if ($null -ne $hostTable) { & $insertAfter $hostTable "$lastSeg = $($lf.Val)"; continue }
        $dot = $null
        foreach ($x in $entries) {
            if ($x.Kind -ceq "kv" -and -not $x.T.InArray -and (Test-AitLibGrokPrefix $tp $x.Full) -and (Test-AitLibGrokPrefix $x.T.Segs $tp)) { $dot = $x; break }
        }
        if ($null -ne $dot) {
            $dt = $dot.T
            $skip = @($dt.Segs).Count
            [string[]]$rel = @($leafSegs | Select-Object -Skip $skip)
            if ([object]::ReferenceEquals($dt, $root)) { & $addAfter $root.Last "$(Get-AitLibGrokPath $rel) = $($lf.Val)" }
            else { & $insertAfter $dt "$(Get-AitLibGrokPath $rel) = $($lf.Val)" }
            continue
        }
        $tk = Get-AitLibGrokKey $tp
        if (-not $newtByKey.ContainsKey($tk)) {
            $nt = @{ Segs = $tp; Lines = [System.Collections.Generic.List[string]]::new() }
            $newtByKey[$tk] = $nt
            $newt.Add($nt)
        }
        $newtByKey[$tk].Lines.Add("$lastSeg = $($lf.Val)")
    }
    if ($exists -and $changes.Count -eq 0) { return (& $finish "unchanged") }

    $sb = [Text.StringBuilder]::new()
    if ($after.ContainsKey(-1)) { foreach ($l in $after[-1]) { [void]$sb.Append($l).Append($eol) } }
    $n = 0
    while ($n -lt $content.Count) {
        if ($repl.ContainsKey($n)) {
            $r = $repl[$n]
            $line = $content[$n].Substring(0, $r.C) + $r.Val + $content[$r.J].Substring($r.E)
            $tm = $term[$r.J]; $last = $r.J
        } else {
            $line = $content[$n]; $tm = $term[$n]; $last = $n
        }
        $ins = $null
        if ($after.ContainsKey($last)) { $ins = $after[$last] }
        if ($null -ne $ins -and $tm -ceq "") { $tm = $eol }
        [void]$sb.Append($line).Append($tm)
        if ($null -ne $ins) { foreach ($l in $ins) { [void]$sb.Append($l).Append($eol) } }
        $n = $last + 1
    }
    if ($newt.Count -gt 0) {
        if ($sb.Length -gt 0) {
            if (-not $sb.ToString().EndsWith("`n", [StringComparison]::Ordinal)) { [void]$sb.Append($eol) }
            if (-not $rx.LastBlank.IsMatch($sb.ToString())) { [void]$sb.Append($eol) }
        }
        $firstTable = $true
        foreach ($nt in $newt) {
            if (-not $firstTable) { [void]$sb.Append($eol) }
            $firstTable = $false
            [void]$sb.Append("[").Append((Get-AitLibGrokPath $nt.Segs)).Append("]").Append($eol)
            foreach ($l in $nt.Lines) { [void]$sb.Append($l).Append($eol) }
        }
    }
    $status = if ($exists) { "updated" } else { "created" }
    return (& $finish $status $null ($bom + $sb.ToString()))
}

function Get-GrokConfigMerge {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProfilePath,
        [Parameter(Mandatory)][string]$TargetPath
    )
    return (Get-TomlConfigMerge -ProfilePath $ProfilePath -TargetPath $TargetPath -ProfileKey "grok.config" -DefaultsJson "")
}

# Whether PATH exists, following symlinks as perl -e does: a dangling link, or a
# link loop, is a missing target
function Test-AitLibGrokTargetExists([string]$Path) {
    if (-not ([IO.File]::Exists($Path) -or [IO.Directory]::Exists($Path))) { return $false }
    if ($null -eq [IO.FileInfo]::new($Path).LinkTarget) { return $true }
    try { $final = Resolve-AitLibGrokLink $Path }
    catch {
        LogDetail "grok config: $Path is a symlink loop, treated as missing ($($_.Exception.Message))"
        return $false
    }
    return ([IO.File]::Exists($final) -or [IO.Directory]::Exists($final))
}

# Remove the wrapper's temp file on an error path; clears ReadOnly first so
# Windows does not orphan read-only temp files; a failed removal is logged,
# never thrown, so the error the caller reports stays the one that happened
function Remove-AitLibGrokTemp([string]$Path) {
    if ([string]::IsNullOrEmpty($Path)) { return }
    try {
        if ([IO.File]::Exists($Path)) {
            $a = [IO.File]::GetAttributes($Path)
            if (($a -band [IO.FileAttributes]::ReadOnly) -and -not ($a -band [IO.FileAttributes]::ReparsePoint)) {
                [IO.File]::SetAttributes($Path, ($a -band (-bnot [IO.FileAttributes]::ReadOnly)))
            }
            [IO.File]::Delete($Path)
        }
    } catch { LogDetail "grok config: cannot remove the temp file ${Path}: $($_.Exception.Message)" }
}

# The path a symlink chain at PATH ends on (the last target may not exist yet);
# throws on a loop (more than 40 links)
function Resolve-AitLibGrokLink([string]$Path) {
    $p = $Path; $n = 0
    while ($null -ne ($l = [IO.FileInfo]::new($p).LinkTarget)) {
        if ([IO.Path]::IsPathRooted($l)) { $p = $l } else { $p = [IO.Path]::Combine([IO.Path]::GetDirectoryName($p), $l) }
        $n++
        if ($n -gt 40) { throw "too many levels of symbolic links at $p" }
    }
    return $p
}

function Invoke-TomlConfigMerge {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$ProfilePath = "",
        [Parameter(Mandatory)][string]$TargetPath,
        [switch]$DryRun,
        [string]$ProfileKey = "grok.config",
        [AllowEmptyString()][string]$DefaultsJson = "",
        [string]$LogLabel = "toml config"
    )
    if (-not $ProfileKey) { $ProfileKey = "grok.config" }
    if (-not $LogLabel) { $LogLabel = "toml config" }
    $testHook = if ($env:AITOOLS_TEST_TOML_RENDER_BROKEN) { $env:AITOOLS_TEST_TOML_RENDER_BROKEN } else { $env:AITOOLS_TEST_GROK_RENDER_BROKEN }
    $res = [pscustomobject]@{ Status = ""; Content = $null; Lines = [string[]]@(); Reason = "" }
    $target = $TargetPath
    # Before PowerShell 7.2 there is no FileInfo.LinkTarget to resolve a link
    # with: a symlinked target is refused, never replaced by a file
    if ($script:AitLibGrokPsVersion -lt [version]"7.2") {
        $attrs = $null
        try { $attrs = [IO.File]::GetAttributes($target) }
        catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] {
            LogDetail "${LogLabel}: $target does not exist yet ($($_.Exception.Message))"
        } catch {
            $res.Status = "error-write"; $res.Reason = "cannot read the attributes of ${target}: $(Get-AitErrorReason -ErrorRecord $_)"
            return $res
        }
        if ($null -ne $attrs -and ($attrs -band [IO.FileAttributes]::ReparsePoint)) {
            $res.Status = "error-write"; $res.Reason = "symlinked config.toml needs PowerShell 7.2+"
            return $res
        }
    }
    # A symlinked target is written through: every step below acts on the
    # resolved file, and the link stays a link
    try {
        if ($null -ne [IO.FileInfo]::new($target).LinkTarget) { $target = Resolve-AitLibGrokLink $target }
    } catch {
        $res.Status = "error-write"
        $res.Reason = "cannot resolve the symlink ${TargetPath}: $(Get-AitErrorReason -ErrorRecord $_)"
        return $res
    }
    try {
        $r = Get-TomlConfigMerge -ProfilePath $ProfilePath -TargetPath $target -ProfileKey $ProfileKey -DefaultsJson $DefaultsJson
    } catch {
        $res.Status = "error-render"
        $res.Reason = Get-AitErrorReason -ErrorRecord $_
        return $res
    }
    $res.Status = $r.Status; $res.Content = $r.Content; $res.Lines = $r.Lines; $res.Reason = $r.Reason
    foreach ($l in $r.Lines) { if ($l) { LogDetail "${LogLabel}: $l" } }
    if ($r.Status -cne "created" -and $r.Status -cne "updated") { return $res }
    if ($DryRun) { return $res }

    $tmpNew = "$target.aitools-tmp.$([Guid]::NewGuid().ToString('N'))"
    $hadTarget = [IO.File]::Exists($target)
    $orig = $null
    $origReadOnly = $false
    if ($hadTarget) {
        # The restore copy is ours; Backup-File runs right before replace so a
        # failed temp-file write never leaves a spurious .bak copy.
        try {
            $orig = [IO.File]::ReadAllBytes($target)
            $origAttrs = [IO.File]::GetAttributes($target)
            $origReadOnly = [bool]($origAttrs -band [IO.FileAttributes]::ReadOnly)
        } catch {
            $res.Status = "error-write"; $res.Reason = "cannot copy ${target}: $(Get-AitErrorReason -ErrorRecord $_)"
            return $res
        }
    } else {
        $dir = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($target))
        try { [void][IO.Directory]::CreateDirectory($dir) }
        catch {
            $res.Status = "error-write"; $res.Reason = "cannot create ${dir}: $(Get-AitErrorReason -ErrorRecord $_)"
            return $res
        }
    }
    # Exclusive random temp file (FileMode.CreateNew) prevents predictable-name
    # symlink clobber and stays writable even when an existing target is ReadOnly.
    try {
        $enc = [Text.UTF8Encoding]::new($false)
        $bytes = $enc.GetBytes([string]$r.Content)
        if ($testHook -ceq "1") {
            $extra = $enc.GetBytes("broken by AITOOLS_TEST_TOML_RENDER_BROKEN`n")
            $combined = [byte[]]::new($bytes.Length + $extra.Length)
            [Buffer]::BlockCopy($bytes, 0, $combined, 0, $bytes.Length)
            [Buffer]::BlockCopy($extra, 0, $combined, $bytes.Length, $extra.Length)
            $bytes = $combined
        }
        $fs = [IO.FileStream]::new($tmpNew, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $fs.Write($bytes, 0, $bytes.Length); $fs.Flush() } finally { $fs.Dispose() }
    } catch {
        $res.Status = "error-write"; $res.Reason = "cannot write ${tmpNew}: $(Get-AitErrorReason -ErrorRecord $_)"
        Remove-AitLibGrokTemp $tmpNew
        return $res
    }
    if ($hadTarget) {
        Backup-File $target
    }
    $clearedRo = $false
    try {
        if ($hadTarget -and $origReadOnly) {
            [IO.File]::SetAttributes($target, ([IO.File]::GetAttributes($target) -band (-bnot [IO.FileAttributes]::ReadOnly)))
            $clearedRo = $true
        }
        [IO.File]::Move($tmpNew, $target, $true)
        if ($hadTarget -and $origReadOnly) {
            [IO.File]::SetAttributes($target, ([IO.File]::GetAttributes($target) -bor [IO.FileAttributes]::ReadOnly))
        }
    } catch {
        if ($clearedRo) {
            try { [IO.File]::SetAttributes($target, ([IO.File]::GetAttributes($target) -bor [IO.FileAttributes]::ReadOnly)) }
            catch { LogDetail "${LogLabel}: cannot restore ReadOnly on ${target}: $($_.Exception.Message)" }
        }
        $res.Status = "error-write"; $res.Reason = "cannot replace ${target}: $(Get-AitErrorReason -ErrorRecord $_)"
        Remove-AitLibGrokTemp $tmpNew
        return $res
    }

    # Validation: the written file must re-render unchanged
    $v = $null; $verr = $null
    try {
        if ($testHook -ceq "crash") { throw "simulated renderer crash" }
        $v = Get-TomlConfigMerge -ProfilePath $ProfilePath -TargetPath $target -ProfileKey $ProfileKey -DefaultsJson $DefaultsJson
    } catch { $verr = $_ }
    if ($null -eq $verr -and $v.Status -ceq "unchanged") { return $res }
    $res.Status = "error-validate"
    if ($null -ne $verr) {
        $res.Reason = "the written file could not be re-rendered: $(Get-AitErrorReason -ErrorRecord $verr)"
    } else {
        $res.Reason = "the written file re-renders as $($v.Status)"
        if ($v.Reason) { $res.Reason += " ($($v.Reason))" }
    }
    if ($hadTarget) {
        $tmpRestore = "$target.aitools-tmp.$([Guid]::NewGuid().ToString('N'))"
        try {
            $rfs = [IO.FileStream]::new($tmpRestore, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            try { $rfs.Write($orig, 0, $orig.Length); $rfs.Flush() } finally { $rfs.Dispose() }
            if ($origReadOnly) {
                [IO.File]::SetAttributes($target, ([IO.File]::GetAttributes($target) -band (-bnot [IO.FileAttributes]::ReadOnly)))
            }
            [IO.File]::Move($tmpRestore, $target, $true)
            if ($origReadOnly) {
                [IO.File]::SetAttributes($target, ([IO.File]::GetAttributes($target) -bor [IO.FileAttributes]::ReadOnly))
            }
        } catch {
            Remove-AitLibGrokTemp $tmpRestore
            $res.Reason += "; restore failed, see the .bak copy"; LogDetail "${LogLabel}: restore failed: $($_.Exception.Message)"
        }
    } else {
        try { [IO.File]::Delete($target) }
        catch { $res.Reason += "; cannot remove the created file"; LogDetail "${LogLabel}: remove failed: $($_.Exception.Message)" }
    }
    return $res
}

function Invoke-GrokConfigMerge {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProfilePath,
        [Parameter(Mandatory)][string]$TargetPath,
        [switch]$DryRun
    )
    return (Invoke-TomlConfigMerge -ProfilePath $ProfilePath -TargetPath $TargetPath -DryRun:$DryRun -ProfileKey "grok.config" -DefaultsJson "" -LogLabel "grok config")
}

# ---------------------------------------------------------------------------
# Go install provenance detection (Windows)
# Returns: "winget", "chocolatey", "scoop", "msi", "none", or "unknown"
# ---------------------------------------------------------------------------
function Get-GoProvenance {
    # Get-Command exempt: command-existence check with explicit fallback
    $goCmd = Get-Command go -ErrorAction SilentlyContinue
    if (-not $goCmd) { return "none" }
    $goSource = $goCmd.Source
    if ($goSource -like '*\Program Files\Go\*') {
        $wingetCheck = winget list --id GoLang.Go --accept-source-agreements 2>&1 | Out-String
        if ($wingetCheck -match 'GoLang\.Go') { return "winget" }
        return "msi"
    }
    if ($goSource -like '*\chocolatey\*') { return "chocolatey" }
    if ($goSource -like '*\scoop\*') { return "scoop" }
    return "unknown"
}

# ---------------------------------------------------------------------------
# Ensure GOPATH\bin is on persistent User PATH (Windows)
# Returns $true if already present, $false if added
# ---------------------------------------------------------------------------
function Ensure-GopathBinOnPath {
    $gopath = $env:GOPATH
    if (-not $gopath) { $gopath = Join-Path $env:USERPROFILE "go" }
    $gopathBin = Join-Path $gopath "bin"
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if ($userPath -like "*$gopathBin*") { return $true }
    [Environment]::SetEnvironmentVariable("Path", "$userPath;$gopathBin", "User")
    Refresh-Path
    return $false
}

# ---------------------------------------------------------------------------
# Run summary file lifecycle (reference/logging.md 8.4, 8.5). Parity:
# summary_begin / summary_end in aitools-lib.sh.
#   Start-AitSummary     when $env:AITOOLS_SUMMARY_FILE is unset: create an empty
#                        temp file, export its path, and own it
#                        ($script:AitLibSummaryOwner = $true); when it is set:
#                        nothing (not the owner). A file that cannot be created
#                        leaves it unset and is one LogWarn (as summary_begin):
#                        the run goes on with nothing recorded and no panel.
#   Complete-AitSummary  when this script owns the file: draw the panel
#                        (Show-Summary: draw, keep last-summary.txt when
#                        AITOOLS_PRESERVE_SUMMARY=1, delete) and unset the
#                        variable; otherwise nothing.
# ---------------------------------------------------------------------------
function Start-AitSummary {
    $script:AitLibSummaryOwner = $false
    if ($env:AITOOLS_SUMMARY_FILE) { return }
    try {
        $f = Join-Path ([IO.Path]::GetTempPath()) ("aitools-summary-" + [guid]::NewGuid().ToString("N") + ".txt")
        [IO.File]::WriteAllText($f, "")
        $env:AITOOLS_SUMMARY_FILE = $f
        $script:AitLibSummaryOwner = $true
    } catch {
        LogWarn "run summary: cannot create a temp file ($($_.Exception.Message -replace '\s*\r?\n\s*', ' ')) -- no end-of-run panel this run"
    }
}
function Complete-AitSummary {
    if (-not $script:AitLibSummaryOwner) { return }
    Show-Summary
    $env:AITOOLS_SUMMARY_FILE = $null
    $script:AitLibSummaryOwner = $false
}

# ---------------------------------------------------------------------------
# Show-Summary [-Path FILE] [-Keep] -- draw the end-of-run panel from a run
# summary file (default $env:AITOOLS_SUMMARY_FILE), exactly as
# reference/logging.md 8.5 specifies; the record format and the reader rules
# are 8.4. Without -Keep it then keeps a copy as last-summary.txt in the log
# directory when AITOOLS_PRESERVE_SUMMARY=1, and deletes the file. Draws
# nothing when the file is missing or empty. When to draw, and who draws, is
# the entry points' job (Complete-AitSummary). Parity: show_summary.
#   Reader: ACTION -> everything after the second "|" is the instruction; other
#   kinds -> a missing trailing field is empty, extra fields are joined back
#   with "/"; an unknown kind, or a record other than ACTION with an empty name,
#   is skipped and logged at detail with the record quoted verbatim.
#   Panel: blank, rule ("-" x 60), green (one line per tool with an OK record
#   and no WARN or ERROR record under its name, at its first OK record, with
#   that record's status), yellow (WARN records), red (ERROR records), an
#   ACTION block (identical instructions once), rule. Identical yellow / red
#   records collapse into the first with " (xN)"; then at most 20 lines per
#   section and "+N more in deploy.log". A tool's DETAIL lines follow its first
#   panel line in that line's colour, and are not shown when that line is
#   beyond the cap or does not exist. Lengths, padding and cuts count Unicode
#   code points (runes), not UTF-16 units. Colours: Green, Yellow, Red, Magenta.
# ---------------------------------------------------------------------------
function Get-AitLibRuneCount([string]$Text) {
    $n = 0
    foreach ($r in $Text.EnumerateRunes()) { $n++ }
    return $n
}
# Get-AitLibCut TEXT N -- TEXT when at most N code points long, else its first
# N-3 code points and "..." (logging.md 8.5 cut)
function Get-AitLibCut([string]$Text, [int]$Max) {
    $runes = @($Text.EnumerateRunes())
    if ($runes.Count -le $Max) { return $Text }
    $keep = [Math]::Max(0, $Max - 3)
    $sb = [System.Text.StringBuilder]::new()
    for ($i = 0; $i -lt $keep; $i++) { [void]$sb.Append($runes[$i].ToString()) }
    return $sb.ToString() + "..."
}
# Get-AitLibPad TEXT N -- TEXT padded with spaces to N code points, never cut
function Get-AitLibPad([string]$Text, [int]$Width) {
    $n = Get-AitLibRuneCount $Text
    if ($n -ge $Width) { return $Text }
    return $Text + (' ' * ($Width - $n))
}
# Get-AitLibRedBody WHAT REASON -- the text of a red line (8.5 "A red line")
function Get-AitLibRedBody([string]$What, [string]$Reason) {
    if (-not $Reason) { return (Get-AitLibCut $What 70) }
    $w = Get-AitLibRuneCount $What
    $r = Get-AitLibRuneCount $Reason
    if ($w + 2 + $r -le 70) { return "${What}: $Reason" }
    $what2 = Get-AitLibCut $What ([Math]::Max(20, 70 - 2 - $r))
    $w2 = Get-AitLibRuneCount $what2
    $reason2 = Get-AitLibCut $Reason (70 - 2 - $w2)
    return "${what2}: $reason2"
}

function Show-Summary {
    param([string]$Path = "", [switch]$Keep)
    $sfile = if ($Path) { $Path } else { $env:AITOOLS_SUMMARY_FILE }
    if (-not $sfile) { return }
    $sfile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($sfile)
    if (-not (Test-Path -LiteralPath $sfile -PathType Leaf)) { return }
    $raw = ""
    try {
        $raw = [IO.File]::ReadAllText($sfile, [System.Text.UTF8Encoding]::new($false))
    } catch {
        LogDetail "run summary unreadable ($($_.Exception.Message)) -- no panel"
        return
    }
    $records = @($raw -split "`n" | ForEach-Object { $_ -replace "`r$", '' } | Where-Object { $_ -ne '' })
    if ($records.Count -eq 0) {
        if (-not $Keep) {
            try { Remove-Item -LiteralPath $sfile -Force -ErrorAction Stop }
            catch { LogDetail "run summary file not removed: $($_.Exception.Message)" }
        }
        return
    }

    # Read (8.4)
    $okFirst = [ordered]@{}                      # tool -> first OK status, in file order
    $warnOrErr = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $details = @{}                               # tool -> list of DETAIL texts
    $yellow = [System.Collections.Generic.List[object]]::new()
    $red = [System.Collections.Generic.List[object]]::new()
    $actions = [System.Collections.Generic.List[string]]::new()
    $actionSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($rec in $records) {
        $kind = ($rec -split '\|', 2)[0]
        if ($kind -ceq "ACTION") {
            $parts = $rec -split '\|', 3
            $instr = if ($parts.Count -ge 3) { $parts[2] } else { "" }
            if ($actionSeen.Add($instr)) { $actions.Add($instr) }
            continue
        }
        $f = @($rec -split '\|')
        $name = if ($f.Count -ge 2) { $f[1] } else { "" }
        if ($kind -cnotin @("OK", "DETAIL", "WARN", "ERROR") -or -not $name) {
            LogDetail "summary record skipped: $rec"
            continue
        }
        switch -CaseSensitive ($kind) {
            "OK" {
                $status = if ($f.Count -ge 3) { $f[2..($f.Count - 1)] -join "/" } else { "" }
                if (-not $okFirst.Contains($name)) { $okFirst[$name] = $status }
            }
            "DETAIL" {
                $d = if ($f.Count -ge 3) { $f[2..($f.Count - 1)] -join "/" } else { "" }
                if (-not $details.ContainsKey($name)) { $details[$name] = [System.Collections.Generic.List[string]]::new() }
                $details[$name].Add($d)
            }
            "WARN" {
                $t = if ($f.Count -ge 3) { $f[2..($f.Count - 1)] -join "/" } else { "" }
                [void]$warnOrErr.Add($name)
                $hit = $null
                foreach ($y in $yellow) { if ($y.Name -ceq $name -and $y.Text -ceq $t) { $hit = $y; break } }
                if ($hit) { $hit.Count++ } else { $yellow.Add([pscustomobject]@{ Name = $name; Text = $t; Count = 1 }) }
            }
            "ERROR" {
                $what = if ($f.Count -ge 3) { $f[2] } else { "" }
                $why = if ($f.Count -ge 4) { $f[3..($f.Count - 1)] -join "/" } else { "" }
                [void]$warnOrErr.Add($name)
                $hit = $null
                foreach ($x in $red) { if ($x.Name -ceq $name -and $x.What -ceq $what -and $x.Reason -ceq $why) { $hit = $x; break } }
                if ($hit) { $hit.Count++ } else { $red.Add([pscustomobject]@{ Name = $name; What = $what; Reason = $why; Count = 1 }) }
            }
        }
    }

    # Lay out (8.5): each line is @{ Text; Color }; DETAIL lines go under a
    # tool's first panel line only
    $out = [System.Collections.Generic.List[object]]::new()
    $placed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $addDetails = {
        param($Tool, $Color)
        if ($placed.Add($Tool) -and $details.ContainsKey($Tool)) {
            foreach ($d in $details[$Tool]) { $out.Add(@{ Text = (' ' * 26) + $d; Color = $Color }) }
        }
    }
    foreach ($tool in $okFirst.Keys) {
        if ($warnOrErr.Contains($tool)) { continue }
        $out.Add(@{ Text = "  [ok]  $(Get-AitLibPad $tool 16) $($okFirst[$tool])"; Color = "Green" })
        & $addDetails $tool "Green"
    }
    $n = 0
    foreach ($y in $yellow) {
        $n++
        if ($n -gt 20) { [void]$placed.Add($y.Name); continue }
        $suffix = if ($y.Count -gt 1) { " (x$($y.Count))" } else { "" }
        $out.Add(@{ Text = "  [!]   $(Get-AitLibPad $y.Name 16) $(Get-AitLibCut $y.Text 70)$suffix"; Color = "Yellow" })
        & $addDetails $y.Name "Yellow"
    }
    if ($yellow.Count -gt 20) { $out.Add(@{ Text = (' ' * 8) + "+$($yellow.Count - 20) more in deploy.log"; Color = "Yellow" }) }
    $n = 0
    foreach ($x in $red) {
        $n++
        if ($n -gt 20) { [void]$placed.Add($x.Name); continue }
        $suffix = if ($x.Count -gt 1) { " (x$($x.Count))" } else { "" }
        $out.Add(@{ Text = "  [ERR] $(Get-AitLibPad $x.Name 16) $(Get-AitLibRedBody $x.What $x.Reason)$suffix"; Color = "Red" })
        & $addDetails $x.Name "Red"
    }
    if ($red.Count -gt 20) { $out.Add(@{ Text = (' ' * 8) + "+$($red.Count - 20) more in deploy.log"; Color = "Red" }) }

    $rule = "-" * 60
    Write-Host ""
    Write-Host $rule
    foreach ($o in $out) { Write-Host $o.Text -ForegroundColor $o.Color }
    if ($actions.Count -gt 0) {
        Write-Host ""
        Write-Host "  ACTION REQUIRED -- run before tools are ready:" -ForegroundColor Magenta
        foreach ($a in $actions) { Write-Host "  >>  $a" -ForegroundColor Magenta }
    }
    Write-Host $rule

    if ($Keep) { return }
    # Preserve summary for log compliance checks
    if ($env:AITOOLS_PRESERVE_SUMMARY -eq "1") {
        $preserveDest = Join-Path $script:logDir "last-summary.txt"
        try { Copy-Item -LiteralPath $sfile -Destination $preserveDest -Force -ErrorAction Stop }
        catch { Log "run summary not preserved as last-summary.txt: $($_.Exception.Message)" "warn" }
    }
    # Summary file cleanup (already displayed; the next run creates a fresh one)
    try { Remove-Item -LiteralPath $sfile -Force -ErrorAction Stop }
    catch { LogDetail "run summary file not removed: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
# Build prerequisite checking
# ---------------------------------------------------------------------------

# Known build prerequisites by ecosystem.
# To add a new prerequisite: add an entry to the appropriate ecosystem array.
# Fields: Name (display), Check (scriptblock), Install (remediation), Platform (win/mac/all)
$script:BuildPrereqs = @{
    "cargo" = @(
        @{
            Name    = "MSVC Build Tools"
            Check   = {
                $vsWhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
                if (Test-Path $vsWhere) {
                    $installs = & $vsWhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
                    return [bool]$installs
                }
                return $false
            }
            Install = "winget install Microsoft.VisualStudio.2022.BuildTools (add 'Desktop Development with C++' workload)"
            Platform = "win"
        },
        @{
            Name       = "NASM"
            ToolName   = "nasm"
            # Get-Command exempt: command-existence check with explicit fallback
            Check      = { [bool](Get-Command nasm -ErrorAction SilentlyContinue) }
            # Verified: 2026-03-11 (winget NASM.NASM v3.01, per-user Nullsoft installer)
            KnownPaths = @("$env:LOCALAPPDATA\bin\NASM\nasm.exe", "$env:ProgramFiles\NASM\nasm.exe", "${env:ProgramFiles(x86)}\NASM\nasm.exe")
            Install    = "winget install NASM.NASM"
            Platform   = "win"
        },
        @{
            Name       = "CMake"
            ToolName   = "cmake"
            # Get-Command exempt: command-existence check with explicit fallback
            Check      = { [bool](Get-Command cmake -ErrorAction SilentlyContinue) }
            # Official: cmake.org/download lists pip, ZIP, MSI (not winget)
            # PyPI: cmake 4.2.3, maintained by Kitware (jcfr@kitware.com)
            # Source: https://cmake.org/download/ + https://pypi.org/project/cmake/
            # Verified source: 2026-03-12 via chrome-devtools
            KnownPaths = @(
                "$env:USERPROFILE\.local\bin\cmake.exe",       # Verified: 2026-03-12 (v4.2.3, uv tool install)
                "$env:APPDATA\Python\Scripts\cmake.exe",       # UNVERIFIED: pip install --user
                "$env:ProgramFiles\CMake\bin\cmake.exe"        # UNVERIFIED: MSI fallback
            )
            Install    = "uv tool install cmake"
            Platform   = "win"
        }
    )
}

# Ensure-ToolOnPath: Verify a tool is findable after installation.
# Tries: 1) Get-Command (current PATH), 2) Refresh-Path (registry reload),
# 3) KnownPaths fallback (filesystem check + session PATH update).
# Returns $true if tool is now on PATH, $false otherwise.
# Callers: setup scripts after winget install, Check-BuildPrereqs fallback.
function Ensure-ToolOnPath {
    param(
        [Parameter(Mandatory)][string]$ToolName,
        [Parameter(Mandatory)][string[]]$KnownPaths
    )
    # Get-Command exempt: command-existence check with explicit fallback
    if (Get-Command $ToolName -ErrorAction SilentlyContinue) { return $true }

    # Reload PATH from registry (picks up changes from winget installers)
    Refresh-Path
    if (Get-Command $ToolName -ErrorAction SilentlyContinue) { return $true }

    # Fallback: check known install locations on disk
    foreach ($kp in $KnownPaths) {
        if (Test-Path $kp) {
            $parentDir = Split-Path $kp -Parent
            $env:Path = "$parentDir;$env:Path"
            Log "$ToolName found at $kp (added to session PATH)"
            return $true
        }
    }
    return $false
}

function Get-HarnessPython {
    # Resolve the harness-managed Python interpreter deterministically.
    # Prefers the uv shim under ~/.local\bin so the harness uses the managed
    # interpreter even in non-interactive contexts where login PATH order does
    # not apply. Returns the resolved path or command name; $null if none found.
    # UNTESTED on Windows -- mirrors harness_python in aitools-lib.sh.
    $localBin = Join-Path $HOME ".local\bin"
    foreach ($exe in @("python3.exe", "python.exe")) {
        $shim = Join-Path $localBin $exe
        if (Test-Path $shim) { return $shim }
    }
    # Get-Command exempt: command-existence check with explicit fallback
    if (Get-Command python3 -ErrorAction SilentlyContinue) { return "python3" }
    if (Get-Command python -ErrorAction SilentlyContinue) { return "python" }
    return $null
}

function Check-BuildPrereqs {
    <#
    .SYNOPSIS
    Checks known build prerequisites for an ecosystem (cargo, pip, go).
    Returns array of missing prerequisites. Empty array = all present.
    Callers decide whether to abort or warn.

    Detection order per prerequisite:
    1. Run the Check scriptblock (typically Get-Command / PATH-based)
    2. If Check fails AND entry has KnownPaths + ToolName, call Ensure-ToolOnPath
       which tries Refresh-Path then filesystem fallback
    3. If still not found, add to missing array
    #>
    param(
        [Parameter(Mandatory)][string]$Ecosystem
    )

    $prereqs = $script:BuildPrereqs[$Ecosystem]
    if (-not $prereqs) { return @() }

    $missing = @()
    foreach ($p in $prereqs) {
        # Filter by platform
        if ($p.Platform -eq "win" -and -not $IsWindows) { continue }
        if ($p.Platform -eq "mac" -and $IsWindows) { continue }

        $present = & $p.Check
        if (-not $present -and $p.KnownPaths -and $p.ToolName) {
            $present = Ensure-ToolOnPath -ToolName $p.ToolName -KnownPaths $p.KnownPaths
        }
        if (-not $present) {
            $missing += $p
        }
    }
    return $missing
}

# ---------------------------------------------------------------------------
# Build failure diagnosis
# ---------------------------------------------------------------------------

# Known build failure signatures: ONE list, identical in aitools-lib.sh
# (diagnose_build_failure) and here: the same order, names, patterns and
# remedies. The first match wins; patterns are matched case-insensitively, line
# by line, and are valid in Perl and .NET. Remedies name every platform, so one
# text serves both twins. Get-AitErrorReason returns "<Name>: <Remedy>" for a
# match (reference/logging.md 8.3, rule 1).
# To add a new signature: add an entry here AND in aitools-lib.sh.
$script:BuildFailureSignatures = @(
    @{ Name = "NASM";           Pattern = 'NASM command not found'
       Remedy = "brew install nasm / apt-get install nasm / winget install NASM.NASM" }
    @{ Name = "Linker";         Pattern = 'linker.*not found|link\.exe.*not found'
       Remedy = "Install Xcode CLI tools (macOS), build-essential (Linux) or MSVC Build Tools with C++ workload (Windows)" }
    @{ Name = "CMake";          Pattern = 'cmake.*not found|Could not find cmake'
       Remedy = "brew install cmake / uv tool install cmake (see cmake.org/download)" }
    @{ Name = "pkg-config";     Pattern = 'pkg-config.*not found'
       Remedy = "brew install pkg-config / apt-get install pkg-config" }
    @{ Name = "Python headers"; Pattern = 'Python\.h.*not found|python[0-9.]*-dev(el)?\b'
       Remedy = "Install python3-dev or python3-devel (Python development headers)" }
    @{ Name = "C compiler";     Pattern = 'C compiler.*not found|\bcc\b.*not found'
       Remedy = "Install a C compiler (MSVC/gcc/clang)" }
    @{ Name = "OpenSSL";        Pattern = 'openssl.*not found|OPENSSL_DIR'
       Remedy = "brew install openssl / apt-get install libssl-dev, or set OPENSSL_DIR" }
)

function Diagnose-BuildFailure {
    <#
    .SYNOPSIS
    Scans build output for known failure signatures and returns actionable remediation.
    Call this after a build command fails to surface the real cause.
    Returns the matching entry (@{ Name; Pattern; Remedy }), or $null if no known
    signature matches (generic failure). Each line of Output is matched
    case-insensitively; the first entry that matches any line wins.
    Parity: diagnose_build_failure in aitools-lib.sh (prints "NAME|REMEDY").
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Output
    )

    $lines = $Output -split "`r?`n"
    foreach ($sig in $script:BuildFailureSignatures) {
        foreach ($l in $lines) {
            if ($l -match $sig.Pattern) { return $sig }
        }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Managed MCP server definitions & Antigravity reconciliation (PR-W1-5)
# ---------------------------------------------------------------------------
# Canonical server coordinates shared by setup-user-mcp.ps1 and tests.
# Parity: scripts/aitools-lib.sh (MCP_URL_VERCEL, MCP_URL_WEBFLOW,
# mcp_profile_chrome_devtools_args, antigravity_config_dir,
# antigravity_is_installed, antigravity_enabled_plugin_info,
# antigravity_reconcile_mcp).
$script:McpChromeDevtoolsPkg = "chrome-devtools-mcp@latest"
$script:McpUrlVercel = "https://mcp.vercel.com"
$script:McpUrlWebflow = "https://mcp.webflow.com/mcp"

function Test-AitLibJsonObject {
    # True iff $Value is a JSON object deserialized by ConvertFrom-Json.
    # PowerShell's [PSCustomObject] is an alias for [PSObject], which matches
    # strings/numbers/booleans/arrays under `-is [PSCustomObject]`; checking the
    # concrete CLR type name rejects scalar primitives and arrays accurately.
    param($Value)
    return ($null -ne $Value -and $Value.GetType().FullName -ceq 'System.Management.Automation.PSCustomObject')
}

function Get-AntigravityConfigDir {
    # Global Antigravity config directory (~/.gemini/config).
    # Windows path %USERPROFILE%\.gemini\config is # UNVERIFIED (pending Windows 11 workstation check).
    # Honors AITOOLS_ANTIGRAVITY_CONFIG_DIR override (tests).
    if ($env:AITOOLS_ANTIGRAVITY_CONFIG_DIR) {
        return $env:AITOOLS_ANTIGRAVITY_CONFIG_DIR
    }
    $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    # UNVERIFIED on Windows 11
    return (Join-Path $homeDir ".gemini\config")
}

function Test-AntigravityInstalled {
    # Returns $true if Antigravity config directory exists or agy CLI is on PATH.
    $cfgDir = Get-AntigravityConfigDir
    if (Test-Path -LiteralPath $cfgDir -PathType Container) {
        return $true
    }
    # Get-Command exempt: command-existence check with explicit fallback
    if (Get-Command agy -ErrorAction SilentlyContinue) {
        return $true
    }
    return $false
}

function Get-CodexConfigDir {
    # Global OpenAI Codex config directory ($env:CODEX_HOME or %USERPROFILE%\.codex).
    if (-not [string]::IsNullOrEmpty($env:CODEX_HOME)) {
        $trimmed = $env:CODEX_HOME.TrimEnd('\', '/')
        if ($trimmed) { return $trimmed }
        return $env:CODEX_HOME
    }
    $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    return (Join-Path $homeDir ".codex")
}

function Test-CodexInstalled {
    # Returns $true if Codex config directory exists or codex CLI binary is present
    # (on PATH or standalone %LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe).
    $cfgDir = Get-CodexConfigDir
    if ($cfgDir -and (Test-Path -LiteralPath $cfgDir -PathType Container)) {
        return $true
    }
    # Get-Command exempt: command-existence check with explicit fallback
    if (Get-Command codex -ErrorAction SilentlyContinue) {
        return $true
    }
    if (-not [string]::IsNullOrEmpty($env:LOCALAPPDATA)) {
        # UNVERIFIED on live Windows 11: %LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe
        $standaloneExe = Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex\bin\codex.exe"
        if (Test-Path -LiteralPath $standaloneExe -PathType Leaf) {
            return $true
        }
    }
    return $false
}

function Get-OpencodeConfigDir {
    # Global OpenCode config directory (%USERPROFILE%\.config\opencode).
    # Windows path %USERPROFILE%\.config\opencode is # UNVERIFIED (pending Windows 11 workstation check).
    # Honors OPENCODE_CONFIG_DIR override.
    if ($env:OPENCODE_CONFIG_DIR) {
        return $env:OPENCODE_CONFIG_DIR
    }
    $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    # UNVERIFIED on Windows 11
    return (Join-Path (Join-Path $homeDir ".config") "opencode")
}

function Test-OpencodeInstalled {
    # Returns $true if OpenCode config directory exists or opencode CLI is on PATH.
    $cfgDir = Get-OpencodeConfigDir
    if (Test-Path -LiteralPath $cfgDir -PathType Container) {
        return $true
    }
    # Get-Command exempt: command-existence check with explicit fallback
    if (Get-Command opencode -ErrorAction SilentlyContinue) {
        return $true
    }
    return $false
}

function Get-McpProfileChromeDevtoolsArgs {
    # Reads optional mcp.chromeDevtoolsArgs (array of non-empty strings) from profile.json.
    # Returns [string[]] (empty array if absent). Never fails on missing profile.json.
    $pf = ""
    if ($env:AITOOLS_PROFILE_FILE) {
        $pf = $env:AITOOLS_PROFILE_FILE
    } else {
        $urp = ""
        if ($env:AITOOLS_USER_REPO_PATH) {
            $urp = $env:AITOOLS_USER_REPO_PATH
        } else {
            $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
            $cfgFile = Join-Path $homeDir ".aitools\config.json"
            if (Test-Path -LiteralPath $cfgFile -PathType Leaf) {
                $rawUrp = ReadConfigKey -File $cfgFile -Key "userRepoPath"
                if ($rawUrp) {
                    if ($rawUrp -eq "~") {
                        $urp = $homeDir
                    } elseif ($rawUrp.StartsWith("~/") -or $rawUrp.StartsWith("~\")) {
                        $urp = Join-Path $homeDir $rawUrp.Substring(2)
                    } else {
                        $urp = $rawUrp
                    }
                }
            }
        }
        if ($urp) {
            $pf = Join-Path $urp "profile.json"
        }
    }
    if (-not $pf -or -not (Test-Path -LiteralPath $pf -PathType Leaf)) {
        return ,@()
    }
    $data = $null
    try {
        $rawText = [System.IO.File]::ReadAllText($pf, [System.Text.UTF8Encoding]::new($false))
        $rawText = $rawText -replace '^\uFEFF', ''
        $data = $rawText | ConvertFrom-Json
    } catch {
        LogWarn "profile.json could not be parsed for mcp.chromeDevtoolsArgs ($($_.Exception.Message))"
        return ,@()
    }
    if (-not (Test-AitLibJsonObject $data)) { return ,@() }
    if (-not ($data.PSObject.Properties.Name -contains "mcp")) { return ,@() }
    $mcpObj = $data.mcp
    if (-not (Test-AitLibJsonObject $mcpObj)) { return ,@() }
    if (-not ($mcpObj.PSObject.Properties.Name -contains "chromeDevtoolsArgs")) { return ,@() }
    $rawArgs = $mcpObj.chromeDevtoolsArgs
    if ($null -eq $rawArgs -or $rawArgs -isnot [System.Collections.IList]) {
        LogWarn "profile.json mcp.chromeDevtoolsArgs must be an array of strings -- ignored"
        return ,@()
    }
    $valid = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($rawArgs)) {
        if ($item -is [string] -and $item.Trim().Length -gt 0) {
            if (-not $valid.Contains($item)) {
                [void]$valid.Add($item)
            }
        } else {
            LogWarn "ignoring invalid entry in profile.json mcp.chromeDevtoolsArgs"
        }
    }
    return ,@($valid.ToArray())
}

function Get-AntigravityEnabledPluginInfo {
    # Read-only inspection of Antigravity installed plugins and 3-state enablement:
    #   1. config.json.plugins[<dir>].enabled === false -> disabled
    #   2. config.json.plugins[<dir>].enabled === true  -> enabled
    #   3. enabled omitted (or dir absent from config.json.plugins) -> enabled unless
    #      <dir>/plugin.json (or <dir>/.antigravity-plugin/plugin.json) sets disabled === true
    # Optional -ExcludePlugin skips a plugin directory name (case-insensitively, e.g.
    # "aitools") so setup-user-antigravity never counts its own previously deployed
    # skills as colliding with itself.
    # NEVER writes config.json.
    # Returns [PSCustomObject]@{ Plugins = [string[]]; McpServers = @{ server -> plugin }; Skills = @{ skill -> plugin } }.
    param(
        [string]$GeminiConfigDir = "",
        [string]$ExcludePlugin = ""
    )
    if (-not $GeminiConfigDir) { $GeminiConfigDir = Get-AntigravityConfigDir }

    $configPath = Join-Path $GeminiConfigDir "config.json"
    $pluginsRoot = Join-Path $GeminiConfigDir "plugins"

    $configPlugins = @{}
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $rawCfg = [System.IO.File]::ReadAllText($configPath, [System.Text.UTF8Encoding]::new($false))
            $rawCfg = $rawCfg -replace '^\uFEFF', ''
            $parsedCfg = $rawCfg | ConvertFrom-Json -NoEnumerate
            if ((Test-AitLibJsonObject $parsedCfg) -and ($parsedCfg.PSObject.Properties.Name -contains "plugins") -and (Test-AitLibJsonObject $parsedCfg.plugins)) {
                $configPlugins = ConvertPSObjectToHashtable $parsedCfg.plugins
            }
        } catch {
            LogWarn "$configPath is invalid JSON: $($_.Exception.Message)"
        }
    }

    $enabledPlugins = New-Object System.Collections.Generic.List[string]
    $mcpOwners = @{}
    $skillOwners = @{}

    if (Test-Path -LiteralPath $pluginsRoot -PathType Container) {
        $dirs = @([System.IO.Directory]::GetDirectories($pluginsRoot) | ForEach-Object { [System.IO.Path]::GetFileName($_) })
        [Array]::Sort($dirs, [StringComparer]::Ordinal)

        foreach ($dirName in $dirs) {
            if (-not $dirName -or $dirName.StartsWith(".")) { continue }
            if ($ExcludePlugin -and [string]::Equals($dirName, $ExcludePlugin, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $pDir = Join-Path $pluginsRoot $dirName

            # 3-state resolution: explicit config.json boolean wins; else plugin.json disabled !== true
            $isEnabled = $true
            $hasExplicitBool = $false
            if ($configPlugins.ContainsKey($dirName) -and $configPlugins[$dirName] -is [System.Collections.IDictionary]) {
                $cfgEntry = $configPlugins[$dirName]
                if ($cfgEntry.ContainsKey("enabled") -and $cfgEntry["enabled"] -is [bool]) {
                    $isEnabled = [bool]$cfgEntry["enabled"]
                    $hasExplicitBool = $true
                }
            }
            if (-not $hasExplicitBool) {
                $manifestPath = Join-Path $pDir "plugin.json"
                if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
                    $manifestPath = Join-Path $pDir ".antigravity-plugin\plugin.json"
                }
                if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
                    try {
                        $rawMan = [System.IO.File]::ReadAllText($manifestPath, [System.Text.UTF8Encoding]::new($false))
                        $rawMan = $rawMan -replace '^\uFEFF', ''
                        $manObj = $rawMan | ConvertFrom-Json
                        if ((Test-AitLibJsonObject $manObj) -and ($manObj.PSObject.Properties.Name -contains "disabled") -and $manObj.disabled -is [bool] -and $manObj.disabled -eq $true) {
                            $isEnabled = $false
                        }
                    } catch {
                        LogWarn "$manifestPath is invalid JSON: $($_.Exception.Message)"
                    }
                }
            }

            if (-not $isEnabled) { continue }
            [void]$enabledPlugins.Add($dirName)

            # Collect MCP server keys from <plugin>/mcp_config.json
            $mcpPath = Join-Path $pDir "mcp_config.json"
            if (Test-Path -LiteralPath $mcpPath -PathType Leaf) {
                try {
                    $rawMcp = [System.IO.File]::ReadAllText($mcpPath, [System.Text.UTF8Encoding]::new($false))
                    $rawMcp = $rawMcp -replace '^\uFEFF', ''
                    $mcpObj = $rawMcp | ConvertFrom-Json
                    if ((Test-AitLibJsonObject $mcpObj) -and ($mcpObj.PSObject.Properties.Name -contains "mcpServers") -and (Test-AitLibJsonObject $mcpObj.mcpServers)) {
                        $srvNames = @($mcpObj.mcpServers.PSObject.Properties.Name)
                        [Array]::Sort($srvNames, [StringComparer]::Ordinal)
                        foreach ($key in $srvNames) {
                            if (-not $mcpOwners.ContainsKey($key)) {
                                $mcpOwners[$key] = $dirName
                            }
                        }
                    }
                } catch {
                    LogWarn "$mcpPath is invalid JSON: $($_.Exception.Message)"
                }
            }

            # Collect skill directory names from <plugin>/skills/*
            $skillsDir = Join-Path $pDir "skills"
            if (Test-Path -LiteralPath $skillsDir -PathType Container) {
                $skDirs = @([System.IO.Directory]::GetDirectories($skillsDir) | ForEach-Object { [System.IO.Path]::GetFileName($_) })
                [Array]::Sort($skDirs, [StringComparer]::Ordinal)
                foreach ($sk in $skDirs) {
                    if (-not $sk -or $sk.StartsWith(".")) { continue }
                    if (-not $skillOwners.ContainsKey($sk)) {
                        $skillOwners[$sk] = $dirName
                    }
                }
            }
        }
    }

    return [PSCustomObject]@{
        Plugins    = @($enabledPlugins.ToArray())
        McpServers = $mcpOwners
        Skills     = $skillOwners
    }
}

function Test-AntigravityPluginVersionLag {
    # Read-only informational check: if chrome-devtools-plugin is enabled and its
    # installed_version.json (or plugin.json) version is older than the vendored
    # chrome-devtools-mcp version in scripts/vendored-skills.json, logs an info
    # notice. Never warns, never errors, never modifies any file.
    # Parity: antigravity_check_plugin_version_lag in scripts/aitools-lib.sh.
    param(
        [string]$GeminiConfigDir = "",
        [string]$VendoredManifest = ""
    )
    if (-not $GeminiConfigDir) { $GeminiConfigDir = Get-AntigravityConfigDir }
    if (-not $VendoredManifest -or -not (Test-Path -LiteralPath $VendoredManifest -PathType Leaf)) { return }
    $pluginDir = Join-Path (Join-Path $GeminiConfigDir "plugins") "chrome-devtools-plugin"
    if (-not (Test-Path -LiteralPath $pluginDir -PathType Container)) { return }

    # Respect 3-state enablement: skip notice if chrome-devtools-plugin is disabled
    $isEnabled = $true
    $hasExplicitBool = $false
    $cfgPath = Join-Path $GeminiConfigDir "config.json"
    if (Test-Path -LiteralPath $cfgPath -PathType Leaf) {
        try {
            $rawCfg = ([System.IO.File]::ReadAllText($cfgPath, [System.Text.UTF8Encoding]::new($false))) -replace '^\uFEFF', ''
            $cfgObj = $rawCfg | ConvertFrom-Json -NoEnumerate
            if ((Test-AitLibJsonObject $cfgObj) -and ($cfgObj.PSObject.Properties.Name -contains "plugins") -and (Test-AitLibJsonObject $cfgObj.plugins)) {
                $pProp = $cfgObj.plugins.PSObject.Properties["chrome-devtools-plugin"]
                if ($null -ne $pProp -and (Test-AitLibJsonObject $pProp.Value)) {
                    $enProp = $pProp.Value.PSObject.Properties["enabled"]
                    if ($null -ne $enProp -and $enProp.Value -is [bool]) {
                        $isEnabled = [bool]$enProp.Value
                        $hasExplicitBool = $true
                    }
                }
            }
        } catch {
            LogDetail "Test-AntigravityPluginVersionLag: could not parse ${cfgPath}: $($_.Exception.Message)"
        }
    }
    $pmObj = $null
    $pmPath = Join-Path $pluginDir "plugin.json"
    if (Test-Path -LiteralPath $pmPath -PathType Leaf) {
        try {
            $rawPm = ([System.IO.File]::ReadAllText($pmPath, [System.Text.UTF8Encoding]::new($false))) -replace '^\uFEFF', ''
            $pmObj = $rawPm | ConvertFrom-Json -NoEnumerate
        } catch {
            LogDetail "Test-AntigravityPluginVersionLag: could not parse ${pmPath}: $($_.Exception.Message)"
        }
    }
    if (-not $hasExplicitBool -and (Test-AitLibJsonObject $pmObj)) {
        $disProp = $pmObj.PSObject.Properties["disabled"]
        if ($null -ne $disProp -and $disProp.Value -is [bool] -and $disProp.Value -eq $true) {
            $isEnabled = $false
        }
    }
    if (-not $isEnabled) { return }

    $instVer = ""
    $ivPath = Join-Path $pluginDir "installed_version.json"
    if (Test-Path -LiteralPath $ivPath -PathType Leaf) {
        try {
            $rawIv = ([System.IO.File]::ReadAllText($ivPath, [System.Text.UTF8Encoding]::new($false))) -replace '^\uFEFF', ''
            $ivObj = $rawIv | ConvertFrom-Json -NoEnumerate
            if ((Test-AitLibJsonObject $ivObj) -and ($ivObj.PSObject.Properties.Name -contains "version") -and $ivObj.version -is [string]) {
                $instVer = $ivObj.version.Trim()
            }
        } catch {
            LogDetail "Test-AntigravityPluginVersionLag: could not parse ${ivPath}: $($_.Exception.Message)"
        }
    }
    if (-not $instVer -and (Test-AitLibJsonObject $pmObj) -and ($pmObj.PSObject.Properties.Name -contains "version") -and $pmObj.version -is [string]) {
        $instVer = $pmObj.version.Trim()
    }
    if (-not $instVer) { return }

    $vendVer = ""
    try {
        $rawVm = ([System.IO.File]::ReadAllText($VendoredManifest, [System.Text.UTF8Encoding]::new($false))) -replace '^\uFEFF', ''
        $vmObj = $rawVm | ConvertFrom-Json -NoEnumerate
        if ((Test-AitLibJsonObject $vmObj) -and ($vmObj.PSObject.Properties.Name -contains "sources")) {
            foreach ($src in @($vmObj.sources)) {
                if ((Test-AitLibJsonObject $src) -and $src.id -ceq "chrome-devtools-mcp" -and $src.version -is [string]) {
                    $vendVer = $src.version.Trim()
                    break
                }
            }
        }
    } catch {
        LogDetail "Test-AntigravityPluginVersionLag: could not parse ${VendoredManifest}: $($_.Exception.Message)"
        return
    }
    if (-not $vendVer) { return }

    if ($instVer -notmatch '^v?(\d+)\.(\d+)\.(\d+)') { return }
    $a = @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
    if ($vendVer -notmatch '^v?(\d+)\.(\d+)\.(\d+)') { return }
    $b = @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
    for ($i = 0; $i -lt 3; $i++) {
        if ($a[$i] -lt $b[$i]) {
            Log "Antigravity plugin 'chrome-devtools-plugin' is at v$instVer (aitools vendored skills are at v$vendVer) -- update chrome-devtools-plugin in Antigravity Marketplace when available"
            return
        }
        if ($a[$i] -gt $b[$i]) { return }
    }
}

function Invoke-AntigravityMcpReconcile {
    # Read-then-merge managed MCP servers (chrome-devtools-mcp, vercel, webflow) into
    # <GeminiConfigDir>/mcp_config.json (Windows: cmd /c npx -y chrome-devtools-mcp@latest --isolated).
    # Parity: antigravity_reconcile_mcp in scripts/aitools-lib.sh.
    # Returns [PSCustomObject]@{ Status = "created"|"updated"|"verified"|"dry-run"|"failed"; Changed = [bool] }.
    param(
        [string]$GeminiConfigDir = "",
        [switch]$DryRun,
        [switch]$Force
    )
    if (-not $GeminiConfigDir) { $GeminiConfigDir = Get-AntigravityConfigDir }

    $pluginInfo = Get-AntigravityEnabledPluginInfo -GeminiConfigDir $GeminiConfigDir
    $pluginMcpOwners = $pluginInfo.McpServers
    $profileExtraArgs = Get-McpProfileChromeDevtoolsArgs
    $requiredChromeArgs = @("/c", "npx", "-y", $script:McpChromeDevtoolsPkg, "--isolated")

    $mcpConfig = Join-Path $GeminiConfigDir "mcp_config.json"
    $existed = Test-Path -LiteralPath $mcpConfig -PathType Leaf
    if ($existed) {
        Log "Merging managed servers into $mcpConfig"
    } else {
        Log "Creating $mcpConfig"
    }

    $config = @{}
    $corrupt = $false
    $corruptReason = ""
    $existingNorm = $null

    if ($existed) {
        try {
            $raw = [System.IO.File]::ReadAllText($mcpConfig, [System.Text.UTF8Encoding]::new($false))
            $rawClean = $raw -replace '^\uFEFF', ''
            $parsed = $rawClean | ConvertFrom-Json -NoEnumerate
            if (-not (Test-AitLibJsonObject $parsed)) {
                $corrupt = $true
                $corruptReason = "top-level value must be a JSON object"
                LogDetail "$mcpConfig is not a JSON object"
            } else {
                # Validate mcpServers BEFORE ConvertPSObjectToHashtable, which maps $null -> @{}.
                $mcpProp = $parsed.PSObject.Properties["mcpServers"]
                if ($null -ne $mcpProp -and -not (Test-AitLibJsonObject $mcpProp.Value)) {
                    $corrupt = $true
                    $corruptReason = "mcpServers field must be a JSON object"
                    LogDetail "$mcpConfig has non-object mcpServers"
                } else {
                    $config = ConvertPSObjectToHashtable $parsed
                    $existingNorm = Normalize-JsonForComparison $config -Depth 10
                }
            }
        } catch {
            $corrupt = $true
            $corruptReason = $_.Exception.Message
            LogDetail "$mcpConfig could not be parsed: $corruptReason"
        }
    }

    if ($corrupt -and -not $Force) {
        if ($DryRun) {
            Log "[DRY RUN] $mcpConfig`: merge Antigravity MCP servers"
            Write-AitWarn "antigravity mcp" "[DRY RUN] mcp_config.json is corrupt -- -Force required to overwrite"
            return [PSCustomObject]@{ Status = "dry-run"; Changed = $false }
        }
        Write-AitError "antigravity mcp" "config corrupt" "$mcpConfig is not valid JSON ($corruptReason) -- fix it or re-run with -Force"
        return [PSCustomObject]@{ Status = "failed"; Changed = $false }
    }

    $beforeKeys = if (-not $corrupt) { @($config.Keys) } else { @() }
    $managedSet = @("chrome-devtools-mcp", "chrome-devtools", "vercel", "webflow")
    $beforeUnmanagedServers = @()
    if (-not $corrupt -and $config.ContainsKey("mcpServers") -and $config["mcpServers"] -is [System.Collections.IDictionary]) {
        $beforeUnmanagedServers = @($config["mcpServers"].Keys | Where-Object { $_ -notin $managedSet })
    }

    if ($corrupt -and $Force) {
        $config = @{}
    }
    if (-not $config.ContainsKey("mcpServers") -or $config["mcpServers"] -isnot [System.Collections.IDictionary]) {
        $config["mcpServers"] = @{}
    }

    $beforeServers = @{}
    foreach ($s in $managedSet) {
        if ($config["mcpServers"].ContainsKey($s)) {
            $beforeServers[$s] = Normalize-JsonForComparison $config["mcpServers"][$s] -Depth 5 -Compress
        } else {
            $beforeServers[$s] = $null
        }
    }

    $extractExtra = {
        param($rawArgs)
        $extras = New-Object System.Collections.Generic.List[string]
        if ($null -eq $rawArgs -or $rawArgs -is [string] -or $rawArgs -is [System.Collections.IDictionary]) {
            return ,@()
        }
        foreach ($a in @($rawArgs)) {
            if ($a -isnot [string] -or $a.Length -eq 0) { continue }
            $low = $a.ToLowerInvariant()
            if ($low -eq "/c" -or $low -eq "npx" -or $a -ceq "-y" -or $a -ceq "--yes" -or $a -ceq "--" -or $a -ceq "--isolated") { continue }
            if ($a -cmatch '^chrome-devtools-mcp(?:@.*)?$') { continue }
            if ($requiredChromeArgs -ccontains $a) { continue }
            if (-not $extras.Contains($a)) { [void]$extras.Add($a) }
        }
        return ,@($extras.ToArray())
    }

    $pluginSkipped = @()
    $changes = @()

    # 1. chrome-devtools-mcp (plus legacy chrome-devtools migration/dedup)
    if ($pluginMcpOwners.ContainsKey("chrome-devtools-mcp")) {
        $pluginSkipped += [PSCustomObject]@{ Server = "chrome-devtools-mcp"; Plugin = $pluginMcpOwners["chrome-devtools-mcp"] }
    } else {
        $existingPrimary = if ($config["mcpServers"].ContainsKey("chrome-devtools-mcp") -and $config["mcpServers"]["chrome-devtools-mcp"] -is [System.Collections.IDictionary]) { $config["mcpServers"]["chrome-devtools-mcp"] } else { $null }
        $existingLegacy = if ($config["mcpServers"].ContainsKey("chrome-devtools") -and $config["mcpServers"]["chrome-devtools"] -is [System.Collections.IDictionary]) { $config["mcpServers"]["chrome-devtools"] } else { $null }

        $finalEntry = @{}
        if ($null -ne $existingLegacy) {
            foreach ($k in $existingLegacy.Keys) {
                if ($k -cne "command" -and $k -cne "args") { $finalEntry[$k] = $existingLegacy[$k] }
            }
        }
        if ($null -ne $existingPrimary) {
            foreach ($k in $existingPrimary.Keys) {
                if ($k -cne "command" -and $k -cne "args") { $finalEntry[$k] = $existingPrimary[$k] }
            }
        }

        $finalArgs = New-Object System.Collections.Generic.List[string]
        foreach ($a in $requiredChromeArgs) {
            if (-not $finalArgs.Contains($a)) { [void]$finalArgs.Add($a) }
        }
        foreach ($a in @($profileExtraArgs)) {
            if ($a -and -not $finalArgs.Contains($a)) { [void]$finalArgs.Add($a) }
        }
        if ($null -ne $existingPrimary -and $existingPrimary.ContainsKey("args")) {
            foreach ($a in (& $extractExtra $existingPrimary["args"])) {
                if (-not $finalArgs.Contains($a)) { [void]$finalArgs.Add($a) }
            }
        }
        if ($null -ne $existingLegacy -and $existingLegacy.ContainsKey("args")) {
            foreach ($a in (& $extractExtra $existingLegacy["args"])) {
                if (-not $finalArgs.Contains($a)) { [void]$finalArgs.Add($a) }
            }
        }

        $finalEntry["command"] = "cmd"
        $finalEntry["args"] = @($finalArgs.ToArray())
        $config["mcpServers"]["chrome-devtools-mcp"] = $finalEntry

        if ($config["mcpServers"].ContainsKey("chrome-devtools")) {
            $config["mcpServers"].Remove("chrome-devtools")
            $changes += "chrome-devtools: migrated to chrome-devtools-mcp and removed"
        }
    }

    # 2. Remote HTTP servers: vercel & webflow
    $remoteSpecs = @(
        @{ Name = "vercel";  Url = $script:McpUrlVercel },
        @{ Name = "webflow"; Url = $script:McpUrlWebflow }
    )
    foreach ($spec in $remoteSpecs) {
        $srvName = $spec.Name
        $canonUrl = $spec.Url
        if ($pluginMcpOwners.ContainsKey($srvName)) {
            $pluginSkipped += [PSCustomObject]@{ Server = $srvName; Plugin = $pluginMcpOwners[$srvName] }
            continue
        }
        if (-not $config["mcpServers"].ContainsKey($srvName) -or $config["mcpServers"][$srvName] -isnot [System.Collections.IDictionary]) {
            $config["mcpServers"][$srvName] = @{
                serverUrl = $canonUrl
                disabled  = $true
            }
        } else {
            $next = @{}
            foreach ($k in $config["mcpServers"][$srvName].Keys) {
                $next[$k] = $config["mcpServers"][$srvName][$k]
            }
            $hasCanonServerUrl = ($next.ContainsKey("serverUrl") -and $next["serverUrl"] -ceq $canonUrl)
            $hasCanonUrlAlias = (-not $next.ContainsKey("serverUrl") -and $next.ContainsKey("url") -and $next["url"] -ceq $canonUrl)
            if (-not $hasCanonServerUrl -and -not $hasCanonUrlAlias) {
                $next["serverUrl"] = $canonUrl
                if ($next.ContainsKey("url")) { $next.Remove("url") }
            }
            $config["mcpServers"][$srvName] = $next
        }
    }

    foreach ($ps in $pluginSkipped) {
        Log "Antigravity MCP: skipping $($ps.Server) -- provided by enabled plugin '$($ps.Plugin)'"
        Write-Summary "DETAIL" "antigravity mcp" "$($ps.Server): owned by plugin $($ps.Plugin)"
    }

    # Clobber detection: top-level keys + unmanaged mcpServers entries
    $lostTop = @($beforeKeys | Where-Object { -not $config.ContainsKey($_) })
    $lostServers = @($beforeUnmanagedServers | Where-Object { -not $config["mcpServers"].ContainsKey($_) } | ForEach-Object { "mcpServers.$_" })
    $lostKeys = @($lostTop) + @($lostServers)

    if ($DryRun) {
        Log "[DRY RUN] $mcpConfig`: merge Antigravity MCP servers"
        Log "  Managed fields: mcpServers.chrome-devtools-mcp, mcpServers.vercel, mcpServers.webflow"
        if ($lostKeys.Count -gt 0) {
            Write-AitWarn "antigravity mcp" "[DRY RUN] would lose non-managed fields: $($lostKeys -join ', ')"
        }
        Log "[DRY RUN] Would reconcile Antigravity MCP config at $mcpConfig"
        return [PSCustomObject]@{ Status = "dry-run"; Changed = $false }
    }

    if ($lostKeys.Count -gt 0 -and -not $Force) {
        Write-AitError "antigravity mcp" "merge would lose fields" "would drop: $($lostKeys -join ', ') -- re-run with -Force to proceed"
        return [PSCustomObject]@{ Status = "failed"; Changed = $false }
    }

    if ($corrupt) { Write-AitWarn "antigravity mcp" "overwrote corrupt $mcpConfig (-Force)" }
    if ($lostKeys.Count -gt 0) { Write-AitWarn "antigravity mcp" "dropped fields under -Force: $($lostKeys -join ', ')" }

    $afterNorm = Normalize-JsonForComparison $config -Depth 10
    if ($existed -and -not $corrupt -and $lostKeys.Count -eq 0 -and $afterNorm -ceq $existingNorm) {
        LogOk "Antigravity MCP config already up to date"
        Write-Summary "OK" "antigravity mcp" "verified"
        return [PSCustomObject]@{ Status = "verified"; Changed = $false }
    }

    if (-not (Test-Path -LiteralPath $GeminiConfigDir -PathType Container)) {
        try {
            New-Item -ItemType Directory -Path $GeminiConfigDir -Force | Out-Null
        } catch {
            Write-AitError "antigravity mcp" "cannot create $GeminiConfigDir" $_.Exception.Message
            return [PSCustomObject]@{ Status = "failed"; Changed = $false }
        }
    }

    if ($existed) {
        Backup-File -FilePath $mcpConfig
    }

    $afterJson = (($config | ConvertTo-Json -Depth 10) -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    $resolvedPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($mcpConfig)
    try {
        [System.IO.File]::WriteAllText($resolvedPath, $afterJson, [System.Text.UTF8Encoding]::new($false))
    } catch {
        Write-AitError "antigravity mcp" "could not write $mcpConfig" $_.Exception.Message
        return [PSCustomObject]@{ Status = "failed"; Changed = $false }
    }

    # Post-write validation
    try {
        $vContent = [System.IO.File]::ReadAllText($resolvedPath, [System.Text.UTF8Encoding]::new($false))
        if (-not $vContent.Trim()) { throw "written file is empty" }
        $vParsed = $vContent | ConvertFrom-Json
        if (-not (Test-AitLibJsonObject $vParsed) -or -not ($vParsed.PSObject.Properties.Name -contains "mcpServers") -or -not (Test-AitLibJsonObject $vParsed.mcpServers)) {
            throw "$mcpConfig has no 'mcpServers' object"
        }
    } catch {
        Write-AitError "antigravity mcp" "post-write validation failed" "$mcpConfig is not valid JSON after the write: $($_.Exception.Message)"
        return [PSCustomObject]@{ Status = "failed"; Changed = $false }
    }

    foreach ($s in @("chrome-devtools-mcp", "vercel", "webflow")) {
        if ($pluginMcpOwners.ContainsKey($s)) { continue }
        $newVal = Normalize-JsonForComparison $config["mcpServers"][$s] -Depth 5 -Compress
        if ($beforeServers[$s] -cne $newVal) {
            $oldDisplay = if ($beforeServers[$s]) { $beforeServers[$s] } else { "(unset)" }
            $changes += "${s}: $oldDisplay -> $newVal"
        }
    }

    if ($changes.Count -gt 0) {
        Emit-MergeDetails -Changes $changes -ToolName "antigravity mcp"
    }

    if ($existed) {
        LogOk "Antigravity MCP config updated at $mcpConfig"
        Write-Summary "OK" "antigravity mcp" "updated"
        return [PSCustomObject]@{ Status = "updated"; Changed = $true }
    } else {
        LogOk "Antigravity MCP config created at $mcpConfig"
        Write-Summary "OK" "antigravity mcp" "created"
        return [PSCustomObject]@{ Status = "created"; Changed = $true }
    }
}

# ---------------------------------------------------------------------------
# Cross-harness fan-out & Antigravity native rule / instructions helpers
# (Me7bd-013: ~/.agents/skills/ applicability, Antigravity native always_on
# rule conversion + byte-cap validators, shared rendered user instructions)
# Parity: agents_skills_applicable, antigravity_rule_from_md,
# antigravity_rule_is_fanout, antigravity_rule_check_bytes,
# antigravity_rules_check_budget, render_user_instructions in aitools-lib.sh.
# ---------------------------------------------------------------------------

function Test-AgentsSkillsApplicable {
    # Returns $true if ANY ~/.agents/skills/ consumer directory exists:
    # Get-AntigravityConfigDir (~/.gemini/config), ~/.cursor, GROK_HOME (~/.grok),
    # CODEX_HOME (~/.codex), OPENCODE_CONFIG_DIR (~/.config/opencode), or
    # ~/.agents itself. Strictly filesystem directory checks (NO PATH probes) so
    # isolated-HOME tests remain hermetic.
    $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $agyDir = Get-AntigravityConfigDir
    $grokDir = if ($env:GROK_HOME) { $env:GROK_HOME } else { Join-Path $homeDir ".grok" }
    $codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $homeDir ".codex" }
    $opencodeDir = Get-OpencodeConfigDir
    $dirs = @(
        $agyDir,
        (Join-Path $homeDir ".cursor"),
        $grokDir,
        $codexDir,
        $opencodeDir,
        (Join-Path $homeDir ".agents")
    )
    foreach ($d in $dirs) {
        if ($d -and (Test-Path -LiteralPath $d -PathType Container)) {
            return $true
        }
    }
    return $false
}

$script:AntigravityFanoutMarker = "<!-- aitools-fanout: generated by setup-user-antigravity from ~/.aitools/rules/"
$script:AntigravityRuleMaxBytes = 24000
$script:AntigravityRulesBudgetWarnBytes = 60000

function ConvertTo-AntigravityRule {
    # Convert a ~/.aitools/rules/<name>.md text for Antigravity native
    # ~/.gemini/config/rules/<name>.md: strip UTF-8 BOM, normalize CRLF -> LF,
    # strip any existing leading YAML frontmatter, prepend
    # "---`ntrigger: always_on`n---`n", and insert the fan-out marker line when
    # -Name is non-empty. Parity: antigravity_rule_from_md in aitools-lib.sh.
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [string]$Name = ""
    )
    $mark = if ($Name) { "$($script:AntigravityFanoutMarker)$Name; edit that rule, not this file -->`n" } else { "" }
    $t = $Text
    if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
    $t = $t -replace "`r`n", "`n"
    $m = [regex]::Match($t, '\A---[ \t]*\n(?:(.*?)\n)?---[ \t]*(?:\n|\z)(.*)\z', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if ($m.Success) {
        $t = $m.Groups[2].Value
    }
    return "---`ntrigger: always_on`n---`n" + $mark + $t
}

function Test-AntigravityFanoutRule {
    # True when rule text (or file at -Path) was created by setup-user-antigravity
    # fan-out: the line immediately after the FIRST closing "---" starts with
    # $script:AntigravityFanoutMarker. Parity: antigravity_rule_is_fanout.
    [CmdletBinding(DefaultParameterSetName = "ByText")]
    param(
        [Parameter(ParameterSetName = "ByText", Position = 0, Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(ParameterSetName = "ByPath", Mandatory)][string]$Path
    )
    if ($PSCmdlet.ParameterSetName -eq "ByPath") {
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
        $t = [System.IO.File]::ReadAllText($resolved, [System.Text.UTF8Encoding]::new($false))
    } else {
        $t = $Text
    }
    if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
    $t = $t -replace "`r`n", "`n"
    $pattern = '\A---[ \t]*\n(?:(?!---[ \t]*\n)[^\n]*\n)*---[ \t]*\n' + [regex]::Escape($script:AntigravityFanoutMarker)
    return [regex]::IsMatch($t, $pattern)
}

function Test-AntigravityRuleBytes {
    # Validate UTF-8 byte size of a converted Antigravity rule text or file
    # against the hard per-file limit (< 24,000 bytes).
    # Returns [pscustomobject]@{ Ok; Bytes; Reason }.
    # Parity: antigravity_rule_check_bytes in aitools-lib.sh.
    [CmdletBinding(DefaultParameterSetName = "ByText")]
    param(
        [Parameter(ParameterSetName = "ByText", Position = 0, Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(ParameterSetName = "ByPath", Mandatory)][string]$Path
    )
    $bytes = 0
    if ($PSCmdlet.ParameterSetName -eq "ByPath") {
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
        $bytes = ([System.IO.File]::ReadAllBytes($resolved)).Length
    } else {
        $bytes = [System.Text.Encoding]::UTF8.GetByteCount($Text)
    }
    if ($bytes -le 0) {
        return [pscustomobject]@{ Ok = $false; Bytes = $bytes; Reason = "rule is empty (0 bytes)" }
    }
    if ($bytes -ge $script:AntigravityRuleMaxBytes) {
        return [pscustomobject]@{
            Ok     = $false
            Bytes  = $bytes
            Reason = "exceeds Antigravity 24,000-byte per-file rule cap ($bytes bytes >= $($script:AntigravityRuleMaxBytes))"
        }
    }
    return [pscustomobject]@{ Ok = $true; Bytes = $bytes; Reason = "" }
}

function Test-AntigravityRulesBudget {
    # Check aggregate Antigravity rules byte count against the 60,000-byte
    # advisory threshold (~15k tokens of 20k defaultRulesBudget).
    # Returns [pscustomobject]@{ Exceeded; TotalBytes; Threshold; Message }.
    # Parity: antigravity_rules_check_budget in aitools-lib.sh.
    param([Parameter(Mandatory)][int]$TotalBytes)
    $threshold = $script:AntigravityRulesBudgetWarnBytes
    if ($TotalBytes -gt $threshold) {
        return [pscustomobject]@{
            Exceeded   = $true
            TotalBytes = $TotalBytes
            Threshold  = $threshold
            Message    = "aggregate Antigravity rules size ($TotalBytes bytes) exceeds 60,000-byte advisory threshold"
        }
    }
    return [pscustomobject]@{
        Exceeded   = $false
        TotalBytes = $TotalBytes
        Threshold  = $threshold
        Message    = ""
    }
}

function Get-RenderedUserInstructions {
    # Renders a user instructions template (dotprofile claude\CLAUDE.md or
    # shared\claude-shared.md) in a single pass with literal placeholder
    # replacement and appends the ## Machine-Specific footer matching
    # setup-user-claude.ps1 byte-for-byte. Throws on unreadable or empty template.
    # Parity: render_user_instructions in scripts/aitools-lib.sh.
    param(
        [Parameter(Mandatory)][string]$TemplatePath,
        [string]$ProfileName = "",
        [string]$ProfileCompany = "",
        [string]$IdentityGitName = "",
        [string]$IdentityGitEmail = "",
        [string]$UserRepoPath = "",
        [string]$MachineHost = "",
        [string]$MachineAlias = "",
        [string]$OsInfo = ""
    )
    $sharedContent = Get-Content -LiteralPath $TemplatePath -Raw -ErrorAction Stop
    if (-not $sharedContent) {
        throw "$TemplatePath is empty"
    }
    $userRepoDisplay = ""
    if ($UserRepoPath) {
        $userRepoDisplay = $UserRepoPath
        $up = $env:USERPROFILE
        if ($up -and ($userRepoDisplay -eq $up -or $userRepoDisplay.StartsWith($up + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase))) {
            $userRepoDisplay = '%USERPROFILE%' + $userRepoDisplay.Substring($up.Length)
        }
    }
    $placeholders = @{
        "PROFILE_NAME"       = $ProfileName
        "PROFILE_COMPANY"    = $ProfileCompany
        "IDENTITY_GIT_NAME"  = $IdentityGitName
        "IDENTITY_GIT_EMAIL" = $IdentityGitEmail
        "USER_REPO_PATH"     = $userRepoDisplay
    }
    $sharedContent = [regex]::Replace($sharedContent,
        '\{\{(PROFILE_NAME|PROFILE_COMPANY|IDENTITY_GIT_NAME|IDENTITY_GIT_EMAIL|USER_REPO_PATH)\}\}',
        [System.Text.RegularExpressions.MatchEvaluator]{
            param($m)
            $v = [string]$placeholders[$m.Groups[1].Value]
            if ($v) { $v } else { $m.Value }
        })
    if (-not $OsInfo) {
        try {
            $OsInfo = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption
        } catch {
            LogDetail "footer OS: Get-CimInstance Win32_OperatingSystem failed ($_) -- using 'Windows'"
            $OsInfo = ""
        }
    }
    if (-not $OsInfo) { $OsInfo = "Windows" }
    if (-not $MachineHost) { $MachineHost = "unknown" }
    $profileShown = if ($MachineAlias) { $MachineAlias } else { "unresolved" }
    return @"
$sharedContent

## Machine-Specific

- Machine: $OsInfo ($MachineHost; profile $profileShown)
- Shell: PowerShell and Git Bash (Claude Code on Windows: a PowerShell tool, and a Bash tool that runs Git Bash)
"@
}
