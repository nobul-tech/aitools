---
name: planning
description: "Use when starting a planning session, deciding session scope or
  batch size, managing context budgets, coordinating or parallelizing
  subagents, verifying RFI-to-brief fidelity before dispatch, or choosing
  between inline execution and delegation across Claude Code, Cursor / Grok
  Build, Antigravity, Codex, or OpenCode."
---

# Planning

## Intent

### Purpose

Equip agents with session planning, context-budget, batch-sizing, subagent
coordination, and user collaboration practices across all five harnesses.

### Scope

Session conventions, planning patterns, subagent coordination (subagent-first
discipline, RFI-to-brief fidelity, five-harness context delivery, access
limits, parallelization, delegation duty), and user collaboration. Excludes
plan authoring, plan re-evaluation (`/optimize-plan`), session handoff
(`/handoff`), and harness resume (Claude Code `/resume`, Grok Build `-r`).

### Audience

Agents starting planning sessions, sizing scope or batches, managing context
budgets, coordinating delegates, or collaborating on design choices.

## Session Working Convention

### Context budget

Stop building at **60-70% context usage**. Reserve the remainder for:

- Commit and push workflow
- Late-session course corrections
- Gap filing and release notes

Check your harness context indicator in long sessions (e.g., `/context`).

### Context window tiers

Size injections and scope to the active model's tier:

| Tier | Context Window | 10% injection budget | Examples |
| --- | --- | --- | --- |
| Large | 1M+ tokens | 100k+ tokens ≈ 400k+ chars | Opus extended (`[context=1m]`), Gemini 1M+ |
| Standard | ~200k tokens | 20k tokens ≈ 80k chars | Standard frontier models (Opus/Sonnet 200k) |
| Compact | <=100k tokens | 10k tokens ≈ 40k chars | Fast/lightweight models (Haiku, flash-lite) |

Subagents inherit the parent's model across Claude Code (`model: inherit`),
Grok Build (`Task`), Antigravity (`Model: "inherit"`), Codex (`spawn_agent`),
and OpenCode (`subagent`). Override via the harness model argument when a
lighter or stronger tier fits (`model:`, `model` slug, or Antigravity
`inherit`/`flash_lite`/`flash`/`pro`).

### Session flow

1. Read the plan, relevant rules, and — for repos that ship `/incident` — open
   incidents via `/incident` (rather than any raw incident registry file).
2. Work through implementation steps in order.
3. Surface ambiguities as they arise (surfacing duty).
4. At 60-70%: stop building, record gaps, update release notes, commit, and
   push (tag only on commander order).
5. When work remains, note where to resume in the commit message.

## Planning Patterns

### When to create a plan file

Create `plans/*.md` when work:

- Spans multiple sessions or has phased gates and dependencies
- Needs detailed design beyond a roadmap row
- Modifies 3+ code files or shared libraries

### Batch sizing

Break work into **2-3 file chunks** with verification between chunks. Large
batches (10+ files) cause rule fade — cross-cutting rules get ignored even
when in context. After each batch:

- Re-read the rules for the next batch
- Run checks and tests
- Verify existing behavior stays intact

### Verbatim code vs pseudocode

- **Verbatim** (exact target/replacement text): Use for production code,
  shared libraries, and error-handling scripts.
- **Pseudocode** (sketch): Use only for design phases where exact code depends
  on findings; improvisation produces more rule violations.

### Foundational decisions

Capture resolved ambiguities in a numbered, authoritative "Foundational
Decisions" section, revisited only when explicitly reopened.

## Subagent Coordination

### When to use subagents

Default to **subagent-first execution** recursively beyond a few quick turns
(user rule `subagent-first.md`). Delegate:

- **Research and audits**: Exploration, doc reads, pattern scans.
- **Multi-file authoring and PR shipping**: Cohesive 2-3 file slices, or a
  whole PR objective handed to a shipping subagent (which spawns nested TDD,
  verifier, and CI watcher subagents within caps).
- **Parallel work**: Uncoupled queries or disjoint file batches.
- **Context protection**: Heavy search or build output stays in the subagent.

### When not to use subagents

Keep work inline only for genuinely non-delegable cases:

- **Quick, low-context turns**: Small single-file edit or Perl/Python script
  finishing cleanly without debugging or semantic judgment.
- **Full-conversation-only tasks**: Live-history tasks barring delegates (such
  as `/handoff`).
- **Simple single-tool lookups**: Directed searches via native tools
  (`Grep`/`Glob`, or `grep`/`find` via `run_command` in Antigravity).
- **Nesting-cap fallback**: At a harness cap or in a tool-restricted subagent,
  run small verified batches inline (`UCI: Smaller batches`).

### Subagent-first rationalizations and red flags

Violating the letter of `subagent-first.md` is violating its spirit. Counter
these excuses before absorbing multi-file work inline:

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

Red flags — pause and delegate:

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

### Pre-dispatch RFI-to-brief fidelity check

Before dispatching any delegate from an approved plan or answered session RFIs,
verify a 1:1 mapping from every approved clause into the mission brief:

1. **Collect inputs**: List every answered session RFI clause, commander
   decision, scope limit, and follow-up ruling governing the mission.
2. **Map 1:1 to brief slots**: Place verbatim work in `objectives`, limits and
   gates in `constraints`, binding rulings in `decisions`, and required files
   in `required-context`.
3. **Confirm zero silent drops**: Verify every clause survives intact rather
   than staying only in chat; across parallel splits, verify the union of
   briefs covers 100% of clauses with disjoint ownership.
4. **Name deferrals and hold gaps**: Record ownership of any deferred clause
   under `constraints` or `decisions`, and raise an RFI on unresolved conflicts
   before dispatch.

### Subagent context gap

Inherited context varies by harness, type, and launch path (full single-owner
table: `/delegate` "Multi-harness rule delivery"; deployed refs live under
`~/.aitools/reference/`, `%USERPROFILE%\.aitools\reference\` on Windows):

- **Claude Code**: Main sessions and general-purpose `Agent` load
  `<repo>/CLAUDE.md` and non-`paths:` rules in `<repo>/.claude/rules/` from
  main checkout (not worktree), lazy-loading `paths:` on file touch (2.1.325+).
  `Explore`, `Plan`, and `Workflow` `agent()` may omit them; parent skills do
  not inherit (`~/.aitools/reference/tool-ops-claude-code.md`, item #5).
- **Cursor / Grok Build 2.x**: `Task` and `host.agent` load `<repo>/CLAUDE.md`
  and all `<repo>/.claude/rules/*.md` whole (`paths:` unscoped). Keep one
  compat channel (`<repo>/.claude/rules/` with `compat.cursor.rules = false`
  so `<repo>/.cursor/rules/*.mdc` does not double-load; its `globs:` load as
  stubs only). No skills list or parent history
  (`~/.aitools/reference/tool-ops-grok-build.md`,
  `~/.aitools/reference/rules.md`).
- **Antigravity**: `self`, `research`, and `run_workflow`
  `agent(type_name="self")` inherit the system prompt, verbatim `<user_rules>`
  (user `~/.gemini/config/{AGENTS.md,rules/*.md}` plus repo `AGENTS.md` and
  `trigger: always_on` rules in `<repo>/.agents/rules/` — `T` on macOS;
  `browser` `<user_rules>` `U`), and built-in/plugin skills. `model_decision`
  rules inject as 1-line stubs; custom `<repo>/.agents/agents/<name>.md`
  prompts are session-cached. `~/.claude/*`, `<repo>/CLAUDE.md`,
  `<repo>/.claude/rules/`, and parent history are ignored
  (`~/.aitools/reference/tool-ops-antigravity.md`).
- **Codex**: No native `rules/` loader; `SessionStart` injects Always-On rules
  and `PreToolUse` (`area-context`) matches `paths:` globs with per-session
  `injectedRules` dedup (reset on compaction). `spawn_agent` gets no parent
  history.
- **OpenCode**: Loads `AGENTS.md` plus Always-On `opencode.jsonc`
  `instructions`, with `<repo>/.claude/rules/` conditional compatibility. Keep
  `instructions` limited to un-loaded Always-On files so `subagent` avoids
  duplicates.

Replace blind full-re-read pulls with **Check-Context-Before-Read +
Worktree-Diff Freshness** (`/delegate` "Multi-harness rule delivery" and
`/delegate` "required-context"):

- **Check context first**: Inspect active context (zero tool calls) before
  reading any rule in `required-context`. Skip reading when the full verbatim
  body is already injected (`<user_rules>`, `<System Prompt>`, native auto-load,
  or hook block) and unmodified. Read 1-line `model_decision` / `globs:` stubs
  once only when task files match `paths:`.
- **Worktree-Diff Freshness**: Carry `modified_rules: none | <paths>` (from
  `git diff --name-only origin/main..HEAD`) in the brief; read modified rules
  or stale cached custom-agent prompts once from disk while keeping base-commit
  review rules intact.
- **Home `.md` and `paths:` filtering**: Scope home `.md` reads to the active
  harness (exclude `~/.cursor/AGENTS.md` in Antigravity), filter rules by YAML
  `paths:`, and rely on native always-on delivery for project constitution
  rules rather than re-reading them.
- **Leaf Read-Only Option (b)**: Subagents lacking both delegation and write
  tools skip delegator/writer skills and rules, loading only un-injected
  `paths:`-matching project rules and task-named files.
- **Compaction delta and `Partial read` scoping**: After compaction, keep
  re-injected rules and reload only the active brief plus needed un-injected
  task delta. Scope mandatory `Partial read` EOF continuation to `read in full`
  and `read as system instructions` items.

### Subagent file access and tool restrictions

- **Claude Code**: `Glob`/`Grep` fail outside the current repo; `Read` with
  explicit absolute paths works cross-repo.
- **Grok Build**: Untrusted folders load no project rules, skills, or hooks;
  home rules load only inside or beside `$HOME` (`.cursorignore` filtering
  verified on Cursor IDE, untested on Grok Build;
  `~/.aitools/reference/tool-ops-grok-build.md`).
- **Antigravity**: No native `Grep`/`Glob` (`grep`/`find` via `run_command` is
  a harness-forced deviation). `read_file` caps calls at **800 lines or 46,080
  bytes** — continue via `ByteOffset`/`StartLine` on truncated `read in full`
  and `read as system instructions` items. `research` lacks write
  (`write_file`, `edit_file`) and delegation tools (`T`); `browser` has no
  shell and accesses only `browser_sandbox` (`uploads/`, `references/`).
- **Codex / OpenCode**: Access follows session sandbox and permission policy;
  pass explicit absolute paths outside the workspace.

For cross-repo files, pass full absolute paths in `required-context` and list
directories from the main agent first (applies recursively to nested children):

macOS / Linux (bash):

```bash
ls /abs/path/to/other-repo/dir
```

Windows (PowerShell):

```powershell
Get-ChildItem -Name 'C:\abs\path\to\other-repo\dir'
```

### Parallelization

Launch independent queries or disjoint batches in one message:

- **Claude Code / Grok Build**: Use `run_in_background` on `Agent` / `Task`.
- **Antigravity**: `invoke_subagent` and `run_workflow` launch asynchronously
  and wake the parent via `send_message` or completion events; wait reactively
  rather than polling.
- **Codex / OpenCode**: Launch independent `spawn_agent` / `subagent` calls
  with disjoint ownership where parallel execution is supported.

Follow `/delegate` Exclusive-Worktree Operations: assign disjoint files to
parallel delegates, isolate or serialize non-reentrant checks, builds, tests,
and git mutations, and avoid repeating delegated searches.

### Delegation duty

Every prompt carries the `/delegate` contract: identity; brief path, RC IDs,
and `modified_rules:` (paths stay in the brief); `/delegate` first (D-DEL13);
operational learning; conflict priority with **4 precedence levels** (D-DEL6:
(1) commander's words, newest first; (2) delegating agent's instructions,
prompt, and brief, newest first; (3) transcripts, newest first; (4) harness
artifacts — repo over user, `aitools` over Superpowers); `WRITE_BLOCKED`;
`/scratch`; name prefix (D-DEL1, `M03af-001-report.md`); mission brief
(D-DEL10); and verbatim objectives (D-DEL8). Delegates write versions (D-DEL5),
report blockers at once (D-DEL9), and return an AAR (D-DEL11) — via
`send_message` to the parent's `Conversation ID` in Antigravity (plain text is
not relayed). Load `/delegate` before every launch (`Agent`/`Workflow`,
`Task`/`Execute`, `invoke_subagent`/`run_workflow`/`swarm`, `spawn_agent`,
`subagent` — D-DEL7).

Check harness nesting caps before chaining delegates:

- **Claude Code**: `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` (default 3; 1 on web;
  `Workflow` `agent()` cannot delegate).
- **Grok Build**: `subagents.max_depth` (default 5 daemon, 1 shell; level 5
  lacks `Task`, `host.agent` fails at cap;
  `~/.aitools/reference/tool-ops-grok-build.md`).
- **Antigravity**: Recursive `self` nesting verified through **depth 10** on
  macOS (`T`, safety cap; `>10` `U`). `run_workflow` `agent(type_name="self")`
  runs the 22-tool main-agent set (`+ finish`), inherits `<user_rules>` (`T`),
  and calls `invoke_subagent` and nested `run_workflow` (`T`). `research` (`T`,
  no write/delegation tools) and `browser` (`U`, sandboxed) cannot delegate
  (`~/.aitools/reference/tool-ops-antigravity.md`).
- **Codex / OpenCode**: Nesting caps depend on session settings (`U`; check
  `/tool-ops`).

Size each leaf delegate to finish within the active harness's cap.

## User Collaboration

### User as co-architect

- **Present options with a recommendation**: "Here are three approaches; I'd
  pick B because ..." — pair every question with alternatives and a choice.
- **Flag uncertainty explicitly**: Ask "I'm not sure about Y — what's your
  take?" instead of guessing.
- **Ask for domain knowledge**: User context beats blind codebase guessing.

### Clarify before complying

When a response appears to reverse a prior recommendation, confirm first:
"Just to confirm — did you mean X or Y?"

### Surface uncertainty instead of assuming

File design uncertainties as open questions or ask the user; treat "probably"
as an unresolved ambiguity.

### Suggest answers with questions

Pair every question with a suggested answer scored against six criteria:

1. **Current state** — what is built, broken, or in progress?
2. **Context** — what is the user working on and prioritizing?
3. **Leverage** — which option unblocks the most downstream work?
4. **Risk** — which option is easiest to course-correct if wrong?
5. **Precedent** — has a similar decision succeeded before?
6. **Ambiguity** — when confidence is low, present tradeoffs transparently.

Format: "Should we do X? I'd suggest Y because [criteria 1, 3 apply].
Alternative Z if [different tradeoff]."

## Cross-references

- Delegation practice, rule delivery, and verification: `/delegate` skill; user
  rule `delegation.md` (`~/.aitools/rules/delegation.md`,
  `%USERPROFILE%\.aitools\rules\delegation.md` on Windows)
- Subagent-first default: user rule `subagent-first.md`
  (`~/.aitools/rules/subagent-first.md`,
  `%USERPROFILE%\.aitools\rules\subagent-first.md` on Windows)
- Context delivery protocol and Superpowers precedence: `/delegate`
  "Multi-harness rule delivery" and `/delegate` "required-context"
- Plan re-evaluation, mission monitoring, handoffs, and scratch:
  `/optimize-plan`, `/mission-control`, `/handoff`, `/scratch`
- Harness operational limits: `/tool-ops` skill and deployed references under
  `~/.aitools/reference/` (`%USERPROFILE%\.aitools\reference\` on Windows):
  - `~/.aitools/reference/tool-ops-claude-code.md`
    (`%USERPROFILE%\.aitools\reference\tool-ops-claude-code.md`)
  - `~/.aitools/reference/tool-ops-grok-build.md`
    (`%USERPROFILE%\.aitools\reference\tool-ops-grok-build.md`)
  - `~/.aitools/reference/tool-ops-antigravity.md`
    (`%USERPROFILE%\.aitools\reference\tool-ops-antigravity.md`)
  - `~/.aitools/reference/rules.md`
    (`%USERPROFILE%\.aitools\reference\rules.md`)
- Open gaps and ambiguities: `/incident` skill (for repos that ship `/incident`)
