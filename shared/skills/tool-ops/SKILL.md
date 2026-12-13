---
name: tool-ops
description: "Use when checking or updating per-tool operational metadata in any repo — governance modes, hooks, context injection, KPIs, verification specs, version dependencies, sub-agent limits, quick tool mappings, transcript paths, hook portability, or documentation access across Claude Code, Grok Build (agent CLI / Cursor CLI), and Antigravity."
---

## Intent

**Purpose**: Governed access to tool-ops.json — read operational
metadata, update governance modes, manage per-tool entries.
**Scope**: CRUD operations on tool-ops.json, and where to read per-tool
ops references (deployed copy first, then the aitools repo). NOT the
governance principle (`shared/rules/tool-ops.md`). NOT the framework
documentation (`reference/framework-tool-ops.md`). NOT the content of
per-tool ops references.
**Audience**: Agents checking tool behavior, setup scripts reading
governance modes.

## Where the files live

This is a user-level skill: `aitools install` deploys it to
`~/.claude/skills/` and `~/.cursor/skills/` (loaded by Claude Code, Cursor,
and Grok Build); in Antigravity, read it explicitly via `read_file` on
`~/.claude/skills/tool-ops/SKILL.md` (or `<aitools>/shared/skills/tool-ops/SKILL.md`,
continuing with `ByteOffset` / `StartLine` on `Partial read`).
Its source is `shared/skills/tool-ops/` in the aitools repo. Every repo path
below (`registries/`, `reference/`, `.claude/rules/`, `scripts/`) is relative
to the aitools clone:

- **Session on aitools** (the clone or one of its worktrees): the paths
  resolve from the repo root. Reads and reviewed writes happen here.
- **Session on any other repo**: use the clone named by `repoPath` in
  `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on
  Windows). Read current data: `git -C <repoPath> fetch origin`, then read
  `origin/main` (`git -C <repoPath> show origin/main:<path>`), not the
  working tree, which may be stale or hold other agents' edits. Never edit
  that checkout's working tree from another repo's session. A reviewed
  write goes on a new branch in a worktree created from `origin/main`
  (`git -C <repoPath> worktree add -b <branch> <path> origin/main`) and
  ships as a PR; if that is not possible, open an issue on
  `nobul-tech/aitools` with the proposed change.
- **No clone on this machine**: read the read-only copies under
  `~/.aitools/registries/` and `~/.aitools/reference/` once deploy-harness
  installs them. Never edit those copies; propose the change as an issue on
  `nobul-tech/aitools` instead.
- **None of these exist**: say the data is unavailable and stop. Do not
  answer from memory.

## Reading tool ops

To look up a tool's operational metadata:

1. Read `registries/tool-ops.json`
2. Find the tool key under `tools` (e.g., `tools.claude-code`,
   `tools.grok-build`, `tools.antigravity`).
   If the name is not a key, resolve it: an entry matches when the
   name equals its `displayName`, or is listed in its `formerKeys`
   or `synonyms`:
   - `cursor` is not a key under `tools`; it is a `formerKeys` value of
     `tools.grok-build` (display name Grok Build; `synonyms` include
     "agent CLI" and "Cursor CLI"; `reference`:
     `reference/tool-ops-grok-build.md`).
   - `AGY`, `agy`, `Antigravity 2.0`, `Antigravity IDE`, and
     `Antigravity CLI` resolve to `tools.antigravity` (display name
     Antigravity; `reference`: `reference/tool-ops-antigravity.md`).
3. Return the requested section: `governanceModes`,
   `hooks`, `contextInjection`, `versionDeps`, `kpis`, `verifications`,
   `docAccess`, or `verificationMethod`

If no entry's key, `displayName`, `formerKeys` or `synonyms`
matches the name, report that the tool has no ops metadata. Most
managed tools do not need an ops entry — only those with deep harness
integration (hooks, context injection).

### Entry fields

Step 3 names the sections an entry returns. An entry may also carry:

- `displayName`, `synonyms`, `formerKeys`: the name to answer with,
  and the other names step 2 resolves
- `reference`: repo path of the per-tool ops reference
- `scope`: which product this entry covers
- `hooksStatus`: prose on how those hooks run in this harness,
  read beside `hooks`
- `versionDeps`: `verifiedVersion`, `verifiedOn`, `recheckWhen`, and
  `items` (`id`, `fact`, `source`). The same name under
  `governanceModes` is only that section's audit/active flag
- `cursorIde`: on `grok-build`, recorded Cursor IDE facts, kept as
  recorded and not maintained (commander, GB-1). The Cursor IDE is a
  separate product
- `hookChannels`: inside `contextInjection`, events whose output
  reaches no model. Registered hooks stay under `hooks`

### Common lookups

- **Deny rules**: not in this registry (`denyRules` retired in 15eb5e3).
  Permission rules (allow/ask/deny) are profile-sourced: dotprofile
  `profile.json` `claude.settings.permissions`, synced to
  `~/.claude/settings.json` by `setup-user-settings`
- **Hooks**: `tools.<name>.hooks` — what hooks fire for this tool,
  their event/matcher/script/purpose
- **Doc access**: `tools.<name>.docAccess` — how to read this tool's
  documentation (e.g., chrome-devtools vs WebFetch)
- **Governance modes**: `tools.<name>.governanceModes` — per-category
  audit/active status
- **Verifications**: `tools.<name>.verifications` — how to test hooks

### Per-tool ops references (where to read them)

A tool's full ops reference is `reference/tool-ops-<toolname>.md`:
- Claude Code (`claude-code`): `reference/tool-ops-claude-code.md`
- Grok Build (`grok-build`, former key `cursor`): `reference/tool-ops-grok-build.md`
- Antigravity (`antigravity`, synonyms `AGY`, `Antigravity 2.0`): `reference/tool-ops-antigravity.md`
- Google Chrome (`chrome-devtools-mcp` browser): `reference/tool-ops-google-chrome.md`

Read it from the first location that has it:

1. **Deployed copy**: `~/.aitools/reference/tool-ops-<toolname>.md`
   (macOS/Linux), `%USERPROFILE%\.aitools\reference\tool-ops-<toolname>.md`
   (Windows). `aitools` (deploy-harness) mirrors the repo `reference/`
   tree there, same relative paths.
2. **Repo copy**: `reference/tool-ops-<toolname>.md` in the aitools
   repo (this checkout; from elsewhere, the `repoPath` key of
   `~/.aitools/config.json`, default `~/repos/aitools/` /
   `%USERPROFILE%\repos\aitools\`).

If neither exists, the tool has no ops reference; say so. The
deployed copy refreshes only on the next `aitools` run, so it can lag
the repo. When you are changing a reference in this session, read and
write the repo copy; never edit the deployed copy.

### Claude Code operational knowledge (read-only lookups)

Where each topic lives (the retired `/aitool-ops` card was a snapshot of
these sources):

| Question | Source of record |
|----------|------------------|
| Harness hooks for Claude Code, governance modes, doc access, verification cases | `registries/tool-ops.json` `tools.claude-code` |
| Permission (allow/ask/deny) rules | dotprofile `profile.json` `claude.settings.permissions` (synced by `setup-user-settings`) |
| Version dependencies (CRITICAL to LOW) and release-notes watch | `reference/tool-ops-claude-code.md` "Version Dependencies" |
| Sub-agent limits: cross-repo access (#24), SendMessage gap (#25, closed at 2.1.325), Markdown file-name block (#26), nesting depth (#27), `claude update` hook cancellation (#23) | `reference/tool-ops-claude-code.md` "Session Behavior" |
| Session management commands, CLAUDE.md hierarchy, session storage | `reference/tool-ops-claude-code.md` "Session Behavior" |
| Compaction: what `/compact` keeps word for word, the terminal handoff (#36; Claude Code only — Grok Build behaves differently, Antigravity `/compact` untested) | `reference/tool-ops-claude-code.md` "Compaction and the Terminal Handoff" |
| Delegate identity and control: mission name -> agentId (`meta.json` `description`), transcript and `output_file` paths, a delegate's own id, TaskStop, SendMessage, hand-backs, background tasks (#31, #32); a session stop, and why an interrupted call reads as declined (#37); a level-1 delegate's foreground launches (#38) | `reference/tool-ops-claude-code.md` "Delegate Identity, Transcripts and Control" |
| What a sub-agent receives at launch: CLAUDE.md, rules without `paths:`, project files from the session's directory, not its worktree (#5) | `reference/tool-ops-claude-code.md` "Version Dependencies" item #5 |
| How Claude Code loads user-level rules (#28) and skills (#29) | `reference/tool-ops-claude-code.md` "Version Dependencies" |
| Hook output channel: stderr on exit 0 never reaches Claude, observe-mode hooks use stdout `additionalContext` (#34, was #29 until 2026-11-14); Workflow hook event shape (#30) | `reference/tool-ops-claude-code.md` "Version Dependencies" |
| Auto mode and allow rules for `gh pr merge` (#33, was #28 until 2026-11-14) | `reference/tool-ops-claude-code.md` "Auto Mode and Allow Rules for PR Merges" |
| Windows shell: the Bash tool (Git Bash) and the PowerShell tool (#1), PowerShell-from-Bash workarounds | `reference/tool-ops-claude-code.md` "Windows Shell Limitations" |
| Every hook the harness deploys (event, matcher, script) | `shared/hooks/hooks-manifest.json` |
| Hook portability (BSD vs GNU command divergences) | `.claude/rules/cross-platform.md` "Hook portability" |

Answer from the source, not from memory; if the source is not reachable
(see "Where the files live"), say so.

### Antigravity operational knowledge (read-only lookups)

| Question | Source of record |
|----------|------------------|
| Antigravity ops metadata, governance modes, version deps, doc access, verification | `registries/tool-ops.json` `tools.antigravity` |
| Quick Tool Mapping, tool equivalents (no `Grep`/`Glob`, `read_file` 800-line / 46,080-byte cap, `run_command` zsh) | `reference/tool-ops-antigravity.md` "Quick Tool Mapping" & "Tool Equivalents" |
| Harness loading, global rule auto-load (7/9 verified paths, `trigger: always_on`, 24 KB / 20k-token limits), Option (b) read depth | `reference/tool-ops-antigravity.md` "Loading the Harness" & "Global Rule Auto-Load (Verified)" |
| Bootstrap plugin deployment (`~/.gemini/config/plugins/aitools/`, presence guard, no `config.json` edit) | `reference/tool-ops-antigravity.md` "Bootstrap Plugin Deployment" |
| Delegation (`invoke_subagent`, `Conversation ID`, mandatory `send_message` hand-back, `self` nesting depth `>=10` verified, `research` 9-tool set + `<user_rules>`, UI "Queue" vs "Send now") | `reference/tool-ops-antigravity.md` "Delegation and Subagent Behavior" & `registries/tool-ops.json` `tools.antigravity.contextInjection.delegationAndOps` |
| Workflows (`run_workflow` from main/`self`, `agent(type_name="self")` 22-tool main-agent set `+ finish`, nested `invoke_subagent`/`run_workflow` allowed, `call_tool` `NameError` when undeclared) | `reference/tool-ops-antigravity.md` "Delegation and Subagent Behavior" & `registries/tool-ops.json` `tools.antigravity.contextInjection.delegationAndOps` |
| Transcripts (`brain/<id>/.system_generated/logs/transcript.jsonl`, `jq` queries since `read-session.py` cannot parse) & scratch (`.current-session` prohibition) | `reference/tool-ops-antigravity.md` "Loading the Harness" & "Scratch Files and Artifacts" |
| Hooks contract (`~/.gemini/config/hooks.json`, camelCase protojson, `exit 0` + deny JSON, fail-open, no `SessionEnd`, `1d6c-10` engine & 4 canary unknowns) | `reference/tool-ops-antigravity.md` "Hooks Contract and Claude Hook Reuse" |
| Git commit attribution (no `Co-Authored-By:`, RFI `1d6c-4`) & doc access (`agy-customizations`, `chrome-devtools-mcp` / `browser`) | `reference/tool-ops-antigravity.md` "Git Commits and Attribution" & "Doc Access" |

## Updating tool ops

### Governance mode changes

Mode changes follow observe-to-enforce graduation:

1. **Evidence**: Show zero-drift telemetry (`SessionEnd` hook data or
   manual audit) for the category being promoted. On harnesses without a
   `SessionEnd` event (such as Antigravity), zero-drift evidence comes from
   manual audits, probe runs, or `SessionStart:catchup` / `Stop:checkpoint`
   logs rather than `SessionEnd` hook telemetry
2. **Read** current entry via this skill
3. **Write** the mode change: `"audit"` -> `"active"`
4. Update `meta.lastUpdated`
5. **Commit** the change (a version); list it old -> new under "Review
   after" in the commit or PR body (D-DEL5, user rule `delegation.md`)

Mode demotion (`active` -> `audit`) does not require evidence — it is
a safety action. Log the reason in the commit message.

### Adding/updating entries within a tool

For adding hooks, KPIs, or verification cases:

1. Read the current tool entry
2. Write the new/modified entry with all required fields
3. Update `meta.lastUpdated`
4. Commit the change (a version); list it old -> new under "Review after"
   in the commit or PR body (D-DEL5, user rule `delegation.md`)

Required fields per section:

- **hooks**: `event`, `matcher`, `script`, `purpose`
- **kpis**: `name`, `source`, `unit`
- **verifications**: `type`, `target`, `cases[]` (each with `input`,
  `expectExit`, `expectStdout`; a case may also carry `expectStderr`
  or `expectContext`)

## Adding a new tool

Not every managed tool needs an ops entry. Create one only when:

- The tool has hooks that fire during sessions
- The tool requires special documentation access methods
- The tool has version-dependent behaviors that affect the harness

To add a new tool:

1. Create the tool key under `tools` with all governance modes set to
   `"audit"`
2. Populate at minimum: `governanceModes`, and whichever sections
   triggered the entry (e.g., `hooks` if a hook was the cause)
3. Empty sections may be omitted — their absence means "no metadata
   for this category"
4. Update `meta.lastUpdated`
5. Create `reference/tool-ops-<toolname>.md` in the aitools repo for
   the full ops reference (separate from the JSON registry); the
   deployed copy appears after the next `aitools` run
6. Commit both (a version); list them old -> new under "Review after"
   in the commit or PR body (D-DEL5, user rule `delegation.md`)

## Cross-references

- Governance rule: `shared/rules/tool-ops.md`
- Framework documentation: `reference/framework-tool-ops.md`
- Per-tool ops references: `reference/tool-ops-*.md` (read order:
  deployed copy, then repo; see "Per-tool ops references" above)
- Framework registry: `/frameworks` skill (aitools sessions only)
- Governed data access pattern: `.claude/rules/governed-data-access.md`
