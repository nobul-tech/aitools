# Tool Evaluation: OpenAI Codex CLI (Multi-Platform)

## Intent

### Purpose

Record the formal `/tool-eval` research, cryptographic provenance verification,
empirical six-row Already-Installed Upgrade and Version-Transition Matrix, local
`nobul-mac` verification snapshot, per-platform health flags, yellow-flag
disclosures, and Phase 2 trial commands for adopting OpenAI Codex CLI (`codex`)
across macOS, Windows 11, and Linux.

### Scope

Multi-platform install-method evaluation, upgrade semantics, authentication
checks, desktop-app coexistence analysis, and Phase 2 trial/uninstall commands
for standalone Codex CLI (`openai/codex`). Registry data storage lives in
`/tool-registry` (`evaluating` entry recorded for Phase 1-2); setup scripts and
Phase 3-5 integration are excluded pending Commander approval at the Phase 2
Hard Stop.

### Audience

The Commander (`nobul-jose`) deciding Phase 2 approval, parent mission
`Me7bd-012-eval-codex-opencode-markdownlint` integrating Under Evaluation
metadata, and any Wave 4 `/tool-adopt` delegate implementing future setup
scripts after Phase 2 approval.

- **Version:** v1.0 (2026-12-29)
- **Mission:** `Me3a1-001-eval-codex` (delegated by
  `Me7bd-012-eval-codex-opencode-markdownlint`)
- **Lifecycle Phase:** Phase 1-2 (`evaluating` on all platforms — strict
  Phase 2 Hard Stop per `shared/rules/tool-lifecycle.md`)

## 1. Executive Summary and Scope Decision

OpenAI Codex CLI (`openai/codex`, Apache-2.0, latest stable `0.180.0` released
`2026-12-23`) is OpenAI's terminal-based local coding agent written in Rust.
After real-browser verification of upstream documentation and installer code on
`2026-12-29`, plus isolated-`HOME` empirical upgrade testing on `nobul-mac`,
this evaluation recommends OpenAI's **official standalone installer** as the
preferred install method on every supported platform:

- **macOS and Linux (`native`)**:
  `curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh`
- **Windows 11 (`native-powershell`)**:
  `$env:CODEX_NON_INTERACTIVE='1'; irm https://chatgpt.com/codex/install.ps1 | iex`
- **Already-installed upgrade (all platforms)**: `codex update` (which wraps the
  same standalone installer with `CODEX_NON_INTERACTIVE=1`) or re-running the
  standalone installer directly.

The standalone channel achieves 100% same-upstream-distribution parity across
macOS, Windows 11, Ubuntu 22.04/24.04, `claude-code-web`, and `cursor-cloud`
(`reference/cross-platform-detail.md`), matches the native architecture already
used for `claude-code` and `antigravity-cli`, requires no Node.js runtime or
administrative elevation, bundles `ripgrep` (`rg`) and OS sandbox helpers, and
atomically updates versioned releases with automatic pruning of older copies.

### Scope Decision: Standalone CLI vs. Desktop App

Evaluate `codex` strictly as **standalone Codex CLI** (`tools.codex`). OpenAI
discontinued the standalone Codex macOS app (`Codex.app`; Homebrew cask
`codex-app` deprecated `2026-07-12` with replacement `chatgpt`) and consolidated
the desktop coding experience into the ChatGPT desktop app
(`/Applications/ChatGPT.app`, documented at `https://learn.chatgpt.com/docs/app`).

Both desktop bundles embed internal alpha copies of the `codex` binary off
`PATH` and share `~/.codex/` config and authentication state. Standalone Codex
CLI installs under `~/.codex/packages/standalone/` and links
`~/.local/bin/codex` (`%LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe` on
Windows) without touching `/Applications/ChatGPT.app`, `/Applications/Codex.app`,
or `~/.codex/packages/app-server-daemon/`. Future Phase 4 setup scripts must
never remove desktop apps when cleaning non-preferred CLI channels.

### Falsification of Prior `nobul-mac` Assumption

The parent mission brief assumed `codex` (`0.180`) was already installed on
`nobul-mac`. Read-only host inspection **falsified** that assumption for `PATH`:
`which -a codex` exits `1`, and no standalone, Homebrew, npm, or pkgutil CLI
install exists. Instead, `nobul-mac` has three non-`PATH` alpha binaries from
desktop apps:

1. `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex` reports
   `codex-cli 0.180.0-alpha.5.1` (explaining the `0.180` expectation).
2. `~/.codex/packages/app-server-daemon/current/bin/codex` reports
   `codex-cli 0.178.0-alpha.5` (desktop background daemon).
3. `/Applications/Codex.app/Contents/Resources/codex` reports
   `codex-cli 0.131.0-alpha.9` (discontinued legacy desktop app).

### Phase 2 Hard Stop Boundary

Per `shared/rules/tool-lifecycle.md` ("Phase 2 gate" and "Under Evaluation
guard"), this evaluation stops at Phase 2. No setup script, installer step,
shell alias, `build-deploy.sh` block, or `CLAUDE.md` Managed CLI Tools entry is
authored until the Commander runs the Phase 2 trial and approves adoption.

## 2. Sources Consulted

Every upstream web page was read live on `2026-12-29` in a real Chrome browser
via `chrome-devtools-mcp` (`pageId: 32`) per `shared/rules/web-sources.md`. Zero
`search_web` summaries were used for source-of-truth facts. The prior
`viewsesh/docs/engineering/tool-evaluations/codex.md` (`2026-12-15`, `0.177.4`)
served only as a lead and was re-verified against live upstream sources.

| Source | Access Method | Verified Findings (`2026-12-29`) |
| --- | --- | --- |
| `https://github.com/openai/codex` | Chrome (`pageId: 32`) + GitHub API | Official `openai` org, Apache-2.0, `140,584` stars, `22,271` forks, active (`2026-12-28`). |
| `https://learn.chatgpt.com/docs/codex/cli` (redirect from `developers.openai.com/codex/cli`) | Chrome (`pageId: 32`, clicked all 4 tabs) | Verbatim install and update commands for `macOS/Linux`, `Windows`, `npm`, and `Homebrew`. |
| `https://github.com/openai/codex/blob/main/docs/install.md` | Chrome (`pageId: 32`) | System requirements, DotSlash, source build instructions, `$CODEX_HOME/log/tui/` logs. |
| `https://learn.chatgpt.com/docs/developer-commands?surface=cli` | Chrome (`pageId: 32`) | CLI reference: `codex update`, `codex login status`, `codex doctor`, `codex exec`, `codex sandbox`, `codex mcp`. |
| `https://learn.chatgpt.com/docs/auth?surface=cli` | Chrome (`pageId: 32`) | ChatGPT OAuth, `--device-auth`, `--with-api-key`, `--with-access-token`, `cli_auth_credentials_store`, `CODEX_CA_CERTIFICATE`. |
| `https://learn.chatgpt.com/docs/enterprise/windows-deployment` | Chrome (`pageId: 32`) | Official Windows deployment: standalone PowerShell + npm, `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin`, MXC/legacy sandbox, keep runtime bundle intact. |
| `https://learn.chatgpt.com/docs/linux/linux-app` | Chrome (`pageId: 32`) | Confirms Linux `.deb`/`.rpm`/Arch script installs ChatGPT desktop app preview only, not standalone Codex CLI. |
| `https://learn.chatgpt.com/docs/app` | Chrome (`pageId: 32`) | Confirms ChatGPT desktop app consolidates the Codex desktop experience. |
| `https://learn.chatgpt.com/docs/agent-approvals-security` | Chrome (`pageId: 32`) | OS sandbox policies, retired `untrusted` approval mode, `workspace-write`, `network_proxy`, web search modes. |
| `https://github.com/openai/codex/releases/tag/rust-v0.180.0` | Chrome (`pageId: 32`) + GitHub API | Latest stable `0.180.0` (`2026-12-23T01:47:07Z`), 194 release assets, `codex-package_SHA256SUMS`. |
| `https://chatgpt.com/codex/install.sh` and `install.ps1` | `curl -fsSL` redirect trace + full script read | 302 to `releases.openai.com/codex/install.{sh,ps1}`; SHA-256 matches `rust-v0.180.0` assets bit-for-bit; `.ps1` Authenticode-signed. |
| `https://formulae.brew.sh/cask/codex` and `Homebrew/homebrew-cask` `Casks/c/codex.rb` | Chrome (`pageId: 32`) + read-only `brew info --json=v2` | `0.180.0`, `BrewTestBot` autobump (`2026-12-23T04:48:17Z`), `518,680` 30d / `2,092,820` 365d installs, 4 SHA-256 matches; `codex-app` deprecated. |
| `npm view @openai/codex` + `api.npmjs.org` | Read-only registry/API query | `0.180.0` (`2026-12-23T01:52:57Z`), `29,583,511` downloads (`2026-12-22..2026-12-28`), SLSA v1 provenance, Node `>=16`. |
| `microsoft/winget-pkgs` `manifests/o/OpenAI/Codex/0.180.0/` | GitHub API | `OpenAI.Codex` `0.180.0` (`oai-fork-bot` via `komac v2.16.0`), portable zip, SHA-256 verified, omits `codex-code-mode-host.exe`. |
| GitHub Security Advisories API (`openai/codex` and `@openai/codex`) | GitHub API | Two historical patched advisories (`GHSA-w5fx-fh39-j5rw`, `GHSA-xrxf-jgv3-qmrm`); zero active advisories on `0.180.0`. |

## 3. Method Catalog, Ranked Evaluation, and Recommendation

### Candidate Install Methods

| Method | Platforms | Upstream Artifact | Official Docs Tab? | Auto-Update / Self-Update | Verdict |
| --- | --- | --- | --- | --- | --- |
| **Standalone installer (`install.sh` / `install.ps1`)** | macOS, Windows 11, Linux (`claude-code-web`, `cursor-cloud`) | `codex-package-<target>.tar.gz` via `releases.openai.com` (GitHub fallback) | **Yes (default primary tab)** | Yes (`codex update` + idempotent installer re-run) | **Preferred (all 3 platforms)** |
| **Homebrew cask `codex`** | macOS (and Linuxbrew) | `codex-package-<arch>-<os>.tar.gz` via GitHub Releases | Yes (alternative tab) | No (`auto_updates` unset; `brew upgrade --cask codex`) | Non-preferred alternative |
| **npm `@openai/codex`** | macOS, Windows 11, Linux | Platform optional-dependency native tarballs via npmjs.org | Yes (alternative tab) | No (`npm install -g @openai/codex@latest`) | Non-preferred alternative |
| **WinGet `OpenAI.Codex`** | Windows 11 | `codex-<arch>-pc-windows-msvc.exe.zip` via GitHub Releases | **No** (omitted from CLI and Windows deployment docs) | No (`winget upgrade --exact --id OpenAI.Codex`) | Non-preferred (incomplete bundle + elevation dep) |
| **Linux `.deb`/`.rpm`/Arch script** | Ubuntu 24.04/26.04 Desktop | ChatGPT desktop app preview package | Desktop app page only | Desktop app only | Not applicable (not standalone CLI) |
| **DotSlash (`codex` launcher)** | macOS, Linux, Windows | GitHub Release DotSlash descriptor | `docs/install.md` advanced | DotSlash cache | Non-preferred (requires `dotslash` runtime) |
| **Rust source build (`cargo`)** | macOS, Windows, Linux | Source tree (`codex-rs/`) | `docs/install.md` contributor | Manual rebuild | Rejected (fails #4 and #8) |

### Ranked Evaluation Against `shared/rules/tool-evaluation.md` (#1-#8)

1. **Official endorsement**: The standalone installer is the primary default tab
   on `learn.chatgpt.com/docs/codex/cli` for both `macOS/Linux` and `Windows`,
   and the primary method on `learn.chatgpt.com/docs/enterprise/windows-deployment`.
   Homebrew and npm are secondary endorsed tabs. WinGet (`OpenAI.Codex`) is not
   listed on official Codex CLI docs.
2. **Verified provenance and security**: Standalone installers download directly
   from OpenAI (`releases.openai.com/codex` with GitHub Releases fallback),
   perform double SHA-256 verification against release metadata and
   `codex-package_SHA256SUMS`, ship Apple Developer ID-signed (`2DC432GLL2`)
   hardened-runtime macOS binaries and Microsoft Authenticode-signed
   `install.ps1`, and provide `.sigstore` bundles for Linux packages.
3. **Latest stable version**: Standalone receives `0.180.0` immediately on
   release (`2026-12-23T01:47:07Z`). Homebrew lags by ~3 hours via `BrewTestBot`
   (`04:48:17Z`), and WinGet historically skipped releases (`0.175.0`, `0.178.0`).
4. **Cross-platform delivery — don't rebuild what exists**: Pre-built static
   Rust packages cover `aarch64`/`x86_64` on macOS, Windows MSVC, and Linux musl
   with bundled `rg`, voice runtime, Linux `bwrap`, and Windows sandbox helpers
   (`codex-command-runner.exe`, `codex-windows-sandbox-setup.exe`).
5. **Same upstream distribution across platforms**: Standalone delivers the
   exact same `codex-package-<target>.tar.gz` layout across macOS, Windows 11,
   Linux, `claude-code-web`, and `cursor-cloud` (matching `claude-code` and
   `antigravity-cli` in `/tool-registry`). Homebrew cannot cover Windows or
   `aitools` Linux (no Linuxbrew), and WinGet omits `codex-code-mode-host.exe`
   while `enterprise/windows-deployment` explicitly warns to keep standalone
   runtime files together.
6. **Automation and deployment**: With `CODEX_NON_INTERACTIVE=1`, both
   `install.sh` and `install.ps1` run unattended with zero `sudo` or
   Administrator privileges, serialize concurrent runs with `install.lock`,
   atomically switch `current`, prune older releases automatically, and provide
   a built-in `codex update` command. By contrast, WinGet pulls
   `Microsoft.VCRedist.2015+` (machine-scope elevation), Homebrew cask omits
   `codex-code-mode-host` symlinks, and npm adds a Node.js dependency plus
   macOS global-prefix `PATH` fragility.
7. **Maintenance health**: Backed by the official `openai` organization under
   Apache-2.0 with `140,584` GitHub stars, `22,271` forks, `29,583,511` weekly
   npm downloads, `518,680` 30-day (`2,092,820` 365-day) Homebrew cask installs,
   commits pushed `2026-12-28`, and a Bugcrowd Vulnerability Disclosure Program.
8. **Build time**: Zero compilation. Fresh macOS standalone install completed in
   `5.25s`, upgrades in `4.50s`-`5.94s`, and already-latest checks in
   `0.52s`-`0.69s`.

## 4. Provenance, Cryptographic Verification, and Advisories

### Cryptographic Checksums and Code Signing (`rust-v0.180.0`)

| Artifact | Size (Bytes) | Verified SHA-256 Digest | Verification Source |
| --- | --- | --- | --- |
| `install.sh` (`chatgpt.com/codex/install.sh` -> `releases.openai.com/codex/install.sh`) | `45,052` | `a1b306ce2341477eb7d1394055936020e2e1e2889ef02381b2265b57b37b991d` | Exact match with GitHub Release `rust-v0.180.0` digest |
| `install.ps1` (`chatgpt.com/codex/install.ps1` -> `releases.openai.com/codex/install.ps1`) | `71,048` | `1a0fedbf69ff4dc63d8e34d688afc8b7de67c3003ed9ea9783495fc8c08835bd` | Exact match with GitHub Release `rust-v0.180.0`; Authenticode-signed by `OpenAI OpCo, LLC` (`Microsoft ID Verified CS AOC CA 04`, timestamp `2026-12-23T00:44:22Z`) |
| `codex-package-aarch64-apple-darwin.tar.gz` | `177,929,905` | `5f97f7d00c22de7823bfd2da5561a0f76c444749b7b0917fd6ffaa33831934b1` | Matches `codex-package_SHA256SUMS`, GitHub Release, and Homebrew `codex.rb` (`arm`) |
| `codex-package-x86_64-apple-darwin.tar.gz` | `192,443,768` | `e3f772f590c2faf3bfee44c96b3c24f6491cc5b142356a32a567110afede27de` | Matches `codex-package_SHA256SUMS`, GitHub Release, and Homebrew `codex.rb` (`intel`) |
| `codex-package-x86_64-pc-windows-msvc.tar.gz` | `209,374,184` | `d2a45511115ca306fe7827d55e202af3ac25a200962a6ac4cdbb35a621dcfa8b` | Matches `codex-package_SHA256SUMS` and GitHub Release |
| `codex-package-aarch64-pc-windows-msvc.tar.gz` | `193,367,123` | `9cffd269f31e71f7910ce3f1517a272a931cd9a57fedc087a6e31dbae67130bd` | Matches `codex-package_SHA256SUMS` and GitHub Release |
| `codex-package-x86_64-unknown-linux-musl.tar.gz` | `199,672,769` | `2cb8bcc392ab7d5a18e767bbd7350fbd88d499ada25d6ba7baaf33dc10b70cb2` | Matches `codex-package_SHA256SUMS`, GitHub Release (`.sigstore` available), and Homebrew `codex.rb` (`x86_64_linux`) |
| `codex-package-aarch64-unknown-linux-musl.tar.gz` | `201,463,014` | `bb96fb69894e0047233cb116a231cb14048c48245dd3a78cc4133925e5c580d8` | Matches `codex-package_SHA256SUMS`, GitHub Release (`.sigstore` available), and Homebrew `codex.rb` (`arm64_linux`) |
| Extracted macOS arm64 `bin/codex` (`0.180.0`) | `Mach-O arm64` | `80203a1d83c9e8ec14ae4089f33adc3cd0d9df1007498cb129f14b2fe811316c` | `codesign --verify --strict` valid: `Developer ID Application: OpenAI OpCo, LLC (2DC432GLL2)`, hardened runtime, local `codesign` timestamp `2026-12-22 17:22:22` |

The npm wrapper `@openai/codex@0.180.0` carries SLSA v1 provenance
(`https://slsa.dev/provenance/v1`) and is maintained by `openai-publisher` plus
OpenAI engineering accounts (`Node >=16`, 6 native optional packages). The
WinGet manifest `OpenAI.Codex` `0.180.0` (`oai-fork-bot`, `komac v2.16.0`)
matches GitHub Release SHA-256 digests (`D2255D6A...` x64, `23A44A66...` arm64)
for the portable zip assets.

### Homebrew Verification Checklist (`codex` Cask)

Although Homebrew is not selected as preferred, `Casks/c/codex.rb` was audited
read-only per `/tool-eval`:

| Check | Verified Evidence (`2026-12-29`) |
| --- | --- |
| **Maintainer** | Homebrew team (`BrewTestBot` autobump `42201c7c`, `2026-12-23T04:48:17Z`, ~3 hours after upstream tag), not OpenAI directly. |
| **Source URL** | `https://github.com/openai/codex/releases/download/rust-v#{version}/codex-package-#{arch}-#{os}.tar.gz` (official upstream). |
| **Checksum** | All 4 `sha256` entries (`arm`, `intel`, `arm64_linux`, `x86_64_linux`) match `codex-package_SHA256SUMS` and GitHub Release `rust-v0.180.0` bit-for-bit. |
| **Build process** | Pre-built archive extraction; links `bin/codex` and generates `bash`/`zsh`/`fish` completions; does **not** link `bin/codex-code-mode-host`; `auto_updates` unset. |
| **Tap** | `homebrew/cask` (official Homebrew CI). Companion cask `codex-app` is deprecated (`2026-07-12`, `:discontinued`, replacement `chatgpt`). |
| **Analytics** | `formulae.brew.sh/cask/codex`: `518,680` installs (30d), `1,348,895` (90d), `2,092,820` (365d). |

### Security Advisories and Hard-Block Assessment

- **Hard blocks on `0.180.0`**: **None.** Publisher is verified (`openai`),
  repository is active (`2026-12-28`), license is Apache-2.0, and zero active
  security advisories affect `0.180.0`.
- **Historical patched advisories** (enforced via `minVersion: "0.39.0"` and
  `blocked: ["<=0.38.0"]` in `/tool-registry`):
  - `GHSA-w5fx-fh39-j5rw` / `CVE-2025-59532` (High, CVSS 4.0 `8.6`, published
    `2025-09-19`): sandbox bypass via model-generated `cwd` outside session
    root; affects `>= 0.2.0, <= 0.38.0`; patched in `0.39.0`.
  - `GHSA-xrxf-jgv3-qmrm` / `CVE-2025-61260` (Critical, CVSS 3.1 `9.8`,
    published `2026-04-14`): command execution via untrusted repository `.env`
    and `.codex/config.toml` MCP configs; affects `<= 0.23.0`.

### Yellow Flag Disclosures

I would recommend OpenAI Codex CLI (`0.180.0`, standalone installer) for Phase 2
trial, with these yellow flags to review before proceeding:

- **Broad local execution permissions and plaintext auth default**: As an
  agentic coding CLI, `codex` reads/writes files and executes commands. Running
  with `--dangerously-bypass-approvals-and-sandbox` (`--yolo`) disables OS
  sandboxing entirely. Default credential storage writes plaintext
  `~/.codex/auth.json` unless `cli_auth_credentials_store = "keyring"` or
  `"auto"` is set in `~/.codex/config.toml`.
- **Authentication and billing split**: ChatGPT OAuth (`codex login`) draws on
  ChatGPT subscription allowances and workspace RBAC; API key auth
  (`OPENAI_API_KEY`) bills OpenAI Platform separately with distinct data
  controls and without ChatGPT-workspace features.
- **Desktop app alpha CLI coexistence on `nobul-mac`**:
  `/Applications/ChatGPT.app` bundles `0.180.0-alpha.5.1`,
  `~/.codex/packages/app-server-daemon` holds `0.178.0-alpha.5`, and
  discontinued `/Applications/Codex.app` bundles `0.131.0-alpha.9`. None are on
  `PATH`, and standalone CLI coexists cleanly, but users should verify
  `which codex` resolves to `~/.local/bin/codex`.
- **macOS tested in isolated `HOME` only**: Per the Phase 2 Hard Stop and
  no-real-HOME rule, `0.180.0` was empirically verified in an isolated temp
  `HOME` on `nobul-mac`; real-`HOME` installation waits for Phase 2 trial.
- **Windows 11 and Linux runtime paths `# UNVERIFIED`**: `install.ps1` and
  `install.sh` were audited statically and verified against release checksums,
  but live Windows 11 (`%LOCALAPPDATA%\Programs\OpenAI\Codex\bin\codex.exe`,
  NTFS junctions, MXC/legacy sandbox) and Linux (Ubuntu 22.04/24.04,
  `claude-code-web` custom CA `CODEX_CA_CERTIFICATE`, headless `--device-auth`,
  `bwrap` inside containers) remain `# UNVERIFIED`.
- **Unattended automation and legacy Windows directory gotchas**: Both
  installers require `CODEX_NON_INTERACTIVE=1` to suppress interactive
  `"Start Codex now? [y/N]"` and conflict-removal prompts. On Windows,
  `install.ps1` (`Move-OldStandaloneBinIfApproved`) throws an error under
  `CODEX_NON_INTERACTIVE=1` if a pre-junction flat directory already exists at
  `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin`.
- **Rapid release cadence and historical CVEs**: Multiple daily alphas and
  weekly stables require keeping `aitools install` upgrades automatic so
  security fixes land promptly.

## 5. Already-Installed Upgrade and Version-Transition Matrix

Verified empirically on `2026-12-29` on `nobul-mac` (`Darwin arm64`, macOS
`27.0.1`) inside a canonicalized isolated directory
(`/private/tmp/ait-eval-codex-eu4cwbw2`) with isolated `HOME`, `CODEX_HOME`,
`XDG_CONFIG_HOME`, `ZDOTDIR`, and `PATH`. Before/after checksums and mtime
snapshots confirmed `real_home_untouched: true` (real `~/.local/bin/codex`,
`~/.codex/packages/standalone`, and `~/.zprofile` untouched). No
`# Upgrade-Policy:` exception applies: Codex CLI upgrades cleanly to latest
stable on every rerun.

| # | Scenario | Command(s) Verified | Observed Behavior and Pass Criteria |
| --- | --- | --- | --- |
| **1** | **Fresh install** | `curl -fsSL https://chatgpt.com/codex/install.sh \| CODEX_NON_INTERACTIVE=1 sh` (with `~/.local/bin` on `PATH` and separate Case 1b without `~/.local/bin` on `PATH`) | **PASS.** Exit `0` (`5.25s`). Extracted `0.180.0-aarch64-apple-darwin` to `$CODEX_HOME/packages/standalone/releases/`, linked `current`, `~/.local/bin/codex`, and `~/.local/bin/codex-code-mode-host`. `which -a codex` resolved to `~/.local/bin/codex`; `codex --version` returned `codex-cli 0.180.0`. Left `.zprofile` untouched when `~/.local/bin` was on `PATH`; appended fenced `# >>> Codex installer >>>` block in Case 1b (`2.08s`) when absent. |
| **2** | **Already installed (outdated patch)** | Seeded `0.177.3` (`install.sh --release 0.177.3`, verified `codex-cli 0.177.3`), then ran `install.sh --release 0.177.4` with `CODEX_NON_INTERACTIVE=1` | **PASS.** Exit `0` (`5.94s`). Printed `==> Updating Codex CLI from 0.177.3 to 0.177.4`, atomically updated `current` symlink to `0.177.4-aarch64-apple-darwin`, and `codex --version` advanced to `codex-cli 0.177.4`. Proves upgrades are not silent no-ops. |
| **3** | **Already installed (older minor / major)** | **Path A**: From `0.177.4`, re-ran `install.sh` (`latest`, `CODEX_NON_INTERACTIVE=1`). **Path B**: Seeded `0.179.0`, then ran `codex update`. | **PASS (both paths).** Path A: exit `0` (`4.77s`, `Updating Codex CLI from 0.177.4 to 0.180.0`), restored `auto-update-version` to `0.180.0-aarch64-apple-darwin`, and **auto-pruned** `0.177.3` (keeping `0.177.4` + `0.180.0`). Path B: `codex update` exited `0` (`4.50s`), executed `sh -c 's=$(curl -fsSL https://chatgpt.com/codex/install.sh) && CODEX_NON_INTERACTIVE=1 eval "$s"'`, updated `0.179.0 -> 0.180.0`, and verified `codex --version` = `codex-cli 0.180.0`. |
| **4** | **Already installed (already latest)** | Re-ran `install.sh` (`CODEX_NON_INTERACTIVE=1`) on `0.180.0`, then ran `codex update` on `0.180.0` | **PASS.** Clean fast-path idempotency: `install.sh` exited `0` in `0.52s` (`release_dir_is_complete` skipped archive download, printed `Codex CLI 0.180.0 installed successfully.`). `codex update` exited `0` in `0.69s` (also skipped download, printed `Update ran successfully!`). |
| **5** | **Already installed (non-preferred channel)** | Seeded fake npm shim (`#!/usr/bin/env node` printing `codex-cli 0.176.0`) ahead of `~/.local/bin` on `PATH`; ran `install.sh` with `CODEX_NON_INTERACTIVE=1` | **PASS (proves required setup-script cleanup).** `install.sh` exited `0` (`4.05s`), installed `0.180.0` to `~/.local/bin/codex`, detected `Detected existing npm-managed Codex`, warned `Leaving the existing npm-managed Codex installed`, and prepended `~/.local/bin` in `.zprofile`, while current-shell `which -a codex` still listed fake npm first until cleaned. After verifying `~/.local/bin/codex --version` and removing the fake shim, `which -a codex` resolved cleanly to `~/.local/bin/codex` (`0.180.0`). Phase 4 scripts MUST run install-first cleanup (`brew uninstall --cask codex`, `npm uninstall -g @openai/codex`, `bun remove -g @openai/codex`, `winget uninstall --exact --id OpenAI.Codex`) AFTER verifying standalone `--version`, never touching `ChatGPT.app`/`Codex.app`. |
| **6** | **Minimum dependency / manager version** | Audited `install.sh` (1,514 lines) and `install.ps1` (1,596 lines) prerequisite checks | **PASS.** `minManagerVersion: null` (self-contained standalone installer; no Homebrew, WinGet, npm, or Node.js required). Unix needs standard POSIX `sh`, `curl` or `wget`, `tar`, `mktemp`, `sha256sum`/`shasum`/`openssl`, `awk`, `sed`, `fold` (all built-in on macOS 12+ and Ubuntu 22.04/24.04; bundles `rg` and Linux `bwrap`). Windows needs 64-bit Windows 10 1803+ / Windows 11, built-in `tar.exe`, PowerShell 5.1+ / `pwsh` 7+, and Win32 NTFS junctions (no Admin or Developer Mode required; bundles `rg.exe` + sandbox helpers). Pre-junction legacy flat `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin` dirs fail under `CODEX_NON_INTERACTIVE=1` and require manual move/removal. |

## 6. Authentication, Post-Install Check, and Cloud Environments

### Post-Install Auth Check (`codex login status`)

**Critical stderr gotcha**: Empirically verified on `2026-12-29`,
`codex login status` writes its human-readable status message to **stderr** and
leaves **stdout empty**:

- **Authenticated** (verified on `nobul-mac` against existing
  `~/.codex/auth.json`): exit code `0`, stdout `""`, stderr
  `Logged in using ChatGPT`.
- **Unauthenticated** (verified in isolated `HOME` with `0.180.0`): exit code
  `1`, stdout `""`, stderr `Not logged in`.

Future setup scripts must check the exit code of `codex login status` (and
capture stderr if logging details) rather than parsing stdout.

### Supported Auth Methods and Storage

| Mode | Command | Notes |
| --- | --- | --- |
| ChatGPT OAuth (interactive) | `codex login` | Browser OAuth flow; uses ChatGPT subscription plan and workspace RBAC. |
| Device code (headless beta) | `codex login --device-auth` | Headless/SSH/container ChatGPT login without local browser redirect. |
| OpenAI API key (stdin) | `printenv OPENAI_API_KEY \| codex login --with-api-key` | Bills OpenAI Platform API separately; PowerShell uses `$env:OPENAI_API_KEY \| codex login --with-api-key`. |
| Access token (stdin) | `printenv CODEX_ACCESS_TOKEN \| codex login --with-access-token` | Short-lived bearer token login for automated environments; PowerShell uses `$env:CODEX_ACCESS_TOKEN \| codex login --with-access-token`. |
| Sign out | `codex logout` | Clears stored credentials. |

Default token storage is `~/.codex/auth.json` (`%USERPROFILE%\.codex\auth.json`
on Windows, overridden by `CODEX_HOME`). Users can configure
`cli_auth_credentials_store = "file" | "keyring" | "auto" | "ephemeral"` in
`~/.codex/config.toml` to move tokens into the OS keyring.

### Hosted Environments (`claude-code-web` and `cursor-cloud`)

Per `reference/cross-platform-detail.md`, `claude-code-web` and `cursor-cloud`
run headless Ubuntu containers. The Linux standalone installer uses static musl
archives (`codex-package-<arch>-unknown-linux-musl.tar.gz`) requiring zero
`sudo`. Three container behaviors remain `# UNVERIFIED` until a live cloud
container trial runs:

1. Custom TLS proxy CAs (such as `claude-code-web`) require exporting
   `CODEX_CA_CERTIFICATE` or `SSL_CERT_FILE` so Codex trusts the egress proxy.
2. Headless authentication requires `codex login --device-auth` or API key login
   via stdin rather than local browser OAuth.
3. Linux sandboxing bundles `bwrap` (`bubblewrap`), which can require fallback
   or external container sandboxing when user namespaces are restricted.

## 7. Per-Platform Health Flags Assessment

Applied against `/tool-eval` health flag criteria (90-day yellow-flag review due
`2027-03-29`):

| Platform | Flag | Reasons |
| --- | --- | --- |
| **macOS** | **Yellow** | `0.180.0` empirically verified in isolated temp `HOME` on `nobul-mac` (`2026-12-29`), but real-`HOME` install waits for Phase 2 Commander trial (`evaluating`); broad coding-agent permissions and plaintext `auth.json` default; desktop app alpha binaries coexist off `PATH`. |
| **Windows 11** | **Yellow** | `lastVerifiedVersion: null` (`# UNVERIFIED` on live Windows 11); `install.ps1` Authenticode signature and release SHA-256 verified statically, but live NTFS junction upgrade, MXC/legacy sandbox, and `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin` `PATH` behavior remain untested; legacy flat-dir error under `CODEX_NON_INTERACTIVE=1`. |
| **Linux** | **Yellow** | `lastVerifiedVersion: null` (`# UNVERIFIED` on live Ubuntu 22.04/24.04, `claude-code-web`, and `cursor-cloud`); `bwrap` container behavior, `CODEX_CA_CERTIFICATE` proxy handling, and headless `--device-auth` remain untested. |

## 8. Local `nobul-mac` Verification Snapshot

Read-only inventory captured on `2026-12-29` (`Darwin arm64`, macOS `27.0.1`
build `26A434`, Homebrew `7.0.21`, Node `v26.15.0`, npm `11.21.3`):

| Probe | Observed Result |
| --- | --- |
| `which -a codex` and `zsh -lc "which -a codex"` | Exit `1` / `codex not found` (standalone CLI absent from `PATH`). |
| `~/.local/bin/codex`, `~/.codex/packages/standalone` | Absent (`exists: false`). |
| `brew list --cask codex`, `npm ls -g @openai/codex`, `pkgutil --pkgs=.*codex.*` | All absent (exit `1` / empty). |
| `/Applications/ChatGPT.app` (`26.1218.102019`, `com.openai.codex`) | Installed, Apple notarized (`OpenAI OpCo, LLC (2DC432GLL2)`). Bundled `Contents/Resources/codex-cli/bin/codex` -> `codex-cli 0.180.0-alpha.5.1`; `codex login status` -> exit `0`, stderr `Logged in using ChatGPT`. |
| `~/.codex/packages/app-server-daemon/current/bin/codex` | Present (`Dec 14`), reports `codex-cli 0.178.0-alpha.5`. |
| `/Applications/Codex.app` (`26.513.20950`, discontinued legacy app) | Installed, Apple notarized (`May 14, 2026`). Bundled `Contents/Resources/codex` -> `codex-cli 0.131.0-alpha.9` (SHA-256 `6b155e45...`). |
| `~/.codex/` directory | Present with `auth.json`, `config.toml`, `AGENTS.md`, `skills/`, `plugins/`, `sessions/`, `worktrees/`, `packages/app-server-daemon/`. |
| Isolated matrix sandbox (`/private/tmp/ait-eval-codex-eu4cwbw2`) | Completed all 6 matrix scenarios with `real_home_untouched: true` and removed temp directory afterward. |

## 9. Phase 2 Trial Commands, Verification, and Uninstall

**Phase 2 Hard Stop**: Do not create setup scripts or edit `aitools-install`
until the Commander runs the trial below and gives an explicit approve/reject
verdict (`shared/rules/tool-lifecycle.md`).

### Step 1: Install Standalone Codex CLI

macOS / Linux (`bash`):

```bash
curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh
```

Windows 11 (`powershell` — `# UNVERIFIED` on live Windows 11):

```powershell
$env:CODEX_NON_INTERACTIVE = '1'
irm https://chatgpt.com/codex/install.ps1 | iex
```

### Step 2: Verify Version, Auth, CLI Pipeline, and Diagnostics

Open a fresh shell (or verify `~/.local/bin` /
`%LOCALAPPDATA%\Programs\OpenAI\Codex\bin` is on `PATH`), then run:

macOS / Linux (`bash`):

```bash
which -a codex
codex --version
codex login status
codex exec --ephemeral --json --help
codex exec --sandbox invalid --help
codex doctor --summary --no-color
```

Windows 11 (`powershell` — `# UNVERIFIED` on live Windows 11):

```powershell
Get-Command codex -All | Select-Object -ExpandProperty Source
codex --version
codex login status
codex exec --ephemeral --json --help
codex exec --sandbox invalid --help
codex doctor --summary --no-color
```

Expected baseline results:

- `codex --version` exits `0` and prints `codex-cli 0.180.0` (or newer stable).
- `codex login status` exits `0` with stderr `Logged in using ChatGPT` (if
  signed in; otherwise exit `1` with stderr `Not logged in`, then run
  `codex login`).
- `codex exec --ephemeral --json --help` exits `0` and prints non-interactive
  options; `codex exec --sandbox invalid --help` exits `2` proving strict flag
  validation.
- `codex doctor --summary --no-color` reports `runtime standalone`,
  `install consistent`, and `updates update configuration is locally consistent`.
- Optional authenticated smoke test (requires active login):
  `codex exec --ephemeral --sandbox read-only "Reply with the single word OK"`

### Step 3: Verify Already-Installed Upgrade Idempotency

macOS / Linux (`bash`):

```bash
codex update
curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh
```

Windows 11 (`powershell` — `# UNVERIFIED` on live Windows 11):

```powershell
codex update
$env:CODEX_NON_INTERACTIVE = '1'
irm https://chatgpt.com/codex/install.ps1 | iex
```

Both commands should exit `0` quickly without redownloading when already on the
latest stable release.

### Step 4: Clean Uninstall (If Rejected in Phase 2)

Removes only the standalone CLI package and launcher symlinks/junctions while
preserving `~/.codex/auth.json`, `~/.codex/config.toml`, and any installed
ChatGPT desktop app:

macOS / Linux (`bash`):

```bash
rm -f "$HOME/.local/bin/codex" "$HOME/.local/bin/codex-code-mode-host"
rm -rf "$HOME/.codex/packages/standalone"
```

Windows 11 (`powershell` — `# UNVERIFIED` on live Windows 11):

```powershell
Remove-Item -LiteralPath "$env:LOCALAPPDATA\Programs\OpenAI\Codex\bin" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$env:USERPROFILE\.codex\packages\standalone" -Recurse -Force -ErrorAction SilentlyContinue
```

If the installer added a `# >>> Codex installer >>>` block to `~/.zprofile` (or
prepended `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin` to the Windows User
`Path`), remove that `PATH` entry as well.
