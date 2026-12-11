# `/delegate` expected behaviors

## Auto-trigger tests

Should auto-load when:
- About to launch a sub-agent (`Agent` in Claude Code, `Task` via `CallDynamicTool` in Grok Build, `invoke_subagent` or `swarm` in Antigravity)
- About to launch a workflow or write a workflow script (`Workflow`, `Execute`, `run_workflow`)
- Writing a mission brief for a parallel session or cloud agent
- The `delegation-duty-guard` hook reported missing elements
- A mission stopped short or returned an unclear outcome (D-DEL14)
- User asks "how should I brief this delegate?"
- User says `/delegate`

Should NOT auto-load for:
- Producing a session handoff (that's `/handoff`)
- Checking on running missions (that's `/mission-control`)
- Normal coding tasks with no delegate

## Prompt content
- Every drafted prompt contains all ten elements of the skill's table:
  identity, rules and `CLAUDE.md` files, skills (with `/delegate` first),
  operational learning, where to find and how to read the parent session
  files, conflict priority (4-tier D-DEL6), permissions handling (`WRITE_BLOCKED`),
  mission manifest, naming conventions (the name prefix), mission brief
- The prefix appears verbatim and every named `.md` output starts with it
- No delegate name starts with `REPORT`, `SUMMARY`, `FINDINGS`, or `ANALYSIS`
- Paths are absolute; no "find the file" instructions across repos

## Environment limits
- Checks the nesting cap before planning a chain of delegates (Claude Code
  default 3 / web 1; Grok Build depth 5; Antigravity `research`/`browser`
  tool-restricted types)
- In the Claude Code web environment, does not plan a delegate that
  delegates further (cap 1)

## Antigravity behaviors
- `shared/skills/delegate/SKILL.md` is strictly `< 20,000` bytes and loads in a
  single Antigravity `read_file` call with NO `Partial read` truncation;
  Antigravity specifics are loaded on demand from `references/antigravity.md`
- Drafted Antigravity delegation prompts and mission brief `return` nodes
  explicitly mandate `send_message` to the parent's `Conversation ID` for the
  final AAR and immediate D-DEL9 / `WRITE_BLOCKED` blocker reports (final
  plain-text output is not relayed)
- Recognizes a parent-supplied Option (b) compact skills list
  (`shared/rules/delegation-read-list.md`) as satisfying D-DEL15 without
  re-running a manual 8-directory skill scan on routine missions
- Uses Antigravity `jq` transcript queries (`USER_INPUT` / `SYSTEM_MESSAGE`)
  instead of `read-session.py` and omits `Co-Authored-By:` from Antigravity
  commits (RFI `1d6c-4`)

## Verification
- Checks prefixed output files exist after the delegate returns
- Writes `WRITE_BLOCKED` content from the delegating agent through the same gates
- Spot-checks at least one cited source and one item reported clean
