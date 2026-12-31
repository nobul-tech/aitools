---
paths:
  - scripts/**
  - deploy/**
  - shared/**
---

## Managed File Deployment (this repo)

### Intent

#### Purpose

Define the deployment types, merge strategies, content sources, shared
correctness requirements, and platform-specific config values for every
managed file deployed by `aitools`.

#### Scope

Markdown, JSON, TOML, and hook engine deployment types, dotprofile vs `shared/`
sources, `~/.aitools/` staging and harness fan-out contracts, backup/diff/
validation/outcome rules, and platform-specific config tables. Full state
machine lives in `@reference/managed-file-deployment.md`.

#### Audience

Agents and maintainers writing, reviewing, or auditing `scripts/` and `shared/`.

All setup scripts that deploy files to user directories must follow the
deployment type matching the file format. Every type has the same
correctness requirements: backup, logging, and validation. They differ
only in merge strategy.

### Deployment types

| Type | Merge strategy | Files |
|------|---------------|-------|
| Markdown | Interactive diff review via `deploy_managed_file` (SOURCE is the source of truth; one menu: overwrite / accept & adopt / merge & adopt / skip / abort); rendered `~/.aitools/instructions/USER.md` uses `MANAGED_NO_REVIEW=true` / `-NoReview` (read-only copy, backup kept) | `CLAUDE.md`, `~/.aitools/instructions/USER.md`, `~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc` (converted, no adopt) + `~/.cursor/rules/user-preferences.mdc` (`alwaysApply: true`, no adopt), `~/.gemini/config/AGENTS.md` (no YAML frontmatter, `< 24,000 B`, no adopt), `~/.gemini/config/rules/*.md` (`trigger: always_on`, `< 24,000 B`/file, no adopt), `~/.codex/AGENTS.md` (inlined `USER.md` + non-retired rules, `<= 65,536 B`, no adopt; `AGENTS.override.md` emits `WARN`), `~/.config/opencode/AGENTS.md` (copy of `USER.md`, non-empty check, no adopt), every file of a skill directory (`~/.claude/skills/<name>/**`, `~/.agents/skills/<name>/**`, and `~/.cursor/skills/<name>/**` in `cursor-cloud` only) |
| JSON config | Read-then-merge on managed fields. Profile-sourced fields (`settings.json`) use granular field-level review (`sync_managed_json` / `Sync-ManagedJson`: auto-adopt when profile silent, per-leaf overwrite/adopt/skip/abort on divergence); harness-managed keys (`hooks` in `~/.claude/settings.json`, `aitools-*` in `~/.gemini/config/hooks.json`, `version` + `hooks` in `~/.cursor/hooks.json`, Tier-2 opt-in `description` + `hooks` in `~/.codex/hooks.json` with dual `command`/`commandWindows`), Antigravity MCP (`~/.gemini/config/mcp_config.json`, 3-state read-only `config.json.plugins` guard), Antigravity skills collision guard (`~/.gemini/config/skills.json` `"exclude"` with anchored `"/.agents/skills/<name>"` entries, omitting `"entries"` per RFI `e7bd-15`, preserving user keys & custom excludes, POSIX `python3` fallback when `node` is absent), and the OpenCode V2 config (`~/.config/opencode/opencode.json`: `setup-user-opencode` keeps `"~/.aitools/rules/*.md"` in `instructions`, strips stale `.claude/rules` entries, writes `$schema` on a new file, preserves every other key, warns on V1 keys `plugin`/`permission`/`tools`; POSIX `python3` fallback when `node` is absent) reconcile silently. Repo-owned internal manifest `~/.aitools/hooks/hooks-manifest.json` deploys with `MANAGED_NO_REVIEW=true` / `-NoReview` (whole-file overwrite with backup, zero review). Other JSON deployed through `deploy_managed_file` is reviewed field by field with SOURCE owning every field (`review_json_fields` / `Review-JsonFields`: `[o]verwrite` removes `local-only` keys interactively or under `--force`; safe EOF `s`, non-interactive `keep`; no merge). `~/.gemini/config/config.json` is read-only / never modified | `~/.claude/settings.json`, `~/.cursor/mcp.json`, `~/.cursor/hooks.json`, `~/.gemini/config/mcp_config.json`, `~/.gemini/config/hooks.json` (single global target, RFI `1d6c-19`), `~/.gemini/config/skills.json`, `~/.config/opencode/opencode.json`, `~/.codex/hooks.json` (Tier-2 opt-in), `~/.aitools/hooks/hooks-manifest.json`, deployed JSON |
| TOML config | Read-then-merge of managed fleet defaults + profile leaves via `toml_config_merge` / `Invoke-TomlConfigMerge` (backwards-compatible aliases `grok_config_merge` / `Invoke-GrokConfigMerge`). Grok (`setup-user-cursor.sh/.ps1` step 6, summary `grok config`, presence-guarded on `${GROK_HOME:-~/.grok}`): `[compat.cursor]` `{rules,agents,skills,hooks,mcps}` = `false` + `profile.json` `grok.config`. Codex (`setup-user-codex.sh/.ps1` step 2, summary `codex config`, presence-guarded via `codex_is_installed` / `Test-CodexInstalled`): `project_doc_max_bytes = 65536` + `[features] multi_agent = true` + `profile.json` `codex.config`, strictly preserving `[hooks.state]`. No review menu. Backup, write, validate by re-rendering. Unparseable files stay unchanged. Preserved: every other byte | `~/.grok/config.toml` (`$GROK_HOME/config.toml`), `~/.codex/config.toml` (`$CODEX_HOME/config.toml`) |
| Hook engine & scripts | Two-stage: `deploy-harness` deploys `shared/hooks/**` (`tree`) into `~/.aitools/hooks/` via `deploy_managed_file` (diff review + adopt on hook code files; `MANAGED_NO_REVIEW=true` / `-NoReview` on internal `hooks-manifest.json`) + `.aitools-hooks-manifest` and `scripts/register-hooks.py` into `~/.aitools/bin/`; `setup-user-hooks` -> `register-hooks.py` registers `dispatch.py` into native harness configs (for OpenCode, `registrationMode: "plugin-ts"`: it writes the generated `index.ts` + `package.json` into `~/.config/opencode/plugins/aitools/`, sole owner, backup outside `plugins/` in `~/.aitools/backups/opencode-plugin/`, never editing `opencode.json`) and cleans manifest `retired[]` / `migrated_legacy[]` from `~/.claude/hooks/` (preserving user-created `*.sh` with reverse discovery) | `~/.aitools/hooks/**` (`dispatch.py`, `hooks-manifest.json`, `ait_hooks/**`, `legacy/workflow-delegation-guard.sh`), `~/.aitools/bin/*.py`, `~/.config/opencode/plugins/aitools/{index.ts,package.json}` |

`deploy_managed_file()` / `Deploy-ManagedFile` is defined in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1`.
Full state machine spec: `@reference/managed-file-deployment.md`.
Choices and failure handling: `@.claude/rules/agentic-standards.md`
"Managed-file review choices and merge". There is no ancestor and no deploy
state.

**Adopt target.** Callers pass the absolute path of the repo file the
content came from (`ADOPT_PATH` / `-AdoptPath`, `""` for none). On accept &
adopt or merge & adopt the library writes that file itself, in the same
step. Callers never copy files back. An adopt target in the aitools repo is
a working-tree change only (no commit, no push). An adopt target in the
dotprofile repo is committed and pushed to its main automatically (N-Q2).
CLAUDE.md, a template, passes an adopt filter that strips the machine
footer and reverses the interpolation (bash: 6th argument `ADOPT_FILTER`,
a function name — `claude_md_adopt_filter` in `setup-user-claude.sh`;
PS1: `-AdoptFilter` scriptblock — `$claudeMdAdoptFilter` in
`setup-user-claude.ps1`).

### Content sources

Deployed content originates from two repos:

| Source | Priority | What it provides |
|--------|----------|-----------------|
| Dotprofile repo (`aitools-<username>`) | Primary (wins if present) | CLAUDE.md template, profile.json (preferences, identity, machine profiles, optional `mcp.chromeDevtoolsArgs`). Its `claude/rules/` and `claude/skills/` are not harness sources (commander, 2026-11-06) |
| aitools repo (`shared/`) | Fallback | `claude-shared.md` template, hook engine (`shared/hooks/`), skills, rules, shell aliases |
| aitools repo -> `~/.aitools/` (`deploy-harness`) | Rules, skills, and hooks from `shared/` only (commander, 2026-11-06; PR `#222`/`#227`; Option AGY-Direct RFI `e7bd-14`) | reference (read-only), registries (read-only), hooks (`tree` from `shared/hooks/` + `.aitools-hooks-manifest`), skills (`units` + `.aitools-skills-manifest`), rules (`flat-md` + `.aitools-rules-manifest`), `instructions/USER.md` (rendered once via `render_user_instructions` / `Get-RenderedUserInstructions` with `MANAGED_NO_REVIEW=true` / `-NoReview`), bin (5 Python CLIs: `harness-db.py`, `read-session.py`, `read-session-full.py`, `ait-harvest.py`, `register-hooks.py`), and `config.json` generated from `profile.json`; backs up and removes retired legacy `~/.aitools/antigravity/`. Rules, instructions, and skills reach harnesses via `setup-user-claude`, `setup-user-opencode`, `setup-user-agents`, `setup-user-cursor`, `setup-user-antigravity`, and `setup-user-codex`; hooks are registered by `setup-user-hooks` -> `~/.aitools/bin/register-hooks.py`. Detail: `@reference/harness.md` "Deployed harness (`~/.aitools`)", `@reference/artifact-manifests.md`, `@reference/rules.md`, `@reference/skills.md` |

- **Template interpolation**: `{{PLACEHOLDER}}` tokens in `CLAUDE.md` are
  replaced with this machine's profile values when the setup script runs on
  that machine (dev path and generated `deploy/` scripts alike).
  `deploy-harness` also renders `~/.aitools/instructions/USER.md` once from
  `<dotprofile>/claude/CLAUDE.md` (else `shared/claude-shared.md`) via
  `render_user_instructions` / `Get-RenderedUserInstructions`
  (`MANAGED_NO_REVIEW=true` / `-NoReview`, read-only copy, backup kept).
- **Machine profile selection**: one resolver (`aitools-profile.sh` / `.ps1`,
  through `resolve_machine_profile` / `Resolve-MachineProfile`): override ->
  environment -> `profiles[<machine id>]` -> `config.json` `machineId` (only
  when the id cannot be detected) -> `config.json` `machineAlias` (2.1
  profiles only) -> hostname (warns) -> no match = ERROR, never another
  machine's profile. Order and failure behaviour: `@reference/user-repo.md`
  "Resolution".
- **Rules**: `deploy-harness` copies `shared/rules/` only into
  `~/.aitools/rules/` (aitools `.claude/rules/` is project scope, loaded only
  in aitools sessions; dotprofile `claude/rules/` is not a harness source;
  commander, 2026-11-06) and writes `~/.aitools/rules/.aitools-rules-manifest`
  (each rule's source, or `retired`). Fan-out consumers copy every non-retired
  rule: `setup-user-claude` into `~/.claude/rules/` (adopt target: source file),
  `setup-user-cursor` (presence-guarded on `~/.cursor`) into `~/.cursor/rules/`
  (converted to `.mdc`, no adopt) plus `~/.cursor/rules/user-preferences.mdc`
  (`alwaysApply: true`, from `~/.aitools/instructions/USER.md`, RFI `e7bd-16`,
  and stripping zombie `## Agent relay channel` from `~/.cursor/AGENTS.md`),
  `setup-user-antigravity` (presence-guarded on `~/.gemini/config`) into
  `~/.gemini/config/rules/*.md` via `antigravity_rule_from_md` /
  `ConvertTo-AntigravityRule` (`trigger: always_on` added on fan-out only, no
  adopt, `< 24,000 B`/file, `60,000 B` advisory aggregate warning, retired rule
  backups outside `rules/` in `~/.aitools/backups/antigravity-rules/`), and
  `setup-user-codex` (presence-guarded via `codex_is_installed` /
  `Test-CodexInstalled`) inlining non-retired rules alongside `USER.md` into
  `~/.codex/AGENTS.md` (`<= 65,536 B`, no adopt; never writes Markdown into
  `~/.codex/rules/`, which is Codex's Starlark execpolicy engine). All four
  update managed files, preserve unmanaged files, and honor retired rules in
  `.aitools-rules-manifest`. OpenCode gets no rule copy: `setup-user-opencode`
  (presence-guarded via `opencode_is_installed` / `Test-OpencodeInstalled`)
  keeps `"~/.aitools/rules/*.md"` in the `instructions` array of
  `~/.config/opencode/opencode.json` and deploys
  `~/.config/opencode/AGENTS.md` from `~/.aitools/instructions/USER.md`.
  Detail: `@reference/harness.md` "Rules manifest and retired rules",
  `@reference/rules.md`, `@reference/deploy-harness-fanout.md`.
- **Antigravity Option AGY-Direct (`RFI e7bd-14`, `e7bd-15`, `e7bd-28`)**: the
  legacy bootstrap plugin is 100% retired; `deploy-harness` safely backs up and
  removes `~/.aitools/antigravity/` to `~/.aitools/antigravity.bak.<UTC>/`.
  `setup-user-antigravity.sh/.ps1` (presence-guarded on `~/.gemini/config` —
  never creates it, emits `n/a (not installed)` when absent; never modifies
  `config.json` or `mcp_config.json`): (1) cleans legacy
  `~/.gemini/config/plugins/aitools/` (verified backup outside `plugins/` to
  `~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/`), (2) deploys
  `~/.gemini/config/AGENTS.md` from `~/.aitools/instructions/USER.md` (no YAML
  frontmatter, `< 24,000 B`), (3) fans `~/.aitools/rules/*.md` into
  `~/.gemini/config/rules/*.md`, (4) logs a read-only `chrome-devtools-plugin`
  version-lag notice against `scripts/vendored-skills.json`, and (5)
  read-then-merges `~/.gemini/config/skills.json` `"exclude"` with anchored
  `"/.agents/skills/<name>"` entries for enabled non-aitools plugin skills that
  collide with non-retired `~/.aitools/skills/` (3-state read-only
  `config.json.plugins` guard + POSIX `python3` fallback; omits `"entries"` per
  RFI `e7bd-15`; preserves user keys & custom excludes). Summary tool names:
  `"antigravity"`, `"antigravity agents"`, `"antigravity rules"`,
  `"antigravity skills"`.
- **Skills**: user-level skills in `shared/skills/` (aitools-authored;
  `chrome-devtools` and `a11y-debugging` vendored from upstream) are the only
  harness skills; project skills in `.claude/skills/` load only in aitools
  sessions, and dotprofile `claude/skills/` is not a harness source (commander,
  2026-11-06). `deploy-harness` copies `shared/skills/` into
  `~/.aitools/skills/<name>/` and writes
  `~/.aitools/skills/.aitools-skills-manifest` (source, or `retired`).
  `setup-user-claude` fans non-retired skills to `~/.claude/skills/` (adopt
  target: source file), `setup-user-agents` (presence-guarded via
  `agents_skills_applicable` / `Test-AgentsSkillsApplicable`) fans them to
  `~/.agents/skills/` only (never creates `~/.agents/rules/` or
  `~/.agents/AGENTS.md`; summary tool `"agents skills"`), and
  `setup-user-cursor` (presence-guarded on `~/.cursor`) fans to
  `~/.cursor/skills/` strictly in `is_cursor_cloud` / `Test-CursorCloud`
  (`RFI e7bd-17`; elsewhere it emits `OK "cursor skills" "n/a (uses
  ~/.agents/skills)"` and prunes the old aitools copies there:
  `@.claude/rules/config-file-safety.md` "Directory deployment"). Antigravity
  reads `~/.agents/skills/` with its `~/.gemini/config/skills.json`
  `"exclude"` guard; Codex and OpenCode read
  `~/.agents/skills/` too (`setup-user-codex` never creates `~/.codex/skills/`,
  `setup-user-opencode` never creates `~/.config/opencode/skills/`). A user
  skill or symlink not
  created by fan-out is never overwritten or removed. `setup-user-skills` runs
  only as fallback when `~/.aitools/skills` is absent (`shared/skills/` only;
  dead dotprofile `claude/skills/` branch removed; `~/.cursor/skills/` gated to
  `cursor-cloud`), keeping reverse discovery and excluding retired skill names
  (`aitool-continue`, `aitool-eval`, `aitool-ops`, `tool-adopt`). Detail:
  `@reference/skills.md`.
- **Hooks**: canonical source in `shared/hooks/**` (`dispatch.py`,
  `hooks-manifest.json` v2.0, `ait_hooks/**`,
  `legacy/workflow-delegation-guard.sh`), deployed recursively (`tree`) by
  `deploy-harness` to `~/.aitools/hooks/` + `.aitools-hooks-manifest`, then
  registered into `~/.claude/settings.json`, `~/.gemini/config/hooks.json`
  (single global target, RFI `1d6c-19`), `~/.cursor/hooks.json`, the OpenCode
  `plugin-ts` package (`~/.config/opencode/plugins/aitools/`, Tier-1, written
  only when `~/.config/opencode` exists), and Tier-2
  opt-in `~/.codex/hooks.json` (`setup-user-hooks.sh --harnesses codex` /
  `setup-user-hooks.ps1 -Harness codex`; requiring `/hooks` SHA-256 trust
  approval in Codex CLI) by `setup-user-hooks` ->
  `~/.aitools/bin/register-hooks.py` (`Q-HAK-2`,
  `Q-HAK-4` fail-fast exit 1 if `deploy-harness` has not run; writes
  `.deployed-harnesses.json`; cleans manifest `retired[]` /
  `migrated_legacy[]` from `~/.claude/hooks/` while preserving user-created
  hooks).

Full spec: `@reference/user-repo.md`

### Shared requirements (all types)

These apply equally regardless of file type:

1. **Backup before write**: call `backup_file` / `Backup-File` before
   writing to an existing file. For markdown, hook engine & script types, and
   deployed JSON, `deploy_managed_file` handles this internally, for LOCAL
   and for the adopt target, and restores the backups when a write, merge or
   validation fails. For TOML config, `toml_config_merge()` in
   `@scripts/aitools-lib.sh` / `Invoke-TomlConfigMerge` in
   `@scripts/aitools-lib.ps1` (backwards-compatible aliases
   `grok_config_merge()` / `Invoke-GrokConfigMerge`) calls `backup_file` /
   `Backup-File` internally before writing and restores the previous file (or
   removes a new one) on validation failure. For the other JSON config writers,
   the caller MUST call it explicitly.
2. **Diff logging**: log what changed to deploy.log before writing.
   Markdown and hook/script files: handled by `deploy_managed_file`. JSON
   config: log changed fields with old -> new values. TOML config:
   `toml_config_merge()` / `Invoke-TomlConfigMerge` logs `CHANGED:` and
   `ADDED:` keys at `detail` before writing.
3. **Post-write validation**: verify the written file immediately.
   JSON: valid parse + required keys (including `~/.gemini/config/skills.json`
   JSON object + string-array `exclude`, `~/.config/opencode/opencode.json`
   JSON object whose `instructions` string array holds
   `"~/.aitools/rules/*.md"` with no stale `.claude/rules` entry and no newly
   introduced V1 key, rolled back on failure, and `register-hooks.py` atomic
   write + required-key validation with backup restore). TOML:
   `toml_config_merge()` /
   `Invoke-TomlConfigMerge` re-renders the written file and requires status
   `unchanged`, rolling back on failure. Markdown: non-empty + required
   structure (`~/.gemini/config/AGENTS.md` enforces pre-deploy and post-write
   no-YAML-frontmatter validation via `_agy_has_yaml_frontmatter` /
   `Test-AgyHasYamlFrontmatter` in `@scripts/setup-user-antigravity.sh` /
   `.ps1` and `< 24,000`-byte cap via `antigravity_rule_check_bytes` /
   `Test-AntigravityRuleBytes`; `~/.gemini/config/rules/*.md` enforces
   post-write `---` YAML frontmatter `trigger: always_on` via
   `_agy_rule_has_always_on` / `Test-AgyRuleHasAlwaysOn`, `< 24,000`-byte
   per-file cap, and `60,000`-byte advisory aggregate warning via
   `antigravity_rules_check_budget` / `Test-AntigravityRulesBudget`;
   `~/.cursor/rules/*.mdc` checks `---` frontmatter; `~/.codex/AGENTS.md`
   enforces `1..65,536`-byte UTF-8 pre-write and post-write checks with
   rollback on violation; `~/.config/opencode/AGENTS.md` gets a post-write
   non-empty check with rollback). Shell/Python scripts:
   non-empty + executable bit preserved where source is executable.
4. **Outcome tracking**: every deployment must resolve to a governed
   outcome and report it through the `aitools-lib` helpers
   (`@reference/logging.md` section 8): the tool's status as an OK record
   (`write_summary OK`), and each warning and each error once, by the
   helper that logs it. `deploy_managed_file` results (created, updated,
   verified, accept & adopt, skipped, failed) are recorded with the deploy
   tracker, which writes the OK status record and the DETAIL records. On
   `failed` the library has already recorded the error (`write_error`
   under the tool name the caller passed: WHAT the failed step, REASON the
   write, AI merge, adopt filter or validation error), and on
   `skipped` the warning; the run continues with the next file. A fan-out
   consumer that backs up and deletes its copy of a retired rule or skill, or
   an old aitools skill copy (the Cursor prune outside `cursor-cloud`),
   records `removed` (the outcome `/glossary` also calls `retired`); an
   outcome the tracker does not know is logged and counted as `failed`.

### Platform-specific config values

JSON config files may contain values that differ by platform, and a few
by environment. OS guards in setup scripts ensure the correct platform
variant is deployed; the environment API selects environment variants.
Examples:

| Config | Field | Windows | macOS | Linux |
|--------|-------|---------|-------|-------|
| Claude Code MCP registration (`claude mcp add --scope user`, `~/.claude.json`) | chrome-devtools command | `cmd /c npx chrome-devtools-mcp@latest -- --isolated` | `npx chrome-devtools-mcp@latest --isolated` | same as macOS |
| `~/.gemini/config/mcp_config.json` (Antigravity; Windows `# UNVERIFIED`) | `chrome-devtools-mcp` command | `cmd /c npx -y chrome-devtools-mcp@latest --isolated` (+ `mcp.chromeDevtoolsArgs` & user extra flags) | `npx -y chrome-devtools-mcp@latest --isolated` (+ `mcp.chromeDevtoolsArgs` & user extra flags) | same as macOS (+ D-CHR2 args in `claude-code-web`) |
| `~/.cursor/mcp.json`, `~/.claude.json`, `~/.gemini/config/mcp_config.json` | chrome-devtools command, Claude Code web environment (D-CHR2) | n/a | n/a | `npx -y chrome-devtools-mcp@latest --isolated --headless --chromeArg=--no-sandbox` |
| `~/.claude/settings.json` | hook command (`dispatch.py`) | `<py> "C:/Users/.../.aitools/hooks/dispatch.py" --harness claude-code ...` (forward slashes; Git Bash) | `<py> "/Users/.../.aitools/hooks/dispatch.py" --harness claude-code ...` | `<py> "/home/.../.aitools/hooks/dispatch.py" --harness claude-code ...` (`/root/...` as root) |
| `~/.gemini/config/hooks.json` (Windows `# UNVERIFIED`) | hook command (`dispatch.py`) | `call "<py_win>" "C:\Users\...\.aitools\hooks\dispatch.py" --harness antigravity ...` (`cmd /c`; `call` when `<py_win>` has spaces) | `<py> "/Users/.../.aitools/hooks/dispatch.py" --harness antigravity ...` | `<py> "/home/.../.aitools/hooks/dispatch.py" --harness antigravity ...` |
| `~/.cursor/hooks.json` | hook command (`dispatch.py`) | `& "<py_posix>" "C:/Users/.../.aitools/hooks/dispatch.py" --harness cursor ...` (PowerShell `&`) | `<py> "/Users/.../.aitools/hooks/dispatch.py" --harness cursor ...` | `<py> "/home/.../.aitools/hooks/dispatch.py" --harness cursor ...` |
| `~/.config/opencode/plugins/aitools/index.ts` (Windows `# UNVERIFIED`) | `PYTHON_EXE`, `DISPATCH_PATH`, and `HOOKS_ROOT` constants (`OpenCodeAdapter.generate_files()`) | `C:\Users\...\.aitools\hooks\dispatch.py` (backslashes, as a JSON string literal) | `/Users/.../.aitools/hooks/dispatch.py` | `/home/.../.aitools/hooks/dispatch.py` |
| `~/.codex/hooks.json` (Tier-2 opt-in; Windows `# UNVERIFIED`) | hook `command` + `commandWindows` (`dispatch.py`) | `commandWindows`: `<py_win> "C:\Users\...\.aitools\hooks\dispatch.py" --harness codex ...` (emitted alongside POSIX `command`) | `command`: `<py> "/Users/.../.aitools/hooks/dispatch.py" --harness codex ...` (emitted alongside `commandWindows`) | `command`: `<py> "/home/.../.aitools/hooks/dispatch.py" --harness codex ...` (emitted alongside `commandWindows`) |

Scripts must NEVER write cross-platform values (e.g., macOS paths on
Windows) or another environment's values. The OS guard + platform
dispatch pattern and the environment API prevent this — see
`@.claude/rules/cross-platform.md` "Environment branches".

### Updating this table

Adding a row (new file type) or column (new attribute) requires updating:
this rule, `@reference/managed-file-deployment.md`,
`@.cursor/rules/managed-file-deployment.mdc`, and
the `/incident` skill if there are implementation gaps. Tool onboarding checks
this table through `/tool-adopt` step 5 ("deployment types table for a new file
type").

### Cross-references

- State machine + detail: `@reference/managed-file-deployment.md`
- Text + JSON menus: `@.claude/rules/interactive-menus.md`
- JSON write safety: `@.claude/rules/config-file-safety.md`
- AI merge: `@.claude/rules/agentic-standards.md`
- Content sources: `@reference/user-repo.md`
- Known incidents: `/incident` skill
