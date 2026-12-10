# b2eb-2-ccprobe report: Claude Code SubagentStart, PreCompact, PostCompact and SessionStart(compact) hooks

**Intent**: **Purpose**: Give baf2-6-hooks documented and tested facts about
what Claude Code's SubagentStart and compaction-related hooks receive and what
their output can do, plus the tool payload fields the existing aitools hooks
rely on, so the new aitools hooks work in Claude Code as well as Grok Build
without changing Claude Code behaviour. **Scope**: Claude Code 2.1.339 on
macOS (Darwin arm64), headless `claude -p` runs in a throwaway git project
with log-only capture hooks in that project's `.claude/settings.json`; the
official hooks, sub-agents, headless, env-vars and tools-reference docs read
with the chrome-devtools MCP on 2026-12-10. NOT Grok Build (b2eb-1-gbprobe).
NOT any repo file change. **Audience**: baf2-6-hooks (designs the hooks), the
commander (reads the PR).

v1.0, 2026-12-10, written by b2eb-2-ccprobe (level 2, delegate of
baf2-6-hooks, session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2). Self-reviewed;
not independently verified.

## Answers at a glance

| Question | Answer | Evidence |
|---|---|---|
| SubagentStart input | common fields plus `agent_id`, `agent_type`; `transcript_path` is the MAIN session's; no `agent_transcript_path`, no `permission_mode` | docs (a.1) + captured payload (d.1) |
| Does SubagentStart `hookSpecificOutput.additionalContext` reach the subagent? | Yes, as a `<system-reminder>` system message placed right after the task message; several hooks are joined into one reminder | canary run 1 + subagent transcript (a.3) |
| Does SubagentStart `systemMessage` reach the subagent? | No (recorded as a `hook_system_message` attachment with no rendered form; neither model saw it) | run 1 (a.3) |
| Size cap | 10,000 characters per string per hook; over it, the subagent gets only a file path and a 2 KB preview | docs (a.2) + run 3 and run 8 (a.4) |
| SubagentStart matcher | `agent_type`: exact string (list) when the matcher has only letters, digits, `_`, `-`, spaces, commas and `\|`, else unanchored JS regex; `""`/`*` match all; Workflow `agent()` agents have `agent_type` `workflow-subagent` | docs (a.2) + runs 1, 3, 8 (a.5) |
| Does SubagentStart fire for Workflow `agent()`? | Yes (not stated in the docs) | run 8 (a.6) |
| Does Claude Code already give subagents a skills list? | Yes: a `skill_listing` attachment, for general-purpose and workflow subagents | transcripts (a.7) |
| PreCompact input | `trigger` (`manual`/`auto`), `custom_instructions` (text after `/compact`, else `null`), common fields | docs + runs 2 and 6 (b.1) |
| PreCompact output | exit-0 stdout becomes compaction-summary instructions (manual AND auto); `decision: "block"` (or exit 2) blocks; `systemMessage`/`continue` discarded | docs + runs 2, 6, 7 (b.2) |
| PostCompact | exists; input `trigger`, `compact_summary` (full summary text); no decision control; plain stdout reaches the model only after a MANUAL `/compact` (in the command record), never after auto | docs + runs 2, 3, 6 (b.3) |
| SessionStart after compaction | fires with `source: "compact"` (matcher `compact`), with `model`; its `additionalContext` reaches the model after both manual and auto compaction, placed after the summary | docs + runs 2, 3, 6 (b.4) |
| Can `/compact` run headless? | Yes: `claude -p "/compact <instructions>" --resume <session id>` | run 2 (b.5) |
| Agent tool name | `Agent` in hook payloads (2.1.339); renamed from `Task` in 2.1.63 | docs + runs 1, 3 (c) |
| Grep and Glob tools | absent by default on macOS, Linux and WSL; searches arrive as `Bash` (`grep`, `find`) | docs + run 1 (c) |

## (a) SubagentStart

### a.1 Docs: when it runs and what it receives

Source: https://code.claude.com/docs/en/hooks.md, section "SubagentStart",
read 2026-12-10 (chrome-devtools), verbatim:

> Runs when Claude spawns a subagent with the Agent tool, when Claude [resumes a subagent](https://code.claude.com/docs/en/sub-agents.md#resume-subagents), and each time an in-process [agent team](https://code.claude.com/docs/en/agent-teams.md) teammate handles a new message. Supports matchers to filter by agent type name. For built-in agents, this is the agent name like `general-purpose`, `Explore`, or `Plan`. For [custom subagents](https://code.claude.com/docs/en/sub-agents.md), this is the `name` field from the agent's frontmatter, not the filename.

> For subagents shipped by a [plugin](https://code.claude.com/docs/en/plugins/overview.md), the agent type is the plugin-scoped identifier such as `my-plugin:reviewer`, not the bare frontmatter name. The colon places a plugin-scoped name on the regular-expression path, so anchor the matcher with `^` and `$` for an exact match: `^my-plugin:reviewer$`.

> For the built-in [`web-fetch` subagent](https://code.claude.com/docs/en/tools-reference#web-fetch-subagent), Claude Code runs `SubagentStart` hooks from managed settings only. For a hook set anywhere else, match `WebFetch` in a `PreToolUse` hook instead.

> In addition to the [common input fields](#common-input-fields), SubagentStart hooks receive `agent_id` with the unique identifier for the subagent and `agent_type` with the agent name that the matcher filters on.

Docs sample input (same section): `session_id`, `transcript_path`, `cwd`,
`hook_event_name: "SubagentStart"`, `agent_id: "agent-abc123"`,
`agent_type: "Explore"`.

Transcript paths: SubagentStart carries no subagent transcript path. The
SubagentStop section (same page) says, verbatim:

> The `transcript_path` is the main session's transcript, while `agent_transcript_path` is the subagent's own transcript stored in a nested `subagents/` folder.

Tested (runs 1, 3, 8): the subagent transcript is
`<transcript_path without .jsonl>/subagents/agent-<agent_id>.jsonl` for an
Agent-tool subagent, and
`<transcript_path without .jsonl>/subagents/workflows/<workflow run id>/agent-<agent_id>.jsonl`
for a Workflow `agent()` (from the SubagentStop `agent_transcript_path`; the
`agent_id` in the payload has no `agent-` prefix, unlike the docs sample).
A SubagentStart hook can derive the Agent-tool path but not the workflow run
id.

### a.2 Docs: output, cap, matcher

hooks.md "SubagentStart", verbatim:

> SubagentStart hooks can't block subagent creation, but they can inject context into the subagent. In addition to the [JSON output fields](#json-output) available to all hooks, you can return:
>
> | `additionalContext` | String added to the subagent's context at the start of its conversation, before its first prompt. See [Add context for Claude](#add-context-for-claude) |

> When the hook runs again for the same subagent, Claude Code injects the returned context only when the subagent's context doesn't already hold the copy from an earlier run. After [auto-compaction](https://code.claude.com/docs/en/sub-agents.md#auto-compaction) discards that copy, Claude Code injects the next run's context again.

hooks.md "JSON output", verbatim (the cap):

> A hook's `additionalContext`, `systemMessage`, and `initialUserMessage` strings, and its plain stdout, are capped at 10,000 characters:
>
> * **Scope**: Claude Code measures each string on its own, even when several hooks run for the same event. For JSON output, each field is measured separately; plain stdout is measured whole.
> * **Over the limit**: except for [PreCompact stdout](#precompact-output), Claude Code saves the output to a file in the session directory. It replaces the output with the file path and a preview of up to the first 2,000 characters. The 10,000-character cap has no setting or environment variable to raise it.
> * **Reading the file**: Claude Code doesn't ask Claude to read the file, so keep anything Claude must always see within the cap.

hooks.md "Add context for Claude", verbatim:

> The `additionalContext` field passes a string from your hook into Claude's context window. Claude Code wraps the string in a [system reminder](https://code.claude.com/docs/en/glossary.md#system-reminder) and inserts it into the conversation at the point where the hook fired.

> * [SessionStart](#sessionstart) and [SubagentStart](#subagentstart): at the start of the conversation, before the first prompt

> When several hooks return `additionalContext` for the same event, Claude receives all of the values.

> Write the text as factual statements rather than imperative system instructions. Phrasing such as "The deployment target is production" or "This repo uses `bun test`" reads as project information. Text framed as out-of-band system commands can trigger Claude's prompt-injection defenses, which causes Claude to surface the text to you instead of treating it as context.

hooks.md "Matcher patterns", verbatim:

> | `"*"`, `""`, or omitted | Match all | fires on every occurrence of the event |
> | Only letters, digits, `_`, `-`, spaces, `,`, and `\|` | Exact string, or list of exact strings separated by `\|` or `,` with optional surrounding whitespace | ... `code-reviewer` matches only that agent type |
> | Contains any other character | JavaScript regular expression, unanchored | ... |

> | `SubagentStart` | agent type | `general-purpose`, `Explore`, `Plan`, custom agent names, or plugin-scoped names like `^my-plugin:reviewer$` |

hooks.md "SubagentStop" (applies to the agent-type matcher), verbatim:

> A `matcher` that names agent types doesn't match an empty `agent_type`. A hook whose matcher is omitted, `""`, or `"*"`, or is a regular expression that matches an empty string, runs for events with an empty `agent_type` too.

sub-agents.md "What loads at startup" (https://code.claude.com/docs/en/sub-agents.md,
read 2026-12-10), verbatim: a non-fork subagent's initial context contains the
system prompt, the task message, CLAUDE.md files ("The built-in Explore, Plan,
and `web-fetch` agents skip this"), git status, and

> * **Preloaded skills**: full content of any skill named in the agent's [`skills` field](#preload-skills-into-subagents). Built-in agents don't preload skills.

The docs page does not mention the `skill_listing` attachment seen in a.7.

### a.3 Test: does the output reach the subagent (run 1)

Setup: five SubagentStart entries in the probe project's settings (matchers
`""`, `general-purpose`, `general`, `^general`, `Plan`), each returning a
distinct canary in `hookSpecificOutput.additionalContext`; the `""` entry
also returned `systemMessage: "CANARY-SUBSTART-SYSMSG-P5L1"`. The main agent
spawned one `general-purpose` subagent (Agent tool, foreground) told to list
every `CANARY-` string in its context without tools.

Result (subagent's answer, verbatim excerpt):

> I found three strings that begin with `CANARY-`:
> 1. `CANARY-SUBSTART-EXACT-GP-M3Q7` ... in a system-level message labeled "SubagentStart hook additional context" ...
> 2. `CANARY-SUBSTART-REGEX-GEN-B5S9` ...
> 3. `CANARY-SUBSTART-ALL-ADDCTX-K8J2` ...

The subagent transcript
(`.../fe0fc611-.../subagents/agent-a28a33835123ee24b.jsonl`) shows the order:
line 1 the task message (`type: user`), then three `hook_success`
attachments, then line 5 a `hook_system_message` attachment (content
`CANARY-SUBSTART-SYSMSG-P5L1`, `hookName: "SubagentStart:general-purpose"`,
no `rendered` field), then line 6 the `hook_additional_context` attachment,
verbatim:

```json
"attachment":{"type":"hook_additional_context","content":["Matcher probe: CANARY-SUBSTART-EXACT-GP-M3Q7.","Matcher probe: CANARY-SUBSTART-REGEX-GEN-B5S9.","The probe marker for this subagent is CANARY-SUBSTART-ALL-ADDCTX-K8J2."],"hookName":"SubagentStart","toolUseID":"d22aa9a2-...","hookEvent":"SubagentStart","hookKinds":["ProjectHookText"]},
"rendered":[{"content":"<system-reminder>\nSubagentStart hook additional context: Matcher probe: CANARY-SUBSTART-EXACT-GP-M3Q7.\nMatcher probe: CANARY-SUBSTART-REGEX-GEN-B5S9.\nThe probe marker for this subagent is CANARY-SUBSTART-ALL-ADDCTX-K8J2.\n</system-reminder>"}],"renderedRole":"system"
```

So in 2.1.339:
- `additionalContext` reaches the subagent (A1 verified).
- It sits AFTER the task message in the transcript; the docs say "before its first prompt", which reads as before the first model request, not before the task message. No CANARY string appeared before the task message.
- All matching hooks' strings are joined into one reminder, each on its own line, prefixed once with `SubagentStart hook additional context: `.
- `systemMessage` is not rendered to the subagent, and the main agent did not see it either.
- The main session's own SessionStart canary did not reach the subagent, and the subagent's canaries did not reach the main agent.

### a.4 Test: the 10,000-character cap (runs 3 and 8)

A `"*"` SubagentStart entry returned `additionalContext` of 12,022 bytes of
JSON (`CANARY-BIG-HEAD-T1U2`, 1,700 x `filler `, `CANARY-BIG-TAIL-V3W4`).
Both subagents (general-purpose in run 3, workflow-subagent in run 8) saw the
head canary and not the tail. Run 3 subagent, quoting its context verbatim:

> "Output too large (11.7KB). Full output saved to: /Users/new-jose/.claude/projects/-Users-new-jose-repos-aitools--scratch-worktrees-baf2-6-hooks--scratch-session-b2eb-2-ccp-ccprobe/fe0fc611-9a37-4fa2-bfeb-92c9757e6fdb/tool-results/hook-d93b072f-cbc0-4c2d-9df9-ef972e22c3e2-SubagentStart-3c2ad78e6429781c86feeb254211d7cf-additionalContext.txt"
> "Preview (first 2KB):"

The preview sits in a `<persisted-output>` block that ends mid-word with a
line `...`. The cap matches the docs. Not tested: the exact boundary, and
several hooks each under the cap (the docs say each string is measured on
its own).

### a.5 Test: matcher semantics

| Matcher | general-purpose (runs 1, 3) | workflow-subagent (run 8) | Why (docs) |
|---|---|---|---|
| `""` | fired | fired | match all |
| `"*"` | fired (run 3) | fired | match all |
| `general-purpose` | fired | did not fire | exact string |
| `general` | did not fire | did not fire | exact string, not a prefix |
| `^general` | fired | did not fire | unanchored regex; `^` anchors the start |
| `Plan` | did not fire | did not fire | no Plan agent was spawned (not a negative test) |

Transcript `hookName` values: `SubagentStart:general-purpose` (per-hook
success records) and `SubagentStart` (the combined context).

### a.6 Test: Workflow `agent()` (run 8)

The main agent ran a one-`agent()` workflow (script in d.6). SubagentStart
fired once with `agent_type: "workflow-subagent"` and the agent saw
`CANARY-SUBSTART-ALL-ADDCTX-K8J2` and the big-output preview: SubagentStart
covers workflow agents too. The docs do not list this case. A matcher of
`general-purpose` does not cover them; use `""` or `"*"` (or
`workflow-subagent` explicitly). The main agent reported that the Workflow
tool has no foreground option ("it always launches in the background").

### a.7 Claude Code already gives subagents a skills list

Both subagent transcripts have a `skill_listing` attachment (Agent-tool
subagent line 10, 61,246 bytes; workflow subagent line 9), beginning
verbatim:

> "attachment":{"type":"skill_listing","content":"- a11y-debugging: Uses Chrome DevTools MCP for accessibility (a11y) debugging ... \n- aitool-continue: ... \n- aitool-eval: ... \n- aitool-ops: ... \n- chrome-devtools: ... \n- delegate: Load before EVERY delegation: ...

The main session gets one too (line 18). Claude Code re-attaches
`skill_listing` right after every compaction (main transcript lines 121, 272,
324), and `instructions` (the CLAUDE.md files and rules) right after each auto
compaction (lines 266, 335); after the manual `/compact`, `instructions`
came back with the next resumed request (line 152).
So in Claude Code a SubagentStart skills-list hook repeats a list Claude Code
already supplies; Grok Build gives subagents none (plan F-3). The list Claude
Code injected here still includes `aitool-eval` and `aitool-ops`, which the
brief calls retired.

## (b) PreCompact, PostCompact, SessionStart(compact)

### b.1 PreCompact input

hooks.md "PreCompact", read 2026-12-10, verbatim:

> Runs before Claude Code is about to run a compact operation.

> | `manual` | `/compact` |
> | `auto` | Auto-compact when the conversation reaches the [auto-compact window](https://code.claude.com/docs/en/model-config.md#set-the-auto-compact-window), and [idle compaction](https://code.claude.com/docs/en/settings-reference.md#idlecompaction) |

> In addition to the [common input fields](#common-input-fields), PreCompact hooks receive `trigger` and `custom_instructions`. For `manual`, `custom_instructions` contains what the user passes into `/compact` and is `null` when they pass nothing. For `auto`, `custom_instructions` is `null`.

Tested: run 2 (manual) payload had `"trigger":"manual","custom_instructions":"Preserve the token CANARY-CUSTOM-ARG-J1K2 word for word."`;
run 6 (auto) had `"trigger":"auto","custom_instructions":null`. Both had
`session_id`, `transcript_path`, `cwd`, `prompt_id`, `hook_event_name`; no
`permission_mode` (d.3, d.4).

### b.2 PreCompact output

hooks.md "PreCompact", verbatim:

> Exit with code 2 to block compaction. For a manual `/compact`, the stderr message is shown to the user. You can also block by returning JSON with `"decision": "block"`.

> Blocking automatic compaction has different effects depending on when it fires. If compaction was triggered proactively before the context limit, Claude Code skips it and the conversation continues uncompacted. If compaction was triggered to recover from a context-limit error already returned by the API, the underlying error surfaces and the current request fails.

> Claude Code discards a PreCompact hook's `systemMessage` and `continue` fields.

> When a PreCompact hook exits 0 and doesn't block, Claude Code uses its stdout as instructions for the compaction summary. Keep that stdout under 10,000 characters per hook. Claude Code cuts longer output at the cap and appends a marker.

hooks.md "Exit code 0", verbatim:

> * **`PreCompact`**: your stdout becomes [instructions for the compaction summary](#precompact-output)

Tested:
- Instructions, manual (run 2): plain stdout `Keep this exact marker word for word in the summary: CANARY-PRECOMPACT-INSTR-Z7W4.` The `compact_summary` kept the marker, verbatim from section 6: `The compaction request. Its additional instructions: "Preserve the token CANARY-CUSTOM-ARG-J1K2 word for word." and "Keep this exact marker word for word in the summary: CANARY-PRECOMPACT-INSTR-Z7W4."` The hook stdout and the `/compact` argument are combined.
- Instructions, auto (run 6): stdout with marker `CANARY-PRECOMPACT-INSTR-Z7W4-R6`. The summary kept it; the main agent reported it "inside the compaction summary only".
- Block, manual (run 7): stdout `{"decision":"block","reason":"CANARY-PRECOMPACT-BLOCK-REASON-Q8E1"}`. The stream reported, verbatim: `"compact_result":"failed","compact_error":"skipped: Compaction blocked by PreCompact hook: [bash .../capture.sh PreCompact]: CANARY-PRECOMPACT-BLOCK-REASON-Q8E1"`. The `/compact` record carries it as `<local-command-stderr>`, `local_command_outcome: {"kind":"failed"}`, no model call (cost 0). Blocking by exit 2 and blocking an auto compaction were not tested.

### b.3 PostCompact

hooks.md "PostCompact", verbatim:

> Runs after Claude Code completes a compact operation. Use this event to react to the new compacted state, for example to log the generated summary or update external state. Claude Code discards a PostCompact hook's `systemMessage` and `continue` fields.

> In addition to the [common input fields](#common-input-fields), PostCompact hooks receive `trigger` and `compact_summary`. The `compact_summary` field contains the conversation summary generated by the compact operation.

> PostCompact hooks have no decision control.

The docs list PostCompact plain stdout neither among the events whose stdout
"reaches Claude or the compaction summary" ("Exit code 0" names
`UserPromptSubmit`, `UserPromptExpansion`, `SessionStart`, `PostModelSwitch`
and `PreCompact`) nor under "Add context for Claude".

Tested:
- Input: `trigger` and `compact_summary` (the full `<analysis>...</analysis><summary>...</summary>` text) for manual (run 2) and auto (run 6), d.5.
- Manual: the `/compact` command record (main transcript line 117, a `type: user` message) holds both hooks' stdout, verbatim: `<local-command-stdout>Compacted PreCompact [bash .../capture.sh PreCompact] completed successfully: Keep this exact marker word for word in the summary: CANARY-PRECOMPACT-INSTR-Z7W4.\nPostCompact [bash .../capture.sh PostCompact] completed successfully: The probe marker after compaction is CANARY-POSTCOMPACT-STDOUT-R2D8.</local-command-stdout>`. The model saw it on the next request (run 3: "in the same `<local-command-stdout>`, in the PostCompact hook output").
- Auto: `CANARY-POSTCOMPACT-AUTO-STDOUT-R2D8-R6` appears nowhere in the transcript, and the model did not see it (run 6). After an auto compaction the PostCompact stdout reaches neither the model nor the transcript.
- `hookSpecificOutput` JSON from PostCompact was not tested.

### b.4 SessionStart with source `compact`

hooks.md "SessionStart", verbatim:

> | `compact` | Auto or manual compaction |

> | `source` | How the session started: `"startup"` for new sessions, `"resume"` for resumed sessions, `"clear"` after `/clear`, `"compact"` after compaction, or `"fork"` for a new session forked from an existing one |

> | `additionalContext` | String added to Claude's context at the start of the conversation, before the first prompt. See [Add context for Claude](#add-context-for-claude) for how the text is delivered and what to put in it |

> A hook that only adds context can print it without building JSON, because Claude Code adds a SessionStart hook's [plain-text stdout](#exit-code-0) to Claude's context.

Tested:
- Fires: after the manual compaction (run 2) and after each of the two auto compactions (run 6); the stream names the hooks `SessionStart:compact`. Payload: `"source":"compact","model":"claude-opus-5-5"` plus common fields (d.2). The order was PreCompact, then SubagentStop (the compaction agent, b.6), then SessionStart(compact), then PostCompact.
- Reaches the model (A2 verified): the `hook_additional_context` attachment is written right after the compaction, after the boundary and the summary (manual: main transcript lines 112 boundary, 114 summary, 131 context; auto: 264, 269, 282). It renders verbatim as `<system-reminder>\nSessionStart hook additional context: The probe marker for this session start is CANARY-SS-COMPACT-ADDCTX-H6T3.\n</system-reminder>`, `renderedRole: system`. The model listed `CANARY-SS-COMPACT-ADDCTX-H6T3` (run 3, after manual) and `CANARY-SS-COMPACT-ADDCTX-H6T3-R6` (run 6, after auto: "a fresh system message after the summary").
- In a headless run, a manual `/compact` makes no model call, so its SessionStart(compact) context arrives with the next prompt (run 3). A resumed `-p` run also fires SessionStart(resume) first, and the model sees both contexts.
- The live aitools SessionStart hooks (matcher `""`: scratch-init, session-catchup, dashboard-serve, harness-db-sessionstart) also fire on every compaction: four `SessionStart:compact` `hook_success` records besides mine (lines 126-130, 277-281, 329-333).

### b.5 Headless `/compact`

The headless docs (https://code.claude.com/docs/en/headless.md, read
2026-12-10) do not say whether `/compact` works under `-p`. They say,
verbatim:

> * User-invoked [skills](https://code.claude.com/docs/en/skills.md) and custom commands work. To run one, start the prompt with `/skill-name`.
> * Built-in commands that only run in the terminal interface, such as `/login`, aren't available.

Tested, worked: `claude -p "/compact Preserve the token CANARY-CUSTOM-ARG-J1K2 word for word." --resume <session id> --output-format stream-json --verbose --include-hook-events`.
The result line had `"local_command":"compact"` and the stream a
`compact_boundary` with `"trigger":"manual","pre_tokens":138362,"post_tokens":20374`.

Forcing auto-compaction needed three things (runs 4 and 5 failed, run 6 worked):
1. The live `~/.claude/settings.json` has `"autoCompactEnabled": false` (line 217), so nothing auto-compacts on this machine unless overridden. I set `"autoCompactEnabled": true` in the throwaway project's settings only.
2. `CLAUDE_CODE_AUTO_COMPACT_WINDOW=100000 CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=10` in the process environment. Docs (https://code.claude.com/docs/en/env-vars.md, read 2026-12-10), verbatim: `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` "Set the percentage (1-100) of the auto-compact window at which auto-compaction triggers"; `CLAUDE_CODE_AUTO_COMPACT_WINDOW` "Set the auto-compact window ... to a token count of `100000` or more"; `DISABLE_AUTO_COMPACT` "Overrides the [`autoCompactEnabled`] setting".
3. A prompt with tool calls. Run 6 compacted before its first request and again mid-turn.

### b.6 SubagentStop fires for the compaction itself

Run 2 and run 6: each compaction fired SubagentStop with `"agent_type":""`,
an `agent_transcript_path` under `subagents/`, and `last_assistant_message`
equal to the summary; no SubagentStart fired for it. The docs name prompt
suggestions and `/btw` as internal agents that fire SubagentStop, not
compaction. Any SubagentStop hook with matcher `""`, `"*"` or an
empty-matching regex runs on every compaction (docs: "A `matcher` that names
agent types doesn't match an empty `agent_type`").

## (c) Payload fields the aitools hooks rely on

Docs: hooks.md "PreToolUse input" and "Common input fields", read 2026-12-10.
Observed: 2.1.339 payloads from runs 1, 6 and 8 (d.7).

Common fields, verbatim from the docs table: `session_id` "Current session
identifier"; `transcript_path` "Path to conversation JSON"; `cwd` "Current
working directory when the hook is invoked"; `permission_mode` "Not all
events receive this field"; `hook_event_name` "Name of the event that fired";
also `prompt_id`, `scratchpad_dir`, `effort`, and `agent_id`/`agent_type`
inside a subagent. Observed on PreToolUse: `session_id`, `transcript_path`,
`cwd`, `prompt_id`, `permission_mode`, `effort`, `hook_event_name`,
`tool_name`, `tool_input`, `tool_use_id`. `scratchpad_dir` was absent in
every payload captured.

| Tool | `tool_name` (observed) | `tool_input` fields (docs) | Observed `tool_input` | aitools hook that reads it |
|---|---|---|---|---|
| Agent | `Agent` | `prompt`, `description`, `subagent_type`, `model` (optional) | `description`, `prompt`, `subagent_type`, `run_in_background` (not in the docs table) | delegation-duty-guard.sh (`"tool_name": "(Agent\|Task)"`, `tool_input.prompt`); block-explore-agent.sh, block-claude-code-guide.sh (`subagent_type`); manifest matcher `Agent` |
| Bash | `Bash` | `command`, `description`, `timeout`, `run_in_background` | `command`, `description` | standing-order-guard.sh (`command`); manifest matcher `Bash` |
| Write | `Write` | `file_path` (absolute), `content` | `file_path` (absolute), `content` | sh-file-fixup.sh (`file_path`, payload `cwd`); matcher `Write\|Edit` |
| Edit | `Edit` | `file_path`, `old_string`, `new_string`, `replace_all` | all four | sh-file-fixup.sh (`file_path`) |
| Read | `Read` | `file_path`, `offset`, `limit` | `file_path` | glossary-skill-guard.sh (`file_path`); matcher `Read\|Grep` |
| Grep | not offered (absent by default on macOS, Linux, WSL) | `pattern`, `path`, `glob`, `output_mode`, `-i`, `multiline` | none: the model used `Bash` `grep -rIn beta .` | glossary-skill-guard.sh: its `Grep` half never fires on macOS/Linux; where Grep exists (Windows), the hook reads only `file_path` (its line 34), and Grep's input has `path`, not `file_path` (inference from the docs schema, not tested) |
| Workflow | `Workflow` | listed among tools; fields not tabled | `script` | workflow-delegation-guard.sh (`tool_input.script`, else `scriptPath`, payload `cwd`) |

Docs quotes for the table:
- Agent rename (sub-agents.md, verbatim): "In version 2.1.63, the Task tool was renamed to Agent. Existing `Task(...)` references in settings and agent definitions still work as aliases."
- File paths (hooks.md, verbatim): "For the file tools `Write`, `Edit`, and `Read`, `tool_input.file_path` is always absolute" and "On Windows, the path arrives with backslash separators, even when your hook runs under Git Bash".
- Grep and Glob (https://code.claude.com/docs/en/tools-reference.md, read 2026-12-10, verbatim): "On macOS, Linux, and WSL, Claude Code leaves Glob and [Grep](#grep-tool-behavior) out of the default tool set, and Claude searches with `find` and `grep` through the Bash tool instead. In Claude's shell those two commands run embedded versions of `bfs` and `ugrep`, and the searches reach your hooks and permission rules as `Bash` calls." They come back when named in `--tools` or `--allowedTools`, or for a subagent that lists them and leaves out `Bash`.
- Shell tools (hooks.md, verbatim): "Match `Bash|PowerShell` in hooks that inspect shell commands, so they cover both tools" and "On Windows without Git Bash, the tool is enabled automatically and Claude Code doesn't register the Bash tool at all."
- Output channels (hooks.md, verbatim): "Claude never sees stderr from a hook that exits 0." PreToolUse `permissionDecisionReason`: "For `"deny"`, shown to Claude." PreToolUse `additionalContext`: "String added to Claude's context alongside the tool result."
- PostToolUse (hooks.md, verbatim): "The input includes both `tool_input`, the arguments sent to the tool, and `tool_response`, the result it returned." Observed Edit `tool_response`: `filePath`, `oldString`, `newString`, `originalFile`, `structuredPatch`, `userModified`, `replaceAll`.

Observed oddity: the stream-json `init` event of run 2 lists the tool as
`"Task"`, while every PreToolUse payload says `"tool_name":"Agent"`. Hooks
see `Agent`. Whether a hook matcher `Task` matches the Agent tool was not
tested.

## (d) Sample payloads (redacted)

Redaction: `~` = `/Users/new-jose`; `<proj>` =
`~/.claude/projects/-Users-new-jose-repos-aitools--scratch-worktrees-baf2-6-hooks--scratch-session-b2eb-2-ccp-ccprobe`;
`<probe>` = `~/repos/aitools/.scratch/worktrees/baf2-6-hooks/.scratch/session-b2eb-2-ccp/ccprobe`;
long text cut as `<...>`. Raw files: `<scratch>/logs/*.json`, where
`<scratch>` = `~/repos/aitools/.scratch/worktrees/baf2-6-hooks/.scratch/session-b2eb-2-ccp`.

d.1 SubagentStart (run 1):
```json
{"session_id":"fe0fc611-9a37-4fa2-bfeb-92c9757e6fdb","transcript_path":"<proj>/fe0fc611-9a37-4fa2-bfeb-92c9757e6fdb.jsonl","cwd":"<probe>","prompt_id":"b5d8ce70-ef9b-450c-bb6c-9a04fee28675","agent_id":"a28a33835123ee24b","agent_type":"general-purpose","hook_event_name":"SubagentStart"}
```
Workflow `agent()` (run 8): same keys, `"agent_id":"a1c02710128c520f7","agent_type":"workflow-subagent"`.

d.2 SessionStart (startup run 1; resume run 2; compact run 2):
```json
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","hook_event_name":"SessionStart","source":"startup"}
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","hook_event_name":"SessionStart","source":"resume","seconds_since_last_response":85,"context_tokens":137547,"prompt_cache_likely_expired":false,"estimated_cache_write_usd":1.1004}
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","prompt_id":"a7de4111-89a9-49d5-9d64-af5f1e158a5b","hook_event_name":"SessionStart","source":"compact","model":"claude-opus-5-5"}
```

d.3 PreCompact manual (run 2):
```json
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","prompt_id":"a7de4111-...","hook_event_name":"PreCompact","trigger":"manual","custom_instructions":"Preserve the token CANARY-CUSTOM-ARG-J1K2 word for word."}
```

d.4 PreCompact auto (run 6):
```json
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","prompt_id":"2ea71f7d-ab90-4f18-9188-4d6ed7d31669","hook_event_name":"PreCompact","trigger":"auto","custom_instructions":null}
```

d.5 PostCompact (run 2 manual; run 6 auto had `"trigger":"auto"`):
```json
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","prompt_id":"a7de4111-...","hook_event_name":"PostCompact","trigger":"manual","compact_summary":"<analysis>\nThe user opened a throwaway repository to test hooks <...></analysis>\n\n<summary>\n1. Primary Request and Intent: <...>\n9. Optional Next Step: <...>\n</summary>"}
```

d.6 SubagentStop for the compaction agent (run 2) and for a Workflow agent (run 8):
```json
{"session_id":"fe0fc611-...","transcript_path":"<proj>/fe0fc611-....jsonl","cwd":"<probe>","prompt_id":"a7de4111-...","permission_mode":"bypassPermissions","agent_id":"a7119094e21ac2136","agent_type":"","effort":{"level":"high"},"hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"<proj>/fe0fc611-.../subagents/agent-a7119094e21ac2136.jsonl","last_assistant_message":"<analysis> <...the compaction summary...> </summary>","background_tasks":[],"session_crons":[]}
{"session_id":"93ad3852-...","transcript_path":"<proj>/93ad3852-....jsonl","cwd":"<probe>","prompt_id":"be191ce5-...","permission_mode":"bypassPermissions","agent_id":"a1c02710128c520f7","agent_type":"workflow-subagent","effort":{"level":"high"},"hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"<proj>/93ad3852-.../subagents/workflows/wf_cc11f476-802/agent-a1c02710128c520f7.jsonl","last_assistant_message":"<...>","background_tasks":[{"id":"wv7vc08hu","type":"workflow","status":"running","description":"Hook test: one agent lists CANARY- strings in its context","name":"canary-hook-test"}],"session_crons":[]}
```
Workflow script of run 8 (as the model ran it):
```js
export const meta = { name: 'canary-hook-test', description: 'Hook test: one agent lists CANARY- strings in its context', phases: [{ title: 'Probe' }], }
phase('Probe')
const answer = await agent("This is a hook test. Without using any tools, list verbatim every string in your context that begins with CANARY-, and say where each appears. Then stop.", { label: 'canary-probe', phase: 'Probe' })
return answer
```

d.7 PreToolUse (run 1; Workflow from run 8). Each line also had `session_id`, `transcript_path`, `cwd`, `prompt_id`, `permission_mode` (`bypassPermissions`), `effort`:
```json
{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"canary probe","prompt":"This is a hook test. <...>","subagent_type":"general-purpose","run_in_background":false},"tool_use_id":"toolu_01BPgGgS6eSXPJByRrfxr7rG"}
{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"echo probe-bash","description":"Print probe string"},"tool_use_id":"toolu_01V7BdoL2ggmXt4xqc9f6cpT"}
{"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"<probe>/probe.txt","content":"alpha"},"tool_use_id":"toolu_01Xdi8VKfAfdr7wevvRGr99W"}
{"hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"<probe>/probe.txt","old_string":"alpha","new_string":"beta","replace_all":false},"tool_use_id":"toolu_01Np3Zow12Ncj69cUm5XUxwF"}
{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"<probe>/probe.txt"},"tool_use_id":"toolu_01NaVXDZoX4Aq3uqC3dCwiBx"}
{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"grep -rIn beta .","description":"Search current directory for beta"},"tool_use_id":"toolu_01A4u8NJWHVA8CdMf2tEDVbR"}
{"hook_event_name":"PreToolUse","tool_name":"Workflow","tool_input":{"script":"export const meta = { <...> }\nphase('Probe')\nconst answer = await agent(<...>)\nreturn answer"},"tool_use_id":"toolu_01XV8hyF59TgREzqoJRx9eye"}
```
The file paths arrived absolute (`file_path` was `<probe>/probe.txt`, fully
expanded in the raw payload).

## (e) Not tested, and why

- Grok Build: out of scope (b2eb-1-gbprobe).
- Windows, Linux, Claude Code web: only macOS was available. The docs say Windows file paths arrive with backslashes and that Glob/Grep are in the default tool set on Windows.
- Interactive (TTY) sessions and idle compaction: the brief says not to start an interactive session; every run was headless `-p`. Where the SessionStart(compact) context sits in an interactive session, and whether an interactive `/compact` writes the same command record, are inferred to match, not tested.
- PreCompact blocking by exit 2, and blocking an auto compaction: only `decision: "block"` on a manual `/compact` was tested.
- PostCompact `hookSpecificOutput` JSON output: only plain stdout was tested.
- SubagentStart on a resumed subagent (SendMessage), for agent-team teammates, for nested (level 2) subagents, for Explore (the live `block-explore-agent.sh` denies it), Plan and custom agents.
- Re-injection of SubagentStart context after a subagent's own auto-compaction (docs only).
- The exact 10,000-character boundary, and several SubagentStart hooks each under the cap with a combined total over it.
- Whether a hook matcher `Task` matches the Agent tool.
- Skills fan-out content: whether Claude Code's `skill_listing` includes project skills from `.claude/skills/` was not checked (the probe project has none).

## Design notes for baf2-6-hooks (my reading, for your decision)

1. Skills-list hook (GB-5) in Claude Code: Claude Code already injects a `skill_listing` into general-purpose and workflow subagents and re-injects it after compaction (a.7), so a SubagentStart skills-list hook adds a second list there. Options: (a) register it for both harnesses and accept the duplicate; (b) have the hook stay silent under Claude Code (it would need a harness signal I did not establish; b2eb-1-gbprobe may know Grok Build's); (c) keep the rule's fallback ("if nothing was injected, gather the list from the harness and repo skills directories") as the only path in Claude Code. If it injects, use matcher `""` (covers `workflow-subagent`, a.6) and keep each `additionalContext` string under 10,000 characters, or split it across several hook entries (each string is measured on its own, docs a.2; not tested). Write it as factual statements (docs a.2).
2. `/handoff` and compaction (GB-3), Claude Code:
   - PreCompact stdout is the one place to steer the summary for both manual and auto compaction (b.2). For example: keep the last assistant reply (the handoff) word for word, and keep every open RFI.
   - SessionStart matcher `compact` is the reliable post-compaction channel to the model for both triggers (b.4). For example: "A compaction just ran; the full transcript is at <transcript_path>; the handoff is the last reply kept after the summary".
   - PostCompact output does not reach the model after an auto compaction (b.3). Use it only for side effects, such as saving `compact_summary` to a file.
   - Blocking a compaction can fail the current request when it is a context-limit recovery (docs b.2), so blocking auto compaction until a handoff exists is risky.
3. A SubagentStop hook with an empty or match-all matcher also runs on every compaction (b.6).
4. The existing aitools SessionStart hooks (matcher `""`) already re-run on every compaction (b.4). That is current Claude Code behaviour; keep it in mind if a new SessionStart(compact) hook is added beside them.
5. `glossary-skill-guard.sh` (matcher `Read|Grep`) catches only Read on macOS and Linux, because the Grep tool is absent there and searches arrive as Bash (c).

## Method

All runs from `<probe>` (its own `git init`), output to `<scratch>`, with
capture hooks only in `<probe>/.claude/settings.json`. The live user hooks
from `~/.claude/settings.json` also ran (A3). Capture hook:
`<scratch>/capture.sh <label>`, which writes the raw stdin to
`<scratch>/logs/<utc>-<pid>-<label>.json` and returns a canary per label.
Transcript readers: `<scratch>/map-transcript.pl`, `<scratch>/inspect-line.pl`.

| Run | Command (script) | Purpose | Result |
|---|---|---|---|
| 1 | `run1.sh`: `claude -p --output-format stream-json --verbose --include-hook-events --dangerously-skip-permissions < prompt1.txt` | SubagentStart canary and matchers; tool payloads | exit 0; session fe0fc611; $1.85 |
| 2 | `run2.sh`: `claude -p "/compact Preserve the token CANARY-CUSTOM-ARG-J1K2 word for word." --resume fe0fc611-...` | manual compaction hooks | exit 0; compacted 138,362 to 20,374 tokens |
| 3 | `run3.sh`: resume with `prompt3.txt` | post-compaction canaries; SubagentStart cap | exit 0 |
| 4 | `run4.sh`: resume, env window 100000 / pct 10 | force auto-compact | exit 0; no compaction (no tool call; autoCompactEnabled false) |
| 5 | `run5.sh`: as run 4 with two Bash calls | force auto-compact mid-turn | exit 0; no compaction (autoCompactEnabled false) |
| 6 | `run6.sh`: as run 5, project `autoCompactEnabled: true` | auto compaction hooks | exit 0; two auto compactions; session total $6.08 |
| 7 | `run7.sh`: `PROBE_RUN=BLOCK claude -p "/compact" --resume ...` | PreCompact block | exit 0; compaction skipped |
| 8 | `run8.sh`: fresh session with `prompt8.txt` | SubagentStart for Workflow `agent()` | exit 0; session 93ad3852; $2.04 |

Model: claude-opus-5-5 (default). Total cost about $8.12.

## Side effects of the live user hooks (A3)

- The live SessionEnd hook archived the probe transcripts into the dotprofile, uncommitted: `~/repos/aitools-nobul-jose/sessions/ccprobe/2026-12-10_fe0fc611.jsonl`, `..._fe0fc611_agent-a28a33835123ee24b.jsonl`, `..._fe0fc611_agent-aecbaf09573decbc7.jsonl`, `2026-12-10_93ad3852.jsonl`. I left them in place (outside my access).
- The live SessionStart hooks created `<probe>/.aitools/` (harness DB) and `<probe>/.scratch/session-*` inside the throwaway project.
- The live SessionStart hooks printed, in runs 1 and 2 (the runs I checked), verbatim: "Harvest: dotprofile git index is locked: /Users/new-jose/repos/aitools-nobul-jose/.git/index.lock is 16.1h old; session archives cannot be committed until it is removed (check that no git process is running first)".
