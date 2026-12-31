# Antigravity Operations

## Intent

### Purpose

Document verified operational behavior for running the aitools harness in
Antigravity — what the runtime loads, tool equivalents, delegation and subagent
mechanics, transcript reading, scratch handling, hook contracts, commit
attribution, and known gaps.

### Scope

Antigravity operational behavior, verification evidence, quick tool mapping,
native user-scope delivery and bootstrap retirement, hooks contract alignment,
and Claude Code-to-Antigravity mappings. Excludes install or upgrade methods
(`/tool-registry` skill), per-tool governance metadata (`/tool-ops` skill),
behavioral directives (rules, skills, and `aitools-bootstrap.md`, retired in
Wave 2A (PR `#282`)), delegation practice itself (`/delegate` skill and
`shared/rules/delegation.md`), and harness-agnostic hook engine internals
(`plans/harness-agnostic-hooks/design.md`).

### Audience

Agents running in Antigravity across any repo, delegating agents writing
Antigravity prompts and mission briefs, and maintainers updating harness docs
or adapters.

v1.7 (2026-12-31, mission `M1bb6-002-toolops-data`): records the anchored
`~/.gemini/config/skills.json` `"exclude"` guard as `T` on macOS (canary
probes `Me7bd-023`/`Me7bd-023b`) and marks the bootstrap plugin retired in
Wave 2A (PR `#282`).
v1.6 (2026-12-30, mission `M69a8-004-author-tool-ops`): migrates Intent to
heading shape and wraps prose to 80 columns; upgrades live global
`~/.gemini/config/hooks.json` auto-load and `PreToolUse(invoke_subagent)`
firing from `U` to `T` (verified live on `nobul-mac` `2026-12-11`..`2026-12-29`
with `PreInvocation` drain); documents Nov 24–27, 2026 global
`~/.agents/skills/` discovery, `<plugin>:<skill>` non-dedup, and
`~/.gemini/config/skills.json` `"exclude"` collision guard (correcting the
prior claim that the bootstrap plugin omitted skills); documents bootstrap
retirement under Option AGY-Direct (`RFI e7bd-14`/`e7bd-15`); records
`viewsesh#426/#427` custom-agent roster and workspace-root preload behavior;
and updates live `read_file` truncation signatures.
v1.5 (2026-12-20, session `98a2aa76`): records three Antigravity environment
facts moved out of `/delegate` `references/antigravity.md`: shared
`chrome-devtools-mcp` `pageId` on every call, `invoke_subagent` always-async
wakeup via `send_message`, and `browser` subagent sandbox paths
(`browser_sandbox/uploads`, `browser_sandbox/references`).
v1.4 (2026-12-20, session `61f1435a`): rewrites instruction-voice sentences as
operational facts; removes file-load directives; records this file as a
reference; restores bootstrap plugin deployment mechanics, scratch facts, known
gaps, and the hook-dispatch smoke probe that the uncommitted working copy had
dropped.
v1.3 (2026-12-13, session `f026`, probes `f026-1-depth-probe` and
`f026-2-workflow-probe`): verifies `invoke_subagent` (`TypeName: "self"`)
recursion through depth 10 on macOS (safety cap; >10 untested); verifies
`run_workflow` from a level-1 `self` subagent; documents
`agent(type_name="self")` 22-tool main-agent set (`+ finish`; can call
`invoke_subagent` and `run_workflow`); records `call_tool` `NameError` when
undeclared; verifies `research` `<user_rules>` inheritance and 9-tool set
(`search_web` and `run_command` present).
v1.2 (2026-12-11, mission `9e9b-3-toolops-agy`): promotes bootstrap plugin
deployment (`shared/antigravity/` <!-- path-ref: ignore --> and
`scripts/setup-user-antigravity.sh/.ps1`) and the Python 3.10+ stdlib hook
engine (`shared/hooks/dispatch.py`,
`shared/hooks/ait_hooks/adapters/antigravity.py`, `scripts/register-hooks.py`,
`shared/hooks/hooks-manifest.json` v2.0) planned -> shipped (Wave 2 Task 8 and
Wave 3 Task 12, PRs `#225`–`#227`); removes all 4 stale planned-path
suppression comments and all legacy bash hook references; updates hook
verification examples to `shared/hooks/dispatch.py`; records Task 14 live
real-`HOME` Antigravity (and Cursor) canaries pending commander execution.
v1.1 (2026-12-11, mission `1d6c-22-w1-1-tool-ops`): adds top-of-file Quick Tool
Mapping with actual-tool-list safeguard; zero-`<skills>`-pollution note in 7/9
global rule auto-load matrix; bootstrap plugin deployment (`1d6c-11`, RFI
`1d6c-9`); `1d6c-10` hooks contract alignment (`dispatch.py` engine,
`PreInvocation` `.pending-context.jsonl` queue, `SessionStart:catchup` and
`Stop:checkpoint`, 4 Wave 4 canary unknowns, Windows `# UNVERIFIED` paths).
v1.0 (2026-12-10): verified on macOS (`Darwin arm64`, Antigravity 2.0, session
`83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c`, sid4 `1d6c`, probes
`1d6c-1-probe-subagent` and `1d6c-11-bootstrap-probe`). Windows and Linux
Antigravity behavior: untested.

**Status key:** **T** — Tested empirically on macOS (`1d6c` on 2026-12-10,
`f026` on 2026-12-13, live hooks on `nobul-mac` `2026-12-11`..`2026-12-29`,
`viewsesh#426/#427`, `Me7bd-003` transcript checks, and `Me7bd-023` /
`Me7bd-023b` `skills.json` canaries on 2026-12-30). **D** — Documented in
Antigravity built-in `agy-customizations` (`SKILL.md`, `docs/rules.md`,
`docs/skills.md`, `docs/hooks.md`) or live `antigravity.google/docs/` pages.
**U** — Untested / unknown.

## Shared Context

Repeated facts. Later sections cross-ref here.

- **Claude Code files**: Antigravity does **not** auto-load
  `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`,
  `<repo>/.claude/rules/*.md`, or `~/.claude/skills/*` (T).
- **`read_file` cap and live truncation signatures**: **800 lines or 46,080
  bytes** per call (T). Live Antigravity 2.0 tool results emit two distinct
  truncation headers on line 3 of `GENERIC` `.content` (`Me7bd-003`):
  1. **Byte-cap truncation**: `Partial read (lines X-Y of Y). Showing bytes
     0-46080 of N in this line range, truncated at the 46080-byte limit.`
     Continue with `ByteOffset` (keeping the same `StartLine`/`EndLine` when
     passed). Completed continuations still start with `Partial read` but omit
     `truncated at the 46080-byte limit`.
  2. **Line-cap truncation**: `Showing lines 1-800 of N` (where
     `end - start + 1 == 800` and `end < N`), with **no** `"Partial read"`
     substring. Continue with `StartLine`/`EndLine` past line 800.
  3. **Targeted slices** (e.g., `Showing lines 170-210 of 385` from explicit
     `StartLine`/`EndLine` arguments) are intentional slices, not truncations.
     Large references such as `reference/tool-ops-grok-build.md` (>1,200 lines
     / >52 KB) hit both caps; `shared/skills/delegate/SKILL.md` is now
     `< 20 KB` and fits in one call.
- **Rule caps**: per-file **24,000 bytes** (truncated on line boundaries after
  `@[label](path)` expansion); aggregate **20,000 tokens**
  (`defaultRulesBudget`) across always-on/global rules (over-budget rules
  demote to path pointers; builtin plugin rules exempt). Following Wave 1B
  trimming, the 6 Always-On user rules plus deduped user `AGENTS.md` total
  `37.7–41.3 KB` (`~9.4k–11.8k` tokens, leaving `41–53%` headroom under
  `defaultRulesBudget` and `> 5 KB` below the `24,000 B` per-file cap; D/T).
- **Windows / Linux**: Windows `%USERPROFILE%\.gemini\config` paths remain
  `# UNVERIFIED` until empirically tested on Windows 11. All empirical tests in
  this file ran on macOS (`Darwin arm64`); Antigravity paths, `run_command`
  shell behavior, and `hooks.json` (`cmd /c`) on Windows and Linux are untested
  (U).
- **No `SessionEnd`**: Antigravity has no `SessionEnd` lifecycle event (D).
- **Live hooks and enforce rollout**: Global `~/.gemini/config/hooks.json`
  auto-load, `PreToolUse` (`run_command`, `read_file`, `invoke_subagent`),
  `PostToolUse` (`{}`), `SessionStart`, `Stop`, and `.pending-context.jsonl` ->
  `PreInvocation` drain are empirically verified live on macOS (`T`,
  `2026-12-11`..`2026-12-29`). Live `"enforce"` mode `deny` wire behavior,
  `PostToolUse` `overwriteResult`, `run_workflow`/`swarm` firing, Windows
  paths, and live Cursor hook canaries remain unverified (`U`). While
  Antigravity `PreToolUse` guards remain in `"observe"` mode, they do not
  block; self-enforcement duty stays in `shared/rules/delegation.md`.
- **Web docs**: preferred path is `call_mcp_tool` on `chrome-devtools-mcp`, or
  the `browser` subagent; `search_web` is the fallback. Recording of
  `search_web` output or summaries is governed by user rule `web-sources.md`.
- **Shared chrome-devtools browser**: parallel delegates and sessions can share
  one `chrome-devtools-mcp` browser, and the selected page can switch between
  calls. Page-scoped tools take `pageId` (required in the local MCP schemas
  under `~/.gemini/antigravity/mcp/chrome-devtools-mcp/`). Parallel
  `call_mcp_tool` users pass that `pageId` so a call stays on the intended
  page.

## Quick Tool Mapping

> **Safeguard:** *When this table and the session's actual tool list disagree,
> the actual tool list is authoritative.*

Fast lookup for Antigravity 2.0 tools. Detail and missing tools:
[Tool Equivalents](#tool-equivalents).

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

Claude Code files and the `read_file` cap: [Shared Context](#shared-context).

| Claude Code | Antigravity equivalent | Status |
| --- | --- | --- |
| `CLAUDE.md` and rules auto-loaded | Claude Code paths are not auto-loaded. Native Antigravity user rules (`~/.gemini/config/AGENTS.md` and `~/.gemini/config/rules/*.md` with `trigger: always_on`) auto-load directly into `<user_rules>` under Option AGY-Direct (the `aitools-bootstrap.md` plugin rule was retired in Wave 2A, PR `#282`). Repos without workspace `AGENTS.md` still require reading `<repo>/CLAUDE.md` once when present. | T (probes `1d6c-1` items c-d, `1d6c-11`) |
| Rules with `paths:` frontmatter (lazy load) | No lazy trigger for Claude Code `paths:` rules. | T |
| Native Antigravity rules (`GEMINI.md`, `AGENTS.md`, `.agents/rules/*.md`, `~/.gemini/`, `~/.gemini/config/`) | Workspace ancestor walk plus live global auto-load across 7 of 9 candidate paths (zero app restart, inherited by `self`, `research`, and `run_workflow` agents; see [Global Rule Auto-Load](#global-rule-auto-load-verified)). Caps: [Shared Context](#shared-context). | T (global rules: probe `1d6c-11`), D (`agy-customizations/docs/rules.md`) |
| `Skill` tool (`/x`) | No `Skill` tool for `~/.claude/skills/`. Antigravity App `v2.36.0+` and `agy` CLI `v1.5.16+` natively discover global skills in `~/.agents/skills/<name>/SKILL.md` (rank 4 below `~/.gemini/config/skills/`); skill bodies are read via `read_file` on `SKILL.md` (see [Global Skills Discovery](#global-skills-discovery-nov-2026)). | T (probe `1d6c-1` item e), D (`antigravity.google/docs/customization-discovery.md`) |
| Full file reads | `read_file` cap and live truncation signatures: [Shared Context](#shared-context). | T (probe `1d6c-1`, `Me7bd-003`) |
| Session / agent id | `Conversation ID` line in `<user_information>`. `sid4` = last 4 hex digits. | T (probe `1d6c-1` item a) |
| Session transcript | `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (compact) and `transcript_full.jsonl` (full; `truncated_fields` marks lines whose bodies were cut). | T (probe `1d6c-1` item b) |
| `scripts/read-session.py` / `scripts/read-session-full.py` | Does **not** parse Antigravity JSONL (prints `"No conversation exchanges found"`). `jq` `select(.type=="USER_INPUT")` extracts main-session commander prompts; `select(.type=="SYSTEM_MESSAGE")` extracts a subagent's delegation prompt (step 0). Example queries: [Transcript query check](#transcript-query-check). Whole-transcript loading practice: `/delegate` skill. | T (session `1d6c` `probe-hooks.sh`, probe `1d6c-1` item b) |

### Global Rule Auto-Load (Verified)

Empirically verified on macOS by probe `1d6c-11-bootstrap-probe` (`66bca5ca`,
canary `self` subagent `e7b9-1-canary-probe`, 2026-12-10). **7 of 9** candidate
global paths auto-load dynamically into `<user_rules>` with **zero app
restart** on every turn in an already-running session and inherit automatically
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

Observed mechanics (T, probe `1d6c-11`; D, `antigravity.google/docs/rules.md`):

- **Frontmatter requirement**: `GEMINI.md` and `AGENTS.md` auto-load without
  frontmatter (note live `rules.md` also lists `~/.gemini/AGENTS.md` as a
  cumulative global file alongside `~/.gemini/GEMINI.md` and
  `~/.gemini/config/{AGENTS,GEMINI}.md`). Plain named `*.md` files inside
  `rules/` (global or plugin) **without** YAML frontmatter `trigger: always_on`
  are **silently ignored** (also verified via `agy plugin validate --strict`).
  Antigravity strips YAML frontmatter before injecting `<RULE[...]>` (0 tokens
  of budget overhead).
- **No global `~/.agents/` rules**: `~/.agents/rules/` and `~/.agents/AGENTS.md`
  are **workspace-scoped only** — Antigravity never reads rules or `AGENTS.md`
  from `~/.agents/` globally (D).
- **Local plugin auto-enable**: local plugins under
  `~/.gemini/config/plugins/<name>/` with `plugin.json` auto-enable without
  editing `~/.gemini/config/config.json`.
- **Rule load sequence**: global files under `user_global`
  (`~/.gemini/GEMINI.md`, `~/.gemini/AGENTS.md`, `~/.gemini/config/AGENTS.md`,
  `~/.gemini/config/GEMINI.md`) inject first, followed by plugin `rules/`
  (sorted by plugin directory and filename) and then `~/.gemini/config/rules/`.
  All four `user_global` files are cumulative; populate at most one to avoid
  double-injection.
- **Zero `<skills>` pollution**: none of the 9 rule canaries appeared in
  `<skills>` (58 skills in the session remained unchanged).
- **Untested (`U`)**: `<user_rules>` inheritance in `browser` subagents
  (`research` `<user_rules>` inheritance verified `T` by probe `f026-2`),
  Windows `%USERPROFILE%\.gemini\config` paths, and `~/.gemini/config/skills/`
  live override behavior: [Shared Context](#shared-context) and
  [Known Gaps](#known-gaps-and-untested-areas).

### Global Skills Discovery (Nov 2026)

Verified against live `antigravity.google/docs/customization-discovery.md` and
`changelog.md` (`Me7bd-005`, `2026-12-29`, newer than the local built-in
`agy-customizations/SKILL.md`):

- **Native `~/.agents/skills/` discovery (Nov 24–27, 2026)**: Added in `agy`
  CLI `v1.5.16` (Nov 24, 2026) and Antigravity App `v2.36.0` (Nov 27, 2026).
  Antigravity natively discovers global skills at
  `~/.agents/skills/<name>/SKILL.md` at **rank 4** (below CLI-only
  `~/.gemini/antigravity-cli/skills/` and `~/.gemini/skills/`, and below
  `~/.gemini/config/skills/`). Standalone Antigravity IDE support for
  `~/.agents/skills/` is unstated in live `skills.md` (which lists
  `~/.gemini/config/skills/` and legacy `~/.gemini/antigravity/skills/`).
  Never deploy to CLI-only `~/.gemini/skills/` or
  `~/.gemini/antigravity-cli/skills/` because the App ignores them.
- **Plugin skill namespacing and double-loading**: Plugin skills under
  `~/.gemini/config/plugins/<plugin>/skills/` are namespaced
  `<plugin>:<skill>` and do **not** deduplicate against `~/.agents/skills/`
  (D). Keeping skills in both `~/.agents/skills/` and
  `~/.gemini/config/plugins/aitools/skills/` double-loads every shared skill
  against Antigravity's 20,000-token customization budget (preloaded skill body
  cap: 24,000 bytes per skill).
- **Collision guard via `~/.gemini/config/skills.json` `"exclude"`**: Shared
  skills fanned out to `~/.agents/skills/` can collide by name with enabled
  marketplace plugins such as `chrome-devtools-plugin` (7 vendored skills).
  `~/.gemini/config/skills.json` `"exclude"` suppresses colliding copies for
  Antigravity while leaving `~/.agents/skills/` intact for peer harnesses.
  Anchored path suffixes (`"/.agents/skills/<name>"`, the form
  `setup-user-antigravity` writes) hide only the `~/.agents/skills/` copy
  (`T` on macOS, 2026-12-30): canary probes `Me7bd-023` and `Me7bd-023b`
  loaded 36 skills with a `chrome-devtools` skill in `~/.agents/skills/` beside
  the enabled Marketplace `chrome-devtools-plugin`, and 35 once `skills.json`
  held `{"exclude": ["/.agents/skills/chrome-devtools"]}`; the plugin's skills
  stayed loaded (evidence of record:
  `plans/user-scope-harness-overhaul/implementation-plan.md`, Wave 2A steps).
  Bare-name entries are untested (`U`); Windows
  `%USERPROFILE%\.gemini\config\skills.json` stays `# UNVERIFIED`.

### Native User-Scope Delivery and Bootstrap Retirement (Option AGY-Direct)

Commander decisions `RFI e7bd-14` and `RFI e7bd-15` (`2026-12-29`,
`Me7bd-005`) retired the `<2 KB` `aitools-bootstrap.md` plugin rule and the
bootstrap plugin (`plugin.json`) in Wave 2A (PR `#282`) in favor of **Option
AGY-Direct**:

- **Why bootstrap existed previously**: Before Wave 1B trimmed user rules,
  mirroring the untrimmed user and project rule tree (~88 KB user-only, ~194 KB
  combined) overflowed Antigravity's 20,000-token `defaultRulesBudget`. The
  shipped bootstrap plugin (`scripts/setup-user-antigravity.sh/.ps1` deploying
  the `aitools-bootstrap.md` rule and `plugin.json` to
  `~/.gemini/config/plugins/aitools/`, plus collision-guarded skills into
  `~/.gemini/config/plugins/aitools/skills/`, while omitting `mcpServers` and
  plugin-level `hooks.json`) worked around that limit by directing Turn-1 and
  post-compaction `read_file` loops. *(Correction to v1.1–v1.5: the shipped
  bootstrap plugin did fan out skills under `plugins/aitools/skills/`, not omit
  them.)*
- **Post-Wave 1B budget headroom**: Trimming the 6 kept Always-On user rules
  (`delegation.md`, `prompt-turn.md`, `scratch.md`, `subagent-first.md`,
  `tool-ops.md`, `web-sources.md`) and deduping user `AGENTS.md` lowers total
  injected user-scope body to **`37.7–41.3 KB`** (`~9.4k–11.8k` tokens),
  leaving **`41–53%` headroom** under `defaultRulesBudget` with every file
  `> 5 KB` below the `24,000 B` per-file cap (YAML frontmatter strips to 0
  tokens).
- **Direct native auto-load**: Antigravity natively auto-loads
  `~/.gemini/config/AGENTS.md` (plain Markdown, no frontmatter) and
  `~/.gemini/config/rules/*.md` (converted on fan-out to prepend
  `trigger: always_on`, keeping `shared/rules/*.md` source frontmatter-free).
  Native `<user_rules>` arrive at Turn 0, survive `/compact`, and inherit into
  `self`, `research`, and `run_workflow` subagents with zero Turn-1 or
  post-compaction `read_file` loops. Skills move to `~/.agents/skills/` with
  `~/.gemini/config/skills.json` `"exclude"`; the bootstrap plugin
  (`aitools-bootstrap.md` and `plugin.json`) was retired in Wave 2A (PR
  `#282`), and `setup-user-antigravity` backs up and removes a legacy
  `~/.gemini/config/plugins/aitools/` (Standalone IDE packaging remains on the
  multi-harness plugin roadmap).
- **Single-owner and presence-guard invariants**: Never deploy user rules or
  `AGENTS.md` to both `~/.gemini/config/` and a plugin directory (Antigravity
  deduplicates by resolved file path only, so copies in both double-inject).
  Setup stays presence-guarded on `~/.gemini/config` (reporting
  `OK antigravity n/a (not installed)` when absent without creating it) and
  never edits `~/.gemini/config/config.json`.

### Delegate Read Depth (Option b)

Commander decision (2026-12-10, RFI `1d6c-6`): routine delegates in Antigravity
use **Option (b) read depth**. The decision ledger lives in
`reference/delegation-reference.md`, the standing invariant lives in
`shared/rules/delegation.md`, and the Option (b) file list and recursive
pass-down live in the `/delegate` skill (`shared/skills/delegate/SKILL.md`).

### Superpowers Skills Precedence

Commander decision (2026-12-10, RFI `1d6c-5`): Superpowers skills are available
when installed (`writing-skills` and `writing-plans` used extensively on
skills, rules, briefs, and plans). On any conflict between Superpowers and
aitools rules, skills, or `CLAUDE.md` files, **aitools wins** (especially
delegation rules and prompt-turn checklist). Decision ledger:
`reference/delegation-reference.md` (standing rule:
`shared/rules/delegation.md`).

## Tool Equivalents

| Claude Code | Antigravity | Status | Operational notes |
| --- | --- | --- | --- |
| `Read` / `Edit` / `Write` | `read_file` / `edit_file` / `write_file` | T | `read_file` cap and signatures: [Shared Context](#shared-context). |
| `Grep` / `Glob` | None | T (probe `1d6c-1` item f) | Content and file search go through `grep` / `find` on `run_command` (simple commands, pipelines, or scratch scripts). USO "Dedicated tools for file ops" treats that as a harness-forced deviation. |
| `Bash` | `run_command` | T | macOS runs `zsh`, fresh session per call (CWD and env do not persist). USO "Simple Bash commands only" still evaluates `run_command` payloads: no `&&`, `\|\|`, `;`, `$(...)`, backticks, 4+ line commands, or globs in `rm`. Scratch scripts and `git -C` are the standing-order forms. |
| `Skill` (`/x`) | `read_file` on `SKILL.md` | T | No `Skill` tool for `~/.claude/skills/`; native discovery scans `~/.agents/skills/` and `~/.gemini/config/skills/`. |
| `chrome-devtools` / `WebFetch` | `call_mcp_tool` on `chrome-devtools-mcp` (preferred) or `browser` subagent; `search_web` fallback only | T (`list_pages` works) | Web docs and shared-browser `pageId`: [Shared Context](#shared-context). |
| `AskUserQuestion` | `ask_question` | D | Multiple-choice questions to user. |
| `Monitor` / wait | Background command notifications (`NotificationTimeoutSeconds`) or `schedule` | D | Shell `sleep` is not a wait timer in this harness. |
| `Agent` | `invoke_subagent` (`self`, `research`, `browser`, `image-generator`, `firestore-rules-author`; `define_subagent` for custom types) | T | `Role` carries the mission name. `invoke_subagent` returns `conversationId` and `logAbsoluteUri` and runs asynchronously. Detail: [Delegation and Subagent Behavior](#delegation-and-subagent-behavior). |
| `Workflow` | `run_workflow` | T (`f026-2`) | Python workflow script orchestrating `agent()` / `parallel()` / `pipeline()`. Full `agent(type_name="self")` facts: [Delegation and Subagent Behavior](#delegation-and-subagent-behavior). |
| `SendMessage` | `send_message` | T | `Recipient` = target agent's `conversationId`. Hand-back: [Delegation and Subagent Behavior](#delegation-and-subagent-behavior). |
| `TaskStop` | `manage_subagents` (`kill` / `kill_all`) and `manage_task` (`kill`) | D | Killing a subagent deletes its `share`/`branch` workspace. |
| Plan mode | `/plan` | D | User-only slash command. |

## Delegation and Subagent Behavior

Verified on macOS by probe `1d6c-1-probe-subagent`
(`6f989f96-6a9f-45dd-b9df-f15dbf6ab69c`, 2026-12-10), probes `f026-1`/`f026-2`
(2026-12-13), and live `viewsesh#426/#427` runs (`Me7bd-004`, 2026-12-29):

| Topic | Verified Antigravity behavior | Status |
| --- | --- | --- |
| Own agent id | Handed directly in `<user_information>` as `Conversation ID: <uuid>`. No `TaskStop` error trick or `meta.json` grep needed. Parent receives `conversationId` and `logAbsoluteUri` from `invoke_subagent`. | T (probe `1d6c-1` item a) |
| Delegate transcript | `~/.gemini/antigravity/brain/<delegateId>/.system_generated/logs/transcript.jsonl` (+ `transcript_full.jsonl`). Each subagent has its own `brain/<id>/` directory rather than nesting under parent. Step 0 is `SYSTEM_MESSAGE` containing the delegation prompt; system prompt is not written to transcript. | T (probe `1d6c-1` item b) |
| Parent transcript | Readable from disk by absolute path (`brain/<parentId>/.system_generated/logs/transcript.jsonl`). Subagent receives none of parent's conversation history in context. | T (probe `1d6c-1` item h) |
| **Hand-back channel (CRITICAL)** | Final plain-text output is **NOT relayed** to caller. Hand-back for the AAR and for immediate blocker reports (D-DEL9) is `send_message` with `Recipient` set to parent's `Conversation ID`. The duty to state that channel in prompts and AAR hand-backs lives in `/delegate` (`shared/skills/delegate/SKILL.md` and `shared/skills/delegate/references/antigravity.md`). | T (probe `1d6c-1` ambiguity 1) |
| What a subagent receives at launch | Antigravity system prompt, `<user_rules>` (all auto-loaded global and plugin rules — verified for `self` subagents by probes `1d6c-11` and `f026-1`, for `research` subagents and `run_workflow` `agent(type_name="self")` by probe `f026-2`; `browser` inheritance untested), Antigravity built-in/discovered skills list (`74` on `self`, `61` on `research`). Receives **no** `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `<repo>/CLAUDE.md`, `<repo>/.claude/rules/*.md`, or `~/.claude/skills/*`. Element 2 (brief RC IDs + Check-Context-Before-Read) and Option (b) read depth: `/delegate` (`shared/skills/delegate/SKILL.md`; standing invariant in `shared/rules/delegation.md`). | T (probes `1d6c-1`, `1d6c-11`, `f026-1`, `f026-2`), U (`browser`) |
| Subagent tools and nesting (`self`) | `self` subagents receive `invoke_subagent`, `define_subagent`, `run_workflow`, `swarm`, `send_message`, `ask_question`, file tools, `run_command`, MCP tools. Recursive `invoke_subagent` (`TypeName: "self"`) chains verified through **depth 10** on macOS (safety cap; `>10` untested) with all 10 probed tools and `<user_rules>` intact at every level (`0abef0ac` -> `c1470f04`). | T (probes `1d6c-1`, `f026-1`) |
| Custom `.agents/agents/*.md` roster (`viewsesh#426`) | When a workspace or plugin defines custom `.agents/agents/*.md` subagents, Antigravity restricts `Available subagents` to those workspace/plugin custom agents, **omitting built-in `research` and `self`**. | T (`viewsesh#426`, `Me7bd-004`) |
| Custom-agent workspace-root preload and session cache (`viewsesh#427`) | Antigravity preloads `.agents/agents/<name>.md` from the **workspace root** rather than from a linked git worktree, and **session-caches** custom-agent prompts across turns. A delegate working in a linked worktree that edits `.agents/agents/<name>.md` sees the workspace-root/cached prompt unless it reads the worktree copy from disk. | T (`viewsesh#427`, `Me7bd-004`) |
| `research` subagent tools | `research` subagents inherit `<user_rules>` (verified with `aitools-bootstrap.md`, retired in Wave 2A (PR `#282`), and `remote-env-auth.md` in probe `f026-2`) and receive 9 declared tools (`read_file`, `search_web`, `run_command`, `send_message`, `schedule`, `call_mcp_tool`, `list_resources`, `read_resource`, `manage_task`); no `write_file`, `edit_file`, or delegation tools (`invoke_subagent`, `run_workflow`, `swarm`, `define_subagent`). | T (probe `f026-2`) |
| `browser` subagent tools | `browser` subagents operate the built-in webview browser. They have no shell. File access is sandboxed to `browser_sandbox/uploads` and `browser_sandbox/references`; host and workspace paths outside that sandbox are unavailable. | U (recorded in `/planning` and the prior `/delegate` Antigravity reference; not re-probed here) |
| Launch asynchrony | `invoke_subagent` launches asynchronously in the background. The launch call returns `conversationId` and `logAbsoluteUri`; the child's result arrives later through `send_message`. The parent can continue independent work or end the turn and wait for that notification. | U (recorded in `/planning` and the prior `/delegate` Antigravity reference; UI wait state is T in the Queue / Send now row) |
| Workflow-spawned agents (`run_workflow`) | Callable from main session and level-1 `self` subagents (`task-36`). `agent(type_name="self")` runs as a full main agent with **22 declared tools** (21-tool main-agent set **plus `finish`**), inherits `<user_rules>` (`74` `<skills>`), and **can** call both `invoke_subagent` and nested `run_workflow` (unlike Claude Code `Workflow` `agent()`). `run_workflow` `agent()` returns via `finish` (matching `schema`); `invoke_subagent` children return via `send_message`. `call_tool` inside a workflow script raises `NameError: name 'call_tool' is not defined` when the `run_workflow` tool declaration lists no `call_tool` tools. | T (probe `f026-2`) |
| Workspace isolation | `invoke_subagent` `Workspace` defaults to `inherit` (parent's workspace; CWD observed as `~/repos/aitools`). D-DEL4 shipping uses a git worktree off `origin/main` under `<repo>/.scratch/worktrees/<short-name>`. | T (probe `1d6c-1` item g) |
| UI "Queue" vs "Send now" while subagents run | While direct subagents run after parent ends its turn, parent remains in `waiting_for_dependents` state, so Antigravity Agents UI treats the conversation as active and offers "Queue" on new user input. Selecting **"Send now"** safely wakes the parent turn **without** killing or interrupting running subagents or their level-2 dependents (verified: `1d6c-9` received a level-2 reply 12 seconds after "Send now"). | T (session `1d6c`, 2026-12-10T19:51Z) |

## Scratch Files and Artifacts

- **Repo scratch directory**: `<repo-or-worktree>/.scratch/session-<id>/`,
  using the full `Conversation ID` or delegate mission name after `session-`
  (no 10-character cap). `session-start-init` creates it when `SessionStart`
  hooks are active; otherwise it is created with `mkdir -p`. A pre-2026-10-31
  `session-<id[:10]>/` directory is a read-only harvest fallback only
  (`/scratch` skill; `reference/scratch-reference.md`).
- **`.scratch/.current-session`**: `session-start-init` writes this pointer for
  `claude-code` only. Antigravity never creates or overwrites it; the file is
  shared with live Claude Code sessions in the same checkout (T).
- **Harvesting**: `session_catchup.py` on `SessionStart` is expected to harvest
  unmarked `session-*` directories in the main repo root (U for
  Antigravity-created directories). Worktree `.scratch/` directories are not
  harvested and are deleted with the worktree.
- **Antigravity brain scratch**
  (`~/.gemini/antigravity/brain/<id>/scratch/`): harness scratch for files
  outside a repo or session-internal notes. Repo deliverables live in the repo
  scratch directory (`/scratch` skill; user rule `scratch.md`).

## Hooks Contract and Cross-Harness Hook Engine

- **Current state**: Claude Code hooks in `~/.claude/settings.json` do **not**
  execute in Antigravity (T). The cross-harness Python 3.10+ stdlib hook engine
  (`shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/antigravity.py`,
  `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json` v2.0) targets
  `~/.gemini/config/hooks.json`, with Antigravity `PreToolUse` guards
  defaulting to `"observe"`. Live macOS verification status:
  [Shared Context](#shared-context) and
  [Shipped Harness-Agnostic Hook Engine](#shipped-harness-agnostic-hook-engine-1d6c-10).
- **Native `hooks.json` contract** (D: `agy-customizations/docs/hooks.md`,
  `antigravity.google/docs/hooks.md` read 2026-12-10;
  `plans/harness-agnostic-hooks/design.md` §2; macOS live auto-load verified
  `T` on `nobul-mac` `2026-12-11`..`2026-12-29`):
  - **Location**: `~/.gemini/config/hooks.json` (primary global target for
    aitools per RFI `1d6c-19`, not `antigravity-cli/settings.json`; live
    auto-load verified `T` on macOS; Windows
    `%USERPROFILE%\.gemini\config\hooks.json` `# UNVERIFIED`) or
    `.agents/hooks.json` (workspace).
  - **Events**: `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`,
    `PostInvocation`, `Stop`. **No `SessionEnd` event.**
  - **Handlers**: `type: "command"` only (run synchronously via `sh -c` on
    Unix, `cmd /c` on Windows; default timeout 30 s; CWD is the directory
    containing `hooks.json`; the event payload carries stdin `cwd`). No HTTP or
    prompt hooks.
  - **Input schema**: camelCase protojson on stdin (`conversationId`,
    `workspacePaths`, `transcriptPath`, `artifactDirectoryPath`, `cwd`,
    `hookEventName`, `toolCall.id`, `toolCall.name`, `toolCall.args` — e.g.
    `toolCall.args.CommandLine` for `run_command`). `PostToolUse` stdin does
    not include tool output (`tool_response`).
  - **Output and failure semantics**: strict protojson on stdout. A
    `PreToolUse` block is exit `0` plus stdout
    `{"decision":"deny","reason":"..."}` (`"allow"`, `"deny"`, `"ask"`,
    `"force_ask"`, optional shallow `overwrite`). Context injection
    (`injectSteps`) is supported on `SessionStart`, `PreInvocation`, and
    `PostInvocation` **only** — not on `PreToolUse` or `PostToolUse`. User and
    workspace hooks **fail open** on non-zero exit, invalid JSON, timeout, or
    unrecognized `decision` (user/workspace `PreToolUse` still honors an
    explicit valid `decision` while ignoring unknown keys; `PreInvocation` and
    other events fail open on unknown top-level keys); organization-required
    and sandbox/MCP policy hooks remain fail-closed.
- **Historical hook-compatibility probe** (T: `probe-hooks.sh`, 2026-12-10,
  macOS):
  - Piping raw Antigravity `PreToolUse` JSON (`toolCall.name = "run_command"`,
    `toolCall.args.CommandLine = "git status && git log"`) directly into the
    retired Claude-only bash standing-order guard exited `0` (silently allowed
    because `tool_name` and `tool_input.command` were absent).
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
shipped in Wave 3 Task 12 (`shared/hooks/hooks-manifest.json` v2.0; macOS live
observe-mode firing verified `T` on `nobul-mac` `2026-12-11`..`2026-12-29`):

- **Canonical Python 3.10+ stdlib engine**: `shared/hooks/dispatch.py`,
  `shared/hooks/ait_hooks/` (including
  `shared/hooks/ait_hooks/adapters/antigravity.py` and hook evaluators under
  `shared/hooks/ait_hooks/hooks/`), `shared/hooks/hooks-manifest.json` (v2.0),
  deployed via `~/.aitools/hooks/` and registered in
  `~/.gemini/config/hooks.json` (named `aitools-*` groups; grouped tool events,
  flat lifecycle events) by `scripts/register-hooks.py` (invoked by unified
  `scripts/setup-user-hooks.sh/.ps1`).
- **Manifest v2.0 Antigravity hook set** (`shared/hooks/hooks-manifest.json`):
  - `SessionStart`: `session-start-init`
    (`shared/hooks/ait_hooks/hooks/session_start_init.py`), `session-catchup`
    (`shared/hooks/ait_hooks/hooks/session_catchup.py`), `dashboard-serve`
    (`shared/hooks/ait_hooks/hooks/dashboard_serve.py`).
  - `PreInvocation` (`pre_model`): `subagent-skills-list-antigravity`
    (`shared/hooks/ait_hooks/hooks/subagent_skills_list.py`), gated **off** by
    default via `config.antigravity_enabled: false` until subagent scoping is
    verified; `AntigravityAdapter` also drains `.pending-context.jsonl` on
    `PreInvocation` (verified live `T` on `nobul-mac`).
  - `PreToolUse` (defaulting to `"observe"` mode per `HAK-11`):
    `standing-order-guard`
    (`shared/hooks/ait_hooks/hooks/standing_order_guard.py`, capability `shell`
    -> `run_command`), `glossary-skill-guard`
    (`shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, capability
    `file_read` -> `read_file`), `delegation-duty-guard`
    (`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`, capability
    `subagent` -> `invoke_subagent`).
  - `PostToolUse`: `sh-file-fixup`
    (`shared/hooks/ait_hooks/hooks/sh_file_fixup.py`, capability `file_write`
    -> `write_file|edit_file`).
  - `Stop`: `harness-db-stop-checkpoint`
    (`shared/hooks/ait_hooks/hooks/harness_db_sessionend.py`, lightweight
    idempotent checkpoint on `fullyIdle: true`), `command-channel-stop`
    (`shared/hooks/ait_hooks/hooks/command_channel_stop.py`),
    `intelligence-stop` (`shared/hooks/ait_hooks/hooks/intelligence_stop.py`).
- **Observe-mode context queue (`HAK-4`)**: because Antigravity `PreToolUse`
  has no context-injection channel, observe-mode context records write to
  `<session_dir>/.pending-context.jsonl` (or
  `<artifactDirectoryPath>/scratch/.pending-context.jsonl` outside a git repo)
  and drain on the next `PreInvocation` via
  `injectSteps: [{"systemMessage": {"systemMessage": "..."}}]` (turn-level
  notices gate on `invocationNum == 0`).
- **Missing `SessionEnd` fallback (`HAK-4`)**: transcript archiving and scratch
  harvesting run on `SessionStart:catchup` (plus manual `aitools harvest`);
  Antigravity `Stop` (`fullyIdle: true`) runs the lightweight idempotent
  `harness-db-stop-checkpoint` hook (`Stop:checkpoint`) with no git network
  I/O.
- **Rollout mode (`HAK-11`)**: every Antigravity `PreToolUse` hook defaults to
  `"observe"` mode in `shared/hooks/hooks-manifest.json` v2.0 for 1+ week per
  `.claude/rules/hook-rollout.md`.
- **Live macOS canary verification status (`2026-12-11`..`2026-12-29`,
  `Me7bd-002` / `Me7bd-005`)**: Isolated unit and adapter tests passed in CI,
  and live `nobul-mac` logs across 63 Antigravity sessions (0 dispatcher
  errors) close 2 of the 4 `plans/harness-agnostic-hooks/design.md` §7 canary
  items while leaving enforce-mode `deny` and 2 items `U`:
  1. Global `~/.gemini/config/hooks.json` live auto-load on macOS: **Verified
     (`T`)** across `SessionStart` (including level-1 `self` subagents),
     `PreToolUse` (`standing-order-guard`, `glossary-skill-guard`,
     `delegation-duty-guard`), `PostToolUse` (`sh-file-fixup`), `PreInvocation`
     (`.pending-context.jsonl` drain via `injectSteps`), and `Stop`
     (`fullyIdle: true`).
  2. `PreToolUse(invoke_subagent)` stdin `toolCall.args` parsing: **Verified
     (`T`)** across 57 live `delegation-duty-guard` events scoring real prompts
     (`AntigravityAdapter._extract_subagent_args()` parses live payloads
     accurately).
  3. `PostToolUse` `overwriteResult` acceptance under strict protojson: **`{}`
     verified (`T`)** across 45 live `sh-file-fixup` calls; `overwriteResult`
     remains **unverified (`U`)** (unused by current hooks).
  4. Whether `PreToolUse` fires before `run_workflow` and `swarm`: **Unverified
     (`U`)** (not registered on Antigravity in `hooks-manifest.json`).
  5. Live `PreToolUse` `"enforce"` mode `deny` wire behavior (`exit 0` plus
     `{"decision":"deny","reason":"..."}`): **Unverified (`U`)** — all live
     macOS hits ran in `"observe"` mode (`{"decision":"allow"}`); requires a
     1-shot live `deny` canary before graduating guards to `"enforce"`.
- **Windows platform paths (`# UNVERIFIED`)**: `%USERPROFILE%\.gemini\config`
  and `%USERPROFILE%\.gemini\config\hooks.json` (`cmd /c`):
  [Shared Context](#shared-context).

## Git Commits and Attribution

Commander decision (2026-12-10, RFI `1d6c-4`: `"4) leave off"`): commits made
from Antigravity carry **no attribution line** (`Co-Authored-By:` omitted).
Antigravity's own instructions define no attribution trailer. The
commit-message file pattern (`<scratch>/commit-msg.txt` and `git commit -F`)
lives in the `/scratch` skill.

## Doc Access

- **Antigravity built-in docs**: files at
  `~/.gemini/antigravity/builtin/skills/agy-customizations/SKILL.md` and its
  `docs/` files (`rules.md`, `skills.md`, `hooks.md`, `plugins.md`,
  `mcp_servers.md`, `json_configs.md`). Note that live
  `antigravity.google/docs/` pages can lead the built-in copy (for example,
  Nov 2026 `~/.agents/skills/` discovery).
- **External web docs**: [Shared Context](#shared-context) web docs and
  shared-browser `pageId`.

## Known Gaps and Untested Areas

- **Subagent nesting depth (`>10`)**: `invoke_subagent` (`TypeName: "self"`)
  nesting verified through **depth 10** on macOS (safety cap in probe `f026-1`;
  depths `>10` remain untested, `U`).
- **Skills `"exclude"` bare names and `browser` inheritance**: global rule
  auto-load (7 of 9 candidate paths, live reload with zero restart, `self`,
  `research`, and `run_workflow` `agent(type_name="self")` inheritance, local
  plugin auto-enable), global `~/.gemini/config/hooks.json` auto-load, and
  anchored `"/.agents/skills/<name>"` entries in
  `~/.gemini/config/skills.json` `"exclude"` (canaries `Me7bd-023` /
  `Me7bd-023b`: [Global Skills Discovery](#global-skills-discovery-nov-2026))
  are verified on macOS (`T`). Bare-name `"exclude"` entries,
  `~/.gemini/config/skills/` override behavior, Standalone IDE
  `~/.agents/skills/` wiring, `browser` subagent `<user_rules>` inheritance,
  and Windows `%USERPROFILE%\.gemini\config` paths (including `skills.json`)
  remain untested (`U`). Rule-cap fit: [Shared Context](#shared-context).
- **Windows and Linux platforms**: [Shared Context](#shared-context).
- **Compaction (`/compact`)**: whether Antigravity `/compact` preserves the
  last reply verbatim (as Claude Code #36 does for `/handoff`) is untested
  (`U`).
- **Remaining hook canaries**: live `"enforce"` mode `PreToolUse` `deny` wire
  behavior, `PostToolUse` `overwriteResult`, `run_workflow`/`swarm` firing,
  Windows `hooks.json` (`cmd /c`), and live real-`HOME` Cursor hook canaries
  remain untested (`U`). Detail:
  [Shipped Harness-Agnostic Hook Engine](#shipped-harness-agnostic-hook-engine-1d6c-10)
  and [Shared Context](#shared-context).
- **Scratch catch-up harvesting**: whether `session_catchup.py` (via
  `shared/hooks/dispatch.py`) harvests Antigravity-created
  `<repo>/.scratch/session-<id>/` directories cleanly on the next session start
  is untested (`U`).
- **No `SessionEnd` hook**: [Shared Context](#shared-context). Transcript
  archiving, scratch harvesting, and session-end audits cannot run
  automatically on exit (`D`).

## Verification

### Hook dispatch smoke probe

Isolated `HOME` keeps observe-mode logs off the real `~/.aitools/logs/`.
`"cwd"` is a temp directory outside any git repo. With
`shared/hooks/hooks-manifest.json` v2.0 (Antigravity `standing-order-guard`
defaults to `"observe"`): both clean and violation payloads exit `0` and print
`{"decision":"allow"}` on stdout; the violation payload queues an observe
notice under `<artifactDirectoryPath>/scratch/.pending-context.jsonl` (drained
on the next `PreInvocation`).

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

The isolation probe is a read-only `self` subagent whose report covers, from
the pre-file-read context: `<user_information>` `Conversation ID`,
`<user_rules>` block, available skills list, tool list, and whether any
`~/.claude/*` rules exist in context. Hand-back is `send_message` to the
parent's `Conversation ID`.

## Cross-References

- Tool-ops registry metadata: `/tool-ops` skill
- Delegation practice and Antigravity harness equivalents: `/delegate` skill
  (`shared/skills/delegate/SKILL.md`), `shared/rules/delegation.md`
- Scratch file conventions: `/scratch` skill (`shared/skills/scratch/SKILL.md`),
  `shared/rules/scratch.md`, `reference/scratch-reference.md`
- Prompt-turn checklist: `shared/rules/prompt-turn.md`
- Claude Code operational reference: `reference/tool-ops-claude-code.md`
- Grok Build (`agent` CLI) ops reference: `reference/tool-ops-grok-build.md`
- Google Chrome (`chrome-devtools-mcp`) operational reference:
  `reference/tool-ops-google-chrome.md`
- Antigravity user-scope deployer (Option AGY-Direct; removes the retired
  bootstrap plugin): `scripts/setup-user-antigravity.sh/.ps1`
- Harness-agnostic hooks design: `plans/harness-agnostic-hooks/design.md`
- Hook engine, adapter, registration, and manifest:
  `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/adapters/antigravity.py`,
  `scripts/register-hooks.py`, `shared/hooks/hooks-manifest.json`
