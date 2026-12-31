# aitools Release Notes

## Versioning

`major.minor.patch` -- not semver (no API contract), but follows the same spirit:

- **Major** (v0 → v1): structural changes to CLI commands, architecture, or project layout
- **Minor** (v0.14): new features, new managed tools, batches of improvements
- **Patch** (v0.14.1): isolated bug fixes with no new functionality

Multiple changes on the same day roll into one release. Bug fixes ship alongside features in the same minor if they land together.

---

## v0.109.0 -- Waves 5-6: Harvester, Model Policy, Fan-Out Order (2026-12-31)

Not tagged. One entry for waves 5 and 6 of the user-scope harness overhaul:
PRs #294, #295, #296, #297 and #298 (merged), #299 (rules and vocabulary)
and #300 (reference corrections). The session archiver no longer leaves a
stale `index.lock` or a second archive per session; decision D-DEL17 (every
Claude Code delegate on Opus 5.5) is recorded and gets an observe-mode check;
`setup-user-codex` runs before the skills hub; and the references, rules and
`/tool-ops` data say what the wave shipped.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `scripts/ait-harvest.py` (incident #188, PR #294): session archiving no longer leaves a stale `.git/index.lock` in the dotprofile. `_git()` never kills git: a git that runs past its budget gets SIGTERM on POSIX (git removes its own lock files on that signal) and is left to finish on Windows, or on POSIX when it has not exited 5 s after SIGTERM; its output goes to temp files, not pipes, and no pull or push runs while one is left running. Catch-up (`commit_pending_archives()`) adds and commits pending archives in batches of at most 100 files and 64 MiB, stages removed paths with `git rm --cached --ignore-unmatch`, starts no batch with less than 2 s left or while an `index.lock` exists, logs a warning with the count still pending, and pushes once, after the last batch. |
| 2 | High | `scripts/ait-harvest.py` (incident #189, PR #294): a resumed session is no longer archived again under each new date. `_resolve_archive_dest()`, used by the Claude Code, Antigravity and Cursor archivers, gives each session one archive: an existing archive of the same session (same 8-character id prefix and same first 4 KiB; an empty archive counts) is reused and keeps its date, the newest-dated one when copies from before this fix exist under several dates, and subagent copies use that date. A file that holds another session, or cannot be read, is never written over (logged, not archived). Duplicates made before this fix are left as they are. `tests/harvest/test-ait-harvest.py` gains 14 tests (37 in the suite). Incidents #188 and #189 are filed through `/incident` (`planned`, linked to PR #294); the incidents registry `meta.lastUpdated` goes 2026-12-29 -> 2026-12-31. |
| 3 | Medium | Fan-out order (PR #298, RFI `d8de-19`): `setup-user-codex` now runs before `setup-user-agents` in `deploy_scripts` (`scripts/aitools`), `$deployScripts` (`scripts/aitools.ps1`) and Step 24 of both installers, so a machine with only the Codex CLI gets `~/.agents/skills/` on the first run instead of the second. The order is `deploy-harness`, `setup-user-claude`, `setup-user-opencode`, `setup-user-codex`, `setup-user-agents`, `setup-user-cursor`, `setup-user-antigravity`, `setup-user-mcp`, `setup-cursor-ide-mcp`, `setup-user-skills`, `setup-user-settings`, `setup-user-hooks` (Step 24 without `deploy-harness`, which runs in Step 23). `tests/install-order` (`.sh`, `.ps1`) gains a "fanout run" case that runs the real `setup-user-opencode`, `setup-user-codex` and `setup-user-agents` in that order for a codex-only machine, a machine with no consumer and an opencode-only machine; the `tests/hookin` expectations follow the new order. |
| 4 | Medium | Skills prunes (PR #298; RFI `d8de-24`, PR #291 findings N9 and e238-3): on Windows the retired-skill prune and the collision cleanup of `Invoke-HarnessSkillsFanout` keep a copy that holds a symlink or junction (`Test-FanoutTreeHasReparse`), as the local Cursor prune already did, and all three Windows prunes remove copies, and old backups, that hold ReadOnly files (`Remove-FanoutTree`, `Remove-FanoutOldDestBackups`). In both libraries the three prunes share one backup-and-remove step (`_fanout_backup_remove` / `Invoke-FanoutBackupRemove`), so the retired-skill prune and the collision cleanup now rotate old backups only after a verified copy and leave no partial copy or empty backup directory when a backup fails, as the local prune has done since PR #291. The collision cleanup's "Cannot remove" error now adds "it may be partly removed". `tests/skills-fanout` (`.sh`, `.ps1`) cover the link, ReadOnly and failed-backup cases, and the `.ps1` also a delete blocked by a held file. |

### New features

| # | Change |
|---|--------|
| 5 | Model policy D-DEL17 (Claude Code, PR #297): every delegate runs on Opus 5.5 at high effort, launched as `general-purpose` with `model: "opus"` and `effort: "high"`; the `opus` alias is pinned by `ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5` in the user settings, and the proof is `message.model` in the delegate's transcript. `delegation-duty-guard` gains an observe-mode `model-policy` check (advisory, never blocks in any mode) on Claude Code `Agent` and `Task` launches only (a Cursor `Task` or a Grok Build launch on the compat path is skipped): one line `model policy (D-DEL17): ...` per finding (`no-model`, `other-model`, `superseded-type`, `other-effort` when the input carries `effort`, `alias-unset`, `alias-other`) and nothing for a compliant launch; the `alias-` lines ask the agent to report the variable, not to change the settings. The policy data is the manifest entry's `config.model_policy`; the `delegation` event gains `d.model_policy`. Tests: new class `DelegationDutyGuardModelPolicyTests` in `tests/hooks/test-ait-hooks-guards.py`; the Claude Code `Agent` payloads of `test-delegation-duty-guard.sh`, `test-hooks-smoke.sh` and `test-ait-hooks-lifecycle.py` follow D-DEL17. |

### Improvements

| # | Change |
|---|--------|
| 6 | Harness matrix (PR #296): `scripts/generate-harness-matrix.py` takes each harness's per-platform status from the `/tool-ops` `versionDeps.platforms` field (`tested` / `untested`), falling back to the `verifiedOn` prose, and the Display Name from the direct-key `/tool-ops` `displayName`, so `codex` reads `OpenAI Codex CLI` and `opencode` reads `OpenCode CLI`, each with `T (macOS runtime) / D (hooks) / U (Win, Linux)`. `tests/hooks/test-generate-harness-matrix.py` (58 -> 63 tests) joins `/tool-ops` through the generator's own alias table, checks that join against the generator's, and rejects a `platforms` value other than `tested` or `untested`. `reference/harness-matrix.md` is regenerated (only the `codex` and `opencode` rows and notes change). |
| 7 | `/tool-ops` data (PR #296): `versionDeps.platforms` added to `antigravity`, `codex`, `opencode` and `grok-build` (restating each entry's `verifiedOn`); the Antigravity `scope`, `quickRef` and `rulesAndSkills.nativeRuleLocations` describe Option AGY-Direct instead of the retired bootstrap plugin, and the new `rulesAndSkills.skillsExcludeGuard` records the `skills.json` `"exclude"` guard as `T` on macOS (canaries `Me7bd-023` / `Me7bd-023b`); the Codex `hookFireRate` KPI reads `~/.aitools/logs/hook-compliance.jsonl`. The `/tool-ops` skill's fan-out text and Antigravity lookup row follow Option AGY-Direct (`SKILL.md` 18,665 -> 19,271 bytes). |
| 8 | `/tool-ops` data (PR #300): the Antigravity entry no longer calls the whole Task 14 live canary pending. Twelve fields record what live macOS logs (2026-12-11 to 2026-12-29, 63 sessions, 0 dispatcher errors) verify in observe mode: the global `hooks.json` auto-load, `invoke_subagent` args parsing and the PostToolUse `{}` reply. PostToolUse `overwriteResult`, `run_workflow` / `swarm` hook firing, the enforce-mode deny reply, Windows and Linux stay pending. `hooksStatus` still says "pending", so the matrix label and `reference/harness-matrix.md` do not change. |

### Documentation

<!-- session commander: confirm #299 merged -->

| # | Change |
|---|--------|
| 9 | Rules and vocabulary follow wave 5 (PR #299): `.claude/rules/deploy-paths.md` lists the new run order and why `setup-user-codex` runs before `setup-user-agents`; `config-file-safety`, `managed-file-deployment` and `deploy-paths` (and their Cursor twins) name the Cursor skills prune outside `cursor-cloud` and the verified backup every fan-out skill prune makes; `/glossary` records `removed` and `retired` as synonyms for the prune outcome (RFI `d8de-25`), lists the ten `/delegate` prompt elements under `delegation duty`, and cites element 9 as the `mission brief` source; `CLAUDE.md` says ten prompt elements (was eight); `.claude/rules/hook-lifecycle.md` names `-Harnesses`, moves its intent to the heading shape (OpenCode added) and re-wraps its long lines; the `harvest`, `tool-eval` and `tool-registry` skills replace the retired `~/.gemini/config/plugins/aitools/skills/` path with `~/.agents/skills/` and `~/.cursor/skills/` in `cursor-cloud` only, and `chrome-devtools-aitools` describes the anchored `"/.agents/skills/<name>"` entries in `~/.gemini/config/skills.json` `"exclude"` in its place. |
| 10 | D-DEL17 records (PR #297): RFCs 0004 v3, 0006, 0008 and 0009 each gain an "Amendment 2026-12-31" (v1.0): the decision verbatim and the policy (0006), the launch check as built and its tests (0008), the facts and the verification case (0009), and the subagent definition artifact withdrawn (0004 v3); the D-DEL16 policy table, pinned agent types and fallback are marked superseded in place, and `rfcs/README.md` gains an amendments row. `reference/delegation-reference.md` v1.3 -> v1.4 adds ledger entry D-DEL17, marks D-DEL16 superseded and describes the check. `reference/tool-ops-claude-code.md` "Subagent Model and Effort" v1.0 -> v1.1 adds item #44 (the alias pinned by the variable), updates items #39 and #43, and adds docs D6 to D8 and observations F1 to F3. `/tool-ops` `claude-code` records `versionDeps` items 39 to 44 and a fifth `delegation-duty-guard` probe case. The `/delegate` Claude Code launch recipe and the `delegation-duty-guard` rows of `.claude/rules/hook-rollout.md` and `.cursor/rules/hook-rollout.mdc` follow D-DEL17. |
| 11 | `reference/tool-ops-antigravity.md` v1.6 -> v1.7 (PR #296): records the anchored `skills.json` `"exclude"` guard as `T` on macOS (canaries `Me7bd-023` / `Me7bd-023b`; bare-name entries and Windows untested) and marks the bootstrap plugin retired in Wave 2A (PR #282). |
| 12 | `reference/framework-governed-vocabulary.md` (PR #295): the one line the stricter python-engine `MD013` of PR #291 newly flags is split inside its list item, wording unchanged, and the file passes the Markdown lint gate in both engines. |
| 13 | Run order of PR #298 in the references (PR #300): `reference/deploy-harness-fanout.md` v1.1 -> v1.2 moves `setup-user-codex` to row 4; `reference/managed-configuration.md` v1.6 -> v1.7 reorders and renumbers both section 2 lists; `reference/aitools.md` v1.5 -> v1.6 (the section 1 fan-out line; the diagram names the `~/.codex/` and `~/.config/opencode/` targets), `reference/harness.md` v1.3 -> v1.4 (all twelve scripts) and `reference/tool-dependencies-and-order.md` v1.3 -> v1.4 (14 script pairs, Phase E renumbered through 24.11 and Sync #12, the Step 24 and section 4.3 lists, and Steps 16b `setup-codex` and 16c `setup-opencode` in the Phase D diagram); `reference/tool-ops-codex.md` v1.1 -> v1.2 and `reference/tool-ops-opencode.md` v1.1 -> v1.2 state the new neighbours; `README.md` gives the order with its reason, both MDM run blocks add `setup-user-opencode` and `setup-user-codex`, the hooks comment names OpenCode, and the `setup-<tool>` list adds `brew`, `codex` and `opencode`. |
| 14 | Other fan-out corrections (PR #300): `reference/deploy-harness-fanout.md` v1.2 cites `reference/tool-ops-antigravity.md` v1.7 and `/tool-ops` in the `skills.json` status note, marks Grok Build and OpenCode skill dedup across skill roots unverified (no recorded source), honours `GROK_HOME` and `CODEX_HOME` in the section 8.2 check, and says in section 8.3 what the `--dupes` run returns; `reference/managed-configuration.md` v1.7 section 4.2 adds OpenCode as the fourth Tier-1 harness `register-hooks.py` detects, with its `plugin-ts` target and `opencode hooks` summary row. |
| 15 | `reference/artifact-harvesting.md` v1.3 -> v1.4 (PR #300) describes PR #294: one archive per session (`_resolve_archive_dest()`) in the Claude Code, Antigravity and Cursor flows, the batched catch-up commit in the section 5.1 diagram, a new "No git is killed (#188)" safety guard, and bounded batches in section 4; the intent moves to the heading shape and four code fences are marked `text`. |
| 16 | Skills prune docs (PR #300): `reference/skills.md` v1.8 -> v1.9 adds "Backup and removal" to section 6.3, the step the three prunes share since PR #298, points sections 5.2 and 6.3 to it, says no caller passes the collision skip-list and no test covers its cleanup, names the local prune in section 6.2 and gives the PR #298 run order in its "Agents skills" row, and says in section 10 why the prunes cannot see `aitool-ops` and `aitool-eval`; `reference/cursor-practices.md` v1.4 -> v1.5 points its local prune paragraph to `skills.md` 5.2 and 6.3, adds the PR #298 backup hygiene, and says the `aitools-bootstrap.md` plugin rule was retired in Wave 2A (PR #282). |
| 17 | PR #291 review advisories (PR #300): `reference/logging.md` v2.7 -> v2.8 names the optional `hook-compliance.jsonl` fields (`intendedDecision`, `validationSteps`, `error`) and the Antigravity, OpenCode and Codex `hookFireRate` KPIs it feeds, and lists `emit_compliance_log()` as a user of `_rotate_log_file` and among the hook writers; `reference/user-repo.md` gains version lines (v1.1: `reposPath` is chosen in installer Step 11 and written in Step 12, was Step 3; `googleDrives` comes from Step 11b, was Step 4); `scripts/README.md` v1.2 -> v1.3 aligns Purpose and Scope on five usage examples and describes `setup-user-claude` and `build-deploy.sh` as they work today. |
| 18 | Lint fixes and engine notes (PR #300): `reference/managed-file-deployment.md` v1.3 -> v1.4 clears its lint findings with no change of meaning (a long status line re-wrapped; terminal lines quoted in code spans lose their leading spaces, which the text now states; `Uncommitted change in <repo>` is a code span; the regex pipes in the validation table are escaped); `reference/hook-spec-template.md` re-flows its `CanonicalEvent` field list; `reference/framework-managed-file-deployment.md` names Option AGY-Direct for `setup-user-antigravity` (`AGENTS.md`, `rules/*.md`, `skills.json`, removal of the retired `plugins/aitools/`) and moves its intent to the heading shape; `reference/pre-commit-checklist.md` step 22 says that `--engine auto` hands the `MD` rules to a global `markdownlint-cli2` when one is on `PATH`, that CI runs the Python engine because no job installs `markdownlint-cli2` (issue #292), and to run both engines before a push. |
| 19 | `/tool-ops` skill (PR #300): a "Claude Code operational knowledge" row for subagent model and effort, the `opus` alias and `ANTHROPIC_DEFAULT_OPUS_MODEL` (#39 to #44), pointing to `reference/tool-ops-claude-code.md` "Subagent Model and Effort (#39-#44)" (`SKILL.md` 19,271 -> 19,454 bytes, under the 20,000-byte limit). |
| 20 | `RELEASE_NOTES.md` (PR #300): this entry; one of the six lines the stricter python-engine `MD013` of PR #291 newly flags is re-wrapped, wording unchanged (the v2 "MCP Architecture Change" list); the other five are version headings, which cannot be wrapped. The file stays outside the lint scope: the Markdown files `scripts/check-markdown.py` selects with `--staged`, `--base` or `--all` (`--all` takes every one; `--staged` and `--base` take those staged or changed), that is every `.md` file outside the ignored directories (`.git`, `.scratch`, `.aitools`, `deploy`, `harvesting`, `node_modules`) except the vendored upstream skills (`scripts/vendored-skills.json`) and `RELEASE_NOTES.md`. |
| 21 | `plans/user-scope-harness-overhaul/takeover-plan.md` v2.0 and v2.1 (session commander, direct to `main`): records PRs #287, #289 and #291 merged, the commander's decisions TD-10 to TD-15 and the plan for waves 5 and 6; then wave 5 merged and wave 6 launched. |

### Files created

| File | Purpose |
|------|---------|
| `tests/skills-fanout/golden/retired-link.txt` | Golden summary records: a retired-skill copy that holds a link, kept with a warning and an ACTION row |
| `tests/skills-fanout/golden/retired-readonly.txt` | Golden summary records: a retired-skill copy that holds a ReadOnly file, backed up and removed |
| `tests/skills-fanout/golden/cursor-local-prune-readonly.txt` | Golden summary records: the local Cursor prune removes a copy that holds a ReadOnly file |

**Verified on:** macOS, each PR's own checks run locally (test suites under an
isolated `HOME`; Markdown lint in both engines on changed `.md` files);
`CI / linux`, `macos` and `windows` green on the merged heads of
PRs #294 to #298 (the `.ps1` suites run only there). PRs #299 and #300 change
docs, rules, skills and registry data; their CI runs on each PR.

---

## v0.108.0 -- Overhaul Leftovers: Local `~/.cursor/skills` Prune, `MD013` Engine Parity, `-Harnesses` Alias & Reference Corrections (2026-12-31)

Not tagged. Closes the small defects the harness overhaul left behind, in one PR: old aitools skill copies in `~/.cursor/skills/` on local machines, a line-length difference between the two `check-markdown.py` lint engines, a missing PowerShell parameter alias, and reference text that still described the state before Option AGY-Direct and before pre-push steps 11 and 12.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `scripts/setup-user-cursor.{sh,ps1}` step 5, local machines: backs up and removes the skill directories an older fan-out left in `~/.cursor/skills/`, including the retired `aitool-continue` and `tool-adopt` (new `fanout_prune_local_skills` / `Invoke-LocalSkillsPrune` in `scripts/aitools-lib.{sh,ps1}`). Cursor loads `~/.agents/skills` and `~/.cursor/skills`, so those copies were duplicates. A directory counts as an aitools copy only when its name is a skill in `~/.aitools/skills` or a retired name and every file in it equals the harness file or one of its `*.bak.*` backups (or the whole directory equals a `<name>.bak.*` backup directory). Backups go to `~/.cursor/skills.bak.<UTC>/<name>/` (verified, newest 5 kept) and each removal is a `removed` DETAIL row. User directories and symlinks stay; a directory with an aitools name that does not match stays with one WARN and one ACTION row. `--dry-run` writes nothing, and `cursor-cloud` is unchanged. |
| 2 | Medium | `scripts/check-markdown.py`: the python engine's `MD013` now applies the same test as `markdownlint` v0.42 (`strict: false`, `stern: false`). The last run of non-whitespace is cut to one character before the line is measured, lengths count UTF-16 code units, and only GFM tables are exempt instead of every line that starts with a pipe. Lines of 81 to 84 columns whose last word starts at column 81 used to pass `--engine python` (CI) and fail `--engine cli2`; both engines flag the same lines across every file in lint scope. A table now ends at a line with no pipe, a thematic break, a list item including an empty one, an HTML block or an indented line, and long lines inside HTML comments are no longer exempt (cli2 flags them; no tracked line is affected). |

### Improvements

| # | Change |
|---|--------|
| 3 | `scripts/setup-user-hooks.ps1`: `[Alias("Harnesses")]` on `-Harness`, so the `.ps1` accepts `-Harnesses` as the `.sh` accepts `--harnesses`. |
| 4 | `/tool-ops`: the Antigravity `hookFireRate` KPI names `~/.aitools/logs/hook-compliance.jsonl` (one record per `dispatch.py` run, written by `emit_compliance_log()`) and the session `events.jsonl` as its sources, in place of `hook-dispatch.log`, which holds dispatcher warnings and errors. |
| 5 | Tests: `tests/skills-fanout/test-skills-fanout.{sh,ps1}` cover the local prune (normal run, rerun, dry run, no harness skills, a retired-name copy that holds a link, a name retired only in the manifest) against six new golden records; `tests/markdown/test-check-markdown.py` `TestMd013EngineParity` holds lines at 80, 81 and 84 columns and the config's exemptions for both engines (the `cli2` half is skipped when `markdownlint-cli2` is not on `PATH`); `tests/hooks/test-register-hooks.py` `TestSetupUserHooksHarnessesAlias` checks the alias through `pwsh`. |

### Documentation

| # | Change |
|---|--------|
| 6 | `reference/pre-push-checklist.md` (v1.1): documents pre-push step 11 (rule delivery metadata, `scripts/check-rule-metadata.py`) and step 12 (harness matrix freshness, `scripts/generate-harness-matrix.py --check`), adds `setup-user-codex` to the step 7 dry runs, drops the retired relay file from step 9, and gains an Intent block. `scripts/README.md` (v1.2) gives 12 pre-push steps (was 10), gives the pre-commit steps as 1-22 plus 4b with 3, 10 and 13 retired (the `.ps1` lacks only step 19), describes `setup-user-hooks` as registering the manifest hooks through `register-hooks.py`, and gains an Intent block. |
| 7 | `reference/managed-configuration.md` (v1.6): updated for Option AGY-Direct. The Antigravity `plugin.json` row, section 6.4 and the delivery and path rows describe the `~/.gemini/config/skills.json` `"exclude"` guard and the retirement of `~/.gemini/config/plugins/aitools/`; section 2 lists the current run order. The Codex CLI and OpenCode configuration files are named as not covered yet. Section 5 names installer Step 12 (was Step 5) as the step that runs the config writer. |
| 8 | `reference/script-standards-detail.md` (v1.2): the tool name table replaces the retired `antigravity plugin` row with `antigravity agents` and `antigravity rules`, redefines `antigravity skills` as the `skills.json` `"exclude"` guard, adds `agents skills`, states the `cursor-cloud` gate and the local removal in `cursor skills`, and drops the retired `relay sync` row. The `aitools config` row names installer Step 12 (was Step 5). |
| 9 | `.claude/rules/hook-rollout.md` and `.cursor/rules/hook-rollout.mdc`: the `workflow-delegation-guard` row says the hook scores 10 `/delegate` elements (was 8), as `DUTY_TOTAL=10` in `shared/hooks/legacy/workflow-delegation-guard.sh` and `shared/hooks/ait_hooks/lib/delegation_scorer.py`. |
| 10 | `reference/cursor-practices.md` (v1.4) and `reference/skills.md` (v1.8) describe the local `~/.cursor/skills/` prune. |
| 11 | `reference/logging.md` (v2.7): section 3 lists `hook-compliance.jsonl` (written by `emit_compliance_log()` in `shared/hooks/ait_hooks/runtime.py`, one record per `dispatch.py` run), and section 1 names it among the files `AITOOLS_LOG_DIR` moves. |
| 12 | `reference/user-repo.md`: "Config Schema (v3)" names installer Step 12 (was Step 5) as the installer step that calls the config writer. One paragraph is re-wrapped, wording unchanged, so that no line starts with `#83` (`MD018` in `markdownlint-cli2`). |

### Files created

| File | Purpose |
|------|---------|
| `tests/skills-fanout/golden/cursor-local-prune.txt` | Golden summary records: local prune, normal run |
| `tests/skills-fanout/golden/cursor-local-prune-rerun.txt` | Golden summary records: second run, nothing left to remove |
| `tests/skills-fanout/golden/cursor-local-prune-dry.txt` | Golden summary records: `--dry-run` |
| `tests/skills-fanout/golden/cursor-local-prune-noharness.txt` | Golden summary records: no `~/.aitools/skills`, nothing removed |
| `tests/skills-fanout/golden/cursor-local-prune-retired-link.txt` | Golden summary records: a retired-name copy that holds a link, kept |
| `tests/skills-fanout/golden/cursor-local-prune-manifest-only.txt` | Golden summary records: a name retired only in the manifest, kept |

**Verified on:** macOS (bash 5 and `/bin/bash` 3.2, `pwsh` for the library function and the alias metadata, `markdownlint-cli2` v0.25.0). The `.ps1` test harnesses run on the Windows CI job and the `cursor-cloud` cases on the Linux CI job.

---

## v0.107.1 -- OpenCode Round-Trip Test: Windows Shutdown-Record Race (2026-12-31)

Not tagged. Test-only fix; the generated OpenCode plugin is unchanged.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `tests/hooks/test-ait-hooks-opencode.py` (`TestNodeJsAsyncRoundTrip`): the `location.shutdown` recorder now writes one file per call instead of appending to one shared file. The plugin dispatches `session_end` for every tracked session at once (`Promise.allSettled`), so two recorders run concurrently; on Windows the C runtime's `_O_APPEND` moves the file pointer to the end and then writes, so both could write at the same offset and one record was lost (`CI / windows` on `main` `81cb8345`, run 52889050702). The assertion is now stricter: exactly one `location.shutdown` record each for `loc-s1` and `loc-s2`. |

**Verified on:** macOS (the round-trip test 50 times in a row; a harness that
emulates the Windows append loses a record with the old recorder in every run
and with the new one in none). Windows: `CI / windows` on the PR.

---

## v0.107.0 -- Adopt OpenAI Codex CLI and OpenCode CLI V2, User-Scope Fan-Out, CodexAdapter Fixes & Option C `plugin-ts` Hooks (2026-12-30)

Not tagged. Adopts two harness CLIs in one release. OpenAI Codex CLI (`codex`, Phase 2 approved via RFI `e7bd-24`) completes Phase 3-5 across macOS, Windows 11, and Linux: adds standalone installer and rerun-upgrade scripts (`setup-codex`), user-scope fan-out (`setup-user-codex`), fixes all four `CodexAdapter` / `hooks-manifest.json` defects, wires orchestrators, MDM build, `TOOL_CMDS`, and 3-OS CI suites, authors `reference/tool-ops-codex.md`, and updates `/tool-registry`, `/tool-ops`, `shared/claude-shared.md`, repo rules, and reference indices. OpenCode CLI V2 (`anomalyco/opencode`, Phase 2 approved `RFI e7bd-25 = Yes`) is adopted across macOS (Homebrew tap `anomalyco/tap/opencode-v2`), Windows 11 (global npm `@opencode/cli`, `# UNVERIFIED` live), and Linux (official V2 `curl` installer with `--no-modify-path`, `# UNVERIFIED` live), with user-scope `AGENTS.md` + V2 `opencode.json` deployment (`~/.config/opencode/` + universal `~/.agents/skills/`, never creating `~/.opencode/`), the Option C strictly-async `plugin-ts` hook bridge, `/tool-registry` and `/tool-ops` entries, and its test suites wired across 3-OS CI. Both run in one install order: `setup-codex` at Step 16b, `setup-opencode` at Step 16c, and in Phase E `setup-user-opencode` before `setup-user-agents` and `setup-user-codex` after `setup-user-antigravity`.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `shared/hooks/hooks-manifest.json` & `shared/hooks/ait_hooks/adapters/codex.py`: fixed `capabilities.file_write.codex` to `apply_patch\|Edit\|Write` and `capabilities.subagent.codex` to `spawn_agent\|Agent\|Task`, while keeping `capabilities.file_read.codex` empty so `standing_order_guard.py` auto-skips dedicated file-op checks on Codex. |
| 2 | High | `shared/hooks/ait_hooks/ir.py`, `codex.py`, & `sh_file_fixup.py`: added `CanonicalEvent.file_paths` and `extract_apply_patch_file_paths()` to extract all unique targets from multi-file `apply_patch` payloads and resolve each via `event.cwd`-anchored symlink-aware `resolve_safe_path()`. |
| 3 | Medium | `codex.py`, `pre_emit.py`, `compaction_handoff.py`, & `subagent_skills_list.py`: added `SubagentStart`, `PreCompact`, and `PostCompact` support with `12,288 B` `_validate_codex_schema` enforcement, symmetric single-delivery deduplication between `PostCompact` and `SessionStart(source="compact")` in either order, and universal `~/.agents/skills/` root discovery. |

### New features

| # | Change |
|---|--------|
| 4 | Added cross-platform `scripts/setup-codex.sh` and `scripts/setup-codex.ps1` (standalone installer with `CODEX_NON_INTERACTIVE=1`, rerun upgrade via `codex update`, `minVersion 0.39.0` floor blocking `<=0.38.0` advisories, install-first cleanup of non-preferred brew/npm/bun/winget channels preserving `ChatGPT.app`, `Codex.app`, and `app-server-daemon`, stderr-aware `codex login status`, and Windows pre-junction flat `bin` backup). |
| 5 | Added `scripts/setup-user-codex.sh` and `scripts/setup-user-codex.ps1` plus `codex_config_dir` / `codex_is_installed` (`Get-CodexConfigDir` / `Test-CodexInstalled`) helpers: presence-guarded fan-out compiling `~/.codex/AGENTS.md` (`<= 65,536 B` enforced pre/post-write with rollback, `WARN` on `AGENTS.override.md`) and merging `~/.codex/config.toml` via `toml_config_merge` (`project_doc_max_bytes = 65536`, `[features] multi_agent = true`, profile `codex.config`, preserving `[hooks.state]`; never creating `~/.codex/skills/` or writing Markdown to `~/.codex/rules/`). |
| 6 | Wired `setup-codex` (Step 16b) and `setup-user-codex` (Step 24 / `deploy_configs`) across `scripts/aitools-install.{sh,ps1}`, `scripts/aitools`, `scripts/aitools.ps1`, `scripts/build-deploy.sh`, `scripts/check-pre-push.{sh,ps1}` (Step 7 MDM dry-run smoke coverage of `setup-user-codex.{sh,ps1}`), `scripts/check-post-push.{sh,ps1}` (`TOOL_CMDS`), and `.github/workflows/check.yml`, with TDD suites under `tests/codex/`. |
| 7 | `scripts/setup-opencode.sh` and `scripts/setup-opencode.ps1`: install and upgrade OpenCode CLI V2 (`minVersion: 2.2.6`, `CVE-2026-154438`), enforce `Node.js >= 22` (`node --version`) and `npm` on Windows, migrate colliding legacy V1 channels (`anomalyco/tap/opencode`, lagging `homebrew-core` `opencode`, npm `opencode-ai`) and dual macOS curl/npm shadows, report failed Linux upgrades honestly (`kept`), emit non-destructive `WARN` + `ACTION` notices on WinGet shadows or an older running shared daemon (never killing a live daemon), and check auth read-only via `opencode auth list --format json` (wired at `aitools-install` Step 16c, `scripts/build-deploy.sh`, and `scripts/check-post-push.{sh,ps1}` `TOOL_CMDS`). |
| 8 | `scripts/setup-user-opencode.sh` and `scripts/setup-user-opencode.ps1`: presence-guarded user fan-out ordered immediately **before** `setup-user-agents` across all four Phase E orchestrators (`scripts/aitools`, `scripts/aitools.ps1`, `scripts/aitools-install.sh`, `scripts/aitools-install.ps1`) so fresh OpenCode machines receive `~/.agents/skills/` on the first `aitools install`; deploys `~/.config/opencode/AGENTS.md` (from `~/.aitools/instructions/USER.md`, suppressing `~/.claude/CLAUDE.md` ambient fallback) and read-then-merges V2 `~/.config/opencode/opencode.json` (`instructions: ["~/.aitools/rules/*.md"]`, stripping stale `.claude/rules*` overlap, warning non-destructively on legacy V1 keys or `~/.opencode/opencode.json*` ancestor shadowing, omitting `~/.config/opencode/skills/`). |
| 9 | `shared/hooks/ait_hooks/adapters/opencode.py`, `shared/hooks/ait_hooks/hooks/{compaction_handoff,partial_read_guard,tool_ops_session_audit}.py`, and `scripts/register-hooks.py` (`registrationMode: "plugin-ts"`): Option C strictly-async `@opencode/plugin` TypeScript bridge wiring all 17 `opencode` manifest hooks in `~/.config/opencode/plugins/aitools/{index.ts,package.json}` (auto-discovered without editing `opencode.json`, zero `spawnSync`, pre-spawn `JSON.stringify` guard, `hasOwnProperty` + multi-route `matchToolRoute`, fail-open `execute.before`, backups outside `plugins/` in `~/.aitools/backups/opencode-plugin/`, bounded deduped `pendingContext` drained on `ctx.session.hook("context")`, turn-1 `initializedSessions`, `subagent.created` -> child `pendingContext`, `session.compaction.ended` OpenCode `post_compact` delivery, `stop` `verdict.context`/`verdict.reason` capture into `pendingContext`, `location.shutdown` tracked-session drain, `partial-read-guard` Tier-1 + `2,000-line / 50 KiB` Tier-2 default, nested `permission.evaluate` forwarding `tool`/`input` alongside `action`/`resources`, `pre_emit.py` 16 KB wire contract, all `PreToolUse` guards + `partial-read-guard` in `"observe"` mode per `HAK-11`). |
| 10 | Added isolated-`HOME` test suites `tests/opencode/test-setup-opencode.{sh,ps1}`, `tests/opencode/test-setup-user-opencode.{sh,ps1}`, and `tests/hooks/test-ait-hooks-opencode.py` (including real Node.js async `index.ts` -> `dispatch.py` round-trip tests across tool, `permission.evaluate`, `subagent.created`, `post_compact`, `stop`, and `location.shutdown` flows), plus updated `tests/install-order/test-install-order.{sh,ps1}` and `tests/hookin/test-hookin.{sh,ps1}` for Phase E ordering, wired across macOS (bash 5 + `/bin/bash` 3.2), Linux, and Windows in `.github/workflows/check.yml`. |

### Improvements

| # | Change |
|---|--------|
| 11 | Updated `/tool-registry` (`tools.opencode` promoted from `evaluating` to `supported` across macOS, Windows 11, Linux, `claude-code-web`, and `cursor-cloud` with `setupScript` metadata, Phase E ordering, real Windows `Node.js >= 22` guard, and honest `# UNVERIFIED` Windows/Linux flags) and added `tools.opencode` to `/tool-ops` (all `governanceModes` set to `"audit"`, full 17-hook inventory wired in `index.ts` with `shell.create.before` noted as direct `dispatch.py` ingress only, `~/.aitools/logs/hook-compliance.jsonl` + `events.jsonl` KPI sources, and runnable `mock-json-pipe` probes). |
| 12 | Updated `shared/claude-shared.md`: added `OpenCode CLI` (`opencode`) to the Managed CLI Tools table, Per-Platform Tools lists, Tools & Workflow summary, and Harness Adaptation pointer (`~/.aitools/reference/tool-ops-opencode.md`). |
| 13 | Updated `shared/skills/tool-ops/SKILL.md` (added `OpenCode CLI` / `opencode` to frontmatter description, synonym resolution, and Per-tool ops references) and `.claude/rules/hook-rollout.md` (added Tier-1 `opencode` column at `observe` mode in the per-harness enforcement table and native `enforce` wire-format bullet). |
| 14 | Integrated the Codex and OpenCode adoptions: `scripts/aitools-install.{sh,ps1}` run `setup-codex` at Step 16b and `setup-opencode` at Step 16c; all four Phase E orchestrators run `setup-user-opencode` before `setup-user-agents` and `setup-user-codex` after `setup-user-antigravity`; `compaction_handoff.py` delivers the post-compaction note on `post_compact` for both harnesses and keeps the `SessionStart(source="compact")` deduplication for Codex only; `shared/hooks/hooks-manifest.json` registers `compaction-handoff-compact` and `subagent-skills-list` for both. New `combined` checks in `tests/install-order/test-install-order.{sh,ps1}` verify that order statically in all four orchestrators and, on macOS and Linux, in a stubbed live install run. |

### Documentation

| # | Change |
|---|--------|
| 15 | Authored `reference/tool-ops-codex.md` (RFC-0017 per-surface `cli` vs `desktop` 7-state/7-stage qualification, user-scope fan-out topology, Starlark `.rules` warning, `/hooks` SHA-256 trust requirement, security/platform gotchas, and dual bash/PowerShell verification probes). |
| 16 | Promoted `codex` to `supported` via `/tool-registry` (keeping `versions.{windows,linux}: null` and `minVersion: "0.39.0"` / `blocked: ["<=0.38.0"]`) and added `codex` metadata (all `governanceModes: "audit"`) via `/tool-ops`. |
| 17 | Added OpenAI Codex CLI (`codex`) to `shared/claude-shared.md` (Managed CLI Tools table and Harness Adaptation), `shared/skills/tool-ops/SKILL.md`, `reference/README.md`, `reference/aitools.md`, `reference/script-standards-detail.md`, `CLAUDE.md`, and repo governance rules (`.claude/rules/` + mirrored `.cursor/rules/`). |
| 18 | Authored `reference/tool-ops-opencode.md` (`v1.1`): RFC-0017 per-surface qualification matrix (`CLI / TUI` vs `Desktop App`, honest `U` pending 3-OS CI cells on Windows 11 and Linux), Quick Tool Mapping (`2,000-line / 50 KiB` `read` cap), V2 shared background daemon architecture, Phase E deploy ordering (`setup-user-opencode` before `setup-user-agents`), `~/.opencode/` ancestor-walk footgun warning, Option C `plugin-ts` hook bridge (all 17 hooks, full lifecycle handler enumeration, `> 150 ms` 30-day median Phase 2 `--stdio-worker` trigger via `~/.aitools/logs/hook-compliance.jsonl`), Code Mode `execute`/`workflow` adapter-ready vs active nested `permission.evaluate` framing, and dual macOS/Linux (bash) + Windows (PowerShell) verification probes. Registered in `reference/README.md` (with v2.2 `## Intent` block and duplicate intro removed). |
| 19 | Regenerated `reference/harness-matrix.md` after merging the matrix generator from `main` (updates the `codex` row from empirical status `U` to `D`: verification records exist, live hooks canary pending; adds its ops reference; refreshes its event, capability and hook rollout cells), and changed `tests/hooks/test-generate-harness-matrix.py` to derive the expected status of every harness without a hand-written expectation (`codex`, `gemini-cli`, and later ones) from `/tool-ops` data instead of a literal letter. |
| 20 | Regenerated `reference/harness-matrix.md` with the `opencode` row (`plugin-ts`, surfaces `cli, tui`, empirical status `D`, `reference/tool-ops-opencode.md`) and its event, capability and hook rollout columns. Its lifecycle-event cells show the native plugin events `index.ts` dispatches (from a new `_CANONICAL_TO_NATIVE_EVENT` map in `shared/hooks/ait_hooks/adapters/opencode.py`, read only by the generator; `opencode` added to `KNOWN_SURFACES` in `scripts/generate-harness-matrix.py`). `tests/hooks/test-generate-harness-matrix.py` now takes each harness's expected Registration Mode from its `shared/hooks/hooks-manifest.json` entry (an explicit `registrationMode`, else `json-config` for a `.json` hook config) instead of requiring `json-config` for every harness, asserts the native OpenCode event cells, and rejects an `unspecified` Surfaces cell. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/setup-codex.sh` | macOS/Linux standalone Codex CLI installer, rerun upgrader, and channel migrator |
| `scripts/setup-codex.ps1` | Windows 11 standalone Codex CLI installer, rerun upgrader, and flat-dir migrator |
| `scripts/setup-user-codex.sh` | macOS/Linux user-scope `~/.codex/{AGENTS.md,config.toml}` fan-out script |
| `scripts/setup-user-codex.ps1` | Windows 11 user-scope `%USERPROFILE%\.codex\{AGENTS.md,config.toml}` fan-out script |
| `tests/codex/test-setup-codex.sh` | POSIX TDD suite for `setup-codex.sh` (all 4 Rerun-Upgrade Verification Gate cases + security floor) |
| `tests/codex/test-setup-codex.ps1` | Windows PowerShell TDD suite for `setup-codex.ps1` |
| `tests/codex/test-setup-user-codex.sh` | POSIX TDD suite for `setup-user-codex.sh` |
| `tests/codex/test-setup-user-codex.ps1` | Windows PowerShell TDD suite for `setup-user-codex.ps1` |
| `reference/tool-ops-codex.md` | OpenAI Codex CLI operational reference and RFC-0017 surface qualification matrix |
| `scripts/setup-opencode.sh` | macOS (Homebrew tap) and Linux (V2 curl) OpenCode CLI V2 installer/upgrader |
| `scripts/setup-opencode.ps1` | Windows 11 (global npm `@opencode/cli`) OpenCode CLI V2 installer/upgrader (`# UNVERIFIED` live) |
| `scripts/setup-user-opencode.sh` | macOS/Linux presence-guarded OpenCode V2 `AGENTS.md` + `opencode.json` deployer |
| `scripts/setup-user-opencode.ps1` | Windows presence-guarded OpenCode V2 `AGENTS.md` + `opencode.json` deployer (`# UNVERIFIED` live) |
| `shared/hooks/ait_hooks/adapters/opencode.py` | OpenCode V2 `OpenCodeAdapter` + strictly-async Option C `plugin-ts` generator |
| `reference/tool-ops-opencode.md` | OpenCode CLI V2 operational reference (RFC-0017 qualification, daemon, hooks, dual-OS probes) |
| `tests/hooks/test-ait-hooks-opencode.py` | Cross-OS Python unit, `register-hooks.py`, and real Node.js async round-trip tests |
| `tests/opencode/test-setup-opencode.sh` | Isolated-`HOME` macOS/Linux tests for `scripts/setup-opencode.sh` (bash 5 & 3.2) |
| `tests/opencode/test-setup-opencode.ps1` | Isolated-`HOME` Windows PowerShell tests for `scripts/setup-opencode.ps1` |
| `tests/opencode/test-setup-user-opencode.sh` | Isolated-`HOME` macOS/Linux tests for `scripts/setup-user-opencode.sh` & MDM pure-extract (bash 5 & 3.2) |
| `tests/opencode/test-setup-user-opencode.ps1` | Isolated-`HOME` Windows PowerShell tests for `scripts/setup-user-opencode.ps1` |

**Verified on:** macOS (`Darwin arm64`). Codex adoption: 254/254 Python hook unit tests (at `717b9a47`, before the merge of `main`), 11/11 synthetic isolated-`HOME` `dispatch.py --harness codex` probes, isolated-`HOME` `tool_ops_session_audit.evaluate(harness="codex")`, `tests/codex/test-setup-codex.sh` (106 passed, 1 skipped), `tests/codex/test-setup-user-codex.sh` (35/35 passed), `tests/skills/test-skill-size.sh`, `scripts/check-markdown.py --base origin/main --check-intent --strict-intent`, `scripts/check-path-refs.py`, `scripts/check-rule-metadata.py`, `scripts/check-pre-commit.sh`, and `scripts/check-pre-push.sh` (including Step 7 isolated-`HOME` MDM dry-run of `setup-user-codex.sh`). OpenCode adoption: `tests/hooks/test-ait-hooks-opencode.py` (unit, `register-hooks.py`, and real Node.js async round-trips), `tests/opencode/test-setup-opencode.sh` (bash 5 & `/bin/bash` 3.2, with macOS-simulated Linux via `AITOOLS_OPENCODE_PLATFORM=linux`), `tests/opencode/test-setup-user-opencode.sh` (bash 5 & `/bin/bash` 3.2), `tests/install-order/test-install-order.sh`, `tests/hookin/test-hookin.sh`, `tests/os-guards/test-os-guards.sh`, `tests/skills/test-skill-size.sh`, live isolated-`HOME` `tool_ops_session_audit.py` on `opencode` probes, `scripts/check-markdown.py --base origin/main --check-intent` & `--strict-intent`, `scripts/check-path-refs.py`, `scripts/check-ci-suites.pl`, `scripts/check-hook-parity.py`, and `scripts/check-script-compliance.sh`. Integration (merged tree, isolated `HOME`): the 9 Python hook suites (339 tests, 1 skipped) and 9 bash hook suites in `tests/hooks/`; `tests/codex/test-setup-codex.sh` (106 passed, 1 skipped), `tests/codex/test-setup-user-codex.sh` (35/35), `tests/opencode/test-setup-opencode.sh` (127/127), `tests/opencode/test-setup-user-opencode.sh` (37/37), `tests/install-order/test-install-order.sh` (29/29), and `tests/hookin/test-hookin.sh` (31/31), each on bash 5.3 and `/bin/bash` 3.2; `tests/agents/test-setup-user-agents.sh` (24/24), `tests/os-guards/test-os-guards.sh` (100/100), `tests/ci-suites/test-check-ci-suites.sh` (31/31), `tests/skills/test-skill-size.sh` (21/21); `scripts/generate-harness-matrix.py --check` up to date; and a generated `~/.config/opencode/plugins/aitools/index.ts` with zero `spawnSync`. Windows 11 (`.ps1` suites), native Linux, live real-`HOME` Codex CLI `/hooks` and OpenCode V2 daemon / Code Mode canaries, and live macOS Homebrew propagation remain pending; 3-OS CI covers the automated `.ps1` and Linux suites.

---

## v0.106.0 -- Antigravity duplicate file-load cleanup (2026-12-20)

Not tagged. Removes duplicate Antigravity file-loading instructions so the bootstrap rule, `/delegate` Antigravity reference, and `tool-ops-antigravity.md` each keep one job: the bootstrap lists the Option (b) reads, the skill holds delegation mechanics, and the ops reference records verified facts. Also records the 2026-12-20 subagent-first PR-shipping decision and tightens prompt-turn reporting.

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/antigravity/rules/aitools-bootstrap.md` (1,740 B): drops the duplicate skills/hooks frontmatter list and the standing-order-guard recap already held in loaded rules; keeps the Option (b) full-read list, binding follow rules, and recursive pass-down. Adds `subagent-driven-development` and `test-driven-development` to the Superpowers trigger list. |
| 2 | `shared/rules/subagent-first.md` v1.3: when the commander asks for the broad complete PR objective, the session agent prompts a subagent to handle that whole objective, including nested TDD, verifier, and GitHub Actions watcher subagents. |
| 3 | `shared/rules/prompt-turn.md`: empty REPORT items stay silent; the TURN END report line is removed. |
| 4 | `shared/rules/tool-ops.md` and `shared/skills/delegate/references/antigravity.md`: drop Scope exclusion lists that duplicated pointers already in the remaining text. |

### Documentation

| # | Change |
|---|--------|
| 5 | `reference/tool-ops-antigravity.md` v1.4: rewrites instruction-voice load directives as operational facts, points session-start file lists at the bootstrap rule and `shared/rules/delegation.md`, and keeps verification probes, scratch facts, and known gaps. |
| 6 | `reference/rules.md`, `reference/managed-context.md`, and `reference/harness.md`: record the bootstrap rule at 1,740 B. |
| 7 | `reference/prompt-turn-checklist.md` v1.24: How to respond now matches the condensed rule. Print a REPORT line only when that item has something to report, drop the old per-item turn-record template and the TURN END report line, and keep OL plus open RFIs. |
| 8 | `/delegate` now cites deployed ops files: `~/.aitools/reference/tool-ops-<harness>.md` in `SKILL.md` and the Claude Code, Grok Build, and Antigravity harness references. Skill-local `references/<harness>.md` paths stay skill-relative. |
| 9 | `reference/tool-ops-antigravity.md` v1.5: records shared chrome-devtools `pageId`, `invoke_subagent` async wakeup via `send_message`, and `browser` sandbox paths moved out of the `/delegate` Antigravity environment-limits section. |

**Verified on:** macOS (`Darwin arm64`): `tests/antigravity/test-antigravity-plugin.sh`, `tests/skills/test-skill-size.sh`, `scripts/check-path-refs.py`. Pre-commit and pre-push checks run before the PR; GitHub Actions CI is the remaining gate.

---

## v0.105.0 -- Skill and rule compression, investigate rule, RFC 0011 rewrite (2026-12-19)

Not tagged. Compresses harness skills and rules for token budget, retires `shared/rules/delegation-read-list.md` in favour of `/delegate` required-context, adds the `/investigate` trigger rule, and rewrites RFC 0011. Detail that left `SKILL.md` files now lives in `reference/*-reference.md`.

### Improvements

| # | Change |
|---|--------|
| 1 | Compressed `/delegate` (v3.7), `/handoff`, `/scratch`, `/investigate`, `/mission-control`, `/intent-writing`, `/intent-audit`, `/planning`, and `/aitool-continue`; moved harness and process detail into `reference/delegation-reference.md`, `reference/handoff-reference.md`, `reference/scratch-reference.md`, `reference/investigate-reference.md`, and `reference/mc-reference.md`. `/delegate` shipping recipe is `shared/skills/delegate/references/shipping.md`. |
| 2 | Retired `shared/rules/delegation-read-list.md`. Delegation prompts now carry brief `required-context` (`shared/rules/delegation.md`, `shared/claude-shared.md`, `/delegate`). |
| 3 | Added `shared/rules/investigate.md` and the Cursor project twin `.cursor/rules/investigate.mdc`. |
| 4 | Added skill eval fixtures under `shared/skills/{delegate,handoff,investigate,mission-control,scratch}/evals/` and `shared/skills/intent-writing/references/shape.md`. |
| 5 | Rewrote `rfcs/RFC-0011-structured-reports.md`; removed the superseded `briefs/874d-2-structured-reports-brief.json` and `plans/structured-reports/implementation-plan.md`, and dropped the deleted plan from the Mission command framework artifacts. |

### Documentation

| # | Change |
|---|--------|
| 6 | Updated incident filing (`/incident`, `.claude/rules/incident-governance.md`) so investigation stays with `/investigate`, while keeping origin/main Step 1b recurrence escalation. Intent shape now uses Purpose / Scope / Audience subheadings (`reference/skills.md`, `reference/rules.md`). Glossary `intent scope` no longer requires an explicit exclusion list. |

**Verified on:** macOS (`Darwin arm64`): `tests/skills/test-skill-size.sh` (23/23 PASS), `scripts/check-path-refs.py` (0 dead refs), `python3 -m py_compile shared/hooks/dispatch.py`. Pre-commit and pre-push checks run before the PR; GitHub Actions CI is the remaining gate.

---

## v0.104.0 -- Antigravity Subagent Nesting Depth & `run_workflow` Tooling Verification (2026-12-13)

Not tagged. Empirical probe findings from Antigravity 2.0 on macOS (`Darwin arm64`, session `f965c607`, probes `f026-1-depth-probe` and `f026-2-workflow-probe`) recorded across `reference/tool-ops-antigravity.md`, `registries/tool-ops.json`, `shared/skills/tool-ops/SKILL.md`, and `shared/skills/delegate/references/antigravity.md`.

### Documentation

| # | Change |
|---|--------|
| 1 | Recorded verified `invoke_subagent` (`TypeName: "self"`) recursive nesting through **depth 10** on macOS (safety cap; `>10` untested) with all 10 probed tools and `<user_rules>` intact at every level (`reference/tool-ops-antigravity.md`, `registries/tool-ops.json`, `shared/skills/delegate/references/antigravity.md`). |
| 2 | Documented `run_workflow` empirical behavior (`task-36`): callable from main and level-1 `self` subagents; `agent(type_name="self")` receives all 22 tools (21 main-agent tools + `finish`), inherits `<user_rules>`, and can call both `invoke_subagent` and nested `run_workflow` (returning via `finish`); `call_tool` raises `NameError` unless `call_tool` tools are declared in `run_workflow`. |
| 3 | Documented `research` subagent `<user_rules>` inheritance (`T`) and 9-tool set (`read_file`, `search_web`, `run_command`, `send_message`, `schedule`, `call_mcp_tool`, `list_resources`, `read_resource`, `manage_task`; no file-write or delegation tools). |
| 4 | Updated `/tool-ops` (`shared/skills/tool-ops/SKILL.md`) Antigravity operational knowledge lookup table to index subagent nesting depth, `research` tool limits, and `run_workflow` / workflow-agent capabilities. |

**Verified on:** macOS (`Darwin arm64`, Antigravity 2.0, session `f965c607`): JSON validation on `registries/tool-ops.json`, `tests/skills/test-skill-size.sh`, `scripts/check-pre-commit.sh`, `scripts/check-pre-push.sh`, and `scripts/check-path-refs.py`.

---

## v0.103.0 -- Re-order `aitools-install` (Phases A–E), Unify `deploy_configs` & Remediate Ordering Hazards H1–H7 (Closes `#236`) (2026-12-12)

Not tagged. Remediates GitHub Issue `#236` (`nobul-tech/aitools#236`) from branch `feat/689c-4-reorder-install-tools` (mission `689c-4-reorder-install-tools`, Antigravity session `85163e9d`). Re-orders `scripts/aitools-install.sh` and `scripts/aitools-install.ps1` into the authoritative Phases A–E dependency sequence (`brew -> uv -> python -> pywinpty -> perl -> bash -> node -> rust -> go -> gh/config/shell -> apps -> deploy-harness -> unified setup-user-* -> sync-relay`), unifies `scripts/aitools` and `scripts/aitools.ps1` `deploy_configs` / `Deploy-Configs` with Step 24, and fixes ordering hazards H1–H7.

### Improvements

| # | Change |
|---|--------|
| 1 | Re-ordered `scripts/aitools-install.sh` and `scripts/aitools-install.ps1` with strict `.sh`/`.ps1` parity into **Phases A–E** (Steps 0–25): **Phase A** (Step 0 prerequisites + Step 1 `setup-brew`), **Phase B** (Step 2 `setup-uv` -> Step 3 `setup-python` -> Step 3b `setup-pywinpty` -> Step 4 `setup-perl` -> Step 5 `setup-bash` -> Step 6 Node.js -> Step 7 `setup-rust` -> Step 8 `setup-go`), **Phase C** (Step 9 `setup-gh-cli` -> Step 10 `gh auth` -> Step 11/11b repos/drives -> Step 12 `setup-user-config` -> Step 13 `aitools`/`hh` -> Step 14 `setup-user-shell`), **Phase D** (Step 15 Claude Code -> Step 16 `setup-antigravity` -> Step 17 `setup-vercelcli` -> Step 18 `setup-pandoc` -> Step 19 `setup-typst` -> Step 20 `setup-modal` -> Step 21 `setup-datadog` -> Step 22 `setup-google-chrome`), and **Phase E** (Step 23 `deploy-harness` preserving `--skip-config` and `exit 2` abort -> Step 24 unified user-config fan-out -> Step 25 `sync-relay-to-cursor-agents.py`), preserving all `# --- BEGIN/END install log ... ---` extraction markers (remediates **H1, H2, H3, H4**). |
| 2 | Unified `deploy_configs` (`scripts/aitools`) and `Deploy-Configs` (`scripts/aitools.ps1`) with installer Step 24 so `setup-user-cursor` runs before `setup-cursor-ide-mcp` (remediates **H5**). |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 3 | High | **H6 (POSIX in-session `PATH`)**: Added `_ensure_session_path` in `scripts/aitools-install.sh` (called in Step 0 and after Steps 1, 2, 3, and 7) to prepend `$HOME/.local/bin` ahead of Homebrew and ensure `$HOME/.cargo/bin` is on the installer's live `PATH` (with `Refresh-Path` after Steps 0, 2, 3, and 7 in `scripts/aitools-install.ps1`). |
| 4 | High | **H3 (macOS `setup-perl.sh` check order)**: Fixed `scripts/setup-perl.sh` macOS branch to check `command -v perl` (system `/usr/bin/perl` >= 5.010) before failing on missing `brew`, matching the `/tool-registry` preferred method `system`. |
| 5 | Medium | **H7 (Step 25 & daily sync Python lookup)**: Switched `sync-relay-to-cursor-agents.py` invocation in `scripts/aitools-install.{sh,ps1}`, `scripts/aitools`, and `scripts/aitools.ps1` to `harness_python` / `Get-HarnessPython` (discovering uv shims, `python3`, and bare `python` on Windows, removing dead `py -3` on POSIX while keeping `py -3` fallback on Windows). |

### New features

| # | Change |
|---|--------|
| 6 | Added TDD ordering & hazard regression suites `tests/install-order/test-install-order.sh` (21 checks on bash 5 & `/bin/bash` 3.2) and `tests/install-order/test-install-order.ps1` (native Windows PowerShell twin), registered across macOS, Linux, and Windows in `.github/workflows/check.yml`. |

### Documentation

| # | Change |
|---|--------|
| 7 | Updated `reference/tool-dependencies-and-order.md` (`v1.0` -> `v1.1`, marking H1–H7 remediated and updating Step 3 Python for unpinned `setup-python` from PR `#240`) and updated step-number references across affected tests (`tests/brew/`, `tests/antigravity/`, `tests/hookin/`, `tests/profile/`, `tests/replay/`, `tests/pywinpty/`), `scripts/setup-pywinpty.ps1`, rules (`.claude/rules/interactive-menus.md`, `.cursor/rules/interactive-menus.mdc`, `.claude/rules/aitools-workspace.md`), and reference docs (`reference/managed-file-deployment.md`, `reference/managed-configuration.md`, `reference/managed-context.md`, `reference/harness.md`, `reference/rules.md`, `reference/skills.md`, `reference/tool-support-decision-tree.md`). |

### Files created

| File | Purpose |
|------|---------|
| `tests/install-order/test-install-order.sh` | Isolated-HOME macOS/Linux TDD ordering & H3/H5/H6/H7 regression suite (bash 5 & 3.2) |
| `tests/install-order/test-install-order.ps1` | Isolated-HOME Windows PowerShell TDD ordering & H5/H7 regression suite |

**Verified on:** macOS (`Darwin arm64`, `bash` 5.3.20 & `/bin/bash` 3.2.57, `pwsh`, `python3`, `perl`, isolated `HOME`): `tests/install-order/test-install-order.sh` (21/21 PASS on Bash 5 & `/bin/bash` 3.2), `tests/brew/test-setup-brew.sh` (49/49 PASS), `tests/antigravity/test-setup-antigravity.sh` (37/37 PASS), `tests/hookin/test-hookin.sh` (31/31 PASS), `tests/profile/test-install.sh` (68/68 PASS), `tests/profile/test-config.sh`, `tests/replay/test-replay.sh` (34/34 PASS), `tests/os-guards/test-os-guards.sh`, `scripts/check-ci-suites.pl`, `scripts/check-script-compliance.sh`, `scripts/check-path-refs.py`, `pwsh` AST `ParseFile` (0 errors, 0 BOMs), `scripts/check-pre-commit.sh --fix`, and `scripts/check-pre-push.sh`. Windows `.ps1` suites and Linux checks verified via GitHub Actions CI.

---

## v0.102.0 -- Fix uv-Managed Python Upgrades, Runtime Minor/Major Detection Menu & P0 setup-uv Bugs (Resolves Incident `#186`) (2026-12-12)

Not tagged. Resolves Incident `#186` from branch `fix/689c-5-uv-python-upgrade` (mission `689c-5-fix-uv-python-upgrade`, incorporating empirical `uv 0.13.15` findings and RCA from `689c-2-investigate-uv-python-rca`, Antigravity session `85163e9d`). Removes the hardcoded `3.14` minor pin in `scripts/setup-python.{sh,ps1}`, adds runtime detection of newer stable CPython minor/major releases with `read_menu_choice`/`Read-MenuChoice` interactive prompting, fixes cascading P0 `scripts/setup-uv.{sh,ps1}` upgrade bugs, adds TDD test suites across all 3 CI OSes, and writes the retrospective `/tool-eval` provenance record.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | Resolves Incident `#186`: removed hardcoded `TARGET_PY_VERSION="3.14"` / `$targetPyVersion = "3.14"` in `scripts/setup-python.sh` and `scripts/setup-python.ps1`. Reruns on the latest stable minor now execute `uv python upgrade` to keep all installed managed minors patch-fresh (fixing the no-op bug on older/flagless `uv python install`). Older `uv` versions lacking `--upgrade` or `--output-format json` emit `write_action` and fall back gracefully to unpinned `uv python install --default`. |
| 2 | High | Fixed P0 cascading `scripts/setup-uv.ps1` bug: stopped matching winget's `'No installed package'` as `LogOk "uv already up to date"`. Non-winget Windows `uv` installs now run `uv self update` and emit a visible `WARN` (or `ACTION` if `uv self update` fails) instead of silently staying frozen. |
| 3 | High | Fixed P0 cascading `scripts/setup-uv.sh` bugs: (a) macOS non-Homebrew `~/.local/bin/uv` installs now migrate install-first — installing/upgrading Homebrew `uv`, verifying `$BREW_UV --version` works, and then removing the shadowing `~/.local/bin/uv` so Homebrew `uv` wins on `PATH` (leaving the old binary untouched if verification fails); (b) Linux environments without Homebrew now upgrade existing `uv` via `uv self update` instead of warning and skipping, and detect Homebrew via `brew --prefix` rather than blindly treating `/usr/local/*` as Homebrew. |
| 4 | Medium | Isolated stderr from `uv python list --managed-python --output-format json` and `python3 --version` / `python --version` in `scripts/setup-python.{sh,ps1}` (logging stderr at `detail` instead of merging `2>&1`) so non-fatal warnings never corrupt JSON parsing or summary rows. |

### New features

| # | Change |
|---|--------|
| 5 | Added runtime stable CPython minor/major detection in `scripts/setup-python.sh` (core Perl `JSON::PP`, zero `python3` bootstrap dependency, bash 3.2 compatible) and `scripts/setup-python.ps1` (`ConvertFrom-Json`), filtering `implementation == "cpython"`, `variant == "default"`, and 3-part numeric `^\d+\.\d+\.\d+$` versions (excluding prereleases like `3.16.0a2` and `+freethreaded`) and comparing `(major, minor)` tuples. |
| 6 | Added interactive minor/major upgrade menu via `read_menu_choice` / `Read-MenuChoice` (`@.claude/rules/interactive-menus.md`, verified identical by `scripts/check-menu-parity.pl`): `[u]pgrade` (installs latest `--default --upgrade`, verifies `python3`/`python` resolves to the new uv-managed shim before calling `uv python uninstall <old_default_minor>`, aborting uninstall if verification fails), `[i]nstall` (installs latest alongside + prompts lowercase `Set Python <minor> as default? [y/n]:`, running `uv python upgrade` when keeping old default), `[s]kip` (stays on current minor, patch-upgrades via `uv python upgrade`, asks again next run), and `[x]abort` (exits `2` via `_managed_abort` / `Invoke-ManagedAbort`). Fresh machines install the latest stable minor as default; `--force` / `AITOOLS_FORCE=1` and non-interactive runs install latest alongside as default without prompting; `--dry-run` / `-DryRun` / `AITOOLS_DRY_RUN=1` reports planned actions without prompting or mutating. |
| 7 | Added TDD test suites `tests/python/test-setup-python.{sh,ps1}` (68 checks on bash 5 & `/bin/bash` 3.2; native PowerShell twin on Windows) and `tests/uv/test-setup-uv.{sh,ps1}` (21 checks on bash 5 & `/bin/bash` 3.2; native PowerShell twin on Windows), registered across macOS, Linux, and Windows in `.github/workflows/check.yml`. |

### Documentation

| # | Change |
|---|--------|
| 8 | Created `reference/evaluations/python-uv-2026-12-12.md` with the 6-row Already-Installed Upgrade & Version-Transition Matrix verified empirically on `uv 0.13.15` (`689c-2-investigate-uv-python-rca`), updated `tools.python` and `tools.uv` in `registries/tool-registry.json` (`uv 0.13.15`, `python 3.15.3` macOS verified `2026-12-12`), closed Incident `#186` in `registries/incidents.json`, and added `setup-python` to `read_menu_choice`/`Read-MenuChoice` users in `reference/managed-file-deployment.md`. |

### Files created

| File | Purpose |
|------|---------|
| `reference/evaluations/python-uv-2026-12-12.md` | Formal `/tool-eval` provenance and 6-row upgrade/transition matrix for `uv`-managed Python |
| `tests/python/test-setup-python.sh` | Isolated-HOME macOS/Linux TDD & PTY menu test suite for `setup-python.sh` (bash 5 & 3.2) |
| `tests/python/test-setup-python.ps1` | Isolated-HOME Windows native PowerShell TDD & menu test suite for `setup-python.ps1` |
| `tests/uv/test-setup-uv.sh` | Isolated-HOME macOS/Linux P0 regression test suite for `setup-uv.sh` (bash 5 & 3.2) |
| `tests/uv/test-setup-uv.ps1` | Isolated-HOME Windows native PowerShell P0 regression test suite for `setup-uv.ps1` |

**Verified on:** macOS (`Darwin arm64`, `bash` 5.3.20 & `/bin/bash` 3.2.57, `pwsh`, `python3`, `perl`, isolated `HOME`): `tests/python/test-setup-python.sh` (68/68 PASS on Bash 5 & `/bin/bash` 3.2), `tests/uv/test-setup-uv.sh` (21/21 PASS on Bash 5 & `/bin/bash` 3.2), `scripts/check-menu-parity.pl` (`menus i,s,u,x; prompts i,s,u,x|n,y`), live canonicalized isolated-`HOME` `setup-python.sh --dry-run` (`OK|python|dry-run: would install 3.15`), isolated `build-deploy.sh` (`bash -n` & `pwsh` AST `ParseFile` OK on generated `deploy/setup-{python,uv}.{sh,ps1}`), `tests/os-guards/test-os-guards.sh`, `scripts/check-ci-suites.pl`, `scripts/check-script-compliance.sh`, `scripts/check-path-refs.py`, `scripts/check-pre-commit.sh --fix`, and `scripts/check-pre-push.sh`. Windows `.ps1` suites and Linux checks verified via GitHub Actions CI.

---

## v0.101.0 -- Adopt Homebrew (`brew`) as Managed macOS Tool (Step 0b) (2026-12-12)

Not tagged. Adopts Homebrew (`brew`) as a first-class managed CLI tool in `aitools` via `/tool-adopt` (skipping `/tool-eval` per explicit commander decision, 2026-12-12) from branch `feature/689c-3-tool-adopt-brew` (mission `689c-3-tool-adopt-brew`, Antigravity session `85163e9d`). Scoped to macOS only (`supported`, `brew update` only when already installed — never global `brew upgrade`), reporting `n/a (windows)` / `n/a (linux)` on Windows and Linux, and wired into `aitools-install.sh/.ps1` as Step 0b immediately after Step 0 prerequisites and before Step 1 (`gh cli`) and all brew-dependent tools.

### New features

| # | Change |
|---|--------|
| 1 | Added `scripts/setup-brew.sh` (POSIX-guarded, bash 3.2 compatible) and `scripts/setup-brew.ps1` (Windows-guarded). On macOS: discovers `brew` on `PATH` or at standard prefixes (`/opt/homebrew/bin/brew`, `/usr/local/bin/brew`) via `brew shellenv`; runs `brew update` only when installed (emits `WARN` + `OK` if `brew update` fails since the existing install still works); installs via the official `https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh` (verified from `https://docs.brew.sh/Installation` on 2026-12-12, passing `NONINTERACTIVE=1` in non-interactive/`--force` runs) when missing; supports `--dry-run` / `AITOOLS_DRY_RUN=1`; verifies `brew --version`. On Linux and Windows: emits `OK brew n/a (linux)` / `OK brew n/a (windows)` and changes nothing. |
| 2 | Wired `setup-brew.sh/.ps1` as Step 0b (`Step 0b: Homebrew`) in `scripts/aitools-install.sh` and `scripts/aitools-install.ps1` before Step 1 (`gh cli`), registered `setup-brew` -> `brew` in `install_tool` / `Get-InstallTool`, re-evaluated `brew shellenv` in `aitools-install.sh` immediately after Step 0b so newly installed Homebrew is visible to downstream steps, and added copy blocks for `deploy/setup-brew.sh` and `deploy/setup-brew.ps1` in `scripts/build-deploy.sh`. |
| 3 | Added TDD test suites `tests/brew/test-setup-brew.sh` (49 checks covering existing `brew update`, failed `brew update` WARN+OK, off-PATH `shellenv` discovery, stderr-safe `shellenv` eval + fallback, stderr-safe `brew --version` parsing, fresh install with `NONINTERACTIVE=1`, curl/install/PATH failure paths, `--dry-run` / `AITOOLS_DRY_RUN=1`, Linux `n/a`, and installer/build wiring) and `tests/brew/test-setup-brew.ps1` (Windows `n/a`, `-DryRun` / `AITOOLS_DRY_RUN=1`, wiring, no-BOM check), registered across macOS (bash 5 + `/bin/bash` 3.2), Linux, and Windows in `.github/workflows/check.yml`. |

### Improvements

| # | Change |
|---|--------|
| 4 | Registered `tools.brew` in `registries/tool-registry.json` via `/tool-registry` (macOS `supported` v7.0.21 verified 2026-12-12; Windows/Linux `n/a`; commander skip-eval override recorded), added `'brew'` to `TOOL_CMDS` / `$toolCmds` in `scripts/check-post-push.sh` and `scripts/check-post-push.ps1`, added `Homebrew \| brew (macOS only)` to `shared/claude-shared.md` Managed CLI Tools, and added `brew` to the summary tool name table in `reference/script-standards-detail.md`. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/setup-brew.sh` | macOS Homebrew install / `brew update` setup script (`n/a (linux)` on Linux) |
| `scripts/setup-brew.ps1` | Windows companion script (`n/a (windows)`) |
| `tests/brew/test-setup-brew.sh` | Isolated-HOME macOS/Linux unit & wiring test suite (bash 5 & 3.2) |
| `tests/brew/test-setup-brew.ps1` | Isolated-HOME Windows PowerShell test suite |

**Verified on:** macOS (`Darwin arm64`, `bash` 5.3.20 & `/bin/bash` 3.2.57, `pwsh`, `python3`, `perl`, isolated `HOME`): `tests/brew/test-setup-brew.sh` (49/49 PASS on Bash 5 & `/bin/bash` 3.2), isolated-`HOME` live smoke tests of `scripts/setup-brew.sh` (`--dry-run` & live `brew update` against Homebrew 7.0.21) and `scripts/build-deploy.sh` (generated `deploy/setup-brew.sh` + `deploy/setup-brew.ps1`, `bash -n` & `pwsh` AST `ParseFile` OK), `tests/os-guards/test-os-guards.sh` (86/86 PASS), `scripts/check-ci-suites.pl` (89/89 suites in CI), `scripts/check-script-compliance.sh` (14 PASS, 0 FAIL), `scripts/check-path-refs.py` (0 dead refs), `scripts/check-pre-commit.sh` (0 FAIL), and `scripts/check-pre-push.sh` (0 FAIL). Windows `.ps1` suite and Linux checks verified via GitHub Actions CI.

---

## v0.100.0 -- JSON `local-only` `[o]verwrite` & Read-Only Internal Manifest Deployment (Resolves Incident `#185`) (2026-12-11)

Not tagged. Implements commander-ratified **Option C** (`RFI 1d6c-26`, `RFI 1d6c-27`, `RFI 1d6c-28`) from branch `fix/1d6c-43-json-merge-local-only` (mission `1d6c-43-fix-json-merge-local-only`, Antigravity session `83f8be3d`). Eliminates the permanent `[a/s/x]` skip-loop trap on `local-only` JSON review keys across Bash and PowerShell and deploys internal repo-owned schema manifests (`hooks/hooks-manifest.json` and `antigravity/plugin.json`) with `MANAGED_NO_REVIEW=true` / `-NoReview` (whole-file overwrite with backup, zero interactive prompts), while preserving safe EOF (`s`), safe non-interactive (`keep`), and SD-2 interactive review/adopt on hook code files and `rules/aitools-bootstrap.md`.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | Resolves Incident #185: enabled `[o]verwrite` on `kind="local-only"` JSON fields in `review_json_fields` / `Review-JsonFields`, `prompt_json_field_review` / `Prompt-JsonFieldReview`, and embedded `review.js` (`scripts/aitools-lib.sh`, `scripts/aitools-lib.ps1`). Interactive prompts now offer `[o/a/s/x]` (with an adopt target) or `[o/s/x]` (without one), displaying `[o]verwrite : remove from local (not in source)` and `>> removed from local` and deleting the key via `delPath(newLocal, f.path)`. Safe non-destructive EOF default `s` (skip) and safe non-interactive `keep` (without `--force`) are preserved, while explicit `--force` / `-Force` / `AITOOLS_FORCE=1` removes `local-only` keys (logged at `info`, zero warnings) so `LOCAL` strictly converges to `SOURCE`. |
| 2 | High | Deployed internal repo-owned schema manifests (`hooks/hooks-manifest.json` and `antigravity/plugin.json` in `scripts/deploy-harness.sh/.ps1`; `plugin.json` in `scripts/setup-user-antigravity.sh/.ps1`) with `MANAGED_NO_REVIEW=true` / `-NoReview` (whole-file overwrite with backup, zero interactive prompts, zero warnings), eliminating multi-prompt upgrade friction and stale-key retention on `v1.0 -> v2.0` manifest upgrades while keeping SD-2 interactive diff review and adopt on hook code files and `rules/aitools-bootstrap.md`. |

### Improvements

| # | Change |
|---|--------|
| 3 | Added TDD and PTY regression coverage across Bash and PowerShell: `local-only` `[o]` removal (top-level and nested keys), `[o/s/x]` without an adopt target, safe EOF `s`, non-interactive `keep`, and explicit `--force` removal in `tests/managed-files/test-managed-files.{sh,ps1}`, `tests/menus/test-menu-choice.{sh,ps1}`, and `tests/logging/test-logging.{sh,ps1}`; PTY `hooks-manifest.json` `v1.0 -> v2.0` (removed `"deploy"` key) and `plugin.json` read-only upgrade regression tests in `tests/deploy-harness/test-deploy-harness.{sh,ps1}` and `tests/antigravity/test-antigravity-plugin.{sh,ps1}`. |

### Documentation

| # | Change |
|---|--------|
| 4 | Synced lockstep rules, Cursor mirrors, and references for Option C (`[o]verwrite` on `local-only` JSON fields, `--force` vs non-interactive vs EOF semantics, and `MANAGED_NO_REVIEW=true` / `-NoReview` on internal schema manifests): `.claude/rules/{interactive-menus,agentic-standards,managed-file-deployment,hook-lifecycle}.md`, `.cursor/rules/{interactive-menus,agentic-standards,managed-file-deployment}.mdc`, and `reference/{managed-file-deployment,artifact-manifests,harness}.md`. Filed and closed Incident `#185` via `/incident`. |

**Verified on:** macOS (`Darwin arm64`, `bash` 5.3.15 & `/bin/bash` 3.2.57, `pwsh`, `node`, `python3`, `perl`, isolated `HOME`): `tests/managed-files/test-managed-files.sh` (95/95 PASS on Bash 5 & `/bin/bash` 3.2, incl. byte-identical embedded `review.js` check), `tests/menus/test-menu-choice.sh` (91/91 PASS on Bash 5 & `/bin/bash` 3.2), `tests/deploy-harness/test-deploy-harness.sh` (117/117 PASS on Bash 5 & `/bin/bash` 3.2, incl. PTY `v1.0 -> v2.0` `hooks-manifest.json` & `plugin.json` regression tests), `tests/antigravity/test-antigravity-plugin.sh` (57/57 PASS on Bash 5 & `/bin/bash` 3.2), `tests/deploy-harness-mdm/test-deploy-harness-mdm.sh` (62/62 PASS), `tests/check-post-push/test-menu-parity.sh` (22/22 PASS), `tests/logging/test-logging.sh` (144/144 PASS), `tests/os-guards/test-os-guards.sh` (84/84 PASS), `scripts/check-menu-parity.pl` (PASS: `menus a,m,o,s,x; prompts ?|a,m,o,s,x|n,r,y|o,s,x`), `scripts/check-hook-parity.py` (PASS, 23 hook entries), `scripts/check-script-compliance.sh` (14 PASS, 0 FAIL), `scripts/check-path-refs.py` (0 dead refs), `scripts/check-ci-suites.pl` (87/87 suites in CI), `.ps1` byte + `pwsh` AST `ParseFile` audit across all 8 modified `.ps1` files (0 UTF-8 BOM, pure CRLF, 0 parse errors), and staged `scripts/check-pre-commit.sh` (0 FAIL). Windows `.ps1` suites and Linux checks run on GitHub Actions CI.

---

## v0.99.0 -- Harness-Agnostic Hooks Wave 4 Task 16 (legacy `.sh` retirement, `tests/hooks/` migration, polish, Incident `#71`/`#178` closures & Wave 4 docs rollup) (2026-12-11)

Not tagged. Final Wave 4 implementation and rollup (`plans/harness-agnostic-hooks/implementation-plan.md` v1.2 Task 16 + Wave 4 PR `#228`–`#232` reviewer polish) from branch `feature/1d6c-41-w4-retire-legacy-hooks` (mission `1d6c-41-w4-retire-legacy-hooks`, Antigravity session `83f8be3d`). Retires all 20 legacy `shared/hooks/*.sh` scripts plus `shared/hooks/intelligence-stop.py` (keeping `shared/hooks/legacy/workflow-delegation-guard.sh`), migrates `tests/hooks/` bash suites onto `shared/hooks/dispatch.py` across all 3 OSes, hardens `dispatch.py` UTF-8 stdio and Tier-1/Tier-2 adapters, retires `check-pre-commit` Step 13, closes verified Incidents `#71` and `#178` via `/incident`, and consolidates the Wave 4 docs/rules/registries PRs (`#228`–`#231`, including PR `#231` closures `#33`, `#70`, and `#132`).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | Hardened `shared/hooks/dispatch.py` with `_ensure_utf8_stream()` to reconfigure non-UTF-8 stdout/stderr streams (e.g. Windows `cp1252`) to UTF-8 with `errors="replace"` so Unicode JSON output (such as `—` em-dash) never fails on Windows; added unit and em-dash E2E tests in `tests/hooks/test-ait-hooks-core.py`. |
| 2 | Medium | Fixed `scripts/aitools` and `scripts/aitools.ps1` `~/.claude/settings.json` hook installation detection to match `dispatch.py` or `session-archive.sh` (`dispatch\.py\|session-archive\.sh`), preventing false missing-hook warnings after manifest v2.0 cutover. |
| 3 | Medium | Fixed Tier-2 adapter edge cases: guarded `raw_timeout` against Python `bool` (`not isinstance(raw_timeout, bool)`) in `shared/hooks/ait_hooks/adapters/{codex,gemini_cli,grok_tui}.py`, and gated `_UNIFIED_PLUS_RE` in `codex.py` `extract_apply_patch_file_path()` on `"*** Begin Patch"` absence so unified-diff `+++ ...` hunk lines inside `*** Begin Patch` bodies are not misparsed as file paths; added regression tests in `tests/hooks/test-ait-hooks-tier2.py`. |
| 4 | Medium | Added `"run_terminal_command"` to `_SHELL_TOOLS` in `shared/hooks/ait_hooks/adapters/claude_code.py` with unit coverage in `tests/hooks/test-ait-hooks-adapters.py`. |
| 5 | Medium | Resolves Incident #71: verified `shared/hooks/ait_hooks/runtime.py` `resolve_session_dir()` non-git `cwd` fallback (landed in PR `#232`, `001fa0d1`/`de6892c5`, `v0.98.0`) alongside deletion of all 20 legacy `shared/hooks/*.sh` scripts requiring `git rev-parse --show-toplevel`, and closed Incident `#71` via `/incident`. |
| 6 | High | Resolves Incident #178: verified fail-safe logging across `scripts/aitools` & `scripts/aitools.ps1` (commit `83570b39`), `shared/hooks/ait_hooks/runtime.py` `log_hook()` and `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py` (PRs `#225`–`#227`), and `reference/logging.md` section 5 (PR `#229`), deleted legacy `shared/hooks/standing-order-guard.sh` and `shared/hooks/tool-ops-session-audit.sh`, and closed Incident `#178` via `/incident`. |

### Improvements

| # | Change |
|---|--------|
| 7 | Retired all 20 legacy `shared/hooks/*.sh` scripts (`block-claude-code-guide.sh`, `block-explore-agent.sh`, `command-channel-stop.sh`, `compaction-handoff.sh`, `dashboard-serve.sh`, `delegation-duty-guard.sh`, `failure-mode-identity-stop.sh`, `failure-mode-verify-stop.sh`, `glossary-skill-guard.sh`, `harness-db-sessionend.sh`, `harness-db-sessionstart.sh`, `harvest-session.sh`, `intelligence-stop.sh`, `scratch-init.sh`, `session-archive.sh`, `session-catchup.sh`, `sh-file-fixup.sh`, `standing-order-guard.sh`, `subagent-skills-list.sh`, `tool-ops-session-audit.sh`) and legacy `shared/hooks/intelligence-stop.py` (Task 16), preserving `shared/hooks/legacy/workflow-delegation-guard.sh`. |
| 8 | Migrated the cross-platform bash hook test suites (`tests/hooks/hook-test-lib.sh`, `run-hook-tests.sh`, `test-compaction-handoff.sh`, `test-delegation-duty-guard.sh`, `test-glossary-skill-guard.sh`, `test-grok-session-events.sh`, `test-hooks-smoke.sh`, `test-sessionstart-harness-db.sh`, `test-sh-file-fixup.sh`, `test-subagent-skills-list.sh`, `test-workflow-delegation-guard.sh`) and `tests/check-script-compliance/test-step7-grepq.sh` to drive `shared/hooks/dispatch.py` end-to-end across macOS, Linux, and Windows. |
| 9 | Added an isolated-`HOME` live-registry regression test in `tests/hooks/test-ait-hooks-lifecycle.py` staging the repo's `/tool-ops` verification cases and `shared/hooks/` tree into a temporary `HOME` and asserting `test_pass > 0`, `test_fail == 0`, and `drift_count == 0` on every PR. |
| 10 | Retired `scripts/check-pre-commit.sh` and `scripts/check-pre-commit.ps1` Step 13 (`Deploy template sync`) to unconditional `SKIP` (`retired: all setup-user-* scripts are pure extract in build-deploy.sh`, matching retired Steps 3 and 10 with 100% `.sh`/`.ps1` parity) and synced `.claude/rules/deploy-paths.md`, `.cursor/rules/deploy-paths.mdc`, and `reference/pre-commit-checklist.md`. |

### Documentation

| # | Change |
|---|--------|
| 11 | Wave 4 docs, rules, and registries alignment rollup merged on `main`: PR `#228` (`docs/1d6c-39-w4-3a-frameworks-harvest-refs`, `fade8b00`: framework, harvesting, user-repo, and incident docs for Python v2.0 hooks & Antigravity), PR `#229` (`docs/1d6c-38-w4-2b-hooks-xplat-refs`, `c410acf4`: cross-platform, logging, hook rules, scratch, delegation & roadmap aligned with v2.0 Python hooks), PR `#230` (`docs/1d6c-37-w4-2a-deploy-config-refs`, `336f0d88`: deployment, config, and manifest docs + lockstep rules for Antigravity and hooks v2.0), and PR `#231` (`docs/1d6c-40-w4-3b-checklists-closures`, `2b4b6a84`: checklists, standards, tool-ops refs, and governed registry updates closing Incidents `#33`, `#70`, and `#132`). |
| 12 | Landed Wave 4 reviewer doc/rule/skill polish: synced `.claude/rules/governed-data-access.md` with Step 16's shipped scan scope (`shared/rules/` & `shared/antigravity/rules/`), bumped `reference/harness.md` to `v1.2` and updated `.claude/rules/aitools-workspace.md` (`session-start-init`, `shared/hooks/` `tree` + `.aitools-hooks-manifest`, all 5 `bin/` CLIs), removed all 3 stale `.claude/hooks/` allowlist entries from `scripts/check-path-refs-allow.txt` (and reworded `reference/managed-file-deployment.md`), removed 10-char scratch-cap drift and legacy `.sh` hook names across `shared/skills/delegate/references/{antigravity,claude-code,grok-build,aitools-repo,prompt-skeleton}.md`, `shared/skills/harvest/SKILL.md`, and `shared/skills/tool-ops/tests/expected-behaviors.md`, and updated `ROADMAP.md` In Progress to reflect Wave 4 completion pending live real-`HOME` Antigravity/Cursor canaries and observe-to-enforce graduation. |

**Verified on:** macOS (`Darwin arm64`, `python3`, `pwsh`, `bash` 5.3.15 & `/bin/bash` 3.2.57, `perl`, isolated `HOME` & `TMPDIR`): all 6 Python hook suites (`test-ait-hooks-core.py` 21/21, `test-ait-hooks-adapters.py` 15/15, `test-ait-hooks-guards.py` 27/27, `test-ait-hooks-lifecycle.py` 37/37 incl. live `/tool-ops` regression, `test-ait-hooks-tier2.py` 21/21, `test-register-hooks.py` 22/22 — 143/143 OK), `tests/hooks/run-hook-tests.sh` (all 8 suites incl. `test-workflow-delegation-guard.sh`, 664/664 PASS on Bash 5 & `/bin/bash` 3.2), `tests/hooks/test-delegation-duty-guard.sh` (81/81 PASS on Bash 5 & `/bin/bash` 3.2), `tests/os-guards/test-os-guards.sh` (84/84 PASS), `tests/deploy-harness/test-deploy-harness.sh` (113/113 PASS), `tests/deploy-harness-mdm/test-deploy-harness-mdm.sh` (62/62 PASS), `tests/hookin/test-hookin.sh` (31/31 PASS), `tests/skills/test-skill-size.sh` (23/23 PASS), `tests/check-pre-commit/test-pre-commit-steps3-10.sh` (50/50 PASS), `tests/check-script-compliance/test-step7-grepq.sh` (59/59 PASS), `scripts/check-hook-parity.py` (23 hook entries PASS), `scripts/check-script-compliance.sh` (14 PASS, 0 FAIL), `scripts/check-path-refs.py` (0 dead refs), `scripts/check-ci-suites.pl` (87/87 suites in CI), `python3 -m py_compile` (45 files OK), `.ps1` byte + `pwsh` AST `ParseFile` audit on `scripts/check-pre-commit.ps1` and `scripts/aitools.ps1` (0 UTF-8 BOM, pure CRLF, 0 parse errors), and staged `scripts/check-pre-commit.sh` (0 FAIL).

---

## v0.98.0 -- Harness-Agnostic Hooks Wave 4 Task 15 (Tier-2 adapters) & targeted code hardening (2026-12-11)

Not tagged. Wave 4 Task 15 (`plans/harness-agnostic-hooks/implementation-plan.md` v1.2) plus targeted Wave 4 code hardening from branch `feature/1d6c-36-w4-tier2-and-code` (mission `1d6c-36-w4-tier2-and-code`, Antigravity session `83f8be3d`). Adds opt-in Tier-2 adapters (`grok-tui`, `codex`, `gemini-cli`) wired across macOS/Linux/Windows CI, aligns `runtime.py` Windows `USERPROFILE > HOME` precedence and closes the Incident `#71` non-git telemetry gap in `runtime.py`, cleans up stale `.claude/hooks` from `build-package.sh`, extends `check-pre-commit.{sh,ps1}` Step 16 to `shared/rules/` and `shared/antigravity/rules/`, and updates the Claude-only SQL comment in `scripts/harness-db.py` + `reference/harness-db-schema.sql`. Keeps the 20 legacy `shared/hooks/*.sh` scripts and `shared/hooks/intelligence-stop.py` intact for Wave 4 final cleanup.

### New features

| # | Change |
|---|--------|
| 1 | Added Tier-2 harness adapters (Task 15, Python 3.10+ stdlib only, strictly opt-in `tier: 2` — never auto-enabled by `--harnesses auto`) and registered them in `shared/hooks/ait_hooks/adapters/__init__.py`: `GrokTuiAdapter` (`grok_tui.py`, PR `#205` camelCase/snake_case ingress + `B-5` `subagentType` handling, multiplexed `PostToolUse` `matcher: ""` config for `~/.grok/hooks/aitools.json` plus `PreCompact`/`PostCompact` and `Workflow|Execute`), `CodexAdapter` (`codex.py`, `apply_patch` `.sh` path extraction, `Bash`/`spawn_agent`/`mcp__*`, `~/.codex/hooks.json` with `"description"`, top-level `"hooks"`, POSIX `"command"` + Windows `"commandWindows"`, and `SessionEnd` timeout clamped `<= 3` s), and `GeminiCliAdapter` (`gemini_cli.py`, `BeforeTool`/`AfterTool`/`BeforeAgent`/`AfterAgent`/`BeforeModel`/`AfterModel`/`SessionStart`/`SessionEnd`, millisecond timeout conversion `timeout_sec * 1000`, and strict Golden Rule of Silence single-line JSON egress). |
| 2 | Extended `scripts/register-hooks.py` for explicit Tier-2 registration (`--harnesses grok-tui,codex,gemini-cli`): honors `$CODEX_HOME` for Codex config path, preserves user `"description"` and handles `"commandWindows"` during read-then-merge, and emits `/hooks` (`codex`) and `/hooks-trust` (`grok-tui`) reminders in `summary["user_actions"]` on `added`/`updated`. |
| 3 | Added `tests/hooks/test-ait-hooks-tier2.py` (18 unit & integration tests covering all 3 Tier-2 adapters, zero foreign-key egress invariants, opt-in guard, `register-hooks.py` Tier-2 registration + `user_actions`, and end-to-end `dispatch.py` subprocess runs) and wired it into `.github/workflows/check.yml` across `macos`, `linux`, and `windows`. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | Medium | Fixed Incident `#71` (hook telemetry dropped outside a git repo) in `shared/hooks/ait_hooks/runtime.py`: added optional `RuntimeContext.cwd` and updated `resolve_session_dir()` to fall back from `ctx.project_root` to an existing `ctx.cwd` / `event.cwd` directory so `emit_telemetry()` writes `<cwd>/.scratch/session-<id>/events.jsonl` outside git repos while returning `None` when `cwd` is empty or missing; added TDD unit coverage in `tests/hooks/test-ait-hooks-core.py`. |
| 5 | Medium | Aligned `shared/hooks/ait_hooks/runtime.py` home resolution with `scripts/register-hooks.py` and `Path.home()` by adding `resolve_home()` preferring `USERPROFILE > HOME` on Windows and `HOME > USERPROFILE` on POSIX (avoiding Windows Git Bash `HOME` mismatch); added TDD unit coverage in `tests/hooks/test-ait-hooks-core.py`. |

### Improvements

| # | Change |
|---|--------|
| 6 | Removed stale `.claude/hooks` entry from `PAYLOAD_PATHS` in `scripts/build-package.sh`. |
| 7 | Extended `scripts/check-pre-commit.sh` and `scripts/check-pre-commit.ps1` Step 16 (capability bypass audit for direct governed JSON paths) with 100% `.sh`/`.ps1` parity to also scan `shared/rules/*.md` and `shared/antigravity/rules/*.md` alongside `.claude/rules/*.md`, `.cursor/rules/*.mdc`, and `CLAUDE.md`. |
| 8 | Updated the Tier 1 Session DB comment in `scripts/harness-db.py` (comment-only, zero schema DDL changes) to reflect multi-harness sessions (Claude Code, Cursor/Grok Build, Antigravity) and regenerated `reference/harness-db-schema.sql` via `python3 scripts/harness-db.py schema --output reference/harness-db-schema.sql`. |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/ait_hooks/adapters/grok_tui.py` | Tier-2 Grok TUI ingress/egress/config adapter (`~/.grok/hooks/aitools.json`, multiplexed `PostToolUse` `matcher: ""`) |
| `shared/hooks/ait_hooks/adapters/codex.py` | Tier-2 OpenAI Codex CLI ingress/egress/config adapter (`apply_patch` `.sh` extractor, `commandWindows`, `SessionEnd` `<= 3` s) |
| `shared/hooks/ait_hooks/adapters/gemini_cli.py` | Tier-2 Gemini CLI ingress/egress/config adapter (millisecond timeouts, Golden Rule of Silence single-line JSON egress) |
| `tests/hooks/test-ait-hooks-tier2.py` | Cross-platform Python `unittest` suite for Tier-2 adapters, `register-hooks.py` Tier-2 opt-in & trust reminders, and E2E dispatch (18 tests) |

**Verified on:** macOS (`Darwin arm64`, `python3`, `pwsh`, `bash` 5 & `/bin/bash` 3.2, `perl`): `test-ait-hooks-core.py` (20/20 OK), `test-ait-hooks-adapters.py` (15/15 OK), `test-ait-hooks-tier2.py` (18/18 OK), `test-ait-hooks-guards.py` (27/27 OK), `test-ait-hooks-lifecycle.py` (36/36 OK), `test-register-hooks.py` (22/22 OK), `tests/harness-db/test-schema.py` (12/12 OK), `tests/harness-db/test-delegation-score.py` (14/14 OK), `tests/build-package/test-cli.sh` (PASS), `tests/check-pre-commit/test-pre-commit-steps3-10.sh` (PASS), `tests/os-guards/test-os-guards.sh` (PASS), `tests/hooks/test-workflow-delegation-guard.sh` (PASS), `tests/hooks/run-hook-tests.sh` (PASS, `test-hooks-smoke` 58 passed), `check-hook-parity.py` (PASS, 23 hook entries), `check-script-compliance.sh` (14 PASS, 0 FAIL), `check-path-refs.py` (0 dead refs), `check-ci-suites.pl` (All 87 test suites in CI), `python3 -m py_compile` (OK), `bash -n` & `/bin/bash -n` (OK), `.ps1` byte/AST audit on `scripts/check-pre-commit.ps1` (0 UTF-8 BOM, pure CRLF, `pwsh` AST `ParseFile` 0 errors), and `check-pre-commit.sh` (0 WARN, 0 FAIL).

---

## v0.97.0 -- Harness-Agnostic Hooks Wave 3: manifest v2.0, cross-platform register-hooks.py, unified aitools-lib setup-user-hooks & zero build-deploy.sh hook duplication (2026-12-11)

Not tagged. Wave 3 (Tasks 12 & 13 of `plans/harness-agnostic-hooks/implementation-plan.md` v1.2) from branch `feature/1d6c-35-w3-hooks-w3` (mission `1d6c-35-w3-hooks-w3`, Antigravity session `83f8be3d`). Keeps the 20 legacy `shared/hooks/*.sh` scripts and `shared/hooks/intelligence-stop.py` intact for Wave 4 Task 16 strangler-fig parity while relocating `workflow-delegation-guard.sh` to `shared/hooks/legacy/` and cutting hook registration + MDM builds over to manifest v2.0.

### New features

| # | Change |
|---|--------|
| 1 | Upgraded `shared/hooks/hooks-manifest.json` from `schemaVersion` `"1.0"` to `"2.0"` (`HAK-8`): registers all 16 migrated Python hook modules + `legacy/workflow-delegation-guard.sh` (`runner: "subprocess"`, `Workflow|Execute` matcher), maps capabilities across Tier-1 (`claude-code`, `antigravity`, `cursor`) and Tier-2 (`grok-tui`, `codex`, `gemini-cli`) harnesses, preserves Claude Code enforcement modes while setting every newly onboarded harness's `PreToolUse` checks to `"observe"` (`hook-rollout.md`), keeps `subagent-skills-list` strictly child-scoped (with `antigravity_enabled: false` on `pre_model` until Task 14 canary), gates Claude Code `PostToolUse` strictly to `Write|Edit`, and declares authoritative `retired[]` (`Q-HAK-1`) and `migrated_legacy[]` cleanup lists. |
| 2 | Added cross-platform `scripts/register-hooks.py` (Python 3.10+ stdlib only, no OS guard, deployed to `~/.aitools/bin/register-hooks.py` via `scripts/deploy-harness.{sh,ps1}`): validates absolute non-shim Python 3.10+ (explicitly rejecting `WindowsApps`, `System32`, and `Sysnative` shims per Superpowers hardening), auto-detects Tier-1 harnesses without ever creating `~/.gemini/config`, writes Antigravity hooks exclusively to global `~/.gemini/config/hooks.json` (`RFI 1d6c-19`, never touching `config.json`, `mcp_config.json`, or plugin-root `hooks.json`), performs read-then-merge with `<file>.bak.<UTC>` backup (prune > 20) and post-write JSON validation, migrates retired/migrated files out of `~/.claude/hooks/` while preserving user-created hooks, writes `~/.aitools/hooks/.deployed-harnesses.json` for `dedup.py`, and emits a structured JSON summary. |

### Improvements

| # | Change |
|---|--------|
| 3 | Refactored unified `scripts/setup-user-hooks.{sh,ps1}` onto `aitools-lib.{sh,ps1}` (`Q-HAK-2`): reuses PR `#213` Antigravity helpers (`antigravity_config_dir`/`antigravity_is_installed` and PowerShell twins), enforces deterministic deployment order by failing exit `1` via `write_error`/`Write-AitError` (`"deploy-harness must run before setup-user-hooks"`) without touching any config file when `~/.aitools/hooks/`, `hooks-manifest.json`, or `~/.aitools/bin/register-hooks.py` is absent (`Q-HAK-4`), resolves real absolute non-shim Python 3.10+, delegates registration to `~/.aitools/bin/register-hooks.py` (removing `setup-user-hooks.sh`'s `node` dependency), and preserves interactive reverse discovery with verified bash/PS1 menu parity. |
| 4 | Removed the last duplicated setup template in `scripts/build-deploy.sh` (Sections 15–16 heredoc/here-string hook embedding and `_REGS`/`_PS_REGS` injection), replacing them with pure extract (`BEGIN/END hooks body` + `BEGIN/END exit`, shrinking the `setup-user-hooks.ps1` wrapper body to `15,362` bytes above inlined `aitools-lib.ps1`) and updating preflight to validate manifest v2.0 modules, `dispatch.py`, and `register-hooks.py` with zero literal hook filenames. |
| 5 | Upgraded `scripts/check-hook-parity.py` for manifest v2.0 (validating schema, module/script existence, `dispatch.py`, manifest-driven `register-hooks.py` & `setup-user-hooks.{sh,ps1}`, and zero literal hook IDs/filenames in `build-deploy.sh`), upgraded `scripts/check-post-push.{sh,ps1}` Steps 5, 17, and 17b (multi-harness schema validation driven by `.deployed-harnesses.json`, native PowerShell in `.ps1`), added `setup-user-hooks.{sh,ps1}` to `scripts/check-pre-push.{sh,ps1}` Step 7 dry-run smoke checks, and wired `tests/hooks/test-register-hooks.py` (22 tests) across `macos`, `linux`, and `windows` in `.github/workflows/check.yml`. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 6 | Medium | Fixed BSD `grep -E` character-class bug at `scripts/check-pre-push.sh:70` (`[\s]*` -> `[[:space:]]*`) so Step 3 secret scanning works accurately on macOS BSD grep as well as GNU grep. |
| 7 | Low | Relocated `shared/hooks/workflow-delegation-guard.sh` -> `shared/hooks/legacy/workflow-delegation-guard.sh` and updated its path in `tests/hooks/test-workflow-delegation-guard.sh`, `reference/framework-hook-rollout.md`, and `reference/tool-ops-claude-code.md` (zero dead path references). |

### Files created

| File | Purpose |
|------|---------|
| `scripts/register-hooks.py` | Cross-platform Python 3.10+ stdlib multi-harness hook registration, backup, validation, and legacy `~/.claude/hooks/` migration engine |
| `tests/hooks/test-register-hooks.py` | Cross-platform Python `unittest` suite covering manifest v2.0 invariants, `register-hooks.py` (incl. Review Focus #2/#3/#6), `check-hook-parity.py`, and `setup-user-hooks.{sh,ps1}` fail-fast & end-to-end runs (22 tests) |

**Verified on:** macOS (`Darwin arm64`, `python3`, `pwsh`, `bash` 5 & `/bin/bash` 3.2, `perl`): `test-register-hooks.py` (22/22 OK), `test-ait-hooks-core.py` (18/18 OK), `test-ait-hooks-adapters.py` (15/15 OK), `test-ait-hooks-guards.py` (27/27 OK), `test-ait-hooks-lifecycle.py` (36/36 OK), `test-workflow-delegation-guard.sh` (113/113 PASS on Bash 5 & `/bin/bash` 3.2), `run-hook-tests.sh` (PASS), `check-hook-parity.py` (PASS, 23 hook entries), `test-deploy-harness.sh` (PASS), `test-deploy-harness-mdm.sh` (PASS), `test-build-deploy-backup.sh` (PASS), `test-hookin.sh` (PASS), `test-user-init.sh` (PASS), `test-pre-push-step7.sh` (PASS), `test-menu-parity.sh` (PASS), `test-os-guards.sh` (84/84 PASS), `check-script-compliance.sh` (14 PASS, 0 FAIL), `check-path-refs.py` (0 dead refs), `check-ci-suites.pl` (87/87 suites OK), `python3 -m py_compile` (OK), `.ps1` byte/AST audit on all 7 modified `.ps1` files (0 UTF-8 BOM, 0 bare LF/CR, `pwsh` AST `ParseFile` OK), `check-pre-commit.sh`, and `check-pre-push.sh` (incl. isolated Step 7 `build-deploy.sh` + dry-runs).

---

## v0.96.0 -- Harness-Agnostic Hooks Wave 2: all 16 migrated Python hook modules, shared libs, multi-harness archivers & CI-wired tests (2026-12-11)

Not tagged. Wave 3 Hooks Wave 2 (Tasks 8–11 of `plans/harness-agnostic-hooks/implementation-plan.md` v1.2) from branch `feature/1d6c-34-w3-hooks-w2` (mission `1d6c-34-w3-hooks-w2`, Antigravity session `83f8be3d`). Implements all 16 canonical Python 3.10+ stdlib hook modules, shared delegation/transcript libraries, and Antigravity/Cursor transcript archivers while leaving legacy `shared/hooks/*.sh` (including `workflow-delegation-guard.sh`) and `shared/hooks/hooks-manifest.json` v1 untouched for strangler-fig parity until Wave 3.

### New features

| # | Change |
|---|--------|
| 1 | Added universal `PreToolUse` and `PostToolUse` Python hook modules (Task 8): `shared/hooks/ait_hooks/hooks/standing_order_guard.py` (all 13 checks, Incident `#51` `grep`/`find` allow guarantee, Incident `#82` single-line read-only `sed -n` exemption, `event.command`-only scanning fixing raw-stdin false positives, harness-aware tool names, and per-check/hook observe rollout modes), `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py` (`/glossary` advisory context + `gsg` telemetry), and `shared/hooks/ait_hooks/hooks/sh_file_fixup.py` (pure-Python CRLF strip, POSIX `+x` chmod, git index `--chmod=+x` with shell-quoted remediation, and native Windows backslash/relative path handling). |
| 2 | Added consolidated `SessionStart` hooks and dedicated 5-event compaction handoff (Task 9): `shared/hooks/ait_hooks/hooks/session_start_init.py` (consolidates `scratch-init` and `harness-db-sessionstart` so `harness-db.py init` + `session start` run once from `~/.aitools/bin/` only, writes `.scratch/.current-session` only for `claude-code`, counts stale scratch dirs, discovers latest handoff, and keeps the `#195` `compact` verification slot decoupled), `shared/hooks/ait_hooks/hooks/compaction_handoff.py` (`stop`, `pre_compact`, `post_compact`, `session_start(compact)`, and Grok `post_tool_use` built on `ait_hooks/state.py` preserving PR `#205` `B-1`/`B-3`/`B-5` security invariants and once-only `O_EXCL` delivery), `shared/hooks/ait_hooks/hooks/dashboard_serve.py` (installed `aitools dashboard --background --project-root <root>`), and `shared/hooks/ait_hooks/hooks/session_catchup.py` (installed `~/.aitools/bin/ait-harvest.py catchup --deadline 10` only, closing `#196`). |
| 3 | Added `SessionEnd` Python hook modules and multi-harness transcript archivers (Task 10): `shared/hooks/ait_hooks/hooks/session_archive.py` (detached background archive using `start_new_session=True` on POSIX and `DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP` on Windows), `shared/hooks/ait_hooks/hooks/harvest_session.py`, and `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` (PR `#205` child `SessionEnd` filter, `event.cwd` git-root `cwd=` resolution fixing O7 against `scripts/harness-db.py`, and lightweight Antigravity `Stop` `fully_idle=True` `process-events` checkpoint). Extended `scripts/ait-harvest.py` with symlink-safe `archive_antigravity_sessions()` wired into `catchup()` (skipping active files `< 30 min`) and `archive_cursor_session()` (`--harness cursor`) while preserving PR `#205` `_archive_subagents()` nested Grok archival and symlink guards. |
| 4 | Added delegation, child-scoped skills-list, blocked-subagent, `Stop`, and registry-driven Tool-Ops audit modules plus shared libraries (Task 11): `shared/hooks/ait_hooks/lib/delegation_scorer.py` (exact 8-element `/delegate` v2.0 scorer), `shared/hooks/ait_hooks/lib/transcript_parsers.py` (`ClaudeTranscriptParser` and `AntigravityTranscriptParser`), `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`, `shared/hooks/ait_hooks/hooks/subagent_skills_list.py` (strictly child-scoped across Claude `subagent_start`, Grok first child `post_tool_use` via `state.py` `O_EXCL`, and canary-gated Antigravity `session_start`/`pre_model(0)`, scanning project/user/harness/Grok plus `~/.gemini/` roots with 3-state plugin enablement, UTF-8 safety `B-4`, and `<= 9,000`-char description ladder), `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` (declarative `permissionDecision: "deny"`), `shared/hooks/ait_hooks/hooks/command_channel_stop.py`, `shared/hooks/ait_hooks/hooks/intelligence_stop.py`, and `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py` (deployed `/tool-ops` registry probes run from a fresh non-git temp CWD with project/dedup env vars stripped, logging JSONL to `~/.aitools/logs/tool-ops-audit.jsonl` per O4). |

### Improvements

| # | Change |
|---|--------|
| 5 | Wired `tests/hooks/test-ait-hooks-guards.py` (27 unit & E2E tests) and `tests/hooks/test-ait-hooks-lifecycle.py` (36 unit & E2E tests) into `.github/workflows/check.yml` across `macos`, `linux`, and `windows` CI jobs, and expanded `tests/harvest/test-ait-harvest.py` to 23 tests covering Antigravity and Cursor transcript archiving alongside existing Grok nested-subagent tests. |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/ait_hooks/hooks/__init__.py` | Lazy package marker for migrated canonical hook evaluators |
| `shared/hooks/ait_hooks/hooks/standing_order_guard.py` | Universal 13-check shell standing-order guard (Incident `#51`, `#82`, `event.command`-only) |
| `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py` | Advisory `/glossary` skill reminder guard (`src: "gsg"`) |
| `shared/hooks/ait_hooks/hooks/sh_file_fixup.py` | Pure-Python `.sh` CRLF strip, POSIX `+x`, and git index `--chmod=+x` fixup |
| `shared/hooks/ait_hooks/hooks/session_start_init.py` | Consolidated `SessionStart` scratch init, handoff discovery, single `harness-db.py` registration, and `#195` compact slot |
| `shared/hooks/ait_hooks/hooks/compaction_handoff.py` | Dedicated 5-event compaction handoff built on `ait_hooks/state.py` (PR `#205` `B-1`/`B-3`/`B-5` parity) |
| `shared/hooks/ait_hooks/hooks/dashboard_serve.py` | Installed-only `aitools dashboard --background` launcher |
| `shared/hooks/ait_hooks/hooks/session_catchup.py` | Installed-only `ait-harvest.py catchup --deadline 10` wrapper (`#196`) |
| `shared/hooks/ait_hooks/hooks/session_archive.py` | Detached installed-only `ait-harvest.py archive` wrapper (PR `#205` child skip) |
| `shared/hooks/ait_hooks/hooks/harvest_session.py` | Synchronous installed-only `ait-harvest.py harvest` wrapper (PR `#205` child skip) |
| `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` | `SessionEnd` DB teardown (`cwd=project_root`, O7) and Antigravity idle `Stop` checkpoint |
| `shared/hooks/ait_hooks/lib/__init__.py` | Shared hook library package marker |
| `shared/hooks/ait_hooks/lib/delegation_scorer.py` | Single-source 8-element `/delegate` v2.0 prompt scorer |
| `shared/hooks/ait_hooks/lib/transcript_parsers.py` | Pluggable Claude Code and Antigravity JSONL transcript tail parsers |
| `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` | Cross-harness subagent delegation-duty scorer (`src: "ddg"`) |
| `shared/hooks/ait_hooks/hooks/subagent_skills_list.py` | Child-scoped dynamic skills-list injector with `~/.gemini/` roots and `<= 9,000`-char ladder (`src: "ssl"`) |
| `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` | Declarative blocked subagent guard (`claude-code-guide`, `Explore`) |
| `shared/hooks/ait_hooks/hooks/command_channel_stop.py` | Cross-harness `Stop` commander-directive continuation hook (PR `#205` `stop_reason` filter) |
| `shared/hooks/ait_hooks/hooks/intelligence_stop.py` | Cross-harness `Stop` DB intelligence & transcript telemetry hook (PR `#205` `stop_reason` filter) |
| `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py` | Registry-driven `SessionEnd` clean-CWD probe audit (`~/.aitools/logs/tool-ops-audit.jsonl`, O4) |
| `tests/hooks/test-ait-hooks-guards.py` | Cross-platform Python `unittest` suite for PreToolUse/PostToolUse guards, delegation scorer, and blocked subagents (27 tests) |
| `tests/hooks/test-ait-hooks-lifecycle.py` | Cross-platform Python `unittest` suite for SessionStart, compaction handoff, SessionEnd, subagent skills-list, Stop hooks, and Tool-Ops audit (36 tests) |

**Verified on:** macOS (`Darwin arm64`, `python3`, `pwsh`, `bash`, `perl`): `test-ait-hooks-core.py` (18/18 OK), `test-ait-hooks-adapters.py` (15/15 OK), `test-ait-hooks-guards.py` (27/27 OK), `test-ait-hooks-lifecycle.py` (36/36 OK), `tests/harvest/test-ait-harvest.py` (23/23 OK), `python3 -m py_compile` (51 `.py` files OK), `check-hook-parity.py` (21 hooks OK), `check-path-refs.py` (0 dead refs), `check-ci-suites.pl` (87 suites OK), `test-workflow-delegation-guard.sh` (PASS), `test-os-guards.sh` (PASS), `test-deploy-harness.sh` (PASS), `test-deploy-harness-mdm.sh` (61/61 PASS), `test-hookin.sh` (31/31 PASS), `check-pre-commit.sh` (0 FAIL), and `check-pre-push.sh` (0 FAIL).

---

## v0.95.0 -- Harness-Agnostic Hooks Wave 1: Python core engine, Tier-1 adapters & cross-platform tests (2026-12-11)

Not tagged. Wave 3 Hooks Wave 1 (Tasks 3–7 of `plans/harness-agnostic-hooks/implementation-plan.md` v1.2) from branch `feature/1d6c-33-w3-hooks-w1` (mission `1d6c-33-w3-hooks-w1`, Antigravity session `83f8be3d`).

### New features

| # | Change |
|---|--------|
| 1 | Added Python 3.10+ stdlib-only canonical hook engine under `shared/hooks/ait_hooks/`: `ir.py` (11 `EventType` values including `subagent_start`/`pre_compact`/`post_compact`, 8 `Capability` values, frozen `CanonicalEvent` with PR `#205` compaction/subagent/stop fields, `HookVerdict`, and deterministic `merge_verdicts()` with `deny > ask > continue > allow` precedence and observe-mode downgrade), `runtime.py` (safe-by-default `resolve_installed_bin` checking `~/.aitools/bin/` only to close `#196`, corrupt-stdin-resilient `parse_raw_stdin`, session-ID-first `resolve_session_dir`, 5 MB × 5 UTC Z rotating `log_hook`, `emit_telemetry`, atomic single-drain `enqueue_pending_context`/`drain_pending_context`, and `resolve_hook_mode`), and `state.py` (unified PR `#205` `B-1`/`B-2` hardened `lstat`/`0700`/`O_EXCL`/UTF-8-LF temp state directory helper with 7-day non-symlink pruning and Windows-safe guards). |
| 2 | Added multiplexed event dispatcher (`shared/hooks/dispatch.py`, executable `0755`, `--help`, silent `BrokenPipeError` exit `0` per Superpowers `#1612`), manifest v2 hook selector & fault-isolated executor (`registry.py` supporting native Python modules, bounded `runner: "subprocess"` with strict `hooks_root` containment, `fail_mode: "open"|"closed"`, and central observe-mode enforcement), Cursor/Grok/Claude compat self-deduplication (`dedup.py` checking `CURSOR_PLUGIN_ROOT`/`CURSOR_VERSION`/`CURSOR_PROJECT_DIR`/`GROK_HOOK_EVENT` against `.deployed-harnesses.json`), and adapter base/registry (`adapters/{base,__init__}.py`). |
| 3 | Added Tier-1 harness adapters (`adapters/{claude_code,antigravity,cursor}.py`): `ClaudeCodeAdapter` (all capabilities + PR `#205` Grok compat keys & `B-3`/`B-5` invariants, `exit 2` and `permissionDecision: "deny"`, 10k `additionalContext` cap + stderr mirror, 1,500-char `PreCompact` plain stdout, `SessionStart(compact)` JSON, strict `PostToolUse` `Write|Edit` gating, `Workflow|Execute` preservation), `AntigravityAdapter` (camelCase protojson ingress incl. defensive flat + `Subagents[]` `invoke_subagent`, always-`exit 0` strict protojson egress, `.pending-context.jsonl` single-drain on `PreInvocation`, `invocationNum == 0` notice gate, `Stop` `continue` gated on `not continuation_active`, named-hook grouped-vs-flat config generation with Windows `cmd /c` quoting), and `CursorAdapter` (snake_case ingress incl. `beforeShellExecution`/`beforeReadFile`/`afterFileEdit`/`subagentStart`, valid-JSON-on-every-permission-hook egress, `postToolUse` pending-context drain, `stop` `followup_message`, `version: 1` flat config generation with Windows PowerShell `& "..."` invocation). |

### Improvements

| # | Change |
|---|--------|
| 4 | Wired `tests/hooks/test-ait-hooks-core.py` (18 unit tests) and `tests/hooks/test-ait-hooks-adapters.py` (15 unit tests including recursive strict negative-key egress assertions) into `.github/workflows/check.yml` across `macos`, `linux`, and `windows` CI jobs. |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/dispatch.py` | Executable multiplexed CLI hook dispatcher (`--harness`, `--event`, `--group`, `--hook`, `--hooks-root`, `--help`, `BrokenPipeError`-safe) |
| `shared/hooks/ait_hooks/__init__.py` | Canonical hook engine package marker (`SCHEMA_VERSION = "2.0"`) |
| `shared/hooks/ait_hooks/ir.py` | 11-event `CanonicalEvent`, `HookVerdict`, type aliases, and `merge_verdicts()` |
| `shared/hooks/ait_hooks/runtime.py` | Installed-only bin resolver (`#196`), corrupt-stdin parser, session-ID-first scratch resolver, rotating UTC logger, telemetry, and atomic pending-context queue |
| `shared/hooks/ait_hooks/state.py` | Hardened `lstat`/`0700`/`O_EXCL`/UTF-8-LF temp state-directory helper and non-symlink age pruner (PR `#205` `B-1`/`B-2`) |
| `shared/hooks/ait_hooks/dedup.py` | Cross-harness Cursor/Grok/Claude double-execution guard (`HAK-5`) |
| `shared/hooks/ait_hooks/registry.py` | Manifest v2 loader, hook selector, and fault-isolated native/subprocess hook executor |
| `shared/hooks/ait_hooks/adapters/__init__.py` | Harness adapter registry pre-registering Tier-1 adapters (`claude-code`, `antigravity`, `cursor`) |
| `shared/hooks/ait_hooks/adapters/base.py` | Abstract `HarnessAdapter` ingress/egress/config interface |
| `shared/hooks/ait_hooks/adapters/claude_code.py` | Tier-1 Claude Code adapter (`~/.claude/settings.json`) |
| `shared/hooks/ait_hooks/adapters/antigravity.py` | Tier-1 Antigravity strict camelCase protojson adapter (`~/.gemini/config/hooks.json`) |
| `shared/hooks/ait_hooks/adapters/cursor.py` | Tier-1 Cursor Agents Window & Cloud snake_case adapter (`~/.cursor/hooks.json`) |
| `tests/hooks/test-ait-hooks-core.py` | Cross-platform Python `unittest` suite for IR, runtime, hardened state, dedup, registry, and dispatcher (18 tests) |
| `tests/hooks/test-ait-hooks-adapters.py` | Cross-platform Python `unittest` suite for Tier-1 adapters with recursive negative-key egress checks (15 tests) |

**Verified on:** macOS (`Darwin arm64`, `python3` 3.14.10, `pwsh` 7.x, GNU `bash`, `perl`): `test-ait-hooks-core.py` (18/18 OK), `test-ait-hooks-adapters.py` (15/15 OK), `pwsh` AST `ParseInput` on space-containing Windows Cursor command (0 errors), `shared/hooks/dispatch.py --help` (exit 0, mode `100755`), `python3 -m py_compile` on all tracked Python files, `check-hook-parity.py`, `check-path-refs.py` (0 dead refs), `check-ci-suites.pl`, `test-os-guards.sh`, `test-deploy-harness.sh`, `test-deploy-harness-mdm.sh` (61/61 PASS), `test-hookin.sh` (31/31 PASS), `check-pre-commit.sh` (0 FAIL), and `check-pre-push.sh` (0 FAIL).

---

## v0.94.0 -- Antigravity plugin, context, rules & skills references, lockstep rules, and CLAUDE.md (2026-12-11)

Not tagged. Wave 4 Task 13 (`PR-W4-1`) from branch `docs/1d6c-32-w4-1-antigravity-plugin-refs` (mission `1d6c-32-w4-1-antigravity-plugin-refs`, Antigravity session `83f8be3d`). Updates the six core `reference/*.md` documents, three `.claude/rules/*.md` files + two lockstep `.cursor/rules/*.mdc` twins, and `CLAUDE.md` to reflect all shipped Wave 0–2 Antigravity and multi-harness capabilities (post-PR-#222 `origin/main` `3028d87f`).

### Documentation

| # | Change |
|---|--------|
| 1 | `reference/aitools.md` (`v1.1`): added Antigravity (`shared/antigravity/`, `~/.aitools/antigravity/`, `~/.gemini/config/plugins/aitools/`, `~/.gemini/config/mcp_config.json`, `scripts/setup-antigravity.*`, `scripts/setup-user-antigravity.*`) to the architecture diagram, scope table, and repo map; updated `shared/`-only rules/skills scope (R-8/S-7), added `scripts/sync-vendored-skills.sh` + `vendored-skills.json`, fixed `ENFOCEMENT` typo, and cross-referenced `reference/tool-ops-antigravity.md` and `reference/tool-ops-grok-build.md`. |
| 2 | `reference/harness.md` (`v1.1`): updated Components and Deployed harness (`~/.aitools`) for all 7 deployed directories (adding `antigravity/` from `shared/antigravity/`), co-fixed the missing `skills/.aitools-skills-manifest` row, added `setup-user-antigravity` + dynamic 3-state collision guard to skills fan-out consumers, noted PR #222 bootstrap plugin shipping with the live GREEN probe (Task 9 / RFI `1d6c-10`) pending real-`HOME` deploy, and added the 7-step Harness Onboarding Checklist adapted from Superpowers. |
| 3 | `reference/managed-context.md` (`v1.4`): documented Antigravity plugin rule delivery (`~/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md`, 1,957 B `<2 KB` `trigger: always_on`), Option (b) read-in-full hand-off to `~/.claude/CLAUDE.md` and rules, why `aitools` avoids user-global `~/.gemini/GEMINI.md` and `~/.gemini/config/AGENTS.md`, and the `~/.gemini/config/mcp_config.json` vs plugin MCP scope boundary (`setup-user-mcp` vs `setup-user-antigravity`). |
| 4 | `reference/rules.md` (`v1.8`): recorded R-9 (`shared/antigravity/` separation), the empirically verified 7/9 Antigravity global auto-load matrix (probe `1d6c-11`), the `<2 KB` `aitools-bootstrap.md` contract (`< 2,048` B post-write validated), multi-harness `paths:` frontmatter guidance across Claude Code, Cursor IDE, Grok Build, and Antigravity, and the `shared/antigravity/` deployment pipeline. |
| 5 | `reference/skills.md` (`v1.4`): recorded S-9, Antigravity skill loading and `read_file` 800-line / 46,080-byte cap (section 5.3; placement renumbered to 5.4), the `<20,000`-byte `SKILL.md` progressive-disclosure budget enforced by `tests/skills/test-skill-size.sh` (citing `/delegate`'s 19,460 B split + 5 `references/*.md`), dynamic 3-state enabled-plugin skill collision guard in `fanout_harness_skills` / `Invoke-HarnessSkillsFanout`, verbatim vendored `chrome-devtools-mcp` `v1.16.0` skills via `scripts/sync-vendored-skills.sh` + non-colliding `chrome-devtools-aitools` companion (section 4.6), and interpreter-prefixed skill script invocation. |
| 6 | `reference/cursor-practices.md` (`v1.1`): co-fixed pre-existing S-7 skill-source drift under Skills (`shared/skills/` only, 7 vendored `chrome-devtools-mcp` `v1.16.0` skills + `chrome-devtools-aitools`), updated Rule Correspondence for current `shared/rules/` and `shared/antigravity/` separation, and added Cross-References to `reference/tool-ops-grok-build.md` and `reference/tool-ops-antigravity.md`. |
| 7 | `.claude/rules/aitools-workspace.md`, `.claude/rules/documentation-standards.md` + `.cursor/rules/documentation-standards.mdc`, `.claude/rules/governed-data-access.md` + `.cursor/rules/general.mdc`, and `CLAUDE.md`: added `~/.aitools/antigravity/` and Antigravity scratch boundaries (`<repo>/.scratch/session-<id10>/` without touching `.current-session`, vs `<appDataDir>/brain/<id>/scratch/` for non-repo), documented `shared/antigravity/` separation and `<20,000` B skill cap in lockstep, added `shared/rules/*.md` and `shared/antigravity/rules/*.md` to `governed-data-access.md` MUST NOT list + Step 16 tracking note (aligned in `general.mdc`), and updated `CLAUDE.md` with Antigravity (`agy`, Agents UI, IDE, `shared/antigravity/`, `setup-antigravity`, `setup-user-antigravity`) while fixing the `aitoolsl` typo. |

**Verified on:** macOS (`Darwin arm64`, baseline `origin/main` `3028d87f`, docs/rules only — no scripts or tests modified): `python3 scripts/check-path-refs.py --root <worktree>` (0 dead path references), `bash scripts/check-pre-commit.sh` (9 PASS, 0 FAIL; Step 16 Capability bypass audit PASS, Step 20 Path references PASS, Step 21 Skill levels PASS), diff audit confirming zero raw registry JSON path leaks and zero new deprecated `reference/tool-registry.md` citations, and line-count check (`CLAUDE.md` 118 lines < 200; `.claude/rules/documentation-standards.md` 137 lines < 150).

---

## v0.93.0 -- Harness-Agnostic Hooks Wave 0: recursive checks, .ps1 BOM guard, cursor.cli cleanup & deploy-harness tree hooks (2026-12-11)

Not tagged. Wave 3 Hooks Wave 0 (Tasks 1 & 2 of `plans/harness-agnostic-hooks/implementation-plan.md` v1.2) from branch `feature/1d6c-31-w3-hooks-w0` (mission `1d6c-31-w3-hooks-w0`, Antigravity session `83f8be3d`).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | Removed two accidental git-tracked backup files in `shared/hooks/` (`harness-db-sessionstart.sh.bak.2026-06-21T203304Z` and `standing-order-guard.sh.bak.2026-06-21T203334Z`). |
| 2 | High | Added `**` multi-segment glob support to `tests/os-guards/classify-guards.pl` (`**/` matching zero or more directories, `**` crossing `/`) with failing-first tests in `tests/os-guards/test-os-guards.{sh,ps1}` and updated `.claude/rules/cross-platform.md` (+ lockstep `.cursor/rules/cross-platform.mdc`) to `shared/hooks/**/*.sh`. |
| 3 | High | Fixed flat-glob and Python syntax gaps across `scripts/check-path-refs.py` (`shared/hooks/**/*.sh` and `shared/hooks/**/*.py`), `scripts/check-pre-commit.{sh,ps1}` (recursive Step 17 + `.ps1` Steps 17–18 parity), `scripts/check-post-push.{sh,ps1}` (recursive Steps 6 & 14 + `.ps1` Step 17b parity), `scripts/check-script-compliance.sh` (recursive Step 7), and `.github/workflows/check.yml` (recursive Windows `bash -n` and all-3-OS recursive Python `py_compile` over `scripts/` and `shared/hooks/`). |
| 4 | High | Added Step `4b` (`.ps1` UTF-8 BOM guard detecting leading `\xEF\xBB\xBF` on staged `.ps1` files and stripping BOM under `--fix` / `-Fix` while preserving CRLF) to `scripts/check-pre-commit.{sh,ps1}`, verified by concrete tests in `tests/check-pre-commit/test-pre-commit-steps3-10.{sh,ps1}`. |
| 5 | Medium | Completed post-PR `#211` `cursor.cli` cleanup: removed retired `CURSOR_CLI_VIMMODE` / `CURSOR_CLI_MODEL` / `subst_cursor_defaults` spans from `scripts/build-deploy.sh` (preserving `PROFILE_SNAPSHOT` and `extract_between`, switching `setup-user-cursor.*` to pure extract), removed the dead unexecuted Step 3 heredoc/here-string in `scripts/setup-user-cursor.{sh,ps1}`, and updated `.claude/rules/deploy-paths.md` (+ lockstep `.cursor/rules/deploy-paths.mdc`). |
| 6 | Low | Calibrated flaky timing ceilings in `tests/hooks/test-delegation-duty-guard.sh` (`TIMING_MAX_MS=300` with `100–299 ms` advisory `WARN`, adversarial 300 KB bound `500 ms`) to match loaded macOS arm64 GitHub CI runner jitter (`195–220 ms` / `306 ms` observed vs `~760 ms` pre-fix regression). |

### Improvements

| # | Change |
|---|--------|
| 7 | Upgraded `scripts/deploy-harness.sh` and `scripts/deploy-harness.ps1` hooks staging from `flat` to recursive `tree` (`shared/hooks/` only; `.claude/hooks` source removed), added `ait-harvest.py` to the `~/.aitools/bin/` CLI list, extended `write_harness_manifest` / `Write-HarnessManifest` to write `~/.aitools/hooks/.aitools-hooks-manifest` with active + `retired` hook tracking and backup-before-remove retirement, and added `.aitools-hooks-manifest` and `.deployed-harnesses.json` to the preserved-scan ignore regex. |
| 8 | Updated `tests/deploy-harness/test-deploy-harness.{sh,ps1}` (+ golden traces `skills.trace`, `skills-readonly.trace`) and `tests/deploy-harness-mdm/test-deploy-harness-mdm.{sh,ps1}` to verify nested `shared/hooks/ait_hooks/ir.py` deployment, `.aitools-hooks-manifest` creation and retirement lifecycle, `~/.aitools/bin/ait-harvest.py` deployment across dev and MDM, and preserved 7-directory (`antigravity`) equivalence. |

**Verified on:** macOS (`Darwin arm64`, `/bin/bash` 3.2.57, GNU `bash` 5.3.15, `pwsh` 7.x, `python3`, `perl`): `/bin/bash -n` on all touched `.sh` scripts, `pwsh` AST `ParseFile` + byte-level 0 UTF-8 BOM & pure CRLF audit on all touched `.ps1` scripts, `test-os-guards.sh`, `test-pre-commit-steps3-10.sh` (Bash 5 & `/bin/bash` 3.2), `test-b8-consumers.sh`, `test-delegation-duty-guard.sh`, `test-deploy-harness.sh` (Bash 5 & `/bin/bash` 3.2), `test-deploy-harness-mdm.sh`, `test-antigravity-plugin.sh`, `check-script-compliance.sh`, `check-path-refs.py`, `check-ci-suites.pl`, `check-pre-commit.sh`, and `check-pre-push.sh`; Linux and Windows verified via GitHub Actions CI.

---

## v0.92.0 -- Antigravity bootstrap plugin, dynamic 3-state skill collision guard & lifecycle wiring (2026-12-11)

Not tagged. Wave 2 `PR-W2-3` from branch `feature/1d6c-29-w2-3-antigravity-plugin` (mission `1d6c-29-w2-3-antigravity-plugin`, Antigravity session `83f8be3d`). Commander RFIs `1d6c-3`, `1d6c-9`, `1d6c-12`, `1d6c-19`, `1d6c-23`.

### New features

| # | Change |
|---|--------|
| 1 | Added `<2 KB` local Antigravity bootstrap plugin payload under `shared/antigravity/` (`plugin.json` passing `agy plugin validate --strict`, omitting `skills`/`mcpServers`, and `rules/aitools-bootstrap.md` at 1,957 B with `trigger: always_on`, `~/.aitools/reference/tool-ops-antigravity.md` pointer, and explicit instructions to read Option (b) files in full into context and follow every loaded instruction). |
| 2 | Extended `scripts/aitools-lib.sh` and `scripts/aitools-lib.ps1` with optional `-ExcludePlugin` / `EXCLUDE_PLUGIN` support on 3-state `antigravity_enabled_plugin_info` / `Get-AntigravityEnabledPluginInfo` (returning `AITLIB_AGY_PLUGIN_SKILLS`), optional collision skip-list parameter (`SKIP_SKILLS` / `-SkipSkills`) on `fanout_harness_skills` / `Invoke-HarnessSkillsFanout` (including safe verified backup + cleanup of stale previously deployed copies while preserving user-modified skill dirs), and read-only informational `antigravity_check_plugin_version_lag` / `Test-AntigravityPluginVersionLag` (plus `-NoEnumerate` hardening in `Invoke-AntigravityMcpReconcile`). |
| 3 | Created cross-platform `scripts/setup-user-antigravity.sh` (POSIX-guarded, Bash 3.2 compatible) and `scripts/setup-user-antigravity.ps1` (Windows-guarded, `%USERPROFILE%\.gemini\config` marked `# UNVERIFIED`): presence-guarded on `~/.gemini/config` (never creates it when absent, reporting `OK antigravity n/a (not installed)`), deploys `plugin.json` and `rules/aitools-bootstrap.md` via `deploy_managed_file` / `Deploy-ManagedFile`, fans out `shared/skills/*` into `~/.gemini/config/plugins/aitools/skills/` with the dynamic 3-state enabled-plugin collision guard (never shadowing enabled `chrome-devtools-plugin`, always deploying `chrome-devtools-aitools`, and deploying all 7 `v1.16.0` Chrome DevTools skills when the Marketplace plugin is absent or disabled), never edits `config.json`, never touches `mcp_config.json`, and keeps plugin `hooks.json` absent. |
| 4 | Wired `shared/antigravity/` -> `~/.aitools/antigravity/` staging into `scripts/deploy-harness.{sh,ps1}`, invoked `setup-user-antigravity.{sh,ps1}` right after `setup-user-cursor.{sh,ps1}` in `scripts/aitools-install.{sh,ps1}` and `scripts/aitools` / `scripts/aitools.ps1`, and added pure-extract MDM generation in `scripts/build-deploy.sh` (zero duplicated logic). |

### Files created

| File | Purpose |
|------|---------|
| `shared/antigravity/plugin.json` | Local Antigravity plugin manifest (`name: "aitools"`, `version: "0.92.0"`, validated by `agy plugin validate --strict`) |
| `shared/antigravity/rules/aitools-bootstrap.md` | `<2 KB` `trigger: always_on` Antigravity bootstrap rule enforcing Option (b) full reads, binding adherence, and recursive subagent pass-down |
| `scripts/setup-user-antigravity.sh` | POSIX user-scope Antigravity plugin & collision-guarded skills deployer |
| `scripts/setup-user-antigravity.ps1` | Windows PowerShell twin of `setup-user-antigravity.sh` (`%USERPROFILE%\.gemini\config` `# UNVERIFIED`) |
| `tests/antigravity/test-antigravity-plugin.sh` | CI-wired isolated-`HOME` Bash 3.2/5 test suite covering schema, absence guard, presence deploy, 3-state collision guard, stale cleanup, version-lag notice, `--dry-run`, and MDM `build-deploy.sh` end-to-end |
| `tests/antigravity/test-antigravity-plugin.ps1` | CI-wired native Windows PowerShell twin of `test-antigravity-plugin.sh` |
| `tests/skills/test-skill-size.sh` | CI-wired `<20,000`-byte `shared/skills/*/SKILL.md` size budget guard (enforcing `delegate` `< 20,000` B with tight temporary ceilings for remaining grandfathered pre-split skills `aitool-continue` and `handoff`) |

**Verified on:** macOS (`Darwin arm64`, `/bin/bash` 3.2.57, GNU `bash` 5.3.15, `pwsh` 7.x, `agy` 1.5.28): `agy plugin validate --strict`, `test-antigravity-plugin.sh` (Bash 5 & `/bin/bash` 3.2), `test-skill-size.sh` (Bash 5 & `/bin/bash` 3.2), `test-deploy-harness.sh`, `test-deploy-harness-mdm.sh`, `test-hookin.sh`, `test-skills-fanout.sh`, `test-setup-user-mcp-antigravity.sh`, `test-os-guards.sh`, `check-script-compliance.sh`, `check-path-refs.py`, `check-ci-suites.pl`, byte-level `.ps1` BOM+CRLF audit, `check-pre-commit.sh`, and `check-pre-push.sh`; Linux and Windows verified via GitHub Actions CI.

---

## v0.91.0 -- Multi-harness shared docs, MCP docs, prompt-turn, and light methodology skills (2026-12-11)

Not tagged. PR #218 from branch `docs/1d6c-28-w2-2b-docs-light-skills` (Wave 2 Task 7b / `PR-W2-2b`, mission `1d6c-28-w2-2b-docs-light-skills` of Antigravity session `83f8be3d`).

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/skills/investigate/SKILL.md`: added the multi-harness hook coverage predicate (*"Which harnesses does this hook cover? Did it fire or fail open?"*) to the Swiss cheese model, Corrective Action, Verification, and Barrier Analysis / Three-layer check; broadened coaching-item target files (`CLAUDE.md`, `AGENTS.md`, `GEMINI.md`); replaced raw incident registry filename leak with `"incident registry"` |
| 2 | `shared/skills/intent-audit/SKILL.md`: eliminated all three raw registry JSON path leaks in exemplar ranking (pointing to `/tool-ops`, `/incident`, and `/glossary` `meta.intent`); broadened high-traffic files (`CLAUDE.md`, `AGENTS.md`, `GEMINI.md`) and detection pairing (`file write/edit tools`) |
| 3 | `shared/skills/intent-writing/SKILL.md`: broadened rule directory references (`shared/rules/`, `.claude/rules/`, `.cursor/rules/`, `.agents/rules/`) and tightened the delegate intent rule to cite D-DEL5 directly |

### Documentation

| # | Change |
|---|--------|
| 4 | `shared/README.md`: replaced stale `rules/ (planned, mission APPLY-DRAFTS)` and `setup-user-skills` primary claims with current `deploy-harness` fan-out mechanics; added `~/.gemini/config/plugins/aitools/`, `.agents/`, and the planned `shared/antigravity/` row (with `path-ref: ignore` until Wave 2 Task 8 ships); fixed `"will copy"` -> `"copies"` |
| 5 | `shared/mcp/README.md`: added `Antigravity` to `Config Files`, `Enable/Disable Mechanisms`, `Setup`, `Post-setup`, `Platform Notes`, `Concurrency`, and `Post-Setup Authentication` (`~/.gemini/config/mcp_config.json`, Streamable HTTP `serverUrl` + `"disabled": true`, `chrome-devtools-mcp` with `--isolated`, built-in `chrome-devtools-plugin` + companion `chrome-devtools-aitools`, 3-state read-only enabled-plugin collision guard); reconciled the retired Claude Code v3 disabled-by-default claim and added the Grok Build (`agent` CLI) synonym |
| 6 | `shared/rules/prompt-turn.md`: added Antigravity and Grok Build to `Audience` and added `shared/rules/subagent-first.md` and `reference/tool-ops-antigravity.md` to `Cross-references`, keeping the fenced ASCII checklist block byte-for-byte untouched |
| 7 | `shared/cursor-rules/user-rules.md`: pointed the cross-platform line to `reference/cross-platform-detail.md` without restating the list and synced `D-DEL6` to all 4 priority tiers |

**Verified on:** macOS (`Darwin arm64`): verified `shared/rules/prompt-turn.md` fenced ASCII block byte-identical against `origin/main` (`14,859` bytes), 0 raw registry JSON paths in touched files, `python3 scripts/check-path-refs.py` (0 dead refs), `bash scripts/check-pre-commit.sh` (Step 16 PASS), `bash scripts/check-pre-push.sh`, independent review `46c2-1-pr218-review` (`APPROVE`, PR #218 `#issuecomment-7608165500`), and initial PR #218 CI 8/8 PASS (`check.yml` + CodeQL on `1cea98c0`).

---

## v0.90.0 -- Multi-harness lifecycle and tool-governance skills and rules (2026-12-11)

Not tagged. Branch `feature/1d6c-27-w2-2a-lifecycle-skills` (mission `1d6c-27-w2-2a-lifecycle-skills`, Wave 2 Task 7a / PR-W2-2a of session `83f8be3d`). Modernizes the six lifecycle and tool-governance skills (`handoff`, `aitool-continue`, `harvest`, `tool-eval`, `tool-registry`, `tool-adopt`) and three user-scope tool rules (`tool-lifecycle.md`, `tool-evaluation.md`, `tool-ops.md`) for multi-harness support (Claude Code, Grok Build, Antigravity 2.0), fixes the stale S-8 skill inventory in `aitool-continue` and broken `@.claude/rules/` self-links in `shared/rules/`, and adds Antigravity MCP `--isolated` and plugin disable-scope policy to `tool-lifecycle.md`.

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/skills/handoff/SKILL.md` (v2.4): added Antigravity row to `Harness support` (`/compact` untested; follow the untested-harness protocol), Antigravity delegate tracking (`conversationId`, `Role`, `manage_subagents` list, `send_message`) in Step 2, Antigravity `After /compact` guidance (`jq` transcript verification and Option (b) read-list re-read), Claude Code qualifications on `SessionEnd`/`scratch-init.sh` file-handoff hooks, and `reference/tool-ops-antigravity.md` cross-reference |
| 2 | `shared/skills/aitool-continue/SKILL.md`: broadened Intent and session-restore wording across Claude Code, Grok Build, and Antigravity; removed false auto-load / `"All rules are in context"` claims; fixed the stale S-8 skill inventory (removed deleted `/audit` and listed all four project skills: `frameworks`, `glossary`, `governed-data`, `incident`); gated Step 4 Rewind on an observable predicate (harnesses with conversation rewind only); deleted duplicated stale delegation checklists (deferring to `/delegate`, `delegation.md`, `delegation-read-list.md`, and `subagent-first.md`); qualified `SessionEnd` harvesting and legacy dotprofile `claude/rules/` |
| 3 | `shared/skills/harvest/SKILL.md`: applied unified multi-harness `Where the files live` boilerplate; added manual harvest and catch-up invocations (`~/.claude/hooks/ait-harvest.py harvest` / `catchup` on macOS/Linux and Windows) and cross-harness catch-up caveat for harnesses without `SessionEnd` (e.g., Antigravity) |
| 4 | `shared/skills/tool-eval/SKILL.md` and `shared/skills/tool-registry/SKILL.md`: applied unified multi-harness `Where the files live` boilerplate; broadened `tool-registry` MCP server read fields to include per-harness config fields (`installClaudeCode`, Cursor `~/.cursor/mcp.json`, Antigravity `~/.gemini/config/mcp_config.json` `serverUrl`/`disabled`, and `--isolated` concurrency args) |
| 5 | `shared/skills/tool-adopt/SKILL.md`: applied unified multi-harness `Where this runs` boilerplate and fixed `macOS` to `macOS/Linux`; updated isolated-`HOME` verification to cover sibling user deployers (`setup-user-claude`, `setup-user-cursor`, planned `setup-user-antigravity`), Windows `.ps1` twins, and `check-pre-push` before push (`check-post-push` after merge to `origin/main`); added `/tool-ops` cross-reference |
| 6 | `shared/rules/tool-lifecycle.md`: dropped stale `(this repo)` title; fixed broken `@.claude/rules/tool-evaluation.md` self-links; added `shared/antigravity/**` to `paths:`; broadened PATH relaunch guidance to any active harness; broadened the real-`HOME` ban to all `setup-user-*` and `deploy-harness` scripts; added Antigravity MCP `--isolated` requirement (`~/.gemini/config/mcp_config.json`, managed via `setup-user-mcp.*`) and global vs plugin MCP disable-scope policy |
| 7 | `shared/rules/tool-evaluation.md` and `shared/rules/tool-ops.md`: dropped stale `(this repo)` titles; fixed broken `@.claude/rules/tool-lifecycle.md` self-links; prefixed `aitools reference/...` (`~/.aitools/reference/...`); broadened `tool-ops.md` doc-access examples (`chrome-devtools` / `browser` vs `WebFetch` / `search_web`, and built-in local docs such as Antigravity `agy-customizations`) |

**Verified on:** documentation, skills, and rules only; no scripts changed. Verified on macOS (`nobul-mac`) with `python3 scripts/check-path-refs.py`, `bash scripts/check-pre-commit.sh`, `bash scripts/check-pre-push.sh`, and independent review; Linux and Windows verified via GitHub Actions CI (`check.yml`).

---

## v0.89.0 -- Multi-harness planning, mission-control, and optimize-plan skills (2026-12-11)

Not tagged. PR #219 from branch `feature/1d6c-26-w2-1-planning-mc` (Wave 2 Task 6 / `PR-W2-1`, mission `1d6c-26-w2-1-planning-mc` of session `83f8be3d`). Modernizes `/planning`, `/mission-control`, and `/optimize-plan` for multi-harness support across Claude Code, Grok Build, and Antigravity 2.0, removes a raw incident registry JSON filename leak from `/planning`, and adds live-verified Antigravity transcript monitoring and agent-control FRAGORD guidance.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `shared/skills/planning/SKILL.md`: replaced raw incident registry JSON filename leak in `Session flow` with `open incidents via /incident skill` (enforcing `governed-data-access.md`; zero raw registry paths remain) |

### Improvements

| # | Change |
|---|--------|
| 2 | `shared/skills/planning/SKILL.md` + `shared/skills/planning/tests/expected-behaviors.md`: generalized frontmatter, session resume, context checks, model window tiers (`1M+`, `~200k`, `<=100k`), harness model arguments, and verbatim edit wording (`target/replacement text`) across Claude Code, Grok Build, and Antigravity; added Antigravity to `Subagent context gap`, qualified `Glob`/`Grep` cross-repo denial to Claude Code alongside Antigravity's `read_file` 800-line / 46,080-byte cap and `research`/`browser` sandboxes, documented always-async `invoke_subagent`/`run_workflow`, updated `Delegation duty` (including `subagent-first.md`, `delegation-read-list.md`, and mandatory `send_message` hand-back) and multi-harness nesting caps, added `## Cross-references`, and updated expected behaviors |
| 3 | `shared/skills/mission-control/SKILL.md`: replaced Claude-only Pattern 2 activity extraction and `Finding mission transcripts` with a 3-harness layout (Claude Code `last-activity.py`; Antigravity `brain/<conversationId>/.system_generated/logs/transcript.jsonl` + `logAbsoluteUri` + live-verified `jq` `step_index`/`type`/`created_at` check; Grok Build `$AGENT_TRANSCRIPTS/...` + `jq`/Python/Perl — documenting that `read-session.py` parses Claude Code JSONL only and does not parse Antigravity or Grok Build JSONL); added Antigravity `manage_subagents`/`manage_task`/`send_message` and Grok Build `SendToAgent` FRAGORD mechanics, updated Pre-flight step 6, and added multi-harness cross-references |
| 4 | `shared/skills/optimize-plan/SKILL.md`: generalized `Context-window awareness` to model window tiers (`1M+`, `~200k`, `<=100k`) and multi-harness context indicators, and added a `ByteOffset`/`StartLine` full-read continuation reminder in Step 1 |

**Verified on:** macOS (`nobul-mac`, Darwin arm64): live-tested Antigravity `jq -r '"\(.step_index) \(.type) \(.created_at)"'` snippet against real main-session and subagent `transcript.jsonl` files, plus `python3 scripts/check-path-refs.py`, `bash scripts/check-pre-commit.sh` (including Step 16: zero raw registry paths), and `bash scripts/check-pre-push.sh`. Documentation/skills only; no scripts modified.

---

## v0.88.0 -- Multi-harness scratch, web-sources, and shared preferences (2026-12-11)

Not tagged. PR #217 from branch `feature/1d6c-25-w1-3-scratch-prefs-web` (mission `1d6c-25-w1-3-scratch-prefs-web`, Wave 1 Task 4 / `PR-W1-3` of session `83f8be3d`). Commander decisions: RFI `1d6c-4` (omit `Co-Authored-By:` on Antigravity commits) and RFI `1d6c-20` (3-way dotprofile `claude/CLAUDE.md` reconciliation preserving live `~/.claude/CLAUDE.md` edits).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `shared/skills/scratch/SKILL.md`: resolved P0 commander conflict on commit attribution — include `Co-Authored-By:` only when the active harness defines one, and omit it entirely in Antigravity (RFI `1d6c-4`) |
| 2 | High | `shared/claude-shared.md`: deleted the contradictory `WebFetch` "fine for general research, blog posts, and quick fact-checks" exemption under `## MCP Servers`, deferring unconditionally to user rule `web-sources.md` |
| 3 | Low | `shared/rules/scratch.md` & `shared/rules/web-sources.md`: fixed stale delegation `"element 6, Access"` reference (now names the Access / Mission manifest element without a brittle index) and fixed `"gidance"` typo -> `"guidance"` |

### Improvements

| # | Change |
|---|--------|
| 4 | `shared/skills/scratch/SKILL.md` & `shared/rules/scratch.md`: added explicit Antigravity rules banning creation/overwriting of `.scratch/.current-session`, requiring manual `<root>/.scratch/session-<id10>/` creation, separating `brain/<id>/scratch/` for non-repo work only, neutralizing `Write`/`Bash` tool names, documenting Antigravity's lack of `SessionEnd` (rely on `session-catchup.sh` or manual `/harvest`), and adding harness-scope notes to the `Enforcement` table |
| 5 | `shared/rules/web-sources.md`: generalized `WebFetch` to non-browser fetch or search-summary tools (`WebFetch` in Claude Code, `search_web` in Antigravity), named `chrome-devtools-mcp` and Antigravity's `browser` subagent as real-browser paths, and added `reference/tool-ops-antigravity.md` cross-reference |
| 6 | `shared/claude-shared.md`: retitled to `# Shared AI Harness Preferences`, added `## Harness Adaptation` pointer, pointed Cross-Platform Awareness to `reference/cross-platform-detail.md`, preserved both `Antigravity CLI` (`agy`, PR #212) and `Grok Build (agent CLI)` (`agent`, `grok`, PR #210) Managed CLI Tools rows, added Antigravity and Grok Build to Tools & Workflow / Per-Platform Tools, scoped Claude-only MCP and Knowledge Management notes to `In Claude Code:`, updated `USO: Dedicated tools`, `USO: Scratch`, and `USO: Simple Bash`, updated `## Delegation Duty` (4-tier D-DEL6, `send_message` hand-back, Option (b) read list, `subagent-first`), and added RFI `1d6c-4` no-attribution note in `## Git Conventions` |

**Verified on:** macOS (`nobul-mac`): `writing-skills` RED baseline (`e941-1-red-probe-scratch-web`) -> GREEN compliance probe (`e941-2-green-probe-scratch-web`, 3/3 scenarios pass), `scripts/check-path-refs.py` (0 dead path references), `scripts/check-pre-commit.sh`, and `scripts/check-pre-push.sh`. Documentation/rules/skills only; no scripts changed.

---

## v0.87.0 -- Delegation core multi-harness reconciliation and /delegate <20 KB split (2026-12-11)

Not tagged. PR #216 from branch `feature/1d6c-24-w1-2-delegation-core` (Wave 1 Task 3 / `PR-W1-2`, mission `1d6c-24-w1-2-delegation-core` of Antigravity session `83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c`).

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/rules/delegation.md`: generalizes launch tools across Claude Code (`Agent`/`Workflow`/`Skill`), Grok Build (`Task`/`Execute`), and Antigravity (`invoke_subagent`/`run_workflow`/`swarm`/`read_file`); syncs D-DEL6 to 4 tiers; reconciles D-DEL15 with Option (b) (`delegation-read-list.md`, RFI `1d6c-6`) so a parent-supplied Option (b) compact skills list satisfies D-DEL15 without re-running the manual scan; adds `<repo>/.agents/skills/`, `~/.gemini/config/skills/`, and `~/repos/superpowers/skills/` to D-DEL15's manual fallback; mandates `send_message` hand-back on non-relaying harnesses (AAR + D-DEL9 blockers) in `What the delegate owes back`; notes Antigravity hook self-enforcement under `Detection`; cross-links `delegation-read-list.md`, `subagent-first.md`, and multi-harness `/tool-ops` |
| 2 | `shared/rules/delegation-read-list.md` v1.2: documents Antigravity `read_file` 800-line / 46,080-byte cap (`ByteOffset` + `StartLine`/`EndLine`), excludes `*.bak.*` rule backups, adds worktree substitution for edited skills alongside rules, points to `~/.aitools/reference/tool-ops-{antigravity,grok-build}.md`, adds `shared/hooks/hooks-manifest.json` fallback when `~/.claude/settings.json` is absent, names `~/repos/superpowers/skills/*/SKILL.md`, explicitly states Option (b) satisfies D-DEL15, and updates cross-reference to `D-DEL1..D-DEL15` |
| 3 | `shared/rules/subagent-first.md` v1.2: broadens only the nesting-cap parenthetical to include Grok Build `depth 5` and Antigravity `research`/`browser` tool-restricted subagents, leaving all TDD-verified prose and tables intact |
| 4 | `shared/skills/delegate/SKILL.md` v3.0: splits the 68,847-byte monolith into a `19,460`-byte (`< 20,000` bytes, 303 lines) harness-neutral core plus 5 lossless progressive-disclosure references under `shared/skills/delegate/references/`, eliminating Claude Code's 20 KB compaction cut and Antigravity's 46,080-byte `Partial read` cap; adds inline `send_message` hand-back triggers in `The delegate owes back`, `Mission brief file` `return`, and `Final response shape (Deliverable & Hand-back)`; fixes stale `PERMISSION_DENIED` -> `WRITE_BLOCKED` |
| 5 | `shared/skills/delegate/tests/expected-behaviors.md`: fixes stale `PERMISSION_DENIED` -> `WRITE_BLOCKED`, broadens auto-trigger coverage to Grok Build and Antigravity launch tools, and adds 4 Antigravity expected behaviors |

### Files created

| File | Purpose |
|---|---|
| `shared/skills/delegate/references/claude-code.md` | Claude Code-specific delegation mechanics, `read-session.py`, verified environment limits (2.1.307–2.1.335), hooks, and D-DEL14 stopped-mission case study |
| `shared/skills/delegate/references/grok-build.md` | Grok Build-specific delegation mechanics (`$GROK_SESSION_ID`, `CallDynamicTool` `Task`+`model`, depth 5, root-session transcripts, `SendToAgent`, `env -i` isolation) |
| `shared/skills/delegate/references/antigravity.md` | Antigravity-specific delegation mechanics (`Conversation ID`, `invoke_subagent`/`logAbsoluteUri`, `jq` transcript queries, mandatory `send_message`, `ByteOffset`/`StartLine`, Option b + D-DEL15, RFI `1d6c-4`) |
| `shared/skills/delegate/references/aitools-repo.md` | `aitools`-repo Element 2 paths, decision records, temporary-index + `git hash-object -w` direct-to-main recipe, isolated-`HOME` ban, `.sh`/`.ps1` checks, pitfalls, and `/delegate` v2.0–v2.9 changelog history |
| `shared/skills/delegate/references/prompt-skeleton.md` | Multi-harness copy-pasteable delegation prompt skeleton carrying all 10 elements, 4-part `delegation-read-list.md` contract, 4-tier D-DEL6, and mandatory Antigravity `send_message` hand-back slots |

**Verified on:** documentation/rules/skills only; no scripts changed. Verified via `superpowers:writing-skills` TDD on fresh Antigravity `self` subagents: RED baseline (`910b052b`, 3 `read_file` calls with `Partial read` truncation at 46,080 B mid-word on line 649, D-DEL15 forced manual 8-dir scan colliding with Option b) -> GREEN verification (`ae5028a1`, 1 `read_file` call on 19,460-byte `SKILL.md` with zero truncation, selective progressive loading of `antigravity.md`/`prompt-skeleton.md`/`aitools-repo.md`, Option b recognized as satisfying D-DEL15 with zero manual scan, mandatory `send_message` hand-back included in drafted prompt). Repo checks on macOS: `python3 scripts/check-path-refs.py` (0 dead refs), `bash tests/skills-fanout/test-skills-fanout.sh` (126 passed, 0 failed, 1 skipped), `bash scripts/check-pre-commit.sh`, and `bash scripts/check-pre-push.sh` (isolated temp `HOME`).

---

## v0.86.0 -- Governed registries hygiene for Antigravity (/glossary, /frameworks, /incident) (2026-12-11)

Not tagged. PR #215 from branch `docs/1d6c-23-w1-4-registries` (mission `1d6c-23-w1-4-registries`, Wave 1 `PR-W1-4`).

### Improvements

| # | Change |
|---|--------|
| 1 | `/glossary`: added governed terms `Antigravity` (abbreviation `AGY`), `antigravity plugin` (standalone, mirroring `cursor rule`), and `bootstrap rule` (commander RFI `1d6c-22`) atomically to `.claude/rules/glossary.md` and the `/glossary` registry (no `.cursor/rules/glossary.mdc` twin exists). Broadened multi-harness facets (`config`, `rule`, `skill`) and terms (`environment`, `harness`, `rule`, `skill`, `cursor rule`, `delegate`, `aitools config`) and fixed pre-existing drift in `delegation duty`, `governed file`, and `registry`. Updated `reference/framework-governed-vocabulary.md` (`baseArtifacts` table and stale pre-2026-11-06 R-4 text on `project` scope modifier) |
| 2 | `/frameworks`: refreshed the 4 stale `2026-03-14` framework entries (`Managed file deployment`, `Hook rollout`, `Incident investigation`, `Framework adoption`) to `2026-12-11`, verifying every listed artifact path exists on disk (0 stale entries, 0 missing paths). Updated `Tool operations` (added `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`, and `reference/tool-ops-google-chrome.md`; removed literal registry JSON filename per `/frameworks` skill) and `Tool lifecycle` (added `shared/skills/tool-adopt/SKILL.md`), updating `Governed vocabulary` (`lastUpdated`) and matching `reference/framework-*.md` implementing-artifacts sections (`framework-tool-lifecycle.md`, `framework-managed-file-deployment.md`, `framework-hook-rollout.md`) together |
| 3 | `/incident`: Resolves Incident #93 (moved to `closed` array with full `correctiveAction`, `rootCause`, and `preventionLayer` covering PR #71 `6dc9c997` and this PR's `/frameworks` cleanup). Updated open incidents `#29` (multi-harness subagent context mitigations: PR `#205` `subagent-skills-list.sh`, PR `#209`, probe `1d6c-11`), `#51` (Antigravity lacks native `Grep`/`Glob`, linked to `plans/harness-agnostic-hooks/implementation-plan.md` Task 8 `standing_order_guard.py`), and `#126` (PR `#205` shipped `subagent-skills-list.sh` on `SubagentStart` + `PostToolUse`). Filed Incident `#184` (`medium`: `scripts/read-session.py` and `scripts/read-session-full.py` fail to parse Antigravity JSONL transcripts) with all 19 schema fields |

**Verified on:** macOS (`Darwin arm64`): `python3 scripts/check-path-refs.py`, `bash scripts/check-pre-commit.sh` (Step 16: 0 raw registry paths; Step 20: 0 dead path refs), `bash scripts/check-pre-push.sh`, and Python JSON/schema/parity checks across `/glossary`, `/frameworks`, and `/incident`. Not tagged.

---

## v0.85.0 -- Antigravity tool-ops v1.1, reference index, and /tool-ops schema reconciliation (2026-12-11)

Not tagged. PR #214 from branch `docs/1d6c-22-w1-1-tool-ops` (Wave 1 `PR-W1-1`, mission `1d6c-22-w1-1-tool-ops`).

### Improvements

| # | Change |
|---|--------|
| 1 | `/tool-ops` registry (`tools.antigravity`): reconciled with PR #210's schema (`displayName`, `synonyms` including `AGY`/`agy`/`Antigravity 2.0`/`Antigravity IDE`/`Antigravity CLI`, `formerKeys`, `reference`, `scope`, structured `versionDeps`), updated `nativeRuleLocations` with `1d6c-11` verified 7/9 paths and planned RFI `1d6c-9` bootstrap plugin, aligned `hooksContract` with `1d6c-10` (`plans/harness-agnostic-hooks/design.md` v1.1, RFI `1d6c-19`), kept all `governanceModes` at `"audit"`, and bumped `meta.lastUpdated` to `2026-12-11` |
| 2 | `/tool-ops` registry (`tools.grok-build` & `tools.claude-code`): scrubbed stale `"PR #205 (open, not merged)"` wording now that PR #205 (`v0.79.0`) is merged on `main`, achieved 26/26 manifest hook parity (`subagent-skills-list.sh`, `compaction-handoff.sh` including `SessionStart` `compact`, and widened `workflow-delegation-guard.sh` matcher `Workflow\|Execute` across both `grok-build` and `claude-code`), and added `<project>/.agents/skills` and `$GROK_HOME/bundled/skills` to `contextInjection.skills` |
| 3 | `shared/skills/tool-ops/SKILL.md` and `shared/skills/tool-ops/tests/expected-behaviors.md`: broadened frontmatter description and `Where the files live` to multi-harness (Claude Code, Grok Build, Antigravity), documented Antigravity synonym resolution and all four per-tool ops references, added an 8-row Antigravity operational lookup router, added a no-`SessionEnd` audit-evidence note under `Governance mode changes`, and added 3 Antigravity expected-behavior test cases |

### Documentation

| # | Change |
|---|--------|
| 4 | `reference/tool-ops-antigravity.md` v1.1: added top-of-file Quick Tool Mapping with the *"Trust your actual tool list over any table — including this one — when they disagree"* safeguard, added zero-`<skills>`-pollution note to the 7/9 global rule auto-load matrix (`1d6c-11`), added `### Bootstrap Plugin Deployment` (RFI `1d6c-9`), and aligned `### Hooks Contract` with `1d6c-10` (`dispatch.py`, `PreInvocation` `.pending-context.jsonl` queue, `SessionStart:catchup` + `Stop:checkpoint`, 4 Task 14 empirical canary unknowns, Windows `# UNVERIFIED` paths) |
| 5 | `reference/README.md`: indexed `tool-ops-antigravity.md` plus missing `artifact-manifests.md`, `managed-configuration.md`, and `managed-context.md`, and removed raw registry JSON filename from the deprecated `tool-registry.md` row per `.claude/rules/governed-data-access.md` |
| 6 | Cross-linked `reference/tool-ops-antigravity.md` and added top-of-file Quick Tool Mapping (+ safeguard) in `reference/tool-ops-grok-build.md` v2.8 (also scrubbed stale PR #205 / pending `baf2-7` notes since PR #205 `v0.79.0` and PR #211 `v0.80.0` merged on `main`) and `reference/tool-ops-claude-code.md`, and added Antigravity `chrome-devtools-plugin` / `--isolated` concurrency notes + sibling cross-links in `reference/tool-ops-google-chrome.md` |

**Verified on:** macOS (`Darwin arm64`): `python3 -m json.tool registries/tool-ops.json`, `python3 scripts/check-path-refs.py`, `bash scripts/check-pre-commit.sh` (Step 16: 0 raw registry paths), `bash scripts/check-pre-push.sh`, independent PR review (`b600-1-review-pr214`, `APPROVE`), and GitHub Actions CI.

---

## v0.84.0 -- Chrome DevTools v1.16.0 vendor refresh + unified Antigravity/Claude MCP config (2026-12-11)

Not tagged. Wave 1 `PR-W1-5` from branch `feature/1d6c-21-mcp-chrome-devtools` (mission `1d6c-21-mcp-and-chrome-devtools`, Antigravity session `83f8be3d`). Commander RFIs `1d6c-21`, `1d6c-23`, `1d6c-24`, `1d6c-25`.

### New features

| # | Change |
|---|--------|
| 1 | Vendored all 7 official `ChromeDevTools/chrome-devtools-mcp` `v1.16.0` MCP skills verbatim under `shared/skills/` (`a11y-debugging`, `chrome-devtools`, `cookie-debugging`, `debug-optimize-lcp`, `inspect-in-devtools`, `memory-leak-debugging`, `troubleshooting`, including `references/` subdirectories; excluding CLI-only `chrome-devtools-cli`), driven by pinned manifest `scripts/vendored-skills.json` and repeatable sync/drift utility `scripts/sync-vendored-skills.sh`. |
| 2 | Added non-colliding companion skill `shared/skills/chrome-devtools-aitools/SKILL.md` carrying all `aitools` customizations (`--isolated` & D-CHR2 lifecycle, `v1.16.0` `--pageIdRouting` shared-browser `pageId` discipline, accordion/FAQ expansion, raw `.md`/`llms.txt` doc shortcuts, and Antigravity `filePath` workspace-root guidance) so future upstream skill syncs remain zero-conflict. |
| 3 | Centralized canonical MCP coordinates, optional `profile.json` `mcp.chromeDevtoolsArgs` lookup, read-only 3-state Antigravity enabled-plugin inspection (`config.json.plugins` explicit `true`/`false` + omitted-key `plugin.json.disabled` fallback), and safe read-then-merge Antigravity `~/.gemini/config/mcp_config.json` reconciliation in `scripts/aitools-lib.sh` and `scripts/aitools-lib.ps1`. |
| 4 | Extended `scripts/setup-user-mcp.sh` and `scripts/setup-user-mcp.ps1` (invoked by both `aitools install` and `aitools` no-args, and extracted into MDM `deploy/` by `build-deploy.sh`) to reconcile `chrome-devtools-mcp` (`--isolated`, D-CHR2 web flags, legacy `chrome-devtools` key deduplication, user extra flags preservation), `vercel` (`serverUrl`, `"disabled": true` on first create), and `webflow` (`serverUrl`, `"disabled": true` on first create) into Antigravity `~/.gemini/config/mcp_config.json` independently of whether `claude` CLI is installed. |

### Improvements

| # | Change |
|---|--------|
| 5 | Updated `registries/tool-registry.json` (via `/tool-registry`) for `chrome-devtools-mcp` (`v1.16.0`, all 7 skills + `chrome-devtools-aitools`), `vercel-mcp` (CIMD/DCR OAuth, `vercel/vercel-plugin` `v0.58.1`), `webflow-mcp` (`webflow/mcp-server` archived -> `webflow/webflow-skills` `v1.0.10`, EU/Docs companion endpoints), `mcpManagement.antigravity`, and `overrides` verification dates. |
| 6 | Wired `python3 scripts/check-path-refs.py` into `.github/workflows/check.yml` (`linux` job) so dead repo path references fail CI automatically. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/vendored-skills.json` | Pinned upstream manifest for `ChromeDevTools/chrome-devtools-mcp@chrome-devtools-mcp-v1.16.0` (7 MCP skills, `chrome-devtools-cli` exclusion rationale) |
| `scripts/sync-vendored-skills.sh` | Repeatable Bash 3.2-compatible verbatim sync and `--check` drift detector for vendored upstream skills |
| `shared/skills/chrome-devtools-aitools/SKILL.md` | Non-colliding `aitools` companion addendum for Chrome DevTools MCP |
| `shared/skills/{cookie-debugging,debug-optimize-lcp,inspect-in-devtools,memory-leak-debugging,troubleshooting}/` | Verbatim upstream `chrome-devtools-mcp` `v1.16.0` MCP skills (plus `shared/skills/a11y-debugging/references/a11y-snippets.md`) |
| `tests/mcp/test-setup-user-mcp-antigravity.sh` | Isolated-`HOME` Bash 3.2/5 test suite for unified Claude/Antigravity MCP reconciliation, 3-state plugin guard, and offline `sync-vendored-skills.sh` |
| `tests/mcp/test-setup-user-mcp-antigravity.ps1` | Isolated-`HOME` native Windows PowerShell test suite for `aitools-lib.ps1` and `setup-user-mcp.ps1` |

**Verified on:** macOS (`Darwin arm64`, `/bin/bash` 3.2.57, GNU `bash` 5.3.15, `pwsh` 7.x): `test-setup-user-mcp-antigravity.sh` 66/66 PASS on both Bash 5 and Bash 3.2, `aitools-lib.ps1` runtime smoke tests PASS under `pwsh`, `test-os-guards.sh`, `check-script-compliance.sh` 14/14 PASS, `check-path-refs.py` 0 dead refs, `check-ci-suites.pl`, isolated-`HOME` `build-deploy.sh`, `check-pre-commit.sh`, and `check-pre-push.sh`; Linux and Windows verified by GitHub Actions CI.

---

## v0.83.0 -- Adopt Google Antigravity (CLI, Agents UI, IDE) (2026-12-10)

Not tagged. PR #212 from branch `feature/1d6c-12-adopt-antigravity` (mission `1d6c-12-eval-antigravity` of session `83f8be3d`). Commander, 2026-12-10: adopt Antigravity CLI, IDE, and Agents UI across all supported platforms and environments, ordered adjacent to Claude Code in the install process, waiving the Phase 2 trial hard stop to produce the evaluation documentation and adoption implementation in parallel.

### New features

| # | Change |
|---|--------|
| 1 | `scripts/setup-antigravity.sh` + `scripts/setup-antigravity.ps1`: unified cross-platform setup pair managing `antigravity cli` (`agy` via official native `install.sh` / `install.ps1` downloaded to temp file and run in a child process, `agy update`, `agy login --status` / `AGY_ADC_AUTH=true`, legacy 1.x dangling-symlink and Homebrew cask wrapper warnings), `antigravity` (Agents UI / App 2.0 via Homebrew cask on macOS with pre-existing direct-DMG `/Applications/Antigravity.app` detection, WinGet `Google.Antigravity` `Scope: user` on Windows 11, `n/a` in cloud/headless Linux, `ACTION` on local Linux Desktop), and `antigravity ide` (standalone IDE via Homebrew cask / WinGet `Google.AntigravityIDE`, reading macOS `Info.plist` `CFBundleShortVersionString` instead of `antigravity-ide --version`) |
| 2 | `scripts/aitools-install.sh` + `scripts/aitools-install.ps1`: wired `Step 9b: Antigravity` immediately after `Step 9: Claude Code CLI` (and added `setup-antigravity` -> `antigravity cli` in `install_tool` / `Get-InstallTool`) |
| 3 | `scripts/build-deploy.sh`: added copy-as-is pair block generating `deploy/setup-antigravity.sh` and `deploy/setup-antigravity.ps1` |
| 4 | Tool registry (`/tool-registry` skill): added `antigravity-cli`, `antigravity`, and `antigravity-ide` entries with full provenance, health flags, versions, canonical authentication metadata, and non-preferred method detection |
| 5 | `shared/claude-shared.md`: added `Antigravity CLI` (`agy`) row adjacent to `Claude Code` in Managed CLI Tools |
| 6 | `scripts/check-post-push.sh` + `.ps1`: added `antigravity-cli` (`agy --version`) and macOS `PlistBuddy` checks for `antigravity` / `antigravity-ide` to Step 21 version freshness |

### Documentation

| # | Change |
|---|--------|
| 7 | `reference/evaluations/antigravity-multiplatform-2026-12-10.md`: full `/tool-eval` provenance, method comparison, Homebrew/WinGet audit, local macOS verification snapshot, and disclosed yellow flags |
| 8 | `reference/script-standards-detail.md`: added `antigravity cli`, `antigravity`, and `antigravity ide` to the canonical Tool Name Table |
| 9 | `tests/antigravity/test-setup-antigravity.sh` + `.ps1` and `.github/workflows/check.yml`: isolated-`HOME` stubbed tests across macOS (bash 5 + `/bin/bash` 3.2), Linux (`local` headless, desktop, `claude-code-web`), and Windows (`pwsh`) |

**Verified on:** macOS (`nobul-mac`, bash 5.3.15 and `/bin/bash` 3.2.57: `test-setup-antigravity.sh`, `check-script-compliance.sh`, `test-os-guards.sh`, `check-ci-suites.pl`, `check-pre-commit.sh`, `check-pre-push.sh`, isolated `build-deploy.sh`, and `pwsh` parser); Linux and Windows verified via GitHub Actions CI (`check.yml`). Independent review: `d22c-2-pr212-review` (PR #212 comments); all 5 blocking and 7 non-blocking findings addressed before merge. Live Windows 11 and Ubuntu Desktop trials remain follow-ups (`# UNVERIFIED`).

---

## v0.82.0 -- Subagent-first execution and recursive delegation read-list rules (2026-12-10)

Not tagged. PR #209 from branch `feature/1d6c-9-subagent-first` (mission `1d6c-9-subagent-first` of Antigravity session `83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c`). Commander decisions (2026-12-10): RFI `1d6c-5` (superpowers available, aitools wins on conflict, extensive `writing-skills`/`writing-plans` use), RFI `1d6c-6` (Option b default read depth for routine delegates; full read for harness-audit missions), RFI `1d6c-7` (broad recursive subagent-first directive with agent flexibility on script vs delegate, no micromanagement), RFI `1d6c-8` (ship in `shared/rules/` now).

### New features

| # | Change |
|---|--------|
| 1 | `shared/rules/subagent-first.md` v1.1: recursive subagent-first execution default (broad directive with agent flexibility on quick scripts vs delegation; no micromanagement), leaf-batch recursion base case and nesting-cap fallback, sequential delegation for `scripts/` and `shared/hooks/`, unified-PR shipping override pattern, D-DEL6 reconciliation of `prompt-turn.md` item 7.1 and `CLAUDE.md` large-context/`UCI: Subagent context gap` guidance, plus empirically derived rationalization table and red flags |
| 2 | `shared/rules/delegation-read-list.md` v1.1: structural 4-part delegation prompt contract covering startup read order (D-DEL10 -> D-DEL13 -> full list), Option (b) default read list vs harness-audit full read, worktree rule shadowing, category handling instructions (`CLAUDE.md`/rules, aitools skills, non-executing hooks, superpowers availability and aitools-wins conflict precedence), subagent-first pass-down, and mandatory verbatim recursive pass-down |

### Files created

| File | Purpose |
|------|---------|
| `shared/rules/subagent-first.md` | User-scope behavioral rule governing recursive subagent-first execution |
| `shared/rules/delegation-read-list.md` | User-scope structural contract for mandatory delegation read lists, superpowers precedence, and recursive pass-down |

**Verified on:** documentation/rules only; no scripts changed. Verified via `superpowers:writing-skills` TDD (RED -> GREEN -> REFACTOR) across 11 sub-delegate runs (S1-v2 baseline 3/3 A surfacing `prompt-turn.md` 7.1 + 1M-context friction; S1-v3 baseline 2/3 A, 1/3 B failing on 7.1/1M-context/sunk-cost/preload/flexibility; S1-v3 GREEN 3/3 A; v1.1 REFACTOR Stay-GREEN on S1-v3 and S1-v4 sequential `scripts/` probe, both A with `REMAINING_BLOCKERS: none`), plus `scripts/check-pre-commit.sh` and `scripts/check-pre-push.sh` on macOS.

---

## v0.81.0 -- Grok Build documentation: ops reference, skills, glossary and registry (2026-12-10)

Not tagged. v0.81.0 is the next free version: the newest entry on origin/main is v0.80.0 (PR #211). Branch `docs/baf2-8-grok-build-docs`. One row per task, Tasks 1 through 11.

### Improvements

| # | Change |
|---|--------|
| 1 | Task 1. `.gitignore` replaces `.aitools/channel/` with `.aitools/channel/*` and `!.aitools/channel/handoffs/`, so a new handoff file is tracked (GB-10) while other channel paths stay ignored. Adds `.superpowers/` (GB-14); that workspace had been ignored only in this machine's `.git/info/exclude` |
| 2 | Task 5. Registry slug `cursor-agent-cli` is `grok-build` (display name Grok Build; synonyms agent CLI and Cursor CLI). macOS last verified 2.0.15 on 2026-12-10; Windows and Linux are null. `~/.cursor/cli-config.json` is recorded as superseded by `~/.grok/config.toml`. The cursor.com/install command stays, preferred false, health red on macOS, because it reinstalls the Node Cursor CLI. `versions.maintenanceFile` stays absent so check-post-push step 21 still compares the installed binary with 2.0.15; the version notes (build hash f5c6f2a85b5a) sit on the top-level notes. `scripts/check-post-push.sh` and `scripts/check-post-push.ps1` use the `TOOL_CMDS` key `grok-build`; the command stays `agent --version`. `shared/claude-shared.md` Managed CLI Tools row is Grok Build (agent CLI), commands `agent` and `grok`. The matching dotprofile `claude/CLAUDE.md` row is already on `aitools-nobul-jose` `origin/main` (commit `f0c1406`, exact parity) |
| 3 | Task 7. `shared/skills/tool-ops/SKILL.md` lookup resolves displayName, formerKeys and synonyms, so the key `cursor` and the synonyms agent CLI and Cursor CLI reach `tools.grok-build` and `reference/tool-ops-grok-build.md`. The expected-behaviors former-name case was added in Task 2 and left unchanged |
| 4 | Task 8. `shared/skills/delegate/SKILL.md` v2.9 adds "Grok Build specifics" beside "Claude Code specifics" (preserving v2.8 "Antigravity equivalents"): the `Task` launch (`CallDynamicTool`, namespace `cursor`, `model` set explicitly), depth 5, no skills list so each prompt names a skill and its `SKILL.md` path (restoring the Claude Code skill-loading fallback), `$GROK_SESSION_ID` (clarifying launcher vs child referent), the root-session transcript form (noting `read-session.py` currently returns no exchanges on Grok Build JSONL so search with `jq`/Python/Perl), `SendToAgent` with agent_id `parent`, and `env -i` for `grok` and `agent`. "Environment limits" gains the Grok Build entries. "Direct-to-main documents" hashes outside-checkout files with `git hash-object -w` before `--cacheinfo`. The section links `reference/tool-ops-grok-build.md` by heading |
| 5 | Task 9. `shared/skills/handoff/SKILL.md` v2.3 adds a Grok Build harness row. A hosted model compacts at a fixed 85% at the start of the next turn, and no setting disables that. The 85% was measured on claude-haiku-5-5. The same figure for claude-opus-5-5, and about 850,000 tokens for a 1M-context hosted model, are inferred (F-13, GB-23). Manual `/compact` is the last reply. The handoff procedure is not tested end to end in Grok Build. "After `/compact`" notes `read-session.py` returns no exchanges on Grok Build JSONL (search with `jq`/Python/Perl). PreCompact and PostCompact hooks shipped in PR #205 (`v0.79.0`) |
| 6 | Task 10. `paths:` sentences that named no harness now name one. Claude Code honours `paths:`. Grok Build loads every `.claude/rules` `*.md` whole, and `paths:` does not scope that load. In Grok Build, `.cursor/rules` `.mdc` `globs:` scope loading only as a description stub (never auto-attaching the body on file edit). Files: `reference/framework-three-layer-governance.md`, `shared/skills/planning/SKILL.md`, the last paragraph of `.claude/rules/hook-rollout.md` (enforcement tables unchanged), `.cursor/rules/hook-rollout.mdc`, and `reference/rules.md` v1.7 (promotes `### How the tools load rules` and distinguishes Claude Code vs Cursor IDE vs Grok Build) |

### Documentation

| # | Change |
|---|--------|
| 7 | Task 2. `reference/tool-ops-cursor.md` moved to `reference/tool-ops-grok-build.md` (title "Tool ops: Grok Build (the agent CLI)"; redirect from the old file name and the key `cursor`). `registries/tool-ops.json` key `cursor` is `grok-build`, with the old Cursor IDE fields under `cursorIde`. Live references updated in `reference/README.md`, `reference/cursor-practices.md`, `reference/managed-configuration.md`, `reference/managed-context.md`, `reference/rules.md`, `reference/skills.md`, `reference/tool-ops-antigravity.md`, `shared/skills/tool-ops/tests/expected-behaviors.md`, and the `.cursorignore` comment. A review commit scopes agent-CLI loading claims in `reference/cursor-practices.md`, `reference/rules.md`, `reference/skills.md` and `reference/managed-context.md` to the Cursor CLI before the switch and states what Grok Build loads |
| 8 | Task 3. `reference/tool-ops-grok-build.md` gains Identity and binaries, Settings file, Install and update, Docs sets, Test isolation, and Relaunch and when settings apply. Later commits on the same file correct the isolation recipe paths and the relaunch section's daemon path and `ps` check, which use `$HOME` |
| 9 | Task 4. The same reference, now v2.7 (remediated by `1d6c-17-fix-pr210` after independent review `1d6c-14-review-pr210`), gains Context sources and switches, Subagents, Compaction and pruning, Sessions and transcripts, Memory (memory-v2), Hooks in Grok Build, and Account-level rule. On the hosted daemon route, compaction at 85% was measured on `claude-haiku-5-5`. The same figure for `claude-opus-5-5`, and about 850,000 tokens for a 1M-context hosted model, are inferred (F-13, GB-23). Remediation fixes B1 (`read-session.py` returns no exchanges on Grok Build JSONL; search with `jq`/Python/Perl), B2 (moves `SessionStart` from unregistered `hookChannels` to "SessionStart scripts"), B3 (`glossary-skill-guard` already reads `path` for Grep on main; only Read `target_file` is silent), and surgical refinements (MCP compat switches, inside-or-beside `$HOME`, narrowed compaction note, skill directories, `realpath`, `5929-2` caveats, Grep `output_mode`, split `tool-ops.json` hook objects, `managed-context.md` / `managed-configuration.md` v1.3, `ROADMAP.md`, `tool-registry.json` notes) |
| 10 | Task 6. Governed term Grok Build, synonyms agent CLI and Cursor CLI, Cursor IDE excluded. Added together in `registries/glossary.json` and the word list in `.claude/rules/glossary.md`. No `.cursor/rules/glossary.mdc` is in the tree, so none was written |
| 11 | Task 11. Incident #183, severity medium: the installed Grok Build 2.0.15 user-guide tells readers to tune `auto_compact_threshold_percent` and lists pruning and `features.compaction_*` keys that have no effect on the hosted daemon route. This branch records that in the reference and does not change the installed guide. A follow-up commit corrects the impact text: the 85% was measured on claude-haiku-5-5, and the same figure for claude-opus-5-5 is inferred (F-13) |

**Verified on:** macOS. This entry records the commits on `docs/baf2-8-grok-build-docs`. Row 2 changes the `TOOL_CMDS` key in `scripts/check-post-push.sh` and `.ps1`; the command stays `agent --version`, and those scripts were not run in this mission. The task commits record their own checks. Not tagged.

---

## v0.80.0 -- profile.json grok.config deploys to ~/.grok/config.toml (2026-12-10)

Not tagged. PR #211 from branch `feature/baf2-7-grok-config`.

### New features

| # | Change |
|---|--------|
| 1 | `setup-user-cursor` step 6 read-then-merges `profile.json` `grok.config` into `~/.grok/config.toml` (`$GROK_HOME/config.toml` when `GROK_HOME` is set), preserving unmanaged keys, comments, formatting, and array-of-tables subtables, with atomic exclusive temp-file creation, backup, and post-write re-render validation. A file that does not parse is left unchanged. |

### Improvements

| # | Change |
|---|--------|
| 2 | Step 3 no longer writes `~/.cursor/cli-config.json`. An existing file is left unchanged. |

### Files created

| File | Purpose |
|------|---------|
| `tests/grok-config/test-grok-config.sh` | Bash regression and fixture test suite for `grok_config_render`, `grok_config_merge`, and `setup-user-cursor.sh` step 6 |
| `tests/grok-config/test-grok-config.ps1` | PowerShell regression and fixture test suite for `Get-GrokConfigMerge`, `Invoke-GrokConfigMerge`, and `setup-user-cursor.ps1` step 6 |
| `tests/grok-config/fixtures/` | Shared TOML/JSON fixtures (`f01`–`f31`) verifying byte-for-byte `.sh`/`.ps1` parity |

**Verified on:** macOS (`Darwin arm64`, `/bin/bash` 3.2.57, GNU `bash` 5.3.15, `pwsh` 7.6.3, `perl` 5.34.1): `test-grok-config.sh` 240/240 PASS, `.sh`/`.ps1` differential parity 53/53 PASS, `check-pre-commit.sh` and `check-pre-push.sh` PASS; Windows and Linux verified by GitHub Actions CI (`macos`, `linux`, `windows`, `CodeQL`).

---

## v0.79.0 -- The aitools hooks work in Grok Build; subagents get the skills list; /handoff survives a compaction (2026-12-10)

Not tagged. PR #205 from branch `feature/baf2-6-grok-hooks` (mission baf2-6-hooks of Grok Build session 91343f5b, sid4 baf2; plan `plans/grok-build-context-management.md`). Commander, 2026-12-10: "i want to focus on skills, rules and hooks that help with delegation and other context management features"; GB-5: "hook that computes and gathers the skills list dynamically through iteration.  rule should mention hook and what it does and if nothing was injected ask agent to gather skills list into context by giving it path of harness and repo skills directories"; GB-3: "for compaction we may want to use pre/post hooks for our /handoff skill (idk if we have it available for cursor.  we should)".

Grok Build loads the hooks in `~/.claude/settings.json` and matches the Claude tool names to its own (`Bash` matches Shell, `Write|Edit` matches Write and StrReplace, `Read|Grep` matches Read and Grep, `Agent` matches Task, `Workflow` matches nothing), but the payload's `tool_name` is Grok Build's internal name (`run_terminal_command`, `write`, `search_replace`, `read_file` with `target_file`, `grep`, `spawn_subagent`, `Execute`), and only PreToolUse and PostToolUse output reaches the model (measured, grok 2.0.15, daemon route).

### New features

| # | Change |
|---|--------|
| 1 | `shared/hooks/subagent-skills-list.sh` (SubagentStart and PostToolUse): gathers the skills list at run time from the project, Claude Code, aitools harness, Cursor and Grok Build skill directories (each skill's frontmatter name and description and the directory of its `SKILL.md`, at most 9,000 characters) and adds it to a subagent's context: at SubagentStart in Claude Code, at the first tool call of a Grok Build subagent (once per subagent). When the list cannot be built, the block names the skill directories that exist |
| 2 | `shared/hooks/compaction-handoff.sh` (Stop, PreCompact, PostCompact, SessionStart `compact`, PostToolUse): saves the last assistant reply at each turn end; before a compaction snapshots it and records the transcript path, and in Claude Code tells the summary what to keep word for word; after the compaction a factual note names the saved reply, the transcript and the `/handoff` steps for the accepting agent (Claude Code: SessionStart `compact`; Grok Build: the next tool call). On Grok Build auto-compaction cannot be turned off and drops the last reply (mission baf2-5), so the saved copy is the only one |
| 3 | `shared/rules/delegation.md`: decision D-DEL15 (GB-5) and section "Skills list for delegates": the hook, the Grok Build channel, and what a delegate does when no `[skills-list]` block arrived (list the `SKILL.md` files under the repo, harness and user skill directories); "Detection" names the Grok Build tools the two delegation guards now check |

### Improvements

| # | Change |
|---|--------|
| 4 | `delegation-duty-guard.sh`: checks Grok Build's Task launches (`tool_name` `spawn_subagent`); stays observe |
| 5 | `workflow-delegation-guard.sh`: matcher `Workflow\|Execute`; scores each `host.agent(` prompt in a Grok Build Execute cell like an `agent(` prompt; a cell with no call site is silent; stays observe |
| 6 | `glossary-skill-guard.sh` reads Grok Build's Read target (`target_file`); `sh-file-fixup.sh` falls back to the `path` key |
| 7 | The SessionEnd hooks (session-archive, harvest-session, tool-ops-session-audit, harness-db-sessionend) skip a Grok Build subagent's own SessionEnd (payload `subagentType`), as Claude Code fires none for a subagent; the Stop hooks (command-channel-stop, intelligence-stop, failure-mode-identity-stop, failure-mode-verify-stop) skip Grok Build's session-end Stop (`reason` other than `end_turn`), where command-channel-stop marked a commander directive acknowledged and Grok Build never showed it |
| 8 | `scripts/ait-harvest.py`: the parent session's archive copies Grok Build's nested subagent transcripts (`subagents/<id>/<id>.jsonl`), which item 7 no longer archives one by one |
| 9 | `setup-user-hooks.sh`/`.ps1`, `build-deploy.sh`: a hook file registered under several events is deployed and embedded once, so an interactive `aitools` run reviews it once; the "Managed fields" headers list every event |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 10 | Medium | `tool-ops-session-audit.sh` ran its contract tests from the session's checkout, so `block-claude-code-guide.sh` appended a fake `hook_block` ("claude-code-guide") to the live session's `events.jsonl` at every session end (and, in Grok Build, at every subagent end); the tests now run outside any repository |

### Documentation

| # | Change |
|---|--------|
| 11 | `.claude/rules/hook-rollout.md` and `.cursor/rules/hook-rollout.mdc`: the delegation-duty-guard and workflow-delegation-guard rows record the Grok Build widenings (both stay observe) |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/subagent-skills-list.sh` | The skills list for subagents (item 1) |
| `shared/hooks/compaction-handoff.sh` | `/handoff` across a compaction (item 2) |
| `tests/hooks/test-subagent-skills-list.sh` | Its suite |
| `tests/hooks/test-compaction-handoff.sh` | Its suite |
| `tests/hooks/test-grok-session-events.sh` | The SessionEnd and Stop filters and the audit fix (items 7, 10) |
| `tests/hooks/fixtures/workflow/execute-gbprobe-t3.json` | A measured Grok Build Execute payload (item 5) |

**Verified on:** macOS (bash 5.3.15 and `/bin/bash` 3.2.57) for every hook suite and `tests/harvest/test-ait-harvest.py`; isolated Grok Build 2.0.15 runs (`env -i`) for the skills list at a subagent's first tool call and for the compaction note with the saved reply; Claude Code 2.1.339 SubagentStart, PreCompact and SessionStart `compact` behaviour measured headless; `setup-user-hooks.sh` and `build-deploy.sh` under an isolated HOME. Linux and Windows: CI on the PR.

---

## v0.78.5 -- Antigravity operational reference, tool-ops entry, and /delegate equivalents (2026-12-10)

Not tagged. PR #206 from branch `feature/1d6c-8-antigravity-ops` (mission `1d6c-8-antigravity-ops` of Antigravity session `83f8be3d`). Commander, 2026-12-10: `"1) yes"` on RFI `1d6c-1` (make the Antigravity adaptation map permanent in aitools via `reference/tool-ops-antigravity.md`, a tool-ops entry, and Antigravity equivalents in `/delegate`), `"rfis 6) b"` (Option (b) delegate read depth), `"4) leave off"` (no attribution line on Antigravity commits), and RFI `1d6c-15 (b)` (fold verified global rule auto-load and UI Queue/Send-now findings into PR #206).

### New features

| # | Change |
|---|--------|
| 1 | `reference/tool-ops-antigravity.md` v1.0: permanent operational reference for running the aitools harness in Antigravity — rule and skill loading (no `~/.claude/*` auto-load, verified 7/9 global rule auto-load matrix with live reload and `trigger: always_on` requirement, local plugin auto-enable, `read_file` 800-line / 46,080-byte `ByteOffset` continuation, Option (b) delegate read depth, Superpowers precedence), Claude Code-to-Antigravity tool equivalents, subagent identity/transcripts/mandatory `send_message` hand-back, UI "Queue" vs "Send now" behavior while subagents run, scratch handling, native `hooks.json` contract and `jq`-adapter probe results, commit attribution exemption, doc access, known gaps, and verification procedures |
| 2 | Tool-ops registry (`/tool-ops` skill): new `tools.antigravity` entry (all governance modes `"audit"`, `meta.lastUpdated` updated to `2026-12-10`) recording context injection, verified global rule auto-load, rules/skills loading, hooks contract, delegation/ops behavior (including UI "Queue"/"Send now"), doc access, and verification method |

### Improvements

| # | Change |
|---|--------|
| 3 | `shared/skills/delegate/SKILL.md` v2.8: new "Antigravity equivalents" subsection and quick-reference table under "Claude Code specifics (substitute your harness's equivalents)" referencing `reference/tool-ops-antigravity.md`, Option (b) read depth, mandatory `send_message` hand-back, `read_file` 800-line / 46,080-byte continuation, and no commit attribution line; fixes duplicate `3.` numbering (`4.` for Harness artifacts) in "Conflict priority" and syncs the Prompt skeleton's D-DEL6 block to all four tiers; updates "Shipping" step 2, "Environment limits", and "Cross-references" |

### Files created

| File | Purpose |
|------|---------|
| `reference/tool-ops-antigravity.md` | Verified operational reference for running the aitools harness in Antigravity |

**Verified on:** macOS (`Darwin arm64`, Antigravity 2.0, session `83f8be3d`, probes `1d6c-1-probe-subagent` and `1d6c-11-bootstrap-probe`, `probe-hooks.sh`); Windows and Linux Antigravity behavior untested. `check-pre-commit.sh`, `check-pre-push.sh`, JSON validation, GREEN retrieval/application test (`a6ce-1-green-retrieval-test`, 6/7 initial PASS -> 4 REFACTOR fixes applied), and independent review (`a6ce-2-review-pr206`, PR #206 comment; B1 and 4 non-blocking findings fixed).

---

## v0.78.4 -- Delegating agents bring clarity when a mission stops short; a session stop's "rejected" text explained (2026-12-08)

Not tagged. PR #193 from branch `docs/7141-23-delegate-gaps` (mission 7141-23-delegate-gaps of viewsesh session 64a39e81). Commander, 2026-12-08: "On the stopped mission that says the user declined review: i was never prompted for review.  the request never made it to me.  why? we need to update the delegation skill to better explain and instruct delegating agents what to do when missions stop short and work is ambiguous/vague.  the delegating agents duty is to bring clarity and not assume, by reading transcript directly or launching mission, then take appropriate action ad always applly per prompt turn when it thinks its done."

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/skills/delegate/SKILL.md` v2.7: new section "When a mission stops short or its outcome is unclear": the last line is not the cause (an interrupted call and a declined one get the same text); read the evidence from the end (task notification status, `meta.json` `stoppedByUser` / `sweptByStop`, the delegate's transcript, your own transcript at the same second, the time from call to result, whether a "rejected" child ran, the work product); launch a mission when the evidence needs it; state the cause with evidence or raise an RFI; act on every remaining step; run the prompt-turn end gate (items 12.8, 12.9). "Environment limits" gains the session stop and the level-1 delegate's foreground launches; the background-delegate approval question is marked not verified |
| 2 | `shared/rules/delegation.md`: decision D-DEL14 records the commander's order, and the trigger directive covers acting on a mission that stopped short |
| 3 | `shared/skills/tool-ops/SKILL.md`: the delegate row of the Claude Code lookup table names items #37 and #38 |

### Documentation

| # | Change |
|---|--------|
| 4 | `reference/tool-ops-claude-code.md`: items #37 (a session stop ends every running delegate; a background delegate gets the `killed` notification and `meta.json` flags, a foreground child neither; an interrupted call reads "The user doesn't want to proceed with this tool use", the text of a declined prompt) and #38 (a level-1 delegate's own launches run in the foreground, `requestShape` `"foreground"`, unlike the 2.1.325 record, which is now marked as such), with the timeline of the 2026-12-08 case in "Stops and interrupted calls", two `meta.json` field rows and two orchestrator guidance items |
| 5 | v0.78.3 below names PR #192's merge commit, bdfc3713 |

**Verified on:** documentation only; no script changed. Observed on macOS, Claude Desktop 2.1.335, from session 64a39e81's transcripts and `meta.json` files (read-only; no stop issued to test it). Independent review: f4fc-2-review193 (PR comment); its two blocking findings fixed before merge.

---

## v0.78.3 -- The settings sync no longer asks about a setting whose keys are only in another order (2026-12-08)

Not tagged. PR #192 (merge commit bdfc3713) from branch `fix/7141-21-settings-key-order` (mission 7141-21-aitools-run of viewsesh session 64a39e81, debugging the `aitools` run the commander ordered: "run a mission to run aitools, skip on the claude.md prompt question, check logs, debug on a loop if necessary").

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `sync_managed_json` / `Sync-ManagedJson` compared a settings.json value with its `profile.json` mirror by `JSON.stringify`, so an object with the same keys and values in another order counted as different. On this Mac every `aitools` run asked about `autoMode` (settings.json keys `allow, soft_deny, environment`, profile.json `environment, allow, soft_deny`, values identical) and, when skipped, left a yellow `claude settings` line; a non-interactive run would have rewritten an unchanged value and warned. The comparison is now a deep equality that ignores object key order and keeps array order. Both twins carry the same node script |

**Verified on:** macOS. `tests/logging/test-logging.sh`: 144 passed, 0 failed (two new cases: key order only -> `unchanged`, no warning, file not rewritten; a nested difference -> still one overwritten leaf); the key-order case fails without the fix. `test-menu-choice.sh` 90, `test-hookin.sh` 31, `test-profile.sh` 748, `test-claude-mdm.sh` 33 passed. The PowerShell twin was exercised with macOS pwsh on the same two cases (`unchanged W=0`; `updated W=1`); `tests/logging/test-logging.ps1` gains the same cases and runs in the Windows CI job. The fixed sync on copies of this Mac's settings.json and profile.json: `adopts=0 deprecated=0 decisions=0`, unchanged.

---

## v0.78.2 -- The prompt-turn checklist re-reads every file in context and answers questions about one from context (2026-12-08)

Not tagged. PR #191 (merge commit eda7f13c) from branch `docs/7141-21-prompt-turn-context` (mission 7141-21-aitools-run of viewsesh session 64a39e81). The commander's own edits to items 1 and 1.2 of `shared/rules/prompt-turn.md`, left uncommitted in the main checkout by v0.78.1; commander, 2026-12-08: "those edits are mine. commit them in a new pr." A PR, not a direct push to main: the push to main for v0.78.1 was refused by a permission check.

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/rules/prompt-turn.md` v1.2: item 1 re-reads "every file in context" as well as the whole conversation; item 1.2 adds "If asked a question about a file in context, answer from context, not a tool call." `reference/prompt-turn-checklist.md` v1.22 mirrors both in item 1 (its scope: "A change to an item goes to this file and to the rule") |

### Documentation

| # | Change |
|---|--------|
| 2 | v0.78.1 below said "Direct commit to main"; it shipped as PR #190 (merge commit 90843e27) because the push to main was refused by a permission check. Corrected |

**Verified on:** documentation only; no script changed. The fenced block is still plain ASCII with no double quotes or backslashes (checked by script). Takes effect in a session once `aitools` deploys the rule to `~/.claude/rules/` and `~/.cursor/rules/`.

---

## v0.78.1 -- The prompt-turn checklist runs at every turn, and as the last step before ending one (2026-12-08)

Not tagged. PR #190 (merge commit 90843e27), meant as a direct commit to main under the commander's order of 2026-11-15 for `shared/rules` ("do it yourself for any and all shared/rules and shared/skills, dont use worktrees, edit in place, when done, commit and push to main branch"); the push to main was refused by a permission check. Made from a worktree because the main checkout holds uncommitted edits to the same rule (items 1 and 1.2), which were not part of it (they ship in v0.78.2). Commander, 2026-12-08 (viewsesh session 64a39e81): "i want to change the rule so that it is written to be applied more broadly, not just at user prompt turns, but at every turn where an agent is about to end its turn, its last agentic turn should always be to run through that checklist".

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/rules/prompt-turn.md` v1.1 and `reference/prompt-turn-checklist.md` v1.21: a turn is everything an agent does from the event that starts it (the commander's prompt, a background-task notification, a delegate's message, a scheduled wakeup, a delegation prompt) until it ends it, and the checklist runs at every turn. New items 12.8 (end gate: a pass through items 1 to 12 is the last step before ending any turn) and 12.9 (continue: never end with an unblocked next step of the standing plan announced instead of started), with a NO-GO line; the item 12 REPORT line now says why the turn ends |

**Verified on:** documentation only; no script changed. The fenced block is still plain ASCII with no double quotes or backslashes. Takes effect in a session once `aitools` deploys the rule to `~/.claude/rules/` and `~/.cursor/rules/`.

---

## v0.78.0 -- The end-of-run panel lists each warning and error once, every error with its reason; every script logs through aitools-lib (2026-11-16)

Not tagged. PR #184, branch `fix/summary-warn-reporting`, plan `plans/summary-warn-reporting.md` v4.5 (session a9074793-c, mission 5899-6). Commander, 2026-11-15: "node.js, claude code, and some of the managed claude artifacts show as yellow warning in the summary but i dont see a reason why? also if they are yellow, the summary should state what went wrong"; "build-deploy.sh and all other scripts should be using the helpers to write their log entries"; "can we change the spec to capture the reason for errors?". Fixes #186, fixes #185, refs #187 (unified logging roadmap: filed, not implemented).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | A tool with no problem showed yellow with only its version (`node.js`, `claude code`, `claude rules`, `claude skills` in the reported run): `write_summary` / `Write-Summary` turned an OK row into WARN whenever the script's warning count was above 0, and the relay added a child's warnings to its parent's count. Warnings logged after a row was written never showed (`setup-cursor-ide-mcp`'s two). A tool's OK record is now never recoloured; each warning and error is its own record, written once where it is logged; a tool with one moves from green to yellow or red. The PowerShell entry points no longer write two records for one deploy-harness failure, or an ERROR plus a WARN for an abort |
| 2 | Medium | Red lines said which step failed, not why (`brew install failed`, `script failed (exit 1)`); the cause reached only deploy.log, or nothing captured it. Every error is now `<what>: <reason>`, and a failed child's line carries its own stderr (`setup-crash.sh failed (exit 3): boom`) |
| 3 | Medium | #186: `setup-cursor-ide-mcp.sh` ran `agent mcp remove`, which the Cursor CLI does not have: every run failed (`too many arguments for 'mcp'`), vercel and webflow stayed enabled on macOS and Linux, and two warnings were logged. It now runs `agent mcp disable`, as the `.ps1` and the Cursor docs; a failure is one warning with the CLI's output as reason |
| 4 | Medium | #185: `setup-go.sh` warned on every run that Go's bin directory was not on PATH, with an escaped `export PATH="$GOPATH_BIN:$PATH"` and an ACTION, because the managed PATH block added `$HOME/go/bin` only once it existed. The block's Go line is now `export PATH="$PATH:${GOPATH:-$HOME/go}/bin"`, unconditionally; setup-go logs the session PATH addition at info. No zsh change; the `.ps1` twins are unchanged |
| 5 | Medium | Found along the way: `setup-user-hooks.sh` under `--force` could never repair a corrupt settings.json (node crashed on the re-parse), and the script wrote the merged settings.json without a backup and validated it only after writing (now validated, backed up, then written); `setup-modal.ps1` took `Repair-UvToolEnv`'s "not applicable" as repaired; `build-deploy.sh` discarded the PowerShell parse errors of the generated scripts on Windows |

### New features

| # | Change |
|---|--------|
| 6 | Helpers in `aitools-lib.sh` / `.ps1`: `write_warn TOOL TEXT`, `write_action TOOL TEXT ACTION` (one warning that says what to do, plus its ACTION: `not authenticated -- run: vercel login`), `write_error TOOL WHAT REASON`, and `error_reason OUTPUT EXIT_CODE`, which takes the reason from captured output (build-failure signature, exception, error marker, last non-warning line, `exit <N>`, `no output (exit <N>)`); PowerShell `Write-AitWarn`, `Write-AitAction`, `Write-AitError`, `Get-AitErrorReason`. `log_warn` / `log_error` record under the script name. `write_summary` takes only OK, DETAIL and ACTION: `WARN` / `ERROR` are retired, and any other category is one warning, not a record |
| 7 | The relay (`run_child_relayed`, `Invoke-ChildRelayed`, new `Invoke-NativeRelayed`): a failed child is one error of the parent, recorded only when the child recorded none, its reason from the child's stderr; an abort is recorded once, also after the child warned (deploy-harness's as a warning); a child's warnings stay the child's. Options `--summary-tool`, `--abort-warn`, `--no-mirror`, `--quiet`; only the outermost relay mirrors to deploy.jsonl. `run_relay_sync` / `Invoke-RelaySync` and `summary_begin` / `summary_end` (`Start-AitSummary` / `Complete-AitSummary`) move into the library |
| 8 | The panel has four sections: green (tools with an OK record and no warning or error), yellow (every warning, in log order), red (`<name> <what>: <reason>`), purple (ACTION lines, each once). Identical lines collapse with `(xN)`; yellow and red text is cut at 70 code points (an error's WHAT is cut first, so the reason survives), at most 20 lines each, then `+N more in deploy.log` |
| 9 | `tests/replay/test-replay.sh` replays the reported run on a pseudo-terminal through the real relay (the real `setup-user-claude.sh` review menu, `gh auth login` on the terminal, a crashing child) and checks the panel line by line |

### Improvements

| # | Change |
|---|--------|
| 10 | Every bash and PowerShell script under `scripts/` logs through aitools-lib: the setup scripts, the entry points (`aitools`, `aitools.ps1`, `aitools user init`), the installers, `deploy-harness`, `aitools-profile`, `build-deploy.sh` (its `blog*` functions and its generated code), `build-package.sh` and the helper scripts. No script defines a logging function or appends to a log or the run summary file; `logging.md` 8.1 lists the exceptions. The entry points' console-only warnings (profile.json, the session-archive hint) are recorded; `~/.aitools/run-summary.txt` and `AITOOLS_SUPPRESS_SUMMARY_DISPLAY` are gone |
| 11 | Demoted to info: a step the user asked for that completed as asked (a plain `--force` overwrite), and a consequence error after a failed step (one cause, one red line). Skips and `--force` steps that lose data stay warnings (`claude.md` stays yellow). `build-deploy`'s 25 per-script Intune size warnings are one warning per limit, each script a detail line in deploy.log |
| 12 | Severity follows the standards: an upgrade that fails while a working version is installed is yellow and exits 0 (datadog, gh-cli, go, pandoc, rust, typst, uv, vercel cli; was red, exit 1); a tool left unusable is red (Scoop Go not on PATH, a shadowed python, Claude Code not on PATH after install on Windows; was yellow) |
| 13 | `check-script-compliance` (both twins, strict): step 13 (no category change in `write_summary`, a reason on every `write_error`, no relay touching the warning count, no `write_summary WARN` / `ERROR`), new step 14 (no log writer outside the library and the 8.1 exceptions), steps 3 and 12 updated |

### Documentation

| # | Change |
|---|--------|
| 14 | `reference/logging.md` v2.0-v2.4, section 8: terms, writers and their exceptions, each helper's effect on deploy.log, counts and records, the rules (recorded at the source, children and aborts, every error's reason, what is a warning), the run summary file format and the panel grammar as generalized templates, state and events |
| 15 | Script standards (`.claude/rules/script-standards.md`, `reference/script-standards-detail.md`, Cursor twin): when to use each helper; the 30-character limit is for OK status text only; the old pairing rules (ACTION with `log_warn`, `log_error` with `write_summary ERROR`) are superseded. Aligned with section 8: `interactive-menus` and `managed-file-deployment` (rules, Cursor twins, reference), `tool-support-decision-tree.md`, `harness.md`, `managed-context.md`, `managed-configuration.md`, `artifact-manifests.md`, `ait-shellintegration.md` (the Go line), `cross-platform-detail.md`, `smoke-test-pattern-detail.md`, `plan-execution-detail.md`, `framework-managed-file-deployment.md`. Tool registry: `agent mcp disable` applies to the project (git root) of the current directory |

### Files created

| File | Purpose |
|------|---------|
| `tests/replay/test-replay.sh`, `tests/replay/fixtures/` | The reported run replayed on a pty, panel checked against `logging.md` 8.5 (CI: macOS bash 5 and /bin/bash 3.2, Linux) |
| `tests/check-script-compliance/test-logging-spec.sh` / `.ps1` | Compliance steps 3, 12, 13, 14 on planted scripts, strict and report mode |
| `tests/logging/fixtures/summary-cases.txt`, `tests/logging/fixture-runner.ps1` | One fixture of records and panel lines (cases L1-L34) run by the bash and PowerShell logging suites |
| `plans/summary-warn-reporting.md` | The plan this release executes (v4.5) |

Unchanged, covered by #187: the hooks, the Python tools, the Perl helpers, `shared/shell/aliases.*` and `checks.log`.

**Verified on:** macOS: all 40 `tests/*/test-*.sh` suites exit 0 under an isolated HOME (bash 5.3); the logging, replay and logging-spec suites also under /bin/bash 3.2. CI on PR #184 green on macOS, Linux and Windows (the `.ps1` suites) at `8ca76263` (run 43796330179). An end-to-end `aitools install` under an isolated HOME with stub tools and a forced pandoc failure draws the four-section panel as specified; `build-deploy.sh` (52 scripts, the new library inlined, one warning per Intune limit) and `build-package.sh all --dry-run` pass under an isolated HOME.

---

## v0.77.26 -- /handoff v2.1: the session agent writes the handoff itself and prints it in the terminal, with no delegates or artifacts unless asked; Claude Code compaction recorded as item #36 (2026-11-15)

Not tagged. Two direct commits to main from the main checkout, on the commander's order (session a9074793-c, 2026-11-15): "do it yourself for any and all shared/rules and shared/skills, dont use worktrees, edit in place, when done, commit and push to main branch". Orders for the skill: "change handoff skill so that the handoff happens at the terminal just like we did in this round and is not delegated" (v2.0), then "unless otherwise asked to do so, handoff skill should not produce any delegates or artifacts" (v2.1). On the dotprofile copy of the delegation rule: "the dotprofile handoff file is legacy, we working only off the one in shared/rules/ now".

### Improvements

| # | Change |
|---|--------|
| 1 | `shared/skills/handoff/SKILL.md` v2.0: the session agent writes the handoff itself, in its own context, and prints it in full in the terminal. No step is delegated (the v1 S2 audit, S2 assessment, S3 writer, Verifier and amendment subagents are retired); the agent reviews it against the same 9 criteria and says it was not independently verified. Before a `/compact` the handoff is the last reply. A file (`.aitools/channel/handoffs/`) is written only when the commander asks for one. New sections: "Harness support" (tested on Claude Code 2.1.325, macOS; Cursor CLI, IDE and cloud agents not yet tested), "Rules", "After `/compact`: the accepting agent", "When the commander asks for a file or a delegate" |
| 2 | `/handoff` v2.1: no delegates and no artifacts (no handoff file, scratch file or commit) unless the commander asks; the accepting agent's transcript check reads the search output in the tool result instead of saving it to scratch; a delegate he asks for (e.g. a verifier) is launched under `/delegate` with the full draft. The same wording replaces "never delegated" in `shared/rules/delegation.md`, `shared/skills/delegate/SKILL.md`, `reference/tool-ops-claude-code.md` and the governed terms `handoff` and `delegating agent` |

### Documentation

| # | Change |
|---|--------|
| 3 | `reference/tool-ops-claude-code.md` item #36 (HIGH) and section "Compaction and the Terminal Handoff": after `/compact`, Claude Code kept the last reply (the handoff) word for word after its summary and summarised everything before it; the resumed session confirmed it against the transcript. Marked Claude Code only: other harnesses are not tested and may behave differently. `/compact` added to "Session Management Commands", the 2.1.325 release-notes watch and the cross-references; the next free item number is after #36 |
| 4 | `shared/skills/tool-ops/SKILL.md`: a lookup row for item #36 |
| 5 | References to how a handoff works now say it is printed in the terminal, written by the session agent, a file only on request, tested on Claude Code and not yet on other harnesses: `shared/rules/delegation.md` and `shared/skills/delegate/SKILL.md` (cross-reference "Handoff delegations" -> "Handoffs"), `shared/rules/scratch.md`, `shared/skills/scratch/SKILL.md`, `shared/skills/aitool-continue/SKILL.md` (where to find a terminal handoff), `.claude/rules/aitools-workspace.md` (`channel/handoffs/` row), and the governed terms `handoff`, `situation assessment` (the `/handoff` step is now step 2) and `delegating agent` (`/glossary`) |
| 6 | `shared/rules/delegation.md` is the only maintained delegation rule; the dotprofile `claude/rules/delegation.md` is legacy (commander, 2026-11-15). Pointers that called the shared rule "a copy of the dotprofile" now say so: `shared/skills/delegate/SKILL.md` (cross-references), `reference/rules.md` v1.5 (sections 4 and 10), `reference/tool-ops-claude-code.md` item #26 |

**Verified on:** macOS (Claude Code 2.1.325). Documentation and skill text only; no script changed. Not tested: the handoff on Claude Code for Windows, Claude Code web, and every Cursor harness.

---

## v0.77.25 -- No pipefail script, hook or test suite ends a pipeline in a reader that exits early; compliance step 7 fails on every such reader (2026-11-15)

Not tagged. Branch `fix/fa81-02-tests-pipes`, mission fa81-02-tests-pipes (session 87795dc3). Commander, 2026-11-15: "24-2) sure 24-3) yes 27-1) yes the fallback should fail and it should be logged and work should stop right?"; RFI fa81-02-1 (the `head` sites are in `scripts/` and `shared/hooks/` too): "32) yes it should, and it should expand the scope of the tests to include this test case. do it in one PR".

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | 136 pipelines under `pipefail` ended in a reader that stops before its input ends, so the writer could die of SIGPIPE (141) and the pipeline fail although the reader found its match: `grep -q` (81 sites in 16 test suites), `head` (40: 6 in suites, 30 in `scripts/`, 4 in `shared/hooks/`), perl `exit` in a `-n` loop (15: `aitools-lib.sh` 8, `build-deploy.sh` 2, `setup-user-config.sh` 1, the `test-lib` Git Bash driver 4). Fix forms, each reading to the end: `grep PATTERN >/dev/null`; `sed -n '1p'` / `'1,Np'`; perl `next if $done; if (/RE/) { print; $done = 1 }`, `END { exit($f ? 0 : 1) }` or `-0777`. Same output and status. On Git Bash, `seq 1 300000 \| head -n 1` exits 141 in 20 of 20 runs under `pipefail`; every fix form 0 of 20 |
| 2 | High | `validate_ai_merge_output` (`aitools-lib.sh`): checks 2 (code fences) and 3 (refusal text) were `perl -ne 'exit 0 if /RE/; END { exit 1 }'`; perl runs `END` after `exit` and the `exit` inside `END` sets the status, so they never rejected anything. With the `END { exit($f ? 0 : 1) }` form they reject as `Test-AiMergeOutput` in `aitools-lib.ps1` does. On macOS and Linux an AI merge whose result has a line starting with three backticks is now rejected, as on Windows (RFI fa81-02-2). Check 1 reads its line with `perl -0777`; an empty first line is no longer "conversational" (the length check rejects empty output), as in the PS1 twin |
| 3 | Low | `build-deploy.sh`: the payload-sha and `cursor.cli.model` checks passed an empty value (perl `-n` ran no line and exited 0); with `-0777` an empty value fails them |
| 4 | Medium | `tests/os-guards/test-os-guards.ps1`: no fallback to Git for Windows' bundled perl. It runs `check-lib.ps1`'s Strawberry Perl PATH block, takes the perl on PATH, prints `perl: <path>`, and without perl writes one FAIL naming the tool and the fix and exits 1 before any case (cross-platform.md "Git Bash PATH shadowing": "no fallback to bundled versions"). `tests/profile/test-profile.ps1` keeps Git's perl on purpose: `aitools-json.pl` runs under Git Bash's perl in production (`build-deploy.sh`) |

### Improvements

| # | Change |
|---|--------|
| 5 | `check-script-compliance` step 7 fails on every early-exit reader -- `grep -q` / `-l` / `-L` / `-m` (and the long forms), `head`, perl `exit` / `last` outside `END` -- in `scripts/`, `scripts/githooks/`, `shared/hooks/` and now `tests/` (with `tests/lib/platform-lib.sh` and `tests/hooks/hook-test-lib.sh` as libraries), listing `file:line(reader)`. grep options are read word by word: `grep -- -q` and `grep -e -q` pass, `grep -q"a"` and `grep "-q" a` fail (PR #168 review note 4). The step 7 suite is excluded (it plants the bad forms) |
| 6 | `tests/check-script-compliance/test-step7-grepq.sh`: a bad and a fixed case for each reader, in `scripts/` and `tests/` and a test library, the review-note edge cases, and case D running the sed and perl fix forms 20 times each (and the `head` race, info only) |

### Documentation

| # | Change |
|---|--------|
| 7 | `reference/script-standards-detail.md` "Pipelines into grep -q under pipefail": the readers table with a fix form for each, why `sed -n` for `head`, perl's `END`-after-`exit` rule, what is not affected, the widened step 7. The rule paragraph in `.claude/rules/script-standards.md` (and its Cursor twin) and post-push checklist step 23 name every reader |

Left: `scripts/aitools` (no `pipefail`: the pipeline's status is the reader's) keeps 3 `grep -q`, 2 `head` and 1 perl `exit` reader.

**Verified on:** Windows 11 (native pwsh 7.6, Git Bash 5.3): `bash -n` on every touched `.sh`; the pwsh parser on the two touched `.ps1`; `test-os-guards.ps1` 69/0 and its no-perl negative case; `test-lib.ps1` 201/0/1; the cross-platform suites `test-build-deploy-backup.sh` 24/0, `test-workflow-delegation-guard.sh` 74/0/1, `test-setup-pywinpty.sh` 31/0/2, `run-hook-tests.sh` (all four pass); hook smoke cases; `build-deploy.sh` under an isolated HOME into a copy of the dotprofile (25 generated scripts carry the library fixes); the step 7 scanner over the tree (no site) and a local emulation of its suite (59/0). macOS and Linux (bash 5 and `/bin/bash` 3.2): CI.

---

## v0.77.24 -- The adversarial workflow-guard timing case gets the 250 ms hard limit on macOS (2026-11-15)

Not tagged. Branch `fix/fa81-05-wdg-timing`, mission fa81-05-wdg under fa81-05-merge-queue (session 87795dc3). Commander, 2026-11-15, answering RFI fa81-55 (give the adversarial case the stress case's rule: WARN at 100 ms or more, FAIL only at the 250 ms hard limit): "55) yes".

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `tests/hooks/test-workflow-delegation-guard.sh`: the timing case "adversarial 476 KB 'name prefix x.md' prompt" FAILed on the GitHub macOS runner at 100-107 ms (run 43668923612: 100 ms; run 43674468619: 107 ms on `/bin/bash` 3.2, then 103 ms on bash 5 on the rerun; each `FAIL adversarial 476 KB 'name prefix x.md' prompt: <n> ms (>= 100)`), turning main and the queued PRs red. Its `timing` call now passes `250` as the hard limit, the one the stress case already has: on macOS 100-249 ms is a counted WARN and 250 ms or more still FAILs; on Linux and Windows Git Bash nothing changes (advisory). The comment above the call gives the observed times and the reason. The hook and its 100 ms budget (spec v1.1 section 9) are unchanged |

**Verified on:** Windows 11 (Git Bash): `bash -n` on the test; the whole test suite in Git Bash; `scripts/check-pre-commit.ps1`. macOS and Linux (bash 5 and `/bin/bash` 3.2): CI.

---

## v0.77.23 -- One versioned harness-DB schema (version 4) and doctrine-based intelligence types (2026-11-15)

Not tagged. Branch `feature/fa81-04-intel-schema`, mission fa81-04-intel-schema (session 87795dc3). Commander, 2026-11-15: "43) dont file incident. launch mission to fix this. mission to figure correct schema and give it version number. have this mission decide on rfi 44 as well."; then "i kind of like findings over insights ... perhaps can carry third element 1cause/2effect/3suggestion"; then "46) yes" (the AAR's middle node is `findings`).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `reference/harness-db-schema.sql` had drifted from `scripts/harness-db.py`: the command-channel tables `commander_directives` and `commander_feedback` (and their indexes) existed only in the script, added in `8a5e869` (2026-03-25, a commit titled "Harvest 49 session artifacts"), and the `delegation_log` index had a different name. The script is now the single source of truth and the .sql is generated from it (`harness-db.py schema --output reference/harness-db-schema.sql`); `tests/harness-db/test-schema.py` fails when they differ |
| 2 | Medium | `schema_version` recorded only the version a DB was created at (`ensure_schema` inserted a row only into an empty table): the live `harness.db` said 2 while the code was at 3. Every migration now records its version row; a DB newer than the script gets a warning and is left alone |

### New features

| # | Change |
|---|--------|
| 3 | Schema version 4. Intelligence types, one set for both tiers: observation, fact, assumption, finding, operational learning, proposal, rfi (`INTELLIGENCE_TYPES`); the harness DB also keeps decision, commander_directive, rule_change, framework_change. `finding` is now the analysis type, with `criteria`, `cause`, `effect`, `suggestion` columns; the SALUTE FINDING is retired (an observation with a severity; the message type is `spotrep`); `ol_entry` is `operational_learning`. New provenance and judgement columns on session observations and knowledge items: `attributed_to` (session), `source_kind`, `source`, `quote`, `confidence`, `refs` (session), and severity on knowledge items |
| 4 | Forward-only, idempotent migration from schema 3 (`ensure_schema`, `migrate_v4`): tables whose CHECK sets changed are rebuilt in one transaction with foreign keys off, row counts and AUTOINCREMENT sequences kept, foreign keys checked; v3 values are remapped by rule (`ol add`'s signature becomes operational_learning, other findings become observations, `legacy_category` / `legacy_item_type` keep the old value). Commands that write to an older DB (`ol add`, `observation add`, `decision add`, `incident add`, `directive add`/`ack`, `log`, `knowledge add`, `session start`, `init`) migrate it first; the list and search commands never migrate (`ol list` reads a v3 DB by the same mapping rule; `directive poll`, which acknowledges directives, does not migrate either: v4 did not change `commander_directives`), and `directive add` no longer creates its own CHECK-less copy of `commander_directives` |
| 5 | `harness-db.py schema [--output]` prints the canonical DDL. `observation add` takes every intelligence type and `--confidence`, `--criteria`, `--cause`, `--effect`, `--suggestion`, `--refs`, `--attributed-to`, `--source-kind`, `--source`, `--quote`; `ol add` and `knowledge add` take the provenance options. `log --type` is `sitrep` or `spotrep` (`finding` is refused). `ol list` lists category `operational_learning` (before: `fact` and `finding`) |

### Documentation

| # | Change |
|---|--------|
| 6 | `reference/framework-intelligence-types.md` (new, v1.0): the doctrine read (JP 2-0, FM 2-0, FM 1-02.1, JDP 2-00 with the NATO grading system, GAO Yellow Book), quoted with URLs; the doctrine-to-type mapping; the decided types with fields, lifecycle and origin; the RFI 44 decision; the migration rule. Registered as framework "Intelligence types" |
| 7 | Glossary: new terms intelligence type, fact, finding (the analysis type), proposal, SPOTREP, SITREP; `insight` deprecated (`replacedBy: finding`); `observation` widened from an incident field to an intelligence type; `assumption` no longer says a falsified assumption "becomes a finding"; `operational learning` sits under the AAR's `findings` node; the `intelligence` source names where RFC 0005 v3 lives (nobul-tech/nobulai-tools `f408790`) |

### Files created

| File | Purpose |
|------|---------|
| `reference/framework-intelligence-types.md` | Intelligence types and their doctrine |
| `tests/harness-db/test-schema.py` | Schema single-source check, value sets, v3 -> v4 migration, CLI end to end |
| `tests/harness-db/fixtures/harness-db-v3-session.sql`, `harness-db-v3-harness.sql` | Frozen schema-3 DDL for the migration test |

**Verified on:** Windows 11 (Python 3.14): `tests/harness-db/test-schema.py` 12/12 and `test-delegation-score.py` 14/14; migration of copies of the 10 live DBs (1 harness, 9 session): every row count kept, schema_version +1 row, migrated shape equal to a fresh v4 DB, second run a no-op. Linux and macOS: CI.

---

## v0.77.22 -- The pre-commit checklist's line-ending command works on Linux and Windows (2026-11-14)

Not tagged. Branch `docs/m7-precommit-sed`, mission M7-Ckl under M7-Sweep (session 87795dc3), item 5c. Commander, 2026-11-14: "launch mission go fix them, dont bother filing incidents, check to see if these were already fixed by the other running missions first, if not do it".

### Documentation

| # | Change |
|---|--------|
| 1 | `reference/pre-commit-checklist.md` step 4 (Line endings): the manual fix is `PERLIO=:perlio perl -pi -e 's/\r$//' <file>` (macOS, Linux, Git Bash) and `$env:PERLIO = ':perlio'` then `perl -pi -e 's/\r$//' <file>` (PowerShell), replacing `sed -i '' 's/\r$//' <file>`, which is BSD-only: GNU sed (Linux, Git Bash) takes `''` as the script and exits 2. A one-line warning says Strawberry Perl without `PERLIO=:perlio` leaves the CRLF and exits 0, with a pointer to `reference/cross-platform-detail.md` "Strawberry Perl text mode". The step now says what it checks (a CR in the working-tree copy of a staged `.sh`; the `.ps1` twin: CRLF) and that `--fix` / `-Fix` converts CRLF to LF and stages the file again. The unverified "the Write tool on macOS produces CRLF" is dropped (it did not reproduce on Claude Code 2.1.307; tool-ops item #10) |

**Verified on:** Windows 11 (Git Bash: GNU sed 4.9 exits 2 on the old command; Git perl 5.42.3 and Strawberry Perl 5.42.0 with `PERLIO=:perlio` turn a CRLF `.sh` into LF, Strawberry without it leaves CRLF; PowerShell 7 with Strawberry Perl, same results; a scratch repo with this repo's `.gitattributes` stores a staged CRLF `.sh` as LF and leaves the working copy CRLF). Not run on macOS or Linux.

---

## v0.77.21 -- Incident #180: an orchestrator re-asked the commander an RFI he had already answered (2026-11-14)

Not tagged. Branch `docs/38dc-28-rfi-repeat-rca`, mission 38dc-28 under M6-Polish (session 87795dc3). Commander, 2026-11-14: "launch a mission to 1) file this as incident 2) use the investigate skill and other skills to determine RCA of why you asked me when i had previously given answer." Documentation only; no harness behaviour changes.

### Documentation

| # | Change |
|---|--------|
| 1 | Incident #180 filed (`registries/incidents.json`, medium): M6-Polish relayed its delegate's RFI 38dc-19-1 to the commander as RFI 38dc-11 (Windows OS guards on `bootstrap.ps1` and `hh.ps1`), which his answer 1 ("ps1 on windows") had already decided; answers 5 and 7 had applied it to the same exemptions row. Root cause: the check-before-asking steps (CLAUDE.md "The process", prompt-turn checklist items 1 and 4) faded, and nothing records or enforces them. There is no ledger of the commander's answers, `/delegate` "Verifying what comes back" has no open-questions step, and no hook looks at RFI text. The same question had reached him earlier in RFI 38dc-7, and RFI 38dc-5 had the same shape |
| 2 | GitHub issue #171 records the root cause, the timeline with transcript locations, the barrier analysis and the proposed preventive changes: prompt-turn checklist items 4-5, a `/delegate` open-questions step, a session RFI ledger, and an observe-mode Stop/SubagentStop RFI hook |

### Files created

| File | Purpose |
|------|---------|
| `.aitools/channel/handoffs/2026-11-14_87795dc3-missions/38dc-28/38dc-28-report.md` | The full RCA (v1.2): the commander's answers verbatim, timeline, 5 Whys, Swiss cheese analysis, other instances, preventive actions with a barrier replay |

**Verified on:** Windows 11 (documentation only; `check-pre-commit.ps1` and `check-pre-push.ps1`).

---

## v0.77.20 -- standing-order-guard keeps blocking when its log directory cannot be written (2026-11-14)

Not tagged. Branch `fix/m7-sog-log-failsafe`, mission M7-Hook under M7-Sweep (session 87795dc3). Commander, 2026-11-14: "25) launch mission go fix them, dont bother filing incidents, check to see if these were already fixed by the other running missions first, if not do it".

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `shared/hooks/standing-order-guard.sh` (PreToolUse, every Bash call) ran `mkdir -p "$LOG_DIR"` under `set -e` with no guard. When `~/.aitools/logs` could not be created (for example `~/.aitools` a regular file) the hook exited 1 on every call with `mkdir: cannot create directory ...`; Claude Code treats exit 1 as a non-blocking hook error, so a violating command such as `git status && git log` ran: the hook failed open. The observe-mode append in `violation()` was unguarded the same way (an unwritable log, or one that is a directory, turned an allow into exit 1; reached only in observe mode, and every check is at enforce today). Both writes are now fail-safe (`reference/logging.md` section 5): `mkdir -p "$LOG_DIR" 2>/dev/null \|\| true`, and the append in a `{ ...; } 2>/dev/null \|\| true` group, as `_aitlib_log_append` does. No mode variable, matching logic or message changed: exit 0 for a clean command and exit 2 with the same reason for a violation, whether the log directory is usable or not |
| 2 | Low | The session telemetry append in `emit_hook_event` (`printf ... >> "$_SESSION_DIR/events.jsonl" 2>/dev/null \|\| true`) kept its exit code, but a redirection's own error is printed before a later `2>/dev/null` applies: when `events.jsonl` could not be written (for example a directory) the shell's `Is a directory` line went to stderr ahead of the block message, and a clean command that reached the final allow printed it too. It now uses the same group form, so stderr carries only the block message |

### Improvements

| # | Change |
|---|--------|
| 3 | `tests/hooks/test-hooks-smoke.sh`: 14 new standing-order-guard cases. With `~/.aitools` a regular file: a clean command exits 0 with no output; `&&` exits 2 with the usual reason and no mkdir error. With a temp copy switched to observe (`MODE_AND` only): a writable log gets the `[WOULD-BLOCK]` line and exits 0; a log path that is a directory, and an uncreatable log directory, exit 0 with no output. In a temp git repo whose `.scratch/.current-session` names a session dir: a writable `events.jsonl` gets the `hook_fire` event; with `events.jsonl` a directory a clean command exits 0 with no output and `&&` exits 2 with stderr exactly the block message. Against the old hook 8 of them fail |

**Verified on:** Windows 11 (Git Bash 5.3): hook-rollout pre-deploy verification before and after (`bash -n`; clean exit 0; `&&` exit 2) with a writable HOME, with `~/.aitools` a file (before: exit 1 and 1; after: 0 and 2) and with an observe copy whose log path is a directory or uncreatable (before: exit 1; after: 0); with `events.jsonl` a directory the old hook printed `line 78: ... events.jsonl: Is a directory` before the block message, the new one only the message; the whole `tests/hooks` suite before and after (smoke 44 -> 58 passed, the other suites unchanged). Linux and macOS (bash 5 and `/bin/bash` 3.2): CI.

---

## v0.77.19 -- The pywinpty pin covers the Windows ARM64 (win_arm64) wheels (2026-11-14)

Not tagged. Branch `fix/m7-pywinpty-arm64`, mission M7-Pty under M7-Sweep (session 87795dc3), item 9 of M7-Sweep. Commander, 2026-11-14, answering RFI fa81-21a ("No hashes for the Windows ARM (win_arm64) wheels ... Suggest: add the hashes when an ARM Windows machine appears"): "21a) add hashes".

### Improvements

| # | Change |
|---|--------|
| 1 | `scripts/requirements-pywinpty.txt` pins the sha256 of the 8 pywinpty 3.1.2 win_arm64 wheels (cp310, cp311, cp312, cp313, cp314, cp314t, cp315, cp315t) beside the 8 win_amd64 ones (16 hashes, was 8; the sdist stays unpinned), and its `# wheel-tags:` line lists the matching `cpXY[t]-win_arm64` tags, so `setup-pywinpty.ps1` installs on a Windows on ARM64 CPython instead of reporting WARN "no wheel for cp3XY-win_arm64". Every digest was read from the PyPI JSON API (https://pypi.org/pypi/pywinpty/3.1.2/json) in a browser on 2026-11-14 and compared with the pin digit by digit by script; the 8 win_amd64 hashes still match. No script changes: `setup-pywinpty.ps1` already accepted `win_arm64` tags and builds the interpreter tag from `sysconfig.get_platform()` (`win-arm64` on ARM64), and `build-deploy.sh` embeds the whole pin |

### Documentation

| # | Change |
|---|--------|
| 2 | `reference/evaluations/pywinpty-windows-2026-11-13.md` v1.4: the v1.4 changelog, section 6 "Pin coverage (v1.4)" (the 8 win_arm64 wheels, their sha256 and upload times, the comparison, what was and was not verified), unknown 5 (ARM64 runtime), the statements that said win_arm64 is not pinned |

**Verified on:** Windows 11 x64 (pwsh 7.6, Git Bash 5.3.15): hashes from the PyPI JSON API read in a browser, 16 of 16 equal to the pin by script; `tests/pywinpty/test-setup-pywinpty.ps1` 54 passed, 0 failed, 0 skipped (a real cp314 win_amd64 install from the 16-hash pin, the MDM copy with the embedded pin, the uv-managed `--target` path); `tests/pywinpty/test-setup-pywinpty.sh` 31 passed, 0 failed, 2 skipped (the build embeds 16 hashes); a fake interpreter reporting `cp314-win_arm64` gets the hash-pinned pip command. **ARM64 not runtime-verified**: no ARM64 Windows machine; CI and the workstation are x64, so no win_arm64 wheel was downloaded, installed or imported.

---

## v0.77.18 -- A private account address redacted from tracked text files (2026-11-14)

Not tagged. Branch `docs/m7-redact-email`, mission M7-Priv under M7-Sweep (session 87795dc3), item 7 of M7-Sweep. Commander, 2026-11-14: "25) launch mission go fix them, dont bother filing incidents, check to see if these were already fixed by the other running missions first, if not do it".

### Documentation

| # | Change |
|---|--------|
| 1 | The commander's secondary Google account address is replaced with `<secondary Google account>`, and its path-sanitized form (in `~/.claude/projects/` directory names) with `<secondary-Google-account>`, in the five tracked text files that held it: `.aitools/channel/handoffs/2026-10-21_360aa8f3-8-missions/S2-Layout/inventory2.txt` (2), `harvesting/2026-03-22_6_40agent-human-messages.md` (2), `harvesting/2026-03-29_session-fbf7decb-9_1bc9fd30-full.md` (7), `harvesting/2026-03-29_session-fbf7decb-9_f078fb16-session.md` (2) and `plans/user-repo-and-session-hooks.md` (1). No other byte changes. Four archives and git history still hold it: `harvesting/2026-10-29_session-ma-fci_main.tar`, `..._ma106_main.tar`, `..._ma106_merged.tar` and `..._mg108_tree.tar` (the two other archives of that date, `..._rccode_main.tar` and `..._rccode_pr106.tar`, hold no occurrence); nothing is rewritten |
| 2 | Decision memo for the commander: every location of the address (files, lines, the commits that added it, the `.tar` members), what remains after this change, what a history rewrite and a `.tar` replacement would involve (GitHub's procedure quoted from docs.github.com), a recommendation, and counts of other personal data in tracked files (not edited) |

### Files created

| File | Purpose |
|------|---------|
| `.aitools/channel/handoffs/2026-11-14_87795dc3-missions/M7-Sweep/M7-Sweep-email-memo.md` | The decision memo (v1.1) |

**Verified on:** Windows 11: after the change `git grep -I -i` with the scan pattern finds no tracked text file holding the address in either form; a character-level `git diff --word-diff` shows only the 14 replaced tokens; line counts and line endings of the five files unchanged. `scripts/ait-harvest.py` keys harvested files by name and records no content hash, so the three edited harvested files are not re-harvested.

---

## v0.77.17 -- The menu rules state the EOF defaults the code takes (2026-11-14)

Not tagged. Branch `docs/m7-eof-spec`, mission M7-Menus under M7-Sweep (session 87795dc3), item 4 of M7-Sweep. Commander, 2026-11-14 (RFI fa81-25): "launch mission go fix them, dont bother filing incidents, check to see if these were already fixed by the other running missions first, if not do it". No code change.

### Documentation

| # | Change |
|---|--------|
| 1 | `.claude/rules/interactive-menus.md` (and `.cursor/rules/interactive-menus.mdc`) "Non-interactive fallback": EOF at a prompt no longer reads as "auto-select `overwrite`" for every menu. It takes that prompt's documented default with a warning, as `read_menu_choice` / `Read-MenuChoice` do: `overwrite` at the text review menu (`prompt_diff_review` / `Prompt-DiffReview`) and at every JSON field prompt that offers `[o]verwrite` (`prompt_json_field_review` / `Prompt-JsonFieldReview`: a field in SOURCE, whether or not LOCAL has it, the settings.json sync included); `skip` at a JSON field only in LOCAL (`review_json_fields` / `Review-JsonFields` offer `[a/s/x]` there, no overwrite); `n` (reject) at the AI merge preview (`_invoke_ai_merge` / `Invoke-AiMerge`); empty feedback at the `[r]efine` feedback read (`read_tty_choice` / `Read-ConsoleChoice`), so the merge is refined once more (one more AI merge attempt), then EOF at the preview rejects it and EOF at the review menu overwrites. "No AI merge runs in a non-interactive run" now reads: no AI merge starts in a run with no terminal or `--force` (no menu is shown); EOF reaches the merge prompts only after an interactive `[m]` |
| 2 | `.claude/rules/agentic-standards.md` (and `.cursor/rules/agentic-standards.mdc`) "Managed-file review choices and merge": the non-interactive bullet lists no terminal or `--force` (not EOF) and says no menu is shown, so no merge starts; "EOF is not a choice and takes overwrite" now names each prompt's EOF default and points to `interactive-menus.md` "Non-interactive fallback" |
| 3 | `reference/framework-managed-file-deployment.md` "How We Adopted It": "`AITOOLS_FORCE`, non-terminal stdin and EOF at a prompt select overwrite" now reads: `AITOOLS_FORCE` and non-terminal stdin select overwrite with no menu (a JSON field only in LOCAL is kept); EOF at a prompt takes that prompt's default with a warning (pointer to `interactive-menus.md` "Non-interactive fallback") |

**Verified on:** Windows (text read against `read_tty_choice`, `read_menu_choice`, `_invoke_ai_merge`, `prompt_diff_review`, `review_json_fields`, `prompt_json_field_review` in `scripts/aitools-lib.sh` and their twins in `scripts/aitools-lib.ps1`; `tests/menus/test-menu-choice.ps1`: 97 passed, 0 failed, including the EOF cases for a JSON field only in LOCAL, the settings sync and the refine feedback, where one refine makes two AI calls). No code change.

---

## v0.77.16 -- Windows CI runs .ps1 test suites only; the .sh suites refuse Git Bash (2026-11-14)

Not tagged. Branch `fix/38dc-13-windows-ci-ps1-only` (PR #166), missions 38dc-13 and 38dc-27 under M6-Polish / M6b-Finish (session 87795dc3). Commander, 2026-11-14: "unless a script is explicitly marked as cross-platform for good reasons, such as build-deploy.sh and all perl/python scripts, sh scripts and tests should only run on linux/mac and ps1 on windows"; "tests should be .ps1 here on windows and executed as powershell scripts, git bash scripts cause known issues."

### Improvements

| # | Change |
|---|--------|
| 1 | Native PowerShell harnesses (`tests/<dir>/test-*.ps1`, Windows guard) for every suite whose `.sh` drove the `.ps1` scripts from Git Bash: b8-consumers, claude-mdm, hookin, profile (test-profile, test-config, test-lib, test-user-init, test-install), fanout-lib, rules-fanout, rules-fanout-cursor, skills-fanout, skills-legacy, deploy-harness, deploy-harness-mdm, and the check suites check-pre-push step 7, check-post-push step 7, steps 2/6/14 and step 29 (menu parity, with `check-menu-parity.pl` run from pwsh), check-pre-commit steps 3/10. Each has the same cases as its `.sh` twin and compares against the same golden files; shared helpers in `tests/lib/platform-lib.ps1` (tested by `tests/lib/test-platform-lib.ps1`) |
| 2 | Every `tests/<dir>/test-*.sh` that is not cross-platform carries the POSIX guard, with a second case on `BASH_VERSINFO[5]` (bash's compiled-in machine type) that a `uname` shim or an exported `OSTYPE` cannot change; the `.sh` harnesses test only the `.sh` scripts (their pwsh/`.ps1` cases moved to the `.ps1` harnesses). Every `.ps1` suite carries the Windows guard (`tests/bootstrap/test-bootstrap.ps1` refused nothing before: it SKIPped every case off Windows) |
| 3 | `.github/workflows/check.yml`: the windows job runs the `.ps1` suites with `pwsh -NoProfile -File`; the `.sh` steps left there are the cross-platform suites (hooks, build-deploy backup, build-package CLI, setup-pywinpty MDM embed). The macos job gains `test-post-push-step7.sh` and `test-menu-parity.sh` (bash 5 and /bin/bash 3.2), which had never run there |
| 4 | `scripts/check-ci-suites.pl` v2: a `.ps1` suite must run in the windows job only, a POSIX-guarded `.sh` suite in the macos and linux jobs only, an unguarded `.sh` suite in all three. `tests/os-guards` gains `classify-guards.pl` (one classifier for scripts and suites) and a `.ps1` harness for the windows job; a suite's POSIX guard must have the `BASH_VERSINFO[5]` case |
| 5 | Windows test harnesses: locked-file cases (a file held open by another program) for the deploy-harness rules manifest replace, the retired-skill backup copy, and the setup-user-claude rules manifest read; probe-gated; Windows only by design. Plus the permission-denied (ACL) cases of deploy-harness, rules-fanout and skills-legacy, and the pinned try-log-retry rule for a retired skill that cannot be deleted |

### Documentation

| # | Change |
|---|--------|
| 6 | `.claude/rules/cross-platform.md` (+ `.mdc`): "Test suites" guard patterns; exemption rows "Cross-platform test suites" and "Perl and Python scripts (commander, 2026-11-14)"; build-package approved; helper modules recorded (commander, 2026-11-14) |
| 7 | `reference/cross-platform-detail.md` "Running tests on Windows": the 34 `.ps1` suites, the Perl cases run from the `.ps1` harnesses, and "What CI runs on Windows today" rewritten for the new windows job (45 suite steps: 34 `.ps1`, 2 Python, 9 cross-platform `.sh`) |

**Verified on:** Windows 11 (pwsh 7.6.10): every `.ps1` suite above green locally, each case mutation-proofed; os-guards `.ps1` 68/0/0; `check-ci-suites.pl`: all suites in CI on their platforms. macOS and Linux: CI.

---

## v0.77.15 -- No pipefail script ends a pipeline in grep -q; compliance step 7 fails on it (2026-11-14)

Not tagged. Branch `fix/38dc-24-pipefail-grepq`, mission 38dc-24 (M6-Polish, session 87795dc3), the follow-up to v0.77.11 (commander, 2026-11-14: "dont file incident, just launch mission to fix this").

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | 49 pipelines in 17 bash files that run under `set -o pipefail` (or are sourced by one) ended in `grep -q`. `grep -q` exits at its first match; a writer that still had output died of SIGPIPE (141; where SIGPIPE is ignored, as on the GitHub linux runner, it exits non-zero on the write error), `pipefail` failed the pipeline, and the condition read "no match" although the pattern matched (or "match" under `if !`). The class failed CI runs 43640967140 and 43642017937 (v0.77.11). Each now ends in `grep PATTERN >/dev/null` with the same pattern and flags, which reads its input to the end on GNU grep (it drains a pipe when stdout is `/dev/null`) and on BSD grep (no `-q`, so its read loop runs to EOF). Highest exposure first: `build-deploy.sh` (the embed EOF-marker collision check, perl writing a whole source file), `check-pre-commit.sh` (8, including the five hook-portability scans that could hide a real violation), `aitools-dashboard.sh` (3, including `ss -tlnp` port detection); then `check-post-push.sh` (8), `check-pre-push.sh` (4), `check-prereq-detection.sh`, `aitools-install.sh`, `aitools-lib.sh` (3), `githooks/pre-commit`, `setup-datadog.sh` (3), `setup-gh-cli.sh` (2), `setup-go.sh` (2), `setup-pandoc.sh` (4), `setup-typst.sh` (3), `setup-uv.sh` (2), `setup-vercelcli.sh` (2) and the SessionEnd hook `tool-ops-session-audit.sh` |

### Improvements

| # | Change |
|---|--------|
| 2 | `check-script-compliance.sh` step 7 ("Grep pipefail safety") scans `scripts/*.sh`, `scripts/githooks/*` and `shared/hooks/*.sh` (files that set pipefail, plus `aitools-lib.sh`, `check-lib.sh`, `init-logging.sh`) and FAILs with `file:line` on any line where a single pipe feeds a `grep` with `q` in its options, `--quiet` or `--silent`, wherever the pipeline sits (`if`, `!`, `$(...)`, continued lines). Until now it scanned only setup scripts, skipped every line containing `if `, and only WARNed. Its old grep-without-`|| true` heuristic still WARNs. CI runs the check in the linux job, so the class cannot return |
| 3 | New suite `tests/check-script-compliance/test-step7-grepq.sh` (CI: linux; macos bash 5 and `/bin/bash` 3.2): planted bad pipelines FAIL step 7 and are listed, lines it must ignore are not, the fixed form passes, and 20 runs of `seq 1 300000 \| grep -x 1 >/dev/null` under pipefail must all exit 0 on the host grep (GNU on Linux, BSD on macOS). On this PR's CI (run 43658571751) the fix form passed 20 of 20 on GNU grep 3.11 and BSD grep 2.6.0-FreeBSD (bash 5 and 3.2), and the `-q` form failed 20 of 20 on Linux (status 1). On macOS the `-q` form never failed (0 of 20), so that run proves nothing about BSD grep: the BSD evidence is a reading of Apple `text_cmds` `grep/util.c`, not a reproduction. The suite refuses Windows (OS guard, exit 1); it has no Windows twin |

### Documentation

| # | Change |
|---|--------|
| 4 | `reference/script-standards-detail.md`: new section "Pipelines into grep -q under pipefail" (mechanism, fix form, GNU and BSD grep source citations, enforcement); its three examples that used `\| grep -qi` use the fix form. `.claude/rules/script-standards.md` and `.cursor/rules/script-standards.mdc`: one paragraph under "Cross-platform grep portability". `reference/post-push-checklist.md` step 23: step 7 now FAILs on the class |

**Verified on:** Windows 11 (Git Bash): `bash -n` on every changed script; the rewrite was a counted perl script that refuses to write unless each file gets its exact expected count, and reproduces PR #164's hand-made 12 edits byte for byte; diff is 49 lines changed in the 17 files and nothing else; the hook smoke and violation tests (isolated HOME) give the same JSONL line as main's hook; a static run of step 7's perl program finds 0 sites on this branch and 62 on main before #164 and this fix. Linux and macOS: CI (the `.sh` check and suite).

---

## v0.77.14 -- Claude Code ops reference reconciled: duplicate item numbers fixed, delegate probes answered, Windows shell and stale changelog facts corrected (2026-11-14)

Not tagged. Branch `docs/38dc-25-tool-ops-registry`, mission 38dc-25 under M6-Polish (session 87795dc3). Commander, 2026-11-14, answering RFI 38dc-10: "yes, have that mission also update the /tool-registry and use its skill. find it resolve any and all conflicts it finds either directly or by running additional missions until all found issuess are resolved".

### Documentation

| # | Change |
|---|--------|
| 1 | `reference/tool-ops-claude-code.md` Version Dependencies: #28 and #29 were each used twice. The MEDIUM items numbered first (commit 261b9d9) keep them (#28 user-level rules, #29 skills); the HIGH items move: auto mode and allow rules #28 -> #33, hook output channel #29 -> #34. A new "Item numbers" note maps citations in older records. `scripts/check-path-refs-allow.txt` follows (#28 -> #33) |
| 2 | "Delegate Identity, Transcripts and Control" v1.1, from probes on Claude Code 2.1.325 (Windows): an agent's `output_file` was observed to become a hard link to its transcript when the delegate was woken after it stopped (by SendMessage or its own background task), and not before; a second SubagentHandback is delivered after a resume of a finished delegate or a wake by its own Monitor's event, and refused after a resume while a background shell from before its first report runs or after that shell's completion; the main session stopped a level-1 delegate with TaskStop (and a failed one cannot be stopped); `<tool-use-id>` in a task notification names the call that started the run |
| 3 | Items re-verified at 2.1.325: #1 Windows shell (partly obsolete: the Bash tool is Git Bash, but a PowerShell tool is in every session and is the primary shell), #5 what a sub-agent receives (CLAUDE.md and rules without `paths:` at launch, from the session's directory, not the delegate's worktree), #8 hook shell (Git Bash on Windows, per the hooks docs), #25 closed. New item #35: the SessionEnd hook time budget (1.5 s default) |
| 4 | Changelog facts corrected from the changelog read in a browser: 2.1.59 never added an `effortLevel` setting; `InstructionsLoaded`, hook `agent_id` and `includeGitInstructions` came in 2.1.69, not 2.1.68; 2.1.74 is the SessionEnd timeout fix. CLAUDE.md levels are concatenated and none overrides another ("more specific wins" was wrong); 200 lines is a CLAUDE.md target and the auto memory load limit |
| 5 | `registries/tool-registry.json` `claude-code` (through `/tool-registry`): Windows verified at 2.1.325 (2026-11-14) with the launcher path; health reasons, evaluation pending items, workarounds #1, #5, #25, #27 and a new #32 entry, the Windows auth check and the upstream risks updated |
| 6 | `/delegate` v2.4 (what a sub-agent receives, which repeat hand-back is refused, TaskStop by the main session, level 3 re-verified; the "In the aitools repo" note no longer says project rules and skills are deployed at user level) and its test, which now lists the ten elements of the commander's table (1b34fa2); `/tool-ops` lookup rows for #5, #28/#29, #30/#34 and #33; `shared/rules/delegation.md` points to `/tool-ops`, not the retired `/aitool-ops`; `/planning` "Subagent context gap" says what a sub-agent receives |
| 7 | Rules and references that stated stale Claude Code behaviour: `documentation-standards.md` (which project-skill copy a delegate loads), `hook-rollout.md`, `incident-governance.md` (what sub-agents get; Stop-hook stderr reaches Claude only on exit 2), `reference/rules.md`, `skills.md`, `framework-three-layer-governance.md`, `tool-support-decision-tree.md`, `managed-file-deployment.md`, `logging.md`, `cross-platform-detail.md`, and a dated status note in the macOS Claude Code evaluation |
| 8 | `scripts/setup-user-claude.ps1`: the generated CLAUDE.md footer line reads "Shell: PowerShell and Git Bash (Claude Code on Windows: a PowerShell tool, and a Bash tool that runs Git Bash)" instead of "Claude Code requires Git Bash on Windows" |
| 9 | `CLAUDE.md` (d21994b, pushed straight to main by the mission without an order to do so; the commander kept it, 2026-11-15, incident #181): rules with `paths:` frontmatter load once a matching file is read, not "always in context" |

### Files created

| File | Purpose |
|------|---------|
| `.aitools/channel/handoffs/2026-11-14_87795dc3-missions/38dc-25/38dc-25-report.md` | Mission report: conflict table, probe results, registry changes |
| `.aitools/channel/handoffs/2026-11-14_87795dc3-missions/38dc-25/af14-04-sweep.md`, `af14-05-sweep.md`, `af14-08-docs.md` | Sub-mission evidence: the reference and rules/skills sweeps, the docs read with chrome-devtools |

**Verified on:** Windows 11, Claude Code 2.1.325: five throwaway level-3 probes and a 2 s `output_file` link poller; the main session transcript for TaskStop; docs read with chrome-devtools (af14-08) and spot-checked (three hooks quotes, the 2.1.69 changelog entry); independent review af14-09 (2 blocking findings, fixed); the pwsh parser on `setup-user-claude.ps1`; `tool-registry.json` parses; `check-pre-commit.ps1` and `check-pre-push.ps1`. Not run: macOS and Linux (CI only); the CLAUDE.md footer in a real `aitools` run.

---

## v0.77.13 -- OS guards on the [RELAY] prompt scripts; the Windows checks call Git Bash only for build-deploy.sh (2026-11-14)

Not tagged. Branch `fix/38dc-23-relay-guards-no-gitbash`, mission 38dc-23 under M6-Polish (session 87795dc3). Commander, 2026-11-14, answer to RFI 38dc-7: "relay-outbound.sh/.ps1 need os guards they are not exempt, the aitools dependency needs to be resolved (how to resolve it and resolving it need to be part of same mission) ... for the check-*.ps1 can youj explain this further? id like to avoid calling git bash on thowse ps1 scripts."

### Improvements

| # | Change |
|---|--------|
| 1 | `scripts/relay-outbound-prompt.sh` carries the POSIX OS guard and `scripts/relay-outbound-prompt.ps1` the Windows guard. Both are sourced into other scripts (`scripts/aitools` and `hh.sh`; `aitools.ps1` and `hh.ps1`), so each guard writes the structured `[<UTC>] [relay-outbound-prompt] [error]` line itself, to stderr, without loading init-logging (which would re-initialize the caller's log). The `.sh` guard returns 1 when sourced, so the refusal does not end the caller's shell, and exits 1 when run. The `.ps1` guard exits 1; dot-sourced, that ends only the guarded file, so the caller goes on with `$LASTEXITCODE` 1 and neither function defined (`hh.ps1`, under `$ErrorActionPreference = "Stop"`, then ends nonzero at its call; `aitools.ps1` has its own Windows guard). One run of a `~/.local/bin/aitools` installed before v0.77.12, started from Git Bash on Windows, now ends nonzero after its sync summary (it sources the guarded `.sh`, and `relay_outbound_prompt` is then undefined); the same run rewrites the installed copy, so the next run hands off to `aitools.ps1` |
| 2 | The bash `aitools` dependency on `relay-outbound-prompt.sh` is resolved: since v0.77.12 `main()` hands off to `aitools.ps1` at its top on Windows (and returns 1 when it cannot), so the relay source line near its end is never reached there; now the `.sh` also refuses Windows if anything else sources it. `tests/relay-outbound/test-relay-outbound.ps1` checks that order in `scripts/aitools` |
| 3 | `check-pre-commit.ps1` step 2 and `check-post-push.ps1` step 6 no longer run `bash -n` through Git Bash: the `.sh` half reports SKIP and names CI and the `.sh` twin. A `.sh` never runs on Windows; `check-pre-commit.sh` / `check-post-push.sh` check it on macOS and Linux |
| 4 | `check-post-push.ps1` step 4 runs the Windows entry point natively (`pwsh -NoProfile -NonInteractive -File scripts/aitools.ps1 --version`) instead of the bash entry through Git Bash, which only hands off to `aitools.ps1` on Windows. It now fails on a nonzero exit or output without an `aitools <version>` line (before, any output passed, even an empty one) and when pwsh is missing |
| 5 | CI: the linux and macos "Validate bash script syntax" steps run `bash -n` on every tracked shell script (each `*.sh` under `scripts/`, `shared/`, `packaging/`, `tests/` and `deploy/`, and the extensionless bash/sh scripts under `scripts/`, `shared/` and `packaging/`), not only `scripts/*.sh`, `shared/hooks/*.sh`, `deploy/*.sh` and the git hook: they now also cover `shared/shell/aliases.sh`, `packaging/` and `scripts/aitools` (126 files). The step fails when the list comes out empty. Not covered: the archived `.sh` files under `.aitools/channel/handoffs/` and `harvesting/`, which the old Windows step 2 checked when staged; they are never run, and all parsed when this shipped |
| 6 | `check-pre-push.ps1` step 7 (`build-deploy.sh` into a temporary dotprofile copy) is the only Git Bash call left in the `check-*.ps1` scripts; whether to keep it is RFI 38dc-23-1. `ResolveGitBash` (check-lib) stays for it |

### Documentation

| # | Change |
|---|--------|
| 7 | `.claude/rules/cross-platform.md` (and `.cursor/rules/cross-platform.mdc`): the exemption row drops `relay-outbound-prompt.sh/.ps1` (guarded now); "OS guard patterns" records the guard of a sourced file; the "Unrecorded" cross-language row narrows from `check-pre-commit.ps1`, `check-post-push.ps1`, `check-pre-push.ps1` to `check-pre-push.ps1` step 7. `reference/pre-commit-checklist.md` (step 2), `reference/post-push-checklist.md` (steps 4, 6) and `reference/pre-push-checklist.md` (step 7) say what runs on Windows |
| 8 | `tests/check-post-push/test-post-push-deploy-steps.sh` expects SKIP for step 6 (.sh) of the `.ps1` twin and leaves that line out of the twin comparison; `tests/check-lib/test-resolve-git-bash.ps1` expects `ResolveGitBash` in `check-pre-push.ps1` only |

### Files created

| File | Purpose |
|------|---------|
| `tests/relay-outbound/test-relay-outbound.ps1` | Windows (CI windows job): the `.ps1` loads and its guard has the classifier form; the `.sh` refuses Git Bash when run (exit 1, structured line, nothing written) and when sourced (source returns 1, the caller goes on); in `scripts/aitools` the Windows hand-off comes before the relay source line |
| `tests/relay-outbound/test-relay-outbound.sh` | macOS/Linux (CI linux and macos jobs, macOS also /bin/bash 3.2): the `.sh` loads, runs and prints the CI hint below its guard; the `.ps1` refuses pwsh when run; dot-sourced, it leaves its functions undefined with `$LASTEXITCODE` 1, and a caller under `Stop` ends nonzero at the call |
| `tests/check-no-git-bash/test-check-no-git-bash.ps1` | Windows (CI windows job): only `check-pre-push.ps1` calls `ResolveGitBash`, once, for `build-deploy.sh`; pre-commit step 2 and post-push step 6 report SKIP for a `.sh` with a syntax error; post-push step 4 passes the real `aitools.ps1` and fails a stub that exits 3, a stub without a version line, and a missing pwsh |

**Verified on:** see the PR (filled in at merge).

---

## v0.77.12 -- On Windows the bash aitools hands off to aitools.ps1; OS guards on hh.sh, bootstrap.sh, init-hh-hooks.sh and analyze-session.sh (2026-11-14)

Not tagged. Branch `fix/38dc-19-aitools-win-forwarder` (PR #162), mission 38dc-19 under M6-Polish (session 87795dc3). Commander, 2026-11-14, RFI 38dc-3 ("make the bash `aitools` a forwarder on Windows"): "agreed"; RFI 38dc-5: "add an OS guard to all of them".

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `aitools.ps1` ran `aitools dashboard ...` with an in-process array splat, which binds every string by position: `aitools dashboard --background` and `--status` failed in PowerShell with `Cannot convert value "--background" to type "System.Int32"` and exited 0. It now runs `aitools-dashboard.ps1` with `pwsh -File` (`[Environment]::ProcessPath`), which binds `--background` to `-Background` as the bash entry point's dispatch did, and leaves `--dry-run` / `--force` after `dashboard` to it. Without this fix the forward below would have broken the dashboard-serve SessionStart hook on Windows |
| 2 | Medium | `aitools.ps1` rejects an unknown argument, and `--skip-gh-auth`, `--repos-path` or `--skip-drive-detection` without `install`, with `unknown argument '<arg>'` and exit 1, as the bash entry point does; before, a typo such as `aitools --forse` ran the whole sync. In a native pwsh call leading flags no longer take the place of the command or of the `--addmcp` list (`aitools --force install` ran the sync, not the install); an empty `--addmcp` list after them is reported |

### Improvements

| # | Change |
|---|--------|
| 3 | The bash entry point `scripts/aitools`, run in Git Bash on Windows (the dashboard-serve hook, a Git Bash terminal, an agent's Bash tool), now runs `exec pwsh -NoProfile -ExecutionPolicy Bypass -File <aitools.ps1> <arguments>` inside `main()` before it parses arguments or sources `aitools-lib.sh`, so no bash library code runs on Windows. `aitools.ps1` is the repo copy, else the one beside the entry point (`~/.local/bin`); the exit code and stdin are `aitools.ps1`'s, and `USERPROFILE` is set to this `HOME` (Windows form), so everything goes to the HOME the caller chose (the same directory in a normal Git Bash session); when HOME and USERPROFILE differ, a note on stderr says so. The flags `pwsh -File` cannot bind are rewritten (`--dry-run`, `--skip-gh-auth`, `--skip-drive-detection`, `--repos-path P` as a Windows path, `--addmcp A B` as `-AddMcp A,B`); dashboard arguments pass unchanged. No pwsh, or no `aitools.ps1`: exit 1 with a clear message. macOS and Linux are unchanged |
| 4 | `aitools.ps1` splits `-AddMcp` values on commas (the form the forward and `pwsh -File -AddMcp a,b` deliver) and drops empty names, so an empty list reports "--addmcp requires at least one server name" |
| 5 | `scripts/hh.sh`, `scripts/bootstrap.sh`, `scripts/init-hh-hooks.sh` and `scripts/analyze-session.sh` carry the POSIX OS guard (none of them runs on Windows: `hh.sh` is installed only by `aitools-install.sh`, Windows gets `hh.ps1`; `bootstrap.sh` already refused anything but Darwin/Linux). `init-hh-hooks.sh` and `analyze-session.sh` source aitools-lib and init-logging before the guard; `hh.sh` (installed alone) and `bootstrap.sh` (run from curl) print the structured `[<UTC>] [<name>] [error]` line themselves |
| 6 | `tests/logging/test-logging.sh`: the seven cases that run `scripts/aitools` past its argument parsing run on macOS and Linux only (one SKIP line on Windows, where the entry point forwards); the rest of the suite still runs in all three CI jobs |

### Documentation

| # | Change |
|---|--------|
| 7 | `.claude/rules/cross-platform.md` (and `.cursor/rules/cross-platform.mdc`): "OS guard patterns" records the guard form of a script with no aitools-lib beside it; the exemptions table drops `bootstrap.sh`, `hh.sh`, `init-hh-hooks.sh` and the "Analysis tools" row (`analyze-session.sh`), and the `aitools` reason now says it forwards to `aitools.ps1`. `reference/tool-ops-claude-code.md` and `README.md` (init-hh-hooks is macOS/Linux) updated |
| 8 | GitHub issue #163: serve the dashboard-serve hook through a cross-platform Python entry (`aitools.py`) with a Python logging library feature-identical to aitools-lib.sh / .ps1; it answers "can the hook itself be Python?" from the Claude Code hooks docs (exec form `command` + `args`, no shell) |

### Files created

| File | Purpose |
|------|---------|
| `tests/aitools-entry/test-win-forwarder.ps1` | Windows suite (CI windows job): placement of the forward; argument cases against a stub `aitools.ps1` with the real param block; exit codes 0/1/2/7; stdin; USERPROFILE from HOME; no pwsh; the `~/.local/bin` fallback; no `aitools.ps1`; the real `aitools.ps1` behind the forward with a stub dashboard, `--addmcp` and unknown arguments; native pwsh calls |

**Verified on:** Windows 11 (Git for Windows bash 5.3.15, pwsh 7.6): `test-win-forwarder.ps1` 45/0, and 21 of 21 mutations of the forward and of `aitools.ps1` make it fail; the four guards refuse Git Bash (exit 1, message, only logs written) and the 38dc-13 guard classifier lists them `posix`; `bash -n` on every touched shell script; the pwsh parser on `aitools.ps1`; `check-ci-suites.pl` 42 suites. Independent review on PR #162: 2 blocking findings, fixed; the re-check found none. macOS and Linux: CI (no `.sh` suite was run locally). Not run: the dashboard-serve hook in a live Claude Code session after an `aitools` run installs the new entry point.

---

## v0.77.11 -- The bash compliance check no longer fails at random under pipefail (2026-11-14)

Not tagged. Branch `fix/38dc-21-compliance-sigpipe`, mission M6-Polish (session 87795dc3), a fix-forward for the CI step added in v0.77.8 (PR #160).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `scripts/check-script-compliance.sh` runs under `set -euo pipefail` and tested pipelines with `... | grep -q PATTERN`. `grep -q` exits at its first match; when the writer (`grep -A2` over `scripts/aitools-lib.sh`, or `echo` / `printf` of a captured block) still had output to write, it died of SIGPIPE, `pipefail` made the pipeline fail, and the check reported a violation that is not there. CI run 43640967140 (PR #154, linux job) failed steps 4 and 5 ("log_error does not increment ERRORS", "log_warn does not increment WARNINGS") on a library whose main CI run passed the same steps. The 12 pipelines now end in `grep PATTERN >/dev/null`, which reads its input to the end, so the writer never gets SIGPIPE; the match result is the same |

**Verified on:** `bash -n` on the script (Windows 11, Git Bash, parse only); the diff is the 12 pipelines and nothing else. Not run locally: the `.sh` check (commander, 2026-11-14: tests and checks on Windows are `.ps1`); the linux CI job runs it on this PR.

---

## v0.77.10 -- The 64 KB review-diff test no longer times out a slow macOS runner (2026-11-14)

Not tagged. Branch `fix/38dc-17-mf-pty-timeout`, mission M6-Polish (session 87795dc3), a fix-forward for main CI run 43632383993.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `tests/managed-files` case "display, diff over 64 KB" built a 3000-line fixture (~330 KB diff). On macOS it took 25 s of pty-run's 30 s timeout (main run 43629540142) and timed out on a slower runner (main run 43632383993, merge commit of #155, which did not touch the suite), failing main's macos job. The fixture is now 1500 lines a side (~170 KB, still past the 64 KB pipe buffer the case exists for) in both twins; the expected counts follow (2973 lines not shown, 3003 diff lines logged). pty-run's 30 s default (commander, 2026-11-01) is unchanged |

**Verified on:** Windows 11 (pwsh 7): `tests/managed-files/test-managed-files.ps1` 56/0, the case passes with the new counts; `bash -n` on the `.sh` twin. macOS and Linux: CI.

---

## v0.77.9 -- No check builds against the real HOME or inspects the frozen deploy/ (2026-11-14)

Not tagged. Branch `fix/m6-checks` (PR #154), mission M6-Polish (session 87795dc3), items b and c (delegates M6-B and 38dc-09).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `check-pre-commit` step 3 with `--fix` / `-Fix` ran `build-deploy.sh` under the caller's HOME, which rebuilds the real dotprofile `deploy/`, discarded its output and exit code, staged the frozen aitools `deploy/` and reported PASS; without the flag the step advised it. Steps 3 ("Build freshness") and 10 ("Deploy drift", which diffed the frozen aitools `deploy/`) are now SKIPs in both twins, `retired: check-pre-push step 7 rebuilds into a temp dotprofile copy`; no path of the script runs `build-deploy.sh`. `--fix` / `-Fix` repairs line endings and exec bits only, and the `.sh` line-ending repair uses perl (GNU `sed -i ''` ended the run on Linux). Step 6 (exec bits) no longer lists the frozen aitools `deploy/` (`git ls-files -s -- '*.sh' ':!deploy/'`), so neither twin reports it or, with the fix flag, stages a mode change under it (PR review B1). Resolves Incident #136 |
| 2 | Medium | `check-post-push` steps 2, 6 and 14 read the frozen aitools `deploy/` (bash -n, PowerShell parse, line endings), which `build-deploy.sh` has not written since 2c0fd32, so they passed whatever the dotprofile build produced. Step 2 ("Smoke-test deploy scripts") is now a SKIP in both twins with the same text; steps 6 and 14 check `scripts/` and `shared/hooks/` only. Neither check script reads the aitools `deploy/` any more; step numbers are unchanged. Resolves Incident #176 |

### Documentation

| # | Change |
|---|--------|
| 3 | `.claude/rules/deploy-paths.md` and `.cursor/rules/deploy-paths.mdc` item 3, `reference/pre-commit-checklist.md`, `reference/post-push-checklist.md` (steps 2, 6, 11, 14), `README.md` and `scripts/README.md` describe the retired steps; pre-push step 7 is the check of the generated `deploy/`. Known gap, stated there: pre-push step 7 does not `bash -n` every generated `.sh` or check its line endings |

### Files created

| File | Purpose |
|------|---------|
| `tests/check-pre-commit/test-pre-commit-steps3-10.sh` | Steps 3 and 10 of both twins never run build-deploy.sh, stage deploy/ or advise the fix flag; step 6 never reports or stages a 100644 `deploy/` file; the whole script with the fix flag leaves a temporary HOME and dotprofile unchanged (CI: macOS bash 5 and /bin/bash 3.2, Linux, Windows) |
| `tests/check-post-push/test-post-push-deploy-steps.sh` | Steps 2, 6 and 14 of both twins ignore problems planted in `deploy/` and still FAIL on the same problems in the sources; no line of either twin reads `deploy/`; the temporary HOME is unchanged (CI: macOS bash 5 and /bin/bash 3.2, Linux, Windows) |

**Verified on:** Windows 11: `test-pre-commit-steps3-10.sh` 38/0 (22 cases fail against the origin/main twins); `test-post-push-deploy-steps.sh` 19/0 (6 fail against origin/main, mutants killed); `check-pre-commit.ps1` and `check-pre-push.ps1` 0 FAIL; one `check-post-push.ps1` run under an isolated HOME/USERPROFILE/APPDATA/LOCALAPPDATA and log dir with a scratch clone of the dotprofile left the real dotprofile `deploy/`, `~/.aitools/logs` and `~/.aitools/config.json` unchanged. CI on linux, macos and windows ran both new suites green. Review fix (38dc-16): the step 6 cases were added after those counts; a native pwsh mirror of the `.ps1` step 6 case passes on the new twin and fails both modes on the previous one, and CI runs the suite.

---

## v0.77.8 -- CI runs the script-compliance check; bootstrap.ps1 runs the installer under pwsh 7; the delegation rule ships as a shared rule (2026-11-14)

Not tagged. Branch `fix/38dc-11-compliance-ci-bootstrap`, mission 38dc-11 (M6-Polish, session 87795dc3).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | `scripts/bootstrap.ps1` ran `aitools-install.ps1` with `powershell` (Windows PowerShell 5.1), against the PowerShell 7 baseline, and called `aitools` for the dotprofile step inside its own (possibly 5.1) host. It now finds `pwsh`, installs it when missing with the tool registry's preferred Windows method (`winget install --id Microsoft.PowerShell --source winget`, verified against learn.microsoft.com on 2026-11-14), refreshes PATH additively, and runs the installer and `%USERPROFILE%\.local\bin\aitools.ps1` (`user init`, then the rebuild) with `pwsh -NoProfile -ExecutionPolicy Bypass -File`; a non-zero installer exit is reported (bootstrap.sh parity). With no `pwsh` and no `winget` it stops with a message (`throw`, never `exit`). The body is one script block, so under `irm | iex` its `$ErrorActionPreference = 'Stop'`, variables and functions no longer leak into the caller's session. The file stays ASCII and parses under 5.1. Resolves Incident #179 |

### Improvements

| # | Change |
|---|--------|
| 2 | CI runs the script-standards compliance check (until now only check-post-push step 23, after a push) on every PR and push to main: `bash scripts/check-script-compliance.sh` in the linux job, `pwsh -NoProfile -File scripts/check-script-compliance.ps1` in the windows job. A FAIL check fails the job, so a #177-class line (an unchecked `-ErrorAction SilentlyContinue` in a setup script) fails CI before merge (CI is not a required check on main: a red PR can still be merged by hand). Each is the last step of its job, so a compliance failure skips no test step |
| 3 | The delegation rule ships to user scope: `shared/rules/delegation.md`, a byte-identical copy of the dotprofile `claude/rules/delegation.md` (commander, 2026-11-14). deploy-harness copies it to `~/.aitools/rules`, setup-user-claude to `~/.claude/rules/delegation.md`, setup-user-cursor to `~/.cursor/rules/delegation.mdc` (`alwaysApply: true`), on the next `aitools` run. Until now `~/.claude/rules/delegation.md`, which CLAUDE.md and the `/delegate` skill cite, was not deployed (R-8 deploys `shared/rules` only) |

### Documentation

| # | Change |
|---|--------|
| 4 | `reference/post-push-checklist.md` step 23 (CI also runs it), `reference/cross-platform-detail.md` (new section "bootstrap.ps1: runs under 5.1, launches pwsh 7"), `reference/tool-registry.md` and the registry's `pwsh` entry (the bootstrap note; Windows install command verified 2026-11-14), `reference/rules.md` v1.4 and `reference/cursor-practices.md` (the new shared rule), the `/delegate` skill's cross-reference (rule source), README (the Windows one-liner also installs PowerShell 7) |
| 5 | Incident registry (`/incident` skill): #179 filed and closed (bootstrap.ps1 ran the installer under 5.1; id reserved by the M6-Polish orchestrator) |

### Files created

| File | Purpose |
|------|---------|
| `shared/rules/delegation.md` | The delegation rule, deployed to every machine (copy of the dotprofile rule) |
| `tests/bootstrap/test-bootstrap.ps1` | bootstrap.ps1 under Windows PowerShell 5.1 (run with `-File` and through `Invoke-Expression`) with stubbed git, winget, installer and aitools.ps1 (Windows CI job) |

**Verified on:** Windows 11 (pwsh 7.6.10, Windows PowerShell 5.1): `tests/bootstrap/test-bootstrap.ps1` 26 passed (including the `irm | iex` form); against origin/main's bootstrap.ps1 15 checks fail; 8 of 8 one-line mutants killed. `check-script-compliance.ps1` on origin/main: exit 1 (`setup-pywinpty.ps1:151`, #177, fixed by PR #157); on a scratch copy with #157's file: exit 0; with a planted unchecked `SilentlyContinue`: exit 1. `check-ci-suites.pl` finds the new suite, and fails when its step is removed. macOS/Linux: the `.sh` twin of the compliance check runs in the linux CI job only (not run locally on Windows).

---

## v0.77.7 -- Delegate identity, transcripts and control documented (2026-11-14)

Not tagged. Branch `docs/38dc-08-subagent-transcripts`, mission 38dc-08-subagent-transcripts (delegate of M6-Polish, session 87795dc3).

### Documentation

| # | Change |
|---|--------|
| 1 | `reference/tool-ops-claude-code.md`: new section "Delegate Identity, Transcripts and Control" (v1.0) and Version Dependencies items #31 and #32, tested on Claude Code 2.1.325 (Windows 11) with two throwaway probe delegates: where every delegate's transcript and `meta.json` live (`subagents/agent-<agentId>.*` under the main session, flat for all depths), `meta.json` fields, mapping a mission name to an agentId through the Agent call's `description`, the Agent launch result verbatim, why `output_file` is not a transcript copy (created empty; only some later become a hard link), how a delegate finds its own id (no environment variable; search `meta.json` descriptions, bash and PowerShell recipes), TaskStop (an orchestrator cannot stop its own delegate; an unknown id lists the running agents), SendMessage (queued to a running delegate, resumes a finished one, `to: "main"`), repeat hand-backs (usually delivered, refused once), background tasks that outlive a delegate's hand-back, forced hand-backs and classifier interruptions, and guidance for orchestrators |
| 2 | `reference/tool-ops-claude-code.md`: current version 2.1.325; item #25 (SendMessage gap) tested end to end and closed; item #27 level-3 tool set re-verified; "Agent Continuation Gap" marked closed (history kept); session-storage tree shows `subagents/*.meta.json` and `tool-results/`; release-notes watch entry for 2.1.325 |
| 3 | `/delegate` skill v2.2: "Environment limits" gains delegate identity and control; "Verifying what comes back" points to the delegate's transcript. `/tool-ops` skill: lookup row for the new section |

**Verified on:** Windows 11 (Claude Code 2.1.325, Git Bash, pwsh 7): each fact observed in session 87795dc3 (probe delegates 2b10-01 and 2b10-02, the session's 42 `meta.json` files, the M6-Polish transcript); independent review by 2b10-03 (27 claims checked against the raw files; its five blocking findings fixed; its re-check finding on the repeat-hand-back counts fixed); `check-pre-commit.ps1` (no `-Fix`) and `check-pre-push.ps1`: 0 FAIL. macOS, Linux, Claude Code web, Cursor: not tested (documentation only).

---

## v0.77.6 -- How tests run on Windows: the .ps1 suites; Git Bash only for cross-platform scripts (2026-11-14)

Not tagged. Branch `docs/38dc-12-windows-test-practice`, mission 38dc-12 (M6-Polish, session 87795dc3).

### Documentation

| # | Change |
|---|--------|
| 1 | `reference/cross-platform-detail.md` "Running tests on Windows" (new): the commander's rule (2026-11-14), quoted: `.sh` scripts and tests run only on macOS and Linux, `.ps1` only on Windows, unless a script is explicitly marked cross-platform (his examples: `build-deploy.sh`, all Perl and Python scripts; the marks are the `.claude/rules/cross-platform.md` "OS guard exemptions" table, whose unsettled rows he answered row by row in RFI 38dc-7, an answer main's table shows so far only for the relay prompt guards of PR #167); on Windows an agent runs the twelve `.ps1` suites with `pwsh -NoProfile -File` and the tests of explicitly cross-platform scripts, and leaves `.ps1` code that has only a `.sh` driver to the Windows CI job. Eight known Git Bash issues, each with its source, five re-checked by a probe on the commander's workstation: Git's `usr/bin` first on PATH (a bare `find` in a `.cmd` stub walked C: and hung a suite), `bash` resolving to Git's or to the WSL launcher, `chmod 000` on a directory not enforced, `grep` dropping the line-end CR, MSYS argument rewriting (`/c/...`, `--opt=/tmp/...`, `origin/main:.aitools/...`), GNU tools not BSD, slow pseudo-terminal runs, a faked `uname`. What the Windows CI job runs on main at 8bf15d9 (48 suite steps: 12 `.ps1`, 2 Python, 34 `.sh` in Git Bash, in three groups) and that the bash AI merge has no Windows runtime path (since PR #162 the bash entry point `scripts/aitools` forwards to `aitools.ps1` on Windows before it loads `aitools-lib.sh`); follow-up mission 38dc-13 is changing that layout. "Git Bash PATH shadowing": `find`, `bash` and `sort.exe` added to the shadowed tools |
| 2 | `CLAUDE.md` tests line: on Windows, the `.ps1` suites, and `.sh` suites in Git Bash only for scripts explicitly marked cross-platform, with a pointer to the new section |
| 3 | `/delegate` skill v2.3 ("In the aitools repo", "Checks"): on Windows the `.ps1` check twins (the `.sh` checks refuse Windows), the same test rule, the pointer to the new section, and no known pre-existing check failures (pre-commit step 6 and pre-push step 7, listed before, pass on main) |

**Verified on:** Windows 11 (Git Bash 5.3.15, pwsh 7): the Git Bash probes cited in item 1; the CI step counts by a parse of `.github/workflows/check.yml`. Documentation only: no script or test changed.

---

## v0.77.5 -- Fail-safe log writers in the installers, the profile resolver and check-lib; setup-pywinpty checks its listing; hh.ps1 is PowerShell 7 only (2026-11-14)

Not tagged. Branch `fix/m6-logging` (PR #157), mission M6-Polish (session 87795dc3), items f, d and e (delegates M6-F and M6-DE).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | The six log writers outside aitools-lib named in incident #174 are fail-safe (`reference/logging.md` section 5): the installers' log override (with their Step 22 relay sync, `run_relay_sync` / `Invoke-RelaySync`), the profile resolver's log override and check-lib's checks.log / checks.jsonl writers now append through `_aitlib_log_append` / `Add-AitLibLogText` (check-lib.ps1 through `Write-CheckLogText`). A locked, unwritable or missing log no longer ends the bash installer, the resolver or a check script (`set -e`), throws from check-lib under the check scripts' `$ErrorActionPreference = "Stop"`, prints an error record for every log line of the PowerShell installer, turns `aitools-profile.ps1` into exit 2, or skips the bash installer's relay sync. On Windows, deploy.log, checks.log and checks.jsonl lines written by these writers now end in LF instead of CRLF. Not yet fail-safe: the `aitools` entry points' own appends and two hooks (open incident #178). Resolves Incident #174 |
| 2 | High | `setup-pywinpty.ps1` checks the result of its stale dist-info listing: when the `--target` user site exists but cannot be listed, the run reports ERROR `stale dist-info not removed` instead of silently skipping the removal. The listing no longer uses `Get-ChildItem -Filter`, which hides "access denied" on the listed directory even under `-ErrorAction Stop`. Post-push step 23 passes again (it failed on `setup-pywinpty.ps1` since PR #148). Resolves Incident #177 |

### Improvements

| # | Change |
|---|--------|
| 3 | `scripts/hh.ps1` is PowerShell 7 (pwsh) only (commander, 2026-11-14: "its is pwsh 7 only"): its header says so and `#Requires -Version 7.0` makes Windows PowerShell 5.1 print one version message instead of six parse errors, with `-File` and through the profile's `hh` function. `scripts/relay-outbound-prompt.ps1` stays ASCII because `aitools.ps1`, which 5.1 can load, loads it; its note now names `aitools.ps1` |

### Documentation

| # | Change |
|---|--------|
| 4 | `reference/logging.md` section 5 names the writers outside the library that are fail-safe and the helper each uses, and the ones that are not yet (#178); `reference/script-standards-detail.md` shows the new installer override, and its PowerShell text-file and hook-script diff examples append through `Add-AitLibLogText` instead of `Add-Content -Path $logFile`; `reference/cross-platform-detail.md` "PowerShell 7 baseline" records that `hh.ps1` is pwsh 7 only |
| 5 | Incident registry (`/incident` skill): #174 closed; #177 (high, setup-pywinpty unchecked `SilentlyContinue`) filed and closed; #178 (high, the `aitools` entry points' and two hooks' unguarded log appends) filed, open |

**Verified on:** Windows 11 (Git Bash, pwsh 7.6): the new failure-mode cases fail against origin/main's scripts (test-logging .sh 12, .ps1 11, test-install PowerShell 17, bash 20, test-profile PowerShell 4, bash 8) and pass on the branch (test-logging .sh 54/0, .ps1 45/0; test-install PowerShell 51/0); `tests/pywinpty` .ps1 54/0 (new case 4c fails against the old script); post-push step 23's script 12 PASS / 0 FAIL (was 1 FAIL); `check-pre-commit.ps1` and `check-pre-push.ps1` 0 FAIL, pre-push step 7's isolated build OK. The bash halves ran on Windows with `uname` spoofed to Linux; macOS and Linux: CI. Not run: any Windows PowerShell 5.1 run of `bootstrap.ps1` or the installer.

---

## v0.77.4 -- EOF regression cases for every prompt of issue #29 (2026-11-14)

Not tagged. Branch `test/m6-eof` (PR #155), mission M6-Polish (session 87795dc3), item a.

### Improvements

| # | Change |
|---|--------|
| 1 | Issue #29 fix 3 completed: ten EOF regression cases, the same names in `tests/menus/test-menu-choice.sh` and `.ps1`, for the JSON field prompt (`deploy_managed_file` / `Deploy-ManagedFile` JSON review: `o`; a field only in LOCAL: `s`), the settings sync (`sync_managed_json` / `Sync-ManagedJson`: `o`), the AI-merge preview (`n`, back to the review menu; EOF there then overwrites and the merge is written nowhere) and the `[r]efine` feedback read (empty feedback, the merge refined). The stub AI CLI records each prompt it gets, so the cases count AI calls and read the refine prompt. Tests only; the library is unchanged |

**Verified on:** Windows 11 (Git Bash 5.3 with pywinpty ConPTY, pwsh 7): menus `.sh` 88/0 (was 78), `.ps1` 97/0 (was 87); 10 library mutants (5 per language, one EOF default broken per call site) each fail at least one new case, every new case fails under at least one mutant, no older case fails under any; managed-files, adopt-push, os-guards, logging and menu-parity suites green; `check-pre-commit.ps1` and `check-pre-push.ps1` 0 FAIL. macOS (bash 5 and /bin/bash 3.2) and Linux: CI.

---

## v0.77.3 -- Pre-commit path-ref check fixed on Windows; release notes backfilled for PRs #144-#147 (2026-11-14)

Not tagged. Branch `docs/m5-docs`, mission M5-Fixes (session 87795dc3), items 6, 7, 8 and 13.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | Pre-commit step 20 reported gitignored paths (`.claude/settings.local.json`, `.cursor/mcp.json`) as dead path references, on Windows only: `scripts/check-path-refs.py` `git_ignored()` passed the path list to `git check-ignore --no-index --stdin` in Python text mode, which writes `\n` as `\r\n` on Windows, so every path but the last reached git with a trailing CR and never matched. PRs #144 and #147 recorded these as pre-existing step-20 FAILs. The input now goes as UTF-8 bytes with a final newline, and the output is decoded as UTF-8. Step 20 on Windows: 5 dead refs -> 0 (the fifth is row 2) |
| 2 | Low | `CLAUDE.md` "Relay outbound (git)" cited `.claude/rules/relay-outbound.md`, deleted in 3cebd24 on the commander's order (2026-11-13); it now points to "Channel exception" |

### Documentation

| # | Change |
|---|--------|
| 3 | RELEASE_NOTES: v0.76.2 backfilled for PRs #144-#147, which merged on 2026-11-14 before #148 (v0.77.0) and had no entry |
| 4 | Incident registry (`/incident` skill): #173 closed (closedIn v0.76.2, PR #144); closed #172's corrective action names PR #143 and records the PR #144 follow-up; new open #174 (high): the log writers outside aitools-lib (installer and profile-resolver log overrides, check-lib's checks.log / checks.jsonl writers) are not fail-safe as `reference/logging.md` section 5 requires |
| 5 | Issue #72 closed ([comment](https://github.com/nobul-tech/aitools/issues/72#issuecomment-6872294548)): the Windows job runs the PS1 interactive cases and a broken menu branch fails the suite. Issue #29 commented ([comment](https://github.com/nobul-tech/aitools/issues/29#issuecomment-6872294831)) and left open: EOF cases are still missing for the JSON field prompt and the AI-merge preview and feedback reads. Comment bodies and the M5-D1 / M5-D2 reports: `.aitools/channel/handoffs/2026-11-14_87795dc3-missions/M5-Fixes/` |

**Verified on:** Windows 11 (pwsh 7, Git Bash): `check-path-refs.py` 5 dead refs before, 0 after; a scratch fixture passes with the fix and fails without it; `check-pre-commit.ps1` and `check-pre-push.ps1` 0 FAIL. macOS/Linux: not run locally (bytes input is platform-neutral; no suite covers `check-path-refs.py`).

---

## v0.77.2 -- Check tooling: Git Bash for the PowerShell checks, CI covers .ps1 suites (2026-11-14)

Not tagged. Mission M5-Fixes (items 9 and 4, batch M5-C1).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `check-pre-commit.ps1`, `check-pre-push.ps1` and `check-post-push.ps1` ran their bash steps with the first `bash` on PATH (`Get-Command bash`, a bare `bash -n`, or a PATH fallback after the Git for Windows locations). In a native pwsh that is the WSL launcher (`%LOCALAPPDATA%\Microsoft\WindowsApps\bash.exe` on the commander's workstation), not Git Bash. They now use one helper, `ResolveGitBash` in `scripts/check-lib.ps1`: the Git for Windows locations only (the list `setup-bash.ps1` probes), no PATH fallback, and any candidate under `%SystemRoot%` or the WindowsApps alias directory refused. No Git Bash: pre-commit step 2 is WARN (new: it had no not-found branch), step 3 `-Fix` FAIL, pre-push step 7 WARN and post-push steps 2, 6, 7 SKIP, as before |
| 2 | High | `check-post-push` step 7 ("deploy/ drift audit", both twins) ran `build-deploy.sh` with the caller's HOME, which replaces the real dotprofile `deploy/` (incident #86 class), and then diffed the frozen aitools `deploy/`, which build-deploy no longer writes, so it always passed. Step 7 is retired: always SKIP `retired: check-pre-push step 7 rebuilds into a temp dotprofile copy` (pre-push step 7 runs on every push, commander 2026-10-26); the step number stays. The `.ps1` "bash not found" SKIP texts of steps 2 and 6 now say "Git Bash not found". `shared/rules/tool-lifecycle.md` "Rebuild + propagate" and `reference/post-push-checklist.md` step 7 follow |

### Improvements

| # | Change |
|---|--------|
| 3 | `check-post-push` step 29 (menu parity audit) also compares the prompts passed to the menu-read helper: the PROMPT argument of `read_menu_choice` (bash) and `-Prompt` of `Read-MenuChoice` (PowerShell), one letter set per call (`[x]` letters and `[a/b/c]` lists; a prompt in a variable takes the literal assigned earlier; a prompt built at run time counts as `?`). It only read `printf` / `[Console]::Write` lines, so a mismatch in a prompt such as the AI-merge preview's `[y]es / [r]efine / [n]o` went unseen. The logic moved to `scripts/check-menu-parity.pl` (one script for both twins, as step 32 does with `check-hook-parity.py`; `--help` lists the blind spots); SKIP when perl is missing |
| 4 | CI "Every test suite is in CI" (linux job) covers `tests/*/test-*.ps1` too: a tracked `.ps1` suite fails the step unless a single-line `run:` runs it with `pwsh` (`-File` optional, `/` or `\` in the path). It was `.sh`-only, so a new `.ps1` suite could go untested. The inline perl moved to `scripts/check-ci-suites.pl` (same `%exempt` table and blind spots, `--help`), which the step calls and a new suite tests. All 8 tracked `.ps1` suites already had a step. (Added after the merge: the auto-mode classifier blocked M5-C1's edit; the commander allowed release-notes edits, 2026-11-14) |

### Documentation

| # | Change |
|---|--------|
| 5 | `shared/rules/tool-lifecycle.md` "Lifecycle field completeness": an unverified platform version is `null`, not `pending`, and a platform the tool does not support (status `n/a`) keeps a `null` version and date. The registry has never used `pending`: of 57 tool-platform versions, 26 are `null` (the 4 `n/a` platforms among them) and 31 are version strings |

### Files created

| File | Purpose |
|------|---------|
| `tests/check-lib/test-resolve-git-bash.ps1` | Probe order, no fallback, the WSL launchers refused, the default probe on the machine, no check-*.ps1 resolving bash through PATH (CI windows job) |
| `scripts/check-ci-suites.pl` | The "Every test suite is in CI" logic (was inline perl in `check.yml`) |
| `tests/ci-suites/test-check-ci-suites.sh` | The current tree passes; planted `.sh` / `.ps1` suites and removed steps fail; the `.ps1` forms that count and those that do not (CI linux job) |
| `tests/check-post-push/test-post-push-step7.sh` | Runs the step 7 section of each twin with a fake `build-deploy.sh` under a temp HOME: never run, one SKIP 7; no line of either twin runs build-deploy (CI linux and windows jobs) |
| `scripts/check-menu-parity.pl` | The step 29 comparison (menu lines and menu-read prompts), called by both twins |
| `tests/check-post-push/test-menu-parity.sh` | The current libs match; planted mismatches in a `read_menu_choice` prompt, a `Read-MenuChoice -Prompt`, a choice list and a menu line fail (the old extraction misses the prompt ones); variable prompts; comments; errors; step 29 of both twins (CI linux and windows jobs) |

**Verified on:** Windows 11 (Git for Windows 2.56.0, bash 5.3.15, pwsh 7): items 1 and 4 (M5-C1): `test-resolve-git-bash.ps1` 17/17 (against the pre-fix check scripts it fails 4 cases), `test-check-ci-suites.sh` 21/21; check-pre-commit.ps1 and check-pre-push.ps1 run from the branch; the linux CI job is the first run of `check-ci-suites.pl` on Linux. Items 2, 3 and 5 (M5-C2): `test-post-push-step7.sh` 10/10 (6 cases fail against the pre-fix twins), `test-menu-parity.sh` 24/24, both with bash and pwsh 7.6; check-post-push.ps1 run once after the step 7 fix under an isolated HOME/USERPROFILE/APPDATA/LOCALAPPDATA and log dir with a scratch clone of the dotprofile: step 7 SKIP, step 29 PASS, the real dotprofile `deploy/` and `~/.aitools/logs` unchanged. The .sh twins and the new suites on macOS and Linux run first in CI.

---

## v0.77.1 -- Library fixes: the bash AI-merge spinner always stops, a failed log write never breaks a run, the [RELAY] prompt reads in cooked mode, the installer's repos prompt goes to the terminal (2026-11-14)

Not tagged. Mission M5-Fixes (batches M5-L1, M5-L2), from the findings of missions M3b and M2.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | The bash AI-merge spinner (`_start_spinner` / `_stop_spinner` in `scripts/aitools-lib.sh`) kept drawing on the terminal after Ctrl+C ended the script (seen in Git Bash): it is a background subshell, and a background job of a non-interactive shell ignores SIGINT. It now watches the shell that started it (`BASHPID`, `$$` on bash 3.2) and ends, clearing its line, within 200 ms after that shell is gone, SIGKILL included; and `_invoke_ai_merge` wraps `invoke_ai` in INT, TERM and EXIT traps (`_spinner_traps_set` / `_spinner_traps_restore`) that stop it at once and then hand over to the caller's own traps, saved and restored unchanged. Without a terminal the spinner draws nothing (no shell error); `_stop_spinner` no longer fails under `set -e` when the spinner ended on its own or there is no terminal. The PowerShell spinner (`Start-AiSpinner`) did not have the defect: unchanged. Tests: spinner cases in `tests/menus/test-menu-choice.sh` (CI: linux, macOS bash 5 and /bin/bash 3.2, Windows Git Bash) |
| 2 | High | A failed `deploy.log` write broke the run, contrary to `reference/logging.md` section 5 ("A failed log write is swallowed"). PowerShell: `Log`, `LogDetail` (so `LogWarn`, `LogError`, `LogOk`) and `Write-AiLog` threw when another process held `deploy.log` locked -- an error record on the console, a jump into the caller's `catch`, the end of the script under `$ErrorActionPreference = "Stop"`. bash: `log`, `log_detail` and `_ai_log` ended a `set -euo pipefail` script at the first write to an unwritable log (no permission, a directory), already inside `logging_init`; `logging_init` also ended it when the log directory could not be created. Every write now goes through one fail-safe helper (`Add-AitLibLogText` / `_aitlib_log_append`) that swallows the failure silently, as section 5 specifies; the console line still prints and the counters still count. `Initialize-Logging` / `logging_init` swallow a failed log-directory create. Tests: `tests/logging/test-logging.ps1` (locked file under `Stop` and inside `try`, log dir that cannot be created), `tests/logging/test-logging.sh` (a directory as `deploy.log`, `chmod 000`, log dir that cannot be created, all under `set -euo pipefail`) |
| 5 | Medium | The PowerShell `[RELAY]` prompt (`Read-RelayOutboundChoice` in `scripts/relay-outbound-prompt.ps1`, shown by `aitools` and `hh -n`) read its answer with its own `[Console]::ReadLine()`, without the library's cooked-mode guard: when a child run earlier in the same console had left it raw (line input and echo off), the read echoed nothing and never returned on Enter (reproduced on a pseudo-terminal: all input sent, the prompt hung until killed). It now reads through `Read-MenuChoice` / `Read-ConsoleChoice` (cooked line mode for the read, the previous mode put back; answers logged at `detail`). Under `hh.ps1`, which does not load the library, the prompt dot-sources it inside the function (nothing outlives the call) and logs as `relay-outbound`; when the library is missing the old local loop remains the fallback. Prompt text, answers (`c`/`continue`, `q`/`quit`, `s`/`show`), re-ask, EOF default (`continue`) and the 50-try limit are unchanged; at EOF the message is now the library's warning (`No input at prompt (EOF) -- defaulting to continue`). The file is now ASCII (the em dash and ellipsis are built with `[char]` codes): Windows PowerShell 5.1 reads a file without a BOM as ANSI, and the em dash's UTF-8 bytes contain a quote character, so 5.1 could not parse the file at all. The bash twin reads `/dev/tty` in a local loop and needs no such guard (Git Bash keeps its own terminal state): unchanged. Tests: `[RELAY]` cases in `tests/menus/test-menu-choice.ps1` (library loaded by the caller, loaded by the prompt, missing; Windows PowerShell 5.1; a pseudo-terminal case that sets the console raw, runs the whole prompt and checks the cooked read and the restored raw mode) |
| 7 | Low | The bash installer's Step 3 prompt (`Where should new repos live? [~/repos]: `, `scripts/aitools-install.sh`) was printed to stdout while its answer was read from `/dev/tty`: with stdout redirected or piped the prompt was invisible and landed in the output instead (`.claude/rules/interactive-menus.md` "Console I/O": prompts go to `/dev/tty`). It is now printed to `/dev/tty`, in a new helper `prompt_repos_path` in the installer's "install log helpers" block (so the tests can run it). It was the installer's only prompt: `gh auth login` talks to the terminal itself. The PowerShell twin already follows the rule (`[Console]::Write` + `Read-ConsoleChoice`): unchanged. Tests: `step3-prompt-*` cases in `tests/profile/test-install.sh` (bash on macOS/Linux, also `/bin/bash` 3.2: on a pseudo-terminal with stdout and stderr sent to a file, the prompt is on the terminal and not in the file; an answer, `~/...`, an empty answer and EOF) |

### Documentation

| # | Change |
|---|--------|
| 3 | `reference/cross-platform-detail.md` "Windows console: input mode, jobs, spinner": why the bash spinner could outlive its script, and its two guards |
| 4 | `reference/logging.md` section 5: names the fail-safe write helpers and what they guarantee, and that `deploy.jsonl` warns once instead |
| 6 | `.claude/rules/interactive-menus.md` "Answers", `reference/managed-file-deployment.md` "Menu answers", `reference/cross-platform-detail.md` "Windows console": the PowerShell `[RELAY]` prompt reads through `Read-MenuChoice`; only `shared/shell/aliases.*` and the bash `[RELAY]` prompt keep a local loop. `reference/logging.md` section 3: `deploy.log` also gets the `[RELAY]` prompt's answers under `hh.ps1` (`relay-outbound`) |

**Verified on:** Windows 11 (Git Bash 5, pwsh 7). macOS and Linux run in CI only.

---

## v0.77.0 -- pywinpty is a managed Windows library on all three deployment paths (2026-11-14)

Not tagged. Commander order 2026-11-14: "/tool-adopt pywinpty.  we will need setup-pywinpty.ps1.  document its source of truth in registry via /tool-registry.  mark windows/linux as N/A." and "we should support pywinpty through all 3 methods of deployment/install". Platform status: Windows supported, macOS and Linux n/a (the stdlib `pty` module is used there).

### New features

| # | Change |
|---|--------|
| 1 | `scripts/setup-pywinpty.ps1`: installs pywinpty (the ConPTY backend of `tests/managed-files/pty-run.py`) into the Python user site with `python -m pip install --user --only-binary=:all: --require-hashes -r <pin>`, for the interpreter the pty suites use (`python3`, then `python`; `AITOOLS_PYWINPTY_PYTHON` overrides). Verifies an existing install by import and changes nothing then. For an EXTERNALLY-MANAGED interpreter (PEP 668; the uv CPython that Step 15 makes `python3`) it installs with `pip install --target <that interpreter's user site> --upgrade` instead of `--user`, removes stale `pywinpty-*.dist-info` of other versions and verifies by import (commander, RFI fa81-9: "fix pep"); never `--break-system-packages`, never a write into the interpreter's install tree. WARN + ACTION for no Python, an interpreter tag the pin does not cover, a venv, or a managed interpreter whose user site is disabled |
| 2 | `scripts/setup-pywinpty.sh`: OK `pywinpty` `n/a (<platform>)` on macOS and Linux |
| 3 | Dev path: installer Step 15b (`aitools-install.ps1` / `.sh`), right after Step 15 Python. MDM path: `build-deploy.sh` generates `deploy/setup-pywinpty.sh/.ps1`; the `.ps1` carries the pin as `$AitoolsEmbeddedPywinptyPin` and the build fails on a missing or malformed pin. Package path: `scripts/` is in the `build-package.sh` payload and the package runs `aitools-install.ps1`, so Step 15b runs there unchanged |
| 4 | Tool registry entry `pywinpty` (`/tool-registry` skill): names the pin as the source of truth for version and hashes; health Windows yellow; verified 3.1.2 on 2026-11-14 |
| 5 | CI windows job installs pywinpty through `scripts/setup-pywinpty.ps1` (was a raw `pip install`), and fails when the import does not work afterwards |

### Improvements

| # | Change |
|---|--------|
| 6 | The pin moved from `tests/managed-files/requirements-windows.txt` to `scripts/requirements-pywinpty.txt` (tests/ is not in the package payload); new machine-readable `# wheel-tags:` line; the 8 hashes are unchanged, their wheel mapping re-read from the PyPI JSON API |
| 7 | `check-post-push` step 21 checks the pywinpty version with a package-metadata command (`TOOL_CMDS`) |
| 8 | `shared/rules/tool-lifecycle.md` "Managed libraries": a managed library gets no Managed CLI Tools row; its version check is an import/metadata command; its pin is the source of truth the registry names (session-commander decision, for the commander's review) |

### Documentation

| # | Change |
|---|--------|
| 9 | `reference/evaluations/pywinpty-windows-2026-11-13.md` v1.2: Phase 2 approval and results, integration, and the finding that the aitools-managed (uv) `python3` is EXTERNALLY-MANAGED |
| 10 | `.claude/rules/deploy-paths.md`: setup-pywinpty is copy + embed; `reference/script-standards-detail.md`: tool name `pywinpty` |

### Files created

| File | Purpose |
|------|---------|
| `scripts/setup-pywinpty.ps1` / `.sh` | Windows install / macOS-Linux n/a |
| `scripts/requirements-pywinpty.txt` | The pin (moved from `tests/managed-files/requirements-windows.txt`) |
| `tests/pywinpty/test-setup-pywinpty.sh` / `.ps1` | n/a row, MDM build embed (positive and negative), Windows install cases in isolated APPDATA |

**PEP 668:** aitools Step 15 makes `python3` the uv-managed CPython, which carries EXTERNALLY-MANAGED, so pip refuses `--user` there. Commander, 2026-11-14: "fix pep, add it to same branch commit, watch ci/cd, fix any errors, merge when ready". The script installs into that interpreter's user site with `--target` (pip skips its PEP 668 check for `--target` by design; uv's install tree is not touched). Verified against uv CPython 3.14.10 in an isolated APPDATA.

**Verified on:** Windows 11 (pwsh 7, Git Bash 5.3.15, PyManager CPython 3.14.6): pywinpty 3.1.2 installed into the user site; `winpty-probe.py` GOT[abc] for git-bash and pwsh; managed-files suites 79/0/3 (bash) and 56/0/0 (pwsh), no pywinpty SKIP; `setup-pywinpty.ps1` real run "verified". macOS/Linux: CI.

---

## v0.76.2 -- One self-repairing owner of the shell profile, JSON reviews that name the file, menus that re-ask, cooked-mode console reads on Windows (2026-11-14)

Not tagged. Backfilled 2026-11-14 (mission M5-Fixes). Four PRs merged on 2026-11-14 before #148 (v0.77.0): [#144](https://github.com/nobul-tech/aitools/pull/144) (`fix/console-and-profile`, merge c66d4b1, 00:51Z), [#145](https://github.com/nobul-tech/aitools/pull/145) (`fix/json-review-display`, merge e8ebd07, 01:47Z), [#146](https://github.com/nobul-tech/aitools/pull/146) (`fix/menus-reask`, merge a98208e, 02:17Z), [#147](https://github.com/nobul-tech/aitools/pull/147) (`fix/console-input-mode`, merge 301dd22, 02:54Z). Same-day changes roll into one release; it is a patch number only because v0.77.0 (#148, merged 04:32Z) was written first. Resolves Incident #173. Commander, session 87795dc3 (2026-11-13): "launch mission to create all other fixes in its own worktree" (#144, #147); RFI fa81-2, "no default or other characters should re-ask" (#146); "gitignore anything in the deploy/ directory and commit/push that gittignore file to avoid these issues moving forward, also gittinore the harvest manifest in aitools repo" (#145).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | Incident #173: `aitools-install.ps1` Step 7 rewrote the `# aitools shell integration` block of `$PROFILE` on every run, with no backup, and its removal loop deleted every non-blank line after the marker. Step 7 (both installers) now only runs `setup-user-shell`, the single owner of the profile and the rc files. The Windows integration (`aliases.ps1`, `aitools`, `hh`) is a second marked block (`# >>> aitools shell integration >>>`) replaced in place (`Update-MarkedBlock`); legacy blocks are migrated by known line shapes only (`Remove-LegacyIntegration`), so a user line after `function hh {...}` is kept; an unchanged profile is neither written nor backed up; every write is backed up first. ([#144](https://github.com/nobul-tech/aitools/pull/144)) |
| 2 | High | Follow-up to Incident #172 (v0.76.1): a profile already multiplied (64 blocks) still reported OK. `setup-user-shell.ps1` now collapses duplicate managed blocks to one, checks exactly one start and one end marker per block after writing, refuses a write that would add parse errors, and reports damage it cannot fix safely (parse errors, stray `_aitoolsLocalBin` / `Owned by aitools` lines outside the blocks) as WARN `profile damage left in place` plus an ACTION naming the newest clean `<profile>.bak.<UTC>`. `setup-user-shell.sh` applies the same rules to `~/.bash_profile` (Perl, `bash -n` as the parse check) and now owns the `.bashrc` / `.zshrc` aliases source line. ([#144](https://github.com/nobul-tech/aitools/pull/144)) |
| 3 | High | `aitools.ps1` Step 2: while `build-deploy.sh` ran with the console as stdin, its Git Bash/MSYS processes flipped the console input mode (0x1F7 to 0x2E8 and back, about 45 times per build). Left raw, the next review menu read with no echo and one key late, and the extra key fell into the next menu's default (overwrite). The build now gets a pipe for stdin, and the input mode is saved before it and restored after it. ([#144](https://github.com/nobul-tech/aitools/pull/144)) |
| 4 | High | The text review, JSON field review and AI-merge preview menus treated any unrecognised input (a bare Enter, a word, a leftover keystroke) as overwrite, and deploy.log did not record what was typed. Every choice menu now accepts only an offered answer and asks again otherwise (`please type one of o/a/m/s/x`); EOF, `--force` and non-interactive runs keep their documented defaults; every answer is logged at `detail`. New `read_menu_choice` / `Read-MenuChoice` (stops after 50 unrecognised answers). Also converted: the `aitools user init` profile menu and confirms, hook and skill reverse discovery (`a adopt s skip` in any case: bash used to skip on `A` while PS1 adopted), `relay-outbound-prompt.sh/.ps1`, and the `cc` / `clip2md` confirms in `shared/shell/aliases.*`. Issue #29 (partly). ([#146](https://github.com/nobul-tech/aitools/pull/146)) |
| 5 | High | `Read-ConsoleChoice` read in whatever mode a child process had left the Windows console: in raw mode an answer needed two Enters, nothing echoed, and the extra key fell into the next menu (default overwrite). It now reads in cooked mode and restores the previous mode in `finally` (real console: one `o<CR>`, echoed, mode restored). One `AitConsoleInput` type in `aitools-lib.ps1`, compiled once and only on Windows with a console as stdin, serves `Read-ConsoleChoice` and `Save-/Restore-ConsoleInputMode`, which move out of `aitools.ps1`. ([#147](https://github.com/nobul-tech/aitools/pull/147)) |
| 6 | Medium | The AI-merge spinner never appeared on Windows: it ran in `Start-Job`, a separate process with no console. It now runs in a second runspace of the same process (parity with bash `_start_spinner`) and stops in a `finally` around `Invoke-AI`; `Invoke-AI` telemetry is file-only through the new `Write-AiLog` (twin of bash `_ai_log`), so it no longer prints into the spinner row. ([#147](https://github.com/nobul-tech/aitools/pull/147)) |
| 7 | Medium | `check-pre-push` step 7 FAILed (`diff exit 2`, .sh) or threw (`Cannot find path ...\committed\deploy`, .ps1) once the dotprofile stopped tracking `deploy/`. Without a committed `deploy/` it now skips the staleness compare (PASS `fresh build OK (dotprofile deploy/ untracked, not compared)`); the build and the dry runs still run. The PS1 extracts with `System32\tar.exe` (from a Git Bash parent, GNU tar read `C:\...` as a remote host). ([#145](https://github.com/nobul-tech/aitools/pull/145)) |

### New features

| # | Change |
|---|--------|
| 8 | JSON field reviews name the file (`[REVIEW] registries/incidents.json: incidents differs from source.`), and so do the Created / Updated / Accept & adopt / Skipped log lines (`Review-JsonFields -ItemName` / `review_json_fields` `$4`). ([#145](https://github.com/nobul-tech/aitools/pull/145)) |
| 9 | An array field shows which elements differ, colour-coded (red `-` only in LOCAL, green `+` only in SOURCE, yellow `~` changed), at most 20 lines, each also logged to deploy.log (`Write-JsonFieldDetail` / `_json_field_detail`; node `arrayDetail()`, identical text in both libs). ([#145](https://github.com/nobul-tech/aitools/pull/145)) |
| 10 | `deploy-harness` deploys `~/.aitools/reference/` and `~/.aitools/registries/` as read-only copies: overwritten with a backup, no review menu, no adopt (`Deploy-ManagedFile -NoReview` / `MANAGED_NO_REVIEW=true`). ([#145](https://github.com/nobul-tech/aitools/pull/145)) |

### Improvements

| # | Change |
|---|--------|
| 11 | `harvesting/harvest-manifest.json` is gitignored and removed from the index (machine-local; the file stays on disk). The dotprofile gitignores `deploy/` (nobul-jose/aitools-nobul-jose `6a98d1b`, `fecff7e`). ([#145](https://github.com/nobul-tech/aitools/pull/145)) |
| 12 | Menu contract asked for by #146: `read_tty_choice` / `Read-ConsoleChoice` set `READ_TTY_EOF=1` / `$script:ReadConsoleEof = $true` at EOF, so EOF and a typed empty line are told apart. ([#147](https://github.com/nobul-tech/aitools/pull/147)) |
| 13 | `tests/managed-files/requirements-windows.txt` pins the pywinpty 3.1.2 hashes of every win_amd64 wheel (cp310-cp315, was cp312 and cp313); CI still installs the same cp312 wheel. Nothing was installed then (Phase 2 gate; adopted in v0.77.0). ([#144](https://github.com/nobul-tech/aitools/pull/144)) |
| 14 | Tests and CI: `tests/setup-user-shell` .ps1 8 -> 37 checks and a new .sh suite (23 checks; CI macOS bash 5 and /bin/bash 3.2, Linux) ([#144](https://github.com/nobul-tech/aitools/pull/144)); `tests/aitools-entry/test-console-mode-guard.ps1` (18 checks, Windows CI; [#144](https://github.com/nobul-tech/aitools/pull/144)), 83 checks ([#147](https://github.com/nobul-tech/aitools/pull/147)); managed-files cases for array detail, the item label and `-NoReview`, and `tests/check-pre-push/test-pre-push-step7.sh` (CI macOS, Linux, Windows) ([#145](https://github.com/nobul-tech/aitools/pull/145)); `tests/menus/test-menu-choice.sh/.ps1` (CI macOS bash 5 and /bin/bash 3.2, Linux, Windows) and two re-ask cases in `tests/profile/test-user-init.sh` ([#146](https://github.com/nobul-tech/aitools/pull/146)) |

### Documentation

| # | Change |
|---|--------|
| 15 | `reference/ait-shellintegration.md` v1.1 (both blocks, repair and damage reporting, rc targets); new `reference/evaluations/pywinpty-windows-2026-11-13.md` v1.1. ([#144](https://github.com/nobul-tech/aitools/pull/144)) |
| 16 | Read-only harness copies and the gitignored manifest and dotprofile `deploy/`: `.claude/rules/agentic-standards.md`, `aitools-workspace.md`, `deploy-paths.md` (and its `.cursor` twin), `shared/skills/harvest/SKILL.md`, `reference/artifact-harvesting.md`, `harness.md`, `managed-file-deployment.md`, `pre-push-checklist.md`, `user-repo.md`, `README.md`. ([#145](https://github.com/nobul-tech/aitools/pull/145)) |
| 17 | Menu answers: `.claude/rules/interactive-menus.md` (new section "Answers: only an offered answer counts"), `hook-lifecycle.md`, `agentic-standards.md` (Choices table row), `reference/managed-file-deployment.md` (new section "Menu answers"); prompts `[y/N]` and `[Y/n]` read `[y/n]`. ([#146](https://github.com/nobul-tech/aitools/pull/146)) |
| 18 | `reference/cross-platform-detail.md` new section "Windows console: input mode, jobs, spinner"; `reference/agentic-framework.md` and `reference/script-standards-detail.md`: PowerShell AI telemetry goes through `Write-AiLog`. ([#147](https://github.com/nobul-tech/aitools/pull/147)) |

### Files created

| File | Purpose |
|------|---------|
| `tests/setup-user-shell/test-setup-user-shell.sh` | setup-user-shell rules for `~/.bash_profile` and the rc files (CI: macOS, Linux) |
| `tests/aitools-entry/test-console-mode-guard.ps1` | Console input-mode helpers, cooked-mode read, spinner, Step 2 structure (CI: Windows) |
| `reference/evaluations/pywinpty-windows-2026-11-13.md` | pywinpty evaluation for local Windows pty tests |
| `tests/check-pre-push/test-pre-push-step7.sh` | check-pre-push step 7 against an untracked and a stale committed dotprofile `deploy/` |
| `tests/menus/test-menu-choice.sh` / `.ps1` | `read_menu_choice` / `Read-MenuChoice` contract and end-to-end menus |

**Once per checkout, before pulling this release (#145):** a locally modified `harvesting/harvest-manifest.json` blocks `git pull --ff-only`; copy it aside, `git checkout -- harvesting/harvest-manifest.json`, pull, copy it back (it is now ignored). Every other machine's dotprofile: pulling `fecff7e` deletes `deploy/` from disk, and a dirty `deploy/` blocks the pull (`git checkout -- deploy` first); the next `aitools` run rebuilds it.

**Verified on:** Windows 11 (pwsh 7, Git Bash 5.3.15), from each PR body: #144 `test-setup-user-shell.ps1` 37/0/0, `test-console-mode-guard.ps1` 18/0/0; #145 all 33 tracked suites exit 0, 0 failed; #146 CI run 43542753176 green (tests/menus 63/0/0 on macOS bash 5, /bin/bash 3.2, Linux and Windows pwsh; 61/0/0 Windows Git Bash ConPTY); #147 38 suites, 2,899 passed, 0 failed, 57 platform skips, and console-mode-guard 76/0/7 in CI. macOS/Linux: CI.

---

## v0.76.1 -- Re-running aitools install no longer corrupts the PowerShell profile (2026-11-13)

Not tagged. Resolves Incident #172.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Critical | Re-running `aitools install` on Windows corrupted `$PROFILE` (installer Step 7; plain `aitools` does not run `setup-user-shell`): `setup-user-shell.ps1` refreshed its managed block with `[regex]::Replace` and the block as the replacement string, where `$_` means the whole input, so each of the block's four `$__aitoolsLocalBin` became a copy of the whole profile. Every run after the first multiplied the profile (5 blocks, then 84, then 21,568) and left it unparseable (`Missing closing ')' in expression`), so none of it loaded. The block is now inserted with a `MatchEvaluator` |
| 2 | High | `setup-user-shell.ps1` reported `OK managed block refreshed` for a profile it had broken: the post-write check only looked for the two markers. The spliced profile is now parse-checked before it is written; a result with more parse errors than the profile it replaces is not written (ERROR `managed block splice failed parse check`, exit 1) |

### Files created

| File | Purpose |
|------|---------|
| `tests/setup-user-shell/test-setup-user-shell.ps1` | Block added, refresh byte-stable over three runs, user lines around a stale block kept, breaking splice refused (CI: Windows) |

**Repair on an affected machine:** the fix does not repair a profile that is already broken. Restore the newest `Microsoft.PowerShell_profile.ps1.bak.<UTC>` beside `$PROFILE` that has no parse errors (the script backs the profile up before every write).

**Verified on:** Windows 11 (pwsh 7.6.10): `tests/setup-user-shell` 10/10; against the previous script 6 of 10 fail. macOS/Linux: not affected (`setup-user-shell.sh` splices with Perl, which does not re-expand `$` inside the block).

---

## v0.76.0 -- Harness rules and skills from shared/ only; project and dotprofile rules and skills retired from user scope (2026-11-06)

Not tagged. Commander order 2026-11-06: "we need to roll that back so that only the skills/rules in the shared/ directory get copied over"; asked whether the dotprofile `claude/rules` stays a source, the answer was "shared/ only". Decisions R-8 (`reference/rules.md`) and S-7 (`reference/skills.md`) supersede R-1, R-3, R-4, R-6 (sources) and S-1, S-2, S-3 (sources).

### Improvements

| # | Change |
|---|--------|
| 1 | `scripts/deploy-harness.sh/.ps1`: rules come from `shared/rules/` only and skills from `shared/skills/` only. aitools `.claude/rules/`, `.claude/skills/` and the dotprofile `claude/rules/`, `claude/skills/` are no longer read; the dotprofile lookup (section 2) is gone. Hooks keep their two sources (`shared/hooks/`, then `.claude/hooks/`) |
| 2 | Migration: a previous manifest line whose source is `aitools` or `dotprofile` (withdrawn sources) is retired on the next run when no source has the name, although neither source is listed and whether or not a dotprofile is configured. The file (rules) or directory (skills) is backed up and removed from `~/.aitools`, and the setup-user-claude and setup-user-cursor fan-outs then back up and remove their copies from `~/.claude` and `~/.cursor`. A name that moved into `shared/` is claimed by `shared` and stays |
| 3 | `scripts/build-deploy.sh`: the MDM span markers are renamed `source setup` (were `dotprofile lookup`); the MDM snapshot no longer stages a dotprofile directory, so nothing from the dotprofile is embedded in `deploy-harness.payload` |
| 4 | Tests: `tests/deploy-harness` (fixture rules and skills in `.claude/` and the dotprofile must never deploy; withdrawn-source retirement for rules and skills, dry run, no dotprofile configured; hooks carry the duplicate cases; skills goldens rewritten), `tests/deploy-harness-mdm` (probes are `shared/rules/scratch.md` and `tool-ops.md`; the `dup.rows` golden removed), `tests/skills-fanout` (real harness: shared skills only), `tests/hookin` (the fixture rule moved to `shared/rules`, the duplicate is a hook) |

### Documentation

| # | Change |
|---|--------|
| 5 | Rules: `managed-file-deployment`, `deploy-paths`, `documentation-standards` ("Skill placement"), `hook-rollout` and their `.cursor/rules` twins; `aitools-workspace`. References: `harness.md` (sources, "Withdrawn sources retire"), `rules.md` v1.2 (R-8) and `skills.md` v1.1 (S-7), both with their intent statements revised to name the new decisions (commander, 2026-11-07), `user-repo.md`, `managed-file-deployment.md`, `framework-governed-vocabulary.md` |

**Effect on a machine at the next `aitools` run:** every rule and skill from aitools `.claude/` (for example `hook-lifecycle.md`, `script-standards.md`, `audit`, `governed-data`) and from the dotprofile (`delegation.md`, `concurrent-agents.md`) leaves `~/.aitools`, `~/.claude` and `~/.cursor` (backups kept). Inside the aitools repo the `.claude/` rules and skills still load as project scope.

**Verified on:** macOS (sh): deploy-harness 106/106, deploy-harness-mdm 59/59, hookin 31/31, skills-fanout 124/124, build-deploy 24/24, skills-legacy 39/39, claude-mdm 33/33, rules-fanout 67/67, rules-fanout-cursor 160/160, fanout-lib 127/127. Windows (ps1): CI.

---

## v0.75.0 -- CI platform targeting: each script tested only where its OS guard lets it run; Windows runs the heavy suites (2026-11-01)

Not tagged. PR #139, plan `plans/ci-platform-targeting.md`. Commander orders 2026-11-01: "fix it so that linux and macos DO NOT run the windows .ps1 paths under emulation", "Have windows run the heavy suite", "fix all other warnings/errors you can see in the logs", "give pty-run.py a 30 second timeout", and ".ps1 scripts only run on windows ... the override to override the OS guard should be removed. the os guard should be tested". RCA behind it: the windows job ran about 1/8 of the work (140 s against 1,126 s linux and 1,519-1,681 s macOS) because linux and macOS ran every heavy suite's `.ps1` half under pwsh through guard bypasses, while windows ran a smoke subset.

### Improvements

| # | Change |
|---|--------|
| 1 | linux and macOS run only the `.sh` halves: the PowerShell test steps and the macOS PS parse step are gone from their jobs, and no suite runs a `.ps1` there. Cross-platform scripts (hooks, Python, the bash entry points) still run on all three. macOS gains /bin/bash 3.2 steps for hookin, deploy-harness and deploy-harness-mdm |
| 2 | windows runs the heavy suites' `.ps1` halves on native pwsh, driven from Git Bash: b8-consumers, claude-mdm, hookin, build-deploy, profile, config, lib, user-init, install, fanout-lib, rules-fanout, rules-fanout-cursor, skills-fanout, skills-legacy, deploy-harness, deploy-harness-mdm (43 steps, was 26). sh/ps1 parity is checked against 367 committed golden files written by a POSIX `.sh` run (`tests/lib/platform-lib.sh`, `AITOOLS_TEST_UPDATE_GOLDEN=1`) |
| 3 | Every OS guard is tested: `tests/os-guards/test-os-guards.sh` classifies every script under `scripts/`, `shared/` and `packaging/`; an unguarded script must be in the cross-platform.md exemption table; on POSIX each Windows-guarded `.ps1` must refuse under pwsh (exit 1, the guard message, no writes), on Windows each POSIX-guarded `.sh` must refuse under Git Bash (macOS 35/35, Windows 33/33) |
| 4 | The OS guard override is removed from `scripts/aitools-profile.ps1` and `scripts/setup-user-config.ps1` (`AITOOLS_PROFILE_TEST_ANY_OS`): the guard is `-not $IsWindows` only. The guard-stripped test copies (`tests/profile/user-init-harness.ps1`, `tests/rules-fanout-cursor/step4-driver.ps1`) are deleted; `tests/hookin/hookin-driver.ps1` has a Windows guard |
| 5 | Runner and Node.js warnings: `actions/checkout@v7` (node24), `macos-15` (macos-14 retires 2026-11-02; brownouts were cancelling jobs), `ubuntu-24.04`, `actions/setup-python@v7.0.0` (Python 3.12 on windows) |
| 6 | `tests/managed-files/pty-run.py`: default `--timeout` 30 s with a timeout message on stderr (the `--timeout 120` overrides are gone); a Windows backend on pywinpty 3.1.2 (ConPTY), hash-pinned in `tests/managed-files/requirements-windows.txt` and installed only on the CI runner (evaluated 2026-11-01: adopted with yellow flags, sole maintainer and low adoption). Interactive menu cases now run on windows (managed-files, adopt-push, user-init) |
| 7 | `.claude/rules/cross-platform.md`: exemption rows for entry points with Windows branches (`aitools-install.sh`, `aitools`, `scripts/githooks/pre-commit`) and package launchers, and an enforcement paragraph naming `tests/os-guards` |
| 8 | `scripts/aitools-json.ps1` header: "Platform: PowerShell 7 (any OS)" became "Platform: Windows (PowerShell 7)"; every caller is a Windows-guarded script and macOS/Linux use `aitools-json.pl` (plan open item A1, commander 2026-11-01). Open item A2 (do the `check-*.ps1` checks run on macOS/Linux?) is issue #140, not changed here |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 9 | Medium | `check-post-push` step 23 always failed: `check-script-compliance.sh` check 12 ("write_summary valid categories") reported `setup-user-config.sh(1) setup-user-config.ps1(1)` as invalid categories. Both were comments that mention `write_summary` / `Write-Summary`; every call uses a valid category. The comment filter `grep -v '^\s*#'` ran after `grep -n`, whose `N:` prefix meant no line ever started with `#`. Check 12 now works as its `.ps1` twin does: per line, comment lines skipped first, each call judged by its category word, failures reported as `file:line(category)`. Verified with probe scripts (an invalid `BOGUS` call is still caught in both `.sh` and `.ps1` targets; comments are not) |

CI times, runs 41267819083 and 41270206290 (the first all-green run): linux 348-418 s (was 1,126 s), macOS 974-1,242 s (was 1,519-1,681 s; the slower run had GitHub's macOS arm64 capacity notice), windows 1,554-1,595 s (was 140 s). No warning annotations remain on any job.

Coverage gaps on windows, recorded by the suites as SKIP with a reason: symlink, chmod and read-only cases; the 64 KB diff case under ConPTY; setup-user-claude.sh cases (POSIX-only script).

### Files created

| File | Purpose |
|------|---------|
| `tests/lib/platform-lib.sh` | `TEST_PLATFORM`, `TEST_LANG`, `native_path`, `golden_match`: golden-file sh/ps1 parity |
| `tests/os-guards/test-os-guards.sh` | Proves every OS guard refuses the wrong platform |
| `tests/managed-files/requirements-windows.txt` | Hash-pinned pywinpty for the windows runner |
| `tests/managed-files/winpty-probe.py` | Windows CI diagnostic: HOME isolation, Python commands, ConPTY |

**Verified on:** macOS (bash 5.3 and /bin/bash 3.2). Windows and Linux: CI.

---

## v0.74.1 -- Fix: harvest hooks use scratch names verbatim, re-harvest only what changed, retry archive commits; handoff discovery (2026-10-31)

Not tagged. Harvest-hook gaps G1-G6 (defined in the rows below), found 2026-10-31 while writing `reference/artifact-harvesting.md` (new: merges the artifact-harvesting rule and its framework reference, with flow diagrams of the hooks), and issue #138. Follow-up 2026-11-01: 73 junk entries removed from `harvesting/` and the manifest (11 `.harvested`, 28 `.intelligence-last-check`, 34 `events.jsonl`: files the fixed classifier never harvests).

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | G1: `ait-harvest.py` cut every scratch dir name to 10 characters. A delegate dir with a longer name (`session-s3maverify99`) was never found, so catch-up fell back to `.scratch/.current-session`: on every SessionStart it marked the NEW session's dir `.harvested` and deleted its pointer, and the orphan was never harvested. Names are now used verbatim: `scratch-init.sh` creates `session-<full session id>` (reusing a legacy `session-<id[:10]>` of the same session), catch-up passes each dir by path, and a known session id never falls back to the pointer. `intelligence-stop.py` and `harness-db.py process-events` look up the full-id dir, then the legacy one. Session DB names and the Session Commander ID keep 10 characters |
| 2 | High | G3: an archive commit that failed once was never retried ("already archived"); a stale dotprofile `.git/index.lock` (2 days old) had blocked every commit. Catch-up now commits archive files left uncommitted under `sessions/`, reports an `index.lock` older than 10 minutes in the log and on SessionStart stdout (never deletes it), and such a lock no longer blocks stealing a stale harvest lock. Archive commits use `git commit -- <paths>`, so other staged dotprofile work is never swept in |
| 3 | High | G4 / issue #138: SessionStart announced only handoffs named `handoff*`, so the newest handoff (`2026-10-22_10cf255a-c.md`, written where the `/handoff` skill says) was never announced; the banner pointed at a June handoff. Discovery now counts every `*.md` in `.aitools/channel/handoffs/` and announces the one with the latest leading date |
| 4 | Medium | G2: SessionEnd harvested `.harvested`, `.intelligence-last-check` and `events.jsonl`, and re-copied a whole dir when a session was resumed or re-ended. Bookkeeping files and dotfiles are now ephemeral; `.harvested` is a JSON record (size and mtime per file), so a later harvest copies only new or changed files. A pre-fix timestamp marker is honoured |
| 5 | Medium | G5: an archive was a snapshot and subagent copies were numbered by position. A transcript that grew is re-archived; subagent copies are named after their own files; a byte-identical legacy positional copy is not duplicated |
| 6 | Medium | G6: `harvest_scratch()` deleted `.current-session` whichever session it named; now only when it names the harvested dir. Catch-up also skips scratch dirs modified in the last 30 minutes |

### Improvements

| # | Change |
|---|--------|
| 7 | Rules moved: `artifact-harvesting`, `tool-evaluation`, `tool-lifecycle`, `tool-ops`, `web-sources` from `.claude/rules/` to `shared/rules/`; `hook-lifecycle` from `shared/rules/` to `.claude/rules/`. 58 path references rewritten to the new locations |
| 8 | `plan-execution` rule and its Cursor twin retired (commander, 2026-10-31); `reference/plan-execution-detail.md` keeps the pattern and its five references point there |

### Files created

| File | Purpose |
|------|---------|
| `reference/artifact-harvesting.md` | Single harvesting reference: discipline, criteria, hook flow, manifest, channel touchpoints |
| `tests/harvest/test-ait-harvest.py` | Unit tests for G1-G6 (CI: linux, macOS, Windows) |

**Verified on:** macOS (bash 5.3 and /bin/bash 3.2, Python 3.14). Windows and Linux: CI.

---

## v0.74.0 -- Deployed harness in ~/.aitools, machine profiles keyed by machine id, managed files with SOURCE as the source of truth, logging conformance (2026-10-27)

Covers 2026-10-03 to 2026-10-27: PRs #35-#131 and the commits made directly on main, including the untagged v0.73.3 (PR #35). Four lines of work land together:

- **Deployed harness.** A new `deploy-harness` builds `~/.aitools/{reference,registries,hooks,rules,skills,bin}` from the aitools repo and the dotprofile, records each rule's source in a manifest, retires removed rules, and runs in every `aitools install` and every `aitools` sync. Cursor gets the rules as `~/.cursor/rules/*.mdc`. The MDM `deploy/` gets a self-contained copy with a payload file.
- **Machine profiles (M3).** One native resolver (`aitools-profile.sh/.ps1`, no node) answers "which dotprofile" and "which machine profile is this machine". Profiles are keyed by the raw machine id, `aitools user init` registers the machine, `setup-user-config` is the only writer of `~/.aitools/config.json` (v3), and the generated `deploy/` resolves the profile on the target machine instead of baking one machine's values in at build time.
- **Managed files.** SOURCE is the source of truth: one review menu, adopt and merge write the repo in the same step (and commit and push when the target is in the dotprofile), JSON is reviewed field by field, every write is backed up, validated and restored on failure. Deploy state and the silent auto-merge are gone.
- **Logging conformance** (epic #21) across both installers, both entry points and 14 setup-script pairs, plus an audit-and-fix round (findings A-1..A-26) on the M3 code.

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Critical | Cross-machine propagation: `build-deploy.sh` picked one machine profile at build time (`machineAlias`, else hostname, else the first profile), interpolated its name and company into the generated scripts, and committed them to the dotprofile `deploy/` that every machine of the user runs; it also carried hardcoded `Jose` / `Nobul` / `jose@nobul.tech` defaults and ran `eval` on node output. The generated `setup-user-claude`, `-settings` and `-cursor` now carry the resolver and resolve the dotprofile and machine profile on the target machine; the defaults and the `eval` are removed. Incidents #78, #95, #109. ([#95](https://github.com/nobul-tech/aitools/pull/95)) |
| 2 | Critical | `aitools-install.ps1` Step 5 rebuilt `~/.aitools/config.json` from scratch: every key except `userRepoPath`, `machineAlias` and `googleDrives` was dropped, an invalid file was replaced without a trace, and `-DryRun` still wrote. Step 5 is now read-then-merge (temp file, validate, backup, move; key order kept; unchanged = no write; invalid JSON rebuilt with salvaged keys and a WARN row), the PS1 half of the RCA behind issue #11. ([#45](https://github.com/nobul-tech/aitools/pull/45)) |
| 3 | High | Review prompts died silently at end of input: bash `read < /dev/tty` returned 1 under `set -e`, PS1 called `.ToLower()` on `$null`. New `read_tty_choice` / `Read-ConsoleChoice` log a WARN and take the default (overwrite, backup kept). Issue #29. (PR #35) |
| 4 | High | `aitools install` on macOS/Linux was never interactive (installer ran with `< /dev/null`), while Windows install was. Both commands now follow one rule on every platform: interactive iff stdin is a terminal and not forced. The installers' gh-login and repos-path prompts use the same rule; their Step 3 read is EOF-safe. PS1 non-interactive detection unified (`Test-InteractiveConsole`). Issue #29. (PR #35) |
| 5 | High | `aitools install --force` / `-Force` never reached the installer, so install could not run non-interactively from a terminal. Both entry points now export `AITOOLS_FORCE=1` for install. (PR #35) |
| 6 | High | Fresh HOME: settings sync prompted for every profile key (and died at EOF) because `settings.json` did not exist yet. The library now creates it from the profile without prompting (PR #35, issue #31 library half), and `setup-user-settings` no longer exits early with "nothing to sync", so a fresh HOME gets `OK claude settings created` ([#44](https://github.com/nobul-tech/aitools/pull/44), caller half). |
| 7 | High | The `aitools` end-of-run summary had no row for a child script that failed, had a syntax error or failed to parse, and the log always said "exit 0". The entry points now load aitools-lib as soon as `repoPath` is read, log through it (`[ts] [aitools] [error] ...` instead of a bare `error:` on stderr), write an ERROR row per failed child with its real exit code, and `aitools install` without a terminal and without gh auth writes WARN + `Run: gh auth login`. Issues #22, #23, #25, #26, #27, #28. ([#37](https://github.com/nobul-tech/aitools/pull/37)) |
| 8 | High | `setup-user-settings.ps1`: the legacy-key migration never worked on Windows. It ran as `node <file> <profile>` but read `process.argv[1]` (the script), so every run backed up `profile.json`, printed a stack trace and left the legacy key in place; it now reads `argv[2]`. A failed sync was reported `OK verified` after `LogError`; it is now `ERROR claude settings sync failed` (bash: was a silent `set -e` abort). ([#44](https://github.com/nobul-tech/aitools/pull/44)) |
| 9 | High | `aitools-install.ps1` overrode the library's additive `Refresh-Path` with one that replaced `$env:Path` with the registry value, dropping session PATH additions for the installer and every child started after Step 8. The override is removed. ([#45](https://github.com/nobul-tech/aitools/pull/45)) |
| 10 | High | `setup-modal.sh/.ps1` decided `uv tool upgrade` / `uv tool install` / `pip install` by grepping their output: uv's exit-0 "Failed to hardlink" warning and pip's exit-0 resolver notice became ERRORs, and an exit-137 kill became OK. Exit codes now decide; upgrade output is logged before a migration or repair; modal missing from PATH after an exit-0 upgrade is an ERROR row; an unreadable Python version is an ERROR row (was a silent `set -e` exit). `setup-go.ps1`: a failed winget step is no longer followed by an OK row. ([#40](https://github.com/nobul-tech/aitools/pull/40)) |
| 11 | High | `setup-user-mcp.sh` exited 1 with no summary row when the claude CLI or Node.js was missing (incident #62), and `aitools install` / sync overwrote the hand-set chrome-devtools-mcp arguments the Claude Code web environment needs (incident #64). The scripts now write ERROR rows, and in Claude Code web register chrome-devtools with `--isolated --headless --chromeArg=--no-sandbox` (D-CHR2). The Chrome setup block imported only the first proxy CA certificate (incident #63); `setup-google-chrome` trusts every certificate of the bundle, matched by SHA-256 fingerprint (D-ENV9). ([#48](https://github.com/nobul-tech/aitools/pull/48)) |
| 12 | High | Incident #80: a dotprofile copy of a manifest hook shadowed `shared/hooks/` on the dev path (not on the MDM path), and `[a]dopt` wrote the dotprofile. `setup-user-hooks.sh/.ps1` now resolve manifest hooks from `shared/hooks/` then `scripts/` only, the same order as `build-deploy.sh`; a dotprofile copy is ignored with a WARN row; adopt writes the hook's own source file. Closed in the registry by [#65](https://github.com/nobul-tech/aitools/pull/65). ([#56](https://github.com/nobul-tech/aitools/pull/56), [#68](https://github.com/nobul-tech/aitools/pull/68)) |
| 13 | High | Incident #144: #56 reset the standing-order-guard sed check to observe, which re-allowed `sed -i`, `s///w` and redirect writes outside a pipeline. `MODE_SED` is back at enforce ([#60](https://github.com/nobul-tech/aitools/pull/60)); a change that only narrows what a check blocks now keeps its mode (hook-rollout.md), and the `sed -n '<N[,M]>p' <file>` exemption applies to single-line commands only ([#70](https://github.com/nobul-tech/aitools/pull/70)). Guard smoke: 40/40 under bash 5 and /bin/bash 3.2. |
| 14 | High | Incident #129: a merge the user accepted without adopting was silently reverted to the unchanged source by the next run's auto-deploy. Incident #130: bash deploy state needed node, and with node missing a valid `manifest.json` was moved aside as `.corrupt`. Deploy state, `try_auto_merge` / `Try-AutoMerge` and the shadow copies are removed; adopt and merge write the repo in the same step, so the next run verifies. Closes issue #30. ([#68](https://github.com/nobul-tech/aitools/pull/68)) |
| 15 | High | Bash `_merge_validate` always returned 0 (its last command was an assignment), so AI-merge validation never rejected any output on macOS/Linux. It now returns the validator's status. ([#68](https://github.com/nobul-tech/aitools/pull/68)) |
| 16 | High | Incident #114: `check-post-push.ps1` still read `reference/tool-versions.json` (removed in v0.69.0), so on Windows step 10 always failed and step 21 always skipped; steps 9, 10, 21 and 25 now read `registries/tool-registry.json` on both platforms. Incident #70: the `tool-ops-session-audit` hook looked for `tool-ops.json` under `reference/` and never ran; it runs again. ([#71](https://github.com/nobul-tech/aitools/pull/71)) |
| 17 | High | `setup-user-claude.sh/.ps1`: the machine profile fell back to the first profile when no alias or hostname matched (incident #76); interpolation corrupted values containing `&` or `$` (incident #110); the adopt filter turned `jose@nobul.tech` into `jose@{{PROFILE_COMPANY}}`; and a dotprofile resolver error replaced the personal `CLAUDE.md` with the shared template. The scripts now take the dotprofile and machine profile only from the lib wrappers, interpolate in one literal-safe pass (new token `{{USER_REPO_PATH}}`), reverse-tokenize longest value first, and on a resolver error deploy nothing (ERROR + exit 1). ([#83](https://github.com/nobul-tech/aitools/pull/83)) |
| 18 | High | The PS1 rules adopt path ran `git commit` without a pathspec, committing everything staged in the dotprofile; the bash path discarded git's stderr. Commit and push of a dotprofile adopt target now live in the library (`dotprofile_commit_push` / `Invoke-DotprofileCommitPush`): pathspec commit of that one file, non-prompting push, push failure = WARN + ACTION. ([#103](https://github.com/nobul-tech/aitools/pull/103)) |
| 19 | High | `Backup-File` / `Backup-Dir` (PS1) used `-Path`, so a name containing `[ ]` was a wildcard: no backup was made but `$script:BackupFileOk` reported success, and `Deploy-ManagedFile` relies on it. Both now use `-LiteralPath` and prune by a literal name prefix. ([9923a3c](https://github.com/nobul-tech/aitools/commit/9923a3c)) |
| 20 | Medium | Incident #86: `build-deploy.sh` replaced the dotprofile `deploy/` with `rm -rf` then `mv`, so a failed (or cross-file-system, partial) `mv` lost the last good `deploy/` with no backup. It now copies `deploy/` to `deploy.bak.<UTC>/` (verified with `diff -rq`, newest 5 kept; no backup = no build), builds in a temp dir, swaps on the same file system, deletes the old tree only after the swap, and restores it if a swap step fails; it warns when the dotprofile's git does not ignore the backups. ([#131](https://github.com/nobul-tech/aitools/pull/131)) |
| 21 | Medium | Pre-push step 7 required changes in the frozen `aitools/deploy/`, so every setup-script change failed it. It now rebuilds from the branch into a temporary copy of the dotprofile's committed tree and compares `deploy/`, naming each stale file; it skips when no dotprofile is configured ([#38](https://github.com/nobul-tech/aitools/pull/38); issue #32 closed after the macOS verification in [#55](https://github.com/nobul-tech/aitools/pull/55)). Pre-commit step 14 no longer counts `cargo install --list` as a source build. |
| 22 | Medium | `setup-rust.sh/.ps1`: `rustup update` kept only the last 3 output lines and was judged by grepping for "error"/"fatal"; a blank last output line aborted the bash script under `set -e` (issue #24, reproduced). Full output is logged, the exit code decides, and the ERROR row names the code and log path. `setup-typst.sh` removed cargo `typst-cli` and npm `typst` unconditionally with output discarded; now only when installed, logged, failures warned; a non-zero `brew upgrade` is an ERROR even without "error" in the output (C-F2). ([#38](https://github.com/nobul-tech/aitools/pull/38), [#40](https://github.com/nobul-tech/aitools/pull/40)) |
| 23 | Medium | `setup-pandoc.sh/.ps1` and `setup-typst.ps1`: no ERROR row before `exit 1` when Homebrew was missing; `brew upgrade` / `winget upgrade` exit codes and output dropped; conda and MacPorts cleanups ran under `2>/dev/null \|\| true` (a lone conda `pandoc-crossref` triggered a removal); an empty `typst --version` after install was not an error. All fixed (issue #23, #26a, C-F2). ([#39](https://github.com/nobul-tech/aitools/pull/39)) |
| 24 | Medium | `setup-vercelcli.sh/.ps1` and `setup-gh-cli.ps1`: missing ERROR rows when Homebrew or npm was missing, npm judged by grepping "ERR!", `npm uninstall` errors discarded, more than one row per outcome, and "not authenticated" with an ACTION but no WARN row. Each outcome now writes one row, exit codes decide, and the auth check follows the script-standards pattern. ([#41](https://github.com/nobul-tech/aitools/pull/41)) |
| 25 | Medium | `setup-user-cursor.sh/.ps1`: `brew install ripgrep` and the Cursor CLI installer were fire-and-forget (a failure aborted the script under `set -e`), install outcomes went into variables nothing read, and the node merge's warnings reached only the console. Outcomes now write `cursor cli` rows, node diagnostics are logged as `MSG:` / `WARN:` / `DETAIL:` lines, and a non-zero node exit is an ERROR row. ([#42](https://github.com/nobul-tech/aitools/pull/42)) |
| 26 | Medium | `setup-user-hooks.sh/.ps1`: seven early exits wrote no summary row, `adopt_managed_file` / `Adopt-ManagedFile` failures were ignored (piped to `Out-Null` in PS1), and the settings write had no error handling. Every early exit now writes a `claude hooks` ERROR row and a failed write or validation is an ERROR row instead of "Hooks deployed". ([#43](https://github.com/nobul-tech/aitools/pull/43)) |
| 27 | Medium | `build-deploy.sh` checked hooks against a hardcoded preflight list that had drifted from `hooks-manifest.json` (`block-explore-agent.sh` missing); it now reads the manifest, and `check-hook-parity.py` fails if a hardcoded list returns (post-push step 32, CI). A missing node now warns and skips the build (exit 0) so `aitools` Step 2 does not stop before the installer installs node; embed loops exit 1 on a missing source. Post-push step 27's `paste -sd ', '` lacked its `-` operand and aborted the checklist on BSD before step 32. Closes issue #9. ([#50](https://github.com/nobul-tech/aitools/pull/50)) |
| 28 | Medium | Incident #81: the `setup-user-hooks` reverse-discovery prompt used a bare `read < /dev/tty` and exited 1 with no error line at EOF; it now uses `tty_interactive` + `read_tty_choice` (PS1 twins) and takes `[s]kip` at EOF ([#56](https://github.com/nobul-tech/aitools/pull/56)). The same bare read in `setup-user-skills` reverse discovery is fixed in [#68](https://github.com/nobul-tech/aitools/pull/68) (issue #29, still open for the entry-point reads). |
| 29 | Medium | Managed-file library: PS1 compared case-insensitively, so a case-only local edit counted as `verified` (now `-ceq` / `Compare-Object -CaseSensitive`); adopting `ait-harvest.py` (which lives in `scripts/`) created a shadowing copy in `shared/hooks`; `setup-user-claude` substituted empty profile values, so an empty company matched everywhere. ([#68](https://github.com/nobul-tech/aitools/pull/68)) |
| 30 | Medium | Installer Step 5 and `setup-user-config`: a log message with a quote produced an invalid `deploy.jsonl` line; the writer's warnings were not counted; a relative repos path was rejected by the writer; a dry run wrote a temp file and created `~/.aitools`; the double-slash check could die of SIGPIPE under `pipefail` (a silent `set -e` exit); `mktemp -d` and `~/.aitools` creation were unchecked. ([#79](https://github.com/nobul-tech/aitools/pull/79) review fixes, shipped as [#89](https://github.com/nobul-tech/aitools/pull/89)) |
| 31 | Medium | `aitools user init`: the hooks step printed "Done" whatever its exit code (now exit 2 = "aborted by user", other failures = error, exit 1); config.json and profile.json were written without a backup (incident #97); Path 1 never saved the machine alias (incident #75); profiles were matched by the DNS-derived `os.hostname()` (incident #74). ([#82](https://github.com/nobul-tech/aitools/pull/82), [#86](https://github.com/nobul-tech/aitools/pull/86)) |
| 32 | Medium | `build-deploy.sh` inliners replaced every line that named the lib, comments included, so the deployed `aitool-ops` SKILL.md held about 2,700 lines of lib (incident #98). They now replace only the first line that loads the lib and fail the build when there is none. ([#95](https://github.com/nobul-tech/aitools/pull/95)) |
| 33 | Medium | Review fixes for #76/#77, which merged at earlier heads: `exception-set` refuses `via=alias` when this machine has an id (another machine would later honour the exception); `derive-config` no longer caches a hostname match as `machineAlias`; git missing is a warning, not a crash; an identical re-keep is `unchanged` with no commit; no auto-commit over uncommitted hand edits to profile.json; `//` in path values and relative bootstrap paths are rejected; an invalid profile.json gets its own ERROR row. ([#84](https://github.com/nobul-tech/aitools/pull/84)) |
| 34 | Medium | `ait-harvest.py`: a config.json with a UTF-8 BOM silently turned off session archiving, and a UTF-16, list or non-string config crashed the helper. It reads `utf-8-sig`, catches decode errors, and warns (instead of a detail line) when the configured dotprofile does not exist. `check-post-push` step 5 warns when the dotprofile was not found through config.json, since only that path is archived to. ([#90](https://github.com/nobul-tech/aitools/pull/90)) |
| 35 | Medium | JSON engines and resolver (audit A-6..A-9): perl `set` added a sibling key that differed only in case, which made profile.json unreadable to PowerShell's `ConvertFrom-Json`; PS `Set-JValue` matched case-insensitively; PS `exception-set` leaked its temp file on a failed write; write errors were worded differently by the two resolvers; engine-error exits logged nothing. Both engines now refuse a case twin with one message, and the resolvers print identical lines. ([#108](https://github.com/nobul-tech/aitools/pull/108)) |
| 36 | Medium | B8 consumers on a dotprofile resolver error (audit A-22..A-24, A-26): `check-lib` reset the lib's error count, so a broken dotprofile passed a check run (now a WARN step 0); `setup-user-skills.ps1` wrote a non-canonical `ERROR skills skipped` row; `setup-user-cursor` logged an info line instead of an error; the PS1 cli-config dry run wrote no row. ([#109](https://github.com/nobul-tech/aitools/pull/109)) |
| 37 | Medium | `setup-user-claude` and `build-deploy` (audit A-19, A-20, A-25, A-26): the generated PS1 left its `aitools-embed-*` temp dir and `AITOOLS_PROFILE_PS1` behind on an early exit (now `finally`); `build-deploy` wrote ANSI codes and duplicate child lines into deploy.log; the scripts detected the hostname themselves (now the lib's `AITLIB_MACHINE_HOSTNAME`); a dry run wrote no `claude.md` row, and the PS1 compare always reported "differs" (trailing newline). ([#112](https://github.com/nobul-tech/aitools/pull/112)) |
| 38 | Medium | `setup-user-config` (audit A-10, A-11): ERROR + ACTION rows had no log line carrying the instruction; the bash EXIT trap's removals were unchecked; the resolver used one message for "not v2" and "no profiles object"; a config.json key differing from a managed key only in case failed the merge with the reason at detail level only. ([#114](https://github.com/nobul-tech/aitools/pull/114)) |
| 39 | Medium | Lib relay (audit A-2..A-4): a child that died before writing its own summary row (a `set -e` abort, exit 127, a pwsh parse error) vanished from the end-of-run panel; `run_child_relayed [--summary-tool TOOL]` / `Invoke-ChildRelayed` now add one ERROR row when the child wrote none (`script failed (exit N)`, `aborted (exit 2)`, `logged errors (exit 0)`). The machine-profile wrapper's "resolver missing" path now writes its ACTION; the exit-code file removal is checked. ([#115](https://github.com/nobul-tech/aitools/pull/115)) |
| 40 | Medium | Installers and `user init` (audit A-1, A-12..A-18): an unwritable `deploy.jsonl` ended the bash installer mid-step with no summary (now one warning, records skipped); the installers' private relay copies had diverged from the lib's (bash did not count error lines, PS1 did not strip CR/ANSI); user init's children were not relayed or counted; `--alias` without a value printed a raw stderr line; on PS1, `New-Item -Force -ErrorAction Stop` returned `$null` without an error when a parent was a file, so Step 3 carried on (now `[IO.Directory]::CreateDirectory` + check). ([#116](https://github.com/nobul-tech/aitools/pull/116)) |
| 41 | Medium | A failed deploy-state update wrote an empty `manifest.json`, losing all deploy history; node failures are now checked (PR #35, issue #30). Deploy state itself was later removed (row 14). |
| 42 | Medium | `backup_file` / `Backup-File`: a failed copy aborted the run or threw; it now warns and proceeds, per `config-file-safety.md`; pruning failures are logged. (PR #35, issue #30) |
| 43 | Medium | Reviewed diffs reached `deploy.log` only as raw unprefixed lines, and only when over 40 lines (bash) or never (PS1). Every diff line is now a `[detail]` record at every size. (PR #35, issue #30) |
| 44 | Low | Pre-push step 2: the blocklist pattern `scratch\.` flagged any file named `scratch.*`, including the rule `shared/rules/scratch.md`; narrowed to `scratch\.(txt\|sh\|ps1\|py\|js\|log\|out\|json)$` in both check scripts. ([#70](https://github.com/nobul-tech/aitools/pull/70)) |
| 45 | Low | Incident #82: standing-order-guard blocked read-only `sed -n '<range>p' <file>` as if it edited the file. Exempt since [#56](https://github.com/nobul-tech/aitools/pull/56) (numeric or `$` addresses, no `-i`, `w` or redirect; single-line since #70). |
| 46 | Low | `setup-user-cursor.ps1` turned the string `"false"` into `$true` for `vimMode` (`[bool]` cast); an unreadable or corrupt profile.json went to node stderr only, never logged or counted; on a dotprofile resolver error the cli-config merge wrote the default preferences over the user's choices (now skipped with an ERROR row). ([#92](https://github.com/nobul-tech/aitools/pull/92)) |
| 47 | Low | The lib profile runner rewrote every exit 0/1 without a `via` line to exit 2, so `register` and `migrate` read as errors and `user init` carried two private runners. The runner now trusts a `result` line (and a bare value for `hostname` / `machine-id`), and user init uses it. ([#113](https://github.com/nobul-tech/aitools/pull/113)) |
| 48 | Low | `aitools install` ran the config writer twice (Step 5 with the bootstrap flags, then inside deploy-harness at Step 8b). Step 8b now passes `--skip-config` / `-SkipConfig` when Step 5 ran the writer (row `OK config.json n/a (written by installer)`). ([#130](https://github.com/nobul-tech/aitools/pull/130)) |
| 49 | Low | `build-deploy.sh`: the MDM snapshot's `trap 'rm -rf "$MDM_TMP"' EXIT` replaced the `BUILD_TMP` trap, so `BUILD_TMP` leaked on every build ([#111](https://github.com/nobul-tech/aitools/pull/111)); dead `claude.autoMemory` / `alwaysThinking` / `effortLevel` parsing logged wrong values and was removed (generated `deploy/` byte-identical; [#45](https://github.com/nobul-tech/aitools/pull/45)). |
| 50 | Low | `checks.jsonl` run_start recorded `"os":"Windows"` for PS1 checks on every platform; now the real platform. (PR #35, issue #30) |
| 51 | Low | `repair_uv_tool_env` decided success by grepping for `error.*failed` and had a piped `[ -n ] && log` loop that aborts under `set -e`; it now uses uv's exit code and an `if` loop. (PR #35, issues #24, #27) |
| 52 | Low | `ReadConfigKey` printed its parse warning with `Write-Host` (not logged, not counted); `Get-DeployShadow` and `Try-AutoMerge` swallowed errors silently. All now log a WARN. (PR #35, issue #25) |

### New features

| # | Change |
|---|--------|
| 53 | **Deployed harness: `scripts/deploy-harness.sh` / `.ps1`.** Builds `~/.aitools/{reference,registries,hooks,rules,skills,bin}` (Windows `%USERPROFILE%\.aitools`) from git-tracked files only: `reference/**`, `registries/**`, `shared/hooks` + `.claude/hooks`, `shared/skills` + `.claude/skills` (whole directories), `shared/rules` + `.claude/rules` + dotprofile `claude/rules` (one flat dir), and the three bin CLIs. Every file goes through `deploy_managed_file` (summary tool `harness files`, adopt target = the repo file); name conflicts are case-insensitive, first source wins, each skipped duplicate is `log_error` + an ERROR row; `config.json` is generated by calling `setup-user-config`. Flags `--dry-run`, `--force`, `--help`, `--skip-config`; exit 0 / 1 / 2 (user abort). ([#88](https://github.com/nobul-tech/aitools/pull/88), [#111](https://github.com/nobul-tech/aitools/pull/111)) |
| 54 | **Rules manifest and retired rules.** deploy-harness writes `~/.aitools/rules/.aitools-rules-manifest` (`<name><TAB><shared\|aitools\|dotprofile\|retired>`) on every run. A rule whose source was removed is backed up, removed and kept as a `retired` line; only a source listed in this run can retire a rule, so a missing dotprofile never deletes user rules; names compare case-insensitively; invalid lines are ignored with a warning. ([#100](https://github.com/nobul-tech/aitools/pull/100)) |
| 55 | **deploy-harness runs everywhere.** New installer Step 8b (after Node) runs it through the lib relay, and it is the first entry of the `aitools` sync deploy list on both platforms (the separate `setup-user-config` entry and the installer's own `~/.aitools/bin` copy step are gone). Exit 2 from a review `[x]abort` ends the whole run with exit 2 and `WARN harness files aborted by user`; exit 1 is an ERROR row and the run continues. The installer exports `AITOOLS_RUN_ID`, so its records and the relayed children share one run id. ([#106](https://github.com/nobul-tech/aitools/pull/106)) |
| 56 | **MDM deploy-harness.** `build-deploy.sh` generates `<dotprofile>/deploy/deploy-harness.sh/.ps1`, self-contained: the harness snapshot (`git ls-files` per source, exec bits, sizes and SHA-256) is embedded at build time, sections are cut at `# --- BEGIN/END <name> (extracted\|replaced by build-deploy) ---` markers, and the dev and MDM paths give byte-identical `~/.aitools` trees. The snapshot moved into `deploy/deploy-harness.payload` (scripts 2.28 MB / 2.31 MB down to about 177 KB / 191 KB in the #111 fixture build, under the Intune 1 MB / 200 KB script limits; the later lib growth of #113/#115 takes `deploy-harness.ps1` to 202,519 B, and since #115 (which carries #120's code, FX-12) any generated script over a limit is a build WARN, not a FAIL, so `deploy-harness.ps1` cannot ship as an Intune platform script until FX-35 deduplicates the inlined lib); a damaged or missing payload is an ERROR and nothing is deployed; on an endpoint with no bootstrap keys the config writer is skipped (`OK config.json n/a (no bootstrap)`, exit 0). `deploy/` also gets `setup-user-config`, `aitools-profile` and `aitools-json`. ([#93](https://github.com/nobul-tech/aitools/pull/93), [#111](https://github.com/nobul-tech/aitools/pull/111)) |
| 57 | **Cursor rules fan-out.** `setup-user-cursor.sh/.ps1` step 4 converts `~/.aitools/rules/*.md` into Cursor user rule files `~/.cursor/rules/<name>.mdc` (frontmatter added, Claude Code `paths:` become `**/`-anchored `globs:`, a generated-file marker line), additive, through `deploy_managed_file` with no adopt target. Since #110 it fans out only `shared` and `dotprofile` rules and removes the `.mdc` of `aitools` and `retired` rules that the fan-out created (a user's own `.mdc` is never removed). ([#87](https://github.com/nobul-tech/aitools/pull/87), [#110](https://github.com/nobul-tech/aitools/pull/110)) |
| 58 | **Native profile resolver: `scripts/aitools-profile.sh` / `.ps1`.** Identical behaviour in bash (with a module-free perl JSON engine that keeps key order) and PowerShell, no node. Commands: `user-repo-path`, `machine-id`, `hostname`, `resolve`, `derive-config`, `snapshot`, `register`, `exception-get`, `exception-set`, `migrate`. Raw machine ids (macOS IOPlatformUUID, Windows MachineGuid, Linux machine-id); macOS hostname from `scutil --get LocalHostName` only. Exit codes 0 ok, 1 not found, 2 error, 3 refused, 4 alias in use; dotprofile writes commit only profile.json and push (N-Q2). ([#73](https://github.com/nobul-tech/aitools/pull/73), [#76](https://github.com/nobul-tech/aitools/pull/76), [#86](https://github.com/nobul-tech/aitools/pull/86)) |
| 59 | **Machine profiles keyed by machine id.** `profiles.<machine id>` replaces `profiles.<alias>` (the human name moves to an `alias` field); legacy alias-keyed profiles are still read, and `migrate` re-keys them in place (order-preserving `rename` op added to both JSON engines). `register --claim KEY`, `--allow-duplicate-alias`, `--create`. Commander decision 5 (2026-10-22). ([#86](https://github.com/nobul-tech/aitools/pull/86)) |
| 60 | **`aitools user init` registers this machine.** Resolves first, then offers a menu (profiles no machine owns are numbered; another machine's are shown and cannot be picked) or takes `--alias`; registers through `aitools-profile register`, migrates legacy profiles, scaffolds a missing profile.json, and keeps its own run summary. Non-interactive without `--alias` = ERROR + ACTION. ([#82](https://github.com/nobul-tech/aitools/pull/82), [#86](https://github.com/nobul-tech/aitools/pull/86)) |
| 61 | **Single config.json writer: `scripts/setup-user-config.sh` / `.ps1`.** Node-free read-then-merge of the managed keys (`version` 3, `meta`, `reposPath`, `repoPath`, `googleDrives`, `githubUser`, `userRepoPath`, `machineId`, `machineAlias`); outcomes created / updated / verified / recovered / dry run; never prompts, never exits 2; byte-identical output from both writers. Both installers' Step 5 call it; `--machine-id`, deprecated `--machine-alias` (one release), and `--no-machine` / `-NoMachine` (the caller owns machine registration, so the writer adds no duplicate ERROR/ACTION). JSON engines `scripts/aitools-json.pl` / `.ps1`. ([#77](https://github.com/nobul-tech/aitools/pull/77), [#79](https://github.com/nobul-tech/aitools/pull/79), [#86](https://github.com/nobul-tech/aitools/pull/86), [#98](https://github.com/nobul-tech/aitools/pull/98)) |
| 62 | **aitools-lib profile wrappers.** `resolve_user_repo_path` / `Resolve-UserRepoPath`, `resolve_machine_profile` / `Resolve-MachineProfile`, `tool_exception_get` / `Get-ToolException`, `tool_exception_record` / `Set-ToolException`, with prefixed result globals (`AITLIB_*`, `$script:AitLib*`), no top-level assignment, one ACTION row per run, and a Git Bash -> pwsh branch. Every consumer now asks them: `setup-user-claude`, `-settings`, `-skills`, `-cursor`, `check-lib` (SD-7). ([#80](https://github.com/nobul-tech/aitools/pull/80), [#83](https://github.com/nobul-tech/aitools/pull/83), [#90](https://github.com/nobul-tech/aitools/pull/90), [#91](https://github.com/nobul-tech/aitools/pull/91), [#92](https://github.com/nobul-tech/aitools/pull/92)) |
| 63 | **Generated `deploy/` resolves on the target machine.** `build-deploy.sh` embeds the resolver, lib and JSON engine (bash heredocs, PS1 here-strings) into `setup-user-claude`, `-settings` and `-cursor`, which write them to a temp dir at run time; `setup-user-claude` and `setup-user-cursor` become pure extracts of `scripts/` (the live dotprofile wins, else a build-time profile snapshot, template and rules); the build takes `AITOOLS_USER_REPO_PATH` from the entry points. Pre-push step 7 dry-runs the generated resolver consumers. ([#95](https://github.com/nobul-tech/aitools/pull/95)) |
| 64 | **Managed files: SOURCE is the source of truth.** One review menu `[o]verwrite / [a]ccept & adopt / [m]erge & adopt / [s]kip / [x]abort`; adopt and merge write the repo file in the same step; `review_json_fields` / `Review-JsonFields` review JSON per key path (a LOCAL-only field is kept, offered for adopt); every write is snapshotted, backed up, validated and restored on failure (`failed` outcome, ERROR row, run continues); `ADOPT_FILTER` / `-AdoptFilter` for CLAUDE.md. Removed: deploy state, auto-merge, shadow copies. ([#68](https://github.com/nobul-tech/aitools/pull/68)) |
| 65 | **Platform and environment detection API.** `AITOOLS_PLATFORM` (+ `IS_LINUX`), `AITOOLS_ENVIRONMENT` (`claude-code-web` / `local`; override > `CLAUDE_CODE_REMOTE=true` > `local`), `is_claude_code_web` / `Test-ClaudeCodeWeb`, `write_environment_skip` / `Write-EnvironmentSkip` (`OK n/a (<environment>)`), and a canonical block for hooks. Decisions D-ENV0..D-ENV9. ([#48](https://github.com/nobul-tech/aitools/pull/48)) |
| 66 | **Google Chrome as a managed tool for Claude Code web.** Registry entries `google-chrome` and `nss-tools`, an `environments.claude-code-web` entry for chrome-devtools-mcp, and `scripts/setup-google-chrome.sh/.ps1` (Chrome, `libnss3-tools`, root's NSS store with the agent-proxy CA bundle; `n/a` elsewhere), installer Step 20b. Decisions D-CHR1..D-CHR3. ([#46](https://github.com/nobul-tech/aitools/pull/46), [#48](https://github.com/nobul-tech/aitools/pull/48)) |
| 67 | **`/delegate` skill (user level).** The delegation duty as a skill: eight prompt elements (identity; rules and CLAUDE.md files; skills; operational learning; conflict priority; `WRITE_BLOCKED`; access; name prefix D-DEL1), a prompt skeleton, environment limits, verifying what comes back, delegates shipping their own PRs (D-DEL4), running several delegates at once, conflict priority (D-DEL6: the commander's words, then the prompt, then skills), and versions instead of drafts (D-DEL5). v2.0 absorbs the mission packet. `delegation-duty-guard.sh` gained the `md-prefix` element and a `MODE_DUTY` switch (observe). ([#47](https://github.com/nobul-tech/aitools/pull/47), [#51](https://github.com/nobul-tech/aitools/pull/51), [#54](https://github.com/nobul-tech/aitools/pull/54), [#62](https://github.com/nobul-tech/aitools/pull/62), [6686c16](https://github.com/nobul-tech/aitools/commit/6686c16), [d3efa87](https://github.com/nobul-tech/aitools/commit/d3efa87)) |
| 68 | **`/tool-adopt` skill (user level).** Carries a managed tool to supported on a platform and environment: runs `/tool-eval` when there is no approved method, writes the registry entry through `/tool-registry`, writes and wires the setup scripts, and verifies. ([#69](https://github.com/nobul-tech/aitools/pull/69)) |
| 69 | **Seven governance skills at user level.** `tool-ops`, `tool-eval`, `tool-registry`, `harvest`, `incident`, `glossary` and `frameworks` moved from `.claude/skills/` to `shared/skills/` (deployed to `~/.claude/skills` and `~/.cursor/skills`), each with a "Where the files live" section; `audit` and `governed-data` stay project level. New pre-commit step 21 (`scripts/check-skill-levels.py`): a skill name may exist at one level only (`shared/skills`, `.claude/skills`, dotprofile `claude/skills`). Re-land of #74. ([#128](https://github.com/nobul-tech/aitools/pull/128)) |
| 70 | **Pre-commit step 20, path references.** `scripts/check-path-refs.py` (stdlib Python, used by both check scripts) fails when a skill, rule, Cursor rule, reference doc, hook, script or CLAUDE.md cites a repo path that does not exist; intentional citations live in `scripts/check-path-refs-allow.txt` with one reason each. It found 70 dead references, all repointed. ([#71](https://github.com/nobul-tech/aitools/pull/71)) |
| 71 | **Package path scaffold.** `scripts/build-package.sh` (commands `stage`, `pkg`, `intune`, `deb`, `all`; `--ref`, `--version`, `--out`, `--dry-run`) and launcher stubs under `packaging/{macos,windows,linux}`, with `tests/build-package/test-cli.sh` (32 cases). The four build functions are v1.0 stubs that log ERROR and exit 1 until batches B2/B8/B9/B10 of `plans/build-package/implementation-plan.md`. ([568fb5b](https://github.com/nobul-tech/aitools/commit/568fb5b)) |

### Improvements

| # | Change |
|---|--------|
| 72 | **Readable managed-file review diff.** The diff now runs LOCAL -> SOURCE ("what `[o]verwrite` changes on this machine"), with `--- this machine <path>` / `+++ repo <path>` headers, a one-line legend, red/green on a terminal (off with `NO_COLOR` or `TERM=dumb`), and menu lines that say what each choice does to the lines shown. Bash and PS1 run the same pinned `git diff --no-index` and print byte-identical output (the PS1 `Compare-Object` listing is gone); diffs over 40 lines are truncated to 30 on screen, in full in deploy.log. ([#81](https://github.com/nobul-tech/aitools/pull/81)) |
| 73 | **Logging conformance (epic #21), batches C2-C11b.** Both entry points and both installers log through aitools-lib (C-F9); `rustup`, uv, pip, brew, npm, winget and Chocolatey calls are decided by exit code, their output goes to the log as detail lines, and every outcome writes exactly one summary row in `setup-rust`, `-typst`, `-pandoc`, `-modal`, `-go`, `-vercelcli`, `-gh-cli`, `-user-cursor`, `-user-hooks` and `-user-settings` (both languages). Rows 7-10 and 22-26 list the defects. Logging audit counts fell on every batch (for example A4 316 -> 277, A5 23 -> 11). ([#37](https://github.com/nobul-tech/aitools/pull/37)-[#45](https://github.com/nobul-tech/aitools/pull/45)) |
| 74 | **Lib relay for child scripts.** `relay_child_log` / `Send-ChildLog`, `run_child_relayed` / `Invoke-ChildRelayed` and `jsonl_record` / `Write-JsonlRecord` moved into aitools-lib (byte-identical JSONL records from bash and PowerShell; warnings counted; streams so a child's prompt shows before its read); installer Step 5, Step 8b and `user init` use them, and the installers' private copies are gone. ([#86](https://github.com/nobul-tech/aitools/pull/86), [#106](https://github.com/nobul-tech/aitools/pull/106), [#115](https://github.com/nobul-tech/aitools/pull/115), [#116](https://github.com/nobul-tech/aitools/pull/116)) |
| 75 | **Commit and push of dotprofile adopt targets in the library.** `deploy_managed_file` accept & adopt and merge & adopt, and JSON field adopt, commit (pathspec, that file only) and push when the target is in the dotprofile; result global `AITLIB_DOTPROFILE_PUSH` (`committed-pushed`, `unchanged`, `commit-failed`, `push-failed`, `not-dotprofile`). Adopt targets in the aitools repo stay working-tree changes. ([#103](https://github.com/nobul-tech/aitools/pull/103)) |
| 76 | **Retired the `aitool-ops` and `aitool-eval` reference cards** and their project trigger rules (`.claude/rules/aitool-ops.md`, `aitool-eval.md`): with `/tool-ops` and `/tool-eval` at user level, the snapshot cards only duplicated and drifted from their sources (incident #123). Card-only content folded into `reference/tool-evaluation-playbook.md`, `reference/tool-ops-claude-code.md`, `/tool-eval` and `/tool-ops`. Re-land of #75. ([#129](https://github.com/nobul-tech/aitools/pull/129)) |
| 77 | **Registry layout.** `registries/tool-versions.json` deleted (every version it held is in `tool-registry.json`); `reference/tool-registry.md` deprecated in favour of the `/tool-registry` skill; every stale `reference/<registry>.json` path repointed to `registries/`; pre-commit step 16 (capability bypass) has the same pattern on both platforms and also covers `tool-ops.json` and `.cursor/rules/`; `/incident` reads the whole registry and takes the next id across `incidents` and `closed` (incidents #84, #122) and records `correctiveAction` on close. ([#71](https://github.com/nobul-tech/aitools/pull/71)) |
| 78 | **Pre-push step 7 runs on every push** (it missed `reference/`, `registries/`, `.claude/*` and `deploy-harness.*`, so a stale dotprofile `deploy-harness.*` went unnoticed) ([8e490d7](https://github.com/nobul-tech/aitools/commit/8e490d7)); it passes its temp dotprofile copy explicitly and unsets `AITOOLS_PROFILE_FILE` / `AITOOLS_MACHINE_ALIAS` so an exported value can never steer the rebuild into the real dotprofile, removes the copy's committed `deploy/` first so a skipped build fails the step, and dry-runs the generated resolver consumers ([#95](https://github.com/nobul-tech/aitools/pull/95)). |
| 79 | **`/tool-ops` reads per-tool ops references from `~/.aitools/reference/` first**, then the aitools repo (via `repoPath`); writes go to the repo copy only. ([#85](https://github.com/nobul-tech/aitools/pull/85)) |
| 80 | **CI** (`.github/workflows/check.yml`, macOS bash 5 and `/bin/bash` 3.2, Linux, Windows where the suite supports it) now runs `tests/logging` ([#37](https://github.com/nobul-tech/aitools/pull/37)), `tests/managed-files` ([#68](https://github.com/nobul-tech/aitools/pull/68), [#103](https://github.com/nobul-tech/aitools/pull/103)), `tests/profile` test-profile, test-config, test-lib, test-user-init and test-install ([#73](https://github.com/nobul-tech/aitools/pull/73), [#77](https://github.com/nobul-tech/aitools/pull/77), [#80](https://github.com/nobul-tech/aitools/pull/80), [#86](https://github.com/nobul-tech/aitools/pull/86), [#116](https://github.com/nobul-tech/aitools/pull/116)), `tests/claude-mdm` ([#112](https://github.com/nobul-tech/aitools/pull/112)), `tests/build-deploy` ([#131](https://github.com/nobul-tech/aitools/pull/131)) and `check-hook-parity.py` with all four arguments ([#50](https://github.com/nobul-tech/aitools/pull/50)). `tests/deploy-harness`, `deploy-harness-mdm`, `hookin`, `rules-fanout-cursor`, `b8-consumers` and `build-package` exist but are not in CI yet (open PR #117). |

### Documentation

| # | Change |
|---|--------|
| 81 | `interactive-menus.md`: non-interactive fallback names `--force`, EOF, and the installers' prompts (PR #35), mirrored in `.cursor/rules/interactive-menus.mdc` ([#36](https://github.com/nobul-tech/aitools/pull/36)). `script-standards-detail.md` exemptions table re-synced with the code (PR #35, [#38](https://github.com/nobul-tech/aitools/pull/38)-[#41](https://github.com/nobul-tech/aitools/pull/41)). Plan `plans/linux-install-hardening.md`: PR C1-C10 sections, decisions C-F7..C-F10, the logging audit plan. |
| 82 | Managed-file spec rewritten to the source-of-truth model: `reference/managed-file-deployment.md` (state machine, interface contract, content sources incl. the deployed harness, caller responsibilities incl. `dotprofile_commit_push`, backup policy for `deploy/`), `.claude/rules/managed-file-deployment.md`, `interactive-menus.md` and the "Managed-file review choices and merge" section of `agentic-standards.md`, with `.mdc` twins; D-TS13 reversed (bare exit 2 = user abort, no marker file). ([#63](https://github.com/nobul-tech/aitools/pull/63), [#70](https://github.com/nobul-tech/aitools/pull/70), [#99](https://github.com/nobul-tech/aitools/pull/99), [#106](https://github.com/nobul-tech/aitools/pull/106), [#130](https://github.com/nobul-tech/aitools/pull/130), [#131](https://github.com/nobul-tech/aitools/pull/131)) |
| 83 | New user rules `shared/rules/hook-lifecycle.md` (one source per hook, adopt target, user-created hooks, retirement) and `shared/rules/scratch.md`; `/scratch` skill rewritten to match the hooks and `ait-harvest.py` (nothing in scratch is deleted; session dir names of 10 characters or fewer); `hook-rollout.md` (+ `.mdc`) synced with the deployed guard (real mode variables, log path, incident #61). ([#47](https://github.com/nobul-tech/aitools/pull/47), [#60](https://github.com/nobul-tech/aitools/pull/60), [#61](https://github.com/nobul-tech/aitools/pull/61), [#70](https://github.com/nobul-tech/aitools/pull/70)) |
| 84 | `reference/tool-support-decision-tree.md` (rev 5 plus the gate decisions: D-TS10..D-TS12, D-TS13 reversed, T-Q1/T-Q4/T-Q5/T-Q9, N-Q1/N-Q2/N-Q6) and the 95 tool-support gate decisions in `plans/tool-support-and-machine-profile.md` with a ROADMAP row. ([#67](https://github.com/nobul-tech/aitools/pull/67), [#78](https://github.com/nobul-tech/aitools/pull/78), [#101](https://github.com/nobul-tech/aitools/pull/101)) |
| 85 | M3 docs: `reference/user-repo.md` (resolution, registration, machine-id keyed profiles, config schema v3, tokens), `reference/logging.md` (library-style tools), `reference/script-standards-detail.md` ("Library-style tools", `aitools-profile` logging override, `harness files` tool name), glossary terms, `/tool-adopt`, and the intents of the resolver, `setup-user-config` and `shared/claude-shared.md`. ([#101](https://github.com/nobul-tech/aitools/pull/101), [#105](https://github.com/nobul-tech/aitools/pull/105), [#130](https://github.com/nobul-tech/aitools/pull/130)) |
| 86 | Harness docs: `reference/harness.md` "Deployed harness (`~/.aitools`)", `.claude/rules/aitools-workspace.md` user-scoped rows, `.claude/rules/deploy-paths.md` (+ `.mdc`: MDM run order, extract + embed, the third parallel package path and its Equivalence section, the `deploy/` backup), `cross-platform.md` (Windows repos under `%USERPROFILE%\repos\`, supported platforms and environments), new `reference/tool-ops-cursor.md` and a `tools.cursor` tool-ops entry. ([#88](https://github.com/nobul-tech/aitools/pull/88), [#99](https://github.com/nobul-tech/aitools/pull/99), [#131](https://github.com/nobul-tech/aitools/pull/131), [5494d93](https://github.com/nobul-tech/aitools/commit/5494d93), [32bf20c](https://github.com/nobul-tech/aitools/commit/32bf20c)) |
| 87 | New `reference/rules.md` v1.0: what a rule is, how rules point to skills and references, scopes and deployment, decisions R-1..R-5; linked from `documentation-standards.md`, `frameworks.md` and `harness.md`. ([60e7fd7](https://github.com/nobul-tech/aitools/commit/60e7fd7), [b2b9b60](https://github.com/nobul-tech/aitools/commit/b2b9b60)) |
| 88 | Registry and evaluations: complete `tools.claude-code` entry (purpose, install, update, delivery provenance verified on macOS, health yellow, maintenance) and `reference/evaluations/claude-code-macos-2026-10-21.md` (status stale); `reference/tool-ops-google-chrome.md` and `reference/evaluations/google-chrome-linux-2026-10-05.md`. `reference/tool-ops-claude-code.md`: sub-agent `.md` name block (#26), `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` (#27), the launch-path table for who can delegate (Agent tool vs Workflow agents, probes 2026-10-21 and 2026-10-26). ([#46](https://github.com/nobul-tech/aitools/pull/46), [#47](https://github.com/nobul-tech/aitools/pull/47), [#59](https://github.com/nobul-tech/aitools/pull/59), [#64](https://github.com/nobul-tech/aitools/pull/64), [#70](https://github.com/nobul-tech/aitools/pull/70), [bc4aad1](https://github.com/nobul-tech/aitools/commit/bc4aad1)) |
| 89 | Incident registry: #61-#73 ([#47](https://github.com/nobul-tech/aitools/pull/47), [#48](https://github.com/nobul-tech/aitools/pull/48)), #74-#86 ([#52](https://github.com/nobul-tech/aitools/pull/52)), #87-#145 with #80-#82 closed ([#65](https://github.com/nobul-tech/aitools/pull/65)), #146-#171 ([#127](https://github.com/nobul-tech/aitools/pull/127)); #52 and #53 closed for v0.73.2 ([#34](https://github.com/nobul-tech/aitools/pull/34)). Registry now 164 incidents and 7 closed, ids 1-171. |
| 90 | `reference/README.md` rewritten to list every current file; the `reference/framework-*.md` files cite the `/frameworks`, `/incident`, `/tool-ops` and `/glossary` skills instead of registry JSON paths ([#45](https://github.com/nobul-tech/aitools/pull/45)); `documentation-standards.md` "Skill placement" (folder decides level, one name in one place) and `shared/README.md` ([#128](https://github.com/nobul-tech/aitools/pull/128)). |
| 91 | `CLAUDE.md` "Channel exception": handoffs, `relay.md`, `plans/` and `CLAUDE.md` are committed directly to main, without a worktree or PR. ([5976553](https://github.com/nobul-tech/aitools/commit/5976553), [1af8851](https://github.com/nobul-tech/aitools/commit/1af8851)) |
| 92 | Plans and mission records (versions, tracked): `plans/build-package/` (design, implementation plan B0-B14, 116 remediations, pending doc edits, MDM Windows tool findings v1.1), `plans/rules-fanout-claude.md`, `plans/skills-and-rules-fanout.md`, `plans/fan-plan-reconciliation.md`, and the session 360aa8f3-8 and 10cf255a-c handoffs and mission folders. ([#53](https://github.com/nobul-tech/aitools/pull/53), [#55](https://github.com/nobul-tech/aitools/pull/55), [#57](https://github.com/nobul-tech/aitools/pull/57), [#58](https://github.com/nobul-tech/aitools/pull/58), [#66](https://github.com/nobul-tech/aitools/pull/66), [#94](https://github.com/nobul-tech/aitools/pull/94), [#96](https://github.com/nobul-tech/aitools/pull/96), [#97](https://github.com/nobul-tech/aitools/pull/97), [#102](https://github.com/nobul-tech/aitools/pull/102), [#104](https://github.com/nobul-tech/aitools/pull/104), and direct commits) |
| 93 | v0.74.0 docs scrub: every rule and its Cursor twin, the reference docs, README, ROADMAP, `shared/claude-shared.md`, `shared/cursor-rules/user-rules.md` and the skills corrected against the code (audits S3-MA-ScrubRules, -ScrubReference, -ScrubTop v1.0): the frozen aitools `deploy/`, `ADOPT_FILTER` / `-AdoptFilter`, the hooks that exist vs only designed, the `~/.aitools` rules manifest and retired rules, the checklists' steps 14-21 / 17b / 23-28, Claude Code 2.1.309, eight delegation elements, harvester behaviour, README deploy and check sections. The review-after wording of `sources-of-truth.md` is not in this release (blocked). ([#132](https://github.com/nobul-tech/aitools/pull/132)) |

### Files created

| File | Purpose |
|------|---------|
| `scripts/deploy-harness.sh` / `.ps1` | Build the deployed harness in `~/.aitools`, rules manifest, retire removed rules |
| `scripts/aitools-profile.sh` / `.ps1` | Native resolver: dotprofile, machine profile, registration, tool exceptions, migrate |
| `scripts/aitools-json.pl` / `.ps1` | Order-preserving JSON engines shared by the resolver and the config writer |
| `scripts/setup-user-config.sh` / `.ps1` | The only writer of `~/.aitools/config.json` (v3) |
| `scripts/setup-google-chrome.sh` / `.ps1` | Chrome and its NSS/CA setup for Claude Code web; `n/a` elsewhere |
| `scripts/build-package.sh` | Package-path build CLI (v1.0 stubs) |
| `scripts/check-path-refs.py`, `scripts/check-path-refs-allow.txt` | Pre-commit step 20: dead repo path references |
| `scripts/check-skill-levels.py` | Pre-commit step 21: one skill name at one level |
| `packaging/macos/*`, `packaging/windows/*`, `packaging/linux/*` | Package launcher stubs (PKG postinstall and LaunchAgent, Intune install/detect, .deb control/postinst) |
| `shared/rules/hook-lifecycle.md`, `shared/rules/scratch.md` | User-level rules |
| `shared/skills/delegate/` (+ `tests/expected-behaviors.md`), `shared/skills/tool-adopt/` | User-level skills |
| `shared/README.md` | Map of `shared/` folders to deploy targets; the one-name rule |
| `reference/tool-support-decision-tree.md`, `reference/rules.md`, `reference/tool-ops-cursor.md`, `reference/tool-ops-google-chrome.md` | References |
| `reference/evaluations/claude-code-macos-2026-10-21.md`, `reference/evaluations/google-chrome-linux-2026-10-05.md` | Tool evaluations |
| `tests/logging/test-logging.sh` / `.ps1` | Logging library contract and entry-point use of the lib |
| `tests/managed-files/test-managed-files.sh` / `.ps1`, `test-adopt-push.sh` / `.ps1`, `pty-run.py` | Managed-file library, dotprofile adopt push, pty driver for prompts |
| `tests/profile/test-profile.sh`, `test-config.sh`, `test-lib.sh`, `test-user-init.sh`, `test-install.sh`, `user-init-harness.ps1` | Resolver, config writer, lib wrappers, user init and installer helper suites (bash and pwsh parity) |
| `tests/deploy-harness/test-deploy-harness.sh`, `tests/deploy-harness-mdm/test-deploy-harness-mdm.sh` | deploy-harness dev and MDM paths |
| `tests/rules-fanout-cursor/test-rules-fanout-cursor.sh`, `convert-rule.ps1`, `step4-driver.ps1` | Cursor rules fan-out |
| `tests/hookin/test-hookin.sh`, `hookin-driver.ps1` | deploy-harness in the installer and the sync loop |
| `tests/b8-consumers/test-b8-consumers.sh`, `tests/claude-mdm/test-claude-mdm.sh`, `tests/build-deploy/test-build-deploy-backup.sh`, `tests/build-package/test-cli.sh` | Consumer rows, generated claude scripts, `deploy/` backup and swap, build-package CLI |

Removed: `registries/tool-versions.json`, `shared/skills/aitool-ops/`, `shared/skills/aitool-eval/`, `.claude/rules/aitool-ops.md`, `.claude/rules/aitool-eval.md`; `.claude/skills/{tool-ops,tool-eval,tool-registry,harvest,incident,glossary,frameworks}/` moved to `shared/skills/`.

**Upgrade actions:** run `aitools` (or `aitools install`) once on every machine (macOS, Windows, Claude Code web): it builds `~/.aitools`, deploys the seven governance skills that moved to user level, and rewrites `~/.aitools/config.json` once to v3 (backup kept). Run `aitools user init` once per machine to register it under its machine id and migrate alias-keyed profiles. Each machine's `CLAUDE.md` footer changes once, so the first run shows one review. `setup-user-skills` has no retired-skill prune yet, so delete `~/.claude/skills/aitool-ops`, `~/.claude/skills/aitool-eval` and their `~/.cursor/skills` copies by hand (incident #119). The dotprofile `deploy/` (now including `deploy-harness.*` and `deploy-harness.payload`) was rebuilt and committed after #131 merged, and pre-push step 7 passed against it ([0a8c487](https://github.com/nobul-tech/aitools/commit/0a8c487)).

**Verified on:** macOS (Darwin arm64, bash 5.3 and `/bin/bash` 3.2.57, pwsh 7.6) for #50-#131, every suite run under an isolated HOME, never the real HOME or the live dotprofile; PS1 scripts exercised under pwsh on macOS with their OS guards disabled in temp copies. Linux (Ubuntu 24.04, Claude Code web) for PR #35-#48. GitHub Actions CI on macOS, Linux and Windows for the suites in row 80. Not run: any `.ps1` end to end on Windows, the Git Bash branches (`cygpath`, relayed `pwsh -File` children), a live Jamf or Intune endpoint, a live Cursor canary, a real AI merge (stub `claude`), and `aitools install` end to end against a real HOME.

---

## v0.73.2 -- Fix: safe re-runs on Linux -- config merge, Go/pup cleanup order, exit status (2026-10-03)

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 1 | Critical | Re-running `aitools install` corrupted `~/.aitools/config.json`: the bash Step 5 `read_config_drives` sed range ran to EOF on an inline `"googleDrives": []` and spliced the rest of the file into a `cat >` heredoc. Step 5 is now a node read-then-merge (temp file → `validate_json_config` → `backup_file` → `mv`), preserves `userRepoPath`/`machineAlias`, rebuilds a corrupt file (WARN, invalid copy backed up), and honors `--dry-run`. (#11) |
| 2 | Critical | `setup-go.sh` deleted `/usr/local/go` before checking for Homebrew, leaving Linux with no Go. On Linux the go.dev tarball is now classified `upstream` and kept; on macOS non-preferred installs are removed only after Homebrew Go is verified at the formula prefix (`brew --prefix go`) — not `$(brew --prefix)/bin`, which on Intel Macs can be a symlink into the install being removed. (#12) |
| 3 | High | `aitools` exited 0 when the installer or deploy reported errors. Both entry points now exit 1 (install, gitpull, sync). (#13) |
| 4 | Medium | `setup-gh-cli.sh` "updated" an existing gh from the distro archive (2.45) and shadowed non-apt installs. It now adds the cli.github.com repo whenever missing and leaves non-apt gh untouched (WARN). (#15) |
| 5 | Medium | `setup-python` failed outright on uv versions without `uv python install --upgrade`; the flag is now feature-detected (WARN + ACTION to upgrade uv). (#16) |
| 6 | Low | `setup-uv.sh` reported `[ok] uv installed via Homebrew` when Homebrew had not run; a kept non-Homebrew uv is now WARN. (#17) |
| 7 | Medium | `setup-datadog.sh` never reached the cargo fallback when Homebrew was absent, and deleted a non-Homebrew pup before the replacement installed. Fallback now keys on the binary; migration is install-first. Output-logging loops no longer abort under `set -e` on empty output. (#18) |

### Documentation

| # | Change |
|---|--------|
| 8 | `aitools config` added to the summary tool-name table; plan `plans/linux-install-hardening.md`. |

Resolves Incident #52, #53. Partial corrective action recorded on Incidents #55, #56, #57.

**Verified on:** Linux (Ubuntu 24.04, Claude Code web, no Homebrew): `bash -n` clean on all edited `.sh`; 65/65 behavior checks across six sandboxed harnesses (stubbed brew/pkgutil/apt/uv/pup/cargo); `aitools install` run twice end-to-end from branch clones in an isolated HOME. Results on both runs:
  - wrapper exit was 1 with errors logged (#13 fixed)
  - `config.json` stayed valid, with `userRepoPath`/`machineAlias` preserved; the run 1 seed had an inline `googleDrives: []` before `userRepoPath` (#11 repro), and both runs reported it `Unchanged`
  - `/usr/local/go` was kept as `upstream`
  - gh moved to cli.github.com 2.102.0
  - uv and Python were kept/handled with WARN
  - pup built through the cargo fallback (#18)

  The remaining errors are outside this release: typst is Homebrew-only (#14); `rustup` self-update and the pup PATH check fail only because of the isolated HOME; a `setup-user-settings` prompt hit EOF on run 2 (#29, #31). macOS/Windows: CI only — `.ps1` edits (`aitools.ps1`, `setup-python.ps1`) not executed locally; macOS Homebrew paths exercised only with stubs.

---

## v0.73.1 -- Fix: `aitools install` skipped tool installs after deploy-list reload (2026-06-22)

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 1 | High | `aitools install` ran only the config-deploy (sync) path and skipped the tool installer (uv, python, go, pup, node checks, …) whenever the smart-reload fired — i.e. when the deploy-script list changed, as it did when v0.73.0 added `setup-user-settings`. The reload's `exec "$HOME/.local/bin/aitools" "$@"` replayed an already-empty `"$@"` (the arg parser consumes args via `shift`), dropping the `install` intent, so the re-exec'd entry fell through to the no-arg sync path. Fix: capture the original args before parsing (`_ORIG_ARGS`) and replay them on re-exec (bash-3.2-safe `${arr[@]+...}` expansion). The PS1 entry was unaffected — it binds `$Command` via `param()`, which survives `@PSBoundParameters` across the re-exec. |

**Verified on:** macOS bash; `bash -n` clean; an arg-replay harness confirms `install` survives the `shift` parse loop and the empty-arg case replays nothing without `set -u` errors. After this fix the deploy-list reload re-execs `aitools install` (not the sync path), so the tool installer runs.

---

## v0.73.0 -- settings.json ↔ profile.json sync; deny-rule deprecation (2026-06-22)

Fixes the reported "`aitools install` overwrites `~/.claude/settings.json`". Two root causes: `setup-user-mcp` force-added obsolete `permissions.deny` rules on every run regardless of `profile.json`/`settings.json`, and both deployers re-serialized via `sortKeys` (alphabetizing while Claude Code writes insertion order), so any managed-field change rewrote the whole file. `profile.json` (`claude.settings`) is now the source of truth for `settings.json` (except the manifest-owned `hooks`), reconciled by a generic, granular sync engine.

### New features

| # | Change |
|---|--------|
| 1 | **Settings sync engine** -- `sync_managed_json` / `prompt_json_field_review` in `aitools-lib.{sh,ps1}` (identical embedded node logic). Per managed leaf (arbitrary keys; `permissions` per-rule across allow/ask/deny): live-only → auto-adopt into `profile.json` (no prompt); equal → no-op; differ/live-missing → granular per-leaf menu `[o]verwrite / [a]dopt / [s]kip / [x]abort` (abort global). No-op runs do zero writes/backups. |
| 2 | **`setup-user-settings.{sh,ps1}`** -- new script pair orchestrating the sync; resolves `profile.json` via `config.json` `userRepoPath` (works in dev and MDM). Migrates legacy flat `claude.{autoMemory,alwaysThinking,effortLevel}` into `claude.settings`. Wired into `aitools-install` Step 21 + entry-point dispatch (both platforms). |

### Improvements

| # | Change |
|---|--------|
| 3 | **Deny-rule deprecation** -- `setup-user-mcp.{sh,ps1}` no longer write `settings.json` (MCP registration only). Obsolete rules `MCP(vercel)` / `MCP(webflow)` / `Agent(claude-code-guide)` are purged by the sync engine before adopt; `tool-ops.json` drops `cc-deny-guide-subagent` (the working `block-claude-code-guide.sh` hook is kept -- CC honors the hook where it does not honor deny for built-in subagents). vercel/webflow MCP are now enabled by default. |
| 4 | **`setup-user-hooks.{sh,ps1}` slimmed to hooks-only** -- preference handling moved to the sync engine; `sortKeys` write churn dropped (key order preserved; sort retained only for the order-independent unchanged comparison). |

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 5 | Medium | **`build-deploy.sh` heredoc bug** (pre-existing, shipped in v0.72.0): hook source files lacking a trailing newline glued the embedding delimiter onto the last content line, producing an unterminated heredoc and an unparseable `deploy/setup-user-hooks.sh`. Fixed defensively on both platforms (newline guarded before the delimiter / here-string terminator). |
| 6 | Low | `sync_managed_json` `decision_count` used `grep -c \. \|\| echo 0`, which doubled to `"0\n0"` on an empty decisions file (`[: integer expected`). Changed to `\|\| true` with an empty-guard. |

### Documentation

| # | Change |
|---|--------|
| 7 | 11 protected docs/registries truthed up: `claude-shared.md` + dotprofile `CLAUDE.md` (MCP no longer disabled by default; prefs synced by `setup-user-settings`), `managed-file-deployment.md` + `.mdc`, `interactive-menus.md` (JSON field-level review now implemented + per-leaf semantics), `config-file-safety.md`, `deploy-paths.md` (duplication table: mcp/hooks now pure-extract), `reference/user-repo.md` (`claude.settings` schema + sync model), `aitool-ops` + `tool-ops` skills and tests. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/setup-user-settings.sh` / `.ps1` | Orchestrate settings.json ↔ profile.json sync |

**Verified on:** macOS + PowerShell (pwsh installed). 15 bash + 9 pwsh + 6 apply-branch + 17 end-to-end assertions, all green; `build-deploy.sh` and every generated deploy script parse on both platforms; first-run adopt (legacy migration + settings capture) and no-op idempotence (zero backups) verified live against the real profile.

---

## v0.72.0 -- Unified logging to ~/.aitools/logs with rotation (issue #7) (2026-06-20)

Completes the logging migration ([#7](https://github.com/nobul-tech/aitools/issues/7)): all aitools logging moves to a single cross-platform directory `~/.aitools/logs/` with size-based rotation, dissolving the prior 3-way native split (macOS `~/Library/Logs`, Linux `~/.local/state`, Windows `%LOCALAPPDATA%`) and the latent bash↔PS1 Windows divergence it caused.

### New features

| # | Change |
|---|--------|
| 1 | **Log rotation** -- size-based, 5 MB × 5 backups, net-new in `logging_init` (bash) / `Initialize-Logging` (PS1) via a fail-safe `_rotate_log`/`Rotate-Log` helper (`stat`+`uname` dispatch / `.Length`+`Move-Item`). Also wired into `check_log_init`/`CheckLogInit` (`checks.log`/`.jsonl`). The Python loggers (`ait-harvest.py`, `harness-db.py`) already rotated. |

### Improvements

| # | Change |
|---|--------|
| 2 | **Unified log location** -- `aitools-lib.{sh,ps1}`, the `aitools`/`aitools.ps1` bootstrap loggers, `check-lib.ps1`, and the clip2md aliases now resolve to `~/.aitools/logs` (forward slashes in bash, `Join-Path` in PS1), honoring an `AITOOLS_LOG_DIR` override for tests. Propagated to all 38 deploy scripts. |
| 3 | **Doc consolidation** -- `reference/logging.md` is the single source of truth; fixed the stale 3-way table + bridge prose in `script-standards-detail.md`, the old truncate paths in `pre-update.md`, added a pointer in `script-standards.md`, and documented the harvest/archive system (catch-up, subagent transcripts, `ait-harvest.py` helper, `logs/`) across `user-repo.md`, `tool-ops-claude-code.md`, `artifact-harvesting.md`, `aitools-workspace.md`. |

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 4 | Low | Stale "deletes ephemeral files" claim in `artifact-harvesting.md` corrected (auto-deletion was removed in v0.64.1). |

**Verified on:** macOS + PowerShell (pwsh installed this session) -- bash and PS1 both resolve to `~/.aitools/logs/deploy.log`; rotation tested live on both (6 MB log → `.1`; second → `.1`+`.2`; small file → no rotate); `AITOOLS_LOG_DIR` override works; `deploy.log`/`checks.log` now land in `~/.aitools/logs` with no new writes to the old dirs; acceptance scan shows zero leftover log-path literals (only legit NASM/Git/Python install paths remain); all `.ps1` parse-clean; `check-post-push -Extensive` **0 FAIL**; all 38 deploy scripts carry the new path.

---

## v0.71.0 -- Hook registration generated from the manifest + Explore agent block (2026-06-20)

Closes the recurring hook-registration drift class (7 incidents across v0.60-v0.70, one silent for ~3 months) by making `shared/hooks/hooks-manifest.json` the **generator** of hook deployment + registration, not merely an audit source. Adding a hook is now one manifest entry -- no parallel hand-maintained lists in `setup-user-hooks.{sh,ps1}` + `build-deploy.sh`. Full RCA via `/investigate` (report harvested this session).

### New features

| # | Change |
|---|--------|
| 1 | **Manifest-as-generator** (issue [#7](https://github.com/nobul-tech/aitools/issues/7) / plan §5) -- `setup-user-hooks.{sh,ps1}` and `build-deploy.sh` (§15-16) now GENERATE hook deployment + `settings.json` registration by looping over `hooks-manifest.json`. The dev path reads the manifest at runtime; the self-contained MDM deploy path embeds the registration list (`REGS_JSON` / `$regs`) at build time, so the node merge block is identical dev and deploy. Replaces ~10 hardcoded touchpoints per hook (resolve / dest / cmd / positional `argv` / `mergeHookEntry` / validation) across two languages. |
| 2 | **`block-explore-agent.sh`** (PreToolUse on Agent) -- blocks the built-in Explore subagent by operator policy, redirecting research/search delegation to `general-purpose`. Mirrors `block-claude-code-guide.sh`; blocklist-driven (extend `BLOCKED_TYPES`). |

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 3 | High | **MDM hook preferences emitted invalid JS** -- the deploy (MDM) `setup-user-hooks` node merge block produced `const effortLevel = high;` (unquoted -> ReferenceError) whenever `effortLevel` was set: the embedded `"high"` double-quotes collapsed inside the bash-double-quoted `node -e "..."`. Pre-existing; never caught because the generated deploy script was never run. Fixed (single-quoted JS literal). It broke the `settings.json` merge on any MDM machine with `effortLevel` set. |

### Improvements

| # | Change |
|---|--------|
| 4 | **`check-hook-parity.py`** (post-push step 32) rewritten -- the old audit extracted hardcoded `mergeHookEntry` calls (now gone). It now verifies the new invariant: both scripts are manifest-driven and no hardcoded per-hook registration list has resurfaced. |
| 5 | **PowerShell installed** (`brew install powershell/tap/powershell`) -- closes the standing pwsh-absent gap (registry-listed, no install step). `.ps1` syntax validation now runs in `build-deploy` + `check-post-push` step 6 (both PASS); previously-deferred `.ps1` parse-checks are green. |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/block-explore-agent.sh` | PreToolUse[Agent] hook blocking the Explore subagent |

**Verified on:** macOS -- all `.sh` `bash -n` clean; setup-user-hooks dev path strip-and-regenerate proven (18 hooks register from the manifest alone, idempotent); generated deploy `.sh` dry-run + live verified self-contained; all `.ps1` parse-clean via pwsh; PowerShell `MergeHookEntry` + `$regs` loop proven (18 register once, idempotent, block-explore matcher=Agent); `check-post-push -Extensive` **0 FAIL** (27 PASS / 3 SKIP / 4 WARN). The full `.ps1` run is OS-guarded to Windows; the first Windows `aitools install` should confirm end-to-end.

---

## v0.70.0 -- Harness-owned shell integration + deterministic tool resolution (2026-06-20)

Workstream A of the managed-tool resolution design (`plans/tooling-resolution-and-artifact-registry.md`): the harness now owns PATH precedence in the login profile and resolves managed Python deterministically, so the uv python shim / cursor-agent / brew bash win in the harness's contexts instead of being shadowed.

### New features

| # | Change |
|---|--------|
| 1 | **Login-profile PATH ownership** — `scripts/setup-user-shell.{sh,ps1}` (new): idempotently owns a marked block (`# >>> aitools managed >>>` … `# <<< aitools managed <<<`) in the login profile (`~/.bash_profile`; PowerShell `$PROFILE`). Placed last, it re-asserts precedence (`brew shellenv` → prepend `~/.local/bin`), yielding the canonical order `~/.local/bin → /opt/homebrew/bin → grok/antigravity → system` without rewriting the user's own lines. Wired into `aitools-install` Step 7 and embedded in `build-deploy`. |
| 2 | **Deterministic Python resolver** — `harness_python` (`aitools-lib.sh`) / `Get-HarnessPython` (`aitools-lib.ps1`): prefer the uv shim (`~/.local/bin/python3`) over a bare PATH lookup, for non-interactive contexts (cron/launchd) where login PATH order does not apply. `aitools-dashboard` `find_python`/`Find-Python` delegate to it. |
| 3 | **Cursor `agent` shim management** — `setup-user-cursor.{sh,ps1}`: harness owns the `agent → cursor-agent` symlink (POSIX) and warns when `agent` resolves to grok instead of Cursor (PATH-order regression). |

### Improvements

| # | Change |
|---|--------|
| 4 | Live `~/.bash_profile` on nobul-mac: managed block applied (decision-#6 order verified — uv python 3.14.6, brew bash 5.3.15, cursor-agent all resolving correctly); stray zsh-only lines (`autoload`/`compinit` from the grok installer) that errored on every bash login removed. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/setup-user-shell.sh` / `.ps1` | Idempotent owner of the login-profile managed PATH block |
| `reference/ait-shellintegration.md` | How aitools owns shell integration + PATH precedence; marker convention; canonical order; resolver |

### Deferred (Workstream A remainder)

| Item | Reason |
|------|--------|
| Install-step reorder (decision #9) | High blast radius, untestable locally (`.ps1`), no current functional value — tracked follow-up |
| Hook python-resolution inlining | 10 standalone deployed hooks cannot source the lib; each needs an inline shim + test |

**Verified on:** macOS — all edited `.sh` `bash -n` clean; `setup-user-shell.sh` tested against profile copies (idempotent, single marker pair) then applied live and re-verified in a fresh login shell; `harness_python` smoke-tested → uv shim, Python 3.14.6. PowerShell files are mechanical parity mirrors, marked `UNTESTED on Windows` (no pwsh on this Mac).

---

## v0.69.1 -- Python resolution correctness + managed-tool/artifact-registry design capture (2026-06-20)

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 1 | Medium | **Python shadow mis-diagnosis** — `setup-python.{sh,ps1}` and the `tool-registry.json` `python` entry told users to put `~/.local/bin` before `/usr/bin`, but the uv shim is shadowed by the Homebrew bin (`/opt/homebrew/bin/python3`), and `~/.local/bin` already precedes `/usr/bin`. Detection now names the *actual* shadowing dir (parent of the resolved binary); the registry `postInstallConfig` is corrected and `knownPaths` populated with the uv shim paths. Interactively `python3` already resolves to the uv shim; the shadow bites the harness's non-interactive contexts — durable fix tracked in the plan below. |

### Documentation

| # | Change |
|---|--------|
| 2 | **`plans/tooling-resolution-and-artifact-registry.md`** — confirmed design for harness-owned PATH/shell-integration, a tool-ops model 1:1 with tool-registry (baseline resolution + verification, optional rich sections, `enforcement` flag only on blocking rules), consumer-declared tool dependencies, and a generated artifact registry. Captures 10 decisions + Workstreams A/B/C + sequencing + open-thread backlog. |
| 3 | **ROADMAP** — "In Progress" row for the above. |
| 4 | **Framework registry** — `pending` adoption entry: Artifact registry (ITIL CMDB + SBOM). |

### Files created

| File | Purpose |
|------|---------|
| `plans/tooling-resolution-and-artifact-registry.md` | Design of record for managed-tool resolution + artifact registry |

**Verified on:** macOS — `setup-python.sh` `bash -n` clean; `tool-registry.json` and `framework-registry.json` parse clean. `setup-python.ps1` is a mechanical parity edit, not parse-checked (no pwsh on this Mac; see plan backlog). The durable resolution fix (Workstreams A–C) is not yet implemented.

---

## v0.69.0 -- Remote bootstrap one-liner + uv-unified Python + per-user deploy + registry consolidation (2026-06-15)

### New features

| # | Change |
|---|--------|
| 1 | **Remote bootstrap one-liner** (fa07e52, 7cc8cb5) — `scripts/bootstrap.{sh,ps1}`: `curl\|bash` (macOS/Linux) / `irm\|iex` (Windows) installs prerequisites (package manager + git), clones nobul-tech/aitools, runs the installer, then (interactive) pulls the dotprofile and rebuilds from it. README documents both one-liners. |
| 2 | **uv as the unified Python manager** (2e702a9 macOS, 3c4bba4 Windows) — `setup-python.{sh,ps1}` run `uv python install <ver> --default` so `python`/`python3` resolve to the uv-managed interpreter (`~/.local/bin` shims); per-repo override via uv `.python-version` / `uv venv`. Replaces brew-python (macOS) and pymanager (Windows). Installer reordered: uv (Step 14) before Python (Step 15). |
| 3 | **Per-user MDM deploy** (2c0fd32) — `build-deploy.sh` builds the personalized self-contained `deploy/` into the user's dotprofile repo (`aitools-<ghuser>/deploy/`), not the shared `aitools/deploy/`. Skips gracefully when no dotprofile is configured. |
| 4 | **Registries consolidated under `registries/`** — the JSON registries (tool-registry, tool-ops, tool-versions, framework-registry, glossary, incidents) are now canonical in `registries/`; the duplicate `reference/*.json` copies were removed. Skills (`/tool-registry`, `/tool-ops`), `sources-of-truth.md`, framework docs, and `check-post-push` repointed to `registries/`; `check-pre-commit` step 16 audit extended to also guard `registries/`. `glossary.json` reconciled (newer `reference/` content promoted into `registries/`). |

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 1 | High | **bash 3.2 install crash** (fa07e52) — empty `sync_args` array under `set -u` aborted Step 22 on a fresh Mac. Guarded with `${arr[@]+...}`. |
| 2 | High | **`set -e` abort pre-user-init** (fa07e52) — `VAR=$(read_config_key … userRepoPath)` returned nonzero when the key was absent, killing aitools-install (402/408), build-deploy (1011), setup-user-skills, setup-user-hooks. Guarded `\|\| true` → graceful shared-only fallback. |
| 3 | Medium | **Homebrew not on PATH non-interactively** (2c0fd32) — `aitools` + `aitools-install` eval `brew shellenv` on macOS when brew is absent from PATH; fixes "node required for JSON manipulation" under hooks/MDM/`!`-shells. |
| 4 | Medium | **Modal spurious "Python 3.10+ required"** (2e702a9) — setup-modal skips the system-python gate when uv is present (uv provisions its own Python); enforces 3.10+ only on the pip fallback. |
| 5 | Low | **Cursor CLI drift** (fa07e52) — `agent mcp disable` removed upstream; setup-cursor-ide-mcp uses `agent mcp remove`, non-fatal. |
| 6 | Low | **bootstrap flow ordering** (7cc8cb5) — deployed shared-only configs before pulling the dotprofile; reordered so `user init` pulls it, then `aitools` rebuilds from it. |

### Owner migration (nobul-jose → nobul-tech)

| # | Change |
|---|--------|
| 7 | Repo moved to the **nobul-tech** org. Updated clone URLs (`aitools`, `aitools.ps1`, README), registry `meta.primary` (`tool-registry.json`, `tool-versions.json`), `ROADMAP.md` issue links, `incidents.json` issue link, and `LICENSE` copyright. Per-user dotprofile repos correctly stay under the user account (e.g. `nobul-jose/aitools-nobul-jose`); the `userTemplate` URL is intentionally left username-based. |

### Files created / removed

| File | |
|------|--|
| `scripts/bootstrap.sh` / `.ps1` | created — remote bootstrap |
| `reference/{tool-registry,tool-ops,tool-versions,framework-registry,glossary,incidents}.json` | removed — duplicates of `registries/*.json` (consolidated to the canonical `registries/`) |

### Documentation

| # | Change |
|---|--------|
| 8 | `registries/tool-registry.json` + `reference/tool-registry.md` + `registries/tool-versions.json` Python entries updated brew/pymanager → uv. |
| 9 | README ("How it works" / "What's here" / "Develop") + `.claude/rules/deploy-paths.md` reconciled to the per-user dotprofile-deploy model. |

**Verified on:** macOS (`python3`→uv 3.14.6, `bash`→5.3, Modal installs clean, full bootstrap + `aitools user init` + dotprofile `deploy/` build confirmed). **Windows: NOT yet validated** — the `setup-python.ps1` uv mirror and uv-Python registry entries were authored on macOS (no pwsh to parse-check); run `aitools install` on Windows to validate.

**Known debt (follow-ups):** (a) pre-commit deploy-drift steps 3+10 and post-push #7 now no-op against the frozen shared `aitools/deploy/` (build-deploy targets the dotprofile) — updating those check steps to audit the dotprofile `deploy/` is deferred; (b) Windows uv-Python path untested.

---

## v0.68.0 -- Resilient session/scratch harvesting + Windows harvest RCA (2026-06-14)

### Bug fixes

| # | Severity | Change |
|---|----------|--------|
| 1 | High | **Windows harvest no-op fixed** (bda38a2) — `setup-user-hooks.ps1` deployed `scratch-init.sh` + `harvest-session.sh` as files but never registered them in `settings.json` (no `MergeHookEntry`/validation), so harvesting + scratch dirs were no-ops on Windows since 2026-03-15. Added the two missing registrations + validation counts. |
| 2 | Medium | **check-post-push step 32 false-failure** (44e1daf) — the hook-registration parity audit compared sort-order-sensitive strings extracted via perl-in-PowerShell (mangled `$1`/`\n`). Moved the comparison to stdlib `scripts/check-hook-parity.py` (set-based, order-independent). |
| 3 | Low | **check-post-push step 30 stale caller list** — audited `setup-user-mcp` for `deploy_managed_file` return-value coverage, but skills deployment moved to `setup-user-skills`; `setup-user-mcp` is no longer a caller. Caller list corrected. |
| 4 | Low | **Unguarded `-ErrorAction SilentlyContinue`** — `setup-user-hooks.ps1` stale-backup `Get-ChildItem` now null-checks its result; `aitools-install.ps1` env cleanup uses a `Test-Path` guard. |
| 5 | Low | **read-session.py UnicodeEncodeError** on non-ASCII under a Windows cp1252 console — added a UTF-8 stdout/stderr reconfigure. |

### New features

| # | Change |
|---|--------|
| 6 | **SessionStart catch-up harvesting** — new `session-catchup.sh` hook + stdlib `scripts/ait-harvest.py` recover CC transcripts (incl. subagents) and scratch artifacts that an abrupt / offline / slept SessionEnd missed. Concurrency-safe across same-machine sessions: heartbeat single-flight lock, mtime-primary liveness, skip-own-session via stdin sid, dotprofile-state guards. |
| 7 | **Single-source hook registration** — `shared/hooks/hooks-manifest.json` + `check-post-push` step 32 parity audit close the bash↔PS1 registration drift that caused bug #1. |
| 8 | **Unified archive logic** — `session-archive.sh` / `harvest-session.sh` refactored to thin shims; `aitools sessions archive` (bash + ps1) delegate to `ait-harvest.py`, ending the triplication. |

### Documentation

| # | Change |
|---|--------|
| 9 | **`reference/logging.md`** — logging-standard decision doc (unified `~/.aitools/logs/`, per-component files, 5 MB × 5 rotation, native path separators). Phase 5 migration (`aitools-lib`) tracked in [#7](https://github.com/nobul-tech/aitools/issues/7). |
| 10 | **`plans/harvest-archive-resilience.md`** + ROADMAP "In Progress" entry. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/ait-harvest.py` | Stdlib session/scratch carry-forward helper |
| `scripts/check-hook-parity.py` | Hook-registration parity audit (step 32) |
| `shared/hooks/session-catchup.sh` | SessionStart catch-up hook |
| `shared/hooks/hooks-manifest.json` | Single source of truth for hook registration |
| `reference/logging.md` | Logging standard |
| `plans/harvest-archive-resilience.md` | Implementation plan |

**Verified on:** Windows (14/14 `ait-harvest` unit tests, hook smoke tests, `build-deploy` clean, `check-post-push -Extensive` 0 FAIL, full `aitools install` clean — 19 hooks verified). macOS verification pending for the deferred Phase 5 logging migration (#7).

---

## v0.67.1 -- Hook pipeline fix, command channel, harness-db CLI (2026-03-25)

### Bug fixes

| # | Change |
|---|--------|
| 1 | **Hook deployment pipeline fix** (924b380) — removed stale Stop hook references (surfacing-duty, estimate-refresh, intent-sentinel) from `setup-user-hooks.sh/.ps1` that were deleted in v0.67.0 telemetry rebuild but still referenced in the deployment pipeline. Added cleanup logic to remove orphaned hook files from `~/.claude/hooks/`. |
| 2 | **harness-db.py context consumption** (ef572f0) — fixed three bugs: stderr output consumed context tokens (redirected to log), unbounded query output (added `--limit`), filter bug in session listing. |

### Enhancements

| # | Change |
|---|--------|
| 3 | **harness-db.py lean CLI subcommands** (d395d50) — `log-event`, `add-ol`, `add-finding` subcommands for zero-friction session data entry from hooks and scripts. |
| 4 | **Provenance schema + rewind-aware /aitool-continue** (0e01902) — provenance tracking tables in harness-db schema. `/aitool-continue` updated with rewind awareness and session continuity context. |
| 5 | **command-channel-stop.sh** — new Stop hook implementing the command channel uplink. Polls session SQLite DB for pending commander directives and injects them into agent context via stderr. Supports flash/priority/normal directive priorities. |

### Housekeeping

| # | Change |
|---|--------|
| 6 | **49 session artifacts harvested** — delegation prompts, investigation reports, operational learning, scripts, and research from session c0dc2ddc. Harvest manifest updated. |
| 7 | **Running estimate + state carry-forward** — updated channel state and provenance export from current session. |
| 8 | **deploy/ rebuilt** — `setup-user-skills.sh/.ps1` regenerated with updated skill content. |

(tested: macOS)

---

## v0.67.0 -- Telemetry rebuild, /aitool-continue, mission control (2026-03-25)

### Architecture

| # | Change |
|---|--------|
| 1 | **Telemetry rebuild** — deleted 3 Stop hooks (surfacing-duty, estimate-refresh, intent-sentinel) whose /tmp state tracking was unreliable. Enforcement hooks (standing-order-guard, delegation-duty-guard, block-claude-code-guide, glossary-skill-guard, sh-file-fixup) now emit JSONL events (~0.1ms) instead of Python subprocesses (~150ms). SessionEnd processes and ships to Datadog. |
| 2 | **Harness DB extended** — `harness-db.py` gains event processing, new schema fields, JSONL aggregation. `harness-db-schema.sql` updated. |

### New skills

| # | Change |
|---|--------|
| 3 | **/aitool-continue** — user-level continuous self-learning skill. Loads operational learning, commander profile, delegation principles, project context, and recent session state so every session starts smarter than the last. |

### Bug fixes

| # | Change |
|---|--------|
| 4 | **CI fix: CLAUDE_EFFORT_LEVEL unbound variable** — CI runners failed for 6 consecutive runs because `CLAUDE_EFFORT_LEVEL` was referenced without `set -u` guard in hook scripts. Added `${CLAUDE_EFFORT_LEVEL:-}` default. deploy/ rebuilt. |
| 5 | **Harness-db hooks registered in settings.json** — `harness-db-sessionstart.sh` and `harness-db-sessionend.sh` were deployed to `~/.claude/hooks/` but never registered via `mergeHookEntry` in `setup-user-hooks.sh/.ps1`. Hooks were invisible to Claude Code. Both scripts now resolve, deploy, validate, and register alongside the existing 13 hooks. |

### Housekeeping

| # | Change |
|---|--------|
| 6 | **360 harvested artifacts committed** — backlog of session artifacts from 2026-03-22 through 2026-03-24 (AARs, dashboards, research, scripts, running estimates). Harvest manifest updated with 4 new entries. |
| 7 | **Harness state carry-forward** — channel state files (alpha, bravo, charlie) and mission-command handoff plan from session 5HyCwPtSDH. |

(tested: macOS)

---

## v0.66.0 -- Intent sentinel, delegation guard, managed bash, CI pipeline (2026-03-24)

### New hooks

| # | Change |
|---|--------|
| 1 | **intent-sentinel-stop.sh** — Stop hook with 8 telemetry functions. Consolidated status line every 5 turns: context usage, turns since human, subagent count, RE freshness, delegation compliance, session duration, tool usage profile. Resurfaces commander intent after 3 agent-only turns. Detects research→execution phase transitions. The commander's window into harness internals. |
| 2 | **delegation-duty-guard.sh** — PreToolUse on Agent. Checks every subagent launch for 6 delegation duty elements (identity, rules, skills, OL, WRITE_BLOCKED, access workaround). Injects corrective reminder when elements missing. OBSERVE mode. |

### Platform + CI

| # | Change |
|---|--------|
| 3 | **Managed bash** — `setup-bash.sh/.ps1` installs bash 5.x via Homebrew on macOS (system bash is 3.2 from 2007). Linux/Windows verified. Added to tool-registry, install pipeline, build-deploy. |
| 4 | **CI pipeline** — `.github/workflows/check.yml` with 3 runners: macOS-14 (brew install bash), ubuntu-latest, windows-2022. Validates bash/PS1/Python syntax, build-deploy drift, line endings, script pairing. |
| 5 | **D1+D2 fixed** — check-post-push.sh: process substitution+heredoc (D1) rewritten with temp file approach, 10 BSD paste call sites (D2) fixed with explicit stdin arg. |

### Hook improvements

| # | Change |
|---|--------|
| 6 | **standing-order-guard.sh** — 3 checks promoted to enforce (OR, semicolon, backticks). MODE_REST eliminated — each check has its own variable. Intent header + KPI definitions added. 15/15 smoke tests. |
| 7 | **Hook stderr fix** — removed `2>/dev/null` from harness-db.py calls in 5 hooks. Safety warnings now surface via stderr. Fixes USO violation (no silent failures). |

### Skills + evaluation

| # | Change |
|---|--------|
| 8 | **`/aitool-eval` reference-card** — second reference-card skill. Full evaluation methodology embedded: criteria, discovery playbook, health flags, Homebrew checklist, sandbox walkthrough. Platform gotcha catalogs, Perl exemplar, system tool upgrade + governed capability evaluation contexts. |
| 9 | **/aitool-eval depth** — Perl story as deep cross-platform exemplar, platform-specific gotcha catalogs (macOS/Windows/Linux), BuildPrereqs reference, Perl-on-macOS carry-forward. |

### Research (in scratch, to be harvested)

| # | Change |
|---|--------|
| 10 | **Self-evolving systems research** — 1,752 lines across 3 files. 23 concepts from 7 domains (autopoiesis, strange loops, MAPE-K, Constitutional AI, OODA, SECI spiral). 7 safety mechanisms identified. Ascending Spiral conceptual model. Managed deployment analysis for DB exports. |

(tested: macOS)

---

## v0.65.1 -- Compliance, reference-card skill, intent fixes (2026-03-24)

### New capabilities

| # | Change |
|---|--------|
| 1 | **`/aitool-ops` reference-card skill** — first user-level reference-card in the harness. Embedded tool-ops knowledge (deny rules, 14 hooks, CC version deps, governance modes, hook portability table, subagent restrictions, SendMessage gap) available in ANY repo. Establishes the three-tier skill taxonomy pattern (decision #49, M5 P-6). |
| 2 | **`.claude/rules/aitool-ops.md`** — governance rule with trigger directive, three-tier taxonomy table, reference-card pattern definition |

### Hook improvements

| # | Change |
|---|--------|
| 3 | **SQLite-integrated hooks** — 5 session lifecycle hooks rewritten with harness-db.py integration (OBSERVE mode, graceful degradation). Critical fixes carried forward (stat dispatch, no rm-rf, session_id dirs). |
| 4 | **glossary-skill-guard.sh** — 2 audit fixes: added missing `set -euo pipefail`, fixed `hookSpecificOutput` JSON going to stderr instead of stdout |
| 5 | **build-deploy.sh** — hook embedding expanded from 4 to 13 hooks |
| 6 | **check-pre-commit.sh** — step 18 (Python syntax validation), step 19 (schema file check) |

### Skill quality

| # | Change |
|---|--------|
| 7 | **5 skill intents fixed** — chrome-devtools, a11y-debugging, investigate, optimize-plan: upgraded from `## Purpose`/`Core Concepts` to structured `## Intent` (purpose/scope/audience) |
| 8 | **Skill artifact lifecycle RFC** — written to scratch, defines 5-phase lifecycle, 12 conventions, testing strategy |

### Compliance

| # | Change |
|---|--------|
| 9 | **Full 7-domain compliance audit** — cross-platform, structured logging, build-deploy, library usage, entry points, agentic standards, hook deployment. CLEAN: zero violations across 13 hooks, 34 setup scripts, 2 entry points, 2 Python scripts |

(tested: macOS)

---

## v0.65.0 -- SQLite foundation, mission control, dashboard fixes, hook improvements (2026-03-24)

### New capabilities

| # | Change |
|---|--------|
| 1 | **SQLite harness database foundation** — `scripts/harness-db.py` (1001-line Python CLI) with subcommands: init, session start/end, mission start/end, log, export, status. Canonical schema at `reference/harness-db-schema.sql` covering session DBs (per-session, WAL mode) and harness DB (cross-session). Option B architecture: SQLite runtime (gitignored) + JSON archive (tracked in git). |
| 2 | **Session lifecycle hooks** — `harness-db-sessionstart.sh` registers sessions in SQLite DB. `harness-db-sessionend.sh` exports DB to `running-estimate.json` for git carry-forward. |
| 3 | **`/mission-control` skill** — new user-level skill codifying 7 ad-hoc monitoring patterns into a structured 4-layer monitoring stack: infrastructure health, activity monitoring, work product inventory, deliverable validation. Pre-flight verification protocol, mission health thresholds, FRAGORD criteria. |
| 4 | **Multi-mission dashboard** — `generate-dashboard.py --multi-dir` scans directory for multiple running estimates, renders summary table with per-mission health. Both static and live (`--serve`) modes. |
| 5 | **Dashboard schema validation** — `generate-dashboard.py` warns on stderr when running estimate is missing expected fields. Silent zeros → visible warnings. Backward compatible. |
| 6 | **Dashboard `--health-check`** — `aitools-dashboard.sh --health-check` reports per-instance liveness + data quality with field counts. |
| 7 | **Multi-instance dashboard ports** — port-keyed PID registry (`~/.aitools/dashboard-pids/<port>.pid`) replacing single PID file. `--stop --port N` or `--stop --all`. `--status` shows all instances. |
| 8 | **Running estimate template** — `.aitools/templates/mission-running-estimate.json` with ALL dashboard-expected fields pre-populated. Missions copy to prevent silent-zero dashboards. |

### Hook improvements (issues #53, #54)

| # | Change |
|---|--------|
| 9 | **harvest-session.sh** — session ID in harvested filenames (`YYYY-MM-DD_session-XXXX_filename`), auto-creates `harvesting/` + manifest on first harvest, routes `handoff*` files to `.aitools/channel/handoffs/`, reports harvest results to stderr |
| 10 | **scratch-init.sh** — uses CC `session_id` for deterministic dir names (fixes `.current-session` race condition for concurrent sessions), discovers unconsumed handoffs at `.aitools/channel/handoffs/` on session start |
| 11 | **`.aitools/channel/handoffs/`** — new tracked directory for session handoff documents |

### Operational knowledge

| # | Change |
|---|--------|
| 12 | **tool-ops-claude-code.md #24** — subagent cross-repo file access restriction: Glob/Grep denied outside CWD repo, Read with explicit paths works. Documented workaround for delegation prompts. |
| 13 | **tool-ops-claude-code.md #25** — SendMessage for agent continuation unavailable: gated behind Agent Teams flag, old `resume` param removed in 2.1.77. Agent Continuation Gap section with 3 upstream issues linked. |
| 14 | **operational-learning.json OL-O12** — subagent file access restriction observation with evidence and workaround |
| 15 | **planning/SKILL.md** — subagent file access restriction section added alongside existing subagent context gap |

### Session state

| # | Change |
|---|--------|
| 16 | **running-estimate.json v9** — updated from v8.3 with full session RnTOD5XJFi state: 16 new decisions, 28 completedWork, 13 facts, 7 assumptions, 8 observations, 8 findings, 12 mission delegations. Audited by S2-Quebec (5-POV parallel audit, PASS with zero must-fix items). |
| 17 | **harness-state.json** — new artifact (exploration): the harness in document form. Initial skeleton with design principles, operative patterns, frameworks, decisions, gaps, assumptions. |

(tested: macOS)

---

## v0.64.1 -- Remove auto-deletion from session hooks (2026-03-22)

### Fixes

| # | Change |
|---|--------|
| 1 | **Remove rm -rf from scratch-init.sh** — SessionStart hook no longer auto-deletes stale session dirs (>24h). This was the proximate cause of the 30-file loss (session Z1IhGrcgGO). Now logs stale count for manual cleanup |
| 2 | **Remove rm -rf from harvest-session.sh** — SessionEnd hook no longer deletes the session scratch dir after harvesting. If harvest partially fails or classification misses files, they remain recoverable |
| 3 | **Remove fs.unlinkSync from harvest-session.sh** — Prune logic still marks artifacts as `pruned` in manifest but no longer deletes files from `harvesting/`. Files accumulate for manual cleanup |

(tested: macOS)

---

## v0.64.0 -- Platform stabilization, operational learning, process discipline (2026-03-22)

Session 77a33baf (Windows): Lagebeurteilung after switching from Mac revealed 3 cross-platform failure clusters. Fixed all. Built institutional learning infrastructure. Established design principle. 3-agent parallel investigation for Deploy-Configs root cause.

### New

| # | Change |
|---|--------|
| 1 | **Design principle: Process discipline as work product** — the observation-to-fact pipeline IS the primary deliverable. Added to CLAUDE.md Design Principles. Governs every session, every platform, every aitools developer |
| 2 | **Operational learning estimate** — `.aitools/channel/operational-learning.json`. Institutional learning accumulator (CALL OIL taxonomy). 11 observations, 8 insights, 7 patterns, 5 proposals with CALL lifecycle (pending-analysis → analyzed → implemented → verified). Active carry-forward gaps with `informsTransitions`/`resolvableBy`/`blocksExecution` |
| 3 | **Hook portability check** — `check-pre-commit.sh` step 17. Context-aware detection of 5 known-bad patterns in hooks (`stat -f`, stat fallback chains, `find -printf`, `grep -P`, `date -d`). Missing detection layer for platform engineering |
| 4 | **Hook portability rule** — `cross-platform.md` new section: known command divergences table, canonical `stat` dispatch pattern, "NEVER use fallback chain" guidance |

### Fixes

| # | Change |
|---|--------|
| 1 | **Stop hook crash on Windows** — `surfacing-duty-stop.sh` and `estimate-refresh-stop.sh` crashed with "File: unbound variable". Root cause: `stat -f %m` on GNU stat (Git Bash) means `--file-system`, partially succeeds with wrong multiline output, contaminates variable, `set -u` catches it. Fix: `uname -s` platform dispatch (same pattern as `session-archive.sh:68`). 4th hook crash instance (v0.29.2 $MODE, v0.31.0 find-printf, bc2429e hook type, this) |
| 2 | **Deploy-Configs file lock crash** — `aitools` no-args failed on Windows: all 6 deploy PS1 scripts crashed instantly with zero diagnostics. Root cause: `2>> $logFile` holds exclusive .NET FileStream lock; child scripts write to same file via `[IO.File]::AppendAllText()`; lock collision throws IOException on first log call; `*> $null` suppresses the exception. Fix: remove output redirection, matching `Invoke-ValidatedScript` pattern. Fixed both PS1 and bash entry points. 3-agent parallel investigation (S3-Alpha, S3-Beta in worktree, S2-Verify) |
| 3 | **Dotprofile pull blocked** — `aitools-nobul-jose` had uncommitted CLAUDE.md template change blocking pull. Resolved: stash, pull, pop, resolve conflict (de-interpolation bug: `jose@nobul.tech` hardcoded instead of `{{IDENTITY_GIT_EMAIL}}`). 2 untracked session files committed |

### Operational Learning

| Pattern | Description |
|---------|-------------|
| P1 | Write-on-A, discover-on-B (4th instance) |
| P2 | Correct pattern exists but new code uses old |
| P3 | Commit pipeline selectivity (SessionEnd outputs never committed) |
| P4 | Cross-machine state divergence |
| P6 | Demonstrate-then-skip at subsequent transitions |
| P7 | 6-stage carry-forward pipeline (produce → commit → push → pull → deploy → verify) |

(tested: Windows)

---

## v0.63.0 -- Dynamic mission control dashboard, .gitignore fix, 30 file recovery (2026-03-21)

Session 5HyCwPtSDH: 35 missions, ~47 agents, 18 AARs, 16 decisions. The session that taught the harness how to learn continuously.

### New

| # | Change |
|---|--------|
| 1 | **Dynamic mission control dashboard** — `aitools dashboard` CLI command with `--serve` (live HTTP server, auto-updates when running estimate changes), `--stop`, `--status`, `--snapshot`. Zero external dependencies (Python stdlib). CORS-safe (localhost, not file://). Dual-script (.sh + .ps1) |
| 2 | **SessionStart hook** — `dashboard-serve.sh` auto-launches dashboard server. Zero user action. Calls `aitools dashboard --background` |
| 3 | **Lagebeurteilung Stop hook** — `estimate-refresh-stop.sh` tracks turns, injects context rot reminders at 20%+ context, detects stale running estimates. Implements D-CONTEXT-ROT-HOOK |
| 4 | **30 file recovery** — session Z1IhGrcgGO's 30 lost investigation files recovered from CC transcript extraction (Write tool call content in JSONL). Method: `extract-writes.py` parsed 11.4 MB transcript + 52 subagent transcripts |

### Fixes

| # | Change |
|---|--------|
| 1 | **`.gitignore` fix** (D-GITIGNORE-FIX) — replaced blanket `.aitools/` with selective patterns. Unblocks: running estimate tracking, channel/handoffs/, briefings/. Unanimous finding across M1, M2, M4 |
| 2 | **Running estimate at tracked path** — `.aitools/channel/running-estimate.json` now carries forward between machines via git |

### Session decisions (16)

D-CONTEXT-ROT-HOOK, D-OPERATIONAL-LEARNING-DUTY, D-GITIGNORE-FIX, D-MULTI-AGENT-PATTERNS, D-PER-SESSION-ESTIMATES, D-AITOOL-PREFIX, D-S1-LAUNCH, D-DASHBOARD-GOVERNANCE, D-ASSUMPTION-INJECTION, D-MARK-OR-VERIFY, D-NACHBESPRECHUNG, D-CLI-NATIVE-DASHBOARD, D-SILENT-DESCOPING-PREVENTION, D-DYNAMIC-HARD-REQUIREMENT, D-INLINE-SYNTHESIS, D-DELEGATION-GATE

### Hard requirements for accepting session

HR-1: Per-mission dashboards (auto-start at delegation). HR-2: Concurrent session dashboards (per-session ports). HR-3: Channel infrastructure (decisions #22-24). HR-4: Full platform support (.ps1 server). HR-5: Running estimate auto-freshness.

---

## v0.62.6 -- Handoff v3 update, /handoff workflow executed (2026-03-19)

Handoff prompt updated to v3 using the /handoff skill's full 8-step workflow (state audit → update → verify → amend). Captures v0.62.3-5 work: 6 AAR proposals implemented, 13 governed terms, session activity dashboard, cross-boundary verification RCA, surfacing duty findings, CC UX observation. 5 verification amendments applied (section numbering, exclusion count, term count, commit range, grammar).

---

## v0.62.5 -- Session activity dashboard, full /handoff governance (2026-03-19)

### New

| # | Change |
|---|--------|
| 1 | **Session activity dashboard** — interactive HTML report (`harvesting/2026-03-19_session-subagent-report.html`) showing all 40 subagent launches: identity, delegation prompts, skills, context, outcomes, duration, tokens. Dark theme, filterable, searchable, collapsible |
| 2 | **Exit code 1 AAR** — full investigation chain: cross-boundary verification failure class, false claim propagation RCA, 6 proposals implemented |

### Improvements

| # | Change |
|---|--------|
| 3 | **13 governed terms** — accepting session, assumption, Auftrag, blast radius, blocker, cross-boundary, delegating agent, handoff, Lagebeurteilung, lifecycle transition, Mitdenken, Reibung, Schwerpunkt |
| 4 | **Incident-governance** — ambiguity routing (terminological→/glossary, structural→/incident), TODO(glossary) markers |
| 5 | **Scratch skill** — lifecycle deletion warning |
| 6 | **Workspace rule** — channel/handoffs/ row |
| 7 | **Lagebeurteilung** — general-purpose capability in /handoff (5 transition points, assumption flush) |
| 8 | **PCI language** — "delegating agent" replaces fixed "S3", delegation duty component 9 (lifecycle transition awareness) |
| 9 | **"Accepting session"** — replaces "next session" throughout, staleness notes added |

### Session totals (Z1IhGrcgGO)

40 subagents, 3.4M tokens, 2h 54m compute, 1043 tool calls, 4 worktrees, 8 commits, v0.62.2–v0.62.5.

---

## v0.62.4 -- /handoff governance, glossary terms, ambiguity routing (2026-03-19)

All 6 AAR proposals implemented. 13 governed terms filed. Ambiguity routing in surfacing duty. Lagebeurteilung as general-purpose capability. Scratch lifecycle warning. Workspace rule updated. See v0.62.5 for consolidated description.

---

## v0.62.3 -- /handoff skill, harness verification, cross-boundary RCA (2026-03-18)

### New

| # | Change |
|---|--------|
| 1 | **`/handoff` skill** — user-level skill (`shared/skills/handoff/`) capturing the full session handoff workflow: Schwerpunkt declaration, session state audit (S2), Lagebeurteilung, handoff writing (S3), 9-criteria verification, amendments, commit. Applies German doctrine concepts (Schwerpunkt, Lagebeurteilung, Reibung, Mitdenken) as thinking tools. Deployed to Claude Code and Cursor |
| 2 | **Handoff prompt v2** — `plans/mission-command-briefing/handoff-prompt-v2.md`. 12 sections, verified 3x, covers 10 approved decisions, 12 open threads, 5 hard exclusions, provenance research across 6 doctrinal traditions |

### Improvements

| # | Change |
|---|--------|
| 3 | **Harness CI/CD investigation** — bootstrap problem identified (check-post-push.sh broken on macOS 16 days undetected). CI Phase 1 feasibility confirmed (shellcheck + tool-ops mock tests, ~30 lines YAML). Tool-ops "no" for aitools self-tracking reconciled via three-layer verification architecture |
| 4 | **Cross-boundary verification RCA** — false claim ("scratch not auto-cleaned") propagated through 5 subagents unchallenged. 10 missed catch points identified. New verification failure class: artifacts that cross lifecycle boundaries (session end/start) tested only within one side of the boundary |
| 5 | **`/handoff` skill scratch deletion fix** — removed scratch fallback, mandated permanent tracked location, added lifecycle survival to verification criterion 2, fixed "Project without plans/" adaptation that endorsed scratch |

### Harvested

33 artifacts from prior sessions (investigations, barrier analyses, extraction scripts)

---

## v0.62.2 -- Governed-data-access enforcement, harness definition update (2026-03-17)

### Improvements

| # | Change |
|---|--------|
| 1 | **Governed-data bypass vectors removed** — 28 governed registry JSON paths removed from 10 files (rules, reference docs, cursor rules). Agents no longer learn registry file paths from rules loaded at session start. Pre-commit step 16 (capability bypass audit) now passes |
| 2 | **Harness definition updated** — CLAUDE.md mission, `reference/harness.md`, and glossary definition aligned to: "aitools and the tools, context, state, artifacts, frameworks, and provenance it manages" |
| 3 | **`reference/harness.md` rewritten** — all governed JSON paths removed, artifact roles scoped out to future `/artifact-roles` skill, crisp one-line definition added |
| 4 | **Incident #50 filed** — sources-of-truth.md protected files table exposes all governed registry JSON paths as bypass vectors. Step 16 "known failure" rationalization proven wrong during live session |

### Governed-data fixes

| File | Paths removed |
|------|--------------|
| `.claude/rules/frameworks.md` | 2 (`framework-registry.json`) |
| `.claude/rules/tool-lifecycle.md` | 1 (`tool-registry.json`) |
| `.claude/rules/documentation-standards.md` | 1 (`incidents.json`) |
| `.claude/rules/tool-ops.md` | 1 (`tool-ops.json`) |
| `reference/framework-adoption.md` | 6 (`framework-registry.json` ×5, `incidents.json` ×1) |
| `reference/framework-governed-vocabulary.md` | 4 (`glossary.json` ×3, `framework-registry.json` ×1) |
| `reference/framework-three-layer-governance.md` | 1 (`framework-registry.json`) |
| `reference/managed-file-deployment.md` | 1 (`incidents.json`) |
| `reference/script-standards-detail.md` | 1 (`glossary.json`) |
| `.cursor/rules/managed-file-deployment.mdc` | 2 (`incidents.json` ×2) |

### Remaining (tracked)

9 governed registry paths remain in rules: `sources-of-truth.md` (6) and `incident-governance.md` (3). Both require design work — see Incident #50.

---

## v0.62.1 -- Brief integrity, #54 integration, readingOrder fix (2026-03-16)

### Improvements

| # | Change |
|---|--------|
| 1 | **Decision #54 integration** — 13 reciprocal `related` links fixed, component (15) added to #51 (systemic finding escalation from Plan Writer to improvement cycle) |
| 2 | **readingOrder fix** — 6 decisions (#49-#54) were missing from `meta.readingOrder`. Agents reading via /brief would have missed them. Now 53 active decisions across 12 phases, zero gaps |
| 3 | **Handoff prompt updated** — improvement cycle woven into plan-writing protocol (write-review escalation, Plan Writer template, cross-cutting table, sequencing). ReadingOrder aligned with brief |
| 4 | **Incident #49 filed** — subagent transcript search missed queue-operation messages, produced false fabrication claim |

---

## v0.62.0 -- Workspace governance, planning brief v6, harness improvement cycle (2026-03-16)

### New

| # | Change |
|---|--------|
| 1 | **aitools-workspace rule** — new `.claude/rules/aitools-workspace.md` governs the `.aitools/` namespace: project-scoped harness capabilities (channel, scratch, harvesting) with cross-machine carry-forward principle. Session-ephemeral data gitignored; carry-forward state (running estimates) tracked in git |
| 2 | **tool-registry.json** — unified JSON registry merging tool-registry.md + tool-versions.json. Governed by `/tool-registry` skill |
| 3 | **Mission command briefing** — 54-decision planning brief (`plans/mission-command-briefing/`) covering Mission Command, Platform Engineering, Mission Analysis, and Operational Learning frameworks |
| 4 | **Decision #53: Governed document drift prevention** — `governedBy` schema field + rule-write impact hook + plan-gate drift check. Structural enforcement against stale brief decisions |
| 5 | **Decision #54: Harness improvement cycle** — finding-to-verified-fix workflow through structured investigation, parallel barrier analysis, worktree-isolated editing, and independent re-audit |

### Improvements

| # | Change |
|---|--------|
| 6 | **Rules refined** — frameworks.md (deduplicated registry table), sources-of-truth.md (tool-registry.md→json), tool-lifecycle.md (install method discovery, trigger directive) |
| 7 | **Skills updated** — intent-writing (pre-write audit, multi-pass ambiguity removal, quality criteria, style calibration), intent-audit (quality/ambiguity checks, exemplar comparison), tool-registry (schema v1.0 alignment), incident (known limitations noted) |
| 8 | **harvest-session.sh** — JSON, YAML, and unknown file extensions now harvested instead of silently deleted |
| 9 | **5 brief decisions amended** — #3, #22, #26, #34, #50 aligned with workspace rule carry-forward principle (14→1 inconsistencies) |
| 10 | **Cross-machine carry-forward intent** — added to dotprofile CLAUDE.md and live ~/.claude/CLAUDE.md |

### Incidents

| # | Change |
|---|--------|
| 11 | **Incident #48** — agent asserts behavioral constraints without checking source artifacts (3rd occurrence of pattern) |
| 12 | **Incident #49** — subagent transcript search missed queue-operation messages, produced false fabrication claim |

### Harvesting

| # | Change |
|---|--------|
| 13 | **30+ session artifacts** harvested from sessions 84280c8b, eaacf9da, b8a9ed4e, and current session |
| 14 | **Handoff prompt** for continuation sessions |

---

## v0.61.2 -- AAR, test suite, governed data fix (2026-03-15)

### Improvements

| # | Change |
|---|--------|
| 1 | **After Action Review** — 731-line AAR of the tool-ops planning session harvested as a keep artifact. Covers session arc, 10 key decisions, 7 plan revisions, military doctrine parallels (Mission Command, OPORD, Backbrief), and lessons for future plans |
| 2 | **Tool-ops test suite** — 42 tests across 5 suites (schema integrity, drift detection, live contract tests, governed access enforcement, cross-reference validation). Harvested as a keep artifact for reuse |

### Bug fixes

| # | Change |
|---|--------|
| 3 | **Governed data bypass in tool-ops-claude-code.md intent** — intent statement referenced `tool-ops.json` and `incidents.json` directly instead of through governing skills. Found by tool-ops test suite (Suite 4). Fixed to reference `/tool-ops` and `/incident` skills |

---

## v0.61 -- Tool-ops framework, incidents rename, CC ops consolidation (2026-03-15)

### Breaking changes

| # | Change |
|---|--------|
| 1 | **Gap → Incident rename** — `known-gaps.json` renamed to `incidents.json`, `gap-governance.md` to `incident-governance.md`, `/gap` skill to `/incident`. Schema: removed `type` field (gap/ambiguity distinction), added `rootCause`, `correctiveAction`, `preventionLayer` nullable fields. All 72 files updated across rules, skills, hooks, reference docs, scripts, plans, cursor rules, glossary, and deploy |
| 2 | **CC ops files consolidated** — `claude-code-maintenance.md`, `claude-code-practices.md`, `claude-code-windows-shell.md` merged into `reference/tool-ops-claude-code.md`. All cross-references updated (14 files) |

### New frameworks

| # | Change |
|---|--------|
| 3 | **Tool operations framework** — per-tool operational metadata for deeply-integrated managed tools. Governs deny rules, hooks, context injection, KPIs, governance modes (audit→active), and verification specs. Grounded in SRE operational readiness, hook-rollout observe-to-enforce, and lean pull systems. New rule (`.claude/rules/tool-ops.md`), reference (`reference/framework-tool-ops.md`), registry (`reference/tool-ops.json`), skill (`/tool-ops`). Claude Code is the first implementation |

### New skills

| # | Change |
|---|--------|
| 4 | **`/incident`** (project) — replaces `/gap`. Files harness deficiencies with structured fields, severity classification, and root cause tracking. Updated schema with rootCause/correctiveAction/preventionLayer |
| 5 | **`/tool-ops`** (project) — governed access to tool-ops.json. Read operational metadata, update governance modes, manage per-tool entries |

### New hooks

| # | Change |
|---|--------|
| 6 | **`block-claude-code-guide.sh`** (PreToolUse on Agent) — blocks built-in Claude Code Guide subagent (Haiku model returns inaccurate schema), injects corrective harness context for other Agent calls. Resolves deny rule bypass (incident #26) |
| 7 | **`tool-ops-session-audit.sh`** (SessionEnd) — reads tool-ops.json, runs mock-json-pipe contract tests, checks deny rule drift, detects stale version deps, emits KPIs to `~/.claude/hooks/logs/tool-ops-audit.jsonl`. Advisory only (always exit 0) |

### Improvements

| # | Change |
|---|--------|
| 8 | **20 incidents migrated from effectiveness.md** — I1-I20 from the Claude Code effectiveness tracker now in `incidents.json` as entries #28-47 with structured fields. Original text preserved in effectiveness.md |
| 9 | **2 new incidents filed** — #26 (deny rule bypass via permissions.deny) and #27 (glossary hook registered but never deployed) |
| 10 | **Glossary updated** — "gap" and "ambiguity" deprecated, "incident" added. 8+ term sources updated |
| 11 | **Surfacing duty hook updated** — `surfacing-duty-stop.sh` now uses incident terminology, detects both gap and incident language for backward compatibility |
| 12 | **Intent blocks added** — `incident-governance.md`, `incident/SKILL.md`, `tool-ops-claude-code.md` now have formal intent statements |
| 13 | **Framework registry** — tool-ops entry added, gap governance entry renamed to incident governance |

---

## v0.60 -- Skills extraction, dotprofile adopt flow, dynamic skill discovery (2026-03-15)

### Breaking changes

| # | Change |
|---|--------|
| 1 | **Skills deployment extracted from setup-user-mcp** — skills are now deployed by `setup-user-skills.sh/.ps1` (new script pair). `setup-user-mcp` only handles MCP servers and deny rules. Entry points updated to call the new script |

### New features

| # | Change |
|---|--------|
| 2 | **Dynamic skill discovery** — `setup-user-skills` scans `shared/skills/*/` at runtime instead of hardcoding skill names. Adding a new skill to `shared/skills/` is all that's needed — no script changes required |
| 3 | **Dotprofile priority for skills and hooks** — dotprofile repo (`claude/skills/`, `claude/hooks/`) overrides shared versions, matching the existing CLAUDE.md priority pattern |
| 4 | **Reverse discovery** — `setup-user-skills` and `setup-user-hooks` scan deployed directories for user-created content not in any source and offer to adopt it to the dotprofile repo |
| 5 | **All 8 user-level skills now deploy** — was 2 (chrome-devtools, a11y-debugging). Now also deploys: intent-audit, intent-writing, investigate, optimize-plan, planning, scratch |
| 6 | **Dynamic skill embedding in build** — `build-deploy.sh` discovers and embeds all skills from `shared/skills/` at build time. Deploy scripts are fully self-contained with all skills |

### New hooks

| # | Change |
|---|--------|
| 7 | **`sh-file-fixup.sh`** (PostToolUse on Write\|Edit) — auto-fixes .sh files after creation/modification: CRLF→LF, chmod +x, git update-index --chmod=+x. Eliminates the recurring manual fixup cycle that interrupted every commit involving .sh files |
| 8 | **`surfacing-duty-stop.sh`** (Stop, prompt type) — periodic surfacing duty reminder every 30m in long sessions, plus gap-acknowledgment detection that prompts filing when agent says "pre-existing gap" without invoking /gap. Implements the Stop hook spec from gap-governance.md |

### Bug fixes

| # | Change |
|---|--------|
| 9 | **Accept & adopt target fixed** — skills and hooks adopt now writes to dotprofile repo (`<userRepoPath>/claude/skills/`, `claude/hooks/`), not to `shared/` in the aitools repo. Fixes gap #15 |
| 10 | **PS1 hooks parity** — `setup-user-hooks.ps1` now deploys scratch-init.sh and harvest-session.sh, matching the bash version |
| 11 | **First-deploy gap fixed** — `aitools` entry point now compares deploy list against repo source after pull+build. If the list changed, self-updates and re-execs so new deploy scripts run on the first deploy, not the second. Zero overhead when lists match (~1ms perl comparison) |
| 12 | **Raw echo in resolve_hook()** — changed to `printf '%s\n'` to satisfy check-script step 6 (no raw echo in setup scripts) |
| 13 | **Stop hook false positive** — suppresses gap-acknowledgment detection for 30m after known-gaps.json is modified, preventing false triggers when agent discusses a gap after filing it |

### Improvements

| # | Change |
|---|--------|
| 14 | **MergeHookEntry supports hook types** — bash and PS1 merge functions now accept a `hookType` parameter (default: `command`). Enables `prompt`-type hooks like the Stop hook |
| 15 | **User repo spec updated** — `reference/user-repo.md` now documents `claude/skills/` and `claude/hooks/` directories in the dotprofile structure |
| 16 | **CLAUDE.md deploy list updated** — includes `setup-user-skills` in the config scripts list |
| 17 | **Gap #25 filed** — deploy/setup-user-hooks embeds 2 of 6 hook scripts; settings.json references 4 missing paths on MDM machines |

---

## v0.59 -- Governance overhaul, artifact harvesting, tool evaluation framework (2026-03-15)

### New frameworks

| # | Change |
|---|--------|
| 1 | **Tool evaluation framework** — new rule (`.claude/rules/tool-evaluation.md`), `/tool-eval` skill, `/tool-registry` skill. Ranked evaluation principles, health flags (green/yellow/red), evaluation provenance in `reference/evaluations/` |
| 2 | **Artifact harvesting framework** — adopted from Disciplined Agile reuse engineering. New rule, `/harvest` skill, `harvesting/` directory, SessionEnd hook (`harvest-session.sh`) for classifying and preserving session work product |
| 3 | **Governed data access** — new rule (`.claude/rules/governed-data-access.md`), `/governed-data` skill. Codifies the principle that governed JSON files are accessed only through their governing skill |

### New skills

| # | Change |
|---|--------|
| 4 | **`/tool-registry`** (project) — governed access to tool registry data |
| 5 | **`/tool-eval`** (project) — evaluation process, health flag criteria, Homebrew verification checklist |
| 6 | **`/governed-data`** (project) — content placement standard, adding governed registries, compliance auditing |
| 7 | **`/harvest`** (project) — artifact harvesting lifecycle, manifest management, promotion workflow |
| 8 | **`/scratch`** (user-level) — ephemeral session scratch files, mktemp session directories, commit message pattern |

### New hooks

| # | Change |
|---|--------|
| 9 | **`scratch-init.sh`** (SessionStart) — creates unique session scratch directory, cleans stale dirs |
| 10 | **`harvest-session.sh`** (SessionEnd) — classifies scratch contents, harvests artifacts, audits harvesting/ |

### Improvements

| # | Change |
|---|--------|
| 11 | **Structured logging for aitools entry points** — `scripts/aitools` and `scripts/aitools.ps1` now use `[timestamp] [aitools] [level]` format for all step output. Added missing `blog_warn` to `build-deploy.sh` |
| 12 | **Pre-commit step 16 expanded** — now checks CLAUDE.md in addition to rules, adds `tool-registry.json` to governed files list |
| 13 | **Tool lifecycle rule rewritten** — 206→90 lines, added intent, stripped procedures that moved to skills |
| 14 | **Frameworks rule lean rewrite** — updated intent, added registries table rows for Glossary and Tool evaluation |
| 15 | **CLAUDE.md governed data cleanup** — removed 5 direct JSON references, removed stale Three-layer registries design principle |
| 16 | **Cross-reference sweep** — 14 files updated to reference `/tool-registry` skill instead of `tool-registry.md` |
| 17 | **Chrome DevTools skill** — added `.md` URL pattern for efficient Claude Code docs reading |
| 18 | **USO/UCI updates** — scratch directives now reference `/scratch` skill and session directories |
| 19 | **Framework registry** — Tool lifecycle entry updated (new concepts, artifacts), Governed data access entry updated (new skill), Artifact harvesting entry added. `lastUpdated` backfilled on all entries |
| 20 | **Framework reference files** — `framework-tool-lifecycle.md` and `framework-governed-data-access.md` rewritten to follow content placement standard (concepts only, no requirements duplication) |

---

## v0.58 -- Verified terminology, capability bypass detection (2026-03-14)

### Bug fixes

| # | Change |
|---|--------|
| 1 | **"unchanged" → "verified"** in 6 remaining setup scripts (setup-user-cursor, setup-user-mcp, setup-cursor-ide-mcp) — aligns with glossary-governed term |
| 2 | **Remove redundant inline summary block** from setup-user-cursor (.sh/.ps1) — was duplicating the end-of-run panel |
| 3 | **Fix 4 capability bypasses** in rules: `@reference/` to governed JSON replaced with skill references (frameworks.md, glossary.md, documentation-standards.md) |

### New features

| # | Change |
|---|--------|
| 4 | **Pre-commit step 15**: Deprecated summary terms — catches `"unchanged"` in `write_summary` calls |
| 5 | **Pre-commit step 16**: Capability bypass audit — catches `@reference/` to governed JSON in rules (Dennis & Van Horn 1966 capability model) |
| 6 | **Governed summary outcomes spec**: New section in `script-standards-detail.md` codifying governed vs deprecated summary detail values |

**Verified on:** macOS

---

## v0.57 -- Frameworks skill, governed data access, bug fixes #49/#50/#51 (2026-03-14)

### New features

| # | Change |
|---|--------|
| 1 | **`/frameworks` skill** (project-level): Read framework registry, add new adopted frameworks. Trigger directive in frameworks rule. |
| 2 | **Governed data access framework**: `reference/framework-governed-data-access.md` — pattern for registry access via skills instead of direct file reads. Three artifacts: skill, trigger directive, detection hook. |
| 3 | **Glossary detection hook**: `shared/hooks/glossary-skill-guard.sh` — fires on Read/Grep of glossary files, reminds agent to use /glossary skill. First governed data access hook. |

### Bug fixes

| # | Change |
|---|--------|
| 4 | **#49**: User repo template now includes `.gitignore` (`.scratch/`, `*.bak.*`, `.DS_Store`) |
| 5 | **#50**: User repo pull captures stderr via `2>&1` and logs via `log_detail` on failure (was `2>/dev/null`) |
| 6 | **#51**: Hook deployment migrated from bare `cp` to `deploy_managed_file` with interactive review, deploy tracking, and accept & adopt support |

### Improvements

| # | Change |
|---|--------|
| 7 | **Deployment outcome renames**: `unchanged`→`verified`, `adopted`/`merge-adopted`→`accept & adopt` across aitools-lib, setup-user-claude, setup-user-mcp, deploy tracker (8 files) |
| 8 | **Framework registry**: New governed-data-access framework entry |
| 9 | **Gap #24 filed**: No governed data access pattern for registry files |
| 10 | **Glossary**: 12 new governed terms (DTCC, discovery context, discipline, framework, etc.) |
| 11 | **Investigate skill**: Three-layer RCA check added |
| 12 | **Harness, adoption, three-layer governance docs**: Rule-skill governance, DTCC three-artifact requirement, three-layer completeness |

### Files created

| File | Purpose |
|------|---------|
| `.claude/skills/frameworks/SKILL.md` | Frameworks skill |
| `reference/framework-governed-data-access.md` | Governed data access framework doc |
| `shared/hooks/glossary-skill-guard.sh` | Glossary skill detection hook |

**Verified on:** macOS

---

## v0.56 -- Install audit findings, Auth0 platform plan (2026-03-14)

### Improvements

| # | Change |
|---|--------|
| 1 | **Gap #23 filed**: Credential storage undocumented; keychain prompts block `aitools install` (85s delay, 6-8 prompts on macOS for gh/pup). Linked to Auth0 roadmap item. |
| 2 | **3 GH issues filed**: User repo pull fails on untracked file conflicts (#49), user repo pull suppresses stderr (#50), hooks silently overwritten via bare cp (#51). Gap #1 linked to #51. |
| 3 | **Nobul Auth0 platform plan**: `plans/nobul-auth0-platform.md` — 5-phase plan for centralized credential management via Auth0 tenant (auth.nobul.tech). Phase 1: `aitools auth` CLI + GitHub device flow. Phases 2-5: multi-provider, token lifecycle, web apps (vcard/credits), RBAC. |
| 4 | **ROADMAP.md**: Auth0 platform added as high-priority planned item |

### Files created

| File | Purpose |
|------|---------|
| `plans/nobul-auth0-platform.md` | Auth0 platform implementation plan (5 phases) |

**Verified on:** macOS

---

## v0.55 -- Framework adoption infrastructure (2026-03-14)

### New features

| # | Change |
|---|--------|
| 1 | **Framework adoption lifecycle**: `reference/framework-adoption.md` — 9-step discovery-to-continuation cycle for adopting established discipline concepts into the harness |
| 2 | **Framework registry**: `reference/framework-registry.json` — structured source of truth for all adopted frameworks (8 frameworks: gap governance, source of truth, three-layer governance, tool lifecycle, managed file deployment, incident investigation, intent documentation, hook rollout) |
| 3 | **Harness architecture**: `reference/harness.md` — defines the 5 harness components (rules, references, skills, hooks, plans) and their relationships |
| 4 | **Governed vocabulary**: `reference/framework-governed-vocabulary.md` + `reference/glossary.json` + `/glossary` skill — base artifacts, scope modifiers, and composition convention for consistent terminology |
| 5 | **`/intent-writing` skill** (user-level): Draft intent statements with purpose/scope/audience structure |
| 6 | **`/intent-audit` skill** (user-level): Verify existing intent statements against file content |
| 7 | **`/glossary` skill** (project-level): Read governed vocabulary definitions, add new terms |

### Improvements

| # | Change |
|---|--------|
| 8 | **Gap governance enriched schema**: discovery context, discipline, frameworks, reference file fields added to known-gaps.json entries |
| 9 | **Frameworks rule** (`.claude/rules/frameworks.md`): Intent, registry of registries (frameworks, gaps, tools), three-layer pattern reference |
| 10 | **Glossary rule** (`.claude/rules/glossary.md`): Governed terms always in context, definitions via skill/JSON |
| 11 | **CLAUDE.md**: Three-layer registries design principle, document intent principle updates |
| 12 | **Gap #20 filed**: No process discipline rule governs plan adherence or deviations. Reference file: `reference/gap-020-process-discipline.md` |
| 13 | **Gap #21 filed**: Tool registry markdown needs migration to three-layer pattern |
| 14 | **Gap #22 filed**: Gap registry has no read/context skill |
| 15 | **8 framework reference files**: Per-framework documentation with discipline source, key concepts, and implementing artifacts |

### Files created

| File | Purpose |
|------|---------|
| `reference/framework-adoption.md` | Discovery-to-continuation lifecycle |
| `reference/framework-registry.json` | Framework registry (structured data) |
| `reference/harness.md` | Harness architecture (5 components) |
| `reference/framework-governed-vocabulary.md` | Vocabulary composition convention |
| `reference/glossary.json` | Governed vocabulary definitions |
| `reference/framework-gap-governance.md` [now: `framework-incident-governance.md`] | Gap governance framework doc |
| `reference/framework-source-of-truth.md` | Source of truth framework doc |
| `reference/framework-three-layer-governance.md` | Three-layer governance framework doc |
| `reference/framework-tool-lifecycle.md` | Tool lifecycle framework doc |
| `reference/framework-managed-file-deployment.md` | Managed file deployment framework doc |
| `reference/framework-incident-investigation.md` | Incident investigation framework doc |
| `reference/framework-intent-documentation.md` | Intent documentation framework doc |
| `reference/framework-hook-rollout.md` | Hook rollout framework doc |
| `reference/gap-020-process-discipline.md` [now: `incident-020-process-discipline.md`] | Gap #20 reference file |
| `.claude/skills/glossary/SKILL.md` | Glossary skill |
| `shared/skills/intent-writing/SKILL.md` | Intent writing skill |
| `shared/skills/intent-audit/SKILL.md` | Intent audit skill |

**Verified on:** macOS

---

## v0.54.1 -- Skill architecture, hook redesign, 12 gap filings (2026-03-13)

### New features

| # | Change |
|---|--------|
| 1 | **`/gap` skill** (project-level): File gaps/ambiguities to known-gaps.json with classification decision tree, severity assignment, protected file review gate. Model-invocable. |
| 2 | **`/audit` skill** (project-level): Deep governance review — cross-references, gap health, stale entries, TODO(gap) markers, skill coverage, plan consistency. User-invocable only. |
| 3 | **`/planning` skill** (user-level): Session flow, context budgets per model, batch sizing, subagent coordination, user-as-co-architect, decision evaluation criteria (state/context/leverage/risk/precedent/ambiguity). |
| 4 | **`/optimize-plan` skill** (user-level): Living plan review — stale sections, dependency graph, leverage map, scope assessment, context-window-aware depth. |
| 5 | **`/investigate` skill** (user-level): Full incident lifecycle with RCA (5 Whys, Swiss cheese model, timeline), barrier analysis for evaluating corrective actions, escalation framework. |

### Improvements

| # | Change |
|---|--------|
| 6 | **Plan file major revision**: 40 skills (32 user + 8 project), skill placement framework, SubagentStart pre-built cache, 20 foundational decisions, 7 hook specifications, exclusion criteria, telemetry architecture (SQLite + Datadog), barrier analysis methodology, dependency map design |
| 7 | **CLAUDE.md**: "End users are developers" principle (single/multi-platform), skill locations (user-level + project-level), project structure tree |
| 8 | **documentation-standards.md**: Skill placement section with user/project criteria, split threshold, no-override rule |
| 9 | **gap-governance.md**: Streamlined hook specs to reference plan, decisions-tracking pattern |
| 10 | **known-gaps.json**: 12 new gaps (IDs 6-17) |
| 11 | **UCI coaching**: "Suggest answers with questions" — 6-point evaluation criteria |
| 12 | **Session working convention**: 60-70% context budget, structured flow, resume-from markers |

### Files created

| File | Purpose |
|------|---------|
| `.claude/skills/gap/SKILL.md` [now: `incident/SKILL.md`] | Gap filing skill with tests |
| `.claude/skills/audit/SKILL.md` | Governance audit skill with tests |
| `shared/skills/planning/SKILL.md` | Session and plan strategy skill with tests |
| `shared/skills/optimize-plan/SKILL.md` | Living plan review skill with tests |
| `shared/skills/investigate/SKILL.md` | Incident lifecycle + RCA skill with tests |

**Verified on:** Windows

---

## v0.54 -- Governance and compliance framework (2026-03-13)

### New features

| # | Change |
|---|--------|
| 1 | **Design Principles** in CLAUDE.md: Three-layer governance (prevention/detection/audit), ambiguity-as-defect, full context over token budgeting, specs vs state, separate tool harnesses, skills as enablement |
| 2 | **`.claude/rules/gap-governance.md`** (NEW): Decision tree (gap vs ambiguity vs roadmap vs issue), severity scale, lifecycle (open/planned/closed), surfacing duty, staleness rule (90 days), `/gap` and `/audit` skill interface specs, SubagentStart and PreToolUse hook specs |
| 3 | **`reference/known-gaps.json`** (NEW): Migrated 5 existing gaps from markdown to structured JSON with severity, type, created/updated dates. Replaces `known-gaps.md`. |
| 4 | **`plans/governance-and-compliance-framework.md`** (NEW): Full implementation plan — 30 skills (15 managed tools + 3 dependencies + 3 build tools + 9 process/workflow), hook specifications, permission strategy, edge cases, verification steps |

### Improvements

| # | Change |
|---|--------|
| 5 | **Cursor rule parity killed**: Removed `cursor-rule-parity.md` rule. Claude Code and Cursor are separate tool harnesses managed independently — no parity requirement. |
| 6 | **`documentation-standards.md`**: Replaced cursor parity bullet with gap-governance cross-reference; updated `known-gaps.md` → `known-gaps.json` |
| 7 | **`sources-of-truth.md`**: Updated protected files table — `known-gaps.md` → `known-gaps.json` with governance rule reference |
| 8 | **`ROADMAP.md`**: Added governance & compliance framework entry linking to plan |

### Files created

| File | Purpose |
|------|---------|
| `.claude/rules/gap-governance.md` [now: `incident-governance.md`] | Gap/ambiguity governance rule — decision tree, lifecycle, skill/hook specs |
| `reference/known-gaps.json` [now: `incidents.json`] | Structured gap tracking (replaces known-gaps.md) |
| `plans/governance-and-compliance-framework.md` | Implementation plan for 30 skills, hooks, permissions |

### Files removed

| File | Reason |
|------|--------|
| `.claude/rules/cursor-rule-parity.md` | Replaced by "Separate tool harnesses" design principle |
| `reference/known-gaps.md` | Replaced by `reference/known-gaps.json` [now: `incidents.json`] |

**Verified on:** Windows

---

## v0.53 -- Close documentation gaps for managed file deployment (2026-03-13)

### Added

| # | Change |
|---|--------|
| 1 | **Mission statement** in CLAUDE.md: Cross-platform tool lifecycle management, configuration, and AI context orchestration |
| 2 | **`.claude/rules/managed-file-deployment.md`** (NEW): Deployment type definitions (markdown, JSON config, shell script), content sources, shared requirements, platform-specific config values |
| 3 | **`reference/known-gaps.md`** (NEW): Consolidated tracking of 5 known out-of-spec items — hook deployment, JSON backup parity, JSON interactive review, MCP disable scope, backup proliferation |
| 4 | **Layered reference architecture** in `documentation-standards.md`: Rules = concise directives, references = implementation detail, `@` link convention, function attribution without line numbers |
| 5 | **10 reference sections** appended to `reference/managed-file-deployment.md`: deployment types, content sources, platform-specific config values, shell script detail, JSON config review detail, diff mechanisms, AI-assisted merge detail, backup policy, env var deployment, auth file policy |
| 6 | **Cursor CLI config behavior** in `tool-registry.md`: managed fields table, MCP disable scope known issue, platform-specific MCP commands |
| 7 | **Perl PERLIO deployment** in `tool-registry.md`: build-time scope, PATH priority, Git Bash bundled perl behavior |
| 8 | **MCP server disable scope** in `tool-lifecycle.md`: per-project vs per-user asymmetry between Cursor CLI and Claude Code |
| 9 | **Deployment pattern updates** in `tool-lifecycle.md`: new onboarding checklist bullet for deployment types table |
| 10 | **JSON field-level review** in `interactive-menus.md`: review display, menu options, adopt rules for JSON config deployments |

### Changed

| # | Change |
|---|--------|
| 11 | **Backup section** in `config-file-safety.md`: now mandates per deployment type (internal for text, caller for JSON), cross-refs deployment rule |
| 12 | **`@` consistency**: ~44 cross-reference paths standardized across 8 rules files to use `@` prefix convention |
| 13 | **Cursor parity**: new `managed-file-deployment.mdc`, extended `tool-lifecycle.mdc` (+4 sections), `config-file-safety.mdc` (backup), `documentation-standards.mdc` (+3 sections) |
| 14 | **Sources-of-truth**: added `managed-file-deployment.md` and `known-gaps.md` to protected files table |
| 15 | **Cursor CLI Windows version**: updated from `pending` to `2026.03.11-6dfa30c` in tool-registry.md |
| 16 | **Datadog Pup Windows version**: updated to `0.31.0` in tool-versions.json |

### Files created

| File | Purpose |
|------|---------|
| `.claude/rules/managed-file-deployment.md` | Deployment type definitions, content sources, platform config rules |
| `.cursor/rules/managed-file-deployment.mdc` | Cursor parity for above |
| `reference/known-gaps.md` [now: `incidents.json`] | Known out-of-spec code tracking |

**Verified on:** Windows

---

## v0.52.8 -- Fix deploy/ drift, Strawberry Perl PERLIO, cross-platform.md slim-down (2026-03-13)

### Fixed

| # | Change |
|---|--------|
| 1 | **Step 7 deploy/ drift (FAIL → PASS)**: `check-lib.ps1` prepends Strawberry Perl to PATH; when Step 7 spawned `build-deploy.sh` from that context, Strawberry Perl's `:crlf` text mode doubled CR in `extract_between --crlf` output (`\r\r\n`). Fix: `export PERLIO=:perlio` near top of `build-deploy.sh` — disables CRLF layer, matching Git perl. Removed redundant `binmode ARGVOUT` from final CRLF conversion. |

### Changed

| # | Change |
|---|--------|
| 2 | **`cross-platform.md` slim-down** (214 → 112 lines): Moved gotcha details, code examples, and explanatory prose to new `reference/cross-platform-detail.md`. Consolidated 6 separate gotcha sections into single "Windows platform gotchas" bullet list with `@reference` pointer. All inbound section heading references preserved. |
| 3 | **Cursor rule parity**: Updated `.cursor/rules/cross-platform.mdc` with Strawberry Perl text mode gotcha. |
| 4 | **Tool registry/versions**: Added Platform Gotchas subsection to Perl entry in `tool-registry.md`. Added PERLIO note to `tool-versions.json`. |

(tested: Windows)

---

## v0.52.7 -- OS guard standardization, init-logging, dead code cleanup (2026-03-13)

### Added

| # | Change |
|---|--------|
| 1 | **`init-logging.sh/.ps1`**: New sourced libraries that auto-detect the caller and initialize structured logging. Sourced before the OS guard so guards can use `log_error`/`LogError` for Datadog-parseable error messages. |
| 2 | **PSO: Fail, don't mask**: New standing order -- never mask broken states with fallbacks. Surface failures via structured logging; remediate root cause. |
| 3 | **OS guard patterns** in `cross-platform.md`: Canonical copyable guard patterns, exemptions table, dead code rule. |
| 4 | **OS guard logging convention** in `script-standards-detail.md`: Rationale for structured logging in guards (Datadog observability). |
| 5 | **Git Bash PATH shadowing** documentation in `cross-platform.md`: Documents how Git's bundled tools shadow managed installs when Git Bash spawns pwsh. |
| 6 | **Check script block order** in `script-standards.md`: Documented the init-logging double-init pattern for check scripts. |
| 7 | **Windows tool versions**: Populated `tool-versions.json` for 13 tools previously null on Windows. |

### Fixed

| # | Change |
|---|--------|
| 8 | **4 PS1 check scripts used `$IsMacOS` guard**: Missed Linux. Changed to `-not $IsWindows` (catches macOS AND Linux). |
| 9 | **10 check scripts used raw output in guards**: `Write-Host`/`echo` replaced with `LogError`/`log_error` via init-logging. |
| 10 | **Git Bash PATH shadowing in `check-lib.ps1`**: Removed blanket Git `usr/bin` PATH prepend. Now explicitly prepends managed Strawberry Perl directory, ensuring it takes priority over Git's bundled perl (5.38.2 vs 5.42.0). |
| 11 | **`Initialize-Logging` wrong Linux path**: macOS path (`~/Library/Logs/aitools`) was used for Linux. Added 3-way platform split: Windows (`$LOCALAPPDATA`), macOS (`~/Library/Logs`), Linux (XDG_STATE_HOME). |
| 12 | **Step 21 hardcoded `macos` platform key**: Now uses `platform.system()` for dynamic detection. Works on Windows and Linux. |

### Removed

| # | Change |
|---|--------|
| 13 | **Dead `$IS_WINDOWS` branches** in `check-pre-commit.sh` (step 2) and `check-post-push.sh` (step 6): OS guard exits on Windows, so `elif $IS_WINDOWS` branches with `cygpath` were unreachable. Also removed `if $IS_MACOS` wrapper -- replaced with `require_pwsh` (works on macOS AND Linux). |
| 14 | **Dead `$IsMacOS`/`$IsLinux` branches** in `check-post-push.ps1`: Platform key and python command simplified from 3-way conditional to constants (OS guard ensures Windows-only). |

### Changed

| # | Change |
|---|--------|
| 15 | **Bridge pattern docs**: Updated `script-standards-detail.md` -- double-init is safe and deterministic, not fragile. |
| 16 | **CC version**: Updated `claude-code-maintenance.md` from 2.1.70 to 2.1.74. |
| 17 | **Cursor rule parity**: Updated `cross-platform.mdc` and `script-standards.mdc` with guard patterns, check script block order, PATH shadowing. |

(tested: Windows)

---

## v0.52.6 -- Post-integration fixes (2026-03-12)

### Fixed

| # | Change |
|---|--------|
| 1 | **deploy/setup-perl.sh missing +x bit (#46)**: `build-deploy.sh` sets filesystem `chmod +x` but didn't update git index. Fixed with `git update-index --chmod=+x`. |
| 2 | **Perl missing from version command dictionaries (#46)**: Added `perl --version` to `$toolCmds`/`TOOL_CMDS` in check-post-push scripts. Onboarding checklist amended to prevent recurrence. |
| 3 | **`skipped` return value unhandled (#47)**: setup-user-mcp skills loop and setup-user-claude rules loop now explicitly handle `skipped`/`unchanged` per return value contract. |
| 4 | **Step 31 over-broad extraction (#48)**: Rewrote perl regexes with flip-flop operator to scope extraction to target functions (`Deploy-ManagedFile`, `Record-DeployOutcome`) instead of entire lib files. |

### Changed

| # | Change |
|---|--------|
| 5 | **interactive-menus.md**: Clarified return value contract as per-call-site (not per-file). Documented step 30 file-level limitation. |
| 6 | **tool-lifecycle.md**: Added check-post-push version command dictionaries to onboarding checklist. |

(tested: Windows)

---

## v0.52.5 -- Refresh-Path fix, managed Perl lifecycle (2026-03-12)

### Fixed

| # | Change |
|---|--------|
| 1 | **Refresh-Path drops runtime PATH entries (#45)**: Changed from destructive replace to additive merge -- preserves entries inherited from parent process and added by `Ensure-ToolOnPath`. All 33 callers benefit. |
| 2 | **check-lib.ps1 Git tools PATH**: Explicitly add Git's `usr/bin` to PATH at init as safety net for bundled tools. |

### Added

| # | Change |
|---|--------|
| 3 | **Perl as managed tool**: Full lifecycle -- setup-perl.ps1/.sh, installer integration, build pipeline, tool-registry entry. Replaces fragile dependency on Git for Windows bundled perl. |
| 4 | **Bundled dependencies** section in `.claude/rules/tool-lifecycle.md`: defines graduation path for tools that ship inside other tools. |
| 5 | **Refresh-Path documentation** in `.claude/rules/cross-platform.md`. |

### Platform testing

- Windows: tested
- macOS: not tested (PS1-only changes; bash unaffected)

---

## v0.52.4 -- Merge UX fixes + deployment flow documentation (2026-03-12)

### Fixed

| # | Change |
|---|--------|
| 1 | **Merge preview encoding (#42, PS1)**: `Try-AutoMerge` now uses in-place `git merge-file` + `[IO.File]::ReadAllText` instead of pipeline capture through OEM codepage -- fixes Unicode mojibake (em-dash, arrows) on Windows. |
| 2 | **Trailing blank lines (#43)**: Normalize trailing whitespace in `Deploy-ManagedFile` / `deploy_managed_file` before content comparison -- prevents false diffs on every deploy-adopt-deploy cycle. |
| 3 | **Auto-merge menu (#44)**: Replace separate `[y]es` + `[a]dopt` with single `[a]ccept` that deploys merge AND updates profile. New return value `merge-adopt` / `merge-adopted` handled by all callers. |

### Added

| # | Change |
|---|--------|
| 4 | **Deployment flow documentation**: New rule `.claude/rules/interactive-menus.md`, new reference `reference/managed-file-deployment.md` (full state machine spec), new cursor rule `.cursor/rules/interactive-menus.mdc`. Cross-references added to `script-standards.md`, `config-file-safety.md`, `sources-of-truth.md`, `cursor-practices.md`, `post-push-checklist.md`. |
| 5 | **Check steps 29-31** (post-push): menu parity audit, return value coverage audit, deployment state machine sync. |

### Platform testing

- Windows: tested
- macOS: not tested (bash syntax validated, PS1 encoding fix is Windows-only)

## v0.52.3 -- Auto-merge engine swap, NASM detection, pup messaging, log locking (2026-03-12)

### Fixed

| # | Change |
|---|--------|
| 1 | **Merge engine (#38, CRITICAL)**: Replace `diff3` with `git merge-file -p` -- `Find-Diff3` computed wrong path on Windows (2 levels up instead of 3), so 3-way merge never worked. Rename to implementation-agnostic names (`try_auto_merge`/`Try-AutoMerge`). |
| 2 | **NASM detection (#39)**: Check known install paths before declaring "not found" -- winget user-scope install at `%LOCALAPPDATA%\bin\NASM\` not on session PATH. |
| 3 | **Pup messaging (#40)**: Compare version before/after `cargo install` -- show "already up to date" instead of "upgraded" when unchanged. |
| 4 | **Log file locking (#41)**: Replace `Add-Content` with `[IO.File]::AppendAllText()` in PS1 logging -- prevents exclusive lock contention between concurrent `aitools` instances. |

### Platform testing

- Windows: tested
- macOS: not tested (tested: Windows)

---

## v0.52.2 -- Fix pre-pull checkout data loss, resume merge fixes (2026-03-12)

### Fixed

| # | Change |
|---|--------|
| 1 | **Pre-pull checkout (#37)**: Remove `scripts/` from `git checkout HEAD --` in entry points -- was silently destroying uncommitted source files. Root cause: `build-deploy.sh` chmod on `scripts/*.sh` created mode noise, checkout cleared noise + real work. |
| 2 | **Build chmod**: Remove `scripts/` from `chmod +x` in `build-deploy.sh` -- eliminates the mode noise source. |
| 3 | **Error severity (#34)**: `log_warn` -> `log_error` for AI merge failure (user-requested operation). |
| 4 | **Start telemetry (#36)**: Add invocation start log line before CLI call in `invoke_ai`/`Invoke-AI` retry loop. |
| 5 | **Shadow bootstrap (#32)**: Seed deploy shadow from existing content when empty -- enables auto-merge for pre-existing files. |
| 6 | **Prompt fences (#33)**: ALL-CAPS anti-fence rule + defense-in-depth stripping of code fences from AI output. |
| 7 | **Spinner + transparency (#35)**: Show backend/tier/filename before AI merge; animated spinner during invocation. |

### Added

| # | Change |
|---|--------|
| 8 | **git-safety rule**: `.claude/rules/git-safety.md` + Cursor parity -- codifies deploy/ ephemeral, scripts/ never-reset. |
| 9 | **User-facing AI standards**: New section in agentic-standards rule (transparency, progress, failure severity). |
| 10 | **CLAUDE.md**: deploy/ lifecycle added to Key Decisions. |

### Platform testing

- Windows: tested
- macOS: not tested (tested: Windows)

Closes #32, #33, #34, #35, #36, #37

---

## v0.52.1 -- Fix post-push check false positives (steps 26, 27) (2026-03-12)

### Fixed

| # | Change |
|---|--------|
| 1 | **Step 26 PS1**: Replace `-replace` chain with Perl extraction -- fixes false-positive WARN from ordering bug (`.sh$` stripped before parenthetical suffix). |
| 2 | **Step 26 both**: Add `setup-user-X` → `-X` abbreviation matching (was only stripping `setup-`). |
| 3 | **Step 27 both**: Delegate to `Check-BuildPrereqs`/`check_build_prereqs` framework instead of bare `Get-Command`/`command -v` -- gets KnownPaths fallback, architecture filtering, correct install instructions from single source of truth. |
| 4 | **pre-update command**: Add build prerequisite failure mode to known failures table; recommend `aitools install` when prereqs missing. |

---

## v0.52.0 -- Agentic framework, merge overhaul, clip2md refactor (2026-03-12)

### Added

| # | Change |
|---|--------|
| 1 | **`invoke_ai` / `Invoke-AI`**: Generalized AI invocation in aitools-lib. Multiple backends (claude/agent CLI), speed tiers (fast/balanced/quality), permission tiers (none/readonly/full/dangerous), validation callbacks, automatic retry, telemetry logging. |
| 2 | **Agentic standards rule**: `.claude/rules/agentic-standards.md` -- prompt design pattern (Role/Context/Task/Constraints/Format), evaluation lifecycle, speed/permission governance. |
| 3 | **Agentic framework reference**: `reference/agentic-framework.md` -- detailed spec. |
| 4 | **Merge prompt overhaul**: Context-rich prompt with file descriptions, deploy semantics, unified diff. AI applies diff to local instead of rewriting. |
| 5 | **RFC-0002**: aitools / nobul-ops coordination principles. |

### Changed

| # | Change |
|---|--------|
| 6 | **Check 5 validation**: Header preservation (60% threshold) replaces verbatim line matching. |
| 7 | **Merge speed**: sonnet (balanced) instead of default opus. |
| 8 | **Merge errors**: User-friendly messages ("rewrote too much" vs "structural overlap"). |
| 9 | **clip2md**: Opportunistic `invoke_ai fast` (haiku/auto). `--no-session-persistence` added. |

### Notes

- Agent CLI (Cursor): `--model auto` default for all speed tiers (account limitation). Speed via prompt hints only.

### Platform testing

- Windows: tested
- macOS: not tested (tested: Windows)

---

## v0.51.0 -- Install method discovery process, fix AI merge validation (2026-03-12)

Closes #25, #26, #27.

### Fixed

| # | Change |
|---|--------|
| 1 | **AI merge validation false positive** (#25): Check 3 matched bare keywords ("permission") in CLAUDE.md content. Replaced with sentence-level conversational-refusal patterns. |
| 2 | **Rejected AI merge output wall of text** (#27): Multi-KB content dumped to console as single line. Now uses `LogDetail`/`log_detail` (file-only) per line. |

### Changed

| # | Change |
|---|--------|
| 3 | **CMake prereq: uv tool instead of winget** (#26): Changed from `winget install Kitware.CMake` (needs admin) to `uv tool install cmake` (user-level, installs to `~/.local/bin`). Decision based on cmake.org/download which lists pip as an official method (winget not mentioned). PyPI package maintained by Kitware. `uv tool` preferred over `uv pip` because it installs to a PATH-included directory. |
| 4 | **CMake auto-install in setup-datadog**: When CMake missing, attempts `uv tool install cmake` before falling back to ACTION item. |

### Added

| # | Change |
|---|--------|
| 5 | **Install method discovery process**: New rule section in `tool-lifecycle.md` + detailed playbook (`reference/tool-evaluation-playbook.md`). Requires reading official tool documentation, evaluating install methods against criteria, trial installation, and documenting rationale. Applies to managed tools AND build prerequisites. |
| 6 | **`log_detail` / `LogDetail`**: File-only structured logging for diagnostic content. |
| 7 | **AI merge progress message**: "merging via AI (this may take 30-60s)..." |
| 8 | **`Test-IsAdmin` helper**: Admin detection for future elevation framework. |

### Platform testing

- Windows: tested (CMake trial install, AI merge regression test)
- macOS: not tested (tested: Windows)

---

## v0.50.2 -- Fix AI merge prompt corruption (2026-03-11)

Closes #24.

### Fixed

| # | Change |
|---|--------|
| 1 | **AI merge prompt corruption** (#24): `_invoke_ai_merge` / `Invoke-AiMerge` referenced temp file paths in prompts instead of inlining content. Claude CLI with `--allowedTools ""` couldn't read the files, responded conversationally, and the response was written to disk as "merged" content. Prompt now inlines all content using XML delimiters (`<SOURCE>`, `<LOCAL>`). |

### Added

| # | Change |
|---|--------|
| 2 | **AI merge output validation**: `validate_ai_merge_output` (bash) / `Test-AiMergeOutput` (PS1) rejects conversational text, code fences, permission language, truncated output, and content with no structural overlap. |
| 3 | **AI merge refinement loop**: after merge preview, user can `[r]efine` with feedback for iterative improvement, or `[y]es` accept / `[n]o` reject. |
| 4 | **Merge write-back**: accepted merges sync to dotprofile repo with auto commit/push. |
| 5 | **Agentic prompt patterns doc**: `reference/agentic-prompt-patterns.md` documents safe `claude -p` usage in aitools scripts. |

### Platform testing

- macOS: tested
- Windows: not tested (tested: macOS)

## v0.50.1 -- Fix NASM detection, deploy UX overhaul (2026-03-11)

Closes #22, #23.

### Fixed

| # | Change |
|---|--------|
| 1 | **NASM KnownPaths corrected** (#22): winget NASM.NASM installs to `%LOCALAPPDATA%\bin\NASM\`, not `C:\Program Files\NASM\`. Primary path updated; Program Files kept as secondary. |
| 2 | **CMake paths marked UNVERIFIED**: documented as assumed, pending empirical verification. |
| 10 | **check-prereq-detection step 6 crash**: `CheckLogInit`/`check_log_init` didn't initialize aitools-lib logging vars (`logFile`/`LOG_FILE`, etc.), so lib functions called from check steps (e.g., `Check-BuildPrereqs` → `Ensure-ToolOnPath` → `Log`) threw null-path errors under strict mode. Fixed with a bridge pattern in both check-lib files. |

### Changed

| # | Change |
|---|--------|
| 3 | **Deploy state tracking**: new manifest + shadow system eliminates unnecessary prompts. Auto-deploys when user hasn't edited the local file (handles profile.json interpolation changes silently). |
| 4 | **Deploy diff review UX** (#23): lowercase options, directional labels (`source wins -> local`, `local wins -> profile`), context header, clear outcome messages. |
| 5 | **Non-agentic merge** via `diff3`: automatic 3-way merge using deploy shadow as common ancestor. Clean merges shown for confirmation; conflicts fall through to AI merge. |
| 6 | **AI merge** via `claude -p`: agentic fallback with preview and confirmation. Falls back gracefully if claude CLI unavailable. |

### Added

| # | Change |
|---|--------|
| 7 | **KnownPaths empirical verification rule**: new rule requiring all KnownPaths to be verified on actual machines. Applies to tools AND build dependencies. |
| 8 | **check-prereq-detection steps 10-12** (PS1) / **9-10** (bash): empirical path verification, tool-registry cross-reference, verification status audit. |
| 9 | **check-post-push**: deploy state integrity step (manifest/shadow consistency). |
| 11 | **Logging architecture documented**: new section in `script-standards-detail.md` describing setup vs check vs build logging systems and the bridge pattern. Rules updated in `.claude/rules/` and `.cursor/rules/`. |

### Verified

- Windows: all changes tested (tested: Windows)
- macOS: bash changes not tested (tested: Windows)

---

## v0.50.0 -- Fix build prerequisite detection false negatives (2026-03-11)

Closes #20.

### Added

| # | Change |
|---|--------|
| 1 | **`Ensure-ToolOnPath` / `ensure_tool_on_path`**: New reusable lib functions with 3-step detection: PATH check, registry/cache refresh (`Refresh-Path` / `hash -r`), known filesystem paths fallback with session PATH update. |
| 2 | **`KnownPaths` + `ToolName` fields** on `$script:BuildPrereqs` entries (PS1): enables `Check-BuildPrereqs` to fall back to filesystem detection when `Get-Command` fails. |
| 3 | **`check-prereq-detection.ps1` / `.sh`**: New check script pair verifying KnownPaths coverage, function availability, and consumer script integration. |

### Fixed

| # | Change |
|---|--------|
| 4 | **NASM false negative in setup-datadog** (#20): `Check-BuildPrereqs` now falls back to known install paths when `Get-Command` / `command -v` fails (tool installed but not on PATH in current session). |
| 5 | **setup-rust.ps1 "restart terminal" eliminated**: After NASM install, uses `Ensure-ToolOnPath` to find NASM at known locations and add to session PATH instead of giving up with a restart warning. |
| 6 | **setup-datadog belt-and-suspenders**: Both `.ps1` and `.sh` now call `Refresh-Path` / `hash -r` before `Check-BuildPrereqs` to pick up tools installed by earlier steps in the same session. |

### Verified

- Windows: all changes tested (syntax, check-prereq-detection 9/9 PASS, check-pre-commit 0 FAIL)
- macOS: not tested -- `ensure_tool_on_path` (bash) and `check-prereq-detection.sh` need verification (tested: Windows)

---

## v0.49.0 -- Centralize diff review deploy flow into lib functions (2026-03-11)

### Added

| # | Change |
|---|--------|
| 1 | **`deploy_managed_file` / `Deploy-ManagedFile`**: New lib function centralizing the full compare→backup→prompt→write flow for managed file deployment. Callers handle adopt action (varies by file type). Available in all deploy scripts via build-time inlining. |
| 2 | **Deploy tracker functions**: `deploy_tracker_init/record/summary` (bash) and `Initialize-DeployTracker/Record-DeployOutcome/Write-DeployTrackerSummary` (PS1) centralize outcome counting and aggregate summary writing for deploy loops. |
| 3 | **ARIA Live Regions audit step**: Added section 8 to `a11y-debugging/SKILL.md` covering `aria-live`, `role="alert"`, `role="status"` verification. |

### Changed

| # | Change |
|---|--------|
| 4 | **setup-user-claude refactored**: CLAUDE.md deploy and rules deploy loop now use `deploy_managed_file` and deploy tracker instead of inline diff/backup/write logic. Reduces code duplication and ensures consistent summary reporting. |
| 5 | **setup-user-mcp skills refactored**: `deploy_skill` / `Deploy-Skill` now delegates to `deploy_managed_file`. Deploy loops use tracker for granular outcome summaries (e.g., "1 added, 1 unchanged" instead of just "deployed"). |
| 6 | **build-deploy.sh skills refactored**: `deploy_embedded_skill` / `Deploy-EmbeddedSkill` in generated deploy scripts use `deploy_managed_file` and deploy tracker. |
| 7 | **Sentinel regex relaxed**: `build-deploy.sh` `extract_between` patterns for post-write validation now use `\s*` instead of fixed 4-space indent, accommodating refactored code structure. |

### Fixed

| # | Change |
|---|--------|
| 8 | **Adopt missing from summary**: Rules and skills adopt now emits `write_summary DETAIL` lines and includes adopted count in aggregate summary (was silently omitted). |
| 9 | **Case inconsistency fully fixed**: Diff review prompt hint now `[A/O/S/X]` (all uppercase). v0.48.1 partially fixed to `[A/O/s/x]` — this completes the fix. |
| 10 | **created/added mismatch**: Deploy tracker now accepts both `"created"` and `"added"` as outcomes, preventing silent count misses for newly created files. |
| 11 | **Tracker text ordering**: `deploy_tracker_summary` now called before the log line that uses `DEPLOY_TRACKER_TEXT`, fixing empty tracker text in rules summary output. |

**Verified on:** macOS (syntax validation, build 30/30, pre-commit 0 FAIL, dry-run smoke tests). Windows: not tested (PS1 syntax validated).

---

## v0.48.1 -- Fix adopt clobber, case inconsistency, add accordion skill (2026-03-11)

### Fixed

| # | Change |
|---|--------|
| 1 | **Sequential adopt clobber bug**: When a skill was adopted from `~/.claude/skills/` to `shared/`, the subsequent deploy to `~/.cursor/skills/` saw a reversed diff and a second adopt would overwrite `shared/` with the old content. Fix: after adopt, sync the adopted content to all other deploy targets so the next loop sees no diff. |
| 2 | **Prompt case inconsistency**: Diff review prompt showed `[A]dopt` but hint showed `[a/O/s/x]`. Now consistent: `[A/O/s/x]`. |

### Added

| # | Change |
|---|--------|
| 3 | **Accordion skill content**: Restored "Expanding accordions, tabs, and FAQs" section to `chrome-devtools/SKILL.md` (lost during a previous deploy overwrite). Documents the pattern for extracting content from JS-rendered collapsible elements. |

**Verified on:** macOS (syntax validation, build, functional test of adopt flow). Windows: not tested (PS1 syntax validated).

---

## v0.48.0 -- Build prerequisite validation framework (2026-03-10)

### Added

| # | Change |
|---|--------|
| 1 | **Two-layer build prerequisite framework**: Layer 1 (preventive) checks known prerequisites before source builds via `Check-BuildPrereqs`/`check_build_prereqs` in aitools-lib. Layer 2 (reactive) diagnoses build failures via `Diagnose-BuildFailure`/`diagnose_build_failure` by scanning output for known error signatures. Both use centralized data tables — adding a new prerequisite = one table entry. |
| 2 | **NASM auto-install in setup-rust.ps1**: Detects missing NASM (required by `aws-lc-sys` crypto crates) and installs via `winget install NASM.NASM`. Fixes `aitools install` failing at Step 18 (pup) with `NASM command not found! Build cannot continue.` after 2 min of wasted compilation. |
| 3 | **setup-datadog.ps1 prereq gate**: Calls `Check-BuildPrereqs "cargo"` before any cargo build. Missing prerequisites (MSVC, NASM, CMake) produce `ERROR` + `ACTION` summary lines and skip the build entirely. Both cargo failure blocks (upgrade + fresh install) now call `Diagnose-BuildFailure` for targeted remediation. |
| 4 | **setup-datadog.sh cargo fallback diagnosis**: Cargo install fallback path now checks prerequisites before build and diagnoses failures with known signatures. |
| 5 | **Pre-commit check step 14**: "Build prereq framework" audit verifies all setup scripts using `cargo install` reference the framework functions. |
| 6 | **Post-push check step 27**: "Build prerequisites installed" verifies NASM and CMake are present on the current machine when cargo is installed. |
| 7 | **Script standards update**: New "Build prerequisite validation" section in `.claude/rules/script-standards.md` and `.cursor/rules/script-standards.mdc`. Canonical patterns and "Adding a new build prerequisite" process in `reference/script-standards-detail.md`. |

**Verified on:** Windows (syntax validation, pre-commit step 14 pass, NASM install + setup-rust smoke test). macOS: not tested.

**Closes:** #19

---

## v0.47.1 -- Fix /dev/tty non-interactive detection on macOS (2026-03-09)

### Fixed

| # | Change |
|---|--------|
| 1 | **Non-interactive detection**: `[ -c /dev/tty ]` passes on macOS even without a controlling terminal (device exists but is "not configured", causing `set -e` abort). Replaced with actual write test: `(printf '' > /dev/tty) 2>/dev/null`. |

**Verified on:** macOS (non-interactive auto-overwrite, --force, dry-run all pass). Windows: not tested.

---

## v0.47.0 -- Diff review + adopt for managed file deployment (2026-03-09)

### Added

| # | Change |
|---|--------|
| 1 | **Diff review before overwrite**: When `aitools` deploys a managed text file (`~/.claude/CLAUDE.md`, rules, skills) and the deployed file differs from source, shows a unified diff and prompts: **Adopt** (merge local edits back to source), **Overwrite** (backup + deploy), **Skip** (keep local), or **Abort**. Non-interactive and `--force` mode auto-overwrite (preserves current behavior). |
| 2 | **Adopt to profile**: CLAUDE.md adopt strips the Machine-Specific footer and reverse-tokenizes `{{PLACEHOLDER}}` values back into the dotprofile template. Rules adopt copies the deployed file verbatim to the user repo. |
| 3 | **Adopt to shared/**: Skills adopt copies the deployed SKILL.md back to `shared/skills/` in the aitools repo, so local session edits survive future deploys. |
| 4 | **`--force` flag**: `aitools --force` / `aitools install --force` skips all diff-review prompts and overwrites unconditionally. Passed through as `AITOOLS_FORCE=1` to child scripts. |
| 5 | **`prompt_diff_review` / `Prompt-DiffReview` library functions**: New helpers in `aitools-lib.sh/.ps1` for interactive diff review with `/dev/tty` (bash) and `[Console]` (PS1) I/O to bypass deploy_configs redirection. |
| 6 | **Deploy script diff review**: Self-contained deploy scripts (MDM) now include `deploy_embedded_skill()` / `Deploy-EmbeddedSkill` helper functions with the same diff-review pattern. Uses temp files for bash 3.2 compatibility. |
| 7 | **DD_SITE env var**: Shell aliases now export `DD_SITE=us5.datadoghq.com` for Datadog CLI region selection. |

**Verified on:** macOS (syntax validation, build 30/30, dry-run smoke tests pass). Windows: not tested.

---

## v0.46.0 -- Add post-install auth check pattern, pup auth status (2026-03-06)

### Added

| # | Change |
|---|--------|
| 1 | **Post-install auth check standard**: New script-standards section requiring setup scripts to check auth status on every run (not just fresh install). Three patterns documented: command exit code, command output content, and config file presence. |
| 2 | **Pup auth documentation**: `reference/tool-registry.md` now has full Authentication section for Datadog CLI — commands, token storage locations, auth priority, agent mode. |
| 3 | **Tool onboarding checklist**: Auth check step added to both `.claude/rules/tool-lifecycle.md` and `.cursor/rules/tool-lifecycle.mdc` — tools requiring auth must implement the check and document auth commands. |

### Fixed

| # | Change |
|---|--------|
| 1 | **Pup auth check on every run**: `setup-datadog.sh/.ps1` now checks `pup auth status` output on every run, not just fresh installs. Shows WARN + ACTION in summary panel when not authenticated. |
| 2 | **Pup auth status exit code**: `pup auth status` always exits 0 regardless of auth state — scripts check output content (`Not authenticated` / `"authenticated": false`) instead of exit code. |

**Verified on:** Windows (syntax validation, build 30/30, smoke test confirms auth warning fires). macOS: not tested.

---

## v0.45.2 -- Fix write_summary OK ignoring WARNINGS counter (2026-03-06)

### Fixed

| # | Change |
|---|--------|
| 1 | **write_summary OK ignores warnings**: When a setup script called `log_warn` (incrementing `$WARNINGS`) but ended with `write_summary OK`, the summary panel showed `[ok]` (green) instead of `[!]` (yellow). Triggered on `aitools install` first run — Datadog old-tap migration logged `[warn]` but summary showed `[ok] datadog cli`. |
| 2 | **Library-level auto-promotion**: `write_summary` / `Write-Summary` in `aitools-lib.sh/.ps1` now auto-promotes `OK` → `WARN` when `$WARNINGS > 0`. Fixes all 106 call sites across 33 files — no call-site changes needed. |
| 3 | **Compliance guard**: New step 13 in `check-script-compliance.sh/.ps1` verifies the auto-promotion logic exists in both libs, preventing regression. |

**Verified on:** macOS (compliance check 13/13 PASS, deploy rebuild clean). Windows: not tested.

---

## v0.45.1 -- Fix git pull failure from build artifacts (line endings, file modes) (2026-03-06)

### Fixed

| # | Change |
|---|--------|
| 1 | **git pull blocked by stale build artifacts**: `aitools install` step [1/3] failed with "local changes would be overwritten by merge" when `deploy/*.ps1` had LF (should be CRLF per `.gitattributes`) or `scripts/*.sh` lost executable bit (Write tool creates 100644, `git update-index --chmod=+x` only fixes index). |
| 2 | **build-deploy.sh post-build fixup**: New step after PS1 validation — `chmod +x` all `.sh` files in `deploy/` and `scripts/`, CRLF conversion for all `deploy/*.ps1`. Prevents drift at source. |
| 3 | **Pre-pull checkout expanded**: `git checkout HEAD -- deploy/ scripts/` (was `deploy/` only) in both `aitools` and `aitools.ps1`. Defense-in-depth for any remaining drift. |

**Verified on:** macOS (build-deploy pass, previously dirty files now clean). Windows: not tested.

---

## v0.45.0 -- Fix Datadog CLI install, add long paths + install verification gate (2026-03-06)

### Fixed

| # | Change |
|---|--------|
| 1 | **Datadog CLI install broken**: Pup was rewritten from Go to Rust (circa v0.24+). `go install github.com/DataDog/pup@latest` no longer works. macOS: fixed Homebrew tap `datadog/pack` -> `datadog-labs/pack`, added old-tap migration. Windows: replaced `go install` with `cargo install --git`. |
| 2 | **Install error output silently dropped**: `setup-datadog.ps1` captured `$goOutput` but never logged it on failure. Now logs cargo output on error. |

### Added

| # | Change |
|---|--------|
| 1 | **Windows long path support** (Step 0 in `aitools-install.ps1`): Checks `LongPathsEnabled` registry key, emits ACTION if disabled. Sets `git config --global core.longpaths true` automatically. Required for cargo builds with deep dependency trees. |
| 2 | **Install command verification gate**: New rule in `tool-lifecycle.md/.mdc` requiring Chrome DevTools MCP verification of upstream install methods before writing/modifying any setup script. Applies to new onboarding, script modifications, and RCA. |

### Changed

| # | Change |
|---|--------|
| 1 | **tool-registry.md**: Datadog CLI install table updated -- Homebrew `datadog-labs/pack/pup` (macOS), `cargo install --git` (Windows). Added Rust rewrite note, verification date. |
| 2 | **tool-versions.json**: Updated datadog-pup notes to reflect Rust-based CLI and correct tap. |
| 3 | **Onboarding checklist**: New "Prerequisite" step requires upstream install verification via chrome-devtools before writing setup scripts. |

**Verified on:** Windows (smoke test: Pup 0.26.0 installed via cargo, long path check works). macOS: not tested (Homebrew tap change, old-tap migration).

---

## v0.44.0 -- Add Datadog CLI (pup) as managed tool (2026-03-06)

### Added

| # | Change |
|---|--------|
| 1 | **Datadog CLI (pup) managed tool**: New `setup-datadog.sh` (Homebrew tap `datadog/pack`) and `setup-datadog.ps1` (`go install`) setup scripts. Emits ACTION summary for `pup auth login` on fresh install. |
| 2 | **Version check completeness**: Added `python`, `uv`, `go`, `datadog-pup` to `check-post-push` TOOL_CMDS -- eliminates "SKIP: no version command defined" for these tools. |

### Changed

| # | Change |
|---|--------|
| 1 | **Installer step 18**: Datadog CLI runs after Go (step 17), deploy configurations renumbered to step 19. |
| 2 | **Build-deploy**: Generates `deploy/setup-datadog.sh/.ps1` (steps 25-26), user-mcp renumbered to 27-28. |
| 3 | **Tool name table**: Added `go`, `datadog cli`, `cursor cli` to `script-standards-detail.md`. |
| 4 | **Tool versions**: Updated `go` (1.26.1) and `datadog-pup` (0.26.0) macOS verified versions. |

### New files

| File | Purpose |
|------|---------|
| `scripts/setup-datadog.sh` | macOS Pup setup via Homebrew tap |
| `scripts/setup-datadog.ps1` | Windows Pup setup via go install |
| `deploy/setup-datadog.sh` | Self-contained deploy variant |
| `deploy/setup-datadog.ps1` | Self-contained deploy variant |

**Verified on:** macOS (smoke test: Pup 0.26.0 installed, build-deploy pass). Windows: not tested.

---

## v0.43.0 -- Add Go as managed tool, fix invocation table drift (2026-03-06)

### Added

| # | Change |
|---|--------|
| 1 | **Go managed tool**: New `setup-go.sh` (Homebrew) and `setup-go.ps1` (winget) setup scripts. Detects install provenance (homebrew, winget, pkg-installer, chocolatey, goenv, scoop, manual), cleans up non-preferred installs, ensures GOPATH/bin on PATH. |
| 2 | **Library functions**: `detect_go_provenance` / `Get-GoProvenance` (install method detection), `ensure_gopath_bin_on_path` / `Ensure-GopathBinOnPath` (PATH management) added to `aitools-lib.sh/.ps1`. |
| 3 | **Drift prevention checks**: `check-post-push` Steps 25 (CLI tools table sync) and 26 (deploy scripts list sync) verify `shared/claude-shared.md` and `CLAUDE.md` stay in sync with `tool-registry.md` and `build-deploy.sh`. |
| 4 | **`.scratch/` convention**: Project-local scratch directory (gitignored) replaces `/tmp/` for smoke test logs, scratch files, and subagent work product. Avoids permission prompts in Claude Code. |

### Changed

| # | Change |
|---|--------|
| 1 | **`check-post-push` always runs all steps**: Removed `--extensive`/`-Extensive` flag -- all 26 steps run by default. |
| 2 | **Invocation table drift fixed**: Added Go and Datadog CLI (`pup`) to Managed CLI Tools table in `shared/claude-shared.md` and dotprofile `CLAUDE.md`. |
| 3 | **Deploy scripts list fixed**: Added `-modal` and `-go` to `CLAUDE.md` deploy scripts reference. |
| 4 | **Go added to tool registry**: Full `reference/tool-registry.md` section with install, update, non-preferred methods, lifecycle. Entry added to `tool-versions.json`. |
| 5 | **USO/UCI rules updated**: Scratch files, commit messages, and subagent work product now specify `.scratch/` instead of `/tmp/` or generic "temp file". |

### New files

| File | Purpose |
|------|---------|
| `scripts/setup-go.sh` | macOS Go setup via Homebrew |
| `scripts/setup-go.ps1` | Windows Go setup via winget |
| `deploy/setup-go.sh` | Self-contained deploy variant |
| `deploy/setup-go.ps1` | Self-contained deploy variant |

**Verified on:** macOS (smoke test: Go upgraded 1.26.0 -> 1.26.1, post-push steps 25-26 PASS). Windows: not tested.

---

## v0.42.1 -- Python cleanup and uv tool repair library functions (2026-03-06)

### Added

| # | Change |
|---|--------|
| 1 | **`Repair-UvToolEnv` (PS1) / `repair_uv_tool_env` (bash)**: New shared library function that detects broken uv tool environments ("missing a valid environment") and automatically repairs them by finding a working Python via `uv python find` (fallback: system python) and reinstalling with `--force --python`. |
| 2 | **`Remove-OrphanedPythonDirs` (PS1, Windows only)**: New shared library function that scans `%LOCALAPPDATA%\Programs\Python\` for directories where `python.exe` is gone (legacy uninstall), removes them, and cleans stale User PATH entries. |

### Changed

| # | Change |
|---|--------|
| 1 | **`setup-modal.ps1/.sh`**: Replaced inline broken-environment repair with `Repair-UvToolEnv` / `repair_uv_tool_env` call. |
| 2 | **`setup-python.ps1`**: Added `Remove-OrphanedPythonDirs` call after legacy Python detection to clean up stale directories and PATH entries. |

(tested: Windows)

---

## v0.42.0 -- Extract Refresh-Path and winget output filter into shared library (2026-03-06)

### Changed

| # | Change |
|---|--------|
| 1 | **`Refresh-Path` extracted to `aitools-lib.ps1`**: Removed 9 identical inline definitions across setup scripts. Function now provided by the shared library (auto-inlined into deploy scripts by build). |
| 2 | **`Log-WingetOutput` extracted to `aitools-lib.ps1`**: Replaced 9 identical 4-line winget output filter blocks across 6 scripts with a single shared function call. |

(tested: Windows)

---

## v0.41.1 -- Fix logging noise across setup scripts (2026-03-06)

### Fixed

| # | Change |
|---|--------|
| 1 | **Python summary reports WARN when legacy install present** (`setup-python.ps1`): Summary line now checks accumulated warnings before choosing OK vs WARN. Previously showed green `[ok]` even when legacy `Python.Python.3.x` was detected. |
| 2 | **Suppress npm/cargo cleanup stdout** (`setup-typst.ps1`, `setup-typst.sh`): `npm uninstall -g typst` and `cargo uninstall typst-cli` stdout now piped to null. Previously leaked unstructured "up to date in Xms" lines to console. |
| 3 | **Filter winget download progress bar** (all `setup-*.ps1` with winget): Added `KB/MB/GB` regex to winget output filter. Prevents mojibaked Unicode block characters from appearing in structured log lines during package downloads. |
| 4 | **Filter rustup empty lines** (`setup-rust.ps1`, `setup-rust.sh`): Empty lines from `rustup update` output now skipped instead of logged as blank `[info]` entries. |

(tested: Windows)

---

## v0.41.0 -- Migrate Windows Python to pymanager (2026-03-06)

### Changed

| # | Change |
|---|--------|
| 1 | **Windows Python install via pymanager** (`setup-python.ps1`): Replaced version-specific `winget install Python.Python.3.13` with Python Install Manager (pymanager, PEP 773). Uses version-agnostic `winget install Python.PythonInstallManager` + `py install 3.14` for runtime management. Detects legacy `Python.Python.3.x` installs and warns with uninstall instructions. |
| 2 | **pip invocation on Windows** (`setup-modal.ps1`, `shared/claude-shared.md`, dotprofile): Standalone `pip` deprecated per PEP 773. Added `python -m pip` fallback in Modal CLI installer. Updated managed CLI table: `pip` (Windows) -> `python -m pip` (Windows). |

### Docs

| # | Change |
|---|--------|
| 1 | `reference/tool-registry.md`: Rewrote Python section for pymanager -- new install/update commands, added winget `Python.Python.3.x` and old py.exe launcher to non-preferred methods, updated invocation to include `py` for runtime management. |
| 2 | `reference/tool-versions.json`: Updated python notes field to reflect pymanager. |
| 3 | `scripts/setup-python.sh`: Added comment noting Windows uses pymanager. |

(tested: Windows)

---

## v0.40.0 -- JSON normalization, false-positive fix, modal migration, build speed (2026-03-06)

### Added

| # | Change |
|---|--------|
| 1 | **JSON normalization library** (`aitools-lib.sh`, `aitools-lib.ps1`): `SORT_KEYS_JS`/`normalize_json` (bash) and `Normalize-JsonForComparison`/`ConvertTo-CanonicalObject` (PS1). Recursively sorts keys before serializing, ensuring identical objects produce identical JSON regardless of hashtable key ordering or JS property insertion order. |
| 2 | **setup-user-mcp three-outcomes** (`.sh` + `.ps1`): Deny rules merge now detects unchanged state and skips the write, matching the three-outcomes pattern (unchanged/updated/failed) required by config-file-safety rules. |

### Fixed

| # | Change |
|---|--------|
| 1 | **False-positive change detection** (`setup-user-cursor`, `setup-cursor-ide-mcp`, `setup-user-hooks`, `setup-user-mcp` -- all .sh + .ps1): All JSON comparison sites now use normalized (sorted-key) serialization. Eliminates false "updated" reports caused by non-deterministic hashtable key ordering (PS1) and insertion-order differences (JS). Cursor IDE MCP no longer emits spurious "Restart Cursor IDE" action on every run. |
| 2 | **Modal CLI pip-to-uv migration** (`setup-modal.sh`, `setup-modal.ps1`): When `uv tool upgrade modal` fails with "is not installed" (pip-installed modal), falls back to `uv tool install modal` instead of reporting an error. |
| 3 | **Build speed** (`build-deploy.sh`): Replaced while-read + echo + grep loops with single perl invocations for lib inlining. Reduces subprocess spawns from ~15,600 to 26 on Windows. |

### Docs

| # | Change |
|---|--------|
| 1 | `reference/script-standards-detail.md`: Added JSON normalization row to library contents table. Updated canonical JSON config pattern to use `sortKeys()`. |
| 2 | `reference/claude-code-maintenance.md`: Updated to CC 2.1.70, added release notes section. |

---

## v0.39.1 -- Fix multi-line MERGE_RESULT case dispatch (2026-03-05)

### Fixed

| # | Change |
|---|--------|
| 1 | **setup-cursor-ide-mcp.sh, setup-user-cursor.sh**: CHANGED: lines appended to node output made `$MERGE_RESULT` multi-line, causing `case "$MERGE_RESULT"` to fall through to the catch-all error branch. Now extracts `MERGE_STATUS=$(head -1)` before the `case`, matching the pattern already used in `setup-user-hooks.sh`. |

---

## v0.39.0 -- Config change-detail library helpers + script dedup (2026-03-05)

### Added

| # | Change |
|---|--------|
| 1 | **Library helpers** (`aitools-lib.sh`, `aitools-lib.ps1`): `backup_file`/`Backup-File`, `backup_dir`/`Backup-Dir`, `ConvertPSObjectToHashtable`, `emit_merge_details`/`Emit-MergeDetails` moved from inline duplicates to shared library. All 26 deploy scripts get them via build-time inlining. |
| 2 | **Key-level CHANGED: tracking** (`setup-cursor-ide-mcp`, `setup-user-cursor` .sh + .ps1): JSON config merges now snapshot managed keys before write, detect per-key changes, and emit `CHANGED:` lines that become DETAIL summary entries. Fixes the triggering issue where `--isolated` → `--autoConnect` was silently corrected with no detail logged. |

### Fixed

| # | Change |
|---|--------|
| 1 | **Removed 15 inline duplicates** across 7 setup scripts: `backup_file` (4× bash), `Backup-File` (4× PS1), `ConvertPSObjectToHashtable` (4× PS1), `backup_dir` (1× bash), `Backup-Dir` (1× PS1). All now use the library version. |
| 2 | **setup-user-hooks refactored** (.sh + .ps1): inline CHANGED: parsing replaced with `emit_merge_details`/`Emit-MergeDetails` library calls. |

### Docs

| # | Change |
|---|--------|
| 1 | `reference/script-standards-detail.md`: Contents table updated with 4 new library entries. |
| 2 | `.claude/rules/script-standards.md`, `.cursor/rules/script-standards.mdc`: Block order lib descriptions updated to list all provided helpers. |

### Untested (Windows)

PS1 scripts validated via `pwsh Parser::ParseFile` on macOS. Functional testing on Windows pending.

---

## v0.38.0 -- Plan execution rules, DETAIL summary, effortLevel, config reporting (2026-03-05)

### Added

| # | Change |
|---|--------|
| 1 | **Plan execution rule** (`.claude/rules/plan-execution.md`, `.cursor/rules/plan-execution.mdc`, `reference/plan-execution-detail.md`): New project rule requiring sub-agent execution pattern for plans modifying 3+ code files or any shared library. Includes error-handling audit checklist, sub-agent prompt template, and verification protocol. Addresses root cause I17 (rule fade during long sessions). |
| 2 | **DETAIL summary category** (`aitools-lib.sh`, `aitools-lib.ps1`): `write_summary DETAIL "tool" "message"` renders indented under its parent entry, inheriting the parent's color. Summary renderer rewritten as single-pass with pre-sorted output (OK+details, WARN+details, ERROR+details, ACTIONs). |
| 3 | **effortLevel preference** (`build-deploy.sh`, `setup-user-hooks` .sh + .ps1): New `claudePrefs.effortLevel` in `profile.json` (low/medium/high). Deployed to `~/.claude/settings.json` via preferences merge. Validated against allowed values; displayed in dry-run and success logs. |
| 4 | **Config update reporting** (`setup-user-hooks`, `setup-user-claude`, `setup-user-cursor`, `setup-user-mcp`, `setup-cursor-ide-mcp` .sh + .ps1): Three-outcome pattern (unchanged/updated/created) with DETAIL summary entries for individual changes. Hook deployment shows per-hook diffs in log. Preferences merge tracks old→new values and emits `CHANGED:` lines. |
| 5 | **New compliance checks** (`check-script-compliance` .sh + .ps1): Step 11 scans PS1 for `-ErrorAction SilentlyContinue` without result check. Step 12 validates `write_summary` categories against valid set. |
| 6 | **Post-push DETAIL verification** (`check-post-push` .sh + .ps1): Step 24 (extensive only) verifies DETAIL category in both lib files and usage in scripts. |

### Fixed

| # | Change |
|---|--------|
| 1 | **Compliance warnings cleared**: Raw `echo` in `setup-user-claude.sh` backup pruning → `printf`. Unsafe grep pipelines in `setup-user-mcp.sh` and `aitools-install.sh` → `|| true`. Bare `Remove-Item -ErrorAction SilentlyContinue` in `aitools-install.ps1` → `Test-Path` guard. |
| 2 | **Summary preserve/cleanup** (`aitools-lib.sh`, `aitools-lib.ps1`): `AITOOLS_PRESERVE_SUMMARY` support with proper error handling on copy. |

### Notes

- Plan v3 implemented using the sub-agent execution pattern it codifies (batches 0, 3, 4, 5a-e, 6a+6c).
- Batch 6b (check-log-compliance script pair) deferred as follow-up.
- Verified: `check-script-compliance.sh` 12 PASS, 0 WARN, 0 FAIL.
- Verified: `build-deploy.sh` succeeds (26 deploy scripts). All bash syntax checks pass.
- Not tested (Windows): PS1 changes syntactically validated via `pwsh -NoProfile` but not end-to-end tested.

---

## v0.37.1 -- Fix summary panel: missing ERROR entries in config scripts (2026-03-05)

### Fixed

| # | Change |
|---|--------|
| 1 | **Guard "claude rules" OK** (`setup-user-claude` .sh + .ps1): `write_summary OK "claude rules"` was unconditional after rules deployment. Now guarded with `$ERRORS -eq 0` check; writes `ERROR` on validation failure. |
| 2 | **Add ERROR for "claude.md" validation** (`setup-user-claude` .sh + .ps1, `build-deploy.sh`): Post-write validation failures incremented ERRORS but never wrote `write_summary ERROR "claude.md"` -- tool vanished from summary. Added `elif` branch. Also fixed deploy template in `build-deploy.sh` which was missing `write_summary` for "claude.md" entirely. |
| 3 | **Add ERROR for "cursor rules"** (`setup-user-cursor` .sh + .ps1): Corrupt/clobber error branches called `log_error` but no `write_summary ERROR` -- tool vanished. Added `write_summary ERROR "cursor rules"` in all error branches. |
| 4 | **Add ERROR for "cursor ide mcp"** (`setup-cursor-ide-mcp` .sh + .ps1): Corrupt/clobber error branches and disable failures called `log_error` but no `write_summary ERROR` -- tool vanished. Added `write_summary ERROR "cursor ide mcp"` in all error branches. |
| 5 | **Add ERROR for "claude mcp"** (`setup-user-mcp` .sh + .ps1): `add_mcp_server` failure and deny merge error branches called `log_error` but no `write_summary ERROR` -- tool vanished. Added `write_summary ERROR "claude mcp"` in all error branches. |
| 6 | **Add ERROR for "claude hooks"** (`setup-user-hooks` .sh + .ps1): Corrupt/clobber error branches called `log_error` but no `write_summary ERROR` -- tool vanished. Added `write_summary ERROR "claude hooks"` in all error branches. |
| 7 | **Skills snapshot pattern** (`setup-user-mcp` .sh + .ps1, `build-deploy.sh`): Skills `write_summary OK` used cumulative `$ERRORS` -- an MCP add failure would hide skills OK even though skills deployed fine. Now uses `ERRORS_BEFORE_*_SKILLS` snapshot to isolate skills errors from earlier MCP errors. Also writes `ERROR` on skills deploy failure. |

### Notes

- All 7 bugs followed the same pattern: error paths called `log_error` (which increments ERRORS) but never called `write_summary ERROR`, so the tool vanished from the end-of-run summary panel on failure instead of showing red.
- Verified: `check-script-compliance.sh` shows no regressions (2 pre-existing WARNs, fixed in v0.38.0).
- Verified: `build-deploy.sh` builds successfully; all PS1 scripts pass pwsh syntax validation.
- Not tested (Windows): PS1 changes are syntactically validated via `pwsh -NoProfile` but not end-to-end tested.

---

## v0.37.0 -- Fix summary panel: dedup + correct severity reporting (2026-03-04)

### Fixed

| # | Change |
|---|--------|
| 1 | **Summary panel dedup** (`scripts/aitools-lib.sh`, `scripts/aitools-lib.ps1`): `show_summary()`/`Show-Summary` now deduplicates by tool name before rendering -- highest severity wins (ERROR > WARN > OK). Previously, a tool could show both green OK and red ERROR when a script wrote both. ACTION entries (empty tool name) are never deduplicated. Bash uses perl for dedup; PS1 uses hashtable. |
| 2 | **Error-then-unconditional-OK in 7 tool installers** (`setup-gh-cli`, `setup-rust`, `setup-uv`, `setup-pandoc`, `setup-typst`, `setup-vercelcli`, `setup-python` .sh + .ps1): Upgrade-failure paths called `write_summary ERROR` then fell through to `write_summary OK`. Wrapped final OK in `else` branch of error check (bash) or guarded with `$errors -eq 0` (PS1). |
| 3 | **Warn-then-unconditional-OK in user config scripts** (`setup-user-claude`, `setup-user-hooks`, `setup-user-mcp` .sh + .ps1): `write_summary OK` ran unconditionally after warn/error paths. Guarded with error/warning counter checks. |
| 4 | **Deploy template sync** (`scripts/build-deploy.sh`): Skills deployment `write_summary OK` in hardcoded template blocks (not extracted from source) synced with the same `$ERRORS`/`$errors` guard applied to source scripts. |

### Notes

- Renderer dedup is a safety net -- source scripts now emit correct severity, but the renderer protects against future regressions.
- Verified: `check-script-compliance.sh` shows no regressions (2 pre-existing WARNs, fixed in v0.38.0).
- Tested (macOS): dedup verified with mock summary file containing duplicate entries at all severity levels.
- Not tested (Windows): PS1 changes are syntactically validated via `pwsh -NoProfile` but not end-to-end tested.

---

## v0.36.2 -- Fix Modal install + smart ACTION detection (2026-03-04)

### Fixed

| # | Change |
|---|--------|
| 1 | **Modal CLI install broken on Homebrew Python** (`scripts/setup-modal.sh/.ps1`): `uv pip install --system` blocked by PEP 668 ("externally managed environment") after switching from pyenv to Homebrew Python 3.14. Switched to `uv tool install modal` which manages its own venv. Falls back to `pip install --user modal` when uv is unavailable. |
| 2 | **Unconditional "modal setup" ACTION** (`scripts/setup-modal.sh/.ps1`): Nagged every run even when already authenticated. Now checks for `~/.modal.toml` before suggesting auth. |
| 3 | **Unconditional "vercel login" ACTION** (`scripts/setup-vercelcli.sh/.ps1`): Nagged every run even when already authenticated. Now checks via `vercel whoami` before suggesting auth. |
| 4 | **Unconditional "Restart Cursor" ACTION** (`scripts/setup-cursor-ide-mcp.sh/.ps1`): Nagged every run even when config was unchanged. Now detects unchanged content and skips the restart suggestion. |
| 5 | **tool-registry.md**: Updated Modal CLI install method from `pip install modal` to `uv tool install modal`. |

### Notes

- Terminal title flickers with "pwsh" during `aitools install` on macOS -- this is `build-deploy.sh` validating 13 PS1 files individually via `pwsh`. Expected behavior, not a bug (could batch later).

---

## v0.36.1 -- Fix Python detection + write_summary set -e bug (2026-03-04)

### Fixed

| # | Change |
|---|--------|
| 1 | **setup-python.sh false positive warning** (`scripts/setup-python.sh`): Replaced `command -v python3` detection with direct Homebrew binary checks at `/opt/homebrew/bin/python3` and `/usr/local/bin/python3`. Prevents pyenv shims (or other PATH-shadowing tools) from triggering "installed via non-preferred method" warnings and unnecessary reinstall attempts. |
| 2 | **write_summary set -e abort** (`scripts/aitools-lib.sh`): `[ -n "" ] && printf ...` returns exit code 1 when `AITOOLS_SUMMARY_FILE` is unset; under `set -euo pipefail` this silently aborts the calling script. Changed to `if/then`. Affected all deploy scripts run standalone (outside `aitools install`). |

---

## v0.36.0 -- Logging standards overhaul + compliance check (2026-03-04)

### Added

| # | Change |
|---|--------|
| 1 | **Log line format standard**: Every log line now follows `[timestamp] [script] [level] message` with valid levels: `info`, `ok`, `warn`, `error`. Console output uses ANSI colors (red for errors, yellow for warnings). Log file output is plain text only. |
| 2 | **Warning counter** (`scripts/aitools-lib.sh/.ps1`): `log_warn`/`LogWarn` now increments `WARNINGS`/`$script:warnings`. Exit footers check both ERRORS and WARNINGS -- scripts with warnings report "COMPLETED with N warning(s)" instead of "COMPLETED successfully". |
| 3 | **Script compliance checker** (`scripts/check-script-compliance.sh/.ps1`): New 10-step automated audit -- log format, exit footers, write_summary coverage, counter tracking, raw echo/Write-Host, grep pipefail safety, OS guards, logging init, cross-platform pairing. Integrated as step 23 in `check-post-push` (extensive mode). |

### Fixed

| # | Change |
|---|--------|
| 1 | **setup-modal.sh grep pipefail crash** (`scripts/setup-modal.sh`): `grep -o '\[notice\]...' \| head -1` returns exit 1 when no match; `set -euo pipefail` kills the script before `write_summary` runs, causing Modal to disappear from the summary panel. Added `\|\| true`. Fixes [#12](https://github.com/nobul-jose/aitools/issues/12). |
| 2 | **setup-modal missing write_summary on Python check** (`scripts/setup-modal.sh/.ps1`): Early `exit 1` when Python < 3.10 had no `write_summary`, so Modal vanished from the summary panel on version failure. |
| 3 | **Exit footer reports success despite warnings** (`scripts/aitools-lib.sh/.ps1`, all setup scripts): No WARNINGS counter existed; `log_warn` didn't affect exit status. Fixes [#13](https://github.com/nobul-jose/aitools/issues/13). |
| 4 | **`grep -P` fails on macOS** (`scripts/check-post-push.sh`, `scripts/check-pre-commit.sh`): macOS BSD `grep` lacks `-P`. Replaced with `grep -rl $'\r'` (CRLF detection) and `perl -0777 -ne` (Perl regex matching). Added cross-platform grep portability rule to script standards. |

### Changed

| # | Change |
|---|--------|
| 1 | **All setup script exit footers** (28 files: 14 `.sh` + 14 `.ps1`): Updated to check both ERRORS and WARNINGS counters with level-tagged log messages. |
| 2 | **Entry point logging overrides** (`scripts/aitools`, `scripts/aitools.ps1`, `scripts/aitools-install.sh/.ps1`): Updated to `[level]` format and WARNINGS tracking. |
| 3 | **Build script logging** (`scripts/build-deploy.sh`): `blog`/`blog_ok`/`blog_error` now include `[level]` tag. |
| 4 | **Module-level counter initialization** (`scripts/aitools-lib.sh`): `ERRORS=0` and `WARNINGS=0` set at module level (safe for scripts that source without calling `logging_init`, e.g., via `check-lib.sh`). |
| 5 | **Rules and documentation** (`.claude/rules/script-standards.md`, `.cursor/rules/script-standards.mdc`, `reference/script-standards-detail.md`): Added log line format spec, warning counter requirement, console color spec, standalone build logging exception, cross-platform grep portability rule. |

**Verified**: macOS

---

## v0.35.0 -- Shared helper library + git pull resilience (2026-03-03)

### Added

| # | Change |
|---|--------|
| 1 | **Shared helper library** (`scripts/aitools-lib.sh`, `scripts/aitools-lib.ps1`): New single source of truth for common helpers -- platform detection, log directory, `display_path`, `read_config_key`/`ReadConfigKey`, `logging_init`/`Initialize-Logging`, `log`/`log_ok`/`log_error`/`log_warn` + PS1 equivalents, `write_summary`/`Write-Summary`, `show_summary`/`Show-Summary`. Previously copy-pasted across 14+ setup scripts (~50 lines each in .sh, ~40 in .ps1). |
| 2 | **PS1 summary panel parity** (`scripts/aitools.ps1`): Added `Show-Summary` call and summary file init. PS1 entry point was missing end-of-run summary panel entirely -- now matches bash behavior. |

### Fixed

| # | Change |
|---|--------|
| 1 | **git pull line-ending failure** (`scripts/aitools`, `scripts/aitools.ps1`): `git checkout -- deploy/` resets from index (which may have line-ending diffs staged), not HEAD. Changed to `git checkout HEAD -- deploy/` on both quiet-pull and gitpull-strict paths. Fixes [#11](https://github.com/nobul-jose/aitools/issues/11). |
| 2 | **git pull failure visibility** (`scripts/aitools`, `scripts/aitools.ps1`): Pull failures now emit `write_summary WARN "source" "stale local checkout (git pull failed)"` so they appear in the end-of-run summary panel instead of being silently logged. |

### Changed

| # | Change |
|---|--------|
| 1 | **All setup scripts consolidated** (26 files: 13 `.sh` + 13 `.ps1`): Replaced ~15 lines of inline logging boilerplate with 2-line lib source + `logging_init`/`Initialize-Logging`. |
| 2 | **Entry points source lib** (`scripts/aitools`, `scripts/aitools.ps1`, `scripts/aitools-install.sh/.ps1`): Source shared lib then override logging for specialized behavior (file-only, JSONL). Bootstrap helpers (`read_config_key`, `display_path`) remain inline in `scripts/aitools` (needed before repo path is known). |
| 3 | **Check-lib sources base lib** (`scripts/check-lib.sh`, `scripts/check-lib.ps1`): Removed duplicated `read_config_key`/`ReadConfigKey`, platform detection, and log directory computation -- now inherited from `aitools-lib`. |
| 4 | **Build pipeline inlines lib** (`scripts/build-deploy.sh`): Added `inline_lib_bash()`/`inline_lib_ps1()` filters. Deploy scripts remain self-contained -- lib content is inlined at build time. |
| 5 | **Documentation updates** (`CLAUDE.md`, `.claude/rules/script-standards.md`, `.cursor/rules/script-standards.mdc`, `reference/script-standards-detail.md`): Updated project structure tree, block order, logging helpers reference, and added shared library section with contents table, usage examples, and override documentation. |

**Verified**: macOS

---

## v0.34.3 -- Move Cloud MCP status into setup-user-mcp (2026-03-03)

### Fixed

| # | Change |
|---|--------|
| 1 | **Cloud MCP display location** (`setup-user-mcp.sh/.ps1`): Moved cloud MCP status display from `aitools-install` orchestrator into `setup-user-mcp` itself, so it appears with proper `[setup-user-mcp]` tag right before `COMPLETED successfully`. Previously displayed after the summary panel in the orchestrator with manual tag formatting. |

### Changed

| # | Change |
|---|--------|
| 1 | **Post-push step 22b** (`check-post-push.sh/.ps1`, `post-push-checklist.md`): Now checks `setup-user-mcp` source scripts for `show_cloud_mcp_status`/`Show-CloudMcpStatus` in exit section instead of checking `aitools-install` for `show_cloud_mcp`/`Show-CloudMcp`. |

**Verified**: Windows

---

## v0.34.2 -- Fix winget logging noise + Cloud MCP in install + post-push audit (2026-03-03)

### Fixed

| # | Change |
|---|--------|
| 1 | **Winget progress noise** (`setup-uv.ps1`, `setup-python.ps1`, `setup-typst.ps1`, `setup-gh-cli.ps1`, `setup-pandoc.ps1`, `setup-rust.ps1`): Filter winget progress bar characters (`-`, `\`, `|`, `/`) and blank lines from structured log output. 9 locations across 6 scripts. |
| 2 | **Cloud MCP in install path** (`aitools-install.sh/.ps1`): Cloud MCP server status now displays inside the installer output with `[setup-user-mcp]` tag, right before `COMPLETED successfully` -- matching the structured logging style of the no-args/gitpull deploy sequence. Previously missing from install entirely; v0.34.2 initial fix placed it after `All up to date` without tagging. |

### Added

| # | Change |
|---|--------|
| 1 | **Post-push step 22: Logging hygiene audit** (`check-post-push.sh/.ps1`): Extensive-tier check with two sub-steps -- 22a verifies all setup-*.ps1 filter winget progress chars, 22b verifies both installer scripts call show_cloud_mcp before COMPLETED. |

**Verified**: Windows

---

## v0.34.1 -- Move Cloud MCP status into deploy sequence (2026-03-03)

### Changed

| # | Change |
|---|--------|
| 1 | **Cloud MCP status display** (`scripts/aitools`, `scripts/aitools.ps1`): Moved from end-of-run (after summary panel) into `deploy_configs()`/`Deploy-Configs()`, displayed immediately after `setup-user-mcp` runs. Uses structured logging with `[timestamp] [setup-user-mcp]` prefix to match surrounding deploy output. Standalone `aitools mcp` display unchanged. |

**Verified**: Windows

---

## v0.34.0 -- Onboard Python, pip, and uv as managed tools (2026-03-03)

### Added

| # | Change |
|---|--------|
| 1 | **Python setup scripts** (`setup-python.sh/.ps1`): New managed tool. macOS: `brew install python`. Windows: `winget install Python.Python.3.13` with automatic Microsoft Store (MSIX) Python removal via `Get-AppxPackage`. Winget ID stored in `$pythonWingetId` variable for easy version bumps. pip verified as bundled. |
| 2 | **uv setup scripts** (`setup-uv.sh/.ps1`): New managed tool. macOS: `brew install uv`. Windows: `winget install --id=astral-sh.uv`. Fast Python package installer (50-100x faster than pip). |
| 3 | **uv-first package install pattern**: Documented in `reference/script-standards-detail.md` with bash and PowerShell examples. All Python package installs now check uv > pip3 > pip. |

### Changed

| # | Change |
|---|--------|
| 1 | **Modal CLI uv-first** (`setup-modal.sh/.ps1`): Package installs now use uv when available, falling back to pip. `pip check` only runs when pip is the backend. Header comments updated to reflect uv-first. |
| 2 | **Installer ordering** (`aitools-install.sh/.ps1`): Python (Step 14) and uv (Step 15) added before Modal (renumbered Step 16). Deploy configs renumbered to Step 17. |
| 3 | **Build pipeline** (`build-deploy.sh`): Copy-as-is blocks added for `setup-python` and `setup-uv` (blocks 17-20). Modal renumbered to 21-22, MCP to 23-24. |
| 4 | **Tool registry** (`reference/tool-registry.md`): Python and uv entries added with install commands, lifecycle, and non-preferred method cleanup targets. Modal dependencies updated to include uv. |
| 5 | **Managed CLI Tools table**: Python, pip, and uv added to `shared/claude-shared.md`, user dotprofile `CLAUDE.md`, and project `CLAUDE.md` MDM deploy line. |

### Fixed

| # | Change |
|---|--------|
| 1 | **Python MSIX alias stub** (`setup-python.ps1`): After removing Microsoft Store Python, `Get-Command python` still found the stale WindowsApps alias stub. Script now tests `python --version` to distinguish real Python from stale aliases, and falls through to fresh install when needed. |
| 2 | **uv `--system` flag** (`setup-modal.sh/.ps1`): `uv pip install` requires `--system` to install into the system Python (not a virtualenv). Added `INSTALL_FLAGS`/`$installFlags` variable to the uv-first pattern. Updated `reference/script-standards-detail.md` examples. |
| 3 | **Modal PATH refresh** (`setup-modal.sh/.ps1`): Added `Refresh-Path`/`hash -r` at script start to pick up Python and uv installed by prior steps in the same installer run. |
| 4 | **Python/uv idempotent PATH refresh** (`setup-python.ps1`, `setup-uv.ps1`): Added `Refresh-Path` before install/update check so child pwsh processes find tools installed by prior runs. Without this, `Get-Command` found stale WindowsApps stubs instead of the real Python. |
| 5 | **winget "already installed" false failure** (`setup-python.ps1`, `setup-uv.ps1`): `winget install` exits with -1978335189 when the package is already installed with no upgrade available. Scripts now detect "already installed" + "No available upgrade" output and treat it as success instead of error. |

**Verified**: Windows (tested: setup-python, setup-uv, setup-modal end-to-end, plus idempotent re-runs). macOS: pending.

---

## v0.33.0 -- Installer improvements: pip health, MCP idempotency, cursor IDE rename, hooks skip (2026-03-03)

### Changed

| # | Change |
|---|--------|
| 1 | **Rename `setup-cursor-mcp` to `setup-cursor-ide-mcp`**: Disambiguates Cursor IDE MCP setup from Claude Code MCP setup. Updated across 17 files (scripts, docs, references). Summary tool name now `cursor ide mcp`. "Next steps" log replaced with `write_summary ACTION` for end-of-run panel visibility. |
| 2 | **Hooks idempotency** (`setup-user-hooks`): Hook files and `settings.json` now compared before writing. Skips copy/write when content is unchanged. Summary shows "deployed" or "unchanged" accordingly. |
| 3 | **Chrome-devtools MCP idempotency** (`setup-user-mcp.ps1`): Fixed Windows config match to include `cmd /c` prefix. Was: remove+re-add every run. Now: "already configured, skipping" on subsequent runs. |
| 4 | **Modal pip health** (`setup-modal`): Pip upgrade notice (`[notice] A new release of pip is available`) now surfaced as WARN in summary panel. Post-install `pip check` detects and warns about dependency conflicts (e.g., protobuf version mismatch). |

**Verified**: Windows

---

## v0.32.1 -- Fix typst + modal installer false failures (2026-03-03)

### Fixed

| # | Change |
|---|--------|
| 1 | **Typst winget "already up to date" handling** (`setup-typst.ps1`): winget returns non-zero exit code (`-1978335189` / `APPINSTALLER_CLI_UPDATE_NOT_APPLICABLE`) when no upgrade is available. Script now checks output for "No available upgrade" before checking exit code, matching the pattern already used by `setup-gh-cli.ps1`. Was: `[ERR] typst winget upgrade failed`. |
| 2 | **Modal CLI PATH resolution** (`setup-modal.ps1`): Windows Store Python's `pip install --user` places the `modal` binary in a Scripts directory not on PATH. Script now refreshes PATH from registry after pip install, and if `modal` still not found, discovers the Python user Scripts directory via `sysconfig` and adds it to both session and persistent user PATH. Was: `[ERR] modal cli installed but not on PATH`. |

**Verified**: Windows

---

## v0.32.0 -- 3-field summary format + external command standards (2026-03-03)

### Changed

| # | Change |
|---|--------|
| 1 | **3-field summary format**: All `write_summary` calls converted from 2-arg (`CAT\|msg`) to 3-arg (`CAT\|tool_name\|detail`). Renderer updated with left-aligned columns. Canonical tool name table in `reference/script-standards-detail.md`. |
| 2 | **Tool name standardization**: Inconsistent names (`vercel CLI`, `modal CLI`, `cursor config`, `hooks`, `MCP servers`) normalized to lowercase canonical names (`vercel cli`, `modal cli`, `cursor rules`, `claude hooks`, `claude mcp`). |
| 3 | **Missing summary entries added**: `claude rules` (setup-user-claude), `claude skills` + `cursor skills` (setup-user-mcp), `cursor mcp` (setup-cursor-ide-mcp) now appear in the end-of-run panel. |
| 4 | **External command error handling standards**: New section in script-standards rule and detail reference. Four standards: capture output, check exit codes, distinguish "up to date" from failure, PATH = error not warning. |
| 5 | **`reference/script-standards-detail.md` rewrite**: Full reference with severity categories, decision guide, summary coverage rule, ACTION item format, anti-pattern examples, and external command patterns. |
| 6 | **Build-deploy skills write_summary**: `build-deploy.sh` updated to emit `write_summary` calls in embedded skills sections, so deploy/ scripts include skills in the summary panel. |

**Verified**: Windows
**Closes**: [#8](https://github.com/nobul-jose/aitools/issues/8) (remaining steps), [#9](https://github.com/nobul-jose/aitools/issues/9) (build-deploy standardization landed in prior batch; summary format was last dependency)

---

## v0.31.0 -- End-of-run summary panel + Modal CLI setup scripts (2026-03-02)

### New

| # | Change |
|---|--------|
| 1 | **End-of-run summary panel**: Every aitools run (`install`, no-args, `gitpull`) now ends with a structured panel showing `[ok]` (green), `[!]` (yellow warnings), and `ACTION REQUIRED` (yellow) items. Motivating case: `modal setup` auth step was buried mid-install and invisible by run end. |
| 2 | **`show_summary`**: Three-pass display function (OK → WARN → ACTION) in `scripts/aitools` and `scripts/aitools-install.sh/.ps1`. Reads `AITOOLS_SUMMARY_FILE` temp file; silent no-op if unset (standalone script runs). |
| 3 | **`write_summary` in all 11 setup scripts**: Every tool and config setup script now calls `write_summary OK/WARN/ACTION` at the verify point. Tool scripts: gh-cli, pandoc, rust, typst, vercelcli, modal. Config scripts: user-claude, user-cursor, user-mcp, cursor-mcp, user-hooks. |
| 4 | **`setup-modal.sh/.ps1`**: Dedicated install/update scripts for Modal CLI (pip install, Python 3.10+ guard, `modal setup` ACTION item). MDM-deployable copies generated. Deploy count 20 → 22. |
| 5 | **Script standards rule**: End-of-run summary section added to `.claude/rules/script-standards.md`; code patterns in `reference/script-standards-detail.md`. `write_summary` is now a repo requirement for all setup scripts. |
| 6 | **Modal CLI promoted to supported**: `tool-registry.md` platform status updated from evaluating to supported on all three platforms. |

**Verified**: macOS

---

## v0.30.0 -- Onboard gh-cli as managed tool (2026-03-02)

### New

| # | Change |
|---|--------|
| 1 | **`setup-gh-cli.sh/.ps1`**: dedicated install/update scripts for GitHub CLI (macOS/Linux via Homebrew+apt, Windows via winget). Matches pandoc/rust/typst lifecycle pattern. |
| 2 | **`aitools-install` Step 1 refactored**: inline gh install body replaced with `validate_and_run`/`Invoke-ValidatedScript` delegation to `setup-gh-cli`. Auth step (Step 2) unchanged. |
| 3 | **`deploy/setup-gh-cli.sh/.ps1`**: MDM-deployable copies generated by `build-deploy.sh`. Deploy count 18 → 20. |
| 4 | **Tool registry**: full GitHub CLI entry with all 6 lifecycle fields. |
| 5 | **Managed CLI Tools table**: `gh` row added to `shared/claude-shared.md`, dotprofile `CLAUDE.md`, and deployed `~/.claude/CLAUDE.md`. |
| 6 | **Tool lifecycle rule**: onboarding checklist + dotprofile priority note added to `.claude/rules/tool-lifecycle.md` and `.cursor/rules/tool-lifecycle.mdc`. |
| 7 | **Roadmap**: `aitools user sync` feature item added — future structured merge of shared template sections into dotprofile, eliminating manual "update both files" requirement. |

**Verified**: macOS

---

## v0.29.4 -- Fix step 21 logging and audit findings (2026-03-02)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | **Step 21: suppress OK noise**: per-tool OK lines were printed before the step header, inconsistent with all other steps. Now only WARN/SKIP detail lines print; step header shows count summary (`11 OK, 1 skipped`). |
| 2 | Medium | **PS1 step 21: wrong platform key**: script always read `macos.lastVerifiedVersion` and printed `"no Windows version in manifest"` — wrong on both counts. Now uses `$IsMacOS`/`$IsLinux`/`windows` to select the correct platform key. |
| 3 | Low | **Step 21: remove WARNS sentinel**: Python emitted a `WARNS\|count\|` sentinel line consumed by the bash loop. Replaced with a per-line bash counter; cleaner and removes implicit coupling. |

### Other fixes

| # | Fix |
|---|-----|
| 1 | Extensive tier comment "steps 6-20" corrected to "steps 6-21" in both scripts. |
| 2 | Step 10 protected files inventory was missing `reference/tool-versions.json` (added as protected in v0.29.0 but never added to the check). Both scripts updated. |

**Verified**: macOS

---

## v0.29.3 -- Post-push step 21: Tool version freshness (2026-03-02)

### Changes

| # | Change |
|---|--------|
| 1 | **Post-push step 21: Tool version freshness**: `check-post-push.sh/.ps1` now implements the step documented in v0.29.0. Checks all 9 versioned tools against `tool-versions.json` (substring match on `--version` output); checks 3 @latest MCP tools for `lastReviewed` staleness (>30d = WARN). `modal-cli` skipped when manifest version is null. |

**Verified**: macOS

---

## v0.29.2 -- Hook: Fix crash on unset $MODE variable (2026-03-02)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | High | **Hook crash on every Bash call**: `standing-order-guard.sh` referenced deleted `$MODE` variable (stale from MODE→per-check refactor). `set -euo pipefail` with `-u` caused the hook to crash before any check ran, producing "PreToolUse:Bash hook error" on every Bash tool call. Fix: unconditional `mkdir -p "$LOG_DIR"` replaces the dead conditional. |

**Verified**: macOS

---

## v0.29.1 -- Hook: Enforce && and $() (2026-03-02)

### Changes

| # | Change |
|---|--------|
| 1 | **PreToolUse hook: promote `&&` and `$()` to enforce**: `standing-order-guard.sh` now blocks `&&` and `$()` (exit 2). `\|\|`, `;`, and backticks remain in observe mode. Log analysis (35 entries) showed zero false positives for both promoted checks. |
| 2 | **Hook: `;` false-positive exemption**: `;` inside `pwsh -Command` and `perl -e` arguments is now correctly identified as a language-internal separator and skipped, not flagged as a shell chain. Keeps `;` detection clean for eventual enforce promotion. |
| 3 | **Hook rollout rule: per-check modes**: `hook-rollout.md` updated to document `MODE_AND`/`MODE_SUBSHELL`/`MODE_REST` pattern and current enforcement state table. Replaces single `MODE` variable model. |
| 4 | **I11 RCA**: `cd /path && git status` in same session as I10 documentation. Root cause: mode-switch amnesia + `cd && cmd` muscle memory. Hook correctly detected it but observe mode allowed through. |

**Verified**: macOS

---

## v0.29.0 -- Tool Registry: Renames, Linux Platform, Version Tracking (2026-03-02)

### Changes

| # | Change |
|---|--------|
| 1 | **File renames**: `reference/tool-install-sources.md` → `reference/tool-registry.md`; `reference/claude-code-version-deps.md` → `reference/claude-code-maintenance.md`. All references updated across scripts, rules, plans, and docs. |
| 2 | **Linux as third platform**: All tool entries in `tool-registry.md` now carry 3-platform Platform Status (`macOS \| Windows \| Linux`). Linux status per tool reflects Modal container targets (Debian). |
| 3 | **6th lifecycle field**: `Last verified version` added to all tool entries in `tool-registry.md`. macOS populated from live version checks (2026-03-02); Windows/Linux start as `pending`. |
| 4 | **`reference/tool-versions.json`** (new): Machine-readable per-platform version manifest for all 13 managed tools. Three patterns: A (maintenanceFile), B (versioned per-platform), C (@latest/remote). `_meta` block includes RFC 6570 URI Template for user repo, related doc paths, schema version. |
| 5 | **Modal CLI** (evaluating): New tool section in `tool-registry.md`. Cross-platform pip install; requires Python 3.10+; planned compute backend for aitools.nobul.tech. |
| 6 | **Post-push checklist item #21**: Tool version freshness — compare `<tool> --version` against `tool-versions.json` per platform; review @latest tools for assumption drift. |
| 7 | **Roadmap**: Three new planned items — aitools install version capture, aitools.nobul.tech + Modal compute, aitools inside Modal containers. |
| 8 | **I8 RCA complete**: Plan revision shallow (keyword grep vs. full re-read) — two confirmed occurrences, root cause identified, remediation documented. I10 RCA updated to reflect I8 as upstream cause. |

**Verified**: macOS

---

## v0.28.1 -- Hook: Glob Pattern Guard for rm (2026-03-01)

### Improvements

| # | Change |
|---|--------|
| 1 | **PreToolUse hook: glob guard for rm**: `standing-order-guard.sh` now detects glob patterns (`*`, `?`) in `rm` commands (observe mode). Suggests writing a cleanup script instead. |
| 2 | **USO: Simple Bash commands only**: Added glob-in-rm restriction to both `shared/claude-shared.md` and user repo CLAUDE.md. |

**Verified**: macOS

---

## v0.28.0 -- MCP Auth Preservation + Cloud Server Detection (2026-03-01)

### Improvements

| # | Change |
|---|--------|
| 1 | **MCP auth preservation**: `setup-user-mcp` now checks existing server configs via `claude mcp list` before re-adding. Servers whose config already matches are skipped, preserving OAuth tokens for HTTP servers (vercel, webflow). Use `--force` / `-Force` to re-add unconditionally. |
| 2 | **Cloud MCP detection**: `aitools mcp` and `aitools install` now display cloud MCP servers configured via claude.ai (e.g., Gmail, Google Calendar). Silent no-op when no cloud servers or `claude` CLI is unavailable. |

**Verified**: macOS

---

## v0.27.6 -- Simple Bash Commands Hook Guard (2026-03-01)

### Improvements

| # | Change |
|---|--------|
| 1 | **PreToolUse hook: Simple Bash commands guard**: `standing-order-guard.sh` now detects `&&`, `||`, `;`, `$(...)`, and backticks in Bash tool calls (observe mode). Suggests `git -C` for cross-repo commands and `git commit -F` for commit messages. Known gap: `$(...)` after quoted segments invisible to json_field parser -- mitigated by the USO itself. |

**Verified**: macOS

---

## v0.27.5 -- Pre-Push Regex Regression Fix (2026-03-01)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Low | **v0.27.4 regression**: `build-deploy.sh` not matched by pre-push step 7. Regex `build-deploy\.` consumed the extension dot, leaving `sh` with no `.` for `.*\.(sh|ps1)$`. Restructured to `(setup-.*|build-deploy)\.(sh|ps1)$`. |

**Verified**: macOS

---

## v0.27.4 -- Pre-Push Deploy Source Detection Fix (2026-03-01)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Low | **Pre-push step 7 false positives**: regex `^(scripts/|shared/).*\.(sh|ps1)$` matched non-deploy scripts (`check-*.sh/.ps1`, `aitools`, `analyze-session.sh`) triggering false "deploy/ not updated" warnings. Narrowed to `scripts/(setup-|build-deploy\.)` only. |
| 2 | Low | **Pre-push step 7 false negatives**: regex filtered `shared/` by `.sh/.ps1` extension, missing `shared/*.md` files (`claude-shared.md`, `SKILL.md`) that `build-deploy.sh` embeds into deploy scripts. Removed extension filter for `shared/`. |

**Verified**: macOS

---

## v0.27.3 -- Config Merge Audit Parity Fix (2026-03-01)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Low | **Post-push step 19 false positive**: `check-post-push.sh` scanned only 5 header lines for "sole owner" exemption, missing the comment on line 12 of `setup-user-claude.sh`. PS1 equivalent already used 15 lines. Widened bash to `head -15` to match. |

**Verified**: macOS

---

## v0.27.2 -- Dotprofile Docs & @ Reference Tracking (2026-03-01)

### Improvements

| # | Change |
|---|--------|
| 1 | **Dotprofile structure in CLAUDE.md**: Project CLAUDE.md now documents dotprofile repo layout (directory tree, template priority, rules deployment, session archiving) alongside the main repo structure. |
| 2 | **@ reference behavior documented**: `@file` references resolve in `CLAUDE.md` (pulled into context) but NOT in `.claude/rules/*.md` (remain as plain text). Added to dotprofile CLAUDE.md template under Knowledge Management. |
| 3 | **Version-deps tracking**: Added item #18 to `reference/claude-code-version-deps.md` tracking `@` reference resolution behavior across CC versions. |

**Verified**: macOS

---

## v0.27.1 -- Rules Deployment & Deploy Logging (2026-03-01)

### New features

| # | Change |
|---|--------|
| 1 | **User-level rules deployment**: `setup-user-claude` now deploys `~/.claude/rules/*.md` from user repo with additive semantics (add new, update changed, preserve unmanaged). Includes backup, diff logging, and post-write validation. |
| 2 | **Directory deployment pattern**: `config-file-safety.md` gains backup-before-overwrite for directories, diff logging on overwrite, and additive deploy conventions. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 3 | Low | Hook `json_field()` parser simplified from 4-process pipeline to pure bash regex (`BASH_REMATCH`), fixing fragile grep/sed chain. |
| 4 | Low | Standing-order-guard hook: missing colon after `--` in sed/awk violation messages now matches all other "USO: Dedicated tools --:" messages. |

### Improvements

| # | Change |
|---|--------|
| 5 | **Deploy logging: CLAUDE.md diff on change**: Actual mode now compares old vs new content -- logs "Content unchanged (no differences)", "Content updated" with unified diff to deploy.log, or "Content: new file". Closes #7. |
| 6 | **Deploy logging: rules unchanged clarity**: Rules unchanged message now includes "(no differences)" suffix. |
| 7 | **check-lib.sh: `get_mtime` helper**: Extracted duplicate macOS/Linux stat patterns from check-post-push.sh into shared library. |
| 8 | **CLAUDE.md streamlined**: Project tree restructured, Key Decisions simplified, Deploy using MDM section added. Shared template streamlined. |
| 9 | **Tool lifecycle additions**: Install cleanup, cross-platform vetting, and MCP server isolation rules added. |
| 10 | **Equal platform visibility**: Cross-platform rule now enforces showing both macOS and Windows in docs. |

**Verified on:** macOS (Darwin arm64)

---

## v0.27 -- CLAUDE.md Restructure & RFC 0001 (2026-03-01)

### New features

| # | Change |
|---|--------|
| 1 | **USO/PSO/UCI/PCI naming**: Standing orders split into USO (user) and PSO (project). Coaching items split into UCI (user) and PCI (project). Numbers removed for stability across reordering. |
| 2 | **RFC 0001 adopted**: Workspace tool-requests convention (`docs/aitools-requests.md`). GitHub-centric consumption via `gh` CLI. |
| 3 | **Tool governance signposts**: User-level CLAUDE.md now references aitools GitHub URLs for tool evaluation framework and install sources. Cross-project agents directed to RFC 0001 or `gh issue create`. |
| 4 | **Effectiveness log in user repo**: Coaching evaluation log moved from `reference/claude-code-effectiveness.md` to user repo `claude/effectiveness.md`. |

### Improvements

| # | Change |
|---|--------|
| 5 | **Context reduction**: Dropped all 6 `@reference/` imports from project CLAUDE.md (~870 lines). Replaced with signpost references that Claude reads on demand. |
| 6 | **Git identity dedup**: Removed from project CLAUDE.md, `.claude/rules/git-identity.md`, and `.cursor/rules/general.mdc` -- user-level covers all projects. |
| 7 | **Hooks coaching broadened**: From "explore hooks for auto-lint" to full hook pattern inventory (subagent context injection, auto-format, auto-test, notifications). |
| 8 | **Subagent context gap softened**: Changed from hard rule ("never delegate") to advisory ("prefer research; consider including rules"). |
| 9 | **Standing order references updated**: All `SO #N` references in hooks, scripts, and rules updated to `USO: Name` format. |

### Files created

| File | Purpose |
|------|---------|
| `rfcs/README.md` | RFC index |
| `rfcs/RFC-0001-workspace-tool-requests.md` | Workspace tool-requests convention |

**Verified on:** macOS (Darwin arm64)

---

## v0.26.1 -- Hook Observe Mode & Bug Fixes (2026-03-01)

### New features

| # | Change |
|---|--------|
| 1 | **Hook observe/enforce mode**: `standing-order-guard.sh` now supports `MODE="observe"` (log-only, default) and `MODE="enforce"` (blocking). New `violation()` helper dispatches based on mode. Logs to `~/.claude/hooks/logs/`. |
| 2 | **Pipeline exemption**: `cat`, `head`, `tail` as first token are allowed when the command contains a pipe (`|`), since the Read tool can't pipe output. |
| 3 | **Hook rollout rule**: New `.claude/rules/hook-rollout.md` + `.cursor/rules/hook-rollout.mdc` codifying the observe-then-enforce practice. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | High | **Post-push step 5 crash on macOS**: `find -printf '%T@'` is GNU-only; replaced with `find -print0` + `stat` loop for cross-platform file mtime lookup. |

### Improvements

| # | Change |
|---|--------|
| 5 | **Hook hot-path efficiency**: Moved `mkdir -p` from `violation()` to script init; replaced `sed`-based newline counting and `head\|awk` token extraction with pure bash. Cuts ~4 external process spawns per invocation. |

**Verified on:** macOS

---

## v0.26 -- Typst PDF Engine (2026-02-28)

### New features

| # | Change |
|---|--------|
| 1 | **Typst** added as managed tool: `setup-typst.sh` + `.ps1` (Homebrew on macOS, winget on Windows), cleanup of cargo/npm non-preferred installs, `aitools install` step 13, deploy scripts |

### Files created

| File | Purpose |
|------|---------|
| `scripts/setup-typst.sh` | macOS: Homebrew install/upgrade + cleanup |
| `scripts/setup-typst.ps1` | Windows: winget install/upgrade + cleanup |

**Verified on:** Windows

---

## v0.25 -- Standing Order Enforcement & Incident Tracking (2026-02-28)

### New features

| # | Change |
|---|--------|
| 1 | **PreToolUse hook** (`standing-order-guard.sh`): Real-time blocking of SO #1 (file ops in Bash) and SO #4 (long inline commands). Runs on every Bash tool call. |
| 2 | **Transcript analyzer** (`scripts/analyze-session.sh`): Post-hoc detection of SO #1, SO #4, and batch size violations in session JSONL files. |
| 3 | **Incident tracker**: Structured tracking of standing order violations with status stages (Observed → RCA → Remediated/Mitigated/Accepted → Verified) in `reference/claude-code-effectiveness.md`. 5 backfilled incidents (I1-I5). |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | High | **Duplicate hook bug**: `ConvertPSObjectToHashtable` didn't recurse into arrays — `ConvertFrom-Json` returns `Object[]` of `PSCustomObject`, causing find() to never match existing entries. Root cause of 13 duplicate SessionEnd hooks accumulating on re-runs. |
| 5 | Medium | **PowerShell array unwrapping**: Functions returning `@(single_item)` lose array wrapping. Fixed with comma operator `,@(...)`. |
| 6 | Medium | **Array normalization**: Existing corrupt data (from prior buggy writes) read as single object not array. Added normalization pass to force `[{}]` structure. |

### Improvements

| # | Change |
|---|--------|
| 7 | `setup-user-hooks.sh/.ps1`: `mergeHookEntry`/`MergeHookEntry` helpers with dedup, replacing brittle find/update. Manages both SessionEnd and PreToolUse hooks. |
| 8 | `check-post-push` step #5: Now verifies session archive health — directory exists, has .jsonl files, most recent within 7 days. |
| 9 | `build-deploy.sh`: `ps1_hashtable_helper` updated with array recursion fix. Deploy templates include standing-order-guard embed + mergeHookEntry with dedup. |
| 10 | Pre-commit step 13: Deploy template logic sync warning when `scripts/setup-user-*` changes without `build-deploy.sh`. |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/standing-order-guard.sh` | PreToolUse hook source (deployed to `~/.claude/hooks/`) |
| `scripts/analyze-session.sh` | Standalone transcript analysis tool |

**Verified on:** Windows

---

## v0.25.2 -- Rule Hardening (2026-02-28)

### Improvements

| # | Change |
|---|--------|
| 1 | **Remove "gold standard" concept**: Existing scripts are reference examples, not authoritative. All references across 6 files (CLAUDE.md, script-standards, config-file-safety, tool-evaluation-criteria, + Cursor mirrors) replaced with "reference examples" language and explicit warning: "Do not assume existing scripts are violation-free." |
| 2 | **Broaden rule scope to plans and pseudocode**: script-standards.md and error-handling.md now state "all plans you propose and all reusable code you write" -- a plan that drafts code with violations is itself a violation. Incident I7 documented. |
| 3 | **PATH refresh rule**: tool-lifecycle.md now requires asking the user to relaunch Claude Code after package manager installs instead of invoking tools via hardcoded package manager paths. |

**Verified on:** Windows

---

## v0.25.1 -- Eliminate Deploy Template Duplication (2026-02-28)

### Improvements

| # | Change |
|---|--------|
| 1 | **`extract_between()` helper**: Perl-based sentinel extraction in `build-deploy.sh`. Extracts code between `# --- BEGIN/END ...` markers, with `--crlf` flag for PS1 output. Uses `m!...!` delimiter for JS sentinel compatibility. |
| 2 | **setup-user-cursor**: Replaced ~355 hardcoded template lines with 3 extraction zones + 1 preference replacement per platform. Sentinel markers in `.sh` and `.ps1`. |
| 3 | **setup-user-hooks**: Replaced ~375 hardcoded template lines with 4 extraction zones + 2 replacement zones per platform. Normalized `guardCmd` in `.sh` to match deploy pattern. Sentinel markers in `.sh` and `.ps1`. |
| 4 | **setup-user-claude**: Replaced hardcoded validation with extraction (2 zones per platform). Improved validation order (validate before declaring success). |
| 5 | **setup-user-mcp**: Migrated from sed to `extract_between()` for consistency. |
| 6 | **Incident I6 remediated**: Deploy template drift eliminated -- `build-deploy.sh` now reads setup logic from `scripts/` sources instead of maintaining parallel hardcoded copies. ~507 lines removed from `build-deploy.sh` (1588 → 1081). |

### Documentation

| # | Change |
|---|--------|
| 7 | Updated I6 status to Remediated in `reference/claude-code-effectiveness.md`. |
| 8 | Moved "Eliminate deploy template duplication" from ROADMAP Planned to Completed. |

**Verified on:** Windows

---

## v0.24 -- Repo Rename: ai-tooling to aitools (2026-02-28)

### New features

| # | Change |
|---|--------|
| 1 | **Repo renamed from `ai-tooling` to `aitools`**: Aligns repo name with CLI brand, eliminates the hyphen that caused a real bug in session path sanitization (v0.16 #8), and simplifies all paths. |
| 2 | **Config key renamed `aiToolingRepoPath` to `repoPath`**: Both CLI entry points (`aitools` bash + PS1) read `repoPath` first with fallback to `aiToolingRepoPath` for migration. Installer writes the new key. |
| 3 | **Shell marker updated to `# aitools shell integration`**: Installer detects and removes old `# ai-tooling shell integration` marker block before adding the new one. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 6 | High | Config migration gap: rename left stale `aiToolingRepoPath` in config.json; added auto-migration to both CLI entry points |
| 7 | Medium | Install resilience: all commands now clone fresh if repo path doesn't exist on disk (was gitpull-only) |
| 8 | Low | `sessions move` documented as archive-only (doesn't affect Claude Code session resolution) |

### Improvements

| # | Change |
|---|--------|
| 9 | Structured logging in CLI entry points (`scripts/aitools` + `.ps1`): `log`/`log_error`/`log_warn` helpers, error/warning messages logged to `deploy.log` |
| 10 | Fixed 6 pre-existing empty `catch{}` violations in node-e one-liners (standing order #7) |

### Documentation

| # | Change |
|---|--------|
| 4 | Updated ~30 files: README, CLAUDE.md, ROADMAP, shared/claude-shared.md, reference docs, rules, plans, check scripts, setup scripts, and RELEASE_NOTES GitHub issue URLs. |
| 5 | Cross-platform paths table in CLAUDE.md now uses tilde notation (`~/repos/aitools`, `~\repos\aitools`) instead of hardcoded `C:\repos\`. |

**Verified on:** Windows

---

## v0.23.1 -- PS1 First-Class Documentation (2026-02-28)

### Documentation

| # | Change |
|---|--------|
| 1 | **PS1 shown as full equal in all docs**: README.md, CLAUDE.md, scripts/README.md -- split mixed/bash-only blocks into labeled macOS/Linux + Windows (PowerShell) pairs. PS1 is never summarized, footnoted, or commented out. |

**Verified on:** Windows (extensive post-push checklist: 20 PASS, 1 SKIP).

---

## v0.23 -- PowerShell 7 Baseline (2026-02-28)

### New features

| # | Change |
|---|--------|
| 1 | **pwsh as managed tool on Windows**: Added to `tool-install-sources.md` (Windows: `supported`). Install via `winget install --id Microsoft.PowerShell --source winget`. |
| 2 | **PS 7 version guard in deploy scripts**: Generated deploy `.ps1` files (`setup-user-claude`, `setup-user-cursor`, `setup-user-hooks`) now error on PS 5.1 with install instructions. |
| 3 | **Bootstrap exception in `aitools-install.sh`**: On Windows, tries `pwsh` first; falls back to `powershell.exe` only to install pwsh via winget on fresh machines. |

### Improvements

| # | Change |
|---|--------|
| 4 | **All bash→PS dispatch migrated to `pwsh`**: `scripts/aitools`, `scripts/aitools-install.sh`, `scripts/check-pre-commit.sh`, `scripts/check-post-push.sh`, `scripts/build-deploy.sh` -- every `powershell.exe` dispatch call now uses `pwsh`. |
| 5 | **pwsh availability check**: `deploy_configs()` in `scripts/aitools` now validates pwsh is installed before dispatching, with a clear error message and install command. |

### Documentation

| # | Change |
|---|--------|
| 6 | **Rules updated for PS 7 baseline**: `.claude/rules/cross-platform.md` + `.cursor/rules/cross-platform.mdc` -- dispatch pattern uses `pwsh`, new "PS 7 baseline" section documents retained PS 5.1 workarounds as harmless, ASCII-only relaxed to preference, pipeline encoding downgraded to advisory. |
| 7 | **Checklist rules updated**: All 6 checklist rule files (pre-commit, pre-push, post-push in both `.claude/` and `.cursor/`) -- Windows invocation commands use `pwsh`. |
| 8 | **Shared content + project docs**: `shared/claude-shared.md`, `CLAUDE.md`, `reference/claude-code-windows-shell.md`, `.claude/commands/pre-update.md`, `scripts/README.md` -- all `powershell.exe` references updated to `pwsh`. |

**Verified on:** Windows (pwsh 7.5.4, all scripts syntax-validated via build-deploy.sh). macOS: not tested.

---

## v0.22 -- Error Handling Audit & Rust Support (2026-02-27)

### New features

| # | Change |
|---|--------|
| 1 | **Rust (cargo) as managed tool**: Full lifecycle -- setup scripts (`setup-rust.sh/.ps1`), installer integration, deploy scripts, shell aliases. Installs via `rustup` with non-preferred source cleanup. |
| 2 | **Error handling rules**: New `.claude/rules/error-handling.md` with project-level requirements. Full audit of all scripts for silent failures -- 5 violations fixed, 4 logic bugs caught, 1 missing error path added. |
| 3 | **File logging for check scripts**: All check scripts (`check-pre-commit`, `check-pre-push`, `check-post-push`) now write structured logs to `checks.log` and JSONL to `checks.jsonl` alongside existing `deploy.log`. Shared logging via `check-lib.sh/.ps1`. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | MEDIUM | **winget upgrade match string**: `setup-pandoc.ps1` used wrong match string for `winget upgrade`, causing silent no-op on Windows. |
| 5 | MEDIUM | **5 error suppression violations**: Scripts using `-ErrorAction SilentlyContinue`, `2>/dev/null`, or `|| true` without result checks. Each now has an immediate null/empty guard. |
| 6 | MEDIUM | **4 logic bugs from audit**: False passes in check scripts from unguarded `Get-ChildItem`/`Get-Content`, `StepPass` missing `$Detail` parameter, and step counts feeding into summaries without error handling. |
| 7 | LOW | **Missing error path**: One code path had no error handling for template read failure. Added content validation before write. |

### Improvements

| # | Change |
|---|--------|
| 8 | **OS guards for check scripts**: `.sh` check scripts now reject Windows (Git Bash) with a clear message directing to the `.ps1` variant. |
| 9 | **`StepPass` detail support**: `StepPass` in `check-lib.ps1` now accepts and displays a `$Detail` parameter, matching `StepFail`/`StepWarn`/`StepSkip`. |

### Documentation

| # | Change |
|---|--------|
| 10 | **gh-issue-7490 comment reference**: Added `reference/gh-issue-7490-comment.md` documenting the upstream GitHub comment for Windows shell tracking. |

**Verified on:** Windows (PS 5.1, all scripts syntax-validated). macOS: not tested.

---

## v0.21 -- Interactive Clobber Protection (2026-02-27)

### New features

| # | Change |
|---|--------|
| 1 | **`--dry-run` for all setup scripts**: Every setup script (.sh/.ps1) and the `aitools` CLI now support `--dry-run`/`-DryRun`. Preview mode shows what would change without writing files. Env passthrough via `AITOOLS_DRY_RUN=1`. |
| 2 | **Clobber detection**: Config-writing scripts detect when a merge would lose non-managed fields. Warns in dry-run, refuses in normal mode (requires `--force` to proceed). |
| 3 | **Corrupt file handling**: Config-writing scripts now refuse to proceed on corrupt/unparseable JSON (instead of silently starting fresh). Use `--force` to override. |
| 4 | **`--dry-run` for `aitools install`**: Both `aitools-install.sh` and `.ps1` support `--dry-run` flag, passing through to all child scripts. |

### Improvements

| # | Change |
|---|--------|
| 5 | **PS1 scripts node-free**: `setup-user-cursor.ps1`, `setup-user-hooks.ps1`, and `setup-user-claude.ps1` no longer require Node.js. Converted from `node -e` to native PowerShell using `ConvertPSObjectToHashtable`. |
| 6 | **Deploy scripts updated**: `build-deploy.sh` regenerates deploy scripts with native PS merge and flag support. Deploy `setup-user-cursor.ps1` and `setup-user-hooks.ps1` are now node-free. |
| 7 | **New build emitters**: `ps1_hashtable_helper()`, `bash_flag_helpers()`, `ps1_param_block()`, `ps1_flag_helpers()` in `build-deploy.sh` for consistent flag/helper generation. |
| 8 | **Standing orders consolidated**: Grouped 6 standing order bullets under `### Standing Orders` heading with single enforcement note in `shared/claude-shared.md`. |
| 9 | **Platform dispatch in checklists**: Pre-commit, pre-push, and post-push rule blockquotes now show both macOS and Windows commands with "never run `.sh` on Windows" reminder. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 10 | HIGH | **Git stderr crash in PS1 check scripts**: `$ErrorActionPreference = "Stop"` caused CRLF warnings from `git diff` to terminate the script. Added `InvokeGit` wrapper to `check-lib.ps1` that temporarily lowers the preference around git calls. |
| 11 | LOW | **Reference link audit false positive**: Step 13 regex captured trailing backticks from markdown-formatted `@reference/` mentions (e.g., `` `@reference/` ``). Stripped trailing punctuation from matches. |

### Documentation

| # | Change |
|---|--------|
| 12 | **CC version registry**: Updated to 2.1.62. All CRITICAL upstream issues (Windows shell) still open. |

**Verified on:** Windows (PS 5.1 native, all scripts syntax-validated, extensive post-push 19 PASS / 0 FAIL). macOS: not tested.

---

## v0.20 -- PS 5.1 Compatibility Fixes and Config Safety (2026-02-27)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | CRITICAL | **`ConvertFrom-Json -AsHashtable` (PS 6+ only)**: Replaced with `ConvertPSObjectToHashtable` helper in `setup-user-mcp.ps1` and `setup-cursor-ide-mcp.ps1`. On PS 5.1, the parameter error was caught as "invalid JSON", starting with empty `@{}` and silently clobbering all existing `settings.json`/`mcp.json` data. |
| 2 | CRITICAL | **`Join-Path` 3+ arguments (PS 6+ only)**: Chained to 2-arg calls in `setup-user-mcp.ps1` (4 instances) and `build-deploy.sh` heredoc (2 instances). Caused `A positional parameter cannot be found that accepts argument 'skills'` on PS 5.1. |
| 3 | HIGH | **`setup-user-hooks` missing from install flow**: Added to `aitools-install.ps1` and `.sh` deploy lists. Previously only deployed via `aitools` default command, not `aitools install`. |
| 4 | HIGH | **Empty `catch {}` in `setup-user-claude.sh`**: Replaced with ENOENT check to surface parse errors from malformed `config.json`. |

### Improvements

| # | Change |
|---|--------|
| 5 | **Config backup coverage**: Added 20-rotating backup (`Backup-File`/`backup_file`) to `setup-user-mcp` (settings.json) and `setup-user-cursor` (cli-config.json). Previously only `setup-user-claude` and `setup-cursor-ide-mcp` had backups. |
| 6 | **User repo auto-pull**: `aitools` default command and `aitools gitpull` now pull the user repo (quiet, non-blocking) before deploying configs. Prevents stale profile data when switching machines. |
| 7 | **Improved catch block messages**: All PS1 config merge catch blocks now report the actual exception instead of generic "invalid JSON" message. |

**Verified on:** Windows (PS 5.1 native, all setup scripts executed, merge preservation confirmed). macOS: not tested.

---

## v0.19 -- Checklist Verification Scripts (2026-02-26)

### New features

| # | Change |
|---|--------|
| 1 | **Automated checklist scripts**: `check-pre-commit.sh/.ps1` (12 steps, `--fix` mode), `check-pre-push.sh/.ps1` (10 steps, read-only), `check-post-push.sh/.ps1` (5 always + 15 extensive steps, `--extensive` flag). Shared library `check-lib.sh/.ps1` provides colored output, counters, and summary. Replaces ad-hoc bash commands with single-command checklists. |
| 2 | **pwsh as managed tool**: Added to `tool-install-sources.md` (macOS: supported, Windows: n/a). PS1 validation in check scripts and `build-deploy.sh` now uses pwsh on macOS. Rule files updated to treat pwsh as required. |
| 3 | **macOS PS1 validation in build pipeline**: `build-deploy.sh` now validates all generated `.ps1` files via `pwsh` on macOS (previously skipped). |

### Improvements

| # | Change |
|---|--------|
| 4 | **Invocation lifecycle field**: Added 5th required field to tool entries in `tool-install-sources.md`. Documents direct CLI command and anti-patterns per tool. |
| 5 | **Dual deployment path rules**: New `.claude/rules/deploy-paths.md` and `.cursor/rules/deploy-paths.mdc` codify the dev/repo vs MDM path equivalence requirement. |
| 6 | **3 coaching standing orders**: Checklist scripts (not ad-hoc commands), scratch files for complex bash, Perl for string manipulation. |
| 7 | **Script reference notes in rules**: Pre-commit, pre-push, and post-push rule files now reference the check scripts at the top. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/check-lib.sh` | Shared library: colors, counters, step formatters, config reader |
| `scripts/check-lib.ps1` | PS1 equivalent |
| `scripts/check-pre-commit.sh` | 12 pre-commit steps with `--fix` mode |
| `scripts/check-pre-commit.ps1` | PS1 equivalent |
| `scripts/check-pre-push.sh` | 10 pre-push steps, read-only |
| `scripts/check-pre-push.ps1` | PS1 equivalent |
| `scripts/check-post-push.sh` | 5 always + 15 extensive steps |
| `scripts/check-post-push.ps1` | PS1 equivalent |
| `.claude/rules/deploy-paths.md` | Dual deployment path rules |
| `.cursor/rules/deploy-paths.mdc` | Cursor equivalent |

**Verified on:** macOS (bash -n, pwsh ParseFile, all check scripts executed). Windows: PS1 validated via pwsh on macOS (not tested natively).

---

## v0.18 -- Release Notes Gate for Version Tagging (2026-02-26)

### New features

| # | Change |
|---|--------|
| 1 | **Release notes enforcement in gitpull**: `aitools gitpull` now checks RELEASE_NOTES.md for a matching `## vX.Y` heading before creating a version tag. If no entry exists, tagging is skipped with a yellow warning and instructions. Prevents tags without release notes (as happened with v0.17.0). Both bash and PowerShell entry points enforce the gate. |

### Improvements

| # | Change |
|---|--------|
| 2 | **Pre-update command warns about missing release notes**: `/pre-update` now flags when remote commits would trigger a tag but RELEASE_NOTES.md has no matching entry. Options table notes the requirement. |
| 3 | **Pre-commit and post-push rules updated**: Step 9 (release notes) strengthened to reference the automated enforcement. Post-push version tag section notes that gitpull now handles this automatically. Mirrored in `.cursor/rules/`. |

**Verified on:** macOS (bash -n, deploy syntax OK). Windows: PS1 not validated locally (tested: macOS).

---

## v0.17.1 -- Deploy Hooks to ~/.claude/hooks/ (2026-02-26)

### New features

| # | Change |
|---|--------|
| 1 | **deploy/ variant for setup-user-hooks**: `build-deploy.sh` now generates `deploy/setup-user-hooks.sh` and `.ps1` with embedded hook script and claude preferences. MDM-only machines (no repo) now get session archive hooks and preferences. Build produces 14 scripts (was 12). |
| 2 | **Hook deployed to ~/.claude/hooks/**: Setup scripts copy `shared/hooks/session-archive.sh` to `~/.claude/hooks/session-archive.sh` and point the `settings.json` hook command to the deployed copy. Follows the same deployed-copy pattern as skills and CLAUDE.md. |

### Documentation

| # | Change |
|---|--------|
| 3 | **user-repo.md updated**: Archiving Mechanism section now documents the deployed-copy pattern for hooks. |

### Files created

| File | Purpose |
|------|---------|
| `deploy/setup-user-hooks.sh` | Self-contained hook + preferences deploy (macOS/Linux) |
| `deploy/setup-user-hooks.ps1` | Self-contained hook + preferences deploy (Windows) |

**Verified on:** macOS (bash -n, both variants run, identical settings.json output). Windows: PS1 syntax not validated (pwsh not available), functional test deferred (tested: macOS).

---

## v0.17.0 -- CC Version Tracking Registry (2026-02-24)

### New features

| # | Change |
|---|--------|
| 1 | **Claude Code version dependency registry**: `reference/claude-code-version-deps.md` tracks version-dependent workarounds with severity tiers (CRITICAL/HIGH/MEDIUM/LOW), baseline versions, and upstream issue links. Post-push checklist #20 triggers review on CC upgrades. |

### Documentation

| # | Change |
|---|--------|
| 2 | **user-repo.md expanded**: Added Config Schema section (v2), session archive hook contract, template resolution docs. |

**Verified on:** macOS. Documentation only -- no scripts modified.

---

## v0.16.2 -- Config.json Version Bump to v2 (2026-02-22)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Low | **config.json stuck at v1**: `aitools-install.sh/.ps1` wrote `"version": 1` even after `userRepoPath` and `machineAlias` fields were added in v0.15. Bumped to `"version": 2` to match actual schema. |

### Documentation

| # | Change |
|---|--------|
| 2 | **Config schema documented**: `reference/user-repo.md` now has a full Config Schema section (v1 and v2) with field descriptions and migration notes. Follows the same pattern as the Profile Schema section. |

**Verified on:** macOS (bash -n, pwsh parse). Windows: PS1 syntax validated via pwsh, functional test deferred (tested: macOS).

---

## v0.16.1 -- User-Scope CLAUDE.md Migration (2026-02-22)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | **Placeholder bug**: `scripts/setup-user-claude.sh/.ps1` read `shared/claude-shared.md` raw without interpolating `{{PLACEHOLDER}}` tokens. `~/.claude/CLAUDE.md` contained literal `{{PROFILE_NAME}}` etc. Fixed by adding profile.json interpolation (same pattern as `build-deploy.sh`). |

### New features

| # | Change |
|---|--------|
| 2 | **User repo CLAUDE.md template**: Personal preferences now live in `<userRepoPath>/claude/CLAUDE.md` (dotfile repo), synced across machines via git. Setup scripts read from user repo first, fall back to `shared/claude-shared.md`. |
| 3 | **Scaffold in `user init`**: `aitools user init` copies `shared/claude-shared.md` to `<userRepoPath>/claude/CLAUDE.md` if missing, keeping placeholders for per-machine interpolation at deploy time. |

### Files created

| File | Purpose |
|------|---------|
| `<userRepoPath>/claude/CLAUDE.md` | Personal CLAUDE.md template with `{{PLACEHOLDER}}` tokens |

**Verified on:** macOS (bash -n, pwsh parse, setup-user-claude.sh live run with resolved placeholders). Windows: PS1 syntax validated via pwsh, functional test deferred (tested: macOS).

---

## v0.16 -- Profile Validation & v1 Migration (2026-02-22)

### New features

| # | Change |
|---|--------|
| 1 | **Profile validation**: `scripts/profile-check.js` -- standalone Node.js script that reads `config.json`, locates `profile.json`, validates v2 fields (identity, profiles, machine match), and outputs structured JSON. Detects v1 profiles needing migration, missing fields, corrupt JSON, and alias mismatches. |
| 2 | **Profile check in sync/install flows**: `aitools` (no-args sync) and `aitools install` now run profile validation after deploy. Healthy v2 profiles produce no output. Issues show yellow warnings. v1 profiles prompt for interactive migration. Non-interactive terminals fall back to warn-only. |
| 3 | **v1-to-v2 interactive migration**: When a v1 profile is detected, the user is prompted for a machine alias (the only field not in v1). Migration preserves non-v1 sections (e.g., `cursor` preferences), handles multiple v1 machines, commits and pushes the user repo. Available in `aitools` sync, `aitools install`, and `aitools user init`. |
| 4 | **v1 detection in `user init`**: Paths 1 (repo exists) and 2 (GitHub clone) now detect v1 profiles and auto-trigger migration before proceeding with the existing v2 machine-addition flow. |

### Improvements

| # | Change |
|---|--------|
| 5 | **Standing order for dedicated tools**: Added to `shared/claude-shared.md` -- Use Read/Edit/Write/Grep/Glob for all file operations, never Bash equivalents. Elevated from coaching to standing order. |

### Files created

| File | Purpose |
|------|---------|
| `scripts/profile-check.js` | Standalone profile validation script (read-only, JSON output) |

**Verified on:** macOS (bash -n, pwsh parse, profile-check.js with live v2 profile, aitools sync smoke test). Windows: PS1 syntax validated via pwsh, functional test deferred (tested: macOS).

---

## v0.15.2 -- Post-Write Config Validation (2026-02-21)

### New features

| # | Change |
|---|--------|
| 1 | **Post-write validation for all config writers**: Every script that writes a config file now validates output immediately after writing. JSON configs are checked for valid parse, required keys, and double-slash paths. CLAUDE.md is checked for non-empty content and required sections. Catches malformed output at write time instead of by manual inspection. |
| 2 | **`validate_json_config` (bash) / `ValidateJsonConfig` (PS1)**: Reusable validation functions added to `aitools-install.sh/.ps1`. Uses `python3` (primary) or `node` (fallback) for JSON parsing, plus `grep` for required keys and a Python walker for double-slash path detection. |

### Improvements

| # | Change |
|---|--------|
| 3 | **Config write safety rule updated**: `.claude/rules/config-file-safety.md` and `.cursor/rules/config-file-safety.mdc` now document post-write validation as a requirement alongside read-then-merge, with gold standard references. |

### Files modified (17 write sites across 14 scripts)

| Script | Config validated | Method |
|--------|----------------|--------|
| `scripts/aitools-install.sh` | `config.json` | `validate_json_config` function |
| `scripts/aitools-install.ps1` | `config.json` | `ValidateJsonConfig` function |
| `scripts/setup-user-mcp.sh` | `settings.json` | Inline Node.js |
| `scripts/setup-user-mcp.ps1` | `settings.json` | Inline PS1 try/catch |
| `scripts/setup-user-hooks.sh` | `settings.json` | Inline Node.js |
| `scripts/setup-user-hooks.ps1` | `settings.json` | Inline Node.js |
| `scripts/setup-cursor-ide-mcp.sh` | `mcp.json` | Inline Node.js |
| `scripts/setup-cursor-ide-mcp.ps1` | `mcp.json` | Inline PS1 try/catch |
| `scripts/setup-user-cursor.sh` | `cli-config.json` | Inline Node.js |
| `scripts/setup-user-cursor.ps1` | `cli-config.json` | Inline Node.js |
| `scripts/setup-user-claude.sh` | `CLAUDE.md` | Inline bash checks |
| `scripts/setup-user-claude.ps1` | `CLAUDE.md` | Inline PS1 checks |
| `scripts/aitools` | `config.json`, `settings.local.json` | Inline Node.js |
| `scripts/aitools.ps1` | `config.json`, `settings.local.json` | Inline Node.js |
| `scripts/build-deploy.sh` | Generated deploy scripts | Embedded validation in templates |

**Verified on:** macOS (bash -n on all scripts, deploy/ rebuilt and verified)

---

## v0.15.1 -- Config Write Safety (2026-02-21)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | Medium | `setup-cursor-ide-mcp.sh/.ps1` now merges managed servers into `~/.cursor/mcp.json` instead of overwriting. User-added MCP servers are preserved across re-runs. |
| 2 | Low | Empty `catch {}` blocks in inline Node.js across all setup scripts and CLI now warn on corrupt JSON instead of silently starting with empty config. ENOENT (file missing) still starts fresh silently. |
| 5 | Medium | `aitools user init` (Path 1: repo already exists) now auto-detects `machineAlias` from `profile.json` by hostname match instead of leaving it empty. Hostname comparison uses short name (strips DNS suffix) to handle `Joses-MBP` vs `Joses-MBP.lax`. Same fix applied to `build-deploy.sh` profile lookup fallback. |

### New features

| # | Change |
|---|--------|
| 3 | **Config write safety rule** (`.claude/rules/config-file-safety.md`): codifies read-then-merge as the default for JSON config writes, documents managed vs preserved fields pattern, and flags empty `catch {}` as an anti-pattern. |
| 4 | **Pre-commit step 8** (config merge safety): verifies setup scripts use read-then-merge before committing. **Post-push step 19** (config merge audit): flags blind overwrites in extensive audits. |

**Verified on:** macOS

---

## v0.15 -- Standalone Chrome DevTools Skills (2026-02-21)

### New features

| # | Change |
|---|--------|
| 1 | **Standalone Chrome DevTools skills**: Vendored `chrome-devtools` and `a11y-debugging` SKILL.md files from upstream repo into `shared/skills/`. Deployed to `~/.claude/skills/` by `setup-user-mcp`. Replaces the Claude Code plugin (which bundled MCP config without `--isolated`). |
| 2 | **Self-contained skill deployment**: `build-deploy.sh` embeds skill content inline in deploy scripts via heredocs. Deploy scripts need no sibling files. |

### Improvements

| # | Change |
|---|--------|
| 3 | **Build script CRLF handling**: `build-deploy.sh` now strips CR before sed pattern matching on PS1 source files, fixing broken template extraction on macOS. |

### Documentation

| # | Change |
|---|--------|
| 4 | Updated `reference/tool-install-sources.md`: replaced plugin install section with standalone skills, added source URLs. |
| 5 | Updated `reference/cursor-practices.md`: skills section now reflects deployed Chrome DevTools skills. |
| 6 | Updated `shared/mcp/README.md`: plugin section replaced with skills section. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 7 | Medium | **Installer clobbers `userRepoPath`/`machineAlias`**: `aitools install` step 5 overwrote `config.json` with only 4 managed keys, dropping `userRepoPath` and `machineAlias` set by `aitools user init`. This caused downstream deploys (e.g., `setup-user-cursor`) to lose profile-driven preferences like `vimMode`. Both `.sh` and `.ps1` installers now preserve these keys. |

### Files created

| File | Purpose |
|------|---------|
| `shared/skills/chrome-devtools/SKILL.md` | Vendored browser automation & debugging skill |
| `shared/skills/a11y-debugging/SKILL.md` | Vendored accessibility auditing skill |

**Verified on:** macOS (bash -n, build-deploy.sh, setup-user-mcp.sh run, skills deployed to ~/.claude/skills/). Windows: deferred (tested: macOS).

---

## v0.14 -- Version Scheme Reset, Git Checklist Improvements (2026-02-21)

### Improvements

| # | Change |
|---|--------|
| 1 | **Version scheme reset**: Replaced date-based tags (`v2026-02-17.3.0`) with clean incremental versions (`v0.14.0`, `v0.15.0`). Continuity from v3.13 -- next `gitpull` creates v0.15.0. |
| 2 | **Pre-commit: PS1 validation on macOS**: When `pwsh` is installed, PS1 scripts are now validated on macOS too, not just Windows. |
| 3 | **Pre-commit: conditional platform note**: Platform note (`tested: macOS`) now only required when `.sh` or `.ps1` files are in the commit. Pure docs/markdown commits can omit it. |
| 4 | **Pre-commit: release notes gate**: New step 8 requires a `RELEASE_NOTES.md` entry when committing features, bug fixes, or behavioral changes. |
| 5 | **Pre-commit: deploy drift check**: New step 9 verifies no unstaged deploy/ changes remain after build freshness step. |
| 7 | **Pre-push: credential scan**: Moved credential/secret scan from post-push Extensive #14 to pre-push #3. Catches secrets before they leave the machine. |
| 8 | **Pre-push: WIP commit check**: New step #4 rejects `WIP`, `fixup!`, `squash!`, and `TODO` prefix commits before push. |
| 9 | **Pre-push: commit count check**: New step #8 pauses for review when pushing >5 commits. |
| 10 | **Pre-push: simplified cross-references**: Steps 5 (release notes) and 7 (deploy/) now reference pre-commit steps instead of re-describing the check. |
| 11 | **Post-push: read-only MCP check**: Always tier #3 changed from running setup scripts to grep-based verification. Full setup scripts moved to Extensive tier #14. |
| 12 | **Post-push: version consistency**: Always tier #4 now also verifies `aitools --version` matches the latest git tag. |
| 13 | **Post-push: pwsh validation on macOS**: Extensive #5 now notes that PS1 files can be validated on macOS when `pwsh` is installed. |
| 14 | **Session archive warnings**: `aitools` (no-args sync) now warns when the session archive hook is installed but `userRepoPath` is not configured. Previously only checked if the hook was installed. Same warning in `aitools.ps1`. |
| 15 | **Install hint for session archive**: `aitools install` now prints a hint about `aitools user init` when `userRepoPath` is missing. Same hint in `aitools-install.ps1`. |
| 16 | **Post-push Always #5**: New "Session archive readiness" check promoted to Always tier. Detects inactive session archive without running the full Extensive audit. |

### Documentation

| # | Change |
|---|--------|
| 6 | Updated version examples in `RELEASE_NOTES.md`, `.claude/rules/documentation-standards.md`, and `.cursor/rules/documentation-standards.mdc` to reflect new `v0.x` scheme. |

**Verified on:** macOS (bash -n on both scripts, build-deploy.sh rebuilt). Windows: deferred.

---

## v3.13 -- Plugin Docs, Overrides Framework, Web Source Rule (2026-02-21)

### New features

| # | Change |
|---|--------|
| 1 | **Overrides framework**: New section in `reference/tool-install-sources.md` documenting intentional deviations from upstream defaults (e.g., `--isolated` flag for Chrome DevTools MCP). Prevents audit false positives. |
| 2 | **Chrome DevTools MCP plugin docs**: Documented `/plugin install chrome-devtools-mcp` as optional install method that adds structured skills (`chrome-devtools`, `a11y-debugging`). Updated lifecycle Post-Install Config field. |
| 3 | **Web source reading rule**: New `.claude/rules/web-sources.md` and `.cursor/rules/web-sources.mdc` codifying preference for Chrome DevTools MCP skill over WebFetch when reading official docs for source-of-truth files. |
| 4 | **Profile v2 overrides schema**: Extended `reference/user-repo.md` with `overrides` key for machine-readable tracking of intentional config deviations. Informational only -- CLI integration deferred. |

### Improvements

| # | Change |
|---|--------|
| 5 | **User-level MCP skill preference**: Added Chrome DevTools MCP skill preference bullet to `shared/claude-shared.md`, propagated to deploy scripts. |
| 6 | **MCP README plugin note**: Added plugin install note to `shared/mcp/README.md` with `--isolated` precedence explanation. |

### Files created

| File | Purpose |
|------|---------|
| `.claude/rules/web-sources.md` | Web source reading rule (Claude Code) |
| `.cursor/rules/web-sources.mdc` | Web source reading rule (Cursor) |

**Verified on:** macOS (bash -n on all deploy scripts, build-deploy.sh rebuilt). Windows: deferred.

---

## v3.12.1 -- clip2md Plain Text Support (2026-02-20)

### New features

| # | Change |
|---|--------|
| 1 | **clip2md plain text fallback**: When no HTML is on the clipboard, `clip2md` now falls back to plain text. Plain text skips pandoc entirely -- saved as-is. Useful for terminal output, code snippets, and plain notes. Status messages show source type: `(HTML, ~XXX words)` or `(text, ~XXX words)`. |

### Improvements

| # | Change |
|---|--------|
| 2 | **Pandoc check moved inside HTML branch**: `clip2md` no longer requires pandoc when saving plain text. Pandoc is only checked when HTML content is detected. |

**Verified on:** Windows (bash -n + ParseFile validated). macOS: deferred.

---

## v3.12 -- Bug Fixes, v2 Profiles, Template Interpolation (2026-02-20)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | **git pull failure misdiagnosis** ([#1](https://github.com/nobul-jose/aitools/issues/1)): Any non-zero `git pull` exit was reported as "Could not reach remote". Real cause (e.g., dirty `deploy/` files) was hidden. Fix: reset generated `deploy/` before pull; distinguish network errors from other failures in both scripts. |
| 2 | BUG | **user init existing repo failure** ([#2](https://github.com/nobul-jose/aitools/issues/2)): `gh repo create` failed silently when repo already existed on GitHub. Local repo had no remote, no push. Fix: rewritten `user init` with 3-path flow (local exists / GitHub exists / fresh). |

### New features

| # | Change |
|---|--------|
| 3 | **v2 profile creation in user init**: Fresh repos now create v2 `profile.json` with `version`, `identity`, and per-machine `profiles` sections. Includes machine alias prompt. |
| 4 | **Multi-machine user init**: When GitHub repo exists but no local clone, `user init` clones it, prompts for machine alias, adds a new profile entry, commits, and pushes. |
| 5 | **Phase B template interpolation**: `shared/claude-shared.md` uses `{{PLACEHOLDER}}` tokens for identity fields. `build-deploy.sh` reads `profile.json` via config and interpolates at build time. Fallback to hardcoded defaults if profile unavailable. |

### Improvements

| # | Change |
|---|--------|
| 6 | **Windows tool discovery rule**: Added to `shared/claude-shared.md` -- documents that `which`/`command -v` in Git Bash misses Windows PATH tools; use `powershell.exe Get-Command` instead. |
| 7 | **GitHub issue tracking convention**: Added to `shared/claude-shared.md` -- when bugs are referenced, check the repo's GitHub issues for full context. |
| 8 | **machineAlias in config**: `user init` now writes `machineAlias` to `~/.aitools/config.json` alongside `userRepoPath`. Used by build-deploy.sh to select the correct profile. |

**Verified on:** Windows (bash -n + ParseFile validated on all scripts, deploy/ rebuilt and verified). macOS: scripts updated but not validated on this machine.

---

## v3.11 -- Cleanup & Deprecations (2026-02-19)

### Deprecated

| # | Change |
|---|--------|
| 1 | **Cursor User Rules clipboard workflow removed**: `setup-user-cursor` scripts no longer copy `user-rules.md` to clipboard or open the file. Cursor project rules (`.cursor/rules/*.mdc`) auto-load and cover the same ground. The source file `shared/cursor-rules/user-rules.md` is retained as reference. |

### Removed

| # | Change |
|---|--------|
| 2 | **`docs/` folder removed**: Vendor-specific PDFs and markdown conversions (4.7 MB, mostly StorNext/Quantum). Copies exist elsewhere. |
| 3 | **`conversionutils/` folder removed**: Legacy PDF-to-markdown utilities superseded by Marker. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | BUG | `setup-user-cursor.sh/.ps1` now have exit footers that check the error counter and exit with code 1 on failure. Previously, scripts exited 0 regardless of errors. |

### Documentation

| # | Change |
|---|--------|
| 5 | `reference/cursor-practices.md`: User Rules section updated to note deprecated workflow. |
| 6 | `CLAUDE.md`: Removed `docs/` and `conversionutils/` from project structure, removed legacy PDF conversion usage examples, simplified Marker key decision. |
| 7 | `README.md`: Removed `docs/` and `conversionutils/` directory rows, removed PDF conversion section. |
| 8 | `reference/session-showcase.md`: Removed `docs/` from repo structure, updated Cursor setup description. |

**Verified on:** macOS (bash -n validated on all .sh scripts, deploy/ rebuilt). Windows: PS1 scripts updated but not validated on this machine.

---

## v3.10 -- Audit & Governance Rules (2026-02-19)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `setup-vercelcli.sh/.ps1` and `setup-pandoc.sh/.ps1` now track errors via `ERRORS`/`$errors` counter and exit with code 1 on failure. Previously, `log_error()` only logged -- scripts silently exited 0 even when errors occurred. |

### New rules

| # | Change |
|---|--------|
| 2 | **Script standards** (`.claude/rules/script-standards.md` + `.cursor/rules/script-standards.mdc`): Codifies block order, error tracking requirement, logging helpers, exit footer, and gold standard references for all setup scripts. |
| 3 | **Documentation standards** (`.claude/rules/documentation-standards.md` + `.cursor/rules/documentation-standards.mdc`): Codifies RELEASE_NOTES format, version numbering, ROADMAP format, reference doc threshold, and when to create plans. |

### Improvements

| # | Change |
|---|--------|
| 4 | **Pre-commit checklist enhanced** (items 6-7): Added executable bit check (`git ls-files -s '*.sh' | grep -v '^100755'`) and install command consistency check (verify against `tool-install-sources.md`). |
| 5 | **Tool lifecycle rule enhanced**: Added lifecycle field completeness check (all 4 fields required) and Under Evaluation guard (evaluating-only tools must not have setup scripts, installer entries, aliases, or build pipeline entries). |

### Documentation

| # | Change |
|---|--------|
| 6 | `reference/cursor-practices.md`: Rule Correspondence table updated with 2 new rule pairs. |
| 7 | `CLAUDE.md`: Gold standard reference updated from setup-vercelcli to setup-user-mcp. Documentation standards key decision added. |

### Files created

| File | Purpose |
|------|---------|
| `.claude/rules/script-standards.md` | Script standards rule (Claude Code) |
| `.cursor/rules/script-standards.mdc` | Script standards rule (Cursor, condensed) |
| `.claude/rules/documentation-standards.md` | Documentation standards rule (Claude Code) |
| `.cursor/rules/documentation-standards.mdc` | Documentation standards rule (Cursor, condensed) |

**Verified on:** macOS (bash -n validated on all .sh scripts, deploy/ rebuilt). Windows: PS1 scripts updated but not validated on this machine.

---

## v3.9 -- MCP Concurrency, Cursor Rule Parity, Tool Lifecycle Fields (2026-02-19)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | Chrome DevTools MCP now uses `--isolated` flag across all setup scripts (Claude Code and Cursor, macOS and Windows). Creates throwaway temp Chrome profiles per process, preventing Chrome profile lock conflicts when Claude Code and Cursor run concurrently. |

### Improvements

| # | Change |
|---|--------|
| 2 | **Tool lifecycle entries standardized**: All managed tools in `reference/tool-install-sources.md` now include 4 mandatory fields: Platform Status, Concurrency, Post-Install Config, Dependencies. Phase 1 recording requirements updated in `reference/tool-evaluation-criteria.md`. |
| 3 | **Cursor project rules parity**: Created 4 new `.cursor/rules/*.mdc` files mirroring Claude Code rules: `sources-of-truth.mdc`, `tool-lifecycle.mdc`, `cross-platform.mdc`, `concurrent-agents.mdc`. Updated `general.mdc` (moved cross-platform to dedicated file). |
| 4 | **Concurrent agent coordination**: New rule (`.claude/rules/concurrent-agents.md` + `.cursor/rules/concurrent-agents.mdc`) for multi-agent codebase editing awareness. |
| 5 | **Protected files expanded**: `.cursor/rules/*.mdc` added to source-of-truth protected files table. Agent column added for future ownership restrictions. |
| 11 | **Pre-commit/pre-push/post-push checklists**: New rules for all three git lifecycle stages (`.claude/rules/` + `.cursor/rules/` mirrors). Pre-commit: identity, syntax, build freshness, line endings, platform note. Pre-push: scratch files, release notes, roadmap, deploy freshness, branch hygiene. Post-push: two tiers (Always + Extensive) with 17 audit items and flag disposition protocol. |

### Documentation

| # | Change |
|---|--------|
| 6 | `shared/mcp/README.md`: New "Concurrency" and "Post-Setup Authentication" sections. Prominently notes Vercel/Webflow OAuth requirement. |
| 7 | `reference/cursor-practices.md`: New "Rule Correspondence" table mapping Claude Code to Cursor rules, with "Changing rules" workflow. |
| 8 | `reference/tool-install-sources.md`: Chrome DevTools MCP install commands updated to include `--isolated`. All tool entries expanded with lifecycle fields. |
| 9 | `CLAUDE.md`: Two new key decisions (`--isolated` for stdio MCP, 4 lifecycle fields). Project structure expanded to show `.cursor/rules/` files. |
| 10 | Deleted `plans/cursor-vs-claude-code-rules-blueprint.md` (absorbed into `reference/cursor-practices.md`). |

### Files created

| File | Purpose |
|------|---------|
| `.claude/rules/concurrent-agents.md` | Concurrent agent coordination rule (Claude Code) |
| `.cursor/rules/sources-of-truth.mdc` | Protected files review gate (Cursor) |
| `.cursor/rules/tool-lifecycle.mdc` | Tool lifecycle gate (Cursor) |
| `.cursor/rules/cross-platform.mdc` | Cross-platform rules (Cursor, condensed) |
| `.cursor/rules/concurrent-agents.mdc` | Concurrent agent coordination rule (Cursor) |
| `.claude/rules/pre-commit.md` | Pre-commit checklist (Claude Code) |
| `.claude/rules/pre-push.md` | Pre-push checklist (Claude Code) |
| `.claude/rules/post-push.md` | Post-push audit checklist (Claude Code) |
| `.cursor/rules/pre-commit.mdc` | Pre-commit checklist (Cursor) |
| `.cursor/rules/pre-push.mdc` | Pre-push checklist (Cursor) |
| `.cursor/rules/post-push.mdc` | Post-push audit checklist (Cursor) |

**Verified on:** macOS (build validated, all setup scripts syntax-checked). Windows: PS1 MCP setup scripts updated but not validated on this machine.

---

## v3.8 -- Session Auto-Archive & User Repo (2026-02-19)

### New features

| # | Change |
|---|--------|
| 1 | **Session auto-archive**: Claude Code `SessionEnd` hook copies session transcripts to a private user repo (`aitools-<username>`) after each session ends. Files are organized by project under `sessions/<project>/<date>_<prefix>.jsonl`. Hook runs silently, never blocks Claude Code, and performs no git operations. |
| 2 | **`aitools user init`**: Interactive setup for the user repo -- detects GitHub username, creates repo with `profile.json` and `sessions/` structure, optionally creates a private GitHub repo, writes `userRepoPath` to config, and deploys the session archive hook. |
| 3 | **`aitools sessions list [project]`**: Lists archived sessions with file sizes, optionally filtered by project name. |
| 4 | **`aitools sessions archive <id>`**: Manually archives a specific session by ID (full UUID or prefix). Reads CWD from the JSONL transcript to derive the correct project name. |
| 5 | **`aitools sessions move <file> <project>`**: Refiles an archived session under a different project. Handles the case where CWD didn't match the actual project being worked on. |
| 6 | **Hook auto-deploy**: `setup-user-hooks.sh/.ps1` added to the deploy pipeline. Running `aitools` (no args) now installs/updates the hook in `~/.claude/settings.json` and shows a hint if the user repo isn't set up yet. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 7 | BUG | `aitools user init` (bash) now dispatches to `.ps1` on Windows for hook deployment. Previously called `setup-user-hooks.sh` which has an OS guard that rejects Windows. |
| 8 | BUG | `sessions archive` project derivation: Claude Code stores sessions in directories named by replacing `/` with `-` in the CWD path, which is lossy for project names containing hyphens (e.g., `ai-tooling` became `tooling`). Fixed by reading the actual `cwd` from the JSONL transcript via node instead of parsing the ambiguous directory name. |

### Documentation

| # | Change |
|---|--------|
| 9 | New `reference/user-repo.md`: documents the user repo pattern, naming convention, session naming, project derivation, and CLI commands. |
| 10 | `plans/user-repo-and-session-hooks.md`: status updated to "Phase A implemented", open questions resolved (hook schema, jq dependency, project derivation). |
| 11 | `shared/claude-shared.md`: strengthened "Smaller batches" coaching bullet (rules ignored when batch size causes focus to narrow); added "Subagent context gap" coaching bullet (subagents don't inherit project rules). |
| 12 | `reference/claude-code-practices.md`: new "Session Storage Internals" section documenting `~/.claude/projects/` storage scheme, lossy path sanitization, and JSONL transcript structure. |
| 13 | `reference/claude-code-effectiveness.md`: progress log entry for v3.8 implementation lessons. |

### Bug fixes (follow-up)

| # | Severity | Fix |
|---|----------|-----|
| 14 | BUG | Restored executable bits on `setup-user-hooks.sh` and `session-archive.sh` — the Write tool dropped them during initial creation. |

### Files created

| File | Purpose |
|------|---------|
| `shared/hooks/session-archive.sh` | SessionEnd hook script (bash-only, runs on both platforms) |
| `scripts/setup-user-hooks.sh` | Deploys hook config to `~/.claude/settings.json` (macOS/Linux) |
| `scripts/setup-user-hooks.ps1` | Same for Windows |
| `reference/user-repo.md` | User repo pattern documentation |

**Verified on:** macOS (hook, setup, all CLI commands tested end-to-end). Windows untested (PS1 scripts not validated on this machine).

---

## v3.7 -- Tool Lifecycle Terminology & Verified-on Convention (2026-02-18)

### Improvements

| # | Change |
|---|--------|
| 1 | **4-state tool lifecycle per platform**: Replaced the 3-value model (`approved`/`pending`/`n/a`) with a 4-state lifecycle (`evaluating` → `approved` → `supported`, plus `n/a`). The new intermediate `approved` state distinguishes "user said yes" from "fully scripted with setup scripts." Canonical definition in `reference/tool-evaluation-criteria.md`. |
| 2 | **"Tested on" → "Verified on" convention**: Renamed `**Tested on:**` to `**Verified on:**` across all release notes (9 instances). Eliminates overloading: "verified" means release changes were checked on this platform; "approved"/"supported" describe tool lifecycle status. Convention section renamed accordingly. |

### Tool status (under new terminology)

| Tool | macOS | Windows |
|------|-------|---------|
| Claude Code CLI | supported | supported |
| Vercel CLI | supported | supported |
| Cursor Agent CLI | supported | supported |
| Node.js | supported | supported |
| Pandoc | supported | supported |
| MCP servers (chrome-devtools, vercel, webflow) | supported | supported |
| Typst | evaluating | evaluating |

### Documentation

| # | Change |
|---|--------|
| 3 | `reference/tool-evaluation-criteria.md`: new "Tool Platform States" section defining the 4 states and their mapping to lifecycle phases. |
| 4 | `CLAUDE.md`: new key decision for tool platform states and verified-on convention. |
| 5 | `.claude/rules/cross-platform.md`: `tested-platform` → `verified-platform` reference. |
| 6 | `plans/per-platform-tool-approval.md`: updated from 3-value to 4-state model, resolved open questions (inline status, installer warnings are future scope). |
| 7 | `RELEASE_NOTES.md` v3.6 item #2: updated to reference 4-state model. |

**Verified on:** macOS. Windows not affected (documentation-only changes).

---

## v3.6 -- Roadmap System & Typst Evaluation (2026-02-18)

### New features

| # | Change |
|---|--------|
| 1 | **Roadmap tracking system**: `ROADMAP.md` at project root tracks active/planned work items with links to detailed plans in `plans/`. Completed items move to `RELEASE_NOTES.md`. |
| 2 | **Per-platform tool approval plan filed**: First roadmap item — detailed plan for separating tool approval pipelines per platform (macOS/Windows). Introduces a 4-state lifecycle model (`evaluating`/`approved`/`supported`/`n/a`) per platform. Plan only, no implementation yet. |

### Tool evaluation

| # | Change |
|---|--------|
| 3 | **Typst** added to "Under Evaluation" in `reference/tool-install-sources.md`. PDF engine for pandoc (`--pdf-engine=typst`) — single ~30-50 MB binary vs multi-GB LaTeX distributions. Pending hands-on testing before approval. |

### Documentation

| # | Change |
|---|--------|
| 4 | `CLAUDE.md`: added `plans/` to project structure, added roadmap tracking key decision. |
| 5 | `.claude/rules/sources-of-truth.md`: `ROADMAP.md` and `plans/*.md` added to protected files table. |
| 6 | Deploy scripts (`setup-user-claude.sh/.ps1`) rebuilt with coaching notes from `shared/claude-shared.md`. |

**Verified on:** macOS. Windows not affected (documentation-only changes; deploy scripts are generated output).

---

## v3.5.1 -- clip2md macOS fixes (2026-02-18)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `clip2md` (bash) crashed with `tr: Illegal byte sequence` on macOS, preventing auto-naming. Root cause: `perl -pe` without `-CSD` flag can't match multi-byte Unicode characters. `\x{00A0}` (NBSP) only replaced the `\xa0` byte, leaving an orphaned `\xc2` that corrupted the output. `\x{202F}` (narrow NBSP) was not matched at all. Fixed by adding `-CSD` (UTF-8 I/O mode) to the perl invocation. |
| 2 | BUG | `clip2md` and `cc` overwrite/init prompts failed in zsh with `read:NNN: -p: no coprocess`. Root cause: `read -rp "prompt"` is bash-only; in zsh `-p` means coprocess. Fixed by splitting into `printf "prompt"` + `read -r answer`, which works in both shells. |

### Documentation

| # | Change |
|---|--------|
| 3 | Added coaching notes to `shared/claude-shared.md`: ask the user for help when the environment is broken instead of brute-forcing workarounds; always `cd` back before deleting temp dirs. |

**Verified on:** macOS (bash -n validated, clip2md auto-name and explicit-name tested end-to-end). Windows not affected (PS1 uses native .NET Unicode and `Read-Host`).

---

## v3.5 -- clip2md AI-Powered Naming & Logging (2026-02-18)

### New features

| # | Change |
|---|--------|
| 1 | **clip2md auto-naming**: Running `clip2md` with no arguments uses the Claude Code CLI (`claude -p`) to generate a descriptive filename and one-line summary. Content-type-aware prompt: emails get `YYMMDD-participant-topic`, articles get `source-topic`, docs get `product-section`. Max 50 chars but compact by default. Writes to hidden temp file, renames on success. Collision avoidance via `-2`, `-3` suffixes. |
| 2 | **clip2md explicit-name improvements**: `clip2md notes` auto-appends `.md`, prompts before overwriting, shows AI summary when claude is available. |
| 3 | **clip2md logging**: All operations log to `clip2md.log` (Windows: `%LOCALAPPDATA%\aitools\`, macOS: `~/Library/Logs/aitools/`). Events: saves, errors, temp file lifecycle, overwrite decisions. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | BUG | `clip2md` (bash) `.md` extension strip was case-sensitive -- `clip2md notes.MD` produced `notes.MD.md`. Fixed with glob character class `%.[mM][dD]`. |

### Implementation details

| # | Detail |
|---|--------|
| 5 | AI helper `_clip2md_ai` sanitizes Claude's response: filename lowercased, non-alnum replaced with hyphens, truncated to 50 chars at word boundary, Windows reserved names prefixed with `clip-`. Summary truncated to 80 chars at word boundary. |
| 6 | PS1 temp file uses `Get-Random` for uniqueness; bash uses `$$-$RANDOM`. Hidden via dot prefix (`.clip2md-<random>.tmp`). Cleanup via `try/finally` (PS1) or explicit error-path removal (bash). |
| 7 | PS1 pipes markdown to `claude -p` directly (accepts potential pipeline encoding mangling since Claude only needs topic understanding, not exact content). File content is written from the pre-pipe `$md` variable. |

**Verified on:** Windows (PS1 validated, auto-name and explicit-name tested end-to-end). macOS tested in v3.5.1.

---

## v3.4.4 -- clip2md clipboard encoding fix (2026-02-17)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `clip2md` (PS1) produced mojibake for em-dashes, curly quotes, and NBSP. Root cause: `[System.Windows.Forms.Clipboard]::GetData("HTML Format")` decodes UTF-8 clipboard bytes as Windows-1252, producing double-encoded characters. Fixed by re-encoding the string back to bytes via Windows-1252, then decoding as UTF-8. |
| 2 | BUG | `clip2md` (PS1) now also strips narrow no-break space (U+202F) alongside regular NBSP (U+00A0). Gmail uses narrow NBSP around time values. |

### Documentation

| # | Change |
|---|--------|
| 3 | Added .NET clipboard encoding gotcha to `.claude/rules/cross-platform.md`. |

**Verified on:** Windows (PS1 validated). macOS not affected (bash clipboard path uses osascript).

---

## v3.4 -- Graceful Tool Addition & Cross-Platform Safety (2026-02-17)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `setup-pandoc.ps1` contained an em-dash (U+2014) in a string literal. PS 5.1 reads BOM-free UTF-8 as Windows-1252, where the em-dash's bytes include `0x94` (right double quotation mark), prematurely terminating the string and causing cascading parse errors. Replaced with `--`. |

### Improvements

| # | Change |
|---|--------|
| 2 | **Pre-validation for setup scripts**: `aitools-install.ps1` now validates PS1 scripts with `[Parser]::ParseFile` before executing. Scripts with parse errors are skipped with a warning instead of failing with cascading errors. `aitools-install.sh` does the same with `bash -n`. |
| 3 | **Pre-validation for deploy configs**: `deploy_configs()` (bash) and `Deploy-Configs` (PS1) in the `aitools` CLI now validate each script before executing, using the same ParseFile/`bash -n` pattern. |
| 4 | **Build-time PS1 validation** (Windows only): `build-deploy.sh` validates all generated `.ps1` deploy scripts with `ParseFile` after building. Catches encoding and syntax errors at build time. |

### Documentation

| # | Change |
|---|--------|
| 5 | Added ASCII-only rule for PS1 executable code to `.claude/rules/cross-platform.md`. |
| 6 | Added pre-validation convention to `.claude/rules/cross-platform.md`. |
| 7 | Added verified-platform convention to release notes (see below). |

### Verified-platform convention

Each release section ends with a verified-platform note:
```
**Verified on:** Windows. macOS untested for items 2, 3, 4.
```

**Verified on:** Windows. macOS untested for items 2, 3, 4.

---

## v3.4.1 -- clip2md NBSP fix (2026-02-17)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `clip2md` (both `.sh` and `.ps1`) now converts non-breaking spaces (U+00A0) to regular spaces. Gmail uses `&nbsp;` extensively; pandoc passes these through as raw NBSP bytes, which render as `??` in terminal output and pollute saved markdown files. |

**Verified on:** Windows (PS1 validated). macOS untested for item 1.

---

## v3.4.2 -- clip2md pipeline encoding fix (2026-02-17)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `clip2md` (PS1) piped pandoc output through PowerShell, which uses the console codepage (not UTF-8). Non-ASCII characters (NBSP, curly quotes, em-dashes) were mangled to `?` (0x3F) before the `-replace` fix could match them. Rewrote to use temp files for pandoc I/O, bypassing the pipeline entirely. Also strips `&nbsp;` entities from HTML before pandoc. |
| 2 | BUG | `clip2md` (bash) now also strips `&nbsp;` entities at the HTML stage before pandoc, as defense in depth. |

### Documentation

| # | Change |
|---|--------|
| 3 | Added PowerShell pipeline encoding gotcha to `.claude/rules/cross-platform.md`. |

**Verified on:** Windows (PS1 validated). macOS untested for item 2.

---

## v3.4.3 -- clip2md path resolution and empty output guard (2026-02-17)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `clip2md` (PS1) wrote output files relative to the .NET working directory (`[Environment]::CurrentDirectory`) instead of PowerShell's `$PWD`. Files ended up in `$HOME` instead of the current directory. Fixed by resolving paths with `$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath()` before calling `[IO.File]::WriteAllText()`. |
| 2 | BUG | `clip2md` (PS1) now shows an error if pandoc produces empty output, instead of silently writing an empty file. |

### Documentation

| # | Change |
|---|--------|
| 3 | Added .NET vs PowerShell working directory gotcha to `.claude/rules/cross-platform.md`. |

**Verified on:** Windows (PS1 validated). macOS not affected (bash CWD tracks correctly).

---

## v3.3 — Pandoc Integration, Tool Lifecycle, PS 5.1 Fix (2026-02-17)

### New features

| # | Change |
|---|--------|
| 1 | **Pandoc integration**: new `setup-pandoc.sh`/`.ps1` setup scripts, `clip2md` alias for clipboard-to-markdown conversion via pandoc. |
| 2 | **Tool lifecycle rules**: added source-of-truth review gate (`.claude/rules/sources-of-truth.md`) and tool lifecycle gate (`.claude/rules/tool-lifecycle.md`) to enforce phased tool adoption. |
| 3 | **Self-update resilience**: `aitools` and `aitools.ps1` now validate syntax (`bash -n` / `[Parser]::ParseFile`) before overwriting the installed copy. If the repo version has parse errors on the current platform, the self-update is skipped with a warning — the working installed copy stays in place. |

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 4 | BUG | `aitools.ps1` path conversion used a `-replace` scriptblock (PowerShell 7+ feature). On Windows PowerShell 5.1, the scriptblock was stringified instead of executed, producing a garbage path that caused `build-deploy.sh` to fail. Replaced with `-match`/`$Matches` which works on all PS versions. |
| 5 | BUG | `clip2md` output now strips Gmail inline styles and empty pandoc attribute blocks (`{...}`) for cleaner markdown. |

### Documentation

| # | Change |
|---|--------|
| 6 | Added release versioning convention to `RELEASE_NOTES.md` and `CLAUDE.md` Key Decisions. |
| 7 | Added PowerShell 5.1 compatibility rule to `.claude/rules/cross-platform.md` — documents minimum PS version target and common PS 7+ gotchas. |

---

## v3.2 — Deploy Script Fixes + Error Tracking (2026-02-16)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | Generated bash deploy scripts now define logging helpers before the OS guard, so `log_error` is available when the guard fires. |
| 2 | BUG | Generated bash deploy scripts log to `~/Library/Logs/aitools/deploy.log` (matching source scripts and `aitools` CLI), not `~/Library/Logs/ai-tooling-deploy.log`. |
| 3 | BUG | `setup-cursor-ide-mcp.ps1` and `setup-user-cursor.ps1` now write BOM-free UTF-8 via `[System.IO.File]::WriteAllText` instead of `Set-Content -Encoding UTF8`. Fixes JSON parsing issues on PowerShell 5.1. |

### Improvements

| # | Severity | Change |
|---|----------|--------|
| 4 | WARNING | `setup-user-mcp` and `setup-cursor-ide-mcp` (both `.sh` and `.ps1`) now track errors and exit with code 1 on failure, matching the pattern used by other setup scripts. |
| 5 | STALE | Fixed drifted line-number reference in `reference/claude-code-windows-shell.md`. |

---

## v3.1 — Cross-Platform Bug Fixes (2026-02-16)

### Bug fixes

| # | Severity | Fix |
|---|----------|-----|
| 1 | BUG | `setup-user-cursor` no longer opens GUI editor or overwrites clipboard during automated deploy (`aitools`/`aitools gitpull`). Interactive behavior preserved when run directly. |
| 2 | BUG | PS1 `Deploy-Configs` no longer double-counts errors or reports false failures from stale `$LASTEXITCODE`. Reset between iterations; `continue` after catch prevents double-increment. |
| 3 | BUG | PS1 `setup-user-mcp.ps1` now unsets `CLAUDECODE` env var before `claude mcp add`, matching the bash version. Fixes failure when run inside a Claude Code session. |
| 4 | BUG | PS1 `aitools.ps1` now converts `$repoPath` to Unix-style path before passing to `bash.exe` for `build-deploy.sh`. Prevents fragile mixed-path parsing in Git Bash. |
| 5 | BUG | `--addmcp`, `--version`, `--help` now work on PowerShell 5.1. PS 5.1 doesn't support `--` prefix; these flags are now detected as positional args and remapped. |
| 6 | WARNING | PS1 self-update now stamps both `aitools.ps1` and bash `aitools`, matching the bash self-update behavior. Prevents stale version stamps. |
| 7 | WARNING | Fixed double-logging in `deploy_configs()`. Child scripts already log to the deploy log via tee/Add-Content; parent now redirects stdout to /dev/null instead of the same file. |
| 8 | WARNING | PS1 scripts now write BOM-free UTF-8 via `[System.IO.File]::WriteAllText` instead of `Set-Content -Encoding UTF8` (which writes BOM on PowerShell 5.1). Affects `setup-user-claude.ps1` and `setup-user-mcp.ps1`. |

### How the interactive gate works

Setup scripts that touch the clipboard or open GUI editors now check whether they're being called interactively:

- **Bash** (`setup-user-cursor.sh`): `[ -t 1 ]` — true when stdout is a terminal, false when redirected by `deploy_configs()`
- **PowerShell** (`setup-user-cursor.ps1`): `$env:AITOOLS_DEPLOY` — set by `deploy_configs()` / `Deploy-Configs` before calling child scripts, cleared after

When non-interactive, clipboard copy and `open`/`Start-Process` are skipped. Running the script directly still triggers both.

---

## v3 — Config Sync, Version Tagging, Config Backups (2026-02-16)

### New command structure

| Command | What it does |
|---------|-------------|
| `aitools` (no args) | Quiet pull + rebuild + deploy all configs. Warns and continues if offline. |
| `aitools gitpull` | Pull + rebuild + deploy + date-formatted changelog + version tag. Clones repo if missing. |
| `aitools install` | Pull + rebuild + install all tools + deploy configs (unchanged). |

**Machine-switching workflow:**
- Arrive at machine → `aitools` (quick sync) or `aitools gitpull` (verbose changelog)
- Full setup → `aitools install`

### Version tagging

`aitools gitpull` creates and pushes a version tag: `v<date>.<session>.0` (e.g., `v2026-02-16.1.0`).
Commits after a tag are shown by `--version` as `2026-02-16.1.3` (3 commits since tag).
Falls back to `YYYY-MM-DD (hash)` when no tags exist.

### Config file backups

Setup scripts now back up files before overwriting. Keeps at most 20 timestamped copies per file.

| File | Backed up by |
|------|-------------|
| `~/.claude/CLAUDE.md` | `setup-user-claude` |
| `~/.cursor/mcp.json` | `setup-cursor-ide-mcp` |

Backup format: `<file>.bak.<ISO-UTC-timestamp>` (e.g., `CLAUDE.md.bak.2026-02-17T023527Z`)

### Cross-platform fix

The bash `aitools` entry point now correctly dispatches to `.ps1` scripts via `powershell.exe` on Windows for all code paths (no-args, gitpull, install). Previously, only the `install` path had this forwarding — the new `deploy_configs()` function was missing it.

Added dispatch rule documentation to user-level CLAUDE.md, project CLAUDE.md, and `.claude/rules/cross-platform.md` to prevent recurrence.

---

## v2 — CLI Subcommands, MCP Restructuring, Full Tool Chain (2026-02-14)

### CLI Subcommands

`aitools` now separates sync from install:

- `aitools` — Pull latest + rebuild deploy scripts + self-update. Does not install.
- `aitools install` — Install/update ALL dev tools and deploy configurations.
- `aitools --addmcp <name...>` — Add MCP servers to the current project.

### Full Tool Chain via `aitools install`

`aitools install` is now the single command that installs and updates everything:

| Tool | Install method |
|------|---------------|
| GitHub CLI (gh) | brew (macOS) / winget (Windows) |
| Node.js | brew (macOS) / winget (Windows) |
| Claude Code CLI | Native installer (auto-updates) / winget (Windows) |
| Vercel CLI | npm install -g vercel |
| Cursor CLI | Official installer |
| ripgrep | brew (macOS) / winget (Windows) |
| Chrome DevTools MCP | Configured at user level |

### MCP Architecture Change

User-level MCP now includes **only chrome-devtools**. Vercel and Webflow are now
added per-project to reduce context bloat (flagged by `claude doctor`).

- **Before**: chrome-devtools, vercel, webflow all at user level
- **After**: chrome-devtools at user level; vercel/webflow at project level via
  `--addmcp`

Legacy user-level vercel/webflow entries are cleaned up on next `aitools install`.

### New: `aitools --addmcp`

Add MCP servers to the current project for all AI tools (Claude Code + Cursor):

    cd ~/repos/my-project
    aitools --addmcp vercel
    aitools --addmcp vercel webflow

Creates/updates `.mcp.json` (Claude Code) and `.cursor/mcp.json` (Cursor).
Merges with existing config — safe to re-run.

Supported servers: `vercel`, `webflow`

### Logging Improvements

All MCP setup scripts now include structured logging:
- macOS: ~/Library/Logs/aitools/deploy.log
- Windows: %LOCALAPPDATA%\aitools\deploy.log

All paths in log output use native OS format.

### Documentation

- New `reference/tool-install-sources.md` — official docs and verified install commands for all managed tools
- Updated `shared/mcp/README.md` — two-tier MCP architecture docs
- Updated `CLAUDE.md` — new CLI usage examples
