## Smoke Test Pattern (this repo)

When running setup scripts as functional smoke tests from any AI agent (Claude Code, Antigravity, Cursor / Grok Build):

1. **Redirect output to a log file** — never parse setup script output inline
2. **Check exit code** — the shell tool (Bash / `run_command`) result shows just the exit code
3. **Read the log only if needed** — on failure, or to verify specific content

Platform dispatch: `pwsh -File` for `.ps1` on Windows, `bash` for `.sh` on macOS and Linux (and Claude Code web).

Details and examples: `@reference/smoke-test-pattern-detail.md`
