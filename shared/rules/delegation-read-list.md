## Delegation Read List and Superpowers Precedence

**Intent**: **Purpose**: Define the required read-list contract, category
handling instructions, superpowers precedence, and recursive pass-down block
that every delegation prompt carries so delegates across every harness start
with consistent rules, skills, hooks awareness, and conflict resolution.
**Scope**: Startup read order, the Option (b) default read list vs
harness-audit full read, worktree rule shadowing, what a delegate does with
each category, superpowers availability and aitools-wins conflict precedence,
and recursive pass-down structure. NOT the ten delegation elements, mission
briefs, shipping, or verification (`/delegate` skill; aitools
`shared/rules/delegation.md`). NOT when to delegate vs script or work inline
(aitools `shared/rules/subagent-first.md`). **Audience**: Every agent writing a
delegation prompt or executing as a delegate, at every level, in every repo,
platform, and harness.

v1.2 (2026-12-11).

### Decisions

| ID | Decision | Date | By |
|----|----------|------|----|
| RFI 1d6c-5 | Treat superpowers skills as available; use `writing-skills` and `writing-plans` extensively for rules, skills, briefs, and plans; on any conflict, aitools wins (delegation conflicts above all) | 2026-12-10 | commander |
| RFI 1d6c-6 | Default routine delegates to Option (b) read depth (full rules, CLAUDE.md, `aitools.md`, adaptation/tool-ops ref, `/delegate`, `/scratch`, and task skills; compact lists for remaining skills, hooks, and superpowers skills); reserve full reads of every skill and hook file for harness-audit missions | 2026-12-10 | commander |
| RFI 1d6c-8 | Ship in aitools `shared/rules/` so every repo and harness receives it | 2026-12-10 | commander |

### Required delegation prompt contract

Every delegation prompt (subagent launch, workflow `agent()` prompt, background
or cloud mission) includes four explicit parts in order:

#### 1. Explicit read list (absolute paths, read in full before work)

Require full reads in startup order — (1) mission brief line by line (D-DEL10),
(2) `/delegate` `SKILL.md` first (D-DEL13), (3) all remaining listed files —
continuing with `offset`/`limit` (Claude Code) or `ByteOffset` and
`StartLine`/`EndLine` (Antigravity, which caps `read_file` at 800 lines or
46,080 bytes per call) whenever a read tool truncates:

- **Skills (full read):** `/delegate` (`SKILL.md`, plus the active harness
  reference in `shared/skills/delegate/references/` when needed), `/scratch`
  (`SKILL.md`), and every task-specific skill the mission uses. When a mission
  edits or tests skills in a git worktree, substitute the worktree `SKILL.md`
  paths so delegates do not read stale deployed copies.
- **User scope (full read):** `~/.claude/CLAUDE.md` and every
  `~/.claude/rules/*.md` excluding `*.bak.*` backup copies (expanded to
  absolute paths; on Windows/Grok Build/Antigravity use the active
  platform/harness equivalents). When a mission edits or tests rules in
  a git worktree, substitute or append the worktree rule paths so delegates do
  not read only stale deployed copies.
- **Project scope (full read, when present):** `<repo>/CLAUDE.md`, every
  `<repo>/.claude/rules/*.md` (excluding `*.bak.*`), any nested `CLAUDE.md` in
  working directories, and aitools `reference/aitools.md` (via the aitools
  clone or `~/.aitools/reference/aitools.md` when harness orientation applies).
- **Harness adaptation (full read):** the active harness adaptation map or
  `/tool-ops` operational reference when running outside Claude Code (for
  example `~/.aitools/reference/tool-ops-antigravity.md` or
  `~/.aitools/reference/tool-ops-grok-build.md`, or the repo copy when working
  in aitools).
- **Remaining skills, hooks, and superpowers:**
  - *Routine delegates (Option b, default):* compact lists (names, triggers,
    absolute paths) for remaining aitools skills, active hooks, and
    superpowers skills (`~/repos/superpowers/skills/*/SKILL.md` when
    installed). Pass the session's generated list files by absolute path (or
    generate them in session scratch from `SKILL.md` frontmatter and
    `~/.claude/settings.json` hooks — falling back to aitools
    `shared/hooks/hooks-manifest.json` when `~/.claude/settings.json` is
    absent — if absent in the current session). **Option (b) satisfies
    D-DEL15** (`shared/rules/delegation.md`): when the parent supplies this
    compact skills list, the delegate does NOT re-run D-DEL15's manual
    directory scan unless the mission is a harness audit or needs skills from
    a directory not covered by the supplied list.
  - *Harness-audit missions (full read):* every skill `SKILL.md` and hook
    script by absolute path.

#### 2. What to do with each category

State explicitly in the prompt how the delegate uses each category:

- **`CLAUDE.md` and rules:** Binding directives. Adapt Claude Code specifics to
  the active harness via the adaptation map and `/tool-ops`.
- **aitools skills:** Follow the full `SKILL.md` for `/delegate`, `/scratch`,
  and task skills. Read any other listed skill's `SKILL.md` in full if its
  trigger arises.
- **aitools hooks:** On harnesses where Claude Code hooks do not execute
  automatically, self-enforce the active checks (especially
  `standing-order-guard`: no `&&`, `||`, `;`, `$(...)`, backticks, 4+ line
  commands, or `rm` globs). Read a hook script in full if the task depends on
  its exact logic.
- **Superpowers skills:** Treat as available (`~/repos/superpowers/skills/*/SKILL.md`
  when installed); read a skill's full `SKILL.md`
  when triggered. Apply `writing-skills` TDD (RED -> GREEN -> REFACTOR) when
  authoring or editing behavioral rules and skills, and apply `writing-skills`
  clarity principles and `writing-plans` structure to briefs and plans. On any
  conflict with aitools, **aitools wins — delegation conflicts above all**
  (D-DEL6): superpowers subagent-launching skills (e.g.,
  `subagent-driven-development`, `dispatching-parallel-agents`) remain bound by
  `/delegate` and this contract, and superpowers "MUST before ANY response"
  triggers never override the aitools prompt-turn checklist. If superpowers is
  not installed in the current environment, proceed with aitools rules/skills
  and record it in the AAR.

#### 3. Subagent-first execution directive

Include the recursive subagent-first directive (aitools
`shared/rules/subagent-first.md`).

#### 4. Recursive pass-down instruction

Instruct the delegate verbatim that whenever it launches any sub-delegate
(subagent or workflow), its delegation prompt MUST pass down parts 1 through 4
unchanged — explicit read list by absolute path (adding any task-specific
skills), category instructions, subagent-first directive, and this recursive
pass-down clause — so subagents of subagents receive the full contract.

### Cross-references

- Delegation duty, D-DEL1..D-DEL15, and delegation elements: aitools
  `shared/rules/delegation.md`; `/delegate` skill
- Subagent-first execution rule: aitools `shared/rules/subagent-first.md`
- Harness adaptation and tool limits: `/tool-ops` skill
- Ephemeral scratch files: `/scratch` skill; aitools `shared/rules/scratch.md`
- Prompt-turn checklist: aitools `shared/rules/prompt-turn.md`
