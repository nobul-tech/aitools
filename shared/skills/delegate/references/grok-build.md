# `/delegate` Reference: Grok Build Specifics and Environment Limits

## Intent

### Purpose

Specify Grok Build delegation mechanics, single-owner rule and skill delivery,
`Task` launch arguments, transcript paths, isolation wrappers, and verified
environment limits.

### Scope

Grok Build (agent CLI, formerly Cursor CLI) delegation forms, `[compat.cursor]`
single-owner configuration, Check-Context-Before-Read and `modified_rules:`,
launch syntax, skills passing, parent transcript queries, `SendToAgent`
messaging, isolation commands, and limits. Core harness-neutral doctrine stays
in `../SKILL.md`; other harnesses stay in `claude-code.md` and
`antigravity.md`.

### Audience

Every agent delegating or running as a delegate in Grok Build across any
repository.

Load this file alongside `../SKILL.md` whenever your active harness is **Grok
Build** (the `agent` / `grok` CLI). Verified on agent-host 2.0.15 (2026-12-10,
macOS; Windows and Linux unverified). Full operational facts live in deployed
`~/.aitools/reference/tool-ops-grok-build.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-grok-build.md` on Windows) and
`/tool-ops`.

## Single-owner rule and skill delivery

Prevent rule, skill, and agent-file double-loading by keeping Grok Build on a
single compatibility channel:

- **Disable Cursor compat channels in `~/.grok/config.toml`**
  (`%USERPROFILE%\.grok\config.toml` on Windows):

  ```toml
  [compat.cursor]
  rules = false
  agents = false
  skills = false
  hooks = false
  mcps = false
  ```

- **Single-source rules and skills:** load user rules from
  `~/.claude/rules/*.md` (`%USERPROFILE%\.claude\rules\*.md` on Windows),
  project rules from `<repo>/.claude/rules/*.md`, and global skills from
  `~/.agents/skills/` (`%USERPROFILE%\.agents\skills\` on Windows; fallback
  `~/.claude/skills/`). Never dual-load `.claude/rules/` alongside
  `.cursor/rules/`.
- **Exclude `~/.cursor/AGENTS.md`:** never load `~/.cursor/AGENTS.md`
  (`%USERPROFILE%\.cursor\AGENTS.md` on Windows) in Grok Build — it is a
  foreign harness mirror.
- **Check-Context-Before-Read and `modified_rules:`:** Grok Build loads every
  `.claude/rules/*.md` file whole (`paths:` frontmatter does not filter them;
  heading "Context sources and switches" in
  `~/.aitools/reference/tool-ops-grok-build.md`). Check active context first
  and skip re-reading rules already loaded verbatim unless a path appears in
  `modified_rules:` (for example, a linked worktree editing rules relative to
  the session root) or during a base-commit review.

## Grok Build specifics

- **Your id.** Stored in `GROK_SESSION_ID`. `<ssid4>` is the last 4 hex digits
  of that variable. The top-level session id is your id only when you are the
  main session agent.

  macOS / Linux (bash):

  ```bash
  printenv GROK_SESSION_ID
  ```

  Windows (PowerShell):

  ```powershell
  $env:GROK_SESSION_ID
  ```

- **Name and level.** Use `M<ssid4>-<NNN>-<mission-title>` from `../SKILL.md`
  "Naming conventions", where `<NNN>` is your own mission counter and the
  child's level is your level plus one. Do not insert your own mission number
  as an extra segment. Nesting depth is 5 below the session: a level-5 agent
  has no `Task` tool and cannot launch children (heading "Subagents").
- **Launch call.** Start a new delegate via `CallDynamicTool`:

  ```text
  CallDynamicTool
    namespace: cursor
    toolName: Task
    arguments:
      description: M<ssid4>-<NNN>-<mission-title>: <short title>
      prompt: <the delegation prompt>
      subagent_type: <the type the task needs>
      model: <the model the commander ordered for this launch>
      run_in_background: <true or false>
  ```

  Set `model` to the ordered slug, quote the order in the prompt, and instruct
  the delegate to pass the same slug on its own launches. This reference names
  no standing model. When resuming an existing agent with `resume`, omit
  `model` so the prior model stays intact. A background launch
  (`run_in_background: true`) returns as a notification after you end your
  turn. `Task` is always invoked through `CallDynamicTool` (`namespace:
  cursor`, `toolName: Task`), never as a bare tool name.

- **Hooks checking prompts.** On deployed setups, `delegation-duty-guard`
  (`~/.aitools/hooks/ait_hooks/hooks/delegation_duty_guard.py` via
  `~/.aitools/hooks/dispatch.py`; Windows `%USERPROFILE%\.aitools\hooks\...`)
  scores subagent launch prompts against all 10 `/delegate` elements plus
  `Skill overrides:` and ancestor-transcript advisories, and
  `workflow-delegation-guard`
  (`~/.aitools/hooks/legacy/workflow-delegation-guard.sh` via
  `~/.aitools/hooks/dispatch.py`) checks `Execute` `host.agent()` prompts in
  observe mode. Verify whether hooks are active (heading "Hooks in Grok
  Build") and always include every element.
- **Skills in the prompt.** Grok Build subagents receive no built-in skills
  list and no parent conversation (heading "Subagents"). When deployed,
  `subagent-skills-list-grok`
  (`~/.aitools/hooks/ait_hooks/hooks/subagent_skills_list.py` via
  `~/.aitools/hooks/dispatch.py`) attaches `[skills-list]` to the child's
  first `PostToolUse` result (so a child making no tool calls never sees it).
  List every required skill in the brief's `required-context`, `/delegate`
  first, with its `SKILL.md` path for direct `Read` (there is no `Skill`
  loader, so omit "if it will not load" phrasing). Pass that duty down every
  nested launch.
- **Parent transcript.** Include the parent's full transcript file path (and
  every ancestor transcript path on level >= 2 launches) in both the prompt
  and `provenance.chain_of_command` of the mission brief. Grok Build transcripts
  store `{role, message}` JSON objects without a top-level `"type"` field, so
  `~/.aitools/bin/read-session.py` returns zero exchanges on them. Query the
  JSONL directly with `jq` (never load whole) using the root-session layout
  (heading "Sessions and transcripts"):
  - `$AGENT_TRANSCRIPTS` =
    `$GROK_HOME/agent-host/projects/<encoded-workspace>/agent-transcripts/`
    (Windows:
    `%USERPROFILE%\.grok\agent-host\projects\<encoded-workspace>\agent-transcripts\`).
  - Root session transcript:
    `$AGENT_TRANSCRIPTS/<root-session-id>/<root-session-id>.jsonl`.
  - Subagent parent transcript:
    `$AGENT_TRANSCRIPTS/<root-session-id>/subagents/<parent-id>/<parent-id>.jsonl`.
  - Ignore the flat `agent-transcripts/<launcher-id>/subagents/<child-id>.jsonl`
    index printed by `Task`; pass the full file path above, never a directory.

  macOS / Linux (bash):

  ```bash
  jq -r 'select(.role=="user") | .message.content' "$GROK_HOME/agent-host/projects/<encoded-workspace>/agent-transcripts/<root-id>/<root-id>.jsonl"
  ```

  Windows (PowerShell):

  ```powershell
  jq -r 'select(.role=="user") | .message.content' "$env:USERPROFILE\.grok\agent-host\projects\<encoded-workspace>\agent-transcripts\<root-id>\<root-id>.jsonl"
  ```

- **Blockers and `WRITE_BLOCKED`.** Send immediate D-DEL9 blockers via
  `SendToAgent` with `agent_id: "parent"`, and record them again in the AAR.
  Keep the exact signal `WRITE_BLOCKED: <what> -- <exact denial text>` and do
  not retry the denied call.
- **Isolating `grok`, `agent`, and `cursor-agent` commands.** Any invocation
  of those binaries inside delegate work — including `inspect`, `--help`, and
  `--version` — writes state into its home directory and must run inside an
  isolated scratch directory `<iso>` (heading "Test isolation"). Never drop
  the command or rely on a read-only flag instead of isolating home.

  macOS / Linux (bash):

  ```bash
  env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=/usr/bin:/bin:/usr/sbin:/sbin <binary> <args>
  ```

  Windows (PowerShell — unverified on Windows):

  ```powershell
  pwsh -NoProfile -Command '$env:USERPROFILE="<iso>"; $env:HOME="<iso>"; $env:GROK_HOME="<iso>\.grok"; & <binary> <args>'
  ```

## Environment limits in Grok Build

Source of record: deployed `~/.aitools/reference/tool-ops-grok-build.md`
(`%USERPROFILE%\.aitools\reference\tool-ops-grok-build.md` on Windows),
headings named below.

- **Nesting depth:** 5 levels below the session; a level-5 agent lacks `Task`
  and cannot launch children (heading "Subagents").
- **Subagent context and rules:** no built-in skills list and no parent
  conversation (heading "Subagents"). Every `.claude/rules/*.md` loads whole
  without `paths:` filtering (heading "Context sources and switches"); keep
  `[compat.cursor]` off so `.cursor/rules/` never duplicates them.
- **CLI state isolation:** run `grok`, `agent`, and `cursor-agent` only with
  `HOME` and `GROK_HOME` pointed at `<iso>` inside scratch (heading "Test
  isolation").
- **Parent channel and transcripts:** `SendToAgent` (`agent_id: "parent"`) and
  root-session JSONL paths above (heading "Sessions and transcripts").
- **Shared `chrome-devtools` browser:** pass `pageId` on every call when
  parallel delegates share the browser.
