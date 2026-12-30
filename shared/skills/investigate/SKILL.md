---
name: investigate
description: "Use when a rule was violated, a hook blocked a violation, a
  check script flagged a failure, a deployment failed, a bug recurred, a
  process broke down, a near-miss was caught, ordinary debugging of a known
  tool is underway (supplements it; keep tool-specific debugging with the
  tool skill), or the user asks what happened, why something broke, or for a
  postmortem. Not for planned refactoring (/planning) or filing an incident
  (/incident in aitools sessions)."
---

# Investigate

## Intent

### Purpose

Equip every agent to investigate what went wrong or almost went wrong,
find a systemic cause, and leave a corrective action that holds.

### Scope

The investigation process: detection, triage, three-layer check, root
cause analysis (RCA), remediation, barrier analysis, corrective action,
verification, dissemination, and follow-up.

### Audience

Any agent responding to a rule violation, blocked hook, check failure,
deployment failure, recurring bug, process breakdown, near-miss, or
ordinary debugging.

v2.9 (2026-12-29): triggers-only description carries retired trigger
clauses; deployed `~/.aitools/reference/` paths across all repos.
Earlier notes: `~/.aitools/reference/investigate-reference.md`
("Version history").

If the same type of incident recurs after a corrective action, the
corrective action was wrong. A corrective action is specific work
that prevents the issue from happening again.

## When to use

Invoke `/investigate` when ANY of these arise:

- A rule was violated, a hook blocked a violation, or a check script
  flagged a failure
- A deployment failed, a bug recurred, or a process broke down
- The user asks what happened, why something broke, or for a
  postmortem
- A near-miss: something almost went wrong but was caught
- Ordinary debugging of a known tool is underway
- User says `/investigate`

Load `/investigate` to supplement ordinary debugging. Keep
tool-specific debugging with the tool skill. `/investigate` is not
the only debugging mechanism.

Do not invoke it for planned refactoring (`/planning`), or for
filing an incident (`/incident`, aitools sessions only).

## Where the files live

This is a user-level skill, deployed to every repo. The investigation
runs in the current repo.

Supporting references live under `~/.aitools/reference/` on macOS and
Linux (`%USERPROFILE%\.aitools\reference\` on Windows), deployed from
the aitools clone (`repoPath` in `~/.aitools/config.json`, or
`%USERPROFILE%\.aitools\config.json` on Windows):

- Worked Swiss cheese and timeline examples, dissemination
  destinations, near-miss logging, registry-field mapping, and
  follow-up ownership: `~/.aitools/reference/investigate-reference.md`
- Framework sources (5 Whys, Swiss cheese, barrier analysis):
  `~/.aitools/reference/framework-incident-investigation.md`
- Three-layer governance:
  `~/.aitools/reference/framework-three-layer-governance.md`
- Incident governance framework (severity scale and lifecycle):
  `~/.aitools/reference/framework-incident-governance.md`

Read `~/.aitools/reference/investigate-reference.md` when you need a
worked Swiss cheese or timeline example, where to record the incident,
how RCA fields map onto the incident registry, or who owns follow-up.

## Near-miss reporting

Things that almost went wrong but were caught:

- A hook observed a pattern but did not block (observe mode)
- Code review caught an issue before commit
- The user noticed something odd and asked about it

A near-miss still needs RCA far enough to name the hole and a
preventive artifact. Skip only implementation when the commander
asked for investigation only. The session reply logs the near-miss:
what almost happened, the detection source, the hole, and the named
preventive artifact. Do not add an effectiveness-tracker entry for a
near-miss unless it is also filed as an incident. Detail:
`~/.aitools/reference/investigate-reference.md` "Near-miss logging".
An observe-mode hook that saw the pattern is a detection near-miss:
name the hook id, the harnesses it covers, and whether it fired or
failed open.

## Incident lifecycle

Walk detection through follow-up in numbered order, unless the
commander limits the scope. Barrier analysis is step 6 and runs
before corrective action. Implement and commit only when the
commander asked for the fix, not only the investigation. If the
incident needs immediate mitigation, fix first and investigate
after.

### 1. Detection

Record how the incident was found:

- A hook blocked a violation
- The user reported unexpected behavior
- A check script flagged a failure
- Code review caught an issue
- A near-miss: something almost went wrong but was caught

### 2. Triage

Assess severity and blast radius:

- **Critical**: deployment, data loss, security, cross-machine
  propagation
- **High**: silent wrong behavior, rule violations in production code
- **Medium**: documentation drift, minor behavioral inconsistency
- **Low**: cleanup, style, future-proofing

This matches the incident governance severity classification
(`~/.aitools/reference/framework-incident-governance.md`; `/incident`
in aitools sessions). Use the same scale outside aitools.

Does this need immediate mitigation? If so, fix first, investigate
after.

### 3. Three-layer check

When analyzing a failure, check all three governance layers:

- **Prevention**: Was there a rule with a trigger directive? Did
  the agent have it in context? Was the directive clear and
  imperative?
- **Detection**: Was there a hook that should have caught the
  bypass? Which harnesses does this hook cover? Did it fire or
  fail open? If not, why not?
- **Audit**: Would an audit-layer check (a check script, CI) have
  flagged this as a gap? If not, what check is missing?

A failure that passes through all three layers reveals a systemic
gap. A failure caught by detection but not prevention reveals a
rule gap. A failure only caught by audit reveals both rule and
detection gaps.

### 4. Investigation (RCA)

#### 5 Whys

Ask "why" until you reach a systemic cause. Stop at a cause you can
change in the harness, the environment, or the process. A coaching
reminder is not a systemic cause.

1. Why did the deploy fail? The hook script had a syntax error.
2. Why wasn't the syntax error caught? No pre-deploy validation ran.
3. Why didn't pre-deploy validation run? The checklist step was skipped.
4. Why was it skipped? The commit was rushed after a long session.
5. Why was the session long enough to cause rushing? No check refused
   the commit when pre-deploy validation had not run.

The fix is not a session-budget reminder. The fix is a named
artifact that makes the skipped validation fail closed, for example
a `check-pre-commit` step that refuses a commit when the pre-deploy
validation did not run, or a `/planning` skill step that stops the
batch when the session budget is exceeded. Name the file. "Be more
careful" (Why 1) is not a fix.

#### Contributing factors (Swiss cheese model)

Incidents rarely have a single root cause. Multiple layers of defense
had to fail. Name each failed layer (prevention, detection, audit,
review) and the hole in it.

When a detection-layer hook missed a violation, ask: which harnesses
does this hook cover? Did it fire or fail open?

Strengthen the weakest layer. Adding another rule to prevention does
not close a detection or audit hole.

Worked example: `~/.aitools/reference/investigate-reference.md`
"Swiss cheese example".

#### Timeline reconstruction

For a complex incident, build a timeline from the last known good
state through detection. Mark the decision points where a different
action would have changed the outcome.

Worked example: `~/.aitools/reference/investigate-reference.md`
"Timeline example".

#### Common root cause categories

| Category | Example | Typical fix |
| --- | --- | --- |
| **Rule fade** | Rule in context but ignored after 2 hours | A check, hook, or CI job that fails when the skipped step is missing |
| **Missing enforcement** | Rule exists but no hook blocks violations | Promote from rule to hook; name the hook id |
| **Scope creep** | Plan expanded mid-session, new code untested | A `/planning` skill step or check that refuses an untested mid-batch expansion; name the file |
| **Assumption** | "Probably X" without verification | A test or check that fails on the unverified claim; name the file |
| **Tool gap** | No skill for the tool being used | Build the skill; name `~/.aitools/skills/<name>/SKILL.md` (or the target skill path) |
| **Stale spec** | Rule references deleted file or old behavior | Correct the named rule or reference file |

A typical fix that does not name a file, test, check step, CI job,
or hook id is not a corrective action.

#### RCA output format

```markdown
### RCA: <incident title>

**Immediate cause**: <what directly failed>
**Contributing factors**:
1. <factor> (layer: prevention|detection|audit)
2. <factor> (layer: ...)

**Root cause**: <systemic issue at the deepest why>

**Recommended corrective action**:
- Work: <test | check | CI | build | hook | rule | skill | other>
- Artifact: <required path, test name, check step, CI job, or hook id>
- Layer: prevention | detection | audit
- Verification: <how to confirm the original incident is blocked or caught>
- Follow-up detection: <eval, check, or CI job that will show recurrence>

If the commander said not to change files, still fill Artifact with
the file that should change. Recommending is this skill. Editing is
`/planning` or the later implementation step.

**Recurrence risk**: low | medium | high
```

### 5. Remediation

Fix the immediate issue. This is the "make it work now" step.
Remediation is not the corrective action. When the commander asked
for investigation only, name the remediation and do not edit.

### 6. Barrier analysis

Before recommending a fix, test it against the incident that
motivated it:

1. **Replay** the timeline with the proposed fix in place
2. **At each decision point**: would the fix have changed the
   outcome?
3. **If yes**: the fix addresses this failure mode. When the
   commander asked for investigation only, name that result and do
   not ship. Otherwise ship it.
4. **If no**: the fix addresses a different class of failure. Ask:
   - Is it still valuable for that other class? Keep it, and do
     not claim it fixes THIS incident.
   - Does the actual failure mode need a different artifact?
     Information problem: hook or check. Reasoning problem: named
     skill step or named rule file. Process problem: named rule
     file, named skill step, test, check, or CI job.
5. **Document coverage**: "This hook prevents X-class failures on
   `<covered harnesses>`. It does not prevent Y-class failures
   (reasoning/connection) or harnesses where it does not run or
   fails open." State which harnesses the hook covers, and whether
   it fired or failed open.

No single mechanism is definitive. Evaluate proposed fixes honestly.

### 7. Corrective action

Prevent recurrence. Recommend specific work that would have stopped
this incident, or would catch it the next time before it ships.

Name the artifact to build or change. Prefer work that fails closed
without relying on an agent remembering a reminder. A rule or skill
recommendation names the file and the sentence or step to add.
Tightening wording that an agent must remember is still a reminder.

| Kind of work | When it fits | Example |
| --- | --- | --- |
| **Test** | The failure is a missing or weak assertion | Add a unit, eval, or regression case that reproduces the incident |
| **Check** | A repo check should have flagged it | Add a `check-pre-commit` or `check-pre-push` step |
| **CI action** | The gap only shows after push | Add or tighten a job in `<repo>/.github/workflows/` |
| **Build action** | The build should refuse the bad state | Fail the build when the invariant is broken |
| **Hook** | The bad tool call or event can be detected live | Add or widen a hook; name harness coverage and fail-open behavior |
| **Rule or skill** | Agents lacked a written process | Add a trigger directive to a named rule file, or a numbered step to a named `SKILL.md`. A CLAUDE.md coaching bullet is not a rule |
| **Other harness work** | Config, PATH, permissions, or deploy created the trigger | Change the tool or config that made the failure possible |

For each recommendation, state:

- the exact artifact (file, test name, check step, hook id, CI job)
- the failed layer it closes (prevention, detection, or audit)
- how verification will prove the original incident is now blocked
  or caught

A coaching reminder is not a corrective action on first occurrence
or on recurrence. If a reminder already exists, replace it with one
of the artifacts above. Match the work to the weakest failed layer:
a detection or audit hole is not closed by another prevention rule.

### 8. Verification

After implementing the corrective action:

- Test, check, CI job, build action, or hook: the original incident
  is blocked or caught. Run it. Confirm it fails on the original
  bad state and passes on the fix. For a hook, name harness
  coverage and fail-open behavior.
- Rule or skill: the new trigger or step is in the named file, and
  a later eval or check fails if that sentence is removed. A
  re-read of the rule is not verification.
- Run the scenario that triggered the incident and verify the fix
  works.

On a recommend-only investigation, write the verification plan. Do
not claim the incident is blocked.

### 9. Dissemination

Record the incident so later sessions learn from it. Destinations
and the effectiveness-tracker entry format:
`~/.aitools/reference/investigate-reference.md` "Dissemination".

- **Effectiveness tracker**: add an incident entry when the user
  repo is reachable. A near-miss gets a tracker entry only when it
  is also filed as an incident.
- **Incident filing**: if this is a spec deviation, file via
  `/incident` (aitools sessions only)
- **Preventive artifact**: commit the recommended test, check, CI
  action, build action, hook, rule, skill, or other harness change
  through the repo's normal shipping path. Hook changes follow
  observe-then-enforce. When the commander asked for investigation
  only, name the shipping path and do not commit.

### 10. Follow-up

Check that the corrective action holds:

- In the next 3 sessions: did the same incident type recur?
- The RCA names the eval, check, or CI job that will show
  recurrence. If no later session is available, that named
  detection artifact is the follow-up owner.
- If the corrective action did not hold: the preventive artifact
  was wrong or incomplete. Re-investigate and recommend a stronger
  test, check, CI action, build action, hook, rule, skill, or other
  harness change.

The investigating agent, and later sessions that see the recurrence,
own this check. Detail: `~/.aitools/reference/investigate-reference.md`
"Follow-up ownership".

## Escalation

- Same root cause category 3+ times: recommend a stronger preventive
  artifact (test, check, CI, build, hook, rule, or skill)
- Contributing factor is "missing hook": build the hook
- Contributing factor is "missing skill": build the skill
- Contributing factor is "missing test or check": add the test,
  check, CI job, or build action
- Fix did not hold after verification: wrong fix, re-investigate

## Common failures

| Excuse or miss | What to do instead |
| --- | --- |
| "The deploy failed because someone was careless." | Run 5 Whys to a systemic cause. Carelessness is Why 1. |
| "I'll add another rule so this cannot happen." | Check which layer failed. A detection or audit hole is not closed by another prevention rule. |
| "A coaching item is enough; it happened once." | Recommend a specific test, check, CI action, build action, hook, rule, skill, or other harness change that would prevent the next occurrence. |
| "The hook exists, so detection held." | Ask which harnesses the hook covers, and whether it fired or failed open. |
| "I'll file this with `/incident` and skip RCA." | Investigate first. Filing records the deficiency; it does not find the cause. |
| "I'll plan the fix in this skill." | Recommend the corrective action. Planning the implementation is `/planning`. |
| "This is ordinary debugging." | Load `/investigate` as a supplement. Keep tool-specific debugging with the tool skill. `/investigate` is not the only debugging mechanism. |
| "I'll just log the near-miss." | Name the hole and a preventive artifact. |
| "I'll add a tracker entry for the near-miss." | Log it in the session reply. Add a tracker entry only if it is also filed as an incident. |

## Red flags

Stop and re-run the matching step if you are about to:

- stop 5 Whys at a person or at "be more careful"
- recommend a fix that barrier analysis shows would not have
  changed this outcome, and claim it fixes this incident
- recommend a coaching reminder instead of a preventive artifact
- name a corrective action that is not a named test, check step, CI
  job, hook id, rule file, `SKILL.md` step, or config/deploy artifact
- leave any incident, including a first occurrence or a near-miss,
  without a named test, check, CI action, build action, hook,
  rule, skill, or other harness change
- treat a hook as covering a harness you did not check
- skip dissemination, so the next session cannot see the RCA
- add a tracker entry for a near-miss that was not filed as an
  incident
- log a near-miss without a named preventive artifact
- file or plan instead of investigating
- skip `/investigate` during ordinary debugging
- treat `/investigate` as the only debugging mechanism

## Cross-references

- Worked Swiss cheese and timeline examples, dissemination,
  registry fields, follow-up:
  `~/.aitools/reference/investigate-reference.md`
- Framework: `~/.aitools/reference/framework-incident-investigation.md`
- Three-layer governance:
  `~/.aitools/reference/framework-three-layer-governance.md`
- Incident governance framework:
  `~/.aitools/reference/framework-incident-governance.md`
  (use `/incident` in aitools sessions)
- Incident filing: `/incident` skill (aitools sessions only)
- Planning corrective-action implementation: `/planning` skill
- Eval prompts: `evals/evals.json`
