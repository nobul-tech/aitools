# 2730-4-reload report v1.0: when a changed Grok Build setting takes effect

**Intent**: **Purpose**: a sourced table of when each changed Grok Build setting takes effect (next session on a
running service, new client process, or only after the background service restarts), and a safe relaunch
procedure for Jose after a deploy. **Scope**: this Mac, Grok Build 2.0.15 (unified, daemon route), the docs
shipped with it, isolated `GROK_HOME`/`HOME` tests under
`/Users/new-jose/repos/aitools/.scratch/session-2730-4-rld/`. NOT the Cursor IDE. NOT which file or key wins
(2730-2). NOT what a setting does (baf2-5, 2730-3). **Audience**: baf2-4-settings-source, the session
commander, mission baf2-7-profile-deploy.

v1.0, 2026-12-10, mission 2730-4-reload (delegated by baf2-4-settings-source, agent 0d1b375b...2730).
Docs read from the isolated copy
`/Users/new-jose/repos/aitools/.scratch/session-2730-4-rld/gh-a/docs/user-guide/` (extracted 10:00:17 local by
2.0.15, read 10:00-10:05). Evidence files are in that scratch dir unless a path says otherwise.

## Bottom line

1. **Jose's live setup has no shared background service.** Each `agent` window starts a daemon of its own, and
   that daemon stops when the window closes. So on this machine, quitting a window and starting a new one *is*
   restarting the service, and every setting is read fresh. (`features.shared_daemon` and `cli.use_leader` are
   unset in `~/.grok/config.toml`; the remote `leader_mode` and `shared_daemon_enabled` are `null` in
   `~/.grok/agent-host/daemon-53579-e50fe527b31073e7-53579.remote-settings.json`; docs 26-config-reference.md
   `features.shared_daemon`: "Default false ... off gives each window a daemon of its own".)
2. **`grok -p` and `grok agent stdio` always run their own daemon, even with leader mode configured.** Every
   setting applies on their next run. (Test c1: session served by `daemon-3931`, the client's pid, despite
   `shared_daemon = true` and `--leader-socket`; test a1, stderr: "warning: ignoring --leader: with Grok's
   background service it only works when opening the interactive TUI"; docs 14-headless-mode.md:825 "each
   headless run starts its own daemon".)
3. **If leader mode is ever turned on** (shared daemon across TUI windows), most settings still apply to the next
   session that joins the running service: hook files, `features.cursor_hook_entries`, `compat.*`,
   `ui.permission_mode` and `[models] default` (tests B2-B5, B9). Settings read when the service starts do
   not: `features.daemon_feedback_drafts` (test B6, confirmed by R1) and `subagents.max_depth` (B7, R2, R3).
   Those need every window closed and the service gone before a relaunch.
4. **A window whose environment differs from the window that started the shared service never joins it**: it
   runs a daemon of its own. So a `GROK_*` variable set on one client never reaches the running service, and
   neither does any other environment difference. (B1, B8, W2 screens: "[features] shared_daemon: the shared
   background service started with another environment than this window's, so this window runs a background
   service of its own".)

## Process architecture (read-only `ps` and socket listings, 09:59-10:01 local)

| PID | Parent | Started | What |
|---|---|---|---|
| 53579 | 48366 (`-bash`, Terminal.app login shell 48365) | 08:51:39 | `agent`: Jose's Grok Build TUI window, session 91343f5b... (`~/.grok/active_sessions.json`: `"pid": 53579`) |
| 53581 | 53579 | 08:51:40 | `grok-agent-host-supervisor` (`/bin/sh -c ...`) for the socket `~/.grok/agent-host/daemon-53579.sock` |
| 53582 | 53581 | 08:51:40 | the daemon: `~/.grok/runtime/2ed51747.../node/bin/node ... host-dist/bin/xai-grok-agent-host.cjs --listen unix:///Users/new-jose/.grok/agent-host/daemon-53579.sock --blobs-dir /Users/new-jose/.grok/agent-host --stop-on-stdin-close --local-loop ... --grok-host-server /Users/new-jose/.local/bin/agent` |
| 78147, 80302 | 53582 | 09:48, 09:49 | deno isolates (`.../deno/bin/deno run ... agent-host/repl/isolate-53582-...`): the session's Execute cells |
| 34423 | 1 (launchd) | 05:55:44 | `grok-agents`: the **Cursor IDE's** agent-host daemon (`~/.grok/agent-host-daemon/daemon.log` line 4: started with `--sandbox-helper /Applications/Cursor.app/...`; `daemon.json` `"cursorVersion":"3.34.8"`). Not part of the CLI session; out of scope; not touched |

- No leader: no `~/.grok/leader.sock` and no `grok agent leader` process (`ls -la ~/.grok`, `ps`).
- The daemon socket is named after the client pid (`daemon-53579.sock`), and the daemon runs with
  `--stop-on-stdin-close` as a child of the window, so it ends with the window. Docs 26-config-reference.md
  `features.history_tree`: "A window's own service stops with the window."
- What a new `grok` launch attaches to on this machine: nothing running. A new TUI window, a `grok -p` run or a
  `grok agent stdio` process each start their own daemon (isolated tests c1, a1, t1, b1, b8: each session was
  served from `gh-L/agent-host/daemon-<client pid>.sock`, see `which.pl` output in this report's evidence).
- Isolated daemons whose `GROK_HOME` path is long put their socket under
  `/var/folders/9q/3zys2rys7tn7yfwk75kp2h4m0000gn/T/grok-501/` (seen for other missions' homes in `ps`).
- Leader mode, when on (isolated tests): window `grok --minimal` (e.g. 46265) spawns `grok agent leader` (46281),
  which runs the supervisor (46308) and the shared daemon (46309) on `$GROK_HOME/agent-host/daemon.sock` with
  `daemon.sock.leader.sock` beside it. A leader spawned by a short-lived window is reparented to launchd (40932,
  ppid 1). The service stopped about 10 s after the last window left (`waitclean.sh`: "clean after 10 s", twice),
  as docs `features.shared_daemon_keep_alive` describe for keep-alive off.

## How the tests ran

- Every grok process ran with a complete replacement environment: `env -i HOME=<scratch>/home-<x>
  GROK_HOME=<scratch>/gh-<x> PATH=... TERM=... LANG=...` (`g.sh`, `cl.sh`, `leader-L.sh`), or a Python
  `subprocess` `env=` dict with only those keys (`acp.py`, `tui.py`). No live `GROK_*`/`CURSOR_*` variable
  reached them. The 27 names this delegate's shell inherits are recorded in `inherited-env-names.txt`.
- Leader mode can only be joined by the interactive TUI (see Bottom line item 2), so the shared-service tests
  drive the TUI in a pseudo-terminal: `tui.py` runs `grok --minimal "<prompt>"` with
  `AGENT_CLI_EXIT_ON_COMPLETION=true`, so the window exits after its turn. A holding window (W3, then W4) keeps
  the shared service up while prompt windows B1... run one at a time, with one setting changed between them.
- Home `gh-L` config at service start (W3): `[models] default = "claude-haiku-5-5"`, `[ui] permission_mode =
  "always-approve"`, `[features] shared_daemon = true`, `[cli] use_leader = true`; hooks v2 in
  `home-L/.claude/settings.json` (UserPromptSubmit) and `home-L/.cursor/hooks.json` (Cursor `preToolUse` entry,
  no `hooks` list). Each test changes one thing with `cfg.pl` / `hooks.pl`.
- Canaries: the serving daemon and the turn's model come from the daemon logs (`which.pl`, `b.sh`: the
  `Selected Agent Host turn runtime {... "modelId" ...}` line); the hook canaries are lines appended to
  `hook-canary.log` / `cursor-canary.log`; the permission mode is the TUI status-line label; the tool set is the
  daemon's `Local loop mode tool set {... "dynamicTools":[...]}` line.
- Model: haiku only, about 18 TUI/headless sessions (B7, R2 and R3 each also ran one Task subagent).

## Table: when a changed setting takes effect

Columns: **next session, same service** = a new window that joins the already-running shared service (leader
mode); **new client process** = a new window, `grok -p` run or `grok agent stdio` process that runs its own
daemon (Jose's live setup, and every headless run); **service restart** = only after every window has left and
the shared service has stopped. In Jose's live setup (no leader mode) a new window is also a service restart,
so every row applies on a new window. Route: every test ran on the daemon route (Grok Build 2.0.15
`[unified]`); the native/shell route was not tested.

| Setting | Applies on | Evidence (test and output, or docs path and section; route) |
|---|---|---|
| Hook file contents (`~/.claude/settings.json` hooks; same for `~/.cursor/hooks.json`) | next session, same service | Tested. W3's service started with hooks v2; b2a logged `claude-hook-v2 e36781cf...`; after `hooks.pl L v3`, b2 on the same daemon (`daemon-7834830122d1ac97.log`) logged `claude-hook-v3 c9d12555...`. Docs 10-hooks.md "Mid-Session Reload": `/hooks` then `r` "re-reads every hook source" (not tested). Daemon route, TUI, leader mode |
| `features.cursor_hook_entries` | next session, same service | Tested. Off: daemon log "hook not loaded: ... .cursor/hooks.json" and no canary line (b2). Set true: b3 on the same daemon wrote `cursor-entry-v3` to `cursor-canary.log`. Set back off: b5 wrote none (count stayed 2). Docs 26-config-reference.md: "Read when a session loads its hooks." Daemon route |
| `compat.claude.hooks` (one `compat.*` key) | next session, same service | Tested. Set false: b5 (session c61fa57d) on the same daemon has no line in `hook-canary.log`; sessions before and after it do. Daemon route |
| `ui.permission_mode` | next session, same service | Tested. `always-approve`: B1-B3 status line `· always-approve ·`. Set `"ask"`: B4 and B5 on the same daemon show no mode label (unset shows `auto-review`, t1). Docs 26-config-reference.md: "Permission mode new sessions start in". The `touch` still ran under ask in B5 with no hook to allow it: see Observations. Daemon route, TUI |
| `[models] default` (config file) | next session, same service | Tested. Set `claude-haiku-4-5`: b9 was served by the **shared** daemon with model `claude-4.5-haiku-thinking` (catalog id of `claude-haiku-4-5`); before it, the same daemon ran `claude-haiku-5-5`. Docs: "Model used for new sessions". Docs `features.shared_daemon` say a joining window shares only a daemon "started with its own ... starting model"; a changed config default did not stop b9 from joining. Daemon route |
| A `GROK_*` variable on the client (tested: `GROK_DEFAULT_MODEL`) | new client process (never reaches a running shared service) | Tested. b8 with `GROK_DEFAULT_MODEL=claude-haiku-4-5`: screen "[features] shared_daemon: the shared background service started with another environment than this window's, so this window runs a background service of its own"; served by `daemon-65745-...` with `claude-haiku-4-5`. Same refusal for any environment difference (B1, W2: `AGENT_CLI_EXIT_ON_COMPLETION`). Docs `features.shared_daemon`: "...shares only a daemon that was started with its own model route, starting model, `GROK_CONFIG_PATH` file and environment". `GROK_*` on `grok -p` applies to that run (own daemon). Daemon route |
| `features.daemon_feedback_drafts` | service restart | Tested. Set false with W3's service running: b6 and b9 turns still offered `SendFeedback` (per-turn tool sets: `a26bc15c ... SF`, `da512280 ... SF`). A fresh daemon read it: b8's own daemon `toolsets=2 withSendFeedback=0`. After W3 closed and the service stopped, r1 on W4's new service: `withSendFeedback=0`. Docs: "Read when Grok's background service starts, so a change applies after a restart". Daemon route |
| `subagents.max_depth` | service restart | Tested. Set 1 on W3's running service: b7's child turn (924e6b6c) was still offered `Task` (b7 output: `turn conversation=924e6b6c...` / `toolset ... Task OFFERED` twice). W4's service started with 1: r2's child (36880cea) first tool set `Task ABSENT`. Set back to 5 on that running service: r3's child (c6cfc7b3) still `Task ABSENT`. Docs give no timing for this key. Daemon route |
| `session.auto_compact_threshold_percent` | unknown (treat as service restart) | Not tested for timing (baf2-5 owns compaction). `grok inspect --json` shows only the contributing file (`configSources.layers: [{"role":"user","path":".../gh-a/config.toml"}]`), never key values (`a-cfg100-inspect.json`). Docs give no timing note. baf2-5 recon R4: the daemon reads compaction keys per model table |
| `features.shared_daemon`, `cli.use_leader` | new client process (read at window launch) | Docs: `features.shared_daemon` "Read at launch". Tests: the leader mode of each window followed its config at launch (t1, wA2, W3) |
| `features.history_tree`, `idle_root_unload`, `ask_local_reads`, `daemon_feedback_drafts`, `proc_protection` (Linux), `send_feedback_tool` (on) | service restart | Docs 26-config-reference.md rows: "Read when Grok's background service starts" / "the background service when it starts" / "takes either from its next start"; `history_tree`: "The service that windows share takes it from the window that starts it and keeps it until it stops". Only `daemon_feedback_drafts` tested |
| `features.shared_daemon_keep_alive`, `features.cursor_relay_login` | service restart (leader start) | Docs: "Read when the leader starts". Docs only |
| `auto_mode.classifier_model`, `classify_timeout_ms`, `reasoning_effort`, `prompt_type` (model endpoint, daemon route) | service restart | Docs `auto_mode` section: "apply from the next time Grok's background service starts". Docs only |
| `auto_mode.enabled`, `ui.remember_tool_approvals`, `features.send_feedback_tool` (off) | next prompt (with exceptions) | Docs: "a file change to `enabled` applies at the next prompt or session open"; `remember_tool_approvals`: "a change applies at the next prompt, except that Grok's background service keeps the value it started with ... in its own check"; `send_feedback_tool`: "Off applies at the next prompt". Docs only |
| `ui.follow_up_behavior`, `features.dashboard_workspace_mode`, `inline_turn_status`, `keybindings`, `subagent_bundle`, `network.http_compatibility`, `workflows.runtime`, `features.resume_*`, `ui.screen_mode`, `ui.timestamp_format` | new client process (read at launch) | Docs rows: "Read at launch" / "Read when the TUI launches" / "Restart required"; `follow_up_behavior`: "applies to that window's follow-ups at its next start". Docs only |
| `toolset.web_search.*`, `toolset.ask_user_question.*` | next session | Docs 05-configuration.md: "Config is read at session start ... changes don't apply mid-session"; ask_user_question: "changes apply to newly started sessions". Docs only |
| `keys.vim` | immediately (all sessions of the process) | Docs 05-configuration.md "Vim keys": writes the key "and applies it to every future pager session ... in the same process". Docs only |
| Remote `experiments` list | new client process | Docs `experiments`: "Every grok process reads that file once, when it first loads config, so a change takes effect at the next launch". Docs only |
| `features.model_list_refresh` (the model list itself) | about once a minute (timer) | Docs: list changes reach open sessions "without a restart", some only after three reads in a row. Docs only |

## Safe relaunch procedure for Jose after a deploy

For the live setup verified today (no leader mode: each window owns its daemon):

1. Let running turns, subagents and workflows finish, or accept losing them: quitting outside leader mode stops
   the window's background service and the work in it (docs 04-slash-commands.md:474, "When Grok's background
   service stops before a run finishes, as it does when you quit outside leader mode").
2. Quit **every** Grok Build window (`agent` / `grok` TUI) in every terminal. Each one keeps the daemon it
   started with, and that daemon keeps the settings it read at its start (architecture above; `subagents.max_depth`
   and `daemon_feedback_drafts` tests).
3. Check that no Grok Build daemon of the real home is left:
   `ps -axo pid,ppid,command | grep -F 'xai-grok-agent-host.cjs --listen unix:///Users/new-jose/.grok/agent-host/'`
   and `ps -axo pid,command | grep -F 'grok agent leader'` should print nothing (ignore `grok-agents`, the Cursor
   IDE's daemon, and anything under `/repos/aitools/.scratch/`). A leftover line names a window you missed.
4. Start a new window as usual (`agent`). Its new daemon reads every file fresh: `~/.grok/config.toml`,
   `~/.claude/settings.json`, `~/.cursor/hooks.json`, rules and skills.
5. Verify in the new window: the status line shows the model and permission mode (`always-approve`, `auto-review`,
   or no label for ask); `/hooks` lists the loaded hooks with any load errors. From a shell, `grok inspect` lists
   the config files that contributed (only Jose runs this against the real home; agents run grok only isolated).

Shortcuts: a change to hook files alone can be picked up in an open window with `/hooks`, then `r` (docs
10-hooks.md "Mid-Session Reload"; not tested). `grok -p` runs need no relaunch: each run starts its own daemon.

If baf2-7 ever turns on leader mode (`features.shared_daemon`, `--leader`), add:

- After step 2, wait until the shared service is gone: about 10 s after the last window leaves with keep-alive
  off (tested twice), up to 12 h with `features.shared_daemon_keep_alive` and work still running (docs). Check
  with the `ps` lines in step 3, or Jose's own `grok leader list`. `grok leader kill` stops it at once but "ends
  running turns in every window" (docs 17-sessions.md:188); Jose's call only.
- Start the first window from the shell environment every later window will use. A window launched from a
  different environment (another terminal profile, an IDE terminal, an extra exported variable) runs a daemon of
  its own and says so on screen (B1, B8, W2).

## Assumptions: end states

- **A12** (a new `grok` process attaches to the running leader/daemon, so leader-start settings don't change for a
  new process): **falsified for this machine.** No leader runs; each window, headless run and stdio process starts
  its own daemon (architecture; c1, a1, t1). Only in leader mode does a new TUI window attach, and only when its
  environment matches the window that started the service (B1r, B2-B9 joined; B1, B8, W2 did not). A
  hand-started `grok agent leader` was not joinable at all (t1: "nothing tells whether the shared background
  service started with this window's model route and environment, so this window runs a background service of its
  own").
- **A13** (the docs' "Read when ..." notes are complete and accurate for this build): **partly verified, falsified
  as complete.** Verified: `cursor_hook_entries` "Read when a session loads its hooks" (B3), `daemon_feedback_drafts`
  "Read when Grok's background service starts" (B6, R1), the 10 s grace (twice). Not complete:
  `subagents.max_depth` has no timing note and needs a service restart (B7, R2, R3). Not as written: the
  `shared_daemon` note on "starting model" did not stop a window with a changed `[models] default` from joining (B9).
- **A14** (model, permission_mode, compaction threshold, compat.* and hooks take effect for a new session without a
  service restart): **verified for `[models] default`, `ui.permission_mode`, `compat.claude.hooks`, hook files and
  `cursor_hook_entries` (B2-B5, B9); unverified for `auto_compact_threshold_percent`.** Related: `subagents.max_depth`
  does need a restart.

## Unknown

- `session.auto_compact_threshold_percent` (and per-model compaction keys): when they are read. Not testable without
  driving a compaction (baf2-5 scope).
- A new session in an already-open window (`/new`) and the next turn in an open session: not tested. "Next session,
  same service" in the table means a new window process joining the running service, so a client-side read at
  window launch is not separated from a per-session read by the service.
- Whether `cli.use_leader = true` is required for TUI leader mode. With it and no `--leader-socket`, windows
  shared (W3/W4). wA2 (`--leader-socket <custom path>`, no `use_leader`) refused with "nothing tells...". t3 (no
  `use_leader`, no `--leader-socket`) printed no refusal, but which daemon served it was not recorded (the shared
  daemon's log is rewritten at each start). Docs say `use_leader = true` "turns nothing on here".
- Whether the Cursor IDE's `grok-agents` daemon (34423) reads `~/.grok/config.toml`; relaunching CLI windows does
  not restart it. Out of scope.
- The native/shell route: not tested (all evidence is the daemon route).
- docs.grok.com: not read; the local 2.0.15 docs copy was the docs source.

## Observations

- Under `ui.permission_mode = "ask"` the TUI ran `touch b5.txt` with no approval card and no hook allowing it (B5).
  What ask allows is 2730-2/2730-3 scope; flagged for them.
- The Claude `UserPromptSubmit` hook also fires for Task subagent sessions: `hook-canary.log` has lines for the child
  sessions 924e6b6c, 36880cea, c6cfc7b3. Relevant to baf2-6 (hooks).
- `grok inspect --json` reports contributing config files, hooks, skills and compat cells, but no key values, so it
  cannot confirm a setting's value (`a-cfg100-inspect.json`).
- The shared daemon's log (`daemon-7834830122d1ac97.log`) keeps its name across service starts and is rewritten at
  each start, so evidence from an earlier service instance must be captured before a restart.
- In t4's debug log, `Connected ... use_leader=true` is followed by `leader mode resolved use_leader=false`, yet a
  shared daemon started; the second line does not describe leader mode.

## Evidence files (all in `/Users/new-jose/repos/aitools/.scratch/session-2730-4-rld/`)

Scripts: `g.sh`, `insp.sh`, `cl.sh`, `acp.py`, `tui.py`, `b.sh`, `b7.sh`, `cfg.pl`, `hooks.pl`, `which.pl`,
`plain.pl`, `snap.sh`, `waitclean.sh`, `leftover.sh`, `leader-L.sh`, `setup-L.sh`. Outputs: `snap.log` (process
snapshots), `<tag>-tui.log` (raw TUI screens), `c1-out.json`, `a1-acp.json`, `a1-acp-err.log`, `t3-debug.log`,
`t4-debug.log`, `hook-canary.log`, `cursor-canary.log`, `a-base-inspect.json`, `a-cfg100-inspect.json`,
`leader-L-run1.log`, `inherited-env-names.txt`, daemon logs under `gh-L/agent-host/daemon-logs/`.
