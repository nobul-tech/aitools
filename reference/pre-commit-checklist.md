# Pre-Commit Checklist (this repo)

## Intent

### Purpose

Document every verification step enforced by `scripts/check-pre-commit.sh` and
`scripts/check-pre-commit.ps1` before committing in aitools.

### Scope

Steps 1 through 22 of the pre-commit checklist, including retired steps,
`--fix` / `-Fix` behavior, and platform differences between `.sh` and `.ps1`.
NOT pre-push or post-push checklists (`scripts/check-pre-push.sh/.ps1`,
`scripts/check-post-push.sh/.ps1`).

### Audience

Agents and maintainers preparing commits or updating pre-commit checks in
aitools.

> **Script**: On macOS and Linux: `bash scripts/check-pre-commit.sh` (or
> `--fix`). On Windows:
> `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-pre-commit.ps1`
> (or `-Fix`). Always use the platform-native variant. Never run the `.sh`
> version on Windows. `--fix` / `-Fix` repairs line endings (step 4), `.ps1`
> UTF-8 BOM (step 4b), and exec bits (step 6) of the repo's files only; it
> never runs `build-deploy.sh` (incident #136, closed 2026-11-14).

Before every commit, verify:

## 1. Git identity

Confirm local config: `git config user.name` -> Jose, `git config user.email`
-> `jose@nobul.tech`

## 2. Script syntax validation

For every `.sh` or `.ps1` file being committed:

- Bash: `bash -n path/to/script.sh`
- PS1: See `.claude/rules/cross-platform.md` "Pre-validation convention" for
  the full ParseFile command. Note: `$e` must be declared before `[ref]$e` --
  undeclared variables cause `[ref]` to error.
- If the other platform's scripts can't be validated locally, note in commit
  message: `(tested: macOS)` or `(tested: Windows)`

`check-pre-commit.ps1` (Windows) does not run `bash -n`: it calls no Git Bash
(commander, 2026-11-14: "id like to avoid calling git bash on thowse ps1
scripts"), and a `.sh` never runs on Windows. With a `.sh` staged it reports
SKIP (`N .sh staged: bash -n runs in CI (linux, macos) and check-pre-commit.sh,
not on Windows`). The CI linux and macos jobs ("Validate bash script syntax")
run `bash -n` on every tracked shell script on each push and pull request;
`check-pre-commit.sh` runs it on macOS and Linux. Tests:
`tests/check-no-git-bash/test-check-no-git-bash.ps1`.

## 3. Build freshness (retired)

Always SKIP (`retired: check-pre-push step 7 rebuilds into a temp dotprofile
copy`). If `scripts/` or `shared/` changed, the dotprofile `deploy/` may be
stale; pre-push step 7 rebuilds it into a temporary copy of the dotprofile
under a temporary HOME on every push when a dotprofile is configured (it SKIPs
without one and WARNs without node or Git Bash), checks the build's exit code
and dry-runs the result. The shared `aitools/deploy/` is frozen. Until 2026-11-14,
`--fix` / `-Fix` ran `build-deploy.sh` here with the caller's HOME (which
rebuilt the real dotprofile `deploy/`), discarded its output and exit code,
staged the frozen `aitools/deploy/` and reported PASS, and without the flag
the step WARNed "run with --fix" (incident #136). Tests:
`tests/check-pre-commit/test-pre-commit-steps3-10.sh`.

## 4. Line endings

`.sh` files must have LF. The step FAILs when the working-tree copy of a staged
`.sh` file has a CR (`check-pre-commit.ps1`: CRLF); `--fix` / `-Fix` converts
CRLF to LF and stages the file again. To fix a file by hand (`sed -i ''` works
only with BSD sed, on macOS):

- macOS, Linux and Git Bash: `PERLIO=:perlio perl -pi -e 's/\r$//' <file>`
- Windows (PowerShell): `$env:PERLIO = ':perlio'`, then
  `perl -pi -e 's/\r$//' <file>`

Without `PERLIO=:perlio`, Strawberry Perl leaves the CRLF and still exits 0
(`reference/cross-platform-detail.md` "Strawberry Perl text mode").

## 4b. UTF-8 BOM (.ps1)

Staged `.ps1` files must not carry a UTF-8 BOM (`0xEF 0xBB 0xBF`). The step
SKIPs when no `.ps1` is staged and FAILs on any staged `.ps1` with a leading
UTF-8 BOM; `--fix` / `-Fix` strips the 3-byte BOM and re-stages the file. To
strip by hand:

macOS and Linux (bash):

```bash
PERLIO=:perlio perl -i -0777 -pe 's/\A\xEF\xBB\xBF//' <file>
```

Windows (PowerShell):

```powershell
$bytes = [IO.File]::ReadAllBytes($p)
[IO.File]::WriteAllBytes($p, $bytes[3..($bytes.Length - 1)])
```

## 5. Platform note

If `.sh` or `.ps1` files are in the commit, end the commit message with
`(tested: macOS)` or `(tested: Windows)`. Pure docs/markdown commits can omit
this.

## 6. Executable bit on .sh files

`git ls-files -s -- '*.sh' ':!deploy/' | grep -v '^100755'` must return
nothing. Fix: `git update-index --chmod=+x <file>`. Especially important for
files created on Windows (Windows doesn't set Unix executable bit). The frozen
aitools `deploy/` is excluded: the step neither reports nor (with `--fix` /
`-Fix`) stages a mode change under it (PR #154 review; incidents #136, #176).

## 7. Install command consistency

If modifying `scripts/setup-*.sh` or `.ps1`, verify install commands match the
corresponding entry in the tool registry (`/tool-registry` skill). Never
hardcode install commands from memory.

## 8. Config merge safety

If the commit modifies a setup script (`scripts/setup-*`), the script scans the
staged diff for blind-overwrite patterns (`cat >`, `WriteAllText` with
`ConvertTo-Json`) and WARNs when detected. For scripts that write JSON config
files (`config.json`, `settings.json`, `mcp.json`,
`~/.gemini/config/skills.json`, multi-harness hook configs
`~/.gemini/config/hooks.json` and `~/.cursor/hooks.json` managed through
`scripts/register-hooks.py`):

- Verify the script reads the existing file before writing (no blind `cat >` or
  `ConvertTo-Json | WriteAllText` for shared configs)
- Verify non-managed fields survive a re-run (check the merge logic)
- If the script intentionally overwrites (sole owner), verify the script header
  documents this
- Verify `setup-user-antigravity` is presence-guarded on `~/.gemini/config`
  (never creates it), cleans legacy `~/.gemini/config/plugins/aitools/`
  (verified backup outside `plugins/`), writes `~/.gemini/config/AGENTS.md` and
  `~/.gemini/config/rules/*.md`, read-then-merges `~/.gemini/config/skills.json`
  (`exclude` only, preserving user keys and custom excludes), and never modifies
  `~/.gemini/config/config.json` (read-only) or
  `~/.gemini/config/mcp_config.json` (owned by `setup-user-mcp`)
- Verify `setup-user-hooks` / `scripts/register-hooks.py` never creates
  `~/.gemini/config` or touches `config.json` / `mcp_config.json`

`setup-user-cursor` step 6 is presence-guarded on `${GROK_HOME:-~/.grok}`,
read-then-merges managed `[compat.cursor] = false` fleet defaults plus
`profile.json` `grok.config` into `~/.grok/config.toml` via
`toml_config_merge` / `Invoke-TomlConfigMerge`, and does not write
`~/.cursor/cli-config.json`.

## 9. Release notes

If the commit includes new features, bug fixes, or behavioral changes,
`RELEASE_NOTES.md` **must** have a version entry covering the changes.
`aitools gitpull` will refuse to tag without one. Omit for docs-only,
rule-only, or trivial changes that won't be tagged.

## 10. Deploy drift check (retired)

Always SKIP (same text as step 3). It ran `git diff deploy/` on the frozen
`aitools/deploy/`, which nothing regenerates, so it proved nothing about the
dotprofile build (retired with step 3, 2026-11-14). The dotprofile `deploy/` is
checked by pre-push step 7.

## 11. User repo changes

If this session modified files in the user dotfile repo (`userRepoPath` from
`~/.aitools/config.json`), commit those changes too. Use a commit message that
references the aitools change (e.g., "Add grok.config preferences to profile").
Skip if `userRepoPath` is not configured or the repo has no uncommitted
changes.

## 12. Template sync

If `shared/claude-shared.md` was modified, also update the user repo template
(`<userRepoPath>/claude/CLAUDE.md`) with the same changes. The user repo copy
takes priority at runtime -- a stale copy means dev/repo deployments miss the
update.

## 13. Deploy template logic sync (retired)

Always SKIP (`retired: all setup-user-* scripts are pure extract in
build-deploy.sh`). All `setup-user-*` pairs — including `setup-user-agents.*`,
`setup-user-antigravity.*`, and `setup-user-hooks.*` since PR `#227` (`HAK-9`,
which delegates hook registration to `~/.aitools/bin/register-hooks.py` with no
duplicated hook-embedding or `REGS_JSON` logic) — are pure-extracted by
`# --- BEGIN ... ---` / `# --- END ... ---` markers in
`scripts/build-deploy.sh`. Missing or altered extraction markers fail
`build-deploy.sh` loudly during `check-pre-push` step 7. See
`.claude/rules/deploy-paths.md` "Scripts with deploy templates".

## 14. Build prerequisite framework

Every `scripts/setup-*.sh/.ps1` that runs `cargo install` (not `--list`) calls
`check_build_prereqs` / `diagnose_build_failure` (`Check-BuildPrereqs` /
`Diagnose-BuildFailure`). FAIL.

## 15. Deprecated summary terms

No `write_summary ... "unchanged"` outside check scripts (use `verified`). FAIL.

## 16. Capability bypass

Scans `.claude/rules/*.md`, `.cursor/rules/*.mdc`, `shared/rules/*.md`, and
`CLAUDE.md` for direct governed registry JSON paths (`glossary`,
`framework-registry`, `incidents`, `tool-registry`, `tool-ops`) outside
Markdown table rows. FAIL. (Note: `@`-referenced files and `reference/` are not
scanned by step 16 today, though `.claude/rules/governed-data-access.md`
prohibits raw registry JSON paths in all non-skill docs and rules.)

## 17. Hook portability

Recursively scans `shared/hooks/**/*.sh` (including `shared/hooks/legacy/`) on
both macOS/Linux and Windows for `stat -f ... || stat -c` fallback chains,
unguarded `stat -f` or `date -d` (no `uname` within 5 preceding lines),
`find -printf`, or `grep -P`. FAIL.

## 18. Python syntax

Runs `python3 -m py_compile` (macOS/Linux) or `python` / `python3 -m py_compile`
(Windows) on every staged `.py` file across the repo (including `scripts/*.py`
and `shared/hooks/**/*.py` such as `shared/hooks/dispatch.py` and
`shared/hooks/ait_hooks/`). SKIP if no `.py` files are staged or Python is
unavailable; FAIL on syntax errors.

## 19. Harness DB schema

`reference/harness-db-schema.sql` exists (`check-pre-commit.sh` only; step 19
is not in `check-pre-commit.ps1` today). FAIL.

## 20. Path references

Runs `scripts/check-path-refs.py`: scans `.claude/skills/**/*.md`,
`shared/skills/**/*.md`, `.claude/rules/*.md`, `shared/rules/*.md`,
`.cursor/rules/*.mdc`, `reference/*.md`, `shared/hooks/**/*.sh`,
`shared/hooks/**/*.py`, `scripts/*.sh/.ps1/.py`, `CLAUDE.md`,
`shared/claude-shared.md`, and `shared/README.md` to verify every cited repo
path exists (allow list `scripts/check-path-refs-allow.txt`). FAIL.

## 21. Skill levels

`scripts/check-skill-levels.py`: no skill name in two of `shared/skills`,
`.claude/skills`, dotprofile `claude/skills`. FAIL.

## 22. Markdown lint

Runs `scripts/check-markdown.py --staged --check-intent` on staged `.md` files
(Python 3.10+ stdlib; no Node/`npx`/`bunx` dependency). With the default
`--engine auto`, its `MD` rules run in a global `markdownlint-cli2` when one is
on `PATH`, else in the Python engine; `markdownlint-cli2` is the stricter of
the two. SKIP if no `.md` files are staged; WARN if only warnings are
reported; FAIL on lint or intent errors or if Python is unavailable.

CI runs the same script in the `linux` job on the Markdown files a pull
request changes (`check-markdown.py --base origin/<base> --check-intent`, the
default `--engine auto`). No CI job installs `markdownlint-cli2`, so CI runs
the Python engine; issue #292 tracks running `markdownlint-cli2` in CI. Run
both engines locally before you push (`--engine python` and `--engine cli2`).
