# Delegation reference

## Intent

### Purpose

Catalog the delegation artifacts `aitools` supports — rules, skills, and hooks
— and preserve the historical decisions ledgers, D-DEL15 manual fallback roots,
hook mechanics, and Wave 2B carry-forward clauses moved out of the trimmed
always-on delegation rules.

### Scope

Artifact map, trimmed rule summaries, full historical decisions ledgers
(`delegation.md` and `subagent-first.md`), historical D-DEL6 reconciliation
prose, deferred Wave 2B (`Me7bd-014`) carry-forward clauses, skill inventory,
hook mechanics, and tests.

### Audience

Every agent writing a delegation prompt, executing as a delegate, migrating
deferred clauses in Wave 2B (`Me7bd-014`), or changing a delegation rule,
skill, or hook in any repo.

v1.1 (2026-12-29): absorbs the `delegation.md` and `subagent-first.md`
decisions ledgers, `subagent-first.md` v1.2-v1.3 history, D-DEL15 fallback
directory roots (Commander RFI 12), combined D-DEL6 precedence levels
(Commander RFI 13), and Wave 2B (`Me7bd-014`) carry-forward items.
v1.0 (2026-12-19). A version, not a draft (D-DEL5).

The rules stay the lean always-loaded duty. This file is the inventory,
provenance ledger, and implementation detail. Every claim below cites the file
it comes from.

## Artifact map

| Kind | Artifact | Role |
| --- | --- | --- |
| Rule | `shared/rules/delegation.md` | Governing principle, five-harness `/delegate` trigger, standing invariants (D-DEL5, D-DEL6, D-DEL15, `RFI 1d6c-5/6`), and guard self-enforcement |
| Rule | `shared/rules/subagent-first.md` | Recursive default to delegate work exceeding a few quick turns, whole-PR delegation, `prompt-turn.md` 7.1 seam, and always-on red flags |
| Rule | `shared/rules/scratch.md` | Session scratch placement invariant and `/scratch` trigger |
| Skill | `shared/skills/delegate/SKILL.md` | Single body of delegation practice (D-DEL7) |
| Skill | `shared/skills/scratch/SKILL.md` | Scratch paths and overridable subagent defaults |
| Skill | `shared/skills/handoff/SKILL.md` | Handoff is not delegated unless the commander asks |
| Reference | `reference/handoff-reference.md` | `/handoff` harness support, tests, quality criteria, accepting-agent walkthrough |
| Skill | `shared/skills/mission-control/SKILL.md` | Monitor running missions after launch |
| Skill | `shared/skills/planning/SKILL.md` | Session batching; not the delegation contract |
| Hook | `shared/hooks/ait_hooks/hooks/subagent_skills_list.py` | D-DEL15 skills-list injector |
| Hook | `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` | Remind and score subagent prompts |
| Hook | `shared/hooks/legacy/workflow-delegation-guard.sh` | Remind and score workflow / Execute prompts |
| Hook | `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` | Deny blocked subagent types |

## Rules

Shared rules deploy from `shared/rules/` to `~/.aitools/rules/`, then fan out
to Claude Code and Cursor / Grok Build. Antigravity reads them through its
bootstrap plugin (`reference/rules.md`).

### `shared/rules/delegation.md`

The only maintained delegation rule (commander, 2026-11-15; `reference/rules.md`
v1.5). Trimmed in v1.1 (`#261` Option 3) to hold only the governing principle,
the mandatory `/delegate` trigger across all five harnesses (Claude Code
`Agent`/`Workflow`, Grok Build `Task`/`Execute`, Antigravity
`invoke_subagent`/`run_workflow`/`swarm`, Codex `spawn_agent`, OpenCode
`subagent`), compact standing invariants (D-DEL5, D-DEL6 four precedence levels
with combined level 2 per Commander RFI 13, `RFI 1d6c-5`/`RFI 1d6c-6`, and a
2-line D-DEL15 `subagent-skills-list` clause), and guard self-enforcement. Per
Commander RFI 12 (2026-12-29), D-DEL15 manual fallback directory paths moved
out of `delegation.md` into this reference (and Wave 2B `/delegate`). Hook file
paths, events, matchers, budgets, per-harness delivery, and the full decisions
ledger live in this reference.

### Required context

The read-list contract lives in `/delegate` "required-context". Routine
delegates get the always-required items: `/delegate`, named `.md` files, scoped
rule base directories, `/scratch`, and skills front matter (RFI `1d6c-6`). A
parent-supplied skills front-matter list **satisfies D-DEL15**
(`shared/rules/delegation.md`).

### `shared/rules/subagent-first.md`

Trimmed always-on rule establishing subagent-first execution as the recursive
default for work exceeding a few quick, low-context turns, including script
flexibility, whole-PR-objective delegation, leaf-batch base case (2-3 files),
nesting-cap fallback (`UCI: Smaller batches`, caps in `/tool-ops`), the
1-sentence `prompt-turn.md` item 7.1 seam, and 3 always-on red-flag bullets
(`shared/rules/subagent-first.md`, RFI `1d6c-7a` / `1d6c-7b`, commander
2026-12-20). Its decisions ledger, v1.2-v1.3 history, D-DEL6 reconciliation
prose, and Wave 2B carry-forward clauses live below.

### `shared/rules/scratch.md`

Trimmed always-on scratch placement invariant and `/scratch` trigger. The old
rigid `Delegation duty` section was dropped so `shared/rules/scratch.md` aligns
with the overridable subagent defaults in `shared/skills/scratch/SKILL.md`.
Hook mechanics live in `reference/scratch-reference.md`.

## Historical decisions ledgers

Moved verbatim from `shared/rules/delegation.md` and
`shared/rules/subagent-first.md` so no provenance is lost while always-on user
rules stay lean.

### `delegation.md` decisions ledger

| ID | Decision | Date | By |
| --- | --- | --- | --- |
| D-DEL1 | Delegation duty includes asking every delegate to write any `*.md` file with its name as a prefix (e.g. `M03af-001-report.md`), on all platforms and in all environments | 2026-10-05 | commander |
| D-DEL2 | A delegation rule exists (`shared/rules/delegation.md`) | 2026-10-05 | commander |
| D-DEL3 | A delegation skill exists (`/delegate`) | 2026-10-05 | commander |
| D-DEL4 | A delegate that produces a code change owns shipping it: it pushes its own branch and opens the PR. It does not hand the push back to the delegating agent or wait on the user | 2026-10-21 | commander |
| D-DEL5 | Delegates and agents write documents and changes as versions (v1.0, v1.1, ...) in their final location, never as "drafts". Protected files are written as a version and committed; the commander reviews the diff after (review-after). His after-the-fact approval of the text replaces the pre-write draft gate. Outward-facing or destructive actions (merging, tagging, deleting, publishing) still need his explicit order or confirmation | 2026-10-26 | commander |
| D-DEL6 | Conflicting instructions resolve in order across four precedence levels (updated 2026-12-29 per RFI 13 to combine level 2 and standardize on "precedence levels"): 1) the commander's own words, newest first (recent session transcripts, and the rules, standing orders, and decision records that record his words); 2) the delegating agent's instructions, delegation prompt, and mission brief — newest first; 3) session and subagent transcripts, newest first; 4) harness artifacts (rules, skills, CLAUDE.md files, reference files, and hooks — repo scope wins over user scope; `aitools` wins over Superpowers). A prompt cannot loosen a rule unless it quotes the commander. Never drop a mandated skill or rule silently | 2026-10-26 (updated 2026-12-29) | commander |
| D-DEL7 | `/delegate` is the single body of delegation practice (the shared mission packet is merged into it). The rule holds only the standing invariants and the trigger, and never duplicates the skill. Every agent at every level loads `/delegate` before every agent, subagent, and workflow call | 2026-10-26 | commander |
| D-DEL8 | The delegating agent writes the delegate's mission objectives verbatim and explicitly in the delegation prompt, so the mission is in the delegate's context. Recursively: a delegate that delegates does the same for each of its delegates, through the whole chain of command | 2026-11-15 | commander |
| D-DEL9 | A delegate reports a blocker (something that stops it from accomplishing an objective) to its delegating agent as soon as it finds it, with a recommended course of action. It does not hold it for the final report, where it records it again. Standing duty of every delegate on every mission; a mission brief does not restate it | 2026-11-15 | commander |
| D-DEL10 | The delegating agent writes a mission brief file for every delegate (issue #180 schema). Place it with `/scratch` in `<scratch-dir>` as `M<ssid4>-<NNN>-<mission-title>-brief.md`. The prompt gives the brief's path and the explicit instruction to read it in full, line by line, before any other work. Naming: `/delegate` "Mission brief file" | 2026-11-15 | commander |
| D-DEL11 | A delegate's final report is its after action review (AAR, issue #180 schema). Free-text lines fold into its nodes: denied write or other blocker -> deviation; `CONFLICT:` -> ambiguity; `INCIDENT:` -> observation; PR URLs and files -> an objective's deliverables | 2026-11-15 | commander |
| D-DEL12 | Only structured content goes in the mission brief. Unstructured content, such as facts or background, goes in the body of the delegation prompt, outside the brief | 2026-11-15 | commander |
| D-DEL13 | Every delegate loads `/delegate` at start, before any other work, so standing duties (conflict priority, `WRITE_BLOCKED`, reporting blockers at once, objectives verbatim down the chain) reach it from the skill and `shared/rules/delegation.md`. A mission brief does not restate them | 2026-11-15 | session agent dbd05b0c, review after (D-DEL5) |
| D-DEL14 | When a mission stops short or its outcome is ambiguous or vague, the delegating agent brings clarity and does not assume: it reads the delegate's transcript directly or launches a mission to find out, then takes the appropriate action, and applies the prompt-turn checklist when it thinks it is done. Commander: "the delegating agents duty is to bring clarity and not assume, by reading transcript directly or launching mission, then take appropriate action ad always applly per prompt turn when it thinks its done." Practice: `/delegate` "When a mission stops short or its outcome is unclear" | 2026-12-08 | commander |
| D-DEL15 | Every delegate gets the available-skills list from a hook that gathers it at run time by iterating skill directories. `shared/rules/delegation.md` names the hook and what it does and points delegates without a list to `/delegate` and this reference (updated 2026-12-29 per RFI 12 to move fallback directory paths out of the always-on rule). Original Commander wording (GB-5, plans/grok-build-context-management.md): "hook that computes and gathers the skills list dynamically through iteration.  rule should mention hook and what it does and if nothing was injected ask agent to gather skills list into context by giving it path of harness and repo skills directories" | 2026-12-10 (updated 2026-12-29) | commander |
| RFI 1d6c-5 | Treat superpowers skills as available when installed; use `writing-skills` and `writing-plans` for rules, skills, briefs, and plans; on any conflict, this harness wins, delegation conflicts first | 2026-12-10 | commander |
| RFI 1d6c-6 | Default routine delegates to Option (b) read depth: `/delegate`, user-scope and repo-scope `CLAUDE.md`/`AGENTS.md`/`GEMINI.md`, user-scope and repo-scope rules, `/scratch`, and task skills; compact skills front matter for remaining skills, hooks, and optional packs. Harness-audit missions read every skill and hook file | 2026-12-10 | commander |
| RFI 12 | Remove fallback skill directory paths from always-on `shared/rules/delegation.md` (keep them in this reference and `/delegate`); explicitly name all five harnesses' agent, subagent, and workflow launch tools in `shared/rules/delegation.md` | 2026-12-29 | commander |
| RFI 13 | Combine old D-DEL6 #2a/#2b into precedence level 2 (delegating agent's instructions, delegation prompt, and mission brief — newest first) and standardize terminology on "precedence levels" | 2026-12-29 | commander |

### `subagent-first.md` decisions ledger and history

History preserved from `shared/rules/subagent-first.md`:

- **v1.3 (2026-12-20)**: When asked for the broad complete PR objective, the
  session agent prompts a subagent with that whole objective. The shipping
  subagent launches its own TDD, verifier, and GitHub Actions watcher
  subagents. Added the matching red-flag example.
- **v1.2 (2026-12-11)**: Established recursive subagent-first rule in
  `shared/rules/subagent-first.md` with leaf base case, nesting-cap fallback,
  and D-DEL6 reconciliation.

| ID | Decision | Date | By |
| --- | --- | --- | --- |
| RFI 1d6c-7a | Use subagent-first execution, delegating as much as possible when tasks are not a few quick agentic turns that do not take up much context; applies recursively at every level | 2026-12-10 | commander |
| RFI 1d6c-7b | Broad directive with flexibility on how to comply — do not micromanage delegation; the agent decides when a focused script (e.g., Perl/Python) fits better than delegating | 2026-12-10 | commander |
| RFI 1d6c-8 | Ship in `shared/rules/` so every repo and harness receives it | 2026-12-10 | commander |
| commander 2026-12-20 | Use subagents to ship PRs, including nested subagents for TDD, verifiers, and GitHub Actions watchers. A session agent asked for the broad complete PR objective prompts a subagent to handle that whole objective. | 2026-12-20 | commander |

### Historical D-DEL6 reconciliation (`subagent-first.md`)

Under D-DEL6 precedence level 1 (newest commander words win), RFI 1d6c-7a/7b
(2026-12-10) reconciled these seams with older harness prose:

- **`prompt-turn.md` item 7.1 ("Never hand drafting to a delegate")**: Bars
  handing off unframed drafting whose conversation and sources exist only in
  the caller's session. Does **not** bar delegating self-contained authoring or
  refactoring batches (2-3 docs or modules with a shared contract and
  exemplars) where each delegate loads its own sources and runs
  `prompt-turn.md` items 7-11 in its own thinking for its scoped deliverable.
- **`CLAUDE.md` 1M context window and `UCI: Subagent context gap`**: Large
  context capacity is for depth and fidelity within a scoped mission, not
  hoarding delegable multi-file work inline. The subagent context gap is closed
  by passing brief `required-context` (`/delegate` "required-context"), not by
  keeping coding or authoring inline. Tokens are cheap, the commander's time is
  scarce, and `/delegate` imposes no delegate budget.

## Deferred Wave 2B (`Me7bd-014`) carry-forward

Clauses moved out of `shared/rules/delegation.md` and
`shared/rules/subagent-first.md` during Wave 1B (`Me7bd-010`) so `Me7bd-014`
can migrate them cleanly into `shared/skills/delegate/SKILL.md`,
`shared/skills/delegate/references/shipping.md`, and
`shared/skills/planning/SKILL.md` without losing any nuance.

### Shared-PR shipping boundary and nested shipping subagents

Target in Wave 2B: `shared/skills/delegate/references/shipping.md`.

- **Shipping a PR is a subagent mission (commander 2026-12-20)**: When the
  commander asks for the broad complete PR objective, the session agent prompts
  a subagent to handle that whole objective: implement, test, verify, open or
  update the pull request, and watch GitHub Actions through to green. The
  session agent keeps its context for orchestration, the shared contract,
  verification of the return, and synthesis. The shipping subagent launches its
  own nested subagents for TDD, independent verifiers, GitHub Actions watchers,
  and similar work within the harness nesting cap.
- **Sequential delegation and shared-PR boundary**: Where repo rules restrict
  parallel edits (for example, `aitools` code under `scripts/` and
  `shared/hooks/` in `shared/skills/delegate/references/aitools-repo.md`), use
  **sequential** sub-delegates rather than collapsing a multi-file change into
  one inline context. When a shipping subagent delegates slices of one PR,
  assign disjoint file ownership and state the shipping boundary explicitly
  (for example, the shipping subagent verifies and ships one unified PR,
  overriding D-DEL4 per-delegate PRs).

### `subagent-first` rationalizations and red flags

Target in Wave 2B: `shared/skills/planning/SKILL.md` (`## Subagent
Coordination`, deduplicated to 8 rows after dropping the deleted ghost-phrase
row).

| Excuse | Reality |
| --- | --- |
| "`prompt-turn.md` 7.1 forbids handing drafting to a delegate" | 7.1 bars unframed handoffs of conversation-only context, not scoped authoring batches where each delegate holds its sources and drafts in its own thinking. |
| "It fits in my 1M context window (`CLAUDE.md` says use all of it)" | Capacity is for fidelity inside a scoped task, not hoarding multi-file work; large inline batches lose parallelism and invite rule drift (`UCI: Smaller batches`). |
| "Parallel edits are restricted on these code files, so I'll edit them all inline" | Parallel edits are restricted, not delegation itself; run sequential sub-delegates with fresh contexts per batch. |
| "Only N files left; I already read the first part and have the voice warm" | Sunk cost. What you already read becomes the shared contract and exemplar to brief parallel delegates — not a reason to absorb the rest inline. |
| "Spawning subagents adds preload and coordination overhead" | Tokens are cheap and there is no delegate budget (`/delegate`); delegates compress wall-clock time when parallel and protect context freshness and rule fidelity even when sequential. |
| "I'm already a level-1 delegate, so the commander's context is clean" | Subagent-first applies recursively until work reaches a cohesive leaf batch or a harness nesting cap. |
| "Broad directive with flexibility lets me do this heavy batch inline" | Flexibility is on *how* to comply (script vs delegate, batch shape), not on executing heavy non-scriptable multi-file workloads inline. |
| "I'll just handle this PR myself; the steps are small" | When asked for the broad complete PR objective, prompt a subagent with that whole objective. The shipping subagent launches its own TDD, verifier, and GitHub Actions watcher subagents. |

Full 5-bullet red-flags list (pause and delegate):

- Starting to read or refactor several substantial, non-scriptable files
  sequentially in one context.
- Citing `prompt-turn.md` 7.1, the 1M context window, `UCI: Subagent context
  gap`, or no-parallel-code rules to keep a heavy multi-file batch inline.
- Saying "only N files left" when the remaining slice is still heavy multi-turn
  work.
- Drafting everything inline and spawning delegates only to write files to
  disk.
- Session agent asked for the broad complete PR objective, then doing the PR
  micro-tasks itself (edit a file, run a test, watch a GitHub Actions check)
  instead of prompting a subagent to handle that whole objective.

### Standing `/delegate` migrations (`RFI 1d6c-5`, `RFI 1d6c-6`, D-DEL15)

Target in Wave 2B: `shared/skills/delegate/SKILL.md`.

- `RFI 1d6c-5`: Treat installed Superpowers skills (`writing-skills`,
  `writing-plans`) as available; `aitools` wins conflicts, delegation conflicts
  first.
- `RFI 1d6c-6`: Explicitly name Option (b) read depth for routine delegates and
  state that harness-audit missions read every skill and hook file.
- `D-DEL15` (Commander RFI 12): Carry the manual skill-directory fallback roots
  (documented in `### Skills list — subagent-skills-list (D-DEL15)` below) so
  delegates without a `[skills-list]` block or parent Option (b) list find them
  via `/delegate` as RC001.

## Skills

User-level skills live in `shared/skills/` and deploy through
`~/.aitools/skills/` (`reference/skills.md`). Project skills in
`.claude/skills/` load only in `aitools` sessions.

### `/delegate` — `shared/skills/delegate/SKILL.md`

D-DEL3 and D-DEL7: `/delegate` is the single body of delegation practice. The
core file is the harness-neutral doctrine: ten prompt elements, the
mission-brief schema, shipping (D-DEL4), AAR hand-back (D-DEL11), D-DEL14
recovery, and recursion (`shared/skills/delegate/SKILL.md`). Load it before
every launch (D-DEL7, D-DEL13).

Progressive-disclosure references beside that `SKILL.md`:

| File | Contents |
| --- | --- |
| `shared/skills/delegate/references/claude-code.md` | Claude Code launch, transcripts, limits |
| `shared/skills/delegate/references/grok-build.md` | Grok Build `Task` / `Execute`, depth 5, `SendToAgent` |
| `shared/skills/delegate/references/antigravity.md` | Antigravity launch, `send_message` hand-back, Option (b) and D-DEL15 |
| `shared/skills/delegate/references/aitools-repo.md` | `aitools`-repo paths, direct-to-main, checks |
| `shared/skills/delegate/references/prompt-skeleton.md` | Copy-paste prompt with all ten elements |
| `shared/skills/delegate/references/shipping.md` | Worktree, commit, PR, CI, and review recipe |

`shared/skills/delegate/tests/expected-behaviors.md` records the skill's
expected behaviors.

### Related skills

- `/scratch` (`shared/skills/scratch/SKILL.md`): how a delegate finds or
  creates its scratch directory.
- `/handoff` (`shared/skills/handoff/SKILL.md`): the session agent writes the
  handoff; no delegates and no artifacts unless the commander asks. Harness
  support, tests, quality criteria, and the accepting-agent walkthrough:
  `reference/handoff-reference.md`.
- `/mission-control` (`shared/skills/mission-control/SKILL.md`): monitor
  missions after they are launched. Launching stays with the delegating agent.
- `/planning` (`shared/skills/planning/SKILL.md`): session and batch strategy.
  Not the delegation contract.
- `/glossary` (`.claude/skills/glossary/SKILL.md`, `aitools` sessions):
  governed terms `delegate`, `delegating agent`, `delegation duty`,
  `mission brief`, `after action review`.

## Hooks

Canonical sources live under `shared/hooks/`. `deploy-harness` copies the tree
to `~/.aitools/hooks/`. `scripts/register-hooks.py` registers
`shared/hooks/dispatch.py` into each harness (`reference/harness.md`;
`shared/hooks/hooks-manifest.json`). `dispatch.py` is the multiplexed entry
point: it adapts the native event, runs the manifest-selected hooks, and writes
the harness wire format (`shared/hooks/dispatch.py`).

Rollout is observe-then-enforce (`.claude/rules/hook-rollout.md`). Current
modes are in `shared/hooks/hooks-manifest.json`.

### Skills list — `subagent-skills-list` (D-DEL15)

Module: `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`, invoked via
`shared/hooks/dispatch.py`. Strictly child-scoped: never on parent `PreToolUse`
(`subagent_skills_list.py` intent).

On a child start it discovers existing skill roots, reads each `SKILL.md`
frontmatter, and injects a `[skills-list]` block: each skill's name,
description, and `SKILL.md` directory. Descriptions shrink on a `160..60, 0`
ladder so the block fits a 9,000-character budget; if that is still over
budget, entries drop from the tail of the listed set (`BUDGET_CHARS`,
`_DESC_CAPS`, `_format_skills_text` in `subagent_skills_list.py`). Scan depth
is 3 (`MAX_SCAN_DEPTH`). The list says what exists. The delegation prompt still
names every skill the delegate must load, with its `SKILL.md` path (`/delegate`
element 3; `shared/rules/delegation.md`).

**Roots, in precedence order** (`_discover_roots` in `subagent_skills_list.py`):

1. Project: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
   `<repo>/.cursor/skills/`, `<repo>/.agents/skills/` (retired-manifest check
   off; skipped when project root equals `HOME`)
2. User / harness: `~/.claude/skills/`, `~/.aitools/skills/`,
   `~/.cursor/skills/` (retired names from
   `~/.aitools/skills/.aitools-skills-manifest` are dropped)
3. Grok: `$GROK_HOME/skills/` and `$GROK_HOME/bundled/skills/`, else
   `~/.grok/skills/` and `~/.grok/bundled/skills/`
4. Antigravity: `~/.gemini/config/skills/`, skills of enabled plugins under
   `~/.gemini/config/plugins/`, and `~/.gemini/antigravity/builtin/skills/`

**Manual gather-yourself fallback (D-DEL15, moved from `delegation.md` per
Commander RFI 12)**: If context has neither a `[skills-list]` block nor a
parent-supplied Option (b) compact skills list (hook not deployed, not
delivered, or failed), list `SKILL.md` files one to three levels down in each
existing directory below, read `name` and `description` in frontmatter, and
read the `SKILL.md` of every skill the task needs:

- Repo skills: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
  `<repo>/.cursor/skills/`, `<repo>/.agents/skills/`
- Harness skills (`aitools` and Superpowers): `~/.aitools/skills/`,
  `~/repos/superpowers/skills/` (when installed — the hook does not scan
  `~/repos/superpowers/skills/`, while this manual fallback does)
- User skills: `~/.claude/skills/`, `~/.cursor/skills/`, `~/.grok/skills/`,
  `~/.grok/bundled/skills/`, `~/.gemini/config/skills/`

On Windows, user and harness directories live under `%USERPROFILE%\` (for
example `%USERPROFILE%\.aitools\skills\` and
`%USERPROFILE%\.gemini\config\skills\`). If the hook cannot build the list, the
`[skills-list]` block names the directories that exist and tells the delegate
to gather the list (`_fallback_text` in `subagent_skills_list.py`; D-DEL15).

**Per-harness delivery** (`shared/hooks/hooks-manifest.json`):

| Manifest id | Harness | Event | State |
| --- | --- | --- | --- |
| `subagent-skills-list` | Claude Code | `subagent_start` | injects the `[skills-list]` block when the subagent starts (`evaluate` in `subagent_skills_list.py`; `RELEASE_NOTES.md` v0.79.0) |
| `subagent-skills-list-grok` | Grok Build (`grok-tui`) | `post_tool_use` | A Grok Build subagent gets no skills list at launch (`reference/tool-ops-grok-build.md`). The hook header states that Grok Build delivers no SubagentStart context (`subagent_skills_list.py`). The same module adds the block to the first child tool-call result, once per subagent, via an atomic `O_EXCL` marker (`_claim_grok_child_delivery`). No tool call -> no block. Isolated measurement: grok 2.0.15 (`RELEASE_NOTES.md` v0.79.0) |
| `subagent-skills-list-antigravity` | Antigravity | `pre_model` (code also accepts `session_start`) | registered with `antigravity_enabled: false` until a live canary confirms child firing; `evaluate` returns silent allow while that flag is false, and on `pre_model` only when `invocation_num == 0` (`hooks-manifest.json`; `subagent_skills_list.py`) |

Always allow (exit 0). Fail mode open (`hooks-manifest.json`). Telemetry
`src: "ssl"` (`subagent_skills_list.py` intent).

Option (b) reconciliation (RFI `1d6c-6`): a parent-supplied compact skills list
in the prompt satisfies D-DEL15. The delegate then skips the manual directory
scan unless the mission is a harness audit or needs a directory the list does
not cover (`shared/rules/delegation.md`; `/delegate` "required-context").

### Delegation duty guard — `delegation-duty-guard`

Module: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`. PreToolUse on
capability `subagent`. Manifest harnesses: Claude Code, Antigravity, Cursor,
Grok Build, Codex. Mode: observe on every listed harness
(`hooks-manifest.json`).

On a subagent launch it reminds the caller to load `/delegate` and scores
`event.prompt` against the eight `/delegate` v2.0 elements via
`shared/hooks/ait_hooks/lib/delegation_scorer.py`: `identity`, `rules`,
`skills`, `OL`, `conflict`, `WRITE_BLOCKED`, `access`, `md-prefix`
(`delegation_scorer.py` `ALL_ELEMENTS`). Telemetry `src: "ddg"`
(`delegation_duty_guard.py` intent). Observe mode never blocks
(`.claude/rules/hook-rollout.md`).

Capability tool names (`hooks-manifest.json` `capabilities.subagent`): Claude
Code `Agent|Task`, Antigravity `invoke_subagent`, Cursor `Task`, Grok Build
`spawn_subagent`, Codex `Agent`.

Reminder text (`delegation_duty_guard.py` `REMINDER`): load `/delegate` before
every Agent and Workflow call; the prompt must tell the delegate to read every
user- and project-scope rule and `CLAUDE.md`, load `/delegate`, and pass both
on.

### Workflow delegation guard — `workflow-delegation-guard`

Script: `shared/hooks/legacy/workflow-delegation-guard.sh`,
`runner: "subprocess"` via `dispatch.py`. PreToolUse matcher `Workflow|Execute`
on Claude Code and Grok Build. Mode: observe (`hooks-manifest.json`). Legacy
bash hook, exempt via `HAK-12` (`reference/cross-platform-detail.md`).

Claude Code fires one PreToolUse(Workflow) with the whole script; Grok Build
fires one PreToolUse(Execute) with the cell. No event fires per `agent()` or
`host.agent()` call, so the hook parses the script
(`workflow-delegation-guard.sh` intent). A Perl lexer finds each `agent()` call
site in a Workflow script and each `host.agent()` call site in an Execute cell,
then scores each prompt with the same eight elements. Workflow
`tool_input.script` or `scriptPath`; Execute `tool_input.code`. Parse cap
512 KB. Observe: reminder plus per-call-site summary on stdout
`additionalContext` (Claude Code, 4,000-character cap) and stderr. Enforce (not
current): exit 2 when any checked prompt misses an element
(`workflow-delegation-guard.sh`).

Antigravity `run_workflow` is a workflow capability in the manifest, but this
subprocess hook is registered only for Claude Code and Grok Build
(`hooks-manifest.json`).

### Blocked subagent types — `blocked-subagent-guard`

Module: `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`. PreToolUse on
`subagent`, Claude Code. Mode: Claude Code enforce, default observe
(`hooks-manifest.json`). Denies built-in types `claude-code-guide` and
`Explore` unless `config["blocked_types"]` overrides
(`blocked_subagent_guard.py` intent). Claude Code deny is exit 0 plus
`permissionDecision: "deny"` (`.claude/rules/hook-rollout.md`).

### Adjacent guards named by the delegation rule

When delegation hooks are not deployed or run in observe mode, agents
self-enforce the active guards `standing-order-guard`, `delegation-duty-guard`,
`glossary-skill-guard`, and `sh-file-fixup` (`shared/rules/delegation.md`
"Standing invariants"). Those first, third, and fourth hooks are not
delegation-specific; their sources are
`shared/hooks/ait_hooks/hooks/standing_order_guard.py`,
`shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, and
`shared/hooks/ait_hooks/hooks/sh_file_fixup.py`.

### Tests

- `tests/hooks/test-delegation-duty-guard.sh`
- `tests/hooks/test-workflow-delegation-guard.sh`
- `tests/hooks/test-subagent-skills-list.sh`
- `tests/hooks/test-ait-hooks-guards.py`
- `tests/harness-db/test-delegation-score.py`

## Cross-references

Repo-relative paths:

- `shared/rules/delegation.md`
- `shared/rules/subagent-first.md`
- `shared/rules/scratch.md`
- `shared/rules/prompt-turn.md`
- `shared/skills/delegate/SKILL.md`
- `shared/skills/delegate/references/claude-code.md`
- `shared/skills/delegate/references/grok-build.md`
- `shared/skills/delegate/references/antigravity.md`
- `shared/skills/delegate/references/aitools-repo.md`
- `shared/skills/delegate/references/prompt-skeleton.md`
- `shared/skills/delegate/references/shipping.md`
- `shared/skills/delegate/tests/expected-behaviors.md`
- `shared/skills/scratch/SKILL.md`
- `shared/skills/handoff/SKILL.md`
- `reference/handoff-reference.md`
- `shared/skills/mission-control/SKILL.md`
- `shared/skills/planning/SKILL.md`
- `.claude/skills/glossary/SKILL.md`
- `shared/hooks/dispatch.py`
- `shared/hooks/hooks-manifest.json`
- `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`
- `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`
- `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`
- `shared/hooks/ait_hooks/lib/delegation_scorer.py`
- `shared/hooks/legacy/workflow-delegation-guard.sh`
- `shared/hooks/ait_hooks/hooks/standing_order_guard.py`
- `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`
- `shared/hooks/ait_hooks/hooks/sh_file_fixup.py`
- `scripts/register-hooks.py`
- `tests/hooks/test-delegation-duty-guard.sh`
- `tests/hooks/test-workflow-delegation-guard.sh`
- `tests/hooks/test-subagent-skills-list.sh`
- `tests/hooks/test-ait-hooks-guards.py`
- `tests/harness-db/test-delegation-score.py`
- `reference/rules.md`
- `reference/skills.md`
- `reference/harness.md`
- `reference/scratch-reference.md`
- `reference/tool-ops-claude-code.md`
- `reference/tool-ops-grok-build.md`
- `reference/tool-ops-antigravity.md`
- `reference/cross-platform-detail.md`
- `reference/README.md`
- `.claude/rules/hook-rollout.md`
- `RELEASE_NOTES.md`
- `CLAUDE.md`
