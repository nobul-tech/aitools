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

## Config File Write Safety (this repo)

### Intent

#### Purpose

Prevent silent data loss when setup scripts write JSON, TOML, or Markdown
config files or manage user config directories.

#### Scope

Read-then-merge defaults, managed vs preserved headers, overwrite exceptions,
read-only/presence-guarded targets, backup/diff/validation requirements, and
additive directory deployment across `scripts/`.

#### Audience

Agents and maintainers writing or auditing config-writing scripts in `scripts/`.

Scripts that write JSON config files (`~/.aitools/config.json`,
`~/.claude/settings.json`, `~/.cursor/mcp.json`, `~/.cursor/hooks.json`,
`~/.gemini/config/mcp_config.json`, `~/.gemini/config/hooks.json`,
`~/.gemini/config/skills.json`, `~/.config/opencode/opencode.json`, and Tier-2
opt-in `~/.codex/hooks.json`) must follow read-then-merge by default. Blind
overwrites silently drop user data and non-managed fields.

### Default: read-then-merge

1. Read the existing file
2. Parse JSON (handle missing vs corrupt -- see below)
3. Set only the fields the script manages
4. Write the merged result

### Managed vs preserved fields

Every config-writing script must document in its header comment which fields it
owns (manages) and which it preserves. Example:

```text
# Managed fields: mcpServers.chrome-devtools, mcpServers.vercel, mcpServers.webflow
# Preserved: all other mcpServers entries, all other top-level keys
```

### Overwrite exceptions

A script may overwrite (not merge) only when it is the **sole owner** of the entire
file (e.g., `setup-user-claude` owns `~/.claude/CLAUDE.md`, `register-hooks.py`
owns `~/.aitools/hooks/.deployed-harnesses.json`). The script header must
document: `# Overwrites: yes (sole owner of this file)`.

### Read-only / never-modified configs

- **`~/.gemini/config/config.json`**: **READ-ONLY** — inspected by
  `antigravity_enabled_plugin_info()` / `Get-AntigravityEnabledPluginInfo` and
  `antigravity_check_plugin_version_lag()` / `Test-AntigravityPluginVersionLag`
  for the 3-state plugin guard, and **NEVER modified** by
  `setup-user-antigravity`, `setup-user-mcp`, `setup-user-hooks`, or
  `register-hooks.py` (Option AGY-Direct deploys native `AGENTS.md`,
  `rules/*.md`, and `skills.json` `"exclude"` without editing `config.json`).
- **Presence-guarded harness directories**: **NEVER created** on machines
  without the corresponding harness — `~/.gemini/config`
  (`setup-user-antigravity`, `setup-user-mcp`, `setup-user-hooks`,
  `register-hooks.py`), `~/.cursor` (`setup-user-cursor` steps 4-5),
  `${GROK_HOME:-~/.grok}` (`setup-user-cursor` step 6), `${CODEX_HOME:-~/.codex}`
  (`setup-user-codex` via `codex_is_installed` / `Test-CodexInstalled`; never
  created when absent and `codex` is not installed),
  `${OPENCODE_CONFIG_DIR:-~/.config/opencode}` (`setup-user-opencode` via
  `opencode_is_installed` / `Test-OpencodeInstalled`; never created when absent
  and `opencode` is not on `PATH`; `setup-user-hooks` and `register-hooks.py`
  never create it), and `~/.agents` (`setup-user-agents` via
  `agents_skills_applicable` / `Test-AgentsSkillsApplicable`; never creates
  `~/.agents/rules/` or `~/.agents/AGENTS.md`).
- **Codex non-touch paths and preserved tables**:
  - **`~/.codex/AGENTS.override.md`**: **NEVER modified** (`setup-user-codex`
    emits a non-blocking `WARN` when present because Codex gives it precedence
    over `AGENTS.md`).
  - **`~/.codex/skills/` (incl. `.system/`)**: **NEVER created or written**
    (Codex consumes universal `~/.agents/skills/` from `setup-user-agents`;
    mirroring into `~/.codex/skills/` triggers path-only dedup duplicates).
  - **`~/.codex/rules/`**: **NEVER created or written with Markdown**
    (`~/.codex/rules/*.rules` is Codex's Starlark `prefix_rule(...)`
    execpolicy engine only; harness prose rules inline into `~/.codex/AGENTS.md`).
  - **`~/.codex/config.toml` `[hooks.state]`**: **strictly preserved** by
    `toml_config_merge()` / `Invoke-TomlConfigMerge` (stores Codex's `/hooks`
    SHA-256 trust hashes; never inline `[hooks]` in `config.toml`).
- **OpenCode non-touch paths and preserved keys**:
  - **`~/.opencode/`**: **NEVER created** (OpenCode walks ancestor directories
    up to the home directory, so a config there shadows `~/.config/opencode/`
    for every repo under it). `setup-user-opencode` emits a non-blocking `WARN`
    when `~/.opencode/opencode.json` or `opencode.jsonc` exists and never
    deletes it.
  - **`~/.config/opencode/skills/`**: **NEVER created** (OpenCode consumes
    universal `~/.agents/skills/` from `setup-user-agents`).
  - **`~/.config/opencode/opencode.json`**: `setup-user-opencode` manages only
    `instructions` (keeps `"~/.aitools/rules/*.md"`, strips stale
    `.claude/rules` entries) and `$schema` on a new file. Every other key and
    every user-authored instruction is preserved; V1 keys (`plugin`,
    `permission`, `tools`) get a non-blocking `WARN` and stay untouched.
    `register-hooks.py` **NEVER modifies** `opencode.json` or `opencode.jsonc`.
  - **`~/.config/opencode/plugins/aitools/`**: `register-hooks.py` is the sole
    owner of the generated `index.ts` and `package.json`; it refuses a
    symlinked plugin directory and backs the directory up OUTSIDE `plugins/`
    to `~/.aitools/backups/opencode-plugin/` before an update.
- **Retired `~/.gemini/config/plugins/aitools/`**: retired under Option
  AGY-Direct (`RFI e7bd-14`); `setup-user-antigravity` backs up recognizable
  retiring copies OUTSIDE `plugins/` to
  `~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/` before removal
  (never creates plugin `hooks.json`; `~/.gemini/config/hooks.json` is the
  single global Antigravity hooks target per RFI `1d6c-19`).
- **`~/.cursor/cli-config.json`**: **retired / not written**
  (`setup-user-cursor` step 3 leaves existing files untouched; step 6 merges
  managed fleet defaults `[compat.cursor]` = `false` + `profile.json`
  `grok.config` into `~/.grok/config.toml`).
- **`~/.cursor/AGENTS.md`**: `setup-user-cursor` step 4 backs up and strips
  only the zombie `## Agent relay channel` section, deleting the file only if
  empty and preserving all user content.

### Empty `catch {}` anti-pattern

When reading JSON before merge, distinguish file-not-found (start fresh) from
parse errors (warn the user). Never silently swallow parse errors:

```javascript
let config = {};
try {
    config = JSON.parse(fs.readFileSync(f, 'utf8'));
} catch (e) {
    if (e.code !== 'ENOENT') {
        console.error('Warning: ' + f + ' is invalid JSON, starting with empty config');
    }
}
```

### Anti-patterns

- `cat > file << EOF` for any JSON file not solely owned by the script
- `ConvertTo-Json | WriteAllText` without reading existing content first
- `try { ... } catch {}` that swallows both ENOENT and parse errors

### Backup before overwrite

Scripts MUST back up targets before writing, regardless of ownership model
or deployment type. This applies equally to all managed file types:

- **Markdown, hook engine, and script files**: `deploy_managed_file` calls
  `backup_file` internally — callers need not call it separately
- **JSON config files**: caller MUST call `backup_file` / `Backup-File`
  before the merge write
- **TOML config files**: `toml_config_merge()` in `@scripts/aitools-lib.sh` /
  `Invoke-TomlConfigMerge` in `@scripts/aitools-lib.ps1` (backwards-compatible
  aliases `grok_config_merge()` / `Invoke-GrokConfigMerge`) calls
  `backup_file` / `Backup-File` internally before writing and restores the
  previous file (or removes a new one) on validation failure

Retention:

- **Single files**: `<file>.bak.<TIMESTAMP>`, keep at most 20, auto-prune oldest
- **Directories**: `<dir>.bak.<TIMESTAMP>/`, keep at most 5, auto-prune oldest
- Skip if target doesn't exist (first run — nothing to back up)

Backup failures are non-fatal (warn and proceed) — a failed backup should not
block deployment. A merge or copy without backup is a bug.

See `@.claude/rules/managed-file-deployment.md` for full deployment type
definitions and `@reference/managed-file-deployment.md` "Backup Policy"
for details.

### Diff logging on overwrite

Before overwriting an existing file, compare old and new content:

- **Identical**: skip the write, log "unchanged"
- **Different**: log unified diff to deploy log, then overwrite
- **New file** (no target): log "added", no diff needed

This applies to both single-file overwrites and directory deployments.
Console shows summary counts; the deploy log captures full diffs.

### Directory deployment (additive pattern)

When a script manages a directory of files (not a single file), use the additive
pattern — deploy managed files, preserve everything else:

1. Declare managed scope in script header (e.g., `# Managed: ~/.claude/rules/*.md
   fanned out from ~/.aitools/rules`)
2. Back up target directory (see "Backup before overwrite")
3. For each source file: compare with target, add new, update changed (with diff
   logging), skip unchanged
4. Preserve unmanaged files (in target but not in source), log each. Exception:
   a rule, skill directory, or hook file the source retires (a `retired` line
   in `.aitools-rules-manifest`, `.aitools-skills-manifest`, or
   `.aitools-hooks-manifest`) is backed up and removed when it is the script's
   own copy (its content matches a harness copy or its backup, or carries the
   fan-out marker); any other file or directory of that name is kept with a
   warning and an ACTION row. For Antigravity retired rules, backups go OUTSIDE
   `~/.gemini/config/rules/` into `~/.aitools/backups/antigravity-rules/`.
   Antigravity skill collision guarding uses read-then-merge on
   `~/.gemini/config/skills.json` `"exclude"` (`"/.agents/skills/<name>"`)
   rather than deleting skills from `~/.agents/skills/`. Outside `cursor-cloud`,
   `setup-user-cursor` step 5 also prunes `~/.cursor/skills/` (no longer a
   fan-out target there): an aitools skill copy whose files all match the
   harness copy or its backups is backed up and removed, a changed one is kept
   with a warning and an ACTION row (`@reference/skills.md` 5.2). Every
   skill-directory prune backs up to `<dir>.bak.<UTC>/<name>/` beside the
   skills directory, verified before the removal, and keeps the newest 5,
   rotated only after the run's first verified copy; a failed backup removes
   nothing and leaves no partial copy or empty backup directory, and a copy
   holding a symlink or junction is kept (`_fanout_backup_remove` /
   `Invoke-FanoutBackupRemove`; `@reference/skills.md` 6.3).
5. Validate each deployed file (non-empty)
6. Log counts: added, updated, unchanged, preserved
7. If source directory is empty or missing: log info, leave target untouched

This is the directory-level equivalent of read-then-merge for config files.

### Interactive managed file deployment

Managed files deployed via `Deploy-ManagedFile` / `deploy_managed_file` use
the interactive diff review pattern when both sides differ. See
`@.claude/rules/interactive-menus.md` and `@reference/managed-file-deployment.md`.

### Post-write validation

Every config-writing script must validate output immediately after writing.
A successful write that produces malformed content is worse than a visible error.

#### JSON configs (bash)

Use `validate_json_config` for standalone scripts that write JSON. The function
checks: non-empty file, valid JSON (via `python3` or `node`), required keys,
double-slash paths. Defined inline in each script (deploy scripts must be
self-contained).

Call site: `validate_json_config "$FILE" key1 key2 key3 || true`

The `|| true` prevents `set -e` from exiting; `log_error` already incremented
`ERRORS`.

For scripts that write JSON via `node -e`, add inline validation inside the
existing Node.js block after `fs.writeFileSync`:

```javascript
const _v = JSON.parse(fs.readFileSync(f, 'utf8'));
const _missing = ['key1','key2'].filter(k => !(k in _v));
if (_missing.length) { console.error('Validation failed: missing ' + _missing.join(', ')); process.exit(1); }
```

#### JSON configs (PowerShell)

Use `ValidateJsonConfig` for PS1 scripts. Checks: non-empty file,
`ConvertFrom-Json` parse, required keys, double-slash regex.

Call site: `ValidateJsonConfig -File $file -RequiredKeys @("key1", "key2")`

#### JSON configs (Python)

Use atomic temp+replace write with post-write validation (see
`_atomic_write_json()` in `@scripts/register-hooks.py`): write UTF-8 LF JSON
to a sibling `.tmp.<pid>` file, `os.replace`, re-read and verify non-empty
JSON object + required keys (`["hooks"]` for Claude Code and Codex — Codex
populates `description` when absent during merge but does not enforce it in
`required_keys` — `["version", "hooks"]` for Cursor, and generated `aitools-*`
keys for Antigravity), restoring the backup on validation failure. The
OpenCode `plugin-ts` package is text, not merged JSON: `_register_plugin_ts()`
validates each generated file before and after the write
(`_validate_plugin_file_content()`: non-empty, `Plugin.define` present and no
`spawnSync` in `index.ts`, `package.json` a JSON object), writes with
`_atomic_write_text()`, and restores the backed-up files on failure.

#### Markdown configs (`CLAUDE.md`, `AGENTS.md`, rules)

Check non-empty file and required structure (e.g., `## Machine-Specific` for
`CLAUDE.md`; pre-deploy and post-write no-YAML-frontmatter validation via
`_agy_has_yaml_frontmatter` / `Test-AgyHasYamlFrontmatter` in
`@scripts/setup-user-antigravity.sh` / `.ps1` and `< 24,000`-byte cap via
`antigravity_rule_check_bytes` / `Test-AntigravityRuleBytes` for
`~/.gemini/config/AGENTS.md`; post-write `---` YAML frontmatter
`trigger: always_on` validation via `_agy_rule_has_always_on` /
`Test-AgyRuleHasAlwaysOn`, `< 24,000`-byte per-file cap, and `60,000`-byte
advisory aggregate warning via `antigravity_rules_check_budget` /
`Test-AntigravityRulesBudget` for `~/.gemini/config/rules/*.md`; `---`
frontmatter check for `~/.cursor/rules/*.mdc`; pre-write and post-write
`1..65,536`-byte UTF-8 check with rollback on violation for
`~/.codex/AGENTS.md` in `@scripts/setup-user-codex.sh` / `.ps1`; post-write
non-empty check with rollback for `~/.config/opencode/AGENTS.md` in
`@scripts/setup-user-opencode.sh` / `.ps1`).

#### TOML configs (`config.toml`)

`toml_config_merge()` in `@scripts/aitools-lib.sh` / `Invoke-TomlConfigMerge`
in `@scripts/aitools-lib.ps1` (backwards-compatible with `grok_config_merge()`
/ `Invoke-GrokConfigMerge`) validates immediately after writing by re-rendering
the written file and requiring status `unchanged`; on failure it rolls back
(restores the previous file or removes a newly created file) and returns
`error-validate`.

### Reference examples

These scripts demonstrate the patterns above. Do not assume they are
violation-free -- always verify copied code against these rules.

- Single config writer: `@scripts/setup-user-config.sh` / `.ps1`
  (`config.json`; bootstrap + derived keys)
- TOML config merge: `@scripts/setup-user-cursor.sh` / `.ps1` step 6 via
  `toml_config_merge()` / `Invoke-TomlConfigMerge` (presence-guarded on
  `${GROK_HOME:-~/.grok}`; merges managed fleet defaults `[compat.cursor]` =
  `false` + `profile.json` `grok.config` into `~/.grok/config.toml`; leaves
  `~/.cursor/cli-config.json` unchanged) and `@scripts/setup-user-codex.sh` /
  `.ps1` step 2 (presence-guarded via `codex_is_installed` /
  `Test-CodexInstalled`; merges `project_doc_max_bytes = 65536`,
  `[features] multi_agent = true`, and `profile.json` `codex.config` into
  `~/.codex/config.toml` while preserving `[hooks.state]`)
- Settings sync (field-level review): `@scripts/setup-user-settings.sh` / `.ps1`
  via `sync_managed_json` / `Sync-ManagedJson` (`settings.json` <->
  `profile.json`)
- Multi-harness hook merge (Python atomic write + validation):
  `@scripts/register-hooks.py`, invoked by `@scripts/setup-user-hooks.sh` /
  `.ps1` (`~/.claude/settings.json`, `~/.gemini/config/hooks.json`,
  `~/.cursor/hooks.json`, Tier-2 opt-in `~/.codex/hooks.json`, and the
  generated OpenCode `plugin-ts` package in
  `~/.config/opencode/plugins/aitools/`)
- OpenCode V2 config merge (presence-guarded, `node` with POSIX `python3`
  fallback): `@scripts/setup-user-opencode.sh` / `.ps1` step 2
  (`~/.config/opencode/opencode.json`: `backup_file` / `Backup-File`, temp
  file + rename, post-write validation with rollback; invalid JSON is an error
  unless `--force` / `-Force`)
- Antigravity Option AGY-Direct (presence-guarded, no-touch `config.json`):
  `@scripts/setup-user-antigravity.sh` / `.ps1` (legacy plugin cleanup,
  `AGENTS.md`, `rules/*.md` with `trigger: always_on`, read-then-merge
  `skills.json` `"exclude"` guard with POSIX `python3` fallback)
- Antigravity MCP merge (3-state read-only `config.json.plugins` guard):
  `antigravity_reconcile_mcp()` in `@scripts/aitools-lib.sh` /
  `Invoke-AntigravityMcpReconcile` in `@scripts/aitools-lib.ps1`, invoked by
  `@scripts/setup-user-mcp.sh` / `.ps1` (`~/.gemini/config/mcp_config.json`)
- Bash `validate_json_config`: `@scripts/aitools-install.sh`
- PS1 `ValidateJsonConfig`: `@scripts/aitools-install.ps1`
- Inline Node.js validation: `@scripts/setup-cursor-ide-mcp.sh`
  (`~/.cursor/mcp.json`)
