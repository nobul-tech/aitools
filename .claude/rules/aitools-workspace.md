## aitools Workspace (this repo)

### Intent

#### Purpose

Govern the `.aitools/` workspace namespace — project-scoped harness
capabilities that persist across sessions and machines.

#### Scope

Workspace structure, scope boundaries (project vs user), and the cross-machine
carry-forward principle. NOT individual capability specs (see their respective
skills/rules).

#### Audience

Every agent, every session.

### Governing principle

Channel, scratch, harvesting, and operational learning are harness
capabilities. The harness (aitools across Claude Code, Antigravity,
Cursor / Grok Build, OpenAI Codex CLI, and OpenCode CLI) provides these to
every project it works on. Any project aitools touches gets these capabilities.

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
| `hooks/` | Cross-harness Python hook engine (`shared/hooks/dispatch.py`, `ait_hooks/`, `shared/hooks/hooks-manifest.json`, `shared/hooks/legacy/workflow-delegation-guard.sh`) from `shared/hooks/` only, `tree` layout (relative paths kept), plus `.aitools-hooks-manifest` (each hook file's source, or `retired`) and `.deployed-harnesses.json` — deployed by `deploy-harness` and registered in each installed harness's native hook config by `setup-user-hooks` via `~/.aitools/bin/register-hooks.py` (Tier-1 auto: Claude Code, Antigravity, Cursor, and OpenCode, whose hooks are a generated `plugin-ts` package in `~/.config/opencode/plugins/aitools/` written only when `~/.config/opencode` exists; Tier-2 opt-in: Codex `~/.codex/hooks.json` via `setup-user-hooks.sh --harnesses codex` / `setup-user-hooks.ps1 -Harness codex`) |
| `rules/` | Rules from aitools `shared/rules/` only (commander, 2026-11-06), one flat directory, plus `.aitools-rules-manifest` (each rule's source, or `retired`) — deployed by `deploy-harness`; every non-retired rule is copied to `~/.claude/rules/` by `setup-user-claude`, converted into `~/.cursor/rules/*.mdc` by `setup-user-cursor` (presence-guarded on `~/.cursor`), converted into `~/.gemini/config/rules/*.md` (`trigger: always_on`) by `setup-user-antigravity` (presence-guarded on `~/.gemini/config`), and inlined alongside `USER.md` into `~/.codex/AGENTS.md` (`<= 65,536 B`) by `setup-user-codex` (presence-guarded on `~/.codex` or `codex` binary; never writes Markdown into `~/.codex/rules/`, which is Starlark execpolicy only); OpenCode gets no copy: `setup-user-opencode` (presence-guarded on `~/.config/opencode` or `opencode` binary) keeps `"~/.aitools/rules/*.md"` in the `instructions` array of `~/.config/opencode/opencode.json` |
| `skills/` | Skill directories from aitools `shared/skills/` only (commander, 2026-11-06), plus `.aitools-skills-manifest` (each skill's source, or `retired`) — deployed by `deploy-harness`; every non-retired skill is copied to `~/.claude/skills/` by `setup-user-claude`, to `~/.agents/skills/` by `setup-user-agents` (presence-guarded universal hub consumed by Antigravity, Cursor, Grok Build, Codex, and OpenCode; never `~/.codex/skills/` or `~/.config/opencode/skills/`), and to `~/.cursor/skills/` by `setup-user-cursor` in `cursor-cloud` only (RFI `e7bd-17`); Antigravity reads `~/.agents/skills/` with an anchored `"/.agents/skills/<name>"` exclude guard in `~/.gemini/config/skills.json` managed by `setup-user-antigravity` (RFI `e7bd-28`) |
| `instructions/` | Rendered user instructions (`USER.md`) from `<dotprofile>/claude/CLAUDE.md` (else `shared/claude-shared.md`) via `render_user_instructions` / `Get-RenderedUserInstructions` (`MANAGED_NO_REVIEW=true` / `-NoReview`) — deployed by `deploy-harness`; consumed by `setup-user-antigravity` (`~/.gemini/config/AGENTS.md`), `setup-user-cursor` (`~/.cursor/rules/user-preferences.mdc`, `alwaysApply: true`), `setup-user-codex` (`~/.codex/AGENTS.md`, inlined with Always-On rules `<= 65,536 B`), and `setup-user-opencode` (`~/.config/opencode/AGENTS.md`, a copy of `USER.md`) |
| `backups/` | Verified out-of-band backups kept outside auto-loaded harness directories (e.g., `antigravity-plugin-aitools.bak.<UTC>/` from retiring `~/.gemini/config/plugins/aitools/`, `antigravity-rules/` for retired `~/.gemini/config/rules/*.md`, and `opencode-plugin/aitools.bak.<UTC>/` written by `register-hooks.py` before it updates `~/.config/opencode/plugins/aitools/`) |
| `antigravity/` | Retired (`RFI e7bd-14`, Option AGY-Direct): `deploy-harness` safely backs up and removes legacy `~/.aitools/antigravity/` to `~/.aitools/antigravity.bak.<UTC>/` |
| `bin/` | Deployed harness Python CLIs (`harness-db.py`, `read-session.py`, `read-session-full.py`, `ait-harvest.py`, `register-hooks.py`) — deployed by `deploy-harness` (installer Step 23), called by hooks and setup scripts via absolute path so every project resolves them |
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
