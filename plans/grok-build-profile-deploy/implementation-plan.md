# Grok Build config.toml deploy from profile.json: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Intent**: **Purpose**: Tell each implementer exactly which files, names,
protocol and tests deploy the commander's Grok Build settings from
`profile.json` (`grok.config`) into `~/.grok/config.toml` with
read-then-merge, backup and validation, identically from the `.sh` and the
`.ps1` twin. **Scope**: the library merge functions, `setup-user-cursor`
step 6, the `tests/grok-config` suites, the docs rows and the release note.
NOT hooks (baf2-6). NOT tool-ops, registry, glossary or skills text
(baf2-8). NOT writes to `~/.cursor/cli-config.json` (step 3 retired, R5). NOT
`build-deploy.sh` until baf2-6 merges (step 6 resolves the dotprofile at
runtime). **Audience**: the implementer and reviewer
subagents of mission baf2-7-profile-deploy, and the commander reviewing.

v1.1, 2026-12-10: Jose's answers to RFIs baf2-7-1 to -3 and baf2-10 (R1,
R5, R6, R7); Task 1 contract additions (statuses `error-render`,
`error-write`; number classification from the JSON text; symlink
write-through; an existing BOM kept); Task 3 also retires step 3.
v1.0, 2026-12-10, mission baf2-7-profile-deploy (session 91343f5b, sid4
baf2).

**Goal:** `aitools` writes the leaves of `profile.json` `grok.config` into
`$GROK_HOME/config.toml` (default `~/.grok/config.toml`), touching nothing
else in that file.

**Architecture:** A pure renderer reads `profile.json` and the current
`config.toml` and prints a line protocol plus the merged text; a wrapper
backs up, writes atomically and validates by re-rendering. Bash: Perl
program inside `aitools-lib.sh` (the lib already runs `perl -e`); PowerShell:
native code in `aitools-lib.ps1` (no cross-language call). Both are proven
equal by one set of golden fixtures that both harnesses run.

**Tech Stack:** bash 3.2 + Perl 5 core (JSON::PP), PowerShell 7.

**Spec:** the mission brief
`.scratch/session-91343f5b-12d7-4e87-aad4-8b9cb7b2baf2/baf2_baf2-7-profile-deploy-brief.md`
(objectives 1-3), `plans/grok-build-context-management.md` v1.2 (F-12,
F-13, F-14, GB-2, GB-3, GB-7), `.claude/rules/config-file-safety.md`,
`.claude/rules/cross-platform.md`, `.claude/rules/script-standards.md`.

## Rulings (mission commander, logged; RFIs to the commander open)

- R1 profile.json section: `grok.config`, a mirror of `config.toml`, with
  `models.default` = `"claude-opus-5-5[fast=false,context=1m]"` (Jose,
  2026-12-10 11:31: "12) yes" to RFI baf2-7-1).
- R2 target: `$GROK_HOME/config.toml` when `GROK_HOME` is set and non-empty,
  else `$HOME/.grok/config.toml` (Windows `$HOME` = `%USERPROFILE%`; docs
  docs.grok.com/build/settings: "Settings are persisted under
  `~/.grok/config.toml` (on Windows, `%USERPROFILE%\.grok\config.toml`). To
  configure the default home directory, you can set `$GROK_HOME`.").
- R3 a file the renderer cannot parse is never rewritten, `--force`
  included (a TOML rewrite would drop the user's data).
- R4 leaf order and new-table order: byte-ordinal sort of the dotted path
  (JSON::PP and PowerShell hashtables do not keep key order the same way).
- R5 `cli-config.json`: step 3 is retired (Jose, 11:31: "13) yes" to RFI
  baf2-7-2, option a): no write, the user's file untouched, one info line.
  The `build-deploy.sh` `cursor.cli` defaults substitution changes only
  after baf2-6's PR merges (same PR if in time, else a follow-up).
- R6 step 2 (Cursor CLI install) and step 2b (`agent` symlink): follow-up,
  not this PR (Jose, 11:31: "14) yes" to RFI baf2-7-3).
- R7 `session.auto_compact_threshold_percent` = 100 (Jose, 11:31: "10) i
  dont use custom endpoints, can set to whatever").

## Global Constraints

- Tool name in every summary row and log record: `grok config`.
- Bash names: `grok_config_render PROFILE TARGET OUT` (prints the protocol,
  writes merged text to OUT only when the status is `created` or `updated`)
  and `grok_config_merge PROFILE TARGET DRY_RUN` (sets
  `GROK_CONFIG_STATUS`, `GROK_CONFIG_RESULT` = the full protocol text,
  `GROK_CONFIG_REASON`). PowerShell names: `Get-GrokConfigMerge -ProfilePath
  -TargetPath` (returns `[pscustomobject]@{ Status; Content; Lines; Reason }`,
  `Lines` = the protocol lines, `Content` = merged text or `$null`) and
  `Invoke-GrokConfigMerge -ProfilePath -TargetPath [-DryRun]` (returns the
  same object after writing).
- Protocol, one item per line, in this order: every `WARN: <text>`, then
  every `CHANGED: <path>: <old raw> -> <new>` and `ADDED: <path> = <new>`
  (interleaved in R4 order), then at most one `REASON: <text>`, then exactly
  one `STATUS: <status>`. Status values: `created`, `updated`, `unchanged`,
  `n/a`, `error-corrupt`, `error-conflict`, `error-profile`. The `.sh` and
  `.ps1` output for one fixture is byte-identical.
- `<path>` is the dotted path of the leaf (`compat.cursor.rules`); a segment
  that is not a bare key (`[A-Za-z0-9_-]+`) is written as a TOML basic
  string (`"a.b"`), in the path and in the file.
- New value formatting: JSON string -> TOML basic string, escaping `\` as
  `\\`, `"` as `\"`, `\b \t \n \f \r`, other U+0000-U+001F and U+007F as
  `\uXXXX`, everything else literal UTF-8; JSON true/false -> `true`/`false`;
  JSON integer -> decimal; JSON array of those -> `[a, b]` (`[]` empty). A
  JSON string stays a string even when it looks like a number or a date.
  Float, null, object inside an array, nested array: `WARN: grok.config.<path>:
  unsupported value (<type>), not deployed` and the leaf is skipped.
- `profile.json` without a `grok` key, `grok` without `config`, or `config`
  `{}`: `STATUS: n/a`, nothing written. `profile.json` unreadable or not
  JSON, or `grok`/`config` not an object: `REASON:` + `STATUS: error-profile`.
- Target missing: `STATUS: created`; content = the managed leaves only,
  tables in R4 order, each `[table]` header followed by its keys, one blank
  line between tables, root-level leaves (no table) first, LF endings, final
  newline.
- Target present: a line scanner accepts blank lines, `#` comments, `[t]`
  and `[[t]]` headers with optional trailing comment, and `key = value`
  lines (bare, quoted or dotted keys; values may continue over lines as a
  multi-line array or a `"""`/`'''` string, comments allowed between array
  lines). Any other line, an unterminated multi-line value, or a full path
  defined twice: `REASON: line <n>: <what>` + `STATUS: error-corrupt`.
- A managed leaf whose full path (table + dotted key) equals an existing
  key: replace only the value text, keep the key spelling, spacing before
  `=` and any trailing comment. A multi-line existing value is replaced by
  the one-line new value. An existing key, inline table or `[[array
  table]]` whose path is a strict prefix of a managed path, or a managed
  path that is a strict prefix of an existing key or table:
  `REASON: <path>: ...` + `STATUS: error-conflict`, nothing written.
- Equality: an existing basic or literal one-line string, `true`/`false`,
  decimal integer (underscores allowed, optional sign) or one-line array of
  those that decodes to the new value is `unchanged` for that leaf (no
  `CHANGED` line). Anything else not equal textually is replaced.
- Missing leaf whose table header exists: insert `key = value` after the
  last key line (or its last continuation line) of that table's body, or
  right after the header when the body has no key. Missing table: append
  at the end, after one blank line. Root-level missing leaf: insert before
  the first header.
- Line endings: a target with any CRLF line keeps CRLF on every line the
  merge writes; a target with no final newline gets none added except
  after appended text, which ends with one.
- The wrapper: `created`/`updated` (not dry run) -> `backup_file` /
  `Backup-File` the existing target, `mkdir -p` the target dir, write a temp
  file in the same directory, rename over the target, then re-render the
  written file: anything but `STATUS: unchanged` restores the backup (or
  deletes a created file) and sets status `error-validate` with the reason.
  UTF-8 without BOM.
- Never run any script against the real HOME; tests set `HOME` and
  `GROK_HOME` to paths under the test's temp dir in every case.
- bash 3.2 compatible; no `grep -q` at the end of a pipeline under pipefail.
- Commit messages via `git commit -F <scratch file>`; simple shell commands
  only (no `&&`, `||`, `;`, `$(...)`, backticks in tool calls).

## Review Focus

1. Jose's live file shape (`[cli]`, `[ui]` with five keys, `[models]`
   `default` + `default_reasoning_effort`) merged with his four leaves: only
   `[models] default` may change, three tables appended, every other byte
   kept. Fixture f02.
2. A multi-line `[permission] allow = [ ... ]` array whose items contain
   `[`, `]`, `=` and `#`, and a `"""` string containing a line `[fake]`:
   preserved verbatim and never read as headers. Fixture f07.
3. A managed key already set in another TOML form (dotted key, literal
   string): replaced in place or recognised as equal, never duplicated
   (duplicate keys make Grok Build refuse the whole file). Fixtures f04, f15.
4. A malformed or conflicting file: file byte-identical afterwards, error
   row with the line number, backup not needed. Fixtures f05, f06, f13, f14.
5. Run twice: the second run reports `verified` and does not rewrite the
   file (mtime and bytes unchanged). Task 3 script case.

---

### Task 1: Bash renderer and wrapper, golden fixtures, sh suite

**Files:**
- Modify: `scripts/aitools-lib.sh` (new section "Grok Build config.toml
  merge", near the other JSON config helpers)
- Create: `tests/grok-config/fixtures/<case>/profile.json`, optional
  `config.toml`, `expected.out` (the protocol), optional `expected.toml`
  (merged text; absent when nothing is written)
- Create: `tests/grok-config/test-grok-config.sh` (POSIX guard with the
  `BASH_VERSINFO[5]` case, `--help`, `--bash-only` as the sibling suites)
- Modify: `.github/workflows/check.yml` (macos and linux steps, mirroring
  the `rules-fanout-cursor` steps, including the `/bin/bash` 3.2 step on
  macos)

**Interfaces:**
- Produces: `grok_config_render`, `grok_config_merge`, the fixture format
  and the case list below (Task 2 runs the same fixtures).

- [ ] **Step 1: Write the fixtures and the failing suite.** Cases (each a
  directory; the file contents are yours to write within the constraint):
  f01 missing target, Jose's four leaves (`models.default`
  `"claude-opus-5-5[fast=false,context=1m]"`, `session.auto_compact_threshold_percent`
  `100`, `compaction.pruning.enabled` `false`, `compat.cursor.rules`
  `false`) -> created; f02 Jose's live shape with `[models] default =
  "claude-opus-5-5"` -> updated (one CHANGED, three ADDED); f03 f02's
  expected output as input -> unchanged; f04 `[compat]` + `cursor.rules =
  true` -> updated in place; f05 `[compat]` + `cursor = { rules = true }` ->
  error-conflict; f06 a line `this is not toml` at line 3 -> error-corrupt
  `line 3`; f07 Review Focus 2; f08 `default = "x"   # note` -> value
  replaced, `   # note` kept; f09 CRLF target; f10 target without final
  newline; f11 float, null and `[{}]` leaves -> three WARN lines, the
  rest applied; f12 a value with `"`, `\`, a tab and `é`, and a key
  `"a.b"`; f13 the same key twice -> error-corrupt; f14 `[[compaction.pruning]]`
  -> error-conflict; f15 `default = 'claude-opus-5-5[fast=false,context=1m]'`
  -> unchanged; f16 no `grok` key -> n/a; f17 `profile.json` not JSON ->
  error-profile; f18 a string leaf `"2026-12-10T00:00:00Z"` stays a quoted
  string. The suite renders each fixture with `grok_config_render` into a
  temp dir and compares stdout to `expected.out` and the written file to
  `expected.toml` byte for byte (absent = no file written).
  Wrapper cases with an isolated `HOME` and `GROK_HOME`: apply twice
  (second run unchanged, bytes and mtime of the target unchanged, one
  `config.toml.bak.*` from the first run only when the target existed);
  dry run writes nothing; error-corrupt leaves the target byte-identical;
  a validation failure (simulate by a renderer override hook the wrapper
  honours only in tests, e.g. env `AITOOLS_TEST_GROK_RENDER_BROKEN=1`)
  restores the original bytes.
- [ ] **Step 2: Run** `bash tests/grok-config/test-grok-config.sh` ->
  FAIL (functions undefined).
- [ ] **Step 3: Implement** `grok_config_render` (one `perl -e` program
  with JSON::PP; integer vs string by the scalar's IOK/POK flags) and
  `grok_config_merge` in `scripts/aitools-lib.sh`, header comment stating
  managed (the `grok.config` leaves) and preserved (every other byte of
  config.toml) per config-file-safety.md.
- [ ] **Step 4: Run** the suite -> PASS; `bash -n scripts/aitools-lib.sh`;
  also run it with `/bin/bash` (3.2).
- [ ] **Step 5: Commit.**

### Task 2: PowerShell renderer and wrapper, ps1 suite

**Files:**
- Modify: `scripts/aitools-lib.ps1` (same section name)
- Create: `tests/grok-config/test-grok-config.ps1` (Windows guard, prints
  `-Help` first, helpers from `tests/lib/platform-lib.ps1` where they fit)
- Modify: `.github/workflows/check.yml` (windows step)

**Interfaces:**
- Consumes: the Task 1 fixtures, unchanged (a fixture change needs a
  "Contract change" note in the report and must keep the `.sh` suite green).
- Produces: `Get-GrokConfigMerge`, `Invoke-GrokConfigMerge`.

- [ ] **Step 1: Write the failing suite**: every Task 1 fixture and wrapper
  case, same expectations (protocol joined with LF, compared byte for byte).
  On macOS the suite refuses (guard); run its cases locally by dot-sourcing
  the lib in a scratch `pwsh` script, and CI windows runs the suite.
- [ ] **Step 2: Run** the scratch runner under `pwsh` on this Mac -> FAIL.
- [ ] **Step 3: Implement** in `aitools-lib.ps1`. JSON read with
  `ConvertFrom-Json -AsHashtable` and `-DateKind String` when the running
  pwsh supports it (else keep the raw text: f18 must pass on the CI pwsh);
  `[long]`/`[int]` integer, `[double]`/`[decimal]` unsupported, `[bool]`.
  File read as bytes and decoded UTF-8; write UTF-8 without BOM.
- [ ] **Step 4: Run** the scratch runner -> PASS; pwsh parser on both
  touched `.ps1` files.
- [ ] **Step 5: Commit.**

### Task 3: setup-user-cursor step 6, script cases

**Files:**
- Modify: `scripts/setup-user-cursor.sh` and `scripts/setup-user-cursor.ps1`
  (header "Does six things" (step 3 kept as a retired notice), item 6, and a `~/.grok/config.toml:` block
  with Managed / Preserved lines; step 6 after step 5, inside the cursor
  body markers)
- Modify: `tests/grok-config/test-grok-config.sh` and `.ps1` (script cases)

**Interfaces:**
- Consumes: `grok_config_merge` / `Invoke-GrokConfigMerge`;
  `resolve_user_repo_path` / its PowerShell twin (rc 0 found, 1 none, 3
  resolver error, already recorded by the library).

- [ ] **Step 1: Write the failing script cases** (isolated `HOME`,
  `GROK_HOME`, a fake dotprofile with `profile.json`, `config.json`
  pointing at it as the existing cursor suites do; stub `rg`/`agent` on
  PATH as they do): fresh home -> `grok config|created` row and the file
  equals f01's `expected.toml`; second run -> `verified`, target bytes and
  mtime unchanged; Jose's live-shape file -> `updated` + DETAIL rows;
  malformed file -> ERROR row, exit 1, target byte-identical;
  no `grok.config` -> `n/a (no grok.config in profile)`; no dotprofile ->
  `n/a (no dotprofile)`; `AITOOLS_DRY_RUN=1` -> `dry-run: would create`,
  no file; `GROK_HOME` unset -> `$HOME/.grok/config.toml`.
- [ ] **Step 2: Run** -> FAIL.
- [ ] **Step 3: Implement step 6** in both twins: resolve the dotprofile;
  rc 3 -> log at info, no row (as step 3); rc 1 -> OK `n/a (no
  dotprofile)`; else merge `<dotprofile>/profile.json` into the R2 target.
  Rows: created -> OK `created`; updated -> OK `updated`; unchanged -> OK
  `verified`; n/a -> OK `n/a (no grok.config in profile)`; dry run -> OK
  `dry-run: would create` / `dry-run: would update` / `verified`; one
  DETAIL per CHANGED/ADDED line (its text after the prefix); each WARN ->
  `write_warn "grok config"`; error-* (including `error-render`,
  `error-write`, `error-validate`) -> `write_error "grok config"
  "config.toml not merged" "<REASON>"`. Log line `Step 6: Grok Build
  config.toml`.
- [ ] **Step 3b: Retire step 3 (R5)** in both twins: remove the
  `cli-config.json` merge code; step 3 logs one info line `Step 3:
  ~/.cursor/cli-config.json is no longer managed (Grok Build reads
  ~/.grok/config.toml) -- left unchanged` and writes no row, no backup,
  nothing. Keep the `// --- BEGIN/END profile preferences` block and its
  two default lines byte-identical in both twins (build-deploy.sh's
  substitution must still find them exactly once until baf2-6 merges);
  the block's values become unused. Header: drop the cli-config.json
  managed-fields lines, say the file is no longer written. Script case:
  an existing `cli-config.json` is byte-identical and mtime-unchanged
  after a run, and no `cli-config.json.bak.*` appears. Today the only
  `cursor cli` OK row comes from step 3, so step 2 now writes it (every
  code path reports, script-standards.md "End-of-run summary"): installed
  or already installed -> `write_summary OK "cursor cli" "<agent --version
  first line, cut to 30 chars>"`; dry run -> `dry-run: would install` or
  the version; the failure paths keep their `write_error` / `write_action`.
  Update every existing suite expectation of the old `cursor cli`
  `verified`/`created`/`updated` rows (find them with rg over tests/).
- [ ] **Step 4: Run** the suites, the existing `rules-fanout-cursor`,
  `skills-fanout`, `b8-consumers` and `claude-mdm` `.sh` suites (they run
  setup-user-cursor) -> PASS; `bash -n`, pwsh parser.
- [ ] **Step 5: Commit.**

### Task 4: docs and release note

**Files:**
- Modify: `.claude/rules/managed-file-deployment.md`,
  `reference/managed-file-deployment.md`,
  `.cursor/rules/managed-file-deployment.mdc` (deployment-types row: TOML
  config, read-then-merge on the `grok.config` leaves, no review menu,
  file `~/.grok/config.toml`)
- Modify: `reference/user-repo.md` (the `grok.config` section of the
  profile.json schema and example; the `scope` line), and
  `reference/managed-configuration.md` (an entry for `~/.grok/config.toml`)
- Modify: `RELEASE_NOTES.md` (new minor version per
  documentation-standards.md; check `VERSION` and the check scripts'
  version rules)

- [ ] **Step 1:** Write the rows and sections from the Global Constraints
  (managed/preserved, target, statuses, rows); no JSON registry paths
  (governed-data-access.md).
- [ ] **Step 2: Run** `bash scripts/check-pre-commit.sh` from the worktree
  -> no new FAIL.
- [ ] **Step 3: Commit.**
