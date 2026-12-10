# 2730-3-context-sources report v1.0: what Grok Build loads into context and hooks, and the switch for each

**Intent**: **Purpose**: a sourced, test-proven table of every source Grok Build loads into an
agent's context and hooks, with the setting that turns each off and its side effects.
**Scope**: this Mac; grok 2.0.15 [unified]; local docs written by that binary; isolated
HOME + GROK_HOME + project fixtures. NOT the Cursor IDE. NOT hook firing or matchers (baf2-6).
NOT compaction (baf2-5). NOT changing live files. **Audience**: baf2-4-settings-source, then the
session commander (RFI baf2-2), missions baf2-7 and baf2-8.

v1.0, 2026-12-10, agent 2730-3-context-sources (delegated by baf2-4-settings-source, session
91343f5b-12d7-4e87-aad4-8b9cb7b2baf2). Scratch with every script, fixture and raw result:
`/Users/new-jose/repos/aitools/.scratch/session-2730-3-ctx/` (written `<S>` below).

## 1. Answers first

- **Rules loaded twice (RFI baf2-2)**: `compat.cursor.rules = false` (or
  `GROK_CURSOR_RULES_ENABLED=0` / `=false`; identical results) stops every `~/.cursor/rules` file,
  ending the double load. Its side effects: it also drops every project `.cursor/rules` file and
  `.cursorrules`. It does NOT drop `~/.cursor/AGENTS.md`, skills, hooks or MCP servers (section 4).
- **Every compat cell works as documented** on the turn path (rules, agents, skills) and in
  `inspect` (hooks, mcps). The config key and the env var behave the same (tested for rules).
- **Native sources that survive with every Claude and Cursor compat cell off**: `$GROK_HOME/rules/*.md`,
  `$GROK_HOME/AGENTS.md`, project `<dir>/.grok/rules/*.md`, `[paths] extra_rule_dirs` (`*.md`), the
  top-level `AGENTS.md` / `Agents.md` / `AGENT.md` / `Claude.md` / `CLAUDE.md` / `CLAUDE.local.md`
  files from repo root to cwd, `.agents/skills`, `.grok/skills`, `$GROK_HOME/skills`, `.grok/hooks`,
  `$GROK_HOME/hooks` (g3-all-compat-off; bundled skills have no compat cell per docs 08, not
  checked in that run).
- **The relay mirror `~/.cursor/AGENTS.md`** loads through `compat.cursor.agents`, not `rules`;
  `compat.cursor.agents = false` drops it and nothing else in the fixture (A11).
- **Condition found by test, not in the docs**: home sources (everything under `~/.claude`,
  `~/.cursor`, `$GROK_HOME/rules`, `$GROK_HOME/AGENTS.md`) load when the workspace is inside or
  beside `$HOME`, and do not load when the workspace contains `$HOME` (section 7, observation O1).

## 2. Method

- Isolation (every result this report relies on; earlier runs without it are listed in section 9): `env -i HOME=<iso> GROK_HOME=<iso>/.grok
  PATH=/usr/bin:/bin:/usr/sbin:/sbin USER=new-jose LOGNAME=new-jose SHELL=/bin/zsh TERM=dumb
  TMPDIR=<iso tmp>` plus only the case's own variable, `perl -e 'alarm ...'` timeout, binary
  `/Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64`, `--leader-socket
  <iso>/leader-test.sock` (recipe of 2730-2, `2730-2-config-file-report.md` "Isolation recipe").
  Script `<S>/g3.sh <case>`; `auth.json` copied (chmod 600) into each isolated `.grok` only.
- Fixture per case (fresh): isolated HOME with COPIES of the live `~/.claude/rules`,
  `~/.cursor/rules`, `~/.claude/CLAUDE.md`, `~/.cursor/AGENTS.md`, plus a unique canary in every
  home location; a project `$HOME/repos/proj` (own `git init`, trusted in the isolated
  `trusted_folders.toml`) holding COPIES of aitools `Claude.md`, `.claude/rules`, `.cursor/rules`,
  `.claude/skills`, plus canaries in every project location the docs name (list: `<S>/canaries.py`).
- Evidence per case: `inspect --json` (`<S>/g3-<case>.json`) and one headless turn (`grok -p`,
  model `claude-haiku-5-5`, `--no-memory` unless the case is about memory, `--max-turns 3`, tools
  disallowed). The proof that a source reached the model is its canary string in the turn's stored
  first-turn context (`<iso>/.grok/agent-host/sessions/<id>/session.sqlite`, read read-only by
  `<S>/canaries.py`, `<S>/matrix.py`, `<S>/sysprompt.py`), not the model's own answer.
- Safety: `git -C /Users/new-jose/repos/aitools status --porcelain` was captured before and after
  every run, and the diff was empty every time; no `/Users/new-jose/repos/aitools/.grok` appeared.
  No process was left running against any isolated home (`ps` check, 10:2x local).
- Docs: `<S>/gh-bare/docs/user-guide/` (29-file set written by 2.0.15 at 09:59 local on the first
  isolated run; read 10:00-10:20 local). Cited as `docs NN-file.md "section"`.
- Route: every turn ran on the daemon route (the session lives in `agent-host/sessions/*/session.sqlite`,
  the Cursor agent-host store; baf2-5 recon R3). `inspect` is the CLI's own discovery report; where
  it and the turn disagree, the turn wins (A8). The native / shell route was not tested.

## 3. Source table

"Default" = loaded with every switch at default, workspace inside `$HOME`, folder trusted (g3-a).
Canary IDs are the strings in `<S>/canaries.py`. Every row's turn evidence is on the daemon route.

| Source path | Kind | Loaded by default? | Switch that turns it off | What else that switch turns off | Evidence |
|---|---|---|---|---|---|
| `~/.claude/rules/*.md` | rule (user rule) | yes, whole; frontmatter ignored | `compat.claude.rules = false`; `GROK_CLAUDE_RULES_ENABLED=0` | project `<dir>/.claude/rules/*.md` | HCLR in g3-a, absent in g3-b-cfg, g3-b-env0; docs 12-project-rules.md "Rules Directories" |
| `<dir>/.claude/rules/*.md`, repo root to cwd | rule (workspace) | yes, whole, `paths:` ignored | same as above | `~/.claude/rules` | PCLR, PPATH (rule with `paths:` loads whole) |
| `~/.cursor/rules/*.mdc` | rule (user) | yes: `alwaysApply: true` full text; `globs` or description-only: description + globs + path stub, body not loaded; no frontmatter: nothing | `compat.cursor.rules = false`; `GROK_CURSOR_RULES_ENABLED=0` or `=false` | project `.cursor/rules` (`.mdc` and `.md`), `.cursorrules`, `~/.cursor/rules/*.md` | HCUR-AA, HCUR-GLD present, HCUR-GLB (body) absent; all absent in g3-c-cfg, g3-c-env0, g3-c-envfalse; docs 12 (`.mdc` frontmatter table) |
| `~/.cursor/rules/*.md` | rule (user) | yes, whole | `compat.cursor.rules` | as above | HCUR-MD |
| `<dir>/.cursor/rules/*.mdc` | rule (workspace) | yes, by frontmatter as above (globs never matched) | `compat.cursor.rules` | home cursor rules, `.cursorrules` | PCUR-AA (full), PCUR-GLD / PCUR-DSC (stub), PCUR-GLB / PCUR-DSB (bodies) absent, PCUR-NON (no frontmatter) absent |
| `<dir>/.cursor/rules/*.md` | rule (workspace) | yes, whole | `compat.cursor.rules` | as above | PCUR-MD |
| `<dir>/.cursor/rules/<subfolder>/*.mdc` | rule | no (never read) | n/a | n/a | PCUR-SUB absent in every case; docs 12 |
| `.cursorrules` at repo root | rule (workspace) | yes | `compat.cursor.rules` | all cursor rules | PCRS; docs 12 "With compat.cursor.rules on ..." |
| `$GROK_HOME/rules/*.md` | rule (user) | yes, whole | none found (no compat cell; survives all ten cells off) | n/a | GHR in every case incl. g3-all-compat-off; docs 12 home table "Always scanned" |
| `<dir>/.grok/rules/*.md` | rule (workspace) | yes, whole (folder trust required) | none except folder trust | n/a | PGR in every trusted case; absent in g3-untrusted |
| `.grok/rules/*.mdc` (and `*.mdc` outside `.cursor/rules`) | rule | no | n/a | n/a | PGRM absent; XRDM absent; docs 12 |
| `[paths] extra_rule_dirs` entries, `*.md` | rule (user, inspect scope `global`) | only when configured; `~` = `$HOME` | remove the key | n/a | XRD in g3-d, path under the isolated HOME; docs 12, 26-config-reference.md `paths.extra_rule_dirs` |
| `$GROK_HOME/AGENTS.md` | instructions (user) | yes | none found | n/a | GHAG in every case incl. all-compat-off; not named in docs 12 |
| `~/.claude/CLAUDE.md` (named files in `~/.claude/`) | instructions (user) | yes | `compat.claude.agents = false` (env `GROK_CLAUDE_AGENTS_ENABLED` per docs, env form not tested) | project `<dir>/.claude/CLAUDE*.md` | HCLMD, PDCL absent in g3-claude-agents-off; present in g3-b-cfg (agents independent of rules) |
| `<dir>/.claude/CLAUDE.md` | instructions (workspace) | yes | `compat.claude.agents = false` | `~/.claude` named files | PDCL |
| `~/.cursor/AGENTS.md` (live: the 84,498-byte relay mirror) | instructions (user) | yes | `compat.cursor.agents = false` (env `GROK_CURSOR_AGENTS_ENABLED` per docs, not tested) | other named files in `~/.cursor/`; per docs also Cursor agent definitions (not tested) | HCUAG absent only in g3-cursor-agents-off and all-compat-off; docs 12 "Supported File Names", 05-configuration.md "Harness compatibility" |
| `AGENTS.md` / `Agents.md` / `AGENT.md` / `Claude.md` / `CLAUDE.md` / `CLAUDE.local.md` in each dir from repo root to cwd | instructions (workspace) | yes (folder trust required) | none except folder trust | n/a | PAG, PCLMD, PCLL in every trusted case incl. all-compat-off; absent in g3-untrusted |
| `~/AGENTS.md`, `~/CLAUDE.md`, `~/.agents/AGENTS.md`, an `AGENTS.md` above the repo root | instructions | no | n/a | n/a | HAG, HHCL, HAGS, ANC absent in every case |
| nested `<repo>/sub/AGENTS.md` (cwd = repo root) | instructions | not at session start | n/a | n/a | PSUB absent; docs 12 "Auto-Loading Behavior" (read when the agent works there; not tested) |
| Cursor-account user rule ("General questions: answer first, then build") | rule (user) | yes, in every turn | unknown | unknown | present in every case incl. all-compat-off; in no fixture file; undocumented |
| `~/.claude/skills`, `<dir>/.claude/skills` (and `commands/`) | skill | yes, in `<available_skills>` | `compat.claude.skills = false` | both Claude skill dirs; not Claude plugins (docs 08-skills.md) | SKCL, SKPC absent in g3-claude-skills-off |
| `~/.cursor/skills`, `<dir>/.cursor/skills` | skill | yes | `compat.cursor.skills = false` | both Cursor skill dirs | SKCU, SKPU absent in g3-cursor-skills-off |
| `~/.agents/skills`, `<dir>/.agents/skills` | skill | yes | no compat cell; `[skills] ignore` / `disabled` | n/a | SKAG, SKPA in every case |
| `$GROK_HOME/skills`, `<dir>/.grok/skills` | skill | yes (project dir needs trust) | `[skills] ignore` (path) or `disabled` (name) | n/a | SKGH, SKPG; g3-ign: an ignored path and a disabled name both absent from the turn (inspect: ignored hidden, disabled listed `[disabled]`) |
| `$GROK_HOME/bundled/skills` | skill | yes (listed in the turn's skills) | `[skills] disabled` per name (docs) | n/a | g2 turn skill lists; docs 08 "Bundled and Plugin Skills" |
| `~/.claude/settings.json`, `<dir>/.claude/settings.json` hooks | hook | listed by inspect | `compat.claude.hooks = false` | both Claude hook files | inspect g3-claude-hooks-off (`compatibilityStatus: disabled`); turn-level load not tested (baf2-6) |
| `~/.cursor/hooks.json`, `<dir>/.cursor/hooks.json` | hook | listed | `compat.cursor.hooks = false` | both Cursor hook files | inspect g3-cursor-hooks-off; live `~/.cursor/hooks.json` does not exist |
| `$GROK_HOME/hooks/*.json`, `<dir>/.grok/hooks/*.json` | hook | listed (project needs trust) | no compat cell; docs: `/hooks` per-hook disable, `~/.grok/disabled-hooks`, `allow_managed_hooks_only` (not tested) | n/a | inspect every case; project ones absent in g3-untrusted; docs 10-hooks.md "Hook Locations" |
| `~/.claude.json` MCP | MCP | listed | `compat.claude.mcps = false` | n/a | inspect g3-claude-mcps-off |
| `~/.cursor/mcp.json`, `<cwd>/.cursor/mcp.json` | MCP | listed | `compat.cursor.mcps = false` | both | inspect g3-cursor-mcps-off |
| memory (instructions + generated `MEMORY.md` index of global and workspace scope) | memory | off unless enabled (docs default false) | `--no-memory`, `GROK_MEMORY=0`, `[memory_v2] enabled = false` | n/a | g3-mem-on: memory text + both indexes present; g3-mem-on-flag (`--no-memory` + enabled key): absent; a topic file's text is not injected; docs 13-memory.md "Priority order" |

## 4. RFI baf2-2 (rules loaded twice): the evidence

The double load is the five full-text `.mdc` copies in `~/.cursor/rules` (inspect `sizeBytes`: delegation 9,153,
prompt-turn 16,670, scratch 3,830, tool-ops 1,482, web-sources 2,460 = 33,595 bytes, about 8.4k
tokens by inspect's `approxTokens`; the live files are 25-30 bytes larger each, `ls -la`) plus two stubs (tool-evaluation, tool-lifecycle), next to the
`~/.claude/rules/*.md` originals. Reproduced: "Prompt-Turn Checklist" appears twice in g3-a.

| Option | Stops the double load? | Also turns off | Keeps |
|---|---|---|---|
| A. `compat.cursor.rules = false` in `~/.grok/config.toml` (or `GROK_CURSOR_RULES_ENABLED=0`) | yes (g3-c-*: fan-out marker 0, checklist once) | every project `.cursor/rules` file and `.cursorrules`. In aitools: 13 `.mdc` files, 4 of them full text (cross-platform.mdc 5,978 bytes, cursor-rule-parity.mdc, general.mdc, smoke-test-pattern.mdc) and 9 stubs; `.cursorrules` does not exist there | `~/.claude/rules`, all CLAUDE.md / AGENTS.md files incl. the relay mirror, all skills, hooks, MCP |
| B. `compat.claude.rules = false` | yes (the `.mdc` copies stay) | every project `.claude/rules` file: all 17 aitools rules, incl. `hook-lifecycle.md` etc. | everything else |
| C. B plus `[paths] extra_rule_dirs = ["~/.aitools/rules"]` | yes | the 17 aitools project rules (still lost) | the 7 user rules come back once, from `~/.aitools/rules` (`*.md` only) |
| D. Stop writing the fan-out (`setup-user-cursor` step 4) | yes | the Cursor IDE's user rules (out of scope, GB-1) | all Grok Build sources |

`compat.*` lives in Grok's `config.toml` and does not touch the Cursor IDE, which reads
`~/.cursor/rules` itself (`reference/tool-ops-cursor.md` "Loading behaviour"). Jose's GB-7 ("turn
off cursor rules for now ...") is option A. Content the aitools project loses with A that is not
in a `.claude/rules` file: `cursor-rule-parity.mdc` (the parity reminder) and `general.mdc` (code
style; partly repeated in the user CLAUDE.md). The other two full-text `.mdc` files condense
`.claude/rules` files that still load. Live state: `~/.grok/config.toml` sets no `compat`,
`paths`, `skills` or memory key (Grep, read-only), so every cell is on today.

## 5. Native rule locations (GB-7 long-term goal)

| Location | Load mode | Files read | Frontmatter | Order | Switch | Evidence |
|---|---|---|---|---|---|---|
| `<dir>/.grok/rules/`, each dir repo root to cwd | whole, every session | `*.md` only (`*.mdc` not read) | ignored | workspace block, after the top-level instruction files, before `.claude/rules`; alphabetical in a dir (docs) | folder trust only | PGR, PGRM; docs 12 "Rules Directories" |
| `$GROK_HOME/rules/` (default `~/.grok/rules`) | whole, every project, as a user rule | `*.md` only (docs) | ignored | first in the user block | none | GHR; docs 12 home table |
| `[paths] extra_rule_dirs` | whole, every project, as a user rule, regardless of trust, `.gitignore`, compat (docs) | `*.md` directly inside (`*.mdc` not read; no subdirs) | ignored | after the other home rules (docs) | the key | XRD, XRDM; docs 12 |
| `AGENTS.md` (`Agents.md`, `AGENT.md`) in each dir repo root to cwd | whole | those names | none | deeper later | folder trust only | PAG; docs 12 "How Discovery Works" |
| `$GROK_HOME/AGENTS.md` | whole, as a user rule | that name | none | before `$GROK_HOME/rules` | none | GHAG (undocumented) |
| `.cursor/rules/*.mdc` (project and home) | `alwaysApply`: full; `globs` / description: stub with path, model told to read it, globs not matched; none: nothing | `*.mdc` (and `*.md`) directly inside | honoured as above | last in each block | `compat.cursor.rules` (not native) | PCUR-*, HCUR-*; docs 12 |

Measured order of the stored first-turn context (g3-a, `<S>/order.py`): a workspace block first
(`.cursorrules`, `AGENTS.md`, `Claude.md`, `CLAUDE.local.md`, `.claude/CLAUDE.md`, `.grok/rules`,
`.claude/rules`, `.cursor/rules`), then a user block (`$GROK_HOME/AGENTS.md`, `$GROK_HOME/rules`,
`~/.claude/CLAUDE.md`, `~/.claude/rules`, `~/.cursor/AGENTS.md`, `~/.cursor/rules`, the account
rule), then `<available_skills>`. Docs 12 "How Discovery Works" says home rules load first; on the
daemon route they come after the project rules.

Consequence for a native-only plan: Grok Build has no native glob-scoped rule. Only `.cursor/rules`
`.mdc` files load as stubs, and they sit behind `compat.cursor.rules`. Native rules
(`.grok/rules`, `$GROK_HOME/rules`, `extra_rule_dirs`) always load whole.

## 6. Assumptions A8-A11: end states

- **A8** (`inspect --json` lists everything that loads): **falsified in part.** With the workspace
  inside or beside `$HOME`, inspect and the turn agree on every rule, instruction and skill canary.
  But: (1) with the workspace containing `$HOME` (cwd = the real aitools checkout, isolated HOME
  under its `.scratch`), inspect lists the home `.claude` / `.cursor` / `.agents` skills while the
  turn's skills list has only `$GROK_HOME/skills` (g3-a-real; same in the non-`env -i` g2-a);
  (2) inspect lists switched-off entries too, tagged `compatibilityStatus: "disabled"`;
  (3) inspect shows neither the account rule nor memory. Hooks and MCP were checked in inspect only.
- **A9** (`compat.*` keys and env vars switch off each source): **verified** for rules (config,
  `=0`, `=false`, both vendors), agents, skills (config, turn), hooks, mcps (config, inspect).
  Env forms of agents / skills / hooks / mcps: documented, not tested.
- **A10** (`paths:` ignored, `.mdc` `globs` honoured): **`paths:` ignored: verified** (PPATH loads
  whole); no setting changes it (docs 12: "A `*.md` rule loads whole whatever its frontmatter
  says"). **"globs honoured": falsified as worded**: a `globs` rule loads as a stub (description,
  globs, path) and its body never loads; globs are not matched (docs 12: "globs aren't matched
  against the files you edit"). Only `compat.cursor.rules` changes it (off: nothing loads).
- **A11** (`~/.cursor/AGENTS.md` loads because Cursor compatibility scans `~/.cursor/`):
  **verified**; the switch is `compat.cursor.agents = false` (g3-cursor-agents-off), and
  `compat.cursor.rules` does not touch it.

## 7. Observations

- **O1. Home sources skip when the workspace contains `$HOME`.** cwd = `/Users/new-jose/repos/aitools`
  with HOME under its `.scratch`: no `~/.claude`, `~/.cursor` or `$GROK_HOME/rules` content, with or
  without `env -i` (g3-a-real, g3-c-cfg-real, g2-a). Project beside HOME (g3-a-outside) or inside
  it (g3-a): all load. Cause unknown. It only matters when grok starts in a directory above the
  user's home, or in test layouts like this one; tests of home sources must keep the project out of
  the tree that contains the isolated HOME.
- **O2.** Folder trust gates every project source: untrusted, no project instruction, rule, skill or
  hook file loads; home sources still load (g3-untrusted). inspect still lists the project
  `.cursor/mcp.json` server there; whether it starts is unknown.
- **O3.** `$GROK_HOME/AGENTS.md` loads (undocumented). `~/AGENTS.md` does not.
- **O4.** `reference/tool-ops-cursor.md` "Known gaps" says `~/.cursor/AGENTS.md` is not read by the
  Cursor rules loader. That holds for Cursor's own loader; Grok Build reads it through
  `compat.cursor.agents`. Input for baf2-8.
- **O5.** Plan F-7 names `~/.cursor/hooks.json`; the live file does not exist (`ls`, 10:01 local).
- **O6.** The main session's first-turn context carries an `<available_skills>` list (every turn
  here). Plan F-3 (no skills list) is about subagents; subagent context was not retested.

## 8. Unknown / not run

- The switch for the account-level user rule, and its origin (likely Cursor-account User Rules
  delivered with the login; unverified).
- Whether the hooks and MCP servers inspect lists are loaded by a daemon-route turn (hook firing is
  baf2-6's scope).
- Env-var forms of the agents, skills, hooks and mcps cells; the codex cells; Claude plugins
  (`~/.claude/plugins`); `[skills] paths`; server-synced skills; `.grok/agents` and `.claude/agents`;
  `commands/` dirs other than aitools' `pre-update.md`; `--rules` and `--system-prompt-override`.
- Nested `AGENTS.md` on-demand loading; what subagents receive under each switch.
- The native / shell route; Windows and Linux.
- docs.grok.com was not read; the local docs written by the installed 2.0.15 binary were used.
- Why O1 happens.

## 9. Runs

All `env -i` (the basis of this report): g3-a, g3-c-cfg, g3-c-env0, g3-c-envfalse, g3-b-cfg,
g3-b-env0, g3-d, g3-both, g3-a-outside, g3-a-real, g3-c-cfg-real, g3-claude-agents-off,
g3-cursor-agents-off, g3-claude-skills-off, g3-cursor-skills-off, g3-all-compat-off,
g3-all-env-off, g3-ign, g3-mem-on, g3-mem-on-flag, g3-untrusted (turn + inspect each);
g3-claude-hooks-off, g3-cursor-hooks-off, g3-claude-mcps-off, g3-cursor-mcps-off (inspect only).
Not `env -i` (before the parent's order at 10:07; superseded, kept for the record; where
comparable they gave the same results): s0 (bare inspect), g1-* (9 inspect cases, cwd = real
checkout), g2-a, g2-c-cfg, g2-a-inhome (turns). 24 model turns in total (21 g3, 3 g2).
