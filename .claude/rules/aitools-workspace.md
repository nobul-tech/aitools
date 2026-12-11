## aitools Workspace (this repo)

**Intent**: **Purpose**: Govern the `.aitools/` workspace namespace —
project-scoped harness capabilities that persist across sessions and
machines. **Scope**: Workspace structure, scope boundaries (project
vs user), cross-machine carry-forward principle. NOT individual
capability specs (see their respective skills/rules). **Audience**:
Every agent, every session.

### Governing principle

Channel, scratch, harvesting, and operational learning are harness
capabilities. The harness (aitools across Claude Code, Antigravity, and
Cursor / Grok Build) provides these to every project it works on. Any project
aitools touches gets these capabilities.

### Cross-machine carry-forward principle

A user working on the same project across multiple machines or
environments (any supported platform or hosted environment:
`@reference/cross-platform-detail.md` "Supported platforms and
environments") must be able to pick up where they left off. Project state
that carries forward between sessions — running estimates, consolidated
findings, harvested artifacts — MUST be tracked in git so it survives
machine switches via pull.

Session-ephemeral data (scratch files, in-flight channel messages)
is gitignored — it belongs to one session on one machine.

This principle governs every workspace design decision: if data
needs to survive a machine switch, it must be tracked.

### Workspace structure

Project-scoped (`<repo>/.aitools/`, plus two directories at the repo root):

| Directory | Tracked | Purpose |
|-----------|---------|---------|
| `<repo>/.scratch/` (repo root) | gitignored | Session-ephemeral working files; one `session-<id>/` per session (full `<id>` verbatim, no 10-char cap), created by `session-start-init` via `shared/hooks/dispatch.py` (writes `.scratch/.current-session` as a Claude Code-only fallback pointer). In Antigravity, repo work uses `<repo>/.scratch/session-<id>/` (created by `session-start-init` once hooks are active or manually otherwise; NEVER touch `.scratch/.current-session`, shared with live Claude Code sessions), while `<appDataDir>/brain/<id>/scratch/` is reserved for non-repo ephemeral files only |
| `channel/session-*/` | gitignored | Session-ephemeral messages (SITREPs, SPOTREPs) |
| `channel/running-estimate.json` | tracked | Carry-forward state between sessions and machines |
| `channel/handoffs/` | tracked | Handoff files, written when the commander asks for one; by default `/handoff` prints the handoff in the terminal and writes no file (tested on Claude Code, other harnesses not yet tested; see `/handoff` skill) |
| `<repo>/harvesting/` (repo root) | tracked, except the manifest | Artifact lifecycle — candidates for harness promotion; manifest `harvest-manifest.json` (`ait-harvest.py`) is gitignored, machine-local (commander, 2026-11-13) |

User-scoped (`~/.aitools/`):

| Path | Purpose |
|------|---------|
| `config.json` | Machine identity, repo paths, Google Drive discovery |
| `deploy-state/` | Retired: older versions kept last-deployed hashes here; the managed-file model keeps no deploy state (SOURCE is the source of truth). Left on disk, unused |
| `reference/` | Copy of the aitools repo `reference/` tree (git-tracked files, same relative paths) — deployed by `deploy-harness` |
| `registries/` | Copy of the aitools repo `registries/` (the registries stay in the repo; SD-8-reg) — deployed by `deploy-harness` |
| `hooks/` | Cross-harness Python hook engine (`shared/hooks/dispatch.py`, `ait_hooks/`, `shared/hooks/hooks-manifest.json`, `shared/hooks/legacy/workflow-delegation-guard.sh`) from `shared/hooks/` only, `tree` layout (relative paths kept), plus `.aitools-hooks-manifest` (each hook file's source, or `retired`) and `.deployed-harnesses.json` — deployed by `deploy-harness` and registered in each installed harness's native hook config by `setup-user-hooks` via `~/.aitools/bin/register-hooks.py` |
| `rules/` | Rules from aitools `shared/rules/` only (commander, 2026-11-06), one flat directory, plus `.aitools-rules-manifest` (each rule's source, or `retired`) — deployed by `deploy-harness`; every non-retired rule is copied to `~/.claude/rules/` by `setup-user-claude` and converted into `~/.cursor/rules/*.mdc` by `setup-user-cursor` |
| `skills/` | Skill directories from aitools `shared/skills/` only (commander, 2026-11-06), plus `.aitools-skills-manifest` (each skill's source, or `retired`) — deployed by `deploy-harness`; every non-retired skill is copied to `~/.claude/skills/` by `setup-user-claude`, to `~/.cursor/skills/` by `setup-user-cursor`, and (collision-guarded against other enabled plugins) to `~/.gemini/config/plugins/aitools/skills/` by `setup-user-antigravity` |
| `antigravity/` | Local Antigravity bootstrap plugin (`plugin.json` + `<2 KB` `rules/aitools-bootstrap.md` with `trigger: always_on`) from `shared/antigravity/` — deployed by `deploy-harness`; copied to `~/.gemini/config/plugins/aitools/` by `setup-user-antigravity` (presence-guarded on `~/.gemini/config`; never edits `~/.gemini/config/config.json`) |
| `bin/` | Deployed harness Python CLIs (`harness-db.py`, `read-session.py`, `read-session-full.py`, `ait-harvest.py`, `register-hooks.py`) — deployed by `deploy-harness` (installer Step 8b), called by hooks and setup scripts via absolute path so every project resolves them |
| `logs/` | Unified component logs (`deploy.log`, `checks.log`, `ait-harvest.log`, `harness-db.log`), 5 MB × 5 rotation — see `@reference/logging.md` |
| `auth/` | Per-user credentials (proposed) |
| `telemetry/` | SQLite KPI aggregation across all projects (proposed) |

### Scope boundary

- **Project-scoped** (`.aitools/` at repo root): data about THIS
  project's sessions, artifacts, and operational state
- **User-scoped** (`~/.aitools/`): data about THIS user's identity,
  machines, credentials, and cross-project telemetry
- These never mix: project data never goes to `~/.aitools/`,
  user identity never goes to `<repo>/.aitools/`

### Decision #34 status

Planning brief decision #34 is superseded by this rule for the
cross-machine carry-forward principle. The namespace consolidation it
proposed (`.scratch/` → `.aitools/scratch/`, `harvesting/` →
`.aitools/harvesting/`) is **not implemented**: the hooks and
`ait-harvest.py` use `.scratch/` and `harvesting/` at the repo root.
Treat the root paths as current until a plan moves them.
