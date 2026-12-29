# Rules

**Intent**: **Purpose**: The single reference for harness rules: what a
rule is (governs how things are done; concise directives; points to the
matching skill that holds the process and to the reference that holds the
detail), the rule / skill / reference / registry layering, scope levels
(project, shared, dotprofile, user) and their deployment (deploy-harness
copies aitools `shared/rules` only → `~/.aitools/rules` → setup-user-claude /
setup-user-cursor fan-out), and the commander's decisions on which rules
reach user scope (R-8: only `shared/rules`; aitools `.claude/rules` stays
project scope and the dotprofile `claude/rules` is not deployed), with the
superseded decisions kept as record. **Scope**: Content inferred from what
the repo already documents — consolidate and cite, do not invent. NOT
changing code. NOT rewriting the source documents. NOT skills
(`@reference/skills.md`). **Audience**: Every agent writing or deploying a
rule, in any repo.

Version 1.1, 2026-10-27. v1.0 (2026-10-26) written by S3-RulesSpec; v1.1 by
S3-FanoutImpl-Docs (FO-7 of `@plans/skills-and-rules-fanout.md`), both for
Session Commander 10cf255a-c. A version, not a draft (D-DEL5). The intent
above was approved by the commander on 2026-10-26 and is unchanged in v1.1.
A change to it is written as a version and reviewed after (D-DEL5, user
rule `delegation.md`).

v1.2 (2026-11-06, Session Commander f500b663-7): R-8 supersedes R-1, R-3,
R-4 and R-6: rules deploy from `shared/rules` only; sections 5, 6.1 and 7
updated. The intent statement above was revised to name R-8 instead of R-4
on the commander's order of 2026-11-07 ("please fix the intent blocks on
rules.md and skills.md").

v1.3 (2026-11-13, S3-Clean for Session Commander 90ea4d3e): removed the
references to the deleted `sources-of-truth.md` rule (its protected-file
review gate is replaced by D-DEL5 review-after) and the deleted `/audit`
skill (3cebd24); sections 3, 4, 7, 8 and 10 updated.

v1.4 (2026-11-14, 38dc-11 for M6-Polish): the delegation rule ships as a
shared rule, `shared/rules/delegation.md`, a byte-identical copy of the
dotprofile `claude/rules/delegation.md` (commander, 2026-11-14: "it lives in
dotprofile. make a copy and put it in shared/rule/delegation.md"); sections 4,
5, 8 and 10 updated.

v1.5 (2026-11-15, Session Commander a9074793-c): `shared/rules/delegation.md`
is the only maintained delegation rule; the dotprofile
`claude/rules/delegation.md` is legacy (commander, 2026-11-15: "the
dotprofile handoff file is legacy, we working only off the one in
shared/rules/ now"); sections 4 and 10 updated. The v1.4 note above is
history.

v1.6 (2026-12-10, mission baf2-8-grok-build-docs): the Cursor ops
reference is now `@reference/tool-ops-grok-build.md` (renamed; Grok Build
is the agent CLI, GB-1); the two citations in sections 5 and 7 follow.
Section 5's "does not read `.claude/rules/`" is scoped to the Cursor CLI
before the switch; Grok Build reads them (F-2, F-4).
v1.7 (2026-12-10, remediation 1d6c-17-fix-pr210): promotes "How the tools
load rules" to an H3 heading in section 5, scopes Cursor's "`.md` files are
ignored" to Cursor IDE / legacy CLI (Grok Build loads plain `.md` in
`.cursor/rules` whole), and distinguishes Claude Code vs Cursor IDE vs Grok
Build `.mdc` `globs:` stub-only loading.
v1.8 (2026-12-11, mission 1d6c-32-w4-1-antigravity-plugin-refs): records R-9
(`shared/antigravity/` separation for the `<2 KB` Antigravity bootstrap rule),
the empirically verified 7/9 Antigravity global auto-load matrix (probe
`1d6c-11`), multi-harness `paths:` frontmatter guidance across Claude Code,
Cursor IDE, Grok Build, and Antigravity, and the
`shared/antigravity/ -> ~/.aitools/antigravity/ -> ~/.gemini/config/plugins/aitools/`
deployment pipeline (PR #222).

v1.9 (2026-12-29, mission M84dd-006-tests-and-repo-doc-refs-1): updates section
4 exemplar to project rule `@.claude/rules/tool-lifecycle.md` (RFI 1 / `#261`
Opt 3; `tool-lifecycle.md` moved back to project scope) and section 7 project
skills note (`tool-adopt`, RFI `e7bd-19`).

v1.1 changes: R-2 superseded by R-6 (Cursor gets every rule minus retired);
R-7 (skills deploy like rules); sections 5, 6.1 and 7 describe the fan-out
as built by the FO batches; the Claude Code rule-loading facts are verified
(`@reference/tool-ops-claude-code.md` item #28); section 9 resolved or
carried.

Every claim cites the file it comes from. "Today" means `origin/main` at
`40777f8` (2026-10-29: FO-0..FO-6 merged as PRs 117, 120, 118, 119, 121,
124, 123 and 125); section 6.1 names the PR that built each step. Where the repo does not say, this file says "unknown".

## 1. Decisions

| ID | Decision | Date | By | Source |
|----|----------|------|----|--------|
| R-1 | **Superseded by R-8** (sources). `shared/rules` (and `.claude/rules`, and the dotprofile `claude/rules`) deploy through deploy-harness into one flat `~/.aitools/rules`; setup-user-claude and setup-user-cursor fan them out to the tools. First source wins on a name conflict (`shared/`, then `.claude/`, then dotprofile `claude/rules/`); each skipped duplicate is `log_error` + an ERROR row. A rules manifest records each rule's source | 2026-10-22 | commander | `SC-mission-packet.md` section 6; `@reference/harness.md` "Deployed harness"; PR #100 (manifest) |
| R-2 | **Superseded by R-6.** Cursor gets user-level rules only (shared + dotprofile; not the aitools `.claude/rules`) | 2026-10-22 | commander | HARNESS Q1 (`.aitools/channel/handoffs/2026-10-22_10cf255a-c.md` section G); PR #110 |
| R-3 | **Superseded by R-8.** "Put aitools rules in the user space of claude code": the Claude Code fan-out takes every rule in `~/.aitools/rules`, source `aitools` included, minus the ones the manifest retires | 2026-10-22 | commander | `@plans/rules-fanout-claude.md` section 2, D1 and D5 |
| R-4 | **Superseded by R-8.** All project-scope rules **and skills** are deployed to user-scope Claude Code. The commander removes the duplicate project-level Claude Code rules later | 2026-10-26 | commander | Mission RULES-SPEC launch prompt (Session Commander 10cf255a-c) |
| R-5 | Produced documents are versions, not drafts (D-DEL5); this file is v1.1 | 2026-10-26 | commander | Mission RULES-SPEC launch prompt |
| R-6 | **Sources superseded by R-8** (the fan-out itself is unchanged). Cursor gets every rule in `~/.aitools/rules` minus retired (shared, aitools, dotprofile); reverses R-2's filter, keeps #110's marker and prune safety | 2026-10-26 | commander | RECONCILE Q3 ("cursor should get project level rules too in user space", `@plans/fan-plan-reconciliation.md` section 4); `@plans/skills-and-rules-fanout.md` FD-2; PR #123 (FO-5) |
| R-7 | Skills deploy like rules: `~/.aitools/skills` -> fan-out; `@reference/skills.md` in this file's format | 2026-10-26 | commander | `@plans/skills-and-rules-fanout.md` FD-3, FD-4 |
| R-8 | Roll back to `shared/` only: deploy-harness copies only `shared/rules` (and `shared/skills`, S-7) into `~/.aitools`. aitools `.claude/rules` is project scope (Claude Code loads it inside the aitools repo); the dotprofile `claude/rules` is not a harness source. Rules a previous run deployed from those sources (manifest `aitools` / `dotprofile`) are retired, and the fan-outs remove their copies | 2026-11-06 | commander | Session f500b663-7: "we need to roll that back so that only the skills/rules in the shared/ directory get copied over"; the dotprofile included ("shared/ only", answered when asked) |
| R-9 | Antigravity bootstrap rule lives separately in `shared/antigravity/rules/aitools-bootstrap.md` (`<2 KB`, `trigger: always_on`) alongside `shared/antigravity/plugin.json` — never in `shared/rules/`, so Antigravity-only bootstrap text never fans into `~/.claude/rules/` or `~/.cursor/rules/`. Staged to `~/.aitools/antigravity/` by `deploy-harness` and deployed to `~/.gemini/config/plugins/aitools/` by `setup-user-antigravity` (presence-guarded on `~/.gemini/config`; never edits `~/.gemini/config/config.json`) | 2026-12-10 | commander | RFI `1d6c-9` (probe `1d6c-11`); PR #222 (`v0.92.0`) |

R-4's cost (section 7) no longer applies under R-8.

## 2. What a rule is

A rule **governs how something is done**. It is a short set of directives
that is in the agent's context whenever it applies, and it **points**:

- to the **skill** that holds the process (loaded on demand), through a
  trigger directive ("When to invoke `/<skill>`");
- to the **reference** that holds the detail (unlimited length);
- to the **registry** only through its skill, never by JSON path.

Sources: `@.claude/rules/documentation-standards.md` "Layered reference
architecture" (rules are "concise behavioral directives, ~40-100 lines";
references are "implementation detail, unlimited length"; "one authoritative
location per fact"); `@reference/framework-three-layer-governance.md`
"Rule-skill governance" ("Rules govern and enforce process; skills implement
it. Rules are always in context (governance rules carry no `paths:`
frontmatter ...) and contain trigger directives stating WHEN to invoke their
corresponding skill.").

What a rule is not:

- Not the process. Steps, menus and checklists live in the skill (a rule
  "states WHEN"; the skill "provides the governed process").
- Not the detail. Over ~20 lines of detail belongs in `reference/`
  (`@.claude/rules/documentation-standards.md` "Reference doc threshold").
- Not data. A rule "contains no data that can drift"
  (`@reference/framework-three-layer-governance.md` "Registry Convention");
  it never names a governed JSON path (`@.claude/rules/governed-data-access.md`).
- Not state. Rules are specs; out-of-spec code is an incident (`/incident`
  skill; `@.claude/rules/documentation-standards.md` "Specs vs state").

## 3. The layering: rule, skill, reference, registry

| Layer | Holds | Loaded | Lives in | Source |
|-------|-------|--------|----------|--------|
| Rule | Intent, governing principle, directives, trigger directive, cross-references | Always (or when a `paths:` glob matches, section 5) | `.claude/rules/`, `shared/rules/`, `shared/antigravity/rules/`, dotprofile `claude/rules/`, deployed `~/.claude/rules/`, `~/.cursor/rules/`, `~/.gemini/config/plugins/aitools/rules/` | `@.claude/rules/documentation-standards.md` |
| Skill | The governed process; the only access to governed data | On demand | `.claude/skills/`, `shared/skills/`, dotprofile `claude/skills/`, deployed `~/.claude/skills/` | `@reference/framework-governed-data-access.md` "Skill-as-capability pattern" |
| Reference | Implementation detail, rationale, origins | When read | `reference/` | `@.claude/rules/documentation-standards.md` |
| Registry | Structured data, source of truth (governed) | Through its skill only | `registries/` | `@reference/framework-three-layer-governance.md` "Registry Convention" |

The registry pattern is three layers: rule (intent, always in context) +
JSON (data) + skill (access). `@.claude/rules/frameworks.md` "Three-layer
registry pattern". The registries and their skills are listed by the
`/frameworks` skill, not here.

Governance layers (`@reference/framework-three-layer-governance.md` "The
Three Layers"): rules and skills are **prevention**, hooks are
**detection**, check scripts, CI and the `/incident` skill are **audit**. "A rule without a
trigger directive for its skill is a governance gap. A skill without a
corresponding rule trigger is ungoverned process." When a skill is created
as part of a framework, three artifacts are created together: the skill, the
trigger directive in the governing rule, and a detection hook spec
(`@reference/framework-adoption.md` step 7).

**Reference-card pattern (retired).** A user-level skill used to carry a
read-only, self-contained snapshot of project knowledge for use outside
aitools (`/aitool-ops`, `/aitool-eval`), each with a project trigger rule.
The LAYOUT PR-c re-land retired both cards and their rules: `/tool-ops` and
`/tool-eval` are user-level skills now, so they load in every repo and the
snapshots only drifted from their sources.

## 4. Anatomy of a rule

Built from the approved exemplars: `@.claude/rules/tool-lifecycle.md`,
`@.claude/rules/frameworks.md`, `@.claude/rules/glossary.md`,
`@shared/rules/scratch.md`, `@.claude/rules/hook-lifecycle.md`, and the user
rule `delegation.md` (aitools `shared/rules/delegation.md`, the only
maintained copy, deployed to `~/.claude/rules/delegation.md`; the
dotprofile `claude/rules/delegation.md` is legacy), which the mission names
as the model of a user rule.

1. **Frontmatter `paths:`** (optional). A list of globs; the rule applies when
   the agent works on matching files (section 5). 9 of the 24
   `.claude/rules/*.md` have it (recounted at `40777f8`; `grep -L '^paths:'`
   lists the other 15), plus `.claude/rules/hook-lifecycle.md`.
2. **Title** `## <Name>`. Project rules in aitools end in "(this repo)"
   (every `.claude/rules/*.md`); shared and user rules do not
   (`shared/rules/*.md`, `delegation.md`). The suffix is a convention seen
   in the files; no rule mandates it.
3. **Intent block** a heading with Purpose, Scope, and Audience
   subheadings, right after the title (`/intent-writing` skill and
   `shared/skills/intent-writing/references/shape.md`). An intent change
   is written as a version, committed, and
   listed old -> new under "Review after" for the commander (D-DEL5, user
   rule `delegation.md`). Not every rule has
   one yet (e.g. `@.claude/rules/deploy-paths.md`, `@.claude/rules/git-safety.md`).
4. **Decisions table** (`| ID | Decision | Date | By |`) when the rule
   records commander decisions (`delegation.md` D-DEL1..D-DEL4,
   `@.claude/rules/hook-lifecycle.md` SD-2).
5. **Governing principle**: the one idea the rule enforces.
6. **Directives**: what to do and not do; tables where several cases apply.
7. **Trigger directive** `### When to invoke /<skill>`: "Invoke the `/<skill>`
   skill when ANY of these arise:" + a bullet list ending with the user
   naming the skill (`@.claude/rules/glossary.md`, `@shared/rules/tool-ops.md`,
   `@.claude/rules/incident-governance.md`, `@shared/rules/scratch.md`).
8. **Enforcement** (optional): the prevention / detection / audit mechanisms
   and their state (`@shared/rules/scratch.md` "Enforcement").
9. **Cross-references**: skills by `/name`, files by `@path`.

Writing conventions (`@.claude/rules/documentation-standards.md` "`@` link
convention", "Function and library attribution"):

- In a rule, `@path` is **not** resolved by Claude Code; it is a plain-text
  pointer, used for grep-based link auditing. In `CLAUDE.md`, `@path` **is**
  resolved by Claude Code and pulls the file into context (Claude Code version
  dependency #18, `@reference/tool-ops-claude-code.md`). Neither Cursor nor
  Antigravity auto-resolves `@path` links in `CLAUDE.md` or rules
  (`@reference/tool-ops-antigravity.md`, `@reference/cursor-practices.md`). So
  detail goes behind `@` links in rules at no context cost.
- Antigravity named rules inside `rules/` directories (such as
  `shared/antigravity/rules/aitools-bootstrap.md`) require YAML frontmatter
  `trigger: always_on` (stripped before injection); plain named `*.md` files
  without it are silently ignored.
- Cite functions by name and file, never line numbers.
- A path a rule cites must exist (pre-commit step 20, `scripts/check-path-refs.py`).
- No governed JSON paths (pre-commit step 16, `@.claude/rules/governed-data-access.md`).
- "Trigger directive" is the term for the "When to invoke" section. The
  governed term **trigger** alone means the event that starts the DTCC
  (`/glossary` skill), not this section.

A rule in a scope other than project (shared, dotprofile) writes aitools
paths as "aitools `<path>`", because it is read in any repo
(`@.claude/rules/hook-lifecycle.md` "Paths below are relative to the aitools
clone").

## 5. Scopes

Scope modifiers compose with the base artifact `rule`
(`@reference/framework-governed-vocabulary.md` "Composition Convention";
`/glossary` skill):

| Scope | Where | What belongs there | Reaches Claude Code how |
|-------|-------|--------------------|-------------------------|
| project rule | `.claude/rules/*.md` in a repo | Conventions for that repo ("(this repo)") | Loaded by Claude Code from the repo directly; never deployed (R-8) |
| shared rule | aitools `shared/rules/*.md` | Harness rules for every agent in every repo (`scratch.md`, `web-sources.md`, `delegation.md`) | deploy-harness -> `~/.aitools/rules` -> setup-user-claude fan-out (section 6) |
| dotprofile rule | `<userRepoPath>/claude/rules/*.md` | The user's personal rules (`concurrent-agents.md`; `delegation.md` is also here, and its byte-identical copy in aitools `shared/rules/` is the one deployed, since 2026-11-14) | Not deployed by the harness (R-8); a rule meant for every repo goes in aitools `shared/rules/` |
| user rule | `~/.claude/rules/*.md` | Deployed copy; active in every project on the machine | — (it is the target) |

Cursor has its own scopes: project rules `.cursor/rules/*.mdc` (mirrors of
some `.claude/rules`, kept in step by `.cursor/rules/cursor-rule-parity.mdc`
and the "Rule Correspondence" table in `@reference/cursor-practices.md`), and
user rules in `~/.cursor/rules/*.mdc` written by the setup-user-cursor
fan-out.

Antigravity receives its always-on bootstrap pointer rule through the dedicated
local plugin `~/.gemini/config/plugins/aitools/rules/aitools-bootstrap.md`
(R-9; source `shared/antigravity/rules/aitools-bootstrap.md`, deployed by
`setup-user-antigravity`), rather than fanning `shared/rules/` directly into
`~/.gemini/config/rules/`.

### How the tools load rules

- **Claude Code**: user rules in `~/.claude/rules/` load in every project,
  before project rules, with no precedence on conflict; a rule without
  `paths:` loads every session; a user rule's `paths:` globs resolve against
  the session's primary working directory. Source:
  code.claude.com/docs/en/memory, verified with chrome-devtools on
  2026-10-27 against Claude Code 2.1.309 (`@reference/tool-ops-claude-code.md`
  item #28).
- **Claude Code sub-agents** may not receive every rule or `CLAUDE.md`:
  at 2.1.325 general-purpose delegates launched with the Agent tool get the
  CLAUDE.md files and the rules without `paths:` at launch and `paths:`
  rules only after reading files, all from the session's working directory
  (the main checkout), not the delegate's worktree; Explore, Plan and some
  built-in types get less (version dependency #5, issue #29423). Delegation
  prompts must carry the rules (user rule `delegation.md`, element 2).
- **Cursor IDE and legacy Cursor CLI (before the switch to Grok Build)**
  load `<dir>/.cursor/rules/**/*.mdc` for the workspace and every ancestor
  directory, so `~/.cursor/rules` reaches every workspace under `$HOME`;
  plain `.md` files are ignored and a `.mdc` needs frontmatter (header
  comment of step 4 in `scripts/setup-user-cursor.sh`), and the legacy
  Cursor agent CLI (Node bundle 2026.05.21) did not read `.claude/rules/`
  (`@reference/cursor-practices.md` "Rule Sources").
- **Grok Build** (the agent CLI since 2026-12-10) reads `.claude/rules/*.md`
  and plain `.cursor/rules/*.md` whole, ignoring `paths:` frontmatter
  (`plans/grok-build-context-management.md` F-2, F-4;
  `@reference/tool-ops-grok-build.md` "Context sources and switches"). For
  `.cursor/rules/*.mdc` files, `alwaysApply: true` loads the full body,
  while `globs:` or a description loads **only a description stub** (the
  body never auto-attaches on file edit); `.mdc` files without frontmatter
  load nothing. Home rule sources load when the workspace is inside or
  beside `$HOME`, not when the workspace contains `$HOME`. Whether Claude
  Code loads an upper-case `.MD` rule is unknown
  (`@plans/rules-fanout-claude.md` R10).
- **Antigravity (2.0)** does **not** auto-load `~/.claude/CLAUDE.md`,
  `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, or
  `.cursor/rules/*.mdc`. Instead, Antigravity auto-loads native global and
  plugin rules dynamically into `<user_rules>` with **zero app restart** (live
  on the next turn in active sessions AND inherited by fresh `self` subagents
  at launch; frontmatter stripped before injection; zero `<skills>` pollution).
  Empirical 7/9 global auto-load matrix (macOS, probe `1d6c-11-bootstrap-probe`,
  2026-12-10; `@reference/tool-ops-antigravity.md`):

  | Candidate path | Frontmatter | Auto-loads? | `<RULE[...]>` tag |
  |----------------|-------------|-------------|-------------------|
  | `~/.gemini/GEMINI.md` | none | **Yes** | `<RULE[user_global]>` |
  | `~/.gemini/config/AGENTS.md` | none | **Yes** | `<RULE[user_global]>` |
  | `~/.gemini/config/GEMINI.md` | none | **Yes** | `<RULE[user_global]>` |
  | `~/.gemini/config/plugins/<name>/rules/AGENTS.md` | none | **Yes** | `<RULE[<abs-path>]>` |
  | `~/.gemini/config/plugins/<name>/rules/<name>.md` | `trigger: always_on` | **Yes** | `<RULE[<abs-path>]>` |
  | `~/.gemini/config/plugins/<name>/rules/<name>.md` | none | **No (silently ignored)** | — |
  | `~/.gemini/config/rules/AGENTS.md` | none | **Yes** | `<RULE[<abs-path>]>` |
  | `~/.gemini/config/rules/<name>.md` | `trigger: always_on` | **Yes** | `<RULE[<abs-path>]>` |
  | `~/.gemini/config/rules/<name>.md` | none | **No (silently ignored)** | — |

  Injection order: `user_global` (`~/.gemini/GEMINI.md` ->
  `~/.gemini/config/AGENTS.md` -> `~/.gemini/config/GEMINI.md`) -> plugin
  `rules/` (sorted by plugin dir then filename) -> `~/.gemini/config/rules/`.
  Per-file cap: 24,000 bytes (truncated on line boundaries); aggregate budget:
  20,000 tokens (`defaultRulesBudget`; over-budget rules demote to path
  pointers). Untested (`U`): `research` and `browser` subagent `<user_rules>`
  inheritance; Windows `%USERPROFILE%\.gemini\config` paths (`# UNVERIFIED`).

  **`<2 KB` bootstrap contract (`shared/antigravity/rules/aitools-bootstrap.md`)**:
  To stay well under Antigravity's 24 KB / 20k-token caps without duplicating
  rules, `aitools` deploys a single `<2 KB` always-on pointer rule (1,740 B on
  `main`, YAML frontmatter `trigger: always_on`; post-write validated `< 2,048` B
  by `scripts/setup-user-antigravity.sh/.ps1` and
  `tests/antigravity/test-antigravity-plugin.sh/.ps1`). It directs agents to
  read all Option (b) user and project rules in full via `read_file`
  (continuing via `ByteOffset` / `StartLine` on `Partial read`). Never deploy
  both the plugin rule and a `~/.gemini/config/rules/` copy simultaneously
  (distinct paths would double-inject).
- **Path scoping (`paths:` frontmatter) differs across all four harnesses**
  (FX-58; multi-harness authoring guidance):
  - **Claude Code** resolves a user rule's `paths:` against the session's
    primary working directory and loads the rule body lazily when a matching
    file is read.
  - **Cursor IDE** matches a user rule's `globs:` against the path relative to
    `$HOME` (the directory that owns `~/.cursor/rules`) and auto-attaches the
    rule body, so the fan-out rewrites each relative pattern as `**/<pattern>`
    (`@reference/tool-ops-grok-build.md` "Glob anchoring"; `**/scripts/**`
    therefore also matches a `scripts/` nested deeper in the repo).
  - **Grok Build** ignores `paths:` on `*.md` (loading them whole) and loads
    `.cursor/rules` `.mdc` `globs:` rules only as a description stub without
    ever auto-attaching the body on file edit (`@reference/tool-ops-grok-build.md`
    "Context sources and switches").
  - **Antigravity** has no lazy trigger for Claude Code `paths:` frontmatter:
    through `aitools-bootstrap.md` (Option b), agents read every user and
    project rule in full up front regardless of `paths:`.
  - **Authoring rule**: keep `paths:` accurate for Claude Code and Cursor IDE
    scoping, keep rule text self-contained and unambiguous when loaded whole,
    and never rely on `paths:` to hide a rule from Grok Build or Antigravity
    (nor assume `paths:` will trigger a lazy load in Antigravity).

Where a skill goes, how skills are deployed and what they cost:
`@reference/skills.md`.

## 6. Deployment

### 6.1 The pipeline

```text
aitools shared/rules/ ─────── deploy-harness ─▶ ~/.aitools/rules/ (flat, *.md) ─┬─ setup-user-claude ─▶ ~/.claude/rules/*.md
                              (R-8: only source)  + rules manifest              └─ setup-user-cursor ─▶ ~/.cursor/rules/*.mdc

aitools shared/antigravity/ ─ deploy-harness ─▶ ~/.aitools/antigravity/ (tree) ──▶ setup-user-antigravity ─▶ ~/.gemini/config/plugins/aitools/
                              (R-9: isolated)                                      (presence-guarded;         (plugin.json + <2 KB
                                                                                    never edits config.json)   rules/aitools-bootstrap.md)
```

| Step | Built | Where |
|------|-------|-------|
| deploy-harness fills `~/.aitools/rules` | `scripts/deploy-harness.sh/.ps1`: `add_source rules` for `shared/rules` only (R-8; until 2026-11-06 also `.claude/rules` and the dotprofile `claude/rules`); git-tracked files only, `*.bak.*` never, flat `*.md` only, case-insensitive conflicts (`@reference/harness.md` "Deployed harness"). Also stages `shared/antigravity/` (`tree`) to `~/.aitools/antigravity/` (R-9). MDM: generated `deploy/deploy-harness.*` | #88, #93, PR #222 (main) |
| Rules manifest | `~/.aitools/rules/.aitools-rules-manifest` (`<name><TAB>shared\|retired` written; `aitools` and `dotprofile` read from an older manifest and retired, R-8); retired rules backed up and removed from `~/.aitools/rules` (`@reference/harness.md` "Rules manifest and retired rules") | #100 (main, 89e2953) |
| Something runs deploy-harness | Installer Step 23 and first in `deploy_configs` of the `aitools` entry points, before every setup script | #106 (main), #236 |
| Lib helpers | tracker outcome `removed` (nothing counted: `n/a (nothing to deploy)`); `read_harness_manifest` / `Read-HarnessManifest` (with `read_rules_manifest` wrappers), `rule_name_kind`, `fanout_text_equal` (`@reference/managed-file-deployment.md` "Functions") | PR 118 (FO-1, main) |
| Claude fan-out | setup-user-claude fans out every non-retired `~/.aitools/rules/*.md` into `~/.claude/rules/` (summary tool `claude rules`), in ordinal (byte) order in both shells (`LC_ALL=C sort`, `[string]::CompareOrdinal`), adopt target mapped from the manifest source when the script runs from a git checkout, retired copies pruned after a text match and a verified backup (tracker `removed`); no manifest: every rule, nothing removed; no `~/.aitools/rules`: `n/a (no harness rules)`, target untouched. MDM: no rules embedded; they arrive through `deploy/deploy-harness.*` | PR 121 (FO-3, main `3e00085`) = `@plans/rules-fanout-claude.md` Batches B-D |
| Cursor fan-out | setup-user-cursor step 4 converts every non-retired `~/.aitools/rules/*.md` (R-6; `shared` only since R-8) to `~/.cursor/rules/<name>.mdc` (`alwaysApply: true` without `paths:`, anchored globs otherwise), in ordinal order; adopt not offered; retired copies pruned when they carry the fan-out marker or the legacy content, after a verified same-text backup (tracker `removed`), the retired `.mdc` found case-insensitively and reported under its on-disk name; only retired names: `n/a (nothing to deploy)`; a bad manifest header, invalid manifest lines or listed-but-missing rules write one ACTION row; the dry-run row is ERROR when errors were logged; the bash review menu prompts (deploy list on fd 3) | #87, #110 (user-level only, prune); R-6, the prompt fix and the rest: PR 123 (FO-5, main `207f1a6`) |
| Antigravity bootstrap plugin | `scripts/setup-user-antigravity.sh/.ps1` deploys `plugin.json` and `rules/aitools-bootstrap.md` from `~/.aitools/antigravity/` (fallback `shared/antigravity/`) to `~/.gemini/config/plugins/aitools/` via `deploy_managed_file` / `Deploy-ManagedFile` (adopt target `shared/antigravity/`); presence-guarded on `~/.gemini/config` (`%USERPROFILE%\.gemini\config` `# UNVERIFIED` on Windows) — never creates it when absent (`OK antigravity n/a (not installed)`); post-write validates valid JSON `name` and `trigger: always_on` frontmatter `< 2,048` B; never modifies `~/.gemini/config/config.json`. MDM: pure extract in `scripts/build-deploy.sh` | PR #222 (main, `v0.92.0`) |
| CI | every `tests/<dir>/test-*.sh` suite in CI, checked by a CI step; `tests/fanout-lib`, `tests/rules-fanout`, `tests/rules-fanout-cursor`, `tests/antigravity/test-antigravity-plugin.sh/.ps1` | PR 117 (FO-0), PR 118, PR 121, PR 123, PR #222 (all on main) |

### 6.2 Rules for deploying rules

- Deployed rules are Markdown managed files: `deploy_managed_file` /
  `Deploy-ManagedFile`, one review menu, SOURCE is the source of truth
  (`@.claude/rules/managed-file-deployment.md`; `@.claude/rules/agentic-standards.md`
  "Managed-file review choices and merge"). Directory deploys are additive:
  unmanaged files are preserved and logged (`@.claude/rules/config-file-safety.md`
  "Directory deployment").
- Adopt writes the repo file the rule came from, not the harness copy. A
  dotprofile adopt target is committed and pushed (N-Q2); an aitools adopt
  target is a working-tree change (`@.claude/rules/managed-file-deployment.md`
  "Adopt target"). The Cursor fan-out offers no adopt (converted copy).
- MDM run order: deploy-harness first, then the fan-out consumers; in the
  other order the fan-out reports `n/a (no harness rules)`
  (`@.claude/rules/deploy-paths.md` "MDM run order").
- Package path: the payload is the aitools tree at a pinned ref, run through
  the dev-path scripts, adopt not offered (`@.claude/rules/deploy-paths.md`
  item 3 and "Equivalence"; `@plans/build-package/design.md`).
- Never run `aitools`, `setup-user-*`, `deploy-harness` or `build-deploy.sh`
  against the real `HOME` when testing (`SC-mission-packet.md` section 5;
  #86).

## 7. Project rules and skills at user scope (R-3, R-4; superseded by R-8)

**Superseded on 2026-11-06 (R-8).** Project rules and skills are no longer
deployed to user scope; only `shared/rules` and `shared/skills` are. The
first deploy-harness run after R-8 retires the `aitools` and `dotprofile`
names from `~/.aitools`, and the Claude and Cursor fan-outs then back up and
remove their copies, so the cost below goes away. The rest of this section
is kept as the record of R-3/R-4.

The decision (R-3, R-4): every aitools project rule and skill reaches user-scope Claude
Code. For rules, the mechanism is the Claude fan-out (section 6.1):
`.claude/rules` is a deploy-harness source, and the fan-out takes source
`aitools` (`@plans/rules-fanout-claude.md` D5); under R-6 Cursor takes them
too. The duplicate project-level copies are removed by the commander later
(R-4); until then they stay in `.claude/rules/`.

**Known cost** (S3-FanPlan, `@plans/rules-fanout-claude.md` section 8 R1,
`S3-FanPlan/S3-FanPlan-report.md` summary line 5):

- 17 of the 26 `.claude/rules/*.md` and `shared/rules/scratch.md` had no
  `paths:` when S3-FanPlan measured: about **79 KB (79,048 bytes, roughly
  20k tokens) of "(this repo)" rules loaded in every session in every
  repo**. Re-measured at `40777f8` with this PR's rule edits (`wc -c`): 24 rule files, 15 without
  `paths:`, 74,633 bytes, plus `shared/rules/scratch.md` 3,573 bytes =
  78,206 bytes, roughly 19.5k tokens.
- Inside aitools every project rule loads **twice** (project + user copy)
  until the duplicates are removed; in a worktree or branch that edits a
  rule, the user copy is stale until the next `aitools` run.
- The 9 scoped rules (`scripts/**`, `deploy/**`, ...) also fire in any other
  repo that has those paths.
- Rules that say "this repo" (e.g. `@.claude/rules/git-safety.md`,
  `@.claude/rules/script-standards.md`) would read as governing every repo.
- A costed variant (skip source `aitools` in the Claude fan-out, as Cursor
  did under R-2) exists in R1; the decision is to fan out.
- **Cursor pays the same cost (R-6).** The Cursor fan-out converts every
  non-retired rule, the aitools ones included, into `~/.cursor/rules/*.mdc`;
  a rule without `paths:` becomes `alwaysApply: true`
  (`@reference/tool-ops-grok-build.md` "Harness deployment"), and Cursor loads
  `~/.cursor/rules` in every workspace under `$HOME` (section 5). So the
  same ~79 KB of unscoped rules reach every Cursor workspace, and the
  scoped ones attach wherever their `**/<pattern>` globs match. How many
  tokens Cursor spends on them: unknown (its docs do not say). Inside
  aitools Cursor also loads the project's `.cursor/rules/*.mdc` twins, so a
  rule with a twin is in context in two versions there (the converted
  rule and its condensed twin).

**Skills**: deployed the same way (R-7): `@reference/skills.md`, with the
measured cost of project skills at user scope (after PR 128 only two
project skills were left; their descriptions added about 250 bytes, ~60
tokens, per session, section 7 there). Since 3cebd24 the project skills
were `frameworks`, `glossary`, `governed-data`, and `incident`, joined by
`tool-adopt` on 2026-12-29 (RFI `e7bd-19`), none deployed (R-8, S-7).

## 8. Writing or changing a rule

1. Check whether a rule, skill or framework already covers it (`/frameworks`
   skill; `@.claude/rules/frameworks.md` "Governing principle").
2. Pick the scope (section 5). Repo conventions: project rule. Every agent in
   every repo: shared rule (`shared/rules/`). Antigravity-only bootstrap
   directives: `shared/antigravity/rules/aitools-bootstrap.md` (R-9; keep
   `< 2,048` B with `trigger: always_on`, never duplicate rules there). The
   user's own: dotprofile rule.
3. Pick the file name: unique across `shared/rules`, `.claude/rules` and the
   dotprofile `claude/rules` (under R-1 a duplicate name was an ERROR on every
   deploy-harness run, `@reference/harness.md` "Conflict handling"; since R-8
   deploy-harness reads `shared/rules` only, so a duplicate is not a deploy
   error but two copies to keep in step; the one deliberate duplicate is
   `delegation.md`, commander 2026-11-14); not
   starting with `REPORT`, `SUMMARY`, `FINDINGS` or `ANALYSIS` if a delegate
   writes it (D-DEL1).
4. Decide `paths:`. Without it the rule loads in every session. Keep `paths:`
   accurate for Claude Code and Cursor IDE, and remember that Grok Build
   ignores `paths:` on `*.md` and Antigravity loads all Option (b) rules up
   front regardless of `paths:` (section 5).
5. Write the intent (`/intent-writing`), then the directives and the trigger
   directive for its skill; put detail in `reference/`, process in the skill.
6. Write the change as a version and commit it; list each changed intent
   statement and directive old -> new under "Review after" in the commit or
   PR body. The commander reviews after (D-DEL5, user rule `delegation.md`).
7. Mirror to `.cursor/rules/*.mdc` where a twin exists
   (`@reference/cursor-practices.md` "Rule Correspondence").
8. Ship: `.claude/rules` and `shared/rules` changes ship by PR in aitools;
   dotprofile rules commit and push to the dotprofile's main (N-Q2). The
   deployed copies update on the next `aitools` run (section 6).

## 9. Gaps and contradictions found

Reported as `INCIDENT:` markers by S3-RulesSpec (v1.0; not filed, `/incident`
skill). Resolved in v1.1 (FO-7):

- `@reference/user-repo.md` "Scope guidance" contradicted R-3/R-4: rewritten
  to state the decision and its cost.
- `@.claude/rules/documentation-standards.md` "Skill placement" ("not
  deployed", never same-name at both levels): rewritten for R-4/R-7 (FX-71).
- `@.claude/rules/managed-file-deployment.md` "Content sources" ("Primary
  (wins if present)" for user rules): the dotprofile row now says rules and
  skills go through `~/.aitools`, where `shared/` and `.claude/` win.
- `@reference/harness.md` "Not detected" (a fan-out that did not exist):
  rewritten for the Claude and Cursor fan-outs of rules and skills.
- The Claude Code rule-loading facts in section 5: verified with
  chrome-devtools, `@reference/tool-ops-claude-code.md` item #28.
- "trigger directive", "fan-out", "harness files", "retired" and "removed"
  are governed terms now (`/glossary` skill).

Resolved on main by the v0.74.0 docs scrub (PR 132), re-checked at
`40777f8`: `@reference/cursor-practices.md` lists the user rule files and
the account-stored User Rules separately, and cites the parity rule as
`.cursor/rules/cursor-rule-parity.mdc`; `@reference/harness.md` no longer
cites an `/artifact-roles` skill.

Carried:

- Whether Claude Code discovers user-level rules recursively, and whether it
  loads an upper-case `.MD` rule: unknown (item #28).

## 10. Cross-references

- Layering and length: `@.claude/rules/documentation-standards.md`
- Three-layer governance, rule-skill governance: `@reference/framework-three-layer-governance.md`
- Registry pattern: `@.claude/rules/frameworks.md`; `/frameworks` skill
- Governed data access: `@.claude/rules/governed-data-access.md`, `@reference/framework-governed-data-access.md`
- Scope modifiers: `@reference/framework-governed-vocabulary.md`; `/glossary` skill
- Intent: `/intent-writing` skill, `@reference/framework-intent-documentation.md`
- Review-after for changes: D-DEL5, user rule `delegation.md`
- Deployed harness: `@reference/harness.md`; `scripts/deploy-harness.sh` / `.ps1`
- Managed files: `@.claude/rules/managed-file-deployment.md`, `@reference/managed-file-deployment.md`
- Deployment paths: `@.claude/rules/deploy-paths.md`
- Claude fan-out plan: `@plans/rules-fanout-claude.md`; rules and skills
  fan-out plan: `@plans/skills-and-rules-fanout.md`
- Skills: `@reference/skills.md`
- Cursor: `@reference/cursor-practices.md`; `scripts/setup-user-cursor.sh` / `.ps1`
- Antigravity: `@reference/tool-ops-antigravity.md`; `shared/antigravity/rules/aitools-bootstrap.md`; `scripts/setup-user-antigravity.sh` / `.ps1`
- Model user rule: `shared/rules/delegation.md` (the only maintained copy; the dotprofile `claude/rules/delegation.md` is legacy)
