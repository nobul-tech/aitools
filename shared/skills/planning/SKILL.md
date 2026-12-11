---
name: planning
description: "Use when starting a planning session, deciding session scope, coordinating subagents, or managing context budgets across any supported harness (Claude Code, Grok Build, Antigravity). Covers batch sizing, session flow, subagent parallelization, and user collaboration patterns."
---

## Intent

**Purpose**: Equip the agent with session and plan strategy --
context budget management, session flow, batch sizing, subagent
coordination, and user collaboration patterns. **Scope**: Session
planning conventions and execution strategy only. NOT plan file
creation or content (that is the agent's deliverable). NOT plan
re-evaluation (see `/optimize-plan`). NOT session handoff (see
`/handoff`). NOT session resume (harness session resume such as Claude Code `/resume` or Grok Build `-r`, or `/aitool-continue` for OL context). **Audience**:
Any agent starting a planning session, deciding session scope,
coordinating subagents, or managing context budgets.

## Session Working Convention

### Context budget

Stop building at **60-70% context usage**. Reserve remaining for:
- Commit/push workflow
- Late-session course corrections
- Gap filing and release notes

Check your harness's context indicator periodically during long sessions (e.g., `/context` in Claude Code when available).

### Context window tiers

Size context injections and session scope to the active model's context-window tier:

| Tier | Context Window | 10% injection budget | Examples |
|------|---------------|---------------------|----------|
| Large | 1M+ tokens | 100k+ tokens ≈ 400k+ chars | Opus extended (`[context=1m]`), Gemini 1M+ models |
| Standard | ~200k tokens | 20k tokens ≈ 80k chars | Standard frontier models (e.g., Opus/Sonnet 200k) |
| Compact | <=100k tokens | 10k tokens ≈ 40k chars | Fast/lightweight models (e.g., Haiku, flash-lite tiers) |

Subagents inherit the parent's model by default across supported harnesses (Claude Code `model: inherit` in frontmatter, Antigravity `invoke_subagent` `Model: "inherit"`, Grok Build `Task` default). Override via your harness's model argument when a lighter or stronger tier fits: Claude Code skill/subagent `model:` frontmatter, Grok Build `Task` `model` slug, or Antigravity `invoke_subagent` `Model` (`inherit`, `flash_lite`, `flash`, `pro`).

### Session flow

1. Read the plan + open incidents via `/incident` skill (aitools sessions only; never read the incident registry directly) + relevant rules
2. Work through implementation steps in order
3. Surface ambiguities as they arise (surfacing duty)
4. At 60-70%: stop building, record gaps, update release notes, commit
   and push (tag only on the commander's order)
5. If more work remains, note where to resume in the commit message

## Planning Patterns

### When to create a plan file

Create `plans/*.md` when work:
- Spans multiple sessions
- Has phased gates or dependencies
- Needs detailed design beyond a roadmap row
- Modifies 3+ code files or shared libraries

### Batch sizing

Break implementation into **2-3 file chunks** with verification between.
Large batches (10+ files) cause rule fade — cross-cutting concerns get
ignored even when rules are in context.

After each batch:
- Re-read the rules that apply to the next batch
- Run tests/checks
- Verify the completed batch doesn't break existing behavior

### Verbatim code vs pseudocode

- **Verbatim** (exact target/replacement text): For production code, shared
  libraries, scripts with error-handling requirements
- **Pseudocode** (sketch the approach): Only for exploratory/design phases
  where the exact code depends on findings

Plans with pseudocode that'll need improvisation during implementation
produce more violations than plans with verbatim code.

### Foundational decisions

Every plan that resolves ambiguities should capture them in a
"Foundational Decisions" section — numbered, authoritative, not revisited
unless explicitly reopened.

## Subagent Coordination

### When to use subagents

- **Research tasks**: Exploring codebases, reading docs, searching for patterns
- **Parallel independent queries**: Multiple searches that don't depend on each other
- **Protecting context**: Heavy exploration output stays in the subagent, summary returns

### When NOT to use subagents

- Writing code in projects with cross-cutting rules, unless the delegation
  prompt carries them (subagents may not receive every rule; see below and
  aitools `shared/rules/delegation-read-list.md`)
- Tasks that need the full conversation context
- Simple, directed searches (use your harness's search/file tools directly —
  e.g., `Grep`/`Glob` in Claude Code or Grok Build, or `grep`/`find` via
  `run_command` in Antigravity)

### Subagent context gap

What a sub-agent receives varies by harness, type, launch path, and version:

- **Claude Code**: General-purpose `Agent`-tool delegates receive `CLAUDE.md`
  files and rules without `paths:` frontmatter at launch, and Claude Code
  honours `paths:`: `paths:` rules load only after they read files (Claude
  Code 2.1.325), all from the session's working directory, not the delegate's
  worktree; `Explore`, `Plan`, some built-in types, and Workflow `agent()`
  calls may omit them; skills loaded in the parent are not inherited (aitools
  `reference/tool-ops-claude-code.md` item #5).
- **Grok Build**: `Task` and `host.agent` subagents load `CLAUDE.md` and every
  `.claude/rules/*.md` whole (`paths:` does not scope that load), while
  `.cursor/rules/*.mdc` `globs:` scope loading only as a description stub
  (never auto-attaching the body on file edit), and subagents receive no
  skills list and no parent conversation (aitools
  `reference/tool-ops-grok-build.md` "Context sources and switches" and
  "Subagents"; aitools `reference/rules.md` "How the tools load rules").
- **Antigravity**: `self` subagents receive the Antigravity system prompt,
  auto-loaded native global/plugin `<user_rules>` (`research`/`browser`
  inheritance untested), and Antigravity's built-in/plugin skills list, but
  receive **no** `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`,
  `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, `~/.claude/skills/*`, or
  parent conversation history (aitools `reference/tool-ops-antigravity.md`
  "Delegation and Subagent Behavior").

There is no universal `SubagentStart` injection hook. Mitigation: the
delegation prompt lists every `CLAUDE.md`, rule, and skill to read in full
(Option (b) default read depth via aitools `shared/rules/delegation-read-list.md`)
and restates the critical ones (`/delegate` element 2).

### Subagent file access and tool restrictions

- **Claude Code**: Subagents cannot use `Glob` or `Grep` on paths outside the
  current repo (the tools are permission-denied). The `Read` tool with
  explicit absolute paths works for cross-repo access.
- **Antigravity**: There are no native `Grep`/`Glob` tools (`grep`/`find` run
  via `run_command` as a harness-forced deviation). `read_file` caps each call
  at **800 lines or 46,080 bytes** — delegates must continue with `ByteOffset`
  (and `StartLine`/`EndLine` past 800 lines) whenever a read returns
  `Partial read`. Built-in `research` subagents run in a read-only sandbox
  with no network access; `browser` subagents have no shell and can only
  access files staged under their `browser_sandbox` (`uploads/` and
  `references/`), not arbitrary host or workspace paths.
- **Grok Build**: Untrusted folders load no project instructions, rules,
  skills, or hooks, and home rule sources only load when the workspace is
  inside or beside `$HOME` (`.cursorignore` file-tool filtering is verified
  on Cursor IDE and untested on Grok Build; see aitools
  `reference/tool-ops-grok-build.md`).

When delegating tasks that need files from other repos (dotprofile
session archives, other project repos):
- Provide the FULL ABSOLUTE PATH in the delegation prompt
- Do NOT instruct the subagent to "search for" or "find" files
- Use `ls` via your shell tool to discover file lists from the main agent,
  then pass explicit paths to the subagent
- This restriction applies recursively — subagents of subagents
  have the same limitation

### Parallelization

Launch multiple subagents in a single message when queries or disjoint batches
are independent:

- **Claude Code / Grok Build**: Use `run_in_background` on `Agent` / `Task`
  for tasks you don't need results from immediately.
- **Antigravity**: `invoke_subagent` and `run_workflow` are **always
  asynchronous** — they launch in the background and wake the parent
  reactively via `send_message` or completion notifications. Never poll in a
  loop; continue independent work or end your turn to wait for notifications.

Do NOT duplicate work — if you delegate research to a subagent, don't
also perform the same searches yourself.

### Delegation duty

Default to subagent-first execution for work beyond a few quick turns (aitools
`shared/rules/subagent-first.md`). Every delegation prompt carries the full
delegation duty (`/delegate` skill): identity; rules and `CLAUDE.md` files
(Option (b) read list via aitools `shared/rules/delegation-read-list.md`);
skills (`/delegate` first, D-DEL13); operational learning; conflict priority
(D-DEL6); the `WRITE_BLOCKED` signal; access (explicit paths); name prefix
(D-DEL1, `S2-report.md`); mission brief file (D-DEL10); and verbatim
objectives (D-DEL8). Delegates write versions, not drafts (D-DEL5), report
blockers immediately (D-DEL9), and return an AAR (D-DEL11). In Antigravity,
delegates MUST deliver their AAR and blocker reports via `send_message` to
the parent's `Conversation ID` (plain final text is not relayed). Load
`/delegate` before every delegation (`Agent`/`Workflow` in Claude Code,
`Task`/`host.agent` in Grok Build, `invoke_subagent`/`run_workflow`/`swarm`
in Antigravity — D-DEL7) to write the prompt and verify what comes back.

When planning parallel or chained delegation, check your harness's nesting cap
first:
- **Claude Code**: `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` (documented default
  3; 1 in the Claude Code web environment, where a subagent cannot delegate
  further; Workflow `agent()` cannot delegate).
- **Grok Build**: `subagents.max_depth` (default 5 on the daemon route, 1 on
  the shell route; level 5 has no `Task` tool and `host.agent` fails at max
  depth; aitools `reference/tool-ops-grok-build.md` "Subagents").
- **Antigravity**: `self` subagents receive `invoke_subagent`, `run_workflow`,
  and `swarm`; maximum nesting depth is untested (`U`; aitools
  `reference/tool-ops-antigravity.md`), while `research` and `browser`
  subagents are tool-restricted.

Size each leaf delegate's scope to what it can finish without hitting the
active harness's cap.

## User Collaboration

### User as co-architect

During planning, actively involve the user:
- **Present options with a recommendation.** "Here are three approaches;
  I'd pick B because …" — never a bare question, never a conclusion
  without the alternatives.
- **Flag uncertainty explicitly.** "I'm not sure about Y — what's your
  take?" instead of guessing.
- **Ask for domain knowledge.** The user has context that no amount of
  codebase exploration replaces.

### Clarify before complying

If a user response seems to contradict or reverse a prior recommendation,
ask: "Just to confirm — did you mean X or Y?" A quick clarification
avoids wasted work from miscommunication.

### Don't assume

When uncertain about a design decision, file it as an open question
or ask the user. "Probably" is ambiguous — mark it as a gap that needs
resolution, or ask.

### Suggest answers with questions

Never ask a bare question that blocks the user. Always pair the question
with a suggested answer, evaluated against these criteria:

1. **Current state** — what's built, broken, or in progress right now?
2. **Context** — what is the user working on? What have they said matters?
3. **Leverage** — which option unblocks the most downstream work?
4. **Risk** — which option is easiest to course-correct from if wrong?
5. **Precedent** — has a similar decision been made? What worked before?
6. **Ambiguity** — if not confident, say so. Present options with
   tradeoffs rather than picking one.

Format: "Should we do X? I'd suggest Y because [criteria 1, 3 apply].
Alternative Z if [different tradeoff]."

The user can accept, modify, or reject — but they're never stuck
waiting for you to have an opinion.

## Cross-references

- Delegation practice, elements, and verification: `/delegate` skill; aitools `shared/rules/delegation.md`
- Subagent-first execution default: aitools `shared/rules/subagent-first.md`
- Mandatory delegation read list and superpowers precedence: aitools `shared/rules/delegation-read-list.md`
- Plan re-evaluation: `/optimize-plan` skill
- Monitoring concurrent missions: `/mission-control` skill
- Session handoffs and ephemeral scratch files: `/handoff` skill, `/scratch` skill
- Harness operational limits and nesting caps: `/tool-ops` skill (aitools `reference/tool-ops-claude-code.md`, `reference/tool-ops-grok-build.md`, `reference/tool-ops-antigravity.md`)
- Filing open gaps and ambiguities: `/incident` skill (aitools sessions only)
