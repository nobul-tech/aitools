# /investigate expected behaviors

## Intent

### Purpose

Record the expected auto-trigger conditions, exclusions, lifecycle
coverage, and escalation behavior for the `/investigate` skill.

### Scope

Expected behavioral assertions for `/investigate` trigger detection,
ten-step lifecycle walk, and recurrence escalation.

### Audience

Agents maintaining, auditing, or writing evaluation scenarios for
`/investigate`.

## Auto-trigger tests

Should auto-load when:

- Something went wrong (error, rule violation, blocked hook, check
  failure, failed deployment)
- User says "what happened?" or "why did this break?"
- User asks for a postmortem
- A recurring bug is identified
- A near-miss was caught
- Ordinary debugging is underway

Ordinary debugging still uses the tool skill. `/investigate`
supplements that debugging and is not the only mechanism.

Should NOT auto-load for:

- Planned refactoring (that's `/planning`)
- Filing an incident (that's `/incident`, aitools sessions only)

## Lifecycle coverage

- Should walk detection through corrective-action recommendation,
  then verification criteria, dissemination, and follow-up ownership
- First occurrence still names a preventive artifact
- Near-miss still names a preventive artifact
- Near-miss is logged in the session; no tracker entry unless filed
  as an incident
- The walk is steps 1-10 in order unless the commander limits scope
- RCA techniques (5 Whys, Swiss cheese, timeline) are step 4
- Barrier analysis is lifecycle step 6, before recommending
  corrective actions
- Should recommend a specific preventive artifact (test, check, CI
  action, build action, hook, rule, skill, or other harness change)
- Worked Swiss cheese and timeline examples, and dissemination
  destinations, live in `~/.aitools/reference/investigate-reference.md`
  (`%USERPROFILE%\.aitools\reference\investigate-reference.md` on
  Windows)

## Escalation

- Any occurrence → recommend a specific preventive artifact
- Recurrence → the previous artifact was wrong or incomplete; recommend
  a stronger test, check, CI action, build action, hook, rule, or skill
- 3+ occurrences of the same root cause → structural prevention is
  required
