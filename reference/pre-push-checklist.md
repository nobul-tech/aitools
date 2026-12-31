# Pre-Push Checklist (this repo)

## Intent

### Purpose

Define the twelve pre-push steps an aitools push goes through before it
leaves the machine, so an agent or maintainer knows what each step of
`scripts/check-pre-push.sh` / `scripts/check-pre-push.ps1` verifies or asks
them to confirm, and what to do when it fails.

### Scope

Pre-push steps 1 to 12: what each step checks, when it passes, warns, fails
or is skipped, and the repair. The pre-commit and post-push checklists are in
`reference/pre-commit-checklist.md` and `reference/post-push-checklist.md`.

### Audience

Agents and maintainers about to push aitools commits, and anyone changing
`scripts/check-pre-push.sh` or `scripts/check-pre-push.ps1`, who must keep
this file and both scripts in step.

v1.1 (2026-12-31, mission `Me238-003-batch-b-docs`): documents steps 11 (rule
delivery metadata) and 12 (harness matrix freshness), adds `setup-user-codex`
to the step 7 dry runs, drops the retired relay file from step 9, adds the
Intent block and wraps prose at 80 columns. The earlier text (steps 1 to 10)
carried no version line.

> **Script**: On macOS and Linux: `bash scripts/check-pre-push.sh`.
> On Windows: `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-pre-push.ps1`.
> Always use the platform-native variant. Never run the `.sh` version on Windows.

Before pushing to remote, verify:

## 1. Pre-commit checklist passed

All items in the pre-commit checklist were satisfied for every commit being
pushed.

## 2. No scratch or sensitive files

Confirm nothing was accidentally committed:

- No scratch files (`chat.txt`, temp notes, `*.tmp`)
- No secrets (`.env`, credentials, tokens, API keys)
- `git log --oneline --name-only origin/main..HEAD` to review all files in the
  push

## 3. Credential / secret scan

Scan the push diff before it leaves the machine:

- `git diff origin/main..HEAD` -- grep for passwords, tokens, API keys, `.env`
  contents, hardcoded absolute paths containing usernames
- Catches secrets while they can still be unstaged (post-push is too late)

## 4. No WIP commits

`git log --oneline origin/main..HEAD` must not contain `WIP`, `fixup!`,
`squash!`, or `TODO` prefixes. Squash or reword before pushing.

## 5. Release notes current

If pre-commit step 9 (release notes gate) applied to any commit in this push,
confirm `RELEASE_NOTES.md` was updated. This is a verification, not a redo.

## 6. Roadmap reflects reality

If the push completes or starts a roadmap item, `ROADMAP.md` should be updated
(move to Completed or add to In Progress).

## 7. deploy/ matches source

Runs on every push (commander decision 2026-10-26; it used to run only when a
deploy-relevant source changed). It rebuilds from this branch via
`scripts/build-deploy.sh` into a temporary copy of the dotprofile's committed
tree, under a temporary isolated HOME, and, when the dotprofile tracks
`deploy/`, compares that copy's `deploy/` with the committed one. The real
dotprofile is never touched. A stale committed dotprofile `deploy/` is a FAIL:
run `bash scripts/build-deploy.sh` and commit `deploy/` in the dotprofile repo.
A dotprofile that gitignores `deploy/` (the commander's, since 2026-11-13) has
no committed copy: the comparison is skipped (PASS detail
`fresh build OK (dotprofile deploy/ untracked, not compared)`) and the build
and dry runs are the check. Skipped when `userRepoPath` is not configured; WARN
when node (bash) or Git Bash (PowerShell) is missing.

After the build, the step dry-runs the generated `setup-user-claude`,
`setup-user-settings`, `setup-user-cursor`, `setup-user-codex`, and
`setup-user-hooks` (`--dry-run` on macOS/Linux; `-DryRun` on Windows) under the
isolated HOME / USERPROFILE:

- Exit 0 or 1 counts as a clean run (2+ is a crash or syntax/parse error and
  FAILs).
- Fails if `"resolver missing"` appears in output or the run summary.
- Verifies `setup-user-claude` reports `Profile source: live` when the temp
  dotprofile contains `profile.json`, and exercises pure-extract
  `setup-user-hooks` (which cleanly fails fast with exit 1 under an isolated
  HOME lacking `~/.aitools/hooks/` per `Q-HAK-4`, never crashing).
- Seeds an empty `.codex` directory in the isolated HOME so `setup-user-codex`
  passes its presence guard, and FAILs unless its output shows
  `Step 2: Codex config.toml`.
- Also dry-runs the generated `setup-user-claude` as an endpoint (empty
  `config.json`, no dotprofile) and FAILs unless it reports
  `Profile source: embedded build-time snapshot`.
- (`setup-user-antigravity` is built as pure-extract by `build-deploy.sh` —
  including `.ps1` parse validation where `pwsh` is installed — and is not in
  step 7's dry-run loop today.)

On Windows this is the one step of the `check-*.ps1` scripts that runs Git
Bash: `build-deploy.sh` is bash-only (the approved `build-deploy.sh` exception
in `.claude/rules/cross-platform.md` "Cross-language script calls"), and no
other check builds the real dotprofile from Windows (CI has no dotprofile).
Whether to keep it is open (RFI 38dc-23-1); the other Git Bash calls were
removed on 2026-11-14 (`tests/check-no-git-bash`).

## 8. Commit count check

If pushing >5 commits, pause to review the full list
(`git log --oneline origin/main..HEAD`) before proceeding. Large pushes are
more likely to include unintended changes.

## 9. Branch hygiene

- Direct pushes to `main` only for the channel exception (`CLAUDE.md` "Channel
  exception": `.aitools/channel/handoffs/*`, `plans/*`, `CLAUDE.md`), after
  `git pull --ff-only`. Everything else: a branch (`fix/`, `feature/`, `docs/`)
  and a PR.
- Never force-push `main`. (The script reports the branch; it does not enforce
  this yet.)

## 10. User repo push

If the user dotfile repo (`userRepoPath` from `~/.aitools/config.json`)
has unpushed commits, push them. Pull first if needed (rebase). Skip if
`userRepoPath` is not configured or the repo is clean.

## 11. Rule delivery metadata

Runs on every push. It runs `scripts/check-rule-metadata.py --root <repo>`
over `shared/rules/*.md`, the source of the rules `deploy-harness` and the
fan-out scripts deliver to every harness. The helper finds a rule that
declares Always-On and Conditional delivery metadata at once, has malformed or
empty conditional metadata or a duplicate delivery key, or carries a
Cursor-only (`alwaysApply`, `globs`) or Antigravity-only (`trigger`)
frontmatter key. Those keys belong to the per-harness copies the fan-out
writes, never to the source rule.

- PASS: `shared/rules delivery metadata clean` (helper exit 0).
- FAIL: `conflicting or invalid rule delivery metadata in shared/rules/`
  (helper exit 1). The helper's findings are printed above the step line; fix
  the frontmatter of each rule it names.
- FAIL: `check-rule-metadata.py error (exit <n>)` (helper exit 2 or higher: a
  usage or environment error, such as an unreadable file).
- FAIL: Python not found. The step never passes and never skips without
  running the helper. On macOS and Linux it uses `python3`, else `python`; on
  Windows the first `python`, else `python3`, on PATH that is not a
  `WindowsApps`, `System32` or `Sysnative` shim.

The `scripts/build-deploy.sh` preflight and CI (`.github/workflows/check.yml`)
run the same helper.

## 12. Harness matrix freshness

Runs on every push. It runs
`scripts/generate-harness-matrix.py --root <repo> --check`, which builds the
harness matrix from `shared/hooks/hooks-manifest.json`, the `/tool-ops`
metadata and the harness adapter event maps, and compares it with the
committed `reference/harness-matrix.md`.

- PASS: `reference/harness-matrix.md matches generator output` (the helper
  exits 0).
- FAIL: `reference/harness-matrix.md is out of date` (helper exit 1: the file
  is missing or differs from the generator output). The helper's drift report
  is printed above the step line. Regenerate the file and commit it:

  macOS / Linux (bash):

  ```bash
  python3 scripts/generate-harness-matrix.py --write
  ```

  Windows (PowerShell):

  ```powershell
  python scripts/generate-harness-matrix.py --write
  ```

- FAIL: `generate-harness-matrix.py error (exit <n>)` (helper exit 2 or
  higher: a usage error, or a missing or corrupt input).
- FAIL: Python not found (the same lookup as step 11).

Never edit `reference/harness-matrix.md` by hand: change the hooks manifest,
the `/tool-ops` entry or the adapter, then run the generator. CI
(`.github/workflows/check.yml`) runs the same `--check`.
