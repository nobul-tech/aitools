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

- 11 of 14 overhaul PRs are merged on `main` (`9a1cf7b7`). `#283` merged
  2026-12-30T22:03Z; the hook suites and the matrix gate pass on `main`.
- 3 are open and reviewed: `#284`, `#285`, `#286`.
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
- The running session did not load them (RFI d8de-8). Until it does, no code
  mission launches.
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
| `Md8de-001-land-codex-285` | Code, Opus 5.5 | S1 done; RFI d8de-8 closed | `#285` contains `main`, matrix test fixed, 8/8 green incl. macOS, re-reviews `Yes` | Held |
| `Md8de-002-land-opencode-286` | Code, Opus 5.5 | `#285` head pushed | 22 conflicts resolved, both tools tested together, 8/8 green, re-reviews `Yes` | Waiting |
| `Md8de-003-land-fanout-ref-284` | Docs, Fable 5.2 | `#286` head pushed | Docs show Codex and OpenCode as shipped, OpenCode doc parity, 8/8 green, doc review `PASS` | Waiting |
| `Md8de-004-overhaul-leftovers` | Code, Opus 5.5 | `#284` merged | Cursor skill prune, lint engines agree, small fixes, one PR green and reviewed | Waiting |
| `Md8de-005-dotprofile-sync` | Config and docs, Fable 5.2 | Now | Lock gone, tree clean and pushed, old template saved, trimmed template in | Done 2026-12-30T22:55Z, verified, except the archives (RFI d8de-10); resumed after `#286` for the Codex and OpenCode rows |
| `Md8de-006-live-canaries` | Observation and docs, Fable 5.2 | 003 and 005 done; commander runs the install | Live evidence recorded for Codex, OpenCode, Antigravity | Waiting |
| `Md8de-007-retire-worktrees` | Git cleanup, Fable 5.2 | All PRs merged | 14 worktrees removed after proof and copy-out | Waiting |
| `Md8de-008-model-policy-rfcs` | RFC, Fable 5.2 | Now | RFC amendments PR open, green, reviewed: decision, implementation, verification | Running since 2026-12-30T22:10Z |
| `Md8de-009-model-policy-enforcement` | Code, Opus 5.5 | 008 and `#284` merged | Pinned agent types deployed and a guard check shipped, as 008 specifies | Waiting |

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

- **RFI d8de-7: which model for documents that are not RFCs?** TD-1 names code
  and RFCs. Rules, skills, references and plans are neither. Suggest: Fable
  5.2 high, the same as RFCs; that is what the missions use until answered.
- **RFI d8de-8: how should this session get Opus 5.5 delegates?** The pinned
  agent types exist on disk but the running session does not list them.
  Suggest: restart (resume) the Claude Code session so they load; the session
  commander then proves the model with a probe before launching 001. The
  alternative is to run the session itself on Opus 5.5 so code delegates
  inherit it.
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
