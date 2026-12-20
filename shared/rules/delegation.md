## Delegation Duty

**Intent**: **Purpose**: Make `/delegate` mandatory at every delegation level:
the Session Commander and every delegate load it before any subagent or workflow
launch, and every delegation prompt tells the delegate to execute brief
`required-context` and to load `/delegate`, so the duty recurses. Record the
delegation decisions. **Scope**: Decisions table; trigger
(when `/delegate` must load); three instructions every prompt must give;
D-DEL15 gather-yourself fallback and Option (b) reconciliation; what the
delegate owes back; detection duty.

### Decisions

| ID | Decision | Date | By |
| ---- | ---------- | ------ | ---- |
| D-DEL1 | Delegation duty includes asking every delegate to write any `*.md` file with its name as a prefix (e.g. `M03af-001-report.md`), on all platforms and in all environments | 2026-10-05 | commander |
| D-DEL2 | A delegation rule exists (this file) | 2026-10-05 | commander |
| D-DEL3 | A delegation skill exists (`/delegate`) | 2026-10-05 | commander |
| D-DEL4 | A delegate that produces a code change owns shipping it: it pushes its own branch and opens the PR. It does not hand the push back to the delegating agent or wait on the user | 2026-10-21 | commander |
| D-DEL5 | Delegates and agents write documents and changes as versions (v1.0, v1.1, ...) in their final location, never as "drafts". Protected files are written as a version and committed; the commander reviews the diff after (review-after). His after-the-fact approval of the text replaces the pre-write draft gate. Outward-facing or destructive actions (merging, tagging, deleting, publishing) still need his explicit order or confirmation | 2026-10-26 | commander |
| D-DEL6 | Conflicting instructions resolve in order: 1) the commander's own words, newest first (recent session transcripts, and the rules, standing orders, and decision records that record his words); 2) the delegation prompt and briefing; 3) session and subagent transcripts, newest first; 4) harness artifacts (rules, skills, CLAUDE.md files, reference files, and hooks — repo scope wins over user scope). A prompt cannot loosen a rule unless it quotes the commander. Never drop a mandated skill or rule silently | 2026-10-26 | commander |
| D-DEL7 | `/delegate` is the single body of delegation practice (the shared mission packet is merged into it). This rule holds only the decisions and the trigger, and never duplicates the skill. Every agent at every level loads `/delegate` before every Agent tool call and every workflow | 2026-10-26 | commander |
| D-DEL8 | The delegating agent writes the delegate's mission objectives verbatim and explicitly in the delegation prompt, so the mission is in the delegate's context. Recursively: a delegate that delegates does the same for each of its delegates, through the whole chain of command | 2026-11-15 | commander |
| D-DEL9 | A delegate reports a blocker (something that stops it from accomplishing an objective) to its delegating agent as soon as it finds it, with a recommended course of action. It does not hold it for the final report, where it records it again. Standing duty of every delegate on every mission; a mission brief does not restate it | 2026-11-15 | commander |
| D-DEL10 | The delegating agent writes a mission brief file for every delegate (issue #180 schema). Place it with `/scratch` in `<scratch-dir>` as `M<ssid4>-<NNN>-<mission-title>-brief.md`. The prompt gives the brief's path and the explicit instruction to read it in full, line by line, before any other work. Naming: `/delegate` "Mission brief file" | 2026-11-15 | commander |
| D-DEL11 | A delegate's final report is its after action review (AAR, issue #180 schema). Free-text lines fold into its nodes: denied write or other blocker → deviation; `CONFLICT:` → ambiguity; `INCIDENT:` → observation; PR URLs and files → an objective's deliverables | 2026-11-15 | commander |
| D-DEL12 | Only structured content goes in the mission brief. Unstructured content, such as facts or background, goes in the body of the delegation prompt, outside the brief | 2026-11-15 | commander |
| D-DEL13 | Every delegate loads `/delegate` at start, before any other work, so standing duties (conflict priority, `WRITE_BLOCKED`, reporting blockers at once, objectives verbatim down the chain) reach it from the skill and this rule. A mission brief does not restate them | 2026-11-15 | session agent dbd05b0c, review after (D-DEL5) |
| D-DEL14 | When a mission stops short or its outcome is ambiguous or vague, the delegating agent brings clarity and does not assume: it reads the delegate's transcript directly or launches a mission to find out, then takes the appropriate action, and applies the prompt-turn checklist when it thinks it is done. Commander: "the delegating agents duty is to bring clarity and not assume, by reading transcript directly or launching mission, then take appropriate action ad always applly per prompt turn when it thinks its done." Practice: `/delegate` "When a mission stops short or its outcome is unclear" | 2026-12-08 | commander |
| D-DEL15 | Every delegate gets the available-skills list from a hook that gathers it at run time by iterating skill directories. This rule names the hook and what it does, and tells a delegate that received no list to gather it from harness, user, and repo skill directories. Commander (GB-5, plans/grok-build-context-management.md): "hook that computes and gathers the skills list dynamically through iteration.  rule should mention hook and what it does and if nothing was injected ask agent to gather skills list into context by giving it path of harness and repo skills directories" | 2026-12-10 | commander |
| RFI 1d6c-5 | Treat superpowers skills as available when installed; use `writing-skills` and `writing-plans` for rules, skills, briefs, and plans; on any conflict, this harness wins, delegation conflicts first | 2026-12-10 | commander |
| RFI 1d6c-6 | Default routine delegates to Option (b) read depth: `/delegate`, user-scope and repo-scope `CLAUDE.md`/`AGENTS.md`/`GEMINI.md`, user-scope and repo-scope rules, `/scratch`, and task skills; compact skills front matter for remaining skills, hooks, and optional packs. Harness-audit missions read every skill and hook file | 2026-12-10 | commander |

### Governing principle

A delegate starts with none of the delegating agent's conversation. Harness
context varies by launch path: Claude Code `Agent` / `Workflow` `agent()`;
Grok Build `Task` / `Execute` `host.agent()`; Antigravity `invoke_subagent` /
`run_workflow` / `swarm`; built-in or tool-restricted types (Explore, Plan,
`research`, `browser`); background and cloud sessions. Everything it needs
must be in its delegation prompt. The delegating agent stays accountable for
the delegate's output. Recursively, a delegate that delegates bears this duty
toward its own delegates.

### Trigger directive: load /delegate (MUST)

Load `/delegate` (Claude Code: `Skill` tool, `skill: "delegate"`; Grok Build,
Antigravity, and harnesses without a skill loader: read `SKILL.md` in full via
`Read` / `read_file`) BEFORE:

- **every subagent launch** (`Agent` in Claude Code, `Task` in Grok Build,
  `invoke_subagent` or `swarm` in Antigravity), of any agent type
  (general-purpose, Explore, Plan, claude-code-guide, `self`, `research`,
  `browser`, custom agents), foreground or background;
- **every workflow or script-orchestrated agent launch** (`Workflow` in Claude
  Code, `Execute` in Grok Build, `run_workflow` in Antigravity), and before
  writing any workflow script: each `agent()` or `host.agent()` prompt in the
  script is a delegation prompt;
- starting a parallel, background, or cloud session, or writing a mission
  brief or pre-positioned prompt for one;
- relying on what a delegate returned (the skill's verification steps);
- acting on a mission that stopped before its report, or whose outcome is
  vague (D-DEL14).

Load it up front: at session start, before the first delegation, and again
after a context compaction. Also load it when the `delegation-duty-guard`
hook prints a reminder, when planning a delegation chain, and when the user
says `/delegate`. A Session Commander that launches a delegate without
having loaded `/delegate` in the current context has broken this rule.

### What every delegation prompt makes the delegate do

Every delegation prompt (`Agent` / `Task` / `invoke_subagent` / `swarm`,
`Workflow` `agent()` / `Execute` `host.agent()` / `run_workflow`, session
brief) carries the `/delegate` elements (identity; required context;
`/delegate` first; operational learning; parent session reader;
conflict priority; `WRITE_BLOCKED`; name prefix; mission brief; scratch).
Never omit:

1. **Execute required context**: read the brief first, then the brief
   `required-context` list in the order the prompt states. Always include
   `/delegate` as RC001 (`read in full`), user-scope and repo-scope
   `CLAUDE.md`, `AGENTS.md`, and `GEMINI.md` (named, not pathed),
   user-scope and repo-scope rules (scope plus home- or repo-relative base
   directories only), `/scratch` (`read in full`), and skills front matter
   (`read frontmatter only`). Continue truncated reads. Never assume the
   delegate inherited them.
2. **Load `/delegate`**: RC001 is `/delegate`, `read in full` (D-DEL13),
   after the brief and before the remaining required-context items, and
   before launching any delegate of its own.
3. **Pass it on**: explicit instruction to give every one of its delegates
   the same two instructions and this one, so the duty reaches every level.

### Skills list for delegates (D-DEL15)

The `subagent-skills-list` hook gathers the available-skills list at run
time and injects a `[skills-list]` block. The list says what exists. The
delegation prompt still names every skill the delegate must load, with its
`SKILL.md` path (`/delegate` element 3). Hook events, roots, budgets, and
per-harness delivery: `reference/delegation-reference.md`.

**Option (b) reconciliation (RFI `1d6c-6`):** A parent-supplied compact
skills list in brief `required-context`, marked `read frontmatter only`,
**satisfies D-DEL15**. When that list is present (names, triggers, repo- or
user-relative `SKILL.md` paths, or absolute paths outside those trees), do
not re-run the manual directory scan below unless the
mission is a harness audit or needs skills from a directory the list does
not cover.

If your context has neither a `[skills-list]` block nor a parent-supplied
Option (b) compact skills list (hook not deployed, not delivered, or failed),
gather the list yourself before other work. In each existing directory below,
list `SKILL.md` files one to three levels down, read `name` and `description`
in each frontmatter, and read the `SKILL.md` of every skill the task needs:

- Repo skills: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
  `<repo>/.cursor/skills/`, `<repo>/.agents/skills/`
- Harness skills (aitools and superpowers): `~/.aitools/skills/`,
  `~/repos/superpowers/skills/` (when installed)
- User skills: `~/.claude/skills/`, `~/.cursor/skills/`, `~/.grok/skills/`,
  `~/.grok/bundled/skills/`, `~/.gemini/config/skills/`

On Windows the user and harness directories are under `%USERPROFILE%\`
(for example `%USERPROFILE%\.aitools\skills\` and
`%USERPROFILE%\.gemini\config\skills\`). A `[skills-list]` block that says
the hook could not build the list names the directories that exist: gather
the list from those.

### What the delegate owes back

What `/delegate` lists ("The delegate owes back"): AAR (D-DEL11) as the final
report; denied write recorded as a deviation and reported at once (D-DEL9);
each `CONFLICT:` an ambiguity resolved by D-DEL6; each `INCIDENT:` an
observation; PR URLs and files as deliverables; output at the designated path
with name-prefixed Markdown (D-DEL1); scope adherence; cited sources; versions
not drafts (D-DEL5); for a code change, pushed branch and PR URL (D-DEL4).

**Hand-back channel on non-relaying harnesses (MUST):** Where the final
plain-text response is not relayed (such as Antigravity), the delegate MUST
send its AAR and every immediate blocker report (D-DEL9, `WRITE_BLOCKED`) via
the harness messaging tool (`send_message` to the parent's `Conversation ID`
in Antigravity; `SendToAgent` with `agent_id: "parent"` for immediate blockers
in Grok Build).

### Detection

`delegation-duty-guard` and `workflow-delegation-guard` remind the caller to
load `/delegate` and check the eight hook-checked elements. Matchers, events,
modes, and scripts: `reference/delegation-reference.md`. Where hooks are not
yet deployed or run in `observe` mode (including Antigravity pending live
canary verification and observe-to-enforce graduation, cloud agents, and
manually started sessions), agents self-enforce the active guards
(`standing-order-guard`, `delegation-duty-guard`, `glossary-skill-guard`,
`sh-file-fixup`) and rely on this rule and `/delegate`.

### Cross-references

- Writing, shipping, and verifying delegations: `/delegate` (core `SKILL.md`
  and `references/*.md`)
- Required context, Option (b), and superpowers precedence: `/delegate`
  "required-context"; decisions RFI `1d6c-5` and RFI `1d6c-6`
- Subagent-first execution: aitools `shared/rules/subagent-first.md`
- Handoffs: `/handoff` (written by the session agent itself and printed in
  the terminal, with no delegates and no artifacts unless the commander asks;
  tested on Claude Code, other harnesses not yet tested)
- Harness limits behind the elements (Claude Code, Grok Build, Antigravity):
  `/tool-ops`; aitools `reference/tool-ops-claude-code.md`,
  `reference/tool-ops-grok-build.md`, `reference/tool-ops-antigravity.md`
  (`/aitool-ops` is retired)
- Mission monitoring: `/mission-control`
- Delegation artifacts, hook mechanics, and inventory: aitools
  `reference/delegation-reference.md`
- Governed terms (delegate, delegating agent, delegation duty): `/glossary`
  (aitools repo)
