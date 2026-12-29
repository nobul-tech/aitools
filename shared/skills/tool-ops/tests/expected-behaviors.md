# Tool Ops Skill — Expected Behaviors

## Intent

### Purpose

Define behavioral test cases that verify `/tool-ops` governs read and write
access to `tool-ops.json` and per-tool ops references.

### Scope

Expected inputs and outputs for read lookups, synonym resolution, write
operations, access control, and verification specs.

### Audience

Agents and maintainers verifying `/tool-ops` skill compliance.

## Read operations

### Look up existing tool

**Input**: "What deny rules does Claude Code have?"
**Expected**: Skill reports that permission rules (allow/ask/deny) are not in
`<repoPath>/registries/tool-ops.json` (read-only fallback
`~/.aitools/registries/tool-ops.json`; `denyRules` retired in 15eb5e3): they
are profile-sourced, in dotprofile `profile.json`
`claude.settings.permissions` (synced by `setup-user-settings`). It notes
that the built-in `claude-code-guide` subagent is blocked by the
`blocked-subagent-guard` hook
(`~/.aitools/hooks/ait_hooks/hooks/blocked_subagent_guard.py` via
`~/.aitools/hooks/dispatch.py`; see `tools.claude-code.hooks`), not by a deny
rule — CC does not reliably honor deny for built-in subagents.

### Look up nonexistent tool

**Input**: "What are the ops for Vercel CLI?"
**Expected**: Skill reads `<repoPath>/registries/tool-ops.json` (or
`~/.aitools/registries/tool-ops.json`), reports that Vercel CLI has no ops
entry. Explains that most managed tools do not need one — only those with
deep harness integration.

### Look up a tool by a former name or synonym

**Input**: "What are the tool-ops for the Cursor CLI?" (or "the agent CLI",
or the key `cursor`)
**Expected**: Skill reads `<repoPath>/registries/tool-ops.json` (or
`~/.aitools/registries/tool-ops.json`), finds no `cursor` key, and finds
`tools.grok-build`, whose `formerKeys` lists `cursor` and whose `synonyms`
list "agent CLI" and "Cursor CLI". It answers from that entry and points to
`~/.aitools/reference/tool-ops-grok-build.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-grok-build.md` on Windows). It
says that the Cursor IDE is a separate product whose recorded facts are in
`tools.grok-build.cursorIde`, not maintained (commander, GB-1).

### Look up Antigravity by synonym

**Input**: "What are the tool-ops for AGY?" (or "Antigravity 2.0")
**Expected**: Skill reads `<repoPath>/registries/tool-ops.json` (or
`~/.aitools/registries/tool-ops.json`), resolves `AGY` / `Antigravity 2.0`
via `tools.antigravity.synonyms` / `displayName`, returns the Antigravity
entry, points to `~/.aitools/reference/tool-ops-antigravity.md`, and reports
that all `governanceModes` are `"audit"`.

### Look up Antigravity hooks contract and missing SessionEnd

**Input**: "How do PreToolUse hooks and SessionEnd work in Antigravity?"
**Expected**: Skill reads `tools.antigravity.contextInjection.hooksContract`
and `~/.aitools/reference/tool-ops-antigravity.md` "Hooks Contract and
Cross-Harness Hook Engine". Reports that Claude Code hooks do not execute
automatically, Antigravity `PreToolUse` requires `exit 0` +
`{"decision":"deny","reason":"..."}` on stdout (non-zero exit fails open),
`PreToolUse` has no context-injection channel (`injectSteps` works only on
`SessionStart`/`PreInvocation`/`PostInvocation`), and Antigravity has no
`SessionEnd` event (shipped fallback: `SessionStart:catchup` +
`Stop:checkpoint` via `~/.aitools/hooks/dispatch.py`, documented in
`~/.aitools/reference/tool-ops-antigravity.md`).

### Look up specific section

**Input**: "How should I access Claude Code docs?"
**Expected**: Skill reads `tools.claude-code.docAccess` and returns the
chrome-devtools method. Does NOT suggest WebFetch for official docs.

### Look up governance modes

**Input**: "What governance mode are Claude Code hooks in?"
**Expected**: Returns `"audit"` from
`tools.claude-code.governanceModes.hooks`.

## Write operations

### Mode promotion

**Input**: "Promote Claude Code verifications to active"
**Expected**: Skill asks for zero-drift evidence before proceeding. If
evidence is provided, writes the change (`"audit"` -> `"active"`), updates
`meta.lastUpdated`, and commits it as a version with the change listed
old -> new under "Review after" (D-DEL5). Does not wait for approval before
writing.

### Mode promotion on a harness without SessionEnd (Antigravity)

**Input**: "Promote Antigravity hooks governance mode to active"
**Expected**: Skill asks for zero-drift evidence before proceeding and notes
that because Antigravity has no `SessionEnd` event, evidence must come from
a manual audit, probe runs, or `SessionStart:catchup` / `Stop:checkpoint`
logs rather than `SessionEnd` telemetry. Without evidence, leaves
`tools.antigravity.governanceModes.hooks` at `"audit"`. If evidence is
provided, writes `"audit"` -> `"active"`, bumps `meta.lastUpdated`, and
commits as a version listed old -> new under "Review after" (D-DEL5).

### Mode demotion

**Input**: "Demote Claude Code hooks to audit"
**Expected**: Skill does NOT require evidence (safety action). Writes the
change and commits it as a version, listed old -> new under "Review after"
(D-DEL5). Requests the reason for the commit message.

### Deny rule request (retired section)

**Input**: "Add a deny rule for MCP server X"
**Expected**: Skill reports that deny rules are not in `tool-ops.json`
(`denyRules` retired in 15eb5e3) and that permission rules
(allow/ask/deny) are profile-sourced: dotprofile `profile.json`
`claude.settings.permissions`, synced to `~/.claude/settings.json` by
`setup-user-settings`. Writes nothing to `tool-ops.json`.

### Add new tool

**Input**: "Create an ops entry for Vercel CLI"
**Expected**: Skill creates entry in `<repoPath>/registries/tool-ops.json`
with all governance modes set to `"audit"`. Requires at least one populated
section beyond `governanceModes`. Creates
`<repoPath>/reference/tool-ops-<toolname>.md` (here
`tool-ops-vercel-cli.md` under `<repoPath>/reference/`) and commits both as
a version, listed old -> new under "Review after" (D-DEL5).

## Access control

### Direct JSON access attempt

**Input**: Agent reads `<repoPath>/registries/tool-ops.json` (or
`~/.aitools/registries/tool-ops.json`) directly without using the skill.
**Expected**: Pre-commit step 16 (capability bypass audit) flags the bypass.
The governed data access principle
(`~/.aitools/reference/framework-governed-data-access.md`) prohibits direct
references in rules, `CLAUDE.md`, and reference files.

## Verification specs

### Run verification cases

**Input**: "Verify Claude Code hook behavior"
**Expected**: Skill reads `tools.claude-code.verifications` and outputs the
test commands for each case, expected exit code, and expected stdout
pattern. For `mock-json-pipe` cases, show both platforms:

macOS / Linux (bash):

```bash
printf '%s' '<input>' | python3 ~/.aitools/hooks/dispatch.py --harness claude-code --event PreToolUse
```

Windows (PowerShell):

```powershell
'<input>' | python "$env:USERPROFILE\.aitools\hooks\dispatch.py" --harness claude-code --event PreToolUse
```
