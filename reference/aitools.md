# aitools at a glance

**Intent**: **Purpose**: Show on one page what aitools is: its parts, how
content flows from the repos to a machine and back, and where each thing
lives. It is drawn in ASCII, so a new agent or maintainer gets oriented in
one read. **Scope**: The big picture, the repo map, the learning loop, and
pointers to the detail. NOT component definitions (`reference/harness.md`).
NOT deploy mechanics (`reference/managed-file-deployment.md`,
`.claude/rules/deploy-paths.md`). NOT rule and skill anatomy
(`reference/rules.md`, `reference/skills.md`). NOT install steps
(`README.md`). **Audience**: Anyone new to aitools, every agent that needs
the map before the detail, and the commander when explaining aitools.

v1.0 (2026-11-04)
v1.1 (2026-12-11, mission 1d6c-32-w4-1-antigravity-plugin-refs): adds Antigravity (`shared/antigravity/`, `~/.aitools/antigravity/`, `~/.gemini/config/plugins/aitools/`, `~/.gemini/config/mcp_config.json`, `scripts/setup-antigravity.*`, `scripts/setup-user-antigravity.*`), updates the deployed harness and scope tables for `shared/`-only rules and skills (R-8, S-7) plus vendored skill sync, and cross-references `reference/tool-ops-antigravity.md` and `reference/tool-ops-grok-build.md`.
v1.2 (2026-12-12, mission 689c-1-tool-deps-order): adds `reference/tool-dependencies-and-order.md` to section 7 ("Where to go next").

## In one sentence

aitools installs and manages the lifecycle of AI tools (Antigravity, Claude Code, Cursor / Grok Build, MCP servers and
CLI tools) on every machine and environment supported. It also ships the
**harness**: the rules, skills, hooks, references and registries that make
every agent session in every repo work the same way and start from what
the last session learned.

## 1. The big picture

```
  +-------------------------------+     +-------------------------------+
  | aitools repo   (everyone)     |     | dotprofile  aitools-<user>    |
  |  shared/    user-scope source |     |  profile.json  identity,      |
  |  .claude/   project rules and |     |                machines,      |
  |             skills            |     |                settings       |
  |  scripts/   CLI + setup code  |     |  claude/CLAUDE.md   template  |
  |  reference/ registries/       |     |  claude/rules/ claude/skills/ |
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
  +-----------------------------------------------------------------------+
  | ~/.aitools/   the deployed harness  (deploy-harness, runs first)      |
  |   rules/  skills/  hooks/  reference/  registries/  antigravity/ bin/ |
  |   config.json (generated from profile.json)      logs/                |
  +-----------------------------------+-----------------------------------+
                                      |
         fan-out (setup-user-claude, setup-user-cursor, setup-user-antigravity)
         + setup-user-hooks, -settings, -mcp, -shell, setup-<tool>
                                      |
     +-------------------+------------+-----------+-------------------+
     v                   v                        v                   v
  ~/.claude/        ~/.cursor/             ~/.gemini/config/     the machine
  CLAUDE.md         rules/*.mdc  skills/   plugins/aitools/      CLI tools: gh uv
  rules/  skills/   mcp.json                 plugin.json         go rust typst
  hooks/            AGENTS.md (Grok Build)   rules/  skills/     pandoc python ...
  settings.json                            mcp_config.json       Antigravity (agy,
  MCP servers                                                    Agents UI, IDE)
     |                   |                        |              shell aliases,
     +-------------------+-----------+------------+              PATH block
                                     v
     an agent session in ANY repo: macOS, Windows 11, Linux (Ubuntu);
     local, Claude Code web or Cursor cloud
```

Grok Build settings are `~/.grok/config.toml`, written by `setup-user-cursor` step 6.
Antigravity MCP servers (`~/.gemini/config/mcp_config.json`) are reconciled by
`setup-user-mcp` (`~/.gemini/config/config.json` is inspected read-only and never edited).

The dotprofile wins for personal content (the CLAUDE.md template,
`profile.json`). Under R-8 and S-7, deployed rules and skills come from
`shared/rules/` and `shared/skills/` only; `shared/antigravity/` provides
the isolated `<2 KB` Antigravity bootstrap plugin.

## 2. The learning loop

```
  +------------------------------------------------------------------+
  |                                                                  |
  v                                                                  |
  SESSION START         WORK                     SESSION END         |
  scratch dir           PreToolUse guards:       archive transcript  |
  catch-up, handoff     standing orders,         harvest .scratch/   |
  harness DB            delegation duty,           -> harvesting/    |
  dashboard             glossary                 harness DB          |
                        PostToolUse: .sh fixup   tool-ops audit      |
                        Stop: failure-mode,                          |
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

Hooks and their events: `shared/hooks/hooks-manifest.json` (currently registered in Claude Code; Antigravity sessions self-enforce standing orders per `reference/tool-ops-antigravity.md` until multi-harness hook dispatch ships).

## 3. The harness: five artifact kinds

```
  KIND        LOADS              ANSWERS                LIVES IN
  ---------   ----------------   --------------------   ------------------------
  rule        always in context  what must be true      shared/rules/
                                                        .claude/rules/
                                                        shared/antigravity/rules/
  skill       on demand          how to do it           shared/skills/
                                                        .claude/skills/
  registry    through its skill  the data               registries/
  reference   when pointed to    why, and exact detail  reference/
  hook        on an event        is it happening now?   shared/hooks/
```

They form three governance layers:

```
  PREVENTION  ------->  DETECTION & ENFORCEMENT  --->  AUDIT
  rules, skills,        hooks, pre-commit and      post-push checks, CI on
  CLAUDE.md             pre-push checks            macOS / Linux / Windows,
                                                   incidents (/incident), hook KPI metrics
```

There are five registries, each read and written only through its skill:
tools (`/tool-registry`), tool operations (`/tool-ops`), incidents
(`/incident`), vocabulary (`/glossary`) and frameworks (`/frameworks`).

## 4. Scope: where a source lives decides who it is for

```
  SOURCE                        WRITTEN FOR             REACHES
  ---------------------------   ---------------------   ----------------------
  shared/skills, shared/rules   any repo, any user      every repo (user scope:
                                                        ~/.claude/, ~/.cursor/,
                                                        and collision-guarded
                                                        ~/.gemini/config/plugins/aitools/skills/)
  shared/antigravity/           Antigravity bootstrap   ~/.gemini/config/plugins/aitools/
                                                        (plugin.json + <2 KB rule; never
                                                        fanned to ~/.claude/ or ~/.cursor/)
  .claude/rules, .claude/skills work on aitools itself  aitools (project)
  <dotprofile>/                 one user (profile.json, that user's machines
                                claude/CLAUDE.md)       (claude/{rules,skills} not deployed)
  .cursor/rules                 Cursor in aitools       aitools (project)
```


## 5. Repo map

```
aitools/
|-- CLAUDE.md              orientation for every agent, every session
|-- README.md              install and quick start
|-- ROADMAP.md             in progress / planned / completed
|-- RELEASE_NOTES.md       version history
|
|-- shared/                SOURCE of everything deployed to user scope
|   |-- skills/            user-level skills, one directory each (incl. vendored Chrome DevTools)
|   |-- rules/             user-level rules
|   |-- antigravity/       local Antigravity plugin (plugin.json + <2 KB bootstrap rule)
|   |-- hooks/             harness hooks + hooks-manifest.json
|   |-- claude-shared.md   fallback template for ~/.claude/CLAUDE.md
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
|   |-- deploy-harness.*               fills ~/.aitools (7 directories + config.json)
|   |-- setup-user-*.*                 ~/.claude, ~/.cursor, ~/.gemini/config/plugins/aitools,
|   |                                  mcp (Claude Code + Antigravity), settings, shell
|   |-- setup-<tool>.*                 one .sh/.ps1 pair per managed tool (incl. setup-antigravity.*)
|   |-- sync-vendored-skills.sh        syncs pinned upstream skills (vendored-skills.json)
|   |-- build-deploy.sh                MDM build -> <dotprofile>/deploy/
|   |-- build-package.sh               package build (scaffold)
|   |-- check-*.*                      pre-commit / pre-push / post-push
|   `-- *.py                           harness DB, harvest, session readers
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

```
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
| The components and how they relate | `reference/harness.md` |
| What rules and skills are, and their scopes | `reference/rules.md`, `reference/skills.md` |
| How a file gets deployed (menus, adopt, backups) | `reference/managed-file-deployment.md` |
| The three delivery paths | `.claude/rules/deploy-paths.md` |
| Dotprofile, profile.json, machine profiles | `reference/user-repo.md` |
| Platforms and environments supported | `reference/cross-platform-detail.md` |
| Managed tool dependencies and install/maintenance order | `reference/tool-dependencies-and-order.md` |
| Harness operational behavior (per tool) | `reference/tool-ops-claude-code.md`, `reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md` |
| How the harness grows (frameworks) | `reference/framework-adoption.md` |
| Script conventions | `.claude/rules/script-standards.md` |
| Why it exists (the origins) | `reference/do-what-feels-right.md` |
