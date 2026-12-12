---
paths:
  - scripts/**
  - deploy/**
  - shared/**
  - shared/antigravity/**
  - reference/**
  - plans/**
  - rfcs/**
  - .claude/rules/**
  - .cursor/rules/**
  - CLAUDE.md
  - RELEASE_NOTES.md
  - ROADMAP.md
  - README.md
---

## Tool Lifecycle

**Intent**: **Purpose**: Govern the lifecycle gates and onboarding
requirements for managed tools — ensuring tools pass evaluation
before integration, upgrade cleanly when already installed, and complete
all onboarding artifacts.
**Scope**: Phase 2 gate, Under Evaluation guard, already-installed upgrade
policy and approved exceptions, install-method migration gate, onboarding
checklist, bundled dependency graduation. NOT evaluation principles
(user rule `tool-evaluation.md`, aitools `shared/rules/tool-evaluation.md`).
NOT the evaluation process (`/tool-eval` skill). NOT registry data
(`/tool-registry` skill).
**Audience**: Every agent adding, modifying, or removing a managed
tool.

### Phase 2 gate

**Hard stop.** After installing and providing a test command, MUST
wait for the user's explicit approval before writing integration
code.

- Do not plan Phase 3+ until Phase 2 is approved
- Do not batch Phase 2 approval with Phase 3+ work
- If rejected: uninstall, remove "Under Evaluation" entry, stop
- If approved: promote to full entry, proceed to Phase 3+
- Plans that include Phases 3-5 MUST note the gate

### Under Evaluation guard

Tools with `evaluating` status on ALL platforms MUST NOT have:
- Setup scripts in `scripts/`
- Entries in `aitools-install.sh/.ps1`
- Aliases in `shared/shell/`
- Build pipeline entries in `build-deploy.sh`
- Entry in CLAUDE.md Managed CLI Tools table

### Bundled dependency graduation

Bundled tools used incidentally may remain as dependencies. If a
bundled tool becomes a project requirement (USO, standing order,
or widespread script dependency), it MUST graduate to a full
managed tool via the standard lifecycle phases.

### PATH refresh after install

When installed via a package manager, the binary may not be on
PATH. Do not hardcode package manager paths. Ask the user to
relaunch the active AI harness or terminal (Claude Code,
Cursor / Grok Build, or Antigravity), then verify.

### Install cleanup

Setup scripts installing via a preferred method SHOULD detect and
remove old installs from non-preferred sources. Prevents PATH
shadowing.

### Already-installed upgrade requirement

Every managed-tool setup script (`scripts/setup-<tool>.sh` and `.ps1`) and
every inline installer step in `@scripts/aitools-install.sh` / `.ps1` MUST
upgrade the tool through its approved preferred distribution channel on every
supported platform when the tool is already installed during `aitools install`
(commander, 2026-12-12).

- **No silent skip on detect**: Never short-circuit an existing install with a
  bare `command -v` / `Get-Command` `OK` return, and never treat winget's
  `"No installed package"` as `"already up to date"` (it means the binary on
  PATH was not installed by winget and will never upgrade through it).
- **Version-manager and side-by-side tools**: Tools managed by a version
  manager or supporting side-by-side minor/major versions (e.g., `uv`-managed
  Python, `rustup`, Node.js) MUST NOT hardcode a stale minor version without a
  documented upgrade and transition policy (verified via `/tool-eval` and
  recorded via `/tool-registry`) covering:
  1. Same-minor patch upgrades on rerun
  2. Cross-minor and cross-major transitions (replace vs install-alongside)
  3. Default-shim / PATH updates verified before uninstalling an old version
  4. Idempotent reruns when already on the latest stable release
- **Approved `# Upgrade-Policy:` exceptions (closed list)**: A setup script
  may skip unpinned latest upgrades ONLY when it matches one of these two
  approved exceptions (commander, RFI `689c-6`, 2026-12-12):
  - `# Upgrade-Policy: vendor-auto-update` — desktop GUI apps with
    vendor-verified native auto-update where a package-manager upgrade can
    force-close a live IDE or app session (e.g., Antigravity GUI apps, Cursor,
    VS Code, Claude Desktop). Companion CLIs (e.g., `agy`) MUST still upgrade
    on rerun.
  - `# Upgrade-Policy: supply-chain-hash-pin` — explicitly hash-pinned
    dependencies that converge to a committed pin file on rerun (e.g.,
    `pywinpty` via `scripts/requirements-pywinpty.txt`; pin update/upgrade
    cadence tracked in GitHub issue `#238`).
  - Every exception MUST be recorded in BOTH the tool's `/tool-registry` entry
    (`updatePolicy`) AND the setup script header (`# Upgrade-Policy: <value>`).
  - **Not exempt**: headless/browser CLI dependencies
    (`scripts/setup-google-chrome.sh` in `claude-code-web`), shells
    (`scripts/setup-bash.sh` / `.ps1`), and all other CLI tools MUST upgrade on
    rerun.

### Install method discovery

Install methods and `BuildPrereqs` entries in setup scripts MUST
be derived from official tool documentation via the `/tool-eval`
skill — never chosen from assumption or memory. The `/tool-eval`
skill uses the chrome-devtools skill to navigate to the tool's
official documentation and extract verified install commands.

### Onboarding checklist

When approved (Phase 2 passed), complete ALL steps. Use the
`/tool-eval` skill for evaluation and the `/tool-registry` skill
for registry writes.

#### Prerequisite
- Verify upstream install method via `/tool-eval` skill
- Record it via `/tool-registry` skill

#### Implement
- `scripts/setup-<tool>.sh` + `.ps1`
- `@scripts/aitools-install.sh` + `.ps1` — add step
- `@scripts/build-deploy.sh` — add copy block pair
- If auth required: add status check in setup scripts
- Registry entry via `/tool-registry` skill
- `@shared/claude-shared.md` — Managed CLI Tools table (not for a managed library)
- `<userRepoPath>/claude/CLAUDE.md` — same row
- Check script entries (`TOOL_CMDS` dictionaries)
- Deployment types table if new file type

Write every item as a version in its final location and commit it;
nothing waits for approval before it is written (D-DEL5, user rule
`delegation.md`). The commit or PR body lists each change old -> new
under "Review after": the registry entry, both Managed CLI Tools rows,
the `TOOL_CMDS` entries and the deployment types table included.

#### Managed libraries
A managed library is a package other code imports, not a command on PATH
(first case pywinpty; commander, 2026-11-14: "/tool-adopt pywinpty"). It
gets the full onboarding above except the Managed CLI Tools rows in
`@shared/claude-shared.md` and the dotprofile `claude/CLAUDE.md`. Its
`TOOL_CMDS` version check is an import or package-metadata command, not a
`--version` flag. When it has a pin file (version and hashes), the pin is
the source of truth: its `/tool-registry` entry names the pin and does not
copy it. Session-commander decision (2026-11-14), pending the commander's
review ("Review after").

#### Rebuild + propagate
1. Agents: `bash scripts/build-deploy.sh` under an isolated `HOME` with a
   copy of the dotprofile (`@.claude/rules/deploy-paths.md`); verify the new
   `setup-<tool>.sh/.ps1` pair is in the generated `deploy/`. The real
   dotprofile rebuild is the commander's (or a mission ordered to do it).
2. Propagate user configs with `aitools` (commander); agents MUST NEVER
   run any `setup-user-*` or `deploy-harness` script against the real
   `HOME` (use an isolated `HOME` under scratch instead).
3. Before each aitools push, the pre-push checklist
   (`@reference/pre-push-checklist.md`; macOS and Linux:
   `bash scripts/check-pre-push.sh`, Windows:
   `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-pre-push.ps1`).
   Its step 7 rebuilds `deploy/` into a temporary copy of the dotprofile under
   a temporary `HOME` and dry-runs the generated scripts.
4. Commit + push both repos (aitools via a PR; dotprofile to its main)
5. After the push, the post-push checklist
   (`@reference/post-push-checklist.md`; macOS and Linux:
   `bash scripts/check-post-push.sh`, Windows:
   `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-post-push.ps1`).
   It never runs `build-deploy.sh` (its step 7 is retired); its step 1 fails
   until the change is on `origin/main`.

### Lifecycle field completeness

Every tool in the registry (`/tool-registry` skill, including Under
Evaluation entries) carries its lifecycle fields (platform status,
concurrency, post-install config, dependencies, invocation) and a last
verified version and date per platform: `null` until verified on that
platform, and `null` on a platform the tool does not support (platform
status `n/a`). Verify them before committing.

### Install command verification gate

Before writing or modifying a setup script for any managed tool (new
onboarding, install-method migration, bug fixes, upgrades, platform additions,
install-failure RCA), verify the current upstream install AND already-installed
upgrade commands with a real browser (`chrome-devtools` skill, or Antigravity
`browser` subagent per user rule `web-sources.md`): the official README or docs
install/upgrade sections, the GitHub releases page, and package-manager
presence (Homebrew, crates.io, npm, winget, apt). Record the findings, date,
and source URL through the `/tool-registry` skill first, then change the
scripts to match. The same gate applies to `BuildPrereqs` entries and
`BuildFailureSignatures` remedies.

#### No-skip gate on install-method migrations

Changing an existing managed tool's install method on any platform (e.g.,
Homebrew/pymanager -> `uv`, or changing package managers) is a **mandatory
`/tool-eval` re-evaluation**, including updating or creating its evaluation
record in `reference/evaluations/` with the completed Already-Installed Upgrade
& Version-Transition Matrix. Agents MUST NEVER recommend skipping `/tool-eval`
or `reference/evaluations/` because the target package or version manager is
already an approved managed tool (Incident `#186`).

| Rationalization to reject | Reality |
|---|---|
| "The target manager (`uv`, Homebrew, winget) is already approved" | Approving the manager does not verify how it installs, upgrades, transitions minors, or updates default shims for *this* tool. Run `/tool-eval`. |
| "`reference/evaluations/` wasn't populated for older tools" | Prior omissions are tracked debt (Incident `#106`), never permission to bypass the gate. |
| "I checked `--help` and ran a fresh install, so it works" | `--help` output and fresh installs do not prove already-installed patch upgrades, minor transitions, or idempotent reruns. Verify the full matrix. |
| "This is just a quick bug fix in `setup-<tool>`" | Any edit touching install or upgrade commands obeys this gate; verify upstream docs and rerun-upgrade behavior first. |

### Cross-platform vetting

When recommending a tool, verify availability on macOS, Windows and Linux
(and the supported environments: `@reference/cross-platform-detail.md`).
Disclose single-platform or limited support.

### MCP servers

- **Isolation**: stdio MCP servers that keep local state run isolated
  (chrome-devtools: `--isolated`, a throwaway profile, so concurrent Claude
  Code, Cursor / Grok Build, and Antigravity sessions never hit a profile
  lock). In Antigravity, standalone stdio entries in
  `~/.gemini/config/mcp_config.json` (managed via `setup-user-mcp.*`) MUST
  include `--isolated` alongside Claude Code and Cursor configs.
- **Disable scope**: `agent mcp disable` (Grok Build / Cursor CLI) is per
  project, not per user. Always-available servers (chrome-devtools) belong
  in user config; opt-in servers (vercel, webflow) in project config.
  Claude Code `permissions.deny` in `~/.claude/settings.json` is
  user-scoped. In Antigravity, global MCP servers live in
  `~/.gemini/config/mcp_config.json` (supporting per-server `"disabled": true`
  and `"serverUrl"` for HTTP servers), while plugin-bundled servers are
  scoped to their plugin (`~/.gemini/config/plugins/<name>/mcp_config.json`,
  enabled or disabled with the plugin). Record per-harness scope asymmetries
  in each MCP server's `/tool-registry` entry.

### Deployment pattern updates

When a new tool deploys a config file type not in the deployment types table
of `@.claude/rules/managed-file-deployment.md`, add a row (rule, reference and
Cursor `.mdc`); when deployment behaviour of an existing type changes, update
its entries.

### Dotprofile priority

`setup-user-claude.sh/.ps1` reads dotprofile first. Rows added to
`@shared/claude-shared.md` MUST also be added to the dotprofile
template.

### When to invoke /tool-adopt

Invoke the `/tool-adopt` skill after `/tool-eval` passes Phase 2, when a
setup script reports no method for a platform, when a tool is requested
from any repo, or when changing a tool setup script. It walks the
onboarding checklist above.

### When to invoke /tool-registry

Invoke the `/tool-registry` skill when ANY of these arise:

- Checking a tool's install method, version, or health status
- Adding a new tool entry (after `/tool-eval` completes)
- Updating an existing entry's fields or version
- User says /tool-registry or /tools

The skill provides the governed process for reading and writing
the tool registry JSON. Accessing the registry data directly
bypasses that process.

### Cross-references

- Evaluation principles: user rule `tool-evaluation.md` (aitools `shared/rules/tool-evaluation.md`)
- Evaluation process: `/tool-eval` skill
- Registry access: `/tool-registry` skill
- Onboarding and platform adoption: `/tool-adopt` skill
- Discovery playbook: `@reference/tool-evaluation-playbook.md`
- Evaluation criteria: `@reference/tool-evaluation-criteria.md`
- Registry data: `/tool-registry` skill
