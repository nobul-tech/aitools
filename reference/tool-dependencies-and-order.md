# Managed Tool Dependencies and Execution Order

## Intent

### Purpose

Document the complete per-tool dependency matrix, ASCII dependency and
execution-order graphs, and verified ordering hazards for every managed tool,
MCP server, and harness deployment step across all supported platforms and
environments, establishing the authoritative target order for `aitools-install`
and `aitools`.

### Scope

Inter-tool runtime, installer, package-manager, and build dependencies;
dependency DAG and current-vs-target execution order ASCII diagrams; verified
ordering hazards and cross-platform gaps. NOT per-tool install commands,
verified versions, or provenance (use the `/tool-registry` skill). NOT
evaluation criteria, lifecycle gates, or onboarding checklists (`/tool-eval`
skill, `.claude/rules/tool-lifecycle.md`, `/tool-adopt` skill). NOT per-harness
operational behavior (`reference/tool-ops-claude-code.md`,
`reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`). NOT
script modifications themselves (tracked by the remediation GitHub issue).

### Audience

Maintainers, agents adopting or reordering tools in `scripts/`, and the
commander reviewing installation order decisions.

v1.4 (2026-12-31, mission `Med21-001-refs-order-harvest`): Phase E follows the
run order of PR #298: `setup-user-opencode` (24.2) and `setup-user-codex`
(24.3) run before `setup-user-agents` (24.4); the later steps renumber to
24.11 and Sync #12. Section 2.4 gains the two rows (14 script pairs: 2 Phase
C and 12 Phase E), the Phase D diagram gains Steps 16b (`setup-codex`) and 16c
(`setup-opencode`), and section 4.3 lists both scripts.

v1.3 (2026-12-30, Batches 1–3b & Batch 5a): Adopted Option AGY-Direct (RFIs
`e7bd-14`, `e7bd-15`, `e7bd-28`), retiring `~/.aitools/antigravity/` and
`~/.gemini/config/plugins/aitools/`, staging `~/.aitools/instructions/USER.md`
once in `deploy-harness`, and deploying native `~/.gemini/config/AGENTS.md`
(no YAML frontmatter, `< 24,000 B`), `~/.gemini/config/rules/*.md`
(`trigger: always_on`, `< 24,000 B`/file, `60,000 B` advisory aggregate
warning), and `~/.gemini/config/skills.json` `"exclude"` (intersected with
non-retired `~/.aitools/skills/`, with POSIX `python3` fallback when `node` is
absent); added `scripts/setup-user-agents.sh/.ps1` for universal
`~/.agents/skills/` fan-out (Phase E Step 24.2 / Daily Sync #3; harness/user
config script count is now 12 script pairs: 2 Phase C + 10 Phase E); shipped
P-2 `cursor-cloud` detection (`AITOOLS_ENVIRONMENT=cursor-cloud` or Linux Unix
socket `${CURSOR_AGENT_SOCKET:-/run/cursor/api.sock}`, clamped to `local` off
Linux) gating `~/.cursor/skills/` strictly to `cursor-cloud` (RFI `e7bd-17`);
added Cursor `~/.cursor/rules/user-preferences.mdc` (RFI `e7bd-16`),
line-anchored zombie `~/.cursor/AGENTS.md` relay-section cleanup, presence
guards on `~/.cursor` and `${GROK_HOME:-~/.grok}`, `toml_config_merge` /
`Invoke-TomlConfigMerge` with managed `[compat.cursor] = false` fleet defaults,
and dead dotprofile `claude/skills/` cleanup in `setup-user-skills`.

v1.2 (2026-12-29): Retired the Agent Relay Channel (commander 2026-12-29) —
removed Step 25 (`sync-relay-to-cursor-agents.py`) and the daily sync relay tail
from `scripts/aitools-install.{sh,ps1}`, `scripts/aitools`, and
`scripts/aitools.ps1` (11 harness/user config script pairs at v1.2: 2 Phase C +
9 Phase E).

v1.1 (2026-12-12, mission `689c-4-reorder-install-tools`, closes Issue `#236`):
Remediated ordering hazards **H1–H7** in `scripts/aitools-install.{sh,ps1}`,
`scripts/aitools`, `scripts/aitools.ps1`, and `scripts/setup-perl.sh`.
Implemented the Phase A–E execution order (`brew -> uv -> python -> pywinpty ->
perl -> bash -> node -> rust -> go -> gh/config/shell -> apps -> deploy-harness
-> unified setup-user-* -> sync-relay`), unified daily `deploy_configs` /
`Deploy-Configs` with Step 24, added POSIX in-session `PATH` hygiene
(`$HOME/.local/bin` ahead of Homebrew + `$HOME/.cargo/bin`), switched Step 25 &
daily relay sync to `harness_python` / `Get-HarnessPython`, fixed macOS
`setup-perl.sh` to verify system `perl` before requiring `brew`, updated Step 3
Python description to reflect unpinned `setup-python` (PR `#240`), and added TDD
ordering test suites `tests/install-order/test-install-order.{sh,ps1}` in 3-OS
CI. H8 (`GB-20`) and H9 (`#14`) remain open tracked follow-ups.

v1.0 (2026-12-12, mission `689c-1-tool-deps-order`): Initial cross-platform
dependency audit of all 23 managed tools (22 existing entries in the
`/tool-registry` skill plus newly adopted `brew`), 4 managed MCP servers, and 11
harness/user-configuration scripts across all supported platforms and
environments (`reference/cross-platform-detail.md` "Supported platforms and
environments"). Incorporates commander decisions of 2026-12-12: adopting `brew`
(macOS-only, `brew update` only) near the start of `aitools-install`, and
promoting `uv` and `python` ahead of applications (`brew -> uv -> python -> ...
-> apps -> deploy configs`).

---

## 1. Platform & Environment Scope

Authoritative platform and environment list:
`reference/cross-platform-detail.md` "Supported platforms and environments".

This analysis covers every supported platform and environment with equal visibility:

| Platform / Environment | Native Installer Pair | Primary OS Package Manager | Notes |
|---|---|---|---|
| **macOS** (Apple Silicon; Intel best-effort) | `scripts/bootstrap.sh`, `scripts/aitools-install.sh`, `scripts/setup-*.sh` | Homebrew (`brew`) — newly managed (`brew update` only) | System `/bin/bash` is 3.2; Homebrew supplies bash 5.x and most CLIs/casks |
| **Windows 11** | `scripts/bootstrap.ps1`, `scripts/aitools-install.ps1`, `scripts/setup-*.ps1` | WinGet (`winget`, built into Windows 11 App Installer) | Requires PowerShell 7 (`pwsh`) and Git for Windows (Git Bash); never WSL |
| **Linux — Ubuntu 24.04 / 22.04 (`local`)** | `scripts/bootstrap.sh`, `scripts/aitools-install.sh`, `scripts/setup-*.sh` | `apt-get` (plus native installers / `npm` / `cargo`) | Several POSIX setup scripts still lack native Linux paths (see Hazard H9) |
| **Linux — Claude Code web (`claude-code-web`)** | Same POSIX `.sh` scripts (`AITOOLS_ENVIRONMENT=claude-code-web`) | `apt-get` (root container, no display, agent-proxy CA) | Only environment where `setup-google-chrome.sh` installs Chrome + `nss-tools` |
| **Linux — Cursor cloud (`cursor-cloud`)** | Same POSIX `.sh` scripts (P-2 shipped: `AITOOLS_ENVIRONMENT=cursor-cloud` or Linux Unix socket `${CURSOR_AGENT_SOCKET:-/run/cursor/api.sock}`; clamped to `local` off Linux) | `apt-get` (headless Ubuntu VM) | Desktop GUI apps (`antigravity`, `antigravity-ide`) report `n/a (headless)`; only environment where `setup-user-cursor` / `setup-user-skills` deploy `~/.cursor/skills/` (RFI `e7bd-17`) |

---

## 2. Complete Per-Tool Dependency Matrix

Every managed tool in the `/tool-registry` skill (plus newly adopted `brew`),
verified against live code in `scripts/bootstrap.sh`, `scripts/bootstrap.ps1`,
`scripts/aitools-install.sh`, `scripts/aitools-install.ps1`, `scripts/aitools`,
`scripts/aitools.ps1`, `scripts/aitools-lib.sh`, `scripts/aitools-lib.ps1`, and
every `scripts/setup-*.sh/.ps1` pair.

Legend for dependency types: **Hard** = fails if absent; **Preferred** = used
first with fallback; **Optional/Cleanup** = used only if present (e.g., removing
non-preferred installs or optional build prereq); **Runtime** = needed when the
tool runs, not to install it.

### 2.1 Bootstrap & OS Prerequisites (Non-Registry Foundations)

| Prerequisite | macOS | Windows 11 | Linux (Ubuntu / Cloud) | Depended On By |
|---|---|---|---|---|
| **OS Package Manager** | Homebrew (`brew`) — graduating to managed tool | `winget` (Windows App Installer) | `apt-get` (+ `sudo` on local Linux) | Nearly all managed tool setup scripts |
| **Git (`git`)** | Installed by `scripts/bootstrap.sh` (`brew install git`) | Installed by `scripts/bootstrap.ps1` (`winget install Git.Git`, also supplies Git Bash) | Installed by `scripts/bootstrap.sh` (`apt-get install git curl`) | `bootstrap`, `aitools` CLI (`git pull`), `deploy-harness` (`git ls-files`), `setup-bash.ps1`, `setup-datadog` (`cargo install --git`), `claude-code` |
| **HTTP Client (`curl` / `Invoke-RestMethod`)** | Built-in `curl` | Built-in PowerShell `Invoke-RestMethod` (`irm`) | Installed by `bootstrap.sh` (`curl`); `setup-gh-cli.sh` auto-installs `wget` | `bootstrap`, `claude-code`, `antigravity-cli`, `rust-cargo`, `grok-build`, `google-chrome` |
| **C Linker / Toolchain** | Xcode Command Line Tools (installed with Homebrew) | MSVC Build Tools (`Microsoft.VisualStudio.2022.BuildTools`, Desktop C++ workload) + `NASM` + `CMake` | System `gcc`/`cc` (+ `nasm` on `x86_64`, `cmake`) | `rust-cargo`, `datadog-pup` (Windows primary; POSIX `cargo` fallback) |

### 2.2 Managed Tools (23 Tools)

| # | Tool (Registry Slug) | Platform Support (macOS / Win / Linux) | Dependencies — macOS | Dependencies — Windows 11 | Dependencies — Linux (Local / Cloud) | Reverse Dependents (What Needs This Tool) | Current Step (`.sh` / `.ps1`) | Target Phase & Step |
|---|---|---|---|---|---|---|---|---|
| 1 | **Homebrew** (`brew`) *(adopted PR #235)* | `supported` / `n/a` / `n/a` | **Hard**: `curl`, `bash`, Xcode CLT (handled by official installer); runs `brew update` only | `n/a` | `n/a` | macOS: `uv`, `perl` (fallback), `bash`, `node`, `go`, `gh-cli`, `antigravity`, `antigravity-ide`, `vercel-cli`, `pandoc`, `typst`, `datadog-pup`, `pwsh`, `ripgrep` (`setup-user-cursor`), `setup-rust` (cleanup) | **Phase A, Step 1** (`setup-brew.sh/.ps1`) | **Phase A, Step 1** |
| 2 | **uv** (`uv`) | `supported` / `supported` / `supported` *(gap #14)* | **Hard**: `brew` | **Hard**: `winget` (`astral-sh.uv`) | **Gap**: `setup-uv.sh` fresh install is Homebrew-only (`#14`); upgrades existing `uv` via `uv self update` | **Hard**: `python` (`setup-python`). **Preferred**: `modal-cli` (`uv tool`). **Auto-prereq**: `datadog-pup` on Windows (`uv tool install cmake`). **Transitive**: `pywinpty`, `setup-user-hooks`, Python hooks | **Phase B, Step 2** (`setup-uv.sh/.ps1`) | **Phase B, Step 2** |
| 3 | **Python** (`python`) | `supported` / `supported` / `supported` | **Hard**: `uv` (unpinned latest stable via `setup-python` PR `#240`, `uv python install --default` / `uv python upgrade`); `~/.local/bin` before Homebrew/system in `PATH` | **Hard**: `uv`; `%USERPROFILE%\.local\bin` before Store/system Python in `PATH` | **Hard**: `uv`; `~/.local/bin` on `PATH` | **Hard**: `pywinpty` (Win), `setup-user-hooks` / `register-hooks.py` (>= 3.10 non-shim), all Python hooks (`dispatch.py`), `~/.aitools/bin/*.py` CLIs. **Fallback**: `modal-cli` (`pip`), `setup-user-antigravity.sh` (POSIX 3-state plugin & `skills.json` guard when `node` is absent) | **Phase B, Step 3** (`setup-python.sh/.ps1`) | **Phase B, Step 3** |
| 4 | **pywinpty** (`pywinpty`) *(managed library)* | `n/a` / `supported` / `n/a` | `n/a` (stdlib `pty`) | **Hard**: `python` (CPython >= 3.10) + `pip` + `scripts/requirements-pywinpty.txt` pin | `n/a` (stdlib `pty`) | Windows PTY test suites (`tests/menus/`, `tests/managed-files/`) | **Phase B, Step 3b** (`setup-pywinpty.sh/.ps1`) | **Phase B, Step 3b** |
| 5 | **Perl** (`perl`) | `supported` / `supported` / `supported` | **Preferred**: system `/usr/bin/perl` (>= 5.10). **Fallback**: `brew` (H3 fixed: checks `command -v perl` before requiring `brew`) | **Hard**: `winget` (`StrawberryPerl.StrawberryPerl`) | **Hard**: system `perl` (verify-only; advises `apt-get install perl`) | **Hard (POSIX)**: `aitools-lib.sh` (`error_reason`, `deploy_managed_file`, `backup_file`, `toml_config_merge`, `fanout_harness_skills`, `antigravity_rule_from_md`), `setup-user-config.sh` (`aitools-json.pl`), `setup-user-shell.sh`, `setup-bash.sh`, `setup-google-chrome.sh`, `deploy-harness.sh`, `setup-user-antigravity.sh`, `build-deploy.sh`. **Hard (All)**: `check-menu-parity.pl`, `check-ci-suites.pl`, `check-lib.ps1` (Strawberry Perl) | **Phase B, Step 4** (`setup-perl.sh/.ps1`) | **Phase B, Step 4** |
| 6 | **Bash** (`bash`) | `supported` / `supported` / `supported` | **Hard**: `brew` (`brew install bash` >= 5.0), `perl` (version parsing in `setup-bash.sh`) | **Hard**: Git for Windows (`Git.Git` via `winget`; `setup-bash.ps1` verifies known Git Bash paths only, never WSL) | **Hard**: system `bash` >= 5.0 (verify-only), `perl` (version parsing) | All `.sh` scripts (macOS/Linux), `build-deploy.sh` & `build-package.sh` (Git Bash on Windows), `shared/hooks/legacy/workflow-delegation-guard.sh`, Claude Code Windows shell | **Phase B, Step 5** (`setup-bash.sh/.ps1`) | **Phase B, Step 5** |
| 7 | **Node.js** (`node`) | `supported` / `supported` / `supported` | **Hard**: `brew` (`brew install node@22`) | **Hard**: `winget` (`OpenJS.NodeJS.LTS`) | **Manual**: `aitools-install.sh` emits ACTION (NodeSource/nvm; no automated Linux install) | **Hard**: `vercel-cli` (Win/Linux `npm`), `deploy-harness` (JSON `review_json_fields`), `setup-user-mcp`, `setup-cursor-ide-mcp`, `setup-user-settings`, `chrome-devtools-mcp` (`npx`), `build-deploy.sh`, `aitools` (`profile-check.js`, `mcp`, `--addmcp`). **Preferred**: `setup-user-antigravity.sh` (3-state plugin & `skills.json` guard; POSIX `python3` fallback when `node` is absent). **Cleanup**: `typst` (`npm uninstall`) | **Phase B, Step 6** (inline in `aitools-install.sh/.ps1`) | **Phase B, Step 6** |
| 8 | **Rust / Cargo** (`rust-cargo`) | `supported` / `supported` / `supported` | **Hard**: `curl`, Xcode CLT (C linker). **Cleanup**: `brew` (removes conflicting `brew` `rust`). **Optional prereq**: `cmake` (`brew`) | **Hard**: `winget` (`Rustlang.Rustup`, auto-installs `NASM.NASM`). **Build prereqs**: MSVC Build Tools (checked + ACTION), `CMake` (`uv tool install cmake`) | **Hard**: `curl`, system C linker (`gcc`/`cc`). **Optional prereq**: `nasm` (`x86_64`), `cmake` | **Hard**: `datadog-pup` (Windows primary; POSIX fallback when Homebrew unavailable/fails). **Cleanup**: `typst` (`cargo uninstall typst-cli`) | **Phase B, Step 7** (`setup-rust.sh/.ps1`) | **Phase B, Step 7** |
| 9 | **Go** (`go`) | `supported` / `supported` / `supported` *(gap #14)* | **Hard**: `brew` (`brew install go`), `pkgutil` (provenance detection) | **Hard**: `winget` (`GoLang.Go`). **Cleanup**: optional `choco uninstall golang` | Keeps existing `/usr/local/go` tarball; **Gap**: fresh Linux install requires `brew` (`#14`) | None currently (`datadog-pup` migrated from Go to Rust) | **Phase B, Step 8** (`setup-go.sh/.ps1`) | **Phase B, Step 8** |
| 10 | **GitHub CLI** (`gh-cli`) | `supported` / `supported` / `supported` | **Hard**: `brew` (`brew install gh`) | **Hard**: `winget` (`GitHub.cli`) | **Hard**: `apt-get`, `sudo`, `dpkg`, `wget` (auto-installed via `apt-get` if absent) | `aitools-install` `gh auth login`, `aitools user init` (dotprofile clone/create), `setup-user-config.ps1` (optional GitHub user lookup) | **Phase C, Steps 9–10** (`setup-gh-cli.sh/.ps1` + `gh auth`) | **Phase C, Steps 9–10** |
| 11 | **PowerShell 7** (`pwsh`) | `supported` / `supported` / `supported` *(unscripted)* | **Hard**: `brew` (`brew install powershell/tap/powershell`) — *not yet automated in `aitools-install.sh`* | **Hard**: `winget` (`Microsoft.PowerShell`) — *bootstrapped in `bootstrap.ps1` & `aitools-install.sh` Windows forwarder* | Not yet scripted (`install[linux]` empty in `/tool-registry`) | **Hard (Windows)**: `aitools-install.ps1`, `aitools.ps1`, `hh.ps1`, every `scripts/*.ps1`, Windows CI suites | Bootstrap only (no `setup-pwsh` step; open H9) | **Tier 0 (Win bootstrap)**; follow-up `setup-pwsh` for macOS/Linux |
| 12 | **Claude Code CLI** (`claude-code`) | `supported` / `supported` / `supported` | **Hard**: `curl`, `bash` (native `claude.ai/install.sh`); `git` (runtime) | **Hard**: PowerShell `irm \| iex` (`claude.ai/install.ps1`); `git` + Git Bash (harness runtime) | **Hard**: `curl`, `bash` (native `claude.ai/install.sh`); `git` (runtime) | `setup-user-mcp` (`claude mcp list`/`add`), `aitools-lib` `invoke_ai` (primary AI merge backend), `aitools` `show_cloud_mcp`, `setup-user-claude`/`settings`/`hooks` | **Phase D, Step 15** (inline in `aitools-install.sh/.ps1`) | **Phase D, Step 15** |
| 13 | **Antigravity CLI** (`antigravity-cli`) | `supported` / `supported` / `supported` | **Hard**: `curl`, `bash` (native `antigravity.google/cli/install.sh`); `~/.local/bin` on `PATH` | **Hard**: `Invoke-RestMethod` + `pwsh` (native `install.ps1`); `%LOCALAPPDATA%\agy\bin` on `PATH` | **Hard**: `curl`, `bash` (native `install.sh`, all Linux envs including `claude-code-web` & `cursor-cloud`) | `setup-user-mcp` (triggers Antigravity MCP reconcile when `agy` on `PATH` or `~/.gemini/config` exists), `setup-user-hooks` | **Phase D, Step 16** sub-step 1 (`setup-antigravity.sh/.ps1`) | **Phase D, Step 16** |
| 14 | **Antigravity (Agents UI)** (`antigravity`) | `supported` / `supported` / `evaluating` | **Preferred**: `brew` cask `antigravity` (skipped if `/Applications/Antigravity.app` already exists) | **Hard**: `winget` (`Google.Antigravity`, user scope) | Local desktop: manual tarball ACTION (`evaluating`); `claude-code-web` / `cursor-cloud` / headless: `n/a` | Creates `~/.gemini/config` on first launch, enabling `setup-user-antigravity`, `setup-user-mcp`, `setup-user-hooks` | **Phase D, Step 16** sub-step 2 (`setup-antigravity.sh/.ps1`) | **Phase D, Step 16** |
| 15 | **Antigravity IDE** (`antigravity-ide`) | `supported` / `supported` / `evaluating` | **Preferred**: `brew` cask `antigravity-ide` (skipped if `/Applications/Antigravity IDE.app` exists); `/usr/libexec/PlistBuddy` for version | **Hard**: `winget` (`Google.AntigravityIDE`, user scope) | Local desktop: manual tarball ACTION (`evaluating`); `claude-code-web` / `cursor-cloud` / headless: `n/a` | Standalone IDE; shares `~/.gemini/config` presence guard | **Phase D, Step 16** sub-step 3 (`setup-antigravity.sh/.ps1`) | **Phase D, Step 16** |
| 16 | **Grok Build / Cursor CLI** (`grok-build`) | `supported` / `supported` / `supported` | **Hard**: `brew` (for `ripgrep`), `curl`, `bash` *(note: `cursor.com/install` is pending GB-20 re-eval)*; `perl` (`toml_config_merge`) | **Hard**: `winget` (`BurntSushi.ripgrep.MSVC`), PowerShell `irm \| iex` *(pending GB-20)*, `Invoke-TomlConfigMerge` | **Gap**: `ripgrep` step requires `brew` (skips with ACTION on Linux); `curl`, `bash`, `perl` (`toml_config_merge`) | `setup-cursor-ide-mcp` (`agent mcp disable`), `aitools --addmcp` (`agent mcp enable`), `aitools-lib` `invoke_ai` (fallback AI merge backend) | **Phase E, Step 24.5** (embedded in `setup-user-cursor.sh/.ps1`; open H8) | **Phase E, Step 24.5** *(split tool install to Phase D under GB-20)* |
| 17 | **Vercel CLI** (`vercel-cli`) | `supported` / `supported` / `supported` | **Hard**: `brew` (`brew install vercel-cli`). **Cleanup**: `npm` (`npm uninstall -g vercel` on migration) | **Hard**: `node` / `npm` (`npm install -g vercel`) | **Hard**: `node` / `npm` (`npm install -g vercel`) | None (project CLI; requires manual `vercel login`) | **Phase D, Step 17** (`setup-vercelcli.sh/.ps1`) | **Phase D, Step 17** |
| 18 | **Pandoc** (`pandoc`) | `supported` / `supported` / `supported` | **Hard**: `brew` (`brew install pandoc`) | **Hard**: `winget` (`JohnMacFarlane.Pandoc`) | **Hard**: `apt-get`, `sudo` (`sudo apt-get install -y pandoc`) | **Runtime companion**: `typst` (used via `pandoc --pdf-engine=typst`) | **Phase D, Step 18** (`setup-pandoc.sh/.ps1`) | **Phase D, Step 18** |
| 19 | **Typst** (`typst`) | `supported` / `supported` / `supported` *(gap #14)* | **Hard**: `brew` (`brew install typst`). **Cleanup**: `cargo` (`typst-cli`), `npm` (`typst`) | **Hard**: `winget` (`Typst.Typst`). **Cleanup**: `cargo`, `npm` | **Gap**: `setup-typst.sh` is Homebrew-only (`#14`); fails on Linux without `brew` | None (PDF compiler companion to `pandoc`) | **Phase D, Step 19** (`setup-typst.sh/.ps1`) | **Phase D, Step 19** |
| 20 | **Modal CLI** (`modal-cli`) | `supported` / `supported` / `supported` | **Preferred**: `uv` (`uv tool install modal`). **Fallback**: `python` >= 3.10 + `pip` | **Preferred**: `uv`. **Fallback**: `python` >= 3.10 + `pip` | **Preferred**: `uv`. **Fallback**: `python` >= 3.10 + `pip` | None (cloud compute CLI; requires manual `modal setup`) | **Phase D, Step 20** (`setup-modal.sh/.ps1`) | **Phase D, Step 20** |
| 21 | **Datadog CLI (Pup)** (`datadog-pup`) | `supported` / `supported (source)` / `supported` | **Preferred**: `brew` (`datadog-labs/pack/pup`). **Fallback**: `rust-cargo` + `git` + Xcode CLT + `cmake` | **Hard**: `rust-cargo` (`cargo install --git`), `git`, MSVC Build Tools, `NASM` (from `setup-rust.ps1`), `CMake` (**auto-installed via `uv tool install cmake`**) | **Preferred**: `brew` if present. **Fallback**: `rust-cargo` + `git` + C compiler + `nasm` (`x86_64`) + `cmake` | None (Datadog CLI; requires manual `pup auth login`) | **Phase D, Step 21** (`setup-datadog.sh/.ps1`) | **Phase D, Step 21** |
| 22 | **Google Chrome** (`google-chrome`) | `null` (user) / `null` (user) / `approved` (`claude-code-web`) | `n/a (local)` | `n/a (local)` | `local`: `n/a (local)`. **`claude-code-web` only**: **Hard**: `curl`, `apt-get`, `nss-tools`, `perl` (`MIME::Base64`, `Digest::SHA`) | **Runtime**: `chrome-devtools-mcp` (configured by `setup-user-mcp` and `setup-cursor-ide-mcp`) | **Phase D, Step 22** (`setup-google-chrome.sh/.ps1`) | **Phase D, Step 22** |
| 23 | **NSS tools (`certutil`)** (`nss-tools`) | `n/a` / `n/a` / `approved` (`claude-code-web`) | `n/a` | `n/a` | **`claude-code-web` only**: **Hard**: `apt-get` (`libnss3-tools`, `libnss3`, `libnspr4`) | **Hard (`claude-code-web`)**: `google-chrome` (trusts `/root/.ccr/agent-proxy-ca.crt` in NSS store) | **Phase D, Step 22** (inside `setup-google-chrome.sh`) | **Phase D, Step 22** |

### 2.3 Managed MCP Servers (4 Servers)

| MCP Server | Transport | Dependencies (Runtime & Config) | Configured By | Notes |
|---|---|---|---|---|
| **Chrome DevTools MCP** (`chrome-devtools-mcp`) | `stdio` (`npx`) | **Hard**: `node` (`npx`), `google-chrome` (plus `nss-tools` in `claude-code-web`). **Config**: `claude` CLI (for Claude Code) or `~/.gemini/config` / `agy` (Antigravity) or `~/.cursor/` (Cursor) | `setup-user-mcp.sh/.ps1`, `setup-cursor-ide-mcp.sh/.ps1` | Uses `--isolated` everywhere; adds `--headless --chromeArg=--no-sandbox` in `claude-code-web` (D-CHR2) |
| **Vercel MCP** (`vercel-mcp`) | Remote HTTP | **Config**: `claude` CLI / `node` (JSON merge); **Runtime**: browser OAuth | `setup-user-mcp.sh/.ps1`, `setup-cursor-ide-mcp.sh/.ps1` | Disabled by default in Cursor (`agent mcp disable`) and Antigravity (`disabled: true` on create) |
| **Webflow MCP** (`webflow-mcp`) | Remote HTTP | **Config**: `claude` CLI / `node` (JSON merge); **Runtime**: browser OAuth | `setup-user-mcp.sh/.ps1`, `setup-cursor-ide-mcp.sh/.ps1` | Disabled by default in Cursor and Antigravity |
| **Datadog MCP** (`datadog-mcp`) | Remote HTTP / stdio | Active Datadog account (Preview); not yet registered by `setup-user-mcp` | Registry-only (manual) | Tracked in `/tool-registry` |

### 2.4 Harness Staging & User Configuration Scripts (14 Script Pairs)

14 script pairs total: 2 Phase C + 12 Phase E.

| Script Pair | Dependencies (Tools & Prior Steps) | Outputs / Artifacts Produced | Current Step (`install` / `aitools` sync) | Target Step |
|---|---|---|---|---|
| `scripts/setup-user-config.sh/.ps1` | **POSIX**: `perl` (`aitools-json.pl`, `aitools-profile.sh`); NO `node` (P-Q3). **Windows**: `pwsh`, optional `gh` | `~/.aitools/config.json` | **Phase C, Step 12** / called by `deploy-harness` | **Phase C, Step 12** |
| `scripts/setup-user-shell.sh/.ps1` | **POSIX**: `perl`, `bash -n`. **Windows**: `pwsh`. Needs `~/.local/bin` binaries from `aitools` CLI copy | `~/.bash_profile` / `$PROFILE` PATH block + `~/.bashrc`/`~/.zshrc` aliases | **Phase C, Step 14** / not in daily sync | **Phase C, Step 14** |
| `scripts/deploy-harness.sh/.ps1` | **All**: `git` (`git ls-files`), `node` (JSON `review_json_fields`), `config.json` (Step 12 or self-invoked). **POSIX**: `perl`. **Interactive merge**: `claude` or `agent` | `~/.aitools/{reference,registries,hooks,rules,skills,instructions/USER.md,bin}` + `.aitools-{rules,skills,hooks}-manifest`; backs up & removes retired `~/.aitools/antigravity/` | **Phase E, Step 23** / Sync #1 | **Phase E, Step 23** / Sync #1 |
| `scripts/setup-user-claude.sh/.ps1` | `deploy-harness` (`~/.aitools/{rules,skills}`), `config.json`, `git`, `perl` (POSIX), `claude`/`agent` (AI merge) | `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `~/.claude/skills/*` | **Phase E, Step 24.1** / Sync #2 | **Phase E, Step 24.1** / Sync #2 |
| `scripts/setup-user-opencode.sh/.ps1` | Presence-guarded via `opencode_is_installed` / `Test-OpencodeInstalled` (`${OPENCODE_CONFIG_DIR:-~/.config/opencode}` exists or `opencode` on `PATH`), `deploy-harness` (`~/.aitools/instructions/USER.md`), `node` with POSIX `python3` fallback (`opencode.json` merge). Runs before `setup-user-codex` and `setup-user-agents` | `~/.config/opencode/AGENTS.md` (copy of `USER.md`), `~/.config/opencode/opencode.json` `instructions` (`"~/.aitools/rules/*.md"`) | **Phase E, Step 24.2** / Sync #3 | **Phase E, Step 24.2** / Sync #3 |
| `scripts/setup-user-codex.sh/.ps1` | Presence-guarded via `codex_is_installed` / `Test-CodexInstalled` (`${CODEX_HOME:-~/.codex}` exists or `codex` installed), `deploy-harness` (`~/.aitools/{instructions/USER.md,rules}`), dotprofile `profile.json` (`codex.config`), `perl` (POSIX `toml_config_merge`) / `Invoke-TomlConfigMerge` (Win). Runs before `setup-user-agents` (PR `#298`) | `~/.codex/AGENTS.md` (`USER.md` + non-retired rules, `<= 65,536 B`), `~/.codex/config.toml` (`[hooks.state]` preserved) | **Phase E, Step 24.3** / Sync #4 | **Phase E, Step 24.3** / Sync #4 |
| `scripts/setup-user-agents.sh/.ps1` | Presence-guarded via `agents_skills_applicable` / `Test-AgentsSkillsApplicable` (`~/.gemini/config`, `~/.cursor`, `${GROK_HOME:-~/.grok}`, `${CODEX_HOME:-~/.codex}`, `${OPENCODE_CONFIG_DIR:-~/.config/opencode}`, `~/.agents`), `deploy-harness` (`~/.aitools/skills`), `perl` (POSIX) | `~/.agents/skills/*` only (universal skills hub; never creates `~/.agents/rules/` or `~/.agents/AGENTS.md`) | **Phase E, Step 24.4** / Sync #5 | **Phase E, Step 24.4** / Sync #5 |
| `scripts/setup-user-cursor.sh/.ps1` | `deploy-harness` (`~/.aitools/{instructions/USER.md,rules,skills}`), `config.json`, `brew`/`winget` (`ripgrep`), `curl`/`irm` (`agent`), `perl` (POSIX `toml_config_merge`) / `Invoke-TomlConfigMerge` (Win); presence-guarded on `~/.cursor` (steps 4–5) & `${GROK_HOME:-~/.grok}` (step 6) | `rg`, `agent` symlink, `~/.cursor/rules/{*.mdc,user-preferences.mdc}`, line-anchored zombie `~/.cursor/AGENTS.md` relay-section strip, `~/.cursor/skills/*` (`cursor-cloud` only; local uses `~/.agents/skills/`), `~/.grok/config.toml` (`[compat.cursor] = false` fleet defaults + `profile.json` `grok.config`) | **Phase E, Step 24.5** / Sync #6 *(unified, H5 fixed)* | **Phase E, Step 24.5** / Sync #6 |
| `scripts/setup-user-antigravity.sh/.ps1` | Presence-guarded on `~/.gemini/config` (never creates it; `config.json` read-only), `deploy-harness` (`~/.aitools/{instructions/USER.md,rules,skills}`), `node` with POSIX `python3` fallback (3-state plugin & `skills.json` guard), `perl` (POSIX) | Legacy `~/.gemini/config/plugins/aitools/` cleanup (backup in `~/.aitools/backups/`), `~/.gemini/config/AGENTS.md` (no YAML frontmatter, `< 24,000 B`), `~/.gemini/config/rules/*.md` (`trigger: always_on`, `< 24,000 B`/file, `60,000 B` advisory budget), `~/.gemini/config/skills.json` `"exclude"` (intersected with non-retired `~/.aitools/skills/`) | **Phase E, Step 24.6** / Sync #7 | **Phase E, Step 24.6** / Sync #7 |
| `scripts/setup-user-mcp.sh/.ps1` | **Hard**: `node` (JSON merge + `npx`), `claude` and/or Antigravity (`~/.gemini/config` or `agy`). **`claude-code-web`**: `google-chrome` + `nss-tools` | `~/.claude.json` MCPs, `~/.gemini/config/mcp_config.json` | **Phase E, Step 24.7** / Sync #8 | **Phase E, Step 24.7** / Sync #8 |
| `scripts/setup-cursor-ide-mcp.sh/.ps1` | **Hard**: `node` (JSON merge + `npx`). **Soft**: `agent` (from `setup-user-cursor` to run `agent mcp disable`). **`claude-code-web`**: `google-chrome` | `~/.cursor/mcp.json` | **Phase E, Step 24.8** / Sync #9 *(unified, H5 fixed)* | **Phase E, Step 24.8** / Sync #9 |
| `scripts/setup-user-skills.sh/.ps1` | Fallback-only no-op when `~/.aitools/skills` exists from `deploy-harness`; otherwise reads `shared/skills/` only (no dotprofile `claude/skills/` deploy) | Fallback `~/.claude/skills/`, plus `~/.cursor/skills/` strictly in `cursor-cloud` when `~/.cursor` exists; reverse discovery (skips `RETIRED_SKILL_NAMES`) | **Phase E, Step 24.9** / Sync #10 | **Phase E, Step 24.9** / Sync #10 |
| `scripts/setup-user-settings.sh/.ps1` | **Hard**: `node` (`sync_managed_json`), dotprofile `profile.json` | `~/.claude/settings.json` (all keys except `hooks`) | **Phase E, Step 24.10** / Sync #11 | **Phase E, Step 24.10** / Sync #11 |
| `scripts/setup-user-hooks.sh/.ps1` | **Hard fail-fast (`Q-HAK-4`)**: `deploy-harness` (`~/.aitools/hooks/`, `hooks-manifest.json`, `~/.aitools/bin/register-hooks.py`). **Hard**: non-shim `python` >= 3.10. **Optional**: `setup-user-settings` first | `~/.claude/settings.json` (`hooks`), `~/.gemini/config/hooks.json`, `~/.cursor/hooks.json`, `~/.config/opencode/plugins/aitools/` (when `~/.config/opencode` exists), `.deployed-harnesses.json` | **Phase E, Step 24.11** / Sync #12 | **Phase E, Step 24.11** / Sync #12 |

---

## 3. ASCII Graph #1 — Cross-Platform Dependency DAG

Every arrow `A --> B` means **`B` depends on `A`** (`A` must be available before
`B` runs). Platform tags: `[mac]` = macOS, `[win]` = Windows 11, `[lin]` =
Linux, `[ccw]` = `claude-code-web`, `[all]` = all platforms, `(fb)` = fallback,
`(opt)` = optional/cleanup.

```text
====================================================================================================
TIER 0: OS & BOOTSTRAP PREREQUISITES (scripts/bootstrap.sh & scripts/bootstrap.ps1 + Step 0)
====================================================================================================
  +-----------------+   +-------------------+   +------------------+   +-------------------------+
  | curl / irm      |   | git [all]         |   | winget [win]     |   | apt-get [lin/ccw]       |
  | [all]           |   | (+Git Bash [win]) |   | (App Installer)  |   | (+sudo on local Linux)  |
  +--------+--------+   +----+----+---------+   +---+--------------+   +------------+------------+
           | [mac]           |    | [win]           | [win]                         | [lin/ccw]
           v                 |    +--> bash [win]   +--> pwsh [win bootstrap]       |
====================================================================================|===============
TIER 1: MANAGED PACKAGE MANAGER (macOS only; n/a on Windows & Linux)                |
====================================================================================|===============
  +-------------------------------------------------------------------+             |
  | brew (Homebrew) [mac]  -- Step 1: check/install + `brew update`   |             |
  +---------------------------------+---------------------------------+             |
                                    | [mac] (formulae & casks)                      |
     +------------+------------+----+------+-----------+-----------+                |
     |            |            |           |           |           |                |
=====v============v============v===========v===========v===========v================|===============
TIER 2: CORE RUNTIMES & LANGUAGE TOOLCHAINS (must precede apps & harness deploy)    |
====================================================================================|===============
  +------------+  +---------+  +--------+  +-----------+  +-------+  +-----------+  |
  | uv         |  | perl    |  | bash   |  | node /    |  | go    |  | rust-cargo|  |
  | [mac] brew |  | >= 5.10 |->| >= 5.0 |  | npm / npx |  | [mac] |  | [posix]   |  |
  | [win] wgt  |  | [mac]sys|  | [mac]  |  | [mac]brew |  |  brew |  |  curl     |  |
  | [lin] #14  |  |  /brew  |  |  brew  |  | [win] wgt |  | [win] |  | [win] wgt |  |
  +-----+------+  | [win]wgt|  | [win]  |  | [lin] man |  |  wgt  |  |  +MSVC/   |  |
        |         | [lin]sys|  | Git.Git|  +-----+-----+  +-------+  |   NASM    |  |
        | (HARD)  +----+----+  +--------+        |                   +-----+-----+  |
        v              | [posix]                 |                         |        |
  +------------+       |                         |                         |        |
  | python     |       |                         |                         |        |
  | (latest,uv)|       |                         |                         |        |
  +-----+------+       |                         |                         |        |
        | [win] (HARD) |                         |                         |        |
        v              |                         |                         |        |
  +------------+       |                         |                         |        |
  | pywinpty   |       |                         |                         |        |
  | [win only] |       |                         |                         |        |
  +------------+       |                         |                         |        |
                       |                         |                         |        |
=======================|=========================|=========================|========|===============
TIER 3: CLI TOOLS, AI APPS & BROWSER RUNTIME     |                         |        |
=======================|=========================|=========================|========|===============
  +---------------+    |  +------------------+   |   +-----------------+   |   +----+------------+
  | gh-cli        |    |  | claude-code      |   |   | vercel-cli      |   |   | pandoc          |
  | [mac] brew    |    |  | [posix] curl+sh  |   |   | [mac] brew      |   |   | [mac] brew      |
  | [win] winget  |    |  | [win] irm+GitBash|   +-->| [win/lin] npm   |   |   | [win] winget    |
  | [lin] apt+wgt |    |  +------------------+   |   | (node dep)      |   |   | [lin] apt-get   |
  +-------+-------+    |  +------------------+   |   +-----------------+   |   +--------+--------+
          |            |  | antigravity      |   |                         |            | (rt)
          v            |  | - agy: curl/irm  |   |   +-----------------+   |            v
       gh auth         |  | - UI/IDE:        |   |   | datadog-pup     |   |   +-----------------+
                       |  |   [mac] brew cask|   |   | [mac] brew (fb: |   |   | typst           |
  +---------------+    |  |   [win] winget   |   |   |       cargo)    |<--+   | [mac] brew      |
  | modal-cli     |    |  +--------+---------+   |   | [win] cargo+git |       | [win] winget    |
  | [all] uv(pref)|    |           |             |   |       +uv(cmake)|       | [lin] #14       |
  |   py+pip (fb) |    |           |             |   | [lin] cargo     |       +-----------------+
  +---------------+    |           |             |   +-----------------+
                       |           |             |
  +--------------------+---+       |             |   +-------------------------------------------+
  | google-chrome          |       |             |   | grok-build / Cursor CLI (`agent`)         |
  | + nss-tools (certutil) |       |             |   | + ripgrep ([mac] brew / [win] winget)     |
  | [ccw] apt+curl+perl    |       |             |   | (currently embedded in setup-user-cursor) |
  +------------+-----------+       |             |   +---------------------+---------------------+
               | [ccw]             |             |                         |
===============|===================|=============|=========================|========================
TIER 4: HARNESS STAGING & USER CONFIGURATION DEPLOYMENT                    |
===============|===================|=============|=========================|========================
               |                   |             |                         |
               |    [posix] perl   |    [all] git + node + claude/agent (AI merge)
               |         |         |             |                         |
               |         v         |             v                         |
               |  +--------------------+   +--------------------+          |
               |  | setup-user-config  |-->| deploy-harness     |          |
               |  | (config.json)      |   | (~/.aitools/* +    |          |
               |  +--------------------+   |  USER.md)          |          |
               |                           +---------+----------+          |
               |                                     | (HARD: precedes all fan-outs & hooks)
               |  +-----------+-----------+----------+--------+------------+----------+
               |  |           |           |                   |            |          |
               |  v           v           v                   v            v          v
               | +--------+ +--------+ +-----------+   +-------------+ +--------+ +-------------+
               | | user-  | | user-  | | user-     |   | user-       | | user-  | | user-       |
               | | claude | | agents | | cursor    |   | antigravity | | mcp    | | settings    |
               | +--------+ | (hub)  | | (mdc,toml)|   | (AGY-Direct;| |<--node,| | <-- node    |
               |            +--------+ +-----+-----+   |  node/py3)  | | claude,| +------+------+
               |                             |         +-------------+ | agy,   |        |
               |                             | (agent mcp disable)     | chrome |        v
               |                             v                         +--------+ +-------------+
               |                      +---------------+   +---------+             | user-hooks  |
               +--------------------->|cursor-ide-mcp |   | user-   |             | (Q-HAK-4 +  |
                                      | <-- node      |   | skills  |             |  py >= 3.10)|
                                      +---------------+   |(fallback|             +-------------+
                                                          |  no-op) |
                                                          +---------+
```

---

## 4. ASCII Graph #2 — Execution Order Flow (Historical vs Implemented)

### 4.1 Historical Pre-Remediation Order (Prior to Issue `#236`)

Retained for historical context (`v1.0` audit). Annotations `[H1]`–`[H7]` below
were remediated in `v1.1` (Issue `#236`); `[H8]` and `[H9]` remain open
follow-ups.

```text
HISTORICAL PRE-REMEDIATION ORDER (scripts/aitools-install.sh & .ps1 prior to Issue #236)
======================================================================================

  [Step 0]  OS prerequisites
            - macOS: brew shellenv ONLY (no brew install/update [H1]; no ~/.local/bin PATH [H6])
            - Windows: LongPathsEnabled check + git core.longpaths
     |
     v
  [Step 1]  setup-gh-cli                  <-- runs BEFORE brew is verified/updated [H1]
  [Step 2]  gh auth login
  [Step 3]  repos directory
  [Step 4]  Google Drive detection
  [Step 5]  setup-user-config             <-- POSIX calls perl BEFORE Step 19 [H3]
  [Step 6]  Install aitools & hh -> ~/.local/bin
  [Step 7]  setup-user-shell              <-- POSIX calls perl BEFORE Step 19 [H3]
  [Step 8]  Node.js (inline brew/winget)  <-- macOS uses brew before brew step [H1]; no setup-node [H9]
  [Step 8b] deploy-harness                <-- runs BEFORE claude (Step 9) AI merge & 14 steps
     |                                        before its Step 21 consumers [H4]
     v
  [Step 9]  Claude Code CLI (inline)      <-- apps start BEFORE uv & python [H2]
  [Step 9b] setup-antigravity (CLI, UI, IDE)
  [Step 10] setup-vercelcli
  [Step 11] setup-pandoc
  [Step 12] setup-rust (cargo, MSVC, NASM) <-- POSIX child PATH does not reach Step 18 [H6]
  [Step 13] setup-typst
     |
     v
  [Step 14] setup-uv                      <-- TOO LATE: buried after apps & deploy-harness [H2]
  [Step 15] setup-python (via uv)         <-- TOO LATE: ~/.local/bin may not be on session PATH [H6]
  [Step 15b] setup-pywinpty (Windows only; macOS/Linux n/a)
  [Step 16] setup-modal (via uv / pip)
  [Step 17] setup-go
  [Step 18] setup-datadog (brew / cargo + uv cmake on Windows)
  [Step 19] setup-perl                    <-- TOO LATE: Steps 5, 7, 8b already invoked perl [H3]
  [Step 20] setup-bash (brew 5.x / Git Bash verify)
  [Step 20b] setup-google-chrome (+ nss-tools in claude-code-web)
     |
     v
  [Step 21] Deploy configurations (8 scripts):
            1. setup-user-claude
            2. setup-user-cursor          <-- embeds ripgrep + agent install [H8];
            3. setup-user-antigravity         reversed vs `aitools` daily sync [H5]
            4. setup-user-mcp
            5. setup-user-skills
            6. setup-cursor-ide-mcp
            7. setup-user-settings
            8. setup-user-hooks           <-- requires deploy-harness (Q-HAK-4) + python >= 3.10
     |
     v
  [Step 22] sync-relay-to-cursor-agents.py <-- Windows checks python3/py, misses bare python [H7]
```

### 4.2 Authoritative Execution Order (Implemented in Issue `#236`)

Honors the commander's target sequence (`brew -> uv -> python -> ... -> apps ->
deploy configs`) with zero backward dependency edges and strict `.sh` / `.ps1`
parity (enforced by `tests/install-order/test-install-order.{sh,ps1}`):

```text
IMPLEMENTED EXECUTION ORDER (macOS/Linux .sh  <==>  Windows 11 .ps1 parity)
==================================================================================================

  PHASE A: SYSTEM & PACKAGE MANAGER FOUNDATION
  +----------------------------------------------------------------------------------------------+
  | Step 0  | OS & Session PATH Prerequisites                                                    |
  |         |  macOS/Linux: brew shellenv (macOS) + prepend ~/.local/bin + append ~/.cargo/bin   |
  |         |  Windows 11 : LongPathsEnabled check + git core.longpaths + Refresh-Path           |
  +----------------------------------------------------------------------------------------------+
       |
       v
  +----------------------------------------------------------------------------------------------+
  | Step 1  | Homebrew (`brew`)  [NEW -- commander decision 2026-12-12]                          |
  |         |  macOS      : install/verify brew + `brew update` ONLY (refresh formulae/casks)    |
  |         |  Windows/Lin: OK `n/a (windows)` / `n/a (linux)`                                   |
  +----------------------------------------------------------------------------------------------+
       |
       v
  PHASE B: CORE RUNTIMES & LANGUAGE TOOLCHAINS  (brew -> uv -> python -> core runtimes)
  +----------------------------------------------------------------------------------------------+
  | Step 2  | uv            (`setup-uv`)       | macOS: brew | Win: winget | Lin: native (#14)   |
  |   |                                                                                          |
  |   v     | (HARD dep: uv -> python)                                                           |
  | Step 3  | Python (latest) (`setup-python`) | All: unpinned `uv python install --default` /   |
  |         |                                  | `uv python upgrade` (PR #240)                   |
  |   |                                                                                          |
  |   v     | (HARD dep: python -> pywinpty on Windows)                                          |
  | Step 3b | pywinpty      (`setup-pywinpty`) | Win: pinned wheel via pip | macOS/Lin: n/a      |
  |   |                                                                                          |
  | Step 4  | Perl (>=5.10) (`setup-perl`)     | macOS: sys/brew | Win: Strawberry | Lin: sys    |
  |   |     | (HARD dep: perl -> bash version check, config, shell, chrome, deploy-harness)      |
  | Step 5  | Bash (>=5.0)  (`setup-bash`)     | macOS: brew 5.x | Win: Git Bash | Lin: sys      |
  | Step 6  | Node.js LTS   (node / npm / npx) | macOS: brew node@22 | Win: winget | Lin: LTS    |
  | Step 7  | Rust / Cargo  (`setup-rust`)     | POSIX: rustup | Win: winget + MSVC/NASM         |
  | Step 8  | Go            (`setup-go`)       | macOS: brew | Win: winget | Lin: tarball (#14)  |
  +----------------------------------------------------------------------------------------------+
       |
       v
  PHASE C: GITHUB IDENTITY, MACHINE CONFIG & SHELL INTEGRATION
  +----------------------------------------------------------------------------------------------+
  | Step 9  | GitHub CLI    (`setup-gh-cli`)   | macOS: brew | Win: winget | Lin: cli.github apt |
  | Step 10 | GitHub Auth   (`gh auth login`)  | Interactive TTY; skipped with --skip-gh-auth    |
  | Step 11 | Repos Dir & Google Drive Detect  | macOS CloudStorage | Win Get-PSDrive | Lin n/a  |
  | Step 12 | Machine Config(`setup-user-config`) -> ~/.aitools/config.json (perl POSIX / pwsh)  |
  | Step 13 | Install CLIs  (`aitools`, `hh`)  -> ~/.local/bin/ (bash + .ps1 on Windows)         |
  | Step 14 | Shell Setup   (`setup-user-shell`) -> login profile PATH block + shell aliases     |
  +----------------------------------------------------------------------------------------------+
       |
       v
  PHASE D: AI HARNESSES, DEVELOPER CLIS & BROWSER RUNTIME  (apps)
  +----------------------------------------------------------------------------------------------+
  | Step 15 | Claude Code   (`claude`)         | POSIX: install.sh | Win: install.ps1            |
  | Step 16 | Antigravity   (`setup-antigravity`) | agy native + UI/IDE (brew cask / winget)     |
  | Step 16b| Codex CLI     (`setup-codex`)    | install method: /tool-registry (`codex`)        |
  | Step 16c| OpenCode CLI  (`setup-opencode`) | install method: /tool-registry (`opencode`)     |
  | Step 17 | Vercel CLI    (`setup-vercelcli`)| macOS: brew | Win & Lin: `npm install -g`       |
  | Step 18 | Pandoc        (`setup-pandoc`)   | macOS: brew | Win: winget | Lin: apt-get        |
  | Step 19 | Typst         (`setup-typst`)    | macOS: brew | Win: winget | Lin: native (#14)   |
  | Step 20 | Modal CLI     (`setup-modal`)    | All: `uv tool install modal` (pip fallback)     |
  | Step 21 | Datadog CLI   (`setup-datadog`)  | macOS: brew | Win: cargo+uv(cmake) | Lin: cargo |
  | Step 22 | Chrome + NSS  (`setup-google-chrome`) | claude-code-web only (apt); others n/a     |
  +----------------------------------------------------------------------------------------------+
       |
       v
  PHASE E: HARNESS STAGING & USER CONFIGURATION DEPLOYMENT  (identical in `aitools` daily sync!)
  +----------------------------------------------------------------------------------------------+
  | Step 23 | deploy-harness (--skip-config)   | Stages ~/.aitools/{reference,registries,hooks,  |
  |         |                                  | rules,skills,instructions/USER.md,bin}; cleans  |
  |         |                                  | retired antigravity/; abort stops run           |
  +----------------------------------------------------------------------------------------------+
       | (HARD dep: deploy-harness MUST precede all Step 24 scripts; Q-HAK-4 fail-fast on hooks)
       v
  +----------------------------------------------------------------------------------------------+
  | Step 24 | User Config Fan-Out & Registration (UNIFIED order across install & daily sync):    |
  |         |   24.1  setup-user-claude        (~/.claude/CLAUDE.md, rules/, skills/)            |
  |         |   24.2  setup-user-opencode      (~/.config/opencode/ AGENTS.md + opencode.json)   |
  |         |   24.3  setup-user-codex         (~/.codex/ AGENTS.md + config.toml; guarded)      |
  |         |   24.4  setup-user-agents        (~/.agents/skills/ universal hub; guarded)        |
  |         |   24.5  setup-user-cursor        (rg, agent, rules+prefs, cloud skills, toml)      |
  |         |   24.6  setup-user-antigravity   (AGY-Direct: AGENTS.md, rules/, skills.json)      |
  |         |   24.7  setup-user-mcp           (Claude Code + Antigravity MCPs; node + chrome)   |
  |         |   24.8  setup-cursor-ide-mcp     (~/.cursor/mcp.json + `agent mcp disable`)        |
  |         |   24.9  setup-user-skills        (fallback-only no-op when ~/.aitools/skills ok)   |
  |         |   24.10 setup-user-settings      (~/.claude/settings.json non-hook keys; node)     |
  |         |   24.11 setup-user-hooks         (register-hooks.py -> CC/AGY/Cursor/OpenCode)     |
  +----------------------------------------------------------------------------------------------+
```

### 4.3 Daily Sync (`aitools` / `aitools.ps1` `deploy_configs`) Alignment

Daily `aitools` sync does not reinstall CLI tools; it runs Phase E only.
`deploy_configs` in `scripts/aitools` and `Deploy-Configs` in
`scripts/aitools.ps1` are unified with Steps 23–24, eliminating the historical
order drift where `setup-cursor-ide-mcp` ran before `setup-user-cursor`:

```text
  deploy-harness
    --> setup-user-claude
    --> setup-user-opencode      (~/.config/opencode/; presence-guarded)
    --> setup-user-codex         (~/.codex/; presence-guarded; before agents, PR #298)
    --> setup-user-agents        (universal ~/.agents/skills/ hub; presence-guarded)
    --> setup-user-cursor        (moved BEFORE setup-cursor-ide-mcp so `agent` exists)
    --> setup-user-antigravity   (Option AGY-Direct: AGENTS.md, rules/, skills.json; guarded)
    --> setup-user-mcp           (+ show_cloud_mcp)
    --> setup-cursor-ide-mcp
    --> setup-user-skills
    --> setup-user-settings
    --> setup-user-hooks         (Q-HAK-4 fail-fast requires deploy-harness + python >= 3.10)
```

---

## 5. Verified Findings & Ordering Hazards

Every finding below was verified directly against live source scripts during the
`v1.0` audit (2026-12-12); H1–H7 were remediated in `v1.1` (Issue `#236`):

| ID | Severity | Finding / Hazard | Affected Platforms | Evidence in Code | Recommended Remediation |
|---|---|---|---|---|---|
| **H1** | High (**Remediated** `#236`) | **Homebrew is unmanaged and never updated before brew-dependent installs.** Step 0 of `scripts/aitools-install.sh` only runs `brew shellenv`. Twelve downstream steps call `brew install`/`brew upgrade` against potentially stale formulae/cask indices, and fresh macOS runs without `bootstrap.sh` fail at Step 1 (`setup-gh-cli.sh`). | macOS | `scripts/aitools-install.sh` (Step 0, Step 1, Step 8); `scripts/setup-gh-cli.sh`, `setup-vercelcli.sh`, `setup-pandoc.sh`, `setup-typst.sh`, `setup-uv.sh`, `setup-go.sh`, `setup-datadog.sh`, `setup-bash.sh`, `setup-antigravity.sh`, `setup-user-cursor.sh` | **Done (PR `#235` + `#236`)**: Adopted `setup-brew.sh/.ps1` (macOS-only, `brew update` only) and placed it at **Phase A, Step 1** immediately after Step 0. |
| **H2** | High (**Remediated** `#236`) | **`uv` and `python` run too late (Steps 14–15), after `deploy-harness` and 5+ applications.** Python 3.10+ is core harness infrastructure (hook dispatcher, `register-hooks.py`, `ait-harvest.py`, `harness-db.py`, `sync-relay-to-cursor-agents.py`), and `uv` manages Python, `modal`, and Windows `cmake` for `datadog-pup`. | All | `scripts/aitools-install.sh`, `scripts/aitools-install.ps1` (Steps 14–15 vs Steps 8b–13) | **Done (`#236`)**: Moved `uv` -> `python` (-> `pywinpty`) to **Phase B (Steps 2–3b)** immediately after `brew`. |
| **H3** | High (**Remediated** `#236`) | **`perl` runs at Step 19, after Steps 5, 7, and 8b already depend on `perl`, and macOS `setup-perl.sh` rejects missing `brew` before checking system `/usr/bin/perl`.** `aitools-lib.sh`, `setup-user-config.sh` (`aitools-json.pl`), `setup-user-shell.sh`, and `deploy-harness.sh` all execute `perl` before Step 19. On macOS, `setup-perl.sh` exits 1 if `brew` is absent even when `/usr/bin/perl` satisfies >= 5.10 (contradicting the `/tool-registry` preferred method `system`). | macOS, Linux, Windows | `scripts/aitools-install.sh` (Steps 5, 7, 8b, 19); `scripts/setup-perl.sh` (`macos` case); `scripts/setup-user-config.sh` | **Done (`#236`)**: Moved `perl` into **Phase B (Step 4)** before `bash`, `setup-user-config`, `setup-user-shell`, and `deploy-harness`; fixed `setup-perl.sh` macOS branch to check `command -v perl` before requiring `brew`. |
| **H4** | Medium (**Remediated** `#236`) | **`deploy-harness` runs at Step 8b, before AI merge backends (`claude`, `agent`) are installed and 14 steps before its Step 21 consumers.** Zero tool setup scripts (Steps 9–20b) read `~/.aitools/`, whereas `deploy_managed_file` interactive `[m]erge & adopt` calls `invoke_ai` (`claude` -> `agent`). | All | `scripts/aitools-install.sh/.ps1` (Step 8b vs Steps 9, 21); `scripts/aitools-lib.sh` (`invoke_ai`) | **Done (`#236`)**: Moved `deploy-harness` to **Phase E (Step 23)** immediately before user config deployment (Step 24), preserving `--skip-config` and `exit 2` abort semantics. |
| **H5** | Medium (**Remediated** `#236`) | **Deploy list order drift between `aitools-install` Step 21 and `aitools` `deploy_configs`.** In `scripts/aitools` and `scripts/aitools.ps1`, `setup-cursor-ide-mcp` runs *before* `setup-user-cursor`, even though `setup-cursor-ide-mcp` invokes `agent mcp disable` and `setup-user-cursor` installs/links `agent`. `aitools-install` already puts `setup-user-cursor` first. | All | `scripts/aitools` (`deploy_configs`), `scripts/aitools.ps1` (`Deploy-Configs`) vs `scripts/aitools-install.sh/.ps1` (Step 21) | **Done (`#236`)**: Unified `deploy_configs` / `Deploy-Configs` and installer Step 24 to identical Phase E order (`setup-user-cursor` before `setup-cursor-ide-mcp`). |
| **H6** | High (**Remediated** `#236`) | **In-session `PATH` gaps on fresh POSIX runs (`~/.local/bin` and `~/.cargo/bin`).** `setup-user-shell.sh` updates `~/.bash_profile` for future shells only. `aitools-install.sh` Step 0 runs `brew shellenv` (putting Homebrew on `PATH`), but does NOT prepend `$HOME/.local/bin` (so `setup-python.sh` can falsely report `shadowed` or `python3 not on PATH`, and `setup-user-hooks.sh` can pick up macOS CLT Python 3.9 or Homebrew Python) and does NOT add `$HOME/.cargo/bin` (so `setup-datadog.sh`'s `cargo` fallback cannot see `cargo` installed in `setup-rust.sh`'s child shell). | macOS, Linux | `scripts/aitools-install.sh` (Step 0); `scripts/setup-python.sh`; `scripts/setup-rust.sh`; `scripts/setup-datadog.sh`; `scripts/setup-user-hooks.sh` | **Done (`#236`)**: Added `_ensure_session_path` in `scripts/aitools-install.sh` (called in Step 0 and after Steps 1, 2, 3, and 7) to prepend `$HOME/.local/bin` ahead of Homebrew and ensure `$HOME/.cargo/bin` is on live `PATH`. |
| **H7** | Medium (**Remediated** `#236`) | **Step 22 (`sync-relay-to-cursor-agents.py`) Python lookup misses bare `python` on Windows and checks dead `py -3` on POSIX.** `aitools-install.ps1` and `aitools.ps1` check `python3` then `py -3`, omitting bare `python` (which `setup-python.ps1` validates); `aitools-install.sh` checks `python3` then `py -3` instead of `python`. | Windows, macOS, Linux | `scripts/aitools-install.ps1` (Step 22), `scripts/aitools.ps1` (`Sync-RelayToCursorAgents`), `scripts/aitools-install.sh` (Step 22) | **Done (`#236`)**: Switched Step 25 (`aitools-install.{sh,ps1}`) and daily sync (`scripts/aitools`, `scripts/aitools.ps1`) to `harness_python` / `Get-HarnessPython` (with `py -3` fallback on Windows only). |
| **H8** | Medium (**Open**) | **`setup-user-cursor` conflates tool installation (`ripgrep` + `agent`) with user config fan-out (`rules`, `skills`, `config.toml`).** `ripgrep` is not registered as a managed tool in `/tool-registry`, skips on Linux without Homebrew, and `setup-user-cursor` still runs the legacy `cursor.com/install` command marked `preferred: false` in `/tool-registry` (undoes Grok Build switch). | All | `scripts/setup-user-cursor.sh`, `scripts/setup-user-cursor.ps1`; `/tool-registry` (`grok-build`) | Track separating Grok Build / Cursor CLI installation into its own Phase D tool setup script (and resolving the `ripgrep` requirement) under GB-20. |
| **H9** | Medium (**Open**) | **Missing standalone setup scripts (`pwsh`, `node`, `claude-code`) and Linux install gaps (`#14`).** `pwsh` has no `setup-pwsh` step (unautomated on macOS/Linux); `node` and `claude-code` are inline in `aitools-install.sh/.ps1` (absent from standalone MDM `build-deploy.sh` outputs); `setup-uv.sh`, `setup-typst.sh`, `setup-go.sh` (fresh), and `setup-user-cursor.sh` (`ripgrep`) assume Homebrew on Linux, and `node` emits a manual ACTION on Linux. | macOS, Linux, MDM | `scripts/aitools-install.sh/.ps1` (Steps 6, 15); `scripts/setup-uv.sh`, `scripts/setup-typst.sh`, `scripts/setup-go.sh`, `scripts/build-deploy.sh` | Track Linux native methods under `nobul-tech/aitools#14`; evaluate extracting `setup-node`, `setup-claude-code`, and `setup-pwsh` as follow-up work. |

---

## 6. Cross-References

- **Managed tool metadata, install commands, versions, and provenance**:
  `/tool-registry` skill
- **Tool evaluation criteria and lifecycle gates**: `/tool-eval` skill,
  `.claude/rules/tool-lifecycle.md`, `/tool-adopt` skill
- **Authoritative platform and environment list**:
  `reference/cross-platform-detail.md` ("Supported platforms and environments")
- **Big-picture architecture and repo map**: `reference/aitools.md`
- **Deployment paths and MDM run order (`deploy-harness` before
  `setup-user-*`)**: `.claude/rules/deploy-paths.md`
- **Multi-harness hook two-stage deployment (`Q-HAK-4`)**: `.claude/rules/hook-lifecycle.md`
- **Per-harness operational references**: `reference/tool-ops-claude-code.md`,
  `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`,
  `reference/tool-ops-google-chrome.md`
- **Build prerequisites and failure diagnostics**:
  `.claude/rules/script-standards.md` ("Build prerequisite validation"),
  `reference/script-standards-detail.md`
