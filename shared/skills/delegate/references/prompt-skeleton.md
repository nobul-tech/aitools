# `/delegate` Reference: Prompt Skeleton

## Intent

### Purpose

Provide the copy-paste delegation prompt with every element, the
startup order, a brief reminder of always-on items, and per-harness
hand-back slots.

### Scope

The prompt skeleton only. Doctrine stays in `../SKILL.md`. Shipping
recipe stays in `shipping.md`.

### Audience

Every agent composing a delegation prompt at any nesting level.

Copy, fill every `<...>`, and delete harness lines that do not apply.

```markdown
# Mission <NAME>: <one-line objective>

**Intent**: **Purpose**: <what the delegate delivers>. **Scope**: <what is
covered>. NOT <exclusion>. **Audience**: <who consumes it>.

## Your identity
You are <NAME>, delegated by <delegating agent> (level <N>). <Parallel
missions and their scopes, so you do not overlap.>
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
Execute the brief `required-context` list in this order: <parentSid4>-RC001,
<parentSid4>-RC002, ... Continue truncated reads. Do not assume you inherited
these items. The brief holds the detailed list.
Critical rules restated: <rules this mission can break>.
Skill overrides: <skill>: <allowed behaviour>.

## Skills
`/delegate` is RC001. Give every delegate you launch this same startup
order and the same always-on reminder.

## Subagent-first and recursive pass-down
Follow `shared/rules/subagent-first.md`. Nested launches write a brief,
list RC ids in execution order, and pass this instruction verbatim.

## Conflicts (D-DEL6)
1) commander words, newest first; 2) this prompt and brief; 3) transcripts,
newest first; 4) harness artifacts (repo scope wins over user scope; this
harness wins over optional skill packs). Record each conflict in the AAR.

## Operational learning
- <item> (source: <file:line, command output, or decision ID>)
- Chain-of-command transcripts: search only; never load whole.
  Paths and readers: references/<harness>.md

## Scratch
Follow `/scratch`.

## Name prefix (D-DEL1)
Start every `*.md` file you create with `<mission name>-`.
A file that mirrors a repo path keeps the repo file name.

## WRITE_BLOCKED
If any write or tool call is denied, do not retry. Report at once
(`WRITE_BLOCKED: <what> -- <exact denial text>`). If a permission prompt
is waiting, report it at once. Record a deviation (cause `blocker`).
- Claude Code: `SendMessage` to the delegating agent.
- Grok Build: `SendToAgent` with `agent_id: "parent"`.
- Antigravity: `send_message` to `<PARENT_CONVERSATION_ID>`.

## Context
<unstructured context the delegate needs (D-DEL12)>

## Work
<numbered steps>

## Shipping (D-DEL4) -- code-change missions only
Follow `references/shipping.md`. Denied push or PR is `WRITE_BLOCKED`.

## Deliverable
`<mission name>-<name>.md`, and your final response: the AAR in
`/delegate` "Final response shape".
**Hand-back (MANDATORY on Antigravity):** send the complete AAR and any
D-DEL9 blocker reports via `send_message` to `<PARENT_CONVERSATION_ID>`.
```
