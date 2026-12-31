# aitools at a glance

## Intent

### Purpose

Show on one page what aitools is: its parts, how content flows from the repos
to a machine and back, and where each thing lives. It is drawn in ASCII, so a
new agent or maintainer gets oriented in one read.

### Scope

The big picture, the repo map, the learning loop, and pointers to the detail.
Excludes component definitions (`reference/harness.md`), deploy mechanics and
5-harness fan-out guardrails (`reference/deploy-harness-fanout.md`,
`reference/managed-file-deployment.md`, `.claude/rules/deploy-paths.md`), rule
and skill anatomy (`reference/rules.md`, `reference/skills.md`), and install
steps (`README.md`).

### Audience

Anyone new to aitools, every agent that needs the map before the detail, and
the commander when explaining aitools.

v1.6 (2026-12-31, mission `Med21-001-refs-order-harvest`): the section 1
fan-out line follows the run order of PR #298
(`setup-user-{claude,opencode,codex,agents,cursor,antigravity}`), and the
diagram names the `~/.codex/` and `~/.config/opencode/` targets.
v1.5 (2026-12-31): adds OpenCode CLI V2 (`scripts/setup-opencode.*`,
`scripts/setup-user-opencode.*`, `~/.config/opencode/AGENTS.md`,
`opencode.json` and `plugins/aitools/` beside it, and
`reference/tool-ops-opencode.md`) and links
`reference/deploy-harness-fanout.md` (deployed at
`~/.aitools/reference/deploy-harness-fanout.md`) for the full user-scope
fan-out topology, Antigravity Option AGY-Direct budget/collision flow, and
forbidden global paths.
v1.4 (2026-12-30): adds OpenAI Codex CLI (`scripts/setup-codex.*`,
`scripts/setup-user-codex.*`, `~/.codex/{AGENTS.md,config.toml,hooks.json}`,
and `reference/tool-ops-codex.md`).
v1.3 (2026-12-30): updates for Option AGY-Direct (RFIs `e7bd-14`, `e7bd-15`,
`e7bd-28`) and cross-harness fan-out (RFIs `e7bd-16`, `e7bd-17`) -- retires
the former Antigravity bootstrap plugin, adds `setup-user-agents`
(`~/.agents/skills/`), staged `~/.aitools/instructions/USER.md`, native
`~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}`,
`~/.cursor/rules/user-preferences.mdc`, the `cursor-cloud` skill gate,
`[compat.cursor] = false` fleet defaults in `~/.grok/config.toml`, and
multi-harness `dispatch.py` hooks.
v1.2 (2026-12-12, mission `689c-1-tool-deps-order`): adds
`reference/tool-dependencies-and-order.md` to section 7 ("Where to go next").
v1.1 (2026-12-11, mission `1d6c-32-w4-1-antigravity-plugin-refs`): adds
Antigravity (`~/.gemini/config/mcp_config.json`, `scripts/setup-antigravity.*`,
`scripts/setup-user-antigravity.*`), updates deployed harness and scope tables
for `shared/`-only rules and skills (R-8, S-7) plus vendored skill sync, and
cross-references `reference/tool-ops-antigravity.md` and
`reference/tool-ops-grok-build.md`.
v1.0 (2026-11-04).

## In one sentence

aitools installs and manages the lifecycle of AI tools (Antigravity, Claude
Code, Cursor / Grok Build, OpenAI Codex CLI, OpenCode CLI, MCP servers and CLI
tools) on every machine and environment supported. It also ships the
**harness**: the rules, skills, hooks, references and registries that make
every agent session in every repo work the same way and start from what the
last session learned.

## 1. The big picture

```text
  +-------------------------------+     +-------------------------------+
  | aitools repo   (everyone)     |     | dotprofile  aitools-<user>    |
  |  shared/    user-scope source |     |  profile.json  identity,      |
  |  .claude/   project rules and |     |                machines,      |
  |             skills            |     |                settings       |
  |  scripts/   CLI + setup code  |     |  claude/CLAUDE.md   template  |
  |  reference/ registries/       |     |  sessions/    archived logs   |
  +---------------+---------------+     +---------------+---------------+
                  |                                     |
                  +------------------+------------------+
                                     |
           three delivery paths: same scripts, equivalent result
                                     |
       +-----------------------------+-----------------------------+
       |                             |                             |
   DEV path                      MDM path                    PACKAGE path
   `aitools`, `aitools install`  build-deploy.sh             build-package.sh
   runs scripts/setup-*          -> <dotprofile>/deploy/     .pkg .intunewin .deb
   diff review + adopt           self-contained, no clone    (v1.0 scaffold)
       |                             |                             |
       +-----------------------------+-----------------------------+
                                     |
                                     v
  +-------------------------------------------------------------------------+
  | ~/.aitools/   the deployed harness  (deploy-harness, runs first)        |
  |   rules/  skills/  hooks/  reference/  registries/  bin/                |
  |   instructions/USER.md   config.json (from profile.json)   logs/        |
  +------------------------------------+------------------------------------+
                                       |
      fan-out: setup-user-{claude,opencode,codex,agents,cursor,antigravity}
      + setup-user-{mcp,skills,settings,hooks,shell}, setup-cursor-ide-mcp, setup-<tool>
                                       |
     +-------------------+-------------+--------------+-------------------+
     v                   v                            v                   v
  ~/.claude/        ~/.agents/ + ~/.cursor/    ~/.gemini/config/     the machine
  CLAUDE.md         ~/.agents/skills/          AGENTS.md             CLI tools: gh uv
  rules/  skills/   rules/*.mdc                rules/*.md            go rust typst
  settings.json       user-preferences.mdc       (always_on)         pandoc python ...
  MCP servers       skills/ (cloud only)       skills.json (guard)   Antigravity (agy,
  (~/.claude.json)  mcp.json  hooks.json       mcp_config.json       Agents UI, IDE)
                                               hooks.json            aliases, PATH
  + ~/.codex/ (setup-user-codex): AGENTS.md, config.toml, hooks.json (opt-in)
  + ~/.config/opencode/ (setup-user-opencode): AGENTS.md, opencode.json,
    plugins/aitools/ (hook package, setup-user-hooks)
     |                   |                            |                   |
     +-------------------+-------------+--------------+-------------------+
                                       v
     an agent session in ANY repo: macOS, Windows 11, Linux (Ubuntu);
     local, Claude Code web or Cursor cloud
```

Grok Build settings live at `~/.grok/config.toml`, merged by `setup-user-cursor`
step 6 (presence-guarded on `${GROK_HOME:-~/.grok}`; merges managed
`[compat.cursor] = false` fleet defaults and `profile.json` `grok.config` via
`toml_config_merge` / `Invoke-TomlConfigMerge`). Antigravity MCP servers
(`~/.gemini/config/mcp_config.json`) are reconciled by `setup-user-mcp`;
`setup-user-antigravity` deploys native `AGENTS.md`, `rules/*.md`, and
`skills.json` (`exclude` guard) and backs up/removes legacy `plugins/aitools/`
(`~/.gemini/config/config.json` is inspected read-only and never edited).
`setup-user-codex` (presence-guarded on `~/.codex` or `codex` binary) compiles
`~/.codex/AGENTS.md` (`<= 65,536 B`) from `~/.aitools/instructions/USER.md` and
non-retired `~/.aitools/rules/*.md`, merges `~/.codex/config.toml` via
`toml_config_merge` (`project_doc_max_bytes = 65536`, `[features] multi_agent =
true`, preserving `[hooks.state]`), relies on universal `~/.agents/skills/`,
and never creates `~/.codex/skills/` or writes Markdown into `~/.codex/rules/`.
`setup-user-opencode` (presence-guarded on `~/.config/opencode` or the
`opencode` binary) deploys `~/.config/opencode/AGENTS.md` from
`~/.aitools/instructions/USER.md`, read-then-merges
`~/.config/opencode/opencode.json` so `instructions` holds
`"~/.aitools/rules/*.md"` (preserving every other key), relies on universal
`~/.agents/skills/`, and never creates `~/.opencode/` or
`~/.config/opencode/skills/`.

The dotprofile wins for personal content (the `CLAUDE.md` template rendered once
into `~/.aitools/instructions/USER.md`, plus `profile.json`). Under R-8 and S-7,
deployed rules and skills come from `shared/rules/` and `shared/skills/` only.
`setup-user-agents` fans shared skills into `~/.agents/skills/` (universal hub
for Antigravity, Cursor, Grok Build, Codex, and OpenCode), while
`setup-user-claude` fans them into `~/.claude/skills/`. For the full 5-harness
fan-out topology, Antigravity budget/collision flow, and forbidden global
paths, see `reference/deploy-harness-fanout.md` (deployed to
`~/.aitools/reference/deploy-harness-fanout.md`).

## 2. The learning loop

```text
  +------------------------------------------------------------------+
  |                                                                  |
  v                                                                  |
  SESSION START         WORK                     SESSION END         |
  scratch dir           PreToolUse guards:       archive transcript  |
  catch-up, handoff     standing orders,         harvest .scratch/   |
  harness DB            delegation duty,           -> harvesting/    |
  dashboard             glossary                 harness DB          |
                        PostToolUse: .sh fixup   tool-ops audit      |
                        Stop: checkpoint,                            |
                        command-channel,                             |
                        intelligence                                 |
                                  |                                  |
                                  v                                  |
            harvesting/   handoffs   incidents   decisions           |
                                  |                                  |
                                  v                                  |
            promote into a rule / skill / reference / registry       |
            (a PR to aitools, or [a]dopt in the deploy menu)         |
                                  |                                  |
                                  v                                  |
            the next `aitools` run deploys it to every machine ------+
```

Hooks and their events live in `shared/hooks/hooks-manifest.json` (v2.0),
dispatched through `shared/hooks/dispatch.py` and registered by
`setup-user-hooks` (`scripts/register-hooks.py`) for Tier-1 harnesses Claude
Code (`~/.claude/settings.json`), Antigravity (`~/.gemini/config/hooks.json`),
Cursor (`~/.cursor/hooks.json`), and OpenCode V2 (a generated `plugin-ts`
package in `~/.config/opencode/plugins/aitools/`), plus Tier-2 opt-in Codex
CLI (`~/.codex/hooks.json`, requiring `/hooks` SHA-256 trust approval in
Codex). Antigravity, Cursor, OpenCode, and Codex `PreToolUse` guards default
to `observe` mode (`reference/tool-ops-antigravity.md`,
`reference/tool-ops-opencode.md`, `reference/tool-ops-codex.md`,
`.claude/rules/hook-rollout.md`).

## 3. The harness: five artifact kinds

```text
  KIND        LOADS              ANSWERS                LIVES IN
  ---------   ----------------   --------------------   ------------------------
  rule        always in context  what must be true      shared/rules/
                                                        .claude/rules/
  skill       on demand          how to do it           shared/skills/
                                                        .claude/skills/
  registry    through its skill  the data               registries/
  reference   when pointed to    why, and exact detail  reference/
  hook        on an event        is it happening now?   shared/hooks/
```

They form three governance layers:

```text
  PREVENTION  ------->  DETECTION & ENFORCEMENT  --->  AUDIT
  rules, skills,        hooks, pre-commit and      post-push checks, CI on
  CLAUDE.md             pre-push checks            macOS / Linux / Windows,
                                                   incidents (/incident), hook KPI metrics
```

There are five registries, each read and written only through its skill:
tools (`/tool-registry`), tool operations (`/tool-ops`), incidents
(`/incident`), vocabulary (`/glossary`) and frameworks (`/frameworks`).

## 4. Scope: where a source lives decides who it is for

```text
  SOURCE                        WRITTEN FOR             REACHES
  ---------------------------   ---------------------   ----------------------
  shared/rules/                 any repo, any user      every repo (user scope:
                                                        ~/.claude/rules/*.md,
                                                        ~/.cursor/rules/*.mdc,
                                                        ~/.gemini/config/rules/*.md,
                                                        ~/.codex/AGENTS.md inlined,
                                                        opencode.json instructions)
  shared/skills/                any repo, any user      every repo (user scope:
                                                        ~/.claude/skills/,
                                                        ~/.agents/skills/,
                                                        ~/.cursor/skills/ cloud-only)
  .claude/rules, .claude/skills work on aitools itself  aitools (project)
  <dotprofile>/                 one user (profile.json, that user's machines:
                                claude/CLAUDE.md)       ~/.aitools/instructions/USER.md
                                                        -> ~/.claude/CLAUDE.md,
                                                           ~/.gemini/config/AGENTS.md,
                                                           ~/.cursor/rules/user-preferences.mdc,
                                                           ~/.codex/AGENTS.md,
                                                           ~/.config/opencode/AGENTS.md
                                                        (claude/{rules,skills} not deployed)
  .cursor/rules                 Cursor in aitools       aitools (project)
```

## 5. Repo map

```text
aitools/
|-- CLAUDE.md              orientation for every agent, every session
|-- README.md              install and quick start
|-- ROADMAP.md             in progress / planned / completed
|-- RELEASE_NOTES.md       version history
|
|-- shared/                SOURCE of everything deployed to user scope
|   |-- skills/            user-level skills, one directory each (incl. vendored Chrome DevTools)
|   |-- rules/             user-level rules (fanned to Claude, Cursor, Antigravity, Codex ~/.codex/AGENTS.md;
|   |                      OpenCode reads ~/.aitools/rules through opencode.json instructions)
|   |-- hooks/             harness hooks (dispatch.py, ait_hooks/) + hooks-manifest.json
|   |-- claude-shared.md   fallback template for USER.md / ~/.claude/CLAUDE.md
|   |-- shell/             aliases.sh, aliases.ps1
|   |-- cursor-rules/      Cursor User Rules to paste by hand (not deployed)
|   `-- mcp/               MCP setup notes (not deployed)
|-- .claude/               project scope: rules, skills, commands
|-- .cursor/rules/         Cursor (.mdc) twins of the project rules
|
|-- scripts/               the code
|   |-- aitools  aitools.ps1           CLI entry points
|   |-- aitools-install.*  bootstrap.* installers
|   |-- aitools-lib.*  check-lib.*     shared libraries
|   |-- deploy-harness.*               fills ~/.aitools (6 dirs + instructions/USER.md + config.json)
|   |-- setup-user-*.*                 ~/.claude, ~/.agents/skills, ~/.cursor, ~/.gemini/config,
|   |                                  ~/.codex, ~/.config/opencode, mcp (Claude Code + Antigravity),
|   |                                  settings, hooks, shell
|   |-- setup-<tool>.*                 one .sh/.ps1 pair per managed tool (incl. setup-antigravity.*,
|   |                                  setup-codex.*, setup-opencode.*)
|   |-- sync-vendored-skills.sh        syncs pinned upstream skills (vendored-skills.json)
|   |-- build-deploy.sh                MDM build -> <dotprofile>/deploy/
|   |-- build-package.sh               package build (scaffold)
|   |-- check-*.*                      pre-commit / pre-push / post-push
|   `-- *.py                           harness DB, harvest, session readers, register-hooks, checks
|-- tests/                 one suite per area; CI runs them on 3 OSes
|-- packaging/             package launchers: macos/ windows/ linux/
|-- .github/workflows/     CI
|
|-- registries/            governed JSON (through its skill only)
|-- reference/             the detail behind the rules (this file)
|-- plans/                 multi-session plans
|-- rfcs/                  design RFCs
|
|-- harvesting/            harvested session artifacts, to promote
|-- .aitools/channel/      agent-to-agent files, handoffs, carry-forward
|-- deploy/                FROZEN historical MDM baseline (do not edit)
`-- .scratch/              per-session temp files (gitignored)
```

## 6. The commands you use

```text
  aitools                 pull, rebuild, deploy everything      (daily)
  aitools install         install or upgrade tools, then deploy (new machine)
  aitools user init       connect the dotprofile, register this machine
  aitools --force         no prompts: the source wins (backups kept)
  aitools --dry-run       show what would change
  hh                      git pull, harness git status, then aitools
```

Both platforms, every flag: `README.md` "Quick start".

## 7. Where to go next

| You want | Read |
|----------|------|
| User-scope staging and 5-harness fan-out map (ASCII) | `reference/deploy-harness-fanout.md` |
| The components and how they relate | `reference/harness.md` |
| What rules and skills are, and their scopes | `reference/rules.md`, `reference/skills.md` |
| How a file gets deployed (menus, adopt, backups) | `reference/managed-file-deployment.md` |
| The three delivery paths | `.claude/rules/deploy-paths.md` |
| Dotprofile, profile.json, machine profiles | `reference/user-repo.md` |
| Platforms and environments supported | `reference/cross-platform-detail.md` |
| Managed tool dependencies and install/maintenance order | `reference/tool-dependencies-and-order.md` |
| Harness operational behavior (per tool) | `reference/tool-ops-claude-code.md`, `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`, `reference/tool-ops-codex.md`, `reference/tool-ops-opencode.md` |
| How the harness grows (frameworks) | `reference/framework-adoption.md` |
| Script conventions | `.claude/rules/script-standards.md` |
| Why it exists (the origins) | `reference/do-what-feels-right.md` |
