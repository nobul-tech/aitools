# Hook Rollout

**Intent**: **Purpose**: Document the framework for safely deploying
detection hooks using graduated rollout. **Scope**: What release
engineering principles we adopted and why. NOT the operational
deployment steps or enforcement state table (those are in
`@.claude/rules/hook-rollout.md`). **Audience**: Agents building new
hooks, framework adoption work.

## Source Discipline

Release engineering — canary deployment and graduated rollout. Deploy
to a small scope first, verify behavior, then widen. Applied to hooks:
observe first, then enforce.

## How We Adopted It

- **Observe-then-enforce** → hooks deploy in observe mode (log and emit
  advisory context without blocking), graduating to enforce after zero
  false positives
- **Per-harness and per-check granularity** → `shared/hooks/hooks-manifest.json`
  (v2.0) declares a per-harness `mode` map on each guard hook (allowing
  Claude Code to stay at `enforce` while newly onboarded harnesses —
  Antigravity, Cursor, Grok TUI, Codex, Gemini CLI — start at `observe`
  with `default: "observe"`, `HAK-11`); multi-check guards such as
  `standing_order_guard.py` also support per-check mode overrides
  (`check_modes`) while honoring hook-level `observe` safety
- **Pre-deploy verification** → Python `unittest` / `py_compile` (plus
  `bash -n` for `legacy/` scripts) + per-harness smoke and violation tests
  through `@shared/hooks/dispatch.py` before any deployment, including
  Antigravity's strict `exit 0` + `{"decision":"deny","reason":"..."}`
  protojson contract (`exit 2` fails open on Antigravity)
- **Reset to observe** → new patterns, widening logic changes, any
  supported harness upgrade, or onboarding a new harness resets the
  affected harness or check to observe for re-verification (`HAK-11`)

## How It's Maintained

- Per-harness `mode` maps in `@shared/hooks/hooks-manifest.json` and the
  enforcement state table in `@.claude/rules/hook-rollout.md` track current
  mode per harness and check
- Observe delivery follows each harness's egress contract: Claude Code
  delivers observe context on stdout (`hookSpecificOutput.additionalContext`),
  while Antigravity queues `PreToolUse`/`PostToolUse` observe context into
  `.pending-context.jsonl` and drains it on the next `PreInvocation`
  `injectSteps`
- Log and telemetry review (`~/.aitools/logs/hook-dispatch.log`,
  `<session dir>/events.jsonl`) identifies false positives before promotion
- Mode promotion requires zero false positives across the observation window

## Implementing Artifacts

- `@.claude/rules/hook-rollout.md` (operational rule + state table)
- `@.claude/rules/hook-lifecycle.md` (source of truth, deployment, adopt, and retirement lifecycle)
- `@shared/hooks/hooks-manifest.json` (v2.0 multi-harness registration manifest and per-harness `mode` maps)
- `@shared/hooks/dispatch.py` (multiplexed cross-harness CLI dispatcher)
- `@shared/hooks/ait_hooks/hooks/standing_order_guard.py` (primary shell guard using per-harness and per-check rollout modes)
- `@shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` (universal subagent delegation-duty observe hook)
- `@shared/hooks/legacy/workflow-delegation-guard.sh` (subprocess workflow delegation-duty observe hook for Claude Code / Grok TUI)
- `~/.aitools/logs/hook-dispatch.log` (dispatcher and hook diagnostics) and `<session dir>/events.jsonl` (hook telemetry)

## Cross-References

- Framework registry: `/frameworks` skill
- Three-layer governance: `@reference/framework-three-layer-governance.md`
