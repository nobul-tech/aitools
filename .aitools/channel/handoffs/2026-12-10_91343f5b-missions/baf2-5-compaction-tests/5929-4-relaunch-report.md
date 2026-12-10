# 5929-4-relaunch report v1.0: when compaction and pruning settings take effect in Grok Build 2.0.15

**Intent**: **Purpose**: evidence, by isolated test, for when each compaction and pruning setting takes effect: on a new Grok Build process, or only after its background service restarts, and through which channel. **Scope**: the F-8 settings of `plans/grok-build-context-management.md`, through `config.toml`, `GROK_*` variables and `GROK_CONFIG_PATH`, tested with isolated headless runs and isolated interactive TUI windows on one isolated shared service (macOS, Grok Build 2.0.15 [unified]). NOT what each setting does to compaction quality (5929-1, 5929-2, 5929-3). NOT the Cursor IDE, hooks, or deployment. **Audience**: baf2-5-compaction-tests, then baf2-7-profile-deploy and the session commander.

Mission 5929-4-relaunch (agent 12b5cf16-b033-4417-83a0-f281d6fbe7d7, level 2), 2026-12-10. Brief: `.scratch/session-91343f5b-12d7-4e87-aad4-8b9cb7b2baf2/baf2_5929-4-relaunch-brief.md`. Every path below without a leading `/` is under `/Users/new-jose/repos/aitools/.scratch/session-5929-4-rel/`.

## 1. Answer

1. **Headless `grok -p` (and any window with its own daemon) reads the settings fresh at every launch.** Each run starts its own daemon and stops it at exit. A changed `config.toml` or `GROK_*` variable applies on the next run, with no restart of anything. Headless refuses to share a service: `warning: ignoring --leader: with Grok's background service it only works when opening the interactive TUI` (probe run on gh-m1, section 4).
2. **On a shared service (interactive TUI windows in leader mode, `--leader` / `features.shared_daemon`), `[session] auto_compact_threshold_percent`, `[model.<id>] auto_compact_threshold_percent` and `[model.<id>] context_window` are frozen when the service starts.** A changed `config.toml`, or a window launched with a different `GROK_AUTO_COMPACT_THRESHOLD_PERCENT`, does not reach the next session on that service. The change applies only after the service restarts. Verified in one direction (95 to 80) and independently in the other (80 to 95), and for the per-model key and the window.
3. **For hosted models (claude-haiku-5-5 through Grok's backend), none of these settings reaches the daemon through any channel**, so on the hosted route no restart can matter for them. 5929-1 established by test that hosted models ignore every threshold key.
4. **The `[features]` compaction keys (`compaction_mode`, `compaction_detail`, `compaction_verbatim_input`, `two_pass_compaction`) and `[compaction.pruning]` never reach the daemon.** Changing them left the daemon's inputs byte-identical. Their raw `GROK_*` variables are inherited into the daemon's environment, but the daemon code never reads those names. What they do, if anything, is for 5929-2 and 5929-3. The "when" question has no observable answer for them here.
5. **The commander today**: the live machine runs one daemon per window (`/Users/new-jose/.grok/agent-host/daemon-53579.sock`) and no leader process (read-only `ps`, `ps-live.sh`, 18:23Z). So a deployed change takes effect on the next launch of a Grok Build window or `grok -p`. If leader mode is turned on later, the service must also be restarted (`grok leader kill`, by the commander only) before the threshold or window changes apply.

## 2. How the settings reach the daemon

| Route | Channel to the daemon | Evidence |
|---|---|---|
| Model endpoint (`[model.<id>]` with `base_url`) | The process that starts the daemon writes `$GROK_HOME/agent-host/private-inference-<its pid>.toml`, holding the resolved `context_window` and `auto_compact_threshold_percent` for the model, and starts the daemon with env `CURSOR_PRIVATE_INFERENCE_CONFIG=<that file>` and flags `--model-id <id> --admission local`. The daemon reads the file once at start (it is deleted afterwards) and makes the compaction decision itself, logging `[summarization-trigger] The next request's estimate reached the threshold {... "estimatedTokens":N,"contextWindow":W,"thresholdPercent":T}` | `out/m1-t1.ps` (env, flags), `out/m1-t2.private-inference.toml` (captured copy, secrets masked), `out/m1-t2.summary` (trigger line); daemon bundle `parseCompactionKeys` and `readPrivateInferenceCatalog` (`bundle-at.pl 23166106`) |
| Model endpoint, shared service | The leader writes the file from the config it reads at its own start (`private-inference-<leader pid>.toml`) and starts the shared daemon with it (`pid-env.sh` on daemon 12914: `CURSOR_PRIVATE_INFERENCE_CONFIG=.../gh-L/agent-host/private-inference-12908.toml`, flags `--model-id mock --admission local`). Windows that join reuse that daemon | `pid-env.sh 12914` output (section 4); `out/L-w1.ps` (no new daemon) |
| Hosted (claude-haiku-5-5) | None. No private-inference file, no `--model-id` flag (`grep -c` = 0 in `out/a-dbgcw.ps`, `out/c-cw30k.ps`). The daemon bundle has no reference to `GROK_AUTO_COMPACT_THRESHOLD_PERCENT`, `GROK_DEBUG_CONTEXT_WINDOW`, `GROK_COMPACTION_*`, `GROK_TWO_PASS_COMPACTION` (`bundle-count.pl`: 0 each). `modelUsage.claude-haiku-5-5.contextWindow` stayed 300000 with `[model.claude-haiku-5-5] context_window = 30000` (`out/c-cw30k.out`) and with `GROK_DEBUG_CONTEXT_WINDOW=30000` (`out/a-dbgcw.out`) | as listed |
| Remote-settings file | `GROK_HOST_SERVER_REMOTE_SETTINGS_FILE` carries only server-side overrides: `auto_compact_threshold_percent`, `compaction_mode`, `compaction_detail`, `compaction_verbatim_input`, `two_pass_compaction_enabled`, `pruning_*` are all `null` there; no local value is copied into it | `out/a-base.remote-settings.json` read with `json-keys.py` (keys only) |

Note on the client: the Rust client also has a `RequestAutoCompaction` RPC to the daemon and starts a `config file watcher` on `$GROK_HOME` (debounce 1000 ms, `out/b-t5r-debug.log`). In every case I ran, the compaction decision came from the daemon's own check, and the watcher did not change a running shared service (section 3, rows 1 and 2).

## 3. Table: setting x channel x when

Proxy for all model-endpoint rows: a local mock model (`mock-llm.py` on 127.0.0.1:18447, copied from 5929-1) reports `prompt_tokens = body bytes/4 + offset`. Turn 1 (offset 13700) ends at about 34,800 of a 40,000 window (87%). Turn 2 is a new process (headless `-r <id>`) or a new TUI window resuming the session, and compacts only if the threshold in force is below 87%. Evidence: the `auto_compact_started` stream event, a `summary Y` request at the mock, the daemon's `[summarization-trigger]` line, and the captured private-inference file. Model tokens used: 0.

"Shared, no restart" = the same running shared service, after editing `config.toml` (or launching the window with the variable). "After restart" = the leader stopped by PID and started again.

| # | Setting | Channel | Read on this route | New process | Shared, no restart | After restart | Evidence (cases in `out/`) |
|---|---|---|---|---|---|---|---|
| 1 | `[session] auto_compact_threshold_percent` | config.toml | yes (written to the private-inference file) | **yes**: 95 to 80, turn 2 compacted with `"thresholdPercent":80` | **no**: service started at 95, config 80, 87% session not compacted; reverse: service at 80, config 95, compacted at `"thresholdPercent":80` | **yes**: compacted at 80 (forward), not compacted at 95 (reverse) | `m1-t1`, `m1-t2`; `L-w1`, `L-w2`, `L-w3`, `L-w4`; reverse `verify-reverse.log`, `Y-B1`..`Y-B4`, `Y-leader-test.sock-cf215f74ce6ac397.log.before-stop-182441` |
| 2 | same | `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` | yes (client resolves it into the file; env beats config 95) | **yes**: turn 2 compacted with `"thresholdPercent":80` | **no**: a window launched with it joined the running service (no new daemon) and did not compact at 87% under the service's 95 | yes by mechanism (a restarted leader would read its own environment); a leader started with the variable was not run | `m2-t1`, `m2-t2`; `L-e1`, `L-e2` |
| 3 | same | `GROK_CONFIG_PATH` overlay (`[session]` table) | **no**: ignored | no: the daemon still got 95, no compaction | not run (ignored on a new process already) | not run | `m3-t1`, `m3-t2`, `ov-session80.toml` |
| 4 | `[model.<id>] auto_compact_threshold_percent` | config.toml | yes | **yes**: 95 to 80, compacted with `"thresholdPercent":80` | **no**: added 95 while the service ran at 80; next session compacted at `"thresholdPercent":80` | **yes**: after restart, 87% session not compacted (per-model 95 in force) | `m5-t1`, `m5-t2`; `L-w7`, `L-w8`; `L-w9`, `L-w10`, `L-leader3-daemon.log.saved` |
| 5 | same | `GROK_CONFIG_PATH` overlay (`[model.mock]` table) | **no**: ignored | no: the daemon still got 95 | not run | not run | `m4-t1`, `m4-t2`, `ov-model80.toml` |
| 6 | `[model.<id>] context_window` | config.toml | yes | **yes**: 40000 to 100000, the daemon got 100000, no compaction (control `m8` compacted at 85 with 40000) | **no**: changed to 100000 while the service ran; next session compacted with `"contextWindow":40000` | not directly tested (the restarted service in rows 4 used 40000 again); by mechanism yes | `m6-t1`, `m6-t2`; `L-w5`, `L-w6` |
| 7 | same | `GROK_DEBUG_CONTEXT_WINDOW` | yes (the daemon got 100000) | **yes**: no compaction at 87% of the old window | not run | not run | `m7-t1`, `m7-t2` |
| 8 | same | `GROK_CONFIG_PATH` | not run (the overlay drops `[model.<id>]` for the threshold, row 5; likely the same) | not run | not run | not run | none |
| 9 | `[session]` / per-model threshold and `context_window` | any | **hosted route: no channel** (section 2) | no effect (5% threshold: no compaction after two turns; `contextWindow` stays 300000) | n/a | n/a | `b-t5`, `b-t5r`, `c-cw30k`, `a-dbgcw`; 5929-1 report for the effect |
| 10 | `[features] compaction_mode`, `compaction_detail`, `compaction_verbatim_input`, `two_pass_compaction` | config.toml | **no evidence of any read**: private-inference file and daemon flags identical before and after the change | no observable change | not run (nothing reaches the daemon) | not run | `m8-t1`, `m8-t2` (`batch-channels.log`: "private-inference toml identical", "daemon args identical") |
| 11 | same | `GROK_COMPACTION_MODE`, `GROK_TWO_PASS_COMPACTION` (env) | inherited into the daemon's environment, but the daemon bundle never reads these names (`bundle-count.pl`: 0) | no observable change | not run | not run | `m8-t2.ps` (env diff), `bundle-count.pl` output |
| 12 | same | `GROK_CONFIG_PATH` (features is allowlisted for the overlay, docs 05-configuration.md) | not run | not run | not run | not run | none |
| 13 | `[compaction.pruning]` (`enabled`, `keep_last_n_turns`, ...) | config.toml | **no evidence of any read**: daemon inputs unchanged; no `soft_trim` / `keep_last_n_turns` identifiers in the daemon bundle | no observable change | not run | not run | `m8-t1`, `m8-t2`; recon R4 |

## 4. Commands and probes

All grok commands ran through `/Users/new-jose/repos/aitools/.scratch/session-baf2-5-cmp/gb-run.sh` (env -i, isolated `HOME` and `GROK_HOME` under this scratch). My first grok call was at 09:52:34 local (birth time of `home-gh-a`), after the live `~/.grok/docs` rewrite at 09:52:23, so none of my runs wrote under `~/.grok`.

- `mkhome.sh <case>`: isolated `gh-<case>/` (auth.json copy, mode 600; base config) and `proj-<case>/`.
- `run-case.sh <case> <tag> [VAR=v] -- <grok args>`: one headless run; records each process with the GROK_HOME in its command line (command, masked env), copies the remote-settings and private-inference files while they exist.
- `mock-run.sh <case> <tag> <offset> ...`: the same against the mock, prints the mock requests, stream compaction events and daemon trigger lines.
- `batch-channels.sh [m2 .. m8]`: the per-channel cases of section 3; output `out/batch-channels.log`.
- `tui-run.sh <case> <tag> <offset> [VAR=v] -- <grok args>`: one interactive TUI window under a pty (`pty-run.py`), with `AGENT_CLI_EXIT_ON_COMPLETION=true`, so it exits after its turn.
- Isolated leader: `gb-run.sh gh-L proj-L -- agent leader --no-exit-on-disconnect --no-auto-update --relay-on-demand --leader-socket .../gh-L/leader-test.sock`. It starts the shared daemon eagerly at `leader-test.sock.daemon`. Stopped with `kill -TERM <pid>` after `ps` showed the gh-L path in its command line.
- `verify-reverse.sh`: the independent reverse-direction re-run (gh-Y), output `out/verify-reverse.log`.
- `ps-mine.sh` (my processes), `ps-live.sh` (read-only view of the live Grok processes), `pid-env.sh <pid>` (a daemon's flags and compaction-related env), `json-keys.py` (key paths of a JSON file, secrets masked), `bundle-at.pl`, `bundle-count.pl` (daemon bundle reads).

Probe verbatim, headless with `--leader` (gh-m1): `warning: ignoring --leader: with Grok's background service it only works when opening the interactive TUI`.
TUI window in leader mode (every `L-w*.tty`): `warning: --no-memory has no effect in leader mode (agent config is set at leader startup)`.

## 5. Verification

- Central finding (new process applies, shared service needs a restart) re-run independently in the opposite direction, in a fresh home (gh-Y, `verify-reverse.sh`, 18:24-18:25Z): headless 80 to 95, no compaction (expected 0, got 0). Shared service started at 80 with config changed to 95: 1 trigger, `"thresholdPercent":80` (expected 1). After restart: 0 triggers (expected 0). Not the check skill: a check-skill verifier in Grok Build gets none of this conversation (plan F-3), and a re-run tests the claim itself.
- Headless reverse also passed in gh-V, gh-W and gh-X (Part A of the aborted attempts, section 7).

## 6. Unknown or not run

- `GROK_CONFIG_PATH` for `context_window` and for the `[features]` keys (rows 8, 12).
- A change while a window with its own daemon is still open (does the running window pick it up before relaunch?). Not tested. By mechanism (file read once at daemon start) it should not until relaunch.
- `context_window` after a service restart: not directly tested (row 6).
- A leader started with `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` in its own environment (row 2).
- Interactive TUI without leader mode, threshold change across launches: not run. The windows run with their own daemon (baf2-4, and `ps-live.sh`), the same path as headless.
- Whether the Rust client uses the `[features]` compaction keys on this route in a way not visible to the daemon: unknown. No observable proxy found. Their effect on compaction output belongs to 5929-3.
- Docs, `26-config-reference.md` `features.shared_daemon`: "A window that joins shares only a daemon that was started with its own model route, starting model, `GROK_CONFIG_PATH` file and environment". In my test a window with an extra `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` still joined (row 2). Either "environment" means something else (for example the claude-code-web / local environment), or the docs are inaccurate on this point. `GROK_CONFIG_PATH` on a joining window was not run.

## 7. Notes for whoever repeats this

- The interactive TUI accepts the initial prompt as a positional argument. My first two verification attempts passed none, so the windows sat idle until timeout (`V-B1`, `W-B1`, `X-B1`, aborted, all processes stopped by PID). The first-launch welcome card did not block a prompt.
- macOS `script` fails from an agent shell (`tcgetattr/ioctl: Operation not supported on socket`); `pty-run.py` replaces it.
- The shared daemon's log (`agent-host/daemon-logs/<socket>-<hash>.log`) is rewritten at each service start: copy it before stopping the service.
- `/context` prints nothing in a headless run, in plain or streaming-json output (`out/b-ctx.out`, `out/b-ctxp.out`); `/session-info` was not tried. `grok inspect --json` shows no compaction keys (`out/b-insp.out`).
- auth.json copies remain in `gh-a`, `gh-b`, `gh-c`, `gh-m1`..`gh-m8`, `gh-L`, `gh-V`, `gh-W`, `gh-X`, `gh-Y` under this scratch (mode 600, gitignored, in subdirectories the harvester skips). I did not delete them (scratch rule); baf2-5's cleanup list covers them.
