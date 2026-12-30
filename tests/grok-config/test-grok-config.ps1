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

# Script cases run setup-user-cursor.ps1 in a child pwsh with .cmd stubs on PATH.
$script:CursorScript = Join-Path $root "scripts/setup-user-cursor.ps1"
$script:RetiredStep3 = 'Step 3: ~/.cursor/cli-config.json is no longer managed (Grok Build reads ~/.grok/config.toml) -- left unchanged'

function Write-CursorStub([string]$Dir, [string]$AgentVer = "2026.05.21-stub") {
    MkDirs @($Dir)
    [IO.File]::WriteAllText((Join-Path $Dir "rg.cmd"), "@echo ripgrep 14.1.0`r`n", $Utf8)
    [IO.File]::WriteAllText((Join-Path $Dir "agent.cmd"), "@echo $AgentVer`r`n", $Utf8)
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
function Run-Setup([string]$Mode, [string]$Hook = "") {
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
        AITOOLS_TEST_GROK_RENDER_BROKEN = $(if ($Hook) { $Hook } else { $null })
        GROK_HOME = $null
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
    # The same cases as the .sh harness.
    Script-Home fresh
    Use-Fixture f01
    Plant-CliConfig
    Run-Setup grok
    $freshTarget = Join-Path $script:C "grok/config.toml"
    $freshText = if (Exists $freshTarget) { [IO.File]::ReadAllText($freshTarget) } else { "" }
    Check "script fresh: exit 0" { $script:ScriptRc -eq 0 }
    Check "script fresh: OK grok config created" { Row-Has 'OK|grok config|created' }
    Check "script fresh: file has f01 keys and all 5 [compat.cursor] fleet defaults" { $freshText.Contains('enabled = false') -and $freshText.Contains('agents = false') -and $freshText.Contains('hooks = false') -and $freshText.Contains('mcps = false') -and $freshText.Contains('rules = false') -and $freshText.Contains('skills = false') -and $freshText.Contains('default = "claude-opus-5-5[fast=false,context=1m]"') -and $freshText.Contains('auto_compact_threshold_percent = 100') }
    Check "script fresh: Step 6 log line" { Log-Has 'Step 6: Grok Build config.toml' }
    Check "script fresh: retired step 3 log line" { Log-Has $script:RetiredStep3 }
    Check "script fresh: cli-config.json bytes and mtime unchanged" { (SameFile (Join-Path $script:C "home/.cursor/cli-config.json") (Join-Path $script:C "cli-before")) -and ([IO.File]::GetLastWriteTimeUtc((Join-Path $script:C "home/.cursor/cli-config.json")) -eq $script:CliMtime) }
    Check "script fresh: no cli-config.json.bak" { No-CliBak }
    if (Exists $freshTarget) {
        Copy-Item -LiteralPath $freshTarget -Destination (Join-Path $script:C "fresh-after")
        [IO.File]::SetLastWriteTimeUtc($freshTarget, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    }
    $script:FreshMtime = if (Exists $freshTarget) { [IO.File]::GetLastWriteTimeUtc($freshTarget) } else { [datetime]::MinValue }
    Clear-Summary
    Run-Setup grok
    Check "script fresh rerun: exit 0" { $script:ScriptRc -eq 0 }
    Check "script fresh rerun: OK grok config verified" { Row-Has 'OK|grok config|verified' }
    Check "script fresh rerun: bytes and mtime unchanged" { (SameFile $freshTarget (Join-Path $script:C "fresh-after")) -and ([IO.File]::GetLastWriteTimeUtc($freshTarget) -eq $script:FreshMtime) }

    Script-Home live
    Use-Fixture f02
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination (Join-Path $script:C "grok/config.toml")
    Run-Setup grok
    $liveText = if (Exists (Join-Path $script:C "grok/config.toml")) { [IO.File]::ReadAllText((Join-Path $script:C "grok/config.toml")) } else { "" }
    Check "script live: exit 0" { $script:ScriptRc -eq 0 }
    Check "script live: OK grok config updated" { Row-Has 'OK|grok config|updated' }
    Check "script live: file preserves user sections and writes f02 + 5 [compat.cursor] fleet defaults" { $liveText.Contains('installer = "brew"') -and $liveText.Contains('permission_mode = "always-approve"') -and $liveText.Contains('agents = false') -and $liveText.Contains('hooks = false') -and $liveText.Contains('mcps = false') -and $liveText.Contains('rules = false') -and $liveText.Contains('skills = false') }
    Check "script live: DETAIL added pruning" { Row-Has 'DETAIL|grok config|compaction.pruning.enabled = false' }
    Check "script live: DETAIL added compat.cursor fleet defaults" { (Row-Has 'DETAIL|grok config|compat.cursor.rules = false') -and (Row-Has 'DETAIL|grok config|compat.cursor.agents = false') -and (Row-Has 'DETAIL|grok config|compat.cursor.skills = false') -and (Row-Has 'DETAIL|grok config|compat.cursor.hooks = false') -and (Row-Has 'DETAIL|grok config|compat.cursor.mcps = false') }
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
    $ncText = if (Exists (Join-Path $script:C "grok/config.toml")) { [IO.File]::ReadAllText((Join-Path $script:C "grok/config.toml")) } else { "" }
    Check "script noconfig: exit 0" { $script:ScriptRc -eq 0 }
    Check "script noconfig: OK grok config created (fleet defaults applied)" { Row-Has 'OK|grok config|created' }
    Check "script noconfig: all 5 [compat.cursor] fleet defaults written" { $ncText.Contains('agents = false') -and $ncText.Contains('hooks = false') -and $ncText.Contains('mcps = false') -and $ncText.Contains('rules = false') -and $ncText.Contains('skills = false') }

    Script-Home nodp
    Run-Setup grok
    $ndText = if (Exists (Join-Path $script:C "grok/config.toml")) { [IO.File]::ReadAllText((Join-Path $script:C "grok/config.toml")) } else { "" }
    Check "script nodp: exit 0" { $script:ScriptRc -eq 0 }
    Check "script nodp: OK grok config created (fleet defaults applied without dotprofile)" { Row-Has 'OK|grok config|created' }
    Check "script nodp: all 5 [compat.cursor] fleet defaults written" { $ndText.Contains('agents = false') -and $ndText.Contains('hooks = false') -and $ndText.Contains('mcps = false') -and $ndText.Contains('rules = false') -and $ndText.Contains('skills = false') }

    Script-Home notinstalled
    Use-Fixture f01
    Remove-Item -LiteralPath (Join-Path $script:C "grok") -Force
    Run-Setup grok
    Check "script notinstalled (missing GROK_HOME): exit 0, n/a (not installed), dir not created" { ($script:ScriptRc -eq 0) -and (Row-Has 'OK|grok config|n/a (not installed)') -and (-not (Exists (Join-Path $script:C "grok"))) }
    Clear-Summary
    Run-Setup nogrok
    Check "script notinstalled (missing ~/.grok): exit 0, n/a (not installed), ~/.grok not created" { ($script:ScriptRc -eq 0) -and (Row-Has 'OK|grok config|n/a (not installed)') -and (-not (Exists (Join-Path $script:C "home/.grok"))) }

    Script-Home override
    [IO.File]::WriteAllText((Join-Path $script:C "dp/profile.json"), '{"version":"2.1","grok":{"config":{"compat":{"cursor":{"rules":true}}}}}' + "`n", $Utf8)
    [IO.File]::WriteAllText((Join-Path $script:C "home/.aitools/config.json"), ('{"userRepoPath":"' + ((Join-Path $script:C "dp") -replace '\\', '/') + '","machineAlias":"m1"}' + "`n"), $Utf8)
    Run-Setup grok
    $ovText = if (Exists (Join-Path $script:C "grok/config.toml")) { [IO.File]::ReadAllText((Join-Path $script:C "grok/config.toml")) } else { "" }
    Check "script override: exit 0, rules=true overrides default while sibling compat.cursor defaults stay false" { ($script:ScriptRc -eq 0) -and (Row-Has 'OK|grok config|created') -and $ovText.Contains('rules = true') -and $ovText.Contains('agents = false') -and $ovText.Contains('hooks = false') -and $ovText.Contains('mcps = false') -and $ovText.Contains('skills = false') }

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
    Run-Setup grok
    $dryTarget = Join-Path $script:C "grok/config.toml"
    Copy-Item -LiteralPath $dryTarget -Destination (Join-Path $script:C "dryverified-before")
    [IO.File]::SetLastWriteTimeUtc($dryTarget, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    $script:DryMtime = [IO.File]::GetLastWriteTimeUtc($dryTarget)
    Clear-Summary
    Run-Setup dry
    Check "script dryverified: exit 0" { $script:ScriptRc -eq 0 }
    Check "script dryverified: OK verified" { Row-Has 'OK|grok config|verified' }
    Check "script dryverified: bytes and mtime unchanged" { (SameFile $dryTarget (Join-Path $script:C "dryverified-before")) -and ([IO.File]::GetLastWriteTimeUtc($dryTarget) -eq $script:DryMtime) }

    Script-Home nohome
    MkDirs @((Join-Path $script:C "home/.grok"))
    Use-Fixture f01
    Run-Setup nogrok
    $nhTarget = Join-Path $script:C "home/.grok/config.toml"
    $nhText = if (Exists $nhTarget) { [IO.File]::ReadAllText($nhTarget) } else { "" }
    Check "script nohome: exit 0" { $script:ScriptRc -eq 0 }
    Check "script nohome: OK grok config created" { Row-Has 'OK|grok config|created' }
    Check "script nohome: file is HOME/.grok/config.toml with f01 + fleet defaults" { (Exists $nhTarget) -and $nhText.Contains('agents = false') -and $nhText.Contains('default = "claude-opus-5-5[fast=false,context=1m]"') }
    Check "script nohome: GROK_HOME path not used" { -not (Exists (Join-Path $script:C "grok/config.toml")) }

    # --- B2 regression: symlink/file at predictable PID temp path ignored -------
    Setup-Case b2-pid-tmp
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    $V = Join-Path $C "victim.txt"; $PidTmp = "$T.aitools-tmp.$PID"
    MkDirs @($G)
    [IO.File]::WriteAllText($V, "VICTIM_ORIGINAL`n", $Utf8)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $T
    $b2LinkOk = $true
    try { [IO.File]::CreateSymbolicLink($PidTmp, $V) | Out-Null } catch { $b2LinkOk = $false }
    if (-not $b2LinkOk) { [IO.File]::WriteAllText($PidTmp, "SENTINEL`n", $Utf8) }
    Merge "$Fix/f02/profile.json" $T
    Check "b2 pid tmp: status updated, target not a link, victim untouched" { ((St) -ceq "updated") -and (-not (IsLink $T)) -and (SameFile $T "$Fix/f02/expected.toml") -and (([IO.File]::ReadAllText($V)) -ceq "VICTIM_ORIGINAL`n") }

    # --- B3 regression: [[array_of_tables]] with repeated [array.subtable] ------
    Setup-Case b3-array-subtable
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"; $P = Join-Path $C "profile.json"
    MkDirs @($G)
    [IO.File]::WriteAllText($P, '{"grok":{"config":{"models":{"default":"x"}}}}' + "`n", $Utf8)
    [IO.File]::WriteAllText($T, "[[providers]]`nname = `"a`"`n[providers.headers]`nx = `"1`"`n`n[[providers]]`nname = `"b`"`n[providers.headers]`nx = `"2`"`n", $Utf8)
    Merge $P $T
    $b3Text = [IO.File]::ReadAllText($T)
    Check "b3 array subtable: repeated [providers.headers] merges cleanly" { (IsClean) -and ((St) -ceq "updated") -and $b3Text.Contains('default = "x"') -and ([regex]::Matches($b3Text, '\[providers\.headers\]').Count -eq 2) }
    Setup-Case b3-array-subtable-dup
    $T = Join-Path $C "config.toml"; $P = Join-Path $C "profile.json"
    [IO.File]::WriteAllText($P, '{"grok":{"config":{"models":{"default":"x"}}}}' + "`n", $Utf8)
    [IO.File]::WriteAllText($T, "[[providers]]`nname = `"a`"`n[providers.headers]`nx = `"1`"`n[providers.headers]`ny = `"2`"`n", $Utf8)
    Render $P $T
    Check "b3 dup subtable in same element: rejected as error-corrupt" { (IsClean) -and ((St) -ceq "error-corrupt") }

    # --- B4 regression: NUL-byte key delimiter isolation ------------------------
    Setup-Case b4-nul-key
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"; $P = Join-Path $C "profile.json"
    MkDirs @($G)
    [IO.File]::WriteAllText($P, '{"grok":{"config":{"a":{"b\u0000c":"NEW_VAL"}}}}' + "`n", $Utf8)
    [IO.File]::WriteAllText($T, '["a\u0000b"]' + "`n" + 'c = "ORIGINAL_UNRELATED"' + "`n", $Utf8)
    Merge $P $T
    $b4Text = [IO.File]::ReadAllText($T)
    Check "b4 nul key: unrelated [a\u0000b].c preserved and a.""b\u0000c"" added" { (IsClean) -and ((St) -ceq "updated") -and $b4Text.Contains('c = "ORIGINAL_UNRELATED"') -and $b4Text.Contains('"b\u0000c" = "NEW_VAL"') }
    Setup-Case b4-nul-distinct
    $P = Join-Path $C "profile.json"; $T = Join-Path $C "missing.toml"
    [IO.File]::WriteAllText($P, '{"grok":{"config":{"a\u0000b":{"x":1},"a":{"b":{"y":2}}}}}' + "`n", $Utf8)
    Render $P $T
    Check "b4 nul new tables: distinct tables not collapsed" { (IsClean) -and ((St) -ceq "created") -and $R.Content.Contains('["a\u0000b"]') -and $R.Content.Contains('[a.b]') }
    $P2 = Join-Path $C "profile2.json"; $E = Join-Path $C "existing.toml"
    [IO.File]::WriteAllText($P2, '{"grok":{"config":{"z":3}}}' + "`n", $Utf8)
    [IO.File]::WriteAllText($E, '"a\u0000b" = 1' + "`n" + 'a.b = 2' + "`n", $Utf8)
    Render $P2 $E
    Check "b4 nul existing keys: ""a\u0000b"" and a.b accepted as distinct" { (IsClean) -and ((St) -ceq "updated") }

    # --- B5 regression: no false DETAIL rows on error-validate ------------------
    Script-Home b5-nodetail
    Use-Fixture f02
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination (Join-Path $script:C "grok/config.toml")
    Run-Setup grok -Hook "1"
    $b5Sum = [IO.File]::ReadAllText((Join-Path $script:C "summary"))
    Check "b5 error-validate: exit 1, ERROR row, zero DETAIL rows, original bytes kept" { ($script:ScriptRc -eq 1) -and ($b5Sum -cmatch '(?m)^ERROR\|grok config\|config\.toml not merged\|') -and ($b5Sum -cnotmatch '(?m)^DETAIL\|grok config\|') -and (SameFile (Join-Path $script:C "grok/config.toml") "$Fix/f02/config.toml") }

    # --- NB2 regression: long agent --version logged in full, OK row capped 30 --
    Script-Home nb2-longver
    $longVer = "2026.05.21-very-long-version-string-exceeding-thirty-chars"
    Write-CursorStub (Join-Path $script:C "bin") $longVer
    Use-Fixture f16
    Run-Setup grok
    Check "nb2 long version: full version in log, 30-char cap in OK row" { ($script:ScriptRc -eq 0) -and (Log-Has "Already installed: $longVer") -and (Row-Has ("OK|cursor cli|" + $longVer.Substring(0, 30))) }

    # --- NB3 regression: ReadOnly target updates cleanly & preserves ReadOnly ---
    Setup-Case nb3-readonly
    $G = Join-Path $C "grok"; $T = Join-Path $G "config.toml"
    MkDirs @($G)
    Copy-Item -LiteralPath "$Fix/f02/config.toml" -Destination $T
    [IO.File]::SetAttributes($T, ([IO.File]::GetAttributes($T) -bor [IO.FileAttributes]::ReadOnly))
    try {
        Merge "$Fix/f02/profile.json" $T
        $isRoAfter = [bool]([IO.File]::GetAttributes($T) -band [IO.FileAttributes]::ReadOnly)
        Check "nb3 readonly target: updated, bytes match, ReadOnly preserved, no temp files" { (IsClean) -and ((St) -ceq "updated") -and (SameFile $T "$Fix/f02/expected.toml") -and $isRoAfter -and ((Others $G) -eq 0) }
    } finally {
        if ([IO.File]::Exists($T)) { [IO.File]::SetAttributes($T, ([IO.File]::GetAttributes($T) -band (-bnot [IO.FileAttributes]::ReadOnly))) }
    }

    # --- NB4 & NB5 regression: invalid TOML 1.0 & Unicode escapes rejected ------
    Setup-Case nb4-nb5-invalid
    $P = Join-Path $C "profile.json"
    [IO.File]::WriteAllText($P, '{"grok":{"config":{"models":{"default":"x"}}}}' + "`n", $Utf8)
    $badCases = @(
        @{ Name = "mismatched-arr"; Text = "a = [1, 2}`n" },
        @{ Name = "mismatched-tbl"; Text = "a = {k = 1]`n" },
        @{ Name = "garbage-arr"; Text = "a = [@@@ === broken]`n" },
        @{ Name = "bad-bare"; Text = "a = 123garbage`n" },
        @{ Name = "leading-zero"; Text = "a = 01`n" },
        @{ Name = "bad-escape"; Text = 'a = "\q"' + "`n" },
        @{ Name = "surrogate-key"; Text = '"\uD800" = "y"' + "`n" },
        @{ Name = "surrogate-val"; Text = 'a = "\uD800"' + "`n" },
        @{ Name = "unicode-overflow"; Text = '"\U00110000" = "y"' + "`n" },
        @{ Name = "key-then-table"; Text = "a = 1`n[a]`nb = 2`n" },
        @{ Name = "dotted-then-table"; Text = "[a]`nb.c = 1`n[a.b]`nd = 2`n" },
        @{ Name = "table-then-array"; Text = "[a]`nx = 1`n[[a]]`ny = 2`n" }
    )
    foreach ($bc in $badCases) {
        $bf = Join-Path $C "$($bc.Name).toml"
        [IO.File]::WriteAllText($bf, $bc.Text, $Utf8)
        Render $P $bf
        Check "nb4/nb5 $($bc.Name): rejected as error-corrupt" { (IsClean) -and ((St) -ceq "error-corrupt") -and ($null -eq $R.Content) }
    }

    # --- generic Get-TomlConfigMerge / Invoke-TomlConfigMerge (Me7bd-013) -------
    $defaultsCodex = '{"approval_policy":"on-request","features":{"fast":false,"sandbox":"workspace-write"}}'

    # 1. Custom dotted ProfileKey (codex.config) + custom LogLabel
    Setup-Case toml-codex-key
    $CD = Join-Path $C "codex"; $CT = Join-Path $CD "config.toml"; $CP = Join-Path $C "profile.json"
    MkDirs @($CD)
    [IO.File]::WriteAllText($CP, '{"codex":{"config":{"model":"gpt-5.4","features":{"fast":true}}}}' + "`n", $Utf8)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath $CP -TargetPath $CT -ProfileKey "codex.config" -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    $ctText = if (Exists $CT) { [IO.File]::ReadAllText($CT) } else { "" }
    Check "toml codex.config: clean, created, expected keys written" { (IsClean) -and ((St) -ceq "created") -and $ctText.Contains('model = "gpt-5.4"') -and $ctText.Contains('fast = true') }
    $mainLog = [IO.File]::ReadAllText((Join-Path $tmpRoot "logs/deploy.log"))
    Check "toml codex.config: custom LogLabel logged to deploy.log" { $mainLog.Contains("codex config: STATUS: created") }

    # 2. DefaultsJson with empty ProfilePath
    Setup-Case toml-defaults-empty-profile
    $CD = Join-Path $C "codex"; $CT = Join-Path $CD "config.toml"
    MkDirs @($CD)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath "" -TargetPath $CT -ProfileKey "codex.config" -DefaultsJson $defaultsCodex -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    $ctText = if (Exists $CT) { [IO.File]::ReadAllText($CT) } else { "" }
    Check "toml defaults + empty profile: created from DefaultsJson" { (IsClean) -and ((St) -ceq "created") -and $ctText.Contains('approval_policy = "on-request"') -and $ctText.Contains('sandbox = "workspace-write"') }

    # 3. DefaultsJson with missing ProfilePath file
    Setup-Case toml-defaults-missing-profile
    $CD = Join-Path $C "codex"; $CT = Join-Path $CD "config.toml"
    MkDirs @($CD)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath (Join-Path $C "missing/profile.json") -TargetPath $CT -ProfileKey "codex.config" -DefaultsJson $defaultsCodex -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    $ctText = if (Exists $CT) { [IO.File]::ReadAllText($CT) } else { "" }
    Check "toml defaults + missing profile file: created from DefaultsJson" { (IsClean) -and ((St) -ceq "created") -and $ctText.Contains('approval_policy = "on-request"') }

    # 4. DefaultsJson when profile.json lacks ProfileKey
    Setup-Case toml-defaults-missing-key
    $CD = Join-Path $C "codex"; $CT = Join-Path $CD "config.toml"; $CP = Join-Path $C "profile.json"
    MkDirs @($CD)
    [IO.File]::WriteAllText($CP, '{"grok":{"config":{"models":{"default":"x"}}}}' + "`n", $Utf8)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath $CP -TargetPath $CT -ProfileKey "codex.config" -DefaultsJson $defaultsCodex -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    $ctText = if (Exists $CT) { [IO.File]::ReadAllText($CT) } else { "" }
    Check "toml defaults + profile lacking codex.config: created from DefaultsJson" { (IsClean) -and ((St) -ceq "created") -and $ctText.Contains('fast = false') -and (-not $ctText.Contains('models')) }

    # 5. DefaultsJson deep-merged BEFORE profile.json's ProfileKey
    Setup-Case toml-defaults-override
    $CD = Join-Path $C "codex"; $CT = Join-Path $CD "config.toml"; $CP = Join-Path $C "profile.json"
    MkDirs @($CD)
    [IO.File]::WriteAllText($CP, '{"codex":{"config":{"model":"gpt-5.4","features":{"fast":true}}}}' + "`n", $Utf8)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath $CP -TargetPath $CT -ProfileKey "codex.config" -DefaultsJson $defaultsCodex -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    $ctText = if (Exists $CT) { [IO.File]::ReadAllText($CT) } else { "" }
    Check "toml defaults + profile override: profile overrides fast=true & adds model while keeping default siblings" { (IsClean) -and ((St) -ceq "created") -and $ctText.Contains('approval_policy = "on-request"') -and $ctText.Contains('model = "gpt-5.4"') -and $ctText.Contains('fast = true') -and $ctText.Contains('sandbox = "workspace-write"') }

    # 6. Idempotent re-run preserves mtime & backup count
    [IO.File]::SetLastWriteTimeUtc($CT, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    $mCodex = [IO.File]::GetLastWriteTimeUtc($CT)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath $CP -TargetPath $CT -ProfileKey "codex.config" -DefaultsJson $defaultsCodex -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    Check "toml idempotent re-run: status unchanged, mtime & backup count preserved" { (IsClean) -and ((St) -ceq "unchanged") -and ([IO.File]::GetLastWriteTimeUtc($CT) -eq $mCodex) -and ((Baks $CD) -eq 0) }

    # 7. Backup + rollback on validation failure
    Setup-Case toml-rollback
    $CD = Join-Path $C "codex"; $CT = Join-Path $CD "config.toml"; $CP = Join-Path $C "profile.json"; $CO = Join-Path $C "orig.toml"
    MkDirs @($CD)
    [IO.File]::WriteAllText($CT, "model = `"old-model`"`n", $Utf8)
    Copy-Item -LiteralPath $CT -Destination $CO
    [IO.File]::WriteAllText($CP, '{"codex":{"config":{"model":"gpt-5.4"}}}' + "`n", $Utf8)
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    Set-TestEnvVar "AITOOLS_TEST_TOML_RENDER_BROKEN" "1"
    try { Save-Call @(Invoke-TomlConfigMerge -ProfilePath $CP -TargetPath $CT -ProfileKey "codex.config" -LogLabel "codex config" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    Set-TestEnvVar "AITOOLS_TEST_TOML_RENDER_BROKEN" $null
    Check "toml validation rollback: error-validate, backup created, original bytes restored, zero temp files" { (IsClean) -and ((St) -ceq "error-validate") -and (SameFile $CT $CO) -and ((Baks $CD) -eq 1) -and ((Others $CD) -eq 0) }

    # 8. Invalid DefaultsJson -> error-profile
    Setup-Case toml-bad-defaults
    $CT = Join-Path $C "config.toml"
    $script:R = $null; $script:Thrown = $null; $script:Errs = @()
    try { Save-Call @(Get-TomlConfigMerge -ProfilePath "" -TargetPath $CT -ProfileKey "codex.config" -DefaultsJson "{not-json" 2>&1) } catch { $script:Thrown = $_.Exception.Message }
    Check "toml bad defaults JSON: error-profile, Content is null" { (IsClean) -and ((St) -ceq "error-profile") -and ($null -eq $R.Content) }
} finally {
    Remove-TestTempRoot $tmpRoot
}

Write-Output ""
Write-Output "$($script:pass) passed, $($script:fail) failed, $($script:skip) skipped"
if ($script:fail -gt 0) { exit 1 }
exit 0
