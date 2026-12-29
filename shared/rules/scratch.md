## Session Scratch Files

### Intent

#### Purpose

Keep temporary repo files inside one session scratch directory.

#### Scope

Placement invariant, `/scratch` trigger, and harness boundaries.

#### Audience

Every agent writing temporary files in any repo.

### Governing principle

Put temporary repo files — scripts >3 lines or with `&&`, `||`, `;`, `$(...)`,
or backticks; logs; commit messages (`git commit -F`); and PR/issue/comment
bodies (`--body-file`) — in `<root>/.scratch/session-<id>/` using full `<id>`
verbatim (no 10-char cap). Write via file-write tool, never delete scratch,
never write `.scratch/.current-session` outside Claude Code, keep Antigravity
brain scratch non-repo only, and track carry-forward artifacts.

Invoke `/scratch` for temp files, scripts, or commit/PR bodies, when
`Session scratch directory:` is absent, or in a worktree/subagent.

### Cross-references

- `/scratch`, `/harvest`, `~/.aitools/reference/scratch-reference.md`
