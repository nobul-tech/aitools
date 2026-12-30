---
name: handoff
description: "Use when the commander says /handoff or asks for a
  checkpoint; when ending a session, switching machines, preparing to
  /compact, or when the next session needs a map of running work,
  decisions, open threads, or active delegates — even if the user did
  not say /handoff."
---

# Handoff

## Intent

### Purpose

Equip the session agent to write a self-contained handoff and print it
in full in the terminal so the accepting session can continue without
re-discovering decisions, work in flight, open threads, exclusions,
transcript citations, operational learning, open RFIs, or required
reading.

### Scope

The handoff writing process, governing rules, section order, self-review
checks, and terminal output format.

### Audience

Any session agent writing a handoff or checkpoint before compaction,
session end, or a machine switch.

v2.13 (2026-12-29): deployed `~/.aitools/reference/` paths, skill-relative
evals, heading-shape Intent, and triggers-only description. Earlier
versions: `~/.aitools/reference/handoff-reference.md` "Version history".

## Doctrine

Thinking tools. Notes: `~/.aitools/reference/handoff-reference.md`
"Doctrine".

- **Main effort**: one decisive objective for the accepting session.
- **Situation assessment**: structured session-state assessment before
  writing.
- **Friction**: inventory of what makes this handoff hard.
- **Thinking along**: write for the accepting agent's intent, not only the
  steps.

## Rules

1. **Yourself, no delegates unless asked.** Write the handoff in the
   session that holds the conversation. Launch no subagent, workflow, or
   background session for the audit, assessment, writing, or verification
   unless the commander asks. The accepting session needs this session's
   own reading.
2. **Print it in full.** Print the whole handoff in the reply, never a
   summary. Unless asked, produce no artifact: no handoff file, scratch
   file, or commit. Read-only calls such as `git status` and transcript
   reads are not artifacts. Use one-click copy when the harness has it.
3. **A requested file is tracked, never scratch.** If asked for a file,
   write it to a git-tracked directory in the working repo. Never write
   it under `.scratch/`. Scratch is gitignored, stays on this machine,
   and a worktree `.scratch/` dies with the worktree (`/scratch`). Do
   not commit unless asked.
4. **Self-contained.** The accepting agent may have only the handoff and
   a compaction summary. Put what it needs in the handoff, including
   active-project paths (`<repo>/...`). Name the session scratch directory
   and any scratch files the next session must know, and say those files
   do not survive a machine switch.
5. **The commander's words win.** Deviate only when he asks.

## Common failures

| Excuse or miss | What to do instead |
| --- | --- |
| "I'll skip sections that feel empty." | Keep the order. Omit only an empty section, and say so in one line. |
| "The summary after `/compact` will fill the gaps." | Put decisions, paths, and open RFIs in the handoff. |

## Red flags

Stop and rewrite if you are about to:

- write the handoff under `.scratch/`
- launch a delegate for audit, assessment, writing, or verification without
  being asked
- print a summary in place of the full handoff
- omit the session scratch directory when scratch files matter next
- treat a scratch path as reachable from another machine

## Process

Deployed references live under `~/.aitools/reference/`
(`%USERPROFILE%\.aitools\reference\` on Windows). Read
`~/.aitools/reference/handoff-reference.md` for harness facts, tests,
delegate lookup, transcript paths, quality-criteria detail, or the
accepting-agent walkthrough. Read this harness's tool-ops file:
`~/.aitools/reference/tool-ops-claude-code.md`,
`~/.aitools/reference/tool-ops-grok-build.md`, or
`~/.aitools/reference/tool-ops-antigravity.md`. Load `/scratch` when Step 2
needs the session scratch directory and no `Session scratch directory:`
line is in context.

### Step 1: Main effort

Use the commander's if he named one. Otherwise derive it from the
conversation and state it. Ask only when two objectives are equally
plausible and the choice changes what the accepting session does: raise
a session RFI with your suggestion.

### Step 2: Re-read and assess

1. Re-read the whole conversation and tool calls in context at full
   fidelity.
2. Collect: `git status` and branch of each checkout touched; commits and
   PRs; running delegates (mission name, how to find its id and reach it:
   `~/.aitools/reference/handoff-reference.md` "Finding running delegates"
   and this harness's tool-ops file); the session scratch directory from
   the `Session scratch directory:` line, or `/scratch` if that line is
   missing; notable files there; open session RFIs; next RFI and mission
   numbers.
3. Walk **Forces** (committed and uncommitted work, decisions,
   investigation products, required reading, missions, plans, PR status
   and dependencies, session OL, scratch products), **Terrain** (who
   accepts: same session after compaction, or a fresh session, this
   machine or another), **Logistics** (current vs stale files, what lives
   only in scratch), **Assumptions** (each with what breaks if false),
   and **Friction** (what makes this handoff hard, and the mitigation).
4. Set exclusions: what the accepting session must not do, each with its
   reason; hard (only the commander can lift it) or soft.

Read-only checkout checks:

macOS / Linux (bash):

```bash
git status --short --branch
git log -n 5 --oneline
ls ~/.aitools/reference/handoff-reference.md
```

Windows (PowerShell):

```powershell
git status --short --branch
git log -n 5 --oneline
Test-Path "$env:USERPROFILE\.aitools\reference\handoff-reference.md"
```

### Step 3: Draft in full

Draft the whole handoff in thinking, every line in final form. Write for
a reader who has not seen this conversation. Put a section after the
sections it depends on.

Open with the attestation (the two re-check lines in the Example). Then
Executive summary, then Provenance, then the remaining labels. Omit a
section only when it has no content, and say so in one line:

1. **Executive summary**: where the work stands, the main effort, and the
   first action.
2. **Provenance**: version, date, writer, hostname, harness, model,
   requester, process deviations, independent review or not.
3. **Main effort**: objective, priority sequence, first actions.
4. **Source of truth**: authoritative files in reading order; transcript
   path and how to read it; session scratch directory and needed scratch
   files, marked machine-local.
5. **Decisions**: number, description, impact. Quote the commander where
   his words decide something.
6. **What this session built**: committed and uncommitted work,
   investigation products.
7. **Missions in flight**: name, brief, return, how to reach them,
   transcript path, worktree path, PRs or files assigned.
8. **Open threads**: READY, BLOCKED, or DEFERRED; next RFI and mission
   numbers.
9. **RFIs**: answered RFIs only if not yet converted to decisions. Every
   open RFI in full.
10. **Exclusions**: hard and soft, each with its reason.
11. **Operational learning** carried forward.
12. **New concepts** when there are any.
13. **Suggested action**: orientation reads, then an ordered task list
    with mission and concurrency notes.

### Step 4: Review it yourself

Attack the draft against these criteria, fix what fails, and repeat until
a pass finds nothing. Longer definitions:
`~/.aitools/reference/handoff-reference.md` "Handoff quality criteria".

1. **Self-containment**: first actions work from the handoff alone.
2. **Reference integrity**: every path exists and reaches the reader. A
   `.scratch/` path reaches only this machine.
3. **Reading order**: executive summary, provenance, main effort, then
   dependents; no cycles.
4. **Scope**: one main effort; specific exclusions with reasons; do-now
   vs defer.
5. **Completeness**: every decision, open thread, running delegate, work
   product, and needed scratch file appears.
6. **Consistency**: no contradictions; section labels do not collide with
   decision ids.
7. **Harness correctness**: no missing harness feature is assumed;
   delegate reach matches this harness.
8. **Ambiguity**: undefined terms, vague instructions, two-meaning words.
9. **Barrier test**: walk the accepting agent's first actions; where would
   it stop?

### Step 5: Print it

Print the handoff in full as the reply: the handoff first, then the turn
record where the prompt-turn checklist applies, so the handoff stays in
the last message.

## The accepting agent

Follow `~/.aitools/reference/handoff-reference.md` "After `/compact`: the
accepting agent". The writing process above does not replace that
walkthrough.

## Example

```markdown
If anything has happened since this was written, re-check before acting.
Verify against the files and GitHub.

## Executive summary
Skill split is in the working tree. Main effort: finish the `/handoff`
rewrite. First action: read `SKILL.md` (the `/handoff` skill).

## Provenance
v2.13, 2026-12-29, session agent, hostname example-mac, macOS, Cursor,
model example-model, at commander request. No process deviations.
Not independently reviewed.

## Main effort
Finish the `/handoff` rewrite and stop. Priority: skill, then reference.
First action: read `SKILL.md` (the `/handoff` skill).

## Source of truth
1. `SKILL.md` (the `/handoff` skill)
2. `~/.aitools/reference/handoff-reference.md`
3. Session transcript: search the harness transcript for a unique phrase.
4. Session scratch (machine-local): `.scratch/session-example/`

## Decisions
D1: skill holds writing only; reference holds harness and tests.

## What this session built
Uncommitted edits to the skill, the reference, and
`~/.aitools/reference/README.md`.

## Missions in flight
None. Omitted: no running missions.

## Open threads
READY: commander review of the rewrite. Next RFI: 6468-5. Next mission: 002.

## RFIs
None open. Omitted: no open RFIs.

## Exclusions
Hard: do not commit unless asked.

## Operational learning
Split writing from reference before condensing.

## New concepts
None. Omitted: no new terms.

## Suggested action
1. Read the two files above.
2. Wait for commit orders.
```

## Cross-references

- Reference, harness support, tests, accepting agent, quality criteria:
  `~/.aitools/reference/handoff-reference.md`
  (`%USERPROFILE%\.aitools\reference\handoff-reference.md` on Windows)
- Harness ops references:
  `~/.aitools/reference/tool-ops-claude-code.md`,
  `~/.aitools/reference/tool-ops-grok-build.md`,
  `~/.aitools/reference/tool-ops-antigravity.md`
- Scratch: `/scratch`
- Prompt-turn checklist: user rule `prompt-turn.md`
- Eval prompts: `evals/evals.json`
