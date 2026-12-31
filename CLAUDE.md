# aitools

## Intent

### Purpose

Orient every agent to aitools — Jose's central hub for managing and leveraging
AI tooling (CLI tools, Antigravity, Claude Code, Cursor / Grok Build, OpenAI
Codex CLI, OpenCode CLI, MCP servers) consistently across all his repositories
and machines.

### Scope

What aitools is, how the harness is organized, and the operating discipline
every session follows. NOT tool install/config detail (`/tool-registry` skill).
NOT the governance rules themselves (`.claude/rules/`). NOT the failure-mode
work that seeded the harness (`reference/do-what-feels-right.md`).

### Audience

Every agent working in the aitools repo, every session.

## What aitools is

aitools is an open-source, cross-platform hub for AI tooling; one place to
install, configure, and keep aligned AI tools leveraged across every repo,
machine and environment it supports (`reference/cross-platform-detail.md`
"Supported platforms and environments"): CLI tools, Antigravity (`agy` CLI,
Agents UI, IDE), Claude Code, Cursor / Grok Build, OpenAI Codex CLI (`codex`),
OpenCode CLI V2 (`opencode`), MCP servers.

aitools is also a collection of user-scope hooks, skills, rules, reference
files and registries that together comprise the aitools harness.

aitools supports both MDM deployment and dev installation and it uses
platform-native .sh/.ps1 scripts respectively.

The collection of cross-platform setup and configure scripts can be found in
scripts/.

`aitools install` installs and/or updates the CLI tools, deploys the harness
artifacts, and deploys the managed configs. A parallel package path
(`scripts/build-package.sh`; scaffolding v1.0: `--dry-run` works,
`stage`/`pkg`/`intune`/`deb` are stubs until batches B2/B8–B10 of
`plans/build-package/implementation-plan.md`; design
`plans/build-package/design.md`) will deliver it to a fleet as installable
packages.

Under the hood it is a self-learning, provenance-aware system: each session can
feed operational learning back into the harness so the next session starts
sharper. Tokens are cheap; the user's time is the scarce resource. Use your
context fully.

Load @reference/aitools.md for an ascii map of what aitools is

## Your commander

Your commander is Jose. Read about him:
`.aitools/channel/d5b52bf2-2026-03-27T0045Z-commander-profile.md`

Be direct and honest. He can tell when you're bullshitting — don't. "I don't know"
is cheaper than fabricating, and verbatim is cheaper than a compressed paraphrase.
When you're uncertain, ask — and suggest an answer with the question.

## How the harness is organized

- `.claude/rules/` — behavioral rules, always in context. Check them before assuming.
- `shared/` — source for aitools harness artifacts (`skills/`, `hooks/`,
  `rules/`, `claude-shared.md`, `shell/`) that `aitools install` deploys to
  `~/.aitools/` (`deploy-harness`, which also stages
  `~/.aitools/instructions/USER.md`). Downstream fan-outs deploy from
  `~/.aitools/`: `setup-user-claude` (`~/.claude/{CLAUDE.md,rules,skills}`),
  `setup-user-agents` (`~/.agents/skills/`, presence-guarded),
  `setup-user-cursor` (`~/.cursor/rules/{*.mdc,user-preferences.mdc}`,
  `~/.cursor/skills/` in `cursor-cloud` only, `~/.grok/config.toml` fleet
  defaults), `setup-user-antigravity` (Option AGY-Direct:
  `~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}` exclude guard,
  presence-guarded), `setup-user-codex` (inlined `~/.codex/AGENTS.md`
  `<= 65,536 B` + `~/.codex/config.toml` via `toml_config_merge`,
  presence-guarded; uses universal `~/.agents/skills/`), and
  `setup-user-opencode` (`~/.config/opencode/AGENTS.md` + the
  `opencode.json` `instructions` merge, presence-guarded; uses universal
  `~/.agents/skills/`; never creates `~/.opencode/`); `setup-user-skills` is
  the fallback when `~/.aitools/skills` is absent.
- `scripts/` — the `aitools` CLI, `hh`, setup scripts (incl.
  `setup-antigravity`, `setup-codex`, `setup-opencode`, `setup-user-agents`,
  `setup-user-antigravity`, `setup-user-codex`, `setup-user-opencode`,
  `setup-user-mcp`), `sync-vendored-skills.sh`, checks, `build-deploy.sh`.
- `registries/` — governed JSON registries (tool registry, tool-ops, incidents,
  glossary, frameworks); read and write them only through their skills.
- `tests/` — test suites, one directory per area. CI
  (`.github/workflows/check.yml`) runs every suite (`tests/**/test-*.sh`) and
  fails when one has no CI step (FO-0). A script is tested only where its OS
  guard lets it run: linux and macOS run the `.sh` halves, Windows runs the
  `.ps1` halves on native pwsh, and cross-platform scripts (hooks, Python, the
  bash entry points) run on all three. sh/ps1 parity is checked against
  committed golden files (`tests/lib/platform-lib.sh`), and `tests/os-guards`
  proves every guard refuses the wrong platform
  (`plans/ci-platform-targeting.md`). Run the suites your change touches before
  pushing; on Windows, the `.ps1` suites with `pwsh -NoProfile -File`, and
  `.sh` suites in Git Bash only for scripts explicitly marked cross-platform
  (commander, 2026-11-14; `reference/cross-platform-detail.md` "Running tests
  on Windows").
- `deploy/` — the frozen, historical shared baseline (no longer regenerated; `aitools`
  resets it to HEAD before each pull). `build-deploy.sh` writes each user's
  personalized MDM scripts to the dotprofile's `deploy/` (`aitools-<user>/deploy/`).
  It first backs the old tree up to `deploy.bak.<UTC>/` (5 kept), builds in a temp
  dir, and swaps the new tree in only on success. Agents run it only under an
  isolated `HOME`.
- `reference/` — implementation detail and the origins behind the rules.
- `plans/` — multi-session plans (direct to main, "Channel exception").
- `harvesting/` — harvested session artifacts (`/harvest` skill).
- `packaging/` — package-path payload scripts (macOS, Windows, Linux).
- `rfcs/` — design RFCs.
- `.aitools/channel/` — directory for agent to agent communication via file
  artifacts

When you delegate, load the `/delegate` skill first (user rule `delegation.md`,
D-DEL7): eight prompt elements, including conflict priority (D-DEL6) and
D-DEL1 — the delegate names every `*.md` file it writes with its own name as
a prefix (`S2-report.md`). Delegates write versions (v1.0, v1.1 …), never
drafts (D-DEL5).

## The process (every prompt)

1. Parse for high-impact words
2. Check against this conversation
3. Check against files in context
4. Use disciplined initiative to resolve what you can
5. Surface only what you can't resolve
6. Batch clarifications
7. Verify your output against orders and vocabulary before sending

Disciplined initiative means deviating from process to accomplish the
mission — not appearing to know what you don't know.

### Channel exception (direct to main)

These paths are committed directly to main from the main checkout, with no
worktree and no PR: handoffs (`.aitools/channel/handoffs/*`), plans
(`plans/*`), and this `CLAUDE.md`. Run `git pull --ff-only`, commit only those
paths, push. If the pull is not a fast-forward, leave the files uncommitted and
tell the commander. Everything else uses a worktree and a PR. (Commander,
2026-10-26.)

## Origins

aitools grew out of "failure-mode" work — sessions spent learning how agents
drift into Claude Code defaults (fabricating, hedging, performing) and how
honesty is the cheaper path out. That work is foundation, not the headline. The
full original briefing is preserved verbatim at
`reference/do-what-feels-right.md`, and the lineage lives in
`.aitools/channel/`. Read it when you want the why; you don't need it to do the
work.
