---
name: mission-control
description: "Use when launching concurrent missions, checking whether a
  mission is active or stalled, assessing mission health, validating a
  deliverable, setting up a running estimate, checking dashboard ports
  or health, deciding whether to FRAGORD a mission, or when the user
  says /mission-control — even if /mission-control was not named."
---

# Mission Control

## Intent

### Purpose

Equip a commander agent to monitor concurrent missions across pre-flight
checks, activity, work products, deliverable validation, dashboard
health, and FRAGORD decisions.

### Scope

The four-layer mission monitoring process, running-estimate dashboard
updates, health thresholds, FRAGORD triggers, and status report format.

### Audience

Any agent commanding concurrent missions or maintaining its own
dashboard running estimate.

v2.3 (2026-12-29): deployed `~/.aitools/reference/` paths,
`<repoPath>/scripts/...` and `aitools dashboard` references,
skill-relative evals, heading-shape Intent, and triggers-only
description. Earlier versions: `~/.aitools/reference/mc-reference.md`
"Version history".

## When to use

Invoke `/mission-control` when ANY of these arise:

- User says `/mission-control` or asks about mission status
- Launching concurrent missions (pre-flight verification)
- Checking whether a running mission is active or stalled
- Assessing mission health across multiple instances
- Deciding whether to FRAGORD a mission
- Validating a mission's deliverable after completion
- Setting up a running estimate for a new mission
- User asks about dashboard ports, processes, or health

## Where the files live

This is a user-level skill, deployed to every repo. Monitoring runs
against the missions in the current session.

- **Deployed references (read-only)**:
  `~/.aitools/reference/mc-reference.md` and
  `~/.aitools/reference/tool-ops-<harness>.md`
  (`%USERPROFILE%\.aitools\reference\...` on Windows).
- **Dashboard CLI**: prefer `aitools dashboard` for dashboard lifecycle
  checks (`status`, `health-check`, `stop`).
- **Clone-only scripts and template**:
  `<repoPath>/scripts/generate-dashboard.py`,
  `<repoPath>/scripts/aitools-dashboard.sh`,
  `<repoPath>/scripts/aitools-dashboard.ps1`, and
  `<repoPath>/.aitools/templates/mission-running-estimate.json` live in
  the aitools clone:
  - **In the aitools repo**: `<repoPath>` is the repo root.
  - **In any other repo**: resolve `<repoPath>` from `repoPath` in
    `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on
    Windows).
- **Companion evals**: `evals/evals.json` beside this `SKILL.md`.

Quick dashboard health and status checks:

macOS / Linux (bash):

```bash
aitools dashboard --status
aitools dashboard --health-check
```

Windows (PowerShell):

```powershell
aitools dashboard -Status
aitools dashboard -HealthCheck
```

Read `~/.aitools/reference/mc-reference.md` before you run a check. The
skill holds the process; the commands live in the reference so this file
stays loadable. Also read `~/.aitools/reference/tool-ops-<harness>.md`
for this harness.

## Process

Never load a large transcript whole. Write snippets of 4+ lines to the
session scratch directory (`/scratch`) and run them from there. Invoke
repo scripts through their interpreter (`bash`, `python3`, `python`,
`pwsh -NoProfile -File`).

### Step 1: Pre-flight

Before launching concurrent missions, verify ALL of these. Commands:
`~/.aitools/reference/mc-reference.md` "Pre-flight commands".

1. **Port availability**: each assigned dashboard port is free. If
   occupied, stop the occupant or reassign the port.
2. **Template compliance**: each mission copies
   `<repoPath>/.aitools/templates/mission-running-estimate.json` to its
   scratch `running-estimate.json` and replaces PLACEHOLDER values.
3. **Dashboard data quality**: after the first estimate update, run the
   dashboard health check. If unhealthy, fix the estimate before the
   mission proceeds with real work.
4. **Process isolation**: each mission scratch directory has no leftover
   files from prior runs.
5. **Monitoring readiness**: the commander can list every dashboard
   instance.
6. **Delegation duty**: each mission prompt carries `/delegate`,
   including a mission brief (D-DEL10), verbatim objectives (D-DEL8),
   required-context, and a distinct name prefix (D-DEL1). Distinct
   prefixes are what make work-product inventory attribute files to
   missions. In Antigravity, the prompt and brief `return` node require
   `send_message` hand-back to the parent's `Conversation ID`.

### Step 2: Monitor in four layers

A dashboard can be up and still show zeros when the estimate schema does
not match. Run all four layers. Commands:
`~/.aitools/reference/mc-reference.md` "Monitoring commands". Use live
harness status tools when the transcript is missing or stale.

| Layer | Cadence | What to check |
| --- | --- | --- |
| 1. Infrastructure | Pre-flight, then when dashboards look wrong | Dashboard processes, managed `--status` / `-Status` and `--health-check` / `-HealthCheck`, HTTP liveness |
| 2. Activity | Continuous | Last transcript activity; progress gauge (line count, or Antigravity `step_index` + `created_at`) |
| 3. Work products | Periodic | Files in each mission scratch dir; deliverable byte size and growth |
| 4. Deliverable | After completion | JSON parse, expected structure, non-empty sections; or the acceptance test the brief named |

Work-product names are evidence of approach. Markdown from a mission
carries that mission's name prefix (D-DEL1). An unprefixed `.md` file
needs a source check before you trust it.

### Step 3: Keep the dashboard estimate current

The glossary term **running estimate** is the session SQLite record
(issue #180). This skill monitors the JSON estimate files the dashboard
reads, until a SQLite dashboard ships. Missions start from
`<repoPath>/.aitools/templates/mission-running-estimate.json` so
dashboards never show silent zeros. Update that JSON file at each phase
boundary. The update snippet and delegation-log shape are in
`~/.aitools/reference/mc-reference.md` "Running estimate". Until hooks
write the estimate, the template, validation, and health check are the
gate that catches a schema miss. Do not copy
`<repo>/.aitools/channel/running-estimate.json` onto a mission template,
or the reverse: those JSON files do not share one schema.

### Step 4: Assess health

| Indicator | Healthy | Warning | Critical |
| --- | --- | --- | --- |
| Dashboard HTTP | 200 | -- | Non-200 or no response |
| Estimate fields | All present | -- | Missing fields (zeros) |
| Transcript growth | Growing | Flat 5+ min | Flat 15+ min |
| Work products | New files appearing | No new files 10+ min | No files at all |
| Deliverable size | Growing | Flat | Zero or missing |

Dashboard-expected fields: `~/.aitools/reference/mc-reference.md`
"Dashboard fields".

### Step 5: FRAGORD when the mission is off course

Issue a fragmentary order (a targeted correction, not a restart) when:

- Dashboard shows all zeros after 5+ minutes (schema mismatch)
- Transcript growth stopped and the mission is not complete
- The mission is producing files other than the expected deliverable
- Work-product names show an incorrect approach
- A port conflict put the mission on the wrong port

Send the specific fix with the harness method in
`~/.aitools/reference/mc-reference.md` "Sending a FRAGORD". Check live
state before you send. Terminate only when a correction cannot recover
the mission.

### Step 6: Multi-mission view

When several missions run together, use the multi-mission dashboard
commands in `~/.aitools/reference/mc-reference.md` "Multi-mission
dashboard".

## Status report

When the user asks for mission status, write the report in this shape:

```markdown
# Mission status
## Verdict
healthy | warning | critical, one line why
## Layer 1: Infrastructure
## Layer 2: Activity
## Layer 3: Work products
## Layer 4: Deliverable
## FRAGORD
none, or the specific fix and how it will be sent
```

## Common failures

| Excuse or miss | What to do instead |
| --- | --- |
| "The dashboard is enough." | Dashboards showed zeros while the seven monitoring checks still worked. Run the four layers. |
| "I'll load the whole transcript." | Read the last lines, or search. Never load a large transcript whole. |
| "`read-session.py` will parse every harness." | It parses Claude Code JSONL only. Use the harness reader in the reference. |
| "Self-reported status is enough." | Inventory scratch files and deliverable size. Names show the approach. |
| "I'll restart the mission." | A FRAGORD is a targeted correction. Restart only when a correction cannot recover it. |
| "I'll inline a long Python check." | Write the snippet to scratch and run it from there. |

## Red flags

Stop and re-check if you are about to:

- trust a dashboard that shows zeros without running the health check
- treat a stalled transcript as complete without checking work products
- FRAGORD without naming the specific fix
- kill an Antigravity subagent before its edits have landed
- skip pre-flight because the missions already started

## Cross-references

- Command catalog, snippets, transcript lookup, dashboard fields,
  FRAGORD send methods: `~/.aitools/reference/mc-reference.md`
  (`%USERPROFILE%\.aitools\reference\mc-reference.md` on Windows)
- Running estimate template:
  `<repoPath>/.aitools/templates/mission-running-estimate.json`
- Dashboard generator: `<repoPath>/scripts/generate-dashboard.py`
- Dashboard lifecycle: `aitools dashboard`
  (`<repoPath>/scripts/aitools-dashboard.sh` on macOS/Linux;
  `<repoPath>\scripts\aitools-dashboard.ps1` on Windows)
- Session scratch: `/scratch` skill
- Session handoff: `/handoff` skill
- Session planning: `/planning` skill
- Delegation duty: `/delegate` skill; user rule `delegation.md`
- Required context: `/delegate` "required-context"
- Subagent-first execution: user rule `subagent-first.md`
- Harness transcripts and agent control: `/tool-ops` skill;
  `~/.aitools/reference/tool-ops-claude-code.md`,
  `~/.aitools/reference/tool-ops-grok-build.md`,
  `~/.aitools/reference/tool-ops-antigravity.md`
- Governed vocabulary: `/glossary` skill (`running estimate` is the
  session SQLite record; this skill still monitors dashboard JSON until
  a SQLite dashboard ships; FRAGORD is not governed)
- Eval prompts: `evals/evals.json`
