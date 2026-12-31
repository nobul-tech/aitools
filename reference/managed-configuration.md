# Managed configuration

## Intent

### Purpose

Show, with ASCII diagrams, the user-scope configuration files aitools writes
for Claude Code, Cursor / Grok Build and Antigravity, `~/.aitools/config.json`
and the shell profile blocks (JSON configs, TOML config, MCP registrations,
the Antigravity `skills.json` exclude guard, hook configs), plus the
Antigravity paths explicitly left untouched: for each file, its writer, its
source of truth, which fields it owns and preserves, how a difference is
detected, shown and resolved, and where it lives on macOS, Linux and Windows.

### Scope

Configuration only. Excludes context files such as the user `CLAUDE.md`,
`AGENTS.md`, and the fanned-out always-on rules
(`@reference/managed-context.md`); rules, skills, hooks, reference and
registry files (`@reference/artifact-manifests.md`); the `profile.json`
schema and machine-profile resolution (`@reference/user-repo.md`); and tool
installation (`/tool-registry` skill). The Codex CLI and OpenCode
configuration files are not covered yet (see the v1.5 note below).

### Audience

Agents and maintainers changing a `setup-user-*` / `setup-cursor-*` script,
`scripts/register-hooks.py`, the settings sync or Antigravity helpers in
`scripts/aitools-lib.sh` / `.ps1`, or `profile.json`, and anyone asking why
a setting changed, came back, or was adopted into the dotprofile.

Version 1.0, 2026-11-07, Session Commander f500b663-7. A version, not a
draft (D-DEL5). Describes `main` at `ab3bc22`. Paths: `~` is `$HOME` on
macOS/Linux and `%USERPROFILE%` on Windows; section 8 lists both forms.
v1.1, 2026-11-15: warnings and errors named by the `aitools-lib` helpers of
`@reference/logging.md` section 8 (legend below).
v1.2, 2026-12-10 (mission 22c4-8-schema): `setup-user-cursor` step 6
read-then-merges `profile.json` `grok.config` into `~/.grok/config.toml`.
Step 3 does not write `~/.cursor/cli-config.json`; the user's file is
left unchanged (GB-19).
v1.3, 2026-12-10 (mission baf2-8-grok-build-docs; merged and remediated by
1d6c-17-fix-pr210): the Cursor ops reference is now
`@reference/tool-ops-grok-build.md` (renamed; Grok Build is the agent CLI,
GB-1), and Section 6.3 notes that Grok Build ignores
`~/.cursor/cli-config.json` in favor of `$GROK_HOME/config.toml` (F-12,
GB-19).
v1.4, 2026-12-11 (mission `1d6c-37-w4-2a-deploy-config-refs`): updated for
post-PR-#227 multi-harness reality — unified Python hook registration
(`setup-user-hooks` -> `~/.aitools/bin/register-hooks.py` reading
`hooks-manifest.json` v2.0, `Q-HAK-2`, `Q-HAK-4`, `.deployed-harnesses.json`
/ `dedup.py`), Antigravity plugin (`~/.gemini/config/plugins/aitools/plugin.json`),
Antigravity MCP (`~/.gemini/config/mcp_config.json` with 3-state read-only
`config.json.plugins` guard), single global `~/.gemini/config/hooks.json`
(RFI `1d6c-19`), no-touch `~/.gemini/config/config.json` & plugin-root
`hooks.json`, Cursor `~/.cursor/hooks.json`, pure-extract MDM scripts, and
`setup-cursor-ide-mcp` `agent mcp disable` accuracy fix.
v1.5, 2026-12-31 (mission `Me238-003-batch-b-docs`): updated for Option
AGY-Direct (RFIs `e7bd-14`, `e7bd-15`, `e7bd-28`), which supersedes the
Antigravity plugin delivery described in v1.4. The `plugin.json` row of
section 1, section 6.4 and the Antigravity rows of sections 7 and 8 now
describe the `~/.gemini/config/skills.json` `"exclude"` guard and the
retirement of `~/.gemini/config/plugins/aitools/`. Section 2 lists the
current run order (adds `setup-user-opencode`, `setup-user-agents` and
`setup-user-codex`; `~/.aitools/instructions/` replaces
`~/.aitools/antigravity/`; the retired relay sync step is gone). The Intent
block uses the heading shape and every code fence names a language. Not
covered yet: the configuration files of the Codex CLI and OpenCode
(`~/.codex/config.toml`, `~/.codex/hooks.json`,
`~/.config/opencode/opencode.json` and the OpenCode hook plugin); until this
file gains them, see `.claude/rules/managed-file-deployment.md`,
`@reference/tool-ops-codex.md` and `@reference/tool-ops-opencode.md`.
v1.6, 2026-12-31 (mission `Me238-002-md013-alias`): section 5 names
installer Step 12, not Step 5, as the step that runs the config writer, as
both installers log it.
v1.7, 2026-12-31 (mission `Med21-001-refs-order-harvest`): section 2 lists
the run order of PR #298 (`setup-user-codex` right after
`setup-user-opencode`, before `setup-user-agents`; both lists renumbered);
section 4.2 adds OpenCode, the fourth Tier-1 harness `register-hooks.py`
detects (`_TIER1_AUTO_ORDER`), and its `opencode hooks` summary row.

Legend for the diagrams: `ERROR` is one error, recorded with `write_error`
(WHAT the failed step, REASON why it failed); `WARN` is one warning
(`write_warn`, or `log_warn`, which names the script). `OK`, `DETAIL` and
`ACTION` rows are `write_summary` records.

## 1. At a glance

```text
  FILE (user scope)                  WRITER                      SOURCE OF TRUTH              STRATEGY
  -----------------                  ------                      ---------------              --------
  ~/.aitools/config.json             setup-user-config           installer flags +            merge owned keys,
                                     (the only writer)           profile.json (derived)       preserve the rest
  ~/.claude/settings.json            setup-user-settings         profile.json                 per-leaf sync with
    every key except "hooks"         (sync_managed_json)         claude.settings              review; auto-adopt
  ~/.claude/settings.json            setup-user-hooks ->         ~/.aitools/hooks/            read-then-merge,
    "hooks" key                      register-hooks.py           hooks-manifest.json (v2.0)   silent (aitools only)
  ~/.gemini/config/hooks.json        setup-user-hooks ->         ~/.aitools/hooks/            read-then-merge
    (single global target,           register-hooks.py           hooks-manifest.json (v2.0)   aitools-* groups;
     RFI 1d6c-19)                                                                             presence-guarded
  ~/.cursor/hooks.json               setup-user-hooks ->         ~/.aitools/hooks/            read-then-merge
                                     register-hooks.py           hooks-manifest.json (v2.0)   version + hooks.*;
                                                                                              presence-guarded
  ~/.aitools/hooks/                  register-hooks.py           registered harnesses         atomic overwrite
    .deployed-harnesses.json         (sole owner)                                             (read by dedup.py)
  ~/.claude.json                     setup-user-mcp, through     hardcoded + profile.json     compare, then
    user-scope MCP servers           `claude mcp add/remove`     mcp.chromeDevtoolsArgs       remove + add
  ~/.gemini/config/mcp_config.json   setup-user-mcp              hardcoded + profile.json     read-then-merge,
                                     (antigravity_reconcile_mcp) mcp.chromeDevtoolsArgs       3-state plugin guard
  ~/.gemini/config/skills.json       setup-user-antigravity      enabled plugin skills that   read-then-merge the
    "exclude" (collision guard)      (step 5)                    collide with a skill in      managed excludes;
                                                                 ~/.aitools/skills            presence-guarded
  ~/.gemini/config/config.json       NOT WRITTEN (read-only)     Antigravity-owned            inspected read-only
                                                                                              by 3-state guard
  ~/.gemini/config/plugins/          NOT WRITTEN (retired:       n/a                          a legacy copy is backed
    aitools/                         setup-user-antigravity                                   up outside plugins/ and
                                     step 1 removes it)                                       removed; hooks live only
                                                                                              in global hooks.json
  ~/.grok/config.toml                setup-user-cursor step 6    profile.json grok.config     read-then-merge
    or $GROK_HOME/config.toml                                    (mirror of config.toml)      every leaf; rest kept
  ~/.cursor/cli-config.json          NOT WRITTEN (step 3         the user's existing file     left unchanged
                                     retired, GB-19)
  ~/.cursor/mcp.json                 setup-cursor-ide-mcp        hardcoded in the script      merge owned servers,
                                                                                              preserve the rest
  login profile PATH block           setup-user-shell            the script                   marked block,
    ~/.bash_profile | $PROFILE       (installer only)                                         replaced in place
  shell rc aliases line              aitools-install             shared/shell/aliases.sh|ps1  marker line,
    ~/.bashrc ~/.zshrc | $PROFILE    (installer only)                                         added once
```

Three kinds of source of truth:

```text
  dotprofile profile.json  ----> config.json (derived keys), settings.json (all but hooks),
  (aitools-<user>, git)          config.toml (grok.config), optional mcp.chromeDevtoolsArgs;
                                 cli-config.json not written
  aitools repo (git)       ----> hooks (hooks-manifest.json v2.0 -> settings.json,
                                 ~/.gemini/config/hooks.json, ~/.cursor/hooks.json),
                                 shell aliases
  the setup script / lib   ----> MCP servers (Claude Code, Antigravity, Cursor), PATH block,
                                 Antigravity skills.json "exclude" guard (computed from the
                                 enabled plugins and ~/.aitools/skills)
```

## 2. Where each runs

```text
  aitools install  (scripts/aitools-install.sh | .ps1)
     Step 12  setup-user-config ............ config.json (bootstrap: reposPath, repoPath,
                                             googleDrives; plus the derived keys)
     Step 14  setup-user-shell ............. PATH block in the login profile
     ...      aliases source line .......... ~/.bashrc, ~/.zshrc  |  $PROFILE
     Step 16  setup-antigravity ............ Antigravity install/status (beside Step 15)
     Step 23  deploy-harness --skip-config . populates ~/.aitools/{reference,registries,
                                             hooks,rules,skills,instructions,bin}
     Step 24  DEPLOY_SCRIPTS (in this order):
              1  setup-user-claude ......... CLAUDE.md + claude rules/skills fan-out
              2  setup-user-opencode ....... ~/.config/opencode/ (not covered in this file)
              3  setup-user-codex .......... ~/.codex/ (not covered in this file); runs
                                             before setup-user-agents
              4  setup-user-agents ......... ~/.agents/skills/ fan-out
              5  setup-user-cursor ......... ~/.grok/config.toml + cursor rules/skills
              6  setup-user-antigravity .... ~/.gemini/config/skills.json "exclude" guard
                                             (+ AGENTS.md and rules/*.md: context files)
              7  setup-user-mcp ............ ~/.claude.json + ~/.gemini/config/mcp_config.json
              8  setup-cursor-ide-mcp ...... ~/.cursor/mcp.json
              9  setup-user-skills ......... fallback / reverse discovery
              10 setup-user-settings ....... ~/.claude/settings.json (all but "hooks")
              11 setup-user-hooks .......... settings.json, ~/.gemini/config/hooks.json,
                                             ~/.cursor/hooks.json, OpenCode plugin
                                             (via register-hooks.py)

  aitools  (daily sync: deploy_configs in scripts/aitools | Deploy-Configs in aitools.ps1)
     1  deploy-harness ..................... calls setup-user-config (config.json) +
                                             stages ~/.aitools/** (MUST run first)
     2  setup-user-claude
     3  setup-user-opencode ................ ~/.config/opencode/ (not covered in this file)
     4  setup-user-codex ................... ~/.codex/ (not covered in this file); runs
                                             before setup-user-agents
     5  setup-user-agents .................. ~/.agents/skills/ fan-out
     6  setup-user-cursor .................. ~/.grok/config.toml + cursor rules/skills
     7  setup-user-antigravity ............. ~/.gemini/config/skills.json "exclude" guard
     8  setup-user-mcp ..................... ~/.claude.json + ~/.gemini/config/mcp_config.json
     9  setup-cursor-ide-mcp ............... ~/.cursor/mcp.json
     10 setup-user-skills .................. fallback / reverse discovery
     11 setup-user-settings ................ ~/.claude/settings.json, all but "hooks"
     12 setup-user-hooks ................... ~/.claude/settings.json "hooks",
                                             ~/.gemini/config/hooks.json, ~/.cursor/hooks.json,
                                             OpenCode plugin
```

`deploy-harness` MUST run before `setup-user-hooks` (`Q-HAK-4`): if
`~/.aitools/hooks/`, `~/.aitools/hooks/hooks-manifest.json`, or
`~/.aitools/bin/register-hooks.py` is absent, `setup-user-hooks` records an
`ERROR` and exits `1` without touching any harness config file. `--dry-run`
and `--force` (`-DryRun`, `-Force`; `AITOOLS_DRY_RUN=1`, `AITOOLS_FORCE=1`)
reach every script. MDM runs the generated `<dotprofile>/deploy/` copies
(section 7).

## 3. Shared write discipline

Every JSON writer follows `.claude/rules/config-file-safety.md`:

```text
  read existing file
     |-- missing ............. start from {}
     |-- invalid JSON ........ "corrupt": ERROR, file untouched,
     |                         unless --force (then rewritten, WARN)
     v
  merge ONLY the owned keys (everything else preserved, key order kept)
     |
     v
  clobber check: a top-level key present before and missing after?
     |-- yes ................. ERROR "merge would lose fields", untouched,
     |                         unless --force (WARN)
     v
  compare (key order ignored) with what is on disk
     |-- equal ............... "verified" / "unchanged": nothing written
     v
  backup_file (<file>.bak.<TS>, at most 20 kept) -> write -> validate
     (parse + required keys; a failure is ERROR, and setup-user-config
      writes to a temp file first, so a failed merge leaves the old file)
     |
     v
  changes logged: "CHANGED: <key>: old -> new" lines and DETAIL rows
  (deploy.log), counts on the console
```

`--dry-run` plans and logs; nothing is written.

## 4. ~/.claude/settings.json: two owners, split by key

```text
                      ~/.claude/settings.json
   +----------------------------------------------------------------+
   |  "hooks": {...}            |  every other key                  |
   |  owner: setup-user-hooks   |  owner: setup-user-settings       |
   |  source: hooks manifest    |  source: profile.json             |
   |  silent merge (no menu)    |          "claude": {"settings":{}}|
   +----------------------------------------------------------------+
```

### 4.1 Everything except hooks: the profile mirror (setup-user-settings)

`sync_managed_json` / `Sync-ManagedJson`. `profile.json` `claude.settings` is
a mirror of `settings.json`; the two are compared leaf by leaf.

```text
  0. legacy migration: old top-level preference keys in profile.json move
     under claude.settings (logged "Migrated legacy prefs ...")
  1. deprecated permission rules removed from settings.json first, so they are
     never adopted: MCP(vercel), MCP(webflow), Agent(claude-code-guide)
  2. for every managed LEAF (any key path; permissions.allow / ask / deny one
     leaf PER RULE STRING):

     in settings.json only ................. AUTO-ADOPT into profile.json, no prompt
     equal ................................. nothing
     differ, or in profile.json only ....... per-leaf review:

        <field>: "current" -> "proposed"  (source: profile.json)
          [o]verwrite : profile.json value -> settings.json
          [a]dopt     : keep settings.json value -> write to profile.json
          [s]kip      : leave this setting unchanged
          [x]abort    : stop the script (exit 2; the run continues
                        with the next script)

        no terminal, EOF or --force -> overwrite
  3. backup both files, write the ones that changed, validate
```

- The review is per leaf: one prompt per differing setting and per
  permission rule, never one prompt for the whole file. There is no
  `[m]erge` for JSON.
- **Adopted values are not committed.** Auto-adopts and `[a]dopt` write
  `profile.json` in the dotprofile working tree; nothing commits or pushes
  it (unlike a managed-file adopt into the dotprofile, which
  `dotprofile_commit_push` commits and pushes). Commit the dotprofile, or
  the other machines never see the change; the session-start check warns
  `uncommitted changes in <dotprofile>`.
- No dotprofile, or no `profile.json`: nothing synced, WARN
  `not synced: no dotprofile` / `profile.json missing`.

### 4.2 hooks (`setup-user-hooks` -> `~/.aitools/bin/register-hooks.py`)

`setup-user-hooks.sh/.ps1` is a unified `aitools-lib` wrapper (`Q-HAK-2`,
zero Node.js dependency) over `~/.aitools/bin/register-hooks.py`.

```text
  deploy-harness (Stage 1) -> ~/.aitools/hooks/ (tree + hooks-manifest.json v2.0)
                           -> ~/.aitools/bin/register-hooks.py
        |
        v
  setup-user-hooks (Stage 2)
     1. Q-HAK-4 fail-fast: ~/.aitools/hooks/, hooks-manifest.json, or
        register-hooks.py missing -> ERROR "claude hooks", exit 1 (nothing touched)
     2. resolve & validate absolute, non-shim Python 3.10+ executable
        (rejects WindowsApps, System32, Sysnative on raw path and realpath)
     3. invoke register-hooks.py --hooks-root ~/.aitools/hooks --python <py>
        --harnesses auto|<csv> --summary-file <tmp> [--dry-run] [--force]
           |
           +-- auto-detect Tier-1 harnesses (_TIER1_AUTO_ORDER; 4 of the adapters
           |   in ait_hooks/adapters/; codex, grok-tui, gemini-cli only when named):
           |     claude-code  -> ~/.claude/settings.json (always)
           |     antigravity  -> ~/.gemini/config/hooks.json (ONLY if ~/.gemini/config
           |                     exists; never creates it; single global target, RFI 1d6c-19)
           |     cursor       -> ~/.cursor/hooks.json (ONLY if ~/.cursor exists)
           |     opencode     -> ~/.config/opencode/plugins/aitools/{index.ts,package.json}
           |                     (ONLY if ~/.config/opencode exists; generated plugin-ts
           |                     package, not a JSON merge; never edits opencode.json;
           |                     see @reference/deploy-harness-fanout.md section 5)
           |
           +-- per JSON target: read-then-merge (replaces only aitools-managed entries;
           |     preserves user hooks & all non-hook keys) -> equal: "verified"
           |     (no backup, no write); corrupt JSON refused without --force ->
           |     backup (<file>.bak.<UTC>, max 20) -> atomic temp+replace ->
           |     post-write JSON + required-key validation (restores backup on failure)
           |
           +-- write ~/.aitools/hooks/.deployed-harnesses.json (read by dedup.py to
           |     suppress Claude-compat duplicate runs under Cursor/Grok env)
           |
           +-- when claude-code targeted: back up + remove manifest retired[] (5)
                 and migrated_legacy[] (21) files from ~/.claude/hooks/
     4. emit per-harness summary rows: "claude hooks", "antigravity hooks", "cursor hooks",
        "opencode hooks" ("codex hooks" when codex is named)
     5. reverse discovery (non-dry-run, userRepoPath set): unmanaged ~/.claude/hooks/*.sh
        -> interactive [a]dopt to dotprofile / [s]kip (non-interactive skips)
```

No review menu: harness-managed hook entries reconcile silently. Detail:
`@reference/artifact-manifests.md` section 5.

Every registered hook command embeds the resolved Python 3.10+ binary and
`~/.aitools/hooks/dispatch.py`, formatted per harness and platform by the
harness adapters in `shared/hooks/ait_hooks/adapters/`:

```text
  Claude Code (~/.claude/settings.json; forward slashes on all OSes — Git Bash on Windows):
    macOS   /opt/homebrew/bin/python3 "/Users/<you>/.aitools/hooks/dispatch.py" --harness claude-code --event PreToolUse --group shell
    Linux   /usr/bin/python3 "/home/<you>/.aitools/hooks/dispatch.py" --harness claude-code --event PreToolUse --group shell
    Windows C:/Python312/python.exe "C:/Users/<you>/.aitools/hooks/dispatch.py" --harness claude-code --event PreToolUse --group shell

  Antigravity (~/.gemini/config/hooks.json; top-level aitools-* groups; cmd /c on Windows):
    macOS   /opt/homebrew/bin/python3 "/Users/<you>/.aitools/hooks/dispatch.py" --harness antigravity --event PreToolUse --group shell
    Linux   /usr/bin/python3 "/home/<you>/.aitools/hooks/dispatch.py" --harness antigravity --event PreToolUse --group shell
    Windows call "C:\Program Files\Python312\python.exe" "C:\Users\<you>\.aitools\hooks\dispatch.py" --harness antigravity --event PreToolUse --group shell
            (without spaces in python path: C:\Python312\python.exe "C:\Users\<you>\..." ; Windows path # UNVERIFIED)

  Cursor (~/.cursor/hooks.json; version: 1; PowerShell & operator on Windows):
    macOS   /opt/homebrew/bin/python3 "/Users/<you>/.aitools/hooks/dispatch.py" --harness cursor --event preToolUse --group shell
    Linux   /usr/bin/python3 "/home/<you>/.aitools/hooks/dispatch.py" --harness cursor --event preToolUse --group shell
    Windows & "C:/Python312/python.exe" "C:/Users/<you>/.aitools/hooks/dispatch.py" --harness cursor --event preToolUse --group shell
```

## 5. ~/.aitools/config.json (setup-user-config)

The machine's own facts, derived; never hand-edited
(`@reference/user-repo.md` "Config Schema").

```text
  INPUTS                                      OWNED KEYS
  ------                                      ----------
  flags from the caller                       version, meta
    --repos-path, --repo-path ............... reposPath, repoPath  (kept when not passed)
    --drives-json ........................... googleDrives (non-empty array; else kept or [])
    --machine-id | --no-machine
  aitools-profile.sh | .ps1 (resolver,
  from the dotprofile's profile.json) ....... githubUser, userRepoPath, machineId,
                                              machineAlias (kept when derivation fails)
  every other key ........................... preserved in place

  write path: merge into a temp file -> validate -> backup_file -> mv
  never prompts; exit 0 / 1; --dry-run merges in a system temp dir only
```

Called by `aitools install` Step 12, `aitools user init`, and
`deploy-harness` section 1 on every `aitools` run (skipped with
`--skip-config` when the installer already ran it). The MDM copy skips it
with OK `config.json` `n/a (no bootstrap)` when `reposPath` / `repoPath` are
absent.

## 6. MCP servers, Grok Build, and Antigravity

### 6.1 Claude Code and Antigravity MCP (`setup-user-mcp`)

`setup-user-mcp.sh/.ps1` detects Claude Code (`claude` CLI on PATH) and
Antigravity (`~/.gemini/config` exists OR `agy` CLI on PATH) independently
and reconciles all three managed servers (`chrome-devtools` /
`chrome-devtools-mcp`, `vercel`, `webflow`) for each installed harness.

**Part 1 — Claude Code (`~/.claude.json`):** aitools never edits
`~/.claude.json`; it drives the `claude` CLI, which owns the file.

```text
  claude mcp list   (CLAUDECODE unset, so it works inside a session)
     -> "name=details" per server, ANSI stripped
     |
     for chrome-devtools, vercel, webflow:
        details == expected .......... nothing (row OK "claude mcp" "verified")
        missing / different / list
        unavailable / --force ........ claude mcp remove <name> --scope user
                                       claude mcp add ... --scope user
                                       (row OK "configured"; a failed add: ERROR)

  expected (optional profile.json mcp.chromeDevtoolsArgs appended to chrome-devtools):
    chrome-devtools   local:            npx chrome-devtools-mcp@latest --isolated
                      claude-code-web:  npx -y chrome-devtools-mcp@latest --isolated
                                        --headless --chromeArg=--no-sandbox   (Linux only, D-CHR2)
                      Windows:          cmd /c npx chrome-devtools-mcp@latest -- --isolated
    vercel            --transport http  https://mcp.vercel.com
    webflow           --transport http  https://mcp.webflow.com/mcp
```

Permission rules for these servers are not written here: they are
`settings.json` leaves, owned by the profile mirror (4.1).

**Part 2 — Antigravity (`~/.gemini/config/mcp_config.json`):** delegates to
`antigravity_reconcile_mcp()` in `@scripts/aitools-lib.sh` /
`Invoke-AntigravityMcpReconcile` in `@scripts/aitools-lib.ps1`.

```text
  1. 3-state plugin guard (antigravity_enabled_plugin_info; READS ~/.gemini/config/config.json
     read-only -- NEVER modifies config.json):
       plugins.<dir>.enabled === false  -> disabled
       plugins.<dir>.enabled === true   -> enabled
       omitted                          -> enabled unless plugin.json has disabled === true
     For each enabled plugin, collects mcpServers keys from <plugin>/mcp_config.json.
     Any managed server owned by an enabled plugin is SKIPPED
     (DETAIL "antigravity mcp" "<server>: owned by plugin <plugin>").
  2. read ~/.gemini/config/mcp_config.json -> merge non-colliding managed servers:
       chrome-devtools-mcp  stdio: npx -y chrome-devtools-mcp@latest --isolated
                            (+ profile.json mcp.chromeDevtoolsArgs + user extra flags;
                             Windows: cmd /c npx ...; claude-code-web adds D-CHR2 args).
                            Migrates & deletes legacy mcpServers.chrome-devtools key.
       vercel               {"serverUrl": "https://mcp.vercel.com", "disabled": true} on create;
                            preserves user disabled toggle & extra fields on existing entry
       webflow              {"serverUrl": "https://mcp.webflow.com/mcp", "disabled": true} on create;
                            preserves user disabled toggle & extra fields on existing entry
     (all unmanaged servers, extra flags, and other top-level keys preserved)
  3. section 3 discipline: backup_file, clobber check, corrupt-JSON refusal without --force,
     post-write JSON validation (non-empty object with mcpServers object)
     rows: OK "antigravity mcp" created | updated | verified | n/a (not installed)
```

### 6.2 Cursor IDE MCP: ~/.cursor/mcp.json (setup-cursor-ide-mcp)

```text
  read ~/.cursor/mcp.json -> merge mcpServers.chrome-devtools, .vercel, .webflow
  (other servers and top-level keys preserved) -> section 3 discipline
     CHANGED: <server>: old -> new  (logged)       rows: OK "cursor ide mcp"
                                                   "updated" | "verified"
  then, best-effort:  agent mcp disable vercel ; agent mcp disable webflow
     (project-scoped disable; Cursor's CLI has no `remove` verb; `aitools --addmcp`
      re-enables a server per project via `agent mcp enable`; a failure is a WARN;
      no `agent` CLI -> manual steps logged)
  changed -> ACTION "Restart Cursor IDE to apply MCP changes"
```

### 6.3 Grok Build: ~/.grok/config.toml (setup-user-cursor step 6)

Step 3 does not write `~/.cursor/cli-config.json`. An existing file is
left unchanged (GB-19).

```text
  profile.json grok.config  (dotprofile via the resolver; a mirror of config.toml)
     no grok.config -> not merged (OK "n/a (no grok.config)")
     no dotprofile  -> not merged (OK "n/a (no dotprofile)")
     resolver error -> not merged (the resolver's error is already recorded;
                       this step writes no summary row)
        |
        v
  target:     ~/.grok/config.toml, or $GROK_HOME/config.toml when GROK_HOME
              is set and non-empty
              (Windows, GROK_HOME unset: %USERPROFILE%\.grok\config.toml)
  managed:    every leaf of grok.config
  preserved:  every other byte (other keys, tables, comments, spacing)
  rows:       OK "grok config" created | updated | verified
              | "dry-run: would create" | "dry-run: would update"
```

Grok Build (the agent CLI since 2026-12-10) ignores
`~/.cursor/cli-config.json` and reads `$GROK_HOME/config.toml` instead
(`@reference/tool-ops-grok-build.md` "Settings file", F-12; step 3 stopped
writing `cli-config.json` under GB-19 in PR `#211`). `build-deploy.sh`
pure-extracts `setup-user-cursor` verbatim with the profile resolver embedded
(the old `cursor.cli` build-time substitution was retired in PR `#211`).

### 6.4 Antigravity `skills.json` guard and no-touch configs (`setup-user-antigravity`)

Option AGY-Direct (RFIs `e7bd-14`, `e7bd-15`, `e7bd-28`) retired the
Antigravity bootstrap plugin. The one configuration file
`setup-user-antigravity` writes is `~/.gemini/config/skills.json`; its
`AGENTS.md` and `rules/*.md` are context files
(`@reference/managed-context.md`).

```text
  presence guard: antigravity_config_dir() (~/.gemini/config; Windows # UNVERIFIED)
     absent -> OK "antigravity" "n/a (not installed)", exit 0
               (NEVER creates ~/.gemini/config on non-Antigravity machines)
     exists ->
       Step 1  retire a legacy ~/.gemini/config/plugins/aitools/ (the former bootstrap
               plugin), recognised by plugin.json "name": "aitools" or by
               rules/aitools-bootstrap.md:
                 verified backup OUTSIDE plugins/ to
                 ~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/ (newest 5 kept),
                 then removed; row DETAIL "antigravity" "removed legacy plugins/aitools"
                 an unrecognised directory, a symlink or a file of that name is kept
                 (one WARN and one ACTION)
       Step 2  ~/.gemini/config/AGENTS.md    context file: rows "antigravity agents"
       Step 3  ~/.gemini/config/rules/*.md   context files: rows "antigravity rules"
       Step 4  read-only informational version-lag notice if enabled
               chrome-devtools-plugin is behind scripts/vendored-skills.json
       Step 5  ~/.gemini/config/skills.json "exclude" collision guard
               collisions: skills of ENABLED non-aitools plugins (3-state plugin guard,
                           antigravity_enabled_plugin_info; config.json read-only)
                           whose name is a non-retired skill in ~/.aitools/skills
               managed:    one anchored "/.agents/skills/<name>" item per collision in
                           "exclude"; a managed item that no longer collides is removed
               preserved:  user-authored exclude items, "entries", "inherits" and every
                           other key ("entries" is never written, RFI e7bd-15)

               no collision, no file ....... nothing written:
                                             OK "antigravity skills" "verified (no collisions)"
               equal ....................... OK "verified (<n> excluded)"
                                             | "verified (no collisions)"
               differ ...................... backup_file -> temp file + rename -> validate
                                             (a JSON object whose "exclude" is an array of
                                             strings; a failure restores the old file or
                                             removes a new one, ERROR)
                                             OK "created (<n> excluded)" | "updated (<n> excluded)"
                                             DETAIL "/.agents/skills/<name>: excluded (plugin <p>)"
               invalid JSON ................ ERROR, file untouched; --force rewrites it
                                             (backup kept, WARN)
               --dry-run ................... OK "dry run (no files written)"
               .sh runtime ................. node, else python3; neither: ERROR
                                             (the .ps1 uses ConvertFrom-Json)
```

**No-touch invariants**:

- `~/.gemini/config/config.json` is **NEVER modified** (read-only inspection
  only, for the 3-state plugin guard of section 6.1 and step 5).
- `~/.gemini/config/plugins/aitools/` is **retired**: never created, and a
  recognisable legacy copy is backed up outside `plugins/` and removed
  (step 1). No plugin-root `hooks.json` exists: all Antigravity hooks register
  in the single global `~/.gemini/config/hooks.json` (RFI `1d6c-19`).
- `~/.gemini/config/mcp_config.json` is **not touched** by
  `setup-user-antigravity` or `setup-user-hooks` (owned by `setup-user-mcp`,
  section 6.1).
- `~/.agents/skills/` is **not changed** by the guard: a colliding skill is
  hidden from Antigravity through `"exclude"`, never deleted
  (`setup-user-agents` owns that directory).

## 7. Delivery paths

```text
                        DEV                          MDM (<dotprofile>/deploy/)            PACKAGE
  settings.json         live profile.json            live profile.json (resolver at        live dotprofile, else
  (profile mirror)                                   run time); none -> not synced         n/a (no dotprofile)
  hooks (all harnesses) ~/.aitools/hooks/ +          pure-extract setup-user-hooks.*;      same dev-path scripts
                        ~/.aitools/bin/              reads ~/.aitools/hooks/ unpacked by   from payload
                        register-hooks.py            deploy/deploy-harness.* (Q-HAK-4
                                                     fail-fast; zero embedded hooks)
  Antigravity           ~/.aitools/skills + enabled  pure-extract setup-user-antigravity.* same code
  skills.json guard     plugins, read at run time    same code (nothing embedded)
  config.json           writer in scripts/           writer copied into deploy/; skipped   writer in the payload;
                                                     without the bootstrap keys            repoPath = the payload
  config.toml           live profile.json            live profile.json grok.config;        live dotprofile grok.config;
  (step 6)              grok.config                  no dotprofile -> not merged           else not merged
  cli-config.json       not written                  not written                           not written
  MCP (Claude, Agy,     scripts / aitools-lib        pure-extract / copy as-is,            same code
       Cursor)                                       same code
  shell blocks          installer                    setup-user-shell copied as is;        installer
                                                     aliases not wired (no shared/)
```

No machine's values are interpolated at build time
(`.claude/rules/deploy-paths.md`).

## 8. Paths

```text
  WHAT                        macOS                                       Linux                                       Windows
  ----                        -----                                       -----                                       -------
  aitools config              ~/.aitools/config.json                      ~/.aitools/config.json                      %USERPROFILE%\.aitools\config.json
  hooks runtime & manifest    ~/.aitools/hooks/hooks-manifest.json        ~/.aitools/hooks/hooks-manifest.json        %USERPROFILE%\.aitools\hooks\hooks-manifest.json
  deployed harnesses marker   ~/.aitools/hooks/.deployed-harnesses.json   ~/.aitools/hooks/.deployed-harnesses.json   %USERPROFILE%\.aitools\hooks\.deployed-harnesses.json
  hook registration engine    ~/.aitools/bin/register-hooks.py            ~/.aitools/bin/register-hooks.py            %USERPROFILE%\.aitools\bin\register-hooks.py
  Claude settings             ~/.claude/settings.json                     ~/.claude/settings.json                     %USERPROFILE%\.claude\settings.json
  Claude MCP (CLI-owned)      ~/.claude.json                              ~/.claude.json                              %USERPROFILE%\.claude.json
  Antigravity skills guard    ~/.gemini/config/skills.json                ~/.gemini/config/skills.json                %USERPROFILE%\.gemini\config\skills.json (# UNVERIFIED)
  retired plugin backup       ~/.aitools/backups/                         ~/.aitools/backups/                         %USERPROFILE%\.aitools\backups\
                              antigravity-plugin-aitools.bak.<UTC>/       antigravity-plugin-aitools.bak.<UTC>/       antigravity-plugin-aitools.bak.<UTC>\
  Antigravity MCP             ~/.gemini/config/mcp_config.json            ~/.gemini/config/mcp_config.json            %USERPROFILE%\.gemini\config\mcp_config.json (# UNVERIFIED)
  Antigravity hooks (global)  ~/.gemini/config/hooks.json                 ~/.gemini/config/hooks.json                 %USERPROFILE%\.gemini\config\hooks.json (# UNVERIFIED)
  Antigravity config (RO)     ~/.gemini/config/config.json (never edited) ~/.gemini/config/config.json (never edited) %USERPROFILE%\.gemini\config\config.json (# UNVERIFIED)
  Cursor hooks                ~/.cursor/hooks.json                        ~/.cursor/hooks.json                        %USERPROFILE%\.cursor\hooks.json
  Cursor CLI config           ~/.cursor/cli-config.json                   ~/.cursor/cli-config.json                   %USERPROFILE%\.cursor\cli-config.json
    (retired, not written)
  Grok Build config           ~/.grok/config.toml                         ~/.grok/config.toml                         %USERPROFILE%\.grok\config.toml
  Cursor IDE MCP              ~/.cursor/mcp.json                          ~/.cursor/mcp.json                          %USERPROFILE%\.cursor\mcp.json
  PATH block                  ~/.bash_profile                             ~/.bash_profile                             $PROFILE (PowerShell 7 profile)
  aliases line                ~/.bashrc, ~/.zshrc                         ~/.bashrc, ~/.zshrc                         $PROFILE
  aliases source              shared/shell/aliases.sh                     shared/shell/aliases.sh                     shared\shell\aliases.ps1
  profile.json                ~/repos/aitools-<user>/                     ~/repos/aitools-<user>/                     %USERPROFILE%\repos\aitools-<user>\
                              profile.json                                profile.json                                profile.json
  backups                     <file>.bak.<TS> beside it                   <file>.bak.<TS> beside it                   <file>.bak.<TS> beside it
  log                         ~/.aitools/logs/deploy.log                  ~/.aitools/logs/deploy.log                  %USERPROFILE%\.aitools\logs\deploy.log
  writers                     scripts/<name>.sh (bash)                    scripts/<name>.sh (bash)                    scripts/<name>.ps1 (pwsh 7)
```

- **Linux = macOS** for every script: one `.sh` per tool (D-ENV0). The
  only branches are by capability (Homebrew present for the PATH block)
  and by environment (`claude-code-web`, Linux only, for the chrome-devtools
  arguments in 6.1 and 6.2).
- **Windows**: the `.ps1` twins write the same files under `%USERPROFILE%`.
  Hook command paths inside JSON values match each harness's Windows shell:
  forward slashes for Claude Code (Git Bash) and Cursor (PowerShell `&`),
  backslashes (with `call` when the Python path contains spaces) for
  Antigravity (`cmd /c`, section 4.2). Windows `%USERPROFILE%\.gemini\config`
  paths remain `# UNVERIFIED` pending a Windows 11 Antigravity trial.
- **PATH block precedence** (macOS/Linux): `~/.local/bin`, then Homebrew
  (`brew shellenv`), then any earlier installer prepends, then the system.
  Windows: `$HOME\.local\bin` prepended in `$PROFILE`.

## 9. Cross-references

- Write safety, read-then-merge, backups: `.claude/rules/config-file-safety.md`
- Settings review menu and per-leaf rules: `.claude/rules/interactive-menus.md`
  "JSON field-level review"
- Platform-specific config values: `.claude/rules/managed-file-deployment.md`
  "Platform-specific config values"
- profile.json, config.json schema, resolution: `@reference/user-repo.md`
- Hooks manifest, `.aitools-hooks-manifest`, and registration: `@reference/artifact-manifests.md`
- User CLAUDE.md, Antigravity `AGENTS.md` and always-on rules:
  `@reference/managed-context.md`
- Tool operations: `@reference/tool-ops-claude-code.md`,
  `@reference/tool-ops-antigravity.md`, `@reference/tool-ops-grok-build.md`
- Code: `scripts/setup-user-config`, `setup-user-settings`, `setup-user-hooks`,
  `setup-user-mcp`, `setup-user-antigravity`, `setup-cursor-ide-mcp`,
  `setup-user-cursor`, `setup-user-shell` (`.sh` / `.ps1`);
  `scripts/register-hooks.py`; `sync_managed_json`,
  `antigravity_enabled_plugin_info`, `antigravity_reconcile_mcp` in
  `scripts/aitools-lib.sh` (`Sync-ManagedJson`,
  `Get-AntigravityEnabledPluginInfo`, `Invoke-AntigravityMcpReconcile` in `.ps1`)
