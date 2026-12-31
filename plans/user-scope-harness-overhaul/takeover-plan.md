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
- Three PRs are open, pass the merge gate, and each waits for a merge order:
  `#287` (model-policy RFCs, RFI d8de-14), `#289` (the fix for a flaky
  Windows test that `#286` brought to `main`, RFI d8de-18) and `#291` (the
  overhaul leftovers, RFI d8de-26).
- `CI / windows` on `main` fails now and then on
  `test_live_node_async_round_trip` until `#289` lands; a rerun of the failed
  job passes.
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

## 3. Subagent model policy (TD-1, Claude Code)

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
| `Md8de-004-overhaul-leftovers` | Code, Opus 5.5 | `#284` merged and 010 handed back (code missions run one at a time) | Cursor skill prune, lint engines agree, small fixes, one PR green and reviewed | Done, verified: PR `#291` at `4708ae27`, 8/8 green (Windows on its second attempt; the first hit the flaky test `#289` fixes), code review `Yes` after three fix rounds on the MD013 table logic, doc review `PASS`; waits for a merge order (RFI d8de-26) |
| `Md8de-005-dotprofile-sync` | Config and docs, Fable 5.2 | Now | Lock gone, tree clean and pushed, old template saved, trimmed template in | Done 2026-12-30T22:55Z, verified, except the archives (RFI d8de-10); resumed after `#286` for the Codex and OpenCode rows |
| `Md8de-006-live-canaries` | Observation and docs, Fable 5.2 | 003 and 005 done; commander runs the install | Live evidence recorded for Codex, OpenCode, Antigravity | Waiting |
| `Md8de-007-retire-worktrees` | Git cleanup, Fable 5.2 | All PRs merged | 14 worktrees removed after proof and copy-out | Waiting |
| `Md8de-008-model-policy-rfcs` | RFC, Fable 5.2 | Now | RFC amendments PR open, green, reviewed: decision, implementation, verification | Done 2026-12-30T23:55Z, verified: PR `#287` at `93928ae8`, 8/8 green, RFC review `PASS`; waits for a merge order (RFI d8de-14) |
| `Md8de-009-model-policy-enforcement` | Code, Opus 5.5 | `#287` merged | Pinned agent types deployed and a guard check shipped, as 008 specifies | Waiting |
| `Md8de-010-fix-opencode-windows-race` | Code, Opus 5.5 | Now (launched on the session commander's initiative) | Cause shown, 50 local passes, 3 Windows CI passes in a row, PR green and reviewed | Done, verified: a test fault (two recorders appending to one file; Windows append is not atomic), fixed in the test only; PR `#289` at `b34b2176`, 8/8 green, 3 Windows passes in a row, code review `Yes`; waits for a merge order (RFI d8de-18) |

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

- **RFI d8de-18: may the session commander merge `#289` when it passes the
  gate?** It fixes the flaky Windows test on `main` and passes the gate at
  `b34b2176`. TD-4 names `#285`, `#286` and `#284` only. Suggest: yes.
- **RFI d8de-26: may the session commander merge `#291`?** It passes the gate
  at `4708ae27`. TD-4 names `#285`, `#286` and `#284` only. Suggest: yes,
  after `#289`.
- **RFI d8de-21: run `markdownlint-cli2` in CI?** CI runs only the Python
  engine, which lacks 12 rules that `cli2` checks and still differs from it
  on a few table edge cases. Suggest: an issue to install `cli2` in the CI
  markdown step (global npm install).
- **RFI d8de-22: who re-wraps the lines the stricter Python engine flags?**
  After `#291`, 128 lines outside the PR fail `MD013`. Suggest: one follow-up
  docs mission.
- **RFI d8de-23: a follow-up docs and data pass after `#291`?** Stale
  `/tool-ops` entries, a rule clause on the local Cursor prune, and the
  review advisories `#291` left out. Suggest: yes, one mission, with the
  d8de-17 items.
- **RFI d8de-24: a follow-up PR for Windows prune robustness?** The Claude
  skills retired-prune in `.ps1` follows links, and deleting ReadOnly files
  fails; nothing is lost. Suggest: yes, one small code mission.
- **RFI d8de-25: is `removed` the right outcome word for the local Cursor
  prune?** The governed term means "the source retired it"; the prune also
  records it for copies that are not retired. Suggest: `/glossary`, in the
  follow-up docs mission.
- **RFI d8de-20: file an issue for concurrent appends to shared hook logs on
  Windows?** When several sessions end at once, `session_end` hooks append to
  the same log files at the same time; on Windows a line can be lost or
  corrupted. Logs and telemetry only; no hook stops running; older than
  `#289`. Suggest: yes, one GitHub issue against
  `shared/hooks/ait_hooks/runtime.py` and `tool_ops_session_audit.py`.
- **RFI d8de-19: should `setup-user-codex` run before `setup-user-agents`, as
  `setup-user-opencode` does?** On a machine with only the `codex` CLI and no
  `~/.codex`, the skills hub is skipped on the first run and arrives on the
  second. Suggest: yes, in mission 004 (run order, tests and docs together).
- **RFI d8de-7: which model for documents that are not RFCs?** TD-1 names code
  and RFCs. Rules, skills, references and plans are neither. Suggest: Fable
  5.2 high, the same as RFCs; that is what the missions use until answered.
- **RFI d8de-17: who carries the follow-ups the landing missions found?**
  Four matrix items from the `#285` reviews (per-platform status labels, an
  alias table the test oracle does not reuse, a display-name mismatch, a
  missing index row); the "planned OpenCode" wording in
  `reference/hook-spec-template.md`; canonical instead of native OpenCode
  event names in the matrix. The OpenCode doc items went to mission 003 and
  are done. Open: the four matrix items, and eight advisories from the `#284`
  doc review (listed in its `PASS` comment). Suggest: mission 004 takes both.
- **RFI d8de-14: merge `#287` (the model-policy RFC amendments)?** It records
  the decision as D-DEL16 and amends RFCs 0004 v3, 0006, 0008 and 0009. It
  also adds an amendment convention to `rfcs/README.md`, reads "a mission that
  changes any code is code work", and normalizes the Markdown of the files it
  touches. Suggest: the commander reads RFC 0006 "Amendment 2026-12-30"
  first, then orders the merge.
- **RFI d8de-15: also set `ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5`?** It
  would make the `opus` alias mean Opus 5.5 everywhere on the machine,
  including the commander's own sessions. Suggest: leave it unset; the pinned
  agent types meet the decision without it.
- **RFI d8de-16: may the pinned agent types also appear in the Cursor / Grok
  Build editor?** Its documentation lists `~/.claude/agents/` as a subagent
  location, so deploying there reaches beyond Claude Code. Suggest: accept if
  mission 009 observes that they stay idle there unless named; otherwise hold
  the user-scope deployment.
- **RFI d8de-9: keep the personal text in the trimmed template?** Mission 005
  kept `Writing & Email Style`, the identity paragraph and list, and the two
  closing paragraphs of the old `What aitools IS` section (1,836 B; the
  rendered file is 15,589 B, down from 18,933 B). Suggest: keep.
- **RFI d8de-10: fix the session-archive harvester?** At session start its
  `git add -- sessions` in the dotprofile runs under a 10 second deadline; on
  a large backlog it is killed and leaves `.git/index.lock` behind, and one
  session is archived again under each new date. Suggest: a new code mission
  fixes both defects in `scripts/ait-harvest.py` and files the incidents.
- RFIs d8de-11 to d8de-13 concern the commander's private dotprofile and
  settings. They are tracked in the commander's Claude Doc and the session
  scratch, not in this public file.

Closed: d8de-1 to d8de-6 (section 2).

## 9. After this plan

- `plans/all-tool-upgrades/implementation-plan.md` (`GH #275`, 28 tasks).
- Plans for multi-harness plugin packaging and the standalone Antigravity IDE
  (RFIs e7bd-14, e7bd-15).
- Antigravity guard promotion to `enforce`, from 2027-01-06, after the
  hook-rollout checklist.
