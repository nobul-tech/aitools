# `/delegate` Reference: Working in the `aitools` Repo

**Intent**: **Purpose**: Hold the `aitools`-repo-specific delegation facts,
required-context file lists, direct-to-main temporary-index recipe, isolated-`HOME`
prohibition, check commands, pitfalls, repo-only duties, and `/delegate`
changelog history moved out of `shared/skills/delegate/SKILL.md` for
progressive disclosure. **Scope**: Rules, paths, checks, registries, scratch
limits, and pitfalls specific to `~/repos/aitools`
(`%USERPROFILE%\repos\aitools`), plus historical changelog entries. NOT core
harness-neutral delegation doctrine (`../SKILL.md`) or per-harness specifics
(`claude-code.md`, `grok-build.md`, `antigravity.md`). **Audience**: Any
agent delegating or executing work inside the `aitools` repository.

Load this file alongside `SKILL.md` whenever the delegate works in
`~/repos/aitools` (`%USERPROFILE%\repos\aitools`).

## In the `aitools` repo

The `/delegate` skill is deployed at user level, so this reference travels with
it; the `aitools` project rules (`.claude/rules/`) and project skills
(`.claude/skills/`) are not (since 2026-11-06 only `shared/rules/` and
`shared/skills/` reach user scope), so list them by absolute path.

- **Always-required plus aitools extras**: the core always-required items,
  plus repo-scope rules at `.claude/rules/` and `.cursor/rules/`,
  `<aitools>/CLAUDE.md`, and `<aitools>/.aitools/channel/CLAUDE.md` (when
  present); for commanders also every `<aitools>/reference/*.md`; for
  delegates the subset the task needs, always including
  `reference/script-standards-detail.md`,
  `reference/cross-platform-detail.md`, `reference/logging.md`,
  `reference/managed-file-deployment.md`, `reference/plan-execution-detail.md`,
  `reference/rules.md`, and `reference/skills.md` (when it exists).
- **Decision records**: `plans/tool-support-and-machine-profile.md` (the gate
  decisions plus chat overrides), the latest handoff in
  `.aitools/channel/handoffs/`, and plans under `plans/` (each with a
  commander-answers table where one exists). Quote the ones the task needs.
- **Review after (D-DEL5)**: `aitools` has no protected-file list (removed
  2026-11-13). Rules, skills, registries, `CLAUDE.md`, and intent statements
  are written as versions, committed, and listed old -> new under `"Review
  after"`.
- **Direct to main** (`CLAUDE.md` "Channel exception"): `plans/`, handoffs
  (`.aitools/channel/handoffs/`), `.aitools/channel/relay.md`, `CLAUDE.md`.
  Everything else: worktree + PR.
- **Never run** `aitools`, `aitools install`, `setup-user-*`, `deploy-harness`,
  or `scripts/build-deploy.sh` against the real `HOME`: use an isolated `HOME`
  under the worktree scratch (`build-deploy.sh` replaces the real dotprofile
  `deploy/`: it backs the old tree up to `deploy.bak.<UTC>/` and swaps the new
  one in only on success, but the result is still a change to the commander's
  dotprofile). Only a prompt quoting the commander's order may run one against
  the real `HOME`.
- **Checks**: on macOS and Linux, `bash scripts/check-pre-commit.sh`,
  `bash scripts/check-pre-push.sh`, and `bash scripts/check-post-push.sh` from
  the worktree by absolute path; on Windows, their `.ps1` twins with
  `pwsh -NoProfile -File` (the `.sh` checks refuse Windows). Tests on Windows:
  the `.ps1` suites, and `.sh` suites only for scripts explicitly marked
  cross-platform (`reference/cross-platform-detail.md` "Running tests on
  Windows"). Known pre-existing failures to record, not block on: none on
  `main` at `8bf15d9`. The two listed before both passed on 2026-11-14:
  pre-commit step 6 (no tracked `.sh` is at mode 100644 any more) and pre-push
  step 7 (it rebuilds the dotprofile `deploy/` into a temp copy on every push
  but no longer compares it, the dotprofile no longer tracking `deploy/`).
- **Registries**: `registries/incidents.json` is long; parse all of it before
  choosing an id. Governed JSON is read and written ONLY through its governing
  skill (`/tool-registry`, `/tool-ops`, `/frameworks`, `/glossary`,
  `/incident`).
- **Scratch**: `<worktree>/.scratch/session-<id>/` (full `<id>` or mission name
  verbatim — **no 10-character cap**; `scripts/ait-harvest.py` resolves full
  session IDs verbatim and never consults `.current-session` when a session id
  is known); never in the main checkout.
- **Mission outputs**:
  `.aitools/channel/handoffs/<date>_<session>-missions/<NAME>/`.
- **Pitfalls seen**: `.ps1` files check out with CRLF (line-anchored test
  patterns miss them); PowerShell names are case-insensitive (`$skipConfig` is
  the `[switch]$SkipConfig`); relative paths escape isolation (use absolute
  paths, including in `config.json` fixtures); a bare exit 2 is a user abort
  (D-TS13), so check a script with `bash -n` before treating its exit 2 as one.
- **Release note:** add a version entry to `RELEASE_NOTES.md` unless deferred.
- **PR bases:** never stack; PRs `#74` and `#75` landed stacked bases that
  had to be retargeted to `main`.
- **Parallel edits:** never edit `scripts/` or `shared/hooks/` in parallel.
- **Script standards:** `.sh`/`.ps1` parity; `bash -n` and the pwsh parser;
  bash 3.2; Perl for non-trivial string edits.

## Direct-to-main documents from a shared checkout

Where the repo allows direct-to-main commits (`CLAUDE.md` "Channel exception" —
`plans/`, handoffs, `relay.md`, `CLAUDE.md`; plus any path explicitly permitted
by a repo's policy), documents go straight to `main`.

From a checkout other missions share, do not push their unpushed commits:
commit onto `origin/main` through a temporary index (written as a scratch
script):

1. Write the document outside the shared checkout.
2. Hash it with `git hash-object -w <outside-path>` to obtain `<blob-sha>` (an
   untracked copy of the same file in the shared checkout blocks the next
   `git pull --ff-only`).
3. Run:
   - `GIT_INDEX_FILE=<tmp> git read-tree origin/main`
   - `GIT_INDEX_FILE=<tmp> git update-index --add --cacheinfo 100644,<blob-sha>,<repo-rel-path>`
   - `tree=$(GIT_INDEX_FILE=<tmp> git write-tree)`
   - `sha=$(git commit-tree "$tree" -p origin/main -F <scratch>/commit-msg.txt)`
   - `git push origin "$sha:main"`
4. Rerun if the push is rejected because `main` moved, then run
   `git pull --ff-only`.
5. Stage only your own paths; never `git add -A`.

## `/delegate` Changelog History

Preserved from `shared/skills/delegate/SKILL.md`. v2.0–v2.9 are the pre-split
text. Later versions record the split and later rewrites.

- **Version 2.0**, 2026-10-26 (commander: "the mission packet content should be
  the body of the /delegate skill").
- **v2.1** (2026-11-13, S3-Clean): the protected-file list and the pointer to
  the deleted aitools sources-of-truth rule removed; "Review after" covers
  every change (D-DEL5).
- **v2.2** (2026-11-14, 38dc-08): "Environment limits" gains delegate identity
  and control (description as the name-to-agentId link, transcript path,
  TaskStop, repeat hand-backs, background tasks); "Verifying what comes back"
  points to the delegate's transcript.
- **v2.3** (2026-11-14, 38dc-12, 38dc-26): "In the aitools repo" "Checks" names
  the `.ps1` check twins for Windows, points to the Windows test practice, and
  lists no known pre-existing check failures (the two it listed pass on main).
- **v2.4** (2026-11-14, 38dc-25): "Environment limits" corrected by the 2.1.325
  probes (which repeat hand-back is refused, TaskStop by the main session, what
  a sub-agent receives, the level-3 tool set); "In the aitools repo" no longer
  says every aitools rule and skill is deployed at user level.
- **v2.5** (2026-11-15, session dbd05b0c): element 10 states the mission
  objectives verbatim (D-DEL8); duties 8 and 9 (report blockers at once, a
  standing duty of every delegate, D-DEL9; objectives verbatim down the chain);
  the prompt skeleton gains a Mission Brief section.
- **v2.6** (2026-11-15, session dbd05b0c, issue #180): the mission brief is a
  file the prompt points to (element 10, new section "Mission brief file",
  D-DEL10); unstructured content stays in the prompt body (D-DEL12); every
  delegate loads this skill at start (element 3, D-DEL13); the final report is
  an after action review (AAR, D-DEL11): "The delegate owes back", "Final
  response shape", elements 6 and 7, the skeleton and "Verifying what comes
  back" follow it; the permission signal is `WRITE_BLOCKED` everywhere.
- **v2.7** (2026-12-08, mission 7141-23-delegate-gaps): new section "When a
  mission stops short or its outcome is unclear" (the delegating agent brings
  clarity from the evidence, never assumes, acts, and runs the prompt-turn end
  gate before it ends its turn; commander, 2026-12-08); "Environment limits"
  corrected by the 2.1.335 observations (a session stop ends every running
  delegate, and an interrupted call reads as declined; a level-1 delegate's own
  launches run in the foreground; aitools `reference/tool-ops-claude-code.md`
  items #37 and #38).
- **v2.8** (2026-12-10, mission 1d6c-8-antigravity-ops): "Claude Code specifics
  (substitute your harness's equivalents)" gains "Antigravity equivalents" (id,
  launch, transcripts, `jq` reader, mandatory `send_message` hand-back,
  `read_file` 800-line / 46,080-byte continuation, Option (b) delegate read
  depth, self-enforced hooks, and no commit attribution line; full reference:
  aitools `reference/tool-ops-antigravity.md`); "Conflict priority" fixes the
  duplicate `3.` numbering (`4.` for Harness artifacts) and syncs the Prompt
  skeleton's D-DEL6 block to all four tiers; "Shipping" step 2 notes the
  Antigravity commit attribution exemption; "Environment limits" points to
  aitools `reference/tool-ops-antigravity.md` and "Cross-references" broadens
  `/tool-ops` to cover Claude Code, Cursor, and Antigravity.
- **v2.9** (2026-12-10, mission baf2-8; merged with v2.8 and remediated by
  1d6c-17-fix-pr210): "Grok Build specifics" beside "Claude Code specifics",
  and Grok Build entries in "Environment limits" (the `Task` launch, the
  `model` argument, no skills list, `$GROK_SESSION_ID`, transcripts — noting
  `read-session.py` currently returns no exchanges on Grok Build JSONL so
  search with `jq`/Python/Perl — `SendToAgent` `parent`, `env -i` for
  `grok`/`agent`, `paths:` rules load whole, depth 5); restores the Claude Code
  skill-loading fallback in step 5 and Prompt skeleton; clarifies the Grok
  Build `<NAME>` launcher vs child `$GROK_SESSION_ID` referent; "Direct-to-main
  documents" hashes outside-checkout files with `git hash-object -w` before
  `--cacheinfo`; "Cross-references" updates Cursor to Grok Build and adds
  `reference/tool-ops-grok-build.md`.
- **v3.0** (2026-12-11): `<20 KB` harness-neutral core plus 5 references
  (`references/{claude-code,grok-build,antigravity,aitools-repo,prompt-skeleton}.md`);
  inline `send_message` hand-back triggers; Option (b) satisfies D-DEL15;
  `PERMISSION_DENIED` -> `WRITE_BLOCKED`.
- **v3.1** (2026-12-19): condensed core; doctrine unchanged from v3.0.
- **v3.2** (2026-12-19): description states what the skill does and when to
  use it; reader order rewritten; harness limits, tool names, and aitools-only
  duties moved to the matching references; core wording made repo-neutral;
  common-failures table, short example, and `evals/evals.json` added;
  nested-mission names use `<commanderid>-<n>-<slug>`.
- **v3.6** (2026-12-19): one startup order (brief, then RC ids with
  `/delegate` as RC001); always-required `/delegate`, named `.md` files,
  scoped rule base directories, `/scratch`, and skills front matter;
  `delegation-read-list.md` retired.
- **v3.7** (2026-12-19): prompt reminds always-on items and points at the
  brief list; paths are repo- or user-relative unless outside those trees;
  shipping recipe moved to `references/shipping.md`; standing orders reduced
  to a restatement line. Example prompt includes every table element.
- **v3.8** (2026-12-20): live harness ops citations use deployed
  `~/.aitools/reference/tool-ops-<harness>.md` paths; Antigravity
  environment limits now point at that deployed ops file.
