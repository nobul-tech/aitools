# Smoke Test Pattern — Detail

## Isolated HOME (mandatory for agents)

**Never run setup scripts, `deploy-harness`, `build-deploy.sh`, or
`aitools-install` against the real `HOME` from an agent or delegate** unless a
prompt explicitly quotes the commander's order (`/delegate` skill,
`@.claude/rules/deploy-paths.md`). Set `HOME` (macOS / Linux) or both
`USERPROFILE` and `HOME` (Windows) to a fresh **absolute** directory inside
your session scratch directory (`.scratch/session-<id>/`; relative paths escape
isolation) with a temporary config/dotprofile copy as needed, and invoke the
script by its worktree path.

Never write logs to the `.scratch/` root — always write to
`.scratch/session-<id>/` (`/scratch` skill). In Antigravity `run_command`, the
tool reports the command's exit code natively, so omit the trailing
`echo "exit: $?"` line (prefer single-line commands under USO "Simple Bash
commands only").

## Single script (Windows / PS1)

```bash
USERPROFILE="C:\abs\path\to\worktree\.scratch\session-<id>\test-home" HOME="/c/abs/path/to/worktree/.scratch/session-<id>/test-home" pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\abs\path\to\worktree\scripts\setup-foo.ps1" > .scratch/session-<id>/smoke-foo.log 2>&1
echo "exit: $?"
```

## Single script (macOS / Linux / bash)

```bash
HOME="/abs/path/to/worktree/.scratch/session-<id>/test-home" bash scripts/setup-foo.sh > .scratch/session-<id>/smoke-foo.log 2>&1
echo "exit: $?"
```

## Platform dispatch

On Windows (Git Bash), always use `pwsh -File` for `.ps1`. Never run `.sh`
setup scripts on Windows (`@.claude/rules/cross-platform.md` "OS guard + dispatch rule").

On macOS and Linux (including Claude Code web), run `.sh` directly. PS1 syntax
validation via `pwsh` is available when `pwsh` is installed (managed tool),
while Windows-guarded `.ps1` scripts refuse to execute on macOS and Linux
(`@.claude/rules/cross-platform.md`).

## Inspecting results

- **Exit code**: In Claude Code's `Bash` tool, inspect the printed `exit: $?`
  (or tool result); in Antigravity's `run_command`, the exit code is reported
  natively without a trailing `echo` line.
- **On failure (`exit != 0`)**: Read the log with `Read` (Claude Code) or
  `read_file` (Antigravity; continue with `ByteOffset` / `StartLine` if
  truncated at 800 lines / 46,080 bytes).
- **On success (`exit == 0`)**: When verifying specific output, search the log
  with `Grep` (Claude Code) or `grep` via `run_command` (Antigravity, which has
  no dedicated `Grep` tool; `@reference/tool-ops-antigravity.md`).

## Full install

```bash
# Windows (isolated USERPROFILE/HOME)
USERPROFILE="C:\abs\path\to\worktree\.scratch\session-<id>\test-home" HOME="/c/abs/path/to/worktree/.scratch/session-<id>/test-home" pwsh -NoProfile -ExecutionPolicy Bypass -File "C:\abs\path\to\worktree\scripts\aitools-install.ps1" > .scratch/session-<id>/smoke-install.log 2>&1
echo "exit: $?"

# macOS / Linux (isolated HOME)
HOME="/abs/path/to/worktree/.scratch/session-<id>/test-home" bash scripts/aitools-install.sh > .scratch/session-<id>/smoke-install.log 2>&1
echo "exit: $?"
```

Then verify with `Grep` (Claude Code) or `grep` via `run_command` (Antigravity):
- `grep -c '\[error\]' .scratch/session-<id>/smoke-install.log` — error log lines; should be 0
- `grep '\[ERR\]' .scratch/session-<id>/smoke-install.log` — the panel's red lines, one per
  error: `<name> <what>: <reason>`
- `grep '\[!\]' .scratch/session-<id>/smoke-install.log` — the panel's yellow lines, one per
  warning, each saying what is wrong or what to do
- `grep -F '  >>  ' .scratch/session-<id>/smoke-install.log` — the panel's ACTION lines

The panel format is `reference/logging.md` 8.5. A green `[ok]` line means the
tool has no warning and no error; a warning never recolours a tool's line. Only
the entry point that started the run (`aitools`, `aitools install`) draws the
panel. A setup script run on its own records nothing and draws no panel
(`reference/logging.md` 8.3, "Outside a run"): check its log lines instead. To
keep a run's summary file, set `AITOOLS_PRESERVE_SUMMARY=1`: a copy is kept as
`last-summary.txt` in the log directory.

## Cleanup

Leave the logs in the session scratch directory (`.scratch/session-<id>/`);
both the `SessionEnd` harvester (`shared/hooks/ait_hooks/hooks/harvest_session.py`)
and the `SessionStart` catch-up harvester
(`shared/hooks/ait_hooks/hooks/session_catchup.py`, invoked via
`shared/hooks/dispatch.py` — covering crashed sessions and harnesses without
`SessionEnd`, such as Antigravity) classify `*.log` files as ephemeral. Never
`rm` with a glob from the shell tool (`Bash` / `run_command`; USO "Simple Bash
commands only").

## Why not inline?

- Setup scripts produce 50-200+ lines with ANSI colors, winget progress bars, download stats
- Shell tool (`Bash` / `run_command`) output becomes unwieldy; pass/fail buried in noise
- Interactive prompts (winget agreements) can hang — scripts already handle these with `--accept-source-agreements` but output is still verbose
