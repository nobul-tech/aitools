# Scripts

## Intent

### Purpose

Give a quick index of the scripts in `scripts/` by role (CLI entry points,
setup, verification, build), state which OS guard each kind carries, and show,
for five of the listed setup scripts, the command that runs each on Windows
and macOS.

### Scope

The CLI entry points, a selection of the setup scripts, the check scripts and
the build script, with usage examples for five setup scripts. It is not a
complete inventory of `scripts/`. Per-tool install detail is in the
`/tool-registry` skill; script conventions are in
`.claude/rules/script-standards.md`.

### Audience

Maintainers and agents looking for the script that does a job, or for the
command that runs a setup script on their platform.

v1.3 (2026-12-31, mission `Med21-002-refs-prune-logging`): Purpose and Scope
agree on usage examples for five setup scripts; the `setup-user-claude` rows
describe the template deploy and the rules and skills fan-outs (was "with
shared import"), and the `build-deploy.sh` row names the dotprofile
`deploy/` (PR #291 review A15). The pre-commit count (A1) still holds.
v1.2 (2026-12-31, mission `Me238-002-md013-alias`): the pre-commit rows give
steps 1-22 plus 4b with 3, 10 and 13 retired (the `.ps1` lacks only step 19),
and the `setup-user-hooks` rows describe hook registration through
`register-hooks.py`.
v1.1 (2026-12-31, mission `Me238-003-batch-b-docs`): corrects the pre-push
step count from 10 to 12, adds the Intent block and wraps prose at 80 columns
(wording unchanged). The earlier text carried no version line.

Setup and utility scripts for configuring AI tooling across machines.

## CLI Entry Points

| Script | Platform | Purpose |
|--------|----------|---------|
| `aitools` | macOS/Linux (bash) | CLI: sync configs, gitpull, install, --addmcp, mcp status |
| `aitools.ps1` | Windows (PowerShell) | CLI: same commands, native PowerShell implementation |
| `aitools-install.sh` | macOS/Linux | Full installer (tools + deploy configs) |
| `aitools-install.ps1` | Windows | Full installer (tools + deploy configs) |

## Setup Scripts

| Script | Platform | Purpose |
|--------|----------|---------|
| `setup-user-claude.ps1` | Windows | Deploys `~/.claude/CLAUDE.md` from the dotprofile template (else `shared/claude-shared.md`) with this machine's profile values, and fans `~/.aitools/rules` and `~/.aitools/skills` into `~/.claude/rules/` and `~/.claude/skills/` |
| `setup-user-claude.sh` | macOS/Linux | Deploys `~/.claude/CLAUDE.md` from the dotprofile template (else `shared/claude-shared.md`) with this machine's profile values, and fans `~/.aitools/rules` and `~/.aitools/skills` into `~/.claude/rules/` and `~/.claude/skills/` |
| `setup-user-mcp.ps1` | Windows | Installs/updates user-level MCP servers for Claude Code |
| `setup-user-mcp.sh` | macOS/Linux | Installs/updates user-level MCP servers for Claude Code |
| `setup-user-cursor.ps1` | Windows | Installs ripgrep and the Cursor CLI; step 6 read-then-merges profile.json grok.config into `~/.grok/config.toml` and does not write `cli-config.json` |
| `setup-user-cursor.sh` | macOS/Linux | Installs ripgrep and the Cursor CLI; step 6 read-then-merges profile.json grok.config into `~/.grok/config.toml` and does not write `cli-config.json` |
| `setup-cursor-ide-mcp.ps1` | Windows | Writes `~/.cursor/mcp.json` with MCP servers for Cursor |
| `setup-cursor-ide-mcp.sh` | macOS/Linux | Writes `~/.cursor/mcp.json` with MCP servers for Cursor |
| `setup-vercelcli.ps1` | Windows | Installs/updates Vercel CLI via npm |
| `setup-vercelcli.sh` | macOS/Linux | Installs/updates Vercel CLI via Homebrew (macOS) or npm (Linux) |
| `setup-pandoc.ps1` | Windows | Installs/updates Pandoc via winget |
| `setup-pandoc.sh` | macOS/Linux | Installs/updates Pandoc via Homebrew |
| `setup-user-hooks.ps1` | Windows | Registers the `~/.aitools/hooks/hooks-manifest.json` hooks in each detected harness's config through `~/.aitools/bin/register-hooks.py` |
| `setup-user-hooks.sh` | macOS/Linux | Registers the `~/.aitools/hooks/hooks-manifest.json` hooks in each detected harness's config through `~/.aitools/bin/register-hooks.py` |

## Verification Scripts

| Script | Platform | Purpose |
|--------|----------|---------|
| `check-lib.sh` | macOS/Linux | Shared library: colors, counters, step formatters (sourced) |
| `check-lib.ps1` | Windows | Shared library (dot-sourced) |
| `check-pre-commit.sh` | macOS/Linux | Pre-commit steps 1-22 plus 4b (3, 10 and 13 retired, always SKIP); `--fix` repairs line endings and exec bits, never builds |
| `check-pre-commit.ps1` | Windows | The same steps except 19; `-Fix` repairs line endings and exec bits, never builds |
| `check-pre-push.sh` | macOS/Linux | 12 pre-push steps, read-only |
| `check-pre-push.ps1` | Windows | 12 pre-push steps, read-only |
| `check-post-push.sh` | macOS/Linux | Post-push steps 1-32 (2, 7, 15 and 28 always SKIP); never reads the frozen aitools `deploy/` |
| `check-post-push.ps1` | Windows | The same steps except 17b |

## Build Pipeline

| Script | Platform | Purpose |
|--------|----------|---------|
| `build-deploy.sh` | bash (cross-platform*) | Generates the MDM scripts into the dotprofile's `deploy/` (`<userRepoPath>/deploy/`, old tree backed up to `deploy.bak.<UTC>/`) from `scripts/` + `shared/`; the aitools `deploy/` is frozen |

\* On Windows, invoke via `bash scripts/build-deploy.sh` (Git Bash) or let
`aitools` handle dispatch. Approved single-language exception -- see
`.claude/rules/cross-platform.md`.

## OS Guards

All scripts include OS guards:

- **Setup scripts** (`.sh`/`.ps1`): Hard-block the wrong platform with an error
  and exit
- **CLI entry points** (`aitools`, `aitools-install.sh`): Detect Windows and
  forward to the `.ps1` variant via `pwsh -File` instead of hard-blocking

This prevents deploy scripts from accidentally running on the wrong platform,
while the CLI entry points provide a seamless cross-platform experience.

## Usage

### User-level CLAUDE.md

```powershell
# Windows
.\scripts\setup-user-claude.ps1

# macOS
bash scripts/setup-user-claude.sh
```

Safe to re-run — backs up the existing file (up to 20 timestamped copies) then
replaces with the latest version.

### Claude Code MCP Servers

```powershell
# Windows
.\scripts\setup-user-mcp.ps1

# macOS
bash scripts/setup-user-mcp.sh
```

Safe to re-run — removes and re-adds each MCP server to ensure latest config.

After running, start a Claude Code session and run `/mcp` to verify servers and
authenticate Vercel + Webflow via OAuth.

### Cursor CLI + User Config

```powershell
# Windows
.\scripts\setup-user-cursor.ps1

# macOS
bash scripts/setup-user-cursor.sh
```

Safe to re-run — checks each step and skips what's already done. Installs
ripgrep (required by Cursor CLI) and the CLI itself if missing. Step 6
read-then-merges profile.json grok.config into `~/.grok/config.toml`. It does
not write `cli-config.json`.

### Cursor MCP Servers

```powershell
# Windows
.\scripts\setup-cursor-ide-mcp.ps1

# macOS
bash scripts/setup-cursor-ide-mcp.sh
```

Safe to re-run — backs up the existing file then replaces with the latest
config.

After running, restart Cursor and go to **Cursor Settings > Tools & MCP** to
verify servers appear and authenticate Vercel + Webflow.

See `shared/mcp/README.md` for details on each server.

### Vercel CLI

```powershell
# Windows
.\scripts\setup-vercelcli.ps1

# macOS
bash scripts/setup-vercelcli.sh
```

Safe to re-run — detects existing install and upgrades or migrates as needed.
On macOS, uses Homebrew for Claude Code PATH compatibility.
