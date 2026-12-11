# /planning expected behaviors

## Auto-trigger tests

Should auto-load when:
- Starting a new session on a multi-session plan
- User asks "how should we structure this work?"
- User asks about context budget or session scope
- User asks about subagent coordination
- Deciding between plan file vs direct implementation

Should NOT auto-load for:
- Reviewing an existing plan (that's /optimize-plan)
- Filing an incident (that's /incident)
- Normal coding tasks

## Context awareness
- Should reference the correct context-window tier (`1M+`, `~200k`, `<=100k`) for the current model
- Should adjust injection budget calculations per tier
- Should recommend 60-70% stop point
- Should direct agents to read open incidents via `/incident` skill (never cite raw incident registry JSON filenames)

## Batch sizing
- Should recommend 2-3 file chunks
- Should flag plans with 10+ file batches
- Should recommend verification between batches

## Subagent guidance
- Should recommend subagents for research and parallel work, and for code with cross-cutting rules only when the delegation prompt carries the required rules and read list (`/delegate`, `delegation-read-list.md`)
- Should recommend parallelization when queries or disjoint batches are independent (including always-async `invoke_subagent`/`run_workflow` in Antigravity)
- Should warn about the subagent context gap across harnesses (Claude Code `paths:`/worktree behavior, Grok Build missing skills list, Antigravity no `~/.claude/*` auto-load) and harness-specific constraints (`read_file` 800-line / 46,080-byte cap, `research`/`browser` sandboxes, mandatory `send_message` hand-back, nesting caps)

## User collaboration
- Should present options rather than conclusions
- Should flag uncertainty as incidents rather than guessing
- Should ask clarifying questions when ambiguous
