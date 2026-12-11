## Delegation Duty

**Intent**: **Purpose**: Make the `/delegate` skill mandatory for every
delegation, at every level: the Session Commander and every delegate load it
before launching any subagent or workflow, and every delegation prompt tells the
delegate to read all user- and project-scope rules and CLAUDE.md files and to
load `/delegate` itself, so the duty recurses to every delegate's delegates.
Record the delegation decisions. **Scope**: The decisions table, the trigger
directive (when `/delegate` must be loaded), the three things every
delegation prompt must make the delegate do, the skills-list hook and Option (b)
reconciliation (D-DEL15), what the delegate owes back, and detection. NOT how
to write the prompt, the delegation elements' detail, shipping, standing orders,
environment limits or verification (all in the `/delegate` skill, the single
body of delegation practice). NOT handoff production (`/handoff` skill).
**Audience**: Every agent that launches a delegate or receives a delegation
prompt, in any repo, on any platform and in any environment.

### Decisions

| ID | Decision | Date | By |
|----|----------|------|----|
| D-DEL1 | Delegation duty includes asking every delegate to write any `*.md` file with its name as a prefix (e.g. `S2-report.md`), on all platforms and in all environments | 2026-10-05 | commander |
| D-DEL2 | A delegation rule exists (this file) | 2026-10-05 | commander |
| D-DEL3 | A delegation skill exists (`/delegate`) | 2026-10-05 | commander |
| D-DEL4 | A delegate that produces a code change owns shipping it: it pushes its own branch and opens the PR itself. It does not hand the push back to the delegating agent or wait on the user | 2026-10-21 | commander |
| D-DEL5 | Delegates and agents write their documents and changes as versions (v1.0, v1.1, ...) in their final location, never as "drafts". Protected files are written as a version and committed; the commander reviews the diff after (review-after). His approval of the text after the fact replaces the pre-write draft gate. Outward-facing or destructive actions (merging, tagging, deleting, publishing) still need his explicit order or confirmation | 2026-10-26 | commander |
| D-DEL6 | Conflicting instructions are resolved in priority order: 1) the commander's own words, newest first (recent session transcripts, and the rules, standing orders and decision records that record his words); 2) the delegation prompt and briefing; 3) session and subagent transcripts, newest first; 4) harness artifacts (rules, skills, CLAUDE.md files, reference files and hooks — repo scope wins over user scope). A prompt cannot loosen a rule unless it quotes the commander. A mandated skill or rule is never dropped silently | 2026-10-26 | commander |
| D-DEL7 | The `/delegate` skill is the single body of delegation practice (the shared mission packet is merged into it); this rule holds only the decisions and the trigger, and never duplicates the skill. `/delegate` is loaded before every Agent tool call and every workflow, by every agent at every level | 2026-10-26 | commander |
| D-DEL8 | The delegating agent writes the delegate's mission objectives verbatim and explicitly in the delegation prompt, so the mission is in the delegate's context. The duty is recursive: a delegate that delegates does the same for each of its delegates, through the whole chain of command | 2026-11-15 | commander |
| D-DEL9 | A delegate reports a blocker (something that stops it from accomplishing an objective) to its delegating agent as soon as it finds it, with a recommended course of action; it does not hold it for its final report, where it records it again. This is a standing duty of every delegate on every mission; a mission brief does not restate it | 2026-11-15 | commander |
| D-DEL10 | The delegating agent writes a mission brief file for every delegate (issue #180 schema): `<session scratch dir>/<sid4>_<mission name>-brief.md`, where the session scratch dir is the top-level session's `.scratch/session-<session id>/` and `<sid4>` is the last four hex digits of the top-level session id. The delegation prompt gives the brief's path and the explicit instruction to read it in full, line by line, before any other work. The naming convention is in `/delegate` "Mission brief file" | 2026-11-15 | commander |
| D-DEL11 | A delegate's final report is its after action review (AAR, issue #180 schema). The free-text report lines fold into its nodes: a denied write or other blocker is a deviation, a `CONFLICT:` line an ambiguity, an `INCIDENT:` marker an observation, PR URLs and files an objective's deliverables | 2026-11-15 | commander |
| D-DEL12 | Only structured content goes in the mission brief. Anything unstructured, such as facts or background, goes in the body of the delegation prompt, outside the brief | 2026-11-15 | commander |
| D-DEL13 | Every delegate loads `/delegate` at start, before any other work, so the standing duties (conflict priority, `WRITE_BLOCKED`, reporting blockers at once, objectives verbatim down the chain) reach it from the skill and this rule; a mission brief does not restate them | 2026-11-15 | session agent dbd05b0c, review after (D-DEL5) |
| D-DEL14 | When a mission stops short or its outcome is ambiguous or vague, the delegating agent brings clarity and does not assume: it reads the delegate's transcript directly or launches a mission to find out, then takes the appropriate action, and applies the prompt-turn checklist when it thinks it is done. Commander: "the delegating agents duty is to bring clarity and not assume, by reading transcript directly or launching mission, then take appropriate action ad always applly per prompt turn when it thinks its done." Practice: `/delegate` "When a mission stops short or its outcome is unclear" | 2026-12-08 | commander |
| D-DEL15 | Every delegate gets the list of available skills from a hook that gathers it at run time by iterating the skill directories; this rule names the hook and what it does, and tells a delegate that received no list to gather it from the harness, user and repo skill directories. Commander (GB-5, plans/grok-build-context-management.md): "hook that computes and gathers the skills list dynamically through iteration.  rule should mention hook and what it does and if nothing was injected ask agent to gather skills list into context by giving it path of harness and repo skills directories" | 2026-12-10 | commander |

### Governing principle

A delegate starts with none of the delegating agent's conversation, and what
the harness gives it varies by launch path (Claude Code `Agent` / `Workflow`
`agent()`, Grok Build `Task` / `Execute` `host.agent()`, Antigravity
`invoke_subagent` / `run_workflow` / `swarm`, built-in or tool-restricted
types such as Explore, Plan, `research` or `browser`, background and cloud
sessions). Everything it needs must be in its delegation prompt. The
delegating agent stays accountable for the delegate's output. The duty is
recursive: a delegate that delegates bears it toward its own delegates.

### Trigger directive: load /delegate (MUST)

Load the `/delegate` skill (Claude Code: `Skill` tool, `skill: "delegate"`;
Grok Build, Antigravity, and harnesses without a skill loader: read `SKILL.md`
in full via `Read` / `read_file`) BEFORE:

- **every subagent launch** (`Agent` in Claude Code, `Task` in Grok Build,
  `invoke_subagent` or `swarm` in Antigravity), of any agent type
  (general-purpose, Explore, Plan, claude-code-guide, `self`, `research`,
  `browser`, custom agents), foreground or background;
- **every workflow or script-orchestrated agent launch** (`Workflow` in Claude
  Code, `Execute` in Grok Build, `run_workflow` in Antigravity), and before
  writing any workflow script: each `agent()` or `host.agent()` prompt in the
  script is a delegation prompt;
- starting a parallel, background or cloud session, or writing a mission
  brief or pre-positioned prompt for one;
- relying on what a delegate returned (the skill's verification steps);
- acting on a mission that stopped before its report, or whose outcome is
  vague (D-DEL14).

Load it up front: at session start, before the first delegation, and again
after a context compaction. Also load it when the `delegation-duty-guard`
hook prints a reminder, when planning a delegation chain, and when the user
says `/delegate`. A Session Commander that launches a delegate without having
loaded `/delegate` in the current context has broken this rule.

### What every delegation prompt makes the delegate do

Every delegation prompt (`Agent` / `Task` / `invoke_subagent` / `swarm`
prompt, `Workflow` `agent()` / `Execute` `host.agent()` / `run_workflow`
prompt, session brief) carries the delegation elements in the `/delegate`
skill (identity; rules and CLAUDE.md files; skills, `/delegate` first;
operational learning; parent session reader; conflict priority;
`WRITE_BLOCKED`; access; name prefix; mission brief) and the 4-part read-list
contract in `delegation-read-list.md`. Three of them carry the recursion and
are never left out:

1. **Read every rule and CLAUDE.md file**: an explicit instruction to read in
   full (continuing on truncated reads with `offset`/`limit` or
   `ByteOffset` + `StartLine`/`EndLine`), before other work, every user-scope
   and project-scope CLAUDE.md and rule (`~/.claude/CLAUDE.md`, every
   `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, every `<repo>/.claude/rules/*.md`,
   excluding `*.bak.*`), listed by absolute path. Never assume the delegate
   inherited them.
2. **Load `/delegate`**: an explicit instruction to load the `/delegate`
   skill at start, before any other work (D-DEL13), and in any case before
   launching any delegate of its own.
3. **Pass it on**: an explicit instruction to give every one of its delegates
   the same two instructions and this one, so the duty reaches every level.

### Skills list for delegates (D-DEL15)

When a subagent starts, the aitools hook
`shared/hooks/ait_hooks/hooks/subagent_skills_list.py` (invoked via
`shared/hooks/dispatch.py`, strictly child-scoped — never on parent
`PreToolUse`) iterates the skill directories listed below (including
Antigravity `~/.gemini/` roots), reads each `SKILL.md` frontmatter, and
adds a block that starts with `[skills-list]` to the subagent's context:
each skill's name, its description (cut to fit a 9,000-character budget)
and the directory that holds its `SKILL.md`. The list says what exists;
the delegation prompt still names every skill the delegate must load,
with its `SKILL.md` path (element 3 of the `/delegate` skill).

Grok Build gives a subagent's model nothing a SubagentStart hook prints
(measured 2026-12-10, grok 2.0.15), so the same module also runs on
`PostToolUse` (`post_tool_use`): in a Grok Build subagent it adds the
block to the result of the subagent's first tool call, once per subagent
(atomic `O_EXCL` marker). A subagent that makes no tool call gets no
block. Claude Code delivers the `SubagentStart` (`subagent_start`) block
before the subagent's first model request (and also gives subagents its
own skills listing, without the `SKILL.md` paths). In Antigravity,
`subagent_skills_list.py` is registered on `PreInvocation` (`pre_model`,
`invocation_num == 0`) with `antigravity_enabled: false` in
`shared/hooks/hooks-manifest.json` until a live canary confirms child
firing, so no `[skills-list]` hook block is injected there yet.

**Option (b) reconciliation (RFI `1d6c-6`):** A parent-supplied Option (b)
compact skills list passed in the delegation prompt per
`delegation-read-list.md` **satisfies D-DEL15**. When your prompt supplies
that compact skills list (names, triggers, and absolute `SKILL.md` paths), do
NOT re-run the manual directory scan below unless your mission is a harness
audit or needs skills from a directory not covered by the supplied list.

If your context has neither a `[skills-list]` block nor a parent-supplied
Option (b) compact skills list (the hook is not deployed, the harness did not
deliver it, or it failed): gather the list yourself before other work. In each
of these directories that exists, list the `SKILL.md` files one to three levels
down, read the `name` and `description` in each file's frontmatter, and read
the `SKILL.md` of every skill your task needs:

- Repo skills: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
  `<repo>/.cursor/skills/`, `<repo>/.agents/skills/`
- Harness skills (aitools and superpowers): `~/.aitools/skills/`,
  `~/repos/superpowers/skills/` (when installed)
- User skills: `~/.claude/skills/`, `~/.cursor/skills/`, `~/.grok/skills/`,
  `~/.grok/bundled/skills/`, `~/.gemini/config/skills/`

On Windows the user and harness directories are under `%USERPROFILE%\`
(for example `%USERPROFILE%\.aitools\skills\` and
`%USERPROFILE%\.gemini\config\skills\`). A `[skills-list]` block that says
the hook could not build the list names the directories that exist: gather the
list from those.

### What the delegate owes back

What the skill lists ("The delegate owes back"): its after action review
(AAR, D-DEL11) as its final report, with a denied write recorded as a
deviation and reported at once (D-DEL9), each `CONFLICT:` as an ambiguity
resolved by D-DEL6, each `INCIDENT:` marker as an observation, and its PR
URLs and files as deliverables; output at the designated path with
name-prefixed Markdown (D-DEL1), scope adherence, cited sources, versions
not drafts (D-DEL5), and for a code change its pushed branch and PR URL
(D-DEL4).

**Hand-back channel on non-relaying harnesses (MUST):** On harnesses where a
delegate's final plain-text response is NOT relayed to the caller (such as
Antigravity), the delegate MUST send its AAR and every immediate blocker
report (D-DEL9, `WRITE_BLOCKED`) through the harness messaging tool
(`send_message` to the parent's `Conversation ID` in Antigravity;
`SendToAgent` with `agent_id: "parent"` for immediate blockers in Grok Build).

### Detection

Two aitools hooks invoked via `shared/hooks/dispatch.py` remind the caller
to load `/delegate` and check the eight hook-checked elements, in observe
mode: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` (PreToolUse
on the `subagent` capability — Claude Code `Agent|Task`, Antigravity
`invoke_subagent`, Cursor `Task`, Grok Build `spawn_subagent`, Codex
`Agent`) checks the delegation prompt, and
`shared/hooks/legacy/workflow-delegation-guard.sh` (`runner: "subprocess"`
via `shared/hooks/dispatch.py`, PreToolUse on `Workflow|Execute` in Claude
Code and Grok Build) checks each `agent()` prompt in the workflow script
and each `host.agent()` prompt in an Execute cell. Where hooks are not yet
deployed or run in `observe` mode (including Antigravity pending live
canary verification and observe-to-enforce graduation, cloud agents, and
manually started sessions), agents self-enforce active guards
(`standing-order-guard`, `delegation-duty-guard`, `glossary-skill-guard`,
`sh-file-fixup`) and rely on this rule and `/delegate`.

### Cross-references

- Everything about writing, shipping and verifying delegations: `/delegate`
  skill (core `SKILL.md` and `references/*.md`)
- Mandatory delegation read list, Option (b) contract, and superpowers
  precedence: aitools `shared/rules/delegation-read-list.md`
- Subagent-first execution default: aitools `shared/rules/subagent-first.md`
- Handoffs: `/handoff` skill (written by the session agent itself and
  printed in the terminal, with no delegates and no artifacts unless the
  commander asks; tested on Claude Code, other harnesses not yet tested)
- Harness limits behind the elements (Claude Code, Grok Build, Antigravity):
  `/tool-ops` skill, aitools `reference/tool-ops-claude-code.md`,
  `reference/tool-ops-grok-build.md`, and `reference/tool-ops-antigravity.md`
  (the `/aitool-ops` card is retired)
- Mission monitoring: `/mission-control` skill
- Delegation & skills-list hooks: aitools `shared/hooks/dispatch.py`,
  `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`,
  `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`, and
  `shared/hooks/legacy/workflow-delegation-guard.sh` (registered in
  `shared/hooks/hooks-manifest.json`)
- Governed terms (delegate, delegating agent, delegation duty): `/glossary`
  skill (aitools repo)
