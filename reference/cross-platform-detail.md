# Cross-Platform Detail

## Intent

### Purpose

Document the authoritative supported platforms and environments list,
cross-platform APIs, PowerShell 7 baseline, Windows gotchas, console I/O
handling, and Windows test execution rules behind
`.claude/rules/cross-platform.md`.

### Scope

Platform and environment detection APIs, PowerShell encoding and UTF-8 BOM
guard, Windows hook runners, console input mode and spinner details, and
Windows `.ps1` test suite inventory. Governing rules stay in
`.claude/rules/cross-platform.md`.

### Audience

Agents and maintainers writing, testing, or reviewing cross-platform scripts
and suites in aitools.

Detail and background for `.claude/rules/cross-platform.md`. This file is
referenced by `@` links from the rules file — it loads on demand, not every
session.

v1.3 (2026-12-30): updates `setup-user-antigravity` for Option AGY-Direct
(retiring the Antigravity bootstrap plugin; deploying native `AGENTS.md`,
`rules/*.md`, and `skills.json` `"exclude"`), adds `setup-user-agents`
(`~/.agents/skills/`), and updates Windows CI test-suite inventory (renames
the Antigravity suite to `tests/antigravity/test-antigravity-fanout.ps1`,
adds `tests/agents/test-setup-user-agents.ps1`, and updates `.ps1` / Python
suite counts).
v1.2 (2026-12-29, mission `M9638-002-lib-p2-toml-deploy-harness`): ratifies P-2
`cursor-cloud` environment detection (commander RFI `e7bd-17`) via
`AITOOLS_ENVIRONMENT=cursor-cloud` or Linux `${CURSOR_AGENT_SOCKET:-/run/cursor/api.sock}`
socket (`is_cursor_cloud` / `Test-CursorCloud`, pure `-CursorSocketExists`
parameter on `Resolve-AitoolsEnvironment`) and adds
`tests/cross-platform/test-environment-detection.{sh,ps1}`.
v1.1 (2026-12-11, mission `96a8-1-xplat-logging`): updated for multi-harness
Python 3.10+ hooks (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/`),
`HAK-11`/`HAK-12`, `Q-HAK-2` (`scripts/register-hooks.py`), Step `4b` `.ps1`
UTF-8 BOM guard, Antigravity (`scripts/setup-antigravity.sh/.ps1`,
`scripts/setup-user-antigravity.sh/.ps1`, Windows `cmd /c`), and current
Windows CI suites.

## Supported platforms and environments

Decided 2026-10-26 (commander). This section is the one authoritative list:
other docs point here and do not repeat it. aitools supports only:

| Kind | Supported | API value | Package (package path) |
|---|---|---|---|
| Platform | macOS (Apple Silicon; Intel best-effort) | `macos` | unsigned `.pkg` (Intune, Jamf) |
| Platform | Windows 11 | `windows` | `.intunewin` (Intune Win32 app) |
| Platform | Linux: Ubuntu 24.04 and 22.04 | `linux` | `.deb` (one, `Architecture: all`) |
| Environment | local (an agent on any platform above: Claude Code, Antigravity, Cursor / Grok Build) | `local` | the platform's package |
| Environment | Claude Code web (Ubuntu 24.04 VM) | `claude-code-web` | `.deb`, from the environment setup script |
| Environment | Cursor cloud (Ubuntu VM) | `cursor-cloud` (ratified 2026-12-29, P-2 / RFI `e7bd-17`) | `.deb`, from the install command of the project's Cursor `environment.json` |

Each is first-class. Anything else (other Linux distributions or package-manager
families such as dnf, WSL as a target) is unsupported: scripts may run there but
are not designed or verified for it. Intel Macs on the package path in v1 are
pending decision P-5 (proposed: unsupported; the dev path is unchanged).
Antigravity's Windows config directory (`%USERPROFILE%\.gemini\config`, used by
`scripts/setup-user-antigravity.ps1` and `scripts/register-hooks.py`) is marked
`# UNVERIFIED` until empirically verified on Windows 11
(`reference/tool-ops-antigravity.md`). The package path and the P-n decisions:
`plans/build-package/design.md`.

## OS guard patterns — rationale

**PowerShell guard**: Use `-not $IsWindows` (catches macOS AND Linux). Never
use `$IsMacOS` alone — it misses Linux. The `PSVersion.Major -ge 6` check
ensures the guard is transparent to PS 5.1 on Windows (where `$IsWindows` is
undefined).

**Prerequisite**: Guards MUST use structured logging (`LogError`/`log_error`),
not raw output (`Write-Host`/`echo`). This requires logging to be initialized
before the guard. Source `init-logging.ps1`/`init-logging.sh` after the lib
source and before the guard. See `script-standards.md` block order.

## Environment detection

Rule: `.claude/rules/cross-platform.md` "Environment branches". Decisions D-ENV1..D-ENV9
(2026-10-05) are recorded in the PR that introduced the API.

### Resolution (both libraries, at load time)

1. **Platform** from `uname -s` (bash) or `$IsWindows`/`$IsMacOS`/`$IsLinux` (PowerShell;
   PS 5.1, where they are undefined, is `windows`): `macos`, `linux`, `windows`,
   `unknown`.
2. **Environment**: an `AITOOLS_ENVIRONMENT` already set to `claude-code-web`,
   `cursor-cloud`, or `local` (case-sensitive) is an override; otherwise
   `CLAUDE_CODE_REMOTE=true` gives `claude-code-web`; otherwise on Linux when
   `${CURSOR_AGENT_SOCKET:-/run/cursor/api.sock}` exists as a Unix-domain socket
   (`[ -S ... ]` in bash; testable pure `-CursorSocketExists` boolean defaulting
   to `$false` on `Resolve-AitoolsEnvironment` in PowerShell) gives
   `cursor-cloud`; otherwise `local`.
3. `claude-code-web` and `cursor-cloud` exist only on Linux: on any other
   platform the environment is clamped to `local`.
4. An override that is invalid, or `claude-code-web` / `cursor-cloud` off
   Linux, is replaced by the resolved value; `logging_init` /
   `Initialize-Logging` logs one warning. When `AITOOLS_ENVIRONMENT` came from
   the process environment it stays exported with the resolved value, so child
   scripts resolve the same value without repeating the warning.
5. Every `logging_init` / `Initialize-Logging` writes one detail line:
   `platform=<p> environment=<e> (AITOOLS_ENVIRONMENT='...'
   CLAUDE_CODE_REMOTE='...' CURSOR_AGENT_SOCKET='...' type='...')`.
   `CLAUDE_CODE_REMOTE_ENVIRONMENT_TYPE` is logged, not used.

Signals: `CLAUDE_CODE_REMOTE=true` is documented by Claude Code for hooks and
setup scripts
to detect a cloud session. Rejected signals: a `config.json` key (lost on
container reclaim),
a CLI flag (does not reach hooks or children), `profile.json` (shared across
machines), and a
root + no-display probe (would apply the sandbox-off chrome-devtools args to any
root Linux
host). The environment Setup script runs before Claude Code starts and is not documented
to receive `CLAUDE_CODE_REMOTE` (unverified); it sets `AITOOLS_ENVIRONMENT=claude-code-web`
explicitly.

### API

| Bash (`aitools-lib.sh`) | PowerShell (`aitools-lib.ps1`) | Value / behaviour |
|---|---|---|
| `AITOOLS_PLATFORM` | `$AitoolsPlatform` | `macos`, `linux`, `windows`, `unknown` |
| `IS_MACOS`, `IS_WINDOWS`, `IS_LINUX` | (`$IsWindows` etc. built in) | `true` / `false` |
| `AITOOLS_ENVIRONMENT` | `$AitoolsEnvironment` | `local`, `claude-code-web`, or `cursor-cloud` |
| `is_claude_code_web` | `Test-ClaudeCodeWeb` | true in Claude Code web |
| `is_cursor_cloud` | `Test-CursorCloud` | true in Cursor cloud (P-2, RFI `e7bd-17`) |
| `is_local_environment` | `Test-LocalEnvironment` | true for a local agent |
| `write_environment_skip TOOL REASON` | `Write-EnvironmentSkip -Tool -Reason` | info line + `OK` row `n/a (<environment>)` |
| -- | `Resolve-AitoolsPlatform`, `Resolve-AitoolsEnvironment` | pure resolvers (testable from any platform; `-CursorSocketExists` defaults to `$false`) |

The value list is closed. A new environment is added by decision: a new value,
its signal, and the scripts that branch on it.

Cursor cloud is a supported environment (commander, 2026-10-26; "Supported
platforms and environments" above), ratified via decision P-2 (commander RFI
`e7bd-17`, 2026-12-29): value `cursor-cloud`, set explicitly as
`AITOOLS_ENVIRONMENT=cursor-cloud` (e.g. by the install command of the project's
Cursor `environment.json`) or detected on Linux when the Cursor metadata socket
`${CURSOR_AGENT_SOCKET:-/run/cursor/api.sock}` exists as a Unix-domain socket
(`[ -S ... ]`). On non-Linux platforms, `cursor-cloud` is clamped to `local`
(with the standard override warning when explicitly requested via
`AITOOLS_ENVIRONMENT`). Unit tests:
`tests/cross-platform/test-environment-detection.sh` and
`tests/cross-platform/test-environment-detection.ps1`.

### Hooks

Canonical hooks are **Python 3.10+ stdlib modules** under
`shared/hooks/ait_hooks/` (policy modules in `shared/hooks/ait_hooks/hooks/`,
per-harness ingress/egress/config adapters in `shared/hooks/ait_hooks/adapters/`)
invoked through the multiplexed dispatcher `shared/hooks/dispatch.py` and
registered per harness from `shared/hooks/hooks-manifest.json` (v2.0) by
`scripts/register-hooks.py` (called by unified `scripts/setup-user-hooks.sh/.ps1`,
`Q-HAK-2`). Python hooks run natively across macOS, Linux, and Windows with no
OS guard and read `AITOOLS_ENVIRONMENT` / `CLAUDE_CODE_REMOTE` via `os.environ`
without sourcing bash libraries. Per-harness observe-then-enforce rollout
(`HAK-11`, `.claude/rules/hook-rollout.md`) keeps Claude Code at its existing
modes while newly onboarded harnesses (`antigravity`, `cursor`, and opt-in
Tier-2 harnesses) start `PreToolUse` checks in `"observe"`.

Legacy subprocess bash hooks (`shared/hooks/**/*.sh`, currently
`shared/hooks/legacy/workflow-delegation-guard.sh`, exempt via `HAK-12` `**`
glob support in `tests/os-guards/classify-guards.pl`) cannot source
`aitools-lib.sh`. Any bash hook that needs the platform or environment copies
the code between `# --- BEGIN aitools environment block ---` and
`# --- END aitools environment block ---` in `scripts/aitools-lib.sh` verbatim,
markers included. The block is bash 3.2 compatible, `set -u` safe and depends
only on `uname`. Embedding keeps `shared/hooks/**/*.sh` runnable standalone for
smoke tests (and `setup-user-hooks.sh/.ps1` is now a pure-extract wrapper over
`~/.aitools/bin/register-hooks.py` with zero hook-embedding template duplication
in `build-deploy.sh`). No hook embeds the block yet; a check that compares each
copy with the library is planned for when one does.

### Reporting a step that does not apply

`write_environment_skip` / `Write-EnvironmentSkip` logs one info line and writes
one `OK`
record with status `n/a (<environment>)`, matching the tool platform state
`n/a`. The panel
shows it as the tool's green line unless a warning or an error is recorded under
the same
tool name (`reference/logging.md` 8.5). Not a warning: a warning reports
something that is
wrong or that still needs the user (`reference/logging.md` 8.3 "What is a
warning"), and a
step that does not apply here is neither. Not "skipped": that word is governed
as the
user's choice in managed file deployment.

### Example (setup-user-mcp.sh, D-CHR2)

```bash
if is_claude_code_web; then
    CHROME_MCP_CMD=(npx -y chrome-devtools-mcp@latest --isolated --headless --chromeArg=--no-sandbox)
else
    CHROME_MCP_CMD=(npx chrome-devtools-mcp@latest --isolated)
fi
```

`setup-user-mcp.ps1` has no branch: on Windows the environment is always `local`.

## PowerShell 7 baseline — legacy workarounds

PS 7 (`pwsh`) is the project baseline. Existing PS 5.1 workarounds remain in
scripts — harmless on PS 7, cleanup deferred. Patterns you'll see:

- `if/else` instead of ternary `$x ? $a : $b`
- Chained `Join-Path` calls instead of 3+ arguments
- `[System.IO.File]::WriteAllText()` instead of `Set-Content -Encoding UTF8`
- `$null = [Parser]::ParseFile(...)` to suppress AST dump
- `ConvertPSObjectToHashtable` helper for JSON round-tripping

`scripts/hh.ps1` is PowerShell 7 only (commander, 2026-11-14: "17) its is pwsh
7 only"). It is UTF-8 without a BOM and has non-ASCII strings, so Windows
PowerShell 5.1 (which reads such a file as ANSI) cannot parse it. Its
`#Requires -Version 7.0` line makes 5.1 refuse it with a version message instead
of parse errors, whether it is run with `-File` or through the profile's `hh`
function (verified with 5.1.26100).

## PowerShell `.ps1` UTF-8 BOM guard (Step `4b`)

All tracked `.ps1` files must be UTF-8 **without** a leading byte-order mark
(`\xEF\xBB\xBF`). During PRs `#211`–`#213`, Antigravity's `edit_file` was
observed injecting UTF-8 BOMs into edited `.ps1` files, which breaks line-1
anchors (`^#`) and introduces spurious diff noise.

`scripts/check-pre-commit.sh` and `scripts/check-pre-commit.ps1` Step `4b`
(`UTF-8 BOM (.ps1)`) check every staged `.ps1` file for leading bytes
`0xEF 0xBB 0xBF` (`HAK-12`):

- Without `--fix` / `-Fix`: fails Step `4b` naming the affected `.ps1` files.
- With `--fix` / `-Fix`: strips the 3-byte BOM (`PERLIO=:perlio perl -i -0777
  -pe 's/\A\xEF\xBB\xBF//'` on macOS/Linux; `[System.IO.File]::WriteAllBytes`
  slicing bytes `3..` on Windows) and re-stages the file.

## Multi-harness hook runners & Python validation (Windows)

Each Tier-1 harness executes hook `command` strings through a different Windows
shell, handled per adapter in `shared/hooks/ait_hooks/adapters/` when
`scripts/register-hooks.py` generates native hook configs:

| Harness | Windows runner | Generated `dispatch.py` command convention |
|---|---|---|
| Claude Code (`~/.claude/settings.json`) | Git Bash (`sh -c` on POSIX) | Forward-slash normalized paths: `<python> "<hooks_root>/dispatch.py" --harness claude-code --event <Event> ...` (quotes `<python>` when it contains spaces) |
| Antigravity (`~/.gemini/config/hooks.json`, Windows `%USERPROFILE%\.gemini\config\hooks.json` `# UNVERIFIED`) | `cmd /c` (`sh -c` on POSIX) | Native backslashes on Windows; prefixes `call "<python>"` when the Python path contains spaces so `cmd.exe /c` Rule 2 does not strip outer quotes when multiple quoted tokens exist |
| Cursor (`~/.cursor/hooks.json`) | PowerShell (`sh -c` on POSIX) | Forward-slash normalized paths; prefixes `& "<python>"` on Windows so PowerShell invokes a quoted executable path cleanly |

**Non-shim Python 3.10+ validation:** `scripts/register-hooks.py`
(`validate_python_executable`) and `scripts/setup-user-hooks.ps1`
(`Resolve-AitoolsPython310`) require an absolute Python 3.10+ executable path
and reject Windows Store / system shims (`WindowsApps`, `System32`,
`Sysnative`, case-insensitive on both the provided path and `os.path.realpath`).

**Antigravity and universal-skills setup pairs:**
`scripts/setup-antigravity.sh/.ps1` manages the Antigravity CLI (`agy`),
Agents UI, and IDE surfaces. `scripts/setup-user-agents.sh/.ps1` fans shared
skills into `~/.agents/skills/` (presence-guarded via
`agents_skills_applicable` / `Test-AgentsSkillsApplicable`; never creates
`~/.agents/rules/` or `~/.agents/AGENTS.md`).
`scripts/setup-user-antigravity.sh/.ps1` (Option AGY-Direct; presence-guarded
on `~/.gemini/config`, never creating it and never modifying `config.json` or
`mcp_config.json`) cleans up legacy `~/.gemini/config/plugins/aitools/`
(verified backup outside `plugins/`), deploys `~/.gemini/config/AGENTS.md`
from `~/.aitools/instructions/USER.md`, fans `~/.aitools/rules/*.md` into
`~/.gemini/config/rules/*.md` (`trigger: always_on`), and reconciles
`~/.gemini/config/skills.json` `"exclude"` (`"/.agents/skills/<skill-name>"`,
3-state read-only `config.json.plugins` guard, omitting `"entries"`). Windows
`%USERPROFILE%\.gemini\config` is `# UNVERIFIED` until empirically tested on
Windows 11.

## PowerShell pipeline encoding (advisory)

On Windows, PowerShell can mangle non-ASCII bytes from external commands
(pandoc, curl, git) when piping through the console codepage. PS 7 improves
this but doesn't fully eliminate it. When non-ASCII content is expected:

- Prefer temp files over piping (`-o` flag, `[IO.File]::ReadAllText()`)
- Or set `[Console]::OutputEncoding = [System.Text.Encoding]::UTF8`

## .NET clipboard encoding gotcha (Windows)

`[System.Windows.Forms.Clipboard]::GetData("HTML Format")` returns a .NET
string where the UTF-8 clipboard bytes have been decoded as Windows-1252.
This produces mojibake: em-dash (U+2014) becomes `a]S`, NBSP (U+00A0) becomes
`A` + NBSP, curly quotes become `a]Y`/`a]o`, etc.

**Fix**: re-encode back to bytes via Windows-1252, then decode as UTF-8:

```powershell
$win1252 = [System.Text.Encoding]::GetEncoding(1252)
$rawBytes = $win1252.GetBytes($raw)
$raw = [System.Text.Encoding]::UTF8.GetString($rawBytes)
```

Only affects Windows (macOS clipboard via `osascript` handles encoding correctly).

## .NET vs PowerShell working directory

PowerShell's `Set-Location`/`cd` changes `$PWD` but NOT
`[Environment]::CurrentDirectory` (the .NET CWD). Any .NET API that takes a
relative path (`[IO.File]::WriteAllText`, etc.) resolves against the .NET CWD,
not `$PWD`.

**Always resolve to absolute paths before calling .NET file APIs:**

```powershell
$resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($relativePath)
[System.IO.File]::WriteAllText($resolved, $content, ...)
```

## Refresh-Path behavior (Windows)

`Refresh-Path` (aitools-lib.ps1) merges new PATH entries from the Windows
registry into the current session PATH after package manager installs. It is
**additive** — preserves existing entries (including those from the parent
process or `Ensure-ToolOnPath`) and only adds directories found in the
registry that are missing from the current PATH. Safe to call multiple times.

## bootstrap.ps1: runs under 5.1, launches pwsh 7 (Windows)

`scripts/bootstrap.ps1` (`irm ... | iex`) is the one script that may itself run
under Windows PowerShell 5.1, the shell a fresh machine has, so it stays ASCII and
5.1-parseable and loads no library. Everything it starts runs under PowerShell 7:
when `pwsh` is not on PATH it installs it with the tool registry's preferred
Windows method (`/tool-registry` skill, `pwsh`; the same winget command the Git
Bash forwarder in `aitools-install.sh` runs), refreshes PATH additively like
`Refresh-Path` (its own copy, `Update-SessionPath`), and stops with a message if
`pwsh` is still missing. Then it runs `aitools-install.ps1` and, when
interactive, `%USERPROFILE%\.local\bin\aitools.ps1 user init` and `aitools.ps1`
with `pwsh -NoProfile -ExecutionPolicy Bypass -File`. Until 2026-11-14 it ran the
installer with `powershell` (5.1), against the PS 7 baseline. `irm | iex` runs the
text in the caller's own session, so the body is one script block (`& { }`: its
`$ErrorActionPreference = 'Stop'`, variables and functions stay out of that
session) and it stops with `throw`, never `exit` (which would close the window).
Tests: `tests/bootstrap/test-bootstrap.ps1` (bootstrap under 5.1 with stubs, run
with `-File` and through `Invoke-Expression`).

## Git Bash PATH shadowing (Windows)

Git for Windows bundles tools in its `usr/bin/` directory (notably `perl`).
When Claude Code's Bash tool (Git Bash) spawns `pwsh`, the child process
inherits Git
Bash's PATH where `usr/bin/` may appear before managed tool install
directories (e.g., `C:\Strawberry\perl\bin`).

**Consequence**: `perl --version` from pwsh-spawned-by-Git-Bash may return
Git's bundled perl instead of the managed Strawberry Perl. Probe of 2026-11-14:
in Git Bash, `perl` printed `v5.42.3 cygwin`; in a native pwsh,
`C:\Strawberry\perl\bin\perl.exe` printed `v5.42.0 MSWin32` (Git's perl was
v5.38.2 when this was first written).

**Resolution in check scripts**: `check-lib.ps1` explicitly prepends the
managed Strawberry Perl install path on Windows, ensuring it takes priority
over Git's bundled version. Per the no-silent-failures rule (user CLAUDE.md USO
"No silent failures in reusable code"): if the managed tool
is not installed, the script fails — no fallback to Git's bundled version.

**Resolution in other contexts**: Use `Refresh-Path` (aitools-lib.ps1) or
read the Windows system PATH from the registry directly.

**Currently shadowed tools**: `perl` (the managed Strawberry Perl) confirmed.
The same PATH order also shadows Windows' own programs: `find` and `sort.exe`
(System32) and `bash` (the WSL launcher) confirmed (probes of 2026-11-14;
"Running tests on Windows" issue 1).

## Strawberry Perl text mode (Windows)

Strawberry Perl defaults to `:unix:crlf` PerlIO layers (text mode):
`\n` → `\r\n` on output, `\r\n` → `\n` on input. Git's bundled perl uses
`:unix:perlio` (no translation).

**Consequence**: Perl one-liners that explicitly write `\r\n` (e.g.,
`s/\n$/\r\n/`) produce double-CR (`\r\r\n`) under Strawberry Perl, because
the `:crlf` layer translates the `\n` inside the explicit `\r\n` again.

**Fix**: Set `PERLIO=:perlio` before invoking perl. This replaces the `:crlf`
layer with buffered binary I/O, matching Git perl's behavior. No-op for Git
perl (already uses `:perlio`).

Usage patterns:

```bash
# Script-wide (build-deploy.sh)
export PERLIO=:perlio

# Per-invocation
PERLIO=:perlio perl -pe 's/foo/bar/' file.txt
```

```powershell
# PowerShell
$env:PERLIO = ":perlio"
& perl -pe "s/foo/bar/" $file
```

**Why not sitecustomize.pl?** Strawberry Perl is not compiled with
`-Dusesitecustomize` — a `sitecustomize.pl` file will never be executed.
`PERLIO` is the only global override mechanism.

**Applied in**: `build-deploy.sh` (`export PERLIO=:perlio` near top).

## Windows console: input mode, jobs, spinner

**The input mode belongs to the console, not to a process.** A child run in
the same console (Git Bash / MSYS during build-deploy, node CLIs) can leave it
raw: `ENABLE_LINE_INPUT` and `ENABLE_ECHO_INPUT` off (seen: `0x2E8`, `0x208`).
The next `[Console]::ReadLine()` then echoes nothing and returns only when the
next key arrives, and that key leaks into the following prompt.

- `Read-ConsoleChoice` (`scripts/aitools-lib.ps1`) reads every menu answer in
  cooked mode: `[AitConsoleInput]::EnterCooked()` (PROCESSED, LINE and ECHO on,
  VIRTUAL_TERMINAL_INPUT off), the read, then the previous mode put back in a
  `finally`. Off Windows or with redirected stdin nothing is compiled or
  changed; EOF still returns `""` with a warning.
- `Save-ConsoleInputMode` / `Restore-ConsoleInputMode` (same file) guard a
  child run in this console: Step 2 (build-deploy) of `scripts/aitools.ps1`.
- One Add-Type type, `AitConsoleInput`, compiled lazily, at most once per
  process (`Initialize-AitConsoleInput`).
- No bash twin is needed: Git Bash keeps its own terminal state, so
  `read_tty_choice` is not affected by a raw Windows console.

**A job has no console.** `Start-Job` runs its script block in another pwsh
process with no console window and a redirected stdout. Whatever it writes with
`[Console]::Write` is never shown (not even through `Receive-Job`). Console UI
(spinners, prompts) must run in-process.

**The AI-merge spinner** (`Start-AiSpinner` / `Stop-AiSpinner` in
`scripts/aitools-lib.ps1`) runs in a second runspace of the same process
(`[powershell]::Create()` + `BeginInvoke()`). Parity with `_start_spinner` /
`_stop_spinner` in `scripts/aitools-lib.sh`: frame `\r  <c> <msg>`, chars
`/-\|`, 200 ms, clear `\r  \e[K`. One difference: bash writes `/dev/tty`;
PowerShell writes the console through stdout and does nothing when stdout is
redirected. Stop is synchronous (2 s cap, then the runspace is stopped and
disposed), and `Invoke-AiMerge` calls it in a `finally`: `scripts/aitools.ps1`
runs setup scripts in-process inside `try { & $scriptPath } catch`, so a
spinner left running after Ctrl+C or an error would keep drawing over the next
script, or over the pwsh prompt.

**The bash spinner is a separate process.** `_start_spinner` forks a
background subshell, and a background job of a non-interactive shell ignores
SIGINT, so Ctrl+C ended the script but not the spinner, which kept drawing on
`/dev/tty` (seen in Git Bash, mission M3b). Two guards (v0.77.1): the subshell
watches the shell that started it (`BASHPID`, `$$` on bash 3.2) and ends,
clearing its line, at the first 200 ms tick after that shell is gone, SIGKILL
included; and `_invoke_ai_merge` wraps `invoke_ai` in
`_spinner_traps_set` / `_spinner_traps_restore`, INT, TERM and EXIT traps that
stop the spinner, then hand over to the caller's own traps (saved and put back
unchanged). The PowerShell spinner needs neither: its runspace thread cannot
outlive its process, and Ctrl+C reaches the `finally` above. Tests: the spinner
cases of `tests/menus/test-menu-choice.sh`.

**Nothing else writes the console while the spinner runs.** Any other console
line lands in the spinner's row. `Invoke-AI` telemetry is therefore file-only:
`Write-AiLog`, the twin of bash `_ai_log` (same line format, same log file, no
counters). The user-facing line `>> AI merge: <backend> (balanced)` is printed
by `Invoke-AiMerge` before the spinner starts.

## Running tests on Windows

### The rule

The commander, 2026-11-14, verbatim:

> "For ai-merge, are you testing the shell script? we only need to test the ps1
> here on windows. [...] tests should be .ps1 here on windows and executed as
> powershell scripts, git bash scripts cause known issues."

> "1) yes, unless a script is explicitly marked as cross-platform for good
> reasons, such as build-deploy.sh and all perl/python scripts, sh scripts and
> tests should only run on linux/mac and ps1 on windows. launch followup mission
> to add a guard to those .sh scripts that should not run on windows or remove
> them from the CI through other means. windows ci tests should have the
> equivalent mac/linux .sh script in ps1. [...] 2) yes, same mission as 1 to
> remediate."

The questions those two answers reply to, in mission M6-Polish's wording (not
the commander's): 1) should the Windows CI job stop running `.sh` suites
through Git Bash; 2) may merges rely on CI for the `.sh` halves and on `.ps1`
runs for local Windows evidence.

So:

- `.sh` scripts and their tests run only on macOS and Linux; `.ps1` scripts and
  their tests run only on Windows.
- The exception is a script explicitly marked cross-platform for a good reason.
  The commander's examples: `build-deploy.sh` and all Perl and Python scripts.
  Such a script's tests run on Windows too: the Python suites natively, the
  suites of a bash script in Git Bash (its Windows runtime), and the Perl cases
  from the `.ps1` harness with the perl `scripts/check-lib.ps1` puts first on
  PATH (Strawberry Perl; no fallback to Git's bundled perl, issue 1 below).
- The marks are recorded in `.claude/rules/cross-platform.md` "OS guard
  exemptions", the list of unguarded scripts (hooks and the bash entry points are
  there because they run in Git Bash on Windows). RFI 38dc-7 (M6-Polish,
  2026-11-14) put that table to the commander as the record of what is
  explicitly cross-platform and asked him to approve or drop its unsettled rows.
  He answered row by row, verbatim: "7) build-package.sh is approved,
  relay-outbound.sh/.ps1 need os guards they are not exempt, the aitools
  dependency needs to be resolved (how to resolve it and resolving it need to be
  part of same mission), the aitools-json and validate should be recorded as
  exempt for those reasons, [...]". PR #167 (mission 38dc-23) gave
  `relay-outbound-prompt.sh/.ps1` OS guards and took them out of the exempt
  scripts. PR #166 (missions 38dc-13 and 38dc-27) records the answer for
  `build-package.sh` ("approved, commander 2026-11-14") and the helper modules
  ("commander, 2026-11-14"), and adds the rows "Cross-platform test suites" and
  "Perl and Python scripts". The entry-point row for `bootstrap.ps1` and
  `hh.ps1` still reads "rationale unrecorded, pending approval".
- On a Windows machine an agent tests with the `.ps1` suites, run as PowerShell
  scripts, plus the tests of explicitly cross-platform scripts. It does not run
  any other `.sh` suite through Git Bash, and does not fake `uname` to make a
  suite's bash half run there.
- Local Windows evidence is the `.ps1` runs and the runs of explicitly
  cross-platform scripts' tests. The `.sh` halves are tested by the
  macOS and Linux CI jobs, and a merge relies on CI for them (answer 2 above).

### How to run the tests

The `.ps1` suites: every tracked `tests/*/test-*.ps1`; the Windows CI job runs
each of them, and
`scripts/check-ci-suites.pl` fails CI when one is missing from the windows job
or runs in another. The eleven remaining suites from before PR #166 (the
`relay-outbound` suite was retired with the Agent Relay Channel on 2026-12-29):

| Suite | Tests |
|---|---|
| `tests/aitools-entry/test-console-mode-guard.ps1` | `aitools.ps1` console input-mode guard |
| `tests/aitools-entry/test-win-forwarder.ps1` | the bash entry point `scripts/aitools`, run in Git Bash, forwarding to `aitools.ps1` (arguments, exit codes, stdin, the dashboard call) |
| `tests/bootstrap/test-bootstrap.ps1` | `bootstrap.ps1` under Windows PowerShell 5.1, launching the installer and `aitools.ps1` under pwsh 7 (stubs) |
| `tests/check-lib/test-resolve-git-bash.ps1` | `ResolveGitBash` in `scripts/check-lib.ps1` |
| `tests/check-no-git-bash/test-check-no-git-bash.ps1` | the `check-*.ps1` scripts call Git Bash only in `check-pre-push.ps1` step 7 (`build-deploy.sh`) |
| `tests/logging/test-logging.ps1` | logging in `scripts/aitools-lib.ps1` |
| `tests/managed-files/test-managed-files.ps1` | `Deploy-ManagedFile`, AI merge included |
| `tests/managed-files/test-adopt-push.ps1` | dotprofile adopt, commit and push |
| `tests/menus/test-menu-choice.ps1` | `Read-MenuChoice` and the real menus, AI-merge preview included |
| `tests/pywinpty/test-setup-pywinpty.ps1` | `setup-pywinpty.ps1`, dev and MDM |
| `tests/setup-user-shell/test-setup-user-shell.ps1` | `setup-user-shell.ps1` PowerShell profile block |

The 22 added by PR #166 are the native harnesses of the suites whose `.sh`
drove `.ps1` code from Git Bash, plus two helpers' tests: the fifteen
script-suite ports (`tests/b8-consumers/`, `tests/claude-mdm/`,
`tests/hookin/`, the five `tests/profile/` suites, `tests/fanout-lib/`,
`tests/rules-fanout/`, `tests/rules-fanout-cursor/`, `tests/skills-fanout/`,
`tests/skills-legacy/`, `tests/deploy-harness/`, `tests/deploy-harness-mdm/`),
the five check-suite ports (`tests/check-pre-push/test-pre-push-step7.ps1`,
`tests/check-post-push/test-post-push-step7.ps1`,
`test-post-push-deploy-steps.ps1`, `test-menu-parity.ps1`,
`tests/check-pre-commit/test-pre-commit-steps3-10.ps1`),
`tests/lib/test-platform-lib.ps1` (the harness helpers) and
`tests/os-guards/test-os-guards.ps1` (every POSIX-guarded `.sh` refuses Git
Bash). Twelve more `.ps1` suites landed since PR #166:
`tests/antigravity/test-setup-antigravity.ps1`,
`tests/antigravity/test-antigravity-fanout.ps1` (renamed from the retired
Antigravity plugin suite under Option AGY-Direct),
`tests/agents/test-setup-user-agents.ps1`,
`tests/brew/test-setup-brew.ps1`,
`tests/markdown/test-setup-markdownlint-cli2.ps1`,
`tests/cross-platform/test-environment-detection.ps1`,
`tests/install-order/test-install-order.ps1`,
`tests/python/test-setup-python.ps1`,
`tests/uv/test-setup-uv.ps1`,
`tests/mcp/test-setup-user-mcp-antigravity.ps1`,
`tests/grok-config/test-grok-config.ps1`, and
`tests/check-script-compliance/test-logging-spec.ps1`.

Run each one as a PowerShell script:

```powershell
pwsh -NoProfile -File tests/menus/test-menu-choice.ps1
```

Also native on Windows: the 12 Python suites
(`python tests/harness-db/test-delegation-score.py`,
`python tests/harness-db/test-schema.py`,
`python tests/harvest/test-ait-harvest.py`, the 7 Python hook and registration
suites `python tests/hooks/test-ait-hooks-core.py`,
`test-ait-hooks-adapters.py`, `test-ait-hooks-tier2.py`,
`test-ait-hooks-guards.py`, `test-ait-hooks-lifecycle.py`,
`test-ait-hooks-pre-emit.py`, `test-register-hooks.py`, plus
`python tests/markdown/test-check-markdown.py` and
`python tests/rules-fanout/test-check-rule-metadata.py`) and the check
scripts (`pwsh -NoProfile -File scripts/check-pre-commit.ps1`,
`scripts/check-pre-push.ps1`; their `.sh` twins refuse Windows by their OS
guard). `check-pre-commit.sh/.ps1` also runs Step `4b` (`.ps1` UTF-8 BOM
guard), Step 17 (recursive `shared/hooks/**/*.sh` portability audit), Step 18
(`py_compile` on staged `.py` files), and Step 22 (`scripts/check-markdown.py`
on staged `.md` files). Since PR #167 their only Git Bash call is
`check-pre-push.ps1` step 7, which runs `build-deploy.sh`. The Windows CI job's
last step runs one more check the same way,
`scripts/check-script-compliance.ps1` (PR #160).

From Claude Code (or Antigravity `run_command` / Cursor):

- Use the PowerShell tool where the session has one. Its pwsh gets the Windows
  PATH.
- From the Bash tool (Git Bash), give the suite's absolute path and redirect the
  output to a log in the session scratch directory (`.claude/rules/smoke-test-pattern.md`):
  `pwsh -NoProfile -File
  C:/Users/<you>/repos/aitools/tests/menus/test-menu-choice.ps1 >
  <scratch>/menus-ps1.log 2>&1`.
  This pwsh inherits Git Bash's PATH (issue 1 below).
- Run the `.ps1` and Python suites your change touches. The cross-platform bash
  suites (`tests/hooks/test-*.sh`, `tests/build-deploy/`,
  `tests/pywinpty/test-setup-pywinpty.sh`, which tests the MDM pin embed through
  `build-deploy.sh`, and `tests/build-package/`) test explicitly cross-platform
  bash scripts (bash hooks under `shared/hooks/**/*.sh`, `build-deploy.sh`, and
  `build-package.sh`: RFI 38dc-7 above, `HAK-12`) and may run in Git Bash:
  `bash <absolute path>`. Every other `.sh` suite carries the POSIX guard and
  refuses Git Bash; its Windows half is its `.ps1` harness. The Perl cases of
  `scripts/check-menu-parity.pl` and `scripts/aitools-json.pl` run from
  `tests/check-post-push/test-menu-parity.ps1` and
  `tests/profile/test-profile.ps1`.

### Why not Git Bash: the known issues

Each was seen in aitools on Windows. The ones marked "probe" were re-checked on
2026-11-14 on the commander's workstation (Windows 11, Git Bash 5.3.15, pwsh 7).

1. **Git's Unix tools come first on PATH.** Git Bash puts Git's `usr/bin` ahead
   of `C:\WINDOWS\system32` and the managed tools, and every program it starts
   inherits that PATH, pwsh included. In a pwsh started from Git Bash,
   `Get-Command find -All` lists `C:\Program Files\Git\usr\bin\find.exe` before
   `C:\WINDOWS\system32\find.exe`; in the PowerShell tool's pwsh, only the
   System32 one (probe). A `.cmd` stub in `tests/menus/test-menu-choice.ps1` that
   counted lines with a bare `find`, run from a Git Bash script, got the Unix
   `find`, which walked the whole C: drive and hung the suite (mission
   M6-Polish; since PR #155 the stub calls `%SystemRoot%\System32\find.exe`).
   `perl`, `bash` and `sort.exe` are shadowed the same way ("Git Bash PATH
   shadowing" above; in pwsh itself a bare `sort` is still the `Sort-Object`
   alias, so the `sort` case hits `.cmd` stubs and `.exe` lookups). In test
   stubs, call Windows tools by their full path.
2. **`bash` means different programs.** In a native pwsh, `bash` is the WSL
   launcher (`%LOCALAPPDATA%\Microsoft\WindowsApps\bash.exe`); in a pwsh started
   from Git Bash, Git's `usr\bin\bash.exe` comes first (probe). For this reason
   the check scripts find Git Bash with `ResolveGitBash` (`scripts/check-lib.ps1`,
   v0.77.2); since PR #167 only `check-pre-push.ps1` step 7 calls it.
3. **NTFS permissions.** `chmod 000` on a file makes an append fail with
   "Permission denied", as on Linux. `chmod 000` on a directory blocks neither
   `cd` into it nor creating a file in it (probe). Mission M6-F saw the
   `step3-unresolvable` cases (a `chmod 000` directory) fail under Git Bash for
   this reason. A permission case written for macOS and Linux does not test the
   same thing in Git Bash.
4. **`grep` and CR.** Git for Windows `grep` drops the CR at the end of each
   input line before matching, and a pattern that is only a CR behaves like an
   empty pattern and matches every line: on a file whose only CR ends line 1,
   `grep -c $'\r'` counted 2 lines (probe), and `grep 'a$'` matches the line
   `a<CR>` (review probe, PR #159). `grep` cannot detect CRLF there; use
   `perl -ne '$c = 1 if /\r/; END { exit($c ? 0 : 1) }'`.
5. **MSYS rewrites arguments.** When Git Bash starts a native program (pwsh,
   `git.exe`, python), it rewrites arguments that look like POSIX paths:
   `/c/Users/x` arrives as `C:/Users/x`, and `--opt=/tmp/x` as
   `--opt=C:/Users/<you>/AppData/Local/Temp/x` (probe). A git revision with a
   `/` in the ref and a path that starts with a dot directory is rewritten too,
   as a Windows path list (the `:` read as its separator):
   `origin/main:.aitools/channel/relay.md` reaches `git.exe` as
   `origin\main;.aitools\channel\relay.md` and the lookup fails, while
   `origin/main:reference/x.md` and
   `HEAD:.aitools/x.md` pass unchanged (probe). `MSYS_NO_PATHCONV=1` turns the
   rewriting off (`tests/profile/test-config.sh` sets it so a `--drives-json`
   value is not rewritten), and then a `/c/Users/...` path reaches the program
   unconverted: `git.exe` fails with "cannot change to '/c/Users/...'" (mission
   38dc-09). The program under test sees arguments a user's shell would not
   pass.
6. **GNU tools, not BSD.** Git Bash runs GNU `grep`, `sed`, `stat`, `date` and
   `find`; macOS runs the BSD ones (`.claude/rules/cross-platform.md` "Hook
   portability"). A `.sh` suite that passes in Git Bash proves nothing about
   macOS, and on MSYS it does not prove Linux either.
7. **Pseudo-terminal runs are slow.** One menu suite, 2026-11-14 (mission
   M6-Polish): `test-menu-choice.ps1` took 31 s; `test-menu-choice.sh` through
   Git Bash with the pywinpty ConPTY took 62 s on the branch and 171-173 s
   against a mutant.
8. **A faked `uname` is not a Linux run.** Mission M6-F ran bash halves in Git
   Bash with `uname -s` exported as a function that prints `Linux`; the NTFS
   cases (issue 3) failed there and nowhere else. Such a run is not evidence for
   Linux; CI runs the bash halves on Linux.

### What CI runs on Windows today

The `windows` job of `.github/workflows/check.yml` has 69 test-suite steps, one
suite each: 45 `.ps1` suites run with `pwsh -NoProfile -File` (the 11 remaining
pre-PR-#166 suites, 22 PR #166 ports, and 12 suites added since PR #166
including `tests/antigravity/test-setup-antigravity.ps1`,
`tests/antigravity/test-antigravity-fanout.ps1`,
`tests/agents/test-setup-user-agents.ps1`,
`tests/markdown/test-setup-markdownlint-cli2.ps1`,
`tests/cross-platform/test-environment-detection.ps1`,
`tests/mcp/test-setup-user-mcp-antigravity.ps1`,
`tests/grok-config/test-grok-config.ps1`, and
`tests/check-script-compliance/test-logging-spec.ps1`), 12 Python suites run
natively with `python` (the 3 harness-db/harvest suites, 7
`tests/hooks/test-*.py` suites covering `ait_hooks` IR/runtime/dispatcher,
Tier-1 and Tier-2 adapters, guards, lifecycle/audit, pre-emission validation,
and `register-hooks.py`, plus `tests/markdown/test-check-markdown.py` and
`tests/rules-fanout/test-check-rule-metadata.py`), and 12 `.sh` suites run with
`shell: bash` (Git Bash). Steps that run no suite file: one tests inline in
pwsh ("Profile resolver (PowerShell, native machine id and hostname)"), the
last runs `scripts/check-script-compliance.ps1`, and the others set up and
probe the runner (git line endings, checkout, Python 3.12, pywinpty, the
runner probe, the Git Bash version), validate syntax across bash
(`bash -n`, recursively matching `shared/hooks/**/*.sh` via git pathspecs),
PowerShell (`[Parser]::ParseFile`), and Python (`python -m py_compile` across
`scripts/` and `shared/hooks/` including `shared/hooks/ait_hooks/`), build
`deploy/`, and check its drift. `scripts/check-ci-suites.pl` (linux job, "Every
test suite is in CI") enforces the split: a `.ps1` suite runs in the windows
job only, a POSIX-guarded `.sh` suite in the macos and linux jobs only, an
unguarded (cross-platform) `.sh` suite in all three.

The 12 `.sh` suites left are the cross-platform suites of
`.claude/rules/cross-platform.md` "OS guard exemptions": bash code whose
Windows runtime is Git Bash.

| `.sh` suites | What runs in Git Bash |
|---|---|
| the nine `tests/hooks/test-*.sh` suites | bash hooks and cross-platform hook runners (`shared/hooks/**/*.sh`, e.g. `shared/hooks/legacy/workflow-delegation-guard.sh`, `HAK-12`) |
| `tests/build-deploy/test-build-deploy-backup.sh` | `build-deploy.sh` (approved cross-language exception) |
| `tests/build-package/test-cli.sh` | `build-package.sh` (approved, commander 2026-11-14) |
| `tests/pywinpty/test-setup-pywinpty.sh` | the MDM pin embed, through `build-deploy.sh` |

What moved out of Git Bash in PR #166:

- The 20 `.sh` drivers of `.ps1` code became native `.ps1` harnesses (the
  fifteen script-suite ports and the five check-suite ports listed under "How
  to run the tests"). Their `.sh` halves carry the POSIX guard and test only the
  `.sh` scripts on macOS and Linux. The script-suite ports compare both halves
  with the same golden files (`tests/lib/platform-lib.sh` /
  `platform-lib.ps1`); the check-suite ports write the same expectations in
  each harness. Bash code that runs on Windows is still run from these
  harnesses in Git Bash where it is the subject: `build-deploy.sh` (claude-mdm,
  deploy-harness-mdm, skills-legacy, check-pre-push step 7), the Windows branch
  of `scripts/aitools` (hookin) and the Git Bash pwsh branch of
  `scripts/aitools-lib.sh` (profile test-lib).
- The `.sh` twins of `.ps1` suites (logging, managed-files x2, menus) and
  `tests/os-guards/test-os-guards.sh` carry the POSIX guard; their `.ps1`
  suites run on Windows. `tests/os-guards/test-os-guards.ps1` runs every
  POSIX-guarded `.sh` in Git Bash and checks that it refuses.

The bash AI merge (`_invoke_ai_merge`, reached from the `[m]` choice of
`deploy_managed_file` in `scripts/aitools-lib.sh`) has no Windows runtime path.
Its callers (`setup-user-claude.sh`, `setup-user-agents.sh`,
`setup-user-cursor.sh`, `setup-user-antigravity.sh`, `setup-user-skills.sh`,
`deploy-harness.sh`, and their generated dotprofile `deploy/` copies) carry the
POSIX guard, and on Windows `scripts/aitools` forwards to `aitools.ps1` (PR
#162), which runs the `.ps1` deploy scripts, whose merge is `Invoke-AiMerge`.
Since PR #166 no Windows CI step reaches it: the `.sh` suites that did
(`tests/menus/test-menu-choice.sh`, `tests/managed-files/test-managed-files.sh`,
`tests/managed-files/test-adopt-push.sh`) refuse Git Bash.
