# `/delegate` Reference: Prompt Skeleton

## Intent

### Purpose

Provide a copy-paste delegation prompt covering all 10 `/delegate` elements,
brief RC-ID alignment, `modified_rules:` freshness, optional `pr_contract:`,
D-DEL6 precedence levels, `#269` contradiction guards, and per-harness
hand-back slots.

### Scope

The delegation prompt skeleton and fill-in contract only. Core doctrine stays
in `../SKILL.md`; shipping defaults stay in `shipping.md`; harness specifics
stay in `antigravity.md`, `claude-code.md`, and `grok-build.md`.

### Audience

Every agent composing a delegation prompt at any nesting level in any
repository.

## How to use this skeleton

1. Write the mission brief file first (`../SKILL.md` "Mission brief file") and
   put every detailed `required-context` file path in the brief — never
   duplicate the file list in the prompt.
2. Copy the fenced prompt below, replace every `<...>` slot, and delete lines
   for harnesses that do not apply.
3. Verify the three pre-launch traps before dispatching:
   - Never write `Skill overrides: none.` when `pr-ship` or
     `references/shipping.md` appears alongside a `PAUSE` or `NEVER merge`
     hold order; declare the shipping override explicitly.
   - For `level >= 2` launches, list your own transcript AND every ancestor
     transcript path up to the root session (all distinct normalized `.jsonl`
     paths).
   - Never direct a non-Cursor harness to read `~/.cursor/AGENTS.md`.

```markdown
# Mission <NAME>: <one-line objective>

## Intent

### Purpose

<what the delegate delivers>

### Scope

<what is covered and what is out of scope>

### Audience

<who consumes it>

## Your identity
You are <NAME>, delegated by <delegating agent> (level <N>). <Parallel
missions and disjoint file scopes so you do not overlap, or "No parallel
missions share this scope.">
<Grok Build: see references/grok-build.md for name, level, and ids.>
<Antigravity: parent Conversation ID is <PARENT_CONVERSATION_ID>.>

## Mission brief
Before any other work, read your mission brief in full, line by line:
<scratch-dir>/M<ssid4>-<NNN>-<mission-title>-brief.md
Then execute brief `required-context` in the order listed below.
Objectives (verbatim, each with its source; also in the brief):
1. <objective, verbatim> (source: <who gave it, where>)
When you delegate, write your delegates' objectives verbatim (D-DEL8, D-DEL10).

## Required context
Always-on: /delegate, named .md files, scoped rules, /scratch, skills front matter.
`modified_rules: none | <comma-separated paths from git diff --name-only origin/main..HEAD>`
Execute the brief `required-context` list in this order: <parentSid4>-RC001
through <parentSid4>-RC<NNN>. The brief holds the full paths — do not repeat
them here.
Check-Context-Before-Read: inspect active context first; skip re-reading rules
already injected verbatim unless listed in `modified_rules:` or performing a
base-commit review (treat 1-line `model_decision` stubs as NOT loaded; never
load `~/.cursor/AGENTS.md` on non-Cursor harnesses). Continue truncated reads
(`ByteOffset`/`StartLine` to EOF) strictly on `read in full` and
`read as system instructions` items — not on `develop understanding...` or
targeted line slices.
<Optional for read-only non-delegating leaves: Leaf Read-Only Option (b)
applies — load only un-injected project rules matching `paths:` and brief
task files.>
Critical rules restated: <only rules this mission can break>.
Skill overrides: <none | <skill>: <explicit override> — never write "none"
when pr-ship or references/shipping.md co-occurs with PAUSE or NEVER merge>.

## Skills
`/delegate` is RC001 (`read in full`). Give every delegate you launch this
same startup order, always-on reminder, `modified_rules:` line, and recursive
pass-down contract.

## Subagent-first and recursive pass-down
Follow user rule `subagent-first.md`. Nested launches write a brief, list RC
ids in execution order, carry all ancestor transcripts, and pass this
instruction verbatim. <Or, for a cohesive leaf batch: "Cohesive leaf batch —
do not spawn child delegates.">

## Conflicts (D-DEL6)
Four precedence levels: 1) commander words, newest first; 2) delegating agent
instructions, this prompt, and the mission brief, newest first; 3) session
and subagent transcripts, newest first; 4) harness artifacts (repo scope wins
over user scope; aitools wins over optional skill packs). Log every conflict
as `CONFLICT:` in AAR ambiguities.

## Operational learning
- <item> (source: <file, command output, or decision ID>)
- Chain-of-command transcripts (search only via harness reader; never load
  whole; paths and readers in `references/<harness>.md`; for level >= 2 list
  parent AND every ancestor up to root):
  - Parent (<parent-name>): <parent-transcript-path.jsonl>
  - <Level >= 2 only — Grandparent (<ancestor-name>): <ancestor-transcript-path.jsonl>>

## Scratch
Follow `/scratch`: use `<worktree-or-repo>/.scratch/session-<id>/`. Never
create or overwrite `.scratch/.current-session`. Never delete scratch files.

## Name prefix (D-DEL1)
Start every non-repo-mirrored `*.md` file you create with `<mission name>-`.
Files mirroring repo paths keep their repo file names.

## WRITE_BLOCKED
If any write or tool call is denied, do not retry. Report at once
(`WRITE_BLOCKED: <what> -- <exact denial text>`). If a permission prompt is
waiting, report it at once. Record a deviation (`cause: blocker`).
- Claude Code: `SendMessage` to the delegating agent.
- Grok Build: `SendToAgent` with `agent_id: "parent"`.
- Antigravity: `send_message` to `<PARENT_CONVERSATION_ID>`.

## Context
<unstructured context the delegate needs (D-DEL12)>

## Work
<numbered steps>

## Shipping (D-DEL4) -- code-change missions only
`pr_contract: <repo PR skill, AGENTS.md section, or none (use references/shipping.md defaults)>`
Follow the repository's `pr_contract` first; fall back to
`references/shipping.md` for anything the repo does not define. Denied push
or PR is `WRITE_BLOCKED`.

## Deliverable
`<mission name>-<name>.md` (or named repo files), plus your final response:
the AAR in `/delegate` "Final response shape". Include `Transcript spot-checks`
(per-child steps, compactions / first-checkpoint ratio, duplicate reads,
uncontinued partials, truncated shell spills, and remediations) whenever you
launched child delegates.
**Hand-back (MANDATORY on Antigravity):** send the complete AAR and any
D-DEL9 blocker reports via `send_message` to `<PARENT_CONVERSATION_ID>`.
```
