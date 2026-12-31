# aitools

## Intent

### Purpose

Introduce the aitools repository, explain its layout and deployment workflows,
and provide quick-start installation and verification commands.

### Scope

Top-level repository overview, directory guide, install/deploy quick start,
`hh` usage, verification checklists, and shell aliases. Detailed specs live in
`reference/` and `.claude/rules/`.

### Audience

Developers, maintainers, and agents encountering or operating the aitools repo.

Cross-machine AI tooling hub — shared configs, rules, skills, hooks, and
scripts for Claude Code, Antigravity, Cursor / Grok Build, and MCP on macOS,
Windows, Linux (Ubuntu), Claude Code web, and Cursor cloud. Supported list:
`reference/cross-platform-detail.md` "Supported platforms and environments".

## What's here

| Directory | Purpose |
|-----------|---------|
| `shared/` | Source of truth for user-level content: `claude-shared.md` (CLAUDE.md template), `skills/`, `hooks/`, `rules/`, `cursor-rules/`, `shell/` aliases, `mcp/` docs |
| `shared/hooks/` | Cross-harness Python hook engine (`dispatch.py`, `ait_hooks/`, `hooks-manifest.json` v2.0 for Claude Code, Antigravity, Cursor, and Tier-2 harnesses; SessionStart/SessionEnd/Stop/PreToolUse/PostToolUse) |
| `scripts/` | `aitools` CLI, installers, setup scripts, `deploy-harness`, `build-deploy.sh` and `build-package.sh` pipelines |
| `deploy/` | Frozen historical shared baseline. `build-deploy.sh` now generates each user's MDM-ready scripts into their **dotprofile repo** (`aitools-<user>/deploy/`), not here |
| `registries/` | Governed JSON registries (tool registry, tool-ops, incidents, glossary, frameworks), accessed through their skills |
| `.claude/rules/` | Claude Code project rules |
| `.cursor/rules/` | Cursor project rules (.mdc format) |
| `reference/` | Setup notes, practices, specs |
| `scripts/check-*.sh/.ps1` | Automated pre-commit, pre-push, and post-push checklists |
| `tests/` | Test suites (CI runs logging, managed-files, profile, claude-mdm, build-deploy) |
| `packaging/` | Payload scripts for `build-package` (macOS PKG, Windows Intune, Linux .deb) |
| `plans/` | Detailed implementation plans for roadmap items |
| `harvesting/` | Harvested session artifacts + manifest |
| `rfcs/` | Design RFCs |
| `.github/workflows/check.yml` | CI: macOS, Linux, Windows jobs |
| `ROADMAP.md` | Active and planned work items |
| `RELEASE_NOTES.md` | Version history and changelog |

## How it works

`shared/` is the single source of truth for shared framework content.
`scripts/build-deploy.sh` reads from `shared/` **and the user's dotprofile
repo**, then embeds the content into self-contained, personalized deploy
scripts written to **`<userRepoPath>/deploy/`** (the user's `aitools-<user>`
repo) — not the shared `aitools/deploy/`, which is now frozen/historical.
Deploy scripts need only bash or PowerShell on the target machine — no repo
clone required. The workflow is: edit `shared/` (framework) or your dotprofile
repo (personal config) → run `build-deploy.sh` (which writes gitignored,
machine-local build output to `<userRepoPath>/deploy/` — not committed) →
deploy the built `deploy/` scripts to endpoints.

A third, parallel path, `scripts/build-package.sh` (v1.0 scaffolding:
`--dry-run` works; package builds are stubs until plan batches B2/B8–B10),
builds installable packages for a fleet of users: a Windows Intune Win32 app
(`.intunewin`), an unsigned macOS PKG (Intune, Jamf) and a Linux `.deb` for
Ubuntu 24.04 and 22.04 (VMs and containers, including Claude Code web and
Cursor cloud). The dev and MDM paths stay as they are. Design:
`plans/build-package/design.md`.

## Quick start

### Install on a new machine

**One-liner (recommended)** — installs prerequisites (package manager + git; on
Windows also PowerShell 7, which runs the installer even when the one-liner
starts in Windows PowerShell 5.1), clones the repo, runs the full installer,
then (interactive only) `aitools user init` to load your dotprofile.
Idempotent; re-run anytime.

macOS/Linux:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/nobul-tech/aitools/main/scripts/bootstrap.sh)"
```

Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/nobul-tech/aitools/main/scripts/bootstrap.ps1 | iex
```

**Manual** — clone the repo and run the installer yourself:

macOS/Linux:

```bash
git clone https://github.com/nobul-tech/aitools.git ~/repos/aitools
bash ~/repos/aitools/scripts/aitools-install.sh
```

Windows (PowerShell):

```powershell
git clone https://github.com/nobul-tech/aitools.git ~\repos\aitools
~\repos\aitools\scripts\aitools-install.ps1
```

After install, the `aitools` command is available:

```bash
aitools                          # Sync configs: pull + rebuild + deploy all
aitools gitpull                  # Update source + deploy + changelog + version tag
aitools gitpull --patch          # Same as gitpull, bump the patch version
aitools install                  # Full setup: install tools + deploy configs
aitools install --skip-gh-auth --repos-path PATH --skip-drive-detection
aitools mcp                      # Show MCP server status
aitools --addmcp vercel          # Enable MCP server for current project
aitools --version                # Show installed and repo version
aitools --dry-run                # Preview without writing files
aitools --force                  # No prompts: managed files take the source version (backups kept)
aitools user init                # Set up user repo, register this machine, session archive hook
aitools user init --alias A      # Register this machine as profile A without a prompt
aitools sessions list [project]  # List archived sessions
aitools sessions archive <id>    # Manually archive a session by ID
aitools sessions move F proj     # Refile an archived session under another project
aitools dashboard [--stop|--status|--snapshot|--background]  # Mission control dashboard server
```

### Deploy to a machine (no repo clone needed)

`build-deploy.sh` generates self-contained, MDM-ready scripts in your dotprofile
repo's `deploy/` (`aitools-<user>/deploy/`). Copy that directory to the
endpoint and run `deploy-harness` **first**: it fills `~/.aitools` (`rules`,
`reference`, `registries`, `hooks`, `skills`, `bin`, `instructions/USER.md`,
`config.json`). Downstream scripts read from it, in the order below (the
order of `deploy_scripts` in `scripts/aitools`): `setup-user-claude`,
`setup-user-opencode`, `setup-user-codex`, `setup-user-agents`,
`setup-user-cursor`, and `setup-user-antigravity` fan
`~/.aitools/{rules,skills,instructions/USER.md}` into each installed harness
(presence-guarded where applicable). `setup-user-opencode` and
`setup-user-codex` run before `setup-user-agents`, so a machine with only the
`opencode` or `codex` CLI has its config directory when the skills fan-out
looks for a consumer. Run before `deploy-harness`, rules fan-outs report
`n/a (no harness rules)` and deploy no rules, and `setup-user-skills` deploys
skills as the fallback (with `~/.aitools/skills` present it deploys nothing and
reports `n/a (fanned out)`).

macOS/Linux:

```bash
bash deploy/deploy-harness.sh          # ~/.aitools harness files + instructions/USER.md (run first)
bash deploy/setup-user-claude.sh       # Claude Code CLAUDE.md + rules + skills fan-out
bash deploy/setup-user-opencode.sh     # OpenCode AGENTS.md + opencode.json instructions (presence-guarded)
bash deploy/setup-user-codex.sh        # Codex AGENTS.md + config.toml (presence-guarded)
bash deploy/setup-user-agents.sh       # Universal ~/.agents/skills/ fan-out (presence-guarded)
bash deploy/setup-user-cursor.sh       # Cursor rules/prefs + skills (cursor-cloud) + Grok config.toml
bash deploy/setup-user-antigravity.sh  # Antigravity AGENTS.md + rules + skills.json guard (presence-guarded)
bash deploy/setup-user-mcp.sh          # Claude Code + Antigravity MCP servers
bash deploy/setup-cursor-ide-mcp.sh    # Cursor MCP servers
bash deploy/setup-user-skills.sh       # Skills fallback (no ~/.aitools/skills) + reverse discovery
bash deploy/setup-user-settings.sh     # settings.json <-> profile.json
bash deploy/setup-user-hooks.sh        # Cross-harness hooks (Claude Code, Antigravity, Cursor, OpenCode)
bash deploy/setup-<tool>.sh            # one per managed tool (e.g. brew, antigravity, codex, opencode, gh-cli, pandoc, rust, typst, uv, python, go, modal, datadog, perl, bash, google-chrome, vercelcli)
```

Windows (PowerShell):

```powershell
.\deploy\deploy-harness.ps1            # ~/.aitools harness files + instructions/USER.md (run first)
.\deploy\setup-user-claude.ps1         # Claude Code CLAUDE.md + rules + skills fan-out
.\deploy\setup-user-opencode.ps1       # OpenCode AGENTS.md + opencode.json instructions (presence-guarded)
.\deploy\setup-user-codex.ps1          # Codex AGENTS.md + config.toml (presence-guarded)
.\deploy\setup-user-agents.ps1         # Universal ~/.agents/skills/ fan-out (presence-guarded)
.\deploy\setup-user-cursor.ps1         # Cursor rules/prefs + Grok config.toml (local uses ~/.agents/skills)
.\deploy\setup-user-antigravity.ps1    # Antigravity AGENTS.md + rules + skills.json guard (presence-guarded)
.\deploy\setup-user-mcp.ps1            # Claude Code + Antigravity MCP servers
.\deploy\setup-cursor-ide-mcp.ps1      # Cursor MCP servers
.\deploy\setup-user-skills.ps1         # Skills fallback (no ~/.aitools/skills) + reverse discovery
.\deploy\setup-user-settings.ps1       # settings.json <-> profile.json
.\deploy\setup-user-hooks.ps1          # Cross-harness hooks (Claude Code, Antigravity, Cursor, OpenCode)
.\deploy\setup-<tool>.ps1              # one per managed tool
```

On an endpoint where `aitools-install` never ran, the MDM `deploy-harness`
still deploys the harness files and skips the config writer cleanly with
`OK "config.json" "n/a (no bootstrap)"` (it needs the bootstrap keys
`reposPath`/`repoPath`).

### Honest harness (`hh`)

`hh` runs **`git pull --ff-only`** first (skip with **`--no-pull`** or
**`HH_NO_PULL=1`** if offline), then **git status** for harness paths
(`shared/`, `deploy/`, `build-deploy.sh`, `.cursorignore`), then **`aitools`**
(unless `-n` / `--status-only`). Use it when you want one habit instead of
remembering pull vs shared vs deploy.

- **Install:** `aitools install` copies `hh` to `~/.local/bin` (macOS/Linux)
  and `hh.ps1` + a `hh` function in PowerShell (Windows). Requires
  `~/.local/bin` on `PATH` (installer usually wires this).
- **Optional pre-commit** (`scripts/githooks/pre-commit`; enable with
  `bash scripts/init-hh-hooks.sh` on macOS/Linux, or
  `git config core.hooksPath scripts/githooks` on any platform): when `shared/`
  or `scripts/build-deploy.sh` is staged, it runs `build-deploy.sh`, which
  rebuilds your **dotprofile** `deploy/` (backup + swap; gitignored
  machine-local build output, not committed). Do not enable it in agent
  worktrees: it runs against the real `HOME`.

### Develop / maintain configs

Work inside the repo to update shared configuration:

macOS/Linux:

```bash
vim shared/claude-shared.md
bash scripts/build-deploy.sh        # rebuilds the dotprofile deploy/ (backs up to deploy.bak.<UTC>/, swaps in only on success)
git add shared/ && git commit -m "Update shared config"
# the dotprofile deploy/ is build output: gitignored, not committed
```

Windows (PowerShell):

```powershell
# Edit shared source files in your editor, then rebuild deploy scripts:
bash scripts/build-deploy.sh             # bash-only build step (uses Git Bash on Windows); rebuilds the dotprofile deploy/ (backup + swap)
git add shared/; git commit -m "Update shared config"   # the dotprofile deploy/ is gitignored build output
```

### Verification checklists

Run before commit, push, and after push -- replaces ad-hoc commands:

macOS/Linux:

```bash
bash scripts/check-pre-commit.sh         # 22 steps (3, 10, 13 retired); --fix repairs line endings, .ps1 BOM, and exec bits
bash scripts/check-pre-push.sh           # 11 steps, read-only (step 7 rebuilds into a temp copy of the dotprofile)
bash scripts/check-post-push.sh          # all post-push steps (1-32; 2, 7, 15 and 28 always SKIP)
```

Windows (PowerShell):

```powershell
.\scripts\check-pre-commit.ps1           # 22 steps (3, 10, 13 retired); -Fix repairs line endings, .ps1 BOM, and exec bits
.\scripts\check-pre-push.ps1             # 11 steps, read-only
.\scripts\check-post-push.ps1            # all post-push steps (1-32; 2, 7, 15 and 28 always SKIP)
```

`--fix` / `-Fix` never runs `build-deploy.sh` (incident #136): it only repairs
line endings of staged `.sh` files (step 4), leading UTF-8 BOMs on staged
`.ps1` files (step 4b), and exec bits of tracked `.sh` files outside the frozen
aitools `deploy/` (step 6). The dotprofile `deploy/` is checked by
`check-pre-push` step 7, which rebuilds into a temporary copy when a dotprofile
is configured (it SKIPs without one). No step of the `check-*` scripts reads
the frozen aitools `deploy/` (incidents #136, #176).

See `reference/` for deeper setup notes and practices.

**Add shell aliases** (optional):

```bash
# bash/zsh — add to ~/.bashrc or ~/.zshrc
source ~/repos/aitools/shared/shell/aliases.sh
```

```powershell
# PowerShell — add to $PROFILE
. "$HOME\repos\aitools\shared\shell\aliases.ps1"
```

Key aliases: `cc` (Claude Code with CLAUDE.md check), `ccr`/`ccs` (resume/pick
sessions), `clip2md` (clipboard to markdown).

**Clipboard to Markdown** (requires pandoc; optional: claude CLI for auto-naming):

```bash
clip2md                          # Auto-name via AI: 250324-garcia-budget.md
clip2md meeting-notes            # Explicit name: meeting-notes.md
```

## Version history

See [RELEASE_NOTES.md](RELEASE_NOTES.md) for the full changelog.

## License

MIT
