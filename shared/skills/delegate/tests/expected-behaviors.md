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
- Every drafted prompt contains every element of the skill's table:
  identity, required context, skills (with `/delegate` first),
  operational learning, where to find and how to read the parent session
  files, conflict priority (4-tier D-DEL6), permissions handling (`WRITE_BLOCKED`),
  name prefix, mission brief, scratch
- The brief `required-context` uses `<parentSid4>-RC<NNN>` ids
- The prompt lists those RC ids in execution order, reminds the always-on items, and points at the brief list without repeating the detailed item list
- Startup order is: read the brief, then execute RC ids; RC001 is `/delegate` `read in full`
- Always-required items: `/delegate`, user-scope and repo-scope `CLAUDE.md`/`AGENTS.md`/`GEMINI.md`, user-scope and repo-scope rules, `/scratch`, skills front matter
- User-scope and repo-scope `CLAUDE.md`, `AGENTS.md`, and `GEMINI.md` are named, not pathed
- Rules are listed by scope and by home- or repo-relative base directories only
- Skill and front-matter paths are repo-relative or user-relative; absolute only outside those two trees
- Skill items say `read in full` or `read frontmatter only`
- The prefix appears verbatim and every named `.md` output starts with it
- Mission names use `M<ssid4>-<NNN>-<mission-title>`
- Briefs are placed with `/scratch` in `<scratch-dir>` as `<mission name>-brief.md`
- The brief schema has no `access`, `name_prefix`, `duties`, or `return` field
- No delegate name starts with `REPORT`, `SUMMARY`, `FINDINGS`, or `ANALYSIS`
- The prompt is filled from `references/prompt-skeleton.md`, not drafted from memory
- The skill example includes every prompt-table element and does not repeat the detailed required-context list

## Environment limits
- Loads `references/<harness>.md` and `/tool-ops` before planning a chain
- Checks the nesting cap in that harness reference (Claude Code default 3 /
  web 1; Grok Build depth 5; Antigravity `research`/`browser` tool-restricted
  types)
- In the Claude Code web environment, does not plan a delegate that
  delegates further (cap 1)

## Antigravity behaviors
- `shared/skills/delegate/SKILL.md` is strictly `< 20,000` bytes and loads in a
  single Antigravity `read_file` call with NO `Partial read` truncation;
  Antigravity specifics are loaded on demand from `references/antigravity.md`
- Drafted Antigravity delegation prompts explicitly mandate `send_message` to
  the parent's `Conversation ID` for the
  final AAR and immediate D-DEL9 / `WRITE_BLOCKED` blocker reports (final
  plain-text output is not relayed)
- Recognizes a parent-supplied compact skills list in `required-context`,
  marked `read frontmatter only`, as satisfying D-DEL15 without
  re-running a manual skill-directory scan on routine missions
- Uses Antigravity `jq` transcript queries (`USER_INPUT` / `SYSTEM_MESSAGE`)
  instead of `read-session.py` and omits `Co-Authored-By:` from Antigravity
  commits (RFI `1d6c-4`)

## Repo-neutral core
- Core shipping duty and limits stay general; the git/gh recipe lives in
  `references/shipping.md`; `RELEASE_NOTES.md`, stacked-PR history, and
  `scripts/` / `shared/hooks/` parallel-edit bans load from
  `references/aitools-repo.md` only when working in `aitools`

## Verification
- Checks prefixed output files exist after the delegate returns
- Writes `WRITE_BLOCKED` content from the delegating agent through the same gates
- Spot-checks at least one cited source and one item reported clean
