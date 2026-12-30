## Cross-Platform Awareness (this repo)

### Intent

#### Purpose

Govern platform targeting, OS guards, environment branching, cross-language
exceptions, PowerShell encoding, and hook portability across every supported
platform and environment in the aitools repo.

#### Scope

Supported platforms and environments pointer, Windows managed Git Bash, equal
platform visibility, one-script-per-tool (D-ENV0), environment branches, OS
guard patterns and exemptions table, cross-language exceptions, PowerShell 7
baseline, UTF-8 no-BOM enforcement, Windows platform gotchas, pre-validation
commands, hook portability, and rule loading across harnesses.

#### Audience

Every agent and maintainer authoring, reviewing, or auditing scripts, hooks,
tests, or docs in the aitools repo, plus `tests/os-guards/classify-guards.pl`
reading the OS guard exemptions table.

### Supported platforms and environments

This repo is explicitly cross-platform — it provides tooling for every supported
platform and environment.

Decided 2026-10-26 (commander): macOS, Windows 11, Linux (Ubuntu 24.04 and
22.04); environments `local` (Claude Code, Antigravity, Cursor / Grok Build),
Claude Code web, Cursor cloud. Each is first-class; anything else is
unsupported. The authoritative list, API values and per-item detail:
`@reference/cross-platform-detail.md` "Supported platforms and environments".
Do not restate the list elsewhere; point to that section.

When writing scripts or paths **in this repo**:

- Provide both `.ps1` and `.sh` variants for setup/utility scripts (including
  `scripts/setup-antigravity.sh/.ps1`, `scripts/setup-user-agents.sh/.ps1`, and
  `scripts/setup-user-antigravity.sh/.ps1`; Windows `%USERPROFILE%\.gemini\config`
  is marked `# UNVERIFIED` until empirically verified on Windows 11)
- Use forward slashes in paths when possible (works on both platforms)
- Repos live under `~/repos/` (macOS, Linux) / `%USERPROFILE%\repos\` (Windows)
- Use `$HOME` or `~` for user directory references, not hardcoded paths
- After creating `.sh` files on Windows, always run
  `git update-index --chmod=+x <file>`

### Windows: managed bash (first-class for all agents)

On Windows, the **harness-managed** shell for bash scripts (`build-deploy.sh`,
`aitools` bash dispatch, hooks) is **Git Bash** from **Git for Windows**
(`…\Git\bin\bash.exe`). **Do not** treat **WSL** `bash` as the canonical
managed bash: different paths, lifecycle, and `Get-Command bash` often
resolves to the WSL shim, which breaks version checks and confuses agents.

- **Install / upgrade:** Git for Windows (winget: `Git.Git`).
- **Verification:** `scripts/setup-bash.ps1` only probes known Git Bash paths
  (no generic PATH fallback) so install summaries stay truthful.

### Equal platform visibility

When showing usage examples in docs, always show both macOS/Linux (bash) and
Windows (PowerShell). Never abbreviate one platform as "same but .ps1".
Enforced as a PSO in CLAUDE.md.

### Platform targeting principle

Scripts come in platform pairs: `.sh` targets macOS/Linux, `.ps1` targets
Windows. Every script must have both variants unless listed in the exemptions
table. The OS guard enforces at runtime; header comments document platform.

### One script per tool (D-ENV0)

One `.sh` per tool for every POSIX platform and environment, paired with one
`.ps1`. Do not split scripts per OS or per environment. Divergence (package
managers, paths, environment behaviour) goes into library helpers chosen by
capability or by the environment API (a library helper per package manager,
chosen by capability, e.g. `command -v brew` vs `command -v apt-get`; no such
helper is shared yet). A script may be split only when its OS paths share almost
nothing; record the split as an exception in this file. Decided 2026-10-05.

### Environment branches

**Platform** is the operating system; **environment** is where and how the
agent runs (governed terms, `/glossary` skill). A script may branch on the
environment only where a recorded decision names that environment (e.g.
D-CHR2 for the Claude Code web chrome-devtools args).

- **Detect** only through the library API: `is_claude_code_web` /
  `Test-ClaudeCodeWeb`, `is_cursor_cloud` / `Test-CursorCloud`,
  `is_local_environment` / `Test-LocalEnvironment`, `$AITOOLS_ENVIRONMENT` /
  `$AitoolsEnvironment` (`local`, `claude-code-web`, or `cursor-cloud` — P-2
  ratified via RFI `e7bd-17`), `$AITOOLS_PLATFORM` / `$AitoolsPlatform`. Never
  read `CLAUDE_CODE_REMOTE` or `CURSOR_AGENT_SOCKET` directly. Override:
  `AITOOLS_ENVIRONMENT`. `claude-code-web` and `cursor-cloud` exist only on
  Linux. Detail: `@reference/cross-platform-detail.md` "Environment detection".
- **PowerShell parity** is at the library level. A `.ps1` behind the Windows
  guard never branches on the environment (always `local` there, so the branch
  is dead code); the `.sh` header says so.
- **Hooks**: canonical hooks are Python 3.10+ stdlib modules under
  `shared/hooks/ait_hooks/` dispatched by `shared/hooks/dispatch.py` and read
  environment variables directly via `os.environ`. Legacy bash hooks
  (`shared/hooks/**/*.sh`) cannot source `aitools-lib.sh`: copy the block
  between `# --- BEGIN aitools environment block ---` and `# --- END ... ---`
  in `@scripts/aitools-lib.sh` verbatim, markers included.
- **Not applicable here**: report one `OK` row `n/a (<environment>)` with
  `write_environment_skip` / `Write-EnvironmentSkip`. Not `WARN`, not "skipped"
  (a governed deployment outcome).
- **Test** all values with `CLAUDE_CODE_REMOTE` / `CURSOR_AGENT_SOCKET` /
  `AITOOLS_ENVIRONMENT` set per case, under an isolated `HOME`; never against
  the live user config.

### OS guard patterns

Canonical, copyable patterns. Rationale: `@reference/cross-platform-detail.md`

**PowerShell (Windows scripts):**

```powershell
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    LogError "This script is for Windows. On macOS/Linux, use the .sh version."
    exit 1
}
```

**Bash (macOS/Linux scripts):**

```bash
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        log_error "This script is for macOS/Linux. On Windows, use the .ps1 version."
        exit 1 ;;
esac
```

Guards MUST use structured logging. Source `init-logging` before the guard.
A script that runs with no aitools-lib beside it (`bootstrap.sh`, run from
curl; `hh.sh`, installed alone as `~/.local/bin/hh`) cannot: its guard prints
the structured line itself, to stderr:

```bash
printf '[%s] [<name>] [error] This script is for macOS/Linux. ...\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >&2
```

A sourced `.sh` file with an OS guard also writes the structured line itself
(loading init-logging there would re-initialize the caller's log) and returns 1
instead of exiting (`[ "${BASH_SOURCE[0]}" = "$0" ] || return 1`, then
`exit 1`), so the refusal does not end the caller's shell.

**Test suites** (commander, 2026-11-14: "sh scripts and tests should only run
on linux/mac and ps1 on windows"). Every `tests/<dir>/test-*.sh` carries the
POSIX guard, every `tests/<dir>/test-*.ps1` the Windows guard, unless the suite
is listed in the exemptions table below as cross-platform. A suite that tests a
`.sh`/`.ps1` pair has two harnesses: the `.sh` runs the `.sh` scripts on macOS
and Linux, the `.ps1` runs the `.ps1` scripts on Windows with native pwsh
(helpers: `@tests/lib/platform-lib.ps1`). The harnesses ported in 2026-11
(PR #166) have the same shared cases, plus platform-only cases on each side
(e.g. the Windows locked-file and ACL cases); the script-suite ports also
compare against the same golden files, while the check-suite ports
(check-pre-push, check-post-push, check-pre-commit) write the same
expectations in each harness (golden files are a follow-up). The older twins
(managed-files, adopt-push, logging, menus, setup-user-shell)
do not yet share cases (known gaps, different case counts, no golden files).
Test harnesses have no logging library: the guard prints to stderr, first
thing after `set` / `param` and, in a `.ps1`, its `-Help` handler (help is
printed on every platform; anything else refuses). The bash guard adds a
second case on `BASH_VERSINFO[5]`, bash's compiled-in machine type, which
neither a `uname` shim on PATH nor an exported `OSTYPE` can change:

```bash
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        printf 'This script is for macOS/Linux. On Windows, run tests/<dir>/test-<name>.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
case "${BASH_VERSINFO[5]:-}" in
    *-msys*|*-cygwin*|*-mingw*)
        printf 'This script is for macOS/Linux. On Windows, run tests/<dir>/test-<name>.ps1 with pwsh.\n' >&2
        exit 1 ;;
esac
```

```powershell
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    [Console]::Error.WriteLine("This script is for Windows. On macOS/Linux, run tests/<dir>/test-<name>.sh with bash.")
    exit 1
}
```

On Windows, agents run only `.ps1` suites (and the cross-platform suites in
the table below); a `.sh` suite is never run past its guard, and `uname`,
`OSTYPE` or `BASH_VERSINFO` are never spoofed.

### OS guard exemptions

| Category | Scripts | Rationale |
|----------|---------|-----------|
| Shared libraries | `aitools-lib.sh/.ps1`, `check-lib.sh/.ps1` | Dot-sourced, never invoked directly |
| Init libraries | `init-logging.sh/.ps1` | Sourced for initialization |
| Hooks | `shared/hooks/**/*.sh` | Cross-platform bash hooks (currently `shared/hooks/legacy/workflow-delegation-guard.sh`; `HAK-12` `**` glob support in `tests/os-guards/classify-guards.pl`) run in bash on all platforms; canonical Python 3.10+ hooks (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/`) carry no OS guard (see Perl and Python scripts row) |
| Shell alias modules | `shared/shell/aliases.sh/.ps1` | Sourced into shell profiles |
| Build scripts | `build-deploy.sh`, `build-package.sh` (approved, commander 2026-11-14) | Bash-only builders, run in Git Bash on Windows; see cross-language exceptions |
| Scratch/test files | `.scratch/*.sh` | Temporary, not deployed |
| Entry points sourced or run on any platform (rationale unrecorded, pending approval) | `bootstrap.ps1`, `hh.ps1` | Bootstrap/shell helpers: `bootstrap.ps1` and `hh.ps1` are the Windows entry points (no guard yet). `bootstrap.sh`, `hh.sh`, `init-hh-hooks.sh` and `analyze-session.sh` carry the POSIX guard since 2026-11-14 (commander: "add an OS guard to all of them") |
| Helper modules (commander, 2026-11-14) | `aitools-json.ps1`, `_validate-ps1.ps1` | Dot-sourced / called by other scripts, never a setup entry point |
| Entry points with Windows branches (2026-11-01, review-after; `aitools` reason 2026-11-14) | `aitools-install.sh`, `aitools`, `scripts/githooks/pre-commit` | Run on every platform: on Windows (Git Bash) `aitools-install.sh` forwards to `aitools-install.ps1`, `aitools` (the extensionless bash entry point) forwards to `aitools.ps1` (`pwsh -File`) before its library loads, so no bash library code runs on Windows (commander, 2026-11-14, RFI 38dc-3), the git hook runs in Git Bash |
| Package launchers (2026-11-01, review-after) | `packaging/macos/*`, `packaging/linux/*`, `packaging/windows/*.ps1` | Run by the package installer on its one platform (design: `@plans/build-package/design.md`) |
| Cross-platform test suites (2026-11-14, review-after) | `tests/hooks/test-*.sh`, `test-build-deploy-backup.sh`, `tests/build-package/test-cli.sh`, `tests/pywinpty/test-setup-pywinpty.sh` | They test bash code that runs in Git Bash on Windows, so they run in all three CI jobs: the bash hook tests, `build-deploy.sh` (approved cross-language exception) and `build-package.sh`; the pywinpty suite's Windows cases test `build-deploy.sh`'s pin embed. Python hook and registration suites (`tests/hooks/test-*.py`) run natively on all three OSes |
| Perl and Python scripts (2026-11-14, commander) | `scripts/*.pl`, `scripts/*.py`, `shared/hooks/**/*.py`, `tests/os-guards/classify-guards.pl`, `tests/*/test-*.py` | The commander, verbatim: "unless a script is explicitly marked as cross-platform for good reasons, such as build-deploy.sh and all perl/python scripts, sh scripts and tests should only run on linux/mac and ps1 on windows". They run on every platform (Perl ships with Git for Windows; Python 3.10+ hooks in `shared/hooks/dispatch.py` + `shared/hooks/ait_hooks/`, `scripts/register-hooks.py`, and Python suites run natively in all three CI jobs) and carry no OS guard |

`tests/os-guards/test-os-guards.sh` (macOS, Linux) and
`tests/os-guards/test-os-guards.ps1` (Windows) enforce this table, with one
classifier (`tests/os-guards/classify-guards.pl`) over every product script
and every test suite: on macOS and Linux every Windows-guarded `.ps1` must
refuse to run (exit 1, guard message, only logs written), on Windows every
POSIX-guarded `.sh` must refuse, a test suite's POSIX guard must have the
`BASH_VERSINFO[5]` case, and a script or suite with no guard that this table
does not list fails the suite. There is no guard override: a test runs a
script only on the platforms its guard allows. `scripts/check-ci-suites.pl`
(CI step "Every test suite is in CI") checks the other side: a `.ps1` suite
runs in the windows job only, a POSIX-guarded `.sh` suite in the macos and
linux jobs only, an unguarded (cross-platform) `.sh` suite in all three.

### Dead code from platform guards

Do not write platform branches for the rejected platform below an OS guard.
After the guard, branch on capability (`command -v pwsh`) not identity
(`$IS_MACOS`, `$IS_LINUX`, `$AITOOLS_PLATFORM`). Environment branches follow
"Environment branches" above.

### OS guard + dispatch rule

- Never call `.sh` setup scripts without a `uname -s` dispatch
- On Windows, call `.ps1` via:
  `pwsh -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$path")"`
- When adding a command to `@scripts/aitools`, add the equivalent to `@scripts/aitools.ps1`

### Cross-language script calls require explicit approval

Crossing languages is an exception. Before planning any cross-language call:
ask the user, get approval, document the exception.

#### Approved exceptions

| Script | Why | Approved | Invocation |
|--------|-----|----------|------------|
| `build-deploy.sh` | Platform-independent output, result committed | 2026-02-17 | `& $bashExe "$path/build-deploy.sh"` |
| Shared check helpers called from `check-*.ps1`: python `scripts/check-path-refs.py`, `check-skill-levels.py`, `check-hook-parity.py`; perl `scripts/check-menu-parity.pl` and the perl one-liners of the check steps | One implementation per check for both twins (no regex or sort-order drift between bash and PowerShell); perl and python are managed tools on every platform. A check step whose interpreter is missing reports SKIP or FAIL, never PASS | 2026-11-14 (commander, RFI fa81-16) | `& $python <script> ...` / `& perl <script> ...` |
| `scripts/check-markdown.py`, called from `scripts/check-pre-commit.sh` and `scripts/check-pre-commit.ps1` step 22 | Pure Python 3.10+ stdlib Markdown linter, link/anchor verifier, intent-shape checker, and dupe detector; one implementation across both twins and 3-OS CI with zero Node/`npx`/`bunx` dependency | 2026-11-14 (commander, RFI fa81-16) | `"$PYTHON20" "$REPO_ROOT/scripts/check-markdown.py" ...` / `& $python20 $mdScript ...` |
| `scripts/check-rule-metadata.py`, called from `scripts/check-pre-push.sh`, `scripts/check-pre-push.ps1` step 11, and `scripts/build-deploy.sh` preflight | Pure Python 3.10+ stdlib rule delivery metadata validator (`shared/rules/*.md`); one implementation across pre-push twins, MDM build preflight, and CI with no regex or YAML-parsing drift | 2026-11-14 (commander, RFI fa81-16) | `"$PYTHON11" "$REPO_ROOT/scripts/check-rule-metadata.py" ...` / `& $python11 $rmetaScript ...` |
| `scripts/generate-harness-matrix.py`, called from `scripts/check-pre-push.sh`, `scripts/check-pre-push.ps1` step 12 (`--check`), and manually (`--write`) | Pure Python 3.10+ stdlib generator and drift checker for `reference/harness-matrix.md` from `shared/hooks/hooks-manifest.json` and `/tool-ops` metadata; one deterministic implementation across pre-push twins and 3-OS CI with zero bash/PowerShell formatting drift | 2026-11-14 (commander, RFI fa81-16) | `"$PYTHON12" "$REPO_ROOT/scripts/generate-harness-matrix.py" --root "$REPO_ROOT" --check` / `& $python12 $hmatScript --root $script:RepoRoot --check` |
| `scripts/register-hooks.py` (deployed to `~/.aitools/bin/register-hooks.py`), called from `scripts/setup-user-hooks.sh` and `scripts/setup-user-hooks.ps1` | One cross-platform Python 3.10+ stdlib registration engine for manifest v2.0 across Tier-1 harnesses (Claude Code, Antigravity, Cursor) and opt-in Tier-2 harnesses; avoids duplicating multi-harness JSON merge/validation across bash and PowerShell while keeping `aitools-lib` logging, menus, and summary rendering centralized in `setup-user-hooks.sh/.ps1`. Validates an absolute non-shim Python 3.10+ path (rejects `WindowsApps`/`System32`/`Sysnative` shims) | 2026-12-10 (commander, Q-HAK-2) | `"$PYTHON_EXE" "$REGISTER_SCRIPT" ...` / `& $pythonExe @regArgs` |

#### Unrecorded (in the code, approval pending)

| Script | Why | Approved | Invocation |
|--------|-----|----------|------------|
| `check-pre-push.ps1` step 7 → Git Bash | Runs the bash-only `build-deploy.sh` (the approved row above) into a temporary dotprofile copy, then dry-runs the generated `.ps1` resolver consumers: the only check of the real dotprofile build from Windows. Since 2026-11-14 no other `check-*.ps1` runs Git Bash (commander: "id like to avoid calling git bash on thowse ps1 scripts"): pre-commit step 2 and post-push step 6 leave `bash -n` to CI and the `.sh` twins, post-push step 4 runs `aitools.ps1 --version` with pwsh (`tests/check-no-git-bash`) | pending (RFI 38dc-23-1) | `& $d7Bash "$script:RepoRoot/scripts/build-deploy.sh"` |

### PowerShell 7 baseline

PS 7 (`pwsh`) is the project baseline. Deploy scripts error on PS 5.1.
Legacy PS 5.1 workarounds remain — harmless, cleanup deferred.
Patterns: `@reference/cross-platform-detail.md`

### ASCII preference and no UTF-8 BOM for PS1 files

Prefer ASCII in PS1 strings and expressions for consistency. `.ps1` files MUST
NOT have a leading UTF-8 BOM (`\xEF\xBB\xBF`): Antigravity `edit_file` can
inject a BOM into `.ps1` files, breaking line-1 anchors and adding diff noise.
Enforced by `scripts/check-pre-commit.sh/.ps1` Step `4b` (`--fix` / `-Fix`
strips the BOM and re-stages). Details: `@reference/cross-platform-detail.md`.

### Windows platform gotchas

Brief rules — full details and code examples in
`@reference/cross-platform-detail.md`.

- **PowerShell pipeline encoding**: Prefer temp files over piping for non-ASCII
- **.NET clipboard encoding**: Re-encode Windows-1252 → UTF-8 for clipboard HTML
- **.NET working directory**: Resolve to absolute paths before .NET file APIs
- **Refresh-Path**: Additive PATH merge from registry; safe to call repeatedly
- **Git Bash PATH shadowing**: Git's `usr/bin/` can shadow managed tools (perl).
  Use explicit PATH prepend; no fallback to bundled versions
- **Strawberry Perl text mode**: Defaults to `:crlf` layer (double-CR on
  explicit `\r\n` writes). Fix: `export PERLIO=:perlio` or per-invocation prefix
- **Windows hook runners & Python shims**: `scripts/register-hooks.py` rejects
  `WindowsApps`/`System32`/`Sysnative` shims and formats hook commands per
  harness runner (Claude Code Git Bash forward slashes, Antigravity `cmd /c`
  with `call "<py>"` when paths contain spaces, Cursor PowerShell `& "<py>"`)

### Pre-validation convention

Before committing scripts, validate syntax on the current platform:

- PS1 (and verify no UTF-8 BOM via `check-pre-commit` Step `4b`):

  ```powershell
  pwsh -NoProfile -Command '$e = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile("path", [ref]$null, [ref]$e); if ($e) { $e }'
  ```

- Bash: `bash -n path/to/script.sh`
- Python: `python3 -m py_compile path/to/script.py` (`check-pre-commit` Step 18
  and CI on all 3 OSes)
- Note untested platform in commit message: `(tested: Windows)` or
  `(tested: macOS)`

### Hook portability (Python engine + legacy bash subset)

**Canonical Python 3.10+ stdlib hook engine:** Hooks live under
`shared/hooks/ait_hooks/` (policy modules in `shared/hooks/ait_hooks/hooks/`,
ingress/egress/config adapters in `shared/hooks/ait_hooks/adapters/`) behind
the single multiplexed dispatcher `shared/hooks/dispatch.py`, registered across
harnesses by `scripts/register-hooks.py` (invoked by unified
`scripts/setup-user-hooks.sh/.ps1`, `Q-HAK-2`). Python hooks carry no OS guard,
need no `.ps1` twin, use stdlib only, avoid BSD/GNU shell divergences, and
follow per-harness observe-then-enforce rollout (`HAK-11`,
`@.claude/rules/hook-rollout.md`: Claude Code stays at its current modes while
newly onboarded harnesses such as Antigravity and Cursor start `PreToolUse`
checks in `"observe"`).

**Legacy bash hook subset:** Subprocess bash hooks (`shared/hooks/**/*.sh`,
currently `shared/hooks/legacy/workflow-delegation-guard.sh`; exempt via
`HAK-12` `**` glob support in `tests/os-guards/classify-guards.pl`) run in bash
on ALL platforms — macOS, Linux, and Windows Git Bash. They are exempt from the
dual-script rule (no `.ps1` pair needed) but MUST be portable across all bash
environments (audited recursively by `scripts/check-pre-commit.sh/.ps1` Step 17
and `scripts/check-script-compliance.sh` Step 7). Legacy bash hooks cannot
source `aitools-lib.sh` or `check-lib.sh` — they are standalone deployed files.

**Known command divergences in hooks:**

| Command | macOS (BSD) | Linux/Git Bash (GNU) | Correct pattern |
|---------|-------------|---------------------|-----------------|
| `stat` modification time | `stat -f %m file` | `stat -c %Y file` | `uname -s` dispatch |
| `stat` birth time | `stat -f %B file` | `stat -c %W file` (0 if unsupported) | `uname -s` dispatch |
| `stat` formatted date | `stat -f "%SB" -t "%Y-%m-%d"` | `date -d "@$(stat -c %Y)"` | `uname -s` dispatch |
| `find` formatted output | `find -printf` not available | `find -printf '%T@'` | Use `find -print0` + `stat` loop |
| `grep` Perl regex | Not available | `grep -P` | Use `perl -ne` or `grep -E` |
| `date` parsing | `date -j -f fmt` | `date -d string` | `uname -s` dispatch |

**Canonical `stat` dispatch pattern for hooks** (hooks cannot use the library's
`get_mtime()` in `@scripts/check-lib.sh`, so they dispatch on `uname -s`):

```bash
if [ "$(uname -s)" = "Darwin" ]; then
    mod_time=$(stat -f %m "$file" 2>/dev/null || echo "0")
else
    mod_time=$(stat -c %Y "$file" 2>/dev/null || echo "0")
fi
```

**NEVER use the fallback chain pattern** `stat -f %m "$file" || stat -c %Y "$file"`.
On Git Bash, GNU `stat -f` means `--file-system` (not format). It
partially succeeds with wrong multiline output, contaminating the
variable. Under `set -u`, bash arithmetic then crashes with
"File: unbound variable". This bug recurred 4 times before this
rule was written.

**All legacy bash hooks (`shared/hooks/**/*.sh`) must use `set -euo pipefail`**
(code style default). The `-u` flag catches unset variables, which is the
correct behavior — it surfaces bugs as crashes rather than allowing silent
wrong results.

### Rule loading across harnesses

This project rule has no `paths:` frontmatter. Claude Code loads
`.claude/rules/cross-platform.md` automatically at session start in aitools
sessions; Grok Build loads every `.claude/rules/*.md` whole
(`@reference/tool-ops-grok-build.md`); Cursor loads
`@.cursor/rules/cross-platform.mdc` (`alwaysApply: true`). Antigravity
auto-loads user-level `~/.gemini/config/AGENTS.md` and
`~/.gemini/config/rules/*.md` (`trigger: always_on`, deployed by
`scripts/setup-user-antigravity.sh/.ps1` under Option AGY-Direct), but does not
auto-load project `.claude/rules/` or `.cursor/rules/` — read project rules
explicitly via `read_file` (`@reference/tool-ops-antigravity.md`,
`@reference/rules.md` "How the tools load rules").
