# Shared AI Harness Preferences

## Intent

### Purpose

Deliver shared user-scope preferences, coaching items, standing orders, and
harness adaptation pointers across all projects and supported AI harnesses.

### Scope

Harness adaptation, identity placeholders, code defaults, tool evaluation gate,
cross-platform rules, managed CLI tools, MCP conventions, coaching, standing
orders, delegation pointer, and git conventions.

### Audience

Every AI coding agent running in any repository on any supported harness
(deployed to `~/.claude/CLAUDE.md` and user-scope `AGENTS.md`).

## Harness Adaptation

Shared rules and preferences use Claude Code tool names as defaults. Map
harness-specific tools, read caps, hooks, and hand-back channels via deployed
ops references (`%USERPROFILE%\.aitools\reference\...` on Windows):

- **Antigravity**: `~/.aitools/reference/tool-ops-antigravity.md`
  (`read_file`/`edit_file`/`write_file`, `run_command`, `invoke_subagent`,
  mandatory `send_message` hand-back, self-enforced hooks, no `Co-Authored-By:`
  trailer).
- **Grok Build (agent CLI)**: `~/.aitools/reference/tool-ops-grok-build.md`
  (`Task`/`Execute`, `SendToAgent`).
- **Claude Code**: `~/.aitools/reference/tool-ops-claude-code.md`
  (`Read`/`Edit`/`Write`/`Grep`/`Glob`, `Bash`, `Agent`/`Workflow`, hooks via
  `~/.claude/settings.json`).
- **OpenAI Codex CLI**: `~/.aitools/reference/tool-ops-codex.md` (`Bash`,
  `apply_patch`, `spawn_agent`, `~/.codex/AGENTS.md` `<= 65,536 B`, universal
  `~/.agents/skills/`, hooks via `~/.codex/hooks.json` + `/hooks` trust).
- **OpenCode CLI (V2)**: `~/.aitools/reference/tool-ops-opencode.md`
  (`shell`/`read`/`write`/`edit`/`patch`/`glob`/`grep`/`subagent`/`execute`,
  shared daemon, `~/.config/opencode/` + `~/.agents/skills/`, Option C
  `plugin-ts` hooks; never create `~/.opencode/`).

In harnesses that do not auto-load `<repo>/CLAUDE.md` (e.g., Antigravity), read
`<repo>/CLAUDE.md` once if present and no workspace `AGENTS.md` was already
loaded.

## Identity

- Name: {{PROFILE_NAME}}
- Git: `{{IDENTITY_GIT_NAME}} <{{IDENTITY_GIT_EMAIL}}>`
- Company: {{PROFILE_COMPANY}}

## Code Style Defaults

- Prefer simple, minimal solutions over clever abstractions
- Use type hints in Python; use TypeScript over plain JS
- Favor standard library over third-party when the gap is small
- Write CLI tools with `--help` support
- Shell scripts: use `set -euo pipefail`, structured logging over bare `echo`,
  UTC timestamps with Z suffix

## Tool & Source Evaluation

Before recommending or installing any tool, extension, or package, evaluate it
first using skill `/tool-eval` (reading or referencing any source is always
OK). Tool governance lives in
[`nobul-tech/aitools`](https://github.com/nobul-tech/aitools); outside aitools,
file tool requests via `gh issue create -R nobul-tech/aitools`
([RFC 0001](https://github.com/nobul-tech/aitools/blob/main/rfcs/RFC-0001-workspace-tool-requests.md)).

## Cross-Platform Awareness

- All supported platforms and environments are first-class (authoritative list:
  `~/.aitools/reference/cross-platform-detail.md` "Supported platforms and
  environments"; `%USERPROFILE%\.aitools\reference\cross-platform-detail.md` on
  Windows). Day-to-day machines: Windows 11 and macOS.
- Project working state (running estimates, consolidated findings, harvested
  artifacts) must carry forward across machines in git; gitignore
  session-ephemeral data.
- Use `~/` with forward slashes on macOS/Linux, `%USERPROFILE%\` with
  backslashes on Windows. Repos live under `~/repos/` / `%USERPROFILE%\repos\`.
- Dotprofile repo (`profile.json`, personal `CLAUDE.md` template, session
  archives) is `{{USER_REPO_PATH}}` (`<reposPath>/aitools-<github-user>`,
  resolved dynamically from configuration; never hardcode it).
- `profile.json` in the dotprofile is the source of truth for identity and
  machine profiles; `~/.aitools/config.json` is derived by `setup-user-config`
  -- edit `profile.json`, never `config.json` by hand.
- Google Drive paths are auto-discovered by `aitools install` into
  `~/.aitools/config.json` (`googleDrives`) -- do not hardcode them.
- **After creating `.sh` files on Windows**, always run
  `git update-index --chmod=+x <file>` before committing.

### Windows tool discovery in Git Bash

`which` / `command -v` in Git Bash only searches the Git Bash PATH, missing
PowerShell-PATH Windows tools (aitools, pandoc, etc.).

**Rule**: To check if a tool is installed on Windows, never use `which` or
`command -v`; use:

```bash
pwsh -NoProfile -Command 'Get-Command <tool> -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source'
```

## Tools & Workflow

**aitools** (installed globally; clone path in `~/.aitools/config.json` /
`%USERPROFILE%\.aitools\config.json`) is the central CLI for managing tool
installs, configs, and MCP servers across Claude Code, Antigravity, Grok Build
(agent CLI), Cursor, OpenAI Codex CLI, and OpenCode CLI.

### Managed CLI Tools

All CLI tools below are globally installed. Invoke directly by name -- never
use `npx`, `bunx`, or other package runners.

| Tool | Command |
| --- | --- |
| Claude Code | `claude` |
| Antigravity CLI | `agy` |
| Grok Build (agent CLI) | `agent`, `grok` |
| OpenAI Codex CLI | `codex` |
| OpenCode CLI | `opencode` |
| GitHub CLI | `gh` |
| Vercel CLI | `vercel` |
| Pandoc | `pandoc` |
| Rust (cargo) | `cargo` |
| Typst | `typst` |
| pwsh | `pwsh` |
| Modal CLI | `modal` |
| Python | `python3` (macOS, Linux) / `python` (Windows) -- uv-managed shims |
| pip | `uv pip` / `python3 -m pip` (macOS, Linux) / `python -m pip` (Windows) |
| uv | `uv` |
| Go | `go` |
| Datadog CLI | `pup` |
| Perl | `perl` |
| Bash (Git Bash on Windows) | `bash` |
| Node.js | `node` |
| Homebrew | `brew` (macOS only) |
| markdownlint-cli2 | `markdownlint-cli2` |

### Per-Platform Tools

- **macOS**: Terminal.app, zsh, bash, Claude Code, Antigravity, Grok Build
  (agent CLI), Cursor, OpenAI Codex CLI, OpenCode CLI, pwsh (when PowerShell
  needed)
- **Windows**: pwsh, Claude Code, Antigravity, Grok Build (agent CLI), Cursor,
  OpenAI Codex CLI, OpenCode CLI, Command Prompt, WSL/bash (when Linux/Unix
  environment needed)
- **Note (Claude Code on Windows)**: Always uses Git Bash (`CLAUDE_CODE_SHELL`
  is broken on Windows,
  [#25558](https://github.com/anthropics/claude-code/issues/25558)). Use Unix
  shell syntax; run PowerShell via `pwsh -NoProfile -Command '...'`.

## MCP Servers

In Claude Code: three user-level servers (chrome-devtools, vercel, webflow),
all enabled; permission rules (allow/ask/deny) are profile-sourced and synced
by `setup-user-settings`.

- **Restrict an MCP (Claude Code)**: add a deny rule to `profile.json`
  `claude.settings.permissions.deny` (synced to `settings.json`), or
  per-project settings.
- **Antigravity MCP**: `~/.gemini/config/mcp_config.json` and built-in/local
  plugins (`~/.aitools/reference/tool-ops-antigravity.md`).
- **Check status**: `aitools mcp`
- **Reading web sources**: Follow user rule `web-sources.md` — read every web
  page through a real browser (`chrome-devtools-mcp` via `chrome-devtools` and
  `chrome-devtools-aitools` skills, or Antigravity's `browser` subagent), with
  no low-stakes exemption.

## Knowledge Management

- **In Claude Code**: `profile.json` (`claude.settings`) syncs via
  `setup-user-settings` to `~/.claude/settings.json`:
  - `autoMemoryEnabled: false` -- auto memory disabled; durable knowledge
    belongs in git-tracked `CLAUDE.md`, project rules, or project docs.
  - `alwaysThinkingEnabled: true` -- extended thinking enabled by default.
  - `effortLevel: "high"` -- CC 2.1.68+ defaults to medium for Opus 4.6;
    "ultrathink" forces high for one turn.
- **Planning workflow**: When starting a major plan, check
  `~/.claude/projects/.../memory/` for stale auto memory files and migrate
  useful content into the repo.

## Coaching

Active improvement areas. UCI (User) apply everywhere; PCI (Project) apply to
one repo. Full progress log: `claude/effectiveness.md` in your user repo.

- **UCI: Smaller batches** -- Break large plans into 2-3 file chunks with
  verification between chunks to prevent rule drift; re-scan applicable rules
  after each chunk.
- **UCI: Test mid-session** -- Run small tests after each change group; don't
  wait until the end.
- **UCI: Err on the side of caution** -- When uncertain (safe tool, reversible
  action, compact?), take the cautious path; being too careful is cheap, being
  wrong is expensive.
- **UCI: Hooks** -- Leverage hooks beyond guardrails: subagent context
  injection, auto-format on Write/Edit, auto-test after code changes, and
  completion notifications.
- **UCI: Ask for help when stuck** -- When the environment is fundamentally
  broken (e.g., deleted CWD, corrupted shell state), ask the user to restart
  the session instead of burning calls on workarounds.
- **UCI: Clean up before deleting** -- Always `cd` back to a stable directory
  before `rm -rf`'ing temp dirs used during testing.
- **UCI: Subagent context gap** -- Subagent inheritance varies by type and
  launch path; every delegation prompt lists required `CLAUDE.md` and rules to
  read in full (`/delegate` element 2).
- **UCI: Clarify before complying** -- If a user response seems to contradict
  or reverse a prior recommendation, ask a clarifying question before
  proceeding.
- **UCI: Preserve subagent work product** -- Write substantial subagent
  explorations to the session scratch directory (per `/scratch` and user rule
  `scratch.md`) instead of stub summaries. Harvesting runs via SessionEnd,
  SessionStart catch-up, or manual `/harvest`. Trivial lookups stay inline.
- **UCI: Verify subagent audit results** -- Spot-check subagent audits (read at
  least one file reported "clean" and verify); treat results as leads, not
  conclusions.
- **UCI: Suggest answers with questions** -- Never ask a question without also
  suggesting an answer with rationale.

### Standing Orders

Standing orders are non-negotiable rules. USO (User) apply everywhere; PSO
(Project) apply to a specific repo. Repeated violations will end the working
relationship.

- **USO: Dedicated tools for file ops** -- Use dedicated file tools for file
  operations (`Read`/`Edit`/`Write`/`Grep`/`Glob` in Claude Code;
  `read_file`/`edit_file`/`write_file` in Antigravity). Shell tools
  (`Bash`/`run_command`) are for shell execution only (git, scripts, build
  commands). In Antigravity, where native `Grep`/`Glob` tools are absent, using
  `grep`/`find` via `run_command` (simple commands, pipelines, or scratch
  scripts) is a harness-forced deviation -- disclose it when used
  (`~/.aitools/reference/tool-ops-antigravity.md`).
- **USO: Investigate user-reported problems** -- When the user reports
  unexpected behavior, it is real. Investigate first; do not deflect or
  speculate.
- **USO: Scratch files for complex scripting** -- Never inline long commands in
  the shell tool (`Bash`/`run_command`). Write to the session scratch directory
  per `/scratch` and user rule `scratch.md`, then execute. Leave scratch files
  in place for SessionEnd, SessionStart catch-up, or manual `/harvest`, and
  never create or overwrite `.scratch/.current-session` outside Claude Code.
  Inline only simple one-liners.
- **USO: Perl for string manipulation** -- Use Perl (not sed/awk) for
  non-trivial string manipulation. sed is fine for trivial single substitutions
  only.
- **USO: No silent failures in reusable code** -- In any code meant to run more
  than once (scripts, services, hooks, CLI tools), never suppress errors
  without checking the result and logging/failing. `-ErrorAction SilentlyContinue`,
  `2>/dev/null`, `|| true`, `try/catch` are fine IF the result is immediately
  checked. Command-existence checks with explicit fallback are exempt. Applies
  when the project has a logging framework, is production code, or has
  reliability expectations. Does NOT apply to scratch/temp/throwaway work.
- **USO: Simple Bash commands only** -- Never use `$(...)`, backticks, `&&`,
  `||`, `;`, or glob patterns (`*`, `?`) in destructive commands (`rm`) in
  shell tool calls (`Bash` in Claude Code, `run_command` in Antigravity) --
  these trigger permission prompts or violate self-enforced guardrails. For
  commit messages, write to the session scratch directory and use
  `git commit -F` (per `/scratch` skill). For sequential commands, make
  separate shell tool calls. For cleanup, write a cleanup script and execute
  it. Pipelines (`|`) are OK.

**In plan mode**: Review these areas and proactively suggest relevant
improvements (e.g., smaller batches or hook candidates).

## Session Hygiene

- At the start of long sessions (3+ hours), suggest a checkpoint commit if
  there are significant uncommitted changes
- When context is getting large, suggest compacting before it becomes urgent
- If a session spans multiple unrelated tasks, suggest splitting into focused
  sessions

## Delegation Duty

Follow user rules `delegation.md` and `subagent-first.md`, and load `/delegate`
before every agent, subagent, or workflow launch across all harnesses. Resolve
conflicts across the four D-DEL6 precedence levels in `delegation.md`. If the
active repository defines its own instructions, rules, or shipping contract,
follow the repository's contract; repo scope overrides user defaults. On
non-relaying harnesses (e.g., Antigravity), hand back AARs and blockers via the
harness messaging tool (`~/.aitools/reference/tool-ops-antigravity.md`).

## Git Conventions

- Commit messages: imperative mood, concise
- **Commit attribution (RFI `1d6c-4`)**: Include a `Co-Authored-By:` trailer
  only when your active harness defines one. In Antigravity, omit
  `Co-Authored-By:` entirely (commander, 2026-12-10;
  `~/.aitools/reference/tool-ops-antigravity.md`).
- **Concurrent checkouts**: Before editing files in a checkout shared with
  concurrent agents, run `git diff` to check for in-flight changes; preserve
  complementary edits and ask the user on conflicts rather than silently
  overwriting.
- Branch naming: `feature/`, `fix/`, `docs/` prefixes
- Always set local git identity before first commit in a new repo
- **Issue tracking**: When bugs or issues are referenced in context, check the
  project's GitHub repo via `gh issue list` / `gh issue view <number>` -- don't
  ask the user to re-describe them.
