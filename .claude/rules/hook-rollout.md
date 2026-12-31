---
paths:
  - scripts/**
  - deploy/**
  - shared/**
  - reference/**
  - plans/**
  - rfcs/**
  - .claude/rules/**
  - .cursor/rules/**
  - CLAUDE.md
  - RELEASE_NOTES.md
  - ROADMAP.md
  - README.md
---

## Hook Rollout Practice (this repo)

### Intent

#### Purpose

Require every `PreToolUse` hook and newly onboarded harness to complete an
observe-then-enforce cycle and pre-deploy verification before blocking.

#### Scope

Rollout phases (observe, review, enforce), pre-deploy smoke/violation/exemption
verification, observe-reset triggers, 1+ week review checklist, current
per-harness enforcement table, telemetry paths, and cross-harness rule loading.

#### Audience

Agents and maintainers adding, modifying, or promoting hooks in `shared/hooks/`.

All `PreToolUse` hooks — and every newly onboarded harness (`HAK-11`) — must go
through an observe-then-enforce cycle before blocking.

### Phases

1. **Observe** (1+ week): Set the harness entry in `hooks[].mode` inside
   `@shared/hooks/hooks-manifest.json` (or an individual check in
   `DEFAULT_CHECK_MODES` / `config.check_modes` in
   `@shared/hooks/ait_hooks/hooks/standing_order_guard.py`) to `"observe"`.
   The hook logs `[WOULD-BLOCK]` entries to `~/.aitools/logs/<hook-name>.log`,
   emits telemetry (`hook_warn` / `delegation`) to `<session dir>/events.jsonl`,
   delivers non-blocking context via the harness adapter, and never blocks.
2. **Review**: Complete the 1+ week observe log review checklist below. Fix any
   false positives or adapter wire bugs and restart the soak if matching widens.
3. **Enforce**: Flip the verified harness (or check) to `"enforce"` via PR.
   Enforce delivery is harness-native:
   - **Claude Code**: exit `2` with reason on stderr (or exit `0` +
     `hookSpecificOutput.permissionDecision: "deny"` for `blocked-subagent-guard`).
   - **Antigravity**: **ALWAYS exit `0`** with strict camelCase protojson
     `{"decision":"deny","reason":"..."}` on stdout (**non-zero exit fails open
     on Antigravity**).
   - **Cursor**: exit `0` with `{"permission":"deny","user_message":"...","agent_message":"..."}`
     on stdout.
   - **OpenCode**: exit `0` with `{"action":"deny","reason":"..."}` on stdout
     (`index.ts` throws `new Error(verdict.reason)` in `tool.execute.before` or
     sets `event.effect = "deny"` in `permission.evaluate`).
   - **Codex CLI** (Tier-2 opt-in, `~/.codex/hooks.json`, `/hooks` SHA-256 trust
     stored in `[hooks.state]`): exit `2` with reason on stderr (or exit `0` +
     `hookSpecificOutput.permissionDecision: "deny"` when requested; `pre_emit.py`
     enforces a `12,288 B` wire cap; `SessionEnd` timeout clamped `<= 3s`).

### Pre-deploy verification

Before deploying any hook change (new rule, mode promotion, adapter change, or
matching logic fix), run all applicable checks (use `python3` on macOS/Linux,
`python` on Windows):

1. **Syntax & unit tests**:
   - Python hooks: `python3 -m py_compile shared/hooks/dispatch.py` (and the
     changed module(s) under `shared/hooks/ait_hooks/`), then run
     `python3 tests/hooks/test-ait-hooks-guards.py` and
     `python3 tests/hooks/test-ait-hooks-adapters.py`.
   - Subprocess bash hook (`@shared/hooks/legacy/workflow-delegation-guard.sh`):
     `bash -n shared/hooks/legacy/workflow-delegation-guard.sh` and
     `bash tests/hooks/test-workflow-delegation-guard.sh`.
2. **Claude Code smoke & violation test** (run each pipeline separately; check
   exit code and stderr/stdout):
   - Clean input (expected: exit `0`, empty stdout and stderr):

     ```bash
     echo '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | python3 shared/hooks/dispatch.py --harness claude-code --event PreToolUse
     ```

   - Violation input (expected: exit `2` with USO reason on stderr in `enforce`;
     in `observe`, exit `0`, `hookSpecificOutput.additionalContext` JSON on
     stdout, and `[WOULD-BLOCK]` entry in `~/.aitools/logs/standing-order-guard.log`):

     ```bash
     echo '{"tool_name":"Bash","tool_input":{"command":"git status && git log"}}' | python3 shared/hooks/dispatch.py --harness claude-code --event PreToolUse
     ```

3. **Antigravity `exit 0` protojson smoke & violation test** (Antigravity hooks
   MUST ALWAYS exit `0` — a non-zero exit fails open; output must be strict
   camelCase protojson with zero foreign keys; set `AITOOLS_LOG_DIR` to a temp
   dir when testing):
   - Clean input (expected: exit `0`, stdout `{"decision":"allow"}`, empty stderr):

     ```bash
     echo '{"toolCall":{"name":"run_command","args":{"CommandLine":"git status"}}}' | python3 shared/hooks/dispatch.py --harness antigravity --event PreToolUse
     ```

   - Violation input (expected: exit `0`, empty stderr; in `observe` — current
     manifest default — stdout `{"decision":"allow"}`, `[WOULD-BLOCK]` logged to
     `~/.aitools/logs/standing-order-guard.log` with `run_command` tool name,
     and context queued in `.pending-context.jsonl` to drain once on the next
     `PreInvocation` as `{"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}`;
     in `enforce` — stdout `{"decision":"deny","reason":"..."}`):

     ```bash
     echo '{"toolCall":{"name":"run_command","args":{"CommandLine":"git status && git log"}}}' | python3 shared/hooks/dispatch.py --harness antigravity --event PreToolUse
     ```

4. **Codex CLI `observe` & Codex-safe capability smoke test** (isolated `HOME`;
   `standing-order-guard` runs in `observe` per `HAK-11` and auto-skips
   dedicated file-op checks because `capabilities.file_read.codex` is `""`):
   - Clean / Codex-safe `cat` (expected: exit `0`, empty stdout and stderr):

     ```bash
     echo '{"tool_name":"Bash","tool_input":{"command":"cat README.md"}}' | python3 shared/hooks/dispatch.py --harness codex --event PreToolUse
     ```

   - Universal violation `&&` (expected: exit `0`, `hookSpecificOutput.additionalContext`
     JSON on stdout within `12,288 B` cap, empty stderr):

     ```bash
     echo '{"tool_name":"Bash","tool_input":{"command":"git status && git log"}}' | python3 shared/hooks/dispatch.py --harness codex --event PreToolUse
     ```

5. **OpenCode `plugin-ts` verdict smoke test** (isolated `HOME`; this is the
   command the generated `index.ts` spawns for a matched tool; the OpenCode
   adapter ALWAYS exits `0` with one JSON line on stdout and empty stderr;
   `standing-order-guard` runs in `observe` per `HAK-11`):
   - Clean input (expected: exit `0`, stdout `{"action":"allow"}`, empty stderr):

     ```bash
     echo '{"event":"tool.execute.before","session_id":"s1","cwd":"/tmp","tool":"shell","input":{"command":"git status"}}' | python3 shared/hooks/dispatch.py --harness opencode --event tool.execute.before
     ```

   - Violation input (expected: exit `0`, empty stderr; in `observe` — current
     manifest default — stdout `{"action":"allow","context":"[WOULD-BLOCK] ..."}`
     and a `[WOULD-BLOCK]` entry in `~/.aitools/logs/standing-order-guard.log`;
     in `enforce` — stdout `{"action":"deny","reason":"..."}`, which `index.ts`
     turns into a thrown `Error`):

     ```bash
     echo '{"event":"tool.execute.before","session_id":"s1","cwd":"/tmp","tool":"shell","input":{"command":"git status && git log"}}' | python3 shared/hooks/dispatch.py --harness opencode --event tool.execute.before
     ```

   After a change to the adapter's plugin template, also run
   `python3 tests/hooks/test-ait-hooks-opencode.py`.

6. **Exemption test** (when a change adds an exemption): run the exempted form
   and verify allow with no log entry, and run each near-miss write form and
   verify it is still caught (e.g. `#82`: single-line `sed -n '60,75p' file`
   allows; `sed -i s/a/b/ file`, `sed 's/a/b/w out' file`,
   `sed s/a/b/ file > out`, `sed -n 1p -i file`, `sed -n '1,5w out' file`,
   `sed -n 1p file > out`, and a two-line command whose first line is
   `sed -n 1p file` are caught; `#51`: `grep` and `find` allow on Antigravity).

Syntax checks (`py_compile`, `bash -n`) alone never catch runtime bugs, unset
variables, or wire-format regressions (I12: stale `$MODE` under `set -u`
crashed every call after `bash -n` passed; Antigravity non-zero exit silently
fails open). Always smoke-test through `dispatch.py`.

### When to reset to observe

- After adding new rules or patterns to an existing hook
- After changing matching logic so a check catches commands it did not catch before
- After any harness upgrade (Claude Code, Antigravity, Cursor, OpenCode, or
  Tier-2) that changes tool names or hook input/output schemas
- When onboarding a new harness to an existing check (`HAK-11`: newly onboarded
  harnesses start at `"observe"` for 1+ week while already-verified harnesses
  keep their current mode)

A matching change that only narrows what a check blocks (an exemption: commands
that were blocked now pass, nothing new is blocked) keeps the check's current
mode; the exemption test above verifies it. A change that widens what is
blocked, or both narrows and widens, resets the affected check or harness to
`"observe"`. (Commander, 2026-10-21: the `#82` `sed -n` exemption kept `sed` at
enforce.)

### 1+ week observe log review checklist

Complete every item before flipping a harness (e.g., `antigravity`, `cursor`,
`opencode`, or `codex`) or check from `"observe"` to `"enforce"` in
`@shared/hooks/hooks-manifest.json`:

1. **Soak window met**: At least 7 calendar days of active sessions on the
   target harness since the last widening change or adapter wire fix.
2. **Dispatcher health**: Read `~/.aitools/logs/hook-dispatch.log` — zero
   unhandled dispatcher errors, adapter parse/format failures, or hook crashes.
3. **Hook operational proof**: Inspect `<session dir>/events.jsonl` for the
   target harness and verify `hook_fire` / `hook_warn` (or `delegation`) events
   recorded on real tool calls (proving the hook fires in production).
4. **Zero false positives**: Audit every `[WOULD-BLOCK]` line in
   `~/.aitools/logs/<hook-name>.log` (e.g. `standing-order-guard.log`). Confirm
   every hit is a true standing-order violation and that harness exemptions
   hold (`#51` `grep`/`find` allowed on Antigravity, `#82` single-line `sed -n`
   allowed, `pwsh`/`powershell`/`perl` `;` exempt, non-command metadata fields
   never trigger `subshell`/`backtick`). If any false positive is found, fix it
   and restart the 1+ week soak.
5. **Enforce wire-contract & dedup check**: Verify the harness's native deny
   response end-to-end (Antigravity: exit `0` +
   `{"decision":"deny","reason":"..."}` with zero foreign keys; Cursor:
   `{"permission":"deny",...}` plus `dedup.py` preventing double-firing with
   `~/.claude/settings.json`; OpenCode: exit `0` +
   `{"action":"deny","reason":"..."}`, with `index.ts` throwing
   `new Error(reason)` in `tool.execute.before` or setting
   `event.effect = "deny"` in `permission.evaluate`; Codex: `/hooks` SHA-256
   trust approved in `~/.codex/config.toml` `[hooks.state]`, exit `2` +
   stderr or `permissionDecision: "deny"` within `pre_emit.py`'s `12,288 B`
   wire cap, and `SessionEnd` timeout `<= 3s`).
6. **Promote via PR**: Flip only the verified harness key in
   `@shared/hooks/hooks-manifest.json`, update the tables in this rule and
   `@.cursor/rules/hook-rollout.mdc`, run hook unit suites and
   `@scripts/check-hook-parity.py`, and list old -> new under "Review after"
   (D-DEL5).

### Implementation & current enforcement state

Per-harness hook modes live in `@shared/hooks/hooks-manifest.json`
(`hooks[].mode`, resolved by `resolve_hook_mode()` in
`@shared/hooks/ait_hooks/runtime.py` and enforced by `run_hooks()` in
`@shared/hooks/ait_hooks/registry.py`). When hook-level mode is `"observe"`,
observe safety overrides per-check modes so the hook never blocks.

**Current per-harness enforcement state (`PreToolUse` hooks in
`hooks-manifest.json` v2.0):**

| Hook (`id`) | Implementation | `claude-code` | `antigravity` | `cursor` | `opencode` | Tier-2 (`grok-tui` / `codex` / `gemini-cli`) | `default` | Notes |
|---|---|---|---|---|---|---|---|---|
| `standing-order-guard` | `@shared/hooks/ait_hooks/hooks/standing_order_guard.py` | enforce | observe | observe | observe | observe (all 3) | observe | 15 checks: 13 defaulting to `"enforce"` (7 universal + 6 capability-gated dedicated file-op checks auto-skipped on `codex` where `capabilities.file_read` is `""`) + 2 widening universal checks defaulting to `"observe"` (`heredoc`, `package-runner`); scans `event.command` only; `#51` (`grep`/`find`), `#82` (`sed -n`), and PowerShell `;`/escape-backtick (`RFI e7bd-23`) preserved; non-Claude harnesses in 1+ week observe soak (`HAK-11`) |
| `glossary-skill-guard` | `@shared/hooks/ait_hooks/hooks/glossary_skill_guard.py` | observe | observe | observe | observe | observe (`grok-tui`, `gemini-cli`) | observe | Advisory-only (`evaluate()` never blocks); emits `hook_warn` (`src: "gsg"`) and `/glossary` reminder (omitted on `codex` where `file_read` is `""`) |
| `delegation-duty-guard` | `@shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` | observe | observe | observe | observe | observe (`grok-tui`, `codex`) | observe | Scores `event.prompt` against the 10 `/delegate` elements (`spawn_agent\|Agent\|Task` on `codex`) via `@shared/hooks/ait_hooks/lib/delegation_scorer.py`; emits `delegation` (`src: "ddg"`) to `events.jsonl` and `/delegate` reminder (Claude Code/Codex `additionalContext`; Antigravity `.pending-context.jsonl` -> `PreInvocation`; Cursor `postToolUse` drain; OpenCode `pendingContext` -> `session.context`). `model-policy` check (decision D-DEL17; Claude Code `Agent\|Task` launches only; `observe`, advisory, never blocks in any mode): policy data in the manifest entry `config.model_policy`; finding codes `no-model`, `other-model`, `superseded-type`, `other-effort` (only when the input carries `effort`), `alias-unset`, `alias-other` (`ANTHROPIC_DEFAULT_OPUS_MODEL` read from the hook environment); zero-path lines `model policy (D-DEL17): ...`, silent when compliant; telemetry `d.model_policy` (`result`, `model`, `effort`, `subagent_type`, `alias`) on Claude Code only; tests: `@tests/hooks/test-ait-hooks-guards.py` and `@tests/hooks/test-delegation-duty-guard.sh` |
| `blocked-subagent-guard` | `@shared/hooks/ait_hooks/hooks/blocked_subagent_guard.py` | enforce | n/a | n/a | n/a | n/a | observe | Blocks `claude-code-guide` (`src: "bccg"`) and `Explore` (`src: "bea"`) on Claude Code via exit `0` + `hookSpecificOutput.permissionDecision: "deny"` |
| `workflow-delegation-guard` | `@shared/hooks/legacy/workflow-delegation-guard.sh` (`runner: "subprocess"`) | observe | n/a | n/a | n/a | observe (`grok-tui`) | observe | Matcher `Workflow\|Execute`; Perl lexer scores static `agent(` / `host.agent(` call sites against the 10 `/delegate` elements (`DUTY_TOTAL=10`, kept in 1:1 parity with `@shared/hooks/ait_hooks/lib/delegation_scorer.py`); emits `delegation` (`src: "wdg"`) to `events.jsonl` and stdout `additionalContext` (<= 4,000 chars); tests: `@tests/hooks/test-workflow-delegation-guard.sh` |

**Per-check modes inside `standing_order_guard.py` (`DEFAULT_CHECK_MODES`):**
15 checks total (individually overridable via `config.check_modes`; downgraded
to `"observe"` on any harness whose manifest mode is `"observe"`):

- **13 checks defaulting to `"enforce"`** (active on `claude-code`):
  - *7 universal checks* (all harnesses, including `codex`): `scratch`
    (4+ lines / 3+ newlines), `and` (`&&`), `or` (`||`), `semicolon` (`;`,
    exempt for `pwsh`/`powershell` inline commands and `perl`), `subshell`
    (`$(`, `event.command` only), `backtick` (backtick command substitution,
    `event.command` only; PowerShell escape backticks inside
    `pwsh`/`powershell` inline commands exempt per `RFI e7bd-23`, while outer
    POSIX double-quoted backticks and nested POSIX shells remain caught), and
    `glob-rm` (`*`/`?` in `rm`).
  - *6 capability-gated dedicated file-op checks* (skipped on harnesses where
    `capabilities.file_read` is `""`, such as `codex`): `cat`, `head`,
    `tail`, `sed` (outside a pipeline; single-line read-only
    `sed -n '<N[,M]>p' <file>` exempt per `#82`), `awk` (outside a pipeline),
    and `echo-redirect` (`echo`/`printf` `>` on first line).
- **2 widening universal checks defaulting to `"observe"`** (all harnesses,
  including `claude-code`, per observe-before-enforce above): `heredoc` (1–3
  line unquoted inline heredocs `<<` / `<<-`; 4+ line heredocs still enforce
  via `scratch`) and `package-runner` (`npx`, `bunx`, `npm exec`, `npm x`).

`grep`, `find`, `glob`, and `ls` are explicitly allowed (`#51`).

**Logs and telemetry:**

- Observe logs: `~/.aitools/logs/<hook-name>.log` (e.g.
  `~/.aitools/logs/standing-order-guard.log`, 5 MB x 5 rotation, UTC Z; absent
  while no observe check has fired; inspect with the file-read tool).
- Dispatcher errors: `~/.aitools/logs/hook-dispatch.log`.
- Structured events (`hook_block`, `hook_warn`, `hook_fire`, `delegation`):
  `<session dir>/events.jsonl` (resolved session-ID-first via
  `resolve_session_dir()` in `@shared/hooks/ait_hooks/runtime.py`, falling back
  to `.scratch/.current-session` only when `session_id` is empty).

The hook lifecycle beyond rollout (source, deploy, adopt, user-created hooks,
retirement) is governed by the project rule `@.claude/rules/hook-lifecycle.md`
(loaded in aitools sessions only). Claude Code honours `paths:` and loads
that rule only once a file matching its `paths:` frontmatter is read. Grok
Build loads every `.claude/rules` `*.md` whole; `paths:` does not scope that
load. In Grok Build, `.cursor/rules` `.mdc` `globs:` scope loading only as a
description stub (never auto-attaching the body on file edit;
`@reference/tool-ops-grok-build.md` "Context sources and switches" and
`@reference/rules.md` "How the tools load rules"). Antigravity auto-loads
user-level `~/.gemini/config/AGENTS.md` and `~/.gemini/config/rules/*.md`
(`trigger: always_on`, Option AGY-Direct), but does not auto-load project
`.claude/rules/` or `.cursor/rules/`; read project rules explicitly via
`read_file` (`paths:` does not scope loading;
`@reference/tool-ops-antigravity.md`). OpenAI Codex CLI reads user rules
inlined into `~/.codex/AGENTS.md` (`setup-user-codex.sh/.ps1`, `<= 65,536 B`;
never `~/.codex/rules/`, which is Starlark execpolicy only) and does not
auto-load project `.claude/rules/` or `.cursor/rules/`
(`@reference/tool-ops-codex.md`). Since 2026-11-06 `deploy-harness` deploys
`shared/rules/` only, so this project rule no longer reaches
`~/.claude/rules/`, `~/.cursor/rules/`, `~/.gemini/config/rules/`, or
`~/.codex/AGENTS.md`.
