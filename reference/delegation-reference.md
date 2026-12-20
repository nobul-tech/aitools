# Delegation reference

**Intent**: **Purpose**: Catalog the delegation artifacts aitools supports —
rules, skills, and hooks — and hold the hook mechanics that the shared rule
`shared/rules/delegation.md` no longer carries. **Scope**: What each artifact
is, where it lives, and how the delegation hooks fire, score, and deliver.
Cites the source files. NOT the behavioral duties themselves
(`shared/rules/delegation.md`). NOT prompt composition (`/delegate`). NOT
hook rollout gates (`.claude/rules/hook-rollout.md`). **Audience**: Every
agent writing a delegation prompt, executing as a delegate, or changing a
delegation rule, skill, or hook, in any repo.

v1.0 (2026-12-19). A version, not a draft (D-DEL5).

The rule stays the always-loaded duty. This file is the inventory and the
implementation detail. Every claim below cites the file it comes from.

## Artifact map

| Kind | Artifact | Role |
|------|----------|------|
| Rule | `shared/rules/delegation.md` | Decisions D-DEL1–D-DEL15, trigger, three recursive prompt duties, D-DEL15 fallback, what the delegate owes back |
| Rule | `shared/rules/subagent-first.md` | Recursive default to delegate work that is more than a few quick turns |
| Rule | `shared/rules/scratch.md` | Session scratch directory, including the delegate's duty to create one |
| Skill | `shared/skills/delegate/SKILL.md` | Single body of delegation practice (D-DEL7) |
| Skill | `shared/skills/scratch/SKILL.md` | Scratch paths a delegation prompt must name |
| Skill | `shared/skills/handoff/SKILL.md` | Handoff is not delegated unless the commander asks |
| Reference | `reference/handoff-reference.md` | `/handoff` harness support, tests, quality criteria, accepting-agent walkthrough |
| Skill | `shared/skills/mission-control/SKILL.md` | Monitor running missions after launch |
| Skill | `shared/skills/planning/SKILL.md` | Session batching; not the delegation contract |
| Hook | `shared/hooks/ait_hooks/hooks/subagent_skills_list.py` | D-DEL15 skills-list injector |
| Hook | `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` | Remind and score subagent prompts |
| Hook | `shared/hooks/legacy/workflow-delegation-guard.sh` | Remind and score workflow / Execute prompts |
| Hook | `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` | Deny blocked subagent types |

## Rules

Shared rules deploy from `shared/rules/` to `~/.aitools/rules/`, then fan
out to Claude Code and Cursor / Grok Build. Antigravity reads them through
its bootstrap plugin (`reference/rules.md`).

### `shared/rules/delegation.md`

The only maintained delegation rule (commander, 2026-11-15;
`reference/rules.md` v1.5). It records D-DEL1 through D-DEL15, the
governing principle that a delegate starts with none of the caller's
conversation, the `/delegate` load trigger, the three instructions every
prompt must give, the D-DEL15 gather-yourself fallback, what the delegate
owes back, and the self-enforce duty when hooks are absent or in observe
mode. Hook file paths, events, matchers, budgets, and per-harness delivery
live in this reference, not in the rule.

D-DEL15 still requires the rule to name the skills-list hook and what it
does, and to tell a delegate that received no list to gather it
(commander, 2026-12-10, GB-5; `shared/rules/delegation.md` D-DEL15).

### Required context

The read-list contract now lives in `/delegate` "required-context".
Routine delegates get the always-required items: `/delegate`, named
`.md` files, scoped rule base directories, `/scratch`, and skills front
matter (RFI `1d6c-6`). A parent-supplied skills front-matter list
**satisfies D-DEL15** (`shared/rules/delegation.md`).

### `shared/rules/subagent-first.md`

Default to delegating work that is more than a few quick, low-context
turns, recursively, with a leaf-batch base case and a nesting-cap
fallback (`shared/rules/subagent-first.md`, RFI `1d6c-7a` / `1d6c-7b`).

### `shared/rules/scratch.md`

A delegate has no SessionStart scratch directory. The delegation prompt
names `<worktree>/.scratch/session-<name>/` (`shared/rules/scratch.md`;
`shared/skills/delegate/SKILL.md` "Naming conventions").

## Skills

User-level skills live in `shared/skills/` and deploy through
`~/.aitools/skills/` (`reference/skills.md`). Project skills in
`.claude/skills/` load only in aitools sessions.

### `/delegate` — `shared/skills/delegate/SKILL.md`

D-DEL3 and D-DEL7: `/delegate` is the single body of delegation practice.
The core file is the harness-neutral doctrine: ten prompt elements, the
mission-brief schema, shipping (D-DEL4), AAR hand-back (D-DEL11), D-DEL14
recovery, and recursion (`shared/skills/delegate/SKILL.md`). Load it
before every launch (D-DEL7, D-DEL13).

Progressive-disclosure references beside that `SKILL.md`:

| File | Contents |
|------|----------|
| `shared/skills/delegate/references/claude-code.md` | Claude Code launch, transcripts, limits |
| `shared/skills/delegate/references/grok-build.md` | Grok Build `Task` / `Execute`, depth 5, `SendToAgent` |
| `shared/skills/delegate/references/antigravity.md` | Antigravity launch, `send_message` hand-back, Option (b) and D-DEL15 |
| `shared/skills/delegate/references/aitools-repo.md` | aitools-repo paths, direct-to-main, checks |
| `shared/skills/delegate/references/prompt-skeleton.md` | Copy-paste prompt with all ten elements |

`shared/skills/delegate/tests/expected-behaviors.md` records the skill's
expected behaviors.

### Related skills

- `/scratch` (`shared/skills/scratch/SKILL.md`): how a delegate finds or
  creates its scratch directory.
- `/handoff` (`shared/skills/handoff/SKILL.md`): the session agent writes
  the handoff; no delegates and no artifacts unless the commander asks.
  Harness support, tests, quality criteria, and the accepting-agent
  walkthrough: `reference/handoff-reference.md`.
- `/mission-control` (`shared/skills/mission-control/SKILL.md`): monitor
  missions after they are launched. Launching stays with the delegating
  agent.
- `/planning` (`shared/skills/planning/SKILL.md`): session and batch
  strategy. Not the delegation contract.
- `/glossary` (`.claude/skills/glossary/SKILL.md`, aitools sessions):
  governed terms `delegate`, `delegating agent`, `delegation duty`,
  `mission brief`, `after action review`.

## Hooks

Canonical sources live under `shared/hooks/`. `deploy-harness` copies the
tree to `~/.aitools/hooks/`. `scripts/register-hooks.py` registers
`shared/hooks/dispatch.py` into each harness
(`reference/harness.md`; `shared/hooks/hooks-manifest.json`).
`dispatch.py` is the multiplexed entry point: it adapts the native event,
runs the manifest-selected hooks, and writes the harness wire format
(`shared/hooks/dispatch.py`).

Rollout is observe-then-enforce (`.claude/rules/hook-rollout.md`). Current
modes are in `shared/hooks/hooks-manifest.json`.

### Skills list — `subagent-skills-list` (D-DEL15)

Module: `shared/hooks/ait_hooks/hooks/subagent_skills_list.py`, invoked
via `shared/hooks/dispatch.py`. Strictly child-scoped: never on parent
`PreToolUse` (`subagent_skills_list.py` intent).

On a child start it discovers existing skill roots, reads each
`SKILL.md` frontmatter, and injects a `[skills-list]` block: each skill's
name, description, and `SKILL.md` directory. Descriptions shrink on a
`160..60, 0` ladder so the block fits a 9,000-character budget; if that
is still over budget, entries drop from the tail of the listed set
(`BUDGET_CHARS`, `_DESC_CAPS`, `_format_skills_text` in
`subagent_skills_list.py`). Scan depth is 3 (`MAX_SCAN_DEPTH`). The list
says what exists. The delegation prompt still names every skill the
delegate must load, with its `SKILL.md` path (`/delegate` element 3;
`shared/rules/delegation.md`).

**Roots, in precedence order** (`_discover_roots` in
`subagent_skills_list.py`):

1. Project: `<repo>/.claude/skills/`, `<repo>/.grok/skills/`,
   `<repo>/.cursor/skills/`, `<repo>/.agents/skills/` (retired-manifest
   check off; skipped when project root equals `HOME`)
2. User / harness: `~/.claude/skills/`, `~/.aitools/skills/`,
   `~/.cursor/skills/` (retired names from
   `~/.aitools/skills/.aitools-skills-manifest` are dropped)
3. Grok: `$GROK_HOME/skills/` and `$GROK_HOME/bundled/skills/`, else
   `~/.grok/skills/` and `~/.grok/bundled/skills/`
4. Antigravity: `~/.gemini/config/skills/`, skills of enabled plugins
   under `~/.gemini/config/plugins/`, and
   `~/.gemini/antigravity/builtin/skills/`

The hook does **not** scan `~/repos/superpowers/skills/`. The rule's
manual fallback does (`shared/rules/delegation.md`). On Windows, user and
harness homes are under `%USERPROFILE%\`.

If the hook cannot build the list, the `[skills-list]` block names the
directories that exist and tells the delegate to gather the list
(`_fallback_text` in `subagent_skills_list.py`; D-DEL15).

**Per-harness delivery** (`shared/hooks/hooks-manifest.json`):

| Manifest id | Harness | Event | State |
|-------------|---------|-------|-------|
| `subagent-skills-list` | Claude Code | `subagent_start` | injects the `[skills-list]` block when the subagent starts (`evaluate` in `subagent_skills_list.py`; `RELEASE_NOTES.md` v0.79.0) |
| `subagent-skills-list-grok` | Grok Build (`grok-tui`) | `post_tool_use` | A Grok Build subagent gets no skills list at launch (`reference/tool-ops-grok-build.md`). The hook header states that Grok Build delivers no SubagentStart context (`subagent_skills_list.py`). The same module adds the block to the first child tool-call result, once per subagent, via an atomic `O_EXCL` marker (`_claim_grok_child_delivery`). No tool call → no block. Isolated measurement: grok 2.0.15 (`RELEASE_NOTES.md` v0.79.0) |
| `subagent-skills-list-antigravity` | Antigravity | `pre_model` (code also accepts `session_start`) | registered with `antigravity_enabled: false` until a live canary confirms child firing; `evaluate` returns silent allow while that flag is false, and on `pre_model` only when `invocation_num == 0` (`hooks-manifest.json`; `subagent_skills_list.py`) |

Always allow (exit 0). Fail mode open (`hooks-manifest.json`). Telemetry
`src: "ssl"` (`subagent_skills_list.py` intent).

Option (b) reconciliation (RFI `1d6c-6`): a parent-supplied compact
skills list in the prompt satisfies D-DEL15. The delegate then skips the
manual directory scan unless the mission is a harness audit or needs a
directory the list does not cover (`shared/rules/delegation.md`;
`/delegate` "required-context").

### Delegation duty guard — `delegation-duty-guard`

Module: `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`.
PreToolUse on capability `subagent`. Manifest harnesses: Claude Code,
Antigravity, Cursor, Grok Build, Codex. Mode: observe on every listed
harness (`hooks-manifest.json`).

On a subagent launch it reminds the caller to load `/delegate` and scores
`event.prompt` against the eight `/delegate` v2.0 elements via
`shared/hooks/ait_hooks/lib/delegation_scorer.py`: `identity`, `rules`,
`skills`, `OL`, `conflict`, `WRITE_BLOCKED`, `access`, `md-prefix`
(`delegation_scorer.py` `ALL_ELEMENTS`). Telemetry `src: "ddg"`
(`delegation_duty_guard.py` intent). Observe mode never blocks
(`.claude/rules/hook-rollout.md`).

Capability tool names (`hooks-manifest.json` `capabilities.subagent`):
Claude Code `Agent|Task`, Antigravity `invoke_subagent`, Cursor `Task`,
Grok Build `spawn_subagent`, Codex `Agent`.

Reminder text (`delegation_duty_guard.py` `REMINDER`): load `/delegate`
before every Agent and Workflow call; the prompt must tell the delegate
to read every user- and project-scope rule and CLAUDE.md, load
`/delegate`, and pass both on.

### Workflow delegation guard — `workflow-delegation-guard`

Script: `shared/hooks/legacy/workflow-delegation-guard.sh`,
`runner: "subprocess"` via `dispatch.py`. PreToolUse matcher
`Workflow|Execute` on Claude Code and Grok Build. Mode: observe
(`hooks-manifest.json`). Legacy bash hook, exempt via `HAK-12`
(`reference/cross-platform-detail.md`).

Claude Code fires one PreToolUse(Workflow) with the whole script; Grok
Build fires one PreToolUse(Execute) with the cell. No event fires per
`agent()` or `host.agent()` call, so the hook parses the script
(`workflow-delegation-guard.sh` intent). A Perl lexer finds each
`agent()` call site in a Workflow script and each `host.agent()` call
site in an Execute cell, then scores each prompt with the same eight
elements. Workflow `tool_input.script` or `scriptPath`; Execute
`tool_input.code`. Parse cap 512 KB. Observe: reminder plus per-call-site
summary on stdout `additionalContext` (Claude Code, 4,000-character cap)
and stderr. Enforce (not current): exit 2 when any checked prompt misses
an element (`workflow-delegation-guard.sh`).

Antigravity `run_workflow` is a workflow capability in the manifest, but
this subprocess hook is registered only for Claude Code and Grok Build
(`hooks-manifest.json`).

### Blocked subagent types — `blocked-subagent-guard`

Module: `shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py`.
PreToolUse on `subagent`, Claude Code. Mode: Claude Code enforce, default
observe (`hooks-manifest.json`). Denies built-in types
`claude-code-guide` and `Explore` unless `config["blocked_types"]`
overrides (`blocked_subagent_guard.py` intent). Claude Code deny is exit
0 plus `permissionDecision: "deny"` (`.claude/rules/hook-rollout.md`).

### Adjacent guards named by the delegation rule

When delegation hooks are not deployed or run in observe mode, agents
self-enforce the active guards `standing-order-guard`,
`delegation-duty-guard`, `glossary-skill-guard`, and `sh-file-fixup`
(`shared/rules/delegation.md` Detection). Those first, third, and fourth
hooks are not delegation-specific; their sources are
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
- `shared/skills/delegate/references/aitools-repo.md`
- `shared/skills/delegate/references/prompt-skeleton.md`
- `shared/skills/delegate/tests/expected-behaviors.md`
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
- `reference/tool-ops-claude-code.md`
- `reference/tool-ops-grok-build.md`
- `reference/tool-ops-antigravity.md`
- `reference/cross-platform-detail.md`
- `reference/README.md`
- `.claude/rules/hook-rollout.md`
- `RELEASE_NOTES.md`
- `CLAUDE.md`
