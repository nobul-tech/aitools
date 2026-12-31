# User-Scope Harness Overhaul & Multi-Harness Readiness Plan

## Intent

### Purpose

Serve as the single live governing orchestration plan and mobile status board
for Session `7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd`, sequencing all parallel
tracks, file ownership boundaries, interfaces, verification gates, and v1
mission briefs across Waves 0–4.

### Scope

User-scope artifacts, hook engine, deployment fan-out, skills, deployed
reference map, RFC-0017 hardening, and `/tool-eval` -> `/tool-adopt` for
`codex`, `opencode`, and `markdownlint-cli2` (plus the parallel all-tool
upgrades plan `Me7bd-007`). Excludes unrelated repo-scope `.claude/rules/`
refactoring in `aitools` or other repos, and excludes `viewsesh`-only ceremony
(42-RFC EARS traceability, `RFC-0007` commit attestation, N×M per-hook shims).

### Audience

Commander Jose (tracking live progress on mobile and reviewing Draft/ready
PRs), Session Commander `7fa57ea1-3`, and every Wave 0–4 implementation and
review delegate.

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> `superpowers:subagent-driven-development` (adapted per `aitools` D-DEL6
> precedence) to execute this plan mission-by-mission across isolated git
> worktrees. Steps use checkbox (`- [ ]`) syntax for live tracking. Every
> mission and nested delegate MUST apply the **Recursive Quality & Verification
> Contract** below verbatim.

**Goal:** Overhaul `aitools`'s user-scope rules, hooks, skills, and
multi-harness deployment (`#269`, `#270`, `#271`, `#268`, `#259`, `#261`, full
Agent Relay Channel retirement, `aitools-bootstrap.md` retirement, `viewsesh`
RFC-0017 & OpenCode V2 TypeScript-plugin hook architecture, and all-tool
upgrade planning) so every user-scope artifact is lean, repo-neutral,
double-load-free, and ready for `/tool-eval` + `/tool-adopt` on `codex`,
`opencode`, and `markdownlint-cli2`.

**Architecture:** Compress and retire bloated user-scope rules (`69.5 KB` ->
`23.7–24.9 KB` across 6 strictly Always-On files with zero `paths:` rules) so
Antigravity natively auto-loads user rules + `AGENTS.md` (`9.4k–11.8k` tokens,
41–53% under its 20k budget) and retires `aitools-bootstrap.md` completely.
Collapse skill fan-out to two roots (`~/.claude/skills/` + universal
`~/.agents/skills/`), disable Cursor compat in `~/.grok/config.toml`, retire
Agent Relay Channel completely, harden the Python hook engine (Codex-aware
`standing-order-guard`, 10-element quiet-on-pass `delegation-duty-guard` +
brief auditor, deterministic `partial-read-guard`, `drain_pending_context`
dedup, symlink-aware path walker, RFC-0017 pre-emission validation), and extend
`register-hooks.py` with a `plugin-ts` async bridge for OpenCode V2's
in-process TypeScript plugin daemon.

**Tech Stack:** Python 3.10+ stdlib (`ait_hooks`, `register-hooks.py`,
`check-markdown.py`, `check-rule-metadata.py`), Bash 3.2+ & PowerShell 7+
paired setup/deploy scripts, TypeScript (`@opencode/plugin` thin async V2
shim), and 3-OS GitHub Actions CI (macOS, Linux, Windows).

**Spec & Forensic Evidence Base:** Session
`7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd` audits (`Me7bd-001` through `Me7bd-006`
under `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/`), GitHub issues
`#270`, `#269`, `#271`, `#268`, `#259`, `#261`, `#208`, `viewsesh`
`rfcs/0017-harness-engineering.md` + `FIG-0017-04` + issues `#424`–`#461`, and
Commander Jose's 2026-12-29 rulings.

---

## Live Mission & Wave Status Dashboard

*Updated automatically by Session Commander `7fa57ea1-3` on every mission
launch, PR creation, blocker, review verdict, and wave transition.*

- **Plan Version:** `v1.25` | **Last Updated:** `2026-12-30T22:15:00Z`
- **Active Phase:** **TAKEN OVER by Claude Code session `ee20674a` (sid4
  `d8de`).** 11 of 14 PRs are merged on `main` (`9a1cf7b7`; `#283` merged
  2026-12-30T22:03Z). `#284`, `#285` and `#286` are open and reviewed. Current
  status, landing order, missions and decisions live in
  `plans/user-scope-harness-overhaul/takeover-plan.md`; this dashboard is
  frozen at the takeover and the Wave 0-4 specifications below stay as the
  record.
- **Mirror Path (Git Carry-Forward):**
  `plans/user-scope-harness-overhaul/implementation-plan.md` (committed direct
  to `main` per `CLAUDE.md` Channel exception once `md-lint` + `doc-reviewer`
  pass). Note: `.scratch/session-7fa57ea1-.../` brief links below are
  machine-local session artifacts on the authoring host (`aitools-workspace.md`).

| Wave | Mission ID | Track / Deliverable | Status | Branch / PR | CI | Notes / Gate |
| --- | --- | --- | --- | --- | --- | --- |
| **W0** | `Me7bd-007` | All-tool `aitools install` upgrades plan + Incident `#187` (`#275` / PR `#276`) | `[x]` Merged | `plans/all-tool-upgrades/implementation-plan.md` + PR `#276` | **8/8 GREEN** | Promoted to `main`; `GH #275` + PR `#276` merged (`f50bec2b`) |
| **W0** | `Me7bd-008` | Rearchitect `standing_order_guard.py` (Codex-aware + quote-aware + `package-runner`) | `[x]` Merged | `feat/Me7bd-008-standing-order-guard-rearch` (PR `#272`) | **8/8 GREEN** (`275/275` steps) | Merged (`c0dd84f1`); Option A + `pwsh` backtick; `0/752` FPs |
| **W1** | `Me7bd-009` | `scripts/check-markdown.py` + `check-rule-metadata.py` + CI/check hygiene | `[x]` Merged | `feat/Me7bd-009-md-lint-and-ci-hygiene` (PR `#273`) | **8/8 GREEN** (`284/284` steps) | Merged (`e3abf8ac`); `check-markdown.py` now LIVE on `main` |
| **W1** | `Me7bd-010` | User-scope rules trim (`#261` Opt 3) + retire `aitool-continue` + relocate `tool-adopt` + wide path audit | `[x]` Merged | `feature/Me7bd-010-trim-user-rules-scrub-skills` (PR `#278`) | **8/8 GREEN** | Merged (`5287ab09`); `69.5 KB -> 25.2 KB`; `0` leaks (`39` files) |
| **W1** | `Me7bd-011` | Hooks `#269`+`#270`+`#271` (`delegation_scorer`, `partial_read_guard`, dedup, symlink walker) | `[x]` Merged | `feat/Me7bd-011-hooks-delegation-partial-read` (PR `#277`) | **8/8 GREEN** (`284/284` steps) | Merged (`82a12c37` -> `5a27c94d`); 0-conflict rebase, 1st-try CI |
| **W1** | `Me7bd-012` | Parallel `/tool-eval` (Phase 1–2) for `codex`, `opencode`, `markdownlint-cli2` | `[x]` Merged | `docs/Me7bd-012-eval-codex-opencode-mdlint` (PR `#274`) | **8/8 GREEN** | Merged (`3b9dbabf`); Phase 2 RFIs `24`–`26` APPROVED |
| **W2** | `Me7bd-013` | Retire Agent Relay + `aitools-bootstrap.md` + 5-harness user fan-out + P-2 `cursor-cloud` | `[x]` Merged | `feature/Me7bd-013-retire-relay-bootstrap-fanout` (PR `#282`) | **8/8 GREEN** | Merged (`2dd2ac23` -> `c01ec34a`); `99/99` FO-0; 1st-try rebase CI |
| **W2** | `Me7bd-014` | Update `/delegate`, `/planning`, `#270`/`#269`/`#268`/`#259` + relocate `aitools-repo.md` + wide path audit | `[x]` Merged | `docs/Me7bd-014-delegate-planning-270-259` (PR `#279`) | **8/8 GREEN** | Merged (`02857f27`); `18.5 KB`/`18.7 KB`; `.claude/skills/delegate-dev/` |
| **W2** | `Me7bd-015` | Author deployed ASCII-art `reference/deploy-harness-fanout.md` | `[/]` PR `#284` open, reviewed | `docs/Me7bd-015-deploy-harness-fanout-ref` (PR `#284`) | **8/8 GREEN** | Lands last; see `takeover-plan.md` mission `Md8de-003` |
| **W3** | `Me7bd-016` | RFC-0017 `FIG-0017-11` 5-step pre-emission validation + PII-stripped logging (`durationMs`) | `[x]` Merged | `feature/Me7bd-016-rfc17-pre-emission-logging` (PR `#281`) | **8/8 GREEN** | Merged (`4464183d`); R5 review PASS; `0.048 ms` p50 (~42x under cap) |
| **W3** | `Me7bd-017` | RFC-0017 generated `reference/harness-matrix.md` + `FIG-0017-04` template + CI hygiene | `[x]` Merged | `feature/Me7bd-017-rfc17-matrix-ci-hygiene` (PR `#283`) | **8/8 GREEN** | Merged (`16084ebb` -> `9a1cf7b7`) by session `ee20674a` on commander order |
| **W4** | `Me7bd-018` | `/tool-adopt codex` + `setup-user-codex` + 4 `CodexAdapter` fixes + `tool-ops-codex.md` | `[/]` PR `#285` open, reviewed | `feature/Me7bd-018-adopt-codex` (PR `#285`) | 7/8 (macOS never ran) | Needs `main` merged in and one test fix; see `takeover-plan.md` mission `Md8de-001` |
| **W4** | `Me7bd-019` | `/tool-adopt opencode` + `setup-user-opencode` + OpenCode V2 async `plugin-ts` bridge | `[/]` PR `#286` open, reviewed | `feature/Me7bd-019-adopt-opencode` (PR `#286`) | **8/8 GREEN** | 22 conflicts with `#285` to resolve; see `takeover-plan.md` mission `Md8de-002` |
| **W4** | `Me7bd-020` | `/tool-adopt markdownlint-cli2` + `.markdownlint-cli2.jsonc` (`--engine auto`) | `[x]` Merged | `feature/Me7bd-020-adopt-markdownlint-cli2` (PR `#280`) | **8/8 GREEN** | Merged (`d68976d3` -> `0d8b254b`); `125` sh + Win ps1 + `64` py tests |

---

## Plain-English Architecture Guide ("For Mere Mortals")

### 1. Where User-Scope Files Go Across All 5 Harnesses

Every harness reads user-scope settings from different folders. Our audit of
official live docs and upstream source code proved one huge simplification:
**`~/.agents/skills/` is read natively by 4 of 5 harnesses (Antigravity,
Codex, OpenCode V2, and the Cursor/Grok family — Cursor IDE, Legacy CLI, and
Grok Build 2.x)** — only Claude Code refuses it. On the flip side, **zero
harnesses read `~/.agents/rules/` or `~/.agents/AGENTS.md` globally**, so
global rules and instructions still go into each harness's own config
directory.

```text
  aitools shared/ + dotprofile profile.json
                    |
                    v  deploy-harness.{sh,ps1}
            ~/.aitools/ (single staged hub)
   +------------+------------+--------------+-------------+
   | rules/ (6) | skills/    | instructions | hooks/      |
   | Always-On  | (21 flat)  | USER.md      | dispatch.py |
   +-----+------+-----+------+------+-------+------+------+
         |            |             |              |
         v            v             v              v
  +--------------------------------------------------------------+
  | 1. ~/.claude/          CLAUDE.md, rules/, skills/, settings  |
  | 2. ~/.agents/          skills/ ONLY (shared by 4 harnesses)  |
  | 3. ~/.gemini/config/   AGENTS.md, rules/ (always_on),        |
  |                        skills.json (exclude), hooks.json     |
  | 4. ~/.cursor/          rules/*.mdc, hooks.json, mcp.json     |
  | 5. ~/.grok/            config.toml (compat.cursor.* = false) |
  | 6. ~/.codex/           AGENTS.md (inlined), config.toml,     |
  |                        hooks.json (NO ~/.codex/skills/!)     |
  | 7. ~/.config/opencode/ AGENTS.md, opencode.json,             |
  |                        plugins/aitools/ (NO ~/.opencode/!)   |
  +--------------------------------------------------------------+

  FORBIDDEN GLOBAL PATHS (cause double-loads or silent bugs):
  X ~/.agents/rules/ or ~/.agents/AGENTS.md   (ignored by 5/5)
  X ~/.codex/skills/                          (doubles Codex UI)
  X ~/.opencode/                              (shadows repos!)
  X ~/.cursor/AGENTS.md                       (retired relay!)
  X ~/AGENTS.md, ~/CLAUDE.md, ~/GEMINI.md     (ancestor walk!)
```

### 2. Why `aitools-bootstrap.md` Can Retire Completely

Antigravity previously needed the `<2 KB` `aitools-bootstrap.md` pointer rule
only because our untrimmed rules + `CLAUDE.md` totaled **88.5 KB (~22–25k
tokens)**, overflowing Antigravity's **20,000-token `defaultRulesBudget`**.
Once Wave 1 trims our 6 Always-On rules (even leaving `prompt-turn.md`
untouched at 18.4 KB!) + dedupes `AGENTS.md`, the entire set shrinks to
**37.7–41.3 KB (~9.4k–11.8k tokens)** — leaving **41–53% of Antigravity's
budget free** for repo rules, with every file >5 KB under the 24 KB per-file
cap. Antigravity natively injects `<user_rules>` on Turn 0, after `/compact`,
and into `self`/`research`/`run_workflow` subagents, permanently ending
Turn-1 bootstrap reads and post-compaction re-read storms.

### 3. How `partial_read_guard.py` Works (Plain-English Explanation)

When Antigravity reads a large file with `read_file`, it stops early at **800
lines or 46,080 bytes** and prints a header like `Partial read ... truncated
at the 46080-byte limit` or `Showing lines 1-800 of 1200`. Sometimes an agent
forgets to read the rest of a critical file (like a skill or rule) and acts on
half the document.

There are two subtle catches we found across harnesses:

1. **Antigravity does not pass the file's text output into `PostToolUse`
   hooks** — the hook only receives the tool arguments (`Path`, `StartLine`,
   `EndLine`, `ByteOffset`). So on Antigravity, `partial_read_guard.py` checks
   the file on disk itself: if the agent read a mandatory/full file without
   asking for a small targeted line slice, and the file is bigger than `800`
   lines or `46,080` bytes, the guard knows the read was cut short.
2. **We should NOT nag on intentional small slices or on the very first read
   before the agent has a chance to continue.** So the guard keeps a tiny
   per-session notebook in `ait_hooks/state.py`:
   - If the agent reads bytes `0..46080` of `SKILL.md` and immediately reads
     `ByteOffset=46080` on the next call, the guard clears that entry — **zero
     noise**.
   - If the agent moves on to a *different* file (or finishes reading without
     continuing a truncated mandatory file), the guard logs a quiet
     observe-mode reminder naming the exact path and byte/line offset still
     unread.
   - On harnesses that *do* pass `tool_response` (`cursor`, `grok-tui`,
     `gemini-cli`, and future `opencode`), it reads the truncation marker
     directly from `tool_response`.
   - On Claude Code, `ClaudeCodeAdapter` intentionally blocks `PostToolUse` on
     `Read` for speed (`plans/harness-agnostic-hooks/` Review Focus #6, locked
     in `tests/hooks/test-ait-hooks-adapters.py`), and Codex has no `file_read`
     tool, so the hook registers only on `["antigravity", "cursor", "grok-tui",
     "gemini-cli"]` (plus `opencode` in Wave 4).

### 4. How OpenCode V2 Hooks Bridge to `aitools` Python Evaluators

OpenCode V2 (`2.6.7`) dropped V1's plugin format and does **not** run
stdin/stdout JSON command hooks. Instead, plugins are TypeScript modules loaded
inside OpenCode's persistent shared background daemon
(`opencode-cli serve --service`). To avoid writing and maintaining two copies
of every hook (Python + TypeScript), `register-hooks.py` gains a `plugin-ts`
registration mode that deploys one thin generated TypeScript file
(`~/.config/opencode/plugins/aitools/index.ts`). That shim pre-filters by tool
name in TypeScript (0 ms on unmatched calls), spawns
`dispatch.py --harness opencode` **asynchronously** (never `spawnSync`, which
would freeze every concurrent OpenCode session), blocks via `throw new Error`
when Python says `deny`, and injects observe-mode context via an in-memory
per-session queue drained in `ctx.session.hook("context")`.

---

## Global Constraints

1. **User-scope focus & deployed-path invariant (Commander RFI 19):**
   User-scope `shared/` artifacts and fan-out scripts contain zero `aitools`
   repo-relative harness paths (`reference/`, `.claude/rules/`, `scripts/`,
   `shared/hooks/`). Skills cite their own `references/<file>.md`
   skill-relatively (rooted at the skill dir); deployed artifacts citing
   `reference/*.md` use the single deployed store (`~/.aitools/reference/`,
   `%USERPROFILE%\.aitools\reference\` on Windows — never fanned out 5x; future
   plugins may use native plugin paths). Keep a single generic
   overridable-default clause (`#259`: repo contract overrides user defaults).
2. **Zero real-`HOME` mutations by agents:** Never run `aitools`,
   `aitools install`, `setup-user-*`, `deploy-harness`, or `build-deploy.sh`
   against real `HOME`. Always test under isolated temp `HOME` in worktree
   scratch.
3. **Zero `npx` / `bunx` / `npm exec`:** All CLI checks use globally managed
   tools (`python3`/`python`, `node`, `bash`, `pwsh`, `gh`, `jq`).
4. **3-OS parity & FO-0 CI rule:** Every new `scripts/*.sh` has a `.ps1` twin
   (except approved Python 3.10+ stdlib cross-platform checks under RFI
   `fa81-16`), Bash 3.2 compatible, `chmod +x`, OS-guarded, and every new test
   suite (`tests/**/test-*.sh`, `.ps1`, `.py`) is wired into
   `.github/workflows/check.yml`.
5. **Single-line `deploy_scripts` invariant:** `scripts/aitools` and
   `scripts/aitools.ps1` MUST keep `deploy_scripts` / `$deployScripts` on one
   single line for self-reload parsing.
6. **Hard size caps:** `shared/skills/*/SKILL.md < 20,000 B`
   (`tests/skills/test-skill-size.sh`), every Antigravity rule/skill
   `< 24,000 B`, Antigravity aggregate user rules + `AGENTS.md <= 12,000`
   tokens, `CLAUDE.md < 200` lines.
7. **Terminology & Precedence (`D-DEL6`):** Use **`precedence levels`** (never
   `"tiers"`) with combined Level 2 (`2. The delegating agent's instructions,
   delegation prompt, and mission brief — newest first.`).
8. **Governed data access:** Access governed registries strictly through their
   skills (`/tool-registry`, `/tool-ops`, `/glossary`, `/incident`) — never
   hardcode governed registry file paths in docs or plans.
9. **Antigravity commits & PRs:** Omit `Co-Authored-By:` (RFI `1d6c-4`). Commit
   via `git commit -F <worktree-scratch>/commit-msg.txt`. PRs target `main`
   (never stacked). Reviews post via `gh pr comment --body-file` (never
   `--approve`/`--request-changes`).
10. **Worktree ownership & rebase coordination:** Every code/doc PR mission
    works in its own git worktree under `.scratch/worktrees/<short-name>` off
    `origin/main`, owns disjoint feature modules, and rebases cleanly before
    merge where a shared manifest or test file is explicitly coordinated (such
    as `Me7bd-008` + `Me7bd-011` on `shared/hooks/hooks-manifest.json` and
    `tests/hooks/test-ait-hooks-guards.py`, or Wave 4 on `aitools-install`).

### Recursive Quality & Verification Contract (Pass Down Verbatim)

Applies to this session, every v1 mission, and every nested delegate. Under
D-DEL6, `aitools` rules, `/delegate`, `/scratch`, USO standing orders, and
Antigravity `send_message` hand-back win every conflict with Superpowers.

- **(a) Required Superpowers Skills by Task Type
  (`~/repos/superpowers/skills/`):**
  - **Skills, rules, reference docs, plans:** Read `writing-skills/SKILL.md` +
    `writing-skills/references/{discovery,bulletproofing}.md` (and
    `writing-plans/SKILL.md` for plans), plus `aitools`
    `shared/skills/intent-writing/SKILL.md` + `references/shape.md`. Enforce:
    `"Use when..."` triggers-only skill `description`, positive recipes for
    shaping vs rationalization tables for discipline, heading-shape `Intent`
    (`Purpose`/`Scope`/`Audience`), and dual bash + PowerShell CLI examples.
  - **Python, shell, or hook code:** Read `test-driven-development/SKILL.md`.
    Iron Law: watch a failing test (RED) before production code, write minimal
    passing code (GREEN), run affected project suites + `check-pre-commit` /
    `check-pre-push`, and record verbatim RED + GREEN evidence in the AAR/PR.
  - **Multi-task orchestration:** Read `subagent-driven-development/SKILL.md`.
    Adapt per D-DEL6: write `/delegate` briefs/ledgers in
    `.scratch/session-<id>/` (never delete scratch), keep `Model: "inherit"` in
    Antigravity, follow `subagent-first.md` (leaf tasks/reviewers do not spawn
    sub-delegates), and hand back complete `/delegate` AARs via `send_message`.
  - **Code or PR review:** Read `requesting-code-review/SKILL.md` +
    `code-reviewer.md`. Post PR reviews via `gh pr comment --body-file` (never
    `gh pr review --approve` / `--request-changes`).
  - **Before ANY completion claim, commit, PR, or AAR:** Read
    `verification-before-completion/SKILL.md`. Iron Law: run fresh verification
    commands, inspect full output and exit codes, and cite evidence verbatim.
- **(b) Adapted `md-lint` Gate (Every Created or Modified `.md` File):**
  - Never use `npx`, `bunx`, or `npm exec`.
  - Once `Me7bd-009` lands, run `check-markdown.py` (until then, run the
    interim read-only `viewsesh` `lint-md.ts` command shown below), plus
    `check-path-refs.py` and `tests/skills/test-skill-size.sh` (POSIX-only,
    when any `SKILL.md` changes). Fix all errors before claiming done:

    macOS / Linux (bash):

    ```bash
    # Interim until Me7bd-009 merges:
    node "$HOME/repos/viewsesh/tools/md-lint/src/lint-md.ts" <changed.md>
    # Post-Me7bd-009:
    python3 scripts/check-markdown.py --check-intent <changed.md>
    python3 scripts/check-path-refs.py
    bash tests/skills/test-skill-size.sh
    ```

    Windows (PowerShell):

    ```powershell
    # Interim until Me7bd-009 merges:
    node "$env:USERPROFILE\repos\viewsesh\tools\md-lint\src\lint-md.ts" <changed.md>
    # Post-Me7bd-009:
    python scripts/check-markdown.py --check-intent <changed.md>
    python scripts/check-path-refs.py
    # Skill size (tests/skills/test-skill-size.sh) is POSIX-only (macOS/Linux CI)
    ```

- **(c) Independent Reviewer Gate:**
  - Every PR or deliverable touching docs, rules, skills, or plans gets a
    fresh, read-only adapted **`doc-reviewer`** subagent (8-check checklist in
    `Me7bd-006-audit-viewsesh-docreview-mdlint-report.md` §1.4–§1.5: intent,
    verbatim facts, links/paths, single-source/contradictions, `md-lint` + size
    budgets, ASCII diagram hygiene, `writing-skills`/clarity,
    `VERDICT: PASS | BLOCKERS`). Resolve every `BLOCKER` before completion.
  - Every code PR also gets an independent `code-reviewer` subagent before
    merge.
- **(d) Recursive Pass-Down (Mandatory):**
  - Every delegate that launches a subagent or workflow MUST pass this entire
    `Recursive Quality & Verification Contract` verbatim in the child's mission
    brief and prompt alongside `/delegate` RC001.

---

## Review Focus (Top 6 Cross-Cutting Failure Modes Pinned to Tests)

1. **Antigravity plugin skill double-load against `~/.agents/skills/`:**
   Deploying to `~/.agents/skills/` while leaving
   `~/.gemini/config/plugins/aitools/skills/` or failing to exclude the 7
   `chrome-devtools-plugin` skills in `skills.json` doubles skill count in
   Antigravity's 20k budget. *Pinned to:* `Me7bd-013` 1-min live canary +
   `tests/antigravity/` + `tests/agents/`.
2. **Forbidden global ancestor-walk paths (`~/.opencode/`, `~/AGENTS.md`,
   `~/.codex/skills/`):** Creating `~/.opencode/` silently shadows
   `~/.config/opencode/` for all `~/repos/*`; copying into `~/.codex/skills/`
   duplicates Codex UI skills. *Pinned to:* `Me7bd-018`, `Me7bd-019`, and
   `Me7bd-015` forbidden-paths contract.
3. **OpenCode V2 event-loop freeze (`spawnSync` inside shared daemon):** Any
   synchronous subprocess call inside `~/.config/opencode/plugins/aitools/`
   blocks every concurrent OpenCode session and UI. *Pinned to:* `Me7bd-019`
   static + integration tests proving async `child_process.spawn` only.
4. **MDM probe & `workflow-delegation-guard.sh` hidden CI couplings:** Retiring
   `shared/rules/tool-ops.md` or `scratch.md` breaks
   `tests/deploy-harness-mdm`; updating `delegation_scorer.py` without
   `workflow-delegation-guard.sh` breaks `test-workflow-delegation-guard.sh`.
   *Pinned to:* `Me7bd-010` (keeps `tool-ops.md` & `scratch.md`) and
   `Me7bd-011` (updates both in lockstep).
5. **Agent Relay vs child-process relay disambiguation & `build-deploy.sh`
   preflight blocker:** Deleting `sync-relay-to-cursor-agents.py` without
   removing its `build-deploy.sh` preflight check breaks all MDM builds;
   touching `run_child_relayed` breaks logging. *Pinned to:* `Me7bd-013`
   isolated `build-deploy.sh` & `tests/logging/` runs.
6. **Negated mentions & read-only audits tripping `#269`/`#270` guards:**
   Briefs stating `"do NOT load ~/.cursor/AGENTS.md"` or read-only audits
   quoting `"Skill overrides: none."` + `"shipping.md"` must NOT trigger false
   warnings. *Pinned to:* `Me7bd-011` negative-control unit tests.

---

## Execution Waves & Mission Specifications

### Wave 0 — Already Running (Early Unblocked Tracks)

#### Mission `Me7bd-007`: All-Tool `aitools install` Upgrades Plan

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-007-plan-all-tool-upgrades-brief.md`
- **Status:** `[x]` Done (`505a70b0-7028-4022-80f8-8d9c2a605975`, independent
  `doc-reviewer` `M5975-005` `VERDICT: PASS`, `0` blockers)
- **Produces:** Promoted to `plans/all-tool-upgrades/implementation-plan.md`
  (2,346 lines, 28 tasks / 7 waves extending `PR #240`) + ready-to-file GitHub
  issue body (`Me7bd-007-plan-all-tool-upgrades-issue-body.md`) for Incident
  `#187`.

#### Mission `Me7bd-008`: Rearchitect `standing_order_guard.py` (Draft PR)

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-008-rearchitect-standing-order-guard-brief.md`
- **Status:** `[x]` Draft PR `#272` **8/8 CI GREEN**
  (`e3e412ae-9629-4bd1-a8f1-db8711c4d611`, commit `c0dd84f1`, Option A + RFI
  `e7bd-23` `pwsh` backtick exemption + Round-2 Minor polishes; independent
  code review `Md611-001` Round-3 `Ready to merge? Yes`; `CI / macos` `120/120`,
  `CI / windows` `81/81`, `CI / linux` `74/74`, `CodeQL` `5/5`; `0/752` live
  FPs)
- **Files:** `shared/hooks/ait_hooks/hooks/standing_order_guard.py`,
  `shared/hooks/hooks-manifest.json` (SOG capability scoping),
  `tests/hooks/test-ait-hooks-{guards,core}.py`,
  `tests/hooks/test-hooks-smoke.sh`.
- **Produces:** Capability-gated file-op vs universal shell checks
  (Codex-safe), general POSIX quote-aware scanner + subshell denylist (`pwsh`
  `;`-only kept), pre-allowlist `package-runner` + `heredoc` (`observe`),
  685-entry `0/425`-FP live replay, concurrent permutation tests, **Draft PR
  `#272`**.

---

### Wave 1 — Checks, User-Scope Rule Trim, Hooks & Parallel `/tool-eval`

*Maximum parallelism: Tracks 1A (`Me7bd-009`), 1C (`Me7bd-011`), and 1D
(`Me7bd-012`) have zero file overlap and launch immediately; Track 1B
(`Me7bd-010`) launches as soon as `RFI e7bd-19` & `e7bd-20` clear.*

#### Mission `Me7bd-009` (Track 1A): `check-markdown.py` & CI Hygiene

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-009-build-md-lint-and-ci-hygiene-brief.md`
- **Files:**
  - Create: `scripts/check-markdown.py`, `scripts/check-rule-metadata.py`,
    `tests/markdown/test-check-markdown.py`,
    `tests/rules-fanout/test-check-rule-metadata.py`
  - Modify: `scripts/check-path-refs.py` (add `shared/rules/` to `SCAN`),
    `scripts/check-pre-commit.{sh,ps1}` (Step 22 `check-markdown.py --staged
    --check-intent`, zero `--fix`/`-Fix` text in output),
    `scripts/check-pre-push.{sh,ps1}` (Step 11 `check-rule-metadata.py`, bump
    `1-10` -> `1-11`), `scripts/build-deploy.sh` (rule-metadata preflight),
    `scripts/githooks/pre-commit` (remove real-`HOME` `build-deploy.sh`),
    `.claude/rules/cross-platform.md` (RFI `fa81-16` rows),
    `.github/workflows/check.yml` (wire new tests + `check-skill-levels.py`)
- **Interfaces:**
  - Consumes: `Me7bd-006` §2.3 spec & `Me7bd-002` Obj 5 spec.
  - Produces: `scripts/check-markdown.py` (`[--staged|--base <ref>|--all]
    [--check-intent] [--dupes] [--instructions] [--engine auto|python|cli2]`)
    and `scripts/check-rule-metadata.py` (exit `0`/`1`/`2`).
- **Steps:**
  - [x] Write failing unit tests for `check-markdown.py` (MD* rules, `##`-rule
    MD041 exemption, relative links/anchors, `--check-intent`, ASCII
    tabs/alignment, `--dupes`, `--instructions`) and `check-rule-metadata.py`
    (Always-On vs `paths:`/`globs:`/`alwaysApply` conflict detection).
  - [x] Verify RED, implement minimal Python 3.10+ stdlib CLIs, verify GREEN
    across all suites (`58` + `42` = `100` tests).
  - [x] Wire pre-commit, pre-push, `build-deploy.sh`, `check-path-refs.py`,
    `githooks/pre-commit`, and 3-OS CI; pass independent `code-reviewer` +
    `doc-reviewer`, push PR `#273`, watch 8/8 3-OS CI + CodeQL green.

#### Mission `Me7bd-010` (Track 1B): User-Scope Rules Trim & Wide Path Audit

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-010-trim-user-rules-and-scrub-skills-brief.md`
- **Status:** `[x]` PR `#278` **8/8 CI GREEN**
  (`1631fefa-c155-4ec9-9f9e-3aa05afd84dd`, commit `5287ab09`, independent
  `doc-reviewer` `M84dd-008` Round-2 `VERDICT: PASS`; `shared/rules/*.md`
  `69,545 B -> 25,228 B`; `shared/claude-shared.md` `16,498 B -> 13,704 B`;
  `aitool-continue` retired; `tool-adopt` moved to `.claude/skills/`; Wide Path
  Audit `39` files `0` leaks, `144/144` `~/.aitools/reference/` valid)
- **Files:**
  - Delete: `shared/rules/investigate.md`, `.cursor/rules/investigate.mdc`,
    `shared/rules/tool-evaluation.md`, `shared/rules/tool-lifecycle.md`,
    `shared/skills/aitool-continue/` (retired per `RFI e7bd-20`)
  - Move: `shared/skills/tool-adopt/` -> `.claude/skills/tool-adopt/` (per
    `RFI e7bd-19`)
  - Create: `.claude/rules/tool-lifecycle.md` (~1.2 KB project rule)
  - Modify: `shared/rules/{delegation,subagent-first,scratch,web-sources,
    tool-ops}.md` (**leave `prompt-turn.md` untouched per Commander**),
    `shared/claude-shared.md` (dedup -2.5 KB, fold 2-line `git diff` note, fix
    `session-catchup.sh` & `/tool-eval`, add 1-line Antigravity
    `<repo>/CLAUDE.md` fallback & `#259` repo-overrides-user clause, use
    `precedence levels`), all 21 remaining user-scope skills under
    `shared/skills/` (excluding `delegate/`, `planning/` owned by `Me7bd-014`,
    and vendored `chrome-devtools/SKILL.md`: migrate `(c)` clauses AND enforce
    skill-relative `references/` + deployed `~/.aitools/reference/` paths),
    `tests/skills/test-skill-size.sh` (drop grandfathered `aitool-continue`
    ceiling), `reference/delegation-reference.md`, `reference/skills.md`,
    `reference/tool-ops-claude-code.md`, plus `check-path-refs.py` citation
    updates across affected refs.
- **Interfaces:**
  - Consumes: `Me7bd-001` exact `(c)` lossless migration map + `Me7bd-005`
    repo-leak scrub table.
  - Produces: 6 strictly Always-On `shared/rules/*.md` (`~23.7–24.9 KB`, zero
    `paths:` rules, `delegation.md` listing ALL 5 harnesses' launch tools with
    zero fallback dir paths), every `SKILL.md < 20,000 B`, zero broken path
    refs.
- **Steps:**
  - [x] Migrate every `(c)` clause into paired skills FIRST (never edit
    vendored `chrome-devtools/SKILL.md`), verify `test-skill-size.sh` passes
    (`21/21 < 20,000 B`, zero grandfathered exceptions).
  - [x] Trim/retire `shared/rules/*.md`, retire `aitool-continue`, move
    `tool-adopt`, run Wide Path Audit (`39` `.md`/`.json` files, `0` leaks),
    update path citations (`0` dead refs).
  - [x] Run `md-lint`, `check-path-refs.py`, `tests/skills/test-skill-size.sh`,
    `tests/deploy-harness-mdm/`, `check-pre-commit`, `check-pre-push`; pass
    independent `doc-reviewer` (`VERDICT: PASS`), push PR `#278`, watch 8/8
    3-OS CI + CodeQL green.

#### Mission `Me7bd-011` (Track 1C): Hooks `#269` + `#270` + `#271`

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-011-hooks-269-270-271-brief.md`
- **Files:**
  - Create: `shared/hooks/ait_hooks/hooks/partial_read_guard.py`,
    `shared/hooks/ait_hooks/lib/path_walk.py`
  - Modify: `shared/hooks/ait_hooks/lib/delegation_scorer.py`,
    `shared/hooks/ait_hooks/hooks/{delegation_duty_guard,glossary_skill_guard,
    sh_file_fixup,harness_db_sessionend}.py`,
    `shared/hooks/ait_hooks/{ir,runtime,state}.py`,
    `shared/hooks/ait_hooks/adapters/{antigravity,cursor,grok_tui,gemini_cli,
    claude_code}.py`, `shared/hooks/legacy/workflow-delegation-guard.sh`,
    `shared/hooks/hooks-manifest.json` (register `partial-read-guard` on
    `["antigravity","cursor","grok-tui","gemini-cli"]` +
    `brief_read_in_full_warn_bytes: 81920`), `tests/hooks/*`,
    `tests/harness-db/test-delegation-score.py`.
- **Interfaces:**
  - Consumes: `Me7bd-002` Obj 1/3 specs + `#271` cross-harness findings +
    `Me7bd-004` `#450`/`#455` symlink-walker spec.
  - Produces: `resolve_safe_path(path, cwd)` in `ait_hooks/lib/path_walk.py`;
    10-element quiet-on-pass `score_delegation_prompt()` +
    `audit_mission_brief()`; order-preserving dedup in
    `drain_pending_context()`; observe-mode `partial_read_guard.py` (with
    plain-English docstrings & PR guide); `glossary_skill_guard` excluding
    `.claude/rules/glossary.md`; Antigravity `Stop` `harness-db.py` exit-1 fix.
- **Steps:**
  - [x] Write failing RED unit tests for 10 elements + RC-ID acceptance +
    `Skill overrides` contradiction (positive & read-only negative control) +
    level >= 2 ancestors + quiet-on-pass (`delegation_duty_guard` &
    `workflow-delegation-guard.sh`) + `drain_pending_context` dedup + brief
    byte/duplicate/`.cursor/AGENTS.md` (with negation guard) +
    `partial_read_guard` (Antigravity file-cap & targeted-slice skip +
    `tool_response` harnesses + state clear on continuation) + symlink walker +
    `glossary.md` exemption.
  - [x] Implement minimal GREEN code (updating `workflow-delegation-guard.sh`
    in lockstep), verify all hook & harness-db suites, `check-hook-parity.py`,
    `check-pre-commit`, and `check-pre-push`.
  - [x] Pass independent `code-reviewer` + `doc-reviewer` (both `Ready to
    merge: YES`, plain-English check PASS), push PR `#277`, watch 8/8 3-OS CI +
    CodeQL green.

#### Mission `Me7bd-012` (Track 1D): Parallel `/tool-eval` (Phase 1–2)

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-012-eval-codex-opencode-markdownlint-brief.md`
- **Files:**
  - Create: `reference/evaluations/codex-multiplatform-2026-12-29.md`,
    `reference/evaluations/opencode-multiplatform-2026-12-29.md`,
    `reference/evaluations/markdownlint-cli2-multiplatform-2026-12-29.md`
  - Modify (via `/tool-registry` skill ONLY): record `"evaluating"` entries for
    the 3 tools (**strictly obeying Under Evaluation guard: ZERO
    `scripts/setup-*` or `aitools-install` edits**)
- **Interfaces:**
  - Consumes: `/tool-eval`, `/tool-registry`, `web-sources.md` (real browser
    `chrome-devtools-mcp`), `viewsesh` tool-evaluation docs as leads only.
  - Produces: 3 verified evaluation records (each with 6-row Already-Installed
    Upgrade & Version-Transition Matrix across macOS/Windows/Linux) + Phase 2
    test commands ready for Commander Jose's explicit **Phase 2 Hard-Stop
    Approval** before Wave 4.
- **Steps:**
  - [x] Verify official upstream install & rerun-upgrade docs in real Chrome
    (`chrome-devtools-mcp`) for `codex`, `opencode`, and `markdownlint-cli2`.
  - [x] Author 3 evaluation files (`md-lint` + `doc-reviewer` verified), record
    `"evaluating"` entries via `/tool-registry`, open PR `#274` (and hand back
    Phase 2 test commands), and **STOP AT PHASE 2 GATE** for Commander approval
    (RFIs `e7bd-24`–`e7bd-26`).

---

### Wave 2 — User Fan-Out, Retire Relay & Bootstrap, Skills & ASCII Map

*Depends on Wave 1B (`Me7bd-010`) merging so Antigravity native auto-load fits
safely under its 20k budget, and on RFIs `e7bd-14`..`e7bd-18`.*

#### Mission `Me7bd-013` (Track 2A): Retire Relay & Bootstrap + Fan-Out

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-013-retire-relay-bootstrap-fanout-brief.md`
- **Files:**
  - Delete (6 relay + 1–2 bootstrap): `scripts/sync-relay-to-cursor-agents.py`,
    `scripts/relay-outbound-prompt.{sh,ps1}`, `tests/relay-outbound/*`,
    `.aitools/channel/relay.md`, `shared/antigravity/rules/aitools-bootstrap.md`
    (and `shared/antigravity/plugin.json` under Option AGY-Direct)
  - Create: `scripts/setup-user-agents.{sh,ps1}`,
    `tests/agents/test-setup-user-agents.{sh,ps1}`
  - Modify: `scripts/aitools-lib.{sh,ps1}` (delete `run_relay_sync` /
    `Invoke-RelaySync` keeping `run_child_relayed` / `Invoke-ChildRelayed`; add
    `antigravity_rule_from_md` / `ConvertTo-AntigravityRule`,
    `agents_skills_applicable` / `Test-AgentsSkillsApplicable`, generalized
    `toml_config_merge` / `Merge-TomlConfig`),
    `scripts/deploy-harness.{sh,ps1}` (stage rendered
    `~/.aitools/instructions/USER.md`; clean legacy `~/.aitools/antigravity/`),
    `scripts/setup-user-{claude,cursor,antigravity,skills}.{sh,ps1}`
    (Antigravity native `AGENTS.md` + `trigger: always_on` `rules/<6>.md` +
    `skills.json` `"exclude"` after 1-min canary + `.git` guard + POSIX
    `python3` fallback; Cursor presence guard + managed `[compat.cursor]
    {rules,agents,skills,hooks,mcps} = false` in `~/.grok/config.toml` + safe
    backup/strip of zombie `~/.cursor/AGENTS.md` + optional
    `user-preferences.mdc`), `scripts/aitools`, `scripts/aitools.ps1`
    (single-line `deploy_scripts`), `scripts/aitools-install.{sh,ps1}`,
    `scripts/build-deploy.sh` (remove relay preflight blocker),
    `scripts/hh.{sh,ps1}`, `scripts/check-pre-commit.{sh,ps1}`,
    `scripts/check-script-compliance.{sh,ps1}`,
    `scripts/check-path-refs-allow.txt` (2 `history:` lines for
    `do-what-feels-right.md`), `tests/antigravity/*`, `tests/deploy-harness/*`,
    `tests/install-order/*`, `tests/menus/*`, `tests/profile/*`,
    `.github/workflows/check.yml`, `CLAUDE.md`, `README.md`.
- **Interfaces:**
  - Consumes: Wave 1B 6 Always-On rules (`<= 25 KB`), `Me7bd-005` Parts II–IV
    specs, 1-min live macOS `skills.json` `"exclude"` canary result.
  - Produces: Zero-bootstrap native Antigravity fan-out, universal
    `~/.agents/skills/` fan-out, generalized `toml_config_merge` ready for
    Wave 4 Codex, zero Agent Relay Channel files/callers, isolated
    `build-deploy.sh` green.
- **Steps:**
  - [x] Run 1-min isolated/canary verification for Antigravity `skills.json`
    `"exclude"` behavior (`Me7bd-023`/`Me7bd-023b` VERIFIED `T`: anchored
    `"/.agents/skills/<name>"` drops `36 -> 35` while preserving Marketplace
    plugin); write RED tests for `setup-user-agents`, updated
    `setup-user-antigravity`, Cursor compat defaults, and zombie
    `~/.cursor/AGENTS.md` strip.
  - [x] Implement script updates, relay/bootstrap deletions, allowlist entries,
    and FO-0 CI wiring; verify isolated `build-deploy.sh`, `tests/os-guards/`,
    `tests/install-order/`, `tests/antigravity/`, `check-path-refs.py`,
    `check-pre-commit`, `check-pre-push`.
  - [x] Pass independent `code-reviewer` + `doc-reviewer` (both `Ready to
    merge? Yes`, `0` open findings), push PR `#282`, watch 8/8 3-OS CI +
    CodeQL green on first push.

#### Mission `Me7bd-014` (Track 2B): `/delegate`, `/planning` & `tool-ops` Docs

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-014-delegate-planning-270-269-268-259-brief.md`
- **Files:**
  - Modify: `shared/skills/delegate/SKILL.md` (`< 20,000 B`),
    `shared/skills/delegate/references/{antigravity,claude-code,grok-build,
    prompt-skeleton,shipping}.md`, `shared/skills/planning/SKILL.md`,
    `reference/tool-ops-{antigravity,grok-build}.md`,
    `reference/cursor-practices.md` (fix falsified `~/.claude/CLAUDE.md` note).
- **Interfaces:**
  - Consumes: Wave 1B trimmed rules, Wave 1C 10-element scorer &
    `partial_read_guard` contract, `#270`/`#269`/`#268`/`#259`, `Me7bd-003`,
    `Me7bd-004` (`#426`/`#427`/`#452`/`#453`), and `Me7bd-005` (`tool-ops`).
  - Produces: Repo-neutral user-scope `/delegate` (fixing broken Shipping link
    & `4932f020` regressions, `precedence levels`, 5-harness single-owner
    table, Check-Context-Before-Read + `modified_rules:`, Leaf Read-Only
    Option (b), Exclusive-Worktree Operations, zero-semicolon `jq` child
    spot-check + `Transcript spot-checks` AAR field, `#268` repo-neutral commit
    attestation, `#259` overridable defaults + Shipping + `pr_contract` +
    post-squash worktree cleanup) and `/planning` (RFI-to-brief 1:1 fidelity +
    `subagent-first` anti-rationalization table).
- **Steps:**
  - [x] Apply Superpowers `writing-skills` discipline (baseline failure ->
    positive recipes / structural slots) across `/delegate` and `/planning`,
    ensuring `SKILL.md < 20,000 B` and zero hardcoded repo dirs.
  - [x] Run `check-markdown.py --check-intent --dupes`, `check-path-refs.py`,
    `test-skill-size.sh`, `check-pre-commit`, `check-pre-push`; pass
    independent `doc-reviewer`, push PR `#279`, watch 8/8 3-OS CI + CodeQL
    green.

#### Mission `Me7bd-015` (Track 2C): Deployed ASCII `deploy-harness-fanout.md`

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-015-author-deploy-harness-fanout-reference-brief.md`
- **Files:**
  - Create: `reference/deploy-harness-fanout.md` (auto-deploys to
    `~/.aitools/reference/deploy-harness-fanout.md`)
  - Modify: `reference/README.md`, `reference/aitools.md` (add table rows +
    update stale ASCII maps).
- **Interfaces:**
  - Consumes: `Me7bd-005` §4.1–§4.2 blueprint + `Me7bd-013` final fan-out
    script paths.
  - Produces: `writing-skills`-compliant deployed fan-out guide with 3
    pure-ASCII diagrams, Quick Reference Matrix, Forbidden Global Paths guard,
    and dual bash/PowerShell verification examples.
- **Steps:**
  - [ ] Author `reference/deploy-harness-fanout.md` using Superpowers
    `writing-skills` (`Reference` type + `discovery.md` + `flowcharts.md`) and
    `/intent-writing`.
  - [ ] Run 3 TDD Reference-Doc Retrieval/Application/Gap verification
    scenarios with fresh read-only subagents.
  - [ ] Run `check-markdown.py --check-intent`, `check-path-refs.py`, and
    independent `doc-reviewer`, push PR, watch CI green.

---

### Wave 3 — Folded `viewsesh` RFC-0017 Hardening & Matrix Automation

*Depends on Wave 1C (`Me7bd-011`) and Wave 2A (`Me7bd-013`); Tracks 3A & 3B
run in parallel with disjoint file ownership.*

#### Mission `Me7bd-016` (Track 3A): RFC-0017 Pre-Emission & Telemetry

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-016-rfc17-pre-emission-validation-logging-brief.md`
- **Files:**
  - Create: `shared/hooks/ait_hooks/lib/pre_emit.py`,
    `tests/hooks/test-ait-hooks-pre-emit.py`
  - Modify: `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/runtime.py`,
    `.github/workflows/check.yml`
- **Interfaces:**
  - Consumes: `Me7bd-004` RFC-0017 `FIG-0017-11` & `REQ-HEN-018/019` specs.
  - Produces: Centralized 5-step pre-emission validator (UTF-8, zero
    NUL/C0/C1/24 bidi invisibles, valid JSON schema, wire byte cap,
    PII/home-path redaction, fail-open fallback) + `durationMs` compliance
    logging across all adapters.
- **Steps:**
  - [x] Write failing RED unit tests covering all 5 validation steps,
    bidi-stripping, PII redaction, byte-cap truncation, fail-open fallback, and
    `durationMs` telemetry.
  - [x] Implement `pre_emit.py` and wire into `dispatch.py` / `runtime.py`; run
    all hook suites + 3-OS CI wiring; pass independent `code-reviewer` (Round 5
    PASS), push PR `#281`, watch 8/8 3-OS CI + CodeQL green.

#### Mission `Me7bd-017` (Track 3B): Generated Matrix & Hook Spec Template

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-017-rfc17-matrix-ci-hygiene-brief.md`
- **Files:**
  - Create: `scripts/generate-harness-matrix.py`, `reference/harness-matrix.md`,
    `reference/hook-spec-template.md` (`aitools`-adapted `FIG-0017-04`),
    `tests/hooks/test-generate-harness-matrix.py`
  - Modify: `reference/README.md`, `scripts/check-pre-push.{sh,ps1}` (matrix
    freshness check), `.github/workflows/check.yml` (`viewsesh#448/#449`
    platform-skip guard & symlink matrix tests).
- **Interfaces:**
  - Consumes: `shared/hooks/hooks-manifest.json`, `/tool-ops` metadata,
    `Me7bd-004` RFC-0017 `FIG-0017-04`/`10` specs.
  - Produces: Machine-generated `reference/harness-matrix.md` (with `--check`
    drift gate) and lean hook spec template.
- **Steps:**
  - [ ] Write failing RED tests for generator determinism & `--check` drift
    detection + platform-skip/symlink CI hygiene.
  - [ ] Implement generator, author `reference/hook-spec-template.md`, wire
    checks, pass independent `code-reviewer` + `doc-reviewer`, push PR, watch
    3-OS CI green.

---

### Wave 4 — `/tool-adopt` (`codex`, `opencode`, `markdownlint-cli2`)

*HARD PREREQUISITE: Commander Jose's explicit Phase 2 approval from Wave 1D
(`Me7bd-012`) before writing any `setup-{codex,opencode,markdownlint-cli2}`
integration code. Sequentially coordinate shared files (`aitools-install`,
`build-deploy.sh`, `/tool-registry` entries) across `Me7bd-018` -> `Me7bd-019`
-> `Me7bd-020` (or rebase cleanly per PR so zero merge conflicts occur).*

#### Mission `Me7bd-018` (Track 4A): `/tool-adopt codex` & `CodexAdapter`

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-018-adopt-codex-brief.md`
- **Files:**
  - Create: `scripts/setup-codex.{sh,ps1}` (with `aitools install`
    rerun-upgrade support), `scripts/setup-user-codex.{sh,ps1}`
    (`~/.codex/{AGENTS.md,config.toml}` using `toml_config_merge`,
    `project_doc_max_bytes = 65536`, `multi_agent = true`, preserving
    `[hooks.state]`, NEVER `~/.codex/skills/`), `reference/tool-ops-codex.md`
    (RFC-0017 per-surface `cli` vs `desktop` 7-state/7-stage qualification),
    `tests/codex/test-setup-codex.{sh,ps1}`,
    `tests/codex/test-setup-user-codex.{sh,ps1}`
  - Modify: `shared/hooks/ait_hooks/adapters/codex.py` + `ir.py` +
    `sh_file_fixup.py` (fix 4 bugs: `apply_patch` matcher, multi-file
    `file_paths`, `spawn_agent` matcher, `SubagentStart`/`PreCompact` /
    `PostCompact`), `shared/hooks/hooks-manifest.json`,
    `scripts/aitools-install.{sh,ps1}`, `scripts/aitools`,
    `scripts/aitools.ps1`, `scripts/build-deploy.sh`,
    `shared/claude-shared.md`, `/tool-registry` & `/tool-ops` updates (via
    skills ONLY), `scripts/check-post-push.{sh,ps1}`,
    `.github/workflows/check.yml`.
- **Steps:**
  - [ ] Confirm Phase 2 approval for `codex`; write RED tests for
    setup/upgrade, user fan-out, and all 4 `CodexAdapter` fixes.
  - [ ] Implement + run isolated `build-deploy.sh`, `tests/os-guards/`, hook
    suites, `check-pre-commit`, `check-pre-push`, `check-markdown.py`; pass
    independent `code-reviewer` + `doc-reviewer`, push PR, watch 3-OS CI green.

#### Mission `Me7bd-019` (Track 4B): `/tool-adopt opencode` & V2 `plugin-ts`

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-019-adopt-opencode-brief.md`
- **Files:**
  - Create: `scripts/setup-opencode.{sh,ps1}` (with `aitools install`
    rerun-upgrade support), `scripts/setup-user-opencode.{sh,ps1}`
    (`~/.config/opencode/{AGENTS.md,opencode.json}` with V2 keys `plugins`,
    `permissions`, `policies`, `"instructions": ["~/.aitools/rules/*.md"]` —
    NEVER creating `~/.opencode/`),
    `shared/hooks/ait_hooks/adapters/opencode.py` (`registrationMode:
    "plugin-ts"`, `generate_files()` emitting thin async `@opencode/plugin`
    `Plugin.define` TS shim using `child_process.spawn` — NEVER `spawnSync` —
    with in-TS tool pre-filter, `throw new Error` blocking, in-memory deduped
    `pendingContext` queue drained in `ctx.session.hook("context")`, and
    `event.result` for `partial_read_guard`), `reference/tool-ops-opencode.md`
    (RFC-0017 per-surface qualification + Code Mode `execute` canary),
    `tests/opencode/test-setup-opencode.{sh,ps1}`,
    `tests/opencode/test-setup-user-opencode.{sh,ps1}`,
    `tests/hooks/test-ait-hooks-opencode.py`
  - Modify: `scripts/register-hooks.py` (`plugin-ts` support via
    `adapter.generate_files()`), `shared/hooks/hooks-manifest.json`,
    `scripts/aitools-install.{sh,ps1}`, `scripts/aitools`,
    `scripts/aitools.ps1`, `scripts/build-deploy.sh`,
    `shared/claude-shared.md`, `/tool-registry` & `/tool-ops` updates (via
    skills ONLY), `scripts/check-post-push.{sh,ps1}`,
    `.github/workflows/check.yml`.
- **Steps:**
  - [ ] Confirm Phase 2 approval for `opencode`; write RED tests for
    setup/upgrade, user fan-out, `register-hooks.py` `plugin-ts` generation,
    and `OpenCodeAdapter` wire protocol (asserting zero `spawnSync`).
  - [ ] Implement + run isolated `build-deploy.sh`, hook suites,
    `check-pre-commit`, `check-pre-push`, `check-markdown.py`; pass independent
    `code-reviewer` + `doc-reviewer`, push PR, watch 3-OS CI green.

#### Mission `Me7bd-020` (Track 4C): `/tool-adopt markdownlint-cli2`

- **Brief:**
  `.scratch/session-7fa57ea1-3a1e-48ca-84ad-f4c873b9e7bd/Me7bd-020-adopt-markdownlint-cli2-brief.md`
- **Files:**
  - Create: `scripts/setup-markdownlint-cli2.{sh,ps1}` (with `aitools install`
    rerun-upgrade support), `.markdownlint-cli2.jsonc` (adapted from
    `Me7bd-006` §2.3), `tests/markdown/test-setup-markdownlint-cli2.{sh,ps1}`
  - Modify: `scripts/aitools-install.{sh,ps1}`, `scripts/build-deploy.sh`,
    `shared/claude-shared.md`, `/tool-registry` update (via skill ONLY),
    `scripts/check-post-push.{sh,ps1}`, `.github/workflows/check.yml`.
- **Steps:**
  - [x] Confirm Phase 2 approval for `markdownlint-cli2`; write RED tests for
    fresh install + rerun upgrade + `--dry-run` + `check-markdown.py --engine
    auto` detection.
  - [x] Implement + verify isolated `build-deploy.sh`, `check-pre-commit`,
    `check-pre-push`, `check-markdown.py --engine auto`; pass independent
    `code-reviewer` (`VERDICT: PASS`), push PR `#280`, watch 8/8 3-OS CI +
    CodeQL green.

#### Post-Wave 4 Finalization (Commander-Assisted Live `HOME` & Dotprofile Sync)

- [ ] Review & clear `aitools-nobul-jose/.git/index.lock` (only after verifying
  no git process holds it with Commander confirmation).
- [ ] Update `aitools-nobul-jose`: delete legacy
  `claude/rules/{delegation,concurrent-agents}.md`, scrub `nobul-tech/aitools`
  leaks from `profile.json` `autoMode` & `permissions.allow`, sync Managed CLI
  Tools (`codex`, `opencode`, `markdownlint-cli2`) and `[compat.cursor]` keys.
- [ ] Commander runs live `aitools` + 1-shot live Antigravity
  `standing-order-guard` `deny` canary (`#208`) + Codex `/hooks` trust +
  OpenCode V2 live smoke check.
- [x] Review & promote `Me7bd-007`'s
  `plans/all-tool-upgrades/implementation-plan.md` + file GitHub issue `#275`
  for Incident `#187` (`Me7bd-022` opened PR `#276` setting status `planned`).
- [ ] **Future Roadmap (Post-Overhaul):** Plan **Multi-Harness Plugin
  Packaging** (Claude Code + Antigravity declarative plugin bundles, OpenCode
  V2 TS runtime plugins, keeping `~/.aitools/reference/` as the single deployed
  reference hub) and **Standalone Antigravity IDE** support
  (`~/.gemini/AGENTS.md` and `skills.json` `entries`), per Commander RFIs
  `e7bd-14` & `e7bd-15`.

---

## Self-Review Checklist (`writing-plans`)

- **Spec coverage:** Every approved item mapped (`#269`, `#270`, `#271`,
  `#268`, `#259`, `#261`, `#208`, Agent Relay retirement,
  `aitools-bootstrap.md` retirement, 5-harness `~/.agents/skills/` fan-out,
  deployed ASCII-art `reference/deploy-harness-fanout.md`, `viewsesh` RFC-0017
  Issue A & B + OpenCode V2 `plugin-ts`, Codex 4 bugs, `check-markdown.py` +
  `doc-reviewer` + Superpowers recursive contract, `/tool-eval` ->
  `/tool-adopt` for `codex`, `opencode`, `markdownlint-cli2`, and `Me7bd-007`
  all-tool upgrades plan).
- **Parallelism & rebase coordination:** Wave 1A (`check-*`), Wave 1B
  (`shared/rules` + non-delegate/planning skills), Wave 1C (non-SOG `ait_hooks`
  evaluators), and Wave 1D (`reference/evaluations/`) own disjoint modules;
  `Me7bd-008` and `Me7bd-011` coordinate a clean rebase on the two shared hook
  files (`shared/hooks/hooks-manifest.json`,
  `tests/hooks/test-ait-hooks-guards.py`) when the second PR merges, and Wave 4
  PRs sequence cleanly on shared `aitools-install` / `build-deploy.sh` /
  `/tool-registry` updates.
- **Review Focus pinned:** All 6 cross-cutting failure modes explicitly tied to
  owning missions and tests.
