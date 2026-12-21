# `/delegate` Reference: Grok Build Specifics and Environment Limits

**Intent**: **Purpose**: Hold the Grok Build-specific delegation mechanics,
`Task` launch format, transcript paths, isolation wrapper, and environment
limits moved out of `shared/skills/delegate/SKILL.md` for progressive
disclosure. **Scope**: Grok Build (agent CLI / former Cursor CLI) delegation
forms, launch arguments, skills passing, parent transcript forms, messaging,
isolation commands, and verified limits. NOT core harness-neutral delegation
doctrine (`../SKILL.md`). NOT Claude Code (`claude-code.md`), Antigravity
(`antigravity.md`), aitools repo rules (`aitools-repo.md`), or the prompt
skeleton (`prompt-skeleton.md`). **Audience**: Agents delegating or running as
delegates in Grok Build.

Load this file alongside `SKILL.md` whenever your active harness is **Grok Build**
(the agent CLI; also called the Cursor CLI). Also read user-scope rules in
`~/.cursor/rules/` and repo-scope rules in `.cursor/rules/` when those
directories exist. Verified agent-host 2.0.15,
2026-12-10, macOS. Not verified on Windows or Linux. The facts are in aitools
`~/.aitools/reference/tool-ops-grok-build.md`. This reference states what the launch and
the prompt contain, and names the heading; it does not restate the reference.

## Grok Build specifics

- **Your id.** `$GROK_SESSION_ID`. Read it with `printenv GROK_SESSION_ID`.
  `<ssid4>` is the last 4 hex digits of that value. The top-level session
  id is your id only when you are the session agent.
- **Name and level.** The name is `M<ssid4>-<NNN>-<mission-title>` from `SKILL.md`
  "Naming conventions". `<NNN>` is your own mission counter. The delegate's level
  is your level plus one. Do not insert your own mission number as an extra
  segment. Keep `M<last 4 hex of your own $GROK_SESSION_ID>-<NNN>-<mission-title>`.
  Depth is 5 below the session: a level-5 agent has no `Task` tool and does not
  launch. Heading "Subagents".
- **Launch call.** A new delegate is this call:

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

  `model` is that ordered slug. The prompt quotes the order and tells the
  delegate to set the same argument on every new launch of its own. This skill
  names no standing model. A `resume` of an existing agent id does not pass
  `model` (the prior model is kept); set `resume` only when continuing that
  agent. A background launch (`run_in_background` true) completes as a
  notification after you end your turn. `Task` is not a bare tool name: the
  call is `CallDynamicTool`, namespace `cursor`, toolName `Task`. In Grok Build,
  `delegation-duty-guard` (`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`
  via `shared/hooks/dispatch.py`) checks subagent launch prompts and
  `workflow-delegation-guard` (`shared/hooks/legacy/workflow-delegation-guard.sh`
  via `shared/hooks/dispatch.py`) checks `Execute` `host.agent()` prompts (in
  observe mode once deployed; verify whether hooks are active in your
  environment, heading "Hooks in Grok Build"), so the prompt always carries
  every element.
- **Skills in the prompt.** The delegate gets no built-in skills list and no
  parent conversation (heading "Subagents"). On deployed setups,
  `subagent-skills-list-grok` (`shared/hooks/ait_hooks/hooks/subagent_skills_list.py`
  via `shared/hooks/dispatch.py`) injects `[skills-list]` on the subagent's
  first `PostToolUse` (a subagent that makes no tool call gets no block; user
  rule `delegation.md` D-DEL15). The prompt still lists every skill the delegate
  loads, `/delegate` first, each as its name and a repo- or user-relative
  `SKILL.md` path, or an absolute path if the file is outside those trees.
  The delegate `Read`s that file. There is no loader, so "if it
  will not load" is not a Grok Build line. Pass the same list, with paths, to
  every delegate it launches.
- **Parent transcript.** Write the parent's file path in full in both element 5
  of the prompt and `provenance.chain_of_command` of the mission brief. Grok
  Build JSONL uses `{"role":"user"|"assistant","message":{"content":[...]}}`
  with no top-level `"type"` key, so `read-session.py` and
  `read-session-full.py` currently return no exchanges on Grok Build
  transcripts (verified 2026-12-10). Until a Grok Build reader ships, search
  the JSONL with `jq` or a short Python/Perl script (never loading it whole),
  using the root-session form:
  - `$AGENT_TRANSCRIPTS` is
    `$GROK_HOME/agent-host/projects/<encoded workspace>/agent-transcripts/`.
  - When the parent is the session, the file is
    `$AGENT_TRANSCRIPTS/<root session id>/<root session id>.jsonl`.
  - When the parent is a subagent, the file is
    `$AGENT_TRANSCRIPTS/<root session id>/subagents/<parent id>/<parent id>.jsonl`.
  - The `Task` launch result prints the flat file
    `agent-transcripts/<launcher id>/subagents/<child id>.jsonl`. That file is
    the child's index, not the parent's transcript. A directory is not the
    path. Heading "Sessions and transcripts".
- **Blockers and `WRITE_BLOCKED`.** `SendToAgent` with `agent_id` `parent`, at
  once, and again in the report (D-DEL9, D-DEL11). The signal stays
  `WRITE_BLOCKED: <what> -- <exact denial text>`. Do not retry the denied call
  in another form.
- **`grok`, `agent`, and `cursor-agent`.** Any of those commands in the
  delegate's work MUST use this isolation wrapper, with `<iso>` inside the
  delegate's scratch:

```bash
env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=/usr/bin:/bin:/usr/sbin:/sbin <binary> <args>
```

  The command still runs. `inspect`, `--help`, and `--version` are included.
  App commands write state into their home. A read-only flag is not this form.
  Dropping the command is not this form. Heading "Test isolation".
- **Rules.** Grok Build loads every `.claude/rules` `*.md` file whole. `paths:`
  does not scope that load. The Claude Code `paths:` lazy-load sentence in
  `claude-code.md` does not apply to Grok Build. Heading "Context sources and
  switches".

## Environment limits in Grok Build

Source of record: aitools `~/.aitools/reference/tool-ops-grok-build.md` (headings named
below).

- **Grok Build nesting.** 5 levels below the session. A level-5 agent has no
  `Task` tool and does not launch (heading "Subagents"; launch form above).
  Not Claude Code's depth-3 cap.
- **Grok Build subagent context.** No built-in skills list and no parent
  conversation (heading "Subagents"). Every `.claude/rules` `*.md` loads whole;
  `paths:` does not scope it (heading "Context sources and switches").
- **Grok Build `grok` / `agent` / `cursor-agent`.** Only under
  `env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=/usr/bin:/bin:/usr/sbin:/sbin`
  with `<iso>` in the delegate's scratch (heading "Test isolation"). Not Claude
  Code's worktree `HOME` bullet.
- **Grok Build parent channel.** `SendToAgent` with `agent_id` `parent`. The
  parent transcript uses the root-session form above (heading "Sessions and
  transcripts").
- **Shared chrome-devtools browser.** Pass `pageId` on every call when parallel
  delegates share the browser.
