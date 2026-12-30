---
paths:
  - scripts/**
  - deploy/**
  - shared/**
  - reference/**
  - plans/**
  - rfcs/**
  - .claude/rules/**
  - .cursor/rules/**
  - CLAUDE.md
  - RELEASE_NOTES.md
  - ROADMAP.md
  - README.md
---

## Documentation Standards (this repo)

### Intent

#### Purpose

Standardize documentation structure, versioning, layered reference placement,
skill placement, `@` cross-reference conventions, and function attribution
across the aitools repo.

#### Scope

`RELEASE_NOTES.md`, `ROADMAP.md`, `CLAUDE.md` size limits, layered reference
architecture, skill placement across user/project/dotprofile scopes, `@` link
conventions, and library attribution.

#### Audience

Agents and maintainers authoring or reviewing Markdown docs, rules, and skills
in `aitools`.

### RELEASE_NOTES.md format

Each version entry follows this structure:

```markdown
## vX.Y.Z -- Title (YYYY-MM-DD)

### Bug fixes           (table: #, Severity, Fix)
### New features        (table: #, Change)
### Improvements        (table: #, Change)
### Documentation       (table: #, Change)
### Files created       (table: File, Purpose)

**Verified on:** platform notes
```

Sections are optional -- include only those that apply. Number items
sequentially across all sections within a release.

### Version numbering

`major.minor.patch` -- not semver, but follows the same spirit:

- **Major** (v0 -> v1): structural changes to CLI commands, architecture, or
  project layout
- **Minor** (v0.14): new features, new managed tools, batches of improvements
- **Patch** (v0.14.1): isolated bug fixes with no new functionality

Multiple changes on the same day roll into one release. Bug fixes ship
alongside features in the same minor if they land together.

### ROADMAP.md format

Three sections: **In Progress**, **Planned**, **Completed**.

Each section uses a table: `| Item | Plan | Priority | Summary |`

- In Progress items must link to `plans/*.md`
- Completed items move to RELEASE_NOTES.md (with version reference)

### Reference doc threshold

Content exceeding ~20 lines of detail belongs in `reference/`, not `CLAUDE.md`.
Keep `CLAUDE.md` under 200 lines.

### When to create a plan

Create a `plans/*.md` file when work:

- Spans multiple sessions
- Has phased gates or dependencies
- Needs detailed design beyond a roadmap row

### Layered reference architecture

- **Rules** (`.claude/rules/`) = concise behavioral directives, target ~40-100
  lines; a rule over 150 lines should move its detail to `reference/` (today:
  script-standards, incident-governance, cross-platform, deploy-paths,
  config-file-safety, glossary, agentic-standards)
  (what a rule is, its anatomy, scopes and deployment: `@reference/rules.md`)
- **Skills** (`.claude/skills/`, `shared/skills/`) = the governed process,
  loaded on demand (what a skill is, its anatomy, scopes and deployment:
  `@reference/skills.md`)
- **References** (`reference/`) = implementation detail, unlimited length
- **No duplication** — one authoritative location per fact
- **Tool configs** documented per-tool via `/tool-registry` skill
- **Specs vs state** — rules and references are specs;
  the `/incident` skill tracks out-of-spec code.
  See `@.claude/rules/incident-governance.md` for lifecycle and classification

### Skill placement

Where a skill's source lives decides where it is deployed: only
`shared/skills/` is deployed to user scope (`~/.claude/skills/`,
`~/.agents/skills/` via `setup-user-agents`, and `~/.cursor/skills/` in
`cursor-cloud` only) through `~/.aitools/skills` (commander, 2026-11-06;
RFI `e7bd-17`). Only `shared/rules/` reaches `~/.claude/rules/`,
`~/.cursor/rules/`, and `~/.gemini/config/rules/` (with `trigger: always_on`
added on fan-out).

- **Antigravity Option AGY-Direct (`RFI e7bd-14`, `e7bd-15`, `e7bd-28`)**:
  there is no Antigravity plugin directory in `shared/`.
  `setup-user-antigravity` deploys `~/.gemini/config/AGENTS.md` from
  `~/.aitools/instructions/USER.md`, fans `~/.aitools/rules/*.md` into
  `~/.gemini/config/rules/*.md` (`trigger: always_on`, `< 24,000 B`/file), and
  guards `~/.agents/skills/` collisions via anchored `"/.agents/skills/<name>"`
  entries in `~/.gemini/config/skills.json` `"exclude"` (`@reference/rules.md`,
  `@reference/skills.md`).
- **Shared** (`shared/skills/`): user level — factual, project-agnostic
  patterns, USO enablement, and cross-repo governance skills (`tool-eval`,
  `tool-ops`, `tool-registry`, `harvest`); write aitools paths as
  "aitools `<path>`". Keep every `SKILL.md` under 20,000 bytes
  (`tests/skills/test-skill-size.sh`, splitting detail into `references/*.md`);
  never edit vendored upstream skills synced by
  `scripts/sync-vendored-skills.sh` (use companion skills like
  `chrome-devtools-aitools`).
- **Project** (`.claude/skills/` in the aitools repo): skills meaningful
  solely inside the aitools working tree (they edit or audit aitools
  source). Not deployed: Claude Code loads them only in sessions inside
  the aitools repo, from the session's working directory: a delegate of a
  session started in the main checkout runs the main checkout's copy even
  while it works in its own worktree (observed 2.1.325,
  `@reference/tool-ops-claude-code.md` item #5). A session started in a
  worktree of a branch that edits a project skill should run that branch's
  copy (inferred from the skills docs, item #29; not observed). The
  `frameworks`, `glossary`, and `incident` skills are project skills since
  2026-11-13 (S-8 in `@reference/skills.md`).
- **Dotprofile** (`<userRepoPath>/claude/skills/`): not a harness source;
  deploy-harness does not read it.
- **One name, one place**: a skill name exists in exactly one of
  `shared/skills/` and `.claude/skills/`. Pre-commit step 21 fails on a
  collision (it also checks the dotprofile's `claude/skills/`). Moving a
  skill out of `shared/skills/` retires it from user scope on the next
  `aitools` run; moving one in deploys it.
- **Governed data**: user-level skills say where their repo paths
  resolve (a "Where the files live" section): the aitools clone, else
  `repoPath` in `~/.aitools/config.json`, else the read-only
  `~/.aitools/registries/` copy deploy-harness installs.
- **Split personas**: a tool needs both user and project skills only
  when it serves two distinct personas (end user vs developer). Use
  `<name>` for user-level and `<name>-dev` for project-level. No level
  prefixes (`aitool-`, `aitools-`) in new names.
- Anatomy, scopes and deployment: `@reference/skills.md`; inventory and
  architecture: `@plans/governance-and-compliance-framework.md`

### `@` link convention

- `@` can reference ANY repo file: `@reference/`, `@.claude/rules/`,
  `@shared/`, `@scripts/`, `@plans/`
- In `.claude/rules/*.md`: `@path/file.md` is NOT resolved — it remains
  plain text. Use `@` consistently for all cross-references to signal
  "this is a linked file" and enable grep-based link auditing
- In `CLAUDE.md`: `@path/file.md` IS resolved at load time by Claude Code only
  (not Cursor or Antigravity: `@reference/tool-ops-antigravity.md`,
  `@reference/cursor-practices.md`). Use `@` only for auto-loaded files; keep
  other references plain.
- Standardize existing rules files to use `@` for all cross-refs (not yet
  done: several rules still cite `reference/` paths without `@`)

### Function and library attribution

- When referencing shared library functions (`deploy_managed_file()`,
  `backup_file()`, `invoke_ai()`, etc.), cite file + function name:
  `deploy_managed_file()` in `@scripts/aitools-lib.sh` /
  `Deploy-ManagedFile` in `@scripts/aitools-lib.ps1`
- Never cite line numbers in rules or reference files — they drift.
  Function names are stable identifiers
- Plan files may use line numbers for one-time edit instructions
