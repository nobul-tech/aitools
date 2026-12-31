# Post-Push Checklist (this repo)

> **Script**: On macOS and Linux: `bash scripts/check-post-push.sh`.
> On Windows: `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-post-push.ps1`.
> Always use the platform-native variant. Never run the `.sh` version on Windows.

## Flag disposition

When the audit produces flags:

1. **Fix now** -- quick fixes (release notes update, delete scratch files): address in a follow-up commit
2. **Defer** -- requires planning or user action (e.g., `aitools user init`): add to ROADMAP.md or note in session
3. **Won't-fix** -- known exception: document why inline and move on

The script runs every step on every run (`EXTENSIVE=true` is hard-coded; the
`--extensive` / `-Extensive` flag has no effect); the tiers below are a reading
order, not modes.

## Always (after every push)

### 1. Verify push landed

`git log --oneline origin/main -1` -- confirm the expected commit is on remote.

### 2. Smoke-test deploy scripts (retired)

Always SKIP (`retired: check-pre-push step 7 rebuilds into a temp dotprofile
copy`). The step ran `bash -n` on the aitools `deploy/*.sh`, which is frozen:
`build-deploy.sh` has written the generated scripts to `<userRepoPath>/deploy/`
(the dotprofile build output) since 2c0fd32 (2026-06-14), so the step proved
nothing about them. Before PR #154 it, and steps 6 and 14, still read the
frozen tree (incident #176); no step reads it now
(`tests/check-post-push/test-post-push-deploy-steps.sh`).

What checks the generated scripts instead: check-pre-push step 7, on every
push when a dotprofile is configured (it SKIPs without one and WARNs without
node or Git Bash), rebuilds them into a temporary copy of the dotprofile under a temporary
HOME. The build fails on a generated `.ps1` that does not parse (where pwsh is
installed), and the step dry-runs the generated `setup-user-claude`, `-settings`,
`-cursor`, and `-hooks` scripts (`--dry-run` / `-DryRun`). It does not run `bash -n` on
every generated `.sh` or audit their line endings: that is not covered, as it
was not covered by the frozen-tree check either.

### 2b. Functional smoke test (when requested or after significant changes)

Run modified setup scripts to verify they work end-to-end. Use the
redirect-and-check pattern from `.claude/rules/smoke-test-pattern.md` —
never parse setup script output inline from the shell tool (Bash / `run_command`).

### 3. MCP config integrity

Read-only check -- no setup scripts, no side effects:
- Verify `chrome-devtools` appears in both `~/.claude.json` and `~/.cursor/mcp.json`
- Verify `--isolated` appears in the chrome-devtools entry in both files
- `grep -l 'chrome-devtools' ~/.claude.json ~/.cursor/mcp.json` + `grep 'isolated' ~/.claude.json ~/.cursor/mcp.json`

If missing, flag for Extensive tier (#15) or manual fix -- do not run setup scripts here.
(Antigravity's `~/.gemini/config/mcp_config.json` is not audited by step 3 today;
`setup-user-antigravity` and `setup-user-hooks` never modify it.)

### 4. CLI entry point + version consistency

`bash scripts/aitools --version` -- confirms the self-update stamp and that
the entry point parses. On Windows `check-post-push.ps1` runs the Windows
entry point instead, natively: `pwsh -NoProfile -NonInteractive -File
scripts/aitools.ps1 --version`, and passes on exit 0 with an `aitools
<version>` line (no Git Bash; commander, 2026-11-14). In Git Bash the bash
entry only hands off to `aitools.ps1`; that hand-off is tested by
`tests/aitools-entry/test-win-forwarder.ps1` in CI.

Also verify version matches the latest tag:
`git describe --tags --match "v*" --abbrev=0`. A `+N` suffix indicates
unreleased commits -- the version tag step (below) will resolve this after
all checks pass. A clean version (no `+`) should match the tag exactly.

### 5. Session archive readiness

If `~/.claude/settings.json` contains a `SessionEnd` hook invoking
`shared/hooks/dispatch.py` (`--event SessionEnd`, which runs
`shared/hooks/ait_hooks/hooks/session_archive.py`) or a legacy `session-archive`
entry, verify `userRepoPath` is set in `~/.aitools/config.json` (found via
`config.json`, not fallback), `<userRepoPath>/sessions/` exists with `.jsonl`
archives, and the newest archive is within 7 days. If the hook is present but
`userRepoPath` is missing or not in `config.json`, flag as inactive and suggest
running `aitools user init`. (Antigravity lacks a native `SessionEnd` event and
relies on `SessionStart` catch-up / `Stop` checkpoints, so step 5 checks Claude
Code's `settings.json` only.)

---

## Extensive (audits + tests for significant releases)

Run all Always items first, then:

### 6. Full script syntax validation

`bash -n` on every `.sh` in `scripts/` and recursively in `shared/hooks/**/*.sh`
(including `shared/hooks/legacy/`), and `[Parser]::ParseFile` on every `.ps1` in
`scripts/` (on macOS and Linux through pwsh, a managed tool: FAIL when it is missing;
see `.claude/rules/cross-platform.md` Pre-validation convention for the command).
The source scripts only: the frozen aitools `deploy/` is not read (step 2). Python
`.py` syntax validation runs in pre-commit step 18 and CI rather than here.
On Windows `check-post-push.ps1` reports the `.sh` half as SKIP (`bash -n
runs in CI (linux, macos) and check-post-push.sh, not on Windows`): it calls
no Git Bash (commander, 2026-11-14). The CI linux and macos jobs run `bash -n`
on every tracked shell script on each push and pull request.

### 7. deploy/ drift audit (retired)

Always SKIP (`retired: check-pre-push step 7 rebuilds into a temp dotprofile
copy`). The shared `aitools/deploy/` is frozen. Drift of the dotprofile
`deploy/` is checked by pre-push step 7 (a rebuild into a temporary copy of the
dotprofile under a temporary HOME), which runs on every push when a dotprofile
is configured (it SKIPs without one and WARNs without node or Git Bash). Do not
run
`build-deploy.sh` here: with the real HOME it replaces the real dotprofile
`deploy/`. Until v0.77.2 both scripts ran `build-deploy.sh` with the caller's
HOME and then `git diff deploy/` on the frozen aitools tree, so the step always
passed and rebuilt the real dotprofile as a side effect; the step no longer
runs it (`tests/check-post-push/test-post-push-step7.sh`).

### 9. Source-of-truth consistency

The script counts registry tools that have `lifecycle.platformStatus` (WARN when
it cannot read any). The deeper checks (install command vs setup script, every
lifecycle field, per-platform status values) are manual: run them through the
`/tool-registry` skill.

### 10. Key files inventory

The script checks that 8 key source-of-truth files exist (the tool registry data
file managed via `/tool-registry`, `reference/tool-evaluation-criteria.md`,
`reference/tool-evaluation-playbook.md`, `CLAUDE.md`, `shared/claude-shared.md`,
`ROADMAP.md`, `reference/tool-ops-claude-code.md`, `reference/user-repo.md`). The
list is hardcoded in both scripts. Sibling tool-ops references
(`reference/tool-ops-antigravity.md`, `reference/tool-ops-grok-build.md`) are
verified for link integrity by pre-commit step 20 (`scripts/check-path-refs.py`).

### 11. Cross-platform pairing

Every `scripts/setup-*.sh` has a matching `.ps1` (and vice versa), including
`scripts/setup-user-antigravity.sh/.ps1` and `scripts/setup-user-hooks.sh/.ps1`.
Cross-platform Python helpers such as `scripts/register-hooks.py` are exempt from
`.sh`/`.ps1` pairing (see `.claude/rules/cross-platform.md`). Flag unpaired scripts.

### 12. CLAUDE.md limits

`wc -l CLAUDE.md` must be under 200 lines. If over, content must be moved to
`@reference/` imports.

### 13. Reference link audit

Every `@reference/` import in `CLAUDE.md` points to a file that exists
(existence only; CLAUDE.md has no `@reference/` imports today).

### 14. Line ending audit

Every `.sh` in `scripts/` and recursively in `shared/hooks/**/*.sh` (including
`shared/hooks/legacy/`) has LF line endings (not CRLF); the frozen aitools `deploy/`
is not read (step 2). By hand: `find scripts shared/hooks -name '*.sh' -exec file {} +`
-- none should report CRLF.

### 15. MCP config deploy

Full setup script run (heavier than Always #3; the check script always SKIPs this
step as side-effecting -- run manually if needed):
- Run `bash scripts/setup-user-mcp.sh` and `bash scripts/setup-cursor-ide-mcp.sh`
  (on Windows: their `.ps1` twins via `pwsh -NoProfile -File`)
- Verify `chrome-devtools` has `--isolated` in both `~/.claude.json` and
  `~/.cursor/mcp.json`
- Note: `setup-user-antigravity` and `setup-user-hooks` never modify Antigravity's
  `~/.gemini/config/mcp_config.json`

### 16. Roadmap freshness

Flag any "In Progress" item in `ROADMAP.md` whose plan file hasn't been
modified in 14+ days. Flag any completed work that's missing from
`RELEASE_NOTES.md`.

### 17. Hook verification

Verify `~/.claude/settings.json` contains a `SessionEnd` hook entry (`shared/hooks/dispatch.py`
with `--event SessionEnd`, or a legacy `session-archive` match). If `userRepoPath`
is set in config, verify the user repo directory exists.

### 18. Untracked file hygiene

`git status` should show no untracked files that belong in the repo. Flag
any untracked `.md`, `.sh`, `.ps1`, or `.mdc` files that look like they
should have been committed.

### 19. Config merge audit

For each setup script that writes JSON config files, verify it uses
read-then-merge (not blind overwrite). Flag any `cat >` or bare
`WriteAllText` targeting a config file that has non-managed fields.

### 20. Claude Code maintenance review

Check `claude --version` against the "Current version" in
`reference/tool-ops-claude-code.md`. If they differ:
- Update "Current version" in `reference/tool-ops-claude-code.md`
- Walk CRITICAL items: check upstream GitHub issues (are they still open?)
- Walk HIGH items if the version bump is major (e.g., 2.1 -> 2.2 or 3.0)
- Update "Last verified" for any re-checked items

(Step 20 checks Claude Code only; Antigravity and Grok Build operational docs live
in `reference/tool-ops-antigravity.md` and `reference/tool-ops-grok-build.md`, and
their CLI/app versions are checked by step 21's `TOOL_CMDS` table.)

### 21. Tool version freshness

For each versioned tool in the tool registry (`/tool-registry` skill):
- Run `<tool> --version` and compare against the current platform's
  `versions.<platform>.lastVerifiedVersion`. Flag any tool where installed version differs.
- If different: update that platform's `lastVerifiedVersion` and `lastVerified` via the
  `/tool-registry` skill, and review upstream changelog for breaking changes.

For `@latest` / remote tools (MCP servers):
- Check `mcpServers.<name>.versions.lastReviewed` in the registry. Flag if older than 30 days.
- Review upstream for changes to flags, config options, or behavior affecting `assumptions`.

### 22. Logging hygiene audit

**22a -- Winget output filtering:**
- Scan all `scripts/setup-*.ps1` for the bad pattern: `$wingetOutput.Trim().Split(...)` piped
  to `ForEach-Object { Log $_.TrimEnd() }` on a single line without a filter guard.
- PASS: No files match the unfiltered pattern.
- FAIL: One or more files still log winget progress characters (`-`, `\`, `|`, `/`) verbatim.

**22b -- Cloud MCP in setup-user-mcp:**
- Verify that `scripts/setup-user-mcp.sh` calls `show_cloud_mcp_status` in its exit section (between `BEGIN exit` and `END exit`).
- Verify that `scripts/setup-user-mcp.ps1` calls `Show-CloudMcpStatus` in its exit section (between `BEGIN exit` and `END exit`).
- PASS: Both source scripts include the call in the exit section.
- FAIL: Missing from one or both source scripts.

### 17b. Hook schema validation

Reads `~/.aitools/hooks/.deployed-harnesses.json` (written by `scripts/register-hooks.py`)
when present, falling back to `claude-code` (`~/.claude/settings.json`) when absent;
SKIPs when neither file exists. Validates every listed harness's native hook config
for valid JSON and harness-specific schema:

- **`claude-code`** (`~/.claude/settings.json`): `hooks` object with per-event rule
  arrays; `type=command` requires `command`, `type=prompt` requires `prompt` and
  forbids `command`.
- **`antigravity`** (`~/.gemini/config/hooks.json`, resolved via `antigravity_config_dir` /
  `Get-AntigravityConfigDir`): top-level group objects, per-event handler arrays (with
  `enabled` allowed), every `type=command` handler requires `command`.
- **`cursor`** (`~/.cursor/hooks.json`): requires `version` and `hooks` object;
  every
  per-event handler requires `command`.
- **Tier-2 harnesses** (when listed in `.deployed-harnesses.json` and the file exists):
  valid JSON object check on `~/.grok/hooks/aitools.json` (`grok-tui`),
  `~/.codex/hooks.json` (`codex`), and `~/.gemini/settings.json` (`gemini-cli`).

On macOS and Linux (`check-post-push.sh`), multi-harness validation runs in Python
(`python3` / `python`), falling back to `node` for `claude-code` (`~/.claude/settings.json`)
only when Python is unavailable (SKIP when both are unavailable). On Windows
(`check-post-push.ps1`), all harnesses are validated natively with PowerShell
`ConvertFrom-Json` (no Git Bash or node dependency).

### 23. Script standards compliance

Runs `scripts/check-script-compliance.sh` (`.ps1` on Windows); FAIL when any
of its checks fails, SKIP when the script is missing.

CI also runs it before merge, on every PR and push to main
(`.github/workflows/check.yml`): the `.sh` twin in the linux job, the `.ps1`
twin in the windows job ("Script standards compliance"). A FAIL check fails the
job; WARN checks (raw echo / Write-Host, the grep-without-`|| true` part of
grep pipefail safety) do not. Until then nothing ran it before merge, so a
FAIL line (an unchecked `-ErrorAction SilentlyContinue` in
`setup-pywinpty.ps1`) reached main.

Step 7 (grep pipefail safety) FAILs on a pipeline that ends in a reader that
exits early (`grep -q` / `-l` / `-m`, `head`, perl `exit` or `last`) in a
pipefail script or test suite under `scripts/`, `shared/hooks/**/*.sh` (recursively)
or `tests/` (see `reference/script-standards-detail.md`
"Pipelines into grep -q under pipefail").

### 24. Summary panel DETAIL support

Verifies the `DETAIL` summary category exists in the lib and the scripts.

### 25. CLI tools table sync

Compares the registry's invocation commands with the Managed CLI Tools table in
`shared/claude-shared.md`; WARN lists the commands missing from the table.

### 26. Deploy scripts list sync

Looks for a `build-deploy.sh ... generates` line in `CLAUDE.md`. CLAUDE.md has
none today, so the step always SKIPs ("could not find deploy reference in
CLAUDE.md") until the list returns or the step is retired.

### 27. Build prerequisites installed

When cargo is installed, verifies the build prerequisites are present; WARN
names the missing ones.

### 28. Deploy state integrity (retired)

Always SKIP: managed files keep no deploy state.

### 29. Deployment menu parity audit

Runs `scripts/check-menu-parity.pl` (perl; SKIP when perl is missing) on
`scripts/aitools-lib.sh` and `scripts/aitools-lib.ps1`, two comparisons:

- **Menu lines**: the `[letter]` printed by each `printf` (bash) and
  `[Console]::Write` / `WriteLine` (PowerShell) menu line, as one sorted set
  per file.
- **Prompts** (since v0.77.2): the prompt passed to each `read_menu_choice`
  (its PROMPT argument) and `Read-MenuChoice` (`-Prompt`) call, such as the
  AI-merge preview's `[y]es / [r]efine / [n]o`. Its `[x]` letters and
  `[a/b/c]` lists make one set per call; the two files' lists of sets must
  match. A prompt in a variable takes the literal assigned to it earlier in
  the file; a prompt built at run time counts as `?`.

Order is not compared. FAIL prints what differs (e.g. `prompts only in bash:
[q,r,y]`). The script header lists the blind spots; tests:
`tests/check-post-push/test-menu-parity.sh`.

### 30. Return value coverage audit

For the inline-handling caller (`setup-user-claude.sh`), verify every
`MANAGED_FILE_RESULT` value appears. Skills, hooks, rules and harness files
delegate to `deploy_tracker_record`, covered by step 31.

### 31. Deployment state machine sync

Verify the return value sets match between PS1 and bash:
- `Deploy-ManagedFile` return values == `deploy_managed_file` MANAGED_FILE_RESULT values
- `Record-DeployOutcome` cases == `deploy_tracker_record` cases

### 32. Hook-registration parity audit

`shared/hooks/hooks-manifest.json` (schemaVersion `2.0`) is the single source of
truth for cross-harness hook registration (`hooks[]`), harness definitions
(`harnesses`), capability mappings (`capabilities`), and legacy cleanup
(`retired[]`, `migrated_legacy[]`). The step runs `scripts/check-hook-parity.py`
(`python3` / `python`) across the manifest, `scripts/register-hooks.py`,
`scripts/setup-user-hooks.sh`, `scripts/setup-user-hooks.ps1`, and
`scripts/build-deploy.sh` and verifies:

- **Manifest v2.0 integrity**: `meta.schemaVersion == "2.0"`, non-empty `hooks[]`,
  `harnesses`, and `capabilities`, plus `retired[]` and `migrated_legacy[]` lists;
  `shared/hooks/dispatch.py` exists, every Python hook `module` resolves to a `.py`
  file under `shared/hooks/`, and every `runner == "subprocess"` hook `script` (e.g.,
  `shared/hooks/legacy/workflow-delegation-guard.sh`) exists under `shared/hooks/`.
- **`scripts/register-hooks.py`**: reads `hooks-manifest.json` and contains zero
  hardcoded hook IDs or legacy/subprocess filenames outside comments and docstrings.
- **`scripts/setup-user-hooks.sh` and `scripts/setup-user-hooks.ps1`**: both
  reference `hooks-manifest.json`, invoke `register-hooks.py`, contain no resurfaced
  `mergeHookEntry` / `MergeHookEntry` calls, and contain zero hardcoded hook IDs or
  legacy/subprocess filenames outside comments.
- **`scripts/build-deploy.sh`**: reads `hooks-manifest.json` outside comments and
  contains zero literal hook IDs or legacy/subprocess filenames outside comments
  (both `deploy/setup-user-hooks.sh` and `.ps1` are pure-extract).

PASS: prints `manifest v2 + register-hooks + bash + ps1 + build-deploy verified (<N> hook entries)`.
FAIL: prints each failing invariant (e.g., `build-deploy: hardcoded hook id/filename(s) [...]`).
SKIP: a required file is missing or Python is unavailable. The same audit runs in CI
(Linux job, "Hook-registration parity audit").

---

## Version tag (after all checks pass)

Runs after the applicable tier (Always or Extensive) completes with no
unresolved flags.

**Note**: `aitools gitpull` enforces this gate automatically -- it will skip
tagging if RELEASE_NOTES.md has no matching entry. The manual tag flow below
provides the same check for commits tagged outside of gitpull.

**Skip if:** `git describe --tags --match "v*" --exact-match HEAD` succeeds
(HEAD is already tagged) or no `RELEASE_NOTES.md` entry was added in this push.

**Steps:**

1. Confirm the latest `RELEASE_NOTES.md` version entry (e.g., `v0.15.1`)
2. Ask the user: **minor bump**, **patch bump**, or **skip**
   - Default suggestion based on release notes: features/tools = minor,
     bug fixes only = patch
3. Verify the chosen tag matches the RELEASE_NOTES.md version. Mismatch = stop
   and resolve before tagging.
4. Create and push the tag:
   ```
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```
5. Verify: `aitools --version` should report a clean version (no `+N` suffix)
