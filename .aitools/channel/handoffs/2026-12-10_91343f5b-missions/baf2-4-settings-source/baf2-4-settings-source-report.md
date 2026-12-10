# baf2-4-settings-source report: what the agent CLI is, which settings file it reads, which sources it loads, when settings apply

**Intent**: **Purpose**: answer, with a source for every claim, what `agent` and `grok`
are on this Mac, which settings file Grok Build (the agent CLI) honours (`config.toml` or
`cli-config.json`), every source it loads into an agent's context and hooks with the
setting that turns each off, and which settings need a new process or a service restart.
**Scope**: macOS arm64 (nobul-mac), Grok Build 2.0.15 [unified]; official docs; read-only
inspection and isolated tests. NOT the Cursor IDE (GB-1). NOT compaction behaviour
(baf2-5). NOT hook firing or matchers (baf2-6). **Audience**: the session commander, then
missions baf2-7-profile-deploy and baf2-8-governance-docs.

v1.1 (2026-12-10T18:27Z): objective 3 checked against 2730-3's final report: env-var forms
scoped to the rules keys, the two project `.mdc` rules lost under GB-7, the relay mirror's
token cost. v1.0 (2026-12-10), mission baf2-4-settings-source (agent 0d1b375b-d9a7-4e31-b1ef-102f65332730,
commanderid 2730), session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2. Built from four delegate
reports in this directory, each verified by me (spot checks listed in "Verification").
Delegate reports hold the full evidence; this report cites them by file and section:

- `2730-1-binaries-report.md` (v1.1): objective 1, and which binary writes which docs set
- `2730-2-config-file-report.md` (v1.0): objective 2
- `2730-3-context-sources-report.md` (v1.0): objective 3 (and GB-7's native-rules inventory)
- `2730-4-reload-report.md` (v1.0): objective 4

Raw evidence is in each delegate's scratch, `/Users/new-jose/repos/aitools/.scratch/session-2730-<n>-<x>/`
(machine-local, not tracked).

## Bottom line

1. **`agent`, `grok` and `cursor-agent` are one product, Grok Build 2.0.15.** All three
   (and `agent-host`, and the `cursor agent` shim) run one X.AI-signed binary,
   `~/.grok/downloads/agent-host-2.0.15-macos-aarch64`. The Cursor CLI 2026.12.09-ee3ce49
   (channel `lab`) switched them itself at 2026-12-10T01:26:17Z. The official docs agree:
   the Cursor CLI doc URLs redirect (HTTP 308) to docs.grok.com, which says "The new Grok
   Build CLI combines the best of the two CLIs, the Grok CLI and the `agent` CLI". GB-1 holds.
2. **Grok Build reads `~/.grok/config.toml` (`$GROK_HOME/config.toml`) and does not read
   `~/.cursor/cli-config.json` at all.** Proven by real turns: a `cli-config.json` model and
   deny rule were ignored, a malformed copy drew no warning. `cli-config.json` is superseded
   (its doc page now redirects to the Grok Build settings reference, which documents only
   `config.toml`), though no page says "deprecated" in words. Jose's guess "config.toml maybe
   is for the old grok" is backwards: `config.toml` is the current file, `cli-config.json`
   was the old Cursor CLI's. aitools today deploys `profile.json` `cursor.cli` to the file
   Grok Build ignores, and nothing manages `config.toml`.
3. **Every context source has its own switch.** Ten `compat.{claude,cursor}.{rules,agents,skills,hooks,mcps}`
   keys turn the Claude and Cursor compatibility sources off one by one (for the rules
   keys, the config key and its `GROK_*_RULES_ENABLED` variable behave identically). `compat.cursor.rules = false` (GB-7) drops
   every `.cursor/rules` file and `.cursorrules` and ends the double load of the user rules,
   and keeps Claude rules, CLAUDE.md files, the `~/.cursor/AGENTS.md` relay mirror
   (`compat.cursor.agents`), skills, hooks and MCP. The native sources (`$GROK_HOME/rules`,
   project `.grok/rules`, `[paths] extra_rule_dirs`, AGENTS.md / Claude.md) have no switch.
4. **On this machine a relaunch is a service restart.** Each `agent` window starts its own
   background daemon, and the daemon stops when the window closes (no leader mode is
   configured). So after a deploy: quit every Grok Build window, check no daemon of the real
   home is left, start a new window; every file is then read fresh. `grok -p` runs always
   start their own daemon. Only under leader mode would some settings
   (`subagents.max_depth`, `features.daemon_feedback_drafts`) need the shared service stopped.

## Objective 1: what `agent` and `grok` are

Objective (verbatim): "Determine what the `agent` command and the `grok` command are on this
machine (paths, symlinks, versions, install method, update channel) and whether they are the
same product, citing official docs and the binaries." (source: Jose, GB-1, "agent cli is now
grok build.  they are synonymous.")

| Name | Resolves to (symlink chain) | `--version` |
|------|-----------------------------|-------------|
| `agent` | `~/.local/bin/agent` -> `~/.grok/bin/agent-host` -> `../downloads/agent-host-2.0.15-macos-aarch64` | `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106) [unified]` |
| `grok` | `~/.local/bin/grok` -> `~/.grok/bin/agent-host` -> same file; also `~/.grok/bin/grok` -> `agent-host` | same |
| `cursor-agent` | `~/.local/bin/cursor-agent` -> `~/.grok/bin/agent-host` -> same file | same |
| `agent-host` | `~/.grok/bin/agent-host` -> same file | same |
| `cursor agent` | `~/.local/bin/cursor` (sh shim) runs `exec "$HOME/.local/bin/agent" "$@"` | same |
| `gork` | not installed (the unified installer skips it while a Cursor switch is active) | a symlink named `gork` behaves as `grok` |

Evidence (2730-1 report, "Per-name identity", "Claims and evidence" 1-6): one inode,
sha256 `07f9aa0b...56ef410`, `codesign`: "Developer ID Application: X.AI Corporation
(5Y6N3AJ54S)", valid. `--help` is byte-identical for every name except the usage line
(`Usage: agent` when called as `agent`, `Usage: grok` otherwise). My own recon (`ls -la`,
`which -a`, `agent-host --version`, 09:41) agrees.

**Install method**: the Cursor CLI's built-in "agent-host switch", not Homebrew, npm or the
Grok installer. `~/.cursor/grok-switch.json` (read by me): `"provider": "cursor-cli"`,
`"state": "active"`, `"switchedAt": "2026-12-10T01:26:17.254Z"`,
`"previous": {"cursorChannel": "lab", "cursorVersion": "2026.12.09-ee3ce49", "agentTarget":
".../cursor-agent/versions/2026.12.09-ee3ce49/cursor-agent", ..., "grokHomeTargets":
{"grok": "../downloads/grok-0.2.51-macos-aarch64"}}`, `"grokHost": {"version": "2.0.15",
"agentHostInstalledByCursor": true, "grokLink": "repointed"}`. Grok's log
`~/.grok/logs/unified.jsonl` records `"install_source":"CursorSwitch"` (2730-1, "Install
method"). What triggered the switch (manual `cursor-agent update --channel grok` or a
feature flag) is unknown.

**Update channel**: build line `unified`; no explicit update channel (`grok inspect --json`
`"updateChannel": null`; `config.toml` `[cli]` holds only `installer = "internal"`); feed
`https://x.ai/cli/unified` whose `latest` is `2.0.15`; `grok about`: "Latest 2.0.15 (up to
date)". The Cursor CLI's channel before the switch was `lab`. Switch back:
`cursor-agent update --channel cursor` (2730-1, "Update channel").

**Official docs** (read with chrome-devtools by 2730-1, 2026-12-10):
- `https://cursor.com/docs/cli/overview` -> `HTTP/2 308` -> `https://docs.grok.com/build/overview`.
- https://docs.grok.com/build/whats-new.md: "The new Grok Build CLI combines the best of the
  two CLIs, the Grok CLI and the `agent` CLI." and, for existing users, "The legacy `agent`
  CLI | `cursor-agent update --channel grok`".
- https://docs.grok.com/build/overview.md: "The Grok Build TUI runs Grok Build in your
  terminal as the `grok` command." Install: `curl -fsSL https://x.ai/cli/unified/install.sh | bash`.

**Other copies on disk, none on PATH** (2730-1, "Other copies on disk"): three Node.js
Cursor CLI builds in `~/.local/share/cursor-agent/versions/` (2026.12.09-ee3ce49 is the
recorded switch-back target); the Cursor IDE extension's own Node Cursor CLI (IDE
territory, untouched); two legacy native Grok CLI binaries (0.2.51 and 0.2.3), which the
session commander moved at 10:01 to `/Users/new-jose/.aitools/backups/grok-legacy-2026-12-10T1801Z/`.

**Verdict**: same product. Assumption A1 (local docs match the installed version): verified
for the docs now on disk (the 2.0.15 set, digest `49daea20f2173f46`), with the caveat in
"Docs sets" below.

## Objective 2: `config.toml` vs `cli-config.json`

Objective (verbatim): "is cli-config.json still supported? it might be deprecated.  idk. or
config.toml maybe is for the old grok? test/verify and check official docs" (source: Jose,
GB-2).

**Answer**: Grok Build reads `$GROK_HOME/config.toml` (default `~/.grok/config.toml`) and
never reads `~/.cursor/cli-config.json`. Evidence (2730-2 report, "Test matrix", "Keys"):

- r1 (daemon route, real turn): `cli-config.json` model `claude-haiku-4-5`, no
  `config.toml` -> turn ran on the built-in default; `turnmodel.log` (read by me):
  `agentHost:turnModel ... {"modelId":"grok-4.7",...}`.
- r2/r3: `config.toml` `[models] default = "claude-haiku-5-5"` -> turn on `claude-haiku-5-5`,
  also when `cli-config.json` names another model.
- r10: `cli-config.json` `permissions.deny ["Shell(touch r10-canary.txt)", ...]` -> the
  denied `touch` ran (`proj-r10/r10-canary.txt` exists; checked by me). r11: the same deny
  in `config.toml` `[permission] deny` -> reply `DENIED`, no `r11-canary.txt` (checked).
- m1/r12: a malformed `cli-config.json` drew no warning and stayed byte-identical; a missing
  one was never created.
- Static: the daemon bundle embeds Cursor's `FileBasedConfigProvider` (the reader of
  `cli-config.json`) but nothing calls it; the Rust binary has 0 hits for the Cursor CLI
  keys (`selectedModel`, `hasChangedDefaultModel`, `approvalMode`, `vimMode`).
- Live: `~/.cursor/cli-config.json` mtime 01:26:14Z, 3 s before the switch, unchanged by
  every Grok Build session since. Its drifted `model` (haiku) never reached a turn: the
  session runs on `config.toml`'s `claude-opus-5-5`.

**Docs**: https://cursor.com/docs/cli/reference/configuration -> 308 ->
https://docs.grok.com/build/settings/reference, which documents only `config.toml`;
https://docs.grok.com/build/settings.md: "Settings are persisted under `~/.grok/config.toml`
... To configure the default home directory, you can set `$GROK_HOME`." `docs.grok.com/llms.txt`
and the local docs have 0 occurrences of `cli-config`. No page says "deprecated" in words.

### Settings files and keys honoured

| File | Key | Honoured by Grok Build | Evidence (route) |
|------|-----|------------------------|------------------|
| `~/.cursor/cli-config.json` | whole file | no, never parsed | m1, r12, static (2730-2 "Keys") |
| `cli-config.json` | `model.modelId`, `selectedModel`, `hasChangedDefaultModel` | no | b, d (shell); r1, r3 (daemon) |
| `cli-config.json` | `permissions.deny` / `allow` | no | r10 (daemon); b, d (shell) |
| `cli-config.json` | `channel`, `approvalMode`, `editor.vimMode` | no (vimMode: static only) | b, d, r10; binary strings |
| `~/.grok/config.toml` | `[models] default` | yes | c, d (shell); r2-r12 (daemon) |
| `config.toml` | `[permission] deny` | yes | c, d (shell); r11 (daemon) |
| `config.toml` | `[permission] allow` | yes (shell); daemon not separable (headless ran commands without approval) | c, d; r4-r9 |
| `config.toml` | `[cli] channel` | yes (updater) | c, d |
| `config.toml` | `[ui] permission_mode` | yes, in the TUI (status line) | 2730-4 B1-B5 |
| `config.toml` | `[compat.*]`, `[paths] extra_rule_dirs` | yes | 2730-3 cases (b)-(d) |
| `config.toml` | `subagents.max_depth`, `features.*` | yes (timing in objective 4) | 2730-4 B6, B7, R2, R3 |
| `config.toml` | `[keys] vim` | unknown (TUI only, not observed) | 2730-2 "Unknown" |
| `~/.grok/managed_config.toml` | `[models]`, `[cli]`, `[permission]` | yes, below `config.toml` | q1, p1 |
| project `.grok/config.toml` | `[models]`, `[cli]` | no (as documented) | p1 |
| project `.grok/config.toml` | `[permission]` | not listed as a source (docs say it should be) | p1, shell only |
| env `GROK_CONFIG` / `GROK_CONFIG_PATH` | allowlisted keys (`models`, `features`, ...) | yes, above `config.toml`; `cli.channel` dropped | p2, p5 |
| env `GROK_DEFAULT_MODEL`, `GROK_UPDATE_CHANNEL` | model, channel | yes, above the overlay / `config.toml` | p3, p4 |

**Precedence, highest first** (2730-2 "Precedence"; docs 05-configuration.md "Precedence"):
1 CLI flags (documented, not tested); 2 `GROK_*` environment variables (tested); 3
`requirements.toml` / MDM (documented, not tested); 4 `GROK_CONFIG` / `GROK_CONFIG_PATH`
overlay, allowlisted keys only (tested); 5 `$GROK_HOME/config.toml` (tested); 6
`managed_config.toml` (tested); 7 built-in defaults (model `grok-4.7` when signed in with
cursor.com). `cli-config.json` is in no tier.

Assumptions: A2 (GROK_HOME relocates all user state) verified, but only together with an
isolated `HOME` and `env -i` (see "Isolation recipe"); A3 (isolated `inspect` works
without auth) verified, turns need `auth.json`; A6 (Grok Build reads `cli-config.json`)
falsified; A7 (`HOME` decides where `~/.claude`, `~/.cursor` are read) verified.

## Objective 3: every source Grok Build loads, and its switch

Objective (verbatim): "Determine every source Grok Build loads into an agent's context and
hooks: rule directories (`~/.claude/rules`, `~/.cursor/rules`, project `.claude/rules`,
`.cursor/rules`), `AGENTS.md` files, skill directories, hook files, memory; and whether the
settings that control those sources (for example the "configurable" Claude and Cursor
compatibility in docs 10-hooks.md "Hook Locations") can turn one off." (source: session
commander, RFI baf2-2, plan F-4, F-5, F-7)

Method (2730-3): isolated `HOME` + `GROK_HOME` under `env -i`, one per case, with copies
of the live rules and of the aitools `Claude.md`, `.claude/rules`, `.cursor/rules`,
`.claude/skills` in a project at `$HOME/repos/proj`, a unique canary string in every file.
Evidence is the canary found in the session's stored first-turn context
(`session.sqlite`, read-only), plus `grok inspect --json`; not the model's own answer.
Daemon route, `claude-haiku-5-5`. The rules keys were also run as their `GROK_*_RULES_ENABLED`
variables (`=0` and `=false`, and both at once): identical results. The env-var forms of
the agents, skills, hooks and mcps keys were not tested. Hooks and MCP sources were
checked with `inspect` only, not in a turn (2730-3 report, "Unknown / not run").

| Source | Kind | Loaded by default | Switch that turns it off | Also turned off by that switch |
|--------|------|-------------------|--------------------------|--------------------------------|
| `~/.claude/rules/*.md` | rule (user) | yes, whole | `compat.claude.rules` / `GROK_CLAUDE_RULES_ENABLED` | project `.claude/rules` |
| project `<dir>/.claude/rules/*.md` | rule (project) | yes, whole; `paths:` frontmatter ignored (F-4) | `compat.claude.rules` | `~/.claude/rules` |
| `~/.claude/CLAUDE.md` | instructions (user) | yes | `compat.claude.agents` | project `.claude/CLAUDE.md` |
| project `.claude/CLAUDE.md` | instructions | yes | `compat.claude.agents` | `~/.claude/CLAUDE.md` |
| `~/.cursor/rules/*.mdc` and `*.md` | rule (user) | yes: `alwaysApply` in full, `globs` or description-only as a description stub (body never loaded, globs never matched), no frontmatter nothing, plain `*.md` whole | `compat.cursor.rules` / `GROK_CURSOR_RULES_ENABLED` | project `.cursor/rules`, `.cursorrules` |
| project `.cursor/rules/*.mdc` and `*.md` | rule (project) | same modes as above; subfolders not read | `compat.cursor.rules` | `~/.cursor/rules`, `.cursorrules` |
| project `.cursorrules` | rule | yes | `compat.cursor.rules` | both `.cursor/rules` dirs |
| `~/.cursor/AGENTS.md` (the 84 KB relay mirror, about 21k tokens in every session and subagent) | instructions (user) | yes | `compat.cursor.agents` | nothing else seen |
| `$GROK_HOME/rules/*.md` (`~/.grok/rules`) | rule (user, native) | yes, whole | none | n/a |
| `$GROK_HOME/AGENTS.md` | instructions (user, native) | yes (undocumented) | none | n/a |
| project `<dir>/.grok/rules/*.md` | rule (project, native) | yes, whole; frontmatter ignored; `*.mdc` not read | none (needs folder trust) | n/a |
| project `AGENTS.md`, `Claude.md`, `CLAUDE.md`, `CLAUDE.local.md` (repo root to cwd) | instructions | yes | none | n/a |
| `[paths] extra_rule_dirs` | rule (user) | only when set: `*.md` directly inside, whole; `~` = `$HOME`; `*.mdc`, `.bak.*`, subfolders not read | remove the key | n/a |
| skills: `~/.claude/skills`, project `.claude/skills` | skill | yes, as an `<available_skills>` block in the main session | `compat.claude.skills` | that vendor's other skill dir |
| skills: `~/.cursor/skills`, project `.cursor/skills` | skill | yes | `compat.cursor.skills` | that vendor's other skill dir |
| skills: `~/.agents/skills`, `.grok/skills`, `$GROK_HOME/skills` | skill (native) | yes | none seen | n/a |
| hooks: `~/.claude/settings.json`, project `.claude` | hook | yes, once the folder is trusted | `compat.claude.hooks` | (tested on inspect; 2730-4 B5 on a turn) |
| hooks: `~/.cursor/hooks.json`, project `.cursor/hooks.json` | hook | yes, once trusted; Cursor's own `preToolUse` entries only with `features.cursor_hook_entries` | `compat.cursor.hooks` | n/a |
| hooks: `~/.grok/hooks`, project `.grok` | hook (native) | yes | none seen | n/a |
| MCP: `~/.claude.json` / `~/.cursor/mcp.json`, project `.cursor/mcp.json` | MCP config | yes | `compat.claude.mcps` / `compat.cursor.mcps` | n/a |
| memory (`[memory_v2]`) | memory instructions and both scope indexes, as user-rule text | yes | `--no-memory` (beats `enabled = true`) | n/a |
| account-level user rule "General questions: answer first, then build" | rule (account) | yes, in every turn; in no file | unknown: survives all ten compat keys | n/a |

Never loaded in any case: `~/AGENTS.md`, `~/CLAUDE.md`, `~/.agents/AGENTS.md`, an
`AGENTS.md` above the repo root, a nested `sub/AGENTS.md` at session start, `.grok/rules/*.mdc`,
`.cursor/rules/<subfolder>/*.mdc`. Observed order in the stored context: the project block
first (`.cursorrules`, AGENTS.md, Claude.md, CLAUDE.local.md, `.claude/CLAUDE.md`,
`.grok/rules`, `.claude/rules`, `.cursor/rules`), then the user block (`$GROK_HOME/AGENTS.md`,
`$GROK_HOME/rules`, `~/.claude/CLAUDE.md`, `~/.claude/rules`, `~/.cursor/AGENTS.md`,
`~/.cursor/rules`, the account rule), then `<available_skills>`. The docs say "Home rules
load first"; on this route they come after the project rules.

Workspace condition: home sources load when the project is inside `$HOME` or beside it,
not when the workspace contains `$HOME` (an isolated HOME under the checkout's `.scratch`).
Jose's `~/repos/*` launches are unaffected; it only matters for tests.

Untrusted folder: an isolated home that has not trusted the checkout gets zero project
instructions and zero project skills (`projectTrusted: false`).

**RFI baf2-2 (rules loaded twice), evidence for the decision**: the five user rules load
twice because the `~/.claude/rules/*.md` copy and the `~/.cursor/rules/*.mdc` fan-out both
load (case (a): "## Prompt-Turn Checklist" appears twice and the fan-out marker
"aitools-fanout: generated" five times in the stored context). `compat.cursor.rules = false`
ends it (checklist once, marker 0; both counts checked by me in
`g3-a-context.txt` and `g3-c-cfg-context.txt`). Side effects: every project
`.cursor/rules/*.mdc` of the aitools checkout is lost too: 13 files, 4 loaded in full
(`cross-platform.mdc`, `cursor-rule-parity.mdc`, `general.mdc`, `smoke-test-pattern.mdc`)
and 9 glob-scoped "Applies to files matching" stubs; the checkout has no `.cursorrules`.
Two of them carry text found in no `.claude/rules` file, so they would vanish from Grok
Build entirely: `cursor-rule-parity.mdc` (the rule-parity reminder) and `general.mdc`
(code style). 2730-3 proposes porting them before the switch is deployed (2730-3 report,
section 4). `compat.claude.rules = false` would end it the other
way, keeping the rules only through the `.mdc` copies, and would drop the 17 project
`.claude/rules`. Jose has since decided GB-7: "turn off cursor rules for now, long term i
want to support agent cli with native cursor rules and not depend on claude code rules".

**GB-7 native rule locations** (docs `12-project-rules.md` of the 2.0.15 set, read
10:00-10:10 from an isolated home's copy, plus tests):

1. Project `<dir>/.grok/rules/*.md`, every dir from the repo root to cwd: whole file,
   frontmatter ignored, `*.mdc` not read; no switch; needs folder trust; survives both
   compat keys off.
2. `$GROK_HOME/rules/*.md` (`~/.grok/rules`): whole, every project, as a user rule; no
   switch. `$GROK_HOME/AGENTS.md` also loads (undocumented).
3. `[paths] extra_rule_dirs`: `*.md` directly inside, whole, no subdirectories, regardless
   of trust and compat keys.
4. AGENTS.md / Claude.md / CLAUDE.md / CLAUDE.local.md at each dir from the repo root to cwd.
5. `.cursor/rules/*.mdc` is not native: all of it is behind `compat.cursor.rules`.

So glob-scoped (stub) loading exists only in `.cursor/rules` `.mdc` under
`compat.cursor.rules`. A native-only harness loads its rules whole from `~/.grok/rules`,
project `.grok/rules` or `extra_rule_dirs`, and cannot scope a rule to files unless it
keeps `compat.cursor.rules` on.

Assumptions: A8 (`inspect` lists everything that loads) falsified: it lists project-scope
instructions and `extra_rule_dirs` but never the home sources, so canary turns were
needed. A9 (`compat.*` keys and their variables switch each source off) verified for all
ten. A10 (`paths:` ignored, `.mdc` `globs` honoured) verified as "`paths:` ignored, whole
file" and corrected: a `globs` `.mdc` loads as a description stub and its globs are never
matched. A11 (`~/.cursor/AGENTS.md` loads through Cursor compatibility) verified; its
switch is `compat.cursor.agents`, not `compat.cursor.rules`.

Plan F-7 note: the live `~/.cursor/hooks.json` does not exist, so the Cursor hooks source
has no file today.

## Objective 4: new process vs service restart

Objective (verbatim): "Report which settings need a new process versus a restart of the
Grok Build background service to apply, from docs and safe tests, without restarting the
live service." (source: Jose, "test/verify that they make it to my cursor settings.json and
that they work on a relaunch of cursor agent binaries")

**Architecture on this machine** (2730-4 "Process architecture", read-only `ps`, rechecked
by me at 10:2x): `agent` (pid 53579, started 08:51:39, Jose's window) -> 53581
`grok-agent-host-supervisor` -> 53582 the daemon, `node ... host-dist/bin/xai-grok-agent-host.cjs
--listen unix:///Users/new-jose/.grok/agent-host/daemon-53579.sock --stop-on-stdin-close
--local-loop ...`. A per-window daemon: `features.shared_daemon` and `cli.use_leader` unset,
remote `leader_mode` null. `grok-agents` (pid 34423) is the Cursor IDE's daemon (out of
scope).

| Setting | Applies on | Evidence (2730-4 "Table") |
|---------|------------|----------------------------|
| anything, live setup (no leader mode) | quitting the window and starting a new one (its daemon is new) | architecture; docs 26-config-reference.md `features.shared_daemon`: "off gives each window a daemon of its own" |
| anything, `grok -p` / `grok agent stdio` | the next run (own daemon every time) | tests c1, a1: "warning: ignoring --leader: ... only works when opening the interactive TUI" |
| hook file contents, `features.cursor_hook_entries`, `compat.claude.hooks`, `ui.permission_mode`, `[models] default` | next session on the same running service (leader mode) | tests B2-B5, B9 |
| a `GROK_*` variable on the client | never reaches a running shared service: a window with another environment runs its own daemon | test b8; docs `features.shared_daemon` |
| `features.daemon_feedback_drafts` | service restart | test B6, confirmed R1; docs "Read when Grok's background service starts" |
| `subagents.max_depth` | service restart (no timing note in the docs) | tests B7, R2, R3 |
| `features.shared_daemon`, `cli.use_leader`, `ui.screen_mode`, keybindings, other "Read at launch" keys | new client process | docs rows; t1, wA2, W3 |
| `features.history_tree`, `idle_root_unload`, `shared_daemon_keep_alive`, `cursor_relay_login`, `auto_mode.classifier_*` | service restart | docs only |
| `toolset.web_search.*`, `toolset.ask_user_question.*` | next session | docs only |
| `session.auto_compact_threshold_percent` | unknown (treat as service restart) | not timed (baf2-5 owns compaction) |

**Safe relaunch procedure for Jose after a deploy** (2730-4 "Safe relaunch procedure"):
1. Let running turns, subagents and workflows finish, or accept losing them (quitting stops
   the window's service).
2. Quit every Grok Build window (`agent` / `grok`) in every terminal.
3. Check that no daemon of the real home is left:
   `ps -axo pid,ppid,command | grep -F 'xai-grok-agent-host.cjs --listen unix:///Users/new-jose/.grok/agent-host/'`
   prints nothing (ignore `grok-agents`, the Cursor IDE's daemon).
4. Start a new window (`agent`); its new daemon reads `~/.grok/config.toml`, hook files,
   rules and skills fresh.
5. Verify: the status line shows the model and permission mode; `/hooks` lists the hooks.

Assumptions: A12 (a new process attaches to the running service) falsified for this
machine; A13 (the docs' "Read when" notes are complete) partly verified, falsified as
complete (`max_depth`); A14 (model, permission mode, compat, hooks apply to a new session
without a restart) verified, the compaction threshold unverified.

Jose's "make it to my cursor settings.json": the settings file for Grok Build is
`~/.grok/config.toml` (objective 2); a change there reaches a new window after the relaunch
above.

## Docs sets: what rewrote `~/.grok/docs` at 09:49 and 09:52

Every Grok Build home holds a copy of the user guide that the binary writes on launch
(2730-1 "Docs sets", reproduced in isolated homes, `iso-seq.txt`):
- 2.0.15 writes its 29-file set (`10-hooks.md` 127,128 bytes, `26-config-reference.md`
  141,200) on app commands (`inspect`, `about`, `-p`), not on `--version` or `--help`.
- The legacy native 0.2.51 writes 22 files, 0.2.3 writes 21, on any launch, even `--version`.
  0.2.51 then 0.2.3 in one home leaves 22 files with `10-hooks.md` at 11,741 bytes: the
  09:49 state.
- The 09:49 rewrite was 2730-1's real-HOME `--version` runs of the two legacy binaries
  (09:49:39-40); the 09:52:23 restore was its real-HOME `grok about` (2.0.15). My brief had
  allowed real-HOME `--version`/`--help`/`about` calls (see my AAR, deviation).
- The live `~/.grok/docs` now holds the 2.0.15 set, the right one for the installed build.
  Doc quotes in the delegate reports carry their read times.

## Isolation recipe (for baf2-7, baf2-8 and later tests)

From 2730-2 "Isolation recipe" (verified by 2730-2, 2730-3, 2730-4):

```bash
S=/Users/new-jose/repos/aitools/.scratch/session-<you>
H=$S/home-<x>; P=$S/proj-<x>
mkdir -p "$H/.grok" "$P" "$S/tmp-<x>"
git init -q "$P"
cp /Users/new-jose/.grok/auth.json "$H/.grok/auth.json"; chmod 600 "$H/.grok/auth.json"   # only for a model turn
cd "$P"
env -i HOME="$H" GROK_HOME="$H/.grok" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  USER=new-jose LOGNAME=new-jose SHELL=/bin/zsh TERM=dumb TMPDIR="$S/tmp-<x>/" \
  /Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64 \
  inspect --json --leader-socket "$H/leader-test.sock"
```

- `env -i` is required: a shell inside a Grok Build session inherits about 25-27 `GROK_*` /
  `CURSOR_*` variables, including `GROK_HOST_SERVER_REMOTE_SETTINGS_FILE`, which points
  into the live `~/.grok`.
- Put the project inside the isolated `HOME` when home sources matter (objective 3).
- Any grok-family invocation writes its home (docs at least): never run one with the real
  home (session commander's standing order, 09:54).
- Each isolated home unpacks a ~350 MB runtime.

## Observations for later missions

1. INCIDENT (harness vs GB-1), owner baf2-7/baf2-8: `scripts/setup-user-cursor.sh` step 2b
   relinks `~/.local/bin/agent` to `cursor-agent` whenever its link text differs (line 179,
   `ln -sfn cursor-agent "$LOCAL_BIN/agent"`; checked by me), and step 2 runs
   `curl https://cursor.com/install -fsS | bash` when `agent` is missing (line 153), which
   now installs the Node Cursor CLI and relinks `agent` and `cursor-agent` to it, undoing
   the switch.
2. INCIDENT, owner baf2-7: `setup-user-cursor` deploys `profile.json` `cursor.cli` (model,
   vimMode, permissions) to `~/.cursor/cli-config.json`, which Grok Build ignores; nothing
   manages `~/.grok/config.toml`.
3. INCIDENT, owner baf2-8: the tool registry's `cursor-agent-cli` entry points at a URL that
   now redirects, installs with the legacy installer, and the registry has no Grok Build
   entry; `reference/tool-ops-cursor.md` still describes `agent` as the Node bundle.
4. Headless `grok -p` ran writes with no approval prompt (2730-2 r9), and the TUI under
   `ui.permission_mode = "ask"` ran `touch` with no approval card (2730-4 B5), against the
   docs' `ask` default. Allow rules cannot be tested headless; deny rules can.
5. A project `.grok/config.toml` `[permission]` section was not listed as a permission
   source (2730-2 p1), though the docs say it contributes.
6. The Claude `UserPromptSubmit` hook also fires for `Task` subagent sessions (2730-4): for
   baf2-6.
7. A switch-back (`cursor-agent update --channel cursor`) would relink `~/.grok/bin/grok` to
   the recorded `../downloads/grok-0.2.51-macos-aarch64`, which has been moved (code read,
   not tested); the move's README records the new location.
8. baf2-5's isolated runs used plain `env HOME=... GROK_HOME=...` and so inherited the live
   session's `GROK_*` variables (told to the session commander at 10:06).

## Unknown

- What triggered the Cursor CLI's switch to Grok Build (manual or a feature flag).
- Which path `grok update` takes under the Cursor switch (not run).
- Whether `grok worker` (the bundled Cursor worker) reads `cli-config.json`.
- TUI-only `config.toml` keys (`[keys] vim`) in a session; the CLI-flag and
  `requirements.toml` tiers (documented, not tested).
- The timing of `session.auto_compact_threshold_percent` (new session or service restart).
- The source and switch of the account-level user rule "General questions: answer first,
  then build".
- Whether a nested `sub/AGENTS.md` loads when the agent reads files there (docs say yes;
  not tested).
- The native (shell) route: every turn-level result here covers the daemon route only.
- Windows and Linux: everything here is macOS arm64.

## Verification (by baf2-4)

- 2730-1: read the report in full; re-read `~/.cursor/grok-switch.json` (matches verbatim);
  `setup-user-cursor.sh` lines 153 and 179 (match); `iso-seq.txt` step 3 (22 files,
  `10-hooks.md` 11741).
- 2730-2: read the report in full; `out-r1/turnmodel.log` (`grok-4.7`); `proj-r10/r10-canary.txt`
  present and no `r11-canary.txt` (Glob).
- 2730-3: interim and group results received by message and cross-checked against each
  other (the inspect-only interim was corrected by the canary runs); final report read
  (sections 1-9); counts of "## Prompt-Turn Checklist" (2 vs 1) and of the fan-out marker
  (5 vs 0) in `g3-a-context.txt` and `g3-c-cfg-context.txt` (Grep).
- 2730-4: read the bottom line, table and relaunch procedure; `ps -o pid,lstart` of
  53579/53581/53582: still started 08:51:39-40, so the live service was never restarted.
