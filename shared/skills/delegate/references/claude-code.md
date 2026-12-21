# `/delegate` Reference: Claude Code Specifics and Environment Limits

**Intent**: **Purpose**: Hold the Claude Code-specific delegation mechanics,
transcript readers, environment limits, hook enforcement details, and the
D-DEL14 stopped-mission case study moved out of `shared/skills/delegate/SKILL.md`
for progressive disclosure. **Scope**: Claude Code local and web delegation
mechanics, verified environment limits (2.1.307, 2.1.325, 2.1.335), transcript
paths and readers, hooks, and stopped-mission forensic detail. NOT core
harness-neutral delegation doctrine (`../SKILL.md`). NOT Antigravity
(`antigravity.md`), Grok Build (`grok-build.md`), aitools repo rules
(`aitools-repo.md`), or the prompt skeleton (`prompt-skeleton.md`).
**Audience**: Agents delegating or running as delegates in Claude Code (local,
Desktop, or web).

Load this file alongside `SKILL.md` whenever your active harness is **Claude Code**.
Also read user-scope rules in `~/.claude/rules/` and repo-scope rules in
`.claude/rules/` when those directories exist.
Source of record for limits: `/tool-ops` skill and aitools
`~/.aitools/reference/tool-ops-claude-code.md`. Verify limits before relying on them;
versions move.

## Claude Code specifics

These tool, id, and path names are Claude Code's (with the aitools layer). On
other harnesses, load `antigravity.md` or `grok-build.md` instead; do not
invent a mapping from the Claude Code names below.

- **Own id.** `<ssid4>` is the last 4 hex digits of your **session id** if you
  are a top-level session, or your **agent id** if you are yourself a subagent. In
  Claude Code a subagent learns its own id from either:
  - a `TaskStop` error (`Task … is owned by …; agent <my id> cannot stop it`)
  - its parent session transcript by searching for the pattern
    `"agentId":"…","description":"<missionName>`
  Each agent is responsible for finding and knowing its own session or agent id.
- **Launch call.** Claude Code's `Agent` tool or dynamic `Workflow` tool. Its
  `description` equals the `.meta.json` `description` and is the only link from
  the mission name to the delegate's `agentId` — so the description must start
  with the mission name.
- **Delegate transcript.**
  `~/.claude/projects/<project-dir>/<parent-session-id>/subagents/agent-<delegateAgentId>.jsonl`,
  with a `.meta.json` beside it. Nested delegates land flat in the same
  `subagents/` directory. A background launch returns the `agentId` and an
  `output_file` at `…/tasks/<agentId>.output`; no session id is returned.
- **Own / parent transcripts.** For session agents,
  `~/.claude/projects/<project-dir>/<parent-session-id>.jsonl`. For subagents,
  `~/.claude/projects/<project-dir>/<parent-session-id>/subagents/agent-<agentId>.jsonl`.
- **Parent reader.** `read-session.py` / `read-session-full.py` (deployed in
  `~/.aitools/bin/`) read a Claude Code session JSONL — give the delegate the
  parent-transcript path plus these readers.
- **Skills loading.** Tell the delegate to invoke `/delegate` via the `Skill`
  tool (`skill: "delegate"`), then invoke task skills; include each skill's
  `SKILL.md` path to read by hand if one will not load.
- **Immediate blocker / `WRITE_BLOCKED` channel.** `SendMessage` to the
  delegating agent (and record again in the AAR).
- **Hooks checking prompts.** Two hooks (dispatched via
  `shared/hooks/dispatch.py`) check the eight elements, in observe mode, and
  remind you to load `/delegate`: `delegation-duty-guard`
  (`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`, `PreToolUse` on
  `Agent`/`Task`, the prompt) and `workflow-delegation-guard`
  (`shared/hooks/legacy/workflow-delegation-guard.sh`, `PreToolUse` on
  `Workflow`/`Execute`, each `agent()` prompt of the script). Their output,
  with the missing elements, reaches Claude as `additionalContext`.
- **Standing-order hook specifics.** `standing-order-guard`
  (`shared/hooks/ait_hooks/hooks/standing_order_guard.py` via
  `shared/hooks/dispatch.py`) blocks `cat`/`head`/`tail`/`sed`/`awk` outside a
  pipeline (read-only `sed -n 'Np' file` is allowed; use `Read`), `;` inside
  `pwsh -Command` (use `pwsh -File`), `&&`, `||`, `;`, `$(...)`, backticks,
  4+ line commands, and globs in `rm`. To wait, use the `Monitor` tool or a
  scratch script with an until-loop; never a foreground `sleep`.
- **Scratch directory naming.** Scratch directory names under
  `<worktree>/.scratch/session-<id>/` are used **verbatim** (full `<id>` or
  mission name, e.g., `session-38dc-1-subtx` — **no 10-character cap**; see
  `/scratch`).
- **Commit attribution.** End commit messages with the session's attribution
  line (`Co-Authored-By: ...`) from your current instructions.

## Reading the commander's sessions in Claude Code

Give this to any delegate that may need the commander's decisions:

- Live transcripts: `~/.claude/projects/<project-dir>/<session-id>.jsonl`
  (very large — never load one whole).
- User repo archive (aitools: the dotprofile `sessions/`).
- Read with the harness readers (`read-session.py --help`,
  `read-session-full.py --help`; deployed in `~/.aitools/bin/`), filtered to
  the user's prompts, in REVERSE chronological order, newest first, until the
  question is answered.
- His answers to `AskUserQuestion` forms are tool results, not plain prompts:
  filter those too.
- A newer statement overrides an older one; record provenance (quote, session
  id, timestamp). Only what the record cannot answer becomes an open question
  with a suggested answer.

## Claude Code workflows and messaging

- **Claude Code Workflow Agents.** A Claude Code workflow is a script that
  hard-codes one level of fan-out agents: its `agent()` calls have no `Agent`,
  `Task`, or `Workflow` tool, whatever their agent type (verified 2026-10-26
  for default and `general-purpose`), so the workflow script itself must encode
  the structure (phases, `pipeline()`, sequential gates). An agent using the
  `Workflow` tool must ensure every `agent()` prompt in a script carries all
  elements, including mission name and briefing. Commander agents that can
  delegate are preferred over workflows, but use workflows where the skill or
  instructions call for that tool.
- **Messages to running delegates (`SendMessage`).** Messages arrive at the
  delegate's next tool round and are authoritative. A delegate must adhere to
  the chain of command; use them for corrections, and tell the delegate to pass
  corrections to delegates it has already briefed.

## Environment limits that shape delegation

Verify these before relying on them; versions move. Source of record:
`/tool-ops` skill and aitools `~/.aitools/reference/tool-ops-claude-code.md`.

- **Nesting depth.** Claude Code caps sub-agent nesting with
  `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` (documented default 3). The Claude
  Code web environment sets it to 1: a delegate there has no `Agent` tool and
  cannot delegate further. A launch past the cap fails with `"Subagent nesting
  limit reached (depth N of M)"`. Plan the chain to fit the cap; give a
  delegate that cannot delegate the whole task.
- **Launch path decides whether a delegate can delegate.** Claude Code 2.1.307
  (macOS), level 3 re-verified 2.1.325 (Windows): delegates launched with the
  `Agent` tool have it at levels 1-2 and lose it at level 3. A `Workflow`
  `agent()` has no `Agent`, `Task`, or `Workflow` tool, with or without
  `agentType: 'general-purpose'` (re-verified 2026-10-26), so it cannot
  delegate at all, and no delegate has `Workflow`.
- **Worktree isolation blocks `HOME` overrides** and confines writes to the
  worktree. Run isolated-`HOME` work (aitools `build-deploy.sh`, test suites)
  from a non-isolated delegate.
- **Sub-agent Markdown file-name block.** Claude Code's `Write` tool refuses a
  sub-agent write whose file name matches
  `^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$` (case-insensitive), with
  `"Subagents should return findings as text, not write report files. Include
  this content in your final response instead."` No setting controls it. The
  D-DEL1 prefix avoids it (`M03af-001-report.md` is allowed).
- **What a sub-agent receives** varies: the `Agent` tool's general-purpose
  agents receive the `CLAUDE.md` files and the rules without `paths:`
  frontmatter at launch, and `paths:` rules only after they read files
  (2.1.325); Explore, Plan, and some built-in types omit them. Project rules,
  `CLAUDE.md`, and project skills come from the session's working directory
  (observed: the main checkout, for a session started there), not the
  delegate's worktree, so a delegate on a branch that changes a rule gets the
  session directory's copy. Always-required `required-context` exists because of this.
- **File access.** Sub-agents have been denied `Glob`/`Grep` outside their
  working repo while `Read` with an absolute path worked, and some delegates
  have no `Grep`/`Glob` at all: pass explicit paths, and tell them to use
  `grep`/`find` in pipelines or scratch scripts when those tools are absent.
- **Follow-up messages.** `SendMessage` to a running delegate's id is delivered
  at its next tool round; a message to a finished one resumes it. A second
  `SubagentHandback` is delivered after a resume of a finished delegate or a
  wake by its own `Monitor`'s event, and refused after a resume while a
  background shell it started before its first report still runs, or after that
  shell's completion wakes it (2.1.325 probes); if it is refused, the delegate
  sends the content by `SendMessage`.
- **Identity and control** (2.1.325; `/tool-ops`, "Delegate Identity,
  Transcripts and Control"). Start every `Agent` `description` with the
  delegate's name: `meta.json` copies it, and it is the only link from the name
  to the `agentId`. Record the `agentId` the launch returns. A delegate's
  transcript is `subagents/agent-<agentId>.jsonl` under the main session's
  project folder, not the `output_file` (observed empty until the delegate is
  woken again). A delegate cannot `TaskStop` its own delegate: message it
  instead (the main session can stop a level-1 delegate it launched). Tell
  delegates to stop their own monitors and background shells before handing
  back: they outlive the hand-back, and their completion can bring the delegate
  back to report again.
- **Background delegates** may be denied writes they would get approval for in
  the foreground; expect `WRITE_BLOCKED` and plan to write from the delegating
  agent. Whether Claude Desktop shows the commander an approval prompt for a
  background delegate's call: not verified (the 2026-12-08 case first read that
  way was a session stop, below).
- **A session stop ends every running delegate** (2.1.335, Claude Desktop;
  `/tool-ops` item #37). In the same second: the main session's `[Request
  interrupted by user]`; for each background delegate, a task notification
  `<status>killed</status>` ("stopped by the user or by the app connected to
  this session") and `"stoppedByUser":true,"sweptByStop":true` in its
  `meta.json`. A foreground child (a delegate's own delegate, next bullet) gets
  neither: its end shows only as `[Request interrupted by user]` at the tail of
  its transcript and as the "rejected" result of its parent's `Agent` call. A
  tool call the stop interrupts gets the text of a declined permission prompt
  (`"The user doesn't want to proceed with this tool use. The tool use was
  rejected ..."`), then `[Request interrupted by user for tool use]`: that text
  alone never shows that the commander declined anything.
- **A level-1 delegate's own launches run in the foreground** (2.1.335, Claude
  Desktop; `/tool-ops` item #38). Its `Agent` tool has no `run_in_background`
  parameter (a value passed anyway is ignored); its delegates' `meta.json` say
  `"requestShape":"foreground"`, and its `Agent` call returns only with the
  child's report (observed: 25 minutes). At 2.1.307 (macOS) and 2.1.325
  (Windows) the same kind of launch returned at once as `"Async agent launched
  successfully"`. The platform is an unlikely cause; whether the version or the
  entrypoint (Claude Desktop) is: unknown, so check the launch result. Plan for
  the wait: launch the child last, or keep work that must not wait in the
  delegating agent; a stop during the wait ends both.
- **The chrome-devtools browser is shared** between parallel delegates: the
  selected page can switch under them, so pass `pageId` on every call.

## Stopped-mission forensics in Claude Code (D-DEL14 detail)

**The last line is not the cause.** Claude Code writes the same text into a
call declined at a permission prompt and into a call a stop interrupted:
`"The user doesn't want to proceed with this tool use. The tool use was
rejected ..."`, then `[Request interrupted by user for tool use]` (`/tool-ops`
item #37). An auto-mode refusal reads differently: `"Permission for this action
was denied by the Claude Code auto mode classifier."` Until the evidence shows
who acted, the cause is unknown. Never tell the commander "you declined" or
"you rejected" unless a transcript holds his answer.

**Artifacts to inspect from the end:**
- The task notification's `<status>`: `completed`, `failed` (with the API
  error), or `killed`.
- The delegate's `meta.json`: `finished`, `stoppedByUser`, `sweptByStop`. A
  foreground child a stop ended has none of them: a missing flag is not
  evidence that it was not stopped.
- The delegate's transcript (`subagents/agent-<agentId>.jsonl`, found by its
  `description` in the `meta.json` files), from the end: its last tool calls
  and results, with timestamps.
- Your own transcript at the same timestamps: a `[Request interrupted by user]`
  in the main session in the same second as the delegate's "rejected" result is
  a session stop, not a decision about that call.
- Elapsed time from call to result: a call that waited on a prompt ends when
  the commander answers; a call that ran (a delegate's work, a test run) and
  then reads "rejected" was interrupted.
- Whether a "rejected" launch started anyway: search `meta.json` descriptions
  for the child's mission name. A transcript with work in it means the child
  ran.
- Resume a stopped delegate with `SendMessage` (it resumes from its
  transcript).

**Case** (2026-12-08, viewsesh session `64a39e81`, Claude Desktop 2.1.335).
Mission `7141-21` launched an independent reviewer for aitools PR #192. Its
`Agent` call returned `"The user doesn't want to proceed with this tool use"`
89 seconds later, and the mission ended. The session commander read the
mission's last records, took the "rejected" result as the cause, and told the
commander he had rejected the reviewer. He had never been asked. What it did
not read or did not weigh: the reviewer's transcript (89 seconds of review
work, ending with `[Request interrupted by user]`), the mission's `meta.json`
(`"stoppedByUser":true,"sweptByStop":true`), the mission's task notification in
its own context (`killed`, `"stopped by the user or by the app connected to
this session"`), and its own `[Request interrupted by user]` in the same second
as the "rejected" result. No permission prompt was raised for the launch (the
reviewer's prompt arrived 0.2 seconds after the call): a stop of the whole
session ended the mission and its reviewer, and the interrupted `Agent` call
got the rejection text. Who issued the stop is not recorded.
