# b2eb-1-gbprobe report: Grok Build hook payloads, matchers, SubagentStart and compaction hook output

**Intent**: **Purpose**: measured evidence of the hook event payloads, matcher behaviour and context-injection channels in Grok Build, so baf2-6-hooks can change the aitools hooks from evidence. **Scope**: headless runs under an isolated `GROK_HOME`/`HOME` with log-only capture hooks. NOT changes to any repo file. NOT compaction settings (baf2-5). NOT Claude Code (b2eb-2-ccprobe). **Audience**: baf2-6-hooks; the commander (table (a)).

v1.0, 2026-12-10, mission b2eb-1-gbprobe (Grok session id 1519532a-1a8e-470b-b938-7b608a33ef00), delegated by baf2-6-hooks (agent 48303ccc-e158-481f-a608-212c7dd2b2eb), session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2.

## Bottom line

1. **Hooks see Grok's internal tool names, not the names the model calls.** Shell arrives as `run_terminal_command`, Write as `write`, StrReplace as `search_replace`, Read as `read_file`, Grep as `grep`, Glob as `list_dir`. A Task launch through `CallDynamicTool` arrives unwrapped as `spawn_subagent`. Execute arrives as `Execute`. `CallDynamicTool` itself never appears as a tool name.
2. **The current aitools matchers mostly fire** (`Bash`, `Write|Edit`, `Read|Grep`, `Agent`), because Grok maps Claude names onto its own. `Workflow` matches nothing. Two scripts break on the payload even though their matcher fires:
   - `delegation-duty-guard.sh` requires `tool_name` `Agent|Task` but receives `spawn_subagent`.
   - `glossary-skill-guard.sh` reads `file_path` but a Read sends `target_file`.
3. **SubagentStart output reaches no model.** This holds for `systemMessage`, a top-level `additionalContext` and `hookSpecificOutput.additionalContext`. PreToolUse/PostToolUse `hookSpecificOutput.additionalContext` does reach a subagent (and the main session), on the result of the tool call. Child events carry `subagentType` and the child's own `sessionId`.
4. **PreCompact and PostCompact output reaches no model.** A marker that PostCompact writes, turned into `additionalContext` by the next PostToolUse, does reach it. Headless `grok -p "/compact" --resume <id>` runs the compaction (`source: "manual"`).
5. **SessionEnd fires for every child session, background ones included**, with `subagentType` and the child's own `transcriptPath`. SessionStart never fires for a child.
6. `/handoff` is in a main session's skills list when it is in `~/.claude/skills`. A subagent has no skills list at all.

## Method and route

- Binary: `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106) [unified]` (`/Users/new-jose/.grok/bin/grok` -> `agent-host`).
- **Route: daemon route, for every capture below.** Each run started its own transient agent-host daemon under the isolated `GROK_HOME`. Sessions were stored as `gh1/agent-host/sessions/<id>/session.sqlite` and transcripts under `gh1/agent-host/projects/<encoded cwd>/agent-transcripts/`, the layout baf2-5 recon R3 identified as the daemon route. Whether the native (shell) route can be selected on this unified build is unknown; I did not find a flag for it.
- **Preset:** the Cursor preset tools. The model's tool list was `Shell, Glob, Grep, Read, StrReplace, Write, SendToCall, Execute, SendToAgent, AskQuestion, GetDynamicTools, CallDynamicTool`. Through `CallDynamicTool` namespace `cursor` it could reach `AwaitShell, CreateGoal, Delete, EditNotebook, ..., Task, TodoWrite, ...` (T1 answer). No flag was needed; I found no headless way to select another preset.
- **Isolation:** runs used `env -i HOME=<S>/home-gh1 GROK_HOME=<S>/gh1`, cwd `<S>/gbprobe` (its own `git init`), model `claude-haiku-5-5`, `--always-approve --no-memory --output-format json`. `<S>` = `/Users/new-jose/repos/aitools/.scratch/worktrees/baf2-6-hooks/.scratch/session-b2eb-1-gbp`. The live `~/.grok`, `~/.claude` and `~/.cursor` were not written, and the real user hooks did not run in my probe sessions.
- **Hook sources, all capture-only** (`<S>/cap.py <label>`, which logs stdin and env to `<S>/cap/capture.jsonl` and always exits 0):
  - Grok native, `gh1/hooks/capture.json`: 14 PreToolUse and 14 PostToolUse matcher groups (one per matcher in objective 2, plus `*`), and one `*` group for each other event.
  - Claude compatibility, `home-gh1/.claude/settings.json`: the same events and matchers as the live `~/.claude/settings.json`. PreToolUse `Bash`, `Read|Grep`, `Agent`, `Workflow`; PostToolUse `Write|Edit`; SessionStart, SessionEnd and Stop.
  - Project, `gbprobe/.grok/hooks/proj.json`: PreToolUse `*` and SessionStart `*`.
  - Each group's handler has a distinct `args` label, so every group is a separate handler.
- **Load check:** `grok inspect --json` listed 49 hooks with `projectTrusted: false`; project hooks need folder trust even headless. After I wrote `gh1/trusted_folders.toml` for the probe folder it listed 51, project hooks included (`run-inspect0-out.log`, `run-inspect1-out.log`).
- **Canaries:** only the `*`/grok handler prints canaries, each string unique to its event and channel (table (b)). Delivery was checked two ways: the test agent's verbatim report, and a scan of every stored session file for every canary (`<S>/canary-scan.py`).

| Run | What | Session ids |
|---|---|---|
| T1 | Main session: Shell, Write, StrReplace, Read, Grep, Glob | 6fefda4f |
| T2 | Foreground Task via CallDynamicTool | parent 54fbf782, child 4eafac5a |
| T3 | Execute with `host.agent(...)` then `await h.wait()` | parent 1d150c6b, child 3e64f060 |
| T4a/b/c | Seed; `-p "/compact" --resume`; resume with one Shell call | d404bfe4 (all three) |
| T5 | `GROK_AUTO_COMPACT_THRESHOLD_PERCENT=2` plus large outputs (auto-compaction attempt) | 4ace3476 |
| T6 | Skills list, main and child (three harness skills copied into the isolated HOME) | parent 72e81aab, child a0e9ab0e |
| T7 | CallDynamicTool to TodoWrite and Delete; background Task | parent d032fe2d, child aecc3d4e |

## (a) Tool events: what the model calls, what the payload says, which matchers fire

Every tool event carries the camelCase keys plus snake aliases: `toolName`/`tool_name` (same value), `toolInput`/`tool_input`, `toolUseId`/`tool_use_id`, `transcriptPath`/`transcript_path`, `toolInputTruncated`. PostToolUse adds `toolResult`/`tool_response`, `toolResultTruncated`, `durationMs`/`duration_ms` and `isBackgrounded`. PreToolUse and PostToolUse fired the same matchers for every tool.

| Model calls (Cursor preset) | `tool_name` in payload | `tool_input` keys | Matchers that fired (of the 14 tested) |
|---|---|---|---|
| `Shell` | `run_terminal_command` | `command`, `description` | `*`, `Bash`, `Shell`, `run_terminal_command` |
| `Write` | `write` | `file_path`, `content` | `*`, `Write\|Edit`, `Write\|Edit\|StrReplace` |
| `StrReplace` | `search_replace` | `file_path`, `old_string`, `new_string` | `*`, `Write\|Edit`, `StrReplace`, `Write\|Edit\|StrReplace` |
| `Read` | `read_file` | `target_file` | `*`, `Read\|Grep` |
| `Grep` | `grep` | `pattern`, `path`, `output_mode` | `*`, `Read\|Grep` |
| `Glob` | `list_dir` | `pattern`, `target_directory` | `*` only (no `Glob` matcher was tested) |
| `CallDynamicTool` (cursor, `Task`) | `spawn_subagent` | `description`, `prompt`, `background` (no subagent type) | `*`, `Agent`, `Task`, `spawn_subagent` |
| `Execute` (JS cell with `host.agent`) | `Execute` | `code` | `*`, `Execute` |
| `GetDynamicTools` | `GetDynamicTools` | `namespace`, `toolName` | `*` only |
| `CallDynamicTool` (cursor, `TodoWrite`) | `todo_write` | `merge`, `todos` | `*` only |
| `CallDynamicTool` (cursor, `Delete`) | `Delete` | `file_path` | `*` only |

Per matcher:

| Matcher | Matched in Grok Build (daemon route) |
|---|---|
| `Bash` (aitools, standing-order-guard) | `run_terminal_command` (the model's Shell) |
| `Write\|Edit` (aitools, sh-file-fixup) | `write`, `search_replace` |
| `Read\|Grep` (aitools, glossary-skill-guard) | `read_file`, `grep` |
| `Agent` (aitools, delegation guards) | `spawn_subagent` (Task via CallDynamicTool); not `Execute`/`host.agent` |
| `Workflow` (aitools, workflow-delegation-guard) | nothing (no such tool) |
| `Shell` | `run_terminal_command` |
| `Task` | `spawn_subagent` |
| `StrReplace` | `search_replace` only (not `write`) |
| `Write\|Edit\|StrReplace` | `write`, `search_replace` |
| `Execute` | `Execute` |
| `CallDynamicTool` | nothing (dynamic calls are unwrapped to the inner tool) |
| `spawn_subagent` | `spawn_subagent` |
| `run_terminal_command` | `run_terminal_command` |

The isolated Claude-settings copy of the live matchers fired the same way as the Grok-native groups: `Bash`, `Read|Grep` and `Agent` on PreToolUse, `Write|Edit` on PostToolUse, and `Workflow` never. Grok loads `~/.claude/settings.json` hooks as a source with `vendor: "claude"` and `compatibilityStatus: "enabled"` (`run-inspect1-out.log`).

**Real user hooks in the live session (my own level-2 subagent session, not the probe):**
- `sh-file-fixup.sh` fired on my `Write` of `gbrun.sh`. Its `additionalContext` reached me as "Context from PostToolUse hook 'global/settings:post_tool_use[0].hooks[0]': sh-file-fixup: gbrun.sh — fixed: +x".
- `standing-order-guard.sh` refused my Shell `tail` ("Rejected: USO: Dedicated tools --: Use the Read tool ...").

**Explaining the session's events log (brief operational learning):**
- **standing-order-guard** works: `Bash` matches `run_terminal_command`, and the script reads `command`, which is in `tool_input`.
- **sh-file-fixup** works: `Write|Edit` matches `write` and `search_replace`, and the script reads `tool_input.file_path`, which Grok sends on this route. The docs (Tool Name Aliases) say "StrReplace and Write name the file in path, and Write holds the text in contents". That is falsified on the daemon route: the keys are `file_path` and `content`.
- **delegation-duty-guard** logs nothing: its matcher `Agent` fires on `spawn_subagent`, but the script gates on `_tool_re='"tool_name"[[:space:]]*:[[:space:]]*"(Agent|Task)"'` (`~/.claude/hooks/delegation-duty-guard.sh` line 139). `tool_name` is `spawn_subagent`, so it exits before checking anything.
- **glossary-skill-guard** (not in the log) reads `file_path` (`glossary-skill-guard.sh` line 34). A Read sends `target_file` and a Grep sends `path`, so it sees no path in Grok Build.
- **`host.agent` launches** are visible only as `Execute` with the prompt inside the `code` string. No `Agent` or `Workflow` matcher sees them.

## (b) SubagentStart: payload and which canaries reached the subagent

The payload fires in the **parent** session: `sessionId` and `GROK_SESSION_ID` are the parent's.
- Task launch: `cwd, description, hookEventName (subagent_start), hook_event_name (SubagentStart), permissionMode, promptId, sessionId, subagentId, subagentType, timestamp, transcriptPath, workspaceRoot`, plus snake aliases.
- `host.agent` launch: the same without `description` and `promptId`.
- `subagentId` equals the child's session id. `subagentType` was `general-purpose` for both launch paths. `transcriptPath` is the parent's transcript.

Canaries printed (all three in one JSON reply, exit 0), across T2, T3, T6 and T7:

| Channel | Canary | Reached the child? | Reached the parent? |
|---|---|---|---|
| `systemMessage` | `CANARY-SAS-SYS-q7` | no | no |
| top-level `additionalContext` | `CANARY-SAS-TOP-q7` | no | no |
| `hookSpecificOutput.additionalContext` | `CANARY-SAS-HSO-q7` | no | no |

Evidence: the child agents' verbatim reports (T2, T3) and `canary-scan.py` over every `session.sqlite`, `data.sqlite` and transcript JSONL in `gh1` (no `CANARY-SAS-*` anywhere). Assumption A4 is verified: SubagentStart is passive and cannot inject context.

Also not delivered, in any session: SessionStart (`CANARY-SS-SYS-k3`, `-TOP-k3`, `-HSO-k3`) and UserPromptSubmit `hookSpecificOutput.additionalContext` (`CANARY-UPS-HSO-MAIN-w2`, `-CHILD-w2`; the docs say an allowing hook's stdout is discarded).

## (c) Child-session tool events and PostToolUse context in a subagent

- **Identification.** Every event fired inside a child (UserPromptSubmit, PreToolUse, PostToolUse, SubagentStop, SessionEnd) carries **`subagentType`** (`general-purpose`), its own **`sessionId`** (the child id, equal to the parent's SubagentStart `subagentId`) and **`GROK_SESSION_ID`** = the child id. Its `transcriptPath` is `.../agent-transcripts/<parent id>/subagents/<child id>/<child id>.jsonl`. Main-session events have no `subagentType`. The field is the same for Task and `host.agent` children, so a hook cannot tell the two launch paths apart from a child's events.
- **PreToolUse and PostToolUse `hookSpecificOutput.additionalContext` reach the subagent.** `CANARY-PRE-HSO-CHILD-p1` and `CANARY-PTU-HSO-CHILD-t6` were reported verbatim by the Task child (T2) and the `host.agent` child (T3), both "in a system reminder attached to the Shell tool result". They are stored in the child `session.sqlite` and transcripts. Same in the main session (`-MAIN-` variants, T1 and T2).
- **Timing limit:** the text arrives with the result of the child's first tool call, so a child starts its first step without it, and a child that makes no tool call never receives it.

## (d) PreCompact and PostCompact

- **Trigger:** `grok -p "/compact" --resume d404bfe4-...` (T4b). Headless runs the slash command: exit 0, empty `text`, no UserPromptSubmit and no turn-end `Stop` for it. The order was SessionStart (`source: "load"`, from the resume), then PreCompact (17:56:52Z), then PostCompact (17:56:56Z), then the session-end Stop and SessionEnd. T4c then had a summary in context ("[Previous conversation summary]: Summary: / 1. Primary Request and Intent:") and recalled the code word ZEBRA-41.
- **Payload (both events):** `cwd, hookEventName (pre_compact|post_compact), hook_event_name (PreCompact|PostCompact), permissionMode, promptId, sessionId, source, timestamp, transcriptPath, workspaceRoot`, plus snake aliases.
  - **The trigger is in `source` (`"manual"`)**, not Claude Code's `trigger` field. The docs say the matcher tests the trigger (`manual`/`auto`).
  - No `customInstructions` and no summary text in either payload.
  - `transcriptPath` points to the session's transcript JSONL, which exists.
- **What reached the model after compaction (T4c):**

| Channel | Canary | Reached the model? |
|---|---|---|
| PreCompact `systemMessage` / top `additionalContext` / `hookSpecificOutput.additionalContext` | `CANARY-PRC-SYS-m4` / `-TOP-m4` / `-HSO-m4` | no (none stored anywhere) |
| PostCompact `systemMessage` / top `additionalContext` / `hookSpecificOutput.additionalContext` | `CANARY-POC-SYS-n5` / `-TOP-n5` / `-HSO-n5` | no (none stored anywhere) |
| Marker written by PostCompact, turned into `additionalContext` by the next PostToolUse (the first Shell call of T4c) | `CANARY-PTU-AFTERCOMPACT-r9` | **yes**: reported verbatim and stored in the session |
| SessionStart after compaction | none | **SessionStart did not fire after PostCompact** in T4b. The SessionStart in T4c was the resume (`source: "load"`), not the compaction. |

- The pre-compaction hook contexts (`CANARY-PRE/PTU-HSO-MAIN`) remain in the stored session but were not in the T4c model's context: the summary did not carry them.
- **Auto trigger not reached (T5):** with `GROK_AUTO_COMPACT_THRESHOLD_PERCENT=2` and about 226k tokens processed over 5 turns, no compaction happened (no Pre/PostCompact, no summary). This fits baf2-5 recon R4 (the threshold may apply only to `estimated-request` checks on this route). The `auto` payload is therefore unverified.

## (e) SessionEnd for a child session

SessionEnd fires in each child's own session at its end: foreground Task (T2), `host.agent` (T3), Task in T6, and background Task (T7). It fires from the Grok-native and the Claude-settings sources alike. Payload (T2 child, redacted):

```json
{"hookEventName": "session_end", "hook_event_name": "SessionEnd",
 "sessionId": "4eafac5a-...", "session_id": "4eafac5a-...",
 "cwd": "<S>/gbprobe", "workspaceRoot": "<S>/gbprobe",
 "timestamp": "2026-12-10T17:54:55.188911+00:00",
 "transcriptPath": "<S>/gh1/agent-host/projects/<enc>/agent-transcripts/54fbf782-.../subagents/4eafac5a-.../4eafac5a-....jsonl",
 "permissionMode": "bypassPermissions", "reason": "shutdown",
 "subagentType": "general-purpose", "transcript_path": "...", "permission_mode": "bypassPermissions"}
```

- `GROK_SESSION_ID` is the child id. The child's SubagentStop comes about 20 ms before it, with `lastAssistantMessage`, `phase: "gate"`, `subagentId` and `subagentType`.
- Every SessionEnd `transcriptPath` (13 of 13, parent and child) existed on disk.
- This explains `~/.claude/hooks/logs/tool-ops-audit.jsonl` lines 186-201: every aitools SessionEnd hook runs once per subagent end. The docs' filter is `subagentType` present -> exit 0.

## (f) /handoff in the skills list

- **Isolated HOME, no harness skills:** the main session listed 19 bundled skills (create-workflow, imagine, imagine-video, learn, long-running-background-tasks, migrate-workflow, build-with-ai, create-skill, docx, pdf, pptx, resume-claude, resume-codex, resume-cursor, resume-grok, skill-design-principles, statusline, threejs-frame-conventions, loop). No `handoff` (T4c).
- **Isolated HOME with `handoff`, `delegate` and `scratch` copied from `~/.claude/skills`:** the main session listed 22 skills, including all three (T6). Grok Build reads `~/.claude/skills` as a skills source. The live `~/.claude/skills/handoff/` exists (Nov 15), and baf2-6-hooks' live `grok inspect` listed `handoff user [claude]` (brief).
- **Subagent:** "SKILLS LIST PRESENT: no" (T6 child a0e9ab0e). A subagent gets no skills list, so `/handoff` and every other skill must reach it through its prompt or a hook.
- I did not inspect the live interactive session's skills list (no `grok` call against the real home after 09:53).

## (g) Sample payloads (one per event; paths shortened, no secrets present)

Full samples: `<S>/cap/samples-t2.txt` (T2 events) and `<S>/cap/samples-t4b.txt` (compaction). Raw: `<S>/cap/capture.jsonl` (every handler call, with env).

- Runner env on every hook: `GROK_HOOK_EVENT` (e.g. `pre_tool_use`), `GROK_HOOK_NAME` (e.g. `global/capture:pre_tool_use[0].hooks[0]`), `GROK_SESSION_ID` (the event's session: child id inside a child, parent id for SubagentStart), `GROK_WORKSPACE_ROOT` and `CLAUDE_PROJECT_DIR` (both the probe project). `CURSOR_PROJECT_DIR` and `CURSOR_VERSION` are unset.
- Common keys on every event: `hookEventName` (snake_case Grok value), `hook_event_name` (PascalCase Claude value), `sessionId`/`session_id`, `cwd`, `workspaceRoot`, `timestamp`, `permissionMode`/`permission_mode`.

```text
SessionStart     + source ("new" | "load"); on "load" also modelId, transcriptPath. No transcriptPath on "new".
UserPromptSubmit + prompt, promptId (+ subagentType in a child; + transcriptPath on a resumed session)
PreToolUse       + toolName, toolInput, toolUseId, toolInputTruncated, transcriptPath (+ subagentType in a child)
  e.g. {"toolName":"run_terminal_command","toolInput":{"command":"echo gbprobe-child","description":"Echo gbprobe-child"},
        "toolUseId":"toolu_01FN...","toolInputTruncated":false,"subagentType":"general-purpose", ...}
  e.g. {"toolName":"spawn_subagent","toolInput":{"description":"GBP child test probe","prompt":"You are a child test probe. ...","background":false}, ...}
PostToolUse      + toolResult, toolResultTruncated, durationMs, isBackgrounded (and tool_response, duration_ms)
  Shell result:  {"type":"Bash","output":[byte array],"output_for_prompt":"{\"output\":\"gbprobe-child\\n\",\"exitCode\":0}","exit_code":0,
                  "command":"...","truncated":false,"signal":null,"timed_out":false,"current_dir":"<S>/gbprobe","output_file":"","total_bytes":14,"was_bare_echo":true}
  Read result:   {"type":"ReadFile","FileContent":{"content":"1→beta\n","content_concise":"...","absolute_path":"...","offset":null,"raw_output":"beta\n","total_lines":1}}
  Task result:   {"success":{"conversationSteps":[{"assistantMessage":{"text":"<child's final answer>"}}],"agentId":"4eafac5a-...","durationMs":"9624"}}
  GetDynamicTools result: {"success":{"content":"{\"tool\":\"Task\",\"description\":...}"}}
SubagentStart    + subagentId, subagentType, transcriptPath (parent's), description and promptId (Task only)
SubagentStop     + subagentId, subagentType, phase ("gate"), stopHookActive, lastAssistantMessage, promptId, transcriptPath (child's)
Stop             + reason ("end_turn" | "shutdown"), stopHookActive, transcriptPath; on end_turn also promptId, lastAssistantMessage,
                   backgroundTasks, sessionCrons. Two Stops per headless session: end_turn, then shutdown at session end.
SessionEnd       + reason ("shutdown"), transcriptPath (+ subagentType in a child)
PreCompact       + source ("manual"), promptId, transcriptPath
PostCompact      + source ("manual"), promptId, transcriptPath
```

## (h) What I could not test, and why

- **`auto` compaction trigger:** a 2% threshold did not trigger compaction (T5). The `auto` value of `source` is unverified. Triggering it is baf2-5's settings work.
- **SessionStart within a continuing process after compaction:** T4b ended right after PostCompact. No SessionStart fired between PostCompact and the end, but no later turn in the same process was observed. The docs say compaction never fires SessionStart.
- **Native (shell) route:** no way to select it was found on this unified build. Every capture is from the daemon route.
- **Interactive TUI session:** headless only. Real-user-hook firing in an interactive Grok session is evidenced only by my own subagent session (sh-file-fixup on Write, standing-order-guard on Shell) and baf2-6-hooks' observations.
- **Events that never fired:** PostToolUseFailure, PermissionDenied, Notification, StopCancelled and StopFailure (registered; no failure, denial, idle or interrupt occurred).
- **Not exercised:** a `Glob` matcher; `CallDynamicTool` to an MCP tool (the docs say it appears as `server__tool`); a Task with an explicit non-default `subagent_type` (whether it then appears in `spawn_subagent` `tool_input` is unknown; the default launch did not carry it); nested (level 2) children.
- **Live `~/.claude/settings.json` hooks inside a probe session:** deliberately not fired. The live SessionEnd `session-archive.sh` copies the transcript to the dotprofile and commits and pushes (its header, lines 1-4), which is outside my access. I used a capture-only copy of the same matchers instead.
- **Platforms:** macOS only (Darwin arm64). Not Windows or Linux.

## Implications for baf2-6-hooks (evidence-based suggestions)

1. **GB-5 skills list for subagents:** SubagentStart cannot deliver it. A PreToolUse (or PostToolUse) hook that sees `subagentType` and fires once per `sessionId` (marker file) can, on the child's first tool call. That is the pattern `CANARY-PRE-HSO-CHILD-p1` proved. The rule fallback GB-5 asks for covers children that make no tool call.
2. **GB-3 `/handoff` around compaction:** PreCompact and PostCompact output is dropped. Proven pattern: PostCompact writes a marker keyed on `sessionId`; the next PostToolUse in that session emits `additionalContext` (for example "a compaction just ran; the handoff is at ... / run /handoff"). PreCompact gets `transcriptPath`, so it can snapshot the transcript before compaction. Key the marker per session; my probe's marker was global.
3. **delegation-duty-guard:** accept `spawn_subagent` in the `tool_name` gate; the prompt is in `tool_input.prompt`. For `host.agent`, match `Execute` and read the `host.agent(` prompt strings out of `tool_input.code`, the Grok equivalent of workflow-delegation-guard's `Workflow` lexing.
4. **glossary-skill-guard:** read `target_file` (Read) and `path` (Grep) besides `file_path`.
5. **SessionEnd hooks** (session-archive, harvest-session, tool-ops-session-audit, harness-db-sessionend) run once per child. Decide per hook whether to exit early on `subagentType`.
6. **Matchers to add for Grok Build:** `Execute` (host.agent). `Workflow` is dead in Grok Build. The old names keep working through the aliases (`Bash`, `Write|Edit`, `Read|Grep`, `Agent`), so a Claude-name matcher list stays portable. Scripts must read the Grok key names: `target_file`, and `path` for Grep.

## Files (all under `<S>` unless absolute)

- Probe environment: `setup.py`, `gbrun.sh` (isolated runner), `cap.py` (capture hook), `gh1/hooks/capture.json`, `home-gh1/.claude/settings.json`, `gbprobe/.grok/hooks/proj.json`, `gh1/trusted_folders.toml`; harness skills copied to `home-gh1/.claude/skills/{handoff,delegate,scratch}`.
- Prompts: `prompt-t1.txt` to `prompt-t7.txt`; outputs: `run-<tag>-out.log` and `run-<tag>-err.log`.
- Captures: `cap/capture.jsonl`, `cap/runs.log`, `cap/samples-t2.txt`, `cap/samples-t4b.txt`; stored sessions under `gh1/agent-host/`.
- Analysis: `analyze.py`, `samples.py`, `canary-scan.py`.
- `gh1/auth.json` (the copied credential) was removed after the last run.
