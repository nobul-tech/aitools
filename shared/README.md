# shared/

**Intent**: **Purpose**: State the deployment level of everything under shared/ so a maintainer knows
where each file lands before editing it. **Scope**: The folder -> target map (skills, rules, hooks,
antigravity, registries, bin, shell, cursor-rules, claude-shared.md) and the one-name-one-place rule.
NOT deploy mechanics (`reference/managed-file-deployment.md`). NOT project-level artifacts (`.claude/`,
`.cursor/`, `.agents/`). **Audience**: aitools maintainers and agents editing shared/.

## The rule

1. `shared/**` is the source of everything aitools deploys to **user level** (`~/.aitools`,
   `~/.claude`, `~/.cursor`, `~/.gemini/config/plugins/aitools/`, the shell rc); what it deploys works
   in every repo. Two folders are templates or docs and are not deployed (table below).
2. `.claude/**`, `.cursor/**`, and `.agents/**` are **project level**: they load only in sessions on
   the aitools repo and are never deployed.
3. Everything else (`scripts/`, `reference/`, `registries/`, `plans/`, `deploy/`) is aitools source or
   docs. It reaches a user only through a deploy script.

## Where each folder lands

| Source | Deployed to | Deployed by |
|--------|-------------|-------------|
| `shared/skills/<name>/` (each skill's whole directory) | `~/.aitools/skills/<name>/`, fanned out to `~/.claude/skills/<name>/` and `~/.cursor/skills/<name>/` | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-claude.sh/.ps1` and `scripts/setup-user-cursor.sh/.ps1` (`scripts/setup-user-skills.sh/.ps1` is the fallback when `~/.aitools/skills` is absent); embedded by `scripts/build-deploy.sh` (MDM) |
| `shared/rules/*.md` | `~/.aitools/rules/*.md`, fanned out to `~/.claude/rules/*.md` and `~/.cursor/rules/*.mdc` (additive) | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-claude.sh/.ps1` and `scripts/setup-user-cursor.sh/.ps1`; embedded by `scripts/build-deploy.sh` (MDM) |
| `shared/hooks/` scripts listed in `hooks-manifest.json` (`.sh`, plus `.py` helpers; some helpers come from `scripts/`) | `~/.aitools/hooks/` and `~/.claude/hooks/`, registered in `~/.claude/settings.json` | `scripts/deploy-harness.sh/.ps1`, `scripts/setup-user-hooks.sh/.ps1`; embedded by `scripts/build-deploy.sh` |
| `shared/antigravity/` (`plugin.json`, `rules/aitools-bootstrap.md`; planned, Wave 2 Task 8) | `~/.aitools/antigravity/`, fanned out to `~/.gemini/config/plugins/aitools/` (presence-guarded on `~/.gemini/config`) | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-antigravity.sh/.ps1` (planned); embedded by `scripts/build-deploy.sh` (MDM) <!-- path-ref: ignore (planned: Wave 2 Task 8) --> |
| `shared/claude-shared.md` | `~/.claude/CLAUDE.md` (fallback when the dotprofile has no template) | `scripts/setup-user-claude.sh/.ps1`; embedded by `scripts/build-deploy.sh` |
| `shared/shell/aliases.sh`, `aliases.ps1` | sourced from the shell rc / PowerShell profile | `scripts/aitools-install.sh/.ps1` |
| `shared/cursor-rules/` | not deployed: templates to paste into Cursor User Rules by hand | none |
| `shared/mcp/README.md` | not deployed: documentation of the MCP setup | none |

Registries stay in `registries/` (decision SD-8-reg); deploy-harness copies them read-only to
`~/.aitools/registries/`. User-level skills that read them say where the files live in their own
"Where the files live" section.

## One name, one place

A skill name exists in exactly one of `shared/skills/` (user level), `.claude/skills/` (project
level) or the dotprofile's `claude/skills/` (personal). To change a skill's level, `git mv` it; never
keep two copies (decision S2L-QA). Pre-commit step 21 (`scripts/check-skill-levels.py`) fails on a
collision. Placement rules: `.claude/rules/documentation-standards.md` "Skill placement".
