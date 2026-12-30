# `/delegate` Reference: Antigravity Specifics and Environment Limits

## Intent

### Purpose

Specify Antigravity delegation mechanics, native `<user_rules>` delivery
boundaries, Check-Context-Before-Read freshness, `read_file` continuation
scoping, zero-semicolon `jq` transcript spot-checks, mandatory `send_message`
hand-back, and repo-neutral commit attestation.

### Scope

Antigravity 2.0 delegation equivalents, Option AGY-Direct native rule
injection, Leaf Read-Only Option (b), post-compaction brief-plus-delta
recovery, `Partial read` EOF scoping, bash and PowerShell `jq` transcript
queries, commit attestation, and deployed ops reference pointers. Core
harness-neutral doctrine stays in `../SKILL.md`.

### Audience

Every agent delegating or running as a delegate in Antigravity across any
repository.

Load this file alongside `../SKILL.md` whenever your active harness is
**Antigravity**. Full verified operational detail and known gaps live in
`~/.aitools/reference/tool-ops-antigravity.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-antigravity.md` on Windows) and
the `/tool-ops` skill.

## Native `<user_rules>` injection and context boundaries

Under Option AGY-Direct (post-bootstrap retirement), Antigravity injects
native always-on files verbatim into `<user_rules>` on Turn 0, after
`/compact`, and into `self`, `research`, and `run_workflow` subagents:

| Source path | Antigravity delivery | Read policy |
| --- | --- | --- |
| `~/.gemini/config/AGENTS.md` (`%USERPROFILE%\.gemini\config\AGENTS.md`) | Verbatim in `<user_rules>` | Check active context first; skip `read_file` |
| `~/.gemini/config/rules/*.md` (`trigger: always_on`) | Verbatim in `<user_rules>` | Skip `read_file` unless listed in `modified_rules:` or reviewing base commit |
| Repo `AGENTS.md` and `.agents/rules/*.md` (`trigger: always_on`) | Verbatim in `<user_rules>` | Skip `read_file` unless listed in `modified_rules:` or reviewing base commit |
| `.agents/agents/<name>.md` (pre-loaded custom agent prompts) | Session-cached from workspace root | Verify version or diff against `main` before relying on cached text |
| `.agents/rules/*.md` (`trigger: model_decision`) | Path plus 1-line stub only | Treat as NOT loaded; read once via `read_file` when task files match `paths:` |
| `~/.agents/skills/` (`%USERPROFILE%\.agents\skills\`) | Global `<skills>` listing | Load matching `SKILL.md` via `read_file` when triggered |
| `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md` | Not auto-injected | Pull via `read_file` (`paths:`-filtered, role-scoped), skipping files already verbatim in `<user_rules>` unless in `modified_rules:` |
| `~/.cursor/AGENTS.md` (`%USERPROFILE%\.cursor\AGENTS.md`) | Foreign harness relay mirror | **Exclude always** — never read in Antigravity |

### Context freshness, leaf profile, and compaction recovery

- **Check-Context-Before-Read:** inspect active `<user_rules>` and
  `<System Prompt>` first (zero tool calls). Skip `read_file` for any rule
  whose verbatim body is already injected and absent from `modified_rules:`.
  Read modified worktree rules once from disk; never override base-commit
  review rules.
- **Leaf Read-Only Option (b):** subagents without delegation tools
  (`invoke_subagent`, `run_workflow`) and without file-write tools
  (`write_file`, `edit_file`) — such as `research` or read-only audits — skip
  delegator and writer skills and rules (`delegate`, `scratch`,
  `subagent-first`, `tool-ops`, `investigate`, `web-sources`). Load only
  un-injected project rules matching `paths:` plus files explicitly named in
  the mission brief's `required-context`.
- **Post-compaction brief-plus-delta recovery:** after `/compact`,
  `<user_rules>` and `<System Prompt>` remain re-injected automatically.
  Reload only the active mission brief plus any un-injected task delta needed
  for the remaining work; skip static rules already preserved in `<user_rules>`
  or the summary.
- **`Partial read` EOF scoping:** `read_file` caps each call at **46,080
  bytes** or **800 lines**. Two distinct truncation headers appear on line 3
  of tool output:
  1. **Byte cap:** starts with `Partial read` and includes
     `truncated at the 46080-byte limit` (a completed byte continuation still
     starts with `Partial read` without that truncation phrase).
  2. **800-line cap:** prints `Showing lines S-E of T` where
     `E - S + 1 == 800` and `E < T`, with no `Partial read` text. Targeted
     slices (`StartLine`/`EndLine`) also print `Showing lines A-B of T`.
  Continue via `ByteOffset` and `StartLine`/`EndLine` to EOF strictly for
  `read in full` and `read as system instructions` items. Do **not** chase
  EOF on `develop understanding for orientation and reference` reads or
  explicit targeted line slices.

## Antigravity equivalents

| Delegation element | Antigravity equivalent |
| --- | --- |
| Commander / delegate id | `Conversation ID` in `<user_information>` (`sid4` = last 4 hex digits). Handed directly to the subagent; `invoke_subagent` returns `conversationId` and `logAbsoluteUri` to the caller. Record both at launch. |
| Launch call | `invoke_subagent` (`self`, `research`, `browser`, `image-generator`, or custom types via `define_subagent`), `run_workflow`, or `swarm` (only when explicitly invoked via `/swarm` or required by a skill). Put the mission name in `Role`. |
| Own / delegate / parent transcripts | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (`%USERPROFILE%\.gemini\antigravity\brain\<conversationId>\.system_generated\logs\transcript.jsonl` on Windows) and sibling `transcript_full.jsonl` (read specific lines only when `truncated_fields` appears). Each subagent gets its own `brain/<conversationId>/` folder, returned verbatim in `logAbsoluteUri`. |
| Parent reader (`jq`) | `read-session.py` and `read-session-full.py` do **not** parse Antigravity JSONL. Never load a transcript whole. Query with `jq` using the commands below: `USER_INPUT` for main-session prompts and `SYSTEM_MESSAGE` for a subagent's step-0 delegation prompt. |
| **Hand-back and messaging (CRITICAL)** | **`send_message` to the parent's `Conversation ID` is mandatory.** Final plain-text output is NOT relayed to the caller (the caller sees only that the child went idle). State `send_message` to `<parent Conversation ID>` in `WRITE_BLOCKED`, `Mission brief`, and `Deliverable`. Use it for the final AAR, follow-ups, and immediate D-DEL9 blockers. |
| Stopping delegates / tasks | `manage_subagents` (`kill` / `kill_all`) for direct subagents; `manage_task` (`kill`) for background commands or schedules. Killing a subagent deletes its `share`/`branch` workspace — land edits first. |
| File ops and hooks | `read_file` / `edit_file` / `write_file`; no native `Grep` or `Glob` tool (use `grep`/`find` via `run_command` simple commands or scratch scripts and log the harness-forced deviation in your AAR). When hooks run in `observe` mode or are absent, self-enforce active guards. |

## Transcript queries (`jq`)

Never load a transcript whole. Record `logAbsoluteUri` beside
`conversationId` at launch so verification and D-DEL14 checks need no path
lookup.

### Standard chain-of-command queries

macOS / Linux (bash):

```bash
# Main-session commander prompts (inspect newest first)
jq -r 'select(.type=="USER_INPUT") | "\(.step_index) \(.created_at) \(.content)"' ~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl

# Subagent step-0 delegation prompt and incoming messages
jq -r 'select(.type=="SYSTEM_MESSAGE") | "\(.step_index) \(.created_at)"' ~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl

# Tail recent activity of a stopped or unclear delegate (D-DEL14)
jq -r '"\(.step_index) \(.type) \(.created_at)"' ~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl
```

Windows (PowerShell):

```powershell
# Main-session commander prompts (inspect newest first)
jq -r 'select(.type=="USER_INPUT") | "\(.step_index) \(.created_at) \(.content)"' "$env:USERPROFILE\.gemini\antigravity\brain\<conversationId>\.system_generated\logs\transcript.jsonl"

# Subagent step-0 delegation prompt and incoming messages
jq -r 'select(.type=="SYSTEM_MESSAGE") | "\(.step_index) \(.created_at)"' "$env:USERPROFILE\.gemini\antigravity\brain\<delegateId>\.system_generated\logs\transcript.jsonl"

# Tail recent activity of a stopped or unclear delegate (D-DEL14)
jq -r '"\(.step_index) \(.type) \(.created_at)"' "$env:USERPROFILE\.gemini\antigravity\brain\<delegateId>\.system_generated\logs\transcript.jsonl"
```

### Combined child-transcript spot-check (zero-semicolon `jq`)

Run this one-liner against each child transcript before synthesizing your AAR
`Transcript spot-checks` summary. It uses `ltrimstr("\"") | rtrimstr("\"")`
instead of `gsub(a; b)` so the command contains **zero semicolons** and passes
simple-command standing orders cleanly. It also checks line 3 of `GENERIC`
tool output directly so prose mentioning `"Partial read"` does not trigger
false positives, while catching both 46,080-byte and 800-line truncations.

macOS / Linux (bash):

```bash
jq -s '{total_steps: length, checkpoints: ([.[] | select(.type=="CHECKPOINT") | .step_index]), first_checkpoint_ratio: (([.[] | select(.type=="CHECKPOINT") | .step_index][0] // null) as $fc | if $fc == null then null else (($fc * 1000 / length) | round / 1000) end), full_dup_reads: ([.[] | .tool_calls[]? | select(.name=="read_file" and (.args.StartLine == null) and (.args.ByteOffset == null)) | (.args.Path // "" | ltrimstr("\"") | rtrimstr("\""))] | group_by(.) | map(select(length > 1) | {path: .[0], count: length})), cursor_agents_reads: ([.[] | .tool_calls[]? | select(.name=="read_file") | select((.args.Path // "") | contains(".cursor/AGENTS.md"))] | length), byte_partials_truncated: ([.[] | select(.type=="GENERIC") | (.content // "" | split("\n")[2] // "") | select(contains("truncated at the 46080-byte limit"))] | length), byte_partials_continued: ([.[] | select(.type=="GENERIC") | (.content // "" | split("\n")[2] // "") | select(startswith("Partial read") and (contains("truncated at the 46080-byte limit") | not))] | length), line_cap_800_hits: ([.[] | select(.type=="GENERIC") | (.content // "" | split("\n")[2] // "") | select(test("^Showing lines [0-9]+-[0-9]+ of [0-9]+$") and ((capture("^Showing lines (?<s>[0-9]+)-(?<e>[0-9]+) of (?<t>[0-9]+)$") | ((.e|tonumber) - (.s|tonumber) + 1) == 800 and (.e|tonumber) < (.t|tonumber))))] | length), truncated_shell_spills: ([.[] | select(.type=="GENERIC") | select((.content // "") | contains("output was truncated due to being too long"))] | length)}' ~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl
```

Windows (PowerShell):

```powershell
jq -s '{total_steps: length, checkpoints: ([.[] | select(.type=="CHECKPOINT") | .step_index]), first_checkpoint_ratio: (([.[] | select(.type=="CHECKPOINT") | .step_index][0] // null) as $fc | if $fc == null then null else (($fc * 1000 / length) | round / 1000) end), full_dup_reads: ([.[] | .tool_calls[]? | select(.name=="read_file" and (.args.StartLine == null) and (.args.ByteOffset == null)) | (.args.Path // "" | ltrimstr("\"") | rtrimstr("\""))] | group_by(.) | map(select(length > 1) | {path: .[0], count: length})), cursor_agents_reads: ([.[] | .tool_calls[]? | select(.name=="read_file") | select((.args.Path // "") | contains(".cursor/AGENTS.md"))] | length), byte_partials_truncated: ([.[] | select(.type=="GENERIC") | (.content // "" | split("\n")[2] // "") | select(contains("truncated at the 46080-byte limit"))] | length), byte_partials_continued: ([.[] | select(.type=="GENERIC") | (.content // "" | split("\n")[2] // "") | select(startswith("Partial read") and (contains("truncated at the 46080-byte limit") | not))] | length), line_cap_800_hits: ([.[] | select(.type=="GENERIC") | (.content // "" | split("\n")[2] // "") | select(test("^Showing lines [0-9]+-[0-9]+ of [0-9]+$") and ((capture("^Showing lines (?<s>[0-9]+)-(?<e>[0-9]+) of (?<t>[0-9]+)$") | ((.e|tonumber) - (.s|tonumber) + 1) == 800 and (.e|tonumber) < (.t|tonumber))))] | length), truncated_shell_spills: ([.[] | select(.type=="GENERIC") | select((.content // "") | contains("output was truncated due to being too long"))] | length)}' "$env:USERPROFILE\.gemini\antigravity\brain\<delegateId>\.system_generated\logs\transcript.jsonl"
```

To audit duplicate reads of already-injected `<user_rules>` files, add a
filter matching `AGENTS.md` or `.agents/rules/` paths on `read_file` tool
calls.

## Commit attestation and attribution

- **Use repository hooks and helpers:** when a repository ships a
  `commit-msg` hook or attestation helper for agent or model trailers, run
  that hook or helper directly instead of hand-copying model or harness
  trailers from `git log` (previous commits may have used a different harness
  or model).
- **Propagate root `Agent-Session` distinctly:** when a repository enforces
  session attestation across nested delegation chains, pass the root session's
  `Agent-Session` ID down the chain distinctly from each subagent's own
  `agent` ID (`Conversation ID`), so every commit records both the originating
  root session and the authoring subagent without conflating them.
- **Omit `Co-Authored-By:` (`RFI 1d6c-4`):** Antigravity defines no commit
  attribution trailer; leave `Co-Authored-By:` off Antigravity commits unless
  the repository's commit contract explicitly orders one.

## Environment limits in Antigravity

Read `~/.aitools/reference/tool-ops-antigravity.md` in full for verified tool
equivalents, rule budgets, nesting depth, hook rollout status, and known gaps.
On Windows, read `%USERPROFILE%\.aitools\reference\tool-ops-antigravity.md`.
