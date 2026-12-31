# Logging Standard (aitools)

## Intent

### Purpose

Single source of truth for the aitools logging standard: where logs live, how
they rotate, how paths are formed per platform, the log-line format, which code
may write logs, and how warnings and errors are recorded across the scripts of
one run and shown in the end-of-run panel.

### Scope

The decided standard and its rationale, including the run summary file format
and the panel template (section 8), and the effect each logging helper has on
logs, counts and the run summary file. NOT when a script should use which
helper, or the script block order (`@.claude/rules/script-standards.md` +
`@reference/script-standards-detail.md`, which point here for the helpers'
effects). NOT check-vs-setup semantics beyond noting they share the directory.

### Audience

Every agent or script that emits logs, and anyone changing the logging
substrate (`aitools-lib.{sh,ps1}`, `harness-db.py`, `ait-harvest.py`,
`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/runtime.py`,
`scripts/register-hooks.py`, hooks, `check-lib`).

v2.0 (2026-11-15): section 8 added: log entries, warnings and errors across
scripts.

v2.1 (2026-11-15): error markers extended; the non-recording path,
library-style tools, managed-file records, user-abort recording and skipped
records stated.

v2.2 (2026-11-15): a nested abort is recorded once; only the outermost relay
mirrors to deploy.jsonl; the relay's mirror and quiet options; streamed
output that fails is logged twice; 8.1 names its check.

v2.3 (2026-11-16): the last-line fallback of an error's reason skips warning
lines, else gives `exit <N>` (8.3 rules 4 and 5, the relay's REASON; RFI
5899-31); empty output lines are not logged; without perl, bash skips rule 1;
8.5: the entry point that did not create the run summary file draws nothing
(no suppress variable).

v2.4 (2026-11-16): the error-marker rule (8.3 rule 3) skips warning lines too
(RFI 5899-31); the prefix is removed whatever the case of its level, and the
detail lines keep it; 8.2: a `write_summary` category other than OK, DETAIL
or ACTION writes no record and is one warning (plan step I5).

v2.5 (2026-11-16): 8.3 "A user abort": the relay records a child's abort
unless the child recorded an abort record; its other warnings and errors no
longer suppress the abort record.

v2.6 (2026-12-11, mission `96a8-1-xplat-logging`): updated for post-PR-#227
multi-harness Python hooks (`shared/hooks/dispatch.py`,
`shared/hooks/ait_hooks/runtime.py`, `hook-dispatch.log`,
`tool-ops-audit.jsonl` resolving O4/incident #178), retired legacy bash-shim
fallback logs, broadened hook-command path quoting across harnesses (Claude
Code Git Bash, Antigravity POSIX/Windows `cmd /c`, Cursor PowerShell,
non-shim Python 3.10+), and documented `scripts/register-hooks.py` summary JSON
contract and `scripts/setup-user-antigravity.{sh,ps1}`.

v2.7 (2026-12-31, mission `Me238-002-md013-alias`): section 3 lists
`hook-compliance.jsonl`, written by `emit_compliance_log()` in
`shared/hooks/ait_hooks/runtime.py`, one record per `dispatch.py` run.

v2.8 (2026-12-31, mission `Med21-002-refs-prune-logging`): section 3 names
the three optional `hook-compliance.jsonl` fields and the Antigravity,
OpenCode and Codex `hookFireRate` KPIs it feeds (PR #291 review A11 and
PR #296); section 4 names `emit_compliance_log()` as a user of
`_rotate_log_file`, and 8.1 lists it among the hook writers (A12); section 1
re-flows the `AITOOLS_LOG_DIR` paragraph (A13).

> Ratified 2026-06-14 as part of the harvest/archive/logging plan
> (`plans/harvest-archive-resilience.md` §14). This doc consolidates logging
> decisions previously scattered across `script-standards.md`,
> `script-standards-detail.md`, `cross-platform.md`, and `hook-rollout.md`.

## Decisions

### 1. Location — one cross-platform directory: `~/.aitools/logs/`

ALL aitools logging goes to **`~/.aitools/logs/`** on macOS, Windows, Linux
(and future platforms). This **overrides** the previous deliberate 3-way
native-directory split:

| Platform | OLD path (superseded) | NEW path |
|----------|----------------------|----------|
| macOS    | `~/Library/Logs/aitools/` | `~/.aitools/logs/` |
| Linux/Win (bash) | `${XDG_STATE_HOME:-~/.local/state}/aitools/` | `~/.aitools/logs/` |
| Windows (PS1) | `%LOCALAPPDATA%\aitools\` | `~/.aitools/logs/` |

**Rationale.** aitools logs are internal diagnostics shipped to Datadog (via
the harness DB, not log tails) — they are not consumed by OS-native log
tooling, so the native-dir convention buys nothing here. Uniformity and
discoverability win, and the move **dissolves a latent Windows bug**: bash
(`~/.local/state`) and PS1 (`%LOCALAPPDATA%`) previously disagreed, splitting
logs by writer. `~/.aitools/` is already the user-scoped namespace (config,
deploy-state, proposed telemetry — see `@.claude/rules/aitools-workspace.md`),
so `logs/` joins it naturally.

**Override**: `AITOOLS_LOG_DIR` replaces the directory for every lib-based
writer (bash and PowerShell) and for the Python hook runtime
(`shared/hooks/ait_hooks/runtime.py`, including `hook-dispatch.log`,
`<hook-name>.log`, `hook-compliance.jsonl`, and `tool-ops-audit.jsonl`).
Tests and `check-pre-push` step 7 set it to a temp dir; the package path's
macOS postinstall (a stub today) is designed to set `/Library/Logs/aitools`
(BP-16, `@plans/build-package/design.md`) because it runs as root before any
user HOME exists.

### 2. Path separators — native per language

Form the path using each language's native idiom; never hardcode a separator:

- **bash**: `"$HOME/.aitools/logs"` — forward slashes are valid in Git Bash.
- **PowerShell**: `Join-Path $HOME ".aitools" "logs"` — yields backslashes on Windows.
- **Python**: `pathlib.Path.home() / ".aitools" / "logs"` — native per OS.

**Exception**: when a path is written **into a harness hook `command` string**
(generated by `shared/hooks/ait_hooks/adapters/` via `scripts/register-hooks.py`,
using an absolute non-shim Python 3.10+ interpreter that rejects
`WindowsApps`/`System32`/`Sysnative` shims), format separators and quoting for
that harness's command runner:

- **Claude Code** (`~/.claude/settings.json`; `sh -c` on macOS/Linux, Git Bash
  on Windows — `reference/tool-ops-claude-code.md` item #8): forward slashes on
  all OSes (`<python> "<hooks_root>/dispatch.py" --harness claude-code ...`,
  quoting `<python>` when it contains spaces).
- **Antigravity** (`~/.gemini/config/hooks.json`, Windows
  `%USERPROFILE%\.gemini\config\hooks.json` `# UNVERIFIED`; `sh -c` on POSIX,
  `cmd /c` on Windows — `reference/tool-ops-antigravity.md`): POSIX uses forward
  slashes; Windows uses native backslashes and prefixes `call "<python>"` when
  the Python path contains spaces so `cmd.exe /c` Rule 2 does not strip outer
  quotes.
- **Cursor** (`~/.cursor/hooks.json`; POSIX shell on macOS/Linux, PowerShell on
  Windows): forward slashes on all OSes; Windows prefixes `& "<python>"` so
  PowerShell invokes a quoted executable path cleanly.

### 3. Granularity — per-component log files

Each component writes its own file so "did hook X fire?" is answerable by
reading one file:

| File | Writer |
|------|--------|
| `deploy.log` | every script that section 8.1 brings under the library, through `aitools-lib` (`logging_init` / `Initialize-Logging`), including the entry points, `build-deploy.sh`, `setup-user-antigravity.{sh,ps1}` (`logging_init "setup-user-antigravity"` / `Initialize-Logging "setup-user-antigravity"`), and `setup-user-hooks.{sh,ps1}` (which parses `register-hooks.py`'s `--summary-file` JSON into `aitools-lib` rows) |
| `deploy.jsonl` | `jsonl_record` / `Write-JsonlRecord` in `aitools-lib`, called by the library's `log` / `Log` when the jsonl option is set (the installers set it) and by the child relay (`run_child_relayed` / `Invoke-ChildRelayed`); one JSON record per line, fields `ts, host, os, script, run_id, level, msg`; one `run_id` per installer run (`AITOOLS_RUN_ID`, inherited by relayed children); an unwritable file is one warning, then records are skipped |
| `ait-harvest.log` | `scripts/ait-harvest.py` (deployed to `~/.aitools/bin/ait-harvest.py`, invoked by Python hook modules `session_archive.py`, `session_catchup.py`, `harvest_session.py`) |
| `hook-dispatch.log` | `shared/hooks/dispatch.py` and `shared/hooks/ait_hooks/` (`runtime.py` `log_hook`, 5 MB × 5 rotation, fail-safe, UTC Z `[YYYY-MM-DDTHH:MM:SSZ] [hook-dispatch] [level] msg`, honors `AITOOLS_LOG_DIR`): unknown-adapter errors, corrupt-stdin warnings, manifest load errors, per-hook fault isolation, telemetry and pending-context write warnings |
| `tool-ops-audit.jsonl` | `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py` (replaces the retired legacy bash audit hook, fixing O4 / incident #178): appends one fail-safe UTC Z JSONL record per main-session `session_end` run (`timestamp`, `harness`, `session_id`, `tool_key`, `test_pass`, `test_fail`, `test_skip`, `drift_count`) to `<logs_root>/tool-ops-audit.jsonl` (honors `AITOOLS_LOG_DIR`) |
| `hook-compliance.jsonl` | `emit_compliance_log()` in `shared/hooks/ait_hooks/runtime.py`, called by `shared/hooks/dispatch.py`: one privacy-stripped JSONL record per `dispatch.py` run (none when the run is skipped as a compat duplicate), with `schemaVersion`, `timestamp`, `harness`, `event`, `nativeEvent`, `hookId`, `decision`, `mode`, `validationOutcome`, `exitCode`, `durationMs`, plus `intendedDecision` (only when it differs from `decision`), `validationSteps` and `error` when set (5 MB × 5 rotation, fail-safe, honors `AITOOLS_LOG_DIR`); with session `events.jsonl`, the source of the Antigravity, OpenCode and (since PR #296) Codex `hookFireRate` KPIs in `/tool-ops` (the Claude Code entry names "hook logs") |
| `harness-db.log` | `scripts/harness-db.py` (was `deploy.log`) |
| `checks.log` / `checks.jsonl` | check/audit scripts (via `check-lib`) |
| `standing-order-guard.log` (and `<hook-name>.log`) | PreToolUse and other Python hooks across harnesses via `ait_hooks/runtime.py` `log_hook` (5 MB × 5 rotation, fail-safe, UTC Z format, honors `AITOOLS_LOG_DIR`) whenever a hook emits `log_lines` — notably observe-mode checks (`@.claude/rules/hook-rollout.md`, per-harness mode maps per `HAK-11`); absent while every check enforces on all active harnesses |
| `clip2md.log` | `clip2md` in `shared/shell/aliases.sh` / `.ps1` |

Note: the former bash-shim fallback log files (`session-archive.log`,
`session-catchup.log`, `harvest-session.log`) are retired. The Python hook
modules (`shared/hooks/ait_hooks/hooks/session_archive.py`,
`session_catchup.py`, `harvest_session.py`) run under `shared/hooks/dispatch.py`
and invoke `~/.aitools/bin/ait-harvest.py` directly (`ait-harvest.log`), with
dispatch or runtime errors logged to `hook-dispatch.log`.

### 4. Rotation — size-based, 5 MB × 5 backups

No rotation existed before. Standard everywhere:

- **maxBytes = 5 MB**, **backupCount = 5** (`<name>.log` → `<name>.log.1` … `.5`).
- **Python**: `logging.handlers.RotatingFileHandler` (stdlib, used by
  `ait-harvest.py` and `harness-db.py`) and equivalent 5 MB × 5 size-check
  rotation (`_rotate_log_file` in `shared/hooks/ait_hooks/runtime.py`, used
  by `log_hook` and `emit_compliance_log()`).
- **bash**: size check in `logging_init` (`stat` size via `uname -s` dispatch →
  `mv` chain). No perl.
- **PowerShell**: size check in `Initialize-Logging` (`.Length` → `Move-Item` chain).

Same maxBytes/backupCount in all three.

### 5. Format — unchanged

`[<utc-Z>] [<script>] [<level>] <msg>`

- Levels: `info | ok | warn | error | detail`.
- File output: plain text (no ANSI).
- Console output: ANSI color for `warn` (yellow) / `error` (red); plain otherwise.
- `detail` is file-only (never console).
- Timestamps: UTC with `Z` suffix.
- **Fail-safe**: logging must never crash the tool. A failed log write is
  swallowed (the only sanctioned silent-suppression in the harness) (section
  8.3 extends it to run summary records), because a
  broken log must not break the operation it records. In `aitools-lib` every
  `deploy.log` write (`log`, `log_detail`, `_ai_log` / `Log`, `LogDetail`,
  `Write-AiLog`) goes through `_aitlib_log_append` / `Add-AitLibLogText`: a
  locked, unwritable or missing log never ends the run (not under `set -e`, not
  under `$ErrorActionPreference = "Stop"`), the console line still prints and
  the counters still count; a log directory that cannot be created is the same
  case (v0.77.1). The installers' jsonl writing and the profile resolver's
  stderr console are library options, and check-lib's `checks.log` /
  `checks.jsonl` writes (`_aitlib_log_append` with the file as its argument;
  `Write-CheckLogText` in PowerShell) use the same helpers; check-lib's log
  directory is created fail-safe too. The `aitools` entry points and
  `build-deploy.sh` log through the library (section 8). The former fail-safe gap
  (incident #178 / O4) in the retired legacy bash audit hook is resolved in
  `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py`, which appends to
  `~/.aitools/logs/tool-ops-audit.jsonl` under a `try/except OSError` guard and
  routes write failures fail-safely through `ait_hooks/runtime.py` `log_hook`.
  `deploy.jsonl` differs: its first failed write is one warning (the table in
  section 3).

### 6. Setup-vs-check separation preserved

Setup scripts (OK/WARN/ERROR semantics, `deploy.log`) and check scripts
(PASS/FAIL/WARN/SKIP semantics, `checks.log`/`checks.jsonl`) keep distinct
files and distinct vocabularies — now in the **same** directory. See
`@reference/script-standards-detail.md` "Logging architecture: setup vs check"
for the bridge pattern (`check_log_init`/`CheckLogInit`).

### 7. Library-style tools return diagnostics; callers log them at level

A library-style tool is a script that other scripts call for data or structured
outcomes: `scripts/aitools-profile.sh` / `.ps1` and `scripts/register-hooks.py`
(deployed to `~/.aitools/bin/register-hooks.py`).

**`scripts/aitools-profile.sh` / `.ps1` contract:**

- **Data** goes to stdout only (`key<TAB>value` lines, or one JSON object with
  `--json`).
- **Diagnostics** are returned, not logged at level: every warning and error
  is an output line (`warn<TAB>...`, `error<TAB>...`) and is also written to
  `deploy.log` at `detail`. Its console log lines go to stderr (the
  library's stderr console option), so they never mix with data.
- **Summary rows, counters and the exit footer belong to the caller.** The
  tool writes no `write_summary` row and touches none of its caller's
  counters (its own counters, raised only by its OS guard and lib helpers
  such as `backup_file`, end with its process). It sets the library's stderr
  console option, which also turns recording off: its helpers log and count
  but write no record (its warnings and errors reach the run summary through
  its caller, below).
- **The caller** logs each returned line at its level -- `warn` with `write_warn
  <tool>` or `log_warn` (counted, recorded), `error` with `write_error <tool>
  <what> <the resolver's error line>` (counted, recorded) -- unless the caller
  documents why a
  class of warnings is handled another way. Documented exceptions today: the
  `aitools-lib` wrappers log resolver warnings at `detail`, because
  `setup-user-config`, the first script of every run, reports them once; and
  `setup-user-config` logs warnings that its own write corrects as `info`, and turns
  advice the user must act on into `write_action` (one warning that says what to
  do, and one ACTION).
- **Exit codes** are the tool's own (documented in its header and `--help`). A caller
  never passes them through as its own exit code (exit 2 from a setup script
  means a
  user abort, D-TS13).

**`scripts/register-hooks.py` summary JSON contract (`Q-HAK-2`):**

- `register-hooks.py` is **not** a direct `deploy.log` or run-summary-file
  writer. It writes a single structured JSON summary to stdout and optionally
  to `--summary-file <path>` (fields: `dry_run`, `python`, `hooks_root`,
  `harnesses` [per-harness `status` and `config_path`], `added`, `updated`,
  `verified`, `removed`, `preserved`, `warnings`, `errors`, `actions`,
  `user_actions`). Exit status is `0` on success (warnings possible) and `1` on
  validation, config, or write errors.
- Its callers (`scripts/setup-user-hooks.sh` and `scripts/setup-user-hooks.ps1`)
  parse the `--summary-file` JSON and emit every log line, counter increment,
  and run-summary record through `aitools-lib` (`write_summary OK`/`DETAIL`/
  `ACTION`, `write_warn`, `write_error`, `log_detail`, and PowerShell twins)
  under per-harness tool names (`claude hooks`, `antigravity hooks`,
  `cursor hooks`, etc.).

### 8. Log entries, warnings and errors across scripts

#### 8.0 Terms

- **Entry point**: a script that starts a run: `aitools`, `aitools install`,
  `aitools user init`, `build-package.sh`.
- **Run**: one invocation of an entry point, together with every script it
  runs.
- **Child**: a script that an entry point (or another script) runs as a
  separate script.
- **Relay**: the library's child runners, which run a child and relay its
  output: `run_child_relayed` (bash), `Invoke-ChildRelayed` (an in-process
  PowerShell child) and `Invoke-NativeRelayed` (a native command from
  PowerShell). Also the captured-output relays `relay_child_log` and
  `Send-ChildLog`.
- **Record**: one line of the run summary file.
- **Panel line**: one line of the end-of-run panel.
- **Tool**: a name from the tool name table
  (`@reference/script-standards-detail.md` "Tool name table").
- **Script name**: the name a script passes to `logging_init` /
  `Initialize-Logging`; it is the `<script>` field of the script's log lines.

Tool names and script names share one namespace: a script whose name equals a
tool name is that tool.

#### 8.1 Writers

Every bash and PowerShell script under `scripts/` (the setup scripts including
`setup-antigravity.{sh,ps1}`, `setup-user-antigravity.{sh,ps1}`, and unified
`setup-user-hooks.{sh,ps1}`, the entry points, the installers, `build-deploy.sh`,
`build-package.sh` and the helper scripts, the extensionless ones included) writes
log entries and run summary records only through the `aitools-lib.sh` / `.ps1`
helpers (8.2). It defines no logging functions of its own, and appends to no log
or run summary file directly. The only exceptions are the writers below.
`check-script-compliance` (`scripts/check-script-compliance.sh` / `.ps1`)
enforces this: its exception list matches this section and changes with it,
in both twins.

These writers keep their own logging until the unified-logging roadmap item
(GitHub issue #187) is implemented:

- the hooks (`shared/hooks/dispatch.py` and `shared/hooks/ait_hooks/` via
  `runtime.py` `log_hook` to `hook-dispatch.log` and `<hook-name>.log`,
  `runtime.py` `emit_compliance_log()` to `hook-compliance.jsonl`,
  `tool_ops_session_audit.py` to `tool-ops-audit.jsonl`, plus session
  `events.jsonl` telemetry);
- the Python tools (`ait-harvest.py` and `harness-db.py` to their component
  logs, section 3; `scripts/register-hooks.py` writes no log file directly and
  emits structured JSON via stdout / `--summary-file` for
  `setup-user-hooks.{sh,ps1}` to log through `aitools-lib`, section 7);
- the Perl helpers (they write no log file: diagnostics on stderr only);
- `shared/shell/aliases.*` (`clip2md.log`);
- the check library and the check scripts that log through it (`checks.log` /
  `checks.jsonl`, section 6);
- the package launcher stubs under `packaging/`;
- the files and code paths that execute without the library. They write to
  the console only and record nothing, except the truncation guard below:
  - `bootstrap.sh` and `bootstrap.ps1`, which execute before the aitools
    repository is cloned (`bootstrap.sh`: its OS-guard line and its `say` /
    `die` messages);
  - `hh.sh`, which is installed alone in `~/.local/bin` (its OS-guard line and its
    `hh:` messages), and `hh.ps1`;
  - the entry points `aitools` and `aitools.ps1` until they have loaded the
    library (it is found through `repoPath`): warnings found before are
    logged right after the load; an error that ends the run before it goes to
    stderr;
  - the PowerShell 7 version check of `aitools-profile.ps1`, before the
    library loads;
  - in the scripts `build-deploy.sh` generates: the truncation guard of
    `deploy-harness.sh`, which writes its log line to stderr and one ERROR
    record by hand, in the 8.4 format, before the library loads, and the
    embedded profile
    resolver of `setup-user-claude`, `-cursor` and `-settings`, which reports
    a failure to write its files on stderr before logging starts.

#### 8.2 Helpers

| Helper (bash / PowerShell) | deploy.log | Count | Run summary file |
|---|---|---|---|
| `log`, `log_ok`, `log_detail` / `Log`, `LogOk`, `LogDetail` | the line | none | none |
| `log_warn TEXT` / `LogWarn` | `[warn]` TEXT | warnings +1 | one WARN record, name = the script |
| `write_warn TOOL TEXT` / `Write-AitWarn` | `[warn]` TEXT | warnings +1 | one WARN record, name = TOOL |
| `write_action TOOL TEXT ACTION` / `Write-AitAction` | `[warn]` TEXT | warnings +1 | one WARN record (name = TOOL, text = TEXT) and one ACTION record (instruction = ACTION) |
| `log_error TEXT` / `LogError` | `[error]` TEXT | errors +1 | one ERROR record, name = the script, empty reason |
| `write_error TOOL WHAT REASON` / `Write-AitError` | `[error]` WHAT: REASON (WHAT alone when REASON is empty) | errors +1 | one ERROR record, name = TOOL |
| `error_reason OUTPUT EXIT_CODE` / `Get-AitErrorReason -Output -ExitCode [-ErrorRecord]` | OUTPUT as detail lines | none | none; returns one reason (8.3) |
| `write_summary OK\|DETAIL\|ACTION` / `Write-Summary` | none | none | the record |

The PowerShell helpers take the same arguments as their bash twins, in the
same order. "The script" is the logging script's script name (8.0). A helper
given an empty TOOL uses the logging script's name.

`write_summary` / `Write-Summary` given any other category (`WARN` and
`ERROR` included: a WARN or ERROR record comes only from the warning and
error helpers) writes no record. So that the call is not lost, it is one
`log_warn` of the calling script: `invalid summary category <CAT> -- not
recorded: <TOOL>: <TEXT>`.

The library's abort path (`_managed_abort` / `Invoke-ManagedAbort`) and the
relay (for a failed child that 8.3 says it does not record) log their own
error line at error level and count it without recording it; no other code
may use that path.

A caller does not log the output it passes to `error_reason` /
`Get-AitErrorReason`; the helper logs it as detail lines. The one exception
is a command whose output the caller streams to the console as it arrives
(logged line by line at info) and captures at the same time: when it fails,
its output appears in deploy.log twice, once as it streamed and once as
detail.

A library-style tool (section 7) sets the library's stderr console option,
which also turns recording off: its helpers log and count but write no
record, and its warnings and errors reach the run summary through its caller
(section 7).

#### 8.3 Rules

- **Recorded at the source.** Each warning and error is recorded once, by
  the script that logs it. Every script of a run inherits the run summary
  file, so a parent and its children follow the same rule.
  - **Managed files.** A managed file deployed through
    `deploy_managed_file` / `Deploy-ManagedFile` is recorded by the library
    at the source: a skipped review is one warning and a failed deploy one
    error (its reason the write, AI merge, adopt-filter or validation
    error), each under the tool name the caller passes. The caller adds no
    record of its own for them, and the deploy tracker
    (`deploy_tracker_record` / `Record-DeployOutcome`) writes the tool's OK
    status record and DETAIL records only.
- **A WARN or ERROR record is one warning or one error**, never a tool's
  status. A tool's status is its OK record, and it is never recoloured.
- **Children.**
  - **Relayed lines.** The relay prints a child's lines. It mirrors the
    structured lines (`[<time>] [<script>] [<level>] <message>`) to
    deploy.jsonl. Only the outermost relay mirrors: a process that runs
    inside a relay writes no deploy.jsonl records of its own (neither its
    relays nor its jsonl option), because the outer relay already mirrors
    every structured line it prints. A runner may also ask a relay not to
    mirror (a child that writes its own deploy.jsonl records) or to print only
    the `warn` and `error` lines (a child whose other output is not shown). It
    counts the `warn` and `error` lines, but not the exit
    footer (`COMPLETED with ...`, `FAILED with ...`), in the child counts.
    A child's warnings are not added to the parent's warning count.
  - **A failed child** (non-zero exit, a throw, or error lines with exit 0)
    is one error of the parent, counted in its error count.
  - **Recording that error.** The relay records it only when the child
    recorded no ERROR record while it was executing. Otherwise it is logged at error
    level and counted, but not recorded again.
  - **Its name** is the summary tool given to the relay. Without one, it is
    the base name, without extension, of the first argument ending in `.sh`
    or `.ps1`, else the relay's label.
  - **Its WHAT** is `<label> failed (exit <N>)`, or `<label> failed
    (exception)` when an in-process PowerShell child threw.
  - **Its REASON**, the first that applies:
    - the exception message (a throw);
    - `error_reason` over the child's last 20 stderr lines (bash and native
      children: the relay tees stderr, which still reaches the console), or
      over the error records it wrote (in-process PowerShell children);
    - `error_reason` over its last stdout line that is not a warning line
      (its last warning line when it printed nothing else).
  - **A user abort (exit 2)** keeps its outcome. The relay records it, as
    one record, unless the child recorded an abort record while it was
    executing: a WARN record with the text `aborted by user`, or an ERROR
    record with the reason `aborted by user` (so an abort inside a relayed
    child that runs its own relay is recorded once, by the innermost relay).
    The child's other WARN and ERROR records do not count. The runner never
    writes a second one.
    - A runner may ask the relay to record a child's abort as a warning
      instead of an error. `deploy-harness` aborted: one WARN record
      (`harness files`, `aborted by user`), counted as one warning of the
      parent, not an error; the run stops with exit 2.
    - Any other child aborted: one ERROR record (`<label> failed (exit 2)`,
      `aborted by user`), counted as one error of the parent; the run
      continues.

    The child's own abort line is logged and counted, not recorded.

- **Each script counts its own warnings.** Its exit footer reports its own
  warning count, and an error count that includes its failed children.
- **Every error has a reason.** An error states what failed (WHAT) and why
  (REASON). `error_reason` derives the reason, taking the first of these that
  applies:
  1. a known build-failure signature (`diagnose_build_failure` /
     `Diagnose-BuildFailure`), as `<NAME>: <REMEDY>`;
  2. the exception message, when an exception is given (PowerShell);
  3. the first line of the output that is not a warning line and matches an
     error marker:
     - a word that ends in `error:`, in any case (for example `error:`,
       `Error:`, `ERROR:`, `SyntaxError:`, `Write-Error:`; the word may
       contain letters, digits, `-` and `_`), at the start of the line or
       after a space;
     - `fatal:`, in any case, at the start of the line or after a space;
     - `E:` followed by a space, at the start of the line;
     - `syntax error`, in any case, anywhere in the line;
  4. the last non-empty line of the output that is not a warning line;
  5. `exit <N>`, when the output has a warning line (every non-empty line
     is one);
  6. `no output (exit <N>)`.

  Before matching, CR, ANSI CSI sequences (`ESC [` ... final byte) and a
  leading `[<time>] [<script>] [<level>]` prefix with the space after it
  (the level in any case) are removed from each line. A warning line, one
  whose prefix has the level `warn` (`[<time>] [<script>] [warn]` and a
  space, decided before the prefix is removed), is never taken as the reason
  by rules 3 and 4. The full output
  is logged as detail lines (`output: <line>`, CR and ANSI CSI sequences
  removed, the prefix kept), empty lines skipped. Where perl is missing or
  fails, the bash `error_reason` skips rule 1 and says so in a detail line.

- **What is a warning.**
  - A warning reports something that is wrong, or that still needs the
    user. Examples: a tool not authenticated; a managed file left differing
    after a skipped review; local edits overwritten in a non-interactive run;
    a step under `--force` that loses data (a corrupt file rewritten, a merge
    that drops fields), which is still a warning.
  - A step the user explicitly asked for in the same run, and that completed
    as asked, is logged at info, not as a warning. Example: an overwrite
    under `--force`.
- **Outside a run** (no `AITOOLS_SUMMARY_FILE`), nothing is recorded.
- **Fail-safe.** A record that cannot be written is ignored, as a log line
  is (section 5). This extends section 5's one sanctioned silent failure to
  records.

#### 8.4 Run summary file format

- An entry point that finds `AITOOLS_SUMMARY_FILE` unset creates the file
  (empty) and exports its path. One that finds it set writes to that file
  and does not create it.
- The file is UTF-8, with one record per line and fields separated by `|`.
- A writer replaces CR and LF in any field with a space, and `|` with `/` in
  every field except an ACTION's `<instruction>`.

```text
OK|<tool>|<status>
DETAIL|<tool>|<detail>
WARN|<name>|<text>
ERROR|<name>|<what>|<reason>
ACTION||<instruction>
```

| Field | Meaning |
|---|---|
| `<tool>` | A tool name (8.0) |
| `<name>` | `<tool>` when the writer names one; otherwise the logging script's name |
| `<status>` | The tool's state when it is fine: a version, `verified`, `n/a (<reason>)` |
| `<detail>` | One item of the tool's outcome (`added: <item>`) |
| `<text>` | What is wrong, or what to do |
| `<what>` | The step that failed |
| `<reason>` | Why it failed (8.3); empty only for an error recorded by `log_error` |
| `<instruction>` | The command or step the user must take |

**Reader rules**:

- For an ACTION record, everything after the second `|` is the instruction.
- For other kinds, a missing trailing field is empty (so a 3-field ERROR
  record has an empty reason), and extra fields are joined back with `/`.
- A record of an unknown kind, or any record other than ACTION with an empty
  name or tool, is skipped and logged at detail; the detail line quotes the
  skipped record verbatim.

#### 8.5 Panel format

**When it is drawn.** The entry point that created the file draws it once,
at the end of the run, and then deletes it. An entry point that did not
create the file draws nothing (`summary_begin` / `Start-AitSummary`). When
`AITOOLS_PRESERVE_SUMMARY=1`,
a copy is kept as `last-summary.txt` in the log directory. Nothing is drawn
when the file is missing or empty.

**Notation.** `X*` means zero or more X; `X+` one or more; `[X]` optional;
`"..."` literal text; `<x:16>` the field padded with spaces to 16
characters, never cut; `<x:70>` the field cut to 70 characters (below).

```text
panel         = blank rule green-block yellow-block red-block [action-block] rule
blank         = an empty line
rule          = bash: U+2500 x 56; PowerShell: "-" x 60
green-block   = (green-line detail-line*)*
yellow-block  = (yellow-line detail-line*)* [more-line]
red-block     = (red-line detail-line*)* [more-line]
action-block  = blank action-header action-line+
green-line    = "  [ok]  " <tool:16> " " <status>
yellow-line   = "  [!]   " <name:16> " " <text:70> [" (x" N ")"]
red-line      = "  [ERR] " <name:16> " " <what> [": " <reason>]   (cut below) [" (x" N ")"]
detail-line   = 26 spaces <detail>
more-line     = 8 spaces "+" N " more in deploy.log"
action-header = "  ACTION REQUIRED -- run before tools are ready:"
action-line   = "  >>  " <instruction>
```

**Rules.**

- **Green**: one line per tool that has an OK record and no WARN or ERROR
  record under its name. A tool's first OK record gives its position and
  its status.
- **Yellow and red**:
  - every WARN / ERROR record, in file order;
  - identical records (same name and text; for errors, same name, what and
    reason) collapse into the first, followed by `(xN)`;
  - after collapsing, at most 20 lines per section; the rest are counted in
    one `more-line`.
  - DETAIL lines do not count toward the 20.
- **DETAIL lines** follow their tool's first panel line, in its colour. A
  tool's DETAIL lines are not shown when that line is beyond the cap or does
  not exist.
- **ACTION lines** keep file order; identical ones are shown once.
- **Cutting.**
  - Lengths and padding count Unicode code points, in every locale.
  - `cut(s, n)`: `s` itself when it is at most `n` code points long;
    otherwise its first `n - 3` code points followed by `...`.
  - A yellow line's `<text>` is `cut(text, 70)`.
  - A red line, with `w` = the length of `<what>` and `r` = the length of
    `<reason>`:
    - with an empty reason, the line is `cut(what, 70)` with no `": "`;
    - otherwise, if `w + 2 + r <= 70`, both are shown whole;
    - otherwise `<what>` becomes `cut(what, max(20, 70 - 2 - r))`, and then
      `<reason>` becomes `cut(reason, 70 - 2 - w')`, where `w'` is the new
      length of `<what>`. The `": "` separator counts toward the 70.
  - Green status, DETAIL and ACTION lines are not cut.
- **Colours**:
  - bash: green 32, yellow 33, red 31, ACTION bold magenta 1;35 (ANSI);
  - PowerShell: `Green`, `Yellow`, `Red`, `Magenta`;
  - a `more-line` and DETAIL lines take their section's colour.

#### 8.6 State and events

| State | Owner | Changed by | Read by |
|---|---|---|---|
| `WARNINGS` / `$script:warnings` | each script process | `log_warn`, `write_warn`, `write_action`, the relay (a child's abort recorded as a warning) | exit footer; `read_menu_choice` end-of-input fallback |
| `ERRORS` / `$script:errors` | each script process | `log_error`, `write_error`, the relay (a failed child) | exit footer (exit 1); fan-out validation |
| `AITLIB_CHILD_WARNINGS` / `AITLIB_CHILD_ERRORS` (`$script:AitLibChildWarnings` / `$script:AitLibChildErrors`) | the parent, per relayed child | the relay | the relay's failure decision (the error count and the exit code) |
| Run summary file | the run | the helpers of 8.2; the writers of 8.1 | the panel; the relay (ERROR records and abort records written while a child was executing); ACTION de-duplication; checks that inspect it |
| `deploy.log`, `deploy.jsonl` | the log directory (`~/.aitools/logs/`, or `AITOOLS_LOG_DIR`) | the helpers of 8.2; the writers of 8.1 | people, telemetry |

| Event | Effect |
|---|---|
| An entry point starts | Creates and exports `AITOOLS_SUMMARY_FILE` unless it is already set |
| `logging_init` / `Initialize-Logging` | Counts reset to 0; the run summary file is untouched |
| A warning helper | Logged; warning count +1; one WARN record (plus an ACTION record for `write_action`) |
| An error helper | Logged, with its reason when it has one; error count +1; one ERROR record |
| `write_summary` | Its record is appended as written |
| The relay sees a child's line | Printed; a structured line mirrored to deploy.jsonl; a warn or error line (not the exit footer) adds 1 to the child count |
| A child fails | Parent error count +1; one ERROR record from the relay only if the child recorded none (8.3) |
| A child aborts (exit 2) | As 8.3, recorded once, by the relay: `deploy-harness` (recorded as a warning at the runner's request), one WARN record and parent warning count +1, and the run stops with exit 2; any other child, one ERROR record and parent error count +1, and the run continues |
| Exit footer | The script's counts; exit 1 when its error count is above 0 |
| The entry point that created the file ends | Panel drawn (8.5); file deleted; `last-summary.txt` kept when `AITOOLS_PRESERVE_SUMMARY=1` |

## Migration status

The location/rotation migration across `aitools-lib.{sh,ps1}`, `harness-db.py`,
hooks, `check-lib`, and `clip2md` is tracked in plan §14.3. After migration,
no log path uses the old literals (`.local/state`, `Library/Logs`,
`%LOCALAPPDATA%\aitools`) (§20.3 M4). The literals still appear legitimately
for install paths (`%LOCALAPPDATA%\bin\NASM`, `%LOCALAPPDATA%\Programs\...`)
and for the package path's root log directory (the `AITOOLS_LOG_DIR`
override above).

## Cross-references

- Per-script helper API + levels: `@.claude/rules/script-standards.md`
- Helper detail, check architecture, console colors: `@reference/script-standards-detail.md`
- When to use which helper, the tool name table and the severity guide:
  `@reference/script-standards-detail.md` "End-of-run summary"
- User-scoped namespace (`~/.aitools/`): `@.claude/rules/aitools-workspace.md`
- Hook observe-mode logs: `@.claude/rules/hook-rollout.md`
- Antigravity operational reference: `@reference/tool-ops-antigravity.md`
- Harness-agnostic hooks architecture: `@plans/harness-agnostic-hooks/design.md`
- Plan: `plans/harvest-archive-resilience.md` §14
