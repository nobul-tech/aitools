# Managed context

## Intent

### Purpose

Explain, with ASCII diagrams, how aitools builds and maintains user-scope
context files that agents load as instructions (`~/.claude/CLAUDE.md`, staged
`~/.aitools/instructions/USER.md`, Antigravity `~/.gemini/config/AGENTS.md`
and `~/.gemini/config/rules/*.md`, and Cursor
`~/.cursor/rules/user-preferences.mdc`), from the shared and dotprofile
templates to disk, including every diff an agent or the commander sees on
macOS, Linux, and Windows.

### Scope

User-scope instruction files: sources, single rendering via
`render_user_instructions` / `Get-RenderedUserInstructions`, review,
adopt-back, native Antigravity and Cursor fan-out, and delivery paths. NOT
the rules and skills manifests (`@reference/artifact-manifests.md`). NOT JSON
configuration (`@reference/managed-configuration.md`). NOT project-scope
context (a repo's own `CLAUDE.md`, `.claude/rules/`, `.cursor/rules/`, which
no setup script writes). NOT what the templates say.

### Audience

Agents and maintainers editing `shared/claude-shared.md`, a dotprofile
`claude/CLAUDE.md`, `scripts/deploy-harness.sh/.ps1`,
`scripts/setup-user-claude.sh/.ps1`, `scripts/setup-user-agents.sh/.ps1`,
`scripts/setup-user-cursor.sh/.ps1`, `scripts/setup-user-antigravity.sh/.ps1`,
or `scripts/build-deploy.sh`, and the commander deciding what to do at a
`CLAUDE.md` review menu.

Version 1.0, 2026-11-07, Session Commander f500b663-7. A version, not a
draft (D-DEL5). Describes `main` at `ab3bc22`. Paths: `~` is `$HOME` on
macOS/Linux and `%USERPROFILE%` on Windows; section 9 lists both forms.
v1.1, 2026-11-15: warnings and errors named by the `aitools-lib` helpers of
`@reference/logging.md` section 8 (legend below).
v1.2, 2026-12-10 (mission baf2-8-grok-build-docs): the Cursor ops
reference is now `@reference/tool-ops-grok-build.md` (renamed; Grok Build
is the agent CLI, GB-1). The Cursor statements below describe the Cursor
IDE and the Cursor CLI before the switch; Grok Build does read
`~/.claude/CLAUDE.md` and `~/.cursor/AGENTS.md`
(`plans/grok-build-context-management.md` F-2, F-10).
v1.3, 2026-12-10 (remediation 1d6c-17-fix-pr210): updates Section 1 table
and Section 2 body so `~/.cursor/AGENTS.md` consistently notes it is
loaded by Grok Build (not by Cursor IDE or legacy Cursor CLI).
v1.4, 2026-12-11 (mission 1d6c-32-w4-1-antigravity-plugin-refs): historical
record of the former Antigravity bootstrap plugin delivery (superseded in
v1.6 by Option AGY-Direct under RFIs `e7bd-14`, `e7bd-15`, `e7bd-28`).
v1.5, 2026-12-29: retires the Agent Relay Channel and its `~/.cursor/AGENTS.md`
mirror (`sync-relay-to-cursor-agents.py` and `relay.md` removed per commander
2026-12-29).
v1.6, 2026-12-30 (Batches 1-3b): adopts Option AGY-Direct (RFIs `e7bd-14`,
`e7bd-15`, `e7bd-28`), staged `~/.aitools/instructions/USER.md` rendered once
by `deploy-harness`, native Antigravity `~/.gemini/config/AGENTS.md` +
`rules/*.md` + `skills.json` `"exclude"`, Cursor
`~/.cursor/rules/user-preferences.mdc` (RFI `e7bd-16`), zombie
`~/.cursor/AGENTS.md` relay-section cleanup, universal `~/.agents/skills/`
fan-out (`setup-user-agents`), and P-2 `cursor-cloud` skill gate (RFI
`e7bd-17`).

Legend for the diagrams: `ERROR "<what>"` (or `ERROR "<tool>" "<what>"`) is
one error, recorded with `write_error` (WHAT the failed step, REASON why it
failed); `WARN "<text>"`
is one warning (`write_warn`, or `log_warn`, which names the script);
`WARN + ACTION` is one `write_action` (one warning and one ACTION). `OK`,
`DETAIL` and `ACTION` rows are `write_summary` records.

## 1. What is managed, and for which tool

```text
  CONTEXT FILE (user scope)            LOADED BY               WRITTEN BY                  SOURCE
  -------------------------            ---------               ----------                  ------
  ~/.aitools/instructions/USER.md      (staged input for       deploy-harness              dotprofile claude/CLAUDE.md,
                                        Cursor + Antigravity)  (MANAGED_NO_REVIEW=true)    else shared/claude-shared.md
  ~/.claude/CLAUDE.md                  Claude Code + Grok      setup-user-claude           dotprofile claude/CLAUDE.md,
                                       Build, every session    (deploy_managed_file)       else shared/claude-shared.md
  ~/.claude/rules/*.md                 Claude Code + Grok      setup-user-claude fan-out   ~/.aitools/rules  (see
  ~/.claude/skills/<n>/**              Build                                               artifact-manifests.md)
  ~/.agents/skills/<n>/**              Antigravity, Cursor,    setup-user-agents fan-out   ~/.aitools/skills
                                       Grok Build, Codex,      (presence-guarded; NEVER    (see reference/skills.md)
                                       OpenCode (NOT Claude)   creates rules/ or AGENTS)
  ~/.cursor/rules/*.mdc                Cursor IDE + CLI        setup-user-cursor step 4    ~/.aitools/rules
  ~/.cursor/rules/user-preferences.mdc Cursor IDE + CLI        setup-user-cursor step 4    ~/.aitools/instructions/USER.md
                                       (alwaysApply: true)     (presence-guarded)
  ~/.cursor/skills/<n>/**              Cursor Cloud Agents     setup-user-cursor step 5    ~/.aitools/skills
                                       (cursor-cloud ONLY)     (is_cursor_cloud gate)
  ~/.gemini/config/AGENTS.md           Antigravity (live +     setup-user-antigravity      ~/.aitools/instructions/USER.md
                                       subagents, no FM)       step 2 (presence-guarded)
  ~/.gemini/config/rules/*.md          Antigravity (live +     setup-user-antigravity      ~/.aitools/rules/*.md
                                       subagents, always_on)   step 3 (presence-guarded)   (antigravity_rule_from_md)
  ~/.gemini/config/skills.json         Antigravity exclude     setup-user-antigravity      3-state config.json.plugins
                                       collision guard         step 5 (anchored excludes)  guard (read-only)
  Cursor Settings > Rules              Cursor (account-        a person, by hand           shared/cursor-rules/
  ("User Rules")                       stored, not a file)                                 user-rules.md
```

Cursor IDE never sees `~/.claude/CLAUDE.md` directly: its rules loader reads
`CLAUDE.md` only inside the workspace and ancestors with third-party
extensibility on (`@reference/tool-ops-grok-build.md` "Loading behaviour",
`@reference/cursor-practices.md`). Under RFI `e7bd-16`, `setup-user-cursor`
step 4 deploys staged `~/.aitools/instructions/USER.md` to
`~/.cursor/rules/user-preferences.mdc` (`alwaysApply: true`) alongside the
fanned-out `~/.cursor/rules/*.mdc` (presence-guarded on `~/.cursor`; no adopt
target), so Cursor automatically receives user-level instructions without
manual pasting. Grok Build reads `~/.claude/CLAUDE.md` and `~/.claude/rules/`
natively, and `setup-user-cursor` step 6 merges managed fleet defaults
`[compat.cursor] {rules,agents,skills,hooks,mcps} = false` into
`~/.grok/config.toml` (presence-guarded on `${GROK_HOME:-~/.grok}`) so Grok
Build does not double-load Cursor artifacts.

**Antigravity native delivery (Option AGY-Direct, RFIs `e7bd-14`, `e7bd-15`,
`e7bd-28`).** Antigravity does not auto-load `~/.claude/CLAUDE.md`,
`~/.claude/rules/*.md`, or `<repo>/.claude/rules/*.md`. Under Option
AGY-Direct, `aitools` retired the former local bootstrap plugin
(`plugins/aitools/`) and deploys directly into Antigravity's native global
surfaces via `scripts/setup-user-antigravity.sh` / `.ps1` (presence-guarded
on `~/.gemini/config` -- never creates it when absent):

1. **Legacy plugin cleanup**: backs up any retiring
   `~/.gemini/config/plugins/aitools/` outside `plugins/` to
   `~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/` (verified copy,
   keeps newest 5) and removes it; unrecognized directories or symlinks are
   kept with WARN + ACTION.
2. **User instructions (`~/.gemini/config/AGENTS.md`)**: deployed from
   staged `~/.aitools/instructions/USER.md` (no YAML frontmatter, no adopt
   target, validated `< 24,000 B` by `antigravity_rule_check_bytes` /
   `Test-AntigravityRuleBytes`; summary tool `antigravity agents`).
3. **User rules (`~/.gemini/config/rules/*.md`)**: fanned out from
   `~/.aitools/rules/*.md` via `antigravity_rule_from_md` /
   `ConvertTo-AntigravityRule` (`trigger: always_on` + fan-out marker added
   only on fan-out, no adopt-back, `< 24,000 B` per-file cap, `60,000 B`
   advisory aggregate warning across `AGENTS.md` + deployed rules via
   `antigravity_rules_check_budget` / `Test-AntigravityRulesBudget`, retired
   rule backups kept outside `rules/` at
   `~/.aitools/backups/antigravity-rules/`, unmanaged rules preserved;
   summary tool `antigravity rules`).
4. **Skills collision guard (`~/.gemini/config/skills.json`)**: Antigravity
   natively loads skills from `~/.agents/skills/` (fanned out by
   `setup-user-agents`). Step 5 read-then-merges `~/.gemini/config/skills.json`
   `"exclude"` with anchored `"/.agents/skills/<skill-name>"` entries for
   enabled non-aitools plugin skills that collide with non-retired
   `~/.aitools/skills/` (3-state read-only
   `config.json.plugins` guard with POSIX `python3` fallback when `node` is
   absent; omits `"entries"` by default per RFI `e7bd-15`; preserves user
   keys and custom excludes; summary tool `antigravity skills`).

**Antigravity MCP scope (`~/.gemini/config/mcp_config.json`).**
`setup-user-antigravity` never touches `~/.gemini/config/config.json`,
`~/.gemini/config/mcp_config.json`, or `~/.gemini/config/hooks.json`.
User-scope Antigravity MCP servers (`chrome-devtools-mcp`, `vercel`,
`webflow`) live in `~/.gemini/config/mcp_config.json` and are reconciled
separately by `scripts/setup-user-mcp.sh` / `.ps1`
(`antigravity_reconcile_mcp()` in `@scripts/aitools-lib.sh` /
`Invoke-AntigravityMcpReconcile` in `@scripts/aitools-lib.ps1`) with the
3-state enabled-plugin collision guard (`@reference/managed-configuration.md`).

## 2. Are we doing anything for AGENTS.md?

Yes for Antigravity (`~/.gemini/config/AGENTS.md`); cleanup-only for Cursor
(`~/.cursor/AGENTS.md`); no for Claude Code and `~/.agents/`.

- **Antigravity (`~/.gemini/config/AGENTS.md`):** **Deployed (RFI
  `e7bd-15`).** Empirically (probe `1d6c-11`), Antigravity auto-loads
  `~/.gemini/config/AGENTS.md` without frontmatter into `<user_rules>` on
  live sessions and fresh subagents (`@reference/rules.md` "How the tools
  load rules"). `setup-user-antigravity` step 2 deploys it from staged
  `~/.aitools/instructions/USER.md` (presence-guarded on `~/.gemini/config`,
  `< 24,000 B`). `aitools` intentionally leaves `~/.gemini/GEMINI.md` and
  `~/.gemini/config/GEMINI.md` untouched to avoid colliding with Gemini CLI
  or user-authored files.
- **Cursor IDE and Grok Build (`~/.cursor/AGENTS.md`):** **Cleanup only.**
  The former Agent Relay Channel (`relay.md`) and `sync-relay-to-cursor-agents.py`
  were retired on 2026-12-29. `setup-user-cursor` step 4a (when `~/.cursor`
  exists) inspects `~/.cursor/AGENTS.md` using a line-anchored regex for
  retired relay markers (`## Agent relay channel` or
  `*Canonical source: .aitools/channel/relay.md*`):
  if found, it creates a verified byte-identical backup, strips the relay
  section through EOF, deletes the file if empty, and preserves any non-relay
  user content untouched. User-level instructions reach Cursor via
  `~/.cursor/rules/user-preferences.mdc` (RFI `e7bd-16`), and Grok Build's
  managed fleet defaults set `[compat.cursor].agents = false` in
  `~/.grok/config.toml` (`@reference/tool-ops-grok-build.md` "Context sources
  and switches").
- **Universal `~/.agents/AGENTS.md`:** **Never created.**
  `setup-user-agents` manages `~/.agents/skills/` only and never creates
  `~/.agents/AGENTS.md` or `~/.agents/rules/` (0 of 5 harnesses read them
  globally).
- **Claude Code:** **No.** aitools writes no `AGENTS.md` for Claude Code;
  its user-scope context is `~/.claude/CLAUDE.md` plus `~/.claude/rules/`.
  Whether Claude Code would read an `AGENTS.md` is not recorded in
  `@reference/tool-ops-claude-code.md`.

## 3. The user CLAUDE.md pipeline

`scripts/setup-user-claude.sh` (macOS/Linux) and `setup-user-claude.ps1`
(Windows), step 2 of `deploy_configs` (`aitools`) and first script of
installer Step 24. `scripts/deploy-harness.sh` / `.ps1` (step 1 of
`deploy_configs` and installer Step 23) renders the same template and footer
into staged `~/.aitools/instructions/USER.md` via
`render_user_instructions` / `Get-RenderedUserInstructions`
(`MANAGED_NO_REVIEW=true` / `-NoReview`) so `setup-user-cursor` and
`setup-user-antigravity` fan out identical user instructions without
re-resolving the profile.

```text
  (1) RESOLVE ---------------------------------------------------------------
      resolve_user_repo_path / Resolve-UserRepoPath  (one resolver, SD-7)
         rc 0  dotprofile found ............... USER_REPO_PATH set
         rc 1  no dotprofile .................. shared-only mode (expected)
         rc 3  resolver error ................. ERROR "claude.md" "not deployed:
                                                dotprofile unresolved" (REASON
                                                the resolver's error line),
                                                exit 1
                                                (never falls back to the shared
                                                 template over a personal one)
      resolve_machine_profile / Resolve-MachineProfile
         rc 0  this machine's profile ......... name, company, alias, hostname
         rc 1  no dotprofile .................. tokens stay unresolved (WARN)
         rc 3  no machine match ............... identity-level values only
                                                (resolve_machine_profile
                                                 records its own ERROR, REASON
                                                 the resolver's error line,
                                                 and one ACTION)
                                  |
  (2) PICK THE TEMPLATE ----------v-------------------------------------------
      <dotprofile>/claude/CLAUDE.md exists? --yes--> SOURCE = dotprofile template
                    | no                            ("user repo")
                    v
      shared/claude-shared.md (or the path given --> SOURCE = shared template
      as the first non-flag argument)               ("shared template")
                    | missing
                    v
      ERROR "no template found", exit 1
                                  |
  (3) RENDER ---------------------v-------------------------------------------
      empty template ............................ ERROR "template empty", exit 1
      {{PROFILE_NAME}} {{PROFILE_COMPANY}} {{IDENTITY_GIT_NAME}}
      {{IDENTITY_GIT_EMAIL}} {{USER_REPO_PATH}}  -> values (one pass; literal;
                                                    an empty value leaves the
                                                    token visible)
      + "\n\n## Machine-Specific\n\n- Machine: ...\n- Shell: ..."   (footer, 3.2)
                                  |
                                  v   SOURCE (rendered)
  (4) COMPARE AND WRITE: deploy_managed_file / Deploy-ManagedFile ------------
      ~/.claude/CLAUDE.md absent .............. created
      same as SOURCE (trailing newlines
        normalised) ........................... verified (nothing written)
      differs ................................. review (section 4)
                                  |
  (5) VALIDATE (after created / updated / accept & adopt) --------------------
      non-empty; has "## Machine-Specific"; has a template body heading
      ("## Coaching", "## Code Style" or "## Tool...")  else ERROR
      "validation failed" (REASON the check that failed)
      rows: OK claude.md created | updated | verified | "accepted to profile";
            WARN "skipped (user review)"; ERROR "deploy failed" (REASON the
            write, AI merge or filter error)
```

### 3.1 Tokens, rendered per platform

```text
  TOKEN                   VALUE FROM                    macOS / Linux example        Windows example
  -----                   ----------                    ---------------------        ---------------
  {{PROFILE_NAME}}        machine profile (resolver)    Jose                         Jose
  {{PROFILE_COMPANY}}     machine profile               nobul.tech                   nobul.tech
  {{IDENTITY_GIT_NAME}}   profile.json identity         Jose                         Jose
  {{IDENTITY_GIT_EMAIL}}  profile.json identity         jose@nobul.tech              jose@nobul.tech
  {{USER_REPO_PATH}}      the resolved dotprofile,      ~/repos/aitools-nobul-jose   %USERPROFILE%\repos\
                          home shortened                                             aitools-nobul-jose
```

The template is the same on every platform; only `{{USER_REPO_PATH}}`
renders differently (`~/...` from `$HOME`, `%USERPROFILE%\...` from
`$env:USERPROFILE`, matched case-insensitively). bash substitutes in perl
with values passed through the environment, PowerShell with
`[regex]::Replace` and a literal evaluator, so `&`, `$`, `@` and `/` in a
value are never special.

### 3.2 The footer, per platform

```text
  macOS / Linux (setup-user-claude.sh)          Windows (setup-user-claude.ps1)
  ------------------------------------          -------------------------------
  ## Machine-Specific                           ## Machine-Specific

  - Machine: Darwin arm64 (nobul-mac;           - Machine: Microsoft Windows 11 Pro
    profile nobul-mac)                            (<host>; profile <alias>)
  - Shell: zsh                                  - Shell: PowerShell and Git Bash
                                                  (Claude Code on Windows: a PowerShell
                                                  tool, and a Bash tool that runs
                                                  Git Bash)

  Machine: `uname -s` `uname -m`                Machine: Win32_OperatingSystem Caption
                                                (CIM; "Windows" if that fails)
  host: resolver's hostname (macOS              host: resolver's hostname (COMPUTERNAME,
    `scutil --get LocalHostName`, else            short, lower-case)
    `uname -n`; short, lower-case)
  profile: machine alias, else "unresolved"     profile: the same
  Shell: basename of $SHELL                     Shell: fixed text
```

The footer is part of SOURCE. It is never in a template, and the adopt
filter removes it before anything is written back (4.3).

## 4. Diffs

Three different comparisons exist. Only the first is automatic.

```text
  (A) deploy-time   rendered SOURCE  vs  ~/.claude/CLAUDE.md     every run, by deploy_managed_file
  (B) adopt-back    ~/.claude/CLAUDE.md -> filter -> template    only on [a] or [m]
  (C) template      shared/claude-shared.md vs dotprofile        never automatic (4.5)
                    claude/CLAUDE.md
```

### 4.1 The deploy-time diff (A), as shown at the review menu

```text
  [REVIEW] ~/.claude/CLAUDE.md differs from source.

    red - = only on this machine   green + = only in the repo

  --- this machine  ~/.claude/CLAUDE.md
  +++ repo          ~/repos/aitools-nobul-jose/claude/CLAUDE.md     <- the adopt target;
  @@ -12,3 +12,4 @@                                                   blank when there is
   ...                                                                 none (shared template)
  -a line you edited in ~/.claude/CLAUDE.md
  +the line as the template renders it
```

- **What is compared**: LOCAL (`~/.claude/CLAUDE.md`) against the rendered
  SOURCE (template + token values + footer), both with trailing newlines
  normalised. The diff is LOCAL -> SOURCE: `-` lines exist only on this
  machine, `+` lines only in what the template renders.
- **How**: `git diff --no-index` with pinned options (`-U3`, Myers,
  `--indent-heuristic`, no colour, no external diff, `--text`), its own
  header lines dropped and replaced by the two labelled lines above.
  Identical logic in `Prompt-DiffReview` on Windows.
- **Size**: more than 40 lines -> the first 30 are shown, then
  `... (N more lines -- full diff in deploy log)`. The whole diff is always
  written to `deploy.log` as `[detail] diff CLAUDE.md: <line>` records.
- **Colour**: red/green only on an interactive terminal, off with
  `NO_COLOR` or `TERM=dumb`; the log never gets colour.
- **No git**: `(diff unavailable -- see deploy log)`, the menu still works.
- **Rendered values make diffs**: a token value that changed in
  `profile.json` (a new company, a renamed dotprofile) shows as a diff on
  every machine at its next run; a changed hostname or machine alias shows
  as a footer diff on that machine only.

### 4.2 The menu, and what each choice does, by template source

```text
                         SOURCE = DOTPROFILE TEMPLATE         SOURCE = SHARED TEMPLATE
                         (<dotprofile>/claude/CLAUDE.md)      (shared/claude-shared.md)
  ----------------       ------------------------------       ------------------------
  adopt target           <dotprofile>/claude/CLAUDE.md        no dotprofile: none
                                                              dotprofile without a
                                                              claude/CLAUDE.md:
                                                              <dotprofile>/claude/CLAUDE.md
                                                              (adopting CREATES it)
  menu                   [o] [a] [m] [s] [x]                  none: [o] [s] [x]
                                                              dotprofile: [o] [a] [m] [s] [x]

  [o]verwrite            LOCAL <- SOURCE (backup kept)        LOCAL <- SOURCE (backup kept)
  [a]ccept & adopt       LOCAL kept; LOCAL -> filter ->       (when offered) as left: the
                         dotprofile template; committed       dotprofile gets a template
                         and pushed (dotprofile_commit_push)  built from your LOCAL
  [m]erge & adopt        AI merge of SOURCE and LOCAL ->      (when offered) as left
                         LOCAL and -> filter -> template;
                         committed and pushed
  [s]kip                 nothing written; WARN;               the same
                         asked again next run
  [x]abort               nothing written; setup-user-claude   the same
                         exits 2 (the run continues with
                         the next script: interactive-menus.md)

  shared/claude-shared.md is NEVER an adopt target: a change to the shared
  template goes through a PR to aitools.
```

After `[a]` or `[m]` the dotprofile template, the rendered SOURCE and LOCAL
agree, so the next run verifies the file and asks nothing.

### 4.3 The adopt filter (B), step by step

`claude_md_adopt_filter` (bash) / `$claudeMdAdoptFilter` (PowerShell), passed
to `deploy_managed_file` as its adopt filter:

```text
  ~/.claude/CLAUDE.md (LOCAL, or the AI merge)
     |
     |  1. cut at the first line starting "## Machine-Specific"; drop trailing
     |     blank lines                              (the footer never reaches
     |                                               a template)
     |  2. reverse-tokenise this machine's values, LONGEST FIRST, in one pass:
     |       "~/repos/aitools-nobul-jose"   -> {{USER_REPO_PATH}}
     |       "jose@nobul.tech"              -> {{IDENTITY_GIT_EMAIL}}
     |       "nobul.tech"                   -> {{PROFILE_COMPANY}}
     |       "Jose"                         -> {{PROFILE_NAME}}
     |     longest first: "nobul.tech" inside "jose@nobul.tech" never breaks the
     |     e-mail's token; equal values keep the first token in the order
     |     USER_REPO_PATH, PROFILE_NAME, PROFILE_COMPANY, IDENTITY_GIT_NAME,
     |     IDENTITY_GIT_EMAIL, so "Jose" becomes {{PROFILE_NAME}}, not
     |     {{IDENTITY_GIT_NAME}} (P-Q13); empty values are never substituted
     v
  <dotprofile>/claude/CLAUDE.md   (backed up first; restored if any write
                                   or the filter fails; an empty filter
                                   result is a failure)
     |
     v
  dotprofile_commit_push: git add + commit of that one file (pathspec, other
  dotprofile changes untouched), push without prompting
     committed-pushed  OK
     unchanged         nothing to commit
     commit-failed     WARN + ACTION "commit and push ..."
     push-failed       WARN + ACTION "git pull --rebase, then git push ..."
```

On Windows the same filter turns `%USERPROFILE%\repos\aitools-nobul-jose`
back into `{{USER_REPO_PATH}}`, so a template adopted on Windows and one
adopted on macOS hold the same token.

**Known limit**: any other text that happens to equal a token value is
tokenised too (a sentence that names the company becomes
`{{PROFILE_COMPANY}}`). That is harmless on the next render but shows in
the template's git diff; review the commit.

### 4.4 Non-interactive runs, `--force`, dry run

```text
  no terminal (MDM, CI, piped)  -> overwrite, WARN "local edits overwritten
                                   (non-interactive run, backup kept): ...";
                                   no adopt, no AI merge
  EOF at the prompt             -> WARN, overwrite
  aitools --force / -Force,     -> overwrite, logged at info "... (--force)":
  AITOOLS_FORCE=1                  a step the user asked for, not a warning
                                   (@reference/logging.md 8.3)
  aitools --dry-run             -> no diff shown and nothing written: the log
                                   gives the template source, line counts and
                                   "Content unchanged" / "Content differs --
                                   would overwrite" / "would create"; row OK
                                   "verified" / "dry-run: would update" /
                                   "dry-run: would create"
```

A local edit to `~/.claude/CLAUDE.md` therefore survives only an
interactive `[s]kip` or an adopt. Every unattended run puts the template
back (the previous file is kept as `CLAUDE.md.bak.<timestamp>`, at most 20).

### 4.5 Template vs template (C): shared and dotprofile drift

```text
  aitools repo                                     dotprofile repo
  shared/claude-shared.md  <---- kept in sync ---->  claude/CLAUDE.md
  (fallback, MDM source when                        (primary; wins whenever it
   no dotprofile; fleet default)                     exists on the machine)

  automatic diff ............. none
  guard ...................... check-pre-commit step 12 "Template sync": WARN
                               "update user repo template" whenever
                               shared/claude-shared.md is staged
  rule ....................... .claude/rules/deploy-paths.md "Template sync";
                               a Managed CLI Tools row added to one must be
                               added to the other (/tool-adopt step 5,
                               .claude/rules/tool-lifecycle.md)
```

The two are expected to differ in personal content (the dotprofile carries
the commander's identity, coaching items, standing orders); what must stay
aligned is the shared structure and the managed-tool rows. To see the
drift, compare them yourself:

```text
  macOS / Linux (bash, from the aitools clone)
    git diff --no-index -- shared/claude-shared.md ~/repos/aitools-<user>/claude/CLAUDE.md

  Windows (PowerShell, from the aitools clone)
    git diff --no-index -- shared/claude-shared.md "$env:USERPROFILE\repos\aitools-<user>\claude\CLAUDE.md"
```

Both templates hold tokens, not values, so this diff shows content
differences only, never machine values.

## 5. Delivery paths

```text
                 DEV (aitools / aitools install)   MDM (<dotprofile>/deploy/)         PACKAGE (build-package)
  template       live dotprofile claude/CLAUDE.md, live dotprofile template when    neutral fleet template, or
                 else shared/claude-shared.md      the endpoint has the dotprofile;   n/a (no dotprofile);
                                                   else the copy EMBEDDED at build    never another user's
                                                   time (dotprofile template, else
                                                   the shared one)
  profile        live profile.json (resolver)      live profile.json, else the        live dotprofile only
                                                   embedded profile.json snapshot
  adopt          yes, to the dotprofile            yes when the endpoint has a        no (read-only payload,
                                                   live dotprofile                    non-interactive)
  review menu    interactive terminal only         normally non-interactive ->        non-interactive ->
                                                   overwrite                          overwrite
  Staged USER.md deploy-harness renders            deploy/deploy-harness.* packs    dev scripts from pinned
                 ~/.aitools/instructions/USER.md    shared/claude-shared.md in       payload; non-interactive
                 (MANAGED_NO_REVIEW=true)           deploy-harness.payload;          overwrite, no adopt
                                                    live dotprofile wins
  Antigravity    setup-user-antigravity reads       pure-extract setup-user-         dev scripts from pinned
  direct         ~/.aitools/instructions/USER.md    antigravity.* reads staged       payload; non-interactive
                 and ~/.aitools/rules/;             ~/.aitools/; presence-guarded;   overwrite, no adopt
                 presence-guarded; no adopt         no adopt
  Cursor prefs   setup-user-cursor step 4 reads     pure-extract setup-user-         dev scripts from pinned
                 ~/.aitools/instructions/USER.md    cursor.* reads staged            payload; non-interactive
                 -> user-preferences.mdc            ~/.aitools/; presence-guarded    overwrite, no adopt
```

No machine's values are interpolated at build time: `deploy/` carries
templates with tokens, and each endpoint renders its own
(`.claude/rules/deploy-paths.md` "Scripts with deploy templates").

## 6. Failure handling

```text
  dotprofile resolver error (rc 3)   ERROR, exit 1, CLAUDE.md untouched
  no template / unreadable / empty   ERROR, exit 1, untouched
  interpolation failed               ERROR, exit 1, untouched
  write, AI merge or filter fails    the library restores every snapshot it took
                                     (LOCAL and the adopt target); one ERROR
                                     "deploy failed", REASON the write, AI
                                     merge or filter error; nothing
                                     half-written
  post-write validation fails        ERROR "validation failed", REASON the
                                     check that failed (the file stays, the
                                     next run reviews it again)
  a dangling symlink at the path     failed: never written through
  a live symlink at the path         read and written through (dotfile managers)
```

## 7. Editing the right file

```text
  you want to change...                       edit                                  then
  ---------------------                       ----                                  ----
  your user CLAUDE.md on every machine        <dotprofile>/claude/CLAUDE.md         commit + push the dotprofile;
                                              (keep {{TOKENS}} for per-machine      each machine picks it up at its
                                               values)                              next `aitools`
  the fleet default (no-dotprofile users)     shared/claude-shared.md               PR to aitools; mirror shared
                                                                                    structure into the dotprofile
                                                                                    template (4.5)
  one machine only                            not supported: the next unattended    keep it in the template under
                                              run overwrites ~/.claude/CLAUDE.md    a heading that names the machine
  something you already typed into            run `aitools` interactively and       the adopt filter writes the
  ~/.claude/CLAUDE.md                         choose [a] at the CLAUDE.md review    dotprofile template and pushes it
  Cursor's user-level instructions            <dotprofile>/claude/CLAUDE.md         deploy-harness stages USER.md;
                                              (else shared/claude-shared.md);       setup-user-cursor emits
                                              or shared/cursor-rules/user-rules.md  ~/.cursor/rules/user-preferences.mdc
  Antigravity user instructions or            <dotprofile>/claude/CLAUDE.md         deploy-harness stages USER.md and
  always-on rules                             (for AGENTS.md) or shared/rules/*.md  rules/; setup-user-antigravity fans
                                              (for ~/.gemini/config/rules/*.md)     out (<24,000 B/file, 60 KB advisory)
```

## 8. Rule of thumb for agents

- Never edit `~/.claude/CLAUDE.md` (or `%USERPROFILE%\.claude\CLAUDE.md`),
  `~/.aitools/instructions/USER.md`, `~/.cursor/rules/user-preferences.mdc`,
  `~/.gemini/config/AGENTS.md`, or `~/.gemini/config/rules/*.md` directly to
  change behaviour: they are deployed copies and the next unattended run
  overwrites them. Never edit `~/.gemini/config/config.json` (read-only
  inspection only).
- Never run `setup-user-claude`, `setup-user-agents`, `setup-user-cursor`,
  `setup-user-antigravity`, any other `setup-user-*`, or `deploy-harness`
  against the real `HOME` from an agent; propagation is the commander's
  `aitools` run (`.claude/rules/tool-lifecycle.md`, `/tool-adopt` step 5
  rebuild/propagate).
- When the commander reports "my CLAUDE.md change disappeared", check
  `deploy.log` for `local edits overwritten (non-interactive run, backup
  kept): ~/.claude/CLAUDE.md` / `Diff in ~/.claude/CLAUDE.md -- overwriting
  (--force)` and the `CLAUDE.md.bak.<timestamp>`
  beside it.

## 9. Paths

```text
  WHAT                          macOS / Linux                         Windows
  ----                          -------------                         -------
  user CLAUDE.md                ~/.claude/CLAUDE.md                   %USERPROFILE%\.claude\CLAUDE.md
  its backups                   ~/.claude/CLAUDE.md.bak.<TS>          %USERPROFILE%\.claude\CLAUDE.md.bak.<TS>
  staged user instructions      ~/.aitools/instructions/USER.md       %USERPROFILE%\.aitools\instructions\USER.md
  dotprofile template           ~/repos/aitools-<user>/claude/        %USERPROFILE%\repos\aitools-<user>\
                                CLAUDE.md                             claude\CLAUDE.md
  shared template               ~/repos/aitools/shared/               %USERPROFILE%\repos\aitools\shared\
                                claude-shared.md                      claude-shared.md
  profile.json                  ~/repos/aitools-<user>/profile.json   %USERPROFILE%\repos\aitools-<user>\profile.json
  config.json (userRepoPath)    ~/.aitools/config.json                %USERPROFILE%\.aitools\config.json
  deploy log (diff records)     ~/.aitools/logs/deploy.log            %USERPROFILE%\.aitools\logs\deploy.log
  Claude writer                 scripts/setup-user-claude.sh          scripts/setup-user-claude.ps1
                                (bash; Linux = same as macOS)         (pwsh 7; run by `aitools` from Git Bash)
  universal skills hub          ~/.agents/skills/                     %USERPROFILE%\.agents\skills\
                                (written by setup-user-agents.sh)     (written by setup-user-agents.ps1)
  Cursor user preferences       ~/.cursor/rules/user-preferences.mdc  %USERPROFILE%\.cursor\rules\user-preferences.mdc
  Antigravity AGENTS.md         ~/.gemini/config/AGENTS.md            %USERPROFILE%\.gemini\config\AGENTS.md (# UNVERIFIED)
  Antigravity rules             ~/.gemini/config/rules/*.md           %USERPROFILE%\.gemini\config\rules\*.md (# UNVERIFIED)
  Antigravity skills.json       ~/.gemini/config/skills.json          %USERPROFILE%\.gemini\config\skills.json (# UNVERIFIED)
  Antigravity retired backups   ~/.aitools/backups/antigravity-*      %USERPROFILE%\.aitools\backups\antigravity-*
  Antigravity writer            scripts/setup-user-antigravity.sh     scripts/setup-user-antigravity.ps1
  Antigravity MCP config        ~/.gemini/config/mcp_config.json      %USERPROFILE%\.gemini\config\mcp_config.json
                                (written by setup-user-mcp.sh)        (# UNVERIFIED; written by setup-user-mcp.ps1)
```

`~/repos` is the default repos path (`reposPath` in config.json); the
dotprofile is found by the resolver, not by this path
(`@reference/user-repo.md` "Resolution"). Claude Code on Windows runs hooks
and Bash in Git Bash, but setup-user-claude.ps1 itself runs in PowerShell 7.

## 10. Cross-references

- Rules and skills reaching `~/.claude`, `~/.agents`, `~/.cursor`, and
  `~/.gemini/config`: `@reference/artifact-manifests.md`
- JSON and TOML configuration (settings.json, config.json, MCP, Grok Build):
  `@reference/managed-configuration.md`
- Review menu state machine and outcomes: `@reference/managed-file-deployment.md`;
  `.claude/rules/interactive-menus.md`; `.claude/rules/agentic-standards.md`
  "Managed-file review choices and merge" (AI merge)
- Dotprofile, profile.json, resolution, machine profiles: `@reference/user-repo.md`
- Delivery paths and template sync: `.claude/rules/deploy-paths.md`
- Cursor loading and Grok Build config: `@reference/tool-ops-grok-build.md`,
  `@reference/cursor-practices.md`
- Antigravity Option AGY-Direct loading and fan-out:
  `@reference/tool-ops-antigravity.md`, `@reference/rules.md`, `@reference/skills.md`
- Code: `scripts/deploy-harness.sh` / `.ps1` (stages `instructions/USER.md`
  via `render_user_instructions` / `Get-RenderedUserInstructions`),
  `scripts/setup-user-claude.sh` / `.ps1` (template, render, footer, adopt
  filter), `scripts/setup-user-agents.sh` / `.ps1` (universal
  `~/.agents/skills/` fan-out), `scripts/setup-user-cursor.sh` / `.ps1`
  (`user-preferences.mdc`, zombie `AGENTS.md` cleanup, `cursor-cloud` skill
  gate, `toml_config_merge`), `scripts/setup-user-antigravity.sh` / `.ps1`
  (legacy plugin cleanup, `AGENTS.md`, `rules/*.md`, `skills.json` exclude
  guard), `scripts/setup-user-mcp.sh` / `.ps1` (Claude Code + Antigravity
  `mcp_config.json`), `scripts/aitools-lib.sh` / `.ps1`
  (`deploy_managed_file`, `prompt_diff_review`, `_review_diff`,
  `dotprofile_commit_push`, `antigravity_rule_from_md`,
  `antigravity_reconcile_mcp`, `agents_skills_applicable`)
