# Mission control reference

**Intent**: **Purpose**: Hold the `/mission-control` material that is not needed to run the monitoring process: version history, origin of the seven checks, command catalog, snippets, transcript lookup, dashboard fields, running-estimate update pattern, and FRAGORD send methods. **Scope**: Reference detail moved out of `shared/skills/mission-control/SKILL.md`. NOT the monitoring process (`shared/skills/mission-control/SKILL.md`). NOT dashboard rendering (`scripts/generate-dashboard.py`). NOT per-harness ops catalogs (`reference/tool-ops-claude-code.md`, `reference/tool-ops-grok-build.md`, `reference/tool-ops-antigravity.md`). **Audience**: An agent running `/mission-control` that needs a command, snippet, path, dashboard field, or FRAGORD send method.

v1.2 (2026-12-19). Split from `/mission-control`. A version, not a draft (D-DEL5). v1.1 records RFI 1170-1 and the Cursor IDE transcript path found in the evals. v1.2 adds a table of contents.

The skill holds the monitoring process. This file holds the commands, snippets, and harness methods the skill points to. Never load a large transcript whole.

## Contents

- Version history
- Origin of the seven checks
- Where the files live
- Pre-flight commands
- Monitoring commands
- Finding mission transcripts
- Dashboard fields
- Running estimate
- Sending a FRAGORD
- Multi-mission dashboard
- Cross-references

## Version history

- **v1.0**, origin of the skill (RELEASE_NOTES v0.89.0 records the later multi-harness rewrite). Seven ad-hoc monitoring patterns from a 3-mission operation (Alpha/Bravo/Charlie, 2026-03-24), when dashboards showed zeros.
- **v1.1**, 2026-12-11 (PR #219, mission `1d6c-26-w2-1-planning-mc`): Pattern 2 and "Finding mission transcripts" gained Claude Code, Grok Build, and Antigravity layouts; FRAGORD send methods gained Antigravity and Grok Build; `read-session.py` documented as Claude Code JSONL only.
- **v2.0**, 2026-12-19: process stays in the skill; this reference holds the catalog, snippets, transcript lookup, dashboard fields, and FRAGORD send methods.
- **v2.1**, 2026-12-19: commander RFI 1170-1: keep monitoring dashboard JSON until a SQLite dashboard ships. Eval runs found Cursor IDE transcripts at `~/.cursor/projects/<encoded-workspace>/agent-transcripts/<root-id>/subagents/<id>.jsonl`; the lookup table now names that live path beside the grok-host layout.
- **v1.2** of this reference, 2026-12-19: table of contents added after adversarial review (`skill-creator`: reference files over 300 lines get a table of contents).

## Origin of the seven checks

The seven checks were the monitoring that worked when dashboards showed zeros during Alpha/Bravo/Charlie (2026-03-24). They remain the stack because a dashboard can be live and still show zeros when the estimate schema does not match.

| Pattern | Layer | Check |
| --- | --- | --- |
| 1 | Infrastructure | Process discovery |
| 7 | Infrastructure | Dashboard health check |
| 2 | Activity | Last activity extraction |
| 3 | Activity | Progress gauge |
| 4 | Work products | Work product inventory |
| 5 | Work products | Deliverable size and growth |
| 6 | Deliverable | Deliverable validation |

## Where the files live

Same resolution as the skill: aitools clone; otherwise `repoPath` in `~/.aitools/config.json`; otherwise `~/.aitools/reference/` for this file and the tool-ops references. Scripts and the template live in the clone.

| Artifact | Path |
| --- | --- |
| Skill | `shared/skills/mission-control/SKILL.md` |
| This reference | `reference/mc-reference.md` (deployed copy: `~/.aitools/reference/mc-reference.md`) |
| Template | `.aitools/templates/mission-running-estimate.json` |
| Dashboard generator | `scripts/generate-dashboard.py` |
| Dashboard lifecycle (macOS/Linux) | `scripts/aitools-dashboard.sh` |
| Dashboard lifecycle (Windows) | `scripts/aitools-dashboard.ps1` |
| Claude Code transcript reader | `~/.aitools/bin/read-session.py`, `read-session-full.py` |

## Pre-flight commands

macOS / Linux:

```bash
lsof -iTCP:<port> -sTCP:LISTEN
```

Empty output means the port is free.

```bash
cp .aitools/templates/mission-running-estimate.json \
  <mission-scratch-dir>/running-estimate.json
```

```bash
bash scripts/aitools-dashboard.sh --health-check
bash scripts/aitools-dashboard.sh --status
```

Windows:

```powershell
Get-NetTCPConnection -LocalPort <port> -State Listen -ErrorAction SilentlyContinue
```

```powershell
Copy-Item .aitools/templates/mission-running-estimate.json <mission-scratch-dir>/running-estimate.json
pwsh -NoProfile -File scripts/aitools-dashboard.ps1 -HealthCheck
pwsh -NoProfile -File scripts/aitools-dashboard.ps1 -Status
```

## Monitoring commands

### Layer 1: Infrastructure health

Process discovery (macOS / Linux):

```bash
ps aux | grep generate-dashboard
```

Shows dashboard PIDs, ports, estimate files, and orphans from prior sessions. Prefer the managed wrapper when instances were started through it:

```bash
bash scripts/aitools-dashboard.sh --status
```

Windows:

```powershell
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*generate-dashboard*' }
pwsh -NoProfile -File scripts/aitools-dashboard.ps1 -Status
```

Health check: HTTP liveness (200) and data quality (dashboard-expected fields present). Exit 0 = healthy; 1 = unhealthy or no instances.

```bash
bash scripts/aitools-dashboard.sh --health-check
```

```powershell
pwsh -NoProfile -File scripts/aitools-dashboard.ps1 -HealthCheck
```

Ad-hoc port check when the instance is unmanaged:

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:<port>/
```

```powershell
(Invoke-WebRequest -Uri http://localhost:<port>/ -UseBasicParsing).StatusCode
```

### Layer 2: Activity monitoring

`read-session.py` / `read-session-full.py` parse Claude Code JSONL only. They do not parse Antigravity JSONL (`"No conversation exchanges found"`) or Grok Build JSONL (no top-level `"type"` key).

| Harness | Activity check | Calibration and live status |
| --- | --- | --- |
| Claude Code | Write `<scratch>/last-activity.py` (below) and run `tail -1 <transcript>.jsonl \| python3 <scratch>/last-activity.py` | Last tool call, response, or assistant message; `read-session.py` for deeper inspection |
| Antigravity | `tail -n 3 ~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl \| jq -r '"\(.step_index) \(.type) \(.created_at)"'` | Stall by `step_index` delta + `created_at`; live state with `manage_subagents` (`Action: "list"`) and `manage_task` (`Action: "list"` / `"status"`) |
| Grok Build (`agent` / `grok`) | Prefer the live file that exists. Nested grok-host path: `tail -n 3 "$AGENT_TRANSCRIPTS/<root-id>/subagents/<id>/<id>.jsonl"`. Cursor IDE path observed 2026-12-19: `~/.cursor/projects/<encoded-workspace>/agent-transcripts/<root-id>/subagents/<id>.jsonl`. Use `jq` or a short Python/Perl scratch script | JSONL is `{"role":"user"\|"assistant","message":{"content":[...]}}`; headless runs may log only in `$GROK_HOME/agent-host/sessions/<id>/session.sqlite` |

Claude Code `<scratch>/last-activity.py`:

```python
import json, sys
d = json.load(sys.stdin)
print(d.get('type','?'), d.get('message',{}).get('content','')[:100]
      if isinstance(d.get('message',{}), dict) else '')
```

Progress gauge:

```bash
wc -l <transcript>.jsonl
```

```powershell
(Get-Content <transcript>.jsonl).Count
```

Line count is a rough proxy for turns. Compare across missions. In Antigravity, prefer `step_index` delta and `created_at` over raw line count.

### Layer 3: Work product inventory

```bash
ls <scratch-dir>/
```

```powershell
Get-ChildItem <scratch-dir>
```

File names show the approach. Markdown files carry the producing mission's name as a prefix (D-DEL1: `S2-report.md`), so `ls <dir>/S2-*` lists one mission's Markdown output in a shared directory.

Deliverable size:

```bash
wc -c <output-file>
```

```powershell
(Get-Item <output-file>).Length
```

Poll periodically. Steady growth means active writing. A file that stopped growing may be stalled or complete.

### Layer 4: Deliverable validation

Write `<scratch>/validate-output.py` and run `python3 <scratch>/validate-output.py <output-file>`:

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

This checks valid JSON, expected top-level structure, and non-empty sections. Use the brief's acceptance test when it names one.

## Finding mission transcripts

Full layouts: the tool-ops file for the harness. Short lookup:

| Harness | Main and subagent paths | How to identify a mission transcript | Reader |
| --- | --- | --- | --- |
| Claude Code | Main: `~/.claude/projects/<project-hash>/<session-uuid>.jsonl`. Subagent: `~/.claude/projects/<project-hash>/<parent-uuid>/subagents/agent-<agentId>.jsonl` | `.meta.json` `description` (starts with mission name); mtimes; first lines; file sizes | `read-session.py` / `read-session-full.py`, plus `<scratch>/last-activity.py` |
| Antigravity | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (`transcript_full.jsonl` when `truncated_fields` is present) | Record `conversationId` and `logAbsoluteUri` from `invoke_subagent`; `manage_subagents` (`Action: "list"`); step 0 is `USER_INPUT` (main) or `SYSTEM_MESSAGE` (subagent) | `jq` or a short Python/Perl script. `read-session.py` does not parse Antigravity JSONL |
| Grok Build | grok-host: `$AGENT_TRANSCRIPTS` = `$GROK_HOME/agent-host/projects/<encoded-workspace>/agent-transcripts/`. Main: `$AGENT_TRANSCRIPTS/<root-id>/<root-id>.jsonl`. Subagent: `$AGENT_TRANSCRIPTS/<root-id>/subagents/<id>/<id>.jsonl` (plus flat launcher index). Cursor IDE, observed 2026-12-19 on session `0aae1170-9`: main `~/.cursor/projects/<encoded-workspace>/agent-transcripts/<root-id>/<root-id>.jsonl`; subagent `.../subagents/<id>.jsonl` | Match `$GROK_SESSION_ID`, the child path printed by `Task`, or the live files that exist; headless runs may write only `session.sqlite` | `jq` or a short Python/Perl script. `read-session.py` does not parse Grok Build JSONL |

Detail: `reference/tool-ops-claude-code.md` "Delegate Identity, Transcripts and Control"; `reference/tool-ops-antigravity.md` "Delegation and Subagent Behavior"; `reference/tool-ops-grok-build.md` "Sessions and transcripts".

## Dashboard fields

`validate_estimate_fields()` in `scripts/generate-dashboard.py` warns when these are missing. Missing fields render as zeros:

- Top-level: `delegationLog`, `findings`, `openThreads`
- Nested: `situation`, and under it `decisions`, `assumptions`, `deviations`, `facts`

The template also carries `meta`, `schwerpunkt`, `situation.currentState`, `situation.completedWork`, `conclusions`, and `m12AssumptionVerification`. The dashboard reads `schwerpunkt` and `situation.currentState` for display. The glossary term **running estimate** names the session SQLite record (issue #180). Commander, 2026-12-19 (RFI 1170-1): `/mission-control` keeps monitoring the dashboard JSON estimate files until a SQLite dashboard ships.

## Running estimate

The template at `.aitools/templates/mission-running-estimate.json` contains the fields `generate-dashboard.py` expects. Missions start from this template. That JSON file is the dashboard estimate `/mission-control` monitors. It is not the glossary **running estimate** (session SQLite, issue #180). Keep monitoring the JSON until a SQLite dashboard ships (commander, 2026-12-19, RFI 1170-1).

Decision #35 recorded that UCI reminders did not keep estimates current. Until hooks write the estimate, update it at each phase boundary.

Update pattern (write to a scratch script if it is part of a longer command):

```python
import json
from datetime import datetime, timezone

def update_running_estimate(path, phase_description, completed_item=None, delegation=None):
    """Update running estimate with current progress.

    Call at each phase boundary. The running estimate feeds the live
    dashboard -- stale data means the commander has no visibility.
    """
    with open(path) as f:
        est = json.load(f)

    est['situation']['currentState'] = phase_description

    if completed_item:
        est['situation']['completedWork'].append(completed_item)

    if delegation:
        est['delegationLog'].append(delegation)

    est['meta']['version'] = est['meta'].get('version', 0) + 1
    est['meta']['updated'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

    with open(path, 'w') as f:
        json.dump(est, f, indent=2)
```

Delegation log entry (dashboard counts whatever keys `dutyFulfilled` holds):

```python
{
    "id": "D1",
    "type": "s2",
    "mission": "Audit project rules for coverage gaps",
    "status": "complete",
    "agentType": "subagent",
    "dutyFulfilled": {
        "identity": True,
        "context": True,
        "output": True,
        "writeBlocked": True,
        "mdPrefix": True,
        "verify": True
    }
}
```

`type`: `s2` | `s3` | `s1` | `verifier`. `status`: `running` | `complete` | `blocked` | `failed`.

The tracked session file `.aitools/channel/running-estimate.json` uses a different schema from the mission template. Do not copy one onto the other.

## Sending a FRAGORD

A FRAGORD is a targeted correction. Inject the specific fix:

- **Claude Code**: `SendMessage` to the delegate's `agentId` (arrives at its next tool round). `TaskStop` from the main session only if terminating.
- **Antigravity**: Check live state with `manage_subagents` (`Action: "list"`) and `manage_task` (`Action: "list"` / `"status"`). Send with `send_message` (`Recipient` = the delegate's `conversationId`). Tell the delegate to propagate corrections to sub-delegates it already briefed. `manage_subagents` (`Action: "kill"`) / `manage_task` (`Action: "kill"`) only to terminate; killing a subagent deletes its `share`/`branch` workspace, so land edits first.
- **Grok Build**: `SendToAgent` with the target agent id (or `"parent"` upward).

Harness control detail: `/tool-ops` and the tool-ops file for the harness in use.

## Multi-mission dashboard

```bash
python3 scripts/generate-dashboard.py \
  --multi-dir <parent-dir> \
  --serve --port 8420
```

`--multi-dir` scans for `*/running-estimate.json` and renders mission name, main effort (`schwerpunkt` in the JSON), delegation count, and status. Click through for a single mission.

Static generation:

```bash
python3 scripts/generate-dashboard.py \
  --multi-dir <parent-dir> \
  --output multi-dashboard.html
```

On Windows use `python` when that is the interpreter on PATH.

## Cross-references

- Monitoring process: `shared/skills/mission-control/SKILL.md`
- Eval prompts: `shared/skills/mission-control/evals/evals.json`
- Template: `.aitools/templates/mission-running-estimate.json`
- Dashboard generator: `scripts/generate-dashboard.py`
- Dashboard lifecycle: `scripts/aitools-dashboard.sh`, `scripts/aitools-dashboard.ps1`
- Scratch: `shared/skills/scratch/SKILL.md`
- Delegation: `shared/skills/delegate/SKILL.md`, `shared/rules/delegation.md`
- Claude Code ops: `reference/tool-ops-claude-code.md`
- Grok Build ops: `reference/tool-ops-grok-build.md`
- Antigravity ops: `reference/tool-ops-antigravity.md`
- Glossary: `.claude/skills/glossary/SKILL.md` (`running estimate`; FRAGORD is not governed)
- Index: `reference/README.md`
