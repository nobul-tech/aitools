# Harness

The harness is aitools and the tools, context, state, artifacts,
frameworks, and provenance it manages for aitools users working on
any project on any platform, including aitools developers who are
themselves users working on both aitools and other projects.

## Intent

### Purpose

Define the harness, its components, and how they relate.

### Scope

Architecture and component definitions only. NOT artifact roles -- what each
artifact type is for and what it must not contain (rules, skills, references,
and registries: `@reference/rules.md` sections 2-3). NOT how to adopt new
frameworks (`@reference/framework-adoption.md`). NOT operational guides for any
specific component (see implementing artifacts).

### Audience

Any agent working within the harness and framework adoption work.

v1.4 (2026-12-31, mission `Med21-001-refs-order-harvest`): the orchestrator
order list names all twelve scripts in the order of PR #298
(`setup-user-opencode` and `setup-user-codex` before `setup-user-agents`).
v1.3 (2026-12-30, Batches 1-3b): adopts Option AGY-Direct (RFIs `e7bd-14`,
`e7bd-15`, `e7bd-28`), retiring the former Antigravity bootstrap plugin
directory; adds staged `~/.aitools/instructions/USER.md` (`deploy-harness`),
universal `~/.agents/skills/` fan-out (`setup-user-agents.sh/.ps1`), native
Antigravity `~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}` fan-out,
Cursor `~/.cursor/rules/user-preferences.mdc` (RFI `e7bd-16`), P-2
`cursor-cloud` skill gate (RFI `e7bd-17`), and managed Grok Build
`[compat.cursor] = false` fleet defaults.
v1.2 (2026-12-11, mission `1d6c-41-w4-retire-legacy-hooks`): updates
Components and Deployed harness (`~/.aitools`) for the single-source
cross-harness Python hook engine (`shared/hooks/` `tree` -> `~/.aitools/hooks/`
with `.aitools-hooks-manifest` and retired-hook cleanup, removing legacy
project-scope hook-source and user-scope hook-dir references), native harness
hook configs registered by `register-hooks.py`, and all five `bin/` CLIs
(`harness-db.py`, `read-session.py`, `read-session-full.py`, `ait-harvest.py`,
`register-hooks.py`).
v1.1 (2026-12-11, mission `1d6c-32-w4-1-antigravity-plugin-refs`): historical
record of the former Antigravity bootstrap plugin staging (PR #222, superseded
in v1.3 by Option AGY-Direct under RFI `e7bd-14`), co-fixed the missing
`skills/.aitools-skills-manifest` row, and added the Harness Onboarding
Checklist adapted from Superpowers.

## Components

**Environment** — the agent runtime the harness runs in (Claude Code,
Antigravity — CLI `agy`, Agents UI, IDE — or Cursor / Grok Build locally on a
platform, or a hosted service such as Claude Code web or Cursor cloud;
supported list: `@reference/cross-platform-detail.md` "Supported platforms
and environments") provides the infrastructure: instructions files, rules,
skills, hooks, settings, commands, subagents, session management. Full
capability set documented upstream. Our per-harness ops references track what
we depend on and what's available but not yet adopted
(`@reference/tool-ops-claude-code.md`, `@reference/tool-ops-antigravity.md`,
`@reference/tool-ops-grok-build.md`).

**Configuration** — our use of the platform. The rules we write,
skills we build, hooks we configure, instructions content we author,
settings we set. Exists at two deployment scopes:

- Project (`.claude/rules/`, `.claude/skills/`, `.claude/commands/`,
  `.cursor/rules/`, project `CLAUDE.md`) — conventions for this repo
- User (`~/.aitools/` staging plus native harness configs registered by
  `register-hooks.py`; `~/.claude/rules/`, `~/.claude/skills/`, user
  `CLAUDE.md`, `~/.claude/settings.json`; `~/.agents/skills/` universal
  skills hub for Antigravity, Cursor, Grok Build, Codex, and OpenCode;
  `~/.cursor/rules/` including `user-preferences.mdc`, `~/.cursor/skills/`
  in `cursor-cloud` only, `~/.cursor/hooks.json`, `~/.cursor/mcp.json`;
  `~/.grok/config.toml`; `~/.gemini/config/AGENTS.md`,
  `~/.gemini/config/rules/*.md`, `~/.gemini/config/skills.json`,
  `~/.gemini/config/hooks.json`, and `~/.gemini/config/mcp_config.json`
  for Antigravity; plus Tier-2 hook configs when those harnesses are
  installed) — preferences and governance that follow the developer across
  all projects

aitools' own project rules and skills (`.claude/rules/`, `.claude/skills/`)
are not deployed to user scope: Claude Code loads them only in sessions
inside the aitools repo. Only aitools `shared/rules/` and `shared/skills/`
reach user scope (commander, 2026-11-06; "Deployed harness" below). Under
Option AGY-Direct (RFIs `e7bd-14`, `e7bd-15`, `e7bd-28`), Antigravity no
longer uses a bootstrap plugin; it consumes native `~/.gemini/config/AGENTS.md`
(from staged `~/.aitools/instructions/USER.md`), fanned-out
`~/.gemini/config/rules/*.md` (`trigger: always_on` added on fan-out),
universal `~/.agents/skills/`, and `~/.gemini/config/skills.json` `"exclude"`.

**Orchestration** — aitools manages the full lifecycle of harness
content: authoring, building, deploying, and maintaining configuration
across machines and users. This includes:

- Sourcing harness context from `shared/` (templates, hooks, rules, skills,
  shell aliases) and dotprofile repos (`@reference/user-repo.md`)
- Fanning out user-scope artifacts in orchestrator order
  (`deploy_scripts` in `scripts/aitools`, `$deployScripts` in
  `scripts/aitools.ps1`): `deploy-harness`, `setup-user-claude`,
  `setup-user-opencode`, `setup-user-codex`, `setup-user-agents`,
  `setup-user-cursor`, `setup-user-antigravity`, `setup-user-mcp`,
  `setup-cursor-ide-mcp`, `setup-user-skills`, `setup-user-settings`, and
  `setup-user-hooks` (`setup-user-opencode` and `setup-user-codex` run before
  `setup-user-agents`, so a machine with only the `opencode` or `codex` CLI has
  its config directory when the skills fan-out looks for a consumer), alongside
  tool installers such as `scripts/setup-antigravity.sh/.ps1`
- Resolving priority between shared templates and user customizations
  (dotprofile wins; shared is fallback and MDM source)
- Interactive deployment review with adoption/merge logic
  (`@reference/managed-file-deployment.md`)
- Build pipeline generating self-contained deploy scripts
  (`@.claude/rules/git-safety.md`)
- Package build (`scripts/build-package.sh`, planned: v1.0 scaffolding on
  main, where staging and the Windows `.intunewin`, macOS `.pkg` and Linux
  `.deb` builds are stubs that log ERROR `not implemented` and exit 1;
  `--dry-run` prints the plan), a distribution parallel to the dev and MDM
  paths that will run the same `scripts/` from a payload of the aitools
  tree. Design: `@plans/build-package/design.md`; batches:
  `@plans/build-package/implementation-plan.md`
- Setup scripts, shared libraries, entry points, verification
  checklists, AI-assisted operations, incident tracking (via
  `/incident` skill), plans, and reference files

See `@CLAUDE.md` for the full project description.

**Managed tools** — CLI tools, dependencies, and build tools governed
by `/tool-registry` skill. Each gets setup scripts, platform lifecycle
tracking, and operational metadata (via `/tool-ops` skill). Standing
orders and hooks enforce tool selection. See
`@.claude/rules/tool-lifecycle.md` for lifecycle gates and `/tool-adopt`
for the onboarding process.

**Frameworks** — governance structures built by adopting concepts from
established disciplines. Each bridges a discipline and the harness
artifacts that implement it. Discipline → framework → artifacts. A gap
in a framework means an entire class of decisions has no governing
structure. A gap in an artifact means the framework exists but a
specific implementation is missing or broken. The framework registry
is governed by `/frameworks` skill. Individual framework documentation
lives in `reference/framework-*.md` files. See
`@.claude/rules/frameworks.md` for the rule.

**Provenance** — every piece of operational learning, every decision,
every work product has provenance: what it was based on, when, by whom,
and whether the basis has been superseded. The provenance component
tracks dependency chains between knowledge items, propagates
invalidation when assumptions are falsified, records known
contradictions (nogood sets) to prevent rediscovery of dead ends, and
maintains temporal validity windows so stale knowledge is surfaced
before it causes harm. Provenance is not a feature layered on top of
the other five components — it is the connective tissue that makes
the harness a knowledge system rather than a configuration manager.
See `@reference/framework-provenance.md` for the discipline source
and adoption rationale.

## How the Components Relate

The six components form a dependency chain:

```text
Environment (external: Claude Code, Antigravity, Cursor / Grok Build)
    -> Configuration (our use of the platform)
        -> Orchestration (manages configuration lifecycle)
            -> Managed Tools (governed by orchestration)
            -> Frameworks (governing structures for decisions)
            -> Provenance (tracks what everything is based on)
```

Provenance cuts across the other components: it tracks the basis for
configuration decisions, the history of orchestration changes, the
evaluation chain for tool selections, and the adoption rationale for
frameworks. It is both a component (with its own tables, schema, and
processing) and a cross-cutting concern (every other component
produces provenance data).

## Deployed harness (`~/.aitools`)

`scripts/deploy-harness.sh` / `.ps1` builds the deployed harness in
`~/.aitools` (Windows `%USERPROFILE%\.aitools`) across six base directories
(`reference`, `registries`, `hooks`, `rules`, `skills`, `bin`) plus staged
`instructions/USER.md` and `config.json`. Every file goes through
`deploy_managed_file()` in `@scripts/aitools-lib.sh` / `Deploy-ManagedFile`
in `@scripts/aitools-lib.ps1`, with the summary tool name `harness files`
and the repo file it came from as the adopt target (the generated MDM copy
passes no adopt target: its source is the build-time embed). `reference/`,
`registries/`, `hooks/hooks-manifest.json`, and `instructions/USER.md` are
read-only copies, internal schema manifests, or rendered instructions: a
file there that differs from its source is overwritten (backup kept) with
no review menu and no adopt (`@reference/managed-file-deployment.md`
"Read-only copies"). `config.json` is generated from `profile.json` by
calling the only config writer, `scripts/setup-user-config.sh` / `.ps1`,
unless `--skip-config` / `-SkipConfig` is given (installer Step 23 passes it
after Step 12 ran the writer, so it runs once per install; row OK
`config.json` `n/a (written by installer)`).

| Deployed to | Sources, in order | Layout | Conflict unit |
|-------------|-------------------|--------|---------------|
| `reference/` | `reference/` | tree (relative paths kept) | none (one source) |
| `registries/` | `registries/` | tree | none (one source) |
| `hooks/` | `shared/hooks/` only | tree (relative paths kept) | none (one source) |
| `skills/` | `shared/skills/` only | one directory per skill | skill directory name |
| `rules/` | `shared/rules/` only | flat (top-level `*.md`) | file name |
| `instructions/USER.md` | `<dotprofile>/claude/CLAUDE.md`, else `shared/claude-shared.md` (rendered once via `render_user_instructions` / `Get-RenderedUserInstructions`) | single file (`MANAGED_NO_REVIEW=true` / `-NoReview`) | none (dotprofile wins) |
| `bin/` | `scripts/harness-db.py`, `read-session.py`, `read-session-full.py`, `ait-harvest.py`, `register-hooks.py` | flat | none (fixed list) |
| `rules/.aitools-rules-manifest` | written every run (sole owner) | `<file name><TAB><source>` per rule, sorted; first line `# aitools rules manifest v1` | -- |
| `skills/.aitools-skills-manifest` | written every run (sole owner) | `<skill name><TAB><source>` per skill, sorted; first line `# aitools skills manifest v1` | -- |
| `hooks/.aitools-hooks-manifest` | written every run (sole owner) | `<rel-path><TAB><source>` per hook file, sorted; first line `# aitools hooks manifest v1` (`shared/hooks` or `retired`) | -- |

**Staged user instructions (`~/.aitools/instructions/USER.md`) and Option
AGY-Direct retirement**: `deploy-harness` renders `~/.aitools/instructions/USER.md`
once from `<dotprofile>/claude/CLAUDE.md` (falling back to
`shared/claude-shared.md`, packed into `deploy-harness.payload` by
`build-deploy.sh`) via `render_user_instructions` /
`Get-RenderedUserInstructions` and deploys it with `MANAGED_NO_REVIEW=true` /
`-NoReview` (backup kept, no menu). Downstream fan-outs consume this single
staged copy: `setup-user-antigravity` deploys `~/.gemini/config/AGENTS.md`
(RFI `e7bd-15`) and `setup-user-cursor` deploys
`~/.cursor/rules/user-preferences.mdc` (RFI `e7bd-16`). Under Option
AGY-Direct (RFI `e7bd-14`), the former Antigravity bootstrap plugin staging
tree is retired: `deploy-harness` backs up any legacy
`~/.aitools/antigravity/` to `~/.aitools/antigravity.bak.<UTC>/` (verified
copy) and removes it (symlinks are left alone with a warning).
`setup-user-antigravity` likewise cleans legacy
`~/.gemini/config/plugins/aitools/` (verified backup outside `plugins/` at
`~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/`).

**Rules and skills come from `shared/` only** (commander, 2026-11-06,
superseding the 2026-10-22 and 2026-10-26 decisions that also deployed
aitools `.claude/rules/`, `.claude/skills/` and the dotprofile
`claude/rules/`, `claude/skills/`). aitools `.claude/` is project scope:
Claude Code loads it in sessions inside the aitools repo, and it is not
deployed to user scope. The dotprofile's `claude/rules/` and
`claude/skills/` are not harness sources. Names a previous run deployed
from those sources (manifest source `aitools` or `dotprofile`) are retired
on the next run ("Withdrawn sources" below).

The fan-out consumers read the manifest and prune retired names.

### Conflict handling

- **First source wins.** Sources are read in the order above. The first
  source that has a unit (a file name for rules, a directory name for
  skills) deploys it; the same unit in a later source is skipped. Every
  staged directory (`reference/`, `registries/`, `hooks/`, `skills/`,
  `rules/`) has a single source today (`shared/` for hooks, rules, and
  skills), so a rule, skill, or hook of the same name in aitools `.claude/`
  or the dotprofile is not a duplicate (it is not read at all).
- **Each skipped duplicate is an error**: one `write_error "harness
  files"` per duplicate, WHAT naming the skipped duplicate and its source,
  REASON naming the source that kept the name (first source wins;
  `@reference/logging.md` section 8.2). The run continues and exits 1.
  The duplicate stays an error on every run until it is renamed or
  removed in one of the sources.
- **Case-insensitive.** Names that differ only in case are duplicates
  (the macOS and Windows file systems are case-insensitive).
- **Skills are whole directories.** The winning source's skill directory
  is deployed as it is; files are never merged from two sources.

### Assumptions and what is not detected

- **Git-tracked files only**, in every source (`git ls-files`). Untracked
  and ignored files, including the `*.bak.*` backups an adopt leaves in
  the repo, are never deployed. A source directory outside a git work
  tree is an error and is skipped. A missing source directory is logged
  as info and skipped.
- **`*.bak.*` names are never deployed**, even when tracked: that is the
  library's backup naming (`backup_file()`).
- **Nested files in a flat source** (rules), hidden or `*.bak.*` path
  segments in `shared/hooks/`, non-`.md` files in a rules source, and
  files outside a skill directory are skipped with a detail log line;
  they are not reported as conflicts. A skill directory whose name
  starts with `.` or contains `.bak.` is not deployed either (the skills
  manifest's name rule).
- **Order, not content, picks the winner.** Two copies with identical
  content are still a duplicate; a later copy is never preferred because
  it is newer.
- **Not detected**: the same content under two different names; a name
  shared across kinds (a skill and a rule both called `scratch`, which
  land in different directories); conflicts with files already in a
  tool's own location (`~/.claude/rules/`, `~/.cursor/rules/`,
  `~/.gemini/config/rules/`, `~/.claude/skills/`, `~/.agents/skills/`,
  `~/.cursor/skills/` in `cursor-cloud`). The fan-outs in
  `setup-user-claude`, `setup-user-agents`, `setup-user-cursor`, and
  `setup-user-antigravity` treat such a file or skill directory as theirs
  only when it matches a harness copy (Cursor and Antigravity rules: their
  fan-out marker, plus legacy content for Cursor); they update or remove
  their own copies and preserve every other file, and never write into a
  skill entry that is a symlink or a plain file. In Antigravity,
  `setup-user-antigravity` reconciles `~/.gemini/config/skills.json`
  `"exclude"` with anchored `"/.agents/skills/<skill-name>"` entries for
  enabled non-aitools plugin skills that collide with non-retired
  `~/.aitools/skills/` via the dynamic 3-state enabled-plugin guard
  (`antigravity_enabled_plugin_info()` in `@scripts/aitools-lib.sh` /
  `Get-AntigravityEnabledPluginInfo` in `@scripts/aitools-lib.ps1`, with
  POSIX `python3` fallback when `node` is absent) so colliding plugin-owned
  skills are excluded cleanly rather than shadowed.
- **No deletion, except retired rules, skills, hooks, and legacy Antigravity
  staging.** A file in `~/.aitools` with no source (a renamed or removed
  source, a file the user added) is preserved and logged on every run. The
  exceptions are a rule retired by `.aitools-rules-manifest`, a skill
  directory retired by `.aitools-skills-manifest`, a hook file retired by
  `.aitools-hooks-manifest`, and legacy `~/.aitools/antigravity/` (each is
  backed up and removed by `deploy-harness`; `.aitools-*-manifest` files and
  `hooks/.deployed-harnesses.json` are excluded from the preserved scan).
- **Backups live next to deployed files** (`<file>.bak.<timestamp>`, by
  the library). Anything that copies out of `~/.aitools` skips `*.bak.*`.
- **Trailing newlines are normalized**: a deployed copy ends with exactly
  one newline.
- **Adopt** writes the winning source file only. The library commits and
  pushes an adopt target only when it is in the dotprofile
  (`dotprofile_commit_push`, N-Q2); an aitools-repo target stays a
  working-tree change.

### Rules manifest and retired rules

After the deploy loop, deploy-harness writes
`~/.aitools/rules/.aitools-rules-manifest` (it is the file's sole owner).
The rules fan-out consumers (`setup-user-claude`, `setup-user-cursor`,
`setup-user-antigravity`) read it to learn each rule's source and which
rules to retire.

- **Format v1**: UTF-8, LF, first line `# aitools rules manifest v1`, then
  one line per rule, `<file name><TAB><source>`, sorted by file name
  (byte order). Source written: `shared` (aitools `shared/rules/`) or
  `retired`. Still read in a previous manifest: `aitools` (aitools
  `.claude/rules/`) and `dotprofile` (`<dotprofile>/claude/rules/`), the
  withdrawn sources. Only `*.md` names; never `*.bak.*`. The name has no
  `.md` extension, so a consumer that copies `*.md` never copies it.
- **The winning source is recorded** (first source wins; a skipped
  duplicate is still an error, `write_error`, as above).
- **Written every run**, temp file then move. A write failure is
  `write_error "harness files" "rules manifest not written" REASON`, REASON
  being the write error; the run continues and exits 1.
- **Retiring.** A name in the previous manifest that no source has this
  run (names compared case-insensitively) becomes `retired`; its copy in
  `~/.aitools/rules` is backed up (`backup_file()`) and removed, with an
  info log line and a DETAIL row `retired: rules/<name>`. The `retired`
  line stays in later manifests until a source has the name again; while
  it is retired, a file with that name found in `~/.aitools/rules` is
  backed up and removed on each run. A failed backup leaves the file in
  place (`write_error`, REASON being why the backup failed).
- **Only a listed source retires.** A name whose source was not listed
  this run (directory not found, not a git work tree, `git ls-files`
  failed) keeps its previous line and its file; it is not retired. A
  temporarily missing `shared/rules/` therefore never deletes the rules.
  Listing is per kind.
- **Withdrawn sources retire.** A previous line whose source is `aitools`
  or `dotprofile` (sources no longer deployed, 2026-11-06) is retired on
  the next run when no source has the name, although neither source is
  ever listed and whether or not a dotprofile is configured. This is the
  one-time migration from the three-source harness: those rules leave
  `~/.aitools/rules`, and the fan-outs then remove their copies from
  `~/.claude/rules` and `~/.cursor/rules`. A name that moved to `shared/`
  is claimed by `shared` and is not retired.
- **First run** (no previous manifest): nothing is retired. A previous
  manifest whose first line is not the v1 header: a warning, nothing
  retired, and the manifest is rewritten. Invalid lines (not `*.md`, a
  `*.bak.*` name, a `/` or `\` in the name, an unknown source) are
  ignored with a warning.
- **Dry run** logs what would be retired and written; nothing changes.
- **Known limits.** A rule renamed only by case (`Foo.md` to `foo.md`) is
  the same rule, so the old name is not retired; on a case-sensitive file
  system (Linux) the old `Foo.md` stays in `~/.aitools/rules` as a
  preserved file. A rule that moves to a source that is not listed on
  that run is retired on that run and deployed again on the next run that
  lists its new source. Only a file (or a symlink) is removed, never a
  directory with a rule's name.
- **Consumers** (`setup-user-claude`, `setup-user-cursor`,
  `setup-user-antigravity`) take every non-retired rule (without a manifest,
  every rule, and nothing is removed) and back up and remove their own
  deployed copy of every `retired` name. `setup-user-claude` uses the source
  to find the adopt target; Cursor and Antigravity offer no adopt. A consumer
  recognises its own copy of a retired rule by content (Claude Code: the same
  text as `~/.aitools/rules/<name>` or one of its `.bak.*` backups), by
  fan-out marker or legacy converted content (Cursor), or by fan-out marker
  (`antigravity_rule_is_fanout` / `Test-AntigravityFanoutRule`, Antigravity);
  it removes it only after a backup with the same text is confirmed
  (Antigravity stores retired-rule backups outside `rules/` in
  `~/.aitools/backups/antigravity-rules/` so Antigravity does not keep
  loading them), and records the outcome `removed`. Any other file of that
  name is kept, with a warning and an ACTION row.
- **Not in the preserved report**: the manifests (and their temp files)
  are never logged as preserved files.
- **MDM path**: the generated `deploy/deploy-harness.*` runs the same
  code; its sources are the build-time snapshot, so a rule removed from
  the repos is retired on the endpoint at the first run of a deploy/
  built after the removal.

### Skills manifest and retired skills

deploy-harness writes `~/.aitools/skills/.aitools-skills-manifest` after the
deploy loop (sole owner; temp file then move), the same way as the rules
manifest; one planner and one writer serve all three kinds (`rules`,
`skills`, and `hooks`: `harness_manifest_plan` / `Get-HarnessManifestPlan`,
`write_harness_manifest` / `Write-HarnessManifest` in
`@scripts/deploy-harness.sh` / `.ps1`).

- **Format v1**: UTF-8, LF, no BOM, first line `# aitools skills manifest
  v1`, then `<skill name><TAB><source>` sorted by name (byte order).
  Source written: `shared` (aitools `shared/skills/`) or `retired`; the
  withdrawn sources `aitools` (aitools `.claude/skills/`) and `dotprofile`
  (`<dotprofile>/claude/skills/`) are still read in a previous manifest and
  retired, as for rules. The name is the directory name as found on disk; a
  valid name has no `/` or `\`, does not start with `.` and has no `.bak.`.
  Invalid previous lines are warned and dropped.
- **Retiring.** As for rules, per kind. deploy-harness copies the skill
  directory itself, not through `backup_dir()` (`retire_skill_dir` in
  `@scripts/deploy-harness.sh`, `Remove-RetiredSkill` in
  `@scripts/deploy-harness.ps1`): `cp -R` to
  `~/.aitools/skills/<name>.bak.<UTC>/` beside it (any skill directory, no
  `*.md` precondition), `diff -r -q` against the directory, and only then
  `rm -rf` of the directory, checked gone; then the newest 5
  `<name>.bak.<UTC>` backups are kept (`prune_skill_backups`, names matched
  literally). A failed or unproven copy is removed again; when it cannot be
  removed it is renamed `<name>.bak.incomplete.<UTC>` (never counted by the
  prune; `.bak.` keeps it from being deployed or fanned out) with an
  error. Any failure is `write_error "harness files"`, REASON being the
  failed step's error (the copy, the `diff -r -q` difference or the
  removal), and the directory stays (the next run tries again). A file
  or symlink with a retired name is left alone with a warning. Dry run:
  logged only.
- **A skill that moves into `shared/skills/`** (e.g. from `.claude/skills/`)
  changes its manifest source to `shared` and is not retired; one that
  moves out of `shared/skills/` (into `.claude/skills/`) is retired.
- **Preserved scan** ignores all three manifests (`rules`, `skills`, `hooks`),
  their temp files, `hooks/.deployed-harnesses.json`, and every path with a
  `*.bak.*` component (retired-skill backups).
- **Consumers**: the library's `fanout_harness_skills()` in
  `@scripts/aitools-lib.sh` / `Invoke-HarnessSkillsFanout` in
  `@scripts/aitools-lib.ps1`, called by `setup-user-claude` (`claude
  skills`), `setup-user-agents` (`agents skills` -> `~/.agents/skills/`,
  universal hub for Antigravity, Cursor, Grok Build, Codex, and OpenCode,
  presence-guarded via `agents_skills_applicable` /
  `Test-AgentsSkillsApplicable`), and `setup-user-cursor` (`cursor skills`,
  gated strictly to `is_cursor_cloud` / `Test-CursorCloud` on Linux; local
  machines emit `n/a (uses ~/.agents/skills)`). A consumer backs up its own
  copy of a retired skill to `<DEST>.bak.<UTC>/<name>/` beside its skills
  directory, not inside it (a backup inside would still load as a skill).
  Antigravity loads `~/.agents/skills/` natively and avoids plugin collisions
  through `setup-user-antigravity`'s `~/.gemini/config/skills.json`
  `"exclude"` reconciliation. Detail: `@reference/skills.md`.

### Hooks manifest and retired hooks

deploy-harness writes `~/.aitools/hooks/.aitools-hooks-manifest` after the
deploy loop (sole owner; temp file then move), using the same planner and
writer as rules and skills (`harness_manifest_plan` /
`Get-HarnessManifestPlan`, `write_harness_manifest` /
`Write-HarnessManifest` in `@scripts/deploy-harness.sh` / `.ps1`).

- **Format v1**: UTF-8, LF, no BOM, first line `# aitools hooks manifest v1`,
  then `<rel-path><TAB><source>` sorted by relative POSIX path (byte order).
  Source written: `shared/hooks` or `retired`; previous entries with legacy
  `shared`, `aitools`, or `dotprofile` sources are retired when no longer
  present under `shared/hooks/`. Paths with `\`, leading/trailing/double `/`,
  hidden segments (`.foo`), or `.bak.` segments are invalid and ignored with
  a warning.
- **Retiring**: a previously deployed hook file absent from `shared/hooks/`
  is backed up (`<file>.bak.<UTC>`) and removed from `~/.aitools/hooks/` by
  `retire_hook_file` (`@scripts/deploy-harness.sh`) / `Remove-RetiredHook`
  (`@scripts/deploy-harness.ps1`), logging `retired: hooks/<rel-path>`.
- **Registration & preserved scan**: `scripts/setup-user-hooks.sh` / `.ps1`
  registers deployed hooks from `~/.aitools/hooks/` into each installed
  harness's native config via `~/.aitools/bin/register-hooks.py` (which
  records active harnesses in `~/.aitools/hooks/.deployed-harnesses.json`).
  Both `.aitools-hooks-manifest` and `.deployed-harnesses.json` are excluded
  from the preserved-files scan.

## Harness Onboarding Checklist

Repeatable gate checklist for adding a new agent harness to `aitools`
(adapted from Superpowers' harness-porting discipline to `aitools` governance):

1. **Tool evaluation and Phase 2 gate**: Run `/tool-eval` across all supported
   platforms and environments (`@reference/cross-platform-detail.md`), record
   the evaluation under `reference/evaluations/`, and obtain explicit
   commander Phase 2 approval (`@.claude/rules/tool-lifecycle.md`) before
   writing `scripts/setup-<harness>.sh/.ps1` or wiring `aitools-install.*`.
2. **Empirical behavior probe (never assume fork inheritance)**: Never infer a
   harness's behavior from an upstream parent (e.g., Antigravity vs Gemini CLI,
   or Grok Build vs legacy Cursor CLI). Ask a live session to enumerate its
   actual tool names; run unique-marker canary probes for native rule/skill
   auto-load, per-file and aggregate context budgets, frontmatter requirements,
   subagent inheritance, transcript schema, and hook wire protocol. Record
   findings in `reference/tool-ops-<harness>.md` (with a top-of-file Quick Tool
   Mapping carrying the safeguard *"Trust your actual tool list over any table
   — including this one — when they disagree"*) and register metadata via
   `/tool-ops`.
3. **Native fan-out and user-config safety**: Prefer native user-scope
   instructions and rule directories (such as `~/.gemini/config/AGENTS.md`
   and `~/.gemini/config/rules/*.md` under Option AGY-Direct) fed from staged
   `~/.aitools/instructions/USER.md` and `~/.aitools/rules/` rather than
   inventing wrapper plugins. Never edit read-only user configs (such as
   `~/.gemini/config/config.json`) or collide with sibling tools' global
   files (such as `~/.gemini/GEMINI.md`). Presence-guard every
   `scripts/setup-user-<harness>.sh/.ps1` so machines without the harness
   report `OK <harness> n/a (not installed)` without creating phantom
   directories.
4. **Skills and MCP coexistence**: Prefer the universal `~/.agents/skills/`
   hub (`scripts/setup-user-agents.sh/.ps1`) for harnesses that read it
   natively, and use native exclusion config (e.g.
   `~/.gemini/config/skills.json` `"exclude"` with anchored
   `"/.agents/skills/<name>"`) or `fanout_harness_skills()` collision guards
   wherever built-in or Marketplace plugins ship overlapping skill names;
   keep every `SKILL.md` under the 20,000-byte progressive-disclosure cap
   (`tests/skills/test-skill-size.sh`); keep local stdio MCP servers
   `--isolated` for concurrent sessions and reconcile user MCP configs
   without clobbering user toggles or plugin-owned servers.
5. **Observe-first hooks rollout**: Start every newly onboarded harness's
   `PreToolUse` hooks in `"observe"` mode for 1+ week
   (`@.claude/rules/hook-rollout.md`). Empirically verify the harness's deny
   and context-injection egress protocol — never assume `exit 2` blocks across
   harnesses.
6. **Cross-platform, MDM, and governance parity**: Ship OS-guarded `.sh`/`.ps1`
   pairs, mark unverified Windows paths `# UNVERIFIED` until empirically tested
   (`@.claude/rules/script-standards.md`), wire pure-extract MDM generation in
   `scripts/build-deploy.sh`, add isolated-`HOME` test suites to
   `.github/workflows/check.yml`, and register governed vocabulary (`/glossary`)
   and tool metadata (`/tool-registry`).
7. **Live GREEN acceptance test**: After real-`HOME` deployment via `aitools`,
   run a fresh zero-hint session or subagent and inspect its transcript to
   verify autonomous bootstrap loading, standing-order compliance, and
   hand-back mechanics before marking onboarding complete.

## Cross-References

- Glossary definition: `/glossary` skill (term: harness)
- How the harness grows: `@reference/framework-adoption.md`
- Artifact roles: `@reference/rules.md` "What a rule is" and "The layering"
- Governed vocabulary: `@reference/framework-governed-vocabulary.md`
- Registry convention: `@reference/framework-three-layer-governance.md`
- Framework rule: `@.claude/rules/frameworks.md`
- Project description: `@CLAUDE.md`
- Provenance framework: `@reference/framework-provenance.md`
- Deployed harness: `@scripts/deploy-harness.sh` / `.ps1`;
  managed-file model: `@reference/managed-file-deployment.md`
- Antigravity setup and operational behavior:
  `@reference/tool-ops-antigravity.md`, `scripts/setup-antigravity.sh` /
  `.ps1`, `scripts/setup-user-antigravity.sh` / `.ps1`
- Universal skills fan-out: `scripts/setup-user-agents.sh` / `.ps1`
- Grok Build and Cursor operational behavior: `@reference/tool-ops-grok-build.md`
- Rules, their scopes and the rules fan-out: `@reference/rules.md`
- Skills, their scopes and the skills fan-out: `@reference/skills.md`
- Skills: `/frameworks`, `/glossary`, `/incident` (project scope: aitools
  sessions only), `/intent-audit` (shared)
