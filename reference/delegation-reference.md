# Delegation reference

## Intent

### Purpose

Catalog the delegation artifacts `aitools` supports — rules, skills, and hooks
— and preserve the historical decisions ledgers, `/delegate` changelog history
(`v2.0`–`v3.9`), D-DEL15 manual fallback roots, and hook mechanics moved out of
the trimmed always-on delegation rules and skills.

### Scope

Artifact map, trimmed rule summaries, full historical decisions ledgers
(`delegation.md` and `subagent-first.md`), historical D-DEL6 reconciliation
prose, skill inventory (including project skill `/delegate-dev`), `/delegate`
changelog history (`v2.0`–`v3.9`), hook mechanics, and tests.

### Audience

Every agent writing a delegation prompt, executing as a delegate, auditing
historical delegation decisions, or changing a delegation rule, skill, or hook
in any repo.

v1.4 (2026-12-31, mission `Md8de-009-model-policy-enforcement`): adds ledger
entry D-DEL17 (every Claude Code delegate on Opus 5.5 through the `opus`
alias), marks D-DEL16 superseded, and describes the built `model-policy` check
of `delegation-duty-guard`.
v1.3 (2026-12-30, mission `Md8de-008-model-policy-rfcs`): adds ledger entry
D-DEL16 (the commander's subagent model policy for Claude Code) and a pointer
to the designed model-policy check of `delegation-duty-guard`.
v1.2 (2026-12-30): consumes and removes the Wave 2B (`Me7bd-014`) carry-forward
section (migrated into `shared/skills/delegate/SKILL.md`,
`shared/skills/delegate/references/shipping.md`, and
`shared/skills/planning/SKILL.md`), adds `/delegate` changelog history
(`v2.0`–`v3.9`) relocated from retired `references/aitools-repo.md`, updates
`aitools`-repo delegation pointers to project skill
`.claude/skills/delegate-dev/SKILL.md` (`RFI e7bd-19`), and updates hook scorer
notes to 10 elements (`Me7bd-011`).
v1.1 (2026-12-29): absorbs the `delegation.md` and `subagent-first.md`
decisions ledgers, `subagent-first.md` v1.2-v1.3 history, D-DEL15 fallback
directory roots (Commander RFI 12), combined D-DEL6 precedence levels
(Commander RFI 13), and Wave 2B (`Me7bd-014`) carry-forward items.
v1.0 (2026-12-19). A version, not a draft (D-DEL5).

The rules stay the lean always-loaded duty. This file is the inventory,
provenance ledger, and implementation detail. Every claim below cites the file
it comes from.

## Artifact map

| Kind | Artifact | Role |
| --- | --- | --- |
| Rule | `shared/rules/delegation.md` | Governing principle, five-harness `/delegate` trigger, standing invariants (D-DEL5, D-DEL6, D-DEL15, `RFI 1d6c-5/6`), and guard self-enforcement |
| Rule | `shared/rules/subagent-first.md` | Recursive default to delegate work exceeding a few quick turns, whole-PR delegation, `prompt-turn.md` 7.1 seam, and always-on red flags |
| Rule | `shared/rules/scratch.md` | Session scratch placement invariant and `/scratch` trigger |
| Skill | `shared/skills/delegate/SKILL.md` | Single body of delegation practice (D-DEL7) |
| Skill | `.claude/skills/delegate-dev/SKILL.md` | `aitools`-repo delegation paths, isolated-`HOME` rules, checks, and direct-to-main recipe (project skill, `RFI e7bd-19`) |
| Skill | `shared/skills/scratch/SKILL.md` | Scratch paths and overridable subagent defaults |
| Skill | `shared/skills/handoff/SKILL.md` | Handoff is not delegated unless the commander asks |
| Reference | `reference/handoff-reference.md` | `/handoff` harness support, tests, quality criteria, accepting-agent walkthrough |
| Skill | `shared/skills/mission-control/SKILL.md` | Monitor running missions after launch |
| Skill | `shared/skills/planning/SKILL.md` | Session batching, RFI-to-brief fidelity, and subagent-first rationalizations |
| Hook | `shared/hooks/ait_hooks/hooks/subagent_skills_list.py` | D-DEL15 skills-list injector |
| Hook | `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` | Remind and score subagent prompts (10 elements + advisories) |
| Hook | `shared/hooks/legacy/workflow-delegation-guard.sh` | Remind and score workflow / Execute prompts |
| Hook | `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` | Deny blocked subagent types |

## Rules

Shared rules deploy from `shared/rules/` to `~/.aitools/rules/`, then fan out
to supported harnesses (`reference/rules.md`). Antigravity loads native
always-on rules directly into `<user_rules>` under Option AGY-Direct
(`RFI e7bd-14`, `reference/rules.md`).

### `shared/rules/delegation.md`

The only maintained delegation rule (commander, 2026-11-15; `reference/rules.md`
v1.5). Trimmed in v1.1 (`#261` Option 3) to hold only the governing principle,
the mandatory `/delegate` trigger across all five harnesses (Claude Code
`Agent`/`Workflow`, Grok Build `Task`/`Execute`, Antigravity
`invoke_subagent`/`run_workflow`/`swarm`, Codex `spawn_agent`, OpenCode
`subagent`), compact standing invariants (D-DEL5, D-DEL6 four precedence levels
with combined level 2 per Commander RFI 13, `RFI 1d6c-5`/`RFI 1d6c-6`, and a
2-line D-DEL15 `subagent-skills-list` clause), and guard self-enforcement. Per
Commander RFI 12 (2026-12-29), D-DEL15 manual fallback directory paths moved
out of `delegation.md` into this reference and `/delegate`. Hook file paths,
events, matchers, budgets, per-harness delivery, and the full decisions ledger
live in this reference.

### Required context

The read-list contract lives in `/delegate` "required-context". Routine
delegates get the always-required items: `/delegate`, named `.md` files, scoped
rule base directories, `/scratch`, and skills front matter (RFI `1d6c-6`). A
parent-supplied skills front-matter list **satisfies D-DEL15**
(`shared/rules/delegation.md`).

### `shared/rules/subagent-first.md`

Trimmed always-on rule establishing subagent-first execution as the recursive
default for work exceeding a few quick, low-context turns, including script
flexibility, whole-PR-objective delegation, leaf-batch base case (2-3 files),
nesting-cap fallback (`UCI: Smaller batches`, caps in `/tool-ops`), the
1-sentence `prompt-turn.md` item 7.1 seam, and 3 always-on red-flag bullets
(`shared/rules/subagent-first.md`, RFI `1d6c-7a` / `1d6c-7b`, commander
2026-12-20). Its decisions ledger, v1.2-v1.3 history, and D-DEL6 reconciliation
prose live below; shared-PR shipping now lives in
`shared/skills/delegate/references/shipping.md`, and the full subagent-first
rationalization table and red flags live in `shared/skills/planning/SKILL.md`.

### `shared/rules/scratch.md`

Trimmed always-on scratch placement invariant and `/scratch` trigger. The old
rigid `Delegation duty` section was dropped so `shared/rules/scratch.md` aligns
with the overridable subagent defaults in `shared/skills/scratch/SKILL.md`.
Hook mechanics live in `reference/scratch-reference.md`.

## Historical decisions ledgers

Moved verbatim from `shared/rules/delegation.md` and
`shared/rules/subagent-first.md` so no provenance is lost while always-on user
rules stay lean.

### `delegation.md` decisions ledger

| ID | Decision | Date | By |
| --- | --- | --- | --- |
| D-DEL1 | Delegation duty includes asking every delegate to write any `*.md` file with its name as a prefix (e.g. `M03af-001-report.md`), on all platforms and in all environments | 2026-10-05 | commander |
| D-DEL2 | A delegation rule exists (`shared/rules/delegation.md`) | 2026-10-05 | commander |
| D-DEL3 | A delegation skill exists (`/delegate`) | 2026-10-05 | commander |
| D-DEL4 | A delegate that produces a code change owns shipping it: it pushes its own branch and opens the PR. It does not hand the push back to the delegating agent or wait on the user | 2026-10-21 | commander |
| D-DEL5 | Delegates and agents write documents and changes as versions (v1.0, v1.1, ...) in their final location, never as "drafts". Protected files are written as a version and committed; the commander reviews the diff after (review-after). His after-the-fact approval of the text replaces the pre-write draft gate. Outward-facing or destructive actions (merging, tagging, deleting, publishing) still need his explicit order or confirmation | 2026-10-26 | commander |
| D-DEL6 | Conflicting instructions resolve in order across four precedence levels (updated 2026-12-29 per RFI 13 to combine level 2 and standardize on "precedence levels"): 1) the commander's own words, newest first (recent session transcripts, and the rules, standing orders, and decision records that record his words); 2) the delegating agent's instructions, delegation prompt, and mission brief — newest first; 3) session and subagent transcripts, newest first; 4) harness artifacts (rules, skills, CLAUDE.md files, reference files, and hooks — repo scope wins over user scope; `aitools` wins over Superpowers). A prompt cannot loosen a rule unless it quotes the commander. Never drop a mandated skill or rule silently | 2026-10-26 (updated 2026-12-29) | commander |
| D-DEL7 | `/delegate` is the single body of delegation practice (the shared mission packet is merged into it). The rule holds only the standing invariants and the trigger, and never duplicates the skill. Every agent at every level loads `/delegate` before every agent, subagent, and workflow call | 2026-10-26 | commander |
| D-DEL8 | The delegating agent writes the delegate's mission objectives verbatim and explicitly in the delegation prompt, so the mission is in the delegate's context. Recursively: a delegate that delegates does the same for each of its delegates, through the whole chain of command | 2026-11-15 | commander |
| D-DEL9 | A delegate reports a blocker (something that stops it from accomplishing an objective) to its delegating agent as soon as it finds it, with a recommended course of action. It does not hold it for the final report, where it records it again. Standing duty of every delegate on every mission; a mission brief does not restate it | 2026-11-15 | commander |
| D-DEL10 | The delegating agent writes a mission brief file for every delegate (issue #180 schema). Place it with `/scratch` in `<scratch-dir>` as `M<ssid4>-<NNN>-<mission-title>-brief.md`. The prompt gives the brief's path and the explicit instruction to read it in full, line by line, before any other work. Naming: `/delegate` "Mission brief file" | 2026-11-15 | commander |
| D-DEL11 | A delegate's final report is its after action review (AAR, issue #180 schema). Free-text lines fold into its nodes: denied write or other blocker -> deviation; `CONFLICT:` -> ambiguity; `INCIDENT:` -> observation; PR URLs and files -> an objective's deliverables | 2026-11-15 | commander |
| D-DEL12 | Only structured content goes in the mission brief. Unstructured content, such as facts or background, goes in the body of the delegation prompt, outside the brief | 2026-11-15 | commander |
| D-DEL13 | Every delegate loads `/delegate` at start, before any other work, so standing duties (conflict priority, `WRITE_BLOCKED`, reporting blockers at once, objectives verbatim down the chain) reach it from the skill and `shared/rules/delegation.md`. A mission brief does not restate them | 2026-11-15 | session agent dbd05b0c, review after (D-DEL5) |
| D-DEL14 | When a mission stops short or its outcome is ambiguous or vague, the delegating agent brings clarity and does not assume: it reads the delegate's transcript directly or launches a mission to find out, then takes the appropriate action, and applies the prompt-turn checklist when it thinks it is done. Commander: "the delegating agents duty is to bring clarity and not assume, by reading transcript directly or launching mission, then take appropriate action ad always applly per prompt turn when it thinks its done." Practice: `/delegate` "When a mission stops short or its outcome is unclear" | 2026-12-08 | commander |
| D-DEL15 | Every delegate gets the available-skills list from a hook that gathers it at run time by iterating skill directories. `shared/rules/delegation.md` names the hook and what it does and points delegates without a list to `/delegate` and this reference (updated 2026-12-29 per RFI 12 to move fallback directory paths out of the always-on rule; full verbatim commander quote in `plans/grok-build-context-management.md` GB-5) | 2026-12-10 (updated 2026-12-29) | commander |
| D-DEL16 | Subagent model policy. Scope: Claude Code only. The delegating agent sets the model and effort of every delegate it launches, and checks them. Commander: "Code writing/reviewing subagents should be Opus 5.5 high, for writing or review rfcs use Fable 52 high. it is the delegating agents duty to ensure this. thats a decision specifically for claude code harness. record it. it will require amendments/revisions to rfcs including how it will be implemented and verified." The policy table (the one copy of the models and efforts), the implementation and the verification: `rfcs/0006-delegation-architecture.md` and `rfcs/0008-verification-quality-pipeline.md`, "Amendment 2026-12-30". Launch recipe: `shared/skills/delegate/references/claude-code.md` "Model and effort of delegates". **Superseded by D-DEL17** (2026-12-31), except the delegating agent's duty, which D-DEL17 keeps | 2026-12-30 | commander |
| D-DEL17 | Subagent model policy, replacing D-DEL16. Scope: Claude Code only. Every delegate, whatever its work, runs on Opus 5.5 at high effort: the delegating agent launches it as `general-purpose` with `model: "opus"` and `effort: "high"`, checks `message.model` in the delegate's transcript, and passes the duty down. The `opus` alias means Opus 5.5 because the user settings `env` set `ANTHROPIC_DEFAULT_OPUS_MODEL=claude-opus-5-5`; the pinned agent types `code-delegate` and `rfc-delegate` are superseded. Commander: "also for any missions/subagents you launch from now on make sure they are opus" (TD-10) and "yes but i already made sure they are opus 55 when using the alias "opus". you dont need to worry about that, just use the alias opus." (TD-11). Decision, implementation and verification: `rfcs/0006-delegation-architecture.md`, `rfcs/0008-verification-quality-pipeline.md` and `rfcs/0009-tool-operations-governance.md`, "Amendment 2026-12-31"; launch check: `delegation-duty-guard` `model-policy` | 2026-12-31 | commander |
| RFI 1d6c-5 | Treat superpowers skills as available when installed; use `writing-skills` and `writing-plans` for rules, skills, briefs, and plans; on any conflict, this harness wins, delegation conflicts first | 2026-12-10 | commander |
| RFI 1d6c-6 | Default routine delegates to Option (b) read depth: `/delegate`, user-scope and repo-scope `CLAUDE.md`/`AGENTS.md`/`GEMINI.md`, user-scope and repo-scope rules, `/scratch`, and task skills; compact skills front matter for remaining skills, hooks, and optional packs. Harness-audit missions read every skill and hook file | 2026-12-10 | commander |
| RFI 12 | Remove fallback skill directory paths from always-on `shared/rules/delegation.md` (keep them in this reference and `/delegate`); explicitly name all five harnesses' agent, subagent, and workflow launch tools in `shared/rules/delegation.md` | 2026-12-29 | commander |
| RFI 13 | Combine old D-DEL6 #2a/#2b into precedence level 2 (delegating agent's instructions, delegation prompt, and mission brief — newest first) and standardize terminology on "precedence levels" | 2026-12-29 | commander |

### `subagent-first.md` decisions ledger and history

History preserved from `shared/rules/subagent-first.md`:

- **v1.3 (2026-12-20)**: Added whole-PR objective delegation — a session
  agent dispatches one shipping subagent that spawns nested TDD, verifier,
  and CI watcher subagents — along with the matching red-flag entry.
- **v1.2 (2026-12-11)**: Established recursive subagent-first rule in
  `shared/rules/subagent-first.md` with leaf base case, nesting-cap fallback,
  and D-DEL6 reconciliation.

| ID | Decision | Date | By |
| --- | --- | --- | --- |
| RFI 1d6c-7a | Use subagent-first execution, delegating as much as possible when tasks are not a few quick agentic turns that do not take up much context; applies recursively at every level | 2026-12-10 | commander |
| RFI 1d6c-7b | Broad directive with flexibility on how to comply — do not micromanage delegation; the agent decides when a focused script (e.g., Perl/Python) fits better than delegating | 2026-12-10 | commander |
| RFI 1d6c-8 | Ship in `shared/rules/` so every repo and harness receives it | 2026-12-10 | commander |
| commander 2026-12-20 | Use subagents to ship PRs, including nested subagents for TDD, verifiers, and GitHub Actions watchers. A session agent asked for the broad complete PR objective prompts a subagent to handle that whole objective. | 2026-12-20 | commander |

### Historical D-DEL6 reconciliation (`subagent-first.md`)

Under D-DEL6 precedence level 1 (newest commander words win), RFI 1d6c-7a/7b
(2026-12-10) reconciled these seams with older harness prose:

- **`prompt-turn.md` item 7.1 ("Never hand drafting to a delegate")**: Bars
  handing off unframed drafting whose conversation and sources exist only in
  the caller's session. Does **not** bar delegating self-contained authoring or
  refactoring batches (2-3 docs or modules with a shared contract and
  exemplars) where each delegate loads its own sources and runs
  `prompt-turn.md` items 7-11 in its own thinking for its scoped deliverable.
- **`CLAUDE.md` 1M context window and `UCI: Subagent context gap`**: Large
  context capacity is for depth and fidelity within a scoped mission, not
  hoarding delegable multi-file work inline. The subagent context gap is closed
  by passing brief `required-context` (`/delegate` "required-context"), not by
  keeping coding or authoring inline. Tokens are cheap, the commander's time is
  scarce, and `/delegate` imposes no delegate budget.

## Skills

User-level skills live in `shared/skills/` and deploy through
`~/.aitools/skills/` (`reference/skills.md`). Project skills in
`.claude/skills/` load only in `aitools` sessions.

### `/delegate` — `shared/skills/delegate/SKILL.md`

D-DEL3 and D-DEL7: `/delegate` is the single body of delegation practice. The
core file is the harness-neutral, repo-neutral doctrine: ten prompt elements,
multi-harness rule delivery, the mission-brief schema, shipping (D-DEL4), AAR
hand-back (D-DEL11), D-DEL14 recovery, and recursion
(`shared/skills/delegate/SKILL.md`). Load it before every launch (D-DEL7,
D-DEL13).

Progressive-disclosure references beside that `SKILL.md` (all five user-scope
and repo-neutral; `aitools`-repo guidance moved to project skill
`.claude/skills/delegate-dev/SKILL.md` under `RFI e7bd-19`):

| File | Contents |
| --- | --- |
| `shared/skills/delegate/references/claude-code.md` | Claude Code launch, single-owner rules, worktree freshness, the model and effort of delegates (D-DEL17), 10-element hook scoring, limits |
| `shared/skills/delegate/references/grok-build.md` | Grok Build `Task` / `Execute`, `[compat.cursor]` single-owner config, depth 5, `SendToAgent` |
| `shared/skills/delegate/references/antigravity.md` | Antigravity native `<user_rules>`, `send_message` hand-back, zero-semicolon `jq` spot-check, commit attestation |
| `shared/skills/delegate/references/prompt-skeleton.md` | Copy-paste prompt with all ten elements, brief RC-IDs, `modified_rules:`, and `pr_contract:` |
| `shared/skills/delegate/references/shipping.md` | Overridable shipping defaults, `--match-head-commit`, post-merge worktree cleanup, shared-PR boundary |

`shared/skills/delegate/tests/expected-behaviors.md` records the skill's
expected behaviors.

### Related skills

- `/delegate-dev` (`.claude/skills/delegate-dev/SKILL.md`, `aitools`
  sessions): `aitools`-repo delegation rules, required-context sets,
  isolated-`HOME` prohibitions, checks, and direct-to-main temporary-index
  commits (`RFI e7bd-19`).
- `/scratch` (`shared/skills/scratch/SKILL.md`): how a delegate finds or
  creates its scratch directory.
- `/handoff` (`shared/skills/handoff/SKILL.md`): the session agent writes the
  handoff; no delegates and no artifacts unless the commander asks. Harness
  support, tests, quality criteria, and the accepting-agent walkthrough:
  `reference/handoff-reference.md`.
- `/mission-control` (`shared/skills/mission-control/SKILL.md`): monitor
  missions after they are launched. Launching stays with the delegating agent.
- `/planning` (`shared/skills/planning/SKILL.md`): session and batch strategy,
  RFI-to-brief fidelity, and subagent-first rationalizations. Not the
  delegation contract.
- `/glossary` (`.claude/skills/glossary/SKILL.md`, `aitools` sessions):
  governed terms `delegate`, `delegating agent`, `delegation duty`,
  `mission brief`, `after action review`.

## `/delegate` changelog history

Preserved from `shared/skills/delegate/SKILL.md` and retired
`references/aitools-repo.md`. Versions `v2.0`–`v2.9` record the pre-split
skill; later versions record the progressive-disclosure split and subsequent
overhauls.

- **Version 2.0** (2026-10-26): commander decision merged the shared mission
  packet into the body of `/delegate`.
- **v2.1** (2026-11-13, S3-Clean): removed the protected-file list and the
  pointer to the deleted `aitools` sources-of-truth rule; `"Review after"`
  covers every change (D-DEL5).
- **v2.2** (2026-11-14, `38dc-08`): `"Environment limits"` gained delegate
  identity and control (description as name-to-`agentId` link, transcript
  path, `TaskStop`, repeat hand-backs, background tasks); `"Verifying what
  comes back"` pointed to the delegate transcript.
- **v2.3** (2026-11-14, `38dc-12`, `38dc-26`): `"In the aitools repo"` checks
  named the `.ps1` twins for Windows, cited Windows test practice, and cleared
  pre-existing check failures.
- **v2.4** (2026-11-14, `38dc-25`): `"Environment limits"` updated from
  Claude Code 2.1.325 probes (repeat hand-back refusals, `TaskStop` by main
  session, subagent inheritance, level-3 tool set); `"In the aitools repo"`
  stopped claiming every `aitools` rule and skill deploys to user scope.
- **v2.5** (2026-11-15, session `dbd05b0c`): required verbatim mission
  objectives in the prompt (D-DEL8), immediate blocker reporting (D-DEL9),
  recursive verbatim objectives, and a Mission Brief section in the prompt
  skeleton.
- **v2.6** (2026-11-15, session `dbd05b0c`, issue `#180`): mission brief moved
  to its own file (D-DEL10), unstructured context stayed in the prompt body
  (D-DEL12), `/delegate` loaded at start (D-DEL13), final report became an AAR
  (D-DEL11), and permission denials standardized on `WRITE_BLOCKED`.
- **v2.7** (2026-12-08, `7141-23-delegate-gaps`): added D-DEL14 stopped- or
  unclear-mission evidence recovery and prompt-turn end gate; updated
  `"Environment limits"` for Claude Desktop 2.1.335 session stops and
  foreground level-1 launches (`reference/tool-ops-claude-code.md` items `#37`
  and `#38`).
- **v2.8** (2026-12-10, `1d6c-8-antigravity-ops`): added Antigravity
  equivalents (`Conversation ID`, `invoke_subagent`, `jq` transcripts,
  mandatory `send_message` hand-back, `read_file` 800-line / 46,080-byte
  continuation, Option (b) depth, self-enforced hooks, no `Co-Authored-By:`
  line); fixed duplicate D-DEL6 numbering across all four precedence levels;
  broadened `/tool-ops` references to Claude Code, Cursor, and Antigravity.
- **v2.9** (2026-12-10, `baf2-8`, remediated by `1d6c-17-fix-pr210`): added
  Grok Build specifics (`Task`, `model` argument, `$GROK_SESSION_ID`,
  root-session transcripts queried via `jq`/Python/Perl, `SendToAgent`,
  `env -i` isolation, whole-file `.claude/rules` loading, depth 5); restored
  the Claude Code skill-loading fallback; updated direct-to-main hashing with
  `git hash-object -w` before `--cacheinfo`.
- **v3.0** (2026-12-11): split into `<20 KB` harness-neutral core plus 5
  progressive-disclosure references (`claude-code.md`, `grok-build.md`,
  `antigravity.md`, `prompt-skeleton.md`, and `aitools-repo.md`); inlined
  `send_message` hand-back triggers; Option (b) satisfied D-DEL15; completed
  `PERMISSION_DENIED` -> `WRITE_BLOCKED` migration.
- **v3.1** (2026-12-19): condensed core prose while keeping v3.0 doctrine
  unchanged.
- **v3.2** (2026-12-19): rewrote description and reader order; moved harness
  limits, tool names, and repo-only duties into references; made core wording
  repo-neutral; added common-failures table, short example, and
  `evals/evals.json`; standardized nested-mission names.
- **v3.6** (2026-12-19): unified startup order (brief first, then RC IDs with
  `/delegate` as RC001); defined always-required items (`/delegate`, named
  `.md` files, scoped rule base directories, `/scratch`, skills front matter);
  retired `delegation-read-list.md`.
- **v3.7** (2026-12-19): prompt reminds always-on items and references brief
  RC IDs instead of repeating lists; path rule standardized on repo- or
  user-relative paths; moved shipping recipe to `references/shipping.md`;
  reduced standing orders to a restatement line.
- **v3.8** (2026-12-20): pointed live harness ops citations to deployed
  `~/.aitools/reference/tool-ops-<harness>.md` paths.
- **v3.9** (2026-12-30, `Me7bd-014`): integrated `#270` (5-harness single-owner
  rule delivery, Option AGY-Direct native `<user_rules>`, Check-Context-Before-
  Read + `modified_rules:`, Leaf Read-Only Option (b), post-compaction
  brief-plus-delta, `Partial read` EOF scoping, `[compat.cursor]` false for
  Grok Build, `~/.cursor/AGENTS.md` exclusion), `#269` (10-element scorer
  alignment, `Skill overrides:` contradiction guard, level >= 2 all-ancestor
  transcripts, Exclusive-Worktree Operations, `Transcript spot-checks`,
  zero-semicolon `jq` spot-check), `#268` (repo-neutral Antigravity commit
  attestation and distinct root `Agent-Session`), `#259` (overridable shipping
  defaults, `pr_contract:`, `--match-head-commit`, post-merge worktree cleanup,
  shared-PR shipping boundary), D-DEL6 four precedence levels (combined level
  2), and `RFI e7bd-19` relocation of `aitools`-repo guidance to project skill
  `.claude/skills/delegate-dev/SKILL.md` (with changelog moved here).

## Hooks

Canonical sources live under `shared/hooks/`. `deploy-harness` copies the tree
to `~/.aitools/hooks/`. `scripts/register-hooks.py` registers
`shared/hooks/dispatch.py` into each harness (`reference/harness.md`;
`shared/hooks/hooks-manifest.json`). `dispatch.py` is the multiplexed entry
point: it adapts the native event, runs the manifest-selected hooks, and writes
the harness wire format (`shared/hooks/dispatch.py`).

Rollout is observe-then-enforce (`.claude/rules/hook-rollout.md`). Current
modes are in `shared/hooks/hooks-manifest.json`.

### Skills list — `subagent-skills-list` (D-DEL15)

Module: `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`, invoked via
`shared/hooks/dispatch.py`. Strictly child-scoped: never on parent `PreToolUse`
(`subagent_skills_list.py` intent).

On a child start it discovers existing skill roots, reads each `SKILL.md`
frontmatter, and injects a `[skills-list]` block: each skill's name,
description, and `SKILL.md` directory. Descriptions shrink on a `160..60, 0`
ladder so the block fits a 9,000-character budget; if that is still over
budget, entries drop from the tail of the listed set (`BUDGET_CHARS`,
`_DESC_CAPS`, `_format_skills_text` in `subagent_skills_list.py`). Scan depth
is 3 (`MAX_SCAN_DEPTH`). The list says what exists. The delegation prompt still
names every skill the delegate must load, with its `SKILL.md` path (`/delegate`
element 3; `shared/rules/delegation.md`).

**Roots, in precedence order** (`_discover_roots` in `subagent_skills_list.py`):

1. Project: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
   `<repo>/.cursor/skills/`, `<repo>/.agents/skills/` (retired-manifest check
   off; skipped when project root equals `HOME`)
2. User / harness: `~/.claude/skills/`, `~/.aitools/skills/`,
   `~/.cursor/skills/` (retired names from
   `~/.aitools/skills/.aitools-skills-manifest` are dropped)
3. Grok: `$GROK_HOME/skills/` and `$GROK_HOME/bundled/skills/`, else
   `~/.grok/skills/` and `~/.grok/bundled/skills/`
4. Antigravity: `~/.gemini/config/skills/`, skills of enabled plugins under
   `~/.gemini/config/plugins/`, and `~/.gemini/antigravity/builtin/skills/`

**Manual gather-yourself fallback (D-DEL15, moved from `delegation.md` per
Commander RFI 12)**: If context has neither a `[skills-list]` block nor a
parent-supplied Option (b) compact skills list (hook not deployed, not
delivered, or failed), list `SKILL.md` files one to three levels down in each
existing directory below, read `name` and `description` in frontmatter, and
read the `SKILL.md` of every skill the task needs:

- Repo skills: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
  `<repo>/.cursor/skills/`, `<repo>/.agents/skills/`
- Harness skills (`aitools` and Superpowers): `~/.aitools/skills/`,
  `~/repos/superpowers/skills/` (when installed — the hook does not scan
  `~/repos/superpowers/skills/`, while this manual fallback does)
- User skills: `~/.claude/skills/`, `~/.cursor/skills/`, `~/.grok/skills/`,
  `~/.grok/bundled/skills/`, `~/.gemini/config/skills/`

On Windows, user and harness directories live under `%USERPROFILE%\` (for
example `%USERPROFILE%\.aitools\skills\` and
`%USERPROFILE%\.gemini\config\skills\`). If the hook cannot build the list, the
`[skills-list]` block names the directories that exist and tells the delegate
to gather the list (`_fallback_text` in `subagent_skills_list.py`; D-DEL15).

**Per-harness delivery** (`shared/hooks/hooks-manifest.json`):

| Manifest id | Harness | Event | State |
| --- | --- | --- | --- |
| `subagent-skills-list` | Claude Code | `subagent_start` | injects the `[skills-list]` block when the subagent starts (`evaluate` in `subagent_skills_list.py`; `RELEASE_NOTES.md` v0.79.0) |
| `subagent-skills-list-grok` | Grok Build (`grok-tui`) | `post_tool_use` | A Grok Build subagent gets no skills list at launch (`reference/tool-ops-grok-build.md`). The hook header states that Grok Build delivers no SubagentStart context (`subagent_skills_list.py`). The same module adds the block to the first child tool-call result, once per subagent, via an atomic `O_EXCL` marker (`_claim_grok_child_delivery`). No tool call -> no block. Isolated measurement: grok 2.0.15 (`RELEASE_NOTES.md` v0.79.0) |
| `subagent-skills-list-antigravity` | Antigravity | `pre_model` (code also accepts `session_start`) | registered with `antigravity_enabled: false` until a live canary confirms child firing; `evaluate` returns silent allow while that flag is false, and on `pre_model` only when `invocation_num == 0` (`hooks-manifest.json`; `subagent_skills_list.py`) |

Always allow (exit 0). Fail mode open (`hooks-manifest.json`). Telemetry
`src: "ssl"` (`subagent_skills_list.py` intent).

Option (b) reconciliation (RFI `1d6c-6`): a parent-supplied compact skills list
in brief `required-context` satisfies D-DEL15. The delegate then skips the
manual directory scan unless the mission is a harness audit or needs a
directory the list does not cover (`shared/rules/delegation.md`; `/delegate`
"required-context").

### Delegation duty guard — `delegation-duty-guard`

Module: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`. PreToolUse on
capability `subagent`. Manifest harnesses: Claude Code, Antigravity, Cursor,
Grok Build, Codex. Mode: observe on every listed harness
(`hooks-manifest.json`).

On a subagent launch it reminds the caller to load `/delegate` and scores
`event.prompt` against all ten `/delegate` elements via
`shared/hooks/ait_hooks/lib/delegation_scorer.py` (expanded from 8 to 10
elements in `Me7bd-011` / PR #277; `origin/main` stays at 8 elements until
PR #277 merges): `identity`, `rules`, `skills`, `OL`, `transcripts`,
`conflict`, `WRITE_BLOCKED`, `md-prefix`, `brief`, `scratch`
(`delegation_scorer.py` `ALL_ELEMENTS`), plus non-blocking `#269`/`#270`
advisories (`Skill overrides: none.` shipping contradictions, level >= 2
distinct ancestor transcript counts, and unnegated foreign
`~/.cursor/AGENTS.md` references). Telemetry `src: "ddg"`
(`delegation_duty_guard.py` intent). Observe mode never blocks
(`.claude/rules/hook-rollout.md`).

The `model-policy` check (decision D-DEL17; it replaces the D-DEL16 design of
`rfcs/0008-verification-quality-pipeline.md` "Amendment 2026-12-30", A.3.2)
runs on Claude Code `Agent` and `Task` launches only. It compares the call with
`config.model_policy` of the guard's manifest entry (`model` `opus`, `effort`
`high`, superseded agent types `code-delegate` and `rfc-delegate`) and reads
`ANTHROPIC_DEFAULT_OPUS_MODEL` from the hook's environment. Each finding
(`no-model`, `other-model`, `superseded-type`, `other-effort`, `alias-unset`,
`alias-other`) adds one advisory line `model policy (D-DEL17): ...`; the
`delegation` event gains `d.model_policy`. It never blocks, in any mode:
`rfcs/0008-verification-quality-pipeline.md` "Amendment 2026-12-31".

Capability tool names (`hooks-manifest.json` `capabilities.subagent`): Claude
Code `Agent|Task`, Antigravity `invoke_subagent`, Cursor `Task`, Grok Build
`spawn_subagent`, Codex `Agent`.

Reminder text (`delegation_duty_guard.py` `REMINDER`, updated in `Me7bd-011` /
PR #277): load and follow `/delegate` before every subagent or workflow launch,
and pass that duty down recursively — zero path listings (`#270`), quiet on
clean 10/10 launches (`#271`).

### Workflow delegation guard — `workflow-delegation-guard`

Script: `shared/hooks/legacy/workflow-delegation-guard.sh`,
`runner: "subprocess"` via `dispatch.py`. PreToolUse matcher `Workflow|Execute`
on Claude Code and Grok Build. Mode: observe (`hooks-manifest.json`). Legacy
bash hook, exempt via `HAK-12` (`reference/cross-platform-detail.md`).

Claude Code fires one PreToolUse(Workflow) with the whole script; Grok Build
fires one PreToolUse(Execute) with the cell. No event fires per `agent()` or
`host.agent()` call, so the hook parses the script
(`workflow-delegation-guard.sh` intent). A Perl lexer finds each `agent()` call
site in a Workflow script and each `host.agent()` call site in an Execute cell,
then scores each prompt with parity to `delegation_scorer.py`. Workflow
`tool_input.script` or `scriptPath`; Execute `tool_input.code`. Parse cap
512 KB. Observe: reminder plus per-call-site summary on stdout
`additionalContext` (Claude Code, 4,000-character cap) and stderr. Enforce (not
current): exit 2 when any checked prompt misses an element
(`workflow-delegation-guard.sh`).

Antigravity `run_workflow` is a workflow capability in the manifest, but this
subprocess hook is registered only for Claude Code and Grok Build
(`hooks-manifest.json`).

### Blocked subagent types — `blocked-subagent-guard`

Module: `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`. PreToolUse on
`subagent`, Claude Code. Mode: Claude Code enforce, default observe
(`hooks-manifest.json`). Denies built-in types `claude-code-guide` and
`Explore` unless `config["blocked_types"]` overrides
(`blocked_subagent_guard.py` intent). Claude Code deny is exit 0 plus
`permissionDecision: "deny"` (`.claude/rules/hook-rollout.md`).

### Adjacent guards named by the delegation rule

When delegation hooks are not deployed or run in observe mode, agents
self-enforce the active guards `standing-order-guard`, `delegation-duty-guard`,
`glossary-skill-guard`, and `sh-file-fixup` (`shared/rules/delegation.md`
"Standing invariants"). Those first, third, and fourth hooks are not
delegation-specific; their sources are
`shared/hooks/ait_hooks/hooks/standing_order_guard.py`,
`shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, and
`shared/hooks/ait_hooks/hooks/sh_file_fixup.py`.

### Tests

- `tests/hooks/test-delegation-duty-guard.sh`
- `tests/hooks/test-workflow-delegation-guard.sh`
- `tests/hooks/test-subagent-skills-list.sh`
- `tests/hooks/test-ait-hooks-guards.py`
- `tests/harness-db/test-delegation-score.py`

## Cross-references

Repo-relative paths:

- `shared/rules/delegation.md`
- `shared/rules/subagent-first.md`
- `shared/rules/scratch.md`
- `shared/rules/prompt-turn.md`
- `shared/skills/delegate/SKILL.md`
- `shared/skills/delegate/references/claude-code.md`
- `shared/skills/delegate/references/grok-build.md`
- `shared/skills/delegate/references/antigravity.md`
- `shared/skills/delegate/references/prompt-skeleton.md`
- `shared/skills/delegate/references/shipping.md`
- `shared/skills/delegate/tests/expected-behaviors.md`
- `.claude/skills/delegate-dev/SKILL.md`
- `shared/skills/scratch/SKILL.md`
- `shared/skills/handoff/SKILL.md`
- `reference/handoff-reference.md`
- `shared/skills/mission-control/SKILL.md`
- `shared/skills/planning/SKILL.md`
- `.claude/skills/glossary/SKILL.md`
- `shared/hooks/dispatch.py`
- `shared/hooks/hooks-manifest.json`
- `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`
- `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`
- `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`
- `shared/hooks/ait_hooks/lib/delegation_scorer.py`
- `shared/hooks/legacy/workflow-delegation-guard.sh`
- `shared/hooks/ait_hooks/hooks/standing_order_guard.py`
- `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`
- `shared/hooks/ait_hooks/hooks/sh_file_fixup.py`
- `scripts/register-hooks.py`
- `tests/hooks/test-delegation-duty-guard.sh`
- `tests/hooks/test-workflow-delegation-guard.sh`
- `tests/hooks/test-subagent-skills-list.sh`
- `tests/hooks/test-ait-hooks-guards.py`
- `tests/harness-db/test-delegation-score.py`
- `reference/rules.md`
- `reference/skills.md`
- `reference/harness.md`
- `reference/scratch-reference.md`
- `reference/tool-ops-claude-code.md`
- `reference/tool-ops-grok-build.md`
- `reference/tool-ops-antigravity.md`
- `reference/cross-platform-detail.md`
- `reference/README.md`
- `.claude/rules/hook-rollout.md`
- `rfcs/0006-delegation-architecture.md`
- `rfcs/0008-verification-quality-pipeline.md`
- `RELEASE_NOTES.md`
- `CLAUDE.md`
