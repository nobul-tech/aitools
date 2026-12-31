# `/delegate` Reference: Claude Code Specifics and Environment Limits

## Intent

### Purpose

Specify Claude Code delegation mechanics, single-owner rule delivery,
worktree-diff freshness, the launch recipe that sets and checks a delegate's
model and effort (D-DEL16), transcript readers, 10-element hook scoring,
verified environment limits, and stopped-mission forensics.

### Scope

Claude Code local, Desktop, and web delegation mechanics, native rule loading
and `modified_rules:` worktree overrides, the model and effort of delegates,
transcript paths and readers, deployed hook enforcement, environment limits,
and the D-DEL14 stopped-mission case study. Core harness-neutral doctrine
stays in `../SKILL.md`; other harnesses stay in `antigravity.md` and
`grok-build.md`.

### Audience

Every agent delegating or running as a delegate in Claude Code (local,
Desktop, or web) across any repository.

Load this file alongside `../SKILL.md` whenever your active harness is
**Claude Code**. Source of record for limits: `/tool-ops` and deployed
`~/.aitools/reference/tool-ops-claude-code.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-claude-code.md` on Windows).
Verify limits before relying on them; versions move.

## Single-owner rule delivery and worktree freshness

- **Native single-owner loading:** main sessions and general-purpose `Agent`
  subagents automatically load `~/.claude/CLAUDE.md`, repo `CLAUDE.md`, and
  unscoped `.claude/rules/*.md` at launch, and natively lazy-load rules with
  YAML `paths:` frontmatter when matching files are read. Never duplicate
  `.claude/rules/*.md` via `@`-imports in `CLAUDE.md` or foreign harness rule
  directories, and exclude `~/.cursor/AGENTS.md`.
- **Fallback launch paths:** `SubagentStart` hooks and brief
  `required-context` close the gap only for launch paths that omit native
  rules: `Explore`, `Plan`, other tool-restricted built-in types, and
  `Workflow` `agent()` calls.
- **Check-Context-Before-Read:** check active context first. Skip re-reading
  any rule whose verbatim body is already loaded and absent from
  `modified_rules:`.
- **Worktree-Diff Freshness (`modified_rules:` override):** general-purpose
  `Agent` delegates inherit project `CLAUDE.md`, `.claude/rules/`, and
  `.claude/skills/` from the **session's working directory** (typically the
  main checkout), not from a linked worktree. Whenever the mission brief lists
  paths in `modified_rules:` (from `git diff --name-only origin/main..HEAD`),
  read those modified worktree files once from disk so branch rule updates
  govern. Never override base-commit review rules.
- **Post-compaction recovery:** auto-loaded rules persist across compaction;
  reload only the active mission brief and un-injected task delta.

## Claude Code specifics

These tool, id, and path names apply to Claude Code. On other harnesses, load
`antigravity.md` or `grok-build.md` instead; do not invent mappings from the
names below.

- **Own id.** `<ssid4>` is the last 4 hex digits of your **session id** (when
  top-level) or your **agent id** (when a subagent). A subagent learns its own
  id from either:
  - a `TaskStop` error (`Task ... is owned by ...; agent <my id> cannot stop it`)
  - its parent session transcript by searching for
    `"agentId":"...","description":"<missionName>`
  Each agent is responsible for knowing its own session or agent id.
- **Launch call.** Claude Code's `Agent` tool or dynamic `Workflow` tool. Its
  `description` equals the `.meta.json` `description` and is the only link
  from the mission name to the delegate's `agentId` — start `description` with
  the mission name. Choose the agent type, and leave out `model` and `effort`,
  as "Model and effort of delegates" below says.
- **Delegate transcript.**
  `~/.claude/projects/<project-dir>/<parent-session-id>/subagents/agent-<delegateAgentId>.jsonl`
  (`%USERPROFILE%\.claude\projects\<project-dir>\<parent-session-id>\subagents\agent-<delegateAgentId>.jsonl`
  on Windows), with a sibling `.meta.json`. Nested delegates land flat in the
  same `subagents/` directory. A background launch returns `agentId` and an
  `output_file` at `.../tasks/<agentId>.output`; no session id is returned.
- **Own / parent transcripts.** Session agents:
  `~/.claude/projects/<project-dir>/<parent-session-id>.jsonl`. Subagents:
  `~/.claude/projects/<project-dir>/<parent-session-id>/subagents/agent-<agentId>.jsonl`.
- **Parent reader.** Deployed `~/.aitools/bin/read-session.py` and
  `~/.aitools/bin/read-session-full.py`
  (`%USERPROFILE%\.aitools\bin\read-session.py` and
  `%USERPROFILE%\.aitools\bin\read-session-full.py` on Windows) parse Claude
  Code JSONL transcripts. Pass the parent transcript path plus these readers
  in the prompt.
- **Skills loading.** Tell the delegate to invoke `/delegate` via the `Skill`
  tool (`skill: "delegate"`), then invoke task skills; include each skill's
  `SKILL.md` path as a manual `Read` fallback.
- **Immediate blocker / `WRITE_BLOCKED` channel.** `SendMessage` to the
  delegating agent (and record again in the AAR).
- **Hooks scoring prompts (10 elements and advisories).** Two deployed hooks
  dispatched via `~/.aitools/hooks/dispatch.py`
  (`%USERPROFILE%\.aitools\hooks\dispatch.py` on Windows) run in observe mode,
  remind you to load `/delegate`, and score every prompt against all **10
  `/delegate` elements** (`identity`, `rules`, `skills`, `OL`, `transcripts`,
  `conflict`, `WRITE_BLOCKED`, `md-prefix`, `brief`, `scratch`):
  - `delegation-duty-guard`
    (`~/.aitools/hooks/ait_hooks/hooks/delegation_duty_guard.py`, `PreToolUse`
    on `Agent`/`Task`)
  - `workflow-delegation-guard`
    (`~/.aitools/hooks/legacy/workflow-delegation-guard.sh`, `PreToolUse` on
    `Workflow`/`Execute`, scoring each `agent()` prompt)
  Brief RC-ID references satisfy the `rules` element without repeating file
  lists in the prompt. The scorer also emits non-blocking advisories for:
  1. `Skill overrides: none.` contradicting shipping references (`pr-ship` or
     `shipping.md`) paired with `PAUSE` or `NEVER merge` (read-only audit
     missions exempt).
  2. Level >= 2 launches listing fewer than `level` distinct ancestor
     transcript paths (include parent plus every ancestor up to root).
  3. Unnegated foreign `~/.cursor/AGENTS.md` references.
  Hook findings reach Claude via `additionalContext`.
- **Standing-order hook specifics.** `standing-order-guard`
  (`~/.aitools/hooks/ait_hooks/hooks/standing_order_guard.py` via
  `~/.aitools/hooks/dispatch.py`) blocks `cat`/`head`/`tail`/`sed`/`awk`
  outside a pipeline (read-only `sed -n 'Np' file` is allowed; use `Read`),
  `;` inside `pwsh -Command` (use `pwsh -File`), `&&`, `||`, `;`, `$(...)`,
  backticks, 4+ line commands, and globs in `rm`. To wait, use the `Monitor`
  tool or a scratch script with an until-loop; never a foreground `sleep`.
- **Scratch directory naming.** `<worktree>/.scratch/session-<id>/` uses the
  full `<id>` or mission name verbatim (no 10-character cap; see `/scratch`).
- **Commit attribution.** End commit messages with the session's
  `Co-Authored-By:` line from active instructions unless the repository
  contract directs otherwise.

## Model and effort of delegates (D-DEL16)

Commander decision D-DEL16 (2026-12-30) applies to Claude Code only: the
delegating agent sets the model and effort of every delegate it launches, and
checks them. The models and efforts have one copy, the policy table in aitools
`rfcs/0006-delegation-architecture.md` "Amendment 2026-12-30"; the list in
step 1 repeats only its work types and agent types. The commander's words are
in `~/.aitools/reference/delegation-reference.md` (D-DEL16). The Claude Code
facts behind this recipe are items #39 to #43 of
`~/.aitools/reference/tool-ops-claude-code.md`. On Windows both deployed files
are under `%USERPROFILE%\.aitools\reference\`.

The model is fixed by **pinned agent types**: subagent definitions in
`~/.claude/agents/` (`%USERPROFILE%\.claude\agents\` on Windows) that carry a
full model ID and the effort. `aitools` deploys them once the implementing
change has shipped; until then they exist only where a project defines them in
its own `<project>/.claude/agents/`.

### Launch recipe

1. **Decide the delegate's work type and state it**: `work_type` and `model`
   in the `identity` section of the mission brief, and `work type: <id>` in
   the identity element of the prompt. This list maps work to agent types;
   the models and the effort are in the policy table and in the definitions.

   | Work type | The delegate | Agent type |
   | --- | --- | --- |
   | `code` | writes or reviews code: scripts, hooks, tests, CI | `code-delegate` |
   | `rfc` | writes or reviews an RFC | `rfc-delegate` |
   | `doc` | writes or reviews only other documents | `rfc-delegate` |
   | `other` | probes, read-only research, housekeeping | `general-purpose`; the brief states the model |

   A mission that changes any code is `code`; it launches its document
   reviewer as `rfc` or `doc`.

2. **Launch the pinned agent type with no `model` and no `effort`
   parameter.** A parameter overrides the pin. Never pass `model: "opus"`: the
   parameter takes aliases only, cannot name a version, and from a Fable
   session that alias ran Opus 5.6.

   ```text
   Agent(
     subagent_type: "code-delegate",
     description:   "<mission name> ...",
     prompt:        "<delegation prompt, stating `work type: code`>"
   )
   ```

   Name the type on every launch, at every nesting level. Never rely on
   inheritance: a delegate often needs another model than you run on.

3. **If the answer is `Agent type '<name>' not found`**, nothing started: your
   session has not loaded the pinned types. A session did not load
   definitions written while it ran (observed 2026-12-30); the cure is a
   session restart, which only the commander can do. Until then use the first
   line that applies:

   - You run on the model the delegate needs (your system prompt names your
     model): launch `general-purpose` with no `model` and `effort: "high"`.
     It should inherit your model (documented, not yet observed: step 4
     decides).
   - The delegate needs Fable and you do not run on it: launch
     `general-purpose` with `model: "fable"` and `effort: "high"` (observed
     from a Fable session only: step 4 decides).
   - The delegate needs Opus 5.5 and you do not run on it: do not launch.
     Send `MODEL_BLOCKED: <mission> needs claude-opus-5-5 and code-delegate is
     not loaded` to your delegating agent with `SendMessage` at once.

4. **Check the delegate in its transcript** (path under "Delegate
   transcript" above). Count the model IDs and the effort levels:

   macOS / Linux (bash):

   ```bash
   grep -o -E '"model":"claude-[^"]*"' <transcript> | sort | uniq -c
   grep -o -E '"output_config":\{"effort":"[^"]*"' <transcript> | sort | uniq -c
   ```

   Windows (PowerShell):

   ```powershell
   Select-String -Path <transcript> -Pattern '"model":"claude-[^"]*"' -AllMatches | ForEach-Object { $_.Matches.Value } | Group-Object | ForEach-Object { "$($_.Count) $($_.Name)" }
   Select-String -Path <transcript> -Pattern '"output_config":\{"effort":"[^"]*"' -AllMatches | ForEach-Object { $_.Matches.Value } | Group-Object | ForEach-Object { "$($_.Count) $($_.Name)" }
   ```

   Each command must print one line: the model ID of the delegate's row (the
   `model:` line of its pinned definition, or the policy table) and the row's
   effort. A second model ID fails the check. Never read `meta.json` for
   this: its `model` is the alias as passed, and its `pickedEffortModel` can
   name your own model.

   - Background launch (the main session's): check as soon as the delegate
     has answered once.
   - Foreground launch (a delegate's own launches wait for the child): check
     when the child returns, before you use its result.
   - Check again when its AAR arrives, and spot-check one of its delegates.

5. **On a mismatch**: stop the delegate if it still runs (`SendMessage`; the
   main session may `TaskStop` its level-1 delegate). Treat its output as a
   lead, not a deliverable; a review verdict from it does not count. Relaunch
   on the row's model. If you cannot, send `MODEL_BLOCKED: <mission> ran on
   <model>, needs <model>` to your delegating agent at once, and record a
   deviation (`cause: model mismatch`) in your AAR.

6. **Record it in your AAR**: each `transcript_spot_checks` entry also
   carries `work_type`, `launch` (the agent type and any `model` or `effort`
   parameter), `models`, `efforts` and `model_check` (`pass`, `fail` or `not
   run`, with the reason).

Every Claude Code delegate loads this file with `/delegate`, so the duty
passes down the chain; state each child's work type in its brief and prompt.

`delegation-duty-guard` will add an advisory to your context when an `Agent`
call would not give the row's model and effort; that check is designed and not
built (aitools `rfcs/0008-verification-quality-pipeline.md` "Amendment
2026-12-30"). Workflow `agent()` calls are not covered: launch `code`, `rfc`
and `doc` work with the `Agent` tool.

## Reading user sessions in Claude Code

Give these instructions to any delegate checking past user decisions:

- Live transcripts live under
  `~/.claude/projects/<project-dir>/<session-id>.jsonl`
  (`%USERPROFILE%\.claude\projects\<project-dir>\<session-id>.jsonl` on
  Windows) — very large; never load whole. Check any user session archive if
  configured on the machine.
- Query with the deployed readers in **reverse** chronological order, newest
  first, until answered. Include `AskUserQuestion` tool-result answers as well
  as plain user prompts.
- Record provenance (quote, session id, timestamp). Newer statements override
  older ones; only unanswered points become open questions with suggested
  answers.

macOS / Linux (bash):

```bash
python3 ~/.aitools/bin/read-session.py --help
python3 ~/.aitools/bin/read-session.py ~/.claude/projects/<project-dir>/<session-id>.jsonl --search "<phrase>"
```

Windows (PowerShell):

```powershell
python "$env:USERPROFILE\.aitools\bin\read-session.py" --help
python "$env:USERPROFILE\.aitools\bin\read-session.py" "$env:USERPROFILE\.claude\projects\<project-dir>\<session-id>.jsonl" --search "<phrase>"
```

## Claude Code workflows and messaging

- **Workflow agents.** A Claude Code `Workflow` script hard-codes one level of
  fan-out: its `agent()` calls have no `Agent`, `Task`, or `Workflow` tool
  regardless of `agentType` (verified 2026-10-26 for default and
  `general-purpose`), so the script encodes phases, `pipeline()`, and
  sequential gates directly. Every `agent()` prompt in the script must carry
  all 10 elements, mission name, and brief path. Prefer delegating commander
  agents over workflows unless a skill or order specifies `Workflow`.
- **Messages to running delegates (`SendMessage`).** Messages arrive on the
  delegate's next tool round and are authoritative. Use them for mid-flight
  corrections and instruct the delegate to forward corrections to any child
  delegates it has launched.

## Environment limits that shape delegation

Verify limits before relying on them; versions move. Source of record:
`/tool-ops` and deployed `~/.aitools/reference/tool-ops-claude-code.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-claude-code.md` on Windows).

- **Nesting depth.** `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` caps nesting
  (documented default 3). Claude Code web sets it to 1, removing the `Agent`
  tool from delegates there. Launches past the cap fail with `"Subagent
  nesting limit reached (depth N of M)"`. Plan chains within the cap and give
  non-delegating leaves the complete task.
- **Launch path controls delegation capability.** Verified on 2.1.307 (macOS)
  and 2.1.325 (Windows): `Agent` delegates keep `Agent` at levels 1-2 and lose
  it at level 3. `Workflow` `agent()` calls have no `Agent`, `Task`, or
  `Workflow` tool even with `agentType: 'general-purpose'`, and no delegate
  has `Workflow`.
- **Worktree isolation blocks `HOME` overrides** and confines writes to the
  worktree. Run isolated-`HOME` build scripts or test suites from a
  non-isolated delegate.
- **Subagent Markdown file-name block.** Claude Code's `Write` tool refuses
  subagent writes matching `^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$`
  (case-insensitive) with `"Subagents should return findings as text, not write
  report files. Include this content in your final response instead."` No
  setting disables this. The D-DEL1 mission prefix (`M03af-001-report.md`)
  avoids the block.
- **File access.** Subagents have been denied `Glob`/`Grep` outside their
  working repo while `Read` with an absolute path succeeded, and some types
  lack `Grep`/`Glob` altogether: pass explicit paths and allow `grep`/`find`
  in simple pipelines or scratch scripts when those tools are absent.
- **Follow-up messages.** `SendMessage` reaches a running delegate on its next
  tool round and resumes a finished one. A second `SubagentHandback` succeeds
  after resuming a finished delegate or waking from its `Monitor`, but is
  refused while a pre-handback background shell still runs or after that
  shell's completion wakes it (2.1.325 probes); on refusal, send content via
  `SendMessage`.
- **Identity and control (2.1.325).** Start every `Agent` `description` with
  the delegate's name (copied into `.meta.json` as the sole link to
  `agentId`). Record `agentId` at launch. Read transcripts from
  `subagents/agent-<agentId>.jsonl`, not `output_file` (empty until woken). A
  delegate cannot `TaskStop` its own child (message it instead; only the main
  session can stop level-1 children). Tell delegates to stop monitors and
  background shells before handing back so stray completions do not re-wake
  them.
- **Background delegates** may face write denials that foreground calls would
  prompt for; expect `WRITE_BLOCKED` and finish blocked writes from the
  caller.
- **A session stop ends every running delegate (2.1.335, Claude Desktop).** In
  the same second: the main session records `[Request interrupted by user]`;
  each background delegate receives `<status>killed</status>` ("stopped by the
  user or by the app connected to this session") and
  `"stoppedByUser":true,"sweptByStop":true` in `meta.json`. A foreground child
  gets neither — only `[Request interrupted by user]` at its transcript tail
  and a "rejected" result on the parent's `Agent` call. An interrupted tool
  call receives the same wording as a declined prompt (`"The user doesn't want
  to proceed with this tool use. The tool use was rejected ..."` followed by
  `[Request interrupted by user for tool use]`), so that text alone never
  proves the user declined anything.
- **Level-1 delegates' own launches run in the foreground (2.1.335, Claude
  Desktop).** Their `Agent` tool lacks `run_in_background` (passed values are
  ignored), `meta.json` records `"requestShape":"foreground"`, and the call
  blocks until the child returns (observed 25 minutes; 2.1.307 macOS and
  2.1.325 Windows returned async immediately). Inspect the launch result and
  launch blocking children last because a session stop ends both.
- **Shared `chrome-devtools` browser.** Parallel delegates share one browser
  whose active page can switch between calls; pass `pageId` on every call.

## Stopped-mission forensics in Claude Code (D-DEL14 detail)

**The last line is not the cause.** Claude Code writes identical text for a
user-declined prompt and a stop-interrupted tool call (`"The user doesn't want
to proceed with this tool use. The tool use was rejected ..."` plus
`[Request interrupted by user for tool use]`). Auto-mode refusals read
differently: `"Permission for this action was denied by the Claude Code auto
mode classifier."` Never tell the user "you declined" or "you rejected" unless
a transcript records their actual answer.

**Artifacts to inspect from the end:**

- Task notification `<status>`: `completed`, `failed` (with API error), or
  `killed`.
- Delegate `meta.json`: `finished`, `stoppedByUser`, `sweptByStop` (absent for
  a foreground child ended by a session stop, so absence does not rule out a
  stop).
- Delegate transcript (`subagents/agent-<agentId>.jsonl`, located via
  `description` in `meta.json`), reading from the end: last tool calls,
  results, and timestamps.
- Your own transcript at matching timestamps: a main-session `[Request
  interrupted by user]` in the same second as a child's "rejected" result
  proves a session stop, not a prompt rejection.
- Elapsed time from call to result: a prompt waits for an answer; a call that
  ran work and then returned "rejected" was interrupted.
- Whether a "rejected" launch started anyway: search `meta.json` descriptions
  for the child mission name; work in its transcript proves it ran.
- Resume a stopped delegate via `SendMessage` (continues from its transcript).

**Case study** (2026-12-08, session `64a39e81`, Claude Desktop 2.1.335):
Mission `7141-21` launched an independent reviewer for PR #192. Its `Agent`
call returned `"The user doesn't want to proceed with this tool use"` 89
seconds later and the mission ended. The session commander read only the final
records and wrongly told the user they had rejected the reviewer. Evidence
missed: the reviewer's transcript (89 seconds of active review ending in
`[Request interrupted by user]`), the mission's `meta.json`
(`"stoppedByUser":true,"sweptByStop":true`), the task notification (`killed`,
`"stopped by the user or by the app connected to this session"`), and the
parent's own `[Request interrupted by user]` in the exact same second. No
permission prompt had occurred (the reviewer started 0.2 seconds after
launch): a session-wide stop terminated both, leaving the interrupted call
with rejection text.
