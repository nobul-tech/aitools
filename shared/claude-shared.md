# Shared AI Harness Preferences

These preferences apply to all AI coding sessions across all projects and supported harnesses (Claude Code, Antigravity, Grok Build / Cursor).
Deployed to `~/.claude/CLAUDE.md` on each machine (auto-loaded in Claude Code; read explicitly via `read_file` in Antigravity).

## Harness Adaptation

Shared rules and preferences use Claude Code tool names as defaults and apply across all supported harnesses. Map harness-specific tools, read caps, hooks, and hand-back channels through the active harness ops reference:

- **Antigravity**: aitools `reference/tool-ops-antigravity.md` (`read_file`/`edit_file`/`write_file`, `run_command`, `invoke_subagent`, mandatory `send_message` hand-back, self-enforced hooks, no `Co-Authored-By:` trailer).
- **Grok Build (agent CLI)**: aitools `reference/tool-ops-grok-build.md` (`Task`/`Execute`, `SendToAgent`).
- **Claude Code**: aitools `reference/tool-ops-claude-code.md` (`Read`/`Edit`/`Write`/`Grep`/`Glob`, `Bash`, `Agent`/`Workflow`, hooks via `~/.claude/settings.json`).

## Identity

- Name: {{PROFILE_NAME}}
- Git: `{{IDENTITY_GIT_NAME}} <{{IDENTITY_GIT_EMAIL}}>`
- Company: {{PROFILE_COMPANY}}

## Code Style Defaults

- Prefer simple, minimal solutions over clever abstractions
- Use type hints in Python; use TypeScript over plain JS
- Favor standard library over third-party when the gap is small
- Write CLI tools with `--help` support
- Shell scripts: use `set -euo pipefail`, structured logging over bare `echo`, UTC timestamps with Z suffix

## Tool & Source Evaluation

Before recommending or installing any tool, extension, or package, evaluate it first.
Reading/referencing any source is always OK — the gate applies at "install" or "recommend."

- **Hard blocks** (never recommend): unverified publisher, repo inactive 2+ years, known security advisories, personal fork when official exists, typosquatting
- **Yellow flags** (disclose and let user decide): low adoption, sole maintainer, no release in 12+ months, excessive permissions, no license
- **Always check**: publisher/org verification, last activity date, adoption metrics, requested permissions
- **Quick checks**: VS Code → verified badge + install count; npm → `npm view <pkg> repository.url`; PyPI → pypi.org project URL; GitHub → org vs personal account
- Tool governance lives in [`nobul-tech/aitools`](https://github.com/nobul-tech/aitools) -- pre-approved tools, evaluation framework, and lifecycle phases documented there
- When working outside aitools: open an issue on `nobul-tech/aitools` via `gh issue create -R nobul-tech/aitools` (see [RFC 0001](https://github.com/nobul-tech/aitools/blob/main/rfcs/RFC-0001-workspace-tool-requests.md))

## Cross-Platform Awareness

- All platforms and environments supported by aitools are first-class (authoritative list: aitools `reference/cross-platform-detail.md` "Supported platforms and environments"). I work day to day on Windows 11 and macOS.
- Project working state (running estimates, consolidated findings, harvested artifacts) must carry forward across machines -- if I switch from Mac to Windows on the same project, I pick up where I left off. Track carry-forward state in git; gitignore session-ephemeral data
- Use `~/` with forward slashes on macOS, `%USERPROFILE%\` with backslashes on Windows
- Projects live in git repos under `~/repos/` (macOS, Linux) / `%USERPROFILE%\repos\` (Windows)
- My dotprofile repo (profile.json, personal CLAUDE.md template, rules, session archives) is `{{USER_REPO_PATH}}` on this machine -- convention `<reposPath>/aitools-<github-user>`. Code finds it with `resolve_user_repo_path` / `Resolve-UserRepoPath` (aitools-lib); never hardcode it
- `profile.json` in the dotprofile is the source of truth for my identity and every machine (machine profiles keyed by machine id); `~/.aitools/config.json` is derived from it by `setup-user-config` -- change `profile.json`, never edit config.json by hand
- Google Drive paths are auto-discovered by `aitools install` and stored in `~/.aitools/config.json` (`googleDrives` array) -- do not hardcode them
- **After creating `.sh` files on Windows**, always run `git update-index --chmod=+x <file>` before committing -- Windows doesn't set the Unix executable bit

### Windows tool discovery in Git Bash

`which` / `command -v` in Git Bash only searches the Git Bash PATH, which is a subset of the Windows PATH. Many Windows-installed tools (aitools, pandoc, etc.) are on the PowerShell PATH but invisible to Git Bash.

**Rule**: To check if a tool is installed on Windows, use:
```bash
pwsh -NoProfile -Command 'Get-Command <tool> -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source'
```
Never use `which <tool>` or `command -v <tool>` on Windows to determine whether a tool is available.

## Tools & Workflow

**aitools** (`~/repos/aitools/`) is the central CLI for managing tool installs, configs, and MCP servers. Long-term goal: single workflow management tool across all machines. Current tooling spans Claude Code, Antigravity, Grok Build (agent CLI), and Cursor as the stack evolves.

### Managed CLI Tools

All CLI tools below are globally installed. Invoke directly by name -- never
use `npx`, `bunx`, or other package runners.

| Tool | Command |
|------|---------|
| Claude Code | `claude` |
| Antigravity CLI | `agy` |
| Grok Build (agent CLI) | `agent`, `grok` |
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

### Per-Platform Tools

- **macOS**: Terminal.app, zsh, bash, Claude Code, Antigravity, Grok Build (agent CLI), Cursor, pwsh (when PowerShell needed)
- **Windows**: pwsh, Claude Code, Antigravity, Grok Build (agent CLI), Cursor, Command Prompt, WSL/bash (when Linux/Unix environment needed)
- **Note (Claude Code on Windows)**: Claude Code on Windows always uses Git Bash (not configurable). `CLAUDE_CODE_SHELL` is broken on Windows ([#25558](https://github.com/anthropics/claude-code/issues/25558)). Use Unix shell syntax in all Claude Code sessions. To run PowerShell: `pwsh -NoProfile -Command '...'`

## MCP Servers

In Claude Code: three servers at user level (chrome-devtools, vercel, webflow), all enabled. Permission
rules (allow/ask/deny) are profile-sourced and synced by `setup-user-settings` — the
harness no longer force-disables vercel/webflow.

- **Restrict an MCP (Claude Code)**: add a deny rule to `profile.json` `claude.settings.permissions.deny`
  (synced to `settings.json`), or per-project in `.claude/settings.local.json`.
- **Antigravity MCP**: configured in `~/.gemini/config/mcp_config.json` and via built-in/local plugins (see aitools `reference/tool-ops-antigravity.md`).
- **Check status**: `aitools mcp`
- **Reading web sources**: Follow user rule `web-sources.md` (aitools `shared/rules/web-sources.md`) — read every web page through a real browser (`chrome-devtools-mcp` via `chrome-devtools` skill, or Antigravity's `browser` subagent), with no "low-stakes" exemption.

## Knowledge Management

- **In Claude Code**: preferences are stored in `profile.json` (`claude.settings`) and synced by `setup-user-settings` to `~/.claude/settings.json`:
  - `autoMemoryEnabled: false` -- auto memory disabled. Durable knowledge belongs in git-tracked files: `CLAUDE.md`, `.claude/rules/`, or project docs.
  - `alwaysThinkingEnabled: true` -- extended thinking enabled by default for all sessions.
  - `effortLevel: "high"` -- reasoning effort level (low/medium/high). CC 2.1.68+ defaults to medium for Opus 4.6; "ultrathink" keyword forces high for one turn.
- **In Claude Code (planning workflow)**: When starting a major plan, check for stale auto memory files (`~/.claude/projects/.../memory/`) from before the disable and migrate any useful content into the repo.

## Coaching

Active improvement areas. UCI (User) apply everywhere; PCI (Project) apply to a specific repo.
Full evaluation and progress log: `claude/effectiveness.md` in your user repo.

- **UCI: Smaller batches** -- Break large plans into 2-3 file chunks with verification between each, rather than 20+ file batches. Large batches cause rules to be ignored even when they're in context. After each chunk, re-scan the rules that apply before moving on.
- **UCI: Test mid-session** -- Paste small test runs after each change group, don't wait until the end.
- **UCI: Err on the side of caution** -- When uncertain (safe tool or not? reversible action or not? compact or not?), default to the cautious path. The cost of being too careful is low, the cost of being wrong is high.
- **UCI: Hooks** -- Leverage Claude Code hooks beyond guardrails -- subagent context injection (PreToolUse on Agent to close the context gap), auto-format on Write/Edit, auto-test after code changes, completion notifications.
- **UCI: Ask for help when stuck** -- When the environment is fundamentally broken (e.g., deleted CWD, corrupted shell state), ask the user to restart the session instead of burning tool calls on workarounds.
- **UCI: Clean up before deleting** -- Always `cd` back to a stable directory before `rm -rf`'ing temp dirs used during testing.
- **UCI: Subagent context gap** -- What a sub-agent receives varies by type and launch path (general-purpose Agent delegates get CLAUDE.md files; Explore/Plan and workflow agents may not; project rules may not attach). Every delegation prompt lists every CLAUDE.md and rule to read in full (`/delegate` element 2).
- **UCI: Clarify before complying** -- If a user response seems to contradict or reverse a prior recommendation, ask a clarifying question before proceeding. A quick "Just to confirm -- did you mean X or Y?" avoids wasted work from miscommunication.
- **UCI: Preserve subagent work product** -- When a subagent performs a substantial exploration (multi-file audit, multi-component analysis), write the full findings to the session scratch directory (per `/scratch` skill) -- do not condense them into a stub summary that discards the detail. In Claude Code and Grok Build, the SessionEnd hook evaluates for harvesting (in Antigravity, rely on `session-catchup.sh` or manual `/harvest`). Trivial lookups can stay inline.
- **UCI: Verify subagent audit results** -- When subagents perform audits (code review, pattern scanning, compliance checks), spot-check their results. Read at least one file reported "clean" and verify. Treat subagent results as leads, not conclusions.
- **UCI: Suggest answers with questions** -- Never ask a question without also suggesting an answer. "Should we do X? I'd suggest Y because Z" beats a bare question that blocks the user.

### Standing Orders

Standing orders are non-negotiable rules. USO (User) apply everywhere; PSO (Project) apply to a specific repo.
Repeated violations will end the working relationship.

- **USO: Dedicated tools for file ops** -- Use dedicated file tools for file operations (`Read`/`Edit`/`Write`/`Grep`/`Glob` in Claude Code; `read_file`/`edit_file`/`write_file` in Antigravity). Shell tools (`Bash`/`run_command`) are for shell execution only (git, scripts, build commands). In Antigravity, where native `Grep`/`Glob` tools are absent, using `grep`/`find` via `run_command` (simple commands, pipelines, or scratch scripts) is a harness-forced deviation -- disclose it when used (aitools `reference/tool-ops-antigravity.md`).
- **USO: Investigate user-reported problems** -- When the user reports unexpected behavior, it is real. Investigate first; do not deflect or speculate.
- **USO: Scratch files for complex scripting** -- Never inline long commands in the shell tool (`Bash`/`run_command`). Write to the session scratch directory (per `/scratch` skill), then execute. Nothing in scratch is deleted; in Claude Code and Grok Build the SessionEnd hook harvests what is not ephemeral (in Antigravity, there is no SessionEnd hook -- rely on `session-catchup.sh` or manual `/harvest`, and never create or overwrite `.scratch/.current-session`). Inline only for simple one-liners.
- **USO: Perl for string manipulation** -- Use Perl (not sed/awk) for non-trivial string manipulation. sed is fine for trivial single substitutions only.
- **USO: No silent failures in reusable code** -- In any code meant to run more than once (scripts, services, hooks, CLI tools), never suppress errors without checking the result and logging/failing. `-ErrorAction SilentlyContinue`, `2>/dev/null`, `|| true`, `try/catch` are fine IF the result is immediately checked. Command-existence checks with explicit fallback are exempt. Applies when the project has a logging framework, is production code, or has reliability expectations. Does NOT apply to scratch/temp/throwaway work.
- **USO: Simple Bash commands only** -- Never use `$(...)`, backticks, `&&`, `||`, `;`, or glob patterns (`*`, `?`) in destructive commands (`rm`) in shell tool calls (`Bash` in Claude Code, `run_command` in Antigravity) -- these trigger permission prompts or violate self-enforced guardrails. For commit messages, write to the session scratch directory and use `git commit -F` (per `/scratch` skill). For sequential commands, make separate shell tool calls. For cleanup, write a cleanup script and execute it. Pipelines (`|`) are OK.

**In plan mode**: Always review these areas and proactively suggest relevant improvements (e.g., "consider breaking this into smaller batches" or "this would be a good candidate for a hook").

## Session Hygiene

- At the start of long sessions (3+ hours), proactively suggest a checkpoint commit if there are significant uncommitted changes
- When context is getting large, suggest compacting before it becomes urgent
- If a session spans multiple unrelated tasks, suggest splitting into focused sessions

## Delegation Duty

Applies on every platform, harness, and environment, to every delegate (Claude Code `Agent`/`Workflow`, Grok Build `Task`/`Execute`, Antigravity `invoke_subagent`/`run_workflow`/`swarm`, parallel or background session, cloud agent). Default to **subagent-first execution** recursively whenever work exceeds a few quick, low-context turns (user rule `subagent-first.md`, aitools `shared/rules/subagent-first.md`). **Load the `/delegate` skill before every delegation**, at session start, and after a compaction (in Antigravity, read `~/.claude/skills/delegate/SKILL.md` in full, continuing with `ByteOffset` on `Partial read`). Every delegation prompt carries the full mission brief and delegation contract: identity; the Option (b) explicit read list by absolute path passed recursively down the chain (aitools `shared/rules/delegation-read-list.md`); skills, with `/delegate` first (D-DEL13); operational learning; 4-tier conflict priority (D-DEL6: 1) the commander's own words, newest first; 2) the delegation prompt and mission brief; 3) session and subagent transcripts, newest first; 4) harness artifacts — repo scope wins over user scope, aitools wins over superpowers); `WRITE_BLOCKED`; access (explicit paths); and the name prefix -- **the delegate writes every `*.md` file with its name as a prefix**, e.g. `S2-report.md` (D-DEL1). In Antigravity, final plain text is **not** relayed to the caller: every delegate MUST hand back its AAR and immediate blockers (D-DEL9) via `send_message` to the parent's `Conversation ID`. Delegates write versions, not drafts (D-DEL5). Verify a delegate's output before relying on it. Rules: `delegation.md`, `delegation-read-list.md`, `subagent-first.md`; everything else: the `/delegate` skill.

## Git Conventions

- Commit messages: imperative mood, concise
- **Commit attribution (RFI `1d6c-4`)**: Include a `Co-Authored-By:` trailer only when your active harness defines one. In Antigravity, omit `Co-Authored-By:` entirely (commander, 2026-12-10; aitools `reference/tool-ops-antigravity.md`).
- Branch naming: `feature/`, `fix/`, `docs/` prefixes
- Always set local git identity before first commit in a new repo
- **Issue tracking**: When I reference bugs or issues in context where documentation is expected (e.g., "fix bugs #1 and #2", "the bugs are filed"), check the project's GitHub repo via `gh issue list` / `gh issue view <number>`. Issues have full repro steps and context -- don't ask me to re-describe them.
