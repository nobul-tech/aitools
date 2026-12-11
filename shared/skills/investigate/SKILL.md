---
name: investigate
description: "Investigate when something went wrong. Use when a rule was violated, a deployment failed, a bug recurred, or a process broke down. Covers the full lifecycle: triage, RCA (5 Whys, Swiss cheese model), remediation, corrective actions, barrier analysis, and verification."
---

## Intent

**Purpose**: Provide a structured investigation lifecycle for
incidents -- from detection and triage through root cause analysis,
remediation, corrective action, verification, and dissemination.
Ensures findings become durable improvements, not one-time fixes.
**Scope**: The full investigation process: detection, triage, RCA
(5 Whys, Swiss cheese model, timeline reconstruction), remediation,
corrective action hierarchy (behavioral < structural <
environmental), barrier analysis, verification, and follow-up. NOT
for filing incidents into the incident registry (use the `/incident` skill,
available in aitools sessions only). NOT for governance health
audits. NOT for planning corrective action implementation (use
`/planning` skill).
**Audience**: Any agent responding to something that went wrong or
almost went wrong -- rule violations, deployment failures, recurring
bugs, or process breakdowns.

If the same type of incident recurs after a corrective action, the
corrective action was wrong -- not the person. Structural fixes (hooks,
skills, rules) prevent recurrence. Behavioral coaching alone doesn't.

## Incident Lifecycle

### 1. Detection

How the incident was found:
- Hook blocked a violation (standing-order-guard)
- User reported unexpected behavior
- Check script flagged a failure
- Code review caught an issue
- Near-miss: something almost went wrong but was caught

### 2. Triage

Assess severity and blast radius:
- **Critical**: deployment, data loss, security, cross-machine propagation
- **High**: silent wrong behavior, rule violations in production code
- **Medium**: documentation drift, minor behavioral inconsistency
- **Low**: cleanup, style, future-proofing

(Same scale as aitools `.claude/rules/incident-governance.md` "Severity".)

Does this need immediate mitigation? If so, fix first, investigate after.

### 3. Investigation (RCA)

#### 5 Whys

Ask "why" iteratively until you reach a systemic cause:

1. Why did the deploy fail? → The hook script had a syntax error.
2. Why wasn't the syntax error caught? → No pre-deploy validation ran.
3. Why didn't pre-deploy validation run? → The checklist step was skipped.
4. Why was it skipped? → The commit was rushed after a long session.
5. Why was the session long enough to cause rushing? → No session budget
   convention existed.

The fix isn't "be more careful" (Why 1). The fix is the session budget
convention (Why 5).

#### Contributing factors (Swiss cheese model)

Incidents rarely have a single root cause. Multiple layers of defense
had to fail:

```
Layer 1 (Prevention): Rule existed but was ignored (rule fade)
Layer 2 (Detection): Hook was in observe mode, did not cover this harness, or failed open
Layer 3 (Audit): Check script wasn't run before commit
Layer 4 (Review): User didn't spot the issue in the diff
```

When Layer 2 missed a violation, ask: *Which harnesses does this hook cover? Did it fire or fail open?*

Fix: strengthen the weakest layer, don't just add another rule to
Layer 1.

#### Timeline reconstruction

For complex incidents, build a timeline:

```
T-30m: Session started, plan loaded
T-20m: Batch 1 completed, tests passed
T-10m: Batch 2 started, scope expanded mid-batch
T-5m:  Error-handling rule violated (not noticed)
T-0:   Committed without running check scripts
T+5m:  User reported broken behavior
```

#### Common root cause categories

| Category | Example | Typical fix |
|----------|---------|-------------|
| **Rule fade** | Rule in context but ignored after 2 hours | Smaller batches, verification between |
| **Missing enforcement** | Rule exists but no hook blocks violations | Promote from rule to hook |
| **Scope creep** | Plan expanded mid-session, new code untested | Session budget, batch discipline |
| **Assumption** | "Probably X" without verification | File as incident, ask the user |
| **Tool gap** | No skill for the tool being used | Build the skill |
| **Stale spec** | Rule references deleted file or old behavior | File as incident (`/incident`, aitools sessions only) <!-- TODO(incident): no owner since /audit was removed --> |

#### RCA output format

```markdown
### RCA: <incident title>

**Immediate cause**: <what directly failed>
**Contributing factors**:
1. <factor> (layer: prevention|detection|audit)
2. <factor> (layer: ...)

**Root cause**: <systemic issue at the deepest why>

**Recommended corrective action**:
- Type: behavioral | structural | environmental
- Action: <specific change>
- Verification: <how to confirm the fix works>

**Recurrence risk**: low | medium | high
```

### 4. Remediation

Fix the immediate issue. This is the "make it work now" step.

### 5. Corrective Action

Prevent recurrence. Choose the right type:

| Type | When | Example | Durability |
|------|------|---------|------------|
| **Behavioral** (coaching item) | First occurrence, low severity | "Remember to run check scripts" | Low — fades over time |
| **Structural** (new rule/hook/skill) | Recurrence, or high severity | Hook blocks the bad pattern | High on covered harnesses — verify which harnesses it covers and whether it fires or fails open |
| **Environmental** (tool/config change) | Systemic issue | Permission pre-approval, PATH fix | High — removes the trigger |

**Rule of thumb**: If a coaching item exists and the incident recurred,
escalate to structural. Behavioral fixes that don't hold are not fixes.

### 6. Verification

After implementing the corrective action:
- Can you reproduce the original incident? It should now be blocked/caught.
- Run the scenario that triggered the incident — verify the fix works.
- If structural: verify the hook/skill/rule fires as expected on each target harness and does not fail open.

### 7. Dissemination

Record the incident so others (and future sessions) learn from it:
- **Effectiveness tracker**: Add incident entry (I-number, description,
  RCA, remediation, corrective action)
- **Coaching item**: If behavioral, add to the user/project instruction file's coaching section (e.g., `CLAUDE.md`, `AGENTS.md`, `GEMINI.md`; only on first occurrence — any recurrence escalates to a structural fix)
- **Incident filing**: If a spec deviation, file via `/incident`
  (aitools sessions only)
- **Rule/hook update**: If structural, commit the change

### 8. Follow-up

Check that the corrective action holds:
- In the next 3 sessions: did the same incident type recur?
- Are coaching items with 3+ recurrences flagged? <!-- TODO(incident): no owner since /audit was removed -->
- If the corrective action didn't hold: escalate (behavioral → structural)

## Incident Entry Format

For the effectiveness tracker:

```
### I<N>: <Short title> (<date>)

**What happened**: <description>
**RCA**: <root cause + contributing factors>
**Remediation**: <what was fixed immediately>
**Corrective action**: <behavioral|structural|environmental> — <what was done>
**Recurrence**: <first occurrence | Nth recurrence of I<M>>
**Status**: <open | verified | recurring>
```

## Evaluating Corrective Actions (Barrier Analysis)

Before recommending a fix, test it against the incident that motivated it:

1. **Replay** the timeline with the proposed fix in place
2. **At each decision point**: would the fix have changed the outcome?
3. **If yes** → fix addresses this failure mode. Ship it.
4. **If no** → fix addresses a different class of failure. Ask:
   - Is it still valuable for that other class? (Keep, but don't claim
     it fixes THIS incident)
   - Does the actual failure mode need a different fix type?
     (Information problem → hook. Reasoning problem → skill/coaching.
     Process problem → rule/checklist.)
5. **Document coverage**: "This hook prevents X-class failures on
   <covered harnesses>. It does NOT prevent Y-class failures
   (reasoning/connection) or harnesses where it does not run / fails
   open." State explicitly: *Which harnesses does this hook cover? Did
   it fire or fail open?*

No single mechanism is definitive. The three-layer model acknowledges
this — each layer catches what the previous missed. Evaluate proposed
fixes honestly, don't overclaim.

### Three-layer check

When analyzing a failure, check all three governance layers:

- **Prevention**: Was there a rule with a trigger directive? Did the
  agent have it in context? Was the directive clear and imperative?
- **Detection**: Was there a hook that should have caught the bypass?
  Which harnesses does this hook cover? Did it fire or fail open? If
  not, why not?
- **Audit**: Would an audit-layer check (a check script, CI) have
  flagged this as a gap? If not, what check is missing?

A failure that passes through all three layers reveals a systemic gap.
A failure caught by detection but not prevention reveals a rule gap.
A failure only caught by audit reveals both rule and detection gaps.

## Escalation

- Same root cause category 3+ times → structural fix required
- Contributing factor is "missing hook" → build the hook
- Contributing factor is "missing skill" → build the skill
- Fix didn't hold after verification → wrong fix, re-investigate

## Near-Miss Reporting

Things that almost went wrong but were caught:
- Hook observed a pattern but didn't block (observe mode)
- Code review caught an issue before commit
- User noticed something odd and asked about it

Near-misses are valuable signals. They don't need the full lifecycle,
but logging them in the session helps identify trends. <!-- TODO(incident): no owner since /audit was removed -->

## Cross-References

- Framework: aitools `reference/framework-incident-investigation.md`
- Three-layer governance: aitools `reference/framework-three-layer-governance.md`
- Incident filing: `/incident` skill (aitools sessions only)
