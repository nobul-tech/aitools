# check-pre-commit.ps1 -- automated pre-commit checklist for aitools
# Usage: .\scripts\check-pre-commit.ps1 [-Fix]
# -Fix: auto-fix line endings (step 4), .ps1 UTF-8 BOM (step 4b) and exec bits (step 6). Nothing in this
#       script runs build-deploy.sh: steps 3 and 10 are retired; check-pre-push
#       step 7 rebuilds into a temporary copy of the dotprofile (incident #136).
#       Nothing in this script runs Git Bash: step 2 leaves the .sh syntax check
#       to CI and check-pre-commit.sh.
# Platform: Windows (PS 5.1 compatible)
param([switch]$Fix)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RepoRoot = Split-Path -Parent $scriptDir

. (Join-Path $scriptDir "check-lib.ps1")
. (Join-Path $scriptDir "init-logging.ps1")

# OS guard: use .sh on macOS/Linux
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use check-pre-commit.sh."
    exit 1
}

ResolveConfig
CheckLogInit "pre-commit"

Set-Location $script:RepoRoot

Write-Host ""
Write-Host "=== PRE-COMMIT CHECKLIST ===" -ForegroundColor White
Write-Host ""

# Collect staged files once
$stagedRaw = InvokeGit diff --cached --name-only --diff-filter=ACMR
$stagedFiles = @()
if ($stagedRaw) { $stagedFiles = @($stagedRaw -split "`n" | Where-Object { $_ }) }

$stagedSh = @($stagedFiles | Where-Object { $_ -match '\.sh$' })
$stagedPs1 = @($stagedFiles | Where-Object { $_ -match '\.ps1$' })

# ---------------------------------------------------------------------------
# 1. Git identity
# ---------------------------------------------------------------------------
$gitName = InvokeGit config user.name
$gitEmail = InvokeGit config user.email
if ($gitName -eq "Jose" -and $gitEmail -eq "jose@nobul.tech") {
    StepPass "1" "Git identity"
} else {
    StepFail "1" "Git identity" "expected Jose <jose@nobul.tech>, got $gitName <$gitEmail>"
}

# ---------------------------------------------------------------------------
# 2. Script syntax validation
# ---------------------------------------------------------------------------
if ($stagedSh.Count -eq 0 -and $stagedPs1.Count -eq 0) {
    StepSkip "2" "Script syntax (.sh)" "no scripts staged"
    StepSkip "2" "Script syntax (.ps1)" "no scripts staged"
} else {
    # Bash validation: not run on Windows. bash -n needs Git Bash, and the Windows
    # checks call no Git Bash (commander, 2026-11-14: "id like to avoid calling
    # git bash on thowse ps1 scripts"); a .sh never runs on Windows. CI runs
    # bash -n on every tracked shell script on each push and pull request (the
    # linux and macos jobs, "Validate bash script syntax"), and
    # check-pre-commit.sh step 2 runs it on macOS/Linux.
    if ($stagedSh.Count -gt 0) {
        StepSkip "2" "Script syntax (.sh)" "$($stagedSh.Count) .sh staged: bash -n runs in CI (linux, macos) and check-pre-commit.sh, not on Windows"
    } else {
        StepSkip "2" "Script syntax (.sh)" "no .sh staged"
    }

    # PS1 validation (on Windows, use built-in PowerShell)
    if ($stagedPs1.Count -gt 0) {
        $ps1Errors = 0
        foreach ($f in $stagedPs1) {
            $fullPath = Join-Path $script:RepoRoot $f
            $e = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile($fullPath, [ref]$null, [ref]$e)
            if ($e.Count -gt 0) {
                Write-Host "      FAIL: $f"
                foreach ($err in $e) {
                    Write-Host "        line $($err.Extent.StartLineNumber): $($err.Message)"
                }
                $ps1Errors++
            }
        }
        if ($ps1Errors -eq 0) {
            StepPass "2" "Script syntax (.ps1)"
        } else {
            StepFail "2" "Script syntax (.ps1)" "$ps1Errors file(s) failed"
        }
    } else {
        StepSkip "2" "Script syntax (.ps1)" "no .ps1 staged"
    }
}

# ---------------------------------------------------------------------------
# 3. Build freshness
# ---------------------------------------------------------------------------
# Retired (incident #136). build-deploy.sh writes the dotprofile deploy/ it
# resolves from $HOME/.aitools/config.json; the aitools deploy/ is frozen
# (.claude/rules/git-safety.md, deploy-paths.md). With -Fix this step ran
# build-deploy.sh under the caller's HOME (rebuilding the real dotprofile
# deploy/, output and exit code discarded), staged the frozen aitools deploy/
# and reported PASS; without it, it advised -Fix. check-pre-push step 7
# rebuilds into a temporary copy of the dotprofile under a temporary HOME on
# every push when a dotprofile is configured, checks the exit code and
# dry-runs the result. Step number kept;
# same SKIP text as check-post-push step 7 and the .sh twin.
StepSkip "3" "Build freshness" "retired: check-pre-push step 7 rebuilds into a temp dotprofile copy"

# ---------------------------------------------------------------------------
# 4. Line endings
# ---------------------------------------------------------------------------
if ($stagedSh.Count -eq 0) {
    StepSkip "4" "Line endings (.sh)" "no .sh staged"
} else {
    $crlfFiles = @()
    foreach ($f in $stagedSh) {
        $content = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot $f))
        if ($content -match "`r`n") { $crlfFiles += $f }
    }
    if ($crlfFiles.Count -eq 0) {
        StepPass "4" "Line endings (.sh)"
    } elseif ($Fix) {
        foreach ($f in $crlfFiles) {
            $fullPath = Join-Path $script:RepoRoot $f
            $content = [System.IO.File]::ReadAllText($fullPath)
            $content = $content -replace "`r`n", "`n"
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($fullPath, $content, $utf8NoBom)
            InvokeGit add $f
        }
        StepPass "4" "Line endings (.sh)" "(fixed CRLF)"
    } else {
        StepFail "4" "Line endings (.sh)" "CRLF in: $($crlfFiles -join ', ')"
    }
}

# ---------------------------------------------------------------------------
# 4b. UTF-8 BOM (.ps1)
# ---------------------------------------------------------------------------
if ($stagedPs1.Count -eq 0) {
    StepSkip "4b" "UTF-8 BOM (.ps1)" "no .ps1 staged"
} else {
    $bomFiles = @()
    foreach ($f in $stagedPs1) {
        $fullPath = Join-Path $script:RepoRoot $f
        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $bomFiles += $f
        }
    }
    if ($bomFiles.Count -eq 0) {
        StepPass "4b" "UTF-8 BOM (.ps1)"
    } elseif ($Fix) {
        foreach ($f in $bomFiles) {
            $fullPath = Join-Path $script:RepoRoot $f
            $bytes = [System.IO.File]::ReadAllBytes($fullPath)
            $stripped = if ($bytes.Length -gt 3) { [byte[]]$bytes[3..($bytes.Length - 1)] } else { [byte[]]@() }
            [System.IO.File]::WriteAllBytes($fullPath, $stripped)
            InvokeGit add $f
        }
        StepPass "4b" "UTF-8 BOM (.ps1)" "(fixed BOM)"
    } else {
        StepFail "4b" "UTF-8 BOM (.ps1)" "UTF-8 BOM in: $($bomFiles -join ', ')"
    }
}

# ---------------------------------------------------------------------------
# 5. Platform note
# ---------------------------------------------------------------------------
if ($stagedSh.Count -gt 0 -or $stagedPs1.Count -gt 0) {
    StepWarn "5" "Platform note" "include (tested: Windows) or (tested: macOS) in commit message"
} else {
    StepSkip "5" "Platform note" "no scripts staged"
}

# ---------------------------------------------------------------------------
# 6. Executable bit on .sh files
# ---------------------------------------------------------------------------
# The frozen aitools deploy/ is excluded (':!deploy/'): nothing regenerates it,
# -Fix must never stage a change under it, and no check audits it (incidents
# #136, #176; .claude/rules/git-safety.md). Same pathspec as the .sh twin; '--'
# is quoted because PowerShell drops a bare -- before it reaches InvokeGit's $args.
$nonExec = InvokeGit ls-files -s '--' '*.sh' ':!deploy/' | Where-Object { $_ -notmatch '^100755' }
if (-not $nonExec) {
    StepPass "6" "Executable bit (.sh)"
} else {
    $badFiles = @($nonExec | ForEach-Object { ($_ -split '\s+')[3] })
    if ($Fix) {
        foreach ($f in $badFiles) {
            InvokeGit update-index --chmod=+x $f
        }
        StepPass "6" "Executable bit (.sh)" "(fixed)"
    } else {
        StepFail "6" "Executable bit (.sh)" "$($badFiles.Count) file(s) missing +x"
    }
}

# ---------------------------------------------------------------------------
# 7. Install command consistency
# ---------------------------------------------------------------------------
$setupStaged = @($stagedFiles | Where-Object { $_ -match '^scripts/setup-' })
if ($setupStaged.Count -eq 0) {
    StepSkip "7" "Install cmd consistency" "no setup-* staged"
} else {
    StepWarn "7" "Install cmd consistency" "verify against the /tool-registry skill entry"
}

# ---------------------------------------------------------------------------
# 8. Config merge safety
# ---------------------------------------------------------------------------
if ($setupStaged.Count -eq 0) {
    StepSkip "8" "Config merge safety" "no setup scripts staged"
} else {
    $diffOutput = InvokeGit diff --cached -- $setupStaged
    $overwriteFound = $false
    if ($diffOutput -match '\+.*cat\s*>' -or $diffOutput -match '\+.*WriteAllText.*ConvertTo-Json') {
        $overwriteFound = $true
    }
    if ($overwriteFound) {
        StepWarn "8" "Config merge safety" "potential blind overwrite detected -- verify merge logic"
    } else {
        StepPass "8" "Config merge safety"
    }
}

# ---------------------------------------------------------------------------
# 9. Release notes
# ---------------------------------------------------------------------------
$nonDocs = @($stagedFiles | Where-Object { $_ -notmatch '\.(md|mdc)$' })
$rnStaged = $stagedFiles -contains 'RELEASE_NOTES.md'
if ($nonDocs.Count -eq 0) {
    StepSkip "9" "Release notes" "docs-only changes"
} elseif ($rnStaged) {
    StepPass "9" "Release notes"
} else {
    StepWarn "9" "Release notes" "non-docs changes without RELEASE_NOTES.md update"
}

# ---------------------------------------------------------------------------
# 10. Deploy drift check
# ---------------------------------------------------------------------------
# Retired with step 3 (incident #136): `git diff deploy/` read the frozen
# aitools deploy/, which nothing regenerates, so it proved nothing about the
# dotprofile build. check-pre-push step 7 is the check. Step number kept.
StepSkip "10" "Deploy drift" "retired: check-pre-push step 7 rebuilds into a temp dotprofile copy"

# ---------------------------------------------------------------------------
# 11. User repo changes
# ---------------------------------------------------------------------------
if ($script:UserRepoPath -and (Test-Path $script:UserRepoPath)) {
    $userDirty = InvokeGit -C $script:UserRepoPath status --porcelain
    if ($userDirty) {
        StepWarn "11" "User repo changes" "uncommitted changes in $($script:UserRepoPath)"
    } else {
        StepPass "11" "User repo changes"
    }
} else {
    StepSkip "11" "User repo changes" "userRepoPath not configured"
}

# ---------------------------------------------------------------------------
# 12. Template sync
# ---------------------------------------------------------------------------
if ($stagedFiles -contains 'shared/claude-shared.md') {
    StepWarn "12" "Template sync" "update user repo template (<userRepoPath>/claude/CLAUDE.md)"
} else {
    StepSkip "12" "Template sync" "shared/claude-shared.md not modified"
}

# ---------------------------------------------------------------------------
# 13. Deploy template logic sync
# ---------------------------------------------------------------------------
# Retired: all setup-user-* scripts are pure extract in build-deploy.sh
# (setup-user-hooks.* became pure extract in PR #227 / HAK-9; setup-user-claude,
# -cursor, -mcp, -settings, and -antigravity were already pure extract).
# Missing or altered extraction markers fail build-deploy.sh loudly in
# check-pre-push step 7. Step number kept; same SKIP text as the .sh twin.
StepSkip "13" "Deploy template sync" "retired: all setup-user-* scripts are pure extract in build-deploy.sh"

# ---------------------------------------------------------------------------
# 14. Build prerequisite framework
# ---------------------------------------------------------------------------
$prereqFail = $false

# Check: any script using 'cargo install' must call Check-BuildPrereqs or Diagnose-BuildFailure.
# `cargo install --list` only lists installed packages (no build) and is not counted.
foreach ($script in Get-ChildItem (Join-Path $script:RepoRoot "scripts") -Filter "setup-*.ps1" -ErrorAction SilentlyContinue) {
    $content = Get-Content $script.FullName -Raw -ErrorAction SilentlyContinue
    if ($content -match 'cargo install(?! --list)') {
        if ($content -notmatch 'Check-BuildPrereqs|Diagnose-BuildFailure') {
            Write-Host "      $($script.Name) uses 'cargo install' without build prereq framework"
            $prereqFail = $true
        }
    }
}
foreach ($script in Get-ChildItem (Join-Path $script:RepoRoot "scripts") -Filter "setup-*.sh" -ErrorAction SilentlyContinue) {
    $content = Get-Content $script.FullName -Raw -ErrorAction SilentlyContinue
    if ($content -match 'cargo install(?! --list)') {
        if ($content -notmatch 'check_build_prereqs|diagnose_build_failure') {
            Write-Host "      $($script.Name) uses 'cargo install' without build prereq framework"
            $prereqFail = $true
        }
    }
}

if ($prereqFail) {
    StepFail "14" "Build prereq framework" "setup scripts with source builds missing prereq checks -- see script-standards.md"
} else {
    StepPass "14" "Build prereq framework"
}

# Step 15: Deprecated summary terms
Write-Host ""
Write-Host "--- Step 15: Deprecated summary terms ---" -ForegroundColor White
$shHits = Select-String -Path (Get-ChildItem "$script:RepoRoot/scripts/*.sh" | Where-Object { $_.Name -notlike 'check-*' }) -Pattern 'write_summary.*"unchanged"' -ErrorAction SilentlyContinue
$ps1Hits = Select-String -Path (Get-ChildItem "$script:RepoRoot/scripts/*.ps1" | Where-Object { $_.Name -notlike 'check-*' }) -Pattern 'Write-Summary.*"unchanged"' -ErrorAction SilentlyContinue
$allHits = @()
if ($shHits) { $allHits += $shHits }
if ($ps1Hits) { $allHits += $ps1Hits }
if ($allHits.Count -gt 0) {
    StepFail "15" "Deprecated summary terms" "found 'unchanged' in write_summary calls (use 'verified')"
    $allHits | ForEach-Object { Write-Host "  $_" }
} else {
    StepPass "15" "Deprecated summary terms" "no deprecated terms found"
}

# Step 16: Capability bypass — direct @reference/ to governed JSON in rules/CLAUDE.md
Write-Host ""
Write-Host "--- Step 16: Capability bypass audit ---" -ForegroundColor White
# Governed JSON files that require skill access (capability-based security, Dennis & Van Horn 1966)
# @reference/ prefix loads file into context, bypassing the governing skill
# Scope: .claude/rules/*.md, .cursor/rules/*.mdc, shared/rules/*.md,
# shared/antigravity/rules/*.md and CLAUDE.md (the @-referenced files of
# CLAUDE.md are not scanned). Markdown table rows are exempt (#50).
# Same pattern and governed list as check-pre-commit.sh step 16 (#116 parity).
# See .claude/rules/governed-data-access.md for the principle
$rulesDir = Join-Path $script:RepoRoot ".claude/rules"
$cursorRulesDir = Join-Path $script:RepoRoot ".cursor/rules"
$sharedRulesDir = Join-Path $script:RepoRoot "shared/rules"
$antigravityRulesDir = Join-Path $script:RepoRoot "shared/antigravity/rules"
$claudeMd = Join-Path $script:RepoRoot "CLAUDE.md"
$scanFiles = @()
# A missing rules directory yields $null; the null checks below handle it.
$ruleFiles = Get-ChildItem "$rulesDir/*.md" -ErrorAction SilentlyContinue
if ($ruleFiles) { $scanFiles += $ruleFiles }
$cursorRuleFiles = Get-ChildItem "$cursorRulesDir/*.mdc" -ErrorAction SilentlyContinue
if ($cursorRuleFiles) { $scanFiles += $cursorRuleFiles }
$sharedRuleFiles = Get-ChildItem "$sharedRulesDir/*.md" -ErrorAction SilentlyContinue
if ($sharedRuleFiles) { $scanFiles += $sharedRuleFiles }
$antigravityRuleFiles = Get-ChildItem "$antigravityRulesDir/*.md" -ErrorAction SilentlyContinue
if ($antigravityRuleFiles) { $scanFiles += $antigravityRuleFiles }
if (Test-Path $claudeMd) { $scanFiles += Get-Item $claudeMd }
$capHits = @()
if ($scanFiles.Count -gt 0) {
    $rawHits = Select-String -Path $scanFiles -Pattern '@?(reference|registries)/[a-z0-9-]*\.json' -ErrorAction SilentlyContinue
    if ($rawHits) {
        foreach ($h in $rawHits) {
            if ($h.Line -match 'glossary\.json|framework-registry\.json|incidents\.json|tool-registry\.json|tool-ops\.json' -and $h.Line -notmatch '^\|.*\|.*\|.*\|') {
                $capHits += $h
            }
        }
    }
}
if ($capHits.Count -gt 0) {
    StepFail "16" "Capability bypass audit" "rules/CLAUDE.md load governed JSON directly (use governing skill)"
    $capHits | ForEach-Object { Write-Host "  $_" }
} else {
    StepPass "16" "Capability bypass audit" "no direct governed JSON references in rules/CLAUDE.md"
}

# ---------------------------------------------------------------------------
# 17. Hook portability audit -- known-bad patterns in all-platform hooks
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "--- Step 17: Hook portability audit ---" -ForegroundColor White
$hookDir17 = Join-Path (Join-Path $script:RepoRoot "shared") "hooks"
$hookIssues = @()
if (Test-Path -LiteralPath $hookDir17 -PathType Container) {
    $hookBase = [IO.Path]::GetFullPath($hookDir17).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $hookFiles = @(Get-ChildItem -LiteralPath $hookDir17 -Recurse -File -Filter "*.sh" -ErrorAction SilentlyContinue | Sort-Object FullName)
    foreach ($hf in $hookFiles) {
        $relName = ([IO.Path]::GetFullPath($hf.FullName).Substring($hookBase.Length)) -replace '\\', '/'
        $lines17 = [IO.File]::ReadAllLines($hf.FullName)
        $hasStatFallback = $false
        $hasUnguardedStatF = $false
        $hasFindPrintf = $false
        $hasGrepP = $false
        $hasUnguardedDateD = $false
        for ($i = 0; $i -lt $lines17.Count; $i++) {
            $ln = $lines17[$i]
            if ($ln -match '^\s*#') { continue }
            if ($ln -match 'stat\s+-f.*\|\|.*stat\s+-c') { $hasStatFallback = $true }
            elseif ($ln -match 'stat\s+-f\s+%') {
                $startIdx = [Math]::Max(0, $i - 5)
                $guarded = $false
                for ($j = $startIdx; $j -le $i; $j++) {
                    if ($lines17[$j] -match 'uname') { $guarded = $true; break }
                }
                if (-not $guarded) { $hasUnguardedStatF = $true }
            }
            if ($ln -match 'find\s.*-printf') { $hasFindPrintf = $true }
            if ($ln -match 'grep\s+-[^\s]*P') { $hasGrepP = $true }
            if ($ln -match 'date\s+-d\s') {
                $startIdx = [Math]::Max(0, $i - 5)
                $guarded = $false
                for ($j = $startIdx; $j -le $i; $j++) {
                    if ($lines17[$j] -match 'uname') { $guarded = $true; break }
                }
                if (-not $guarded) { $hasUnguardedDateD = $true }
            }
        }
        if ($hasStatFallback) { $hookIssues += "  ${relName}: stat fallback chain (NEVER use, see cross-platform.md)" }
        if ($hasUnguardedStatF) { $hookIssues += "  ${relName}: unguarded stat -f (use uname -s dispatch)" }
        if ($hasFindPrintf) { $hookIssues += "  ${relName}: find -printf (GNU-only, use find + stat loop)" }
        if ($hasGrepP) { $hookIssues += "  ${relName}: grep -P (use perl -ne or grep -E)" }
        if ($hasUnguardedDateD) { $hookIssues += "  ${relName}: unguarded date -d (use uname -s dispatch)" }
    }
}
if ($hookIssues.Count -gt 0) {
    $hookIssues | ForEach-Object { Write-Host $_ }
    StepFail "17" "Hook portability audit" "platform-specific patterns found ($($hookIssues.Count))"
} else {
    StepPass "17" "Hook portability audit" "all hooks portable"
}

# ---------------------------------------------------------------------------
# 18. Python script syntax validation
# ---------------------------------------------------------------------------
$pyStaged = @($stagedFiles | Where-Object { $_ -match '\.py$' })
if ($stagedFiles.Count -eq 0) {
    StepSkip "18" "Script syntax (.py)" "no scripts staged"
} elseif ($pyStaged.Count -eq 0) {
    StepSkip "18" "Script syntax (.py)" "no .py staged"
} else {
    $python18 = $null
    foreach ($candidate in @("python", "python3")) {
        foreach ($cmd in @(Get-Command $candidate -All -CommandType Application -ErrorAction SilentlyContinue)) {
            if ($cmd -and $cmd.Source -and ($cmd.Source -notmatch '(?i)[\\/](WindowsApps|System32|Sysnative)[\\/]')) {
                $python18 = $cmd.Source
                break
            }
        }
        if ($python18) { break }
    }
    if (-not $python18) {
        StepSkip "18" "Script syntax (.py)" "python not found"
    } else {
        $pyErrors = 0
        $prevEAP18 = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            foreach ($f in $pyStaged) {
                $fullPath = Join-Path $script:RepoRoot $f
                if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { continue }
                $null = & $python18 -m py_compile $fullPath 2>&1
                if ($LASTEXITCODE -ne 0) {
                    $pyErrors++
                    Write-Host "    FAIL: $f"
                }
            }
        } finally {
            $ErrorActionPreference = $prevEAP18
        }
        if ($pyErrors -eq 0) {
            StepPass "18" "Script syntax (.py)"
        } else {
            StepFail "18" "Script syntax (.py)" "$pyErrors file(s) failed"
        }
    }
}

# ---------------------------------------------------------------------------
# 20. Path references (#115): every repo path cited in skills, rules, Cursor
#     rules, reference docs, hooks and CLAUDE.md must exist. One Python
#     implementation (scripts/check-path-refs.py) serves both platforms.
#     (Step 19 exists only in check-pre-commit.sh today.)
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "--- Step 20: Path references ---" -ForegroundColor White
$python20 = $null
foreach ($candidate in @("python", "python3")) {
    foreach ($cmd in @(Get-Command $candidate -All -CommandType Application -ErrorAction SilentlyContinue)) {
        if ($cmd -and $cmd.Source -and ($cmd.Source -notmatch '(?i)[\\/](WindowsApps|System32|Sysnative)[\\/]')) {
            $python20 = $cmd.Source
            break
        }
    }
    if ($python20) { break }
}
if (-not $python20) {
    StepFail "20" "Path references" "python not found (required to run scripts/check-path-refs.py)"
} else {
    $pathScript = Join-Path $script:RepoRoot "scripts/check-path-refs.py"
    # The helper exits 1 on dead paths and 2 on errors; native stderr must not throw.
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $pathOut = @(& $python20 $pathScript --root $script:RepoRoot 2>&1)
        $pathRc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEAP
    }
    if ($pathRc -eq 0) {
        StepPass "20" "Path references" "every cited repo path exists"
    } elseif ($pathRc -eq 1) {
        $pathOut | ForEach-Object { Write-Host "  $_" }
        StepFail "20" "Path references" "dead repo path references (fix the path or see scripts/check-path-refs-allow.txt)"
    } else {
        $pathOut | ForEach-Object { Write-Host "  $_" }
        StepFail "20" "Path references" "check-path-refs.py error (exit $pathRc)"
    }
}

# ---------------------------------------------------------------------------
# 21. Skill levels: one skill name, one level (shared/skills, .claude/skills,
#     dotprofile claude/skills). See documentation-standards.md "Skill placement".
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "--- Step 21: Skill levels ---" -ForegroundColor White
if (-not $python20) {
    StepFail "21" "Skill levels" "python not found (required to run scripts/check-skill-levels.py)"
} else {
    $skillScript = Join-Path $script:RepoRoot "scripts/check-skill-levels.py"
    $skillArgs = @($skillScript, "--root", $script:RepoRoot)
    if ($script:UserRepoPath) { $skillArgs += @("--dotprofile", $script:UserRepoPath) }
    # The helper exits 1 on collisions and 2 on errors; native stderr must not throw.
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $skillOut = @(& $python20 @skillArgs 2>&1)
        $skillRc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEAP
    }
    if ($skillRc -eq 0) {
        StepPass "21" "Skill levels" "no skill name at two levels"
    } elseif ($skillRc -eq 1) {
        $skillOut | ForEach-Object { Write-Host "  $_" }
        StepFail "21" "Skill levels" "same skill name at two levels (keep one: git mv within aitools; delete a dotprofile copy of a shared skill)"
    } else {
        $skillOut | ForEach-Object { Write-Host "  $_" }
        StepFail "21" "Skill levels" "check-skill-levels.py error (exit $skillRc)"
    }
}

# ---------------------------------------------------------------------------
# 22. Markdown lint & intent check: staged .md files via pure-Python
#     scripts/check-markdown.py (no Node/npx/bunx dependency).
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "--- Step 22: Markdown lint ---" -ForegroundColor White
$stagedMd = @($stagedFiles | Where-Object { $_ -match '\.md$' })
if ($stagedMd.Count -eq 0) {
    StepSkip "22" "Markdown lint" "no .md staged"
} elseif (-not $python20) {
    StepFail "22" "Markdown lint" "python not found (required to run scripts/check-markdown.py)"
} else {
    $mdScript = Join-Path $script:RepoRoot "scripts/check-markdown.py"
    # The helper exits 0 when clean (warnings allowed), 1 on errors, 2 on usage/env errors; native stderr must not throw.
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $mdOut = @(& $python20 $mdScript --root $script:RepoRoot --staged --check-intent 2>&1)
        $mdRc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEAP
    }
    if ($mdRc -eq 0) {
        if ($mdOut | Where-Object { "$_" -match '^\[WARN\]' }) {
            $mdOut | ForEach-Object { Write-Host "  $_" }
            StepWarn "22" "Markdown lint" "staged .md files passed with warnings (review output above)"
        } else {
            StepPass "22" "Markdown lint" "staged .md files clean"
        }
    } elseif ($mdRc -eq 1) {
        $mdOut | ForEach-Object { Write-Host "  $_" }
        StepFail "22" "Markdown lint" "markdown lint or intent errors in staged .md files"
    } else {
        $mdOut | ForEach-Object { Write-Host "  $_" }
        StepFail "22" "Markdown lint" "check-markdown.py error (exit $mdRc)"
    }
}

# ---------------------------------------------------------------------------
# Summary + exit
# ---------------------------------------------------------------------------
PrintSummary

if ($script:FailCount -gt 0) {
    exit 1
} else {
    exit 0
}
