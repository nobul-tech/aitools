# Governed Vocabulary

**Intent**: **Purpose**: Document the framework for maintaining
consistent terminology across the harness — how terms are defined,
how they compose, and how the glossary is maintained. **Scope**: The
composition convention, glossary maintenance process, and source
disciplines. NOT the word list (that's in
`@.claude/rules/glossary.md`). NOT the definitions (the `/glossary` skill
gates access to the definitions registry). NOT the registry convention (that's in
`@reference/framework-three-layer-governance.md`). NOT the
cross-reference convention (that's in
`@reference/framework-adoption.md`). **Audience**: Agents adding new
terms, agents resolving terminology ambiguities, framework adoption
work.

## Source Disciplines

- **Ubiquitous language** (Eric Evans, Domain-Driven Design) — every
  term used across the system has one definition, in one place. All
  participants use the same vocabulary. The glossary is the governance
  mechanism.
- **Faceted classification** (S.R. Ranganathan) — terms decompose
  into independent facets that compose together. Don't enumerate every
  combination — define base terms and modifiers, let them compose.

## How We Adopted It

- **Single source of truth** → the `/glossary` skill gates access to
  the definitions registry. No other file redefines a governed term.
- **Always in context** → `@.claude/rules/glossary.md` lists every
  governed term so agents see them every session without loading a
  skill or reading a reference file.
- **Faceted composition** → base artifacts compose with scope modifiers
  instead of enumerating every combination (see convention below).

## Composition Convention

Base artifacts combine with scope modifiers:
`<modifier> <artifact>` = specific harness artifact.

### Scope modifiers

| Modifier | Meaning |
|----------|---------|
| project | In a repo's `.claude/` or `.cursor/`; loaded by that repo's sessions only. Not deployed to user scope since 2026-11-06 (decision R-8 supersedes R-4; only `shared/rules/` and `shared/skills/` reach `~/.aitools/` and user scope — see `@reference/rules.md` sections 5 and 7) |
| shared | In `shared/` in the aitools repo — source of everything aitools deploys to user level (`~/.claude`, `~/.cursor`, `~/.aitools`) |
| dotprofile | In the user's `aitools-<username>` repo, personal source |
| user | Deployed to `~/`, active on the machine |

### Base artifacts

| Artifact | What it is |
|----------|-----------|
| alias | Shell alias file (`shared/shell/` or deployed to profile) |
| claude | CLAUDE.md file at the given scope |
| config | JSON or TOML configuration file (`settings.json`, `config.json`, `mcp.json`, `~/.grok/config.toml`, `~/.gemini/config/mcp_config.json`, `~/.gemini/config/hooks.json`) |
| hook | Hook script (`.sh` in `shared/hooks/` or `~/.claude/hooks/`) |
| rule | Rule file (`.md` in `.claude/rules/`, `shared/rules/`, the dotprofile `claude/rules/`, `~/.aitools/rules/` or `~/.claude/rules/`; converted to `.mdc` in `~/.cursor/rules/`; or a compact always-on `bootstrap rule` in an `antigravity plugin` under `~/.gemini/config/plugins/<name>/rules/*.md`) |
| skill | Skill directory with a `SKILL.md` (in `.claude/skills/`, `shared/skills/`, the dotprofile `claude/skills/`, `~/.aitools/skills/`, `~/.claude/skills/` or `~/.cursor/skills/`; loaded via `read_file` or plugin skills in Antigravity and via `~/.claude/skills/` or `~/.cursor/skills/` in Grok Build) |

### Examples

| Composed term | Resolves to |
|---------------|-------------|
| project claude | `CLAUDE.md` in aitools repo root |
| shared claude | `shared/claude-shared.md` |
| dotprofile claude | `<userRepoPath>/claude/CLAUDE.md` |
| user claude | `~/.claude/CLAUDE.md` (generated, don't edit directly) |
| project rule | `.claude/rules/*.md` |
| project skill | `.claude/skills/*/SKILL.md` (aitools sessions only; not deployed to user scope since 2026-11-06) |
| user rule | `~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc` (fanned out from `~/.aitools/rules/`) |
| shared skill | `shared/skills/*/SKILL.md` (source) |
| user skill | `~/.claude/skills/*/SKILL.md`, `~/.cursor/skills/*/SKILL.md` (fanned out from `~/.aitools/skills/`) |
| shared hook | `shared/hooks/*.sh` (source) |
| user hook | `~/.claude/hooks/*.sh` (deployed) |
| user config | `~/.claude/settings.json` |

## Glossary Maintenance

- New terms are added via the `/glossary` skill, which reads the
  current JSON, formats the new entry with all required fields, and
  writes it
- The glossary rule must be updated in the same operation — a term
  in the JSON without a corresponding line in the rule is invisible
  to agents
- Changes to both files are written as a version and committed; the
  commit or PR body lists each old -> new under "Review after", and
  the commander reviews after (D-DEL5, user rule `delegation.md`)
- Find terms used without a glossary definition, definitions that
  contradict the glossary, and composed terms using undefined
  modifiers or
  artifacts <!-- TODO(incident): no owner since /audit was removed -->
- When a term is ambiguous (like "scope" was), split into specific
  governed terms and remove the ambiguous standalone

## Implementing Artifacts

- `@.claude/rules/glossary.md` (word list, always in context)
- `/glossary` skill (definitions registry: read, add terms)

## Cross-References

- Framework registry: `/frameworks` skill
- Framework adoption: `@reference/framework-adoption.md`
- Harness definition: `@reference/harness.md`
