# `/delegate` Reference: Shipping

## Intent

### Purpose

Hold the git and GitHub shipping recipe for a delegate that owns a
code-change mission.

### Scope

Worktree, commit, checks, push, pull request, CI, direct-to-main, and
independent review. The D-DEL4 duty and the hard limits stay in
`../SKILL.md`.

### Audience

A delegate shipping a code change, and the agent that briefs it.

## Code changes (D-DEL4)

1. Own worktree off `origin/main` unless the prompt orders otherwise.
   Fetch `origin`, then add the worktree on the mission branch. PR base
   is always `main`. Never stack PR bases.
2. `git commit -F <scratch-dir>/commit-msg.txt` (imperative subject;
   what, why, verification, not run, platform). Add an attribution line
   only when the harness defines one (`<harness>.md`).
3. Run the repo's pre-commit and pre-push checks from the worktree.
4. `git push -u origin <branch>`, then
   `gh pr create --base main --head <branch> --body-file <scratch-dir>/pr-body.md`
   (Summary; Why; Changes; Verification; Not run; Review after
   `old -> new`; Follow-ups).
5. Commit and push per batch. Watch CI until green. Return PR URL and
   SHA.

A denied push or PR is `WRITE_BLOCKED`.

## Direct-to-main and reviews

- **Direct-to-main:** where the repo allows it, commit only your own
  paths. Never `git add -A`. In `aitools`, follow `aitools-repo.md`.
- **Independent review:** a fresh delegate without author notes posts
  the verdict with `gh pr comment <n> --body-file <file>` (verdict and
  blockers on top). Do not use `gh pr review --approve` or
  `--request-changes`.
