---
name: harvest
description: "Use when harvesting reusable artifacts from session scratch,
  reviewing harvested artifacts for promotion, updating a project's harvest
  manifest, pruning stale harvested items, or running generalization review
  (/harvest or /harvest review)."
---

# Harvest

## Intent

### Purpose

Equip agents to execute the artifact harvesting lifecycle: moving
reusable artifacts from ephemeral session scratch to tracked project
harvesting, maintaining the harvest manifest, evaluating promotion
candidates, and running generalization reviews.

### Scope

The harvesting process, manifest operations, promotion workflow,
pruning, and generalization review. Harvest, prune, and promotion
criteria, source discipline, and hook mechanics live in
`~/.aitools/reference/artifact-harvesting.md`; ephemeral scratch
conventions live in `/scratch`.

### Audience

Agents harvesting session artifacts, evaluating promotion candidates,
or running generalization reviews in any project.

## Where the files live

This is a user-level skill: `aitools install` deploys it to
`~/.aitools/skills/harvest/` and fans it out to `~/.claude/skills/`,
`~/.agents/skills/` (`setup-user-agents`; read by Antigravity behind its
`~/.gemini/config/skills.json` `"exclude"` guard, and by Cursor, Grok Build,
Codex and OpenCode), and `~/.cursor/skills/` in `cursor-cloud` only. If
Antigravity has not loaded it, read it with `read_file` (see
`~/.aitools/reference/tool-ops-antigravity.md`).

- `<repo>/.scratch/`, `<repo>/harvesting/`, and
  `<repo>/harvesting/harvest-manifest.json` belong to the **current**
  repo (harvesting runs in every project). In aitools the manifest is
  gitignored: each machine keeps its own (commander, 2026-11-13).
- Deployed harness references live under
  `~/.aitools/reference/<file>.md`
  (`%USERPROFILE%\.aitools\reference\<file>.md` on Windows), and
  deployed hooks live under `~/.aitools/hooks/`
  (`%USERPROFILE%\.aitools\hooks\` on Windows).
- Harness promotion targets and inventory live in the aitools clone
  named by `repoPath` in `~/.aitools/config.json`
  (`%USERPROFILE%\.aitools\config.json` on Windows), referenced below
  as `<repoPath>/...`. A promotion into the harness is a change to that
  clone.

## Harvesting an artifact

When a session produces reusable code, prompts, or patterns:

1. Copy (do not move) the file from `<repo>/.scratch/session-<id>/` to
   `<repo>/harvesting/`; the SessionEnd/SessionStart harvester does
   this automatically for every non-ephemeral top-level file.
2. Name: `<UTC date>_session-<id10>_<original name>` (the harvester
   adds `_<n>_` on a name collision).
3. The manifest entry in `<repo>/harvesting/harvest-manifest.json` is
   written by the harvester (`type` defaults to `code`, `description`
   to "Auto-harvested from session scratch", `pruneAfter` = harvested +
   30 days); correct `description`, `type` (code | prompt | research |
   pattern) and `language` (python | bash | powershell | markdown |
   null) by hand when you promote.
4. Commit the artifact (and the manifest update, in a repo that tracks
   the manifest; aitools does not).

**Harnesses without `SessionEnd` (e.g., Antigravity):** Antigravity has
no `SessionEnd` lifecycle event, so `harvest-session`
(`~/.aitools/hooks/ait_hooks/hooks/harvest_session.py` via
`~/.aitools/hooks/dispatch.py`) does not run automatically on exit
(`~/.aitools/reference/tool-ops-antigravity.md` "Known Gaps and
Untested Areas"). To harvest an Antigravity session's scratch directory
manually, run `ait-harvest.py` from the repo root (deployed to
`~/.aitools/bin/ait-harvest.py`, or run from the aitools clone at
`<repoPath>/scripts/ait-harvest.py`):

macOS / Linux (bash):

```bash
python3 ~/.aitools/bin/ait-harvest.py harvest --session <id> --cwd <repo>
```

Windows (PowerShell):

```powershell
python "$env:USERPROFILE\.aitools\bin\ait-harvest.py" harvest --session <id> --cwd <repo>
```

Alternatively, rely on the next `SessionStart` `session-catchup`
(`~/.aitools/hooks/ait_hooks/hooks/session_catchup.py` via
`~/.aitools/hooks/dispatch.py`) run to sweep unmarked
`<repo>/.scratch/session-*` directories.

## Manifest schema

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "governance": "~/.aitools/reference/artifact-harvesting.md",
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

At `SessionStart` (`session-catchup` —
`~/.aitools/hooks/ait_hooks/hooks/session_catchup.py` via
`~/.aitools/hooks/dispatch.py` → `~/.aitools/bin/ait-harvest.py
catchup`), entries past `pruneAfter` (harvested + 30 days) whose status
is not `promoted`/`pruned` are re-classified: referenced in git history
under `<repo>/harvesting/` → `candidate`; otherwise → `pruned`. Pruning
only changes the manifest status; the file stays in `<repo>/harvesting/`
until removed by hand. There is no "keep" flag and no 7-day rule yet
(the criteria in `~/.aitools/reference/artifact-harvesting.md` section
3 are ahead of the code). `meta.lastAudit` is updated when anything
changes. No KPI is shipped.

On harnesses where `session-catchup` is not yet deployed or active, run
catch-up manually:

macOS / Linux (bash):

```bash
python3 ~/.aitools/bin/ait-harvest.py catchup --cwd <repo>
```

Windows (PowerShell):

```powershell
python "$env:USERPROFILE\.aitools\bin\ait-harvest.py" catchup --cwd <repo>
```

## Promoting an artifact

When a candidate is approved for promotion:

1. Determine target location in the aitools clone (`<repoPath>/`, or
   the matching directory in the active project):
   - Utility script → `<repoPath>/scripts/` (or the project's utility
     scripts directory)
   - Check/audit logic → integrate into the repo's check scripts
   - Skill pattern → `<repoPath>/.claude/skills/` (project-only) or
     `<repoPath>/shared/skills/` (user-level across repos)
   - Shell alias → `<repoPath>/shared/shell/`
2. Move or refactor the artifact to its target
3. Update manifest: `status: "promoted"`, `promotedTo: "<path>"`
4. The artifact file stays in `<repo>/harvesting/` as a record (or
   delete if fully absorbed — user's choice)

## Pruning

Auto-pruning at SessionStart (see above) only sets `status: "pruned"`
in the manifest; it never deletes the file. Delete a pruned file by
hand if it is no longer wanted.

## Generalization review (`/harvest review`)

AI-powered analysis, on-demand or triggered by `aitools` sync:

1. Read all `candidate` and `harvested` artifacts
2. Read harness inventory (in `<repoPath>/`):
   - Existing setup and utility scripts (`<repoPath>/scripts/*.sh`,
     `<repoPath>/scripts/*.ps1`)
   - Existing skills (`<repoPath>/.claude/skills/`,
     `<repoPath>/shared/skills/`)
   - Check scripts (`<repoPath>/scripts/check-*.sh`,
     `<repoPath>/scripts/check-*.ps1`)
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
| --- | --- | --- |
| `harvest_count` | SessionEnd (Claude Code) | Artifacts harvested this session |
| `harvest_inventory` | SessionStart | Total artifacts in `<repo>/harvesting/` |
| `harvest_age_p50` | SessionStart | Median age of harvested artifacts |
| `harvest_pruned` | SessionStart | Artifacts auto-pruned this check |
| `harvest_candidates` | SessionStart | Artifacts meeting promotion criteria |
| `harvest_promoted` | On promote | Artifacts promoted to harness |
| `harvest_promotion_rate` | SessionStart | promoted / total ever harvested |
| `generalization_reviewed` | /harvest review | Artifacts analyzed |
| `generalization_actions` | /harvest review | Recommendations acted on |

## When to invoke /harvest

- Harvesting an artifact from `<repo>/.scratch/` to
  `<repo>/harvesting/`
- Reviewing `<repo>/harvesting/` contents for promotion
- Running generalization analysis (`/harvest review`)
- Manually promoting or pruning an artifact
- User says `/harvest`

## Cross-References

- Harvesting criteria, source discipline, and hook mechanism:
  `~/.aitools/reference/artifact-harvesting.md`
- Antigravity scratch and no-`SessionEnd` behavior:
  `~/.aitools/reference/tool-ops-antigravity.md` "Scratch Files and
  Artifacts" and "Known Gaps and Untested Areas"
- Ephemeral scratch: `/scratch` skill
- Governed data access:
  `~/.aitools/reference/framework-governed-data-access.md`
