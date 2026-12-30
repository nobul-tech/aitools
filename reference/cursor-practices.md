# Cursor Practices & Setup Notes

## Intent

### Purpose

Document Cursor IDE configuration, rule and skill loading behavior, project
rule correspondence, and cross-harness interop boundaries for aitools
workspaces.

### Scope

Cursor IDE `.mdc` rules, MCP setup, pre-switch Cursor CLI (`agent`) notes,
`CLAUDE.md` interop behavior (`3.36.4`), project rule correspondence,
`~/.agents/skills/` and `~/.cursor/skills/` skill discovery, and machine MCP
locations. Excludes Grok Build (`agent` CLI) operational details
(`reference/tool-ops-grok-build.md`) and Antigravity operational details
(`reference/tool-ops-antigravity.md`).

### Audience

Agents and maintainers configuring Cursor IDE rules, MCP servers, or skills
across aitools and user workspaces.

Reference notes for Cursor IDE configuration. For project instructions, see the
root `CLAUDE.md`.

v1.2 (2026-12-30, mission `M69a8-004-author-tool-ops`): adds heading-shape
Intent and wraps prose to 80 columns; corrects falsified `CLAUDE.md` interop
(Cursor IDE `3.36.4` never reads `~/.claude/CLAUDE.md` or `~/.cursor/AGENTS.md`
and reads `~/.grok/skills/` under third-party imports); documents always-on
native `~/.agents/skills/` alongside `~/.cursor/skills/` (Hosted Cloud Agent
sync root); and updates Rule Correspondence for native Antigravity user rules
post-bootstrap retirement.
v1.1 (2026-12-11, mission `1d6c-32-w4-1-antigravity-plugin-refs`): co-fixes S-7
skill-source drift under Skills (`shared/skills/` only; 7 vendored
`chrome-devtools-mcp` `v1.16.0` skills plus `chrome-devtools-aitools`
companion), updates Rule Correspondence for `shared/rules/` and
`shared/antigravity/` <!-- path-ref: ignore -->
separation, and cross-references `@reference/tool-ops-grok-build.md` and
`@reference/tool-ops-antigravity.md`.

---

## Rules System

Cursor uses `.mdc` files (Markdown with YAML frontmatter) for AI rules. Three scopes:

| Scope | Location | Synced? |
|-------|----------|---------|
| Project rules | `.cursor/rules/*.mdc` | Yes (via git) |
| User rule files | `~/.cursor/rules/*.mdc` (written by the `setup-user-cursor` fan-out from `~/.aitools/rules`; loaded because `~` is an ancestor of the workspace) | No (per machine) |
| User Rules (UI) | Customize → Rules; stored on the Cursor account | Account |
| Team rules | `.cursor/rules/*.mdc` (shared) | Yes (via git) |

### Rule Frontmatter

```yaml
---
description: When/why this rule applies
globs: "*.py"        # Optional file pattern filter
alwaysApply: true    # true = always active, false = on-demand
---
```

### Best Practices

- Keep rules focused and actionable — concrete instructions, not vague guidelines
- Use `alwaysApply: true` for conventions that apply everywhere
- Use `globs` to scope rules to specific file types (e.g., `"*.py"` for Python)
- Cursor injects matching rules into the AI context automatically
- Template for new projects: `shared/cursor-rules/default.mdc`

## MCP in Cursor

Cursor has its own MCP configuration, **separate from Claude Code**.

| Tool | Config file | Format |
|------|------------|--------|
| Claude Code | `~/.claude.json` | `mcpServers` with `type`, `command`, `args` |
| Cursor | `~/.cursor/mcp.json` (global) or `.cursor/mcp.json` (project) | `mcpServers` with `command`/`args` or `url` |

### Key Differences from Claude Code

- Remote servers use `"url"` key directly (no `--transport http` flag)
- No `type` field needed in the JSON
- Setup is done by writing the JSON file directly (no CLI like `claude mcp add`)
- OAuth flows happen in Cursor's Agent chat when tools are first used

### Setup

```powershell
# Windows
.\scripts\setup-cursor-ide-mcp.ps1

# macOS
bash scripts/setup-cursor-ide-mcp.sh
```

Restart Cursor after running the setup script, then open **Cursor Settings >
Tools & MCP** to verify the servers load and finish Vercel and Webflow OAuth.

## Cursor CLI (`agent` command)

*Product: the Cursor CLI before 2026-12-10. On this Mac `agent` now runs
Grok Build, which reads `~/.grok/config.toml` and never
`~/.cursor/cli-config.json` (`plans/grok-build-context-management.md`
F-12); the macOS installation command below now reinstalls the Node Cursor
CLI and relinks `agent` and `cursor-agent` (baf2-4 report, observation 1;
the Windows command: not tested).*

Cursor has a standalone CLI, separate from the IDE. The command is `agent` (not `cursor`).

### Prerequisites

- **ripgrep (`rg`)** — required at runtime. The CLI shells out to `rg` for code
  search and fails with "Could not find ripgrep (rg) binary" when missing.
  - Windows: `winget install BurntSushi.ripgrep.MSVC`
  - macOS: `brew install ripgrep`
  - The `setup-user-cursor` scripts install this automatically.

### Installation

```powershell
# Windows
irm 'https://cursor.com/install?win32=true' | iex

# macOS
curl https://cursor.com/install -fsS | bash
```

Or use `scripts/setup-user-cursor.ps1` / `.sh` which handles this automatically.

### CLI Config

`setup-user-cursor` step 3 does not write `~/.cursor/cli-config.json`.
An existing file is left unchanged (GB-19). Grok Build reads
`~/.grok/config.toml` and never that file.

Step 6 read-then-merges `profile.json` `grok.config` into
`~/.grok/config.toml`, or into `$GROK_HOME/config.toml` when `GROK_HOME`
is set and non-empty. Every leaf of `grok.config` is managed. Every other
byte of the file is preserved. With no `grok.config` in the profile, the
file is not merged.

`cursor.cli` stays in `profile.json`, because `build-deploy.sh` still
substitutes those defaults into the generated `<userRepoPath>/deploy/`
scripts. The profile-preferences span that holds them is not executed, so
the substitution does not write `cli-config.json`:

```json
"cursor": {
  "cli": {
    "vimMode": true,
    "model": "auto"
  }
}
```

### Key Commands

| Command | What it does |
|---------|--------------|
| `agent` | Start interactive session in current directory |
| `agent --version` | Show CLI version |
| `agent "prompt"` | Start session with initial prompt |

### Rule Sources (Agent CLI)

*Product: the Cursor CLI before the switch to Grok Build (Node bundle
2026.05.21). Grok Build, the agent CLI since 2026-12-10, loads a different
set: `~/.claude/CLAUDE.md`, `~/.claude/rules` and project `.claude/rules`
(whole), `~/.cursor/rules`, `~/.cursor/AGENTS.md`, its native `~/.grok`
sources, and skills (`plans/grok-build-context-management.md` F-2, F-4,
F-10; `@reference/tool-ops-grok-build.md`).*

The Cursor CLI before the switch read rules and context from these locations:

| Source | Location | Notes |
|--------|----------|-------|
| User rule files | `~/.cursor/rules/**/*.mdc`, found by the ancestor walk (workspaces under `~` only) | `@reference/tool-ops-grok-build.md` (Cursor IDE sections) |
| `AGENTS.md` | `<workspace or ancestor>/AGENTS.md` | |
| `CLAUDE.md`, `CLAUDE.local.md` | per ancestor, only with third-party extensibility on | |
| Project rules | `.cursor/rules/*.mdc` | Cursor-specific rules |
| User skills | `~/.cursor/skills/*/SKILL.md` | The `setup-user-cursor` skills fan-out writes here (every skill in `~/.aitools/skills` minus retired) |
| Built-in skills | `~/.cursor/skills-cursor/*/SKILL.md` | 5 Cursor-provided skills |

**Not read by the Cursor CLI before the switch (Node bundle 2026.05.21):**
`~/.claude/CLAUDE.md`, `.claude/rules/`. Grok Build, the agent CLI since
2026-12-10, reads both (F-2, F-4). For
skills, Cursor's docs (cursor.com/docs/skills, read with chrome-devtools
2026-10-27) say "For compatibility, Cursor also loads skills from Claude and
Codex directories: .claude/skills/, .codex/skills/, ~/.claude/skills/, and
~/.codex/skills/"; the page does not separate the IDE and the agent CLI.
Whether the Cursor CLI before the switch read `~/.claude/skills/` (this file
said it did not; date of that check unknown): unknown. Grok Build lists
`~/.claude/skills` in the main session's skills block; a subagent gets no
skills list (F-3; b2eb-1 report (f)).

### User Rules (deprecated workflow)

UI "User Rules" (Customize → Rules) are stored on the Cursor account
(`@reference/tool-ops-grok-build.md`). The harness does not write them; it writes
file-based user rules to `~/.cursor/rules/*.mdc` instead (`setup-user-cursor`).

The automated clipboard-copy workflow (via `setup-user-cursor`) was removed in
v3.11. Cursor project rules (`.cursor/rules/*.mdc`) are auto-loaded and cover
the same ground. If manual User Rules are still needed, copy from
`shared/cursor-rules/user-rules.md` directly.

### CLAUDE.md Interop

Shipped **Cursor IDE `3.36.4`** JS bundles prove Cursor IDE **never reads
`~/.claude/CLAUDE.md`** or **`~/.cursor/AGENTS.md`**, even when **"Include
third party skills, subagents and other configs"** is enabled (`Me7bd-005`).
Instead, at user scope Cursor IDE loads:

- Account **UI User Rules** (**Customize -> Rules**, stored on the account)
- Ancestor-walk `~/AGENTS.md`, and `~/CLAUDE.md` / `~/CLAUDE.local.md` (with
  third-party extensibility on), for workspaces under `~`
- `~/.cursor/rules/**/*.mdc` (recursive ancestor walk for workspaces under `~`;
  plain `.md` ignored; never reads `~/.claude/rules/` or `~/.agents/rules/`)
- Under third-party imports (enabled by default): `~/.claude/skills/`,
  `~/.codex/skills/`, and undocumentedly `~/.grok/skills/` (plus
  `~/.claude/settings.json` hooks and `~/.claude/plugins/`, while ignoring
  `~/.claude.json` MCP)

**Important:** The **Cursor Agent CLI** (`agent`) before it became Grok Build
(Node bundle `2026.05.21`) likewise never read `~/.claude/CLAUDE.md`; it used
the rules loader in `@reference/tool-ops-grok-build.md` "Loading behaviour"
(`.cursor/rules/**/*.mdc`, `AGENTS.md`, and `CLAUDE.md` with third-party
extensibility for the workspace and ancestors). Grok Build, the agent CLI since
`2026-12-10`, **does** read `~/.claude/CLAUDE.md` and `~/.claude/rules/*.md`
(`plans/grok-build-context-management.md` F-2, F-10).

Cursor does **not** resolve `@import` / `@"path"` directives — it reads the
file as-is. Content must be inlined for Cursor to see it.

The generated `<userRepoPath>/deploy/setup-user-claude.sh/.ps1` scripts embed
the build-time template as a fallback and use the live dotprofile when present.
Re-run `scripts/build-deploy.sh` after editing the template (an agent runs it
under an isolated `HOME` only).

## Rule Correspondence

Cursor project rules mirror Claude Code rules for consistency. Update both sets
when changing rules.

| Claude Code | Cursor | Notes |
|------------|--------|-------|
| `.claude/rules/agentic-standards.md` | `.cursor/rules/agentic-standards.mdc` | Identical |
| `.claude/rules/config-file-safety.md` | `.cursor/rules/config-file-safety.mdc` | Condensed |
| `.claude/rules/cross-platform.md` | `.cursor/rules/cross-platform.mdc` | Condensed |
| `.claude/rules/deploy-paths.md` | `.cursor/rules/deploy-paths.mdc` | Near-identical |
| `.claude/rules/documentation-standards.md` | `.cursor/rules/documentation-standards.mdc` | Condensed |
| `.claude/rules/git-safety.md` | `.cursor/rules/git-safety.mdc` | Identical |
| `.claude/rules/hook-rollout.md` | `.cursor/rules/hook-rollout.mdc` | Condensed |
| `.claude/rules/interactive-menus.md` | `.cursor/rules/interactive-menus.mdc` | Condensed |
| `.claude/rules/managed-file-deployment.md` | `.cursor/rules/managed-file-deployment.mdc` | Near-identical |
| `.claude/rules/script-standards.md` | `.cursor/rules/script-standards.mdc` | Condensed; absorbed the former error-handling rule |
| `.claude/rules/smoke-test-pattern.md` | `.cursor/rules/smoke-test-pattern.mdc` | Identical |
| `.claude/rules/tool-lifecycle.md` | — | No project `.mdc` twin; moved back to project scope (2026-12-29, RFI 1 / `#261` Opt 3) with no user-scope fan-out |
| `shared/rules/web-sources.md` | — | No project `.mdc` twin (retired 2026-11-13); Cursor gets it at user scope as `~/.cursor/rules/web-sources.mdc` through the setup-user-cursor rules fan-out |
| `.claude/rules/hook-lifecycle.md` | — | No `.mdc` twin; project rule scoped by `paths:` to the hook sources and their deploy scripts |
| `shared/rules/scratch.md` | — | No project `.mdc` twin; Cursor gets it at user scope as `~/.cursor/rules/scratch.mdc` through the setup-user-cursor rules fan-out (`reference/rules.md` section 6.1) |
| `shared/rules/prompt-turn.md` | — | No project `.mdc` twin; Cursor gets it at user scope as `~/.cursor/rules/prompt-turn.mdc` through the setup-user-cursor rules fan-out |
| `shared/rules/delegation.md` | — | No project `.mdc` twin; Cursor gets it at user scope as `~/.cursor/rules/delegation.mdc` through the setup-user-cursor rules fan-out |
| `shared/rules/subagent-first.md`, `shared/rules/tool-ops.md` | — | No project `.mdc` twin; shared user rules fanned out to `~/.cursor/rules/*.mdc` by `setup-user-cursor` |
| (Antigravity user rules: `~/.gemini/config/AGENTS.md`, `~/.gemini/config/rules/*.md`) | — | Native Antigravity user-scope auto-load (`trigger: always_on` added on fan-out, retiring the `aitools-bootstrap.md` plugin rule under Option AGY-Direct); kept separate from `~/.cursor/rules/*.mdc` |
| (CLAUDE.md Code Conventions) | `.cursor/rules/general.mdc` | Python style, multi-harness hub overview, and governed-data-access alignment |
| (none) | `.cursor/rules/cursor-rule-parity.mdc` | Cursor-only: keeps the twins in step |
| `aitools-workspace`, `frameworks`, `glossary`, `governed-data-access`, `incident-governance` | — | No project `.mdc` twin today: reason not recorded (commander's call: add twins, or record "Claude Code skill triggers only") |

### Changing rules

When adding or modifying a rule in either `.claude/rules/` or `.cursor/rules/`:

1. Make the change in the primary file
2. Mirror or update the corresponding file in the other rules directory
   (including Antigravity updates to lockstep pairs such as
   `documentation-standards` and `general.mdc`)
3. Update the table above if the correspondence changes

## Skills

Cursor supports a Skills system for reusable AI capabilities:

- Project skills live in `.cursor/skills/` (and `.agents/skills/`) directories
- Each skill has a `SKILL.md` file describing what it does
- Skills can include example code, patterns, and instructions
- Useful for encoding project-specific workflows (e.g., "how to add a new API
  endpoint")

In Cursor IDE `3.36.4`, two user-level skill directories load natively as
always-on (`thirdParty: false`): **`~/.agents/skills/`** (universal native root
shared with Antigravity App/CLI, Grok Build, Codex, and OpenCode V2) and
**`~/.cursor/skills/`** (the **Hosted Cloud Agent sync root** — the only user
skill directory synced to Hosted Cursor Cloud Agents). When third-party imports
are enabled (default on), Cursor IDE also loads `~/.claude/skills/`,
`~/.codex/skills/`, and undocumentedly `~/.grok/skills/`.

Every shared harness skill (`shared/skills/` only since S-7; project
`.claude/skills/` and dotprofile `claude/skills/` are not deployed) fans out
from `~/.aitools/skills` (`@reference/skills.md`). The 7 upstream
`chrome-devtools-mcp` `v1.16.0` MCP skills are vendored verbatim in
`shared/skills/` via `scripts/sync-vendored-skills.sh` alongside the
non-colliding `chrome-devtools-aitools` companion skill.

| Tool | User skills location |
|------|----------------------|
| Claude Code | `~/.claude/skills/` (refuses `~/.agents/skills/`) |
| Cursor IDE (`3.36.4`) | `~/.agents/skills/` (always-on native, `thirdParty: false`) and `~/.cursor/skills/` (always-on native; Hosted Cloud Agent sync root); third-party imports also read `~/.claude/skills/`, `~/.codex/skills/`, and `~/.grok/skills/` |
| Grok Build (`2.0.31`) | `~/.agents/skills/` (always-on native, no compat switch), plus `~/.claude/skills/` via compat (`compat.cursor.skills = false` recommended to avoid double-scanning `~/.cursor/skills/`) |
| Antigravity (App `v2.36+` / `agy` `v1.5.16+`) | `~/.agents/skills/` (native rank 4 below `~/.gemini/config/skills/`, with `~/.gemini/config/skills.json` `"exclude"` collision guard against enabled plugins; replaces plugin skills retiring in Wave 2A; `@reference/tool-ops-antigravity.md`) |

Cursor also has 5 built-in skills at `~/.cursor/skills-cursor/` (not managed by
us).

## Machines

| Machine | Cursor Config |
|---------|--------------|
| Windows workstation | `~/.cursor/mcp.json` |
| Mac laptop | `~/.cursor/mcp.json` |

Both machines need their own MCP setup (run
`scripts/setup-cursor-ide-mcp.sh` / `.ps1` on the dev path, or
`<userRepoPath>/deploy/setup-cursor-ide-mcp.*` on MDM, on each machine).

## Cross-References

- Grok Build (`agent` CLI) and Cursor IDE operational behavior:
  `@reference/tool-ops-grok-build.md`
- Antigravity operational behavior and native user-scope delivery:
  `@reference/tool-ops-antigravity.md`
- Rules scopes, loading, and fan-out: `@reference/rules.md`
- Skills scopes, loading, vendoring, and fan-out: `@reference/skills.md`
- Managed user context files: `@reference/managed-context.md`
