# RFCs

## Intent

### Purpose

Index the aitools RFCs and state how an RFC is proposed, how its status
changes and how a finished RFC is amended.

### Scope

The index table, the amendments table and the process section below. The RFC
texts live in the files of this directory.

### Audience

Agents and maintainers proposing, changing or amending an RFC, and readers
looking for the RFC that governs a topic.

## Index

Specifications and proposals for aitools, using an RFC-style format (RFC 2119
keywords, Abstract, Motivation, Specification, etc.).

| RFC | Title | Status |
|-----|--------|--------|
| [0001](RFC-0001-workspace-tool-requests.md) | Workspace tool-requests file convention | Proposed |
| [0011](RFC-0011-structured-reports.md) | Structured running estimates, mission briefs and after action reviews | Proposed |

## Amendments

| Date | Decision | Title | RFCs amended |
| --- | --- | --- | --- |
| 2026-12-30 | D-DEL16 | Subagent model policy (Claude Code): the policy table, its implementation and its verification | [0006](0006-delegation-architecture.md) (policy table, launch rules), [0008](0008-verification-quality-pipeline.md) (checks, tests), [0009](0009-tool-operations-governance.md) (recorded facts, re-verification), [0004 v3](0004-v3-harness-architecture.md) (subagent definitions as a deployed artifact) |
| 2026-12-31 | D-DEL17 | Every Claude Code delegate on Opus 5.5 through the `opus` alias (supersedes most of D-DEL16): the decision, the launch check and the recorded facts | [0006](0006-delegation-architecture.md) (decision, policy, superseded parts marked), [0008](0008-verification-quality-pipeline.md) (launch check, tests), [0009](0009-tool-operations-governance.md) (facts, verification case), [0004 v3](0004-v3-harness-architecture.md) (subagent definition artifact withdrawn) |

## Process

**New RFCs:** Proposals are added as new files `RFC-NNNN-short-title.md`.
Status is updated in the RFC front matter and in this index when a proposal is
accepted, withdrawn, or superseded.

**Amendments** (added 2026-12-30 with the first amendment; written by the
session agent, for the commander's review after): an RFC whose status is
Final or Accepted is amended in place, without rewriting its numbered
sections.

1. Add an `**Amended**:` line to the RFC's header with the date, the decision
   ID and a pointer to the amendment.
2. Add a section `## Amendment YYYY-MM-DD: <title>` at the end of the RFC. It
   has three parts: `Decision` (the decision, in the decider's words, or a
   pointer to the RFC that quotes them), `Implementation` and `Verification`.
3. When one decision amends several RFCs, a table or rule is written in one
   of them and the others point to it.
4. Add a row to the Amendments table above.
