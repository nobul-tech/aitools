---
name: harvest
description: "Manage the artifact harvesting lifecycle — harvest
  session artifacts, evaluate for promotion, review for generalization,
  prune stale items. Use when harvesting code from .scratch/, reviewing
  harvesting/ contents, promoting artifacts, or running generalization
  analysis."
---

## Intent

**Purpose**: Implement the artifact harvesting lifecycle — moving
artifacts from ephemeral scratch to tracked harvesting, evaluating
promotion candidates, running generalization analysis, and managing
the harvest manifest. **Scope**: The harvesting process, manifest
operations, promotion workflow, and generalization review. NOT the
harvest, prune and promotion criteria, the source discipline or the
hook mechanism (aitools `reference/artifact-harvesting.md`). NOT the
ephemeral scratch pattern (`/scratch` skill).
**Audience**: Any agent harvesting session artifacts, evaluating
candidates, or running generalization reviews.

## Where the files live

This is a user-level skill: `aitools install` deploys it to
`~/.claude/skills/` and `~/.cursor/skills/` (and
`~/.gemini/config/plugins/aitools/skills/` once Antigravity fan-out
ships; in Antigravity today, load via `read_file` — see aitools
`reference/tool-ops-antigravity.md`), so it is available in every repo.
Its source is `shared/skills/harvest/` in the aitools repo.

- `.scratch/`, `harvesting/` and `harvesting/harvest-manifest.json` belong
  to the **current** repo (harvesting runs in every project). In aitools the
  manifest is gitignored: each machine keeps its own (commander, 2026-11-13).
- The governance and inventory paths (`.claude/rules/`, `reference/`,
  `scripts/`, `shared/skills/`) are in the aitools clone: on aitools they
  resolve from the repo root; elsewhere use the clone named by `repoPath` in
  `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on Windows).
  A promotion into the harness is a change to that clone.

## Harvesting an artifact

When a session produces reusable code, prompts, or patterns:

1. Copy (do not move) the file from `.scratch/session-<id>/` to
   `harvesting/`; the SessionEnd/SessionStart harvester does this
   automatically for every non-ephemeral top-level file.
2. Name: `<UTC date>_session-<id10>_<original name>` (the harvester adds
   `_<n>_` on a name collision).
3. The manifest entry in `@harvesting/harvest-manifest.json` is written by
   the harvester (`type` defaults to `code`, `description` to
   "Auto-harvested from session scratch", `pruneAfter` = harvested + 30
   days); correct `description`, `type` (code | prompt | research |
   pattern) and `language` (python | bash | powershell | markdown | null)
   by hand when you promote.
4. Commit the artifact (and the manifest update, in a repo that tracks the
   manifest; aitools does not)

**Harnesses without `SessionEnd` (e.g., Antigravity):** Antigravity has
no `SessionEnd` lifecycle event, so `harvest-session`
(`shared/hooks/ait_hooks/hooks/harvest_session.py` via
`shared/hooks/dispatch.py`) does not run automatically on exit (aitools
`reference/tool-ops-antigravity.md` "Known Gaps and Untested Areas"). To
harvest an Antigravity session's scratch directory manually, run
`ait-harvest.py` from the repo root (deployed to
`~/.aitools/bin/ait-harvest.py`, or run from the aitools clone at
`<repoPath>/scripts/ait-harvest.py`):

- macOS / Linux (bash):
  `python3 ~/.aitools/bin/ait-harvest.py harvest --session <id> --cwd <repo>`
- Windows (PowerShell):
  `python "$env:USERPROFILE\.aitools\bin\ait-harvest.py" harvest --session <id> --cwd <repo>`

Alternatively, rely on the next `SessionStart` `session-catchup`
(`shared/hooks/ait_hooks/hooks/session_catchup.py` via
`shared/hooks/dispatch.py`) run to sweep unmarked `.scratch/session-*`
directories.

## Manifest schema

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "governance": "reference/artifact-harvesting.md",
    "skill": "/harvest",
    "lastAudit": "YYYY-MM-DD"
  },
  "artifacts": {
    "YYYY-MM-DD_name.ext": {
      "harvested": "YYYY-MM-DD",
      "session": "project/YYYY-MM-DD_prefix",
      "description": "What problem this solved",
      "type": "code",
      "language": "python",
      "status": "harvested",
      "promotedTo": null,
      "pruneAfter": "YYYY-MM-DD"
    }
  }
}
```

The harvester itself creates only `{"schemaVersion": "1.0", "lastAudit":
null}` in `meta`; `governance` and `skill` are optional, hand-maintained
keys.

Status lifecycle: `harvested` → `candidate` → `promoted` | `pruned`

## Evaluating artifacts (SessionStart)

At `SessionStart` (`session-catchup` — `shared/hooks/ait_hooks/hooks/session_catchup.py`
via `shared/hooks/dispatch.py` → `~/.aitools/bin/ait-harvest.py catchup`),
entries past `pruneAfter` (harvested + 30 days) whose status is not
`promoted`/`pruned` are re-classified: referenced in git history under
`harvesting/` → `candidate`; otherwise → `pruned`. Pruning only changes the
manifest status; the file stays in `harvesting/` until removed by hand.
There is no "keep" flag and no 7-day rule yet (the criteria in aitools
`reference/artifact-harvesting.md` section 3 are ahead of the code).
`meta.lastAudit` is updated when anything changes. No KPI is shipped.
On harnesses where `session-catchup` is not yet deployed or active,
invoke `ait-harvest.py catchup --cwd <repo>` manually.

## Promoting an artifact

When a candidate is approved for promotion:

1. Determine target location:
   - Utility script → `scripts/`
   - Check/audit logic → integrate into check scripts
   - Skill pattern → `.claude/skills/` or `shared/skills/`
   - Shell alias → `shared/shell/`
2. Move or refactor the artifact to its target
3. Update manifest: `status: "promoted"`, `promotedTo: "<path>"`
4. The artifact file stays in `harvesting/` as a record (or delete
   if fully absorbed — user's choice)

## Pruning

Auto-pruning at SessionStart (see above) only sets `status: "pruned"` in the
manifest; it never deletes the file. Delete a pruned file by hand if it is
no longer wanted.

## Generalization review (`/harvest review`)

AI-powered analysis, on-demand or triggered by `aitools` sync:

1. Read all `candidate` and `harvested` artifacts
2. Read harness inventory:
   - Existing scripts (`scripts/*.sh`, `scripts/*.ps1`)
   - Existing skills (`.claude/skills/`, `shared/skills/`)
   - Check scripts (`scripts/check-*.sh`)
   - Recent git history (patterns in recent commits)
3. For each artifact, assess:
   - Does this duplicate an existing tool? → suggest merge
   - Does this extend an existing tool? → suggest enhancement
   - Is this a new capability? → suggest new script/skill
   - Is this too specific to generalize? → suggest keep or prune
4. Present recommendations to user
5. KPI: `generalization_candidates`, `generalization_actions_taken`

## KPI definitions

Planned, not implemented: no hook or script emits these KPIs today.

| KPI | When shipped | What it measures |
|-----|-------------|-----------------|
| `harvest_count` | SessionEnd (Claude Code) | Artifacts harvested this session |
| `harvest_inventory` | SessionStart | Total artifacts in harvesting/ |
| `harvest_age_p50` | SessionStart | Median age of harvested artifacts |
| `harvest_pruned` | SessionStart | Artifacts auto-pruned this check |
| `harvest_candidates` | SessionStart | Artifacts meeting promotion criteria |
| `harvest_promoted` | On promote | Artifacts promoted to harness |
| `harvest_promotion_rate` | SessionStart | promoted / total ever harvested |
| `generalization_reviewed` | /harvest review | Artifacts analyzed |
| `generalization_actions` | /harvest review | Recommendations acted on |

## When to invoke /harvest

- Harvesting an artifact from `.scratch/` to `harvesting/`
- Reviewing harvesting/ contents for promotion
- Running generalization analysis (`/harvest review`)
- Manually promoting or pruning an artifact
- User says /harvest

## Cross-References

- Harvesting criteria, source discipline and hook mechanism: aitools
  `reference/artifact-harvesting.md`
- Antigravity scratch and no-`SessionEnd` behavior: aitools
  `reference/tool-ops-antigravity.md` "Scratch Files and Artifacts" and
  "Known Gaps and Untested Areas"
- Ephemeral scratch: `/scratch` skill
- Governed data access: aitools `.claude/rules/governed-data-access.md`
