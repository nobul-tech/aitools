# Tool Evaluation: markdownlint-cli2 (Multi-Platform Global CLI)

## Intent

### Purpose

Record the formal `/tool-eval` evaluation, provenance verification, live
security audit, empirically verified 6-row Already-Installed Upgrade and
Version-Transition Matrix, health-flag assessment, and Phase 2 test contract
for managing `markdownlint-cli2` as a global CLI across macOS, Windows 11, and
Linux.

### Scope

Upstream method discovery, ranked evaluation against the eight tool-evaluation
principles, Homebrew formula and npm tarball provenance checks, transitive
advisory verification, isolated upgrade-matrix testing, CLI version-check
semantics, local macOS audit, and Phase 2 trial and uninstall commands.

### Audience

Commander Jose (making the Phase 2 go/no-go decision), parent mission
`Me7bd-012-eval-codex-opencode-markdownlint` (integrating the `/tool-registry`
entry), and Wave 4 `/tool-adopt` implementers authoring setup scripts after
Phase 2 approval.

- **Version:** v1.0 (2026-12-29)
- **Mission:** `Me3a1-003-eval-markdownlint-cli2` (delegated by
  `Me7bd-012-eval-codex-opencode-markdownlint`)
- **Lifecycle Phase:** Phase 1 Complete — **Phase 2 Hard Stop** (`evaluating`
  on all platforms; zero setup scripts, installer steps, build-pipeline blocks,
  shell aliases, or Managed CLI Tools rows created)
- **Registry Record:** Tracked via `/tool-registry` (`markdownlint-cli2`)

## 1. Executive Summary and Recommendation

`markdownlint-cli2` (`DavidAnson/markdownlint-cli2`, latest stable `0.25.0`,
published `2026-12-18`) is a pure-JavaScript, configuration-based CommonMark
and GitHub Flavored Markdown linter CLI built on the `markdownlint` engine
(`0.42.2`). Unlike application repositories such as `viewsesh` that pin
`markdownlint-cli2` in a repository `package.json`, `aitools` has no
`package.json` and prohibits package runners (`npx`, `bunx`, `npm exec`) under
the Managed CLI Tools policy. Managing `markdownlint-cli2` as a global CLI lets
every repository, hook, and agent run `markdownlint-cli2` directly across all
supported platforms and hosted Linux environments.

### Recommended Delivery Methods

| Platform / Environment | Preferred Method | Install Command | Upgrade Command | Status |
| --- | --- | --- | --- | --- |
| macOS (`local`) | `homebrew` | `brew install markdownlint-cli2` | `brew upgrade markdownlint-cli2` | `evaluating` |
| Windows 11 (`local`) | `npm` | `npm install -g markdownlint-cli2@latest` | `npm install -g markdownlint-cli2@latest` | `evaluating` |
| Linux Ubuntu 24.04 / 22.04 (`local`, `claude-code-web`, `cursor-cloud`) | `npm` | `npm install -g markdownlint-cli2@latest` | `npm install -g markdownlint-cli2@latest` | `evaluating` |

### Why Homebrew on macOS and Global npm on Windows and Linux

- **macOS (`homebrew` preferred, `npm` alternative):** Both
  `npm install markdownlint-cli2 --global` and
  `brew install markdownlint-cli2` appear verbatim in the upstream README
  `Install` section and deliver the exact same npm tarball (verified bit-exact
  SHA-256). Homebrew wins on macOS for Principle #6 (Automation and
  deployment): `scripts/setup-user-shell.sh` guarantees `/opt/homebrew/bin`
  (Apple Silicon) or `/usr/local/bin` (Intel) on `PATH` across Claude Code,
  Antigravity, and Grok Build, avoiding custom `npm prefix -g` (`~/.npm-global`,
  `nvm`, `fnm`) and keg-only `node@22` PATH failures (matching `vercel-cli`
  precedent). The Homebrew formula declares `depends_on "node"` (unversioned
  Homebrew `node`, `>= 22`).
- **Alternative macOS option for Commander review:** If Commander Jose prefers
  a single package manager (`npm`) on all three OSes over Homebrew PATH
  isolation on macOS, `npm install -g markdownlint-cli2@latest` works
  identically on `nobul-mac` (where `npm prefix -g` is `/opt/homebrew`), with
  the trade-off that Macs using `nvm`/`fnm`/`~/.npm-global` or keg-only
  `node@22` lose guaranteed non-interactive PATH resolution.
- **Windows 11 and Linux (`npm` sole non-container CLI option):** Neither
  WinGet (`0` manifests), Scoop (`0` manifests), nor Ubuntu APT (`0`
  `markdownlint-cli2` packages; APT's `markdownlint` is the unrelated Ruby
  `mdl` gem) ships `markdownlint-cli2`, and Linuxbrew is `n/a` in `aitools`.
  Global `npm install -g markdownlint-cli2@latest` is the #1 official README
  method and requires only `Node.js >= 22`.

### Key Findings Affecting Wave 4 Adoption

1. **No `--version` flag (`--help` exits `2`):** `markdownlint-cli2` has no
   `--version` flag. Passing `--version` treats `--version` as a glob pattern;
   in a directory with `.markdownlint-cli2.jsonc` setting `noBanner: true` and
   `globs`, `--version` suppresses the banner, lints files, and exits `1`.
   `markdownlint-cli2 --help` ALWAYS prints
   `markdownlint-cli2 v0.25.0 (markdownlint v0.42.2)` on line 1, lints zero
   files, and exits `2`.
2. **macOS `/opt/homebrew/bin/markdownlint-cli2` collision:** Because
   Homebrew's `node` sets `npm prefix -g` to `/opt/homebrew`, BOTH Homebrew and
   `npm install -g` write `/opt/homebrew/bin/markdownlint-cli2`. Setup scripts
   MUST NOT check `[[ "$path" == /opt/homebrew/* ]]` to detect Homebrew
   ownership; check `brew list --formula markdownlint-cli2` and symlink targets
   (`../Cellar/markdownlint-cli2/` vs `../lib/node_modules/markdownlint-cli2/`).
3. **Transitive advisory update (`2026-12-29`):** The high `re2js` advisory
   (`GHSA-gg6h-894w-4m9c`) seen on `0.24.0` is **resolved** in `0.25.0`
   (`markdownlint@0.42.2` pins `re2js@2.9.1`). One low-severity unreachable
   transitive advisory (`katex` `GHSA-238p-pmpm-9mq7`) remains via
   `micromark-extension-math@3.1.0`.

## 2. Sources Consulted (Real-Browser and Empirical Verification)

All live web documentation was read directly in Chrome via `chrome-devtools-mcp`
(`pageId: 34`) per `shared/rules/web-sources.md`. No `search_web` summary was
used for source-of-truth facts.
`https://www.npmjs.com/package/markdownlint-cli2` returned a Cloudflare
`"Just a moment..."` challenge; per policy, the challenge was not bypassed or
interacted with, and npm facts were verified via the official `npm view` CLI
and `https://api.npmjs.org/` JSON endpoints in Chrome.

| # | Source | Accessed (UTC) | Verification Method | What Was Verified |
| --- | --- | --- | --- | --- |
| S1 | <https://github.com/DavidAnson/markdownlint-cli2> | 2026-12-29 | Chrome `pageId: 34` | Official README install methods (`npm --global`, `--save-dev`, Docker, `brew install markdownlint-cli2`, GitHub Action, `pre-commit`), CLI syntax, flags (`--no-modules`), exit codes (`0`/`1`/`2`), MIT license, 60 tags, 1,526 commits |
| S2 | <https://raw.githubusercontent.com/DavidAnson/markdownlint-cli2/main/CHANGELOG.md> | 2026-12-29 | Chrome `pageId: 34` | Full release history through `0.25.0` (`--no-modules`, `overrides` `inherit`, ANSI stripping) and `0.23.0` (dropped Node 20) |
| S3 | <https://github.com/DavidAnson/markdownlint> | 2026-12-29 | Chrome `pageId: 34` | Engine README, CommonMark/GFM/micromark parser, rule list, related CLI ecosystem |
| S4 | <https://github.com/DavidAnson/markdownlint-cli2/security/advisories> and <https://github.com/DavidAnson/markdownlint/security/advisories> | 2026-12-29 | Chrome `pageId: 34` | Confirmed `"There aren't any published security advisories"` on both repositories |
| S5 | <https://formulae.brew.sh/formula/markdownlint-cli2> | 2026-12-29 | Chrome `pageId: 34` | Stable `0.25.0`, MIT license, `depends_on "node"` (`26.15.1`), analytics: `2,499` (30d) / `6,614` (90d) / `13,915` (365d), `0` build errors |
| S6 | <https://raw.githubusercontent.com/Homebrew/homebrew-core/HEAD/Formula/m/markdownlint-cli2.rb> | 2026-12-29 | Chrome `pageId: 34` | Formula Ruby source: npm tarball URL, `sha256`, `all` `:any_skip_relocation` bottle, `depends_on "node"`, `std_npm_args` build, smoke test |
| S7 | <https://packages.ubuntu.com/search?keywords=markdownlint> | 2026-12-29 | Chrome `pageId: 34` | Zero `markdownlint-cli2` APT packages across all Ubuntu suites; only Ruby `markdownlint` (`0.13.0-4` on `noble`) exists |
| S8 | <https://api.npmjs.org/downloads/point/last-week/markdownlint-cli2> and `.../markdownlint` | 2026-12-29 | Chrome `pageId: 34` | Weekly downloads (`2026-12-22` to `2026-12-28`): `3,224,939` (`markdownlint-cli2`) and `4,890,302` (`markdownlint`) |
| S9 | `npm view` (`markdownlint-cli2`, `markdownlint`, `markdownlint-cli`, `re2js`, `katex`, `micromark-extension-math`) and `brew info --json=v2 markdownlint-cli2` | 2026-12-29 | Local read-only CLI | Versions, timestamps, exact dependency pins, `engines.node >=22`, `maintainers`, `dist.signatures`, absence of `dist.attestations`, Homebrew bottle JSON |
| S10 | `gh api` (`DavidAnson/markdownlint-cli2`, `DavidAnson/markdownlint`, `Homebrew/homebrew-core`, `microsoft/winget-pkgs`, `ScoopInstaller/Main`, `ScoopInstaller/Extras`, `/advisories`, `lib/micromark-parse.mjs` at `v0.42.2`) | 2026-12-29 | Local read-only CLI | Stars (`1,014` / `6,487`), contributors (`DavidAnson` `750`, next human `4`), missing `SECURITY.md` (HTTP 404), `0` WinGet/Scoop hits, GHSA records, `markdownlint@0.42.2` math-only import |
| S11 | Isolated empirical verification in `/private/tmp/ait-eval-mdlint-20261229` | 2026-12-29 | Local isolated prefix | Bit-exact tarball SHA-256 verification, 6-row upgrade matrix, `--help` vs `--version` tests, `npm audit`, `npm audit signatures`, 89-package pure-JS tree scan, zero real-`HOME` mutation |

## 3. Method Catalog and Ranked Evaluation

### 3.1 Catalog of All Available Delivery Methods

| Method | Verbatim Command / Source | Official README? | macOS | Windows 11 | Linux (Ubuntu / Cloud) | Elevation | Upgrade Path | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Homebrew (`homebrew-core`)** | `brew install markdownlint-cli2` | Yes (README #4) | Yes (`/opt/homebrew/bin`) | n/a | n/a (Linuxbrew `n/a` in `aitools`) | None | `brew upgrade markdownlint-cli2` | **Preferred (macOS)** |
| **Global npm (`npm`)** | `npm install -g markdownlint-cli2@latest` (README: `npm install markdownlint-cli2 --global`) | Yes (README #1) | Yes (alternative) | Yes (`%APPDATA%\npm`) | Yes (requires writable npm prefix) | None (root or user prefix) | `npm install -g markdownlint-cli2@latest` | **Preferred (Windows 11, Linux); alternative (macOS)** |
| **Local npm devDependency** | `npm install markdownlint-cli2 --save-dev` | Yes (README #2) | Repo-local only | Repo-local only | Repo-local only | None | `package.json` bump | Not applicable (`aitools` has no `package.json` and bans `npx`) |
| **Docker image** | `docker pull davidanson/markdownlint-cli2` | Yes (README #3) | Needs Docker | Needs Docker | Needs Docker (absent in `claude-code-web`) | Daemon | `docker pull` | Non-preferred (Docker not a managed baseline) |
| **GitHub Action** | `DavidAnson/markdownlint-cli2-action@main` | Yes (README #5) | CI only | CI only | CI only | n/a | Action tag bump | Out of scope (CI only, not a local CLI) |
| **`pre-commit` framework hook** | `repo: https://github.com/DavidAnson/markdownlint-cli2` | Yes (README) | Needs `pre-commit` | Needs `pre-commit` | Needs `pre-commit` | None | `rev:` bump | Non-preferred (`aitools` uses Python/git hooks, not `pre-commit`) |
| **WinGet** | `microsoft/winget-pkgs` | No | n/a | **Not available (`0` hits)** | n/a | n/a | n/a | Unavailable |
| **Scoop** | `ScoopInstaller/Main` & `Extras` | No | n/a | **Not available (`0` hits)** | n/a | n/a | n/a | Unavailable |
| **Ubuntu APT** | `packages.ubuntu.com` | No | n/a | n/a | **Not available** (`markdownlint` is Ruby `mdl`) | `sudo` | n/a | Unavailable (do NOT install APT `markdownlint`) |
| **Alternative CLI: `markdownlint-cli`** | `npm install -g markdownlint-cli` (`igorshubovych/markdownlint-cli`, `0.50.1`) | Listed in engine README | Yes | Yes | Yes | None | `npm install -g markdownlint-cli@latest` | Rejected (range pin `~0.42.2`, no `.markdownlint-cli2.jsonc` or `overrides`, slower per-file config model) |

### 3.2 Ranking Against Evaluation Principles (#1–#8)

Evaluated in strict ranked order from `@shared/rules/tool-evaluation.md`:

1. **Official endorsement:** Both `npm install markdownlint-cli2 --global`
   (listed #1, published by `DavidAnson`) and `brew install markdownlint-cli2`
   (listed #4, official `Homebrew/homebrew-core`) are explicitly documented in
   the upstream README `Install` section.
2. **Verified provenance and security:** Both install the identical upstream
   npm tarball (`markdownlint-cli2-0.25.0.tgz`, SHA-256
   `285bb72b80822f3e15b62b4e30508b92b881105577ea2a4ecad6d6cbf9f53bd9`). Homebrew
   adds a formula `sha256` pin and GHCR bottle `sha256` (`all`); `npm` verifies
   npm registry ECDSA signatures (`88/88` verified) and SHA-512 integrity.
   Neither provides npm SLSA provenance attestations.
3. **Latest stable version:** `npm` delivers `0.25.0` immediately
   (`2026-12-18T05:35Z`); Homebrew `BrewTestBot` bumped `0.25.0` ~27 hours
   later (`2026-12-19T08:45Z`). Both are current at `0.25.0` on `2026-12-29`.
4. **Cross-platform delivery (don't rebuild what exists):** `npm` covers
   Windows 11, Ubuntu 24.04/22.04, `claude-code-web`, and `cursor-cloud` using
   the already-managed `Node.js` runtime; Homebrew covers macOS using the
   already-managed `brew` package manager (`scripts/setup-brew.sh`).
5. **Same upstream distribution across platforms:** 100% same upstream pure-JS
   npm tarball (`markdownlint-cli2-0.25.0.tgz`) on all three OSes. Using `npm`
   on macOS too would also unify the package manager across all three OSes;
   this trade-off is weighed under Principle #6 below.
6. **Automation and deployment:** On macOS, Homebrew provides deterministic
   `/opt/homebrew/bin/markdownlint-cli2` placement on the managed PATH block of
   `scripts/setup-user-shell.sh`, isolates the CLI from `nvm`/`fnm`/custom
   `~/.npm-global` prefixes (Claude Code issues `#5202`, `#3838`; `vercel-cli`
   precedent in `scripts/setup-vercelcli.sh`), and satisfies `engines.node >=22`
   via `depends_on "node"` even when Step 6 installed keg-only `node@22`. On
   Windows 11 and Linux, `npm install -g markdownlint-cli2@latest` automates
   both fresh install and rerun upgrades cleanly.
7. **Maintenance health:** Highly active — `1,014` stars (`6,487` engine),
   `3.22M` weekly npm downloads (`4.89M` engine), commits pushed `2026-12-29`,
   monthly releases, 100% branch/function/line coverage gate in CI, MIT
   license, `0` Homebrew build errors. Standing bus-factor yellow flag: sole
   human maintainer (`DavidAnson`).
8. **Build time:** Zero native compilation (`0` `.node` addons, `0` install
   scripts). Fresh isolated `npm install -g` completed in `1s`; rerun upgrade
   completed in `~0.33s`; Homebrew ships a pre-built `:any_skip_relocation`
   `all` bottle.

## 4. Provenance, Security, and Transitive Advisory Verification

### 4.1 Hard Blocks Check

Evaluated against `@reference/tool-evaluation-criteria.md`: **NONE**.

- **Publisher verification:** Canonical upstream author `DavidAnson` (author
  of `markdownlint`, `markdownlint-cli2`, and `vscode-markdownlint`), not a
  fork or typosquat. `npm view markdownlint-cli2 repository.url` resolves to
  `git+https://github.com/DavidAnson/markdownlint-cli2.git`.
- **Repository activity:** Last pushed `2026-12-29T19:12:23Z` (`markdownlint`
  pushed `2026-12-29T02:08:24Z`); latest release `0.25.0` on `2026-12-18`.
- **Direct security advisories:** `0` published GitHub advisories on
  `DavidAnson/markdownlint-cli2`, `DavidAnson/markdownlint`, or npm GHSA
  queries for `markdownlint-cli2` and `markdownlint` (verified in Chrome and
  via `gh api` on `2026-12-29`).
- **Permissions and install-time safety:** Pure-JS linter reading Markdown
  files on disk or stdin. Zero `preinstall`/`install`/`postinstall` scripts
  across all `89` installed packages (`88` dependencies + root); `0.25.0` adds
  `--no-modules` to block loading untrusted `.cjs`/`.mjs` config or custom-rule
  modules.

### 4.2 Yellow Flags Disclosure (Criteria Format)

Per `@reference/tool-evaluation-criteria.md`, disclose every yellow flag to
Commander Jose before Phase 2 approval:

> I'd suggest `markdownlint-cli2` (`0.25.0`) for this, but note:
>
> - Yellow flag: sole human maintainer on a personal GitHub account with no org
>   backing (`DavidAnson`: 750 commits vs next human 4; npm maintainer
>   `davidanson` only).
> - Yellow flag: no npm SLSA provenance attestation on
>   `markdownlint-cli2@0.25.0` or `markdownlint@0.42.2` (`dist.attestations`
>   absent; npm registry ECDSA signatures and Homebrew SHA-256 are present) and
>   no `SECURITY.md` in either repository (HTTP 404).
> - Yellow flag: one low-severity transitive npm advisory remains in `0.25.0`
>   (`katex@0.16.47`, `GHSA-238p-pmpm-9mq7` / `CVE-2026-103923`, pulled via
>   `micromark-extension-math@3.1.0`). Confirmed unreachable in
>   `markdownlint@0.42.2`, which imports only the `math` syntax parser and never
>   calls KaTeX HTML rendering; `npm audit` still exits `1` on these 4 low
>   propagated findings.
> - Yellow flag: macOS preferred package (`homebrew-core` formula
>   `markdownlint-cli2`) is maintained by the Homebrew team (`BrewTestBot`)
>   rather than `DavidAnson`, though explicitly listed in the upstream README
>   and verified bit-for-bit against the npm tarball SHA-256.
> - Yellow flag: live installs on macOS Homebrew (deferred to Phase 2 gate),
>   Windows 11, and Linux (Ubuntu 24.04/22.04 and cloud containers) are
>   `# UNVERIFIED` on target hardware (only isolated macOS npm-prefix tests have
>   run).
>
> Want to proceed, or should I look for alternatives?

### 4.3 Transitive Advisory Re-Verification (`2026-12-29`, `0.25.0`)

Live `npm audit` and `npm ls --all re2js katex markdownlint` ran on a clean
isolated install of `markdownlint-cli2@0.25.0` (`2026-12-29`):

| Advisory | Package Path in `0.25.0` | Severity | Fixed In | Status on `2026-12-29` |
| --- | --- | --- | --- | --- |
| `GHSA-gg6h-894w-4m9c` (`CVE-2026-116795`): quadratic-time DoS in `re2js` lookbehind | `markdownlint@0.42.2` -> `re2js@2.9.1` | High (CVSS 7.5) | `2.8.7` | **RESOLVED in `0.25.0`** (no override needed; `0` high/moderate/critical findings) |
| `GHSA-238p-pmpm-9mq7` (`CVE-2026-103923`): KaTeX prototype pollution trust bypass | `markdownlint@0.42.2` -> `micromark-extension-math@3.1.0` -> `katex@0.16.47` | Low (`CWE-807`) | `0.18.2` (latest `0.19.5`) | **Open (unreachable):** `micromark-extension-math@3.1.0` still depends on `katex: ^0.16.0`. Verified in `markdownlint@0.42.2` `lib/micromark-parse.mjs` (top-level ESM import): imports only `{ math }` (syntax parser), never `mathHtml` or `katex.renderToString`. Global CLI never renders KaTeX HTML. |

`npm audit signatures` on `0.25.0` exited `0`: `88 packages have verified
registry signatures; 7 packages have verified attestations` (`re2js@2.9.1` and
six other transitive deps carry SLSA provenance; `markdownlint-cli2` and
`markdownlint` do not). Full `node_modules` inspection confirmed `89` package
manifests, `0` install hooks, `0` `os`/`cpu`/`gypfile` restrictions, and `0`
`.node` or `binding.gyp` files. Record `minVersion: "0.25.0"` in
`/tool-registry` so managed installs require `--no-modules` and
`markdownlint@0.42.2` (resolving `GHSA-gg6h-894w-4m9c`).

### 4.4 Homebrew Verification Checklist (`/tool-eval` Requirement)

| Check | Verified Value (`2026-12-29`) | Status |
| --- | --- | --- |
| **Tap** | `Homebrew/homebrew-core` (`Formula/m/markdownlint-cli2.rb`, Homebrew CI) | Pass |
| **Maintainer** | Homebrew team (`BrewTestBot` autobump `5afd10da27` & bottle `7f2590b137` on `2026-12-19`, Michael Cho `fcf2907406` on `2026-12-10`); not `DavidAnson`, but explicitly listed in upstream README | Pass (yellow disclosure) |
| **Source URL** | `https://registry.npmjs.org/markdownlint-cli2/-/markdownlint-cli2-0.25.0.tgz` (exact official npm tarball) | Pass |
| **Checksum** | Formula `sha256` `285bb72b80822f3e15b62b4e30508b92b881105577ea2a4ecad6d6cbf9f53bd9` matches live `npm pack markdownlint-cli2@0.25.0` (32,162 B) SHA-256 **bit-for-bit** | Pass |
| **Build process** | `system "npm", "install", *std_npm_args` + `bin.install_symlink libexec.glob("bin/*")`; `depends_on "node"`; `allow_network_access! :build`; zero custom patches; single `:any_skip_relocation` `all` bottle (`9a856d4f...1272`) | Pass |
| **Analytics** | `formulae.brew.sh`: `2,499` (30d) / `6,614` (90d) / `13,915` (365d); `99.96%` explicit on-request installs; `0` build errors | Pass |

## 5. Already-Installed Upgrade and Version-Transition Matrix

Empirically verified `2026-12-29` on `nobul-mac` (`Darwin 27.0.0 arm64`,
`node v26.15.0`, `npm 11.21.3`) in canonicalized isolated directory
`/private/tmp/ait-eval-mdlint-20261229` (`HOME`, `NPM_CONFIG_PREFIX`,
`NPM_CONFIG_CACHE`, and `PATH` isolated). Before/after snapshots confirmed
`zero_real_home_mutation: true` (real `HOME`, `/opt/homebrew`, and
`npm list -g` completely untouched). Homebrew behavior verified read-only from
formula metadata and existing `scripts/setup-vercelcli.sh` contract (live
`brew install` deferred to Phase 2).

| # | Scenario | Command(s) Tested | Observed Behavior and Pass Criteria |
| --- | --- | --- | --- |
| **1** | **Fresh install** | Isolated npm: `npm install -g markdownlint-cli2@latest`; macOS Homebrew (read-only formula): `brew install markdownlint-cli2` | **PASS.** npm exited `0` (`added 88 packages in 1s`), symlinked `<prefix>/bin/markdownlint-cli2 -> ../lib/node_modules/markdownlint-cli2/markdownlint-cli2-bin.mjs`, resolved first via `which`, printed `markdownlint-cli2 v0.25.0 (markdownlint v0.42.2)` on `--help` (exit `2`), linted `bad.md` (exit `1`, MD041 + MD013) and `good.md` (exit `0`). Homebrew formula links `<brew-prefix>/bin/markdownlint-cli2`. |
| **2** | **Already installed (outdated patch)** | Seeded `0.24.1` (`markdownlint v0.42.1`) -> ran `npm install -g markdownlint-cli2@latest` (and tested `npm update -g markdownlint-cli2` and bare `npm install -g markdownlint-cli2`) | **PASS.** `npm install -g markdownlint-cli2@latest` exited `0` (`changed 88 packages in 329ms`) and upgraded cleanly to `v0.25.0 (markdownlint v0.42.2)`. (`npm update -g` and bare `npm install -g` also upgraded on npm `11.21.3`, but explicit `@latest` is required across npm major versions so older npm releases never stall on `0.x` semver ranges.) Homebrew: `brew upgrade markdownlint-cli2`. |
| **3** | **Already installed (older minor / major)** | Seeded `0.23.3` (`markdownlint v0.41.1`) -> ran `npm install -g markdownlint-cli2@latest` (and compared `npm update -g markdownlint-cli2`) | **PASS.** Replaced in-place to `v0.25.0 (markdownlint v0.42.2)` with exit `0` (`changed 88 packages in 355ms`); single global symlink updated in-place, zero stale side-by-side copies left behind. Homebrew `brew upgrade markdownlint-cli2` similarly relinks the single cellar symlink in-place. |
| **4** | **Already installed (already latest)** | Re-ran `npm install -g markdownlint-cli2@latest` on `0.25.0`; macOS Homebrew contract: `brew upgrade markdownlint-cli2` | **PASS.** npm exited `0` (`changed 88 packages in 325ms`, empty stderr), remained `v0.25.0 (markdownlint v0.42.2)`. Homebrew prints `Warning: markdownlint-cli2 0.25.0 already installed` and exits `0` (distinguished from errors via exit code + already-installed pattern, as in `scripts/setup-vercelcli.sh`). |
| **5** | **Already installed (non-preferred channel)** | Simulated earlier-PATH shadow binary (`v0.20.0`) + audited live `nobul-mac` `npm prefix -g` (`/opt/homebrew`) | **PASS (critical macOS trap uncovered).** Shadow binary earlier on `PATH` is detected when `command -v markdownlint-cli2` does not match the preferred target. **Critical finding:** On macOS with Homebrew `node`, `npm prefix -g` IS `/opt/homebrew`, so BOTH Homebrew and `npm -g` write `/opt/homebrew/bin/markdownlint-cli2`. Detecting Homebrew by path prefix (`[[ "$p" == /opt/homebrew/* ]]`) misclassifies `npm -g` as Homebrew and fails `brew link`! Wave 4 `setup-markdownlint-cli2.sh` MUST check `brew list --formula markdownlint-cli2` and `readlink` (`../Cellar/markdownlint-cli2/` vs `../lib/node_modules/markdownlint-cli2/`), run `npm uninstall -g markdownlint-cli2` if npm-owned at `/opt/homebrew/bin`, then run `brew install markdownlint-cli2` and verify `--help`. |
| **6** | **Minimum dependency / manager version** | Verified `engines.node` in `markdownlint-cli2@0.25.0` and `markdownlint@0.42.2`; checked `npm 11.21.3`, `Homebrew 7.0.21`, and `scripts/aitools-install.sh/.ps1` step ordering | **PASS.** `minManagerVersion`: `Node.js >= 22` (`engines.node: ">=22"`, raised from Node 20 in `0.23.0`) and `npm >= 7` (Windows/Linux; bundled with Node 22+), plus `Homebrew` on macOS (`depends_on "node"`). In `aitools-install`, `setup-markdownlint-cli2` MUST run after Step 1 (`brew`) and Step 6 (`Node.js`). On macOS, Homebrew's formula pulls unversioned `node` even if Step 6 installed keg-only `node@22`. On Linux/Windows, Wave 4 scripts must guard `node` major version `>= 22` and `npm` presence before invoking `npm install -g`. |

No `# Upgrade-Policy:` exception applies (`updatePolicy: null`); `aitools
install` upgrades `markdownlint-cli2` to the latest stable release on every
rerun.

## 6. CLI Version-Check Contract and Platform Gotchas

### 6.1 Empirical `--help` vs `--version` Trap (Wave 4 Requirement)

Testing `markdownlint-cli2@0.25.0` in both a clean directory and a directory
with `.markdownlint-cli2.jsonc` (`{"noBanner": true, "globs": ["bad.md"]}`)
proved that `--version` is **NOT** a supported CLI option:

| Invocation | Clean Directory | Directory with `noBanner: true` and `globs: ["bad.md"]` | Safe for Version Check? |
| --- | --- | --- | --- |
| `markdownlint-cli2 --version` | Exit `0`; prints banner + `Finding: --version` + `Linting: 0 files` | **Exit `1`; banner suppressed; lints `bad.md` and fails on MD041** | **NO — never use** |
| `markdownlint-cli2 --help` | **Exit `2`**; line 1 prints `markdownlint-cli2 v0.25.0 (markdownlint v0.42.2)` | **Exit `2`**; line 1 STILL prints `markdownlint-cli2 v0.25.0 (markdownlint v0.42.2)`, lints 0 files | **YES (handle exit `2`)** |

Canonical version extraction for Wave 4 setup scripts and `TOOL_CMDS`:

macOS / Linux (`bash`):

```bash
out=""
rc=0
out=$(markdownlint-cli2 --help 2>&1) || rc=$?
if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then
    ver=$(printf '%s\n' "$out" | perl -ne 'next if $done; if (/^markdownlint-cli2 v(\d+\.\d+\.\d+)/) { print "$1\n"; $done = 1 }')
fi
```

Windows (`powershell`):

```powershell
$out = & markdownlint-cli2 --help 2>&1 | Out-String
$rc = $LASTEXITCODE
if ($rc -eq 0 -or $rc -eq 2) {
    if ($out -match 'markdownlint-cli2 v(\d+\.\d+\.\d+)') {
        $ver = $Matches[1]
    }
}
```

### 6.2 Additional Cross-Platform Gotchas

- **Glob quoting:** Quote globs in double quotes on every shell and use `#`
  instead of `!` for negations (`markdownlint-cli2 "**/*.md" "#node_modules"`).
  Forward slash `/` works on all platforms.
- **Untrusted JS configs (`--no-modules`):** By default, `markdownlint-cli2`
  executes `.markdownlint-cli2.{cjs,mjs}` and `.markdownlint.{cjs,mjs}` files
  found in target directories. Pass `--no-modules` (added in `0.25.0`) when
  linting untrusted trees.
- **Ubuntu APT trap:** `apt install markdownlint` installs the unrelated Ruby
  `mdl` gem (`0.13.0-4` on Ubuntu 24.04), NOT `markdownlint-cli2`.
- **Linux non-root `npm prefix -g`:** In `claude-code-web` (root container),
  `npm install -g` writes to `/usr/local/bin` cleanly. On a non-root local
  Ubuntu workstation where `npm prefix -g` defaults to `/usr`, running
  `npm install -g` without a user-writable prefix (e.g., `~/.npm-global` or
  `nvm`/`fnm`) fails with `EACCES`; never recommend `sudo npm install -g`.
- **Windows Git Bash PATH:** Verify `markdownlint-cli2` on Windows using
  `pwsh` `Get-Command` (never `which` in Git Bash) and confirm `%APPDATA%\npm`
  is in persistent user `PATH`:

  ```bash
  pwsh -NoProfile -Command 'Get-Command markdownlint-cli2 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source'
  ```

## 7. Per-Platform Health Flags Assessment

Applied against the `/tool-eval` health-flag criteria:

| Platform | Flag | Reasons |
| --- | --- | --- |
| **macOS** | **yellow** | Under Evaluation (Phase 2 Hard Stop — live `brew install markdownlint-cli2` not yet executed on `nobul-mac`; `0.25.0` verified in isolated npm prefix). Standing upstream caveats: sole maintainer (`DavidAnson`), no npm SLSA provenance attestation, no `SECURITY.md`, Homebrew formula maintained by Homebrew team, low unreachable transitive `katex` advisory (`GHSA-238p-pmpm-9mq7`). |
| **Windows 11** | **yellow** | Version (`lastVerifiedVersion: null`) and `%APPDATA%\npm\markdownlint-cli2.cmd` path `# UNVERIFIED` on live Windows 11 hardware. Same standing upstream caveats (sole maintainer, no npm provenance, no `SECURITY.md`, low unreachable `katex` advisory). |
| **Linux** | **yellow** | Version (`lastVerifiedVersion: null`), `npm prefix -g` writeability on non-root Ubuntu, and `claude-code-web`/`cursor-cloud` runs `# UNVERIFIED` on live Linux. Same standing upstream caveats. |

Yellow-flag 90-day review due: **`2027-03-29`**
(`@shared/rules/tool-evaluation.md`).

## 8. Local Mac (`nobul-mac`) Verification Snapshot

Read-only audit captured `2026-12-29T22:03:51Z` on `Darwin 27.0.0 arm64`
(macOS `27.0.1`, build `26A434`):

- `markdownlint-cli2` global status: **not installed** (`which` empty, absent
  from `npm list -g --depth=0`, `brew list --formula markdownlint-cli2` exit 1).
- Sibling local repo copy (`viewsesh` devDependency only, not on global
  `PATH`): `~/repos/viewsesh/node_modules/.bin/markdownlint-cli2` (`0.24.2`).
- Runtime toolchain: `/opt/homebrew/bin/node` (`v26.15.0`),
  `/opt/homebrew/bin/npm` (`11.21.3`), `npm prefix -g` = `/opt/homebrew`,
  `npm root -g` = `/opt/homebrew/lib/node_modules`, `/opt/homebrew/bin/brew`
  (`Homebrew 7.0.21`), installed Homebrew node formulae: `node` and `node@22`.
- Isolated verification: `markdownlint-cli2@0.25.0` installed, upgraded
  (`0.24.1 -> 0.25.0`, `0.23.3 -> 0.25.0`), idempotently re-run, audited, and
  lint-tested in `/private/tmp/ait-eval-mdlint-20261229`; before/after
  snapshots confirmed zero mutation to real `HOME` or `/opt/homebrew`.

## 9. Phase 2 Test and Uninstall Commands (Dual Platform)

Run these commands during Phase 2 hands-on evaluation before approving Wave 4
integration.

### 9.1 macOS (Homebrew Preferred — `bash` / `zsh`)

```bash
# Install via preferred Homebrew method
brew install markdownlint-cli2

# Verify PATH, ownership, and version (--help exits 2 by design)
which markdownlint-cli2
readlink "$(which markdownlint-cli2)"
brew list --versions markdownlint-cli2
out=$(markdownlint-cli2 --help 2>&1) || true
printf '%s\n' "$out" | sed -n '1,2p'

# Functional lint smoke test in a temp directory
tmp_dir=$(mktemp -d)
printf 'no heading here\n\n%s\n' "$(python3 -c 'print(("word " * 20).strip())')" > "$tmp_dir/bad.md"
printf '# Good Title\n\nShort valid paragraph.\n' > "$tmp_dir/good.md"
markdownlint-cli2 --no-modules "$tmp_dir/bad.md"
echo "bad.md exit: $?"
markdownlint-cli2 --no-modules "$tmp_dir/good.md"
echo "good.md exit: $?"
rm -rf "$tmp_dir"

# Verify rerun upgrade idempotency
brew upgrade markdownlint-cli2
```

### 9.2 Linux Ubuntu / Cloud (Global npm — `bash`, `# UNVERIFIED` on live Linux)

```bash
# Verify Node.js >= 22 and install/upgrade via global npm
node --version
npm install -g markdownlint-cli2@latest

# Verify PATH and version (--help exits 2 by design)
which markdownlint-cli2
out=$(markdownlint-cli2 --help 2>&1) || true
printf '%s\n' "$out" | sed -n '1,2p'

# Functional lint smoke test in a temp directory
tmp_dir=$(mktemp -d)
printf 'no heading here\n\n%s\n' "$(python3 -c 'print(("word " * 20).strip())')" > "$tmp_dir/bad.md"
printf '# Good Title\n\nShort valid paragraph.\n' > "$tmp_dir/good.md"
markdownlint-cli2 --no-modules "$tmp_dir/bad.md"
echo "bad.md exit: $?"
markdownlint-cli2 --no-modules "$tmp_dir/good.md"
echo "good.md exit: $?"
rm -rf "$tmp_dir"

# Verify rerun upgrade idempotency
npm install -g markdownlint-cli2@latest
```

### 9.3 Windows 11 (Global npm — `powershell`, `# UNVERIFIED` on live Windows 11)

```powershell
# Verify Node.js >= 22 and install/upgrade via global npm
node --version
npm install -g markdownlint-cli2@latest

# Verify PATH and version (--help exits 2 by design)
Get-Command markdownlint-cli2 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
$out = & markdownlint-cli2 --help 2>&1 | Out-String
($out -split "`n")[0..1] -join "`n"

# Functional lint smoke test in a temp directory
$tmpDir = Join-Path $env:TEMP "ait-p2-mdlint"
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
Set-Content -Path (Join-Path $tmpDir "bad.md") -Value ("no heading here`n`n" + (("word " * 20).Trim())) -Encoding utf8NoBOM
Set-Content -Path (Join-Path $tmpDir "good.md") -Value "# Good Title`n`nShort valid paragraph." -Encoding utf8NoBOM
& markdownlint-cli2 --no-modules (Join-Path $tmpDir "bad.md")
Write-Output "bad.md exit: $LASTEXITCODE"
& markdownlint-cli2 --no-modules (Join-Path $tmpDir "good.md")
Write-Output "good.md exit: $LASTEXITCODE"
Remove-Item -Recurse -Force $tmpDir

# Verify rerun upgrade idempotency
npm install -g markdownlint-cli2@latest
```

Expected results across all platforms:

- `--help` prints `markdownlint-cli2 v0.25.0 (markdownlint v0.42.2)` on line 1
  (and exits `2`).
- `bad.md` fails with `MD041` on line 1 and `MD013` on line 3 (exit `1`).
- `good.md` passes with `Linting: 1 file` and `Summary: 0 issues in 0 files`
  (exit `0`).
- Upgrade rerun exits `0` cleanly with no errors.

### 9.4 Clean Uninstall Commands (If Rejected at Phase 2)

macOS (Homebrew, `bash` / `zsh`):

```bash
brew uninstall markdownlint-cli2
```

Linux (`bash`):

```bash
npm uninstall -g markdownlint-cli2
```

Windows 11 (`powershell`):

```powershell
npm uninstall -g markdownlint-cli2
```

## 10. Phase 2 Gate and Wave 4 Handoff Notes

- **Phase 2 Hard Stop honored:** Under `@shared/rules/tool-lifecycle.md`
  ("Phase 2 gate" and "Under Evaluation guard"), all platforms remain
  `evaluating` in `/tool-registry`, and ZERO setup scripts, installer steps,
  build-pipeline entries, shell aliases, or Managed CLI Tools rows have been
  authored.
- **Wave 4 `/tool-adopt` prerequisites (only after Commander Jose approves):**
  1. Promote `lifecycle.platformStatus` from `evaluating` to `approved` /
     `supported` via `/tool-registry`.
  2. Author `scripts/setup-<tool>.sh` and `scripts/setup-<tool>.ps1` with
     `brew list --formula markdownlint-cli2` + `readlink` detection on macOS
     (migrating colliding `/opt/homebrew/bin` npm installs safely), Node `>= 22`
     checks, `npm install -g markdownlint-cli2@latest` on Windows/Linux, and
     `--help` (exit `2`) version extraction.
  3. Wire the step into `scripts/aitools-install.sh/.ps1` after Step 6
     (`Node.js`), add copy blocks to `scripts/build-deploy.sh`, add `TOOL_CMDS`
     entries handling `--help` exit `2`, and add the Managed CLI Tools row to
     `shared/claude-shared.md` and the dotprofile counterpart.
