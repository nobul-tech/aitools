# Reference

## Intent

### Purpose

Index every reference specification, framework background doc, deployment
spec, operational guide, checklist, and per-tool operational reference under
`reference/` so agents and maintainers locate detail behind `.claude/rules/`
and `shared/skills/`.

### Scope

Directory index of `reference/*.md`, `reference/harness-db-schema.sql`, and
`reference/evaluations/`, grouped by harness and frameworks, scripts and
deployment, and tools and agents. Excludes governed registries (reached
through their skills: `/tool-registry`, `/tool-ops`, `/incident`, `/glossary`,
`/frameworks`) and behavioral rules (`.claude/rules/`).

### Audience

Agents and maintainers looking up implementation detail, operational specs,
per-tool operations, or framework background in `aitools`, or adding a new
reference document.

## Harness and frameworks

| File | Topic |
|------|-------|
| `aitools.md` | Start here: one-page ASCII map of aitools (big picture, learning loop, repo map) |
| `harness.md` | Harness definition: the components and how they relate |
| `rules.md` | Rules: what a rule governs, the rule / skill / reference / registry layering, scopes, deployment to user scope |
| `skills.md` | Skills: what a skill is, the layering, anatomy, scopes, deployment to user scope and its cost |
| `framework-adoption.md` | Discovery-to-continuation cycle (DTCC) and the cross-reference convention |
| `framework-adversarial-review.md` | Adversarial review (red teaming, devil's advocacy, pre-mortem, key assumptions check): sources for checklist item 8 |
| `artifact-harvesting.md` | Artifact harvesting: source discipline, criteria and what the harvest hooks do |
| `framework-governed-data-access.md` | Skill-gated access to governed registries |
| `framework-governed-vocabulary.md` | Governed vocabulary: composition convention, glossary maintenance |
| `framework-hook-rollout.md` | Observe-then-enforce hook rollout |
| `framework-incident-governance.md` | Incident tracking (defect management) |
| `framework-incident-investigation.md` | Root-cause analysis: 5 Whys, Swiss cheese, barrier analysis |
| `framework-intelligence-types.md` | Intelligence types (observation, fact, assumption, finding, operational learning, proposal, RFI): doctrine sources and the adaptation |
| `framework-intent-documentation.md` | Intent statements: purpose, scope, audience |
| `framework-managed-file-deployment.md` | Configuration management behind managed file deployment |
| `framework-mission-command.md` | Mission command (disciplined initiative, backbrief, confirmation brief): sources for checklist items 2 and 4 |
| `framework-perspective-based-reading.md` | Perspective-based reading (Basili et al.): sources for checklist item 9 |
| `framework-provenance.md` | Provenance tracking: dependency chains, staleness, invalidation |
| `framework-request-for-information.md` | Request for information (construction and military RFIs): sources for session RFIs, checklist item 5 |
| `framework-three-layer-governance.md` | Prevention / detection / audit layers and the registry convention |
| `framework-tool-lifecycle.md` | Tool lifecycle: phases, gates, health flags |
| `framework-tool-ops.md` | Tool operations: SRE-grounded per-tool ops metadata |
| `harness-db-schema.sql` | SQLite schema for the session and harness databases (generated from `scripts/harness-db.py`; do not edit) |
| `harness-matrix.md` | Generated cross-harness capability, event, transport, and empirical status matrix (regenerated via `scripts/generate-harness-matrix.py --write`) |
| `hook-spec-template.md` | Authoring template and wire-contract spec for new `aitools` hooks (shipped `json-config` command hooks and the shipped OpenCode V2 `plugin-ts` async plugin, fail modes, observe-to-enforce graduation, privacy logging, and negative controls) |
| `incident-020-process-discipline.md` | Incident #20 discovery context (process discipline) |
| `prompt-turn-checklist.md` | The checklist every agent runs at each prompt turn: full spec of the shared rule `shared/rules/prompt-turn.md` (the condensed form agents load) and of the prompt-turn hook |
| `delegation-reference.md` | Delegation artifacts (rules, skills, hooks) and the hook mechanics moved out of `shared/rules/delegation.md` |
| `handoff-reference.md` | `/handoff` harness support, tests run, doctrine notes, delegate lookup, quality criteria, and the accepting-agent walkthrough after `/compact` |
| `scratch-reference.md` | `/scratch` directory identity, `.current-session`, harvester classification, harvest lifecycle, and standing-order-guard enforcement |
| `investigate-reference.md` | `/investigate` version history, worked Swiss cheese and timeline examples, dissemination destinations, near-miss logging, incident-registry field mapping, and follow-up ownership |
| `mc-reference.md` | `/mission-control` command catalog, snippets, transcript lookup, dashboard fields, running-estimate update pattern, and FRAGORD send methods |

## Scripts and deployment

| File | Topic |
|------|-------|
| `script-standards-detail.md` | Script standards: patterns, summary rows, error handling, exemptions |
| `logging.md` | Logging standard: location, rotation, format |
| `cross-platform-detail.md` | Cross-platform background: OS guards, Windows gotchas, PERLIO |
| `deploy-harness-fanout.md` | Deployed ASCII-art user-scope staging (`~/.aitools/`) and 5-harness fan-out map (Claude Code, Antigravity, Cursor / Grok Build, Codex, OpenCode V2), run order, presence guards, Antigravity Option AGY-Direct budget/collision flow, forbidden global paths, and verification commands |
| `managed-file-deployment.md` | Managed file deployment state machine, menus, return values |
| `artifact-manifests.md` | ASCII diagrams of rules, skills, hooks manifests plus reference and registry deployment |
| `managed-configuration.md` | User-scope JSON/TOML configuration, MCP registrations, and shell profile blocks |
| `managed-context.md` | User-scope instruction files (`CLAUDE.md`, staged `USER.md`, Antigravity `AGENTS.md`/rules, Cursor `user-preferences.mdc`): sources, rendering, review, adopt-back |
| `user-repo.md` | Dotprofile repo pattern, profile/config schemas, session archive |
| `ait-shellintegration.md` | Shell integration and PATH ownership (managed login-profile block) |
| `plan-execution-detail.md` | Sub-agent execution pattern and error-handling audit checklist |
| `smoke-test-pattern-detail.md` | Running setup scripts as smoke tests (redirect-and-check) |
| `pre-commit-checklist.md` | Pre-commit checklist (`check-pre-commit`) |
| `pre-push-checklist.md` | Pre-push checklist (`check-pre-push`) |
| `post-push-checklist.md` | Post-push checklist (`check-post-push`) |
| `path-targeted-hooks-analysis.md` | 2026-03-13 analysis of path-targeted PreToolUse hooks |

## Tools and agents

| File | Topic |
|------|-------|
| `tool-registry.md` | DEPRECATED (T-Q7): use the `/tool-registry` skill |
| `tool-dependencies-and-order.md` | Managed tool dependency matrix, ASCII dependency/execution-order graphs, and ordering hazards |
| `tool-evaluation-criteria.md` | Tool evaluation framework and lifecycle phases |
| `tool-evaluation-playbook.md` | Install method discovery process |
| `tool-support-decision-tree.md` | The decision tree every tool setup script follows (design; implementation status at the top) |
| `tool-ops-antigravity.md` | Antigravity operations: quick tool mapping, global rule auto-load (7/9), Option AGY-Direct native delivery (bootstrap retired), delegation, transcripts, hooks contract |
| `tool-ops-claude-code.md` | Claude Code operations: version dependencies, session behavior, workarounds |
| `tool-ops-codex.md` | OpenAI Codex CLI operations: RFC-0017 cli vs desktop qualification, ~/.codex/{AGENTS.md,config.toml} fan-out, Starlark .rules warning, hooks contract, dual-platform verification |
| `tool-ops-grok-build.md` | Grok Build (the agent CLI; formerly the Cursor CLI) operations, plus the Cursor IDE sections kept from its earlier name: user rule files, loader behaviour, ignore files, verification |
| `tool-ops-opencode.md` | OpenCode CLI V2 operations: RFC-0017 per-surface qualification, V2 shared daemon, `~/.opencode/` guard, Option C `plugin-ts` hook bridge, Code Mode `execute` canary |
| `tool-ops-google-chrome.md` | Google Chrome for chrome-devtools-mcp, Claude Code web args (D-CHR1-3) |
| `evaluations/` | Dated install-method evaluation records (`/tool-eval`) |
| `cursor-practices.md` | Cursor rules system, MCP config, CLI, skills |
| `agentic-framework.md` | `invoke_ai` / `Invoke-AI`: speed and permission tiers, retries, telemetry |
| `agentic-prompt-patterns.md` | Prompt patterns for AI CLI calls in scripts |
| `claude-code-effectiveness.md` | Historical copy (2026-02/03) of the effectiveness tracker; the maintained one is the dotprofile `claude/effectiveness.md` |
| `do-what-feels-right.md` | The original failure-mode briefing, preserved verbatim |
