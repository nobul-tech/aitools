# Managed File Deployment

Specification for the interactive file deployment system used by setup scripts
(`deploy-harness` (`~/.aitools`), `setup-user-claude`, `setup-user-cursor`,
`setup-user-skills` (fallback), `setup-user-hooks`, the library's skills
fan-out, and the skill and harness blocks that `build-deploy.sh` generates).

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
| `Read-HarnessManifest` | `read_harness_manifest` | Read the rules or skills manifest (`-Kind` / KIND `rules` or `skills`): each name's source or `retired`, invalid lines reported, a bad header reported as `header-bad`; `Read-RulesManifest` / `read_rules_manifest` wrap it for rules |
| `Get-RuleNameKind` | `rule_name_kind` | Classify a name in `~/.aitools/rules`, case-insensitively: `hidden`, `backup` (`*.bak.*`), `rule` (`*.md`), `other` |
| `Get-SkillNameKind` | `skill_name_kind` | Classify a name in `~/.aitools/skills`, case-insensitively: `hidden`, `backup` (`*.bak.*`), `skill` |
| `Test-FanoutTextEqual` | `fanout_text_equal` | 0 equal ignoring trailing CR/LF, 1 differ, 2 unreadable |
| `Test-FanoutDirMatches` | `fanout_dir_matches` | 0 when every file of a deployed skill directory matches a harness copy (`*.bak.*` ignored, symlinks and special files rejected), 1 otherwise, 2 unreadable |
| `Backup-Dir` | `backup_dir` | Copy a directory to `<dir>.bak.<UTC>` (`-<n>` on a name clash) and keep the newest 5 (old backups matched by literal name); reports `BACKUP_DIR_OK` / `$script:BackupDirOk`, the path and the reason (`no directory`, `no top-level *.md`, `cannot list`, `copy failed`). A half-made copy is removed, or renamed `<dir>.bak.incomplete.<UTC>` (never pruned) when that fails. Skips a directory with no top-level `*.md` (extension case-insensitive), so it never copies `~/.claude/skills`, `~/.cursor/skills` or `~/.cursor/rules` (PR #118 at ec6c4ac) |
| `Invoke-HarnessSkillsFanout` | `fanout_harness_skills` | Fan `~/.aitools/skills` out to one tool's skills directory (`claude skills`, `cursor skills`): deploy every file of every non-retired skill, adopt target from the manifest, retired prune, status record (`@reference/skills.md` section 6) |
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

```
deploy_managed_file SRC_CONTENT DEST TOOL_NAME ITEM_NAME [ADOPT_PATH [ADOPT_FILTER]]
    sets MANAGED_FILE_RESULT
prompt_diff_review DEST NEW_CONTENT ADOPT_OFFERED(0|1) [CUR_CONTENT]
    sets DIFF_REVIEW_RESULT (and MERGED_CONTENT for merge)
review_json_fields SRC_FILE DEST ADOPT_PATH
```

PowerShell:

```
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

```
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

```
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

```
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
prints `  please type one of o/a/m/s/x` (the offered letters) and the
`choice [...]` prompt again, and nothing is applied until an offered letter
arrives (commander, 2026-11-13: "no default or other characters should
re-ask"; until then an unrecognised answer selected `overwrite`). EOF still
selects `overwrite` (see "Non-Interactive Behavior"). Every answer is logged
to deploy.log at `detail`. The answer is read with `read_menu_choice` /
`Read-MenuChoice` (see "Menu answers" below).

### JSON files (`review_json_fields`)

One review per differing field (key path; a whole array is one field),
showing the LOCAL and SOURCE values. With an adopt target:

```
  [o]verwrite      : source value -> local
  [a]ccept & adopt : keep the local value -> write it to the repo now
  [s]kip           : leave this field unchanged; asked again next run
  [x]abort         : stop this script (exit 2)
```

Without an adopt target, `[a]` is not offered. There is no `[m]erge` for
JSON. Overwrite, adopt and skip apply to one field; abort applies to the
script. The prompt lists the offered letters (`choice [o/a/s/x]`,
`choice [o/s/x]`, `choice [a/s/x]` for a field only in LOCAL); as for text
files, any other answer asks again and EOF takes the default (`o`, or `s`
for a field only in LOCAL).

### Menu answers (`read_menu_choice` / `Read-MenuChoice`)

Every choice menu reads its answer through one helper pair in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`, which reads through
`read_tty_choice` / `Read-ConsoleChoice`:

```
read_menu_choice VAR "VALID" DEFAULT "DEFAULT_DESC" "CONTEXT" "PROMPT"
$c = Read-MenuChoice -Valid @(...) -Default <a> -DefaultDesc <d> -Context <c> -Prompt <p>
```

- It prints PROMPT (as data) before every read; the caller prints the menu
  lines.
- An answer in VALID (lowercased, surrounding whitespace trimmed) is
  returned and logged at `detail`: `menu answer (<CONTEXT>): "<typed>" ->
  <answer>`.
- Anything else prints `  please type one of <VALID joined by />` and asks
  again; logged as `... -> not one of <...>, asked again`.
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
user-init menus and confirms in `scripts/aitools` / `aitools.ps1`, and
reverse discovery in `setup-user-hooks` / `setup-user-skills` (`a adopt s
skip`, EOF `s`), and the PowerShell relay-outbound prompt
(`Read-RelayOutboundChoice` in `scripts/relay-outbound-prompt.ps1`; under
`hh.ps1` it dot-sources the library itself, inside the function, and logs as
`relay-outbound`; without the library it falls back to a local loop).
`shared/shell/aliases.*` cannot load the library and the bash relay-outbound
prompt does not: they loop the same way locally, without logging.

### [x]abort

`[x]abort` logs an error and exits 2. The abort line is logged and counted
in the script, not recorded in the run summary file: the runner records
the abort (`@reference/logging.md` 8.3, "A user abort"). A bare exit 2 is a
user abort (D-TS13 as decided 2026-10-21). Abort ends this setup
script (exit 2). What happens next depends on which script exited 2 and
which runner launched it (kept by the commander 2026-10-26):

| Script that exits 2 | Installer (`aitools install`, or run directly) | `aitools` sync (no arguments, `gitpull`) |
|---|---|---|
| `deploy-harness` | Step 8b (`run_harness_step` in `@scripts/aitools-install.sh` / `Invoke-HarnessStep` in `@scripts/aitools-install.ps1`) records one warning, `write_warn "harness files" "aborted by user"`, renders the summary and exits 2: Steps 9-22 do not run. `aitools install` reads the exit 2, logs "Installer aborted by user", renders the summary and exits 2 | `deploy_configs` in `@scripts/aitools` / `Deploy-Configs` in `@scripts/aitools.ps1` call `deploy_abort` / `Invoke-DeployAbort` (one warning, `write_warn "harness files" "aborted by user"`) and stop: no further deploy script, no relay mirror to `~/.cursor/AGENTS.md`, no version tag (`gitpull`). The entry point renders the summary and exits 2 |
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
field takes the SOURCE value; a field only in LOCAL stays in LOCAL.

**Read-only copies.** A caller marks LOCAL as a read-only copy (never edited
there) with `MANAGED_NO_REVIEW=true` on the `deploy_managed_file` call /
`-NoReview` on `Deploy-ManagedFile`. When it differs from SOURCE, SOURCE is
written (backup kept) with no menu, in every run; adopt and merge are not
offered, and JSON is written whole (no field review). The result is
`updated`. Today's caller: deploy-harness, for `~/.aitools/reference/` and
`~/.aitools/registries/`.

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
the write, AI merge, adopt filter or validation error. On `skipped` it has recorded one warning under the tool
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
    | `not-dotprofile` | not in the dotprofile, or no dotprofile | detail line; the adopt path then logs "Uncommitted change in <repo>" as before |

    Each ACTION record is written once per run (`_aitlib_action_once` /
    `Write-AitLibActionOnce`). A failed commit or push never changes the
    deploy result: it stays `accept & adopt` and the run continues.
- **Several LOCALs for one SOURCE** (a harness rule or skill file and its
  Claude Code and Cursor copies): each LOCAL goes through
  `deploy_managed_file` in its own fan-out (`setup-user-claude`,
  `setup-user-cursor`). Only the Claude Code fan-out offers adopt; it writes
  the repo source, and `~/.aitools` keeps the old copy until the next
  `deploy-harness` run, so the Cursor copy follows one run later. The fan-outs
  never copy one LOCAL to another. In the fallback (`setup-user-skills`, no
  `~/.aitools/skills`; `~/.claude/skills` and `~/.cursor/skills`) each LOCAL
  also goes through `deploy_managed_file`, but after an accept & adopt into
  one LOCAL, `setup-user-skills` backs up and copies that LOCAL to the other
  targets (`deploy_skill` / `Deploy-Skill`), so they match the adopted SOURCE
  without a second review; a failed copy is one error, `write_error` with
  WHAT `sync failed: <skill>` and the copy error as REASON.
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

**Files**: CLAUDE.md, `~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc`
(converted from `~/.aitools/rules`, no adopt target), every file of a skill
directory (the skills fan-out; the fallback `setup-user-skills` deploys
`SKILL.md` only), and the text files under `~/.aitools/`.

**Pattern**: `deploy_managed_file` / `Deploy-ManagedFile` in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`.
Compare → review menu → backup → write → validate. Full state machine above.

**Content source**: CLAUDE.md from dotprofile repo (primary) or
`shared/claude-shared.md` (fallback); rules from `~/.aitools/rules/` and
skills from `~/.aitools/skills/` (the fan-outs; deploy-harness fills them
from aitools `shared/` only, R-8 / S-7). Without `~/.aitools/skills`
the fallback `setup-user-skills` deploys `shared/skills/`, or the dotprofile's
`claude/skills/` when it has the skill. Template tokens
(`{{PLACEHOLDER}}`) interpolated from `profile.json`. See
`@reference/user-repo.md` "Template Resolution", "User Rules Deployment" and
`@reference/skills.md`.

**Adopt target**: CLAUDE.md: the dotprofile file
(`<userRepoPath>/claude/CLAUDE.md`), also when the template was read from the
`shared/claude-shared.md` fallback; no dotprofile = no adopt target (adopt
and merge not offered). A rule or skill file from the fan-out: the source
file the manifest names (none without a manifest, none for Cursor, none when
the script does not run from a git checkout). Fallback skills
(`setup-user-skills`, no `~/.aitools/skills`): the `SKILL.md` actually read
(the dotprofile copy, else `shared/skills/<name>/SKILL.md` in the aitools
repo). An adopt target in the aitools repo (a file under `shared/`) is a
working-tree change only, reviewed at commit and PR (D-DEL5). Hooks:
`shared/hooks/<file>` (see "Shell Script Deployment Detail").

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
- `setup-user-claude.sh/.ps1` — CLAUDE.md, the rules fan-out (`claude rules`), the skills fan-out (`claude skills`)
- `setup-user-cursor.sh/.ps1` — the rules fan-out (converted `.mdc`, `cursor rules`), the skills fan-out (`cursor skills`)
- `setup-user-skills.sh/.ps1` — fallback skill deployer (SKILL.md only) when `~/.aitools/skills` does not exist; reverse discovery
- `deploy-harness.sh/.ps1` — `~/.aitools/{reference,registries,hooks,rules,skills,bin}` (`harness files`)

### JSON config files

**Files**: `~/.claude/settings.json`, `~/.cursor/mcp.json`, and any JSON
file deployed through `deploy_managed_file`.

**Pattern**: two regimes; see "JSON Config Review Detail". Read existing
JSON → set managed fields only → preserve all other fields → validate →
write.

**Content source**: field values from `profile.json` (e.g., Claude
preferences), a JSON file in the repo (deployed JSON),
or hardcoded in the script (e.g., MCP server URLs, `--isolated` flag).
Platform-specific values (e.g., `cmd /c npx` vs `npx`) are dispatched by OS
guards — see "Platform-Specific Config Values" below.

**Scripts**:
- `setup-user-settings.sh/.ps1` — settings.json (`sync_managed_json`,
  mirror at `profile.json` `claude.settings`)
- `setup-user-hooks.sh/.ps1` — settings.json `hooks` (harness-managed,
  reconciled without review)
- `setup-user-mcp.sh/.ps1` — MCP server registration in `~/.claude.json`
  via `claude mcp add` (the CLI writes the file; no review)
- `setup-user-cursor.sh/.ps1` — no longer writes `~/.cursor/cli-config.json`.
  An existing file is left unchanged
- `setup-cursor-ide-mcp.sh/.ps1` — mcp.json (MCP server configs)

### TOML config

`setup-user-cursor.sh/.ps1` step 6 merges `profile.json` `grok.config` into
the Grok Build config. Summary tool name: `grok config`. No review menu.

**Managed**: every leaf of `profile.json` `grok.config`.

**Preserved**: every other byte of the target file.

**Target**: `~/.grok/config.toml`, or `$GROK_HOME/config.toml` when
`GROK_HOME` is set and non-empty. On Windows, with `GROK_HOME` unset, the
target is `%USERPROFILE%\.grok\config.toml`.

**Pattern**: read-then-merge on those leaves. Backup the existing file,
write, validate by re-rendering. A file that does not parse is left
unchanged.

**Statuses** the step reports:

- `created`
- `updated`
- `verified` (the OK text when the merge status is `unchanged`, including a dry run)
- `n/a (no grok.config in profile)` (31 characters)
- `n/a (no dotprofile)`
- `dry-run: would create`
- `dry-run: would update`
- error: WHAT `config.toml not merged` (an error status, or an unexpected status)

A resolver error other than no dotprofile logs that the target was not
merged and writes no summary row.

### Shell scripts

**Files**: Hook scripts (`~/.claude/hooks/*.sh`).

**Pattern**: `deploy_managed_file` — same as the markdown type, with the full
menu including merge & adopt.

**Content source**: `shared/hooks/` in the aitools repo (SD-2: one hook
version, in `shared/hooks`). Hook scripts are bash-only on both platforms
(each hook is registered as `bash "<path>"`; Claude Code passes hook
commands to `sh -c` on macOS and Linux and to Git Bash on Windows:
`@reference/tool-ops-claude-code.md` item #8). No platform-specific
variants needed.

**Scripts**:
- `setup-user-hooks.sh/.ps1` — every hook in the hook manifest

## Content Sources

Deployed content originates from two repos. For templates and profile
values the dotprofile repo takes priority when present and the aitools
`shared/` directory is the fallback. Rules and skills are the exception:
they go through `~/.aitools`, filled from aitools `shared/rules/` and
`shared/skills/` only (commander, 2026-11-06; `@reference/rules.md` R-8).

| Content | Primary source | Fallback |
|---------|---------------|----------|
| CLAUDE.md template | `<userRepoPath>/claude/CLAUDE.md` | `shared/claude-shared.md` |
| User rules | `~/.aitools/rules/*.md` (deploy-harness fills it from `shared/rules/` only); `setup-user-claude` and `setup-user-cursor` take every non-retired rule | (none — `~/.aitools/rules` absent: no rules deployed, target untouched) |
| Claude settings | `<userRepoPath>/profile.json` `claude.settings` (every settings.json key except `hooks`) | none: without a dotprofile or profile.json the sync is skipped (WARN `not synced: no dotprofile` / `profile.json missing`) |
| Cursor preferences | `<userRepoPath>/profile.json` `cursor.cli` section | defaults (vimMode: false, model: auto) |
| Identity (git name/email) | `<userRepoPath>/profile.json` `identity` section | (required — no fallback) |
| Machine profile | `<userRepoPath>/profile.json` `profiles[<machine id>]`, chosen by the one resolver (`aitools-profile.sh` / `.ps1`: override, environment, id, config `machineId`, 2.1 alias cache, hostname) | none: no match is one error under `machine profile`, WHAT `no machine match`, the resolver's error line as REASON; another machine's profile is never used (`@reference/user-repo.md` "Which machine profile") |
| Hook scripts | `shared/hooks/*.sh` | (required — no fallback) |
| Skills | `~/.aitools/skills/<name>/**` (deploy-harness fills it from `shared/skills/` only); `setup-user-claude` and `setup-user-cursor` take every non-retired skill | `setup-user-skills` when `~/.aitools/skills` is absent: `<userRepoPath>/claude/skills/*/SKILL.md` when present, else `shared/skills/*/SKILL.md` |
| MCP server configs | hardcoded in setup scripts | (required — no fallback) |

The adopt target per content type is listed under each deployment type above.

### Deployed harness (`~/.aitools`)

`deploy-harness.sh` / `.ps1` copies harness content into `~/.aitools`
(Windows `%USERPROFILE%\.aitools`). Each file goes through
`deploy_managed_file` / `Deploy-ManagedFile` with the tool name
`harness files`; the adopt target is the repo file it was read from. Only
git-tracked files are deployed. On a name conflict the first source wins
and each skipped duplicate is one error under `harness files`
(`write_error`, the reason naming the source that won).

| Deployed to | Sources, in order |
|-------------|-------------------|
| `~/.aitools/reference/**` | `reference/**` |
| `~/.aitools/registries/**` | `registries/**` |
| `~/.aitools/hooks/` (flat) | `shared/hooks/`, `.claude/hooks/` |
| `~/.aitools/skills/<name>/` (+ `.aitools-skills-manifest`) | `shared/skills/` only |
| `~/.aitools/rules/` (flat, `*.md`; + `.aitools-rules-manifest`) | `shared/rules/` only |
| `~/.aitools/bin/` | `scripts/harness-db.py`, `scripts/read-session.py`, `scripts/read-session-full.py` |
| `~/.aitools/config.json` | generated from `profile.json` by `setup-user-config` (called by deploy-harness) |
| `~/.aitools/rules/.aitools-rules-manifest` | written every run (sole owner): one `<file name><TAB><source>` line per rule, source `shared` \| `retired` (an older manifest's `aitools` and `dotprofile` lines are retired) |

Rules and skills reach the tools from here: `setup-user-claude` fans them out
to `~/.claude/rules/` and `~/.claude/skills/`, `setup-user-cursor` to
`~/.cursor/rules/` (converted to `.mdc`) and `~/.cursor/skills/`, every name
except the retired ones. Conflict handling and its assumptions:
`@reference/harness.md` "Deployed harness (`~/.aitools`)".

A rule or skill in the previous manifest that no listed source has any more,
or whose source is a withdrawn one (`aitools`, `dotprofile`), is backed up
and removed from `~/.aitools/rules` / `~/.aitools/skills` (retired). `--skip-config` (installer Step 8b, after Step 5 ran the writer)
skips `setup-user-config` and writes OK `config.json`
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
in setup scripts ensure the correct variant is deployed. Never run a
`.sh` setup script on Windows or a `.ps1` on macOS — cross-platform
dispatch rules in `@.claude/rules/cross-platform.md` prevent this.
A few values also differ by environment; the `.sh` setup script selects
them through the environment API (`@.claude/rules/cross-platform.md`
"Environment branches").

| Config file | Field | Windows | macOS | Linux |
|-------------|-------|---------|-------|-------|
| `mcp.json` | chrome-devtools command | `"cmd", "/c", "npx", "-y", "chrome-devtools-mcp@latest", "--isolated"` | `"npx", "-y", "chrome-devtools-mcp@latest", "--isolated"` | same as macOS |
| `mcp.json` (Cursor), `~/.claude.json` (Claude Code) | chrome-devtools command, Claude Code web environment (D-CHR2) | n/a | n/a | `"npx", "-y", "chrome-devtools-mcp@latest", "--isolated", "--headless", "--chromeArg=--no-sandbox"` |
| `settings.json` | hook command paths | `bash "C:/Users/<user>/.claude/hooks/<hook>.sh"` | `bash "/Users/<user>/.claude/hooks/<hook>.sh"` | `bash "/home/<user>/.claude/hooks/<hook>.sh"` (`/root/...` as root) |

**Claude Code web environment args**: `--headless` because the container
has no display; `--chromeArg=--no-sandbox` because the agent runs as root
and Chrome refuses to start as root with its sandbox on. Written by
`setup-user-mcp.sh` and `setup-cursor-ide-mcp.sh` only when the
environment is `claude-code-web`. Detail and security note:
`@reference/tool-ops-google-chrome.md`.

**`--isolated` flag**: platform-independent, MUST be present on every
platform and environment. Enables throwaway temp Chrome profiles for concurrent Claude
Code + Cursor sessions. See the `/tool-registry` skill, entry
`chrome-devtools-mcp`.

**Path format in settings.json hooks**: PowerShell setup converts
backslash paths to forward slashes (`-replace '\\', '/'`) for bash
compatibility. This is intentional — each hook command is `bash "<path>"`,
and Claude Code passes a hook command to Git Bash on Windows (to PowerShell
only when Git Bash is not installed, which the harness requires;
`@reference/tool-ops-claude-code.md` item #8).

## Shell Script Deployment Detail

Shell scripts (hooks) use `deploy_managed_file` with the same state
machine as markdown files. The adopt target is the repo source,
`shared/hooks/<filename>` in the aitools repo (absolute path), never the
dotprofile repo: hooks are framework code maintained in the aitools repo,
and a dotprofile copy would be ignored (SD-2, incident #80).

On accept & adopt or merge & adopt, the library writes the result to
`shared/hooks/<filename>` itself. This is a working-tree change in the
aitools repo; the user decides whether to commit it. When
`shared/hooks/` is not present (MDM path without the aitools repo), the
caller passes `""` and adopt and merge are not offered.

After `created`, `updated`, or a merge & adopt (LOCAL written), the caller
sets the executable bit on LOCAL.

**Reverse discovery** (S3-SpecRewrite Q2: kept, 2026-10-21): `setup-user-hooks`
also finds user-created hooks, a `*.sh` in `~/.claude/hooks/` with no SOURCE
(in neither `shared/hooks/` nor `<userRepoPath>/claude/hooks/`), and offers
`[a]dopt to dotprofile  [s]kip`. `[a]dopt` copies the hook into
`<userRepoPath>/claude/hooks/` through the library helper
`adopt_managed_file` / `Adopt-ManagedFile` (backup, checked copy). It is
outside the review-menu model: there is no SOURCE to compare. It does not
conflict with SD-2, which covers manifest hooks only. `setup-user-skills`
does the same for user-created skills (target
`<userRepoPath>/claude/skills/<name>/SKILL.md`); a name in `~/.aitools/skills`
or its manifest is never treated as user-created (FD-9). Prompts, non-interactive
and EOF behavior: user rule `hook-lifecycle.md` "User-created hooks" and
"Prompts in the hook deploy".

## JSON Config Review Detail

JSON config files use field-level review rather than text diff review.
There are two regimes.

### Regime 1: SOURCE owns every field (`review_json_fields`)

For a JSON file deployed from a JSON SOURCE through `deploy_managed_file`.

- Node compares SOURCE and LOCAL field by field (key path; a whole array is
  one field). Each differing field is one review (menu above).
- **SOURCE owns every field.** A field in SOURCE whose LOCAL value differs,
  or that LOCAL lacks, is a differing field.
- **A field only in LOCAL** is kept in LOCAL and never written to SOURCE
  without a review. With an adopt target it gets its own review (Q7,
  approved 2026-10-21): `[a]ccept & adopt` (write the field to the repo
  now) / `[s]kip` (keep it in LOCAL only) / `[x]abort`. There is no
  overwrite: it would delete user data. Non-interactive keeps it in LOCAL.
- **Adopted values** are written into `ADOPT_PATH` immediately, before the
  next file is reviewed. The field choices for one file are applied after
  its last field is reviewed; `[x]abort` on any field writes nothing.
- **Key order is preserved** in both files; no sorting.
- **No text or AI merge.**
- Both files are backed up before writing and validated after writing:
  each parses, and each still has every top-level key of SOURCE (the
  required keys; Q8, approved 2026-10-21). On failure both are restored
  (`failed`).
- Non-interactive: every differing field takes the SOURCE value; LOCAL-only
  fields stay in LOCAL.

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

`mcp.json` (`setup-cursor-ide-mcp`) sets script-owned managed fields by
read-then-merge (`@.claude/rules/config-file-safety.md`) with no review menu
and no adopt. Its values are hardcoded. It refuses to write a corrupt file,
or a merge that would lose fields, without `--force`. Under `--force` it
writes it, and that write stays a warning, not info: data is lost, which
`--force` alone does not ask for (`@reference/logging.md` 8.3, "What is a
warning").

| Config file | Regime | Managed field source | Adopt target |
|-------------|--------|---------------------|--------------|
| `settings.json` (non-hook keys) | Profile mirror | `profile.json` `claude.settings` | `profile.json` `claude.settings` |
| `settings.json` (`hooks`) | Harness-managed | hook manifest | (not adoptable) |
| `mcp.json` | Script-owned | hardcoded server configs | (not adoptable) |
| JSON deployed via `deploy_managed_file` | SOURCE owns every field | the repo JSON file | `ADOPT_PATH` |

**Script-owned text: the rules manifest and the skills manifest.**
deploy-harness writes `~/.aitools/rules/.aitools-rules-manifest` and
`~/.aitools/skills/.aitools-skills-manifest` on every run without review
(it is their sole owner; temp file then move; a failure is one error under
`harness files`, `write_error` with the write error as its reason). They
are not deployed through `deploy_managed_file`: they are
generated, not copied from a source. Each lists a name's source or
`retired`; retired rules and skill directories are backed up and removed by
deploy-harness and by the fan-out consumers. Format and rules:
`@reference/harness.md` "Rules manifest and retired rules", "Skills manifest
and retired skills".

## Diff Mechanism Detail

**Text types (review display)**: `_review_diff` in `@scripts/aitools-lib.sh`
/ `Get-ReviewDiff` in `@scripts/aitools-lib.ps1`. Both write LOCAL and
SOURCE (trailing newlines normalized to one LF, UTF-8) to temp files and run
the same command, so bash and PS1 print identical hunks:

```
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
- **Legend**: `  red - = only on this machine   green + = only in the repo`
  above the diff.
- **Colour**: `-` lines and the `---` header red, `+` lines and the `+++`
  header green, unless `NO_COLOR` is set or `TERM=dumb`
  (`_review_colour` / `Test-ReviewColour`). The diff is only shown on an
  interactive terminal; the deploy log is always plain text.
- **Truncation**: over 40 diff lines (headers included), the terminal shows
  the first 30 and `  ... (N more lines -- full diff in deploy log)`. The
  full diff goes to deploy.log at every size, one `[detail] diff <file>:`
  line each.
- **Failure**: if git cannot produce the diff (exit above 1, not found),
  a warning is logged (`Review diff unavailable for <path>: <reason>`), the
  terminal shows `  (diff unavailable -- see deploy log)`, and the menu is
  shown as usual. No line difference from git shows
  `  (whitespace-only differences)`.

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
applies to text types (markdown, shell scripts) only, and only when an
adopt target exists: an accepted merge is written to LOCAL and copied to
the adopt target. Merge is adopt.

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
| 1 | Conversational | First line matches `^(I |Here|Sure|Certainly|Let me)` |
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
  (for example `write_action "vercel cli" "not authenticated -- run: vercel login" "vercel login -- authenticate vercel CLI"`).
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
