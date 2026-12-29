# Tool Evaluation: OpenCode CLI V2 (`anomalyco/opencode`)

## Intent

### Purpose

Record the formal `/tool-eval` evaluation, real-browser documentation
verification, cryptographic provenance checks, security advisory audit,
empirical 6-row Already-Installed Upgrade and Version-Transition Matrix, local
macOS audit, health-flag assessment, and Phase 2 hands-on trial commands for
OpenCode CLI V2 (`opencode`) across macOS, Windows 11, and Linux.

### Scope

Multi-platform evaluation of OpenCode CLI V2 (`anomalyco/opencode`) covering
official and community install channels, repository and package disambiguation,
V1-to-V2 breaking changes, shared background service and Desktop coexistence,
rerun upgrade behavior, and Phase 2 test and uninstall commands. Registry data
storage belongs in `/tool-registry`, operational tool behavior in `/tool-ops`,
and Phase 3–5 integration waits behind the Phase 2 Hard Stop in
`shared/rules/tool-lifecycle.md`.

### Audience

Parent mission `Me7bd-012-eval-codex-opencode-markdownlint`, Commander Jose for
the Phase 2 approve-or-reject decision, and the Wave 4 `/tool-adopt` delegate
implementing setup scripts after explicit approval.

## Evaluation Metadata

| Field | Value |
| --- | --- |
| Version | `v1.0` (`2026-12-29`) |
| Mission | `Me3a1-002-eval-opencode` (parent `Me7bd-012-eval-codex-opencode-markdownlint`) |
| Lifecycle Phase | Phase 1–2 Under Evaluation (**Phase 2 Hard Stop active**; zero integration code written) |
| Target Tool Slug | `opencode` (CLI/TUI V2; `opencode --version` -> `opencode v2.7.0`) |
| Latest Verified Release | `v2.7.0` (`2026-12-29T08:51:22Z`, `anomalyco/opencode`, MIT License) |
| Yellow-Flag Review Due | `2027-03-29` (90-day cadence per `shared/rules/tool-evaluation.md`) |

## 1. Executive Summary and Product Disambiguation

OpenCode V2 (`anomalyco/opencode`) is an open-source, MIT-licensed AI coding
agent available as a terminal CLI/TUI (`opencode`), a desktop application
(`OpenCode.app` / `opencode-desktop`), a web client (`opencode pair`), and an
SDK (`@opencode/client`). This evaluation scopes the **OpenCode V2 CLI
(`opencode`)** for adoption as a managed CLI tool in `aitools` while
documenting its shared-server coexistence with OpenCode Desktop.

### 1.1 Recommended Channels Per Platform (Subject to Phase 2 Approval)

| Platform / Environment | Preferred Method | Install Command | Rerun Upgrade Command | Status |
| --- | --- | --- | --- | --- |
| macOS (`local`, ARM64 / Intel) | Official Homebrew Tap (`homebrew-tap`) | `brew install anomalyco/tap/opencode-v2` | `brew upgrade anomalyco/tap/opencode-v2` | `evaluating` (Phase 2) |
| Windows 11 (`local`, x64 / ARM64) | Official npm (`npm`) | `npm install -g @opencode/cli@latest` | `npm install -g @opencode/cli@latest` (or `opencode upgrade`) | `evaluating` (`# UNVERIFIED` on live Windows) |
| Linux Ubuntu 24.04 / 22.04 (`local`, `claude-code-web`, `cursor-cloud`) | Official native script (`curl`) | `curl -fsSL https://opencode.ai/v2/install \| bash -s -- --no-modify-path` | `opencode upgrade` (or re-run V2 `curl` script with `--no-modify-path`) | `evaluating` (`# UNVERIFIED` on live Linux) |

### 1.2 Repository, Package, and Surface Disambiguation

Multiple repositories, legacy V1 packages, and product surfaces share the
`opencode` name. Setup scripts and operators must distinguish them strictly:

| Artifact | Owner / Origin | Version (`2026-12-29`) | Role and Verdict |
| --- | --- | --- | --- |
| `github.com/anomalyco/opencode` | Anomaly (`anomalyco`, formerly `sst/opencode`) | `v2.7.0` | **Canonical upstream V2 source** (`237,608` stars, MIT, active). `sst/opencode` redirects here. |
| `anomalyco/tap/opencode-v2` | Anomaly (`anomalyco/homebrew-tap`, `opencode-v2.rb`) | `2.7.0` | **Official V2 Homebrew formula** (recommended by upstream; zero lag; `conflicts_with "opencode"`). |
| `Homebrew/homebrew-core` `opencode` | Homebrew Core (`Formula/o/opencode.rb`) | `2.5.1` (`2026-12-09`) | **Lagging core formula** (20 days behind `2.7.0`; builds from source with `bun`/`rust`/`zig@0.16`/`ghostty`; no Intel macOS bottle). |
| `anomalyco/tap/opencode` | Anomaly (`anomalyco/homebrew-tap`, `opencode.rb`) | `1.19.6` (`2026-11-17`) | **Legacy V1 formula — DO NOT USE.** Frozen at V1; conflicts with `opencode-v2`. |
| `@opencode/cli` (npm) | Anomaly (`thdxr`, `927,036` weekly downloads) | `2.7.0` | **Official V2 npm package**; installs native platform binary via `postinstall.mjs` and exposes `opencode` + `opencode2`. |
| `opencode-ai` (npm) | Anomaly (`thdxr`, `3.62M` weekly downloads) | `1.19.6` (`2026-11-17`) | **Legacy V1 npm package — DO NOT USE.** Collides with `@opencode/cli` on `bin/opencode` (`EEXIST`). |
| `github.com/opencode-ai/opencode` | Legacy Go project (`opencode-ai`) | Archived (`2025-09-18`) | **Archived unrelated legacy Go CLI — HARD BLOCK / DO NOT USE.** |
| `OpenCode.app` / `opencode-desktop` | Anomaly (`ai.opencode.desktop`) | `2.7.0` (`2.6.7` on `nobul-mac`) | **Separate Desktop GUI app** (bundles internal `opencode-cli`; built-in `ocpatch-v1` auto-updater; out of scope for `tools.opencode` CLI entry). |
| `opencode-native` (`cli-rs-v0.1.0-preview.10`) | Anomaly (`packages/cli-rs`) | `0.1.0-preview.10` | **Pre-release Rust TUI client** (uses the same server; experimental preview, out of scope). |

### 1.3 CLI vs Desktop and Shared Background Server Architecture

OpenCode V2 uses a **client-server architecture** (`https://opencode.ai/docs/cli/`
and `https://opencode.ai/docs/troubleshooting/`):

1. By default, every local OpenCode client — standalone CLI (`opencode`),
   minimal CLI (`opencode mini`), web UI (`opencode pair`), and Desktop
   (`OpenCode.app`) — connects to **one shared user-account background server**
   (`opencode serve --service` / `opencode-cli serve --service`).
2. The shared server registers its endpoint in
   `~/.local/state/opencode/service.json`, stores service config in
   `~/.config/opencode/service.json`, and owns the SQLite database at
   `~/.local/share/opencode/opencode.db` (sessions, saved provider credentials,
   permissions, and tool execution).
3. On `nobul-mac`, `OpenCode.app` (`2.6.7`) installs no CLI binary onto `PATH`.
   It bundles `/Applications/OpenCode.app/Contents/Resources/opencode-cli` and
   extracts a versioned copy into
   `~/Library/Application Support/rune-opencode.stable/cli/` to run the shared
   daemon.
4. **Critical upgrade caveat:** Per `https://opencode.ai/docs/config/`
   ("Updates"), *"Automatic installation does not restart a running server.
   Restart it manually to activate the installed update."* After upgrading the
   CLI binary, users must run `opencode service restart` (or pass
   `--standalone` for an isolated per-invocation server) so active sessions use
   the new server binary. Because restarting the shared service affects an open
   `OpenCode.app` session, setup scripts must **never** silently kill the live
   daemon without notice.

## 2. Sources Consulted (Real-Browser Verification)

Every upstream web documentation page was read directly in a real Chrome
browser via `chrome-devtools-mcp` (`pageId: 33`) per
`shared/rules/web-sources.md` and the Install Command Verification Gate in
`shared/rules/tool-lifecycle.md`. All nine install tabs on
`https://opencode.ai/docs` were clicked and read verbatim.

| # | Source URL / Artifact | Accessed | Verified Content |
| --- | --- | --- | --- |
| 1 | `https://github.com/anomalyco/opencode` | `2026-12-29` | README install matrix, V2 tap recommendation, Desktop table, release `v2.7.0`, security tab count (`4`) |
| 2 | `https://opencode.ai/docs` | `2026-12-29` | All 9 CLI tabs (`curl`, `homebrew`, `npm`, `bun`, `pnpm`, `yarn`, `vite+`, `aur`, `mise`), verbatim `"Windows package managers are not supported."`, CPU requirements (`SSE4.2`, `POPCNT`, macOS `AVX`, `AVX2` baseline), direct download URLs |
| 3 | `https://opencode.ai/docs/cli/` | `2026-12-29` | `opencode`, `opencode run`, `opencode mini`, shared background service, `--standalone`, `opencode debug paths`, `opencode uninstall` |
| 4 | `https://opencode.ai/docs/migrate-v1/` | `2026-12-29` | V1-to-V2 breaking changes (plugins, server API, `cli.json`, `external_directory` default allow, LSP removal, `CLAUDE.md` ambient fallback, V1 removal requirement) |
| 5 | `https://opencode.ai/docs/config/` | `2026-12-29` | Config precedence (system/MDM/registry, global `~/.config/opencode/opencode.json(c)`, project), `update` policy (`notify` default), server non-restart on update |
| 6 | `https://opencode.ai/docs/cli/config/` | `2026-12-29` | Global `~/.config/opencode/cli.json` schema and one-time V1 `tui.json` migration |
| 7 | `https://opencode.ai/docs/cli/providers/` | `2026-12-29` | Auth flows (`opencode auth login`, `auth list`, `auth switch`, `auth logout`, `/connect`, env vars, ambient cloud/Claude Agent credentials, SQLite storage) |
| 8 | `https://opencode.ai/docs/troubleshooting/` | `2026-12-29` | `opencode service status/restart/stop/start`, `service.json`, `opencode.db`, log paths, `SIGILL` CPU diagnostics |
| 9 | `https://opencode.ai/v2/install` and `https://opencode.ai/install` | `2026-12-29` | Full verbatim bash installer source (`opencode.ai/install` redirects to `dev/install`, identical to `/v2/install`); `--version`, `--no-modify-path`, hardcoded `$HOME/.opencode/bin`, `opencode2` shim, absence of tarball checksum verification |
| 10 | `https://opencode.ai/download` (`-> /product`) | `2026-12-29` | Product surfaces (Desktop, Terminal, Mobile, SDK) |
| 11 | `https://github.com/anomalyco/opencode/releases` | `2026-12-29` | GitHub Immutable Releases (`v2.7.0`, `25` assets, `SHA256SUMS`), `opencode-native` Rust TUI previews |
| 12 | `https://github.com/anomalyco/opencode/security/advisories` | `2026-12-29` | All 4 published advisories (`GHSA-6rrh-crf8-pfvx`, `GHSA-632h-h47v-g4x4`, `GHSA-c83v-7274-4vgp`, `GHSA-vxw4-wv6m-9hhh`) |
| 13 | `https://formulae.brew.sh/formula/opencode` and `cask/opencode-desktop` | `2026-12-29` | Core formula lag (`2.5.1`), no Intel macOS bottle, 365d analytics (`433,731` installs); desktop cask `2.7.0` (`145,960` installs) |
| 14 | `https://community.chocolatey.org/packages/opencode` | `2026-12-29` | Community package (`2.7.0`, sole maintainer `itsrainingmani`, explicit non-endorsement disclaimer) |
| 15 | Upstream APIs & source (`gh api`, `npm view`, `opencode.ai/update/api/`) | `2026-12-29` | `anomalyco/homebrew-tap` (`opencode-v2.rb`, `opencode.rb`), `Homebrew/homebrew-core` `opencode.rb`, `microsoft/winget-pkgs` `Anomaly.OpenCode` (`2.7.0`) and `Anomaly.OpenCode.Desktop` (`2.6.7`), `ScoopInstaller/Main` `opencode.json`, `packages/cli/src/services/updater.ts`, `packages/cli/src/commands/handlers/upgrade.ts`, `packages/cli/script/postinstall.mjs` |
| 16 | Local `nobul-mac` audit & isolated matrix tests (`Darwin arm64`) | `2026-12-29` | Read-only audit of `OpenCode.app` `2.6.7`, live `opencode-cli serve --service`, `auth list` schema, plus isolated `/private/tmp` 6-row upgrade matrix trials |

## 3. Method Catalog, Ranked Evaluation, and Selection

### 3.1 Catalog of Available Install Methods

| Method | Platform(s) | Verbatim Command / Source | Officially Endorsed? | Elevation | Checksum / Integrity | Latest Version Lag (`2026-12-29`) | Built-in Upgrade Path |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Homebrew official tap** (`homebrew-tap`) | macOS, Linux (Homebrew) | `brew install anomalyco/tap/opencode-v2` | **Yes** (`opencode.ai/docs` tab #2; README `recommended, always up to date`) | None | **SHA-256** (matches `SHA256SUMS` bit-for-bit) | None (`2.7.0`) | `brew upgrade anomalyco/tap/opencode-v2` (and `opencode upgrade`) |
| **Native curl script** (`curl`) | macOS, Linux, Windows Git Bash | `curl -fsSL https://opencode.ai/v2/install \| bash` | **Yes** (`opencode.ai/docs` tab #1; README `# YOLO`) | None | **None** (HTTPS transport only; downloads npm `.tgz` without hash check) | None (`2.7.0`) | `opencode upgrade` (re-invokes `/v2/install --version <v> --no-modify-path`) |
| **npm global** (`npm`) | macOS, Windows 11, Linux | `npm install -g @opencode/cli` | **Yes** (`opencode.ai/docs` tab #3; README) | None (user prefix / Windows `%APPDATA%\npm`) | **SHA-512** (npm registry integrity for `@opencode/cli` + platform optionalDep) | None (`2.7.0`) | `npm install -g @opencode/cli@latest` or `opencode upgrade` |
| **Bun / pnpm / Yarn / Vite+** | macOS, Windows 11, Linux | `bun install -g --trust @opencode/cli`; `pnpm add -g --allow-build=@opencode/cli @opencode/cli`; `yarn global add @opencode/cli`; `vp install -g @opencode/cli` | Yes (`opencode.ai/docs` tabs #4–#7) | None | Registry integrity | None (`2.7.0`) | Package manager upgrade or `opencode upgrade` (not managed runtimes in `aitools`) |
| **mise** (`mise`) | macOS, Windows 11, Linux | `mise use -g opencode` (requires `mise >= 2026.10.9`; older installs V1) | Yes (`opencode.ai/docs` tab #9) | None | Checksum via mise | None (`2.7.0`) | `mise upgrade opencode` (`mise` not managed by `aitools`) |
| **Homebrew Core** (`homebrew-core`) | macOS (ARM64 bottle only), Linux | `brew install opencode` | Secondary (README `updated less`; omitted from `opencode.ai/docs` tab) | None | SHA-256 bottle/source | **20 days behind (`2.5.1`)** | `brew upgrade opencode` (slow source build on Intel macOS) |
| **Standalone ZIP / tarball** | macOS, Windows 11, Linux | Direct archive from `https://opencode.ai/update/api/latest/cli/opencode/...` | Yes (fallback link on `opencode.ai/docs`) | None | Published in API + `SHA256SUMS` (manual verify) | None (`2.7.0`) | **None** (`opencode upgrade` exits `1`: method undetected) |
| **WinGet** (`winget`) | Windows 11 | `winget install --exact --id Anomaly.OpenCode --source winget` | **No** (`opencode.ai/docs`: `"Windows package managers are not supported."`) | None (`portable`) | SHA-256 (matches `SHA256SUMS`) | Current (`2.7.0`), history of skipped versions (`2.6.0`–`2.6.4`, `2.6.6`) | `winget upgrade Anomaly.OpenCode` (no `x64-baseline` build; community-maintained by `LWWZH` / `pkgscout-bot`) |
| **Scoop** (`scoop`) | Windows 11 | `scoop install opencode` (`ScoopInstaller/Main`) | **No** (`opencode.ai/docs`: unsupported) | None | SHA-256 | Current (`2.7.0`) | `scoop update opencode` (sets `OPENCODE_DISABLE_AUTOUPDATE=true`; `scoop` not managed by `aitools`) |
| **Chocolatey** (`choco`) | Windows 11 | `choco install opencode` | **No** (explicit non-endorsement disclaimer) | **Admin** | Checksum | Current (`2.7.0`) | `choco upgrade opencode` (sole community maintainer `itsrainingmani`; `choco` not managed) |
| **AUR / pacman** | Arch Linux | `sudo pacman -S opencode` / `paru -S opencode-beta` | Yes (`opencode.ai/docs` tab #8, Arch only) | `sudo` | Arch PKGBUILD | N/A | **Unsupported OS** (`aitools` Linux = Ubuntu 24.04 & 22.04 per `reference/cross-platform-detail.md`) |
| **Docker** | Any OS with Docker | `ghcr.io/anomalyco/opencode:2.7.0` | Yes (server container only) | Docker daemon | OCI digest | Current | Pull newer versioned tag (not a local host CLI binary) |

### 3.2 Ranked Evaluation Against `shared/rules/tool-evaluation.md` (#1–#8)

Evaluation principles apply strictly in ranked order: (1) Official endorsement,
(2) Verified provenance and security, (3) Latest stable version, (4)
Cross-platform delivery, (5) Same upstream distribution across platforms, (6)
Automation and deployment, (7) Maintenance health, (8) Build time.

1. **Official endorsement (#1):** `curl` (`/v2/install`), `homebrew-tap`
   (`anomalyco/tap/opencode-v2`), and `npm` (`@opencode/cli`) are all first-class
   tabs on `https://opencode.ai/docs`. WinGet, Scoop, and Chocolatey fail #1
   outright because official docs explicitly state `"Windows package managers
   are not supported."` Homebrew Core (`opencode`) is omitted from the docs
   tab and marked `updated less` in the README.
2. **Verified provenance and security (#2):** `anomalyco/tap/opencode-v2`
   (pinned SHA-256 verified by Homebrew) and `@opencode/cli` (npm SHA-512
   integrity) both enforce cryptographic verification before execution. By
   contrast, `https://opencode.ai/v2/install` downloads npm tarballs over HTTPS
   with **no checksum verification**.
3. **Latest stable version (#3):** `homebrew-tap`, `curl`, and `npm` all ship
   `2.7.0` with zero lag (published by Anomaly's release workflow).
   `homebrew-core` fails #3 at `2.5.1` (20 days stale). Community WinGet
   `Anomaly.OpenCode` has skipped intermediate `2.6.x` releases.
4. **Cross-platform delivery (#4) and same upstream distribution (#5):** All
   three chosen channels deliver the **exact same prebuilt Anomaly binary**
   (`opencode v2.7.0`, verified `238,128,544` bytes on macOS arm64 across both
   the tap ZIP and the npm tarball extracted by `curl` and `npm`). No channel
   covers all three `aitools` OSes cleanly without trade-offs: Homebrew is
   macOS-only in `aitools`; `curl` is bash-only (would force an unapproved
   cross-language Git Bash call from PowerShell on Windows); and `npm -g` has
   known PATH isolation issues on macOS Claude Code and root-vs-user prefix
   elevation pitfalls on Ubuntu Linux.
5. **Automation and deployment (#6):**
   - **macOS (`anomalyco/tap/opencode-v2`):** Installs straight into
     `/opt/homebrew/bin/opencode` (or `/usr/local/bin/opencode` on Intel),
     already on `PATH` in every harness with zero dotfile edits; pulls in
     `depends_on "ripgrep"`; enforces `conflicts_with "opencode"` to prevent V1
     or stale-core shadowing; mirrors `powershell/tap/powershell` and
     `datadog-labs/pack/pup` in `/tool-registry`.
   - **Windows 11 (`npm install -g @opencode/cli@latest`):** Uses Node.js
     already installed at Step 6 of `scripts/aitools-install.ps1` (mirroring
     `vercel-cli` on Windows), runs natively in PowerShell with zero admin
     elevation, auto-selects `windows-x64`, `windows-x64-baseline` (AVX2 check
     via Win32 `IsProcessorFeaturePresent(40)`), or `windows-arm64` via
     `postinstall.mjs`, and supports `RetainedImage` lock-safe self-upgrades in
     `opencode upgrade`.
   - **Linux (`curl` V2 installer with `--no-modify-path`):** Zero `sudo`, zero
     Node prefix `EACCES`, works identically for non-root Ubuntu workstations
     and root cloud containers (`claude-code-web`, `cursor-cloud`), mirrors
     `claude-code` and `antigravity-cli`, auto-detects glibc/musl and
     AVX2/baseline, and preserves `opencode upgrade` method detection even when
     symlinked from `~/.local/bin/opencode` (verified empirically).
6. **Maintenance health (#7) and build time (#8):** All three selected methods
   deliver prebuilt binaries (install in 2–4 seconds; zero compilation) built
   and published automatically by `anomalyco/opencode` GitHub Actions CI.

## 4. Provenance, Security Advisories, and Homebrew Audit

### 4.1 Publisher, Codesign, and Checksum Verification

- **Repository and org:** `https://github.com/anomalyco/opencode`
  (`Organization: anomalyco`, name `Anomaly`, blog `https://anoma.ly`,
  `237,608` stars, `32,952` forks, MIT license, `10+` core contributors with
  `580`–`6,961` commits each, pushed `2026-12-29`). GitHub **Immutable
  Releases** are enabled on `v2.7.0`. GitHub API reports `is_verified: false`
  on the `anomalyco` org (disclosed as a yellow flag below).
- **Apple Developer ID codesigning (empirically verified `2026-12-29`):**
  - Downloaded `v2.7.0` macOS arm64 binary (`238,128,544` bytes):
    `Authority=Developer ID Application: Anomaly Innovations, Inc. (5NZ4Q7NXJ4)`,
    hardened runtime (`flags=0x10000(runtime)`), local `codesign` timestamp
    `2026-12-28 23:11:52`.
  - Local `/Applications/OpenCode.app` (`2.6.7`) and bundled `opencode-cli`:
    same `Anomaly Innovations, Inc. (5NZ4Q7NXJ4)` certificate, `spctl --assess`
    accepted (`Notarized Developer ID`, notarization ticket stapled).
- **SHA-256 bit-for-bit verification (`v2.7.0`):**

| Artifact | `anomalyco/tap/opencode-v2.rb` / Package | GitHub `v2.7.0` `SHA256SUMS` & Update API | Match |
| --- | --- | --- | --- |
| `opencode-darwin-arm64.zip` | `241b846a3008c6b5ca091f50d9cedcfcebd21b298d51e9b83c451bb2821a055c` | `241b846a3008c6b5ca091f50d9cedcfcebd21b298d51e9b83c451bb2821a055c` (also local download SHA-256 verified) | **Exact match** |
| `opencode-darwin-x64-baseline.zip` | `9bcce90660ab5f1e95e255d6f4fb7c4eaabfbd521fedd701e72d24b6bfa5c2bd` | `9bcce90660ab5f1e95e255d6f4fb7c4eaabfbd521fedd701e72d24b6bfa5c2bd` | **Exact match** |
| `opencode-linux-arm64.tar.gz` | `15ed34ebf68256a86b808ccbd99d32e9ab654186487c06d8199acb662edb498a` | `15ed34ebf68256a86b808ccbd99d32e9ab654186487c06d8199acb662edb498a` | **Exact match** |
| `opencode-linux-x64-baseline.tar.gz` | `da3079ad0a80fa2c4c751ac5a14e1d6f7877f2529cbc417a039fe563e7171c60` | `da3079ad0a80fa2c4c751ac5a14e1d6f7877f2529cbc417a039fe563e7171c60` | **Exact match** |
| `opencode-windows-x64.zip` (WinGet `Anomaly.OpenCode`) | `f4c6984bf4c2a1992ddaba521ffb6d2010928257b625a73c503f7f793c0dd7fa` | `f4c6984bf4c2a1992ddaba521ffb6d2010928257b625a73c503f7f793c0dd7fa` | **Exact match** |
| `opencode-windows-arm64.zip` (WinGet `Anomaly.OpenCode`) | `72c504b5b96a5bb300c0603dd97d223ebd289a9f48e38c0cd08755eca74b1b71` | `72c504b5b96a5bb300c0603dd97d223ebd289a9f48e38c0cd08755eca74b1b71` | **Exact match** |

### 4.2 Security Advisories and Threat Model Audit

All 4 published advisories on `anomalyco/opencode` (verified via Chrome on
`https://github.com/anomalyco/opencode/security/advisories` and `gh api`) are
**patched** well below `v2.7.0`. Zero unpatched advisories exist:

| Advisory | CVE | Severity | Published | Affected Package / Range | Patched In | Status at `v2.7.0` |
| --- | --- | --- | --- | --- | --- | --- |
| `GHSA-6rrh-crf8-pfvx` | `CVE-2026-154438` | High | `2026-12-12` | `@opencode/cli >= 2.0.0, < 2.2.6` (RCE via `/api/fs/read/`) | `2.2.6` | **Patched** (`minVersion: "2.2.6"` enforced) |
| `GHSA-632h-h47v-g4x4` | None | High | `2026-09-24` | `opencode-ai >= 1.14.30` (cross-site server upgrade npm install) | `1.18.22` | **Patched** (V1) |
| `GHSA-c83v-7274-4vgp` | `CVE-2026-22813` | Critical | `2026-01-12` | `opencode < 1.1.10` (web UI XSS to local command execution) | `1.1.10` | **Patched** (V1) |
| `GHSA-vxw4-wv6m-9hhh` | `CVE-2026-22812` | High | `2026-01-12` | `opencode-ai < 1.0.216` (unauthenticated HTTP server RCE) | `1.0.216` | **Patched** (V1) |

`SECURITY.md` explicitly states that OpenCode **does not sandbox** tool
execution (permission prompts are UX confirmations, not isolation) and that
opt-in server mode runs unauthenticated unless `OPENCODE_PASSWORD` /
`OPENCODE_SERVER_PASSWORD` is configured.

### 4.3 Homebrew Verification Checklist (`/tool-eval` Requirement)

| Check | `anomalyco/tap/opencode-v2` (Preferred on macOS) | `Homebrew/homebrew-core` `opencode` (Rejected) | `anomalyco/tap/opencode` (Legacy V1 — Rejected) |
| --- | --- | --- | --- |
| **Tap** | `anomalyco/homebrew-tap` (official vendor tap) | `Homebrew/homebrew-core` (Homebrew CI) | `anomalyco/homebrew-tap` (frozen V1) |
| **Maintainer** | Anomaly release CI (`github-actions[bot]`) | Homebrew team (`BrewTestBot`) | Legacy `opencode` GoReleaser bot (last commit `2026-11-17`) |
| **Version** | `2.7.0` (`2026-12-29T08:42:53Z`, zero lag) | `2.5.1` (`2026-12-09`, 20 days behind) | `1.19.6` (frozen V1) |
| **Source URL** | `https://opencode.ai/files/bin/2.7.0/opencode-<platform>.{zip,tar.gz}` | `https://github.com/anomalyco/opencode/archive/refs/tags/v2.5.1.tar.gz` | GitHub Release `v1.19.6` archives |
| **Checksum** | Pinned SHA-256 matching `SHA256SUMS` bit-for-bit across all 4 targets | Source tarball SHA-256 + ARM64/Linux bottle SHA-256s (no Intel macOS bottle) | V1 SHA-256s |
| **Build / Deps** | Prebuilt binary (`bin.install "opencode"`); runtime dep `ripgrep`; `conflicts_with "opencode"` | Builds from source with `bun`, `rust`, `zig@0.16`, and `ghostty` git checkout; runtime dep `ripgrep` | Prebuilt V1 binary; runtime dep `ripgrep` |
| **Analytics** | Tap analytics not published on `formulae.brew.sh` | `47,106` (30d) / `132,639` (90d) / `433,731` (365d); `433,554` explicit | Not published |

### 4.4 Hard Blocks and Yellow Flags Disclosure

**Hard Blocks:** **NONE** for `anomalyco/opencode` V2 `v2.7.0`. (Archived
`opencode-ai/opencode` is a hard block and excluded.)

**Yellow Flags to Disclose Before Phase 2 Approval:**

I suggest evaluating OpenCode CLI V2 (`opencode` `2.7.0`) via
`anomalyco/tap/opencode-v2` (macOS), `npm install -g @opencode/cli@latest`
(Windows 11), and `https://opencode.ai/v2/install --no-modify-path` (Linux),
but note the following yellow flags:

1. **Unverified GitHub org badge:** GitHub API reports `is_verified: false` on
   `anomalyco` (mitigated by notarized Apple Developer ID
   `Anomaly Innovations, Inc. (5NZ4Q7NXJ4)` and GitHub Immutable Releases).
2. **Vendor third-party Homebrew tap on macOS:** `anomalyco/tap/opencode-v2` is
   outside `homebrew-core` (necessary because `homebrew-core` `opencode` lags
   20 days at `2.5.1` and has no Intel macOS bottle; `anomalyco/tap/opencode`
   is frozen at V1 `1.19.6`).
3. **No tarball checksum check in Linux `curl` installer:**
   `https://opencode.ai/v2/install` downloads tarballs from `registry.npmjs.org`
   over HTTPS without verifying SHA-256/SHA-512 digests in the script. (Users
   requiring cryptographic verification on Linux can use `npm install -g
   @opencode/cli@latest` with a user-writable npm prefix.)
4. **Sole listed npm maintainer and `postinstall` script:** `@opencode/cli`
   lists a single npm maintainer (`thdxr <d@ironbay.co>`) despite 10+ active
   GitHub maintainers, and runs `postinstall.mjs` to place the native binary.
   On `npm 11.21.3`, bare `npm install -g @opencode/cli@latest` prints
   `npm warn install-scripts` recommending `--allow-scripts=@opencode/cli`
   (expected to become mandatory in `npm 12+`).
5. **Windows package managers explicitly unsupported upstream:** Official docs
   state `"Windows package managers are not supported."`, making `npm` the
   preferred Windows channel; live Windows 11 and Ubuntu Linux verification
   runs remain `# UNVERIFIED` until platform trials execute.
6. **Shared background daemon, Desktop coexistence, and no-sandbox model:**
   Upgrading the CLI binary does not restart the shared background service
   (`opencode service restart` is required), which on `nobul-mac` is currently
   hosted by `OpenCode.app` `2.6.7`. `SECURITY.md` notes no agent sandboxing,
   and V2 allows `external_directory` access by default unless restricted in
   `permissions`.
7. **V1-to-V2 breaking changes and binary collision:** V1 plugins and V1 server
   API clients do not run on V2, LSP support is removed, and legacy V1 packages
   (`opencode-ai` on npm, `anomalyco/tap/opencode` on Homebrew) collide on
   `opencode` (`EEXIST` / Homebrew conflict) unless uninstalled first.
8. **Recent V2 High-severity RCE advisory (now patched):** `CVE-2026-154438`
   (`GHSA-6rrh-crf8-pfvx`, `2026-12-12`) affected `2.0.0`–`2.2.5`; enforce
   `minVersion: "2.2.6"` and keep installs updated on every `aitools install`
   rerun.

## 5. Already-Installed Upgrade and Version-Transition Matrix

Verified `2026-12-29` on `Darwin arm64` (`macOS 27.0.1`, `node v26.15.0`,
`npm 11.21.3`, `brew 7.0.21`) from upstream source
(`packages/cli/src/services/updater.ts`,
`packages/cli/src/commands/handlers/upgrade.ts`,
`packages/cli/script/postinstall.mjs`, `https://opencode.ai/v2/install`,
`anomalyco/homebrew-tap/opencode-v2.rb`) **and** empirically inside a
canonicalized isolated temp environment (`/private/tmp/ait-eval-opencode-*`
with isolated `HOME`, `XDG_*`, `NPM_CONFIG_PREFIX`, `NPM_CONFIG_CACHE`,
`OPENCODE_DISABLE_AUTOUPDATE=1`). Before-and-after snapshots confirmed zero
writes to `/Users/new-jose` or `/opt/homebrew`.

**Upgrade policy:** Standard unpinned latest upgrade on every `aitools install`
rerun (no `# Upgrade-Policy:` exemption; `vendor-auto-update` applies only to
desktop GUI apps, not CLI tools, and `opencode` defaults to `"update": "notify"`
rather than silent auto-update).

| # | Scenario | Command(s) Tested / Verified | Observed Behavior and Pass Criteria |
| --- | --- | --- | --- |
| **1** | **Fresh install** | **macOS (read-only + archive verify):** `brew install anomalyco/tap/opencode-v2` (downloaded exact `opencode-darwin-arm64.zip`, verified SHA-256 `241b846a...`, valid `Anomaly Innovations, Inc.` codesign, `opencode --version` -> `opencode v2.7.0`). **Linux (`curl`, isolated):** `curl -fsSL https://opencode.ai/v2/install \| bash -s -- --no-modify-path`. **Windows (`npm`, isolated prefix):** `npm install -g @opencode/cli@latest`. | **PASS.** `curl` installs `$HOME/.opencode/bin/opencode` (`238,128,544` B, `opencode v2.7.0`) + `opencode2` shim with `0`-byte `.zshrc` (zero dotfile mutation); `npm` installs `<prefix>/bin/opencode` + `opencode2` (`added 2 packages in 3s`, `opencode v2.7.0`); Homebrew tap formula installs `bin.install "opencode"` to `$HOMEBREW_PREFIX/bin/opencode` with `depends_on "ripgrep"`. |
| **2** | **Already installed (outdated patch)** | **Linux (`curl`, isolated):** Seed `2.6.6` (`--version 2.6.6 --no-modify-path`), verify `opencode v2.6.6`, run `opencode upgrade`. **Windows (`npm`, isolated):** Seed `@opencode/cli@2.6.6`, test both `npm install -g @opencode/cli@latest` and `opencode upgrade`. **macOS (`brew`, source-verified):** `brew upgrade anomalyco/tap/opencode-v2` (also invoked by `opencode upgrade` when `realPath` matches `Cellar/opencode-v2`). | **PASS.** `curl` `opencode upgrade` detected `Using method: curl`, printed `From 2.6.6 → 2.7.0`, exited `0`, updated to `opencode v2.7.0`. `npm` advanced `2.6.6 -> 2.7.0` cleanly via both `npm install -g @opencode/cli@latest` (exit `0`) and `opencode upgrade` (`Using method: npm`, `From 2.6.6 → 2.7.0`, exit `0`, zero `install-scripts` warnings because `updater.ts` passes `--allow-scripts=@opencode/cli`). |
| **3** | **Already installed (older minor / major)** | **Older minor (`curl`, isolated):** Seed `2.5.1` -> `opencode upgrade` -> `opencode v2.7.0`. **Older major V1 -> V2 (`curl`, isolated):** Seed `1.19.6` (`opencode --version` prints bare `1.19.6`) -> re-run `/v2/install --no-modify-path` -> `opencode v2.7.0`. **Older major V1 -> V2 (`npm`, isolated):** Seed `opencode-ai@1.19.6` -> run `npm install -g @opencode/cli@latest` (failed `exit 1` with `EEXIST: file already exists: .../bin/opencode`) -> run `npm uninstall -g opencode-ai` then `npm install -g @opencode/cli@latest` -> `opencode v2.7.0`. **macOS (`brew`, formula-verified):** `opencode-v2.rb` sets `conflicts_with "opencode"`, so Wave 4 setup must `brew uninstall opencode` before `brew install anomalyco/tap/opencode-v2`. | **PASS.** Same-major minor transition (`2.5.1 -> 2.7.0`) upgrades in place via `opencode upgrade` (exit `0`). V1-to-V2 major transition (`1.19.6 -> 2.7.0`) replaces V1 cleanly via the V2 `curl` script, while package-managed V1 (`opencode-ai` npm, `anomalyco/tap/opencode` or `homebrew-core` `opencode`) **must be uninstalled first** to avoid `EEXIST` / formula conflict. Setup script version parsing must accept both bare `1.19.6` and `opencode v2.7.0`. |
| **4** | **Already installed (already latest)** | Re-run `opencode upgrade` on `2.7.0` (`curl` and `npm`), and re-run `npm install -g @opencode/cli@latest` on `2.7.0`. | **PASS.** `opencode upgrade` exits `0` cleanly with `OpenCode upgrade skipped: 2.7.0 is already installed` on both `curl` and `npm`. `npm install -g @opencode/cli@latest` exits `0` (`changed 2 packages in 2s`). `brew upgrade anomalyco/tap/opencode-v2` exits `0` when already latest (standard Homebrew behavior). |
| **5** | **Already installed (non-preferred channel)** | **Unmanaged standalone binary (isolated):** Run `opencode upgrade` on extracted `opencode-darwin-arm64.zip` outside `~/.opencode/bin`, `Cellar/`, or `node_modules/`. **Symlinked Linux binary (isolated):** Symlink `~/.local/bin/opencode -> ~/.opencode/bin/opencode` and run `opencode upgrade`. **Channel shadowing analysis:** Desktop bundled `/Applications/OpenCode.app/Contents/Resources/opencode-cli` (not on PATH), lagging `homebrew-core` `opencode` (`2.5.1`), legacy `anomalyco/tap/opencode` (`1.19.6`), legacy npm `opencode-ai` (`1.19.6`), community WinGet `Anomaly.OpenCode` (`winget` portable). | **PASS.** Unmanaged binary exits `1` (`Could not detect the installation method. Pass --method to choose how to upgrade OpenCode.`), proving setup scripts must never rely on `opencode upgrade` alone without provenance checks. Symlinked `~/.local/bin/opencode -> ~/.opencode/bin/opencode` resolved `realPath()` cleanly (`Using method: curl`, exit `0`). Wave 4 setup scripts must detect and clean up/migrate non-preferred channels (`opencode-ai`, `homebrew-core` `opencode`, `anomalyco/tap/opencode`, macOS `~/.opencode/bin/opencode` shadowing Homebrew, Windows WinGet `Anomaly.OpenCode`) using install-first or explicit-uninstall-before-collision ordering. |
| **6** | **Minimum dependency / manager version** | Inspected `packages/cli/src/services/updater.ts`, `postinstall.mjs`, `opencode.ai/v2/install`, `opencode-v2.rb`, and `opencode.ai/docs`. | **PASS.** **macOS:** Homebrew (Step 1) + `ripgrep` (auto-installed by formula). **Linux:** `curl` + `tar` + x64 CPU with `SSE4.2` & `POPCNT` (or ARM64). **Windows 11:** Node.js `>= 22` + `npm` (Step 6; on `npm 11.21.3+`, passing `--allow-scripts=@opencode/cli` silences `npm warn install-scripts` and prepares for `npm 12+`; note `npm < 11` may reject unknown flags, so Wave 4 `setup-opencode` should check `npm --version` before adding `--allow-scripts` or use `opencode upgrade` after initial install). Alternative `mise` requires `mise >= 2026.10.9`. Minimum safe OpenCode version: `2.2.6` (`CVE-2026-154438`). |

## 6. V1-to-V2 Changes, Configuration, and Authentication

### 6.1 Key V1-to-V2 Breaking Changes (`https://opencode.ai/docs/migrate-v1/`)

- **Three intentional breaking changes:** (1) V1 plugin implementations do not
  run in V2 (new plugin API); (2) server API and clients use new V2 contracts
  (`@opencode/client`; `OPENCODE_SERVER_USERNAME` removed, username is always
  `opencode`, password set via `OPENCODE_PASSWORD` or
  `OPENCODE_SERVER_PASSWORD`); (3) terminal client settings move from layered
  `tui.json(c)` to one global `~/.config/opencode/cli.json` (auto-migrated once
  from global `tui.json` + `kv.json`).
- **Behavioral and security defaults:** V2 allows `external_directory` by
  default (V1 asked); V2 accepts `lsp` config for compatibility but does not
  run LSP servers or expose LSP tools; `opencode --version` changed from bare
  `1.19.6` to `opencode v2.7.0`.
- **Instruction file interoperability with `aitools`:** V2 reads
  `~/.config/opencode/AGENTS.md` and falls back automatically to
  `~/.claude/CLAUDE.md` when global `AGENTS.md` is absent (disable with
  `OPENCODE_DISABLE_CLAUDE_CODE` or `OPENCODE_DISABLE_CLAUDE_CODE_PROMPT`).

### 6.2 Authentication and Post-Install Verification

OpenCode includes free built-in models out of the box and supports 75+ LLM
providers via API keys, OAuth, command auth, environment variables, and ambient
credentials (AWS Bedrock, Google Vertex ADC, Azure CLI, and Claude Agent using
`claude auth login`).

- **Interactive login:** `opencode auth login` (or `/connect` in TUI).
- **Read-only status check:** `opencode auth list --format json` — empirically
  verified `2026-12-29` on `nobul-mac` (`2.6.7`): exits `0` and returns a JSON
  array of integration objects (`id`, `name`, `connections`) without printing
  secrets (`opencode auth export` prints secrets and must never be called in
  setup or check scripts).
- **Credential storage:** SQLite database at `~/.local/share/opencode/opencode.db`
  (located via `opencode debug paths db`, which does not start a server).
- **Headless / cloud env vars:** Export the provider variable in your shell
  (e.g., `ANTHROPIC_API_KEY` or `OPENAI_API_KEY`) and run
  `opencode --standalone` (bash or PowerShell), or persist on the shared
  service via `opencode service set env <VAR> <VALUE>`.

## 7. Per-Platform Health Flags Assessment

Applied strictly against `/tool-eval` health flag criteria:

| Platform | Health Flag | Reasons |
| --- | --- | --- |
| **macOS** | **yellow** | Under Evaluation (Phase 2 Hard Stop — live `brew install anomalyco/tap/opencode-v2` awaits commander approval); vendor third-party tap rather than `homebrew-core`; GitHub org `anomalyco` has `is_verified: false`; shared background daemon currently hosted by Desktop `OpenCode.app` `2.6.7` requires manual `opencode service restart` after CLI upgrade. |
| **Windows 11** | **yellow** | Under Evaluation (Phase 2 Hard Stop); `lastVerifiedVersion: null` (`# UNVERIFIED` on live Windows 11 hardware); upstream docs explicitly do not support Windows package managers; preferred `npm` package `@opencode/cli` lists a sole npm maintainer (`thdxr`) and runs `postinstall.mjs` (`--allow-scripts` needed on `npm 11+/12+`). |
| **Linux** (`Ubuntu 24.04` / `22.04`, `claude-code-web`, `cursor-cloud`) | **yellow** | Under Evaluation (Phase 2 Hard Stop); `lastVerifiedVersion: null` (`# UNVERIFIED` on live Ubuntu / cloud containers); official `curl` installer `https://opencode.ai/v2/install` does not verify tarball checksums and hardcodes `$HOME/.opencode/bin`. |

Registry metadata is recorded via `/tool-registry` (entry `tools.opencode`, all
platforms `evaluating`).

## 8. Local Mac (`nobul-mac`) Verification Snapshot

Read-only audit performed `2026-12-29` on `Darwin arm64` (`macOS 27.0.1`, build
`26A434`):

- **CLI on `PATH`:** Neither `opencode` nor `opencode-cli` exists anywhere on
  `PATH` (`command -v opencode` -> not found; `~/.opencode` absent; zero
  Homebrew `opencode` formulae, casks, or taps installed; zero global npm or
  bun `opencode` packages installed).
- **Desktop app present:** `/Applications/OpenCode.app` (`CFBundleIdentifier`:
  `ai.opencode.desktop`, `CFBundleShortVersionString`: `2.6.7`, build `20607`),
  installed manually from `~/Downloads/opencode-desktop-mac-arm64.dmg`.
  `codesign -dvv` valid `Developer ID Application: Anomaly Innovations, Inc.
  (5NZ4Q7NXJ4)` with stapled notarization ticket; `spctl --assess -vv` accepted.
- **Bundled internal CLI:**
  `/Applications/OpenCode.app/Contents/Resources/opencode-cli` (`234,697,168`
  bytes, Mach-O arm64, SHA-256 `5fe800f0e69f...e4369d9`, signed `Anomaly
  Innovations, Inc.`, `--version` -> `opencode v2.6.7`).
- **Active background services:** `opencode-cli serve --service` running from
  `~/Library/Application Support/rune-opencode.stable/cli/2.6.7-arm64-5fe800f0e69f/`
  and listening at `http://127.0.0.1:49374` (`opencode service status`),
  alongside `~/.cache/opencode/bin/opencode-pty/0.6.1-.../opencode-pty daemon`.
- **User state and auth:** `~/.config/opencode/{opencode.json,service.json}`,
  `~/.local/share/opencode/opencode.db` (~70 MB), and
  `~/.local/state/opencode/service.json` exist. Read-only `opencode-cli auth
  list --format json` exited `0` with 4 connected integrations (`claude-agent`,
  `google`, `google-ai-plan`, `openai`; no secrets read or printed).

## 9. Phase 2 Hands-On Trial, Test, and Uninstall Commands (Hard Stop)

Per `shared/rules/tool-lifecycle.md` (Phase 2 Gate and Under Evaluation Guard),
**no setup scripts, installer steps, build pipeline entries, shell aliases, or
Managed CLI Tools rows have been created**. After Commander Jose reviews the
yellow flags in Section 4.4 and runs the hands-on trial commands below, an
explicit approve-or-reject verdict unlocks Wave 4 `/tool-adopt` (or triggers
clean uninstall and removal of the `"evaluating"` entry from `/tool-registry`).

### 9.1 macOS (bash — Preferred: Official Homebrew Tap)

Install, verify, test idempotent upgrade, and (if rejected) uninstall:

```bash
# 1. Install via official Anomaly Homebrew tap (V2)
brew install anomalyco/tap/opencode-v2

# 2. Verify PATH resolution, version, paths, service, and auth (read-only)
command -v opencode
opencode --version
opencode debug paths
opencode service status
opencode auth list --format json
opencode run --help

# 3. Verify rerun upgrade idempotency (and optional daemon restart note)
brew upgrade anomalyco/tap/opencode-v2
# Note: if OpenCode Desktop (2.6.7) is hosting the shared server, run
# `opencode service restart` when ready to switch the daemon to 2.7.0.

# 4. Uninstall cleanly if Phase 2 is rejected (preserves Desktop & user data)
brew uninstall anomalyco/tap/opencode-v2
brew untap anomalyco/tap
```

### 9.2 Linux Ubuntu / Cloud (bash — Native `curl`, `# UNVERIFIED`)

Install with `--no-modify-path`, expose on `~/.local/bin`, verify, test
upgrade, and (if rejected) uninstall:

```bash
# 1. Install via official V2 script without mutating shell dotfiles
curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
mkdir -p "$HOME/.local/bin"
ln -sf "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode"

# 2. Verify PATH resolution, version, paths, and CLI help
command -v opencode
opencode --version
opencode debug paths
opencode run --help

# 3. Verify rerun upgrade idempotency
opencode upgrade

# 4. Uninstall cleanly if Phase 2 is rejected (keeps config/session data)
opencode uninstall --force
rm -f "$HOME/.local/bin/opencode"
rm -rf "$HOME/.opencode"
```

### 9.3 Windows 11 (PowerShell — Official npm, `# UNVERIFIED`)

Install via `@opencode/cli`, verify in native PowerShell, test rerun upgrade,
and (if rejected) uninstall:

```powershell
# 1. Remove legacy V1 npm package first if present (prevents EEXIST collision)
npm uninstall -g opencode-ai

# 2. Install V2 CLI via official npm package (Node.js >= 22 required)
# Note: on npm 11+, add --allow-scripts=@opencode/cli to silence script warnings
npm install -g @opencode/cli@latest

# 3. Verify PATH resolution, version, paths, and CLI help
(Get-Command opencode).Source
opencode --version
opencode debug paths
opencode auth list --format json
opencode run --help

# 4. Verify rerun upgrade idempotency
npm install -g @opencode/cli@latest
opencode upgrade

# 5. Uninstall cleanly if Phase 2 is rejected (keeps config/session data)
npm uninstall -g @opencode/cli
```

### 9.4 Future Wave 4 Adoption Notes (Blocked Pending Phase 2 Approval)

Once Commander Jose explicitly approves Phase 2:

1. Create cross-platform setup scripts (`scripts/setup-<tool>.sh` and `.ps1`)
   implementing the 6-row rerun upgrade matrix above, including V1 cleanup
   (`opencode-ai` on npm; `anomalyco/tap/opencode` and lagging `homebrew-core`
   `opencode` on Homebrew), non-preferred channel warnings, `npm`
   `--allow-scripts=@opencode/cli` version handling, non-destructive daemon
   restart guidance when `opencode service status` runs an older version, and
   read-only auth checking via `opencode auth list --format json`.
2. Promote `tools.opencode` in `/tool-registry` from `evaluating` to
   `approved` / `supported` per verified platform, wire into
   `scripts/aitools-install.sh` / `.ps1` (after Homebrew Step 1 and Node.js
   Step 6, adjacent to Claude Code / Antigravity) and `scripts/build-deploy.sh`,
   and add the Managed CLI Tools row to `shared/claude-shared.md` and the
   dotprofile template.
