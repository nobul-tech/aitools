---
name: tool-adopt
description: "Make a managed tool supported on a platform and environment:
  confirm the registry's preferred method (running /tool-eval when there is
  none), complete the registry data, create or migrate its setup scripts,
  integrate, verify, and keep the registry and tool-lifecycle rule current.
  Use after /tool-eval, when a setup script reports no method for a
  platform, when a tool is requested from any repo, or when changing a tool
  setup script (one named by a registry lifecycle.setupScript)."
---

## Intent

**Purpose**: Carry a managed tool from "evaluated" to "supported" on each
target platform and environment, so its registry entry and setup scripts
meet the tool lifecycle rule today and the tool support decision tree once
it lands. **Scope**: Preferred-method confirmation (invoking `/tool-eval`
when missing), registry data through `/tool-registry`, setup-script creation
or migration in the aitools repo, onboarding integration, verification, and
maintenance of the registry and the tool-lifecycle rule; which steps wait
for the decision-tree machinery (M2). NOT install-method research or health
flags (`/tool-eval`). NOT the registry write process (`/tool-registry`). NOT
the managed-file review choices `[a]ccept & adopt` and `[m]erge & adopt`,
which copy the deployed file or an AI merge back to the repo (the source of
truth) and are unrelated to tool adoption (aitools
`reference/managed-file-deployment.md`). NOT framework adoption (aitools
`reference/framework-adoption.md`). **Audience**: Any agent, in any repo,
that integrates a tool, migrates a setup script, or answers a
`no method for <platform>` ERROR; the commander, who reviews every change
it writes after the commit (D-DEL5).

## This skill does the work

`/tool-adopt` is not a checklist to read: invoking it means you carry the
tool to supported in this run. You do each of these yourself:

- **Evaluate when needed**: when a target has no approved preferred method,
  run the `/tool-eval` skill now, with the commander, and bring its result
  back here (step 2).
- **Write the registry entry**: write every missing field through the
  `/tool-registry` skill as a version (step 3).
- **Write the setup scripts**: create or migrate `scripts/setup-<tool>.sh`
  and `.ps1` (step 4), wire them into the installers and build (step 5),
  and test them (step 6).

Stop only at the `/tool-eval` Phase 2 gate or when a step waits for M2;
report what remains. Every other change is written as a version, committed
and listed old -> new under "Review after" in the commit or PR body
(D-DEL5, user rule `delegation.md`).

## Where this runs

This is a user-level skill: `aitools install` deploys it to
`~/.claude/skills/` and `~/.cursor/skills/` (and
`~/.gemini/config/plugins/aitools/skills/` once Antigravity fan-out
ships; in Antigravity today, load via `read_file` — see aitools
`reference/tool-ops-antigravity.md`), so it is available in every repo.
The work it describes changes the aitools repo (`~/repos/aitools/` on
macOS/Linux, `%USERPROFILE%\repos\aitools\` on Windows): its registry,
setup scripts, installers and rules. Paths below are relative to that repo.

- In the aitools repo: run every step.
- In another repo: run steps 1-2 to scope the request, then either open the
  aitools repo in this session and continue, or open an issue on
  `nobul-tech/aitools` (`gh issue create -R nobul-tech/aitools`) with the scope and the `/tool-eval` result (RFC 0001,
  `rfcs/RFC-0001-workspace-tool-requests.md`). Do not create setup scripts
  or registry entries in the other repo.

Registry data is read and written only through the `/tool-registry` skill.
Never read or name a registry JSON file directly.

## Today and after M2

The tool support decision tree reference (`reference/tool-support-decision-tree.md`)
is written; tool registry schema 1.1, the generated tool specs
(`scripts/gen-tool-specs.py`) and the `tool_*` helpers are mission M2 work and
do not exist yet. Until they land, use the "Today" column. The "After M2"
column applies only when the `/tool-registry` skill reports schema `1.1` (the
reference existing is not enough).

| Step | Today (current rules, hand-written scripts) | After M2 |
|------|----------------------|----------|
| 3 Registry data | Fields the current `/tool-registry` skill requires | Every field in the tree reference "Tool registry schema 1.1" |
| 4 Setup scripts | `.claude/rules/script-standards.md` and `shared/rules/tool-lifecycle.md` ("Already-installed upgrade requirement", "Install cleanup", "PATH refresh after install") | The tree reference "Setup script shape after migration" |
| 5 Onboarding | As written | Plus: regenerate tool specs (`scripts/gen-tool-specs.py`) and commit them with the registry change |
| 6 Verify | Rerun-Upgrade Verification Gate (`tests/`), smoke test pattern, `bash -n`, PS1 parser | Plus: the tree reference "Test matrix" and the pre-commit "Tool support conformance" step |

## Load first (every run)

Read these before step 1; do not work from memory:

1. `shared/rules/tool-lifecycle.md` — gates, onboarding checklist, update policy
2. `shared/rules/tool-evaluation.md` — evaluation principles
3. `reference/tool-support-decision-tree.md` — read for direction; binding only after M2 (schema 1.1)
4. `/tool-registry` skill — how to read and write the registry
5. `/tool-eval` skill — the evaluation process you may have to run
6. `.claude/rules/script-standards.md`, `.claude/rules/cross-platform.md`,
   `.claude/rules/interactive-menus.md` — when you touch scripts

## Process

### 1. Scope the target

- Name the tool slug and the targets: every platform and environment where
  the registry status is `approved` or `supported`, plus the one the
  commander asked for. Record the current machine's platform and
  environment (`$AITOOLS_PLATFORM`, `$AITOOLS_ENVIRONMENT`).
- Read the entry through `/tool-registry`. Note the fields it lacks for the
  column (Today / After M2) that applies.

### 2. Preferred method per target

For each target, check that exactly one preferred method applies.

- **None, more than one, or changing an existing tool's install method**:
  invoke the `/tool-eval` skill now and run it with the commander interactively
  — automated research (official docs via the chrome-devtools skill, method
  catalog, provenance checks, and the mandatory Already-Installed Upgrade &
  Version-Transition Matrix), then the commander's decision at the Phase 2
  gate. Never skip `/tool-eval` on a method migration because the target
  manager is already approved (`shared/rules/tool-lifecycle.md` "No-skip gate
  on install-method migrations"). Return here with its recommendation; write it
  through `/tool-registry` as a version and list it old -> new under "Review
  after".
- Do not continue a target without an approved preferred method. After M2 a
  setup script for that target ends at NO-METHOD, which is the correct state
  until the evaluation lands.

### 3. Registry data

Write every registry field the entry lacks for each target platform (the
column that applies), including the update channel once schema 1.1 exists.
After M2, validate the entry against the tree reference "Pre-commit
conformance check", checks 1-6. Take the values from `/tool-eval` research
only, never from memory.

Write all the registry changes together through `/tool-registry`, as one
version, and list each old -> new under "Review after".

### 4. Setup scripts

Create or migrate `scripts/setup-<tool>.sh` and `.ps1` (always both):

- Today: follow `.claude/rules/script-standards.md` block order, logging,
  summary rows and external-command error handling; install via the
  approved preferred method; detect and replace old installs from
  non-preferred sources (`shared/rules/tool-lifecycle.md` "Install
  cleanup").
- **Already-installed upgrade branch (REQUIRED on every supported OS/channel)**:
  - Every supported platform branch in `scripts/setup-<tool>.sh` (macOS, Linux)
    and `.ps1` (Windows) MUST run the `/tool-eval`-verified upgrade command
    when the tool is already installed — never silently skip on `command -v` /
    `Get-Command`.
  - **Provenance check before upgrade**: Confirm the detected binary came from
    the preferred channel (never bare `command -v` where system/bundled
    binaries such as macOS `/usr/bin/perl`, `/usr/bin/bash`, or Git Bash `perl`
    shadow the preferred install). Replace non-preferred installs
    install-first: verify the preferred binary works before removing the old
    one.
  - **Ban `"No installed package"` false-OK**: In `winget upgrade` output
    checks, NEVER treat `"No installed package"` as equivalent to
    `"No available upgrade"` / `"already up to date"`. `"No installed package"`
    means the binary on PATH was installed outside winget and will not upgrade
    through winget — treat it as non-preferred detection/migration or an
    explicit warning.
  - **Approved exceptions only**: Omit unpinned latest upgrades ONLY when the
    tool qualifies for an approved `# Upgrade-Policy:` exception in
    `shared/rules/tool-lifecycle.md` (`vendor-auto-update` for desktop GUI
    apps, or `supply-chain-hash-pin` for hash-pinned dependencies), declared in
    BOTH the script header (`# Upgrade-Policy: <value>`) and the tool's
    `/tool-registry` `updatePolicy` field.
- After M2: shape per the tree reference "Setup script shape after
  migration" (bash and PowerShell): lib, OS guard, spec,
  `rc=0; tool_support_run ... || rc=$?` (never a bare call under `set -e`),
  exit 2 on abort, tool-specific steps only when `rc` is 0, exit footer.
  Remove every hand-written install, upgrade, detection, and removal block
  the helpers now own. `custom` kinds define `tool_custom_install` /
  `Invoke-ToolCustomInstall`.
- Keep tool-specific post-config (auth checks, GOPATH, NSS trust) after the
  install, and only when the script did not exit 2.
- For plans touching 3+ code files, the sub-agent batch pattern (verbatim
  edits, fresh sub-agent per 2-3 file batch, verification between) is in
  `reference/plan-execution-detail.md`; the rule that required it was
  retired on 2026-10-31.

### 5. Onboarding checklist (first support on a platform)

Implement: setup script pair; installer step in
`scripts/aitools-install.sh/.ps1`; `scripts/build-deploy.sh` copy block; auth
status check when the tool needs auth; registry entry (through
`/tool-registry`); `shared/claude-shared.md` Managed CLI Tools row and the
same row in `<userRepoPath>/claude/CLAUDE.md` (the dotprofile template is
read first); check script `TOOL_CMDS` entries; deployment types table for a
new file type; `reference/evaluations/<tool>-*.md` evaluation provenance;
tool skill in `shared/skills/<tool>/` when the tool has one. (No "CLAUDE.md
deploy list" item: that list no longer exists — open incident #65.)

Write every item as a version and commit it; nothing waits for approval
before it is written (D-DEL5). The commit or PR body lists each change
old -> new under "Review after": the registry entry, both Managed CLI Tools
rows, the `TOOL_CMDS` entries and the deployment types table included.

After M2, regenerate tool specs (`scripts/gen-tool-specs.py`) and commit them
with the registry change. Rebuild and verify under an isolated `HOME` (never
run `build-deploy.sh` or any `setup-user-*` / `deploy-harness` script against
the real `HOME` from an agent — `build-deploy.sh` replaces the real dotprofile
`deploy/`, with a backup and atomic swap since d65623b, but still a change to
the commander's dotprofile):

- macOS / Linux (bash): `bash scripts/build-deploy.sh` (verify the new
  `setup-<tool>.sh/.ps1` pair is in the generated `deploy/`), sibling user
  deployers as applicable (`bash scripts/setup-user-claude.sh`,
  `bash scripts/setup-user-cursor.sh`, and planned `setup-user-antigravity.sh`),
  then `bash scripts/check-pre-push.sh` before pushing (and
  `bash scripts/check-post-push.sh` after the PR lands on `origin/main`).
- Windows (PowerShell): `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/setup-user-claude.ps1`
  (and `scripts/setup-user-cursor.ps1` or planned `setup-user-antigravity.ps1`
  as applicable), then
  `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-pre-push.ps1`
  before pushing (and `scripts/check-post-push.ps1` after the PR lands on
  `origin/main`).

### 6. Verify

- **Mandatory Rerun-Upgrade Verification Gate**: Before a PR ships, test every
  changed `scripts/setup-<tool>.sh` and `.ps1` under an isolated `HOME` / stub
  harness covering all four required cases, and commit the test suite under
  `tests/` registered in `.github/workflows/check.yml` so CI prevents
  regressions permanently:
  1. **Fresh install** — tool absent -> preferred install command executes and
     reports `OK`.
  2. **Already installed (outdated)** — tool present at an older patch (and
     older minor/major for version-managed tools) -> confirms the upgrade
     command executes with the expected upgrade flags (not a no-op or silent
     skip).
  3. **Already installed (up-to-date)** — tool already at latest (or matching
     hash pin) -> exits `0` with `OK` and zero spurious warnings/errors.
  4. **Already installed (non-preferred channel)** — binary present from a
     non-preferred source (system binary, standalone installer, non-winget
     install) -> migrates install-first or warns explicitly (never reports
     silent false-`OK`).
- Smoke test each changed script under an isolated `HOME`
  (`.claude/rules/smoke-test-pattern.md`: log to file, check exit code).
- `bash -n` and the PS1 parser on every changed script.
- After M2: run the tree reference "Test matrix" for each changed script and
  the pre-commit "Tool support conformance" step, and spot-check one leaf's
  log line and summary row against the reference "Leaves: log line, summary
  row, ACTION, exit".

### 7. Maintain (every run, before reporting)

- **Registry**: record verified versions and dates per platform through
  `/tool-registry`; mark health flags that changed via `/tool-eval`.
- **Rule**: if this run settled a decision the tool-lifecycle rule does not
  state (a new channel, a new menu option, a new deviation from the decision
  tree), write the `shared/rules/tool-lifecycle.md` edit as a version and
  list it under "Review after" — do not leave the decision only in a script
  or a plan.
- **Reference**: after M2, new probe kinds, install kinds, or leaves go into
  `reference/tool-support-decision-tree.md` (a version, listed under
  "Review after").

### 8. Report

Targets and their final state on this machine, registry fields changed
(old -> new, for "Review after"), scripts changed, tests run with results, open items,
and `INCIDENT:` lines for deviations found.

## What this skill does NOT do

- Does NOT research or choose install methods — `/tool-eval`
- Does NOT read or write the registry directly — `/tool-registry`
- Does NOT touch the managed-file review choices (`[a]ccept & adopt`,
  `[m]erge & adopt`)
- Does NOT remove a tool installed from an unknown source
- Does NOT create setup scripts or registry entries outside the aitools repo
- Does NOT push to main, merge, or tag; code changes ship on a branch with a PR (D-DEL4)

## Cross-References (aitools repo paths)

- Lifecycle rule: `shared/rules/tool-lifecycle.md`
- Decision tree: `reference/tool-support-decision-tree.md`
- Framework: `reference/framework-tool-lifecycle.md`
- Evaluation: `/tool-eval`, `shared/rules/tool-evaluation.md`
- Tool operations and harness behavior: `/tool-ops`
- Registry: `/tool-registry`
- Workspace tool requests from other repos: `rfcs/RFC-0001-workspace-tool-requests.md`
- Profile exceptions contract: `reference/user-repo.md` (`profiles.<machineId>.toolExceptions`)
