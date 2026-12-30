# `/delegate` Reference: Shipping (Overridable Defaults)

## Intent

### Purpose

Provide repo-neutral default git, pull request, merge-safety, worktree
cleanup, review, and shared-PR shipping workflows that yield whenever a
repository defines its own shipping contract.

### Scope

Repository-overrides precedence, default D-DEL4 worktree-to-PR recipe,
`--match-head-commit` merge guard, post-merge worktree lifecycle, shared-PR
and nested shipping subagents, direct-to-main and review defaults, and common
shipping mistakes. Core delegation doctrine stays in `../SKILL.md`; harness
specifics stay in `references/<harness>.md`.

### Audience

Every delegate shipping code changes, every shipping subagent coordinating
nested PR work, and every delegating agent briefing `pr_contract`.

## Repository-overrides rule

These instructions are **overridable defaults**. Whenever the target
repository's `AGENTS.md`, `CLAUDE.md`, project PR skill, RFCs, or the mission
brief's `pr_contract` define shipping behavior, **the repository contract
governs** and overrides the matching default below.

The following choices defer to the repository's PR contract whenever defined:

- **PR body structure:** required headings, sections, and templates.
- **Pre-flight PR-body check:** if the repository defines a local PR-body
  pre-flight check command, run it and pass before calling `gh pr create`.
- **Review verdict placement:** PR-body verdicts written before opening versus
  post-open `gh pr comment <n> --body-file <file>`.
- **Docs-only review skip:** whether documentation-only PRs skip independent
  review.
- **Merge method:** merge commit, squash, or rebase.
- **Merge authority:** whether an agent may merge after an independent review
  verdict and green CI checks, or must stop for an explicit user merge order.

## Default code-change workflow (D-DEL4)

Apply these defaults only where the repository contract is silent:

1. **Isolated worktree:** fetch `origin` and create a dedicated worktree off
   `origin/main` on the mission branch unless the prompt or `pr_contract`
   orders otherwise. Target `main` as the PR base; never stack PR bases.
2. **Commit message via scratch:** write the commit message to
   `<scratch-dir>/commit-msg.txt` with your file-write tool (imperative
   subject; what, why, verification, not run, platform) and commit with
   `git commit -F <scratch-dir>/commit-msg.txt`. Add a `Co-Authored-By:`
   trailer only when the active harness or repository contract defines one
   (see `references/<harness>.md`).
3. **Local checks and pre-flight:** run the repository's pre-commit, pre-push,
   and local PR-body pre-flight checks from inside the worktree before opening
   the pull request.
4. **Push and open PR:** push the branch and open the PR with `--body-file`.
   Default headings when the repository defines none: Summary, Why, Changes,
   Verification, Not run, Review after (`old -> new`), Follow-ups.

   macOS / Linux (bash):

   ```bash
   git push -u origin <branch>
   gh pr create --base main --head <branch> --body-file /abs/path/.scratch/session-<id>/pr-body.md
   ```

   Windows (PowerShell):

   ```powershell
   git push -u origin <branch>
   gh pr create --base main --head <branch> --body-file 'C:\abs\path\.scratch\session-<id>\pr-body.md'
   ```

5. **Batch cadence and CI:** commit and push per verified batch. Watch CI
   until green and return the PR URL and head SHA.

A denied push or PR creation is `WRITE_BLOCKED`.

## Merge safety (`--match-head-commit`)

Never merge a PR without pinning the exact reviewed head SHA via
`--match-head-commit <sha>`, so a concurrent push cannot slip into the merge
unreviewed. Only merge when authorized by explicit commander order or the
repository's PR contract.

Step 1 — confirm the reviewed PR head SHA:

macOS / Linux (bash):

```bash
gh pr view <pr-number> --json headRefOid --jq .headRefOid
```

Windows (PowerShell):

```powershell
gh pr view <pr-number> --json headRefOid --jq .headRefOid
```

Step 2 — merge using the repository's merge method (`--merge` or `--squash`)
and the literal verified `<head-sha>` (omit `--delete-branch` until worktree
copy-out completes when a local worktree checks out that branch):

macOS / Linux (bash):

```bash
gh pr merge <pr-number> --<merge-method> --match-head-commit <head-sha>
```

Windows (PowerShell):

```powershell
gh pr merge <pr-number> --<merge-method> --match-head-commit <head-sha>
```

## Worktree lifecycle after merge

The standing rule "never delete another agent's worktree" protects active or
uninspected work. Once a finished mission's worktree is done and passes the
merge-confirmation and copy-out steps below, that protection yields so the
worktree can be cleaned up cleanly.

Run these steps in order before removing any merged worktree:

1. **Confirm PR state and head SHA match:** verify via `gh` that the PR is
   `MERGED` (or intentionally `CLOSED`) and that the PR's `headRefOid` equals
   the worktree branch tip (`git -C <worktree> rev-parse HEAD`). Stop if the
   PR is open or the SHAs diverge.
2. **Audit every file including ignored paths:** run
   `git -C <worktree> status --porcelain -uall --ignored` so untracked files
   and ignored directories such as `.scratch/` are visible before deletion.
3. **Copy out scratch and save uncommitted diffs:** copy `<worktree>/.scratch/`
   to a safe location outside the worktree (such as main-checkout session
   scratch) if anything needs harvesting or provenance, and save any remaining
   tracked diff as a patch file before removal. `git worktree remove` destroys
   the worktree's `.scratch/` directory.
4. **Remove worktree, delete verified branch, and prune:** remove the worktree
   with `git worktree remove <worktree>`, delete the local branch with
   `git branch -D <branch>` **only** after confirming its tip equals the
   merged PR head SHA (using `-D` because squash merges do not share commit
   ancestry with `main`), and run `git fetch --prune`.

macOS / Linux (bash):

```bash
gh pr view <pr-number> --json state,headRefOid
git -C /abs/path/to/worktree rev-parse HEAD
git -C /abs/path/to/worktree status --porcelain -uall --ignored
cp -R /abs/path/to/worktree/.scratch /abs/path/to/backup-dir/worktree-scratch
git -C /abs/path/to/worktree diff > /abs/path/to/backup-dir/uncommitted.patch
git worktree remove /abs/path/to/worktree
git rev-parse <branch>
git branch -D <branch>
git fetch --prune
```

Windows (PowerShell):

```powershell
gh pr view <pr-number> --json state,headRefOid
git -C 'C:\abs\path\to\worktree' rev-parse HEAD
git -C 'C:\abs\path\to\worktree' status --porcelain -uall --ignored
Copy-Item -Recurse -Path 'C:\abs\path\to\worktree\.scratch' -Destination 'C:\abs\path\to\backup-dir\worktree-scratch'
git -C 'C:\abs\path\to\worktree' diff | Set-Content -Encoding utf8NoBOM 'C:\abs\path\to\backup-dir\uncommitted.patch'
git worktree remove 'C:\abs\path\to\worktree'
git rev-parse <branch>
git branch -D <branch>
git fetch --prune
```

## Shared-PR shipping boundary and nested shipping subagents

- **Whole-PR shipping subagent (commander 2026-12-20):** when asked for a
  complete PR objective, the session agent dispatches one shipping subagent to
  own the full lifecycle — implement, test, verify, open or update the PR, and
  watch CI through to green — while keeping the session agent's own context
  for orchestration, shared contracts, return verification, and synthesis.
- **Nested specialist subagents:** the shipping subagent launches its own
  nested subagents for TDD, independent review or verification, and CI
  watching within the active harness's nesting cap (see
  `references/<harness>.md`).
- **Sequential delegation under parallel-edit restrictions:** when repository
  rules restrict concurrent edits on shared directories (such as build scripts
  or hooks), dispatch sequential sub-delegates with fresh contexts instead of
  absorbing a multi-file batch inline.
- **Explicit shared-PR shipping boundary:** when a shipping subagent splits
  one PR across child delegates, assign strictly disjoint file ownership and
  state the shipping boundary explicitly in each child's prompt and
  `Skill overrides:` — the shipping subagent verifies and ships one unified
  PR, overriding per-delegate D-DEL4 commits, pushes, and PRs.

## Direct-to-main and independent reviews

- **Direct-to-main:** only on paths the repository explicitly permits. Stage
  only your own paths; never run `git add -A`. Follow the repository's own
  skill or rules when committing from a shared checkout.
- **Independent review:** use a fresh read-only delegate without author notes,
  putting the verdict and blockers at the top. Review placement (PR-body
  verdict before opening vs post-open comment) and docs-only skip follow the
  repository contract. Default when unspecified: post via
  `gh pr comment <n> --body-file <file>` and never use `gh pr review --approve`
  or `--request-changes`.

## Common shipping mistakes

| Excuse or miss | What to do instead |
| --- | --- |
| "Default headings are fine; skip the repo PR skill." | Check `pr_contract`, `AGENTS.md`, and repo PR skills first; repo rules override defaults. |
| "Skip the local PR-body pre-flight check; CI will catch it." | Run the repository's local PR-body check before `gh pr create`. |
| "Merge without `--match-head-commit`; nobody else pushed." | Always pass `--match-head-commit <sha>` with the verified head SHA. |
| "Run `git worktree remove` immediately after merge." | Confirm PR `headRefOid == HEAD`, inspect `-uall --ignored`, and copy `.scratch/` out first. |
| "Delete the local branch with `git branch -D` without checking SHA." | Verify `git rev-parse <branch>` matches the merged PR `headRefOid` before `-D`. |
| "Parallel edits are banned here, so do it all inline." | Run sequential sub-delegates with disjoint scope under one shipping boundary. |
