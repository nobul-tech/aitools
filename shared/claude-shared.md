# Shared Claude Code Preferences

These preferences apply to all Claude Code sessions across all projects.
Imported via `@` from user-level `~/.claude/CLAUDE.md` on each machine.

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

- aitools supports macOS, Windows 11, Linux (Ubuntu 24.04/22.04), Claude Code web and Cursor cloud -- each is first-class (list: `reference/cross-platform-detail.md` "Supported platforms and environments"). I work day to day on Windows 11 and macOS.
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

**aitools** (`~/repos/aitools/`) is the central CLI for managing tool installs, configs, and MCP servers. Long-term goal: single workflow management tool across all machines. Not there yet -- current tooling still includes Cursor, Claude Code, and others as the stack evolves.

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

### Per-Platform Tools

- **macOS**: Terminal.app, zsh, bash, Cursor, Claude Code, pwsh (when PowerShell needed)
- **Windows**: pwsh, Cursor, Claude Code, Command Prompt, WSL/bash (when Linux/Unix environment needed)
- **Note**: Claude Code on Windows always uses Git Bash (not configurable). `CLAUDE_CODE_SHELL` is broken on Windows ([#25558](https://github.com/anthropics/claude-code/issues/25558)). Use Unix shell syntax in all Claude Code sessions. To run PowerShell: `pwsh -NoProfile -Command '...'`

## MCP Servers

Three servers at user level (chrome-devtools, vercel, webflow), all enabled. Permission
rules (allow/ask/deny) are profile-sourced and synced by `setup-user-settings` — the
harness no longer force-disables vercel/webflow.

- **Restrict an MCP**: add a deny rule to `profile.json` `claude.settings.permissions.deny`
  (synced to `settings.json`), or per-project in `.claude/settings.local.json`.
- **Check status**: `aitools mcp`
- **Prefer chrome-devtools skill for official docs**: When reading web content that will be recorded verbatim (install commands, config steps, API references), use the chrome-devtools skill instead of WebFetch. WebFetch summarizes via a smaller model and misses JS-rendered content. WebFetch is fine for general research, blog posts, and quick fact-checks.

## Knowledge Management

- **Claude Code preferences** are stored in `profile.json` (`claude.settings`) and synced by `setup-user-settings` to `~/.claude/settings.json`:
  - `autoMemoryEnabled: false` -- auto memory disabled. Durable knowledge belongs in git-tracked files: `CLAUDE.md`, `.claude/rules/`, or project docs.
  - `alwaysThinkingEnabled: true` -- extended thinking enabled by default for all sessions.
  - `effortLevel: "high"` -- reasoning effort level (low/medium/high). CC 2.1.68+ defaults to medium for Opus 4.6; "ultrathink" keyword forces high for one turn.
- **Planning workflow:** When starting a major plan, check for stale auto memory files (`~/.claude/projects/.../memory/`) from before the disable and migrate any useful content into the repo.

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
- **UCI: Preserve subagent work product** -- When a subagent performs a substantial exploration (multi-file audit, multi-component analysis), write the full findings to the session scratch directory (per `/scratch` skill) -- do not condense them into a stub summary that discards the detail. The SessionEnd hook evaluates for harvesting. Trivial lookups can stay inline.
- **UCI: Verify subagent audit results** -- When subagents perform audits (code review, pattern scanning, compliance checks), spot-check their results. Read at least one file reported "clean" and verify. Treat subagent results as leads, not conclusions.
- **UCI: Suggest answers with questions** -- Never ask a question without also suggesting an answer. "Should we do X? I'd suggest Y because Z" beats a bare question that blocks the user.

### Standing Orders

Standing orders are non-negotiable rules. USO (User) apply everywhere; PSO (Project) apply to a specific repo.
Repeated violations will end the working relationship.

- **USO: Dedicated tools for file ops** -- Use Read/Edit/Write/Grep/Glob for file operations. Bash is for shell execution only (git, scripts, build commands).
- **USO: Investigate user-reported problems** -- When the user reports unexpected behavior, it is real. Investigate first; do not deflect or speculate.
- **USO: Scratch files for complex scripting** -- Never inline long commands in the Bash tool. Write to the session scratch directory (per `/scratch` skill), execute. Nothing in scratch is deleted; the SessionEnd hook harvests what is not ephemeral. Inline only for simple one-liners.
- **USO: Perl for string manipulation** -- Use Perl (not sed/awk) for non-trivial string manipulation. sed is fine for trivial single substitutions only.
- **USO: No silent failures in reusable code** -- In any code meant to run more than once (scripts, services, hooks, CLI tools), never suppress errors without checking the result and logging/failing. `-ErrorAction SilentlyContinue`, `2>/dev/null`, `|| true`, `try/catch` are fine IF the result is immediately checked. Command-existence checks with explicit fallback are exempt. Applies when the project has a logging framework, is production code, or has reliability expectations. Does NOT apply to scratch/temp/throwaway work.
- **USO: Simple Bash commands only** -- Never use `$(...)`, backticks, `&&`, `||`, `;`, or glob patterns (`*`, `?`) in destructive commands (`rm`) in Bash tool calls -- these trigger permission prompts that block the user. For commit messages, write to the session scratch directory and use `git commit -F` (per `/scratch` skill). For sequential commands, make separate Bash calls. For cleanup, write a cleanup script and execute it. Pipelines (`|`) are OK.

**In plan mode**: Always review these areas and proactively suggest relevant improvements (e.g., "consider breaking this into smaller batches" or "this would be a good candidate for a hook").

## Session Hygiene

- At the start of long sessions (3+ hours), proactively suggest a checkpoint commit if there are significant uncommitted changes
- When context is getting large, suggest compacting before it becomes urgent
- If a session spans multiple unrelated tasks, suggest splitting into focused sessions

## Delegation Duty

Applies on every platform and in every environment, to every delegate (Agent tool sub-agent of any type, workflow agent, parallel or background session, cloud agent). **Load the `/delegate` skill before every Agent tool call and every workflow**, at session start, and after a compaction. Every delegation prompt carries eight elements: identity; rules and CLAUDE.md files (an explicit instruction to read in full every user- and project-scope CLAUDE.md and rule, by absolute path); skills, with `/delegate` first and the instruction to load it before delegating further and to pass the same instructions down; operational learning; conflict priority (D-DEL6: the commander's own words, newest first, then the prompt, then skills); the `WRITE_BLOCKED` signal; access (explicit paths); and the name prefix -- **the delegate writes every `*.md` file with its name as a prefix**, e.g. `S2-report.md` (D-DEL1). Delegates write versions, not drafts (D-DEL5). Verify a delegate's output before relying on it. Rule: `~/.claude/rules/delegation.md`; everything else: the `/delegate` skill.

## Git Conventions

- Commit messages: imperative mood, concise
- Branch naming: `feature/`, `fix/`, `docs/` prefixes
- Always set local git identity before first commit in a new repo
- **Issue tracking**: When I reference bugs or issues in context where documentation is expected (e.g., "fix bugs #1 and #2", "the bugs are filed"), check the project's GitHub repo via `gh issue list` / `gh issue view <number>`. Issues have full repro steps and context -- don't ask me to re-describe them.
