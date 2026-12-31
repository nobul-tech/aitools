# Managed File Deployment

## Intent

### Purpose

Specify the interactive managed-file deployment system (`deploy_managed_file` /
`Deploy-ManagedFile`), its review menus, AI merge flow, `[x]abort` contract,
non-interactive fallbacks, and JSON field-level review.

### Scope

Deployment state machine, return values, menu choices, console I/O helpers,
abort semantics, backup and restore guarantees, and JSON config review across
bash and PowerShell setup scripts.

### Audience

Agents and maintainers modifying `scripts/aitools-lib.{sh,ps1}` or any setup
script calling `deploy_managed_file` / `Deploy-ManagedFile`.

Specification for the interactive file deployment system used by setup scripts
(`deploy-harness` (`~/.aitools`), `setup-user-claude`, `setup-user-agents`,
`setup-user-cursor`, `setup-user-antigravity`, `setup-user-skills` (fallback),
`setup-user-hooks` (multi-harness registration via
`~/.aitools/bin/register-hooks.py`), `setup-user-mcp` (Claude Code +
Antigravity MCP), the library's skills fan-out, and the skill and harness
blocks that `build-deploy.sh` generates).

v1.4 (2026-12-31, mission `Med21-002-refs-prune-logging`): lint fixes, no
change of meaning: a long status line re-wrapped (PR #295 follow-up);
terminal lines quoted in code spans lose their leading spaces, which the text
now states (`MD038`); `Uncommitted change in <repo>` is a code span
(`MD033`); the pipes in the validation table's regex are escaped (`MD056`).
v1.3 (2026-12-30, Batches 1-3b): adopts Option AGY-Direct (RFIs `e7bd-14`,
`e7bd-15`, `e7bd-28`), retiring the former Antigravity bootstrap plugin; adds
staged `~/.aitools/instructions/USER.md` (`render_user_instructions` /
`Get-RenderedUserInstructions`, `MANAGED_NO_REVIEW=true`), universal
`~/.agents/skills/` fan-out (`setup-user-agents.sh/.ps1`,
`agents_skills_applicable` / `Test-AgentsSkillsApplicable`), native
Antigravity `~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}` fan-out,
Cursor `~/.cursor/rules/user-preferences.mdc` (RFI `e7bd-16`), zombie
`~/.cursor/AGENTS.md` cleanup, P-2 `cursor-cloud` skill gate (RFI `e7bd-17`),
presence guards on `~/.cursor` and `${GROK_HOME:-~/.grok}`, generic
`toml_config_merge` / `Invoke-TomlConfigMerge` + `[compat.cursor] = false`
fleet defaults, and dead dotprofile `claude/{rules,skills}/` cleanup.
v1.2 (2026-12-12, mission `689c-5-fix-uv-python-upgrade`): adds `setup-python`
(`scripts/setup-python.sh/.ps1`) to `read_menu_choice` / `Read-MenuChoice`
users for its interactive Python minor/major upgrade menu (`[u/i/s/x]` +
`[y/n]` default prompt).
v1.1 (2026-12-11, mission `1d6c-37-w4-2a-deploy-config-refs`): historical
record of the former Antigravity bootstrap plugin (superseded in v1.3 by
Option AGY-Direct), Antigravity MCP reconciliation (3-state read-only
`config.json.plugins` guard), two-stage Python 3.10+ hook engine
(`deploy-harness` `tree` staging + `.aitools-hooks-manifest` ->
`setup-user-hooks` -> `~/.aitools/bin/register-hooks.py`), and single global
`~/.gemini/config/hooks.json` (RFI `1d6c-19`).

## Overview

When `aitools install` deploys a managed file (CLAUDE.md, rules, skills,
hooks, deployed JSON), it compares SOURCE against LOCAL:

- **SOURCE**: the file in the repo (aitools or dotprofile) being deployed. It
  is the source of truth.
- **LOCAL**: the deployed copy on disk.

There is no ancestor and no deploy state: the only comparison is SOURCE
against LOCAL. When they differ in an interactive run, the user sees a diff
and one review menu. Accept & adopt and merge & adopt copy the result into
the repo file (the adopt target) in the same step, so the next run finds
SOURCE, LOCAL and the repo identical and asks nothing.

The choices, their effects and the failure handling are governed by
`@.claude/rules/agentic-standards.md` "Managed-file review choices and
merge". This file is the implementation detail.

## Functions

| Function (PS1) | Function (bash) | Purpose |
|----------------|----------------|---------|
| `Deploy-ManagedFile` | `deploy_managed_file` | Orchestrate one file: compare, review, back up, write LOCAL and the adopt target, validate, restore on failure |
| `Prompt-DiffReview` | `prompt_diff_review` | Text files: show the diff and the review menu, return the choice (and the merged content for merge) |
| `Review-JsonFields` | `review_json_fields` | JSON files: review field by field; SOURCE owns every field; write adopted values into the adopt target |
| `Initialize-DeployTracker` | `deploy_tracker_init` | Reset the outcome counters before a deploy loop |
| `Record-DeployOutcome` | `deploy_tracker_record` | Count one outcome (including `failed`, and `removed` for a deployed copy a fan-out consumer backed up and deleted) and write its DETAIL record; an unknown outcome is logged with `log_error` and counted as `failed` (outcomes are matched case-sensitively). It writes no WARN or ERROR record for `skipped` or `failed`: the library recorded those when they happened (see "Return Values") |
| `Write-DeployTrackerSummary` | `deploy_tracker_summary` | Write the loop's status: one OK record with the non-zero counts `N added, N updated, N accepted, N removed, N verified, N failed` (no count at all: `n/a (nothing to deploy)`, PR #118 at f69e2db). It writes no WARN or ERROR record; the tool's skipped and failed files are already recorded, so its panel line is yellow or red (`@reference/logging.md` 8.5) |
| `Read-HarnessManifest` | `read_harness_manifest` | Read the rules or skills manifest (`-Kind` / KIND `rules` or `skills`): each name's source or `retired`, invalid lines reported, a bad header reported as `header-bad`; `Read-RulesManifest` / `read_rules_manifest` wrap it for rules (`deploy-harness` also maintains `~/.aitools/hooks/.aitools-hooks-manifest` via `harness_manifest_plan` / `Get-HarnessManifestPlan`) |
| `Get-RuleNameKind` | `rule_name_kind` | Classify a name in `~/.aitools/rules`, case-insensitively: `hidden`, `backup` (`*.bak.*`), `rule` (`*.md`), `other` |
| `Get-SkillNameKind` | `skill_name_kind` | Classify a name in `~/.aitools/skills`, case-insensitively: `hidden`, `backup` (`*.bak.*`), `skill` |
| `Test-FanoutTextEqual` | `fanout_text_equal` | 0 equal ignoring trailing CR/LF, 1 differ, 2 unreadable |
| `Test-FanoutDirMatches` | `fanout_dir_matches` | 0 when every file of a deployed skill directory matches a harness copy (`*.bak.*` ignored, symlinks and special files rejected), 1 otherwise, 2 unreadable |
| `Backup-Dir` | `backup_dir` | Copy a directory to `<dir>.bak.<UTC>` (`-<n>` on a name clash) and keep the newest 5 (old backups matched by literal name); reports `BACKUP_DIR_OK` / `$script:BackupDirOk`, the path and the reason (`no directory`, `no top-level *.md`, `cannot list`, `copy failed`). A half-made copy is removed, or renamed `<dir>.bak.incomplete.<UTC>` (never pruned) when that fails. Skips a directory with no top-level `*.md` (extension case-insensitive), so it never copies `~/.claude/skills`, `~/.cursor/skills` or `~/.cursor/rules` (PR #118 at ec6c4ac) |
| `Invoke-HarnessSkillsFanout` | `fanout_harness_skills` | Fan `~/.aitools/skills` out to one tool's skills directory (`claude skills`, `agents skills`, `cursor skills` in `cursor-cloud` only): deploy every file of every non-retired skill, adopt target from the manifest, retired prune, optional collision skip list (`SKIP_SKILLS` / `-SkipSkills`), status record (`@reference/skills.md` section 6) |
| `Test-AgentsSkillsApplicable` | `agents_skills_applicable` | Strictly filesystem presence guard for `setup-user-agents`: checks `~/.gemini/config`, `~/.cursor`, `${GROK_HOME:-~/.grok}`, `${CODEX_HOME:-~/.codex}`, `${OPENCODE_CONFIG_DIR:-~/.config/opencode}`, or `~/.agents` so `~/.agents/` is never created when no consumer is installed |
| `Get-RenderedUserInstructions` | `render_user_instructions` | Single-pass literal interpolation of the 5 user-instructions placeholders plus the `## Machine-Specific` footer matching `setup-user-claude` byte-for-byte; used by `deploy-harness` to stage `~/.aitools/instructions/USER.md` |
| `ConvertTo-AntigravityRule` | `antigravity_rule_from_md` | Convert `~/.aitools/rules/<name>.md` for `~/.gemini/config/rules/<name>.md`: strip BOM/existing frontmatter, normalize LF, prepend `trigger: always_on` and the `aitools-fanout` marker; paired with `Test-AntigravityFanoutRule` / `antigravity_rule_is_fanout`, `Test-AntigravityRuleBytes` / `antigravity_rule_check_bytes` (`< 24,000 B`), and `Test-AntigravityRulesBudget` / `antigravity_rules_check_budget` (`60,000 B` advisory warning) |
| `Get-AntigravityEnabledPluginInfo` | `antigravity_enabled_plugin_info` | Read-only 3-state inspection of `~/.gemini/config/config.json` (`plugins.<name>.enabled`, fallback plugin manifest `disabled`) and installed plugins under `~/.gemini/config/plugins/` (with POSIX `python3` fallback when `node` is absent): collects enabled plugin MCP servers and skill names for `setup-user-antigravity` (`skills.json` `"exclude"`, `exclude_plugin="aitools"`) and `setup-user-mcp`; never modifies `config.json` |
| `Invoke-AntigravityMcpReconcile` | `antigravity_reconcile_mcp` | Read-then-merge managed MCP servers (`chrome-devtools-mcp`, migrating legacy `chrome-devtools`, plus `vercel` and `webflow`) into `~/.gemini/config/mcp_config.json`, skipping any server owned by an enabled Antigravity plugin via the 3-state guard; backup, clobber check, corrupt refusal without `--force`, post-write validation |
| `Invoke-TomlConfigMerge` | `toml_config_merge` | Generic read-then-merge TOML writer supporting managed fleet defaults JSON plus `profile.json` overrides, backup before write, and post-write re-render validation with rollback; backwards-compatible wrapper `Invoke-GrokConfigMerge` / `grok_config_merge` |
| `Test-CursorCloud` | `is_cursor_cloud` | Environment predicate (`cursor-cloud` on Linux via `AITOOLS_ENVIRONMENT` / `CURSOR_AGENT_SOCKET`) gating `~/.cursor/skills/` fan-out (RFI `e7bd-17`) |
| `Adopt-ManagedFile` | `adopt_managed_file` | Back up and write an adopt target. Used inside `deploy_managed_file` for review adopts; called directly only by reverse discovery of user-created hooks and skills (no SOURCE; see "Shell Script Deployment Detail") |
| `Sync-ManagedJson` | `sync_managed_json` | Profile-mirror regime for `settings.json` (see "JSON Config Review Detail"); unchanged |
| `Prompt-JsonFieldReview` | `prompt_json_field_review` | Per-leaf prompt used by `sync_managed_json` and `review_json_fields` |
| `Read-MenuChoice` | `read_menu_choice` | Read one menu answer: only an offered answer counts, anything else asks again, EOF takes the default; every answer logged at `detail` (see "Menu answers") |
| `Invoke-DotprofileCommitPush` | `dotprofile_commit_push` | Commit one dotprofile file (pathspec) and push it (N-Q2); sets `AITLIB_DOTPROFILE_PUSH` |
| `Write-ManagedFiles` | `_managed_write` | Snapshot, back up, write and validate LOCAL and the adopt target as one step; restore on failure |

Removed 2026-10-21: `Try-AutoMerge` / `try_auto_merge`, the deploy-state
helpers (`Initialize-DeployState`, `Get-DeployState`, `Update-DeployState`,
`Get-DeployShadow` and their bash twins), and the auto-merge menu.

### Signatures

bash:

```text
deploy_managed_file SRC_CONTENT DEST TOOL_NAME ITEM_NAME [ADOPT_PATH [ADOPT_FILTER]]
    sets MANAGED_FILE_RESULT
prompt_diff_review DEST NEW_CONTENT ADOPT_OFFERED(0|1) [CUR_CONTENT]
    sets DIFF_REVIEW_RESULT (and MERGED_CONTENT for merge)
review_json_fields SRC_FILE DEST ADOPT_PATH
```

PowerShell:

```text
Deploy-ManagedFile -Content -DestPath -ToolName -ItemName [-AdoptPath] [-AdoptFilter]
Prompt-DiffReview -FilePath -NewContent -AdoptOffered [-CurrentContent]
Review-JsonFields -SourceFile -DestPath -AdoptPath
Record-DeployOutcome -Outcome failed -ToolName <tool> -ItemName <item>
Write-DeployTrackerSummary -ToolName <tool>
```

- `ADOPT_PATH` / `-AdoptPath` is the absolute path of the repo file that is
  the source of truth for this LOCAL. Empty means adopt and merge are not
  offered.
- `ADOPT_FILTER` (bash: optional 6th argument, the name of a function that
  reads LOCAL content on stdin and prints the adopt-target content) /
  `-AdoptFilter` (PS1: optional scriptblock) turns LOCAL into adopt-target
  content before the write. Text files only. A filter that fails or prints
  nothing makes the step `failed` with nothing written. Used for the
  CLAUDE.md template; see "Markdown files".
- A `DEST` ending in `.json` is reviewed field by field (`review_json_fields`);
  anything else is text (`prompt_diff_review`).

## State Machine

Target model, approved 2026-10-21 (`.claude/rules/agentic-standards.md`
"Managed-file review choices and merge"). SOURCE is the source of truth;
there is no ancestor and no deploy state. Implemented in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1` (mission SOURCE-TRUTH).

```text
Source content
    |
    +-- LOCAL missing          --> write SOURCE --> "created"
    +-- LOCAL == SOURCE        --> "verified"
    +-- LOCAL differs
         +-- non-interactive / EOF / --force --> write SOURCE (backup) --> "updated"
         +-- interactive --> Review Menu
              +-- [o]verwrite       --> write SOURCE (backup)                 --> "updated"
              +-- [a]ccept & adopt  --> keep LOCAL + copy to repo now (backup) --> "accept & adopt"
              +-- [m]erge & adopt   --> AI merge (text only) --> write LOCAL
              |                         + copy to repo now (backups)          --> "accept & adopt"
              +-- [s]kip            --> nothing written, warning recorded     --> "skipped"
              +-- [x]abort          --> log error (not recorded), exit 2
    Any write/merge/validation failure --> restore backups, write_error with the reason, continue
JSON files: the same choices per differing field (no [m]erge); SOURCE owns every field.
```

## Menus

There is one review menu. It appears only when LOCAL differs from SOURCE in
an interactive run. The options and their order are normative; the exact
wording is set by the implementation (mission SOURCE-TRUTH; diff display
and menu text, mission DIFF-UX, 2026-10-21), identical in
bash and PS1 (`check-post-push` step 29).

### Text files (`prompt_diff_review`)

The diff is shown first, LOCAL -> SOURCE, under a one-line legend (see
"Diff Mechanism Detail"): `-` lines are only on this machine, `+` lines
only in the repo, so the diff reads as what `[o]verwrite` changes here. The
menu says what each choice does to those lines. With an adopt target
(`ADOPT_OFFERED=1`; `<adopt path>` is the adopt target's path). The
`[REVIEW]` line is the only text above the legend; the diff headers name
both files:

```text
[REVIEW] <LOCAL path> differs from source.

  red - = only on this machine   green + = only in the repo

--- this machine  <LOCAL path>
+++ repo          <adopt path>
@@ -1,3 +1,3 @@
 # Title
-my local line
+repo line
 end

  [o]verwrite       : this machine gets the green + lines (backup kept)
  [a]ccept & adopt  : the repo gets the red - lines (your version) -> <adopt path>
  [m]erge & adopt   : AI combines both; written to this machine and <adopt path>
  [s]kip            : nothing written; asked again next run
  [x]abort          : stop this script (exit 2)
  choice [o/a/m/s/x]:
```

Without an adopt target (`ADOPT_OFFERED=0`), adopt and merge are not
offered, and the `+++` header reads `source (embedded)`:

```text
--- this machine  <LOCAL path>
+++ repo          source (embedded)
...
  [o]verwrite       : this machine gets the green + lines (backup kept)
  [s]kip            : nothing written; asked again next run
  [x]abort          : stop this script (exit 2)
  choice [o/s/x]:
```

Only an offered letter counts (any case, surrounding whitespace ignored).
An empty line (bare Enter), a word such as `skip`, or a letter the menu
does not offer (`a` or `m` without an adopt target) asks again: the menu
prints `please type one of o/a/m/s/x` (indented by two spaces; the offered
letters) and the `choice [...]` prompt again, and nothing is applied until an
offered letter arrives (commander, 2026-11-13: "no default or other characters should
re-ask"; until then an unrecognised answer selected `overwrite`). EOF still
selects `overwrite` (see "Non-Interactive Behavior"). Every answer is logged
to deploy.log at `detail`. The answer is read with `read_menu_choice` /
`Read-MenuChoice` (see "Menu answers" below).

### JSON files (`review_json_fields`)

One review per differing field (key path; a whole array is one field),
showing the LOCAL and SOURCE values. With an adopt target:

```text
  [o]verwrite      : source value -> local          (or: remove from local (not in source))
  [a]ccept & adopt : keep the local value -> write it to the repo now
  [s]kip           : leave this field unchanged; asked again next run
  [x]abort         : stop this script (exit 2)
```

Without an adopt target, `[a]` is not offered. There is no `[m]erge` for
JSON. Overwrite, adopt and skip apply to one field; abort applies to the
script. The prompt lists the offered letters (`choice [o/a/s/x]` with an
adopt target, `choice [o/s/x]` without one — including for a field only in
LOCAL, where `[o]verwrite` displays `remove from local (not in source)` and
deletes the key from LOCAL); as for text files, any other answer asks again
and EOF takes the safe default (`o` for differing/source-only fields, `s`
for a field only in LOCAL so accidental EOF never deletes local keys).

### Menu answers (`read_menu_choice` / `Read-MenuChoice`)

Every choice menu reads its answer through one helper pair in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`, which reads through
`read_tty_choice` / `Read-ConsoleChoice`:

```text
read_menu_choice VAR "VALID" DEFAULT "DEFAULT_DESC" "CONTEXT" "PROMPT"
$c = Read-MenuChoice -Valid @(...) -Default <a> -DefaultDesc <d> -Context <c> -Prompt <p>
```

- It prints PROMPT (as data) before every read; the caller prints the menu
  lines.
- An answer in VALID (lowercased, surrounding whitespace trimmed) is
  returned and logged at `detail`: `menu answer (<CONTEXT>): "<typed>" ->
  <answer>`.
- Anything else prints `please type one of <VALID joined by />` (indented by
  two spaces) and asks again; logged as `... -> not one of <...>, asked
  again`.
- EOF returns DEFAULT (`read_tty_choice` / `Read-ConsoleChoice` log their
  EOF warning); logged as `menu answer (<CONTEXT>): EOF -> <DEFAULT>`.
  `read_tty_choice` / `Read-ConsoleChoice` return `""` both at EOF and for a
  typed empty line, so the helper treats the read as EOF when
  `READ_TTY_EOF=1` / `$script:ReadConsoleEof` is set after it, or when the
  answer is empty and the warnings counter rose during the read (their EOF
  branch warns).
- After 50 unrecognised answers in a row it logs a warning and returns
  DEFAULT, so an input that ends without being detected cannot loop forever.
- It is never called in a `--force` or non-interactive run: the menu
  functions return their default before showing a menu.

Users: the review menus, the AI merge preview (`y r n`, EOF `n`), the
user-init menus and confirms in `scripts/aitools` / `aitools.ps1`,
reverse discovery in `setup-user-hooks` / `setup-user-skills` (`a adopt s
skip`, EOF `s`), and the Python minor/major upgrade menu in
`scripts/setup-python.sh` / `setup-python.ps1` (`u i s x`, EOF `s`, `[x]abort`
exit 2; plus `y yes n no`, EOF `n` for `[i]nstall` default confirmation).
`shared/shell/aliases.*` cannot load the library: it loops the same way
locally, without logging.

### [x]abort

`[x]abort` logs an error and exits 2. The abort line is logged and counted
in the script, not recorded in the run summary file: the runner records
the abort (`@reference/logging.md` 8.3, "A user abort"). A bare exit 2 is a
user abort (D-TS13 as decided 2026-10-21). Abort ends this setup
script (exit 2). What happens next depends on which script exited 2 and
which runner launched it (kept by the commander 2026-10-26):

| Script that exits 2 | Installer (`aitools install`, or run directly) | `aitools` sync (no arguments, `gitpull`) |
|---|---|---|
| `deploy-harness` | Step 23 (`run_harness_step` in `@scripts/aitools-install.sh` / `Invoke-HarnessStep` in `@scripts/aitools-install.ps1`) records one warning, `write_warn "harness files" "aborted by user"`, renders the summary and exits 2: Step 24 does not run. `aitools install` reads the exit 2, logs "Installer aborted by user", renders the summary and exits 2 | `deploy_configs` in `@scripts/aitools` / `Deploy-Configs` in `@scripts/aitools.ps1` call `deploy_abort` / `Invoke-DeployAbort` (one warning, `write_warn "harness files" "aborted by user"`) and stop: no further deploy script, no version tag (`gitpull`). The entry point renders the summary and exits 2 |
| Any other setup script (`setup-user-*`, `setup-cursor-ide-mcp`, tool setup scripts) | `validate_and_run` / `Invoke-ValidatedScript` treat it as a failure: the relay records one error, WHAT `<label> failed (exit 2)`, REASON `aborted by user`, counted in the installer's error count; the install continues | `deploy_configs` / `Deploy-Configs` treat it as a failure: the relay records one error, WHAT `<label> failed (exit 2)`, REASON `aborted by user`, counted as an error; the remaining deploy scripts run |

`aitools user init` launches `setup-user-hooks` directly: exit 2 there logs
"user init: aborted by user" and `user init` exits 2. `bootstrap.sh` does not
distinguish exit 2 (any installer failure prints "Installer reported issues"
and continues to `user init`); `bootstrap.ps1` does not check the
installer's exit code.

## Non-Interactive Behavior

The run is non-interactive when any of these holds:

- `AITOOLS_FORCE=1` (`--force` / `-Force` on `aitools` and `aitools install`)
- stdin is not a terminal, or the controlling terminal cannot be opened
  (`tty_interactive` / `Test-InteractiveConsole`)
- EOF at a prompt (input ended): a warning is logged

An empty or unrecognised answer typed at an interactive prompt is not one
of these: it asks again (see "Menus").

Then no menu is shown and `overwrite` is selected: SOURCE is written to LOCAL
(backup kept) and the result is `updated`. No AI merge runs. The decision is
logged to deploy.log: under `--force` at info, because the user asked for the
overwrite in this run; with no terminal, as a warning recorded under the
tool name, because local edits were overwritten without a review (EOF has
its own warning, above)
(`@reference/logging.md` 8.3, "What is a warning"). For JSON, each differing
field takes the SOURCE value; a field only in LOCAL stays in LOCAL on
non-interactive runs without `--force` (safe default), while explicit
`--force` / `-Force` removes it (logged at `info`) so LOCAL strictly
converges to SOURCE (RFI `1d6c-27`, Incident `#185`).

**Read-only copies.** A caller marks LOCAL as a read-only copy, internal
schema manifest, or rendered instructions file (never edited there) with
`MANAGED_NO_REVIEW=true` on the `deploy_managed_file` call / `-NoReview` on
`Deploy-ManagedFile`. When it differs from SOURCE, SOURCE is written (backup
kept) with no menu, in every run; adopt and merge are not offered, and JSON
is written whole (no field review). The result is `updated`. Callers:
`deploy-harness` for `~/.aitools/reference/`, `~/.aitools/registries/`,
`~/.aitools/hooks/hooks-manifest.json`, and
`~/.aitools/instructions/USER.md` (RFI `1d6c-26`, Incident `#185`).

`DRY_RUN=true` (`AITOOLS_DRY_RUN`) logs what would happen, writes nothing,
and reports the file as `verified`.

## Return Values

### prompt_diff_review / Prompt-DiffReview

| Value | Offered when | Meaning |
|-------|-------------|---------|
| `"overwrite"` | Always; also every non-interactive case | Write SOURCE to LOCAL |
| `"adopt"` | `ADOPT_OFFERED=1` | Keep LOCAL; copy LOCAL to the adopt target |
| `"merge"` | `ADOPT_OFFERED=1` | AI merge accepted; `MERGED_CONTENT` holds it. Written to LOCAL and to the adopt target |
| `"skip"` | Always | Write nothing |
| `"failed"` | `ADOPT_OFFERED=1` | Merge attempted, no valid output after the retry. Mapped to `MANAGED_FILE_RESULT` `failed`; nothing written |
| (exit 2) | Always | User aborted |

### deploy_managed_file / Deploy-ManagedFile

Sets `MANAGED_FILE_RESULT` (bash) / returns (PS1) one of:

| Value | Meaning | LOCAL written? | Adopt target written? |
|-------|---------|---------------|----------------------|
| `"created"` | LOCAL did not exist | Yes (SOURCE) | No |
| `"updated"` | Overwrite chosen, or non-interactive | Yes (SOURCE) | No |
| `"verified"` | LOCAL equals SOURCE | No | No |
| `"accept & adopt"` | Accept & adopt, or merge & adopt (text). JSON: see "File-level result for JSON" below | Adopt: no. Merge: yes (merged content) | Yes |
| `"skipped"` | Skip chosen | No | No |
| `"failed"` | A write, the AI merge or a validation failed | No: backups restored | No: backups restored |
| (exit 2) | User aborted | No | No |

**File-level result for JSON** (approved 2026-10-21, S3-SpecRewrite Q5): a
JSON file reviewed field by field reports one value, by precedence `failed` >
`accept & adopt` (any field adopted: the repo was written) > `skipped` (any
field skipped) > `updated` (any field overwritten) > `verified`. Each
field's choice is logged to deploy.log.

For an adopt target in the dotprofile, `accept & adopt` also means the
library tried to commit and push it (see Caller Responsibilities, N-Q2).

On `failed` the library has already restored every file it backed up and
recorded the error once, at the source (`@reference/logging.md` 8.3,
"Recorded at the source"): `write_error` / `Write-AitError` under the tool
name the caller passed, WHAT the step that failed (with the item), REASON
the write, AI merge, adopt filter or validation error. On `skipped` it has
recorded one warning under the tool
name: the item was skipped at the review and still differs from SOURCE.
The caller records the outcome (`deploy_tracker_record failed ...` /
`Record-DeployOutcome failed ...`), writes no second WARN or ERROR record,
and continues with the next file. Each helper's effect on deploy.log, the
counts and the run summary file: `@reference/logging.md` 8.2.

## Caller Responsibilities

- **Pass the adopt target.** Every caller passes `ADOPT_PATH` / `-AdoptPath`:
  the absolute path of the repo file the SOURCE content came from, or `""`
  when there is none (no dotprofile configured, or a source that must not be
  adopted into). The library performs the repo write-back itself. Callers
  never copy LOCAL back to a repo themselves.
- **Handle every return value** at every call site
  (`@.claude/rules/interactive-menus.md` "Return value contract"):

| Return value | Caller-specific validation? | Tracker / summary |
|-------------|-----------------------------|-------------------|
| `created` | Yes (e.g. CLAUDE.md sections, hook executable bit) | Record |
| `updated` | Yes | Record |
| `verified` | No | Record |
| `accept & adopt` | Yes when LOCAL was written (merge) | Record |
| `skipped` | No | Record (the library recorded the warning) |
| `failed` | No (library restored and recorded the error with its reason) | Record (the library recorded the error) |

`removed` is not a `deploy_managed_file` value: a fan-out consumer records it
itself after it backed up its own copy of a retired rule or skill (the backup
verified) and deleted it.

- **Single-file callers** without a tracker loop (CLAUDE.md) write the
  tool's OK record themselves (`write_summary OK`) for `created`,
  `updated`, `verified` and `accept & adopt`. For `skipped` and `failed`
  they write no record: the library has recorded the warning or the error.
- **Dotprofile writes are committed and pushed** (N-Q2, approved
  2026-10-21). An adopt or merge whose adopt target is in the dotprofile
  repo is committed and pushed by the library, right after the adopt write
  and its validation succeed: `dotprofile_commit_push FILE MESSAGE` in
  `@scripts/aitools-lib.sh` / `Invoke-DotprofileCommitPush -File -Message`
  in `@scripts/aitools-lib.ps1` (also usable by any other dotprofile
  writer). Callers do not commit or push adopt targets themselves. An
  adopt target in the aitools repo is a working-tree change only: no
  commit, no push; the user ships it through a PR, and the change is
  reviewed at commit and PR (D-DEL5, user rule `delegation.md`).
  - *In the dotprofile* is decided by git: the file's git top level equals
    the dotprofile's. The dotprofile is the caller's resolved path
    (`AITLIB_USER_REPO_PATH` / `$script:AitLibUserRepoPath`, set by
    `resolve_user_repo_path` / `Resolve-UserRepoPath`), or, when the caller
    never resolved it, the resolver is asked quietly (no record).
  - *Pathspec commit*: `git add -- FILE`, then `git commit -m MESSAGE --
    FILE`. Other staged or unstaged changes in the dotprofile are never
    included. Message from the adopt path: `Adopt <file name> from the
    deployed copy`.
  - *Push* never prompts (`GIT_TERMINAL_PROMPT=0`; ssh BatchMode unless
    `GIT_SSH_COMMAND` is set). git output goes to deploy.log (detail).
  - *Result* (`AITLIB_DOTPROFILE_PUSH` / `$script:AitLibDotprofilePush`):

    | Value | Meaning | Log / summary |
    |-------|---------|---------------|
    | `committed-pushed` | committed and pushed | `ok` line |
    | `unchanged` | file matches HEAD: nothing committed, no push | detail line only |
    | `commit-failed` | commit failed (or the dotprofile is not a git repository) | one warning that says what to do, with ACTION `commit and push <file> in <dotprofile>` (`write_action`) |
    | `push-failed` | committed, not pushed | one warning that says what to do, with ACTION `git pull --rebase, then git push in <dotprofile>` (remote has newer commits) or `run git push in <dotprofile>` (`write_action`) |
    | `not-dotprofile` | not in the dotprofile, or no dotprofile | detail line; the adopt path then logs `Uncommitted change in <repo>` as before |

    Each ACTION record is written once per run (`_aitlib_action_once` /
    `Write-AitLibActionOnce`). A failed commit or push never changes the
    deploy result: it stays `accept & adopt` and the run continues.

- **Several LOCALs for one SOURCE** (a harness rule or skill file and its
  Claude Code, Agents, Cursor, and Antigravity copies): each LOCAL goes
  through `deploy_managed_file` in its own fan-out (`setup-user-claude`,
  `setup-user-agents`, `setup-user-cursor`, and `setup-user-antigravity`).
  Claude Code (rules and skills) and `setup-user-agents` (`~/.agents/skills/`)
  offer adopt when run from a git checkout; Cursor and Antigravity (converted
  rules and staged `USER.md` copies) never offer adopt. An adopt writes the
  repo source, and `~/.aitools` keeps the old copy until the next
  `deploy-harness` run, so the other fan-out copies follow one run later. The
  fan-outs never copy one LOCAL to another. In the fallback
  (`setup-user-skills`, no `~/.aitools/skills`; `~/.claude/skills`, plus
  `~/.cursor/skills` only in `cursor-cloud` when `~/.cursor` exists) each
  LOCAL also goes through `deploy_managed_file`, and after an accept & adopt
  into one LOCAL, `setup-user-skills` backs up and copies that LOCAL to any
  other active target (`deploy_skill` / `Deploy-Skill`), so it matches the
  adopted SOURCE without a second review; a failed copy is one error,
  `write_error` with WHAT `sync failed: <skill>` and the copy error as
  REASON.
- **CLAUDE.md** passes an adopt filter: see "Markdown files".
- **Exit 2** is not trapped by the caller: it ends the script.

## Deploy State

Removed 2026-10-21: there is no ancestor and no deploy state. See
`@.claude/rules/agentic-standards.md` "Managed-file review choices and merge".

## Normalization

Before comparing SOURCE and LOCAL, both are normalized:

- Trailing whitespace: collapse `[\r\n]+$` to single `\n`
- Prevents round-trip diff noise (deploy --> adopt strips blanks --> deploy
  sees diff)

JSON files are compared after parsing, field by field; formatting and key
order do not create a difference.

## Encoding (PS1)

Content displayed in a menu that comes from an external command (diff,
git) is read via a temp file and `[IO.File]::ReadAllText($path,
[Text.Encoding]::UTF8)`, never captured through the PowerShell pipeline.
This avoids PowerShell's OEM codepage mangling UTF-8
(`@reference/cross-platform-detail.md` "PowerShell pipeline encoding").

---

## Deployment Types

Setup scripts deploy four types of managed files. Every type has the
same correctness requirements (backup, logging, validation). They differ
in review strategy, not in importance or priority. See
`@.claude/rules/managed-file-deployment.md` for the concise rule.

### Markdown files

**Files**: `CLAUDE.md`, staged `~/.aitools/instructions/USER.md`,
`~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc` (converted from
`~/.aitools/rules`, plus `user-preferences.mdc` from
`~/.aitools/instructions/USER.md`, no adopt target),
`~/.gemini/config/AGENTS.md` (from `~/.aitools/instructions/USER.md`, no YAML
frontmatter, `< 24,000 B`, presence-guarded on `~/.gemini/config`),
`~/.gemini/config/rules/*.md` (converted from `~/.aitools/rules/*.md` with
`trigger: always_on`, `< 24,000 B`/file, no adopt target), every file of a
skill directory (`~/.claude/skills/`, `~/.agents/skills/`, and
`~/.cursor/skills/` strictly in `cursor-cloud`; fallback `setup-user-skills`
deploys `SKILL.md` only), and the text files under `~/.aitools/`.

**Pattern**: `deploy_managed_file` / `Deploy-ManagedFile` in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`.
Compare → review menu → backup → write → validate. Full state machine above.

**Content source**: `CLAUDE.md` and staged `~/.aitools/instructions/USER.md`
from dotprofile repo (primary) or `shared/claude-shared.md` (fallback); rules
from `~/.aitools/rules/` and skills from `~/.aitools/skills/` (the fan-outs;
`deploy-harness` fills them from aitools `shared/` only, R-8 / S-7);
Antigravity native `AGENTS.md` and Cursor `user-preferences.mdc` from staged
`~/.aitools/instructions/USER.md` (presence-guarded on `~/.gemini/config` and
`~/.cursor`). Without `~/.aitools/skills`, the fallback `setup-user-skills`
deploys from `shared/skills/` only (dead dotprofile `claude/skills/` deploy
branches removed). Template placeholders (`{{PLACEHOLDER}}`) are interpolated
from `profile.json`. See `@reference/user-repo.md` "Template Resolution",
"User Rules Deployment", `@reference/skills.md`, and
`@reference/tool-ops-antigravity.md`.

**Adopt target**: `CLAUDE.md`: the dotprofile file
(`<userRepoPath>/claude/CLAUDE.md`), also when the template was read from the
`shared/claude-shared.md` fallback; no dotprofile = no adopt target (adopt
and merge not offered). A rule or skill file from `setup-user-claude` or
`setup-user-agents`: the source file under `shared/` when the script runs
from a git checkout (none without a manifest, none in MDM). Converted rules
and staged instruction copies (`setup-user-cursor` `*.mdc` and
`user-preferences.mdc`, `setup-user-antigravity` `AGENTS.md` and
`rules/*.md`): no adopt target. Fallback skills (`setup-user-skills`, no
`~/.aitools/skills`): `shared/skills/<name>/SKILL.md` in the aitools repo.
An adopt target in the aitools repo (a file under `shared/`) is a
working-tree change only, reviewed at commit and PR (D-DEL5). Hooks:
`shared/hooks/<rel>` (see "Hook Engine and Legacy Script Deployment Detail").

**CLAUDE.md is a template** (S3-SpecRewrite Q1, approved 2026-10-21):
LOCAL is the template with `{{PLACEHOLDER}}` tokens interpolated plus a
generated `## Machine-Specific` footer. Adopting it into the template must
strip the footer and reverse the interpolation, not copy LOCAL verbatim.
`setup-user-claude` therefore passes an adopt filter with the dotprofile
template as `ADOPT_PATH` (bash: `claude_md_adopt_filter` as the 6th argument
of `deploy_managed_file`; PS1: `-AdoptFilter` scriptblock). The filter strips
everything from `## Machine-Specific` on and turns profile values back into
`{{TOKENS}}` in one pass, longest value first. The library applies it to the
content before writing `ADOPT_PATH`.

**Scripts**:

- `setup-user-claude.sh/.ps1` — `CLAUDE.md`, the rules fan-out (`claude
  rules`), the skills fan-out (`claude skills`)
- `setup-user-agents.sh/.ps1` — presence-guarded via
  `agents_skills_applicable` / `Test-AgentsSkillsApplicable` (`n/a (not
  installed)` when no consumer dir exists): fans `~/.aitools/skills/*` into
  `~/.agents/skills/` (`agents skills`); never creates `~/.agents/rules/` or
  `~/.agents/AGENTS.md`
- `setup-user-cursor.sh/.ps1` — presence-guarded on `~/.cursor` for Steps
  4-5 (`n/a (not installed)` when absent): Step 4 cleans zombie
  `~/.cursor/AGENTS.md` relay sections (verified backup first), fans rules
  to `~/.cursor/rules/*.mdc` (`cursor rules`), and deploys
  `~/.cursor/rules/user-preferences.mdc` (`alwaysApply: true`, from
  `~/.aitools/instructions/USER.md`); Step 5 fans skills to
  `~/.cursor/skills/` strictly in `cursor-cloud` (`is_cursor_cloud` /
  `Test-CursorCloud`), emitting `n/a (uses ~/.agents/skills)` locally
- `setup-user-antigravity.sh/.ps1` — presence-guarded on `~/.gemini/config`
  (`n/a (not installed)` when absent): cleans legacy `plugins/aitools/`
  (verified backup outside `plugins/` at
  `~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/`), deploys
  `~/.gemini/config/AGENTS.md` (`antigravity agents`, `< 24,000 B`), fans
  rules to `~/.gemini/config/rules/*.md` (`antigravity rules`,
  `trigger: always_on`, `< 24,000 B`/file, `60,000 B` advisory aggregate
  warning, retired backups in `~/.aitools/backups/antigravity-rules/`), logs
  a read-only `chrome-devtools-plugin` version-lag notice, and reconciles
  `~/.gemini/config/skills.json` `"exclude"` (`antigravity skills`)
- `setup-user-skills.sh/.ps1` — fallback skill deployer (`shared/skills/`
  `SKILL.md` only; `~/.cursor/skills/` gated to `cursor-cloud`) when
  `~/.aitools/skills` does not exist; reverse discovery (excluding
  `RETIRED_SKILL_NAMES`: `aitool-continue`, `aitool-eval`, `aitool-ops`,
  `tool-adopt`)
- `deploy-harness.sh/.ps1` —
  `~/.aitools/{reference,registries,hooks,rules,skills,bin}` + staged
  `instructions/USER.md` + `config.json`, plus legacy
  `~/.aitools/antigravity/` backup and retirement (`harness files`)

### JSON config files

**Files**: `~/.claude/settings.json`, `~/.cursor/mcp.json`,
`~/.cursor/hooks.json`, `~/.gemini/config/mcp_config.json`,
`~/.gemini/config/hooks.json` (single global Antigravity hooks target per RFI
`1d6c-19`), `~/.gemini/config/skills.json`, and any JSON file deployed
through `deploy_managed_file`.

**Explicitly untouched JSON files**: `~/.gemini/config/config.json` is
**read-only** (inspected by the 3-state plugin guard; never modified by any
script), `~/.gemini/config/plugins/aitools/hooks.json` is kept absent (the
legacy plugin is retired and hooks live only in global
`~/.gemini/config/hooks.json`), and `~/.cursor/cli-config.json` is retired
(GB-19).

**Pattern**: two regimes plus harness/script-owned read-then-merge; see "JSON
Config Review Detail". Read existing JSON → set managed fields only → preserve
all other fields → validate → write.

**Content source**: field values from `profile.json` (e.g., Claude
preferences, optional `mcp.chromeDevtoolsArgs`), a JSON file in the repo
(such as `shared/hooks/hooks-manifest.json`), the 3-state read-only
`config.json.plugins` guard (`skills.json` `"exclude"`), or hardcoded in the
script / `aitools-lib` (e.g., MCP server URLs, `--isolated` flag).
Platform-specific values (e.g., `cmd /c npx` vs `npx`, per-harness hook shell
quoting) are dispatched by OS guards or the harness adapters — see
"Platform-Specific Config Values" below.

**Scripts**:

- `setup-user-settings.sh/.ps1` — `~/.claude/settings.json` (`sync_managed_json`,
  mirror at `profile.json` `claude.settings`, every key except `hooks`)
- `setup-user-hooks.sh/.ps1` — thin `aitools-lib` wrapper (`Q-HAK-2`,
  `Q-HAK-4` fail-fast exit 1 if `~/.aitools/hooks/`, `hooks-manifest.json`,
  or `~/.aitools/bin/register-hooks.py` is missing) over
  `~/.aitools/bin/register-hooks.py`: silently read-then-merges aitools-managed
  hooks into `~/.claude/settings.json` (`hooks`), `~/.gemini/config/hooks.json`
  (`aitools-*` top-level groups, presence-guarded on `~/.gemini/config`), and
  `~/.cursor/hooks.json` (`version` + `hooks.*`, presence-guarded on
  `~/.cursor`), and writes `~/.aitools/hooks/.deployed-harnesses.json`
- `setup-user-mcp.sh/.ps1` — registers `chrome-devtools`, `vercel`, `webflow`
  in `~/.claude.json` via `claude mcp add` (when `claude` CLI on PATH; no
  review) AND read-then-merges `chrome-devtools-mcp` (deduping legacy
  `chrome-devtools`), `vercel`, `webflow` into
  `~/.gemini/config/mcp_config.json` via `antigravity_reconcile_mcp` /
  `Invoke-AntigravityMcpReconcile` with the 3-state enabled-plugin collision
  guard (when `~/.gemini/config` exists or `agy` CLI on PATH; never modifies
  `config.json`)
- `setup-user-antigravity.sh/.ps1` — Step 5 read-then-merges
  `~/.gemini/config/skills.json` `"exclude"` with anchored
  `"/.agents/skills/<skill-name>"` entries for skills owned by enabled
  non-aitools plugins (3-state read-only `config.json.plugins` guard with
  POSIX `python3` fallback when `node` is absent; omits `"entries"` per RFI
  `e7bd-15`; preserves user keys, `entries`, `inherits`, and custom excludes;
  refuses corrupt JSON without `--force`; backup, atomic write, post-write
  validation, and rollback on failure; never touches `config.json`,
  `mcp_config.json`, or `hooks.json`)
- `setup-user-cursor.sh/.ps1` — no longer writes `~/.cursor/cli-config.json`.
  An existing file is left unchanged
- `setup-cursor-ide-mcp.sh/.ps1` — `~/.cursor/mcp.json` (MCP server configs)

### TOML config

`setup-user-cursor.sh/.ps1` step 6 merges managed fleet defaults
(`[compat.cursor] {rules,agents,skills,hooks,mcps} = false`) plus
`profile.json` `grok.config` (profile overrides defaults) into the Grok Build
config via generic `toml_config_merge` / `Invoke-TomlConfigMerge`
(backwards-compatible with `grok_config_merge` / `Invoke-GrokConfigMerge`).
Presence-guarded independently on `${GROK_HOME:-~/.grok}` (never creates an
absent directory). Summary tool name: `grok config`. No review menu.

**Managed**: `[compat.cursor] {rules,agents,skills,hooks,mcps} = false` fleet
defaults plus every leaf of `profile.json` `grok.config`.

**Preserved**: every other byte of the target file.

**Target**: `~/.grok/config.toml`, or `$GROK_HOME/config.toml` when
`GROK_HOME` is set and non-empty. On Windows, with `GROK_HOME` unset, the
target is `%USERPROFILE%\.grok\config.toml`.

**Pattern**: read-then-merge on those leaves. Backup the existing file,
write, validate by re-rendering (rolling back on failure). A file that does
not parse is left unchanged.

**Statuses** the step reports:

- `created`
- `updated`
- `verified` (the OK text when the merge status is `unchanged`, including a
  dry run)
- `n/a (not installed)` (when `${GROK_HOME:-~/.grok}` does not exist)
- `n/a (no grok.config)` (only if defaults and profile both yield no keys)
- `dry-run: would create`
- `dry-run: would update`
- error: WHAT `config.toml not merged` (an error status, or an unexpected status)

Without a dotprofile (resolver rc 1), managed fleet defaults still merge into
`config.toml` when `${GROK_HOME:-~/.grok}` exists. A resolver error other than
no dotprofile logs that the target was not merged and writes no summary row.

### Hook engine and scripts

**Files**: `~/.aitools/hooks/**` (`dispatch.py`, `hooks-manifest.json` v2.0,
`ait_hooks/**`, `legacy/workflow-delegation-guard.sh`, and any remaining
scripts under `shared/hooks/`) plus `~/.aitools/bin/{harness-db.py,
read-session.py, read-session-full.py, ait-harvest.py, register-hooks.py}`.

**Pattern**: two-stage deployment (`Q-HAK-2`, `Q-HAK-4`):

1. `deploy-harness.sh/.ps1` deploys `shared/hooks/**` recursively (`tree`)
   into `~/.aitools/hooks/` and the five Python CLIs into `~/.aitools/bin/`
   via `deploy_managed_file` (same interactive review menu as markdown, with
   adopt target `<repo>/shared/hooks/<rel>` or `<repo>/scripts/<cli>`), sets
   `+x` on executable sources on POSIX, and writes
   `~/.aitools/hooks/.aitools-hooks-manifest`.
2. `setup-user-hooks.sh/.ps1` validates an absolute non-shim Python 3.10+
   interpreter and invokes `~/.aitools/bin/register-hooks.py`, which reads
   `~/.aitools/hooks/hooks-manifest.json` (v2.0), registers `dispatch.py`
   invocations into each detected harness's native config
   (`~/.claude/settings.json`, `~/.gemini/config/hooks.json`,
   `~/.cursor/hooks.json`), writes `~/.aitools/hooks/.deployed-harnesses.json`,
   and backs up + removes manifest `retired[]` and `migrated_legacy[]` files
   from legacy `~/.claude/hooks/` while preserving user-created hooks.

**Content source**: `shared/hooks/` in the aitools repo only (SD-2: one hook
version, in `shared/hooks/`; project-level hook directories are no longer a
`deploy-harness` source). The canonical hook runtime is Python 3.10+ stdlib
(`dispatch.py` + `ait_hooks/`),
with `legacy/workflow-delegation-guard.sh` run as a subprocess handler where
configured.

**Scripts**:

- `deploy-harness.sh/.ps1` — stages `shared/hooks/**` (`tree`) into
  `~/.aitools/hooks/` + `.aitools-hooks-manifest` and `register-hooks.py` +
  `ait-harvest.py` into `~/.aitools/bin/`
- `setup-user-hooks.sh/.ps1` + `scripts/register-hooks.py` — registers every
  active harness from `hooks-manifest.json` v2.0, migrates retired/migrated
  legacy files out of `~/.claude/hooks/`, and runs reverse discovery for
  user-created `~/.claude/hooks/*.sh`

## Content Sources

Deployed content originates from two repos. For templates and profile
values the dotprofile repo takes priority when present and the aitools
`shared/` directory is the fallback. Rules, skills, hooks, and staged user
instructions go through `~/.aitools`, filled from aitools `shared/` only (and
dotprofile `claude/CLAUDE.md` for `instructions/USER.md`; commander,
2026-11-06; `@reference/rules.md` R-8; Option AGY-Direct RFIs `e7bd-14`,
`e7bd-15`).

| Content | Primary source | Fallback |
|---------|---------------|----------|
| `CLAUDE.md` template | `<userRepoPath>/claude/CLAUDE.md` | `shared/claude-shared.md` |
| Staged user instructions | `~/.aitools/instructions/USER.md` (`deploy-harness` renders once from `<userRepoPath>/claude/CLAUDE.md` via `render_user_instructions` / `Get-RenderedUserInstructions`; `MANAGED_NO_REVIEW=true`) | `shared/claude-shared.md` (packed into `deploy-harness.payload` for MDM) |
| User rules | `~/.aitools/rules/*.md` (`deploy-harness` fills it from `shared/rules/` only); `setup-user-claude`, `setup-user-cursor` (`.mdc`), and `setup-user-antigravity` (`trigger: always_on`) take every non-retired rule | (none — `~/.aitools/rules` absent: no rules deployed, target untouched) |
| Antigravity native context | `~/.gemini/config/AGENTS.md` (from `~/.aitools/instructions/USER.md`), `~/.gemini/config/rules/*.md` (from `~/.aitools/rules/`), and `~/.gemini/config/skills.json` `"exclude"` when `~/.gemini/config` exists | (none — presence-guarded; skips with `n/a (not installed)`) |
| Cursor user preferences | `~/.cursor/rules/user-preferences.mdc` (`alwaysApply: true`, converted from `~/.aitools/instructions/USER.md` by `setup-user-cursor` step 4 when `~/.cursor` exists) | (none — presence-guarded; skips with `n/a (not installed)`) |
| Claude settings | `<userRepoPath>/profile.json` `claude.settings` (every settings.json key except `hooks`) | none: without a dotprofile or profile.json the sync is skipped (WARN `not synced: no dotprofile` / `profile.json missing`) |
| Grok Build config | Managed fleet defaults `[compat.cursor] {rules,agents,skills,hooks,mcps} = false` + `<userRepoPath>/profile.json` `grok.config` (`setup-user-cursor` step 6 -> `~/.grok/config.toml` via `toml_config_merge`; `cursor.cli` / `cli-config.json` retired, GB-19) | Fleet defaults still apply without a dotprofile; presence-guarded on `${GROK_HOME:-~/.grok}` (`n/a (not installed)` when absent) |
| Identity (git name/email) | `<userRepoPath>/profile.json` `identity` section | (required — no fallback) |
| Machine profile | `<userRepoPath>/profile.json` `profiles[<machine id>]`, chosen by the one resolver (`aitools-profile.sh` / `.ps1`: override, environment, id, config `machineId`, 2.1 alias cache, hostname) | none: no match is one error under `machine profile`, WHAT `no machine match`, the resolver's error line as REASON; another machine's profile is never used (`@reference/user-repo.md` "Which machine profile") |
| Hook engine & manifest | `~/.aitools/hooks/**` (`deploy-harness` fills from `shared/hooks/` only, `tree`, + `.aitools-hooks-manifest`) + `~/.aitools/bin/register-hooks.py`; registered by `setup-user-hooks` | none (`Q-HAK-4` fail-fast: missing `~/.aitools/hooks/`, `hooks-manifest.json`, or `register-hooks.py` records ERROR and exits 1) |
| Skills | `~/.aitools/skills/<name>/**` (`deploy-harness` fills it from `shared/skills/` only); `setup-user-claude` (`~/.claude/skills/`), `setup-user-agents` (`~/.agents/skills/`), and `setup-user-cursor` (`~/.cursor/skills/`, `cursor-cloud` only) take every non-retired skill | `setup-user-skills` when `~/.aitools/skills` is absent: `shared/skills/*/SKILL.md` only (`~/.cursor/skills/` gated to `cursor-cloud`) |
| MCP server configs | hardcoded in setup scripts / `aitools-lib` + optional `profile.json` `mcp.chromeDevtoolsArgs` (`chrome-devtools` / `chrome-devtools-mcp`) | (required — no fallback) |

The adopt target per content type is listed under each deployment type above.

### Deployed harness (`~/.aitools`)

`deploy-harness.sh` / `.ps1` copies harness content into `~/.aitools`
(Windows `%USERPROFILE%\.aitools`). Each file goes through
`deploy_managed_file` / `Deploy-ManagedFile` with the tool name
`harness files`; the adopt target is the repo file it was read from (except
read-only `reference/`, `registries/`, `hooks/hooks-manifest.json`, and
staged `instructions/USER.md`, which use `MANAGED_NO_REVIEW=true` /
`-NoReview`). Only git-tracked files are deployed. On a name conflict the
first source wins and each skipped duplicate is one error under `harness files`
(`write_error`, the reason naming the source that won). Any legacy
`~/.aitools/antigravity/` directory from before Option AGY-Direct is backed
up to `~/.aitools/antigravity.bak.<UTC>/` (verified copy) and removed.

| Deployed to | Sources, in order |
|-------------|-------------------|
| `~/.aitools/reference/**` (`tree`, read-only) | `reference/**` |
| `~/.aitools/registries/**` (`tree`, read-only) | `registries/**` |
| `~/.aitools/hooks/**` (`tree`, + `.aitools-hooks-manifest`) | `shared/hooks/**` only (skips hidden `*/.*` and `*.bak.*` segments) |
| `~/.aitools/skills/<name>/` (`units`, + `.aitools-skills-manifest`) | `shared/skills/` only |
| `~/.aitools/rules/` (`flat-md`, `*.md`; + `.aitools-rules-manifest`) | `shared/rules/` only |
| `~/.aitools/instructions/USER.md` (`MANAGED_NO_REVIEW=true`) | rendered once from `<dotprofile>/claude/CLAUDE.md`, else `shared/claude-shared.md` |
| `~/.aitools/bin/` | `scripts/harness-db.py`, `scripts/read-session.py`, `scripts/read-session-full.py`, `scripts/ait-harvest.py`, `scripts/register-hooks.py` |
| `~/.aitools/config.json` | generated from `profile.json` by `setup-user-config` (called by deploy-harness) |
| `~/.aitools/{rules,skills,hooks}/.aitools-*-manifest` | written every run (sole owner): `<name><TAB><source>` (`shared` \| `retired` for rules/skills; `<rel-path><TAB>shared/hooks` \| `retired` for hooks; withdrawn `aitools` / `dotprofile` and legacy hook `shared` lines are retired) |

Rules, skills, and staged instructions reach the tools from here:
`setup-user-claude` fans rules and skills out to `~/.claude/rules/` and
`~/.claude/skills/`; `setup-user-agents` fans skills to `~/.agents/skills/`
(universal hub for Antigravity, Cursor, Grok Build, Codex, and OpenCode);
`setup-user-cursor` fans rules to `~/.cursor/rules/*.mdc` plus
`user-preferences.mdc` (from `USER.md`) and fans skills to `~/.cursor/skills/`
only in `cursor-cloud`; `setup-user-antigravity` deploys
`~/.gemini/config/AGENTS.md` (from `USER.md`), fans rules to
`~/.gemini/config/rules/*.md` (`trigger: always_on`), and reconciles
`~/.gemini/config/skills.json` `"exclude"`. Hooks reach the harnesses from
`~/.aitools/hooks/` via `setup-user-hooks` ->
`~/.aitools/bin/register-hooks.py`. Conflict handling and its assumptions:
`@reference/harness.md` "Deployed harness (`~/.aitools`)".

A rule, skill, or hook in the previous manifest that no listed source has any
more, or whose source is a withdrawn one (`aitools`, `dotprofile`, or legacy
hook `shared`), is backed up and removed from `~/.aitools/rules`,
`~/.aitools/skills`, or `~/.aitools/hooks` (retired). Section 6's
preserved-file scan ignores `*.bak.*`, all three `.aitools-*-manifest` files,
and `.deployed-harnesses.json`. `--skip-config` (installer Step 23, after
Step 12 ran the writer) skips `setup-user-config` and writes OK `config.json`
`n/a (written by installer)`. The MDM variant passes no adopt target.

**Dotprofile resolution**: the setup scripts ask the one resolver
(`resolve_user_repo_path` / `Resolve-UserRepoPath`: `AITOOLS_USER_REPO_PATH`,
`--user-repo-path`, config.json `userRepoPath`, the
`<reposPath>/aitools-<githubUser>` convention, the only `aitools-*`
dotprofile under reposPath; `@reference/user-repo.md` "Which dotprofile").
No dotprofile = shared-only mode; a resolver error deploys nothing personal.
`deploy-harness` reads `userRepoPath` from `~/.aitools/config.json`, which
`setup-user-config` (its first step) has just re-derived.

Full spec: `@reference/user-repo.md`

## Platform-Specific Config Values

JSON config files may contain values that differ by platform. OS guards
in setup scripts ensure the correct variant is deployed, and the harness
adapters in `shared/hooks/ait_hooks/adapters/` format hook commands per
harness and OS. Never run a `.sh` setup script on Windows or a `.ps1` on
macOS — cross-platform dispatch rules in `@.claude/rules/cross-platform.md`
prevent this. A few values also differ by environment; the `.sh` setup script
selects them through the environment API (`@.claude/rules/cross-platform.md`
"Environment branches").

| Config file | Field | Windows | macOS | Linux |
|-------------|-------|---------|-------|-------|
| `~/.cursor/mcp.json` | `chrome-devtools` command | `"cmd", "/c", "npx", "-y", "chrome-devtools-mcp@latest", "--isolated"` | `"npx", "-y", "chrome-devtools-mcp@latest", "--isolated"` | same as macOS |
| `~/.gemini/config/mcp_config.json` (Antigravity; Windows `%USERPROFILE%\.gemini\config\mcp_config.json` `# UNVERIFIED`) | `chrome-devtools-mcp` command | `"cmd", "/c", "npx", "-y", "chrome-devtools-mcp@latest", "--isolated"` (+ `mcp.chromeDevtoolsArgs` & user extra flags) | `"npx", "-y", "chrome-devtools-mcp@latest", "--isolated"` (+ `mcp.chromeDevtoolsArgs` & user extra flags) | same as macOS (+ D-CHR2 args in `claude-code-web`) |
| `~/.cursor/mcp.json`, `~/.claude.json`, `~/.gemini/config/mcp_config.json` | chrome-devtools command, Claude Code web environment (D-CHR2) | n/a | n/a | `"npx", "-y", "chrome-devtools-mcp@latest", "--isolated", "--headless", "--chromeArg=--no-sandbox"` |
| `~/.claude/settings.json` | hook command (`dispatch.py`) | `<py> "C:/Users/<user>/.aitools/hooks/dispatch.py" --harness claude-code --event <Event> --group <group>` (forward slashes; Git Bash) | `<py> "/Users/<user>/.aitools/hooks/dispatch.py" --harness claude-code --event <Event> --group <group>` | `<py> "/home/<user>/.aitools/hooks/dispatch.py" --harness claude-code --event <Event> --group <group>` (`/root/...` as root) |
| `~/.gemini/config/hooks.json` (Windows `# UNVERIFIED`) | hook command (`dispatch.py`) | `call "<py_win>" "C:\Users\<user>\.aitools\hooks\dispatch.py" --harness antigravity --event <Event> --group <group>` (`cmd /c`; `call` emitted when `<py_win>` contains spaces) | `<py> "/Users/<user>/.aitools/hooks/dispatch.py" --harness antigravity --event <Event> --group <group>` | `<py> "/home/<user>/.aitools/hooks/dispatch.py" --harness antigravity --event <Event> --group <group>` |
| `~/.cursor/hooks.json` | hook command (`dispatch.py`) | `& "<py_posix>" "C:/Users/<user>/.aitools/hooks/dispatch.py" --harness cursor --event <event> --group <group>` (PowerShell call operator) | `<py> "/Users/<user>/.aitools/hooks/dispatch.py" --harness cursor --event <event> --group <group>` | `<py> "/home/<user>/.aitools/hooks/dispatch.py" --harness cursor --event <event> --group <group>` |

**Claude Code web environment args**: `--headless` because the container
has no display; `--chromeArg=--no-sandbox` because the agent runs as root
and Chrome refuses to start as root with its sandbox on. Written by
`setup-user-mcp.sh` (Claude Code and Antigravity) and
`setup-cursor-ide-mcp.sh` only when the environment is `claude-code-web`.
Detail and security note: `@reference/tool-ops-google-chrome.md`.

**`--isolated` flag**: platform-independent, MUST be present on every
platform and environment. Enables throwaway temp Chrome profiles for
concurrent Claude Code, Antigravity, and Cursor sessions. See the
`/tool-registry` skill, entry `chrome-devtools-mcp`.

**Python interpreter and path format in hook commands**: `setup-user-hooks`
and `register-hooks.py` validate an absolute, non-shim Python 3.10+ executable
(rejecting `WindowsApps`, `System32`, and `Sysnative` shims on both the raw
path and resolved realpath) and embed it directly into each generated command:

- **Claude Code (`~/.claude/settings.json`)**: forward-slash paths on all OSes
  because Claude Code runs hook commands via `sh -c` on POSIX and Git Bash on
  Windows (`@reference/tool-ops-claude-code.md` item #8).
- **Antigravity (`~/.gemini/config/hooks.json`)**: POSIX forward-slash paths
  on macOS/Linux; Windows backslash paths for `cmd /c` (prepending `call` when
  the Python path contains spaces so `cmd.exe /c` Rule 2 does not strip outer
  quotes).
- **Cursor (`~/.cursor/hooks.json`)**: POSIX forward-slash paths on
  macOS/Linux; PowerShell `& "<py_posix>" "<hooks_root_posix>/dispatch.py" ...`
  on Windows.

## Hook Engine and Legacy Script Deployment Detail

Hook files in `shared/hooks/**` (`dispatch.py`, `ait_hooks/**`,
`legacy/workflow-delegation-guard.sh`) are deployed into `~/.aitools/hooks/`
by `deploy-harness` via `deploy_managed_file`, with the same state machine as
markdown files (`hooks-manifest.json` is deployed alongside them with
`MANAGED_NO_REVIEW=true` / `-NoReview` as an internal schema manifest, backup
kept, zero prompts). The adopt target for hook code files is the repo source,
`shared/hooks/<rel>` in the aitools repo (absolute path), never the
dotprofile repo: hooks are framework code maintained in the aitools repo, and
a dotprofile copy would be ignored (SD-2, incident #80).

On accept & adopt or merge & adopt, the library writes the result to
`shared/hooks/<rel>` itself. This is a working-tree change in the aitools
repo; the user decides whether to commit it. On the MDM path (unpacked from
`deploy-harness.payload` without the aitools repo), `deploy-harness` passes
`""` and adopt and merge are not offered. After `created`, `updated`, or
`verified` on POSIX, `deploy-harness` preserves the executable bit (`fix_exec`)
on deployed copies of executable sources.

**Legacy cleanup (`~/.claude/hooks/`)**: When `claude-code` is targeted,
`register-hooks.py` scans `~/.claude/hooks/` (skipping `.`-prefixed names,
`*.bak.*`, and subdirectories) and backs up + removes ONLY filenames listed in
`hooks-manifest.json` `retired[]` (5 files) or `migrated_legacy[]` (21 files).
If a backup fails, removal is refused with an error and the file is kept. All
other files in `~/.claude/hooks/` are preserved.

**Reverse discovery** (S3-SpecRewrite Q2: kept, 2026-10-21): `setup-user-hooks`
still scans `~/.claude/hooks/*.sh` on non-dry-run when `userRepoPath` is set
in `~/.aitools/config.json`, skipping `*.bak.*`, any basename listed in
manifest `retired[]`, `migrated_legacy[]`, or `hooks[].script`, and any file
already in `<userRepoPath>/claude/hooks/`. For each remaining user-created
hook it offers `[a]dopt to dotprofile  [s]kip` interactively (non-interactive
skips with an info log; EOF takes `s`). `[a]dopt` copies the hook into
`<userRepoPath>/claude/hooks/` through `adopt_managed_file` /
`Adopt-ManagedFile` (backup, checked copy). It is outside the review-menu
model (there is no SOURCE to compare) and does not conflict with SD-2, which
covers manifest hooks only. `setup-user-skills` does the same for
user-created skills (target `<userRepoPath>/claude/skills/<name>/SKILL.md`);
a name in `~/.aitools/skills` or its manifest is never treated as
user-created (FD-9). Prompts, non-interactive and EOF behavior: project rule
`@.claude/rules/hook-lifecycle.md` "User-created hooks" and "Prompts in the
hook deploy".

## JSON Config Review Detail

JSON config files use field-level review rather than text diff review.
There are two regimes.

### Regime 1: SOURCE owns every field (`review_json_fields`)

For a JSON file deployed from a JSON SOURCE through `deploy_managed_file`.

- Node compares SOURCE and LOCAL field by field (key path; a whole array is
  one field). Each differing field is one review (menu above).
- **SOURCE owns every field.** A field in SOURCE whose LOCAL value differs,
  or that LOCAL lacks, is a differing field.
- **A field only in LOCAL** is never written to SOURCE without a review.
  Interactively it gets its own review (updated by RFIs `1d6c-26`/`1d6c-27`,
  Incident `#185`, superseding Q7's no-overwrite restriction):
  `[o]verwrite : remove from local (not in source)` (deletes the key from
  LOCAL via `delPath`), `[a]dopt` (when an adopt target exists — writes the
  field to the repo now), `[s]kip` (keeps it in LOCAL only; also the safe
  non-destructive EOF default), `[x]abort`. Prompt is `choice [o/a/s/x]`
  with an adopt target or `choice [o/s/x]` without one.
- **Adopted values** are written into `ADOPT_PATH` immediately, before the
  next file is reviewed. The field choices for one file are applied after
  its last field is reviewed; `[x]abort` on any field writes nothing.
- **Key order is preserved** in both files; no sorting.
- **No text or AI merge.**
- Both files are backed up before writing and validated after writing:
  each parses, and each still has every top-level key of SOURCE (the
  required keys; Q8, approved 2026-10-21). On failure both are restored
  (`failed`).
- Non-interactive (without `--force`): every differing field takes the SOURCE
  value; LOCAL-only fields stay in LOCAL (`keep`, no warning).
- Explicit `--force` / `-Force`: every differing field takes the SOURCE value
  AND every LOCAL-only field is removed (`overwrite`, logged at `info`) so
  LOCAL strictly converges to SOURCE.

### Regime 2: profile mirror (`sync_managed_json`), unchanged

`settings.json` is mirrored at `profile.json` `claude.settings`
(`setup-user-settings`), excluding harness-managed keys (`hooks`), which
`setup-user-hooks` reconciles without review.

- A leaf only in the live file auto-adopts into `profile.json` (no prompt).
- A leaf that differs, or that the live file lacks, gets one per-leaf prompt
  (`prompt_json_field_review`); per rule string for
  `permissions.{allow,ask,deny}`. Deprecated permission rules are stripped
  from the live file first and never adopted.
- Menu: `[o]verwrite` (profile.json value → settings.json) / `[a]dopt`
  (settings.json value → profile.json) / `[s]kip` / `[x]abort` (exit 2;
  ends the script, nothing applied: prompts run before the apply pass).
- Writes preserve key order. Both files are backed up before write and
  validated after.

### Script-owned JSON (no review)

`~/.cursor/mcp.json` (`setup-cursor-ide-mcp`),
`~/.gemini/config/mcp_config.json` (`setup-user-mcp` ->
`antigravity_reconcile_mcp` / `Invoke-AntigravityMcpReconcile`),
`~/.gemini/config/skills.json` (`setup-user-antigravity` step 5 ->
anchored `"/.agents/skills/<name>"` `"exclude"` reconciliation, omitting
`"entries"` per RFI `e7bd-15`), and the three harness hook configs
(`~/.claude/settings.json` `hooks`, `~/.gemini/config/hooks.json`,
`~/.cursor/hooks.json`, all written by `setup-user-hooks` ->
`~/.aitools/bin/register-hooks.py`) set managed fields by read-then-merge
(`@.claude/rules/config-file-safety.md`) with no review menu and no adopt.
Each refuses to write a corrupt file (and the MCP mergers refuse a merge that
would lose fields) without `--force`. Under `--force` it writes it, and that
write stays a warning, not info: data is lost, which `--force` alone does not
ask for (`@reference/logging.md` 8.3, "What is a warning").
`~/.aitools/hooks/.deployed-harnesses.json` is solely owned and atomically
written by `register-hooks.py` (read by `dedup.py`).
`~/.gemini/config/config.json` is never written (read-only inspection only).

| Config file | Regime | Managed field source | Adopt target |
|-------------|--------|---------------------|--------------|
| `~/.claude/settings.json` (non-hook keys) | Profile mirror | `profile.json` `claude.settings` | `profile.json` `claude.settings` |
| `~/.claude/settings.json` (`hooks`), `~/.gemini/config/hooks.json` (`aitools-*`), `~/.cursor/hooks.json` (`version`, `hooks`) | Harness-managed | `~/.aitools/hooks/hooks-manifest.json` (v2.0) via `register-hooks.py` | (not adoptable) |
| `~/.aitools/hooks/.deployed-harnesses.json` | Harness-managed (sole owner) | `register-hooks.py` registered harness list | (not adoptable) |
| `~/.cursor/mcp.json` | Script-owned | hardcoded server configs | (not adoptable) |
| `~/.gemini/config/mcp_config.json` | Script-owned (3-state plugin guard) | hardcoded + `profile.json` `mcp.chromeDevtoolsArgs` | (not adoptable) |
| `~/.gemini/config/skills.json` | Script-owned (3-state plugin guard; anchored `"/.agents/skills/<name>"` `"exclude"`, omits `"entries"`) | enabled non-aitools plugin skills under `~/.gemini/config/plugins/` | (not adoptable) |
| `~/.aitools/hooks/hooks-manifest.json` | Read-only internal manifest (`MANAGED_NO_REVIEW=true` / `-NoReview`) | `shared/hooks/hooks-manifest.json` | (not adoptable) |
| Other JSON deployed via `deploy_managed_file` | SOURCE owns every field (`review_json_fields`) | the repo JSON file | `ADOPT_PATH` |

**Script-owned text: the rules, skills, and hooks manifests.**
`deploy-harness` writes `~/.aitools/rules/.aitools-rules-manifest`,
`~/.aitools/skills/.aitools-skills-manifest`, and
`~/.aitools/hooks/.aitools-hooks-manifest` on every run without review
(it is their sole owner; temp file then move; a failure is one error under
`harness files`, `write_error` with the write error as its reason). They
are not deployed through `deploy_managed_file`: they are generated, not
copied from a source. Each lists a name's (or hook relative path's) source
or `retired`; retired rules, skill directories, and hook files are backed up
and removed by `deploy-harness` (and retired rules/skills by the fan-out
consumers). Format and rules: `@reference/artifact-manifests.md` and
`@reference/harness.md` "Rules manifest and retired rules", "Skills manifest
and retired skills".

## Diff Mechanism Detail

**Text types (review display)**: `_review_diff` in `@scripts/aitools-lib.sh`
/ `Get-ReviewDiff` in `@scripts/aitools-lib.ps1`. Both write LOCAL and
SOURCE (trailing newlines normalized to one LF, UTF-8) to temp files and run
the same command, so bash and PS1 print identical hunks:

```text
git -c core.quotePath=false -c diff.suppressBlankEmpty=false \
    -c diff.interHunkContext=0 diff --no-index --no-color --no-ext-diff \
    --no-textconv --text --diff-algorithm=myers --indent-heuristic -U3 \
    -- <local> <source>
```

`GIT_DIFF_OPTS` is removed from git's environment and the `-c` settings
are pinned, so user git config cannot change the hunks.

- **Direction**: LOCAL -> SOURCE. `-` = only on this machine, `+` = only in
  the repo.
- **Headers**: git's own header lines are dropped and replaced by
  `--- this machine  <LOCAL path>` and `+++ repo          <SOURCE path>`
  (labels padded to equal width). The SOURCE path is the adopt target;
  without one it reads `source (embedded)`.
- **Legend**: `red - = only on this machine   green + = only in the repo`
  (indented by two spaces) above the diff.
- **Colour**: `-` lines and the `---` header red, `+` lines and the `+++`
  header green, unless `NO_COLOR` is set or `TERM=dumb`
  (`_review_colour` / `Test-ReviewColour`). The diff is only shown on an
  interactive terminal; the deploy log is always plain text.
- **Truncation**: over 40 diff lines (headers included), the terminal shows
  the first 30 and `... (N more lines -- full diff in deploy log)`. The
  full diff goes to deploy.log at every size, one `[detail] diff <file>:`
  line each.
- **Failure**: if git cannot produce the diff (exit above 1, not found),
  a warning is logged (`Review diff unavailable for <path>: <reason>`), the
  terminal shows `(diff unavailable -- see deploy log)`, and the menu is
  shown as usual. No line difference from git shows
  `(whitespace-only differences)`. These three terminal lines, like the
  legend, are indented by two spaces.

PS1 reads git's output as UTF-8 straight from the process stream, never
through the PowerShell pipeline (see "Encoding (PS1)").

**AI merge input** (`[m]erge & adopt`) is not the review display: bash
passes the `diff -u` SOURCE -> LOCAL diff (labels `source (would deploy)` /
`local (on disk)`), PS1 a `Compare-Object` listing, both unchanged by the
display change (see "AI-Assisted Merge Detail").

**JSON configs** (field-level): Per-field old → new display with source
attribution. Full field list written to deploy.log via `Emit-MergeDetails`
/ `emit_merge_details` in `@scripts/aitools-lib.sh` /
`@scripts/aitools-lib.ps1`.

## AI-Assisted Merge Detail

`[m]erge & adopt` uses the agentic invocation framework (`invoke_ai` /
`Invoke-AI` in `@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`). It
applies to text types (markdown, hook engine / script files) only, and only
when an adopt target exists: an accepted merge is written to LOCAL and copied
to the adopt target. Merge is adopt.

**Invocation parameters:**

- Speed tier: `balanced` (Sonnet)
- Permission tier: `none` (text-only, no file/shell access)
- Validation: `_merge_validate` / `_MergeValidateWrapper`
- Max retries: 1

**Prompt structure** (RCFT pattern per `@.claude/rules/agentic-standards.md`):

1. Role: "You are merging a managed configuration file"
2. Context: file description, SOURCE/LOCAL content in XML delimiters
3. Task: merge preserving local customizations
4. Constraints: 6 rules including anti-code-fence rule
5. Output format: raw content only, no preamble

**Validation checks** (5-check framework):

| # | Check | Rejects when |
|---|-------|-------------|
| 1 | Conversational | First line matches `^(I \|Here\|Sure\|Certainly\|Let me)` |
| 2 | Code fences | Output contains ` ``` ` at start of line |
| 3 | Refusal | Contains "I don't have permission", "I cannot access", etc. |
| 4 | Truncation | Output < 50% of shorter input length |
| 5 | Headers | < 60% of expected headers preserved |

**Post-merge flow:**

1. Defense-in-depth: strip code fences even if validation passed
2. Preview first 30 lines in terminal (preview before write)
3. User chooses: `[y]es` accept, `[r]efine` with feedback, `[n]o` reject;
   any other answer asks again, EOF rejects (`read_menu_choice` /
   `Read-MenuChoice`)
4. Refine: user provides feedback → refinement prompt → re-validate →
   preview again
5. `[y]es`: `prompt_diff_review` returns `merge` with `MERGED_CONTENT`;
   `deploy_managed_file` backs up LOCAL and the adopt target, writes the
   merge to both, validates, and returns `accept & adopt`
6. The AI merge fails (no valid output after the retry): no file is
   written; the outcome is `failed` (one error, `write_error` with the
   validation's reject reason as REASON) and the run continues with the
   next file
7. `[n]o`: no file is written and the review menu is shown again for the
   same file (Q4, approved 2026-10-21; implemented: `_invoke_ai_merge` /
   `Invoke-AiMerge` return `menu`)

**Telemetry**: every invocation logged to deploy.log per
`@.claude/rules/script-standards.md` "Agentic invocation logging".
Rejected output logged line-by-line via `log_detail` for post-mortem.

See `@.claude/rules/agentic-standards.md` for the full prompt design,
evaluation lifecycle, and speed/permission tier definitions.

## Backup Policy

All file deployment (all types) MUST call `backup_file` / `Backup-File`
before writing to an existing file. For a managed file the library backs up
every file the step will write: LOCAL, and the adopt target for an adopt
or merge (JSON: LOCAL and `ADOPT_PATH`).

- **Location**: `<file>.bak.<TIMESTAMP>` (same directory as target)
- **Retention**: max 20 per file, auto-prune oldest
- **Directory backups**: `<dir>.bak.<TIMESTAMP>/`, max 5, auto-prune
- **Generated `deploy/`** (incident #86): `build-deploy.sh` copies `<dotprofile>/deploy/`
  to `<dotprofile>/deploy.bak.<UTC>/` before it builds (max 5, oldest pruned;
  the copy is verified identical), builds in a temp dir, and renames the new
  tree in only when the whole build succeeded. A failed build leaves the old
  `deploy/` and its backup; a backup that cannot be made stops the build with
  `deploy/` untouched. Test: `tests/build-deploy/test-build-deploy-backup.sh`
- **Skip**: Only when target does not yet exist (nothing to back up)
- **Failure to back up**: inside `deploy_managed_file` / `Deploy-ManagedFile`,
  a failed backup of an existing file makes the step `failed` with nothing
  written, so a later failure can always be restored (Q13, approved
  2026-10-21). Other writers: non-fatal (warn and proceed;
  `@.claude/rules/config-file-safety.md`)
- **Restore on failure**: when a write, the AI merge or a validation fails,
  the library restores each file from the backup it just took (a file that
  did not exist before is removed), records the error with its reason
  (`write_error`), and returns `failed`. A failure never leaves a
  half-written file.

See `/incident` skill (incident #5) for the backup proliferation issue
with directory backups.

## Environment Variable Deployment

Some tools require environment variables for correct operation. These
are NOT deployed to persistent shell profiles unless explicitly approved.

| Variable | Set by | Scope | Purpose |
|----------|--------|-------|---------|
| `PERLIO=:perlio` | `build-deploy.sh` | Build-time | Disable Strawberry Perl CRLF text mode; prevents double-CR in `extract_between --crlf` output. No-op for Git's bundled perl. See `@reference/cross-platform-detail.md` "Strawberry Perl text mode" and the `/tool-registry` skill, entry `perl` (`platformGotchas.windows`). |
| `DD_SITE` | `shared/shell/aliases.sh` | Shell profile (persistent) | Datadog region |
| `AITOOLS_FORCE` | Caller | Script invocation | Force non-interactive mode (auto-select overwrite) |
| `AITOOLS_DRY_RUN` | `aitools-install` | Script invocation | Preview changes without writing |

When adding a new env var:

1. Document in this table
2. Choose scope: build-time, script-invocation, or shell-profile
3. Shell-profile vars require deployment in both `aliases.sh` and `aliases.ps1`
4. Build-time vars live in the script that needs them

## Authentication File Policy

Aitools setup scripts NEVER write, modify, or delete authentication
files. Auth configs are tool-owned and user-managed.

Setup scripts only CHECK auth status and report:

- Authenticated: silent (no output)
- Not authenticated: one `write_action` / `Write-AitAction` call, whose
  warning says what to do and whose ACTION is the login command:
  `write_action "<tool>" "not authenticated -- run: <cmd>" "<cmd> -- <what it does>"`
  (for example `write_action "vercel cli" "not authenticated -- run: vercel
  login" "vercel login -- authenticate vercel CLI"`).
  It logs the warning, counts it, and writes one WARN and one ACTION
  record (`@reference/logging.md` 8.2); no separate `log_warn` or
  `write_summary` call

| Tool | Auth check | Method |
|------|-----------|--------|
| Modal CLI | `~/.modal.toml` exists | File presence |
| Datadog CLI | `pup auth status` | Command output |
| Vercel CLI | `vercel whoami` | Command exit code |
| GitHub CLI | `gh auth status` | Command exit code |

Auth files are excluded from backup, deployment, and merge operations.
