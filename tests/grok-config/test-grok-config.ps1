# test-grok-config.ps1 -- tests for the Grok Build config.toml merge in
# scripts/aitools-lib.ps1: Get-GrokConfigMerge (profile.json grok.config leaves +
# the current config.toml -> line protocol + merged text) and
# Invoke-GrokConfigMerge (backup, atomic write, validation by re-render, restore
# on failure). The Windows harness of this suite;
# tests/grok-config/test-grok-config.sh is the macOS/Linux harness of the same
# cases for grok_config_render / grok_config_merge in aitools-lib.sh.
#
# Golden cases: every directory under tests/grok-config/fixtures/ holds
# profile.json, an optional config.toml (absent = no target file), expected.out
# (the protocol, byte for byte, lines joined with LF) and an optional
# expected.toml (the merged text, byte for byte; absent = no merged text). Both
# harnesses compare with the same files, so both languages give the same bytes.
# Wrapper cases run Invoke-GrokConfigMerge with HOME, USERPROFILE and GROK_HOME
# under the test's temp dir: apply twice, missing target, dry run, a corrupt
# target, a validation failure (AITOOLS_TEST_GROK_RENDER_BROKEN=1 or crash,
# honoured only in tests) and a symlinked target (SKIP when this account cannot
# create symlinks: Windows needs Developer Mode or admin rights).
#
# Safe to re-run: every case works in a temp dir (removed on exit); the real
# HOME and ~/.grok are never read or written.
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"): this
# harness runs the PowerShell library with native pwsh on Windows only.
# Exit 1 if any check fails.
#
# Usage: pwsh -NoProfile -File tests/grok-config/test-grok-config.ps1 [-Help]

param([switch]$Help)
if ($Help) { Get-Content $PSCommandPath -TotalCount 28 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/grok-config/test-grok-config.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$Fix = Join-Path $root "tests/grok-config/fixtures"
$tmpRoot = New-TestTempRoot "grok-config"
$Utf8 = [Text.UTF8Encoding]::new($false)

# The library runs in this process; its log and run summary go under the temp dir
Set-TestEnvVar "AITOOLS_LOG_DIR" (Join-Path $tmpRoot "logs")
Set-TestEnvVar "AITOOLS_SUMMARY_FILE" (Join-Path $tmpRoot "summary")
Set-TestEnvVar "AITOOLS_TEST_GROK_RENDER_BROKEN" $null
. (Join-Path $root "scripts/aitools-lib.ps1")
Initialize-Logging "test-grok-config"

$script:pass = 0; $script:fail = 0; $script:skip = 0
$script:C = $null; $script:R = $null; $script:Thrown = $null; $script:Errs = @()

# --- helpers --------------------------------------------------------------------
# PowerShell names are case-insensitive: $C and $R are never reused in lower case.
function Exists([string]$Path) { Test-Path -LiteralPath $Path }
function MkDirs([string[]]$Paths) { foreach ($p in $Paths) { New-Item -ItemType Directory -Path $p -Force | Out-Null } }
function Bytes([string]$Path) { if ([IO.File]::Exists($Path)) { [IO.File]::ReadAllBytes($Path) } else { $null } }
function B64($Bytes) { if ($null -eq $Bytes) { "<none>" } else { [Convert]::ToBase64String([byte[]]$Bytes) } }
function SameFile([string]$A, [string]$B) { (Exists $A) -and (Exists $B) -and ((B64 (Bytes $A)) -ceq (B64 (Bytes $B))) }
function TextIsFile($Text, [string]$Path) {  # TEXT encoded UTF-8 (no BOM added) equals the file's bytes
    if ($null -eq $Text) { return $false }
    (B64 $Utf8.GetBytes([string]$Text)) -ceq (B64 (Bytes $Path))
}
function Protocol($Result) {  # the protocol text: the lines joined with LF, a final LF
    if ($null -eq $Result) { return $null }
    ((@($Result.Lines) -join "`n") + "`n")
}
function Names([string]$Dir) {  # the entries of DIR, sorted ordinally
    if (-not [IO.Directory]::Exists($Dir)) { return @() }
    [string[]]$n = @([IO.Directory]::GetFileSystemEntries($Dir) | ForEach-Object { [IO.Path]::GetFileName($_) })
    [Array]::Sort($n, [StringComparer]::Ordinal)
    return $n
}
function Baks([string]$Dir) { @(Names $Dir | Where-Object { $_ -cmatch '^config\.toml\.bak\.' }).Count }
function Others([string]$Dir) { @(Names $Dir | Where-Object { $_ -cnotmatch '^config\.toml$' -and $_ -cnotmatch '^config\.toml\.bak\.' }).Count }
function IsLink([string]$Path) { $null -ne [IO.FileInfo]::new($Path).LinkTarget }

# Check NAME { condition }: the condition must give exactly one [bool]; an
# exception or any other output is a FAIL. On FAIL the case's protocol is shown.
function Check([string]$Name, [scriptblock]$Cond) {
    $why = ""
    try {
        $res = @(& $Cond)
        $ok = ($res.Count -eq 1 -and $res[0] -is [bool] -and $res[0])
        if ($res.Count -ne 1 -or $res[0] -isnot [bool]) { $why = "condition gave $($res.Count) value(s): $($res -join ', ')" }
    } catch {
        $ok = $false; $why = "condition threw: $($_.Exception.Message)"
    }
    if ($ok) { Write-Output "PASS $Name"; $script:pass++; return }
    Write-Output "FAIL $Name"; $script:fail++
    if ($why) { Write-Output "      | $why" }
    if ($script:Thrown) { Write-Output "      | exception: $($script:Thrown)" }
    if ($script:R) {
        foreach ($l in @($script:R.Lines)) { Write-Output "      | $l" }
        Write-Output "      | Status=$($script:R.Status) Reason=$($script:R.Reason)"
    }
}
function Skip([string]$Text) { Write-Output "SKIP $Text"; $script:skip++ }

# Setup-Case NAME: a fresh case dir; HOME, USERPROFILE and GROK_HOME under it
function Setup-Case([string]$Name) {
    $script:C = Join-Path $tmpRoot $Name
    MkDirs @((Join-Path $script:C "home"))
    Set-TestEnvVar "HOME" (Join-Path $script:C "home")
    Set-TestEnvVar "USERPROFILE" (Join-Path $script:C "home")
    Set-TestEnvVar "GROK_HOME" (Join-Path $script:C "grok")
    Set-TestEnvVar "AITOOLS_TEST_GROK_RENDER_BROKEN" $null
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
}

# Render PROFILE TARGET / Merge PROFILE TARGET [-DryRun] [-Hook VALUE]: one
# library call; its one result object in $R, an exception in $Thrown, records
# written to the error stream in $Errs (an error the function catches itself
# is not one: -ErrorVariable would list it, so the stream is captured instead)
function Save-Call([object[]]$Items) {
    $script:Errs = @($Items | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
    $objs = @($Items | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
    if ($objs.Count -eq 1) { $script:R = $objs[0] } else { $script:Thrown = "returned $($objs.Count) objects" }
}
function Render([string]$ProfilePath, [string]$TargetPath) {
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Get-GrokConfigMerge -ProfilePath $ProfilePath -TargetPath $TargetPath 2>&1) }
    catch { $script:Thrown = $_.Exception.Message }
}
function Merge([string]$ProfilePath, [string]$TargetPath, [switch]$DryRun, [string]$Hook) {
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    Set-TestEnvVar "AITOOLS_TEST_GROK_RENDER_BROKEN" $(if ($Hook) { $Hook } else { $null })
    try { Save-Call @(Invoke-GrokConfigMerge -ProfilePath $ProfilePath -TargetPath $TargetPath -DryRun:$DryRun 2>&1) }
    catch { $script:Thrown = $_.Exception.Message }
    Set-TestEnvVar "AITOOLS_TEST_GROK_RENDER_BROKEN" $null
}
function IsClean { ($null -eq $script:Thrown) -and ($script:Errs.Count -eq 0) -and ($null -ne $script:R) }
function St { if ($script:R) { [string]$script:R.Status } else { "<no result>" } }
function Rs { if ($script:R) { [string]$script:R.Reason } else { "<no result>" } }

# Script cases run setup-user-cursor.ps1 in a child pwsh. Stubs: .cmd on
# Windows (native pwsh does not run an extensionless bash stub), a chmod'd
# shell stub on macOS and Linux. AITOOLS_PROFILE_PS1 points at the real
# resolver so a scratch copy of the script, used only by the macOS runner,
# still finds it.
$script:CursorScript = if ($env:AITOOLS_TEST_CURSOR_PS1) { $env:AITOOLS_TEST_CURSOR_PS1 } else { Join-Path $root "scripts/setup-user-cursor.ps1" }
$script:RetiredStep3 = 'Step 3: ~/.cursor/cli-config.json is no longer managed (Grok Build reads ~/.grok/config.toml) -- left unchanged'

function Write-CursorStub([string]$Dir) {
    MkDirs @($Dir)
    if ($IsWindows) {
        [IO.File]::WriteAllText((Join-Path $Dir "rg.cmd"), "@echo ripgrep 14.1.0`r`n", $Utf8)
        [IO.File]::WriteAllText((Join-Path $Dir "agent.cmd"), "@echo 2026.05.21-stub`r`n", $Utf8)
    } else {
        [IO.File]::WriteAllText((Join-Path $Dir "rg"), "#!/bin/sh`necho ripgrep 14.1.0`n", $Utf8)
        [IO.File]::WriteAllText((Join-Path $Dir "agent"), "#!/bin/sh`necho 2026.05.21-stub`n", $Utf8)
        & chmod a+x (Join-Path $Dir "rg") (Join-Path $Dir "agent")
    }
}
function Script-Home([string]$Name) {
    Setup-Case "script-$Name"
    Write-CursorStub (Join-Path $script:C "bin")
    MkDirs @(
        (Join-Path $script:C "home/.aitools"),
        (Join-Path $script:C "dp"),
        (Join-Path $script:C "grok"),
        (Join-Path $script:C "home/.cursor"),
        (Join-Path $script:C "logs")
    )
    [IO.File]::WriteAllText((Join-Path $script:C "summary"), "")
    $script:ScriptRc = $null
}
function Use-Fixture([string]$Name) {
    $dp = Join-Path $script:C "dp"
    Copy-Item -LiteralPath (Join-Path $Fix "$Name/profile.json") -Destination (Join-Path $dp "profile.json")
    $escaped = $dp.Replace('\', '\\').Replace('"', '\"')
    $json = '{"userRepoPath":"' + $escaped + '","machineAlias":"m1"}' + "`n"
    [IO.File]::WriteAllText((Join-Path $script:C "home/.aitools/config.json"), $json, $Utf8)
}
function Clear-Summary { [IO.File]::WriteAllText((Join-Path $script:C "summary"), "") }
function Row-Has([string]$Row) {
    $sum = Join-Path $script:C "summary"
    if (-not (Exists $sum)) { return $false }
    $lines = @(([IO.File]::ReadAllText($sum) -replace "`r", "") -split "`n" | Where-Object { $_ -ne "" })
    return [bool]($lines -ccontains $Row)
}
function Log-Has([string]$Text) {
    $log = Join-Path $script:C "logs/deploy.log"
    if (-not (Exists $log)) { return $false }
    $t = [regex]::Replace(([IO.File]::ReadAllText($log) -replace "`r", ""), "\e\[[0-9;]*m", "")
    return $t.Contains($Text)
}
function No-CliBak {
    $dir = Join-Path $script:C "home/.cursor"
    $names = @([IO.Directory]::GetFileSystemEntries($dir) | ForEach-Object { [IO.Path]::GetFileName($_) })
    return -not [bool]@($names | Where-Object { $_.Contains("cli-config.json.bak.") })
}
function Plant-CliConfig {
    $p = Join-Path $script:C "home/.cursor/cli-config.json"
    [IO.File]::WriteAllText($p, '{"version":1,"kept":true}' + "`n", $Utf8)
    Copy-Item -LiteralPath $p -Destination (Join-Path $script:C "cli-before")
    [IO.File]::SetLastWriteTimeUtc($p, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    $script:CliMtime = [IO.File]::GetLastWriteTimeUtc($p)
}
function Run-Setup([string]$Mode) {
    $caseHome = Join-Path $script:C "home"
    $envs = @{
        HOME = $caseHome
        USERPROFILE = $caseHome
        PATH = ((Join-Path $script:C "bin") + [IO.Path]::PathSeparator + [Environment]::GetEnvironmentVariable("PATH"))
        AITOOLS_LOG_DIR = (Join-Path $script:C "logs")
        AITOOLS_SUMMARY_FILE = (Join-Path $script:C "summary")
        AITOOLS_USER_REPO_PATH = $null
        AITOOLS_FORCE = $null
        AITOOLS_DRY_RUN = $null
        GROK_HOME = $null
        AITOOLS_PROFILE_PS1 = $(if ($env:AITOOLS_TEST_PROFILE_PS1) { $env:AITOOLS_TEST_PROFILE_PS1 } else { Join-Path $root "scripts/aitools-profile.ps1" })
    }
    if ($Mode -eq "grok" -or $Mode -eq "dry") { $envs["GROK_HOME"] = (Join-Path $script:C "grok") }
    if ($Mode -eq "dry") { $envs["AITOOLS_DRY_RUN"] = "1" }
    $pwshExe = (Get-Command pwsh -ErrorAction Stop).Source
    $script:ScriptRc = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-NonInteractive", "-File", $script:CursorScript) -Environment $envs -OutFile (Join-Path $script:C "out")
}
try {
    # --- golden cases: Get-GrokConfigMerge on every fixture -----------------------
    $cases = @(Names $Fix)
    Check "fixtures: found (30 or more)" { $cases.Count -ge 30 }
    foreach ($name in $cases) {
        Setup-Case "render-$name"
        $FD = Join-Path $Fix $name
        $target = Join-Path $C "config.toml"
        if (Exists (Join-Path $FD "config.toml")) { Copy-Item -LiteralPath (Join-Path $FD "config.toml") -Destination $target }
        Render (Join-Path $FD "profile.json") $target
        Check "${name}: no exception, no error record" { IsClean }
        Check "${name}: protocol equals expected.out" { TextIsFile (Protocol $R) (Join-Path $FD "expected.out") }
        if (Exists (Join-Path $FD "expected.toml")) {
            Check "${name}: merged text equals expected.toml" { TextIsFile $R.Content (Join-Path $FD "expected.toml") }
        } else {
            Check "${name}: no merged text" { ($null -ne $R) -and ($null -eq $R.Content) }
        }
        if (Exists (Join-Path $FD "config.toml")) {
            Check "${name}: target untouched by the renderer" { SameFile $target (Join-Path $FD "config.toml") }
        } else {
            Check "${name}: no target created by the renderer" { -not (Exists $target) }
        }
    }

    # Every expected.toml is a fixed point: rendering it again reports unchanged
    foreach ($name in $cases) {
        $FD = Join-Path $Fix $name
        if (-not (Exists (Join-Path $FD "expected.toml"))) { continue }
        Setup-Case "fixed-$name"
        $target = Join-Path $C "config.toml"
        Copy-Item -LiteralPath (Join-Path $FD "expected.toml") -Destination $target
        Render (Join-Path $FD "profile.json") $target
        # WARN lines (unsupported leaves) repeat on every render; nothing else may
        Check "${name}: expected.toml renders unchanged" {
            (IsClean) -and ((@($R.Lines | Where-Object { -not $_.StartsWith("WARN: ", [StringComparison]::Ordinal) }) -join "`n") -ceq "STATUS: unchanged") -and ($null -eq $R.Content)
        }
    }

    # --- wrapper: apply twice on an existing target -----------------------------
    Setup-Case twice
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $T
    Merge "$Fix/f02/profile.json" $T
    Check "twice: first run clean, status updated" { (IsClean) -and ((St) -ceq "updated") }
    Check "twice: target equals f02 expected.toml" { SameFile $T "$Fix/f02/expected.toml" }
    Check "twice: one backup, holding the old bytes" {
        $b = @(Names $G | Where-Object { $_ -cmatch '^config\.toml\.bak\.' })
        ($b.Count -eq 1) -and (SameFile (Join-Path $G $b[0]) "$Fix/f02/config.toml")
    }
    Check "twice: the result lines are the protocol" { TextIsFile (Protocol $R) "$Fix/f02/expected.out" }
    Check "twice: no temp file left in the target dir" { (Others $G) -eq 0 }
    [IO.File]::SetLastWriteTimeUtc($T, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    $m1 = [IO.File]::GetLastWriteTimeUtc($T)
    Merge "$Fix/f02/profile.json" $T
    Check "twice: second run status unchanged" { (St) -ceq "unchanged" }
    Check "twice: second run leaves bytes and mtime" { (SameFile $T "$Fix/f02/expected.toml") -and ([IO.File]::GetLastWriteTimeUtc($T) -eq $m1) }
    Check "twice: second run made no backup" { (Baks $G) -eq 1 }

    # --- wrapper: missing target (and missing GROK_HOME dir) ---------------------
    Setup-Case created
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    Merge "$Fix/f01/profile.json" $T
    Check "created: status created, file equals f01 expected.toml" { ((St) -ceq "created") -and (SameFile $T "$Fix/f01/expected.toml") }
    Check "created: no backup" { (Baks $G) -eq 0 }
    Merge "$Fix/f01/profile.json" $T
    Check "created: second run unchanged, still no backup" { ((St) -ceq "unchanged") -and ((Baks $G) -eq 0) }

    # --- wrapper: dry run writes nothing -----------------------------------------
    Setup-Case dry
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $T
    Merge "$Fix/f02/profile.json" $T -DryRun
    Check "dry: status updated, protocol set" { ((St) -ceq "updated") -and (@($R.Lines) -ccontains "STATUS: updated") }
    Check "dry: target byte-identical, no backup, no other file" { (SameFile $T "$Fix/f02/config.toml") -and ((@(Names $G) -join ",") -ceq "config.toml") }
    Setup-Case drycreate
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    Merge "$Fix/f01/profile.json" $T -DryRun
    Check "drycreate: status created, no dir or file created" { ((St) -ceq "created") -and -not (Exists $G) }

    # --- wrapper: corrupt target is never rewritten ------------------------------
    Setup-Case corrupt
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f06/config.toml" -Destination $T
    Merge "$Fix/f06/profile.json" $T
    Check "corrupt: clean, status error-corrupt, reason line 3" { (IsClean) -and ((St) -ceq "error-corrupt") -and ((Rs) -ceq "line 3: not a TOML line") }
    Check "corrupt: target byte-identical, no backup" { (SameFile $T "$Fix/f06/config.toml") -and ((Baks $G) -eq 0) }

    # --- wrapper: n/a and error-profile write nothing ----------------------------
    Setup-Case na
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f16/config.toml" -Destination $T
    Merge "$Fix/f16/profile.json" $T
    Check "na: status n/a, target byte-identical" { ((St) -ceq "n/a") -and (SameFile $T "$Fix/f16/config.toml") -and ((Baks $G) -eq 0) }
    Setup-Case badprofile
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    Merge "$Fix/f17/profile.json" $T
    Check "badprofile: status error-profile with its reason, nothing created" { ((St) -ceq "error-profile") -and ((Rs) -ceq "profile.json is not valid JSON") -and -not (Exists $G) }

    # profile.json that is not UTF-8, or holds a lone surrogate escape: the JSON
    # reader's own errors are error-profile (as JSON::PP), never error-render
    Setup-Case badutf8
    $P = Join-Path $C "profile.json"
    [IO.File]::WriteAllBytes($P, [byte[]](@([Text.Encoding]::ASCII.GetBytes('{"grok":{"config":{"a":"')) + @(0xFF) + @([Text.Encoding]::ASCII.GetBytes('"}}}'))))
    Render $P (Join-Path $C "config.toml")
    Check "badutf8: error-profile, not valid JSON" { (IsClean) -and ((St) -ceq "error-profile") -and ((Rs) -ceq "profile.json is not valid JSON") }
    Setup-Case surrogate
    $P = Join-Path $C "profile.json"
    [IO.File]::WriteAllText($P, '{"grok":{"config":{"a":"\ud800"}}}', $Utf8)
    Render $P (Join-Path $C "config.toml")
    Check "surrogate: error-profile, not valid JSON" { (IsClean) -and ((St) -ceq "error-profile") -and ((Rs) -ceq "profile.json is not valid JSON") }

    # --- wrapper: validation failure restores the original bytes -----------------
    Setup-Case broken
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $T
    Merge "$Fix/f02/profile.json" $T -Hook "1"
    Check "broken: status error-validate with a reason" { ((St) -ceq "error-validate") -and ((Rs) -ne "") }
    Check "broken: original bytes restored" { SameFile $T "$Fix/f02/config.toml" }
    Check "broken: no temp file left" { (Others $G) -eq 0 }
    Setup-Case brokencreate
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    Merge "$Fix/f01/profile.json" $T -Hook "1"
    Check "brokencreate: status error-validate, created file removed" { ((St) -ceq "error-validate") -and -not (Exists $T) }

    # --- wrapper: the validation renderer itself fails ---------------------------
    # AITOOLS_TEST_GROK_RENDER_BROKEN=crash makes the validation render throw
    # "simulated renderer crash"; that text must reach the reason
    Setup-Case crash
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $T
    Merge "$Fix/f02/profile.json" $T -Hook "crash"
    Check "crash: status error-validate, reason carries the renderer's error" { ((St) -ceq "error-validate") -and (Rs).Contains("simulated renderer crash") }
    Check "crash: original bytes restored, no temp file left" { (SameFile $T "$Fix/f02/config.toml") -and ((Others $G) -eq 0) }

    # --- wrapper: a symlinked target is written through, the link kept ----------
    # Creating a symlink needs Developer Mode or admin rights on Windows: when the
    # first link cannot be created, every symlink case is an explicit SKIP
    Setup-Case symlink
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"; $Real = Join-Path $C "real"; $RT = Join-Path $Real "config.toml"
    MkDirs @($G, $Real)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $RT
    $linkOk = $true
    try { [IO.File]::CreateSymbolicLink($T, $RT) | Out-Null } catch { $linkOk = $false; $linkWhy = $_.Exception.Message }
    if (-not $linkOk) {
        Skip "symlink, symlinkdangling, symlinkbroken: cannot create a symlink here ($linkWhy)"
    } else {
        Merge "$Fix/f02/profile.json" $T
        Check "symlink: status updated, link still a link to the same file" { ((St) -ceq "updated") -and (IsLink $T) -and ([IO.FileInfo]::new($T).LinkTarget -ceq $RT) }
        Check "symlink: resolved file holds the merge" { SameFile $RT "$Fix/f02/expected.toml" }
        Check "symlink: backup beside the resolved file, none beside the link" { ((Baks $Real) -eq 1) -and ((Baks $G) -eq 0) -and ((Others $Real) -eq 0) -and ((@(Names $G) -join ",") -ceq "config.toml") }
        Merge "$Fix/f02/profile.json" $T
        Check "symlink: second run unchanged, link kept" { ((St) -ceq "unchanged") -and (IsLink $T) -and ((Baks $Real) -eq 1) }

        # A relative link to a file that does not exist yet: the file is created there
        Setup-Case symlinkdangling
        $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"; $Real = Join-Path $C "real"; $RT = Join-Path $Real "config.toml"
        MkDirs @($G, $Real)
        [IO.File]::CreateSymbolicLink($T, [IO.Path]::Combine("..", "real", "config.toml")) | Out-Null
        Merge "$Fix/f01/profile.json" $T
        Check "symlinkdangling: status created through the link, link kept" { ((St) -ceq "created") -and (IsLink $T) -and (SameFile $RT "$Fix/f01/expected.toml") }

        Setup-Case symlinkbroken
        $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"; $Real = Join-Path $C "real"; $RT = Join-Path $Real "config.toml"
        MkDirs @($G, $Real)
        Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $RT
        [IO.File]::CreateSymbolicLink($T, $RT) | Out-Null
        Merge "$Fix/f02/profile.json" $T -Hook "1"
        Check "symlinkbroken: error-validate restores the resolved file, link kept" { ((St) -ceq "error-validate") -and (IsLink $T) -and (SameFile $RT "$Fix/f02/config.toml") -and ((Others $Real) -eq 0) }

        # The pure renderer given a dangling link: the target is missing (as bash's
        # -e), so created, and neither the link nor its target is touched
        Setup-Case renderdangling
        $T = Join-Path $C "config.toml"; $RT = Join-Path $C "missing/config.toml"
        [IO.File]::CreateSymbolicLink($T, $RT) | Out-Null
        Render "$Fix/f01/profile.json" $T
        Check "renderdangling: created, protocol and text equal f01" { (IsClean) -and ((St) -ceq "created") -and (TextIsFile (Protocol $R) "$Fix/f01/expected.out") -and (TextIsFile $R.Content "$Fix/f01/expected.toml") }
        Check "renderdangling: link kept, its target still missing" { (IsLink $T) -and -not (Exists $RT) }

        # Before PowerShell 7.2 (no FileInfo.LinkTarget) a symlinked target is
        # refused, never replaced: $AitLibGrokPsVersion is the library's version seam
        Setup-Case symlinkoldps
        $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"; $Real = Join-Path $C "real"; $RT = Join-Path $Real "config.toml"
        MkDirs @($G, $Real)
        Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $RT
        [IO.File]::CreateSymbolicLink($T, $RT) | Out-Null
        $savedPs = $script:AitLibGrokPsVersion
        $script:AitLibGrokPsVersion = [version]"7.1.0"
        try { Merge "$Fix/f02/profile.json" $T } finally { $script:AitLibGrokPsVersion = $savedPs }
        Check "symlinkoldps: error-write, symlinked config.toml needs PowerShell 7.2+" { (IsClean) -and ((St) -ceq "error-write") -and ((Rs) -ceq "symlinked config.toml needs PowerShell 7.2+") }
        Check "symlinkoldps: link and its file untouched, no backup" { (IsLink $T) -and (SameFile $RT "$Fix/f02/config.toml") -and ((Baks $Real) -eq 0) -and ((Others $Real) -eq 0) }
    }

    # --- the hook is honoured only when set to 1 or crash ------------------------
    Setup-Case hookoff
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    Merge "$Fix/f01/profile.json" $T -Hook "0"
    Check "hookoff: AITOOLS_TEST_GROK_RENDER_BROKEN=0 writes normally" { ((St) -ceq "created") -and (SameFile $T "$Fix/f01/expected.toml") }

    # --- script: setup-user-cursor.ps1 step 6 ------------------------------------
    # The same cases as the .sh harness. On macOS the suite's guard refuses;
    # the scratch runner comments the product script's guard in a copy.
    Script-Home fresh
    Use-Fixture f01
    Plant-CliConfig
    Run-Setup grok
    Check "script fresh: exit 0" { $script:ScriptRc -eq 0 }
    Check "script fresh: OK grok config created" { Row-Has 'OK|grok config|created' }
    Check "script fresh: file equals f01 expected.toml" { SameFile (Join-Path $script:C "grok/config.toml") "$Fix/f01/expected.toml" }
    Check "script fresh: Step 6 log line" { Log-Has 'Step 6: Grok Build config.toml' }
    Check "script fresh: retired step 3 log line" { Log-Has $script:RetiredStep3 }
    Check "script fresh: cli-config.json bytes and mtime unchanged" { (SameFile (Join-Path $script:C "home/.cursor/cli-config.json") (Join-Path $script:C "cli-before")) -and ([IO.File]::GetLastWriteTimeUtc((Join-Path $script:C "home/.cursor/cli-config.json")) -eq $script:CliMtime) }
    Check "script fresh: no cli-config.json.bak" { No-CliBak }
    $freshTarget = Join-Path $script:C "grok/config.toml"
    if (Exists $freshTarget) {
        [IO.File]::SetLastWriteTimeUtc($freshTarget, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    }
    $script:FreshMtime = if (Exists $freshTarget) { [IO.File]::GetLastWriteTimeUtc($freshTarget) } else { [datetime]::MinValue }
    Clear-Summary
    Run-Setup grok
    Check "script fresh rerun: exit 0" { $script:ScriptRc -eq 0 }
    Check "script fresh rerun: OK grok config verified" { Row-Has 'OK|grok config|verified' }
    Check "script fresh rerun: bytes and mtime unchanged" { (SameFile $freshTarget "$Fix/f01/expected.toml") -and ([IO.File]::GetLastWriteTimeUtc($freshTarget) -eq $script:FreshMtime) }

    Script-Home live
    Use-Fixture f02
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination (Join-Path $script:C "grok/config.toml")
    Run-Setup grok
    Check "script live: exit 0" { $script:ScriptRc -eq 0 }
    Check "script live: OK grok config updated" { Row-Has 'OK|grok config|updated' }
    Check "script live: file equals f02 expected.toml" { SameFile (Join-Path $script:C "grok/config.toml") "$Fix/f02/expected.toml" }
    Check "script live: DETAIL added pruning" { Row-Has 'DETAIL|grok config|compaction.pruning.enabled = false' }
    Check "script live: DETAIL added rules" { Row-Has 'DETAIL|grok config|compat.cursor.rules = false' }
    Check "script live: DETAIL changed default" { Row-Has 'DETAIL|grok config|models.default: "claude-opus-5-5" -> "claude-opus-5-5[fast=false,context=1m]"' }
    Check "script live: DETAIL added threshold" { Row-Has 'DETAIL|grok config|session.auto_compact_threshold_percent = 100' }

    Script-Home bad
    Use-Fixture f06
    Copy-Item -LiteralPath "$Fix/f06/config.toml" -Destination (Join-Path $script:C "grok/config.toml")
    Run-Setup grok
    Check "script bad: exit 1" { $script:ScriptRc -eq 1 }
    Check "script bad: ERROR grok config not merged" { Row-Has 'ERROR|grok config|config.toml not merged|line 3: not a TOML line' }
    Check "script bad: target byte-identical" { SameFile (Join-Path $script:C "grok/config.toml") "$Fix/f06/config.toml" }

    Script-Home noconfig
    Use-Fixture f16
    Run-Setup grok
    Check "script noconfig: exit 0" { $script:ScriptRc -eq 0 }
    Check "script noconfig: OK n/a no grok.config" { Row-Has 'OK|grok config|n/a (no grok.config in profile)' }
    Check "script noconfig: no file written" { -not (Exists (Join-Path $script:C "grok/config.toml")) }

    Script-Home nodp
    Run-Setup grok
    Check "script nodp: exit 0" { $script:ScriptRc -eq 0 }
    Check "script nodp: OK n/a no dotprofile" { Row-Has 'OK|grok config|n/a (no dotprofile)' }
    Check "script nodp: no file written" { -not (Exists (Join-Path $script:C "grok/config.toml")) }

    Script-Home dry
    Use-Fixture f01
    Run-Setup dry
    Check "script dry: exit 0" { $script:ScriptRc -eq 0 }
    Check "script dry: OK dry-run would create" { Row-Has 'OK|grok config|dry-run: would create' }
    Check "script dry: no file written" { -not (Exists (Join-Path $script:C "grok/config.toml")) }

    Script-Home dryupdate
    Use-Fixture f02
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination (Join-Path $script:C "grok/config.toml")
    Copy-Item -LiteralPath (Join-Path $script:C "grok/config.toml") -Destination (Join-Path $script:C "dryupdate-before")
    Run-Setup dry
    Check "script dryupdate: exit 0" { $script:ScriptRc -eq 0 }
    Check "script dryupdate: OK dry-run would update" { Row-Has 'OK|grok config|dry-run: would update' }
    Check "script dryupdate: target byte-identical" { SameFile (Join-Path $script:C "grok/config.toml") (Join-Path $script:C "dryupdate-before") }

    Script-Home dryverified
    Use-Fixture f01
    $dryTarget = Join-Path $script:C "grok/config.toml"
    Copy-Item -LiteralPath "$Fix/f01/expected.toml" -Destination $dryTarget
    [IO.File]::SetLastWriteTimeUtc($dryTarget, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    $script:DryMtime = [IO.File]::GetLastWriteTimeUtc($dryTarget)
    Run-Setup dry
    Check "script dryverified: exit 0" { $script:ScriptRc -eq 0 }
    Check "script dryverified: OK verified" { Row-Has 'OK|grok config|verified' }
    Check "script dryverified: bytes and mtime unchanged" { (SameFile $dryTarget "$Fix/f01/expected.toml") -and ([IO.File]::GetLastWriteTimeUtc($dryTarget) -eq $script:DryMtime) }

    Script-Home nohome
    Use-Fixture f01
    Run-Setup nogrok
    Check "script nohome: exit 0" { $script:ScriptRc -eq 0 }
    Check "script nohome: OK grok config created" { Row-Has 'OK|grok config|created' }
    Check "script nohome: file is HOME/.grok/config.toml" { SameFile (Join-Path $script:C "home/.grok/config.toml") "$Fix/f01/expected.toml" }
    Check "script nohome: GROK_HOME path not used" { -not (Exists (Join-Path $script:C "grok/config.toml")) }
} finally {
    Remove-TestTempRoot $tmpRoot
}

Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped"
if ($script:fail -gt 0) { exit 1 }
exit 0
