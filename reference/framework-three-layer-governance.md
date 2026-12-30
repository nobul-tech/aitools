# Three-Layer Governance

## Intent

### Purpose

Document the organizing principle for all aitools governance: prevention,
detection, and audit as layered defense.

### Scope

What the layers are, why three, how they interact, and how new governance
capabilities are assigned to layers. NOT the operational details of any
specific layer (those live in the implementing artifacts).

### Audience

Agents designing new governance features, framework adoption work.

## Source Discipline

Quality management — layered defense (defense in depth). Each layer
catches what the previous missed. No single layer is expected to be
complete.

## The Three Layers

| Layer | When | Mechanism | Catches |
|-------|------|-----------|---------|
| Prevention | Every session, before issues are created | Rules in context, skills loaded on demand | Stops issues by showing the right way |
| Detection | During tool calls and session events | Hooks firing in real-time | Issues as they happen, blocking or warning |
| Audit | After push, in CI, and on demand | `scripts/check-post-push.sh`, CI (`.github/workflows/check.yml`), `/incident` skill | What slipped through both layers |

**Rule-skill governance**: Rules govern and enforce process; skills
implement it. Rules are always in context (governance rules carry no
`paths:` frontmatter) and contain trigger directives
stating WHEN to invoke their corresponding skill. Claude Code honours
`paths:`: a rule with `paths:` loads only once a matching file is read
(`@reference/tool-ops-claude-code.md` item #28). Grok Build loads every
`.claude/rules` `*.md` whole; `paths:` does not scope that load. In Grok Build,
`.cursor/rules` `.mdc` `globs:` scope loading only as a description stub (never
auto-attaching the body on file edit; `@reference/tool-ops-grok-build.md`
"Context sources and switches" and `@reference/rules.md` "How the tools load
rules"). Antigravity does not auto-load `.claude/rules/` or `.cursor/rules/`;
instead, `setup-user-antigravity` deploys `~/.gemini/config/AGENTS.md` (from
`~/.aitools/instructions/USER.md`) and fans `shared/rules/*.md` into
`~/.gemini/config/rules/*.md` with `trigger: always_on` (subject to
Antigravity's 24,000-byte per-file cap and 60,000-byte advisory aggregate
check; `@reference/tool-ops-antigravity.md`).
The skill provides the governed process (loaded on demand). This is the
primary enforcement mechanism in the prevention layer. Hook messages
reference skills to close the detection-to-prevention remediation loop,
translated per harness by `@shared/hooks/dispatch.py` and the adapters in
`shared/hooks/ait_hooks/adapters/`: on Claude Code, a blocking hook
(exit 2) sends them on stderr and an observe-mode hook (exit 0) sends
stdout JSON `hookSpecificOutput.additionalContext`, because Claude never
sees stderr from a hook that exits 0 (`@reference/tool-ops-claude-code.md`
item #34); on Antigravity, hooks always exit 0 with strict camelCase
protojson (`{"decision":"deny","reason":"..."}` to block — `exit 2` fails
open) and queue `PreToolUse`/`PostToolUse` observe context into
`.pending-context.jsonl` for single-drain `PreInvocation` `injectSteps`
delivery because `PreToolUse` has no context-injection channel
(`@reference/tool-ops-antigravity.md`).

A rule without a trigger directive for its skill is a governance gap.
A skill without a corresponding rule trigger is ungoverned process —
it exists but nothing enforces its use. See
`@reference/framework-governed-data-access.md` for the full pattern.

## Layer Assignment

When adding a new governance capability:

- **Can it be taught?** → Prevention (rule or skill)
- **Can it be detected in real-time?** → Detection (hook)
- **Does it require deep analysis?** → Audit (skill with
  `disable-model-invocation: true`)

Most capabilities start as prevention (rule), graduate to detection
(hook) when violations recur, and are verified by audit.

## How It's Maintained

- New rules/skills/hooks are assigned to layers at creation time
- `@.claude/rules/hook-rollout.md` governs how detection hooks
  graduate from observe to enforce
- Verify that all three layers are functioning
  <!-- TODO(incident): no owner since /audit was removed -->
- `@plans/governance-and-compliance-framework.md` tracks the
  implementation roadmap

## Registry Convention

The three-layer governance principle extends to how structured data
is organized in the harness. Every registry follows a three-layer
pattern that mirrors the governance layers:

| Governance Layer | Registry Layer | Always available? |
|-----------------|---------------|-------------------|
| Prevention (rules in context) | Rule (intent, always in context) | Yes |
| Audit (on demand) | Skill (access layer, on demand) | On demand |
| — | JSON (source of truth) | On read |

**Rule** (`.claude/rules/<name>.md`) — always in context, states
intent: what the registry is, why it matters, when to check it.
References the JSON and skill. Contains no data that can drift.

**Structured data** (`registries/<name>.json`) — single source of truth.
Machine-readable, so it can be validated.
<!-- TODO(incident): no owner since /audit was removed -->
Schema documented in the rule. Must include `meta.intent` with purpose, scope,
and audience fields.

**Skill** — loads the JSON on demand and presents it with its process
(`/incident`, `/frameworks`, `/glossary`, `/tool-registry`, `/tool-ops`).
Sub-agents may not receive every skill or rule (in Claude Code, they get what
loads from the session's working directory, not their worktree:
`@reference/tool-ops-claude-code.md` item #5; in Antigravity, `self` subagents
automatically inherit deployed global `<user_rules>`
(`~/.gemini/config/AGENTS.md` and `~/.gemini/config/rules/*.md`), while project
`.claude/rules/` and Claude-scope skills still require explicit paths in the
delegation prompt: `@reference/tool-ops-antigravity.md`); delegation prompts
name them (user rule `delegation.md`). Each registry skill both reads and
writes.

**Per-entry reference files** (`reference/<concept>-*.md`) — when
entries have enough detail to stand alone. Frameworks and tools
warrant per-entry files. Simple incident entries stay in JSON only;
framework-level incidents that went through the full DTCC (steps 4-6)
get a reference file.

### Naming

- Rule: `.claude/rules/<registry-name>.md`
- Data: `registries/<name>.json`
- Skill: one per registry, named for the user's mental model (`/incident`,
  `/frameworks`, `/glossary`, `/tool-registry`, `/tool-ops`)
- Per-entry reference: `reference/<concept>-<name>.md`
  (e.g., `framework-incident-governance.md`, `tool-ops-claude-code.md`,
  `incident-020-process-discipline.md`)

### Schema

- Every JSON registry has a `meta` object with: `governance` (rule
  path), `intent` (purpose/scope/audience), `lastUpdated`
- Entry schemas are registry-specific, documented in the rule
- Schema changes are written as a version and committed; the commit
  or PR body lists each old -> new under "Review after", and the
  commander reviews after (D-DEL5, user rule `delegation.md`)
- Validate required fields, valid enums, and sequential IDs where
  applicable <!-- TODO(incident): no owner since /audit was removed -->

### Maintenance

- `lastUpdated` in meta updated on every change
- Rule references the skill for access and the JSON for data
- Skill reads the JSON at invocation time (no stale cache)
- Validate schema compliance and cross-reference integrity
  <!-- TODO(incident): no owner since /audit was removed -->
- Write skills validate before writing

### Current registries

The registry list is maintained in the framework registry (`/frameworks`
skill); `@.claude/rules/frameworks.md` governs the pattern, not the instances.

## Three-Layer Completeness

Every governance mechanism in the harness should have all three layers.
A mechanism with only prevention is a suggestion. A mechanism with
prevention and detection is enforced. A mechanism with all three is
governed.

### Rule-skill governance (canonical example)

| Layer | Mechanism | What it does |
|-------|-----------|-------------|
| Prevention | Trigger directive in rule | States WHEN to invoke the skill. Always in context. |
| Detection | PreToolUse hook on skill's data files | Fires when agent reads governed data directly, bypassing the skill process. |
| Audit | None (no owner) <!-- TODO(incident): no owner since /audit was removed --> | Verifies all rules with skills have trigger directives, and all skills with data files have detection hooks. |

A skill without a trigger directive in its governing rule is ungoverned
process — it exists but nothing enforces its use. A rule without a
detection hook has a single point of failure — if the agent ignores the
directive, nothing catches it.

### Access control (strongest enforcement)

Where possible, enforce process by controlling access rather than
advising it. Skills are APIs; governed JSON files are private data.
Three enforcement levels: training (rule says "use skill"),
monitoring (hook fires on access), access control (context removal
prevents access entirely). Agents without the governing context
receive restricted access via context injection — governed data
files are excluded, and a directive explains the observe-and-report
role.

### Framework completeness audit

When adopting or reviewing a framework, verify three-layer coverage:

| Question | If no |
|----------|-------|
| Does the rule contain trigger directives for its skills? | Prevention gap |
| Is there a hook that detects when governed process is bypassed? | Detection gap |
| Does an audit-layer check (a check script, a CI step) verify this framework's completeness? | Audit gap |

## Implementing Artifacts

- `@reference/harness.md` and this file (define the model)
- `@.claude/rules/*.md` and `@shared/rules/` (prevention layer; `shared/rules/`
  fans out to Claude Code, Cursor, and Antigravity)
- `@shared/skills/` and `@.claude/skills/` (prevention + audit)
- `@shared/hooks/dispatch.py`, `@shared/hooks/hooks-manifest.json`,
  `@shared/hooks/ait_hooks/`, and
  `@shared/hooks/legacy/workflow-delegation-guard.sh` (detection layer)
- `@plans/governance-and-compliance-framework.md` (implementation)

## Cross-References

- Framework registry: `/frameworks` skill
- Meta-framework: `@reference/framework-adoption.md`
- Incident governance: `@reference/framework-incident-governance.md`
