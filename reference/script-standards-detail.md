# Script Standards -- Detail Reference

## Intent

### Purpose

Hold exact specifications, canonical code patterns, tool name tables, and
exemptions backing `.claude/rules/script-standards.md`.

### Scope

Log line format, exit footers, shared library helpers, library-style tools,
end-of-run summary, config/file reporting, external command error handling,
Python uv-first installs, post-install auth checks, anti-patterns, check script
requirements, grep/pipefail portability, build prerequisites, agentic invocation
patterns, and exemptions. NOT the high-level behavioral rule
(`.claude/rules/script-standards.md`).

### Audience

Agents and maintainers authoring, reviewing, or auditing reusable scripts in the
aitools repository.

Comprehensive reference for `.claude/rules/script-standards.md`.
Defines exact specifications, code patterns, and exemptions.

v1.1 (2026-12-31, mission `Me238-003-batch-b-docs`): the tool name table
follows Option AGY-Direct and the `~/.agents/skills/` fan-out. It replaces the
retired `antigravity plugin` row with `antigravity agents` and
`antigravity rules`, redefines `antigravity skills` as the `skills.json`
`"exclude"` guard, adds `agents skills`, states the `cursor-cloud` gate and
the local removal in `cursor skills`, and drops the retired `relay sync` row.
The earlier text carried no version line.
v1.2 (2026-12-31, mission `Me238-002-md013-alias`): the `aitools config` row
names installer Step 12, not Step 5, as the step that relays the config
writer, as both installers log it.

## Log line format

Every log line must follow this format:

```text
[timestamp] [script-name] [level] message
```

- **Timestamp**: UTC with Z suffix -- `date -u +%Y-%m-%dT%H:%M:%SZ` (bash) /
  `.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")` (PS1)
- **Script name**: set by `logging_init` / `Initialize-Logging`
- **Level**: one of `info`, `ok`, `warn`, `error`, `detail`

### Console colors

| Level | Bash ANSI | PS1 `-ForegroundColor` |
|-------|-----------|----------------------|
| `error` | `\033[31m` (red) | `Red` |
| `warn` | `\033[33m` (yellow) | `Yellow` |
| `info` | (none) | (none) |
| `ok` | (none) | (none) |

### Log file

Log file output is plain text only -- no ANSI escape codes. The `log()`
function writes plain text to `$LOG_FILE` and colored text to the console
separately.

## Exit footer

Every reusable script ends with an exit footer that checks both error and
warning counters. The counts are the script's own (`@reference/logging.md` 8.3,
8.6): `WARNINGS` / `$warnings` holds only the warnings the script logged itself
(a relayed child's warnings stay the child's), and `ERRORS` / `$errors` holds
its own errors plus one for every relayed child that failed. When a relay
prints a child's footer line (`COMPLETED with ...`, `FAILED with ...`), it does
not count it.

### Bash

```bash
# --- Exit ---
if [ "$ERRORS" -gt 0 ]; then
    log "FAILED with $ERRORS error(s)" "error"
    exit 1
elif [ "$WARNINGS" -gt 0 ]; then
    log "COMPLETED with $WARNINGS warning(s)" "warn"
    exit 0
else
    log "COMPLETED successfully" "ok"
    exit 0
fi
```

### PowerShell

```powershell
# --- Exit ---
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
```

## Shared library (`scripts/aitools-lib.sh` / `.ps1`)

Single source of truth for common helpers. Sourced by all scripts at dev time.
`build-deploy.sh` inlines the content into deploy/ scripts for self-containment.
Check scripts source `check-lib.sh`/`.ps1` which in turn sources `aitools-lib.sh`/`.ps1`.

### Contents

| Function | Bash | PowerShell | Purpose |
|----------|------|-----------|---------|
| Platform detection | `AITOOLS_PLATFORM`, `IS_MACOS`, `IS_WINDOWS`, `IS_LINUX` | `$AitoolsPlatform` (built on `$IsWindows`/`$IsMacOS`/`$IsLinux`) | OS branching below the guard |
| Environment detection | `AITOOLS_ENVIRONMENT`, `is_claude_code_web`, `is_local_environment` | `$AitoolsEnvironment`, `Test-ClaudeCodeWeb`, `Test-LocalEnvironment` | Environment branches (`cross-platform.md` "Environment branches") |
| Environment skip row | `write_environment_skip` | `Write-EnvironmentSkip` | OK row `n/a (<environment>)` + reason in the log |
| Log directory | `AITOOLS_LOG_DIR` | via `Initialize-Logging` | Platform-aware log path |
| `display_path` | `display_path()` | (not needed) | cygpath wrapper for Windows |
| Config reader | `read_config_key()` | `ReadConfigKey` | JSON key extraction (BOM-safe) |
| Module-level counters | `ERRORS=0`, `WARNINGS=0` | n/a (set in `Initialize-Logging`) | Safe defaults for scripts that source without `logging_init` |
| Logging init | `logging_init "name"` | `Initialize-Logging "name"` | Sets SCRIPT_NAME, LOG_DIR, LOG_FILE; resets ERRORS, WARNINGS |
| Standard logging | `log`/`log_ok`/`log_error`/`log_warn` | `Log`/`LogOk`/`LogError`/`LogWarn` | `[ts] [script] [level] msg` with console colors; `log_warn` / `log_error` also count and record under the script name (`@reference/logging.md` 8.2) |
| Warning and error helpers | `write_warn`, `write_action`, `write_error` | `Write-AitWarn`, `Write-AitAction`, `Write-AitError` | Log, count and record one warning (with an ACTION for `write_action`) or one error under a tool name (`@reference/logging.md` 8.2) |
| Error reason | `error_reason` | `Get-AitErrorReason` | One reason line from a failed command's output; logs the output as detail lines (`@reference/logging.md` 8.3) |
| Detail logging | `log_detail()` | `LogDetail` | File-only diagnostic logging (no console output) |
| Summary writer | `write_summary` | `Write-Summary` | 3-arg append of an OK, DETAIL or ACTION record, exactly as given ("Function definition") |
| Dotprofile and machine profile | `resolve_user_repo_path`, `resolve_machine_profile` (results `AITLIB_*`) | `Resolve-UserRepoPath`, `Resolve-MachineProfile` (results `$script:AitLib*`) | Wrappers around the native resolver `aitools-profile.sh` / `.ps1` (`@reference/user-repo.md` "Resolution"); never return 2 |
| Tool exceptions | `tool_exception_get`, `tool_exception_record` | `Get-ToolException`, `Set-ToolException` | Reader and writer of `toolExceptions` (`@reference/tool-support-decision-tree.md` section 8) |
| JSONL record and child relay | `jsonl_record`, `relay_child_log`, `run_child_relayed` | `Write-JsonlRecord`, `Send-ChildLog`, `Invoke-ChildRelayed`, `Invoke-NativeRelayed` | One escaped `deploy.jsonl` record; run a child (a setup script, or a native command from PowerShell), show its lines, mirror them to `deploy.jsonl`, count its warn and error lines to decide whether it failed; a failed child is one error of the parent (`@reference/logging.md` 8.3) |
| Summary renderer | `show_summary` | `Show-Summary` | The end-of-run panel (`@reference/logging.md` 8.5) |
| File backup | `backup_file()` | `Backup-File` | Timestamped backup with pruning |
| Dir backup | `backup_dir()` | `Backup-Dir` | Directory backup for managed files |
| JSON hashtable | n/a | `ConvertPSObjectToHashtable` | PSCustomObject to Hashtable (recursive, array-aware) |
| DETAIL emitter | `emit_merge_details()` | `Emit-MergeDetails` | Parse CHANGED: lines / emit DETAIL summary entries |
| AI invocation | `invoke_ai()`, `_ai_log()` | `Invoke-AI`, `Write-AiLog` | Generalized AI CLI wrapper with speed/permission tiers |
| JSON normalization | `SORT_KEYS_JS`, `normalize_json()` | `Normalize-JsonForComparison`, `ConvertTo-CanonicalObject` | Sorted-key JSON for deterministic comparison |
| Check logging init | `check_log_init()` | `CheckLogInit` | Sets check log paths + bridges aitools-lib logging vars |
| Check step functions | `step_pass`/`step_fail`/`step_warn`/`step_skip` | `StepPass`/`StepFail`/`StepWarn`/`StepSkip` | `[PASS]`/`[FAIL]`/`[WARN]`/`[SKIP]` with console colors |

### Usage

**Setup scripts** (standard):

Bash:

```bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/aitools-lib.sh"
logging_init "setup-toolname"
```

PowerShell:

```powershell
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "aitools-lib.ps1")
Initialize-Logging "setup-toolname"
```

**Entry points** load the lib as early as they can. `scripts/aitools` /
`aitools.ps1` source it once `repoPath` is known (only `--help`, `--version`
and a missing-repo clone run before it) and use its logging unchanged; warnings
found before it loads are logged right after (`@reference/logging.md` 8.1).
`aitools-install` sources the lib first and sets its jsonl option, so every
`log` / `Log` line also becomes a `deploy.jsonl` record through the lib's
`jsonl_record` / `Write-JsonlRecord` (escaped; one `AITOOLS_RUN_ID` for the
installer and its relayed children; an unwritable file is one warning, audit
A-16; `@reference/logging.md` section 3). `build-deploy.sh` sources the lib and
calls `logging_init "build-deploy"` like any setup script.

### Logging overrides (none: library options)

No script overrides the lib's logging functions, defines logging functions of
its own, or appends to a log or run summary file directly
(`@reference/logging.md` 8.1, which lists the writers that keep their own
logging until the unified-logging roadmap item, GitHub issue #187, is
implemented). A script that needs other logging behaviour sets a library
option, documented with `logging_init` / `Initialize-Logging` in
`scripts/aitools-lib.sh` / `.ps1`. `tests/logging/` checks that the entry
points define no log functions.

| Script | Option | Effect | Reason |
|--------|--------|--------|--------|
| `scripts/aitools-install` | jsonl option | every `log` / `Log` line is also one `deploy.jsonl` record | JSONL dual-format (human-readable + structured JSON); `@reference/logging.md` section 3 |
| `scripts/aitools-profile` | stderr console option | console lines go to stderr; the file line is unchanged | Library-style tool: stdout carries data only (see "Library-style tools"; `@reference/logging.md` section 7) |

`build-deploy.sh` sets no option: it logs through the lib like a setup script,
and the entry points run it through the relay (`run_child_relayed`,
`Invoke-NativeRelayed`) instead of appending its output to deploy.log.

**`log_detail` / `LogDetail`**: File-only logging for diagnostic content
(rejected merge output, verbose debugging, the output `error_reason` /
`Get-AitErrorReason` reads). It always writes to `$LOG_FILE` / `$logFile`,
whatever the console option.

**`_ai_log` / `Write-AiLog`**: File-only telemetry for `invoke_ai` /
`Invoke-AI`. Uses the same format as `log` / `Log` but writes only to
`$LOG_FILE` / `$logFile` (no console) and counts no error or warning. In bash
this prevents stdout pollution when `invoke_ai` output is captured via `$()`;
in both it keeps telemetry out of the AI-merge spinner row. The console options
do not affect them -- they always write directly to the log file.

### Library-style tools

A library-style tool is a script whose stdout is a data protocol read by other
scripts, not output for a person. Only the scripts in this table qualify;
adding one requires commander approval.

| Script | Protocol | Consumers |
|--------|----------|-----------|
| `scripts/aitools-profile.sh` / `.ps1` | `key<TAB>value` lines, then `warn<TAB>...` / `error<TAB>...` lines (or one JSON object with `--json`); exit 0 ok, 1 not found, 2 error, 3 refused, 4 refused (alias in use) | `aitools-lib` wrappers, `setup-user-config`, `aitools user init`, `build-deploy.sh`, generated `setup-user-claude` |
| `scripts/register-hooks.py` (Python 3.10+ stdlib; deployed to `~/.aitools/bin/register-hooks.py`) | Structured JSON summary written to `--summary-file <path>` (or stdout when omitted) with `harnesses`, `removed`, `actions`, `user_actions`, `warnings`, `errors`, and `dry_run`; exit 0 ok (warnings possible), 1 error | `scripts/setup-user-hooks.sh` / `.ps1` (unified multi-harness hook wrapper, `Q-HAK-2`) |

A library-style tool:

- MUST follow the block order (header, `set -euo pipefail`, source the lib +
  `logging_init`, OS guard) and the error-handling requirements like any
  reusable script.
- MUST NOT write log lines, summary records or ACTION items to stdout. It sets
  the lib's stderr console option, so its console lines go to stderr (row in
  "Logging overrides").
- MUST NOT call `write_summary` / `Write-Summary`, `write_warn`, `write_action`
  or `write_error` (or their PowerShell twins), and has no exit footer: it
  returns every warning and error to its caller as a `warn` / `error` protocol
  line, and the caller logs each at its level (`write_warn` / `log_warn`, or
  `write_error` with the returned line as the reason; `@reference/logging.md`
  section 7) and owns the records and the ERRORS / WARNINGS counters.
- MUST log every warning, error and exit code to deploy.log at `detail` level
  (`log_detail` / `LogDetail`), including paths that exit before the protocol
  is written (usage errors, internal engine errors, `snapshot`, `machine-id`,
  `hostname`): deploy.log keeps the reason even when a caller discards stderr.
- MAY print a short `aitools-profile: <reason>` line to stderr on those early
  exits (no protocol to carry it); it is in addition to the detail line, never
  instead of it.
- Exception: a guard that runs before the lib is loaded (the PowerShell 7
  version check) writes stderr only; nothing else can log there.

Its contract (commands, fields, exit codes) lives in the script header and in
`reference/user-repo.md` "Resolution"; changing it requires updating every
consumer in the table in the same change. How callers log what it returns:
`@reference/logging.md` "Library-style tools return diagnostics; callers log
them at level". (`scripts/register-hooks.py` is a cross-platform Python helper
rather than a bash/PS1 script sourcing `aitools-lib`, so it has no OS guard or
`logging_init`, but it follows the same separation of concerns: it writes no
`aitools-lib` summary records itself and returns structured JSON via
`--summary-file` so `scripts/setup-user-hooks.sh` / `.ps1` owns all `log*`,
`write_summary`, `write_warn`, and `write_error` reporting.)

## End-of-run summary

### Function definition

The canonical definitions of `write_summary` / `Write-Summary` and of the
warning and error helpers (`write_warn`, `write_action`, `write_error`,
`error_reason` / `Write-AitWarn`, `Write-AitAction`, `Write-AitError`,
`Get-AitErrorReason`) live in `scripts/aitools-lib.sh` / `.ps1`. All scripts
source the lib -- no inline copies. What each helper writes to deploy.log,
counts and records is specified in `@reference/logging.md` 8.2; this section
says when to use which.

`write_summary` / `Write-Summary` write OK, DETAIL and ACTION records only,
exactly as given: an OK record is never turned into a WARN, whatever the script
has counted. `write_summary WARN` / `ERROR` are retired: a warning is written
with `write_warn`, `write_action` or `log_warn`, an error with `write_error` or
`log_error`, and each of these logs, counts and records it in one call. The
order of a script's records changes no colour: a tool with a WARN or ERROR
record under its name is shown in yellow or red, and not in green
(`@reference/logging.md` 8.5).

### Summary file format

The run summary file, its record kinds (`OK`, `DETAIL`, `WARN`, `ERROR`,
`ACTION`), their fields and the reader rules are specified in
`@reference/logging.md` 8.4, and the panel drawn from it in 8.5. Scripts never
write the file directly: the helpers do. Legacy 3-field `ERROR|<name>|<text>`
records are still read, with an empty reason (8.4 reader rules).

### Tool name table

These are the canonical names for the `<tool>` / `<name>` field of a record
(`@reference/logging.md` 8.0, 8.4). Always use these exact strings. When no
tool is known, the record's name is the logging script's script name, the name
it passed to `logging_init` / `Initialize-Logging`: `log_warn` / `log_error`
record under it, and a helper given an empty TOOL uses it. Tool names and
script names share one namespace: a script whose name equals a tool name is
that tool.

| Tool name | Script(s) |
|-----------|-----------|
| `brew` | setup-brew (macOS install/`brew update`; Linux/Windows `n/a (<platform>)`) |
| `vercel cli` | setup-vercelcli |
| `modal cli` | setup-modal |
| `gh cli` | setup-gh-cli |
| `node.js` | aitools-install |
| `claude code` | aitools-install |
| `antigravity cli` | setup-antigravity |
| `antigravity` | setup-antigravity, setup-user-antigravity (not-installed `n/a` skip, bad-argument and work-directory errors, and the cleanup of a legacy `~/.gemini/config/plugins/aitools/`, the bootstrap plugin retired by Option AGY-Direct) |
| `antigravity ide` | setup-antigravity |
| `antigravity agents` | setup-user-antigravity (`~/.gemini/config/AGENTS.md` from `~/.aitools/instructions/USER.md`, no-YAML-frontmatter and `< 24,000 B` validation) |
| `antigravity rules` | setup-user-antigravity (`~/.gemini/config/rules/*.md` fan-out with `trigger: always_on`, retired-rule removal, and the `60,000 B` aggregate budget warning) |
| `antigravity skills` | setup-user-antigravity (the `~/.gemini/config/skills.json` `"exclude"` guard for enabled-plugin skills that collide with a harness skill; it fans out no skills: Antigravity reads `~/.agents/skills/`, row `agents skills`) |
| `antigravity hooks` | setup-user-hooks (`antigravity` registration in `~/.gemini/config/hooks.json`) |
| `agents skills` | setup-user-agents (the skills fan-out into `~/.agents/skills/`, `fanout_harness_skills`: the hub Antigravity, Cursor, Grok Build, Codex and OpenCode read) |
| `rust/cargo` | setup-rust |
| `typst` | setup-typst |
| `pandoc` | setup-pandoc |
| `claude.md` | setup-user-claude |
| `claude rules` | setup-user-claude |
| `claude hooks` | setup-user-hooks (`claude-code` registration, preflight/arg errors, legacy cleanup, reverse discovery) |
| `claude mcp` | setup-user-mcp |
| `claude skills` | setup-user-claude (the skills fan-out, `fanout_harness_skills`); setup-user-skills writes it only as the fallback (no `~/.aitools/skills`) |
| `claude settings` | setup-user-settings |
| `claude template` | aitools user init (dotprofile scaffold) |
| `cursor rules` | setup-user-cursor |
| `cursor skills` | setup-user-cursor (in `cursor-cloud`: the skills fan-out, `fanout_harness_skills`; on a local machine: `n/a (uses ~/.agents/skills)` and the removal of old aitools copies, `fanout_prune_local_skills` / `Invoke-LocalSkillsPrune`); setup-user-skills writes it only as the fallback (no `~/.aitools/skills`) |
| `cursor hooks` | setup-user-hooks (`cursor` registration in `~/.cursor/hooks.json`) |
| `<harness> hooks` | setup-user-hooks (Tier-2 harnesses when explicitly targeted via `--harness`: `grok-tui hooks`, `codex hooks`, `gemini-cli hooks`) |
| `codex` | setup-codex, setup-user-codex (not-installed `n/a` skip, bad-argument, and config/work-dir errors) |
| `codex agents` | setup-user-codex (`~/.codex/AGENTS.md` compilation, `<= 65,536 B` validation, and `AGENTS.override.md` warning) |
| `codex config` | setup-user-codex (`~/.codex/config.toml` merge via `toml_config_merge` / `Invoke-TomlConfigMerge`, preserving `[hooks.state]`) |
| `opencode` | setup-opencode, setup-user-opencode (not-installed `n/a` skip, bad-argument and config/work-dir errors, and the `~/.opencode/opencode.json*` shadow warning) |
| `opencode agents` | setup-user-opencode (`~/.config/opencode/AGENTS.md` from `~/.aitools/instructions/USER.md`, non-empty validation) |
| `opencode config` | setup-user-opencode (`~/.config/opencode/opencode.json` `instructions` merge, V1-key warning, post-write validation with rollback) |
| `opencode hooks` | setup-user-hooks (`opencode` `plugin-ts` package in `~/.config/opencode/plugins/aitools/`, registered automatically when `~/.config/opencode` exists) |
| `skills` | setup-user-skills (fanned-out mode: `n/a (fanned out)`, reverse-discovery errors) |
| `cursor ide mcp` | setup-cursor-ide-mcp |
| `python` | setup-python |
| `pywinpty` | setup-pywinpty (Windows install; macOS/Linux `n/a (<platform>)`) |
| `uv` | setup-uv |
| `go` | setup-go |
| `datadog cli` | setup-datadog |
| `markdownlint-cli2` | setup-markdownlint-cli2 |
| `cursor cli` | setup-user-cursor |
| `aitools config` | setup-user-config (relayed by aitools-install Step 12 and `aitools user init`) |
| `profile.json` | setup-user-config |
| `profile keys` | aitools user init |
| `dotprofile` | aitools-lib resolver wrappers, setup-user-config |
| `machine profile` | aitools-lib resolver wrappers, setup-user-config, aitools user init |
| `harness files` | deploy-harness |
| `config.json` | deploy-harness |
| `shell` | setup-user-shell |
| `gh auth` | aitools-install |
| `aitools install` | aitools-install |
| `pwsh` | aitools-install |
| `bash` | setup-bash |
| `perl` | setup-perl |
| `dashboard` | aitools-dashboard |
| `google chrome` | setup-google-chrome |
| `nss tools` | setup-google-chrome |
| `chrome proxy ca` | setup-google-chrome |
| `build-deploy` | build-deploy.sh |
| `build-package` | build-package.sh (every outcome, each package kind's included: `stage`, `pkg`, `intune`, `deb`, `dry-run`; the kind is named in the record's text) |
| `source` | aitools (Step 1: the pull of the aitools checkout) |

### Severity categories

| Record | Meaning | When to use |
|--------|---------|-------------|
| `OK` | The tool's status: installed and usable | Tool verified on PATH at expected version; `verified`; `n/a (<reason>)` |
| `DETAIL` | One item of the tool's outcome | `added: <item>`, a changed JSON key |
| `WARN` | One warning: something is wrong, or still needs the user, while the tool works | Upgrade check failed, optional dependency missing, restart suggested, not authenticated, a managed file left differing after a skipped review |
| `ERROR` | One error: what failed (WHAT) and why (REASON) -- the tool is not usable | Install failed, not on PATH, dependency conflict, validation failed |
| `ACTION` | A command or step the user must take | Auth required, PATH needs manual fix, manual install needed |

The panel's tags, colours and line format: `@reference/logging.md` 8.5.

**Key distinction**: a warning means the tool itself works; an error means it
doesn't. A tool that installed but isn't on persistent PATH is an error (AI
agents and shell sessions can't find it). A tool where `brew upgrade` returned
unexpected output but the existing version works is a warning. A step the user
explicitly asked for in this run that completed as asked (an overwrite under
`--force`) is neither: log it at info (`@reference/logging.md` 8.3 "What is a
warning").

### Severity decision guide

- `log_ok` + `write_summary OK` -- tool verified present and functional
- `write_warn TOOL TEXT` -- tool works but with a caveat; TEXT discloses the
  caveat
- `write_action TOOL TEXT ACTION` -- user action required; TEXT says what needs
  to be done (for a login: `not authenticated -- run: vercel login`), ACTION is
  the command or step. The same advice in the yellow line and the ACTION line
  is expected
- `write_error TOOL WHAT REASON` -- tool not functional (install failed, not on
  PATH, dependency broken); WHAT is the step that failed, REASON why (for an
  external command, `error_reason` over its captured output: "External command
  error handling")
- `log_warn` / `log_error` -- only when no tool is known (recorded under the
  script name); `log_error` only when its text already states the cause, since
  it records an empty reason
- `log` -- a step the user explicitly asked for that completed as asked (not a
  warning)
- SHADOWED (a managed tool is installed, but the command resolves to another
  copy) is an error, `write_error TOOL "shadowed" REASON` with REASON naming
  the copy the command resolves to, plus an ACTION, although a copy runs:
  supported means the command resolves to the managed copy (D-TS11,
  `@reference/tool-support-decision-tree.md`)

A working tool with a warning still writes its OK record; the panel then shows
it in yellow only.

### Summary coverage rule

Every code path through a setup script -- success, partial failure, and full
failure -- must report its tool: an OK record when the tool works (with its
warnings, if any), and an error through `write_error` when it fails. A tool
that fails to install must appear in the end-of-run panel as an error, not be
silently absent.

Library-style tools (`scripts/aitools-profile.sh` / `.ps1`) are not setup
scripts: they write no summary records and no exit footer, and return their
warnings and errors to the caller, which logs and records them at level
(`@reference/logging.md` "Library-style tools").

### ACTION items

ACTION records appear in a separate block at the bottom of the summary panel
with the header "ACTION REQUIRED -- run before tools are ready:". The tool
field is empty for ACTION records. Write an ACTION that comes with a warning
through `write_action` / `Write-AitAction` (one WARN record whose text says
what needs to be done, and one ACTION record). Write `write_summary ACTION ""`
alone only for an instruction with no warning of its own, for example the
remedy after an error. Identical ACTION lines are shown once
(`@reference/logging.md` 8.5).

```bash
write_action "modal cli" "not authenticated -- run: modal setup (browser flow)" "modal setup -- authenticate modal (browser flow)"
write_summary ACTION "" "Add $dir to PATH -- tool not accessible"
```

```powershell
Write-AitAction "modal cli" "not authenticated -- run: modal setup (browser flow)" "modal setup -- authenticate modal (browser flow)"
Write-Summary "ACTION" "" "Add $dir to PATH -- tool not accessible"
```

## Config and file update reporting

### Three outcomes

Every file write in a setup script must distinguish one of three outcomes:

| Outcome | Helper | Log message | Record |
|---------|--------|-------------|--------|
| **Unchanged** | `log_ok` / `LogOk` | `"Unchanged: <filepath>"` | OK, `"verified"` (max 30 chars) |
| **Updated** | `log_ok` / `LogOk` | `"Updated: <filepath>"` + change detail | OK, a concise description (max 30 chars) |
| **Failed** | `write_error TOOL "Failed: <filepath>" "<reason>"` / `Write-AitError` | `"Failed: <filepath>: <reason>"` (WHAT: REASON) | ERROR, its reason the write error |

### Change detail by file type

| File type | Log detail | Summary detail example |
|-----------|-----------|----------------------|
| **Text files** (.md, .mdc, SKILL.md) | Unified diff to `$LOG_FILE` / `$logFile` | `"updated"`, `"2 added, 1 updated"` |
| **JSON config** | Log each changed key: `"  key: old -> new"` | `"effortLevel: high"` or `"3 keys updated"` |
| **Hook engine & registration** | `deploy-harness` logs unified diffs for `shared/hooks/` tree files to `$LOG_FILE` / `$logFile`; `setup-user-hooks` parses `scripts/register-hooks.py` JSON summary | `"verified"`, `"updated"`, `"added"`, `"n/a (skipped)"` per `<harness> hooks` row, plus `DETAIL` lines for removed legacy hooks |

### Summary detail text rules

These rules apply to the status text of OK records. DETAIL text (an item of the
outcome, such as `key: old -> new`) is not held to the 30-character limit and
is not cut (`@reference/logging.md` 8.5). Warning and error text is not held to
them either: it says what is wrong, or what failed and why, and the panel cuts
yellow and red lines at 70 characters (`@reference/logging.md` 8.5).

- Max 30 characters
- No file paths (those go in log lines)
- Present tense: "updated", "verified", "failed", "created"
- Multi-item tools: counts (`"2 added, 1 updated"`)
- JSON configs: 0 keys changed -> `"verified"` / 1 key -> key + short value /
  2-3 -> comma-joined names / 4+ -> `"N keys updated"`

### Governed summary outcomes

Summary detail values that describe deployment/config state use governed
vocabulary from the `/glossary` skill. These terms have precise
definitions — do not substitute synonyms.

| Governed term | Glossary definition | When to use |
|---------------|--------------------|----|
| `"verified"` | Deployed content matches source — no write needed | Config/file unchanged from source |
| `"updated"` | Content written because source differs from deployed | Config/file was different, now updated |
| `"created"` | File did not exist, now written | First-time deployment |
| `"configured"` | Server/service set up or reconfigured | MCP server, integration setup |
| `"accepted"` | User chose to adopt local value back to source | Adopt menu outcome |
| `"removed"` | A deployed copy backed up and deleted because its source retired it | Fan-out consumers pruning a retired rule or skill (`deploy_tracker_record removed` / `Record-DeployOutcome -Outcome removed`); the summary counts `N removed` |
| `"n/a (<environment>)"` | Step does not apply in this environment (tool platform state `n/a`) | `write_environment_skip` / `Write-EnvironmentSkip`, category OK (`.claude/rules/cross-platform.md` "Environment branches") |

Non-governed detail values (version strings, error descriptions, counts)
are free-text and not subject to this table.

**Deprecated terms** (previously used, now replaced):

| Deprecated | Governed replacement | Reason |
|-----------|---------------------|--------|
| `"unchanged"` | `"verified"` | Glossary defines "verified" as the outcome; "unchanged" is ambiguous (unchanged by whom?) |

### DETAIL lines in summary panel

When a config update changes keys, scripts write `DETAIL` entries after the
main entry. They render under their tool's line, indented by 26 spaces
(`@reference/logging.md` 8.5 `detail-line`).

**Summary file format** -- new `DETAIL` category:

```text
OK|claude settings|2 keys updated
DETAIL|claude settings|effortLevel: medium -> high
DETAIL|claude settings|autoMemoryEnabled: false -> true
```

**Rendered output:**

```text
────────────────────────────────────────────────────────
  [ok]  claude settings   2 keys updated
                          effortLevel: medium -> high
                          autoMemoryEnabled: false -> true
  [ok]  claude.md         updated
  [ok]  claude rules      verified
────────────────────────────────────────────────────────
```

DETAIL lines:

- Follow their tool's first panel line (same tool name)
- Indented by 26 spaces
- Inherit that line's color
- Never deduped; not shown when their tool's line is beyond the 20-line cap or does
  not exist (`@reference/logging.md` 8.5)
- Optional -- only emitted when there are specific changes to report

**write_summary / Write-Summary** -- no API change. DETAIL is a new category value:

Bash:

```bash
write_summary DETAIL "claude settings" "effortLevel: medium -> high"
```

PowerShell:

```powershell
Write-Summary "DETAIL" "claude settings" "effortLevel: medium -> high"
```

### Canonical patterns by file type

Diff lines go to deploy.log fail-safe (`@reference/logging.md` section 5): bash
with `>> "$LOG_FILE" 2>&1 || true`, PowerShell through the lib's
`Add-AitLibLogText` (never a bare `Add-Content -Path $logFile`).

**Text files (.md, .mdc, SKILL.md):**

Bash:

```bash
if [ ! -f "$dest" ]; then
    cp "$src" "$dest"
    log_ok "Created: $(display_path "$dest")"
elif diff -q "$src" "$dest" >/dev/null 2>&1; then
    log_ok "Unchanged: $(display_path "$dest")"
else
    diff -u "$dest" "$src" \
        --label "deployed/$(basename "$dest")" --label "source/$(basename "$src")" \
        >> "$LOG_FILE" 2>&1 || true
    cp "$src" "$dest"
    log_ok "Updated: $(display_path "$dest")"
fi
```

PowerShell:

```powershell
if (-not (Test-Path $dest)) {
    Copy-Item -Path $src -Destination $dest -Force
    LogOk "Created: $dest"
} else {
    $srcContent = Get-Content $src -Raw -ErrorAction Stop
    $dstContent = Get-Content $dest -Raw -ErrorAction Stop
    if ($srcContent -eq $dstContent) {
        LogOk "Unchanged: $dest"
    } else {
        $srcLines = Get-Content $src -ErrorAction Stop
        $dstLines = Get-Content $dest -ErrorAction Stop
        $diffOutput = Compare-Object $dstLines $srcLines -PassThru | Out-String
        Add-AitLibLogText "--- deployed/$(Split-Path $dest -Leaf)"
        Add-AitLibLogText "+++ source/$(Split-Path $src -Leaf)"
        Add-AitLibLogText $diffOutput
        Copy-Item -Path $src -Destination $dest -Force
        LogOk "Updated: $dest"
    }
}
```

**JSON config -- node.js merge blocks (used by .sh and .ps1 wrappers):**

```javascript
// sortKeys() from SORT_KEYS_JS (embedded via $SORT_KEYS_JS in node -e blocks)
// Ensures deterministic key ordering for comparison across runs.

// Before merge: snapshot managed keys (sorted for comparison)
const before = {};
for (const key of managedKeys) before[key] = JSON.stringify(sortKeys(settings[key]));
// ... merge logic ...
// After merge: detect changes (sorted for comparison)
const changed = [];
for (const key of managedKeys) {
    const oldVal = before[key];
    const newVal = JSON.stringify(sortKeys(settings[key]));
    if (oldVal !== newVal) changed.push(key + ': ' + (oldVal || '(unset)') + ' -> ' + newVal);
}
if (changed.length) {
    for (const c of changed) console.error('CHANGED:' + c);
    console.log('ok');
} else {
    console.log('unchanged');
}
```

Shell wrapper reads `CHANGED:` lines and writes DETAIL entries:

Bash:

```bash
MERGE_OUTPUT=$(node -e "..." "$@" 2>&1)
MERGE_RESULT=$(echo "$MERGE_OUTPUT" | tail -1)
CHANGED_KEYS=$(echo "$MERGE_OUTPUT" | perl -ne 'print "$1\n" if /^CHANGED:(.+)/')
# After write_summary OK:
if [ -n "$CHANGED_KEYS" ]; then
    while IFS= read -r key_change; do
        log "  $key_change"
        write_summary DETAIL "tool_name" "$key_change"
    done <<< "$CHANGED_KEYS"
fi
```

PowerShell:

```powershell
foreach ($change in $changedKeys) {
    Log "  $change"
    Write-Summary "DETAIL" "tool_name" "$change"
}
```

**Hook engine & registration (two-stage deployment):**

1. **`deploy-harness`** stages the entire `shared/hooks/` tree
   (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/`,
   `shared/hooks/hooks-manifest.json`, and
   `shared/hooks/legacy/workflow-delegation-guard.sh`) into `~/.aitools/hooks/`
   and stages `scripts/register-hooks.py` into `~/.aitools/bin/register-hooks.py`.
2. **`setup-user-hooks.sh` / `.ps1`** enforces `deploy-harness`-first
   (`Q-HAK-4`: exits 1 via `write_error` if `~/.aitools/hooks/`,
   `hooks-manifest.json`, or `register-hooks.py` is missing), invokes
   `~/.aitools/bin/register-hooks.py` with `--hooks-root ~/.aitools/hooks`,
   `--python <abs-python310>`, `--harnesses <arg>`, and `--summary-file <tmp>`,
   and parses the JSON summary to emit per-harness `OK` (`added` / `updated` /
   `verified` / `n/a (skipped)`), `DETAIL` (`removed legacy: <file>`), `WARN`,
   `ERROR`, and `ACTION` records.

For standalone shell scripts deployed directly (diff-and-copy pattern):

Bash:

```bash
if [ -f "$hook_dst" ] && diff -q "$hook_src" "$hook_dst" >/dev/null 2>&1; then
    log_ok "Unchanged: $hook_name"
else
    if [ -f "$hook_dst" ]; then
        diff -u "$hook_dst" "$hook_src" \
            --label "deployed/$hook_name" --label "source/$hook_name" \
            >> "$LOG_FILE" 2>&1 || true
    fi
    cp "$hook_src" "$hook_dst"
    chmod +x "$hook_dst"
    log_ok "Updated: $hook_name"
fi
```

PowerShell:

```powershell
$srcContent = Get-Content $src -Raw -ErrorAction Stop
$dstContent = if (Test-Path $dst) { Get-Content $dst -Raw -ErrorAction Stop } else { $null }
if ($srcContent -eq $dstContent) {
    LogOk "Unchanged: $hookName"
} else {
    if ($dstContent) {
        $srcLines = Get-Content $src -ErrorAction Stop
        $dstLines = Get-Content $dst -ErrorAction Stop
        $diffOutput = Compare-Object $dstLines $srcLines -PassThru | Out-String
        Add-AitLibLogText "--- deployed/$hookName"
        Add-AitLibLogText "+++ source/$hookName"
        Add-AitLibLogText $diffOutput
    }
    Copy-Item -Path $src -Destination $dst -Force
    LogOk "Updated: $hookName"
}
```

### Logging-summary pairing rule

A warning or an error is reported with one call, which logs, counts and records
it (`@reference/logging.md` 8.2). Never log an event and then write a record
for the same event: it would be counted or shown twice. A file write failure is
`write_error TOOL "Failed: <filepath>" "<the write error>"` /
`Write-AitError TOOL "Failed: <filepath>" "<the write error>"`.

## External command error handling

Setup scripts invoke external package managers (pip, npm, winget, brew, cargo,
apt-get, curl). These commands can fail silently if output and exit codes are
not checked.

### Standard 1: Capture output from install/upgrade commands

Never fire-and-forget an install command. Capture output and the exit code,
then check the result. The captured output is where the error's reason comes
from (Standard 2).

**Bash:**

```bash
INSTALL_RC=0
INSTALL_OUTPUT=$(brew install tool 2>&1) || INSTALL_RC=$?
```

**PowerShell:**

```powershell
$installOutput = winget install --id Some.Tool 2>&1 | Out-String
$installRc = $LASTEXITCODE
```

Log the output on success (`log` per line). On failure `error_reason` /
`Get-AitErrorReason` logs the whole output as detail lines
(`@reference/logging.md` 8.2), so it is not logged twice. Output streamed
through `| while read` is not captured, and leaves nothing to take a reason
from: capture it, or tee it to a temporary file and pass the file's content to
`error_reason`.

### Standard 2: Check exit codes after external commands

**Bash** -- `set -euo pipefail` kills the script on failure before any record
is written. Capture the exit code (Standard 1) and report a failure with its
reason:

```bash
if [ "$INSTALL_RC" -ne 0 ]; then
    write_error "tool" "brew install failed" "$(error_reason "$INSTALL_OUTPUT" "$INSTALL_RC")"
else
    printf '%s\n' "$INSTALL_OUTPUT" | while IFS= read -r line; do log "$line"; done
fi
```

**PowerShell** -- external command failures set `$LASTEXITCODE` but don't stop execution.
Save it right after the command (Standard 1) and check it:

```powershell
if ($installRc -ne 0) {
    Write-AitError "tool" "winget install failed" (Get-AitErrorReason -Output $installOutput -ExitCode $installRc)
} else {
    $installOutput.Trim().Split("`n") | ForEach-Object { Log $_.TrimEnd() }
}
```

How the reason is derived: `@reference/logging.md` 8.3 "Every error has a
reason". The panel shows `<what>: <reason>`; deploy.log keeps the full output.

### Standard 3: Distinguish "already up to date" from real failures

`brew upgrade` exits non-zero for both "already up to date" and real errors.
Capture output and check the message:

```bash
UPGRADE_RC=0
UPGRADE_OUTPUT=$(brew upgrade tool 2>&1) || UPGRADE_RC=$?
if printf '%s\n' "$UPGRADE_OUTPUT" | grep -i 'already installed\|up.to.date' >/dev/null; then
    log_ok "tool already up to date"
elif printf '%s\n' "$UPGRADE_OUTPUT" | grep -i 'error\|fatal' >/dev/null; then
    # The existing version still works: a warning, not an error
    write_warn "tool" "upgrade check failed: $(error_reason "$UPGRADE_OUTPUT" "$UPGRADE_RC")"
else
    printf '%s\n' "$UPGRADE_OUTPUT" | while IFS= read -r line; do log "$line"; done
fi
write_summary OK "tool" "$version"
```

```powershell
$upgradeOutput = winget upgrade --id Some.Tool 2>&1 | Out-String
$upgradeRc = $LASTEXITCODE
if ($upgradeOutput -match 'No available upgrade|already installed') {
    LogOk "tool already up to date"
} elseif ($upgradeOutput -match 'error|fatal') {
    # The existing version still works: a warning, not an error
    Write-AitWarn "tool" "upgrade check failed: $(Get-AitErrorReason -Output $upgradeOutput -ExitCode $upgradeRc)"
} else {
    $upgradeOutput.Trim().Split("`n") | ForEach-Object { Log $_.TrimEnd() }
}
Write-Summary "OK" "tool" "$version"
```

### Standard 4: PATH verification is an error, not a warning

If a tool installs but isn't in persistent PATH, AI agents (Claude Code,
Antigravity, Cursor / Grok Build, which read PATH from the registry/shell
profile) will never find it. This is a functional failure: one error, plus the
remedy as an ACTION.

```bash
write_error "tool" "installed but not on PATH" "$dir is not in the persistent PATH"
write_summary ACTION "" "Add $dir to PATH -- tool not accessible"
```

```powershell
Write-AitError "tool" "installed but not on PATH" "$dir is not in the persistent PATH"
Write-Summary "ACTION" "" "Add $dir to PATH -- tool not accessible"
```

## Python package install pattern (uv-first)

When installing Python packages, check for `uv` first, fall back to `pip`. This
provides faster installs when uv is available while maintaining compatibility.

### Bash

```bash
# Determine install command: uv (preferred) > pip3 > pip
INSTALL_CMD=""
INSTALL_FLAGS=""
if command -v uv >/dev/null 2>&1; then
    INSTALL_CMD="uv pip"
    INSTALL_FLAGS="--system"
    log "Using uv for package install"
elif command -v pip3 >/dev/null 2>&1; then
    INSTALL_CMD="pip3"
    log "Using pip3 for package install (uv not found)"
elif command -v pip >/dev/null 2>&1; then
    INSTALL_CMD="pip"
    log "Using pip for package install (uv not found)"
else
    log_error "No Python package installer found. Install uv or pip first."
fi

# Usage: $INSTALL_CMD install $INSTALL_FLAGS <package>
# --system is required for uv (installs into system Python, not a virtualenv)
```

### PowerShell

```powershell
# Determine install command: uv (preferred) > pip > pip3
$installCmd = $null
$installArgs = @()
# Get-Command exempt: command-existence check with if/else fallback
if (Get-Command uv -ErrorAction SilentlyContinue) {
    $installCmd = "uv"
    $installArgs = @("pip")
    $installFlags = @("--system")
    Log "Using uv for package install"
} elseif (Get-Command pip -ErrorAction SilentlyContinue) {
    $installCmd = "pip"
    $installArgs = @()
    $installFlags = @()
    Log "Using pip for package install (uv not found)"
} elseif (Get-Command pip3 -ErrorAction SilentlyContinue) {
    $installCmd = "pip3"
    $installArgs = @()
    $installFlags = @()
    Log "Using pip3 for package install (uv not found)"
} else {
    LogError "No Python package installer found. Install uv or pip first."
}

# Usage: & $installCmd @installArgs install @installFlags <package>
# --system is required for uv (installs into system Python, not a virtualenv)
```

## Post-install authentication check

Setup scripts for tools requiring authentication must check auth status on
every run, not just fresh installs. This surfaces the ACTION line whenever auth
is missing — including after reinstalls, credential expiry, or machine
migrations.

### Pattern: command exit code

Use when the tool's status command returns non-zero when not authenticated
(e.g., `vercel whoami`).

**Bash:**

```bash
# --- Auth status check ---
if command -v toolname >/dev/null 2>&1 && [ "$ERRORS" -eq 0 ]; then
    AUTH_EC=0
    AUTH_OUTPUT=$(toolname auth status 2>&1) || AUTH_EC=$?
    if [ "$AUTH_EC" -ne 0 ]; then
        write_action "tool name" "not authenticated -- run: toolname auth login (one-time OAuth)" \
            "toolname auth login -- authenticate tool"
    fi
fi
```

**PowerShell:**

```powershell
# --- Auth status check ---
# Get-Command exempt: command-existence check with explicit fallback
if ((Get-Command toolname -ErrorAction SilentlyContinue) -and $errors -eq 0) {
    $authOutput = toolname auth status 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        Write-AitAction "tool name" "not authenticated -- run: toolname auth login (one-time OAuth)" `
            "toolname auth login -- authenticate tool"
    }
}
```

### Pattern: command output content

Use when the tool's status command always exits 0 and reports auth state in output
(e.g., `pup auth status` prints `Not authenticated` or `"authenticated": false`).

**Bash:**

```bash
# --- Auth status check ---
# toolname auth status exits 0 regardless; check output content for auth state
if command -v toolname >/dev/null 2>&1 && [ "$ERRORS" -eq 0 ]; then
    AUTH_OUTPUT=$(toolname auth status 2>&1) || true
    if printf '%s\n' "$AUTH_OUTPUT" | grep -i 'not authenticated' >/dev/null; then
        write_action "tool name" "not authenticated -- run: toolname auth login (one-time OAuth)" \
            "toolname auth login -- authenticate tool"
    fi
fi
```

**PowerShell:**

```powershell
# --- Auth status check ---
# toolname auth status exits 0 regardless; check output content for auth state
# Get-Command exempt: command-existence check with explicit fallback
if ((Get-Command toolname -ErrorAction SilentlyContinue) -and $errors -eq 0) {
    $authOutput = toolname auth status 2>&1 | Out-String
    if ($authOutput -match 'Not authenticated|"authenticated":\s*false') {
        Write-AitAction "tool name" "not authenticated -- run: toolname auth login (one-time OAuth)" `
            "toolname auth login -- authenticate tool"
    }
}
```

### Pattern: config file presence

Use when the tool stores auth in a known file (e.g., `~/.modal.toml`) and has
no status command.

**Bash:**

```bash
# --- Auth status check ---
if command -v toolname >/dev/null 2>&1 && [ "$ERRORS" -eq 0 ]; then
    if [ ! -f "$HOME/.toolname.toml" ]; then
        write_action "tool name" "not authenticated -- run: toolname setup (browser flow)" \
            "toolname setup -- authenticate tool"
    fi
fi
```

**PowerShell:**

```powershell
# --- Auth status check ---
# Get-Command exempt: command-existence check with explicit fallback
if ((Get-Command toolname -ErrorAction SilentlyContinue) -and $errors -eq 0) {
    $authFile = Join-Path $HOME ".toolname.toml"
    if (-not (Test-Path $authFile)) {
        Write-AitAction "tool name" "not authenticated -- run: toolname setup (browser flow)" `
            "toolname setup -- authenticate tool"
    }
}
```

### Key rules

- Runs AFTER install/upgrade, BEFORE exit footer
- Only runs when `$ERRORS -eq 0` / `$errors -eq 0` (skip if install itself failed)
- One call: `write_action` / `Write-AitAction` -- one warning whose text says
  what needs to be done (`not authenticated -- run: <command>`), and one ACTION
  with the command (`@reference/logging.md` 8.2)
- Prefer command exit code over file presence when the tool provides a status
  command
- Auth check method documented per-tool in the tool registry (`/tool-registry`
  skill, `authentication` field)

## Anti-pattern examples

**Wrong** -- suppressed error feeds into loop with no guard:

```powershell
$files = Get-ChildItem -Path $dir -ErrorAction SilentlyContinue
foreach ($f in $files) { ... }  # silently iterates 0 items if $dir doesn't exist
```

**Correct** -- result checked immediately:

```powershell
$files = Get-ChildItem -Path $dir -ErrorAction SilentlyContinue
if (-not $files) {
    LogError "Cannot read directory: $dir"
}
```

**Wrong** -- `|| log_ok` catches all failures:

```bash
brew upgrade tool 2>/dev/null || log_ok "already up to date"
```

**Correct** -- output captured, message inspected:

```bash
UPGRADE_OUTPUT=$(brew upgrade tool 2>&1) || true
# ... inspect $UPGRADE_OUTPUT for "already installed" vs real error
```

**Wrong** -- install with no exit code check (PS1):

```powershell
& $pipCmd install modal
# execution continues even if pip failed
```

**Correct** -- output captured, exit code checked:

```powershell
$output = & $pipCmd install modal 2>&1 | Out-String
$rc = $LASTEXITCODE
if ($rc -ne 0) { Write-AitError "modal cli" "pip install failed" (Get-AitErrorReason -Output $output -ExitCode $rc) }
```

**Wrong** -- `set -e` hard-abort with no record:

```bash
brew install tool  # script dies here, no record, tool vanishes from panel
```

**Wrong** -- output streamed, nothing left for the reason:

```bash
if ! brew install tool 2>&1 | while IFS= read -r line; do log "$line"; done; then
    write_error "tool" "brew install failed" "no output (exit 1)"
fi
```

**Correct** -- captured, the failure reported with its reason:

```bash
INSTALL_RC=0
INSTALL_OUTPUT=$(brew install tool 2>&1) || INSTALL_RC=$?
if [ "$INSTALL_RC" -ne 0 ]; then
    write_error "tool" "brew install failed" "$(error_reason "$INSTALL_OUTPUT" "$INSTALL_RC")"
fi
```

## Check/audit script requirements

Scripts following the `check-*.sh/.ps1` pattern have additional requirements:

- Step functions (`StepPass`/`StepFail`/`StepWarn`) must handle internal errors
  -- a step that fails to execute is NOT a pass
- `Get-ChildItem`/`Get-Content` failures must produce `StepFail` or `StepWarn`,
  never a silent skip that counts as a pass
- When a step queries a directory or file, test for existence before
  processing; on failure, report it as the step result
- `StepPass` must accept and display a `$Detail` parameter, same as
  `StepFail`/`StepWarn`/`StepSkip`. Callers passing detail context must have
  that context displayed.

## Logging architecture: setup vs check

The project maintains **two deliberately separated logging systems**. They must
not be unified -- each serves a distinct purpose with different semantics and
audiences.

### Setup/deploy logging (aitools-lib)

- **Init**: `logging_init "name"` / `Initialize-Logging "name"`
- **Functions**: `log`/`log_ok`/`log_error`/`log_warn`,
  `write_warn`/`write_action`/`write_error` (bash),
  `Log`/`LogOk`/`LogError`/`LogWarn`,
  `Write-AitWarn`/`Write-AitAction`/`Write-AitError` (PS1)
- **Destination**: `deploy.log` (and `deploy.jsonl` with the jsonl option)
- **Semantics**: Tool status (OK), one record per warning (WARN) and per error
  (ERROR)
- **Counters**: `ERRORS`/`WARNINGS` (bash), `$script:errors`/`$script:warnings`
  (PS1)
- **Summary**: the helpers and `write_summary`/`Write-Summary` → run summary
  file → end-of-run panel (`@reference/logging.md` 8)

### Check/audit logging (check-lib)

- **Init**: `check_log_init "name"` / `CheckLogInit "name"`
- **Functions**: `step_pass`/`step_fail`/`step_warn`/`step_skip` (bash),
  `StepPass`/`StepFail`/`StepWarn`/`StepSkip` (PS1)
- **Destination**: `checks.log` + `checks.jsonl`
- **Semantics**: Validation results (PASS/FAIL/WARN/SKIP)
- **Counters**: `PASS_COUNT`/`FAIL_COUNT`/`WARN_COUNT`/`SKIP_COUNT` (separate namespace)
- **Summary**: `print_summary`/`PrintSummary` → colored counters

### Bridge pattern (check scripts exercising lib functions)

Check scripts source `check-lib` which sources `aitools-lib`. They then
source `init-logging` which calls `logging_init`/`Initialize-Logging` to
enable structured logging before the OS guard.

After the guard, `CheckLogInit`/`check_log_init` overrides logging vars
(`logFile`/`LOG_FILE`, `scriptName`/`SCRIPT_NAME`, counters) for
check-specific paths (checks.log, checks.jsonl). When check steps exercise
lib functions (e.g., `Check-BuildPrereqs` → `Ensure-ToolOnPath` → `Log`),
those functions write to `deploy.log` using the bridged variables.

**Double-init safety:** `init-logging` sets logging vars to the default
aitools log directory. `CheckLogInit` fully overrides these to check-specific
paths. Both point to the unified `~/.aitools/logs` directory on every platform
(see `@reference/logging.md` §1). On the wrong platform, the OS guard exits
before `CheckLogInit` runs — the init-logging state is never used operationally.

This is the standard double-init pattern — not fragile. The override is
total and deterministic.

### OS guard logging convention

**Requirement:** All OS guards must use structured logging (`LogError` /
`log_error`), not raw output (`Write-Host` / `echo`).

**Why:** Datadog observability. Every log line emitted by scripts must
follow the `[timestamp] [script] [level] message` format so log ingestion
pipelines can parse them. Raw `Write-Host`/`echo` output in guards produces
unstructured lines that break log parsing and alerting rules.

**How:** Source `init-logging.ps1` / `init-logging.sh` after the library
source and before the OS guard. This initializes the structured logging
functions (`LogError` / `log_error`) so they are available in the guard
handler. See `.claude/rules/script-standards.md` block order sections.

**Design decision — why not Write-Host/echo?**

Considered keeping `Write-Host`/`echo` in guards (simpler, no dependency
on logging init). Rejected because:

1. Breaks Datadog log parsing — unstructured lines in the log stream
2. Inconsistent with the script-standards rule (`@.claude/rules/script-standards.md`
   "Log line format": all reusable scripts use structured logging)
3. Guards are the most common "wrong platform" signal — they should be
   visible in dashboards and alerts

**Log directory:** unified `~/.aitools/logs` on all platforms, set by
`logging_init` (bash) / `Initialize-Logging` (PS1). Path, size-based rotation
(5 MB × 5), and per-component file conventions are the single source of truth in
`@reference/logging.md`.

## Cross-platform grep portability

macOS ships BSD `grep` which does not support `-P` (Perl-compatible regular expressions).
Linux `grep` (GNU) supports `-P` via libpcre. Scripts using `grep -P` fail on macOS
with `grep: invalid option -- P`.

### Rule: Never use `grep -P` in bash scripts

| Need | Portable alternative | Notes |
|------|---------------------|-------|
| Perl regex match | `perl -ne '$f = 1 if /pattern/; END { exit($f ? 0 : 1) }'` | Available on both platforms; safe under `pipefail` (reads to EOF; avoids `exit 0` being overridden by `END`) |
| Perl regex (multiline) | `perl -0777 -ne 'exit 0 if /pattern/; exit 1'` | `-0777` slurps entire file |
| Extended regex | `grep -E 'pattern'` | ERE works on both BSD and GNU grep |
| CRLF detection | `grep -rl $'\r' file` | Bash ANSI-C quoting; no `-P` needed |
| Fixed string | `grep -F 'literal'` | Fastest; no regex engine |

### Examples

**Wrong** -- fails on macOS:

```bash
grep -Pq '\$wingetOutput\.Trim\(\)' "$file"
grep -Prl '\r$' "$file"
```

**Correct** -- portable:

```bash
perl -0777 -ne 'exit 0 if /\$wingetOutput\.Trim\(\)/; exit 1' "$file"
grep -rl $'\r' "$file"
```

This aligns with the user-level USO "Perl for string manipulation" -- use `perl`
(not `sed`/`awk`/`grep -P`) for non-trivial string operations.

### Pipelines into grep -q under pipefail

In a script or test suite that runs under `set -o pipefail` (every reusable
script runs `set -euo pipefail`; most suites run `set -uo pipefail`), or a library
sourced by one (`aitools-lib.sh`, `check-lib.sh`, `init-logging.sh`,
`tests/lib/platform-lib.sh`, `tests/hooks/hook-test-lib.sh`), never end a
pipeline in `grep -q` (or `--quiet` / `--silent`), or in any other reader that
exits before its input ends ("Every reader that stops early" below). A check
string a suite evaluates (`check NAME "cmd | grep -q P"`, run by `eval` in the
suite's shell) is a pipeline in that shell.

**Why it fails at random.** `grep -q` exits at its first match without reading
the rest of its input. If the writer still has output to write, it is killed by
SIGPIPE (exit status 141, 128 + 13), or, where SIGPIPE is ignored (the GitHub
Actions linux runner), its write fails and it exits non-zero (`seq`: 1). With
`pipefail` the pipeline's status is
that of the last command that exited non-zero (Bash manual, "Pipelines"), so
`if writer | grep -q P` is false although P matched, and
`if ! writer | grep -q P` is true. Whether the writer is still writing is a
race: the same commit can pass
and fail. CI runs 43640967140 and 43642017937 (check-script-compliance steps 4
and 5, fixed in v0.77.11) failed this way. On the linux runner (GNU grep
3.11) `seq 1 300000 | grep -qx 1` under `pipefail` failed 20 runs of 20 with
status 1 (`tests/check-script-compliance/test-step7-grepq.sh` case D, CI run
43658571751), and the fix form passed 20 of 20. On the macOS runner (BSD grep
2.6.0-FreeBSD) the `-q` form never failed (0 of 20), so a passing fix form
there proves nothing about BSD grep; the BSD evidence below is a reading of the
source, not a reproduction.

**The fix.** Keep the pattern and the other flags, drop `q`, and send the
output to `/dev/null`:

```bash
# Wrong -- the writer can die of SIGPIPE
if printf '%s\n' "$output" | grep -qi 'error\|fatal'; then
# Correct -- grep reads its input to the end
if printf '%s\n' "$output" | grep -i 'error\|fatal' >/dev/null; then
```

The exit status is the same (0 when a line matches, 1 when none does). Both greps
read the whole input in this form:

- **GNU grep** (Linux, Git Bash): when stdout is `/dev/null` it stops matching at
  the first match and then drains its input before exiting (grep 3.11
  `src/grep.c`: `dev_null_output` sets `done_on_match`; `finalize_input` calls
  `drain_input` on a pipe).
- **BSD grep** (macOS): it has no `/dev/null` special case; without `-q`, `-l`,
  `-L` or `-m` its read loop runs to end of input (Apple `text_cmds`
  `grep/util.c`, `procfile()`:
  `for (lines = 0; lines == 0 || !(lflag || qflag); )`; source reading only,
  not reproduced).

`grep -c` (count) also reads its whole input. A grep that reads a file
(`grep -q P "$f"`) has no writer and is safe.

**Every reader that stops early.** `grep -q` is one of a class (38dc-24's report:
"Readers that exit early (`grep -q`, `head`, `grep -m`, perl `exit`) are all the
same race"). Each has a fix form that reads its input to the end and gives the
same output and status:

| Reader after a pipe | Stops at | Fix form |
|---|---|---|
| `grep -q`, `--quiet`, `--silent` | the first match | `grep PATTERN >/dev/null` (the same flags without `q`) |
| `grep -l`, `-L`, `--files-with-matches`, `--files-without-match` | the first match (stdin is one "file") | `grep PATTERN >/dev/null`; for `-L`, `! ... grep PATTERN >/dev/null` |
| `grep -m N`, `--max-count=N` | the Nth match | `grep PATTERN \| sed -n '1,Np'` |
| `head -n N`, `head -N` | the Nth line | `sed -n '1,Np'` (`sed -n '1p'` for one line) |
| perl `-n` / `-p` with `exit` or `last` in the loop | the line that runs it | keep reading: `perl -ne 'next if $done; if (/RE/) { print; $done = 1 }'`; a status: decide in `END`, `perl -ne '$f = 1 if /RE/; END { exit($f ? 0 : 1) }'`, or read everything first with `perl -0777 -ne 'exit(...)'` |

Why `sed -n` for `head`: sed stops early only on its `q` command, so `sed -n`
with a line range and no `q` reads every line. It is the form existing scripts
use (`scripts/check-post-push.sh` reads first lines with `sed -n '1p'`), and
it is not perl: in Git Bash on Windows a Strawberry perl's `:crlf` layer can add
CRs to captured output ("Strawberry Perl text mode" in
`reference/cross-platform-detail.md`). Capturing first (`out=$(writer)`) also
works but needs a second statement. Evidence (Windows Git Bash 5.3, GNU sed,
perl 5.42.3, 2026-11-15): under `pipefail`, `seq 1 300000 | head -n 1` exited 141
in 20 of 20 runs and `seq 1 300000 | grep -qx 1` in 20 of 20, while `sed -n '1p'`,
`perl -ne 'next if $done; ...'` and `perl -ne '... END { exit(...) }'` exited 0
in 20 of 20 each. BSD sed: not read and not reproduced here; case D of the
step 7 suite records the macOS runs, with the same caveat as for BSD grep above
(a fix form that passes where the bad form also passes proves nothing).

Perl's `END` and `exit`: perl runs `END` blocks after `exit`, and an `exit` inside
`END` sets the final status. So `exit 0 if /RE/; END { exit 1 }` always exits 1;
`validate_ai_merge_output` in `aitools-lib.sh` had two checks in that form that
never rejected anything (fixed with the `END { exit($f ? 0 : 1) }` form).

Not affected: a reader that reads a file, not a pipe (`grep -q P "$f"`,
`head -n 1 "$f"`), `grep -c`, a here-string (`grep -q P <<< "$x"`: no writer
process), `perl -0777` (it reads the whole input before the program runs), an
`exit` inside perl's `END { }` (it runs after the last line), and a shell
without `pipefail` (the pipeline's status is the reader's; `scripts/aitools`
has no `pipefail` and keeps its `head` and `grep -q` readers).

**Enforcement.** `check-script-compliance` step 7 ("Grep pipefail safety")
fails on any line in `scripts/*.sh`, `scripts/githooks/*`,
`shared/hooks/**/*.sh` (recursively via `find`), `tests/*.sh` or
`tests/*/*.sh` (pipefail files and the five libraries above)
where a single `|` feeds one of the readers in the table: a `grep` whose options
include `q`, `l`, `L` or `m` (or the long forms), `head`, or a perl `-n` / `-p`
whose quoted program has `exit` or `last` outside `END { }` (not with `-0777`).
grep's options are read word by word up to the pattern, so `grep -- -q` and
`grep -e -q` pass and `grep -q"a"` and `grep "-q" a` fail. Sites are listed as
`file:line(reader)`. `tests/check-script-compliance/test-step7-grepq.sh` is not
scanned: it plants the bad forms on purpose. Blind spots are listed in the
step's header comment (heredoc bodies are scanned as code, a reader behind
another word such as `LC_ALL=C grep` is missed, sed `q` and awk `exit` are not
checked). CI runs the check in the linux job;
`tests/check-script-compliance/test-step7-grepq.sh` plants a bad and a fixed
pipeline for each reader, in `scripts/` and `tests/`, and checks that step 7
fails the bad ones and passes the fixed ones. Its case D also runs the fix forms
20 times each on the host; those runs only demonstrate the fix where the bad
form fails.

## Post-write validation

Setup scripts that generate files from templates must validate CONTENT correctness,
not just structural markers. If a file is assembled from template + footer, validate
that the template portion is non-empty, not just that the footer exists.

## Build prerequisite validation

### Two-layer framework

Setup scripts that compile from source must validate prerequisites before building:

**Layer 1 — preventive (fast, pre-flight):**

```powershell
# PowerShell
$missingPrereqs = Check-BuildPrereqs "cargo"
if ($missingPrereqs.Count -gt 0) {
    $names = ($missingPrereqs | ForEach-Object { $_.Name }) -join ', '
    Write-AitError "<tool>" "missing build prereqs" "$names not installed"
    foreach ($p in $missingPrereqs) {
        Write-Summary "ACTION" "" "$($p.Install) -- then re-run aitools install"
    }
    # Skip the build entirely
}
```

```bash
# Bash
PREREQ_MISSING=$(check_build_prereqs "cargo") || true
if [ -n "$PREREQ_MISSING" ]; then
    PREREQ_NAMES=""
    while IFS='|' read -r prereq_name prereq_install; do
        PREREQ_NAMES="${PREREQ_NAMES:+$PREREQ_NAMES, }$prereq_name"
        write_summary ACTION "" "$prereq_install -- then re-run aitools install"
    done <<< "$PREREQ_MISSING"
    write_error "<tool>" "missing build prereqs" "$PREREQ_NAMES not installed"
    # Skip the build entirely
fi
```

**Layer 2 — diagnostic (after failure):** the reason comes from `error_reason` /
`Get-AitErrorReason`, which tries the known signatures first and returns
`<NAME>: <REMEDY>` (`@reference/logging.md` 8.3). Call the diagnoser yourself
only to write the remedy as an ACTION.

```powershell
# PowerShell
$cargoRc = $LASTEXITCODE
Write-AitError "<tool>" "cargo install failed" (Get-AitErrorReason -Output $cargoOutput -ExitCode $cargoRc)
$diagnosis = Diagnose-BuildFailure $cargoOutput
if ($diagnosis) {
    Write-Summary "ACTION" "" "$($diagnosis.Remedy) -- then re-run aitools install"
}
```

```bash
# Bash
write_error "<tool>" "cargo install failed" "$(error_reason "$CARGO_OUTPUT" "$CARGO_EC")"
DIAGNOSIS=$(diagnose_build_failure "$CARGO_OUTPUT") || true
if [ -n "$DIAGNOSIS" ]; then
    write_summary ACTION "" "${DIAGNOSIS#*|} -- then re-run aitools install"
fi
```

### Anti-pattern: build first, diagnose after

Do NOT skip Layer 1 and rely only on Layer 2. Layer 1 catches known issues in milliseconds;
Layer 2 only fires after minutes of wasted compilation.

### Adding a new build prerequisite

When a user reports a new build failure:

1. **Read the tool's official documentation** (download page, install guide) to
   identify supported install methods. Choose method per
   `reference/tool-evaluation-playbook.md`. Do not choose from memory.
2. **File a GitHub issue** with the full error output
3. **Identify the error pattern** — the grep-able string from the build output
4. **Add to `aitools-lib.ps1`:**
   - Entry in `$script:BuildPrereqs` (if it's a checkable command)
   - Entry in `$script:BuildFailureSignatures` (the error pattern + remedy)
5. **Add to `aitools-lib.sh`:**
   - Entry in `check_build_prereqs()` case block
   - Entry in `diagnose_build_failure()` patterns array
6. **Document** via the `/tool-registry` skill in the tool's `buildPrereqs`
7. **Run** `bash scripts/build-deploy.sh` to propagate to deploy scripts
8. **Verify** with `check-pre-commit` (framework audit passes) and smoke test

### Ensure-ToolOnPath / ensure_tool_on_path

Reusable helper that verifies a tool is findable after installation. Three-step
detection: PATH check -> registry/cache refresh -> known filesystem paths fallback.

**When to use**: After any `winget install`, `brew install`, `cargo install`, or
similar command where the tool may not be immediately visible on PATH.

**PowerShell** (`Ensure-ToolOnPath` in `aitools-lib.ps1`):

```powershell
$knownPaths = @("$env:LOCALAPPDATA\bin\NASM\nasm.exe", "$env:ProgramFiles\NASM\nasm.exe")
if (Ensure-ToolOnPath -ToolName "nasm" -KnownPaths $knownPaths) {
    LogOk "NASM installed and on PATH"
} else {
    LogWarn "NASM not found"
}
```

**Bash** (`ensure_tool_on_path` in `aitools-lib.sh`):

```bash
if ensure_tool_on_path "nasm" /usr/local/bin/nasm /opt/homebrew/bin/nasm; then
    log_ok "NASM installed and on PATH"
else
    log_warn "NASM not found"
fi
```

### Known-paths fallback in Check-BuildPrereqs

When `Get-Command` / `command -v` fails (tool installed but not on PATH in current
session), the framework falls back to checking known filesystem install locations
via `Ensure-ToolOnPath` / `ensure_tool_on_path`.

**PowerShell**: Each entry in `$script:BuildPrereqs` may include `KnownPaths` (array
of absolute paths) and `ToolName` (executable name). `Check-BuildPrereqs` runs the
`Check` scriptblock first; if it fails, calls `Ensure-ToolOnPath` with the entry's
`KnownPaths`. If found, adds the parent directory to `$env:Path` for the session.

**Bash**: `check_build_prereqs()` calls `hash -r` to clear the shell command cache,
then uses `ensure_tool_on_path` with known paths if `command -v` fails.

**Adding known paths for a new prerequisite:**

1. Determine the standard install location(s) for the tool on each platform
2. PS1: add `ToolName` and `KnownPaths` to the `$script:BuildPrereqs` entry
3. Bash: add paths to the `ensure_tool_on_path` call in `check_build_prereqs()`
4. Document the paths via the `/tool-registry` skill in the tool's `buildPrereqs`

**Standard install locations (Windows):**

| Tool | Install method | Install path | Verified |
|------|---------------|-------------|----------|
| NASM | winget (NASM.NASM) | `%LOCALAPPDATA%\bin\NASM\nasm.exe` | 2026-03-11 (v3.01) |
| CMake | uv tool install cmake | `%USERPROFILE%\.local\bin\cmake.exe` | 2026-03-12 (v4.2.3) |
| MSVC Build Tools | (detected via vswhere.exe) | N/A | N/A |

**Standard install locations (macOS/Linux):**

| Tool | Install paths |
|------|--------------|
| NASM | `/usr/local/bin/nasm`, `/opt/homebrew/bin/nasm`, `/usr/bin/nasm` |
| CMake | `/usr/local/bin/cmake`, `/opt/homebrew/bin/cmake`, `/usr/bin/cmake`, `/Applications/CMake.app/Contents/bin/cmake` |

**Empirical verification requirement:** All KnownPaths MUST be verified on an
actual machine with the tool installed. Document verification date and version.
Unverified paths must be marked `UNVERIFIED` in code comments and docs. This
applies to all tools and their build dependencies (e.g., NASM is a dependency
of Rust/cargo, not a directly managed tool -- same verification standard applies).

## Agentic invocation patterns

### Telemetry code patterns

Bash (`invoke_ai` uses `_ai_log` for file-only telemetry):

```bash
_ai_log "AI invocation: speed=$speed backend=$cli_cmd attempt=$attempt result=accepted"
```

PowerShell (`Invoke-AI` uses `Write-AiLog` for file-only telemetry, so nothing
prints into the AI-merge spinner row):

```powershell
Write-AiLog "AI invocation: speed=$Speed backend=$cliCmd attempt=$attempt result=accepted"
```

### Example deploy.log output

Successful merge:

```text
[2026-03-12T15:32:36Z] [setup-user-claude] [info] AI invocation: speed=balanced backend=claude attempt=1 result=accepted
```

Failed merge with retry:

```text
[2026-03-12T15:32:30Z] [setup-user-claude] [warn] AI invocation: speed=balanced backend=claude attempt=1 result=rejected reason=AI wrapped output in code fences -- need raw content
[2026-03-12T15:32:30Z] [setup-user-claude] [detail] ai-rejected: ```markdown
[2026-03-12T15:32:30Z] [setup-user-claude] [detail] ai-rejected: # Shared Claude Code Preferences
[2026-03-12T15:32:30Z] [setup-user-claude] [detail] ai-rejected: ...
[2026-03-12T15:32:36Z] [setup-user-claude] [info] AI invocation: speed=balanced backend=claude attempt=2 result=accepted
```

### Post-mortem analysis workflow

1. Grep deploy.log for `ai-rejected:` lines
2. Correlate with preceding `result=rejected reason=` line
3. Identify which validation check failed and why
4. Update the prompt function to address the pattern
5. Re-test with the failing input saved from the log

### Prompt testing pattern

```bash
#!/usr/bin/env bash
# .scratch/session-<id>/test-merge-prompt.sh -- test merge prompt with sample inputs
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/aitools-lib.sh"
logging_init "test-merge"

# Create sample inputs
source_content="# Config\n## Section A\nold content"
local_content="# Config\n## Section A\ncustomized content\n## Section B\nuser addition"

# Build prompt and invoke
prompt=$(_ai_prompt_merge "/tmp/test.md" "$source_content" "$local_content" "diff output here")
result=$(printf '%s' "$prompt" | invoke_ai balanced none "" 0) || true

if [ -n "$result" ]; then
    echo "PASS: Got output (${#result} chars)"
    printf '%s\n' "$result" | sed -n '1,10p'
else
    echo "FAIL: Empty output. Reason: ${AI_REJECT_REASON:-unknown}"
fi
```

## Exemptions table

Requires the commander's approval to modify.

| Script | Function | Pattern | Reason |
|--------|----------|---------|--------|
| `check-lib.ps1` | `InvokeGit` | `2>$null` | Git stderr triggers PS ErrorActionPreference=Stop; caller checks result |
