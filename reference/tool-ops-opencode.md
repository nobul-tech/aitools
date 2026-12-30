# OpenCode CLI V2 Operations

## Intent

### Purpose

Document verified and adapter-verified operational behavior for running the
`aitools` harness in OpenCode CLI V2 (`anomalyco/opencode` >= `2.2.6`):
per-surface qualification, tool equivalents, shared background daemon
coexistence, user-scope config and instruction deployment, the `~/.opencode/`
ancestor-walk hazard, Option C `plugin-ts` hooks, and Code Mode `execute`
canary coverage.

### Scope

OpenCode CLI V2 operational behavior, RFC-0017 per-surface qualification
(`CLI / TUI` vs `Desktop App`), tool capability mapping, daemon coexistence,
user config/instructions/skills layout, Option C `plugin-ts` hook bridge
architecture, Code Mode `execute` and `permission.evaluate` fallback, dual-OS
verification probes, and known gaps. Install and upgrade channel details live
in `/tool-registry`; structured per-tool operational metadata lives in
`/tool-ops`.

### Audience

Agents running inside OpenCode V2 across any repository, delegating agents
writing OpenCode mission briefs and prompts, and maintainers updating OpenCode
adapters, setup scripts, or 3-OS CI suites.

v1.0 (2026-12-30, mission `Mbce3-004-opencode-docs-registries-ci` under
`Me7bd-019-adopt-opencode`, Phase 2 approved `RFI e7bd-25 = Yes`).

**Status key:** **T** -- Tested empirically (isolated-`HOME` trials, unit
tests, or real Node.js async round-trip against `dispatch.py`). **D** --
Documented in upstream `https://opencode.ai/docs` (read in Chrome `2026-12-29`)
or `anomalyco/opencode` source. **U** -- Untested / unverified on live
platform hardware or live OpenCode V2 daemon.

## RFC-0017 Per-Surface Qualification Matrix

Per RFC-0017, qualification is tracked separately by product surface
(`CLI / TUI` vs `Desktop App`) and by platform across all seven harness
lifecycle stages. Live Windows 11 and Ubuntu Linux hardware runs remain
`# UNVERIFIED` (`U`) until empirical platform trials execute.

### Qualification States

- **Qualified (`T`)**: Verified end-to-end on the target surface and platform.
- **Adapter-Verified (`T` / `U` live)**: Verified in isolated-`HOME` tests and
  real Node.js async `index.ts` -> `dispatch.py` round-trips; live real-`HOME`
  daemon canary pending.
- **Observe-Only (`T` / `U` live)**: Hooks registered and verified in
  `"observe"` mode per `.claude/rules/hook-rollout.md` (`HAK-11`); 1+ week
  soak required before any `"enforce"` promotion.
- **Shared-Daemon (`T` / `D`)**: Surface is out of scope for `aitools`
  install/upgrade management but shares `~/.local/state/opencode/service.json`
  and `~/.local/share/opencode/opencode.db` with the CLI; setup scripts guard
  coexistence non-destructively.
- **Unverified (`U`)**: Code and mocked CI suites exist, but live platform
  install/paths are `# UNVERIFIED`.
- **Out-of-Scope (`D`)**: Separate GUI product not managed by `tools.opencode`.

### Surface x Platform x Stage Matrix

| Surface | Platform / Env | 1. Install | 2. Config / Rules | 3. Skills | 4. Hook Reg (`plugin-ts`) | 5. Hook Runtime | 6. Daemon Coexist | 7. CI / Tests |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **CLI / TUI** (`opencode`, `mini`, `run`) | macOS (`Darwin arm64`) | Adapter-Verified (`T` archive + isolated; live `brew` pending `U`) | Adapter-Verified (`T` isolated; live `U`) | Qualified (`T` via `~/.agents/skills/`) | Adapter-Verified (`T` isolated; live `U`) | Observe-Only (`T` Node round-trip; live daemon `U`) | Shared-Daemon (`T` `2.6.7` audit; non-destructive notice) | Qualified (`T` bash 5 + 3.2 + Python) |
| **CLI / TUI** (`opencode`, `mini`, `run`) | Windows 11 (`local`) | Unverified (`# UNVERIFIED` live `U`; npm `@opencode/cli` mocked `T`) | Unverified (`%USERPROFILE%\.config\opencode` `# UNVERIFIED` `U`) | Unverified (`%USERPROFILE%\.agents\skills\` `U`) | Unverified (`# UNVERIFIED` live `U`; mocked `T`) | Observe-Only (`T` Python CI; live `U`) | Unverified (`U`) | Qualified (`T` native pwsh + Python CI) |
| **CLI / TUI** (`opencode`, `mini`, `run`) | Linux Ubuntu `24.04` / `22.04` (`local`, `claude-code-web`, `cursor-cloud`) | Unverified (`# UNVERIFIED` live `U`; isolated `curl` matrix `T`) | Unverified (`# UNVERIFIED` live `U`; mocked `T`) | Unverified (`U`) | Unverified (`# UNVERIFIED` live `U`; mocked `T`) | Observe-Only (`T` Python CI; live `U`) | Unverified (`U`) | Qualified (`T` Linux bash + Python CI) |
| **Desktop App** (`OpenCode.app` / `opencode-desktop`) | macOS / Windows / Linux | Out-of-Scope (`D`; bundled `opencode-cli` not on `PATH`) | Shared-Daemon (`D`; reads `~/.config/opencode/`) | Shared-Daemon (`D`) | Shared-Daemon (`U`; server loads `plugins/`) | Shared-Daemon (`U`) | Shared-Daemon (`T` macOS `2.6.7`; never auto-killed) | Out-of-Scope (`D`) |

## Quick Tool Mapping and Tool Equivalents

> **Safeguard:** *Always trust the live session's declared tool list if it
> differs from this table.*

Fast lookup mapping OpenCode V2 native tools to Claude Code equivalents and
`shared/hooks/hooks-manifest.json` capabilities (verified in
`shared/hooks/ait_hooks/adapters/opencode.py` and
`tests/hooks/test-ait-hooks-opencode.py`):

| Action | OpenCode V2 tool | Claude Code equivalent | Manifest capability | Status / Operational notes |
| --- | --- | --- | --- | --- |
| Run shell command | `shell` (`bash` alias) | `Bash` / `PowerShell` | `shell` | `T` (adapter); `standing-order-guard` runs in `"observe"` mode (`HAK-11`) |
| Read file | `read` | `Read` | `file_read` | `D`/`T`; default **2,000-line / 50 KiB** per-call cap; uses `offset` and `limit` params; `partial-read-guard` checks `event.result` and `result.metadata` |
| Create / edit / patch file | `write`, `edit`, `patch` | `Write`, `Edit` | `file_write` | `T` (adapter); `patch` extracts target paths from `*** Update/Add/Move` and `+++ b/...` headers (prioritizing `.sh` for `sh-file-fixup`) |
| Search files / content | `glob`, `grep` | `Glob`, `Grep` | `file_search` | `T` (adapter); watched by `glossary-skill-guard` (`observe`) |
| Launch subagent | `subagent` | `Agent` / `Task` | `subagent` | `T` (adapter); `delegation-duty-guard` scores `input.prompt` (`observe`) |
| Load skill | `skill` | `Skill` | `other` | `D`; discovers universal `~/.agents/skills/` and project skills |
| Code Mode JS sandbox | `execute` | `Workflow` / `Execute` | `workflow` | `T` (adapter) / `U` (live canary); extracts `code`/`script`/`source` and `scriptPath` |
| MCP server tool | `<server>_<tool>` | `mcp__*` | `mcp` | `T` (adapter); matcher `[^_]+_.*`, excluding built-in non-MCP tools |

Built-in non-MCP tools (`webfetch`, `websearch`, `todowrite`, `todoread`,
`question`, `list`, `lsp`, `batch`) are excluded from `mcp` classification by
`_KNOWN_NON_MCP_TOOLS` in `shared/hooks/ait_hooks/adapters/opencode.py` and
bypass Python subprocess spawning in the TypeScript pre-filter.

### File Read Truncation and Continuation (`read`)

OpenCode V2's native `read` tool defaults to a **2,000-line / 50 KiB** cap per
call and accepts `offset` and `limit` pagination parameters (`D`). Because
`tool.execute.after` exposes `event.result` (plain header/footer lines such as
`Showing lines 1-2000 of 3000` or structured `result.metadata` truncation
flags), `OpenCodeAdapter` forwards `event.result` and promotes nested
`result.metadata` boolean flags (`truncated`, `is_truncated`, `isTruncated`,
`has_more`, `hasMore`, `partial`) into `tool_response` for
`shared/hooks/ait_hooks/hooks/partial_read_guard.py`. Always continue
mandatory full-read files (`SKILL.md`, `CLAUDE.md`, `AGENTS.md`, rules,
`*-brief.md`) using `offset` and `limit` until EOF.

## V2 Shared Background Daemon Architecture

OpenCode V2 uses a **client-server architecture** (`D`, empirically audited
`2026-12-29` on `nobul-mac` with `OpenCode.app` `2.6.7`):

- **Single shared background server**: Standalone CLI (`opencode`), minimal
  CLI (`opencode mini`), web UI (`opencode pair`), and Desktop
  (`OpenCode.app`) all connect to one per-user server process
  (`opencode serve --service` / `opencode-cli serve --service`).
- **State and database paths**:
  - Endpoint file: `~/.local/state/opencode/service.json`
    (`%USERPROFILE%\.local\state\opencode\service.json` `# UNVERIFIED` on
    Windows).
  - Service config: `~/.config/opencode/service.json`.
  - SQLite database: `~/.local/share/opencode/opencode.db` (sessions, saved
    credentials, permissions; inspect path read-only via
    `opencode debug paths db`, which does not start a server).
  - Desktop bundled binary (macOS):
    `/Applications/OpenCode.app/Contents/Resources/opencode-cli` (extracted to
    `~/Library/Application Support/rune-opencode.stable/cli/`; not on `PATH`).
- **Non-destructive upgrade rule**: Upgrading the CLI binary does **not**
  restart an already-running server (`D`: `https://opencode.ai/docs/config/`).
  Because killing the daemon interrupts an open `OpenCode.app` or sibling CLI
  session, `scripts/setup-opencode.sh` and `scripts/setup-opencode.ps1` NEVER
  stop or restart a running daemon. Instead, they inspect
  `opencode service status` read-only and emit a `WARN` + `ACTION` when the
  running daemon version is older than the installed CLI, prompting the user
  to run `opencode service restart` (or `opencode --standalone` for an
  isolated per-invocation server).
- **Security baseline and auth**:
  - Minimum safe version: `2.2.6` (enforced by `scripts/setup-opencode.sh` and
    `scripts/setup-opencode.ps1`; patches High RCE `CVE-2026-154438` /
    `GHSA-6rrh-crf8-pfvx`).
  - No agent sandboxing (`SECURITY.md`); V2 defaults `external_directory` to
    allow unless restricted under `permissions`. Server mode runs
    unauthenticated unless `OPENCODE_PASSWORD` or `OPENCODE_SERVER_PASSWORD`
    is set.
  - Read-only auth check: `opencode auth list --format json` (exits `0`,
    returns integration list with zero secrets). **Never** call
    `opencode auth export` in scripts or checks (it prints secrets).

## User-Scope Config, Instructions, Skills, and `~/.opencode/` Warning

OpenCode V2 user-scope files are managed by `scripts/setup-user-opencode.sh`
(macOS/Linux) and `scripts/setup-user-opencode.ps1` (Windows, `# UNVERIFIED`
live), running in `aitools-install` Step 24 and `aitools` `deploy_configs`:

- **Config root and presence guard**: `~/.config/opencode/`
  (`%USERPROFILE%\.config\opencode\` `# UNVERIFIED` on Windows; overrides via
  `OPENCODE_CONFIG_DIR`, resolved by `opencode_config_dir()` in
  `scripts/aitools-lib.sh` and `Get-OpencodeConfigDir` in
  `scripts/aitools-lib.ps1`). When neither the config directory exists nor
  `opencode` is on `PATH`, setup emits `OK opencode n/a (not installed)` and
  never creates `~/.config/opencode/`.
- **User instructions (`~/.config/opencode/AGENTS.md`)**: Deployed from staged
  `~/.aitools/instructions/USER.md` via `deploy_managed_file()` /
  `Deploy-ManagedFile` with post-write non-empty validation. Presence of
  global `~/.config/opencode/AGENTS.md` suppresses OpenCode V2's ambient
  fallback to `~/.claude/CLAUDE.md`, preventing duplicate user-instruction
  loads (`D`: `https://opencode.ai/docs/migrate-v1/`).
- **V2 configuration (`~/.config/opencode/opencode.json`)**: Read-then-merged
  with backup-before-overwrite and post-write JSON validation (`node`, with
  POSIX `python3` fallback). Strictly writes OpenCode V2 keys (`$schema`,
  `instructions: ["~/.aitools/rules/*.md"]`), strips stale managed
  `.claude/rules*` overlap entries, and preserves every user key (`plugins`,
  `permissions`, `policies`, `model`, `provider`, `mcp`, `experimental`,
  custom `instructions`). Never introduces deprecated V1 keys (`plugin`,
  `permission`, `tools`); warns non-destructively if pre-existing V1 keys are
  found without deleting them.
- **Universal skills (`~/.agents/skills/` only)**: Relies exclusively on
  universal `~/.agents/skills/` deployed by `scripts/setup-user-agents.sh` and
  `scripts/setup-user-agents.ps1`. `setup-user-opencode` NEVER creates
  `~/.config/opencode/skills/`.

### CRITICAL: `~/.opencode/` Ancestor-Walk Footgun Warning

OpenCode V2 walks ancestor directories upward from `CWD` to `$HOME`
(`%USERPROFILE%`). Because `aitools`-managed repositories live under
`~/repos/*` (`%USERPROFILE%\repos\*`), any config or instruction file placed
directly in `$HOME` acts as an ancestor project override for **every**
repository on the machine:

- **NEVER create `~/.opencode/`** for configuration (`~/.opencode/opencode.json`
  or `~/.opencode/opencode.jsonc` shadows `~/.config/opencode/opencode.json`
  in every repo under `~/repos/*`). On Linux, the upstream `curl` installer
  places only binaries under `~/.opencode/bin/` -- never store config files
  under `~/.opencode/`.
- **NEVER create `~/AGENTS.md` or `~/CLAUDE.md`** at the home root (they would
  inject into every repo under `~/repos/*` as ancestor instructions).
- `scripts/setup-user-opencode.sh/.ps1` proactively detects pre-existing
  `~/.opencode/opencode.json` and `~/.opencode/opencode.jsonc` and emits a
  non-destructive warning directing migration into
  `~/.config/opencode/opencode.json` (never silently deleting user files).

## Option C `plugin-ts` Hook Bridge Architecture

OpenCode V2 has no `hooks.json` command-hook runner; hooks are registered via
local `@opencode/plugin` V2 TypeScript plugins. `aitools` implements **Option
C** (`registrationMode: "plugin-ts"` in `shared/hooks/hooks-manifest.json`,
`tier: 1`, `timeoutUnit: "milliseconds"`, `supportsSessionEnd: true`):

- **Auto-discovered plugin package (zero `opencode.json` edits)**:
  `scripts/register-hooks.py` invokes `OpenCodeAdapter.generate_files()`
  (`shared/hooks/ait_hooks/adapters/opencode.py`) to write:
  - `~/.config/opencode/plugins/aitools/package.json` (`"type": "module"`,
    `"main": "./index.ts"`, `"exports": {".": "./index.ts"}`)
  - `~/.config/opencode/plugins/aitools/index.ts` (`export default
    Plugin.define({ id: "aitools", setup: createAitoolsPluginSetup() })`)
  OpenCode V2 auto-discovers directories under `plugins/` without mutating
  `opencode.json`. `register-hooks.py` enforces the same presence guard (never
  creating `~/.config/opencode/` or `~/.opencode/`) and refuses symlinked
  plugin directories.
- **Backups strictly outside `plugins/`**: Before updating an existing plugin
  directory, `_backup_plugin_dir()` in `scripts/register-hooks.py` backs up to
  `~/.aitools/backups/opencode-plugin/aitools.bak.<UTC>` (keeping 5). Storing
  backups outside `plugins/` ensures OpenCode V2 never auto-discovers and
  double-loads a backup directory.
- **Strictly async (`child_process.spawn`, ZERO `spawnSync`)**: Because the
  shared V2 daemon serves CLI, TUI, and Desktop on one event loop, blocking
  synchronous spawning would freeze the entire server. `index.ts` uses
  exclusively async `spawn` from `node:child_process` with hard timeout
  (`15_000 ms` default, `child.kill()` + stream destroy + `unref()`),
  `windowsHide: true`, 256 KiB stdout cap, stderr drain, and fail-open allow.
  Both `register-hooks.py` post-write validation and
  `tests/hooks/test-ait-hooks-opencode.py` fail if `spawnSync` appears
  anywhere in generated plugin source.
- **In-TS manifest pre-filter**: `PRE_TOOL_ROUTES`, `PRE_TOOL_REGEX_ROUTES`,
  `POST_TOOL_ROUTES`, `POST_TOOL_REGEX_ROUTES`, and `LIFECYCLE_GROUPS` are
  compiled from `shared/hooks/hooks-manifest.json`. Unmatched tools return in
  JS with **zero Python spawns** (verified `< 50 ms` in Node.js round-trip
  tests).
- **In-memory `pendingContext` and turn-1 `initializedSessions`**:
  - `pendingContext` (`Map<string, string[]>`, bounded at `32` entries/session
    and `256` tracked sessions with LRU eviction) collects order-preserving,
    deduplicated advisory/observe notices from `tool.execute.before`,
    `tool.execute.after`, `permission.evaluate`, `session.created`, and
    `session.compaction.ended`, then drains atomically into
    `event.system.push({ type: "text", text })` inside
    `ctx.session.hook("context")`.
  - `initializedSessions` (`Map<string, Promise<void>>`) deduplicates
    `session.created` (`session-start-init`, `session-catchup`,
    `dashboard-serve`) and is awaited at the start of `ctx.session.hook("context")`
    so turn-1 scratch setup finishes cleanly before the first model call.
  - `session.archived`, `session.deleted`, and `location.shutdown` dispatch
    `session_end` hooks (`session-archive`, `harvest-session`,
    `tool-ops-session-audit`, `harness-db-sessionend`) and clear per-session
    Maps. `session.idle` and `session.execution.succeeded` set
    `fully_idle: true` to drive `harness-db-stop-checkpoint`.
- **Wire contract and `pre_emit.py` 16 KB cap**: `OpenCodeAdapter.format_output()`
  always exits `0` with empty stderr and single-line compact JSON
  `{"action":"allow"|"deny"|"ask"|"continue", ...}` (optional `reason`,
  `context`, `updated_input`; zero foreign harness keys).
  `shared/hooks/ait_hooks/lib/pre_emit.py` enforces UTF-8 repair, bidi/control
  stripping, strict `_validate_opencode_schema()`, a **16,384-byte (16 KB)
  wire cap** (`HARNESS_BYTE_CAPS["opencode"] = 16_384`, protecting `action`
  and `updated_input`), and fail-open fallback `{"action":"allow"}\n`.
- **Observe-only rollout (`HAK-11`)**: All OpenCode `PreToolUse` guards
  (`standing-order-guard`, `glossary-skill-guard`, `delegation-duty-guard`)
  plus `partial-read-guard` start in `"observe"` mode in
  `shared/hooks/hooks-manifest.json` per `.claude/rules/hook-rollout.md`. In
  observe mode, `OpenCodeAdapter` downgrades `deny` to
  `{"action":"allow","context":"..."}`, logging `[WOULD-BLOCK]` and draining
  the notice via `pendingContext`. Once graduated to `"enforce"`, a `"deny"`
  verdict throws `new Error(verdict.reason)` in `tool.execute.before`.
- **Phase 2 `--stdio-worker` latency trigger**: If 30-day median OpenCode hook
  latency exceeds **`150 ms`** (`> 150 ms`, measured via `durationMs` in
  `~/.aitools/logs/hook-dispatch.log`), upgrade Option C to a persistent
  JSON-lines `--stdio-worker` child process managed by `index.ts` while
  keeping the exact same JSON verdict contract.

## Code Mode `execute` Canary and `permission.evaluate` Fallback

OpenCode V2 includes a JavaScript sandbox **Code Mode** tool (`execute`),
mapped to `capability: "workflow"` in `shared/hooks/hooks-manifest.json` and
`shared/hooks/ait_hooks/adapters/opencode.py`. Because Code Mode can invoke
nested tool operations inside a single sandbox run, Option C pairs two
defenses:

1. **Top-level `execute` mapping**: `tool.execute.before` normalizes `execute`
   to `capability = "workflow"`, extracting inline `code`/`script`/`source`
   into `workflow_script` and `scriptPath`/`script_path`/`path` into
   `workflow_script_path`.
2. **`permission.evaluate` nested-call guard**: `ctx.permission.hook("evaluate")`
   normalizes `action: "tool.use"` (parsing `resources[0]` prefixes like
   `shell:...`, `read:...`, `execute:...`) as well as direct permission actions
   (`shell.execute`, `file.read`, `file.write`, `file.edit`, `file.search`,
   `execute`) and runs matched `pre_tool_use` groups.
   - **Already-denied short-circuit**: If `event?.effect === "deny"`, the shim
     returns immediately without invoking Python so `aitools` never weakens or
     re-evaluates a native OpenCode `permissions`/`policies` denial.
   - When a hook returns `"deny"` or `"ask"`, the shim sets
     `event.effect = verdict.action` and `event.message = verdict.reason`.
3. **Live verification canary required (`U`)**: Unit tests and mocked Node.js
   round-trips in `tests/hooks/test-ait-hooks-opencode.py` pass (`T`), but a
   live canary against a real OpenCode V2 `2.7.0+` daemon is still required to
   verify: (a) exact `tool.execute.before` and `permission.evaluate` event
   shapes during Code Mode `execute` runs, (b) whether nested calls inside
   `execute` pass command/path metadata to `permission.evaluate`, and (c) live
   `ctx.session.hook("context")` `event.system` visibility to the model.

## Verification

Always run verification probes against an isolated temporary `HOME` /
`USERPROFILE` so synthetic events never pollute `~/.aitools/logs/` or live
session state. Windows OpenCode paths below are `# UNVERIFIED` on live
Windows 11.

### 1. Hook Dispatch Smoke Probe (Clean and Violation)

With `shared/hooks/hooks-manifest.json` defaults (`standing-order-guard` in
`"observe"` mode on `opencode`): both payloads exit `0` with empty stderr; the
clean payload outputs `{"action":"allow"}` and the violation payload outputs
`{"action":"allow","context":"..."}` while logging `[WOULD-BLOCK]` under the
isolated `HOME`.

macOS / Linux (bash):

```bash
printf '%s' '{"session_id":"oc-smoke","tool":"shell","input":{"command":"git status"},"cwd":"/tmp"}' | env HOME=/tmp/ait-oc-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness opencode --event tool.execute.before --group shell
printf '%s' '{"session_id":"oc-smoke","tool":"shell","input":{"command":"git status && git log"},"cwd":"/tmp"}' | env HOME=/tmp/ait-oc-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness opencode --event tool.execute.before --group shell
```

Windows (PowerShell -- `# UNVERIFIED` on live Windows 11):

```powershell
$origHome = $env:USERPROFILE; $env:USERPROFILE = "$env:TEMP\ait-oc-probe"
'{"session_id":"oc-smoke","tool":"shell","input":{"command":"git status"},"cwd":"C:\\Temp"}' | python "$origHome\repos\aitools\shared\hooks\dispatch.py" --harness opencode --event tool.execute.before --group shell
'{"session_id":"oc-smoke","tool":"shell","input":{"command":"git status && git log"},"cwd":"C:\\Temp"}' | python "$origHome\repos\aitools\shared\hooks\dispatch.py" --harness opencode --event tool.execute.before --group shell
$env:USERPROFILE = $origHome
```

### 2. Plugin-TS Registration Dry-Run Probe

Verify `scripts/register-hooks.py` plans `~/.config/opencode/plugins/aitools/`
creation (2 files: `index.ts` and `package.json`, zero `spawnSync`, zero
`opencode.json` writes) inside an isolated `HOME` containing an empty
`.config/opencode` directory:

macOS / Linux (bash):

```bash
mkdir -p /tmp/ait-oc-reg/.config/opencode
env HOME=/tmp/ait-oc-reg python3 "$HOME/repos/aitools/scripts/register-hooks.py" --hooks-root "$HOME/repos/aitools/shared/hooks" --harnesses opencode --dry-run
```

Windows (PowerShell -- `# UNVERIFIED` on live Windows 11):

```powershell
$origHome = $env:USERPROFILE
$probeHome = "$env:TEMP\ait-oc-reg"
New-Item -ItemType Directory -Force -Path "$probeHome\.config\opencode" | Out-Null
$env:USERPROFILE = $probeHome
python "$origHome\repos\aitools\scripts\register-hooks.py" --hooks-root "$origHome\repos\aitools\shared\hooks" --harnesses opencode --dry-run
$env:USERPROFILE = $origHome
```

### 3. Read-Only CLI, Daemon, Paths, and Auth Checks

Run these read-only checks once `opencode` is installed on `PATH` (never call
`opencode auth export`):

macOS / Linux (bash):

```bash
opencode --version
opencode debug paths
opencode service status
opencode auth list --format json
```

Windows (PowerShell -- `# UNVERIFIED` on live Windows 11):

```powershell
opencode --version
opencode debug paths
opencode service status
opencode auth list --format json
```

## Known Gaps and Untested Areas

- **Verified (`T`)**: Read-only `nobul-mac` audit of bundled `OpenCode.app`
  `2.6.7` (`opencode-cli serve --service`, `auth list --format json`);
  `v2.7.0` archive SHA-256 and Apple Developer ID codesign + isolated 6-row
  upgrade matrix (`reference/evaluations/opencode-multiplatform-2026-12-29.md`);
  isolated-`HOME` unit/integration suites (`tests/opencode/test-setup-opencode.sh`,
  `tests/opencode/test-setup-user-opencode.sh`, and Windows `.ps1` twins);
  Python unit tests + real Node.js async `index.ts` -> `dispatch.py`
  round-trip (`tests/hooks/test-ait-hooks-opencode.py`).
- **Live macOS Homebrew propagation (`U`)**: `brew install
  anomalyco/tap/opencode-v2` on live `/opt/homebrew` awaits post-PR
  propagation by Commander Jose (`RFI e7bd-25 = Yes`).
- **Live OpenCode V2 daemon & Code Mode `execute` canaries (`U`)**: Auto-load
  of `~/.config/opencode/plugins/aitools/` inside a live OpenCode V2 daemon,
  real `tool.execute.before`/`permission.evaluate` payloads during Code Mode
  `execute`, and live `ctx.session.hook("context")` `event.system` visibility
  remain untested pending commander real-`HOME` canary execution.
- **Windows 11 and Linux hardware (`U`)**: Windows `%APPDATA%\npm\opencode.cmd`,
  `%USERPROFILE%\.config\opencode\`, and live Linux `curl` + symlink runs are
  `# UNVERIFIED` until empirical platform trials run.
- **Observe-to-enforce soak (`U`)**: All OpenCode `PreToolUse` guards and
  `partial-read-guard` remain in `"observe"` mode pending 1+ week of live
  soak telemetry per `.claude/rules/hook-rollout.md`.

## Cross-References

- Install methods, versions, and health flags: `/tool-registry` skill
- Structured tool-ops metadata, KPIs, and probes: `/tool-ops` skill
- Evaluation and 6-row upgrade matrix:
  `reference/evaluations/opencode-multiplatform-2026-12-29.md`
- Setup and user fan-out scripts: `scripts/setup-opencode.sh/.ps1`,
  `scripts/setup-user-opencode.sh/.ps1`, `scripts/setup-user-agents.sh/.ps1`
- Hook engine, adapter, manifest, and registration:
  `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/opencode.py`,
  `shared/hooks/ait_hooks/lib/pre_emit.py`, `shared/hooks/hooks-manifest.json`,
  `scripts/register-hooks.py`
- Hook governance rules: `.claude/rules/hook-rollout.md`,
  `.claude/rules/hook-lifecycle.md`
- OpenCode test suites: `tests/hooks/test-ait-hooks-opencode.py`,
  `tests/opencode/test-setup-opencode.sh/.ps1`,
  `tests/opencode/test-setup-user-opencode.sh/.ps1`
- Sibling harness operational references: `reference/tool-ops-claude-code.md`,
  `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`
- Delegation and scratch practices: `/delegate` skill, `/scratch` skill
