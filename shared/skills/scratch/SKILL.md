---
name: scratch
description: "Use when writing a temp script, captured command output, commit
  message, PR body, issue body, or comment body; when a shell command is too
  long or compound to inline or blocked by standing-order-guard; when the
  session scratch directory is needed and no Session scratch directory line is
  in context; when a subagent or git worktree needs a scratch directory; or
  when naming a file under .scratch, even if the user did not say /scratch."
---

# Scratch

## Intent

### Purpose

Equip every agent to find or create its session scratch directory and
place temporary session files there.

### Scope

Managing temporary files in a `.scratch/` directory: SessionStart hook
creation, directory naming, finding the directory, Antigravity brain
scratch boundaries, subagent and worktree placement, file naming, and
writing temp scripts, captured output, commit messages, and PR, issue,
or comment bodies.

### Audience

Every agent creating or managing temporary session files in any repo,
and every delegating agent specifying a delegate's scratch path.

## Overview

A session's temporary repo files live in
`<root>/.scratch/session-<id>/`. Write those files there with the
file-write tool; do not inline them, and do not write them in the
`.scratch/` root, where names collide across sessions. Other tools
that write files should also use that directory.

## When to use

Use this skill when any of these arise:

- Writing a temp script, captured output, commit message, or PR,
  issue, or comment body
- `standing-order-guard` blocks a long or compound shell command
- The session scratch directory is needed and no
  `Session scratch directory:` line is in context
- A subagent or git worktree needs a scratch directory
- Naming a file under `.scratch`, or choosing a name whose harvest
  outcome matters
- The user says `/scratch`

## SessionStart hook

On session start, the SessionStart hook
`~/.aitools/hooks/ait_hooks/hooks/session_start_init.py`
(`%USERPROFILE%\.aitools\hooks\ait_hooks\hooks\session_start_init.py`
on Windows) creates the session scratch directory. When the harness
delivers that hook output, context contains:

```text
Session scratch directory: /abs/path/.scratch/session-<id>
```

The directory name is `session-<id>`:

- `<root>` is the git toplevel of the session working directory
  (`git rev-parse --show-toplevel`), or the working directory itself
  outside a repo.
- `<id>` is the full session id, used verbatim: Claude Code session
  id, Antigravity `Conversation ID`, or Cursor / Grok Build session
  id. Safe characters are `[A-Za-z0-9._-]+`. Never truncate the name
  to 10 characters.

The hook reuses the directory when it already exists. If a legacy
10-character directory already exists and the full-id directory does
not, the hook reuses that legacy directory. If the id is empty or
unsafe, the hook creates a directory named `session-` plus a random
suffix.

Subagents do not get this hook. On some harnesses the SessionStart
output never reaches the model; if the printed line is missing, use
Finding your directory.

`.scratch/` is gitignored.

## Finding your directory

1. If context contains a `Session scratch directory:` line, use that
   path literally in later commands.
2. If that line is missing and you are the main agent, create
   `<root>/.scratch/session-<id>/` yourself. Use the full session id.
   Names are used verbatim.
3. If you are a subagent, follow Subagents.
4. Do not treat `.scratch/.current-session` as the source of truth.
   The SessionStart hook writes that pointer only for Claude Code.
   Other harnesses and every subagent leave it alone.
5. Keep Antigravity's built-in
   `~/.gemini/antigravity/brain/<id>/scratch/`
   (`%USERPROFILE%\.gemini\antigravity\brain\<id>\scratch\` on Windows)
   for **non-repo** work only; repo temporary files always go in
   `<root>/.scratch/session-<id>/`.

## Subagents

A subagent gets no SessionStart hook, so it has no scratch directory
until one is named or created.

The default process below applies unless the current repo or the user
gives its own directions for how subagents work with scratch. When
those directions exist, follow them.

Default process:

1. Use the scratch directory path the delegation prompt names.
2. If the prompt names none, create
   `<root>/.scratch/session-<mission name>/` in the repo or worktree
   you work in:

   macOS / Linux (bash):

   ```bash
   mkdir -p /abs/path/.scratch/session-<mission-name>
   ```

   Windows (PowerShell):

   ```powershell
   New-Item -ItemType Directory -Force -Path 'C:\abs\path\.scratch\session-<mission-name>'
   ```

3. Put your temporary files only in that directory.
4. A git worktree is its own git toplevel, so it has its own
   `.scratch/`. Use the worktree directory, not the main checkout's.
5. Anything you must hand back goes to a tracked path. Scratch never
   leaves the machine, and `git worktree remove` deletes the worktree
   `.scratch/`.

The launching agent may name the subagent's scratch directory by
absolute path in the delegation prompt, unless the repo or the user
has given other directions.

## What belongs in scratch

Put these in the session scratch directory:

- every temp script (longer than about three lines, or using `&&`,
  `||`, `;`, `$(...)`, or backticks)
- every captured command or check output
- every commit message
- every PR, issue, or comment body

Write each file with the file-write tool (`Write` in Claude Code,
Cursor, and Grok Build; `write_file` in Antigravity), not with heredocs
or `echo` redirects in a shell call. A file-write keeps the body out of
the shell tool.

Keep carry-forward artifacts out of scratch: plans, mission reports,
decisions, and anything another session or machine needs. Those go to
a tracked path.

## Naming

The directory gives uniqueness. The file name gives readability.

| File | Name |
| --- | --- |
| Commit message | `commit-msg.txt` or `commit-msg-<topic>.txt` |
| PR, issue, or comment body | `pr-body.md` |
| Captured output | `build.log`, `check.log`, `smoke-test.log` |
| Throwaway data | `<name>.tmp` |
| Temp script | `task.sh`, `task.ps1`, `probe-<topic>.py` |
| Temporary notes | `<name>-<topic>.md` |

Start a commit-message file with `commit-msg`. End captured output
with `.log`. End throwaway data with `.tmp`. Keep the files you care
about at the top level of the session directory.

## Commit message

Write the commit message to `<session dir>/commit-msg.txt` with the
file-write tool, then commit with that file:

macOS / Linux (bash):

```bash
git commit -F /abs/path/.scratch/session-<id>/commit-msg.txt
```

Windows (PowerShell):

```powershell
git commit -F 'C:\abs\path\.scratch\session-<id>\commit-msg.txt'
```

## PR, issue, or comment body

Write the body to `<session dir>/pr-body.md` with the file-write
tool, then pass that file:

macOS / Linux (bash):

```bash
gh pr create --body-file /abs/path/.scratch/session-<id>/pr-body.md
```

Windows (PowerShell):

```powershell
gh pr create --body-file 'C:\abs\path\.scratch\session-<id>\pr-body.md'
```

The same `--body-file` pattern works for `gh issue create` and
`gh pr comment`.

## Temp script

Put every temp script in the session scratch directory. Write it with
the file-write tool.

## Leave the files

Do not delete scratch files when you are done. Leave the directory in
place so the session's temporary files stay together.

## Common mistakes

| Excuse or miss | What to do instead |
| --- | --- |
| Inline a commit message. | Write `commit-msg.txt`; `git commit -F`. |
| Put it in `.scratch/` root. | Use `session-<id>/`. Names collide. |
| Truncate the id to 10 characters. | Use the full id or mission name. |
| Reuse `.current-session`. | Use your own session directory. |
| Write subagent files in main scratch. | Use the worktree `.scratch/`. |
| Put repo temp files in Antigravity brain scratch. | Use `<root>/.scratch/session-<id>/`; brain scratch is for non-repo work only. |
| Save a plan or report in scratch. | Use a tracked path. |
| Delete the scratch dir when done. | Leave it. |

## Red flags

Stop and fix the path or name if you are about to:

- write a temp script, log, commit message, or PR body outside your
  session scratch directory
- put temporary repo files in Antigravity's
  `~/.gemini/antigravity/brain/<id>/scratch/` instead of
  `<root>/.scratch/session-<id>/`
- inline a commit message or PR body instead of writing it in the
  session scratch directory
- truncate a session directory name to 10 characters
- create or overwrite `.scratch/.current-session` from a harness
  other than Claude Code, or from a subagent
- put a carry-forward artifact in scratch
- follow this skill's subagent defaults after the repo or the user
  has given other scratch directions

## Cross-references

- Governing rule: user rule `scratch.md`
- Harvest policy: `/harvest`
- Delegation prompts: `/delegate`
- Hook and harvester reference:
  `~/.aitools/reference/scratch-reference.md`
  (`%USERPROFILE%\.aitools\reference\scratch-reference.md` on Windows)
- SessionStart hook:
  `~/.aitools/hooks/ait_hooks/hooks/session_start_init.py`
  (`%USERPROFILE%\.aitools\hooks\ait_hooks\hooks\session_start_init.py`
  on Windows)
