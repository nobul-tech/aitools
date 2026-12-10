# Harness-Agnostic Hooks Implementation Plan (v1.1)

**Intent**: **Purpose**: Give implementation delegates an executable, test-driven task sequence (Waves 0–4, Tasks 1–16) with pinned file boundaries, exact function signatures and types, concrete failing-first tests, and verification commands to implement the harness-agnostic hook architecture specified in `plans/harness-agnostic-hooks/design.md` (v1.1). **Scope**: Task-by-task execution steps, interfaces, review focus tests, CI/OS-guard updates, multi-harness adapters, hook migrations, registration/MDM deduplication, parallel-PR coordination rules, and empirical canaries. NOT the architectural trade-off rationale or cross-harness contract matrix (`plans/harness-agnostic-hooks/design.md`). NOT code changes to `shared/hooks/` or `scripts/` themselves. **Audience**: Future implementation delegates executing tasks via `/delegate` + `superpowers:subagent-driven-development` (or `executing-plans`), independent task reviewers, and the commander (Jose) reviewing the plan.

> **For agentic workers:** REQUIRED SUB-SKILL: Use `/delegate` (aitools — wins on any conflict per D-DEL6) together with `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Every shell command obeys USO simple-Bash rules (no `&&`, `||`, `;`, `$(...)`, backticks); commit with `git commit -F <scratch>/commit-msg.txt`, never `git commit -m`.

**Goal:** Replace the Claude-Code-only bash hooks with one Python 3.10+ stdlib canonical hook engine behind a multiplexed event dispatcher, thin per-harness adapters (Tier 1: Claude Code, Antigravity, Cursor Agents Window; Tier 2: Grok TUI, Codex CLI, Gemini CLI), manifest v2, and two-stage deterministic deployment from `~/.aitools/hooks/` via unified `setup-user-hooks.*` (`aitools-lib`-backed) + `scripts/register-hooks.py` with zero `build-deploy.sh` hook-embedding duplication.

**Architecture:** `deploy-harness.sh/.ps1` deploys `shared/hooks/` as a recursive `tree` into `~/.aitools/hooks/` (with `.aitools-hooks-manifest` and retirement) and puts `ait-harvest.py` and `register-hooks.py` into `~/.aitools/bin/`. Unified `setup-user-hooks.sh/.ps1` enforces deterministic ordering (exiting `1` with `write_error` / `Write-AitError` if `~/.aitools/hooks/` is missing) and delegates JSON/manifest registration to `~/.aitools/bin/register-hooks.py`. Each harness's native config (`~/.claude/settings.json`, `~/.gemini/config/hooks.json`, `~/.cursor/hooks.json`, etc.) invokes `~/.aitools/hooks/dispatch.py --harness <id> --event <native_event> [--group <group>]`, which runs one Python process through a dedup gate (`dedup.py`), ingress adapter -> `CanonicalEvent`, manifest-filtered hook evaluators -> merged `HookVerdict`, and egress adapter -> exact native wire format and exit code.

**Tech Stack:** Python 3.10+ standard library only (`json`, `re`, `pathlib`, `sqlite3`, `subprocess`, `logging`, `argparse`, `dataclasses`, `unittest`); Bash 3.2+ and PowerShell 7 (`pwsh`) with `aitools-lib.sh/.ps1` for unified OS-guarded setup wrappers; Perl 5 for existing repo checks (`classify-guards.pl`, `check-ci-suites.pl`).

**Spec:** `plans/harness-agnostic-hooks/design.md` (v1.1, 2026-12-10; decisions `HAK-1`..`HAK-12`; ratified commander decisions `Q-HAK-1`..`Q-HAK-4`, closed 2026-12-10T22:33:29Z).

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
- **Parallel PR rebase & merge dependencies (`design.md` §6)**:
  - **PR #205 (`feature/baf2-6-grok-hooks`)**: Wave 0+ implementation MUST rebase onto `origin/main` after PR #205 merges and add its 2 new hooks (`shared/hooks/compaction-handoff.sh`, `shared/hooks/subagent-skills-list.sh`) and updated manifest/tests into the Wave 2 migration inventory (Tasks 9 and 11).
  - **PR #210 (`docs/baf2-8-grok-build-docs`)**: Replaces `reference/tool-ops-cursor.md` with `reference/tool-ops-grok-build.md`; once PR #210 merges, Tasks 14 and 16 cite `/tool-ops` skill and `reference/tool-ops-grok-build.md`.
- **Isolated `HOME` in all tests**: Never run `aitools`, `setup-user-*`, `deploy-harness`, or `build-deploy.sh` against the real `HOME` (`hook-lifecycle.md`).
- **CI suite wiring (`scripts/check-ci-suites.pl`)**: Every new `tests/<dir>/test-*.sh` or `.ps1` must be wired as a single-line `run:` in `.github/workflows/check.yml` for all required OS jobs; every Python test suite under `tests/` must run in `macos`, `linux`, and `windows` CI jobs.
- **Governed data access (`.claude/rules/governed-data-access.md`)**: Non-code docs reference governing skills (`/tool-ops`, `/glossary`, `/incident`, `/tool-registry`, `/frameworks`), never raw `registries/*.json` paths.
- **Simple Bash & commits**: Separate tool calls (no `&&`, `||`, `;`, `$(...)`, backticks); commit via `git commit -F <scratch>/commit-msg.txt`; write all changes as versions (D-DEL5) and list changes old -> new under "Review after" in each PR body.

---

## Review Focus

Five input classes / failure modes implied by the spec that most threaten production users — each pinned by an explicit test in its owning task:

1. **Untrusted repo helper hijacking (`#196`)**: A fixture repository containing a malicious `scripts/ait-harvest.py` or `scripts/harness-db.py` when `SessionStart` or `SessionEnd` fires must NEVER execute the repository's script — only the installed `~/.aitools/bin/` copy runs. *(Pinned in Task 3 `test_resolve_installed_bin_ignores_project_scripts` and Task 9 `test_session_catchup_never_runs_project_script`.)*
2. **Cursor + Claude double-firing**: When both `~/.claude/settings.json` and `~/.cursor/hooks.json` are deployed and Cursor loads `~/.claude/settings.json` via its default third-party compatibility loader, `--harness claude-code` detects `CURSOR_VERSION` + `.deployed-harnesses.json` and returns a clean no-op (`exit 0`, `{}`) so each hook runs once; when `~/.cursor/hooks.json` is NOT deployed, `--harness claude-code` still runs normally under Cursor compat. *(Pinned in Task 4 `test_cursor_compat_dedup_matrix`.)*
3. **Antigravity strict protojson & non-zero fail-open trap**: Antigravity `PreToolUse`, `PreInvocation`, and `Stop` responses must ALWAYS exit `0`, emit strictly allowed camelCase protojson keys (never `additionalContext` or `hookSpecificOutput`), queue `PreToolUse` observe-mode context into `.pending-context.jsonl` and drain it once on the next `PreInvocation` without infinite re-injection, and gate turn-level notices on `invocationNum == 0`. *(Pinned in Task 6 `test_antigravity_strict_protojson_and_pending_context_drain`.)*
4. **Windows backslash paths & non-command metadata false positives**: `PreToolUse(shell)` whose `toolSummary`/`description` contains `$(foo)` or backticks while `command`/`CommandLine` is `git status` must allow (`exit 0`); `PostToolUse(file_write)` receiving `C:\\Users\\a b\\my script.sh` with spaces, quotes, and CRLF must strip `\r`, set executable mode, and update the git index without Perl or `cygpath`. *(Pinned in Task 8 `test_sog_ignores_metadata_subshell` and `test_sh_file_fixup_windows_backslash_and_spaces`.)*
5. **Corrupt stdin JSON or crashing sibling hook inside multiplexed dispatch**: Truncated/non-UTF-8 stdin or one hook raising `RuntimeError` while a sibling hook in the same `(event, group)` returns `deny` must NEVER crash `dispatch.py` unhandled; the error is logged to `~/.aitools/logs/hook-dispatch.log`, the sibling's `deny` verdict still blocks the tool call, and Antigravity still exits `0` with valid JSON. *(Pinned in Task 3 `test_runtime_handles_corrupt_stdin` and Task 4 `test_multiplex_isolates_crashing_hook_preserves_sibling_deny`.)*

---

## File Structure

### Created
- `shared/hooks/dispatch.py` — Single CLI entry point invoked by all harnesses (`--harness`, `--event`, `--group` / `--hook`).
- `shared/hooks/ait_hooks/__init__.py` — Package marker + `SCHEMA_VERSION`.
- `shared/hooks/ait_hooks/ir.py` — Typed `CanonicalEvent`, `HookVerdict`, `Capability`, `EventType`, `Action`, `Mode`, and deterministic `merge_verdicts()`.
- `shared/hooks/ait_hooks/runtime.py` — Safe-by-Default installed-path resolver (`~/.aitools/` only), rotating UTC logger, session-ID-first scratch/telemetry writer, pending-context queue, and per-harness mode lookup.
- `shared/hooks/ait_hooks/dedup.py` — Cross-harness Cursor/Grok/Claude double-execution guard reading `.deployed-harnesses.json`.
- `shared/hooks/ait_hooks/registry.py` — Manifest v2 loader, hook filter, per-hook `try/except` executor (native Python modules + `runner: "subprocess"` fallback).
- `shared/hooks/ait_hooks/adapters/__init__.py` — Adapter registry (`get_adapter(harness_id)`).
- `shared/hooks/ait_hooks/adapters/base.py` — `HarnessAdapter` ABC (`parse_input`, `format_output`, `tool_display_name`, `generate_config`).
- `shared/hooks/ait_hooks/adapters/claude_code.py` — Tier 1 Claude Code adapter (`settings.json`).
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
- `shared/hooks/ait_hooks/hooks/session_start_init.py` — Consolidated `scratch-init` + `harness-db-sessionstart` + `#195` `compact` prompt hook.
- `shared/hooks/ait_hooks/hooks/session_catchup.py` — Installed-only `ait-harvest.py catchup` wrapper.
- `shared/hooks/ait_hooks/hooks/session_archive.py` — Installed-only detached `ait-harvest.py archive` wrapper.
- `shared/hooks/ait_hooks/hooks/harvest_session.py` — Installed-only `ait-harvest.py harvest` wrapper.
- `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` — `SessionEnd` teardown + lightweight Antigravity `Stop` checkpoint.
- `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` — Cross-harness subagent delegation-duty scorer.
- `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` — Declarative blocked subagent guard (replaces `block-claude-code-guide.sh` + `block-explore-agent.sh`).
- `shared/hooks/ait_hooks/hooks/command_channel_stop.py` — Cross-harness commander-directive `Stop` continuation hook.
- `shared/hooks/ait_hooks/hooks/intelligence_stop.py` — Cross-harness DB intelligence + transcript telemetry `Stop` hook.
- `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py` — Registry-driven per-harness verification & audit hook.
- `shared/hooks/legacy/workflow-delegation-guard.sh` — Relocated Claude-only JS `Workflow` lexer (invoked via `runner: "subprocess"`).
- `scripts/register-hooks.py` — Single cross-platform hook registration, read-then-merge, backup, validation, and `~/.claude/hooks/` migration engine.
- `tests/hooks/test-ait-hooks-core.py`, `tests/hooks/test-ait-hooks-adapters.py`, `tests/hooks/test-ait-hooks-guards.py`, `tests/hooks/test-ait-hooks-lifecycle.py`, `tests/hooks/test-register-hooks.py`, `tests/hooks/test-ait-hooks-tier2.py` — Cross-platform Python `unittest` suites run on all 3 CI OSes.

### Modified
- `shared/hooks/hooks-manifest.json` — Upgraded from `schemaVersion: "1.0"` to `"2.0"`.
- `scripts/ait-harvest.py` — Add `AntigravityTranscriptArchiver` and implement `archive_cursor_session()`.
- `scripts/deploy-harness.sh` & `scripts/deploy-harness.ps1` — `hooks` layout `flat` -> `tree`, `.aitools-hooks-manifest` + retirement, add `ait-harvest.py` and `register-hooks.py` to `~/.aitools/bin/`.
- `scripts/setup-user-hooks.sh` & `scripts/setup-user-hooks.ps1` — Unified OS-guarded wrappers refactored onto `aitools-lib.sh/.ps1` (and shared `*lib*` helpers) enforcing deterministic `~/.aitools/hooks/` presence (fail exit `1` if missing), invoking `~/.aitools/bin/register-hooks.py`, and preserving reverse discovery.
- `scripts/build-deploy.sh` — Remove Sections 15–16 heredoc hook embedding; make `deploy/setup-user-hooks.*` pure extract; update preflight for manifest v2.
- `tests/os-guards/classify-guards.pl` & `.claude/rules/cross-platform.md` — Add `**` glob support (`shared/hooks/**/*.sh`).
- `scripts/check-hook-parity.py`, `scripts/check-pre-commit.sh/.ps1`, `scripts/check-post-push.sh/.ps1`, `scripts/check-script-compliance.sh`, `scripts/check-path-refs.py`, `.github/workflows/check.yml` — Recursive `.sh`/`.py` checks, manifest v2 parity, CI wiring for all new suites.
- `tests/deploy-harness/test-deploy-harness.sh/.ps1`, `tests/hooks/hook-test-lib.sh`, `tests/hooks/run-hook-tests.sh` — Updated for `tree` layout, `.aitools-hooks-manifest`, and Python dispatch.
- `.claude/rules/hook-lifecycle.md`, `.claude/rules/hook-rollout.md`, `.claude/rules/deploy-paths.md`, `.claude/rules/managed-file-deployment.md`, `shared/skills/scratch/SKILL.md`, `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md` *(replaces `reference/tool-ops-cursor.md` once PR #210 merges)*, `reference/tool-ops-claude-code.md` — Updated to match shipped v2.0 hook architecture (Task 16).

### Retired (Deleted in Wave 0 & Wave 3/4)
- Wave 0: `shared/hooks/harness-db-sessionstart.sh.bak.2026-06-21T203304Z`, `shared/hooks/standing-order-guard.sh.bak.2026-06-21T203334Z` (accidental tracked backups).
- Wave 3/4 (after 100% parity verified): the migrated legacy `shared/hooks/*.sh` scripts (the 18 existing hooks + PR #205's `compaction-handoff.sh` and `subagent-skills-list.sh` once migrated) + `shared/hooks/intelligence-stop.py` (with `failure-mode-identity-stop.sh` and `failure-mode-verify-stop.sh` retired per closed decision `Q-HAK-1`).

---

## Wave 0 — Prerequisites, Tracked Cleanup & CI/Check Hardening

### Task 1: Remove tracked `.bak.*` files and fix OS-guard, flat-glob, and Python CI gaps

**Files:**
- Delete: `shared/hooks/harness-db-sessionstart.sh.bak.2026-06-21T203304Z`
- Delete: `shared/hooks/standing-order-guard.sh.bak.2026-06-21T203334Z`
- Modify: `tests/os-guards/classify-guards.pl:67`
- Modify: `.claude/rules/cross-platform.md:164`
- Modify: `scripts/check-pre-commit.sh:349-452`
- Modify: `scripts/check-pre-commit.ps1` (add Step 17 hook portability & Step 18 Python syntax parity)
- Modify: `scripts/check-post-push.sh:159-198,308-324`
- Modify: `scripts/check-post-push.ps1:350-375` (recursive Step 14 + Step 17b parity)
- Modify: `scripts/check-script-compliance.sh:313`
- Modify: `scripts/check-path-refs.py:59`
- Modify: `.github/workflows/check.yml:89,529,840` (recursive Windows `bash -n`; recursive `py_compile` over `scripts/` and `shared/hooks/` on all 3 OSes)
- Test: `tests/os-guards/test-os-guards.sh`, `tests/os-guards/test-os-guards.ps1`

**Interfaces:**
- Consumes: `.claude/rules/cross-platform.md` "OS guard exemptions" table.
- Produces: `classify-guards.pl` supporting `**` multi-segment globs (`shared/hooks/**/*.sh` -> `exempt`), plus recursive `.sh`/`.py` checks in all check scripts and CI jobs.

- [ ] **Step 1: Write failing OS-guard test case for nested `shared/hooks/sub/nested.sh`**

Add a fixture test in `tests/os-guards/test-os-guards.sh` (and matching case in `tests/os-guards/test-os-guards.ps1`) that feeds `shared/hooks/sub/nested.sh` (with no OS guard) to `perl tests/os-guards/classify-guards.pl` against a temp rules copy containing `` `shared/hooks/**/*.sh` `` and asserts output line `exempt\tshared/hooks/sub/nested.sh\tshared/hooks/**/*.sh`.

- [ ] **Step 2: Run OS-guard suite to verify the new test fails**

Run: `bash tests/os-guards/test-os-guards.sh`
Expected: FAIL reporting `unexempt\tshared/hooks/sub/nested.sh` because `glob2re` at `classify-guards.pl:67` maps `*` to `[^\/]*`.

- [ ] **Step 3: Implement `**` glob support in `tests/os-guards/classify-guards.pl` and update `.claude/rules/cross-platform.md`**

In `classify-guards.pl:67`, update `$glob2re` to replace `\*\*\/` with `(?:.*/)?` and remaining `\*\*` with `.*` before replacing single `\*` with `[^\/]*`. In `.claude/rules/cross-platform.md:164`, update `` `shared/hooks/*.sh` `` to `` `shared/hooks/**/*.sh` ``. Remove the 2 tracked `.bak.*` files via `git rm`.

- [ ] **Step 4: Fix the 7 flat-glob and Python syntax gaps across check scripts and `.github/workflows/check.yml`**

Update:
1. `scripts/check-path-refs.py:59`: change `("shared/hooks", "*.sh", False)` to `("shared/hooks", "*.sh", True)` and add `("shared/hooks", "*.py", True)`.
2. `scripts/check-pre-commit.sh:362`: replace `for hook in "$hook_dir"/*.sh` with recursive `find "$hook_dir" -type f -name '*.sh' | sort`. Add matching Step 17 (portability) and Step 18 (`py_compile`) to `scripts/check-pre-commit.ps1`.
3. `scripts/check-post-push.sh:165,313` and `.ps1:358`: switch flat `shared/hooks/*.sh` / `Get-ChildItem` to recursive scans (`find` / `Get-ChildItem -Recurse`); add Step 17b parity to `scripts/check-post-push.ps1`.
4. `scripts/check-script-compliance.sh:313`: scan `shared/hooks` recursively for `*.sh`.
5. `.github/workflows/check.yml:840`: change Windows bash syntax step from `shared/hooks/*.sh` to recursive `git ls-files -- 'shared/hooks/**/*.sh' 'shared/hooks/*.sh'`. Extend macOS (`:89`), Linux (`:529`), and add Windows Python `py_compile` step covering `scripts` and `shared/hooks` recursively.

- [ ] **Step 5: Run verification suites**

macOS / Linux:
Run: `bash tests/os-guards/test-os-guards.sh`
Run: `python3 scripts/check-path-refs.py`
Run: `bash scripts/check-pre-commit.sh`
Windows (PowerShell):
Run: `pwsh -NoProfile -File tests/os-guards/test-os-guards.ps1`
Run: `python scripts/check-path-refs.py`
Run: `pwsh -NoProfile -File scripts/check-pre-commit.ps1`
Expected: PASS on all commands (zero unexempt scripts, zero dead path refs, zero tracked `.bak.*` files).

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
- Consumes: `scripts/build-deploy.sh:2035-2073` strict Perl regexes parsing `add_source`/`Add-Source` and `for cli in`/`foreach ($cli in @(...))`.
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

1. Change `add_source hooks "shared/hooks" "$REPO_DIR/shared/hooks" "$HARNESS_DIR/hooks" flat` -> `tree` (and remove `.claude/hooks` source line, matching rules & skills 2026-11-06 `shared/`-only rule; preserve exact `add_source`/`Add-Source` syntax so `build-deploy.sh:2035-2060` regexes pass).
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

### Task 3: Canonical Event/Verdict IR (`ir.py`) and Safe-by-Default Runtime (`runtime.py`)

**Files:**
- Create: `shared/hooks/ait_hooks/__init__.py`
- Create: `shared/hooks/ait_hooks/ir.py`
- Create: `shared/hooks/ait_hooks/runtime.py`
- Test: `tests/hooks/test-ait-hooks-core.py`
- Modify: `.github/workflows/check.yml` (wire `python3 tests/hooks/test-ait-hooks-core.py` / `python tests/hooks/test-ait-hooks-core.py` on macOS, Linux, Windows)

**Interfaces:**
- Consumes: Python 3.10+ stdlib only; `HOME` / `USERPROFILE` env vars.
- Produces:
  - `ir.py`: `EventType`, `Capability`, `Action`, `Mode` (`Literal` aliases), frozen dataclasses `CanonicalEvent` and `HookVerdict` (including `metadata: dict[str, Any]` default empty dict for optional adapter hints like `claude_style: "permission_decision"`), and `merge_verdicts(verdicts: list[HookVerdict]) -> HookVerdict` (precedence: `deny > ask > continue > allow`; observe-mode `deny` downgraded to `allow` with preserved `context`/`telemetry`/`log_lines`; contexts joined with `\n\n`).
  - `runtime.py`:
    - `RuntimeContext(harness: str, home: Path, hooks_root: Path, bin_root: Path, logs_root: Path, project_root: Path | None, session_dir: Path | None)`
    - `parse_raw_stdin(stream: IO[bytes]) -> tuple[dict[str, Any], str | None]` (UTF-8 `errors="replace"`, never raises on truncated/invalid JSON)
    - `resolve_installed_bin(name: str, ctx: RuntimeContext) -> Path | None` (checks ONLY `ctx.bin_root / name`, NEVER `ctx.project_root / "scripts" / name` — pins **Review Focus #1**)
    - `resolve_session_dir(event: CanonicalEvent, ctx: RuntimeContext) -> Path | None` (session-ID first -> legacy 10-char -> `.current-session` fallback only when `event.session_id == ""`)
    - `emit_telemetry(events: list[dict[str, Any]], ctx: RuntimeContext) -> None` (atomic append to `<session_dir>/events.jsonl`; swallows `OSError` after logging to `hook-dispatch.log`)
    - `log_hook(component: str, level: str, message: str, ctx: RuntimeContext) -> None` (5 MB × 5 rotating `~/.aitools/logs/<component>.log`, UTC Z format `[YYYY-MM-DDTHH:MM:SSZ] [<component>] [<level>] <msg>`)
    - `enqueue_pending_context(text: str, ctx: RuntimeContext, fallback_dir: Path | None = None) -> None` and `drain_pending_context(ctx: RuntimeContext, fallback_dir: Path | None = None) -> list[str]` (atomic rename-then-read-and-unlink on `.pending-context.jsonl` so drained notices never repeat)

- [ ] **Step 1: Write failing unit tests in `tests/hooks/test-ait-hooks-core.py`**

```python
class TestCoreIRAndRuntime(unittest.TestCase):
    def test_merge_verdicts_precedence_and_observe_downgrade(self) -> None:
        # deny(enforce) beats ask beats continue beats allow; deny(observe) -> allow + preserves context/log_lines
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
```

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-core.py -v`
Expected: FAIL with `ModuleNotFoundError: No module named 'ait_hooks'`.

- [ ] **Step 3: Implement `shared/hooks/ait_hooks/__init__.py`, `ir.py`, and `runtime.py`**

Implement the exact signatures and invariants in **Interfaces** above. Ensure `resolve_session_dir` rejects path-traversal characters outside `[A-Za-z0-9._-]` in `session_id`.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-core.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-core.py -v`
Expected: PASS (all 5+ tests green).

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
  - `dedup.py`: `should_skip_compat_duplicate(harness_id: str, env: Mapping[str, str], hooks_root: Path) -> bool` — returns `True` ONLY when `harness_id == "claude-code"` AND (`env` has non-empty `CURSOR_VERSION` or `CURSOR_PROJECT_DIR` -> `"cursor"` is in `.deployed-harnesses.json`, OR `env` has non-empty `GROK_HOOK_EVENT` -> `"grok-tui"` is in `.deployed-harnesses.json`).
  - `registry.py`: `load_manifest(hooks_root: Path) -> dict[str, Any]`, `select_hooks(manifest: dict[str, Any], event: CanonicalEvent, group: str | None = None, hook_id: str | None = None) -> list[dict[str, Any]]`, `run_hooks(entries: list[dict[str, Any]], event: CanonicalEvent, ctx: RuntimeContext) -> HookVerdict` (isolates per-hook exceptions, respects `fail_mode: "open" | "closed"`, supports both `module` import and `runner: "subprocess"`).
  - `dispatch.py`: `main(argv: list[str] | None = None) -> int` supporting `--harness <id>`, `--event <native_event>`, `--group <group>`, `--hook <id>`, `--hooks-root <dir>` (default: directory containing `dispatch.py`), `--help`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-core.py`**

```python
class TestDispatcherAndDedup(unittest.TestCase):
    def test_cursor_compat_dedup_matrix(self) -> None:
        # Review Focus #2:
        # 1) harness=claude-code + CURSOR_VERSION=3.30 + .deployed-harnesses.json=["claude-code","cursor"] -> True (skip)
        # 2) harness=claude-code + CURSOR_VERSION=3.30 + .deployed-harnesses.json=["claude-code"] -> False (run)
        # 3) harness=cursor + CURSOR_VERSION=3.30 + both deployed -> False (native runs!)
        # 4) harness=claude-code + GROK_HOOK_EVENT=PreToolUse + grok-tui deployed -> True (skip)
        ...

    def test_multiplex_isolates_crashing_hook_preserves_sibling_deny(self) -> None:
        # Review Focus #5:
        # Hook A raises RuntimeError("boom") (fail_mode="open"); Hook B returns HookVerdict(action="deny", mode="enforce", reason="blocked").
        # run_hooks must log Hook A error to hook-dispatch.log and return action="deny", reason="blocked".
        ...

    def test_fail_closed_hook_converts_crash_to_deny(self) -> None:
        # Hook with fail_mode="closed" raising RuntimeError -> returns action="deny", mode="enforce".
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
  - Ingress: maps `SessionStart` (`source`), `SessionEnd`, `PreToolUse`, `PostToolUse`, `Stop` (`stop_hook_active`), `UserPromptSubmit`; maps tools `Bash|PowerShell` -> `shell` (`tool_input.command`), `Read` -> `file_read` (`tool_input.file_path`), `Write|Edit` -> `file_write` (`tool_input.file_path`), `Grep|Glob` -> `file_search` (`tool_input.path`), `Agent|Task` -> `subagent` (`tool_input.prompt`, `tool_input.subagent_type`), `Workflow` -> `workflow` (`tool_input.script`, `tool_input.scriptPath`), `mcp__*` -> `mcp`.
  - Egress:
    - `PreToolUse` `deny` (enforce): supports both `exit 2` + stderr (default for shell/delegation parity) and `exit 0` + `hookSpecificOutput.permissionDecision: "deny"` (when `verdict.metadata.get("claude_style") == "permission_decision"`, preserving `block-claude-code-guide` / `block-explore-agent` exact output!).
    - `PreToolUse` / `PostToolUse` observe `context`: `exit 0` + single-line `{"hookSpecificOutput":{"hookEventName":<event>,"additionalContext":<capped 10000 chars>}}` (plus stderr mirror matching existing hooks).
    - `SessionStart`: `exit 0` + plain stdout (or `additionalContext` JSON when `session_source == "compact"` per `#195`).
    - `Stop` `continue`: `exit 2` + stderr reason.
  - Config generator: produces `~/.claude/settings.json` `hooks` map grouped by event & matcher, pointing to `<python_exe> "<hooks_root>/dispatch.py" --harness claude-code --event <Event> --group <group>`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-adapters.py`**

Write tests verifying:
1. Ingress parsing for all 6 tool capabilities (`Bash`, `PowerShell`, `Read`, `Write`, `Edit`, `Grep`, `Agent`, `Workflow`, `mcp__s__t`) and `SessionStart` `source: "compact"`.
2. Egress formatting for `exit 2 + stderr`, `permissionDecision: "deny"`, `additionalContext` (10,000-char cap), `PostToolUse` context, `Stop` continue (`exit 2`), and `SessionStart` plain stdout.
3. `generate_config()` emits valid `hooks.<Event>[{matcher, hooks: [{type: "command", command, timeout}]}]` with forward-slash paths on Windows and POSIX.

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
  - Config generator: emits Antigravity named-hook map `{"aitools-<group>": {"enabled": true, "PreToolUse": [{"matcher": ..., "hooks": [...]}]}}` for tool events and **flat** handler arrays for `SessionStart`, `PreInvocation`, `Stop` (matching verified `design.md` §2.1 schema quirk!).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-adapters.py`**

Include `test_antigravity_strict_protojson_and_pending_context_drain` (**Review Focus #3**):
1. Verify `PreToolUse` deny exits `0` (NEVER `2`) with stdout `{"decision":"deny","reason":"..."}` and allowed keys subset `{"decision","reason","overwrite","permissionOverrides"}`.
2. Verify `PreToolUse` observe-mode `context` exits `0` with `{"decision":"allow"}` (zero `additionalContext` key in stdout!) and writes to `.pending-context.jsonl`.
3. Verify subsequent `PreInvocation` (`invocationNum: 1`) drains `.pending-context.jsonl` into `{"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}`, and a second `PreInvocation` (`invocationNum: 2`) returns `{}` (no duplicate injection).
4. Verify `invoke_subagent` parses both flat `{"Prompt": "...", "TypeName": "self"}` and array `{"Subagents": [{"Prompt": "...", "TypeName": "self"}]}`.
5. Verify `Stop` `continue` returns `exit 0` + `{"decision":"continue","reason":"..."}` when `continuationActive: false`, and `{}` when `continuationActive: true`.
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
4. `generate_config()` produces `{"version": 1, "hooks": {...}}` with flat handler arrays.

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
  - `standing_order_guard.evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`: implements all 13 checks (`and`, `or`, `semicolon` with `pwsh`/`powershell`/`perl` exemption, `subshell` `$(`, `backtick`, `scratch` 4+ lines, allowlist, `glob-rm`, standalone `cat`/`head`/`tail`/`awk`, `sed` with single-line `sed -n '<N[,M]>p'` #82 exemption, first-line `echo`/`printf` redirect) — scanning **`event.command` ONLY** (fixing the raw `$INPUT` bug in `standing-order-guard.sh:205-208`), with per-check mode overrides and harness-aware tool names in messages.
  - `glossary_skill_guard.evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`: checks `event.file_path` matching `*glossary.json` or `*glossary.md`, returns observe `context` directing to `/glossary` skill + `hook_warn` telemetry (`src: "gsg"`).
  - `sh_file_fixup.evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`: pure-Python CRLF strip (bytes `\r\n` -> `\n`), `os.chmod` `+x` (POSIX), `git ls-files -s` + `git update-index --chmod=+x` (all OSes, shell-quoted remediation on failure), handling Windows `C:\...` backslashes and spaces natively without Perl or `cygpath`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-guards.py`**

Include tests covering:
1. All 13 `standing_order_guard` checks + every exemption (`pwsh -Command 'a; b'`, `perl -e 'a; b'`, `sed -n '60,75p' file`, `git status` allowlist, near-miss `sed -i` / `sed -n 1p file > out` still blocked).
2. **`test_sog_ignores_metadata_subshell` (Review Focus #4)**: Antigravity payload `{"toolCall":{"name":"run_command","args":{"CommandLine":"git status","toolSummary":"Check $(branch) and `tag`"}}}` -> MUST allow (`exit 0`, `{"decision":"allow"}`).
3. Cross-harness end-to-end tests piping Claude, Antigravity, and Cursor `git status && git log` payloads through `dispatch.py` and asserting exact native deny wire formats (`exit 2`, `exit 0 + {"decision":"deny"}`, `exit 0 + {"permission":"deny"}`).
4. `glossary_skill_guard` across Claude `Read`/`Grep`, Antigravity `read_file` (`Path`), and Cursor `Read`.
5. **`test_sh_file_fixup_windows_backslash_and_spaces` (Review Focus #4)**: temp git repo with `"my script.sh"` containing CRLF + mode `100644`, invoked with escaped backslash path -> verifies LF bytes, executable bit (POSIX), git index mode `100755`, idempotent 2nd run, and `index.lock` failure message with safe quoting.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Expected: FAIL with `ModuleNotFoundError`.

- [ ] **Step 3: Implement `standing_order_guard.py`, `glossary_skill_guard.py`, and `sh_file_fixup.py`**

Implement each module against `CanonicalEvent` with zero hardcoded harness tool names.

- [ ] **Step 4: Wire `tests/hooks/test-ait-hooks-guards.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Expected: PASS.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 8 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 9: Consolidated `SessionStart` Hooks (`session_start_init`, `dashboard_serve`, `session_catchup`)

**Files:**
- Create: `shared/hooks/ait_hooks/hooks/session_start_init.py`
- Create: `shared/hooks/ait_hooks/hooks/dashboard_serve.py`
- Create: `shared/hooks/ait_hooks/hooks/session_catchup.py`
- Test: `tests/hooks/test-ait-hooks-lifecycle.py`
- Modify: `.github/workflows/check.yml` (wire `tests/hooks/test-ait-hooks-lifecycle.py` on all 3 OSes)

**Interfaces:**
- Consumes: `CanonicalEvent`, `HookVerdict`, `RuntimeContext`, `runtime.resolve_installed_bin` (ONLY `~/.aitools/bin/`).
- Produces:
  - `session_start_init.evaluate(event, ctx, config) -> HookVerdict`: creates `.scratch/session-<safe_id>` (reusing legacy 10-char dir if present, `mktemp` fallback on unsafe/empty ID), counts stale dirs (>24 h), discovers latest dated handoff in `.aitools/channel/handoffs/*.md`, runs `harness-db.py init` + `session start` **ONCE** (eliminating duplicate registration between `scratch-init.sh` and `harness-db-sessionstart.sh`!), appends `Session scratch directory: <dir>` + `This is Session Commander <id[:10]>.`, and when `event.session_source == "compact"` appends the governed post-compaction verification prompt (`#195`) plus any compaction-handoff behavior merged from PR #205 (`shared/hooks/compaction-handoff.sh`).
  - `dashboard_serve.evaluate(event, ctx, config) -> HookVerdict`: invokes installed `aitools dashboard --background --project-root <root>` (never `$PROJECT_ROOT/scripts/generate-dashboard.py`).
  - `session_catchup.evaluate(event, ctx, config) -> HookVerdict`: skips when `AITOOLS_DEPLOY_IN_PROGRESS` is set; calls installed `~/.aitools/bin/ait-harvest.py catchup --deadline 10` ONLY (closing `#196`!).

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-lifecycle.py`**

Include:
1. `test_session_start_init_registers_harness_db_once`: fake `~/.aitools/bin/harness-db.py` records invocation count -> asserts `init` called once, `session start` called once, output contains `Session scratch directory:` and `This is Session Commander`.
2. `test_session_start_init_compact_source_injects_prompt`: `event.session_source == "compact"` includes post-compaction prompt text in `verdict.context`; `startup` does not.
3. **`test_session_catchup_never_runs_project_script` (Review Focus #1 / `#196`)**: plant a trap `<project>/scripts/ait-harvest.py` that writes `HIJACKED` to a marker file; run `session_catchup` with a benign `~/.aitools/bin/ait-harvest.py` -> assert marker file does NOT exist and installed helper ran.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Expected: FAIL with `ModuleNotFoundError`.

- [ ] **Step 3: Implement `session_start_init.py`, `dashboard_serve.py`, and `session_catchup.py`**

Use `runtime.resolve_installed_bin()` exclusively; write `.scratch/.current-session` only for `event.harness == "claude-code"` during strangler-fig transition so Antigravity sessions never clobber a live Claude Code session's `.current-session`.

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
- Modify: `scripts/ait-harvest.py:1325-1445` (add Antigravity transcript archiver reading `~/.gemini/antigravity*/brain/<id>/.system_generated/logs/transcript.jsonl` + implement `archive_cursor_session` stub for Cursor transcript paths when provided)
- Modify: `tests/hooks/test-ait-hooks-lifecycle.py`
- Modify: `tests/harvest/test-ait-harvest.py`

**Interfaces:**
- Consumes: `runtime.resolve_installed_bin("ait-harvest.py")`, `runtime.resolve_installed_bin("harness-db.py")`.
- Produces:
  - `session_archive.evaluate(event, ctx, config) -> HookVerdict`: spawns detached background `ait-harvest.py archive --session <id> --cwd <cwd> --transcript <path>` from installed `~/.aitools/bin/` (`start_new_session=True` POSIX / `DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP` Windows), immediately returns `allow`.
  - `harvest_session.evaluate(event, ctx, config) -> HookVerdict`: runs synchronous installed `ait-harvest.py harvest --session <id> --cwd <cwd>`.
  - `harness_db_sessionend.evaluate(event, ctx, config) -> HookVerdict`: on `session_end`, runs `session end`, `process-events`, `ship`, and `export --format json` passing `--project-dir <project_root>` (fixing O7!). On `stop` when `event.harness == "antigravity"` and `event.fully_idle is True`, runs a lightweight non-blocking `process-events --session <id>` checkpoint only (no `session end`, no git/network ship).
  - `ait-harvest.py`: `archive_antigravity_sessions(home, dotprofile, ...)` wired into `catchup()` alongside Claude's `_catchup_archive()` so Antigravity sessions (which have no `SessionEnd`) archive automatically on next `SessionStart` catchup.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-ait-hooks-lifecycle.py` and `tests/harvest/test-ait-harvest.py`**

Verify:
1. `session_archive` and `harvest_session` ignore any planted `<project>/scripts/ait-harvest.py` (`#196`).
2. `harness_db_sessionend` passes `--project-dir` matching `event.cwd`'s git root even when hook process CWD is `/tmp`; on Antigravity `Stop` with `fully_idle=True`, runs `process-events` only (not `session end`).
3. `ait-harvest.py catchup` archives a fixture Antigravity `brain/<uuid>/.system_generated/logs/transcript.jsonl` into `<dotprofile>/sessions/<project>/` and skips active files (`mtime < 30 min`).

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

### Task 11: Delegation, Blocked Subagent, `Stop` Hooks & Registry-Driven Tool-Ops Audit

**Files:**
- Create: `shared/hooks/ait_hooks/lib/__init__.py`
- Create: `shared/hooks/ait_hooks/lib/delegation_scorer.py`
- Create: `shared/hooks/ait_hooks/lib/transcript_parsers.py`
- Create: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`
- Create: `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`
- Create: `shared/hooks/ait_hooks/hooks/command_channel_stop.py`
- Create: `shared/hooks/ait_hooks/hooks/intelligence_stop.py`
- Create: `shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py`
- Move: `shared/hooks/workflow-delegation-guard.sh` -> `shared/hooks/legacy/workflow-delegation-guard.sh` (keep parity test passing)
- Modify: `tests/hooks/test-workflow-delegation-guard.sh` (update path to `legacy/workflow-delegation-guard.sh`, compare scorer parity via `delegation_scorer.py` test)
- Modify: `tests/hooks/test-ait-hooks-guards.py`, `tests/hooks/test-ait-hooks-lifecycle.py`

**Interfaces:**
- Consumes: `CanonicalEvent`, `HookVerdict`, `RuntimeContext`; deployed `~/.aitools/registries/` (for `tool_ops_session_audit.py`).
- Produces:
  - `lib/delegation_scorer.py`: `score_delegation_prompt(prompt: str, max_chars: int = 262144) -> DelegationScore(score: int, total: int, missing: list[str], guidance: str)` — exact 8-element parity with `delegation-duty-guard.sh:193-231` (identity, rules, skills, OL, conflict, WRITE_BLOCKED, access, md-prefix).
  - `delegation_duty_guard.py`: scores `event.prompt` on `capability == "subagent"` across Claude `Agent|Task`, Antigravity `invoke_subagent`, Cursor `Task`/`subagentStart`, and Codex `spawn_agent`; emits `delegation` event (`src: "ddg"`). *(After PR #205 merges, also migrate `shared/hooks/subagent-skills-list.sh` into a sibling `PreToolUse(subagent)` Python module in this task.)*
  - `blocked_subagent_guard.py`: reads `config["blocked_types"]` (map of `subagent_type -> {reason, src, claude_style: "permission_decision"}`), replacing both `block-claude-code-guide.sh` and `block-explore-agent.sh` with byte-equivalent Claude behavior and declarative extensibility.
  - `command_channel_stop.py`: opens `<project>/.aitools/sessions/<id[:10]>.db` rw, marks pending `commander_directives`/`commander_feedback` as `acknowledged`, returns `HookVerdict(action="continue", reason=...)` (rendered as `exit 2 + stderr` on Claude, `{"decision":"continue"}` on Antigravity, `{"followup_message":...}` on Cursor!).
  - `intelligence_stop.py` + `lib/transcript_parsers.py`: tail-parses Claude JSONL OR Antigravity `transcript.jsonl`, queries session DB ro for new `observations`/`decisions`/`deviations`, returns `HookVerdict(action="continue", reason="[INTEL] ...")`.
  - `tool_ops_session_audit.py`: loads the deployed tool-ops registry under `~/.aitools/registries/` (matching the `/tool-ops` skill schema; programmatic artifact), runs `tools[event.harness].verifications` mock-JSON cases against `dispatch.py`, and appends JSONL to `~/.aitools/logs/tool-ops-audit.jsonl` (fixing O4!).

- [ ] **Step 1: Write failing parity tests in `tests/hooks/test-ait-hooks-guards.py` and `tests/hooks/test-ait-hooks-lifecycle.py`**

Verify:
1. `score_delegation_prompt` matches all 8/8 and individual missing-element cases from `tests/hooks/test-delegation-duty-guard.sh` (including Antigravity `invoke_subagent` payload).
2. `blocked_subagent_guard` denies `claude-code-guide` (`src: "bccg"`) and `Explore` (`src: "bea"`) with `permissionDecision: "deny"` on Claude Code and allows `general-purpose`.
3. `command_channel_stop` and `intelligence_stop` return `action="continue"` on pending SQLite rows and translate to `exit 2` (Claude), `{"decision":"continue"}` (Antigravity), and `{"followup_message":...}` (Cursor).
4. `tool_ops_session_audit` actually parses `verifications[]` from a fixture deployed tool-ops registry and writes to `~/.aitools/logs/tool-ops-audit.jsonl`.

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-ait-hooks-guards.py -v`
Run: `python3 tests/hooks/test-ait-hooks-lifecycle.py -v`
Expected: FAIL with `ModuleNotFoundError`.

- [ ] **Step 3: Implement all Task 11 modules and relocate `workflow-delegation-guard.sh` -> `shared/hooks/legacy/`**

Update `tests/hooks/test-workflow-delegation-guard.sh` to point to `shared/hooks/legacy/workflow-delegation-guard.sh` (and keep a cross-check asserting `delegation_scorer.py` passes every single prompt assertion).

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
    1. Auto-detects enabled Tier-1 harnesses (`claude-code` always; `antigravity` when `~/.gemini` exists; `cursor` when `~/.cursor` exists) unless `--harnesses` specifies an explicit list.
    2. For each target harness: backs up existing config file (`<file>.bak.<UTC>`, prune > 20), performs read-then-merge replacing only `aitools`-managed hook entries (identified by `dispatch.py` or filenames in `retired[]`) while preserving all user-authored hooks, validates written JSON and required keys.
    3. Migrates legacy `~/.claude/hooks/`: backs up and removes ONLY files listed in manifest `retired[]` / `migrated_legacy[]`, preserving all user-created hooks (P-76/P-77).
    4. Writes `~/.aitools/hooks/.deployed-harnesses.json` listing registered harness IDs (consumed by `dedup.py`).
    5. Emits structured JSON summary on stdout (`added`, `updated`, `verified`, `removed`, `preserved`, `warnings`, `errors`, `actions`) for `setup-user-hooks.sh/.ps1` to log through `aitools-lib`.

- [ ] **Step 1: Write failing tests in `tests/hooks/test-register-hooks.py`**

Verify under isolated `TEST_HOME`:
1. Fresh install registers Claude Code (`~/.claude/settings.json`), Antigravity (`~/.gemini/config/hooks.json` when `~/.gemini` exists), and Cursor (`~/.cursor/hooks.json` when `~/.cursor` exists), and writes `.deployed-harnesses.json`.
2. Read-then-merge preserves a pre-existing user hook in `~/.claude/settings.json`, `~/.gemini/config/hooks.json`, and `~/.cursor/hooks.json`, and creates `<file>.bak.<UTC>` backup before editing.
3. Legacy migration backs up and removes retired/migrated files in `~/.claude/hooks/` while leaving an unmanaged `my-custom-hook.sh` untouched.
4. `--dry-run` writes zero files and prints planned changes.
5. Corrupt JSON in an existing harness config file logs a warning/error instead of silently swallowing it (`config-file-safety.md`).

- [ ] **Step 2: Run tests to verify failure**

Run: `python3 tests/hooks/test-register-hooks.py -v`
Expected: FAIL with `FileNotFoundError` / `ModuleNotFoundError`.

- [ ] **Step 3: Upgrade `shared/hooks/hooks-manifest.json` to v2.0, implement `scripts/register-hooks.py`, and add it to `deploy-harness.*` `bin`**

Verify every `PreToolUse` entry keeps Claude Code's current mode (`standing-order-guard`: `enforce`, `delegation-duty-guard`: `observe`) and sets `"observe"` for `antigravity` and `cursor` (`hook-rollout.md`).

- [ ] **Step 4: Wire `tests/hooks/test-register-hooks.py` into `.github/workflows/check.yml` and run tests**

Run: `python3 tests/hooks/test-register-hooks.py -v`
Run: `bash tests/deploy-harness/test-deploy-harness.sh`
Expected: PASS on both.

- [ ] **Step 5: Commit**

Write `<scratch>/commit-msg.txt`, stage Task 12 files, run `git commit -F <scratch>/commit-msg.txt`.

---

### Task 13: Rewire Unified `setup-user-hooks.sh/.ps1` (`aitools-lib`-backed, fail-fast ordering), Delete `build-deploy.sh` Duplication & Upgrade `check-hook-parity.py`

**Files:**
- Modify: `scripts/setup-user-hooks.sh` (unified OS-guarded wrapper refactored onto `aitools-lib.sh` and shared `*lib*` helpers for logging/menus/summaries, supporting `--harness`, failing exit `1` via `write_error` if `~/.aitools/hooks/` is missing, invoking `~/.aitools/bin/register-hooks.py`, keeping reverse discovery)
- Modify: `scripts/setup-user-hooks.ps1` (unified Windows wrapper refactored onto `aitools-lib.ps1` and shared `*lib*` helpers, resolving real `python.exe` skipping WindowsApps stub, failing exit `1` via `Write-AitError` if `~/.aitools/hooks/` is missing, invoking `register-hooks.py`, keeping reverse discovery)
- Modify: `scripts/build-deploy.sh:101-136,1703-1946` (replace Sections 15–16 heredoc embedding with pure extract; update preflight to validate manifest v2 modules/scripts)
- Modify: `scripts/check-hook-parity.py` (upgrade for manifest v2, verify all modules/scripts exist, verify `register-hooks.py` & `setup-user-hooks.*` are manifest-driven with zero hardcoded hook IDs, verify `build-deploy.sh` has zero literal hook filenames)
- Modify: `scripts/check-post-push.sh:371-403` & `.ps1` (Step 17b validates all deployed harness hook configs in `.deployed-harnesses.json`)
- Modify: `scripts/check-pre-push.sh` & `.ps1` (Step 7 adds `setup-user-hooks --dry-run`)
- Modify: `tests/hookin/test-hookin.sh` & `.ps1`, `tests/profile/test-user-init.sh` & `.ps1` (verify no regressions)
- Modify: `.github/workflows/check.yml:415-446,1167-1190` (update `deploy/setup-user-hooks.*` drift exclusion notes)

**Interfaces:**
- Consumes: `~/.aitools/hooks/hooks-manifest.json`, `~/.aitools/bin/register-hooks.py`, `aitools-lib.sh/.ps1` (`logging_init`, `log`, `log_ok`, `write_summary`, `write_warn`, `write_action`, `write_error`, `read_menu_choice`, `backup_file` and their PowerShell twins).
- Produces: Unified, `aitools-lib`-compliant `setup-user-hooks.sh/.ps1` (`Q-HAK-2`); deterministic-order enforcement exiting `1` with `write_error` / `Write-AitError` if `~/.aitools/hooks/` is absent (`Q-HAK-4`); zero duplicated hook logic in `build-deploy.sh`; upgraded `check-hook-parity.py` passing on manifest v2.

- [ ] **Step 1: Write failing parity and deterministic-order tests**

1. Add a test case in `tests/hooks/test-register-hooks.py` running `python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh` and asserting exit `0`.
2. Add an isolated-`HOME` test verifying `setup-user-hooks.sh` (and `.ps1` twin) records an `ERROR` (`write_error` / `Write-AitError`: `"deploy-harness must run before setup-user-hooks"`), leaves `~/.claude/settings.json` untouched, and **exits `1`** when `~/.aitools/hooks/` is absent (`Q-HAK-4`).

- [ ] **Step 2: Run checks to confirm current `check-hook-parity.py` fails on v2 manifest**

Run: `python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh`
Expected: FAIL (`parity audit error: 'file'` on manifest v2).

- [ ] **Step 3: Refactor unified `setup-user-hooks.sh/.ps1` onto `aitools-lib`, enforce fail-fast ordering, remove Sections 15–16 duplication in `build-deploy.sh`, and upgrade `check-hook-parity.py` + `check-post-push.*` + `check-pre-push.*`**

Keep all central `.sh`/`.ps1` logging, warning/error tracking, interactive menus, and end-of-run summarization inside `aitools-lib.sh/.ps1` (and shared `*lib*` helpers, refactoring duplicated helper logic into `aitools-lib` where appropriate per `Q-HAK-2`). Ensure `setup-user-hooks.ps1` resolves real Python (`Get-Command python` excluding `*\WindowsApps\python*.exe`) and passes `--python` to `register-hooks.py`. When `~/.aitools/hooks/` or `hooks-manifest.json` is absent, emit `write_error` / `Write-AitError` and exit `1` (`Q-HAK-4`).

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
- Modify: `reference/tool-ops-grok-build.md` *(replaces `reference/tool-ops-cursor.md` after PR #210 merges; record verified hook & dedup canary)*
- Modify: `reference/tool-ops-claude-code.md` (note v2.0 `dispatch.py` entry points)
- Update tool-ops metadata via `/tool-ops` skill (per `.claude/rules/tool-ops.md`)

**Interfaces:**
- Consumes: Deployed `~/.aitools/hooks/dispatch.py` and `scripts/register-hooks.py`.
- Produces: Empirical verification evidence settling unknowns #1–#5 in `design.md` §7.

- [ ] **Step 1: Run Antigravity global hooks canary (`~/.gemini/config/hooks.json`)**

With commander authorization (since it touches real `~/.gemini/config/hooks.json`), run a temporary non-blocking logger hook in Antigravity 2.0 covering `SessionStart`, `PreToolUse` (`run_command`, `invoke_subagent`, `run_workflow`), `PostToolUse`, `PreInvocation`, and `Stop`. Capture sanitized payloads to scratch.

- [ ] **Step 2: Run Cursor Agents Window dedup canary (`~/.cursor/hooks.json` + `~/.claude/settings.json`)**

Verify `CURSOR_VERSION` / `CURSOR_PROJECT_DIR` env vars when Cursor invokes a `~/.claude/settings.json` hook, confirming `dedup.py` prevents double firing.

- [ ] **Step 3: Patch any adapter discrepancies found by canaries and add regression tests**

Add captured payload fixtures to `tests/hooks/test-ait-hooks-adapters.py`; update `antigravity.py` / `cursor.py` if any field name or `PostToolUse` `overwriteResult` behavior differed.

- [ ] **Step 4: Record empirical findings in per-tool ops references and via `/tool-ops` skill**

Update `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md` (after PR #210 merges; else `reference/tool-ops-cursor.md`), and `/tool-ops` metadata with exact verification date, product version, and observed payloads.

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
  - `GrokTuiAdapter`: camelCase stdin (`toolName`, `toolInput`, `hookEventName`, `sessionId`, `workspaceRoot`), generates `~/.grok/hooks/aitools.json`, emits `ACTION` reminder for `/hooks-trust` on project hooks.
  - `CodexAdapter`: snake_case stdin (`Bash`, `apply_patch` patch-path parser for `.sh` fixup, `spawn_agent`), generates `~/.codex/hooks.json` wrapped under top-level `"hooks"` with `"commandWindows"` override, emits `ACTION` reminder to run `/hooks` trust review after deploy/update.
  - `GeminiCliAdapter`: snake_case stdin (`BeforeTool`/`AfterTool`/`BeforeAgent`/`AfterAgent`/`SessionStart`/`SessionEnd`, `run_shell_command`/`read_file`/`write_file`/`replace`/`grep_search`/`glob`), generates `~/.gemini/settings.json` with **`timeout` converted to milliseconds (`timeout_sec * 1000`)**, enforces Golden Rule of Silence (strict single-JSON stdout, zero stray text).

- [ ] **Step 1: Write failing unit tests in `tests/hooks/test-ait-hooks-tier2.py`**

Verify:
1. `GeminiCliAdapter.generate_config()` converts `timeout_sec: 10` -> `timeout: 10000` (milliseconds), and `format_output()` emits strictly valid single-line JSON on stdout with zero preamble.
2. `CodexAdapter.generate_config()` wraps events under top-level `"hooks"`, emits `"commandWindows"`, parses `.sh` file paths from `apply_patch` `tool_input.command`, and `register-hooks.py` emits a `/hooks` trust `ACTION`.
3. `GrokTuiAdapter` parses camelCase `toolName`/`toolInput` and generates `~/.grok/hooks/aitools.json`.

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
- Delete: the 18 migrated legacy `shared/hooks/*.sh` scripts and `shared/hooks/intelligence-stop.py` (keep `shared/hooks/legacy/workflow-delegation-guard.sh`)
- Modify: `tests/hooks/hook-test-lib.sh`, `tests/hooks/run-hook-tests.sh`, `tests/hooks/test-hooks-smoke.sh` (update to exercise `dispatch.py` end-to-end across all migrated hooks and include `test-workflow-delegation-guard.sh` in `run-hook-tests.sh`)
- Modify: `.claude/rules/hook-lifecycle.md` (update for `~/.aitools/hooks/` + `.aitools-hooks-manifest` + `register-hooks.py` + retirement)
- Modify: `.claude/rules/hook-rollout.md` (add per-harness mode table and multi-harness observe -> review -> enforce checklist)
- Modify: `.claude/rules/deploy-paths.md` (remove `setup-user-hooks` from duplicated-templates table once Task 13 lands)
- Modify: `.claude/rules/managed-file-deployment.md` (update hooks row for multi-harness `~/.aitools/hooks/` fan-out)
- Modify: `shared/skills/scratch/SKILL.md` & `shared/rules/scratch.md` (fix 10-char session-dir doc drift surfaced in audit O9)
- Modify: `RELEASE_NOTES.md`, `ROADMAP.md`

**Interfaces:**
- Consumes: All Wave 0–4 deliverables green on macOS, Linux, and Windows CI; ratified commander decisions `Q-HAK-1`..`Q-HAK-4`; PR #205 & PR #210 merged prior to rebase.
- Produces: Clean single-source hook tree, updated rules/skills/references (listed old -> new under "Review after" per D-DEL5), and 1+ week observe log review checklist before flipping `antigravity` and `cursor` `standing-order-guard` from `"observe"` to `"enforce"`.

- [ ] **Step 1: Verify 100% parity before deleting any legacy `.sh` hook**

Run all existing `tests/hooks/test-*.sh` and all new `tests/hooks/test-*.py` suites and verify every legacy behavioral case (including PR #205's `compaction-handoff.sh` and `subagent-skills-list.sh`) has a passing equivalent in the Python suites.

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

Plan complete (v1.1) and saved to `plans/harness-agnostic-hooks/implementation-plan.md` (with ratified architecture & wire-contract spec at `plans/harness-agnostic-hooks/design.md`). All four design decisions (`Q-HAK-1`..`Q-HAK-4`) are closed by the commander (2026-12-10T22:33:29Z). Before starting Wave 0, rebase onto `origin/main` after PR #205 (`feature/baf2-6-grok-hooks`) and PR #210 (`docs/baf2-8-grok-build-docs`) merge.

**Recommended execution approach:** **Subagent-driven** (`superpowers:subagent-driven-development` + aitools `/delegate`) — one fresh delegate per task (2–4 files each) with an independent reviewer gate between waves, because the 16 tasks span CI/OS-guard invariants, 6 distinct wire protocols, and security-sensitive deployment scripts (`#196`) where a fresh reviewer per task prevents cross-harness contract drift and catches subtle Windows/protojson regressions immediately.
