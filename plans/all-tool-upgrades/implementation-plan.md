# All-Tool Upgrades Implementation Plan

## Intent

### Purpose

Deliver a decision-complete, wave-ordered TDD implementation plan so
`aitools install` upgrades every managed tool through its approved preferred
distribution channel across macOS, Windows 11, Linux, `claude-code-web`, and
`cursor-cloud`, extending the verified `PR #240` Python (`uv`) architecture and
closing Incident `#187`.

### Scope

Covers end-to-end `--dry-run` / `--force` flag propagation across the `aitools`
entry points and installers; automated upgrade-policy enforcement via
`scripts/check-tool-upgrades.py`; `TOOL_CMDS` freshness parity; all 23 managed
tools in the tool registry (`/tool-registry` skill); two embedded/un-graduated
dependencies (`git`, `ripgrep`); upgrade standards for three upcoming tools
(`markdownlint-cli2`, `codex`, `opencode`); MDM `scripts/build-deploy.sh`
equivalence; and 4-case CI rerun-upgrade test suites. Structured for direct
promotion to `plans/all-tool-upgrades/implementation-plan.md` under the
`CLAUDE.md` Channel exception.

### Audience

Commander Jose (for plan review and Phase 2 / RFI approvals), Session
Commanders orchestrating multi-wave implementation, and fresh implementation or
review delegates executing individual tasks with no prior session context.

---

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> `superpowers:subagent-driven-development` (adapted per `aitools` `/delegate`
> and D-DEL6) or `superpowers:executing-plans` to implement this plan
> task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ensure `aitools install` upgrades every managed tool (and enforces
approved exceptions) on rerun across all supported platforms and environments,
with Python-style `[u/i/s/x]` transition handling wherever minor/major releases
do not auto-upgrade, backed by automated compliance checks and CI tests.

**Architecture:** Extend the verified `PR #240` (`v0.102.0`, `setup-python` +
`setup-uv`) architecture across 7 parallel-friendly waves: Wave 0 fixes broken
`--dry-run` / `--force` flag propagation and introduces standalone Python
3.10+ stdlib enforcement (`scripts/check-tool-upgrades.py` in warn mode);
Waves 1-3 remediate all non-migration tools alongside 4-case isolated-`HOME` CI
suites; Wave 4 executes mandatory `/tool-eval` + Phase 2 commander approval
gates (`node`, `grok-build`/`ripgrep`, `go` Linux, `typst` Linux, `datadog-pup`
Linux, `pwsh`, `git`); Wave 5 ships each post-approval migration (including
Python-style `[u/i/s/x]` LTS major transitions for `node`); and Wave 6 flips
compliance checks to `strict` mode and closes Incident `#187`.

**Tech Stack:** Bash (POSIX + macOS `/bin/bash` 3.2 compatible), PowerShell 7
(`pwsh`, no UTF-8 BOM), Python 3.10+ stdlib (checkers & PTY runner), Perl 5
(core `JSON::PP`, `scripts/check-menu-parity.pl`, and
`scripts/check-ci-suites.pl`), and GitHub Actions (`.github/workflows/check.yml`).

**Spec:** `shared/rules/tool-lifecycle.md` ("Already-installed upgrade
requirement", "Install command verification gate", "No-skip gate on
install-method migrations"), `reference/evaluations/python-uv-2026-12-12.md`,
`PR #240`, Incident `#186` and Incident `#187` (via `/incident` skill), and
`reference/tool-dependencies-and-order.md`.

---

## Executive Audit Status (Active No-Ops and Gaps)

Per `.claude/rules/script-standards.md` ("When analyzing code"), three critical
inactive features and gaps are called out up front:

1. **FEATURE `aitools install --dry-run` IS CURRENTLY INACTIVE (DROPPED BEFORE
   THE INSTALLER):** Both `scripts/aitools:1401,2146-2166` and
   `scripts/aitools.ps1:2127-2151` consume `--dry-run` / `-DryRun` and omit it
   when launching `aitools-install.{sh,ps1}`, causing live mutations during dry
   runs. Direct `aitools-install.sh --force` logs `"Unknown option: --force"`
   and exits `0` without running (`:47-51,76`); direct `aitools-install.ps1
   -Force` throws `ParameterBindingException` (`:10-16`). Inline installer
   steps plus 23 of 32 non-user tool setup scripts (11 `.sh`/`.ps1` pairs and
   `setup-google-chrome.ps1`) also ignore `AITOOLS_DRY_RUN=1`.
2. **ALREADY-INSTALLED UPGRADES ARE CURRENTLY INACTIVE OR PARTIAL FOR 20 OF 23
   MANAGED TOOLS:** Only 3 managed tools (`brew` on macOS, `uv`, and `python`
   from `PR #240`) achieve `Full` upgrade behavior (and `setup-uv.{sh,ps1}`
   still ignores `AITOOLS_DRY_RUN=1`). Three tools (`pywinpty`, `antigravity`,
   `antigravity-ide`) qualify for approved `# Upgrade-Policy:` exceptions, yet
   **0 scripts** in `scripts/` carry `# Upgrade-Policy:` headers and **0 of 23**
   tools carry `updatePolicy` in `/tool-registry` today.
3. **16 OF 23 MANAGED TOOLS HAVE ZERO DEDICATED SETUP/UPGRADE CI TESTS:** Only
   5 test directories exist (`brew`, `uv`, `python`, `pywinpty`, `antigravity`,
   covering 7 tools). Inline `node` (Step 6) and `claude-code` (Step 15) lack
   standalone setup scripts and are missing from MDM `scripts/build-deploy.sh`.
   **No GitHub issue exists yet** tracking systemic all-tool upgrades (ready to
   file from the companion issue body).

---

## Global Constraints

Every task in this plan inherits all constraints below verbatim:

1. **Read-only governance & skill-gated registries
   (`.claude/rules/governed-data-access.md`):**
   Read and update tool entries only through `/tool-registry` and incidents
   only through `/incident`. Never put raw governed-JSON paths in plans, rules,
   references, or `CLAUDE.md`.
2. **Already-installed upgrade requirement (`shared/rules/tool-lifecycle.md`):**
   Every managed-tool setup script must upgrade through its preferred channel
   on rerun. Never short-circuit with bare `command -v` / `Get-Command` `OK`
   returns. Never treat winget `'No installed package'` as `'already up to
   date'`. Approved exceptions are closed to desktop GUI `vendor-auto-update`
   and pin-file `supply-chain-hash-pin`; headless Chrome, `nss-tools`, `bash`,
   and all CLIs are NOT exempt (Commander RFI `689c-6`).
3. **Install command verification & no-skip migration gates
   (`shared/rules/tool-lifecycle.md`):**
   Before editing ANY setup script, verify current upstream install and upgrade
   commands through a real browser (`chrome-devtools` skill or Antigravity
   `browser` subagent per `shared/rules/web-sources.md`). Changing a tool's
   install method on any platform triggers a **mandatory `/tool-eval`** (6-row
   Already-Installed Upgrade & Version-Transition Matrix recorded in
   `reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md`) and **hard-stop
   Phase 2 commander approval** before writing integration code (Incident
   `#186`).
4. **F1 ("install first, clean up second"):** Never uninstall an existing
   working non-preferred binary (npm, cargo, conda, choco, old Homebrew tap,
   old Python minor, old Node major) until the replacement install succeeds and
   is verified on `PATH`.
5. **Cross-platform & bash 3.2 parity (`.claude/rules/cross-platform.md`,
   `.claude/rules/script-standards.md`):** Ship paired `.sh` and `.ps1` scripts
   with OS guards, logging init, exit footers, `--dry-run` / `AITOOLS_DRY_RUN=1`
   and `--force` / `AITOOLS_FORCE=1` support, `OK` status `<= 30` chars, no
   UTF-8 BOM in `.ps1`, POSIX `+x` on `.sh` (`git update-index --chmod=+x`),
   macOS `/bin/bash` 3.2 compatibility, zero `grep -P` or early-exit `pipefail`
   readers, and equal bash + PowerShell CLI examples in docs.
6. **MDM & CI parity (`.claude/rules/deploy-paths.md`,
   `scripts/check-ci-suites.pl`):**
   Every standalone `scripts/setup-<tool>.{sh,ps1}` gets a
   `scripts/build-deploy.sh`
   copy block verified under an isolated `HOME` (never real `HOME`). Every new
   test suite uses isolated `HOME`, `env -i` (POSIX),
   `AITOOLS_SKIP_REFRESH_PATH=1`
   and `nobom` check (Windows), and single-line `run:` steps in
   `.github/workflows/check.yml` (`macos` bash 5 + `/bin/bash` 3.2, `linux`,
   `windows`) to satisfy FO-0 (`scripts/check-ci-suites.pl`).
7. **USO standing orders (`~/.claude/CLAUDE.md`):** Never use `npx`, `bunx`, or
   `npm exec`. In agent shell calls (`Bash` / `run_command`), use simple
   one-step commands only (no `&&`, `||`, `;`, `$(...)`, backticks); write
   temp scripts, commit messages (`git commit -F`), and PR bodies
   (`gh pr create --body-file`) in `<root>/.scratch/session-<id>/`. Never run
   `aitools`, `aitools-install`, `setup-*`, `deploy-harness`, or
   `build-deploy.sh` against real `HOME`.

## Recursive Quality & Verification Contract (Mandatory — Pass Down Verbatim)

Applies to this session, every v1 mission, and every nested delegate. Under
D-DEL6, `aitools` rules, `/delegate`, `/scratch`, USO standing orders, and
Antigravity `send_message` hand-back win every conflict with Superpowers.

### (a) Required Superpowers Skills by Task Type (`~/repos/superpowers/skills/`)

- **Skills, rules, reference docs, plans:** Read `writing-skills/SKILL.md` +
  `writing-skills/references/{discovery,bulletproofing}.md` (and
  `writing-plans/SKILL.md` for plans), plus `aitools`
  `shared/skills/intent-writing/SKILL.md` + `references/shape.md`. Enforce:
  `"Use when..."` triggers-only skill `description`, positive recipes for
  shaping vs rationalization tables for discipline, heading-shape `Intent`
  (`Purpose`/`Scope`/`Audience`), and dual bash + PowerShell CLI examples.
- **Python, shell, or hook code:** Read `test-driven-development/SKILL.md`.
  Iron Law: watch a failing test (RED) before production code, write minimal
  passing code (GREEN), run affected project suites + `check-pre-commit` /
  `check-pre-push`, and record verbatim RED + GREEN evidence in the AAR/PR.
- **Multi-task orchestration:** Read `subagent-driven-development/SKILL.md`.
  Adapt per D-DEL6: write `/delegate` briefs/ledgers in `.scratch/session-<id>/`
  (never delete scratch), keep `Model: "inherit"` in Antigravity, follow
  `subagent-first.md` (leaf tasks/reviewers do not spawn sub-delegates), and
  hand back complete `/delegate` AARs via `send_message`.
- **Code or PR review:** Read `requesting-code-review/SKILL.md` +
  `code-reviewer.md`. Post PR reviews via `gh pr comment --body-file` (never
  `gh pr review --approve` / `--request-changes`).
- **Before ANY completion claim, commit, PR, or AAR:** Read
  `verification-before-completion/SKILL.md`. Iron Law: run fresh verification
  commands, inspect full output and exit codes, and cite evidence verbatim.

### (b) Adapted `md-lint` Gate (Every Created or Modified `.md` File)

- Never use `npx`, `bunx`, or `npm exec` (Managed CLI Tools).
- Run `python3 <MD_LINT_SCRIPT> --check-intent <changed.md ...>` (session
  scratch `check-markdown.py` until promoted to `scripts/check-markdown.py`),
  plus `python3 scripts/check-path-refs.py` (and
  `bash tests/skills/test-skill-size.sh` if any `shared/skills/*/SKILL.md`
  changed). Fix all errors before claiming done.

### (c) Independent Reviewer Gate

- Every PR or deliverable touching docs, rules, skills, or plans gets a fresh,
  read-only adapted **`doc-reviewer`** subagent (8-check `aitools` checklist:
  intent, verbatim facts, links/paths, single-source/contradictions, `md-lint` +
  size budgets, ASCII diagram hygiene, `writing-skills`/clarity,
  `VERDICT: PASS | BLOCKERS`). Resolve every `BLOCKER` before completion.
- Every code PR also gets an independent `code-reviewer` subagent before merge.

### (d) Recursive Pass-Down (Mandatory)

Every delegate that launches a subagent or workflow MUST pass this entire
`Recursive Quality & Verification Contract` verbatim in the child's mission
brief and prompt alongside `/delegate` RC001 and `aitools-bootstrap.md` Step 3.

---

## Review Focus

The seven highest-risk failure modes that silent assumptions miss — each pinned
directly to a concrete owning task test:

1. **Winget `'No installed package'` / `'already installed'` false-OK on
   non-winget Windows installs (`setup-go.ps1:107`, `setup-gh-cli.ps1`,
   `setup-pandoc.ps1`, `setup-typst.ps1`, `setup-node.ps1`, `setup-perl.ps1`):**
   A tool installed via MSI, Scoop, Chocolatey, or tarball causes `winget
   upgrade` to print `'No installed package'` and stays frozen forever unless
   migrated install-first or warned explicitly -> pinned by Task 0.2 Rule U2
   planted fixtures and Case 4 of every Windows `.ps1` test suite.
2. **macOS `/usr/local/*` & Intel Homebrew misclassification (`setup-go.sh`,
   `setup-vercelcli.sh:71`, `setup-pandoc.sh:59`, `setup-typst.sh:58`):**
   Assuming `/usr/local/*` is Homebrew misclassifies official Pandoc `.pkg` and
   Node `.pkg` npm binaries, while `detect_go_provenance()` misses Intel
   `/usr/local/bin/go` symlinks into Cellar -> pinned by `brew list <formula>`
   and symlink-resolved `realpath` tests in Tasks 2.2, 2.3, 5.3, and 5.4.
3. **Destructive uninstall before replacement verification (F1 violations in
   `setup-typst.{sh,ps1}`, `setup-rust.sh`, `setup-go.ps1`,
   `setup-vercelcli.sh`, `setup-pandoc.sh`, `setup-datadog.sh`, and
   `setup-node.{sh,ps1}` `[u]`):** A failed replacement install or unverified
   shim switch leaves the machine with zero working binary -> pinned by
   failed-install/failed-shim-verify Case 4/5 tests in Tasks 2.2, 2.3, 3.1,
   5.1, 5.3, 5.4, and 5.5.
4. **Live mutations during `--dry-run` / `AITOOLS_DRY_RUN=1`:** Calling
   `aitools install --dry-run` today drops the flag and mutates repos, configs,
   and tools -> pinned by Task 0.1
   `tests/aitools-entry/test-install-flags.{sh,ps1}`
   and dry-run zero-mutation assertions in every Wave 1-5 test suite.
5. **Stderr contaminating structured catalog JSON or stale apt lists causing
   silent upgrade skips:** Merging `2>&1` into JSON stdout breaks `JSON::PP` /
   `ConvertFrom-Json` (`setup-python`, `setup-node`), and running `apt-get
   install --only-upgrade` before `apt-get update` (`setup-google-chrome.sh`,
   `setup-pandoc.sh`, `setup-bash.sh`) reads stale caches and reports up to
   date -> pinned by Task 2.5 (`apt-get update` call-order assertion) and Task
   5.1 (isolated stderr file + noisy-stderr JSON test).
6. **Live-process self-termination and MSI-to-MSIX clash on Windows `pwsh` and
   `Git.Git` upgrades:** Running `winget upgrade Microsoft.PowerShell` inside a
   live `pwsh.exe` hosting `aitools-install.ps1` (or crossing `7.5 MSI -> 7.6+
   MSIX`) can kill the installer mid-run; likewise `setup-bash.ps1` and
   `setup-git.ps1` racing over `Git.Git` -> pinned by Wave 4 Task 4.6 Windows
   VM spike + Task 5.6/5.7 single-owner tests.
7. **Container/cloud and agent-mode regressions (`sudo` missing as `uid=0`,
   usrmerge `dpkg -S`, `pup` JSON agent mode, WSL `bash` shim on Windows):**
   Hardcoded `sudo` fails in `claude-code-web`, `dpkg -S /bin/gh` misses
   usrmerge `/usr/bin/gh`, `setup-datadog.sh:221` misses `"authenticated":
   false` when `CLAUDECODE` is set, and Windows `Get-Command bash` resolves
   WSL -> pinned by Tasks 0.3, 2.1, 2.3, 2.5, 3.2, and 5.5 tests.

---

## Architecture & Wave Execution Pipeline

```text
+-------------------------------------------------------------------------+
| WAVE 0: Foundation (Parallel, Zero /tool-eval Blockers)                 |
|  [0.1] Flag propagation (--dry-run/--force) + test-install-flags        |
|  [0.2] scripts/check-tool-upgrades.py (U1/U2/U3, warn mode) + Step 15   |
|  [0.3] check-post-push TOOL_CMDS parity + /tool-registry updatePolicy   |
+-----------------------------------+-------------------------------------+
                                    |
                  +-----------------+---------------------+
                  v                                       v
+-----------------------------------+   +---------------------------------+
| WAVES 1-3: Non-Migration Fixes    |   | WAVE 4: /tool-eval + Phase 2    |
| (Parallel by tool; browser docs   |   | HARD STOP (Parallel evaluations)|
|  verified before every edit)      |   |  [4.1] node (GH #200, [u/i/s/x])|
|  W1: brew, uv, python, pywinpty,  |   |  [4.2] grok-build + ripgrep     |
|      antigravity*, claude-code    |   |  [4.3] go (Linux tarball)       |
|  W2: gh-cli, vercel-cli, pandoc,  |   |  [4.4] typst (Linux)            |
|      modal-cli, chrome/nss-tools  |   |  [4.5] datadog-pup (Lin + Win)  |
|  W3: rust-cargo, bash, perl*      |   |  [4.6] pwsh (Win MSIX spike)    |
|  *perl awaits RFI-5975-1          |   |  [4.7] git (graduation)         |
+-----------------+-----------------+   +----------------+----------------+
                  |                                      |
                  |                        Commander Phase 2 Approval
                  |                        (per-tool issues, S-5)
                  |                                      v
                  |                     +---------------------------------+
                  |                     | WAVE 5: Post-Approval Migrations|
                  |                     |  [5.1] setup-node ([u/i/s/x])   |
                  |                     |  [5.2] setup-grok-build (+rg)   |
                  |                     |  [5.3] setup-go (Intel+MSI+Lin) |
                  |                     |  [5.4] setup-typst (F1+Linux)   |
                  |                     |  [5.5] setup-datadog (Lin+JSON) |
                  |                     |  [5.6] setup-pwsh (spike-backed)|
                  |                     |  [5.7] setup-git (Git.Git owner)|
                  |                     +----------------+----------------+
                  |                                      |
                  +-------------------+------------------+
                                      v
+-------------------------------------------------------------------------+
| WAVE 6: Strict Enforcement Flip & Closure                               |
|  [6.1] Flip STRICT_UPGRADES=true / $StrictUpgrades=$true / --mode strict|
|  [6.2] Full CI + check-pre-push + close Incident #187 & GH issue        |
+-------------------------------------------------------------------------+
```

---

## Reference Upgrade Architecture (Extending `PR #240`)

Every Wave 1-5 script MUST conform to one of three verified patterns derived
from `PR #240` (`v0.102.0`, `scripts/setup-python.{sh,ps1}`,
`scripts/setup-uv.{sh,ps1}`, `tests/python/test-setup-python.{sh,ps1}`,
`reference/evaluations/python-uv-2026-12-12.md`):

### Pattern A: Rolling Single-Slot Auto-Upgrade (`always-upgrade`)

Applies to single-slot CLIs, runtimes, and packages where minor and major
updates advance cleanly in place (`brew`, `uv`, `gh-cli`, `vercel-cli`,
`pandoc`, `typst`, `modal-cli`, `datadog-pup`, `rust-cargo`, `go`, `perl`,
`bash`, `git`, `claude-code`, `antigravity-cli`, `grok-build`, `google-chrome`,
`nss-tools`):

1. **Flag & env contract:** Parse `--dry-run` / `--force` (`.sh`) and
   `[switch]$DryRun`, `[switch]$Force` (`.ps1`), OR-ing with
   `AITOOLS_DRY_RUN=1` and `AITOOLS_FORCE=1`. Under dry-run, log the exact
   planned install/upgrade/migration command and emit `write_summary OK <tool>
   "dry-run: <ver-or-action>"` with zero mutations.
2. **Provenance check before upgrade:**
   - **macOS Homebrew:** Verify `brew list <formula> >/dev/null 2>&1` AND
     confirm resolved binary path (`realpath` / `readlink`) resides under
     `$(brew --prefix)`. Never rely on `/usr/local/*` path prefixes.
   - **Windows WinGet:** Always pass `--source winget --exact --id <Id>
     --accept-package-agreements --accept-source-agreements`. Match `'No
     available upgrade found|No applicable upgrade found|No newer package
     versions'` as up-to-date. NEVER match `'No installed package'` as OK —
     handle non-winget binaries via install-first migration or explicit
     `Write-AitWarn` + fallback updater (like `uv self update`).
   - **Linux `apt`:** Use a `run_apt` helper (`sudo` only when `id -u != 0`,
     always `DEBIAN_FRONTEND=noninteractive`), run `apt-get update` **before**
     `apt-get install -y --only-upgrade <pkg>`, and check provenance via
     `dpkg-query -W -f='${Status}\n' <pkg>` plus resolved binary path (safe
     under Ubuntu 24.04 usrmerge).
   - **Global `npm`:** Upgrade with `npm install -g <pkg>@latest` (never `npm
     update -g`, which stalls on major bumps).
   - **Vendor self-updaters (`claude`, `agy`, `grok`/`agent`, `rustup`):** Run
     the update command FIRST, then re-read post-update `--version` BEFORE
     calling `write_summary OK` (capped `<= 30` chars).
3. **Install-first migration (F1):** When migrating from a non-preferred source
   (e.g., shadowing `~/.local/bin/uv`, npm `vercel`, cargo `typst-cli`, old tap
   `datadog/pack/pup`), install and verify the preferred binary FIRST, refresh
   PATH / `hash -r`, and remove the old binary ONLY after the new binary passes
   `--version`.
4. **Already-up-to-date & failure semantics:** Handle Homebrew non-zero
   already-up-to-date outputs cleanly; if an upgrade fails while the existing
   binary still works, emit `write_warn` + `write_summary OK <old-ver>`
   (Standard 3), not `write_error` + exit `1`.

### Pattern B: Python-Style Minor/Major Transition (`[u/i/s/x]`)

Applies to every managed runtime whose minor/major releases do NOT
automatically upgrade in place (`python` shipped in `PR #240`; **`node`
cross-major LTS transitions `22.x -> 24.x -> 26.x`** in Task 5.1; **`pwsh`
Windows `7.5 MSI -> 7.6+ MSIX` candidate** pending Task 4.6 spike):

1. **Runtime catalog query (zero hardcoded version pins):** Query the upstream
   or manager catalog at runtime with stderr isolated to a temp file (NEVER
   `2>&1` into JSON stdout). Parse JSON with core Perl `JSON::PP` on POSIX
   (zero Python dependency on fresh machines) and `ConvertFrom-Json` on
   Windows, filtering strictly for stable/Active-LTS versions (skipping
   prereleases, freethreaded variants, and odd non-LTS Node majors).
2. **Four deterministic states:**
   - *State 1 (Fresh):* Install latest stable/LTS + set default shim.
   - *State 2 (Already on latest minor/LTS major):* Run silent same-line
     patch/minor upgrade (zero prompt, zero warnings).
   - *State 3 (Newer minor/LTS major available):*
     - `--dry-run` / `AITOOLS_DRY_RUN=1`: log planned transition, zero writes.
     - `--force` / `AITOOLS_FORCE=1` or non-TTY: install latest + switch
       default shim while keeping old version intact (safe non-interactive
       default; never silently deletes an older runtime).
     - Interactive TTY (`tty_interactive` / `Test-InteractiveConsole`): present
       identical bash/PowerShell menu via `read_menu_choice` /
       `Read-MenuChoice` (verified by `scripts/check-menu-parity.pl`):
       - `[u]` Upgrade (replace): install new version as default -> **verify
         default shim resolves to new version (and companion tools work)** ->
         uninstall old default ONLY if verification succeeds (abort uninstall
         with `write_warn` if shim did not switch).
       - `[i]` Install alongside: install new version without removing old,
         then prompt lowercase `[y/n]` (EOF=`n`) to switch default shim (if
         chosen channel is single-slot, clearly note `[i]` unavailable or
         adopt side-by-side manager via `/tool-eval`).
       - `[s]` Skip (EOF=`s`): keep current line and still apply same-line
         patch/security upgrades.
       - `[x]` Abort: invoke `_managed_abort` / `Invoke-ManagedAbort` and exit
         `2` (D-TS13).
   - *State 4 (Old manager version `< minManagerVersion`):* Emit `write_action`
     directing manager upgrade rather than silently failing.
3. **Note on `rust-cargo`:** `rustup update` rolls stable minors automatically
   (no `[u/i/s/x]` menu needed), **but** `setup-rust.{sh,ps1}` MUST inspect
   `rustup show active-toolchain` and emit `write_warn` if the user pinned a
   fixed version (e.g., `1.85.0`) that blocks automatic upgrades.

### Pattern C: Approved Closed-List `# Upgrade-Policy:` Exceptions

Codified in `shared/rules/tool-lifecycle.md` and enforced by
`scripts/check-tool-upgrades.py` Rule U1 (top 30 lines of every managed-tool
`scripts/setup-<tool>.{sh,ps1}` + matching `updatePolicy` via `/tool-registry`):

- `# Upgrade-Policy: always-upgrade` — all standard CLIs, runtimes, shells, and
  headless browser tools.
- `# Upgrade-Policy: vendor-auto-update` — desktop GUI apps ONLY (`antigravity`,
  `antigravity-ide`; rejected on CLIs/headless tools).
- `# Upgrade-Policy: supply-chain-hash-pin` — committed hash-pin convergence
  (`pywinpty`, pin cadence in GH `#238`).
- `# Upgrade-Policy: platform-na` — platform twin that always exits
  `OK n/a (<platform>)` (`setup-brew.ps1`, `setup-pywinpty.sh`,
  `setup-google-chrome.ps1`).
- `# Upgrade-Policy: always-upgrade (cli), vendor-auto-update (gui)` — composite
  header for `setup-antigravity.{sh,ps1}` with explicit block-level
  `# upgrade-policy: vendor-auto-update` scoping GUI skip branches only.

---

## Complete 28-Item Audit & Upgrade-Policy Matrix

All 23 managed tools in `/tool-registry`, 2 embedded/un-graduated dependencies
(`git`, `ripgrep`), and 3 upcoming tools (`markdownlint-cli2`, `codex`,
`opencode`):

| # | Tool / Slug | macOS | Windows | Linux / Cloud | Key Verified Bugs (`file:line`) | Minor/Major Policy | Target Header Policy | `/tool-eval` Gate | Wave / Task |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `brew` | Full | n/a | n/a | `bootstrap.sh:42-51` `command -v brew` before `shellenv`; no `--force` flag; stale `Step 0b` | Auto (`brew update`) | `always-upgrade` (`.sh`), `platform-na` (`.ps1`) | No | W1 / 1.1 |
| 2 | `uv` | Full | Full | Full (fresh open: GH `#14`) | `setup-uv.{sh,ps1}` ignores `AITOOLS_DRY_RUN=1`; missing header; fresh Linux without Homebrew open under GH `#14` | Auto (`brew`/`uv self update`/`winget`) | `always-upgrade` | No | W1 / 1.1 |
| 3 | `python` | Full | Full | Full | Missing `# Upgrade-Policy:` header (reference `PR #240` impl) | **Python `[u/i/s/x]`** (shipped) | `always-upgrade` | No | W1 / 1.1 |
| 4 | `pywinpty` | n/a | Exception* | n/a | Missing `# Upgrade-Policy:` + `updatePolicy`; stale `win_arm64`/`Step 15b` notes (GH `#238`) | Pin convergence | `platform-na` (`.sh`), `supply-chain-hash-pin` (`.ps1`) | No | W0 / 0.3, W1 / 1.1 |
| 5 | `perl` | No | No | No | `setup-perl.sh:43-50` bare skip + `/usr/bin/perl` SIP ambiguity; `.ps1` bare skip + Git Bash shadow; Linux verify-only (GH `#10`); ignores dry-run | Auto (pkg mgr) | `always-upgrade` | Cond. Yes (RFI-5975-1) | W3 / 3.3 |
| 6 | `bash` | No | No | No | Non-exempt (RFI `689c-6`); never runs `brew upgrade bash`; Win detect-only (`Git.Git` frozen, `X.Y` truncated, WSL risk); Linux verify-only; ignores dry-run | Auto (`brew`/`winget Git.Git`/`apt`) | `always-upgrade` | No (coord. w/ `git`) | W3 / 3.2 |
| 7 | `rust-cargo` | Partial | Partial | Partial | `setup-rust.sh:33` F1 uninstall before verify, misses `brew rustup`/`apt rustc`, `OK` >30 chars, `grep -m1`; `.ps1:20-25` checks `cargo` not `rustup`, NASM skip, no `cmake` upgrade; ignores dry-run | Auto (`rustup update`) + warn if pinned | `always-upgrade` | No (docs verify) | W3 / 3.1 |
| 8 | `go` | Partial | Partial | No | **Intel Mac BROKEN** (`aitools-lib.sh:5795` `detect_go_provenance`); ignores `$UPGRADE_RC`, BRE `\|`; Win MSI `'already installed'` false-OK (`:107`), `choco` F1, missing `--exact --id --source winget`, `;` PATH bug; Linux `"Homebrew not found"` (GH `#14`) | Auto (Go 1.x rolling) | `always-upgrade` | **Yes (Linux)** | W4 / 4.3 -> W5 / 5.3 |
| 9 | `pwsh` | No | No | No | No `setup-pwsh.{sh,ps1}`; `aitools-install.sh:96` violates Git Bash rule; deprecated macOS cask; **Win 7.5 MSI -> 7.6+ MSIX & live-host self-kill hazard**; no Linux | **Candidate `[u/i/s/x]`** or detached handoff (spike) | `always-upgrade` | **Yes (Spike + Linux)** | W4 / 4.6 -> W5 / 5.6 |
| 10 | `antigravity-cli` | Partial | Partial | Partial | Mac Homebrew cask warns then calls disabled `agy update` (`.sh:113-142`); Win lacks WinGet `Google.AntigravityCLI` detect (`.ps1:57-105`); stale `Step 9b` | Auto (`agy update`) | Composite (`always-upgrade (cli), vendor-auto-update (gui)`) | No (docs verify) | W1 / 1.2 |
| 11 | `antigravity` | Exception* | Exception* | n/a / eval | Missing `# Upgrade-Policy:` + `updatePolicy`; Win lacks direct-EXE coexistence check before `winget install` (`.ps1:226-247`); `TOOL_CMDS` missing Win; stale `Step 9b` | Vendor auto-update | Composite (`vendor-auto-update (gui)`) | No (mac/Win); Yes (Lin Desktop) | W0 / 0.3, W1 / 1.2 |
| 12 | `antigravity-ide` | Exception* | Exception* | n/a / eval | Same as `antigravity` (shares `install_gui_surface` / `Install-AntigravityWingetApp`); confirm Win IDE vs VS Code version probe | Vendor auto-update | Composite (`vendor-auto-update (gui)`) | No (mac/Win); Yes (Lin Desktop) | W0 / 0.3, W1 / 1.2 |
| 13 | `claude-code` | Partial | Partial | Partial | Logs pre-update version before `claude update` (`aitools-install.sh:831`, `.ps1:696`); ignores dry-run; inline only (no MDM); `curl\|bash` & in-process `irm\|iex`; no provenance/auth; stale `Step 9` | Auto (`claude update`) | `always-upgrade` (new `setup-claude-code`) | No (refresh eval + docs) | W1 / 1.3 |
| 14 | `grok-build` | No | No | No | Bare skip (`setup-user-cursor.sh:147`, `.ps1:155`); `cursor.com/install` breaks GB-20; Step 2b clobbers `~/.local/bin/agent` & warns on `~/.grok/*`; coupled to daily sync | Auto (`grok`/`agent update`; never `--channel cursor`) | `always-upgrade` (split `setup-grok-build`) | **Yes (GB-20)** | W4 / 4.2 -> W5 / 5.2 |
| 15 | `node` | No | No | No | Bare skip (`aitools-install.sh:556`, `.ps1:422`); hardcoded keg-only `node@22` off PATH (GH `#200`); zero Linux path; ignores dry-run; inline only (no MDM); Win omits `--exact --id --source` | **Python `[u/i/s/x]` cross-major LTS (`22->24->26`)**; patch/minor auto | `always-upgrade` (new `setup-node`) | **Yes (GH `#200`, `fnm`/`mise`, Linux)** | W4 / 4.1 -> W5 / 5.1 |
| 16 | `gh-cli` | Partial | Partial | Partial | Mac no provenance + `brew upgrade` `rc==0` gate + no `hash -r`; Win missing `--source winget`, non-winget frozen, unguarded `--version`; Linux hardcoded `sudo`, `dpkg -S` usrmerge; no standalone auth; ignores dry-run | Auto (`brew`/`winget`/`apt`) | `always-upgrade` | No (docs verify) | W2 / 2.1 |
| 17 | `vercel-cli` | Partial | No | No | Win (`setup-vercelcli.ps1:46-50`) & Linux (`.sh:170-174`) bare silent skip; Mac `/usr/local/*` npm misclassification + F1 uninstall before install; ignores dry-run | Auto (`brew` / **`npm install -g vercel@latest`**) | `always-upgrade` | No (cond. if leaving npm) | W2 / 2.2 |
| 18 | `pandoc` | Partial | Partial | No | Linux bare silent skip (`setup-pandoc.sh:174-177`) + hardcoded `sudo`; Mac `/usr/local/bin/pandoc` `.pkg` bug + F1 uninstall before install; Win missing `--source winget` + dual `OK`+`ERROR` (`:76-85`); ignores dry-run | Auto (`brew`/`winget`/`apt`) | `always-upgrade` | No (apt) / Cond. (`.deb`) | W2 / 2.3 |
| 19 | `typst` | Partial | Partial | No (broken) | **Linux destructive crash** (GH `#14`): deletes cargo/npm (`:40-53`) then calls absent `brew`; `install.linux: []`; Mac & Win F1 violations; Win omits `--exact` & `--source winget`; ignores dry-run | Auto (`brew`/`winget`/Linux method) | `always-upgrade` | **Yes (Linux)** | W4 / 4.4 -> W5 / 5.4 |
| 20 | `modal-cli` | Partial | Partial | Partial | `pip` fallback omits `--upgrade` (`.sh:141`, `.ps1:159,177`) & violates T-Q4; non-uv `~/.local/bin/modal` collision; Win blocks on Python <3.10 even with `uv` (`:58-92`); no `hash -r`; ignores dry-run | Auto (`uv tool upgrade modal`) | `always-upgrade` | No (enforce T-Q4 + docs) | W2 / 2.4 |
| 21 | `datadog-pup` | Partial | Partial | No | Linux reruns warn+skip (`.sh:87-90`, GH `#14`) & invalid Linux `homebrew` registry; Mac old-tap F1, PATH shadow, `$UPGRADE_RC`, **auth check misses JSON agent mode** (`:221`); Win `uv tool install cmake` unchecked & never upgrades (`:35`), `ERROR` on working `pup`; ignores dry-run | Auto (`brew`/Linux/Win) | `always-upgrade` | **Yes (Linux; cond. Win)** | W4 / 4.5 -> W5 / 5.5 |
| 22 | `google-chrome` | n/a | n/a | No (`cc-web`) | Non-exempt (RFI `689c-6`); `[ -x "$CHROME_BIN" ]` silent skip (`.sh:199-218`); `apt_install` skips `apt-get update` (`:68-83`); no dpkg/apt-source check; stale cron doc; `TOOL_CMDS` missing; dry-run misses upgrade | Auto (`apt-get update` + `--only-upgrade`) | `always-upgrade` (`.sh`), `platform-na` (`.ps1`) | No (`cc-web`); Cond. (`cursor-cloud`) | W0 / 0.3, W2 / 2.5 |
| 23 | `nss-tools` | n/a | n/a | No (`cc-web`) | Non-exempt (RFI `689c-6`); bare `command -v certutil` skip (`.sh:249-251`); stale `apt_install`; static summary (omits `dpkg-query` version); `TOOL_CMDS` missing | Auto (`apt-get update` + `--only-upgrade`) | Co-located in `setup-google-chrome.sh` | No (docs verify) | W0 / 0.3, W2 / 2.5 |
| 24 | `git` *(un-graduated)* | No | No | No | No `/tool-registry` entry; Mac Apple CLT `/usr/bin/git` permanently shadows Homebrew (`bootstrap.sh:52`); Win `bootstrap.ps1:51-58` skips `Git.Git` upgrade (freezes `git` + Git Bash) | Auto (single-owner Win `Git.Git` w/ `bash`) | `always-upgrade` (post-graduation) | **Yes (Graduation)** | W4 / 4.7 -> W5 / 5.7 |
| 25 | `ripgrep` *(unmanaged)* | No | No | No | Embedded in `setup-user-cursor` Step 1; bare skip (`.sh:99`, `.ps1:106`); zero Linux path; Win omits `--exact --id --source`; unknown if Grok Build 2.0.15 still needs it | Remove if unused, else Auto | Remove OR `always-upgrade` | **Yes (Verify need -> remove/eval)** | W4 / 4.2 -> W5 / 5.2 |
| 26 | `markdownlint-cli2` *(upcoming)* | Not onboarded | Not onboarded | Not onboarded | Absent from `/tool-registry` (GH `#249` Wave #1, `#203`); depends on `node`; never `npx`/`bunx` | Auto (`npm install -g ...@latest` / `brew`) or pin | `always-upgrade` or `supply-chain-hash-pin` | **Yes (Phase 2 + `#249` 7 checks)** | Upcoming Tools |
| 27 | `codex` *(upcoming)* | Not onboarded | Not onboarded | Not onboarded | Tier-2 hook adapter shipped (`#208`/PR `#232`); context notes in GH `#270`; no `/tool-eval` or onboarding issue yet | Auto (verify native vs npm) | `always-upgrade` | **Yes (Phase 2 + `#249` 7 checks)** | Upcoming Tools |
| 28 | `opencode` *(upcoming)* | Not onboarded | Not onboarded | Not onboarded | Mentioned only in multi-harness context/study docs (`GH #270`, `plans/aitools-2.0/superpowers-study.html`); no onboarding issue yet | Auto (verify `opencode upgrade` vs pkg mgr) | `always-upgrade` | **Yes (Phase 2 + `#249` 7 checks)** | Upcoming Tools |

\* `Exception*` = qualifies for approved `# Upgrade-Policy:` exception, but
currently non-compliant because BOTH the script header AND `/tool-registry`
`updatePolicy` field are missing.

---

## Wave 0: Foundation and Detection Infrastructure

Tasks 0.1, 0.2, and 0.3 touch disjoint files and can execute in parallel with
zero `/tool-eval` blockers.

### Task 0.1: Fix `--dry-run` and `--force` Flag Propagation End-to-End

#### Files

- Modify: `scripts/aitools:1397-1405,2030-2175,2293-2309`
- Modify: `scripts/aitools.ps1:5-89,1572-1578,1986-2170,2291-2315`
- Modify: `scripts/aitools-install.sh:18-120,270-325,410-420,649-799`
- Modify: `scripts/aitools-install.ps1:10-60,155-225,280-335,491-665,900-910`
- Modify: `.github/workflows/check.yml` (register new test suite)
- Create: `tests/aitools-entry/test-install-flags.sh`
- Create: `tests/aitools-entry/test-install-flags.ps1`

#### Interfaces

- Consumes: `run_child_relayed()` in `scripts/aitools-lib.sh` /
  `Invoke-ChildRelayed` in `scripts/aitools-lib.ps1`.
- Produces: Canonical flag/env contract for all child setup scripts:
  `aitools install --dry-run` / `aitools.ps1 install -DryRun` sets
  `AITOOLS_DRY_RUN=1` AND forwards `--dry-run` / `-DryRun`; `--force` /
  `-Force` accepted by both `aitools install` and direct
  `aitools-install.{sh,ps1}` setting `AITOOLS_FORCE=1`; caller env vars
  saved/restored on exit; Steps 0/1/2/10/11/13 and self-update perform zero
  mutations under `--dry-run`.

#### Steps

- [ ] **Step 1: Write failing tests in
      `tests/aitools-entry/test-install-flags.{sh,ps1}`**

  Cover 4 isolated-`HOME` cases: (1) `aitools install --dry-run` / `-DryRun` /
  `--dry-run` forwards `AITOOLS_DRY_RUN=1` + CLI flag to child installer and
  makes zero writes to repos, `deploy/`, `~/.local/bin`, or `~/.aitools`;
  (2) `aitools install --force` AND direct `aitools-install.{sh,ps1}
  --force` / `-Force` both exit `0` and export `AITOOLS_FORCE=1`; (3) pre-set
  `AITOOLS_DRY_RUN` / `AITOOLS_FORCE` are restored on exit and
  `Invoke-UserInit -Force` never leaks `$env:AITOOLS_FORCE`; (4) truly unknown
  flags exit non-zero (not silent exit `0`). Include dual POSIX OS guard and
  Windows `nobom` check.

- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/aitools-entry/test-install-flags.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/aitools-entry/test-install-flags.ps1
  ```

  Expected: FAIL on dropped `--dry-run`, rejected direct `--force`/`-Force`,
  env clobber/leak, and dry-run mutations.

- [ ] **Step 3: Implement flag propagation, env save/restore, and dry-run
      guards**

  Update `scripts/aitools` (`if $dry_run; then export AITOOLS_DRY_RUN=1` and
  append `--dry-run` to child args; save/restore `AITOOLS_DRY_RUN` and
  `AITOOLS_FORCE`; skip/preview Steps 1-2 and self-update under `$dry_run`),
  `scripts/aitools.ps1` (mirror in `$installerArgs`, fix `@PSBoundParameters`
  reload passthrough for `--dry-run`/`--force` parsed from `$Remaining`, fix
  `Invoke-UserInit` `try/finally` env restore), and
  `scripts/aitools-install.{sh,ps1}`
  (add `--force` / `[switch]$Force`, forward `-Force` in Windows Git Bash
  forwarder, guard Steps 0/6/10/11/13/15 and config dir creation under
  `$DRY_RUN` / `$DryRun`, exit `1` on unknown CLI options).

- [ ] **Step 4: Register suite in `.github/workflows/check.yml` and verify
      GREEN**

  Add single-line `run:` steps to `macos` (bash 5 + `/bin/bash` 3.2), `linux`,
  and `windows`. Run fresh verification:

  macOS / Linux (bash):

  ```bash
  bash tests/aitools-entry/test-install-flags.sh
  AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/aitools-entry/test-install-flags.sh
  bash tests/os-guards/test-os-guards.sh
  git ls-files 'tests/*/test-*.sh' 'tests/*/test-*.ps1' | perl scripts/check-ci-suites.pl .github/workflows/check.yml
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/aitools-entry/test-install-flags.ps1
  pwsh -NoProfile -File tests/os-guards/test-os-guards.ps1
  ```

  Expected: all tests PASS, `check-ci-suites.pl` exit `0`.

- [ ] **Step 5: Run `check-pre-commit` / `check-pre-push`, independent review,
      and commit**

  Write commit message to session scratch and commit via `git commit -F`.

---

### Task 0.2: Build `scripts/check-tool-upgrades.py` and Wire Compliance Gates

#### Files

- Create: `scripts/check-tool-upgrades.py`
- Create: `tests/check-script-compliance/test-tool-upgrades.py`
- Create: `tests/check-script-compliance/test-tool-upgrades.sh`
- Create: `tests/check-script-compliance/test-tool-upgrades.ps1`
- Modify: `scripts/check-script-compliance.sh:50-55,1120-1134` (add
  `STRICT_UPGRADES=false` + Step 15)
- Modify: `scripts/check-script-compliance.ps1:40-46,925-941` (add
  `$StrictUpgrades = $false` + Step 15)
- Modify: `scripts/check-pre-commit.sh:545-558` (add next free step: Step 22 or
  23 depending on HEAD)
- Modify: `scripts/check-pre-commit.ps1:535-548` (matching next free step)
- Modify: `shared/rules/tool-lifecycle.md:95-112` (codify 4 header policies +
  composite CLI+GUI)
- Modify: `.claude/rules/cross-platform.md:218` (add
  `scripts/check-tool-upgrades.py` to RFI `fa81-16` row)
- Modify: `.github/workflows/check.yml` (add `check-tool-upgrades.py` step +
  test suites)

#### Interfaces

- Consumes: Tool registry data file (resolved via `/tool-registry` schema:
  `tools.<slug>.updatePolicy`, `lifecycle.setupScript`, `category`/GUI markers);
  `check-script-compliance.{sh,ps1}` `step_pass`/`step_warn`/`step_fail` TSV
  convention.
- Produces: Standalone Python 3.10+ stdlib CLI `scripts/check-tool-upgrades.py`
  with flags `--root DIR`, `--mode warn|strict`, `--format text|tsv`,
  `--files <path ...>`, `--help`; exit codes `0` (pass/warn), `1` (strict
  fail), `2` (usage/missing registry/zero scripts); enforces Rules **U1**
  (`# Upgrade-Policy:` in top 30 lines + registry `updatePolicy` cross-check +
  GUI-only `vendor-auto-update` guard), **U2** (ban winget `'No installed
  package'` false-OK regexes), and **U3** (flag unexempted `command -v` /
  `Get-Command` skip-on-detect branches on `always-upgrade` & inline tool
  installers).

#### Steps

- [ ] **Step 1: Write failing planted-fixture tests in
      `tests/check-script-compliance/test-tool-upgrades.{py,sh,ps1}`**

  Test planted temp-repo fixtures for: U1 missing header, U1 invalid value, U1
  CLI attempting `vendor-auto-update` (must FAIL), U1 registry `updatePolicy`
  mismatch, U2 winget `'No installed package'` co-matched with `'No available
  upgrade'`, U3 unexempted `command -v` / `Get-Command` skip-on-detect,
  known-good
  fixtures (`always-upgrade`, `platform-na`, `supply-chain-hash-pin`, composite
  `setup-antigravity` with scoped block comments), `--mode warn` (exit `0` +
  `RESULT\tWARN`) vs `--mode strict` (exit `1` + `RESULT\tFAIL`), missing
  registry (exit `2`), and Step 15 integration in
  `check-script-compliance.{sh,ps1}`.
  Include `.sh`/`.ps1` FO-0 wrappers calling `test-tool-upgrades.py` so
  `scripts/check-ci-suites.pl` enforces coverage across all three OS jobs.

- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  python3 tests/check-script-compliance/test-tool-upgrades.py
  bash tests/check-script-compliance/test-tool-upgrades.sh
  ```

  Windows (PowerShell):

  ```powershell
  python tests/check-script-compliance/test-tool-upgrades.py
  pwsh -NoProfile -File tests/check-script-compliance/test-tool-upgrades.ps1
  ```

  Expected: FAIL (`scripts/check-tool-upgrades.py` not found).

- [ ] **Step 3: Implement `scripts/check-tool-upgrades.py` and wire Step 15 +
      pre-commit**

  Implement `check-tool-upgrades.py` (Python 3.10+ stdlib only, module
  docstring intent per `/intent-writing` `references/shape.md`). Wire Step 15
  into `scripts/check-script-compliance.{sh,ps1}` with `STRICT_UPGRADES=false`
  / `$StrictUpgrades = $false` (missing Python MUST call `step_fail "15"` /
  `StepFail "15"`, never `step_pass` per RFI `fa81-16`). Check `HEAD` of
  `scripts/check-pre-commit.{sh,ps1}` for the next free step number (Step 22
  if free, or Step 23 if `check-markdown.py` already claimed Step 22) and wire
  `--mode warn` until Wave 6 flips to `--mode strict`. Update
  `shared/rules/tool-lifecycle.md` and `.claude/rules/cross-platform.md:218`.

- [ ] **Step 4: Register in `.github/workflows/check.yml` and verify GREEN**

  macOS / Linux (bash):

  ```bash
  python3 -m py_compile scripts/check-tool-upgrades.py
  python3 tests/check-script-compliance/test-tool-upgrades.py
  bash tests/check-script-compliance/test-tool-upgrades.sh
  bash scripts/check-script-compliance.sh
  python3 scripts/check-tool-upgrades.py --root . --mode warn --format text
  ```

  Windows (PowerShell):

  ```powershell
  python -m py_compile scripts/check-tool-upgrades.py
  python tests/check-script-compliance/test-tool-upgrades.py
  pwsh -NoProfile -File tests/check-script-compliance/test-tool-upgrades.ps1
  pwsh -NoProfile -File scripts/check-script-compliance.ps1
  python scripts/check-tool-upgrades.py --root . --mode warn --format text
  ```

  Expected: all unit tests PASS; `check-script-compliance` exits `0` with Step
  15 reporting `WARN` detailing current unmigrated scripts.

- [ ] **Step 5: Run `md-lint` + `check-path-refs.py` + `check-ci-suites.pl`,
      review, and commit**

---

### Task 0.3: Close `TOOL_CMDS` Gaps and Backfill `updatePolicy` Metadata

#### Files

- Modify: `scripts/check-post-push.sh:661-686`
- Modify: `scripts/check-post-push.ps1:686-705`
- Modify (via `/tool-registry` skill): tool registry entries for `brew`, `uv`,
  `python`, `pywinpty`, `antigravity-cli`, `antigravity`, `antigravity-ide`,
  `google-chrome`, `nss-tools`
- Create: `tests/check-post-push/test-post-push-tool-cmds.sh`
- Create: `tests/check-post-push/test-post-push-tool-cmds.ps1`
- Modify: `.github/workflows/check.yml` (register new `TOOL_CMDS` test suite)

#### Interfaces

- Consumes: `/tool-registry` skill write procedure; Windows no-Git-Bash CI gate
  (`tests/check-no-git-bash/test-check-no-git-bash.ps1:152-165`,
  `.claude/rules/cross-platform.md:225`, `scripts/check-lib.ps1:238-251`
  `ResolveGitBash`).
- Produces: Complete `TOOL_CMDS` / `$toolCmds` entries for `google-chrome` and
  `nss-tools` (Linux `.sh`), Windows `pywinpty` (`python3` with `python`
  fallback), and Windows `antigravity` / `antigravity-ide` probes (marked
  `# UNVERIFIED` until Windows 11 trial); keeps `scripts/check-post-push.ps1`
  strictly compliant with `tests/check-no-git-bash/test-check-no-git-bash.ps1`
  (no `ResolveGitBash`, no `bash` execution, no `\Git\bin\` / `bash.exe`
  literals unless Commander approves `RFI-5975-10` updating that gate in the
  same PR); populates `updatePolicy` on `pywinpty` (`"supply-chain-hash-pin"`),
  `antigravity` & `antigravity-ide` (`"vendor-auto-update"`), and cleans stale
  step numbers/notes (`brew`, `pywinpty`, `antigravity*`, `google-chrome`).

#### Steps

- [ ] **Step 1: Write failing `TOOL_CMDS` coverage suites in
      `tests/check-post-push/test-post-push-tool-cmds.{sh,ps1}`**

  Include dual POSIX OS guard (`.sh`) and Windows OS guard + `nobom` check
  (`.ps1`). Assert `check-post-push.sh` defines version commands for
  `google-chrome` and `nss-tools`, and `check-post-push.ps1` defines `pywinpty`
  with `python` fallback and `antigravity` / `antigravity-ide` without
  violating `tests/check-no-git-bash/test-check-no-git-bash.ps1`.

- [ ] **Step 2: Run new suites to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/check-post-push/test-post-push-tool-cmds.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/check-post-push/test-post-push-tool-cmds.ps1
  ```

  Expected: FAIL on missing `TOOL_CMDS` keys.

- [ ] **Step 3: Update `check-post-push.{sh,ps1}`, `/tool-registry`, and CI**

  Add `google-chrome` (`['google-chrome', '--version']`) and `nss-tools`
  (`['dpkg-query', '-W', '-f', '${Version}\n', 'libnss3-tools']`) in
  `scripts/check-post-push.sh`; add `python3`/`python` fallback for `pywinpty`
  and `# UNVERIFIED` WinGet probes for `antigravity` / `antigravity-ide` in
  `scripts/check-post-push.ps1` (keeping Windows `bash` out of
  `check-post-push.ps1` per `tests/check-no-git-bash/` unless `RFI-5975-10`
  approves a scoped exception updating `.claude/rules/cross-platform.md:225`,
  `scripts/check-lib.ps1:238-241`, and `test-check-no-git-bash.ps1:152-165`).
  Use `/tool-registry` to populate `updatePolicy` and remove the contradictory
  `google-chrome` `setupScript.versionCheck` skip note and stale
  `Step 0b`/`Step 9b`/`Step 15b` notes. Register single-line `run:` steps in
  `.github/workflows/check.yml` (`macos` bash 5 + `/bin/bash` 3.2, `linux`,
  `windows`).

- [ ] **Step 4: Verify GREEN and commit**

  macOS / Linux (bash):

  ```bash
  bash tests/check-post-push/test-post-push-tool-cmds.sh
  AITOOLS_TEST_BASH=/bin/bash /bin/bash tests/check-post-push/test-post-push-tool-cmds.sh
  bash tests/os-guards/test-os-guards.sh
  git ls-files 'tests/*/test-*.sh' 'tests/*/test-*.ps1' | perl scripts/check-ci-suites.pl .github/workflows/check.yml
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/check-post-push/test-post-push-tool-cmds.ps1
  pwsh -NoProfile -File tests/check-no-git-bash/test-check-no-git-bash.ps1
  pwsh -NoProfile -File tests/os-guards/test-os-guards.ps1
  ```

  Expected: all tests PASS (`check-ci-suites.pl` exit `0`); run
  `check-pre-commit.{sh,ps1}` and list all `/tool-registry` changes old -> new
  under `"Review after"` (D-DEL5).

---

## Wave 1: Reference Scripts, Approved Exceptions, and `claude-code` Extraction

Zero `/tool-eval` migration gates; real-browser upstream docs verification
required before editing each script. Tasks 1.1, 1.2, and 1.3 touch disjoint
files and can execute in parallel.

### Task 1.1: Harden `brew`, `uv`, `python`, and `pywinpty` Reference Scripts

#### Files

- Modify: `scripts/setup-brew.sh`, `scripts/setup-brew.ps1`,
  `scripts/bootstrap.sh:42-51`
- Modify: `scripts/setup-uv.sh`, `scripts/setup-uv.ps1`
- Modify: `scripts/setup-python.sh`, `scripts/setup-python.ps1`
- Modify: `scripts/setup-pywinpty.sh`, `scripts/setup-pywinpty.ps1`
- Modify: `tests/brew/test-setup-brew.sh`, `tests/uv/test-setup-uv.{sh,ps1}`

#### Interfaces

- Consumes: Wave 0 `AITOOLS_DRY_RUN` / `AITOOLS_FORCE` contract and
  `scripts/check-tool-upgrades.py` Rule U1 taxonomy.
- Produces: Compliant `# Upgrade-Policy:` headers on all 8 scripts
  (`always-upgrade`
  for `setup-brew.sh`, `setup-uv.{sh,ps1}`, `setup-python.{sh,ps1}`;
  `platform-na` for `setup-brew.ps1`, `setup-pywinpty.sh`;
  `supply-chain-hash-pin` for `setup-pywinpty.ps1`), `--dry-run` /
  `AITOOLS_DRY_RUN=1` support in `setup-uv.{sh,ps1}`, `--force` flag in
  `setup-brew.sh`, and `brew shellenv` evaluation before `command -v brew` in
  `scripts/bootstrap.sh:42-51` (preventing off-PATH reinstall).

#### Steps

- [ ] **Step 1: Write failing tests for `setup-uv` dry-run and `bootstrap.sh`
      off-PATH brew**

  Add dry-run zero-mutation cases to `tests/uv/test-setup-uv.{sh,ps1}` (confirm
  `brew`, `uv self update`, and `winget` are never called under `--dry-run` or
  `AITOOLS_DRY_RUN=1`), and add `--force` + off-PATH brew check in
  `tests/brew/`.

- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/uv/test-setup-uv.sh
  bash tests/brew/test-setup-brew.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/uv/test-setup-uv.ps1
  ```

  Expected: FAIL on `setup-uv` mutating during dry-run and missing `--force`.

- [ ] **Step 3: Apply headers, dry-run/force flags, and `bootstrap.sh` fix**

  Add exact `# Upgrade-Policy:` headers within lines 1-30 of all 8 files; wire
  `--dry-run`/`-DryRun`/`AITOOLS_DRY_RUN=1` in `setup-uv.{sh,ps1}`; accept
  `--force` in `setup-brew.sh`; evaluate `/opt/homebrew/bin/brew shellenv` or
  `/usr/local/bin/brew shellenv` before `command -v brew` in `bootstrap.sh`.

- [ ] **Step 4: Run all 4 suites +
      `check-tool-upgrades.py --mode strict --files` to verify GREEN**

  macOS / Linux (bash):

  ```bash
  bash tests/brew/test-setup-brew.sh
  bash tests/uv/test-setup-uv.sh
  bash tests/python/test-setup-python.sh
  bash tests/pywinpty/test-setup-pywinpty.sh
  python3 scripts/check-tool-upgrades.py --mode strict --files scripts/setup-brew.sh scripts/setup-brew.ps1 scripts/setup-uv.sh scripts/setup-uv.ps1 scripts/setup-python.sh scripts/setup-python.ps1 scripts/setup-pywinpty.sh scripts/setup-pywinpty.ps1
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/brew/test-setup-brew.ps1
  pwsh -NoProfile -File tests/uv/test-setup-uv.ps1
  pwsh -NoProfile -File tests/python/test-setup-python.ps1
  pwsh -NoProfile -File tests/pywinpty/test-setup-pywinpty.ps1
  python scripts/check-tool-upgrades.py --mode strict --files scripts/setup-brew.sh scripts/setup-brew.ps1 scripts/setup-uv.sh scripts/setup-uv.ps1 scripts/setup-python.sh scripts/setup-python.ps1 scripts/setup-pywinpty.sh scripts/setup-pywinpty.ps1
  ```

  Expected: all suites PASS; `check-tool-upgrades.py` exits `0`.

- [ ] **Step 5: Verify isolated-`HOME` `build-deploy.sh`, review, and commit**

---

### Task 1.2: Complete `setup-antigravity` Policy and Channel Migration

#### Files

- Modify: `scripts/setup-antigravity.sh:1-25,113-160,252-345`
- Modify: `scripts/setup-antigravity.ps1:1-25,57-105,197-277`
- Modify: `tests/antigravity/test-setup-antigravity.sh`
- Modify: `tests/antigravity/test-setup-antigravity.ps1`
- Modify: `reference/evaluations/antigravity-multiplatform-2026-12-10.md`
  (backfill 6-row matrix)

#### Interfaces

- Consumes: Wave 0 Task 0.2 composite header syntax and Task 0.3 `updatePolicy`
  metadata.
- Produces: Scoped `# Upgrade-Policy: always-upgrade (cli), vendor-auto-update
  (gui)` header with block-level `# upgrade-policy: vendor-auto-update` tags;
  macOS install-first native `agy` migration off disabled Homebrew cask (plus
  `brew list --cask antigravity-cli` orphan check); Windows non-preferred
  WinGet `Google.AntigravityCLI` warning/migration and direct-EXE
  `%LOCALAPPDATA%\Programs\Antigravity*` coexistence check before `winget
  install`; 4-case version-advancement test coverage (`1.5.27 -> 1.5.28`).

#### Steps

- [ ] **Step 1: Verify upstream Antigravity install/update docs via real
      browser**

  Open `https://antigravity.google/docs/getting-started.md` and
  `https://antigravity.google/docs/install.md` in `chrome-devtools` (or
  Antigravity `browser` subagent); backfill the 6-row matrix into
  `reference/evaluations/antigravity-multiplatform-2026-12-10.md`.

- [ ] **Step 2: Write failing tests in
      `tests/antigravity/test-setup-antigravity.{sh,ps1}`**

  Add cases for: (a) outdated `agy 1.5.27` advances to `1.5.28` and summary
  prints `1.5.28`; (b) macOS Homebrew cask wrapper
  (`AGY_CLI_DISABLE_AUTO_UPDATE`)
  installs & verifies native `~/.local/bin/agy` before uninstalling cask (and
  keeps cask if native install fails); (c) Windows WinGet
  `Google.AntigravityCLI` detection; (d) Windows direct-EXE app folder prevents
  `winget install` over a running GUI app.

- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/antigravity/test-setup-antigravity.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/antigravity/test-setup-antigravity.ps1
  ```

  Expected: FAIL on cask migration, WinGet CLI detection, and direct-EXE guard.

- [ ] **Step 4: Implement fixes in `scripts/setup-antigravity.{sh,ps1}` and
      verify GREEN**

  Add composite `# Upgrade-Policy:` header + scoped GUI comments, install-first
  cask migration on macOS, WinGet `Google.AntigravityCLI` check + direct-EXE
  (`# UNVERIFIED`) coexistence check on Windows, and `--force` /
  `AITOOLS_FORCE=1` acceptance. Re-run `tests/antigravity/` (bash 5, `/bin/bash`
  3.2, `pwsh`) and `check-tool-upgrades.py --mode strict --files`.

- [ ] **Step 5: Verify isolated-`HOME` `build-deploy.sh`, review, and commit**

---

### Task 1.3: Extract `setup-claude-code` and Fix Pre-Update Version Bug

#### Files

- Create: `scripts/setup-claude-code.sh`
- Create: `scripts/setup-claude-code.ps1`
- Create: `tests/claude-code/test-setup-claude-code.sh`
- Create: `tests/claude-code/test-setup-claude-code.ps1`
- Modify: `scripts/aitools-install.sh:824-884` (delegate Step 15 via
  `validate_and_run`)
- Modify: `scripts/aitools-install.ps1:689-735` (delegate Step 15 via
  `Invoke-ValidatedScript`)
- Modify: `scripts/build-deploy.sh` (add MDM copy block pair for
  `setup-claude-code.{sh,ps1}`)
- Modify: `reference/evaluations/claude-code-macos-2026-10-21.md` (refresh stale
  eval + 6-row matrix)
- Modify (via `/tool-registry` skill): `claude-code` (`setupScript`, `Step 15`,
  refreshed date/version)
- Modify: `.github/workflows/check.yml` (register new test suite)

#### Interfaces

- Consumes: `aitools-lib.{sh,ps1}`, Wave 0 `AITOOLS_DRY_RUN` / `AITOOLS_FORCE`.
- Produces: Standalone `scripts/setup-claude-code.{sh,ps1}` with
  `# Upgrade-Policy: always-upgrade`; runs `claude update` FIRST then re-reads
  `claude --version` (<=30 chars) BEFORE `write_summary OK`; honors `--dry-run`;
  downloads official installer to temp file (and runs child `$pwshExe` on
  Windows, replacing `curl | bash` and in-process `irm | iex`); detects
  non-preferred `npm`/`brew`/`winget` shadows and off-PATH
  `~/.local/bin/claude`;
  runs read-only `claude auth status --json` check.

#### Steps

- [ ] **Step 1: Verify upstream Claude Code docs via real browser**

  Open `https://code.claude.com/docs/en/setup` in `chrome-devtools` / `browser`
  subagent; verify `install.sh`, `install.ps1`, `claude update`, `claude auth
  status --json` (including logged-out exit code), and `claude-code-web` update
  behavior; refresh evaluation doc and `/tool-registry`.

- [ ] **Step 2: Write failing 4-case tests in
      `tests/claude-code/test-setup-claude-code.{sh,ps1}`**

  Cases: (1) fresh temp-file install + `OK` <=30 chars + auth check; (2) stub
  `claude` transitions `2.1.320 -> 2.1.325` during `claude update` and asserts
  `write_summary OK "claude code"` reports **`2.1.325`** (regression guard for
  pre-update bug); (3) already-latest idempotent rerun; (4) deprecated npm /
  cask / WinGet provenance warning, off-PATH detection, failed `claude update`
  emits `WARN` + `OK`, and `--dry-run` performs zero mutations. Include `nobom`
  on `.ps1` and dual POSIX guard on `.sh`.

- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/claude-code/test-setup-claude-code.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/claude-code/test-setup-claude-code.ps1
  ```

  Expected: FAIL (`scripts/setup-claude-code.{sh,ps1}` missing).

- [ ] **Step 4: Implement `scripts/setup-claude-code.{sh,ps1}`, wire installer
      and MDM, verify GREEN**

  Create both scripts (`git update-index --chmod=+x` on `.sh` if on Windows),
  delegate Step 15 in `aitools-install.{sh,ps1}`, add MDM copy block pair in
  `scripts/build-deploy.sh`, and register in `.github/workflows/check.yml`. Run
  `tests/claude-code/`, `tests/install-order/`, `tests/os-guards/`,
  `check-tool-upgrades.py --mode strict --files`, `check-ci-suites.pl`, and
  isolated-`HOME` `build-deploy.sh` syntax check.

- [ ] **Step 5: Independent code-reviewer gate and commit**

---

## Wave 2: Non-Migration Dev CLIs and Cloud Browser Tools

All five tasks (`gh-cli`, `vercel-cli`, `pandoc`, `modal-cli`,
`google-chrome`/`nss-tools`) keep their approved channels (no `/tool-eval`
migration blocker), touch disjoint files, and can fan out in parallel. Every
task MUST complete the real-browser upstream docs check before editing code.

### Task 2.1: Upgrade Hardening and 4-Case Tests for `gh-cli`

#### Files

- Modify: `scripts/setup-gh-cli.sh`, `scripts/setup-gh-cli.ps1`
- Create: `tests/gh-cli/test-setup-gh-cli.sh`,
  `tests/gh-cli/test-setup-gh-cli.ps1`
- Modify (via `/tool-registry` skill): `gh-cli` (`authentication.checkCommand`,
  refreshed versions, fix stale `Step 2` note)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Pattern A (`always-upgrade`), Wave 0 flag contract.
- Produces: Provenance-checked `setup-gh-cli.{sh,ps1}` (`brew list gh` +
  `realpath` + non-zero up-to-date + `hash -r` on macOS; `sudo`-if-non-root +
  `DEBIAN_FRONTEND=noninteractive` + `dpkg-query` usrmerge-safe check on Linux;
  `--source winget --exact --id GitHub.cli` + `'No applicable upgrade found'` +
  install-first non-winget migration + guarded `gh --version` + persistent PATH
  check on Windows; standalone `gh auth status` warning without duplicating
  Step 10; `--dry-run`/`--force`) + 4-case CI suites.

#### Steps

- [ ] **Step 1: Verify `cli.github.com` / `install_linux.md` / Homebrew / WinGet
      via real browser and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/gh-cli/test-setup-gh-cli.{sh,ps1}` (fresh, outdated `2.86 -> 2.88`,
      up-to-date incl. brew non-zero & winget `'No applicable upgrade'`,
      non-preferred/usrmerge `/bin/gh`/root container/`--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/gh-cli/test-setup-gh-cli.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/gh-cli/test-setup-gh-cli.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-gh-cli.{sh,ps1}`, register
      CI, and verify GREEN**

  Re-run bash 5, `/bin/bash` 3.2, `pwsh` suites, `check-tool-upgrades.py --mode
  strict --files`, `check-ci-suites.pl`, and isolated-`HOME` `build-deploy.sh`.

- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 2.2: Fix Windows/Linux Silent Skip and macOS F1 Bug for `vercel-cli`

#### Files

- Modify: `scripts/setup-vercelcli.sh`, `scripts/setup-vercelcli.ps1`
- Create: `tests/vercelcli/test-setup-vercelcli.sh`,
  `tests/vercelcli/test-setup-vercelcli.ps1`
- Modify (via `/tool-registry` skill): `vercel-cli` (`update.npm: "npm install
  -g vercel@latest"`, `purpose`, `nonPreferredMethods`, refreshed versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Pattern A (`always-upgrade`), Wave 0 flag contract.
- Produces: `setup-vercelcli.{sh,ps1}` upgrading via **`npm install -g
  vercel@latest`** (NOT `npm update -g`, which blocks major bumps) on Windows
  and Linux, macOS `brew list vercel-cli` + `realpath` fixing `/usr/local/*`
  npm misclassification + F1 install-first migration + `hash -r` + non-zero
  up-to-date, persistent PATH verification on Windows, preserved `vercel whoami`
  auth check, and `--dry-run`/`--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Verify `https://vercel.com/docs/cli` and Homebrew `vercel-cli`
      via real browser and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/vercelcli/test-setup-vercelcli.{sh,ps1}` (incl. major bump
      `49.0.0 -> 50.28.0` via `npm install -g vercel@latest`, macOS
      `/usr/local/bin/vercel` npm install kept intact when `brew install` fails,
      `vercel whoami` auth, `--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/vercelcli/test-setup-vercelcli.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/vercelcli/test-setup-vercelcli.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-vercelcli.{sh,ps1}`, register
      CI, and verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 2.3: Fix Linux Skip, macOS `.pkg`, and Win Dual-Status for `pandoc`

#### Files

- Modify: `scripts/setup-pandoc.sh`, `scripts/setup-pandoc.ps1`
- Create: `tests/pandoc/test-setup-pandoc.sh`,
  `tests/pandoc/test-setup-pandoc.ps1`
- Modify (via `/tool-registry` skill): `pandoc` (`update.apt`, refreshed
  versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Pattern A (`always-upgrade`), Wave 0 flag contract.
- Produces: `setup-pandoc.{sh,ps1}` upgrading Linux via `sudo`-if-non-root +
  `DEBIAN_FRONTEND=noninteractive` + `apt-get update` + `apt-get install -y
  --only-upgrade pandoc` + `dpkg-query` provenance; macOS `brew list pandoc` +
  `realpath` fixing `/usr/local/bin/pandoc` `.pkg` misclassification + F1
  install-first migration + guarded `pandoc --version` + `hash -r`; Windows
  `--source winget` + non-winget migration + fix dual `OK`+`ERROR` at
  `setup-pandoc.ps1:76-85` (`if/else`); `--dry-run`/`--force` + 4-case CI
  suites. *(If commander later elects GitHub Releases `.deb` for Linux under
  RFI-5975-3, gate that swap behind `/tool-eval`.)*

#### Steps

- [ ] **Step 1: Verify `https://pandoc.org/installing.html`, Homebrew `pandoc`
      WinGet `JohnMacFarlane.Pandoc`, and Ubuntu apt package via real browser
      and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/pandoc/test-setup-pandoc.{sh,ps1}` (Linux `apt-get update` before
      `--only-upgrade` under root & non-root, macOS `/usr/local/bin/pandoc`
      `.pkg` install-first, Windows missing persistent PATH emits `ERROR` with
      zero `OK` row, `--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/pandoc/test-setup-pandoc.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/pandoc/test-setup-pandoc.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-pandoc.{sh,ps1}`, register
      CI, and verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 2.4: Enforce T-Q4 and Fix Parity Bugs for `modal-cli`

#### Files

- Modify: `scripts/setup-modal.sh`, `scripts/setup-modal.ps1`
- Create: `tests/modal/test-setup-modal.sh`, `tests/modal/test-setup-modal.ps1`
- Modify (via `/tool-registry` skill): `modal-cli` (`update`,
  `authentication.envOverride`, refreshed versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: `repair_uv_tool_env()` in `scripts/aitools-lib.sh` /
  `Repair-UvToolEnv` in `scripts/aitools-lib.ps1`, Pattern A, Wave 0 flags.
- Produces: `setup-modal.{sh,ps1}` enforcing Commander Decision T-Q4 (remove
  broken `pip --user` fallback; emit `PREREQ` error + `ACTION` when `uv` is
  absent — or add `--upgrade` if commander overrides RFI-5975-2); migrating
  non-uv installs with `uv tool install --force modal` + verifying `modal`
  resolves inside `uv tool dir --bin`; removing Windows' erroneous Python <3.10
  block when `uv` is present (`setup-modal.ps1:58-92`); adding `hash -r`;
  distinguishing `"already up to date"` vs `"upgraded"`; checking verified
  Modal env-var auth override; `--dry-run`/`--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Verify `https://modal.com/docs/guide` and
      `https://docs.astral.sh/uv/concepts/tools/` via real browser and update
      `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/modal/test-setup-modal.{sh,ps1}` (fresh, `1.2.0 -> 1.3.5` upgrade,
      up-to-date, non-uv `~/.local/bin/modal` collision + broken venv repair +
      Windows Python 3.9 with `uv` present + `uv` absent T-Q4 + `--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/modal/test-setup-modal.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/modal/test-setup-modal.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-modal.{sh,ps1}`, register CI,
      and verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 2.5: Upgrade `google-chrome` and `nss-tools` (`claude-code-web`)

#### Files

- Modify: `scripts/setup-google-chrome.sh`, `scripts/setup-google-chrome.ps1`
- Modify: `reference/tool-ops-google-chrome.md:115-130,200-212`
- Create: `tests/google-chrome/test-setup-google-chrome.sh`
- Create: `tests/google-chrome/test-setup-google-chrome.ps1`
- Modify (via `/tool-registry` skill): `google-chrome` and `nss-tools` (refresh
  `lastVerified`, remove stale cron self-update claim)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: `is_claude_code_web()` / `write_environment_skip()` in
  `scripts/aitools-lib.sh`; `Write-EnvironmentSkip` in
  `scripts/aitools-lib.ps1`.
- Produces: `setup-google-chrome.sh` (`# Upgrade-Policy: always-upgrade`) and
  `setup-google-chrome.ps1` (`# Upgrade-Policy: platform-na` +
  `param([switch]$DryRun,
  [switch]$Force)`) honoring Commander RFI `689c-6`: inside `claude-code-web`,
  runs `apt-get update` ONCE before upgrading BOTH `google-chrome-stable` and
  `libnss3-tools` via `DEBIAN_FRONTEND=noninteractive apt-get install -y
  --only-upgrade`; verifies `dpkg-query` ownership and Google apt repo presence
  (falling back to current `.deb` if repo file missing); reports `dpkg-query`
  version for `nss-tools`; previews upgrades under `--dry-run`; leaves `local`
  as `OK n/a (local)` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Verify `https://www.google.com/linuxrepositories/` and Ubuntu
      `libnss3-tools` metadata via real browser and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/google-chrome/test-setup-google-chrome.{sh,ps1}` (assert
      `apt-get update` runs BEFORE `--only-upgrade` for both Chrome `153 -> 154`
      and `libnss3-tools`, missing apt source falls back to `.deb`, non-dpkg
      wrapper detected, `AITOOLS_ENVIRONMENT=local` returns `n/a (local)`,
      `--dry-run` on already-installed makes zero `apt-get` calls, `uid != 0`
      returns `ERROR`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/google-chrome/test-setup-google-chrome.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/google-chrome/test-setup-google-chrome.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-google-chrome.{sh,ps1}` and
      `reference/tool-ops-google-chrome.md`, register CI, and verify GREEN**
- [ ] **Step 5: Run `md-lint` + `check-path-refs.py`, independent doc/code
      review, and commit**

---

## Wave 3: Non-Migration Core Runtimes (`rust-cargo`, `bash`, `perl`)

Tasks 3.1, 3.2, and 3.3 touch disjoint files and can execute in parallel
(Task 3.3 holds macOS `/usr/bin/perl` behavior on RFI-5975-1 confirmation).

### Task 3.1: Fix F1, Toolchain Warn, and Win Prereqs for `rust-cargo`

#### Files

- Modify: `scripts/setup-rust.sh`, `scripts/setup-rust.ps1`
- Create: `tests/rust/test-setup-rust.sh`, `tests/rust/test-setup-rust.ps1`
- Modify (via `/tool-registry` skill): `rust-cargo` (refreshed versions/docs)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Pattern A (`always-upgrade`), Wave 0 flag contract,
  `Check-BuildPrereqs` in `scripts/aitools-lib.ps1`.
- Produces: `setup-rust.{sh,ps1}` with F1 install-first `rustup` BEFORE
  `brew uninstall rust`; detection of `brew rustup` and `apt rustc`; `OK`
  summary `<= 30` chars; `grep -m1` pipefail hazard removed; `rustup show
  active-toolchain` check emitting `write_warn` when pinned to a fixed release
  instead of `stable`; Windows checking `rustup.exe` (not `cargo.exe`),
  upgrading NASM via `winget upgrade --exact --id NASM.NASM --source winget`,
  and running `uv tool upgrade cmake` with `$LASTEXITCODE` verification
  (coordinated with Task 5.5 `setup-datadog.ps1` per RFI-5975-4);
  `--dry-run`/`--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Verify `https://rustup.rs` and `rustup` docs via real browser
      and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/rust/test-setup-rust.{sh,ps1}` (incl. failed `rustup` install
      preserves Homebrew `rust`, pinned toolchain `1.85.0` triggers `WARN`,
      Windows `cargo` without `rustup` detected, NASM + `uv tool upgrade cmake`
      executed, `--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/rust/test-setup-rust.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/rust/test-setup-rust.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-rust.{sh,ps1}`, register CI,
      and verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 3.2: Implement Non-Exempt Upgrades for `bash` (All OSes)

#### Files

- Modify: `scripts/setup-bash.sh`, `scripts/setup-bash.ps1`
- Create: `tests/bash/test-setup-bash.sh`, `tests/bash/test-setup-bash.ps1`
- Modify (via `/tool-registry` skill): `bash` (populate verified versions on all
  3 OSes, `update` commands)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Pattern A (`always-upgrade`), `.claude/rules/cross-platform.md`
  ("Windows: managed bash" — Git Bash ONLY, NEVER WSL).
- Produces: `setup-bash.{sh,ps1}` honoring Commander RFI `689c-6`: macOS
  upgrades Homebrew `bash` (`brew upgrade bash`) and checks PATH shadowing
  against `/bin/bash` on fresh installs too; Linux upgrades via
  `sudo`-if-non-root + `DEBIAN_FRONTEND=noninteractive` + `apt-get update` +
  `apt-get install -y --only-upgrade bash`; Windows preserves full `X.Y.Z`
  version, annotates `$gitBashPaths` with `# Verified:`/`# UNVERIFIED`, strictly
  ignores WSL `bash`, and upgrades `Git.Git` via `winget upgrade --exact --id
  Git.Git --source winget` (with explicit coordination hook so Wave 5 Task 5.7
  `setup-git.ps1` avoids double-upgrading `Git.Git` in the same installer run,
  e.g., `AITOOLS_GIT_UPGRADED=1` or single-owner handoff); `--dry-run`/`--force`
  and 4-case CI suites.

#### Steps

- [ ] **Step 1: Verify Homebrew `bash`, Ubuntu `bash`, and WinGet `Git.Git`
      docs via real browser and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/bash/test-setup-bash.{sh,ps1}` (macOS `brew upgrade bash` + fresh
      PATH shadow warn, Linux `apt-get update` + `--only-upgrade`, Windows Git
      Bash `X.Y.Z` version + WSL `bash.exe` rejected +
      `winget upgrade --exact --id Git.Git --source winget` + non-winget
      `'No installed package'` warn/migrate, `--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/bash/test-setup-bash.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/bash/test-setup-bash.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-bash.{sh,ps1}`, register CI,
      and verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 3.3: Fix Silent Skip, Git Bash Shadow, and Linux for `perl`

#### Files

- Modify: `scripts/setup-perl.sh`, `scripts/setup-perl.ps1`
- Create: `tests/perl/test-setup-perl.sh`, `tests/perl/test-setup-perl.ps1`
- Modify (via `/tool-registry` skill): `perl` (update macOS policy per
  RFI-5975-1, populate Linux `apt`, refreshed versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Pattern A (`always-upgrade`), Commander ruling on **RFI-5975-1**
  (macOS SIP `/usr/bin/perl` vs Homebrew `perl`; if migrating macOS preferred
  to Homebrew `perl`, complete `/tool-eval` first before editing macOS!).
- Produces: `setup-perl.{sh,ps1}` upgrading Homebrew `perl` when installed on
  macOS (and handling `/usr/bin/perl` per RFI-5975-1); detecting and rejecting
  Git Bash `...\Git\usr\bin\perl.exe` shadow on Windows while upgrading
  Strawberry Perl via `winget upgrade --exact --id StrawberryPerl.StrawberryPerl
  --source winget` (plus install-first non-winget migration); installing and
  upgrading `perl` via `apt-get` on Linux (GH `#10`); `--dry-run` /
  `--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Confirm RFI-5975-1 resolution (run `/tool-eval` first if
      migrating macOS preferred channel to Homebrew), verify upstream
      Perl/Strawberry/apt docs via real browser, and update `/tool-registry`**
- [ ] **Step 2: Write failing 4-case tests in
      `tests/perl/test-setup-perl.{sh,ps1}` (macOS Homebrew upgrade +
      `/usr/bin/perl` handling, Linux fresh + `apt-get` upgrade, Windows Git
      Bash `perl.exe` shadow rejected + Strawberry Perl
      `winget upgrade --source winget --exact` + `'No installed package'` guard,
      `--dry-run`)**
- [ ] **Step 3: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/perl/test-setup-perl.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/perl/test-setup-perl.ps1
  ```

- [ ] **Step 4: Implement fixes in `scripts/setup-perl.{sh,ps1}`, register CI,
      and verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

## Wave 4: Mandatory `/tool-eval` + Phase 2 Commander Approval Gates (HARD STOP)

Per `shared/rules/tool-lifecycle.md` ("Phase 2 gate" and "No-skip gate on
install-method migrations", Incident `#186`), **NO integration code for Wave 5
may be written until the matching Wave 4 evaluation completes ALL 6 rows of the
Already-Installed Upgrade & Version-Transition Matrix (verified in a real
browser + isolated temp `HOME`), writes
`reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md`,
provides a test command, and receives Commander Jose's explicit Phase 2
approval.** Open one lightweight approval issue per tool (per
`plans/sprint-governance-and-context-store/aar.md` `S-5`) so any pending gate
never blocks approved sibling tasks. All 7 evaluations run in parallel!

### Task 4.1: `/tool-eval` for `node` (GH `#200`, LTS `[u/i/s/x]`)

#### Files

- Create: `reference/evaluations/node-multiplatform-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): `node` (`evaluation` status + findings)

#### Interfaces

- Consumes: `/tool-eval` skill (6-row matrix),
  `reference/evaluations/python-uv-2026-12-12.md`.
- Produces: Phase 2 evaluation comparing cross-platform version managers
  (`fnm`, `mise`) vs native channels (Homebrew `node@<LTS>`, WinGet
  `OpenJS.NodeJS.LTS`, official Linux tarballs) across macOS, Windows 11,
  Linux, `claude-code-web`, and `cursor-cloud` (non-root), verifying Active LTS
  catalog JSON (`nodejs.org/dist/index.json`), global `npm` survival across
  majors, and Python-style `[u/i/s/x]` cross-major LTS transitions (`22 -> 24
  -> 26`) -> **HARD STOP for Phase 2 commander approval**.

#### Steps

- [ ] **Step 1: Run `/tool-eval` in a real browser (`nodejs.org/en/download`,
      `fnm`, `mise`, Homebrew, WinGet) and empirically test all 6 matrix rows
      in isolated `HOME`**
- [ ] **Step 2: Write `reference/evaluations/node-multiplatform-<YYYY-MM-DD>.md`
      lint with `md-lint` + `doc-reviewer`, and open Phase 2 approval
      checkpoint**

---

### Task 4.2: `/tool-eval` for `grok-build` (GB-20) and `ripgrep` Audit

#### Files

- Create: `reference/evaluations/grok-build-multiplatform-<YYYY-MM-DD>.md`
- Create (conditional, only if graduating `ripgrep`):
  `reference/evaluations/ripgrep-multiplatform-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): `grok-build` (and `ripgrep` as
  `evaluating` only if graduating)

#### Interfaces

- Consumes: `/tool-eval` skill, `reference/tool-ops-grok-build.md`.
- Produces: Browser-verified unified installer + `grok update` / `agent update`
  6-row matrix tested in isolated `HOME` + `GROK_HOME` (never real `~/.grok`);
  empirical verdict (tested in isolated `PATH` without `rg`) on whether Grok
  Build `2.0.15` still requires external `ripgrep` (driving removal vs full
  `/tool-eval` graduation); architectural recommendation to split
  `scripts/setup-grok-build.{sh,ps1}` into Phase D Step 16b -> **HARD STOP for
  Phase 2 commander approval**.

#### Steps

- [ ] **Step 1: Read `https://docs.grok.com/build/overview.md` and
      install/update docs via real browser; test unified installer,
      `grok update`, and isolated-`PATH` `rg` need in temp `HOME`
      /`GROK_HOME`**
- [ ] **Step 2: Write evaluation doc(s), run `md-lint` + `doc-reviewer`, and
      open Phase 2 approval checkpoint**

---

### Task 4.3: `/tool-eval` for `go` (Linux Official `go.dev` Tarball + SHA-256)

#### Files

- Create: `reference/evaluations/go-linux-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): `go` (`evaluation` + Linux candidate)

#### Interfaces

- Consumes: `/tool-eval` skill.
- Produces: Verified `go.dev/dl/?mode=json` + official Linux tarball SHA-256
  install/upgrade workflow (supporting both root and non-root cloud containers)
  replacing broken Linux `"Homebrew not found"` -> **HARD STOP for Phase 2
  commander approval**.

#### Steps

- [ ] **Step 1: Verify `https://go.dev/doc/install` and `https://go.dev/dl/` via
      real browser; test all 6 matrix rows in isolated Linux temp `HOME`**
- [ ] **Step 2: Write evaluation doc, run `md-lint` + `doc-reviewer`, and open
      Phase 2 approval checkpoint**

---

### Task 4.4: `/tool-eval` for `typst` (Linux Preferred Channel)

#### Files

- Create: `reference/evaluations/typst-linux-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): `typst` (`evaluation` + Linux candidate)

#### Interfaces

- Consumes: `/tool-eval` skill.
- Produces: Verified Linux method (official `typst/typst` GitHub Releases
  `tar.xz` + checksum vs `cargo install --locked typst-cli` vs distro package)
  resolving the `platformStatus.linux: "supported"` / `install.linux: []`
  contradiction -> **HARD STOP for Phase 2 commander approval**.

#### Steps

- [ ] **Step 1: Verify `https://github.com/typst/typst#installation` and
      Releases via real browser; test all 6 matrix rows in isolated Linux temp
      `HOME`**
- [ ] **Step 2: Write evaluation doc, run `md-lint` + `doc-reviewer`, and open
      Phase 2 approval checkpoint**

---

### Task 4.5: `/tool-eval` for `datadog-pup` (Linux + Win Pre-Built Check)

#### Files

- Create: `reference/evaluations/datadog-pup-multiplatform-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): `datadog-pup` (`evaluation` + Linux/Win
  candidates)

#### Interfaces

- Consumes: `/tool-eval` skill.
- Produces: Verified Linux channel replacing invalid Linux `homebrew` (official
  GitHub Releases binary / `.deb` vs `cargo` tagged release) AND live check of
  whether `datadog-labs/pup/releases` now ships pre-built Windows binaries or
  WinGet packages (replacing untagged `main` source builds) -> **HARD STOP for
  Phase 2 commander approval**.

#### Steps

- [ ] **Step 1: Verify `https://github.com/datadog-labs/pup` and Releases via
      real browser; test all 6 matrix rows in isolated temp `HOME`**
- [ ] **Step 2: Write evaluation doc, run `md-lint` + `doc-reviewer`, and open
      Phase 2 approval checkpoint**

---

### Task 4.6: `/tool-eval` and Windows 11 Spike for `pwsh` (MSIX/Self-Kill)

#### Files

- Create: `reference/evaluations/pwsh-multiplatform-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): `pwsh` (`evaluation` + spike results)

#### Interfaces

- Consumes: `/tool-eval` skill, Windows 11 isolated test host/VM.
- Produces: Empirical Windows spike answering: (1) does `winget upgrade --exact
  --id Microsoft.PowerShell --source winget` invoked inside a running `pwsh.exe`
  hosting `aitools-install.ps1` terminate the installer mid-run? (2) how does
  the `7.5 MSI -> 7.6+ MSIX` transition behave (coexistence, PATH precedence,
  whether Python-style `[u/i/s/x]` or detached post-install handoff is
  required)? Plus verified macOS (Homebrew formula + deprecated cask cleanup)
  and Linux (official Microsoft `apt`/ tarball) channels -> **HARD STOP for
  Phase 2 commander approval**.

#### Steps

- [ ] **Step 1: Verify official PowerShell install/upgrade docs via real browser
      and execute the isolated Windows 11 `pwsh` self-upgrade +
      `7.5 MSI -> 7.6+ MSIX` spike**
- [ ] **Step 2: Write evaluation doc with all 6 matrix rows + spike evidence,
      run `md-lint` + `doc-reviewer`, and open Phase 2 approval checkpoint**

---

### Task 4.7: `/tool-eval` for `git` Graduation (`tool-lifecycle.md`)

#### Files

- Create: `reference/evaluations/git-multiplatform-<YYYY-MM-DD>.md`
- Modify (via `/tool-registry` skill): add `git` as `evaluating` (under
  evaluation guard: zero setup scripts until Phase 2 approval!)

#### Interfaces

- Consumes: `/tool-eval` skill, `shared/rules/tool-lifecycle.md` ("Bundled
  dependency graduation").
- Produces: Verified graduation evaluation for `git`: macOS Homebrew `git`
  taking precedence over Apple CLT `/usr/bin/git` (`bootstrap.sh:52`), Windows
  single-owner `Git.Git` coordination with `setup-bash.ps1`, and Linux `apt`
  `git` -> **HARD STOP for Phase 2 commander approval**.

#### Steps

- [ ] **Step 1: Verify `https://git-scm.com/downloads`, Homebrew `git`, WinGet
      `Git.Git`, and Ubuntu `git` via real browser; test all 6 matrix rows in
      isolated temp `HOME`**
- [ ] **Step 2: Write evaluation doc, run `md-lint` + `doc-reviewer`, and open
      Phase 2 approval checkpoint**

---

## Wave 5: Post-Phase-2 Migration Implementations

Each Wave 5 task unlocks **independently** as soon as its matching Wave 4 task
receives explicit Commander Phase 2 approval. All 7 tasks touch disjoint
setup scripts and test suites and can execute in parallel once approved.

### Task 5.1: Extract `setup-node` with Python-Style `[u/i/s/x]` LTS Menu

*Prerequisite: Wave 4 Task 4.1 Phase 2 approval.*

#### Files

- Create: `scripts/setup-node.sh`
- Create: `scripts/setup-node.ps1`
- Create: `tests/node/test-setup-node.sh`
- Create: `tests/node/test-setup-node.ps1`
- Modify: `scripts/aitools-install.sh:551-603` (replace inline Step 6 with
  `validate_and_run`)
- Modify: `scripts/aitools-install.ps1:416-445` (replace inline Step 6 with
  `Invoke-ValidatedScript`)
- Modify: `scripts/build-deploy.sh` (add MDM copy block pair for
  `setup-node.{sh,ps1}`)
- Modify (via `/tool-registry` skill): `node` (`install`, `update`,
  `setupScript`, `knownPaths`, `nonPreferredMethods`)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.1 approved channel, Pattern B (`[u/i/s/x]` +
  verify-before-uninstall),
  `read_menu_choice()` / `Read-MenuChoice` + `_managed_abort()` /
  `Invoke-ManagedAbort` in `scripts/aitools-lib.{sh,ps1}`,
  `tests/managed-files/pty-run.py`,
  `scripts/check-menu-parity.pl`.
- Produces: Standalone `scripts/setup-node.{sh,ps1}` (`# Upgrade-Policy:
  always-upgrade`) implementing: (a) runtime Active LTS catalog query (stderr
  isolated to temp file, core Perl `JSON::PP` on POSIX, `ConvertFrom-Json` on
  Windows, filtering odd non-LTS majors); (b) silent auto-upgrade for
  same-major minor/patch releases (`24.12.0 -> 24.13.1`); (c) Python-style
  `[u/i/s/x]` menu + `[y/n]` default prompt on cross-major LTS transitions
  (`22.x -> 24.x -> 26.x`), verifying `node`, `npm`, and `npx` shims (and
  global npm tools) BEFORE uninstalling old major; (d) `--dry-run` /
  `AITOOLS_DRY_RUN=1` and `--force` / `AITOOLS_FORCE=1`/ non-TTY safe default;
  (e) resolving GH `#200` (eliminating off-PATH keg-only `node@22`); (f) 5-case
  CI suites + `check-menu-parity.pl` parity case.

#### Steps

- [ ] **Step 1: Write failing 5-case + PTY + menu-parity tests in
      `tests/node/test-setup-node.{sh,ps1}`**

  Cover: (1) fresh install verifies `node`, `npm`, `npx` on PATH (GH `#200`
  guard); (2) same-major `v24.12.0 -> v24.13.1` upgrades silently; (3) already
  latest exits `0` idempotently; (4) non-preferred / legacy keg-only `node@22`
  / Windows `'No installed package'`/ non-root Linux cloud / `--dry-run`;
  (5) cross-major `v22.15.0 -> v24.13.1` interactive `[u]`
  (verify-before-uninstall
  and failed shim verify aborts uninstall), `[i]` + `[y/n]` (if side-by-side
  channel selected), `[s]` (still patch-upgrades `22.x`), `[x]` (exit `2`),
  `--force`/non-TTY, noisy stderr on catalog JSON, and `perl
  scripts/check-menu-parity.pl scripts/setup-node.sh scripts/setup-node.ps1`.

- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/node/test-setup-node.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/node/test-setup-node.ps1
  ```

- [ ] **Step 3: Implement `scripts/setup-node.{sh,ps1}`, wire Step 6 + MDM
      `build-deploy.sh`, update `/tool-registry`, register CI**
- [ ] **Step 4: Run `tests/node/` (bash 5, `/bin/bash` 3.2, `pwsh`),
      `check-menu-parity.pl`, `check-tool-upgrades.py --mode strict --files`,
      `tests/install-order/`, `check-ci-suites.pl`, and isolated-`HOME`
      `build-deploy.sh` to verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate, commit, and reference
      `Closes #200` in PR**

---

### Task 5.2: Split `setup-grok-build` (GB-20) and Resolve `ripgrep`

*Prerequisite: Wave 4 Task 4.2 Phase 2 approval (and RFI-5975-5 / RFI-5975-7).*

#### Files

- Create: `scripts/setup-grok-build.sh`
- Create: `scripts/setup-grok-build.ps1`
- Create: `tests/grok-build/test-setup-grok-build.sh`
- Create: `tests/grok-build/test-setup-grok-build.ps1`
- Create (ONLY if Task 4.2 approves graduating `ripgrep`):
  `scripts/setup-ripgrep.{sh,ps1}` and
  `tests/ripgrep/test-setup-ripgrep.{sh,ps1}`
- Modify: `scripts/setup-user-cursor.sh:47-195` (remove legacy Step 1 `rg`,
  Step 2 `cursor.com/install`, Step 2b symlink clobber; wire `AITOOLS_FORCE=1`;
  keep pure Phase E config/rules/skills/TOML fan-out)
- Modify: `scripts/setup-user-cursor.ps1:46-200` (matching cleanup +
  `AITOOLS_FORCE=1`)
- Modify: `scripts/aitools-install.sh`, `scripts/aitools-install.ps1` (add
  Phase D Step 16b `setup-grok-build`)
- Modify: `scripts/build-deploy.sh` (add MDM copy block pair for
  `setup-grok-build`, preserve `setup-user-cursor` markers!)
- Modify (via `/tool-registry` skill): `grok-build` (green health, unified
  install/update, `setupScript`)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.2 approved GB-20 unified installer & `grok update` /
  `agent update` commands, Wave 0 flags.
- Produces: Standalone `scripts/setup-grok-build.{sh,ps1}` (`# Upgrade-Policy:
  always-upgrade`) decoupled from daily `aitools` config sync; clean
  `setup-user-cursor.{sh,ps1}` that never clobbers `~/.local/bin/agent ->
  ~/.grok/bin/agent-host` and never warns on `~/.grok/*`; clean removal (or
  graduated `setup-ripgrep.{sh,ps1}`) for `ripgrep`; 4-case CI suites.

#### Steps

- [ ] **Step 1: Write failing 4-case tests in
      `tests/grok-build/test-setup-grok-build.{sh,ps1}` (isolated `HOME` +
      `GROK_HOME`: fresh unified temp-file/child-`pwsh` install,
      `2.0.14 -> 2.0.15` post-update version re-read, idempotent rerun
      preserving `~/.local/bin/agent -> ~/.grok/bin/agent-host`, legacy
      `cursor.com/install` warning/migration never running `--channel cursor`,
      broken `--version` safe under `set -euo pipefail`, `--dry-run`) +
      regression test in `tests/grok-config/` proving `setup-user-cursor` no
      longer clobbers `agent` symlink**
- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/grok-build/test-setup-grok-build.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/grok-build/test-setup-grok-build.ps1
  ```

- [ ] **Step 3: Implement `scripts/setup-grok-build.{sh,ps1}`, clean
      `setup-user-cursor.{sh,ps1}` (preserving `# --- BEGIN/END ---` deploy
      markers!), update `aitools-install.{sh,ps1}`, `build-deploy.sh`,
      `/tool-registry`, and CI**
- [ ] **Step 4: Run `tests/grok-build/`, `tests/grok-config/`,
      `tests/rules-fanout-cursor/`,
      `check-tool-upgrades.py --mode strict --files`, `check-ci-suites.pl`,
      and isolated-`HOME` `build-deploy.sh` to verify GREEN**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 5.3: Fix Intel macOS, Win MSI False-OK, and Linux Tarball for `go`

*Prerequisite: Wave 4 Task 4.3 Phase 2 approval.*

#### Files

- Modify: `scripts/aitools-lib.sh:5791-5813` (fix `detect_go_provenance()`
  symlink resolution for Intel `/usr/local/bin/go` -> Cellar vs `.pkg`)
- Modify: `scripts/setup-go.sh`, `scripts/setup-go.ps1`
- Create: `tests/go/test-setup-go.sh`, `tests/go/test-setup-go.ps1`
- Modify (via `/tool-registry` skill): `go` (Linux approved tarball method +
  refreshed versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.3 approved Linux `go.dev` tarball + SHA-256 upgrade method,
  Pattern A, Wave 0 flags.
- Produces: Fixed `detect_go_provenance()` distinguishing Intel Homebrew
  (`/usr/local/Cellar/go/...`) from `.pkg` (`/usr/local/go/bin/go`);
  `setup-go.sh` checking `$UPGRADE_RC`, replacing GNU BRE `\|` with `grep -E`,
  upgrading Linux cleanly via approved `go.dev` tarball + SHA-256;
  `setup-go.ps1` removing `'already installed'` false-OK at `:107`, passing
  `--exact --id GoLang.Go --source winget`, moving `choco uninstall` AFTER
  verified winget install (F1), and fixing `Ensure-GopathBinOnPath` leading
  `;` bug; `--dry-run`/`--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Write failing 4-case tests in `tests/go/test-setup-go.{sh,ps1}`
      (incl. Intel macOS `/usr/local/bin/go` symlink to Cellar vs `.pkg`, Linux
      fresh & outdated tarball upgrade with SHA-256 mismatch rejection, Windows
      MSI `'No installed package'` & `'already installed'` never false-OK,
      failed winget install keeps `choco` Go intact, `--dry-run`)**
- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/go/test-setup-go.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/go/test-setup-go.ps1
  ```

- [ ] **Step 3: Implement fixes in `scripts/aitools-lib.sh` and
      `scripts/setup-go.{sh,ps1}`, register CI, and verify GREEN**
- [ ] **Step 4: Run `tests/go/`, `check-tool-upgrades.py --mode strict --files`,
      `check-ci-suites.pl`, and isolated-`HOME` `build-deploy.sh`**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 5.4: Fix Destructive Linux Crash, F1, and Win Winget for `typst`

*Prerequisite: Wave 4 Task 4.4 Phase 2 approval.*

#### Files

- Modify: `scripts/setup-typst.sh`, `scripts/setup-typst.ps1`
- Create: `tests/typst/test-setup-typst.sh`, `tests/typst/test-setup-typst.ps1`
- Modify (via `/tool-registry` skill): `typst` (populate `install.linux` and
  `update.linux`, refreshed versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.4 approved Linux method, Pattern A, Wave 0 flags.
- Produces: `setup-typst.{sh,ps1}` (`# Upgrade-Policy: always-upgrade`) with F1
  install-first before removing `cargo` `typst-cli` / `npm` `typst` on all
  platforms; macOS `command -v brew` guard + `brew list typst` + `realpath` +
  non-zero up-to-date + `hash -r` + guarded `typst --version`; Linux approved
  install/upgrade with zero `brew` calls; Windows `--source winget --exact --id
  Typst.Typst` on both install and upgrade + non-winget install-first migration
  and persistent PATH check; `--dry-run`/`--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Write failing 4-case tests in
      `tests/typst/test-setup-typst.{sh,ps1}` (Linux with NO `brew` on PATH
      installs & upgrades `0.13.1 -> 0.14.2` without deleting cargo/npm first;
      macOS & Windows failed preferred install leaves cargo/npm intact; Windows
      `--exact --source winget` + `'No installed package'` guard; `--dry-run`)**
- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/typst/test-setup-typst.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/typst/test-setup-typst.ps1
  ```

- [ ] **Step 3: Implement fixes in `scripts/setup-typst.{sh,ps1}`, register CI,
      and verify GREEN**
- [ ] **Step 4: Run `tests/typst/`,
      `check-tool-upgrades.py --mode strict --files`, `check-ci-suites.pl`,
      and isolated-`HOME` `build-deploy.sh`**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 5.5: Fix Linux Upgrade, JSON Auth Bug, and CMake for `datadog-pup`

*Prerequisite: Wave 4 Task 4.5 Phase 2 approval.*

#### Files

- Modify: `scripts/setup-datadog.sh`, `scripts/setup-datadog.ps1`
- Create: `tests/datadog/test-setup-datadog.sh`,
  `tests/datadog/test-setup-datadog.ps1`
- Modify (via `/tool-registry` skill): `datadog-pup` (replace invalid Linux
  `homebrew` preference, update Windows method if pre-built approved, refreshed
  versions)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.5 approved Linux (and optional Windows) method, Pattern A,
  Wave 0 flags, RFI-5975-4 CMake upgrade ownership decision.
- Produces: `setup-datadog.{sh,ps1}` (`# Upgrade-Policy: always-upgrade`) with
  macOS old-tap F1 install-first + PATH shadow check + `$UPGRADE_RC` check +
  **fixed `pup auth status` regex matching BOTH `'not authenticated'` AND
  `'"authenticated":\s*false'`** (`setup-datadog.sh:221` parity with `.ps1:150`);
  Linux approved install/upgrade (no Homebrew requirement); Windows approved
  method (or hardened cargo with `$LASTEXITCODE` checked on `uv tool install
  cmake`, `uv tool upgrade cmake` when uv-managed, non-cargo shadow detection,
  and `Write-AitWarn` + `OK` when upgrade fails on working `pup`);
  `--dry-run`/`--force` + 4-case CI suites.

#### Steps

- [ ] **Step 1: Write failing 4-case tests in
      `tests/datadog/test-setup-datadog.{sh,ps1}` (incl. Linux fresh & outdated
      upgrade without `brew`, `pup auth status` JSON `{"authenticated": false}`
      triggers `ACTION` on BOTH `.sh` and `.ps1`, macOS old tap
      `datadog/pack/pup` kept intact if new tap fails, Windows
      `uv tool install cmake` failure never logs `"succeeded"`, working `pup`
      upgrade failure emits `WARN` + `OK`, `--dry-run`)**
- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/datadog/test-setup-datadog.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/datadog/test-setup-datadog.ps1
  ```

- [ ] **Step 3: Implement fixes in `scripts/setup-datadog.{sh,ps1}`, register
      CI, and verify GREEN**
- [ ] **Step 4: Run `tests/datadog/`,
      `check-tool-upgrades.py --mode strict --files`, `check-ci-suites.pl`,
      and isolated-`HOME` `build-deploy.sh`**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 5.6: Create `setup-pwsh` Based on Windows MSIX/Self-Upgrade Spike

*Prerequisite: Wave 4 Task 4.6 spike + Phase 2 approval.*

#### Files

- Create: `scripts/setup-pwsh.sh`, `scripts/setup-pwsh.ps1`
- Create: `tests/pwsh/test-setup-pwsh.sh`, `tests/pwsh/test-setup-pwsh.ps1`
- Modify: `scripts/aitools-install.sh:96` (fix Windows Git Bash `pwsh` discovery
  violation + add `setup-pwsh` step)
- Modify: `scripts/aitools-install.ps1` (add `setup-pwsh` step per
  spike-verified safe handoff)
- Modify: `scripts/build-deploy.sh` (add MDM copy block pair for
  `setup-pwsh.{sh,ps1}`)
- Modify (via `/tool-registry` skill): `pwsh` (`setupScript`, Linux method,
  Windows MSIX transition policy)
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.6 empirical Windows `7.5 MSI -> 7.6+ MSIX` & live-host
  upgrade contract, Pattern A/B, Wave 0 flags.
- Produces: `scripts/setup-pwsh.{sh,ps1}` (`# Upgrade-Policy: always-upgrade`)
  supporting macOS Homebrew upgrade + deprecated cask cleanup, Linux approved
  install/upgrade, and Windows spike-verified safe upgrade (implementing
  Pattern B `[u/i/s/x]` + `check-menu-parity.pl` or detached post-installer
  handoff so `aitools install` is never killed mid-run); plus fixed Git Bash
  `pwsh` discovery in `aitools-install.sh:96` and 4-case CI suites.

#### Steps

- [ ] **Step 1: Write failing 4-case tests in
      `tests/pwsh/test-setup-pwsh.{sh,ps1}` (matching Task 4.6 spike contract,
      incl. macOS deprecated cask cleanup, Linux upgrade, Windows live-host safe
      upgrade/handoff + `'No installed package'` guard, `--dry-run`; add PTY +
      `check-menu-parity.pl` if `[u/i/s/x]` selected)**
- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/pwsh/test-setup-pwsh.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/pwsh/test-setup-pwsh.ps1
  ```

- [ ] **Step 3: Implement `scripts/setup-pwsh.{sh,ps1}`, fix
      `aitools-install.sh:96`, wire installer + MDM `build-deploy.sh`,
      register CI, and verify GREEN**
- [ ] **Step 4: Run `tests/pwsh/`, `tests/bootstrap/`,
      `check-tool-upgrades.py --mode strict --files`, `check-ci-suites.pl`,
      and isolated-`HOME` `build-deploy.sh`**
- [ ] **Step 5: Independent code-reviewer gate and commit**

---

### Task 5.7: Graduate `git` (`setup-git`) with Single-Owner Win `Git.Git`

*Prerequisite: Wave 4 Task 4.7 Phase 2 approval (and RFI-5975-8).*

#### Files

- Create: `scripts/setup-git.sh`, `scripts/setup-git.ps1`
- Create: `tests/git/test-setup-git.sh`, `tests/git/test-setup-git.ps1`
- Modify: `scripts/bootstrap.sh:52`, `scripts/bootstrap.ps1:51-58`
- Modify: `scripts/setup-bash.ps1` (coordinate single-owner `Git.Git` upgrade)
- Modify: `scripts/aitools-install.sh`, `scripts/aitools-install.ps1`,
  `scripts/build-deploy.sh`
- Modify: `shared/claude-shared.md` (+ note dotprofile `claude/CLAUDE.md`
  Managed CLI Tools row per `shared/rules/tool-lifecycle.md:138-139`)
- Modify: `scripts/check-post-push.sh`, `scripts/check-post-push.ps1`
  (`TOOL_CMDS` entry for `git`)
- Modify (via `/tool-registry` skill): promote `git` to full managed entry
- Modify: `.github/workflows/check.yml`

#### Interfaces

- Consumes: Task 4.7 Phase 2 approval, Task 3.2 `setup-bash.ps1` coordination
  contract, Pattern A, Wave 0 flags.
- Produces: Graduated `scripts/setup-git.{sh,ps1}` (`# Upgrade-Policy:
  always-upgrade`) resolving macOS Apple CLT `/usr/bin/git` PATH shadowing with
  Homebrew `git`, owning the single Windows `winget upgrade --exact --id
  Git.Git --source winget` pass shared cleanly with `setup-bash.ps1`, and
  upgrading Linux `git` via `apt-get`; full `/tool-adopt` onboarding + 4-case
  CI suites.

#### Steps

- [ ] **Step 1: Write failing 4-case tests in
      `tests/git/test-setup-git.{sh,ps1}` (macOS Homebrew `git` overrides
      `/usr/bin/git`, Linux `apt-get` upgrade, Windows single-owner `Git.Git`
      upgrade + `setup-bash.ps1` no-double-upgrade coordination +
      `'No installed package'` guard, `--dry-run`)**
- [ ] **Step 2: Run tests to verify RED**

  macOS / Linux (bash):

  ```bash
  bash tests/git/test-setup-git.sh
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File tests/git/test-setup-git.ps1
  ```

- [ ] **Step 3: Implement `scripts/setup-git.{sh,ps1}`, complete full
      `/tool-adopt` onboarding checklist (installer, `build-deploy.sh`,
      `TOOL_CMDS`, `shared/claude-shared.md`, `/tool-registry`), register CI,
      and verify GREEN**
- [ ] **Step 4: Run `tests/git/`, `tests/bash/`,
      `check-tool-upgrades.py --mode strict --files`, `check-ci-suites.pl`,
      and isolated-`HOME` `build-deploy.sh`**
- [ ] **Step 5: Independent doc/code review and commit (list onboarding rows
      under `"Review after"`)**

---

## Wave 6: Strict Enforcement Flip and Closure

Executes only after ALL Wave 0-5 tasks are merged to `main`.

### Task 6.1: Flip `STRICT_UPGRADES` to Strict Mode Across All Gates

#### Files

- Modify: `scripts/check-script-compliance.sh:52` (inserted in Task 0.2:
  `STRICT_UPGRADES=true`)
- Modify: `scripts/check-script-compliance.ps1:43` (inserted in Task 0.2:
  `$StrictUpgrades = $true`)
- Modify: `scripts/check-pre-commit.sh` (flip Step 22/23 to `--mode strict`)
- Modify: `scripts/check-pre-commit.ps1` (flip Step 22/23 to `--mode strict`)
- Modify: `.github/workflows/check.yml` (flip standalone
  `check-tool-upgrades.py` step to `--mode strict`)

#### Interfaces

- Consumes: 100% migrated Wave 0-5 setup scripts and `/tool-registry`
  `updatePolicy` fields.
- Produces: Hard CI and pre-commit enforcement blocking any future PR that
  adds a bare skip-on-detect, winget `'No installed package'` false-OK,
  missing `# Upgrade-Policy:` header, or non-GUI `vendor-auto-update` claim.

#### Steps

- [ ] **Step 1: Dry-run strict mode across the full repository BEFORE flipping
      toggles**

  macOS / Linux (bash):

  ```bash
  python3 scripts/check-tool-upgrades.py --root . --mode strict --format text
  ```

  Windows (PowerShell):

  ```powershell
  python scripts/check-tool-upgrades.py --root . --mode strict --format text
  ```

  Expected: exit `0`, zero violations across every managed-tool setup script
  and `aitools-install.{sh,ps1}`.

- [ ] **Step 2: Flip toggles to strict mode in
      `check-script-compliance.{sh,ps1}`, `check-pre-commit.{sh,ps1}`, and
      `.github/workflows/check.yml`**
- [ ] **Step 3: Run complete verification matrix**

  macOS / Linux (bash):

  ```bash
  bash scripts/check-script-compliance.sh
  bash scripts/check-pre-commit.sh
  bash scripts/check-pre-push.sh
  python3 scripts/check-path-refs.py
  git ls-files 'tests/*/test-*.sh' 'tests/*/test-*.ps1' | perl scripts/check-ci-suites.pl .github/workflows/check.yml
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File scripts/check-script-compliance.ps1
  pwsh -NoProfile -File scripts/check-pre-commit.ps1
  pwsh -NoProfile -File scripts/check-pre-push.ps1
  python scripts/check-path-refs.py
  ```

  Expected: exit `0` across all checks, zero failures.

- [ ] **Step 4: Independent review, ship PR, and verify green CI across macOS,
      Linux, and Windows**

---

### Task 6.2: Close Incident `#187`, Close Tracking GH Issue, and Update Docs

#### Files

- Modify (via `/incident` skill): close Incident `#187` with version, date,
  rootCause, correctiveAction, and preventionLayer (`check-tool-upgrades.py`
  and 4-case CI suites)
- Modify: `ROADMAP.md`, `RELEASE_NOTES.md`,
  `reference/tool-dependencies-and-order.md`

#### Interfaces

- Consumes: Merged Wave 0-6 PRs and green post-push verification.
- Produces: Closed Incident `#187`, closed tracking GitHub issue, updated
  step-order reference doc, and final `check-post-push.{sh,ps1} --extensive`
  green run.

#### Steps

- [ ] **Step 1: Close Incident `#187` via `/incident` skill and update
      `ROADMAP.md`, `RELEASE_NOTES.md`, and
      `reference/tool-dependencies-and-order.md`**
- [ ] **Step 2: Run `md-lint`, `check-path-refs.py`, and independent
      `doc-reviewer` on all modified docs**
- [ ] **Step 3: After merge to `main`, run post-push verification**

  macOS / Linux (bash):

  ```bash
  bash scripts/check-post-push.sh --extensive
  ```

  Windows (PowerShell):

  ```powershell
  pwsh -NoProfile -File scripts/check-post-push.ps1 -Extensive
  ```

  Expected: exit `0`, zero failures, Step 21 `TOOL_CMDS` and Step 23
  compliance PASS.

---

## Upcoming Tools Upgrade Standards (`markdownlint-cli2`, `codex`, `opencode`)

All three upcoming tools are currently absent from `/tool-registry` and are
NOT bundled into Wave 1-5 code edits. When onboarded on their individual
per-tool Phase 2 issues (per `plans/sprint-governance-and-context-store/aar.md`
`S-5`: `markdownlint-cli2` under GH `#249`/`#203`; `codex`, which has a Tier-2
hook adapter from GH `#208`/`PR #232` and context notes in GH `#270` but no
tool-onboarding issue yet; and `opencode`, mentioned only in multi-harness
context/study docs `GH #270` and `plans/aitools-2.0/superpowers-study.html`
with no onboarding issue yet), each MUST pass all four mandatory gates enforced
by Wave 6 strict mode:

1. **Hard Phase 2 Gate (`shared/rules/tool-lifecycle.md:33-53`) + `#249`
   Rigor:**
   Complete `/tool-eval` first (including GH `#249`'s 7 `viewsesh` supply-chain
   checks: 30-day release age, SLSA/provenance attestations, 6-target OSxarch
   matrix, dual-platform must-fail fixture proofs, pin-to-doc SHA checks, and
   supported-environment coverage). Write ZERO setup scripts, installer steps,
   `build-deploy.sh` entries, `TOOL_CMDS` entries, or `CLAUDE.md` rows while
   `evaluating`; wait for explicit Commander Phase 2 approval per tool.
2. **Mandatory `# Upgrade-Policy:` Header (CLI-Only, Never
   `vendor-auto-update`):**
   - `codex` and `opencode`: `# Upgrade-Policy: always-upgrade` (verify native
     self-updater such as `opencode upgrade` vs package manager, npm/native
     PATH shadowing, Windows default shell behavior for `codex`, and
     `~/.codex/hooks.json` trust persistence during `/tool-eval`).
   - `markdownlint-cli2`: `# Upgrade-Policy: always-upgrade` (e.g., global
     `npm install -g markdownlint-cli2@latest` or Homebrew — NEVER `npx`/`bunx`,
     runs after `setup-node`) OR `# Upgrade-Policy: supply-chain-hash-pin` if
     `/tool-eval` selects a committed pin file with matching `updatePolicy` via
     `/tool-registry`.
3. **Mandatory 6-Row Upgrade & Version-Transition Matrix
   (`shared/skills/tool-eval/SKILL.md`):**
   Record all 6 rows (fresh, outdated patch, older minor/major, already latest,
   non-preferred channel, minimum dependency/manager version) in
   `reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md`, verified both via
   real browser and isolated temp `HOME`.
4. **Mandatory 4-Case CI Test Gate & Full Onboarding Parity
   (`shared/skills/tool-adopt/SKILL.md`):**
   Commit `tests/<tool>/test-setup-<tool>.{sh,ps1}` (fresh, outdated upgrade,
   idempotent up-to-date, non-preferred/shadow + `--dry-run`, bash 3.2 +
   Windows `nobom`), register single-line steps in `.github/workflows/check.yml`
   (`check-ci-suites.pl`), add `build-deploy.sh` MDM blocks, update BOTH
   `check-post-push.{sh,ps1}` `TOOL_CMDS`, add `shared/claude-shared.md` +
   dotprofile `claude/CLAUDE.md` rows, and pass
   `python3 scripts/check-tool-upgrades.py --mode strict`.

---

## Open Commander RFIs (Decisions Before Affected Waves)

Every open choice belonging to Commander Jose is surfaced with a concrete
suggested answer (`UCI: Suggest answers with questions`):

| RFI ID | Domain / Wave Affected | Question | Suggested Answer |
| --- | --- | --- | --- |
| `RFI-5975-1` | `perl` macOS (Wave 3 Task 3.3) | `/usr/bin/perl` is SIP-protected on macOS and currently marked `preferred: true` in `/tool-registry`. Should macOS keep `/usr/bin/perl` as system baseline (upgrading Homebrew `perl` only when already installed), or run `/tool-eval` to migrate macOS preferred to Homebrew `perl`? | Keep `/usr/bin/perl` acceptable on macOS while upgrading Homebrew `perl` whenever present (avoids forcing extra Homebrew toolchain installs on every Mac unless newer Perl features are needed). |
| `RFI-5975-2` | `modal-cli` T-Q4 (Wave 2 Task 2.4) | Commander Decision T-Q4 removed automatic `pip` fallback for `modal`, yet `setup-modal.{sh,ps1}` still runs `pip install --user modal` (without `--upgrade`). Remove the `pip` fallback now (emitting `PREREQ` error + `ACTION` if `uv` absent), or temporarily add `--upgrade`? | Enforce T-Q4 now and remove the `pip` fallback (`setup-uv` runs in Step 2 before Step 20 `setup-modal`, and `pip --user` fails under PEP 668 on Ubuntu 24.04 anyway). |
| `RFI-5975-3` | `pandoc` Linux channel (Wave 2 Task 2.3) | Stay on Ubuntu `apt` (`apt-get update && apt-get install -y --only-upgrade pandoc`) now, or open a Wave 4 `/tool-eval` to migrate Linux to GitHub Releases `.deb` for Pandoc 3.9+ / Typst 0.14+ parity? | Fix Ubuntu `apt` upgrade in Wave 2 immediately (no migration delay), and only trigger a `.deb` `/tool-eval` if Typst 0.14+ PDF builds hit an Ubuntu archive Pandoc version floor. |
| `RFI-5975-4` | Windows `cmake` upgrade ownership (Wave 3 Task 3.1 / Wave 5 Task 5.5) | `setup-datadog.ps1:35` installs `cmake` via `uv tool install cmake` when missing, but nothing ever runs `uv tool upgrade cmake`. Should `uv tool upgrade cmake` live in `setup-rust.ps1` (alongside NASM/cargo prereqs), inside `setup-datadog.ps1`, or should `cmake` graduate to a managed tool? | Place `uv tool upgrade cmake` (with `$LASTEXITCODE` check) in `setup-rust.ps1` as the single cargo-prereq owner (and fix `$LASTEXITCODE` in `setup-datadog.ps1` unless Task 4.5 moves Windows `pup` off source builds). |
| `RFI-5975-5` | `grok-build` split (Wave 4 Task 4.2 / Wave 5 Task 5.2) | Should `grok-build` binary install/upgrade split out of daily `setup-user-cursor.{sh,ps1}` into standalone `scripts/setup-grok-build.{sh,ps1}` in Phase D Step 16b (matching `setup-antigravity` vs `setup-user-antigravity`)? | Yes — keeps daily `aitools` config sync purely declarative and prevents live binary self-updates during config sync. |
| `RFI-5975-6` | `node` `/tool-eval` candidates (Wave 4 Task 4.1) | Should `node` `/tool-eval` evaluate cross-platform version managers (`fnm`, `mise`) as primary candidates alongside native managers (Homebrew `node@<LTS>`, WinGet `OpenJS.NodeJS.LTS`, Linux tarballs) to unlock uniform Active LTS + Python-style `[u/i/s/x]` parity across all OSes and non-root cloud containers? | Yes — evaluate `fnm` and `mise` directly against native managers in Task 4.1 so Phase 2 compares concrete cross-platform evidence. |
| `RFI-5975-7` | `ripgrep` fate (Wave 4 Task 4.2 / Wave 5 Task 5.2) | If Task 4.2 proves Grok Build `2.0.15` no longer needs external `rg`, should Step 1 be removed from `setup-user-cursor.{sh,ps1}` or should `ripgrep` graduate to a standalone managed CLI tool (`scripts/setup-ripgrep.{sh,ps1}`)? | Remove Step 1 if Grok Build does not need external `rg`; graduate via full `/tool-eval` + `/tool-adopt` only if required or explicitly desired as a standalone managed CLI. |
| `RFI-5975-8` | `git` graduation & Windows `Git.Git` owner (Wave 3 Task 3.2 / Wave 4 Task 4.7) | Should `git` graduate to a full managed tool (`scripts/setup-git.{sh,ps1}`) owning the single Windows `Git.Git` upgrade (fixing macOS Apple CLT shadowing and Windows Git/Git Bash freeze) while `setup-bash.ps1` verifies Git Bash without double-upgrading? | Yes — `git` is a universal project dependency (`shared/rules/tool-lifecycle.md:54-59`), and a single `Git.Git` owner eliminates Windows upgrade duplication between `git` and `bash`. |
| `RFI-5975-9` | `google-chrome` / `nss-tools` in `cursor-cloud` (Wave 2 Task 2.5) | Once decision P-2 adds `AITOOLS_ENVIRONMENT=cursor-cloud`, keep `setup-google-chrome.sh` scoped to `claude-code-web` only, or extend via `/tool-eval` to `cursor-cloud`? | Keep `claude-code-web` only for Wave 2 (per D-CHR1) and track `cursor-cloud` separately under P-2. |
| `RFI-5975-10` | Windows `bash` in `check-post-push.ps1` (Wave 0 Task 0.3) | `.claude/rules/cross-platform.md:225`, `scripts/check-lib.ps1:238-241`, and Windows CI AST gate `tests/check-no-git-bash/test-check-no-git-bash.ps1:152-165` forbid `check-post-push.ps1` from calling `ResolveGitBash` or invoking `bash.exe`. Should Task 0.3 keep Windows `bash` out of `check-post-push.ps1` (relying on `git --version` / Git for Windows metadata), or carve out a scoped read-only Step 21 `bash --version` exception updating those three files in the same PR? | Keep Windows `bash` out of `check-post-push.ps1` so commander's 2026-11-14 no-Git-Bash rule and `test-check-no-git-bash.ps1` stay intact (track Git for Windows via `git --version` once Task 5.7 graduates `git`). |

---

## Plan Promotion and Execution Handoff

Once Commander Jose approves this plan (and resolves any Wave-blocking RFIs):

1. Promote this file directly to
   `plans/all-tool-upgrades/implementation-plan.md`
   on `main` (`CLAUDE.md` "Channel exception": `git pull --ff-only`, copy,
   verify `md-lint` + `check-path-refs.py`, commit with `git commit -F`, push).
2. File the GitHub tracking issue using the companion issue body
   (`gh issue create --title "..." --body-file <issue-body.md>`), then update
   Incident `#187` (`status: "planned"`, retaining existing `#238` in `linked`
   alongside `plans/all-tool-upgrades/implementation-plan.md + GH #<N>`) via
   the `/incident` skill.
3. **Recommended execution approach:** **Subagent-driven**
   (`superpowers:subagent-driven-development` adapted per `aitools` `/delegate`
   and D-DEL6) — Wave 0's 3 tasks, Wave 1's 3 tasks, Wave 2's 5 tasks, Wave 3's
   3 tasks, Wave 4's 7 `/tool-eval` evaluations, and Wave 5's 7 post-approval
   migrations have crisp disjoint file boundaries, and a fresh code/doc
   reviewer per task prevents silent regressions across 23+ managed tools on
   three operating systems.
