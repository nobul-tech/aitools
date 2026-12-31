# RFC 0008: Verification and Quality Pipeline

## Intent

### Purpose

Define how the aitools harness verifies its own output: the check scripts
that run at commit and push, the hooks that check tool calls as they happen,
the observe-then-enforce rollout of those hooks, and CI.

### Scope

Sections 1 to 14 record the verification design as of 2026-03-28 (status
Final). The amendment of 2026-12-30 at the end defines how the subagent model
policy (decision D-DEL16) is verified; the amendment of 2026-12-31 defines the
launch check as built for decision D-DEL17, which replaced D-DEL16. Current
check steps live in the
`scripts/check-*` scripts; current hook modes live in
`.claude/rules/hook-rollout.md`.

### Audience

Agents and maintainers adding or changing a check, a hook or a test suite, and
reviewers checking such a change against the recorded design.

**Status**: Final
**Date**: 2026-03-28
**Author**: Session Commander fbf7decb (with Commander Jose)
**Session**: fbf7decb-9284-466f-a6ec-50abcdca3d62
**Informed by**: 5 check script pairs
(pre-commit/pre-push/post-push/script-compliance/prereq-detection, ~3500 lines
total), check-lib.sh/.ps1, hook-rollout.md rule, smoke-test-pattern.md rule, CI
pipeline (.github/workflows), build prerequisite framework
(Check-BuildPrereqs/diagnose_build_failure in aitools-lib), deploy state
tracking (manifest + shadows), tool-ops-session-audit.sh, RFCs 0001-0007
**Relationship**: Quality assurance layer. Verifies outputs of 0004-v2
(harness), 0005-v2 (session intelligence), 0006 (delegation), 0007
(cross-platform).
**Amended**: 2026-12-30, decision D-DEL16 (subagent model policy): see
"Amendment 2026-12-30" at the end
**Amended**: 2026-12-31, decision D-DEL17 (the launch check as built): see
"Amendment 2026-12-31" at the end

---

## 1. Summary

The verification pipeline is how the harness ensures its own quality. Five check
script pairs (10 scripts) run at lifecycle boundaries — pre-commit, pre-push,
post-push. A script compliance checker verifies setup scripts follow standards.
A prereq detection checker verifies build prerequisite coverage. Hooks enforce
standing orders in real-time. The observe-then-enforce cycle graduates hooks
from logging to blocking. CI validates on 3 platforms.

This is the detection and audit layers of the three-layer governance model (RFC
0004-v2 section 3). Prevention is rules in context. Detection is hooks and check
scripts. Audit is the /audit skill and manual review.

## 2. Check Script Architecture

### The five pairs

| Script pair | When | Steps | Mode |
|------------|------|-------|------|
| check-pre-commit.sh/.ps1 | Before every commit | 19 | --fix available |
| check-pre-push.sh/.ps1 | Before every push | 10 | Read-only |
| check-post-push.sh/.ps1 | After every push | 31 | Extensive mode |
| check-script-compliance.sh/.ps1 | On demand or via post-push step 23 | 12 | Read-only |
| check-prereq-detection.sh/.ps1 | On demand or via post-push | 10 | Read-only |

### Shared infrastructure

**check-lib.sh/.ps1**: Step formatters (PASS/FAIL/WARN/SKIP), counters, check
logging (checks.log + checks.jsonl), config resolution, mtime helper. Sources
aitools-lib.sh (provides platform detection, logging, read_config_key).

**init-logging.sh/.ps1**: Auto-detects caller name, initializes structured
logging before OS guard.

**Bridge pattern**: check_log_init / CheckLogInit overrides aitools-lib logging
vars so lib functions (log, ensure_tool_on_path) write to deploy.log alongside
check output. The double-init (init-logging -> check_log_init) is safe.

### Step result semantics

| Result | Meaning | Counter |
|--------|---------|---------|
| PASS | Check passed | PASS_COUNT |
| FAIL | Check failed — blocks workflow | FAIL_COUNT |
| WARN | Advisory — doesn't block | WARN_COUNT |
| SKIP | Not applicable (no staged files, tool missing) | SKIP_COUNT |

Exit code: FAIL_COUNT > 0 = exit 1. All others = exit 0.

### Logging

Dual output: checks.log (human-readable, timestamped) + checks.jsonl
(machine-readable, structured). Both in AITOOLS_LOG_DIR. Enables automated trend
analysis when consumed by MC (RFC 0002 v2).

## 3. Pre-Commit Checks (19 steps)

| Step | Check | Fix mode |
|------|-------|----------|
| 1 | Git identity (`Jose <jose@nobul.tech>`) | — |
| 2 | Script syntax (.sh via bash -n, .ps1 via ParseFile) | — |
| 3 | Build freshness (scripts/ or shared/ changed -> rebuild) | --fix rebuilds + stages |
| 4 | Line endings (.sh files, no CRLF) | --fix converts |
| 5 | Platform note (remind to include tested: platform) | — |
| 6 | Executable bit (.sh files, 100755 in git index) | --fix sets +x |
| 7 | Install command consistency (verify against tool-registry) | — |
| 8 | Config merge safety (detect blind overwrite patterns) | — |
| 9 | Release notes (non-docs changes need RELEASE_NOTES.md) | — |
| 10 | Deploy drift (deploy/ matches rebuilt output) | — |
| 11 | User repo changes (uncommitted in dotprofile) | — |
| 12 | Template sync (shared/claude-shared.md changed -> update dotprofile) | — |
| 13 | Deploy template logic sync (setup-user-* without build-deploy.sh) | — |
| 14 | Build prerequisite framework (cargo install has prereq checks) | — |
| 15 | Deprecated summary terms (no "unchanged" in write_summary) | — |
| 16 | Capability bypass audit (no direct @reference/*.json in rules/CLAUDE.md) | — |
| 17 | Hook portability audit (no banned patterns in hooks) | — |
| 18 | Python syntax validation (.py via py_compile) | — |
| 19 | Harness DB schema file exists | — |

## 4. Pre-Push Checks (10 steps)

| Step | Check |
|------|-------|
| 1 | Pre-commit passed (reminder) |
| 2 | No scratch/sensitive files in push |
| 3 | Secret scan (password/token/key patterns in diff) |
| 4 | No WIP/fixup/squash commits |
| 5 | Release notes current |
| 6 | Roadmap reflects reality (reminder) |
| 7 | deploy/ matches source (scripts/shared changed -> deploy/ updated) |
| 8 | Commit count (>5 = warn) |
| 9 | Branch hygiene |
| 10 | User repo push (unpushed dotprofile commits) |

## 5. Post-Push Checks (31 steps)

The most comprehensive. Includes the always tier (1-5), extended tier (6-31),
and nested checks (script-compliance, prereq-detection).

| Tier | Steps | Key checks |
|------|-------|-----------|
| Always | 1-5 | Push landed, deploy smoke-test, MCP integrity, CLI version, session archive readiness |
| Extended | 6-14 | Full syntax (all .sh + .ps1), deploy drift audit, source-of-truth consistency, protected files inventory, cross-platform pairing, CLAUDE.md limits, reference link audit, line ending audit |
| Extended | 15-22 | MCP config deploy, roadmap freshness, hook verification + schema validation, untracked file hygiene, config merge audit, CC version-dep review, tool version freshness, logging hygiene |
| Extended | 23-31 | Script standards compliance (nested), summary panel DETAIL support, CLI tools table sync, deploy scripts list sync, build prerequisites installed, deploy state integrity, deployment menu parity, return value coverage, deployment state machine sync |

### Hook schema validation (step 17b)

Catches type mismatches: prompt-type hooks need "prompt" field, command-type
need "command" field. A wrong schema breaks ALL hooks on CC launch. Node-based
JSON validation of ~/.claude/settings.json.

### Tool version freshness (step 21)

Python script reads tool-versions.json, runs each tool's version command,
compares installed vs manifest. Platform-aware (uses platform key for version
lookup). Handles tools that emit warnings before version line.

## 6. The Observe-Then-Enforce Cycle

All PreToolUse hooks go through graduated rollout per .claude/rules/hook-rollout.md:

### Phases

1. **Observe** (1+ week): `MODE="observe"`. Hook logs what it would block but
   exits 0.
2. **Review**: Audit log for false positives. Fix matching logic.
3. **Enforce**: `MODE="enforce"`. Hook blocks violations (exit 2).

### Per-check granularity

standing-order-guard.sh has per-check mode variables:

| Check | Variable | Current state |
|-------|----------|--------------|
| && | MODE_AND | enforce |
| $() | MODE_SUBSHELL | enforce |
| \|\| | MODE_OR | enforce |
| ; | MODE_SEMICOLON | enforce (pwsh/perl exempt) |
| backticks | MODE_BACKTICK | enforce |
| scratch files | MODE_SCRATCH | enforce |

### When to reset to observe

- After adding new rules or patterns
- After changing matching logic
- After CC version upgrades that may change tool input formats

### Pre-deploy verification

Before deploying any hook change:

1. Syntax check: `bash -n shared/hooks/<hook>.sh`
2. Smoke-test: clean input -> exit 0
3. Violation test: known-bad input -> expected exit code
4. `bash -n` alone is NOT sufficient for `set -euo pipefail` hooks — runtime
   test required (I12: stale $MODE reference crashed every call, bash -n passed)

## 7. Build Prerequisite Framework

Two-layer prevention + diagnosis for source builds (cargo install, pip install
with C extensions):

### Layer 1: Preventive (Check-BuildPrereqs / check_build_prereqs)

Called BEFORE the build. Checks known prerequisites per ecosystem. Missing ->
log_error + write_summary ERROR/ACTION, skip the build.

Bash: table-driven in check_build_prereqs() function. Entries: ecosystem, tool
name, check command, known install paths, install instruction.

PowerShell: $script:BuildPrereqs hashtable with Check scriptblocks, KnownPaths
arrays, Install strings.

### Layer 2: Diagnostic (Diagnose-BuildFailure / diagnose_build_failure)

Called AFTER build failure. Scans output for known signatures (NASM not found,
linker not found, cmake not found, etc.). Surfaces specific remedy.

### KnownPaths rule

All hardcoded paths must be empirically verified (RFC 0007 section 6). Verified:
date + version comment. Unverified: marked # UNVERIFIED.

## 8. Deploy State Tracking

Manifest + shadow copies detect whether the user has edited a deployed file
since last deploy.

### How it works

1. On deploy: record content hash in manifest.json, write shadow copy
2. On next deploy: compare existing file hash to manifest hash
3. If match: user didn't edit -> auto-deploy silently (no prompt)
4. If mismatch: user edited -> interactive diff review (deploy_managed_file)

### Storage

- Manifest: ~/.aitools/deploy-state/manifest.json (file key -> {hash, deployedAt})
- Shadows: ~/.aitools/deploy-state/shadows/&lt;key&gt; (full content copy)

### Three-way merge

When user edited AND source changed, shadow serves as common ancestor for git
merge-file (non-agentic 3-way merge). Clean merge -> auto-accept option.
Conflicts -> manual choice or AI merge.

## 9. CI Pipeline

.github/workflows/check.yml: 3 runners (macOS-14, ubuntu-latest, windows-2022).

### What CI validates

- bash -n on all .sh files (scripts/, deploy/, shared/hooks/)
- pwsh ParseFile on all .ps1 files
- py_compile on all .py files
- build-deploy.sh runs without error
- deploy/ matches rebuilt output (no drift)
- Line endings correct (.sh = LF)
- Script pairing (.sh has .ps1 and vice versa)

### What CI does NOT validate

- Functional behavior (hooks don't run against mock input in CI)
- Cross-platform command divergences (caught by hook portability check, not CI)
- Tool version freshness (needs installed tools, not in CI)
- Deploy state integrity (needs ~/.aitools/, not in CI)

### CI gap: functional hook testing

RFC 0007 Phase 2 proposes running hooks with mock input on all 3 CI runners.
This would catch platform-specific runtime failures that syntax checking misses.

## 10. The Smoke Test Pattern

From .claude/rules/smoke-test-pattern.md: when running setup scripts as
functional tests from Claude Code:

1. Redirect output to log file — never parse inline
2. Check exit code
3. Read log only on failure

```bash
# macOS
bash scripts/setup-foo.sh > .scratch/smoke-foo.log 2>&1
echo "exit: $?"

# Windows
pwsh -File scripts/setup-foo.ps1 > .scratch/smoke-foo.log 2>&1
echo "exit: $?"
```

Platform dispatch: pwsh -File for .ps1 on Windows, bash for .sh on macOS.

## 11. Verification Gaps

| Gap | Current state | Impact |
|-----|--------------|--------|
| Schema sync | harness-db-schema.sql and harness-db.py SESSION_SCHEMA/HARNESS_SCHEMA not automatically validated for consistency | Schema drift between spec and runtime |
| Functional hook testing in CI | Only syntax checked | Platform-specific runtime failures undetected |
| KPI verification | tool-ops-session-audit.sh checks 2 hooks; 13 more unverified | Incomplete coverage |
| Skill deployment verification | No check that ~/.claude/skills/ matches shared/skills/ | Stale deployed skills |
| Protected file review automation | Source-of-truth gate is behavioral (agent presents for review) | Depends on agent compliance |
| Incident registry vs session DB | incidents.json and session DB deviations table both track incidents | Dual tracking, possible divergence |

## 12. Phase Plan

### Phase 0: Close verification gaps (1 session)

- Add schema sync check to check-pre-commit (compare .sql and .py schemas)
- Add skill deployment freshness to check-post-push
- Add all hooks to tool-ops-session-audit.sh verification
- **Exit**: Zero unverified hooks, schema always in sync

### Phase 1: Functional hook testing (1-2 sessions)

- Mock input test suite for all 15 hooks
- Run in CI on all 3 platforms
- Cover: clean input (exit 0), violation input (exit 2), edge cases
- **Exit**: Hook portability verified by CI on every push

### Phase 2: Continuous verification (1 session)

- Check script results -> session DB (RFC 0005-v2)
- Check trends in MC (RFC 0002 v2 governance health)
- Alert on regressions (new FAILs in checks that previously PASSed)
- **Exit**: Verification results visible in MC, regressions flagged

## 13. Open Questions

1. **Check frequency**: Post-push runs 31 steps including nested
   script-compliance (12 more steps). Total ~43 steps per push. Is this too
   heavy? Currently takes ~30-60 seconds.
2. **Automated fix expansion**: Pre-commit --fix handles line endings, exec
   bits, and build freshness. Should more steps have auto-fix? Risk: auto-fixing
   masks root causes.
3. **Check script self-testing**: check-script-compliance checks setup scripts,
   but who checks the check scripts? Currently manual review only.
4. **Verification KPIs**: Should check pass/fail rates be shipped to Datadog
   alongside session KPIs? Would enable "is code quality improving?" trends.

## 14. References

### Check scripts

- scripts/check-pre-commit.sh/.ps1 (19 steps)
- scripts/check-pre-push.sh/.ps1 (10 steps)
- scripts/check-post-push.sh/.ps1 (31 steps)
- scripts/check-script-compliance.sh/.ps1 (12 steps)
- scripts/check-prereq-detection.sh/.ps1 (10 steps)
- scripts/check-lib.sh/.ps1 (shared infrastructure)
- scripts/init-logging.sh/.ps1

### Rules

- .claude/rules/hook-rollout.md (observe-then-enforce)
- .claude/rules/smoke-test-pattern.md
- .claude/rules/script-standards.md (what check-script-compliance verifies)

### Hooks (verified by tool-ops-session-audit)

- tool-ops-session-audit.sh (SessionEnd, advisory)
- standing-order-guard.sh (PreToolUse, per-check enforcement state)

### Related RFCs

- 0004-v2: Three-layer governance (this RFC implements detection + audit layers)
- 0005-v2: Session intelligence (check results should feed session DB)
- 0007: Cross-platform (hook portability, CI, platform parity checks)
- 0009 (planned): Tool operations (tool-ops verification specs)

## Amendment 2026-12-30: verifying the subagent model policy (D-DEL16)

Version 1.0 (a version, not a draft: D-DEL5). Written by mission
`Md8de-008-model-policy-rfcs`, session `ee20674a`, on Claude Code 2.1.358
(macOS, Claude Desktop). It adds to this RFC and changes no text of sections 1
to 14.

Sources: the labels D1 to D5 (documentation read on 2026-12-30 with
chrome-devtools) and E1 to E5 (observations of the same day) refer to
`reference/tool-ops-claude-code.md` "Subagent Model and Effort" (items #39
to #43). The terms work type, subagent definition and pinned agent type are
defined in RFC 0006 "Amendment 2026-12-30".

### A.1 Decision

Commander decision D-DEL16 (2026-12-30) fixes the model and effort of Claude
Code delegates by work type and makes the delegating agent responsible for
them. The commander's words and the policy table are in RFC 0006 "Amendment
2026-12-30", A.1; that table holds the one copy of the models and efforts.
This amendment defines how the policy is verified.

### A.2 Implementation

Four layers carry the verification. Layer 1 is detection by a hook. Layers 2
to 4 are duties of the delegating agent, stated in the `/delegate` Claude Code
reference.

| Layer | When | Who | Where it lives | State on 2026-12-30 |
| --- | --- | --- | --- | --- |
| 1. Launch check | Before every `Agent` call | Hook `delegation-duty-guard`, harness `claude-code` | `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`; policy data in its entry of `shared/hooks/hooks-manifest.json` | Not built |
| 2. Transcript check | After the launch, and at hand-back | The delegating agent | `shared/skills/delegate/references/claude-code.md`; commands in `reference/tool-ops-claude-code.md` | Written; run by hand |
| 3. AAR record | At hand-back | The delegate, for its own delegates | `shared/skills/delegate/references/claude-code.md` | Written |
| 4. Hand-back check | When an AAR arrives | The delegating agent, up to the session commander | `shared/skills/delegate/references/claude-code.md` | Written |

`Md8de-009-model-policy-enforcement` builds layer 1 and the
`read-session.py --models` form of layer 2 (A.3.1).

**Updated 2026-12-31 (D-DEL17):** layer 1 is built to the D-DEL17 policy and
the `--models` form is not built; the state is in "Amendment 2026-12-31", B.2.

### A.3 Verification

#### A.3.1 The transcript check

The transcript check is the evidence that a delegate ran on its row's model
and effort.

- **Input**: the delegate's transcript,
  `~/.claude/projects/<project-dir>/<session-id>/subagents/agent-<agentId>.jsonl`
  (`reference/tool-ops-claude-code.md` #31).
- **Pass**: every model ID in the transcript is the row's model ID, and every
  effort level in its API requests is the row's effort. A second model ID
  fails the check, whatever its cause; a delegate can change model during its
  run through a fallback (D1, D2).
- **When**: for a background launch, as soon as the transcript holds an
  assistant message. For a foreground launch (a delegate's own launches block
  until the child returns: #38), when the child returns and before its result
  is used. In both cases again at hand-back, over the whole run.
- **How, today**: the two commands under "How to check a delegate's model and
  effort" in `reference/tool-ops-claude-code.md` (bash and PowerShell).
- **How, target** (not built): one command that prints a JSON object with
  `models` and `efforts`, each a map of value to count, and exits 0.

  macOS / Linux (bash):

  ```bash
  python3 ~/.aitools/bin/read-session.py <transcript> --models
  ```

  Windows (PowerShell):

  ```powershell
  python "$env:USERPROFILE\.aitools\bin\read-session.py" <transcript> --models
  ```

- **Not evidence**: the delegate's `meta.json`. Its `model` and `effort` are
  the parameters as passed, and its `pickedEffortModel` named the launcher's
  model on a delegate that ran on another (E1, #40).
- **A second source for the start of the run**: the launcher's own transcript
  records `toolUseResult.resolvedModel` for each `Agent` call (E1 to E3). It
  does not replace the check at hand-back.

#### A.3.2 The hook check and its mode

**Superseded by D-DEL17 (Amendment 2026-12-31, B.2):** the check was built to
the D-DEL17 policy. The work-type inputs, the prediction table and the codes
`no-work-type`, `wrong-model`, `param-on-pinned` and `no-effort` below were not
built. The text stays as the record of the D-DEL16 design.

Home: a new check, `model-policy`, inside `delegation-duty-guard` (PreToolUse
on capability `subagent`). It is evaluated for harness `claude-code` only.

Inputs (D3, #43): `tool_input.subagent_type`, `tool_input.model` and
`tool_input.prompt` of the `Agent` call; the launcher's own model from the
common `model` field; the work type from `work type: <id>` in the prompt, else
from `work_type:` in the mission brief the guard already reads. These fields
are documented and were not observed. The documentation lists no `effort`
field in the `tool_input` of an `Agent` call (D3); the `effort` parameter is
seen in the call's input in the launcher's transcript (E1 to E3), and whether
the hook input carries it is not established. So the implementing mission
first captures one real payload and records it under #43, and it builds the
two effort findings below only if the payload carries `tool_input.effort`.

Policy data: `config.model_policy` of the hook's manifest entry holds, per
work type, the model ID, the effort and the pinned agent type of the policy
table. A test fails when the two differ (A.3.5, T2).

The check predicts the delegate's model from the call:

| Launch | Predicted model |
| --- | --- |
| A pinned agent type, no `model` | The type's model |
| Any type, `model: "fable"` | The model the `fable` alias names (D2), held beside the policy data |
| Any type, any other `model` value | Treated as not the row's model: an alias cannot name a version (#39), and RFC 0006 A.2.3 forbids `model: "opus"` for `code` work whatever the launcher runs on |
| Another type, no `model` | The launcher's model; unknown when the input has no `model` field |

It adds one advisory line per finding to the launcher's context
(`additionalContext`) and stays silent when it finds none:

| Code | Finding | The line tells the launcher to |
| --- | --- | --- |
| `no-work-type` | Neither the prompt nor the brief states a work type | State `work type: <id>` |
| `wrong-model` | The row sets a model and the predicted model is another one, or unknown | Launch the row's pinned agent type with no `model` |
| `param-on-pinned` | A pinned agent type is launched with a `model` parameter, or with an `effort` parameter where the payload carries one | Drop the parameter |
| `no-effort` (only where the payload carries `tool_input.effort`) | The row sets an effort, the type is not pinned, and `tool_input.effort` is not the row's effort | Pass the row's effort, or launch the pinned agent type |

Work type `other` gets no advisory. The existing `delegation` telemetry event
(`src: "ddg"`) gains `d.model_policy` with `work_type`, `subagent_type`,
`model_param`, `effort_param`, `launcher_model`, `predicted`, `required` and
`result` (`ok`, `n/a` or the codes above).

Mode: `observe`. The check exits 0, only adds context and never blocks, like
the rest of `delegation-duty-guard` on Claude Code
(`.claude/rules/hook-rollout.md`: a new check starts in observe). Promotion to
`enforce`, which would deny a `wrong-model` launch, needs that rule's 1+ week
checklist and the commander's order; it is not part of this amendment.

Limit: the check predicts from the call and does not see the model the
delegate started on. A PostToolUse check of `Agent` could read
`tool_response.resolvedModel` (D3). It would need the Claude Code adapter to
register PostToolUse for `Agent`, which it limits to `Write|Edit` today
(`_POST_TOOL_USE_ALLOWED_TOKENS` in
`shared/hooks/ait_hooks/adapters/claude_code.py`), and it is not scheduled.
Until then the transcript check is the only check of the actual model.

#### A.3.3 The AAR field

**Partly superseded by D-DEL17 (B.1):** `work_type` is dropped; the other
fields stand.

In Claude Code, each entry of `transcript_spot_checks` in an AAR (one entry
per delegate the author launched) also carries:

- `work_type`: the row
- `launch`: the agent type, and any `model` or `effort` parameter passed
- `models`: the model IDs the transcript check found, with counts
- `efforts`: the effort levels it found
- `model_check`: `pass`, `fail` (with the cause and what was redone) or `not
  run` (with the reason)

An author that launched no delegate writes `none`. An author does not report
its own model: its delegating agent checks it (A.3.4).

#### A.3.4 What the delegating agent does on a mismatch

**Partly superseded by D-DEL17 (B.1):** step 4 relaunches with
`general-purpose`, `model: "opus"` and `effort: "high"` (RFC 0006 B.2), not
through A.2.3 and A.2.4; in step 5 the usual cure is that the commander sets
`ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5` and restarts the session, not
that definitions load. Steps 1 to 3, 6 and 7 stand.

Every delegating agent runs the transcript check on a delegate when its AAR
arrives, and on one of that delegate's own delegates as a spot check. The
session commander is the last in the chain and does the same for every
level-1 mission. On a failed check, at launch or at hand-back:

1. **Stop** the delegate if it still runs: tell it to stop with `SendMessage`;
   the main session may `TaskStop` a level-1 delegate
   (`reference/tool-ops-claude-code.md` #32).
2. **Do not use its output as a deliverable.** It has the standing of any
   unverified delegate result: a lead. A review verdict from a mismatched
   reviewer does not count toward a merge gate.
3. **Find the cause** in the launch record: the parameters of the `Agent`
   call, `resolvedModel`, whether the pinned agent type was loaded, a fallback
   warning at the top of the delegate's report (D1), the environment switches
   of E5.
4. **Relaunch** on the row's model (RFC 0006 amendment, A.2.3 and A.2.4).
   When no compliant launch exists, report `MODEL_BLOCKED: <mission> ran on
   <model>, needs <model>` to the delegating agent at once (D-DEL9).
5. **The session commander**, on a `MODEL_BLOCKED` it cannot cure by
   relaunching, holds the work that depends on it and raises an RFI with a
   suggested action: usually that the commander restart the session so the
   definitions load, or run the session on the row's model. It never lowers
   the requirement on its own.
6. **Record** a deviation in the AAR (`cause: model mismatch`): the delegate,
   the required and the actual model and effort, the cause, what was redone.
7. **When the cause is the harness** (an alias moved, a definition is missing
   or wrong, an environment switch is set), file it through `/incident` and
   correct items #39 to #42 of `reference/tool-ops-claude-code.md`.

#### A.3.5 Tests

**Superseded by D-DEL17 (Amendment 2026-12-31, B.3):** T1 to T3, T6 and T8
are dropped or not built, T4 and T5 are replaced by the tests of B.3, and T7 by
observations F1 and F2 (RFC 0006 B.2 lists each item).

The implementing mission writes each test first and shows it failing.

| # | Test | What it proves |
| --- | --- | --- |
| T1 | Definition lint: every file under `shared/subagents/` has exactly the four frontmatter fields of RFC 0006 A.2.2, with a full model ID, not an alias | A definition cannot ship with an alias or an extra field |
| T2 | Policy drift: the model, effort and agent type of each row are equal in the RFC 0006 policy table, the definitions and the hook's `config.model_policy`, and the work types and agent types of the launch recipe's list (`shared/skills/delegate/references/claude-code.md`) equal the table's | A change of one row cannot be applied in one place only |
| T3 | Deployment under an isolated `HOME`, the `.sh` suite on macOS and Linux and the `.ps1` suite on Windows: after `deploy-harness` and `setup-user-claude`, `~/.claude/agents/` holds both definitions, equal to their sources; a file the harness did not deploy is kept; a retired definition is backed up and removed; nothing is created under `~/.agents/`, `~/.cursor/`, `~/.grok/` or `~/.gemini/` | The delivery path of the RFC 0004 v3 amendment, and that the harness writes into no other harness's directory. It does not show that no other harness reads `~/.claude/agents/` (T8) |
| T4 | Hook unit tests: a pinned launch with a matching work type gives no context; `model: "opus"` with `work type: code` gives `wrong-model`; `general-purpose` with `work type: code` and a launcher that is not on Opus 5.5 gives `wrong-model`; a pinned type with a `model` parameter gives `param-on-pinned`; a `work type: other` probe gives no context; a prompt with no work type gives `no-work-type`; another harness gives no `model_policy` output | A.3.2, with its negative controls |
| T5 | The pre-deploy smoke tests of `.claude/rules/hook-rollout.md` through `dispatch.py`, with a compliant and a violating `Agent` input: exit 0 for both, advisory JSON for the second only | The check never blocks |
| T6 | `read-session.py --models` on fixture transcripts: one model, two models, no assistant message | The target form of A.3.1 |
| T7 | Live probe, by the session commander, after the definitions are deployed, the interim project copies removed and the session restarted: a `code-delegate` and an `rfc-delegate` launched from the main session, and a `code-delegate` launched from inside an `rfc-delegate`; each passes the transcript check | D-DEL16 holds end to end; it settles most "Not established" items of `reference/tool-ops-claude-code.md` |
| T8 | Observation, not an automated test: with a definition present in `~/.claude/agents/`, open the Cursor / Grok Build editor and the Grok Build terminal UI and record whether each lists the pinned types and what it does with them | What D5 means on this machine, for RFI e2e0-1 (RFC 0006 amendment, A.2.7) |

## Amendment 2026-12-31: the launch check for decision D-DEL17

Version 1.0 (a version, not a draft: D-DEL5). Written by mission
`Md8de-009-model-policy-enforcement`, session `ee20674a`, on Claude Code
2.1.358 (macOS, Claude Desktop). It changes no text of sections 1 to 14; the
superseded parts of "Amendment 2026-12-30" are marked in place.

Sources: D1 to D8, E1 to E5 and F1 to F3 refer to
`reference/tool-ops-claude-code.md` "Subagent Model and Effort"
(items #39 to #44).

### B.1 Decision

Commander decision D-DEL17 (2026-12-31) replaces D-DEL16: every Claude Code
delegate runs on Opus 5.5 at high effort and is launched as `general-purpose`
with `model: "opus"` and `effort: "high"`; the alias means Opus 5.5 because
the user settings set `ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5`. The
commander's words and the policy are in RFC 0006 "Amendment 2026-12-31", B.1.
This amendment defines how the policy is verified.

### B.2 Implementation

The four layers of A.2 stand, with layer 1 built to D-DEL17:

| Layer | State on 2026-12-31 |
| --- | --- |
| 1. Launch check (`delegation-duty-guard`, `model-policy`) | Built: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` `check_model_policy()`; policy data in `config.model_policy` of the guard's entry in `shared/hooks/hooks-manifest.json` |
| 2. Transcript check | Written; run by the delegating agent with the commands of `reference/tool-ops-claude-code.md` |
| 3. AAR record | Written: `shared/skills/delegate/references/claude-code.md` |
| 4. Hand-back check | Written: same file |

The launch check:

- **Where it runs**: harness `claude-code`, native tools `Agent` and `Task`.
  It skips other harnesses, a Grok Build `spawn_subagent` that arrives
  through the Claude Code compatibility path, and a Cursor `Task` launch on
  that path (marked by a non-empty `CURSOR_PLUGIN_ROOT`, `CURSOR_VERSION` or
  `CURSOR_PROJECT_DIR`, the signals `ait_hooks.dedup` uses): neither is a
  Claude Code launch.
- **Inputs**: `tool_input.model`, `tool_input.subagent_type` (else the event's
  agent type), `tool_input.effort` where the input carries it (item #43: not
  established that it does), and `ANTHROPIC_DEFAULT_OPUS_MODEL` read with
  `os.environ` from the hook's own environment. A hook process inherits
  Claude Code's environment (D7), and the settings `env` reaches every
  subprocess (D6). It reads no transcript and calls no network service.
- **Policy data** (`config.model_policy`): `rule` `D-DEL17`, `harnesses`
  `["claude-code"]`, `model` `opus`, `effort` `high`, `alias_env`
  `ANTHROPIC_DEFAULT_OPUS_MODEL`, `alias_model` `claude-opus-5-5`,
  `superseded_types` `["code-delegate", "rfc-delegate"]`. With no
  `model_policy`, the check does nothing.
- **Findings**, one advisory line each, starting `model policy (D-DEL17):`,
  with no file path, saying what to do (for the two `alias-` codes: report
  it, do not change the user settings):

  | Code | Finding |
  | --- | --- |
  | `no-model` | No `model` parameter |
  | `other-model` | A `model` other than `opus` (compared without case) |
  | `superseded-type` | Agent type `code-delegate` or `rfc-delegate` |
  | `other-effort` | An `effort` other than `high`, only when the input carries `effort` |
  | `alias-unset` | `ANTHROPIC_DEFAULT_OPUS_MODEL` unset or empty: the alias runs the newest Opus |
  | `alias-other` | The variable set to another value |

- **Silence**: a compliant launch adds no line, so a 10/10 prompt stays
  silent (quiet-on-pass, #271).
- **Telemetry**: the `delegation` event (`src: "ddg"`) gains
  `d.model_policy` with `result` (`ok` or the codes), `model`, `effort`,
  `subagent_type` and `alias`, on Claude Code only.
- **Mode**: `observe` on every harness in the manifest. A model finding never
  changes the verdict to deny, in any mode; a duty-element gap in `enforce`
  still denies as before, with the model lines in its reason. Promotion is
  not part of this amendment: a deny on a model finding would need the 1+
  week checklist of `.claude/rules/hook-rollout.md` and the commander's order.
- **Limit**: it checks the call and the variable, not the model the delegate
  ran on; the transcript check (layer 2) stays the proof.

The verification case of the tool-ops registry (RFC 0009 "Amendment
2026-12-31", B.2) runs the check end to end in every session-end audit.

### B.3 Verification

Tests, written first and seen failing (mission AAR of `M93d4-001`):

- `tests/hooks/test-ait-hooks-guards.py` class
  `DelegationDutyGuardModelPolicyTests`: a compliant launch is silent and
  logs `ok`; no `model`, an empty `model`, `fable` and `sonnet` give one named
  advisory each; `code-delegate` and `rfc-delegate` with and without `model`;
  `effort: "medium"` gives `other-effort` and an absent `effort` gives none;
  the variable unset, empty and `claude-opus-5-6`; all findings at once carry
  no file path; Antigravity, Codex, the Grok compatibility path and a Cursor
  `Task` on the Claude Code compatibility path get no line and no telemetry;
  the `alias-unset` line asks for a report, not a settings change; no or
  malformed policy data gives no finding; `enforce` mode never blocks on a
  model finding; the no-prompt path still reports it; end to end through
  `dispatch.py` with the telemetry shape.
- `tests/hooks/test-delegation-duty-guard.sh`, `test-hooks-smoke.sh` and
  `test-ait-hooks-lifecycle.py`: their Claude Code `Agent` payloads and probe
  environment follow D-DEL17, so they test the rest of the guard unchanged.
- Pre-deploy smoke through `dispatch.py` (`.claude/rules/hook-rollout.md`): a
  compliant `Agent` input exits 0 with empty stdout and stderr; a violating
  one exits 0 with `hookSpecificOutput.additionalContext` naming D-DEL17. The
  Claude Code adapter also mirrors observe context on stderr, which Claude
  never sees on exit 0 (item #34).
- Live: observations F1 and F2 (`reference/tool-ops-claude-code.md`) pass the
  transcript check.
