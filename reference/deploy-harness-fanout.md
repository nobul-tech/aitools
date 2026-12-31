# Deploy Harness and 5-Harness User-Scope Fan-Out

## Intent

### Purpose

Provide the deployed ASCII-art topology, routing contract, guardrails, and
verification commands for user-scope deployment (`~/.aitools/` staging and
five-harness fan-out) so every agent and maintainer places user-scope rules,
skills, instructions, hooks, and configs cleanly without double-loading or
repo-scope leaks.

### Scope

End-to-end user-scope architecture across Claude Code, Antigravity, Cursor IDE
and Grok Build 2.x, Codex, and OpenCode V2: source boundaries, staging in
`~/.aitools/`, universal `~/.agents/skills/` versus per-harness rules and
instructions, Antigravity Option AGY-Direct budget and collision guards,
macOS/Linux and Windows target paths, locked Phase E orchestrator order,
environment overrides, post-deploy reload pointers, forbidden global paths,
Agent Relay, `aitools-bootstrap.md` and user-scope skill retirements, and
dual bash/PowerShell verification commands. Excludes interactive review menus
(`reference/managed-file-deployment.md`), manifest reconciliation internals
(`reference/artifact-manifests.md`), template interpolation detail
(`reference/managed-context.md`), per-harness runtime behavior
(`reference/tool-ops-claude-code.md`, `reference/tool-ops-antigravity.md`,
`reference/tool-ops-grok-build.md`, `reference/tool-ops-codex.md`,
`reference/tool-ops-opencode.md`), and managed-tool install metadata
(`/tool-registry`, `/tool-ops`).

### Audience

Commander Jose, every agent across all five harnesses reading the deployed
reference at `~/.aitools/reference/deploy-harness-fanout.md`
(`%USERPROFILE%\.aitools\reference\deploy-harness-fanout.md` on Windows), and
maintainers updating staging or fan-out scripts.

v1.2 (2026-12-31): `setup-user-codex` runs fourth, before `setup-user-agents`
(PR `#298`); the `skills.json` `"exclude"` status note cites
`reference/tool-ops-antigravity.md` v1.7 and `/tool-ops` (PR `#296`); Grok
Build and OpenCode skill dedup is marked unverified (no recorded source);
section 8.2 step 2 honours `GROK_HOME` and `CODEX_HOME`; section 8.3 says what
the `--dupes` run returns.
v1.1 (2026-12-31): describes the Codex and OpenCode V2 fan-outs as shipped
(PRs `#285` and `#286`), read from the merged scripts and the OpenCode adapter;
the run order has twelve scripts; the macOS `skills.json` `"exclude"` status is
`T`; the byte baseline is re-measured.
v1.0 (2026-12-30).

**Core principle:** User-scope artifacts originate from one canonical source
(`shared/` plus the user's dotprofile), stage once into `~/.aitools/` via
`deploy-harness`, and fan out along presence-guarded, single-owner paths to
every installed harness with zero double-loading and zero repo-scope leaks.

**Deployed location & auto-discovery:** `deploy-harness` discovers git-tracked
files dynamically via `git ls-files` (no hardcoded rule, skill, or reference
lists to update; run `git add` on new files first). It auto-deploys every
git-tracked file under `reference/` into `~/.aitools/reference/`
(`%USERPROFILE%\.aitools\reference\` on Windows) as read-only copies
(`MANAGED_NO_REVIEW=true` / `-NoReview`, backup kept). `~/.aitools/reference/`
is the single canonical deployed reference store across all five harnesses (no
5x reference fan-out).

**Search keywords:** `deploy-harness`, `fan-out`, `~/.aitools`, `~/.claude`,
`~/.agents/skills`, `~/.gemini/config`, `~/.cursor`, `~/.grok/config.toml`,
`~/.codex`, `~/.config/opencode`, `opencode.json`, `plugin-ts`,
`Option AGY-Direct`, `trigger: always_on`, `user-preferences.mdc`,
`compat.cursor`, `skills.json`, `cursor-cloud`, `double-loading`,
`presence-guarded`, `forbidden global paths`.

## 1. Source to `~/.aitools/` to 5-Harness Fan-Out Topology

User-scope sources come strictly from `shared/` (plus `reference/`,
`registries/`, and five Python CLIs in `scripts/`) and the user's dotprofile
(`profile.json` and `claude/CLAUDE.md`). Project-scope `.claude/` and
dotprofile `claude/{rules,skills}` never enter `~/.aitools/`.

```text
  +-----------------------------------+   +-----------------------------------+
  | aitools repo (user-scope sources) |   | dotprofile  aitools-<user>        |
  |  shared/rules/*.md    (6 rules)   |   |  profile.json   identity,         |
  |  shared/skills/<21>/  (14 + 7 v.) |   |                 machines, settings|
  |  shared/hooks/** + manifest v2.0  |   |  claude/CLAUDE.md  (primary tpl)  |
  |  shared/claude-shared.md (fallb.) |   |  (claude/rules & claude/skills    |
  |  reference/**  registries/**      |   |   are NOT harness sources)        |
  |  scripts/<5-python-clis>.py       |   +-----------------+-----------------+
  +-----------------+-----------------+                     |
                    |                                       |
                    +-------------------+-------------------+
                                        |
         Three equivalent delivery paths (DEV / MDM / PACKAGE)
         DEV: aitools / aitools install   MDM: build-deploy.sh -> deploy/
         PACKAGE: build-package.sh (.pkg / .intunewin / .deb; v1.0 scaffold)
                                        |
                                        v
  +---------------------------------------------------------------------------+
  | STAGE 1: ~/.aitools/   (deploy-harness.sh/.ps1 -- runs FIRST, git-tracked)|
  |                                                                           |
  |  rules/        <- shared/rules/*.md    + rules/.aitools-rules-manifest    |
  |  skills/       <- shared/skills/<21>/  + skills/.aitools-skills-manifest  |
  |  hooks/        <- shared/hooks/**      + hooks/.aitools-hooks-manifest    |
  |  instructions/ <- USER.md (rendered once; MANAGED_NO_REVIEW=true)         |
  |  reference/    <- reference/**  (read-only canonical store; zero 5x copy) |
  |  registries/   <- registries/** (read-only; accessed via skills ONLY)     |
  |  bin/          <- harness-db, read-session(-full), ait-harvest,           |
  |                   register-hooks.py                                       |
  |  config.json   <- setup-user-config (derived from profile.json)           |
  |  backups/      <- out-of-band Antigravity/OpenCode plugin & rule backups  |
  |  (retires legacy ~/.aitools/antigravity/ -> antigravity.bak.<UTC>/)       |
  +-------------------------------------+-------------------------------------+
                                        |
               STAGE 2: presence-guarded single-owner fan-out
                                        |
      +--------------------+------------+------------+--------------------+
      |                    |                         |                    |
      v                    v                         v                    v
  +-------------------+ +-----------------------+ +--------------------+ +-------------------+
  | 1. CLAUDE CODE    | | UNIVERSAL SKILLS HUB  | | 2. ANTIGRAVITY     | | 3. CURSOR + GROK  |
  | ~/.claude/        | | ~/.agents/skills/     | | ~/.gemini/config/  | | ~/.cursor/        |
  |  CLAUDE.md        | |  <21> skill dirs      | |  AGENTS.md (no FM) | |  rules/*.mdc      |
  |  rules/*.md (6)   | |  (setup-user-agents;  | |  rules/*.md (6,    | |  user-prefs.mdc   |
  |  skills/<21>/     | |   presence-guarded)   | |   always_on)       | |  skills/ (cloud   |
  |  settings.json    | |                       | |  skills.json       | |   VM ONLY, P-2)   |
  | ~/.claude.json    | | Read by 4/5 harnesses:| |   (exclude guard)  | |  mcp.json         |
  |  mcpServers       | |  Antigravity App/CLI  | |  mcp_config.json   | |  hooks.json       |
  |                   | |  Cursor + Grok Build  | |  hooks.json        | |  (strips zombie   |
  | (refuses ~/.agents| |  Codex                | |  config.json (R/O) | |   AGENTS.md)      |
  |  skills root)     | |  OpenCode V2          | |  (retires legacy   | | ~/.grok/          |
  |                   | | NEVER rules/AGENTS.md | |   plugins/aitools) | |  config.toml ONLY |
  +-------------------+ +-----------+-----------+ +--------------------+ |  compat.cursor=F  |
                                    |                                    +-------------------+
                        +-----------+-----------+
                        | read skills from hub  |
                        v                       v
          +---------------------------+   +--------------------------------+
          | 4. CODEX CLI              |   | 5. OPENCODE V2                 |
          | ~/.codex/  (presence-grd) |   | ~/.config/opencode/ (pres-grd) |
          |  AGENTS.md (USER + rules; |   |  AGENTS.md (= USER.md; masks   |
          |   <= 65,536 B)            |   |   ~/.claude/CLAUDE.md)         |
          |  config.toml (2 managed   |   |  opencode.json  instructions:  |
          |   keys + codex.config)    |   |   ["~/.aitools/rules/*.md"]    |
          |  hooks.json (Tier-2,      |   |  plugins/aitools/ (Tier-1      |
          |   opt-in only)            |   |   plugin-ts: index.ts +        |
          |  (skills from ~/.agents;  |   |   package.json; async spawn)   |
          |   NEVER ~/.codex/skills/) |   |  (skills from ~/.agents;       |
          |  (rules/*.rules=Starlark) |   |   NEVER ~/.opencode/)          |
          +---------------------------+   +--------------------------------+
```

Harnesses 4 and 5 are part of the same Stage 2: `setup-user-codex` and
`setup-user-opencode` write the files in their boxes, `setup-user-hooks`
writes the hook targets, and both harnesses read skills from the hub
(section 4 gives the run order).

Note on skill count: `shared/skills/` currently contains 21 user-scope skill
directories (14 aitools-authored skills plus 7 vendored Chrome DevTools MCP
skills synced via `scripts/sync-vendored-skills.sh` and
`scripts/vendored-skills.json`).

## 2. Universal `~/.agents/skills/` vs Per-Harness Rules and Instructions

Harnesses converge on `~/.agents/skills/` for user-scope skills (4 of 5
harnesses read it natively), yet **0 of 5 harnesses** read `~/.agents/rules/`
or `~/.agents/AGENTS.md` globally. Rules and user instructions always fan out
to each harness's native global root and format.

```text
  PART A -- GLOBAL AUTO-LOAD ASYMMETRY ACROSS ALL FIVE HARNESSES
  +-----------------------+------------------+-------------------+-------------------------+
  | Harness               | ~/.agents/skills | ~/.agents/rules & | Native Global Rules &   |
  |                       | (Global Skills)  | ~/.agents/AGENTS  | Instructions Channel    |
  +-----------------------+------------------+-------------------+-------------------------+
  | Claude Code           | NO (refused)     | NO                | ~/.claude/CLAUDE.md +   |
  |                       | uses ~/.claude/  |                   | ~/.claude/rules/*.md    |
  +-----------------------+------------------+-------------------+-------------------------+
  | Antigravity (App/CLI) | YES (native)     | NO (workspace     | ~/.gemini/config/       |
  |                       | + skills.json    |  .agents/ only)   | AGENTS.md + rules/*.md  |
  |                       |   exclude guard  |                   | (trigger: always_on)    |
  +-----------------------+------------------+-------------------+-------------------------+
  | Cursor IDE / CLI      | YES (native)     | NO                | ~/.cursor/rules/*.mdc   |
  |                       | (~/.cursor/skills|                   | + user-preferences.mdc  |
  |                       |  in cloud only)  |                   | (alwaysApply: true)     |
  +-----------------------+------------------+-------------------+-------------------------+
  | Grok Build 2.x        | YES (native)     | NO                | compat.claude ->        |
  |                       |  dedup unverified|                   | ~/.claude/{CLAUDE,rules}|
  |                       |                  |                   | (compat.cursor = false) |
  +-----------------------+------------------+-------------------+-------------------------+
  | Codex CLI             | YES (canonical;  | NO                | ~/.codex/AGENTS.md      |
  |                       |  NEVER populate  |                   | (USER.md + all rules;   |
  |                       |  ~/.codex/skills)|                   |  *.rules is Starlark)   |
  +-----------------------+------------------+-------------------+-------------------------+
  | OpenCode V2           | YES (native)     | NO                | ~/.config/opencode/     |
  |                       |  dedup unverified|                   | AGENTS.md + opencode    |
  |                       |                  |                   | .json instructions      |
  +-----------------------+------------------+-------------------+-------------------------+

  PART B -- ARTIFACT ROUTING DECISION FLOW ("Where does a new artifact go?")

                       +-----------------------------------+
                       | New artifact to add to the system |
                       +-----------------+-----------------+
                                         |
                                         v
                    +--------------------+--------------------+
                    | Applies ONLY to one repo (or aitools)?  |
                    +----------+--------------------+---------+
                               | YES                | NO (all repos, user scope)
                               v                    v
               +-----------------------+   +--------+------------------------+
               | STOP: Keep project-   |   | What artifact kind is it?       |
               | scoped (.claude/ or   |   +--+------+-------+-------+-------+
               | .agents/). NEVER put  |      |      |       |       |       |
               | in shared/.           |      v      v       v       v       v
               +-----------------------+    RULE   SKILL   INSTR   HOOK    REF
                                              |      |       |       |       |
       +--------------------------------------+      |       |       |       |
       v                                             v       |       |       |
  +-------------------------+   +-----------------------+    |       |       |
  | shared/rules/<name>.md  |   | shared/skills/<name>/ |    |       |       |
  | Pure Markdown (Always-  |   | SKILL.md (<20,000 B;  |    |       |       |
  | On): NO trigger:, NO    |   | 4 KB margin under AGY |    |       |       |
  | alwaysApply:, NO globs: |   | 24 KB cap) + refs/    |    |       |       |
  | (keep no paths: today)  |   | Fans -> ~/.claude/ &  |    |       |       |
  | Converted on fan-out    |   | ~/.agents/skills/     |    |       |       |
  +-------------------------+   +-----------------------+    |       |       |
                                                             v       v       v
                             +-------------------------------+   +-------+   +-------------+
                             | dotprofile claude/CLAUDE.md   |   |shared/|   | reference/  |
                             | + shared/claude-shared.md     |   |hooks/ |   | <topic>.md  |
                             | Staged -> ~/.aitools/         |   |+ v2.0 |   | Staged ->   |
                             | instructions/USER.md          |   |manif. |   | ~/.aitools/ |
                             +-------------------------------+   +-------+   | reference/  |
                                                                             +-------------+
```

Skill dedup in Part A: how Grok Build and OpenCode resolve a skill name found
in more than one skill root is not recorded in `/tool-ops`,
`reference/tool-ops-grok-build.md` or `reference/tool-ops-opencode.md`, so the
table marks it unverified. Codex deduplicates by resolved path only
(`reference/tool-ops-codex.md`), and Antigravity does not deduplicate plugin
skills against `~/.agents/skills/` (section 5).

Rule frontmatter rule of thumb: `scripts/check-rule-metadata.py` forbids
harness-native keys (`alwaysApply:`, `globs:`, `trigger:`). All six shipped
user-scope rules in `shared/rules/*.md` omit YAML frontmatter (no `paths:`) so
`antigravity_rule_from_md()` (`scripts/aitools-lib.sh`) /
`ConvertTo-AntigravityRule` (`scripts/aitools-lib.ps1`) converts every staged
rule cleanly to `trigger: always_on`, while `cursor_rule_from_md()`
(`scripts/setup-user-cursor.sh`) / `ConvertTo-CursorRule`
(`scripts/setup-user-cursor.ps1`) emits `alwaysApply: true` (and retains
`paths:` -> `globs:` conversion if a conditional rule is ever added). Codex
and OpenCode get no per-rule copy: `setup-user-codex` step 1 inlines `USER.md`
and every non-retired staged rule into one `~/.codex/AGENTS.md`, and
`setup-user-opencode` step 2 keeps `"~/.aitools/rules/*.md"` in the
`instructions` array of `~/.config/opencode/opencode.json`, which points
OpenCode at the staged rules in place.

## 3. Antigravity Option AGY-Direct Budget and Collision Guard Flow

Under Option AGY-Direct (RFIs `e7bd-14`, `e7bd-15`, `e7bd-28`),
`scripts/setup-user-antigravity.sh/.ps1` deploys native Antigravity
instructions, always-on rules, and the anchored skill collision guard directly
under `~/.gemini/config/` without touching `~/.gemini/config/config.json` or
maintaining a custom Antigravity plugin.

```text
  scripts/setup-user-antigravity.sh/.ps1  (Option AGY-Direct)
  ===========================================================

  +------------------------------------------------------------------------+
  | GUARD: Does ~/.gemini/config exist?                                    |
  |   (antigravity_config_dir / Get-AntigravityConfigDir)                  |
  +-------------------+----------------------------------+-----------------+
                      | NO                               | YES
                      v                                  v
  +-----------------------------------+   +--------------------------------+
  | OK antigravity n/a (not installed)|   | STEP 1: Legacy Plugin Cleanup  |
  | NEVER create ~/.gemini/config     |   | Check plugins/aitools/:        |
  | NEVER edit config.json            |   | - name=="aitools" or bootstrap?|
  +-----------------------------------+   |   YES -> verified copy to      |
                                          |     ~/.aitools/backups/        |
                                          |     antigravity-plugin-aitools |
                                          |     .bak.<UTC>/ (keep 5) -> rm |
                                          | - symlink or unrecognized dir? |
                                          |   KEEP + WARN + ACTION         |
                                          +---------------+----------------+
                                                          |
                                                          v
  +------------------------------------------------------------------------+
  | STEP 2: Deploy ~/.gemini/config/AGENTS.md (summary: antigravity agents)|
  |  Source: ~/.aitools/instructions/USER.md  (no adopt-back; no IDE copy) |
  |  Pre + Post Checks:                                                    |
  |   1) antigravity_rule_check_bytes / Test-AntigravityRuleBytes < 24,000B|
  |   2) _agy_has_yaml_frontmatter / Test-AgyHasYamlFrontmatter == false   |
  |  Post-write YAML FM failure rolls back original (or deletes new file); |
  |   post-write byte-cap failure logs ERROR without rollback              |
  +-----------------------------------+------------------------------------+
                                      |
                                      v
  +------------------------------------------------------------------------+
  | STEP 3: Fan Out ~/.gemini/config/rules/*.md (antigravity rules)        |
  |  Source: non-retired ~/.aitools/rules/*.md (pure Markdown in shared/)  |
  |  Convert: antigravity_rule_from_md / ConvertTo-AntigravityRule         |
  |    strip BOM + CRLF->LF + strip old FM + prepend trigger: always_on    |
  |    + insert aitools-fanout HTML comment marker (no adopt-back)         |
  |  Per-file checks: < 24,000 B hard cap + _agy_rule_has_always_on /      |
  |    Test-AgyRuleHasAlwaysOn == true                                     |
  |  Retire: manifest-retired fan-out rules backed up OUTSIDE rules/ to    |
  |    ~/.aitools/backups/antigravity-rules/<name>.bak.<UTC> then removed  |
  |  Preserve: all unmanaged user rules in ~/.gemini/config/rules/         |
  |  Aggregate check: antigravity_rules_check_budget /                     |
  |    Test-AntigravityRulesBudget (deployed AGENTS.md + managed rules)    |
  |    > 60,000 B -> WARN (~15k of 20k-token defaultRulesBudget)           |
  +-----------------------------------+------------------------------------+
                                      |
                                      v
  +------------------------------------------------------------------------+
  | STEP 4: Read-only Plugin Lag Notice                                    |
  |  Bash: antigravity_check_plugin_version_lag                            |
  |  PS1:  Test-AntigravityPluginVersionLag                                |
  |  Compares chrome-devtools-plugin vs scripts/vendored-skills.json       |
  +-----------------------------------+------------------------------------+
                                      |
                                      v
  +------------------------------------------------------------------------+
  | STEP 5: Reconcile ~/.gemini/config/skills.json (antigravity skills)    |
  |  Inspect config.json (READ-ONLY) via 3-state plugin guard:             |
  |   antigravity_enabled_plugin_info / Get-AntigravityEnabledPluginInfo   |
  |   (POSIX uses node, falls back to python3 when node is absent)         |
  |  Intersect enabled non-aitools plugin skills (e.g. 7 chrome-devtools-  |
  |   plugin skills) with non-retired ~/.aitools/skills/                   |
  |  Read-then-merge skills.json "exclude" with anchored entries:          |
  |   "/.agents/skills/<skill-name>"  (omits "entries" per RFI e7bd-15)    |
  |  No collisions + file absent -> absent-clean (no skills.json written); |
  |   disabled plugin later prunes stale managed excludes via managedPool  |
  |  Preserve user custom excludes & all other keys; corrupt JSON aborts   |
  |   unless --force; backup + atomic temp-replace + post-write validate   |
  +------------------------------------------------------------------------+
```

### 3-State Plugin Guard and `skills.json` Example

`antigravity_enabled_plugin_info()` in `scripts/aitools-lib.sh` /
`Get-AntigravityEnabledPluginInfo` in `scripts/aitools-lib.ps1` inspects
`~/.gemini/config/config.json` read-only and classifies each installed plugin
directory `<dir>` into three states:

1. `config.json.plugins[<dir>].enabled === false` -> **disabled**.
2. `config.json.plugins[<dir>].enabled === true` -> **enabled**.
3. `enabled` omitted (or `<dir>` absent from `config.json.plugins`) ->
   **enabled** unless `<dir>/plugin.json` (or
   `<dir>/.antigravity-plugin/plugin.json`) sets `disabled === true`.

Minimal reconciled `~/.gemini/config/skills.json` when Marketplace
`chrome-devtools-plugin` is enabled (preserving any user custom entries and
omitting `"entries"` per RFI `e7bd-15`):

```json
{
  "exclude": [
    "/.agents/skills/a11y-debugging",
    "/.agents/skills/chrome-devtools"
  ]
}
```

Status note (`T`, macOS): anchored `"/.agents/skills/<name>"` exclusion is
verified in the live Antigravity runtime. On 2026-12-30 the canary probes
`Me7bd-023` and `Me7bd-023b` loaded 36 skills with a `chrome-devtools` skill in
`~/.agents/skills/` beside the enabled Marketplace `chrome-devtools-plugin`,
and 35 once `skills.json` held
`{"exclude": ["/.agents/skills/chrome-devtools"]}`: only the
`~/.agents/skills/` copy was hidden and the plugin's skills stayed loaded. The
result is recorded in `plans/user-scope-harness-overhaul/implementation-plan.md`
(Wave 2A steps). Windows stays `# UNVERIFIED`;
`reference/tool-ops-antigravity.md` (v1.7) and `/tool-ops`
(`tools.antigravity`) record it as `T` on macOS. When a plugin is later
disabled, Step 5 automatically prunes its stale managed
`"/.agents/skills/<name>"` entries via `managedPool` while preserving every
user-authored exclude entry.

### Shipped Antigravity Byte Budget Headroom

Antigravity enforces a hard **24,000-byte per-file cap** (line-boundary
truncation after `@` expansion) and a **20,000-token aggregate
`defaultRulesBudget`** across always-on global and workspace rules (YAML
frontmatter is stripped before injection, costing 0 tokens). Each converted
rule adds `142 + len(filename)` bytes (`27 B` `trigger: always_on` YAML block
plus the `<!-- aitools-fanout: generated by setup-user-antigravity from
~/.aitools/rules/<name>; edit that rule, not this file -->` marker — `931 B`
total across the 6 shipped rules).

`antigravity_rules_check_budget()` (`scripts/aitools-lib.sh`) /
`Test-AntigravityRulesBudget` (`scripts/aitools-lib.ps1`) sums the on-disk
deployed bytes of `AGENTS.md` plus all managed fanned-out rules (not unmanaged
personal rules). A larger dotprofile-rendered `USER.md` reduces remaining
aggregate headroom below the shared fallback baseline shown here:

| Artifact (`shared/` source) | Raw Source | Deployed Bytes | Cap / Threshold | Exact Headroom |
| --- | ---: | ---: | --- | --- |
| `shared/rules/prompt-turn.md` | 18,432 B | 18,588 B | `< 24,000 B` per file | `5,412 B` |
| `shared/rules/delegation.md` | 2,129 B | 2,284 B | `< 24,000 B` per file | `21,716 B` |
| `shared/rules/subagent-first.md` | 1,732 B | 1,891 B | `< 24,000 B` per file | `22,109 B` |
| `shared/rules/web-sources.md` | 1,193 B | 1,349 B | `< 24,000 B` per file | `22,651 B` |
| `shared/rules/scratch.md` | 970 B | 1,122 B | `< 24,000 B` per file | `22,878 B` |
| `shared/rules/tool-ops.md` | 772 B | 925 B | `< 24,000 B` per file | `23,075 B` |
| **Subtotal: 6 Always-On rules** | **25,228 B** | **26,159 B** | Summed with `AGENTS.md` | Rules-only (`931 B` headers) |
| `shared/claude-shared.md` (fallback `USER.md`) | 14,403 B | 14,494 B | `< 24,000 B` per file | `9,506 B` |
| **Combined baseline (`AGENTS.md` + 6 rules)** | **39,631 B** | **40,653 B** | `<= 60,000 B` (`~9.9k-11.3k tok`) | `19,347 B` to WARN / `~8.7k-10.1k tok` free |

Measured on macOS on 2026-12-31 with the section 8.1 isolated-`HOME` run and no
dotprofile. The same baseline compiles to a `40,041 B` `~/.codex/AGENTS.md`
(`25,495 B` under the `65,536 B` cap that `setup-user-codex` enforces) and
deploys a `14,494 B` `~/.config/opencode/AGENTS.md`, byte-identical to
`USER.md`. Token figures are estimates.

Why retired Antigravity rules back up outside `~/.gemini/config/rules/`:
Antigravity scans `~/.gemini/config/rules/` for rule files. Placing backups
under `~/.aitools/backups/antigravity-rules/<name>.bak.<UTC>`
(`%USERPROFILE%\.aitools\backups\antigravity-rules\` on Windows) and retiring
legacy `plugins/aitools/` into
`~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/` keeps backups
completely outside Antigravity's auto-load scan paths.

## 4. Quick Reference Matrix (macOS/Linux and Windows)

### Target Directories Across Staging and All Five Harnesses

Windows paths for Antigravity, Grok Build, Codex, and OpenCode remain
`# UNVERIFIED` until empirically tested on Windows 11
(`reference/tool-ops-grok-build.md` records Grok Build as not verified on
Windows). No harness's discovery of `%USERPROFILE%\.agents\skills\` has been
verified on Windows either, so the hub path carries `# UNVERIFIED` for every
consumer.

| Target / Harness | macOS / Linux (`~/`) | Windows (`%USERPROFILE%\`) | Status & Per-Script Presence Guard | Managed Files & Conversion | Single-Owner / Dedup Guard & Summary Tool Labels |
| --- | --- | --- | --- | --- | --- |
| **Staging** (`deploy-harness`) | `~/.aitools/` | `%USERPROFILE%\.aitools\` | **Shipped**; always created by `deploy-harness` | `rules/`, `skills/`, `hooks/` (+ `<dir>/.aitools-<kind>-manifest`), `instructions/USER.md` (`MANAGED_NO_REVIEW=true`), `reference/`, `registries/`, `bin/` (5 CLIs), `config.json`, `backups/` | Retires legacy `~/.aitools/antigravity/`; single canonical `reference/` store; summary: `"harness files"`, `"aitools config"` (normal), `"config.json"` (`--skip-config` / no bootstrap) |
| **Claude Code** (`setup-user-claude`, `-mcp`, `-settings`, `-hooks`) | `~/.claude/` + `~/.claude.json` | `%USERPROFILE%\.claude\` + `%USERPROFILE%\.claude.json` | **Shipped**; `setup-user-claude` creates `~/.claude/` | `CLAUDE.md` (adopt filter -> dotprofile), `rules/*.md` (adopt -> `shared/rules/`), `skills/<21>/` (adopt -> `shared/skills/`), `settings.json` (profile sync + `hooks`), `~/.claude.json` (`mcpServers`) | Required skill copy because Claude Code refuses `~/.agents/skills/`; summary: `"claude.md"`, `"claude rules"`, `"claude skills"`, `"claude mcp"`, `"claude settings"`, `"claude hooks"` |
| **Universal Skills Hub** (`setup-user-agents`) | `~/.agents/skills/` | `%USERPROFILE%\.agents\skills\` `# UNVERIFIED` (discovery by every consumer) | **Shipped**; presence-guarded via `agents_skills_applicable` / `Test-AgentsSkillsApplicable` | `skills/<21>/` fanned out from `~/.aitools/skills/` (adopt -> `shared/skills/`); preserves user skills and symlinks | **SKILLS ONLY** (never creates `rules/` or `AGENTS.md`); read by 4/5 harnesses; summary: `"agents skills"` |
| **Antigravity** (`setup-user-antigravity`, `-mcp`, `-hooks`) | `~/.gemini/config/` | `%USERPROFILE%\.gemini\config\` `# UNVERIFIED` | **Shipped** (Option AGY-Direct); `setup-user-antigravity` & `setup-user-hooks` strictly dir-guarded (never create `~/.gemini/config`); `setup-user-mcp` checks `antigravity_is_installed` / `Test-AntigravityInstalled` (dir OR `agy` on `PATH`) and creates dir if `agy` is on `PATH` | `AGENTS.md` (from `USER.md`, no FM, `<24,000 B`), `rules/*.md` (`trigger: always_on`, no adopt), `skills.json` (`exclude`, live match `T` on macOS), `mcp_config.json`, `hooks.json` | `config.json` strictly READ-ONLY; retires `plugins/aitools/`; `skills.json` anchored `"/.agents/skills/<name>"` shields enabled-plugin collisions; summary: `"antigravity"`, `"antigravity agents"`, `"antigravity rules"`, `"antigravity skills"`, `"antigravity mcp"`, `"antigravity hooks"` |
| **Cursor IDE / CLI** (`setup-user-cursor`, `setup-cursor-ide-mcp`, `-hooks`) | `~/.cursor/` | `%USERPROFILE%\.cursor\` | **Shipped**; `setup-user-cursor` steps 4-5 (rules/skills) & `setup-user-hooks` presence-guarded on `~/.cursor`; `setup-cursor-ide-mcp` unconditionally creates `~/.cursor/` | `rules/*.mdc` (`alwaysApply: true` via `cursor_rule_from_md` / `ConvertTo-CursorRule`, no adopt), `rules/user-preferences.mdc` (from `USER.md`), `skills/<21>/` in `cursor-cloud` ONLY, `mcp.json`, `hooks.json` | Step 4a strips zombie `~/.cursor/AGENTS.md` relay section; local Cursor emits `OK "cursor skills" "n/a (uses ~/.agents/skills)"`; `cli-config.json` untouched; summary: `"cursor cli"`, `"cursor rules"`, `"cursor skills"`, `"cursor ide mcp"`, `"cursor hooks"` |
| **Grok Build 2.x** (`setup-user-cursor` step 6) | `~/.grok/` (`$GROK_HOME`) | `%USERPROFILE%\.grok\` (`$env:GROK_HOME`) `# UNVERIFIED` | **Shipped**; presence-guarded on `${GROK_HOME:-~/.grok}` (never creates it) | `config.toml` ONLY via `toml_config_merge` / `Invoke-TomlConfigMerge` (managed `[compat.cursor] = false` defaults + `profile.json` `grok.config`) | Keeps `~/.grok/{AGENTS.md,rules/,skills/}` absent; reads `~/.claude/*` (`compat.claude = true`) + `~/.agents/skills/` (dedup across skill roots unverified) with zero Cursor double-load; summary: `"grok config"` |
| **Codex CLI** (`setup-user-codex`, `-hooks`) | `~/.codex/` (`$CODEX_HOME`) | `%USERPROFILE%\.codex\` (`$env:CODEX_HOME`) `# UNVERIFIED` | **Shipped**; `setup-user-codex` presence-guarded via `codex_is_installed` / `Test-CodexInstalled` (config dir exists or the `codex` CLI is installed; creates the dir only in the second case); `hooks.json` stays Tier-2 opt-in (`setup-user-hooks.sh --harnesses codex` / `setup-user-hooks.ps1 -Harness codex`) | `AGENTS.md` (`USER.md` + every non-retired Always-On rule inlined, `<= 65,536 B` checked before and after the write with rollback, no adopt), `config.toml` (`project_doc_max_bytes = 65536` and `[features] multi_agent = true` plus `profile.json` `codex.config`, via `toml_config_merge` / `Invoke-TomlConfigMerge`; `[hooks.state]` preserved), `hooks.json` (opt-in; SHA-256 trust approval via `/hooks`) | Reads skills from `~/.agents/skills/`; **never** creates `~/.codex/skills/` (duplicate UI entries); never writes Markdown to `~/.codex/rules/` (`*.rules` is Starlark execpolicy ONLY); never modifies `AGENTS.override.md` (`WARN` when present); summary: `"codex"`, `"codex agents"`, `"codex config"`, `"codex hooks"` |
| **OpenCode V2** (`setup-user-opencode`, `-hooks`) | `~/.config/opencode/` (`$OPENCODE_CONFIG_DIR`) | `%USERPROFILE%\.config\opencode\` (`$env:OPENCODE_CONFIG_DIR`) `# UNVERIFIED` | **Shipped**; `setup-user-opencode` presence-guarded via `opencode_is_installed` / `Test-OpencodeInstalled` (config dir exists or `opencode` is on `PATH`; creates the dir only in the second case); `setup-user-hooks` registers OpenCode as Tier-1 only when the config dir already exists (never creates it) | `AGENTS.md` (copy of `USER.md`, non-empty check, no adopt), `opencode.json` (read-then-merge: keeps `"~/.aitools/rules/*.md"` in `instructions`, strips stale `.claude/rules` entries, writes `$schema` on a new file, preserves every other key), `plugins/aitools/{index.ts,package.json}` (generated `plugin-ts` package written by `register-hooks.py`) | Reads skills from `~/.agents/skills/` (dedup across skill roots unverified); **never** creates `~/.opencode/` (ancestor-walk footgun) or `~/.config/opencode/skills/`; `WARN` on an existing `~/.opencode/opencode.json*` and on V1 keys (`plugin`, `permission`, `tools`); `register-hooks.py` never edits `opencode.json(c)` and backs the plugin dir up to `~/.aitools/backups/opencode-plugin/`; summary: `"opencode"`, `"opencode agents"`, `"opencode config"`, `"opencode hooks"` |

### Locked Phase E Orchestrator Run Order

`scripts/aitools` (`deploy_scripts`) and `scripts/aitools.ps1` (`$deployScripts`)
execute the twelve shipped deployment scripts in this locked order;
`scripts/aitools-install.sh/.ps1` run the same order (`deploy-harness` as
Step 23, the other eleven as Step 24). Both variable declarations must stay on
a **single line** so the CLI's self-reload check detects script-list changes
after `git pull`.

| Order | Script Pair | Role & Key Dependency | `build-deploy.sh` Mode |
| ---: | --- | --- | --- |
| 1 | `scripts/deploy-harness.sh/.ps1` | Runs first: populates `~/.aitools/` (`reference`, `registries`, `hooks`, `rules`, `skills`, `bin`, `instructions/USER.md`, `config.json`), writes 3 state manifests inside `{rules,skills,hooks}/`, retires `~/.aitools/antigravity/` | Extract + embed (`deploy-harness.payload`) |
| 2 | `scripts/setup-user-claude.sh/.ps1` | Deploys `~/.claude/{CLAUDE.md,rules/*.md,skills/<21>/}` from `~/.aitools/` + dotprofile | Pure extract (with resolver + fallback templates/profile snapshot) |
| 3 | `scripts/setup-user-opencode.sh/.ps1` | Presence-guarded (`opencode_is_installed` / `Test-OpencodeInstalled`): `~/.config/opencode/AGENTS.md` from `USER.md`, then the `opencode.json` `instructions` merge. Runs before `setup-user-codex` and `setup-user-agents` so a machine with only the `opencode` CLI already has `~/.config/opencode/` when the skills fan-out looks for a consumer directory | Pure extract |
| 4 | `scripts/setup-user-codex.sh/.ps1` | Presence-guarded (`codex_is_installed` / `Test-CodexInstalled`): compiles `~/.codex/AGENTS.md` (`USER.md` + non-retired rules, `<= 65,536 B`), then merges `~/.codex/config.toml`. Runs before `setup-user-agents` so a machine with only the `codex` CLI already has `~/.codex/` when the skills fan-out looks for a consumer directory | Pure extract (with resolver) |
| 5 | `scripts/setup-user-agents.sh/.ps1` | Presence-guarded universal `~/.agents/skills/` fan-out (`agents_skills_applicable` / `Test-AgentsSkillsApplicable`) | Pure extract |
| 6 | `scripts/setup-user-cursor.sh/.ps1` | Steps 1-2: `rg`/Cursor CLI; step 3: `cli-config.json` untouched; step 4 (`~/.cursor` guard): zombie `~/.cursor/AGENTS.md` strip + `rules/*.mdc` + `user-preferences.mdc`; step 5 (`~/.cursor` + `cursor-cloud` guard): `skills/`; step 6 (`~/.grok` guard): `config.toml` `[compat.cursor] = false` | Pure extract (with resolver) |
| 7 | `scripts/setup-user-antigravity.sh/.ps1` | Option AGY-Direct (`~/.gemini/config` dir-guarded): legacy `plugins/aitools/` cleanup, `~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}` | Pure extract |
| 8 | `scripts/setup-user-mcp.sh/.ps1` | Reconciles user-scope MCP servers for Claude Code (`~/.claude.json`) and Antigravity (`~/.gemini/config/mcp_config.json`, 3-state plugin guard; creates `~/.gemini/config` if `agy` is on `PATH`) | Pure extract |
| 9 | `scripts/setup-cursor-ide-mcp.sh/.ps1` | Merges managed MCP servers into `~/.cursor/mcp.json` (**unconditionally creates `~/.cursor/`**, which causes Order 12 `setup-user-hooks` and subsequent runs to treat `~/.cursor/` as present) | Copy + inline lib |
| 10 | `scripts/setup-user-skills.sh/.ps1` | FD-9 fallback only: emits `OK "skills" "n/a (fanned out)"` when `~/.aitools/skills` exists; dev path keeps reverse discovery excluding retired skill names (MDM skips reverse discovery) | Extract + embed (fallback only) |
| 11 | `scripts/setup-user-settings.sh/.ps1` | Field-level bidirectional sync of `~/.claude/settings.json` (except `hooks`) with dotprofile `profile.json` | Pure extract (with resolver) |
| 12 | `scripts/setup-user-hooks.sh/.ps1` | `Q-HAK-4` fail-fast (exits 1 if `deploy-harness` absent): invokes `~/.aitools/bin/register-hooks.py` for native hook configs, the OpenCode `plugin-ts` package (when `~/.config/opencode` exists), and `.deployed-harnesses.json`; Codex, Grok TUI and Gemini CLI only when named | Pure extract |

The two CLIs themselves are installed earlier by `aitools install`:
`scripts/setup-codex.sh/.ps1` (Step 16b) and `scripts/setup-opencode.sh/.ps1`
(Step 16c). `build-deploy.sh` copies both with the library inlined.

## 5. Cross-Harness Compatibility, Dedup Guards, and Operations

### Dedup and Single-Owner Guards

- **Grok Build `[compat.cursor] = false` fleet defaults & skill roots:**
  `setup-user-cursor` step 6 merges five managed booleans (`rules`, `agents`,
  `skills`, `hooks`, `mcps` all `false`) plus any `profile.json` `grok.config`
  overrides into `${GROK_HOME:-~/.grok}/config.toml` via
  `toml_config_merge()` in `scripts/aitools-lib.sh` / `Invoke-TomlConfigMerge`
  in `scripts/aitools-lib.ps1`. Leaving `[compat.claude]` at default `true`
  gives Grok Build single-sourced rules (`~/.claude/rules/*.md`), instructions
  (`~/.claude/CLAUDE.md`), hooks (`~/.claude/settings.json`), MCP
  (`~/.claude.json`), and skills (`~/.agents/skills/` natively, beside
  `~/.claude/skills/`; how a name found in both resolves is not recorded in
  `/tool-ops`, unverified) with zero Cursor double-loading.
- **P-2 `cursor-cloud` skill gate (RFI `e7bd-17`):**
  `setup-user-cursor` step 5 requires **both** `~/.cursor` present **and**
  `is_cursor_cloud()` (`scripts/aitools-lib.sh`). `is_cursor_cloud()` is true
  on **Linux only** (`AITOOLS_ENVIRONMENT="cursor-cloud"` or Linux Unix socket
  `${CURSOR_AGENT_SOCKET:-/run/cursor/api.sock}`; clamped to `"local"` on macOS
  and Windows). On Windows, `Test-CursorCloud` (`scripts/aitools-lib.ps1`) is
  clamped `$false`, so `setup-user-cursor.ps1` emits
  `OK "cursor skills" "n/a (uses ~/.agents/skills)"` when
  `%USERPROFILE%\.cursor` exists (and `OK "cursor skills" "n/a (not installed)"`
  when absent). Local workstations keep strictly two skill roots
  (`~/.claude/skills/` and `~/.agents/skills/`). Only Hosted Cursor Cloud VMs
  sync `~/.cursor/skills/` (ignoring `~/.agents/skills/`), so `cursor-cloud`
  populates `~/.cursor/skills/` via `setup-user-cursor` (or fallback
  `setup-user-skills`).
- **Antigravity `skills.json` `"exclude"` collision guard (RFI `e7bd-28`):**
  Antigravity namespaces plugin skills as `<plugin>:<skill>` and does not
  deduplicate them against `~/.agents/skills/`. `setup-user-antigravity` step 5
  inspects `~/.gemini/config/config.json` read-only via the 3-state plugin
  guard, intersects enabled non-aitools plugin skills (such as the 7
  `chrome-devtools-plugin` skills) with non-retired `~/.aitools/skills/`, and
  writes anchored `"/.agents/skills/<skill>"` entries into
  `~/.gemini/config/skills.json` `"exclude"` (omitting `"entries"` per RFI
  `e7bd-15`).
- **OpenCode V2 global isolation:** `setup-user-opencode` step 1 deploys
  `~/.config/opencode/AGENTS.md` from `USER.md`; a global `AGENTS.md` there
  stops OpenCode V2 falling back to `~/.claude/CLAUDE.md`
  (`reference/tool-ops-opencode.md`). Step 2 read-then-merges `opencode.json`:
  it keeps `"~/.aitools/rules/*.md"` in `"instructions"` and strips stale
  `.claude/rules` entries (`~/.claude/rules/*.md`, `.claude/rules/*.md`,
  `./.claude/rules/*.md`, and the same three without `/*.md`), so no
  repo-scope rule loads globally. It writes only `$schema` (new file) and
  `instructions`, preserves every other key, and warns without deleting
  anything when V1 keys (`plugin`, `permission`, `tools`) or a shadowing
  `~/.opencode/opencode.json` / `opencode.jsonc` exist. Invalid JSON is an
  error unless `--force` / `-Force` (backup kept).
- **Codex single instruction file:** `setup-user-codex` step 1 compiles
  `USER.md` and every non-retired staged rule into one `~/.codex/AGENTS.md`,
  checks `<= 65,536` UTF-8 bytes before and after the write (rolling back on a
  violation), and warns when `~/.codex/AGENTS.override.md` exists, because
  Codex gives that file precedence. Step 2 merges
  `project_doc_max_bytes = 65536` and `[features] multi_agent = true` plus
  `profile.json` `codex.config` into `~/.codex/config.toml` through
  `toml_config_merge()` / `Invoke-TomlConfigMerge`, leaving `[hooks.state]`
  and every other user key in place.
- **Hook registration tiers (`scripts/register-hooks.py`):** with
  `--harnesses auto`, `_detect_target_harnesses()` selects Claude Code always,
  and Antigravity, Cursor, and OpenCode when their config directory exists;
  Codex, Grok TUI, and Gemini CLI register only when named. For OpenCode,
  `_register_plugin_ts()` writes the generated `index.ts` and `package.json`
  into `~/.config/opencode/plugins/aitools/`. It never creates
  `~/.config/opencode`, never edits `opencode.json(c)`, refuses a symlinked
  plugin directory, rejects plugin code that contains `spawnSync` or lacks
  `Plugin.define`, and backs an existing plugin directory up to
  `~/.aitools/backups/opencode-plugin/` (5 kept). OpenCode `pre_tool_use`
  guards run in `observe` (`.claude/rules/hook-rollout.md`).
- **Single deployed reference store & user-scope boundary:**
  `~/.aitools/reference/` is the only deployed copy of `reference/*.md`; skills
  pair skill-relative `references/*.md` with deployed `~/.aitools/reference/`
  paths. Every `shared/skills/*/SKILL.md` stays `< 20,000 B`
  (`tests/skills/test-skill-size.sh`), preserving a `4 KB` safety margin under
  Antigravity's `24,000 B` preloaded skill body cap. User-scope files defer to
  whichever active repository contract is present (D-DEL6) without hardcoding
  repo-specific `.claude/rules/` or checkout paths.
- **Hermetic presence-guard checks (`agents_skills_applicable()` in
  `scripts/aitools-lib.sh` / `Test-AgentsSkillsApplicable` in
  `scripts/aitools-lib.ps1`):**
  Checks strictly filesystem directories (`~/.gemini/config`, `~/.cursor`,
  `${GROK_HOME:-~/.grok}`, `${CODEX_HOME:-~/.codex}`,
  `${OPENCODE_CONFIG_DIR:-~/.config/opencode}`, or `~/.agents` itself) with no
  `PATH` probes, keeping isolated-`HOME` tests hermetic.

### Environment Overrides, Standalone Runs, and Post-Deploy Reloads

- **Key environment-variable overrides (for custom roots and isolated tests):**
  `AITOOLS_ANTIGRAVITY_CONFIG_DIR`, `GROK_HOME`, `CODEX_HOME`,
  `OPENCODE_CONFIG_DIR`, `AITOOLS_ENVIRONMENT` (`local`, `claude-code-web`,
  `cursor-cloud`), `AITOOLS_USER_REPO_PATH`, `AITOOLS_PROFILE_FILE`,
  `AITOOLS_LOG_DIR`, `AITOOLS_DRY_RUN=1`, and `AITOOLS_FORCE=1`.
- **Standalone / out-of-order execution (if run before `deploy-harness`):**
  - `setup-user-claude`, `setup-user-agents`, `setup-user-cursor`, and
    `setup-user-antigravity` emit `OK ... "n/a (no harness rules|skills)"` (or
    `"n/a (no staged instructions)"`) and skip fan-out cleanly.
  - `setup-user-opencode` and `setup-user-codex` report
    `"n/a (no staged instructions)"` for `AGENTS.md` (Codex only when no rule
    is staged either) and still run their config step: the `opencode.json`
    merge and the `config.toml` merge.
  - `setup-user-skills` activates its FD-9 fallback and deploys `SKILL.md`
    directly from `shared/skills/`.
  - `setup-user-hooks` fails fast (`ERROR`, exit `1`) per `Q-HAK-4` without
    modifying any native hook config.
- **Post-deploy reload / restart behavior by harness:**
  - **Antigravity:** live-reloads `~/.gemini/config/AGENTS.md` and
    `~/.gemini/config/rules/*.md` into `<user_rules>` on the next turn with
    zero app restart.
  - **Claude Code:** picks up updated `CLAUDE.md`, `rules/*.md`, and `skills/`
    on new sessions; hooks in `~/.claude/settings.json` hot-reload.
  - **Cursor IDE:** picks up `.mdc` rules automatically; restart Cursor IDE
    after `~/.cursor/mcp.json` edits.
  - **Grok Build 2.x:** quit all TUI windows to restart the daemon after
    `config.toml` changes; reload hooks interactively via `/hooks` then `r`.
  - **Codex CLI:** after `setup-user-hooks` creates or updates
    `~/.codex/hooks.json`, run `/hooks` in Codex to review and trust the new
    config (`register-hooks.py` prints this reminder).
  - **OpenCode V2:** one shared background server serves the CLI, TUI, and
    Desktop app; its restart rules are in `reference/tool-ops-opencode.md`.

## 6. Forbidden Global Paths and Common Mistakes

### Forbidden Global Paths (Never Create or Populate)

Violating the letter of these path prohibitions breaks cross-harness isolation
or triggers silent double-loading.

| Forbidden Path (POSIX) | Forbidden Path (Windows) | Why Forbidden | Correct Replacement |
| --- | --- | --- | --- |
| `~/.agents/rules/` | `%USERPROFILE%\.agents\rules\` | 0 of 5 harnesses read global rules here; silently ignored everywhere | `~/.claude/rules/`, `~/.gemini/config/rules/`, `~/.cursor/rules/`, `~/.codex/AGENTS.md`, `opencode.json` (Windows: `%USERPROFILE%\...`) |
| `~/.agents/AGENTS.md` | `%USERPROFILE%\.agents\AGENTS.md` | 0 of 5 harnesses read global instructions here; silently ignored | `~/.claude/CLAUDE.md`, `~/.gemini/config/AGENTS.md`, `~/.cursor/rules/user-preferences.mdc`, `~/.codex/AGENTS.md`, `~/.config/opencode/AGENTS.md` |
| `~/.codex/skills/` | `%USERPROFILE%\.codex\skills\` | Deprecated root still scanned with path-only dedup -> duplicate Codex UI entries alongside `~/.agents/skills/` plus Cursor IDE third-party skill scan (leave Codex's built-in `.system/` dir untouched) | `~/.agents/skills/` (`%USERPROFILE%\.agents\skills\`) via `setup-user-agents` |
| `~/.codex/rules/*.rules` *(for Markdown)* | `%USERPROFILE%\.codex\rules\*.rules` | Starlark `prefix_rule(...)` command execpolicy ONLY; Markdown behavioral rules placed here are ignored | Inline Markdown rules in `~/.codex/AGENTS.md` (`%USERPROFILE%\.codex\AGENTS.md`) |
| `~/.opencode/` | `%USERPROFILE%\.opencode\` | Unexcluded ancestor-walk project root; OpenCode V2 fails to skip it, silently overriding `~/.config/opencode/` for every repo under `~/repos/*` | `~/.config/opencode/` (`$OPENCODE_CONFIG_DIR`; Windows `%USERPROFILE%\.config\opencode\` `# UNVERIFIED`) |
| `~/.config/opencode/skills/` | `%USERPROFILE%\.config\opencode\skills\` | A second OpenCode skill root beside `~/.agents/skills/`; `setup-user-opencode` never creates it | `~/.agents/skills/` (`%USERPROFILE%\.agents\skills\`) via `setup-user-agents` |
| `~/.cursor/AGENTS.md` | `%USERPROFILE%\.cursor\AGENTS.md` | Ignored by Cursor IDE; ingested by Grok Build as bloated legacy relay text | `~/.cursor/rules/user-preferences.mdc` (strip zombie relay section via `setup-user-cursor` step 4a) |
| `~/.cursor/skills/` *(local workstations)* | `%USERPROFILE%\.cursor\skills\` | Redundant local third skill root; local Cursor reads `~/.agents/skills/` natively (`~/.cursor/skills/` is strictly `cursor-cloud` VM ONLY) | `~/.agents/skills/` locally; `~/.cursor/skills/` in `cursor-cloud` only |
| `~/.grok/{AGENTS.md,rules/,skills/}` | `%USERPROFILE%\.grok\{AGENTS.md,rules\,skills\}` | Duplicates `~/.claude/*` and `~/.agents/skills/` inside Grok Build (and Cursor IDE scans `~/.grok/skills/` undocumentedly) | Manage `~/.grok/config.toml` ONLY (`[compat.cursor] = false`) |
| `~/AGENTS.md`, `~/CLAUDE.md`, `~/GEMINI.md` | `%USERPROFILE%\AGENTS.md`, `%USERPROFILE%\CLAUDE.md`, `%USERPROFILE%\GEMINI.md` | Home-root ancestor-walk footguns inherited across every repo under home in Cursor IDE and OpenCode V2 | Harness-native global config directories above |
| `~/.gemini/GEMINI.md`, `~/.gemini/AGENTS.md`, `~/.gemini/config/GEMINI.md` | `%USERPROFILE%\.gemini\GEMINI.md`, `%USERPROFILE%\.gemini\AGENTS.md`, `%USERPROFILE%\.gemini\config\GEMINI.md` | Cumulative `<RULE[user_global]>` collision paths; writing any of these alongside `~/.gemini/config/AGENTS.md` double-injects user instructions in Antigravity | Single Antigravity instruction file: `~/.gemini/config/AGENTS.md` (RFI `e7bd-15`) |
| `~/.gemini/skills/`, `~/.gemini/antigravity-cli/skills/` | `%USERPROFILE%\.gemini\skills\`, `%USERPROFILE%\.gemini\antigravity-cli\skills\` | CLI-only roots ignored by Antigravity App, overriding `~/.agents/skills/` and ignoring `exclude` -> App-vs-CLI skill divergence | `~/.agents/skills/` + `~/.gemini/config/skills.json` `"exclude"` |
| `~/.gemini/config/plugins/aitools/`, `~/.aitools/antigravity/` | `%USERPROFILE%\.gemini\config\plugins\aitools\`, `%USERPROFILE%\.aitools\antigravity\` | Retired under Option AGY-Direct; plugin skills `<plugin>:<skill>` double-load against `~/.agents/skills/` and duplicate rules double-inject | Native `~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}` |

### Common Mistakes and Fixes

| Mistake / Failure Symptom | Root Cause | Concrete Fix |
| --- | --- | --- |
| Adding `trigger: always_on`, `globs:`, or `alwaysApply: true` to `shared/rules/*.md` | Pollutes pure Markdown source across Claude Code, Cursor, OpenCode, and fails `scripts/check-rule-metadata.py` | Keep `shared/rules/*.md` frontmatter-free; let `antigravity_rule_from_md()` / `ConvertTo-AntigravityRule` (`scripts/aitools-lib.sh/.ps1`) and `cursor_rule_from_md()` / `ConvertTo-CursorRule` (`scripts/setup-user-cursor.sh/.ps1`) inject harness frontmatter on fan-out |
| New rule, skill, or reference doc is skipped by `deploy-harness` | `deploy-harness` deploys git-tracked files only (`git ls-files`) | Stage new files with `git add` before running `deploy-harness` |
| Antigravity silently drops a new file in `~/.gemini/config/rules/` | Plain `*.md` without `trigger: always_on` frontmatter is silently ignored by Antigravity | Always deploy via `setup-user-antigravity` (`_agy_rule_has_always_on` / `Test-AgyRuleHasAlwaysOn` post-write check catches missing frontmatter) |
| Antigravity demotes rules to path pointers or truncates a file | Single file `>= 24,000 B` or aggregate always-on rules + `AGENTS.md` exceeds 20,000-token `defaultRulesBudget` | Keep every rule and `USER.md` `< 24,000 B` and aggregate deployed total `<= 60,000 B` advisory threshold |
| `setup-user-hooks` exits `1` on a fresh machine | `Q-HAK-4` fail-fast ordering: `~/.aitools/hooks/` or `~/.aitools/bin/register-hooks.py` is absent | Run `deploy-harness` before `setup-user-hooks` (locked Phase E order) |
| Backing up a retired Antigravity rule inside `~/.gemini/config/rules/` | Antigravity scans the directory and risks loading stray rule backups | `setup-user-antigravity` writes retired-rule backups outside `rules/` to `~/.aitools/backups/antigravity-rules/` (`%USERPROFILE%\.aitools\backups\antigravity-rules\`) |
| Editing `~/.gemini/config/config.json` from a setup script | Violates read-only safety rule and risks corrupting Antigravity runtime settings | Inspect `config.json` read-only via `antigravity_enabled_plugin_info()` / `Get-AntigravityEnabledPluginInfo` (`scripts/aitools-lib.sh/.ps1`); write excludes only to `~/.gemini/config/skills.json` |
| Putting `.claude/rules/*.md` in `~/.config/opencode/opencode.json` | Leaks project-scope rules unconditionally (ignoring `paths:`) across every repo | Keep `"~/.aitools/rules/*.md"` as the only aitools entry in global `opencode.json` `"instructions"`; `setup-user-opencode` strips `.claude/rules` entries on its next run |
| Splitting `deploy_scripts` or `$deployScripts` across multiple lines | Breaks the self-reload detector in `scripts/aitools` / `scripts/aitools.ps1` | Keep `deploy_scripts="..."` and `$deployScripts = @(...)` on a single line |
| Running `deploy-harness` or `build-deploy.sh` against real `HOME` in tests | Mutates live user configs and dotprofile `deploy/` tree | Always isolate `HOME` / `USERPROFILE` (and `$env:AITOOLS_LOG_DIR` on Windows) under `.scratch/session-<id>/` or OS temp |

## 7. Agent Relay Channel and `aitools-bootstrap.md` Retirement Summary

### Agent Relay Channel Retirement

Commander Jose ordered full Agent Relay Channel retirement on 2026-12-29:

- **Removed repo artifacts:**
  `scripts/sync-relay-to-cursor-agents.py`, <!-- path-ref: ignore -->
  `scripts/relay-outbound-prompt.sh/.ps1`, <!-- path-ref: ignore -->
  `tests/relay-outbound/test-relay-outbound.sh/.ps1`, <!-- path-ref: ignore -->
  `.aitools/channel/relay.md`, and the `run_relay_sync` / `Invoke-RelaySync`
  helpers. Child-process log relays (`run_child_relayed` /
  `Invoke-ChildRelayed`) are unrelated and remain active.
- **Endpoint migration:** `setup-user-cursor` step 4a matches line-start
  `## Agent relay channel` or `*Canonical source: .aitools/channel/relay.md`
  (with optional backticks) in `~/.cursor/AGENTS.md`, writes a byte-verified
  `.bak.<UTC>` backup, strips from the marker to EOF, deletes the file only
  when empty, and preserves any user-authored content above the marker
  untouched.

### Bootstrap Rule and Antigravity Plugin Retirement (Option AGY-Direct)

Commander RFIs `e7bd-14`, `e7bd-15`, and `e7bd-28` retired both
`shared/antigravity/rules/aitools-bootstrap.md` and <!-- path-ref: ignore -->
`shared/antigravity/plugin.json` in favor of native <!-- path-ref: ignore -->
`~/.gemini/config/` delivery:

- **Why retirement succeeded:** Wave 1 rule trimming reduced the six Always-On
  rules plus `USER.md` to ~41 KB deployed (~9.9k-11.3k tokens, well under the
  20,000-token `defaultRulesBudget`, with every file well below `24,000 B`).
  Native `<user_rules>` auto-loads at Turn 0, survives `/compact`, and inherits
  into `self`, `research`, and `run_workflow` subagents with zero `read_file`
  loops.
- **Endpoint migration:** `deploy-harness` step 5c backs up and removes legacy
  `~/.aitools/antigravity/` to `~/.aitools/antigravity.bak.<UTC>/`.
  `setup-user-antigravity` step 1 backs up recognizable
  `~/.gemini/config/plugins/aitools/` outside `plugins/` to
  `~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/` before removal
  (keeping unrecognized directories or symlinks with `WARN + ACTION`).
- **Roadmap scope:** Standalone Antigravity IDE support and future
  multi-harness plugin packaging sit on the roadmap; `setup-user-antigravity`
  omits `"entries"` from `skills.json` and writes `~/.gemini/config/AGENTS.md`
  only (RFI `e7bd-15`).

### User-Scope Skill Retirements and Relocations

- `aitool-continue` retired from `shared/skills/` (RFI `e7bd-20`), also
  eliminating its `> 24,000 B` Antigravity truncation defect.
- `tool-adopt` relocated from `shared/skills/` to project scope
  `.claude/skills/tool-adopt/` (RFI `e7bd-19`).
- `setup-user-skills` excludes retired skill names (`aitool-continue`,
  `aitool-eval`, `aitool-ops`, `tool-adopt`) from reverse-discovery adoption.

## 8. Verification Commands (macOS/Linux and Windows)

Always isolate `HOME` / `USERPROFILE` (and `HOME` plus `AITOOLS_LOG_DIR` in
PowerShell) to a fresh absolute temporary directory outside `.scratch/` (or a
fresh unique absolute subdirectory inside `.scratch/session-<id>/` left in
place without deleting scratch) during agent verification; avoid running
`deploy-harness`, `setup-user-*`, or `build-deploy.sh` against the real `HOME`.
For multi-line bash checks, save the script inside your session scratch
directory (per `/scratch`) and invoke it with
`bash <scratch>/verify.sh < /dev/null` so simple-command standing orders stay
green.

### 8.1 Isolated Temp-`HOME` Auto-Deploy Proof (`deploy-harness`)

Verifies that `deploy-harness` auto-deploys `reference/deploy-harness-fanout.md`
to `~/.aitools/reference/deploy-harness-fanout.md` and stages
`instructions/USER.md`, `rules/`, `skills/`, and `hooks/`, then runs the
OpenCode and Codex fan-outs into empty config directories under the same
temporary `HOME` (expected: `AGENTS.md` and `opencode.json` under
`.config/opencode/`, `AGENTS.md` and `config.toml` under `.codex/`).

macOS / Linux (save to `.scratch/session-<id>/verify-fanout.sh` and run with
`bash`; uses an absolute OS-temp `HOME` cleaned via `trap`, never deleting
files inside `.scratch/`):

```bash
#!/usr/bin/env bash
set -euo pipefail
TMP_HOME="$(mktemp -d)"
trap 'rm -rf "$TMP_HOME"' EXIT
HOME="$TMP_HOME" bash scripts/deploy-harness.sh --force --skip-config < /dev/null
test -f "$TMP_HOME/.aitools/reference/deploy-harness-fanout.md"
diff -q reference/deploy-harness-fanout.md "$TMP_HOME/.aitools/reference/deploy-harness-fanout.md"
ls -1 "$TMP_HOME/.aitools/rules" "$TMP_HOME/.aitools/instructions"
export OPENCODE_CONFIG_DIR="$TMP_HOME/.config/opencode" CODEX_HOME="$TMP_HOME/.codex"
mkdir -p "$OPENCODE_CONFIG_DIR" "$CODEX_HOME"
HOME="$TMP_HOME" bash scripts/setup-user-opencode.sh --force < /dev/null
HOME="$TMP_HOME" bash scripts/setup-user-codex.sh --force < /dev/null
ls -1 "$TMP_HOME/.config/opencode" "$TMP_HOME/.codex"
wc -c "$TMP_HOME/.codex/AGENTS.md"
```

Windows (PowerShell — isolates `$env:USERPROFILE`, `$env:HOME`, and
`$env:AITOOLS_LOG_DIR` to an absolute OS-temp path so `Initialize-Logging`
never writes to real `$HOME\.aitools\logs`, and points
`$env:OPENCODE_CONFIG_DIR` and `$env:CODEX_HOME` into it; the bash script does
the same with `export`, so an override set in your shell cannot redirect the
run to a real config directory):

```powershell
$origUserProfile = $env:USERPROFILE
$origHome = $env:HOME
$origLogDir = $env:AITOOLS_LOG_DIR
$origOpencodeDir = $env:OPENCODE_CONFIG_DIR
$origCodexHome = $env:CODEX_HOME
$tmpHome = Join-Path ([IO.Path]::GetTempPath()) ("ait-fanout-verify-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmpHome | Out-Null
try {
    $env:USERPROFILE = $tmpHome
    $env:HOME = $tmpHome
    $env:AITOOLS_LOG_DIR = Join-Path $tmpHome ".aitools\logs"
    pwsh -NoProfile -File scripts/deploy-harness.ps1 -Force -SkipConfig
    Test-Path (Join-Path $tmpHome ".aitools\reference\deploy-harness-fanout.md")
    (Get-FileHash reference/deploy-harness-fanout.md).Hash -eq (Get-FileHash (Join-Path $tmpHome ".aitools\reference\deploy-harness-fanout.md")).Hash
    Get-ChildItem (Join-Path $tmpHome ".aitools\rules"), (Join-Path $tmpHome ".aitools\instructions")
    # Codex and OpenCode Windows paths are # UNVERIFIED
    $env:OPENCODE_CONFIG_DIR = Join-Path $tmpHome ".config\opencode"
    $env:CODEX_HOME = Join-Path $tmpHome ".codex"
    New-Item -ItemType Directory -Force -Path $env:OPENCODE_CONFIG_DIR, $env:CODEX_HOME | Out-Null
    pwsh -NoProfile -File scripts/setup-user-opencode.ps1 -Force
    pwsh -NoProfile -File scripts/setup-user-codex.ps1 -Force
    Get-ChildItem $env:OPENCODE_CONFIG_DIR, $env:CODEX_HOME
    (Get-Item (Join-Path $env:CODEX_HOME "AGENTS.md")).Length
} finally {
    if ($null -eq $origOpencodeDir) { Remove-Item Env:OPENCODE_CONFIG_DIR -ErrorAction SilentlyContinue } else { $env:OPENCODE_CONFIG_DIR = $origOpencodeDir }
    if ($null -eq $origCodexHome) { Remove-Item Env:CODEX_HOME -ErrorAction SilentlyContinue } else { $env:CODEX_HOME = $origCodexHome }
    $env:USERPROFILE = $origUserProfile
    if ($null -eq $origHome) { Remove-Item Env:HOME -ErrorAction SilentlyContinue } else { $env:HOME = $origHome }
    if ($null -eq $origLogDir) { Remove-Item Env:AITOOLS_LOG_DIR -ErrorAction SilentlyContinue } else { $env:AITOOLS_LOG_DIR = $origLogDir }
    Remove-Item -Recurse -Force $tmpHome -ErrorAction SilentlyContinue
}
```

### 8.2 Read-Only Live User-Scope Health and Forbidden-Paths Audit

Checks deployed targets, confirms forbidden global paths are absent (ignoring
Codex's built-in `~/.codex/skills/.system/`), guards optional harness checks
gracefully, inspects Antigravity byte budgets and `trigger: always_on` headers,
inspects `skills.json` (absent on `absent-clean` machines) and
`${GROK_HOME:-~/.grok}/config.toml`, and reports the Codex and OpenCode
targets when those harnesses are present (it prints only the `rules` lines of
`opencode.json`, never the whole file).

macOS / Linux (save to `.scratch/session-<id>/audit-fanout.sh` and run with
`bash`):

```bash
#!/usr/bin/env bash
set -euo pipefail

# 1. Confirm deployed reference and (when present) universal skills hub
ls -la ~/.aitools/reference/deploy-harness-fanout.md
if [ -d ~/.agents/skills ]; then ls -la ~/.agents/skills/; else printf 'INFO: ~/.agents/skills absent (no consumer installed)\n'; fi

# 2. Confirm zero forbidden global paths exist (expect "CLEAN" for every path)
GROK_DIR="${GROK_HOME:-$HOME/.grok}"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
for p in ~/.agents/rules ~/.agents/AGENTS.md ~/.opencode ~/.cursor/AGENTS.md ~/AGENTS.md ~/CLAUDE.md ~/GEMINI.md ~/.gemini/GEMINI.md ~/.gemini/AGENTS.md ~/.gemini/config/GEMINI.md ~/.gemini/skills ~/.gemini/antigravity-cli/skills ~/.gemini/config/plugins/aitools ~/.aitools/antigravity "$GROK_DIR/AGENTS.md" "$GROK_DIR/rules" "$GROK_DIR/skills"; do
    if [ -e "$p" ]; then printf 'PRESENT (check): %s\n' "$p"; else printf 'CLEAN: %s\n' "$p"; fi
done
if [ -d "$CODEX_DIR/skills" ]; then
    extra=$(find "$CODEX_DIR/skills" -mindepth 1 -maxdepth 1 ! -name '.system')
    if [ -n "$extra" ]; then printf 'PRESENT (check %s non-.system):\n%s\n' "$CODEX_DIR/skills" "$extra"; else printf 'CLEAN: %s (only .system)\n' "$CODEX_DIR/skills"; fi
else
    printf 'CLEAN: %s\n' "$CODEX_DIR/skills"
fi

# 3. Inspect Antigravity AGENTS.md + rules/*.md byte sizes and trigger headers
if [ -d ~/.gemini/config ]; then
    if [ -f ~/.gemini/config/AGENTS.md ]; then wc -c ~/.gemini/config/AGENTS.md; else printf 'INFO: ~/.gemini/config/AGENTS.md absent\n'; fi
    if [ -d ~/.gemini/config/rules ]; then
        shopt -s nullglob
        agy_rules=(~/.gemini/config/rules/*.md)
        if [ "${#agy_rules[@]}" -gt 0 ]; then
            wc -c "${agy_rules[@]}"
            head -n 3 "${agy_rules[@]}"
        else
            printf 'INFO: no rules/*.md deployed under ~/.gemini/config/rules\n'
        fi
    fi
    if [ -f ~/.gemini/config/skills.json ]; then cat ~/.gemini/config/skills.json; else printf 'INFO: skills.json absent (absent-clean: zero colliding plugins)\n'; fi
fi

# 4. Inspect Grok Build [compat.cursor]
GROK_CFG="$GROK_DIR/config.toml"
if [ -f "$GROK_CFG" ]; then cat "$GROK_CFG"; fi

# 5. Inspect Codex and OpenCode targets (when present)
if [ -f "$CODEX_DIR/AGENTS.md" ]; then wc -c "$CODEX_DIR/AGENTS.md"; fi
if [ -e "$CODEX_DIR/AGENTS.override.md" ]; then printf 'PRESENT (shadows AGENTS.md): %s\n' "$CODEX_DIR/AGENTS.override.md"; fi
OC_DIR="${OPENCODE_CONFIG_DIR:-$HOME/.config/opencode}"
if [ -d "$OC_DIR" ]; then
    if [ -f "$OC_DIR/AGENTS.md" ]; then wc -c "$OC_DIR/AGENTS.md"; fi
    if [ -f "$OC_DIR/opencode.json" ]; then
        grep -n 'rules' "$OC_DIR/opencode.json" || printf 'CHECK: no rules entry in opencode.json\n'
    fi
    if [ -d "$OC_DIR/plugins/aitools" ]; then ls -1 "$OC_DIR/plugins/aitools"; else printf 'INFO: no aitools plugin package in %s\n' "$OC_DIR/plugins"; fi
    if [ -e "$OC_DIR/skills" ]; then printf 'PRESENT (check): %s\n' "$OC_DIR/skills"; fi
fi
```

Windows (PowerShell — Antigravity, Grok Build, Codex, and OpenCode Windows
paths, and the `.agents\skills` hub, are `# UNVERIFIED`):

```powershell
# 1. Confirm deployed reference and (when present) universal skills hub
Get-Item "$env:USERPROFILE\.aitools\reference\deploy-harness-fanout.md"
if (Test-Path -LiteralPath "$env:USERPROFILE\.agents\skills") {
    Get-ChildItem "$env:USERPROFILE\.agents\skills"
} else {
    Write-Output "INFO: %USERPROFILE%\.agents\skills absent (no consumer installed)"
}

# 2. Confirm zero forbidden global paths exist (expect "CLEAN" for every path)
$grokDir = if ($env:GROK_HOME) { $env:GROK_HOME } else { "$env:USERPROFILE\.grok" }
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { "$env:USERPROFILE\.codex" }
$forbidden = @(
    "$env:USERPROFILE\.agents\rules",
    "$env:USERPROFILE\.agents\AGENTS.md",
    "$env:USERPROFILE\.opencode",
    "$env:USERPROFILE\.cursor\AGENTS.md",
    "$env:USERPROFILE\AGENTS.md",
    "$env:USERPROFILE\CLAUDE.md",
    "$env:USERPROFILE\GEMINI.md",
    "$env:USERPROFILE\.gemini\GEMINI.md",
    "$env:USERPROFILE\.gemini\AGENTS.md",
    "$env:USERPROFILE\.gemini\config\GEMINI.md",
    "$env:USERPROFILE\.gemini\skills",
    "$env:USERPROFILE\.gemini\antigravity-cli\skills",
    "$env:USERPROFILE\.gemini\config\plugins\aitools",
    "$env:USERPROFILE\.aitools\antigravity",
    (Join-Path $grokDir "AGENTS.md"),
    (Join-Path $grokDir "rules"),
    (Join-Path $grokDir "skills")
)
foreach ($p in $forbidden) {
    if (Test-Path -LiteralPath $p) { Write-Output "PRESENT (check): $p" } else { Write-Output "CLEAN: $p" }
}
$codexSkills = Join-Path $codexDir "skills"
if (Test-Path -LiteralPath $codexSkills) {
    $extra = Get-ChildItem -Force $codexSkills | Where-Object { $_.Name -ne ".system" }
    if ($extra) { Write-Output "PRESENT (check $codexSkills non-.system): $($extra.Name -join ', ')" } else { Write-Output "CLEAN: $codexSkills (only .system)" }
} else {
    Write-Output "CLEAN: $codexSkills"
}

# 3. Inspect Antigravity AGENTS.md + rules\*.md and skills.json (# UNVERIFIED)
if (Test-Path -LiteralPath "$env:USERPROFILE\.gemini\config") {
    if (Test-Path -LiteralPath "$env:USERPROFILE\.gemini\config\AGENTS.md") {
        Get-Item "$env:USERPROFILE\.gemini\config\AGENTS.md" | Select-Object Name, Length
    } else {
        Write-Output "INFO: AGENTS.md absent under %USERPROFILE%\.gemini\config"
    }
    $agyRules = @(Get-ChildItem "$env:USERPROFILE\.gemini\config\rules\*.md" -ErrorAction SilentlyContinue)
    if ($agyRules.Count -gt 0) {
        $agyRules | Select-Object Name, Length
        $agyRules | ForEach-Object { $_.Name; Get-Content -TotalCount 3 $_.FullName }
    } else {
        Write-Output "INFO: no rules\*.md deployed under %USERPROFILE%\.gemini\config\rules"
    }
    if (Test-Path -LiteralPath "$env:USERPROFILE\.gemini\config\skills.json") {
        Get-Content "$env:USERPROFILE\.gemini\config\skills.json"
    } else {
        Write-Output "INFO: skills.json absent (absent-clean: zero colliding plugins)"
    }
}

# 4. Inspect Grok Build config.toml
if (Test-Path -LiteralPath (Join-Path $grokDir "config.toml")) {
    Get-Content (Join-Path $grokDir "config.toml")
}

# 5. Inspect Codex and OpenCode targets (# UNVERIFIED on Windows)
if (Test-Path -LiteralPath (Join-Path $codexDir "AGENTS.md")) {
    Get-Item (Join-Path $codexDir "AGENTS.md") | Select-Object Name, Length
}
if (Test-Path -LiteralPath (Join-Path $codexDir "AGENTS.override.md")) {
    Write-Output "PRESENT (shadows AGENTS.md): $(Join-Path $codexDir 'AGENTS.override.md')"
}
$ocDir = if ($env:OPENCODE_CONFIG_DIR) { $env:OPENCODE_CONFIG_DIR } else { "$env:USERPROFILE\.config\opencode" }
if (Test-Path -LiteralPath $ocDir) {
    if (Test-Path -LiteralPath (Join-Path $ocDir "AGENTS.md")) {
        Get-Item (Join-Path $ocDir "AGENTS.md") | Select-Object Name, Length
    }
    if (Test-Path -LiteralPath (Join-Path $ocDir "opencode.json")) {
        $ruleLines = Select-String -Path (Join-Path $ocDir "opencode.json") -Pattern "rules"
        if ($ruleLines) { $ruleLines } else { Write-Output "CHECK: no rules entry in opencode.json" }
    }
    if (Test-Path -LiteralPath (Join-Path $ocDir "plugins\aitools")) {
        Get-ChildItem (Join-Path $ocDir "plugins\aitools") | Select-Object Name
    } else {
        Write-Output "INFO: no aitools plugin package in $(Join-Path $ocDir 'plugins')"
    }
    if (Test-Path -LiteralPath (Join-Path $ocDir "skills")) {
        Write-Output "PRESENT (check): $(Join-Path $ocDir 'skills')"
    }
}
```

### 8.3 Repository Documentation, Metadata, and Size Checks

Expected result of the first command: `0 error(s)` and exit `0`.
`--base origin/main` lints only the Markdown files the branch changes, and
`--dupes` raises `DUPE001` (an error, exit `1`) for every prose sentence of 12
or more words in those files that also appears in another Markdown file, even
an older sentence the branch did not write. A `DUPE001` on lines the branch
did not change is a finding on that older text: fix it, or name it in the PR
body. (On PR #284 the command exited `1` on 7 such older duplicates in the
rules and `CLAUDE.md`; on a branch that changes only this reference it exits
`0`.)

macOS / Linux (bash):

```bash
python3 scripts/check-markdown.py --base origin/main --check-intent --dupes
python3 scripts/check-path-refs.py
python3 scripts/check-rule-metadata.py --root .
bash tests/skills/test-skill-size.sh
```

Windows (PowerShell — `tests/skills/test-skill-size.sh` is POSIX-only and runs
in macOS/Linux CI; the `Get-ChildItem` check below mirrors its 20,000 B gate):

```powershell
python scripts/check-markdown.py --base origin/main --check-intent --dupes
python scripts/check-path-refs.py
python scripts/check-rule-metadata.py --root .
Get-ChildItem shared\skills\*\SKILL.md | Where-Object { $_.Length -ge 20000 }
```

## 9. Cross-References

Deployed paths below live under `~/.aitools/reference/` on macOS/Linux and
`%USERPROFILE%\.aitools\reference\` on Windows; repo paths resolve from the
`aitools` clone:

- One-page repo and harness overview: `reference/aitools.md`
  (`~/.aitools/reference/aitools.md`)
- Harness component definitions and onboarding: `reference/harness.md`
  (`~/.aitools/reference/harness.md`)
- Generated state manifests and retirement mechanics:
  `reference/artifact-manifests.md` (`~/.aitools/reference/artifact-manifests.md`)
- Managed context rendering and adopt filters: `reference/managed-context.md`
  (`~/.aitools/reference/managed-context.md`)
- Managed file review menus, backups, and state machine:
  `reference/managed-file-deployment.md`
  (`~/.aitools/reference/managed-file-deployment.md`)
- JSON/TOML configuration and MCP reconciliation:
  `reference/managed-configuration.md`
  (`~/.aitools/reference/managed-configuration.md`)
- Rule and skill anatomy and scopes: `reference/rules.md`, `reference/skills.md`
  (`~/.aitools/reference/rules.md`, `~/.aitools/reference/skills.md`)
- Per-harness verified operational references:
  `reference/tool-ops-claude-code.md`, `reference/tool-ops-antigravity.md`,
  `reference/tool-ops-grok-build.md`, `reference/tool-ops-codex.md`,
  `reference/tool-ops-opencode.md`
- Hook wire contracts and the generated capability matrix:
  `reference/hook-spec-template.md`, `reference/harness-matrix.md`
- Supported platforms, environments, and Windows notes:
  `reference/cross-platform-detail.md`
- Dotprofile and machine-profile resolution: `reference/user-repo.md`
- Delivery path equivalence (`dev`, `MDM`, `package`):
  `.claude/rules/deploy-paths.md`
- Governed registries (accessed through skills only): `/tool-registry`,
  `/tool-ops`
