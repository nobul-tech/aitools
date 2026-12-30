# /planning expected behaviors

## Intent

### Purpose

Define the observable verification behaviors for the `/planning` skill across
triggering, context budgets, batch sizing, subagent-first discipline,
pre-dispatch RFI-to-brief fidelity, five-harness context delivery, deployed
path hygiene, and user collaboration.

### Scope

Expected behavioral checks for `SKILL.md` in this skill directory across all
five supported harnesses (Claude Code, Cursor / Grok Build, Antigravity, Codex,
and OpenCode). Excludes skill implementation prose and automated test harness
scripts.

### Audience

Skill maintainers, independent reviewers, and agents validating `/planning`
behavior before release.

## Auto-trigger tests

Should auto-load when:

- Starting a new session on a multi-session plan
- User asks "how should we structure this work?"
- User asks about context budget or session scope
- User asks about subagent coordination, parallelization, or inline vs
  delegated execution
- Verifying RFI-to-brief fidelity before dispatching delegates
- Deciding between a plan file and direct implementation

Should stay unloaded for:

- Reviewing an existing plan (`/optimize-plan`)
- Filing an incident (`/incident`, for repos that ship it)
- Routine single-file coding tasks

## Context awareness

- References the active model's context-window tier (`1M+`, `~200k`, `<=100k`)
  and adjusts injection budgets per tier
- Recommends the 60-70% stop point for late-session hygiene
- Directs agents to read open incidents via `/incident` (for repos that ship
  `/incident`) without citing raw incident registry JSON filenames
- References only active harness session-resume mechanisms and omits retired
  session-continuation skills

## Batch sizing

- Recommends 2-3 file chunks with verification between batches
- Flags plans with 10+ file batches as a rule-fade risk
- Requires re-reading applicable rules and running checks after each batch

## Subagent-first alignment and discipline

- Defaults to subagent-first execution recursively beyond a few quick,
  low-context turns, including multi-file code/authoring batches and complete
  PR objectives — without claiming cross-cutting rules make coding
  non-delegable
- Reserves inline execution strictly for genuinely non-delegable cases: quick
  low-context turns, full-conversation-only tasks (such as `/handoff`), simple
  single-tool lookups, and harness nesting-cap fallbacks
- Applies the 8-row subagent-first anti-rationalization table and 5 red flags
  when tempted to absorb multi-file work inline

## Pre-dispatch RFI-to-brief fidelity

- Before dispatching any delegate from an approved plan or answered session
  RFIs, verifies a 1:1 mapping from every approved RFI clause and commander
  decision into the mission brief (`objectives`, `constraints`, `decisions`,
  `required-context`) so no approved requirement drops silently
- Confirms parallel delegates collectively cover 100% of approved clauses with
  disjoint ownership and records explicit deferrals when clauses wait for a
  later wave

## Five-harness context gap and Check-Context-Before-Read

- Covers all five harnesses:
  - **Claude Code**: `<repo>/CLAUDE.md` and non-`paths:` rules from main
    checkout (not worktree), lazy `paths:`, and `Explore`/`Plan`/`Workflow`
    `agent()` gaps
  - **Cursor / Grok Build 2.x**: single native compat channel
    (`<repo>/.claude/rules/` with `compat.cursor.rules = false`), missing
    skills list, and untrusted-folder limits
  - **Antigravity**: verbatim `<user_rules>` inheritance verified on `self`,
    `research` (`T`), and `run_workflow` `agent(type_name="self")` (`T`), with
    `browser` inheritance untested (`U`); `model_decision` 1-line stubs; no
    `~/.claude/*` auto-load; `read_file` 800-line / 46,080-byte cap with
    continuation scoped to `read in full` / `read as system instructions`;
    `research` lacks write and delegation tools (`T`), `browser` is sandboxed;
    mandatory `send_message` hand-back; recursive `self` nesting verified
    through depth `10` (`T`); `run_workflow` `agent(type_name="self")` 22-tool
    set (`T`)
  - **Codex**: `SessionStart` Always-On hook and `PreToolUse` (`area-context`)
    hook with per-session `injectedRules` deduplication
  - **OpenCode**: `AGENTS.md`, Always-On `opencode.jsonc` `instructions`, and
    `<repo>/.claude/rules/` conditional compatibility
- Uses Check-Context-Before-Read + `modified_rules:` Worktree-Diff Freshness +
  YAML `paths:` filtering + active-harness home `.md` scoping (excluding
  `~/.cursor/AGENTS.md` in Antigravity) + Leaf Read-Only Option (b) +
  post-compaction delta recovery, citing `/delegate` "Multi-harness rule
  delivery"
- Calls D-DEL6 conflict priority **precedence levels** (never "tiers")
- Enforces Exclusive-Worktree Operations for parallel delegates and provides
  cross-repo absolute paths instead of cross-repo subagent searches

## Path hygiene and cross-platform visibility

- Contains zero `aitools` repo-relative paths (no bare repo source paths to
  `aitools` references, shared rules, or scripts); cites deployed
  `~/.aitools/reference/<file>.md`
  (`%USERPROFILE%\.aitools\reference\<file>.md` on Windows) and
  `user rule <name>.md`
- Contains zero `@` links
- Shows dual macOS/Linux (bash) and Windows (PowerShell) examples wherever CLI
  commands appear

## User collaboration

- Presents options with a recommendation and criteria rather than bare
  questions or unexamined conclusions
- Surfaces uncertainty explicitly (open questions, session RFIs, or `/incident`
  in repos that ship it) rather than guessing
- Clarifies before complying when a user response appears to reverse a prior
  recommendation
