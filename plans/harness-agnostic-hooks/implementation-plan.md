# Harness-Agnostic Hooks Implementation Plan (v1.2)

**Intent**: **Purpose**: Give implementation delegates an executable, test-driven task sequence (Waves 0–4, Tasks 1–16) with pinned file boundaries, exact function signatures and types, concrete failing-first tests, and verification commands to implement the harness-agnostic hook architecture specified in `plans/harness-agnostic-hooks/design.md` (v1.2). **Scope**: Task-by-task execution steps, interfaces, review focus tests, Wave 0 pre-flight hygiene, CI/OS-guard updates, multi-harness adapters, PR `#205`-reconciled hook migrations, Superpowers hardening, registration/MDM deduplication, and empirical canaries. NOT the architectural trade-off rationale or cross-harness contract matrix (`plans/harness-agnostic-hooks/design.md`). NOT code changes to `shared/hooks/` or `scripts/` themselves. **Audience**: Future implementation delegates executing tasks via `/delegate` + `superpowers:subagent-driven-development` (or `executing-plans`), independent task reviewers, and the commander (Jose) reviewing the plan.

> **For agentic workers:** REQUIRED SUB-SKILL: Use `/delegate` (aitools — wins on any conflict per D-DEL6) together with `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Every shell command obeys USO simple-Bash rules (no `&&`, `||`, `;`, `$(...)`, backticks); commit with `git commit -F <scratch>/commit-msg.txt`, never `git commit -m` (on Antigravity, omit `Co-Authored-By:` per RFI `1d6c-4`).

**Goal:** Replace the 21 Claude-Code/Grok bash hooks (26 manifest entries post-PR `#205`) with one Python 3.10+ stdlib canonical hook engine behind a multiplexed event dispatcher (`BrokenPipeError`-safe), shared hardened `lstat`/`0700` state helper (`state.py`), thin per-harness adapters (Tier 1: Claude Code, Antigravity, Cursor Agents Window; Tier 2: Grok TUI, Codex CLI, Gemini CLI), manifest v2, and two-stage deterministic deployment from `~/.aitools/hooks/` via unified `setup-user-hooks.*` (`aitools-lib`-backed) + `scripts/register-hooks.py` (absolute non-shim Python, single global Antigravity `hooks.json`) with zero `build-deploy.sh` hook-embedding duplication.

**Architecture:** `deploy-harness.sh/.ps1` deploys `shared/hooks/` as a recursive `tree` into `~/.aitools/hooks/` (with `.aitools-hooks-manifest` and retirement) and puts `ait-harvest.py` and `register-hooks.py` into `~/.aitools/bin/`. Unified `setup-user-hooks.sh/.ps1` reuses PR `#213`'s `aitools-lib` Antigravity helpers (`antigravity_config_dir` / `antigravity_is_installed` & PS1 twins), enforces deterministic ordering (exiting `1` with `write_error` / `Write-AitError` if `~/.aitools/hooks/` is missing), and delegates JSON/manifest registration to `~/.aitools/bin/register-hooks.py`. Each harness's native config (`~/.claude/settings.json`, global `~/.gemini/config/hooks.json` [single target, `RFI 1d6c-19`], `~/.cursor/hooks.json`, etc.) invokes `<abs_python> "<hooks_root>/dispatch.py" --harness <id> --event <native_event> [--group <group>]`, which runs one Python process through a dedup gate (`dedup.py`, checking `CURSOR_PLUGIN_ROOT`/`CURSOR_VERSION`/`CURSOR_PROJECT_DIR`/`GROK_HOOK_EVENT`), ingress adapter -> 11-event `CanonicalEvent`, manifest-filtered hook evaluators (with shared `state.py`) -> merged `HookVerdict`, and strict egress adapter -> exact native wire format and exit code (absorbing `BrokenPipeError`).

**Tech Stack:** Python 3.10+ standard library only (`json`, `re`, `os`, `stat`, `pathlib`, `sqlite3`, `subprocess`, `logging`, `argparse`, `dataclasses`, `unittest`); Bash 3.2+ and PowerShell 7 (`pwsh`) with `aitools-lib.sh/.ps1` for unified OS-guarded setup wrappers; Perl 5 for existing repo checks (`classify-guards.pl`, `check-ci-suites.pl`).

**Spec:** `plans/harness-agnostic-hooks/design.md` (v1.2, 2026-12-11; decisions `HAK-1`..`HAK-12`; ratified commander decisions `Q-HAK-1`..`Q-HAK-4`, `RFI 1d6c-19`; reconciled against merged PRs `#205`/`#211`/`#210`/`#209`/`#212`/`#213` on `origin/main` `aec56be8`).

---

## Global Constraints

Every task's requirements implicitly include every constraint below (verbatim values from `plans/harness-agnostic-hooks/design.md` and aitools rules):

- **Runtime floor**: Python 3.10+ standard library ONLY in `shared/hooks/ait_hooks/`, `shared/hooks/dispatch.py`, and `scripts/register-hooks.py` — zero third-party `pip` dependencies (`HAK-1`).
- **Safe by default (`#196`, P-82)**: Hooks execute ONLY installed code under `~/.aitools/bin/` and `~/.aitools/hooks/`; NEVER resolve or run `$PROJECT_ROOT/scripts/*` (`HAK-6`).
- **Observe-then-enforce rollout (`.claude/rules/hook-rollout.md`)**: Existing Claude Code `PreToolUse` enforcement modes stay unchanged; every newly onboarded harness (`antigravity`, `cursor`, Tier 2) starts every `PreToolUse` check at `"observe"` for 1+ week before graduation (`HAK-11`).
- **Cross-platform parity**: Supported platforms are macOS (Apple Silicon; Intel best-effort), Windows 11, Linux (Ubuntu 24.04 & 22.04); environments `local`, `claude-code-web`, `cursor-cloud` (`reference/cross-platform-detail.md`). Every `scripts/setup-*.sh` has a `.ps1` twin with identical menus, outcomes, and OS guards; Python scripts carry no OS guard (`cross-platform.md:173`).
- **Config write safety (`.claude/rules/config-file-safety.md`)**: Read-then-merge on all harness config files, backup before write (`<file>.bak.<UTC>`, keep 20), post-write JSON and schema validation, preserve unmanaged user hooks.
- **No `build-deploy.sh` duplication (`.claude/rules/deploy-paths.md`)**: Do not add duplicated setup templates to `build-deploy.sh`; Task 13 removes Sections 15–16 heredoc embedding.
- **Unified `aitools-lib`-backed setup wrappers (`Q-HAK-2`, closed 2026-12-10)**: Keep hook registration in unified `scripts/setup-user-hooks.sh/.ps1` refactored around `aitools-lib.sh/.ps1` (and shared `*lib*` files where appropriate) so core `.sh`/`.ps1` logging, menus, error tracking, and end-of-run summarization stay centralized, consistent, and compliant; delegate pure cross-platform JSON/manifest registration to `scripts/register-hooks.py`.
- **Deterministic deployment order — fail fast on missing `~/.aitools/hooks/` (`Q-HAK-4`, closed 2026-12-10)**: Across dev, package, and MDM, `deploy-harness` MUST run before `setup-user-hooks`. If `~/.aitools/hooks/` or `hooks-manifest.json` is absent, `setup-user-hooks.*` records `write_error` / `Write-AitError` and exits `1` (never warns or falls back to an incomplete state).
- **Post-merge baseline (`design.md` §6, `origin/main` `aec56be8`)**:
  - **PR `#205` (`v0.79.0`, merged)**: Preserve all merged & remediated behaviors — 8-event manifest (`SubagentStart`, `PreCompact`, `PostCompact`), 5-event `compaction_handoff.py` + `state.py` (`lstat`/`0700`/`O_EXCL` `B-1`..`B-5`), child-scoped `subagent_skills_list.py` + `~/.gemini/` skill roots, Grok `SessionEnd`/`Stop` filters, `spawn_subagent`/`target_file`/`path` mappings, `Workflow|Execute` matcher + `execute-gbprobe-t3.json`, `ait-harvest.py` nested Grok subagent archival, clean-CWD audit probes, and Grok-gated `PostToolUse` `matcher: ""` delivery.
  - **PR `#211` (`v0.80.0`, merged)**: Wave 0 Task 1 cleans up post-`#211` `scripts/build-deploy.sh` `cursor.cli` spans and dead Step 3 heredoc/here-string in `scripts/setup-user-cursor.{sh,ps1}`.
  - **PR `#210` (`v0.81.0`, merged)**: `reference/tool-ops-grok-build.md` replaced the former Cursor ops doc; Tasks 14 and 16 update `reference/tool-ops-grok-build.md` and cite `/tool-ops` skill.
  - **PR `#212` (`v0.83.0`, merged) & PR `#213` (`v0.84.0`, merged)**: `scripts/setup-antigravity.{sh,ps1}` and `scripts/aitools-lib.{sh,ps1}` 3-state Antigravity helpers (`antigravity_config_dir`, `antigravity_is_installed`, `antigravity_enabled_plugin_info`, `antigravity_reconcile_mcp` and PS1 twins) are already merged; `setup-user-hooks.*` / `register-hooks.py` integrate cleanly alongside them without touching `~/.gemini/config/config.json` or `~/.gemini/config/mcp_config.json`. `scripts/check-path-refs.py` is already wired into `.github/workflows/check.yml:621-623` (`linux` job).
- **Single Antigravity `hooks.json` target (`RFI 1d6c-19`)**: Register Antigravity hooks exclusively in global `~/.gemini/config/hooks.json` via `register-hooks.py`; plugin-root `~/.gemini/config/plugins/aitools/hooks.json` is fallback ONLY if Task 14 live canary fails; NEVER write both files.
- **Superpowers hardening invariants (`HAK-1`)**: (a) `dispatch.py` absorbs `BrokenPipeError` and exits `0` silently; (b) `register-hooks.py` / `setup-user-hooks.*` embed an absolute Python 3.10+ path rejecting `WindowsApps`/`System32`/`Sysnative` shims, verified under `env -i PATH=""`; (c) every adapter unit test asserts strict absence of foreign harness keys; (d) `dedup.py` checks `CURSOR_PLUGIN_ROOT` alongside `CURSOR_VERSION`/`CURSOR_PROJECT_DIR`/`GROK_HOOK_EVENT`.
- **Isolated `HOME` in all tests**: Never run `aitools`, `setup-user-*`, `deploy-harness`, or `build-deploy.sh` against the real `HOME` (`hook-lifecycle.md`).
- **CI suite wiring (`scripts/check-ci-suites.pl`)**: Every new `tests/<dir>/test-*.sh` or `.ps1` must be wired as a single-line `run:` in `.github/workflows/check.yml` for all required OS jobs; every Python test suite under `tests/` must run in `macos`, `linux`, and `windows` CI jobs.
- **Governed data access (`.claude/rules/governed-data-access.md`)**: Non-code docs reference governing skills (`/tool-ops`, `/glossary`, `/incident`, `/tool-registry`, `/frameworks`), never raw `registries/*.json` paths.
- **Simple Bash & commits**: Separate tool calls (no `&&`, `||`, `;`, `$(...)`, backticks); commit via `git commit -F <scratch>/commit-msg.txt`; write all changes as versions (D-DEL5) and list changes old -> new under "Review after" in each PR body.

---

## Review Focus

Six input classes / failure modes implied by the spec that most threaten production users — each pinned by an explicit test in its owning task:

1. **Untrusted repo helper hijacking (`#196`)**: A fixture repository containing a malicious `scripts/ait-harvest.py` or `scripts/harness-db.py` when `SessionStart` or `SessionEnd` fires must NEVER execute the repository's script — only the installed `~/.aitools/bin/` copy runs. *(Pinned in Task 3 `test_resolve_installed_bin_ignores_project_scripts` and Task 9 `test_session_catchup_never_runs_project_script`.)*
2. **Cursor + Claude double-firing & empty-`PATH` shim failures**: When both `~/.claude/settings.json` and `~/.cursor/hooks.json` are deployed and Cursor loads `~/.claude/settings.json` via its default third-party compatibility loader, `--harness claude-code` detects `CURSOR_PLUGIN_ROOT`/`CURSOR_VERSION`/`CURSOR_PROJECT_DIR` + `.deployed-harnesses.json` and returns a clean no-op (`exit 0`, `{}`) so each hook runs once; when `~/.cursor/hooks.json` is NOT deployed, `--harness claude-code` still runs normally under Cursor compat. Registered commands use absolute non-shim Python paths (rejecting `WindowsApps`/`System32`/`Sysnative`) and execute under `env -i PATH=""`. *(Pinned in Task 4 `test_cursor_compat_dedup_matrix` and Task 12 `test_registered_command_runs_under_empty_path`.)*
3. **Antigravity strict protojson, negative-key isolation, single `hooks.json` target & non-zero fail-open trap**: Antigravity `PreToolUse`, `PreInvocation`, and `Stop` responses must ALWAYS exit `0`, emit strictly allowed camelCase protojson keys with **zero foreign keys** (never `additionalContext`, `hookSpecificOutput`, `permission`, `additional_context`, `followup_message`), queue `PreToolUse` observe-mode context into `.pending-context.jsonl` and drain it once on the next `PreInvocation` without infinite re-injection, and gate turn-level notices on `invocationNum == 0`. Antigravity registration writes ONLY global `~/.gemini/config/hooks.json` (`RFI 1d6c-19`, never plugin-root `hooks.json`, never `config.json`/`mcp_config.json`). *(Pinned in Task 5/6/7/15 strict negative-key assertions, Task 6 `test_antigravity_strict_protojson_and_pending_context_drain`, and Task 12 `test_register_antigravity_single_target_never_touches_config_or_mcp`.)*
4. **Windows backslash paths, non-command metadata false positives & Antigravity `grep`/`find` allow guarantee**: `PreToolUse(shell)` whose `toolSummary`/`description` contains `$(foo)` or backticks while `command`/`CommandLine` is `git status` must allow (`exit 0`); `grep` and `find` commands on Antigravity (Incident `#51`, no native `Grep`/`Glob`) must allow (`exit 0`); `PostToolUse(file_write)` receiving `C:\\Users\\a b\\my script.sh` with spaces, quotes, and CRLF must strip `\r`, set executable mode, and update the git index without Perl or `cygpath`. *(Pinned in Task 8 `test_sog_ignores_metadata_subshell`, `test_sog_allows_grep_and_find_on_antigravity`, and `test_sh_file_fixup_windows_backslash_and_spaces`.)*
5. **Corrupt stdin JSON, closed stdout (`BrokenPipeError`), or crashing sibling hook inside multiplexed dispatch**: Truncated/non-UTF-8 stdin, closed stdout pipe (`BrokenPipeError`), or one hook raising `RuntimeError` while a sibling hook in the same `(event, group)` returns `deny` must NEVER crash `dispatch.py` unhandled; errors are logged to `~/.aitools/logs/hook-dispatch.log`, `BrokenPipeError` exits `0` silently, the sibling's `deny` verdict still blocks the tool call, and Antigravity still exits `0` with valid JSON. *(Pinned in Task 3 `test_runtime_handles_corrupt_stdin` and Task 4 `test_multiplex_isolates_crashing_hook_preserves_sibling_deny` + `test_dispatch_broken_pipe_exits_zero_silently`.)*
6. **Child-scoped skill injection, 5-event compaction handoff & hardened `lstat`/`0700` state directory (`PR #205` `B-1`..`B-5`)**: `subagent_skills_list.py` must fire ONLY in child-scoped events (NEVER parent `PreToolUse(subagent)`!) and scan `~/.gemini/` skill roots without UTF-8 mojibake; `compaction_handoff.py` must preserve all 5 events and atomic `O_EXCL` delivery; `ait_hooks/state.py` must reject symlinked, group/world-writable, or foreign-owned state dirs (`os.lstat`) and ignore external paths in `<id>.pending`; Claude Code `PostToolUse` must NOT spawn Python on read-only tools. *(Pinned in Task 3 `test_state_dir_security_invariants`, Task 9 `test_compaction_handoff_five_events_and_security_invariants`, Task 11 `test_subagent_skills_list_child_scoped_and_gemini_roots`, and Task 12 `test_claude_post_tool_use_matcher_gated_to_write_edit`.)*

---

## File Structure

### Created
- `shared/hooks/dispatch.py` — Single CLI entry point invoked by all harnesses (`--harness`, `--event`, `--group` / `--hook`).
- `shared/hooks/ait_hooks/__init__.py` — Package marker + `SCHEMA_VERSION`.
- `shared/hooks/ait_hooks/ir.py` — Typed `CanonicalEvent` (11 `EventType` values + `last_assistant_message`, `stop_reason`, `subagent_context_type`, `compact_trigger`), `HookVerdict`, `Capability`, `EventType`, `Action`, `Mode`, and deterministic `merge_verdicts()`.
- `shared/hooks/ait_hooks/runtime.py` — Safe-by-Default installed-path resolver (`~/.aitools/` only), rotating UTC logger, session-ID-first scratch/telemetry writer, pending-context queue, and per-harness mode lookup.
- `shared/hooks/ait_hooks/state.py` — Unified hardened `lstat`/`0700`/`O_EXCL`/UTF-8-LF temp state-directory helper (`${TMPDIR:-/tmp}/aitools-hooks-<user>/<subdir>/`, 7-day non-symlink pruning) shared by `compaction_handoff.py` and `subagent_skills_list.py` (PR `#205` `B-1`/`B-2` parity).
- `shared/hooks/ait_hooks/dedup.py` — Cross-harness Cursor/Grok/Claude double-execution guard reading `.deployed-harnesses.json` (checks `CURSOR_PLUGIN_ROOT`, `CURSOR_VERSION`, `CURSOR_PROJECT_DIR`, `GROK_HOOK_EVENT`).
- `shared/hooks/ait_hooks/registry.py` — Manifest v2 loader, hook filter, per-hook `try/except` executor (native Python modules + `runner: "subprocess"` fallback).
- `shared/hooks/ait_hooks/adapters/__init__.py` — Adapter registry (`get_adapter(harness_id)`).
- `shared/hooks/ait_hooks/adapters/base.py` — `HarnessAdapter` ABC (`parse_input`, `format_output`, `tool_display_name`, `generate_config`).
- `shared/hooks/ait_hooks/adapters/claude_code.py` — Tier 1 Claude Code adapter
  (`settings.json`).
- `shared/hooks/ait_hooks/adapters/antigravity.py` — Tier 1 Antigravity adapter (`~/.gemini/config/hooks.json`, strict protojson, `PreInvocation` drain).
- `shared/hooks/ait_hooks/adapters/cursor.py` — Tier 1 Cursor Agents Window adapter (`~/.cursor/hooks.json`, `postToolUse` drain).
- `shared/hooks/ait_hooks/adapters/grok_tui.py` — Tier 2 Cursor / Grok Terminal UI adapter (`~/.grok/hooks/aitools.json`).
- `shared/hooks/ait_hooks/adapters/codex.py` — Tier 2 OpenAI Codex CLI adapter (`~/.codex/hooks.json`, `commandWindows`, `/hooks` trust notice).
- `shared/hooks/ait_hooks/adapters/gemini_cli.py` — Tier 2 Gemini CLI adapter (`~/.gemini/settings.json`, ms timeouts, Golden Rule of Silence).
- `shared/hooks/ait_hooks/lib/delegation_scorer.py` — Single-source 8-element delegation-duty scorer + per-element guidance generator.
- `shared/hooks/ait_hooks/lib/transcript_parsers.py` — Pluggable tail parsers (`ClaudeTranscriptParser`, `AntigravityTranscriptParser`).
- `shared/hooks/ait_hooks/hooks/standing_order_guard.py` — Universal shell-hygiene guard (replaces `standing-order-guard.sh`).
- `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py` — Universal glossary access reminder (replaces `glossary-skill-guard.sh`).
- `shared/hooks/ait_hooks/hooks/sh_file_fixup.py` — Universal `.sh` CRLF + chmod + git-index fixup (replaces `sh-file-fixup.sh`).
- `shared/hooks/ait_hooks/hooks/dashboard_serve.py` — Universal `SessionStart` dashboard launcher (replaces `dashboard-serve.sh`).
- `shared/hooks/ait_hooks/hooks/session_start_init.py` — Consolidated `scratch-init` + `harness-db-sessionstart` + `#195` `compact` verification prompt slot.
- `shared/hooks/ait_hooks/hooks/compaction_handoff.py` — Dedicated 5-event compaction handoff (`stop`, `pre_compact`, `post_compact`, `session_start(compact)`, `post_tool_use` [Grok-only]) built on `ait_hooks/state.py` (replaces PR `#205`'s `compaction-handoff.sh`).
- `shared/hooks/ait_hooks/hooks/session_catchup.py` — Installed-only `ait-harvest.py catchup` wrapper.
- `shared/hooks/ait_hooks/hooks/session_archive.py` — Installed-only detached `ait-harvest.py archive` wrapper (preserves Grok `subagentType` skip).
- `shared/hooks/ait_hooks/hooks/harvest_session.py` — Installed-only `ait-harvest.py harvest` wrapper (preserves Grok `subagentType` skip).
- `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` — `SessionEnd` teardown (preserves Grok `subagentType` skip) + lightweight Antigravity `Stop` checkpoint.
- `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` — Cross-harness subagent delegation-duty scorer (Claude `Agent|Task`, Grok `spawn_subagent`, Antigravity `invoke_subagent`, Cursor `Task`, Codex `spawn_agent`).
- `shared/hooks/ait_hooks/hooks/subagent_skills_list.py` — Child-scoped dynamic skills-list injector (`subagent_start` Claude, first child `post_tool_use` Grok, `session_start`/`pre_invocation(0)` Antigravity [canary-gated]) scanning all roots including `~/.gemini/` and `<repo>/.agents/skills`, built on `ait_hooks/state.py` (replaces PR `#205`'s `subagent-skills-list.sh`).
- `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` — Declarative blocked subagent guard (replaces `block-claude-code-guide.sh` + `block-explore-agent.sh`).
- `shared/hooks/ait_hooks/hooks/command_channel_stop.py` — Cross-harness commander-directive `Stop` continuation hook (preserves Grok `stop_reason` filter).
- `shared/hooks/ait_hooks/hooks/intelligence_stop.py` — Cross-harness DB intelligence + transcript telemetry `Stop` hook (preserves Grok `stop_reason` filter).
- `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py` — Registry-driven per-harness verification & audit hook (preserves Grok `subagentType` skip + clean-CWD probe execution).
- `shared/hooks/legacy/workflow-delegation-guard.sh` — Relocated Claude `Workflow` + Grok `Execute` JS lexer (invoked via `runner: "subprocess"`, preserving `Workflow|Execute` matcher + `tests/hooks/fixtures/workflow/execute-gbprobe-t3.json`).
- `scripts/register-hooks.py` — Single cross-platform hook registration, read-then-merge, backup, validation, and `~/.claude/hooks/` migration engine.
- `tests/hooks/test-ait-hooks-core.py`, `tests/hooks/test-ait-hooks-adapters.py`, `tests/hooks/test-ait-hooks-guards.py`, `tests/hooks/test-ait-hooks-lifecycle.py`, `tests/hooks/test-register-hooks.py`, `tests/hooks/test-ait-hooks-tier2.py` — Cross-platform Python `unittest` suites run on all 3 CI OSes.

### Modified
- `shared/hooks/hooks-manifest.json` — Upgraded from `schemaVersion: "1.0"` to `"2.0"`.
- `scripts/ait-harvest.py` — Preserve PR `#205` nested Grok `subagents/<id>/<id>.jsonl` archival + symlink skipping (`:769-856`); add `AntigravityTranscriptArchiver` and implement `archive_cursor_session()` (`:1365-1485`).
- `scripts/deploy-harness.sh` & `scripts/deploy-harness.ps1` — `hooks` layout `flat` -> `tree`, `.aitools-hooks-manifest` + retirement, add `ait-harvest.py` and `register-hooks.py` to `~/.aitools/bin/`.
- `scripts/setup-user-hooks.sh` & `scripts/setup-user-hooks.ps1` — Unified OS-guarded wrappers refactored onto `aitools-lib.sh/.ps1` (reusing PR `#213` `antigravity_config_dir`/`antigravity_is_installed` & PS1 twins) enforcing deterministic `~/.aitools/hooks/` presence (fail exit `1` if missing), resolving absolute non-shim Python, invoking `~/.aitools/bin/register-hooks.py`, and preserving reverse discovery.
- `scripts/build-deploy.sh` & `scripts/setup-user-cursor.sh/.ps1` — Wave 0 Task 1 removes post-PR `#211` obsolete `cursor.cli` spans (`build-deploy.sh:310-314,335-368,373`, `980-1003,1006-1013,1020-1022,1030`, `1044,1047-1054,1060-1062,1070` — preserving `315-334`, `1004-1005`, `1045-1046` and switching `1030`/`1070` to `cursor-body.{sh,ps1}`) and dead Step 3 heredoc/here-string (`setup-user-cursor.sh:196-227`, `.ps1:200-241`); Wave 3 Task 13 removes Sections 15–16 heredoc hook embedding (`1724-1969`), makes `deploy/setup-user-hooks.*` pure extract, and updates preflight (`101-138`) for manifest v2.
- `tests/os-guards/classify-guards.pl` & `.claude/rules/cross-platform.md` — Add `**` glob support (`shared/hooks/**/*.sh`).
- `scripts/check-hook-parity.py`, `scripts/check-pre-commit.sh/.ps1`, `scripts/check-post-push.sh/.ps1`, `scripts/check-script-compliance.sh`, `scripts/check-path-refs.py`, `.github/workflows/check.yml` — Recursive `.sh`/`.py` checks, `.ps1` UTF-8 BOM guard in `check-pre-commit.{sh,ps1}`, manifest v2 parity, CI wiring for all new suites.
- `tests/deploy-harness/test-deploy-harness.sh/.ps1`, `tests/hooks/hook-test-lib.sh`, `tests/hooks/run-hook-tests.sh`, `tests/hooks/test-delegation-duty-guard.sh` — Updated for `tree` layout, `.aitools-hooks-manifest`, Python dispatch, and runner-safe timing calibration (`TIMING_MAX_MS`).
- `.claude/rules/hook-lifecycle.md`, `.claude/rules/hook-rollout.md`, `.claude/rules/deploy-paths.md`, `.claude/rules/managed-file-deployment.md`, `shared/skills/scratch/SKILL.md`, `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`, `reference/tool-ops-claude-code.md` — Updated to match shipped v2.0 hook architecture (Task 16).

### Retired (Deleted in Wave 0 & Wave 3/4)
- Wave 0: `shared/hooks/harness-db-sessionstart.sh.bak.2026-06-21T203304Z`, `shared/hooks/standing-order-guard.sh.bak.2026-06-21T203334Z` (accidental tracked backups).
- Wave 3/4 (after 100% parity verified): all 20 legacy `shared/hooks/*.sh` scripts (18 migrated hooks including PR `#205`'s `compaction-handoff.sh` and `subagent-skills-list.sh`, plus the 2 retired no-op Stop stubs `failure-mode-identity-stop.sh` and `failure-mode-verify-stop.sh` per closed decision `Q-HAK-1`; keeping `shared/hooks/legacy/workflow-delegation-guard.sh`) + `shared/hooks/intelligence-stop.py`.

---

## Wave 0 — Prerequisites, Tracked Cleanup & CI/Check Hardening

### Task 1: Remove tracked `.bak.*` files, fix OS-guard/flat-glob/Python CI gaps, and execute Wave 3 pre-flight hygiene

**Files:**
- Delete: `shared/hooks/harness-db-sessionstart.sh.bak.2026-06-21T203304Z`
- Delete: `shared/hooks/standing-order-guard.sh.bak.2026-06-21T203334Z`
- Modify: `tests/os-guards/classify-guards.pl:67`
- Modify: `.claude/rules/cross-platform.md:164`
- Modify: `scripts/check-pre-commit.sh:121-147,349-452` (add `.ps1` UTF-8 BOM guard + recursive Step 17)
- Modify: `scripts/check-pre-commit.ps1` (add `.ps1` UTF-8 BOM guard parity, Step 17 hook portability, and Step 18 Python syntax parity)
- Modify: `scripts/check-post-push.sh:159-198,308-324`
- Modify: `scripts/check-post-push.ps1:350-375` (recursive Step 14 + Step 17b parity)
- Modify: `scripts/check-script-compliance.sh:313`
- Modify: `scripts/check-path-refs.py:59` *(already wired in `.github/workflows/check.yml:621-623` `linux` job via PR `#213`)*
- Modify: `scripts/build-deploy.sh:310-314,335-368,373,980-1003,1006-1013,1020-1022,1030,1044,1047-1054,1060-1062,1070` & `scripts/setup-user-cursor.sh:196-227` / `.ps1:200-241` (post-PR `#211` `cursor.cli` cleanup + dead Step 3 heredoc/here-string removal, preserving `315-334` `PROFILE_SNAPSHOT` and `1004-1005`/`1045-1046` `extract_between` while switching `1030`/`1070` to `cursor-body.{sh,ps1}`; align `tests/b8-consumers/` & `.claude/rules/deploy-paths.md` if referenced)
- Modify: `tests/hooks/test-delegation-duty-guard.sh:300` (calibrate flaky `TIMING_MAX_MS=100` to documented runner-safe `250 ms` fail bound, matching the `>= 250 ms` FAIL tier of `tests/hooks/test-workflow-delegation-guard.sh:627-662`, with optional `100–249 ms` WARN)
- Modify: `.github/workflows/check.yml:91,579,916` (recursive Windows `bash -n`; recursive `py_compile` over `scripts/` and `shared/hooks/` on all 3 OSes)
- Test: `tests/os-guards/test-os-guards.sh`, `tests/os-guards/test-os-guards.ps1`, `tests/check-pre-commit/test-pre-commit-steps3-10.sh`, `tests/check-pre-commit/test-pre-commit-steps3-10.ps1`, `tests/b8-consumers/test-b8-consumers.sh`, `tests/b8-consumers/test-b8-consumers.ps1`

**Interfaces:**
- Consumes: `.claude/rules/cross-platform.md` "OS guard exemptions" table.
- Produces: `classify-guards.pl` supporting `**` multi-segment globs (`shared/hooks/**/*.sh` -> `exempt`), recursive `.sh`/`.py` checks in all check scripts and CI jobs, `.ps1` UTF-8 BOM guard in `check-pre-commit.{sh,ps1}`, clean `build-deploy.sh` / `setup-user-cursor.*` free of retired `cursor.cli` spans, and flake-free `test-delegation-duty-guard.sh` timing threshold.

- [ ] **Step 1: Write failing OS-guard test case for nested `shared/hooks/sub/nested.sh`**

Add a fixture test in `tests/os-guards/test-os-guards.sh` (and matching case in `tests/os-guards/test-os-guards.ps1`) that feeds `shared/hooks/sub/nested.sh` (with no OS guard) to `perl tests/os-guards/classify-guards.pl` against a temp rules copy containing `` `shared/hooks/**/*.sh` `` and asserts output line `exempt\tshared/hooks/sub/nested.sh\tshared/hooks/**/*.sh`.

- [ ] **Step 2: Run OS-guard suite to verify the new test fails**

Run: `bash tests/os-guards/test-os-guards.sh`
Expected: FAIL reporting `unexempt\tshared/hooks/sub/nested.sh` because `glob2re` at `classify-guards.pl:67` maps `*` to `[^\/]*`.

- [ ] **Step 3: Implement `**` glob support in `tests/os-guards/classify-guards.pl` and update `.claude/rules/cross-platform.md`**

In `classify-guards.pl:67`, update `$glob2re` to replace `\*\*\/` with `(?:.*/)?` and remaining `\*\*` with `.*` before replacing single `\*` with `[^\/]*`. In `.claude/rules/cross-platform.md:164`, update `` `shared/hooks/*.sh` `` to `` `shared/hooks/**/*.sh` ``. Remove the 2 tracked `.bak.*` files via `git rm`.

- [ ] **Step 4: Fix the 7 flat-glob/Python syntax gaps and complete Wave 3 pre-flight hygiene**

Update:
1. `scripts/check-path-refs.py:59`: change `("shared/hooks", "*.sh", False)` to `("shared/hooks", "*.sh", True)` and add `("shared/hooks", "*.py", True)` (note: `.github/workflows/check.yml:621-623` already runs `check-path-refs.py` in the `linux` job since PR `#213`).
2. `scripts/check-pre-commit.sh:121-147,362` & `scripts/check-pre-commit.ps1`:
   - Add a **`.ps1` UTF-8 BOM guard** (checking staged `.ps1` files for leading `\xEF\xBB\xBF` bytes, stripping BOM under `--fix` — preventing Antigravity `edit_file` BOM injection observed on PRs `#211`–`#213`).
   - Replace `for hook in "$hook_dir"/*.sh` with recursive `find "$hook_dir" -type f -name '*.sh' | sort`. Add matching Step 17 (portability) and Step 18 (`py_compile`) to `scripts/check-pre-commit.ps1`.
3. `scripts/check-post-push.sh:165,313` and `.ps1:358`: switch flat `shared/hooks/*.sh` / `Get-ChildItem` to recursive scans (`find` / `Get-ChildItem -Recurse`); add Step 17b parity to `scripts/check-post-push.ps1`.
4. `scripts/check-script-compliance.sh:313`: scan `shared/hooks` recursively for `*.sh`.
5. `.github/workflows/check.yml:91,579,916`: change Windows bash syntax step (`:916`) from `shared/hooks/*.sh` to recursive `git ls-files -- 'shared/hooks/**/*.sh' 'shared/hooks/*.sh'`. Extend macOS (`:91`), Linux (`:579`), and add Windows Python `py_compile` step covering `scripts` and `shared/hooks` recursively.
6. **Post-PR `#211` `cursor.cli` cleanup**: remove ONLY the obsolete `CURSOR_CLI_VIMMODE` / `CURSOR_CLI_MODEL` / `subst_cursor_defaults` spans in `scripts/build-deploy.sh` (`310-314,335-368,373` — **preserving `315-334` `PROFILE_SNAPSHOT`**; `980-1003,1006-1013,1020-1022,1030` — **preserving `1004-1005` `extract_between`** and switching `1030` from `cursor-body-fallback.sh` to `cursor-body.sh`; `1044,1047-1054,1060-1062,1070` — **preserving `1045-1046` `extract_between`** and switching `1070` from `cursor-body-fallback.ps1` to `cursor-body.ps1`) and the dead unexecuted Step 3 heredoc/here-string in `scripts/setup-user-cursor.sh:196-227` and `scripts/setup-user-cursor.ps1:200-241` (updating `tests/b8-consumers/` and `.claude/rules/deploy-paths.md` to match pure-extract `setup-user-cursor.*`).
7. **Timing flake calibration**: update `TIMING_MAX_MS=100` -> `250` in `tests/hooks/test-delegation-duty-guard.sh:300` (with an inline comment documenting the observed `120 ms` loaded macOS CI runner flake and parity with the `>= 250 ms` FAIL tier in `tests/hooks/test-workflow-delegation-guard.sh:627-662`, optionally warning in `100–249 ms`).

- [ ] **Step 5: Run verification suites**

macOS / Linux:
Run: `bash tests/os-guards/test-os-guards.sh`
Run: `bash tests/check-pre-commit/test-pre-commit-steps3-10.sh`
Run: `bash tests/b8-consumers/test-b8-consumers.sh`
Run: `bash tests/hooks/test-delegation-duty-guard.sh`
Run: `python3 scripts/check-path-refs.py`
Run: `bash scripts/check-pre-commit.sh`
Windows (PowerShell):
Run: `pwsh -NoProfile -File tests/os-guards/test-os-guards.ps1`
Run: `pwsh -NoProfile -File tests/check-pre-commit/test-pre-commit-steps3-10.ps1`
Run: `pwsh -NoProfile -File tests/b8-consumers/test-b8-consumers.ps1`
Run: `python scripts/check-path-refs.py`
Run: `pwsh -NoProfile -File scripts/check-pre-commit.ps1`
Expected: PASS on all commands (zero unexempt scripts, zero dead path refs, zero tracked `.bak.*` files, BOM guard test in `test-pre-commit-steps3-10.{sh,ps1}` catches a fixture BOM `.ps1`, `build-deploy.sh` generates `deploy/setup-user-cursor.*` cleanly without `cursor.cli`).

- [ ] **Step 6: Commit**

Write `<scratch>/commit-msg.txt` explaining Wave 0 cleanup & recursive CI hardening, stage ONLY Task 1's modified/deleted paths explicitly (`git add <paths>`, never `git add -A`), then run:
`git commit -F <scratch>/commit-msg.txt`

---

### Task 2: Upgrade `deploy-harness.sh/.ps1` to `tree` hooks layout, `.aitools-hooks-manifest`, and `~/.aitools/bin/ait-harvest.py`

**Files:**
- Modify: `scripts/deploy-harness.sh:321-334,419-784`
- Modify: `scripts/deploy-harness.ps1:285-298,362-787`
- Modify: `tests/deploy-harness/test-deploy-harness.sh`
- Modify: `tests/deploy-harness/test-deploy-harness.ps1`
- Modify: `tests/deploy-harness-mdm/test-deploy-harness-mdm.sh` (and `.ps1`)

**Interfaces:**
- Consumes: `scripts/build-deploy.sh:2060-2098` strict Perl regexes parsing `add_source`/`Add-Source` and `for cli in`/`foreach ($cli in @(...))`.
- Produces: `~/.aitools/hooks/` populated recursively (`layout="tree"` from `shared/hooks` only), `~/.aitools/hooks/.aitools-hooks-manifest` (tracking active + `retired` hook paths), and `~/.aitools/bin/ait-harvest.py` (plus `register-hooks.py` added in Task 12).

- [ ] **Step 1: Write failing tests in `tests/deploy-harness/test-deploy-harness.sh` and `.ps1`**

Replace the legacy flat-skip test assertion with three assertions:
1. A nested file `shared/hooks/ait_hooks/ir.py` is deployed to `$TEST_HOME/.aitools/hooks/ait_hooks/ir.py`.
2. `$TEST_HOME/.aitools/hooks/.aitools-hooks-manifest` records `ait_hooks/ir.py\tshared/hooks` and marks a previously deployed removed file as `retired` on the next run.
3. `$TEST_HOME/.aitools/bin/ait-harvest.py` is deployed alongside `harness-db.py`, `read-session.py`, and `read-session-full.py`.

- [ ] **Step 2: Run deploy-harness tests to verify failure**

Run: `bash tests/deploy-harness/test-deploy-harness.sh`
Expected: FAIL because `deploy-harness.sh:321` uses `flat` (skips `ait_hooks/ir.py`), writes no `.aitools-hooks-manifest`, and omits `ait-harvest.py` from `bin`.

- [ ] **Step 3: Update `scripts/deploy-harness.sh` and `scripts/deploy-harness.ps1`**

1. Change `add_source hooks "shared/hooks" "$REPO_DIR/shared/hooks" "$HARNESS_DIR/hooks" flat` -> `tree` (and remove `.claude/hooks` source line, matching rules & skills 2026-11-06 `shared/`-only rule; preserve exact `add_source`/`Add-Source` syntax so `build-deploy.sh:2060-2085` regexes pass).
2. Add `ait-harvest.py` to the `for cli in` (`.sh:327`) and `foreach ($cli in @(...))` (`.ps1:291`) lists identically.
3. Extend `write_harness_manifest` / `Write-HarnessManifest` to write `$HARNESS_DIR/hooks/.aitools-hooks-manifest` (tracking every relative path deployed under `hooks/` and marking previously tracked paths no longer in `PLAN` as `retired`).
4. Add `.aitools-hooks-manifest` and `.deployed-harnesses.json` to the preserved-scan ignore regex (`.sh:772`, `.ps1:775`).

- [ ] **Step 4: Run deploy-harness and `build-deploy.sh` verification under isolated `HOME`**

Run: `bash tests/deploy-harness/test-deploy-harness.sh`
Run: `bash tests/deploy-harness-mdm/test-deploy-harness-mdm.sh`
Run: `bash scripts/check-pre-push.sh`
Expected: PASS on all three (`build-deploy.sh` regex checks pass and `deploy-harness.payload` unpacks nested hooks cleanly).

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 2 files, run `git commit -F <scratch>/commit-msg.txt`.

---

## Wave 1 — Canonical Hook Engine, Runtime Services & Tier-1 Adapters

### Task 3: Canonical Event/Verdict IR (`ir.py`), Safe-by-Default Runtime (`runtime.py`), and Hardened State Helper (`state.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/__init__.py`
- Create: `shared/hooks/ait_hooks/ir.py`
- Create: `shared/hooks/ait_hooks/runtime.py`
- Create: `shared/hooks/ait_hooks/state.py`
- Test: `tests/hooks/test-ait-hooks-core.py`
- Modify: `.github/workflows/check.yml` (wire `python3 tests/hooks/test-ait-hooks-core.py` / `python tests/hooks/test-ait-hooks-core.py` on macOS, Linux, Windows)

**Interfaces:**
- Consumes: Python 3.10+ stdlib only; `HOME` / `USERPROFILE` / `TMPDIR` / `USER` / `USERNAME` / `LOGNAME` env vars.
- Produces:
  - `ir.py`: `EventType` (`Literal["session_start", "session_end", "subagent_start", "pre_compact", "post_compact", "prompt_submit", "pre_model", "post_model", "pre_tool_use", "post_tool_use", "stop"]` — 11 values), `Capability`, `Action`, `Mode` (`Literal` aliases), frozen dataclasses `CanonicalEvent` (including `last_assistant_message: str = ""`, `stop_reason: str = ""`, `subagent_context_type: str = ""`, `compact_trigger: str = ""`) and `HookVerdict` (including `metadata: dict[str, Any]` default empty dict for adapter hints like `claude_style: "permission_decision"` or `"plain_stdout"`), and `merge_verdicts(verdicts: list[HookVerdict]) -> HookVerdict` (precedence: `deny > ask > continue > allow`; observe-mode `deny` downgraded to `allow` with preserved `context`/`telemetry`/`log_lines`; contexts joined with `\n\n`).
  - `runtime.py`:
    - `RuntimeContext(harness: str, home: Path, hooks_root: Path, bin_root: Path, logs_root: Path, project_root: Path | None, session_dir: Path | None)`
    - `parse_raw_stdin(stream: IO[bytes]) -> tuple[dict[str, Any], str | None]` (UTF-8 `errors="replace"`, never raises on truncated/invalid JSON)
    - `resolve_installed_bin(name: str, ctx: RuntimeContext) -> Path | None` (checks ONLY `ctx.bin_root / name`, NEVER `ctx.project_root / "scripts" / name` — pins **Review Focus #1**)
    - `resolve_session_dir(event: CanonicalEvent, ctx: RuntimeContext) -> Path | None` (session-ID first -> legacy 10-char -> `.current-session` fallback only when `event.session_id == ""`)
    - `emit_telemetry(events: list[dict[str, Any]], ctx: RuntimeContext) -> None` (atomic append to `<session_dir>/events.jsonl`; swallows `OSError` after logging to `hook-dispatch.log`)
    - `log_hook(component: str, level: str, message: str, ctx: RuntimeContext) -> None` (5 MB × 5 rotating `~/.aitools/logs/<component>.log`, UTC Z format `[YYYY-MM-DDTHH:MM:SSZ] [<component>] [<level>] <msg>`)
    - `enqueue_pending_context(text: str, ctx: RuntimeContext, fallback_dir: Path | None = None) -> None` and `drain_pending_context(ctx: RuntimeContext, fallback_dir: Path | None = None) -> list[str]` (atomic rename-then-read-and-unlink on `.pending-context.jsonl` so drained notices never repeat)
  - `state.py` (unifies PR `#205` `B-1`/`B-2` security hardening for `compaction_handoff.py` and `subagent_skills_list.py`):
    - `sanitize_token(raw: str, default: str = "") -> str` (maps chars outside `[A-Za-z0-9._-]` to `_`; rejects `""`, `"."`, `".."` -> `default`)
    - `state_dir_path(subdir: str, tmp_root: Path | None = None) -> Path` (`<tmp>/aitools-hooks-<sanitized_user>/<subdir>`)
    - `dir_is_safe(path: Path) -> bool` and `state_is_safe(state_dir: Path) -> bool` (`os.lstat` on final component only so macOS `/tmp -> private/tmp` stays valid; rejects symlinks, non-dirs, non-effective-UID owners on POSIX, and POSIX group/other bits `st_mode & 0o077 != 0`; validates BOTH parent `aitools-hooks-<user>` and child subdir)
    - `ensure_state_dir(subdir: str, tmp_root: Path | None = None) -> Path` (creates parent then child sequentially with mode `0o700`, verifies `state_is_safe`, raises `PermissionError` if unsafe)
    - `write_atomic(path: Path, data: bytes | str) -> None` (unlinks dangling temp symlink, opens `<path>.tmp.<pid>` with `os.O_WRONLY | os.O_CREAT | os.O_EXCL` mode `0o600`, writes UTF-8 bytes with LF line endings on Windows, `os.replace()` atomically)
    - `claim_exclusive_marker(path: Path) -> bool` (`os.O_WRONLY | os.O_CREAT | os.O_EXCL` mode `0o600`; `True` on create, `False` on `FileExistsError`, re-raises other `OSError`s)
    - `prune_old_files(state_dir: Path, max_age_days: int = 7, suffixes: tuple[str, ...] | None = None) -> list[str]` (skips symlinks `not p.is_symlink()`, unlinks regular files older than `max_age_days`, returns warning strings on failure)

- [ ] **Step 1: Write failing unit tests in `tests/hooks/test-ait-hooks-core.py`**

```python
class TestCoreIRAndRuntime(unittest.TestCase):
    def test_merge_verdicts_precedence_and_observe_downgrade(self) -> None:
        # deny(enforce) beats ask beats continue beats allow; deny(observe) -> allow + preserves context/log_lines
        ...

    def test_canonical_event_has_pr205_events_and_fields(self) -> None:
        # Verify EventType includes subagent_start, pre_compact, post_compact;
        # CanonicalEvent exposes last_assistant_message, stop_reason, subagent_context_type, compact_trigger.
        ...

    def test_resolve_installed_bin_ignores_project_scripts(self) -> None:
        # Review Focus #1 (#196): plant fake <project>/scripts/ait-harvest.py, leave <home>/.aitools/bin empty -> must return None;
        # plant <home>/.aitools/bin/ait-harvest.py -> must return the ~/.aitools/bin path, never the project copy.
        ...

    def test_resolve_session_dir_prefers_event_session_id_over_current_session(self) -> None:
        # Write conflicting .scratch/.current-session pointing at session-other;
        # event.session_id="sess-1234" must resolve to .scratch/session-sess-1234.
        ...

    def test_runtime_handles_corrupt_stdin(self) -> None:
        # Review Focus #5: truncated JSON and raw 0xff bytes return ({}, error_str) without raising.
        ...

    def test_pending_context_enqueue_and_single_drain(self) -> None:
        # Enqueue 2 messages -> first drain returns both in order -> second drain returns [].
        ...

    def test_state_dir_security_invariants(self) -> None:
        # Review Focus #6 (PR #205 B-1/B-2):
        # 1) symlink parent or child dir -> state_is_safe False & ensure_state_dir raises PermissionError.
        # 2) POSIX 0755 dir -> state_is_safe False; 0700 dir -> True.
        # 3) write_atomic writes UTF-8 with LF (never CRLF) and mode 0600 on POSIX; unlinks dangling tmp symlink.
        # 4) claim_exclusive_marker returns True once, False on 2nd call.
        # 5) prune_old_files deletes regular file >7 days old and NEVER follows/deletes a symlink.
        ...
```

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-core.py -v`
Expected: FAIL with `ModuleNotFoundError: No module named 'ait_hooks'`.

- [ ] **Step 3: Implement `shared/hooks/ait_hooks/__init__.py`, `ir.py`, `runtime.py`, and `state.py`**

Implement the exact signatures and invariants in **Interfaces** above. Ensure `resolve_session_dir` and `state.sanitize_token` reject path-traversal characters outside `[A-Za-z0-9._-]` and `"."` / `".."`.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-core.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-core.py -v`
Expected: PASS (all 7+ tests green).

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 3 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 4: Multiplexed Dispatcher (`dispatch.py`), Registry (`registry.py`), and Cursor Self-Dedup (`dedup.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/dedup.py`
- Create: `shared/hooks/ait_hooks/registry.py`
- Create: `shared/hooks/ait_hooks/adapters/__init__.py`
- Create: `shared/hooks/ait_hooks/adapters/base.py`
- Create: `shared/hooks/dispatch.py`
- Modify: `tests/hooks/test-ait-hooks-core.py`

**Interfaces:**
- Consumes: `ir.py` (`CanonicalEvent`, `HookVerdict`, `merge_verdicts`), `runtime.py` (`RuntimeContext`, `parse_raw_stdin`, `emit_telemetry`, `log_hook`).
- Produces:
  - `adapters/base.py`: `HarnessAdapter(ABC)` with `harness_id: str`, `parse_input(raw: dict[str, Any], native_event: str, env: Mapping[str, str]) -> CanonicalEvent`, `format_output(verdict: HookVerdict, event: CanonicalEvent, ctx: RuntimeContext) -> tuple[int, str, str]` (`(exit_code, stdout, stderr)`), `tool_display_name(capability: Capability) -> str`, `generate_config(manifest: dict[str, Any], hooks_root: Path, python_exe: str, platform: str) -> dict[str, Any]`.
  - `dedup.py`: `should_skip_compat_duplicate(harness_id: str, env: Mapping[str, str], hooks_root: Path) -> bool` — returns `True` ONLY when `harness_id == "claude-code"` AND (`env` has non-empty `CURSOR_PLUGIN_ROOT`, `CURSOR_VERSION`, or `CURSOR_PROJECT_DIR` [checked before Claude signals, Superpowers hardening] -> `"cursor"` is in `.deployed-harnesses.json`, OR `env` has non-empty `GROK_HOOK_EVENT` -> `"grok-tui"` is in `.deployed-harnesses.json`).
  - `registry.py`: `load_manifest(hooks_root: Path) -> dict[str, Any]`, `select_hooks(manifest: dict[str, Any], event: CanonicalEvent, group: str | None = None, hook_id: str | None = None) -> list[dict[str, Any]]`, `run_hooks(entries: list[dict[str, Any]], event: CanonicalEvent, ctx: RuntimeContext) -> HookVerdict` (isolates per-hook exceptions, respects `fail_mode: "open" | "closed"`, supports both `module` import and `runner: "subprocess"`).
  - `dispatch.py`: `main(argv: list[str] | None = None) -> int` supporting `--harness <id>`, `--event <native_event>`, `--group <group>`, `--hook <id>`, `--hooks-root <dir>` (default: directory containing `dispatch.py`), `--help`. Wraps final `sys.stdout.write` / `sys.stdout.flush` in `try ... except BrokenPipeError:` (redirecting `sys.stdout` to `os.devnull` and returning `0` silently — Superpowers `#1612`).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-core.py`**

```python
class TestDispatcherAndDedup(unittest.TestCase):
    def test_cursor_compat_dedup_matrix(self) -> None:
        # Review Focus #2:
        # 1) harness=claude-code + CURSOR_VERSION=3.30 + .deployed-harnesses.json=["claude-code","cursor"] -> True (skip)
        # 2) harness=claude-code + CURSOR_PLUGIN_ROOT=/p + .deployed-harnesses.json=["claude-code","cursor"] -> True (skip)
        # 3) harness=claude-code + CURSOR_VERSION=3.30 + .deployed-harnesses.json=["claude-code"] -> False (run)
        # 4) harness=cursor + CURSOR_VERSION=3.30 + both deployed -> False (native runs!)
        # 5) harness=claude-code + GROK_HOOK_EVENT=PreToolUse + grok-tui deployed -> True (skip)
        ...

    def test_multiplex_isolates_crashing_hook_preserves_sibling_deny(self) -> None:
        # Review Focus #5:
        # Hook A raises RuntimeError("boom") (fail_mode="open"); Hook B returns HookVerdict(action="deny", mode="enforce", reason="blocked").
        # run_hooks must log Hook A error to hook-dispatch.log and return action="deny", reason="blocked".
        ...

    def test_fail_closed_hook_converts_crash_to_deny(self) -> None:
        # Hook with fail_mode="closed" raising RuntimeError -> returns action="deny", mode="enforce".
        ...

    def test_dispatch_broken_pipe_exits_zero_silently(self) -> None:
        # Review Focus #5 (Superpowers #1612): simulate BrokenPipeError on stdout write/flush ->
        # dispatch.main() returns 0 with empty stderr and no unhandled traceback.
        ...
```

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-core.py -v`
Expected: FAIL with `ModuleNotFoundError` / `ImportError`.

- [ ] **Step 3: Implement `adapters/base.py`, `adapters/__init__.py`, `dedup.py`, `registry.py`, and `dispatch.py`**

Implement the exact signatures in **Interfaces** above. Add `chmod +x` on `shared/hooks/dispatch.py` and `--help` support per `CLAUDE.md` Code Style Defaults.

- [ ] **Step 4: Run tests to verify pass**

Run: `python3 tests/hooks/test-ait-hooks-core.py -v`
Run: `python3 shared/hooks/dispatch.py --help`
Expected: PASS on all unit tests; `--help` exits 0 and prints usage.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 4 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 5: Claude Code Adapter (`adapters/claude_code.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/adapters/claude_code.py`
- Modify: `shared/hooks/ait_hooks/adapters/__init__.py` (register `"claude-code"`)
- Test: `tests/hooks/test-ait-hooks-adapters.py`
- Modify: `.github/workflows/check.yml` (wire `tests/hooks/test-ait-hooks-adapters.py` on all 3 OSes)

**Interfaces:**
- Consumes: `adapters/base.py` (`HarnessAdapter`), `ir.py`, `runtime.py`.
- Produces: `ClaudeCodeAdapter` handling:
  - Ingress: maps `SessionStart` (`source`), `SessionEnd`, `SubagentStart` (`subagent_start`), `PreCompact` (`pre_compact`, `trigger` else `source` -> `compact_trigger`), `PostCompact` (`post_compact`, `source` -> `compact_trigger`), `PreToolUse`, `PostToolUse`, `Stop` (`stop_hook_active`, `last_assistant_message` else `lastAssistantMessage` -> `last_assistant_message`, `reason` -> `stop_reason`), `UserPromptSubmit`; parses top-level `subagentType` / `subagent_type` (non-empty string only; `null` or `""` -> `""`, PR `#205` `B-5`) -> `subagent_context_type` and `session_id` else `sessionId` else `env.get("GROK_SESSION_ID", "")` (PR `#205` `B-3`); maps tools `Bash|PowerShell` -> `shell` (`tool_input.command`), `Read|read_file` -> `file_read` (`tool_input.file_path` else `tool_input.target_file` else `tool_input.path`), `Write|Edit|write|search_replace` -> `file_write` (`tool_input.file_path` else `tool_input.path`), `Grep|Glob|grep` -> `file_search` (`tool_input.path`), `Agent|Task|spawn_subagent` -> `subagent` (`tool_input.prompt`, `tool_input.subagent_type`), `Workflow|Execute` -> `workflow` (`tool_input.script`, `tool_input.scriptPath`, `tool_input.code`), `mcp__*` -> `mcp`.
  - Egress:
    - `PreToolUse` `deny` (enforce): supports both `exit 2` + stderr (default for shell/delegation parity) and `exit 0` + `hookSpecificOutput.permissionDecision: "deny"` (when `verdict.metadata.get("claude_style") == "permission_decision"`, preserving `block-claude-code-guide` / `block-explore-agent` exact output!).
    - `PreToolUse` / `PostToolUse` / `SubagentStart` observe `context`: `exit 0` + single-line `{"hookSpecificOutput":{"hookEventName":<event>,"additionalContext":<capped 10000 chars>}}` (plus stderr mirror matching existing hooks).
    - `PreCompact`: `exit 0` + plain stdout (`verdict.metadata.get("claude_style") == "plain_stdout"`, `<= 1,500` chars) for summary instructions.
    - `SessionStart`: `exit 0` + plain stdout (or `hookSpecificOutput.additionalContext` JSON when `session_source == "compact"` per `#195` / `compaction_handoff`).
    - `Stop` `continue`: `exit 2` + stderr reason.
  - Config generator: produces `~/.claude/settings.json` `hooks` map grouped by event & matcher, pointing to `<abs_python> "<hooks_root>/dispatch.py" --harness claude-code --event <Event> --group <group>`. Gates `PostToolUse` in `~/.claude/settings.json` to `matcher: "Write|Edit"` (`sh_file_fixup`) — never emitting a blanket `PostToolUse` `matcher: ""` Python dispatch for Claude Code read-only tools! Preserves `Workflow|Execute` matcher for `legacy/workflow-delegation-guard.sh`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-adapters.py`**

Write tests verifying:
1. Ingress parsing for all capabilities including PR `#205` Grok compat keys (`Bash`, `PowerShell`, `Read`, `read_file` [`target_file`], `Write`, `Edit`, `write`/`search_replace` [`path`], `Grep`, `Agent`, `spawn_subagent`, `Workflow`, `Execute` [`code`], `mcp__s__t`), `SessionStart` `source: "compact"`, `SubagentStart`, `PreCompact` (`trigger`/`source`), `PostCompact`, `Stop` (`last_assistant_message`/`lastAssistantMessage`, `reason`), and top-level `subagentType` (non-empty string vs `null`/`""` -> `""`).
2. Egress formatting for `exit 2 + stderr`, `permissionDecision: "deny"`, `additionalContext` (10,000-char cap) on `PreToolUse`/`PostToolUse`/`SubagentStart`/`SessionStart(compact)`, `PreCompact` plain stdout (`<= 1,500` chars), and `Stop` continue (`exit 2`).
3. **Strict negative-key egress assertions (Superpowers hardening)**: parsed Claude Code stdout JSON MUST NOT contain foreign harness keys (`injectSteps`, `permission`, `additional_context`, `followup_message`, `user_message`, `agent_message`).
4. `generate_config()` emits valid `hooks.<Event>[{matcher, hooks: [{type: "command", command, timeout}]}]` with absolute forward-slash paths, keeps `PostToolUse` gated to `Write|Edit` (no `matcher: ""` entry on Claude Code), and keeps `Workflow|Execute` for `legacy/workflow-delegation-guard.sh`.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Expected: FAIL with `KeyError: 'claude-code'` / `ModuleNotFoundError`.

- [ ] **Step 3: Implement `shared/hooks/ait_hooks/adapters/claude_code.py` and register in `adapters/__init__.py`**

Implement `ClaudeCodeAdapter` matching the verified Claude Code v2.1.335 contract in `design.md` §2.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-adapters.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 5 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 6: Antigravity Adapter (`adapters/antigravity.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/adapters/antigravity.py`
- Modify: `shared/hooks/ait_hooks/adapters/__init__.py` (register `"antigravity"`)
- Modify: `tests/hooks/test-ait-hooks-adapters.py`

**Interfaces:**
- Consumes: `adapters/base.py`, `ir.py`, `runtime.py` (`enqueue_pending_context`, `drain_pending_context`).
- Produces: `AntigravityAdapter` handling:
  - Ingress: camelCase protojson (`conversationId` -> `session_id`, `cwd` / `workspacePaths[0]`, `transcriptPath`, `artifactDirectoryPath`, `invocationNum`, `continuationActive`, `fullyIdle`, `toolCall.{id,name,args}`, `error`); maps `run_command` -> `shell` (`args.CommandLine`), `read_file` -> `file_read` (`args.Path`), `write_file|edit_file` -> `file_write` (`args.Path`), `invoke_subagent` -> `subagent` (defensively handles BOTH flat `args.Prompt`/`args.TypeName` AND `args.Subagents[0].Prompt`/`TypeName` per `design.md` §7 unknown #2!), `call_mcp_tool` / `mcp_*` -> `mcp`.
  - Egress (**ALWAYS `exit 0`**, strict camelCase protojson with ZERO unknown keys):
    - `PreToolUse`: `deny` -> `{"decision":"deny","reason":...}`; `ask` -> `{"decision":"ask","reason":...}`; `allow` -> `{"decision":"allow"}` (and if `verdict.context` is non-empty, calls `enqueue_pending_context(verdict.context, ctx, fallback_dir=artifact_scratch)` instead of emitting any unknown stdout key!).
    - `PostToolUse`: returns `{}` (never emits `overwriteResult` until Task 14 canary confirms live support; queues non-empty `verdict.context` to `.pending-context.jsonl`).
    - `SessionStart`: emits `{"injectSteps":[{"systemMessage":{"systemMessage":...}}]}` when `context` is non-empty, else `{}`.
    - `PreInvocation`: drains `.pending-context.jsonl`; emits `injectSteps` ONLY if drained messages or `invocation_num == 0` context is non-empty, else `{}` (no repeated injection on `invocationNum > 0`).
    - `Stop`: `continue` -> `{"decision":"continue","reason":...}` (when `not event.continuation_active`), else `{}`.
  - Config generator: emits Antigravity named-hook map `{"aitools-<group>": {"enabled": true, "PreToolUse": [{"matcher": ..., "hooks": [...]}]}}` for tool events and **flat** handler arrays for `SessionStart`, `PreInvocation`, `Stop` (matching verified `design.md` §2.1 schema quirk!), targeting global `~/.gemini/config/hooks.json` exclusively (`RFI 1d6c-19`, never plugin-root alongside it).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-adapters.py`**

Include `test_antigravity_strict_protojson_and_pending_context_drain` (**Review Focus #3** + Superpowers negative-key hardening):
1. Verify `PreToolUse` deny exits `0` (NEVER `2`) with stdout `{"decision":"deny","reason":"..."}`, allowed keys subset `{"decision","reason","overwrite","permissionOverrides"}`, and **zero foreign keys** (`hookSpecificOutput`, `additionalContext`, `permission`, `additional_context`, `followup_message`, `user_message`, `agent_message`).
2. Verify `PreToolUse` observe-mode `context` exits `0` with `{"decision":"allow"}` (zero `additionalContext` / `hookSpecificOutput` / `injectSteps` key in stdout!) and writes to `.pending-context.jsonl`.
3. Verify subsequent `PreInvocation` (`invocationNum: 1`) drains `.pending-context.jsonl` into `{"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}`, and a second `PreInvocation` (`invocationNum: 2`) returns `{}` (no duplicate injection).
4. Verify `invoke_subagent` parses both flat `{"Prompt": "...", "TypeName": "self"}` and array `{"Subagents": [{"Prompt": "...", "TypeName": "self"}]}`.
5. Verify `Stop` `continue` returns `exit 0` + `{"decision":"continue","reason":"..."}` (zero `followup_message` / `hookSpecificOutput`) when `continuationActive: false`, and `{}` when `continuationActive: true`.
6. Verify `generate_config()` outputs grouped arrays for `PreToolUse`/`PostToolUse` and flat arrays for `SessionStart`/`PreInvocation`/`Stop`.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Expected: FAIL with `KeyError: 'antigravity'`.

- [ ] **Step 3: Implement `shared/hooks/ait_hooks/adapters/antigravity.py` and register in `adapters/__init__.py`**

Implement `AntigravityAdapter` strictly adhering to Antigravity's protojson contract.

- [ ] **Step 4: Run tests to verify pass**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 6 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 7: Cursor Agents Window Adapter (`adapters/cursor.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/adapters/cursor.py`
- Modify: `shared/hooks/ait_hooks/adapters/__init__.py` (register `"cursor"`)
- Modify: `tests/hooks/test-ait-hooks-adapters.py`

**Interfaces:**
- Consumes: `adapters/base.py`, `ir.py`, `runtime.py`.
- Produces: `CursorAdapter` handling:
  - Ingress: snake_case `conversation_id` -> `session_id`, `cwd` / `workspace_roots[0]`, `transcript_path`, `tool_use_id`; maps `preToolUse` (`Shell`, `Read`, `Write`, `Grep`, `Task`, `MCP:*`), `beforeShellExecution` (top-level `command`), `beforeReadFile` (top-level `file_path`), `afterFileEdit` (`file_path`), `postToolUse`, `subagentStart` (`task` -> `prompt`, `subagent_type`), `sessionStart`, `sessionEnd`, `stop`.
  - Egress (valid JSON on EVERY permission hook because malformed JSON fails closed on Cursor even when `failClosed: false`!):
    - `preToolUse` / `beforeShellExecution` / `beforeReadFile`: `deny` -> `exit 0` + `{"permission":"deny","user_message":...,"agent_message":...}`; `allow` -> `exit 0` + `{"permission":"allow"}` (and enqueues observe `context` to `.pending-context.jsonl` because Cursor `preToolUse` lacks `additional_context`).
    - `postToolUse`: drains `.pending-context.jsonl`, joins with any `PostToolUse` context, emits `{"additional_context":...}` (or `{}`).
    - `sessionStart`: emits `{"additional_context":...}` (or `{}`).
    - `stop`: `continue` -> `{"followup_message":...}`, else `{}`.
  - Config generator: emits `{"version": 1, "hooks": {"preToolUse": [...], "postToolUse": [...], "sessionStart": [...], "sessionEnd": [...], "stop": [...]}}` (flat handler objects, NO nested `hooks[]`).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-adapters.py`**

Verify:
1. `preToolUse(Shell)` and `beforeShellExecution` both extract `command`; `subagentStart` extracts `task` and `subagent_type`.
2. `preToolUse` deny emits valid JSON `{"permission":"deny","user_message":...,"agent_message":...}` (`exit 0`); `preToolUse` observe context emits `{"permission":"allow"}` and drains on `postToolUse` as `{"additional_context":...}`.
3. `stop` continue emits `{"followup_message":...}`.
4. **Strict negative-key egress assertions (Superpowers hardening)**: parsed Cursor stdout JSON MUST NOT contain foreign harness keys (`hookSpecificOutput`, `additionalContext`, `injectSteps`, `decision`).
5. `generate_config()` produces `{"version": 1, "hooks": {...}}` with flat handler arrays.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Expected: FAIL with `KeyError: 'cursor'`.

- [ ] **Step 3: Implement `shared/hooks/ait_hooks/adapters/cursor.py` and register in `adapters/__init__.py`**

Implement `CursorAdapter` matching `design.md` §2 (Surface A: Agents Window & Cloud).

- [ ] **Step 4: Run tests to verify pass**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 7 files, run `git commit -F <scratch>/commit-msg.txt`.

---

## Wave 2 — Hook Core Migrations (Strangler-Fig Parity)

### Task 8: Universal `PreToolUse` & `PostToolUse` Hooks (`standing_order_guard`, `glossary_skill_guard`, `sh_file_fixup`)

**Files:**
- Create: `shared/hooks/ait_hooks/hooks/__init__.py`
- Create: `shared/hooks/ait_hooks/hooks/standing_order_guard.py`
- Create: `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`
- Create: `shared/hooks/ait_hooks/hooks/sh_file_fixup.py`
- Test: `tests/hooks/test-ait-hooks-guards.py`
- Modify: `.github/workflows/check.yml` (wire `tests/hooks/test-ait-hooks-guards.py` on all 3 OSes)

**Interfaces:**
- Consumes: `CanonicalEvent`, `HookVerdict`, `RuntimeContext`, `HarnessAdapter.tool_display_name`.
- Produces:
  - `standing_order_guard.evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`: implements all 13 checks (`and`, `or`, `semicolon` with `pwsh`/`powershell`/`perl` exemption, `subshell` `$(`, `backtick`, `scratch` 4+ lines, allowlist, `glob-rm`, standalone `cat`/`head`/`tail`/`awk`, `sed` with single-line `sed -n '<N[,M]>p'` #82 exemption, first-line `echo`/`printf` redirect) — scanning **`event.command` ONLY** (fixing the raw `$INPUT` bug in `standing-order-guard.sh:205-208`), with per-check mode overrides and harness-aware tool names in messages. Explicitly **allows `grep` and `find`** (especially on Antigravity, which lacks native `Grep`/`Glob` tools — Incident `#51`, preserving `standing-order-guard.sh:258-263`).
  - `glossary_skill_guard.evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`: checks `event.file_path` (populated from `file_path` / `target_file` / `path`, PR `#205` parity) matching `*glossary.json` or `*glossary.md`, returns observe `context` directing to `/glossary` skill + `hook_warn` telemetry (`src: "gsg"`).
  - `sh_file_fixup.evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`: resolves `event.file_path` (including PR `#205` `tool_input.path` fallback and relative-path resolution against `event.cwd`), pure-Python CRLF strip (bytes `\r\n` -> `\n`), `os.chmod` `+x` (POSIX), `git ls-files -s` + `git update-index --chmod=+x` (all OSes, shell-quoted remediation on failure), handling Windows `C:\...` backslashes and spaces natively without Perl or `cygpath`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-guards.py`**

Include tests covering:
1. All 13 `standing_order_guard` checks + every exemption (`pwsh -Command 'a; b'`, `perl -e 'a; b'`, `sed -n '60,75p' file`, `git status` allowlist, near-miss `sed -i` / `sed -n 1p file > out` still blocked).
2. **`test_sog_allows_grep_and_find_on_antigravity` (Review Focus #4 / Incident `#51`)**: Antigravity `run_command` payloads `grep -rn foo scripts/` and `find shared/hooks -name '*.sh'` MUST allow (`exit 0`, `{"decision":"allow"}`), while `grep -rn foo && find .` still triggers the `and` check!
3. **`test_sog_ignores_metadata_subshell` (Review Focus #4)**: Antigravity payload `{"toolCall":{"name":"run_command","args":{"CommandLine":"git status","toolSummary":"Check $(branch) and `tag`"}}}` -> MUST allow (`exit 0`, `{"decision":"allow"}`).
4. Cross-harness end-to-end tests piping Claude, Antigravity, and Cursor `git status && git log` payloads through `dispatch.py` and asserting exact native deny wire formats (`exit 2`, `exit 0 + {"decision":"deny"}`, `exit 0 + {"permission":"deny"}`).
5. `glossary_skill_guard` across Claude `Read`/`Grep`, Grok `read_file` (`target_file`), Antigravity `read_file` (`Path`), and Cursor `Read`.
6. **`test_sh_file_fixup_windows_backslash_and_spaces` (Review Focus #4)**: temp git repo with `"my script.sh"` containing CRLF + mode `100644`, invoked with escaped backslash path (plus a relative `tool_input.path` with `cwd`) -> verifies LF bytes, executable bit (POSIX), git index mode `100755`, idempotent 2nd run, and `index.lock` failure message with safe quoting.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Expected: FAIL with `ModuleNotFoundError`.

- [ ] **Step 3: Implement `standing_order_guard.py`, `glossary_skill_guard.py`, and `sh_file_fixup.py`**

Implement each module against `CanonicalEvent` with zero hardcoded harness tool
names.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-guards.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 8 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 9: Consolidated `SessionStart` Hooks & Dedicated 5-Event `compaction_handoff.py` (`session_start_init`, `compaction_handoff`, `dashboard_serve`, `session_catchup`)

**Files:**
- Create: `shared/hooks/ait_hooks/hooks/session_start_init.py`
- Create: `shared/hooks/ait_hooks/hooks/compaction_handoff.py`
- Create: `shared/hooks/ait_hooks/hooks/dashboard_serve.py`
- Create: `shared/hooks/ait_hooks/hooks/session_catchup.py`
- Test: `tests/hooks/test-ait-hooks-lifecycle.py`
- Modify: `.github/workflows/check.yml` (wire `tests/hooks/test-ait-hooks-lifecycle.py` on all 3 OSes)

**Interfaces:**
- Consumes: `CanonicalEvent`, `HookVerdict`, `RuntimeContext`, `runtime.resolve_installed_bin` (ONLY `~/.aitools/bin/`), `state.py` (`ensure_state_dir`, `state_is_safe`, `write_atomic`, `claim_exclusive_marker`, `prune_old_files`).
- Produces:
  - `session_start_init.evaluate(event, ctx, config) -> HookVerdict`: creates `.scratch/session-<safe_id>` (reusing legacy 10-char dir if present, `mktemp` fallback on unsafe/empty ID), counts stale dirs (>24 h), discovers latest dated handoff in `.aitools/channel/handoffs/*.md`, runs `harness-db.py init` + `session start` **ONCE** (eliminating duplicate registration between `scratch-init.sh` and `harness-db-sessionstart.sh`!), appends `Session scratch directory: <dir>` + `This is Session Commander <id[:10]>.`, and keeps the `#195` `event.session_source == "compact"` verification slot decoupled from `compaction_handoff.py` (no duplicate compaction state logic).
  - `compaction_handoff.evaluate(event, ctx, config) -> HookVerdict`: dedicated 5-event module preserving 100% of PR `#205`'s merged & remediated `shared/hooks/compaction-handoff.sh` (`B-1`, `B-3`, `B-5`) using `ait_hooks/state.py` (`compaction/` subdir):
    1. `stop`: acts ONLY when `event.stop_reason in ("", "end_turn")`, `event.subagent_context_type == ""` (explicit `null`/`""` stays main-session, `B-5`!), and `event.last_assistant_message != ""`; saves atomic `0600` `<id>.last-reply.txt` (noting Grok 32,768-char clip); emits NO stdout/stderr decision (`action="allow"`).
    2. `pre_compact`: snapshots `<id>.last-reply.txt` -> `<id>.precompact-reply.txt`, writes `<id>.json` (`session_id`, `harness`, `time`, `trigger`, `transcript_path`, `cwd`, `snapshot`, `reply_saved_at`, `written_by`, `delivered: false`), prunes files >7 days old, emits plain-text summary instructions (`<= 1,500` chars, `metadata={"claude_style": "plain_stdout"}`).
    3. `post_compact`: Grok Build only -> ensures fresh undelivered record (<30 min), removes `<id>.delivered`, writes `<id>.pending` (delivery ALWAYS reads `<state>/<id>.json` directly and NEVER follows external paths inside `<id>.pending` — `B-1`!).
    4. `session_start` (`event.session_source == "compact"`): validates `state_is_safe`, reads fresh (<30 min, undelivered) `<id>.json`, removes `<id>.pending`, marks `<id>.json` `delivered: true` (so a 2nd compaction within 30 min without `PreCompact` creates a fresh record!), emits factual note (`<= 2,000` chars, framed as facts not commands) as `context`.
    5. `post_tool_use` (Grok Build only): validates `state_is_safe` + `<id>.pending` presence, claims `<id>.delivered` via `claim_exclusive_marker` (parallel tool calls deliver once), removes `<id>.pending` + `<id>.delivered` (keeping `<id>.delivered` as duplicate guard if `<id>.pending` unlink fails), marks `<id>.json` `delivered: true`, emits factual note as `context`.
    - Emits `hook_fire` telemetry (`src: "chf"`, `{"event": ..., "harness": ...}`) when acted; exits `0` always.
  - `dashboard_serve.evaluate(event, ctx, config) -> HookVerdict`: invokes installed `aitools dashboard --background --project-root <root>` (never `$PROJECT_ROOT/scripts/generate-dashboard.py`).
  - `session_catchup.evaluate(event, ctx, config) -> HookVerdict`: skips when `AITOOLS_DEPLOY_IN_PROGRESS` is set; calls installed `~/.aitools/bin/ait-harvest.py catchup --deadline 10` ONLY (closing `#196`!).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-lifecycle.py`**

Include:
1. `test_session_start_init_registers_harness_db_once`: fake `~/.aitools/bin/harness-db.py` records invocation count -> asserts `init` called once, `session start` called once, output contains `Session scratch directory:` and `This is Session Commander`.
2. **`test_compaction_handoff_five_events_and_security_invariants` (Review Focus #6 / PR `#205` parity)**:
   - `stop` saves `<id>.last-reply.txt` when `stop_reason` is `""` or `"end_turn"` and `subagent_context_type == ""` (including explicit JSON `null`/`""` -> `B-5`), skips `"shutdown"` and non-empty `subagentType`, produces zero stdout.
   - `pre_compact` snapshots `<id>.precompact-reply.txt`, writes `<id>.json` (`delivered: false`), and emits `<= 1,500`-char plain-stdout summary instructions (`claude_style: "plain_stdout"`).
   - `session_start(compact)` delivers factual `<= 2,000`-char note once, unlinks `<id>.pending`, and marks `<id>.json` `delivered: true` so a 2nd compaction within 30 min without `PreCompact` writes a fresh record.
   - `post_compact` (Grok) writes `<id>.pending`; `post_tool_use` (Grok) delivers once using `O_EXCL` `<id>.delivered`, ignores any arbitrary external path planted inside `<id>.pending` (`B-1`), and refuses symlink/world-writable state dirs.
   - Nested `"session_id"` inside `toolInput`/`toolResult` cannot hijack delivery (`B-3`).
3. **`test_session_catchup_never_runs_project_script` (Review Focus #1 / `#196`)**: plant a trap `<project>/scripts/ait-harvest.py` that writes `HIJACKED` to a marker file; run `session_catchup` with a benign `~/.aitools/bin/ait-harvest.py` -> assert marker file does NOT exist and installed helper ran.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Expected: FAIL with `ModuleNotFoundError`.

- [ ] **Step 3: Implement `session_start_init.py`, `compaction_handoff.py`, `dashboard_serve.py`, and `session_catchup.py`**

Use `runtime.resolve_installed_bin()` and `state.py` exclusively; write `.scratch/.current-session` only for `event.harness == "claude-code"` during strangler-fig transition so Antigravity sessions never clobber a live Claude Code session's `.current-session`.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-lifecycle.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 9 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 10: `SessionEnd` Hooks & Multi-Harness Transcript Archivers (`ait-harvest.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/hooks/session_archive.py`
- Create: `shared/hooks/ait_hooks/hooks/harvest_session.py`
- Create: `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py`
- Modify: `scripts/ait-harvest.py:1365-1485` (preserve PR `#205`'s nested Grok subagent archival & symlink guards in `_archive_subagents()` at `:769-856`; add Antigravity transcript archiver reading `~/.gemini/antigravity*/brain/<id>/.system_generated/logs/transcript.jsonl` + implement `archive_cursor_session` stub for Cursor transcript paths when provided)
- Modify: `tests/hooks/test-ait-hooks-lifecycle.py`
- Modify: `tests/harvest/test-ait-harvest.py`

**Interfaces:**
- Consumes: `runtime.resolve_installed_bin("ait-harvest.py")`, `runtime.resolve_installed_bin("harness-db.py")`.
- Produces:
  - `session_archive.evaluate(event, ctx, config) -> HookVerdict`: skips immediately when `event.subagent_context_type != ""` (PR `#205` Grok child `SessionEnd` filter); spawns detached background `ait-harvest.py archive --session <id> --cwd <cwd> --transcript <path>` from installed `~/.aitools/bin/` (`start_new_session=True` POSIX / `DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP` Windows), immediately returns `allow`.
  - `harvest_session.evaluate(event, ctx, config) -> HookVerdict`: skips immediately when `event.subagent_context_type != ""` (PR `#205` Grok child `SessionEnd` filter); runs synchronous installed `ait-harvest.py harvest --session <id> --cwd <cwd>`.
  - `harness_db_sessionend.evaluate(event, ctx, config) -> HookVerdict`: on `session_end`, skips immediately when `event.subagent_context_type != ""` (PR `#205` Grok child `SessionEnd` filter), else runs `session end`, `process-events`, `ship`, and `export --format json` passing `--project-dir <project_root>` (fixing O7!). On `stop` when `event.harness == "antigravity"` and `event.fully_idle is True`, runs a lightweight non-blocking `process-events --session <id>` checkpoint only (no `session end`, no git/network ship).
  - `ait-harvest.py`: `archive_antigravity_sessions(home, dotprofile, ...)` wired into `catchup()` alongside Claude's `_catchup_archive()` so Antigravity sessions (which have no `SessionEnd`) archive automatically on next `SessionStart` catchup; preserves `_archive_subagents()` nested Grok layout (`subagents/<child id>/<child id>.jsonl` first, nested wins over flat, symlink skip).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-lifecycle.py` and `tests/harvest/test-ait-harvest.py`**

Verify:
1. `session_archive` and `harvest_session` ignore any planted `<project>/scripts/ait-harvest.py` (`#196`) AND skip immediately when `event.subagent_context_type != ""` (PR `#205` Grok child `SessionEnd` parity with `tests/hooks/test-grok-session-events.sh`).
2. `harness_db_sessionend` skips when `event.subagent_context_type != ""`, passes `--project-dir` matching `event.cwd`'s git root even when hook process CWD is `/tmp`; on Antigravity `Stop` with `fully_idle=True`, runs `process-events` only (not `session end`).
3. `ait-harvest.py catchup` archives a fixture Antigravity `brain/<uuid>/.system_generated/logs/transcript.jsonl` into `<dotprofile>/sessions/<project>/`, skips active files (`mtime < 30 min`), and keeps all existing `GrokArchive` nested-subagent + symlink-skip tests green.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Run: `python3 tests/harvest/test-ait-harvest.py`
Expected: FAIL on the new assertions.

- [ ] **Step 3: Implement `session_archive.py`, `harvest_session.py`, `harness_db_sessionend.py`, and `ait-harvest.py` archiver additions**

Preserve all existing `ait-harvest.py` CLI flags and single-flight lock guarantees.

- [ ] **Step 4: Run tests to verify pass**

Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Run: `python3 tests/harvest/test-ait-harvest.py`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 10 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 11: Delegation, Child-Scoped `subagent_skills_list.py`, Blocked Subagent, `Stop` Hooks & Registry-Driven Tool-Ops Audit

**Files:**
- Create: `shared/hooks/ait_hooks/lib/__init__.py`
- Create: `shared/hooks/ait_hooks/lib/delegation_scorer.py`
- Create: `shared/hooks/ait_hooks/lib/transcript_parsers.py`
- Create: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`
- Create: `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`
- Create: `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`
- Create: `shared/hooks/ait_hooks/hooks/command_channel_stop.py`
- Create: `shared/hooks/ait_hooks/hooks/intelligence_stop.py`
- Create: `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py`
- Move: `shared/hooks/workflow-delegation-guard.sh` -> `shared/hooks/legacy/workflow-delegation-guard.sh` (preserve `Workflow|Execute` matcher + `tests/hooks/fixtures/workflow/execute-gbprobe-t3.json` + parity test)
- Modify: `tests/hooks/test-workflow-delegation-guard.sh` (update path to `legacy/workflow-delegation-guard.sh`, keep `execute-gbprobe-t3.json` tests passing, compare scorer parity via `delegation_scorer.py` test)
- Modify: `tests/hooks/test-ait-hooks-guards.py`, `tests/hooks/test-ait-hooks-lifecycle.py`

**Interfaces:**
- Consumes: `CanonicalEvent`, `HookVerdict`, `RuntimeContext`, `state.py` (`ensure_state_dir`, `state_is_safe`, `claim_exclusive_marker`, `prune_old_files`); deployed `~/.aitools/registries/` (for `tool_ops_session_audit.py`).
- Produces:
  - `lib/delegation_scorer.py`: `score_delegation_prompt(prompt: str, max_chars: int = 262144) -> DelegationScore(score: int, total: int, missing: list[str], guidance: str)` — exact 8-element parity with `delegation-duty-guard.sh:210-248` (identity, rules, skills, OL, conflict, WRITE_BLOCKED, access, md-prefix).
  - `delegation_duty_guard.py`: scores `event.prompt` on `capability == "subagent"` across Claude `Agent|Task`, Grok `spawn_subagent` (PR `#205`), Antigravity `invoke_subagent`, Cursor `Task`/`subagentStart`, and Codex `spawn_agent`; emits `delegation` event (`src: "ddg"`, recording `tool: event.native_tool`).
  - `subagent_skills_list.py`: child-scoped dynamic skills-list injector replacing PR `#205`'s `shared/hooks/subagent-skills-list.sh` — **NEVER registered on parent-scoped `PreToolUse(subagent)`!** Fires ONLY on child-scoped events:
    - Claude Code: `event.event == "subagent_start"`.
    - Grok Build: first child `event.event == "post_tool_use"` when `event.subagent_context_type != ""` and `state.claim_exclusive_marker(skills_list_dir / safe_child_id)` succeeds (with 7-day non-symlink pruning via `state.py`, `B-2` parity).
    - Antigravity: `session_start` / `pre_invocation` (`invocation_num == 0`) — gated on Task 14 live canary confirming child firing.
    - Scans skill roots in precedence order (skipping `.` and `.bak.` everywhere; skipping `retired` from `~/.aitools/skills/.aitools-skills-manifest` in user/harness dirs only, never project dirs; skipping project roots when `PROJECT == HOME`; depth `<= 3` for `synced/<id>/<name>/SKILL.md`; UTF-8 safe without mojibake, `B-4` parity):
      1. Project: `<repo>/.claude/skills`, `<repo>/.grok/skills`, `<repo>/.cursor/skills`, `<repo>/.agents/skills`
      2. Claude user (`$HOME/.claude/skills`), aitools harness (`$HOME/.aitools/skills`), Cursor user (`$HOME/.cursor/skills`)
      3. Grok user & bundled (`${GROK_HOME:-$HOME/.grok}/skills`, `.../bundled/skills`)
      4. Antigravity `~/.gemini/` roots: `$HOME/.gemini/config/skills`, `$HOME/.gemini/config/plugins/*/skills` (non-disabled plugins), `$HOME/.gemini/antigravity/builtin/skills`
    - Enforces `<= 9,000`-char budget with `160, 150, ..., 60, 0` description ladder then lowest-precedence drop + closing count, fallback context naming existing dirs on error, `hook_fire` telemetry (`src: "ssl"`), exit `0` always.
  - `blocked_subagent_guard.py`: reads `config["blocked_types"]` (map of `subagent_type -> {reason, src, claude_style: "permission_decision"}`), replacing both `block-claude-code-guide.sh` and `block-explore-agent.sh` with byte-equivalent Claude behavior and declarative extensibility.
  - `command_channel_stop.py`: skips immediately when `event.stop_reason not in ("", "end_turn")` (PR `#205` Grok `"shutdown"`/`"channel_closed"` filter); opens `<project>/.aitools/sessions/<id[:10]>.db` rw, marks pending `commander_directives`/`commander_feedback` as `acknowledged`, returns `HookVerdict(action="continue", reason=...)` (rendered as `exit 2 + stderr` on Claude, `{"decision":"continue"}` on Antigravity, `{"followup_message":...}` on Cursor!).
  - `intelligence_stop.py` + `lib/transcript_parsers.py`: skips immediately when `event.stop_reason not in ("", "end_turn")` (PR `#205` filter); tail-parses Claude JSONL OR Antigravity `transcript.jsonl`, queries session DB ro for new `observations`/`decisions`/`deviations`, returns `HookVerdict(action="continue", reason="[INTEL] ...")`.
  - `tool_ops_session_audit.py`: skips immediately when `event.subagent_context_type != ""` (PR `#205` Grok child `SessionEnd` filter); loads the deployed tool-ops registry under `~/.aitools/registries/` (matching the `/tool-ops` skill schema; programmatic artifact), runs `tools[event.harness].verifications` mock-JSON cases against `dispatch.py` **from a non-git CWD** (e.g. `/` or temp dir, preserving PR `#205` `tool-ops-session-audit.sh:16-19,72,81` so synthetic probes never emit fake `hook_block` events to the repo's `events.jsonl`), and appends JSONL to `~/.aitools/logs/tool-ops-audit.jsonl` (fixing O4!).

- [ ] **Step 1: Write failing parity tests in `tests/hooks/test-ait-hooks-guards.py` and `tests/hooks/test-ait-hooks-lifecycle.py`**

Verify:
1. `score_delegation_prompt` matches all 8/8 and individual missing-element cases from `tests/hooks/test-delegation-duty-guard.sh` (including Grok `spawn_subagent` and Antigravity `invoke_subagent` payloads).
2. **`test_subagent_skills_list_child_scoped_and_gemini_roots` (Review Focus #6 / PR `#205` parity)**:
   - Fires on `subagent_start` (Claude) and first child `post_tool_use` (Grok `subagentType != ""`), is silent on 2nd child `post_tool_use` and on parent `pre_tool_use(subagent)`!
   - Scans `<repo>/.agents/skills`, `~/.gemini/config/skills`, `~/.gemini/config/plugins/<enabled>/skills`, and `~/.gemini/antigravity/builtin/skills` alongside Claude/Grok/Cursor/aitools roots; respects retired manifest in user/harness dirs only; preserves non-ASCII paths without mojibake (`B-4`); obeys 9,000-char budget ladder; rejects symlink/unsafe marker dirs (`B-2`).
3. `blocked_subagent_guard` denies `claude-code-guide` (`src: "bccg"`) and `Explore` (`src: "bea"`) with `permissionDecision: "deny"` on Claude Code and allows `general-purpose`.
4. `command_channel_stop` and `intelligence_stop` skip when `stop_reason == "shutdown"` (PR `#205` parity), and return `action="continue"` on pending SQLite rows when `stop_reason in ("", "end_turn")`, translating to `exit 2` (Claude), `{"decision":"continue"}` (Antigravity), and `{"followup_message":...}` (Cursor).
5. `tool_ops_session_audit` skips when `event.subagent_context_type != ""`, parses `verifications[]` from a fixture deployed tool-ops registry, runs probes from a non-git CWD without writing synthetic `hook_block` events to the repo's `events.jsonl`, and writes to `~/.aitools/logs/tool-ops-audit.jsonl`.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Expected: FAIL with `ModuleNotFoundError`.

- [ ] **Step 3: Implement all Task 11 modules and relocate `workflow-delegation-guard.sh` -> `shared/hooks/legacy/`**

Update `tests/hooks/test-workflow-delegation-guard.sh` to point to `shared/hooks/legacy/workflow-delegation-guard.sh`, verify `tests/hooks/fixtures/workflow/execute-gbprobe-t3.json` continues passing verbatim, and keep a cross-check asserting `delegation_scorer.py` passes every single prompt assertion.

- [ ] **Step 4: Run all Python and bash hook test suites**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Run: `bash tests/hooks/test-workflow-delegation-guard.sh`
Expected: PASS on all three.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 11 files, run `git commit -F <scratch>/commit-msg.txt`.

---

## Wave 3 — Manifest v2, Multi-Harness Registration, Migration & MDM Deduplication

### Task 12: Manifest v2 (`hooks-manifest.json`) and Cross-Platform Registration Engine (`scripts/register-hooks.py`)

**Files:**
- Modify: `shared/hooks/hooks-manifest.json` (upgrade `schemaVersion` `"1.0"` -> `"2.0"`)
- Create: `scripts/register-hooks.py`
- Modify: `scripts/deploy-harness.sh:327` & `scripts/deploy-harness.ps1:291` (add `register-hooks.py` to `~/.aitools/bin/` list identically)
- Test: `tests/hooks/test-register-hooks.py`
- Modify: `.github/workflows/check.yml` (wire `tests/hooks/test-register-hooks.py` on all 3 OSes)

**Interfaces:**
- Consumes: `~/.aitools/hooks/hooks-manifest.json` (v2.0), `ait_hooks.adapters.get_adapter(h).generate_config(...)`.
- Produces:
  - `scripts/register-hooks.py` CLI: `register-hooks.py --hooks-root <dir> --python <exe> [--harnesses auto|csv] [--dry-run] [--summary-file <path>] [--help]`:
    1. Resolves and validates `--python` as an **absolute path** to a real Python 3.10+ interpreter — explicitly rejecting Windows Store/system shims matching `*\WindowsApps\*`, `*\System32\*`, or `*\Sysnative\*` (Superpowers hardening).
    2. Auto-detects enabled Tier-1 harnesses (`claude-code` always; `antigravity` when `~/.gemini/config` exists or `agy` is on `PATH` [matching PR `#213` `antigravity_is_installed`, never creating `~/.gemini/config` when absent]; `cursor` when `~/.cursor` exists) unless `--harnesses` specifies an explicit list.
    3. For each target harness: backs up existing config file (`<file>.bak.<UTC>`, prune > 20), performs read-then-merge replacing only `aitools`-managed hook entries (identified by `dispatch.py` or filenames in `retired[]`) while preserving all user-authored hooks, validates written JSON and required keys. For Antigravity (`RFI 1d6c-19`), writes **exclusively** to global `~/.gemini/config/hooks.json` — NEVER writes `~/.gemini/config/plugins/aitools/hooks.json` alongside it, NEVER touches `~/.gemini/config/config.json` or `~/.gemini/config/mcp_config.json`.
    4. Migrates legacy `~/.claude/hooks/`: backs up and removes ONLY files listed in manifest `retired[]` / `migrated_legacy[]`, preserving all user-created hooks (P-76/P-77).
    5. Writes `~/.aitools/hooks/.deployed-harnesses.json` listing registered harness IDs (consumed by `dedup.py`).
    6. Emits structured JSON summary on stdout (`added`, `updated`, `verified`, `removed`, `preserved`, `warnings`, `errors`, `actions`) for `setup-user-hooks.sh/.ps1` to log through `aitools-lib`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-register-hooks.py`**

Verify under isolated `TEST_HOME`:
1. Fresh install registers Claude Code (`~/.claude/settings.json`), Antigravity (`~/.gemini/config/hooks.json` when `~/.gemini/config` exists), and Cursor (`~/.cursor/hooks.json` when `~/.cursor` exists), and writes `.deployed-harnesses.json`.
2. **`test_register_antigravity_single_target_never_touches_config_or_mcp` (Review Focus #3 / `RFI 1d6c-19`)**: when `~/.gemini/config` exists with pre-existing `config.json` and `mcp_config.json`, `register-hooks.py` writes ONLY `~/.gemini/config/hooks.json`, creates NO `~/.gemini/config/plugins/aitools/hooks.json`, and leaves `config.json` and `mcp_config.json` byte-for-byte unchanged; when `~/.gemini/config` is absent (and no `agy`), does NOT create `~/.gemini/config`.
3. **`test_registered_command_runs_under_empty_path` (Review Focus #2 / Superpowers hardening)**: reject mock `WindowsApps`/`System32`/`Sysnative` Python paths, verify registered command contains absolute Python + absolute `dispatch.py`, and execute the registered command string directly with `env -i PATH=""` (minimal `SYSTEMROOT`-only env on Windows) asserting exit `0`.
4. **`test_claude_post_tool_use_matcher_gated_to_write_edit` (Review Focus #6)**: verify generated `~/.claude/settings.json` has `PostToolUse` ONLY on `matcher: "Write|Edit"` (no `matcher: ""` Python entry on Claude Code), has `SubagentStart`, `PreCompact`, `PostCompact`, `SessionStart(compact)`, and preserves `Workflow|Execute` for `legacy/workflow-delegation-guard.sh`.
5. Read-then-merge preserves a pre-existing user hook in `~/.claude/settings.json`, `~/.gemini/config/hooks.json`, and `~/.cursor/hooks.json`, and creates `<file>.bak.<UTC>` backup before editing.
6. Legacy migration backs up and removes retired/migrated files in `~/.claude/hooks/` while leaving an unmanaged `my-custom-hook.sh` untouched.
7. `--dry-run` writes zero files and prints planned changes.
8. Corrupt JSON in an existing harness config file logs a warning/error instead of silently swallowing it (`config-file-safety.md`).

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-register-hooks.py -v`
Expected: FAIL with `FileNotFoundError` / `ModuleNotFoundError`.

- [ ] **Step 3: Upgrade `shared/hooks/hooks-manifest.json` to v2.0, implement `scripts/register-hooks.py`, and add it to `deploy-harness.*` `bin`**

Verify every `PreToolUse` entry keeps Claude Code's current mode (`standing-order-guard`: `enforce`, `delegation-duty-guard`: `observe`) and sets `"observe"` for `antigravity` and `cursor` (`hook-rollout.md`); register `subagent_skills_list` on child-scoped events ONLY, `compaction_handoff` on its 5 events (with `PostToolUse` `matcher: ""` gated to Grok/Cursor native registrations, not Claude Code), and `legacy/workflow-delegation-guard.sh` on `"Workflow|Execute"`.

- [ ] **Step 4: Wire `tests/hooks/test-register-hooks.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-register-hooks.py -v`
Run: `bash tests/deploy-harness/test-deploy-harness.sh`
Expected: PASS on both.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 12 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 13: Rewire Unified `setup-user-hooks.sh/.ps1` (`aitools-lib`-backed, fail-fast ordering), Delete `build-deploy.sh` Duplication & Upgrade `check-hook-parity.py`

**Files:**
- Modify: `scripts/setup-user-hooks.sh` (unified OS-guarded wrapper refactored onto `aitools-lib.sh` reusing PR `#213`'s `antigravity_config_dir` / `antigravity_is_installed` helpers alongside `setup-antigravity.sh` [PR `#212`], supporting `--harness`, failing exit `1` via `write_error` if `~/.aitools/hooks/` is missing, resolving absolute Python 3.10+, invoking `~/.aitools/bin/register-hooks.py`, keeping reverse discovery, never touching `config.json`/`mcp_config.json`)
- Modify: `scripts/setup-user-hooks.ps1` (unified Windows wrapper refactored onto `aitools-lib.ps1` reusing PR `#213`'s `Get-AntigravityConfigDir` / `Test-AntigravityInstalled` helpers alongside `setup-antigravity.ps1` [PR `#212`], resolving real absolute `python.exe` rejecting `*\WindowsApps\*`, `*\System32\*`, and `*\Sysnative\*` shims, failing exit `1` via `Write-AitError` if `~/.aitools/hooks/` is missing, invoking `register-hooks.py`, keeping reverse discovery)
- Modify: `scripts/build-deploy.sh:101-138,1724-1969` (replace Sections 15–16 heredoc embedding with pure extract; update preflight to validate manifest v2 modules/scripts)
- Modify: `scripts/check-hook-parity.py` (upgrade for manifest v2, verify all modules/scripts exist, verify `register-hooks.py` & `setup-user-hooks.*` are manifest-driven with zero hardcoded hook IDs, verify `build-deploy.sh` has zero literal hook filenames)
- Modify: `scripts/check-post-push.sh:371-403` & `.ps1` (Step 17b validates all deployed harness hook configs in `.deployed-harnesses.json`)
- Modify: `scripts/check-pre-push.sh` & `.ps1` (Step 7 adds `setup-user-hooks --dry-run`)
- Modify: `tests/hookin/test-hookin.sh` & `.ps1`, `tests/profile/test-user-init.sh` & `.ps1` (verify no regressions)
- Modify: `.github/workflows/check.yml:475-487,812,1282-1290` (update `deploy/setup-user-hooks.*` drift exclusion notes)

**Interfaces:**
- Consumes: `~/.aitools/hooks/hooks-manifest.json`, `~/.aitools/bin/register-hooks.py`, `aitools-lib.sh/.ps1` (`logging_init`, `log`, `log_ok`, `write_summary`, `write_warn`, `write_action`, `write_error`, `read_menu_choice`, `backup_file`, `antigravity_config_dir`, `antigravity_is_installed` and their PowerShell twins `Get-AntigravityConfigDir`, `Test-AntigravityInstalled`, etc.).
- Produces: Unified, `aitools-lib`-compliant `setup-user-hooks.sh/.ps1` (`Q-HAK-2`); deterministic-order enforcement exiting `1` with `write_error` / `Write-AitError` if `~/.aitools/hooks/` is absent (`Q-HAK-4`); zero duplicated hook logic in `build-deploy.sh`; upgraded `check-hook-parity.py` passing on manifest v2.

- [ ] **Step 1: Write failing parity and deterministic-order tests**

1. Add a test case in `tests/hooks/test-register-hooks.py` running `python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh` and asserting exit `0`.
2. Add an isolated-`HOME` test verifying `setup-user-hooks.sh` (and `.ps1` twin) records an `ERROR` (`write_error` / `Write-AitError`: `"deploy-harness must run before setup-user-hooks"`), leaves `~/.claude/settings.json` untouched, and **exits `1`** when `~/.aitools/hooks/` is absent (`Q-HAK-4`).

- [ ] **Step 2: Run checks to confirm current `check-hook-parity.py` fails on v2 manifest**

Run: `python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh`
Expected: FAIL (`parity audit error: 'file'` on manifest v2).

- [ ] **Step 3: Refactor unified `setup-user-hooks.sh/.ps1` onto `aitools-lib`, enforce fail-fast ordering, remove Sections 15–16 duplication in `build-deploy.sh`, and upgrade `check-hook-parity.py` + `check-post-push.*` + `check-pre-push.*`**

Keep all central `.sh`/`.ps1` logging, warning/error tracking, interactive menus, Antigravity detection (`antigravity_config_dir` / `antigravity_is_installed` and PS1 twins from PR `#213`), and end-of-run summarization inside `aitools-lib.sh/.ps1` (per `Q-HAK-2`). Ensure `setup-user-hooks.ps1` resolves real absolute Python (`Get-Command python` rejecting `*\WindowsApps\*`, `*\System32\*`, and `*\Sysnative\*` shims) and passes `--python` to `register-hooks.py`. When `~/.aitools/hooks/` or `hooks-manifest.json` is absent, emit `write_error` / `Write-AitError` and exit `1` (`Q-HAK-4`).

- [ ] **Step 4: Run full local verification**

macOS / Linux:
Run: `python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh`
Run: `bash tests/hookin/test-hookin.sh`
Run: `bash scripts/check-script-compliance.sh`
Run: `bash scripts/check-pre-commit.sh`
Run: `bash scripts/check-pre-push.sh`
Windows (PowerShell):
Run: `python scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh`
Run: `pwsh -NoProfile -File tests/hookin/test-hookin.ps1`
Run: `pwsh -NoProfile -File scripts/check-script-compliance.ps1`
Run: `pwsh -NoProfile -File scripts/check-pre-commit.ps1`
Run: `pwsh -NoProfile -File scripts/check-pre-push.ps1`
Expected: PASS on all commands; generated `deploy/setup-user-hooks.ps1` stays well under 200 KB.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 13 files, run `git commit -F <scratch>/commit-msg.txt`.

---

## Wave 4 — Empirical Canaries, Tier-2 Adapters & Observe-to-Enforce Rollout

### Task 14: Live Empirical Canaries (Antigravity & Cursor) and Tool-Ops Reference Updates

**Files:**
- Modify: `shared/hooks/ait_hooks/adapters/antigravity.py` (adjust only if canary falsifies an assumption in `design.md` §7)
- Modify: `shared/hooks/ait_hooks/adapters/cursor.py` (adjust only if canary reveals env-var differences)
- Modify: `reference/tool-ops-antigravity.md` (record verified empirical findings + date)
- Modify: `reference/tool-ops-grok-build.md` (record verified hook & dedup canary)
- Modify: `reference/tool-ops-claude-code.md` (note v2.0 `dispatch.py` entry points)
- Update tool-ops metadata via `/tool-ops` skill (per `shared/rules/tool-ops.md`)

**Interfaces:**
- Consumes: Deployed `~/.aitools/hooks/dispatch.py` and `scripts/register-hooks.py`.
- Produces: Empirical verification evidence settling unknowns #1–#5 in `design.md` §7 (including `RFI 1d6c-19` global `~/.gemini/config/hooks.json` live firing and child `SessionStart`/`PreInvocation(0)` firing for `subagent_skills_list.py`).

- [ ] **Step 1: Run Antigravity global hooks canary (`~/.gemini/config/hooks.json`, `RFI 1d6c-19`)**

With commander authorization (since it touches real `~/.gemini/config/hooks.json`), run a temporary non-blocking logger hook in Antigravity 2.0 covering `SessionStart` (main session AND a fresh `self` subagent), `PreToolUse` (`run_command`, `invoke_subagent`, `run_workflow`), `PostToolUse`, `PreInvocation`, and `Stop`. Capture sanitized payloads to scratch. Only if global `~/.gemini/config/hooks.json` fails to fire, test fallback `~/.gemini/config/plugins/aitools/hooks.json` — and lock `register-hooks.py` to whichever ONE path fires (never write both!).

- [ ] **Step 2: Run Cursor Agents Window dedup canary (`~/.cursor/hooks.json` +
  `~/.claude/settings.json`)**

Verify `CURSOR_PLUGIN_ROOT` / `CURSOR_VERSION` / `CURSOR_PROJECT_DIR` / `GROK_HOOK_EVENT` env vars when Cursor or Grok Build invokes a `~/.claude/settings.json` hook, confirming `dedup.py` prevents double firing.

- [ ] **Step 3: Patch any adapter discrepancies found by canaries and add regression tests**

Add captured payload fixtures to `tests/hooks/test-ait-hooks-adapters.py`; update `antigravity.py` / `cursor.py` / `register-hooks.py` if any field name, `PostToolUse` `overwriteResult`, or `hooks.json` path behavior differed.

- [ ] **Step 4: Record empirical findings in per-tool ops references and via `/tool-ops` skill**

Update `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`, and `/tool-ops` metadata with exact verification date, product version, and observed payloads.

- [ ] **Step 5: Run verification suites and commit**

Run: `python3 tests/hooks/test-ait-hooks-adapters.py -v`
Run: `bash scripts/check-pre-commit.sh`
Expected: PASS. Write `<scratch>/commit-msg.txt`, stage Task 14 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 15: Tier-2 Adapters (`grok_tui.py`, `codex.py`, `gemini_cli.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/adapters/grok_tui.py`
- Create: `shared/hooks/ait_hooks/adapters/codex.py`
- Create: `shared/hooks/ait_hooks/adapters/gemini_cli.py`
- Modify: `shared/hooks/ait_hooks/adapters/__init__.py` (register `"grok-tui"`, `"codex"`, `"gemini-cli"`)
- Test: `tests/hooks/test-ait-hooks-tier2.py`
- Modify: `.github/workflows/check.yml` (wire `tests/hooks/test-ait-hooks-tier2.py` on all 3 OSes)

**Interfaces:**
- Consumes: `adapters/base.py`, `ir.py`, `runtime.py`, `scripts/register-hooks.py`.
- Produces:
  - `GrokTuiAdapter`: camelCase/snake_case stdin (`toolName`/`tool_name`, `toolInput`/`tool_input`, `hookEventName`/`hook_event_name`, `sessionId`/`session_id`, `workspaceRoot`/`cwd`, `subagentType`, `reason`, `lastAssistantMessage`, `source`, `target_file`, `path`, `spawn_subagent`, `Execute` `code`), generates `~/.grok/hooks/aitools.json` (including Grok-only multiplexed `PostToolUse` `matcher: ""` for `subagent_skills_list` + `compaction_handoff`, plus `PreCompact`/`PostCompact` and `Workflow|Execute`), emits `ACTION` reminder for `/hooks-trust` on project hooks.
  - `CodexAdapter`: snake_case stdin (`Bash`, `apply_patch` patch-path parser for `.sh` fixup, `spawn_agent`), generates `~/.codex/hooks.json` wrapped under top-level `"hooks"` with `"commandWindows"` override, emits `ACTION` reminder to run `/hooks` trust review after deploy/update.
  - `GeminiCliAdapter`: snake_case stdin (`BeforeTool`/`AfterTool`/`BeforeAgent`/`AfterAgent`/`SessionStart`/`SessionEnd`, `run_shell_command`/`read_file`/`write_file`/`replace`/`grep_search`/`glob`), generates `~/.gemini/settings.json` with **`timeout` converted to milliseconds (`timeout_sec * 1000`)**, enforces Golden Rule of Silence (strict single-JSON stdout, zero stray text).

- [ ] **Step 1: Write failing unit tests in `tests/hooks/test-ait-hooks-tier2.py`**

Verify:
1. `GeminiCliAdapter.generate_config()` converts `timeout_sec: 10` -> `timeout: 10000` (milliseconds), and `format_output()` emits strictly valid single-line JSON on stdout with zero preamble and **zero foreign keys** (`injectSteps`, `permission`, `additional_context`, `followup_message`).
2. `CodexAdapter.generate_config()` wraps events under top-level `"hooks"`, emits `"commandWindows"`, parses `.sh` file paths from `apply_patch` `tool_input.command`, emits **zero foreign keys** (`injectSteps`, `permission`, `additional_context`), and `register-hooks.py` emits a `/hooks` trust `ACTION`.
3. `GrokTuiAdapter` parses PR `#205` Grok fields (`toolName`/`toolInput`, `subagentType`, `reason`, `lastAssistantMessage`, `source`, `target_file`, `path`, `spawn_subagent`, `Execute` `code`), emits **zero foreign keys** (`injectSteps`, `permission`, `additional_context`), and generates `~/.grok/hooks/aitools.json` with Grok-only multiplexed `PostToolUse` `matcher: ""`.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-tier2.py -v`
Expected: FAIL with `KeyError` / `ModuleNotFoundError`.

- [ ] **Step 3: Implement `grok_tui.py`, `codex.py`, and `gemini_cli.py`, and register in `adapters/__init__.py`**

Keep all three opt-in (`tier: 2`) in `hooks-manifest.json` until live workstation canaries pass.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-tier2.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-tier2.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 15 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 16: Legacy Hook Retirement, Documentation Alignment & Observe-to-Enforce Rollout

**Files:**
- Delete: all 20 legacy `shared/hooks/*.sh` scripts (18 migrated hooks incl. PR `#205`'s `compaction-handoff.sh` and `subagent-skills-list.sh`, plus 2 retired Stop stubs `failure-mode-identity-stop.sh` and `failure-mode-verify-stop.sh` per `Q-HAK-1`; keep `shared/hooks/legacy/workflow-delegation-guard.sh`) and `shared/hooks/intelligence-stop.py`
- Modify: `tests/hooks/hook-test-lib.sh`, `tests/hooks/run-hook-tests.sh`, `tests/hooks/test-hooks-smoke.sh` (update to exercise `dispatch.py` end-to-end across all migrated hooks and include `test-workflow-delegation-guard.sh` in `run-hook-tests.sh`)
- Modify: `.claude/rules/hook-lifecycle.md` (update for `~/.aitools/hooks/` + `.aitools-hooks-manifest` + `register-hooks.py` + retirement)
- Modify: `.claude/rules/hook-rollout.md` (add per-harness mode table and multi-harness observe -> review -> enforce checklist)
- Modify: `.claude/rules/deploy-paths.md` (remove `setup-user-hooks` from duplicated-templates table once Task 13 lands)
- Modify: `.claude/rules/managed-file-deployment.md` (update hooks row for multi-harness `~/.aitools/hooks/` fan-out)
- Modify: `shared/skills/scratch/SKILL.md` & `shared/rules/scratch.md` (fix 10-char session-dir doc drift surfaced in audit O9)
- Modify: `RELEASE_NOTES.md`, `ROADMAP.md`

**Interfaces:**
- Consumes: All Wave 0–4 deliverables green on macOS, Linux, and Windows CI; ratified commander decisions `Q-HAK-1`..`Q-HAK-4` and `RFI 1d6c-19`; post-PR-`#213` `origin/main` baseline (`aec56be8`).
- Produces: Clean single-source hook tree, updated rules/skills/references (listed old -> new under "Review after" per D-DEL5), and 1+ week observe log review checklist before flipping `antigravity` and `cursor` `standing-order-guard` from `"observe"` to `"enforce"`.

- [ ] **Step 1: Verify 100% parity before deleting any legacy `.sh` hook**

Run all existing `tests/hooks/test-*.sh` (including PR `#205`'s `test-compaction-handoff.sh`, `test-subagent-skills-list.sh`, and `test-grok-session-events.sh`) and all new `tests/hooks/test-*.py` suites and verify every legacy behavioral and security case (`B-1`..`B-5`) has a passing equivalent in the Python suites.

- [ ] **Step 2: Delete the migrated legacy `shared/hooks/*.sh` files + `shared/hooks/intelligence-stop.py` and update `tests/hooks/` smoke harness**

Update `tests/hooks/test-hooks-smoke.sh` and `tests/hooks/run-hook-tests.sh` to drive `shared/hooks/dispatch.py` directly (keeping `test-hooks-smoke.sh` cross-platform bash verifying real CLI invocation on macOS, Linux, and Windows Git Bash).

- [ ] **Step 3: Update rules, skills, `ROADMAP.md`, and `RELEASE_NOTES.md`**

Update every doc in **Files** above (no raw `registries/*.json` paths per `governed-data-access.md`; list every rule/skill/intent change old -> new under "Review after" in the PR body per D-DEL5).

- [ ] **Step 4: Run full repo pre-commit, pre-push, compliance, and hook test suites**

Run: `bash tests/hooks/run-hook-tests.sh`
Run: `bash scripts/check-script-compliance.sh`
Run: `bash scripts/check-pre-commit.sh`
Run: `bash scripts/check-pre-push.sh`
Expected: PASS on all four commands.

- [ ] **Step 5: Commit and execute observe -> review -> enforce graduation**

Write `<scratch>/commit-msg.txt`, stage Task 16 files, run `git commit -F <scratch>/commit-msg.txt`. After 1+ week of observe-mode telemetry in `~/.aitools/logs/standing-order-guard.log` on Antigravity and Cursor with zero false positives, open a follow-up PR flipping `"antigravity"` and `"cursor"` from `"observe"` to `"enforce"` in `shared/hooks/hooks-manifest.json` per `.claude/rules/hook-rollout.md`.

---

## Execution Handoff

Plan complete (v1.2) and saved to `plans/harness-agnostic-hooks/implementation-plan.md` (with reconciled architecture & wire-contract spec at `plans/harness-agnostic-hooks/design.md` v1.2). All five architecture decisions (`Q-HAK-1`..`Q-HAK-4`, `RFI 1d6c-19`) are closed, and all prerequisite PRs (`#205` `v0.79.0`, `#211` `v0.80.0`, `#210` `v0.81.0`, `#209` `v0.82.0`, `#212` `v0.83.0`, `#213` `v0.84.0`) are merged on `origin/main` (`aec56be8`). Wave 3 Task 12 can branch directly off `origin/main` and execute Waves 0–4 task-by-task with zero reconciliation drift.

**Recommended execution approach:** **Subagent-driven** (`superpowers:subagent-driven-development` + aitools `/delegate`) — one fresh delegate per task (2–4 files each) with an independent reviewer gate between waves, because the 16 tasks span CI/OS-guard invariants, 6 distinct wire protocols, and security-sensitive deployment scripts (`#196`) where a fresh reviewer per task prevents cross-harness contract drift and catches subtle Windows/protojson regressions immediately.
