# Tool ops: Grok Build (the agent CLI)

## Intent

### Purpose

Hold the operational knowledge about Grok Build (the agent CLI) that the
harness depends on — binaries, settings, docs sets, isolated testing, relaunch
timing, context sources, subagents, compaction, sessions, memory, hooks, and
verification — while preserving pre-rename Cursor IDE sections labeled by
product.

### Scope

Grok Build operational behavior (`2.0.15` verified baseline plus `2.0.31`
verified deltas) and the preserved Cursor IDE sections already in this file.
Excludes new Cursor IDE work (commander, GB-1), install commands and platform
versions (`/tool-registry` skill), structured ops metadata (`/tool-ops` skill,
key `grok-build`), and project rule parity (`reference/cursor-practices.md`).

### Audience

Agents running in, testing, or delegating to Grok Build, and maintainers
updating `setup-user-cursor`, harness rules fan-out, `~/.cursor/` or
`~/.grok/` configs, or `.cursorignore`.

v2.10 (2026-12-30, mission `M69a8-004-author-tool-ops`): migrates Intent to
heading shape, wraps long prose lines to 80 columns, removes cross-file
sentence duplication, and adds the verified `2.0.31` delta (`[features]
cursor_hook_entries = false` default, permanent non-compat Claude permission
and plugin leaks, native `~/.agents/{skills,commands}/`, and managed fleet
`[compat.cursor]` false defaults) while preserving `2.0.15` provenance labels.
v2.9 (2026-12-11, mission `9e9b-5-toolops-grok`): updates all hook references
post-PR #227 (`v0.97.0`, manifest v2.0) from legacy `shared/hooks/` shell
scripts to `shared/hooks/dispatch.py` and
`shared/hooks/ait_hooks/hooks/<module>.py` (keeping
`shared/hooks/legacy/workflow-delegation-guard.sh` for `Workflow|Execute`),
notes retired `failure-mode-identity-stop` / `failure-mode-verify-stop`,
documents native `~/.cursor/hooks.json` registration
(`shared/hooks/ait_hooks/adapters/cursor.py` +
`shared/hooks/ait_hooks/dedup.py`, `Q-HAK-3`, live real-`HOME` Cursor canary
pending commander execution) and `shared/hooks/ait_hooks/adapters/` for future
Tier-2 adapters, and removes stale pre-R-8 rule-source text under "Harness
deployment".
v2.8 (2026-12-11, mission `1d6c-22-w1-1-tool-ops`): adds top-of-file Quick Tool
Mapping with the actual-tool-list safeguard, updates now-merged PR #205
(`v0.79.0`) and PR #211 (`v0.80.0`) status notes throughout, and adds sibling
Cross-References (including `reference/tool-ops-antigravity.md`).
v2.7 (2026-12-10, remediation 1d6c-17-fix-pr210 after independent review
1d6c-14-review-pr210): fixes B1 (Grok Build JSONL lacks top-level `"type"`,
so `read-session.py` returns no exchanges; search with `jq`/Python/Perl
instead), B2 (removes `SessionStart` from the unregistered `hookChannels`
table and moves its event facts into "SessionStart scripts"), B3 parity in
"Hooks in Grok Build" (`glossary-skill-guard` already reads `path` for Grep
on main; only Read `target_file` is silent), and surgical refinements
(NB1–NB5: MCP compat switches, workspace inside-or-beside `$HOME`, narrow
compaction key note, `<project>/.agents/skills` and
`$GROK_HOME/bundled/skills`, `realpath`, `5929-2` caveats, Grep
`output_mode`).
v2.6 (2026-12-10, review baf2-11-5-review of PR #210): the relaunch
table's hosted-model cell names claude-haiku-5-5 as the measurement.
The same claim for claude-opus-5-5 is inferred (F-13), not stated as
measured.
v2.5 (2026-12-10, mission 69eb-12-t4, review 69eb-14-r4): a
delegate reads its parent's transcript from the root-session path;
project paths are not cited as repo files; the hosted-model inference,
the 101-255 clamp, plain `.md` cursor rules, the untested Glob matcher
and which skill directory was measured in the block are stated.
v2.4 (2026-12-10, mission 69eb-12-t4): sections "Context sources and
switches", "Subagents", "Compaction and pruning", "Sessions and
transcripts", "Memory (memory-v2)", "Hooks in Grok Build" and
"Account-level rule".
v2.3 (2026-12-10, mission 69eb-8-t3): the relaunch section's daemon
socket path and `ps` check use `$HOME`, not this Mac's home directory.
v2.2 (2026-12-10, mission 69eb-8-t3, review 69eb-9-r3): the isolation
recipe uses no machine paths or pinned version; the `GROK_*` row of the
relaunch table records that one variable did join a shared service.
v2.1 (2026-12-10, mission 69eb-8-t3 under baf2-8-grok-build-docs, session
91343f5b): Grok Build sections "Identity and binaries", "Settings file",
"Install and update", "Docs sets", "Test isolation" and "Relaunch and when
settings apply" added; the intent now covers install, update and settings.
v2.0 (2026-12-10, mission baf2-8-grok-build-docs, session 91343f5b):
renamed and retitled for Grok Build; every section labelled with its
product. Grok Build sections follow in later versions. Before v2.0 the
file had no version line and was titled "Tool ops: Cursor (IDE and CLI)".

**Former names and synonyms.** This file was formerly
`reference/tool-ops-cursor.md` <!-- path-ref: ignore (former name) -->
and its `/tool-ops` key was `cursor`; both are now `grok-build`.
"Grok Build", "agent CLI" and "Cursor CLI" name one product: on this Mac
the `agent`, `grok` and `cursor-agent` commands run one binary, Grok Build
2.0.15, since the Cursor CLI switched itself over on 2026-12-10 (commander,
GB-1 and GB-11, `plans/grok-build-context-management.md`; baf2-4 report,
"Objective 1"). The Cursor IDE is a separate product, out of scope for
this work (GB-1).

Decision ids (GB-n) and finding ids (F-n) in this file are those of
`plans/grok-build-context-management.md`; the mission reports it cites are
under `.aitools/channel/handoffs/2026-12-10_91343f5b-missions/`.

## Quick Tool Mapping

> **Safeguard:** *The live session's declared tool list overrides this
> table whenever the two disagree.*

Fast lookup for Grok Build (`agent-host` 2.0.15) tools and their hook payload
names (full hook table in "Hooks in Grok Build" below):

| Action | Model-called tool | Hook payload `tool_name` | Claude Code equivalent |
|---|---|---|---|
| Run shell command | `Shell` | `run_terminal_command` | `Bash` |
| Write / create file | `Write` | `write` | `Write` |
| Edit file (replace string) | `StrReplace` | `search_replace` | `Edit` |
| Read file | `Read` | `read_file` | `Read` |
| Search file contents | `Grep` | `grep` | `Grep` |
| Find files / list directory | `Glob` | `list_dir` | `Glob` |
| Launch subagent | `Task` (`CallDynamicTool`) | `spawn_subagent` | `Agent` |
| Run workflow cell (`host.agent`) | `Execute` | `Execute` | `Workflow` |
| Message parent agent | `SendToAgent` (`agent_id: "parent"`) | — | `SendMessage` |

## Grok Build 2.0.31 Delta

*Product: Grok Build (`2.0.31`). Audited `2026-12-29` against the 29 embedded
`2.0.31` local docs on macOS (`Me7bd-005` §1.2, §1.4, §3.2); Windows and Linux
unverified. Sections below retain their `2.0.15` empirical verification labels
(`2026-12-10`).*

- **`[features] cursor_hook_entries = false` default**: Grok Build `2.0.31`
  defaults `features.cursor_hook_entries` to `false`, skipping flat Cursor
  `~/.cursor/hooks.json` entries unless explicitly enabled. Keeping
  `compat.cursor.hooks = false` neutralizes the latent double-fire hazard if
  that feature flag is later enabled.
- **Permanent non-compat Claude leaks**: Even with `[compat.claude]` switches
  off, `~/.claude/settings.json` and `~/.claude/settings.local.json` permission
  rules (`deny` and `ask`, which survive `/import-claude`) and
  `~/.claude/plugins/` continue to apply.
- **Native `~/.agents/{skills,commands}/` (no compat switch)**: Grok Build
  `2.0.31` loads `~/.agents/skills/` and `~/.agents/commands/` natively as
  always-on sources with no compat toggle to turn them off (alongside
  `~/.grok/skills/` and `~/.grok/bundled/skills/`). Keep `~/.grok/AGENTS.md`,
  `~/.grok/rules/`, and `~/.grok/skills/` absent so Grok Build stays
  single-sourced through `~/.claude/*` plus `~/.agents/skills/`.
  (`[compat.codex]` is inert in `2.0.31`.)
- **Recommended managed fleet defaults in `~/.grok/config.toml`**: Set all five
  Cursor compat cells to `false` to eliminate double-loading across rules,
  agents, skills, hooks, and MCP servers:

  ```toml
  [compat.cursor]
  rules = false
  agents = false
  skills = false
  hooks = false
  mcps = false
  ```

  Keeping `[compat.claude]` at its default `true` lets Grok Build consume
  `~/.claude/CLAUDE.md`, `~/.claude/rules/*.md`, `~/.claude/settings.json`
  hooks, and `~/.claude.json` MCP cleanly without colliding with `~/.cursor/`.

## Identity and binaries

*Product: Grok Build. Verified 2026-12-10 on macOS arm64 (nobul-mac), Grok
Build `agent-host` 2.0.15; not verified on Windows or Linux.*

On this Mac the commands `agent`, `grok` and `cursor-agent` all run one
binary, Grok Build 2.0.15:
`~/.grok/downloads/agent-host-2.0.15-macos-aarch64`, a Mach-O arm64 file
signed "Developer ID Application: X.AI Corporation (5Y6N3AJ54S)". Every
name prints `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106) [unified]` (2730-1
report, "Per-name identity"; F-12).

| Command | Resolves through (symlinks) | Source |
|---------|-----------------------------|--------|
| `agent` | `~/.local/bin/agent` -> `~/.grok/bin/agent-host` -> `../downloads/agent-host-2.0.15-macos-aarch64` | 2730-1 "Per-name identity"; session commander relay, 2026-12-10 |
| `cursor-agent` | `~/.local/bin/cursor-agent` -> `~/.grok/bin/agent-host` -> the same file | same |
| `grok` | `~/.local/bin/grok` -> `~/.grok/bin/agent-host` -> the same file; also `~/.grok/bin/grok` -> `agent-host` (later on `PATH`) | 2730-1 "Per-name identity" |
| `agent-host` | `~/.grok/bin/agent-host` -> the same file | same |
| `cursor agent` | `~/.local/bin/cursor`, an `sh` shim, runs `exec "$HOME/.local/bin/agent" "$@"` | same |
| `gork` | not installed. The 2.0.15 changelog adds it as an alias of the same CLI, but the unified installer does not link it while a Cursor switch is active | 2730-1 "Verdict", "Install method" |

The name changes only the `--help` usage line (`Usage: agent` when called
as `agent`, `Usage: grok` otherwise); `--version`, `about` and
`update --help` were otherwise identical. Interactive and headless runs
were not compared by name (2730-1 "Per-name identity", "Unknown").

**How the names came to point there: the Cursor CLI's own channel switch.**
At 2026-12-10T01:26:17Z the Cursor CLI 2026.12.09-ee3ce49 (channel `lab`)
ran its built-in "agent-host switch": it downloaded the unified build from
`https://x.ai/cli/unified`, installed it under `~/.grok`, and repointed
`agent`, `cursor-agent` and `grok` to it. Its record is
`~/.cursor/grok-switch.json`: `"provider": "cursor-cli"`, `"state":
"active"`, `"switchedAt": "2026-12-10T01:26:17.254Z"`, `"grokHost":
{"version": "2.0.15", ..., "agentHostInstalledByCursor": true, "grokLink":
"repointed"}`. Grok's log `~/.grok/logs/unified.jsonl` records
`"install_source":"CursorSwitch"`. Before the switch, `agent` and
`cursor-agent` ran the Node.js Cursor CLI 2026.12.09-ee3ce49 and `grok` ran
the legacy native Grok CLI 0.2.51 (the record's `previous` block). What
triggered the switch (a manual `cursor-agent update --channel grok`, or the
Cursor CLI's `cli_grok_host_*_switch` feature flags) is unknown (2730-1
"Install method"; baf2-4 report "Objective 1"; session commander relay,
2026-12-10).

The official docs say the same: "The new Grok Build CLI combines the best
of the two CLIs, the Grok CLI and the `agent` CLI"
(https://docs.grok.com/build/whats-new.md, read 2026-12-10), and the
cursor.com CLI docs URLs redirect (HTTP 308) to docs.grok.com (2730-1
"Official web docs").

**Other copies on disk, none on `PATH`** (2730-1 "Other copies on disk";
GB-8):

- Node.js Cursor CLI builds in `~/.local/share/cursor-agent/versions/`
  (2026.12.09-ee3ce49, the recorded switch-back target; 2026.12.08-8b6fa6d;
  2026.11.19-262d1cc).
- The Cursor IDE extension's own Node.js Cursor CLI under
  `~/Library/Application Support/Cursor/User/globalStorage/anysphere.cursor-agent-worker/agent-cli/`,
  which the IDE runs as workers and keeps updated. It was not switched.
  Cursor IDE territory (GB-1): leave it alone.
- The legacy native Grok CLI binaries 0.2.51 (`grok-0.2.51-macos-aarch64`)
  and 0.2.3 (`grok-macos-aarch64`): moved out of `~/.grok/downloads/` on
  2026-12-10 at 10:01 local to
  `~/.aitools/backups/grok-legacy-2026-12-10T1801Z/`, which has a README
  (GB-8, Jose's "yes"). Do not run them: they rewrite the local docs on any
  launch ("Docs sets").
- No Homebrew formula or cask.

**Switch-back note.** `cursor-agent update --channel cursor` hands the
names back to the Cursor CLI (whats-new FAQ; the Cursor CLI's `record.ts`).
`grok-switch.json` `previous.grokHomeTargets.grok` still names
`../downloads/grok-0.2.51-macos-aarch64`, and the switch-back relinks
`~/.grok/bin/grok` to that target. Since the GB-8 move that file is
missing, so after a switch-back `~/.grok/bin/grok` would point at nothing
until the binary is put back from the backup or the link is fixed by hand.
Read from the Cursor CLI's code (`restoreOtherNames` in
`command-names.ts`), not tested (2730-1 "Observations for later missions"
item 5).

## Settings file

*Product: Grok Build. Verified 2026-12-10, Grok Build 2.0.15, macOS, by
authenticated isolated turns ("Test isolation"); not verified on Windows
or Linux.*

Grok Build reads **`$GROK_HOME/config.toml`** (default
`~/.grok/config.toml`; the docs give `%USERPROFILE%\.grok\config.toml` on
Windows, not tested). It **does not read `~/.cursor/cli-config.json`**: in
real turns a model and a `permissions.deny` rule set there had no effect,
a malformed copy drew no warning and stayed byte-identical, and a missing
one was never created (2730-2 report, "Verdict", "Test matrix" r1, r3,
r10, r12, m1; F-12). The live `~/.cursor/cli-config.json` was last written
at 01:26:14Z, 3 seconds before the switch, and no Grok Build session has
written it since (2730-2 "Live evidence"). No page says "deprecated" in
words, but https://cursor.com/docs/cli/reference/configuration now
redirects (308) to https://docs.grok.com/build/settings/reference, which
documents only `config.toml` (2730-2 "Official web docs").

What this means for the harness (F-9, F-12; session commander relay,
2026-12-10):

- Before PR #211 (`v0.80.0`), `setup-user-cursor` step 3 merged `profile.json`
  `cursor.cli` values into `cli-config.json`, which Grok Build ignores, and
  nothing managed `config.toml`.
- Jose's decisions (2026-12-10 11:31) landed in PR #211 (`v0.80.0`, merged on
  `main`): `setup-user-cursor` step 6 now read-then-merges `profile.json`
  `grok.config` into `~/.grok/config.toml` (`$GROK_HOME/config.toml` when
  `GROK_HOME` is set; GB-18), and step 3 no longer writes
  `~/.cursor/cli-config.json`, leaving any existing file untouched (GB-19).
  (Reaches a machine's live config on the next `aitools` run.)

Keys (2730-2 "Keys"; baf2-4 report "Settings files and keys honoured"):

| File or variable | Key | Honoured by Grok Build | Evidence |
|------------------|-----|------------------------|----------|
| `config.toml` | `[models] default` | yes: decides the turn's model | 2730-2 c, d (shell); r2-r12 (turns) |
| `config.toml` | `[permission] deny` | yes: enforced in turns | 2730-2 c, d; r11 |
| `config.toml` | `[permission] allow` | yes, listed as a source; in turns not separable, because headless `-p` ran commands with no approval prompt anyway | 2730-2 c, d; r4-r9 |
| `config.toml` | `[cli] channel` | yes (update channel) | 2730-2 c, d |
| `config.toml` | `[ui] permission_mode` | yes, in the TUI (status line) | 2730-4 B1-B5 |
| `config.toml` | `[compat.*]`, `[paths] extra_rule_dirs` | yes | baf2-4 "Settings files and keys honoured" (2730-3) |
| `config.toml` | `subagents.max_depth`, `features.*` | yes; when each applies: "Relaunch and when settings apply" | 2730-4 |
| `config.toml` | `[keys] vim` | unknown (TUI only, not observed) | 2730-2 "Unknown" |
| `$GROK_HOME/managed_config.toml` | `[models]`, `[cli]`, `[permission]` | yes, below `config.toml` | 2730-2 q1, p1 |
| project `.grok/config.toml` | `[models]`, `[cli]` | no, as documented | 2730-2 p1 |
| project `.grok/config.toml` | `[permission]` | not listed as a source, although the docs say it contributes | 2730-2 p1 (shell route only) |
| `~/.cursor/cli-config.json` | every key (`model.modelId`, `selectedModel`, `hasChangedDefaultModel`, `permissions`, `channel`, `approvalMode`, `editor.vimMode`) | no: never parsed | 2730-2 "Keys" |

Compaction threshold keys and `[model.<id>] context_window` are honoured
only for custom-endpoint models; hosted models ignore every threshold key,
and `[compaction.pruning]` and `[features]` compaction keys have no effect
on either path on the daemon route (F-13; see "Compaction and pruning").

**Precedence, highest first** (2730-2 "Precedence"; docs
`05-configuration.md` "Precedence", 2.0.15 set):

1. CLI flags (`--model`, `--sandbox`, ...): documented, not tested.
2. `GROK_*` environment variables: `GROK_DEFAULT_MODEL` and
   `GROK_UPDATE_CHANNEL` tested.
3. `requirements.toml` / MDM pins: documented, not tested.
4. The `GROK_CONFIG` (inline JSON) / `GROK_CONFIG_PATH` (TOML file)
   overlay, allowlisted keys only (`models`, `features`, a narrowed
   `toolset`, `shell_environment_policy` filters); `cli.channel` is dropped.
   Tested.
5. `$GROK_HOME/config.toml`. Tested.
6. `$GROK_HOME/managed_config.toml`, then `/etc/grok/managed_config.toml`
   (the second not tested).
7. Built-in defaults: model `grok-4.7` when signed in with cursor.com.

`~/.cursor/cli-config.json` is in no tier. `grok inspect --json` lists the
files that contributed (`configSources.layers`) but no key values (2730-4
"Observations"); agents run it only isolated.

## Install and update

*Product: Grok Build. Verified 2026-12-10, Grok Build 2.0.15, macOS; `grok
update` was not run. The registry record of install commands is the
`/tool-registry` skill's.*

**Install method on this Mac**: the Cursor CLI's agent-host switch
("Identity and binaries"), not the Grok installer, Homebrew or npm. The
layout is the switch's: no `~/.grok/bin/agent`, no `gork`, no
`~/.local/bin/agent-host`, and `config.toml` `[cli]` holds only
`installer = "internal"` (2730-1 "Install method").

**Official install** (https://docs.grok.com/build/overview.md, read
2026-12-10, verbatim): macOS and Linux
`curl -fsSL https://x.ai/cli/unified/install.sh | bash`; Windows
`irm https://x.ai/cli/unified/install.ps1 | iex`; "macOS (Apple silicon or
Intel) or Linux (x86\_64 or arm64) with glibc 2.28 or later. Alpine and
other musl-based distributions aren't supported. On Windows, use
PowerShell or WSL." The unified installer leaves the `grok`, `agent` and
`gork` links and `config.toml` alone while `grok-switch.json` reads as a
pending or active switch (its header, read, never run). The local
`01-getting-started.md` (2.0.15 set) still gives the older native
installer, `https://x.ai/cli/install.sh` (2730-1 "Official web docs",
"Install method", "Local docs and changelog").

`curl https://cursor.com/install -fsS | bash` now installs the legacy
Node.js Cursor CLI (2026.12.10-878bda3 when read) and relinks
`~/.local/bin/agent` and `~/.local/bin/cursor-agent` to it, undoing the
switch (2730-1 "Claims and evidence" 18; script read, never run).

**Update channel** (2730-1 "Update channel"):

| Layer | Value | Evidence |
|-------|-------|----------|
| Build line | `unified` | `--version` tag `[unified]`; `grok inspect --json` `"channel": "unified"` |
| Explicit update channel | none | `grok inspect --json` `"updateChannel": null`; no `channel` key in `config.toml` `[cli]` |
| Feed | `https://x.ai/cli/unified` (fallback `https://storage.googleapis.com/grok-build-public-artifacts/cli/unified`) | Cursor CLI `feed.ts`; the installer |
| Latest on the feed | `2.0.15` (2026-12-10T17:5xZ) | `curl https://x.ai/cli/unified/latest?nocache`; `grok about`: "Latest 2.0.15 (up to date)" |
| Cursor CLI channel before the switch | `lab` | `grok-switch.json` `previous.cursorChannel` |
| Switch back | `cursor-agent update --channel cursor` | whats-new FAQ; `record.ts` |

Who updates the binary under the switch: `grok update` and the on-launch
check (`cli.auto_update`) update it from the unified feed, and the channel
choice belongs to the switch record. That reading comes from the binary's
strings ("Already switched to the Grok CLI, which updates itself.. To
switch back: cursor-agent update --channel cursor"), not from a run
(2730-1 "Update channel"). `grok update --help` on 2.0.15 offers
`--check`, `--json`, `--force-reinstall`, `--version <VERSION>`,
`--alpha`, `--stable`, `--debug`, `--debug-file`, `--leader-socket`; it has
no `--channel` and no `--legacy-stable`, although the web docs list
`grok update --channel unified` and `grok update --legacy-stable`.

**Harness state and pending work** (2730-1 "Observations for later
missions" item 1; session commander relay, 2026-12-10; GB-20):

- `scripts/setup-user-cursor.sh` step 2 ("Cursor CLI (agent)") runs
  `curl https://cursor.com/install -fsS | bash` when `agent` is not on
  `PATH` (the `.ps1` twin: `https://cursor.com/install?win32=true`). Step
  2b ("Manage the agent -> cursor-agent symlink (harness-owned)") says
  "the harness owns the `agent` shim so `agent` deterministically means
  Cursor, never a stale grok symlink", relinks `~/.local/bin/agent` to
  `cursor-agent` whenever it is not exactly that, and warns when `agent`
  resolves into `~/.grok/`. Both assume the Cursor CLI must win, which
  GB-1 reverses. The next `aitools` run relinks `agent` to `cursor-agent`
  (which still reaches `agent-host`), a layout the switch and Grok's
  installer do not expect.
- Jose's decision GB-20 ("14) yes", 2026-12-10 11:31, to "Fix the agent
  CLI install step in this PR, or as a follow-up?"): a follow-up PR, after
  and separate from PR #211 (`v0.80.0`, merged). Follow-up PR not yet opened.

## Docs sets

*Product: Grok Build. Version-dependent: re-verify after every Grok Build
update. Verified 2026-12-10, Grok Build 2.0.15 and the legacy 0.2.51 and
0.2.3 binaries, macOS, in isolated homes (2730-1 "Docs sets"; F-11).*

**Do not trust `~/.grok/docs/user-guide/` as the docs for the installed
version without checking it.** Each Grok binary writes its own embedded
docs set into `$GROK_HOME/docs/user-guide/`, so the directory holds what
the last binary that ran wrote:

| Binary | Set it writes | When |
|--------|---------------|------|
| Grok Build 2.0.15 (`agent-host`) | 29 files `01`-`29`, 1,109,585 bytes; `10-hooks.md` 127,128 bytes, `26-config-reference.md` 141,200 | on app commands (`inspect`, `about`, `-p`), not on `--version`, `--help` or `agent --help`; it rewrote a differing set and left an identical one |
| legacy native 0.2.51 | 22 files `01`-`22`; `10-hooks.md` 15,177 bytes | every launch, even `--version`; replaces the whole set (removes `23`-`29`) |
| legacy native 0.2.3 | 21 files `01`-`21`; `10-hooks.md` 11,741 bytes | every launch; overwrites only its own file names |

On 2026-12-10 mission runs against the real home flipped the live set to
22 files at 09:49:40 local (0.2.51, then 0.2.3, `--version`) and back to
the 29-file set at 09:52:23 (2.0.15 `grok about`). The live set is now the
2.0.15 one (set digest `49daea20f2173f46`, equal to an isolated 2.0.15
extraction). No file in the set carries a version string and no marker
file says which binary wrote it; what triggers 2.0.15's rewrite (content
or file names) is unknown (2730-1 "Docs sets"; baf2-4 report "Docs sets").
The legacy binaries were moved out of `~/.grok` (GB-8), so today only Grok
Build writes the set, unless someone runs a binary from the backup.

How to use the docs:

- Before quoting the local docs, check the set: 29 files `01`-`29` and a
  127,128-byte `10-hooks.md` is the 2.0.15 set (`ls -l`, read-only). Quote
  with the version and the read time, e.g. "(2.0.15 set, read 2026-12-10
  09:46)".
- The published source is docs.grok.com (`https://docs.grok.com/llms.txt`
  lists the pages; each has a `.md` form). Read it with the chrome-devtools
  skill, passing `pageId` on every call. The method is in the `/tool-ops`
  entry `grok-build`, `docAccess`.
- Local and web docs disagree in places: the local `01-getting-started.md`
  gives the native installer and the web overview the unified one; the web
  lists `grok update --channel unified` and `--legacy-stable`, which the
  2.0.15 `grok update --help` lacks. Whether the web docs describe a newer
  build is unknown (2730-1 "Unknown").
- `~/.grok/CHANGELOG.md` covers only 2.0.15 and 2.0.14.
- Text read from the earlier 2.0.15 set before the 09:49 rewrite is kept
  verbatim in
  `.aitools/channel/handoffs/2026-12-10_91343f5b-missions/baf2-docs-before-0949.md`.

## Test isolation

*Product: Grok Build. Verified 2026-12-10, Grok Build 2.0.15, macOS (2730-2
"Isolation recipe", used by 2730-3, 2730-4 and baf2-5; F-15).*

**Never run `grok`, `agent` or `cursor-agent` against the real home** (any
subcommand; `--help`, `--version` and `inspect` included). Only Jose runs
them there. Why:

- Every app command writes state into its home: the docs set ("Docs
  sets"), logs, `agent_id`, `agent-host/sessions/`, and an unpacked runtime
  of about 350-370 MB per home (2730-2 "Assumptions" A2, "Isolation
  recipe").
- A shell inside a Grok Build session inherits about 25 `GROK_*` and
  `CURSOR_*` variables, among them `GROK_SESSION_ID`, `GROK_AGENT=1`,
  `CURSOR_API_ENDPOINT`, `GROK_PERMISSION_*` and
  `GROK_HOST_SERVER_REMOTE_SETTINGS_FILE`, which points into the live
  `~/.grok/agent-host/`. A child `grok` picks them up; `env -i` clears them
  (2730-2 "Isolation recipe"; baf2-4 report "Isolation recipe").
- `GROK_HOME` decides where Grok's state is; `HOME` decides where
  `~/.claude` and `~/.cursor` are read. Set both (2730-2 A7).

Recipe (2730-2 "Isolation recipe"; multi-line, so put it in a scratch
script):

```bash
S="<your session scratch dir, absolute>"
H="$S/home-<x>"; P="$S/proj-<x>"
mkdir -p "$H/.grok" "$P" "$S/tmp-<x>"
git init -q "$P"     # its own repo root, else the project root is the repo around $S
# the installed binary, resolved now (the version in its file name changes with each update)
BIN="$(realpath "$HOME/.grok/bin/agent-host")"
# only when the test needs a model turn: auth into the isolated home only
cp "$HOME/.grok/auth.json" "$H/.grok/auth.json"; chmod 600 "$H/.grok/auth.json"
cd "$P"
# $USER, $SHELL and $BIN expand in this shell, before env -i clears the environment
env -i HOME="$H" GROK_HOME="$H/.grok" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  USER="$USER" LOGNAME="$USER" SHELL="$SHELL" TERM=dumb TMPDIR="$S/tmp-<x>/" \
  perl -e 'alarm shift; exec @ARGV' 60 \
  "$BIN" \
  inspect --json --leader-socket "$H/leader-test.sock"
# a turn: replace `inspect --json` with
#   -p "<prompt>" --output-format json --no-memory --max-turns 4
# the turn's model: $H/.grok/agent-host/sessions/<id>/session.sqlite, ItemTable agentHost:turnModel
```

Notes (2730-2 "Isolation recipe", "Assumptions"; baf2-4 report "Isolation
recipe"):

- The missions ran the binary by its file path
  (`~/.grok/downloads/agent-host-2.0.15-macos-aarch64` on 2026-12-10);
  `$BIN` above resolves to that same file through the `~/.grok/bin/agent-host`
  link (`~/.grok/bin/../downloads/agent-host-<version>-<platform>`), so the
  recipe keeps working after a `grok update`. Calling the link
  `~/.grok/bin/agent-host` itself was not tested.

- `inspect`, `about`, `models` and `doctor` work signed out; a `-p` turn
  needs the copied `auth.json` (signed out it exits 1: "Not signed in. To
  authenticate without a browser, run: grok login --device-code").
- Put the project inside or beside the isolated `HOME` (not a parent
  directory containing `$HOME`) when home rule sources matter: home
  sources load only when the workspace is inside or beside `$HOME`, not
  when the workspace contains `$HOME` (2730-3 O1; F-10; see "Context
  sources and switches").
- In `env -i`, a later assignment of the same variable wins.
- Each `-p` turn starts its own daemon, which exits with the run. To find
  a leftover one: `ps eww -p <pid> | grep -F "GROK_HOME=$H/.grok"`; stop
  only processes of your isolated home. An isolated daemon with a long
  `GROK_HOME` path puts its socket under `/var/folders/.../T/grok-501/`
  (2730-4 "Process architecture").
- Never edit live files under `~/.grok`, `~/.claude` or `~/.cursor`, and
  never stop or restart the live Grok Build service: the session runs
  inside it.

## Relaunch and when settings apply

*Product: Grok Build. Verified 2026-12-10, Grok Build 2.0.15 daemon route,
macOS, in isolated homes and by read-only `ps` (2730-4; baf2-5
`5929-4-relaunch-report.md`; F-14). The native shell route was not
tested.*

**Process architecture on this machine.** Each `agent` window starts a
background service of its own: the window (`agent`) -> a
`grok-agent-host-supervisor` -> the daemon,
`node ... host-dist/bin/xai-grok-agent-host.cjs --listen
unix://$HOME/.grok/agent-host/daemon-<window pid>.sock
--stop-on-stdin-close --local-loop ...` (`$HOME` stands for the home
directory, expanded in the real command line), with `deno` isolates under it for
`Execute` cells. The daemon stops when its window closes. There is no
leader mode: `features.shared_daemon` and `cli.use_leader` are unset in
`~/.grok/config.toml`, and there is no `~/.grok/leader.sock` and no
`grok agent leader` process. The `grok-agents` process (a child of
launchd) is the Cursor IDE's daemon, not part of the CLI; relaunching CLI
windows does not restart it (2730-4 "Process architecture").

So on this machine **quitting every window and starting a new one
restarts the service**, and the new window reads every setting fresh:
`~/.grok/config.toml`, the hooks in `~/.claude/settings.json` and
`~/.cursor/hooks.json`, rules and skills. **`grok -p` and
`grok agent stdio` always start their own daemon**, even with leader mode
configured (`warning: ignoring --leader: with Grok's background service it
only works when opening the interactive TUI`), so a change applies on
their next run (2730-4 "Bottom line" 1-2; 5929-4 "1. Answer" item 1).

When a changed setting takes effect (2730-4 "Table"; 5929-4 "3. Table"):

| Setting | Live setup: own daemon per window, and every `grok -p` | Leader mode: shared service | Evidence |
|---------|--------------------------------------------------------|-----------------------------|----------|
| Hook file contents, `features.cursor_hook_entries`, `compat.*`, `ui.permission_mode`, `[models] default` | the next window or run | the next session that joins the running service | 2730-4 B2-B5, B9 (tested) |
| A `GROK_*` variable on the client | that process | never reaches a running shared service: a window with a different `GROK_DEFAULT_MODEL` or `AGENT_CLI_EXIT_ON_COMPLETION` ran a daemon of its own (2730-4 b8, B1, W2); a window with an extra `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` joined it and the variable had no effect (5929-4 "3. Table" row 2) | 2730-4 b8, B1, W2; 5929-4 row 2 (tested) |
| `subagents.max_depth` | the next window or run | service restart (the docs give no timing) | 2730-4 B7, R2, R3 (tested) |
| `features.daemon_feedback_drafts`, and the keys the docs mark "Read when Grok's background service starts" (`features.history_tree`, `idle_root_unload`, ...) | the next window or run | service restart | 2730-4 B6, R1 (tested); docs |
| `[session] auto_compact_threshold_percent`, `[model.<id>] auto_compact_threshold_percent`, `[model.<id>] context_window` (custom-endpoint models) | the next window or run | service restart: frozen when the service starts | 5929-4 "3. Table" rows 1, 4, 6 (tested headless and on a shared service; a window without leader mode was not run, it takes the same own-daemon path as headless: 5929-4 "6. Unknown or not run"). Hosted models get none of these through any channel. That was measured on `claude-haiku-5-5` (5929-4 "1. Answer" item 3). The same claim for `claude-opus-5-5` is inferred from that hosted path (F-13) |
| `features.shared_daemon`, `cli.use_leader`, the keys the docs mark "Read at launch" (`ui.screen_mode`, keybindings, ...) | the next window | the next window | docs; 2730-4 t1, wA2, W3 |
| `features.shared_daemon_keep_alive`, `features.cursor_relay_login` | the next window | leader start | docs only |
| `toolset.web_search.*`, `toolset.ask_user_question.*` | the next session | the next session | docs only |
| `keys.vim` | at once, in every session of that process | same | docs only |

Not tested: a new session in an already-open window (`/new`), and the next
turn in an open session (2730-4 "Unknown").

**Safe relaunch procedure after a deploy** (Jose runs it; agents never stop
or restart the live service) (2730-4 "Safe relaunch procedure for Jose
after a deploy"):

1. Let running turns, subagents and workflows finish, or accept losing
   them: quitting outside leader mode stops the window's service and the
   work in it.
2. Quit every Grok Build window (`agent` / `grok` TUI) in every terminal.
   Each keeps the daemon it started with, and that daemon keeps the
   settings it read at its start.
3. Check that no daemon of the real home is left:
   `ps -axo pid,ppid,command | grep -F "xai-grok-agent-host.cjs --listen unix://$HOME/.grok/agent-host/"`
   (double quotes, so the shell expands `$HOME`) and
   `ps -axo pid,command | grep -F 'grok agent leader'` print nothing
   (ignore `grok-agents`, the Cursor IDE's daemon, and anything whose path
   is under a `.scratch/` directory: isolated test homes). A leftover line
   names a window you missed.
4. Start a new window as usual (`agent`). Its new daemon reads every file
   fresh.
5. Verify in the new window: the status line shows the model and the
   permission mode; `/hooks` lists the loaded hooks with any load errors.

Shortcut: a change to hook files alone can be picked up in an open window
with `/hooks`, then `r` (docs `10-hooks.md` "Mid-Session Reload"; not
tested).

If leader mode is ever turned on, also: after step 2, wait until the
shared service is gone (about 10 seconds after the last window leaves with
keep-alive off, tested twice; up to 12 hours with
`features.shared_daemon_keep_alive` and work still running, per the docs);
`grok leader kill` stops it at once but "ends running turns in every
window", so it is Jose's call only. Start the first window from the shell
environment every later window will use (2730-4 "Safe relaunch
procedure").

Which sources a session loads, and the switch for each, is in "Context
sources and switches". Subagents, compaction, sessions, memory, hooks and
the account-level rule are the sections after that one.

## Context sources and switches

*Product: Grok Build. Verified 2026-12-10, Grok Build `agent-host` 2.0.15,
daemon route, macOS (nobul-mac), in isolated homes (2730-3; F-2, F-3, F-4,
F-5, F-10). Not verified on Windows or Linux. The native shell route was
not tested.*

A **Task** subagent's starting context is in "Subagents". This section is
the source list and the switch for each source, measured on a main-session
turn (2730-3 "3. Source table"). `inspect --json` is not the proof: it
omits the account-level rule and memory, and it still lists a source it
has switched off (`compatibilityStatus: "disabled"`). The proof is a
canary in the stored first-turn context (2730-3 "6. Assumptions", A8).

**`paths:` does not scope a rule in Grok Build.** Grok Build loads every
`*.md` rule whole, whatever its frontmatter says, including a `paths:`
rule (2730-3 A10, canary PPATH; F-4). No setting changes that. Only a
`.cursor/rules` `*.mdc` is scoped, and only as a stub: `alwaysApply: true`
loads the full text; `globs` or a description loads a stub (description,
globs and path; the body does not load, and globs are not matched against
files the agent edits); a file with no frontmatter loads nothing (2730-3
A10, falsifying "globs honoured" as a body load; docs `12-project-rules.md`
of the 2.0.15 set). `.mdc` files outside `.cursor/rules` are not read.
Plain `*.md` files in `~/.cursor/rules` and in `<project>/.cursor/rules`
load whole in Grok Build (2730-3 source table, rows HCUR-MD and PCUR-MD).
That is not the Cursor IDE row in "User-level rules" on this page, which
says a plain `.md` file is ignored.

**Five user rules load twice.** The five full-text fan-out copies in
`~/.cursor/rules` (`delegation.mdc`, `prompt-turn.mdc`, `scratch.mdc`,
`tool-ops.mdc`, `web-sources.mdc`; about 33 KB) load beside the
`~/.claude/rules/*.md` originals. "Prompt-Turn Checklist" appears twice
(2730-3 "4. RFI baf2-2"; F-5). Two more fan-out files load as stubs
(`tool-evaluation`, `tool-lifecycle`). The setting that ends the double
load is `compat.cursor.rules = false`, or the env equivalent
`GROK_CURSOR_RULES_ENABLED=0` or `=false` (identical results). That switch
also drops every project `.cursor/rules` file and `.cursorrules`. It does
not drop `~/.cursor/AGENTS.md`, skills, hooks or MCP servers. Decision
GB-7 is this switch ("turn off cursor rules for now"). The other way,
`compat.claude.rules = false`, also ends the double load and drops every
project `.claude/rules` file. Live `~/.grok/config.toml` set no `compat`
key on 2026-12-10, so both copies load (2730-3 section 4).

Switches (config key and, where tested, `GROK_*_ENABLED=0` or `=false`).
Env forms of agents, skills, hooks and MCP were documented and not tested
(2730-3 A9).

| Source | Switch that turns it off | Also turns off |
|--------|--------------------------|----------------|
| `~/.claude/rules/*.md` and project `.claude/rules/*.md` | `compat.claude.rules = false`; `GROK_CLAUDE_RULES_ENABLED=0` | each other |
| `~/.cursor/rules`, project `.cursor/rules`, `.cursorrules` | `compat.cursor.rules = false`; `GROK_CURSOR_RULES_ENABLED=0` or `=false` | each other |
| `~/.claude/CLAUDE.md` and `<project>/.claude/CLAUDE.md` | `compat.claude.agents = false` | each other. Not the rules switch |
| `~/.cursor/AGENTS.md` (the relay mirror; 84,498 bytes in the live file) | `compat.cursor.agents = false` | other named files in `~/.cursor/`. Not the rules switch |
| `~/.claude/skills` and project `.claude/skills` | `compat.claude.skills = false` | each other |
| `~/.cursor/skills` and `<project>/.cursor/skills` | `compat.cursor.skills = false` | each other |
| hooks in `~/.claude/settings.json` and `<project>/.claude/settings.json` | `compat.claude.hooks = false` | each other (inspect only; firing is "Hooks in Grok Build") |
| `~/.cursor/hooks.json` | `compat.cursor.hooks = false` | `<project>/.cursor/hooks.json`. Absent on 2026-12-10 (2730-3 O5); post-PR #227 (`v0.97.0`), `scripts/register-hooks.py` writes native `~/.cursor/hooks.json` when `~/.cursor` is present (see "Hooks in Grok Build") |
| MCP servers in `~/.claude.json` | `compat.claude.mcps = false` | — |
| MCP servers in `~/.cursor/mcp.json` and `<project>/.cursor/mcp.json` | `compat.cursor.mcps = false` | each other |

**No switch** (they survive every Claude and Cursor compat cell off):
`$GROK_HOME/rules/*.md`, `$GROK_HOME/AGENTS.md` (loads; not named in the
2.0.15 rules doc), project `.grok/rules/*.md` (needs folder trust),
`[paths] extra_rule_dirs` (`*.md` only), and `AGENTS.md` / `Agents.md` /
`AGENT.md` / `Claude.md` / `CLAUDE.md` / `CLAUDE.local.md` from the repo
root to the working directory (folder trust). All of those load whole.
Grok Build has no native glob-scoped rule (2730-3 "5. Native rule
locations"). `~/AGENTS.md`, `~/CLAUDE.md` and an `AGENTS.md` above the
repo root do not load. On the daemon route the project block comes before
the user block; the 2.0.15 docs say home rules load first (2730-3 section
5).

**Home sources load only when the workspace is inside or beside `$HOME`.**
Everything under `~/.claude`, `~/.cursor` and `$GROK_HOME/rules` (and
`$GROK_HOME/AGENTS.md`) does not load when the workspace contains `$HOME`,
with or without `env -i` (2730-3 O1). F-10 states the shorter form "inside
`$HOME`". A test of a home source keeps the project out of the tree that
contains the isolated home. An untrusted folder loads no project
instruction, rule, skill or hook; home sources still load (2730-3 O2).

**Skills.** Measured in the `<available_skills>` block: `~/.claude/skills`
(with `<project>/.claude/skills` named on the same row of the 2730-3 source
table as "yes, in `<available_skills>`"). b2eb-1 section (f)
run T6 listed `handoff`, `delegate` and `scratch` after those three skills
were copied into the isolated `~/.claude/skills` (19 bundled skills, and
no `handoff`, when that directory had none). Other loaded skill directories
(not shown measured in that block in 2730-3): `~/.cursor/skills`,
`<project>/.cursor/skills`, `~/.agents/skills`, `<project>/.agents/skills`,
`<project>/.grok/skills`, `$GROK_HOME/skills`, and
`$GROK_HOME/bundled/skills` (2730-3 source table). A
subagent gets no skills list
(b2eb-1 (f), child "SKILLS LIST PRESENT: no"; F-3). `@` references in
CLAUDE.md are not resolved (F-3).

## Subagents

*Product: Grok Build. Depth and starting context verified 2026-12-10
(F-1, F-2, F-3, F-6; probes baf2-1, baf2-2, baf2-3). Launch arguments
marked below are from this session's brief, not from those probes. Not
verified on Windows or Linux.*

**What a Task subagent starts with.** A subagent launched with `Task` (at
levels 1 and 2) or with a workflow `host.agent` starts with the project
`Claude.md`, every `.claude/rules/*.md` in full, `.mdc` rules in full or
as a stub when they have `globs`, the user CLAUDE.md, the user rules,
`~/.cursor/AGENTS.md`, memory, git status and the tool catalog: about 85k
tokens (F-2). It gets no skills list and no parent conversation, and `@`
references are not resolved (F-3; b2eb-1 (f)). Memory is in that
inventory because the probed sessions had it; the switch is in "Memory
(memory-v2)". PR #205 (`v0.79.0`) introduced the child-scoped
`subagent-skills-list` hook to deliver that list on the child's first tool
result in an isolated run (baf2-6 report, "Bottom line"). Post-PR #227
(`v0.97.0`, manifest v2.0), that logic runs via `shared/hooks/dispatch.py` ->
`shared/hooks/ait_hooks/hooks/subagent_skills_list.py` (`subagent-skills-list`
on Claude Code `SubagentStart`, and `subagent-skills-list-grok` declared on
`post_tool_use` for Tier-2 `grok-tui`, pending a native Tier-2 adapter under
`shared/hooks/ait_hooks/adapters/`). At launch there is still no skills list,
so a delegation prompt names every skill and its `SKILL.md` path.

**Depth.** `Task` subagents nest 5 levels below the session. Level 5 has
no `Task` tool, and `host.agent` fails there with "child agents cannot start at
Grok Build's subagent max depth" (F-1). The config key is
`subagents.max_depth` (default 5 on the daemon route, 1 on the shell
route; the shell route was not tested on this unified build). When it
takes effect: "Relaunch and when settings apply".

**Launch arguments** (mission brief baf2-8, operational_learning). The
`Task` tool takes `model` (the slugs listed in the system prompt),
`run_in_background` and `resume`. A background subagent's completion
arrives as a notification after the launcher ends its turn (observed by
baf2-8, 2026-12-10). The hook payload of a `Task` launch is a different
list: `description`, `prompt`, `background`, and no subagent type (b2eb-1
(a)). Whether `model` or an explicit subagent type then appears in that
payload was not tested (b2eb-1 (h)).

**`host.agent`.** A workflow agent can itself spawn: `Task` through
`CallDynamicTool`, and `host.agent` through `Execute`. The call form is
`host.agent("<string>")`, then `await h.wait()`. Option keys are unknown;
the `Task` tool is what sets `model` (F-6). `host.agent` reaches hooks
only as `Execute`, with the prompt inside `tool_input.code` (b2eb-1 (a)).

**Reaching the parent.** `SendToAgent` with agent_id "parent" reaches the
delegating agent (mission brief baf2-8, operational_learning). The
agent's own id is `$GROK_SESSION_ID`. Transcript paths and how to read
the parent's transcript are in "Sessions and transcripts".

## Compaction and pruning

*Product: Grok Build. Verified 2026-12-10, `grok 2.0.15 (f5c6f2a85b5a)
[unified]`, daemon route, macOS, isolated homes (baf2-5 report; 5929-1,
5929-2, 5929-3, 5929-4; F-13). Hosted measurements used
`claude-haiku-5-5`. Not verified on Windows or Linux. Not the Cursor IDE,
and not Claude Code's `/compact`.*

**Threshold.** Tested result: no setting disables auto-compaction.
Hosted models (served through Cursor's backend) ignore every threshold
setting: `[session]
auto_compact_threshold_percent`, `[model.<id>]
auto_compact_threshold_percent` and
`GROK_AUTO_COMPACT_THRESHOLD_PERCENT`. They compact at a fixed 85% of the
context window, at the start of the next turn (5929-1 Answer; baf2-5
section 1). Measured on `claude-haiku-5-5` (window 300,000): with all
three settings at 100 the daemon logged `"thresholdPercent":85` and
compacted at 94% at the next turn's start (5929-1 case H8). A mid-turn
request at 94.2% was sent with no compaction, and a request of 314,477
tokens was accepted (5929-1 H8 b2, H9). Setting
`auto_compact_threshold_percent = 100` does not stop or delay this for
`claude-opus-5-5` either: inferred from the same hosted-model code path;
measured on `claude-haiku-5-5` only (5929-1 "Answer", scope paragraph;
F-13). For a
1M-context hosted model such as `claude-opus-5-5[context=1m]` that is
about 850k tokens, INFERRED, not measured; confirm the first time a real
session reaches it (Jose, 2026-12-10, GB-23: "record the inferred
result").

Only a custom-endpoint model (`[model.<id>]` with a `base_url`) honours
the threshold. At 100 it compacts when the estimate reaches the full
`context_window`; it is not disabled. A provider rejection for length
always forces a compaction and a retry (5929-1 M4, M5, M6). Precedence on
that path: env, then `[model.<id>]`, then `[session]`, then the built-in
85 (5929-1). `[session]` values 101-255 are clamped to 100 (5929-1
cases sv101c and sv255, and the accepted-values table). `[session]` values
256, negative or a string refuse to start
(exit 1); an invalid `[model.<id>]` or env value is ignored with no
warning and the built-in 85 is used. `compaction_at_tokens`,
`compactions_remaining` and `compaction_at_percent` do not disable
client auto-compaction (5929-1 alt1-alt4).

**What survives.** Manual `/compact` (summarizer gemini-3.7-flash-low, not
the session model) kept 7/7 facts and the last user message verbatim.
Auto-compaction (summarizer: the session model, billed in the turn) kept
5-6/7, nothing verbatim, and lost the last assistant reply (5929-3 Answer
items 3-4: manual 7/7 in all 11 cases; auto 6/7 and 5/7, canary (g) lost
both times; baf2-5 section 1). The last reply is not a handoff on Grok
Build. Headless form: `grok -p "/compact" -r <id>` under the isolation in
"Test isolation" (5929-3 A2).

**Pruning and mode keys do nothing on this route.** No
`[compaction.pruning]` key changed what was kept, including an aggressive
block meant to force loss: nothing is pruned (tested up to ~23k/300k
tokens; a type error in `[compaction.pruning]` aborts the entire
`config.toml` load, 5929-2). A 9,989-character tool
result was kept in full through turn 13 (5929-2 Answer; baf2-5 section 1).
The four `[features]` compaction keys (`features.compaction_mode`,
`features.compaction_detail`, `features.compaction_verbatim_input`,
`features.two_pass_compaction`), in config or as `GROK_*` variables, do
not change the summarizer input (5929-3 Answer item 1). The daemon bundle
has no pruning identifiers and hardcodes `compaction_mode:"summary"`
(baf2-5 section 2). These keys may act on the native route; whether this
build can select that route is unknown.

When a threshold change takes effect on a custom-endpoint model, and why
it never reaches a hosted model: "Relaunch and when settings apply".
Agents do not edit the live `~/.grok/config.toml`.

## Sessions and transcripts

*Product: Grok Build. Layout verified 2026-12-10 on the daemon route
(F-13; baf2-5 section 2; 5929-3 Answer item 6; b2eb-1; baf2-6 report
"Tool names and event shapes"; baf2-8 find, 2026-12-10 12:14). Not
verified on Windows or Linux.*

**Session database.** Each session is `session.sqlite` under
`~/.grok/agent-host/` when `$GROK_HOME` is the default:
`$GROK_HOME/agent-host/sessions/<id>/session.sqlite` (F-13; baf2-5
section 2). The summary and the kept messages are in that file; the
pre-compaction messages stay in it (5929-3 A4). The documented
`updates.jsonl` and `compaction_checkpoints/` are not written. After a
manual compaction (not after an auto one) `grok-compactions` in the same
directory holds the compaction id (5929-3 Answer item 6).

**Transcripts.** `$AGENT_TRANSCRIPTS` is
`$GROK_HOME/agent-host/projects/<encoded workspace>/agent-transcripts/`
(b2eb-1 method). The session's own file is
`$AGENT_TRANSCRIPTS/<root session id>/<root session id>.jsonl`. Every
descendant's transcript is
`$AGENT_TRANSCRIPTS/<root session id>/subagents/<id>/<id>.jsonl`
(baf2-6 report, "Tool names and event shapes"). The launching agent's id
also gets a flat file,
`agent-transcripts/<launcher id>/subagents/<child id>.jsonl`, which is
the path the `Task` launch result prints. baf2-8 find, 2026-12-10 12:14,
`find` of `cb0ba0f5*` under the aitools `agent-transcripts` tree, for a
level-2 child launched by level-1 agent f50342af under root session
91343f5b, printed exactly those three: the directory
`agent-transcripts/91343f5b-.../subagents/cb0ba0f5-...`, the file
`agent-transcripts/91343f5b-.../subagents/cb0ba0f5-.../cb0ba0f5-....jsonl`,
and the flat file `agent-transcripts/f50342af-.../subagents/cb0ba0f5-....jsonl`.
Headless sessions may write no transcript file; the conversation is still
in `session.sqlite` (baf2-6 report, same section, citing baf2-5). Every
`transcriptPath` on a SessionEnd in the b2eb-1 probe existed on disk
(b2eb-1 (e)).

**How a delegate reads its parent's transcript.** Transcript lines follow
`{"role":"user"|"assistant","message":{"content":[...]}}` without a top-level
`"type"` field, so `read-session.py` and `read-session-full.py` print zero
exchanges on Grok Build logs (verified 2026-12-10). Inspect the JSONL
incrementally with `jq` or a targeted Python or Perl script rather than loading
the full file, addressing the root-session path below. When the parent is the
session, that file is
`$AGENT_TRANSCRIPTS/<root session id>/<root session id>.jsonl`.
When the parent is itself a subagent, that file is
`$AGENT_TRANSCRIPTS/<root session id>/subagents/<parent id>/<parent id>.jsonl`.
The flat `agent-transcripts/<launcher id>/subagents/<child id>.jsonl` is
the child's index under whoever launched it, not the file to read for the
parent. SubagentStart's
`transcriptPath` is the parent's transcript, and that event fires in the
parent, so the child does not receive the path unless its prompt gives it
(b2eb-1 (b)). To reach the parent without the file, `SendToAgent` with
agent_id "parent" (mission brief baf2-8, operational_learning). The
delegate's own id is `$GROK_SESSION_ID` (inside a child, that variable and
the event's `sessionId` are the child id; b2eb-1 (c)). No harness reader
for `session.sqlite` is named in the evidence: unknown.

## Memory (memory-v2)

*Product: Grok Build. The switch was verified 2026-12-10 in isolated
turns (2730-3 source table, memory row). The automatic topic notes are
from this session's brief. Not verified on Windows or Linux.*

Memory is off unless enabled (the 2.0.15 docs' default is false). It is
turned off by `--no-memory`, `GROK_MEMORY=0`, or `[memory_v2] enabled =
false`. With it on, the turn's context has the memory text and the
generated `MEMORY.md` index of the global scope and of the workspace
scope; a topic file's own text is not injected (2730-3, cases g3-mem-on
and g3-mem-on-flag). `inspect --json` does not show memory (2730-3 A8).

Grok Build memory (memory-v2) writes topic notes automatically from
sessions under `~/.grok/memory-v2/`, and docs-derived facts there can go
stale: two notes from session 91343f5b were corrected after the tests
(mission brief baf2-8, operational_learning; observed by baf2-8,
2026-12-10). Those notes are not evidence. Read 2730-3 or this file.

## Hooks in Grok Build

*Product: Grok Build, daemon route, `agent-host` 2.0.15, macOS,
2026-12-10 (F-7; b2eb-1; 2730-3 for which files are listed). The PR #205
(`v0.79.0`) Grok Build compatibility fixes were migrated into the Python
hook engine in PR #227 (`v0.97.0`, manifest v2.0 in
`shared/hooks/hooks-manifest.json`), dispatched via
`shared/hooks/dispatch.py` and registered by `scripts/register-hooks.py`
(via `setup-user-hooks`); they reach a machine's live hook configs on the
next `aitools` run (baf2-6 report, "Unknown or not tested"). Not verified
on Windows or Linux. Not Claude Code's hook behaviour.*

Hooks in `~/.claude/settings.json` run once the folder is trusted
(`compat.claude.hooks`; aitools is trusted). `~/.cursor/hooks.json` is
also a source (absent on 2026-12-10: 2730-3 O5; F-7; post-PR #227
`scripts/register-hooks.py` writes it natively when `~/.cursor` is present —
see "Cross-harness engine, Cursor native hooks, and Tier-2 adapters" below).
`$GROK_HOME/hooks/*.json` and a trusted project's `.grok/hooks/*.json`
are listed too (2730-3 source table). Grok sends its own tool name and
accepts the Claude name as an alias, plus snake_case aliases of the
camelCase keys (baf2-6 report, "Tool names and event shapes").

| Model calls | Payload `tool_name` | `tool_input` keys | Claude matchers that fire |
|-------------|---------------------|-------------------|---------------------------|
| Shell | `run_terminal_command` | `command`, `description` | `Bash` (also `Shell`) |
| Write | `write` | `file_path`, `content` | `Write\|Edit` |
| StrReplace | `search_replace` | `file_path`, `old_string`, `new_string` | `Write\|Edit` |
| Read | `read_file` | `target_file` | `Read\|Grep` |
| Grep | `grep` | `pattern`, `path`, `output_mode` | `Read\|Grep` |
| Glob | `list_dir` | `pattern`, `target_directory` | `*` only; a `Glob` matcher was not tested (b2eb-1 (a)) |
| Task (CallDynamicTool) | `spawn_subagent` | `description`, `prompt`, `background` | `Agent` (also `Task`) |
| Execute (`host.agent`) | `Execute` | `code` | `Execute` only |

`CallDynamicTool` never appears as a tool name. `Workflow` matches
nothing. The Glob tool (`list_dir`) fired only `*`, and a `Glob` matcher
was not tested (b2eb-1 (a)). `Bash` matches the Shell tool. `Write|Edit`
matches the Write tool and StrReplace. When probed on 2026-12-10 (pre-PR #205),
the legacy `delegation-duty-guard` hook did nothing on `Task` (its `Agent`
matcher fired on
`spawn_subagent`, then the script required `tool_name` `Agent` or `Task` and
exited 0; b2eb-1 (a); F-7), and `glossary-skill-guard` fired on Grep
(`tool_input.path`) while staying silent on Read (`tool_input.target_file`;
b2eb-1 (a)). PR #205 (`v0.79.0`, merged on `main`;
https://github.com/nobul-tech/aitools/pull/205) added `spawn_subagent`,
`target_file`, `Workflow|Execute` (`host.agent(` scoring), and a `path`
fallback. Post-PR #227 (`v0.97.0`), `shared/hooks/dispatch.py` normalizes
`spawn_subagent` and `file_path`/`target_file`/`path` in
`shared/hooks/ait_hooks/adapters/claude_code.py` for
`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py`,
`shared/hooks/ait_hooks/hooks/glossary_skill_guard.py`, and
`shared/hooks/ait_hooks/hooks/sh_file_fixup.py`, while `Workflow|Execute`
(`host.agent(` scoring) remains on the subprocess hook
`shared/hooks/legacy/workflow-delegation-guard.sh`.

**Events whose direct output reaches no model** (b2eb-1 capture; no aitools
hook was registered on them when probed; PR #205 `v0.79.0` introduced
`subagent-skills-list` and `compaction-handoff` on these events, now
dispatched via `shared/hooks/dispatch.py` to
`shared/hooks/ait_hooks/hooks/subagent_skills_list.py` and
`shared/hooks/ait_hooks/hooks/compaction_handoff.py`, with Grok Build
`PostToolUse` delivery declared for Tier-2 `grok-tui` in manifest v2.0).
The `/tool-ops` entry records the raw channel limits under
`contextInjection.hookChannels` and the registered hooks under `hooks`.

| Event | What was verified |
|-------|-------------------|
| SubagentStart | Fires in the parent, with `subagentId` (the child's id) and `subagentType`. `systemMessage`, top-level `additionalContext` and `hookSpecificOutput.additionalContext` reach no model (b2eb-1 (b)) |
| PreCompact, PostCompact | Trigger is `source` (`manual`; `auto` not reached), not `trigger`. PreCompact gets `transcriptPath`. Output reaches no model. A marker PostCompact writes, turned into `additionalContext` by the next PostToolUse, does reach the model (b2eb-1 (d)). That is the channel for `/handoff` around compaction |

Only a PreToolUse or PostToolUse `hookSpecificOutput.additionalContext`
reaches the model, including inside a subagent, attached to that tool's
result. It arrives with the child's first tool result, so a child that
makes no tool call never receives it (b2eb-1 (c)).

**SessionEnd** fires at every subagent's end as well as the session's,
with `subagentType` and the child's own `transcriptPath` (F-7; b2eb-1
(e)). The four `session_end` hook modules in
`shared/hooks/hooks-manifest.json` (dispatched via `shared/hooks/dispatch.py`)
are `shared/hooks/ait_hooks/hooks/session_archive.py`,
`shared/hooks/ait_hooks/hooks/harvest_session.py`,
`shared/hooks/ait_hooks/hooks/tool_ops_session_audit.py`, and
`shared/hooks/ait_hooks/hooks/harness_db_sessionend.py`. Carrying forward
PR #205 (`v0.79.0`), all four skip a subagent's own SessionEnd when
`subagentType` is set. Headless `claude -p` test runs fire the live
`session-archive` hook and archive into the dotprofile `sessions/` (the
dotprofile ignores `sessions/ccprobe/*.jsonl`, commit 779de58) (mission
brief baf2-8, operational_learning). That is Claude Code, not a Grok Build
probe: b2eb-1 did not run the live hook.

**Stop** also fires at session end. One Stop has `reason` `end_turn` at
the end of a turn; a second has `reason` `shutdown` at session end, and
its decision is ignored (b2eb-1 (g)). Without filtering, `command-channel-stop`
can lose a directive on that second Stop (F-7). In manifest v2.0
(`shared/hooks/hooks-manifest.json`), the three active Stop modules for
Claude Code and Grok Build (dispatched via `shared/hooks/dispatch.py`) are
`shared/hooks/ait_hooks/hooks/command_channel_stop.py`,
`shared/hooks/ait_hooks/hooks/intelligence_stop.py`, and
`shared/hooks/ait_hooks/hooks/compaction_handoff.py`; the older
`failure-mode-identity-stop` and `failure-mode-verify-stop` hooks are
retired (`retired[]` in manifest v2.0, `Q-HAK-1`) and no longer registered.
Carrying forward PR #205 (`v0.79.0`), all active Stop modules skip a Stop
whose `reason` is not `end_turn` (baf2-6 report, "What each hook does
now"). What `intelligence-stop` does in Grok Build: not probed.

**SessionStart modules**, same manifest (`shared/hooks/dispatch.py`):
`shared/hooks/ait_hooks/hooks/session_start_init.py` (consolidating legacy
`scratch-init` and `harness-db-sessionstart`),
`shared/hooks/ait_hooks/hooks/session_catchup.py`,
`shared/hooks/ait_hooks/hooks/dashboard_serve.py`, plus
`shared/hooks/ait_hooks/hooks/compaction_handoff.py` (`session_source:
"compact"`, Claude Code only).
The SessionStart event fires for a main session (`source` `new` or `load`),
never fires for a child, does not fire after compaction (so the `compact`
registration serves Claude Code while Grok Build delivers the
post-compaction note on `PostToolUse`), and its output
reaches no model (b2eb-1 (b), (d), (e)). What the unmatched SessionStart
modules do in Grok Build: not probed.

`/handoff` is in a main session's skills list when
`~/.claude/skills/handoff/` is present, and absent from a subagent's
context (b2eb-1 (f)). A subagent runs it only from its prompt or from a
hook. Carrying forward PR #205 (`v0.79.0`),
`shared/hooks/ait_hooks/hooks/subagent_skills_list.py` (delivered on the
child's first tool call) and
`shared/hooks/ait_hooks/hooks/compaction_handoff.py` (the note rides the
next PostToolUse, because PreCompact and PostCompact output is dropped)
run via `shared/hooks/dispatch.py`; in manifest v2.0 their `post_tool_use`
entries (`subagent-skills-list-grok`, `compaction-handoff-post-tool`) are
scoped to Tier-2 `grok-tui` (and `cursor` for `compaction-handoff-post-tool`)
rather than Claude Code's `Write|Edit`-gated `PostToolUse`, so native Grok
Build `PostToolUse` delivery awaits the Tier-2 adapter under
`shared/hooks/ait_hooks/adapters/`.

**Cross-harness engine, Cursor native hooks, and Tier-2 adapters (post-PR
#227, `v0.97.0`).** `scripts/register-hooks.py` (invoked by
`setup-user-hooks`) reads `shared/hooks/hooks-manifest.json` (v2.0) and
registers `shared/hooks/dispatch.py` for Tier-1 harnesses (`claude-code`,
`antigravity`, `cursor`), keeping
`shared/hooks/legacy/workflow-delegation-guard.sh` (`runner: "subprocess"`,
matcher `Workflow|Execute`) as the sole legacy shell hook. For **Cursor
IDE / Agents Window** (`Q-HAK-3`), `scripts/register-hooks.py` writes
native `~/.cursor/hooks.json` (`version: 1`, flat handler arrays,
`PreToolUse` checks defaulted to `"observe"` per
`.claude/rules/hook-rollout.md`) via
`shared/hooks/ait_hooks/adapters/cursor.py`. To prevent duplicate hook
execution when Cursor or Grok Build also loads `~/.claude/settings.json`
via third-party compatibility, `shared/hooks/dispatch.py` invokes
`shared/hooks/ait_hooks/dedup.py` (`should_skip_compat_duplicate()`,
reading `~/.aitools/hooks/.deployed-harnesses.json` and checking
`CURSOR_*` and `GROK_HOOK_EVENT` signals) so compat invocations no-op
whenever the native harness is registered. Live real-`HOME` Cursor hook
canary verification (Wave 3 Task 14) is **pending commander real-`HOME`
execution** (not yet run). Manifest v2.0 also declares Tier-2 metadata for
native `grok-tui` (`~/.grok/hooks/aitools.json`), `codex`, and
`gemini-cli`; their concrete adapters will live under
`shared/hooks/ait_hooks/adapters/` once implemented and merged (until a
native `grok-tui` adapter ships, Grok Build continues executing harness hooks
through `~/.claude/settings.json` compatibility via
`shared/hooks/ait_hooks/adapters/claude_code.py`).

## Account-level rule

*Product: Grok Build. Verified 2026-12-10 (2730-3 source table;
F-10). Not verified on Windows or Linux.*

The account-level rule "General questions: answer first, then build"
survives every switch, including every Claude and Cursor compat cell off.
It was in every turn's stored context and in no fixture file. Its source
is undocumented (F-10; 2730-3 section 8). 2730-3's guess, Cursor-account
User Rules delivered with the login, is unverified. Do not treat a copy
of the sentence in a rule file as the thing that loads it.

## User-level rules

*Product: the Cursor IDE, and the Cursor CLI (Node bundle 2026.05.21) as it
was before it became Grok Build. Not maintained by the Grok Build work
(GB-1), except "Harness deployment" below. Grok Build also reads
`~/.cursor/rules`, behind the `compat.cursor.rules` setting, but loads it
differently ("Context sources and switches";
`plans/grok-build-context-management.md` F-10; baf2-4 report,
"Objective 3").*

| Item | Value | Source |
|------|-------|--------|
| Location | `~/.cursor/rules/` (Windows: `%USERPROFILE%\.cursor\rules\`) | cursor.com/help/customization/rules.md, "Where are rules stored?" (2026-10-22) |
| Format | `*.mdc` with a leading `---` frontmatter block | cursor.com/docs/rules.md "Rule file structure"; loader code |
| Plain `.md` | ignored | same |
| `.mdc` without frontmatter | skipped silently | loader code (frontmatter parser returns null) |
| Reach | workspaces under the home directory only | loader code (ancestor walk) |
| Sync | none (stays on the machine) | help page |

Verbatim (help page): "**User rule files** in `~/.cursor/rules` (Windows:
`%USERPROFILE%\.cursor\rules`) stay on the machine and do not sync."

"User Rules" set in **Customize → Rules** are a different thing. They are stored
on the Cursor account, not in files. cursor.com/docs/skills.md ("User rules are
also not migrated since they are not stored on the file system") refers to them.

### Loading behaviour

Cursor IDE 3.13.10 (`extensions/cursor-agent-exec/dist/main.js`) and CLI
2026.05.21-f84ab11 (`index.js`) share `LocalCursorRulesService`.
`loadRulesFromDirAndAncestors` starts at the workspace directory and walks up
to the filesystem root. At each directory it loads:

- `<dir>/.cursor/rules/**/*.mdc`
- `<dir>/AGENTS.md`
- `<dir>/CLAUDE.md` and `<dir>/CLAUDE.local.md`, only when third-party
  extensibility is enabled

There is no separate home lookup. `~/.cursor/rules` applies because `~` is an
ancestor of the workspace. A workspace outside `~` (`/tmp/x`, `C:\repos\x`)
does not see user rule files.

### Frontmatter to rule type

| Frontmatter | Type |
|-------------|------|
| `alwaysApply: true` | always included |
| `globs:` (comma string or YAML list) | auto-attached when a matching file is in context |
| `description:` only | agent decides when relevant |
| none of these | only when @-mentioned |

### Glob anchoring

Cursor IDE 3.13.10 (`rL` / `aL` in `cursor-agent-exec/dist/main.js`) matches a
relative glob against the file path relative to the directory that owns
`.cursor/rules`. For a user rule file, that directory is the home directory. An
absolute glob is matched against the full path. So a user rule with
`globs: scripts/**` attaches only to `~/scripts/...`. Use `**/scripts/**` to
match `scripts/` inside any repo under `~`. The CLI's anchoring is unknown,
because its bundle has no client-side matcher. `**/` is correct under either
anchor.

Inline `globs:` values are split on commas, so `*.{ts,tsx}` breaks. Use a block
list with indented `  - ` items; items at column 0 are not read.

### Harness deployment

*Product: both. The fan-out writes the files the Cursor IDE reads and that
Grok Build reads while `compat.cursor.rules` is on; with it on, the five
user rules load twice in Grok Build (F-5). The commander's decision GB-7
is to turn it off (`profile.json` `grok.config` deployment to
`~/.grok/config.toml` landed in PR #211, `v0.80.0`).*

`setup-user-cursor` step 4 fans `~/.aitools/rules` out here: every
non-retired rule (`shared/rules/` only since R-8, superseding R-6's source
list — aitools `.claude/rules/` stays project scope and dotprofile
`claude/rules/` is not a harness source, with earlier `aitools`/`dotprofile`
entries retired in `.aitools-rules-manifest`; `@reference/rules.md` R-6,
R-8). It converts each Claude Code `<name>.md` to `<name>.mdc`:

- A rule without frontmatter gets `alwaysApply: true`.
- A Claude Code `paths:` key (any form) becomes an anchored `globs:` block
  list (`**/<pattern>`) with `alwaysApply: false`.
- A converted file that Cursor would misparse (a `---` inside a frontmatter
  value) is reported as a warning.

## Ignore files and agent file tools

*Product: the Cursor IDE (3.30.14, Windows 11). Not maintained by the Grok
Build work (GB-1). Whether Grok Build applies `.cursorignore` to its file
tools: unknown, not tested.*

Verified 2026-11-14 on Cursor IDE 3.30.14 (Windows 11, x64) in the aitools
workspace: each file tool was run on `.scratch/` before and after `.scratch/`,
`*.log` and `*.tmp` were removed from aitools `.cursorignore` (commander,
2026-11-14), and a delegate re-ran the after-test independently the same day.
`.gitignore` listed all three throughout.

| Behaviour | Observed | Source |
|-----------|----------|--------|
| `.cursorignore` blocks the agent's file tools, not only indexing | Write: `Read permission denied: <path>`. Read: `Error: Permission denied`. Grep: `Error running tool: Path '<path>' is filtered out by .cursorignore`. Glob: no error; the ignored files are left out of the result | test; ignore-file.md |
| `.gitignore` and Cursor's default ignore list do not block Read, Write or StrReplace | After the removal, all three work on `.scratch/` files ending `.md`, `.log`, `.tmp`, `.txt` and `.py`, although `.gitignore` lists `.scratch/`, `*.log` and `*.tmp` and the default list has `*.tmp` | test |
| Search honours `.gitignore` | Glob and Grep from the workspace root find nothing under a git-ignored directory. Pointed at that directory, they return its files except those matching a `.gitignore` file pattern (`*.log`, `*.tmp` here). In the workspace, Grep given a single file's path searches it, ignored or not | test; ignore-file.md |
| Outside the workspace (a git worktree under `~/.cursor/worktrees/`), only Grep applies that repo's `.cursorignore`, and it keeps the version it first saw | Read and Write worked in the worktree's `.scratch/` while the worktree's `.cursorignore` listed `.scratch/`. After that file was changed to drop `.scratch/`, Grep still refused `.scratch/` files there (`filtered out by .cursorignore`), while a file ignored only by `.gitignore` was searchable | test |
| The terminal and MCP tools are outside these controls | The Shell tool listed and read `.scratch/` while every file tool was blocked | test; ignore-file.md |
| Agents cannot change `.cursorignore` with the file tools | `Write permission denied: <path>: Blocked by permissions configuration`, for the workspace's file and for the copy in a git worktree outside the workspace, with an empty `permissions` block in `~/.cursor/cli-config.json` | test; security.md |

Verbatim, cursor.com/docs/reference/ignore-file.md (read 2026-11-14):
"Cursor blocks access to files listed in `.cursorignore` from: Code
accessible by Agent and Tab; Code accessible via @ mention references". "The
terminal and MCP server tools used by Agent cannot block access to code
governed by `.cursorignore`". "Cursor automatically ignores files in
`.gitignore` and the default ignore list below. Override with `!` prefix in
`.cursorignore`." (The `!` override is documented; not tested here.)

Verbatim, cursor.com/docs/agent/security.md (read 2026-11-14): "Agents can
modify workspace files without approval, except for configuration files."
"Configuration files (like workspace settings) need your approval first."

What the harness does with this:

- Do not add to `.cursorignore` a path an agent must read or write. The
  session scratch directory (`/scratch` skill) and its `*.log` and `*.tmp`
  files were removed from it for this reason (commander, 2026-11-14); the
  paths it still lists that agents need are under "Known gaps".
- Read and write scratch files by absolute path. To list a scratch directory,
  use the shell: from the workspace root, Glob and Grep skip git-ignored
  directories, and inside one they skip files that match another
  `.gitignore` pattern.
- A change to `.cursorignore` needs the user's approval. With the
  commander's order in the prompt, the agent makes the change with the shell
  and reports that it did.

## Agent modes

*Product: the Cursor IDE agent (Windows, 2026-11-13). Not maintained by the
Grok Build work (GB-1); Grok Build's permission modes are not covered here.*

- **Ask mode** runs shell commands under a read-only sandbox. On a Windows
  machine without a sandbox backend, every Shell call fails with: `Terminal
  unavailable: this machine cannot enforce the 'workspace_readonly' sandbox
  policy this command requires, because no working sandbox backend is
  available (Windows sandbox helper only provides network proxy, not
  filesystem isolation).` (2026-11-13). Read-only commands such as `git log`
  fail too; switch to Agent mode for anything that needs a shell.

## Known gaps

*Product: the Cursor IDE and the Cursor CLI before the switch. Not
maintained by the Grok Build work (GB-1). The first gap does not hold for
Grok Build: it loads `~/.cursor/AGENTS.md` (84 KB) into every session and
subagent, behind `compat.cursor.agents` (F-2, F-10).*

- `~/.cursor/AGENTS.md` (the relay mirror written by `aitools` / install step
  22) is not read by the rules loader in either bundle. The loader reads
  `<ancestor>/AGENTS.md`, that is, `~/AGENTS.md`.
- Live canary not yet run (needs `agent login`).
- aitools `.cursorignore` still lists `harvesting/`, `.claude/worktrees/` and
  `.aitools/channel/*-full-session.md`. So a Cursor agent cannot read
  harvested artifacts (`/harvest` skill) or the full session transcripts that
  `.aitools/channel/CLAUDE.md` tells agents to load, and cannot edit files in
  a worktree under `.claude/worktrees/`, with the file tools. A worktree
  outside the workspace (for example under `~/.cursor/worktrees/`) is
  reachable by Read and Write; Grep there follows the worktree's own
  `.cursorignore` (see the table above). Open (2026-11-14).

## Doc access

*Product: the Cursor IDE (cursor.com docs). Grok Build's docs are at
docs.grok.com (the cursor.com CLI pages redirect there with HTTP 308) and in
the local `~/.grok/docs/user-guide/`, whose content depends on which binary
last ran (F-11; section "Docs sets"); the method is in the `/tool-ops`
entry `grok-build`, `docAccess`.*

Use the chrome-devtools skill. Every docs page has a `.md` variant listed in
https://cursor.com/llms.txt (`/docs/<page>.md`, `/help/<area>/<page>.md`).
Fetch it in-page for verbatim text. Do not use WebFetch for content that
feeds source-of-truth files (registries, rules, references).

## Verification (manual canary)

*Product: written for the Cursor CLI before the switch; never run. `agent`
is now Grok Build (F-12): never run it against the real home; run any
canary only under the isolation in F-15
(`env -i HOME=<iso> GROK_HOME=<iso>/.grok PATH=/usr/bin:/bin:/usr/sbin:/sbin`).*

Requires `agent login`. Run from a workspace under `~`:

```bash
mkdir -p ~/.cursor/rules ~/hcursor-canary-ws
printf -- '---\nalwaysApply: true\n---\nThe secret token is AITOOLS-CANARY-MDC-7Q4.\n' > ~/.cursor/rules/aitools-canary.mdc
cd ~/hcursor-canary-ws
agent -p --trust --mode ask "Do not use any tools. Print every token in your rules that starts with AITOOLS-CANARY-, or NONE."
rm ~/.cursor/rules/aitools-canary.mdc
```

Expected result: `AITOOLS-CANARY-MDC-7Q4`.

## Cross-References

- Tool-ops registry metadata: `/tool-ops` skill (key `grok-build`, former key `cursor`)
- Tool registry metadata: `/tool-registry` skill (key `grok-build`)
- Grok Build context management plan & decisions (GB-n, F-n): `plans/grok-build-context-management.md`
- Claude Code operational reference: `reference/tool-ops-claude-code.md`
- Antigravity operational reference: `reference/tool-ops-antigravity.md`
- Google Chrome (`chrome-devtools-mcp`) operational reference: `reference/tool-ops-google-chrome.md`
- Hook manifest: `shared/hooks/hooks-manifest.json`
- Hook dispatcher, adapters, and registration: `shared/hooks/dispatch.py`,
  `shared/hooks/ait_hooks/adapters/`, `shared/hooks/ait_hooks/dedup.py`,
  `scripts/register-hooks.py`
