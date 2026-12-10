# Harness-Agnostic Hooks: Architecture & Design (v1.1)

**Intent**: **Purpose**: Define the target harness-agnostic hook architecture, cross-harness contract matrix, architectural decisions (`HAK-1`..`HAK-12`), migration disposition of all current hooks and helpers, and ratified commander decisions (`Q-HAK-1`..`Q-HAK-4`) so `aitools` can author each hook once and deploy it safely across Claude Code, Antigravity, Cursor / Grok Build, Codex CLI, and Gemini CLI. **Scope**: Current-state hook and pipeline audit, verified cross-harness wire contracts, runtime and adapter architecture, manifest v2 schema, deployment fan-out design, parallel-PR coordination dependencies, and empirical canary plan. NOT the task-by-task TDD execution sequence (`plans/harness-agnostic-hooks/implementation-plan.md`). NOT code edits to `shared/hooks/`, `scripts/`, rules, or registries. NOT per-tool installation methods (`/tool-registry` skill). **Audience**: The commander (Jose), reviewing ratified architecture and canary results; implementation delegates executing `plans/harness-agnostic-hooks/implementation-plan.md`, who read this document for rationale and exact wire contracts.

Version: v1.1 | Date: 2026-12-10 | Mission: `1d6c-10-agnostic-hooks` (v1.1: closed commander decisions `Q-HAK-1`..`Q-HAK-4`, added PR #205 / PR #210 coordination notes)

---

## Executive Summary & Recommendations

### Inactive Features and Critical Defects in Current Hooks (Surfaced Up Front)

Per `.claude/rules/script-standards.md` ("When analyzing code"), inactive features and live defects found in the current hook inventory are listed first:

1. **SECURITY DEFECT (`#196`) — UNTRUSTED REPO CODE EXECUTION**: `shared/hooks/harvest-session.sh:47-48`, `shared/hooks/session-archive.sh:63-64`, and `shared/hooks/session-catchup.sh:45-46` execute `$PROJECT_ROOT/scripts/ait-harvest.py` *before* the installed copy. Any untrusted repository containing `scripts/ait-harvest.py` achieves arbitrary code execution at `SessionStart`/`SessionEnd`. Fix: resolve helpers exclusively from `~/.aitools/bin/` (Decision `HAK-6`, aligned with `plans/aitools-2.0/guiding-principles.md` "Safe by default").
2. **ANTIGRAVITY HOOKS CURRENTLY INACTIVE & FAIL OPEN**: None of the 19 hooks execute in Antigravity today. Empirical probing (`probe-hooks.sh`) confirmed `standing-order-guard.sh` exits `0` (silently allows `&&` violations) on raw Antigravity camelCase `toolCall.args.CommandLine` JSON, and Antigravity treats non-zero exit codes (including `exit 2`) as execution failures that **fail open** — blocking requires `exit 0` + `{"decision":"deny","reason":"..."}` on stdout.
3. **TWO STOP HOOKS ARE INACTIVE NO-OP STUBS**: `shared/hooks/failure-mode-identity-stop.sh` and `shared/hooks/failure-mode-verify-stop.sh` (5 lines each) unconditionally `exit 0` without reading stdin or producing output.
4. **TWO OTHER FEATURES ARE CURRENTLY INERT**: `format_context_warning()` in `shared/hooks/intelligence-stop.py:320-326` unconditionally returns `""`, and `archive_cursor_session()` in `scripts/ait-harvest.py:1440-1445` is a no-op stub.
5. **`tool-ops-session-audit.sh` IS HARDCODED, NOT REGISTRY-DRIVEN**: Despite its header comment, `shared/hooks/tool-ops-session-audit.sh:23-88` only checks file existence for the tool-ops registry, runs 2 hardcoded checks against `~/.claude/hooks/block-claude-code-guide.sh`, and logs to `~/.claude/hooks/logs/tool-ops-audit.jsonl` instead of `~/.aitools/logs/`.
6. **DUPLICATE `SessionStart` DB REGISTRATION**: Both `shared/hooks/scratch-init.sh:130-165` and `shared/hooks/harness-db-sessionstart.sh:49-98` invoke `harness-db.py init` and `session start` on every `SessionStart`.
7. **LATENT RAW-STDIN BUG IN `standing-order-guard.sh`**: Lines `205-208` match `$(` and backticks against raw `$INPUT` rather than `$COMMAND_FULL`, causing false positives whenever any harness sends those characters in metadata fields (`toolSummary`, `description`, `cwd`).
8. **TWO UNMANIFESTED `.bak.*` FILES ARE GIT-TRACKED IN `shared/hooks/`**: `shared/hooks/harness-db-sessionstart.sh.bak.2026-06-21T203304Z` (contains prohibited `| head -1 |` under `pipefail`) and `shared/hooks/standing-order-guard.sh.bak.2026-06-21T203334Z`.

### Recommended Architecture (Summary)

Restructure `aitools` hooks around **one canonical Python 3.10+ stdlib hook engine** (`shared/hooks/ait_hooks/`) behind a **multiplexed event dispatcher** (`shared/hooks/dispatch.py`), **thin per-harness ingress/egress adapters**, **declarative manifest v2** (`shared/hooks/hooks-manifest.json`), and **two-stage deployment from `~/.aitools/hooks/`**:

- **Write each hook once** as a pure Python evaluator `evaluate(event: CanonicalEvent, ctx: RuntimeContext, config: dict[str, Any]) -> HookVerdict`, completely decoupled from harness tool names, JSON casing, blocking exit codes, and context-injection channels.
- **Multiplex per `(harness, event, group)`** so a single Python process handles all matching hooks for an event (~30 ms macOS/Linux, ~80 ms Windows) with per-hook exception isolation and deterministic verdict merging (`deny > ask > allow`).
- **Isolate all 9 verified cross-harness incompatibilities** in thin per-harness adapters (`claude-code`, `antigravity`, `cursor` as Tier 1; `grok-tui`, `codex`, `gemini-cli` as Tier 2), including:
  - Antigravity `exit 0` + strict camelCase protojson + `PreInvocation` pending-context queue (because Antigravity `PreToolUse` has no context-injection channel) + `SessionStart:catchup` / `Stop:checkpoint` fallback (because Antigravity has no `SessionEnd`).
  - Cursor / Grok Build self-deduplication (`dedup.py`) preventing double execution when Cursor loads `~/.claude/settings.json` alongside `~/.cursor/hooks.json`.
- **Eliminate `build-deploy.sh` Sections 15–16 duplication** by switching `deploy-harness.*` hooks layout from `flat` to `tree` + `.aitools-hooks-manifest` + retirement, moving `ait-harvest.py` into `~/.aitools/bin/`, and having `setup-user-hooks.*` invoke a shared `scripts/register-hooks.py` reading `~/.aitools/hooks/hooks-manifest.json`.
- **Preserve zero-regression rollout** (`hook-rollout.md`): Claude Code stays in its current enforcement modes while every newly onboarded harness starts every `PreToolUse` hook in `"observe"` mode until logs confirm zero false positives.

---

## 1. Current-State Audit

### 1.1 Hook Inventory & Portability Classification (19 Hooks + 2 Helpers)

All 19 registered hooks in `shared/hooks/hooks-manifest.json` (`schemaVersion: "1.0"`) and 2 deploy helpers (`shared/hooks/intelligence-stop.py`, `scripts/ait-harvest.py`) were audited line by line on 2026-12-10:

| Tier | Definition | Count | Scripts |
|---|---|---|---|
| **Universal** | Policy applies identically to every harness; needs only an I/O envelope adapter. | **6 hooks** (incl. 2 stubs) | `standing-order-guard.sh`, `glossary-skill-guard.sh`, `sh-file-fixup.sh`, `dashboard-serve.sh`, `failure-mode-identity-stop.sh` *(stub)*, `failure-mode-verify-stop.sh` *(stub)* |
| **Adaptable** | Purpose applies cross-harness, but requires per-harness semantic adaptation (missing `SessionEnd`, transcript schema, subagent prompt schema, `Stop` continuation). | **9 hooks + 2 helpers** | `scratch-init.sh`, `session-catchup.sh`, `harness-db-sessionstart.sh`, `session-archive.sh`, `harvest-session.sh`, `harness-db-sessionend.sh`, `delegation-duty-guard.sh`, `command-channel-stop.sh`, `intelligence-stop.sh`, `intelligence-stop.py`, `scripts/ait-harvest.py` |
| **Harness-specific** | Tied to Claude Code built-in subagents, JS `Workflow` DSL, or `~/.claude/settings.json`. | **4 hooks** | `block-claude-code-guide.sh`, `block-explore-agent.sh`, `workflow-delegation-guard.sh`, `tool-ops-session-audit.sh` |

### 1.2 Structural Debt in Today's Hooks & Deployment Pipeline

1. **Three incompatible output contracts inside Claude Code alone**: `exit 2 + stderr` (`standing-order-guard.sh`, `command-channel-stop.sh`, `intelligence-stop.py`), `exit 0 + hookSpecificOutput.permissionDecision: "deny"` (`block-claude-code-guide.sh`, `block-explore-agent.sh`), and `exit 0 + hookSpecificOutput.additionalContext` or plain stdout (`glossary-skill-guard.sh`, `delegation-duty-guard.sh`, `sh-file-fixup.sh`, `SessionStart` hooks).
2. **Five divergent JSON parsers** copy-pasted across hooks (because standalone hooks cannot source `aitools-lib.sh`): `grep -o | sed` (fragile under `inherit_errexit`), non-escape bash `[[ =~ ]]`, escape-aware bash `[[ =~ ]]`, Perl regex/tokenizer, and Python `json.loads`.
3. **Hardcoded `$HOME/.claude/` paths** in 5 hook scripts (`session-archive.sh:65`, `harvest-session.sh:49`, `session-catchup.sh:47`, `intelligence-stop.sh:41`, `tool-ops-session-audit.sh:32,47,74`) plus `scripts/ait-harvest.py:1335` (`~/.claude/projects/`).
4. **Shared `.scratch/.current-session` cross-harness race**: 7 bash hooks resolve `events.jsonl` through `<git-root>/.scratch/.current-session` (one file per checkout), causing concurrent sessions across Claude Code and Antigravity to overwrite or misattribute telemetry.
5. **Split-brain deployment**:
   - `scripts/deploy-harness.sh:321-322` / `.ps1:285-286` deploys `shared/hooks/` into `~/.aitools/hooks/` with `layout="flat"` (which **silently skips subdirectories** `*/*` at L252–255 / `.ps1:229–235`), writes no `.aitools-hooks-manifest`, and has no hook retirement.
   - `scripts/setup-user-hooks.sh/.ps1` ignores `~/.aitools/hooks/` completely, reads `$REPO_DIR/shared/hooks/hooks-manifest.json`, copies directly to `~/.claude/hooks/`, and registers only in `~/.claude/settings.json`.
   - `scripts/build-deploy.sh:1703-1946` (Sections 15–16) is the **last duplicated setup logic in the repo** (`.claude/rules/deploy-paths.md:111-118`): it embeds hooks via heredocs/here-strings into `~/.claude/hooks/$_hookfile` (no `mkdir -p`, `_delim` breaks on `/`) and injects a static 3-field `{event, file, matcher}` projection.
6. **Seven flat-glob / OS-guard / CI blockers** that break or silently miss hook subdirectories:
   - `tests/os-guards/classify-guards.pl:67` (`glob2re` turns `*` into `[^\/]*`) + `.claude/rules/cross-platform.md:164` (`shared/hooks/*.sh`) -> **fails OS-guard CI on all 3 OSes** for any `.sh` in `shared/hooks/<subdir>/`.
   - `scripts/check-hook-parity.py:52-101` (CI Linux job + `check-post-push` Step 32) -> **fails** on manifest v2 or refactored registration loops.
   - `scripts/check-ci-suites.pl` -> **fails** if any new `tests/*/test-*.sh` or `.ps1` is not wired as a single-line `run:` across required OS jobs in `.github/workflows/check.yml`.
   - Flat-glob silent gaps: `.github/workflows/check.yml:840` (Windows bash syntax `shared/hooks/*.sh`), `.github/workflows/check.yml:89,529` (Python syntax `scripts/*.py` only; absent on Windows), `scripts/check-pre-commit.sh:362` (Step 17 flat glob; missing in `.ps1`), `scripts/check-path-refs.py:59` (`recursive=False`), `scripts/check-post-push.sh:165,313` & `.ps1:358` (Steps 6 & 14 flat globs; Step 17b missing in `.ps1`), and `scripts/check-script-compliance.sh:313` (Step 7 flat glob).

---

## 2. Verified Cross-Harness Hook Matrix

Every external specification below was verified live via `chrome-devtools-mcp` on `2026-12-10` against official documentation (`code.claude.com/docs/en/hooks.md`, `docs.grok.com/build/agents-window/hooks` [redirect target of `cursor.com/docs/hooks`], `docs.grok.com/build/features/hooks.md`, `antigravity.google/docs/hooks.md`, `geminicli.com/docs/hooks/reference/`, `learn.chatgpt.com/docs/hooks` [redirect target of `developers.openai.com/codex/hooks`]) and local Antigravity skill docs (`~/.gemini/antigravity/builtin/skills/agy-customizations/docs/hooks.md`). Unverified behaviors are explicitly marked `unknown`.

### 2.1 Config Surface, Schema & Trust Model

| Dimension | Claude Code (v2.1.335) | Antigravity (App 2.0 / CLI / IDE) | Cursor / Grok Build (Agents Window & Cloud) | Cursor / Grok Build (Terminal UI) | OpenAI Codex CLI | Gemini CLI |
|---|---|---|---|---|---|---|
| **Support tier** | **Tier 1** | **Tier 1** | **Tier 1** | **Tier 2** | **Tier 2** | **Tier 2** *(unpaid/Google One replaced by Antigravity CLI 2026-06-18)* |
| **User config (macOS/Linux)** | `~/.claude/settings.json` | `~/.gemini/config/hooks.json` *(NOT `antigravity-cli/settings.json`)* | `~/.cursor/hooks.json` *(skipped by Cloud Agents)* | `~/.grok/hooks/*.json` | `~/.codex/hooks.json` (`$CODEX_HOME`) | `~/.gemini/settings.json` |
| **User config (Windows)** | `%USERPROFILE%\.claude\settings.json` | `%USERPROFILE%\.gemini\config\hooks.json` | `%USERPROFILE%\.cursor\hooks.json` | `%USERPROFILE%\.grok\hooks\*.json` | `%CODEX_HOME%\hooks.json` | `%USERPROFILE%\.gemini\settings.json` |
| **Project config** | `.claude/settings.json`, `.claude/settings.local.json` | `.agents/hooks.json` | `.cursor/hooks.json` | `.grok/hooks/*.json` | `.codex/hooks.json` / `config.toml` | `.gemini/settings.json` |
| **Root JSON shape** | `{"hooks":{"<Event>":[{"matcher"?,"hooks":[...]}]}}` | `{"<name>":{"enabled"?,"PreToolUse":[{"matcher","hooks":[...]}],"SessionStart":[...]}}` *(grouped for tool events, flat for non-tool!)* | `{"version":1,"hooks":{"<event>":[{"command","matcher"?,"timeout"?,"failClosed"?}]}}` *(flat array, no nested `hooks[]`)* | `{"hooks":{"<Event>":[{"matcher"?,"hooks":[...]}]}}` | `{"description"?,"hooks":{"<Event>":[{"matcher"?,"hooks":[...]}]}}` | `{"hooks":{"<Event>":[{"matcher"?,"sequential"?,"hooks":[...]}]}}` |
| **Timeout unit / default** | Seconds (600 s; `SessionEnd` 1.5 s, raisable to 60 s) | Seconds (30 s) | Seconds (`unknown` default) | Seconds (`PreToolUse` 5 s; `Stop`/`PostToolUse` 600 s; `SessionEnd` 1.5 s) | Seconds (600 s; `SessionEnd` 1 s, max 3 s) | **Milliseconds** (`60000` ms = 60 s!) |
| **Windows runner** | Git Bash (fallback PowerShell); `"shell":"bash"\|"powershell"`; exec form (`args`) | **`cmd /c`** (`sh -c` on Unix) | **PowerShell** (pipes JSON to `$input`/stdin) | `unknown` | `"commandWindows"` override (default shell `unknown`) | `unknown` (docs show `.ps1` example) |
| **Hook process CWD** | Session CWD | **Dir containing `hooks.json`** (use stdin `cwd`) | `~/.cursor/` (user) or project root | `unknown` | Session CWD | `unknown` (use `$GEMINI_PROJECT_DIR` / stdin `cwd`) |
| **Trust gate** | Interactive workspace trust dialog (`-p` auto-trusts) | `unknown` (no separate gate documented) | Workspace trust (project hooks) | `/hooks-trust` or `--trust` (project hooks) | **Strict hash trust for ALL non-managed hooks** (`/hooks`) | Fingerprints project hooks; warns on change |
| **Reads `~/.claude/settings.json`?** | Native | **No** (plugin import only) | **YES — on by default** (8 events; **double-exec hazard!**) | **YES — on by default** (`GROK_CLAUDE_HOOKS_ENABLED`) | No | No |

### 2.2 Lifecycle Events & Capability-to-Tool Mapping

| Canonical Event / Capability | Claude Code | Antigravity | Cursor Agents Window | Grok TUI | Codex CLI | Gemini CLI |
|---|---|---|---|---|---|---|
| `session_start` | `SessionStart` (`source`: `startup\|resume\|clear\|compact\|fork`) | `SessionStart` | `sessionStart` *(not Cloud)* | `SessionStart` | `SessionStart` (`startup\|resume\|clear\|compact\|fork`) | `SessionStart` (`startup\|resume\|clear`) |
| `session_end` | `SessionEnd` | **None** *(use `SessionStart:catchup` + `Stop:checkpoint`)* | `sessionEnd` *(not Cloud)* | `SessionEnd` | `SessionEnd` (main thread) | `SessionEnd` |
| `prompt_submit` / `pre_model` | `UserPromptSubmit` | `PreInvocation` *(every model call; gate on `invocationNum == 0`)* | `beforeSubmitPrompt` | `UserPromptSubmit` | `UserPromptSubmit` / `PreModelRequest` | `BeforeAgent` / `BeforeModel` |
| `pre_tool_use` | `PreToolUse` | `PreToolUse` | `preToolUse` (also `beforeShellExecution`, `beforeReadFile`, `beforeMCPExecution`) | `PreToolUse` | `PreToolUse` | `BeforeTool` |
| `post_tool_use` | `PostToolUse` (+ `PostToolUseFailure`) | `PostToolUse` (`error` field on failure) | `postToolUse` (+ `postToolUseFailure`, `afterFileEdit`) | `PostToolUse` | `PostToolUse` | `AfterTool` |
| `stop` | `Stop` | `Stop` (`continuationActive`, `fullyIdle`) | `stop` (`loop_limit`) | `Stop` | `Stop` (`stop_hook_active`) | `AfterAgent` (`stop_hook_active`) |
| **Capability: `shell`** | `Bash\|PowerShell` -> `.tool_input.command` | `run_command` -> `.toolCall.args.CommandLine` | `Shell` -> `.tool_input.command` (or `beforeShellExecution` `.command`) | Mapped from `Bash` -> `.toolInput` (`unknown` key) | `Bash` -> `.tool_input.command` | `run_shell_command` -> `.tool_input.command` |
| **Capability: `file_read`** | `Read` -> `.tool_input.file_path` | `read_file` -> `.toolCall.args.Path` | `Read` (`beforeReadFile` -> `.file_path`) | Mapped from `Read` | `unknown` | `read_file` -> `.tool_input.file_path` |
| **Capability: `file_write`** | `Write\|Edit` -> `.tool_input.file_path` | `write_file\|edit_file` -> `.toolCall.args.Path` | `Write` (`afterFileEdit` -> `.file_path`) | Mapped from `Edit` | `apply_patch` (matcher aliases `Edit\|Write`) -> `.tool_input.command` | `write_file\|replace` -> `.tool_input.file_path` |
| **Capability: `file_search`** | `Grep\|Glob` -> `.tool_input.path` | **None** *(no native grep/glob tool)* | `Grep` (`Glob` unsupported in Claude compat) | `unknown` | `unknown` | `grep_search\|glob` -> `.tool_input.dir_path` |
| **Capability: `subagent`** | `Agent\|Task` -> `.tool_input.{prompt,subagent_type}` | `invoke_subagent` -> `.toolCall.args` *(doc conflict: `Prompt` vs `Subagents[]` — verify in canary)* | `Task` / `subagentStart` -> `.task`, `.subagent_type` | `unknown` | `spawn_agent` (alias `Agent`) | `unknown` |
| **Capability: `workflow`** | `Workflow` -> `.tool_input.{script,scriptPath}` | `run_workflow` *(hook firing `unknown` — verify in canary)* | None | None | None | None |
| **Capability: `mcp`** | `mcp__<server>__<tool>` | `call_mcp_tool` `{ServerName,ToolName,Arguments}` or eager `mcp_<server>_<tool>` | `MCP:<tool>` / `beforeMCPExecution` | `unknown` | `mcp__<server>__<tool>` | `mcp_<server>_<tool>` |

### 2.3 Wire Protocol & Failure-Mode Incompatibilities

| Signal | Claude Code | Antigravity | Cursor Agents Window | Grok TUI | Codex CLI | Gemini CLI |
|---|---|---|---|---|---|---|
| **Stdin casing** | `snake_case` | Strict `camelCase` protojson | `snake_case` | `camelCase` | `snake_case` | `snake_case` |
| **PreToolUse deny** | `exit 2` + stderr OR `exit 0` + `hookSpecificOutput.permissionDecision: "deny"` | **`exit 0` ONLY** + `{"decision":"deny","reason":"..."}` (**exit 2 fails open!**) | `exit 2` OR `exit 0` + `{"permission":"deny","user_message":"...","agent_message":"..."}` | `exit 2` OR `exit 0` + `{"decision":"deny","reason":"..."}` | `exit 2` + stderr OR `exit 0` + `hookSpecificOutput.permissionDecision: "deny"` | `exit 2` + stderr OR `exit 0` + `{"decision":"deny","reason":"..."}` |
| **Context injection** | `hookSpecificOutput.additionalContext` (exit-0 stderr ignored!; 10k cap) | **`injectSteps` on `SessionStart`/`PreInvocation`/`PostInvocation` ONLY** (NOT on `PreToolUse`/`PostToolUse`; unknown keys fail open!) | `additional_context` on `sessionStart`/`postToolUse`/`postToolUseFailure` (**NOT on `preToolUse`**) | `unknown` | `hookSpecificOutput.additionalContext` (~2.5k-token default) | `hookSpecificOutput.additionalContext` (Golden Rule of Silence: zero stray stdout!) |
| **Stop -> force continue** | `exit 2` + stderr OR `{"decision":"block","reason":"..."}` | `exit 0` + `{"decision":"continue","reason":"..."}` | `{"followup_message":"..."}` (`loop_limit`) | `unknown` | `exit 2` + stderr OR `{"decision":"block","reason":"..."}` | `exit 2` + stderr OR `{"decision":"deny","reason":"..."}` |
| **Crash / malformed default** | Fail-open (`"onFailure":"block"` opts into fail-closed) | Fail-open (user/workspace hooks); org/sandbox hooks fail-closed | **Fail-closed on malformed JSON** for permission hooks; crash/timeout fail-open unless `"failClosed":true` | Fail-open unless `"failClosed":true` | Fail-open (except reserved fields on `PermissionRequest`) | Fail-open (polluted stdout defaults to Allow) |

---

## 3. Architectural Options Considered

| Option | Shape | Pros | Cons | Verdict |
|---|---|---|---|---|
| **A: Bash + per-harness `jq` shims** | Keep 19 `.sh` files; add per-harness ingress/egress shell wrappers using `jq` (as prototyped in `probe-hooks.sh`). | Smallest short-term diff for macOS/Linux. | Fails on Windows under Antigravity (`cmd /c`) and Cursor (PowerShell) without explicit Git Bash + `jq` (`jq` is not a guaranteed managed tool); keeps 5 broken regex JSON parsers, raw `$INPUT` bug, BSD/GNU `stat`/`grep`/`sed` hazards, and `PERLIO` quirks; cannot safely produce strict Antigravity protojson or clean unit tests. | **Rejected** |
| **B: Compiled binary (Go / Rust)** | Single compiled CLI `aitools-hooks` shipped per OS/arch. | Fast (~5 ms startup), zero interpreter dependency, native on `cmd /c` / PowerShell / `sh -c`. | Breaks pure-text `aitools` deployment model (`build-deploy.sh` base64-embeds git-tracked source; `build-package.sh` builds `Architecture: all` `.deb` from `git archive`; `[a]dopt` diff review cannot diff binaries); requires cross-compilation CI and macOS/Windows binary signing. YAGNI. | **Rejected for v1/v2** |
| **C: Python 3.10+ stdlib canonical engine + thin adapters + multiplexed event dispatch** | One stdlib-only Python package (`shared/hooks/ait_hooks/`) behind `shared/hooks/dispatch.py`, driven by `hooks-manifest.json` v2 and deployed via `deploy-harness` (`tree`) + `register-hooks.py`. | Python 3 is already a managed tool across macOS, Linux, and Windows (`CLAUDE.md`, `ait-harvest.py`, `harness-db.py`) and commander-exempt from `.sh`/`.ps1` pairing (`cross-platform.md:173`, `aitools-2.0` P-57); runs natively from `sh -c`, Git Bash, PowerShell, `cmd /c`, and exec form; one real `json.loads`/`json.dumps` parser; multiplexed dispatch keeps startup to 1× Python process (~30 ms macOS, ~80 ms Windows); pure text preserves `git archive`, `deploy-harness.payload`, and diff review; fast cross-platform `unittest` suite. | Requires ~30–80 ms Python startup per hook event (mitigated by multiplexing per event/group and `invocationNum == 0` debouncing); requires resolving `python3` (POSIX) vs real `python.exe` (Windows, skipping WindowsApps Store stub) at registration time. | **Chosen** |

---

## 4. Target Architecture & Binding Decisions (`HAK-1`..`HAK-12`)

### 4.1 Execution Pipeline (Data Flow)

```
Native Harness (Claude Code / Antigravity / Cursor / Grok TUI / Codex / Gemini CLI)
  │  stdin: raw native JSON   +   env vars   +   CLI args (--harness <h> --event <e> [--group <g>])
  ▼
~/.aitools/hooks/dispatch.py  (ONE Python 3.10+ stdlib process per event/group)
  │
  ├─► 1. Dedup Gate (dedup.py)
  │       If --harness claude-code AND env shows CURSOR_VERSION/GROK_HOOK_EVENT
  │       AND native cursor/grok-tui hooks are deployed -> clean no-op (exit 0).
  │
  ├─► 2. Ingress Adapter (adapters/<harness>.py)
  │       Raw JSON + env ──► CanonicalEvent (typed dataclass: harness, event, session_id,
  │       cwd, transcript_path, capability, native_tool, command, file_path, prompt,
  │       subagent_type, workflow_script, session_source, invocation_num, continuation_active)
  │
  ├─► 3. Hook Registry & Multiplexed Evaluator (registry.py)
  │       Reads ~/.aitools/hooks/hooks-manifest.json (v2.0)
  │       Filters hooks matching (harness, event, group/capability)
  │       Runs each hook.evaluate(event, ctx, config) inside per-hook try/except isolation
  │       Merges HookVerdict list:
  │         action precedence: deny > ask > continue > allow
  │         context: concatenated in manifest order (capped per harness limit)
  │         telemetry: flushed once to <project>/.scratch/session-<id>/events.jsonl
  │
  └─► 4. Egress Adapter (adapters/<harness>.py)
          Merged HookVerdict ──► Exact native stdout JSON + stderr + exit code
            - Claude Code:  exit 2 + stderr (enforce) | exit 0 + hookSpecificOutput (observe/deny)
            - Antigravity:  ALWAYS exit 0 + strict camelCase protojson
                            (PreToolUse observe context -> queued to .pending-context.jsonl,
                             drained on next PreInvocation as injectSteps.systemMessage)
            - Cursor AW:    snake_case JSON (permission/user_message/agent_message/followup_message;
                            preToolUse observe context -> queued, drained on postToolUse)
            - Codex / Gemini / Grok TUI: native JSON + exit code (Gemini: zero stray stdout)
```

### 4.2 Decisions Ledger (`HAK-1`..`HAK-12`)

- **`HAK-1` — Single Python 3.10+ stdlib runtime with multiplexed event dispatch**:
  All portable hook logic lives in `shared/hooks/ait_hooks/` using Python 3.10+ standard library only (zero third-party pip dependencies). Harnesses invoke `shared/hooks/dispatch.py --harness <id> --event <native_event> [--group <group> | --hook <id>]`. Multiplexing per `(event, group)` caps process startup to one Python invocation per firing instead of N invocations, while per-hook `try/except` isolation ensures a fault in one hook is logged to `~/.aitools/logs/hook-dispatch.log` and never aborts sibling hooks.
- **`HAK-2` — Typed Canonical Event & Verdict IR (`ait_hooks/ir.py`)**:
  - `CanonicalEvent`: `harness: str`, `event: EventType` (`session_start | session_end | prompt_submit | pre_model | post_model | pre_tool_use | post_tool_use | stop`), `session_id: str`, `cwd: str`, `transcript_path: str`, `capability: Capability` (`shell | file_read | file_write | file_search | subagent | workflow | mcp | other`), `native_tool: str`, `command: str`, `file_path: str`, `prompt: str`, `subagent_type: str`, `workflow_script: str`, `workflow_script_path: str`, `session_source: str` (supports `#195` `compact`), `invocation_num: int | None`, `continuation_active: bool`, `fully_idle: bool`, `tool_use_id: str`, `tool_error: str`, `raw: dict[str, Any]`.
  - `HookVerdict`: `hook_id: str`, `action: Action` (`allow | deny | ask | continue`), `mode: Mode` (`enforce | observe`), `reason: str`, `context: str`, `updated_input: dict[str, Any] | None`, `telemetry: list[dict[str, Any]]`, `log_lines: list[str]`, `metadata: dict[str, Any]` (optional adapter hints such as `claude_style: "permission_decision"`).
  - Merge semantics: `deny` beats `ask` beats `continue` beats `allow`; observe-mode violations downgrade `deny` -> `allow` while preserving `context`, `telemetry`, and `log_lines` (`~/.aitools/logs/<hook-id>.log`).
- **`HAK-3` — Capability-based matching & harness-parameterized guidance**:
  Hooks declare abstract `capabilities` (e.g., `["shell"]`, `["file_read", "file_search"]`, `["file_write"]`, `["subagent"]`) instead of hardcoding `Bash` or `Read|Grep`. Each adapter maps capabilities to native matchers at registration time AND supplies `adapter.tool_display_name(capability)` so blocking messages name `run_command` / `read_file` on Antigravity, `Shell` / `Read` on Cursor, and `Bash` / `Read` on Claude Code.
- **`HAK-4` — Honest degradation for missing events and context channels**:
  - **Missing `PreToolUse` context injection** (Antigravity, Cursor Agents Window): `runtime.py` writes observe-mode `context` records into `<session_dir>/.pending-context.jsonl` (or `<artifactDirectoryPath>/scratch/.pending-context.jsonl` on Antigravity if outside a git repo). On Antigravity, the next `PreInvocation` drains and deletes the queue, emitting `injectSteps: [{"systemMessage": {"systemMessage": "..."}}]`; on Cursor Agents Window, `postToolUse` drains it into `additional_context`.
  - **Missing `SessionEnd`** (Antigravity, Cursor Cloud Agents): full transcript archive and scratch harvest run on `SessionStart` catch-up (`session_catchup` + multi-harness archivers in `ait-harvest.py`) and on-demand `aitools harvest`; Antigravity `Stop` (`fully_idle: true`) runs an idempotent lightweight `harness-db.py` checkpoint without git network I/O.
  - **`PreInvocation` firing cadence on Antigravity**: `PreInvocation` fires before *every* model call (`invocationNum`: `0, 1, 2, ...`). Turn-level notices gate on `event.invocation_num == 0`; pending-context drains only when `.pending-context.jsonl` is non-empty.
- **`HAK-5` — Cursor / Grok Build double-execution self-deduplication (`ait_hooks/dedup.py`)**:
  Because Cursor Agents Window and Grok TUI both load `~/.claude/settings.json` by default, `dispatch.py --harness claude-code` checks at entry whether `CURSOR_VERSION` / `CURSOR_PROJECT_DIR` or `GROK_HOOK_EVENT` is present in the environment AND `~/.aitools/hooks/.deployed-harnesses.json` lists `cursor` / `grok-tui` as natively registered. If both hold, the Claude-registered copy exits `0` silently (`{}`), letting the native Cursor/Grok registration execute once without forcing users to disable third-party Claude imports globally.
- **`HAK-6` — Safe-by-Default installed-code-only execution (P-82, closes `#196`)**:
  `runtime.resolve_installed_bin(name)` resolves helpers (`ait-harvest.py`, `harness-db.py`) **exclusively** from `~/.aitools/bin/` (overridable only in unit tests via an explicit test-only env var `AITOOLS_TEST_BIN_DIR` gated off in production or via `HOME` isolation in `hook-test-lib.sh`). Hooks **never** resolve or execute `$PROJECT_ROOT/scripts/*`. Move `scripts/ait-harvest.py` into `deploy-harness`'s `~/.aitools/bin/` list alongside `harness-db.py`, `read-session.py`, and `read-session-full.py`.
- **`HAK-7` — Session-ID-first scratch and telemetry resolution**:
  `runtime.resolve_session_dir(event)` resolves `<git-root>/.scratch/session-<safe_session_id>` from `event.session_id` first, then legacy `<git-root>/.scratch/session-<id[:10]>`, and only falls back to `.scratch/.current-session` when `event.session_id` is empty — eliminating cross-harness `.current-session` clobbering.
- **`HAK-8` — Manifest v2 schema (`shared/hooks/hooks-manifest.json`)**:
  Single source of truth (`schemaVersion: "2.0"`) declaring:
  - `harnesses`: metadata per harness (`tier`, `configPath` posix/windows, `detectPath`, `timeoutUnit`, `supportsSessionEnd`).
  - `capabilities`: mapping from canonical capability -> per-harness native matcher regex.
  - `hooks[]`: each entry declares `id`, `module` (or `runner: "subprocess"` + `script` during strangler-fig migration), `event`, `group`, `capabilities`, `harnesses`, `mode` (per-harness `"observe"` | `"enforce"` map enforcing `hook-rollout.md`), `timeout_sec`, `fail_mode` (`"open"` | `"closed"`), and optional `config` (e.g., `blocked_types` for `blocked_subagent_guard`).
  - `retired[]`: authoritative list of retired legacy hook filenames (replacing hardcoded `STALE_HOOKS` arrays in `setup-user-hooks.*`).
- **`HAK-9` — Two-stage deployment, centralized `aitools-lib` wrappers, fail-fast MDM ordering & elimination of `build-deploy.sh` duplication** *(ratified via `Q-HAK-2` and `Q-HAK-4`, 2026-12-10)*:
  1. `scripts/deploy-harness.sh/.ps1` switches `hooks` from `flat` to `tree` (from `shared/hooks/` only, matching rules & skills 2026-11-06 decision), writes `~/.aitools/hooks/.aitools-hooks-manifest` with retirement tracking, adds `.aitools-hooks-manifest` to the preserved-scan ignore regex, and adds `ait-harvest.py` + `register-hooks.py` to `~/.aitools/bin/`.
  2. `scripts/register-hooks.py` (one Python implementation for macOS, Linux, and Windows, deployed to `~/.aitools/bin/register-hooks.py`) reads `~/.aitools/hooks/hooks-manifest.json`, performs backup-before-write + read-then-merge + post-write validation on every enabled harness's native config file, migrates legacy `~/.claude/hooks/` (backing up and removing only retired/migrated harness files while preserving user-created hooks, P-76/P-77), writes `~/.aitools/hooks/.deployed-harnesses.json`, and returns structured outcomes.
  3. **Unified `scripts/setup-user-hooks.sh/.ps1` (`Q-HAK-2`)**: Remains the single multi-harness hook registration entry point (supporting optional `--harness <id>` filtering), refactored cleanly onto `aitools-lib.sh/.ps1` (and shared `*lib*` files where appropriate) so core `.sh`/`.ps1` behavior, logging (`log`, `log_ok`, `write_warn`, `write_action`, `write_error`), interactive menus (`read_menu_choice` / `Read-MenuChoice`), and end-of-run summarization (`write_summary` / `Write-Summary`) stay centralized, consistent, and compliant across both platforms. Resolves the platform Python binary (`python3` on POSIX; real `python.exe` skipping WindowsApps stub on Windows), invokes `~/.aitools/bin/register-hooks.py`, and keeps reverse discovery for user-created `~/.claude/hooks/*.sh`.
  4. **Deterministic ordering — fail on missing `~/.aitools/hooks/` (`Q-HAK-4`)**: Deployment order (dev, package, and MDM alike) MUST be deterministic (`deploy-harness` always runs before `setup-user-hooks`). If `~/.aitools/hooks/` or `~/.aitools/hooks/hooks-manifest.json` is absent when `setup-user-hooks.sh/.ps1` runs, it MUST record `write_error` / `Write-AitError` (`"deploy-harness must run before setup-user-hooks"`) and **exit `1`** — never silently warn or fall back to an incomplete state.
  5. `scripts/build-deploy.sh` Sections 15–16 heredoc embedding is **deleted**: `deploy/setup-user-hooks.sh/.ps1` becomes a pure extract (matching `setup-user-claude.*` and `setup-user-cursor.*`), eliminating the last duplicated setup script in `aitools` and keeping it far under Intune's 200 KB `.ps1` ceiling.
- **`HAK-10` — Disposition of all 19 hooks + 2 helpers**:
  - **Migrated as universal/adaptable Python modules (14 modules replacing 16 hooks + 2 helpers)**:
    - `standing_order_guard.py` (replaces `standing-order-guard.sh`; fixes raw `$INPUT` bug `:205-208`; adds explicit mode keys for all 13 checks)
    - `glossary_skill_guard.py` (replaces `glossary-skill-guard.sh`; removes unguarded `perl` call)
    - `sh_file_fixup.py` (replaces `sh-file-fixup.sh`; pure-Python CRLF strip + chmod + `git update-index`, zero Perl/cygpath dependency)
    - `dashboard_serve.py` (replaces `dashboard-serve.sh`; uses `event.cwd` + installed `aitools` CLI)
    - `session_start_init.py` (consolidates `scratch-init.sh` + `harness-db-sessionstart.sh` to eliminate duplicate `harness-db.py` init/start, adds `#195` `session_source == "compact"` post-compaction prompt slot)
    - `session_catchup.py`, `session_archive.py`, `harvest_session.py` (replace the 3 bash shims; call `~/.aitools/bin/ait-harvest.py` ONLY, closing `#196`)
    - `harness_db_sessionend.py` (replaces `harness-db-sessionend.sh`; passes `--project-dir` to `harness-db.py`, fixing O7; adds lightweight Antigravity `Stop` checkpoint)
    - `delegation_duty_guard.py` + `lib/delegation_scorer.py` (replaces `delegation-duty-guard.sh`; works across Claude `Agent|Task`, Antigravity `invoke_subagent`, Cursor `Task`, Codex `spawn_agent`)
    - `blocked_subagent_guard.py` (merges `block-claude-code-guide.sh` + `block-explore-agent.sh` into one manifest-configured hook scoped to `claude-code`, preserving exact deny reasons and `events.jsonl` `src` values)
    - `command_channel_stop.py` (replaces `command-channel-stop.sh`; returns `HookVerdict(action="continue")`)
    - `intelligence_stop.py` + `lib/transcript_parsers.py` (replaces `intelligence-stop.sh` + `intelligence-stop.py`; adds pluggable Claude/Antigravity transcript tail parsers)
    - `tool_ops_session_audit.py` (replaces `tool-ops-session-audit.sh`; reads deployed `~/.aitools/registries/` via tool-ops schema, logs to `~/.aitools/logs/tool-ops-audit.jsonl`, parameterized by `event.harness`)
  - **Kept via strangler-fig `runner: "subprocess"` initially (1 hook)**:
    - `legacy/workflow-delegation-guard.sh` (Claude Code JS `Workflow` lexer — 772 lines, 496-line test suite, 10 fixtures; scoped to `claude-code` only; future Antigravity Python `run_workflow` AST scorer deferred until live canary confirms `PreToolUse(run_workflow)` fires).
  - **Retired via `.aitools-hooks-manifest` (2 stubs, ratified `Q-HAK-1`)**:
    - `failure-mode-identity-stop.sh`, `failure-mode-verify-stop.sh` (both 5-line no-op `exit 0` stubs — commander approved retirement on 2026-12-10).
- **`HAK-11` — Harness tiering & observe-then-enforce rollout (`hook-rollout.md`)**:
  - Tier 1 (`claude-code`, `antigravity`, `cursor`) deployed by default when detected (`claude-code` always; `antigravity` when `~/.gemini/` exists; `cursor` when `~/.cursor/` exists, plus explicit `--harnesses` override).
  - Tier 2 (`grok-tui`, `codex`, `gemini-cli`) fully unit-tested in `ait_hooks/adapters/` and deployable opt-in via `--harnesses` or `profile.json` once verified (noting Codex CLI's mandatory `/hooks` trust step emitted as an `ACTION` row).
  - Every `PreToolUse` check stays at its current mode on `claude-code` (`standing-order-guard`: `enforce`, `delegation-duty-guard`: `observe`) and starts at `"observe"` on every newly onboarded harness (`antigravity`, `cursor`, Tier 2) for 1+ week of log review before graduation.
- **`HAK-12` — CI, OS-guard, and compliance hardening (Wave 0 prerequisite)**:
  - Remove the 2 tracked `.bak.*` files in `shared/hooks/`.
  - Add `**` glob support in `tests/os-guards/classify-guards.pl` (`shared/hooks/**/*.sh` in `.claude/rules/cross-platform.md`).
  - Fix all 7 flat-glob / syntax-check gaps (`check-pre-commit.*` Step 17 + `.ps1` parity, `check-post-push.*` Steps 6/14/17b + `.ps1` parity, `check-script-compliance.sh` Step 7, `check-path-refs.py` recursive `.sh`/`.py`, Windows CI recursive `bash -n`, all-3-OS recursive `py_compile` over `scripts/` and `shared/hooks/`).
  - Upgrade `scripts/check-hook-parity.py` to validate manifest v2 schema, verify every `module`/`script` resolves to a tracked file, verify `register-hooks.py` is manifest-driven with zero hardcoded hook IDs, and verify `build-deploy.sh` contains zero literal hook filenames.

---

## 5. Closed Commander Decisions (`Q-HAK-1`..`Q-HAK-4`)

All four design RFIs were closed by the commander on `2026-12-10T22:33:29Z`:

| ID | Topic | Decision (2026-12-10, commander) | Binding Implementation Requirement |
|---|---|---|---|
| **`Q-HAK-1`** | No-op Stop stubs (`failure-mode-identity-stop.sh`, `failure-mode-verify-stop.sh`) | **Retire** both stubs | Remove both scripts via `.aitools-hooks-manifest` retirement and `hooks-manifest.json` `retired[]` (Task 12 & Task 16). |
| **`Q-HAK-2`** | Multi-harness hook registration script ownership | **Unified** `setup-user-hooks.*` + `scripts/register-hooks.py` — *"unified. use best-practices and refactor if needed. use aitools-lib and other \*lib\* files where appropriate to keep central .sh/.ps1 core logic/behaviour/logging/summarization consistent and compliant"* | Keep `setup-user-hooks.sh/.ps1` as the single multi-harness entry point (with `--harness` flag), refactored around `aitools-lib.sh/.ps1` and shared `*lib*` helpers for uniform logging, menus, error tracking, and end-of-run summaries; delegate cross-platform JSON/manifest registration to `scripts/register-hooks.py` (Tasks 12–13). |
| **`Q-HAK-3`** | Cursor Agents Window deployment mode | **Native** `~/.cursor/hooks.json` + `dedup.py` self-deduplication | Deploy native Cursor Agents Window config (`adapters/cursor.py`) and enforce `dedup.py` self-deduplication when Cursor also loads `~/.claude/settings.json` (Tasks 4, 7, 12, 14). |
| **`Q-HAK-4`** | Out-of-order MDM execution when `~/.aitools/hooks/` is missing | **FAIL (exit `1`), NOT warn** — *"why would MDM runs be out of order? their order should be deterministic, and we should fail if it is not."* | Deterministic run order is required across dev, package, and MDM (`deploy-harness` before `setup-user-hooks`). If `~/.aitools/hooks/` or `hooks-manifest.json` is absent, `setup-user-hooks.*` calls `write_error` / `Write-AitError`, touches no config files, and exits `1` (Task 13). |

---

## 6. Coordination With Parallel Open PRs (Session `baf2`)

Two parallel Grok Build PRs from session `baf2` are currently open against `nobul-tech/aitools` `main` and touch hooks and tool-ops docs:

1. **PR #205 (`feature/baf2-6-grok-hooks`)**: Adds two new hooks (`shared/hooks/compaction-handoff.sh`, `shared/hooks/subagent-skills-list.sh`) and updates existing hooks, `shared/hooks/hooks-manifest.json`, and hook tests.
   - **Binding rule**: Wave 0+ implementation branches MUST rebase onto `origin/main` **after** PR #205 merges, and Wave 2 MUST incorporate both `compaction-handoff.sh` (alongside `#195` compaction handling in Task 9) and `subagent-skills-list.sh` (into `PreToolUse(subagent)` in Task 11) into the migration inventory and parity test suite before retiring legacy `.sh` hooks.
2. **PR #210 (`docs/baf2-8-grok-build-docs`)**: Replaces `reference/tool-ops-cursor.md` with `reference/tool-ops-grok-build.md`.
   - **Binding rule**: After PR #210 merges, Task 14 and Task 16 update `reference/tool-ops-grok-build.md` (and cite `/tool-ops` skill) instead of `reference/tool-ops-cursor.md`.

---

## 7. Known Unknowns & Empirical Canary Plan

The following behaviors could not be empirically executed during this design mission and are explicitly marked `unknown` until Task 14 (Wave 4 empirical canaries) settles each one and records the result in the per-tool ops references (`/tool-ops` skill):

1. **Antigravity global `~/.gemini/config/hooks.json` live loading**: Confirmed in live `antigravity.google/docs/hooks.md`, untested on this workstation. Canary: register a harmless `SessionStart` / `PreToolUse(run_command)` probe in `~/.gemini/config/hooks.json` and confirm invocation.
2. **Antigravity `invoke_subagent` stdin `toolCall.args` shape**: Live `hooks.md` documents `{Subagents: [{Prompt, Role, TypeName, Workspace?}]}`, whereas live Antigravity 2.0 tool declarations expose flat `{TypeName, Role, Prompt, Model?, Workspace?}`. Canary: capture real `PreToolUse(invoke_subagent)` stdin payload; support both shapes defensively in `adapters/antigravity.py`.
3. **Antigravity `PostToolUse` `overwriteResult` support**: Local `agy-customizations/docs/hooks.md` documents `overwriteResult`, while live `antigravity.google/docs/hooks.md` documents `{}` only. Adapter emits `{}` by default until canary verifies whether `overwriteResult` is accepted or rejected by strict protojson.
4. **Antigravity `run_workflow` and `swarm` hook firing**: Absent from `antigravity.google/docs/hooks.md` "Supported tools". Canary: verify whether `PreToolUse` fires before `run_workflow`; gate any Python AST workflow-delegation hook on that result.
5. **Cursor / Grok Build live deduplication canary**: Verify `CURSOR_VERSION` / `GROK_HOOK_EVENT` env var presence when Cursor Agents Window or Grok TUI executes a `~/.claude/settings.json` hook alongside `~/.cursor/hooks.json`.
6. **Grok TUI native tool names & Codex CLI default Windows shell**: Undocumented on official pages read 2026-12-10; settle before promoting Tier 2 adapters out of opt-in.
