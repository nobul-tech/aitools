# Takeover Plan: Finish the User-Scope Harness Overhaul

## Intent

### Purpose

Land the four open overhaul PRs without breaking `main`, record the
commander's subagent model decision, and close the remaining dotprofile,
live-machine and cleanup work.

### Scope

Commander decisions taken at takeover, what verification of the Antigravity
handoff (session `7fa57ea1`, sid4 `e7bd`) found, landing order, missions with
their model and definition of done, the merge gate, and open RFIs. Excludes
executing `plans/all-tool-upgrades/implementation-plan.md` (`GH #275`),
multi-harness plugin packaging and the standalone Antigravity IDE: each is its
own plan.

### Audience

Commander Jose; session commander `ee20674a` (sid4 `d8de`, Claude Code); every
`Md8de` delegate.

v2.2 (2026-12-31): wave 6 PRs `#299` and `#300` merged; no PR is open;
the follow-ups left for a wave 7 are listed; RFI d8de-31 added.
v2.1 (2026-12-31): wave 5 merged (`#294`, `#295`, `#296`, `#297`, `#298`);
wave 6 missions 016 and 017 launched; RFIs d8de-28 to d8de-30 added.
v2.0 (2026-12-31): `#289`, `#287` and `#291` merged; the commander's
decisions TD-10 to TD-15 recorded (every delegate on Opus 5.5 through the
`opus` alias; merge authority; missions bundled by file ownership); every
open RFI closed; waves 5 and 6 planned; wave 5 launched.
v1.8 (2026-12-31): mission 004 done (`#291` passes the gate, waits for a
merge order); RFIs d8de-21 to d8de-26 added.
v1.7 (2026-12-31): mission 010 done (`#289` passes the gate, waits for a
merge order); mission 004 launched; RFI d8de-20 added.
v1.6 (2026-12-31): `#284` merged, so all 14 overhaul PRs are on `main`;
mission 003 done; mission 010 (flaky Windows test, PR `#289`) listed; RFIs
d8de-18 and d8de-19 added.
v1.5 (2026-12-31): `#286` merged; mission 002 done; mission 003 launched.
v1.4 (2026-12-31): `#285` merged; mission 001 done; mission 002 running;
RFI d8de-17 added.
v1.3 (2026-12-31): mission 008 handed back (PR `#287`); `code-delegate`
verified on Opus 5.5; mission 001 launched; RFI d8de-8 closed, d8de-14 to
d8de-16 added.
v1.2 (2026-12-30): mission 005 handed back and was verified; RFIs d8de-10
to d8de-13 added.
v1.1 (2026-12-30): adds the commander's decisions and RFI answers, the
subagent model policy, a definition of done for every task, missions 008 and
009, and corrections to findings 8 and 10. v1.0 (2026-12-30): first version.

Mission briefs and the shared contract live in the session scratch directory
(`.scratch/session-ee20674a-4d1f-4c4e-977c-5821765ad8de/`, machine-local).
This plan supersedes the status dashboard of `implementation-plan.md` in this
directory from v1.22 on; that file keeps the Wave 0-4 mission specifications.

## 1. Status

- All 14 overhaul PRs are merged on `main`. `#283` merged
  2026-12-30T22:03Z (`9a1cf7b7`), `#285` 2026-12-31T01:32Z (`37bac436`),
  `#286` 2026-12-31T02:47Z (`d17643ca`) and `#284` 2026-12-31T05:14Z
  (`95394094`); the hook suites and the matrix gate pass on `main` after
  each.
- Three follow-up PRs merged on 2026-12-31 at the gate: `#289` (flaky
  Windows test fix), `#287` (model-policy RFCs, merge `dad2a2a6`) and `#291`
  (overhaul leftovers, merge `d5214b6a`). The hook suites, the matrix gate
  and the path-reference check pass on `main` after each.
- Wave 5 is merged, each PR at the gate with `main` rechecked after it:
  `#294` (harvester, mission 015, merge `336e09a9`), `#296` (harness matrix
  and tool-ops data, 014, `d879cfaf`), `#297` (model policy D-DEL17 and its
  guard check, 009, `39078719`), `#298` (fan-out order and prune, 013,
  `e7c692fe`) and `#295` (re-wrap, 012, `ff21b6b5`).
- `#295` shrank to one file: 33 of the 34 re-wrapped files fail the
  whole-file lint gate on older findings, so re-wrapping them does not help
  (RFI d8de-28).
- Wave 6 is merged: `#299` (rules, `CLAUDE.md`, skills and glossary, mission
  016, merge `de4efdbe`) and `#300` (references and the v0.109.0
  release-notes entry, mission 017, merge `9e36a722`). No PR is open.
- 15 PRs merged on 2026-12-30 and 2026-12-31 in this takeover, each at the
  gate with `main` rechecked after it.
- Left: missions 018 (dotprofile archives) and 006 (live canaries) wait for
  the commander's `aitools` run; mission 007 (retire worktrees) waits for
  the commander's yes; the wave 7 list in section 6 waits on RFIs d8de-28,
  d8de-30 and d8de-31.
- Issues `#292` (run `markdownlint-cli2` in CI) and `#293` (hook log appends
  on Windows) are filed.
- Mission states are in section 6. The commander's phone copy of this plan is
  a Claude Doc, updated at every merge, launch and hand-back.

## 2. Commander decisions (2026-12-30)

| ID | Commander's words | Effect |
| --- | --- | --- |
| TD-1 | "Code writing/reviewing subagents should be Opus 5.5 high, for writing or review rfcs use Fable 52 high. it is the delegating agents duty to ensure this. thats a decision specifically for claude code harness. record it. it will require amendments/revisions to rfcs including how it will be implemented and verified." | Section 3; missions 008 and 009 |
| TD-2 | "all tasks/briefs should include a definition of done." | Every brief and every session-commander task has one |
| TD-3 | RFI d8de-1, merge `#283` now: "yes" | Task S1 |
| TD-4 | RFI d8de-2, who merges: "ideally you. i can merge by using /merge comment in gh with the action configured there" | The session commander merges at the gate; if a merge is refused, the commander merges |
| TD-5 | RFI d8de-3, remove old aitools copies from `~/.cursor/skills`: "yes" | Mission 004 objective 1 |
| TD-6 | RFI d8de-4, remove the dotprofile lock, commit the pending edits, commit and push the archives after a secret scan: "yes" | Mission 005 objectives 1-3 |
| TD-7 | RFI d8de-5, the personal instructions template: "save the old one and put the trimmed one in." | Mission 005 objective 4 |
| TD-8 | RFI d8de-6, the 17:29Z `aitools install --force` was the commander's: "yes" | No incident; finding 1 closed |
| TD-9 | "i want the plan as an artifact that is regularly updated and i can read easily on my phone." | Task S2 |

Decisions of 2026-12-31:

| ID | Commander's words | Effect |
| --- | --- | --- |
| TD-10 | "also for any missions/subagents you launch from now on make sure they are opus" | Every mission and child launched after it runs on Opus; supersedes the Fable rows of TD-1 |
| TD-11 | RFI d8de-27 (does that mean Opus 5.5, and for good?): "yes but i already made sure they are opus 55 when using the alias "opus". you dont need to worry about that, just use the alias opus." RFI d8de-7 (documents that are not RFCs): "opus". RFI d8de-15 (set `ANTHROPIC_DEFAULT_OPUS_MODEL`): "i set it already" | Delegates are launched with `model: "opus"`; pinned agent types are superseded; mission 009 v2.0 records this as D-DEL17 |
| TD-12 | "you can merge anything you want to merge." | The session commander merges every PR that passes the gate (section 7) |
| TD-13 | RFI d8de-23: "yes as suggested, try to bundle all things together into missions that touch the same files. take your time and tokens printing and revising the plan/briefs/scopes and move things around to optimize for concurrency and file overlaps" | Waves 5 and 6 (section 6): missions grouped by the files they own, run at the same time |
| TD-14 | RFI d8de-25: "removed and retired as synonyms for this, yes to the process" | Mission 016 records it through `/glossary` |
| TD-15 | RFI d8de-24, d8de-21, d8de-20, d8de-19: "yes". RFI d8de-22: "yes as suggested". RFI d8de-17: "one of the many follow up missions". RFI d8de-10: "in a new mission, one of many, optimize per earlier guidance". RFI d8de-9: "keep" | Missions 013, 012, 014, 015; issues `#292` (lint in CI) and `#293` (log appends) filed |

## 3. Subagent model policy (TD-1, Claude Code)

**Superseded on 2026-12-31 by TD-10 and TD-11 (section 2):** every delegate,
whatever its work, now runs on Opus 5.5 at high effort and is launched with
`model: "opus"`; the commander set `ANTHROPIC_DEFAULT_OPUS_MODEL` so the
alias means Opus 5.5. The delegating agent still checks `message.model` in
each delegate's transcript. The text below is the policy as it stood for
missions 001 to 011.

| Work | Model | Effort |
| --- | --- | --- |
| Code writing or code review | Opus 5.5 (`claude-opus-5-5`) | high |
| RFC writing or RFC review | Fable 5.2 (`claude-fable-5-2`) | high |
| Other document-only work | Fable 5.2, provisional (RFI d8de-7) | high |

The delegating agent sets the model and effort on every launch and checks the
result. Facts established on 2026-12-30:

- The `Agent` tool's `model` parameter takes an alias only. `model: "opus"`
  launched `claude-opus-5-6` from a Fable 5.2 session, so the alias must not
  be used for code work.
- A full model ID can be set only in an agent definition
  (`.claude/agents/<name>.md`, `model:` and `effort:` frontmatter). Two
  definitions exist, untracked, in the main checkout: `code-delegate` (Opus
  5.5, high) and `rfc-delegate` (Fable 5.2, high).
- The running session did not list them for about two hours, then did. A
  probe through `code-delegate` on 2026-12-31 ran `claude-opus-5-5` at `high`
  effort, so code missions launch through it (RFI d8de-8 closed).
- A nested delegate with no `model` parameter inherits its parent's model.
- Verification: the `message.model` value in the delegate's transcript. The
  `pickedEffortModel` field of its `meta.json` showed the parent's model and
  is not evidence.

Mission 008 writes this into the RFCs with how it is implemented and
verified. Mission 009 ships the implementation.

## 4. What verification of the handoff found

Confirmed: `main` and all 10 merged PRs; heads, reviews and CI of the 4 open
PRs; the content of the merged PRs on spot check; the main suites, rerun under
an isolated `HOME`; the Codex and OpenCode fan-out, replayed on copies of the
live configs.

| # | Handoff says | Found |
| --- | --- | --- |
| 1 | Live `aitools install` "has not been run yet" | It ran twice at 17:29Z and 17:31Z, by the commander (TD-8) |
| 2 | `~/.agents` and `skills.json` "verified absent" | Both exist again, created by that install; content correct |
| 3 | After merging, regenerate the matrix | Not enough: with `#283` on `main`, `#285` and `#286` each fail one hard-coded assertion in `tests/hooks/test-generate-harness-matrix.py` |
| 4 | All four PRs `MERGEABLE` | Only against today's `main`. Every pair conflicts; `#285` x `#286` in 22 files |
| 5 | Not mentioned | `main` rules block only deletion and force-push; nothing stops a red merge |
| 6 | Not mentioned | `#286` adds no OpenCode rows to `CLAUDE.md` or the deployment rules; `#285` did this for Codex |
| 7 | Not mentioned | `~/.cursor/skills` holds 23 old copies: 14 stale, 2 retired, 7 identical |
| 8 | Not mentioned | The trimmed `shared/claude-shared.md` is not live. `--force` makes the source win over the deployed file, and the source is the dotprofile's `claude/CLAUDE.md` whenever it exists; `#278` trimmed only the fallback |
| 9 | Dotprofile has 2 dirty files and a lock | Also 7,432 untracked files, almost all session archives; the dirty files look like install write-backs the lock kept from being committed (inferred) |
| 10 | `MD013` off-by-one is a small follow-up | Larger: the Python engine passes 81-84 column lines that `markdownlint-cli2` fails, cause unknown. The tool is now installed here, so local lint is stricter than CI (CI engine inferred, not read from logs) |
| 11 | `#208` Antigravity deny canary is next | The hook-rollout rule needs 7 days after a widening change; the widened guard went live 2026-12-30, so not before 2027-01-06 |

Not independently checked: Windows and Linux behaviour (CI only), the `0/752`
false-positive replay, RED-first test history.

## 5. Landing order and lanes

`#283` -> `#285` -> `#286` -> `#284`.

- `#283` first: it merges cleanly and switches on the matrix freshness gate.
- `#285` before `#286`: the 22-file reconciliation then happens once.
- `#284` last: it documents the final fan-out, so no convergence PR is needed.
- Branches are updated by merging `origin/main` in. No rebase, no force-push.

| Lane | Work | Runs |
| --- | --- | --- |
| A, aitools code | S1, 001, 002, 003, 004, 009 | One at a time (`scripts/` and `shared/hooks/` are never edited in parallel) |
| B, dotprofile | 005 | Alongside lane A |
| C, RFCs | 008 | Alongside lane A; touches no file lane A touches |
| D, live machine | 006, 007 | After lanes A and B |

## 6. Tasks and missions

Each mission's full definition of done is in its brief; the line here is its
summary. A mission is done only when every item in its brief is checked with
evidence in its AAR.

Session commander tasks:

| Task | Done when |
| --- | --- |
| S1 Merge `#283` at `16084ebb` (done 2026-12-30, merge `9a1cf7b7`) | PR state `MERGED`; local `main` fast-forwarded; hook suites and `generate-harness-matrix.py --check` pass on `main` |
| S2 Keep this plan current | After every merge, launch and hand-back, the Claude Doc and this file show the new state; this file is committed to `main` |
| S3 Merge gate for `#285`, `#286`, `#284` | Section 7 passes for the exact head; merged with `--match-head-commit`; `main` rechecked |
| S4 Model check on every launch | Each delegate's transcript model matches section 3; a mismatch is stopped and relaunched |

Missions:

| Mission | Work, model | Starts when | Done when (summary) | State |
| --- | --- | --- | --- | --- |
| `Md8de-001-land-codex-285` | Code, Opus 5.5 | S1 done; RFI d8de-8 closed | `#285` contains `main`, matrix test fixed, 8/8 green incl. macOS, re-reviews `Yes` | Done, verified; `#285` merged at `2644a5fb` (merge `37bac436`) |
| `Md8de-002-land-opencode-286` | Code, Opus 5.5 | `#285` head pushed | 22 conflicts resolved, both tools tested together, 8/8 green, re-reviews `Yes` | Done, verified; `#286` merged at `90709ccd` (merge `d17643ca`) |
| `Md8de-003-land-fanout-ref-284` | Docs, Fable 5.2 | `#286` head pushed | Docs show Codex and OpenCode as shipped, OpenCode doc parity, 8/8 green, doc review `PASS` | Done, verified; `#284` merged at `9ff631e0` (merge `95394094`) |
| `Md8de-004-overhaul-leftovers` | Code, Opus 5.5 | `#284` merged and 010 handed back (code missions run one at a time) | Cursor skill prune, lint engines agree, small fixes, one PR green and reviewed | Done, verified; `#291` merged at `30ca3484` (merge `d5214b6a`) after `main` was merged in and that merge was reviewed |
| `Md8de-005-dotprofile-sync` | Config and docs, Fable 5.2 | Now | Lock gone, tree clean and pushed, old template saved, trimmed template in | Done 2026-12-30T22:55Z, verified, except the archives (RFI d8de-10); resumed after `#286` for the Codex and OpenCode rows |
| `Md8de-006-live-canaries` | Observation and docs, Fable 5.2 | 003 and 005 done; commander runs the install | Live evidence recorded for Codex, OpenCode, Antigravity | Waiting |
| `Md8de-007-retire-worktrees` | Git cleanup, Fable 5.2 | All PRs merged | 14 worktrees removed after proof and copy-out | Waiting |
| `Md8de-008-model-policy-rfcs` | RFC, Fable 5.2 | Now | RFC amendments PR open, green, reviewed: decision, implementation, verification | Done 2026-12-30T23:55Z, verified: PR `#287` at `93928ae8`, 8/8 green, RFC review `PASS`; merged at `93928ae8` (merge `dad2a2a6`) |
| `Md8de-009-model-policy-enforcement` | Code, Opus 5.5 | `#287` merged | Pinned agent types deployed and a guard check shipped, as 008 specifies | Waiting |
| `Md8de-010-fix-opencode-windows-race` | Code, Opus 5.5 | Now (launched on the session commander's initiative) | Cause shown, 50 local passes, 3 Windows CI passes in a row, PR green and reviewed | Done, verified: a test fault (two recorders appending to one file; Windows append is not atomic), fixed in the test only; PR `#289` at `b34b2176`, 8/8 green, 3 Windows passes in a row, code review `Yes`; merged at `b34b2176` |

### Wave 5: five missions at the same time (TD-13)

Each mission has its own worktree and owns a set of files no other mission
in the wave touches, so all five run together. All run on Opus 5.5 (TD-11).
None edits `RELEASE_NOTES.md` or a shared doc: each PR body carries a
"Release note" and a "Docs to follow" list, and wave 6 writes them once.

| Mission | Work | Files it owns | Done when (summary) |
| --- | --- | --- | --- |
| `Md8de-009-model-policy-enforcement` (v2.0) | RFC amendment D-DEL17 (every delegate on Opus 5.5 through the `opus` alias) and an `observe` check in `delegation-duty-guard` | RFCs 0004 v3, 0006, 0008, 0009, `rfcs/README.md`, `reference/delegation-reference.md`, `reference/tool-ops-claude-code.md`, the `/delegate` Claude Code reference, `delegation_duty_guard.py`, its scorer and tests, the hook manifest, the `hook-rollout` rule and twin, the Claude Code tool-ops entry | Amendment quotes TD-10 and TD-11; pinned types marked superseded; check tested and never blocks; both reviews `Yes` |
| `Md8de-012-rewrap-long-lines` | Re-wrap the long lines the stricter lint engine newly flags | 36 files under `plans/`, `reference/` and `rfcs/` that no other mission touches | No newly flagged line left; no word changed; review `Yes` |
| `Md8de-013-fanout-order-and-prune` | `setup-user-codex` runs before `setup-user-agents`; the PowerShell prunes refuse links and remove read-only files | `scripts/aitools`, `scripts/aitools.ps1`, both installers, `scripts/aitools-lib.*`, `setup-user-codex.*`, `setup-user-agents.*`, the install-order and fan-out suites | One run gives a Codex-only machine its skills; prune tests on Windows CI; both reviews `Yes` |
| `Md8de-014-matrix-and-toolops-data` | Four harness-matrix follow-ups; stale tool-ops data; Antigravity skills guard recorded as tested | `scripts/generate-harness-matrix.py` and its test, `reference/harness-matrix.md`, `reference/README.md`, the Antigravity, Codex, OpenCode and Grok Build tool-ops references and registry entries, the `/tool-ops` skill | Each item fixed test first; matrix check passes; both reviews `Yes` |
| `Md8de-015-harvester-archive-fix` | The harvester no longer leaves a git lock or archives a session twice; two incidents filed | `scripts/ait-harvest.py` and its suites, `plans/harvest-archive-resilience.md`, the incident registry | Both defects reproduced and fixed test first; both reviews `Yes` |

Result: all five PRs merged on 2026-12-31 (section 1). Every mission and
every child ran on Opus 5.5, checked in each transcript.

Merge order does not matter inside the wave: the file sets are disjoint and
no PR touches `RELEASE_NOTES.md`. The session commander merges each PR when
it passes the gate.

### Wave 6: after wave 5 is merged

| Mission | Work | Files it owns | Starts when |
| --- | --- | --- | --- |
| `Md8de-016-rules-and-vocabulary` | Rule text for the local Cursor prune and the new run order; `removed` and `retired` recorded as synonyms through `/glossary` (TD-14); the prompt-element count (10) in `CLAUDE.md` and `/delegate`; `-Harnesses` in the hook-lifecycle rule; each "Docs to follow" item that names a rule | `.claude/rules/*.md` except `hook-rollout`, their `.cursor/rules` twins, `CLAUDE.md`, the `/delegate` skill, the glossary | Wave 5 merged |
| `Md8de-017-references-and-release-notes` | Each "Docs to follow" item that names a reference; the open review advisories from `#284` and `#291` (adapter count, prune rows in `skills.md`, `logging.md`, `user-repo.md`, `scripts/README.md`, the fan-out reference, the hook spec template, the `aitools.md` diagram); one `RELEASE_NOTES.md` entry for waves 5 and 6 | `reference/*.md` not owned above, `scripts/README.md`, `RELEASE_NOTES.md` | Wave 5 merged; runs beside 016 |
| `Md8de-018-dotprofile-archives` | In the commander's private dotprofile: drop exact repeat archives, commit the rest in batches | The dotprofile repo only | 015 merged and the commander has run `aitools` |
| `Md8de-006-live-canaries` | Live evidence for Codex, OpenCode and Antigravity | Tool-ops evidence fields | The commander has run `aitools install` |
| `Md8de-007-retire-worktrees` | Remove the finished worktrees after proof and copy-out | `.scratch/worktrees/` | Everything above merged |

### Wave 7: follow-ups collected from waves 5 and 6 (not launched)

One small code mission and one small docs mission would close these. None
is urgent.

Code:

- The Markdown lint gate counts only new findings (if RFI d8de-28 is yes).
- The timing test `test_sanitize_for_log_..._redos_linear` compares growth
  instead of an absolute 50 ms (RFI d8de-31).
- `workflow-delegation-guard` checks the model a workflow stage names (if
  RFI d8de-30 is yes).
- Small items: `run_dispatch()` in `tests/hooks/hook-test-lib.sh` defaults
  the Opus variable to empty; the variable compare ignores case; one Cursor
  test block; the `platforms` guard requires its three keys; the stale
  header comment of `fanout_harness_skills` in `scripts/aitools-lib.sh`; the
  prompt-element count in `shared/cursor-rules/user-rules.md` and the hooks
  library docstring; the OpenCode `skillsDir` text in the tool-ops registry.
- Close incident `#188` through `/incident` (its fix merged in `#294`);
  `#189` stays planned until mission 018.

Docs (most need the lint gate decision first, because the files carry older
findings):

- `.claude/rules/script-standards.md` (54 older findings) and
  `reference/tool-evaluation-criteria.md` (55): re-wrap, then apply the one
  correction each is owed.
- The 33 files whose re-wraps sit in commit `29049d7f`.
- `reference/script-standards-detail.md` stale tool-name rows;
  `reference/tool-dependencies-and-order.md` section 2.2 and Step 21b; the
  `check-markdown.py` row in `.claude/rules/cross-platform.md`; the
  pre-existing `hook-lifecycle` minors.

Not planned, recorded only: moving detail out of the rule files that are
over 150 lines (an advisory from the `#284` review). It is a large rewrite
and waits for the commander's word.

## 7. Gate for every merge

1. 8/8 checks `SUCCESS` on the exact head, read per job. `gh pr checks
   --watch` reports success on a cancelled job.
2. Independent code and doc re-review of the integration delta, verdict `Yes`,
   each run on the model section 3 names.
3. `python3 scripts/generate-harness-matrix.py --check` passes.
4. `gh pr merge <n> --merge --match-head-commit <sha>`, without
   `--delete-branch`.
5. After merging: fast-forward `main`, rerun the hook suites and matrix check
   on it, update this plan.

If `macos-15` runners time out again, rerun only the failed job. Local macOS
results do not replace the gate.

## 8. Open RFIs

Open:

- **RFI d8de-31: fix the flaky timing test in the hook logging suite?** It
  asserts a 50 ms wall-clock limit and measured 117 ms on a busy Windows
  runner, which cost `#299` a rerun. Suggest: yes, in the wave 7 code
  mission.
- **RFI d8de-28: should the Markdown lint gate fail only on findings that
  are new relative to `main`?** The CI step and pre-commit step 22 lint each
  changed file in full, so a PR that touches a file with older findings
  fails; most of `plans/`, `reference/` and `rfcs/` is in that state.
  Suggest: yes, a small code mission adds that comparison; the alternative
  is one reflow of about 3,400 lines.
- **RFI d8de-29: is `ANTHROPIC_DEFAULT_OPUS_MODEL` set through the
  dotprofile settings, so every machine has it?** Without it the `opus`
  alias runs the newest Opus and the new guard advisory fires on every
  launch. Suggest: the commander confirms it on the next `aitools` run.
- **RFI d8de-30: does D-DEL17 also govern agents launched by `Workflow`
  scripts?** The new check covers the `Agent` tool only. Suggest: yes, with
  a follow-up in the workflow guard.

The commander answered every earlier one on 2026-12-31 (section 2, TD-10 to
TD-15).

Closed:

- d8de-1 to d8de-6: section 2, TD-3 to TD-8.
- d8de-7, d8de-15, d8de-27 (subagent model): TD-11.
- d8de-8: the pinned agent types loaded and were verified; superseded by
  TD-11.
- d8de-9 (personal text in the trimmed template): "keep".
- d8de-10 (harvester): mission 015, then mission 018.
- d8de-11 to d8de-13 (the commander's private dotprofile and settings):
  answered; tracked in the commander's Claude Doc, not in this public file.
- d8de-14, d8de-18, d8de-26 (merge `#287`, `#289`, `#291`): TD-12.
- d8de-16 (pinned agent types in another editor): withdrawn; no pinned types
  are shipped (TD-11).
- d8de-17 (leftover follow-ups): missions 014, 016 and 017.
- d8de-19 (Codex before the skills hub) and d8de-24 (Windows prune):
  mission 013.
- d8de-20 (log appends on Windows): issue `#293`.
- d8de-21 (`markdownlint-cli2` in CI): issue `#292`.
- d8de-22 (re-wrap): mission 012.
- d8de-23 (follow-up docs and data): missions 014, 016 and 017.
- d8de-25 (`removed` and `retired`): TD-14, mission 016.

## 9. After this plan

- `plans/all-tool-upgrades/implementation-plan.md` (`GH #275`, 28 tasks).
- Plans for multi-harness plugin packaging and the standalone Antigravity IDE
  (RFIs e7bd-14, e7bd-15).
- Antigravity guard promotion to `enforce`, from 2027-01-06, after the
  hook-rollout checklist.
