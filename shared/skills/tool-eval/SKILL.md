---
name: tool-eval
description: "Use when recommending or installing any tool, extension, or
  package in any repo; adding a managed tool; migrating or re-evaluating an
  install method (even if the target manager is already approved); graduating a
  bundled dependency; verifying package or Homebrew provenance; comparing
  cross-platform delivery options; checking hard blocks or yellow flags;
  evaluating a system tool upgrade or existing tool capability; or when a health
  flag turns yellow or red."
---

# Tool Evaluation

## Intent

### Purpose

Equip agents to evaluate tools and install methods through official
documentation discovery, ranked evaluation principles, provenance verification,
the already-installed upgrade matrix, health flag gates, and Phase 2 approval
before recommending or migrating any tool.

### Scope

Governing principle, ranked evaluation hierarchy, discovery and provenance
steps, cross-platform vetting, upgrade-transition matrix, no-skip migration
gate, Phase 2 hard stop, bundled dependency graduation, health flag criteria and
gates, and evaluation documentation. Excludes registry writes (`/tool-registry`)
and setup-script onboarding (`/tool-adopt`, aitools project skill).

### Audience

Any agent in any repo recommending or installing a tool, migrating an install
method, graduating a bundled dependency, or updating health flags.

## Governing principle

`aitools` exists to give developers the best possible cross-platform tooling
experience. Every managed tool is first-class — there are no second-class tools.
An agent that recommends a degraded install method (system-bundled, unverified,
or stale) violates this principle. An agent that assumes a limited use case to
justify a lesser method has the evaluation backwards. Requirements determine the
method, not assumptions about how the tool will be used.

Violating the letter of this skill is violating the spirit of this skill.

## Evaluation principles (ranked)

All install method decisions MUST follow these principles, in order.
Higher-ranked principles override lower-ranked ones when they conflict.
Rationale and detail live in `~/.aitools/reference/tool-evaluation-criteria.md`
(`%USERPROFILE%\.aitools\reference\tool-evaluation-criteria.md` on Windows):

1. Official endorsement
2. Verified provenance and security
3. Latest stable version
4. Cross-platform delivery — don't rebuild what exists
5. Same upstream distribution across platforms
6. Automation and deployment
7. Maintenance health
8. Build time

## Where the files live

This is a user-level skill deployed by `aitools install` to
`~/.claude/skills/tool-eval/`, `~/.agents/skills/tool-eval/`
(`setup-user-agents`; read by Antigravity behind its
`~/.gemini/config/skills.json` `"exclude"` guard, and by Cursor, Grok Build,
Codex and OpenCode), and `~/.cursor/skills/tool-eval/` in `cursor-cloud` only
(under `%USERPROFILE%\` on Windows). If Antigravity has not loaded it, read it
with `read_file` (see `~/.aitools/reference/tool-ops-antigravity.md`).

- **Read-only deployed copies** (available on every machine after
  `deploy-harness`): `~/.aitools/reference/` and `~/.aitools/registries/`
  (`%USERPROFILE%\.aitools\reference\` and `%USERPROFILE%\.aitools\registries\`
  on Windows). Never edit these copies directly.
- **Writable `aitools` clone (`<repoPath>`)**:
  - In an `aitools` session (clone or worktree): `<repoPath>` is the active repo
    root.
  - In any other repo: resolve `<repoPath>` from `repoPath` in
    `~/.aitools/config.json` (`%USERPROFILE%\.aitools\config.json` on Windows).
    Read current state from `origin/main` — never read or edit the clone's
    working tree directly. Put reviewed writes on a new branch in a worktree off
    `origin/main` and ship as a PR; if no clone is writable, open an issue on
    `nobul-tech/aitools` with the drafted evaluation.
- **None of these exist**: say the data is unavailable and stop. Do not answer
  from memory.

macOS / Linux (bash):

```bash
git -C "<repoPath>" fetch origin
git -C "<repoPath>" show "origin/main:<path>"
git -C "<repoPath>" worktree add -b "docs/eval-<tool>" "<worktreePath>" origin/main
# Read-only deployed evaluations fallback (no clone)
ls ~/.aitools/reference/evaluations/
```

Windows (PowerShell):

```powershell
git -C "<repoPath>" fetch origin
git -C "<repoPath>" show "origin/main:<path>"
git -C "<repoPath>" worktree add -b "docs/eval-<tool>" "<worktreePath>" origin/main
# Read-only deployed evaluations fallback (no clone)
Get-ChildItem "$env:USERPROFILE\.aitools\reference\evaluations\"
```

## Running an evaluation

1. **Review principles** — apply `## Governing principle` and
   `## Evaluation principles (ranked)` above.
2. **Discovery** — follow `~/.aitools/reference/tool-evaluation-playbook.md`:
   - Read official documentation in a real browser (`chrome-devtools` and
     `chrome-devtools-aitools` skills, or Antigravity `browser` subagent per
     user rule `web-sources.md`).
   - Catalog all available install methods per platform.
   - Classify each method against the 8 ranked evaluation principles.
3. **Provenance verification** — for Homebrew packages, run
   `## Homebrew verification checklist` below. For all methods, verify source
   URL, checksums, and maintainer identity.
4. **Cross-platform analysis and vetting** — check availability on macOS,
   Windows, and Linux plus every supported environment in
   `~/.aitools/reference/cross-platform-detail.md`. Evaluate any official
   cross-platform installer before per-platform fallbacks; same upstream
   distribution across platforms is a positive signal. **Disclose
   single-platform or limited support explicitly.**
5. **Already-installed upgrade and version-transition matrix (REQUIRED)** —
   verify all 6 scenarios in the matrix below from official docs (real browser)
   AND empirically in an isolated temp `HOME` environment before recommending
   any method.
6. **Check criteria** — inspect
   `~/.aitools/reference/tool-evaluation-criteria.md` for hard blocks, yellow
   flags, and green signals.
7. **Assess health flags** — apply `## Health flag criteria` below to each
   platform and enforce every health flag gate.
8. **Recommend** — select one preferred method per platform with rationale
   ranked against the 8 evaluation principles, and document the research under
   `<repoPath>/reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md`.
9. **Hand off and respect Phase 2** — pass the recommendation to
   `/tool-registry` for registry writes and enforce `## Phase 2 gate` below
   before any Phase 3+ onboarding work.

## Phase 2 gate

**Hard stop.** After installing the tool and providing a test command, you MUST
wait for the user's explicit approval before writing integration code:

- Do not plan Phase 3+ until Phase 2 is approved.
- Do not batch Phase 2 approval with Phase 3+ work.
- If rejected: uninstall, remove the "Under Evaluation" entry, and stop.
- If approved: promote to a full entry via `/tool-registry` and proceed to
  Phase 3+ (`/tool-adopt`, aitools project skill).
- Plans that include Phases 3-5 MUST note this gate.

## Bundled dependency graduation

Bundled tools used incidentally may remain as dependencies. If a bundled tool
becomes a project requirement (USO, standing order, or widespread script
dependency), it MUST graduate to a full managed tool through the standard
lifecycle phases.

## Already-installed upgrade and version-transition matrix

Every tool evaluation — both **new tools** and **install-method migrations** —
MUST verify and record all 6 scenarios below in
`<repoPath>/reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md` before
recommending a method. Verify from official upstream docs (real browser per
user rule `web-sources.md`) AND empirically in an isolated temp `HOME`
environment (never against real `HOME`).

| # | Scenario | Required verification | Pass criteria |
| --- | --- | --- | --- |
| 1 | **Fresh install** | Exact install command, exit code, resulting binary path | Preferred binary installed and resolves first on PATH |
| 2 | **Already installed (outdated patch)** | Seed an older patch release; run the upgrade command | Installed version advances to latest patch (proves command is not a no-op such as bare `uv python install` or `pip install` without `--upgrade`) |
| 3 | **Already installed (older minor / major)** | Seed an older minor or major release (required for version managers and side-by-side tools) | Proves minor/major transition behavior: default shim updates, side-by-side vs replace semantics, and safe uninstall ordering (verify new default resolves before removing old) |
| 4 | **Already installed (already latest)** | Re-run the upgrade command against the latest stable release | Clean idempotency: exit code and output text cleanly distinguished from real errors |
| 5 | **Already installed (non-preferred channel)** | Seed or simulate an install from a non-preferred source (system binary, standalone installer, other package manager) | Proves provenance detection and install-first migration; never treats `"No installed package"` as `"already up to date"` |
| 6 | **Minimum dependency / manager version** | Check whether required upgrade flags depend on a minimum package/version manager version (e.g., `uv` version needed for `uv python install --upgrade`) | Record `minManagerVersion` and dependency install ordering in the evaluation and `/tool-registry` entry |

### Version-manager and side-by-side policy

Tools managed by a version manager or supporting side-by-side minor/major
versions (e.g., `uv`-managed Python, `rustup`, Node.js) MUST NOT hardcode a
stale minor version without a documented upgrade and transition policy verified
via `/tool-eval` and recorded via `/tool-registry` covering all 4 points:

1. Same-minor patch upgrades on rerun
2. Cross-minor and cross-major transitions (replace vs install-alongside)
3. Default-shim and PATH updates verified before uninstalling an old version
4. Idempotent reruns when already on the latest stable release

### Approved upgrade exceptions

Only two `# Upgrade-Policy:` exceptions may omit unpinned latest upgrades
(closed list):

- `vendor-auto-update` — desktop GUI apps with vendor-verified native
  auto-update where a package-manager upgrade can force-close a live IDE or app
  session (e.g., Antigravity GUI apps, Cursor, VS Code, Claude Desktop).
  Companion CLIs (e.g., `agy`) MUST still upgrade on rerun.
- `supply-chain-hash-pin` — explicitly hash-pinned dependencies that converge
  to a committed pin file on rerun (e.g., `pywinpty` via
  `<repoPath>/scripts/requirements-pywinpty.txt`).

Headless/browser CLI dependencies, shells, and all other CLI tools are **not
exempt** and MUST upgrade on rerun. When recommending an approved exception,
state which predicate holds, record `updatePolicy` via `/tool-registry`, and
still complete matrix rows 1, 4, and 5 (plus pin convergence for
`supply-chain-hash-pin`).

## No-skip gate on install-method migrations

Changing an existing managed tool's install method on any platform (e.g.,
Homebrew/pymanager to `uv`, or changing package managers) requires a **mandatory
`/tool-eval` re-evaluation**, including updating or creating its evaluation
record in `<repoPath>/reference/evaluations/` with the completed
Already-Installed Upgrade and Version-Transition Matrix. Agents MUST NEVER
recommend skipping `/tool-eval` or evaluation records because the target package
or version manager is already an approved managed tool (Incident `#186`).

| Rationalization to reject | Reality |
| --- | --- |
| "The target manager (`uv`, Homebrew, winget) is already approved" | Approving the manager does not verify how it installs, upgrades, transitions minors, or updates default shims for *this* tool. Run `/tool-eval`. |
| "Evaluation records were not populated for older tools" | Prior omissions are tracked debt (Incident `#106`), never permission to bypass the gate. |
| "I checked `--help` and ran a fresh install, so it works" | `--help` output and fresh installs do not prove already-installed patch upgrades, minor transitions, or idempotent reruns. Verify the full matrix. |
| "This is just a quick bug fix in `setup-<tool>`" | Any edit touching install or upgrade commands obeys this gate; verify upstream docs and rerun-upgrade behavior first. |

### Red flags — stop and run `/tool-eval`

- About to change a managed tool's package manager or version manager without an
  evaluation record and 6-row matrix
- About to hardcode a minor version without a documented 4-point transition
  policy
- About to skip Phase 2 approval and draft Phase 3+ onboarding scripts in the
  same batch
- About to recommend a system-bundled or unverified method by assuming a limited
  use case

## Health flag criteria

Flags are per-platform. A tool can be green on Windows and red on macOS.

### Health flag gates

- All evaluations MUST go through `/tool-eval`.
- Every install method decision MUST be documented in
  `<repoPath>/reference/evaluations/` (read-only copy:
  `~/.aitools/reference/evaluations/`).
- Every managed tool MUST have per-platform health flags.
- **Red flags MUST have a linked evaluation with a migration plan.**
- **Yellow flags MUST be reviewed within 90 days.**

### Red — action required

- Vendor deprecated the runtime or install method on this platform
- Security advisory with no patch available
- Install method broken or no longer available
- Using a version the tool project no longer supports
- Evaluation recommends migration not yet implemented
- Version unverified for >180 days

### Yellow — attention needed

- Version unverified (`lastVerified` is `null` or >90 days old)
- Evaluation status is stale (upstream changes not assessed)
- Sole upstream maintainer with no recent activity
- Package maintainer differs from tool project and endorsement is unverified
- Active workaround in place for this platform
- Build from source required (no pre-built binaries)

### Green — healthy

- Latest stable installed via endorsed or verified method
- Version verified within 90 days
- Provenance verified
- No open workarounds or upstream risks on this platform

### Updating flags

After evaluation or verification:

1. Apply the criteria and gates above to each platform.
2. Draft the updated `health` section with flag, reasons, and migration plan
   link (if red).
3. Pass to `/tool-registry` for the registry write.

## Homebrew verification checklist

When evaluating any tool installed via Homebrew, verify the formula's
provenance:

| Check | Where to look | What matters |
| --- | --- | --- |
| **Maintainer** | Formula git blame on `Homebrew/homebrew-core` | Homebrew team vs official project team |
| **Source URL** | `url` field in formula | Must point to official upstream |
| **Checksum** | `sha256` in formula vs upstream checksums | Must match exactly |
| **Build process** | Formula body | Standard configure/make vs custom patches |
| **Tap** | `homebrew-core` vs third-party tap | `homebrew-core` has Homebrew CI; taps vary |
| **Analytics** | `https://formulae.brew.sh/formula/<name>` | Total installs, dependency vs explicit ratio |

### Third-party taps

Some tools use official taps maintained by the tool's project (e.g.,
`powershell/tap/powershell`, `datadog-labs/pack/pup`). Record whether a formula
is in `homebrew-core` or a third-party tap in the `/tool-registry` entry.

## Documenting research

Full evaluation research is preserved so future evaluations see why decisions
were made:

1. Write to `<repoPath>/reference/evaluations/<tool>-<platform>-<YYYY-MM-DD>.md`
   (read-only deployed mirror: `~/.aitools/reference/evaluations/`).
2. Include: discovery findings, method comparison table, provenance
   verification, **already-installed upgrade and version-transition matrix
   (rows 1-6)**, 4-point transition policy (if version-managed or side-by-side),
   `minManagerVersion` and `updatePolicy` (if applicable), trial results,
   decision and rationale, and sources consulted.
3. Link the evaluation file from the registry entry via `/tool-registry`.

## When to invoke /tool-eval

- Before recommending or installing any tool, extension, or package in any repo
  (for a quick check, read the hard blocks and yellow flags in
  `~/.aitools/reference/tool-evaluation-criteria.md` and stop there)
- Adding a new managed tool (Phase 1-2 of lifecycle)
- **Migrating an existing tool's install method** (mandatory — never skip even
  when the target manager is already approved; see Incident `#186` above)
- Graduating a bundled dependency that became a project requirement
- Re-evaluating an existing tool's install method or upstream recommendation
- A health flag turns yellow or red
- Verifying provenance of a Homebrew formula or other package
- Comparing delivery options across platforms
- User says `/tool-eval`

## Cross-References

- Discovery playbook: `~/.aitools/reference/tool-evaluation-playbook.md`
  (includes sandbox walkthrough, system tool upgrades, existing tool
  capabilities, Perl exemplar, and platform gotcha catalog)
- Evaluation criteria: `~/.aitools/reference/tool-evaluation-criteria.md` (hard
  blocks, yellow flags and disclosure format, green signals, quick checks,
  platform states)
- Supported platforms and environments:
  `~/.aitools/reference/cross-platform-detail.md`
- Antigravity operational reference:
  `~/.aitools/reference/tool-ops-antigravity.md`
- Evaluation records: `<repoPath>/reference/evaluations/` (read-only mirror:
  `~/.aitools/reference/evaluations/`)
- Registry writes: `/tool-registry`
- Setup-script onboarding (aitools project skill): `/tool-adopt`
- Real-browser documentation reading: user rule `web-sources.md`
  (`chrome-devtools` and `chrome-devtools-aitools` skills)
