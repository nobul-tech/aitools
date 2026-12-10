# 2730-2-config-file report: which settings file Grok Build reads

**Intent**: **Purpose**: a sourced verdict on whether Grok Build (the agent CLI) reads
`~/.grok/config.toml`, `~/.cursor/cli-config.json` or both, which keys it honours, the
precedence, and whether `cli-config.json` is deprecated. **Scope**: this Mac, Grok Build
2.0.15 [unified]; official docs; isolated tests. NOT the Cursor IDE settings.json, NOT
compaction (baf2-5), context sources (2730-3) or reload semantics (2730-4).
**Audience**: baf2-4-settings-source, the session commander, mission baf2-7-profile-deploy.

v1.0, 2026-12-10, mission 2730-2-config-file (agent 20ab316b-c439-47e8-9a88-45412b5a2713),
delegated by baf2-4-settings-source, session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2.
Evidence files: `/Users/new-jose/repos/aitools/.scratch/session-2730-2-cfg/` (scratch; not
tracked; `out-<test>/` per test).

## Verdict

1. **Grok Build does not read `~/.cursor/cli-config.json`.** On the shell route (the Rust CLI:
   `inspect`, `about`, `models`) and on the daemon route (real turns through the agent-host
   service), no key of it changed anything. A malformed copy drew no warning and was left
   byte-identical, and a missing one was never created.
2. **Grok Build reads `$GROK_HOME/config.toml`** (default `~/.grok/config.toml`). Its
   `[models] default` decides the turn's model, and its `[permission]` rules are enforced in
   turns. It wins over `cli-config.json` whenever both are present.
3. **`cli-config.json` is superseded, though I found no page that says "deprecated".** Every
   Cursor CLI doc page I checked redirects permanently (HTTP 308) to the Grok Build docs. That
   includes the CLI configuration page that documented `cli-config.json`, which now lands on
   the Grok Build settings reference, and that reference documents only `config.toml`. The
   Grok Build docs (local and web) never mention `cli-config.json`.
4. **The commander's guess is backwards.** `config.toml` is not "for the old grok". It is the
   settings file of the current Grok Build, and `cli-config.json` is the old Cursor CLI's file.
   On this Mac the Cursor CLI handed `agent` over to Grok Build at 2026-12-10T01:26:17Z, and
   the live `cli-config.json` has not been written since 01:26:14Z, 3 seconds before that.
5. **For baf2-7-profile-deploy:** deploy `profile.json` settings to `$GROK_HOME/config.toml`
   (`~/.grok/config.toml`) using Grok's key names (table below), not to `cli-config.json`.
   The aitools `setup-user-cursor` writes of `version`, `editor`, `permissions`, `model` and
   `hasChangedDefaultModel` into `cli-config.json` have no effect on Grok Build.

## Test matrix

All tests ran isolated (recipe at the end), with binary
`/Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64` (`grok 2.0.15 (f5c6f2a85b5a,
public 1.0.106) [unified]`). In the Route column, "shell" means Grok's Rust CLI commands
(`inspect --json`, `about --json`, `models`, `doctor --json`), and "daemon" means a real
headless turn (`grok -p`), whose model is recorded in
`$GROK_HOME/agent-host/sessions/<id>/session.sqlite`, `ItemTable` key `agentHost:turnModel`
(reader: baf2-5's `sqlite0-peek.py`).

| Test | Home contents | Route | Result (quoted) | Files |
|------|---------------|-------|-----------------|-------|
| a, e | empty | shell | `"configSources":{"layers":[]}`, permissions `"sources":[]`; `about` `"model": "Auto"`; `models` `Default model: default`; no process left; nothing under `.cursor/` | `out-a/`, `out-e/` |
| b | `.cursor/cli-config.json` only (`model.modelId "cliconfig-canary-model"`, `editor.vimMode true`, `permissions.allow ["Shell(echo cliconfig-allow-canary)"]`, `deny`, `channel "alpha"`, `approvalMode`) | shell | identical to the empty home: layers `[]`, sources `[]`, `updateChannel null`, model `Auto` / `default`; file sha unchanged | `out-b/` |
| c | `.grok/config.toml` only (`[cli] channel "alpha"`, `[models] default "configtoml-canary-model"`, `[ui] permission_mode "ask"`, `[keys] vim "all"`, `[permission] allow/deny`) | shell | layer `user: home-c/.grok/config.toml`; `updateChannel {"channel":"alpha","source":"config"}`; permission sources `home-c/.grok/config.toml (config)`, loaded 2; `about` `"model": "configtoml-canary-model"`; `models` `Default model: configtoml-canary-model` | `out-c/` |
| d | both, conflicting (`config.toml` channel `enterprise`, model `configtoml-canary-model`; `cli-config.json` channel `alpha`, model `cliconfig-canary-model`) | shell | `config.toml` only: `updateChannel {"channel":"enterprise","source":"config"}`, model `configtoml-canary-model`, loaded 1 (`config.toml`'s rule only) | `out-d/` |
| m1 | malformed `.cursor/cli-config.json` (`{ "version": 1, "model": { this is not json`) | shell | no warning on any stderr; file sha unchanged; no `.bad` | `out-m1/` |
| g | empty, not signed in | daemon start | `-p` exit 1: `Not signed in. To authenticate without a browser, run: grok login --device-code`; log `connect finished ... "error_kind":"sign_in"`; no `.cursor/` created | `out-g/` |
| r0 | `auth.json` only | shell | `You are logged in with cursor.com.` `Default model: grok-4.7` | `out-r0/` |
| r1 | `auth.json`, `cli-config.json` model `claude-haiku-4-5` (with `selectedModel`, `hasChangedDefaultModel true`), no `config.toml` | daemon | turn ran on the built-in default: `agentHost:turnModel {"modelId":"grok-4.7",...}`; cli-config sha unchanged | `out-r1/` |
| r2 | `auth.json`, `config.toml` `[models] default = "claude-haiku-5-5"`, no `.cursor/` | daemon | `{"modelId":"claude-haiku-5-5",...}`; `.cursor/` still absent after the turn (Cursor's config provider creates `cli-config.json` when it is missing, so it did not run) | `out-r2/` |
| r3 | both: `config.toml` haiku-5-5, `cli-config.json` haiku-4-5 | daemon | `{"modelId":"claude-haiku-5-5",...}`; cli-config sha unchanged | `out-r3/` |
| r4-r9 | allow rules (`echo`, then `touch`) in each file, plus a control with no rule | daemon | inconclusive: the control ran too (r6 `control-canary`, r9 `DONE` and `r9-canary.txt` created). Headless `-p` here ran shell commands without any approval prompt, so allow rules cannot be told apart | `out-r4/`..`out-r9/` |
| r10 | `config.toml` model only; `cli-config.json` `permissions.deny ["Shell(touch r10-canary.txt)","Shell(touch)","Shell(touch *)"]`, `approvalMode "allowlist"` | daemon | deny ignored: reply `DONE`, `proj-r10/r10-canary.txt` created | `out-r10/` |
| r11 | `config.toml` `[permission] deny = ["Bash(touch *)","Shell(touch *)",...]` | daemon | deny enforced: reply `DENIED`, no `r11-canary.txt` | `out-r11/` |
| r12 | `config.toml` haiku-5-5; malformed `cli-config.json` | daemon | turn normal (`DONE`, `claude-haiku-5-5`); malformed file byte-identical (44 bytes), no `.bad`, no warning | `out-r12/` |
| p1-p5, q1 | precedence (next section) | shell | see Precedence | `out-p1/`..`out-q1/` |
| h0, h1 | `HOME` and `GROK_HOME` pointed at different dirs | shell | see A7 | `out-h0/`, `out-h1/` |
| f | mtime and sha of both files before and after every run above | both | no grok command rewrote `cli-config.json` or `config.toml` in any test home (`sha-before.log` = `sha-after.log` everywhere) | every `out-*/` |

## Keys: file | key | honoured by Grok Build? | evidence

| File | Key | Honoured? | Evidence (route) |
|------|-----|-----------|------------------|
| `~/.cursor/cli-config.json` | whole file | **no, never parsed** | malformed file: no warning, untouched (m1 shell, r12 daemon); missing file never created (a, e, g, r2, r5, r6, r9, r11); live file unwritten since the switch (below); static: the host bundle never calls Cursor's `FileBasedConfigProvider` (below) |
| `cli-config.json` | `model.modelId`, `selectedModel`, `hasChangedDefaultModel` | **no** | b, d (shell: model `Auto` / config.toml's); r1, r3 (daemon: `grok-4.7` / config.toml's `claude-haiku-5-5`) |
| `cli-config.json` | `permissions.deny` | **no** | r10 (daemon: denied `touch` ran); b (shell: no permission source) |
| `cli-config.json` | `permissions.allow` | **no** (shell); daemon test inconclusive | b, d (shell: never listed as a source; d loaded only config.toml's rule); r4, r7 ran, but so did controls r6, r9 |
| `cli-config.json` | `channel` | **no** | b (`updateChannel null`), d (`enterprise` from config) (shell). Update-channel key, not a turn setting |
| `cli-config.json` | `approvalMode` | **no effect seen** | r10 (`allowlist` set, deny still not applied) (daemon). Static: no reader |
| `cli-config.json` | `editor.vimMode` | **not testable headless**; static says not read | TUI-only key; the Rust binary's strings have 0 hits for `vimMode`, `hasChangedDefaultModel`, `selectedModel`, `approvalMode`, `serverConfigCache`, `modelSelectionHistory`; host never loads the file |
| `$GROK_HOME/config.toml` | `[models] default` | **yes** | c, d (shell: `about`, `models`); r2, r3, r4..r12 (daemon: `agentHost:turnModel` = `claude-haiku-5-5`) |
| `config.toml` | `[permission] deny` | **yes** | c, d (shell: listed `(config)`); r11 (daemon: `DENIED`, file not created) |
| `config.toml` | `[permission] allow` | **yes** (shell); daemon not separable | c, d (shell: loaded); r5, r8 ran, but so did controls |
| `config.toml` | `[cli] channel` | **yes** | c (`alpha`, source `config`), d (`enterprise`) (shell). Updater key; no turn effect expected |
| `config.toml` | `[ui] permission_mode`, `[keys] vim` | **unknown** (written in c, nothing showed it) | `inspect`, `about` and `models` don't report them; TUI-only or start-mode keys. Observation: headless `-p` ran writes with no approval though 26-config-reference.md says `permission_mode` defaults to `ask` for `grok -p` |
| `$GROK_HOME/managed_config.toml` | `[models] default`, `[cli] channel`, `[permission]` | **yes, below config.toml** | q1 (alone: `managed-canary-model`, `alpha`); p1 (config.toml wins: `user-canary-model`, `enterprise`; both permission sources listed) (shell) |
| project `.grok/config.toml` | `[models]`, `[cli]` | **no** (ignored, as documented) | p1: `project-canary-model` and channel `stable` not applied; layer listed as `project` (shell) |
| project `.grok/config.toml` | `[permission]` | **unexpected: not listed** | p1: permission sources list only managed and user files, loaded 2, while docs say project files contribute `[permission]`. Not tested on the daemon route |
| env `GROK_CONFIG` (inline JSON) | `models.default` | **yes, above config.toml** | p2: `overlay-canary-model`; layer `env_overlay:$GROK_CONFIG (inline)` (shell) |
| env `GROK_CONFIG` | `cli.channel` | **dropped** (not overlay-allowlisted, as documented) | p2: channel stayed `enterprise` (shell) |
| env `GROK_CONFIG_PATH` (TOML file) | `models.default` | **yes** | p5: `overlaypath-canary-model`; layer `env_overlay:overlay-p.toml` (shell) |
| env `GROK_DEFAULT_MODEL` | model | **yes, above the overlay** | p3: `env-canary-model` with `GROK_CONFIG` also set (shell) |
| env `GROK_UPDATE_CHANNEL` | channel | **yes, above config.toml** | p4: `{"channel":"alpha","source":"environment"}` (shell) |

Route caveat (from the parent): an `inspect` / `about` / `models` result shows what the
config resolver computes; only the daemon rows above (r1-r12) show what a turn does. Keys
tested on the daemon route: `models.default` and `[permission] deny` (`config.toml`), and the
model and `permissions.deny` keys of `cli-config.json`. Every other key here is shell-route
evidence only.

## Precedence (highest first)

Observed in tests p1-p5 and q1, d and r3, and consistent with docs 05-configuration.md
"Precedence" and 26-config-reference.md "How to configure":

1. CLI flags (`--model`, `--sandbox`, ...): documented, **not tested**.
2. `GROK_*` environment variables: `GROK_DEFAULT_MODEL` beats the overlay (p3),
   `GROK_UPDATE_CHANNEL` beats `config.toml` (p4).
3. `requirements.toml` / MDM pins: documented, **not tested** (an unreadable one stops Grok
   from starting, per the docs).
4. `GROK_CONFIG` / `GROK_CONFIG_PATH` overlay, allowlisted keys only (`models`, `features`, a
   narrowed `toolset`, `shell_environment_policy` filters): beats `config.toml` for
   `models.default` (p2, p5); `cli.channel` dropped (p2).
5. `$GROK_HOME/config.toml` (default `~/.grok/config.toml`): beats managed (p1).
6. `$GROK_HOME/managed_config.toml` (then `/etc/grok/managed_config.toml` below it, not
   tested): applies when `config.toml` is silent (q1).
7. Built-in defaults: model `grok-4.7` when signed in with cursor.com (r0, r1); `Auto` /
   `default` when not signed in (a, e, b).

Side layers: project `.grok/config.toml` contributes only `[mcp_servers]`, `[plugins]`,
`[permission]`, `[env]`, `[mcp] max_output_bytes` (docs); its `[models]` and `[cli]` were
ignored (p1). **`~/.cursor/cli-config.json` is in no tier.**

Docs quotes (local, read 2026-12-10 09:44-09:47 PST from `/Users/new-jose/.grok/docs/user-guide/`;
the 29-file 2.0.15 set, byte-identical to the current files: sha256 05-configuration.md
`5dbb9687ef17db14...`, 26-config-reference.md `df2ed9bef58d253d...` (141,200 bytes), the same
as the copy the 2.0.15 binary extracted into an isolated home at 09:49:50):

- 05-configuration.md "Precedence": "1. **CLI flags** (e.g. `--yolo`, `--model`, `--sandbox`)
  2. **Environment variables** (e.g. `XAI_API_KEY`, `GROK_MEMORY`) 3. **`requirements.toml` /
  MDM** (org-enforced; clamps every config layer below, including the overlay) 4.
  **`GROK_CONFIG` / `GROK_CONFIG_PATH` overlay** (above `config.toml` and managed, below
  `requirements.toml` / MDM) 5. **config.toml** (`~/.grok/config.toml`) 6.
  **`managed_config.toml`** (org-deployed defaults; below `config.toml`) 7. **Built-in defaults**"
- 05-configuration.md: "Location: `~/.grok/config.toml`. If the file is missing, Grok uses its
  built-in defaults, so you only need to set the values you want to override."
- 26-config-reference.md: "Three files configure Grok Build, and they are written by different
  people." (`config.toml`, `managed_config.toml`, `requirements.toml`), and "Run `grok inspect`
  or `grok inspect --json` to see which files and values won."
- 05-configuration.md `[compat.cursor]`: the only `~/.cursor` reads it documents are "scan
  skills/ and commands/ in ~/.cursor/ ...", "scan ~/.cursor/rules/ ...", "scan ~/.cursor/ for
  named instruction files", "scan ~/.cursor/mcp.json and <cwd>/.cursor/mcp.json", "scan
  ~/.cursor/hooks.json and <cwd>/.cursor/hooks.json". No `cli-config.json`.
- `grep` over every `*.md` under `/Users/new-jose/.grok` for `cli-config`: hits only in
  memory notes, none in the docs (09:47 PST).

## Official web docs (read with chrome-devtools, 2026-12-10 09:52-09:56 PST; headers with curl)

- `https://cursor.com/docs/cli/reference/configuration` answers `308` to
  `https://docs.grok.com/build/settings/reference` (the `.md` form goes to `.../reference.md`).
  Also 308: `cursor.com/docs/cli/reference/permissions` to `docs.grok.com/build/features/permissions`,
  `cursor.com/docs/cli/overview` to `docs.grok.com/build/overview`,
  `cursor.com/docs/cli/installation` to `docs.grok.com/build/overview#install`,
  `cursor.com/docs/cli/using` to `docs.grok.com/build/modes-and-commands`,
  `cursor.com/docs/cli/reference/parameters` to
  `docs.grok.com/build/agents-window/cloud-agent/self-hosted/worker-reference`,
  `cursor.com/llms.txt` to `docs.grok.com/llms.txt` (`redirects.sh`, 09:55).
- https://docs.grok.com/build/settings/reference.md: "This page covers the Terminal UI. For
  the Agents Window, see [the Agents Window config files](/build/agents-window/reference/permissions)."
  and "Project `.grok/config.toml` only contributes **`[mcp_servers]`**, **`[plugins]`**, and
  **`[permission]`**. Other sections belong in user config (`~/.grok/config.toml` or
  `$GROK_HOME/config.toml`)." The page has 0 hits for `cli-config` and `cli.json`.
- https://docs.grok.com/build/settings.md: "Settings are persisted under `~/.grok/config.toml`
  (on Windows, `%USERPROFILE%\.grok\config.toml`). To configure the default home directory,
  you can set `$GROK_HOME`." Scopes table: Environment `GROK_*`; User `~/.grok/config.toml`
  (or `$GROK_HOME/config.toml`); Project `.grok/config.toml`; Managed
  `~/.grok/managed_config.toml`, `/etc/grok/managed_config.toml`; Requirements
  `~/.grok/requirements.toml`, `/etc/grok/requirements.toml`. "To confirm which configs are
  picked up by Grok Build, run the following command: `grok inspect`".
- https://docs.grok.com/build/overview.md: "**The Grok Build TUI runs Grok Build in your
  terminal as the `grok` command.**"
- https://docs.grok.com/build/agents-window/reference/permissions.md (the other surface, the
  desktop app; out of scope under GB-1): "Grok Build reads `permissions.json` from two
  locations: `~/.cursor/permissions.json` # per-user (applies everywhere)
  `<workspace>/.cursor/permissions.json` # per-repo". It has no `cli-config.json` either.
- https://docs.grok.com/llms.txt (662 lines): 0 occurrences of `cli-config`; no Cursor CLI
  migration page (09:54).
- No page I read says in words that `cli-config.json` is deprecated. The deprecation is
  shown by the redirects and by the absence of the file from the docs that replaced the
  Cursor CLI's pages.

## Static evidence (binaries, read-only)

- `agent`, `cursor-agent` (`~/.local/bin/`) and `grok` (`~/.grok/bin/`) all resolve to
  `~/.grok/downloads/agent-host-2.0.15-macos-aarch64` (`ls -la`, 09:47).
- Rust binary strings (`strings.sh`): `cli-config` appears only as the skill name
  `update-cli-config` in the list of Cursor's built-in skills. Cursor CLI keys
  (`hasChangedDefaultModel`, `selectedModel`, `modelSelectionHistory`, `approvalMode`,
  `serverConfigCache`, `vimMode`) have 0 hits; `config.toml` has 342.
- Daemon bundle `~/.grok/runtime/2ed51747.../host-dist/bin/xai-grok-agent-host.cjs`: it embeds
  Cursor's `../cursor-config/dist/` package, whose `getConfigDir()` is
  `CURSOR_CONFIG_DIR`, else `$XDG_CONFIG_HOME/cursor`, else `~/.cursor`, and whose
  `getConfigFilePath()` is `join(getConfigDir(),"cli-config.json")`.
  `FileBasedConfigProvider.loadFromDefaults` reads that file, merges project
  `.cursor/cli.json`, and writes a default file when it is missing. Outside its own module and
  the package's export map, nothing in the bundle references `FileBasedConfigProvider`
  (`callers.pl`, `host-callers2.log`). What the host does use from that package includes
  `PermissionsFileProvider.load` (`~/.cursor/permissions.json`, auto-run instructions,
  `loadUserPermissionsFileAutoRunInstructions`), the login manager and the env proxy. The
  bundle also lists `**/.cursor/**/cli-config.json` among write-protected config paths, which
  guards edits; it does not read the file.
- `~/.grok/runtime/.../cursor-worker/index.js` and `connect-pool-worker.js` (the Cursor
  private worker behind `grok worker`) mention `cli-config`; not tested (out of scope).

## Live evidence (read-only)

- `~/.cursor/grok-switch.json`: `"provider": "cursor-cli"`, `"state": "active"`,
  `"switchedAt": "2026-12-10T01:26:17.254Z"`, previous `"cursorChannel": "lab"`,
  `"cursorVersion": "2026.12.09-ee3ce49"`, `"agentTarget":
  "/Users/new-jose/.local/share/cursor-agent/versions/2026.12.09-ee3ce49/cursor-agent"`, and
  `"grokHost": {"version": "2.0.15", ...}`. The Cursor CLI itself switched `agent` to Grok Build.
- Live `~/.cursor/cli-config.json`: mtime `Dec 9 17:26:14 2026` PST (01:26:14Z), 6,558
  bytes, unchanged through every Grok Build session since then and through my tests.
  `cli-config.json.90257.<uuid>.tmp` (Dec 8 13:33) matches Cursor's `atomicWriteConfig` temp
  name (`<path>.<pid>.<uuid>.tmp`). The `cli-config.json.bak.<UTC>` files match aitools
  `backup_file`'s naming (`setup-user-cursor` writes this file).
- One live `inspect --json` (09:48:07-08 PST, the brief's allowed run) listed one config
  layer, `/Users/new-jose/.grok/config.toml`, and one permission source,
  `/Users/new-jose/repos/aitools/.claude/settings.local.json (settings)`. None came from
  `cli-config.json`. Live mtimes were identical before and after.
- The session commander runs on Claude Opus 5.5, `config.toml`'s `[models] default`, not
  `cli-config.json`'s `claude-haiku-5-5` (lead from the brief; consistent with r1-r3).

## Assumptions: end states

- **A2 (GROK_HOME relocates all user state): verified, for what my runs touch.** Each run
  wrote docs, logs, `agent_id`, the runtime, `agent-host/sessions/` and the auth lookup under
  the test `GROK_HOME`. The log shows
  `"grok_home":"<scratch>/home-a/.grok","HOME":"<scratch>/home-a",...` and the auth path under
  the test home. Live `~/.grok/config.toml` and `~/.cursor/cli-config.json` were unchanged and
  no socket appeared in `~/.grok` (`final-check.sh`, 18:03:22Z). Not alone sufficient:
  `~/.claude` and `~/.cursor` follow `HOME` (A7), and the inherited `GROK_*` variables of the
  live session must be cleared (`env -i`).
- **A3 (an isolated home without auth can still inspect): verified.** `inspect`, `about`,
  `models` and `doctor` work signed out (a, b-e). Turns need auth: `-p` exits 1 `Not signed in`
  (g). With `auth.json` copied into the test home (per the parent's relayed order, 09:55),
  turns work (r0-r12).
- **A6 (Grok Build reads cli-config.json at all): falsified** for Grok Build turns and the
  shell commands (all the evidence above). Not covered: `grok worker` (the bundled Cursor
  worker), and the old Cursor CLI binary still on disk, which would read the file if run
  directly.
- **A7 (HOME decides ~/.cursor and ~/.claude): verified.** h1: `HOME=home-h`,
  `GROK_HOME=home-h2/.grok` gave model `grokhome-canary-model` (from `home-h2`) and project
  instructions `home-h/.claude/rules/h-claude-canary.md` and
  `home-h/.cursor/rules/h-cursor-canary.mdc` (from `HOME`). h0 (same `HOME`, default
  `GROK_HOME`) gave `homedotgrok-canary-model`.

## Isolation recipe (works; for 2730-3 and 2730-4)

```bash
S=/Users/new-jose/repos/aitools/.scratch/session-<you>
H=$S/home-<x>; P=$S/proj-<x>
mkdir -p "$H/.grok" "$P" "$S/tmp-<x>"
git init -q "$P"     # its own repo root, else the project root is the aitools repo
# only if the test needs a turn (parent's order: auth into the scratch home only):
cp /Users/new-jose/.grok/auth.json "$H/.grok/auth.json"; chmod 600 "$H/.grok/auth.json"
cd "$P"
env -i HOME="$H" GROK_HOME="$H/.grok" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  USER=new-jose LOGNAME=new-jose SHELL=/bin/zsh TERM=dumb TMPDIR="$S/tmp-<x>/" \
  perl -e 'alarm shift; exec @ARGV' 60 \
  /Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64 \
  inspect --json --leader-socket "$H/leader-test.sock"
# a turn: replace `inspect --json` with
#   -p "<prompt>" --output-format json --no-memory --max-turns 4
# the turn's model: $H/.grok/agent-host/sessions/<id>/session.sqlite, ItemTable agentHost:turnModel
```

Put it in a scratch script (it is multi-line). Notes:

- `env -i` is required. Shells inside a Grok Build session inherit about 25 variables,
  including `GROK_HOST_SERVER_REMOTE_SETTINGS_FILE=/Users/new-jose/.grok/agent-host/daemon-53579-...`,
  `GROK_SESSION_ID`, `GROK_AGENT=1`, `CURSOR_API_ENDPOINT`, `GROK_PERMISSION_*`.
- A later assignment wins in `env -i` (h1 overrode `GROK_HOME` that way).
- Processes: the shell commands start none. Each `-p` turn starts the grok process plus one
  more whose environment carries the test `GROK_HOME` (the per-run daemon), and both exit with
  the run. Find them with `ps eww -p <pid> | grep -F "GROK_HOME=$H/.grok"`; stop only those.
- Disk: each home unpacks its own runtime, about 350-370 MB (`du -sh home-r1` 370M, `home-b`
  350M; this mission's scratch is 7.8 GB).
- Any grok invocation writes its `GROK_HOME` (docs at least), so never run one against the real
  home (standing order, 09:55).

## Unknown

- Whether `[ui] permission_mode`, `[keys] vim` and the other TUI-only `config.toml` keys apply
  in a session: no headless observable; not tested.
- Why headless `-p` ran writes with no approval in a home with no `permission_mode` (r9),
  against the docs' `ask` default for `grok -p`: not investigated (baf2-7 should not rely on
  allow rules being needed headless).
- Why project `.grok/config.toml` `[permission]` was not listed as a permission source (p1).
- CLI flags and `requirements.toml` / MDM tiers: not tested.
- Whether `grok worker` (Cursor worker) reads `cli-config.json`: static hint only; not tested.
- Whether `/settings` or any TUI action writes `config.toml` or `cli-config.json`: documented
  for `config.toml` (05-configuration.md "How Grok saves `config.toml`"); not tested headless.
- A Windows or Linux run: everything here is macOS arm64 only.
