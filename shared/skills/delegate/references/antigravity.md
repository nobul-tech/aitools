# `/delegate` Reference: Antigravity Specifics and Environment Limits

**Intent**: **Purpose**: Hold the Antigravity-specific delegation mechanics,
tool equivalents, `read_file` continuation rules, `jq` transcript queries,
mandatory `send_message` hand-back, Option (b) / D-DEL15 reconciliation, and
verified environment limits moved out of `shared/skills/delegate/SKILL.md` for
progressive disclosure. **Scope**: Antigravity 2.0 delegation mechanics,
transcripts, messaging, read-depth, hooks self-enforcement, scratch, and commit
attribution rules. NOT core harness-neutral delegation doctrine (`../SKILL.md`).
NOT Claude Code (`claude-code.md`), Grok Build (`grok-build.md`), aitools repo
rules (`aitools-repo.md`), or the prompt skeleton (`prompt-skeleton.md`).
**Audience**: Agents delegating or running as delegates in Antigravity.

Load this file alongside `SKILL.md` whenever your active harness is
**Antigravity**. Full verified operational detail and known gaps: aitools
`reference/tool-ops-antigravity.md` and the `/tool-ops` skill.

## Antigravity equivalents

| Delegation element | Antigravity equivalent |
|---|---|
| Commander / delegate id | `Conversation ID` in `<user_information>` (`sid4` = last 4 hex digits). Handed directly to the subagent; `invoke_subagent` returns `conversationId` and `logAbsoluteUri` to the caller. Record both `conversationId` and `logAbsoluteUri` at launch. |
| Launch call | `invoke_subagent` (`self`, `research`, `browser`, `image-generator`, `firestore-rules-author`, or custom types via `define_subagent`), `run_workflow`, or `swarm` (only when the user explicitly invoked `/swarm` or a skill requires it). Put the mission name in `Role` and record the returned `conversationId` and `logAbsoluteUri`. |
| Own / delegate / parent transcripts | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (compact) and `transcript_full.jsonl` (read only specific lines when `truncated_fields` is present). Each subagent has its own `brain/<conversationId>/` folder — also returned verbatim as `logAbsoluteUri` on launch. |
| Parent reader (`jq`) | `read-session.py` / `read-session-full.py` do **not** parse Antigravity JSONL. Never load a transcript whole. Query with `jq` instead (see exact commands below): `select(.type=="USER_INPUT")` for a main session's commander prompts and `select(.type=="SYSTEM_MESSAGE")` for a subagent's delegation prompt (step 0). |
| **Hand-back & messaging (CRITICAL)** | **`send_message` to the parent's `Conversation ID` is MANDATORY** — final plain-text replies are NOT relayed to the caller (the caller only sees that the subagent went idle). State `send_message` to `<parent Conversation ID>` explicitly in the delegation prompt (`WRITE_BLOCKED`, `Mission brief`, `Deliverable`) AND in the mission brief's `return` node. Use `send_message` for the final AAR, follow-ups, and immediate blocker reports (D-DEL9). |
| Stopping delegates / tasks | `manage_subagents` (`kill` / `kill_all`) for direct subagents; `manage_task` (`kill`) for background commands or schedules. Killing a subagent deletes its `share`/`branch` workspace — land edits first. |
| Loading rules & skills (Elements 2 & 3) | Antigravity does not auto-load `~/.claude/*` or project `.claude/*`, and has no `Skill` tool for `~/.claude/skills/`. Read files via `read_file` (**capped at 800 lines or 46,080 bytes per call**): whenever `read_file` returns `Partial read`, call `read_file` again with `ByteOffset` — and `StartLine`/`EndLine` past 800 lines — until the entire file is read. |
| Read depth & D-DEL15 reconciliation | For routine delegates, pass **Option (b) read depth** (commander, 2026-12-10, RFI `1d6c-6`; aitools `shared/rules/delegation-read-list.md`): full reads of `/delegate`, `/scratch`, task skills, all user/project `CLAUDE.md` and rules (excluding `*.bak.*`; including `paths:` rules — no lazy trigger), and `~/.aitools/reference/tool-ops-antigravity.md` (or the repo copy), plus compact summary lists of remaining aitools skills, hooks, and Superpowers skills (`~/repos/superpowers/skills/*/SKILL.md`). **A parent-supplied Option (b) compact skills list satisfies D-DEL15** (`shared/rules/delegation.md`): do NOT re-run D-DEL15's manual directory scan unless the mission is a harness audit or needs skills from an unlisted directory. Pass the full Option (b) list, category instructions, subagent-first directive, and recursive pass-down verbatim to every sub-delegate. |
| File ops & hooks | `read_file` / `edit_file` / `write_file`; no `Grep`/`Glob` tool (use `grep`/`find` via `run_command` simple commands or scratch scripts and record the harness-forced deviation in your AAR). Claude Code hooks do not fire automatically: self-enforce active guards (`standing-order-guard`, `delegation-duty-guard`, `glossary-skill-guard`, `sh-file-fixup`). |
| Scratch & commits | Use `<repo-or-worktree>/.scratch/session-<id>/` (full `Conversation ID` or mission name verbatim — **no 10-character cap**; created by `session-start-init` via `shared/hooks/dispatch.py` once hooks are active, or manually otherwise; **NEVER** create or overwrite `.scratch/.current-session`, which is shared with live Claude Code sessions). Keep `brain/<id>/scratch/` for non-repo work only. Commits made from Antigravity carry **no attribution line** (`Co-Authored-By:` omitted; commander, 2026-12-10, RFI `1d6c-4`). |

## Transcript queries (`jq`)

Never load a transcript whole. Search chain-of-command transcripts newest-first
using `jq`:

```bash
# Main session commander prompts (inspect newest first via tail/tac or reverse scan)
jq -r 'select(.type=="USER_INPUT") | "\(.step_index) \(.created_at) \(.content)"' ~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl

# Subagent delegation prompt (step 0 SYSTEM_MESSAGE) and incoming messages
jq -r 'select(.type=="SYSTEM_MESSAGE") | "\(.step_index) \(.created_at)"' ~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl

# Tail recent activity of a stopped or unclear delegate (D-DEL14)
jq -r '"\(.step_index) \(.type) \(.created_at)"' ~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl
```

On launch, `invoke_subagent` returns `logAbsoluteUri` (a `file://` URI pointing
directly to the delegate's `transcript.jsonl`): record it alongside
`conversationId` so verification and D-DEL14 checks need no path lookup.

## Environment limits in Antigravity

Source of record: aitools `reference/tool-ops-antigravity.md` and `/tool-ops`.

- **Subagent types, tool limits, and nesting depth.** `self` subagents receive
  `invoke_subagent`, `run_workflow`, `swarm`, `send_message`, file tools,
  `run_command`, and MCP tools; recursive `invoke_subagent` (`TypeName: "self"`)
  chains are verified through **depth 10** on macOS (safety cap; `>10`
  untested). `research` subagents inherit `<user_rules>` and receive 9 tools
  (`read_file`, `search_web`, `run_command`, `send_message`, `schedule`,
  `call_mcp_tool`, `list_resources`, `read_resource`, `manage_task` — no
  file-write or delegation tools). `browser` subagents operate the built-in
  webview browser with no shell and sandboxed file access only
  (`browser_sandbox/uploads` and `browser_sandbox/references`). Fall back to
  small verified batches inline when working inside a tool-restricted type
  (`shared/rules/subagent-first.md`).
- **Workflow-spawned agents (`run_workflow`).** Callable from main and
  level-1 `self` subagents. `agent(type_name="self")` runs as a full main
  agent with **22 declared tools** (21 main-agent tools **plus `finish`**),
  inherits `<user_rules>`, and **can** call both `invoke_subagent` and nested
  `run_workflow` (unlike Claude Code `Workflow` `agent()`). Workflow `agent()`
  returns via `finish` (matching `schema`), whereas `invoke_subagent` children
  return via `send_message`. `call_tool` in the workflow script raises
  `NameError` unless `call_tool` tools are declared in `run_workflow`.
- **`read_file` 800-line / 46,080-byte cap.** Any file exceeding 800 lines or
  46,080 bytes returns `Partial read`. Continue with `ByteOffset` (within the
  same `StartLine`/`EndLine` range) and `StartLine`/`EndLine` (past line 800)
  until the full file is read. Core `shared/skills/delegate/SKILL.md` is kept
  strictly under 20,000 bytes so it always loads in a single `read_file` call.
- **No automatic Claude Code rule/skill/hook loading.** Subagents receive the
  Antigravity system prompt, `<user_rules>` (auto-loaded global/plugin rules),
  and built-in/plugin skills — never `~/.claude/*` or `<repo>/.claude/*`.
  Element 2 (explicit read list) and Option (b) read depth are mandatory at
  every level.
- **Workspace isolation.** `invoke_subagent` `Workspace` defaults to `inherit`
  (parent's workspace). For git PRs (D-DEL4), create an isolated git worktree
  off `origin/main` under `<repo>/.scratch/worktrees/<short-name>` rather than
  editing the main checkout.
- **Always async + reactive wakeup.** `invoke_subagent` runs asynchronously in
  the background; do not poll in a loop — stop calling tools (or do other
  independent work) and wait for the delegate's `send_message` notification.
- **No `SessionEnd` hook.** Antigravity has no `SessionEnd` lifecycle event;
  keep carry-forward outputs in tracked repo paths.
- **Shared chrome-devtools browser.** Pass `pageId` on every `call_mcp_tool`
  call when parallel delegates share `chrome-devtools-mcp`.
