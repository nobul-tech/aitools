# Skills

## Intent

### Purpose

Serve as the single reference for harness skills: what a skill is (the
governed process, loaded on demand, and the sole access gate to governed
data), the rule / skill / reference / registry layering as it applies to
skills, skill directory anatomy, deployment scopes and loading across Claude
Code, Cursor / Grok Build, Antigravity, Codex, and OpenCode, the fan-out
pipeline (`deploy-harness` copies aitools `shared/skills` only ->
`~/.aitools/skills` -> `setup-user-claude` / `setup-user-agents` /
`cursor-cloud`-gated `setup-user-cursor` fan-out plus `setup-user-antigravity`'s
`skills.json` `"exclude"` collision guard), and the commander's decisions on
which skills reach user scope (S-7 and S-10: only `shared/skills` deploys;
`aitools` `.claude/skills` stays project scope and dotprofile `claude/skills`
is not deployed, with superseded S-1 and its measured cost preserved as
historical record).

### Scope

Consolidate and cite what the repository, plans, and harness documentation
say about skill anatomy, loading, placement, deployment, and cost; mark what
is open or unknown. Excludes the rules counterpart (`@reference/rules.md`),
the managed-file state machine (`@reference/managed-file-deployment.md`),
the internal content of individual skills, and code changes.

### Audience

Every agent writing, changing, or deploying a skill in any repository, and
reviewers of fan-out pull requests.

Version 1.0, 2026-10-27. Written by S3-FanoutImpl-Docs (FO-7 of
`@plans/skills-and-rules-fanout.md`) for Session Commander 10cf255a-c, from
research by S3-FanoutImpl-DocsScan. A version, not a draft (D-DEL5). The
intent above is new; it is listed for review in its PR (review-after,
D-DEL5, user rule `delegation.md`).

v1.1 (2026-11-06, Session Commander f500b663-7): S-7 supersedes S-1, S-2
and S-3: skills deploy from `shared/skills` only; sections 5.3, 6.1, 6.2 and
7 updated. The intent statement above was revised to name S-7 instead of
S-1 on the commander's order of 2026-11-07 ("please fix the intent blocks on
rules.md and skills.md").

v1.2 (2026-11-13, S3-Clean for Session Commander 90ea4d3e): removed the
references to the deleted `sources-of-truth.md` rule, `/audit` skill and
`artifact-harvesting.md` shared rule; `frameworks`, `glossary` and
`incident` are project skills (S-8, 3cebd24); sections 1, 3, 4, 5, 7, 8,
9 and 10 updated.

v1.3 (2026-12-10, mission baf2-8-grok-build-docs): the Cursor ops
reference is now `@reference/tool-ops-grok-build.md` (renamed; Grok Build
is the agent CLI, GB-1); the cross-reference follows. Sections 5.2 and
10: the "agent CLI does not read `~/.claude/skills/`" statements are scoped
to the Cursor CLI before the switch; Grok Build reads it in the main
session (F-3, F-10).

v1.4 (2026-12-11, mission 1d6c-32-w4-1-antigravity-plugin-refs): records S-9
(Antigravity plugin skills fan-out with dynamic 3-state enabled-plugin
collision guard, verbatim `chrome-devtools-mcp` `v1.16.0` vendored skills via
`scripts/sync-vendored-skills.sh` + non-colliding `chrome-devtools-aitools`
companion, and the `<20,000`-byte `SKILL.md` progressive-disclosure cap
enforced by `tests/skills/test-skill-size.sh`, citing `/delegate`'s `19,460` B
split + 5 `references/*.md`); adds section 5.3 (Antigravity skill loading and
`read_file` 800-line / 46,080-byte cap, renumbering placement to 5.4), section
4.6 (vendored upstream skills), and interpreter-prefixed skill scripts.

v1.5 (2026-12-29, mission M84dd-006-tests-and-repo-doc-refs-1): updates skill
counts (26 total: 21 shared, 5 project), moves `tool-adopt` to project scope
(RFI `e7bd-19`), records `aitool-continue` retirement (RFI `e7bd-20`) with zero
grandfathered size exceptions, and updates sections 4, 4.3, 5, 5.4, and 7.3.

v1.6 (2026-12-30, mission `M69a8-002` / `Me7bd-014`): relocates
`aitools`-repo delegation guidance into project skill `delegate-dev`
(`.claude/skills/delegate-dev/SKILL.md`, `RFI e7bd-19`), updates skill counts
(27 total: 21 shared, 6 project) and `/delegate` progressive-disclosure
references, migrates `## Intent` to heading shape, and fixes Markdown lint
(`MD013`, `MD040`, pure ASCII diagrams).

v1.7 (2026-12-30, Batches 1-3b): records S-10 (universal `~/.agents/skills/`
fan-out via `setup-user-agents.sh/.ps1` + `agents_skills_applicable` /
`Test-AgentsSkillsApplicable`; Option AGY-Direct retirement of
`plugins/aitools/` and `~/.gemini/config/skills.json` `"exclude"` with
anchored `"/.agents/skills/<skill-name>"` omitting `"entries"` per RFIs
`e7bd-14`, `e7bd-15`, `e7bd-28`; P-2 `cursor-cloud` gate for
`~/.cursor/skills/` per RFI `e7bd-17`; dead dotprofile `claude/skills/`
cleanup in `setup-user-claude` and `setup-user-skills`; `RETIRED_SKILL_NAMES`
expanded with `aitool-continue` and `tool-adopt`; new
`tests/agents/test-setup-user-agents.sh/.ps1` and renamed
`tests/antigravity/test-antigravity-fanout.sh/.ps1`).

v1.8 (2026-12-31, mission `Me238-001-cursor-skill-prune`): section 5.2
documents the local prune of old aitools copies in `~/.cursor/skills/` (RFI
`d8de-3`); section 10 corrects what RFI `e7bd-17` did there; 11
pre-existing `markdownlint-cli2` errors (`MD033` placeholders, one `MD018`
line start) fixed with code spans and a rewrap, wording unchanged.

v1.9 (2026-12-31, mission `Med21-002-refs-prune-logging`): section 6.3 adds
"Backup and removal", the step the retired prune, the collision cleanup and
the local prune share since PR #298 (rotation only after a verified copy, no
partial copy or empty backup directory after a failed backup, on Windows a
copy holding a link kept and ReadOnly files no obstacle); sections 5.2 and
6.3 point to it, and the collision skip-list bullet says no caller passes
the list and no test covers its cleanup. Section 6.2 names the local prune
and that step; section 10 says why the prunes cannot see `aitool-ops` and
`aitool-eval` (PR #291 review A5). The section 6.2 "Agents skills" row
gives the run order of PR #298 (after `setup-user-opencode` and
`setup-user-codex`; it said "right after `setup-user-claude`").

Every claim cites its source. "Built" means on `origin/main` (`40777f8`,
2026-10-29: FO-0..FO-6 merged in plan order as PRs 117, 120, 118, 119, 121,
124, 123 and 125); section 6.2 names the PR or batch that built each step.
Where nothing says, this file says "unknown".

## 1. Decisions

| ID | Decision | Date | By | Source |
|----|----------|------|----|--------|
| S-1 | **Superseded by S-7.** All project-scope rules **and skills** are deployed to user-scope Claude Code; the commander removes the duplicate project copies later. Cost accepted | 2026-10-26 | commander | `@plans/skills-and-rules-fanout.md` FD-1; `@reference/rules.md` R-4 |
| S-2 | **Sources superseded by S-7** (the fan-out itself is unchanged). `shared/skills`, the aitools `.claude/skills` and the dotprofile `claude/skills` are copied to `~/.aitools/skills/`, then fanned out the same way as rules; one `reference/skills.md` in the format of `reference/rules.md` | 2026-10-26 | commander | FD-3 (commander's words: "both shared/skills and project .claude/skills should be copied to ~/.aitools/skills/ and then a fan-out approach same as rules. same reference/skills.md file. same format."); `@reference/rules.md` R-7 |
| S-3 | **Source order superseded by S-7** (one source now; the rest stands). Skill conflicts: first source wins (`shared/`, then `.claude/`, then the dotprofile); each skipped duplicate is `log_error` + an ERROR row; a skills manifest records each skill's source; a user's own skill in `~/.claude/skills` or `~/.cursor/skills` is never overwritten or pruned unless the fan-out created it | 2026-10-26 | commander | FD-4 |
| S-4 | setup-user-skills stops deploying once `~/.aitools/skills` exists; it keeps reverse discovery and stays the fallback deployer | 2026-10-26 | S3-FanoutImpl (orchestrator), listed for the commander | FD-9, plan section 8 Q4 |
| S-5 | Whole skill directories (every tracked file), not SKILL.md only; Cursor gets no adopt | 2026-10-26 | S3-FanoutImpl, suggested answers taken | plan section 8 Q2, Q3 |
| S-6 | **Partly reversed by S-8** (`frameworks`, `glossary`, `incident` are project skills again). SD-8 (extended): 7 governance skills (`tool-ops`, `tool-eval`, `tool-registry`, `harvest`, `incident`, `glossary`, `frameworks`) move from `.claude/skills/` to `shared/skills/` | 2026-10-21 | commander | `SC-mission-packet.md` section 6; re-landed by MERGE-ALL as PR 128 (main `72c94c3`: the seven moved, `audit` and `governed-data` stay in `.claude/skills/`) and PR 129 (main `a63ad2d`: the `/aitool-ops` and `/aitool-eval` reference cards and their rules retired) |
| S-7 | Roll back to `shared/` only: deploy-harness copies only `shared/skills` (and `shared/rules`, `@reference/rules.md` R-8) into `~/.aitools`. aitools `.claude/skills` is project scope (Claude Code loads it inside the aitools repo); the dotprofile `claude/skills` is not a harness source. Skills a previous run deployed from those sources (manifest `aitools` / `dotprofile`) are retired, and the fan-outs remove their copies | 2026-11-06 | commander | Session f500b663-7: "we need to roll that back so that only the skills/rules in the shared/ directory get copied over" |
| S-8 | `frameworks`, `glossary` and `incident` move from `shared/skills/` to `.claude/skills/` (project scope); the next deploy-harness run retires them from user scope | 2026-11-13 | commander | commit 3cebd24 (the commander made the move; recorded in the S3-Clean mission prompt, Session Commander 90ea4d3e) |
| S-9 | **Antigravity plugin-dir target superseded by S-10** (vendored sync & size budget stand). Dynamic 3-state enabled-plugin collision guard; 7 upstream `chrome-devtools-mcp` `v1.16.0` MCP skills vendored verbatim via `scripts/sync-vendored-skills.sh` alongside the non-colliding `chrome-devtools-aitools` companion skill; `SKILL.md` files enforce `<20,000`-byte progressive-disclosure budget (`tests/skills/test-skill-size.sh`) | 2026-12-11 | commander | RFIs `1d6c-3`, `1d6c-9`, `1d6c-23`, `1d6c-24`, `1d6c-25`; PR #213 (`v0.84.0`), PR #216 (`v0.87.0`), PR #222 (`v0.92.0`) |
| S-10 | **Universal `~/.agents/skills/` + Option AGY-Direct + P-2 `cursor-cloud` gate:** `scripts/setup-user-agents.sh/.ps1` (presence-guarded via `agents_skills_applicable` / `Test-AgentsSkillsApplicable`) fans non-retired `~/.aitools/skills/*` into `~/.agents/skills/` (never creating `~/.agents/rules/` or `~/.agents/AGENTS.md`); Antigravity retires `plugins/aitools/` and reconciles `~/.gemini/config/skills.json` `"exclude"` with anchored `"/.agents/skills/<skill-name>"` (for enabled non-aitools plugin skills colliding with non-retired `~/.aitools/skills/`; omitting `"entries"`); `setup-user-cursor` step 5 and `setup-user-skills` fallback gate `~/.cursor/skills/` strictly to `is_cursor_cloud` / `Test-CursorCloud` (`n/a (uses ~/.agents/skills)` on local machines); dead dotprofile `claude/skills/` deploy branches removed; `RETIRED_SKILL_NAMES` adds `aitool-continue` and `tool-adopt` | 2026-12-30 | commander | RFIs `e7bd-14`, `e7bd-15`, `e7bd-17`, `e7bd-28` |

S-1's measured cost (section 7) no longer applies under S-7.

## 2. What a skill is

A skill **holds the process**. It is a directory with a `SKILL.md` whose
body is loaded only when the skill is used; until then only its name and
description are in context (section 5). It is:

- the **governed process** a rule points to with its trigger directive
  ("Rules govern and enforce process; skills implement it",
  `@reference/framework-three-layer-governance.md` "Rule-skill governance");
- the **only access to governed data**: "a loaded skill IS the capability"
  (`@reference/framework-governed-data-access.md`; `@.claude/rules/governed-data-access.md`).
  Rules and references name the skill, never the JSON path.

What a skill is not:

- Not the rule. The rule states WHEN; the skill does not need to restate
  the governing principle (`@reference/rules.md` section 2).
- Not the reference. Long rationale and history belong in `reference/`;
  Claude Code's own guidance is "Keep the body itself concise. Once a skill
  loads, its content stays in context across turns, so every line is a
  recurring token cost" (code.claude.com/docs/en/skills).
- Not data. A skill reads a registry; it does not embed one (the retired
  **reference-card pattern**, section 4.5, embedded a dated snapshot on
  purpose).

## 3. The layering, seen from the skill

| Layer | Holds | Loaded | Source |
|-------|-------|--------|--------|
| Rule | Intent, principle, directives, trigger directive "When to invoke `/<skill>`" | Always (or on `paths:` match) | `@reference/rules.md` section 3 |
| Skill | Governed process, menus, checklists; the gate to governed data | Description always (unless `disable-model-invocation`), body on invocation | this file |
| Reference | Detail, rationale | When read | `@.claude/rules/documentation-standards.md` |
| Registry | Structured data (governed) | Through its skill only | `@.claude/rules/frameworks.md` "Three-layer registry pattern" |

Rules lacking a skill trigger directive leave a governance gap, and skills
lacking a corresponding rule trigger remain ungoverned process
(`@reference/framework-three-layer-governance.md` "Rule-skill governance").
A skill created for a framework comes with its trigger directive and a
detection hook spec (`@reference/framework-adoption.md` step 7). Naming
convention for registry skills: write `/<singular>`, read `/<plural>`
(`@reference/framework-three-layer-governance.md` "Registry Convention").

## 4. Anatomy of a skill

Built from the 22 skills on `origin/main` (20 in `shared/skills/`, 2 in
`.claude/skills/`; `git ls-tree origin/main shared/skills/ .claude/skills/`,
`40777f8`; the skill set is the same as at `add7a09`). After 3cebd24: 21
skills (17 in `shared/skills/`, 4 in `.claude/skills/`; `audit` deleted).
Current: **27 skills** — **21** in `shared/skills/` (13 aitools-authored, 1
companion `chrome-devtools-aitools`, and 7 vendored upstream
`chrome-devtools-mcp` `v1.16.0` skills) and **6** in `.claude/skills/`
(`delegate-dev`, `frameworks`, `glossary`, `governed-data`, `incident`,
`tool-adopt`), following the 2026-12-29 retirement of `aitool-continue` (RFI
`e7bd-20`), relocation of `tool-adopt` to project scope (RFI `e7bd-19`), and
creation of `delegate-dev` from retired `/delegate` `references/aitools-repo.md`
(RFI `e7bd-19`; post-PR-#222 `main` had 27 skills: 23 shared, 4 project).

### 4.1 Directory

```text
<name>/
|-- SKILL.md                    required (<20,000 bytes; progressive disclosure)
|-- references/                 optional: harness-specific or deep detail (e.g. delegate/references/*.md)
+-- tests/                      optional: expected-behaviors.md
```

- The directory name is the skill name. Every harness skill today has a
  frontmatter `name:` equal to its directory name. Cursor requires that:
  "Lowercase letters, numbers, and hyphens only. Must match the parent
  folder name" (cursor.com/docs/skills, "Frontmatter fields"). Claude Code
  takes `name` or the directory name as the command
  (code.claude.com/docs/en/skills "How a skill gets its command name").
- Reserved names: `synced` (Claude Code keeps claude.ai skills in
  `~/.claude/skills/synced/` and skips an authored skill of that name) and
  `anthropic-skills*` (does not load outside a plugin)
  (code.claude.com/docs/en/skills "Choose where skills load"). Never start a
  name with `.` and never include `.bak.`: deploy-harness does not deploy
  such a directory and the manifest rejects the name (`@reference/harness.md`
  "Skills manifest and retired skills").
- Name unique across `shared/skills/`, `.claude/skills/`, and the dotprofile
  `claude/skills/` (case-insensitive): duplicates are caught by pre-commit
  Step 21 (`scripts/check-skill-levels.py`), not `deploy-harness` (which has
  read `shared/skills/` only since S-7; `@reference/harness.md` "Conflict
  handling").
- Every tracked file in the directory is deployed (S-5): to
  `~/.aitools/skills` by deploy-harness, and from there to the tools by the
  fan-out (section 6). Untracked files and `*.bak.*` names are never
  deployed.

### 4.2 Frontmatter

```yaml
---
name: <name>
description: <when to use it, starting with "Use when"; triggers only>
---
```

| Field | Claude Code | Cursor | Antigravity | Harness use |
|-------|-------------|--------|-------------|-------------|
| `name` | optional (directory name otherwise) | required, = folder name | required, matches folder name | always set |
| `description` | recommended; with `when_to_use` truncated at 1,536 characters in the listing | required | required; surfaced in `<skills>` listing | always set; the cost driver (section 7) |
| `disable-model-invocation` | `true`: description not in context, user-invoked only | same | not used | none today |
| `paths` | globs | globs ("the skill is only surfaced when the agent" works on matching files) | not used | none today |
| `allowed-tools`, `context`, `model`, `effort`, `hooks`, ... | Claude Code extensions | not listed | not used | none today |

Sources: code.claude.com/docs/en/skills "Frontmatter reference" and the
invocation table ("Description always in context, full skill loads when
invoked" / "Description not in context" for `disable-model-invocation:
true`); cursor.com/docs/skills "Frontmatter fields" (both read with
chrome-devtools, 2026-10-27).

### 4.3 Body

In the order the approved skills use (exemplars: `/glossary`,
`/intent-writing`, `/delegate`, `/scratch`):

1. `## Intent` with `### Purpose`, `### Scope`, and `### Audience`
   subheadings. Changed as a version and reviewed after, like every
   intent statement (D-DEL5, user rule `delegation.md`). Shape:
   `/intent-writing` and `shared/skills/intent-writing/references/shape.md`.
2. When to use it (mirrors the rule's trigger directive; the rule is the
   authority).
3. The process: numbered steps, menus, checklists, required fields.
4. Cross-references: rules by `@path`, skills by `/name`.

A shared skill is deployed to user scope, so it is read in any repo: write aitools
paths as "aitools `<path>`" or say the skill works only inside aitools
(section 7.3; same convention as shared rules, `@reference/rules.md`
section 4).

**Progressive-disclosure `<20,000`-byte `SKILL.md` budget.** Every
`shared/skills/*/SKILL.md` is guarded to stay under **20,000 bytes** by
`tests/skills/test-skill-size.sh` (CI-wired on macOS and Linux). Staying under
20 KB avoids both Claude Code's 20,000-character post-compaction skill
truncation and Antigravity's 46,080-byte / 800-line `read_file` partial-read
cap. Heavy or harness-specific material splits into `references/*.md` beside
`SKILL.md`: `shared/skills/delegate/SKILL.md` (`v3.0`, PR #216) dropped from
51.6 KB to **19,460 bytes** by splitting heavy sections into `references/*.md`;
today it ships 5 user-scope references
(`shared/skills/delegate/references/{antigravity,claude-code,grok-build,prompt-skeleton,shipping}.md`)
after `shipping.md` landed in `v3.7` and `aitools`-repo guidance relocated to
project skill `.claude/skills/delegate-dev/SKILL.md` under `RFI e7bd-19`.
`aitool-continue` was retired (2026-12-29, RFI `e7bd-20`); every
`shared/skills/*/SKILL.md` enforces `< 20,000 B` in
`tests/skills/test-skill-size.sh` with zero grandfathered exceptions.
`handoff` is under the 20,000-byte budget; harness support, tests, quality
criteria, and the accepting-agent walkthrough live in
`reference/handoff-reference.md`.

**Interpreter-prefixed skill scripts.** Whenever a skill instructs an agent to
run a bundled or repo script, invoke it through its explicit interpreter
(`bash scripts/foo.sh`, `python3 scripts/foo.py`,
`pwsh -NoProfile -File scripts/foo.ps1`), never bare `./foo.sh`. Packagers,
Windows checkouts, and plugin installers can strip `+x`, so interpreter
prefixes keep skills portable across every harness and platform.

### 4.4 Expected-behaviour tests (`<name>/tests/`)

Six skills carry one: `incident` (project) and `tool-ops`, `delegate`,
`investigate`, `optimize-plan`, `planning` (shared). A shared skill's tests
are deployed with it (S-5). Its format and who runs it: unknown (no rule or
reference governs it; see section 10).

### 4.5 Reference-card pattern (retired)

Until PR 129 two shared skills, `/aitool-ops` and `/aitool-eval`, embedded a
read-only, dated snapshot of project knowledge for use outside aitools
("Derived", "Read-only", "Self-contained", "Staleness-aware"), each with a
project trigger rule that said which skill to use in which repo. PR 129
retired both cards and both rules: `/tool-ops` and `/tool-eval` are user
level since PR 128 (`shared/skills/`) and each says where its repo paths
resolve ("Where the files live"; `@.claude/rules/documentation-standards.md`
"Skill placement", "Governed data"). No skill uses the pattern today.

### 4.6 Vendored upstream skills (`scripts/sync-vendored-skills.sh`)

Third-party upstream skills are pinned in `scripts/vendored-skills.json` and
synced verbatim into `shared/skills/` by `scripts/sync-vendored-skills.sh`
(PR #213, `v0.84.0`):

- **Pinned source (`chrome-devtools-mcp` `v1.16.0`)**: tag
  `chrome-devtools-mcp-v1.16.0` from `ChromeDevTools/chrome-devtools-mcp`
  syncs all **7** MCP skills verbatim (`a11y-debugging`, `chrome-devtools`,
  `cookie-debugging`, `debug-optimize-lcp`, `inspect-in-devtools`,
  `memory-leak-debugging`, `troubleshooting`), excluding `chrome-devtools-cli`
  (which requires a separate global CLI install; RFI `1d6c-24`).
- **Non-colliding companion skill (`chrome-devtools-aitools`)**: Never edit
  files inside vendored upstream skill directories — `sync-vendored-skills.sh`
  overwrites manifest-listed directories verbatim and `--check` flags drift.
  All `aitools`-specific overrides (`--isolated`, D-CHR2, `--pageIdRouting`
  `pageId` discipline, accordion/FAQ expansion, raw `.md`/`llms.txt`
  shortcuts, and Antigravity's `filePath` workspace-root constraint) live in
  `shared/skills/chrome-devtools-aitools/SKILL.md`, which never collides with
  upstream or Marketplace plugin skill names.

## 5. Scopes and loading

Scope modifiers compose with the base artifact `skill` (`/glossary` skill;
`@reference/framework-governed-vocabulary.md`):

| Scope | Where | What belongs there | Reaches the tools how |
|-------|-------|--------------------|-----------------------|
| shared skill | aitools `shared/skills/<name>/` | Harness process for every agent in every repo | deploy-harness → `~/.aitools/skills` → fan-out (section 6) |
| project skill | `.claude/skills/<name>/` in a repo | What is meaningful only inside that repo (aitools: `delegate-dev`, `frameworks`, `glossary`, `governed-data`, `incident`, `tool-adopt`) | Loaded by Claude Code from the repo; read via `read_file` in Antigravity; not deployed (S-7) |
| dotprofile skill | `<userRepoPath>/claude/skills/<name>/` | The user's own skills | Not deployed by the harness (S-7) |
| user skill | `~/.claude/skills/<name>/`, `~/.agents/skills/<name>/`, `~/.cursor/skills/<name>/` (`cursor-cloud` only) | Deployed copies (universal `~/.agents/skills/` for Antigravity, Cursor, Grok Build, Codex, OpenCode; Antigravity guards plugin collisions via `~/.gemini/config/skills.json` `"exclude"`), plus user-created and third-party skills | -- (the target) |

### 5.1 Claude Code

From code.claude.com/docs/en/skills (read with chrome-devtools, 2026-10-27,
Claude Code 2.1.309; recorded as `@reference/tool-ops-claude-code.md`
item #29):

- **Locations**: enterprise (managed settings), personal
  `~/.claude/skills/<name>/SKILL.md` ("All your projects on this machine,
  but not Cowork or cloud sessions"), project `.claude/skills/<name>/SKILL.md`
  (the start directory and every parent up to the repository root), nested
  `<subdir>/.claude/skills/` (loaded once Claude works on files there),
  `--add-dir` directories, plugins, claude.ai account (synced into
  `~/.claude/skills/synced/`).
- **Same name**: "Enterprise over personal, and personal over project. With
  deploy in both ~/.claude/skills/ and the project's .claude/skills/,
  /deploy runs the personal one." Since 2026-11-06 a project skill has no
  user-level copy (one name, one place), so inside aitools it runs from the
  project copy in the session's working directory: observed at 2.1.325
  (Windows, 2026-11-14), a delegate working in a worktree loaded
  `frameworks` from the main checkout (`@reference/tool-ops-claude-code.md`
  item #5). A same-named personal skill would still win.
- **In context**: "skill descriptions are loaded into context so Claude
  knows what's available, but full skill content only loads when invoked";
  `disable-model-invocation: true` keeps the description out too.
- **Live changes**: Claude Code picks up added, edited or removed skills in
  the running session; "Live change detection covers SKILL.md text only". A
  fan-out run during a session changes that session's skills.
- **Symlinks**: "a `<skill-name>` entry in the enterprise, personal, or
  project location can be a symlink to a directory elsewhere on disk";
  Claude Code loads it once even if several locations point at it. (The
  firecrawl skills in `~/.claude/skills/` on this Mac are symlinks into
  `~/.agents/skills/`: the fan-out keeps them, section 6.3.)
- **Worktrees**: in a linked worktree, project skills are searched up to the
  worktree root; on 2.1.277+ a worktree without `.claude/skills` at its
  root loads the main checkout's project skills.
- **Sub-agents**: "Subagents with preloaded skills work differently: the
  full skill content is injected at startup." Which skill descriptions a
  general-purpose sub-agent sees: unknown (not stated on the page).
  Delegation prompts name the skills to invoke (user rule `delegation.md`,
  element 3).

### 5.2 Cursor

From cursor.com/docs/skills (read with chrome-devtools, 2026-10-27):

- **Locations**: project
  `.agents/skills/`, `.cursor/skills/` <!-- path-ref: ignore -->;
  user `~/.agents/skills/`, `~/.cursor/skills/`. "For compatibility, Cursor
  also loads skills from Claude and Codex directories: `.claude/skills/`,
  `.codex/skills/`, `~/.claude/skills/`, and `~/.codex/skills/`." The page
  does not say whether this covers the agent CLI as well as the IDE;
  `@reference/cursor-practices.md` "Rule Sources (Agent CLI)" said the
  Cursor CLI before its switch to Grok Build does not read
  `~/.claude/skills/` (date of that check unknown). Unknown for that CLI.
  Grok Build, the agent CLI since 2026-12-10, lists `~/.claude/skills` and
  `~/.agents/skills` in the main session's skills block; a subagent gets no
  skills list (`plans/grok-build-context-management.md` F-3, F-10).
- **Discovery**: "Cursor walks the skills root recursively and picks up any
  SKILL.md it finds"; nested project skills are scoped to their directory.
  So a backup kept inside a skills root would load as a skill: the fan-out
  keeps its backups beside the root (section 6.3).
- **Local vs Cloud (`cursor-cloud` gate, RFI `e7bd-17`)**: On local machines
  (macOS, Linux, Windows), Cursor IDE/CLI and Grok Build load universal
  `~/.agents/skills/` natively (`setup-user-agents.sh/.ps1`). To keep a clean
  2-root layout (`~/.claude/skills/` + `~/.agents/skills/`) without local
  Cursor duplicates, `setup-user-cursor` step 5 gates `~/.cursor/skills/`
  strictly to `is_cursor_cloud` / `Test-CursorCloud` (`cursor-cloud` on
  Linux), emitting `OK "cursor skills" "n/a (uses ~/.agents/skills)"` on
  local machines (or `n/a (not installed)` when `~/.cursor` is absent). Grok
  Build also receives managed fleet defaults `[compat.cursor].skills = false`
  via `setup-user-cursor` step 6 (`~/.grok/config.toml`).
- **Local prune (RFI `d8de-3`)**: on local machines step 5 also backs up and
  removes the old aitools copies an earlier fan-out left in
  `~/.cursor/skills/` (`fanout_prune_local_skills` /
  `Invoke-LocalSkillsPrune`): a directory whose name is a harness or retired
  skill, when every file matches the harness copy or one of its `*.bak.*`
  backups, or the whole directory matches a `<name>.bak.*` backup directory.
  Backups go beside the root (`~/.cursor/skills.bak.<UTC>/`) through the
  step section 6.3 "Backup and removal" describes: the newest 5 kept and
  rotated only after a verified copy, no partial copy or empty backup
  directory left by a failed backup, and on Windows a copy holding a symlink
  or junction kept and ReadOnly files no obstacle. User skills and symlinks
  stay, and a changed copy stays with a warning and an ACTION row. Without
  `~/.aitools/skills` nothing is removed.
- **Cloud**: `~/.cursor/skills/` stays local unless "Sync Skills for Cloud
  Agents" is on; `~/.agents/skills/` never syncs. In `cursor-cloud`
  containers, `setup-user-cursor` step 5 (and the `setup-user-skills`
  fallback) fans harness skills into `~/.cursor/skills/` when `~/.cursor`
  exists.

### 5.3 Antigravity

Verified on Antigravity 2.0 (macOS, session `1d6c`;
`@reference/tool-ops-antigravity.md`):

- **Locations**: Antigravity does **not** auto-load `~/.claude/skills/` or
  `<repo>/.claude/skills/`. Under Option AGY-Direct (S-10; RFIs `e7bd-14`,
  `e7bd-15`, `e7bd-28`), Antigravity natively auto-loads universal
  `~/.agents/skills/<name>/SKILL.md` (fanned out by
  `scripts/setup-user-agents.sh` / `.ps1`) alongside Marketplace/local
  plugin skills under `~/.gemini/config/plugins/<plugin>/skills/` (name +
  description in `<skills>` at zero `<user_rules>` budget cost). The former
  `plugins/aitools/` local plugin is retired (`setup-user-antigravity` step 1
  backs it up outside `plugins/` to
  `~/.aitools/backups/antigravity-plugin-aitools.bak.<UTC>/` and removes it).
  Project `.claude/skills/` inside `aitools` remain read via `read_file`.
- **`read_file` 800-line / 46,080-byte cap**: Each `read_file` call in
  Antigravity returns at most **800 lines or 46,080 bytes** (`Partial read`).
  Whenever a file exceeds either limit, the agent MUST continue with
  `ByteOffset` / `StartLine` until EOF — never treat a partial read as
  complete. Keeping every `SKILL.md` under **20,000 bytes**
  (`tests/skills/test-skill-size.sh`, section 4.3) guarantees single-call
  full reads in Antigravity and avoids Claude Code's 20 KB post-compaction
  cut.
- **Dynamic 3-state enabled-plugin skill collision guard (`skills.json`
  `"exclude"`, RFIs `e7bd-15`, `e7bd-28`)**: Because all 21 shared skills
  (including the 7 vendored `chrome-devtools-mcp` skills) live in universal
  `~/.agents/skills/`, Antigravity Marketplace plugins (such as
  `chrome-devtools-plugin`) can ship colliding skill names.
  `setup-user-antigravity` step 5 calls `antigravity_enabled_plugin_info()`
  in `@scripts/aitools-lib.sh` / `Get-AntigravityEnabledPluginInfo` in
  `@scripts/aitools-lib.ps1` (read-only 3-state inspection of
  `~/.gemini/config/config.json` and installed plugins excluding `aitools`,
  with POSIX `python3` fallback when `node` is absent) and read-then-merges
  `~/.gemini/config/skills.json` `"exclude"` with anchored
  `"/.agents/skills/<skill-name>"` entries for enabled non-aitools plugin
  skills that collide with non-retired `~/.aitools/skills/`:
  - **Enabled** (e.g. `chrome-devtools-plugin` enabled): the 7 colliding
    upstream skill names are written to `"exclude"` as
    `"/.agents/skills/<name>"`, suppressing duplicate loads from
    `~/.agents/skills/` while `chrome-devtools-aitools` and all
    non-colliding skills load normally.
  - **Explicitly disabled or absent**: previously managed
    `"/.agents/skills/<name>"` excludes for those skills are removed so
    Antigravity loads all 7 vendored `v1.16.0` skills from
    `~/.agents/skills/`.
  - **Preservation & safety**: omits `"entries"` by default (RFI `e7bd-15`),
    preserves user keys (`entries`, `inherits`, custom excludes), refuses
    corrupt JSON without `--force`, and uses backup + atomic write +
    post-write validation with rollback on failure.
  - **Version-lag notice**: `antigravity_check_plugin_version_lag()` /
    `Test-AntigravityPluginVersionLag` (step 4) logs an informational notice
    if an enabled `chrome-devtools-plugin` is behind
    `scripts/vendored-skills.json` (read-only, never edits `config.json`).

### 5.4 Where a skill goes (placement)

`@.claude/rules/documentation-standards.md` "Skill placement": the source
directory decides whether the skill is deployed (S-7: only `shared/skills`
is). Shared: factual, project-agnostic, works in any repo (`tool-eval`,
`tool-ops`, `tool-registry` and `harvest` among them since PR 128). Project:
only what is meaningful solely inside the aitools working tree; loaded only
in aitools sessions, never deployed (`frameworks`, `glossary`, `incident`
since S-8, `governed-data`, and `tool-adopt` plus `delegate-dev` since
2026-12-29/30 [RFI `e7bd-19`]). Dotprofile `claude/skills`: not a harness
source. Names unique across the sources (pre-commit step 21).

## 6. Deployment

### 6.1 The pipeline

```text
aitools shared/skills/<name>/ -> deploy-harness -> ~/.aitools/skills/<name>/**
                                 (S-7: only src)   + .aitools-skills-manifest
                                                   +-- setup-user-claude      -> ~/.claude/skills/<name>/**
                                                   +-- setup-user-agents      -> ~/.agents/skills/<name>/**
                                                   |                             (Antigravity, Cursor, Grok, Codex, OpenCode)
                                                   +-- setup-user-cursor      -> ~/.cursor/skills/<name>/**
                                                   |                             (cursor-cloud ONLY; local uses ~/.agents/skills/)
                                                   `-- setup-user-antigravity -> ~/.gemini/config/skills.json "exclude"
                                                                                 (anchored "/.agents/skills/<name>" guard, S-10)
(fallback without ~/.aitools/skills: setup-user-skills, shared/skills/ SKILL.md only -> Claude, plus Cursor in cursor-cloud)
```

### 6.2 Built

| Step | Built | Where |
|------|-------|-------|
| deploy-harness fills `~/.aitools/skills` | `shared/skills` only (S-7; until 2026-11-06 also `.claude/skills` and the dotprofile `claude/skills`) → `~/.aitools/skills/<name>/**`, git-tracked files only; skill directories named `.*` or `*.bak.*` not deployed; manifest `~/.aitools/skills/.aitools-skills-manifest` (`# aitools skills manifest v1`, `<name><TAB>shared\|retired` written; `aitools` and `dotprofile` read from an older manifest and retired); retired skill directories copied by deploy-harness itself (`cp -R` to `<name>.bak.<UTC>/`, `diff -r -q`, then `rm -rf`; the newest 5 backups kept; an unremovable half copy renamed `<name>.bak.incomplete.<UTC>`; not `backup_dir`) and removed (`@reference/harness.md` "Skills manifest and retired skills") | `shared` and `.claude` sources: #88 (main); the rest: PR 119 (FO-2, main `fac2dbc`) |
| something runs deploy-harness | Installer Step 23 and first in `deploy_configs` | #106 (main), #236 |
| lib helpers | `skill_name_kind`, `read_harness_manifest` (rules and skills), `fanout_text_equal`, `fanout_dir_matches`, `backup_dir` result flags (a half-made backup discarded or renamed `<dir>.bak.incomplete.<UTC>`), tracker `removed` and `n/a (nothing to deploy)` when nothing was counted (sh and ps1); `agents_skills_applicable` / `Test-AgentsSkillsApplicable`, `is_cursor_cloud` / `Test-CursorCloud`, `antigravity_enabled_plugin_info` / `Get-AntigravityEnabledPluginInfo` (with POSIX `python3` fallback), and `antigravity_check_plugin_version_lag` / `Test-AntigravityPluginVersionLag`; the local prune `fanout_prune_local_skills` / `Invoke-LocalSkillsPrune` (section 5.2) and the backup-and-remove step it shares with the fan-out, `_fanout_backup_remove` / `Invoke-FanoutBackupRemove`, with `Remove-FanoutTree`, `Remove-FanoutOldDestBackups` and `Test-FanoutTreeHasReparse` on the `.ps1` side (section 6.3 "Backup and removal") | PR 118 (FO-1), PR #213, PR #222, Batches 1-3b; local prune: PR #291 (RFI `d8de-3`); shared step: PR #298 |
| lib fan-out | `fanout_harness_skills TOOL DEST AITOOLS_REPO DOTPROFILE [SKIP_SKILLS]` / `Invoke-HarnessSkillsFanout -ToolName -DestDir -AitoolsRepo -Dotprofile [-SkipSkills]` in `@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1` | PR 124 (FO-4, main `ba8ec2c`); `SKIP_SKILLS` collision guard: PR #222 |
| Claude Code skills | `setup-user-claude` calls `fanout_harness_skills "claude skills" "$CLAUDE_DIR/skills" "$RULES_AITOOLS_REPO" ""` in its `skills fan-out` span (extracted by `build-deploy.sh`): summary tool `claude skills`; adopt target `shared/skills/...` when the file exists and the script runs from a git checkout (dead dotprofile `claude/skills/` branch removed) | PR 124 (FO-4, main `ba8ec2c`), Batch 3b |
| Agents skills (universal) | `scripts/setup-user-agents.sh/.ps1` (pure-extract in `build-deploy.sh`; orchestrator order after `setup-user-opencode` and `setup-user-codex`, so a machine with only one of those CLIs has its config directory when this script looks for a consumer): presence-guarded via `agents_skills_applicable` / `Test-AgentsSkillsApplicable` (`~/.gemini/config`, `~/.cursor`, `${GROK_HOME:-~/.grok}`, `${CODEX_HOME:-~/.codex}`, `${OPENCODE_CONFIG_DIR:-~/.config/opencode}`, `~/.agents`; emits `n/a (not installed)` when absent); fans non-retired `~/.aitools/skills/*` into `~/.agents/skills/` ONLY (summary tool `agents skills`; never creates `~/.agents/rules/` or `~/.agents/AGENTS.md`) | Batch 1 (`setup-user-agents`) |
| Cursor skills | `setup-user-cursor` step 5: presence-guarded on `~/.cursor` (`n/a (not installed)` when absent) and gated strictly to `is_cursor_cloud` / `Test-CursorCloud` (`cursor-cloud` on Linux -> `fanout_harness_skills "cursor skills" "$CURSOR_DIR/skills" "" ""`, no adopt); local macOS/Linux/Windows emit `OK "cursor skills" "n/a (uses ~/.agents/skills)"` after the local prune (`fanout_prune_local_skills` / `Invoke-LocalSkillsPrune`) has backed up and removed the old aitools copies in `~/.cursor/skills/` (section 5.2) | PR 123 (FO-5), RFI `e7bd-17`; local prune: PR #291 (RFI `d8de-3`) |
| Antigravity skills (`skills.json`) | `setup-user-antigravity` step 5 (presence-guarded on `~/.gemini/config` — `%USERPROFILE%\.gemini\config` `# UNVERIFIED` on Windows; pure-extract in `build-deploy.sh`): inspects enabled non-aitools plugins (`EXCLUDE_PLUGIN=aitools`) via 3-state read-only `config.json.plugins` guard (POSIX `python3` fallback when `node` is absent), intersects with non-retired `~/.aitools/skills/`, and read-then-merges `~/.gemini/config/skills.json` `"exclude"` with anchored `"/.agents/skills/<skill-name>"` entries (omits `"entries"`, preserves user keys & custom excludes; summary tool `antigravity skills`) | Option AGY-Direct (RFIs `e7bd-14`, `e7bd-15`, `e7bd-28`) |
| Vendored upstream sync | `scripts/sync-vendored-skills.sh` + `scripts/vendored-skills.json` sync pinned `chrome-devtools-mcp` `v1.16.0` (7 MCP skills) verbatim without touching `chrome-devtools-aitools` | PR #213 (`v0.84.0`) |
| setup-user-skills | when `~/.aitools/skills` exists: `OK skills n/a (fanned out)`, no `claude skills` / `cursor skills` rows; reverse discovery kept, every name in `~/.aitools/skills` or its manifest (and every `*.bak.*` or hidden name) not user-created; otherwise fallback deploys from `shared/skills/` only (dead dotprofile `claude/skills/` deploy branch removed; `~/.cursor/skills/` gated to `cursor-cloud` when `~/.cursor` exists). `RETIRED_SKILL_NAMES` (`aitool-continue`, `aitool-eval`, `aitool-ops`, `tool-adopt`) are never offered for adoption. MDM: `deploy/setup-user-skills.*` carry the check | PR 125 (FO-6), Batch 3b |
| CI | every `tests/<dir>/test-*.sh` in CI, checked by a CI step; `tests/fanout-lib`, `tests/skills-fanout`, `tests/skills-legacy`, `tests/agents/test-setup-user-agents.sh/.ps1`, `tests/antigravity/test-antigravity-fanout.sh/.ps1`, `tests/skills/test-skill-size.sh` | PR 117 (FO-0), PR 118, PR 124, PR 125, Batches 1-3b |

### 6.3 Rules for deploying skills (`fanout_harness_skills`)

Contract: `@plans/skills-and-rules-fanout.md` section 3.4, as shipped in #124
and extended in Batches 1-3b:

- Each regular file under `~/.aitools/skills/<name>/` (recursive, `*.bak.*`
  names skipped) goes through `deploy_managed_file` / `Deploy-ManagedFile` to
  `DEST/<name>/<rel>`: one review menu, SOURCE is the source of truth
  (`@.claude/rules/managed-file-deployment.md`); the executable bit follows
  the harness copy (set and cleared; skipped on Windows).
- **Never overwrite what the fan-out does not own**: `DEST/<name>` that is a
  symlink or a plain file is not written (`log_warn`, tracker `preserved`,
  one ACTION row "`<Tool>` skills in `<DEST>` not updated (a symlink or a
  file, not a directory the fan-out owns): `<names>` -- move them aside to
  get the aitools copy"). Every directory in DEST that was not deployed this run
  (third-party skills, `synced`, the firecrawl symlinks) is `preserved`.
- **Retired skills**: for a name the skills manifest retires, `DEST/<name>`
  is removed only when `fanout_dir_matches` says every file in it matches
  `~/.aitools/skills/<name>` or one of its `.bak.*` backups. The copy is
  first backed up to `<DEST>.bak.<UTC>/<name>/` **beside** DEST, not inside
  it (Claude Code and Cursor would load a backup inside DEST as a skill),
  and the backup is verified; then tracker `removed` ("Backup and removal"
  below). Otherwise it is kept with a warning and an ACTION row "`<Tool>`
  still loads retired skills in `<DEST>`: `<names>` -- delete them unless you
  wrote them".
- **Backup and removal (PR #298)**: the retired prune, the collision cleanup
  below and the local prune of section 5.2 share one step,
  `_fanout_backup_remove` / `Invoke-FanoutBackupRemove`. It makes one
  `<DEST>.bak.<UTC>/` directory per run, on the first copy, and verifies
  each copy (`fanout_dir_matches` / `Test-FanoutDirMatches`) before it
  removes the original. The newest 5 `<DEST>.bak.<UTC>` directories are
  kept, and older ones are rotated out only after this run's first verified
  copy. A failed backup is one ERROR row ("Not removed: `<name>` (...)") and
  leaves no partial copy, nor an empty backup directory while the run holds
  no verified copy. On Windows a copy that holds a symlink or junction is
  never removed: `Test-FanoutTreeHasReparse` refuses it before the
  comparison, whose temporary copy would follow the link, and it is kept
  with the caller's warning. ReadOnly files are no obstacle there:
  `Remove-FanoutTree` clears the attribute on the files and directories
  inside a copy (never through a link) before it deletes the copy, and
  `Remove-FanoutOldDestBackups` uses it to rotate out an old backup that
  holds one. The `.sh` needed no change for either: `cp -R` copies a link as
  a link and `fanout_dir_matches` rejects it, and `rm -rf` removes a
  read-only file from a writable directory. A read-only subdirectory still
  blocks `rm -rf`: the backup stays and one ERROR row says the copy may be
  partly removed.
- **No manifest**: every skill fanned out, none retired, adopt not offered.
  Bad header: WARN + ACTION "Run aitools to rebuild ~/.aitools/skills and
  its manifest". Unreadable: ERROR `cannot read skills manifest`, fan-out
  continues.
- **No `~/.aitools/skills`**: info log only, **no row**, DEST untouched;
  `setup-user-skills` (the fallback, S-4) deploys from `shared/skills/` only
  (gating `~/.cursor/skills/` to `cursor-cloud` when `~/.cursor` exists) and
  owns the `claude skills` / `cursor skills` rows; `setup-user-agents`
  reports `OK "agents skills" "n/a (no harness skills)"`.
  `~/.aitools/skills` with no skill in it: `OK <tool> n/a (no harness
  skills)` (#124 contract change, review N2 of #125).
- **Binary files**: a file with a NUL byte or invalid UTF-8 is copied byte
  for byte with a backup and no review menu (`_fanout_copy_binary` /
  `Copy-FanoutBinary`), so a user's edit to such a file is overwritten on
  every run (the backup is kept). A binary file at a DEST path that is a
  symlink replaces the link with a regular file; text files are written
  through the link.
- **Reserved names**: a harness skill named `synced` or `anthropic-skills*`
  (case-insensitive) is never written and is a failed item ("Not fanned
  out: ... a reserved skills directory name ... -- rename the harness
  skill"); such a directory in DEST is never removed.
- **OS junk files** (`.DS_Store`, `Thumbs.db`, `desktop.ini`) in a deployed
  copy do not block the prune of a retired skill.
- **Directory backup**: `backup_dir DEST` runs once per non-dry run, but it
  copies nothing for a skills directory (its skip rule: no top-level
  `*.md`); each written file is still backed up by `deploy_managed_file`
  (`<file>.bak.<UTC>`) (#124 contract change 2).
- **Logging** (#124 commit 2fdcefb): on a failed `mkdir`, `cat`, `chmod`,
  `cp -R` or `rm -rf` the command's stderr is captured into the
  `log_error` reason (no raw console line); invalid manifest lines write the
  "Run aitools to rebuild ~/.aitools/skills and its manifest" ACTION row; a
  DEST that cannot be listed writes an ACTION row saying the retired skills
  were not checked (the preserved count is then unknown); a failed removal
  says the copy may be partly removed and where the backup is; a retired
  directory that is kept, or whose removal failed, is not also counted as
  preserved.
- **Collision skip-list (`SKIP_SKILLS` / `-SkipSkills`, PR #222)**: when a
  caller passes a newline-delimited list of skill names owned by another
  enabled plugin, matching harness skills are not deployed and unmodified
  prior copies are backed up beside DEST and removed (tracker `removed`,
  through "Backup and removal" above, in the same backup directory as the
  retired prune of the run), while user-modified copies are kept with a
  warning. No script passes the list today, and no test covers this
  cleanup. Under Option AGY-Direct (S-10),
  Antigravity loads universal `~/.agents/skills/` and excludes colliding
  enabled-plugin skills via `~/.gemini/config/skills.json` `"exclude"`
  instead of fanning into a plugin directory.
- **Return and abort**: the function returns 0; failures are `log_error` +
  an ERROR row counted by the caller's exit footer. `[x]abort` exits 2 from
  the library (no tool row); the runner's handling is
  `@reference/managed-file-deployment.md` "[x]abort".
- **Testing**: never run `aitools`, `setup-user-*`, `deploy-harness` or
  `build-deploy.sh` against the real `HOME` (`SC-mission-packet.md`
  section 5); the suites isolate `HOME` themselves.

## 7. Project skills at user scope (S-1; superseded by S-7)

**Superseded on 2026-11-06 (S-7).** Project skills are no longer deployed
to user scope. The first deploy-harness run after S-7 retires the `aitools`
and `dotprofile` skills from `~/.aitools/skills`, and the Claude and Cursor
fan-outs then back up and remove their copies. Inside aitools a project
skill now exists once (the checkout's `.claude/skills/`), so a branch that
edits it runs its own copy. The rest of this section is the record of S-1.

### 7.1 What changes

From PR 128 (S-6) to 3cebd24 the aitools `.claude/skills` held two skills,
`audit` (since deleted) and `governed-data`; the seven governance skills
that used to be project skills (`frameworks`, `glossary`, `harvest`,
`incident`, `tool-eval`, `tool-ops`, `tool-registry`) were in
`shared/skills/` and reached user scope as shared skills (S-8 moved
`frameworks`, `glossary` and `incident` back). With S-1 the two project
skills also reached `~/.claude/skills/` and `~/.cursor/skills/` and are
listed in every repo on the machine.

Inside aitools each of the two exists twice (project `.claude/skills/` and
user `~/.claude/skills/`) until the commander removes the project copies.
Claude Code runs the user copy ("personal over project",
code.claude.com/docs/en/skills), so on a branch or worktree that edits a
project skill, Claude Code runs the **old** copy until the next `aitools`
run (plan risk R2). Whether the listing then shows one entry or two:
unknown (the page names which one runs, not the listing).

### 7.2 Measured cost

Measured on `origin/main` `40777f8` (2026-10-29; the same skill set as
`add7a09`) with `skill-cost.pl` from S3-FanoutImpl-DocsScan (bytes of the
frontmatter `name` + `description` values; Claude Code puts the description,
capped at 1,536 characters, in context per skill; tokens estimated at 4 bytes
per token). This PR's `aitool-continue` edit changes only its body (the
whole-file column: 25,683 bytes here against 25,236 on main).

| Set | Skills | name + description | ~tokens | whole SKILL.md (loaded only when invoked) |
|-----|--------|--------------------|---------|-------------------------------------------|
| shared (already at user scope before the fan-out) | 20 | 6,061 B | ~1,500 | 216,034 B |
| aitools project, new at user scope | 2 | 510 B | ~130 | 8,453 B |
| of which `audit` (`disable-model-invocation: true`: not in context) | 1 | 258 B | -- | 4,398 B |
| **added to every session in every repo by S-1** (`governed-data`) | 1 | **252 B** | **~60** | -- |
| all harness skills | 22 | 6,571 B | ~1,640 | 224,487 B |

The table is the record at `40777f8`; `audit` was deleted in 3cebd24 and
`aitool-continue` was retired 2026-12-29 (not re-measured).

Compared with rules: S-1's rules half adds about 78 KB (~19.5k tokens)
every session (`@reference/rules.md` section 7); the skills half adds about
250 bytes (~60 tokens), because only descriptions load and only one
project skill is model-invocable. Before PR 128 the same decision cost about
1.7 KB (~440 tokens, 8 skills, measured at `42ed67e`). The largest
descriptions: `delegate` 619 B, `tool-adopt` 506 B, `tool-ops` 463 B,
`tool-eval` 447 B. No description is near the 1,536-character cap. Cursor's
cost: unknown (its docs do not say what is in context per skill; it may see
a skill from up to three locations, section 5.2).

### 7.3 Skills that cite repo-relative paths

A skill used outside aitools cannot open aitools `registries/`,
`reference/`, `plans/`, `scripts/` or `.claude/rules/` paths by a relative
path (plan risk R3). Counts of distinct such paths in each SKILL.md body
(`skill-cost.pl` at `40777f8`; a mention in prose counts, so this is an
upper bound of what breaks; the `audit` (3cebd24) and `aitool-continue`
(2026-12-29, RFI `e7bd-20`) rows are dropped since retirement, and the Source
column is today's):

| Skill | Source | Paths | Examples | Outside aitools |
|-------|--------|-------|----------|-----------------|
| governed-data | .claude | 5 | `.claude/rules/governed-data-access.md`, `scripts/check-pre-commit.sh/.ps1` | not loaded (project skill, S-7) |
| frameworks, glossary, incident | .claude (S-8) | 4-9 (range for these six skills together) | the registries, `reference/framework-*.md` | not loaded (project skill, S-7); their "Where the files live" sections are kept |
| tool-eval, tool-ops, tool-registry | shared (PR 128) | 4-9 (with the row above) | the registries, `reference/tool-ops-*.md`, `reference/evaluations/` | works: "Where the files live" resolves the paths in the clone named by `repoPath` (reads from `origin/main`), else the read-only `~/.aitools/registries/` copy |
| harvest | shared (PR 128) | 6 | harvesting governance (`reference/artifact-harvesting.md`), `scripts/check-*.sh` | partly (the harvesting folder is per repo; "Where the files live") |
| tool-adopt | .claude (RFI `e7bd-19`) | 19 | `.claude/rules/tool-lifecycle.md`, `reference/evaluations/` | not loaded (project skill, S-7) |
| delegate-dev | .claude (RFI `e7bd-19`) | -- | `.claude/rules/`, `scripts/check-*.sh/.ps1`, `reference/*.md` | not loaded (project skill, S-7) |
| handoff | shared | 6 | `plans/*/handoff-prompt.md`, `.aitools/channel/handoffs/`, `reference/handoff-reference.md` | relative to the current repo (by design) |
| intent-audit | shared | 9 | glossary and incidents registries | partly |
| delegate | shared | 8 | `.claude/rules/*.md`, `scripts/check-pre-commit.sh` | mostly prose pointers |
| investigate | shared | 4 | `reference/investigate-reference.md`, `reference/framework-incident-investigation.md`, `reference/framework-three-layer-governance.md`, `.claude/rules/incident-governance.md` | works: "Where the files live" resolves `repoPath`, else `~/.aitools/reference/investigate-reference.md` |
| intent-writing, mission-control, optimize-plan, planning, scratch | shared | 1-4 | `reference/framework-adoption.md`, `scripts/ait-harvest.py`, `plans/*.md` | mostly prose pointers |
| a11y-debugging, chrome-devtools | shared | 0 | -- | works |

`~/.aitools/reference/` and `~/.aitools/registries/` hold copies of these
trees (`@reference/harness.md` "Deployed harness"); since PR 128 the
shared governance skills use the registries copy as their last read-only
fallback ("Where the files live"). Project skills are not deployed (S-7),
so they run only inside aitools and read the checkout.

## 8. Writing or changing a skill

1. Check whether a skill, rule or framework already covers it (`/frameworks`
   skill; `@.claude/rules/frameworks.md` "Governing principle").
2. Pick the source (section 5.4): shared or project (aitools). Only shared
   skills are deployed to user scope (S-7); the dotprofile `claude/skills`
   is not a harness source. Never edit vendored upstream skill directories
   listed in `scripts/vendored-skills.json` — place `aitools` addenda in a
   non-colliding companion skill (such as `chrome-devtools-aitools`, section 4.6).
3. Pick the name: lowercase letters, digits, hyphens; equal to the
   directory; unique across the three sources, case-insensitive; not
   `synced`, not `anthropic-skills*`, no leading dot, no `.bak.`; not
   starting with `REPORT`, `SUMMARY`, `FINDINGS` or `ANALYSIS` if a delegate
   writes it (D-DEL1, applies to `*.md`).
4. Write `name` and `description` (when to use it, starting with
   "Use when"; triggers only; it is the part that is always in context,
   section 7.2). Use `disable-model-invocation: true`
   for a skill only the user should start (no harness skill does today).
5. Write the `## Intent` (`/intent-writing`), then the process. Put
   rationale in `reference/` and keep `SKILL.md` under **20,000 bytes**
   (`tests/skills/test-skill-size.sh`; split heavy or per-harness tables into
   `references/*.md`). Invoke bundled or repo scripts through their explicit
   interpreter (`bash ...`, `python3 ...`, `pwsh -NoProfile -File ...`), never
   bare `./script.sh`. If the skill cites aitools paths, say it works
   inside aitools only, or cite `~/.aitools/<path>` for read-only lookups.
6. Add the trigger directive to the governing rule
   (`@reference/framework-three-layer-governance.md` "Rule-skill
   governance"); a skill for a framework also needs its detection hook spec
   (`@reference/framework-adoption.md` step 7).
7. Optional: `tests/expected-behaviors.md`. <!-- path-ref: ignore -->
8. Write the change as a version and commit it; list each changed intent
   statement old -> new under "Review after" in the commit or PR body. The
   commander reviews after (D-DEL5, user rule `delegation.md`).
9. Ship: aitools skills by PR; dotprofile skills commit and push to the
   dotprofile's main (N-Q2). The deployed copies update on the next
   `aitools` run (section 6). A renamed or removed skill is retired: the
   harness copy and each tool's matching copy are backed up and removed.

## 9. Inside aitools (development)

- Edit the repo source, never `~/.claude/skills/`, `~/.agents/skills/`, or
  `~/.aitools/skills/`: the next run shows a review menu for the deployed
  copy (accept & adopt writes the repo source in Claude Code and Agents
  fan-outs; Cursor offers no adopt).
- A project skill is not deployed (S-7), so a session in the checkout runs
  the copy you edit. Until the next `aitools` run Claude Code runs the old
  user-level copy of a shared skill you edit. To test the edit, run the
  setup under an isolated `HOME`, or read the repo file directly.
- After accept & adopt in the Claude Code or Agents fan-out,
  `~/.aitools/skills/<name>` still holds the old text until `deploy-harness`
  runs again (FAN-PLAN risk R5 applies to skills), so the other fan-out
  copies follow one run later (`@reference/managed-file-deployment.md`
  "Several LOCALs for one SOURCE").

## 10. Gaps and contradictions found

Resolved in FO-7 (this PR): `@.claude/rules/documentation-standards.md`
"Skill placement" (FX-71); the reference-card rules' "the only available
skill" (the `aitool-ops` / `aitool-eval` rules and cards were then retired
by PR 129; `/tool-ops` and `/tool-eval` are in `shared/skills` since PR 128);
the content sources that said the dotprofile wins for skills
(`@reference/managed-file-deployment.md`, `@.claude/rules/managed-file-deployment.md`);
the `setup-user-mcp` claims in `@reference/cursor-practices.md`,
`@reference/tool-registry.md` and `shared/mcp/README.md`; the governed terms
`fan-out`, `retired`, `removed`, `harness files`, `trigger directive` and
the base artifact `skill` (`/glossary` skill).

Answered by the commander on 2026-10-28 (`@plans/skills-and-rules-fanout.md`
section 8): a dotprofile skill that shares a name with a shared or project
skill stops reaching the tools and is an ERROR row on every run (before,
`setup-user-skills` let the dotprofile win): "8) shared/ wins" (S-3). The
Cursor skills fan-out stays (section 5.2).

Open (`INCIDENT:` markers for the delegating agent; not filed):

- Skills deleted before a machine's first skills manifest are never
  retired. `aitool-ops` and `aitool-eval` (deleted by PR 129) were deployed
  to `~/.claude/skills/` and `~/.cursor/skills/` by the old
  `setup-user-skills` but never listed in a `~/.aitools/skills` manifest,
  so the manifest-based prune never removes them: the fan-out counts them
  as `preserved` and Claude Code and Cursor keep loading them (S3-Merge2
  reviews of PR 124, NB3, and PR 125, N2). The local prune of section 5.2
  does not see them either: it takes a retired name only from a manifest
  line or a `<name>.bak.*` directory in `~/.aitools/skills`, and a name no
  manifest ever listed has neither. `setup-user-skills` reverse
  discovery skips `RETIRED_SKILL_NAMES` (`aitool-continue`, `aitool-eval`,
  `aitool-ops`, `tool-adopt`, case-insensitive) in both fallback and fan-out
  modes with the log line "Not offered for adoption: `<name>` (an aitools
  skill retired before the skills manifest existed; delete
  `~/.claude/skills/<name>` if you no longer use it)". Nothing removes
  pre-manifest stale copies: in fan-out mode `setup-user-skills` does not
  write `~/.claude/skills` (FD-9), and no harness copy exists to prove a
  copy is unmodified. Delete them by hand (back them up first) until a
  follow-up retires them.
- `@reference/cursor-practices.md` said the Cursor agent CLI does not read
  `~/.claude/skills/`; Cursor's docs say Cursor loads it. Which held for the
  Cursor CLI before its switch to Grok Build: unknown. Grok Build reads it
  in the main session (F-3, F-10; section 5.2).
- Cursor duplicate resolution across `~/.cursor/skills/`,
  `~/.claude/skills/`, and `.claude/skills/`: unknown; on local machines
  RFI `e7bd-17` stops the `~/.cursor/skills/` fan-out (`setup-user-cursor`
  emits `n/a (uses ~/.agents/skills)`), RFI `d8de-3` removes the old copies
  there (section 5.2), and Grok Build sets
  `[compat.cursor].skills = false` by fleet default.
- `tests/expected-behaviors.md` <!-- path-ref: ignore --> in 6 skills has no
  governing spec (who runs it, when, format).
- `backup_dir` / `Backup-Dir` skip a directory without a top-level `*.md`,
  so no directory backup is ever taken of `~/.claude/skills`,
  `~/.cursor/skills` or `~/.cursor/rules` (per-file backups still happen;
  PR 118 / PR 123 follow-ups).
- In fallback mode `setup-user-skills` still offers a `*.bak.*` directory in
  `~/.claude/skills` for adoption (PR 125 follow-up).
- Closed by S-7: whether the project skills should read through `repoPath`
  or `~/.aitools/<path>` like the shared governance skills. Project skills
  are not deployed, so they run only inside aitools and read the checkout
  (section 7.3).

## 11. Cross-references

- Rules counterpart: `@reference/rules.md`
- Layering and length: `@.claude/rules/documentation-standards.md`
- Rule-skill governance: `@reference/framework-three-layer-governance.md`
- Skill-as-capability: `@reference/framework-governed-data-access.md`,
  `@.claude/rules/governed-data-access.md`
- Intent: `/intent-writing` skill
- Deployed harness and manifests: `@reference/harness.md`;
  `scripts/deploy-harness.sh` / `.ps1`
- Managed files: `@.claude/rules/managed-file-deployment.md`,
  `@reference/managed-file-deployment.md`
- Deployment paths: `@.claude/rules/deploy-paths.md`
- Plan: `@plans/skills-and-rules-fanout.md`
- Claude Code skill loading: `@reference/tool-ops-claude-code.md` item #29
- Universal skills hub: `scripts/setup-user-agents.sh` / `.ps1`;
  `tests/agents/test-setup-user-agents.sh` / `.ps1`
- Cursor: `@reference/cursor-practices.md`,
  `@reference/tool-ops-grok-build.md` (Grok Build, the agent CLI, and the
  Cursor IDE sections)
- Antigravity: `@reference/tool-ops-antigravity.md`,
  `scripts/setup-user-antigravity.sh` / `.ps1`,
  `tests/antigravity/test-antigravity-fanout.sh` / `.ps1`
- Vendored upstream sync and size budget: `scripts/sync-vendored-skills.sh`,
  `scripts/vendored-skills.json`,
  `shared/skills/chrome-devtools-aitools/SKILL.md`,
  `tests/skills/test-skill-size.sh`
- Vocabulary: `/glossary` skill
