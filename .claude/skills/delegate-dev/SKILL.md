---
name: delegate-dev
description: "Use when delegating, running as a delegate, or shipping changes
  inside the aitools repository — when preparing aitools required-context
  lists, running repo check scripts, committing direct-to-main documents, or
  avoiding isolated-HOME and platform pitfalls."
---

# Delegate (aitools repo)

## Intent

### Purpose

Equip agents working inside the `aitools` repository with repo-specific
delegation rules, required-context sets, isolated-`HOME` prohibitions, check
commands, temporary-index direct-to-main commits, and platform pitfalls.

### Scope

Project-scoped delegation guidance meaningful only inside `~/repos/aitools`
(`%USERPROFILE%\repos\aitools` on Windows). Core harness-neutral delegation
doctrine lives in `/delegate`; historical `/delegate` changelog entries and
decisions ledgers live in `reference/delegation-reference.md`.

### Audience

Every agent delegating, running as a delegate, or reviewing delegated work
inside an `aitools` repository session.

## When to use

Invoke `/delegate-dev` alongside `/delegate` whenever ANY of these apply
inside `aitools`:

- Preparing a mission brief or `required-context` list for an `aitools` task
- Running repo pre-commit, pre-push, or post-push checks or tests from a
  worktree
- Deciding whether a change ships via worktree + PR or direct to `main`
- Committing a direct-to-main document from a shared `aitools` checkout
- Testing installer, deploy, or hook scripts that risk touching real `HOME`

Outside `aitools`, do not use this skill; use user-scope `/delegate` and the
target repository's own contract.

## Where this runs

This is a **project skill** (`.claude/skills/delegate-dev/SKILL.md`), loaded
only inside `aitools` sessions and NOT deployed to user scope (`RFI e7bd-19`;
`.claude/rules/documentation-standards.md` "Skill placement"). All relative
paths below resolve from the `aitools` repository root (`~/repos/aitools/` on
macOS/Linux, `%USERPROFILE%\repos\aitools\` on Windows). In Antigravity
sessions on `aitools`, read `.claude/skills/delegate-dev/SKILL.md` directly
via `read_file`.

## Required context in `aitools`

Combine `/delegate` always-required items with these `aitools`-specific files
(remember `.claude/rules/` and `.claude/skills/` are project-scoped and never
deployed to user scope):

- **Repo rules (single owner):** pull from `.claude/rules/` only, filtered by
  YAML `paths:` frontmatter and Check-Context-Before-Read (`modified_rules:`
  overrides inherited copies). Do **not** pull `.cursor/rules/` alongside
  `.claude/rules/` — single-owner delivery prevents duplicate rule loads.
- **Orientation files:** `CLAUDE.md` and `.aitools/channel/CLAUDE.md` (when
  present).
- **Reference files:** for commanders, the `reference/*.md` set governing the
  orchestration scope; for delegates, the task subset, always including
  `reference/script-standards-detail.md`,
  `reference/cross-platform-detail.md`, `reference/logging.md`,
  `reference/managed-file-deployment.md`, `reference/plan-execution-detail.md`,
  `reference/rules.md`, and `reference/skills.md` whenever relevant to the
  task.
- **Decision records:** `plans/tool-support-and-machine-profile.md` (gate
  decisions and overrides), the latest handoff in `.aitools/channel/handoffs/`,
  and active plans under `plans/` (quoting commander answers where needed).

## Repo-specific rules and constraints

- **Review after (D-DEL5):** `aitools` has no protected-file list (removed
  2026-11-13). Write rules, skills, registries, `CLAUDE.md`, and intent
  statements as versions in place, commit, and list `old -> new` under
  `"Review after"` in the commit or PR body.
- **Direct to `main` (`CLAUDE.md` "Channel exception"):** only `plans/`,
  handoffs (`.aitools/channel/handoffs/`), and `CLAUDE.md` commit directly to
  `main`. Everything else uses an isolated worktree and a PR.
- **Isolated-`HOME` prohibition:** never run `aitools`, `aitools install`,
  `setup-user-*`, `deploy-harness`, or `scripts/build-deploy.sh` against the
  real `HOME`. Always isolate `HOME` under the worktree scratch:
  `scripts/build-deploy.sh` backs up the dotprofile's `deploy/` tree to
  `deploy.bak.<UTC>/` and swaps in a rebuilt tree on success, mutating the
  commander's dotprofile. Only a prompt explicitly quoting a commander order
  may target real `HOME`.
- **Governed registries:** access every governed JSON registry exclusively
  through its governing skill (`/tool-registry`, `/tool-ops`, `/frameworks`,
  `/glossary`, `/incident`) per `.claude/rules/governed-data-access.md`. When
  filing an incident via `/incident`, inspect the full existing list before
  selecting an ID. Never read or cite raw registry JSON paths in prose.
- **Scratch and mission outputs:** use `<worktree>/.scratch/session-<id>/`
  with the full `<id>` or mission name verbatim (no 10-character cap;
  `scripts/ait-harvest.py` resolves full session IDs verbatim and ignores
  `.current-session` when a session ID is known). Never write worktree temp
  files into the main checkout's `.scratch/`. Tracked mission outputs belong
  in `.aitools/channel/handoffs/<date>_<session>-missions/<NAME>/`.
- **Shipping and code standards:**
  - Add a version entry to `RELEASE_NOTES.md` unless explicitly deferred.
  - Never stack PR bases — always target `main` (PRs `#74` and `#75` had to be
    retargeted after stacking).
  - Never edit `scripts/` or `shared/hooks/` in parallel across concurrent
    delegates; use sequential sub-delegates with disjoint scope.
  - Enforce `.sh`/`.ps1` parity, bash 3.2 compatibility, `bash -n` and
    PowerShell parser validation, and Perl for non-trivial string edits.
- **Known platform pitfalls:**
  - `.ps1` files check out with CRLF, which breaks naive `$`-anchored line
    regexes in tests.
  - PowerShell variable and parameter names are case-insensitive
    (`$skipConfig` collides with `[switch]$SkipConfig`).
  - Relative paths can escape an isolated `HOME`; pass absolute paths,
    including inside `config.json` test fixtures.
  - Bare exit code `2` signals a user abort (D-TS13); validate syntax with
    `bash -n` before treating exit `2` as an abort.

## Repo checks

Run checks from the worktree by explicit interpreter. Never run `.sh` check
scripts on Windows (their POSIX OS guard refuses Windows). On Windows, run
`.ps1` suites natively and `.sh` suites only for scripts explicitly marked
cross-platform (`reference/cross-platform-detail.md` "Running tests on
Windows"). There are no known pre-existing check failures on `main`.

macOS / Linux (bash):

```bash
bash scripts/check-pre-commit.sh
bash scripts/check-pre-push.sh
bash scripts/check-post-push.sh
```

Windows (PowerShell):

```powershell
pwsh -NoProfile -File scripts/check-pre-commit.ps1
pwsh -NoProfile -File scripts/check-pre-push.ps1
pwsh -NoProfile -File scripts/check-post-push.ps1
```

## Direct-to-main documents from a shared checkout

When committing a permitted direct-to-main document (`plans/`,
`.aitools/channel/handoffs/`, or `CLAUDE.md`) from a checkout shared with
other missions, never push another mission's unpushed commits. Commit onto
`origin/main` through a temporary Git index using a scratch script:

1. Write the document to a path **outside** the shared checkout (an untracked
   copy inside the shared checkout blocks the next `git pull --ff-only`).
2. Hash the outside file, load `origin/main` into a temporary index, register
   the blob at `<repo-rel-path>`, write the tree, create the commit with
   `-p origin/main -F <scratch>/commit-msg.txt`, and push `<sha>:main`.
3. If the push is rejected because `main` moved, fetch and rerun the script,
   then run `git pull --ff-only`.
4. Stage only your own paths; never run `git add -A`.

macOS / Linux (bash scratch script):

```bash
set -euo pipefail
blob=$(git hash-object -w /abs/path/outside-checkout/doc.md)
tmp_idx="/abs/path/.scratch/session-<id>/tmp.index"
GIT_INDEX_FILE="$tmp_idx" git read-tree origin/main
GIT_INDEX_FILE="$tmp_idx" git update-index --add --cacheinfo "100644,$blob,<repo-rel-path>"
tree=$(GIT_INDEX_FILE="$tmp_idx" git write-tree)
sha=$(git commit-tree "$tree" -p origin/main -F /abs/path/.scratch/session-<id>/commit-msg.txt)
git push origin "$sha:main"
git pull --ff-only
```

Windows (PowerShell scratch script):

```powershell
$ErrorActionPreference = 'Stop'
$blob = git hash-object -w 'C:\abs\path\outside-checkout\doc.md'
$env:GIT_INDEX_FILE = 'C:\abs\path\.scratch\session-<id>\tmp.index'
git read-tree origin/main
git update-index --add --cacheinfo "100644,$blob,<repo-rel-path>"
$tree = git write-tree
$sha = git commit-tree $tree -p origin/main -F 'C:\abs\path\.scratch\session-<id>\commit-msg.txt'
Remove-Item Env:GIT_INDEX_FILE
git push origin "${sha}:main"
git pull --ff-only
```

## Common mistakes

| Excuse or miss | What to do instead |
| --- | --- |
| "Pull both `.claude/rules/` and `.cursor/rules/` to be safe." | Pull `.claude/rules/` only (single-owner delivery); never dual-load `.cursor/rules/`. |
| "Run `build-deploy.sh` quickly to verify my edit." | Always isolate `HOME` under worktree scratch unless quoting an explicit commander order. |
| "Edit `scripts/` in parallel to finish faster." | Run sequential sub-delegates; concurrent edits to `scripts/` or `shared/hooks/` are prohibited. |
| "Open the registry JSON directly to find the next ID." | Access every governed registry exclusively through its governing skill (`/incident`, `/tool-registry`, `/tool-ops`, `/glossary`, `/frameworks`). |
| "Run `check-pre-commit.sh` in Git Bash on Windows." | Run `pwsh -NoProfile -File scripts/check-pre-commit.ps1` on Windows. |

## Cross-references

- User-scope delegation core and references: `/delegate`
  (`shared/skills/delegate/SKILL.md`)
- Delegation inventory, decisions ledgers, and `/delegate` changelog history
  (`v2.0`–`v3.9`): `reference/delegation-reference.md`
- Repo standards and skill placement: `.claude/rules/documentation-standards.md`
- Cross-platform scripts and test targeting: `.claude/rules/cross-platform.md`,
  `reference/cross-platform-detail.md`
- Governed JSON access gate: `.claude/rules/governed-data-access.md`
- Channel exception and repo orientation: `CLAUDE.md`
