---
name: scratch
description: "Ephemeral session scratch files — the session directory,
  how to find it (main agent, delegate, git worktree), naming conventions
  and how the harvester classifies them, the commit-message and PR-body
  patterns. Use when writing temp scripts, captured logs, commit messages
  or PR bodies, or running complex commands that should not be inlined."
---

## Intent

**Purpose**: Equip every agent to find or create its session scratch
directory and use it for temp scripts, captured logs, commit messages
and PR bodies — directory location for the main agent, a delegate and
a git worktree, naming conventions and their harvest outcome, the
commit-message and PR-body patterns, and the scratch lifecycle.
**Scope**: Ephemeral file lifecycle only. NOT artifact harvesting (see
`/harvest` skill in projects that have `harvesting/`). NOT
standing-order enforcement (that's the standing-order-guard hook). NOT
the governing principle and delegation duty (user rule `scratch.md`).
**Audience**: Every agent in every project.

## Session scratch directory

Every temp script, captured log, commit message and PR body goes in
your session scratch directory. Never write to the `.scratch/` root
(file names collide across sessions), and never inline what belongs
in a file.

The directory is `<root>/.scratch/session-<id>/`, where `<root>` is
the git toplevel of the session's working directory (`git rev-parse
--show-toplevel`; the working directory itself outside a repo) and
`<id>` is the **full** session id verbatim (Claude Code session id,
Antigravity `Conversation ID`, Cursor `conversation_id`, etc. — safe
`[A-Za-z0-9._-]+` characters, never truncated to 10 characters). The
`SessionStart` hook `shared/hooks/ait_hooks/hooks/session_start_init.py`
(invoked via `shared/hooks/dispatch.py`) creates it (reusing a
pre-2026-10-31 legacy 10-character `session-<id[:10]>/` dir only if one
already exists and the full-id dir does not) and prints it into your
context:

```
Session scratch directory: /Users/me/repos/proj/.scratch/session-10cf255a-c412-4e89-9b21-7f3a1d2e3f4a
```

`.scratch/` is gitignored. The workspace rule mentions
`.aitools/scratch/`; no hook or harvester uses that path today.

### Finding your directory

1. **Main agent**: use the path from the `Session scratch directory:`
   line in your context. Write it into later commands literally.
2. **No such line** (hooks not deployed, not yet active on your harness,
   or context compacted in Claude Code): when your session id is known,
   hooks and `scripts/ait-harvest.py` resolve
   `<root>/.scratch/session-<full id>/` directly and **never** consult
   `<root>/.scratch/.current-session` (gap G1 fixed). In Claude Code,
   `session_start_init.py` still writes `.current-session` as a
   fallback pointer for Claude Code only — treat it as a read-only hint,
   not a fact (it is one file per checkout, overwritten by any Claude
   Code session start and cleared when that session harvests). Use it
   only if it names `session-<your id>`; otherwise create
   `<root>/.scratch/session-<your id>/` yourself (step 3 or 4).
3. **Antigravity** (main session or subagent):
   `shared/hooks/ait_hooks/hooks/session_start_init.py` (registered in
   `~/.gemini/config/hooks.json` via `shared/hooks/dispatch.py`) creates
   `<root>/.scratch/session-<Conversation ID>/` when hooks are deployed
   and active, and never writes `.current-session`. If no `Session
   scratch directory:` line is in your context (hooks not deployed,
   live canary not yet enabled, or you are a subagent), create
   `<root>/.scratch/session-<Conversation ID>/` (or
   `<root>/.scratch/session-<mission name>/`) manually — verbatim, with
   no 10-character cap. **NEVER create or overwrite
   `<root>/.scratch/.current-session`** — it is written only for live
   Claude Code sessions in the same checkout. Keep Antigravity's
   built-in `~/.gemini/antigravity/brain/<id>/scratch/` for **non-repo**
   work only; all repo temp scripts, captured logs, commit messages, and
   PR bodies go in `<root>/.scratch/session-<id>/`.
4. **Delegate** (sub-agent, background session, cloud agent): no
   SessionStart hook runs for you, so you have no directory until you
   make one. Use the path the delegation prompt gives you; if it gives
   none, create one named after yourself in the repo or worktree you
   work in:

   ```bash
   mkdir -p /abs/path/to/worktree/.scratch/session-03af-1-build
   ```

   Scratch directory names are used **verbatim** — there is **no
   10-character cap** after `session-` (for example,
   `session-03af-1-scratch-rule` is valid and harvested verbatim). The
   10-character prefix (`LEGACY_SCRATCH_PREFIX_LEN = 10` in
   `scripts/ait-harvest.py`) is **only** a read-only fallback to
   recognize pre-2026-10-31 legacy directories, and `.current-session` is
   never consulted when a session id is known.

   A delegating agent states this path in every delegation prompt.

### Git worktrees

Each worktree is its own git toplevel, so each has its own
`.scratch/`. A delegate working in a worktree uses that worktree's
`.scratch/session-<NAME>/`, not the main checkout's (a worktree-isolated
delegate cannot write there at all).

The harvester only sweeps the `.scratch/` of the root a session started
in. A worktree's `.scratch/` is never harvested unless a session starts
in that worktree, and `git worktree remove` deletes it without warning.
Anything a delegate must hand back goes to a tracked path committed on
its branch (for example its mission folder), never to scratch.

## Naming conventions

The directory gives uniqueness; the file name gives readability and
decides what the harvester does with the file.

| File | Name | At session end |
|------|------|----------------|
| Commit message | `commit-msg.txt` (or `commit-msg-<topic>.txt`) | left in place, not harvested |
| PR or issue body | `pr-body.md` | harvested (no ephemeral pattern yet) |
| Captured output | `build.log`, `check.log`, `smoke-test.log` | left in place, not harvested |
| Throwaway data | `<name>.tmp` | left in place, not harvested |
| Temp script | `task.sh`, `task.ps1`, `probe-<topic>.py` | harvested |
| Notes, research | `<NAME>-<topic>.md` | harvested |

Only names that start with `commit-msg`, end in `.log` or `.tmp`, or are
`.md` files whose name contains `log`, `output` or `dump` count as
ephemeral. A commit message named `msg-fix.txt` is harvested as an
artifact. Avoid `log`, `output` and `dump` in the name of a `.md` you
want kept (`S2-Catalog.md` is treated as ephemeral). `.json` files named
`package-lock*`, `node_modules*`, `tsconfig*` or `*.config.json` are also
ephemeral. Files in subdirectories of the session dir are never harvested.

## Commit message pattern

Never inline a commit message, and never build one with `$(...)` or a
heredoc in the shell tool (`standing-order-guard` —
`shared/hooks/ait_hooks/hooks/standing_order_guard.py` via
`shared/hooks/dispatch.py` — enforces both in Claude Code, and runs in
`observe` mode on Antigravity/Cursor/Tier-2 harnesses, so self-enforce
until promoted to `enforce`). Write the file with your file-write tool
(`Write` in Claude Code, `write_file` in Antigravity), then commit with
it:

1. Write `<session dir>/commit-msg.txt`:

   ```
   Imperative subject line

   Body: what changed, why, how it was verified.
   ```

   Include an attribution line (`Co-Authored-By: ...`) **only** when
   your active harness's instructions define one; copy it verbatim from
   the instructions in your context at the time rather than reusing an
   old example (model names change). **In Antigravity, omit
   `Co-Authored-By:` entirely** (commander, 2026-12-10, RFI `1d6c-4`;
   aitools `reference/tool-ops-antigravity.md`).

2. Commit:

   ```bash
   git commit -F /abs/path/.scratch/session-<id>/commit-msg.txt
   ```

## PR body pattern

Write `<session dir>/pr-body.md` with your file-write tool, then:

```bash
gh pr create --base main --head feature/x --title "Title" --body-file /abs/path/.scratch/session-<id>/pr-body.md
```

The same works for `gh issue create --body-file` and
`gh pr comment --body-file`.

## Complex script pattern

Any command longer than about three lines, or one that needs `&&`,
`||`, `;`, `$(...)` or backticks, goes in a script file
(`standing-order-guard` enforces those inline in Claude Code and runs in
`observe` mode on Antigravity/Cursor/Tier-2 harnesses, so self-enforce
until promoted to `enforce`). Write the script with your file-write tool
(`Write` in Claude Code, `write_file` in Antigravity), then run it with
one shell tool call (`Bash` in Claude Code, `run_command` in
Antigravity).

macOS / Linux / Git Bash:

```bash
bash /abs/path/.scratch/session-<id>/task.sh
```

Windows / PowerShell (from Git Bash or PowerShell):

```bash
pwsh -NoProfile -File /abs/path/.scratch/session-<id>/task.ps1
```

Do not delete scratch files when you are done. The harvester decides
what to keep, and `rm` with globs is blocked.

## Lifecycle

Nothing in `.scratch/` is deleted by the harness.

- **SessionEnd** (harnesses with `SessionEnd`: Claude Code, Cursor, Grok
  Build, Codex, Gemini CLI —
  `shared/hooks/ait_hooks/hooks/harvest_session.py` via
  `shared/hooks/dispatch.py`, invoking installed
  `~/.aitools/bin/ait-harvest.py harvest` only, `#196`): copies every
  non-ephemeral top-level file of your session dir to
  `harvesting/<UTC date>_session-<id>_<name>` (files starting with
  `handoff` go to `.aitools/channel/handoffs/`), records it in the
  harvest manifest, writes a JSON `.harvested` record in the session
  dir, and clears `.scratch/.current-session` only if it still names
  that session's dir (gap G6). The session dir and every file in it stay
  on disk.
- **SessionStart** (`shared/hooks/ait_hooks/hooks/session_catchup.py`
  via `shared/hooks/dispatch.py`, invoking installed
  `~/.aitools/bin/ait-harvest.py catchup --deadline 10` only, `#196`):
  harvests verbatim any other `session-*` dir in this root that has new
  or unharvested files (for example a delegate's dir, an Antigravity
  session dir, or a session whose `SessionEnd` never ran), skipping live
  dirs and the current session's own dir (full id or legacy 10-char).
  `shared/hooks/ait_hooks/hooks/session_start_init.py` prints a count of
  dirs older than 24 hours and leaves them.
- **Antigravity (no `SessionEnd` event)**: Antigravity has no
  `SessionEnd` lifecycle hook (`supportsSessionEnd: false`), so scratch
  directories are not harvested automatically on exit
  (`shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` runs only a
  lightweight `Stop` `process-events` checkpoint when idle). Rely on
  `shared/hooks/ait_hooks/hooks/session_catchup.py` at the next
  `SessionStart` (in Antigravity, Claude Code, Cursor, or Grok Build),
  or run `/harvest` manually via the installed helper (`python3` on
  macOS/Linux, `python` on Windows:
  `python3 ~/.aitools/bin/ait-harvest.py catchup --cwd <repo>` or
  `python3 ~/.aitools/bin/ait-harvest.py harvest --session <id> --cwd <repo>`;
  source: aitools `scripts/ait-harvest.py`) when you want non-ephemeral
  scratch files harvested immediately.
- Old session dirs accumulate until someone removes them by hand (with
  a cleanup script, not an inline `rm` glob).

**Never put carry-forward artifacts in scratch.** Handoff files (by
default `/handoff` prints the handoff in the terminal and writes no file;
tested on Claude Code, other harnesses not yet tested), plans, running
estimates, mission reports and anything another session or
machine needs go to a tracked location (`plans/`, `reference/`,
`.aitools/channel/`) and are committed. A harvested copy is renamed
and only reaches other machines once someone commits `harvesting/`;
scratch itself never leaves the machine.

## .gitignore

`.scratch/` MUST be in `.gitignore` for every project. The aitools
repo has it. For other projects, add:

```
.scratch/
```

## Cross-References

- Governing rule: user rule `scratch.md` (source `shared/rules/scratch.md`
  in the aitools repo; copied to `~/.aitools/rules/` by deploy-harness and
  fanned out to `~/.claude/rules/` by setup-user-claude and to
  `~/.cursor/rules/scratch.mdc` by setup-user-cursor; read explicitly in
  Antigravity)
- Antigravity scratch, `.current-session`, and commit attribution
  specifics: aitools `reference/tool-ops-antigravity.md`
- Standing orders: USO "Scratch files for complex scripting" and USO
  "Simple Bash commands only" (user CLAUDE.md / `shared/claude-shared.md`);
  enforcement in `standing-order-guard`
  (`shared/hooks/ait_hooks/hooks/standing_order_guard.py` via
  `shared/hooks/dispatch.py` — enforce in Claude Code, observe in
  Antigravity/Cursor/Tier-2 harnesses; self-enforce until promoted)
- Delegation prompts (where to tell a delegate its dir): `/delegate`
  skill
- Artifact harvesting: `/harvest` skill
- Hook dispatcher & manifest: `shared/hooks/dispatch.py`,
  `shared/hooks/hooks-manifest.json`
- SessionStart hooks: `shared/hooks/ait_hooks/hooks/session_start_init.py`,
  `shared/hooks/ait_hooks/hooks/session_catchup.py`
- SessionEnd / Antigravity Stop checkpoint hooks:
  `shared/hooks/ait_hooks/hooks/harvest_session.py`,
  `shared/hooks/ait_hooks/hooks/harness_db_sessionend.py` (harvest logic
  in `scripts/ait-harvest.py`, deployed to `~/.aitools/bin/ait-harvest.py`)
