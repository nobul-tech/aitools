# Incident Investigation

**Intent**: **Purpose**: Document the framework for investigating what
went wrong, finding root causes, and preventing recurrence. **Scope**:
What safety engineering principles we adopted and why. NOT the
operational investigation steps (those are in the `/investigate` skill).
**Audience**: Agents encountering incidents, framework adoption work.

## Source Discipline

Safety engineering:
- **5 Whys** (Toyota Production System) — iterative root cause
  analysis until reaching a systemic cause
- **Swiss cheese model** (James Reason) — multiple defense layers each
  have holes; incidents occur when holes align
- **Barrier analysis** — evaluate whether a proposed fix would have
  actually prevented the incident

## How We Adopted It

- **Full incident lifecycle** → 10 steps from detection through
  follow-up in the `/investigate` skill. Three-layer check is step 3.
  Barrier analysis is step 6, before corrective action.
- **Contributing factors** → Swiss cheese model applied to our three
  governance layers (prevention, detection, audit)
- **Corrective action** → a specific preventive artifact: a test,
  check, CI action, build action, hook, rule, skill, or other
  harness change that would stop the incident from happening again.
  A coaching reminder is not a corrective action. Recurrence means
  the previous artifact was wrong or incomplete.
- **Barrier analysis** → governance plan decision #17: replay the
  incident with the proposed fix before recommending it; if it
  wouldn't have changed the outcome, it addresses a different
  failure class
- **Recurrence tracking** → same root cause 3+ times = wrong fix.
  Recurrence means the previous preventive artifact was wrong or
  incomplete; recommend a stronger named artifact.

## How It's Maintained

- Effectiveness tracker in dotprofile repo logs incidents. A
  near-miss is logged in the session; the tracker gets an entry
  only when the near-miss is also filed as an incident
  (`reference/investigate-reference.md` "Near-miss logging")
- Follow-up ownership sits with the investigating agent and later
  sessions (`reference/investigate-reference.md` "Follow-up ownership")
- Corrective actions verified in follow-up sessions
- `/investigate` skill teaches the methodology to every session,
  including as a supplement during ordinary debugging. Tool-specific
  debugging stays with the tool skill. `/investigate` is not the
  only debugging mechanism.

## Implementing Artifacts

- `@shared/skills/investigate/SKILL.md` (operational skill)
- `@plans/governance-and-compliance-framework.md` decision #17
- Effectiveness tracker in dotprofile repo (incident data)

## Cross-References

- Framework registry: `/frameworks` skill
- Three-layer governance: `@reference/framework-three-layer-governance.md`
- Incident governance: `@reference/framework-incident-governance.md`
