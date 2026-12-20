## Subagent-First Execution

**Intent**: **Purpose**: Establish subagent-first execution as the recursive
default for every agent whenever work exceeds a few quick, low-context turns,
while preserving agent judgment on when a quick script or inline action is
better. **Scope**: The execution-strategy default, agent flexibility on scripts
vs delegation, recursion base case and nesting-cap fallback, PR-shipping
execution strategy, reconciliation
with `prompt-turn.md` item 7.1 and `CLAUDE.md` guidance, and rationalization
counters. NOT delegation prompt mechanics, the eight elements, or shipping
duties (`/delegate` skill; aitools `shared/rules/delegation.md`). NOT the
required-context list or superpowers conflict precedence (`/delegate`
"required-context"). NOT session batching strategy
(`/planning` skill). **Audience**: Every agent — Session Commanders and
delegates at every nesting level — in every repo, platform, and harness.

v1.3 (2026-12-20): When asked for the broad complete PR objective, the
session agent prompts a subagent with that whole objective. The shipping
subagent launches its own TDD, verifier, and GitHub Actions watcher
subagents. Adds the matching red-flag example.
v1.2 (2026-12-11).

### Decisions

| ID | Decision | Date | By |
|----|----------|------|----|
| RFI 1d6c-7a | Use subagent-first execution, delegating as much as possible when tasks are not a few quick agentic turns that do not take up much context; applies recursively at every level | 2026-12-10 | commander |
| RFI 1d6c-7b | Broad directive with flexibility on how to comply — do not micromanage delegation; the agent decides when a focused script (e.g., Perl/Python) fits better than delegating | 2026-12-10 | commander |
| RFI 1d6c-8 | Ship in aitools `shared/rules/` so every repo and harness receives it | 2026-12-10 | commander |
| commander 2026-12-20 | Use subagents to ship PRs, including nested subagents for TDD, verifiers, and GitHub Actions watchers. A session agent asked for the broad complete PR objective prompts a subagent to handle that whole objective. | 2026-12-20 | commander |

### Governing principle

Default to **subagent-first execution**: delegate work whenever a task is more
than a few quick agentic turns that consume little context. Keep your own
context lean for orchestration, shared contracts, verification, and synthesis.
When asked for the broad complete PR objective, prompt a subagent to handle
that whole objective.

- **Broad directive with flexibility (no micromanagement):** You make the call
  on *how* to comply — including when a focused script (e.g., Perl or Python
  for mechanical scanning or extraction) finishes cleanly in a few turns
  without spawning delegates, how to slice batches, and when a small lookup or
  small single-file change belongs inline. If a "quick script" turns into
  multi-turn debugging or requires semantic judgment, stop and delegate.
  Flexibility covers *how* to comply efficiently, not a license to absorb
  heavy, multi-file, non-scriptable work inline.
- **Recursive at every level (with base case and cap fallback):** A delegate at
  level 1 or deeper follows this same rule and passes it down whenever the
  harness supports nesting; already being a delegate is not an exemption. Stop
  splitting once a delegate owns a cohesive, right-sized leaf batch (typically
  2-3 files per `/delegate` "Orchestrate, don't execute"). At a harness nesting
  cap or in a tool-restricted launch path (e.g., Claude Code web depth 1, level
  3, or Workflow `agent()`; Grok Build depth 5; Antigravity `research` or
  `browser` subagents), fall back to small verified batches inline
  (`UCI: Smaller batches`).
- **Shipping a PR is a subagent mission:** When the commander asks for the
  broad complete PR objective, the session agent prompts a subagent to handle
  that whole objective: implement, test, verify, open or update the pull
  request, and watch GitHub Actions through to green. The session agent
  keeps its context for orchestration, the shared contract, verification
  of the return, and synthesis. The shipping subagent launches its own
  subagents for TDD, independent verifiers, GitHub Actions watchers, and
  similar nested work, within the harness nesting cap.
- **Sequential delegation and shared PRs:** Where `/delegate` prohibits
  parallel edits (code in `scripts/` and `shared/hooks/`), use **sequential**
  sub-delegates rather than collapsing a multi-file change into one inline
  context. When the shipping subagent delegates slices of one PR, assign
  disjoint file ownership and state the shipping boundary explicitly
  (e.g., the shipping subagent verifies and ships one unified PR,
  overriding D-DEL4 per-delegate PRs).
- **No compliance theater:** Do not read an entire corpus and draft every
  change inline only to spawn subagents for mechanical disk writes. Delegate
  real, self-contained slices with a shared contract (`/delegate` "Share one
  contract"). Explicit no-delegate skills (such as `/handoff`) remain binding.

### Interaction with other harness rules (D-DEL6)

Under D-DEL6 Tier 1 (newest commander words win), RFI 1d6c-7a/7b (2026-12-10)
governs these seams with older harness prose:

- **`prompt-turn.md` item 7.1 ("Never hand drafting to a delegate"):** Bars
  handing off unframed drafting whose conversation and sources exist only in
  the caller's session. Does **not** bar delegating self-contained authoring or
  refactoring batches (2-3 docs or modules with a shared contract and
  exemplars) where each delegate loads its own sources and runs
  `prompt-turn.md` items 7-11 in its own thinking for its scoped deliverable.
- **`CLAUDE.md` 1M context window & `UCI: Subagent context gap`:** Large
  context capacity is for depth and fidelity within a scoped mission, not
  hoarding delegable multi-file work inline. `UCI: Subagent context gap`
  ("Prefer subagents for research") is closed by passing the mandatory read
  list (`/delegate` "required-context"), not by keeping
  coding or authoring inline. Tokens are cheap, the commander's time is scarce,
  and `/delegate` imposes no delegate budget.

### Common rationalizations

| Excuse | Reality |
|--------|---------|
| "`prompt-turn.md` 7.1 forbids handing drafting to a delegate" | 7.1 bars unframed handoffs of conversation-only context, not scoped authoring batches where each delegate holds its sources and drafts in its own thinking. |
| "It fits in my 1M context window (`CLAUDE.md` says use all of it)" | Capacity is for fidelity inside a scoped task, not hoarding multi-file work; large inline batches lose parallelism and invite rule drift (`UCI: Smaller batches`). |
| "`UCI: Subagent context gap` says prefer subagents for research, not coding" | The context gap is closed by passing brief `required-context`; coding and authoring batches still default to subagent-first. |
| "Can't edit `scripts/` in parallel, so I'll edit them all inline" | Parallel edits are restricted, not delegation itself; run sequential sub-delegates with fresh contexts per batch. |
| "Only N files left; I already read the first part and have the voice warm" | Sunk cost. What you already read becomes the shared contract and exemplar to brief parallel delegates — not a reason to absorb the rest inline. |
| "Spawning subagents adds preload and coordination overhead" | Tokens are cheap and there is no delegate budget (`/delegate`); delegates compress wall-clock time when parallel and protect context freshness and rule fidelity even when sequential. |
| "I'm already a level-1 delegate, so the commander's context is clean" | Subagent-first applies recursively until work reaches a cohesive leaf batch or a harness nesting cap. |
| "Broad directive with flexibility lets me do this heavy batch inline" | Flexibility is on *how* to comply (script vs delegate, batch shape), not on executing heavy non-scriptable multi-file workloads inline. |
| "I'll just handle this PR myself; the steps are small" | When asked for the broad complete PR objective, prompt a subagent with that whole objective. The shipping subagent launches its own TDD, verifier, and GitHub Actions watcher subagents. |

### Red flags — pause and delegate

- Starting to read or refactor several substantial, non-scriptable files
  sequentially in one context
- Citing `prompt-turn.md` 7.1, the 1M context window, `UCI: Subagent context
  gap`, or no-parallel-code rules to keep a heavy multi-file batch inline
- Saying "only N files left" when the remaining slice is still heavy multi-turn
  work
- Drafting everything inline and spawning delegates only to write files to disk
- Session agent asked for the broad complete PR objective, then doing the PR
  micro-tasks itself (edit a file, run a test, watch a GitHub Actions check)
  instead of prompting a subagent to handle that whole objective

### Cross-references

- Delegation duty, eight elements, shared contracts, verification: `/delegate`
  skill; aitools `shared/rules/delegation.md`
- Required context and superpowers precedence: `/delegate` "required-context"
- Harness capabilities and nesting limits: `/tool-ops` skill
- Prompt-turn checklist: aitools `shared/rules/prompt-turn.md`
- Session and batch strategy: `/planning` skill
