# Investigate reference

**Intent**: **Purpose**: Hold the `/investigate` material that is not
needed to run an investigation: version history, worked Swiss cheese
and timeline examples, dissemination destinations, incident-registry
field mapping, near-miss logging, and follow-up ownership after
`/audit` was removed. **Scope**: Reference detail moved out of
`shared/skills/investigate/SKILL.md`. NOT the investigation process,
including the 5 Whys method, its worked example, and the root-cause
lookup table (`shared/skills/investigate/SKILL.md`). NOT
framework sources (`reference/framework-incident-investigation.md`).
NOT incident filing (`/incident` skill;
`.claude/rules/incident-governance.md`). NOT three-layer governance
doctrine (`reference/framework-three-layer-governance.md`).
**Audience**: An agent that needs a worked example, a dissemination
destination, a near-miss logging rule, or a registry-field mapping
behind `/investigate`, and any agent changing the investigate skill.

v1.5 (2026-12-19). A version, not a draft (D-DEL5).

The skill holds the process. This file holds the examples,
destinations, and ownership facts the skill points to. Every claim
cites the file it comes from.

## Version history

- **v2.0**, 2026-12-19: `/investigate` description starts with "Use
  when". Worked Swiss cheese and timeline examples, dissemination
  destinations, registry-field mapping, and follow-up ownership moved
  from the skill to this file.
- **v2.1**, 2026-12-19 (commander, session 26a3acb4: "help me fix this
  whole section to center on suggesting development of specific new
  tests o rchecks or ci actions or build actions or hooks or rules or
  oany other work that would prevent the issue from happening again"):
  corrective action requires a named preventive artifact. A coaching
  reminder is not a corrective action.
- **v2.2**, 2026-12-19: skill keeps the 5 Whys method, its worked
  example, and the root-cause lookup table; this file keeps Swiss
  cheese and timeline examples, dissemination, registry mapping, and
  follow-up ownership.
- **v2.3**, 2026-12-19 (commander: "run an adverserial review of our
  skill... implement suggestions"): category table and 5 Whys example
  name a preventive artifact; rule/skill recommendations name a file;
  near-misses still name an artifact; recommend-only runs still fill
  Artifact. This file's coaching section now forbids a reminder on
  first occurrence and on recurrence.
- **v2.4**, 2026-12-19: skill sections reordered by dependency.
- **v2.5**, 2026-12-19: lifecycle steps numbered in walk order.
  Three-layer check is step 3. Barrier analysis is step 6, before
  corrective action. Dissemination is step 9. Follow-up is step 10.
- **v2.6**, 2026-12-19 (commander: "3) yes"): a near-miss is logged
  in the session and names a preventive artifact; it does not get a
  tracker entry unless filed as an incident.
- **This file v1.0**, 2026-12-19: split from `/investigate`.
- **This file v1.1**, 2026-12-19: adds version history; drops the
  duplicated severity table (the skill and
  `.claude/rules/incident-governance.md` hold that scale).
- **This file v1.2**, 2026-12-19: coaching section matches skill
  v2.3; a reminder is not a corrective action on first occurrence
  or on recurrence.
- **This file v1.3**, 2026-12-19 (commander: "3) yes" on near-miss
  logging; "4) yes" on updating this file to skill v2.5): step
  citations match skill v2.5. A near-miss is logged in the session
  and still names a preventive artifact. It does not get an
  effectiveness-tracker entry unless it is also filed as an
  incident.
- **Skill v2.7 / this file v1.4**, 2026-12-19: adversarial-review
  fixes. Step 9 and "Effectiveness tracker" carry the near-miss
  tracker exception. Near-miss logging names the session-reply
  fields.
- **Skill v2.8 / this file v1.5**, 2026-12-19 (commander: "3) add
  that sentence, and everywhere, it should state that investigate
  should be used to supplement ordinary debugging"): `/investigate`
  loads during ordinary debugging as a supplement. Tool-specific
  debugging stays with the tool skill.

## Swiss cheese example

From the pre-split skill. James Reason's Swiss cheese model is the
framework source (`reference/framework-incident-investigation.md`).

Incidents rarely have a single root cause. Multiple layers of defense
had to fail:

```text
Layer 1 (Prevention): Rule existed but was ignored (rule fade)
Layer 2 (Detection): Hook was in observe mode,
did not cover this harness, or failed open
Layer 3 (Audit): Check script wasn't run before commit
Layer 4 (Review): User didn't spot the issue in the diff
```

When Layer 2 missed a violation, ask: which harnesses does this hook
cover? Did it fire or fail open?
(`shared/skills/investigate/SKILL.md`; hook rollout:
`.claude/rules/hook-rollout.md`).

Fix: strengthen the weakest layer. Do not only add another rule to
Layer 1.

## Timeline example

From the pre-split skill. Use a timeline when the incident spans more
than one decision.

```text
T-30m: Session started, plan loaded
T-20m: Batch 1 completed, tests passed
T-10m: Batch 2 started, scope expanded mid-batch
T-5m:  Error-handling rule violated (not noticed)
T-0:   Committed without running check scripts
T+5m:  User reported broken behavior
```

Barrier analysis replays this timeline with the proposed fix in place
(`shared/skills/investigate/SKILL.md` step 6).

## Dissemination

The skill's step 9 names three destinations. This section records
where each one lives, and what to do with a coaching reminder.

### Effectiveness tracker

The maintained tracker is the dotprofile `claude/effectiveness.md`
(user `CLAUDE.md` "Coaching"; `shared/claude-shared.md` "Coaching").
`reference/claude-code-effectiveness.md` is a historical copy and is
not maintained (`reference/README.md`).

Entry format, from the pre-split skill:

```markdown
### I<N>: <Short title> (<date>)

**What happened**: <description>
**RCA**: <root cause + contributing factors>
**Remediation**: <what was fixed immediately>
**Corrective action**: <test|check|CI|build|hook|rule|skill|other> — <specific artifact>
**Recurrence**: <first occurrence | Nth recurrence of I<M>>
**Status**: <open | verified | recurring>
```

The effectiveness-tracker I-numbers and the incident-registry ids are
different sequences. Do not treat an `I<N>` as an `incidents.json` id
(`reference/claude-code-effectiveness.md` header note).

Add a tracker entry when the user repo is reachable. If it is not
reachable, record the RCA in the session and say the tracker was not
updated. A near-miss gets a tracker entry only when it is also filed
as an incident (`shared/skills/investigate/SKILL.md` step 9).

### Coaching items

A coaching reminder is not a corrective action
(`shared/skills/investigate/SKILL.md` step 7). User coaching items
(UCI) and project coaching items (PCI) live under "Coaching" in
`shared/claude-shared.md` and the user's `CLAUDE.md`. Do not add a
coaching reminder on first occurrence or on recurrence. Name a
preventive artifact.

### Incident filing

In an aitools session, a spec deviation, ambiguity, or operational
incident is filed via the `/incident` skill into the incident
registry (`.claude/skills/incident/SKILL.md`;
`.claude/rules/incident-governance.md`). `/investigate` finds the
cause. `/incident` records the deficiency.

Outside aitools, `/incident` is not deployed. Record the RCA in the
session, and file a GitHub issue when the finding is a specific bug
with repro steps (`.claude/rules/incident-governance.md` "What does
NOT go here").

### Preventive artifact

A corrective action is a named preventive artifact: a test, check, CI
action, build action, hook, rule, skill, or other harness change,
committed through the repo's normal shipping path. Hook changes
follow observe-then-enforce (`.claude/rules/hook-rollout.md`).

## Near-miss logging

Commander, 2026-12-19: "3) yes" on session logging plus the named
artifact.

A near-miss still needs RCA far enough to name the hole and a
preventive artifact (`shared/skills/investigate/SKILL.md`
"Near-miss reporting"). The session reply logs the near-miss: what
almost happened, the detection source, the hole, and the named
preventive artifact. Do not add an effectiveness-tracker entry for a
near-miss unless it is also filed as an incident.

## Incident registry field mapping

When an aitools investigation later files or updates an incident, map
the RCA onto the registry fields in
`.claude/rules/incident-governance.md` "Required fields":

| RCA output | Registry field |
| --- | --- |
| Immediate cause, contributing factors, root cause | `rootCause` |
| Remediation plus corrective action | `correctiveAction` |
| Weakest failed layer (prevention, detection, or audit) | `preventionLayer` |
| 5 Whys, Swiss cheese, barrier analysis | `frameworks` (or `null`) |
| What was observed, with files and behavior | `observation` |
| What should have happened | `expected` |

`rootCause`, `correctiveAction`, and `preventionLayer` may be `null`
on a newly filed incident. Operational incidents fill them before
closing (`.claude/rules/incident-governance.md` "Field quality
rules"). Set `frameworks` to `null` when no discipline applies
(`.claude/rules/incident-governance.md` "Required fields").

## Follow-up ownership

The pre-split skill asked whether coaching items with 3+ recurrences
were flagged, and left a `TODO(incident): no owner since /audit was
removed` on that line and on the stale-spec row.

`/audit` is gone: there is no `audit/SKILL.md` in this repo.
`.claude/rules/incident-governance.md` now names the current owners
for unfiled markers, staleness, and duplicate ids.

- The investigating agent checks recurrence in the next 3 sessions
  (`shared/skills/investigate/SKILL.md` step 10).
- The RCA names the eval, check, or CI job that will show
  recurrence. If no later session is available, that named
  detection artifact is the follow-up owner.
- A later session that sees the same incident type treats it as a
  recurrence and recommends a stronger preventive artifact.
- Unfiled `TODO(incident):` markers stay in the file until someone
  files them via `/incident` in an aitools session.

## Severity

The skill's triage scale matches
`.claude/rules/incident-governance.md` "Severity". Outside aitools
the project rule is not loaded. Use the same scale named in
`shared/skills/investigate/SKILL.md` step 2.

## Expected behaviors

`shared/skills/investigate/tests/expected-behaviors.md` records the
skill's expected triggers and lifecycle coverage, including that
`/investigate` supplements ordinary debugging.
`reference/skills.md` section 4.4 notes that this tests format has no
governing spec.

## Cross-references

- Process: `shared/skills/investigate/SKILL.md`
- Framework: `reference/framework-incident-investigation.md`
- Three-layer governance: `reference/framework-three-layer-governance.md`
- Incident filing: `.claude/skills/incident/SKILL.md`
- Incident governance: `.claude/rules/incident-governance.md`
- Incident governance framework: `reference/framework-incident-governance.md`
- Hook rollout: `.claude/rules/hook-rollout.md`
- Coaching: `shared/claude-shared.md` "Coaching"
- Historical effectiveness copy: `reference/claude-code-effectiveness.md`
- Skills anatomy and tests: `reference/skills.md`
- Index: `reference/README.md`
