# Tool ops: OpenAI Codex CLI

## Intent

### Purpose

Document verified operational behavior for running the aitools harness with
OpenAI Codex CLI (`codex`): RFC-0017 per-surface qualification, user-scope
fan-out topology, Starlark execpolicy and skill-dedup boundaries, hooks wire
contract, security and platform gotchas, and dual-platform verification probes.

### Scope

Standalone OpenAI Codex CLI (`codex`) operational behavior, surface separation
against ChatGPT Desktop (`ChatGPT.app`), `~/.codex/` file ownership,
`CodexAdapter` hook mechanics, and verification commands. Install methods and
platform versions live in `/tool-registry`; structured ops metadata lives in
`/tool-ops`.

### Audience

Agents running in or delegating to OpenAI Codex CLI across macOS, Windows 11,
and Linux, plus maintainers updating `setup-codex`, `setup-user-codex`,
`CodexAdapter`, or hook rollout policy.

v1.2 (2026-12-31, mission `Med21-001-refs-order-harvest`): `setup-user-codex`
is wired after `setup-user-opencode` and before `setup-user-agents` (PR
`#298`); `scripts/build-deploy.sh` leaves the "wired" list, since it holds no
run order.
v1.1 (2026-12-30, mission `Mb5bf-008-remediate-doc-review`): fixes RFC-0017
`cli (macOS arm64)` stage qualification (`Overall state: implemented`,
`generation: verified`, live-session stages `implemented`), corrects Windows
PowerShell flag to `setup-user-hooks.ps1 -Harness codex`, syncs post-`1d1a515d`
test counts and symmetric compaction dedup, and re-wraps prose to `<= 80`
chars.
v1.0 (2026-12-30, mission `Mb5bf-004-codex-docs-and-registries`): initial
operational reference grounded in the `0.180.0` isolated-`HOME` evaluation
(`reference/evaluations/codex-multiplatform-2026-12-29.md`), `setup-codex`,
`setup-user-codex`, and `CodexAdapter` (`shared/hooks/hooks-manifest.json`
v2.0).

## Surface Separation and RFC-0017 Qualification

Under RFC-0017 surface qualification, each `(surface, platform)` tuple is
evaluated independently. **CLI qualification grants zero credit to Desktop
(`ChatGPT.app`)**, and Desktop checks grant zero credit to CLI, even though
both surfaces share `~/.codex/` configuration and authentication state.

Each surface is tracked across **7 lifecycle states** (`pending`,
`implemented`, `verified`, `operational`, `limited`, `failed`, `retired`) and
**7 qualification stages**:

1. `generation`: harness scripts and adapters emit valid native artifacts.
2. `discovery`: the target surface locates deployed user-scope files cleanly.
3. `loading`: the surface parses instructions, TOML settings, skills, and hooks
   (including `/hooks` trust approval).
4. `receipt`: hook stdin payloads reach `shared/hooks/dispatch.py` and stdout /
   stderr wire responses parse cleanly within the byte cap.
5. `behaviour`: rules, skills, and hooks produce intended runtime actions.
6. `transitions`: upgrades, compaction handoff, and subagent handoffs hold.
7. `negative`: security floors, oversize rollbacks, traversal blocks, and
   fail-open fallbacks reject invalid or unsafe inputs.

No surface advances to `operational` without live real-`HOME` production
evidence confirming all 7 stages and zero drift in `<session dir>/events.jsonl`
and `~/.aitools/logs/hook-dispatch.log`.

| Surface | Overall state | `generation` | `discovery` | `loading` | `receipt` | `behaviour` | `transitions` | `negative` | Evidence and gaps |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `cli (macOS arm64)` | `implemented` | `verified` | `implemented` | `implemented` | `implemented` | `implemented` | `implemented` | `implemented` | Isolated-`HOME` `0.180.0` 6-row install/upgrade matrix (`2026-12-29`), 254/254 Python hook unit tests, 11/11 synthetic isolated-`HOME` `dispatch.py --harness codex` probes, 106 `test-setup-codex.sh`, 35 `test-setup-user-codex.sh`, and `check-pre-push` Step 7 MDM dry-run (`setup-user-codex.sh`). Live real-`HOME` Codex CLI session (`discovery`, `/hooks` SHA-256 `loading`, and live hook/rule/compaction probes) remains pending; `Overall state` stays `implemented` (not `verified`/`operational`) until real-binary stages pass. |
| `cli (Windows 11)` | `implemented` | `implemented` | `pending` | `pending` | `pending` | `pending` | `pending` | `pending` | `# UNVERIFIED` on live Windows 11. `scripts/setup-codex.ps1`, `scripts/setup-user-codex.ps1`, dual `commandWindows`, and `.ps1` suites authored; live NTFS junction, persistent `PATH`, and hook execution pending 3-OS CI and host trial. |
| `cli (Linux / cloud)` | `implemented` | `implemented` | `pending` | `pending` | `pending` | `pending` | `pending` | `pending` | `# UNVERIFIED` on live Ubuntu 22.04/24.04, `claude-code-web`, and `cursor-cloud`. POSIX `.sh` scripts and musl tarball provenance audited statically; `bwrap`, `CODEX_CA_CERTIFICATE`, and `--device-auth` untested. |
| `desktop (ChatGPT.app macOS)` | `pending` | `pending` | `pending` | `pending` | `pending` | `pending` | `pending` | `pending` | Consolidated successor to discontinued `Codex.app`; bundles internal alpha CLI off `PATH`. Inherits **zero credit** from `cli`. Out of scope for CLI cleanup scripts; `Settings > Hooks` trust and desktop runtime untested. |

## Quick Tool Mapping

> **Safeguard:** *When this table and a live Codex session's declared tool list
> disagree, the live session's declared tool list is authoritative.*

Fast lookup for OpenAI Codex CLI tools mapped through
`shared/hooks/ait_hooks/adapters/codex.py` and
`shared/hooks/hooks-manifest.json` v2.0:

| Action | Codex tool / hook `tool_name` | Canonical capability | Claude Code equivalent |
| --- | --- | --- | --- |
| Run shell command | `Bash` (adapter also accepts `shell`, `local_shell`, `exec_command`) | `shell` | `Bash` |
| Read file | None — Codex reads files through shell (`capabilities.file_read.codex = ""`) | `file_read` (absent) | `Read` |
| Write or edit file | `apply_patch` (matcher `apply_patch\|Edit\|Write`) | `file_write` | `Write` / `Edit` |
| Search files | None — bundled `rg` via shell (`capabilities.file_search.codex = ""`) | `file_search` (absent) | `Grep` / `Glob` |
| Launch subagent | `spawn_agent` (matcher `spawn_agent\|Agent\|Task`) | `subagent` | `Agent` / `Task` |
| Call MCP tool | `mcp__*` (matcher `mcp__.*`) | `mcp` | `mcp__*` |

## User-Scope Loading and Fan-Out Topology

User-scope Codex configuration is deployed by `scripts/setup-user-codex.sh`
(macOS/Linux) and `scripts/setup-user-codex.ps1` (Windows 11 `# UNVERIFIED`),
wired after `setup-user-opencode` and before `setup-user-agents` in
`scripts/aitools`, `scripts/aitools.ps1`, `scripts/aitools-install.sh`, and
`scripts/aitools-install.ps1` (PR `#298`), so a machine with only the `codex`
CLI has `~/.codex/` when the skills fan-out looks for a consumer directory.
`scripts/build-deploy.sh` generates the MDM copy, which
`scripts/check-pre-push.sh` and `scripts/check-pre-push.ps1` Step 7 dry-run.

- **Presence guard (`codex_is_installed` / `Test-CodexInstalled`)**: Checks
  whether `$CODEX_HOME` (default `~/.codex`, or `%USERPROFILE%\.codex` on
  Windows `# UNVERIFIED`) exists or the `codex` CLI binary is installed. When
  neither exists, `setup-user-codex` logs `OK "codex" "n/a (not installed)"`
  and never creates `~/.codex`.
- **Inlined `~/.codex/AGENTS.md` (`<= 65,536 B`)**: Compiled deterministically
  from `~/.aitools/instructions/USER.md` plus every non-retired
  `~/.aitools/rules/*.md` (honoring `.aitools-rules-manifest` and stripping
  YAML frontmatter), deployed via `deploy_managed_file` with no adopt target.
  `setup-user-codex` enforces the `65,536`-byte UTF-8 ceiling (`1..65,536 B`,
  matching `project_doc_max_bytes`) both pre-write and post-write, rolling back
  to the previous file (or removing a new file) if post-write validation fails.
- **`AGENTS.override.md` precedence warning**: Codex loads
  `$CODEX_HOME/AGENTS.override.md` ahead of `AGENTS.md`. `setup-user-codex`
  never edits or removes `AGENTS.override.md`; whenever it exists, the script
  emits a non-blocking `WARN` alerting the user that it shadows the managed
  `AGENTS.md`.
- **`~/.codex/config.toml` via `toml_config_merge`**: Merged by
  `toml_config_merge()` in `scripts/aitools-lib.sh` / `Invoke-TomlConfigMerge`
  in `scripts/aitools-lib.ps1` (backup before write, diff logging, re-render
  validation with rollback on failure). Managed fleet defaults combine with
  optional dotprofile `profile.json` `codex.config` leaves (profile overrides
  defaults) while **preserving `[hooks.state]`**, all user keys, tables,
  comments, and blank lines:

```toml
project_doc_max_bytes = 65536

[features]
multi_agent = true
```

- **Universal skills hub (`~/.agents/skills/`)**: Shared skills reach Codex
  exclusively through `scripts/setup-user-agents.sh` / `.ps1`, which fans
  non-retired `~/.aitools/skills/*` into `~/.agents/skills/`
  (`%USERPROFILE%\.agents\skills\` on Windows `# UNVERIFIED`).
- **STRICT prohibition on `~/.codex/skills/` (path-only dedup bug)**: Never
  create or deploy harness skills into `~/.codex/skills/` and never modify
  `~/.codex/skills/.system/`. Codex deduplicates skills by resolved file path
  rather than skill name; mirroring skills into `~/.codex/skills/` alongside
  `~/.agents/skills/` causes duplicate skill entries and `.system/` collisions.
- **STRICT Starlark `.rules` warning (`~/.codex/rules/*.rules`)**: Never create
  `~/.codex/rules/` or place Markdown prose rules inside it. In Codex CLI,
  `~/.codex/rules/*.rules` is the **Starlark execpolicy** engine using
  `prefix_rule(...)` declarations to govern command allow/prompt/forbidden
  decisions — not a Markdown instruction folder. Writing Markdown files there
  pollutes or breaks execpolicy parsing. Always-On harness rules reach Codex
  strictly via inlined `~/.codex/AGENTS.md`.

## Hook Engine Contract

Codex hooks run through the cross-harness Python 3.10+ stdlib engine
(`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/codex.py`,
`shared/hooks/hooks-manifest.json` v2.0).

- **Tier-2 opt-in registration (`~/.codex/hooks.json`)**: `hooks-manifest.json`
  declares `codex` as `tier: 2` (`supportsSessionEnd: true`,
  `timeoutUnit: "seconds"`). `scripts/register-hooks.py` (invoked via
  `setup-user-hooks.sh --harnesses codex` on POSIX or
  `setup-user-hooks.ps1 -Harness codex` on Windows) read-then-merges
  `$CODEX_HOME/hooks.json` (default `~/.codex/hooks.json`;
  `%USERPROFILE%\.codex\hooks.json` on Windows `# UNVERIFIED`), setting
  `description` when absent and managing `dispatch.py` entries under
  `hooks.<Event>[]` while preserving user hooks and backing up before write.
- **Never inline `[hooks]` in `~/.codex/config.toml`**: Keep all hook
  definitions in `~/.codex/hooks.json`. Never write inline `[hooks]` blocks
  into `config.toml`; `config.toml` holds only Codex's own `[hooks.state]`
  trust records alongside user settings.
- **Dual `command` and `commandWindows` handlers**:
  `CodexAdapter.generate_config()` emits both POSIX `command` and Windows
  `commandWindows` fields on every generated handler object so one contract
  covers POSIX and Windows runners cleanly.
- **Mandatory `/hooks` SHA-256 trust approval**: Codex refuses to execute new
  or modified hook commands until the user reviews and approves their SHA-256
  hash in Codex CLI via `/hooks` (or in ChatGPT Desktop via
  `Settings > Hooks`), which persists trust entries under `[hooks.state]` in
  `~/.codex/config.toml`. `scripts/register-hooks.py` prints a reminder after
  updating Codex hooks, and `setup-user-codex` preserves `[hooks.state]` across
  every rerun.
- **Pre-emission wire validation (`12,288 B` cap)**:
  `shared/hooks/ait_hooks/lib/pre_emit.py` validates every Codex hook emission
  through RFC-0017 `FIG-0017-11` (UTF-8 repair, control and bidi stripping,
  strict `_validate_codex_schema` rejecting foreign keys, deterministic
  UTF-8-safe truncation at **`12,288` bytes** per stream with `[truncated]`,
  and fail-open fallback `exit 0` with empty stdout/stderr). `CodexAdapter`
  caps `additionalContext` at `10,000` characters before `pre_emit` enforces
  the `12,288`-byte wire ceiling.
- **`SessionEnd` 3-second timeout clamp**: `CodexAdapter.generate_config()`
  clamps every `SessionEnd` handler timeout to **`<= 3` seconds**
  (`SESSION_END_MAX_TIMEOUT_SEC = 3`) so shutdown hooks finish inside Codex's
  short teardown window.

### Event and Hook Matrix

| Native event | Matcher | Harness hooks (`hooks-manifest.json` v2.0) | Mode / wire contract |
| --- | --- | --- | --- |
| `SessionStart` | `""` | `session-start-init`, `session-catchup`, `dashboard-serve` | Exit `0`, optional `hookSpecificOutput.additionalContext` |
| `SessionStart` | `compact` | `compaction-handoff-session-start` (`compaction_handoff.py`) | Symmetrically deduplicated with `PostCompact` (`60s` window) for single delivery regardless of event order |
| `SubagentStart` | `""` | `subagent-skills-list` (`subagent_skills_list.py`) | Child-scoped dynamic `[skills-list]` discovering `~/.agents/skills/` (`<= 9,000` chars) |
| `PreCompact` | `""` | `compaction-handoff-compact` (`compaction_handoff.py`) | Snapshots last assistant reply and transcript path before compaction |
| `PostCompact` | `""` | `compaction-handoff-compact` (`compaction_handoff.py`) | Delivers handoff note once; symmetrically deduplicated with `SessionStart(compact)` (`60s` window) |
| `PreToolUse` | `Bash` | `standing-order-guard` (`standing_order_guard.py`) | **`observe`** (`HAK-11`); Codex-safe capability gating skips the 6 file-op checks (`cat`, `head`, `tail`, `sed`, `awk`, `echo-redirect`) because `capabilities.file_read.codex` is `""`, while checking the 9 universal shell/package-runner rules |
| `PreToolUse` | `spawn_agent\|Agent\|Task` | `delegation-duty-guard` (`delegation_duty_guard.py`) | **`observe`** (`HAK-11`); scores `prompt`/`message`/`task` against `/delegate` elements |
| `PostToolUse` | `apply_patch\|Edit\|Write` | `sh-file-fixup` (`sh_file_fixup.py`) | Extracts all unique paths from multi-file `apply_patch` payloads (`Update File`, `Add File`, `Move to`, unified `+++ b/`; ignores `Delete File`) into `CanonicalEvent.file_paths`, resolves each via `event.cwd`-anchored symlink walker `resolve_safe_path()`, strips CRLF, sets `+x`, updates git index |
| `Stop` | `""` | `compaction-handoff-stop`, `command-channel-stop` | Exit `0` + `{"decision":"block","reason":"..."}` only when `stop_hook_active` is false |
| `SessionEnd` | `""` | `session-archive`, `harvest-session`, `harness-db-sessionend` | Timeout clamped `<= 3s`; exit `0`, empty stdout |

`glossary-skill-guard` and `partial-read-guard` are intentionally not
registered for `codex` because Codex exposes no dedicated `file_read` tool
(`capabilities.file_read.codex == ""`).

## Authentication, Security, and Platform Gotchas

- **`codex login status` writes strictly to stderr**: Empirically verified on
  `2026-12-29` — `codex login status` leaves stdout empty and prints status on
  stderr (`exit 0` + stderr `Logged in using ChatGPT` when authenticated;
  `exit 1` + stderr `Not logged in` when signed out). `scripts/setup-codex.sh`
  and `scripts/setup-codex.ps1` inspect exit code and capture stderr, never
  stdout.
- **`CODEX_NON_INTERACTIVE=1` is mandatory in automation**: Without
  `CODEX_NON_INTERACTIVE=1`, both `install.sh` and `install.ps1` prompt
  `/dev/tty` for `"Start Codex now? [y/N]"` and conflict removal.
- **Security version floor (`minVersion: "0.39.0"`, `blocked: ["<=0.38.0"]`)**:
  `setup-codex.sh` and `setup-codex.ps1` enforce `>= 0.39.0` to block
  `CVE-2025-59532` (`GHSA-w5fx-fh39-j5rw`, sandbox bypass `<= 0.38.0`, fixed in
  `0.39.0`) and `CVE-2025-61260` (`GHSA-xrxf-jgv3-qmrm`, untrusted repository
  `.env` and `.codex/config.toml` MCP execution `<= 0.23.0`).
- **Plaintext credential default vs OS keyring**: By default Codex writes
  credentials to plaintext `~/.codex/auth.json`
  (`%USERPROFILE%\.codex\auth.json` on Windows `# UNVERIFIED`, relocated by
  `CODEX_HOME`). Users can set `cli_auth_credentials_store = "keyring"` or
  `"auto"` (or `"ephemeral"`) in `~/.codex/config.toml` to keep auth
  credentials in the OS keyring. ChatGPT OAuth (`codex login`) uses ChatGPT
  subscription allowances; `OPENAI_API_KEY` (`codex login --with-api-key`)
  bills OpenAI Platform separately. Avoid
  `--dangerously-bypass-approvals-and-sandbox` (`--yolo`) outside externally
  sandboxed containers.
- **Windows pre-junction flat `bin` directory guard (`# UNVERIFIED`)**:
  Official `install.ps1` throws under `CODEX_NON_INTERACTIVE=1` when a legacy
  pre-junction flat directory already exists at
  `%LOCALAPPDATA%\Programs\OpenAI\Codex\bin`. `scripts/setup-codex.ps1` detects
  a non-reparse directory there and moves it to a timestamped backup before
  running `install.ps1`.
- **Linux container constraints (`# UNVERIFIED`)**: Standalone Linux archives
  are static musl builds requiring zero `sudo`, but cloud containers remain
  untested live: set `CODEX_CA_CERTIFICATE` or `SSL_CERT_FILE` behind
  intercepting TLS egress proxies (`claude-code-web`), authenticate headlessly
  via `codex login --device-auth` or API key via stdin, and verify whether
  bundled `bwrap` (`bubblewrap`) requires fallback when user namespaces are
  restricted.
- **Desktop app alpha coexistence off `PATH`**: On macOS,
  `/Applications/ChatGPT.app` (`0.180.0-alpha.5.1`),
  `~/.codex/packages/app-server-daemon/` (`0.178.0-alpha.5`), and discontinued
  `/Applications/Codex.app` (`0.131.0-alpha.9`) ship internal alpha binaries
  off `PATH` and share `~/.codex/`. `setup-codex` protects all three paths
  explicitly and removes only non-preferred CLI channels (`brew uninstall
  --cask codex`, `npm uninstall -g @openai/codex`, `bun remove -g
  @openai/codex`, `winget uninstall --exact --id OpenAI.Codex`) install-first
  after confirming the standalone binary passes `--version >= 0.39.0`.

## Verification

Run verification probes under an isolated temporary `HOME` whenever testing
hooks so observe-mode logs and state markers stay off real `~/.aitools/`.

### Install, upgrade, and PATH check

macOS / Linux (bash):

```bash
which -a codex
codex --version
codex doctor --summary --no-color
CODEX_NON_INTERACTIVE=1 codex update
```

Windows 11 (PowerShell — `# UNVERIFIED` on live Windows 11):

```powershell
Get-Command codex -All | Select-Object -ExpandProperty Source
codex --version
codex doctor --summary --no-color
$env:CODEX_NON_INTERACTIVE = '1'; codex update
```

### Authentication status check (stderr-only)

macOS / Linux (bash):

```bash
codex login status 2>&1
```

Windows 11 (PowerShell — `# UNVERIFIED` on live Windows 11):

```powershell
codex login status 2>&1
Write-Output "ExitCode=$LASTEXITCODE"
```

Expected: exit `0` with stderr `Logged in using ChatGPT` (or active API key
status) when signed in; exit `1` with stderr `Not logged in` when signed out.

### Isolated-HOME hook dispatch smoke probes

With `shared/hooks/hooks-manifest.json` v2.0, `standing-order-guard` runs in
`observe` mode on Codex (`HAK-11`) and skips the 6 dedicated file-op checks
because `capabilities.file_read.codex` is `""`.

macOS / Linux (bash):

```bash
# 1. Clean Bash command -> exit 0, empty stdout and stderr
printf '%s' '{"session_id":"cx-probe","cwd":"/tmp","tool_name":"Bash","tool_input":{"command":"git status"}}' | env HOME=/tmp/ait-codex-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness codex --event PreToolUse --group shell

# 2. Codex-safe shell file read (cat) -> exit 0, empty stdout (file-op checks auto-skipped)
printf '%s' '{"session_id":"cx-probe","cwd":"/tmp","tool_name":"Bash","tool_input":{"command":"cat README.md"}}' | env HOME=/tmp/ait-codex-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness codex --event PreToolUse --group shell

# 3. Universal standing-order violation (&&) in observe mode -> exit 0 + hookSpecificOutput.additionalContext
printf '%s' '{"session_id":"cx-probe","cwd":"/tmp","tool_name":"Bash","tool_input":{"command":"git status && git log"}}' | env HOME=/tmp/ait-codex-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness codex --event PreToolUse --group shell

# 4. Delegation duty guard on spawn_agent -> exit 0 + hookSpecificOutput.additionalContext on gaps
printf '%s' '{"session_id":"cx-probe","cwd":"/tmp","tool_name":"spawn_agent","tool_input":{"prompt":"Check status"}}' | env HOME=/tmp/ait-codex-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness codex --event PreToolUse --group subagent

# 5. SubagentStart dynamic skills list -> exit 0 + [skills-list] additionalContext
printf '%s' '{"session_id":"cx-probe","cwd":"/tmp","agent_type":"worker"}' | env HOME=/tmp/ait-codex-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness codex --event SubagentStart --group subagent_start
```

Windows 11 (PowerShell — `# UNVERIFIED` on live Windows 11):

```powershell
$origHome = $env:USERPROFILE
$probeHome = Join-Path $env:TEMP 'ait-codex-probe'
$dispatch = Join-Path $origHome 'repos\aitools\shared\hooks\dispatch.py'
$env:USERPROFILE = $probeHome

# 1. Clean Bash command -> exit 0, empty stdout and stderr
'{"session_id":"cx-probe","cwd":"C:\\Temp","tool_name":"Bash","tool_input":{"command":"git status"}}' | python $dispatch --harness codex --event PreToolUse --group shell

# 2. Codex-safe shell file read (cat) -> exit 0, empty stdout (file-op checks auto-skipped)
'{"session_id":"cx-probe","cwd":"C:\\Temp","tool_name":"Bash","tool_input":{"command":"cat README.md"}}' | python $dispatch --harness codex --event PreToolUse --group shell

# 3. Universal standing-order violation (&&) in observe mode -> exit 0 + hookSpecificOutput.additionalContext
'{"session_id":"cx-probe","cwd":"C:\\Temp","tool_name":"Bash","tool_input":{"command":"git status && git log"}}' | python $dispatch --harness codex --event PreToolUse --group shell

# 4. Delegation duty guard on spawn_agent -> exit 0 + hookSpecificOutput.additionalContext on gaps
'{"session_id":"cx-probe","cwd":"C:\\Temp","tool_name":"spawn_agent","tool_input":{"prompt":"Check status"}}' | python $dispatch --harness codex --event PreToolUse --group subagent

# 5. SubagentStart dynamic skills list -> exit 0 + [skills-list] additionalContext
'{"session_id":"cx-probe","cwd":"C:\\Temp","agent_type":"worker"}' | python $dispatch --harness codex --event SubagentStart --group subagent_start

$env:USERPROFILE = $origHome
```

### Opt-in hook registration and `/hooks` trust preview

Preview registration without writing `~/.codex/hooks.json` (on real `HOME`,
drop `--dry-run` / `-DryRun` only when deliberately registering hooks, then run
`/hooks` inside Codex CLI to approve the SHA-256 trust hashes):

macOS / Linux (bash):

```bash
bash scripts/setup-user-hooks.sh --harnesses codex --dry-run
```

Windows 11 (PowerShell — `# UNVERIFIED` on live Windows 11):

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/setup-user-hooks.ps1 -Harness codex -DryRun
```

## Cross-References

- Install methods, version floor, and health flags: `/tool-registry` skill
- Structured operational metadata and governance modes: `/tool-ops` skill
- Delegation practice and mission briefs: `/delegate` skill
- Session scratch directory conventions: `/scratch` skill
- Tool adoption workflow: `/tool-adopt` skill
- Multi-platform evaluation record:
  `reference/evaluations/codex-multiplatform-2026-12-29.md`
- Setup and user fan-out scripts: `scripts/setup-codex.sh`,
  `scripts/setup-codex.ps1`, `scripts/setup-user-codex.sh`,
  `scripts/setup-user-codex.ps1`, `scripts/setup-user-agents.sh`,
  `scripts/setup-user-agents.ps1`
- Hook engine, Codex adapter, validation, and registration:
  `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/codex.py`,
  `shared/hooks/ait_hooks/lib/pre_emit.py`, `shared/hooks/hooks-manifest.json`,
  `scripts/register-hooks.py`, `scripts/setup-user-hooks.sh`,
  `scripts/setup-user-hooks.ps1`
- Governance rules: `.claude/rules/hook-rollout.md`,
  `.claude/rules/managed-file-deployment.md`,
  `.claude/rules/config-file-safety.md`, `.claude/rules/deploy-paths.md`
- Sibling harness operational references: `reference/tool-ops-claude-code.md`,
  `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`
