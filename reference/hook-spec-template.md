# Hook Spec Template

## Intent

### Purpose

Equip maintainers and agents with a lean, `aitools`-native hook specification
template and contract reference covering trigger capabilities, the shipped
`json-config` command wire contracts, the shipped OpenCode V2 `plugin-ts`
plugin contract, fail-open and fail-closed rules, observe-to-enforce
graduation criteria, privacy logging boundaries, and negative-control test
cases.

### Scope

The copyable 8-section hook specification template, canonical engine contracts
(`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/`), the shipped
`json-config` wire contracts, the shipped OpenCode V2 `plugin-ts` contract
(`shared/hooks/ait_hooks/adapters/opencode.py`), 5-step pre-emission
validation, failure and concurrency rules, rollout
graduation, privacy and latency bounds, test tiers, dual-platform verification
commands, common mistakes, and red flags. Operational rollout and lifecycle
governance stay in `.claude/rules/hook-rollout.md` and
`.claude/rules/hook-lifecycle.md`; current cross-harness capability status
lives in `reference/harness-matrix.md`.

### Audience

Maintainers and agents authoring, modifying, onboarding, or reviewing
`aitools` hooks across all supported harnesses, platforms, and environments.

## When to use this template

Fill out the copyable template before implementing a new hook module under
`shared/hooks/ait_hooks/hooks/<hook_module>.py`, widening an existing hook's
matching rules, or adding a new harness transport.

1. Place the completed spec in the pull request description for a focused
   single-hook change, or under `plans/<topic>/` or `rfcs/` when the hook spans
   multiple sessions or introduces a new harness transport.
2. Keep one policy responsibility per hook module; split unrelated rules into
   separate modules with distinct `id` entries in
   `shared/hooks/hooks-manifest.json`.
3. Update only the exemptions and negative-control tables of an existing spec
   when adding a pure narrowing exemption (allowing previously blocked benign
   input without catching new inputs).
4. Consult `reference/harness-matrix.md` and `/tool-ops` before filling the
   per-harness wire table so transport, surface, and empirical status stay
   aligned with current support.

## Copyable hook specification template

Copy this Markdown block verbatim and fill every `(required)` slot before
writing hook code or manifest entries.

````markdown
# Hook Spec: <hook-id>

## Intent

### Purpose

(required: active verb naming the single behavior this hook delivers)

### Scope

(required: events, capabilities, target harnesses, and explicit exclusions)

### Audience

(required: harnesses, agents, or maintainers consuming this hook)

## 1. Identity and manifest entry

- **Hook ID:** `<hook-id>` (required)
- **Module:** `shared/hooks/ait_hooks/hooks/<hook_module>.py` (required;
  Python 3.10+ stdlib only)
- **Canonical event(s):** `<pre_tool_use | post_tool_use | session_start | ...>`
  (required)
- **Group:** `<shell | files | subagent | file_write | file_read | ...>`
  (required)
- **Capabilities:** `[<shell | file_read | file_write | ...>]` (required;
  `[]` for lifecycle events)
- **Session source filter:** `<startup | resume | clear | fork | compact | n/a>`
  (required for `session_start` hooks)
- **Target harnesses:** `[claude-code, antigravity, cursor, ...]` (required)
- **Initial modes:** `observe` for every new `pre_tool_use` hook and every
  newly onboarded harness, with `"default": "observe"` (required)
- **Timeout and fail mode:** `timeout_sec: <10-30>`, `fail_mode: "open"`
  (required; justify any fail-closed exception in Section 5)

```json
{
  "id": "<hook-id>",
  "module": "ait_hooks.hooks.<hook_module>",
  "event": "pre_tool_use",
  "group": "<group>",
  "capabilities": ["<capability>"],
  "harnesses": ["claude-code", "antigravity", "cursor"],
  "mode": {
    "claude-code": "observe",
    "antigravity": "observe",
    "cursor": "observe",
    "default": "observe"
  },
  "timeout_sec": 10,
  "fail_mode": "open",
  "config": {}
}
```

## 2. Architecture and decision flow

Replace this 7-bit ASCII diagram with the hook's exact decision branches
(required):

```text
+----------------------------------+
| CanonicalEvent (via dispatch.py) |
+----------------------------------+
                 |
                 v
+----------------------------------+   no    +------------------------+
| Capability & matcher applicable? |-------->| allow (no-op, exit 0)  |
+----------------------------------+         +------------------------+
                 | yes
                 v
+----------------------------------+   fail  +------------------------+
| Parse input / resolve_safe_path  |-------->| fail-open or closed    |
+----------------------------------+         +------------------------+
                 | ok
                 v
+----------------------------------+   no    +------------------------+
| Violation detected?              |-------->| allow (optional log)   |
+----------------------------------+         +------------------------+
                 | yes
                 v
+----------------------------------+   obs   +------------------------+
| Mode == enforce?                 |-------->| allow + context + log  |
+----------------------------------+         +------------------------+
                 | yes
                 v
+----------------------------------+
| deny + 4-part reason + telemetry |
+----------------------------------+
```

## 3. Trigger matching, exemptions, and path rules

- **Exact match predicate:** (required: exact `CanonicalEvent` fields inspected,
  e.g. `event.command` only, `event.file_path`, `event.prompt`)
- **Explicit exemptions:** (required: benign patterns and harness exemptions
  that remain allowed, with rationale)
- **Static-analysis boundaries:** (required for shell/text guards: list inputs
  this static parser leaves unhandled, such as heredocs, shell variable
  indirection, interpreter `-c`/`-e` flags, or unquoted word splitting)
- **Path resolution:** (required for path-sensitive hooks: confirm use of
  `resolve_safe_path()` anchored to `event.cwd`, symlink expansion before `..`,
  multi-file patch iteration, and fail-closed handling when `None` is returned)

## 4. Harness wire contracts and exceptions

### Input and output clauses

- **Required `CanonicalEvent` fields:** (required)
- **Optional fields and aliases:** (required)
- **Missing or malformed field behavior:** (required: exact action and log)
- **Empty-response semantics:** (required: exact stdout/exit when allowing)
- **Output `HookVerdict` fields set:** (required: `action`, `reason`,
  `context`, `updated_input`, `telemetry`, `log_lines`)

### Per-harness transport and surface table

| Harness | Transport | Surface(s) | Native event & matcher | Enforce / observe wire behavior | Exceptions & gaps |
| --- | --- | --- | --- | --- | --- |
| `claude-code` | `json-config` | cli, desktop, web | (required) | (required) | (required) |
| `antigravity` | `json-config` | app, ide, cli | (required) | exit `0` strict protojson; `.pending-context.jsonl` -> `PreInvocation` | (required) |
| `cursor` | `json-config` | ide, cloud | (required) | exit `0` `permission: deny`; `postToolUse` observe drain | (required) |
| `grok-tui` | `json-config` | cli (tui) | (required) | exit `0` `decision: deny` / `hookSpecificOutput.additionalContext` | (required) |
| `codex` | `json-config` | cli (Desktop is a separate surface: `reference/tool-ops-codex.md`) | (required) | exit `2` + stderr (or `permissionDecision: "deny"`); `12,288` B wire cap | (required; qualify CLI and Desktop separately) |
| `gemini-cli` | `json-config` | cli | (required) | ms timeout unit; strict JSON stdout (`decision: deny` / `additionalContext`) | (required) |
| `opencode` | `plugin-ts` | cli / tui (Desktop shares the server; qualify separately) | (required) | exit `0` `{"action":"deny","reason":"..."}`; `index.ts` throws `new Error(reason)` (`tool.execute.before`) or sets `event.effect` (`permission.evaluate`); observe context drained on `session.context` | (required) |

## 5. Failure behavior, recovery, and concurrency

- **Default fail-open handling:** (required: behavior on corrupt stdin,
  unhandled exception, timeout, missing `~/.aitools/bin/` helper, or
  `pre_emit.py` fallback)
- **Fail-closed boundaries:** (required: exact cases that block or refuse
  bypass, e.g. `resolve_safe_path()` returning `None` on loop/`> 40` hops)
- **Four-part denial message template:**
  - Defect / rule triggered: (required)
  - Owner / scope: (required)
  - Exact repair action: (required)
  - Safe alternative or retest command: (required)
- **Sibling-hook concurrency:** (required: interaction with other hooks in the
  same `(event, group)` under `merge_verdicts()`)
- **State and persistence:** (required: state files via `state.py` or `none`;
  confirm isolated `HOME` safety)

## 6. Observe-to-enforce graduation and rollback

- **Soak criteria:** 7+ active calendar days per target harness after the last
  widening change, zero unhandled errors in `hook-dispatch.log`, verified
  `hook_fire`/`hook_warn` in `events.jsonl` and `hook-compliance.jsonl`, and
  zero false positives across `[WOULD-BLOCK]` lines (required)
- **Reset triggers:** widening matches, new patterns, harness upgrades changing
  tool names or wire schemas, or onboarding a new harness (required)
- **Rollback path:** revert harness mode to `"observe"` in
  `shared/hooks/hooks-manifest.json` (required)
- **Retirement path:** remove `hooks[]` entry, delete module, and list any
  legacy basenames in `retired[]` or `migrated_legacy[]` (required)

## 7. Privacy, logging, and latency boundaries

- **Compliance and log fields:** `hook-compliance.jsonl` (`emit_compliance_log`),
  `<hook-name>.log` (`log_hook`), `<session dir>/events.jsonl` (`emit_telemetry`)
  all sanitized via `sanitize_for_log()` (required)
- **Excluded data:** raw file bodies, full prompt text, unredacted home paths,
  emails, and credentials (required)
- **Latency budget:** target median `durationMs` (e.g. `< 50 ms` for
  `pre_tool_use`) vs manifest `timeout_sec` (required)

## 8. Test plan and negative controls

| Tier | Required cases for `<hook-id>` |
| --- | --- |
| Deterministic positive | (required: every trigger pattern and 4-part message) |
| Negative controls & exemptions | (required: benign inputs, exemptions, near-miss write/bypass forms) |
| Path-walk & adversarial | (required: parent symlinks before `..`, dangling, loops, `> 40` hops, NUL/bidi, bad stdin, byte-cap truncation) |
| Spawned-CLI & concurrency | (required: real `dispatch.py` subprocess per harness + `merge_verdicts()` order permutation) |
| Isolated-HOME & parity | (required: temp `HOME`, `check-hook-parity.py`, `generate-harness-matrix.py --check`) |
````

## Canonical hook engine and trigger contracts

### Single dispatcher and canonical IR

Every managed hook runs behind one multiplexed Python 3.10+ standard-library
entry point, `shared/hooks/dispatch.py`, declared once in
`shared/hooks/hooks-manifest.json` (`schemaVersion: "2.0"`) and executed by
`shared/hooks/ait_hooks/registry.py`. Individual hook modules live under
`shared/hooks/ait_hooks/hooks/` and stay agnostic of native wire formats by
consuming `CanonicalEvent` and returning `HookVerdict` from
`shared/hooks/ait_hooks/ir.py`:

- **Canonical events (11 `EventType` values):** `session_start`, `session_end`,
  `subagent_start`, `pre_compact`, `post_compact`, `prompt_submit`,
  `pre_model`, `post_model`, `pre_tool_use`, `post_tool_use`, and `stop`.
- **Canonical capabilities (8 `Capability` values):** `shell`, `file_read`,
  `file_write`, `file_search`, `subagent`, `workflow`, `mcp`, and `other`.
- **Key `CanonicalEvent` fields:** `harness`, `event`, `session_id`, `cwd`,
  `transcript_path`, `capability`, `native_tool`, `command`, `file_path`,
  `file_paths`, `prompt`, `subagent_type`, `workflow_script`,
  `workflow_script_path`, `session_source`, `invocation_num`,
  `continuation_active`, `fully_idle`, `tool_use_id`, `tool_error`,
  `tool_response`, `read_range`, `last_assistant_message`, `stop_reason`,
  `subagent_context_type`, `compact_trigger`, and `raw`.
- **Key `HookVerdict` fields:** `hook_id`, `action` (`allow`, `deny`, `ask`,
  `continue`), `mode` (`enforce`, `observe`), `reason`, `context`,
  `updated_input`, `telemetry`, `log_lines`, and `metadata`.
- **Deterministic verdict merge (`merge_verdicts()`):** action precedence is
  `deny` (in `enforce` mode) > `ask` > `continue` > `allow`, independent of
  hook execution order. A `deny` verdict in `observe` mode downgrades to
  `allow` while preserving `context`, `telemetry`, and `log_lines`. Non-empty
  contexts join in manifest order separated by `\n\n`.

### Trigger capabilities and path safety

Declare abstract `capabilities` in `shared/hooks/hooks-manifest.json` so each
harness adapter maps them to native tool matchers instead of hardcoding tool
names inside hook policy modules.

- **Path-sensitive hooks:** resolve every target path through
  `resolve_safe_path()` in `shared/hooks/ait_hooks/lib/path_walk.py`, anchored
  strictly to payload `event.cwd`. Process CWD varies by harness (Antigravity
  runs hooks with CWD set to `~/.gemini/config/` or `.agents/`), and lexical
  `Path.resolve()` collapses `..` before expanding intermediate symlinks.
  `resolve_safe_path()` walks left-to-right, expands every symlink before `..`,
  supports POSIX and Windows drive/UNC paths, and returns `None` on NUL bytes,
  symlink loops, or more than `DEFAULT_MAX_HOPS` (`40`) hops.
- **Multi-file payloads:** when a native tool edits multiple files in one call
  (such as Codex `apply_patch`), evaluate every target path rather than stopping
  after the first path.
- **Static shell-parser boundaries:** shell guards document what static string
  scanning leaves uncovered: heredocs and stdin feeds, shell variable
  indirection, interpreter indirection (`python3 -c`, `node -e`, `perl -e`,
  `xargs`, `find -exec`), exotic shell dialects, and POSIX unquoted parameter
  expansion word-splitting.

## Harness wire contracts

### Transport models: json-config and plugin-ts

`aitools` ships six `json-config` harnesses and one `plugin-ts` harness,
OpenCode V2 (all listed in `reference/harness-matrix.md`). OpenCode is
registered in `shared/hooks/hooks-manifest.json` (`tier: 1`,
`registrationMode: "plugin-ts"`), `scripts/register-hooks.py`, and
`shared/hooks/ait_hooks/adapters/opencode.py`. Both models keep Python modules
under `shared/hooks/ait_hooks/hooks/` as the single source of truth for policy
logic:

| Dimension | `json-config` command hooks | `plugin-ts` async plugin hooks (OpenCode V2) |
| --- | --- | --- |
| Harnesses | Claude Code, Antigravity, Cursor, Grok TUI, Codex, Gemini CLI | OpenCode V2 (Tier-1: registered automatically when `~/.config/opencode` exists) |
| Registration (`scripts/register-hooks.py`) | Read-then-merge native JSON config with atomic write, backup (`keep 20`), and absolute non-shim Python 3.10+ path | `_register_plugin_ts()` writes the generated `index.ts` and `package.json` (`OpenCodeAdapter.generate_files()`) into `~/.config/opencode/plugins/aitools/` (auto-discovered); never creates `~/.config/opencode`, never edits `opencode.json(c)`, refuses a symlinked plugin directory, reports `verified` when both files already match, and backs an existing plugin directory up to `~/.aitools/backups/opencode-plugin/` (`keep 5`) |
| Process model | Short-lived child process per event invoking `shared/hooks/dispatch.py` | In-process plugin loaded once in a persistent server shared across CLI/TUI and Desktop sessions |
| Invocation bridge | Harness pipes native stdin JSON and reads native stdout JSON / exit code | `index.ts` matches the tool name against routes generated from the manifest (`matchToolRoute()`; an unmatched tool spawns nothing) and calls non-blocking `spawn` from `node:child_process` on `dispatch.py --harness opencode --event <native event> --hooks-root <root> [--group <group>]`, one call per matched group, in sequence |
| Concurrency hazard | Isolated OS process per event; timeouts bound a single call | Synchronous `spawnSync` would block the server's event loop for every active session and UI client; `_validate_plugin_file_content()` rejects generated plugin code that contains `spawnSync` or lacks `Plugin.define` |
| Failure handling | Per-harness wire rules in the table below | Fail-open in the shim: a timeout (route `timeoutMs`, default `15,000` ms), a spawn error, a non-zero exit, or unparsable stdout resolves to `{"action":"allow"}`; stdout is read up to `262,144` B |
| Observe context delivery | Inline stdout JSON (Claude Code, Grok TUI, Codex, Gemini CLI) or deferred drain (Antigravity `.pending-context.jsonl` -> `PreInvocation`; Cursor `postToolUse`) | In-memory per-session queue (`pendingContext`: at most `32` entries per session, `256` sessions) drained into `event.system` inside `ctx.session.hook("context")` |

### Command-harness contracts (json-config)

| Harness | Native config (POSIX / Windows) | Enforce block wire contract (`pre_tool_use`) | Observe context channel (`pre_tool_use`) | Wire quirks and surface notes |
| --- | --- | --- | --- | --- |
| `claude-code` | `~/.claude/settings.json` / `%USERPROFILE%\.claude\settings.json` | Exit `2` + stderr reason (or exit `0` + `hookSpecificOutput.permissionDecision: "deny"`) | Exit `0` + `hookSpecificOutput.additionalContext` | 9 of 11 canonical events (no `pre_model` or `post_model`); `PostToolUse` restricted to `Write\|Edit`; Git Bash runner on Windows |
| `antigravity` | `~/.gemini/config/hooks.json` / `%USERPROFILE%\.gemini\config\hooks.json` (Windows unverified) | Exit `0` + strict camelCase protojson `{"decision":"deny","reason":"..."}` (non-zero fails open; zero foreign keys) | Queue to `.pending-context.jsonl`; drain once on `PreInvocation` `injectSteps` | No `SessionEnd` (pair `SessionStart` catch-up with `Stop` `fullyIdle` checkpoint); CWD is the `hooks.json` dir; `aitools` registers in global `~/.gemini/config/hooks.json` only |
| `cursor` | `~/.cursor/hooks.json` / `%USERPROFILE%\.cursor\hooks.json` | Exit `0` + `{"permission":"deny","user_message":"...","agent_message":"..."}` | Drain on `postToolUse` | Compat dedup via `shared/hooks/ait_hooks/dedup.py` (`.deployed-harnesses.json`); PowerShell runner on Windows |
| `grok-tui` | `~/.grok/hooks/aitools.json` / `%USERPROFILE%\.grok\hooks\aitools.json` (Windows unverified) | Exit `0` + `{"decision":"deny","reason":"..."}` | Exit `0` + `{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"..."}}` | Tier-2 opt-in; `PostToolUse` multiplexed under `matcher: ""` when empty-matcher hooks exist; compat dedup via `dedup.py` |
| `codex` | `~/.codex/hooks.json` / `%USERPROFILE%\.codex\hooks.json` (Windows unverified) | Exit `2` + stderr reason (or exit `0` + `hookSpecificOutput.permissionDecision: "deny"`); `12,288` B wire cap | Exit `0` + `{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"..."}}` (bounded to `12,288` B wire cap) | Tier-2 opt-in; POSIX `command` + Windows `commandWindows` on every handler, `SessionEnd` timeout clamped `<= 3` s, `SessionStart` `session_source` matcher, multi-file `apply_patch` path extraction (`extract_apply_patch_file_paths()`), `apply_patch\|Edit\|Write` and `spawn_agent\|Agent\|Task` matchers; CLI and Desktop are qualified separately (`reference/tool-ops-codex.md`) |
| `gemini-cli` | `~/.gemini/settings.json` / `%USERPROFILE%\.gemini\settings.json` (Windows unverified) | Exit `0` + `{"decision":"deny","reason":"..."}` ("Golden Rule of Silence": single-line JSON stdout, empty stderr; allow emits `{}`) | Exit `0` + `{"hookSpecificOutput":{"hookEventName":"BeforeTool","additionalContext":"..."}}` | Tier-2 opt-in; `timeoutUnit` is `milliseconds` |

Check `reference/harness-matrix.md` (generated by
`scripts/generate-harness-matrix.py`) and `/tool-ops` for live per-harness
`registrationMode`, `surfaces`, capabilities, and empirical status (`T`/`D`/`U`)
rather than duplicating status tables inside individual hook specs.

### OpenCode V2 async plugin contract (plugin-ts)

This section describes the shipped contract, read from
`shared/hooks/ait_hooks/adapters/opencode.py` (the adapter and the `index.ts`
it generates) and `scripts/register-hooks.py`. OpenCode V2 replaces V1
`@opencode-ai/plugin` string-key hook maps and has no stdin/stdout JSON
command-hook runner, so hooks reach it through a generated plugin. Specs
targeting `opencode` follow the V2 `Plugin.define` contract and V2 built-in
tool names (`shell`, `read`, `edit`, `write`, `patch`, `glob`, `grep`,
`subagent`, `skill`, `execute`, and MCP `<server>_<tool>`):

- **Entrypoint and cleanup:** the generated `index.ts` default-exports
  `Plugin.define({ id: "aitools", setup })` from `@opencode/plugin`.
  `setup(ctx)` registers the hooks below and returns a cleanup callback that
  unsubscribes every hook and clears the per-session state.
- **Non-blocking Python bridge:** `matchToolRoute()` matches the tool name
  against route tables generated from the manifest, so an unmatched tool
  spawns nothing. For a match, `dispatchHookAsync()` runs
  `dispatch.py --harness opencode --event <native event> --hooks-root <root>`
  (plus `--group <group>`) through non-blocking `spawn` from
  `node:child_process`, with the absolute Python and `dispatch.py` paths
  written into the file at registration. It writes the event JSON to stdin
  and parses one line of verdict JSON (`action`, `reason`, `context`,
  `updated_input`). A timeout, a spawn error, a non-zero exit, or unparsable
  stdout resolves to `{"action":"allow"}`. No persistent worker exists: each
  matched event spawns one process per group.
- **Python verdict wire (`OpenCodeAdapter.format_output()`):** always exit
  `0`, empty stderr, and one compact JSON line on stdout:
  `{"action":"allow"|"deny"|"ask"|"continue"}` with optional `reason`,
  `context`, and `updated_input`. A `deny` in `observe` mode is emitted as
  `allow` with the reason moved to `context`.
- **Event and verdict mapping (`index.ts`):**
  - `pre_tool_use`: `ctx.tool.hook("execute.before", cb)` on a mutable
    `event`. On `deny` it throws `new Error(verdict.reason)`; otherwise it
    merges `updated_input` into `event.input`; `context` goes to the
    per-session queue. `ctx.permission.hook("evaluate", cb)` covers calls that
    reach only the permission layer (such as nested Code Mode `execute`
    calls): it skips an event whose `effect` is already `deny`, and on `deny`
    or `ask` sets `event.effect` and `event.message`.
  - `post_tool_use`: `ctx.tool.hook("execute.after", cb)`, passing `status`,
    `result`, and `error` (so `partial-read-guard` sees `event.result`).
  - `pre_model` and observe drain: `ctx.session.hook("context", cb)` first
    awaits the session's one-time `session_start` run (dispatched as
    `session.created`), so turn 1 receives `Session scratch directory:`, then
    runs the `pre_model` groups, drains the queue, and pushes
    `{ type: "text", text }` to `event.system`.
  - `pre_compact`: `ctx.session.hook("compaction", cb)` pushes the verdict
    context to `event.system`.
  - `session_start`, `subagent_start`, `post_compact`, `stop`, and
    `session_end`: one `ctx.event.subscribe(...)` call for `session.created`,
    `subagent.created`, `session.compaction.ended`, `session.idle`,
    `session.execution.succeeded`, `session.execution.failed`,
    `session.execution.interrupted`, `session.archived`, `session.deleted`,
    and `location.shutdown`. `subagent.created` context is queued for the
    child session.
  - Not dispatched by `index.ts`: `prompt_submit` (no `session.prompt` hook is
    registered) and `shell.create.before`. `OpenCodeAdapter.parse_input()`
    still accepts both native names for direct `dispatch.py` calls.
- **Surface qualification:** verify CLI/TUI and Desktop clients independently
  even though both share one server; per-surface status is in
  `reference/tool-ops-opencode.md`.

### Five-step pre-emission validation

`shared/hooks/ait_hooks/lib/pre_emit.py` validates every response emitted by
`shared/hooks/dispatch.py` before writing to stdout or stderr:

```text
+-------------------------------------------------------+
| Step 1: Validate UTF-8 and repair lone surrogates     |
+-------------------------------------------------------+
                            |
                            v
+-------------------------------------------------------+
| Step 2: Strip NUL, C0/C1/DEL, and 24 bidi/invisibles  |
+-------------------------------------------------------+
                            |
                            v
+-------------------------------------------------------+
| Step 3: Validate RFC 8259 JSON & harness wire schema  |
+-------------------------------------------------------+
                            |
                            v
+-------------------------------------------------------+
| Step 4: Enforce byte cap (16,384 B / 12,288 B Codex)  |
|         UTF-8-safe [truncated], protect enum keys     |
+-------------------------------------------------------+
                            |
                            v
+-------------------------------------------------------+
| Step 5: Emit complete wire stream or fail-open static |
|         fallback + sanitized error log                |
+-------------------------------------------------------+
```

Protected JSON keys (`_PROTECTED_JSON_KEYS`: `action`, `decision`,
`permission`, `hookEventName`, `permissionDecision`, `terminationBehavior`,
`continue`, `overwrite`, `updatedInput`, `updated_input`) stay intact during
Step 4 truncation so a capped payload stays schema-valid for strict harnesses
like Antigravity and for the OpenCode verdict line (`action`,
`updated_input`).

## Failure behavior, concurrency, and state isolation

- **Fail-open default (`fail_mode: "open"`):** `shared/hooks/dispatch.py`
  isolates per-hook exceptions, handles empty or corrupt stdin safely through
  `parse_raw_stdin()`, absorbs `BrokenPipeError` with exit `0`, and falls back
  to a static allow response on `pre_emit.py` failure so hook bugs leave user
  sessions unblocked while logging sanitized diagnostics to
  `~/.aitools/logs/hook-dispatch.log` and `hook-compliance.jsonl`.
- **Explicit fail-closed boundaries:**
  - `resolve_safe_path()` (`shared/hooks/ait_hooks/lib/path_walk.py`) returns
    `None` on NUL bytes, symlink cycles, or more than `40` symlink hops;
    path-sensitive guards treat `None` as unresolved rather than bypassing a
    security check.
  - `resolve_installed_bin()` (`shared/hooks/ait_hooks/runtime.py`) resolves
    helper CLIs strictly inside `~/.aitools/bin/` and returns `None` on path
    separators, traversal tokens, or missing binaries (`<project>/scripts/*`
    lies outside the trust boundary; see `/incident` for `#196`).
- **Four-part actionable diagnostics:** every blocking reason states four
  fields clearly: (1) rule or defect triggered, (2) owner or deployment scope,
  (3) exact repair action, and (4) safe alternative or retest command.
- **Order-independent concurrency:** test sibling hooks sharing an
  `(event, group)` in both execution orders. `merge_verdicts()` guarantees the
  same winning action (`deny` in `enforce` > `ask` > `continue` > `allow`)
  regardless of registration order.
- **State isolation:** store ephemeral state through
  `shared/hooks/ait_hooks/state.py` or session scratch directories resolved by
  `resolve_session_dir()`. Run all tests under an isolated temporary `HOME` so
  live `~/.aitools/logs/` and native harness configs stay untouched.

## Observe-to-enforce graduation and rollback

Every `pre_tool_use` guard and every newly onboarded harness starts in
`"observe"` mode (`.claude/rules/hook-rollout.md`,
`reference/framework-hook-rollout.md`).

1. **Observe entry:** set the target harness key and `"default"` to `"observe"`
   in `shared/hooks/hooks-manifest.json`.
2. **Soak window:** accumulate at least 7 calendar days of active sessions on
   the target harness after the last widening change or adapter wire fix.
3. **Health and firing proof:** verify zero unhandled errors in
   `~/.aitools/logs/hook-dispatch.log`, clean `validationOutcome` entries in
   `~/.aitools/logs/hook-compliance.jsonl`, and real `hook_fire` or `hook_warn`
   records in `<session dir>/events.jsonl`.
4. **False-positive audit:** review every `[WOULD-BLOCK]` entry in
   `~/.aitools/logs/<hook-name>.log`. Confirm each hit is a genuine violation
   and every documented exemption holds; any false positive triggers a fix and
   a fresh 7-day soak.
5. **Wire and dedup verification:** run an end-to-end native deny check on the
   target harness (plus `shared/hooks/ait_hooks/dedup.py` verification on
   Cursor and Grok TUI).
6. **Promotion via PR:** flip only the verified harness key to `"enforce"` in
   `shared/hooks/hooks-manifest.json`, update `.claude/rules/hook-rollout.md`
   and `.cursor/rules/hook-rollout.mdc`, regenerate
   `reference/harness-matrix.md` via
   `scripts/generate-harness-matrix.py --write`, and record old -> new under
   "Review after".

**Reset-to-observe triggers:** adding new rules or patterns, widening matching
logic, a harness upgrade that alters tool names or wire schemas, or onboarding
a new harness resets the affected check or harness to `"observe"`. A pure
narrowing exemption keeps its current mode after passing positive exemption
and near-miss verification.

**Rollback and retirement:** roll back immediately by flipping the harness key
in `shared/hooks/hooks-manifest.json` back to `"observe"`. Retire an obsolete
hook by removing its `hooks[]` entry, deleting its module, and listing any
legacy filenames in `retired[]` or `migrated_legacy[]` so two-stage deployment
(`.claude/rules/hook-lifecycle.md`) cleans endpoints automatically.

## Privacy, logging, and latency boundaries

`shared/hooks/ait_hooks/runtime.py` manages all three hook output logs with
automatic sanitization and 5 MB x 5 file rotation (UTC `Z` timestamps):

- **`~/.aitools/logs/hook-compliance.jsonl` (`emit_compliance_log()`):**
  structured JSONL records containing `schemaVersion`, `timestamp`, `harness`,
  `event`, `nativeEvent`, `hookId`, `decision`, `mode`, `validationOutcome`,
  `exitCode`, `durationMs`, and optional `intendedDecision`, `validationSteps`,
  and sanitized `error`.
- **`~/.aitools/logs/<hook-name>.log` (`log_hook()`):** human-readable
  `[WOULD-BLOCK]` and diagnostic lines.
- **`<session dir>/events.jsonl` (`emit_telemetry()`):** atomic per-session
  telemetry records with UTC `Z` `t` and integer `durationMs`.

Every string written by these three APIs passes through `sanitize_for_log()`,
which replaces user home directories (`/Users/<user>`, `/home/<user>`,
`C:\Users\<user>`, `/c/Users/<user>`) with `~`, redacts email addresses with
`[REDACTED_EMAIL]`, redacts PEM private keys with `[REDACTED_PRIVATE_KEY]`,
redacts bearer/basic/URL credentials, JWTs, provider API prefixes, and
credential key-value pairs with `[REDACTED]`, strips NUL, C0/C1/DEL control
chars, lone surrogates, and all 24 Unicode bidi and invisible code points, and
caps strings at `512` characters with `[truncated]`.

Emit compact rule identifiers, tool names, and verdict codes in log lines
rather than raw file contents, full prompt bodies, or unredacted shell
commands. Target `< 50 ms` median `durationMs` on `pre_tool_use` hooks, keep
`timeout_sec` bounded (`10`–`15` s for guards, `15`–`30` s for session
lifecycle hooks), and keep network I/O out of `pre_tool_use`, `post_tool_use`,
and `stop` hooks.

## Negative-control test matrix and verification

### Required test tiers

| Tier | What it proves | Shipped test home |
| --- | --- | --- |
| Deterministic positive | Each trigger pattern produces the expected `HookVerdict`, mode downgrade, and 4-part message | `tests/hooks/test-ait-hooks-guards.py` / `test-ait-hooks-lifecycle.py` |
| Negative controls & exemptions | Benign inputs and every documented exemption allow silently; near-miss write or bypass variants still trigger | `tests/hooks/test-ait-hooks-guards.py` |
| Path-walk & adversarial | Parent symlinks before `..`, dangling symlinks, loops, `> 40` hops, NUL/bidi chars, bad/empty stdin, non-UTF-8 bytes, and byte-cap truncation behave safely | `tests/hooks/test-ait-hooks-core.py` / `test-ait-hooks-pre-emit.py` |
| Spawned-CLI & concurrency | Real subprocess invocation of `shared/hooks/dispatch.py` matches every target harness wire contract (including Antigravity exit `0` protojson and the OpenCode `{"action":...}` verdict line) and `merge_verdicts()` stays order-independent | `tests/hooks/test-ait-hooks-adapters.py` / `test-ait-hooks-tier2.py` / `test-ait-hooks-opencode.py` / `test-ait-hooks-core.py` |
| Registration, parity & matrix | `scripts/register-hooks.py` writes valid configs under isolated `HOME`, `scripts/check-hook-parity.py` passes, and `reference/harness-matrix.md` matches `scripts/generate-harness-matrix.py --check` | `tests/hooks/test-register-hooks.py` / `tests/hooks/test-generate-harness-matrix.py` |

### Verification commands

Run all applicable checks under an isolated temporary `HOME` before shipping a
hook change. For the clean smoke probes below, `claude-code` exits `0` with
empty stdout/stderr, `antigravity` exits `0` with `{"decision":"allow"}`, and
`opencode` exits `0` with `{"action":"allow"}`. For the violation smoke probes
(`git status && git log`), `claude-code` (`standing-order-guard` in
`"enforce"` mode) exits `2` with the standing-order reason on stderr,
`antigravity` (`"observe"` mode) exits `0` with `{"decision":"allow"}` and
queues an observe notice in `.pending-context.jsonl`, and `opencode`
(`"observe"` mode) exits `0` with
`{"action":"allow","context":"[WOULD-BLOCK] ..."}` and empty stderr.

macOS / Linux (bash):

```bash
python3 -m py_compile shared/hooks/dispatch.py shared/hooks/ait_hooks/hooks/<hook_module>.py
python3 tests/hooks/test-ait-hooks-core.py
python3 tests/hooks/test-ait-hooks-adapters.py
python3 tests/hooks/test-ait-hooks-tier2.py
python3 tests/hooks/test-ait-hooks-opencode.py
python3 tests/hooks/test-ait-hooks-guards.py
python3 tests/hooks/test-ait-hooks-lifecycle.py
python3 tests/hooks/test-ait-hooks-pre-emit.py
python3 tests/hooks/test-register-hooks.py
python3 tests/hooks/test-generate-harness-matrix.py
python3 scripts/check-hook-parity.py shared/hooks/hooks-manifest.json scripts/setup-user-hooks.sh scripts/setup-user-hooks.ps1 scripts/build-deploy.sh
python3 scripts/generate-harness-matrix.py --write
python3 scripts/generate-harness-matrix.py --check
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"git status"},"cwd":"/tmp"}' | env HOME=/tmp/ait-hook-verify python3 shared/hooks/dispatch.py --harness claude-code --event PreToolUse --group shell
printf '%s' '{"toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"git status"}},"hookEventName":"PreToolUse","cwd":"/tmp"}' | env HOME=/tmp/ait-hook-verify python3 shared/hooks/dispatch.py --harness antigravity --event PreToolUse --group shell
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"git status && git log"},"cwd":"/tmp"}' | env HOME=/tmp/ait-hook-verify python3 shared/hooks/dispatch.py --harness claude-code --event PreToolUse --group shell
printf '%s' '{"toolCall":{"id":"t2","name":"run_command","args":{"CommandLine":"git status && git log"}},"hookEventName":"PreToolUse","cwd":"/tmp"}' | env HOME=/tmp/ait-hook-verify python3 shared/hooks/dispatch.py --harness antigravity --event PreToolUse --group shell
printf '%s' '{"event":"tool.execute.before","session_id":"s1","cwd":"/tmp","tool":"shell","input":{"command":"git status"}}' | env HOME=/tmp/ait-hook-verify python3 shared/hooks/dispatch.py --harness opencode --event tool.execute.before --group shell
printf '%s' '{"event":"tool.execute.before","session_id":"s1","cwd":"/tmp","tool":"shell","input":{"command":"git status && git log"}}' | env HOME=/tmp/ait-hook-verify python3 shared/hooks/dispatch.py --harness opencode --event tool.execute.before --group shell
```

Windows (PowerShell):

```powershell
python -m py_compile shared\hooks\dispatch.py shared\hooks\ait_hooks\hooks\<hook_module>.py
python tests\hooks\test-ait-hooks-core.py
python tests\hooks\test-ait-hooks-adapters.py
python tests\hooks\test-ait-hooks-tier2.py
python tests\hooks\test-ait-hooks-opencode.py
python tests\hooks\test-ait-hooks-guards.py
python tests\hooks\test-ait-hooks-lifecycle.py
python tests\hooks\test-ait-hooks-pre-emit.py
python tests\hooks\test-register-hooks.py
python tests\hooks\test-generate-harness-matrix.py
python scripts\check-hook-parity.py shared\hooks\hooks-manifest.json scripts\setup-user-hooks.sh scripts\setup-user-hooks.ps1 scripts\build-deploy.sh
python scripts\generate-harness-matrix.py --write
python scripts\generate-harness-matrix.py --check
$origHome = $env:USERPROFILE
try {
    $env:USERPROFILE = "$env:TEMP\ait-hook-verify"
    '{"tool_name":"Bash","tool_input":{"command":"git status"},"cwd":"C:\\Temp"}' | python shared\hooks\dispatch.py --harness claude-code --event PreToolUse --group shell
    '{"toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"git status"}},"hookEventName":"PreToolUse","cwd":"C:\\Temp"}' | python shared\hooks\dispatch.py --harness antigravity --event PreToolUse --group shell
    '{"tool_name":"Bash","tool_input":{"command":"git status && git log"},"cwd":"C:\\Temp"}' | python shared\hooks\dispatch.py --harness claude-code --event PreToolUse --group shell
    '{"toolCall":{"id":"t2","name":"run_command","args":{"CommandLine":"git status && git log"}},"hookEventName":"PreToolUse","cwd":"C:\\Temp"}' | python shared\hooks\dispatch.py --harness antigravity --event PreToolUse --group shell
    '{"event":"tool.execute.before","session_id":"s1","cwd":"C:\\Temp","tool":"shell","input":{"command":"git status"}}' | python shared\hooks\dispatch.py --harness opencode --event tool.execute.before --group shell
    '{"event":"tool.execute.before","session_id":"s1","cwd":"C:\\Temp","tool":"shell","input":{"command":"git status && git log"}}' | python shared\hooks\dispatch.py --harness opencode --event tool.execute.before --group shell
} finally {
    $env:USERPROFILE = $origHome
}
```

## Common mistakes

| Mistake | Fix |
| --- | --- |
| Shipping a new `pre_tool_use` hook or newly onboarded harness in `"enforce"` mode. | Start in `"observe"` with `"default": "observe"` for 7+ active calendar days and complete the log review checklist before promoting. |
| Using `spawnSync` inside an OpenCode V2 `plugin-ts` shim. | Pre-filter by V2 tool name in TypeScript and invoke `dispatch.py --harness opencode` via non-blocking async `child_process.spawn`; `register-hooks.py` refuses to deploy plugin code that contains `spawnSync`. |
| Editing `~/.config/opencode/plugins/aitools/index.ts` by hand. | Change the template in `shared/hooks/ait_hooks/adapters/opencode.py` and re-run `setup-user-hooks`; the file is generated and overwritten (previous copy backed up under `~/.aitools/backups/opencode-plugin/`). |
| Copying OpenCode V1 `@opencode-ai/plugin` string-key hook maps. | Target OpenCode V2 `@opencode/plugin` `Plugin.define({ id, async setup(ctx) })` on mutable `event` objects. |
| Resolving target paths against `os.getcwd()` or lexical `Path.resolve()`. | Call `resolve_safe_path()` in `shared/hooks/ait_hooks/lib/path_walk.py` anchored to `event.cwd` so intermediate symlinks expand before `..`. |
| Returning non-zero exit codes or foreign JSON keys on Antigravity. | Emit exit `0` with strict camelCase protojson only; rely on `pre_emit.py` validation and queue observe context through `.pending-context.jsonl`. |
| Executing helper scripts from `<project>/scripts/*`. | Resolve installed binaries exclusively through `resolve_installed_bin()` in `shared/hooks/ait_hooks/runtime.py` (`~/.aitools/bin/`). |
| Hardcoding hook IDs or filenames in setup or build scripts. | Declare every hook solely in `shared/hooks/hooks-manifest.json` and run `scripts/check-hook-parity.py`. |
| Running only Python unit imports or writing smoke logs to real `HOME`. | Execute spawned-CLI `dispatch.py` smoke and negative-control checks under an isolated temporary `HOME`. |
| Writing raw prompts, file contents, or home paths into hook logs. | Route all logs and telemetry through `log_hook()`, `emit_telemetry()`, and `emit_compliance_log()` (`sanitize_for_log()`). |
| Copying `viewsesh` multi-RFC EARS/REQ ceremony into `aitools` hook specs. | Fill the lean 8-section template above and cite `reference/harness-matrix.md` and `/tool-ops`. |

## Red flags

Stop and revise the hook specification before writing implementation code when
any condition below applies:

- A `pre_tool_use` hook or newly onboarded harness defaults to `"enforce"`
  instead of `"observe"`.
- An OpenCode V2 integration proposes stdin/stdout JSON command configuration,
  V1 plugin exports, or synchronous `spawnSync`.
- A path-sensitive hook omits `resolve_safe_path()`, resolves relative to
  process CWD instead of `event.cwd`, or checks only one target in a multi-file
  patch.
- The test plan lists only positive matches and omits negative controls,
  near-miss exemptions, or spawned-CLI wire checks.
- The spec cites raw governed registry file paths instead of governing skills
  (`/tool-ops`, `/glossary`, `/incident`, `/frameworks`, `/tool-registry`).
- Logs or denial messages include unredacted user home paths, email addresses,
  raw file bodies, or credential strings.
- CLI and Desktop surfaces of a harness share a single qualification status
  without separate verification.

## Cross-references

- Hook lifecycle governance: `.claude/rules/hook-lifecycle.md`
- Observe-then-enforce rollout rules: `.claude/rules/hook-rollout.md` and
  `reference/framework-hook-rollout.md`
- Cross-platform and hook portability rules: `.claude/rules/cross-platform.md`
- Generated harness capability matrix: `reference/harness-matrix.md` and
  `scripts/generate-harness-matrix.py`
- Hook engine and shared libraries: `shared/hooks/dispatch.py`,
  `shared/hooks/hooks-manifest.json`, `shared/hooks/ait_hooks/ir.py`,
  `shared/hooks/ait_hooks/runtime.py`, `shared/hooks/ait_hooks/state.py`,
  `shared/hooks/ait_hooks/dedup.py`, `shared/hooks/ait_hooks/registry.py`,
  `shared/hooks/ait_hooks/lib/pre_emit.py`,
  `shared/hooks/ait_hooks/lib/path_walk.py`
- OpenCode V2 adapter and generated plugin template:
  `shared/hooks/ait_hooks/adapters/opencode.py`
- Registration and parity validation: `scripts/register-hooks.py`,
  `scripts/setup-user-hooks.sh/.ps1`, `scripts/check-hook-parity.py`
- User-scope fan-out map (where each harness's files land):
  `reference/deploy-harness-fanout.md`
- Per-harness operational specs and governed skills:
  `reference/tool-ops-claude-code.md`, `reference/tool-ops-antigravity.md`,
  `reference/tool-ops-grok-build.md`, `reference/tool-ops-codex.md`,
  `reference/tool-ops-opencode.md`, `/tool-ops`, `/glossary`, `/incident`,
  `/frameworks`, `/tool-registry`
