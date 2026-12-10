# 2730-1-binaries report: what `agent`, `grok`, `cursor-agent` and `gork` are on nobul-mac

**Intent**: **Purpose**: A sourced account of the binaries behind `agent`,
`grok`, `cursor-agent` and `gork` on this Mac (paths, symlink chains, identity,
versions, install method, update channel) and whether they are one product.
**Scope**: This Mac (macOS arm64, nobul-mac), read-only inspection, the local
Grok Build docs, the official web docs. NOT the Cursor IDE. NOT config
precedence (mission 2730-2). NOT installing or updating anything.
**Audience**: baf2-4-settings-source, then the session commander and missions
baf2-7 and baf2-8.

v1.1 (2026-12-10T18:02Z): adds "Docs sets: which binary writes which" (the
commander's added question, tested in isolated homes) and corrects v1.0's
"regenerated at each `grok` launch" in "Local docs and changelog" and
observation 5. v1.0 (2026-12-10T17:58Z), mission 2730-1-binaries (agent id
7ac2adb1-66c4-46cb-ad04-64aee89f7f2b), delegated by baf2-4-settings-source,
session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2. Raw output lives in the scratch
directory `/Users/new-jose/repos/aitools/.scratch/session-2730-1-bin/` (file
names cited below); scratch is machine-local.

## Verdict

The evidence agrees with commander decision GB-1 ("agent cli is now grok
build. they are synonymous."). On this Mac, `agent`, `grok`, `cursor-agent`,
`agent-host` and the `cursor agent` shim all run one file:
`/Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64`, a Mach-O
arm64 binary signed by "Developer ID Application: X.AI Corporation
(5Y6N3AJ54S)". Every name prints `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106)
[unified]`. The official docs say the same: "The new Grok Build CLI combines
the best of the two CLIs, the Grok CLI and the `agent` CLI"
(https://docs.grok.com/build/whats-new.md), and the Cursor CLI docs URLs now
redirect (HTTP 308) to the Grok Build docs.

How it got here: at 2026-12-10T01:26:17Z (2026-12-09 17:26 local) the Cursor
CLI 2026.12.09-ee3ce49, on its `lab` channel, ran its built-in "agent-host
switch". It downloaded the Grok unified build from `https://x.ai/cli/unified`,
installed it under `~/.grok`, and repointed `agent`, `cursor-agent` and `grok`
to it. Its record is `/Users/new-jose/.cursor/grok-switch.json`, and Grok's own
log records `"unified install recorded"` with `"install_source":"CursorSwitch"`.

`gork` is not installed as a command on this Mac. The 2.0.15 changelog adds it
as an alias, but the official unified installer does not link `gork` while a
Cursor switch is active, and nothing else has. Run under the name `gork`, the
binary behaves exactly like `grok`.

The old products are still on disk but not on PATH: three full Node.js Cursor
CLI builds in `~/.local/share/cursor-agent/versions/` (the switch-back target),
two legacy native Grok CLI binaries in `~/.grok/downloads/`, and a separate
private Cursor CLI that the Cursor IDE extension runs as workers. Assumption A5
is falsified.

Two harness artifacts contradict GB-1 and would undo or fight the switch:
`scripts/setup-user-cursor.sh` step 2b, and the registry's `cursor-agent-cli`
install command. Both are listed under "Observations for later missions".

## Per-name identity

The target file of every name: realpath
`/Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64`, size
312548224 bytes, mode `-rwxr-xr-x`, mtime 2026-12-09 17:26:28 local, inode
60788208, sha256
`07f9aa0b4048c2887888f5419b808bd7cc81bb67237720f32080ca6ed56ef410`, `file`:
"Mach-O 64-bit executable arm64" (`paths.txt`).

| Name | Resolved by PATH to | Symlink chain | `--version` (exit 0) | `--help` usage line |
|------|---------------------|---------------|----------------------|---------------------|
| `agent` | `/Users/new-jose/.local/bin/agent` | `~/.local/bin/agent` -> `/Users/new-jose/.grok/bin/agent-host` -> `../downloads/agent-host-2.0.15-macos-aarch64` | `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106) [unified]` | `Usage: agent [OPTIONS] [PROMPT]... [COMMAND]` |
| `grok` | `/Users/new-jose/.local/bin/grok` (also `~/.grok/bin/grok` later on PATH) | `~/.local/bin/grok` -> `/Users/new-jose/.grok/bin/agent-host` -> `../downloads/agent-host-2.0.15-macos-aarch64`; `~/.grok/bin/grok` -> `agent-host` | same | `Usage: grok [OPTIONS] [PROMPT]... [COMMAND]` |
| `cursor-agent` | `/Users/new-jose/.local/bin/cursor-agent` | `~/.local/bin/cursor-agent` -> `/Users/new-jose/.grok/bin/agent-host` -> `../downloads/agent-host-2.0.15-macos-aarch64` | same | `Usage: grok ...` |
| `agent-host` | `/Users/new-jose/.grok/bin/agent-host` | `~/.grok/bin/agent-host` -> `../downloads/agent-host-2.0.15-macos-aarch64` | same | `Usage: grok ...` |
| `gork` | not found (`type: gork: not found`) | no `~/.local/bin/gork`, no `~/.grok/bin/gork` | via a scratch symlink named `gork` to agent-host: same | `Usage: grok ...` |
| `cursor agent` | `/Users/new-jose/.local/bin/cursor` (a 1293-byte `sh` shim, mtime 2026-12-09 17:26) | the shim runs `exec "$HOME/.local/bin/agent" "$@"` for `cursor agent ...` | `cursor agent --version`: same | not run |

Code signature of the target (`codesign -dv --verbose=2`, `paths.txt`):

```text
Identifier=agent-host-2.0.15-macos-aarch64
Format=Mach-O thin (arm64)
CodeDirectory v=20500 size=609451 flags=0x10000(runtime) hashes=19039+2 location=embedded
Authority=Developer ID Application: X.AI Corporation (5Y6N3AJ54S)
Authority=Developer ID Certification Authority
Authority=Apple Root CA
Timestamp=Dec 6, 2026 at 6:54:07 AM
TeamIdentifier=5Y6N3AJ54S
```

`codesign --verify`: "valid on disk" and "satisfies its Designated
Requirement". `spctl --assess --type execute`: "rejected (the code is valid
but does not seem to be an app)", `origin=Developer ID Application: X.AI
Corporation (5Y6N3AJ54S)` (the usual result for a bare command-line binary).

Behaviour by name (`diffs.txt`): the `--help` output of all five names is
byte-identical except the usage line. Called as `agent` it prints `Usage:
agent`; called as `grok`, `cursor-agent`, `agent-host` or `gork` it prints
`Usage: grok`. `--version` and `about` are identical for every name tested
(`agent`, `grok`, `cursor-agent`). `update --help` differs only in its usage
line (`Usage: grok update` vs `Usage: agent update`). The help title is
`Grok Build TUI` for every name.

`grok about` (`grok-about.txt`, and a second run without
`GROK_DISABLE_AUTOUPDATER`): `CLI Version 2.0.15`, `Latest 2.0.15 (up to date)`,
`OS darwin (arm64)`.

## Install method

Installed by the Cursor CLI's agent-host switch, not by the Grok installer,
Homebrew or npm. Evidence:

1. `/Users/new-jose/.cursor/grok-switch.json` (mtime 2026-12-09 17:26), verbatim:

   ```json
   {
     "schema": 1,
     "provider": "cursor-cli",
     "state": "active",
     "switchedAt": "2026-12-10T01:26:17.254Z",
     "previous": {
       "cursorChannel": "lab",
       "cursorVersion": "2026.12.09-ee3ce49",
       "agentTarget": "/Users/new-jose/.local/share/cursor-agent/versions/2026.12.09-ee3ce49/cursor-agent",
       "grokTarget": "/Users/new-jose/.grok/bin/grok",
       "grokCreatedByCursor": false,
       "grokHomeTargets": {
         "agent": null,
         "grok": "../downloads/grok-0.2.51-macos-aarch64"
       },
       "cursorAgentTarget": "/Users/new-jose/.local/share/cursor-agent/versions/2026.12.09-ee3ce49/cursor-agent"
     },
     "grokHost": {
       "version": "2.0.15",
       "binaryPath": "/Users/new-jose/.grok/bin/agent-host",
       "grokHomeCreatedByCursor": false,
       "agentHostInstalledByCursor": true,
       "grokLink": "repointed"
     }
   }
   ```

   So before the switch, `agent` and `cursor-agent` ran the Node Cursor CLI
   2026.12.09-ee3ce49, and `grok` ran the legacy native Grok CLI 0.2.51.
2. `/Users/new-jose/.cursor/agent-host-install.json`: `{"schema": 1,
   "grokHome": "/Users/new-jose/.grok", "grokHomeCreatedByCursor": false,
   "preSwitchFiles": []}`.
3. Grok's log `~/.grok/logs/unified.jsonl`, line at
   `2026-12-10T01:27:28.695Z`: `"msg":"unified install recorded","ctx":{...,"origin":"Cursor","install_source":"CursorSwitch"}`.
4. The code that did it is in the last Node Cursor CLI build,
   `~/.local/share/cursor-agent/versions/2026.12.09-ee3ce49/` (webpack modules
   `./src/agent-host-switch/*.ts`, extracted read-only to
   `switch-modules.txt`):
   - `feed.ts`: `const f=["https://x.ai/cli/unified","https://storage.googleapis.com/grok-build-public-artifacts/cli/unified"]`;
     it reads `<source>/latest?nocache`, downloads `agent-host-<version>-macos-aarch64`
     and checks it against `<object>.sha256`.
   - `record.ts`: the record file `grok-switch.json`, the names
     `u=["agent","grok","cursor-agent"]`, and the switch-back command
     `f="cursor-agent update --channel cursor"`.
   - `channels.ts`: feature flags `cli_grok_host_switch`,
     `cli_grok_host_default_switch`, `cli_grok_host_background_switch`; channel
     choices `grok`, `cursor`, `prod`, `lab`; option help "grok switches
     agent, grok, cursor-agent and `cursor agent` to the Grok CLI. To switch
     back, run `cursor-agent update --channel cursor` (or prod or lab)".
   - `startup.ts`: `SWITCHED_HINT` = "`agent` runs the Grok CLI;
     `cursor-agent update --channel cursor` switches back".
   - `command-names.ts`: rewrites the `~/.local/bin/cursor` shim (the one
     whose first comment is "# Find cursor executable in PATH, excluding the
     current shim"), which explains the shim's 17:26 mtime and its "Grok agent
     host switch: cursor agent runs agent" block.
5. The same `agent-host-switch` modules are in the 2026.11.19-262d1cc build
   (`switch-strings.txt`: `agent-host` 5 hits, including
   `./src/agent-host-switch/channels.ts` and `startup.ts`).

What triggered the switch is **unknown**: a manual `cursor-agent update
--channel grok` (the documented path) or the automatic switch behind the
`cli_grok_host_default_switch` / `cli_grok_host_background_switch` flags. The
record does not say. `~/.cursor/cli-config.json` still has `"channel": "lab"`
and was rewritten at the switch time (mtime 2026-12-09 17:26).

The installed layout is the Cursor-switch layout, not the official unified
installer's. The installer (`https://x.ai/cli/unified/install.sh`, saved
read-only as `dl/unified-install.sh.txt`, never run) says in its header that it
"points $GROK_HOME/bin/grok, agent and gork at that link ... and links
~/.local/bin/agent-host, grok, agent and gork to them (gork only where nothing
else has that name); grok, agent and gork links, and config.toml, are left
alone while the Cursor CLI's grok-switch.json reads as a pending or active
switch." Under a switch it prints "Grok $version installed. Left grok and agent
to the Cursor CLI, which switched them, and did not link gork." This matches
this Mac: no `~/.grok/bin/agent`, no `gork`, no `~/.local/bin/agent-host`, and
`~/.grok/config.toml` `[cli]` holds only `installer = "internal"`, with no
`channel` key and no `[cli.channels.unified]` table (`grep` of `[cli]` lines).

## Update channel

| Layer | Value | Evidence |
|-------|-------|----------|
| Build line | `unified` | `--version` tag `[unified]`; `grok inspect --json`: `"channel": "unified"` |
| Explicit update channel | none set | `grok inspect --json`: `"updateChannel": null`; `config.toml` `[cli]` has no `channel` key |
| Feed | `https://x.ai/cli/unified` (fallback `https://storage.googleapis.com/grok-build-public-artifacts/cli/unified`) | Cursor CLI `feed.ts`; installer lines 195-196 |
| Latest on the feed | `2.0.15` | `curl -fsS "https://x.ai/cli/unified/latest?nocache"` printed `2.0.15` (2026-12-10T17:5xZ) |
| State | up to date | `grok about`: `Latest 2.0.15 (up to date)` |
| Installer recorded | `internal` | `config.toml` `[cli] installer = "internal"`; docs `26-config-reference.md` `cli.installer`: "Which installer last set up this CLI, used to pick the update path." |
| Cursor CLI channel before the switch | `lab` | `grok-switch.json` `previous.cursorChannel`; `cli-config.json` `"channel": "lab"` |
| Switch back | `cursor-agent update --channel cursor` | `record.ts`; whats-new FAQ (below) |

Who updates the binary under the switch: the agent-host binary carries the
strings "Already switched to the Grok CLI, which updates itself.. To switch
back: cursor-agent update --channel cursor" and "the Cursor CLI manages Grok
here; run `cursor-agent update --channel cursor` to hand it back, or delete ..
if the Cursor CLI is gone." (`update-strings.txt`). So `grok update` (and the
on-launch check, `cli.auto_update`) updates it from the unified feed, while
the channel choice is owned by the Cursor switch record. That reading comes
from binary strings and was not exercised: `grok update` and `grok update
--check` were not run (brief constraint).

`grok update --help` on 2.0.15 offers `--check`, `--json`,
`--force-reinstall`, `--version <VERSION>`, `--alpha` ("Switch to the alpha
release channel"), `--stable` ("Switch to the stable release channel
(default, weekly releases)"), `--debug`, `--debug-file`, `--leader-socket`.
It has no `--channel` and no `--legacy-stable`, although the web CLI
reference lists `grok update --legacy-stable` and the whats-new page lists
`grok update --channel unified`.

## Official web docs (read with chrome-devtools, 2026-12-10)

Redirects (`curl -sI`, 2026-12-10T17:51:03Z):

- `https://cursor.com/docs/cli/overview` -> `HTTP/2 308`, `location: https://docs.grok.com/build/overview`
- `https://cursor.com/docs/cli/installation.md` -> `HTTP/2 308`, `location: https://docs.grok.com/build/overview.md`

In the browser both cursor.com URLs ended on
`https://docs.grok.com/build/overview.md`.

https://docs.grok.com/build/overview.md, verbatim:

> **The Grok Build TUI runs Grok Build in your terminal as the `grok` command.**

> Run the command for your system. It downloads the latest stable release and adds `grok` to your `PATH`:
>
> `curl -fsSL https://x.ai/cli/unified/install.sh | bash`
>
> `irm https://x.ai/cli/unified/install.ps1 | iex`

> One command updates Grok for both interactive and headless use:
>
> `grok update`

> macOS (Apple silicon or Intel) or Linux (x86\_64 or arm64) with glibc 2.28 or later. Alpine and other musl-based distributions aren't supported. On Windows, use PowerShell or WSL.

https://docs.grok.com/build/whats-new.md ("The new Grok Build CLI"), verbatim:

> The new Grok Build CLI combines the best of the two CLIs, the Grok CLI and the `agent` CLI. It keeps the Grok terminal interface and runs a new, improved version of Grok Build's agent harness underneath, with features like third-party models, agent messaging, dynamic workflows, Remote Control, and cloud send.

> If you already use one of the two CLIs, update it instead:
>
> | You use | Run |
> | --- | --- |
> | The legacy Grok CLI | `grok update --channel unified` |
> | The legacy `agent` CLI | `cursor-agent update --channel grok` |

> ### How do I know if I'm on the unified CLI?
>
> `grok --version`
>
> If the version starts with `2.`, you're on the new CLI.

> | You got the new CLI by | Run |
> | --- | --- |
> | Updating the legacy Grok CLI | `grok update --legacy-stable` |
> | Installing with the install script on macOS or Linux | `curl -fsSL https://x.ai/cli/install.sh \| bash && grok update --legacy-stable` |
> | Updating the legacy `agent` CLI | `cursor-agent update --channel cursor` |
>
> If `grok update --legacy-stable` fails with `unexpected argument`, run `grok update --stable`.
>
> In each case, your settings, sessions, and sign-ins stay on disk.

https://docs.grok.com/build/cli/reference.md, verbatim rows:

> | `grok update` | Check for updates or install a specific version (`--check`, `--version <V>`, `--alpha`, `--stable`) |
> | `grok update --legacy-stable` | From the new CLI, go back to the legacy Grok CLI. See [How do I go back to an earlier version?](/build/whats-new#how-do-i-go-back-to-an-earlier-version) |

The CLI reference page names no `agent`, `cursor-agent` or `gork` command
(searched for `cursor`, `gork`, `cursor-agent`, `alias`, `unified`,
`update`, `channel`). I did not find or read a docs.x.ai page about Grok Build;
docs.grok.com is where the cursor.com CLI docs now point.

## Local docs and changelog (installed build)

- `~/.grok/CHANGELOG.md`, top entry, verbatim: "# 2.0.15 — 2026-12-06 ... -
  **`gork`** is a command alias that runs the same Grok CLI." The file covers
  only 2.0.15 and 2.0.14.
- `~/.grok/docs/user-guide/18-sandbox.md` line 84: "Grok may still create or
  re-point `~/.grok/bin/agent` and `~/.grok/bin/gork`, or copy a switched
  build."
- `~/.grok/docs/user-guide/26-config-reference.md` line 159
  (`cursor_worker.engine`): "Default `"typescript"` on an agent-host build:
  Cursor's own worker ... the same commands as `agent worker`."
- `~/.grok/docs/user-guide/17-sessions.md` line 110: "The same goes for a
  session an earlier Grok or the Cursor CLI saved there."
- `~/.grok/docs/user-guide/01-getting-started.md` still gives the native
  installer `curl -fsSL https://x.ai/cli/install.sh | bash`, not the unified
  one the web docs give.
- Read times: every `~/.grok/docs` quote in this report (above and in
  "Update channel") comes from the 2.0.15 29-file set. `01-getting-started.md`
  was read at about 09:45 and its install lines re-grepped at about 09:53; the
  `26-config-reference.md` rows (108-120, 127, 159, 271, 350-352),
  `18-sandbox.md` line 84 and `17-sessions.md` line 110 were grepped at about
  09:46 (`docs-unified.txt`, 09:46:10). None was read while the legacy
  22-file set was on disk (09:49:40 to 09:52:23). Which binary writes which
  set, and when: next section.

The unified runtime the binary unpacks is under
`~/.grok/runtime/2ed51747.../`: `cursor-worker/` (a Cursor worker bundle whose
`package.json` name is `@anysphere/agent-cli-runtime`, the same name as the
old Node Cursor CLI's), `host-dist/bin/xai-grok-agent-host.cjs`, `node/`,
`deno/` and `grok-host-server.node`. `host-dist/bin` is on the session's PATH.
So the one xAI-signed binary carries both the Grok terminal UI and Cursor's
agent code.

## Docs sets: which binary writes which

Commander's hypothesis (relayed by baf2-4, 09:55): a binary writes an
embedded docs set into `$GROK_HOME/docs` on first run or on a version
mismatch. Tested 2026-12-10 09:57-09:58 local with a fresh `HOME` and
`GROK_HOME` per call under
`/Users/new-jose/repos/aitools/.scratch/session-2730-1-bin/iso/`,
`GROK_DISABLE_AUTOUPDATER=1`, a 30-second alarm, and `ls -la -T` after each
call (`iso-docs.txt`, `iso-seq.txt`). The real `~/.grok/docs/user-guide` was
unchanged by these runs (mtime 09:52:23 before and after).

Fresh home, one call each:

| # | Entry point | Result in `$GROK_HOME/docs/user-guide` |
|---|-------------|----------------------------------------|
| 1 | `~/.grok/downloads/grok-0.2.51-macos-aarch64 --version` (legacy native, prints `grok 0.2.51 (f4f85a6492e)`) | **22 files** (`01`-`22`), 267055 bytes, `10-hooks.md` 15177, set digest `1c8066c677fe1ed9` |
| 2 | `~/.grok/downloads/grok-macos-aarch64 --version` (legacy native, prints `grok 0.2.3 (14d81fd875e)`) | **21 files** (`01`-`21`), 202014 bytes, `10-hooks.md` 11741, digest `213642c8e93cd2d1` |
| 3 | `agent-host-2.0.15-macos-aarch64 --version` | none |
| 4 | `~/.local/bin/agent --version` | none |
| 5 | `~/.local/bin/cursor-agent --version` | none |
| 6 | `gork --version` (scratch symlink) | none |
| 7 | `grok agent --help` | none |
| 8 | `grok inspect` | **29 files** (`01`-`29`), 1109585 bytes, `10-hooks.md` 127128, digest `49daea20f2173f46` |
| 9 | `grok --help` | none |
| 10 | runtime node host: `~/.grok/runtime/2ed51747.../node/bin/node .../host-dist/bin/xai-grok-agent-host.cjs --version` | none (exit 2, `Usage: xai-grok-agent-host [options]`) |

("Set digest" is the first 16 hex digits of the sha256 of all `*.md` files
concatenated in name order.)

One home, in sequence (`iso-seq.txt`), reproducing the real-home order:

| Step | Call | Set after the call |
|------|------|--------------------|
| 1 | 2.0.15 `inspect` | 29 files, `10-hooks.md` 127128 (written 09:57:51) |
| 2 | 0.2.51 `--version` | 22 files `01`-`22`, `10-hooks.md` 15177: files `23`-`29` removed |
| 3 | 0.2.3 `--version` | **22 files**, `10-hooks.md` **11741**: `01`-`21` rewritten, `22` left from 0.2.51 |
| 4 | 2.0.15 `--version` | unchanged |
| 5 | 2.0.15 `--help` | unchanged |
| 6 | 2.0.15 `about` | 29 files, `10-hooks.md` 127128 (rewritten 09:57:57) |
| 7 | 2.0.15 `inspect` | unchanged (mtimes stay 09:57:57) |

Findings:

- The 22-file set the commander saw at 09:49 (no `23`-`29`, `10-hooks.md`
  11741 bytes) is exactly step 3. It is produced by the legacy 0.2.51 and then
  the legacy 0.2.3 binary in the same home. In the real home I ran precisely
  that pair, `--version` each, at 09:49:39-09:49:40 (`probe-old.sh`; output
  file `old-binaries.txt` closed 09:49:40, the same second as the real
  `01-getting-started.md` mtime I saw). So the 09:49 rewrite was my doing.
- The 09:52:23 restore matches my real-home `grok about` (2.0.15, no
  environment override) at about 09:52. Step 6 shows `about` restores the
  29-file set.
- Legacy native builds (0.2.x) write their set on every launch, even for
  `--version`. 0.2.51 replaces the whole set (its extra files go); 0.2.3
  overwrites only its own names.
- 2.0.15 writes its set on a launch that loads the app (`inspect`, `about`;
  also baf2-5's `grok -p` at 09:42), and does not write on `--version`,
  `--help` or `agent --help`. It rewrote a differing set (step 6) and left an
  identical one alone (step 7). Whether the trigger is "content differs" or
  "file count or names differ" is **unknown**: no marker file exists in
  `docs/`, and no set contains a version string (grep for `2.0.15`, `0.2.51`,
  `0.2.3`: no match).
- The set that matches the installed runtime is the 29-file set: the real
  `~/.grok/docs/user-guide` digest at 09:59 is `49daea20f2173f46` (29 files,
  1109585 bytes), identical to the isolated 2.0.15 set.
- Embedded copies: the marker string `22-permissions-and-safety` is in
  `agent-host-2.0.15-macos-aarch64` and `grok-0.2.51-macos-aarch64`, not in
  `grok-macos-aarch64` (0.2.3, set ends at `21`), not in
  `grok-host-server.node` or `xai-grok-agent-host.cjs`, and in no file over
  5 MB under `/Applications/Cursor.app` (`find-grokbins.txt`). No other
  grok-, gork- or agent-host-named executable over 1 MB exists in
  `~/.grok/downloads`, `~/.grok/runtime`, `~/.local/share`,
  `/Applications/Cursor.app`, `/opt/homebrew/bin` or `/opt/homebrew/Caskroom`
  beyond those listed here.
- Consequence: any mission that runs a legacy `grok-0.2.x` binary, or a
  2.0.15 app command, against the real home rewrites `~/.grok/docs`. Doc text
  quoted from `~/.grok/docs` needs its read time.

## Other copies on disk (none on PATH)

| Copy | Path | Identity |
|------|------|----------|
| Node Cursor CLI 2026.12.09-ee3ce49 (switch-back target) | `~/.local/share/cursor-agent/versions/2026.12.09-ee3ce49/` | launcher `cursor-agent` (bash, `exec -a "$0" "$NODE_BIN" ... "$SCRIPT_DIR/index.js"`), `node` signed by "Developer ID Application: Node.js Foundation (HX7739G8FX)", `cursor-agent-sea` "code object is not signed at all", `package.json` name `@anysphere/agent-cli-runtime`; empty `.running/` dir with mtime 2026-12-09 17:31 |
| Node Cursor CLI 2026.12.08-8b6fa6d | `~/.local/share/cursor-agent/versions/2026.12.08-8b6fa6d/` | 123 entries; not inspected further |
| Node Cursor CLI 2026.11.19-262d1cc | `~/.local/share/cursor-agent/versions/2026.11.19-262d1cc/` | has `cursor-agent`, `cursor-agent-sea`, `cursor-agent-worker-sea`, `node` |
| Hidden version dirs | `.2026.06.15-06-42-44-d19ad9b` (74 entries), `.2026.06.20-04-07-31-c417ba6` (empty) | not inspected |
| Legacy native Grok CLI 0.2.51 (the old `grok` target) | `~/.grok/downloads/grok-0.2.51-macos-aarch64` | `grok 0.2.51 (f4f85a6492e)`, Identifier `xai-grok-pager`, X.AI Corporation (5Y6N3AJ54S), sha256 `1caab58e...99a82`; `~/.grok/version.json` `"version": "0.2.51"`, checked 2026-06-15 |
| Legacy native Grok CLI 0.2.3 | `~/.grok/downloads/grok-macos-aarch64` | `grok 0.2.3 (14d81fd875e)`, Identifier `xai-grok-pager`, X.AI, sha256 `83751f61...47132` |
| Cursor IDE extension's private Cursor CLI | `~/Library/Application Support/Cursor/User/globalStorage/anysphere.cursor-agent-worker/agent-cli/.local/bin/cursor-agent` -> `.../versions/2026.12.10-878bda3/cursor-agent` (link mtime 2026-12-10 05:56) | Node Cursor CLI 2026.12.10-878bda3 and 2026.12.04-3564be9, running as `worker start` processes for four workspaces (`ps`); not switched to Grok; IDE territory, left alone |
| Note | the two legacy native Grok binaries above | Jose approved moving both out of `~/.grok` (relayed by baf2-4, 09:59); the session commander moves them, so their paths above describe 09:45-09:58 |
| Homebrew | none | `brew list --formula` and `--cask` piped to `grep -i -E 'cursor\|grok\|agent'`: no output |

## Claims and evidence

| # | Claim | Evidence |
|---|-------|----------|
| 1 | `agent`, `grok`, `cursor-agent`, `agent-host` resolve to one file | `realpath` of each: `/Users/new-jose/.grok/downloads/agent-host-2.0.15-macos-aarch64`; same inode 60788208 and sha256 `07f9aa0b...56ef410` (`paths.txt`) |
| 2 | The file is xAI's | `codesign -dv`: `Authority=Developer ID Application: X.AI Corporation (5Y6N3AJ54S)`; `codesign --verify`: valid |
| 3 | Every name reports Grok 2.0.15, unified build | `--version`: `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106) [unified]` (`ver-*.txt`) |
| 4 | The name changes only the usage line | `diff help-agent.txt help-<name>.txt`: only line 3 differs (`diffs.txt`) |
| 5 | `gork` is not installed | `type -a gork`: "not found"; no `gork` in `~/.local/bin` or `~/.grok/bin` (`paths.txt`) |
| 6 | `gork` would run the same CLI | CHANGELOG 2.0.15 "`gork` is a command alias that runs the same Grok CLI"; scratch symlink `gork` -> agent-host: identical `--version`, `--help` usage `grok` |
| 7 | The Cursor CLI installed it and repointed the names | `~/.cursor/grok-switch.json` (`provider: cursor-cli`, `agentHostInstalledByCursor: true`, `grokLink: repointed`); log `install_source: CursorSwitch` |
| 8 | The switch happened at 2026-12-10T01:26:17Z | `grok-switch.json` `switchedAt`; symlink, shim and `cli-config.json` mtimes 2026-12-09 17:26 local |
| 9 | Before the switch `agent` was the Node Cursor CLI and `grok` the native Grok CLI 0.2.51 | `grok-switch.json` `previous.agentTarget`, `previous.grokHomeTargets.grok` |
| 10 | The build tracks the `unified` feed and is current | `grok inspect --json` `"channel": "unified"`; `https://x.ai/cli/unified/latest` = `2.0.15`; `grok about` `Latest 2.0.15 (up to date)` |
| 11 | No explicit update channel is configured | `grok inspect --json` `"updateChannel": null`; `config.toml` `[cli]` = `installer = "internal"` only |
| 12 | Officially, the `agent` CLI and the Grok CLI are merged into the new Grok Build CLI | https://docs.grok.com/build/whats-new.md: "combines the best of the two CLIs, the Grok CLI and the `agent` CLI" |
| 13 | The Cursor CLI docs now point to Grok Build docs | `curl -sI https://cursor.com/docs/cli/overview`: `HTTP/2 308`, `location: https://docs.grok.com/build/overview` |
| 14 | The official install command is the unified installer | https://docs.grok.com/build/overview.md: `curl -fsSL https://x.ai/cli/unified/install.sh \| bash` |
| 15 | Switching back is `cursor-agent update --channel cursor` | whats-new FAQ table; Cursor CLI `record.ts` `f="cursor-agent update --channel cursor"`; agent-host strings |
| 16 | Old Cursor CLI copies remain | `ls -la ~/.local/share/cursor-agent/versions` (5 dirs); IDE extension copy in `ps` |
| 17 | The current local docs belong to the installed build | real set digest `49daea20f2173f46` = the set 2.0.15 writes in an isolated home (`find-grokbins.txt`, `iso-docs.txt` case 8) |
| 18 | The registry's install command today installs the legacy Node Cursor CLI and relinks `agent` and `cursor-agent` to it | `curl -fsS -L https://cursor.com/install` saved as `dl/cursor-install.sh.txt` (3414 bytes, never run): `echo "Installing Cursor CLI 2026.12.10-878bda3..."`, `command rm -f ~/.local/bin/agent ~/.local/bin/cursor-agent`, then `ln -s ~/.local/share/cursor-agent/versions/2026.12.10-878bda3/cursor-agent ~/.local/bin/agent`; when `grok-switch.json` exists it runs `"${HOME}/.local/bin/cursor-agent" --version` with the comment "A record left behind is ended by the next cursor-agent start." |
| 19 | The 09:49 22-file set came from my legacy 0.2.51 + 0.2.3 `--version` runs | isolated reproduction `iso-seq.txt` steps 2-3; `old-binaries.txt` mtime 09:49:40 |

## Unknown

- What triggered the switch: a manual `cursor-agent update --channel grok`, or
  the automatic switch behind the `cli_grok_host_default_switch` /
  `cli_grok_host_background_switch` flags.
- Exactly which path `grok update` takes on this machine (the unified feed by
  itself, or a hand-off to the Cursor switch). Not run (brief constraint).
- Why the binary's "bin/gork is not linked ...; the next update or startup
  check tries again" check has not linked `gork` here, beyond the installer's
  rule that it does not link `gork` under a Cursor switch.
- Whether any behaviour other than the usage line depends on the name the
  binary is called by. Tested: `--version`, `--help`, `about`,
  `update --help`. Not tested: interactive or headless runs, `agent worker`.
- Whether the web docs describe a newer build than 2.0.15. The web
  `--legacy-stable` and `--channel unified` options are missing from the
  installed `grok update --help`; the feed's latest is 2.0.15.
- The contents of the hidden version dirs and of 2026.12.08-8b6fa6d.
- Whether a docs.x.ai page about Grok Build exists. Not searched beyond
  docs.grok.com.

## Observations for later missions

1. **INCIDENT (harness vs GB-1)**: `scripts/setup-user-cursor.sh` step 2b
   ("Manage the agent -> cursor-agent symlink (harness-owned)") says "the
   harness owns the `agent` shim so `agent` deterministically means Cursor,
   never a stale grok symlink" and runs `ln -sfn cursor-agent
   "$LOCAL_BIN/agent"` whenever `readlink ~/.local/bin/agent` is not exactly
   `cursor-agent`. Today it is `/Users/new-jose/.grok/bin/agent-host`, so the
   next `aitools` run rewrites the link (it would still reach agent-host
   through `cursor-agent`, but the layout no longer matches what the Cursor
   switch and Grok expect). Step 2 also runs `curl https://cursor.com/install
   -fsS | bash` when `agent` is missing, which installs the legacy Node Cursor
   CLI and relinks both names to it (claim 18). The PowerShell twin
   (`setup-user-cursor.ps1`, line 150) runs
   `https://cursor.com/install?win32=true`; I did not read the rest of it.
   Owner: baf2-7 / baf2-8.
2. **INCIDENT (registry stale)**: the tool-registry entry `cursor-agent-cli`
   ("Cursor Agent CLI") has `source` `https://cursor.com/docs/cli/installation`
   (now a 308 to Grok Build docs), its macOS install command is `curl
   https://cursor.com/install -fsS | bash` (claim 18), and the registry has no
   Grok or Grok Build entry (`grep -i grok` of the registry: no match). Owner:
   baf2-8 (GB-1, GB-4).
3. `reference/tool-ops-cursor.md` describes the CLI as the Node bundle ("CLI
   2026.05.21-f84ab11 (`index.js`)", `LocalCursorRulesService`); on this Mac
   `agent` is no longer that bundle. Owner: baf2-8.
4. The local `01-getting-started.md` (native installer) and the web overview
   (unified installer) give different install commands.
5. `~/.grok/docs/user-guide/` is rewritten by whichever grok build ran last:
   the legacy 0.2.x binaries on any launch, 2.0.15 on app commands such as
   `inspect` and `about` (section "Docs sets"). Jose approved moving the two
   legacy binaries out of `~/.grok` (09:59). One effect to expect:
   `grok-switch.json` records `previous.grokHomeTargets.grok` =
   `../downloads/grok-0.2.51-macos-aarch64`, and the Cursor CLI's switch-back
   (`cursor-agent update --channel cursor`, `restoreOtherNames` in
   `command-names.ts`) relinks `~/.grok/bin/grok` to that target. After the
   move, a switch-back would leave `~/.grok/bin/grok` pointing at a missing
   file. Read from the code, not tested.
6. The Cursor IDE extension keeps and auto-updates its own Node Cursor CLI
   (2026.12.10-878bda3, link mtime 05:56 today) and runs it as private workers.
   IDE territory (GB-1): no action.
7. `~/.cursor/cli-config.json` was rewritten at the switch time and still says
   `"channel": "lab"`; which file Grok reads is mission 2730-2's question.

## Raw output (scratch, machine-local)

`/Users/new-jose/repos/aitools/.scratch/session-2730-1-bin/`: `paths.txt`
(PATH, `type -a`, `which -a`, `ls`, `readlink`, `realpath`, `stat`, `shasum`,
`codesign`, `spctl`, `brew`), `ver-*.txt`, `help-*.txt`, `diffs.txt`,
`grok-about.txt`, `agent-about.txt`, `cursor-agent-about.txt`,
`grok-version.txt`, `agent-version.txt`, `grok-update-help.txt`,
`agent-update-help.txt`, `grok-agent-host-help.txt`, `grok-worker-help.txt`,
`grok-inspect.txt`, `grok-inspect.json`, `docs-unified.txt`,
`switch-strings.txt`, `switch-modules.txt`, `update-strings.txt`,
`old-binaries.txt`, `dl/unified-install.sh.txt`, `dl/cursor-install.sh.txt`,
`iso-docs.txt`, `iso-seq.txt`, `find-grokbins.txt`, `iso/<n>-<case>/` (each
isolated home with its stdout and stderr); probe scripts `probe-paths.sh`,
`probe-names.sh`, `probe-sub.sh`, `probe-old.sh`, `find-unified.pl`,
`grep-switch.pl`, `extract-switch.pl`, `grep-update.pl`, `iso-docs.sh`,
`iso-seq.sh`, `find-grokbins.sh`.
