# test-b8-consumers.ps1 -- dotprofile-resolver consumers outside tests/profile:
# setup-user-skills.ps1, setup-user-cursor.ps1 (retired cli-config step, grok config) and
# check-lib.ps1, on a dotprofile resolver error (rc 3) and on the cursor dry run.
# The Windows harness of this suite; tests/b8-consumers/test-b8-consumers.sh is
# the macOS/Linux harness of the same cases for the .sh scripts.
#
# Checks the S3-MF-Audit fixes: A-22 (skills writes the same rows and message on
# rc 3 as the .sh), A-23 (cursor fails on rc 3), A-24 (a check run with a
# resolver error reports a WARN step), A-26 cursor part (step 2 writes the
# cursor cli OK row). Since logging.md section 8 (plan summary-warn-reporting
# v4.5), the resolver's ERROR record is the only one on rc 3: the consumers log
# their "not deployed" / "not merged" consequence at info.
#
# Platform targeting (plans/ci-platform-targeting.md; commander 2026-11-14:
# "sh scripts and tests should only run on linux/mac and ps1 on windows"):
# this harness runs the .ps1 scripts with native pwsh on Windows only. Parity
# with the .sh scripts is checked against the committed golden summary rows in
# tests/b8-consumers/golden/, which the .sh harness checks on macOS/Linux
# (Test-GoldenMatch in tests/lib/platform-lib.ps1).
#
# Safe to re-run: every case runs in a child pwsh under its own temp HOME
# (removed on exit) with stub rg/agent on PATH; the real HOME is never read or
# written. Exit 1 on failure.
#
# Usage: pwsh -NoProfile -File tests/b8-consumers/test-b8-consumers.ps1 [-Help]

param([switch]$Help)
if ($Help) { Get-Content $PSCommandPath -TotalCount 25 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/b8-consumers/test-b8-consumers.sh with bash.")
    exit 1
}

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root "tests/lib/platform-lib.ps1")
$pwshExe = (Get-Process -Id $PID).Path
$tmpRoot = New-TestTempRoot "b8-consumers"
$GoldenDir = Join-Path $root "tests/b8-consumers/golden"
$GoldenTmp = $tmpRoot
$lang = "ps1"

$script:pass = 0; $script:fail = 0; $script:skip = 0

function Strip([string]$Text) { ($Text -replace "`e\[[0-9;]*m", "") -replace "`r", "" }
function ReadText([string]$Path) { if (Test-Path -LiteralPath $Path) { [IO.File]::ReadAllText($Path) } else { "" } }

function Check([string]$Name, [bool]$Cond) {
    if ($Cond) { Write-Output "PASS $Name"; $script:pass++; return }
    Write-Output "FAIL $Name"; $script:fail++
    $out = Join-Path $script:C "out"
    if ($script:C -and (Test-Path -LiteralPath $out)) {
        @((Strip (ReadText $out)) -split "`n") | Select-Object -Last 25 | ForEach-Object { Write-Output "      | $_" }
    }
}

# Setup-Case NAME: fresh HOME, logs, summary and stub bin (rg, agent: version
# only, as .cmd files native pwsh can run).
function Setup-Case([string]$Name) {
    $script:C = Join-Path $tmpRoot $Name
    $script:H = Join-Path $script:C "home"
    foreach ($d in @($script:H, (Join-Path $script:C "bin"), (Join-Path $script:C "logs"))) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    [IO.File]::WriteAllText((Join-Path $script:C "bin/rg.cmd"), "@echo ripgrep 14.1.0`r`n")
    [IO.File]::WriteAllText((Join-Path $script:C "bin/agent.cmd"), "@echo 2026.05.21-stub`r`n")
    [IO.File]::WriteAllText((Join-Path $script:C "summary"), "")
    $script:CaseEnv = @{}
}

# Run-Script BASE [ARGS...]: scripts/BASE.ps1, non-interactive, case HOME;
# $CaseEnv is added to the environment.
function Run-Script([string]$Base, [string[]]$ScriptArgs = @()) {
    $envs = @{
        HOME = $script:H; USERPROFILE = $script:H
        AITOOLS_LOG_DIR = (Join-Path $script:C "logs"); AITOOLS_SUMMARY_FILE = (Join-Path $script:C "summary")
        PATH = (Join-Path $script:C "bin") + [IO.Path]::PathSeparator + $env:PATH
    }
    foreach ($k in $script:CaseEnv.Keys) { $envs[$k] = $script:CaseEnv[$k] }
    $argv = @("-NoProfile", "-NonInteractive", "-File", (Join-Path $root "scripts/$Base.ps1")) + $ScriptArgs
    $script:rc = Invoke-TestScript -FilePath $pwshExe -ArgumentList $argv -Environment $envs -OutFile (Join-Path $script:C "out")
}

function SummaryLines { @((ReadText (Join-Path $script:C "summary")) -replace "`r", "" -split "`n" | Where-Object { $_ -ne "" }) }
# Rows FILE: the summary rows without DETAIL, ordinal sort (LC_ALL=C sort), LF-terminated
function Write-Rows([string]$File) {
    $rows = [string[]]@(SummaryLines | Where-Object { $_ -notmatch '^DETAIL' })
    [Array]::Sort($rows, [StringComparer]::Ordinal)
    $text = if ($rows.Count) { ($rows -join "`n") + "`n" } else { "" }
    [IO.File]::WriteAllText($File, $text)
}
function HasRow([string]$Row) { @(SummaryLines) -ccontains $Row }
function SummaryMatch([string]$Pattern) { [bool](@(SummaryLines) | Where-Object { $_ -cmatch $Pattern }) }
function InLog([string]$Text) {
    (Strip ((ReadText (Join-Path $script:C "out")) + "`n" + (ReadText (Join-Path $script:C "logs/deploy.log")))).Contains($Text)
}
# A dotprofile path that does not exist: under the temp root, not the case directory
# (named -sh / -ps1 per harness), because the resolver's error line, which names it,
# is the reason of the shared golden's ERROR|dotprofile|resolver failed record.
function Nowhere { @{ AITOOLS_USER_REPO_PATH = (($tmpRoot -replace '\\', '/') + "/nowhere") } }

try {
    # --- A-22: setup-user-skills on a resolver error (rc 3) ------------------------
    Setup-Case "skills-rc3-$lang"
    $script:CaseEnv = Nowhere
    Run-Script setup-user-skills
    Check "skills $lang rc3: exit 1" ($script:rc -eq 1)
    Check "skills $lang rc3: lib ERROR row dotprofile" (SummaryMatch '^ERROR\|dotprofile\|')
    # logging.md 8.3 (one cause, one red line): the resolver's error is the only
    # ERROR record; the consumers' "not deployed" lines are consequences, logged at info.
    Check "skills $lang rc3: one ERROR record (the resolver's)" (@(SummaryLines | Where-Object { $_ -cmatch '^ERROR\|' }).Count -eq 1)
    Check "skills $lang rc3: no ERROR row claude skills" (-not (SummaryMatch '^ERROR\|claude skills\|'))
    Check "skills $lang rc3: no ERROR row cursor skills" (-not (SummaryMatch '^ERROR\|cursor skills\|'))
    Check "skills $lang rc3: no non-canonical 'skills' row" (-not (SummaryMatch '^[A-Z]*\|skills\|'))
    Check "skills $lang rc3: no 'skipped' detail" (-not ((ReadText (Join-Path $C "summary")) -match 'skipped'))
    Check "skills $lang rc3: consumer line logged at info" ((Strip (ReadText (Join-Path $C "logs/deploy.log"))).Contains('[info] Dotprofile unresolved (resolver error above) -- skills not deployed, so shared copies cannot replace dotprofile versions'))
    Check "skills $lang rc3: error counted once (lib)" (InLog 'FAILED with 1 error(s)')
    Check "skills $lang rc3: nothing deployed" (-not (Test-Path (Join-Path $H ".claude/skills")) -and -not (Test-Path (Join-Path $H ".cursor/skills")))
    Write-Rows (Join-Path $tmpRoot "skills-rc3.rows")
    Check "skills rc3 parity: summary rows match golden (sh and ps1 share it)" (Test-GoldenMatch "skills-rc3.rows" (Join-Path $tmpRoot "skills-rc3.rows"))

    # --- A-23: setup-user-cursor on a resolver error (rc 3) -----------------------
    # The dry run keeps steps 1-2 to version checks; ~/.grok exists so Step 6 runs
    # the dotprofile resolver and hits rc 3. ~/.cursor stays absent (presence guard).
    # Step 6 logs the consequence against config.toml and writes no grok row.
    Setup-Case "cursor-rc3-$lang"
    New-Item -ItemType Directory -Path (Join-Path $H ".grok") -Force | Out-Null
    $script:CaseEnv = Nowhere
    Run-Script setup-user-cursor @("-DryRun")
    Check "cursor $lang rc3: exit 1" ($script:rc -eq 1)
    Check "cursor $lang rc3: lib ERROR row dotprofile" (SummaryMatch '^ERROR\|dotprofile\|')
    # logging.md 8.3 (one cause, one red line): no consumer ERROR record, line at info.
    Check "cursor $lang rc3: one ERROR record (the resolver's)" (@(SummaryLines | Where-Object { $_ -cmatch '^ERROR\|' }).Count -eq 1)
    Check "cursor $lang rc3: no ERROR row cursor cli" (-not (SummaryMatch '^ERROR\|cursor cli\|'))
    Check "cursor $lang rc3: no 'skipped' detail" (-not ((ReadText (Join-Path $C "summary")) -match 'skipped'))
    Check "cursor $lang rc3: consumer line logged at info" ((Strip (ReadText (Join-Path $C "logs/deploy.log"))) -match '\[info\] Dotprofile unresolved \(resolver error above\) -- .*config\.toml not merged(?:\r?\n|$)')
    Check "cursor $lang rc3: error counted once (lib)" (InLog 'FAILED with 1 error(s)')
    Check "cursor $lang rc3: no ~/.cursor created (presence guard)" (-not (Test-Path (Join-Path $H ".cursor")))
    Check "cursor $lang rc3: cursor rules and skills n/a (not installed)" ((HasRow 'OK|cursor rules|n/a (not installed)') -and (HasRow 'OK|cursor skills|n/a (not installed)'))
    Write-Rows (Join-Path $tmpRoot "cursor-rc3.rows")
    Check "cursor rc3 parity: summary rows match golden" (Test-GoldenMatch "cursor-rc3.rows" (Join-Path $tmpRoot "cursor-rc3.rows"))

    # --- A-26 (cursor part): step 2 writes the cursor cli OK row -------------------
    # Step 3 no longer writes cursor cli rows (GB-19). With the stub agent on PATH
    # every run's OK row is the stub version. Neither ~/.cursor nor ~/.grok exists:
    # presence guards emit n/a (not installed) without creating either directory.
    Setup-Case "cursor-dry-$lang"
    Run-Script setup-user-cursor @("-DryRun")
    Check "cursor $lang dry (missing config): exit 0" ($script:rc -eq 0)
    Check "cursor $lang dry (missing config): OK row is the agent version" (HasRow 'OK|cursor cli|2026.05.21-stub')
    Check "cursor $lang dry (missing config): presence guards emit n/a (not installed)" ((HasRow 'OK|cursor rules|n/a (not installed)') -and (HasRow 'OK|cursor skills|n/a (not installed)') -and (HasRow 'OK|grok config|n/a (not installed)'))
    Check "cursor $lang dry (missing config): nothing written" ((-not (Test-Path (Join-Path $H ".cursor"))) -and (-not (Test-Path (Join-Path $H ".grok"))))
    Write-Rows (Join-Path $tmpRoot "cursor-dry1.rows")
    Check "cursor dry parity (missing config): rows match golden" (Test-GoldenMatch "cursor-dry1.rows" (Join-Path $tmpRoot "cursor-dry1.rows"))
    [IO.File]::WriteAllText((Join-Path $C "summary"), "")
    Run-Script setup-user-cursor
    Check "cursor $lang real run: OK row is the agent version, dirs still absent" ((HasRow 'OK|cursor cli|2026.05.21-stub') -and (-not (Test-Path (Join-Path $H ".cursor"))) -and (-not (Test-Path (Join-Path $H ".grok"))))
    [IO.File]::WriteAllText((Join-Path $C "summary"), "")
    Run-Script setup-user-cursor @("-DryRun")
    Check "cursor $lang dry (up to date): exit 0" ($script:rc -eq 0)
    Check "cursor $lang dry (up to date): OK row is the agent version" (HasRow 'OK|cursor cli|2026.05.21-stub')
    Check "cursor $lang dry (up to date): presence guards emit n/a (not installed)" ((HasRow 'OK|cursor rules|n/a (not installed)') -and (HasRow 'OK|cursor skills|n/a (not installed)') -and (HasRow 'OK|grok config|n/a (not installed)'))
    Write-Rows (Join-Path $tmpRoot "cursor-dry2.rows")
    Check "cursor dry parity (up to date): rows match golden" (Test-GoldenMatch "cursor-dry2.rows" (Join-Path $tmpRoot "cursor-dry2.rows"))

    # --- A-24: check-lib reports a resolver error as a WARN step --------------------
    # A minimal check script in the check-script block order (check-lib, init-logging,
    # ResolveConfig, CheckLogInit), one PASS step, summary.
    $cl = Join-Path $tmpRoot "mini-check.ps1"
    $clLines = @(
        "`$ErrorActionPreference = 'Stop'",
        ". '$(Join-Path $root 'scripts/check-lib.ps1')'",
        ". '$(Join-Path $root 'scripts/init-logging.ps1')'",
        'ResolveConfig', 'CheckLogInit "mini"', 'StepPass "1" "Something"', 'PrintSummary'
    )
    [IO.File]::WriteAllText($cl, ($clLines -join "`n") + "`n")
    foreach ($mode in @("rc3", "rc1")) {
        Setup-Case "checklib-$mode-$lang"
        $envs = @{ HOME = $H; USERPROFILE = $H; AITOOLS_LOG_DIR = (Join-Path $C "logs") }
        if ($mode -eq "rc3") { foreach ($kv in (Nowhere).GetEnumerator()) { $envs[$kv.Key] = $kv.Value } }
        $script:rc = Invoke-TestScript -FilePath $pwshExe -ArgumentList @("-NoProfile", "-NonInteractive", "-File", $cl) -Environment $envs -OutFile (Join-Path $C "out")
        Check "check-lib $lang ${mode}: exit 0" ($script:rc -eq 0)
        $out = Strip (ReadText (Join-Path $C "out"))
        if ($mode -eq "rc3") {
            Check "check-lib $lang rc3: WARN step on console" ($out -match '(?m)^ +0\. Dotprofile resolution +\[WARN\] resolver error \(rc 3, see deploy.log\)')
            Check "check-lib $lang rc3: summary counts it" ($out.Contains('=== SUMMARY: 1 PASS, 0 SKIP, 1 WARN, 0 FAIL ==='))
            Check "check-lib $lang rc3: WARN step in checks.jsonl" ((ReadText (Join-Path $C "logs/checks.jsonl")).Contains('"label":"Dotprofile resolution","result":"WARN"'))
        } else {
            Check "check-lib $lang rc1: no dotprofile step" (-not $out.Contains('Dotprofile resolution'))
            Check "check-lib $lang rc1: clean summary" ($out.Contains('=== SUMMARY: 1 PASS, 0 SKIP, 0 WARN, 0 FAIL ==='))
        }
    }
} finally {
    Remove-TestTempRoot $tmpRoot
}

Write-Output ""
Write-Output ("{0} passed, {1} failed, {2} skipped (windows: {3} scripts)" -f $script:pass, $script:fail, $script:skip, $lang)
if ($script:fail -ne 0) { exit 1 }
exit 0
