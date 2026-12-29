---
name: intent-writing
description: "Use when creating a file, editing a file's content, adding or
  changing an intent statement, or finding a file or section with no intent
  or a drifted intent."
---

# Intent Writing

## Intent

### Purpose

Equip every agent to draft and revise intent statements that declare a
file's or section's purpose, intent scope, and audience.

### Scope

The drafting and revision process: when an intent is needed, the
heading shape, pre-write audit, exemplar calibration, and multi-pass
ambiguity removal.

### Audience

Every agent creating or changing a file in any repo.

v2.2 (2026-12-19): wrap markdown prose at 80 characters. MD041 does
not apply to a rule file whose title is `##`. Scratch files under
`.scratch/` stay exempt.

v2.1 (2026-12-19): intent blocks use a heading and Purpose / Scope /
Audience subheadings so markdownlint-cli2 does not treat bold labels as
headings. Scope no longer requires `NOT` exclusions. Description is
triggers only, per writing-skills discovery guidance.

## Overview

An intent states purpose, intent scope, and audience. Write the block
as a heading with those three subheadings. Fill the required slots.
Read `references/shape.md` before writing or checking a block.

Violating the letter of this skill is violating the spirit of this
skill.

## When to Use

Invoke `/intent-writing` when ANY of these arise:

- Creating a markdown, JSON, code, rule, skill, plan, or reference
  file
- Editing a file's content, including a content edit that can drift
  intent
- Adding or changing a file-level or section-level intent
- Finding a file or section with no intent, or an intent that no
  longer matches the file
- User says `/intent-writing`

Do not use this skill to audit content against an existing intent
(`/intent-audit`). Do not edit vendored upstream skills, generated
deploy output, binary files, scratch files under `.scratch/`, or a
file the current mission is forbidden to edit.

## Where the files live

This is a user-level skill, deployed to every repo. Deployed harness
exemplars and references live under `~/.aitools/`
(`%USERPROFILE%\.aitools\` on Windows):

- Deployed harness copies: `~/.aitools/skills/`, `~/.aitools/rules/`,
  `~/.aitools/hooks/`, and `~/.aitools/reference/` (read-only copies
  installed by `deploy-harness`).
- Live aitools clone (for `CLAUDE.md` or repo-local edits): when in an
  aitools session, resolve from the repo root; in any other repo, use
  the clone named by `repoPath` (`<repoPath>`) in
  `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on
  Windows).
- Glossary: load `/glossary` and follow its "Where the files live".
  `/glossary` is a project skill (S-8). If glossary data cannot be
  read, say so, define harness terms in the file, and do not invent
  governed definitions. Do not skip the term scan.

Governed JSON `meta.intent` is read only through the governing skill
(`/glossary`, `/frameworks`, `/incident`, `/tool-ops`, `/tool-registry`).

## What an intent statement must answer

1. Purpose: what this file or section exists to deliver
2. Intent scope: what this file or section covers
3. Audience: who consumes it and what they expect to find

Use the governed names `purpose`, `intent scope`, and `audience`. JSON
fields stay `"purpose"`, `"scope"`, and `"audience"`.

## When intent is needed

- File-level: every `.md`, `.mdc`, `CLAUDE.md`, `AGENTS.md`,
  `GEMINI.md`, skill, rule, plan, and reference file, and every code
  file the agent is creating or changing. New files get an intent at
  creation. Add or refresh intent when this mission creates or changes
  that file, or when the intent is missing or drifted.
- Section-level: when a section could be misread in isolation, serves
  a different audience than the parent file, or defines a concept that
  will be referenced from elsewhere.

## Quick Reference

Markdown intent block:

```markdown
## Intent

### Purpose

What this file exists to deliver.

### Scope

What this file covers.

### Audience

Who consumes it and what they expect to find.
```

If the file title is `#`, `## Intent` follows it. If the file title is
`##`, use `### Intent` and `#### Purpose` / `#### Scope` /
`#### Audience`. Full placement, JSON, and code forms:
`references/shape.md`.

## Process

1. Confirm this skill applies (`## When to Use`).
2. Read the named exemplars in `## Exemplar calibration`.
3. Scan the file the intent will govern, plus any existing intent, for
   terms. Resolve glossary access as `## Where the files live` says.
4. Draft the intent with the required heading shape.
5. Run multi-pass ambiguity removal (at least two passes; a third if
   anything changed).
6. Apply the quality checklist.
7. Write the intent in the file as a version (D-DEL5). Do not commit
   unless the user asked, a standing order requires it, or the active
   mission is a shipping mission.
8. When a commit or PR is made, list the intent under "Review after".
   If an existing intent changed, show old → new.
9. Iterate when review asks for changes.
10. When several files in one task need intents, write them all and list
    ALL of them in one "Review after" block.

## Exemplar calibration

Read the live files, not this list from memory. If a named exemplar has
moved, use the current file. Do not calibrate from a directory whose
files lack intents. Existing files may still use the old one-line bold
form; new and revised intents use the heading shape in
`references/shape.md`.

- Skill: `~/.aitools/skills/delegate/SKILL.md`,
  `~/.aitools/skills/scratch/SKILL.md`
- Rule: `~/.aitools/rules/delegation.md`, `~/.aitools/rules/scratch.md`
- Markdown orientation: `<repoPath>/CLAUDE.md` (or `~/.claude/CLAUDE.md`)
- JSON: `meta.intent` through the governing skill
- Code: `~/.aitools/hooks/dispatch.py` module docstring

Until those exemplars are rewritten, match their purpose, scope, and
audience content, and write the new heading shape.

## Governed term audit

For each term in the governed file and the draft intent:

1. Load `/glossary` when it can be read (`## Where the files live`).
2. If the term is not governed, is it widely understood without
   definition?
3. If neither, the term is ambiguous. Replace it with a governed term,
   define it in the file, or remove it.

Do at least two passes. A leftover undefined term fails the audit.

## Multi-pass ambiguity removal

Pass 1, undefined terms: each term is governed, common English, or
defined in the file.

Pass 2, vague mechanisms: replace outcome phrases that hide the
mechanism ("ensure quality", "manage lifecycle") with the specific gate
or action, or remove them.

Pass 3, if anything changed: re-read the complete intent. Edits can
introduce new ambiguities.

## Quality criteria

- Concrete purpose: Purpose names the specific deliverable, not the
  topic. Fail: "This file is about deployment".
- Clear scope: Scope names what the file covers. Fail: scope missing
  or only restates the title.
- Specific audience: Audience names consumers and the job they are
  doing. Fail: "Agents" with no job.
- Active verbs: Purpose uses govern, track, define, equip, or another
  active verb. Fail: "Is used for".
- No restated title: Intent adds information beyond the filename or
  title. Fail: "This section covers the discovery cycle".
- Heading shape: Intent is a heading with Purpose, Scope, and Audience
  subheadings. Fail: one-line `**Intent**: **Purpose**:` paragraph.
- Wrap: Markdown prose wraps at 80 characters. Fail: a prose line
  longer than 80 characters.
- Exemplar match: Content is as specific as the named live exemplars.
  Fail: vague topic sentence.

"Every agent, every session" is allowed only when that is literally
true.

## Common Mistakes

- Describes content instead of purpose: "This file contains a list of
  tools" fails. "Define which tools are managed, their install methods,
  and platform lifecycle" passes.
- Sells instead of documents: "This powerful framework enables..."
  fails. Write for the team.
- Too vague: "This file is about deployment" fails. Which deployment?
  For whom?
- Restates the title: the title already says that. Intent says why the
  file exists and when it applies.
- Missing scope: scope does not say what the file covers.
- Missing audience: a file read by scripts has different requirements
  than one read by agents.
- Bold labels in one paragraph: markdownlint MD036 treats emphasis used
  as a heading as a defect. Use real headings.
- Long lines: wrap markdown prose at 80 characters.

## Rationalizations

- "The user asked for a content edit, not an intent." A content edit
  can drift the file. Load this skill and check the intent.
- "The file already has a paragraph under the title." If Purpose,
  Scope, and Audience are not all present as subheadings, the intent
  is incomplete.
- "I'll match nearby skill files." Nearby files can still use the old
  one-line form. Write the heading shape.
- "Glossary is aitools-only, so I skip the term scan." This skill is
  user-level. Resolve glossary access. Do not skip the scan.
- "Section intent is optional if the file intent exists."
  Section-level intent is required when `## When intent is needed`
  says so.
- "I'll commit because this skill used to say commit." Write the
  version. Commit only when asked or when the mission ships.
- "Code only needs a one-line intent comment." Code intents still
  need purpose, intent scope, and audience.
- "JSON has no meta, so intent does not apply." Keep the three
  components. Do not invent `meta` unless the schema allows it.
- "This is `.mdc`, and the skill only talks about `#` titles." Use
  `references/shape.md`.

## Red flags

- About to write a file with no intent
- About to copy an intent from a similar file
- About to skip `/glossary` because the repo is not aitools
- About to commit because this skill mentioned commit
- About to write a one-line bold intent paragraph
- About to treat a directory with no intents as the exemplar set
- About to leave Purpose, Scope, or Audience without a subheading
- About to write a markdown prose line longer than 80 characters

## Cross-references

- Shape and examples: `references/shape.md`
- Intent audit: `/intent-audit`
- Intent documentation framework:
  `~/.aitools/reference/framework-intent-documentation.md`
- Framework adoption: `~/.aitools/reference/framework-adoption.md`
- Review after: D-DEL5, user rule `delegation.md`
  (`~/.aitools/rules/delegation.md`)
- Glossary: `/glossary`
