# MCP Server Configurations

MCP servers used across projects. Each AI tool has its own MCP config — they are **not shared**.

## Architecture

All three managed servers are configured at user level per installed harness. Default enablement varies by harness:

| Server | Transport | Claude Code | Cursor / Grok Build (`agent` CLI) | Antigravity |
|--------|-----------|-------------|-----------------------------------|-------------|
| Chrome DevTools | stdio (local, `--isolated`) | **Enabled** (`chrome-devtools`) | **Enabled** (`chrome-devtools`) | **Enabled** (`chrome-devtools-mcp`, unless owned by an enabled plugin) |
| Vercel | Streamable HTTP (remote) | **Enabled** (legacy `MCP(vercel)` deny retired) | Disabled per project (`agent mcp disable`; enable via `aitools --addmcp vercel`) | Disabled on first create (`"disabled": true`; user toggle preserved) |
| Webflow | Streamable HTTP (remote) | **Enabled** (legacy `MCP(webflow)` deny retired) | Disabled per project (`agent mcp disable`; enable via `aitools --addmcp webflow`) | Disabled on first create (`"disabled": true`; user toggle preserved) |

## Config Files

| Tool | User-level servers | User-level disable / guard | Project enable / override |
|------|-------------------|----------------------------|---------------------------|
| Claude Code | `~/.claude.json` | `~/.claude/settings.json` (`permissions.deny`; obsolete `MCP(vercel)`/`MCP(webflow)` rules purged by `setup-user-settings`) | `.claude/settings.local.json` |
| Cursor / Grok Build (`agent` CLI, formerly Cursor CLI) | `~/.cursor/mcp.json` | `agent mcp disable` (per-project) | `agent mcp enable` or `.cursor/mcp.json` |
| Antigravity | `~/.gemini/config/mcp_config.json`; plugin `mcp_config.json` | Per-server `"disabled": true` in `mcp_config.json`; 3-state enabled-plugin collision guard | Toggle in Antigravity MCP UI or edit `"disabled"` in `~/.gemini/config/mcp_config.json` |

## Enable/Disable Mechanisms

### Claude Code

- `setup-user-mcp` registers `chrome-devtools`, `vercel`, and `webflow` at user scope via `claude mcp add --scope user` and does **not** edit `~/.claude/settings.json`.
- `setup-user-settings` purges obsolete `MCP(vercel)` and `MCP(webflow)` deny rules from `~/.claude/settings.json` (the earlier v3 user-deny gating is retired).
- If a user explicitly adds a `permissions.deny` rule in `~/.claude/settings.json`, a project-level allow rule in `.claude/settings.local.json` (written by `aitools --addmcp <server>`) overrides it for that project:
  ```json
  { "permissions": { "allow": ["MCP(vercel)"] } }
  ```

### Cursor / Grok Build (`agent` CLI, formerly Cursor CLI)

- **Disable**: `agent mcp disable vercel`
- **Enable**: `agent mcp enable vercel`
- **List**: `agent mcp list`
- Alternatively, add the server to project `.cursor/mcp.json` (project config overrides user-level disabled state).

### Antigravity

- **Config file**: `~/.gemini/config/mcp_config.json` (read-then-merge managed by `setup-user-mcp.sh/.ps1` whenever `~/.gemini/config` exists or `agy` is on `PATH`, independently of whether `claude` CLI is installed).
- **Streamable HTTP (`serverUrl` + `disabled`)**: `vercel` and `webflow` use `"serverUrl"` (not `"url"`, though an existing `"url"` with the identical canonical URL is treated as equivalent on read) and `"disabled": true` on first create. Subsequent runs preserve the user's `"disabled"` state and extra fields.
- **`chrome-devtools-mcp` key with `--isolated`**: Antigravity uses the server key `chrome-devtools-mcp` with `--isolated` (plus D-CHR2 headless/no-sandbox flags in `claude-code-web` and any `profile.json` `mcp.chromeDevtoolsArgs`). Legacy `chrome-devtools` keys are deduplicated so Chrome never double-spawns; user-added extra flags are preserved.
- **3-state enabled-plugin collision guard**: before writing any managed server key, `setup-user-mcp` inspects `~/.gemini/config/config.json` and installed plugin manifests (`plugin.json` / `.antigravity-plugin/plugin.json`) read-only (never edits `config.json`):
  1. `config.json.plugins[<dir>].enabled === false` -> plugin disabled
  2. `config.json.plugins[<dir>].enabled === true` -> plugin enabled
  3. `enabled` omitted (or plugin absent from `config.json.plugins`) -> enabled unless the plugin's `plugin.json` sets `"disabled": true`

  If an enabled plugin (such as Antigravity's built-in `chrome-devtools-plugin`) already declares that MCP server key in its `mcp_config.json`, `setup-user-mcp` skips writing it to `~/.gemini/config/mcp_config.json` to avoid duplicate-server collisions.

## Setup

### All Servers (user-level)

Configured automatically by `aitools install` (and `aitools` sync), which runs:

```powershell
# Windows
.\scripts\setup-user-mcp.ps1        # Claude Code + Antigravity
.\scripts\setup-cursor-ide-mcp.ps1  # Cursor / Grok Build
```

```bash
# macOS / Linux
bash scripts/setup-user-mcp.sh        # Claude Code + Antigravity
bash scripts/setup-cursor-ide-mcp.sh  # Cursor / Grok Build
```

### Per-Project Enable

```bash
cd ~/repos/my-project
aitools --addmcp vercel            # Enable vercel
aitools --addmcp vercel webflow    # Enable both
aitools mcp                        # Check status
```

```powershell
Set-Location "$env:USERPROFILE\repos\my-project"
aitools --addmcp vercel            # Enable vercel
aitools --addmcp vercel webflow    # Enable both
aitools mcp                        # Check status
```

For Claude Code, this creates/merges `.claude/settings.local.json` with allow rules.
For Cursor / Grok Build (`agent` CLI), this runs `agent mcp enable` or falls back to project `.cursor/mcp.json`.

## Servers

| Server | Package/URL | Auth |
|--------|-------------|------|
| Chrome DevTools | `chrome-devtools-mcp@latest` (npx) | None |
| Vercel | `https://mcp.vercel.com` | OAuth (browser) |
| Webflow | `https://mcp.webflow.com/mcp` | OAuth (browser) |

**Skills:** Upstream `chrome-devtools-mcp` skills (`chrome-devtools`, `a11y-debugging`, and the full v1.16.0 MCP skill set) are vendored verbatim in `shared/skills/` and deployed to `~/.claude/skills/` (Claude Code) and `~/.cursor/skills/` (Cursor) by the skills fan-out (`setup-user-claude`, `setup-user-cursor`; `reference/skills.md`). Antigravity ships its own built-in `chrome-devtools-plugin` skills, so aitools customizations live in the non-colliding companion skill `chrome-devtools-aitools` rather than editing vendored upstream skills or colliding with the built-in plugin. The fallback `setup-user-skills` (used when `~/.aitools/skills` does not exist) embeds the skill content inline in its MDM copy (self-contained, no repo needed).
Source: https://github.com/ChromeDevTools/chrome-devtools-mcp/tree/main/skills

## Post-setup

### Claude Code
1. Start a session and run `/mcp` to verify servers show green status
2. Chrome DevTools needs no auth
3. Vercel and Webflow are registered at user scope; complete OAuth via `/mcp`

### Cursor / Grok Build (`agent` CLI)
1. Restart Cursor after running setup
2. Go to **Cursor Settings > Tools & MCP** (or run `agent mcp list`) to see servers
3. Vercel/Webflow can be enabled per project via `aitools --addmcp` or toggled in the IDE UI

### Antigravity
1. Confirm `~/.gemini/config/mcp_config.json` contains `chrome-devtools-mcp` (unless owned by the built-in `chrome-devtools-plugin`), `vercel`, and `webflow`
2. To enable `vercel` or `webflow`, set `"disabled": false` (or toggle in Antigravity MCP settings) and complete OAuth
3. Operational details: `reference/tool-ops-antigravity.md`

## Platform Notes

- **Windows**: Chrome DevTools uses `cmd /c npx` wrapper in Cursor and Antigravity JSON configs. Claude Code uses `claude mcp add` with `cmd /c npx`.
- **macOS / Linux**: Chrome DevTools uses `npx` directly across all three harnesses (in `claude-code-web` on Linux, adds `--headless --chromeArg=--no-sandbox` per D-CHR2).
- Vercel and Webflow are remote Streamable HTTP servers — identical URLs across platforms (`url` in Cursor, `serverUrl` in Antigravity).
- OAuth tokens are cached locally per tool and refreshed automatically.

## Concurrency

| Server type | Concurrent sessions | Notes |
|-------------|-------------------|-------|
| stdio (Chrome DevTools) | **Yes with `--isolated`** | Creates throwaway temp Chrome profile per process, auto-cleaned on exit. Without `--isolated`, Chrome profile lock prevents concurrent sessions across Claude Code, Cursor, and Antigravity. |
| HTTP remote (Vercel, Webflow) | Yes | Inherently concurrent -- multiple clients connect to the same remote server simultaneously. No local state conflicts. |

All setup scripts (`setup-user-mcp.*`, `setup-cursor-ide-mcp.*`) configure `--isolated` by default.

## Post-Setup Authentication

Some MCP servers require authentication after setup before they are functional:

| Server | Auth required? | How to authenticate |
|--------|---------------|---------------------|
| Chrome DevTools | No | Connects to local Chrome instance directly |
| Vercel | **Yes -- OAuth** | Claude Code: start session, run `/mcp`, click Vercel auth link. Cursor: Settings > Tools & MCP, click Vercel to authenticate. Antigravity: enable server in MCP settings and complete browser OAuth. |
| Webflow | **Yes -- OAuth** | Same process as Vercel. |

**IMPORTANT:** Vercel and Webflow will appear "configured" in `aitools mcp` and server listings, but **all tool calls will fail** until OAuth is completed. This is a one-time setup per machine per tool (Claude Code, Cursor, and Antigravity each need their own auth).

## Documentation Sources

See the `/tool-registry` skill (`mcpServers` entries) for official documentation links and verified install commands, and `reference/tool-ops-antigravity.md` for Antigravity operational details.
