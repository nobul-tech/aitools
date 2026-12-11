---
name: mission-control
description: "Monitor running missions -- process health, activity,
  work products, deliverable validation. Use when launching competing
  missions, checking mission progress, assessing mission health, or
  deciding whether to FRAGORD a mission. Codifies the 7 ad-hoc
  monitoring patterns that worked in multi-mission operations."
---

## Intent

**Purpose**: Provide structured monitoring for concurrent autonomous
missions -- process health, activity tracking, work product inventory,
deliverable validation, and dashboard health. Codifies the ad-hoc
shell commands that provided actual visibility when dashboards showed
zeros. **Scope**: Monitoring and assessment only. NOT mission
launching (that is the delegating agent's responsibility). NOT
dashboard rendering (see `generate-dashboard.py`). NOT session
lifecycle (see `/scratch` and `/handoff` skills). NOT the running
estimate schema (see the template at
`.aitools/templates/mission-running-estimate.json`). **Audience**:
Any agent operating as a commander over concurrent missions, or any
agent maintaining its own running estimate.

## When to use

Invoke `/mission-control` when ANY of these conditions arise:

- User says `/mission-control` or asks about mission status
- Launching concurrent missions (pre-flight verification)
- Checking whether a running mission is active or stalled
- Assessing mission health across multiple instances
- Deciding whether to FRAGORD (fragmentary order) a mission
- Validating a mission's deliverable after completion
- Setting up a running estimate for a new mission
- User asks about dashboard ports, processes, or health

## The 7 monitoring commands

These commands are the empirically-validated monitoring stack. They
were the ACTUAL monitoring that worked when dashboards showed zeros
during a 3-mission operation (Alpha/Bravo/Charlie, 2026-03-24).

### Layer 1: Infrastructure health (pre-flight)

**Pattern 1: Process discovery**

```bash
ps aux | grep generate-dashboard
```

Reveals which dashboard server processes are running, their PIDs,
which port each is on, and which estimate file each reads. Also
reveals orphaned processes from prior sessions.

Use the dashboard wrapper for managed instances:

```bash
bash scripts/aitools-dashboard.sh --status
```

**Pattern 7: Dashboard health check**

```bash
bash scripts/aitools-dashboard.sh --health-check
```

Two-layer check: HTTP liveness (server responds with 200) AND data
quality (running estimate has all dashboard-expected fields). Exit
code 0 = healthy, 1 = unhealthy or no instances running.

For ad-hoc port checks when instances are not managed:

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:<port>/
```

### Layer 2: Activity monitoring (continuous)

**Pattern 2: Last activity extraction**

Transcript formats and locations vary by harness. Never load a large transcript
whole. Note that `read-session.py` / `read-session-full.py` parse **Claude Code
JSONL only** — they do **not** parse Antigravity JSONL (`"No conversation
exchanges found"`) or Grok Build JSONL (no top-level `"type"` key; returns no
exchanges).

| Harness | Activity check | Calibration & live status |
|---------|---------------|---------------------------|
| **Claude Code** | Write `<scratch>/last-activity.py` (below) and run `tail -1 <transcript>.jsonl \| python3 <scratch>/last-activity.py` | Shows last tool call, response, or assistant message; `read-session.py` works for deeper inspection |
| **Antigravity** | `tail -n 3 ~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl \| jq -r '"\(.step_index) \(.type) \(.created_at)"'` | Calibrate stalls by **`step_index` delta + `created_at` UTC timestamp**; check live state with `manage_subagents` (`Action: "list"`) and `manage_task` (`Action: "list"` / `"status"`) |
| **Grok Build** (`agent` / `grok`) | `tail -n 3 "$AGENT_TRANSCRIPTS/<root-id>/subagents/<id>/<id>.jsonl" \| jq -r '"\(.role // "?") \(.message.content \| type)"'` (or a short Python/Perl scratch script) | Grok Build JSONL uses `{"role":"user"\|"assistant","message":{"content":[...]}}`; headless runs may log only in `$GROK_HOME/agent-host/sessions/<id>/session.sqlite` |

Claude Code `<scratch>/last-activity.py` snippet (write to scratch; the
standing-order guard blocks inline commands of 4+ lines):

```python
import json, sys
d = json.load(sys.stdin)
print(d.get('type','?'), d.get('message',{}).get('content','')[:100]
      if isinstance(d.get('message',{}), dict) else '')
```

Shows the last thing each mission agent did -- its most recent tool
call, response, or assistant message. This is the real-time activity
indicator. See "Finding mission transcripts" below for exact path
layouts across all three harnesses.

**Pattern 3: Progress gauge**

```bash
wc -l <transcript>.jsonl
```

Rough proxy for how much work an agent has done. Higher line counts
indicate more conversation turns. Compare across missions to gauge
relative progress. A mission at 21K lines is deep into reading; one
at 3K lines may have finished quickly or stalled early. In Antigravity,
prefer `step_index` delta and `created_at` timestamps from Pattern 2
(plus `manage_subagents` `list`) over raw line count alone.

### Layer 3: Work product inventory (periodic)

**Pattern 4: Work product inventory**

```bash
ls <scratch-dir>/
```

Lists what files each mission has produced. File names reveal the
approach: `pillar-governance.json` + `pillar-implementation.json`
indicates a generate-then-assemble strategy. `merge-final.py` +
`add-pillar2.py` indicates iterative assembly. This is richer than
any self-reported status.

Markdown files carry the producing mission's name as a prefix
(D-DEL1: `S2-report.md`), so `ls <dir>/S2-*` lists one mission's
Markdown output even in a shared directory. An unprefixed `.md` file
from a mission means its prompt lacked the prefix element, or the
file came from somewhere else -- check before trusting it.

**Pattern 5: Deliverable size and growth**

```bash
wc -c <output-file>
```

Deliverable size is a proxy for completeness. Poll periodically to
see growth rate -- a file growing steadily indicates active writing.
A file that stopped growing may indicate stall or completion.

### Layer 4: Deliverable validation (post-flight)

**Pattern 6: Deliverable validation**

Write the snippet to `<scratch>/validate-output.py` and run
`python3 <scratch>/validate-output.py <output-file>` (no multi-line inline
commands):

```python
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
print(f'Size: {len(json.dumps(d))} chars')
print(f'Top keys: {list(d.keys())}')
for k in d:
    if isinstance(d[k], dict):
        print(f'  {k}: {list(d[k].keys())[:5]}')
    elif isinstance(d[k], list):
        print(f'  {k}: [{len(d[k])} items]')
```

Validates: (1) valid JSON, (2) expected top-level structure,
(3) non-empty sections. This is the acceptance test.

## Pre-flight verification protocol

Before launching concurrent missions, verify ALL of these:

1. **Port availability**: For each assigned port, confirm it is free:
   ```bash
   lsof -iTCP:<port> -sTCP:LISTEN
   ```
   Empty output = available. If occupied, either stop the occupant
   or reassign the port.

2. **Template compliance**: Each mission copies the running estimate
   template and fills in its identity:
   ```bash
   cp .aitools/templates/mission-running-estimate.json \
      <mission-scratch-dir>/running-estimate.json
   ```
   Then replace PLACEHOLDER values with mission-specific data.

3. **Dashboard data quality**: After the mission starts and writes
   its first estimate update, run the health check:
   ```bash
   bash scripts/aitools-dashboard.sh --health-check
   ```
   If unhealthy, fix the estimate before the mission proceeds with
   real work.

4. **Process isolation**: Each mission's scratch directory is clean
   (no leftover files from prior runs).

5. **Monitoring readiness**: The commander can access all dashboards:
   ```bash
   bash scripts/aitools-dashboard.sh --status
   ```

6. **Delegation duty**: Each mission prompt carries the full
   delegation duty (`/delegate` skill), including a mission brief file
   (D-DEL10), verbatim objectives (D-DEL8), the Option (b) read list
   (aitools `shared/rules/delegation-read-list.md`), and a distinct
   name prefix per mission (D-DEL1). Distinct prefixes are what make
   Pattern 4 attribute files to missions. In Antigravity, also confirm
   the prompt and brief `return` node require `send_message` hand-back
   to the parent's `Conversation ID` (plain final text is not relayed).

## Running estimate maintenance

### The template

The running estimate template at
`.aitools/templates/mission-running-estimate.json` contains ALL
fields that `generate-dashboard.py` expects. Missions MUST start
from this template so dashboards never show silent zeros.

### Behavioral update guidance

Agents should update their running estimate at each phase boundary.
This is a behavioral pattern, not a structural enforcement --
decision #35 established that UCIs are ineffective, and the
structural fix (hooks auto-writing) comes with SQLite migration.

Until then, the template + validation + health check create a
structural gate that catches failures early.

**Update pattern** (copy into mission code):

```python
import json

def update_running_estimate(path, phase_description, completed_item=None, delegation=None):
    """Update running estimate with current progress.

    Call at each phase boundary. The running estimate feeds the live
    dashboard -- stale data means the commander has no visibility.
    """
    with open(path) as f:
        est = json.load(f)

    # Update current state
    est['situation']['currentState'] = phase_description

    # Track completed work
    if completed_item:
        est['situation']['completedWork'].append(completed_item)

    # Track delegations
    if delegation:
        est['delegationLog'].append(delegation)

    # Bump version and timestamp
    est['meta']['version'] = est['meta'].get('version', 0) + 1
    from datetime import datetime, timezone
    est['meta']['updated'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

    with open(path, 'w') as f:
        json.dump(est, f, indent=2)
```

**Delegation log entry format** (matches dashboard expectations):

```python
{
    "id": "D1",
    "type": "s2",       # s2 | s3 | s1 | verifier
    "mission": "Audit project rules for coverage gaps",
    "status": "complete",  # running | complete | blocked | failed
    "agentType": "subagent",
    "dutyFulfilled": {
        "identity": True,
        "context": True,
        "output": True,
        "writeBlocked": True,
        "mdPrefix": True,   # D-DEL1: prompt required name-prefixed .md files
        "verify": True
    }
}
```

The dashboard counts whatever keys `dutyFulfilled` holds, so `mdPrefix`
needs no dashboard change.

## Mission health assessment

Use these indicators to assess overall mission health:

| Indicator | Healthy | Warning | Critical |
|-----------|---------|---------|----------|
| Dashboard HTTP | 200 | -- | Non-200 or no response |
| Estimate fields | All present | -- | Missing fields (zeros) |
| Transcript growth | Growing | Flat 5+ min | Flat 15+ min |
| Work products | New files appearing | No new files 10+ min | No files at all |
| Deliverable size | Growing | Flat | Zero or missing |

### When to FRAGORD a mission

Issue a fragmentary order (course correction) when:

- Dashboard shows all zeros after 5+ minutes (schema mismatch)
- Transcript growth stopped but mission is not complete
- Mission is producing files but not the expected deliverable
- Mission took an incorrect architectural approach (visible from
  file names in work product inventory)
- Port conflict detected (mission on wrong port)

A FRAGORD is a targeted correction, not a restart. Inject a message
to the mission agent with the specific fix needed:

- **Claude Code**: `SendMessage` to the delegate's `agentId` (arrives
  at its next tool round; `TaskStop` from the main session only if
  terminating).
- **Antigravity**: Check live state first with `manage_subagents`
  (`Action: "list"`) and `manage_task` (`Action: "list"` / `"status"`).
  Send the FRAGORD with `send_message` (`Recipient` set to the
  delegate's `conversationId`), and tell the delegate to propagate
  corrections to any sub-delegates it already briefed. Use
  `manage_subagents` (`Action: "kill"`) / `manage_task`
  (`Action: "kill"`) only to terminate (killing a subagent deletes its
  `share`/`branch` workspace, so land edits first).
- **Grok Build**: `SendToAgent` with the target agent id (or
  `"parent"` upward).

## Multi-mission dashboard

When operating multiple missions concurrently, use the multi-mission
view to see all missions in a single summary:

```bash
python3 scripts/generate-dashboard.py \
  --multi-dir <parent-dir> \
  --serve --port 8420
```

The `--multi-dir` flag scans the directory for
`*/running-estimate.json` files and renders a summary table showing
mission name, schwerpunkt, delegation count, and overall status.
Click through to individual mission dashboards for detail.

For static generation:

```bash
python3 scripts/generate-dashboard.py \
  --multi-dir <parent-dir> \
  --output multi-dashboard.html
```

## Finding mission transcripts

| Harness | Main & subagent transcript paths | How to identify a mission's transcript | Reader support |
|---------|----------------------------------|----------------------------------------|----------------|
| **Claude Code** | Main: `~/.claude/projects/<project-hash>/<session-uuid>.jsonl`<br>Subagent: `~/.claude/projects/<project-hash>/<parent-uuid>/subagents/agent-<agentId>.jsonl` | Check `.meta.json` `description` (starts with mission name), `ls -t ~/.claude/projects/*/*.jsonl \| head -5`, mtimes, first lines, and file sizes | `read-session.py` / `read-session-full.py` (`~/.aitools/bin/`), plus `<scratch>/last-activity.py` |
| **Antigravity** | Main & subagent (each in its own dir): `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (`transcript_full.jsonl` when `truncated_fields` is present) | Record `conversationId` and `logAbsoluteUri` returned by `invoke_subagent`; list active children with `manage_subagents` (`Action: "list"`); step 0 is `USER_INPUT` (main) or `SYSTEM_MESSAGE` (subagent prompt) | `jq` (e.g. `jq -r '"\(.step_index) \(.type) \(.created_at)"'`) or short Python/Perl script. `read-session.py` does **not** parse Antigravity JSONL |
| **Grok Build** (`agent` / `grok`) | `$AGENT_TRANSCRIPTS` = `$GROK_HOME/agent-host/projects/<encoded-workspace>/agent-transcripts/`<br>Main: `$AGENT_TRANSCRIPTS/<root-id>/<root-id>.jsonl`<br>Subagent: `$AGENT_TRANSCRIPTS/<root-id>/subagents/<id>/<id>.jsonl` (plus flat launcher index `agent-transcripts/<launcher-id>/subagents/<child-id>.jsonl`) | Match `$GROK_SESSION_ID` or the child path printed by `Task`; headless runs may write only `$GROK_HOME/agent-host/sessions/<id>/session.sqlite` | `jq` or short Python/Perl script. `read-session.py` does **not** parse Grok Build JSONL (no top-level `"type"` key) |

## Cross-references

- Running estimate template: `.aitools/templates/mission-running-estimate.json`
- Dashboard generator: `scripts/generate-dashboard.py`
- Dashboard lifecycle: `scripts/aitools-dashboard.sh`
- Session scratch: `/scratch` skill
- Session handoff: `/handoff` skill
- Session planning: `/planning` skill
- Writing mission prompts (delegation duty): `/delegate` skill; aitools `shared/rules/delegation.md`
- Mandatory delegation read list: aitools `shared/rules/delegation-read-list.md`
- Subagent-first execution: aitools `shared/rules/subagent-first.md`
- Harness transcript layouts and agent control: `/tool-ops` skill (aitools `reference/tool-ops-claude-code.md`, `reference/tool-ops-grok-build.md`, `reference/tool-ops-antigravity.md`)
- Governed vocabulary: `/glossary` skill (terms: Schwerpunkt,
  Lagebeurteilung, Reibung; FRAGORD and running estimate are not yet
  governed — file them via `/glossary` if needed)
- UCI ineffectiveness: Decision #35 (running estimate v9)
