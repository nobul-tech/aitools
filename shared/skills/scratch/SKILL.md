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
`<id>` is the first 10 characters of the session id (Claude Code
session id, or Antigravity `Conversation ID`). In Claude Code, the
SessionStart hook `scratch-init.sh` creates it and prints it into
your context:

```
Session scratch directory: /Users/me/repos/proj/.scratch/session-10cf255a-c
```

`.scratch/` is gitignored. The workspace rule mentions
`.aitools/scratch/`; no hook or harvester uses that path today.

### Finding your directory

1. **Main agent**: use the path from the `Session scratch directory:`
   line in your context. Write it into later commands literally.
2. **No such line** (hooks not deployed, or context compacted in Claude
   Code): Read `<root>/.scratch/.current-session` read-only. Treat it as
   a hint, not a fact: it is one file per checkout, shared by every
   session there, and any Claude Code session's start overwrites it and
   any harvest deletes it. Use it only if it names `session-<your id>`;
   otherwise create your own directory as a delegate does (step 4),
   named after yourself.
3. **Antigravity** (main session or subagent): no `SessionStart` hook
   (`scratch-init.sh`) runs. Create `<root>/.scratch/session-<id10>/`
   manually (where `<id10>` is the first 10 characters of your
   `Conversation ID` or a short mission slug of 10 characters or fewer).
   **NEVER create or overwrite `<root>/.scratch/.current-session`** — it
   is shared with live Claude Code sessions in the same checkout. Keep
   Antigravity's built-in `~/.gemini/antigravity/brain/<id>/scratch/`
   for **non-repo** work only; all repo temp scripts, captured logs,
   commit messages, and PR bodies go in
   `<root>/.scratch/session-<id10>/`.
4. **Delegate** (sub-agent, background session, cloud agent): no
   SessionStart hook runs for you, so you have no directory until you
   make one. Use the path the delegation prompt gives you; if it gives
   none, create one named after yourself in the repo or worktree you
   work in:

   ```bash
   mkdir -p /abs/path/to/worktree/.scratch/session-S3-Build
   ```

   Keep the part after `session-` to 10 characters or fewer
   (`session-S3-Build`, not `session-S3-ScratchRule`). The catch-up
   harvester truncates it to 10 characters; a longer name is never
   harvested, and the miss makes it harvest the directory named in
   `.current-session` (a live session's) instead.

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
heredoc in the shell tool (the standing-order-guard blocks both in
Claude Code, and you self-enforce the same rule in Antigravity). Write
the file with your file-write tool (`Write` in Claude Code,
`write_file` in Antigravity), then commit with it:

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
   git commit -F /abs/path/.scratch/session-10cf255a-c/commit-msg.txt
   ```

## PR body pattern

Write `<session dir>/pr-body.md` with your file-write tool, then:

```bash
gh pr create --base main --head feature/x --title "Title" --body-file /abs/path/.scratch/session-10cf255a-c/pr-body.md
```

The same works for `gh issue create --body-file` and
`gh pr comment --body-file`.

## Complex script pattern

Any command longer than about three lines, or one that needs `&&`,
`||`, `;`, `$(...)` or backticks, goes in a script file (the
standing-order-guard blocks those inline in Claude Code, and you
self-enforce the same rule in Antigravity). Write the script with your
file-write tool (`Write` in Claude Code, `write_file` in Antigravity),
then run it with one shell tool call (`Bash` in Claude Code,
`run_command` in Antigravity).

macOS / Linux / Git Bash:

```bash
bash /abs/path/.scratch/session-10cf255a-c/task.sh
```

Windows / PowerShell (from Git Bash or PowerShell):

```bash
pwsh -NoProfile -File /abs/path/.scratch/session-10cf255a-c/task.ps1
```

Do not delete scratch files when you are done. The harvester decides
what to keep, and `rm` with globs is blocked.

## Lifecycle

Nothing in `.scratch/` is deleted by the harness.

- **SessionEnd** (Claude Code and Grok Build — `harvest-session.sh`, a shim for
  `ait-harvest.py harvest`): copies every non-ephemeral top-level file
  of your session dir to `harvesting/<UTC date>_session-<id>_<name>`
  (files starting with `handoff` go to `.aitools/channel/handoffs/`),
  records it in the harvest manifest, writes a `.harvested` marker in
  the session dir, and deletes `.scratch/.current-session`. The session
  dir and every file in it stay on disk.
- **SessionStart** (Claude Code and Grok Build — `session-catchup.sh`):
  harvests the same way any other `session-*` dir in this root that has
  no `.harvested` marker (for example a delegate's dir, an Antigravity
  session dir, or a session whose SessionEnd never ran).
  `scratch-init.sh` prints a count of dirs older than 24 hours and
  leaves them.
- **Antigravity (no `SessionEnd` event)**: Antigravity has no
  `SessionEnd` lifecycle hook, so scratch directories are not harvested
  automatically on exit. Rely on `session-catchup.sh` at the next Claude
  Code or Grok Build session start, or run `/harvest` manually
  (`python3 ~/.claude/hooks/ait-harvest.py catchup --cwd <repo>` or
  `python3 ~/.claude/hooks/ait-harvest.py harvest --session <id> --cwd <repo>`;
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
  enforcement in the standing-order-guard hook (self-enforced in
  Antigravity)
- Delegation prompts (where to tell a delegate its dir): `/delegate`
  skill
- Artifact harvesting: `/harvest` skill
- SessionStart hooks: `shared/hooks/scratch-init.sh`,
  `shared/hooks/session-catchup.sh`
- SessionEnd hook: `shared/hooks/harvest-session.sh` (logic in
  `scripts/ait-harvest.py`)
