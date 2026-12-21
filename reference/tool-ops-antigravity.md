# Antigravity Operations

**Intent**: **Purpose**: Document verified operational knowledge for running the aitools harness in Antigravity — what the runtime loads, tool equivalents, delegation & subagent behavior, transcript reading, scratch handling, hook contracts, commit attribution, known gaps. **Scope**: Antigravity operational behavior, verification evidence, quick tool mapping, bootstrap plugin deployment, hooks contract alignment, Claude Code-to-Antigravity mappings only. NOT install or upgrade methods (`/tool-registry` skill). NOT per-tool governance modes or structured metadata (`/tool-ops` skill). NOT behavioral directives (rules, skills, `shared/antigravity/rules/aitools-bootstrap.md`). NOT the delegation practice itself (`/delegate` skill and `shared/rules/delegation.md`). NOT harness-agnostic hook engine internals (`plans/harness-agnostic-hooks/design.md`). **Audience**: Agents running in Antigravity across any repo; delegating agents writing Antigravity prompts & briefs; maintainers updating harness docs or adapters.

v1.5 (2026-12-20, session `98a2aa76`): records three Antigravity environment facts moved out of `/delegate` `references/antigravity.md`: shared `chrome-devtools-mcp` `pageId` on every call, `invoke_subagent` always-async wakeup via `send_message`, and `browser` subagent sandbox paths (`browser_sandbox/uploads`, `browser_sandbox/references`).
v1.4 (2026-12-20, session `61f1435a`): rewrites instruction-voice sentences as operational facts; removes file-load directives; records this file as a reference; restores Bootstrap Plugin Deployment mechanics, scratch facts, known gaps, and the hook-dispatch smoke probe that the uncommitted working copy had dropped.
v1.3 (2026-12-13, session `f026`, probes `f026-1-depth-probe` & `f026-2-workflow-probe`): verifies `invoke_subagent` (`TypeName: "self"`) recursion through depth 10 on macOS (safety cap; >10 untested); verifies `run_workflow` from level-1 `self` subagent; documents `agent(type_name="self")` 22-tool main-agent set (`+ finish`; can call `invoke_subagent` & `run_workflow`); records `call_tool` `NameError` when undeclared; verifies `research` `<user_rules>` inheritance & 9-tool set (`search_web` + `run_command` present).
v1.2 (2026-12-11, mission `9e9b-3-toolops-agy`): promotes Bootstrap Plugin Deployment (`shared/antigravity/`, `scripts/setup-user-antigravity.sh/.ps1`) & Python 3.10+ stdlib hook engine (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/antigravity.py`, `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json` v2.0) planned -> shipped (Wave 2 Task 8 & Wave 3 Task 12, PRs `#225`–`#227`); removes all 4 stale planned-path suppression comments & all legacy bash hook references; updates hook verification examples to `shared/hooks/dispatch.py`; records Task 14 live real-`HOME` Antigravity (and Cursor) canaries remain pending commander execution.
v1.1 (2026-12-11, mission `1d6c-22-w1-1-tool-ops`): adds top-of-file Quick Tool Mapping w/ actual-tool-list safeguard; zero-`<skills>`-pollution note in 7/9 global rule auto-load matrix; Bootstrap Plugin Deployment (`1d6c-11`, RFI `1d6c-9`); `1d6c-10` hooks contract alignment (`dispatch.py` engine, `PreInvocation` `.pending-context.jsonl` queue, `SessionStart:catchup` + `Stop:checkpoint`, 4 Wave 4 canary unknowns, Windows `# UNVERIFIED` paths).
v1.0 (2026-12-10). Verified on macOS (`Darwin arm64`, Antigravity 2.0, session `83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c`, sid4 `1d6c`, probes `1d6c-1-probe-subagent` & `1d6c-11-bootstrap-probe`). Windows & Linux Antigravity behavior: untested.

**Status key:** **T** — Tested empirically (session `1d6c`, 2026-12-10). **D** — Documented in Antigravity built-in `agy-customizations` skill (`SKILL.md`, `docs/rules.md`, `docs/skills.md`, `docs/hooks.md`). **U** — Untested / unknown.

## Shared Context

Repeated facts. Later sections cross-ref here.

- **Claude Code files**: Antigravity does **not** auto-load `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, `~/.claude/skills/*`.
- **`read_file` cap**: **800 lines or 46,080 bytes**/call. A truncated call returns `Partial read`. Continuation parameters are `ByteOffset`, and `StartLine`/`EndLine` past 800 lines. Large skills e.g. `shared/skills/delegate/SKILL.md` (>51 KB) return `Partial read`.
- **Rule caps**: per-file **24,000 bytes** (truncated on line boundaries after `@[label](path)` expansion); aggregate **20,000 tokens** (`defaultRulesBudget`) across always-on/global rules (over-budget rules demote to path pointers; builtin plugin rules exempt). Individual aitools rule files fit under 24,000-byte per-file cap (largest: `script-standards.md` at 19,009 bytes). Combined user & project `CLAUDE.md` & rule set (~194 KB) exceeds 20,000-token aggregate rules budget; a single combined file exceeds 24,000 bytes (D/T).
- **Windows / Linux**: Windows `%USERPROFILE%\.gemini\config` paths `# UNVERIFIED` until empirically tested on Windows. All empirical tests in this file ran on macOS (`Darwin arm64`); Antigravity paths, `run_command` shell behavior, & `hooks.json` (`cmd /c`) on Windows & Linux untested (U).
- **No `SessionEnd`**: Antigravity has no `SessionEnd` lifecycle event (D).
- **Task 14**: live real-`HOME` Antigravity (and Cursor) hook canaries remain pending commander execution (U). Until live global `hooks.json` loading is verified & guards graduate past `"observe"` mode, Antigravity `PreToolUse` hooks do not block. Self-enforcement duty: `shared/rules/delegation.md`.
- **Web docs**: preferred path is `call_mcp_tool` on `chrome-devtools-mcp`, or the `browser` subagent; `search_web` is the fallback. Recording of `search_web` output/summaries is governed by user rule `web-sources.md`.
- **Shared chrome-devtools browser**: parallel delegates and sessions can share one `chrome-devtools-mcp` browser, and the selected page can switch between calls. Page-scoped tools take `pageId` (required in the local MCP schemas under `~/.gemini/antigravity/mcp/chrome-devtools-mcp/`). Parallel `call_mcp_tool` users pass that `pageId` so a call stays on the intended page.

## Quick Tool Mapping

> **Safeguard:** *When this table and the session's actual tool list disagree, the actual tool list is authoritative.*

Fast lookup for Antigravity 2.0 tools. Detail & missing tools: [Tool Equivalents](#tool-equivalents).

| Action | Antigravity 2.0 tool | Claude Code equivalent | Status |
| --- | --- | --- | --- |
| Read file (800 lines / 46,080 B cap) | `read_file` | `Read` | T |
| Write / create file | `write_file` | `Write` | T |
| Edit file (target/replacement) | `edit_file` | `Edit` | T |
| Run shell command (`zsh` on macOS) | `run_command` | `Bash` | T |
| Track checklist / live status | `update_steps` / `update_focus` | Todo / status UI | T |
| Ask user multiple-choice question | `ask_question` | `AskUserQuestion` | D |
| Launch subagent | `invoke_subagent` | `Agent` | T |
| Run Python multi-agent workflow | `run_workflow` | `Workflow` | T (`f026-2`) |
| Message / hand back to agent | `send_message` | `SendMessage` | T |
| List or kill subagents / tasks | `manage_subagents` / `manage_task` | `ListAgents` / `TaskStop` | D |
| Call MCP tool (e.g. `chrome-devtools-mcp`) | `call_mcp_tool` | MCP tool call | T |
| Web search (fallback only) | `search_web` | `WebSearch` / `WebFetch` | D |

## Loading the Harness

Claude Code files & the `read_file` cap: [Shared Context](#shared-context).

| Claude Code | Antigravity equivalent | Status |
| --- | --- | --- |
| `CLAUDE.md` & rules auto-loaded | Not auto-loaded. Native Antigravity global & plugin rules in `<user_rules>` (builtin plugins, local plugins under `~/.gemini/config/plugins/`, global rules under `~/.gemini/` & `~/.gemini/config/`) load automatically. Session-start file lists live in the bootstrap rule `shared/antigravity/rules/aitools-bootstrap.md` & in `shared/rules/delegation.md`. | T (probes `1d6c-1` items c-d, `1d6c-11`) |
| Rules w/ `paths:` frontmatter (lazy load) | No lazy trigger for Claude Code `paths:` rules. | T |
| Native Antigravity rules (`GEMINI.md`, `AGENTS.md`, `.agents/rules/*.md`, `~/.gemini/`, `~/.gemini/config/`) | Workspace ancestor walk plus live global auto-load across 7 of 9 candidate paths (zero app restart, inherited by `self` subagents; see [Global Rule Auto-Load](#global-rule-auto-load-verified)). Caps: [Shared Context](#shared-context). | T (global rules: probe `1d6c-11`), D (`agy-customizations/docs/rules.md`) |
| `Skill` tool (`/x`) | No `Skill` tool for `~/.claude/skills/`. Skill bodies are files at `~/.claude/skills/<name>/SKILL.md` (or `<aitools>/shared/skills/<name>/SKILL.md`). | T (probe `1d6c-1` item e) |
| Full file reads | `read_file` cap: [Shared Context](#shared-context). | T (probe `1d6c-1`) |
| Session / agent id | `Conversation ID` line in `<user_information>`. `sid4` = last 4 hex digits. | T (probe `1d6c-1` item a) |
| Session transcript | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (compact) & `transcript_full.jsonl` (full; `truncated_fields` marks lines whose bodies were cut). | T (probe `1d6c-1` item b) |
| `scripts/read-session.py` / `scripts/read-session-full.py` | Does **not** parse Antigravity JSONL (prints `"No conversation exchanges found"`). `jq` `select(.type=="USER_INPUT")` extracts main-session commander prompts; `select(.type=="SYSTEM_MESSAGE")` extracts a subagent's delegation prompt (step 0). Example queries: [Transcript query check](#transcript-query-check). Whole-transcript loading practice: `/delegate` skill. | T (session `1d6c` `probe-hooks.sh`, probe `1d6c-1` item b) |

### Global Rule Auto-Load (Verified)

Empirically verified on macOS by probe `1d6c-11-bootstrap-probe` (`66bca5ca`, canary `self` subagent `e7b9-1-canary-probe`, 2026-12-10). **7 of 9** candidate global paths auto-load dynamically into `<user_rules>` w/ **zero app restart** on every turn in an already-running session AND inherit automatically into fresh `self` subagents at launch:

| Candidate path | Frontmatter | Auto-loads? | `<RULE[...]>` tag |
| --- | --- | --- | --- |
| `~/.gemini/GEMINI.md` | none | **Yes** | `<RULE[user_global]>` |
| `~/.gemini/config/AGENTS.md` | none | **Yes** | `<RULE[user_global]>` |
| `~/.gemini/config/GEMINI.md` | none | **Yes** | `<RULE[user_global]>` |
| `~/.gemini/config/plugins/<name>/rules/AGENTS.md` | none | **Yes** | `<RULE[<abs-path>]>` |
| `~/.gemini/config/plugins/<name>/rules/<name>.md` | `trigger: always_on` | **Yes** | `<RULE[<abs-path>]>` |
| `~/.gemini/config/plugins/<name>/rules/<name>.md` | none | **No (silently ignored)** | — |
| `~/.gemini/config/rules/AGENTS.md` | none | **Yes** | `<RULE[<abs-path>]>` |
| `~/.gemini/config/rules/<name>.md` | `trigger: always_on` | **Yes** | `<RULE[<abs-path>]>` |
| `~/.gemini/config/rules/<name>.md` | none | **No (silently ignored)** | — |

Observed mechanics (T, probe `1d6c-11`):

- **Frontmatter requirement**: `GEMINI.md` & `AGENTS.md` auto-load w/o frontmatter. Plain named `*.md` files inside `rules/` (global or plugin) **without** YAML frontmatter `trigger: always_on` are **silently ignored**. Antigravity strips YAML frontmatter before injecting `<RULE[...]>`.
- **Local plugin auto-enable**: local plugins under `~/.gemini/config/plugins/<name>/` w/ `plugin.json` auto-enable w/o editing `~/.gemini/config/config.json`.
- **Injection order**: `user_global` (`~/.gemini/GEMINI.md`, `~/.gemini/config/AGENTS.md`, `~/.gemini/config/GEMINI.md`) -> plugin `rules/` (sorted by plugin dir then filename) -> `~/.gemini/config/rules/`.
- **Zero `<skills>` pollution**: none of 9 rule canaries appeared in `<skills>` (58 skills in session remained unchanged).
- **Untested (`U`)**: `<user_rules>` inheritance in `browser` subagents (`research` `<user_rules>` inheritance verified `T` by probe `f026-2`); Windows paths & global `hooks.json` & `skills/` auto-load under `~/.gemini/config/`: [Shared Context](#shared-context) & [Known Gaps](#known-gaps-and-untested-areas).

### Bootstrap Plugin Deployment

Shipped deployment architecture for delivering the aitools bootstrap rule in Antigravity (commander decision RFI `1d6c-9`, based on probe `1d6c-11`; shipped in Wave 2 Task 8):

- **Source -> staging -> target**: `shared/antigravity/` (`plugin.json` + `rules/aitools-bootstrap.md` with `trigger: always_on`) -> `deploy-harness` stages to `~/.aitools/antigravity/` -> `scripts/setup-user-antigravity.sh/.ps1` deploys to `~/.gemini/config/plugins/aitools/`.
- **Presence-guarded & `config.json`-safe**: if `~/.gemini/config` (macOS/Linux; Windows: [Shared Context](#shared-context)) does not exist, the setup script reports `OK antigravity n/a (not installed)` and does **not** create `~/.gemini/config/`. The deployer never edits `~/.gemini/config/config.json`: local plugins under `~/.gemini/config/plugins/` auto-enable on discovery.
- **`<2 KB` pointer rationale**: Antigravity caps each rule file at **24,000 bytes** (truncated on line boundaries) and enforces a **20,000-token aggregate `defaultRulesBudget`** across always-on/global rules (over-budget rules demote to path pointers). Mirroring the full ~194 KB `~/.claude/` + `<repo>/.claude/` rule tree directly would exceed the budget; a `<2 KB` pointer rule stays safely under budget. The Option (b) file list lives in that bootstrap rule and in `shared/rules/delegation.md`.
- **Single target & collision avoidance**: the deployed target is the plugin path only. A second copy at `~/.gemini/config/rules/aitools-bootstrap.md` would double-inject, because Antigravity deduplicates by resolved file path. The bootstrap plugin omits `skills`, `mcpServers`, and plugin-level `hooks.json`, so it does not collide with Antigravity's built-in `chrome-devtools-plugin` / `a11y-debugging` skills or double-fire hooks registered in `~/.gemini/config/hooks.json`.

### Delegate Read Depth (Option b)

Commander decision (2026-12-10, RFI `1d6c-6`): routine delegates in Antigravity use **Option (b) read depth**. The decision record, the file list, and recursive pass-down live in `shared/rules/delegation.md` and the `/delegate` skill.

### Superpowers Skills Precedence

Commander decision (2026-12-10, RFI `1d6c-5`): Superpowers skills are available when installed (`writing-skills` & `writing-plans` used extensively on skills, rules, briefs, plans). On any conflict between Superpowers & aitools rules, skills, or `CLAUDE.md` files, **aitools wins** (especially delegation rules & prompt-turn checklist). Decision record: `shared/rules/delegation.md`.

## Tool Equivalents

| Claude Code | Antigravity | Status | Operational notes |
| --- | --- | --- | --- |
| `Read` / `Edit` / `Write` | `read_file` / `edit_file` / `write_file` | T | `read_file` cap: [Shared Context](#shared-context). |
| `Grep` / `Glob` | None | T (probe `1d6c-1` item f) | Content & file search go through `grep` / `find` on `run_command` (simple commands, pipelines, or scratch scripts). USO "Dedicated tools for file ops" treats that as a harness-forced deviation. |
| `Bash` | `run_command` | T | macOS runs `zsh`, fresh session per call (CWD & env do not persist). USO "Simple Bash commands only" still evaluates `run_command` payloads: no `&&`, `\|\|`, `;`, `$(...)`, backticks, 4+ line commands, or globs in `rm`. Scratch scripts & `git -C` are the standing-order forms. |
| `Skill` (`/x`) | `read_file` on `SKILL.md` | T | No `Skill` tool for `~/.claude/skills/`. |
| `chrome-devtools` / `WebFetch` | `call_mcp_tool` on `chrome-devtools-mcp` (preferred) or `browser` subagent; `search_web` fallback only | T (`list_pages` works) | Web docs and shared-browser `pageId`: [Shared Context](#shared-context). |
| `AskUserQuestion` | `ask_question` | D | Multiple-choice questions to user. |
| `Monitor` / wait | Background command notifications (`NotificationTimeoutSeconds`) or `schedule` | D | Shell `sleep` is not a wait timer in this harness. |
| `Agent` | `invoke_subagent` (`self`, `research`, `browser`, `image-generator`, `firestore-rules-author`; `define_subagent` for custom types) | T | `Role` carries the mission name. `invoke_subagent` returns `conversationId` & `logAbsoluteUri` and runs asynchronously. Detail: [Delegation and Subagent Behavior](#delegation-and-subagent-behavior). |
| `Workflow` | `run_workflow` | T (`f026-2`) | Python workflow script orchestrating `agent()` / `parallel()` / `pipeline()`. Full `agent(type_name="self")` facts: [Delegation and Subagent Behavior](#delegation-and-subagent-behavior). |
| `SendMessage` | `send_message` | T | `Recipient` = target agent's `conversationId`. Hand-back: [Delegation and Subagent Behavior](#delegation-and-subagent-behavior). |
| `TaskStop` | `manage_subagents` (`kill` / `kill_all`) & `manage_task` (`kill`) | D | Killing a subagent deletes its `share`/`branch` workspace. |
| Plan mode | `/plan` | D | User-only slash command. |

## Delegation and Subagent Behavior

Verified by probe `1d6c-1-probe-subagent` (`6f989f96-6a9f-45dd-b9df-f15dbf6ab69c`, 2026-12-10, macOS):

| Topic | Verified Antigravity behavior | Status |
| --- | --- | --- |
| Own agent id | Handed directly in `<user_information>` as `Conversation ID: <uuid>`. No `TaskStop` error trick or `meta.json` grep needed. Parent receives `conversationId` & `logAbsoluteUri` from `invoke_subagent`. | T (probe `1d6c-1` item a) |
| Delegate transcript | `~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl` (+ `transcript_full.jsonl`). Each subagent has its own `brain/<id>/` directory rather than nesting under parent. Step 0 is `SYSTEM_MESSAGE` containing delegation prompt; system prompt is not written to transcript. | T (probe `1d6c-1` item b) |
| Parent transcript | Readable from disk by absolute path (`brain/<parentId>/.system_generated/logs/transcript.jsonl`). Subagent receives none of parent's conversation history in context. | T (probe `1d6c-1` item h) |
| **Hand-back channel (CRITICAL)** | Final plain-text output is **NOT relayed** to caller. Hand-back for the AAR & for immediate blocker reports (D-DEL9) is `send_message` w/ `Recipient` set to parent's `Conversation ID`. The duty to state that channel in prompts & mission-brief `return` nodes lives in `shared/rules/delegation.md` & the `/delegate` skill. | T (probe `1d6c-1` ambiguity 1) |
| What a subagent receives at launch | Antigravity system prompt, `<user_rules>` (all auto-loaded global & plugin rules — verified for `self` subagents by probes `1d6c-11` & `f026-1`, for `research` subagents & `run_workflow` `agent(type_name="self")` by probe `f026-2`; `browser` inheritance untested), Antigravity built-in/plugin skills list (`74` on `self`, `61` on `research`). Receives **no** `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, or `~/.claude/skills/*`. Element 2 (explicit read list) & Option (b) read depth: `shared/rules/delegation.md`. | T (probes `1d6c-1`, `1d6c-11`, `f026-1`, `f026-2`), U (`browser`) |
| Subagent tools & nesting (`self`) | `self` subagents receive `invoke_subagent`, `define_subagent`, `run_workflow`, `swarm`, `send_message`, `ask_question`, file tools, `run_command`, MCP tools. Recursive `invoke_subagent` (`TypeName: "self"`) chains verified through **depth 10** on macOS (safety cap; `>10` untested) w/ all 10 probed tools & `<user_rules>` intact at every level (`0abef0ac` -> `c1470f04`). | T (probes `1d6c-1`, `f026-1`) |
| `research` subagent tools | `research` subagents inherit `<user_rules>` (`aitools-bootstrap.md`, `remote-env-auth.md`) & receive 9 declared tools (`read_file`, `search_web`, `run_command`, `send_message`, `schedule`, `call_mcp_tool`, `list_resources`, `read_resource`, `manage_task`); no `write_file`, `edit_file`, or delegation tools (`invoke_subagent`, `run_workflow`, `swarm`, `define_subagent`). | T (probe `f026-2`) |
| `browser` subagent tools | `browser` subagents operate the built-in webview browser. They have no shell. File access is sandboxed to `browser_sandbox/uploads` and `browser_sandbox/references`; host and workspace paths outside that sandbox are unavailable. | U (recorded in `/planning` and the prior `/delegate` Antigravity reference; not re-probed here) |
| Launch asynchrony | `invoke_subagent` launches asynchronously in the background. The launch call returns `conversationId` and `logAbsoluteUri`; the child's result arrives later through `send_message`. The parent can continue independent work or end the turn and wait for that notification. | U (recorded in `/planning` and the prior `/delegate` Antigravity reference; UI wait state is T in the Queue / Send now row) |
| Workflow-spawned agents (`run_workflow`) | Callable from main session & level-1 `self` subagents (`task-36`). `agent(type_name="self")` runs as full main agent w/ **22 declared tools** (21-tool main-agent set **plus `finish`**), inherits `<user_rules>` (`74` `<skills>`), **can** call both `invoke_subagent` & nested `run_workflow` (unlike Claude Code `Workflow` `agent()`). `run_workflow` `agent()` returns via `finish` (matching `schema`); `invoke_subagent` children return via `send_message`. `call_tool` inside workflow script raises `NameError: name 'call_tool' is not defined` when `run_workflow` tool declaration lists no `call_tool` tools. | T (probe `f026-2`) |
| Workspace isolation | `invoke_subagent` `Workspace` defaults to `inherit` (parent's workspace; CWD observed as `~/repos/aitools`). D-DEL4 shipping uses a git worktree off `origin/main` under `<repo>/.scratch/worktrees/<short-name>`. | T (probe `1d6c-1` item g) |
| UI "Queue" vs "Send now" while subagents run | While direct subagents run after parent ends its turn, parent remains in `waiting_for_dependents` state, so Antigravity Agents UI treats conversation as active & offers "Queue" on new user input. Selecting **"Send now"** safely wakes parent turn **without** killing or interrupting running subagents or their level-2 dependents (verified: `1d6c-9` received a level-2 reply 12 seconds after "Send now"). | T (session `1d6c`, 2026-12-10T19:51Z) |

## Scratch Files and Artifacts

- **Repo scratch directory**: `<repo-or-worktree>/.scratch/session-<id>/`, using the full `Conversation ID` or delegate mission name after `session-` (no 10-character cap). `session-start-init` creates it when SessionStart hooks are active; otherwise it is created with `mkdir -p`. A pre-2026-10-31 `session-<id[:10]>/` directory is a read-only harvest fallback only (`/scratch` skill; `reference/scratch-reference.md`).
- **`.scratch/.current-session`**: `session-start-init` writes this pointer for `claude-code` only. Antigravity never creates or overwrites it; the file is shared with live Claude Code sessions in the same checkout (T).
- **Harvesting**: `session_catchup.py` on `SessionStart` is expected to harvest unmarked `session-*` directories in the main repo root (U for Antigravity-created directories). Worktree `.scratch/` directories are not harvested and are deleted with the worktree.
- **Antigravity brain scratch** (`~/.gemini/antigravity/brain/<id>/scratch/`): harness scratch for files outside a repo or session-internal notes. Repo deliverables live in the repo scratch directory (`/scratch` skill; user rule `scratch.md`).

## Hooks Contract and Cross-Harness Hook Engine

- **Current state**: Claude Code hooks in `~/.claude/settings.json` do **not** execute in Antigravity (T). The cross-harness Python 3.10+ stdlib hook engine (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/antigravity.py`, `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json` v2.0) is on disk (Wave 3 Task 12) and targets `~/.gemini/config/hooks.json`, with Antigravity guards defaulting to `"observe"`. Task 14 live real-`HOME` canaries: [Shared Context](#shared-context).
- **Native `hooks.json` contract** (D: `agy-customizations/docs/hooks.md`, `antigravity.google/docs/hooks.md` read 2026-12-10; `plans/harness-agnostic-hooks/design.md` §2):
  - **Location**: `~/.gemini/config/hooks.json` (primary global target for aitools per RFI `1d6c-19`, not `antigravity-cli/settings.json`; Windows `%USERPROFILE%\.gemini\config\hooks.json` `# UNVERIFIED`; live auto-load unverified locally) or `.agents/hooks.json` (workspace).
  - **Events**: `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`. **No `SessionEnd` event.**
  - **Handlers**: `type: "command"` only (run synchronously via `sh -c` on Unix, `cmd /c` on Windows; default timeout 30 s; CWD is the directory containing `hooks.json`; the event payload carries stdin `cwd`). No HTTP or prompt hooks.
  - **Input schema**: camelCase protojson on stdin (`conversationId`, `workspacePaths`, `transcriptPath`, `artifactDirectoryPath`, `cwd`, `hookEventName`, `toolCall.id`, `toolCall.name`, `toolCall.args` — e.g. `toolCall.args.CommandLine` for `run_command`).
  - **Output & failure semantics**: strict protojson on stdout. A `PreToolUse` block is exit `0` plus stdout `{"decision":"deny","reason":"..."}` (`"allow"`, `"deny"`, `"ask"`, `"force_ask"`, optional shallow `overwrite`). Context injection (`injectSteps`) is supported on `SessionStart`, `PreInvocation`, `PostInvocation` **only** — not on `PreToolUse` or `PostToolUse`. User & workspace hooks **fail open** on non-zero exit, invalid JSON, timeout, or unrecognized `decision` (user/workspace `PreToolUse` still honors an explicit valid `decision` while ignoring unknown keys; `PreInvocation` & other events fail open on unknown top-level keys); organization-required & sandbox/MCP policy hooks remain fail-closed.
- **Historical hook-compatibility probe** (T: `probe-hooks.sh`, 2026-12-10, macOS):
  - Piping raw Antigravity `PreToolUse` JSON (`{"toolCall":{"name":"run_command","args":{"CommandLine":"git status && git log"}}}`) directly into retired Claude-only bash standing-order guard exited `0` (silently allowed b/c `tool_name` & `tool_input.command` were absent).
  - Piping same payload through a `jq` adapter (`{tool_name:"Bash",tool_input:{command:.toolCall.args.CommandLine}}`) exited `2` (violation detected).
  - That probe drove shift from legacy Claude-only bash hooks to shipped Python dispatcher (`shared/hooks/dispatch.py`) & `shared/hooks/ait_hooks/adapters/antigravity.py`, which natively translate camelCase `toolCall` payloads into `CanonicalEvent` & emit strict protojson w/ exit `0` (`{"decision":"deny","reason":"..."}` in `enforce` mode, or `{"decision":"allow"}` plus `.pending-context.jsonl` queueing in `observe` mode).

### Shipped Harness-Agnostic Hook Engine (`1d6c-10`)

Architecture ratified in `plans/harness-agnostic-hooks/design.md` v1.1 & shipped in Wave 3 Task 12 (`shared/hooks/hooks-manifest.json` v2.0; live real-`HOME` canary verification pending Task 14):

- **Canonical Python 3.10+ stdlib engine**: `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/` (incl. `shared/hooks/ait_hooks/adapters/antigravity.py` & hook evaluators under `shared/hooks/ait_hooks/hooks/`), `shared/hooks/hooks-manifest.json` (v2.0), deployed via `~/.aitools/hooks/` & registered in `~/.gemini/config/hooks.json` (named `aitools-*` groups; grouped tool events, flat lifecycle events) by `scripts/register-hooks.py` (invoked by unified `scripts/setup-user-hooks.sh/.ps1`).
- **Manifest v2.0 Antigravity hook set** (`shared/hooks/hooks-manifest.json`):
  - `SessionStart`: `session-start-init` (`shared/hooks/ait_hooks/hooks/session_start_init.py`), `session-catchup` (`shared/hooks/ait_hooks/hooks/session_catchup.py`), `dashboard-serve` (`shared/hooks/ait_hooks/hooks/dashboard_serve.py`).
  - `PreInvocation` (`pre_model`): `subagent-skills-list-antigravity` (`shared/hooks/ait_hooks/hooks/subagent_skills_list.py`), gated **off** by default via `config.antigravity_enabled: false` until Task 14 live canaries verify `PreInvocation` firing & subagent scoping; `AntigravityAdapter` also drains `.pending-context.jsonl` on `PreInvocation`.
  - `PreToolUse` (all defaulting to `"observe"` mode per `HAK-11`): `standing-order-guard` (`shared/hooks/ait_hooks/hooks/standing_order_guard.py`, capability `shell` -> `run_command`), `glossary-skill-guard` (`shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, capability `file_read` -> `read_file`), `delegation-duty-guard` (`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`, capability `subagent` -> `invoke_subagent`).
  - `PostToolUse`: `sh-file-fixup` (`shared/hooks/ait_hooks/hooks/sh_file_fixup.py`, capability `file_write` -> `write_file|edit_file`).
  - `Stop`: `harness-db-stop-checkpoint` (`shared/hooks/ait_hooks/hooks/harness_db_sessionend.py`, lightweight idempotent checkpoint on `fullyIdle: true`), `command-channel-stop` (`shared/hooks/ait_hooks/hooks/command_channel_stop.py`), `intelligence-stop` (`shared/hooks/ait_hooks/hooks/intelligence_stop.py`).
- **Observe-mode context queue (`HAK-4`)**: b/c Antigravity `PreToolUse` has no context-injection channel, observe-mode context records write to `<session_dir>/.pending-context.jsonl` (or `<artifactDirectoryPath>/scratch/.pending-context.jsonl` outside a git repo) & drain on next `PreInvocation` via `injectSteps: [{"systemMessage": {"systemMessage": "..."}}]` (turn-level notices gate on `invocationNum == 0`).
- **Missing `SessionEnd` fallback (`HAK-4`)**: transcript archiving & scratch harvesting run on `SessionStart:catchup` (plus manual `aitools harvest`); Antigravity `Stop` (`fullyIdle: true`) runs lightweight idempotent `harness-db-stop-checkpoint` hook (`Stop:checkpoint`) w/ no git network I/O.
- **Rollout mode (`HAK-11`)**: every Antigravity `PreToolUse` hook defaults to `"observe"` mode in `shared/hooks/hooks-manifest.json` v2.0 for 1+ week per `.claude/rules/hook-rollout.md`.
- **Task 14 live real-`HOME` canary status (PENDING — not yet executed)**: Isolated unit & adapter tests passed in CI; Task 14: [Shared Context](#shared-context). 4 empirical Antigravity canary unknowns from `plans/harness-agnostic-hooks/design.md` §7 remain **`U` (unverified)** until live Task 14 execution confirms them:
  1. Global `~/.gemini/config/hooks.json` live loading on macOS (documented in `antigravity.google/docs/hooks.md`, untested locally).
  2. `PreToolUse(invoke_subagent)` stdin `toolCall.args` shape (`{Subagents: [...]}` in live docs vs flat `{TypeName, Role, Prompt, ...}` in live Antigravity 2.0 tool declarations; `AntigravityAdapter` parses both defensively).
  3. `PostToolUse` `overwriteResult` acceptance under strict protojson (local `agy-customizations/docs/hooks.md` documents it; live `antigravity.google/docs/hooks.md` documents `{}` only; `AntigravityAdapter` emits `{}`).
  4. Whether `PreToolUse` fires before `run_workflow` & `swarm` (absent from live docs "Supported tools").
- **Windows platform paths (`# UNVERIFIED`)**: `%USERPROFILE%\.gemini\config` & `%USERPROFILE%\.gemini\config\hooks.json` (`cmd /c`): [Shared Context](#shared-context).

## Git Commits and Attribution

Commander decision (2026-12-10, RFI `1d6c-4`: `"4) leave off"`): commits made from Antigravity carry **no attribution line** (`Co-Authored-By:` omitted). Antigravity's own instructions define no attribution trailer. The commit-message file pattern (`<scratch>/commit-msg.txt` & `git commit -F`) lives in the `/scratch` skill.

## Doc Access

- **Antigravity built-in docs**: files at `~/.gemini/antigravity/builtin/skills/agy-customizations/SKILL.md` & its `docs/` files (`rules.md`, `skills.md`, `hooks.md`, `plugins.md`, `mcp_servers.md`, `json_configs.md`).
- **External web docs**: [Shared Context](#shared-context) web docs and shared-browser `pageId`.

## Known Gaps and Untested Areas

- **Subagent nesting depth (`>10`)**: `invoke_subagent` (`TypeName: "self"`) nesting verified through **depth 10** on macOS (safety cap in probe `f026-1`; depths `>10` remain untested (`U`)).
- **Global `~/.gemini/config/` skills, `hooks.json`, & `browser` subagent inheritance**: global rule auto-load (7 of 9 candidate paths, live reload w/ zero restart, `self` & `research` subagent plus `run_workflow` `agent(type_name="self")` inheritance, local plugin auto-enable) verified on macOS (T, probes `1d6c-11`, `f026-1`, `f026-2`); global `hooks.json` & `skills/` auto-load, `browser` subagent `<user_rules>` inheritance, & Windows `%USERPROFILE%\.gemini\config` paths remain untested (U). Rule-cap fit: [Shared Context](#shared-context).
- **Windows & Linux platforms**: [Shared Context](#shared-context).
- **Compaction (`/compact`)**: whether Antigravity `/compact` preserves the last reply verbatim (as Claude Code #36 does for `/handoff`) is untested (U).
- **Task 14 live real-`HOME` hook canaries**: live real-`HOME` Antigravity (and Cursor) hook verification — incl. global `~/.gemini/config/hooks.json` auto-load, `PreToolUse(invoke_subagent)` payload shape, `PostToolUse` protojson behavior, `run_workflow`/`swarm` firing — remains pending (U). Detail: [Shipped Harness-Agnostic Hook Engine](#shipped-harness-agnostic-hook-engine-1d6c-10) & [Shared Context](#shared-context).
- **Scratch catch-up harvesting**: whether `session_catchup.py` (via `shared/hooks/dispatch.py`) harvests Antigravity-created `<repo>/.scratch/session-<id>/` directories cleanly on the next session start is untested (U).
- **No `SessionEnd` hook**: [Shared Context](#shared-context). Transcript archiving, scratch harvesting, and session-end audits cannot run automatically on exit (D).

## Verification

### Hook dispatch smoke probe

Isolated `HOME` keeps observe-mode logs off the real `~/.aitools/logs/`. `"cwd"` is a temp directory outside any git repo. With `shared/hooks/hooks-manifest.json` v2.0 (Antigravity `standing-order-guard` defaults to `"observe"`): both clean and violation payloads exit `0` and print `{"decision":"allow"}` on stdout; the violation payload queues an observe notice under `<artifactDirectoryPath>/scratch/.pending-context.jsonl` (drained on the next `PreInvocation`).

macOS / Linux (bash):

```bash
printf '%s' '{"toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"git status"}},"hookEventName":"PreToolUse","cwd":"/tmp"}' | env HOME=/tmp/ait-agy-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness antigravity --event PreToolUse --group shell
printf '%s' '{"toolCall":{"id":"t2","name":"run_command","args":{"CommandLine":"git status && git log"}},"hookEventName":"PreToolUse","cwd":"/tmp"}' | env HOME=/tmp/ait-agy-probe python3 "$HOME/repos/aitools/shared/hooks/dispatch.py" --harness antigravity --event PreToolUse --group shell
```

Windows (PowerShell — Antigravity on Windows is untested):

```powershell
$origHome = $env:USERPROFILE; $env:USERPROFILE = "$env:TEMP\ait-agy-probe"
'{"toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"git status"}},"hookEventName":"PreToolUse","cwd":"C:\\Temp"}' | python "$origHome\repos\aitools\shared\hooks\dispatch.py" --harness antigravity --event PreToolUse --group shell
'{"toolCall":{"id":"t2","name":"run_command","args":{"CommandLine":"git status && git log"}},"hookEventName":"PreToolUse","cwd":"C:\\Temp"}' | python "$origHome\repos\aitools\shared\hooks\dispatch.py" --harness antigravity --event PreToolUse --group shell
$env:USERPROFILE = $origHome
```

### Transcript query check

macOS / Linux (bash):

```bash
jq -r 'select(.type=="USER_INPUT") | "\(.step_index) \(.created_at) \(.content)"' ~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl
jq -r 'select(.type=="SYSTEM_MESSAGE") | "\(.step_index) \(.created_at)"' ~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl
```

Windows (PowerShell — Antigravity paths on Windows are untested):

```powershell
jq -r 'select(.type=="USER_INPUT") | "\(.step_index) \(.created_at) \(.content)"' "$env:USERPROFILE\.gemini\antigravity\brain\<conversationId>\.system_generated\logs\transcript.jsonl"
jq -r 'select(.type=="SYSTEM_MESSAGE") | "\(.step_index) \(.created_at)"' "$env:USERPROFILE\.gemini\antigravity\brain\<delegateId>\.system_generated\logs\transcript.jsonl"
```

### Subagent isolation check

The isolation probe is a read-only `self` subagent whose report covers, from the pre-file-read context: `<user_information>` `Conversation ID`, `<user_rules>` block, available skills list, tool list, & whether any `~/.claude/*` rules exist in context. Hand-back is `send_message` to the parent's `Conversation ID`.

## Cross-References

- Tool-ops registry metadata: `/tool-ops` skill
- Delegation practice & Antigravity harness equivalents: `/delegate` skill (`shared/skills/delegate/SKILL.md`), `shared/rules/delegation.md`
- Scratch file conventions: `/scratch` skill (`shared/skills/scratch/SKILL.md`), `shared/rules/scratch.md`, `reference/scratch-reference.md`
- Prompt-turn checklist: `shared/rules/prompt-turn.md`
- Claude Code operational reference: `reference/tool-ops-claude-code.md`
- Grok Build (agent CLI / former Cursor CLI) operational reference: `reference/tool-ops-grok-build.md`
- Google Chrome (`chrome-devtools-mcp`) operational reference: `reference/tool-ops-google-chrome.md`
- Bootstrap plugin source & deployer: `shared/antigravity/plugin.json`, `shared/antigravity/rules/aitools-bootstrap.md`, `scripts/setup-user-antigravity.sh/.ps1`
- Harness-agnostic hooks design: `plans/harness-agnostic-hooks/design.md`
- Hook engine, adapter, registration, manifest: `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/antigravity.py`, `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json`
