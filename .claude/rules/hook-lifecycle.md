---
paths:
  - shared/hooks/**
  - scripts/deploy-harness.sh
  - scripts/deploy-harness.ps1
  - scripts/register-hooks.py
  - scripts/setup-user-hooks.sh
  - scripts/setup-user-hooks.ps1
  - scripts/build-deploy.sh
  - scripts/check-hook-parity.py
  - .claude/rules/hook-rollout.md
  - .claude/rules/hook-lifecycle.md
  - reference/managed-file-deployment.md
---

## Hook Lifecycle

### Intent

#### Purpose

Govern the lifecycle of every multi-harness hook the aitools harness manages
(Claude Code, Antigravity, Cursor, OpenCode, and Tier-2 harnesses): one
canonical source under `shared/hooks/`, two-stage deterministic deployment
(`deploy-harness` -> `~/.aitools/hooks/` + `setup-user-hooks` ->
`register-hooks.py`) across dev, MDM, and package paths, the adopt target,
user-created hooks, manifest-driven retirement, and verification.

#### Scope

Source of truth, manifest v2.0, two-stage deployment, `Q-HAK-4` fail-fast
ordering, pure-extract `build-deploy.sh`, adopt targets, user-created hooks,
prompt safety, retirement, and verification. NOT the observe-then-enforce
rollout of a check (`@.claude/rules/hook-rollout.md`). NOT the managed-file
state machine or menu options (`@reference/managed-file-deployment.md`,
`@.claude/rules/interactive-menus.md`). NOT hook portability
(`@.claude/rules/cross-platform.md` "Hook portability"). NOT what an individual
hook enforces (each module's docstring/header).

#### Audience

Every agent, in any repo on any machine, that adds, changes, adopts, or
retires an aitools-managed hook, or edits `shared/hooks/**`,
`scripts/deploy-harness.sh/.ps1`, `scripts/register-hooks.py`,
`scripts/setup-user-hooks.sh/.ps1`, `scripts/check-hook-parity.py`, or the
hook sections of `scripts/build-deploy.sh`.

Paths below are relative to the aitools clone (`~/repos/aitools/` on macOS and
Linux, `%USERPROFILE%\repos\aitools\` on Windows) unless they start with `~/`,
`%USERPROFILE%\`, or `<userRepoPath>/`.

### Decisions

| ID | Decision | Date | By |
|----|----------|------|----|
| SD-2 | One hook source, in `shared/hooks/`. Dotprofile hook copies are removed (`claude/hooks/` holds user-created hooks only). Adopt on a harness-managed hook writes `shared/hooks/` only | 2026-10-21 | commander |
| Q-HAK-1 | Retire the two no-op legacy Stop stubs (`failure-mode-identity-stop.sh`, `failure-mode-verify-stop.sh`) via `retired[]` in `hooks-manifest.json` rather than migrating them | 2026-12-10 | commander |
| Q-HAK-2 | Keep hook registration in unified `scripts/setup-user-hooks.sh/.ps1` (`aitools-lib`-backed) delegating cross-platform JSON/manifest registration to `~/.aitools/bin/register-hooks.py` (`scripts/register-hooks.py`) | 2026-12-10 | commander |
| Q-HAK-4 | Deterministic deployment order across dev, MDM, and package paths: `deploy-harness` MUST run before `setup-user-hooks`; if `~/.aitools/hooks/`, `hooks-manifest.json`, or `~/.aitools/bin/register-hooks.py` is absent, `setup-user-hooks` records an error (`write_error` / `Write-AitError`) and exits `1` | 2026-12-10 | commander |
| RFI 1d6c-19 | Register Antigravity hooks exclusively in global `~/.gemini/config/hooks.json` (`%USERPROFILE%\.gemini\config\hooks.json`, `# UNVERIFIED` on Windows) — never plugin-root `hooks.json`, never creating `~/.gemini/config`, never touching `config.json` or `mcp_config.json` | 2026-12-11 | commander |

### One source per hook

- Every harness hook is declared in `@shared/hooks/hooks-manifest.json`
  (`schemaVersion: "2.0"`), which defines:
  - `harnesses`: per-harness `tier`, `configPath` (POSIX/Windows), `detectPath`,
    `timeoutUnit`, and `supportsSessionEnd`.
  - `capabilities`: abstract tool capabilities (`shell`, `file_read`,
    `file_write`, `file_search`, `subagent`, `workflow`, `mcp`) mapped to
    native harness tool matchers.
  - `hooks[]`: registered hook entries (`id`, `module` or
    `runner: "subprocess"` + `script`, `event`, `group`, `capabilities`,
    `harnesses`, optional per-harness `mode` map, `timeout_sec`, `fail_mode`).
  - `retired[]` and `migrated_legacy[]`: retired or Python-replaced legacy
    filenames cleaned up from `~/.claude/hooks/` and stripped from native
    configs during registration.
- Canonical runtime code lives under `shared/hooks/`:
  - `@shared/hooks/dispatch.py` — single Python 3.10+ stdlib multiplexed CLI
    entry point invoked by every harness (`--harness`, `--event`, `--group` /
    `--hook`).
  - `shared/hooks/ait_hooks/` — canonical IR (`ir.py`), safe-by-default runtime
    (`runtime.py`), hardened state helper (`state.py`), cross-harness compat
    dedup (`dedup.py`), manifest executor (`registry.py`), per-harness adapters
    (`shared/hooks/ait_hooks/adapters/`), shared libraries (`lib/`), and 16
    Python hook modules under `shared/hooks/ait_hooks/hooks/`.
  - `@shared/hooks/legacy/workflow-delegation-guard.sh` — the single remaining
    bash hook, executed via `runner: "subprocess"` (`script: "legacy/workflow-delegation-guard.sh"`).
- Python CLIs invoked by hooks (`scripts/ait-harvest.py`,
  `scripts/harness-db.py`, `scripts/register-hooks.py`,
  `scripts/read-session.py`, `scripts/read-session-full.py`) live in `scripts/`
  and are deployed to `~/.aitools/bin/` by `deploy-harness`. Per `#196`
  (`HAK-6`), hooks resolve helpers exclusively via `resolve_installed_bin()` in
  `@shared/hooks/ait_hooks/runtime.py` (`~/.aitools/bin/` only) and NEVER run
  `<project>/scripts/*`.
- No other copy is a source: not `<userRepoPath>/claude/hooks/`, not
  `~/.claude/hooks/`.
- Adding a hook = add the Python module under `shared/hooks/ait_hooks/hooks/`
  and its `hooks[]` entry in `@shared/hooks/hooks-manifest.json`.
  `deploy-harness.sh/.ps1`, `register-hooks.py`, `setup-user-hooks.sh/.ps1`,
  and `build-deploy.sh` are fully manifest-driven — never hardcode hook IDs or
  filenames in them (enforced by `@scripts/check-hook-parity.py`).

### Two-stage deployment (dev, MDM, and package paths)

All three delivery paths (`@.claude/rules/deploy-paths.md`) run the same two
stages in strict order:

| Stage | Script | Source -> Target | Behavior |
|-------|--------|------------------|----------|
| 1. Stage harness | `scripts/deploy-harness.sh/.ps1` (MDM: `<userRepoPath>/deploy/deploy-harness.*`) | `shared/hooks/` (`tree` layout, `shared/hooks/` only) -> `~/.aitools/hooks/`; `scripts/*.py` CLIs -> `~/.aitools/bin/` | Deploys hook tree (diff review + adopt on hook code files under SD-2; `MANAGED_NO_REVIEW=true` / `-NoReview` whole-file overwrite with backup on internal `hooks-manifest.json`; overwrite with backup on MDM/package/`--force`), writes `~/.aitools/hooks/.aitools-hooks-manifest`, backs up and removes retired files from `~/.aitools/hooks/`, and installs `register-hooks.py` + `ait-harvest.py` into `~/.aitools/bin/` |
| 2. Register harnesses | `scripts/setup-user-hooks.sh/.ps1` (MDM: pure extract in `<userRepoPath>/deploy/setup-user-hooks.*`) | Reads `~/.aitools/hooks/hooks-manifest.json`, invokes `~/.aitools/bin/register-hooks.py` | Enforces `Q-HAK-4` fail-fast ordering, resolves an absolute non-shim Python 3.10+ interpreter, read-then-merges native configs for detected Tier-1 harnesses, migrates `retired[]`/`migrated_legacy[]` files out of `~/.claude/hooks/`, writes `~/.aitools/hooks/.deployed-harnesses.json`, and runs interactive reverse discovery |

- **Fail-fast deterministic ordering (`Q-HAK-4`)**: `setup-user-hooks.sh/.ps1`
  verifies that `~/.aitools/hooks/`, `~/.aitools/hooks/hooks-manifest.json`,
  and `~/.aitools/bin/register-hooks.py` all exist before touching any config.
  If any is missing, it records `write_error` / `Write-AitError`
  (`"deploy-harness must run before setup-user-hooks"`) and exits `1`.
- **Absolute non-shim Python 3.10+**: `setup-user-hooks.sh/.ps1` and
  `validate_python_executable()` in `@scripts/register-hooks.py` resolve an
  absolute Python >= 3.10 path and reject Windows Store/system shims
  (`WindowsApps`, `System32`, `Sysnative`), so every registered `dispatch.py`
  command runs even under an empty `PATH`.
- **Managed harness configs (read-then-merge, `<file>.bak.<UTC>` keep 20,
  atomic write + post-write JSON validation)**:
  - Claude Code: `~/.claude/settings.json`
    (`%USERPROFILE%\.claude\settings.json`) — aitools-managed handlers under
    `hooks.*`.
  - Antigravity: global `~/.gemini/config/hooks.json` (`RFI 1d6c-19`,
    detected via `antigravity_config_dir()` / `antigravity_is_installed()` in
    `@scripts/aitools-lib.sh` and `Get-AntigravityConfigDir` /
    `Test-AntigravityInstalled` in `@scripts/aitools-lib.ps1`) — top-level
    `aitools-*` groups only. NEVER creates `~/.gemini/config` when absent,
    NEVER writes plugin-root `hooks.json`, and NEVER touches `config.json` or
    `mcp_config.json`.
  - Cursor: `~/.cursor/hooks.json` (`%USERPROFILE%\.cursor\hooks.json`) —
    `version` and aitools-managed entries under `hooks.*`.
  - OpenCode: not a merged config; `register-hooks.py` writes the generated
    `plugin-ts` package (`index.ts`, `package.json`) into
    `~/.config/opencode/plugins/aitools/` only when `~/.config/opencode`
    exists, and never edits `opencode.json`
    (`@.claude/rules/config-file-safety.md`).
  - Explicit targeting: `--harness <csv>` / `--harnesses <csv>` (bash) or
    `-Harness <csv>` / `-Harnesses <csv>` (PowerShell); default `auto`
    detects installed Tier-1 harnesses.
  - Corrupt existing JSON: refused with an error unless `--force` / `-Force`
    is passed (which backs up before overwriting).
  - Dedup marker: `register-hooks.py` writes
    `~/.aitools/hooks/.deployed-harnesses.json` so
    `should_skip_compat_duplicate()` in `@shared/hooks/ait_hooks/dedup.py`
    prevents double-firing when Cursor or Grok Build loads
    `~/.claude/settings.json` alongside a native config.
- **Zero `build-deploy.sh` duplication (`HAK-9`)**: `@scripts/build-deploy.sh`
  builds `<userRepoPath>/deploy/setup-user-hooks.sh/.ps1` as a **pure extract**
  (`extract_between` body and exit markers with `inline_lib_bash` /
  `inline_lib_ps1`). No hook scripts or registration templates are duplicated
  in `build-deploy.sh`; endpoints receive the hook tree and `register-hooks.py`
  from `deploy/deploy-harness.*`.

### Adopt and user-created hooks

- **Harness-managed hooks**: `[a]dopt` (`accept & adopt`) during Stage 1
  (`deploy-harness.sh/.ps1` via `deploy_managed_file()` in
  `@scripts/aitools-lib.sh` / `Deploy-ManagedFile` in
  `@scripts/aitools-lib.ps1`) writes back to `shared/hooks/` in the aitools
  clone, never to the dotprofile (SD-2). Review with `git diff` and ship via
  PR. MDM and package paths have no adopt.
- **User-created hooks**: Any `*.sh` in `~/.claude/hooks/` that is not a
  `.bak.*` backup, not listed in manifest `retired[]`, `migrated_legacy[]`, or
  subprocess `script` basenames, and not already in
  `<userRepoPath>/claude/hooks/` is preserved untouched by `register-hooks.py`.
  When `userRepoPath` is configured and not `--dry-run`, `setup-user-hooks.sh/.ps1`
  runs reverse discovery offering `[a]dopt to dotprofile` / `[s]kip`.
  `<userRepoPath>/claude/hooks/` holds user-created hooks only.
- `setup-user-hooks.sh/.ps1` and `register-hooks.py` deploy and register
  manifest hooks only; they never deploy or register user-created hooks.
- To promote a user-created hook to harness-managed: implement it as a Python
  module under `shared/hooks/ait_hooks/hooks/` (or `shared/hooks/legacy/` if a
  subprocess script is required), add its `hooks[]` entry in
  `@shared/hooks/hooks-manifest.json`, and remove the dotprofile copy in the
  same change.

### Prompts in the hook deploy

- Every interactive prompt is gated by `tty_interactive()` /
  `Test-InteractiveConsole` and read via `read_menu_choice()` /
  `Read-MenuChoice` (through `read_tty_choice()` / `Read-ConsoleChoice` in
  `@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`). Never a bare `read`
  or `[Console]::ReadLine()`.
- Only an offered answer counts, in any case: an empty line or unrecognised
  input asks again (`@.claude/rules/interactive-menus.md` "Answers"; reverse
  discovery accepts `a`, `adopt`, `s`, `skip`). Every answer is logged at
  `detail`.
- EOF at a prompt: logs a warning and takes the documented default.
- Stage 1 diff review of harness hook files (`deploy-harness.sh/.ps1`):
  non-interactive stdin, `--force`, or EOF take overwrite.
- Stage 2 reverse discovery (`setup-user-hooks.sh/.ps1`): non-interactive stdin
  skips the prompt and logs `Non-interactive: skipped adoption prompt for <hook>`;
  EOF takes `[s]kip` (writes nothing). `--force` does not change this menu.

### Retiring a hook

1. Remove its entry from `hooks[]` in `@shared/hooks/hooks-manifest.json` and
   `git rm` its file (`shared/hooks/ait_hooks/hooks/<module>.py` or
   `shared/hooks/legacy/<file>.sh`).
2. If retiring a legacy filename that may still exist in `~/.claude/hooks/` or
   native configs on endpoints, add its basename to `retired[]` in
   `@shared/hooks/hooks-manifest.json` (use `migrated_legacy[]` when replacing a
   legacy script with a Python module).
3. On the next run across dev, MDM, and package paths:
   - Stage 1 (`deploy-harness.sh/.ps1`) marks the removed relative path
     `retired` in `~/.aitools/hooks/.aitools-hooks-manifest`, backs it up, and
     removes it from `~/.aitools/hooks/`.
   - Stage 2 (`setup-user-hooks.sh/.ps1` -> `register-hooks.py`) strips its
     handler from every targeted harness config and backs up then removes any
     matching `retired[]` / `migrated_legacy[]` file from `~/.claude/hooks/`.
4. Never maintain hand-coded stale lists in `setup-user-hooks.sh/.ps1` or
   `build-deploy.sh` — retirement is 100% manifest-driven.

### Verification

- **Any hook change**: complete pre-deploy verification in
  `@.claude/rules/hook-rollout.md` (`py_compile`, Claude Code and Antigravity
  `dispatch.py` smoke + violation tests, exemption tests) and run the Python
  hook test suites (`@tests/hooks/test-ait-hooks-core.py`,
  `@tests/hooks/test-ait-hooks-adapters.py`,
  `@tests/hooks/test-ait-hooks-guards.py`,
  `@tests/hooks/test-ait-hooks-lifecycle.py`) plus
  `@tests/hooks/run-hook-tests.sh` (or
  `@tests/hooks/test-workflow-delegation-guard.sh` for the legacy workflow
  hook).
- **Any `hooks-manifest.json`, `register-hooks.py`, `setup-user-hooks.sh/.ps1`,
  `deploy-harness.sh/.ps1`, or `build-deploy.sh` change**:
  - Parity audit, macOS / Linux (bash):

    ```bash
    python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh
    ```

    Windows (PowerShell):

    ```powershell
    python scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh
    ```

  - Syntax checks: `bash -n scripts/setup-user-hooks.sh`, PowerShell parser on
    `scripts/setup-user-hooks.ps1`, `python3 -m py_compile scripts/register-hooks.py`.
  - Unit and isolated-`HOME` runs: `python3 tests/hooks/test-register-hooks.py`,
    `deploy-harness` tests (`@tests/deploy-harness/test-deploy-harness.sh/.ps1`),
    isolated-`HOME` `setup-user-hooks.sh/.ps1` verifying `Q-HAK-4` fail-fast
    (missing `~/.aitools/hooks/` -> exit `1`) and reverse discovery adopt/EOF,
    and an isolated-`HOME` `build-deploy.sh` run with syntax checks on generated
    `deploy/setup-user-hooks.*`.
- Verification runs by an agent or delegate MUST use an isolated `HOME`, never
  the real one (`build-deploy.sh` replaces the real dotprofile `deploy/`, `#86`).
  Propagation to a live machine after merge (`@.claude/rules/deploy-paths.md`,
  `@.claude/rules/tool-lifecycle.md` / `/tool-adopt` "Rebuild + propagate")
  runs against the real `HOME` by design.

### Cross-references

- Rollout modes, smoke tests, and observe log review checklist: `@.claude/rules/hook-rollout.md`
- Deployment types and adopt targets:
  `@.claude/rules/managed-file-deployment.md`,
  `@reference/managed-file-deployment.md`
- Delivery paths and pure-extract `build-deploy.sh`: `@.claude/rules/deploy-paths.md`
- Config read-then-merge and backup policy: `@.claude/rules/config-file-safety.md`
- Menus and non-interactive fallback: `@.claude/rules/interactive-menus.md`
- Hook portability and OS-guard exemptions: `@.claude/rules/cross-platform.md`
- Per-harness operational specs: `@reference/tool-ops-claude-code.md`,
  `@reference/tool-ops-antigravity.md`, `@reference/tool-ops-grok-build.md`
- Incidents #80, #81, #82, #86, #196: `/incident` skill (aitools repo)
