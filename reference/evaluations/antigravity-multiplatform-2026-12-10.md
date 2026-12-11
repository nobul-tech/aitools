# Tool Evaluation: Google Antigravity (CLI, Agents UI / App 2.0, and IDE)

**Version:** v1.1 (2026-12-10)
**Mission:** `1d6c-12-eval-antigravity` (delegated by session agent `1d6c`, conversation `83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c`)
**Lifecycle Phase:** Phase 2 Trial Waived & Approved by Commander (2026-12-10) — Adopted via `/tool-adopt` (`@shared/rules/tool-lifecycle.md`)
**Intent:** **Purpose**: Record official-doc discovery, install-method comparison, cryptographic provenance verification, local macOS audit, health-flag assessment, and approved `aitools` onboarding design for adopting Google Antigravity CLI (`agy`), Antigravity App (Agents UI / 2.0), and Antigravity IDE across all supported platforms and environments. **Scope**: Complete `/tool-eval` provenance and adoption record. **Audience**: Commander Jose, session agent `1d6c`, maintainers of `scripts/setup-antigravity.*`, and future `/tool-eval` reviews.

---

## 1. Executive Summary & Approved Adoption Architecture

### 1.1 One Distribution or Three? (Resolved Empirically)

**Google Antigravity CLI (`agy`), Antigravity App (Agents UI / 2.0), and Antigravity IDE are THREE DISTINCT, independent software distributions.** They do not share an installer, binary, version track, or package identifier, though they share unified OAuth authentication and personal customization state under `~/.gemini/config/`.

| Surface | Official Product Name | Internal / API Key | Latest Upstream Version (2026-12-10) | Local Mac (`nobul-mac`) State | Environments Applicable |
|---|---|---|---|---|---|
| **Antigravity CLI** | Antigravity CLI (`agy`) | `cli` | `1.5.28` (2026-12-10) | Installed: `~/.local/bin/agy` (`1.5.28`, native) | All: `local` (macOS, Win11, Ubuntu), `claude-code-web`, `cursor-cloud` |
| **Antigravity Agents UI** | Antigravity App (formerly Antigravity 2.0 / Agent Manager) | `hub` (`antigravity-hub`) | `2.39.0` (2026-12-08) | Installed: `/Applications/Antigravity.app` (`2.39.0`, direct DMG) | Desktop `local` only (`n/a` in `claude-code-web`, `cursor-cloud`, headless Linux) |
| **Antigravity IDE** | Antigravity IDE (standalone, VS Code 1.107.0 fork) | `ide` | `2.10.0` (2026-12-04) | Installed: `/Applications/Antigravity IDE.app` (`2.10.0`, direct DMG) | Desktop `local` only (`n/a` in `claude-code-web`, `cursor-cloud`, headless Linux) |

> **Ecosystem note:** Google also ships **Antigravity IDE Extensions** (VS Code, JetBrains, Android Studio, Visual Studio, Zed, Xcode, Eclipse), **Antigravity Web** (`https://antigravity.google.com`, browser-only, no local install), and **Antigravity Python SDK** (`pip install google-antigravity`, `0.1.24`). Those are outside the adopted CLI + Agents UI + IDE scope.

### 1.2 Approved Adoption Architecture (Commander Decisions, 2026-12-10)

On 2026-12-10, Commander Jose waived the Phase 2 trial hard stop (*"we dont need to test antigravity, we cvan adopt and produce all of the eval documentation in parallel... go straight to implementation now"*) and approved all 5 design choices:

1. **All 3 surfaces adopted** (`antigravity-cli`, `antigravity`, `antigravity-ide`), with all yellow flags disclosed in Section 4.1 and tracked in the tool registry (`/tool-registry` skill).
2. **3 tool registry entries sharing 1 unified setup script pair:** `scripts/setup-antigravity.sh` (macOS + Linux + cloud) and `scripts/setup-antigravity.ps1` (Windows 11), per D-ENV0 ("One script per tool"), wired into `scripts/aitools-install.sh` & `.ps1` at **`Step 9b: Antigravity`** immediately after **`Step 9: Claude Code CLI`** (and before **`Step 10: Vercel CLI`**). Emits 3 canonical summary rows: `antigravity cli`, `antigravity`, `antigravity ide`.
3. **Preferred install methods:**
   - **CLI (`agy`):** Native installer (`install.sh` on macOS/Linux/cloud; `install.ps1` on Windows) + `agy update` + `agy login --status` auth check.
   - **Agents UI (`antigravity`) & IDE (`antigravity-ide`):** Homebrew Cask on macOS (`brew install --cask antigravity` / `antigravity-ide`, checking pre-existing `/Applications/Antigravity*.app` DMG installs first!), WinGet (`Google.Antigravity` / `Google.AntigravityIDE`, `Scope: user`, no admin) on Windows 11, and `OK n/a (<environment>)` via `write_environment_skip` in cloud environments (`OK n/a (headless)` on headless local Linux).
4. **Linux Desktop GUI (`local` Linux with `$DISPLAY` or `$WAYLAND_DISPLAY`):** Emit `write_action` pointing to `https://antigravity.google/download/?os=linux` (`evaluating` until an Ubuntu Desktop trial verifies `.tar.gz` vs `.deb`); never touch the deprecated legacy v1.x APT repository.
5. **Lifecycle scope:** `setup-antigravity.*` is strictly tool lifecycle (install/upgrade/auth-check); `~/.gemini/config/` plugin/rules/skills/hooks/MCP fan-out is deferred to a dedicated future `setup-user-antigravity.*` mission.

---

## 2. Sources Consulted (Verbatim Verification)

All web documentation was read directly through Chrome DevTools MCP (`chrome-devtools-mcp`) per `@shared/rules/web-sources.md` and `@shared/rules/tool-lifecycle.md` (Install Command Verification Gate):

| # | Source URL | Accessed | What Was Verified |
|---|---|---|---|
| 1 | `https://antigravity.google/llms.txt` | 2026-12-10 | Complete official docs sitemap and machine-readable JSON API endpoints |
| 2 | `https://antigravity.google/docs/overview.md` | 2026-12-10 | Official product taxonomy (App, Web, CLI, IDE & Extensions, SDK) |
| 3 | `https://antigravity.google/docs/getting-started.md` | 2026-12-10 | Verbatim official install commands, minimum OS requirements, binary paths |
| 4 | `https://antigravity.google/docs/install.md` | 2026-12-10 | Unified OAuth auth, SSH OAuth, `GEMINI_API_KEY`, ADC (`AGY_ADC_AUTH=true`), CLI flags |
| 5 | `https://antigravity.google/docs/cli/reference.md` | 2026-12-10 | CLI subcommands (`agy update`, `agy install`, `agy usage`, `agy acp`), flags, `settings.json` |
| 6 | `https://antigravity.google/docs/cli/headless.md` | 2026-12-10 | Headless `-p` / `--output-format json\|stream-json`, exit codes, permissions |
| 7 | `https://antigravity.google/docs/cli/troubleshooting.md` | 2026-12-10 | PATH config, keyring/D-Bus in headless Linux, `update.lock`, `AGY_CLI_DISABLE_AUTO_UPDATE` |
| 8 | `https://antigravity.google/docs/enterprise.md` | 2026-12-10 | Enterprise auth support matrix (standalone IDE excluded), updater allowlist hostnames |
| 9 | `https://antigravity.google/docs/sandbox.md` | 2026-12-10 | OS terminal sandboxing (`sandbox-exec`, Linux namespaces, Windows 11 24H2+ AppContainer) |
| 10 | `https://antigravity.google/docs/customization-discovery.md` | 2026-12-10 | `~/.gemini/config/` & `.agents/` discovery layout |
| 11 | `https://antigravity.google/docs/faq.md` | 2026-12-10 | Standalone IDE enterprise limitation, ToS permission for `agy -p` from other harnesses |
| 12 | `https://antigravity.google/terms/` | 2026-12-10 | Proprietary license (Google ToS + Antigravity Additional Terms), Interactions data policy |
| 13 | `https://antigravity.google/download/?os=mac`, `?os=windows`, `?os=linux` | 2026-12-10 | Verbatim OS-specific download URLs (GCS & `edgedl.me.gvt1.com`) and CLI one-liners |
| 14 | `https://antigravity.google/releases/` | 2026-12-10 | Release history and explicit deprecation of legacy v1.x APT/RPM repositories |
| 15 | `https://antigravity.google/cli/install.sh`, `install.ps1`, `install.cmd` | 2026-12-10 | Full verbatim installer source: Cloud Run manifest URL, SHA-512 verification, target dirs, flag parsing |
| 16 | `https://antigravity.google/api/releases.json` | 2026-12-10 | Structured latest versions (`hub: 2.39.0`, `ide: 2.10.0`, `cli: 1.5.16` [lags GitHub/Cloud Run `1.5.28`]) |
| 17 | `https://formulae.brew.sh/cask/{antigravity,antigravity-ide,antigravity-cli}` | 2026-12-10 | Homebrew Cask pages, install analytics, versions, artifacts |
| 18 | `Homebrew/homebrew-cask` `Casks/a/{antigravity,antigravity-ide,antigravity-cli}.rb` | 2026-12-10 | Verbatim cask Ruby source, SHA-256 hashes, livecheck URLs, commit history (`gh api`) |
| 19 | `microsoft/winget-pkgs` `manifests/g/Google/{Antigravity,AntigravityIDE,AntigravityCLI}` | 2026-12-10 | Verbatim WinGet YAML manifests, InstallerType, Scope, SHA-256, submitter commits (`gh api`) |
| 20 | `https://github.com/google-antigravity/antigravity-cli` (repo, README, latest release `1.5.28`, advisories) | 2026-12-10 | Org verification, 3,620 stars, 0 advisories, GitHub release SHA-256 digests (`gh api`) |
| 21 | Live Cloud Run updater feeds (`antigravity-{cli,hub,ide}-auto-updater-974169037036.us-central1.run.app`) | 2026-12-10 | Live JSON/YAML manifests, SHA-512/SHA-256 hashes, Linux `.deb` / `.AppImage` / `.tar.gz` availability |
| 22 | Local built-in `antigravity_guide` (`~/.gemini/antigravity/builtin/skills/antigravity_guide/`) | 2026-12-10 | Offline references (`SKILL.md`, `cli.md`, `ide.md`, `app.md`, `sdk.md`) |
| 23 | Local Mac audit (`nobul-mac`, Darwin arm64, 2026-12-10) | 2026-12-10 | Empirical audit of binaries, `.app` bundles, `codesign`, `spctl`, `agy login --status`, `~/.gemini/` |

---

## 3. Method Catalog, Comparison & Selection (Per Surface)

Ranked against `@shared/rules/tool-evaluation.md` principles: (1) Official endorsement, (2) Verified provenance & security, (3) Latest stable version, (4) Cross-platform delivery, (5) Same upstream distribution, (6) Automation & deployment, (7) Maintenance health, (8) Build time.

### 3.1 Antigravity CLI (`antigravity-cli`, command `agy`)

#### Available Methods Catalog

| Method | Platform(s) | Verbatim Command | Official Endorsement? | Elevation | Auto-Updates / Update Command | Binary Path |
|---|---|---|---|---|---|---|
| **Native shell script** (`native`) | macOS, Linux (Ubuntu 22.04/24.04, `claude-code-web`, `cursor-cloud`) | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` | **Yes** (sole official Unix method on `antigravity.google` & GitHub README) | None (user-level) | Yes (background self-updater + `agy update`) | `~/.local/bin/agy` |
| **Native PowerShell** (`native-powershell`) | Windows 11 | `irm https://antigravity.google/cli/install.ps1 \| iex` | **Yes** (sole official PowerShell method) | None (user-level) | Yes (background self-updater + `agy update`) | `%LOCALAPPDATA%\agy\bin\agy.exe` (`# UNVERIFIED` on live Windows) |
| **Native CMD** (`native-cmd`) | Windows 11 | `curl -fsSL https://antigravity.google/cli/install.cmd -o install.cmd && install.cmd && del install.cmd` | Yes (alternative on docs) | None | Yes (`agy update`) | `%LOCALAPPDATA%\agy\bin\agy.exe` |
| **Homebrew Cask** (`homebrew-cask`) | macOS, Linux (Homebrew) | `brew install --cask antigravity-cli` | **No** (not listed on `antigravity.google` or README; Homebrew-maintained) | None | **Disabled** (`AGY_CLI_DISABLE_AUTO_UPDATE=true`); `brew upgrade --cask antigravity-cli` | `/opt/homebrew/bin/agy` (command wrapper) |
| **WinGet** (`winget`) | Windows 11 | `winget install --exact --id Google.AntigravityCLI --source winget` | **No** (community bot `spectobot`/`spectopo`; lags at `1.5.27` vs `1.5.28`) | None (`portable`) | Manual: `winget upgrade Google.AntigravityCLI` | WinGet Links dir |
| **GitHub Release archive** (`github-release`) | macOS, Windows, Linux | Manual tarball/zip download from `google-antigravity/antigravity-cli/releases` | Official mirror | None | Self-updates once extracted | Manual |

#### Decision for `antigravity-cli`
- **macOS (`local`):** **Preferred = `native`** (`curl -fsSL https://antigravity.google/cli/install.sh | bash`; update: `agy update`).
- **Windows 11 (`local`):** **Preferred = `native-powershell`** (`irm https://antigravity.google/cli/install.ps1 | iex`; update: `agy update`).
- **Linux Ubuntu 24.04 & 22.04 (`local`, `claude-code-web`, `cursor-cloud`):** **Preferred = `native`** (`curl -fsSL https://antigravity.google/cli/install.sh | bash`; update: `agy update`).
- **Rationale:** Wins on Principles 1–6 simultaneously — sole officially endorsed method, SHA-512 verified against Google's Cloud Run manifest (`antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/<platform>.json`), zero version lag, zero elevation (works identically for root and non-root cloud containers), same upstream binary across all platforms, preserves native auto-updates + `agy update`, installs to `~/.local/bin/agy` which `setup-user-shell.sh` already places #1 on PATH before `/opt/homebrew/bin` (avoiding Homebrew cask shadowing), and mirrors `claude-code` and `cursor-agent-cli` in `aitools`.
- **Non-preferred cleanup targets:** Homebrew cask `antigravity-cli`, WinGet `Google.AntigravityCLI`, and legacy 1.x dangling symlinks at `~/.antigravity/antigravity/bin/{agy,antigravity}`.
- **Critical installer gotchas (verified verbatim from `install.sh` & `install.ps1`):**
  1. Both `install.sh` and `install.ps1` exit `0` with a notice and do **not** update if the binary already exists. Therefore `setup-antigravity.sh/.ps1` checks if `agy` is installed and runs `agy update` (exact mirror of `aitools-install` Step 9 `claude update`).
  2. `install.sh` parses only `-d|--dir` and `-h|--help` — passing `--skip-path` or `--skip-aliases` to `install.sh` fails with `[ERROR] Unknown parameter`, even though `/docs/install.md` documents those flags and `install.ps1` forwards unknown args to `agy install`. On fresh Unix install, `install.sh` runs `"$BINARY_PATH" install || true`, which appends `# Added by Antigravity CLI installer` / `export PATH="$HOME/.local/bin:$PATH"` to `.zprofile`, `.bashrc`, `.bash_profile`, `.profile`.
  3. On Windows, `setup-antigravity.ps1` calls `Refresh-Path` after `install.ps1` and verifies `Get-Command agy` resolves (with `%LOCALAPPDATA%\agy\bin\agy.exe` noted as `# UNVERIFIED` fallback).

---

### 3.2 Antigravity App / Agents UI / 2.0 (`antigravity`)

#### Available Methods Catalog

| Method | Platform(s) | Verbatim Command / Source | Official Endorsement? | Elevation | Auto-Updates / Update Command | Installed Path |
|---|---|---|---|---|---|---|
| **Direct DMG** (`direct-dmg`) | macOS (`>= 13` Ventura) | Download `https://storage.googleapis.com/antigravity-public/antigravity-hub/<ver>-<build>/darwin-<arch>/Antigravity.dmg` -> drag to `/Applications` | **Yes** (official download page) | None | Yes (Squirrel/ShipIt via `antigravity-hub-auto-updater`) | `/Applications/Antigravity.app` |
| **Homebrew Cask** (`homebrew-cask`) | macOS (`>= 13` Ventura) | `brew install --cask antigravity` | Wraps official DMG (not listed on `antigravity.google`; official `Homebrew/homebrew-cask`, `BrewTestBot` autobumped, 82,489 installs/yr) | None | Yes (`auto_updates true`; vendor auto-updater handles updates) | `/Applications/Antigravity.app` |
| **Direct EXE (NSIS)** (`direct-exe`) | Windows 10/11 (x64, ARM64) | Download `https://storage.googleapis.com/antigravity-public/antigravity-hub/<ver>-<build>/windows-<arch>/Antigravity-<arch>.exe` | **Yes** (official download page) | None (per-user NSIS) | Yes (built-in auto-updater) | `%LOCALAPPDATA%\Programs\Antigravity\` (`# UNVERIFIED` on live Windows) |
| **WinGet** (`winget`) | Windows 10/11 (x64, ARM64) | `winget install --exact --id Google.Antigravity --source winget --accept-package-agreements --accept-source-agreements` | Wraps official NSIS `.exe` (community bot `spectobot`/`spectopo`; Microsoft WinGet CI SHA-256 verified; currently at latest `2.39.0`) | **None (`Scope: user`)** | Yes (vendor auto-updater + `winget upgrade Google.Antigravity`) | Per-user NSIS dir (`# UNVERIFIED` on live Windows) |
| **Direct tarball** (`tarball`) | Linux Desktop (glibc `>= 2.28`, Ubuntu 20+) | Download `https://storage.googleapis.com/antigravity-public/antigravity-hub/<ver>-<build>/linux-<arch>/Antigravity.tar.gz` -> `tar -xzf` | **Yes** (official download page) | None (user-level) | Manual re-download (tarball) | User-chosen dir |
| **Official `.deb` / `.AppImage`** (`deb-url` / `appimage`) | Linux Desktop (Ubuntu 22.04/24.04) | Published in `antigravity-hub-auto-updater-.../manifest/latest-{x64-linux,arm64-linux-arm64}.yml` (`Antigravity.deb`, `Antigravity.AppImage` + SHA-512) | Official Google updater artifacts (not linked on download page HTML) | `.deb`: `sudo`; `.AppImage`: none | `.AppImage`: Electron Builder auto-update; `.deb`: manual/scripted | `/opt/Antigravity/` (`.deb`, `# UNVERIFIED`) |
| **Legacy APT/RPM repo** (`apt-legacy`) | Linux | `us-central1-apt.pkg.dev/projects/antigravity-auto-updater-dev/` | **DEPRECATED / DO NOT USE** (`antigravity.google/releases/`: *"Historical reference only: These APT and RPM repositories were provided for legacy Antigravity 1.x releases and are no longer updated"*) | `sudo` | Frozen at v1.x | N/A |

#### Decision for `antigravity` (Agents UI / App 2.0)
- **macOS (`local`):** **Preferred = `homebrew-cask`** (`brew install --cask antigravity`), with `auto_updates: true` (`vendor-auto`) and **pre-existing `/Applications/Antigravity.app` detection** (direct DMG installs are valid and must not trigger a colliding `brew install --cask`).
- **Windows 11 (`local`):** **Preferred = `winget`** (`winget install --exact --id Google.Antigravity --source winget --accept-package-agreements --accept-source-agreements`), `Scope: user` (no admin), `vendor-auto`.
- **Linux (`claude-code-web`, `cursor-cloud`, headless local Linux):** **`n/a`** — `write_environment_skip` in cloud environments, `OK n/a (headless)` on headless local Linux.
- **Linux Ubuntu Desktop (`local` with `$DISPLAY` or `$WAYLAND_DISPLAY`):** `evaluating` — `setup-antigravity.sh` emits `write_action` pointing to `https://antigravity.google/download/?os=linux` until an Ubuntu Desktop trial verifies `.tar.gz` vs `.deb`. Never uses the deprecated v1.x APT repository.

---

### 3.3 Antigravity IDE (`antigravity-ide`, standalone editor)

#### Available Methods Catalog

| Method | Platform(s) | Verbatim Command / Source | Official Endorsement? | Elevation | Auto-Updates / Update Command | Installed Path / CLI |
|---|---|---|---|---|---|---|
| **Direct DMG** (`direct-dmg`) | macOS (`>= 12` Monterey) | Download `https://edgedl.me.gvt1.com/edgedl/release2/j0qc3/antigravity/stable/<ver>-<build>/darwin-<arch>/Antigravity%20IDE.dmg` | **Yes** (official download page) | None | Yes (background download + Restart to Update) | `/Applications/Antigravity IDE.app` |
| **Homebrew Cask** (`homebrew-cask`) | macOS (`>= 12` Monterey) | `brew install --cask antigravity-ide` | Wraps official DMG (not listed on `antigravity.google`; official `Homebrew/homebrew-cask`, `BrewTestBot` autobumped, 14,430 installs/yr) | None | Yes (`auto_updates true`) | `/Applications/Antigravity IDE.app` + links `antigravity-ide` & `agy-ide` in `$HOMEBREW_PREFIX/bin/` |
| **Direct EXE (Inno)** (`direct-exe`) | Windows 10/11 (x64, ARM64) | Download `https://edgedl.me.gvt1.com/edgedl/release2/j0qc3/antigravity/stable/<ver>-<build>/windows-<arch>/Antigravity%20IDE.exe` | **Yes** (official download page) | None (per-user Inno) | Yes (built-in auto-updater) | `%LOCALAPPDATA%\Programs\Antigravity IDE\` (`# UNVERIFIED` on live Windows) |
| **WinGet** (`winget`) | Windows 10/11 (x64, ARM64) | `winget install --exact --id Google.AntigravityIDE --source winget --accept-package-agreements --accept-source-agreements` | Wraps official Inno `.exe` (community bot `spectobot`/`spectopo`; SHA-256 verified; `Custom: /mergetasks=!runcode`; currently at latest `2.10.0`) | **None (`Scope: user`)** | Yes (vendor auto-updater + `winget upgrade Google.AntigravityIDE`) | Per-user Inno dir (`# UNVERIFIED` on live Windows) |
| **Direct tarball** (`tarball`) | Linux Desktop (glibc `>= 2.28`, Ubuntu 20+) | Official JSON update API `https://antigravity-ide-auto-updater-974169037036.us-central1.run.app/api/update/linux-x64/stable/latest` -> `Antigravity IDE.tar.gz` (+ `sha256hash`) | **Yes** (official download page + updater API) | None | Manual re-download (title bar shows "Update Available") | User-chosen dir |
| **Legacy APT/RPM repo** | Linux | `antigravity-auto-updater-dev` | **DEPRECATED / DO NOT USE** (v1.x historical only) | `sudo` | Frozen at v1.x | N/A |

#### Decision for `antigravity-ide`
- **macOS (`local`):** **Preferred = `homebrew-cask`** (`brew install --cask antigravity-ide`), `vendor-auto`, with **pre-existing `/Applications/Antigravity IDE.app` detection**.
- **Windows 11 (`local`):** **Preferred = `winget`** (`winget install --exact --id Google.AntigravityIDE --source winget --accept-package-agreements --accept-source-agreements`), `Scope: user`, `Custom: /mergetasks=!runcode`.
- **Linux (`claude-code-web`, `cursor-cloud`, headless local Linux):** **`n/a`** (`write_environment_skip` / `OK n/a (headless)`).
- **Linux Ubuntu Desktop (`local` with display):** `evaluating` — `write_action` pointing to `https://antigravity.google/download/?os=linux`.
- **Version-check gotcha (empirically verified):** Do **NOT** use `antigravity-ide --version` to check Antigravity IDE's version — it prints the upstream VS Code base version (`1.107.0`), not Antigravity IDE's release version (`2.10.0`). On macOS, read `/Applications/Antigravity IDE.app/Contents/Info.plist` (`CFBundleShortVersionString` -> `2.10.0`) or `Contents/Resources/app/product.json` (`ideVersion` -> `2.10.0`). On Windows, use `winget list --exact --id Google.AntigravityIDE` or `resources\app\product.json` `ideVersion` (`# UNVERIFIED` on live Windows).

---

## 4. Provenance & Security Verification

### 4.1 Hard Blocks & Yellow Flags (`@reference/tool-evaluation-criteria.md`)

- **Hard Blocks:** **NONE** across all three surfaces.
  - Publisher: Verified Google LLC (`Developer ID Application: Google LLC (EQHXZ8M8AV)`, Apple notarization tickets stapled on both `.app` bundles, official `google-antigravity` GitHub org, official `antigravity.google` domain).
  - Activity: Active daily/weekly releases (`1.5.28` on 2026-12-10, `2.39.0` on 2026-12-08, `2.10.0` on 2026-12-04).
  - Security advisories: `0` published GitHub security advisories on `google-antigravity/antigravity-cli` (queried 2026-12-10).
  - Typosquatting / personal fork: Official Google repos and domains only.

- **Yellow Flags (Disclosed & Accepted by Commander, 2026-12-10; review due 2027-03-10):**
  - **Proprietary license (all 3 surfaces):** Governed by Google Terms of Service + Google Antigravity Additional Terms of Service (`https://antigravity.google/terms/`; GitHub `antigravity-cli` reports `license: null`). Interactions are used to improve Google products unless opted out in Settings. ToS explicitly permits invoking unmodified `agy -p` (headless) and `agy acp` as a tool/subagent from another harness (`antigravity.google/docs/faq.md` & `/terms/`).
  - **Non-vendor package maintainers for GUI installers (macOS Homebrew Casks & Windows WinGet):** `antigravity.google/download` lists only manual `.dmg`/`.exe`/`.tar.gz` downloads. Homebrew casks (`antigravity`, `antigravity-ide`) are maintained by `Homebrew/homebrew-cask` (`BrewTestBot`/`bevanjkay`); WinGet manifests (`Google.Antigravity`, `Google.AntigravityIDE`) are submitted by community bot `spectobot` (GitHub `spectopo` via Dumplings, the same bot maintaining `Anthropic.ClaudeCode`). All wrap exact official Google URLs with verified SHA-256 hashes.
  - **Standalone Antigravity IDE does not support Gemini Enterprise sign-in:** Official docs (`/docs/faq.md`, `/docs/enterprise.md`) state enterprise sign-in works in Antigravity App, Antigravity CLI, and IDE extensions, **not** standalone Antigravity IDE (personal Google Account only).
  - **Windows 11 & Ubuntu Linux unverified empirically:** Only macOS (`Darwin arm64`, `nobul-mac`) was empirically audited; Windows 11 and Linux paths/versions remain `# UNVERIFIED` until platform trials run.
  - **macOS direct-DMG vs Homebrew Cask coexistence:** Existing Macs (`nobul-mac`) have direct-DMG installs of `Antigravity.app` and `Antigravity IDE.app` (not tracked by `brew list --cask` or `pkgutil`). `setup-antigravity.sh` detects `/Applications/Antigravity*.app` before running `brew install --cask`.
  - **CLI `install.sh` shell-profile writes & legacy 1.x symlinks:** `install.sh` rejects `--skip-path` and appends `export PATH="$HOME/.local/bin:$PATH"` to 4 dotfiles on fresh install. Legacy 1.x dangling symlinks may exist at `~/.antigravity/antigravity/bin/{agy,antigravity}` (`setup-antigravity.sh` warns when detected).

### 4.2 Cryptographic Checksum & Codesign Verification

1. **Antigravity CLI (`1.5.28`, macOS arm64):**
   - Local `~/.local/bin/agy` == `~/.gemini/bin/agy` (269,566,160 B, SHA-256 `c3d7830aea80434d3be632b5a8a11e47bb3f765856c2aa010bc4f9f775eebac2`).
   - Local `~/.gemini/bin/agy.version.json` `sha512` (`b2be9e93...910d382d`) **matches bit-for-bit** live upstream manifest `https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/darwin_arm64.json` `sha512`.
   - `codesign -dvv`: `Identifier=cli`, `Authority=Developer ID Application: Google LLC (EQHXZ8M8AV)`, `TeamIdentifier=EQHXZ8M8AV`, valid runtime signature.
   - Homebrew cask `antigravity-cli.rb` (`1.5.28`) SHA-256s **match bit-for-bit** official GitHub Release `google-antigravity/antigravity-cli` tag `1.5.28` digests across all 4 Unix architectures:
     - `darwin-arm64`: `ea9343acb68580aa320251fc4d9573fcea11d88871b7f0fb55e42037650941ca` (match)
     - `darwin-x64`: `ef2d68f91b503eef46546019098a23e657caf8156b714ae30d49d30b055a9271` (match)
     - `linux-arm64`: `5080e164544c0fd2f94bb2734e8a510d93793f0d7f0a58e62e5b9542540d7479` (match)
     - `linux-x64`: `b648a39bbab6d15c9b8516395cc59a14e39ae6c3ead23dc7f9d98cfe37371613` (match)
2. **Antigravity App (`2.39.0`, macOS arm64):**
   - Local `/Applications/Antigravity.app`: `CFBundleIdentifier=com.google.antigravity`, `CFBundleShortVersionString=2.39.0`, `codesign --verify` valid, `spctl --assess -vv` accepted (`Notarized Developer ID`, `Google LLC (EQHXZ8M8AV)`, notarization ticket stapled).
3. **Antigravity IDE (`2.10.0`, macOS arm64):**
   - Local `/Applications/Antigravity IDE.app`: `CFBundleIdentifier=com.google.antigravity-ide`, `CFBundleShortVersionString=2.10.0`, `product.json` `ideVersion=2.10.0` (VS Code base `1.107.0`), `codesign --verify` valid, `spctl --assess -vv` accepted (`Notarized Developer ID`, `Google LLC (EQHXZ8M8AV)`, notarization ticket stapled).

### 4.3 Homebrew Verification Checklist (`/tool-eval` SKILL.md)

| Check | `antigravity` (App) | `antigravity-ide` (IDE) | `antigravity-cli` (CLI — not preferred) |
|---|---|---|---|
| **Tap** | `Homebrew/homebrew-cask` (official CI) | `Homebrew/homebrew-cask` (official CI) | `Homebrew/homebrew-cask` (official CI) |
| **Maintainer** | Homebrew team (`BrewTestBot`, `bevanjkay`) | Homebrew team (`BrewTestBot`, `bevanjkay`) | Homebrew team (`BrewTestBot`, `bevanjkay`) |
| **Source URL** | `https://storage.googleapis.com/antigravity-public/antigravity-hub/2.39.0-6460267027103744/darwin-<arch>/Antigravity.dmg` (exact official URL) | `https://edgedl.me.gvt1.com/edgedl/release2/j0qc3/antigravity/stable/2.10.0-5643617398816768/darwin-<arch>/Antigravity%20IDE.dmg` (exact official URL) | `https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.28-5974023193100288/darwin-<arch>/cli_mac_<arch>.tar.gz` (exact official URL) |
| **Checksum** | `sha256` pinned per arch (`214f72fd...` arm, `3c43c4f9...` intel); livecheck reads Google's official Cloud Run manifest | `sha256` pinned per arch (`567d707e...` arm, `f971d3a9...` intel); livecheck reads Google's official IDE updater JSON | `sha256` matches GitHub Release `1.5.28` digests bit-for-bit across all 4 Unix arches |
| **Build / Artifacts** | Pre-built `.dmg` -> `Antigravity.app`, `auto_updates true` | Pre-built `.dmg` -> `Antigravity IDE.app` + links `agy-ide` & `antigravity-ide`, `auto_updates true` | Pre-built `.tar.gz` -> `command_wrapper` `agy` with `AGY_CLI_DISABLE_AUTO_UPDATE=true` (**disables `agy update`**) |
| **Analytics** | 28,155 (30d) / 34,987 (90d) / 82,489 (365d) | 4,663 (30d) / 6,849 (90d) / 14,430 (365d) | 55,473 (30d) / 70,169 (90d) / 101,274 (365d) |
| **Verdict** | **Adopted on macOS** (with existing `.app` check) | **Adopted on macOS** (with existing `.app` check) | **Alternative only** (native installer adopted) |

---

## 5. Authentication & Post-Install Check Matrix

Antigravity uses a **unified local authentication layer** across CLI, App, and IDE extensions (OS native keyring: Apple Keychain, Windows Credential Manager, Linux Secret Service / D-Bus).

| Surface / Environment | Interactive Sign-In | Headless / Cloud Sign-In | Read-Only Status Check | Exit Code / Output Behavior | Env Overrides |
|---|---|---|---|---|---|
| **Antigravity CLI (`local`)** | `agy login` (opens browser OAuth) | `agy login --no-browser` (URL + code), or `GEMINI_API_KEY` + `modelProvider: "gemini"` in `~/.gemini/antigravity-cli/settings.json`, or `AGY_ADC_AUTH=true` (gcloud ADC) | **`agy login --status`** | **Verified 2026-12-10 (`1.5.28`):** exit `0`, prints `Signed in as <email> (Google OAuth).`; exit `1` when not signed in | `GEMINI_API_KEY` (with `modelProvider: "gemini"`), `GOOGLE_GEMINI_BASE_URL`, `AGY_ADC_AUTH=true`, `GOOGLE_CLOUD_QUOTA_PROJECT`, `GOOGLE_CLOUD_LOCATION` |
| **Antigravity CLI (`claude-code-web`, `cursor-cloud`)** | N/A (no browser) | Same headless options above (`GEMINI_API_KEY`, `AGY_ADC_AUTH=true`, or `agy login --no-browser`) | **`agy login --status`** (plus `AGY_ADC_AUTH=true` check; `GEMINI_API_KEY` noted in ACTION guidance) | Headless Linux without D-Bus keyring `# UNVERIFIED` — test in container | Same as above |
| **Antigravity App & IDE (`local`)** | In-app browser OAuth (shared with CLI via OS keyring) | ADC via `AGY_ADC_AUTH=true` or `"enableAdc": true` in `~/.gemini/config/config.json` | Covered by `agy login --status` (shared auth layer; standalone IDE does not support Gemini Enterprise auth) | N/A (no separate GUI auth CLI) | `AGY_ADC_AUTH=true` |

---

## 6. Per-Platform Health Flags Assessment (`/tool-eval` Criteria)

| Tool Slug | Platform | Flag | Reasons |
|---|---|---|---|
| `antigravity-cli` | macOS | **green** | Latest stable (`1.5.28`) verified 2026-12-10 via official endorsed native installer; SHA-512 & Google LLC Developer ID codesign verified; no active workarounds |
| `antigravity-cli` | Windows | **yellow** | Version (`lastVerifiedVersion: null`) and `%LOCALAPPDATA%\agy\bin\agy.exe` path `# UNVERIFIED` on Windows 11 hardware |
| `antigravity-cli` | Linux | **yellow** | Version (`lastVerifiedVersion: null`), `~/.local/bin/agy`, and headless keyring/`agy login --status` behavior `# UNVERIFIED` on Ubuntu 24.04/22.04 and cloud containers |
| `antigravity` | macOS | **yellow** | Latest stable (`2.39.0`) & notarized Google LLC codesign verified 2026-12-10; package maintainer (`Homebrew/homebrew-cask`) differs from vendor and is not officially endorsed on `antigravity.google`; direct-DMG coexistence check required |
| `antigravity` | Windows | **yellow** | Community-bot WinGet package (`Google.Antigravity`, `spectobot`/`spectopo`) not officially endorsed on `antigravity.google`; version & paths `# UNVERIFIED` on Windows 11 |
| `antigravity` | Linux | **yellow** | Desktop Ubuntu install method (`.tar.gz` vs `.deb`) `# UNVERIFIED` (`evaluating`; `n/a` in `claude-code-web`, `cursor-cloud`, and headless Linux) |
| `antigravity-ide` | macOS | **yellow** | Latest stable (`2.10.0`) & notarized Google LLC codesign verified 2026-12-10; Homebrew cask maintainer differs from vendor; standalone IDE does not support Enterprise sign-in; `--version` prints VS Code `1.107.0` |
| `antigravity-ide` | Windows | **yellow** | Community-bot WinGet package (`Google.AntigravityIDE`, `spectobot`/`spectopo`) not officially endorsed on `antigravity.google`; version & paths `# UNVERIFIED` on Windows 11 |
| `antigravity-ide` | Linux | **yellow** | Desktop Ubuntu `.tar.gz` install `# UNVERIFIED` (`evaluating`; `n/a` in `claude-code-web`, `cursor-cloud`, and headless Linux) |

---

## 7. Local Mac (`nobul-mac`) Verification Snapshot

Read-only audit performed 2026-12-10 on `Darwin arm64` (macOS `27.0.1`, `26A434`):

- **Antigravity CLI:** `~/.local/bin/agy` (`1.5.28`, native binary, Google LLC `EQHXZ8M8AV`, `agy login --status` -> `Signed in as jd.palencia@gmail.com (Google OAuth).`, exit `0`). Byte-identical hub worker copy at `~/.gemini/bin/agy`. Legacy 1.x dangling symlinks at `~/.antigravity/antigravity/bin/{agy,antigravity}` (broken since `/Applications/Antigravity.app/Contents/Resources/app/bin/antigravity` was removed in 2.0).
- **Antigravity App (2.0):** `/Applications/Antigravity.app` (`2.39.0`, `com.google.antigravity`, notarized Google LLC, direct DMG/auto-update, no bundled `agy` CLI).
- **Antigravity IDE:** `/Applications/Antigravity IDE.app` (`2.10.0`, `com.google.antigravity-ide`, notarized Google LLC, direct DMG/auto-update, VS Code base `1.107.0`; bundled launcher `Contents/Resources/app/bin/antigravity-ide` not on PATH).
- **Homebrew / `pkgutil`:** Zero Antigravity casks/formulae installed locally; zero `pkgutil` receipts.
- **`~/.gemini/` layout:** Separate per-surface runtime dirs (`antigravity/`, `antigravity-cli/`, `antigravity-ide/`, `bin/`), shared customization/config root `~/.gemini/config/` (`config.json`, `mcp_config.json`, `plugins/`, `projects/`, `sidecars/`).

---

## 8. Implemented `setup-antigravity.sh/.ps1` & Onboarding Map

### 8.1 Placement in `scripts/aitools-install.sh` & `.ps1`

Inserted immediately after **Step 9: Claude Code CLI** and before **Step 10: Vercel CLI**:

- **Step label:** **`Step 9b: Antigravity`** (follows existing `8b` / `15b` / `20b` convention; zero renumbering).
- **Bash (`scripts/aitools-install.sh`):** `setup-antigravity) printf 'antigravity cli' ;;` in `install_tool()`, plus Step 9b calling `validate_and_run "Step 9b" "$antigravity_script"`.
- **PowerShell (`scripts/aitools-install.ps1`):** `"setup-antigravity" { return "antigravity cli" }` in `Get-InstallTool`, plus Step 9b calling `Invoke-ValidatedScript "Step 9b" $antigravityScript`.
- **Daily sync (`scripts/aitools` & `scripts/aitools.ps1`):** `setup-antigravity.*` is NOT in `deploy_configs` / `Deploy-Configs`. A future `setup-user-antigravity.*` will handle `~/.gemini/config/` fan-out.

### 8.2 Behavior Matrix (`scripts/setup-antigravity.sh` & `.ps1`)

| Sub-step | macOS (`local`) | Windows 11 (`local`) | Ubuntu Desktop (`local` + display) | `claude-code-web` / `cursor-cloud` / headless Linux |
|---|---|---|---|---|
| **1. `antigravity cli`** | Native `install.sh` -> `~/.local/bin/agy`, or `agy update` if present; warn on Homebrew cask wrapper or dangling `~/.antigravity/antigravity/bin/{agy,antigravity}`; auth check via `agy login --status` (non-zero -> `write_action`). | Native `install.ps1` -> `%LOCALAPPDATA%\agy\bin\agy.exe` (`# UNVERIFIED`), `Refresh-Path`, or `agy update` if present; auth check via `agy login --status` (non-zero -> `Write-AitAction`). | Same as macOS (`install.sh` / `agy update` / `agy login --status`). | Same native CLI install & `agy update`. Auth check notes `agy login --no-browser`, `GEMINI_API_KEY`, or `AGY_ADC_AUTH=true` when unauthenticated. |
| **2. `antigravity` (Agents UI)** | Check `/Applications/Antigravity.app` first -> read `Info.plist` `CFBundleShortVersionString` -> `OK <ver>`. If absent: `brew install --cask antigravity`, verify `.app`. | Check `winget list --exact --id Google.Antigravity`. If absent: `winget install --exact --id Google.Antigravity --source winget --accept-package-agreements --accept-source-agreements`. | `write_action` pointing to `https://antigravity.google/download/?os=linux` (`evaluating`; never legacy APT). | `write_environment_skip "antigravity"` -> `OK n/a (<environment>)` (or `OK n/a (headless)` on local headless Linux). |
| **3. `antigravity ide`** | Check `/Applications/Antigravity IDE.app` first -> read `Info.plist` `CFBundleShortVersionString` (NOT `antigravity-ide --version`!) -> `OK <ver>`. If absent: `brew install --cask antigravity-ide`, verify `.app`. | Check `winget list --exact --id Google.AntigravityIDE`. If absent: `winget install --exact --id Google.AntigravityIDE --source winget --accept-package-agreements --accept-source-agreements`. | `write_action` pointing to `https://antigravity.google/download/?os=linux` (`evaluating`; never legacy APT). | `write_environment_skip "antigravity ide"` -> `OK n/a (<environment>)` (or `OK n/a (headless)` on local headless Linux). |

### 8.3 Follow-Ups & Pending Verifications

- **Dotprofile counterpart:** Add `| Antigravity CLI | \`agy\` |` row adjacent to `Claude Code` in `<userRepoPath>/claude/CLAUDE.md` (not modified in the `aitools` repo PR).
- **Platform trials (before lifting yellow flags):** Live Windows 11 run of `setup-antigravity.ps1` (verify `%LOCALAPPDATA%\agy\bin\agy.exe` and WinGet user-scope install paths) and Ubuntu 24.04/22.04 + `claude-code-web` runs of `setup-antigravity.sh` (verify headless keyring/`agy login --status` and Ubuntu Desktop `.tar.gz` vs `.deb`).
- **Yellow-flag 90-day review due:** `2027-03-10` (`@shared/rules/tool-evaluation.md`).
- **Future mission:** `setup-user-antigravity.sh/.ps1` for `~/.gemini/config/` harness fan-out (rules, skills, hooks, MCP).
