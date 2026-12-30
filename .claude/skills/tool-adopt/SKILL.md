---
name: tool-adopt
description: "Use when making a managed tool or managed library supported on a
  platform and environment in the aitools repo; after /tool-eval passes Phase 2;
  when a setup script reports no method for a platform; when a workspace tool
  request arrives from another repo; or when creating, migrating, fixing, or
  upgrading a tool setup script."
---

# Tool Adoption

## Intent

### Purpose

Carry a managed tool or managed library from evaluated to supported on each
target platform and environment inside the `aitools` repo so its registry entry,
setup scripts, installers, checks, and tests satisfy
`.claude/rules/tool-lifecycle.md` today and
`reference/tool-support-decision-tree.md` after M2.

### Scope

Project-scoped onboarding and setup-script migration inside the `aitools`
working tree: Under Evaluation guard, install command verification gate,
preferred-method confirmation, registry completion, setup-script creation or
migration, managed libraries onboarding, PATH refresh, onboarding integration,
rerun-upgrade verification, and lifecycle maintenance. Excludes install-method
research (`/tool-eval`), registry CRUD (`/tool-registry`), managed-file deploy
choices `[a]ccept & adopt` / `[m]erge & adopt`
(`reference/managed-file-deployment.md`), and framework adoption
(`reference/framework-adoption.md`).

### Audience

Agents working inside an `aitools` repo session that onboard a tool or managed
library, migrate or fix a setup script, or resolve a `no method for <platform>`
error; the commander reviewing changes after commit (D-DEL5).

## This skill does the work

`/tool-adopt` is an execution recipe, not a passive checklist: invoking it means
carrying the tool to supported in this run:

- **Evaluate when needed**: when a target lacks an approved preferred method or
  is migrating install methods, run `/tool-eval` with the commander and bring
  its result back here (Step 2).
- **Write the registry entry**: write every missing field through
  `/tool-registry` as a version (Step 3).
- **Write and verify the setup scripts**: create or migrate
  `scripts/setup-<tool>.sh` and `.ps1` (Step 4), wire installers and build
  (Step 5), and verify (Step 6).

Stop only at the `/tool-eval` Phase 2 gate or when a step waits for M2; report
what remains. Write every other change as a version, commit it, and list
old -> new under `"Review after"` in the commit or PR body (D-DEL5, user rule
`delegation.md`).

## Where this runs

This is a **project skill** (`.claude/skills/tool-adopt/`), loaded only in
`aitools` repo sessions and NOT deployed to user scope. All paths below resolve
from the `aitools` repo root (`~/repos/aitools/` on macOS/Linux,
`%USERPROFILE%\repos\aitools\` on Windows). In Antigravity sessions on
`aitools`, read `.claude/skills/tool-adopt/SKILL.md` directly via `read_file`
(`reference/tool-ops-antigravity.md`).

Workspace tool requests originating in another repo follow
`rfcs/RFC-0001-workspace-tool-requests.md`: run `/tool-eval` there, then switch
to an `aitools` session or open an issue via
`gh issue create -R nobul-tech/aitools`. Never create setup scripts or registry
entries outside the `aitools` repo.

Read and write registry data exclusively through `/tool-registry`. Never read or
name a registry JSON file directly.

## Today and after M2

`reference/tool-support-decision-tree.md` is written; tool registry schema
`1.1`, the generated tool specs
(`scripts/gen-tool-specs.py`) <!-- path-ref: ignore (planned: M2 B1) -->
and the `tool_*` helpers are mission M2 work and do not exist yet. Use the
"Today" column until `/tool-registry` reports schema `1.1` (the reference
existing alone is not enough).

| Step | Today (current rules, hand-written scripts) | After M2 |
| --- | --- | --- |
| 3 Registry data | Fields `/tool-registry` requires today | Every field in `reference/tool-support-decision-tree.md` "Tool registry schema 1.1" |
| 4 Setup scripts | `.claude/rules/script-standards.md`, `.claude/rules/tool-lifecycle.md`, and Step 4 gates below | Decision tree "Setup script shape after migration" |
| 5 Onboarding | As written below | Plus: regenerate tool specs (`scripts/gen-tool-specs.py`) and commit with the registry change <!-- path-ref: ignore (planned: M2 B1) --> |
| 6 Verify | Rerun-Upgrade Verification Gate (`tests/`), smoke test pattern, `bash -n`, PS1 parser | Plus: decision tree "Test matrix" and pre-commit "Tool support conformance" |

## Load first (every run)

Read these before Step 1; do not work from memory:

1. `.claude/rules/tool-lifecycle.md` — hard-stop lifecycle gates and onboarding
   invariants
2. `/tool-eval` — ranked evaluation principles, Phase 2 gate, upgrade matrix,
   and Incident `#186` no-skip migration gate
3. `reference/tool-support-decision-tree.md` — direction today; binding after M2
   (schema `1.1`)
4. `/tool-registry` — governed registry reads and writes
5. `.claude/rules/script-standards.md`, `.claude/rules/cross-platform.md`, and
   `.claude/rules/interactive-menus.md` — whenever touching scripts

## Process

### 1. Scope the target

- Name the tool slug and every target platform/environment where the registry
  status is `approved` or `supported`, plus the one the commander asked for.
  Record this machine's `$AITOOLS_PLATFORM` and `$AITOOLS_ENVIRONMENT`.
- Read the entry through `/tool-registry` and list missing fields for the active
  column (Today / After M2).
- **Under Evaluation guard**: tools with `evaluating` status on ALL platforms
  MUST NOT have any of these 5 artifacts:
  1. Setup scripts in `scripts/`
  2. Entries in `scripts/aitools-install.sh/.ps1`
  3. Aliases in `shared/shell/`
  4. Build pipeline entries in `scripts/build-deploy.sh`
  5. Entry in the `CLAUDE.md` Managed CLI Tools table (`shared/claude-shared.md`
     or `<userRepoPath>/claude/CLAUDE.md`)

### 2. Preferred method and verification gate

- **Preferred method check**: verify exactly one approved preferred method per
  target. If none exists, more than one exists, or you are migrating an existing
  tool's install method, invoke `/tool-eval` now and run it with the commander:
  official docs discovery, method catalog, provenance checks, the 6-row
  Already-Installed Upgrade and Version-Transition Matrix, and the commander's
  decision at `/tool-eval` "Phase 2 gate" (hard stop). Never skip `/tool-eval`
  on an install-method migration because the target manager is already approved
  (`/tool-eval` "No-skip gate on install-method migrations", Incident `#186`).
  Do not continue a target without an approved preferred method (after M2, a
  setup script ends at `NO-METHOD`).
- **Install command verification gate**: before writing or modifying a setup
  script for any managed tool — covering **new onboarding, install-method
  migration, bug fixes, upgrades, platform additions, and install-failure
  RCA** — verify the current upstream install AND already-installed upgrade
  commands in a real browser (`chrome-devtools` skill, or Antigravity `browser`
  subagent per user rule `web-sources.md`): the official README or docs
  install/upgrade sections, GitHub releases page, and package-manager presence
  (Homebrew, crates.io, npm, winget, apt). **Record the findings, date, and
  source URL through `/tool-registry` FIRST, then change the scripts to match.**
  The same gate applies to `BuildPrereqs` entries and `BuildFailureSignatures`
  remedies.

### 3. Registry data

Write every missing registry field for each target platform through
`/tool-registry` as one version, taking values from `/tool-eval` research only
(never from memory). Include the update channel once schema `1.1` exists; after
M2 validate checks 1-6 of the decision tree "Pre-commit conformance check". List
every change old -> new under `"Review after"`.

### 4. Setup scripts

Create or migrate both `scripts/setup-<tool>.sh` and `scripts/setup-<tool>.ps1`:

- **Today baseline**: follow `.claude/rules/script-standards.md` block order,
  logging, summary rows, and external-command error handling; install via the
  approved preferred method; detect and remove old installs from non-preferred
  sources (install-first: verify the preferred binary works before removing the
  old one, preventing PATH shadowing).
- **Already-installed upgrade branch (REQUIRED on every supported OS/channel)**:
  - Every supported platform branch in `scripts/setup-<tool>.sh` (macOS, Linux),
    `scripts/setup-<tool>.ps1` (Windows), and every inline installer step in
    `scripts/aitools-install.sh/.ps1` MUST run the `/tool-eval`-verified upgrade
    command when the tool is already installed — never silently skip on
    `command -v` / `Get-Command`.
  - **Provenance check before upgrade**: confirm the detected binary came from
    the preferred channel (never bare `command -v` where system/bundled binaries
    such as macOS `/usr/bin/perl`, `/usr/bin/bash`, or Git Bash `perl` shadow
    the preferred install).
  - **Ban `"No installed package"` false-OK**: in `winget upgrade` checks, NEVER
    treat `"No installed package"` as `"No available upgrade"` /
    `"already up to date"` — it means the binary on PATH was installed outside
    winget and will not upgrade through winget. Treat it as non-preferred
    detection/migration or an explicit warning.
  - **Version-manager and side-by-side tools**: tools managed by a version
    manager or supporting side-by-side minor/major versions (e.g., `uv`-managed
    Python, `rustup`, Node.js) MUST NOT hardcode a stale minor version without a
    documented upgrade and transition policy (verified via `/tool-eval` and
    recorded via `/tool-registry`) covering:
    1. Same-minor patch upgrades on rerun
    2. Cross-minor and cross-major transitions (replace vs install-alongside)
    3. Default-shim and PATH updates verified before uninstalling an old version
    4. Idempotent reruns when already on the latest stable release
  - **Approved `# Upgrade-Policy:` exceptions (closed list)**: omit unpinned
    latest upgrades ONLY for:
    - `# Upgrade-Policy: vendor-auto-update` — desktop GUI apps with
      vendor-verified native auto-update where a package-manager upgrade can
      force-close a live IDE or app session (e.g., Antigravity GUI apps, Cursor,
      VS Code, Claude Desktop). Companion CLIs (e.g., `agy`) MUST still upgrade
      on rerun.
    - `# Upgrade-Policy: supply-chain-hash-pin` — explicitly hash-pinned
      dependencies converging to a committed pin file on rerun (e.g., `pywinpty`
      via `scripts/requirements-pywinpty.txt`; pin cadence tracked in GitHub
      issue `#238`).
    - Every exception MUST be recorded in BOTH `/tool-registry` (`updatePolicy`)
      AND the script header (`# Upgrade-Policy: <value>`).
  - **Not exempt**: headless/browser CLI dependencies
    (`scripts/setup-google-chrome.sh` in `claude-code-web`), shells
    (`scripts/setup-bash.sh/.ps1`), and all other CLI tools MUST upgrade on
    rerun.
- **PATH refresh after install**: when installed via a package manager, the
  binary may not yet be on PATH. Do not hardcode package manager paths. Ask the
  user to relaunch the active AI harness or terminal (Claude Code, Cursor / Grok
  Build, or Antigravity), then verify.
- **After M2**: shape per decision tree "Setup script shape after migration"
  (lib, OS guard, spec, `rc=0; tool_support_run ... || rc=$?`, exit 2 on abort,
  tool-specific steps only when `rc` is 0, exit footer; `custom` kinds define
  `tool_custom_install` / `Invoke-ToolCustomInstall`). Remove hand-written
  install, upgrade, detection, and removal blocks owned by the helpers.
- **Post-config**: keep tool-specific post-config (auth checks, `GOPATH`, NSS
  trust) after install, only when exit code is not 2. For plans touching 3+ code
  files, see `reference/plan-execution-detail.md`.

### 5. Onboarding checklist (first support on a platform)

Implement all applicable artifacts:

- `scripts/setup-<tool>.sh` and `.ps1`
- `scripts/aitools-install.sh/.ps1` — add installer step
- `scripts/build-deploy.sh` — add copy block pair
- Auth status check in setup scripts (when auth is required)
- Registry entry via `/tool-registry`
- `shared/claude-shared.md` Managed CLI Tools row and the same row in
  `<userRepoPath>/claude/CLAUDE.md` (dotprofile template is read first; omitted
  for managed libraries; no deploy list — incident `#65`)
- Check script `TOOL_CMDS` entries
- `.claude/rules/managed-file-deployment.md` deployment types table (only if
  introducing a new file type)
- `reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md` provenance record
- Optional user-level skill in `shared/skills/<tool>/` (when the tool has one)

#### Managed libraries

A managed library is a package other code imports rather than a command on PATH
(first case: `pywinpty`, commander 2026-11-14: `"/tool-adopt pywinpty"`):

- Receives full onboarding above EXCEPT the Managed CLI Tools rows in
  `shared/claude-shared.md` and `<userRepoPath>/claude/CLAUDE.md`.
- Its `TOOL_CMDS` version check is an import or package-metadata command, not a
  `--version` flag.
- When it has a pin file (version and hashes, e.g.,
  `scripts/requirements-pywinpty.txt`), the pin file is the source of truth: its
  `/tool-registry` entry names the pin and does not copy it.

Write every item as a version and commit it; list each change old -> new under
`"Review after"` in the commit or PR body (D-DEL5). After M2, regenerate tool
specs with
`scripts/gen-tool-specs.py` <!-- path-ref: ignore (planned: M2 B1) -->
and commit them with the registry change.

Rebuild and verify under an isolated `HOME` with a copy of the dotprofile
(confirm the new `setup-<tool>.sh/.ps1` pair is in generated `deploy/`; agents
MUST NEVER run `scripts/build-deploy.sh` or any `setup-user-*` /
`deploy-harness` script against the real `HOME`; ship `aitools` via PR and
dotprofile to `main`):

macOS / Linux (bash):

```bash
bash scripts/build-deploy.sh
bash scripts/setup-user-claude.sh
bash scripts/setup-user-cursor.sh
bash scripts/setup-user-antigravity.sh
bash scripts/check-pre-push.sh
# After PR lands on origin/main:
bash scripts/check-post-push.sh
```

Windows (PowerShell):

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/setup-user-claude.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/setup-user-cursor.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/setup-user-antigravity.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-pre-push.ps1
# After PR lands on origin/main:
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-post-push.ps1
```

### 6. Verify

- **Mandatory Rerun-Upgrade Verification Gate**: before shipping a PR, test
  every changed `scripts/setup-<tool>.sh` and `.ps1` under an isolated `HOME` /
  stub harness covering all 4 cases, and commit the test suite under `tests/`
  registered in `.github/workflows/check.yml`:
  1. **Fresh install** — tool absent -> preferred install executes and reports
     `OK`.
  2. **Already installed (outdated)** — tool present at an older patch (and
     older minor/major for version-managed tools) -> confirms upgrade executes
     with expected flags (no no-op or silent skip).
  3. **Already installed (up-to-date)** — tool already at latest (or matching
     hash pin) -> exits `0` with `OK` and zero spurious warnings/errors.
  4. **Already installed (non-preferred channel)** — binary present from a
     non-preferred source -> migrates install-first or warns explicitly (never
     silent false-`OK`).
- Smoke test each changed script under an isolated `HOME`
  (`.claude/rules/smoke-test-pattern.md`: log to file, check exit code).
- Validate script syntax on both halves:

macOS / Linux (bash):

```bash
bash -n scripts/setup-<tool>.sh
```

Windows (PowerShell):

```powershell
pwsh -NoProfile -Command '$e = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile("scripts/setup-<tool>.ps1", [ref]$null, [ref]$e); if ($e) { $e; exit 1 }'
```

- After M2: run the decision tree "Test matrix", pre-commit "Tool support
  conformance", and spot-check one leaf's log line and summary row.

### 7. Maintain (every run, before reporting)

- **Registry**: record verified versions and dates per platform via
  `/tool-registry`; update changed health flags via `/tool-eval`.
- **Rule**: if this run settled a lifecycle decision not yet stated in
  `.claude/rules/tool-lifecycle.md`, write the `.claude/rules/tool-lifecycle.md`
  edit as a version and list it under `"Review after"`.
- **Reference**: after M2, record new probe kinds, install kinds, or leaves in
  `reference/tool-support-decision-tree.md` (listed under `"Review after"`).

### 8. Report

Report targets and final state on this machine, registry fields changed
(old -> new for `"Review after"`), scripts changed, tests run with results, open
items, and `INCIDENT:` lines for any deviations found.

## What this skill does NOT do

- Does NOT research or choose install methods (`/tool-eval`)
- Does NOT read or write the registry directly (`/tool-registry`)
- Does NOT touch managed-file review choices (`[a]ccept & adopt`,
  `[m]erge & adopt`)
- Does NOT remove a tool installed from an unknown source
- Does NOT create setup scripts or registry entries outside the `aitools` repo
- Does NOT push to `main`, merge, or tag; code ships on a branch with a PR
  (D-DEL4)

## Cross-References

- Lifecycle rule (aitools project rule): `.claude/rules/tool-lifecycle.md`
- Decision tree: `reference/tool-support-decision-tree.md`
- Framework: `reference/framework-tool-lifecycle.md`
- Evaluation principles, Phase 2 gate, and Incident `#186`: `/tool-eval`
- Tool operations and harness behavior: `/tool-ops`
- Registry access: `/tool-registry`
- Workspace tool requests from other repos:
  `rfcs/RFC-0001-workspace-tool-requests.md`
- Profile exceptions contract: `reference/user-repo.md`
  (`profiles.<machineId>.toolExceptions`)
