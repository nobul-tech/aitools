# Cursor Practices & Setup Notes

## Intent

### Purpose

Document Cursor IDE and CLI configuration, rule and skill loading behavior,
MCP setup, project rule correspondence, and cross-harness interop boundaries
for aitools workspaces.

### Scope

Cursor IDE `.mdc` rules, `user-preferences.mdc`, zombie `~/.cursor/AGENTS.md`
relay cleanup, MCP setup, pre-switch Cursor CLI (`agent`) notes,
`~/.grok/config.toml` merge, `CLAUDE.md` interop behavior (`3.36.4`), project
rule correspondence, `~/.agents/skills/` and `cursor-cloud`-gated
`~/.cursor/skills/` skill discovery, and machine MCP locations. Excludes full
Grok Build (`agent` CLI) operational details (`@reference/tool-ops-grok-build.md`),
Antigravity operational details (`@reference/tool-ops-antigravity.md`), and
rule-system design (`@reference/rules.md`).

### Audience

Agents and maintainers configuring Cursor IDE, `setup-user-cursor`,
`.cursor/rules/*.mdc` twins, MCP servers, or skills across aitools and user
workspaces.

Reference notes for Cursor IDE configuration. For project instructions, see the
root `CLAUDE.md`.

v1.5 (2026-12-31, mission `Med21-002-refs-prune-logging`): the local prune
paragraph points to `@reference/skills.md` sections 5.2 and 6.3 instead of
restating the matching rule, and adds the PR #298 backup hygiene; the
Antigravity user-rules row says the `aitools-bootstrap.md` plugin rule was
retired in Wave 2A (PR `#282`).
v1.4 (2026-12-31, mission `Me238-001-cursor-skill-prune`): documents the
local prune of old aitools copies in `~/.cursor/skills/` (RFI `d8de-3`).
v1.3 (2026-12-30, Batches 1-3b): documents shipped
`~/.cursor/rules/user-preferences.mdc` (`alwaysApply: true`, RFI `e7bd-16`),
zombie `~/.cursor/AGENTS.md` relay cleanup, the `cursor-cloud` skill gate
(`~/.cursor/skills/` cloud-only; local uses `~/.agents/skills/`, RFI
`e7bd-17`), presence guards on `~/.cursor` and `~/.grok`, `[compat.cursor] =
false` fleet defaults via `toml_config_merge` / `Invoke-TomlConfigMerge`, and
the `~/.aitools/instructions/USER.md` Rule Correspondence row.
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

Cursor uses `.mdc` files (Markdown with YAML frontmatter) for AI rules. Three
scopes:

| Scope | Location | Synced? |
|-------|----------|---------|
| Project rules | `.cursor/rules/*.mdc` | Yes (via git) |
| User rule files | `~/.cursor/rules/*.mdc` (written by `setup-user-cursor` step 4 when `~/.cursor` exists: harness rules from `~/.aitools/rules/*.md` plus `user-preferences.mdc` from `~/.aitools/instructions/USER.md`; loaded because `~` is an ancestor of the workspace) | No (per machine) |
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

- Keep rules focused and actionable — concrete instructions, not vague
  guidelines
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

# macOS / Linux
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

Cursor has a standalone CLI, separate from the IDE. The command is `agent` (not
`cursor`).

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

# macOS / Linux
curl https://cursor.com/install -fsS | bash
```

Or use `scripts/setup-user-cursor.ps1` / `.sh` which handles this
automatically.

### CLI Config

`setup-user-cursor` step 3 does not write `~/.cursor/cli-config.json`.
An existing file is left unchanged (GB-19). Grok Build reads
`~/.grok/config.toml` and never that file.

Step 6 is presence-guarded on `${GROK_HOME:-~/.grok}` (never creates it; emits
`OK "grok config" "n/a (not installed)"` when absent). When present, it
read-then-merges managed fleet defaults (`[compat.cursor]` `{rules, agents,
skills, hooks, mcps} = false`) plus every leaf of `profile.json` `grok.config`
(profile overrides defaults) into `~/.grok/config.toml` (or
`$GROK_HOME/config.toml`) via `toml_config_merge` / `Invoke-TomlConfigMerge`
(kept backwards-compatible with `grok_config_merge` /
`Invoke-GrokConfigMerge`). Every other byte of the file is preserved. Even
without a dotprofile, managed fleet defaults are applied when `~/.grok` exists.

Legacy `cursor.cli` in `profile.json` is unused since GB-19 (PR `#211` retired
`cursor.cli` substitution in `build-deploy.sh` and pure-extracts
`setup-user-cursor`):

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
(whole), its native `~/.grok` sources, and `~/.agents/skills/` plus
`~/.claude/skills/` (managed fleet defaults set `[compat.cursor] = false` in
`~/.grok/config.toml` so Grok Build does not double-load `~/.cursor/`
alongside `~/.claude/` and `~/.agents/skills/`;
`plans/grok-build-context-management.md` F-2, F-4, F-10;
`@reference/tool-ops-grok-build.md`).*

The Cursor CLI before the switch read rules and context from these locations:

| Source | Location | Notes |
|--------|----------|-------|
| User rule files | `~/.cursor/rules/**/*.mdc`, found by the ancestor walk (workspaces under `~` only) | `@reference/tool-ops-grok-build.md` (Cursor IDE sections); includes `user-preferences.mdc` |
| `AGENTS.md` | `<workspace or ancestor>/AGENTS.md` | `setup-user-cursor` step 4a strips retired `## Agent relay channel` sections from `~/.cursor/AGENTS.md` |
| `CLAUDE.md`, `CLAUDE.local.md` | per ancestor, only with third-party extensibility on | |
| Project rules | `.cursor/rules/*.mdc` | Cursor-specific rules |
| User skills | `~/.cursor/skills/*/SKILL.md` (`cursor-cloud` only); `~/.agents/skills/*/SKILL.md` (local) | `setup-user-cursor` step 5 writes `~/.cursor/skills/` ONLY in `cursor-cloud` (RFI `e7bd-17`); local machines use `~/.agents/skills/` (`setup-user-agents`) |
| Built-in skills | `~/.cursor/skills-cursor/*/SKILL.md` | 5 Cursor-provided skills |

**Not read by the Cursor CLI before the switch (Node bundle 2026.05.21):**
`~/.claude/CLAUDE.md`, `.claude/rules/`. Grok Build, the agent CLI since
2026-12-10, reads both (F-2, F-4). For skills, Cursor's docs
(`cursor.com/docs/skills`, read with chrome-devtools 2026-10-27) say "For
compatibility, Cursor also loads skills from Claude and Codex directories:
.claude/skills/, .codex/skills/, ~/.claude/skills/, and ~/.codex/skills/"; the
page does not separate the IDE and the agent CLI. Whether the Cursor CLI before
the switch read `~/.claude/skills/` is unknown. Grok Build lists
`~/.claude/skills` and `~/.agents/skills` in the main session's skills block; a
subagent gets no skills list (F-3; b2eb-1 report (f)).

### User Rules (deprecated workflow)

UI "User Rules" (Customize → Rules) are stored on the Cursor account
(`@reference/tool-ops-grok-build.md`). The harness does not write them; when
`~/.cursor` exists, `setup-user-cursor` step 4 writes file-based user rules to
`~/.cursor/rules/*.mdc` and emits `~/.cursor/rules/user-preferences.mdc`
(`alwaysApply: true`) from `~/.aitools/instructions/USER.md`.

The automated clipboard-copy workflow (via `setup-user-cursor`) was removed in
v3.11. Cursor project rules (`.cursor/rules/*.mdc`) are auto-loaded and cover
the same ground. If manual User Rules are still needed, copy from
`shared/cursor-rules/user-rules.md` directly.

### CLAUDE.md Interop

Shipped **Cursor IDE `3.36.4`** JS bundles prove Cursor IDE **never reads
`~/.claude/CLAUDE.md`** or **`~/.cursor/AGENTS.md`**, even when **"Include
third party skills, subagents and other configs"** is enabled (`Me7bd-005`
section 1.4; an earlier version of this file incorrectly claimed Cursor IDE
read `~/.claude/CLAUDE.md`). Instead, at user scope Cursor IDE loads:

- Account **UI User Rules** (**Customize -> Rules**, stored on the account)
- Ancestor-walk `~/AGENTS.md`, and `~/CLAUDE.md` / `~/CLAUDE.local.md` (with
  third-party extensibility on), for workspaces under `~`
- `~/.cursor/rules/**/*.mdc` (recursive ancestor walk for workspaces under `~`;
  plain `.md` ignored; never reads `~/.claude/rules/` or `~/.agents/rules/`)
- Under third-party imports (enabled by default): `~/.claude/skills/`,
  `~/.codex/skills/`, and undocumentedly `~/.grok/skills/` (plus
  `~/.claude/settings.json` hooks and `~/.claude/plugins/`, while ignoring
  `~/.claude.json` MCP)

To deliver user-level instructions to Cursor IDE:

- `deploy-harness` renders `<dotprofile>/claude/CLAUDE.md` (else
  `shared/claude-shared.md`) once into `~/.aitools/instructions/USER.md`
  (`MANAGED_NO_REVIEW=true`).
- `setup-user-cursor` step 4 (presence-guarded on `~/.cursor`, never creating
  it) emits `~/.cursor/rules/user-preferences.mdc` with `alwaysApply: true`
  from `~/.aitools/instructions/USER.md` (RFI `e7bd-16`).
- `setup-user-cursor` step 4a safely backs up and strips zombie
  `## Agent relay channel` sections from `~/.cursor/AGENTS.md` (deleting the
  file if empty after stripping, preserving any user-authored content).

**Important:** The **Cursor Agent CLI** (`agent`) before it became Grok Build
(Node bundle `2026.05.21`) likewise never read `~/.claude/CLAUDE.md`; it used
the rules loader in `@reference/tool-ops-grok-build.md` "Loading behaviour"
(`.cursor/rules/**/*.mdc`, `AGENTS.md`, and `CLAUDE.md` with third-party
extensibility for the workspace and ancestors). Grok Build, the agent CLI since
`2026-12-10`, **does** read `~/.claude/CLAUDE.md` and `~/.claude/rules/*.md`
(`plans/grok-build-context-management.md` F-2, F-10); managed fleet defaults
set `[compat.cursor] = false` in `~/.grok/config.toml` so Grok Build does not
also load `~/.cursor/rules/user-preferences.mdc` or `~/.cursor/rules/*.mdc`.

Cursor does **not** resolve `@import` / `@"path"` directives — it reads the
file as-is. Content must be inlined for Cursor to see it.

The generated `<userRepoPath>/deploy/setup-user-claude.sh/.ps1` and
`deploy-harness.sh/.ps1` scripts embed the build-time template as a fallback
and use the live dotprofile when present. Re-run `scripts/build-deploy.sh`
after editing the template (an agent runs it under an isolated `HOME` only).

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
| `shared/rules/web-sources.md` | — | No project `.mdc` twin (retired 2026-11-13); Cursor gets it at user scope as `~/.cursor/rules/web-sources.mdc` through `setup-user-cursor` (Antigravity gets `~/.gemini/config/rules/web-sources.md`) |
| `.claude/rules/hook-lifecycle.md` | — | No `.mdc` twin; project rule scoped by `paths:` to the hook sources and their deploy scripts |
| `shared/rules/scratch.md` | — | No project `.mdc` twin; fanned to `~/.cursor/rules/scratch.mdc` (`reference/rules.md` section 6.1) and `~/.gemini/config/rules/scratch.md` |
| `shared/rules/prompt-turn.md` | — | No project `.mdc` twin; fanned to `~/.cursor/rules/prompt-turn.mdc` and `~/.gemini/config/rules/prompt-turn.md` |
| `shared/rules/delegation.md` | — | No project `.mdc` twin; fanned to `~/.cursor/rules/delegation.mdc` and `~/.gemini/config/rules/delegation.md` |
| `shared/rules/subagent-first.md`, `shared/rules/tool-ops.md` | — | No project `.mdc` twin; shared user rules fanned to `~/.cursor/rules/*.mdc` and `~/.gemini/config/rules/*.md` |
| `~/.aitools/instructions/USER.md` | `~/.cursor/rules/user-preferences.mdc` | User-scope preferences (`alwaysApply: true`, RFI `e7bd-16`), rendered from `<dotprofile>/claude/CLAUDE.md` (else `shared/claude-shared.md`) |
| (Antigravity user rules: `~/.gemini/config/AGENTS.md`, `~/.gemini/config/rules/*.md`) | — | Native Antigravity user-scope auto-load (`trigger: always_on` added on fan-out under Option AGY-Direct; the `aitools-bootstrap.md` plugin rule was retired in Wave 2A (PR `#282`)); kept separate from `~/.cursor/rules/*.mdc` |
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
from `~/.aitools/skills/` to `~/.claude/skills/` (`setup-user-claude`) and
`~/.agents/skills/` (`setup-user-agents`, presence-guarded via
`agents_skills_applicable`), and to `~/.cursor/skills/` ONLY in `cursor-cloud`
(`setup-user-cursor` step 5 gated on `is_cursor_cloud` / `Test-CursorCloud`,
RFI `e7bd-17`; local machines emit `OK "cursor skills" "n/a (uses
~/.agents/skills)"`; `@reference/skills.md`). The 7 upstream
`chrome-devtools-mcp` `v1.16.0` MCP skills are vendored verbatim in
`shared/skills/` via `scripts/sync-vendored-skills.sh` alongside the
non-colliding `chrome-devtools-aitools` companion skill.

On local machines Cursor would load the copies an older fan-out left in
`~/.cursor/skills/` beside `~/.agents/skills/`, so `setup-user-cursor` step 5
backs up and removes them (RFI `d8de-3`; `fanout_prune_local_skills` /
`Invoke-LocalSkillsPrune` in `scripts/aitools-lib.sh` / `.ps1`). Which
directories count as old aitools copies is in `@reference/skills.md` section
5.2. Each one is backed up to `~/.cursor/skills.bak.<UTC>/` before it is
removed: the newest 5 backups are kept and rotated only after a verified copy,
a failed backup leaves no partial copy and no empty backup directory, and on
Windows a copy holding a symlink or junction is kept and ReadOnly files are no
obstacle (`@reference/skills.md` section 6.3, "Backup and removal"). User
skills and symlinks stay; a copy the user changed stays with a warning and an
ACTION row.

| Tool | User skills location |
|------|----------------------|
| Claude Code | `~/.claude/skills/` (`setup-user-claude`; refuses `~/.agents/skills/`) |
| Cursor IDE (`3.36.4`, local) | `~/.agents/skills/` (`setup-user-agents`; always-on native, `thirdParty: false`); `~/.cursor/skills/` gets no fan-out on local machines (`n/a (uses ~/.agents/skills)`; old aitools copies there are backed up and removed); third-party imports also read `~/.claude/skills/`, `~/.codex/skills/`, and `~/.grok/skills/` |
| Cursor Cloud Agents (`cursor-cloud`) | `~/.cursor/skills/` (`setup-user-cursor` step 5; Hosted Cloud Agent sync root) and `~/.agents/skills/` |
| Grok Build (`2.0.31`) | `~/.agents/skills/` (`setup-user-agents`; always-on native, no compat switch), plus `~/.claude/skills/` via compat (fleet default `[compat.cursor].skills = false` avoids double-scanning `~/.cursor/skills/`) |
| Antigravity (App `v2.36+` / `agy` `v1.5.16+`) | `~/.agents/skills/` (`setup-user-agents`; native rank 4 below `~/.gemini/config/skills/`), with `~/.gemini/config/skills.json` `"exclude"` (`"/.agents/skills/<skill-name>"`) guarding enabled non-aitools plugin collisions (`setup-user-antigravity` step 5, RFI `e7bd-28`; replaces retired plugin skills under Option AGY-Direct; `@reference/tool-ops-antigravity.md`) |

Cursor also has 5 built-in skills at `~/.cursor/skills-cursor/` (not managed by
us).

## Machines

| Machine | Cursor Config |
|---------|--------------|
| Windows workstation | `~/.cursor/mcp.json` |
| Mac laptop | `~/.cursor/mcp.json` |

Both machines need their own MCP setup: run
`bash scripts/setup-cursor-ide-mcp.sh` (macOS/Linux) or
`pwsh -File scripts/setup-cursor-ide-mcp.ps1` (Windows) on the dev path, or
`<userRepoPath>/deploy/setup-cursor-ide-mcp.*` (MDM), on each machine.

## Cross-References

- Grok Build (`agent` CLI) and Cursor IDE operational behavior:
  `@reference/tool-ops-grok-build.md`
- Antigravity operational behavior and native user-scope fan-out:
  `@reference/tool-ops-antigravity.md`
- Rules scopes, loading, and fan-out: `@reference/rules.md`
- Skills scopes, loading, vendoring, and fan-out: `@reference/skills.md`
- Managed user context files: `@reference/managed-context.md`
