# setup-user-cursor.ps1 — Sets up Cursor CLI + dependencies on Windows
# Safe to re-run — checks each step and skips what's already done.
# Install commands reference: /tool-registry skill
#
# Does six things:
#   1. Installs ripgrep (rg) if not already present (required by Cursor CLI)
#   2. Installs Cursor CLI (agent command) if not already present
#   3. Leaves %USERPROFILE%\.cursor\cli-config.json untouched (retired: Grok Build reads %USERPROFILE%\.grok\config.toml)
#   4. When %USERPROFILE%\.cursor exists: cleans zombie %USERPROFILE%\.cursor\AGENTS.md
#      relay sections (verified backup first), fans harness rules (%USERPROFILE%\.aitools\rules)
#      out to %USERPROFILE%\.cursor\rules\*.mdc, and deploys %USERPROFILE%\.aitools\instructions\USER.md
#      to %USERPROFILE%\.cursor\rules\user-preferences.mdc (alwaysApply: true)
#   5. When %USERPROFILE%\.cursor exists: no skills fan-out on Windows local (Cursor
#      reads %USERPROFILE%\.agents\skills via setup-user-agents.ps1); the old aitools
#      copies in %USERPROFILE%\.cursor\skills are backed up and removed
#   6. When %USERPROFILE%\.grok ($env:GROK_HOME) exists: merges managed fleet defaults
#      ([compat.cursor] = false) + profile.json grok.config into config.toml
#
# %USERPROFILE%\.cursor\cli-config.json: no longer written. An existing file is left unchanged.
# %USERPROFILE%\.grok\config.toml:
#   Managed: managed fleet defaults ([compat.cursor] {rules,agents,skills,hooks,mcps} = false)
#     + every leaf of profile.json grok.config (profile overrides defaults)
#   Preserved: every other byte of config.toml -- other keys, tables, comments,
#     blank lines, key spelling, spacing and trailing comments of managed keys
# %USERPROFILE%\.cursor\rules\ (additive deploy, pruned against the rules manifest):
#   Managed: one <name>.mdc per .aitools\rules\<name>.md that
#            .aitools\rules\.aitools-rules-manifest does not retire
#            (staged from aitools shared\rules\), plus
#            user-preferences.mdc from .aitools\instructions\USER.md,
#            and any rule the manifest does not list. *.bak.* backups,
#            hidden files (the manifest) and non-.md files are not
#            fanned out; names are compared case-insensitively.
#   Removed (backup kept): <name>.mdc of a retired rule, only if the fan-out
#            created it (the aitools-fanout marker line, or, for files from
#            before the marker, the same content as the conversion of the
#            harness copy or of one of its *.bak.* backups) and a backup with
#            the same text exists beside it; any other file of such a name is
#            kept with a warning and an ACTION row (Cursor still loads it)
#   Preserved: every other .cursor\rules file
#   No manifest: every rule fanned out, none removed (info log). A first line
#   other than the v1 header: the same, plus a WARN log and an ACTION row (run
#   aitools). An unreadable manifest: ERROR row, the fan-out continues.
#   Location and format: S3-H-Cursor-research.md (.aitools/channel/handoffs/
#   2026-10-21_10cf255a-c-missions/S3-H-Cursor/)
# %USERPROFILE%\.cursor\skills\ (step 5): plans/skills-and-rules-fanout.md section 3.4;
#   a skill directory this fan-out did not create is never overwritten or removed
#   Local (RFI d8de-3, Invoke-LocalSkillsPrune in aitools-lib.ps1):
#   Removed (backup in .cursor\skills.bak.<UTC>\, newest 5 kept): a directory
#            whose name (any case) is a skill in .aitools\skills or a retired
#            one, when every file in it equals the harness file or one of its
#            *.bak.* backups, or the whole directory equals a
#            .aitools\skills\<name>.bak.* directory
#   Kept with a warning and an ACTION row: any other directory of such a name
#   Preserved: other directories, symlinks (never followed), .cursor\skills itself;
#            no .aitools\skills: nothing removed

# --- BEGIN cursor body (extracted by build-deploy) ---
param(
    [switch]$DryRun,
    [switch]$Force
)

# Env passthrough from parent (aitools CLI)
if ($env:AITOOLS_DRY_RUN -eq "1") { $DryRun = [switch]::Present }

# --- Shared library ---
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-user-cursor"

# --- OS guard ---
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}

if ($DryRun) { Log "[DRY RUN] Preview mode -- no files will be written" }

# Log captured command output to the log file as detail lines (blank lines skipped).
function Write-OutputDetail([string]$Label, [string]$Output) {
    foreach ($l in $Output.Split("`n")) { if ($l.Trim()) { LogDetail "${Label}: $($l.TrimEnd())" } }
}

# First line of agent --version (full line for logs; Get-AgentVersionRow caps
# it at 30 characters for the cursor cli OK summary row, matching the .sh).
function Get-AgentVersion {
    $lines = @(agent --version)
    if ($lines.Count -gt 0 -and $null -ne $lines[0]) { return [string]$lines[0] }
    return ""
}
function Get-AgentVersionRow([string]$Version) {
    if ($Version.Length -gt 30) { return $Version.Substring(0, 30) }
    return $Version
}


$cursorDir = Join-Path $env:USERPROFILE ".cursor"
# Track status for summary
$status = @{
    ripgrep   = ""
    cursorCli = ""
}

# --- 1. ripgrep (rg) ---

Log "Step 1: ripgrep (rg)"

if ($DryRun) {
    $rgCmd = Get-Command rg -ErrorAction SilentlyContinue
    if ($rgCmd) {
        $rgVersion = (rg --version | Select-Object -First 1)
        Log "[DRY RUN] ripgrep already installed: $rgVersion"
        $status.ripgrep = "already installed ($rgVersion)"
    } else {
        Log "[DRY RUN] Would install ripgrep via winget"
        $status.ripgrep = "would install"
    }
} else {
    $rgCmd = Get-Command rg -ErrorAction SilentlyContinue
    if ($rgCmd) {
        $rgVersion = (rg --version | Select-Object -First 1)
        LogOk "Already installed: $rgVersion"
        $status.ripgrep = "already installed ($rgVersion)"
    } else {
        Log "Installing ripgrep via winget..."
        # Exit code decides (C-F2). On failure Get-AitErrorReason logs the
        # output as detail (and takes the reason from it); otherwise it is
        # logged here, at detail (parity with the .sh)
        $rgOutput = winget install BurntSushi.ripgrep.MSVC --accept-package-agreements --accept-source-agreements 2>&1 | Out-String
        $rgRc = $LASTEXITCODE
        Refresh-Path

        # Get-Command exempt: command-existence check with if/else fallback
        $rgCmd = Get-Command rg -ErrorAction SilentlyContinue
        if ($rgRc -ne 0 -and $rgOutput -notmatch 'already installed') {
            $status.ripgrep = "FAILED (exit $rgRc)"
            Write-AitError "cursor cli" "ripgrep install failed" (Get-AitErrorReason -Output $rgOutput -ExitCode $rgRc)
        } elseif ($rgCmd) {
            Write-OutputDetail "winget-install-ripgrep" $rgOutput
            $rgVersion = (rg --version | Select-Object -First 1)
            LogOk "Installed: $rgVersion"
            $status.ripgrep = "installed ($rgVersion)"
        } else {
            Write-OutputDetail "winget-install-ripgrep" $rgOutput
            $status.ripgrep = "installed (restart terminal to verify)"
            Write-AitAction "cursor cli" "ripgrep installed but not on PATH -- restart the terminal" "Restart the terminal, then check: rg --version"
        }
    }
}

# --- 2. Cursor CLI (agent) ---

Log "Step 2: Cursor CLI (agent)"

if ($DryRun) {
    $agentCmd = Get-Command agent -ErrorAction SilentlyContinue
    if ($agentCmd) {
        $agentVersion = Get-AgentVersion
        Log "[DRY RUN] Cursor CLI already installed: $agentVersion"
        $status.cursorCli = "already installed ($agentVersion)"
        Write-Summary "OK" "cursor cli" (Get-AgentVersionRow $agentVersion)
    } else {
        Log "[DRY RUN] Would install Cursor CLI"
        $status.cursorCli = "would install"
        Write-Summary "OK" "cursor cli" "dry-run: would install"
    }
} else {
    $agentCmd = Get-Command agent -ErrorAction SilentlyContinue
    if ($agentCmd) {
        $agentVersion = Get-AgentVersion
        LogOk "Already installed: $agentVersion"
        $status.cursorCli = "already installed ($agentVersion)"
        Write-Summary "OK" "cursor cli" (Get-AgentVersionRow $agentVersion)
    } else {
        Log "Installing Cursor CLI..."
        # Installer output (all streams) goes to the log; a failed download or script is an ERROR.
        $installerFailed = $false
        try {
            $installerOutput = Invoke-Expression (Invoke-RestMethod 'https://cursor.com/install?win32=true' -ErrorAction Stop) *>&1 | Out-String
            Write-OutputDetail "cursor-installer" $installerOutput
        } catch {
            $installerFailed = $true
            $status.cursorCli = "FAILED"
            Write-AitError "cursor cli" "Cursor CLI installer failed" (Get-AitErrorReason -ErrorRecord $_)
        }
        Refresh-Path

        if (-not $installerFailed) {
            # Get-Command exempt: command-existence check with if/else fallback
            $agentCmd = Get-Command agent -ErrorAction SilentlyContinue
            if ($agentCmd) {
                $agentVersion = Get-AgentVersion
                LogOk "Installed: $agentVersion"
                $status.cursorCli = "installed ($agentVersion)"
                Write-Summary "OK" "cursor cli" (Get-AgentVersionRow $agentVersion)
            } else {
                $status.cursorCli = "installed (restart terminal to verify)"
                Write-AitAction "cursor cli" "Cursor CLI installed but 'agent' not on PATH -- restart the terminal" "Restart the terminal, then check: agent --version"
            }
        }
    }
}

# --- 2b. Detection: warn if `agent` resolves to grok, not Cursor ---
# (Symlink management is POSIX-only; on Windows the Cursor installer owns the shim.)
if (-not $DryRun) {
    $resolvedAgent = Get-Command agent -ErrorAction SilentlyContinue
    if ($resolvedAgent -and $resolvedAgent.Source -like "*\.grok\*") {
        Write-AitAction "cursor cli" "'agent' resolves to grok ($($resolvedAgent.Source)), not Cursor -- put the Cursor shim before grok on PATH" "Put the Cursor CLI shim before grok on PATH"
    }
}

# --- 3. cli-config.json (retired, GB-19) ---
# The file is no longer managed. Grok Build reads ~/.grok/config.toml (step 6).
# Nothing is written, backed up or recorded.
Log "Step 3: ~/.cursor/cli-config.json is no longer managed (Grok Build reads ~/.grok/config.toml) -- left unchanged"

# --- 4. User rules fan-out: .aitools\rules -> .cursor\rules ---
# Cursor (IDE and CLI) loads <dir>\.cursor\rules\**\*.mdc for the workspace and
# every ancestor directory, so %USERPROFILE%\.cursor\rules reaches every
# workspace under %USERPROFILE%. Plain .md files are ignored there, and a .mdc
# needs a leading --- frontmatter block, so each Claude Code .md rule is
# converted (ConvertTo-CursorRule). Adopt is not offered (-AdoptPath ""): the
# harness copy is not the repo source, and the deployed file is a converted
# form of it. Cursor gets every harness rule in .aitools\rules (staged from
# aitools shared\rules\) except the ones the rules manifest (deploy-harness,
# PR #100 contract) retires, as setup-user-claude fans them out to Claude Code.
# The .mdc of a retired rule is removed when the fan-out created it.
# Parity: step 4 in setup-user-cursor.sh.

Log "Step 4: Cursor user rules"

$harnessRulesDir = Join-Path $env:USERPROFILE ".aitools\rules"
$cursorRulesDir = Join-Path $cursorDir "rules"

# Return the Cursor .mdc form of a Claude Code rule (text in, text out).
#   - No frontmatter: "alwaysApply: true" is added (always loaded, as in Claude Code).
#   - A top-level "paths:" key (Claude Code path scoping: a block list, a list at
#     column 0, one value, or a [a, b] flow list) becomes a "globs:" block list,
#     one "  - " item per pattern (Cursor splits an inline value on commas and
#     reads only indented items). Each relative pattern is anchored as
#     "**/<pattern>": Cursor matches a user rule's glob against the file path
#     relative to the directory that owns .cursor\rules (%USERPROFILE%), and
#     Claude Code paths are project-relative. Absolute and "**/" patterns are kept.
#     "alwaysApply: false" is added unless the frontmatter sets alwaysApply.
#   - Every other frontmatter line and the body are kept; CRLF becomes LF and a
#     UTF-8 BOM is dropped.
#   - With a rule name, the line after the frontmatter is the aitools-fanout
#     marker ($cursorFanoutMarker + name): it tells a file this fan-out created
#     from a user's own .mdc, so pruning never removes the user's file.
#     Parity: cursor_rule_from_md in setup-user-cursor.sh.
$cursorFanoutMarker = "<!-- aitools-fanout: generated by setup-user-cursor from ~/.aitools/rules/"
function ConvertTo-CursorRule([string]$Text, [string]$Name = "") {
    $mark = if ($Name) { "$cursorFanoutMarker$Name; edit that rule, not this file -->`n" } else { "" }
    function Get-AnchoredGlob([string]$Glob) {
        $g = $Glob -replace '^\s+', '' -replace '\s+$', ''
        if ($g -cmatch '^"(.*)"$') { $g = $Matches[1] } elseif ($g -cmatch "^'(.*)'$") { $g = $Matches[1] }
        if ($g -eq "") { return "" }
        if ($g -ceq "**" -or $g -cmatch '^(/|\*\*/|[A-Za-z]:[\\/]|\\\\)') { return $g }
        if ($g.StartsWith("./")) { $g = $g.Substring(2) }
        return "**/$g"
    }
    function Split-FlowItems([string]$Value) {
        $items = New-Object System.Collections.Generic.List[string]
        $depth = 0
        $cur = New-Object System.Text.StringBuilder
        foreach ($c in $Value.ToCharArray()) {
            if ($c -eq [char]'{') { $depth++ } elseif ($c -eq [char]'}' -and $depth -gt 0) { $depth-- }
            if ($c -eq [char]',' -and $depth -eq 0) { $items.Add($cur.ToString()); [void]$cur.Clear(); continue }
            [void]$cur.Append($c)
        }
        $items.Add($cur.ToString())
        return ,$items
    }

    $t = $Text
    if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
    $t = $t -replace "`r`n", "`n"
    $m = [regex]::Match($t, '\A---[ \t]*\n(?:(.*?)\n)?---[ \t]*(?:\n|\z)(.*)\z', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if (-not $m.Success) {
        return "---`nalwaysApply: true`n---`n" + $mark + $t
    }
    $fm = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { "" }
    $body = $m.Groups[2].Value
    $out = New-Object System.Collections.Generic.List[string]
    $hasAlways = $false
    $hasGlobs = $false
    $inPaths = $false
    $lines = if ($fm.Length -gt 0) { $fm -split "`n" } else { @() }
    foreach ($line in $lines) {
        if ($line -cmatch '^paths:[ \t]*(.*?)[ \t]*$') {
            $v = $Matches[1]
            $items = @()
            if ($v -cmatch '^\[(.*)\]$') { $items = Split-FlowItems $Matches[1] } elseif ($v -ne "") { $items = @($v) }
            $out.Add("globs:"); $inPaths = $true
            foreach ($i in $items) {
                $g = Get-AnchoredGlob $i
                if ($g -ne "") { $out.Add("  - $g"); $hasGlobs = $true }
            }
            continue
        }
        if ($inPaths -and $line -cmatch '^\s*#') { continue }   # YAML comment inside the list
        if ($inPaths -and $line -cmatch '^\s*-\s+(.*)$') {
            $g = Get-AnchoredGlob $Matches[1]
            if ($g -ne "") { $out.Add("  - $g"); $hasGlobs = $true }
            continue
        }
        $inPaths = $false
        if ($line -cmatch '^alwaysApply:') { $hasAlways = $true }
        if ($line -cmatch '^globs:') { $hasGlobs = $true }
        $out.Add($line)
    }
    if (-not $hasAlways) {
        if ($hasGlobs) { $out.Add("alwaysApply: false") } else { $out.Add("alwaysApply: true") }
    }
    return "---`n" + ($out -join "`n") + "`n---`n" + $mark + $body
}

# True when the .mdc text was created by this fan-out: the line right after its
# frontmatter starts with $cursorFanoutMarker. Parity: cursor_rule_is_fanout
# in setup-user-cursor.sh.
function Test-CursorFanoutRule([string]$Text) {
    $t = $Text
    if ($t.Length -gt 0 -and $t[0] -eq [char]0xFEFF) { $t = $t.Substring(1) }
    $t = $t -replace "`r`n", "`n"
    # Frontmatter lines may not be "---": the marker must follow the FIRST closing ---
    $pattern = '\A---[ \t]*\n(?:(?!---[ \t]*\n)[^\n]*\n)*---[ \t]*\n' + [regex]::Escape($cursorFanoutMarker)
    return [regex]::IsMatch($t, $pattern)
}

# The rules manifest (deploy-harness section 5b, PR #100 contract) is read with
# the lib's Read-RulesManifest (@{ Status; Rules; Invalid }; throws when it
# cannot be read); names are filtered with Get-RuleNameKind and compared with
# OrdinalIgnoreCase HashSets (aitools-lib.ps1; FAN-PLAN F1).

# Check a converted .mdc the way Cursor parses it: Cursor splits the whole file
# on "---" and takes the first non-empty piece as the frontmatter, so a "---"
# inside a frontmatter value moves the rest of it into the body. The converter
# always writes alwaysApply, so a parsed frontmatter without it means Cursor
# would misread the rule. Returns a reason, or "" when the text is fine.
# Parity: cursor_rule_check in setup-user-cursor.sh.
function Test-CursorRuleParse([string]$Text) {
    $parts = @(($Text -replace '^\s+', '') -split '---' | Where-Object { $_.Length -gt 0 })
    $fm = if ($parts.Count -gt 0) { $parts[0] } else { "" }
    if ($fm -cmatch '(?m)^alwaysApply:') { return "" }
    return "Cursor would not see alwaysApply in its frontmatter (a --- inside a frontmatter value?)"
}

$rulesManifest = Join-Path $harnessRulesDir ".aitools-rules-manifest"
$userPrefsSrc = Join-Path $env:USERPROFILE ".aitools\instructions\USER.md"
$cursorInstalled = Test-Path -LiteralPath $cursorDir -PathType Container

# --- 4a. Safe one-time cleanup of zombie %USERPROFILE%\.cursor\AGENTS.md relay section ---
# Runs only when %USERPROFILE%\.cursor exists. Uses one line-anchored regex for
# both detection and stripping: matches line-start "## Agent relay channel" or
# line-start "*Canonical source: `.aitools/channel/relay.md`" (backticked or
# unbackticked). Only when matched: backs up AGENTS.md (verified byte-identical
# copy with collision suffix) and strips from the matched line through EOF
# (deleting the file if empty after stripping). User-owned AGENTS.md without
# line-start relay markers (including mid-line mentions) is left 100% untouched.
if ($cursorInstalled) {
    $zombieAgentsMd = Join-Path $cursorDir "AGENTS.md"
    if (Test-Path -LiteralPath $zombieAgentsMd -PathType Leaf) {
        $zItem = $null
        try {
            $zItem = Get-Item -LiteralPath $zombieAgentsMd -ErrorAction Stop
        } catch {
            Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" (Get-AitErrorReason -ErrorRecord $_)
        }
        if ($null -ne $zItem -and -not $zItem.LinkType) {
            $zRaw = $null
            try {
                $zRaw = [System.IO.File]::ReadAllText($zombieAgentsMd, [System.Text.UTF8Encoding]::new($false))
            } catch {
                Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" (Get-AitErrorReason -ErrorRecord $_)
            }
            if ($null -ne $zRaw) {
                $zNorm = ($zRaw -replace '^\uFEFF', '') -replace "`r`n", "`n"
                $zPattern = '(?ms)^(?:## Agent relay channel\b|\*Canonical source: \x60?\.aitools/channel/relay\.md\x60?)[^\n]*(?:\n.*)?\z'
                if ([regex]::IsMatch($zNorm, $zPattern)) {
                    $zKept = [regex]::Replace($zNorm, $zPattern, '')
                    $zKept = $zKept -replace '[ \t\n]+\z', ''
                    $zHasContent = ($zKept -match '\S')
                    if ($DryRun) {
                        if ($zHasContent) {
                            Log "[DRY RUN] Would back up and strip Agent relay channel section from $zombieAgentsMd"
                        } else {
                            Log "[DRY RUN] Would back up and remove zombie $zombieAgentsMd (relay-only)"
                        }
                    } else {
                        $zTs = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHHmmssZ')
                        $zBak = "$zombieAgentsMd.bak.$zTs"
                        $zBn = 1
                        while (Test-Path -LiteralPath $zBak) {
                            $zBn++
                            $zBak = "$zombieAgentsMd.bak.${zTs}-${zBn}"
                        }
                        $zBakOk = $false
                        try {
                            Copy-Item -LiteralPath $zombieAgentsMd -Destination $zBak -Force -ErrorAction Stop
                            if ((Test-Path -LiteralPath $zBak -PathType Leaf) -and [Linq.Enumerable]::SequenceEqual([System.IO.File]::ReadAllBytes($zombieAgentsMd), [System.IO.File]::ReadAllBytes($zBak))) {
                                $zBakOk = $true
                            } else {
                                Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "backup failed: $zBak missing or different after copy"
                            }
                        } catch {
                            Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "backup failed: $(Get-AitErrorReason -ErrorRecord $_)"
                        }
                        if ($zBakOk) {
                            Log "Backed up $zombieAgentsMd"
                            if (-not $zHasContent) {
                                try {
                                    Remove-Item -LiteralPath $zombieAgentsMd -Force -ErrorAction Stop
                                    if (Test-Path -LiteralPath $zombieAgentsMd) {
                                        Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" "still present after Remove-Item"
                                    } else {
                                        Log "Removed zombie $zombieAgentsMd (relay-only; backup kept)"
                                    }
                                } catch {
                                    Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" (Get-AitErrorReason -ErrorRecord $_)
                                }
                            } else {
                                $zTmp = Join-Path $cursorDir (".agents-strip." + [Guid]::NewGuid().ToString("N"))
                                try {
                                    [System.IO.File]::WriteAllText($zTmp, ($zKept + "`n"), [System.Text.UTF8Encoding]::new($false))
                                    Move-Item -LiteralPath $zTmp -Destination $zombieAgentsMd -Force -ErrorAction Stop
                                    Log "Stripped Agent relay channel section from $zombieAgentsMd (backup kept)"
                                } catch {
                                    if (Test-Path -LiteralPath $zTmp) {
                                        try { Remove-Item -LiteralPath $zTmp -Force -ErrorAction Stop } catch { LogDetail "cursor rules: could not remove temp file ${zTmp}: $_" }
                                    }
                                    Write-AitError "cursor rules" "cannot clean zombie ~/.cursor/AGENTS.md" (Get-AitErrorReason -ErrorRecord $_)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

$hasUserPrefs = $cursorInstalled -and (Test-Path -LiteralPath $userPrefsSrc -PathType Leaf)
$rulesGo = $false
$hasHarnessRules = $false
$entries = @()
if (-not $cursorInstalled) {
    Log "$cursorDir not found -- skipping"
    Write-Summary "OK" "cursor rules" "n/a (not installed)"
} elseif (-not (Test-Path -LiteralPath $harnessRulesDir -PathType Container)) {
    if ($hasUserPrefs) {
        Log "No harness rules at $harnessRulesDir -- deploying user-preferences.mdc only"
        $rulesGo = $true
    } else {
        Log "No harness rules at $harnessRulesDir (deploy-harness has not run) -- skipping"
        Write-Summary "OK" "cursor rules" "n/a (no harness rules)"
    }
} else {
    try {
        $entries = @(Get-ChildItem -LiteralPath $harnessRulesDir -ErrorAction Stop)
        # Ordinal order, as the .sh (LC_ALL=C sort): Sort-Object compares by culture
        # (a.md before A.md), the .sh glob by LC_COLLATE, so they could disagree
        [Array]::Sort($entries, [Comparison[object]]{ param($x, $y) [string]::CompareOrdinal($x.Name, $y.Name) })
        $hasHarnessRules = $true
        $rulesGo = $true
    } catch {
        Write-AitError "cursor rules" "cannot read harness rules" (Get-AitErrorReason -ErrorRecord $_)
    }
}

# Rules manifest: the retired names (pruned) and the names Cursor expects.
# Without one (deploy-harness before PR #100) every rule is fanned out and none
# is removed, as setup-user-claude does (FAN-PLAN Q3).
$manifestFailed = $false   # unreadable: one error, and a failed tracker item
$listedNames = New-Object System.Collections.Generic.List[string]    # manifest names not retired
$retiredNames = New-Object System.Collections.Generic.List[string]
$retiredSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
# Invalid manifest lines or a listed rule with no file: one ACTION row (as the
# skills fan-out writes for its manifest)
$rulesNeedRebuild = $false
$rulesRebuildHint = "Run aitools to rebuild ~/.aitools/rules and its manifest"
if ($rulesGo -and $hasHarnessRules) {
    # Absent only when nothing is at the path: a directory or a dangling link
    # there (Test-Path is true for one on pwsh 7) goes to the reader, which
    # reports it as unreadable
    if (-not (Test-Path -LiteralPath $rulesManifest)) {
        Log "No rules manifest at $rulesManifest -- every rule fanned out, none removed"
    } else {
        $manifest = $null
        try {
            $manifest = Read-RulesManifest $rulesManifest
        } catch {
            Write-AitError "cursor rules" "cannot read rules manifest" (Get-AitErrorReason -ErrorRecord $_)
            Log "every rule fanned out, none removed"
            $manifestFailed = $true
        }
        if ($manifest -and $manifest.Status -eq "header-bad") {
            LogDetail "rules manifest ${rulesManifest}: the first line is not `"$rulesManifestHeader`""
            Write-AitAction "cursor rules" "bad rules manifest header -- run: aitools (every rule fanned out, none removed)" $rulesRebuildHint
        } elseif ($manifest) {
            foreach ($bad in $manifest.Invalid) {
                $rulesNeedRebuild = $true
                Write-AitWarn "cursor rules" "rules manifest line ignored: $bad -- run: aitools"
            }
            foreach ($r in $manifest.Rules) {
                if ($r.Source -ceq "retired") {
                    $retiredNames.Add($r.Name); [void]$retiredSet.Add($r.Name)
                } else {
                    $listedNames.Add($r.Name)
                }
            }
        }
    }
}

# Source files: every *.md in .aitools\rules (flat, the deploy-harness
# contract) that the manifest does not retire. Hidden files are skipped.
$ruleSources = @()
$foundSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$ruleBroken = @()   # dangling symlinks: reported as failed in the deploy loop
if ($rulesGo) {
    if ($hasHarnessRules) {
    foreach ($entry in $entries) {
        # Contract (S3-Harness correction): only *.md rules; *.bak.* are the
        # backups Deploy-ManagedFile leaves next to updated harness files.
        # Case-insensitive (commander decision 2026-10-22).
        $kind = Get-RuleNameKind $entry.Name
        if ($kind -eq "backup" -or $kind -eq "hidden") { continue }
        if ($kind -ne "rule") {
            Log "Ignoring non-rule file in harness rules: $($entry.Name) (only *.md is fanned out)"
            continue
        }
        if ($retiredSet.Contains($entry.Name)) {
            Log "Not fanned out: $($entry.Name) (retired in the rules manifest)"
            continue
        }
        [void]$foundSet.Add($entry.Name)
        if ($entry.LinkType) {
            # Test-Path is true for a dangling link on pwsh 7; check the final target
            $linkOk = $false
            try {
                $linkOk = [bool]$entry.ResolveLinkTarget($true).Exists
            } catch {
                LogDetail "cursor rules: cannot resolve the link $($entry.FullName): $_"
                $linkOk = $false
            }
            if (-not $linkOk) { $ruleBroken += $entry.Name; continue }
        }
        if ($entry.PSIsContainer) { Log "Ignoring non-file in harness rules: $($entry.Name)"; continue }
        $ruleSources += $entry
    }

    # A rule the manifest lists (not retired) with no file: nothing to fan out
    foreach ($name in $listedNames) {
        if (-not $foundSet.Contains($name)) {
            $rulesNeedRebuild = $true
            Write-AitWarn "cursor rules" "not fanned out: $name is in the rules manifest but not in $harnessRulesDir -- run: aitools"
        }
    }
    if ($rulesNeedRebuild) { Write-Summary "ACTION" "" $rulesRebuildHint }
    }  # $hasHarnessRules

    if ($ruleSources.Count -eq 0 -and $ruleBroken.Count -eq 0 -and $retiredNames.Count -eq 0 -and -not $hasUserPrefs) {
        Log "No rules in $harnessRulesDir -- skipping"
        # An unreadable manifest already recorded this tool's error
        if (-not $manifestFailed) { Write-Summary "OK" "cursor rules" "n/a (no harness rules)" }
        $rulesGo = $false
    } elseif ($DryRun) {
        # The dry run previews the error the real run reports: something that
        # is not a directory where .cursor\rules goes
        if ((Test-Path -LiteralPath $cursorRulesDir) -and -not (Test-Path -LiteralPath $cursorRulesDir -PathType Container)) {
            Write-AitError "cursor rules" "cannot create rules dir" "$cursorRulesDir is not a directory (dry run)"
            $rulesGo = $false
        }
    } else {
        Backup-Dir -DirPath $cursorRulesDir
        if (-not (Test-Path -LiteralPath $cursorRulesDir -PathType Container)) {
            $mkdirError = ""
            try {
                New-Item -ItemType Directory -Path $cursorRulesDir -Force -ErrorAction Stop | Out-Null
            } catch {
                $mkdirError = "$_"
            }
            # New-Item -Force can return without an error when a file is in
            # the way: check the result (parity with mkdir -p in the .sh)
            if (-not (Test-Path -LiteralPath $cursorRulesDir -PathType Container)) {
                if (-not $mkdirError) { $mkdirError = "$cursorRulesDir is not a directory" }
                Write-AitError "cursor rules" "cannot create rules dir" $mkdirError
                $rulesGo = $false
            }
        }
    }
}

if ($rulesGo) {
    Initialize-DeployTracker
    $errorsBeforeCursorRules = $errors
    if ($manifestFailed) {
        Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName ".aitools-rules-manifest"
    }
    # Each failed item below is one error record (Write-AitError "cursor rules"
    # "failed: <item>" <cause>) and one tracker DETAIL item; the tracker's OK
    # status counts them, with no aggregate error record (logging.md 8.3)
    foreach ($brokenName in $ruleBroken) {
        Write-AitError "cursor rules" "failed: $brokenName" "dangling symlink in $harnessRulesDir"
        Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $brokenName
    }

    # Deploy loop. [x]abort exits 2 from the library here: no "cursor rules" row
    # is written, and the calling installer or aitools loop records
    # "script failed (exit 2)".
    $ruleDests = New-Object System.Collections.Generic.List[string]       # deployed names
    $ruleDestsLc = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($src in $ruleSources) {
        $ruleBase = $src.Name
        # Get-RuleNameKind matched *.md case-insensitively: drop the last 3 characters
        $destName = $ruleBase.Substring(0, $ruleBase.Length - 3) + ".mdc"

        # Two sources mapping to one target (names that differ only in case,
        # possible on a case-sensitive file system): the first wins
        if ($ruleDestsLc.Contains($destName)) {
            Write-AitError "cursor rules" "failed: $ruleBase" "$destName was already deployed from a harness rule whose name differs only in case"
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $ruleBase
            continue
        }
        $ruleDests.Add($destName)
        [void]$ruleDestsLc.Add($destName)

        try {
            $raw = [System.IO.File]::ReadAllText($src.FullName, [System.Text.UTF8Encoding]::new($false))
        } catch {
            Write-AitError "cursor rules" "failed: $ruleBase" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $destName
            continue
        }
        $ruleContent = ConvertTo-CursorRule $raw $ruleBase
        if (-not $ruleContent) {
            Write-AitError "cursor rules" "failed: $ruleBase" "empty after conversion (nothing written)"
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $destName
            continue
        }

        $result = Deploy-ManagedFile -Content $ruleContent -DestPath (Join-Path $cursorRulesDir $destName) `
            -ToolName "cursor rules" -ItemName $destName -AdoptPath ""
        switch ($result) {
            { $_ -in @("created", "updated", "verified", "skipped", "failed") } {
                # The library wrote (or left) LOCAL and recorded a failed or
                # skipped file once; the tracker counts every outcome.
            }
            "accept & adopt" {
                # Not reachable: adopt is not offered without an adopt target
                Write-AitError "cursor rules" "failed: $destName" "unexpected accept & adopt (no adopt target)"
            }
            default {
                Write-AitError "cursor rules" "failed: $destName" "unexpected deploy result: $result"
                $result = "failed"
            }
        }
        Record-DeployOutcome -Outcome $result -ToolName "cursor rules" -ItemName $destName
    }

    # RFI e7bd-16: deploy %USERPROFILE%\.aitools\instructions\USER.md -> .cursor\rules\user-preferences.mdc
    # (alwaysApply: true) so Cursor receives user-level preferences alongside harness rules.
    if ($hasUserPrefs) {
        $prefDest = "user-preferences.mdc"
        if ($ruleDestsLc.Contains($prefDest)) {
            Write-AitError "cursor rules" "failed: USER.md" "$prefDest was already deployed from a harness rule"
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName "USER.md"
        } else {
            $ruleDests.Add($prefDest)
            [void]$ruleDestsLc.Add($prefDest)
            $prefRaw = $null
            try {
                $prefRaw = [System.IO.File]::ReadAllText($userPrefsSrc, [System.Text.UTF8Encoding]::new($false))
            } catch {
                Write-AitError "cursor rules" "failed: USER.md" (Get-AitErrorReason -ErrorRecord $_)
                Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $prefDest
            }
            if ($null -ne $prefRaw) {
                $prefContent = ConvertTo-CursorRule $prefRaw ""
                if (-not $prefContent) {
                    Write-AitError "cursor rules" "failed: USER.md" "empty after conversion (nothing written)"
                    Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $prefDest
                } else {
                    $prefResult = Deploy-ManagedFile -Content $prefContent -DestPath (Join-Path $cursorRulesDir $prefDest) `
                        -ToolName "cursor rules" -ItemName $prefDest -AdoptPath ""
                    switch ($prefResult) {
                        { $_ -in @("created", "updated", "verified", "skipped", "failed") } { }
                        "accept & adopt" {
                            Write-AitError "cursor rules" "failed: $prefDest" "unexpected accept & adopt (no adopt target)"
                            $prefResult = "failed"
                        }
                        default {
                            Write-AitError "cursor rules" "failed: $prefDest" "unexpected deploy result: $prefResult"
                            $prefResult = "failed"
                        }
                    }
                    Record-DeployOutcome -Outcome $prefResult -ToolName "cursor rules" -ItemName $prefDest
                }
            }
        }
    }

    # Prune: a retired rule must not stay loaded in Cursor. Its .mdc is removed
    # (backup kept) only when this fan-out created it: the aitools-fanout
    # marker, or, for a file deployed before the marker existed (PR #87), the
    # same content as the conversion of the harness copy or of a backup
    # deploy-harness left beside it. Any other file of that name may be the
    # user's own: kept, with a warning.
    $rmKept = New-Object System.Collections.Generic.List[string]   # retired names kept (not created by the fan-out)
    foreach ($rmName in $retiredNames) {
        $rmDest = $rmName.Substring(0, $rmName.Length - 3) + ".mdc"
        # Deployed this run from a rule whose name differs only in case
        if ($ruleDestsLc.Contains($rmDest)) { continue }
        # The .mdc in .cursor\rules, found case-insensitively (a case-sensitive
        # file system may hold Gone.mdc for the manifest's gone.md), reported
        # under its on-disk name; a regular file or a link to one, as the .sh's
        # [ -f ] (a dangling link is skipped). As setup-user-claude's retired prune
        $rmPath = ""
        if (-not (Test-Path -LiteralPath $cursorRulesDir -PathType Container)) { continue }
        try {
            foreach ($f in @([System.IO.Directory]::GetFiles($cursorRulesDir) | Sort-Object -CaseSensitive)) {
                if (-not [string]::Equals([System.IO.Path]::GetFileName($f), $rmDest, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                if ((Get-FanoutEntryType -Path $f -Follow) -eq "file") { $rmPath = $f; break }
            }
        } catch {
            # The .sh glob matches nothing in a directory it cannot list: detail only
            LogDetail "cursor rules: cannot list $cursorRulesDir for retired rule ${rmName}: $_"
        }
        if (-not $rmPath) { continue }
        $rmDest = [System.IO.Path]::GetFileName($rmPath)
        try {
            $rmText = [System.IO.File]::ReadAllText($rmPath, [System.Text.UTF8Encoding]::new($false))
        } catch {
            Write-AitError "cursor rules" "retired rule $rmDest not removed" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $rmDest
            continue
        }
        $rmWhy = ""
        if (Test-CursorFanoutRule $rmText) {
            $rmWhy = "aitools-fanout marker"
        } else {
            # No marker (a PR #87 file): compare with the conversion of the
            # harness copy and of each backup deploy-harness left beside it
            # (it backs a rule up when it updates or retires it), so a rule
            # edited or retired since the #87 run is still recognised
            $rmCands = New-Object System.Collections.Generic.List[string]
            $rmCands.Add((Join-Path $harnessRulesDir $rmName))
            try {
                $rmBaks = @([System.IO.Directory]::GetFiles($harnessRulesDir) |
                    Where-Object { [System.IO.Path]::GetFileName($_).StartsWith("$rmName.bak.", [System.StringComparison]::Ordinal) } |
                    Sort-Object -Property { [System.IO.Path]::GetFileName($_) } -CaseSensitive)
                foreach ($b in $rmBaks) { $rmCands.Add($b) }
            } catch {
                LogDetail "cursor rules: cannot list backups of $rmName in ${harnessRulesDir}: $_"
            }
            foreach ($rmCand in $rmCands) {
                if (-not (Test-Path -LiteralPath $rmCand -PathType Leaf)) { continue }
                try {
                    $rmLegacy = ConvertTo-CursorRule ([System.IO.File]::ReadAllText($rmCand, [System.Text.UTF8Encoding]::new($false)))
                } catch {
                    LogDetail "cursor rules: cannot read $rmCand for the content check: $_"
                    continue
                }
                # Compared as bash compares them: trailing newlines dropped
                if ($rmLegacy -and ($rmLegacy -replace '\n+\z', '') -ceq ($rmText -replace '\n+\z', '')) {
                    $rmWhy = "same content as the conversion of $([System.IO.Path]::GetFileName($rmCand))"
                    break
                }
            }
        }
        if (-not $rmWhy) {
            # Kept (it may be the user's own file), but Cursor still loads it
            Write-AitWarn "cursor rules" "kept ${rmDest}: the rules manifest retires $rmName, but the fan-out did not create it -- delete it if it is an old fan-out copy"
            $rmKept.Add($rmDest)
            continue
        }
        if ($DryRun) {
            Log "[DRY RUN] Would back up and remove $rmDest (retired rule; $rmWhy)"
            continue
        }
        # The file is removed only with a backup, so this script makes its own
        # copy (not Backup-File, which warns and proceeds): one failure is one
        # error (the G3 rule for retired-rule backups). -LiteralPath: names with
        # [ ] * ? are backed up too. Belt and braces: the copy must exist and
        # hold the same text (a copy that reports success without writing must
        # not lose the file). Parity: setup-user-cursor.sh.
        $rmBak = "$rmPath.bak.$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHHmmssZ'))"
        try {
            Copy-Item -LiteralPath $rmPath -Destination $rmBak -Force -ErrorAction Stop
        } catch {
            Write-AitError "cursor rules" "retired rule $rmDest not removed" "backup failed: $(Get-AitErrorReason -ErrorRecord $_)"
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $rmDest
            continue
        }
        if (-not (Test-Path -LiteralPath $rmBak -PathType Leaf) -or (Test-FanoutTextEqual $rmPath $rmBak) -ne 0) {
            Write-AitError "cursor rules" "retired rule $rmDest not removed" "backup failed: $rmBak missing or different after the copy"
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $rmDest
            continue
        }
        Log "Backed up $rmPath"
        try {
            Remove-Item -LiteralPath $rmPath -Force -ErrorAction Stop
        } catch {
            Write-AitError "cursor rules" "cannot remove retired rule $rmDest" (Get-AitErrorReason -ErrorRecord $_)
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $rmDest
            continue
        }
        if (Test-Path -LiteralPath $rmPath) {
            Write-AitError "cursor rules" "cannot remove retired rule $rmDest" "still present after Remove-Item"
            Record-DeployOutcome -Outcome "failed" -ToolName "cursor rules" -ItemName $rmDest
            continue
        }
        Log "Removed $rmDest (retired rule; $rmWhy; backup kept)"
        Record-DeployOutcome -Outcome "removed" -ToolName "cursor rules" -ItemName $rmDest
    }
    if ($rmKept.Count -gt 0) {
        Write-Summary "ACTION" "" "Cursor still loads retired rules in ~/.cursor/rules: $($rmKept -join ', ') -- delete them unless you wrote them"
    }

    if ($DryRun) {
        # Each error of the fan-out already recorded its own error record
        Write-Summary "OK" "cursor rules" "dry run (no files written)"
    } else {
        # Preserved: files in .cursor\rules not produced from .aitools\rules
        $destEntries = @()
        try {
            $destEntries = @(Get-ChildItem -LiteralPath $cursorRulesDir -File -ErrorAction Stop)
            # Ordinal order, as the .sh (LC_ALL=C sort): Sort-Object compares by culture
            # (a.md before A.md), the .sh glob by LC_COLLATE, so they could disagree
            [Array]::Sort($destEntries, [Comparison[object]]{ param($x, $y) [string]::CompareOrdinal($x.Name, $y.Name) })
        } catch {
            # Detail only (the .sh glob matches nothing in an unlistable directory)
            LogDetail "cursor rules: cannot list $cursorRulesDir for the preserved report: $_"
        }
        foreach ($existing in $destEntries) {
            if ($existing.Name -like "*.bak.*") { continue }
            if (-not $ruleDestsLc.Contains($existing.Name)) {
                Log "Preserved unmanaged rule: $($existing.Name)"
                Record-DeployOutcome -Outcome "preserved" -ToolName "cursor rules" -ItemName $existing.Name
            }
        }

        # Post-write validation: non-empty, and a .mdc starts with frontmatter
        foreach ($destName in $ruleDests) {
            $destPath = Join-Path $cursorRulesDir $destName
            # Skipped unless a regular file or a link to one, as the .sh's [ -f ]:
            # Test-Path -PathType Leaf and File.Exists are true for a dangling
            # link on pwsh 7, whose failed deploy is already reported
            $destType = "missing"
            try {
                $destType = Get-FanoutEntryType -Path $destPath -Follow
            } catch {
                LogDetail "cursor rules: cannot stat ${destPath}: $_"
            }
            if ($destType -ne "file") { continue }
            $item = Get-Item -LiteralPath $destPath
            if ($item.Length -eq 0) {
                Write-AitError "cursor rules" "validation failed: $destName" "empty after deploy"
                continue
            }
            try {
                $deployed = [System.IO.File]::ReadAllText($destPath)
            } catch {
                Write-AitError "cursor rules" "validation failed: $destName" (Get-AitErrorReason -ErrorRecord $_)
                continue
            }
            if (-not $deployed.TrimStart([char]0xFEFF).StartsWith("---")) {
                Write-AitError "cursor rules" "validation failed: $destName" "no frontmatter (Cursor skips it)"
            } else {
                # Check each deployed rule as Cursor parses it (warn: the
                # rule is deployed but Cursor would misread its frontmatter)
                $parseProblem = Test-CursorRuleParse $deployed
                if ($parseProblem) {
                    LogDetail "${destName}: $parseProblem"
                    Write-AitAction "cursor rules" "${destName}: Cursor would misread its frontmatter -- fix the source rule" "Fix the frontmatter of $($destName -replace '\.mdc$', '.md') in its harness source (a --- inside a frontmatter value)"
                }
            }
        }

        # The tracker writes the OK status (its counts include "N failed";
        # with only retired names, none of them here, its own text "n/a
        # (nothing to deploy)", as the skills fan-out writes); every failure,
        # validation included, is already its own error record
        Write-DeployTrackerSummary -ToolName "cursor rules"
        if ($script:dtFailed -eq 0 -and $errors -eq $errorsBeforeCursorRules) {
            LogOk "Cursor rules: $($script:deployTrackerText), $($script:dtPreserved) preserved in $cursorRulesDir"
        } else {
            Log "Cursor rules: $($script:deployTrackerText), $($script:dtPreserved) preserved in $cursorRulesDir"
        }
    }
}

# --- 5. User skills fan-out: .aitools\skills -> .cursor\skills ---
# Presence-guarded on %USERPROFILE%\.cursor and gated strictly to cursor-cloud
# (RFI e7bd-17): Windows is always local (Test-CursorCloud is $false), where
# Cursor reads ~/.agents/skills/ (managed by setup-user-agents.ps1). The old
# aitools copies an earlier fan-out left in .cursor\skills are duplicates: they
# are backed up beside .cursor\skills and removed (Invoke-LocalSkillsPrune, RFI
# d8de-3); user skills, symlinks and copies the user changed stay.
# Parity: step 5 in setup-user-cursor.sh.

Log "Step 5: Cursor user skills"
if (-not $cursorInstalled) {
    Log "$cursorDir not found -- skipping"
    Write-Summary "OK" "cursor skills" "n/a (not installed)"
} else {
    Log "Cursor skills fan-out skipped on local (Cursor uses ~/.agents/skills)"
    Invoke-LocalSkillsPrune -ToolName "cursor skills" -DestDir (Join-Path $cursorDir "skills")
    Write-Summary "OK" "cursor skills" "n/a (uses ~/.agents/skills)"
}


# --- 6. Grok Build config.toml ---
# Presence-guarded independently on $grokDir ($env:GROK_HOME or %USERPROFILE%\.grok):
# never creates .grok when absent. When present, merges managed fleet defaults
# ([compat.cursor] {rules,agents,skills,hooks,mcps} = false) + profile.json
# grok.config via Invoke-TomlConfigMerge (aitools-lib.ps1).
# Rows use the tool name "grok config". Parity: step 6 in setup-user-cursor.sh.
Log "Step 6: Grok Build config.toml"

if (-not [string]::IsNullOrEmpty($env:GROK_HOME)) {
    $grokDir = $env:GROK_HOME.TrimEnd('/', '\')
} else {
    $grokHomeDir = $env:USERPROFILE
    if ([string]::IsNullOrEmpty($grokHomeDir)) { $grokHomeDir = $env:HOME }
    $grokDir = Join-Path $grokHomeDir ".grok"
}
$grokTarget = Join-Path $grokDir "config.toml"
$grokDefaultsJson = '{"compat":{"cursor":{"rules":false,"agents":false,"skills":false,"hooks":false,"mcps":false}}}'

if (-not (Test-Path -LiteralPath $grokDir -PathType Container)) {
    Log "Grok Build directory $grokDir not found -- skipping"
    Write-Summary "OK" "grok config" "n/a (not installed)"
} else {
    $urpRc = Resolve-UserRepoPath
    $grokProfile = ""
    if ($urpRc -eq 0) {
        $grokProfile = Join-Path $script:AitLibUserRepoPath "profile.json"
    } elseif ($urpRc -eq 1) {
        Log "No dotprofile -- applying managed Grok Build fleet defaults to $grokTarget"
    } else {
        Log "Dotprofile unresolved (resolver error above) -- $grokTarget not merged"
    }

    if ($urpRc -eq 0 -or $urpRc -eq 1) {
        $merge = Invoke-TomlConfigMerge -ProfilePath $grokProfile -TargetPath $grokTarget -DryRun:([bool]$DryRun) -ProfileKey "grok.config" -DefaultsJson $grokDefaultsJson -LogLabel "grok config"
        $grokStatus = [string]$merge.Status
        $grokApplied = ($grokStatus -ceq "created" -or $grokStatus -ceq "updated")
        foreach ($grokLine in @($merge.Lines)) {
            if (-not $grokLine) { continue }
            if ($grokLine.StartsWith("WARN: ", [StringComparison]::Ordinal)) {
                Write-AitWarn "grok config" $grokLine.Substring(6)
            } elseif ($grokApplied -and $grokLine.StartsWith("CHANGED: ", [StringComparison]::Ordinal)) {
                Write-Summary "DETAIL" "grok config" $grokLine.Substring(9)
            } elseif ($grokApplied -and $grokLine.StartsWith("ADDED: ", [StringComparison]::Ordinal)) {
                Write-Summary "DETAIL" "grok config" $grokLine.Substring(7)
            }
        }
        if ($grokStatus -ceq "created") {
            if ($DryRun) {
                Log "[DRY RUN] Would create $grokTarget"
                Write-Summary "OK" "grok config" "dry-run: would create"
            } else {
                LogOk "Created: $grokTarget"
                Write-Summary "OK" "grok config" "created"
            }
        } elseif ($grokStatus -ceq "updated") {
            if ($DryRun) {
                Log "[DRY RUN] Would update $grokTarget"
                Write-Summary "OK" "grok config" "dry-run: would update"
            } else {
                LogOk "Updated: $grokTarget"
                Write-Summary "OK" "grok config" "updated"
            }
        } elseif ($grokStatus -ceq "unchanged") {
            LogOk "Already up to date: $grokTarget"
            Write-Summary "OK" "grok config" "verified"
        } elseif ($grokStatus -ceq "n/a") {
            Log "No grok.config in profile: $grokTarget not merged"
            Write-Summary "OK" "grok config" "n/a (no grok.config)"
        } elseif ($grokStatus.StartsWith("error-", [StringComparison]::Ordinal)) {
            $grokReason = [string]$merge.Reason
            if ([string]::IsNullOrEmpty($grokReason)) { $grokReason = "unknown error" }
            Write-AitError "grok config" "config.toml not merged" $grokReason
        } else {
            $shown = $grokStatus
            if ([string]::IsNullOrEmpty($shown)) { $shown = "nothing" }
            Write-AitError "grok config" "config.toml not merged" "unexpected status: $shown"
        }
    }
}

# --- END cursor body (extracted by build-deploy) ---

# --- BEGIN exit (extracted by build-deploy) ---
if ($errors -gt 0) {
    Log "FAILED with $errors error(s). See log: $logFile" "error"
    exit 1
} elseif ($warnings -gt 0) {
    Log "COMPLETED with $warnings warning(s)" "warn"
    exit 0
} else {
    Log "COMPLETED successfully" "ok"
    exit 0
}
# --- END exit (extracted by build-deploy) ---
