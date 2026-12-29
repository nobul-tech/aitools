---
name: intent-audit
description: "Use when checking whether a file's content matches its
  stated intent, when a file feels oversized or covers multiple topics,
  after moving content between files, or when content may have drifted
  beyond scope (/intent-audit)."
---

# Intent Audit

## Intent

### Purpose

Equip the agent to verify a file against its intent statement: check
each section against the stated purpose, classify content that has
drifted beyond scope, and surface findings for the
discovery-to-continuation cycle.

### Scope

Intent verification of one file. Inputs: a file path. Outputs: an
alignment report classifying each finding by type.

### Audience

Every agent checking whether a file still matches its stated intent.

## When to use

- After significant additions to a file
- When a file feels "too big" or covers too many topics
- When moving content between files
- Periodically on high-traffic files (`CLAUDE.md`, `AGENTS.md`,
  `GEMINI.md`, rules, reference files)

## Process

### 1. Read the intent

Read the file's intent statement (`## Intent` with Purpose, Scope,
and Audience subheadings, a legacy `**Intent**:` block, or a header
comment). If the file has no intent statement, flag that as the
first finding — every file needs one per the intent documentation
framework (`~/.aitools/reference/framework-intent-documentation.md`;
`%USERPROFILE%\.aitools\reference\framework-intent-documentation.md`
on Windows).

### 1b. Audit the intent itself

Before checking content against intent, check whether the intent
itself is good. A well-aligned file with a bad intent is still
broken — the intent will guide future sessions to produce wrong
content.

Apply the quality criteria from `/intent-writing`:

- Purpose names specific deliverable. Pass: "Track harness
  deficiencies and drive corrective actions". Fail: "Track things".
- Scope names what the file covers. Pass: "Intent verification of one
  file". Fail: scope missing or only restates the title.
- Audience names consumers. Pass: "/incident skill, check scripts,
  hooks". Fail: "Agents".
- Active verbs in purpose. Pass: "Govern", "Equip", "Define",
  "Track". Fail: "Is about", "Contains".
- No restated title. Pass: adds information beyond filename. Fail:
  repeats filename in different words.
- Heading shape. Pass: `## Intent` with Purpose, Scope, and Audience
  subheadings. Fail: one-line `**Intent**: **Purpose**:` paragraph.
- Conciseness matches exemplars. Pass: comparable length to recently
  approved intents. Fail: 2x-3x longer.

If the intent fails quality checks, classify as **Intent quality gap** —
distinct from "Intent too narrow/broad" (which is about coverage). A
quality gap means the intent exists but wouldn't pass the
`/intent-writing` checklist.

### 1c. Scan for ambiguity

Perform at least 2 passes over the intent statement:

**Pass 1 — Undefined terms**: Flag any term not in the governed
vocabulary AND not self-evident to a fresh agent with no project
context. "Harness" is governed. "Bootstrap" is not — and means
different things in different contexts.

**Pass 2 — Terms with multiple meanings**: Flag terms that could
mean different things to different consumers. "Deployment" in this
codebase means both "managed file deployment" (interactive menu)
and "MDM/enterprise deployment" (MDM deploy scripts). If the intent
uses "deployment" without qualification, that's ambiguous.

**Pass 3 — Barrier test**: Read ONLY the intent statement (ignore
the file's actual content). Mentally classify 3 hypothetical pieces
of content:

1. Something clearly in scope
2. Something clearly out of scope
3. Something borderline

If you cannot confidently classify #2 or #3 from the intent alone,
the intent has insufficient boundaries. Flag as **Intent ambiguity**.

### 2. Decompose the content

For each section in the file, identify:

- What purpose does this section serve?
- Who consumes it (agent, script, human)?
- Is it process (how to do something) or state (what currently
  exists)?

### 3. Check alignment

For each section, ask three questions:

- **Serves the purpose?** Does this section directly support what
  the file exists to deliver?
- **Within scope?** Is this within the stated scope?
- **Right audience?** Does this section's consumer match the
  intent's stated audience?

### 4. Classify findings

Each misalignment is one of:

- **Scope creep**: Content serves a valid purpose but belongs
  elsewhere. Move to the correct file and add a cross-reference.
- **State in process**: Mutable data in a process/convention
  document. Move to registry JSON or state file.
- **Process in state**: How-to guidance in a data file. Move to rule
  or reference.
- **Missing home**: Content has no correct destination yet. File a
  gap. The harness is missing a home for this content.
- **Intent too narrow**: Content is correct here but intent doesn't
  cover it. Amend the intent as a version, listed under "Review
  after" (D-DEL5).
- **Intent too broad**: Intent promises more than the file delivers.
  Propose intent amendment or split file.
- **Intent quality gap**: Intent exists but fails quality criteria
  from `/intent-writing`. Revise intent per quality checklist.
- **Intent ambiguity**: Intent contains undefined or multi-meaning
  terms. Ambiguity purge per `/intent-writing` multi-pass process.

### 4b. Compare to exemplar intents

After classifying findings, compare the audited intent to the
current best exemplars (weight recent > old):

**Exemplar ranking** (as of 2026-03-16, most recent first; newer
approved intents exist — e.g. `CLAUDE.md` and
`~/.aitools/skills/delegate/SKILL.md` — refresh the list when you next
rank; on Windows, `~/.aitools/...` resolves under
`%USERPROFILE%\.aitools\`):

1. `/tool-ops` registry `meta.intent` — approved 2026-03-15
2. User rule `tool-ops.md` (`~/.aitools/rules/tool-ops.md`) **Intent**
   — approved 2026-03-15
3. `~/.aitools/reference/framework-governed-data-access.md` **Intent**
   — approved 2026-03-14
4. `/incident` registry `meta.intent` — approved 2026-03-15
5. `/glossary` registry `meta.intent` — approved 2026-03-15

**Comparison dimensions**:

- **Structure**: Does it follow the same purpose/scope/audience pattern?
- **Conciseness**: Is it comparable length, or significantly longer/shorter?
- **Specificity**: Is scope as concrete? Is audience as specific?
- **Active voice**: Does purpose use the same verb pattern?

If the audited intent is structurally weaker than the exemplars,
flag as **Intent quality gap** with the specific dimension that
diverges.

### 5. Propose resolution

For each finding, propose a specific action:

- **Move**: name the destination file (create if needed)
- **Split**: propose new file with its own intent
- **Amend intent**: write the revised intent per `/intent-writing`
- **File gap**: when no destination exists, file via `/incident`
  (aitools sessions only)

Report all findings and resolutions. When you make the changes,
write them as versions and commit them; list each move and each
intent amendment old → new under "Review after", and the commander
reviews the diff after (D-DEL5, user rule `delegation.md`).

## Output format

```markdown
## Intent Audit: <filename>

**Intent**: <quoted intent statement>

### Aligned
- Section X: serves intent ✓
- Section Y: serves intent ✓

### Findings
1. **<finding type>**: <section name>
   - Content: <what's there>
   - Issue: <why it doesn't align>
   - Resolution: <move to X / split into Y / amend intent>

### Summary
- N sections aligned
- N findings (N scope creep, N state-in-process, ...)
- N proposed moves, N intent amendments, N gaps to file
```

## Detection pairing

This skill is the audit layer for intent. A detection layer (a
PreToolUse reminder on file write/edit tools: "Check target file's
intent before writing.") is specified in
`~/.aitools/reference/framework-intent-documentation.md` (planned,
not built); no hook checks intent today.

## Anti-patterns

- Auditing without reading the intent first (you'll rationalize
  everything as aligned)
- Proposing to delete content without identifying where it belongs
- Amending the intent to match whatever content exists (intent
  guides content, not the other way around — unless the intent was
  genuinely wrong)
- Auditing only at file level (section-level intents matter too)

## Cross-References

- Intent writing: `/intent-writing` skill
- Intent documentation framework:
  `~/.aitools/reference/framework-intent-documentation.md`
- Framework adoption: `~/.aitools/reference/framework-adoption.md`
- Review after: D-DEL5, user rule `delegation.md`
  (`~/.aitools/rules/delegation.md`)
- Gap filing: `/incident` skill (aitools sessions only)
