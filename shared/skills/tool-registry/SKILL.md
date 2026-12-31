---
name: tool-registry
description: "Use when checking a managed tool's or MCP server's install
  method, health flag, lifecycle fields, disable scope, or verified version;
  adding a new registry entry after /tool-eval; updating an existing entry or
  managed library pin reference; or when the user says /tool-registry or
  /tools."
---

# Tool Registry

## Intent

### Purpose

Provide governed read and write access to the managed tool registry — inspecting
tool and MCP server entries, recording install methods and provenance, enforcing
lifecycle field completeness, documenting managed library pin references and MCP
disable-scope asymmetries, and tracking verified versions.

### Scope

Registry reads, entry creation and updates, lifecycle field completeness,
managed library pin rules, MCP server isolation and per-harness disable-scope
records, version tracking, and schema reference. Excludes tool evaluation
(`/tool-eval`) and setup-script onboarding (`/tool-adopt`, aitools project
skill).

### Audience

Any agent in any repo looking up a managed tool's install method or status,
verifying versions, or writing a registry entry after evaluation.

## Where the files live

This is a user-level skill deployed by `aitools install` to
`~/.claude/skills/tool-registry/`, `~/.agents/skills/tool-registry/`
(`setup-user-agents`; read by Antigravity behind its
`~/.gemini/config/skills.json` `"exclude"` guard, and by Cursor, Grok Build,
Codex and OpenCode), and `~/.cursor/skills/tool-registry/` in `cursor-cloud`
only (under `%USERPROFILE%\` on Windows). If Antigravity has not loaded it,
read it with `read_file` (see `~/.aitools/reference/tool-ops-antigravity.md`).

- **Read-only deployed copies** (available on every machine after
  `deploy-harness`): `~/.aitools/registries/tool-registry.json` and
  `~/.aitools/reference/` (`%USERPROFILE%\.aitools\registries\tool-registry.json`
  and `%USERPROFILE%\.aitools\reference\` on Windows). Never edit these copies
  directly.
- **Writable `aitools` clone (`<repoPath>`)**:
  - In an `aitools` session (clone or worktree): `<repoPath>` is the active repo
    root; registry source is `<repoPath>/registries/tool-registry.json`.
  - In any other repo: resolve `<repoPath>` from `repoPath` in
    `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on Windows).
    Read current state from `origin/main` — never read or edit the clone's
    working tree directly. Put reviewed writes on a new branch in a worktree off
    `origin/main` and ship as a PR; if no clone is writable, open an issue on
    `nobul-tech/aitools` with the proposed change.
- **None of these exist**: say the data is unavailable and stop. Do not answer
  from memory.

macOS / Linux (bash):

```bash
git -C "<repoPath>" fetch origin
git -C "<repoPath>" show "origin/main:<path>"
git -C "<repoPath>" worktree add -b "docs/registry-<tool>" "<worktreePath>" origin/main
# Read-only deployed fallback (no clone)
test -f ~/.aitools/registries/tool-registry.json
```

Windows (PowerShell):

```powershell
git -C "<repoPath>" fetch origin
git -C "<repoPath>" show "origin/main:<path>"
git -C "<repoPath>" worktree add -b "docs/registry-<tool>" "<worktreePath>" origin/main
# Read-only deployed fallback (no clone)
Test-Path "$env:USERPROFILE\.aitools\registries\tool-registry.json"
```

## Reading tool entries

1. Read `<repoPath>/registries/tool-registry.json` (or the read-only deployed
   fallback `~/.aitools/registries/tool-registry.json`; on Windows,
   `%USERPROFILE%\.aitools\registries\tool-registry.json`).
2. Find the entry in `tools.<slug>` (CLI tools and managed libraries) or
   `mcpServers.<slug>` (MCP servers).
3. Present: `displayName`, `source`, `purpose`, install methods per platform,
   `lifecycle` (`platformStatus`, `concurrency`, `postInstallConfig`,
   `dependencies`, `invocation`), `versions` (per-platform `lastVerified`),
   `authentication` (if present), `updatePolicy` / `minManagerVersion` (if
   present), `notes`, `pathIssues`, and `platformGotchas`.
4. For MCP servers: also present transport, auth, isolation args (`--isolated`),
   per-harness install/registration fields (Claude Code `installClaudeCode`,
   Cursor `~/.cursor/mcp.json`, Antigravity `~/.gemini/config/mcp_config.json`
   fields such as `serverUrl` and `disabled`), and per-harness disable-scope
   asymmetries.
5. If a platform version is `null`, report it as `"not yet verified"` (or
   `"unsupported (n/a)"` when `platformStatus` is `"n/a"`).

## Adding or updating a tool entry

Prerequisite: evaluation completed via `/tool-eval`, or the user provides the
exact content to write.

1. Verify all required data fields are present:
   - **source** — official project URL
   - **purpose** — what the tool does and why it is managed
   - **install** — per platform: preferred method, command, update command,
     version check
   - **delivery** — per platform: package maintainer, upstream source, official
     endorsement, provenance verified date
   - **health** — per platform: flag (`green`, `yellow`, `red`) with reasons
     (red flags MUST link an evaluation with a migration plan)
   - **lifecycle** — `platformStatus`, `concurrency`, `postInstallConfig`,
     `dependencies`, `invocation` command and anti-patterns
   - **versions** — per platform: `lastVerifiedVersion` and `lastVerified`
     (following `## Lifecycle field completeness` below)
   - **maintenance** — harness, last run per platform, workarounds, upstream
     risks
   - **evaluation** — status (`current`, `stale`, `pending-migration`),
     provenance file link, pending changes description
   - **authentication** — if required: method, setup/status/refresh commands,
     token storage, env var override, Auth0 migration phase
   - **updatePolicy / minManagerVersion** — when an approved `# Upgrade-Policy:`
     exception (`vendor-auto-update` or `supply-chain-hash-pin`) or minimum
     manager version applies (verified via `/tool-eval`)
2. Verify all required onboarding artifacts exist or are planned (inside
   `<repoPath>`):
   - **Setup scripts** — `<repoPath>/scripts/setup-<tool>.sh` and `.ps1`
   - **Installer integration** — step in `<repoPath>/scripts/aitools-install.sh`
     and `.ps1`
   - **Build pipeline** — copy block in `<repoPath>/scripts/build-deploy.sh`
   - **Tool skill** — `<repoPath>/shared/skills/<tool>/SKILL.md` only when the
     tool has a user-level skill (optional)
   - **Check script entries** — `TOOL_CMDS` dictionary in check scripts
     (import or package-metadata check for managed libraries)
   - **CLAUDE.md entries** — Managed CLI Tools row in
     `<repoPath>/shared/claude-shared.md` and `<userRepoPath>/claude/CLAUDE.md`
     (omitted for managed libraries; there is no deploy list — incident `#65`)
   - **Evaluation provenance** —
     `<repoPath>/reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md`
3. Write the registry entry as a version in
   `<repoPath>/registries/tool-registry.json` and commit it; list old -> new
   under `"Review after"` in the commit or PR body (D-DEL5, user rule
   `delegation.md`).

## Lifecycle field completeness

Every tool in the registry — **including `evaluating` (Under Evaluation)
entries** — MUST carry its complete `lifecycle` fields (`platformStatus`,
`concurrency`, `postInstallConfig`, `dependencies`, `invocation`) AND
per-platform `versions` (`lastVerifiedVersion` and `lastVerified`):

- Set `lastVerifiedVersion` and `lastVerified` to `null` until empirically
  verified on that platform.
- Set `lastVerifiedVersion` and `lastVerified` to `null` on any platform the
  tool does not support (`platformStatus: "n/a"`).
- Verify lifecycle and version field completeness before committing.

## Managed libraries

A managed library is a package other code imports rather than a CLI command on
PATH (first case: `pywinpty`, commander 2026-11-14):

- **Pin file is the source of truth**: when a managed library has a pin file
  (version and hashes, e.g., `<repoPath>/scripts/requirements-pywinpty.txt`),
  the `/tool-registry` entry **names the pin file and does not copy the pinned
  version or hashes** into the registry.
- **No Managed CLI Tools row**: managed libraries do not get a Managed CLI Tools
  row in `CLAUDE.md`.
- **Import or package-metadata version check**: record an import or
  package-metadata command (not a `--version` flag) for `versionCheck` and
  `TOOL_CMDS`.

## MCP server entries

- **Isolation**: stdio MCP servers that keep local state MUST run isolated
  (e.g., `chrome-devtools` uses `--isolated`, a throwaway profile, so concurrent
  Claude Code, Cursor / Grok Build, and Antigravity sessions never hit a profile
  lock). Standalone stdio entries in Antigravity
  `~/.gemini/config/mcp_config.json` MUST include `--isolated` alongside Claude
  Code and Cursor configs.
- **Per-harness disable-scope asymmetries**:
  - **Grok Build / Cursor CLI**: `agent mcp disable` is **per-project**, not
    per-user. Always-available servers (e.g., `chrome-devtools`) belong in user
    config; opt-in servers (e.g., `vercel`, `webflow`) belong in project config.
  - **Claude Code**: `permissions.deny` in `~/.claude/settings.json` is
    **user-scoped** (per-project overrides live in
    `<project>/.claude/settings.local.json`).
  - **Antigravity**: global MCP servers live in
    `~/.gemini/config/mcp_config.json` (supporting per-server `"disabled": true`
    and `"serverUrl"` for HTTP servers); plugin-bundled servers are
    **plugin-scoped** (`~/.gemini/config/plugins/<name>/mcp_config.json`,
    enabled or disabled with the plugin).
- **Recording rule**: document per-harness disable-scope asymmetries in each
  MCP server's `mcpServers.<slug>` registry entry.

## Updating version tracking

When a tool is empirically verified on a platform:

1. Read `<repoPath>/registries/tool-registry.json`.
2. Navigate to `tools.<slug>.versions.<platform>`.
3. Update `lastVerifiedVersion` and `lastVerified` (keep unverified and `n/a`
   platforms as `null`).
4. For MCP servers: update `mcpServers.<slug>.versions.lastReviewed`.
5. Update `meta.lastUpdated` to today's date (`YYYY-MM-DD`).
6. Write the change as a version and commit it; list old -> new under
   `"Review after"` in the commit or PR body (D-DEL5, user rule
   `delegation.md`).

## Schema

`<repoPath>/registries/tool-registry.json` uses `schemaVersion: "1.0"`.
Top-level keys: `meta`, `tools`, `mcpServers`, `mcpManagement`, `overrides`
(intentional deviations from upstream defaults). Key sections per tool
(`tools.<slug>`):

| Section | Purpose |
| --- | --- |
| `displayName`, `source`, `purpose` | Identity |
| `update`, `versionCheck` | Per-platform update and version commands (import/metadata check for managed libraries) |
| `systemRequirements` | OS/arch prerequisites |
| `notes`, `pathIssues`, `platformGotchas` | Operational notes |
| `install` | Per-platform preferred method and alternatives |
| `delivery` | Provenance: package maintainer, upstream source, endorsement |
| `health` | Per-platform green/yellow/red flags with reasons |
| `evaluation` | Status (`current`/`stale`/`pending-migration`), provenance link |
| `lifecycle` | Platform status, concurrency, config, dependencies, invocation |
| `versions` | Per-platform verified version and date (`null` if unverified or `n/a`) |
| `maintenance` | Harness, workarounds (with severity), upstream risks |
| `authentication` | Auth method, commands, token storage, Auth0 migration phase |
| `updatePolicy`, `minManagerVersion` | Approved `# Upgrade-Policy:` exception and minimum manager version (when applicable) |
| `nonPreferredMethods` | Cleanup targets for setup scripts |
| `buildPrereqs` | Per-platform build dependencies |
| `knownPaths` | Verified install paths for PATH fallback detection |
| `setupScript`, `configBehavior`, `perlioDeployment` | Tool-specific (present on some tools only) |

## When to invoke /tool-registry

- Checking a tool's or MCP server's install method, version, lifecycle fields,
  disable scope, or health status
- Adding a new tool entry (after `/tool-eval` completes)
- Updating an existing entry's fields, pin reference, or verified version
- User says `/tool-registry` or `/tools`

## Cross-References

- Evaluation principles, process, and gates: `/tool-eval`
- Setup-script onboarding (aitools project skill): `/tool-adopt`
- Registry source (writable clone): `<repoPath>/registries/tool-registry.json`
  (read-only deployed mirror: `~/.aitools/registries/tool-registry.json`)
- Evaluation records: `<repoPath>/reference/evaluations/` (read-only deployed
  mirror: `~/.aitools/reference/evaluations/`)
- Evaluation criteria: `~/.aitools/reference/tool-evaluation-criteria.md`
- Antigravity operational reference:
  `~/.aitools/reference/tool-ops-antigravity.md`
- Real-browser documentation reading: user rule `web-sources.md`
- Review-after versioning: D-DEL5, user rule `delegation.md`
