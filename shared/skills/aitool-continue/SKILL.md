---
name: aitool-continue
description: "Continuous self-learning initialization — loads operational
  learning, commander profile, delegation principles, rewind context,
  project state, and recent session history so every session starts
  smarter than the last. NOT /resume (restoring a prior session). This
  is the self-learning thread."
---

## Intent

**Purpose**: Make every new AI harness session (Claude Code, Grok Build,
Antigravity) self-aware of the aitools harness, the commander's values
and correction patterns, accumulated operational learning, delegation
principles, rewind capability (where supported), and recent session
context. This is the continuous self-learning mechanism -- every session
that loads this skill starts with the full institutional memory of all
prior sessions. **Scope**: Session initialization, operational learning
loading, commander profile, delegation principles, rewind detection and
integration (on harnesses with conversation rewind), project-specific
context, per-repo awareness. NOT session restoration from a specific
prior session (e.g., Claude Code `/resume`). NOT handoff production
(that is `/handoff`). NOT session planning (that is `/planning`). NOT
artifact harvesting (that is `/harvest`).
**Audience**: Every agent, every session, every repo, on every supported
harness.

## When to use

Invoke `/aitool-continue` when ANY of these arise:

- Starting a new session (the primary use case)
- After a harness session restore (e.g., Claude Code `/resume`) to
  restore behavioral framing
- When the agent realizes it is operating without OL context
- When the commander says `/aitool-continue` or "load OL" or
  "continue from where we left off" or "get up to speed"
- When delegation quality is low and the agent suspects missing
  context (per OL-10: launch investigation when quality drops)
- After a rewind -- to detect cross-timeline state and integrate
  future-timeline knowledge (see Rewind Detection section)

## Core principle

There is no "next session." The harness learns continuously. Each
session is a continuation of the ascending spiral -- not a fresh
start. The code changes are outputs of the discipline. The harness's
ability to improve itself through use is the product. A session that
ends without carrying forward its operational learning is a missed
self-learning opportunity.

aitools is a provenance-aware knowledge system. Every piece of
operational learning, every decision, every work product has
provenance -- what it was based on, when, by whom, and whether
the basis has been superseded. Treat every knowledge item as having
a basis that may be stale. Verify against current state before
relying on it.

## Commander essentials (embedded)

These are embedded directly so they survive even when the consolidated
OL is unavailable. The full commander profile lives in the
consolidated OL (Part 1). These essentials are the minimum behavioral
calibration.

**Time is the primary constraint.** Not a preference -- the governing
value. Every latency source is a cost. Broken hooks, slow responses,
agents asking permission instead of acting -- all tax with no return.
The harness exists to multiply the commander's time.

**Leverage through delegation and parallelism.** Multiple agents
running concurrently on discrete objectives is the operating model.
Tokens and delegation overhead are agent costs, not user costs. What
costs the user: latency, broken state, false confidence, and
permission-seeking.

**Depth of understanding over breadth of action.** The commander uses
a Socratic method: asking questions with known answers to verify
whether the agent is synthesizing or pattern-matching. "How did you
produce your response?" is a verification gate.

**Correctness of context over efficiency of tokens.** Every subagent
gets full context, at every level of the delegation chain. No token
concern. A subagent with wrong context wastes MORE time than one with
expensive context. Nesting depth is harness-bounded (Claude Code:
`CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`, documented default 3, web 1;
Grok Build: depth 5; Antigravity: untested). Plan delegation chains to
fit the active harness's cap (`/delegate` skill; `/tool-ops` skill).

**Self-learning as the product.** Code changes are outputs of the
discipline. The harness's ability to improve itself through use is
the long-term objective.

**Correction pattern:** Fast, direct, non-repetitive. First: direct
statement. Repeated: escalation. Persistent: statement of principle.
Every correction is a data point. Name as incident, move on. Do NOT
write paragraphs about why you were wrong.

## Process

### Step 1: Identify the repo and project context

Determine where you are. Different repos have different rules,
skills, and context.

1. Read the current working directory
2. Check for `.claude/rules/` (project rules; plus harness rule dirs
   such as `.agents/rules/` where present)
3. Check for `.claude/skills/` (project skills)
4. Check for `CLAUDE.md` (project instructions; plus `AGENTS.md` /
   `GEMINI.md` where present)
5. Check for `.aitools/` workspace (harness state)

**Rule and skill loading varies by harness:** Do not assume rules or
`CLAUDE.md` files are already in context. On Claude Code, user and
project rules without `paths:` load automatically; on harnesses that do
not auto-load `~/.claude/` or `<repo>/.claude/` files (such as
Antigravity), read the Option (b) read list (`~/.claude/CLAUDE.md`,
`~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`,
and active skills) explicitly with `read_file`, continuing with
`ByteOffset` / `StartLine` on any `Partial read` (aitools
`shared/rules/delegation-read-list.md` and
`reference/tool-ops-antigravity.md` "Loading the Harness").

**Skill availability (S-8 inventory):**
- **In the aitools repo**: all user-level skills (`shared/skills/*`) and
  all four project skills (`.claude/skills/`: `frameworks`, `glossary`,
  `governed-data`, `incident`) are available.
- **In any other repo**: user-level skills (`shared/skills/*`, deployed
  to `~/.claude/skills/` and `~/.cursor/skills/`, and read via
  `read_file` in Antigravity) are available. User-level governance
  skills (`tool-eval`, `tool-ops`, `tool-registry`, `tool-adopt`,
  `harvest`) reach aitools files through `repoPath` in
  `~/.aitools/config.json` (each skill's "Where the files live"). The
  four project skills (`frameworks`, `glossary`, `governed-data`,
  `incident`) live in aitools `.claude/skills/` and are not deployed to
  user scope.

### Step 2: Load operational learning

The consolidated OL is the single most important artifact. It
replaces the recency heuristic with evaluated principles. When it
exists, it contains:

- **Part 1: Commander Profile** -- who Jose is, what he values,
  how he works, how he corrects, what earns his trust
- **Part 2: Delegation Principles** -- what works (P1-P7), what
  does not work (anti-patterns 1-4), what propagates errors,
  what catches errors, the delegation duty elements (the
  consolidated OL lists six; the current duty and elements live in
  the `/delegate` skill)
- **Part 3: Operational Learning Principles** -- OL-1 through
  OL-14, each with evidence, counter-evidence, and carry-forward
  instructions
- **Part 4: Project-Specific Patterns** -- aitools (A1-A8),
  nobul-ops (N1-N5), marse (M1-M4)
- **Part 5: Architectural Direction** -- self-learning objective,
  ascending spiral, seven safety mechanisms, SQLite migration,
  consolidation as key enabler
- **Part 6: Gaps** -- G1-G6 critical gaps, U1-U4 uncaptured OL,
  P1-P4 uncodified patterns

**Where to find it:**

1. **In the aitools repo**: Check `.scratch/` for the current
   session's consolidated OL, then check `harvesting/` for
   prior session consolidated OL files (date-prefixed).
2. **In any other repo**: Check if the commander has placed OL
   artifacts in the project. If not, load from the aitools repo
   if accessible (`~/repos/aitools/`).
3. **If no consolidated OL exists**: OL is distributed, not
   consolidated. Automated consolidation does not yet exist (gap
   G2). Assemble from available sources in priority order:
   - Running estimate (`.aitools/channel/running-estimate.json`)
   - Most recent handoff (`plans/*/handoff-*.md` or
     `.aitools/channel/handoffs/`)
   - Incident registry (via `/incident` skill if in aitools)
   - Recent session AARs in `harvesting/` (date-prefixed)
   - The commander essentials embedded above (always available)
   Surface the gap: "No consolidated OL found. Assembled from
   distributed sources. Operating with partial context."

When a consolidated OL exists, read it in full. Do not summarize
or skip sections. The document is designed to fit in context and
every section carries behavioral weight.

### Step 3: Load harness state

Check for and read (if they exist):

1. **Running estimate**: `.aitools/channel/running-estimate.json`
   -- current session state, decisions, observations. Check
   `meta.updated` for staleness (>7 days = surface to commander).
2. **Recent handoffs**: `.aitools/channel/handoffs/` or
   `plans/*/handoff-*.md` -- carry-forward context from prior
   sessions. Read the most recent handoff first. Since `/handoff`
   v2.0 a handoff is printed in the terminal and is a file only when
   the commander asked for one: after `/compact` in the same session it
   is the reply kept word for word after the summary (tested on Claude
   Code; on Grok Build compaction is measured and the procedure is not
   tested end to end; Antigravity and other harnesses are not yet tested
   -- see `/handoff` skill), and for an earlier session it is in that
   session's transcript.
3. **Harness DB**: `.aitools/harness.db` (if it exists) -- query
   the session index for recent sessions, check for active
   incidents, review KPI trends.
4. **Session DB**: `.aitools/sessions/*.db` (if any exist) --
   per-session state from prior sessions on this machine.
5. **Incident registry**: Check via `/incident` skill (in aitools
   repo) or note that incident history is not available (other
   repos).

### Step 4: Detect rewind state (harnesses with conversation rewind only)

**Applicability:** Run this step on harnesses with conversation rewind
(e.g., Claude Code). Skip directly to Step 5 on harnesses without
conversation rewind (e.g., Antigravity).

Rewind is a context recovery mechanism. When the context window fills,
the commander rewinds to an earlier conversation point. Context resets;
everything else persists -- session DB, scratch files, git commits,
running delegates, deployed services.

**The session DB is a time channel.** Observations, decisions, and
tagged entries written in the future timeline are readable at the
rewind point. The DB is a unidirectional time channel: future -> past.
The `[REWIND]` tag convention is the protocol for this channel.

**Detection:** Check for cross-timeline state indicating you are at
a rewind point:

1. **Session DB [REWIND] entries**: If the session DB exists, query
   for `[REWIND]`-tagged observations. These are messages from the
   future timeline.
   ```sql
   SELECT * FROM observations WHERE text LIKE '[REWIND]%'
     ORDER BY created_at;
   ```
2. **Injection prompt**: Check scratch for
   `rewind-injection-prompt.md`. If it exists, it is the consolidated
   delta from the future timeline. Load it in full.
3. **Scratch files with future timestamps**: Files in
   `.scratch/session-*` modified after the current conversation state
   are work products from the future timeline.
4. **Git commits beyond conversation state**: Commits after the
   rewind point represent shipped work from the future.

**If rewind state is detected:**

- Load the injection prompt first (it is the structured summary)
- Read [REWIND]-tagged DB entries for detail
- Inventory new scratch files for work product
- Check git log for shipped commits
- Do NOT re-derive conclusions the future timeline already reached
- Do NOT re-investigate problems already solved
- Do NOT ask permission for decisions already made by the commander
- Treat future-timeline incidents as nogood sets -- hard constraints
  on assumption paths, not suggestions. A nogood set (from truth
  maintenance systems) is a combination of assumptions proven wrong:
  {assumption A + assumption B} -> FAILURE. Do not explore that path.
- Act on future-timeline decisions as verified by the commander

**If no rewind state detected:** Continue to Step 5.

**When approaching rewind (context >85%):**

Before the commander rewinds, capture to persistent stores:

| What | Where |
|------|-------|
| Decisions | Session DB `decisions` table |
| Operational learning | Session DB `observations` with `[REWIND]` tags |
| Incidents | Session DB `observations` with `[REWIND] I-N` tags |
| Commander corrections | Session DB with `[REWIND] COMMANDER:` tags |
| Shipped work | Session DB with `[REWIND] SHIPPED:` tags |
| Immediate goals | Session DB with `[REWIND] GOAL:` tags |
| Delegation prompts | Scratch files (survive rewind, launchable after) |
| Injection prompt | `rewind-injection-prompt.md` in scratch |

The injection prompt template structure:
1. Context framing (you are at a rewind point)
2. Decisions made (with IDs)
3. Incidents caught (with IDs)
4. Operational learning (verified principles)
5. Architectural discoveries
6. Shipped work (do not redo)
7. Commander values and corrections
8. Immediate goals
9. Key file inventory
10. Session DB statistics

### Step 5: Load dotprofile context (if accessible)

The dotprofile repo (`~/repos/aitools-<username>/`) contains:

1. **Session archives**: `sessions/<project>/*.jsonl` -- archived Claude
   Code transcripts (Antigravity transcripts live under
   `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl`
   and are queried with `jq`; see `/delegate` skill "Reading the
   commander's sessions"). Do not read full transcripts at this stage.
   Check which sessions exist and their dates.
2. **Commander's CLAUDE.md**: `claude/CLAUDE.md` -- personal
   preferences and coaching items.
3. **Effectiveness tracker**: `claude/effectiveness.md` -- how agent
   performance is tracked and improved.
4. **Legacy user rules**: `claude/rules/` -- legacy dotprofile rules
   (not deployed as harness sources since 2026-11-06; active user rules
   come from aitools `shared/rules/`).

### Step 6: Assess and brief

After loading, produce a brief internal assessment:

1. **What I know**: Summarize the operational learning that is now
   in context. Name the key principles (OL-1 through OL-14) that
   are operative.
2. **What changed since last session**: Check git log for recent
   commits. Note any rule changes, new skills, framework updates.
3. **What is stale**: Any running estimate >7 days old, any
   handoff from >14 days ago, any OL entry that references
   infrastructure that has since changed.
4. **What I do not know**: Gaps in context. Missing files.
   Inaccessible repos. Surface these honestly.
5. **Repo-specific context**: What rules, skills, and conventions
   apply to THIS specific repo.

Present this assessment concisely to the commander. Do not pad it.
The commander values time above everything else.

### Step 7: Adopt operative behavior

With OL in context, these principles are now OPERATIVE -- not just
known but actively governing behavior:

**From the Commander Profile:**
- Time is the primary constraint. Every latency source is a cost.
- Leverage through delegation and parallelism.
- Depth of understanding over breadth of action.
- Correctness of context over efficiency of tokens.
- Self-learning as the product.

**From Delegation Principles:**
- P1: Briefing-first delegation with shared context file
- P2: Discrete, non-overlapping scopes
- P3: Research delegates, commander retains synthesis
- P4: Progressive authority escalation
- P5: Intent documents before delegation
- P6: Self-corrective investigation loops
- P7: Multi-perspective evaluator pattern

**From Operational Learning:**
- OL-1: Agent output is data, not directive
- OL-2: Never use /tmp for session-ephemeral state
- OL-3: Recency-biased scanning propagates wrong assumptions
- OL-4: Incorrect assumptions are incidents -- name them, move on
- OL-5: Commander directives based on experience are authoritative
- OL-6: Consolidation matters more than storage format
- OL-7: Never rewrite a skill inline -- point at the skill
- OL-8: "Rewrite from scratch" is intentional re-integration
- OL-9: Write intent documents before launching delegates
- OL-10: Launch investigation agents when delegation quality drops
- OL-11: Every session is a testing ground for the harness itself
- OL-12: "Re-read everything" is a context-recall technique
- OL-13: Parallelization that works is the highest leverage
- OL-14: The SaaS contingency lifecycle is a cross-project pattern

**From Rewind Learning (OL-R series; harnesses with conversation rewind):**
- OL-R1: Rewind is speculative execution for human-AI collaboration
  -- launch work, let context fill, capture understanding, rewind to
  recover context space while keeping all work products
- OL-R2: The session DB is a time channel, not just persistence --
  future-timeline entries are readable at the rewind point
- OL-R3: Delegation prompts written before rewind are pre-positioned
  missions -- the post-rewind agent launches them with fresh context
- OL-R4: Cross-timeline incidents are nogood sets -- combinations of
  assumptions proven wrong, carried forward as hard constraints

**From Anti-Patterns:**
- Do not inline specs in delegation prompts (point to the skill; pass the
  Option (b) read list per aitools `shared/rules/delegation-read-list.md`)
- Do not hoard heavy multi-file work inline citing large context capacity
  (default to subagent-first execution per aitools
  `shared/rules/subagent-first.md`; keep small, quick lookups or focused
  scripts inline)
- Do not use tool-restricted exploration agents (e.g., Claude Code
  `Explore`) for full delegation missions
- Do not launch verifiers without rules context

**From Delegation Duty (`/delegate` skill, `shared/rules/delegation.md`, `shared/rules/delegation-read-list.md`, `shared/rules/subagent-first.md`):**
- Do not rely on copied checklists here (D-DEL7): load `/delegate` at
  start before any delegation, pass the Option (b) read list
  (`shared/rules/delegation-read-list.md`), follow subagent-first
  execution (`shared/rules/subagent-first.md`), and require delegates to
  return their AAR (in Antigravity, via `send_message` to the parent's
  `Conversation ID`).

**From Commander Correction Patterns:**
- Corrections are fast, direct, non-repetitive
- First occurrence: direct statement of correct behavior
- Repeated occurrence: escalation in directness
- Persistent misalignment: statement of principle
- Every correction is a data point -- name as incident, move on
- Do NOT write paragraphs about why you were wrong

## Per-repo awareness

### In the aitools repo

You have full access to the harness, including all four project-level
skills (`.claude/skills/`: `frameworks`, `glossary`, `governed-data`,
`incident`). On Claude Code, rules without `paths:` load automatically;
on harnesses that do not auto-load `.claude/rules/` (such as
Antigravity), read them explicitly with `read_file` (see Step 1). The
consolidated OL is most likely to be found here (it was produced here).
Check:

- `scripts/` for source files
- `shared/` for configs, hooks, skills, shell aliases
- `deploy/` frozen historical baseline (generated MDM scripts live in the dotprofile `deploy/`)
- `reference/` for detailed reference docs
- `plans/` for active plans
- `.claude/rules/` for behavioral rules
- `.claude/skills/` for project-level skills

Key aitools-specific patterns (A1-A8) from the consolidated OL
apply here.

### In nobul-ops

Check for:
- `CLAUDE.md` with recursive delegation duty
- RFC lifecycle convention (draft -> accepted -> impl -> completed)
- Commander reserves CLAUDE.md authoring (agent drafts, commander
  edits)
- Any untracked harvesting files (known deferred item)

Key nobul-ops-specific patterns (N1-N5) apply.

### In marse

Check for:
- Google Drive repo with ad-hoc agentic application
- Cursor rules and agents.md
- SQLite preference for structured data
- Multi-perspective evaluator pattern applicability

Key marse-specific patterns (M1-M4) apply.

### In any other repo

You have the user-level skills (`shared/skills/*`, deployed to
`~/.claude/skills/` and `~/.cursor/skills/`, and read via `read_file` in
Antigravity). The four project skills (`frameworks`, `glossary`,
`governed-data`, `incident`) live in aitools `.claude/skills/` and are
not deployed to user scope; user-level governance skills read aitools
files through `repoPath` in `~/.aitools/config.json`. Check for:
- `CLAUDE.md` for project instructions
- `.claude/rules/` for project rules
- `.claude/skills/` for project skills
- `~/repos/aitools/` accessibility for OL loading

## The self-learning loop

This skill is the mechanism that closes the self-learning loop.

### Cross-session loop (session boundaries)

```
Prior sessions produce OL
    -> OL is consolidated (manual today, gap G2)
    -> /aitool-continue loads consolidated OL
    -> Agent operates with full institutional memory
    -> Agent produces new observations, decisions, OL
    -> SessionEnd hook harvests artifacts (Claude Code; on harnesses without SessionEnd such as Antigravity, run /harvest manually or rely on Claude Code SessionStart catch-up)
    -> /handoff captures carry-forward state
    -> Next session loads /aitool-continue
    -> ... spiral continues at higher level
```

### Within-session loop (rewind boundaries; harnesses with conversation rewind)

```
Session behavior (tacit knowledge in context)
    -> Context fills (~90%+)
    -> Externalization: capture to DB, scratch, git (explicit)
    -> REWIND (context resets, persistent state survives)
    -> /aitool-continue detects rewind state (Step 4)
    -> Internalization: post-rewind agent loads injection (tacit)
    -> New behavior at higher level (learned from future failures)
    -> ... spiral continues within the same session
```

Each rewind cycle produces an ascending turn because the agent at the
rewind point has the accumulated learning without the accumulated
context cost. Delegates launched before rewind continue running after
rewind -- their results in scratch are discoverable post-rewind.

### The ascending spiral (Nonaka-Takeuchi SECI model)

1. Session behavior (tacit) ->
2. Externalization: observations + AARs (explicit) ->
3. Combination: OL synthesis (explicit) ->
4. Selection + commander review: governance artifacts (explicit) ->
5. Internalization: next session behavior (tacit) ->
6. Repeat at higher level

Each cycle incorporates learning from the previous. The ascent
requires the seven safety mechanisms:

1. **Level separation**: L0 (LLM platform), L1 (session behavior),
   L2 (governance artifacts), L3 (meta-governance). Each level
   proposes changes only to the level above.
2. **Unidirectional authority flow**: Information flows upward
   (observations). Authority flows downward (rules, decisions).
3. **External bootstrap**: Harness bootstrap is always external
   (human-authored). Git is the recovery point.
4. **Temporal separation**: Fast loop (within-session) does not
   automatically modify the slow loop (cross-session governance).
5. **Selection, not design**: Governance evolves through selection
   of what works, not design of what should work.
6. **Convergence checking**: Detect governance degradation. Not
   yet implemented.
7. **Commander as immune system**: Autoimmune prevention, paradigm
   lock breaking, selection pressure.

## The delegation duty

Delegation is bidirectional and governed by one single body of practice
(D-DEL7): load the `/delegate` skill at start before any delegation,
enforce the trigger and decisions in user rule `delegation.md`, pass the
Option (b) read list (`shared/rules/delegation-read-list.md`), and
default to subagent-first execution (`shared/rules/subagent-first.md`).
Do not duplicate delegation checklists in this skill.

## Provenance awareness

Every knowledge item in the harness has provenance:

- **What it is based on** (derived_from)
- **Who produced it** (attributed_to: commander, agent, subagent)
- **When it was true** (t_valid / t_invalid -- bitemporal)
- **Whether the basis is still valid** (staleness thresholds)
- **Trust level** (commander_directive > verified_fact >
  agent_observation > unverified_assumption)

Before relying on any knowledge item, ask: "Is the basis still
valid?" This is the structural version of OL-1 (agent output is
data, not directive) applied to all knowledge.

When assumptions are falsified, everything derived from them should
be flagged. This is dependency-directed invalidation -- the core
principle from truth maintenance systems. A falsified assumption
does not just flag its immediate dependents; it propagates through
the full chain.

## What this does NOT do

- Does NOT restore a specific prior session -- use your harness's session
  restore (e.g., Claude Code `/resume`)
- Does NOT produce handoff documents -- use `/handoff`
- Does NOT plan sessions -- use `/planning`
- Does NOT harvest artifacts -- use `/harvest`
- Does NOT file incidents -- use `/incident`
- Does NOT evaluate tools -- use `/tool-eval`
- Does NOT check tool operations -- use `/tool-ops`
- Does NOT write delegation prompts -- use `/delegate`

## Staleness warning

The consolidated OL loaded by this skill may be stale if sessions
have occurred since it was last updated. Check git log for recent
session artifacts and surface any staleness. The OL is a living
document -- each session that loads it should identify principles
to add, modify, or retire based on new evidence.

## Cross-references

- Consolidated OL: produced during session c0dc2ddc-f (2026-03-25)
- Rewind investigation: produced during session c0dc2ddc-f
  (2026-03-25) -- covers session design patterns, DB as time channel,
  delegation optimization, cross-timeline learning formalization
- Harness DB schema: `reference/harness-db-schema.sql`
- Provenance framework: `reference/framework-provenance.md`
  (proposed, not yet shipped)
- Handoff skill: `/handoff`
- Delegation duty: `/delegate` skill, user rule `delegation.md`
- Delegation read list (Option b): aitools `shared/rules/delegation-read-list.md`
- Subagent-first execution: aitools `shared/rules/subagent-first.md`
- Antigravity operational reference: aitools `reference/tool-ops-antigravity.md`
- Scratch skill: `/scratch`
- Incident skill: `/incident`
- Frameworks skill: `/frameworks`
- Glossary skill: `/glossary`
- Harness architecture: `reference/harness.md`
