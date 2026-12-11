---
paths:
  - scripts/**
  - deploy/**
  - shared/**
---

## Managed File Deployment (this repo)

All setup scripts that deploy files to user directories must follow the
deployment type matching the file format. Every type has the same
correctness requirements: backup, logging, and validation. They differ
only in merge strategy.

### Deployment types

| Type | Merge strategy | Files |
|------|---------------|-------|
| Markdown | Interactive diff review via `deploy_managed_file` (SOURCE is the source of truth; one menu: overwrite / accept & adopt / merge & adopt / skip / abort) | CLAUDE.md, `~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc` (converted, no adopt), `~/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md` (presence-guarded `< 2 KB` `trigger: always_on` bootstrap rule), every file of a skill directory (`~/.claude/skills/<name>/**`, `~/.cursor/skills/<name>/**`, collision-guarded `~/.gemini/config/plugins/aitools/skills/<name>/**`) |
| JSON config | Read-then-merge on managed fields. Profile-sourced fields (settings.json) use granular field-level review (`sync_managed_json` / `Sync-ManagedJson`: auto-adopt when profile silent, per-leaf overwrite/adopt/skip/abort on divergence); harness-managed keys (`hooks` in `~/.claude/settings.json`, `aitools-*` in `~/.gemini/config/hooks.json`, `version` + `hooks` in `~/.cursor/hooks.json`) and Antigravity MCP (`~/.gemini/config/mcp_config.json`, 3-state read-only `config.json.plugins` guard) reconcile silently. Repo-owned internal manifests (`~/.aitools/hooks/hooks-manifest.json`, `~/.aitools/antigravity/plugin.json`, `~/.gemini/config/plugins/aitools/plugin.json`) deploy with `MANAGED_NO_REVIEW=true` / `-NoReview` (whole-file overwrite with backup, zero review). Other JSON deployed through `deploy_managed_file` is reviewed field by field with SOURCE owning every field (`review_json_fields` / `Review-JsonFields`: `[o]verwrite` removes `local-only` keys interactively or under `--force`; safe EOF `s`, non-interactive `keep`; no merge). `~/.gemini/config/config.json` is read-only / never modified | `~/.claude/settings.json`, `~/.cursor/mcp.json`, `~/.cursor/hooks.json`, `~/.gemini/config/mcp_config.json`, `~/.gemini/config/hooks.json` (single global target, RFI `1d6c-19`), `~/.aitools/hooks/hooks-manifest.json`, `~/.gemini/config/plugins/aitools/plugin.json`, deployed JSON |
| TOML config | Read-then-merge on the leaves of `profile.json` `grok.config`. No review menu. Backup, write, validate by re-rendering. A file that does not parse is left unchanged. Managed: every leaf of `profile.json` `grok.config`. Preserved: every other byte. Script: `setup-user-cursor.sh/.ps1` step 6. Summary tool name: `grok config` | `~/.grok/config.toml`, or `$GROK_HOME/config.toml` when `GROK_HOME` is set and non-empty |
| Hook engine & scripts | Two-stage: `deploy-harness` deploys `shared/hooks/**` (`tree`) into `~/.aitools/hooks/` via `deploy_managed_file` (diff review + adopt on hook code files; `MANAGED_NO_REVIEW=true` / `-NoReview` on internal `hooks-manifest.json`) + `.aitools-hooks-manifest` and `scripts/register-hooks.py` into `~/.aitools/bin/`; `setup-user-hooks` -> `register-hooks.py` registers `dispatch.py` into native harness configs and cleans manifest `retired[]` / `migrated_legacy[]` from `~/.claude/hooks/` (preserving user-created `*.sh` with reverse discovery) | `~/.aitools/hooks/**` (`dispatch.py`, `hooks-manifest.json`, `ait_hooks/**`, `legacy/workflow-delegation-guard.sh`), `~/.aitools/bin/*.py` |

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
| aitools repo (`shared/`) | Fallback | claude-shared.md template, hook engine (`shared/hooks/`), skills, rules, Antigravity bootstrap plugin (`shared/antigravity/`), shell aliases |
| aitools repo -> `~/.aitools/` (`deploy-harness`) | Rules, skills, hooks, and Antigravity plugin from `shared/` only (commander, 2026-11-06; PR `#222`/`#227`) | reference (read-only), registries (read-only), hooks (`tree` from `shared/hooks/` + `.aitools-hooks-manifest`), skills (`units` + `.aitools-skills-manifest`), rules (`flat-md` + `.aitools-rules-manifest`), antigravity (`tree` from `shared/antigravity/`), bin (5 Python CLIs: `harness-db.py`, `read-session.py`, `read-session-full.py`, `ait-harvest.py`, `register-hooks.py`), and `config.json` generated from `profile.json`. Rules and skills reach the tools through the `setup-user-claude`, `setup-user-cursor`, and `setup-user-antigravity` fan-outs (every non-retired name); hooks are registered by `setup-user-hooks` -> `~/.aitools/bin/register-hooks.py`. Detail: `@reference/harness.md` "Deployed harness (`~/.aitools`)", `@reference/artifact-manifests.md`, `@reference/rules.md`, `@reference/skills.md` |

- **Template interpolation**: `{{PLACEHOLDER}}` tokens in CLAUDE.md replaced with this machine's profile values when the setup script runs on that machine (dev path and generated deploy/ scripts alike)
- **Machine profile selection**: one resolver (`aitools-profile.sh` / `.ps1`, through `resolve_machine_profile` / `Resolve-MachineProfile`): override → environment → `profiles[<machine id>]` → config.json `machineId` (only when the id cannot be detected) → config.json `machineAlias` (2.1 profiles only) → hostname (warns) → no match = ERROR, never another machine's profile. Order and failure behaviour: `@reference/user-repo.md` "Resolution"
- **Rules**: deploy-harness copies `shared/rules/` only into `~/.aitools/rules/` (aitools `.claude/rules/` is project scope, loaded only in aitools sessions; the dotprofile `claude/rules/` is not a harness source; commander, 2026-11-06) and writes `~/.aitools/rules/.aitools-rules-manifest` (each rule's source, or `retired`; a rule a previous run took from `.claude/rules/` or the dotprofile is retired). The fan-out consumers copy from there, every rule except the retired ones: `setup-user-claude` into `~/.claude/rules/` (adopt target: the rule's source file, when it is on the machine), `setup-user-cursor` into `~/.cursor/rules/` (converted to `.mdc`, no adopt). Both update managed files, preserve unmanaged files, and back up and remove their own copy of a retired rule. Antigravity does NOT receive fanned-out `shared/rules/` copies; it loads the `< 2 KB` `trigger: always_on` bootstrap pointer rule from `~/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md`. Detail: `@reference/harness.md` "Rules manifest and retired rules", `@reference/rules.md`
- **Antigravity bootstrap plugin**: `deploy-harness` copies `shared/antigravity/**` (`tree`) into `~/.aitools/antigravity/` (`plugin.json` with `MANAGED_NO_REVIEW=true` / `-NoReview`; `rules/aitools-bootstrap.md` with interactive diff review + adopt). `setup-user-antigravity.sh/.ps1` (presence-guarded on `~/.gemini/config` — never creates it, skips with `n/a (not installed)` when absent) deploys `plugin.json` (`MANAGED_NO_REVIEW=true` / `-NoReview`, read-only internal manifest, backup kept) and `rules/aitools-bootstrap.md` (interactive diff review + adopt) into `~/.gemini/config/plugins/aitools/` via `deploy_managed_file` (validating JSON object + string `name` on `plugin.json`, and `---` YAML frontmatter + `< 2048`-byte budget on `aitools-bootstrap.md`), logs a read-only version-lag notice against `scripts/vendored-skills.json`, and fans out non-colliding shared skills (below). Never modifies `~/.gemini/config/config.json` or `~/.gemini/config/mcp_config.json`, and never creates `~/.gemini/config/plugins/aitools/hooks.json`
- **Skills**: user-level skills in `shared/skills/` (aitools-authored; `chrome-devtools` and `a11y-debugging` vendored from upstream) are the only harness skills; project skills in `.claude/skills/` load only in aitools sessions, and the dotprofile `claude/skills/` is not a harness source (commander, 2026-11-06). deploy-harness copies `shared/skills/` into `~/.aitools/skills/<name>/` and writes `~/.aitools/skills/.aitools-skills-manifest` (each skill's source, or `retired`; a skill a previous run took from `.claude/skills/` or the dotprofile is retired). `setup-user-claude` fans out every non-retired skill directory to `~/.claude/skills/` (adopt target: the source file), `setup-user-cursor` to `~/.cursor/skills/` (no adopt), and `setup-user-antigravity` to `~/.gemini/config/plugins/aitools/skills/` with the dynamic 3-state `config.json.plugins` collision guard (`antigravity_enabled_plugin_info` / `Get-AntigravityEnabledPluginInfo`, excluding `aitools`, skipping overlapping skills from enabled plugins and pruning stale colliding harness copies). A skill directory the fan-out did not create (a user's own skill, a symlink) is never overwritten or removed. `setup-user-skills` deploys only when `~/.aitools/skills` does not exist (fallback: `shared/skills/` and the dotprofile `claude/skills/`, the dotprofile wins on a name clash) and keeps reverse discovery. Detail: `@reference/skills.md`
- **Hooks**: canonical source in `shared/hooks/**` (`dispatch.py`, `hooks-manifest.json` v2.0, `ait_hooks/**`, `legacy/workflow-delegation-guard.sh`), deployed recursively (`tree`) by `deploy-harness` to `~/.aitools/hooks/` + `.aitools-hooks-manifest`, then registered into `~/.claude/settings.json`, `~/.gemini/config/hooks.json` (single global target, RFI `1d6c-19`), and `~/.cursor/hooks.json` by `setup-user-hooks` -> `~/.aitools/bin/register-hooks.py` (`Q-HAK-2`, `Q-HAK-4` fail-fast exit 1 if `deploy-harness` has not run; writes `.deployed-harnesses.json`; cleans manifest `retired[]` / `migrated_legacy[]` from `~/.claude/hooks/` while preserving user-created hooks)

Full spec: `@reference/user-repo.md`

### Shared requirements (all types)

These apply equally regardless of file type:

1. **Backup before write**: call `backup_file` / `Backup-File` before
   writing to an existing file. For markdown, hook engine & script types, and
   deployed JSON, `deploy_managed_file` handles this internally, for LOCAL
   and for the adopt target, and restores the backups when a write, merge or
   validation fails. For TOML config, `grok_config_merge()` in
   `@scripts/aitools-lib.sh` / `Invoke-GrokConfigMerge` in
   `@scripts/aitools-lib.ps1` calls `backup_file` / `Backup-File` internally
   before writing and restores the previous file (or removes a new one) on
   validation failure. For the other JSON config writers, the caller MUST call
   it explicitly.
2. **Diff logging**: log what changed to deploy.log before writing.
   Markdown and hook/script files: handled by `deploy_managed_file`. JSON config: log
   changed fields with old → new values. TOML config: `grok_config_merge()` /
   `Invoke-GrokConfigMerge` logs `CHANGED:` and `ADDED:` keys at `detail`
   before writing.
3. **Post-write validation**: verify the written file immediately.
   JSON: valid parse + required keys (including `plugin.json` non-empty string
   `name` and `register-hooks.py` atomic write + required-key validation with
   backup restore). TOML: `grok_config_merge()` / `Invoke-GrokConfigMerge`
   re-renders the written file and requires status `unchanged`, rolling back
   on failure. Markdown: non-empty + required sections (`rules/aitools-bootstrap.md`
   also checks `---` YAML frontmatter and `< 2048`-byte budget). Shell/Python
   scripts: non-empty + executable bit preserved where source is executable.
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
   consumer that backs up and deletes its copy of a retired rule or skill
   records `removed`; an outcome the tracker does not know is logged and
   counted as `failed`.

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
