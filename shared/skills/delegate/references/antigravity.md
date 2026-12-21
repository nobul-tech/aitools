# `/delegate` Reference: Antigravity Specifics and Environment Limits

**Intent**: **Purpose**: Hold the Antigravity-specific delegation mechanics,
tool equivalents, `read_file` continuation rules, `jq` transcript queries,
mandatory `send_message` hand-back, and Option (b) / D-DEL15 reconciliation
moved out of `shared/skills/delegate/SKILL.md` for progressive disclosure,
and point to verified environment limits in
`~/.aitools/reference/tool-ops-antigravity.md`. **Scope**: Antigravity 2.0
delegation mechanics, transcripts, messaging, read-depth, hooks
self-enforcement, scratch, and commit attribution rules.
**Audience**: Agents delegating or running as delegates in Antigravity.

Load this file alongside `SKILL.md` whenever your active harness is
**Antigravity**. Full verified operational detail and known gaps: aitools
`~/.aitools/reference/tool-ops-antigravity.md` and the `/tool-ops` skill.

## Antigravity equivalents

| Delegation element | Antigravity equivalent |
| --- | --- |
| Commander / delegate id | `Conversation ID` in `<user_information>` (`sid4` = last 4 hex digits). Handed directly to the subagent; `invoke_subagent` returns `conversationId` and `logAbsoluteUri` to the caller. Record both `conversationId` and `logAbsoluteUri` at launch. |
| Launch call | `invoke_subagent` (`self`, `research`, `browser`, `image-generator`, `firestore-rules-author`, or custom types via `define_subagent`), `run_workflow`, or `swarm` (only when the user explicitly invoked `/swarm` or a skill requires it). Put the mission name in `Role` and record the returned `conversationId` and `logAbsoluteUri`. |
| Own / delegate / parent transcripts | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (compact) and `transcript_full.jsonl` (read only specific lines when `truncated_fields` is present). Each subagent has its own `brain/<conversationId>/` folder — also returned verbatim as `logAbsoluteUri` on launch. |
| Parent reader (`jq`) | `read-session.py` / `read-session-full.py` do **not** parse Antigravity JSONL. Never load a transcript whole. Query with `jq` instead (see exact commands below): `select(.type=="USER_INPUT")` for a main session's commander prompts and `select(.type=="SYSTEM_MESSAGE")` for a subagent's delegation prompt (step 0). |
| **Hand-back & messaging (CRITICAL)** | **`send_message` to the parent's `Conversation ID` is MANDATORY** — final plain-text replies are NOT relayed to the caller (the caller only sees that the subagent went idle). State `send_message` to `<parent Conversation ID>` explicitly in the delegation prompt (`WRITE_BLOCKED`, `Mission brief`, `Deliverable`). Use `send_message` for the final AAR, follow-ups, and immediate blocker reports (D-DEL9). |
| Stopping delegates / tasks | `manage_subagents` (`kill` / `kill_all`) for direct subagents; `manage_task` (`kill`) for background commands or schedules. Killing a subagent deletes its `share`/`branch` workspace — land edits first. |
| Loading rules & skills (Elements 2 & 3) | Antigravity does not auto-load `~/.claude/*` or project `.claude/*`, and has no `Skill` tool for `~/.claude/skills/`. Read files via `read_file` (**capped at 800 lines or 46,080 bytes per call**): whenever `read_file` returns `Partial read`, call `read_file` again with `ByteOffset` — and `StartLine`/`EndLine` past 800 lines — until the entire file is read. |
| File ops & hooks | `read_file` / `edit_file` / `write_file`; no `Grep`/`Glob` tool (use `grep`/`find` via `run_command` simple commands or scratch scripts and record the harness-forced deviation in your AAR). |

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

Read `~/.aitools/reference/tool-ops-antigravity.md` in full. On Windows
the same file is
`%USERPROFILE%\.aitools\reference\tool-ops-antigravity.md`. If the
deployed copy is missing, read aitools
`reference/tool-ops-antigravity.md`.
