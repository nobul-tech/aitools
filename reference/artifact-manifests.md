# Artifact manifests

## Intent

### Purpose

Show, in ASCII diagrams, how each harness artifact kind reaches a machine: how
the three generated state manifests (rules, skills, hooks) are created,
reconciled with the previous run and acted upon, how the committed v2.0 hooks
spec manifest drives multi-harness registration, and how the three artifact
outputs that have no manifest (reference files, registries, and staged
`instructions/USER.md`) are deployed and read, so an agent can predict what a
run of `aitools` adds, keeps and removes.

### Scope

Deployment life cycle and the consumers' decisions only. NOT the managed-file
review menu or its outcomes (`@reference/managed-file-deployment.md`). NOT
conflict rules and file-level assumptions in full (`@reference/harness.md`
"Deployed harness"). NOT which rules and skills are written for which scope
(`@reference/rules.md`, `@reference/skills.md`). NOT a hook's behaviour or its
rollout (`.claude/rules/hook-rollout.md`). NOT registry contents or how to
change them (each registry's skill; `/frameworks` lists them).

### Audience

Agents and maintainers changing `deploy-harness`, a fan-out consumer
(`setup-user-claude`, `setup-user-agents`, `setup-user-cursor`,
`setup-user-antigravity`, `setup-user-skills`), `setup-user-hooks`,
`scripts/register-hooks.py`, a registry skill's "Where the files live" section,
or `build-deploy.sh`, and anyone asking why a rule, skill, hook, user
instruction file, reference file, or registry copy appeared in, stayed in, or
vanished from `~/.aitools`, `~/.claude`, `~/.agents`, `~/.cursor`, or
`~/.gemini/config`.

v1.4, 2026-12-30: updates for Option AGY-Direct (RFIs `e7bd-14`, `e7bd-15`,
`e7bd-16`, `e7bd-17`, `e7bd-28`) -- retires the Antigravity bootstrap plugin
and `~/.aitools/antigravity/` (backed up to `~/.aitools/antigravity.bak.<UTC>/`
and removed), adds staged `~/.aitools/instructions/USER.md`, adds
`setup-user-agents` (`~/.agents/skills/`), updates the 10-script orchestrator
order, updates `setup-user-antigravity` to native `AGENTS.md`, `rules/*.md`
(`trigger: always_on`), and `skills.json` `"exclude"`, and gates
`~/.cursor/skills/` to `cursor-cloud`.
v1.3, 2026-12-11 (mission `1d6c-37-w4-2a-deploy-config-refs`): updated for
post-PR-#227 multi-harness deployment -- `deploy-harness` `tree` hooks staging
from `shared/hooks/` only + `.aitools-hooks-manifest`, v2.0
`hooks-manifest.json` + `scripts/register-hooks.py` (`Q-HAK-2`, `Q-HAK-4`,
`.deployed-harnesses.json`, single global `~/.gemini/config/hooks.json` per RFI
`1d6c-19`), pure-extract MDM `setup-user-hooks`, and removal of stale
protected-file / review-menu text for `reference/` and `registries/`
(`MANAGED_NO_REVIEW=true`).
v1.2, 2026-11-15: warnings and errors named by the `aitools-lib` helpers of
`@reference/logging.md` section 8 (legend below).
Version 1.1, 2026-11-07, Session Commander f500b663-7. A version, not a draft
(D-DEL5). Describes `main` at `ab3bc22` (PR #141: rules and skills from
`shared/` only, R-8 / S-7). v1.1: reference and registry artifacts added
(sections 1, 2, 6, 7, 8); commander order 2026-11-07.

Legend for the diagrams: `ERROR` is one error, recorded with `write_error`
(WHAT the failed step, REASON why it failed); `WARN` is one warning
(`write_warn`, or `log_warn`, which names the script); `WARN + ACTION` is one
`write_action` (one warning and one ACTION). `OK`, `DETAIL` and `ACTION`
rows are `write_summary` records.

## 1. The manifests at a glance

There are **three generated state manifests** under `~/.aitools/` (written by
`deploy-harness` every run) and **one committed spec manifest**
(`hooks-manifest.json` v2.0, deployed into `~/.aitools/hooks/`):

```text
                 RULES STATE               SKILLS STATE              HOOKS STATE               HOOKS SPEC (v2.0)
                 -----------               ------------              -----------               -----------------
 file            ~/.aitools/rules/         ~/.aitools/skills/        ~/.aitools/hooks/         <aitools>/shared/hooks/
                 .aitools-rules-manifest   .aitools-skills-manifest  .aitools-hooks-manifest   hooks-manifest.json
                                                                                               (staged -> ~/.aitools/hooks/)
 written by      deploy-harness            deploy-harness            deploy-harness            a person (git commit)
                 (generated, every run)    (generated, every run)    (generated, every run)    (hand-authored)
 format          text, LF, v1 header,      text, LF, v1 header,      text, LF, v1 header,      JSON (schemaVersion 2.0):
                 "<name><TAB><source>"     "<name><TAB><source>"     "<rel-path><TAB><source>" harnesses, capabilities,
                                                                                               hooks[], retired[],
                                                                                               migrated_legacy[]
 records         which rules exist and     which skills exist and    which hook files exist    which hooks exist, how each
                 where each came from;     where each came from;     in ~/.aitools/hooks/;     maps to each harness, and
                 which are retired         which are retired         which are retired         which legacy files to clean
 retirement      automatic (a "retired"    automatic (a "retired"    automatic in ~/.aitools/  manifest-driven: retired[]
                 line)                     line)                     hooks/ (a "retired" line) + migrated_legacy[] (zero
                                                                                               hardcoded STALE_HOOKS)
 read by         setup-user-claude,        fanout_harness_skills     deploy-harness (next run) dispatch.py, register-hooks.py,
                 setup-user-cursor,        (claude, agents,          reconciliation            setup-user-hooks, build-deploy,
                 setup-user-antigravity    cursor-cloud),                                      check-hook-parity.py
                                           setup-user-skills,
                                           setup-user-antigravity
```

The three `.aitools-*-manifest` files are **state**: generated from what the
sources hold plus what the previous run recorded. `hooks-manifest.json` is
**spec**: a committed list, never written by a script. (`register-hooks.py`
also writes a companion state marker, `~/.aitools/hooks/.deployed-harnesses.json`,
read by `shared/hooks/ait_hooks/dedup.py`.)

Three more artifact outputs go through `deploy-harness` **with no manifest at
all**:

```text
                 REFERENCE                     REGISTRIES                          USER INSTRUCTIONS
                 ---------                     ----------                          -----------------
 source          <aitools>/reference/**        <aitools>/registries/**             <dotprofile>/claude/CLAUDE.md
                 (Markdown, the detail         (the five governed JSON registries: (else <aitools>/shared/
                  behind the rules)             /tool-registry, /tool-ops,          claude-shared.md), rendered
                                                /incident, /glossary, /frameworks)  once via render_user_instructions
 deployed to     ~/.aitools/reference/**       ~/.aitools/registries/**            ~/.aitools/instructions/USER.md
                 (tree, MANAGED_NO_REVIEW)     (tree, MANAGED_NO_REVIEW)           (single file, MANAGED_NO_REVIEW)
 manifest        none                          none (each registry describes       none
                                                itself in its own "meta" section)
 retirement      none: a file removed from     none: same as reference             none (overwritten on each run;
                 the repo stays "Preserved"                                         legacy ~/.aitools/antigravity/
                                                                                    backed up to .bak.<UTC>/ & removed)
 read by         agents and skills, when       the registry skills, when there     setup-user-antigravity (->
                 there is no aitools clone     is no aitools clone on the machine  ~/.gemini/config/AGENTS.md) &
                 on the machine (section 6)    (section 6); never edited there     setup-user-cursor (->
                                                                                    ~/.cursor/rules/user-preferences.mdc)
```

## 2. Where they sit in an `aitools` run

```text
 aitools  (deploy_configs, in this order; scripts/aitools, scripts/aitools.ps1)
   |
   |  1. deploy-harness ............ COPIES reference/ & registries/ (MANAGED_NO_REVIEW,
   |                                  no manifest), bin/ (5 Python CLIs incl.
   |                                  ait-harvest.py, register-hooks.py)
   |                                 RENDERS instructions/USER.md (MANAGED_NO_REVIEW)
   |                                 STAGES hooks/ (tree from shared/hooks/ only),
   |                                  rules/, skills/
   |                                 WRITES all 3 state manifests: rules, skills, hooks
   |                                 CLEANS legacy ~/.aitools/antigravity/ ->
   |                                  ~/.aitools/antigravity.bak.<UTC>/
   |  2. setup-user-claude ......... ~/.claude/CLAUDE.md
   |                                 READS rules manifest   -> ~/.claude/rules
   |                                 READS skills manifest  -> ~/.claude/skills
   |  3. setup-user-agents ......... presence-guarded (agents_skills_applicable)
   |                                 READS skills manifest  -> ~/.agents/skills/ ONLY
   |                                  (never creates ~/.agents/rules/ or AGENTS.md)
   |  4. setup-user-cursor ......... cleans zombie ~/.cursor/AGENTS.md relay section
   |                                 READS rules manifest   -> ~/.cursor/rules/*.mdc
   |                                  + instructions/USER.md -> user-preferences.mdc
   |                                 READS skills manifest  -> ~/.cursor/skills
   |                                  ONLY in cursor-cloud (local: uses ~/.agents/skills)
   |                                 ~/.grok/config.toml (step 6, presence-guarded:
   |                                  [compat.cursor] = false + profile grok.config)
   |  5. setup-user-antigravity .... presence-guarded on ~/.gemini/config (never creates it)
   |                                 CLEANS legacy plugins/aitools/ (backup OUTSIDE plugins/
   |                                  to ~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/)
   |                                 READS instructions/USER.md -> ~/.gemini/config/AGENTS.md
   |                                 READS rules manifest   -> ~/.gemini/config/rules/*.md
   |                                  (trigger: always_on; retired backups OUTSIDE rules/
   |                                   in ~/.aitools/backups/antigravity-rules/)
   |                                 READS skills manifest + enabled plugins ->
   |                                  ~/.gemini/config/skills.json "exclude"
   |                                  ("/.agents/skills/<name>"; omits "entries")
   |  6. setup-user-mcp ............ ~/.claude.json + ~/.gemini/config/mcp_config.json
   |                                  (3-state read-only config.json.plugins guard)
   |  7. setup-cursor-ide-mcp ...... ~/.cursor/mcp.json
   |  8. setup-user-skills ......... READS skills manifest  (reverse discovery only;
   |                                  deploys nothing while ~/.aitools/skills exists)
   |  9. setup-user-settings ....... ~/.claude/settings.json (non-hook keys)
   | 10. setup-user-hooks .......... Q-HAK-4 fail-fast on ~/.aitools/hooks/,
   |                                  hooks-manifest.json, ~/.aitools/bin/register-hooks.py
   |                                 INVOKES register-hooks.py ->
   |                                  ~/.claude/settings.json "hooks",
   |                                  ~/.gemini/config/hooks.json (RFI 1d6c-19),
   |                                  ~/.cursor/hooks.json, .deployed-harnesses.json,
   |                                  legacy ~/.claude/hooks/ cleanup + reverse discovery
   v
```

`deploy-harness` must run first: the consumers act on what it just wrote.
Run out of order:

- the rules fan-outs (`setup-user-claude`, `setup-user-cursor`,
  `setup-user-antigravity`) report `n/a (no harness rules)`,
- `setup-user-agents` reports `n/a (no harness skills)`, while
  `setup-user-claude` and `setup-user-cursor` (`cursor-cloud`) leave their skill
  rows to `setup-user-skills` (the fallback),
- `setup-user-antigravity` reports `n/a (no staged instructions)` for
  `AGENTS.md` without `~/.aitools/instructions/USER.md` (and `setup-user-cursor`
  skips `user-preferences.mdc`), and
- `setup-user-hooks` fails fast (`Q-HAK-4`) with `ERROR` and exit `1` without
  touching any harness config.

MDM runs the generated `deploy/` copies in the same order
(`.claude/rules/deploy-paths.md` "MDM run order").

## 3. Rules, skills, and hooks state manifests: creation (`deploy-harness`)

One planner and one writer serve all three kinds (`rules`, `skills`, `hooks`):
`harness_manifest_plan` and `write_harness_manifest` in
`scripts/deploy-harness.sh` (`Get-HarnessManifestPlan` /
`Write-HarnessManifest` in the `.ps1`).

### 3.1 From sources to winners

```text
  SOURCES (git-tracked files only)             PLAN (section 4)
  --------------------------------             ----------------
  <aitools>/shared/rules/*.md    --add_source--+
  <aitools>/shared/skills/<n>/** --add_source--+-> unit = file name (rules, flat-md)
  <aitools>/shared/hooks/**      --add_source--+   unit = directory name (skills, units)
                                               |   unit = rel POSIX path (hooks, tree)
  (shared/ only; .claude/hooks/ removed)       |   *.bak.*, hidden segments, nested-in-flat:
                                               |   skipped
                                               |   same unit twice (case-insensitive):
                                               |   first source wins, one ERROR each
                                               v
                                       SEEN = winners   LISTED = sources that
                                       (kind, name,     were actually read this
                                        source label)   run (dir found, git work
                                                        tree, ls-files ok)
                                               |
                      each winner is deployed  |  deploy_managed_file per file
                      into ~/.aitools/<kind>/  |  (section 5)
                                               v
                                       manifest planning (3.2)
```

Since R-8 / S-7 (2026-11-06) and PR `#227`, the sole sources are `shared/rules`,
`shared/skills`, and `shared/hooks`. Source labels map to manifest sources:
`shared/rules` -> `shared`, `shared/skills` -> `shared`, and `shared/hooks` ->
`shared/hooks`.

### 3.2 Reconciling with the previous manifest

```text
  NEW MANIFEST starts as:  every winner  ->  "<name><TAB><source>"
                           (rules/skills: shared; hooks: shared/hooks)

  PREVIOUS MANIFEST (~/.aitools/<kind>/.aitools-<kind>-manifest)
     |
     +-- absent (first run) ...................... nothing retired
     |
     +-- first line != "# aitools <kind> manifest v1"
     |       ...................................... WARN, nothing retired,
     |                                              manifest rewritten
     |
     +-- for each line "<name><TAB><source>":
            |
            +-- invalid (bad name/path, *.bak.*, bad separator, unknown source)
            |       ............................... WARN "line ignored", dropped
            |
            +-- a winner has this name (case-insensitive)
            |       ............................... the winner's line stands
            |
            +-- source = retired
            |       ............................... stays "retired"   [stale]
            |                                       (a file of that name found
            |                                        again is removed again)
            |
            +-- source = aitools | dotprofile (WITHDRAWN, R-8 / S-7)
            |   or (kind == hooks and source == shared)
            |       ............................... becomes "retired" [retire]
            |
            +-- source listed this run (e.g. shared/rules or shared/hooks was read)
            |       ............................... becomes "retired" [retire]
            |
            +-- source NOT listed this run (dir missing, not git, ls-files failed)
                    ............................... line kept as is  [keep]
                                                    (a missing source never
                                                     deletes anything)
```

Then, per action:

```text
  [retire] / [stale]            RULES / HOOKS                  SKILLS
  ------------------            -------------                  ------
  ~/.aitools/<kind>/<name>      backup_file -> <name>.bak.TS   cp -R -> <name>.bak.<UTC>/
  exists?                       then rm                        diff -r -q (verified)
                                (retire_rule_file /            then rm -rf; keep newest 5
                                 retire_hook_file)
                                failure: ERROR, file kept      failure: ERROR, dir kept,
                                (next run retries)             half copy removed (or renamed
                                                               <name>.bak.incomplete.<UTC>)
  [retire] only                 DETAIL "retired: rules/<n>"    DETAIL "retired: skills/<n>"
                                or "retired: hooks/<rel>"

  finally   new manifest  ->  <manifest>.tmp  ->  mv  ->  <manifest>
            (dry run: logged, nothing written; a directory at the path: ERROR)
```

For rules and skills, the backups matter downstream: after a retirement the
harness copy is gone, and the fan-out consumers recognise their own copy by
comparing it with the backup (section 4).

### 3.3 Format (v1, all three kinds)

```text
  # aitools rules manifest v1          # aitools skills manifest v1
  scratch.md<TAB>shared                delegate<TAB>shared
  sources-of-truth.md<TAB>retired      governed-data<TAB>retired
  web-sources.md<TAB>shared            tool-eval<TAB>shared

  # aitools hooks manifest v1
  ait_hooks/hooks/standing_order_guard.py<TAB>shared/hooks
  dispatch.py<TAB>shared/hooks
  hooks-manifest.json<TAB>shared/hooks
  old-hook.sh<TAB>retired

  UTF-8, LF, no BOM; sorted by name (byte order)
  written:  rules/skills -> shared | retired
            hooks        -> shared/hooks | retired
  accepted when read: shared | aitools | dotprofile | retired
            (plus shared/hooks for hooks; aitools / dotprofile / hook "shared"
             are retired on the next run)
  rules names: *.md (any case), no / or \, no .bak.
  skill names: no leading ".", no / or \, no .bak.
  hook names:  POSIX /-separated relative path, no leading/trailing /, no //,
               no \, no leading "." or .bak. path segment
  no .md extension on the rules manifest, so consumers that copy *.md skip it;
  section 6's preserved-file scan skips all three manifests and .deployed-harnesses.json
```

## 4. Rules and skills manifests: acted upon (the fan-outs)

All consumers read the manifest through `read_harness_manifest` /
`Read-HarnessManifest` in `scripts/aitools-lib.sh` / `.ps1`, which prints
`rule<TAB><name><TAB><source>` per valid line, `invalid<TAB>...` per bad
line, or `header-bad`.

### 4.1 How a consumer reads the manifest

```text
  ~/.aitools/<kind>/ missing ............ rules: OK "<tool> rules" n/a (no harness rules)
                                          skills: setup-user-agents -> OK "agents skills" n/a (no harness skills);
                                                  claude / cursor-cloud -> info log, no row (fallback owns it)
  manifest missing ...................... every entry fanned out, none retired,
                                          adopt not offered
  manifest unreadable ................... ERROR, every entry fanned out,
                                          none retired
  header-bad ............................ WARN + ACTION "Run aitools to rebuild ...",
                                          every entry fanned out, none retired
  ok:
     "rule <name> retired" .............. name goes to RETIRED (prune candidate)
     "rule <name> <source>" ............. name -> source (used for the adopt target)
     "invalid ..." ...................... WARN "line ignored"
```

### 4.2 Fan out, then prune

```text
                ~/.aitools/rules/*.md                           ~/.aitools/skills/<name>/**
                          |                                                  |
     +--------------------+--------------------+        +--------------------+--------------------+
     |                    |                    |        |                    |                    |
 setup-user-claude   setup-user-cursor   setup-user-   setup-user-claude  setup-user-agents  setup-user-cursor
 "claude rules"      "cursor rules"      antigravity   "claude skills"    "agents skills"    "cursor skills"
                                         "antigravity                                        (cursor-cloud only)
                                          rules"
     |                    |                    |        |                    |                    |
     v                    v                    v        v                    v                    v
 ~/.claude/rules/    ~/.cursor/rules/    ~/.gemini/    ~/.claude/skills/  ~/.agents/skills/  ~/.cursor/skills/
 <name>.md           <name>.mdc          config/rules/ <name>/            <name>/            <name>/
                     (converted, with    <name>.md                        (universal hub;    (cursor-cloud only;
                      fan-out marker;    (converted,                       presence-guarded   local: n/a, uses
                      + user-preferences  trigger:                         via agents_skills  ~/.agents/skills)
                      .mdc from USER.md)  always_on)                       _applicable)

 FAN OUT: every entry NOT retired, through deploy_managed_file (review menu
          when the deployed copy differs; non-interactive / --force: overwrite)
          adopt target from the manifest source:
             shared -> <aitools checkout>/shared/<kind>/<name>  (Claude & agents skills,
                       only when run from a git checkout; Cursor & Antigravity rules never offer adopt)
          skills: a DEST/<name> that is a symlink or a plain file is never written
                  (WARN + ACTION); directories the fan-out did not deploy are preserved.
                  Antigravity reads ~/.agents/skills/ directly; setup-user-antigravity step 5
                  reconciles ~/.gemini/config/skills.json "exclude" with anchored
                  "/.agents/skills/<skill-name>" for enabled non-aitools plugin skills that
                  collide with non-retired ~/.aitools/skills/ (3-state read-only
                  config.json.plugins guard; omits "entries").

 PRUNE:   every RETIRED name whose copy is found in the tool's directory
          (names compared case-insensitively)
```

**How Antigravity consumes rules and skills (Option AGY-Direct):**
`setup-user-antigravity` fans `~/.aitools/rules/*.md` directly into
`~/.gemini/config/rules/*.md` via `antigravity_rule_from_md` /
`ConvertTo-AntigravityRule` (`trigger: always_on` added on fan-out, no
adopt-back, `< 24,000 B` per-file cap, `60,000 B` advisory aggregate warning
including `AGENTS.md`; `@reference/rules.md`,
`@reference/tool-ops-antigravity.md`). Antigravity reads shared skills directly
from `~/.agents/skills/` (deployed by `setup-user-agents`), and
`setup-user-antigravity` step 5 writes anchored `"/.agents/skills/<skill-name>"`
exclusions in `~/.gemini/config/skills.json` for enabled non-aitools plugin
skills that collide with non-retired `~/.aitools/skills/` (omitting `"entries"`
per RFI `e7bd-15`).

### 4.3 The prune decision: is this copy ours?

```text
  RETIRED name found in the tool's directory
     |
     v
  does the copy match a harness copy?
     rules  (claude):      same text as ~/.aitools/rules/<name> or <name>.bak.*
                           (fanout_text_equal; trailing CR/LF ignored)
     rules  (cursor):      carries the aitools-fanout marker line, or equals the
                           conversion of the harness copy or of a backup (pre-marker files)
     rules  (antigravity): carries the aitools-fanout marker line only
                           (antigravity_rule_is_fanout / Test-AntigravityFanoutRule;
                           no legacy content or backup fallback)
     skills (all 3):       every file matches ~/.aitools/skills/<name>/ or <name>.bak.*/
                           (fanout_dir_matches; OS junk like .DS_Store ignored;
                            any symlink or special file inside = not ours)
     |
     +-- yes --> back up, verify the backup, then remove      tracker outcome "removed"
     |             rules (claude/cursor): <file>.bak.<TS> beside it (same text confirmed)
     |             rules (antigravity):   ~/.aitools/backups/antigravity-rules/<name>.bak.<UTC>
     |                                    OUTSIDE ~/.gemini/config/rules/ (so Antigravity
     |                                    never loads a backup file as a rule)
     |             skills:                <DEST>.bak.<UTC>/<name>/ BESIDE the skills directory
     |                                    (inside it, the tool would load the backup as a skill);
     |                                    newest 5 kept
     |
     +-- no ---> kept; one WARN per copy, and one ACTION naming them all
                 "<Tool> still loads retired rules|skills in <dir>: <names>
                  -- delete them unless you wrote them"
```

### 4.4 setup-user-skills (fallback and reverse discovery)

```text
  ~/.aitools/skills exists?
     |
     +-- yes --> OK "skills" n/a (fanned out); deploys nothing.
     |           Reverse discovery: a directory in ~/.claude/skills is "user-created"
     |           (offered for adoption into the dotprofile) only if its name is in
     |           NEITHER ~/.aitools/skills NOR the skills manifest (any source,
     |           retired included) NOR RETIRED_SKILL_NAMES (aitool-continue,
     |           aitool-eval, aitool-ops, tool-adopt). Manifest unreadable -> ERROR,
     |           discovery not run, so a harness skill is never mistaken for a user's own.
     |
     +-- no ---> fallback: deploys SKILL.md files from shared/skills only (no dotprofile
                 claude/skills deploy or clash win) -> ~/.claude/skills ("claude skills"),
                 plus ~/.cursor/skills ("cursor skills") ONLY in Linux cursor-cloud when
                 ~/.cursor exists; reverse discovery still skips RETIRED_SKILL_NAMES
```

## 5. Hooks spec manifest (`hooks-manifest.json` v2.0) and registration

```text
  <aitools>/shared/hooks/hooks-manifest.json   (committed by a person; schemaVersion "2.0")
     |   harnesses{}:      6 harness specs (Tier-1: claude-code, antigravity, cursor;
     |                     Tier-2 metadata: grok-tui, codex, gemini-cli)
     |   capabilities{}:   7 cross-harness tool capability matchers
     |   hooks[]:          24 entries (23 Python modules under ait_hooks/hooks/ +
     |                     1 subprocess: legacy/workflow-delegation-guard.sh)
     |                     with per-harness mode maps (enforce | observe)
     |   retired[]:        5 retired legacy filenames to remove from ~/.claude/hooks/
     |   migrated_legacy[]: 21 migrated legacy filenames to remove from ~/.claude/hooks/
     |
     +--> deploy-harness.sh / .ps1   (Stage 1: dev & MDM)
     |       1. stages shared/hooks/** (tree) -> ~/.aitools/hooks/**
     |          (dispatch.py, hooks-manifest.json, ait_hooks/**, legacy/*)
     |          and writes ~/.aitools/hooks/.aitools-hooks-manifest (section 3)
     |       2. stages scripts/register-hooks.py & scripts/ait-harvest.py -> ~/.aitools/bin/
     |
     +--> setup-user-hooks.sh / .ps1 -> ~/.aitools/bin/register-hooks.py   (Stage 2: Q-HAK-2)
     |       1. Q-HAK-4 fail-fast: ~/.aitools/hooks/, hooks-manifest.json, or
     |          ~/.aitools/bin/register-hooks.py missing -> ERROR "claude hooks", exit 1
     |       2. validates absolute non-shim Python 3.10+ executable (rejects
     |          WindowsApps / System32 / Sysnative shims)
     |       3. auto-detects Tier-1 harnesses (--harnesses auto|<csv>):
     |            claude-code -> ~/.claude/settings.json (always)
     |            antigravity -> ~/.gemini/config/hooks.json (single global target,
     |                           RFI 1d6c-19; ONLY if ~/.gemini/config exists)
     |            cursor      -> ~/.cursor/hooks.json (ONLY if ~/.cursor exists)
     |       4. read-then-merge (backup max 20, atomic temp+replace, post-write JSON
     |          validation; corrupt JSON refused without --force): replaces only
     |          aitools-managed commands (dispatch.py / manifest filenames), preserves
     |          user hooks and all non-hook keys
     |       5. writes ~/.aitools/hooks/.deployed-harnesses.json (read by dedup.py)
     |       6. when claude-code targeted: backs up and removes ONLY retired[] and
     |          migrated_legacy[] files from ~/.claude/hooks/ (refuses if backup fails)
     |       7. reverse discovery (in setup-user-hooks.*): unmanaged ~/.claude/hooks/*.sh
     |          (excluding .bak.*, retired[], migrated_legacy[], hooks[].script, and
     |          dotprofile copies) -> interactive [a]dopt to dotprofile / [s]kip
     |
     +--> build-deploy.sh   (MDM path)
     |       preflight: validates v2.0 manifest, dispatch.py, register-hooks.py, and
     |       every manifest module/script on disk; embeds shared/hooks/**, bin CLIs,
     |       and shared/claude-shared.md into deploy/deploy-harness.payload;
     |       setup-user-{hooks,agents,antigravity}.* are PURE EXTRACT
     |       (zero duplicated hook embedding or REGS_JSON injection)
     |
     +--> check-post-push step 32 (scripts/check-hook-parity.py):
             validates v2.0 manifest parity across runtime, registration, and .sh/.ps1
```

Retiring a hook is now manifest-driven (hardcoded `STALE_HOOKS` / `$staleHooks`
and `removeHookEntry` lists were removed in PR `#227`): remove the hook's
entry from `hooks[]` and delete its file from `shared/hooks/` (adding its
legacy filename to `retired[]` if old `~/.claude/hooks/` copies need cleanup).
`deploy-harness` backs up and removes the file from `~/.aitools/hooks/` via
`.aitools-hooks-manifest`, and `register-hooks.py` removes its registrations
from every harness config on both dev and MDM paths.

## 6. Reference, registries, and user instructions: deployed without a manifest

### 6.1 Creation (`deploy-harness`, the same plan as rules, skills, and hooks)

```text
  <aitools>/reference/**           --add_source reference  "tree"--+
  <aitools>/registries/**          --add_source registries "tree"--+
  <dotprofile>/claude/CLAUDE.md                                    |  git-tracked files only
    (else shared/claude-shared.md) --render_user_instructions------+  (*.bak.* never; one source
                                                                   |  each, so no conflicts)
                                                                   v
                         each file -> deploy_managed_file -> ~/.aitools/<kind>/<same rel path>
                            reference/, registries/,
                            hooks/hooks-manifest.json,
                            & instructions/USER.md     : READ-ONLY COPIES / INTERNAL MANIFESTS /
                                                         RENDERED INSTRUCTIONS
                                                         (MANAGED_NO_REVIEW=true / -NoReview):
                                                         SOURCE overwrites silently (backup kept),
                                                         no review menu, no adopt
                                                                   |
                                                                   v
                         LEGACY CLEANUP (section 5c of deploy-harness):
                           retired ~/.aitools/antigravity/ -> verified backup at
                           ~/.aitools/antigravity.bak.<UTC>/, then removed
                                                                   |
                                                                   v
                         PRESERVED scan (section 6 of deploy-harness):
                           every file under ~/.aitools/{6 dirs, instructions} that no source
                           planned this run -> "Preserved: <path> (no source -- kept)",
                           info log, never deleted
```

### 6.2 Reconciliation: there is none

```text
  file added to reference/ or registries/   -> deployed (created) next run
  file changed in reference/, registries/,  -> verified (same) / silently overwritten
  hooks-manifest.json, or instructions/        with backup (MANAGED_NO_REVIEW=true)
  USER.md source template
  file deleted or renamed in the repo       -> the old copy STAYS in ~/.aitools,
                                               logged "Preserved" on every run
                                               (no manifest records that it was ours)
  edit made in ~/.aitools/reference/,       -> next run: backed up and overwritten by
  registries/, or instructions/USER.md         SOURCE (never adopted into the repo)
```

Unlike rules, skills, and hooks, nothing tells `deploy-harness` that a stale
`~/.aitools/reference/old.md` was once deployed rather than added by a
person, so it is never removed. That is harmless for agents that read a
named file, but `ls ~/.aitools/reference` can show files the repo no
longer has.

### 6.3 Acted upon: who reads the copies

No setup script fans out `reference/` or `registries/`; they stay in
`~/.aitools` and are read in place as a fallback. By contrast,
`~/.aitools/instructions/USER.md` IS consumed by `setup-user-antigravity`
(deploying `~/.gemini/config/AGENTS.md` when `~/.gemini/config` exists) and
`setup-user-cursor` (deploying `~/.cursor/rules/user-preferences.mdc` with
`alwaysApply: true` when `~/.cursor` exists).

```text
  a registry skill (/tool-registry, /tool-ops, /incident, /glossary, /frameworks)
  or an agent looking for a reference file -- "Where the files live":
     |
     +-- session on aitools (the clone or a worktree)
     |       read and write the repo files directly
     |
     +-- session on another repo, aitools clone present (repoPath in
     |   ~/.aitools/config.json)
     |       git -C <repoPath> fetch, read origin/main (not the working tree);
     |       a write goes on a new branch in a worktree from origin/main -> PR
     |
     +-- no clone on this machine
     |       read ~/.aitools/registries/** and ~/.aitools/reference/** (READ-ONLY;
     |       never edit; propose a change as an issue on nobul-tech/aitools)
     |
     +-- none of these
             the data is unavailable: say so and stop; never answer from memory
```

Registries are governed data: an agent reads and writes them only through
their skill (`.claude/rules/governed-data-access.md`), in the repo and in
`~/.aitools` alike. Because `deploy-harness` deploys `~/.aitools/registries/`
with `MANAGED_NO_REVIEW=true`, any accidental local edit there is backed up
and overwritten by SOURCE on the next run and is never adopted into the repo.

## 7. Side by side

```text
                     RULES / SKILLS / HOOKS  HOOKS SPEC               REFERENCE / REGISTRIES /
                     STATE MANIFESTS         MANIFEST (v2.0)          USER INSTRUCTIONS (no manifest)
  what it is         generated state         committed spec           --
  deployed to        ~/.aitools/{rules,      ~/.aitools/hooks/ ->     ~/.aitools/{reference,
                     skills,hooks}, then     native configs via       registries} (read in place);
                     rules/skills fanned     register-hooks.py        ~/.aitools/instructions/USER.md
                     out to ~/.claude,       (~/.claude/settings.json, -> ~/.gemini/config/AGENTS.md &
                     ~/.agents/skills,       ~/.gemini/config/hooks.json, ~/.cursor/rules/
                     ~/.cursor, &            ~/.cursor/hooks.json)    user-preferences.mdc
                     ~/.gemini/config/rules
  diffed against     the previous run's      existing native config   nothing
                     state manifest          (read-then-merge)
  new item           appears in a source     entry added by hand      appears in the repo
                     -> line added           in hooks-manifest.json   -> copied / rendered
  removed item       "retired": backed up,   drop from hooks[] (+     stays in ~/.aitools,
                     removed from ~/.aitools retired[] if legacy);    logged "Preserved"
                     (and fan-out dirs)      cleaned automatically    every run
  missing source     lines kept (never       Q-HAK-4: missing root/   nothing copied;
                     deletes)                manifest/register ->     logged info
                                             ERROR, exit 1
  user's own copies  kept unless they match  user hooks preserved;    overwritten (no review,
                     a harness copy or       reverse discovery for    backup kept)
                     backup (ACTION row)     ~/.claude/hooks/*.sh
  MDM path           same code, sources =    pure-extract wrapper;    same code, sources =
                     build-time snapshot     hooks tree + register in build-time snapshot
                     (deploy-harness.payload) deploy-harness.payload  (deploy-harness.payload)
```

## 8. Cross-references

- Deployed harness, conflicts, manifests in prose: `@reference/harness.md`
  "Deployed harness (`~/.aitools`)", "Rules manifest and retired rules",
  "Skills manifest and retired skills"
- Rule and skill decisions (R-8, S-7): `@reference/rules.md`,
  `@reference/skills.md`
- Fan-out contracts: `@reference/skills.md` section 6.3;
  `scripts/setup-user-claude.sh` (rules fan-out span),
  `scripts/setup-user-agents.sh` (`~/.agents/skills/`),
  `scripts/setup-user-cursor.sh` steps 4-6,
  `scripts/setup-user-antigravity.sh` steps 1-5
- Managed files, review menu, outcomes: `@reference/managed-file-deployment.md`
- Managed configuration (native JSON/TOML configs, MCP, hooks):
  `@reference/managed-configuration.md`
- Antigravity operational reference: `@reference/tool-ops-antigravity.md`
- Hook life cycle and retirement: `.claude/rules/hook-lifecycle.md`
- Run order and the MDM path: `.claude/rules/deploy-paths.md`
- Registry access: `.claude/rules/governed-data-access.md`; the inventory of
  registries and their skills: `/frameworks` skill; where a registry skill
  reads its files: that skill's "Where the files live" section
- Workspace layout of `~/.aitools`: `.claude/rules/aitools-workspace.md`
- Code: `scripts/deploy-harness.sh` (`add_source`, `harness_manifest_plan`,
  `write_harness_manifest`), `scripts/aitools-lib.sh`
  (`read_harness_manifest`, `fanout_text_equal`, `fanout_dir_matches`,
  `fanout_harness_skills`, `agents_skills_applicable`,
  `render_user_instructions`, `antigravity_rule_from_md`,
  `antigravity_enabled_plugin_info`), `scripts/setup-user-agents.sh`,
  `scripts/setup-user-antigravity.sh`, `scripts/setup-user-hooks.sh`,
  `scripts/register-hooks.py`; the `.ps1` twins
