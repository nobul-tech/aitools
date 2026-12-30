# shared/

## Intent

### Purpose

State the deployment level of everything under `shared/` so a maintainer knows
where each file lands before editing it.

### Scope

The folder -> target map (`skills`, `rules`, `hooks`, `registries`, `bin`,
`shell`, `cursor-rules`, `claude-shared.md`) and the one-name-one-place rule.
NOT deploy mechanics (`reference/managed-file-deployment.md`). NOT project-level
artifacts (`.claude/`, `.cursor/`, `.agents/`).

### Audience

aitools maintainers and agents editing `shared/`.

## The rule

1. `shared/**` is the source of everything aitools deploys to **user level**
   (`~/.aitools`, `~/.claude`, `~/.agents/skills`, `~/.cursor`,
   `~/.gemini/config`, the shell rc); what it deploys works in every repo. Two
   folders are templates or docs and are not deployed (table below).
2. `.claude/**`, `.cursor/**`, and `.agents/**` are **project level**: they load
   only in sessions on the aitools repo and are never deployed.
3. Everything else (`scripts/`, `reference/`, `registries/`, `plans/`,
   `deploy/`) is aitools source or docs. It reaches a user only through a deploy
   script.

## Where each folder lands

| Source | Deployed to | Deployed by |
|--------|-------------|-------------|
| `shared/skills/<name>/` (each skill's whole directory) | `~/.aitools/skills/<name>/`, fanned out to `~/.claude/skills/<name>/`, `~/.agents/skills/<name>/` (presence-guarded), and `~/.cursor/skills/<name>/` (`cursor-cloud` only); Antigravity collision-guarded via `~/.gemini/config/skills.json` `"exclude"` | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-claude.sh/.ps1`, `scripts/setup-user-agents.sh/.ps1`, `scripts/setup-user-cursor.sh/.ps1`, and `scripts/setup-user-antigravity.sh/.ps1` (`scripts/setup-user-skills.sh/.ps1` is the fallback when `~/.aitools/skills` is absent); embedded by `scripts/build-deploy.sh` (MDM) |
| `shared/rules/*.md` | `~/.aitools/rules/*.md`, fanned out to `~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc`, and `~/.gemini/config/rules/*.md` (`trigger: always_on`, presence-guarded; additive) | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-claude.sh/.ps1`, `scripts/setup-user-cursor.sh/.ps1`, and `scripts/setup-user-antigravity.sh/.ps1`; embedded by `scripts/build-deploy.sh` (MDM) |
| `shared/hooks/` (`dispatch.py`, `ait_hooks/**`, `hooks-manifest.json` v2.0, `legacy/workflow-delegation-guard.sh`; CLI helpers from `scripts/`) | `~/.aitools/hooks/` (CLIs to `~/.aitools/bin/`), registered in `~/.claude/settings.json`, `~/.gemini/config/hooks.json`, and `~/.cursor/hooks.json` | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-hooks.sh/.ps1` (`register-hooks.py`); embedded by `scripts/build-deploy.sh` |
| `shared/claude-shared.md` | `~/.aitools/instructions/USER.md` (rendered once as fallback when dotprofile lacks `claude/CLAUDE.md`), `~/.claude/CLAUDE.md`, `~/.gemini/config/AGENTS.md` (presence-guarded), and `~/.cursor/rules/user-preferences.mdc` (`alwaysApply: true`, presence-guarded) | `scripts/deploy-harness.sh/.ps1` -> `scripts/setup-user-claude.sh/.ps1`, `scripts/setup-user-cursor.sh/.ps1`, and `scripts/setup-user-antigravity.sh/.ps1`; embedded by `scripts/build-deploy.sh` |
| `shared/shell/aliases.sh`, `aliases.ps1` | sourced from the shell rc / PowerShell profile | `scripts/aitools-install.sh/.ps1` |
| `shared/cursor-rules/` | not deployed: templates to paste into Cursor User Rules by hand | none |
| `shared/mcp/README.md` | not deployed: documentation of the MCP setup | none |

Registries stay in `registries/` (decision SD-8-reg); `deploy-harness` copies
them read-only to `~/.aitools/registries/`. User-level skills that read them say
where the files live in their own "Where the files live" section.

## One name, one place

A skill name exists in exactly one of `shared/skills/` (user level),
`.claude/skills/` (project level), or the dotprofile's `claude/skills/`
(personal). To change a skill's level, `git mv` it; never keep two copies
(decision S2L-QA). Pre-commit step 21 (`scripts/check-skill-levels.py`) fails on
a collision. Placement rules: `.claude/rules/documentation-standards.md`
"Skill placement".
