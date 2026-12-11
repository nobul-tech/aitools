---
name: tool-registry
description: "Read and update managed tool entries in the registry.
  Use when checking a tool's install method, verifying versions,
  adding a new tool entry, or updating an existing entry."
---

## Intent

**Purpose**: Provide governed access to the tool registry — reading
tool entries, adding new entries, updating install methods, and
tracking versions. **Scope**: Registry data operations only. NOT the
evaluation process (use `/tool-eval`). NOT lifecycle gates or
onboarding checklists (`@shared/rules/tool-lifecycle.md`).
**Audience**: Any agent that needs to look up a tool's install method,
verify a version, or write a registry entry after evaluation.

## Where the files live

This is a user-level skill: `aitools install` deploys it to
`~/.claude/skills/` and `~/.cursor/skills/` (and
`~/.gemini/config/plugins/aitools/skills/` once Antigravity fan-out
ships; in Antigravity today, load via `read_file` — see aitools
`reference/tool-ops-antigravity.md`), so it is available in every repo.
Its source is `shared/skills/tool-registry/` in the aitools repo. Every repo path
below (`registries/`, `reference/`, `.claude/rules/`, `scripts/`) is relative
to the aitools clone:

- **Session on aitools** (the clone or one of its worktrees): the paths
  resolve from the repo root. Reads and reviewed writes happen here.
- **Session on any other repo**: use the clone named by `repoPath` in
  `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on
  Windows). Read current data: `git -C <repoPath> fetch origin`, then read
  `origin/main` (`git -C <repoPath> show origin/main:<path>`), not the
  working tree, which may be stale or hold other agents' edits. Never edit
  that checkout's working tree from another repo's session. A reviewed
  write goes on a new branch in a worktree created from `origin/main`
  (`git -C <repoPath> worktree add -b <branch> <path> origin/main`) and
  ships as a PR; if that is not possible, open an issue on
  `nobul-tech/aitools` with the proposed change.
- **No clone on this machine**: read the read-only copies under
  `~/.aitools/registries/` and `~/.aitools/reference/` once deploy-harness
  installs them. Never edit those copies; propose the change as an issue on
  `nobul-tech/aitools` instead.
- **None of these exist**: say the data is unavailable and stop. Do not
  answer from memory.

## Reading tool entries

1. Read `@registries/tool-registry.json`
2. Find the tool in `tools.<slug>` (CLI tools) or `mcpServers.<slug>` (MCP servers)
3. Present: displayName, source, purpose, install methods per platform,
   lifecycle (platformStatus, concurrency, postInstallConfig, dependencies,
   invocation), versions (per-platform lastVerified), authentication (if
   present), notes, pathIssues, platformGotchas
4. For MCP servers: also present transport, auth, scope, and per-harness
   install/registration fields (e.g., `installClaudeCode`, Cursor
   `~/.cursor/mcp.json`, and Antigravity `~/.gemini/config/mcp_config.json`
   fields such as `serverUrl` and `disabled`, plus `--isolated` concurrency
   args where applicable)
5. If any platform version is null, note it as "not yet verified"

## Adding or updating a tool entry

Prerequisite: evaluation completed via `/tool-eval` skill, or user
provides the exact content to write.

1. Verify all required data fields are present:
   - **source** — official project URL
   - **purpose** — what the tool does and why we manage it
   - **install** — per platform: preferred method, command,
     update command, version check
   - **delivery** — per platform: package maintainer, upstream
     source, official endorsement, provenance verified date
   - **health** — per platform: flag (green/yellow/red) with reasons
   - **lifecycle** — platform status, concurrency, post-install
     config, dependencies, invocation command and anti-patterns
   - **versions** — per platform: last verified version and date
   - **maintenance** — harness, last run per platform, workarounds,
     upstream risks
   - **evaluation** — status (current/stale/pending-migration),
     provenance file link, pending changes description
   - **authentication** — if required: method, setup/status/refresh
     commands, token storage, env var override, auth0 migration phase
2. Verify all required onboarding artifacts exist or are planned:
   - **Setup scripts** — `scripts/setup-<tool>.sh` + `.ps1`
   - **Installer integration** — step in `aitools-install.sh/.ps1`
   - **Build pipeline** — copy block in `build-deploy.sh`
   - **Tool skill** — `shared/skills/<tool>/SKILL.md` only when the tool has one (optional)
   - **Check script entries** — `TOOL_CMDS` dictionary in check scripts
   - **CLAUDE.md entries** — the Managed CLI Tools row in `shared/claude-shared.md` and the dotprofile `claude/CLAUDE.md` (there is no deploy list any more; incident #65)
   - **Evaluation provenance** — `reference/evaluations/<tool>-*.md`
3. Write the registry entry (a version) and commit it; list it old -> new
   under "Review after" in the commit or PR body (D-DEL5, user rule
   `delegation.md`)

## Updating version tracking

When a tool is verified on a platform:

1. Read `@registries/tool-registry.json`
2. Navigate to `tools.<slug>.versions.<platform>`
3. Update `lastVerifiedVersion` and `lastVerified`
4. For MCP servers: update `mcpServers.<slug>.versions.lastReviewed`
5. Update `meta.lastUpdated` to today's date
6. Write the change (a version) and commit it; list it old -> new under
   "Review after" in the commit or PR body (D-DEL5, user rule
   `delegation.md`)

## Schema

`registries/tool-registry.json` uses `schemaVersion: "1.0"`. Top-level
keys: `meta`, `tools`, `mcpServers`, `mcpManagement`, `overrides`
(`overrides`, top-level: intentional deviations from upstream defaults).
Key sections per CLI tool (`tools.<slug>`):

| Section | Purpose |
|---------|---------|
| `displayName`, `source`, `purpose` | Identity |
| `update`, `versionCheck` | Per-platform update and version commands |
| `systemRequirements` | OS/arch prerequisites |
| `notes`, `pathIssues`, `platformGotchas` | Operational notes |
| `install` | Per-platform preferred method + alternatives |
| `delivery` | Provenance: who maintains the package, upstream source, endorsement |
| `health` | Per-platform green/yellow/red flags with reasons |
| `evaluation` | Status (current/stale/pending-migration), provenance link |
| `lifecycle` | Platform status, concurrency, config, dependencies, invocation |
| `versions` | Per-platform verified version + date |
| `maintenance` | Harness, workarounds (with severity), upstream risks |
| `authentication` | Auth method, commands, token storage, Auth0 migration phase |
| `nonPreferredMethods` | Cleanup targets for setup scripts |
| `buildPrereqs` | Per-platform build dependencies |
| `knownPaths` | Verified install paths for PATH fallback detection |
| `setupScript`, `configBehavior`, `perlioDeployment` | Tool-specific (present on some tools only) |

## When to invoke /tool-registry

- Checking a tool's install method, version, or health status
- Adding a new tool entry (after `/tool-eval` completes)
- Updating an existing entry's fields or version
- User says /tool-registry or /tools

## Cross-References

- Evaluation process: `/tool-eval` skill
- Evaluation principles: `@shared/rules/tool-evaluation.md`
- Lifecycle gates: `@shared/rules/tool-lifecycle.md`
- Registry data: `@registries/tool-registry.json`
- Evaluation research: `reference/evaluations/`
