---
name: tool-ops
description: "Use when checking or updating per-tool operational metadata in
  any repo — governance modes, hooks, context injection, KPIs, verification
  specs, version dependencies, sub-agent limits, quick tool mappings,
  transcript paths, hook portability, or documentation access across Claude
  Code, Grok Build (agent CLI / Cursor CLI), Antigravity, OpenAI Codex CLI,
  and OpenCode CLI."
---

# Tool Ops

## Intent

### Purpose

Govern read and write access to per-tool operational metadata in
`tool-ops.json` and direct agents to deployed per-tool ops references.

### Scope

Reading tool-ops metadata, resolving tool synonyms and former keys, locating
deployed per-tool ops references, updating governance modes and tool entries,
and adding new tool-ops entries.

### Audience

Agents checking harness or managed-tool behavior in any repo, and maintainers
or setup scripts updating or reading governance modes.

## Where the files live

This is a user-level skill. `aitools install` stages it under
`~/.aitools/skills/` and fans it out to `~/.claude/skills/`
(`setup-user-claude`), `~/.agents/skills/` (`setup-user-agents`; the hub
Antigravity, Cursor / Grok Build, Codex and OpenCode read; Antigravity guards
collisions with `~/.gemini/config/skills.json` `"exclude"`), and
`~/.cursor/skills/` in `cursor-cloud` only (aitools
`.claude/rules/managed-file-deployment.md` "Skills"). On Windows, replace
`~/` with `%USERPROFILE%\`. In Antigravity, read `SKILL.md` in full via
`read_file` (continuing with `ByteOffset` / `StartLine` on `Partial read`).
Companion behavior tests live beside this skill at
`./tests/expected-behaviors.md`.

Deployed read-only copies vs editable clone files:

- **Deployed references (read-only)**: `~/.aitools/reference/<file>.md`
  (`%USERPROFILE%\.aitools\reference\<file>.md` on Windows), deployed by
  `deploy-harness`.
- **Deployed registry fallback (read-only)**:
  `~/.aitools/registries/tool-ops.json`
  (`%USERPROFILE%\.aitools\registries\tool-ops.json` on Windows).
- **Deployed hook engine and manifest (read-only)**:
  `~/.aitools/hooks/hooks-manifest.json` and `~/.aitools/hooks/dispatch.py`
  (`%USERPROFILE%\.aitools\hooks\...` on Windows).
- **Editable clone files (`<repoPath>`)**:
  `<repoPath>/registries/tool-ops.json` and
  `<repoPath>/reference/tool-ops-<toolname>.md`, where `<repoPath>` resolves
  as follows:
  - **Session on aitools** (the clone or one of its worktrees): `<repoPath>`
    is the repo root. Reads and reviewed writes happen here.
  - **Session on any other repo**: read `repoPath` from
    `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on
    Windows).
    Fetch `origin` and read `origin/main` rather than the working tree,
    which may be stale or hold other agents' edits. Never edit that
    checkout's working tree from another repo's session. A reviewed write
    goes on a new branch in a worktree created from `origin/main` and ships
    as a PR; if that is not possible, open an issue on `nobul-tech/aitools`
    with the proposed change.
  - **No clone on this machine**: use the read-only copies under
    `~/.aitools/registries/` and `~/.aitools/reference/`. Never edit those
    copies; propose changes as an issue on `nobul-tech/aitools` instead.
  - **None of these exist**: say the data is unavailable and stop. Do not
    answer from memory.

Resolve `<repoPath>`, read from `origin/main`, or create a write worktree:

macOS / Linux (bash):

```bash
jq -r '.repoPath' ~/.aitools/config.json
git -C <repoPath> fetch origin
git -C <repoPath> show origin/main:<path>
git -C <repoPath> worktree add -b <branch> <worktree-path> origin/main
```

Windows (PowerShell):

```powershell
(Get-Content "$env:USERPROFILE\.aitools\config.json" | ConvertFrom-Json).repoPath
git -C <repoPath> fetch origin
git -C <repoPath> show origin/main:<path>
git -C <repoPath> worktree add -b <branch> <worktree-path> origin/main
```

## Reading tool ops

To look up a tool's operational metadata:

1. Read `<repoPath>/registries/tool-ops.json` (or the read-only fallback
   `~/.aitools/registries/tool-ops.json`,
   `%USERPROFILE%\.aitools\registries\tool-ops.json` on Windows).
2. Find the tool key under `tools` (e.g., `tools.claude-code`,
   `tools.grok-build`, `tools.antigravity`, `tools.codex`, `tools.opencode`).
   If the name is not a key, resolve it: an entry matches when the name equals
   its `displayName`, or is listed in its `formerKeys` or `synonyms`:
   - `cursor` is not a key under `tools`; it is a `formerKeys` value of
     `tools.grok-build` (display name Grok Build; `synonyms` include
     "agent CLI" and "Cursor CLI"; ops reference:
     `~/.aitools/reference/tool-ops-grok-build.md`).
   - `AGY`, `agy`, `Antigravity 2.0`, `Antigravity IDE`, and
     `Antigravity CLI` resolve to `tools.antigravity` (display name
     Antigravity; ops reference:
     `~/.aitools/reference/tool-ops-antigravity.md`).
   - `Codex CLI`, `OpenAI Codex`, and `codex-cli` resolve to `tools.codex`
     (display name OpenAI Codex CLI; ops reference:
     `~/.aitools/reference/tool-ops-codex.md`).
   - `OpenCode`, `OpenCode V2`, `opencode-v2`, and `@opencode/cli` resolve to
     `tools.opencode` (display name OpenCode CLI; ops reference:
     `~/.aitools/reference/tool-ops-opencode.md`).
3. Return the requested section: `governanceModes`, `hooks`,
   `contextInjection`, `versionDeps`, `kpis`, `verifications`, `docAccess`,
   or `verificationMethod`.

If no entry's key, `displayName`, `formerKeys`, or `synonyms` matches the
name, report that the tool has no ops metadata. Most managed tools do not
need an ops entry — only those with deep harness integration (hooks,
context injection).

### Entry fields

Step 3 names the sections an entry returns. An entry may also carry:

- `displayName`, `synonyms`, `formerKeys`: the name to answer with, and the
  other names step 2 resolves
- `reference`: path to the per-tool ops reference (deployed at
  `~/.aitools/reference/tool-ops-<toolname>.md`)
- `scope`: which product this entry covers
- `hooksStatus`: prose on how those hooks run in this harness, read beside
  `hooks`
- `versionDeps`: `verifiedVersion`, `verifiedOn`, `recheckWhen`, and `items`
  (`id`, `fact`, `source`). The same name under `governanceModes` is only
  that section's audit/active flag
- `versionDeps.platforms`: `macos`, `windows` and `linux`, each `tested` or
  `untested`; the harness matrix reads it instead of the `verifiedOn` prose.
  Record a value only with evidence
- `cursorIde`: on `grok-build`, recorded Cursor IDE facts, kept as recorded
  and not maintained (commander, GB-1). The Cursor IDE is a separate product
- `hookChannels`: inside `contextInjection`, events whose output reaches no
  model. Registered hooks stay under `hooks`

### Common lookups

- **Deny rules**: not in this registry (`denyRules` retired in 15eb5e3).
  Permission rules (allow/ask/deny) are profile-sourced: dotprofile
  `profile.json` `claude.settings.permissions`, synced to
  `~/.claude/settings.json` (`%USERPROFILE%\.claude\settings.json` on
  Windows) by `setup-user-settings`
- **Hooks**: `tools.<name>.hooks` — what hooks fire for this tool, their
  event/matcher/script/purpose
- **Doc access**: `tools.<name>.docAccess` — how to read this tool's
  documentation (e.g., chrome-devtools vs WebFetch)
- **Governance modes**: `tools.<name>.governanceModes` — per-category
  audit/active status
- **Verifications**: `tools.<name>.verifications` — how to test hooks

### Per-tool ops references (where to read them)

A tool's deployed ops reference lives at
`~/.aitools/reference/tool-ops-<toolname>.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-<toolname>.md` on Windows):

- Claude Code (`claude-code`):
  `~/.aitools/reference/tool-ops-claude-code.md`
- Grok Build (`grok-build`, former key `cursor`):
  `~/.aitools/reference/tool-ops-grok-build.md`
- Antigravity (`antigravity`, synonyms `AGY`, `Antigravity 2.0`):
  `~/.aitools/reference/tool-ops-antigravity.md`
- OpenAI Codex CLI (`codex`, synonyms `Codex CLI`, `OpenAI Codex`):
  `~/.aitools/reference/tool-ops-codex.md`
- OpenCode CLI (`opencode`, synonyms `OpenCode`, `OpenCode V2`,
  `@opencode/cli`):
  `~/.aitools/reference/tool-ops-opencode.md`
- Google Chrome (`chrome-devtools-mcp` browser):
  `~/.aitools/reference/tool-ops-google-chrome.md`

Read it from the first location that has it:

1. **Deployed copy**: `~/.aitools/reference/tool-ops-<toolname>.md`
   (macOS/Linux), `%USERPROFILE%\.aitools\reference\tool-ops-<toolname>.md`
   (Windows). `deploy-harness` mirrors the aitools reference files there.
2. **Editable repo copy**: `<repoPath>/reference/tool-ops-<toolname>.md`
   (`<repoPath>` from `~/.aitools/config.json` /
   `%USERPROFILE%\.aitools\config.json`).

If neither exists, the tool has no ops reference; say so. The deployed copy
refreshes only on the next `aitools` run, so it can lag the repo. When you
are changing a reference in this session, read and write the repo copy;
never edit the deployed copy.

### Claude Code operational knowledge (read-only lookups)

Where each topic lives (the retired `/aitool-ops` card was a snapshot of
these sources):

| Question | Source of record |
| --- | --- |
| Harness hooks for Claude Code, governance modes, doc access, verification cases | `<repoPath>/registries/tool-ops.json` (fallback `~/.aitools/registries/tool-ops.json`) `tools.claude-code` |
| Permission (allow/ask/deny) rules | dotprofile `profile.json` `claude.settings.permissions` (synced by `setup-user-settings`) |
| Version dependencies (CRITICAL to LOW) and release-notes watch | `~/.aitools/reference/tool-ops-claude-code.md` "Version Dependencies" |
| Sub-agent limits: cross-repo access (#24), SendMessage gap (#25, closed at 2.1.325), Markdown file-name block (#26), nesting depth (#27), `claude update` hook cancellation (#23) | `~/.aitools/reference/tool-ops-claude-code.md` "Session Behavior" |
| Session management commands, CLAUDE.md hierarchy, session storage | `~/.aitools/reference/tool-ops-claude-code.md` "Session Behavior" |
| Compaction: what `/compact` keeps word for word, the terminal handoff (#36; Claude Code only — Grok Build behaves differently, Antigravity `/compact` untested) | `~/.aitools/reference/tool-ops-claude-code.md` "Compaction and the Terminal Handoff" |
| Delegate identity and control: mission name -> agentId (`meta.json` `description`), transcript and `output_file` paths, a delegate's own id, TaskStop, SendMessage, hand-backs, background tasks (#31, #32); a session stop, and why an interrupted call reads as declined (#37); a level-1 delegate's foreground launches (#38) | `~/.aitools/reference/tool-ops-claude-code.md` "Delegate Identity, Transcripts and Control" |
| Subagent model and effort, the `opus` alias and `ANTHROPIC_DEFAULT_OPUS_MODEL` (#39 to #44) | `~/.aitools/reference/tool-ops-claude-code.md` "Subagent Model and Effort (#39-#44)" |
| What a sub-agent receives at launch: CLAUDE.md, rules without `paths:`, project files from the session's directory, not its worktree (#5) | `~/.aitools/reference/tool-ops-claude-code.md` "Version Dependencies" item #5 |
| How Claude Code loads user-level rules (#28) and skills (#29) | `~/.aitools/reference/tool-ops-claude-code.md` "Version Dependencies" |
| Hook output channel: stderr on exit 0 never reaches Claude, observe-mode hooks use stdout `additionalContext` (#34, was #29 until 2026-11-14); Workflow hook event shape (#30) | `~/.aitools/reference/tool-ops-claude-code.md` "Version Dependencies" |
| Auto mode and allow rules for `gh pr merge` (#33, was #28 until 2026-11-14) | `~/.aitools/reference/tool-ops-claude-code.md` "Auto Mode and Allow Rules for PR Merges" |
| Windows shell: the Bash tool (Git Bash) and the PowerShell tool (#1), PowerShell-from-Bash workarounds | `~/.aitools/reference/tool-ops-claude-code.md` "Windows Shell Limitations" |
| Every hook the harness deploys (event, matcher, script) | `~/.aitools/hooks/hooks-manifest.json` |
| Hook portability and Windows runner validation | `~/.aitools/reference/cross-platform-detail.md` "Multi-harness hook runners & Python validation (Windows)" & "Environment detection" |

Answer from the source, not from memory; if the source is not reachable
(see "Where the files live"), say so.

### Antigravity operational knowledge (read-only lookups)

| Question | Source of record |
| --- | --- |
| Antigravity ops metadata, governance modes, version deps, doc access, verification | `<repoPath>/registries/tool-ops.json` (fallback `~/.aitools/registries/tool-ops.json`) `tools.antigravity` |
| Quick Tool Mapping, tool equivalents (no `Grep`/`Glob`, `read_file` 800-line / 46,080-byte cap, `run_command` zsh) | `~/.aitools/reference/tool-ops-antigravity.md` "Quick Tool Mapping" & "Tool Equivalents" |
| Harness loading, global rule auto-load (7/9 verified paths, `trigger: always_on`, 24 KB / 20k-token limits), Option (b) read depth | `~/.aitools/reference/tool-ops-antigravity.md` "Loading the Harness" & "Global Rule Auto-Load (Verified)" |
| Native user-scope delivery (Option AGY-Direct: `AGENTS.md`, `rules/*.md` with `trigger: always_on`, `skills.json` `"exclude"` guard, legacy `plugins/aitools/` retired, presence guard, no `config.json` edit) | `~/.aitools/reference/tool-ops-antigravity.md` "Native User-Scope Delivery and Bootstrap Retirement (Option AGY-Direct)" & "Global Skills Discovery (Nov 2026)" |
| Delegation (`invoke_subagent`, `Conversation ID`, mandatory `send_message` hand-back, `self` nesting depth `>=10` verified, `research` 9-tool set + `<user_rules>`, UI "Queue" vs "Send now") | `~/.aitools/reference/tool-ops-antigravity.md` "Delegation and Subagent Behavior" & `<repoPath>/registries/tool-ops.json` (fallback `~/.aitools/registries/tool-ops.json`) `tools.antigravity.contextInjection.delegationAndOps` |
| Workflows (`run_workflow` from main/`self`, `agent(type_name="self")` 22-tool main-agent set `+ finish`, nested `invoke_subagent`/`run_workflow` allowed, `call_tool` `NameError` when undeclared) | `~/.aitools/reference/tool-ops-antigravity.md` "Delegation and Subagent Behavior" & `<repoPath>/registries/tool-ops.json` (fallback `~/.aitools/registries/tool-ops.json`) `tools.antigravity.contextInjection.delegationAndOps` |
| Transcripts (`brain/<id>/.system_generated/logs/transcript.jsonl`, `jq` queries since `read-session.py` cannot parse) & scratch (`.current-session` prohibition) | `~/.aitools/reference/tool-ops-antigravity.md` "Loading the Harness" & "Scratch Files and Artifacts" |
| Hooks contract (`~/.gemini/config/hooks.json`, camelCase protojson, `exit 0` + deny JSON, fail-open, no `SessionEnd`, `1d6c-10` engine & 4 canary unknowns) | `~/.aitools/reference/tool-ops-antigravity.md` "Hooks Contract and Cross-Harness Hook Engine" |
| Git commit attribution (no `Co-Authored-By:`, RFI `1d6c-4`) & doc access (`agy-customizations`, `chrome-devtools-mcp` / `browser`) | `~/.aitools/reference/tool-ops-antigravity.md` "Git Commits and Attribution" & "Doc Access" |

### OpenAI Codex CLI operational knowledge (read-only lookups)

| Question | Source of record |
| --- | --- |
| Codex ops metadata, governance modes, version deps, doc access, verification | `<repoPath>/registries/tool-ops.json` (fallback `~/.aitools/registries/tool-ops.json`) `tools.codex` |
| RFC-0017 surface separation (`cli` vs `desktop` `ChatGPT.app`, 7-state/7-stage qualification, zero cross-surface credit) | `~/.aitools/reference/tool-ops-codex.md` "Surface Separation and RFC-0017 Qualification" |
| User-scope fan-out (`~/.codex/AGENTS.md` `<= 65,536 B`, `AGENTS.override.md` warning, `config.toml` preserving `[hooks.state]`, universal `~/.agents/skills/`, no `~/.codex/skills/`, Starlark `.rules` warning) | `~/.aitools/reference/tool-ops-codex.md` "User-Scope Loading and Fan-Out Topology" |
| Hooks contract (`~/.codex/hooks.json`, dual `command`/`commandWindows`, `/hooks` SHA-256 trust, `12,288 B` wire cap, `SessionEnd <= 3s`, `apply_patch` multi-file, Codex-safe `standing-order-guard`) | `~/.aitools/reference/tool-ops-codex.md` "Hook Engine Contract" |
| Auth (`codex login status` stderr-only), `minVersion 0.39.0`, Windows flat-dir guard, Linux container gotchas, dual-platform probes | `~/.aitools/reference/tool-ops-codex.md` "Authentication, Security, and Platform Gotchas" & "Verification" |

## Updating tool ops

### Governance mode changes

Mode changes follow observe-to-enforce graduation:

1. **Evidence**: Show zero-drift telemetry (`SessionEnd` hook data or manual
   audit) for the category being promoted. On harnesses without a
   `SessionEnd` event (such as Antigravity), zero-drift evidence comes from
   manual audits, probe runs, or `SessionStart:catchup` / `Stop:checkpoint`
   logs rather than `SessionEnd` hook telemetry.
2. **Read** current entry via this skill.
3. **Write** the mode change: `"audit"` -> `"active"`.
4. Update `meta.lastUpdated`.
5. **Commit** the change (a version); list it old -> new under "Review
   after" in the commit or PR body (D-DEL5, user rule `delegation.md`).

Mode demotion (`active` -> `audit`) does not require evidence — it is a
safety action. Log the reason in the commit message.

### Adding/updating entries within a tool

For adding hooks, KPIs, or verification cases:

1. Read the current tool entry.
2. Write the new/modified entry with all required fields.
3. Update `meta.lastUpdated`.
4. Commit the change (a version); list it old -> new under "Review after" in
   the commit or PR body (D-DEL5, user rule `delegation.md`).

Required fields per section:

- **hooks**: `event`, `matcher`, `script`, `purpose`
- **kpis**: `name`, `source`, `unit`
- **verifications**: `type`, `target`, `cases[]` (each with `input`,
  `expectExit`, `expectStdout`; a case may also carry `expectStderr` or
  `expectContext`)

## Adding a new tool

Not every managed tool needs an ops entry. Create one only when:

- The tool has hooks that fire during sessions
- The tool requires special documentation access methods
- The tool has version-dependent behaviors that affect the harness

To add a new tool:

1. Create the tool key under `tools` in
   `<repoPath>/registries/tool-ops.json` with all governance modes set to
   `"audit"`.
2. Populate at minimum: `governanceModes`, and whichever sections triggered
   the entry (e.g., `hooks` if a hook was the cause).
3. Empty sections may be omitted — their absence means "no metadata for this
   category".
4. Update `meta.lastUpdated`.
5. Create `<repoPath>/reference/tool-ops-<toolname>.md` in the aitools clone
   for the full ops reference (separate from the JSON registry); the
   deployed copy at `~/.aitools/reference/tool-ops-<toolname>.md` appears
   after the next `aitools` run.
6. Commit both (a version); list them old -> new under "Review after" in the
   commit or PR body (D-DEL5, user rule `delegation.md`).

## Cross-references

- Governance rule: user rule `tool-ops.md`
- Framework documentation: `~/.aitools/reference/framework-tool-ops.md`
  (`%USERPROFILE%\.aitools\reference\framework-tool-ops.md` on Windows)
- Per-tool ops references: `~/.aitools/reference/tool-ops-*.md` (read order:
  deployed copy, then `<repoPath>`; see "Per-tool ops references" above)
- Governed data access pattern:
  `~/.aitools/reference/framework-governed-data-access.md`
- Framework registry: `/frameworks` skill (aitools sessions only)
- Behavior tests: `./tests/expected-behaviors.md`
