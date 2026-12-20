# Antigravity Operations

**Intent**: **Purpose**: Document verified operational knowledge for running the
aitools harness in Antigravity — rule and skill loading, tool
equivalents, delegation and subagent behavior, transcript reading, scratch
handling, hook contracts, commit attribution, and known gaps. **Scope**:
Antigravity operational behavior, verification evidence, quick tool mapping,
bootstrap plugin deployment, hooks contract alignment, and Claude
Code-to-Antigravity mappings only. NOT install or upgrade methods (the
`/tool-registry` skill). NOT per-tool governance modes or structured metadata
(the `/tool-ops` skill). NOT the delegation practice itself (the `/delegate`
skill and `shared/rules/delegation.md`). NOT harness-agnostic hook engine
internals (`plans/harness-agnostic-hooks/design.md`). **Audience**: Every agent running in
Antigravity across any repo, delegating agents writing Antigravity prompts and
briefs, and maintainers updating harness docs or adapters.

v1.3 (2026-12-13, session `f026`, probes `f026-1-depth-probe` and `f026-2-workflow-probe`): verifies `invoke_subagent` (`TypeName: "self"`) recursion through depth 10 on macOS (safety cap; >10 untested), verifies `run_workflow` from a level-1 `self` subagent, documents `agent(type_name="self")` 22-tool main-agent set (`+ finish`, can call `invoke_subagent` and `run_workflow`), records `call_tool` `NameError` when undeclared, and verifies `research` subagent `<user_rules>` inheritance and 9-tool set (`search_web` + `run_command` present).
v1.2 (2026-12-11, mission `9e9b-3-toolops-agy`): promotes Bootstrap Plugin
Deployment (`shared/antigravity/`, `scripts/setup-user-antigravity.sh/.ps1`)
and the Python 3.10+ stdlib hook engine (`shared/hooks/dispatch.py`,
`shared/hooks/ait_hooks/adapters/antigravity.py`, `scripts/register-hooks.py`,
`shared/hooks/hooks-manifest.json` v2.0) from planned to shipped (Wave 2
Task 8 & Wave 3 Task 12, PRs `#225`–`#227`), removes all 4 stale planned-path
suppression comments and all legacy bash hook references, updates hook
verification examples to `shared/hooks/dispatch.py`, and records that Task 14
live real-`HOME` Antigravity (and Cursor) canaries remain pending commander
execution.
v1.1 (2026-12-11, mission `1d6c-22-w1-1-tool-ops`): adds top-of-file Quick Tool
Mapping with the actual-tool-list safeguard, zero-`<skills>`-pollution note in
the 7/9 global rule auto-load matrix, Bootstrap Plugin Deployment (`1d6c-11`,
RFI `1d6c-9`), and `1d6c-10` hooks contract alignment (`dispatch.py` engine,
`PreInvocation` `.pending-context.jsonl` queue, `SessionStart:catchup` +
`Stop:checkpoint`, 4 Wave 4 canary unknowns, Windows `# UNVERIFIED` paths).
v1.0 (2026-12-10). Verified on macOS (`Darwin arm64`, Antigravity 2.0, session
`83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c`, sid4 `1d6c`, probes
`1d6c-1-probe-subagent` and `1d6c-11-bootstrap-probe`). Windows and Linux
Antigravity behavior: untested.

**Status key:**

- **T** — Tested empirically (session `1d6c`, 2026-12-10).
- **D** — Documented in Antigravity's built-in `agy-customizations` skill
  (`SKILL.md`, `docs/rules.md`, `docs/skills.md`, `docs/hooks.md`).
- **U** — Untested / unknown.

## Quick Tool Mapping

> **Safeguard:** *Trust your actual tool list over any table — including this
> one — when they disagree.*

Fast lookup for Antigravity 2.0 tools (detailed operational notes and missing
tools are in "Tool Equivalents" below):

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

Antigravity does **not** auto-load Claude Code files (`~/.claude/CLAUDE.md`,
`~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, or
`~/.claude/skills/*`). Agents load them explicitly with `read_file`.

| Claude Code | Antigravity equivalent | Status |
| --- | --- | --- |
| `CLAUDE.md` and rules auto-loaded | Not auto-loaded. Read every required file in full with `read_file` at session start and again after `/compact`. Native Antigravity global and plugin rules in `<user_rules>` (builtin plugins, local plugins under `~/.gemini/config/plugins/`, and global rules under `~/.gemini/` and `~/.gemini/config/`) load automatically. | T (probes `1d6c-1` items c-d, `1d6c-11`) |
| Rules with `paths:` frontmatter (lazy load) | No lazy trigger for Claude Code `paths:` rules — read them up front at start. | T |
| Native Antigravity rules (`GEMINI.md`, `AGENTS.md`, `.agents/rules/*.md`, `~/.gemini/`, `~/.gemini/config/`) | Workspace ancestor walk plus live global auto-load across 7 of 9 candidate paths (zero app restart, inherited by `self` subagents; see "Global Rule Auto-Load" below). Per-file cap: 24,000 bytes (truncated on line boundaries after `@[label](path)` expansion); aggregate budget: 20,000 tokens (`defaultRulesBudget`; over-budget rules demote to path pointers; builtin plugin rules exempt). | T (global rules: probe `1d6c-11`), D (`agy-customizations/docs/rules.md`) |
| `Skill` tool (`/x`) | No `Skill` tool for `~/.claude/skills/`. Call `read_file` on `~/.claude/skills/<name>/SKILL.md` (or `<aitools>/shared/skills/<name>/SKILL.md`). | T (probe `1d6c-1` item e) |
| Full file reads | `read_file` caps each call at **800 lines or 46,080 bytes**. Large skills such as `shared/skills/delegate/SKILL.md` (>51 KB) return `Partial read`. Always check for `Partial read` and call `read_file` again with `ByteOffset` (and `StartLine`/`EndLine` past 800 lines) until the entire file is read. | T (probe `1d6c-1`) |
| Session / agent id | `Conversation ID` line in `<user_information>`. `sid4` is its last 4 hex digits. | T (probe `1d6c-1` item a) |
| Session transcript | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (compact) and `transcript_full.jsonl` (full; read only specific lines when `truncated_fields` is present). | T (probe `1d6c-1` item b) |
| `scripts/read-session.py` / `scripts/read-session-full.py` | Does **not** parse Antigravity JSONL (prints `"No conversation exchanges found"`). Query with `jq` instead (never load a transcript whole): `select(.type=="USER_INPUT")` for main-session commander prompts; `select(.type=="SYSTEM_MESSAGE")` for a subagent's delegation prompt (step 0). | T (session `1d6c` `probe-hooks.sh`, probe `1d6c-1` item b) |

### Global Rule Auto-Load (Verified)

Empirically verified on macOS by probe `1d6c-11-bootstrap-probe` (`66bca5ca`,
canary `self` subagent `e7b9-1-canary-probe`, 2026-12-10). **7 of 9** candidate
global paths auto-load dynamically into `<user_rules>` with **zero app
restart** on every turn in an already-running session AND inherit automatically
into fresh `self` subagents at launch:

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

- **Frontmatter requirement**: `GEMINI.md` and `AGENTS.md` auto-load without
  frontmatter. Plain named `*.md` files inside `rules/` (global or plugin)
  **without** YAML frontmatter `trigger: always_on` are **silently ignored**.
  Antigravity strips the YAML frontmatter before injecting `<RULE[...]>`.
- **Local plugin auto-enable**: local plugins under
  `~/.gemini/config/plugins/<name>/` with `plugin.json` auto-enable without
  editing `~/.gemini/config/config.json`.
- **Injection order**: `user_global` (`~/.gemini/GEMINI.md`,
  `~/.gemini/config/AGENTS.md`, `~/.gemini/config/GEMINI.md`) -> plugin
  `rules/` (sorted by plugin dir then filename) -> `~/.gemini/config/rules/`.
- **Zero `<skills>` pollution**: none of the 9 rule canaries appeared in
  `<skills>` (the 58 skills in the session remained unchanged).
- **Untested (`U`)**: `<user_rules>` inheritance in `browser` subagents
  (`research` `<user_rules>` inheritance verified `T` by probe `f026-2`);
  Windows `%USERPROFILE%\.gemini\config` paths (`# UNVERIFIED`); global
  `hooks.json` and `skills/` auto-load under `~/.gemini/config/`.

### Bootstrap Plugin Deployment

Shipped deployment architecture for delivering the aitools bootstrap rule in
Antigravity (commander decision RFI `1d6c-9`, based on probe `1d6c-11`;
shipped in Wave 2 Task 8):

- **Source -> staging -> target**:
  `shared/antigravity/` (`plugin.json` + `rules/aitools-bootstrap.md` with `trigger: always_on`)
  -> `deploy-harness` stages to `~/.aitools/antigravity/` ->
  `scripts/setup-user-antigravity.sh/.ps1`
  deploys to `~/.gemini/config/plugins/aitools/`.
- **Presence-guarded & `config.json`-safe**: if `~/.gemini/config` (macOS/Linux;
  Windows `%USERPROFILE%\.gemini\config` is `# UNVERIFIED` until empirically
  tested on Windows) does not exist, the setup script reports
  `OK antigravity n/a (not installed)` and does **not** create
  `~/.gemini/config/`. The deployer never edits `~/.gemini/config/config.json`:
  local plugins under `~/.gemini/config/plugins/` auto-enable on discovery.
- **`<2 KB` pointer rationale**: Antigravity caps each rule file at **24,000
  bytes** (truncated on line boundaries) and enforces a **20,000-token
  aggregate `defaultRulesBudget`** across always-on/global rules (over-budget
  rules demote to path pointers). Mirroring the full ~194 KB `~/.claude/` +
  `<repo>/.claude/` rule tree directly would exceed the budget; a `<2 KB`
  pointer rule stays safely under budget and instructs agents to load the full
  Option (b) files via `read_file`.
- **Single target & collision avoidance**: deploy to the plugin path only —
  never simultaneously to `~/.gemini/config/rules/aitools-bootstrap.md`
  (Antigravity deduplicates by resolved file path, so two distinct files would
  double-inject). The bootstrap plugin omits `skills`, `mcpServers`, and
  plugin-level `hooks.json` so it cannot collide with Antigravity's built-in
  `chrome-devtools-plugin` / `a11y-debugging` skills or double-fire hooks
  registered in `~/.gemini/config/hooks.json`.

### Delegate Read Depth (Option b)

Commander decision (2026-12-10, RFI `1d6c-6`): routine delegates in Antigravity
use **Option (b) read depth** before any other work, passed down recursively to
every sub-delegate by absolute path:

1. **Skills read in full**: `/delegate` (`SKILL.md` first, D-DEL13, continuing
   with `ByteOffset` on `Partial read`), `/scratch` (`SKILL.md`), and every
   task-specific skill (`SKILL.md`).
2. **Rules and CLAUDE.md read in full**: `~/.claude/CLAUDE.md`, every
   `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, every `<repo>/.claude/rules/*.md`
   (including `paths:` rules), and mission-specific references.
3. **Summary lists instead of full bodies**: compact lists of the remaining
   aitools skills, the 19 Claude Code hooks (to self-enforce active guards), and
   available Superpowers skills; read an individual skill or hook script in full
   only when its trigger arises.
4. **Operational reference**: this file (`reference/tool-ops-antigravity.md`, or
   the deployed `~/.aitools/reference/tool-ops-antigravity.md`).

### Superpowers Skills Precedence

Commander decision (2026-12-10, RFI `1d6c-5`): Superpowers skills are treated as
available when their triggers apply (`writing-skills` and `writing-plans` used
extensively on skills, rules, briefs, and plans). On any conflict between
Superpowers and aitools rules, skills, or `CLAUDE.md` files, **aitools wins**
(especially delegation rules and the prompt-turn checklist).

## Tool Equivalents

| Claude Code | Antigravity | Status | Operational notes |
| --- | --- | --- | --- |
| `Read` / `Edit` / `Write` | `read_file` / `edit_file` / `write_file` | T | `read_file` caps at 800 lines / 46,080 bytes per call; continue with `ByteOffset` on `Partial read`. |
| `Grep` / `Glob` | None | T (probe `1d6c-1` item f) | Use `grep` / `find` via `run_command` (simple commands, pipelines, or scratch scripts). Record as a harness-forced deviation from USO "Dedicated tools for file ops". |
| `Bash` | `run_command` | T | macOS runs `zsh`, fresh session per call (CWD and env do not persist). USO "Simple Bash commands only" still applies: no `&&`, `\|\|`, `;`, `$(...)`, backticks, 4+ line commands, or globs in `rm`; use scratch scripts and `git -C`. |
| `Skill` (`/x`) | `read_file` on `SKILL.md` | T | No `Skill` tool for `~/.claude/skills/`. |
| `chrome-devtools` / `WebFetch` | `call_mcp_tool` on `chrome-devtools-mcp` (preferred) or `browser` subagent; `search_web` fallback only | T (`list_pages` works) | Follow user rule `web-sources.md`: do not record `search_web` summaries verbatim in source-of-truth files. |
| `AskUserQuestion` | `ask_question` | D | Multiple-choice questions to the user. |
| `Monitor` / wait | Background command notifications (`NotificationTimeoutSeconds`) or `schedule` | D | Never use shell `sleep` as a timer. |
| `Agent` | `invoke_subagent` (`self`, `research`, `browser`, `image-generator`, `firestore-rules-author`; `define_subagent` for custom types) | T | Set `Role` to carry the mission name; record returned `conversationId` and `logAbsoluteUri`. |
| `Workflow` | `run_workflow` | T (`f026-2`) | Python workflow script orchestrating `agent()` / `parallel()` / `pipeline()`. `agent(type_name="self")` receives the 22-tool main-agent set (`+ finish`) and can call `invoke_subagent` / `run_workflow`; `call_tool` raises `NameError` unless `call_tool` tools are declared in `run_workflow`. |
| `SendMessage` | `send_message` | T | `Recipient` is the target agent's `conversationId`. |
| `TaskStop` | `manage_subagents` (`kill` / `kill_all`) and `manage_task` (`kill`) | D | Killing a subagent deletes its `share`/`branch` workspace; land edits first. |
| Plan mode | `/plan` | D | User-only slash command. |

## Delegation and Subagent Behavior

Verified by probe `1d6c-1-probe-subagent` (`6f989f96-6a9f-45dd-b9df-f15dbf6ab69c`,
2026-12-10, macOS):

| Topic | Verified Antigravity behavior | Status |
| --- | --- | --- |
| Own agent id | Handed directly in `<user_information>` as `Conversation ID: <uuid>`. No `TaskStop` error trick or `meta.json` grep needed. Parent receives `conversationId` and `logAbsoluteUri` from `invoke_subagent`. | T (probe `1d6c-1` item a) |
| Delegate transcript | `~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl` (+ `transcript_full.jsonl`). Each subagent has its own `brain/<id>/` directory rather than nesting under the parent. Step 0 is `SYSTEM_MESSAGE` containing the delegation prompt; the system prompt is not written to the transcript. | T (probe `1d6c-1` item b) |
| Parent transcript | Readable from disk by absolute path (`brain/<parentId>/.system_generated/logs/transcript.jsonl`). Subagent receives none of the parent's conversation history in context. | T (probe `1d6c-1` item h) |
| **Hand-back channel (CRITICAL)** | Final plain-text output is **NOT relayed** to the caller. Every delegate MUST call `send_message` with `Recipient` set to the parent's `Conversation ID` for its AAR and for immediate blocker reports (D-DEL9). Every Antigravity prompt and mission brief `return` node must state this explicitly. | T (probe `1d6c-1` ambiguity 1) |
| What a subagent receives at launch | Antigravity system prompt, `<user_rules>` (all auto-loaded global and plugin rules — verified for `self` subagents by probe `1d6c-11` and `f026-1`, for `research` subagents and `run_workflow` `agent(type_name="self")` by probe `f026-2`; `browser` inheritance untested), and Antigravity's built-in/plugin skills list (`74` on `self`, `61` on `research`). Receives **no** `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, or `~/.claude/skills/*`. Element 2 (explicit read list) and Option (b) read depth are mandatory at every level. | T (probes `1d6c-1`, `1d6c-11`, `f026-1`, `f026-2`), U (`browser`) |
| Subagent tools and nesting (`self`) | `self` subagents receive `invoke_subagent`, `define_subagent`, `run_workflow`, `swarm`, `send_message`, `ask_question`, file tools, `run_command`, and MCP tools. Recursive `invoke_subagent` (`TypeName: "self"`) chains verified through **depth 10** on macOS (safety cap; `>10` untested) with all 10 probed tools and `<user_rules>` intact at every level (`0abef0ac` -> `c1470f04`). | T (probes `1d6c-1`, `f026-1`) |
| `research` subagent tools | `research` subagents inherit `<user_rules>` (`aitools-bootstrap.md`, `remote-env-auth.md`) and receive 9 declared tools (`read_file`, `search_web`, `run_command`, `send_message`, `schedule`, `call_mcp_tool`, `list_resources`, `read_resource`, `manage_task`); no `write_file`, `edit_file`, or delegation tools (`invoke_subagent`, `run_workflow`, `swarm`, `define_subagent`). | T (probe `f026-2`) |
| Workflow-spawned agents (`run_workflow`) | Callable from main session and level-1 `self` subagents (`task-36`). `agent(type_name="self")` runs as a full main agent with **22 declared tools** (the 21-tool main-agent set **plus `finish`**), inherits `<user_rules>` (`74` `<skills>`), and **can** call both `invoke_subagent` and nested `run_workflow` (unlike Claude Code `Workflow` `agent()`). `run_workflow` `agent()` returns via `finish` (matching `schema`), whereas `invoke_subagent` children return via `send_message`. `call_tool` inside the workflow script raises `NameError: name 'call_tool' is not defined` when the `run_workflow` tool declaration lists no `call_tool` tools. | T (probe `f026-2`) |
| Workspace isolation | `invoke_subagent` `Workspace` defaults to `inherit` (parent's workspace; CWD observed as `~/repos/aitools`). For aitools code or doc PRs (D-DEL4), create a git worktree off `origin/main` under `<repo>/.scratch/worktrees/<short-name>` rather than editing the main checkout. | T (probe `1d6c-1` item g) |
| UI "Queue" vs "Send now" while subagents run | While direct subagents are running after a parent ends its turn, the parent remains in `waiting_for_dependents` state, so the Antigravity Agents UI treats the conversation as active and offers "Queue" on new user input. Selecting **"Send now"** safely wakes the parent turn **without** killing or interrupting running subagents or their level-2 dependents (verified: `1d6c-9` received a level-2 reply 12 seconds after "Send now"). | T (session `1d6c`, 2026-12-10T19:51Z) |

## Scratch Files and Artifacts

- **Repo scratch directory**: create `<repo-or-worktree>/.scratch/session-<id>/`
  manually with `mkdir -p` whenever `SessionStart` hooks are not active on the
  machine (pre-registration sessions, T; live global `~/.gemini/config/hooks.json`
  loading for `shared/hooks/ait_hooks/hooks/session_start_init.py` via
  `shared/hooks/dispatch.py` remains pending Task 14 real-`HOME` canary
  verification). Use the full `Conversation ID` or the delegate mission name
  verbatim after `session-`. There is no 10-character cap; never truncate the
  suffix (`/scratch` skill; `reference/scratch-reference.md`). A pre-2026-10-31
  `session-<id[:10]>/` directory is a read-only harvest fallback only.
- **`.scratch/.current-session`**: NEVER create or overwrite this file from
  Antigravity — it is shared with live Claude Code sessions in the same
  checkout (T). `shared/hooks/ait_hooks/hooks/session_start_init.py` writes
  `.scratch/.current-session` for `claude-code` only, never for Antigravity.
- **Harvesting**: `shared/hooks/ait_hooks/hooks/session_catchup.py` (invoked
  via `shared/hooks/dispatch.py` on `SessionStart`) is expected to harvest
  unmarked `session-*` directories in the main repo root at the next session
  start (U for Antigravity-created directories). Worktree `.scratch/`
  directories are not harvested and are deleted when the worktree is removed;
  commit every deliverable to a tracked path.
- **Antigravity brain scratch** (`~/.gemini/antigravity/brain/<id>/scratch/`):
  use only for files outside a repo or session-internal notes; never store repo
  deliverables there.

## Hooks Contract and Cross-Harness Hook Engine

- **Current state**: Claude Code hooks in `~/.claude/settings.json` do **not**
  execute in Antigravity (T). The cross-harness Python 3.10+ stdlib hook engine
  (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/antigravity.py`,
  `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json` v2.0) has
  shipped on disk (Wave 3 Task 12), targeting `~/.gemini/config/hooks.json`
  with all Antigravity guards defaulting to `"observe"` mode — **however,
  Task 14 live real-`HOME` Antigravity (and Cursor) canaries remain pending
  commander real-`HOME` execution**. Until live global `hooks.json` loading is
  verified on a real machine and guards graduate past `"observe"` mode, agents
  MUST self-enforce active checks — especially
  `shared/hooks/ait_hooks/hooks/standing_order_guard.py` (simple shell commands
  only), `shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`,
  `shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, and
  `shared/hooks/ait_hooks/hooks/sh_file_fixup.py` (LF line endings and `+x` bit
  on `.sh` files).
- **Native `hooks.json` contract** (D: `agy-customizations/docs/hooks.md`,
  `antigravity.google/docs/hooks.md` read 2026-12-10; `plans/harness-agnostic-hooks/design.md` §2):
  - **Location**: `~/.gemini/config/hooks.json` (primary global target for
    aitools per RFI `1d6c-19`, NOT `antigravity-cli/settings.json`; Windows
    `%USERPROFILE%\.gemini\config\hooks.json` `# UNVERIFIED`; live auto-load
    unverified locally) or `.agents/hooks.json` (workspace).
  - **Events**: `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`,
    `PostInvocation`, `Stop`. **No `SessionEnd` event.**
  - **Handlers**: `type: "command"` only (run synchronously via `sh -c` on Unix,
    `cmd /c` on Windows; default timeout 30 s; CWD is the directory containing
    `hooks.json` — use stdin `cwd`). No HTTP or prompt hooks.
  - **Input schema**: camelCase protojson on stdin (`conversationId`,
    `workspacePaths`, `transcriptPath`, `artifactDirectoryPath`, `cwd`,
    `hookEventName`, `toolCall.id`, `toolCall.name`, `toolCall.args` — e.g.
    `toolCall.args.CommandLine` for `run_command`).
  - **Output and failure semantics**: strict protojson on stdout. To block a
    tool call in `PreToolUse`, exit `0` and print
    `{"decision":"deny","reason":"..."}` on stdout (`"allow"`, `"deny"`,
    `"ask"`, `"force_ask"`, optional shallow `overwrite`). Context injection
    (`injectSteps`) is supported on `SessionStart`, `PreInvocation`, and
    `PostInvocation` **only** — NOT on `PreToolUse` or `PostToolUse`. User and
    workspace hooks **fail open** on non-zero exit, invalid JSON, timeout, or
    unrecognized `decision` (user/workspace `PreToolUse` still honors an
    explicit valid `decision` while ignoring unknown keys, whereas
    `PreInvocation` and other events fail open on unknown top-level keys);
    organization-required and sandbox/MCP policy hooks remain fail-closed.
- **Historical hook-compatibility probe** (T: `probe-hooks.sh`,
  2026-12-10, macOS):
  - Piping raw Antigravity `PreToolUse` JSON
    (`{"toolCall":{"name":"run_command","args":{"CommandLine":"git status && git log"}}}`)
    directly into the retired Claude-only bash standing-order guard exited `0`
    (silently allowed because `tool_name` and `tool_input.command` were absent).
  - Piping the same payload through a `jq` adapter
    (`{tool_name:"Bash",tool_input:{command:.toolCall.args.CommandLine}}`)
    exited `2` (violation detected).
  - That probe drove the shift from legacy Claude-only bash hooks to the
    shipped Python dispatcher (`shared/hooks/dispatch.py`) and
    `shared/hooks/ait_hooks/adapters/antigravity.py`, which natively translate
    camelCase `toolCall` payloads into `CanonicalEvent` and emit strict
    protojson with exit `0` (`{"decision":"deny","reason":"..."}` in `enforce`
    mode, or `{"decision":"allow"}` plus `.pending-context.jsonl` queueing in
    `observe` mode).

### Shipped Harness-Agnostic Hook Engine (`1d6c-10`)

Architecture ratified in `plans/harness-agnostic-hooks/design.md` v1.1 and
shipped in Wave 3 Task 12 (`shared/hooks/hooks-manifest.json` v2.0; live
real-`HOME` canary verification pending Task 14):

- **Canonical Python 3.10+ stdlib engine**:
  `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/` (including
  `shared/hooks/ait_hooks/adapters/antigravity.py` and the hook evaluators
  under `shared/hooks/ait_hooks/hooks/`), and
  `shared/hooks/hooks-manifest.json` (v2.0), deployed via `~/.aitools/hooks/`
  and registered in `~/.gemini/config/hooks.json` (named `aitools-*` groups;
  grouped tool events, flat lifecycle events) by `scripts/register-hooks.py`
  (invoked by unified `scripts/setup-user-hooks.sh/.ps1`).
- **Manifest v2.0 Antigravity hook set** (`shared/hooks/hooks-manifest.json`):
  - `SessionStart`: `session-start-init`
    (`shared/hooks/ait_hooks/hooks/session_start_init.py`), `session-catchup`
    (`shared/hooks/ait_hooks/hooks/session_catchup.py`), and `dashboard-serve`
    (`shared/hooks/ait_hooks/hooks/dashboard_serve.py`).
  - `PreInvocation` (`pre_model`): `subagent-skills-list-antigravity`
    (`shared/hooks/ait_hooks/hooks/subagent_skills_list.py`), gated **off** by
    default via `config.antigravity_enabled: false` until Task 14 live canaries
    verify `PreInvocation` firing and subagent scoping; `AntigravityAdapter`
    also drains `.pending-context.jsonl` on `PreInvocation`.
  - `PreToolUse` (all defaulting to `"observe"` mode per `HAK-11`):
    `standing-order-guard`
    (`shared/hooks/ait_hooks/hooks/standing_order_guard.py`, capability `shell`
    -> `run_command`), `glossary-skill-guard`
    (`shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, capability
    `file_read` -> `read_file`), and `delegation-duty-guard`
    (`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`, capability
    `subagent` -> `invoke_subagent`).
  - `PostToolUse`: `sh-file-fixup`
    (`shared/hooks/ait_hooks/hooks/sh_file_fixup.py`, capability `file_write`
    -> `write_file|edit_file`).
  - `Stop`: `harness-db-stop-checkpoint`
    (`shared/hooks/ait_hooks/hooks/harness_db_sessionend.py`, lightweight
    idempotent checkpoint on `fullyIdle: true`), `command-channel-stop`
    (`shared/hooks/ait_hooks/hooks/command_channel_stop.py`), and
    `intelligence-stop` (`shared/hooks/ait_hooks/hooks/intelligence_stop.py`).
- **Observe-mode context queue (`HAK-4`)**: because Antigravity `PreToolUse`
  has no context-injection channel, observe-mode context records write to
  `<session_dir>/.pending-context.jsonl` (or
  `<artifactDirectoryPath>/scratch/.pending-context.jsonl` outside a git repo)
  and drain on the next `PreInvocation` via
  `injectSteps: [{"systemMessage": {"systemMessage": "..."}}]` (turn-level
  notices gate on `invocationNum == 0`).
- **Missing `SessionEnd` fallback (`HAK-4`)**: transcript archiving and scratch
  harvesting run on `SessionStart:catchup` (plus manual `aitools harvest`), and
  Antigravity `Stop` (`fullyIdle: true`) runs the lightweight idempotent
  `harness-db-stop-checkpoint` hook (`Stop:checkpoint`) with no git network I/O.
- **Rollout mode (`HAK-11`)**: every Antigravity `PreToolUse` hook defaults to
  `"observe"` mode in `shared/hooks/hooks-manifest.json` v2.0 for 1+ week per
  `.claude/rules/hook-rollout.md`.
- **Task 14 live real-`HOME` canary status (PENDING — not yet executed)**:
  Isolated unit and adapter tests have passed in CI, **but Task 14 live
  real-`HOME` Antigravity (and Cursor) canaries remain pending commander
  real-`HOME` execution**. The 4 empirical Antigravity canary unknowns from
  `plans/harness-agnostic-hooks/design.md` §7 remain **`U` (unverified)**
  until live Task 14 execution confirms them:
  1. Global `~/.gemini/config/hooks.json` live loading on macOS (documented in
     `antigravity.google/docs/hooks.md`, untested locally).
  2. `PreToolUse(invoke_subagent)` stdin `toolCall.args` shape
     (`{Subagents: [...]}` in live docs vs flat `{TypeName, Role, Prompt, ...}`
     in live Antigravity 2.0 tool declarations; `AntigravityAdapter` parses
     both defensively).
  3. `PostToolUse` `overwriteResult` acceptance under strict protojson (local
     `agy-customizations/docs/hooks.md` documents it; live
     `antigravity.google/docs/hooks.md` documents `{}` only;
     `AntigravityAdapter` emits `{}`).
  4. Whether `PreToolUse` fires before `run_workflow` and `swarm` (absent from
     live docs "Supported tools").
- **Windows platform paths (`# UNVERIFIED`)**: `%USERPROFILE%\.gemini\config`
  and `%USERPROFILE%\.gemini\config\hooks.json` (`cmd /c`) remain unverified
  until empirically tested on Windows.

## Git Commits and Attribution

Commander decision (2026-12-10, RFI `1d6c-4`: `"4) leave off"`): commits made
from Antigravity carry **no attribution line** (`Co-Authored-By:` omitted).
Antigravity's own instructions define no attribution trailer. Write the commit
message to `<scratch>/commit-msg.txt` and commit with
`git commit -F <scratch>/commit-msg.txt`.

## Prompt-Turn Checklist

Agents apply `shared/rules/prompt-turn.md` on every turn (including item 12.8
end gate and item 12.9 continue). Main-session replies end with
`--- Turn record ---`, `OL:`, and `Open RFIs:` unless overridden by a direct
commander order on reply form (item 12.7) or by a delegate's AAR hand-back
format.

## Doc Access

- **Antigravity built-in docs**: read directly with `read_file` from
  `~/.gemini/antigravity/builtin/skills/agy-customizations/SKILL.md` and its
  `docs/` files (`rules.md`, `skills.md`, `hooks.md`, `plugins.md`,
  `mcp_servers.md`, `json_configs.md`).
- **External web docs**: use `call_mcp_tool` on `chrome-devtools-mcp`
  (preferred) or the `browser` subagent; do not record `search_web` output
  verbatim in source-of-truth files (user rule `web-sources.md`).

## Known Gaps and Untested Areas

- **Subagent nesting depth (`>10`)**: `invoke_subagent` (`TypeName: "self"`)
  nesting is verified through **depth 10** on macOS (safety cap in probe
  `f026-1`; depths `>10` remain untested (`U`)).
- **Global `~/.gemini/config/` skills, `hooks.json`, and `browser` subagent
  inheritance**: global rule auto-load (7 of 9 candidate paths, live reload
  with zero restart, `self` and `research` subagent plus `run_workflow`
  `agent(type_name="self")` inheritance, local plugin auto-enable) is
  verified on macOS (T, probes `1d6c-11`, `f026-1`, `f026-2`), while global
  `hooks.json` and `skills/` auto-load, `browser` subagent `<user_rules>`
  inheritance, and Windows `%USERPROFILE%\.gemini\config` paths remain untested
  (U). Individual aitools rule files fit under the 24,000-byte per-file cap
  (largest is `script-standards.md` at 19,009 bytes), while the combined user
  and project `CLAUDE.md` and rule set (~194 KB) exceeds the 20,000-token
  aggregate rules budget (and a single combined file exceeds 24,000 bytes)
  (D/T).
- **Windows and Linux platforms**: all empirical tests above ran on macOS
  (`Darwin arm64`); Antigravity paths, `run_command` shell behavior, and
  `hooks.json` (`cmd /c`) on Windows and Linux are untested (U).
- **Compaction (`/compact`)**: whether Antigravity `/compact` preserves the
  last reply verbatim (as Claude Code #36 does for `/handoff`) is untested (U).
- **Task 14 live real-`HOME` hook canaries**: live real-`HOME` Antigravity (and
  Cursor) hook verification — including global `~/.gemini/config/hooks.json`
  auto-load, `PreToolUse(invoke_subagent)` payload shape, `PostToolUse`
  protojson behavior, and `run_workflow`/`swarm` firing — remains pending
  commander real-`HOME` execution (U).
- **Scratch catch-up harvesting**: whether
  `shared/hooks/ait_hooks/hooks/session_catchup.py` (via
  `shared/hooks/dispatch.py`) harvests Antigravity-created
  `<repo>/.scratch/session-<id>/` directories cleanly on the next session start
  is untested (U).
- **No `SessionEnd` hook**: Antigravity has no `SessionEnd` lifecycle event, so
  transcript archiving, scratch harvesting, and session-end audits cannot run
  automatically on exit (D).

## Verification

### Hook dispatch smoke probe

Run with an isolated `HOME` (so observe-mode logs never write to the real
`~/.aitools/logs/`) and outside any git repo (`"cwd"` set to a temp directory).
Expected results with `shared/hooks/hooks-manifest.json` v2.0 (where
Antigravity `standing-order-guard` defaults to `"observe"` mode): both clean
and violation payloads exit `0` and print `{"decision":"allow"}` on stdout,
with the violation payload queueing an observe notice under
`<artifactDirectoryPath>/scratch/.pending-context.jsonl` (drained on the next
`PreInvocation`).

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

Launch a read-only `self` probe subagent instructed to record (before calling
`read_file`) its `<user_information>` `Conversation ID`, `<user_rules>` block,
available skills list, tool list, and whether any `~/.claude/*` rules exist in
context, and to return its report via `send_message` to the parent's
`Conversation ID`.

## Cross-References

- Tool-ops registry metadata: `/tool-ops` skill
- Delegation practice and Antigravity harness equivalents: `/delegate` skill
  (`shared/skills/delegate/SKILL.md`), `shared/rules/delegation.md`
- Scratch file conventions: `/scratch` skill (`shared/skills/scratch/SKILL.md`),
  `shared/rules/scratch.md`, `reference/scratch-reference.md`
- Prompt-turn checklist: `shared/rules/prompt-turn.md`
- Claude Code operational reference: `reference/tool-ops-claude-code.md`
- Grok Build (agent CLI / former Cursor CLI) operational reference:
  `reference/tool-ops-grok-build.md`
- Google Chrome (`chrome-devtools-mcp`) operational reference:
  `reference/tool-ops-google-chrome.md`
- Bootstrap plugin source and deployer: `shared/antigravity/plugin.json`,
  `shared/antigravity/rules/aitools-bootstrap.md`,
  `scripts/setup-user-antigravity.sh/.ps1`
- Harness-agnostic hooks design: `plans/harness-agnostic-hooks/design.md`
- Hook engine, adapter, registration, and manifest: `shared/hooks/dispatch.py`,
  `shared/hooks/ait_hooks/adapters/antigravity.py`,
  `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json`
